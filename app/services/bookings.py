from __future__ import annotations

from datetime import UTC, date, datetime, timedelta
from uuid import UUID, uuid4

from sqlalchemy import Select, func, select
from sqlalchemy.dialects.postgresql.ranges import Range
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session, joinedload, selectinload

from app.core.config import settings
from app.core.errors import (
    BookingConflict,
    ConflictError,
    ForbiddenError,
    NotFoundError,
    ValidationError,
)
from app.domain.enums import (
    BlockKind,
    BookingStatus,
    CarStatus,
    HistoryAction,
    PaymentStatus,
    UserRole,
)
from app.models import (
    Booking,
    BookingHistory,
    Car,
    CarBlock,
    Location,
    Payment,
    User,
)
from app.schemas.booking import BookingCreate, BookingUpdate
from app.services import pricing
from app.services.db_errors import constraint_name, sqlstate

_ALLOWED_TRANSITIONS: dict[BookingStatus, set[BookingStatus]] = {
    BookingStatus.PENDING: {BookingStatus.CONFIRMED},
    BookingStatus.CONFIRMED: {BookingStatus.ACTIVE, BookingStatus.COMPLETED},
    BookingStatus.ACTIVE: {BookingStatus.COMPLETED},
    BookingStatus.COMPLETED: set(),
    BookingStatus.CANCELLED: set(),
    BookingStatus.EXPIRED: set(),
}


def _now() -> datetime:
    return datetime.now(UTC)


def _is_staff(user: User) -> bool:
    return user.role in {UserRole.STAFF, UserRole.ADMIN}


def _full_query() -> Select:
    return (
        select(Booking)
        .options(
            joinedload(Booking.car).joinedload(Car.location),
            joinedload(Booking.car).selectinload(Car.images),
            joinedload(Booking.pickup_location),
            joinedload(Booking.dropoff_location),
            joinedload(Booking.payment),
            selectinload(Booking.documents),
            selectinload(Booking.history),
        )
    )


def _load_full(db: Session, booking_id: UUID) -> Booking:
    booking = db.scalar(_full_query().where(Booking.id == booking_id))
    if booking is None:
        raise NotFoundError("Booking not found")
    return booking


def _lock_booking(db: Session, booking_id: UUID) -> Booking:
    booking = db.scalar(select(Booking).where(Booking.id == booking_id).with_for_update())
    if booking is None:
        raise NotFoundError("Booking not found")
    return booking


def _authorize(user: User, booking: Booking) -> None:
    if _is_staff(user):
        return
    if booking.customer_id != user.id:
        # Do not reveal that somebody else's booking exists.
        raise NotFoundError("Booking not found")


def validate_dates(start_date: date, end_date: date) -> None:
    today = _now().date()
    if start_date < today:
        raise ValidationError("The pickup date cannot be in the past")
    if end_date <= start_date:
        raise ValidationError("The return date must be after the pickup date")
    if (end_date - start_date).days > settings.max_rental_days:
        raise ValidationError(
            f"Rentals are limited to {settings.max_rental_days} days"
        )


def _new_reference() -> str:
    return f"DE-{_now():%y%m%d}-{uuid4().hex[:6].upper()}"


def add_history(
    db: Session,
    booking: Booking,
    actor_id: UUID | None,
    action: HistoryAction,
    *,
    field: str | None = None,
    old_value: object | None = None,
    new_value: object | None = None,
    note: str | None = None,
) -> None:
    db.add(
        BookingHistory(
            booking_id=booking.id,
            actor_id=actor_id,
            action=action,
            field=field,
            old_value=None if old_value is None else str(old_value),
            new_value=None if new_value is None else str(new_value),
            note=note,
        )
    )


def _apply_quote(booking: Booking, extras: dict[str, bool] | None = None) -> None:
    normalized = pricing.normalize_extras(extras if extras is not None else booking.extras)
    quote = pricing.quote(
        booking.daily_rate_cents,
        booking.start_date,
        booking.end_date,
        normalized,
    )
    booking.extras = normalized
    booking.extras_cents = quote.extras_cents
    booking.tax_cents = quote.tax_cents
    booking.total_cents = quote.total_cents


def _replace_block(
    db: Session, booking: Booking, start_date: date, end_date: date
) -> None:
    if booking.block is not None:
        db.delete(booking.block)
        db.flush()
    db.add(
        CarBlock(
            car_id=booking.car_id,
            period=Range(start_date, end_date, bounds="[)"),
            kind=BlockKind.BOOKING,
            booking_id=booking.id,
        )
    )
    db.flush()


def _expire_one(
    db: Session, booking: Booking, *, actor_id: UUID | None, note: str
) -> None:
    if booking.block is not None:
        db.delete(booking.block)
    booking.status = BookingStatus.EXPIRED
    booking.expires_at = None
    if booking.payment is not None and booking.payment.status == PaymentStatus.AUTHORIZED:
        booking.payment.status = PaymentStatus.FAILED
    add_history(
        db,
        booking,
        actor_id,
        HistoryAction.EXPIRED,
        note=note,
    )


