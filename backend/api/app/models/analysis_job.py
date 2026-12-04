from datetime import datetime
from enum import Enum

from pydantic import BaseModel, Field, field_validator


class AnalysisJobStatus(str, Enum):
    # Hosted presigned-upload lifecycle only; local jobs start at QUEUED.
    AWAITING_UPLOAD = "awaiting_upload"
    VALIDATING = "validating"
    QUEUED = "queued"
    PROCESSING = "processing"
    COMPLETED = "completed"
    FAILED = "failed"
    # Hosted only: the owner stopped the job before it finished.
    CANCELLED = "cancelled"


class AnalysisJobCreateRequest(BaseModel):
    title: str = Field(min_length=1, max_length=200)

    @field_validator("title")
    @classmethod
    def title_must_contain_text(cls, value: str) -> str:
        title = value.strip()
        if not title:
            raise ValueError("title must contain text")
        return title


class AnalysisJobError(BaseModel):
    code: str
    message: str


class AnalysisJobErrorResponse(BaseModel):
    error: AnalysisJobError


class AnalysisJobResponse(BaseModel):
    job_id: str
    status: AnalysisJobStatus
    created_at: datetime
    updated_at: datetime
    error: AnalysisJobError | None = None
    result_available: bool


class LibrarySong(BaseModel):
    """One finished song in the shared library."""

    job_id: str
    title: str
    created_at: datetime
    duration_seconds: float | None = None
    # What kind of music it is; empty for songs not tagged yet.
    artist: str | None = None
    genres: list[str] = []
    # A short-lived link to the cover image; None when the song has no cover.
    cover_url: str | None = None
    # Whether the song's vocals can be turned up and down in the app.
    has_vocal_tracks: bool = False


class LibraryResponse(BaseModel):
    songs: list[LibrarySong]


class LibraryAudioResponse(BaseModel):
    """A short-lived link to the song's playback audio."""

    url: str
    expires_in_seconds: int
    file_type: str | None = None


class VocalTracksResponse(BaseModel):
    """Short-lived links to the song's singing and to the song without it."""

    vocals: LibraryAudioResponse
    instrumental: LibraryAudioResponse


class UploadInitiationRequest(BaseModel):
    """Hosted create: metadata only. Nothing here is trusted as validation."""

    title: str = Field(min_length=1, max_length=200)
    filename: str = Field(min_length=1, max_length=255)
    declared_size_bytes: int
    content_type: str | None = Field(default=None, max_length=100)

    @field_validator("title")
    @classmethod
    def title_must_contain_text(cls, value: str) -> str:
        title = value.strip()
        if not title:
            raise ValueError("title must contain text")
        return title


class UploadInitiationResponse(BaseModel):
    job_id: str
    status: AnalysisJobStatus
    upload_url: str
    upload_method: str
    required_headers: dict[str, str]
    expires_at: datetime
    source_object_key: str
