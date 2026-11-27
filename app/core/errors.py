from typing import Any


class AppError(Exception):
    """Base class for errors that map to a stable API response."""

    status_code = 400
    code = "bad_request"

    def __init__(
        self,
        message: str,
        *,
        code: str | None = None,
        status_code: int | None = None,
        details: Any = None,
    ) -> None:
        super().__init__(message)
        self.message = message
        if code is not None:
            self.code = code
        if status_code is not None:
            self.status_code = status_code
        self.details = details


class UnauthorizedError(AppError):
    status_code = 401
    code = "unauthorized"


class ForbiddenError(AppError):
    status_code = 403
    code = "forbidden"


class NotFoundError(AppError):
    status_code = 404
    code = "not_found"


class ConflictError(AppError):
    status_code = 409
    code = "conflict"


class BookingConflict(ConflictError):
    code = "car_unavailable"


class ValidationError(AppError):
    status_code = 422
    code = "validation_error"


class StorageError(AppError):
    status_code = 502
    code = "storage_error"
