from datetime import timedelta
import math
from typing import Optional

from fastapi import APIRouter, Cookie, Depends, HTTPException, Request, Response, status
from fastapi.responses import JSONResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import or_
from sqlalchemy.orm import Session

from .. import auth_utils, models, schemas
from ..config import settings
from ..database import get_db
from ..services.email_service import (
    OTPDeliveryError,
    deliver_otp_reliably,
    send_security_alert_email,
)
from ..services.rate_limiter import get_client_ip, rate_limit

router = APIRouter(prefix="/auth", tags=["auth"])
bearer_scheme = HTTPBearer(auto_error=False)
REFRESH_COOKIE_NAME = "vc_refresh_token"


def _find_user_by_identifier(db: Session, identifier: str) -> Optional[models.User]:
    cleaned = identifier.strip()
    if "@" in cleaned:
        email = auth_utils.normalize_email(cleaned)
        return db.query(models.User).filter(models.User.email == email).first()
    phone = auth_utils.normalize_phone(cleaned)
    return db.query(models.User).filter(models.User.phone == phone).first()


def _masked_for_channel(user: models.User, channel: str) -> str:
    return (
        auth_utils.mask_email(user.email)
        if channel == "email"
        else auth_utils.mask_phone(user.phone)
    )


def _invalidate_unused_otps(db: Session, user_id: int, purpose: str) -> None:
    db.query(models.OTP).filter(
        models.OTP.user_id == user_id,
        models.OTP.purpose == purpose,
        models.OTP.used.is_(False),
    ).update({"used": True})


def _issue_and_send_otp(
    db: Session,
    user: models.User,
    purpose: str,
    channel: str,
    *,
    enforce_cooldown: bool = True,
    enforce_hourly_limit: bool = True,
    allow_channel_switch_bypass: bool = False,
) -> tuple[str, str, int, bool]:
    now = auth_utils.utcnow()
    latest = (
        db.query(models.OTP)
        .filter(models.OTP.user_id == user.id, models.OTP.purpose == purpose)
        .order_by(models.OTP.created_at.desc(), models.OTP.id.desc())
        .first()
    )
    if enforce_cooldown and latest is not None:
        switching_channel = allow_channel_switch_bypass and latest.channel != channel
        if not switching_channel:
            elapsed = (now - auth_utils.ensure_utc(latest.created_at)).total_seconds()
            if elapsed < settings.otp_resend_cooldown_seconds:
                wait_seconds = math.ceil(settings.otp_resend_cooldown_seconds - elapsed)
                raise HTTPException(
                    status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                    detail=f"Please wait {wait_seconds} seconds before requesting another OTP.",
                    headers={"Retry-After": str(wait_seconds)},
                )

    if enforce_hourly_limit:
        one_hour_ago = now - timedelta(hours=1)
        recent_count = (
            db.query(models.OTP)
            .filter(
                models.OTP.user_id == user.id,
                models.OTP.purpose == purpose,
                models.OTP.created_at >= one_hour_ago,
            )
            .count()
        )
        if recent_count >= settings.otp_max_resends_per_hour:
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail="Too many OTP requests. Please try again later.",
            )

    _invalidate_unused_otps(db, user.id, purpose)
    expire_minutes = (
        settings.signup_otp_expire_minutes
        if purpose == "signup"
        else settings.reset_otp_expire_minutes
    )
    plain_otp = auth_utils.generate_secure_otp()
    otp_record = models.OTP(
        user_id=user.id,
        otp_hash=auth_utils.hash_otp(user.id, purpose, plain_otp),
        channel=channel,
        purpose=purpose,
        expires_at=now + timedelta(minutes=expire_minutes),
        attempts=0,
        used=False,
    )
    db.add(otp_record)
    db.flush()

    try:
        delivery = deliver_otp_reliably(
            preferred_channel=channel,
            to_email=user.email,
            to_phone=user.phone,
            name=user.name,
            otp=plain_otp,
            purpose=purpose,
            expire_minutes=expire_minutes,
            allow_fallback=True,
        )
    except OTPDeliveryError as exc:
        db.rollback()
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail=exc.user_message,
        )

    otp_record.channel = delivery.channel
    db.commit()
    masked = _masked_for_channel(user, delivery.channel)
    return delivery.channel, masked, expire_minutes * 60, delivery.fallback_used


