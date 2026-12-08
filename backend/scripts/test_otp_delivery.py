"""Dev script to verify Email and SMS OTP delivery and print provider responses."""
import argparse
import json
import sys

from backend import auth_utils
from backend.config import settings
from backend.services.email_service import OTPDeliveryError, deliver_otp_reliably


def main() -> int:
    parser = argparse.ArgumentParser(description="Send a test OTP via Email and/or SMS.")
    parser.add_argument("--email", default="test@example.com", help="Recipient email address")
    parser.add_argument("--phone", default="+919876543210", help="Recipient mobile number")
    args = parser.parse_args()

    print(f"ENV={settings.app_env} EMAIL_MODE={settings.otp_delivery_mode} SMS_PROVIDER={settings.sms_provider}")
    otp = auth_utils.generate_secure_otp()

    overall_ok = True

    if args.email:
        try:
            res = deliver_otp_reliably(
                preferred_channel="email",
                to_email=auth_utils.normalize_email(args.email),
                to_phone=auth_utils.normalize_phone(args.phone),
                name="OTP Delivery Test",
                otp=otp,
                purpose="signup",
                expire_minutes=settings.signup_otp_expire_minutes,
                allow_fallback=False,
            )
            print("EMAIL_RESULT:", json.dumps({"channel": res.channel, "provider": res.provider, "response": res.provider_response}))
        except OTPDeliveryError as exc:
            overall_ok = False
            print("EMAIL_ERROR:", exc.user_message, "| details:", exc.provider_details)

    if args.phone:
        try:
            res = deliver_otp_reliably(
                preferred_channel="sms",
                to_email=auth_utils.normalize_email(args.email),
                to_phone=auth_utils.normalize_phone(args.phone),
                name="OTP Delivery Test",
                otp=otp,
                purpose="signup",
                expire_minutes=settings.signup_otp_expire_minutes,
                allow_fallback=False,
            )
            print("SMS_RESULT:", json.dumps({"channel": res.channel, "provider": res.provider, "response": res.provider_response}))
        except OTPDeliveryError as exc:
            overall_ok = False
            print("SMS_ERROR:", exc.user_message, "| details:", exc.provider_details)

    return 0 if overall_ok else 1


if __name__ == "__main__":
    sys.exit(main())
