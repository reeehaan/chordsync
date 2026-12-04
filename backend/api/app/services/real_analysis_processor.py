import json
import logging
import os
import shutil
import subprocess
import tempfile
import time
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Callable, Mapping, Protocol

from pydantic import ValidationError

from backend.api.app.services.model_bootstrap import AssetRole, ModelBootstrapError
from analysis.chords.estimator import ChordEstimator
from analysis.fusion.models import SharedTimeline
from analysis.lyrics.forced_alignment import WhisperXReferenceAligner
from analysis.lyrics.lrclib_transport import (
    DEFAULT_TIMEOUT_SECONDS,
    DEFAULT_USER_AGENT,
    LrclibTransport,
)
from analysis.lyrics.lyrics_api_reference import (
    IdentityConfidence,
    LyricsReferenceResult,
)
from analysis.lyrics.production_verification import (
    CorrectionTimingProvenance,
    LyricsVerificationDiagnostics,
    ProductionLyricsVerificationResult,
    ReferenceAligner,
    verify_and_correct_whisperx,
)
from analysis.lyrics.production_reference import obtain_lrclib_reference
from analysis.lyrics.language_hint import looks_english
from analysis.lyrics.lyrics_decision import (
    LyricsPath,
    decide_with_reference,
    low_confidence_reason,
    mean_word_score,
    non_english_without_timed_lyrics_reason,
    plain_alignment_is_trustworthy,
    reference_is_non_english,
    MINIMUM_PLAIN_LINES,
    MINIMUM_PLAIN_WORDS,
)
from analysis.lyrics.hindi_transliteration import (
    contains_devanagari,
    transliterate_hindi,
)
from analysis.lyrics.plain_alignment import parse_plain_lines
from analysis.lyrics.lyric_quality import (
    english_vocabulary_reason,
    unreliable_reason,
    without_lyrics,
)
from analysis.lyrics.repetition_guard import remove_repetition_loops
from analysis.lyrics.synced_reference import (
    MINIMUM_TIMED_LINES,
    SyncedLine,
    build_transcript,
    estimate_offset,
    parse_synced_lyrics,
    timed_line_count,
    vocal_activity,
)
from analysis.lyrics.romanization import (
    add_approximate_word_timings,
    romanize_whisperx_result,
    whisperx_needs_romanization,
)


_PROJECT_ROOT = Path(__file__).resolve().parents[4]
logger = logging.getLogger(__name__)


class AnalysisPipelineError(RuntimeError):
    pass


class AnalysisStageTimeout(AnalysisPipelineError):
    pass


class SubprocessRunnerTimeout(RuntimeError):
    pass


@dataclass(frozen=True)
class SubprocessResult:
    returncode: int
    stdout: str
    stderr: str


class SubprocessRunner(Protocol):
    def run(
        self,
        argv: list[str],
        cwd: Path,
        timeout: float,
    ) -> SubprocessResult: ...


# Loopback "discard" port: nothing listens, so proxied requests fail at once.
BLACKHOLE_PROXY = "http://127.0.0.1:9"
_PROXY_VARIABLES = ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY")


def offline_stage_environment(base: Mapping[str, str]) -> dict[str, str]:
    """Environment for analysis subprocesses that must never reach the network.

    Model libraries fetch over HTTP(S) when a cached file is missing (NLTK,
    torch hub, Hugging Face). Routing every proxy-aware client to a closed
    loopback port makes such fallbacks fail immediately instead of reaching
    the internet; NLTK additionally refuses unverifiable proxied fetches.
    """
    environment = dict(base)
    for name in _PROXY_VARIABLES:
        environment[name] = BLACKHOLE_PROXY
        environment[name.lower()] = BLACKHOLE_PROXY
    for name in ("NO_PROXY", "no_proxy", "NLTK_ALLOW_PROXIED_URLOPEN"):
        environment.pop(name, None)
    environment["HF_HUB_OFFLINE"] = "1"
    environment["TRANSFORMERS_OFFLINE"] = "1"
    return environment


class LocalSubprocessRunner:
    def __init__(self, environment: Mapping[str, str] | None = None) -> None:
        # None inherits the worker's environment unchanged.
        self._environment = dict(environment) if environment is not None else None

    def run(
        self,
        argv: list[str],
        cwd: Path,
        timeout: float,
    ) -> SubprocessResult:
        try:
            completed = subprocess.run(
                argv,
                cwd=cwd,
                timeout=timeout,
                capture_output=True,
                text=True,
                shell=False,
                check=False,
                env=self._environment,
            )
        except subprocess.TimeoutExpired as error:
            raise SubprocessRunnerTimeout from error
        return SubprocessResult(
            returncode=completed.returncode,
            stdout=completed.stdout,
            stderr=completed.stderr,
        )