def _set_refresh_cookie(response: Response, refresh_token: str) -> None:
    response.set_cookie(
        key=REFRESH_COOKIE_NAME,
        value=refresh_token,
        max_age=settings.refresh_token_expire_days * 86400,
        httponly=True,
        secure=settings.cookie_secure,
        samesite=settings.cookie_samesite,
        path="/auth",
    )


def _clear_refresh_cookie(response: Response) -> None:
    response.delete_cookie(
        key=REFRESH_COOKIE_NAME,
        path="/auth",
        httponly=True,
        secure=settings.cookie_secure,
        samesite=settings.cookie_samesite,
    )


def _create_session_response(
    db: Session,
    user: models.User,
    request: Request,
    response: Response,
    message: str,
    device_info: Optional[str] = None,
) -> schemas.AuthSessionResponse:
    now = auth_utils.utcnow()
    raw_refresh = auth_utils.generate_refresh_token()
    ua = (device_info or request.headers.get("user-agent") or "")[:255]
    ip = get_client_ip(request)[:64]

    session = models.Session(
        user_id=user.id,
        refresh_token_hash=auth_utils.hash_token(raw_refresh),
        expires_at=now + timedelta(days=settings.refresh_token_expire_days),
        revoked=False,
        device_info=ua or None,
        ip_address=ip or None,
    )
    db.add(session)
    db.commit()
    db.refresh(session)

    access_token = auth_utils.create_access_token(
        user_id=user.id,
        role=user.role,
        session_id=session.id,
    )
    _set_refresh_cookie(response, raw_refresh)
    return schemas.AuthSessionResponse(
        message=message,
        access_token=access_token,
        refresh_token=raw_refresh,
        expires_in=settings.access_token_expire_minutes * 60,
        user=schemas.UserResponse.model_validate(user),
    )


def _verify_otp_record(
    db: Session,
    user: models.User,
    otp_code: str,
    purpose: str,
) -> models.OTP:
    now = auth_utils.utcnow()
    otp_record = (
        db.query(models.OTP)
        .filter(
            models.OTP.user_id == user.id,
            models.OTP.purpose == purpose,
            models.OTP.used.is_(False),
        )
        .order_by(models.OTP.created_at.desc(), models.OTP.id.desc())
        .first()
    )
    if otp_record is None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid OTP")

    if now > auth_utils.ensure_utc(otp_record.expires_at):
        otp_record.used = True
        db.commit()
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="OTP expired")

    if otp_record.attempts >= settings.otp_max_attempts:
        otp_record.used = True
        db.commit()
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Too many attempts. Please request a new OTP.",
        )

    if not auth_utils.verify_otp_hash(user.id, purpose, otp_code, otp_record.otp_hash):
        otp_record.attempts += 1
        if otp_record.attempts >= settings.otp_max_attempts:
            otp_record.used = True
            db.commit()
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Too many attempts. Please request a new OTP.",
            )
        db.commit()
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid OTP")

    otp_record.used = True
    return otp_record


