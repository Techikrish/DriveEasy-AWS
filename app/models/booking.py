from __future__ import annotations

from datetime import date, datetime
from uuid import UUID

from sqlalchemy import (
    CheckConstraint,
    Date,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    String,
    UniqueConstraint,
    Uuid,
    func,
)
from sqlalchemy.dialects.postgresql import DATERANGE, JSONB, ExcludeConstraint
from sqlalchemy.dialects.postgresql.ranges import Range
from sqlalchemy.orm import Mapped, mapped_column, relationship

from app.db.base import Base, TimestampMixin, UUIDMixin
from app.domain.enums import BlockKind, BookingStatus
from app.models.types import enum_column


class Booking(UUIDMixin, TimestampMixin, Base):
    __tablename__ = "bookings"
    __table_args__ = (
        CheckConstraint("end_date > start_date", name="dates_ordered"),
        CheckConstraint("total_cents >= 0", name="total_non_negative"),
        UniqueConstraint("customer_id", "idempotency_key", name="customer_idempotency"),
        Index("ix_bookings_status_start", "status", "start_date"),
        Index("ix_bookings_customer_created", "customer_id", "created_at"),
    )

    reference: Mapped[str] = mapped_column(String(24), unique=True, nullable=False, index=True)
    customer_id: Mapped[UUID] = mapped_column(
        Uuid, ForeignKey("users.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    car_id: Mapped[UUID] = mapped_column(
        Uuid, ForeignKey("cars.id", ondelete="RESTRICT"), nullable=False, index=True
    )
    pickup_location_id: Mapped[UUID] = mapped_column(
        Uuid, ForeignKey("locations.id", ondelete="RESTRICT"), nullable=False
    )
    dropoff_location_id: Mapped[UUID] = mapped_column(
        Uuid, ForeignKey("locations.id", ondelete="RESTRICT"), nullable=False
    )

    start_date: Mapped[date] = mapped_column(Date, nullable=False)
    end_date: Mapped[date] = mapped_column(Date, nullable=False)
    status: Mapped[BookingStatus] = mapped_column(
        enum_column(BookingStatus, "booking_status", 20),
        default=BookingStatus.PENDING,
        nullable=False,
        index=True,
    )

    daily_rate_cents: Mapped[int] = mapped_column(Integer, nullable=False)
    extras: Mapped[dict] = mapped_column(JSONB, default=dict, nullable=False)
    extras_cents: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    tax_cents: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    total_cents: Mapped[int] = mapped_column(Integer, default=0, nullable=False)
    currency: Mapped[str] = mapped_column(String(3), default="USD", nullable=False)

    idempotency_key: Mapped[str | None] = mapped_column(String(80), nullable=True)
    expires_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True), nullable=True)

    customer: Mapped["User"] = relationship(back_populates="bookings")  # noqa: F821
    car: Mapped["Car"] = relationship(back_populates="bookings")  # noqa: F821
    pickup_location: Mapped["Location"] = relationship(  # noqa: F821
        foreign_keys=[pickup_location_id]
    )
    dropoff_location: Mapped["Location"] = relationship(  # noqa: F821
        foreign_keys=[dropoff_location_id]
    )
    history: Mapped[list["BookingHistory"]] = relationship(  # noqa: F821
        back_populates="booking",
        cascade="all, delete-orphan",
        order_by="BookingHistory.created_at",
    )
    documents: Mapped[list["BookingDocument"]] = relationship(  # noqa: F821
        back_populates="booking",
        cascade="all, delete-orphan",
        order_by="BookingDocument.created_at",
    )
    payment: Mapped["Payment | None"] = relationship(  # noqa: F821
        back_populates="booking", cascade="all, delete-orphan", uselist=False
    )
    block: Mapped["CarBlock | None"] = relationship(
        back_populates="booking", cascade="all, delete-orphan", uselist=False
    )


class CarBlock(UUIDMixin, Base):
    """One source of truth for car availability: bookings and maintenance.

    The GiST exclusion constraint is the double-booking guard. It is enforced
    by Postgres, so it holds even if two API instances race.
    """

    __tablename__ = "car_blocks"
    __table_args__ = (
        ExcludeConstraint(
            ("car_id", "="),
            ("period", "&&"),
            name="car_blocks_no_overlap",
            using="gist",
        ),
        CheckConstraint("NOT isempty(period)", name="nonempty"),
    )

    car_id: Mapped[UUID] = mapped_column(
        Uuid, ForeignKey("cars.id", ondelete="CASCADE"), nullable=False, index=True
    )
    period: Mapped[Range[date]] = mapped_column(DATERANGE, nullable=False)
    kind: Mapped[BlockKind] = mapped_column(
        enum_column(BlockKind, "block_kind", 20), nullable=False
    )
    booking_id: Mapped[UUID | None] = mapped_column(
        Uuid,
        ForeignKey("bookings.id", ondelete="CASCADE"),
        nullable=True,
        unique=True,
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now(), nullable=False
    )

    car: Mapped["Car"] = relationship(back_populates="blocks")  # noqa: F821
    booking: Mapped["Booking | None"] = relationship(back_populates="block")
