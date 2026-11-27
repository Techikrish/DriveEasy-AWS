import os
import re

from app.core.errors import ValidationError

DOCUMENT_CONTENT_TYPES = {
    "application/pdf",
    "image/jpeg",
    "image/png",
}
IMAGE_CONTENT_TYPES = {
    "image/jpeg",
    "image/png",
    "image/webp",
}

_SAFE_FILENAME = re.compile(r"[^A-Za-z0-9._-]+")


def safe_filename(filename: str, max_length: int = 120) -> str:
    """Strip paths and unsafe characters before putting a name in an S3 key."""
    base = os.path.basename(filename).strip()
    cleaned = _SAFE_FILENAME.sub("_", base).strip("._")
    if not cleaned:
        raise ValidationError("Filename is not valid")
    return cleaned[:max_length]


def validate_document_type(content_type: str) -> None:
    if content_type not in DOCUMENT_CONTENT_TYPES:
        allowed = ", ".join(sorted(DOCUMENT_CONTENT_TYPES))
        raise ValidationError(f"Unsupported document type. Allowed: {allowed}")


def validate_image_type(content_type: str) -> None:
    if content_type not in IMAGE_CONTENT_TYPES:
        allowed = ", ".join(sorted(IMAGE_CONTENT_TYPES))
        raise ValidationError(f"Unsupported image type. Allowed: {allowed}")
