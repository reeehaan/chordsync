"""Vocal tracks: links to a song's singing and the song without it, so the app
can turn the vocals up and down."""

from __future__ import annotations

import pytest

from backend.api.app.routers import analysis_jobs
from backend.api.app.services.artifact_storage import ArtifactKeyFactory
from backend.api.app.services.cloud_job import CloudJobRecord
from tests.test_cognito_auth import SUB_A, SUB_B
from tests.test_private_analyses import _as, _tag
from tests.test_private_analyses import env  # noqa: F401 - fixture
from tests.test_shared_library_api import seed


@pytest.fixture(autouse=True)
def _reset():
    for provider in (analysis_jobs._runtime_config, analysis_jobs._cloud_application):
        provider.cache_clear()
    yield
    for provider in (analysis_jobs._runtime_config, analysis_jobs._cloud_application):
        provider.cache_clear()


def _give_tracks(env, job_id: str) -> None:
    keys = ArtifactKeyFactory()
    vocals = keys.playback_vocals(job_id)
    instrumental = keys.playback_instrumental(job_id)
    env.artifacts.put_bytes(vocals, b"ID3 vocals", content_type="audio/mpeg")
    env.artifacts.put_bytes(instrumental, b"ID3 band", content_type="audio/mpeg")
    _tag(
        env,
        job_id,
        vocals_object_key=vocals.value,
        instrumental_object_key=instrumental.value,
    )


def test_tracks_live_next_to_the_songs_playback_file():
    keys = ArtifactKeyFactory()
    assert keys.playback_vocals("abc").value == "jobs/abc/playback/vocals.mp3"
    assert (
        keys.playback_instrumental("abc").value
        == "jobs/abc/playback/instrumental.mp3"
    )


def test_the_library_says_which_songs_have_vocal_tracks(env):
    seed(env, "with", title="With", age_minutes=1)
    seed(env, "without", title="Without", age_minutes=2)
    _give_tracks(env, "with")

    songs = {s["title"]: s for s in env.client.get("/analysis/library").json()["songs"]}
    assert songs["With"]["has_vocal_tracks"] is True
    assert songs["Without"]["has_vocal_tracks"] is False


def test_a_library_song_gives_short_lived_links_to_both_tracks(env):
    seed(env, "song")
    _give_tracks(env, "song")

    response = env.client_b.get("/analysis/library/song/vocal-tracks")
    assert response.status_code == 200
    body = response.json()
    assert "jobs/song/playback/vocals.mp3" in body["vocals"]["url"]
    assert "jobs/song/playback/instrumental.mp3" in body["instrumental"]["url"]
    for track in (body["vocals"], body["instrumental"]):
        assert track["url"].startswith("https://")
        assert track["expires_in_seconds"] == 600
        assert track["file_type"] == "mp3"


def test_a_song_without_tracks_says_so(env):
    seed(env, "old-song")
    response = env.client.get("/analysis/library/old-song/vocal-tracks")
    assert response.status_code == 404
    assert response.json()["error"]["code"] == "vocal_tracks_not_found"


def test_an_unknown_song_is_not_found(env):
    response = env.client.get("/analysis/library/missing/vocal-tracks")
    assert response.status_code == 404
    assert response.json()["error"]["code"] == "song_not_found"


def test_tracks_outside_the_songs_own_folder_are_never_signed(env):
    seed(env, "tricky")
    _tag(
        env,
        "tricky",
        vocals_object_key="jobs/someone-else/playback/vocals.mp3",
        instrumental_object_key="jobs/tricky/playback/instrumental.mp3",
    )
    env.uploads.presign_requests.clear()

    response = env.client.get("/analysis/library/tricky/vocal-tracks")
    assert response.status_code == 404
    assert env.uploads.presign_requests == []
    songs = env.client.get("/analysis/library").json()["songs"]
    assert songs[0]["has_vocal_tracks"] is False


def test_vocal_tracks_need_a_token(env):
    seed(env, "song")
    _give_tracks(env, "song")
    assert env.anonymous.get("/analysis/library/song/vocal-tracks").status_code == 401
    assert env.anonymous.get("/analysis/mine/song/vocal-tracks").status_code == 401


def test_your_own_song_gives_its_tracks_to_you_and_nobody_else(env):
    seed(env, "alice-song", owner=f"cognito:{SUB_A}")
    _give_tracks(env, "alice-song")
    alice, bob = _as(env, SUB_A), _as(env, SUB_B)

    assert alice.get("/analysis/mine").json()["songs"][0]["has_vocal_tracks"] is True
    assert alice.get("/analysis/mine/alice-song/vocal-tracks").status_code == 200
    for other in (bob, env.client):
        response = other.get("/analysis/mine/alice-song/vocal-tracks")
        assert response.status_code == 404
        assert response.json()["error"]["code"] == "song_not_found"
    # Nor through the shared library: a private song is not in it.
    assert bob.get("/analysis/library/alice-song/vocal-tracks").status_code == 404


def test_the_job_record_keeps_the_track_keys():
    from datetime import datetime, timezone

    now = datetime.now(timezone.utc)
    record = CloudJobRecord(
        job_id="abc",
        title="Song",
        created_at=now,
        updated_at=now,
        vocals_object_key="jobs/abc/playback/vocals.mp3",
        instrumental_object_key="jobs/abc/playback/instrumental.mp3",
    )
    restored = CloudJobRecord.from_dict(record.to_dict())
    assert restored.vocals_object_key == "jobs/abc/playback/vocals.mp3"
    assert restored.instrumental_object_key == "jobs/abc/playback/instrumental.mp3"
    assert restored.has_vocal_tracks

    older = record.to_dict()
    del older["vocals_object_key"], older["instrumental_object_key"]
    assert not CloudJobRecord.from_dict(older).has_vocal_tracks
