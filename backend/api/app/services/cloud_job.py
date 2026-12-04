from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timezone
from enum import Enum
from pathlib import Path, PurePosixPath
from typing import Any

from analysis.genre.genres import GENRES


class CloudJobStatus(str, Enum):
    CREATED = "created"
    AWAITING_UPLOAD = "awaiting_upload"
    # Held by a confirm-upload request while it checks the uploaded object.
    VALIDATING = "validating"
    QUEUED = "queued"
    PROCESSING = "processing"
    COMPLETED = "completed"
    FAILED = "failed"
    CANCELLED = "cancelled"
    EXPIRED = "expired"


_ALLOWED_TRANSITIONS = {
    CloudJobStatus.CREATED: {
        CloudJobStatus.AWAITING_UPLOAD,
        CloudJobStatus.CANCELLED,
        CloudJobStatus.EXPIRED,
    },
    CloudJobStatus.AWAITING_UPLOAD: {
        CloudJobStatus.VALIDATING,
        CloudJobStatus.QUEUED,
        CloudJobStatus.CANCELLED,
        CloudJobStatus.EXPIRED,
    },
    CloudJobStatus.VALIDATING: {
        CloudJobStatus.AWAITING_UPLOAD,
        CloudJobStatus.QUEUED,
        CloudJobStatus.FAILED,
        CloudJobStatus.CANCELLED,
        CloudJobStatus.EXPIRED,
    },
    CloudJobStatus.QUEUED: {
        CloudJobStatus.PROCESSING,
        CloudJobStatus.CANCELLED,
        CloudJobStatus.EXPIRED,
    },
    CloudJobStatus.PROCESSING: {
        CloudJobStatus.COMPLETED,
        CloudJobStatus.FAILED,
        CloudJobStatus.CANCELLED,
    },
    CloudJobStatus.COMPLETED: {CloudJobStatus.EXPIRED},
    CloudJobStatus.FAILED: {CloudJobStatus.QUEUED, CloudJobStatus.EXPIRED},
    CloudJobStatus.CANCELLED: {CloudJobStatus.EXPIRED},
    CloudJobStatus.EXPIRED: set(),
}


