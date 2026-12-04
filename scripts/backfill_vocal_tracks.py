"""Give the songs already in the library their two vocal tracks, so the app's
vocal volume control works on them too.

    python -m scripts.backfill_vocal_tracks --bucket BUCKET              # dry run
    python -m scripts.backfill_vocal_tracks --bucket BUCKET --execute \\
        --device mps --job JOB_ID                                        # one song
    python -m scripts.backfill_vocal_tracks --bucket BUCKET --execute \\
        --device mps                                                     # the rest

For each finished song without vocal tracks it downloads the original upload
(or, if that is gone, the playback audio), splits it exactly as the worker does
(stereo, Demucs with ``--clip-mode clamp``), encodes the singing and the rest as
192 kbps stereo MP3s, stores them as ``jobs/<id>/playback/vocals.mp3`` and
``instrumental.mp3``, and records both on the song.

Only those two fields (and the record's version) change: the song's chords,
lyrics, timeline and audio are never touched. A dry run lists the songs and
does no splitting. Running it again skips songs that already have tracks.
Splitting is heavy: songs are done one at a time.
"""

from __future__ import annotations

import argparse
import hashlib
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any, Callable

MAX_AUDIO_BYTES = 60 * 1024 * 1024
# The app refuses a download bigger than this.
MAX_TRACK_BYTES = 30 * 1024 * 1024
SEPARATION_TIMEOUT_SECONDS = 1800
_SAFE_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9-]{7,63}$")

Splitter = Callable[[Path, Path], "tuple[Path, Path]"]
Encoder = Callable[[Path], bytes]


class BackfillError(Exception):
    pass


def track_keys(job_id: str) -> tuple[str, str]:
    """Where the worker keeps the two tracks (see ArtifactKeyFactory)."""
    from backend.api.app.services.artifact_storage import ArtifactKeyFactory

    keys = ArtifactKeyFactory()
    return (
        keys.playback_vocals(job_id).value,
        keys.playback_instrumental(job_id).value,
    )


def split_like_the_worker(device: str) -> Splitter:
    """The worker's stereo split: the same preprocessing, the same Demucs run."""

    def split(source: Path, folder: Path) -> tuple[Path, Path]:
        from analysis.preprocessing.audio_preprocessor import preprocess_audio
        from backend.api.app.services.real_analysis_processor import (
            AnalysisPipelineConfig,
            JobWorkspace,
            stereo_separation_command,
        )

        config = AnalysisPipelineConfig.local()
        workspace = JobWorkspace(folder, config.demucs_model)
        preprocess_audio(source, workspace.stereo_source, channels=2)
        result = subprocess.run(
            stereo_separation_command(
                config.demucs_executable,
                config.demucs_model,
                workspace,
                device=device,
            ),
            capture_output=True,
            timeout=SEPARATION_TIMEOUT_SECONDS,
            check=False,
        )
        if result.returncode != 0:
            raise BackfillError("the split failed")
        if not (
            workspace.stereo_vocals.is_file() and workspace.stereo_instrumental.is_file()
        ):
            raise BackfillError("the split made no tracks")
        return workspace.stereo_vocals, workspace.stereo_instrumental

    return split


def _default_encoder(path: Path) -> bytes:
    from analysis.preprocessing.playback_encoder import encode_stem

    return encode_stem(path)


def _own_key(item: dict, field: str, job_id: str) -> str | None:
    value = item.get(field)
    if isinstance(value, str) and value.startswith(f"jobs/{job_id}/"):
        return value
    return None


def _source_key(item: dict, s3: Any, bucket: str, job_id: str) -> str:
    """The original upload when it is still there, else the playback audio."""
    source = _own_key(item, "source_object_key", job_id)
    if source is not None:
        try:
            s3.head_object(Bucket=bucket, Key=source)
            return source
        except Exception:  # noqa: BLE001 - gone or unreadable: use the playback copy
            pass
    playback = _own_key(item, "playback_object_key", job_id)
    if playback is None:
        raise BackfillError(f"{job_id}: no stored audio in its own folder")
    return playback