@dataclass(frozen=True)
class AnalysisPipelineConfig:
    repo_root: Path
    workspace_root: Path
    api_python: Path
    beat_python: Path
    whisperx_executable: Path
    demucs_executable: Path
    vamp_simple_host_executable: Path | None = None
    chord_estimator: ChordEstimator = ChordEstimator.CHORDINO
    btc_python: Path | None = None
    btc_checkpoint: Path | None = None
    btc_source: Path | None = None
    stage_module: str = "analysis.pipeline_cli"
    whisperx_model: str = "small"
    demucs_model: str = "htdemucs"
    preprocessing_timeout: float = 120.0
    chord_timeout: float = 500.0
    beat_timeout: float = 500.0
    separation_timeout: float = 1000.0
    lyric_timeout: float = 1800.0
    fusion_timeout: float = 120.0
    music_only_enabled: bool = False
    multilingual_lyrics_enabled: bool = False
    # Show non-English lyrics converted to Latin letters instead of their own
    # script. Off by default: songs are shown in the script they are sung in.
    romanize_lyrics: bool = False
    # Build non-English lyrics from the provider's time-synced lines when it has
    # them, instead of transcribing (Whisper is unreliable for e.g. Sinhala).
    synced_lyrics_enabled: bool = True
    # A song that is not in English gets lyrics only from a timed reference
    # (LRCLIB); with none, it is published as chords only. Speech recognition is
    # not trusted on other languages. Turn off to keep such transcripts.
    non_english_needs_reference: bool = True
    # Lyrics written in Devanagari are shown in English letters, spelled the way
    # Hindi is usually typed ("dil ka dariya").
    hindi_in_english_letters: bool = True
    # A non-English song whose reference has only plain (untimed) lyrics: align
    # the whole text to the vocals instead of giving up. Needs the MMS model.
    plain_alignment_enabled: bool = True
    # Align synced lyrics word by word to the vocals (MMS), instead of spreading
    # each line's words evenly. Falls back to the even split on any failure.
    mms_alignment_enabled: bool = True
    alignment_timeout: float = 900.0
    lrclib_reference_enabled: bool = False
    lrclib_timeout: float = DEFAULT_TIMEOUT_SECONDS
    lrclib_user_agent: str = DEFAULT_USER_AGENT
    stage_network_disabled: bool = False
    # Show 7, maj7, m7, sus2 and sus4 chords where BTC's large model and the
    # notes in the instrumental audio agree. Off by default. Needs the large
    # BTC checkpoint (btc_model_large_voca.pt); without it chords stay plain.
    chord_extensions_enabled: bool = False
    btc_large_checkpoint: Path | None = None
    chord_extensions_timeout: float = 300.0
    # Split the song into vocals and the rest from the stereo original (with
    # Demucs clipping each track instead of turning it down), and keep both as
    # tracks for the app's vocal volume control. The lyric stages still get
    # mono vocals at the usual path. Off here so the old mono split stays the
    # default for direct construction; the worker's environment turns it on.
    stereo_separation_enabled: bool = False

    @classmethod
    def local(cls) -> "AnalysisPipelineConfig":
        btc_python = _optional_path("CHORDSYNC_BTC_PYTHON")
        btc_checkpoint = _optional_path("CHORDSYNC_BTC_CHECKPOINT")
        btc_source = _optional_path("CHORDSYNC_BTC_SOURCE")
        estimator_text = os.getenv("CHORDSYNC_CHORD_ESTIMATOR", "btc")
        try:
            estimator = ChordEstimator(estimator_text)
        except ValueError as error:
            raise AnalysisPipelineError("chord estimator configuration is invalid") from error
        return cls(
            repo_root=_PROJECT_ROOT,
            workspace_root=_environment_path(
                "CHORDSYNC_WORKSPACE_ROOT",
                _PROJECT_ROOT / "storage/analysis_jobs",
            ),
            api_python=_environment_path(
                "CHORDSYNC_API_PYTHON",
                _PROJECT_ROOT / "backend/api/.venv-api/bin/python",
            ),
            beat_python=_environment_path(
                "CHORDSYNC_BEAT_PYTHON",
                _PROJECT_ROOT / "analysis/beats/.venv-beats/bin/python",
            ),
            whisperx_executable=_environment_path(
                "CHORDSYNC_WHISPERX_EXECUTABLE",
                _PROJECT_ROOT / "analysis/lyrics/.venv-whisperx/bin/whisperx",
            ),
            demucs_executable=_environment_path(
                "CHORDSYNC_DEMUCS_EXECUTABLE",
                _PROJECT_ROOT / "analysis/separation/.venv-separation/bin/demucs",
            ),
            vamp_simple_host_executable=_optional_executable(
                "CHORDSYNC_VAMP_SIMPLE_HOST",
                "vamp-simple-host",
            ),
            chord_estimator=estimator,
            btc_python=btc_python,
            btc_checkpoint=btc_checkpoint,
            btc_source=btc_source,
            music_only_enabled=(
                os.getenv("CHORDSYNC_MUSIC_ONLY_ENABLED", "").casefold()
                in {"1", "true", "yes"}
            ),
            multilingual_lyrics_enabled=(
                _enabled_by_default("CHORDSYNC_MULTILINGUAL_LYRICS_ENABLED")
            ),
            romanize_lyrics=(
                os.getenv("CHORDSYNC_ROMANIZE_LYRICS", "").casefold()
                in {"1", "true", "yes"}
            ),
            synced_lyrics_enabled=_enabled_by_default(
                "CHORDSYNC_SYNCED_LYRICS_ENABLED"
            ),
            non_english_needs_reference=_enabled_by_default(
                "CHORDSYNC_NON_ENGLISH_NEEDS_REFERENCE"
            ),
            hindi_in_english_letters=_enabled_by_default(
                "CHORDSYNC_HINDI_IN_ENGLISH_LETTERS"
            ),
            plain_alignment_enabled=_enabled_by_default(
                "CHORDSYNC_PLAIN_ALIGNMENT_ENABLED"
            ),
            mms_alignment_enabled=_enabled_by_default(
                "CHORDSYNC_MMS_ALIGNMENT_ENABLED"
            ),
            lrclib_reference_enabled=(
                os.getenv("CHORDSYNC_LRCLIB_REFERENCE_ENABLED", "").casefold()
                in {"1", "true", "yes"}
            ),
            lrclib_timeout=_positive_float_environment(
                "CHORDSYNC_LRCLIB_TIMEOUT",
                DEFAULT_TIMEOUT_SECONDS,
            ),
            lrclib_user_agent=os.getenv(
                "CHORDSYNC_LRCLIB_USER_AGENT",
                DEFAULT_USER_AGENT,
            ),
            stage_network_disabled=(
                os.getenv("CHORDSYNC_STAGE_NETWORK", "").casefold() == "disabled"
            ),
            chord_extensions_enabled=(
                os.getenv("CHORDSYNC_CHORD_EXTENSIONS_ENABLED", "").casefold()
                in {"1", "true", "yes"}
            ),
            # Beside the standard checkpoint unless told otherwise: that is where
            # the worker installs it.
            stereo_separation_enabled=_enabled_by_default(
                "CHORDSYNC_STEREO_SEPARATION_ENABLED"
            ),
            btc_large_checkpoint=_optional_path("CHORDSYNC_BTC_LARGE_CHECKPOINT")
            or (
                btc_checkpoint.with_name("btc_model_large_voca.pt")
                if btc_checkpoint is not None
                else None
            ),
        )


@dataclass(frozen=True)
class JobWorkspace:
    """Layout of one job's disposable working files."""

    root: Path
    demucs_model: str

    @property
    def normalized_audio(self) -> Path:
        return self.root / "normalized.wav"

    @property
    def chords(self) -> Path:
        return self.root / "chords.json"

    @property
    def chords_with_extensions(self) -> Path:
        return self.root / "chords_with_extensions.json"

    @property
    def instrumental(self) -> Path:
        """The song with the vocals taken out (made by the separation stage)."""
        return (
            self.separation_directory
            / self.demucs_model
            / self.normalized_audio.stem
            / "no_vocals.wav"
        )

    @property
    def btc_uncertainty(self) -> Path:
        return self.root / "btc_uncertainty.json"

    @property
    def chordino_diagnostic(self) -> Path:
        return self.root / "chordino_diagnostic.json"

    @property
    def practice_regions(self) -> Path:
        return self.root / "practice_regions.json"

    @property
    def beats(self) -> Path:
        return self.root / "beats.json"

    @property
    def separation_directory(self) -> Path:
        return self.root / "separated"

    @property
    def vocals(self) -> Path:
        return (
            self.separation_directory
            / self.demucs_model
            / self.normalized_audio.stem
            / "vocals.wav"
        )

    @property
    def stereo_source(self) -> Path:
        """The upload decoded to stereo, for the stereo split."""
        return self.root / "stereo_source.wav"

    @property
    def stereo_separation_directory(self) -> Path:
        return self.root / "separated_stereo"

    @property
    def stereo_vocals(self) -> Path:
        """The singing, in stereo: the app's vocal track."""
        return (
            self.stereo_separation_directory
            / self.demucs_model
            / self.stereo_source.stem
            / "vocals.wav"
        )

    @property
    def stereo_instrumental(self) -> Path:
        """The song without the singing, in stereo: the app's other track."""
        return self.stereo_vocals.with_name("no_vocals.wav")

    @property
    def whisperx_directory(self) -> Path:
        return self.root / "whisperx"

    @property
    def whisperx(self) -> Path:
        return self.whisperx_directory / f"{self.vocals.stem}.json"

    @property
    def timeline(self) -> Path:
        return self.root / "timeline.json"