def get_current_user(
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(bearer_scheme),
    db: Session = Depends(get_db),
) -> models.User:
    unauthorized = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Authentication required. Please log in.",
        headers={"WWW-Authenticate": "Bearer"},
    )
    if credentials is None or credentials.scheme.lower() != "bearer":
        raise unauthorized

    payload = auth_utils.decode_token(credentials.credentials, expected_type="access")
    if payload is None:
        raise unauthorized

    try:
        user_id = int(payload["sub"])
        session_id = int(payload["sid"])
    except (KeyError, TypeError, ValueError):
        raise unauthorized

    now = auth_utils.utcnow()
    session = (
        db.query(models.Session)
        .filter(
            models.Session.id == session_id,
            models.Session.user_id == user_id,
            models.Session.revoked.is_(False),
        )
        .first()
    )
    if session is None or now > auth_utils.ensure_utc(session.expires_at):
        raise unauthorized

    user = db.query(models.User).filter(models.User.id == user_id).first()
    if user is None or not user.is_verified:
        raise unauthorized
    return user


@router.post(
    "/signup",
    response_model=schemas.OTPChallengeResponse,
    status_code=status.HTTP_201_CREATED,
    dependencies=[Depends(rate_limit("signup", max_requests=10, window_seconds=300))],
)
def signup(payload: schemas.SignUpRequest, db: Session = Depends(get_db)):
    duplicate = (
        db.query(models.User)
        .filter(
            or_(
                models.User.email == payload.email,
                models.User.phone == payload.phone,
            )
        )
        .first()
    )
    if duplicate is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT,
            detail="An account with this email or phone number already exists.",
        )

    new_user = models.User(
        name=payload.name,
        email=payload.email,
        phone=payload.phone,
        password_hash=auth_utils.get_password_hash(payload.password),
        role=payload.role,
        preferred_verification_channel=payload.channel,
        is_verified=False,
    )
    db.add(new_user)
    db.flush()

    used_channel, masked_dest, expires_in, fallback_used = _issue_and_send_otp(
        db,
        new_user,
        "signup",
        payload.channel,
        enforce_cooldown=False,
        enforce_hourly_limit=False,
    )

    msg = f"OTP sent to {masked_dest}"
    if fallback_used:
        msg = f"Primary method failed; OTP sent via fallback to {masked_dest}"

    return schemas.OTPChallengeResponse(
        message=msg,
        identifier=new_user.email,
        channel=used_channel,
        masked_destination=masked_dest,
        purpose="signup",
        cooldown_seconds=settings.otp_resend_cooldown_seconds,
        expires_in_seconds=expires_in,
        fallback_used=fallback_used,
    )


@router.post(
    "/send-verification-otp",
    response_model=schemas.OTPChallengeResponse,
    dependencies=[Depends(rate_limit("send_verification_otp", max_requests=10, window_seconds=300))],
)
def send_verification_otp(
    payload: schemas.SendVerificationOTPRequest,
    db: Session = Depends(get_db),
):
    user = _find_user_by_identifier(db, payload.identifier)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Account not found. Please create an account first.",
        )
    if user.is_verified:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Account is already verified. Please log in.",
        )

    user.preferred_verification_channel = payload.channel
    used_channel, masked_dest, expires_in, fallback_used = _issue_and_send_otp(
        db,
        user,
        "signup",
        payload.channel,
        enforce_cooldown=True,
        enforce_hourly_limit=True,
        allow_channel_switch_bypass=True,
    )

    msg = f"OTP sent to {masked_dest}"
    if fallback_used:
        msg = f"Primary method failed; OTP sent via fallback to {masked_dest}"

    return schemas.OTPChallengeResponse(
        message=msg,
        identifier=user.email,
        channel=used_channel,
        masked_destination=masked_dest,
        purpose="signup",
        cooldown_seconds=settings.otp_resend_cooldown_seconds,
        expires_in_seconds=expires_in,
        fallback_used=fallback_used,
    )


@router.post(
    "/verify-otp",
    response_model=schemas.AuthSessionResponse,
    dependencies=[Depends(rate_limit("verify_otp", max_requests=15, window_seconds=300))],
)
def verify_signup_otp(
    payload: schemas.VerifyOTPRequest,
    request: Request,
    response: Response,
    db: Session = Depends(get_db),
):
    if payload.purpose != "signup":
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Use /auth/verify-reset-otp for password reset verification.",
        )

    user = _find_user_by_identifier(db, payload.identifier)
    if user is None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid OTP")

    _verify_otp_record(db, user, payload.otp, "signup")
    user.is_verified = True
    user.failed_login_attempts = 0
    user.locked_until = None
    db.commit()

    return _create_session_response(
        db=db,
        user=user,
        request=request,
        response=response,
        message="Account verified successfully.",
    )