def process(
    item: dict,
    s3: Any,
    table: Any,
    bucket: str,
    workdir: Path,
    *,
    execute: bool,
    split: Splitter | None = None,
    encode: Encoder = _default_encoder,
) -> str:
    """One song. Returns what happened: "has tracks", "hidden", "would split",
    "stored" or "changed meanwhile"."""
    job_id = str(item.get("job_id", ""))
    if not _SAFE_ID.match(job_id):
        raise BackfillError(f"{job_id!r}: not a job id")
    if item.get("status") != "completed":
        raise BackfillError(f"{job_id}: not a finished song")
    if item.get("superseded_by"):
        return "hidden"  # a duplicate nobody sees
    if item.get("vocals_object_key") and item.get("instrumental_object_key"):
        return "has tracks"
    source_key = _source_key(item, s3, bucket, job_id)
    if not execute:
        return "would split"

    head = s3.head_object(Bucket=bucket, Key=source_key)
    if int(head.get("ContentLength", 0)) > MAX_AUDIO_BYTES:
        raise BackfillError(f"{job_id}: audio is unexpectedly large")
    folder = workdir / job_id
    folder.mkdir(parents=True, exist_ok=True)
    try:
        audio = folder / f"source{Path(source_key).suffix}"
        s3.download_file(bucket, source_key, str(audio))
        vocals_wav, instrumental_wav = (split or split_like_the_worker("cpu"))(
            audio, folder
        )
        tracks = (encode(vocals_wav), encode(instrumental_wav))
        for content in tracks:
            if not content or len(content) > MAX_TRACK_BYTES:
                raise BackfillError(f"{job_id}: a track came out the wrong size")

        keys = track_keys(job_id)
        for key, content in zip(keys, tracks):
            s3.put_object(
                Bucket=bucket,
                Key=key,
                Body=content,
                ContentType="audio/mpeg",
                ServerSideEncryption="AES256",
                Metadata={"sha256": hashlib.sha256(content).hexdigest()},
            )
        version = int(item.get("version", 0))
        try:
            table.update_item(
                Key={"PK": f"JOB#{job_id}"},
                UpdateExpression=(
                    "SET vocals_object_key = :v, instrumental_object_key = :i, "
                    "#version = :next"
                ),
                # Only if nothing else changed the song since it was read; the
                # version moves on, so a stale save elsewhere fails rather than
                # quietly dropping the tracks.
                ConditionExpression=(
                    "attribute_exists(PK) AND #s = :completed AND #version = :version"
                ),
                ExpressionAttributeNames={"#s": "status", "#version": "version"},
                ExpressionAttributeValues={
                    ":v": keys[0],
                    ":i": keys[1],
                    ":completed": "completed",
                    ":version": version,
                    ":next": version + 1,
                },
            )
        except Exception as error:  # noqa: BLE001
            code = getattr(error, "response", {}).get("Error", {}).get("Code")
            if code == "ConditionalCheckFailedException":
                return "changed meanwhile"  # run again to pick it up
            raise
        return "stored"
    finally:
        for path in sorted(folder.rglob("*"), reverse=True):
            path.unlink() if path.is_file() else path.rmdir()
        folder.rmdir()


def completed_items(table: Any) -> list[dict]:
    items: list[dict] = []
    token = None
    while True:
        request: dict[str, Any] = {
            "FilterExpression": "#s = :c",
            "ExpressionAttributeNames": {"#s": "status"},
            "ExpressionAttributeValues": {":c": "completed"},
        }
        if token:
            request["ExclusiveStartKey"] = token
        page = table.scan(**request)
        items.extend(page.get("Items", []))
        token = page.get("LastEvaluatedKey")
        if not token:
            return items


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument("--bucket", required=True)
    parser.add_argument("--table", default="chordsync-demo-jobs")
    parser.add_argument("--execute", action="store_true")
    parser.add_argument("--job", help="only this song")
    parser.add_argument("--limit", type=int, help="stop after this many splits")
    parser.add_argument(
        "--device", default="cpu", help="Demucs device: cpu, or mps on a Mac"
    )
    args = parser.parse_args(argv)

    import boto3

    session = boto3.session.Session(region_name="ap-southeast-1")
    table = session.resource("dynamodb").Table(args.table)
    s3 = session.client("s3")
    split = split_like_the_worker(args.device)
    counts: dict[str, int] = {}
    splits = 0
    items = sorted(completed_items(table), key=lambda i: str(i.get("job_id")))
    if args.job:
        items = [i for i in items if i.get("job_id") == args.job]
    with tempfile.TemporaryDirectory(prefix="chordsync-vocal-tracks-") as tmp:
        for item in items:
            if args.limit is not None and splits >= args.limit:
                break
            try:
                outcome = process(
                    item, s3, table, args.bucket, Path(tmp),
                    execute=args.execute, split=split,
                )
            except Exception as error:  # noqa: BLE001 - report, carry on
                outcome = "failed"
                print(f"  ({error})")
            if outcome in {"stored", "would split", "failed", "changed meanwhile"}:
                splits += 1
            counts[outcome] = counts.get(outcome, 0) + 1
            print(f"{outcome:17} {item.get('job_id')} {item.get('title')!r}", flush=True)
    print(counts)
    if not args.execute:
        print("Dry run: nothing was split or stored. Add --execute to do it.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
