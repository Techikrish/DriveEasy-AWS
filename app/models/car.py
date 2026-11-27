from datetime import datetime
from uuid import UUID

from sqlalchemy import CheckConstraint, DateTime, ForeignKey, Integer, String, Text, Uuid, func
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db.base import Base, TimestampMixin, UUIDMixin
from app.domain.enums import CarCategory, CarStatus, FuelType, Transmission
from app.models.types import enum_column


class Car(UUIDMixin, TimestampMixin, Base):
    __tablename__ = "cars"
    __table_args__ = (
        CheckConstraint("daily_rate_cents > 0", name="daily_rate_positive"),
        CheckConstraint("seats BETWEEN 2 AND 9", name="seats_range"),
        CheckConstraint('"year" BETWEEN 1990 AND 2100', name="year_range"),
    )

    location_id: Mapped[UUID] = mapped_column(
        Uuid, ForeignKey("locations.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    make: Mapped[str] = mapped_column(String(60), nullable=False)
    model: Mapped[str] = mapped_column(String(60), nullable=False)
    year: Mapped[int] = mapped_column(Integer, nullable=False)
    category: Mapped[CarCategory] = mapped_column(
        enum_column(CarCategory, "car_category", 20), nullable=False, index=True
    )
    transmission: Mapped[Transmission] = mapped_column(
        enum_column(Transmission, "transmission", 20), nullable=False
    )
    fuel_type: Mapped[FuelType] = mapped_column(
        enum_column(FuelType, "fuel_type", 20), nullable=False
    )
    seats: Mapped[int] = mapped_column(Integer, nullable=False)
    daily_rate_cents: Mapped[int] = mapped_column(Integer, nullable=False)
    status: Mapped[CarStatus] = mapped_column(
        enum_column(CarStatus, "car_status", 20),
        default=CarStatus.AVAILABLE,
        nullable=False,
        index=True,
    )
    description: Mapped[str | None] = mapped_column(Text, nullable=True)

    location: Mapped["Location"] = relationship(back_populates="cars")  # noqa: F821
    images: Mapped[list["CarImage"]] = relationship(
        back_populates="car",
        cascade="all, delete-orphan",
        order_by="CarImage.sort_order",
    )
    bookings: Mapped[list["Booking"]] = relationship(back_populates="car")  # noqa: F821
    blocks: Mapped[list["CarBlock"]] = relationship(  # noqa: F821
        back_populates="car", cascade="all, delete-orphan"
    )


class CarImage(UUIDMixin, Base):
    __tablename__ = "car_images"

    car_id: Mapped[UUID] = mapped_column(
        Uuid, ForeignKey("cars.id", ondelete="CASCADE"), nullable=False, index=True
    )
    s3_key: Mapped[str] = mapped_column(String(512), nullable=False, unique=True)
    alt_text: Mapped[str | None] = mapped_column(String(200), nullable=True)
    sort_order: Mapped[int] = mapped_column(Integer, nullable=False, default=0)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), nullable=False
    )

    car: Mapped["Car"] = relationship(back_populates="images")
