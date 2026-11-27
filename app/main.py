import asyncio
import logging
from contextlib import asynccontextmanager, suppress

from fastapi import FastAPI, Request, Response, status
from fastapi.encoders import jsonable_encoder
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from sqlalchemy import text
from starlette.exceptions import HTTPException as StarletteHTTPException

from app.api.routes import admin, auth, bookings, cars, documents
from app.core.config import settings
from app.core.errors import AppError
from app.core.logging import configure_logging, request_id_ctx
from app.core.middleware import request_context_middleware
from app.db.session import engine
from app.services.expiry import expiry_loop
from app.services.storage import get_storage

logger = logging.getLogger("driveeasy.app")


@asynccontextmanager
async def lifespan(app: FastAPI):
    configure_logging()
    task: asyncio.Task | None = None
    if settings.enable_expiry_worker:
        task = asyncio.create_task(expiry_loop())
        logger.info("expiry worker started", extra={"event": "expiry.started"})
    try:
        yield
    finally:
        if task is not None:
            task.cancel()
            with suppress(asyncio.CancelledError):
                await task
            logger.info("expiry worker stopped", extra={"event": "expiry.stopped"})


app = FastAPI(
    title=settings.app_name,
    version=settings.version,
    description=(
        "DriveEasy is a car-rental API whose database guarantees that a car "
        "cannot be double-booked, even under concurrent requests."
    ),
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.cors_origins,
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
    expose_headers=["X-Request-ID", "Idempotent-Replay"],
)
app.middleware("http")(request_context_middleware)


@app.exception_handler(AppError)
async def app_error_handler(request: Request, exc: AppError) -> JSONResponse:
    return JSONResponse(
        status_code=exc.status_code,
        content={
            "error": {
                "code": exc.code,
                "message": exc.message,
                "request_id": request_id_ctx.get(),
                "details": jsonable_encoder(exc.details),
            }
        },
    )


@app.exception_handler(RequestValidationError)
async def validation_error_handler(
    request: Request, exc: RequestValidationError
) -> JSONResponse:
    details = [
        {
            "loc": list(error.get("loc", [])),
            "msg": error.get("msg", "Invalid value"),
            "type": error.get("type", "value_error"),
        }
        for error in exc.errors()
    ]
    return JSONResponse(
        status_code=422,
        content={
            "error": {
                "code": "validation_error",
                "message": "The request body or query string is invalid",
                "request_id": request_id_ctx.get(),
                "details": details,
            }
        },
    )


@app.exception_handler(StarletteHTTPException)
async def http_error_handler(
    request: Request, exc: StarletteHTTPException
) -> JSONResponse:
    return JSONResponse(
        status_code=exc.status_code,
        content={
            "error": {
                "code": "http_error",
                "message": str(exc.detail),
                "request_id": request_id_ctx.get(),
                "details": None,
            }
        },
    )


@app.exception_handler(Exception)
async def unhandled_error_handler(request: Request, exc: Exception) -> JSONResponse:
    logger.exception(
        "unhandled exception",
        extra={
            "event": "request.unhandled",
            "method": request.method,
            "path": request.url.path,
        },
    )
    return JSONResponse(
        status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
        content={
            "error": {
                "code": "internal_error",
                "message": "An unexpected error occurred",
                "request_id": request_id_ctx.get(),
                "details": None,
            }
        },
    )


app.include_router(auth.router, prefix=settings.api_v1_prefix)
app.include_router(cars.router, prefix=settings.api_v1_prefix)
app.include_router(bookings.router, prefix=settings.api_v1_prefix)
app.include_router(documents.router, prefix=settings.api_v1_prefix)
app.include_router(admin.router, prefix=settings.api_v1_prefix)


@app.get("/", tags=["meta"], summary="Service index")
def index() -> dict:
    return {
        "service": settings.app_name,
        "version": settings.version,
        "docs": "/docs",
        "health": "/health",
    }


@app.get("/health", tags=["meta"], summary="Liveness probe")
def health() -> dict:
    return {
        "status": "ok",
        "version": settings.version,
        "commit": settings.git_commit,
        "environment": settings.environment,
    }


@app.get("/version", tags=["meta"], summary="Build information")
def version() -> dict:
    return {
        "version": settings.version,
        "commit": settings.git_commit,
        "environment": settings.environment,
    }


@app.get("/ready", tags=["meta"], summary="Readiness probe")
def ready(response: Response) -> dict:
    checks: dict[str, str] = {}

    try:
        with engine.connect() as connection:
            connection.execute(text("SELECT 1"))
        checks["database"] = "ok"
    except Exception:
        checks["database"] = "error"

    if settings.readiness_check_s3:
        try:
            storage = get_storage()
            storage.head_bucket(settings.s3_media_bucket)
            storage.head_bucket(settings.s3_docs_bucket)
            checks["storage"] = "ok"
        except Exception:
            checks["storage"] = "error"

    healthy = all(value == "ok" for value in checks.values())
    if not healthy:
        response.status_code = status.HTTP_503_SERVICE_UNAVAILABLE
    return {"status": "ready" if healthy else "degraded", "checks": checks}
