"""The worker keeps a song's vocal and instrumental tracks for the app's vocal
volume control, from one stereo split that also feeds the lyrics."""

from __future__ import annotations

import dataclasses
import shutil
import subprocess
from pathlib import Path

import pytest

from analysis.preprocessing.playback_encoder import encode_stem
from backend.api.app.services.analysis_job_dispatcher import QueueBackedDispatcher
from backend.api.app.services.analysis_job_queue import InMemoryAnalysisJobQueue
from backend.api.app.services.analysis_worker_consumer import (
    AnalysisWorkerConsumer,
    WorkerOutcome,
)
from backend.api.app.services.artifact_cleanup import ArtifactCleanup
from backend.api.app.services.artifact_storage import (
    ArtifactKeyFactory,
    ArtifactRole,
    LocalArtifactStorage,
)
from backend.api.app.services.cloud_job import CloudJobStatus, new_cloud_job
from backend.api.app.services.cloud_job_repository import InMemoryCloudJobRepository
from backend.api.app.services.real_analysis_processor import (
    AnalysisOutcome,
    AnalysisPipelineConfig,
    PlaybackStems,
    RealAnalysisProcessor,
)
from backend.api.app.services.result_publication import AnalysisResultPublisher
from backend.api.app.services.source_materialization import SourceMaterializer
from tests.test_cloud_worker_dispatch import _timeline
from tests.test_real_analysis_processor import (  # noqa: F401 - fixture
    SYNTHETIC_TIMELINE,
    FakePipelineRunner,
    processor_context,
)

KEYS = ArtifactKeyFactory()


# --- the split ------------------------------------------------------------


def test_stereo_split_feeds_lyrics_and_keeps_both_tracks(processor_context):
    config, input_path = processor_context
    config = dataclasses.replace(config, stereo_separation_enabled=True)
    runner = FakePipelineRunner()
    processor = RealAnalysisProcessor(config, runner)

    outcome = processor.analyze(input_path)

    # The timeline comes out exactly as with the mono split.
    assert outcome.timeline.model_dump(mode="json") == SYNTHETIC_TIMELINE
    stages = [runner._stage(call.argv) for call in runner.calls]
    assert stages == [
        "preprocess",
        "chords",
        "beats",
        "stereo-preprocess",
        "separate",
        "preprocess",
        "preprocess",
        "lyrics",
        "fuse",
    ]
    # Chords and beats still read the mono full mix.
    normalized = str(config.workspace_root / "job-one" / "normalized.wav")
    for call in runner.calls[1:3]:
        assert call.argv[call.argv.index("--input") + 1] == normalized

    stereo, demucs, vocals_mix, band_mix, whisperx = runner.calls[3:8]
    assert stereo.argv[stereo.argv.index("--input") + 1] == str(input_path)
    assert demucs.argv[demucs.argv.index("--clip-mode") + 1] == "clamp"
    assert demucs.argv[-1].endswith("stereo_source.wav")
    # The lyrics read the mono mix-down at the usual path.
    workspace = config.workspace_root / "job-one"
    usual_vocals = workspace / "separated/htdemucs/normalized/vocals.wav"
    assert vocals_mix.argv[vocals_mix.argv.index("--output") + 1] == str(
        usual_vocals
    )
    assert band_mix.argv[band_mix.argv.index("--output") + 1].endswith(
        "separated/htdemucs/normalized/no_vocals.wav"
    )
    assert whisperx.argv[1] == str(usual_vocals)

    stems = outcome.playback_stems
    assert stems is not None
    assert stems.vocals.name == "vocals.wav"
    assert stems.instrumental.name == "no_vocals.wav"
    assert "separated_stereo" in str(stems.vocals)
    assert stems.vocals.is_file() and stems.instrumental.is_file()


def test_with_the_switch_off_the_old_mono_split_runs(processor_context):
    config, input_path = processor_context
    runner = FakePipelineRunner()

    outcome = RealAnalysisProcessor(config, runner).analyze(input_path)

    stages = [runner._stage(call.argv) for call in runner.calls]
    assert "stereo-preprocess" not in stages
    demucs = next(c for c in runner.calls if runner._stage(c.argv) == "separate")
    assert "--clip-mode" not in demucs.argv
    assert demucs.argv[-1].endswith("normalized.wav")
    assert outcome.playback_stems is None


def test_the_worker_turns_the_stereo_split_on_unless_told_not_to(monkeypatch):
    monkeypatch.delenv("CHORDSYNC_STEREO_SEPARATION_ENABLED", raising=False)
    assert AnalysisPipelineConfig.local().stereo_separation_enabled
    monkeypatch.setenv("CHORDSYNC_STEREO_SEPARATION_ENABLED", "false")
    assert not AnalysisPipelineConfig.local().stereo_separation_enabled


def test_a_failed_stereo_split_fails_the_analysis_like_before(processor_context):
    config, input_path = processor_context
    config = dataclasses.replace(config, stereo_separation_enabled=True)
    runner = FakePipelineRunner(failing_stage="separate")
    with pytest.raises(Exception, match="separate"):
        RealAnalysisProcessor(config, runner).analyze(input_path)


# --- publishing -----------------------------------------------------------


class StemProcessor:
    """Like the real processor: an outcome with the two track files."""

    def __init__(self, folder: Path) -> None:
        self.folder = folder

    def analyze(self, path, source_title=None):
        self.folder.mkdir(parents=True, exist_ok=True)
        vocals = self.folder / "vocals.wav"
        band = self.folder / "no_vocals.wav"
        vocals.write_bytes(b"vocals wav")
        band.write_bytes(b"band wav")
        return AnalysisOutcome(
            timeline=_timeline(),
            playback_stems=PlaybackStems(vocals=vocals, instrumental=band),
        )

    def process(self, path, source_title=None):  # pragma: no cover - unused
        return self.analyze(path).timeline


