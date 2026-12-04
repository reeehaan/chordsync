from __future__ import annotations

import json
import logging
import time
from contextlib import AbstractContextManager
from enum import Enum
from pathlib import Path
from typing import Callable

from backend.api.app.services.analysis_job_queue import (
    AnalysisJobQueue,
    QueueDelivery,
)
from backend.api.app.services.analysis_processor import AnalysisProcessor
from backend.api.app.services.artifact_cleanup import ArtifactCleanup
from backend.api.app.services.artifact_storage import (
    ArtifactKey,
    ArtifactRole,
    ArtifactStorage,
    SourceChangedError,
)
from backend.api.app.services.aws_errors import (
    CloudProviderError,
    CloudProviderErrorKind,
)
from backend.api.app.services.cloud_job import CloudJobRecord, CloudJobStatus
from backend.api.app.services.cloud_job_repository import (
    CloudJobRepository,
    JobWriteConflictError,
)
from backend.api.app.services.playback_audio import PlaybackAudio, original_playback
from backend.api.app.services.result_publication import (
    AnalysisResultPublisher,
    PublicationRequest,
)
from backend.api.app.services.source_materialization import SourceMaterializer
from backend.api.app.services.visibility_heartbeat import VisibilityHeartbeat


HeartbeatFactory = Callable[[QueueDelivery], AbstractContextManager[object]]


# The API is still saving its own bookkeeping on a job (marking it dispatched) at
# the moment a warm worker, already polling, picks up its message. The claim then
# collides. Collisions are short, so try again almost at once instead of handing
# the message back for a minute.
CLAIM_ATTEMPTS = 4
CLAIM_RETRY_DELAY_SECONDS = 0.5
CLAIM_CONFLICT_RELEASE_SECONDS = 5


logger = logging.getLogger(__name__)

class WorkerOutcome(str, Enum):
    EMPTY = "empty"
    COMPLETED = "completed"
    ACKNOWLEDGED_STALE = "acknowledged_stale"
    RELEASED_BUSY = "released_busy"
    RETRY_SCHEDULED = "retry_scheduled"
    FAILED_PERMANENTLY = "failed_permanently"


class NonRetryableWorkerError(RuntimeError):
    pass


