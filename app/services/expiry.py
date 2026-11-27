import asyncio
import logging

from app.core.config import settings
from app.db.session import SessionLocal
from app.services.bookings import expire_pending_bookings

logger = logging.getLogger("driveeasy.expiry")


def sweep_once() -> int:
    with SessionLocal() as db:
        return expire_pending_bookings(db)


async def expiry_loop() -> None:
    """Release expired holds even when no request happens to arrive."""
    while True:
        try:
            count = await asyncio.to_thread(sweep_once)
            if count:
                logger.info(
                    "expired pending bookings",
                    extra={"event": "bookings.expired", "count": count},
                )
        except Exception:
            logger.exception("expiry sweep failed", extra={"event": "bookings.expiry_failed"})
        await asyncio.sleep(settings.expiry_sweep_seconds)
