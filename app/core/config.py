from functools import lru_cache

from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    """Application settings, loaded from environment variables or .env."""

    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        case_sensitive=False,
        extra="ignore",
    )

    app_name: str = "DriveEasy API"
    environment: str = "local"
    debug: bool = False
    api_v1_prefix: str = "/api/v1"
    version: str = "0.1.0"
    git_commit: str = "dev"

    database_url: str = "postgresql+psycopg://driveeasy:driveeasy@localhost:5432/driveeasy"
    db_echo: bool = False
    db_pool_size: int = 10
    db_max_overflow: int = 20
    db_pool_recycle: int = 1800

    jwt_secret: str = "dev-only-change-me-at-least-32-bytes"
    jwt_algorithm: str = "HS256"
    access_token_expire_minutes: int = 60

    cors_origins: list[str] = [
        "http://localhost:5173",
        "http://127.0.0.1:5173",
    ]

    s3_endpoint_url: str | None = "http://localhost:8333"
    s3_access_key_id: str = "driveeasy"
    s3_secret_access_key: str = "driveeasy-secret"
    s3_region: str = "us-east-1"
    s3_media_bucket: str = "driveeasy-media"
    s3_docs_bucket: str = "driveeasy-docs"
    s3_use_path_style: bool = True
    media_base_url: str | None = None
    presign_expire_seconds: int = 900
    max_document_bytes: int = 10 * 1024 * 1024
    max_image_bytes: int = 8 * 1024 * 1024

    booking_hold_minutes: int = 15
    max_rental_days: int = 30
    tax_rate_basis_points: int = 1000
    enable_expiry_worker: bool = True
    expiry_sweep_seconds: int = 60
    readiness_check_s3: bool = True


@lru_cache
def get_settings() -> Settings:
    return Settings()


settings = get_settings()