@dataclass
class CloudJobRecord:
    job_id: str
    title: str
    created_at: datetime
    updated_at: datetime
    status: CloudJobStatus = CloudJobStatus.CREATED
    stage: str | None = None
    source_object_key: str | None = None
    playback_object_key: str | None = None
    timeline_object_key: str | None = None
    error_code: str | None = None
    error_message: str | None = None
    attempt_count: int = 0
    max_attempts: int = 3
    duration_seconds: float | None = None
    file_type: str | None = None
    owner_id: str | None = None
    last_attempt_at: datetime | None = None
    dispatch_pending: bool = False
    version: int = 0
    # Presigned-upload fields (hosted API); unset for multipart uploads.
    # The ETag of the uploaded file as it was when confirm checked it. The worker
    # reads the file only if it still has this ETag (see SourceMaterializer).
    source_etag: str | None = None
    declared_size_bytes: int | None = None
    upload_expires_at: datetime | None = None
    # What kind of music this is: up to three of ChordSync's genres, who the
    # artist is, and where the answer came from ("file_tag", "lookup", "review"
    # or "user"). Added later, so older songs have none.
    artist: str | None = None
    genres: list[str] = field(default_factory=list)
    genre_source: str | None = None
    # Set when this song is a duplicate of another saved analysis (the id of the
    # copy that replaces it). The song is hidden from lists but nothing is deleted.
    superseded_by: str | None = None
    # A small cover image kept next to the song's audio, when its file had one.
    cover_object_key: str | None = None
    # The song split into its singing and the rest, so the app can turn the
    # vocals up and down. Added later: older songs have neither until backfilled.
    vocals_object_key: str | None = None
    instrumental_object_key: str | None = None

    @property
    def has_vocal_tracks(self) -> bool:
        return bool(self.vocals_object_key and self.instrumental_object_key)

    def validate(self) -> None:
        if (
            not self.job_id
            or self.job_id in {".", ".."}
            or Path(self.job_id).name != self.job_id
        ):
            raise ValueError("job_id must be one safe path segment")
        if not self.title.strip():
            raise ValueError("title must not be blank")
        for key in (
            self.source_object_key,
            self.playback_object_key,
            self.timeline_object_key,
            self.cover_object_key,
            self.vocals_object_key,
            self.instrumental_object_key,
        ):
            if key is not None:
                _validate_object_key(key)

    def transition_to(
        self,
        status: CloudJobStatus,
        *,
        stage: str | None = None,
    ) -> None:
        if status not in _ALLOWED_TRANSITIONS[self.status]:
            raise ValueError(
                f"Invalid job transition: {self.status.value} -> {status.value}"
            )
        now = datetime.now(timezone.utc)
        if status is CloudJobStatus.PROCESSING:
            if self.attempt_count >= self.max_attempts:
                raise ValueError("Job attempt limit reached")
            self.attempt_count += 1
            self.last_attempt_at = now
        self.status = status
        self.stage = stage
        self.updated_at = now

    def to_dict(self) -> dict[str, Any]:
        self.validate()
        return {
            "job_id": self.job_id,
            "title": self.title,
            "created_at": self.created_at.isoformat(),
            "updated_at": self.updated_at.isoformat(),
            "status": self.status.value,
            "stage": self.stage,
            "source_object_key": self.source_object_key,
            "playback_object_key": self.playback_object_key,
            "timeline_object_key": self.timeline_object_key,
            "error_code": self.error_code,
            "error_message": self.error_message,
            "attempt_count": self.attempt_count,
            "max_attempts": self.max_attempts,
            "duration_seconds": self.duration_seconds,
            "file_type": self.file_type,
            "owner_id": self.owner_id,
            "last_attempt_at": (
                self.last_attempt_at.isoformat() if self.last_attempt_at else None
            ),
            "dispatch_pending": self.dispatch_pending,
            "version": self.version,
            "declared_size_bytes": self.declared_size_bytes,
            "source_etag": self.source_etag,
            "upload_expires_at": (
                self.upload_expires_at.isoformat() if self.upload_expires_at else None
            ),
            "artist": self.artist,
            "genres": list(self.genres),
            "genre_source": self.genre_source,
            "superseded_by": self.superseded_by,
            "cover_object_key": self.cover_object_key,
            "vocals_object_key": self.vocals_object_key,
            "instrumental_object_key": self.instrumental_object_key,
        }

    @classmethod
    def from_dict(cls, value: dict[str, Any]) -> "CloudJobRecord":
        record = cls(
            job_id=str(value["job_id"]),
            title=str(value["title"]),
            created_at=datetime.fromisoformat(str(value["created_at"])),
            updated_at=datetime.fromisoformat(str(value["updated_at"])),
            status=CloudJobStatus(str(value["status"])),
            stage=_optional_text(value.get("stage")),
            source_object_key=_optional_text(value.get("source_object_key")),
            playback_object_key=_optional_text(value.get("playback_object_key")),
            timeline_object_key=_optional_text(value.get("timeline_object_key")),
            error_code=_optional_text(value.get("error_code")),
            error_message=_optional_text(value.get("error_message")),
            attempt_count=int(value.get("attempt_count", 0)),
            max_attempts=int(value.get("max_attempts", 3)),
            duration_seconds=(
                float(value["duration_seconds"])
                if value.get("duration_seconds") is not None
                else None
            ),
            file_type=_optional_text(value.get("file_type")),
            owner_id=_optional_text(value.get("owner_id")),
            last_attempt_at=(
                datetime.fromisoformat(str(value["last_attempt_at"]))
                if value.get("last_attempt_at")
                else None
            ),
            dispatch_pending=bool(value.get("dispatch_pending", False)),
            version=int(value.get("version", 0)),
            declared_size_bytes=(
                int(value["declared_size_bytes"])
                if value.get("declared_size_bytes") is not None
                else None
            ),
            upload_expires_at=(
                datetime.fromisoformat(str(value["upload_expires_at"]))
                if value.get("upload_expires_at")
                else None
            ),
            source_etag=_optional_text(value.get("source_etag")),
            artist=_optional_text(value.get("artist")),
            genres=_known_genres(value.get("genres")),
            genre_source=_optional_text(value.get("genre_source")),
            superseded_by=_optional_text(value.get("superseded_by")),
            cover_object_key=_optional_text(value.get("cover_object_key")),
            vocals_object_key=_optional_text(value.get("vocals_object_key")),
            instrumental_object_key=_optional_text(
                value.get("instrumental_object_key")
            ),
        )
        record.validate()
        return record


def new_cloud_job(job_id: str, title: str) -> CloudJobRecord:
    now = datetime.now(timezone.utc)
    return CloudJobRecord(
        job_id=job_id,
        title=title,
        created_at=now,
        updated_at=now,
    )


def _optional_text(value: object) -> str | None:
    return str(value) if value is not None else None


def _validate_object_key(value: str) -> None:
    path = PurePosixPath(value)
    if (
        not value
        or value.startswith("/")
        or "\\" in value
        or "." in path.parts
        or ".." in path.parts
    ):
        raise ValueError("Artifact references must be safe logical object keys")


def _known_genres(value: Any) -> list[str]:
    """The stored genres that are on ChordSync's list, in order. Anything else in
    the stored value is ignored, so a bad item can never break reading a song."""
    if not isinstance(value, (list, tuple)):
        return []
    return [genre for genre in value if isinstance(genre, str) and genre in GENRES]
