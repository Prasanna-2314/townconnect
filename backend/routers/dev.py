from fastapi import APIRouter, HTTPException, status

from .. import auth_utils, schemas
from ..config import settings
from ..services.email_service import OTPDeliveryError, deliver_otp_reliably

router = APIRouter(prefix="/api/dev", tags=["dev"])


@router.post("/test-otp")
def dev_test_otp(payload: schemas.DevTestOTPRequest):
    if settings.is_production:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND,
            detail="Not found.",
        )

    if not payload.email and not payload.phone:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Provide at least one of 'email' or 'phone'.",
        )

    results = {}
    otp = auth_utils.generate_secure_otp()

    if payload.email:
        if not auth_utils.is_valid_email(payload.email):
            raise HTTPException(status_code=400, detail="Invalid email format.")
        try:
            res = deliver_otp_reliably(
                preferred_channel="email",
                to_email=auth_utils.normalize_email(payload.email),
                to_phone=auth_utils.normalize_phone(payload.phone or ""),
                name="Dev Tester",
                otp=otp,
                purpose=payload.purpose,
                expire_minutes=settings.signup_otp_expire_minutes,
                allow_fallback=False,
            )
            results["email"] = {
                "status": "accepted",
                "provider": res.provider,
                "provider_response": res.provider_response,
                "masked_destination": auth_utils.mask_email(payload.email),
            }
        except OTPDeliveryError as exc:
            results["email"] = {
                "status": "failed",
                "error": exc.user_message,
                "details": exc.provider_details,
            }

    if payload.phone:
        if not auth_utils.is_valid_phone(payload.phone):
            raise HTTPException(status_code=400, detail="Invalid phone format.")
        normalized_phone = auth_utils.normalize_phone(payload.phone)
        try:
            res = deliver_otp_reliably(
                preferred_channel="sms",
                to_email=auth_utils.normalize_email(payload.email or ""),
                to_phone=normalized_phone,
                name="Dev Tester",
                otp=otp,
                purpose=payload.purpose,
                expire_minutes=settings.signup_otp_expire_minutes,
                allow_fallback=False,
            )
            results["sms"] = {
                "status": "accepted",
                "provider": res.provider,
                "provider_response": res.provider_response,
                "normalized_phone": normalized_phone,
                "masked_destination": auth_utils.mask_phone(normalized_phone),
            }
        except OTPDeliveryError as exc:
            results["sms"] = {
                "status": "failed",
                "error": exc.user_message,
                "details": exc.provider_details,
            }

    return {"environment": settings.app_env, "results": results}
