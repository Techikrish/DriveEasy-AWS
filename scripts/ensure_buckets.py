"""Create the local S3 buckets and wait for the object store to come up."""

from __future__ import annotations

import sys
import time

import boto3
from botocore.config import Config
from botocore.exceptions import BotoCoreError, ClientError

from app.core.config import settings


def build_client():
    return boto3.client(
        "s3",
        endpoint_url=settings.s3_endpoint_url or None,
        aws_access_key_id=settings.s3_access_key_id,
        aws_secret_access_key=settings.s3_secret_access_key,
        region_name=settings.s3_region,
        config=Config(
            signature_version="s3v4",
            s3={"addressing_style": "path" if settings.s3_use_path_style else "auto"},
            connect_timeout=3,
            read_timeout=10,
            retries={"max_attempts": 2, "mode": "standard"},
        ),
    )


def wait_for_writes(client) -> None:
    """Wait until the object store can actually store and read an object.

    The S3 port accepts connections before the master has elected a leader and
    assigned a writable volume. A list call is not enough; a real write is the
    readiness signal that matters.
    """

    key = ".driveeasy-write-probe"
    last_error: Exception | None = None

    for _ in range(40):
        try:
            client.put_object(
                Bucket=settings.s3_media_bucket, Key=key, Body=b"driveeasy"
            )
            client.head_object(Bucket=settings.s3_media_bucket, Key=key)
            client.delete_object(Bucket=settings.s3_media_bucket, Key=key)
            return
        except (BotoCoreError, ClientError) as exc:
            last_error = exc
            time.sleep(1)

    raise RuntimeError(f"Object store is not writable: {last_error}")


def main() -> int:
    client = build_client()
    last_error: Exception | None = None

    for _ in range(40):
        try:
            client.list_buckets()
            break
        except (BotoCoreError, ClientError) as exc:
            last_error = exc
            time.sleep(1)
    else:
        print(f"Object store did not become ready: {last_error}", file=sys.stderr)
        return 1

    for bucket in (settings.s3_media_bucket, settings.s3_docs_bucket):
        try:
            client.head_bucket(Bucket=bucket)
            print(f"bucket exists: {bucket}")
        except ClientError:
            client.create_bucket(Bucket=bucket)
            print(f"bucket created: {bucket}")

    try:
        wait_for_writes(client)
    except RuntimeError as exc:
        print(exc, file=sys.stderr)
        return 1

    print("Local S3 buckets are ready and writable.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