@dataclass(frozen=True)
class AnalysisOutcome:
    """A finished analysis: the timeline plus optional lyrics diagnostics."""

    timeline: SharedTimeline
    reference_identity_confidence: IdentityConfidence | None = None
    lyrics_verification_diagnostics: LyricsVerificationDiagnostics | None = None
    lyrics_timing_provenance: tuple[CorrectionTimingProvenance, ...] = ()
    # The song's two stereo tracks for the vocal volume control, when made.
    playback_stems: "PlaybackStems | None" = None


@dataclass(frozen=True)
class PlaybackStems:
    """The singing and the rest, as WAV files in the job's workspace (deleted
    with it, so publish them before the workspace goes)."""

    vocals: Path
    instrumental: Path


@dataclass(frozen=True)
class _FusionLyrics:
    whisperx_path: Path
    verification: ProductionLyricsVerificationResult | None = None


def stereo_separation_command(
    demucs_executable: Path,
    demucs_model: str,
    workspace: JobWorkspace,
    *,
    device: str = "cpu",
) -> list[str]:
    """The Demucs run that splits the stereo original into the singing and the
    rest. Shared with the backfill script, so old songs get the same tracks."""
    return [
        str(demucs_executable),
        "-n",
        demucs_model,
        "--two-stems",
        "vocals",
        # Clip the odd peak rather than turning the whole track down, so the
        # two tracks add back up to the original's loudness.
        "--clip-mode",
        "clamp",
        "-d",
        device,
        "-o",
        str(workspace.stereo_separation_directory),
        str(workspace.stereo_source),
    ]