def create_booking(
    db: Session,
    user: User,
    payload: BookingCreate,
    idempotency_key: str | None = None,
) -> tuple[Booking, bool]:
    """Create a pending booking and its availability block atomically.

    Returns ``(booking, created)``. A replay with the same idempotency key
    returns the original booking instead of creating a second one.
    """
    validate_dates(payload.start_date, payload.end_date)

    key = (idempotency_key or "").strip() or None
    if key is not None and len(key) > 80:
        raise ValidationError("Idempotency-Key must be 80 characters or fewer")

    customer_id = user.id

    if key is not None:
        existing = db.scalar(
            select(Booking).where(
                Booking.customer_id == customer_id,
                Booking.idempotency_key == key,
            )
        )
        if existing is not None:
            return _load_full(db, existing.id), False

    car = db.get(Car, payload.car_id)
    if car is None:
        raise NotFoundError("Car not found")
    if car.status != CarStatus.AVAILABLE:
        raise ConflictError("This car is not accepting bookings right now")

    if db.get(Location, payload.pickup_location_id) is None:
        raise NotFoundError("Pickup location not found")
    if db.get(Location, payload.dropoff_location_id) is None:
        raise NotFoundError("Dropoff location not found")

    extras = pricing.normalize_extras(payload.extras)
    quote = pricing.quote(
        car.daily_rate_cents,
        payload.start_date,
        payload.end_date,
        extras,
    )

    booking = Booking(
        reference=_new_reference(),
        customer_id=customer_id,
        car_id=car.id,
        pickup_location_id=payload.pickup_location_id,
        dropoff_location_id=payload.dropoff_location_id,
        start_date=payload.start_date,
        end_date=payload.end_date,
        status=BookingStatus.PENDING,
        daily_rate_cents=car.daily_rate_cents,
        extras=extras,
        extras_cents=quote.extras_cents,
        tax_cents=quote.tax_cents,
        total_cents=quote.total_cents,
        idempotency_key=key,
        expires_at=_now() + timedelta(minutes=settings.booking_hold_minutes),
    )

    try:
        db.add(booking)
        db.flush()

        db.add(
            CarBlock(
                car_id=booking.car_id,
                period=Range(booking.start_date, booking.end_date, bounds="[)"),
                kind=BlockKind.BOOKING,
                booking_id=booking.id,
            )
        )
        db.flush()

        db.add(
            Payment(
                booking_id=booking.id,
                amount_cents=booking.total_cents,
                currency=booking.currency,
                status=PaymentStatus.AUTHORIZED,
                provider="mock",
                provider_ref=f"mock_{uuid4().hex[:16]}",
            )
        )
        add_history(
            db,
            booking,
            customer_id,
            HistoryAction.CREATED,
            note=f"Reserved {car.make} {car.model}",
        )
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        state = sqlstate(exc)
        constraint = constraint_name(exc) or ""

        if state == "23P01" and "car_blocks" in constraint:
            raise BookingConflict(
                "Those dates are no longer available for this car"
            ) from exc

        if state == "23505" and "idempotency" in constraint and key is not None:
            existing = db.scalar(
                select(Booking).where(
                    Booking.customer_id == customer_id,
                    Booking.idempotency_key == key,
                )
            )
            if existing is not None:
                return _load_full(db, existing.id), False

        if state == "23505" and "reference" in constraint:
            raise ConflictError("Please retry the booking") from exc

        raise

    return _load_full(db, booking.id), True


def get_booking(db: Session, user: User, booking_id: UUID) -> Booking:
    booking = _load_full(db, booking_id)
    _authorize(user, booking)
    return booking


def list_bookings(
    db: Session,
    user: User,
    *,
    status: BookingStatus | None = None,
    customer_id: UUID | None = None,
    page: int = 1,
    page_size: int = 20,
) -> tuple[list[Booking], int]:
    conditions = []
    if not _is_staff(user):
        conditions.append(Booking.customer_id == user.id)
    elif customer_id is not None:
        conditions.append(Booking.customer_id == customer_id)
    if status is not None:
        conditions.append(Booking.status == status)

    total = db.scalar(select(func.count()).select_from(Booking).where(*conditions)) or 0
    stmt = (
        _full_query()
        .where(*conditions)
        .order_by(Booking.created_at.desc())
        .offset((page - 1) * page_size)
        .limit(page_size)
    )
    return list(db.scalars(stmt).all()), total


