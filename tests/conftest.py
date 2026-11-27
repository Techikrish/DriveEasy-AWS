"""Test configuration.

The environment is configured before any application module is imported so
that the settings singleton points at the test database and test buckets.
"""

from __future__ import annotations

import os
from datetime import date, timedelta
from uuid import uuid4

os.environ.update(
    {
        "ENVIRONMENT": "test",
        "DATABASE_URL": "postgresql+psycopg://driveeasy:driveeasy@localhost:5432/driveeasy_test",
        "DB_POOL_SIZE": "20",
        "DB_MAX_OVERFLOW": "40",
        "JWT_SECRET": "test-secret-that-is-longer-than-32-bytes",
        "ENABLE_EXPIRY_WORKER": "false",
        "READINESS_CHECK_S3": "true",
        "S3_ENDPOINT_URL": "http://localhost:8333",
        "S3_ACCESS_KEY_ID": "driveeasy",
        "S3_SECRET_ACCESS_KEY": "driveeasy-secret",
        "S3_MEDIA_BUCKET": "driveeasy-test-media",
        "S3_DOCS_BUCKET": "driveeasy-test-docs",
        "S3_USE_PATH_STYLE": "true",
        "BOOKING_HOLD_MINUTES": "15",
        "TAX_RATE_BASIS_POINTS": "1000",
    }
)

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, text

import app.models
from app.core.config import settings
from app.core.security import create_access_token, hash_password
from app.db.base import Base
from app.db.session import SessionLocal, engine
from app.domain.enums import CarCategory, CarStatus, FuelType, Transmission, UserRole
from app.main import app
from app.models import Car, Location, User
from app.services.storage import get_storage

ADMIN_DATABASE_URL = "postgresql+psycopg://driveeasy:driveeasy@localhost:5432/driveeasy"
TABLES = (
    "payments, booking_documents, booking_history, car_blocks, bookings, "
    "car_images, cars, locations, users"
)


def _ensure_test_database() -> None:
    admin_engine = create_engine(ADMIN_DATABASE_URL, isolation_level="AUTOCOMMIT")
    try:
        with admin_engine.connect() as connection:
            exists = connection.execute(
                text("SELECT 1 FROM pg_database WHERE datname = 'driveeasy_test'")
            ).scalar()
            if not exists:
                connection.execute(text("CREATE DATABASE driveeasy_test"))
    finally:
        admin_engine.dispose()


def _ensure_buckets() -> None:
    storage = get_storage()
    for bucket in (settings.s3_media_bucket, settings.s3_docs_bucket):
        try:
            storage.head_bucket(bucket)
        except Exception:
            storage.client.create_bucket(Bucket=bucket)


@pytest.fixture(scope="session", autouse=True)
def database_schema():
    _ensure_test_database()
    with engine.begin() as connection:
        connection.execute(text("CREATE EXTENSION IF NOT EXISTS btree_gist"))
    Base.metadata.drop_all(engine)
    Base.metadata.create_all(engine)
    _ensure_buckets()
    yield
    Base.metadata.drop_all(engine)


@pytest.fixture(autouse=True)
def clean_tables(database_schema):
    with engine.begin() as connection:
        connection.execute(text(f"TRUNCATE TABLE {TABLES} RESTART IDENTITY CASCADE"))
    yield


@pytest.fixture
def db(clean_tables):
    session = SessionLocal()
    try:
        yield session
    finally:
        session.close()


@pytest.fixture
def client(clean_tables):
    with TestClient(app) as test_client:
        yield test_client


@pytest.fixture
def catalog(db):
    sf = Location(
        name="Test San Francisco",
        city="San Francisco",
        address="1 Test Street",
        timezone="America/Los_Angeles",
    )
    la = Location(
        name="Test Los Angeles",
        city="Los Angeles",
        address="2 Test Street",
        timezone="America/Los_Angeles",
    )
    db.add_all([sf, la])
    db.flush()

    economy = Car(
        location_id=sf.id,
        make="Toyota",
        model="Corolla",
        year=2023,
        category=CarCategory.ECONOMY,
        transmission=Transmission.AUTOMATIC,
        fuel_type=FuelType.GASOLINE,
        seats=5,
        daily_rate_cents=5000,
        status=CarStatus.AVAILABLE,
        description="Test economy car",
    )
    suv = Car(
        location_id=sf.id,
        make="Subaru",
        model="Outback",
        year=2023,
        category=CarCategory.SUV,
        transmission=Transmission.AUTOMATIC,
        fuel_type=FuelType.GASOLINE,
        seats=5,
        daily_rate_cents=8000,
        status=CarStatus.AVAILABLE,
        description="Test SUV",
    )
    luxury = Car(
        location_id=la.id,
        make="Tesla",
        model="Model 3",
        year=2024,
        category=CarCategory.LUXURY,
        transmission=Transmission.AUTOMATIC,
        fuel_type=FuelType.ELECTRIC,
        seats=5,
        daily_rate_cents=12000,
        status=CarStatus.AVAILABLE,
        description="Test EV",
    )
    db.add_all([economy, suv, luxury])
    db.commit()
    for car in (economy, suv, luxury):
        db.refresh(car)

    return {
        "sf": sf,
        "la": la,
        "economy": economy,
        "suv": suv,
        "luxury": luxury,
        "car_id": economy.id,
        "location_id": sf.id,
    }


@pytest.fixture
def customer(client):
    response = client.post(
        "/api/v1/auth/register",
        json={
            "email": "casey@example.com",
            "password": "Customer123!",
            "full_name": "Casey Customer",
            "phone": "+1-415-555-0101",
        },
    )
    assert response.status_code == 201, response.text
    body = response.json()
    return {
        "token": body["access_token"],
        "user": body["user"],
        "headers": {"Authorization": f"Bearer {body['access_token']}"},
    }


@pytest.fixture
def staff(db):
    user = User(
        email="staff@example.com",
        password_hash=hash_password("Staff123!"),
        full_name="Sam Staff",
        role=UserRole.STAFF,
    )
    db.add(user)
    db.commit()
    db.refresh(user)
    token, _ = create_access_token(str(user.id), user.role.value)
    return {
        "user": user,
        "id": user.id,
        "headers": {"Authorization": f"Bearer {token}"},
    }


@pytest.fixture
def admin(db):
    user = User(
        email="admin@example.com",
        password_hash=hash_password("Admin123!"),
        full_name="Avery Admin",
        role=UserRole.ADMIN,
    )
    db.add(user)
    db.commit()
    db.refresh(user)
    token, _ = create_access_token(str(user.id), user.role.value)
    return {
        "user": user,
        "id": user.id,
        "headers": {"Authorization": f"Bearer {token}"},
    }


@pytest.fixture
def second_customer(client):
    response = client.post(
        "/api/v1/auth/register",
        json={
            "email": f"other-{uuid4().hex[:8]}@example.com",
            "password": "Customer123!",
            "full_name": "Other Customer",
        },
    )
    assert response.status_code == 201, response.text
    body = response.json()
    return {
        "token": body["access_token"],
        "user": body["user"],
        "headers": {"Authorization": f"Bearer {body['access_token']}"},
    }


@pytest.fixture
def dates():
    start = date.today() + timedelta(days=10)
    return start, start + timedelta(days=3)