@router.post(
    "/resend-otp",
    response_model=schemas.OTPChallengeResponse,
    dependencies=[Depends(rate_limit("resend_otp", max_requests=10, window_seconds=300))],
)
def resend_otp(payload: schemas.ResendOTPRequest, db: Session = Depends(get_db)):
    user = _find_user_by_identifier(db, payload.identifier)
    if user is None:
        if payload.purpose == "reset":
            is_email = "@" in payload.identifier
            channel = payload.channel or ("email" if is_email else "sms")
            masked = (
                auth_utils.mask_email(payload.identifier)
                if is_email
                else auth_utils.mask_phone(payload.identifier)
            )
            return schemas.OTPChallengeResponse(
                message=f"If an account matches, OTP sent to {masked}",
                identifier=payload.identifier,
                channel=channel,
                masked_destination=masked,
                purpose=payload.purpose,
                cooldown_seconds=settings.otp_resend_cooldown_seconds,
                expires_in_seconds=settings.reset_otp_expire_minutes * 60,
            )
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Account not found. Please create an account first.",
        )

    if payload.purpose == "signup" and user.is_verified:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Account is already verified. Please log in.",
        )

    target_channel = payload.channel or user.preferred_verification_channel or "email"
    if payload.purpose == "signup" and payload.channel:
        user.preferred_verification_channel = payload.channel

    used_channel, masked_dest, expires_in, fallback_used = _issue_and_send_otp(
        db,
        user,
        payload.purpose,
        target_channel,
        enforce_cooldown=True,
        enforce_hourly_limit=True,
        allow_channel_switch_bypass=bool(payload.channel),
    )

    msg = f"OTP sent to {masked_dest}"
    if fallback_used:
        msg = f"Primary method failed; OTP sent via fallback to {masked_dest}"

    return schemas.OTPChallengeResponse(
        message=msg,
        identifier=user.email,
        channel=used_channel,
        masked_destination=masked_dest,
        purpose=payload.purpose,
        cooldown_seconds=settings.otp_resend_cooldown_seconds,
        expires_in_seconds=expires_in,
        fallback_used=fallback_used,
    )


@router.post(
    "/login",
    response_model=schemas.AuthSessionResponse,
    dependencies=[Depends(rate_limit("login", max_requests=20, window_seconds=300))],
)
def login(
    payload: schemas.LoginRequest,
    request: Request,
    response: Response,
    db: Session = Depends(get_db),
):
    user = _find_user_by_identifier(db, payload.identifier)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Account not found. Please create an account first.",
        )

    now = auth_utils.utcnow()
    locked_until = auth_utils.ensure_utc(user.locked_until)
    if locked_until is not None and locked_until > now:
        remaining_minutes = max(1, math.ceil((locked_until - now).total_seconds() / 60))
        raise HTTPException(
            status_code=status.HTTP_423_LOCKED,
            detail=f"Account temporarily locked due to too many failed login attempts. Try again in {remaining_minutes} minute(s).",
        )
    if locked_until is not None and locked_until <= now:
        user.locked_until = None
        user.failed_login_attempts = 0

    if not auth_utils.verify_password(payload.password, user.password_hash):
        user.failed_login_attempts += 1
        if user.failed_login_attempts >= settings.login_max_failed_attempts:
            user.locked_until = now + timedelta(minutes=settings.login_lockout_minutes)
            db.commit()
            raise HTTPException(
                status_code=status.HTTP_423_LOCKED,
                detail=f"Too many failed attempts. Account locked for {settings.login_lockout_minutes} minutes.",
            )
        db.commit()
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Incorrect password. Please try again.",
        )

    user.failed_login_attempts = 0
    user.locked_until = None

    if not user.is_verified:
        db.commit()
        return JSONResponse(
            status_code=status.HTTP_403_FORBIDDEN,
            content={
                "detail": "Account not verified. Please choose where to receive your verification OTP.",
                "code": "UNVERIFIED_ACCOUNT",
                "identifier": user.email,
                "masked_email": auth_utils.mask_email(user.email),
                "masked_phone": auth_utils.mask_phone(user.phone),
                "preferred_channel": user.preferred_verification_channel,
            },
        )

    # Optional separate suspicious-login check (does not ask for OTP).
    current_ip = get_client_ip(request)[:64]
    current_ua = (payload.device_info or request.headers.get("user-agent") or "")[:255]
    if user.last_login_ip and (
        user.last_login_ip != current_ip or (user.last_login_ua and user.last_login_ua != current_ua)
    ):
        send_security_alert_email(user.email, user.name, current_ip, current_ua)

    user.last_login_ip = current_ip
    user.last_login_ua = current_ua
    db.commit()

    return _create_session_response(
        db=db,
        user=user,
        request=request,
        response=response,
        message="Login successful.",
        device_info=payload.device_info,
    )