class RecordingStorage(LocalArtifactStorage):
    def __init__(self, root, *, fail_role_name: str | None = None):
        super().__init__(root)
        self.order: list[str] = []
        self.fail_name = fail_role_name

    def put_bytes(self, key, content, *, content_type):
        name = key.value.rsplit("/", 1)[-1]
        if name == self.fail_name:
            raise OSError("storage hiccup")
        self.order.append(name)
        super().put_bytes(key, content, content_type=content_type)


def _consumer(tmp_path, *, storage=None, stem_encoder=None):
    repository = InMemoryCloudJobRepository()
    storage = storage or RecordingStorage(tmp_path / "objects")
    queue = InMemoryAnalysisJobQueue()
    source = KEYS.source("job-one", ".mp3")
    storage.put_bytes(source, b"exact source bytes", content_type="audio/mpeg")
    job = new_cloud_job("job-one", "Song")
    job.source_object_key = source.value
    job.transition_to(CloudJobStatus.AWAITING_UPLOAD)
    repository.add(job)
    QueueBackedDispatcher(repository, storage, queue).dispatch(job.job_id)
    workspaces = tmp_path / "workspaces"
    consumer = AnalysisWorkerConsumer(
        queue,
        repository,
        storage,
        SourceMaterializer(storage, workspaces),
        StemProcessor(workspaces / "job-one" / "stems"),
        AnalysisResultPublisher(repository, storage),
        ArtifactCleanup(workspaces, storage),
        stem_encoder=stem_encoder or (lambda path: b"MP3 " + path.read_bytes()),
    )
    return repository, storage, consumer


def test_both_tracks_are_published_before_the_timeline(tmp_path):
    repository, storage, consumer = _consumer(tmp_path)

    assert consumer.process_once() is WorkerOutcome.COMPLETED

    job = repository.get("job-one")
    assert job.status is CloudJobStatus.COMPLETED
    assert job.vocals_object_key == "jobs/job-one/playback/vocals.mp3"
    assert job.instrumental_object_key == "jobs/job-one/playback/instrumental.mp3"
    assert storage.read_bytes(KEYS.playback_vocals("job-one")) == b"MP3 vocals wav"
    assert (
        storage.read_bytes(KEYS.playback_instrumental("job-one")) == b"MP3 band wav"
    )
    order = storage.order
    assert order.index("vocals.mp3") < order.index("timeline.json")
    assert order.index("instrumental.mp3") < order.index("timeline.json")
    # The workspace (with the WAVs) is still cleaned up.
    assert not (tmp_path / "workspaces" / "job-one").exists()


def test_a_track_that_cannot_be_encoded_never_fails_the_song(tmp_path):
    def broken(path):
        raise RuntimeError("encoder down")

    repository, storage, consumer = _consumer(tmp_path, stem_encoder=broken)

    assert consumer.process_once() is WorkerOutcome.COMPLETED
    job = repository.get("job-one")
    assert job.status is CloudJobStatus.COMPLETED
    assert job.vocals_object_key is None and job.instrumental_object_key is None
    assert job.timeline_object_key and job.playback_object_key


def test_a_track_that_cannot_be_stored_never_fails_the_song(tmp_path):
    storage = RecordingStorage(tmp_path / "objects", fail_role_name="instrumental.mp3")
    repository, storage, consumer = _consumer(tmp_path, storage=storage)

    assert consumer.process_once() is WorkerOutcome.COMPLETED
    job = repository.get("job-one")
    assert job.status is CloudJobStatus.COMPLETED
    # Both or neither: one track alone is not recorded.
    assert job.vocals_object_key is None and job.instrumental_object_key is None


def test_without_a_stem_encoder_songs_publish_as_before(tmp_path):
    repository, storage, consumer = _consumer(tmp_path)
    consumer._stem_encoder = None
    assert consumer.process_once() is WorkerOutcome.COMPLETED
    assert repository.get("job-one").vocals_object_key is None
    assert "vocals.mp3" not in storage.order


# --- real FFmpeg --------------------------------------------------------

needs_ffmpeg = pytest.mark.skipif(
    shutil.which("ffmpeg") is None, reason="ffmpeg is not installed"
)


def _tone(path: Path, channels: int) -> None:
    subprocess.run(
        [
            "ffmpeg", "-loglevel", "error", "-y", "-f", "lavfi",
            "-i", "sine=frequency=440:duration=2", "-ac", str(channels),
            str(path),
        ],
        check=True,
    )


def _channels(path: Path) -> int:
    out = subprocess.run(
        [
            "ffprobe", "-v", "error", "-show_entries", "stream=channels",
            "-of", "csv=p=0", str(path),
        ],
        capture_output=True,
        text=True,
        check=True,
    ).stdout
    return int(out.strip())


@needs_ffmpeg
def test_a_track_is_encoded_as_a_stereo_mp3(tmp_path):
    wav = tmp_path / "vocals.wav"
    _tone(wav, 2)
    mp3 = tmp_path / "out.mp3"
    mp3.write_bytes(encode_stem(wav))
    assert mp3.read_bytes()[:3] == b"ID3" or mp3.read_bytes()[0] == 0xFF
    assert _channels(mp3) == 2


@needs_ffmpeg
def test_stereo_preprocess_keeps_two_channels_and_mono_stays_mono(tmp_path):
    from analysis.preprocessing.audio_preprocessor import preprocess_audio

    source = tmp_path / "song.wav"
    _tone(source, 2)
    stereo = preprocess_audio(source, tmp_path / "stereo.wav", channels=2)
    mono = preprocess_audio(source, tmp_path / "mono.wav")
    assert _channels(stereo) == 2
    assert _channels(mono) == 1
