import logging
from functools import lru_cache

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

from app.core.config import settings
from app.core.errors import NotFoundError, StorageError

logger = logging.getLogger("driveeasy.storage")


class StorageService:
    """Small S3 wrapper used by both local S3-compatible storage and AWS S3."""

    def __init__(self) -> None:
        addressing_style = "path" if settings.s3_use_path_style else "auto"
        config = Config(
            signature_version="s3v4",
            s3={"addressing_style": addressing_style},
            retries={"max_attempts": 3, "mode": "standard"},
        )
        credentials: dict[str, str] = {}
        if settings.s3_access_key_id and settings.s3_secret_access_key:
            credentials = {
                "aws_access_key_id": settings.s3_access_key_id,
                "aws_secret_access_key": settings.s3_secret_access_key,
            }

        self.client = boto3.client(
            "s3",
            endpoint_url=settings.s3_endpoint_url or None,
            region_name=settings.s3_region,
            config=config,
            **credentials,
        )

    def presign_post(
        self,
        bucket: str,
        key: str,
        content_type: str,
        max_bytes: int,
        expires_in: int | None = None,
    ) -> dict:
        try:
            return self.client.generate_presigned_post(
                Bucket=bucket,
                Key=key,
                Fields={"Content-Type": content_type},
                Conditions=[
                    {"Content-Type": content_type},
                    ["content-length-range", 1, max_bytes],
                    {"key": key},
                ],
                ExpiresIn=expires_in or settings.presign_expire_seconds,
            )
        except (BotoCoreError, ClientError) as exc:
            logger.exception("could not create presigned POST")
            raise StorageError("Could not create an upload URL") from exc

    def head_object(self, bucket: str, key: str) -> dict:
        try:
            return self.client.head_object(Bucket=bucket, Key=key)
        except ClientError as exc:
            code = exc.response.get("Error", {}).get("Code", "")
            if code in {"404", "NoSuchKey", "NotFound"}:
                raise NotFoundError("The uploaded file was not found") from exc
            logger.exception("head_object failed")
            raise StorageError("Could not verify the uploaded file") from exc
        except BotoCoreError as exc:
            logger.exception("head_object failed")
            raise StorageError("Could not verify the uploaded file") from exc

    def presign_get(
        self,
        bucket: str,
        key: str,
        download_name: str | None = None,
        expires_in: int | None = None,
    ) -> str:
        params: dict = {"Bucket": bucket, "Key": key}
        if download_name:
            params["ResponseContentDisposition"] = f'attachment; filename="{download_name}"'
        try:
            return self.client.generate_presigned_url(
                "get_object",
                Params=params,
                ExpiresIn=expires_in or settings.presign_expire_seconds,
            )
        except (BotoCoreError, ClientError) as exc:
            logger.exception("could not create presigned GET")
            raise StorageError("Could not create a download URL") from exc

    def head_bucket(self, bucket: str) -> None:
        self.client.head_bucket(Bucket=bucket)

    def delete_object(self, bucket: str, key: str) -> None:
        try:
            self.client.delete_object(Bucket=bucket, Key=key)
        except (BotoCoreError, ClientError):
            logger.warning("could not delete object", extra={"bucket": bucket, "key": key})

    def object_url(self, key: str) -> str:
        if settings.media_base_url:
            return f"{settings.media_base_url.rstrip('/')}/{key.lstrip('/')}"
        return self.presign_get(settings.s3_media_bucket, key)


@lru_cache
def get_storage() -> StorageService:
    return StorageService()