def update_booking(
    db: Session, user: User, booking_id: UUID, payload: BookingUpdate
) -> Booking:
    booking = _lock_booking(db, booking_id)
    _authorize(user, booking)

    if payload.status is not None and not _is_staff(user):
        raise ForbiddenError("Only staff can change the booking status")

    editable = booking.status in {BookingStatus.PENDING, BookingStatus.CONFIRMED}
    if (payload.start_date or payload.end_date or payload.extras is not None) and not editable:
        raise ConflictError("This booking can no longer be changed")

    if payload.start_date is not None and payload.end_date is not None:
        validate_dates(payload.start_date, payload.end_date)
        old_period = f"{booking.start_date}..{booking.end_date}"
        try:
            _replace_block(db, booking, payload.start_date, payload.end_date)
        except IntegrityError as exc:
            db.rollback()
            if sqlstate(exc) == "23P01":
                raise BookingConflict(
                    "The car is already booked for those dates"
                ) from exc
            raise
        booking.start_date = payload.start_date
        booking.end_date = payload.end_date
        _apply_quote(booking)
        add_history(
            db,
            booking,
            user.id,
            HistoryAction.UPDATED,
            field="dates",
            old_value=old_period,
            new_value=f"{booking.start_date}..{booking.end_date}",
        )

    if payload.extras is not None:
        old_extras = sorted(name for name, on in (booking.extras or {}).items() if on)
        booking.extras = pricing.normalize_extras(payload.extras)
        _apply_quote(booking)
        new_extras = sorted(name for name, on in booking.extras.items() if on)
        add_history(
            db,
            booking,
            user.id,
            HistoryAction.UPDATED,
            field="extras",
            old_value=", ".join(old_extras) or "none",
            new_value=", ".join(new_extras) or "none",
        )

    if payload.status is not None:
        _transition(db, booking, user, payload.status)

    try:
        db.commit()
    except IntegrityError as exc:
        db.rollback()
        if sqlstate(exc) == "23P01":
            raise BookingConflict("The car is already booked for those dates") from exc
        raise

    return _load_full(db, booking.id)


def _transition(
    db: Session, booking: Booking, actor: User, target: BookingStatus
) -> None:
    if target == booking.status:
        return
    if target in {BookingStatus.CANCELLED, BookingStatus.EXPIRED}:
        raise ConflictError("Use the cancel endpoint to release a booking")
    if target not in _ALLOWED_TRANSITIONS[booking.status]:
        raise ConflictError(
            f"A {booking.status.value} booking cannot become {target.value}"
        )

    old_status = booking.status
    booking.status = target
    booking.expires_at = None
    if target == BookingStatus.CONFIRMED and booking.payment is not None:
        if booking.payment.status == PaymentStatus.AUTHORIZED:
            booking.payment.status = PaymentStatus.CAPTURED
        add_history(
            db, booking, actor.id, HistoryAction.CONFIRMED, note="Booking confirmed"
        )
    else:
        add_history(
            db,
            booking,
            actor.id,
            HistoryAction.UPDATED,
            field="status",
            old_value=old_status.value,
            new_value=target.value,
        )


def confirm_booking(db: Session, user: User, booking_id: UUID) -> Booking:
    booking = _lock_booking(db, booking_id)
    _authorize(user, booking)

    if booking.status == BookingStatus.CONFIRMED:
        return _load_full(db, booking.id)
    if booking.status != BookingStatus.PENDING:
        raise ConflictError("Only a pending hold can be confirmed")

    if booking.expires_at is not None and booking.expires_at <= _now():
        _expire_one(db, booking, actor_id=user.id, note="Hold expired before confirmation")
        db.commit()
        raise ConflictError("This hold has expired. Please start a new booking.")

    booking.status = BookingStatus.CONFIRMED
    booking.expires_at = None
    if booking.payment is not None and booking.payment.status == PaymentStatus.AUTHORIZED:
        booking.payment.status = PaymentStatus.CAPTURED
    add_history(
        db,
        booking,
        user.id,
        HistoryAction.CONFIRMED,
        note="Booking confirmed",
    )
    db.commit()
    return _load_full(db, booking.id)


def cancel_booking(db: Session, user: User, booking_id: UUID) -> Booking:
    booking = _lock_booking(db, booking_id)
    _authorize(user, booking)

    if booking.status == BookingStatus.CANCELLED:
        return _load_full(db, booking.id)
    if booking.status == BookingStatus.COMPLETED:
        raise ConflictError("A completed booking cannot be cancelled")

    if booking.block is not None:
        db.delete(booking.block)
        db.flush()

    booking.status = BookingStatus.CANCELLED
    booking.expires_at = None
    if booking.payment is not None and booking.payment.status in {
        PaymentStatus.AUTHORIZED,
        PaymentStatus.CAPTURED,
    }:
        booking.payment.status = PaymentStatus.REFUNDED

    add_history(
        db,
        booking,
        user.id,
        HistoryAction.CANCELLED,
        note="Booking cancelled and dates released",
    )
    db.commit()
    return _load_full(db, booking.id)


def expire_pending_bookings(
    db: Session, *, now: datetime | None = None, limit: int = 100
) -> int:
    """Release holds whose payment window elapsed.

    ``FOR UPDATE SKIP LOCKED`` lets several API instances sweep at once without
    fighting over the same rows.
    """
    cutoff = now or _now()
    stmt = (
        select(Booking)
        .where(
            Booking.status == BookingStatus.PENDING,
            Booking.expires_at.is_not(None),
            Booking.expires_at < cutoff,
        )
        .order_by(Booking.expires_at)
        .limit(limit)
        .with_for_update(skip_locked=True)
    )
    expired = list(db.scalars(stmt).all())
    for booking in expired:
        _expire_one(
            db,
            booking,
            actor_id=None,
            note="Hold expired without confirmation",
        )
    db.commit()
    return len(expired)
