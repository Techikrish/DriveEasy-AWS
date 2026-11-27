from dataclasses import dataclass
from datetime import date

from app.core.config import settings
from app.core.errors import ValidationError

# Cents per rental day. The UI shows these as optional extras.
EXTRA_PRICES_CENTS: dict[str, int] = {
    "gps": 500,
    "child_seat": 800,
    "additional_driver": 1200,
}


@dataclass(frozen=True)
class PriceQuote:
    days: int
    extras_cents: int
    tax_cents: int
    total_cents: int


def normalize_extras(extras: dict[str, bool] | None) -> dict[str, bool]:
    if not extras:
        return {}
    unknown = set(extras) - set(EXTRA_PRICES_CENTS)
    if unknown:
        raise ValidationError(f"Unknown extras: {', '.join(sorted(unknown))}")
    return {name: bool(enabled) for name, enabled in extras.items()}


def quote(
    daily_rate_cents: int,
    start_date: date,
    end_date: date,
    extras: dict[str, bool] | None = None,
) -> PriceQuote:
    days = (end_date - start_date).days
    if days <= 0:
        raise ValidationError("The rental must be at least one day")

    normalized = normalize_extras(extras)
    extras_cents = sum(
        EXTRA_PRICES_CENTS[name] for name, enabled in normalized.items() if enabled
    ) * days
    subtotal = daily_rate_cents * days + extras_cents
    # Integer cents everywhere. Add half a basis point before dividing so the
    # result rounds half-up instead of relying on float banker's rounding.
    tax_cents = (subtotal * settings.tax_rate_basis_points + 5_000) // 10_000
    return PriceQuote(
        days=days,
        extras_cents=extras_cents,
        tax_cents=tax_cents,
        total_cents=subtotal + tax_cents,
    )
