from __future__ import annotations

import logging
from dataclasses import dataclass

from backend.api.app.services.artifact_storage import (
    ArtifactKey,
    ArtifactKeyFactory,
    ArtifactRole,
    ArtifactStorage,
)
from backend.api.app.services.cloud_job import CloudJobRecord, CloudJobStatus
from backend.api.app.services.cloud_job_repository import CloudJobRepository

logger = logging.getLogger(__name__)


class PublicationError(RuntimeError):
    pass


@dataclass(frozen=True)
class PublicationRequest:
    job_id: str
    playback_bytes: bytes
    playback_extension: str
    playback_content_type: str
    timeline_bytes: bytes
    # The song's singing and the rest as MP3s, for the app's vocal volume
    # control. Both or neither; optional, and never a reason to fail.
    vocals_bytes: bytes | None = None
    instrumental_bytes: bytes | None = None


class AnalysisResultPublisher:
    def __init__(
        self,
        repository: CloudJobRepository,
        storage: ArtifactStorage,
        key_factory: ArtifactKeyFactory | None = None,
    ) -> None:
        self._repository = repository
        self._storage = storage
        self._keys = key_factory or ArtifactKeyFactory()

    def publish(self, request: PublicationRequest) -> CloudJobRecord:
        job = self._repository.get(request.job_id)
        if job is None:
            raise PublicationError("Job does not exist")
        if job.status is CloudJobStatus.COMPLETED:
            if self._required_artifacts_exist(job):
                return job
            raise PublicationError("Completed job is missing retained artifacts")
        if job.status is not CloudJobStatus.PROCESSING:
            raise PublicationError("Job is not processing")

        playback_key = self._keys.playback(
            job.job_id,
            request.playback_extension,
        )
        timeline_key = self._keys.timeline(job.job_id)
        self._storage.put_bytes(
            playback_key,
            request.playback_bytes,
            content_type=request.playback_content_type,
        )
        # Before the timeline, which marks the job finished: a finished job
        # never points at tracks that are not there yet.
        vocal_keys = self._publish_vocal_tracks(job.job_id, request)
        self._storage.put_bytes(
            timeline_key,
            request.timeline_bytes,
            content_type="application/json",
        )
        if not self._storage.exists(playback_key) or not self._storage.exists(
            timeline_key
        ):
            raise PublicationError("Required retained artifacts are unavailable")

        job.playback_object_key = playback_key.value
        job.timeline_object_key = timeline_key.value
        if vocal_keys is not None:
            job.vocals_object_key = vocal_keys[0].value
            job.instrumental_object_key = vocal_keys[1].value
        job.error_code = None
        job.error_message = None
        job.transition_to(CloudJobStatus.COMPLETED, stage="published")
        self._repository.save(job, expected_status=CloudJobStatus.PROCESSING)
        return job

    def _publish_vocal_tracks(
        self, job_id: str, request: PublicationRequest
    ) -> tuple[ArtifactKey, ArtifactKey] | None:
        """Stores both vocal tracks, or neither. A failure only costs the song
        its vocal control; the analysis is still published."""
        if not request.vocals_bytes or not request.instrumental_bytes:
            return None
        keys = (
            self._keys.playback_vocals(job_id),
            self._keys.playback_instrumental(job_id),
        )
        try:
            for key, content in zip(
                keys, (request.vocals_bytes, request.instrumental_bytes)
            ):
                self._storage.put_bytes(key, content, content_type="audio/mpeg")
            if not all(self._storage.exists(key) for key in keys):
                raise PublicationError("vocal tracks are not readable back")
        except Exception:  # noqa: BLE001 - the song must publish regardless
            logger.warning(
                "job %s: vocal tracks could not be stored; publishing without them",
                job_id,
            )
            return None
        return keys

    def _required_artifacts_exist(self, job: CloudJobRecord) -> bool:
        if not job.playback_object_key or not job.timeline_object_key:
            return False
        return self._storage.exists(
            ArtifactKey(
                role=ArtifactRole.PLAYBACK_AUDIO,
                value=job.playback_object_key,
            )
        ) and self._storage.exists(
            ArtifactKey(
                role=ArtifactRole.TIMELINE_RESULT,
                value=job.timeline_object_key,
            )
        )