class AnalysisWorkerConsumer:
    def __init__(
        self,
        queue: AnalysisJobQueue,
        repository: CloudJobRepository,
        storage: ArtifactStorage,
        materializer: SourceMaterializer,
        processor: AnalysisProcessor,
        publisher: AnalysisResultPublisher,
        cleanup: ArtifactCleanup,
        *,
        heartbeat_factory: HeartbeatFactory | None = None,
        playback_encoder: Callable[[Path, bytes], PlaybackAudio] = original_playback,
        stem_encoder: Callable[[Path], bytes] | None = None,
        sleep: Callable[[float], None] = time.sleep,
    ) -> None:
        self._sleep = sleep
        self._playback_encoder = playback_encoder
        # Encodes a vocal-control track; None publishes songs without them.
        self._stem_encoder = stem_encoder
        self._queue = queue
        self._repository = repository
        self._storage = storage
        self._materializer = materializer
        self._processor = processor
        self._publisher = publisher
        self._cleanup = cleanup
        self._heartbeat_factory: HeartbeatFactory = heartbeat_factory or (
            lambda delivery: VisibilityHeartbeat(queue, delivery)
        )

    def process_once(self) -> WorkerOutcome:
        delivery = self._queue.receive()
        if delivery is None:
            return WorkerOutcome.EMPTY
        for attempt in range(CLAIM_ATTEMPTS):
            job = self._repository.get(delivery.descriptor.job_id)
            if job is None:
                self._queue.acknowledge(delivery)
                return WorkerOutcome.ACKNOWLEDGED_STALE
            if delivery.descriptor.source_artifact_key != job.source_object_key:
                self._queue.acknowledge(delivery)
                return WorkerOutcome.ACKNOWLEDGED_STALE
            if job.status is CloudJobStatus.COMPLETED:
                if self._retained_artifacts_exist(job):
                    self._queue.acknowledge(delivery)
                    return WorkerOutcome.ACKNOWLEDGED_STALE
                self._queue.release(delivery)
                return WorkerOutcome.RELEASED_BUSY
            if job.status in {
                CloudJobStatus.CANCELLED,
                CloudJobStatus.EXPIRED,
            }:
                self._queue.acknowledge(delivery)
                return WorkerOutcome.ACKNOWLEDGED_STALE
            if job.status is CloudJobStatus.PROCESSING:
                self._queue.release(delivery, visibility_timeout_seconds=60)
                return WorkerOutcome.RELEASED_BUSY
            if job.status is not CloudJobStatus.QUEUED:
                self._queue.acknowledge(delivery)
                return WorkerOutcome.ACKNOWLEDGED_STALE

            try:
                job.dispatch_pending = False
                job.transition_to(CloudJobStatus.PROCESSING, stage="materializing")
                self._repository.save(job, expected_status=CloudJobStatus.QUEUED)
            except JobWriteConflictError:
                if attempt + 1 < CLAIM_ATTEMPTS:
                    # Look at the job again: if it is still queued, claim it.
                    self._sleep(CLAIM_RETRY_DELAY_SECONDS * (attempt + 1))
                    continue
                self._queue.release(
                    delivery, visibility_timeout_seconds=CLAIM_CONFLICT_RELEASE_SECONDS
                )
                return WorkerOutcome.RELEASED_BUSY
            return self._process_claimed(delivery, job)
        raise AssertionError("unreachable")

    def _process_claimed(
        self,
        delivery: QueueDelivery,
        job: CloudJobRecord,
    ) -> WorkerOutcome:
        try:
            # The heartbeat covers only the claimed PROCESSING work. It is
            # stopped (and joined) before any acknowledge or release below.
            with self._heartbeat_factory(delivery):
                outcome = self._analyze_and_publish(delivery, job)
            if outcome is WorkerOutcome.RELEASED_BUSY:
                self._queue.release(delivery, visibility_timeout_seconds=60)
            else:
                self._queue.acknowledge(delivery)
            return outcome
        except Exception as error:
            return self._handle_failure(delivery, job, error)
        finally:
            self._cleanup.delete_workspace(job.job_id)

    def _analyze_and_publish(
        self,
        delivery: QueueDelivery,
        job: CloudJobRecord,
    ) -> WorkerOutcome:
        try:
            source = self._materializer.materialize(
                job.job_id,
                delivery.descriptor.source_artifact_key,
                expected_etag=job.source_etag,
            )
        except SourceChangedError:
            logger.warning(
                "job %s: the uploaded file changed after it was validated; refusing it",
                job.job_id,
            )
            raise
        # The real processor also hands back the song's vocal-control tracks;
        # simpler processors only give the timeline.
        analyze = getattr(self._processor, "analyze", None)
        if callable(analyze):
            outcome = analyze(source.path, source_title=job.title)
            timeline, stems = outcome.timeline, outcome.playback_stems
        else:
            timeline = self._processor.process(source.path, source_title=job.title)
            stems = None
        latest = self._repository.get(job.job_id)
        if latest is None or latest.status is CloudJobStatus.CANCELLED:
            return WorkerOutcome.ACKNOWLEDGED_STALE
        if latest.status is not CloudJobStatus.PROCESSING:
            return WorkerOutcome.RELEASED_BUSY
        playback = self._playback_encoder(source.path, source.content)
        vocals, instrumental = self._encode_stems(job.job_id, stems)
        self._publisher.publish(
            PublicationRequest(
                job_id=job.job_id,
                playback_bytes=playback.content,
                playback_extension=playback.extension,
                playback_content_type=playback.content_type,
                timeline_bytes=json.dumps(
                    timeline.model_dump(mode="json"),
                    separators=(",", ":"),
                ).encode("utf-8"),
                vocals_bytes=vocals,
                instrumental_bytes=instrumental,
            )
        )
        return WorkerOutcome.COMPLETED

    def _encode_stems(
        self, job_id: str, stems: object | None
    ) -> tuple[bytes | None, bytes | None]:
        """Both tracks as MP3s, or neither: a song is never failed over them."""
        if stems is None or self._stem_encoder is None:
            return None, None
        try:
            return (
                self._stem_encoder(stems.vocals),
                self._stem_encoder(stems.instrumental),
            )
        except Exception:  # noqa: BLE001 - optional extra
            logger.warning(
                "job %s: vocal tracks could not be encoded; publishing without them",
                job_id,
            )
            return None, None

    def _handle_failure(
        self,
        delivery: QueueDelivery,
        claimed_job: CloudJobRecord,
        error: Exception,
    ) -> WorkerOutcome:
        retryable = _is_retryable(error)
        latest = self._repository.get(claimed_job.job_id)
        if latest is None or latest.status is CloudJobStatus.CANCELLED:
            self._queue.acknowledge(delivery)
            return WorkerOutcome.ACKNOWLEDGED_STALE
        if latest.status is CloudJobStatus.COMPLETED:
            self._queue.acknowledge(delivery)
            return WorkerOutcome.ACKNOWLEDGED_STALE
        if latest.status is not CloudJobStatus.PROCESSING:
            self._queue.release(delivery, visibility_timeout_seconds=60)
            return WorkerOutcome.RELEASED_BUSY

        latest.error_code = "analysis_failed"
        latest.error_message = "Analysis could not be completed."
        latest.transition_to(CloudJobStatus.FAILED, stage="failed")
        self._repository.save(
            latest,
            expected_status=CloudJobStatus.PROCESSING,
        )
        if retryable and latest.attempt_count < latest.max_attempts:
            latest.transition_to(CloudJobStatus.QUEUED, stage="retry_queued")
            self._repository.save(latest, expected_status=CloudJobStatus.FAILED)
            self._queue.release(delivery)
            return WorkerOutcome.RETRY_SCHEDULED
        self._queue.acknowledge(delivery)
        return WorkerOutcome.FAILED_PERMANENTLY

    def _retained_artifacts_exist(self, job: CloudJobRecord) -> bool:
        if not job.playback_object_key or not job.timeline_object_key:
            return False
        return self._storage.exists(
            ArtifactKey(ArtifactRole.PLAYBACK_AUDIO, job.playback_object_key)
        ) and self._storage.exists(
            ArtifactKey(ArtifactRole.TIMELINE_RESULT, job.timeline_object_key)
        )


def _is_retryable(error: Exception) -> bool:
    if isinstance(error, (NonRetryableWorkerError, SourceChangedError)):
        return False
    if isinstance(error, (ValueError, FileNotFoundError)):
        return False
    if isinstance(error, CloudProviderError):
        return error.kind in {
            CloudProviderErrorKind.TEMPORARY_UNAVAILABLE,
            CloudProviderErrorKind.UNEXPECTED,
        }
    return True
