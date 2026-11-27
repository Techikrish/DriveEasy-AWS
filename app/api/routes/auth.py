from fastapi import APIRouter, status

from app.api.deps import DB, CurrentUser
from app.core.security import create_access_token
from app.schemas.auth import (
    LoginRequest,
    RegisterRequest,
    TokenResponse,
    UserResponse,
)
from app.services.auth import authenticate_user, register_user

router = APIRouter(prefix="/auth", tags=["auth"])


def _token_response(user) -> TokenResponse:
    token, expires_in = create_access_token(str(user.id), user.role.value)
    return TokenResponse(
        access_token=token,
        expires_in=expires_in,
        user=UserResponse.model_validate(user),
    )


@router.post(
    "/register",
    response_model=TokenResponse,
    status_code=status.HTTP_201_CREATED,
    summary="Create a customer account",
)
def register(payload: RegisterRequest, db: DB) -> TokenResponse:
    user = register_user(db, payload)
    return _token_response(user)


@router.post("/login", response_model=TokenResponse, summary="Log in and get a JWT")
def login(payload: LoginRequest, db: DB) -> TokenResponse:
    user = authenticate_user(db, payload.email, payload.password)
    return _token_response(user)


@router.get("/me", response_model=UserResponse, summary="Current user")
def me(user: CurrentUser) -> UserResponse:
    return UserResponse.model_validate(user)