@router.post(
    "/forgot-password",
    response_model=schemas.OTPChallengeResponse,
    dependencies=[Depends(rate_limit("forgot_password", max_requests=10, window_seconds=300))],
)
def forgot_password(payload: schemas.ForgotPasswordRequest, db: Session = Depends(get_db)):
    user = _find_user_by_identifier(db, payload.identifier)
    expires_in = settings.reset_otp_expire_minutes * 60
    if user is None:
        masked = (
            auth_utils.mask_email(payload.identifier)
            if "@" in payload.identifier
            else auth_utils.mask_phone(payload.identifier)
        )
        return schemas.OTPChallengeResponse(
            message=f"If an account matches, OTP sent to {masked}",
            identifier=payload.identifier,
            channel=payload.channel,
            masked_destination=masked,
            purpose="reset",
            cooldown_seconds=settings.otp_resend_cooldown_seconds,
            expires_in_seconds=expires_in,
        )

    used_channel, masked_dest, expires_in, fallback_used = _issue_and_send_otp(
        db,
        user,
        "reset",
        payload.channel,
        enforce_cooldown=True,
        enforce_hourly_limit=True,
        allow_channel_switch_bypass=True,
    )
    msg = f"OTP sent to {masked_dest}"
    if fallback_used:
        msg = f"Primary method failed; OTP sent via fallback to {masked_dest}"

    return schemas.OTPChallengeResponse(
        message=msg,
        identifier=user.email,
        channel=used_channel,
        masked_destination=masked_dest,
        purpose="reset",
        cooldown_seconds=settings.otp_resend_cooldown_seconds,
        expires_in_seconds=expires_in,
        fallback_used=fallback_used,
    )


@router.post(
    "/verify-reset-otp",
    response_model=schemas.VerifyResetOTPResponse,
    dependencies=[Depends(rate_limit("verify_reset_otp", max_requests=15, window_seconds=300))],
)
def verify_reset_otp(payload: schemas.VerifyOTPRequest, db: Session = Depends(get_db)):
    user = _find_user_by_identifier(db, payload.identifier)
    if user is None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Invalid OTP")

    otp_record = _verify_otp_record(db, user, payload.otp, "reset")
    db.commit()

    reset_token = auth_utils.create_reset_token(user_id=user.id, otp_id=otp_record.id)
    return schemas.VerifyResetOTPResponse(
        message="OTP verified. You may now set a new password.",
        reset_token=reset_token,
        expires_in_seconds=settings.reset_otp_expire_minutes * 60,
    )