class RealAnalysisProcessor:
    def __init__(
        self,
        config: AnalysisPipelineConfig | None = None,
        runner: SubprocessRunner | None = None,
        reference_aligner: ReferenceAligner | None = None,
        model_installer: Callable[[AssetRole], None] | None = None,
    ) -> None:
        self._config = config or AnalysisPipelineConfig.local()
        self._runner = runner or LocalSubprocessRunner(
            offline_stage_environment(os.environ)
            if self._config.stage_network_disabled
            else None
        )
        self._reference_aligner = reference_aligner
        # Fetches an on-demand model asset (cloud worker). None means the
        # libraries find their models themselves (local development).
        self._model_installer = model_installer

    @property
    def workspace_root(self) -> Path:
        """Where each job's working folder (``<root>/<job_id>``) is created."""
        return self._config.workspace_root

    def process(
        self, input_path: Path, *, source_title: str | None = None
    ) -> SharedTimeline:
        return self.analyze(input_path, source_title=source_title).timeline

    def analyze(
        self, input_path: Path, *, source_title: str | None = None
    ) -> AnalysisOutcome:
        if not input_path.is_file():
            raise AnalysisPipelineError("input stage output is missing")
        self._require_configured_chord_estimator()

        job_id = input_path.parent.name
        reference = self._obtain_optional_lyrics_reference(
            input_path, job_id, source_title=source_title
        )
        workspace = self._create_workspace(job_id)

        self._run_preprocess(input_path, workspace)
        self._run_stage(
            "chords",
            self._chord_command(workspace.normalized_audio, workspace.chords),
            self._config.chord_timeout,
            workspace.chords,
        )
        self._run_beats(workspace)
        practice_regions = self._run_practice_regions(workspace, job_id)
        self._run_separation(workspace, input_path)
        fusion_chords = self._run_chord_extensions(workspace, job_id)
        if reference is None:
            # LRCLIB errors come and go. Several minutes have passed, so try once
            # more before falling back to speech recognition.
            reference = self._obtain_optional_lyrics_reference(
                input_path, job_id, second_attempt=True, source_title=source_title
            )
        self._run_lyrics(workspace, job_id, reference)
        self._remove_lyric_repetition_loops(workspace.whisperx, job_id)
        self._drop_unreliable_lyrics(workspace.whisperx, job_id, reference)
        with tempfile.TemporaryDirectory(
            prefix="chordsync-verified-lyrics-"
        ) as temporary_directory:
            lyrics = self._prepare_fusion_lyrics(
                reference,
                workspace,
                Path(temporary_directory),
                job_id,
            )
            self._run_fusion_stage(
                fusion_chords,
                workspace.beats,
                lyrics.whisperx_path,
                workspace.timeline,
                practice_regions,
            )

        verification = lyrics.verification
        return AnalysisOutcome(
            timeline=self._read_timeline(workspace.timeline),
            reference_identity_confidence=getattr(
                reference, "identity_confidence", None
            ),
            lyrics_verification_diagnostics=(
                verification.diagnostics if verification else None
            ),
            lyrics_timing_provenance=(
                verification.timing_provenance if verification else ()
            ),
            playback_stems=self._playback_stems(workspace),
        )

    def _playback_stems(self, workspace: JobWorkspace) -> PlaybackStems | None:
        if not self._config.stereo_separation_enabled:
            return None
        if not (
            workspace.stereo_vocals.is_file()
            and workspace.stereo_instrumental.is_file()
        ):
            return None
        return PlaybackStems(
            vocals=workspace.stereo_vocals,
            instrumental=workspace.stereo_instrumental,
        )

    def _require_configured_chord_estimator(self) -> None:
        if self._config.chord_estimator is not ChordEstimator.BTC:
            return
        if not all(
            (
                self._config.btc_python,
                self._config.btc_checkpoint,
                self._config.btc_source,
            )
        ):
            raise AnalysisPipelineError("BTC is not configured")

    def _create_workspace(self, job_id: str) -> JobWorkspace:
        workspace = JobWorkspace(
            self._config.workspace_root / job_id,
            self._config.demucs_model,
        )
        try:
            workspace.root.mkdir(parents=True, exist_ok=False)
        except OSError as error:
            raise AnalysisPipelineError("workspace stage failed") from error
        return workspace

    def _run_preprocess(self, input_path: Path, workspace: JobWorkspace) -> None:
        self._run_stage(
            "preprocess",
            self._module_command(
                self._config.api_python,
                "preprocess",
                input_path,
                workspace.normalized_audio,
            ),
            self._config.preprocessing_timeout,
            workspace.normalized_audio,
            json_output=False,
        )

    def _run_beats(self, workspace: JobWorkspace) -> None:
        self._run_stage(
            "beats",
            self._module_command(
                self._config.beat_python,
                "beats",
                workspace.normalized_audio,
                workspace.beats,
            ),
            self._config.beat_timeout,
            workspace.beats,
        )

    def _run_practice_regions(
        self,
        workspace: JobWorkspace,
        job_id: str,
    ) -> Path | None:
        """Optional MUSIC_ONLY diagnostics; returns the regions file if made."""
        if not self._config.music_only_enabled:
            logger.info("[job %s] music_only_enabled=false", job_id)
            return None
        if self._config.chord_estimator is not ChordEstimator.BTC:
            return None
        chordino_available = self._run_chordino_diagnostic(workspace, job_id)
        if not (
            _has_nonempty_json_list(workspace.btc_uncertainty)
            and chordino_available
        ):
            logger.warning(
                "[job %s] strumming suitability diagnostics unavailable; "
                "continuing without practice_regions",
                job_id,
            )
            return None
        produced = self._run_optional_stage(
            "strumming suitability",
            [
                str(self._config.api_python),
                "-m",
                self._config.stage_module,
                "strumming-suitability",
                "--chords",
                str(workspace.chords),
                "--chordino",
                str(workspace.chordino_diagnostic),
                "--beats",
                str(workspace.beats),
                "--uncertainty",
                str(workspace.btc_uncertainty),
                "--output",
                str(workspace.practice_regions),
            ],
            self._config.fusion_timeout,
            workspace.practice_regions,
        )
        return workspace.practice_regions if produced else None

    def _run_chordino_diagnostic(
        self,
        workspace: JobWorkspace,
        job_id: str,
    ) -> bool:
        if self._config.vamp_simple_host_executable is None:
            logger.warning(
                "[job %s] chordino diagnostic unavailable; "
                "vamp-simple-host was not found; continuing without "
                "practice_regions",
                job_id,
            )
            return False
        return self._run_optional_stage(
            "chordino diagnostic",
            [
                str(self._config.api_python),
                "-m",
                self._config.stage_module,
                "chordino-diagnostic",
                "--input",
                str(workspace.normalized_audio),
                "--output",
                str(workspace.chordino_diagnostic),
                "--executable",
                str(self._config.vamp_simple_host_executable),
            ],
            self._config.chord_timeout,
            workspace.chordino_diagnostic,
        )

    def _run_separation(self, workspace: JobWorkspace, input_path: Path) -> None:
        if self._config.stereo_separation_enabled:
            self._run_stereo_separation(workspace, input_path)
            return
        self._run_stage(
            "separate",
            [
                str(self._config.demucs_executable),
                "-n",
                self._config.demucs_model,
                "--two-stems",
                "vocals",
                "-d",
                "cpu",
                "-o",
                str(workspace.separation_directory),
                str(workspace.normalized_audio),
            ],
            self._config.separation_timeout,
            workspace.vocals,
            json_output=False,
        )

    def _run_stereo_separation(
        self, workspace: JobWorkspace, input_path: Path
    ) -> None:
        """One Demucs run on the stereo original serves both the lyrics and the
        app's vocal tracks. The lyric stages read the vocals mixed down to mono
        at the same path and in the same format as the mono split made."""
        self._run_stage(
            "stereo preprocess",
            self._module_command(
                self._config.api_python,
                "stereo-preprocess",
                input_path,
                workspace.stereo_source,
            ),
            self._config.preprocessing_timeout,
            workspace.stereo_source,
            json_output=False,
        )
        self._run_stage(
            "separate",
            stereo_separation_command(
                self._config.demucs_executable,
                self._config.demucs_model,
                workspace,
            ),
            self._config.separation_timeout,
            workspace.stereo_vocals,
            json_output=False,
        )
        for stereo, mono in (
            (workspace.stereo_vocals, workspace.vocals),
            (workspace.stereo_instrumental, workspace.instrumental),
        ):
            # The ordinary preprocess stage makes exactly the mono 44.1 kHz
            # 16-bit WAV the lyric stages read.
            self._run_stage(
                "mono mixdown",
                self._module_command(
                    self._config.api_python, "preprocess", stereo, mono
                ),
                self._config.preprocessing_timeout,
                mono,
                json_output=False,
            )

    def _run_chord_extensions(self, workspace: JobWorkspace, job_id: str) -> Path:
        """The chords file to publish: with 7th/sus chords added where trusted.

        Optional in every way. When switched off, not configured or failing, the
        plain chords are used, so a song never fails because of this step.
        """
        if not self._config.chord_extensions_enabled:
            return workspace.chords
        checkpoint = self._config.btc_large_checkpoint
        if (
            self._config.chord_estimator is not ChordEstimator.BTC
            or checkpoint is None
            or self._config.btc_python is None
            or self._config.btc_source is None
            or not workspace.instrumental.is_file()
        ):
            return self._extensions_unavailable(job_id, workspace)
        if not checkpoint.is_file() and self._model_installer is not None:
            # On a worker the large model is fetched (and verified) the first
            # time it is needed, like the multilingual aligner.
            try:
                self._model_installer(AssetRole.BTC_LARGE_CHECKPOINT)
            except Exception:
                logger.warning(
                    "[job %s] the large BTC model could not be installed", job_id
                )
        if not checkpoint.is_file():
            return self._extensions_unavailable(job_id, workspace)
        try:
            self._run_stage(
                "chord extensions",
                [
                    str(self._config.btc_python),
                    "-m",
                    self._config.stage_module,
                    "chord-extensions",
                    "--input",
                    str(workspace.normalized_audio),
                    "--stem",
                    str(workspace.instrumental),
                    "--chords",
                    str(workspace.chords),
                    "--large-checkpoint",
                    str(checkpoint),
                    "--source",
                    str(self._config.btc_source),
                    "--output",
                    str(workspace.chords_with_extensions),
                ],
                self._config.chord_extensions_timeout,
                workspace.chords_with_extensions,
            )
        except AnalysisPipelineError:
            logger.warning(
                "[job %s] chord extensions failed; using plain chords", job_id
            )
            return workspace.chords
        return workspace.chords_with_extensions

    @staticmethod
    def _extensions_unavailable(job_id: str, workspace: JobWorkspace) -> Path:
        logger.warning(
            "[job %s] chord extensions are on but not available; using plain chords",
            job_id,
        )
        return workspace.chords

    def _run_lyrics(
        self,
        workspace: JobWorkspace,
        job_id: str,
        reference: LyricsReferenceResult | None = None,
    ) -> None:
        if self._write_synced_transcript(workspace, job_id, reference):
            return
        if self._write_plain_aligned_transcript(workspace, job_id, reference):
            return
        lyrics_command = [
            str(self._config.whisperx_executable),
            str(workspace.vocals),
            "--model",
            self._config.whisperx_model,
        ]
        if not self._config.multilingual_lyrics_enabled:
            lyrics_command.extend(["--language", "en"])
        elif reference is not None and looks_english(reference.plain_lyrics):
            # Language detection can misjudge a quiet intro; the reference
            # lyrics are a better guide than the first 30 seconds of audio.
            logger.info("[job %s] reference lyrics are English; using language=en", job_id)
            lyrics_command.extend(["--language", "en"])
        lyrics_command.extend(
            [
                "--device",
                "cpu",
                "--compute_type",
                "int8",
                "--output_dir",
                str(workspace.whisperx_directory),
                "--output_format",
                "json",
                "--verbose",
                "False",
            ]
        )
        self._run_stage(
            "lyrics",
            lyrics_command,
            self._config.lyric_timeout,
            workspace.whisperx,
            retry_without_alignment=self._config.multilingual_lyrics_enabled,
        )
        if self._config.multilingual_lyrics_enabled:
            self._retry_misdetected_sinhala(
                lyrics_command,
                workspace.whisperx,
                job_id,
            )

    def _write_synced_transcript(
        self,
        workspace: JobWorkspace,
        job_id: str,
        reference: LyricsReferenceResult | None,
        *,
        replace_transcript: bool = False,
    ) -> bool:
        """Use the provider's synced lyrics instead of transcribing, if suitable.

        English songs are transcribed unless ``replace_transcript`` is set, which is
        done when the transcript turned out to disagree with the reference.
        """
        if (
            reference is None
            or not self._config.synced_lyrics_enabled
            or not self._config.multilingual_lyrics_enabled
            or not getattr(reference, "synced_lyrics", None)
            or (
                not replace_transcript
                and looks_english(getattr(reference, "plain_lyrics", ""))
            )
        ):
            return False
        lines = parse_synced_lyrics(reference.synced_lyrics)
        if timed_line_count(lines) < MINIMUM_TIMED_LINES:
            return False
        if self._config.hindi_in_english_letters and any(
            contains_devanagari(line.text) for line in lines
        ):
            lines = [
                SyncedLine(line.start, transliterate_hindi(line.text)) for line in lines
            ]
        started_at = time.monotonic()
        levels = vocal_activity(workspace.vocals)
        offset = estimate_offset(lines, levels) if levels else 0.0
        total = len(levels) * 0.05 if levels else None
        transcript = build_transcript(lines, offset, total)
        if not transcript["segments"]:
            return False
        try:
            workspace.whisperx.parent.mkdir(parents=True, exist_ok=True)
            workspace.whisperx.write_text(
                json.dumps(transcript, ensure_ascii=False), encoding="utf-8"
            )
        except OSError:
            return False
        logger.info(
            "[job %s] lyrics: built from synced reference, lines=%d offset=%+.2fs "
            "calibrated=%s in %.1fs",
            job_id,
            len(transcript["segments"]),
            offset,
            levels is not None,
            time.monotonic() - started_at,
        )
        self._align_synced_words(workspace, job_id)
        return True

    def _write_plain_aligned_transcript(
        self,
        workspace: JobWorkspace,
        job_id: str,
        reference: LyricsReferenceResult | None,
    ) -> bool:
        """Time a non-English song's plain reference lyrics against its vocals.

        Returns True when a transcript was written, which spares the speech
        recogniser: either the aligned lyrics, or none at all when they do not fit.
        """
        plain = getattr(reference, "plain_lyrics", None) if reference else None
        if (
            not self._config.plain_alignment_enabled
            or not self._config.multilingual_lyrics_enabled
            or not self._config.non_english_needs_reference
            or not plain
            or not reference_is_non_english(plain)
        ):
            return False
        if self._config.hindi_in_english_letters and contains_devanagari(plain):
            plain = transliterate_hindi(plain)
        lines = parse_plain_lines(plain)
        if len(lines) < MINIMUM_PLAIN_LINES or sum(map(len, lines)) < MINIMUM_PLAIN_WORDS:
            return False
        lyrics_path = workspace.whisperx.with_suffix(".plain.txt")
        aligned_path = workspace.whisperx.with_suffix(".plain.json")
        accepted = False
        reason = "the alignment could not run"
        try:
            lyrics_path.parent.mkdir(parents=True, exist_ok=True)
            lyrics_path.write_text(
                "\n".join(" ".join(line) for line in lines), encoding="utf-8"
            )
            if self._model_installer is not None:
                self._model_installer(AssetRole.ALIGNMENT_MMS)
            self._run_stage(
                "align_plain",
                [
                    str(self._config.whisperx_executable.parent / "python"),
                    "-m",
                    "analysis.lyrics.plain_alignment",
                    "--audio",
                    str(workspace.vocals),
                    "--lyrics",
                    str(lyrics_path),
                    "--output",
                    str(aligned_path),
                ],
                self._config.alignment_timeout,
                aligned_path,
            )
            result = json.loads(aligned_path.read_text(encoding="utf-8"))
            mean_score = float(result.get("alignment_mean_score", 0.0))
            low_share = float(result.get("alignment_low_score_share", 1.0))
            accepted, reason = plain_alignment_is_trustworthy(mean_score, low_share)
            logger.info(
                "[job %s] lyrics decision: path=%s plain reference aligned, "
                "mean_score=%.3f low_score_share=%.3f lines=%d (%s)",
                job_id,
                "aligned" if accepted else "none",
                mean_score,
                low_share,
                len(lines),
                reason,
            )
            if accepted:
                workspace.whisperx.parent.mkdir(parents=True, exist_ok=True)
                workspace.whisperx.write_text(
                    json.dumps(result, ensure_ascii=False), encoding="utf-8"
                )
                return True
        except (
            AnalysisPipelineError,
            AnalysisStageTimeout,
            OSError,
            ValueError,
            ModelBootstrapError,
        ):
            logger.warning("[job %s] plain lyrics alignment unavailable", job_id)
        # The reference is not in English and could not be fitted to the audio: the
        # speech recogniser would only invent words, so publish chords only.
        logger.info(
            "[job %s] lyrics dropped as unreliable (%s); publishing chords only",
            job_id,
            reason,
        )
        workspace.whisperx.parent.mkdir(parents=True, exist_ok=True)
        workspace.whisperx.write_text(
            json.dumps(without_lyrics({"language": "aligned"}), ensure_ascii=False),
            encoding="utf-8",
        )
        return True

    def _align_synced_words(self, workspace: JobWorkspace, job_id: str) -> None:
        """Replace the even word split by real word times, or keep it on failure."""
        if not self._config.mms_alignment_enabled:
            return
        aligned_path = workspace.whisperx.with_suffix(".aligned.json")
        try:
            if self._model_installer is not None:
                started_at = time.monotonic()
                self._model_installer(AssetRole.ALIGNMENT_MMS)
                logger.info(
                    "[job %s] alignment model ready in %.1fs",
                    job_id,
                    time.monotonic() - started_at,
                )
            self._run_stage(
                "align",
                [
                    str(self._config.whisperx_executable.parent / "python"),
                    "-m",
                    "analysis.lyrics.mms_alignment",
                    "--audio",
                    str(workspace.vocals),
                    "--transcript",
                    str(workspace.whisperx),
                    "--output",
                    str(aligned_path),
                ],
                self._config.alignment_timeout,
                aligned_path,
            )
            aligned_path.replace(workspace.whisperx)
        except (AnalysisPipelineError, AnalysisStageTimeout, OSError, ModelBootstrapError):
            logger.warning(
                "[job %s] word alignment unavailable; keeping the even word split",
                job_id,
            )

    def _remove_lyric_repetition_loops(self, whisperx_path: Path, job_id: str) -> None:
        """Drop Whisper repetition loops before anything reads the transcript."""
        try:
            transcript = json.loads(whisperx_path.read_text(encoding="utf-8"))
            report = remove_repetition_loops(transcript)
            if report.removed_words:
                whisperx_path.write_text(
                    json.dumps(transcript, ensure_ascii=False), encoding="utf-8"
                )
        except (OSError, ValueError, TypeError, AttributeError):
            logger.warning("[job %s] lyric repetition check skipped", job_id)
            return
        if report.removed_words:
            logger.info(
                "[job %s] removed %d words from %d repeated lyric loops",
                job_id,
                report.removed_words,
                report.loops,
            )

    def _prepare_fusion_lyrics(
        self,
        reference: LyricsReferenceResult | None,
        workspace: JobWorkspace,
        temporary_directory: Path,
        job_id: str,
    ) -> _FusionLyrics:
        lyrics = self._verify_optional_lyrics(
            reference,
            workspace.whisperx,
            temporary_directory / "vocals.verified.json",
            workspace.vocals,
            job_id,
        )
        lyrics = self._apply_lyrics_decision(lyrics, reference, workspace, job_id)
        if not self._config.multilingual_lyrics_enabled:
            return lyrics
        return replace(
            lyrics,
            whisperx_path=self._romanize_optional_lyrics(
                lyrics.whisperx_path,
                temporary_directory / "vocals.romanized.json",
                job_id,
            ),
        )

    @staticmethod
    def _read_timeline(timeline_path: Path) -> SharedTimeline:
        try:
            payload = json.loads(timeline_path.read_text(encoding="utf-8"))
            return SharedTimeline.model_validate(payload)
        except (OSError, json.JSONDecodeError, ValidationError) as error:
            raise AnalysisPipelineError("fuse stage produced an invalid timeline") from error

    def _obtain_optional_lyrics_reference(
        self,
        input_path: Path,
        job_id: str,
        *,
        second_attempt: bool = False,
        source_title: str | None = None,
    ) -> LyricsReferenceResult | None:
        if not self._config.lrclib_reference_enabled:
            return None
        try:
            reference = obtain_lrclib_reference(
                input_path,
                transport=LrclibTransport(
                    user_agent=self._config.lrclib_user_agent,
                    timeout_seconds=self._config.lrclib_timeout,
                ),
                source_title=source_title,
            )
        except Exception as error:
            logger.warning(
                "[job %s] optional lyrics reference unavailable (%s); continuing",
                job_id,
                type(error).__name__,
            )
            return None
        if second_attempt:
            if reference is not None:
                logger.info("[job %s] lyrics reference matched on the second try", job_id)
            return reference
        logger.info(
            "[job %s] optional lyrics reference %s; continuing with WhisperX",
            job_id,
            "matched" if reference is not None else "unavailable",
        )
        return reference

    def _verify_optional_lyrics(
        self,
        reference: LyricsReferenceResult | None,
        whisperx_path: Path,
        verified_whisperx_path: Path,
        audio_path: Path,
        job_id: str,
    ) -> _FusionLyrics:
        if reference is None:
            return _FusionLyrics(whisperx_path)
        verification: ProductionLyricsVerificationResult | None = None
        try:
            whisperx_result = json.loads(whisperx_path.read_text(encoding="utf-8"))
            language = str(whisperx_result.get("language", "")).casefold()
            if (
                self._config.multilingual_lyrics_enabled
                and whisperx_needs_romanization(whisperx_result)
            ):
                logger.info(
                    "[job %s] lyrics reference verification skipped for "
                    "language=%s",
                    job_id,
                    language or "unknown",
                )
                return _FusionLyrics(whisperx_path)
            aligner = self._reference_aligner or WhisperXReferenceAligner(
                python_executable=(
                    self._config.whisperx_executable.parent / "python"
                ),
                repo_root=self._config.repo_root,
                timeout_seconds=self._config.lyric_timeout,
            )
            verification = verify_and_correct_whisperx(
                whisperx_result,
                reference.plain_lyrics,
                audio_path,
                aligner,
            )
            diagnostics = verification.diagnostics
            logger.info(
                "[job %s] lyrics verification: matches=%d substitutions=%d "
                "insertions=%d deletions=%d candidates=%d forced_candidates=%d "
                "aligned=%d reconciliation_candidates=%d accepted=%d rejected=%d "
                "alignment_failures=%d safety_rejections=%d raw_wer=%.4f "
                "corrected_wer=%.4f",
                job_id,
                diagnostics.matches,
                diagnostics.substitutions,
                diagnostics.insertions,
                diagnostics.deletions,
                diagnostics.verified_candidates,
                diagnostics.forced_alignment_candidates,
                diagnostics.forced_alignment_successes,
                diagnostics.reconciliation_candidates,
                diagnostics.accepted_corrections,
                diagnostics.rejected_corrections,
                diagnostics.forced_alignment_failures,
                diagnostics.safety_rejections,
                diagnostics.raw_wer,
                diagnostics.corrected_wer,
            )
            if not verification.changed:
                return _FusionLyrics(whisperx_path, verification)
            verified_whisperx_path.write_text(
                json.dumps(verification.whisperx_result, indent=2),
                encoding="utf-8",
            )
            return _FusionLyrics(verified_whisperx_path, verification)
        except Exception as error:
            logger.warning(
                "[job %s] optional lyrics verification unavailable (%s); "
                "continuing with WhisperX",
                job_id,
                type(error).__name__,
            )
            return _FusionLyrics(whisperx_path, verification)

    def _romanize_optional_lyrics(
        self,
        whisperx_path: Path,
        romanized_whisperx_path: Path,
        job_id: str,
    ) -> Path:
        try:
            whisperx_result = json.loads(whisperx_path.read_text(encoding="utf-8"))
            if not whisperx_needs_romanization(whisperx_result):
                return whisperx_path
            if self._config.romanize_lyrics:
                prepared = romanize_whisperx_result(whisperx_result)
                outcome = "romanized"
            else:
                prepared = add_approximate_word_timings(whisperx_result)
                outcome = "kept in native script"
            romanized_whisperx_path.write_text(
                json.dumps(prepared, ensure_ascii=False, indent=2),
                encoding="utf-8",
            )
            logger.info("[job %s] multilingual lyrics %s", job_id, outcome)
            return romanized_whisperx_path
        except (OSError, json.JSONDecodeError, TypeError, ValueError):
            logger.warning(
                "[job %s] multilingual lyrics romanization unavailable; "
                "continuing with native lyrics",
                job_id,
            )
            return whisperx_path

    def _retry_misdetected_sinhala(
        self,
        lyrics_command: list[str],
        whisperx_path: Path,
        job_id: str,
    ) -> None:
        try:
            result = json.loads(whisperx_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            return
        if str(result.get("language", "")).casefold() != "sa":
            return
        text = " ".join(
            str(segment.get("text", ""))
            for segment in result.get("segments", [])
            if isinstance(segment, dict)
        )
        if not any("\u0d80" <= character <= "\u0dff" for character in text):
            return
        logger.info(
            "[job %s] Sinhala script detected after Sanskrit classification; "
            "retrying with language=si",
            job_id,
        )
        self._run_stage(
            "lyrics",
            [*lyrics_command, "--language", "si", "--no_align"],
            self._config.lyric_timeout,
            whisperx_path,
        )

    def _run_fusion_stage(
        self,
        chord_path: Path,
        beat_path: Path,
        whisperx_path: Path,
        timeline_path: Path,
        practice_regions_path: Path | None,
    ) -> None:
        command = [
            str(self._config.api_python),
            "-m",
            self._config.stage_module,
            "fuse",
            "--chords",
            str(chord_path),
            "--beats",
            str(beat_path),
            "--whisperx",
            str(whisperx_path),
            "--lyric-source",
            self._lyric_source_label(whisperx_path),
            "--output",
            str(timeline_path),
        ]
        if practice_regions_path is not None:
            command.extend(["--practice-regions", str(practice_regions_path)])
        self._run_stage(
            "fuse",
            command,
            self._config.fusion_timeout,
            timeline_path,
        )

    def _drop_unreliable_lyrics(
        self,
        whisperx_path: Path,
        job_id: str,
        reference: LyricsReferenceResult | None = None,
    ) -> None:
        """Publish chords only when a transcript is unusable.

        Lyrics built from a synced reference are always kept. A transcript labelled
        English is judged by its vocabulary; any other language by its script and
        repetition.
        """
        try:
            transcript = json.loads(whisperx_path.read_text(encoding="utf-8"))
            if transcript.get("language") == "synced":
                return
            # A non-English song gets lyrics only from a timed reference.
            reason = (
                non_english_without_timed_lyrics_reason(
                    transcript,
                    reference_plain_lyrics=getattr(reference, "plain_lyrics", None)
                    if reference is not None
                    else None,
                )
                if self._config.non_english_needs_reference
                else None
            )
            if reason is None:
                reason = (
                    unreliable_reason(transcript)
                    if whisperx_needs_romanization(transcript)
                    else english_vocabulary_reason(transcript)
                )
            mean_score, scored_words = mean_word_score(transcript)
            logger.info(
                "[job %s] transcript confidence: language=%s mean_word_score=%s "
                "scored_words=%d reference=%s",
                job_id,
                transcript.get("language"),
                "n/a" if mean_score is None else f"{mean_score:.3f}",
                scored_words,
                "yes" if reference is not None else "no",
            )
            if reason is None and reference is None:
                # Nothing to check the words against: trust the recogniser's own
                # confidence.
                reason = low_confidence_reason(transcript)
            if reason is None:
                return
            whisperx_path.write_text(
                json.dumps(without_lyrics(transcript), ensure_ascii=False),
                encoding="utf-8",
            )
        except (OSError, ValueError, TypeError, AttributeError):
            return
        logger.info(
            "[job %s] lyrics dropped as unreliable (%s); publishing chords only",
            job_id,
            reason,
        )

    def _apply_lyrics_decision(
        self,
        lyrics: _FusionLyrics,
        reference: LyricsReferenceResult | None,
        workspace: JobWorkspace,
        job_id: str,
    ) -> _FusionLyrics:
        """Keep the transcript, swap in the reference lyrics, or publish none.

        Runs only when the transcript was compared with a reference. The outcome and
        the numbers behind it are logged for every song.
        """
        verification = lyrics.verification
        if reference is None or verification is None:
            return lyrics
        diagnostics = verification.diagnostics
        compared = (
            diagnostics.matches + diagnostics.substitutions + diagnostics.deletions
        )
        timed = timed_line_count(
            parse_synced_lyrics(getattr(reference, "synced_lyrics", None))
        )
        decision = decide_with_reference(
            error_rate=diagnostics.corrected_wer,
            compared_words=compared,
            reference_is_timed=timed >= MINIMUM_TIMED_LINES,
        )
        logger.info(
            "[job %s] lyrics decision: path=%s wer=%.4f compared_words=%d "
            "timed_reference_lines=%d (%s)",
            job_id,
            decision.path.value,
            diagnostics.corrected_wer,
            compared,
            timed,
            decision.reason,
        )
        if decision.path is LyricsPath.TRANSCRIPT:
            return lyrics
        try:
            transcribed = lyrics.whisperx_path.read_text(encoding="utf-8")
            workspace.whisperx.with_suffix(".transcribed.json").write_text(
                transcribed, encoding="utf-8"
            )
            if decision.path is LyricsPath.REFERENCE and self._write_synced_transcript(
                workspace, job_id, reference, replace_transcript=True
            ):
                return _FusionLyrics(workspace.whisperx)
            workspace.whisperx.write_text(
                json.dumps(without_lyrics(json.loads(transcribed)), ensure_ascii=False),
                encoding="utf-8",
            )
        except (OSError, ValueError, TypeError, AttributeError):
            logger.warning("[job %s] lyrics decision could not be applied", job_id)
            return lyrics
        logger.info("[job %s] lyrics dropped; publishing chords only", job_id)
        return _FusionLyrics(workspace.whisperx)

    def _lyric_source_label(self, whisperx_path: Path) -> str:
        """Say where the lyrics came from: transcription or synced reference."""
        try:
            language = json.loads(whisperx_path.read_text(encoding="utf-8")).get(
                "language"
            )
        except (OSError, ValueError, AttributeError):
            language = None
        if language == "synced":
            return "lrclib-synced"
        if language == "aligned":
            return "lrclib-aligned"
        if language == "unreliable":
            return "none"
        return f"whisperx-{self._config.whisperx_model}"

    def _module_command(
        self,
        interpreter: Path,
        stage: str,
        input_path: Path,
        output_path: Path,
    ) -> list[str]:
        return [
            str(interpreter),
            "-m",
            self._config.stage_module,
            stage,
            "--input",
            str(input_path),
            "--output",
            str(output_path),
        ]

    def _chord_command(self, input_path: Path, output_path: Path) -> list[str]:
        if self._config.chord_estimator is ChordEstimator.CHORDINO:
            return self._module_command(
                self._config.api_python, "chords", input_path, output_path
            )
        command = [
            str(self._config.btc_python),
            "-m",
            self._config.stage_module,
            "btc-chords",
            "--input",
            str(input_path),
            "--output",
            str(output_path),
            "--checkpoint",
            str(self._config.btc_checkpoint),
            "--source",
            str(self._config.btc_source),
        ]
        if self._config.music_only_enabled:
            command.extend(
                [
                    "--uncertainty-output",
                    str(output_path.with_name("btc_uncertainty.json")),
                ]
            )
        return command

    def _run_optional_stage(
        self,
        stage: str,
        argv: list[str],
        timeout: float,
        expected_output: Path,
    ) -> bool:
        try:
            self._run_stage(stage, argv, timeout, expected_output)
        except AnalysisPipelineError:
            logger.warning(
                "[job %s] strumming suitability diagnostics unavailable; "
                "continuing without practice_regions",
                self._job_id_for(expected_output),
            )
            return False
        return True

    def _run_stage(
        self,
        stage: str,
        argv: list[str],
        timeout: float,
        expected_output: Path,
        json_output: bool = True,
        retry_without_alignment: bool = False,
    ) -> None:
        job_id = self._job_id_for(expected_output)
        prefix = f"[job {job_id}] {stage}"
        logger.info("%s: started", prefix)
        started_at = time.monotonic()
        try:
            result = self._runner.run(
                argv,
                cwd=self._config.repo_root,
                timeout=timeout,
            )
        except SubprocessRunnerTimeout as error:
            logger.warning("%s: timed out", prefix)
            raise AnalysisStageTimeout(f"{stage} stage timed out") from error
        except OSError as error:
            logger.warning("%s: could not start", prefix)
            raise AnalysisPipelineError(f"{stage} stage could not start") from error
        elapsed = time.monotonic() - started_at
        if (
            result.returncode != 0
            and retry_without_alignment
            and _is_missing_alignment_model(result.stderr)
            and "--no_align" not in argv
        ):
            logger.info(
                "%s: alignment model unavailable; retrying with segment timing",
                prefix,
            )
            try:
                result = self._runner.run(
                    [*argv, "--no_align"],
                    cwd=self._config.repo_root,
                    timeout=timeout,
                )
            except SubprocessRunnerTimeout as error:
                logger.warning("%s: fallback timed out", prefix)
                raise AnalysisStageTimeout(f"{stage} stage timed out") from error
            except OSError as error:
                logger.warning("%s: fallback could not start", prefix)
                raise AnalysisPipelineError(f"{stage} stage could not start") from error
            elapsed = time.monotonic() - started_at
        if result.returncode != 0:
            logger.warning("%s: failed\n%s", prefix, _loggable_stderr(result.stderr))
            raise AnalysisPipelineError(f"{stage} stage failed")
        if not expected_output.is_file() or expected_output.stat().st_size == 0:
            logger.warning("%s: output is missing", prefix)
            raise AnalysisPipelineError(f"{stage} stage output is missing")
        if json_output:
            try:
                json.loads(expected_output.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError) as error:
                logger.warning("%s: output is malformed", prefix)
                raise AnalysisPipelineError(
                    f"{stage} stage output is malformed"
                ) from error
        logger.info("%s: finished in %.1fs", prefix, elapsed)

    def _job_id_for(self, expected_output: Path) -> str:
        try:
            return expected_output.relative_to(self._config.workspace_root).parts[0]
        except ValueError:
            return "unknown"


def _optional_path(name: str) -> Path | None:
    value = os.getenv(name)
    return Path(value).expanduser() if value else None


def _environment_path(name: str, default: Path) -> Path:
    value = os.getenv(name)
    return Path(value).expanduser() if value else default


_MISSING_ALIGNMENT_MESSAGES = (
    # WhisperX has no default aligner for the language.
    "No default align-model for language:",
    # It has one, but it is not in the offline model release (the worker cannot
    # download it), e.g. a wrong language guess such as Nynorsk.
    "The chosen align_model",
    "could not be found in huggingface",
)


_MAX_LOGGED_STDERR_CHARACTERS = 4000


def _loggable_stderr(stderr: str) -> str:
    """The end of a stage's stderr, safe to put in the worker log.

    Decoder and model output can repeat text taken from the uploaded file (tags,
    names). Only the last part is kept (that is where a failure is explained),
    control characters are replaced, and every line is indented so a line in the
    file cannot pass for one of the worker's own ``[job ...]`` log lines.
    """
    tail = (stderr or "")[-_MAX_LOGGED_STDERR_CHARACTERS:]
    cleaned = "".join(
        character if character in "\n\t" or character.isprintable() else "?"
        for character in tail
    )
    return "\n".join(f"    | {line}" for line in cleaned.splitlines())


def _is_missing_alignment_model(stderr: str) -> bool:
    return any(message in stderr for message in _MISSING_ALIGNMENT_MESSAGES)


def _enabled_by_default(name: str) -> bool:
    value = os.getenv(name)
    return value is None or value.casefold() in {"1", "true", "yes"}


def _optional_executable(environment_name: str, command: str) -> Path | None:
    configured = os.getenv(environment_name)
    if configured:
        return Path(configured).expanduser()
    discovered = shutil.which(command)
    return Path(discovered) if discovered else None


def _positive_float_environment(name: str, default: float) -> float:
    try:
        value = float(os.getenv(name, str(default)))
    except ValueError:
        return default
    return value if value > 0 else default


def _has_nonempty_json_list(path: Path) -> bool:
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return False
    return isinstance(payload, list) and bool(payload)
