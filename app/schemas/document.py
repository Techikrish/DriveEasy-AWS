from datetime import datetime
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field

from app.domain.enums import DocumentStatus, DocumentType


class DocumentPresignRequest(BaseModel):
    doc_type: DocumentType
    filename: str = Field(min_length=1, max_length=255)
    content_type: str = Field(min_length=3, max_length=120)
    size_bytes: int = Field(gt=0)


class DocumentPresignResponse(BaseModel):
    document_id: UUID
    upload_url: str
    fields: dict[str, str]
    expires_in: int
    s3_key: str


class DocumentConfirmResponse(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: UUID
    doc_type: DocumentType
    filename: str
    content_type: str
    size_bytes: int
    status: DocumentStatus
    created_at: datetime


class DocumentDownloadResponse(BaseModel):
    download_url: str
    expires_in: int


class DocumentVerifyRequest(BaseModel):
    status: DocumentStatus
    note: str | None = Field(default=None, max_length=500)
