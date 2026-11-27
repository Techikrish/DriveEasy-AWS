from __future__ import annotations

from app.models import Booking, Car
from app.schemas.booking import (
    BookingDetail,
    BookingDocumentResponse,
    BookingHistoryResponse,
    BookingSummary,
    PaymentResponse,
)
from app.schemas.car import CarImageResponse, CarResponse, LocationResponse
from app.services.storage import get_storage


def car_to_response(car: Car) -> CarResponse:
    storage = get_storage()
    images = [
        CarImageResponse(
            id=image.id,
            s3_key=image.s3_key,
            alt_text=image.alt_text,
            sort_order=image.sort_order,
            url=storage.object_url(image.s3_key),
        )
        for image in car.images
    ]
    return CarResponse(
        id=car.id,
        make=car.make,
        model=car.model,
        year=car.year,
        category=car.category,
        transmission=car.transmission,
        fuel_type=car.fuel_type,
        seats=car.seats,
        daily_rate_cents=car.daily_rate_cents,
        status=car.status,
        description=car.description,
        location=LocationResponse.model_validate(car.location),
        images=images,
        image_url=images[0].url if images else None,
    )


def booking_to_summary(booking: Booking) -> BookingSummary:
    return BookingSummary(
        id=booking.id,
        reference=booking.reference,
        status=booking.status,
        customer_id=booking.customer_id,
        car=car_to_response(booking.car),
        pickup_location=LocationResponse.model_validate(booking.pickup_location),
        dropoff_location=LocationResponse.model_validate(booking.dropoff_location),
        start_date=booking.start_date,
        end_date=booking.end_date,
        total_cents=booking.total_cents,
        currency=booking.currency,
        expires_at=booking.expires_at,
        created_at=booking.created_at,
    )


def booking_to_detail(booking: Booking) -> BookingDetail:
    summary = booking_to_summary(booking)
    return BookingDetail(
        **summary.model_dump(),
        daily_rate_cents=booking.daily_rate_cents,
        extras=booking.extras or {},
        extras_cents=booking.extras_cents,
        tax_cents=booking.tax_cents,
        payment=(
            PaymentResponse.model_validate(booking.payment) if booking.payment else None
        ),
        documents=[
            BookingDocumentResponse.model_validate(document)
            for document in booking.documents
        ],
        history=[
            BookingHistoryResponse.model_validate(entry) for entry in booking.history
        ],
    )
