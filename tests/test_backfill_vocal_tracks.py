"""Backfilling vocal tracks: only finished songs, only their own folder, only
the two track fields, once."""

from __future__ import annotations

import hashlib

import pytest

from scripts.backfill_vocal_tracks import (
    MAX_TRACK_BYTES,
    BackfillError,
    process,
    track_keys,
)

JOB = "11111111-1111-4111-8111-111111111111"


class FakeS3:
    def __init__(self, *, size=1000, missing=()):
        self.size, self.missing = size, set(missing)
        self.puts, self.downloads = [], []

    def head_object(self, Bucket, Key):
        if Key in self.missing:
            raise KeyError("404")
        return {"ContentLength": self.size}

    def download_file(self, bucket, key, dest):
        self.downloads.append(key)
        open(dest, "wb").write(b"audio")

    def put_object(self, **kwargs):
        self.puts.append(kwargs)


class ConditionFailed(Exception):
    response = {"Error": {"Code": "ConditionalCheckFailedException"}}


class FakeTable:
    def __init__(self, *, fail=None):
        self.updates, self.fail = [], fail

    def update_item(self, **kwargs):
        if self.fail:
            raise self.fail
        self.updates.append(kwargs)


def _item(**extra):
    return {
        "job_id": JOB,
        "status": "completed",
        "version": 7,
        "source_object_key": f"jobs/{JOB}/source/input.mp3",
        "playback_object_key": f"jobs/{JOB}/playback/audio.mp3",
        **extra,
    }


def _split(calls):
    def split(source, folder):
        calls.append(source)
        vocals, band = folder / "vocals.wav", folder / "no_vocals.wav"
        vocals.write_bytes(b"vocals")
        band.write_bytes(b"band")
        return vocals, band

    return split


def _encode(path):
    return b"MP3 " + path.read_bytes()


def run(item, s3, table, tmp_path, *, execute=True, calls=None, encode=_encode):
    return process(
        item, s3, table, "bucket", tmp_path,
        execute=execute, split=_split(calls if calls is not None else []),
        encode=encode,
    )


def test_both_tracks_are_stored_where_the_worker_keeps_them(tmp_path):
    s3, table, calls = FakeS3(), FakeTable(), []

    assert run(_item(), s3, table, tmp_path, calls=calls) == "stored"

    vocals_key, band_key = track_keys(JOB)
    assert vocals_key == f"jobs/{JOB}/playback/vocals.mp3"
    assert band_key == f"jobs/{JOB}/playback/instrumental.mp3"
    assert [p["Key"] for p in s3.puts] == [vocals_key, band_key]
    for put in s3.puts:
        assert put["ContentType"] == "audio/mpeg"
        assert put["ServerSideEncryption"] == "AES256"
        assert put["Metadata"]["sha256"] == hashlib.sha256(put["Body"]).hexdigest()
    assert s3.puts[0]["Body"] == b"MP3 vocals"
    # Split from the original upload, the best copy there is.
    assert s3.downloads == [f"jobs/{JOB}/source/input.mp3"]
    assert calls[0].suffix == ".mp3"
    assert list(tmp_path.iterdir()) == []  # working files removed


def test_only_the_two_track_fields_and_the_version_change(tmp_path):
    s3, table = FakeS3(), FakeTable()
    run(_item(), s3, table, tmp_path)

    update = table.updates[0]
    assert update["Key"] == {"PK": f"JOB#{JOB}"}
    assert update["UpdateExpression"] == (
        "SET vocals_object_key = :v, instrumental_object_key = :i, #version = :next"
    )
    assert "#version = :version" in update["ConditionExpression"]
    assert "#s = :completed" in update["ConditionExpression"]
    values = update["ExpressionAttributeValues"]
    assert values[":version"] == 7 and values[":next"] == 8


def test_a_dry_run_splits_stores_and_changes_nothing(tmp_path):
    s3, table, calls = FakeS3(), FakeTable(), []
    assert run(_item(), s3, table, tmp_path, execute=False, calls=calls) == (
        "would split"
    )
    assert calls == [] and s3.puts == [] and s3.downloads == []
    assert table.updates == []


def test_a_song_with_tracks_is_left_alone(tmp_path):
    s3, table, calls = FakeS3(), FakeTable(), []
    item = _item(
        vocals_object_key=f"jobs/{JOB}/playback/vocals.mp3",
        instrumental_object_key=f"jobs/{JOB}/playback/instrumental.mp3",
    )
    assert run(item, s3, table, tmp_path, calls=calls) == "has tracks"
    assert calls == [] and s3.puts == [] and table.updates == []


def test_a_hidden_duplicate_is_skipped(tmp_path):
    s3, table = FakeS3(), FakeTable()
    assert run(_item(superseded_by="other"), s3, table, tmp_path) == "hidden"
    assert s3.puts == []


def test_without_the_upload_it_splits_the_playback_copy(tmp_path):
    s3 = FakeS3(missing={f"jobs/{JOB}/source/input.mp3"})
    run(_item(), s3, FakeTable(), tmp_path)
    assert s3.downloads == [f"jobs/{JOB}/playback/audio.mp3"]


@pytest.mark.parametrize(
    "item",
    [
        _item(job_id="../evil"),
        _item(status="processing"),
        _item(source_object_key=None, playback_object_key="jobs/other/playback/a.mp3"),
    ],
)
def test_odd_records_are_refused(tmp_path, item):
    with pytest.raises(BackfillError):
        run(item, FakeS3(), FakeTable(), tmp_path)


def test_a_source_outside_the_songs_folder_is_never_used(tmp_path):
    s3 = FakeS3()
    run(_item(source_object_key="jobs/other/source/input.mp3"), s3, FakeTable(), tmp_path)
    assert s3.downloads == [f"jobs/{JOB}/playback/audio.mp3"]


def test_an_oversized_download_is_refused(tmp_path):
    with pytest.raises(BackfillError, match="large"):
        run(_item(), FakeS3(size=10**9), FakeTable(), tmp_path)


def test_a_bad_track_stores_nothing(tmp_path):
    s3, table = FakeS3(), FakeTable()
    with pytest.raises(BackfillError, match="size"):
        run(_item(), s3, table, tmp_path, encode=lambda p: b"x" * (MAX_TRACK_BYTES + 1))
    assert s3.puts == [] and table.updates == []
    assert list(tmp_path.iterdir()) == []


def test_a_song_changed_meanwhile_is_reported_not_overwritten(tmp_path):
    table = FakeTable(fail=ConditionFailed())
    assert run(_item(), FakeS3(), table, tmp_path) == "changed meanwhile"


def test_any_other_write_error_is_raised(tmp_path):
    with pytest.raises(RuntimeError):
        run(_item(), FakeS3(), FakeTable(fail=RuntimeError("throttled")), tmp_path)
