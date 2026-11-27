from datetime import date, timedelta

import pytest

from app.core.errors import ValidationError
from app.services.pricing import EXTRA_PRICES_CENTS, normalize_extras, quote


def test_quote_adds_extras_and_tax():
    start = date(2026, 1, 1)
    end = date(2026, 1, 4)
    result = quote(5000, start, end, {"gps": True})
    assert result.days == 3
    assert result.extras_cents == 3 * EXTRA_PRICES_CENTS["gps"]
    assert result.total_cents == 5000 * 3 + 1500 + 1650
    assert result.tax_cents == 1650


def test_quote_rejects_an_empty_period():
    with pytest.raises(ValidationError):
        quote(5000, date(2026, 1, 1), date(2026, 1, 1))


def test_unknown_extras_are_rejected():
    with pytest.raises(ValidationError):
        normalize_extras({"rocket_booster": True})


def test_disabled_extras_are_not_charged():
    start = date.today() + timedelta(days=5)
    result = quote(5000, start, start + timedelta(days=2), {"gps": False})
    assert result.extras_cents == 0