@router.post(
    "/reset-password",
    response_model=schemas.MessageResponse,
    dependencies=[Depends(rate_limit("reset_password", max_requests=10, window_seconds=300))],
)
def reset_password(
    payload: schemas.ResetPasswordRequest,
    response: Response,
    db: Session = Depends(get_db),
):
    decoded = auth_utils.decode_token(payload.reset_token, expected_type="reset")
    if decoded is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Reset token is invalid or expired.",
        )

    try:
        user_id = int(decoded["sub"])
        otp_id = int(decoded["otp_id"])
    except (KeyError, TypeError, ValueError):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Reset token is invalid or expired.",
        )

    otp_record = (
        db.query(models.OTP)
        .filter(
            models.OTP.id == otp_id,
            models.OTP.user_id == user_id,
            models.OTP.purpose == "reset",
            models.OTP.used.is_(True),
        )
        .first()
    )
    if otp_record is None:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Reset token has already been used or is invalid.",
        )

    user = db.query(models.User).filter(models.User.id == user_id).first()
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Account not found.",
        )

    otp_record.purpose = "reset_done"
    user.password_hash = auth_utils.get_password_hash(payload.new_password)
    user.failed_login_attempts = 0
    user.locked_until = None

    # Invalidate ALL existing sessions after password reset.
    db.query(models.Session).filter(
        models.Session.user_id == user.id,
        models.Session.revoked.is_(False),
    ).update({"revoked": True})
    db.commit()

    _clear_refresh_cookie(response)
    return schemas.MessageResponse(
        message="Password reset successful. Please log in with your new password."
    )


@router.post("/refresh", response_model=schemas.AuthSessionResponse)
def refresh_session(
    request: Request,
    response: Response,
    payload: Optional[schemas.RefreshTokenRequest] = None,
    vc_refresh_token: Optional[str] = Cookie(default=None),
    db: Session = Depends(get_db),
):
    raw_token = (payload.refresh_token if payload else None) or vc_refresh_token
    if not raw_token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Refresh token missing.",
        )

    token_hash = auth_utils.hash_token(raw_token)
    session = (
        db.query(models.Session)
        .filter(
            models.Session.refresh_token_hash == token_hash,
            models.Session.revoked.is_(False),
        )
        .first()
    )
    now = auth_utils.utcnow()
    if session is None or now > auth_utils.ensure_utc(session.expires_at):
        _clear_refresh_cookie(response)
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Session expired. Please log in again.",
        )

    user = db.query(models.User).filter(models.User.id == session.user_id).first()
    if user is None or not user.is_verified:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Account is unavailable or unverified.",
        )

    session.revoked = True
    db.commit()

    return _create_session_response(
        db=db,
        user=user,
        request=request,
        response=response,
        message="Session refreshed.",
    )


@router.post("/logout", response_model=schemas.MessageResponse)
def logout(
    response: Response,
    payload: Optional[schemas.LogoutRequest] = None,
    credentials: Optional[HTTPAuthorizationCredentials] = Depends(bearer_scheme),
    vc_refresh_token: Optional[str] = Cookie(default=None),
    db: Session = Depends(get_db),
):
    raw_token = (payload.refresh_token if payload else None) or vc_refresh_token
    if raw_token:
        token_hash = auth_utils.hash_token(raw_token)
        db.query(models.Session).filter(
            models.Session.refresh_token_hash == token_hash
        ).update({"revoked": True})

    if credentials and credentials.scheme.lower() == "bearer":
        decoded = auth_utils.decode_token(credentials.credentials, expected_type="access")
        if decoded and "sid" in decoded:
            try:
                db.query(models.Session).filter(
                    models.Session.id == int(decoded["sid"])
                ).update({"revoked": True})
            except (TypeError, ValueError):
                pass

    db.commit()
    _clear_refresh_cookie(response)
    return schemas.MessageResponse(message="Logged out successfully.")


@router.get("/me", response_model=schemas.UserResponse)
def get_me(current_user: models.User = Depends(get_current_user)):
    return schemas.UserResponse.model_validate(current_user)
