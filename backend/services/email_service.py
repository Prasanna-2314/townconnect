import base64
from dataclasses import dataclass
from email.message import EmailMessage
from email.utils import parseaddr
import html
import json
import logging
import smtplib
import time
from typing import Callable, Dict, Optional
import urllib.error
import urllib.parse
import urllib.request

from ..auth_utils import normalize_phone
from ..config import settings

logger = logging.getLogger("villageconnect.otp_delivery")

# Test hooks for automated tests (never enabled via API).
_test_otp_sink: Optional[Callable[[str, str, str, str], None]] = None
_test_transport_override: Optional[Callable[[str, str, str, str, int], Dict[str, str]]] = None


def set_test_otp_sink(sink: Optional[Callable[[str, str, str, str], None]]) -> None:
    """Register a test callback receiving (destination, channel, purpose, otp)."""
    global _test_otp_sink
    _test_otp_sink = sink


def set_test_transport_override(
    override: Optional[Callable[[str, str, str, str, int], Dict[str, str]]]
) -> None:
    """Register a mock transport callback (channel, destination, name, otp, expire_minutes) -> provider_response."""
    global _test_transport_override
    _test_transport_override = override


class OTPDeliveryError(Exception):
    """Raised when OTP delivery fails after retries and fallback."""

    def __init__(self, user_message: str, provider_details: str = "") -> None:
        super().__init__(user_message)
        self.user_message = user_message
        self.provider_details = provider_details


@dataclass
class DeliveryResult:
    channel: str
    provider: str
    fallback_used: bool
    provider_response: Dict[str, str]


def _build_otp_email_bodies(name: str, otp: str, purpose: str, expire_minutes: int) -> tuple[str, str]:
    safe_name = html.escape(name or "there")
    safe_otp = html.escape(otp)
    action_text = (
        "verify your VillageConnect account"
        if purpose == "signup"
        else "reset your VillageConnect password"
    )
    plain = (
        f"Hi {name or 'there'},\n\n"
        f"Use this 6-digit verification code to {action_text}:\n\n"
        f"    {otp}\n\n"
        f"This code expires in {expire_minutes} minutes and can only be used once.\n"
        f"If you did not request this, you can safely ignore this email.\n"
    )
    html_body = f"""<!DOCTYPE html>
<html>
<body style="font-family: Arial, Helvetica, sans-serif; background-color: #f6f8fa; margin: 0; padding: 24px;">
  <div style="max-width: 480px; margin: 0 auto; background: #ffffff; border-radius: 12px; padding: 28px; border: 1px solid #e5e7eb;">
    <h2 style="margin: 0 0 12px; color: #004A36;">VillageConnect Verification Code</h2>
    <p style="margin: 0 0 16px; color: #374151; font-size: 15px; line-height: 1.5;">
      Hi {safe_name}, use the code below to {html.escape(action_text)}:
    </p>
    <div style="background: #f0fdf4; border: 1px solid #bbf7d0; border-radius: 10px; padding: 18px; text-align: center; margin: 20px 0;">
      <span style="font-family: 'Courier New', monospace; font-size: 32px; font-weight: bold; letter-spacing: 8px; color: #004A36;">
        {safe_otp}
      </span>
    </div>
    <p style="margin: 0 0 8px; color: #4b5563; font-size: 13px;">
      This code expires in <strong>{expire_minutes} minutes</strong> and is single-use.
    </p>
    <p style="margin: 0; color: #6b7280; font-size: 12px;">
      If you did not request this code, please ignore this email.
    </p>
  </div>
</body>
</html>"""
    return plain, html_body


def _send_email_via_smtp(to_email: str, subject: str, plain_body: str, html_body: Optional[str] = None) -> Dict[str, str]:
    msg = EmailMessage()
    msg["Subject"] = subject
    msg["From"] = settings.smtp_from
    msg["To"] = to_email
    msg.set_content(plain_body)
    if html_body:
        msg.add_alternative(html_body, subtype="html")

    use_ssl = settings.smtp_use_ssl or settings.smtp_port == 465
    if use_ssl:
        with smtplib.SMTP_SSL(settings.smtp_host, settings.smtp_port, timeout=15) as server:
            if settings.smtp_user and settings.smtp_pass:
                server.login(settings.smtp_user, settings.smtp_pass)
            rejected = server.send_message(msg)
            status_code, status_msg = server.noop()
    else:
        with smtplib.SMTP(settings.smtp_host, settings.smtp_port, timeout=15) as server:
            server.ehlo()
            if settings.smtp_use_tls:
                server.starttls()
                server.ehlo()
            if settings.smtp_user and settings.smtp_pass:
                server.login(settings.smtp_user, settings.smtp_pass)
            rejected = server.send_message(msg)
            status_code, status_msg = server.noop()

    if rejected:
        raise RuntimeError(f"SMTP server rejected recipient(s): {rejected}")

    return {
        "provider": "smtp",
        "status": str(status_code),
        "detail": status_msg.decode("utf-8", errors="ignore") if isinstance(status_msg, bytes) else str(status_msg),
    }


def _send_email_via_resend(to_email: str, subject: str, plain_body: str, html_body: str) -> Dict[str, str]:
    payload = json.dumps(
        {
            "from": settings.smtp_from,
            "to": [to_email],
            "subject": subject,
            "html": html_body,
            "text": plain_body,
        }
    ).encode("utf-8")
    req = urllib.request.Request(
        "https://api.resend.com/emails",
        data=payload,
        headers={
            "Authorization": f"Bearer {settings.resend_api_key}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        raw = resp.read().decode("utf-8", errors="ignore")
        parsed = json.loads(raw) if raw else {}
        if resp.status not in (200, 201) or not parsed.get("id"):
            raise RuntimeError(f"Resend rejected message ({resp.status}): {raw}")
        return {"provider": "resend", "status": str(resp.status), "message_id": str(parsed.get("id"))}


def _send_email_via_brevo(to_email: str, subject: str, plain_body: str, html_body: str) -> Dict[str, str]:
    sender_name, sender_email = parseaddr(settings.smtp_from)
    if not sender_email:
        sender_email = settings.smtp_from.strip()
    payload = json.dumps(
        {
            "sender": {"name": sender_name or "VillageConnect", "email": sender_email},
            "to": [{"email": to_email}],
            "subject": subject,
            "htmlContent": html_body,
            "textContent": plain_body,
        }
    ).encode("utf-8")
    req = urllib.request.Request(
        "https://api.brevo.com/v3/smtp/email",
        data=payload,
        headers={
            "api-key": settings.brevo_api_key,
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        raw = resp.read().decode("utf-8", errors="ignore")
        parsed = json.loads(raw) if raw else {}
        if resp.status not in (200, 201, 202) or not parsed.get("messageId"):
            raise RuntimeError(f"Brevo rejected message ({resp.status}): {raw}")
        return {"provider": "brevo", "status": str(resp.status), "message_id": str(parsed.get("messageId"))}


def _send_sms_via_msg91(to_phone: str, otp: str) -> Dict[str, str]:
    e164 = normalize_phone(to_phone)
    mobile_digits = e164.lstrip("+")
    payload = {
        "template_id": settings.msg91_dlt_template_id,
        "sender": settings.msg91_sender_id,
        "short_url": "0",
        "mobiles": mobile_digits,
        "OTP": otp,
        "otp": otp,
    }
    if settings.dlt_entity_id:
        payload["DLT_TE_ID"] = settings.msg91_dlt_template_id

    req = urllib.request.Request(
        "https://control.msg91.com/api/v5/flow/",
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "authkey": settings.msg91_auth_key,
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        raw = resp.read().decode("utf-8", errors="ignore")
        parsed = json.loads(raw) if raw else {}
        if resp.status not in (200, 201) or parsed.get("type") == "error":
            raise RuntimeError(f"MSG91 error ({resp.status}): {raw}")
        return {
            "provider": "msg91",
            "status": str(resp.status),
            "request_id": str(parsed.get("message", "")),
        }


def _send_sms_via_twilio(to_phone: str, otp: str, purpose: str) -> Dict[str, str]:
    e164 = normalize_phone(to_phone)
    action = "verification" if purpose == "signup" else "password reset"
    body = f"Your VillageConnect {action} OTP is {otp}. It expires shortly and is single-use."
    url = f"https://api.twilio.com/2010-04-01/Accounts/{settings.twilio_account_sid}/Messages.json"
    data = urllib.parse.urlencode(
        {"To": e164, "From": settings.twilio_from_number, "Body": body}
    ).encode("utf-8")
    credentials = f"{settings.twilio_account_sid}:{settings.twilio_auth_token}".encode("utf-8")
    auth_header = base64.b64encode(credentials).decode("ascii")
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Authorization": f"Basic {auth_header}"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        raw = resp.read().decode("utf-8", errors="ignore")
        parsed = json.loads(raw) if raw else {}
        if resp.status not in (200, 201) or not parsed.get("sid"):
            raise RuntimeError(f"Twilio error ({resp.status}): {raw}")
        return {"provider": "twilio", "status": str(resp.status), "sid": str(parsed.get("sid"))}


def _send_sms_via_twilio_verify(to_phone: str, otp: str) -> Dict[str, str]:
    e164 = normalize_phone(to_phone)
    url = (
        f"https://verify.twilio.com/v2/Services/"
        f"{settings.twilio_verify_service_sid}/Verifications"
    )
    data = urllib.parse.urlencode(
        {"To": e164, "Channel": "sms", "CustomCode": otp}
    ).encode("utf-8")
    credentials = f"{settings.twilio_account_sid}:{settings.twilio_auth_token}".encode("utf-8")
    auth_header = base64.b64encode(credentials).decode("ascii")
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Authorization": f"Basic {auth_header}"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        raw = resp.read().decode("utf-8", errors="ignore")
        parsed = json.loads(raw) if raw else {}
        if resp.status not in (200, 201) or not parsed.get("sid"):
            raise RuntimeError(f"Twilio Verify error ({resp.status}): {raw}")
        return {
            "provider": "twilio_verify",
            "status": str(resp.status),
            "sid": str(parsed.get("sid")),
        }


def _dispatch_single_channel(
    channel: str,
    to_email: str,
    to_phone: str,
    name: str,
    otp: str,
    purpose: str,
    expire_minutes: int,
) -> Dict[str, str]:
    destination = to_email if channel == "email" else normalize_phone(to_phone)
    if _test_transport_override is not None:
        return _test_transport_override(channel, destination, name, otp, expire_minutes)

    if channel == "email":
        subject = (
            "Your VillageConnect Verification Code"
            if purpose == "signup"
            else "Your VillageConnect Password Reset Code"
        )
        plain, html_body = _build_otp_email_bodies(name, otp, purpose, expire_minutes)
        if settings.otp_delivery_mode == "smtp":
            return _send_email_via_smtp(to_email, subject, plain, html_body)
        if settings.otp_delivery_mode == "resend":
            return _send_email_via_resend(to_email, subject, plain, html_body)
        if settings.otp_delivery_mode == "brevo":
            return _send_email_via_brevo(to_email, subject, plain, html_body)
        if settings.is_development or settings.app_env == "test":
            print(f"[DEV OTP EMAIL] to={to_email} purpose={purpose} otp={otp} (expires in {expire_minutes}m)")
            return {"provider": "console", "status": "dev_console"}
        raise RuntimeError("No production email provider configured.")

    if channel == "sms":
        if settings.sms_provider == "msg91":
            return _send_sms_via_msg91(to_phone, otp)
        if settings.sms_provider == "twilio":
            return _send_sms_via_twilio(to_phone, otp, purpose)
        if settings.sms_provider == "twilio_verify":
            return _send_sms_via_twilio_verify(to_phone, otp)
        if settings.sms_provider == "console" and (settings.is_development or settings.app_env == "test"):
            e164 = normalize_phone(to_phone)
            print(f"[DEV OTP SMS] to={e164} purpose={purpose} otp={otp} (expires in {expire_minutes}m)")
            return {"provider": "console", "status": "dev_console"}
        raise RuntimeError("SMS provider is disabled or not configured.")

    raise ValueError(f"Unsupported OTP channel: {channel}")


def _is_channel_available(channel: str, to_email: str, to_phone: str) -> bool:
    if channel == "email":
        return bool(to_email)
    if channel == "sms":
        return bool(to_phone) and settings.sms_provider != "none"
    return False


def _send_with_retries(
    channel: str,
    to_email: str,
    to_phone: str,
    name: str,
    otp: str,
    purpose: str,
    expire_minutes: int,
) -> Dict[str, str]:
    max_attempts = 1 + max(0, settings.otp_retry_count)
    last_error: Optional[Exception] = None
    for attempt in range(max_attempts):
        try:
            response = _dispatch_single_channel(
                channel=channel,
                to_email=to_email,
                to_phone=to_phone,
                name=name,
                otp=otp,
                purpose=purpose,
                expire_minutes=expire_minutes,
            )
            logger.info(
                "OTP delivered channel=%s purpose=%s provider=%s response=%s",
                channel,
                purpose,
                response.get("provider", "unknown"),
                response,
            )
            return response
        except Exception as exc:
            last_error = exc
            logger.error(
                "OTP delivery attempt %d/%d failed channel=%s purpose=%s error=%s",
                attempt + 1,
                max_attempts,
                channel,
                purpose,
                repr(exc),
            )
            if attempt + 1 < max_attempts and settings.otp_retry_backoff_seconds > 0:
                time.sleep(settings.otp_retry_backoff_seconds * (attempt + 1))

    raise RuntimeError(str(last_error) if last_error else "Provider failed")


def deliver_otp_reliably(
    *,
    preferred_channel: str,
    to_email: str,
    to_phone: str,
    name: str,
    otp: str,
    purpose: str,
    expire_minutes: int,
    allow_fallback: bool = True,
) -> DeliveryResult:
    """Deliver OTP via preferred channel with up to 2 retries and optional alternate-channel fallback."""
    if _test_otp_sink is not None:
        dest = to_email if preferred_channel == "email" else normalize_phone(to_phone)
        _test_otp_sink(dest, preferred_channel, purpose, otp)

    primary_error: Optional[Exception] = None
    if _is_channel_available(preferred_channel, to_email, to_phone):
        try:
            resp = _send_with_retries(
                preferred_channel, to_email, to_phone, name, otp, purpose, expire_minutes
            )
            return DeliveryResult(
                channel=preferred_channel,
                provider=resp.get("provider", "unknown"),
                fallback_used=False,
                provider_response=resp,
            )
        except Exception as exc:
            primary_error = exc
    else:
        primary_error = RuntimeError(f"Channel '{preferred_channel}' is not available.")

    if allow_fallback:
        fallback_channel = "sms" if preferred_channel == "email" else "email"
        if _is_channel_available(fallback_channel, to_email, to_phone):
            try:
                if _test_otp_sink is not None:
                    dest = to_email if fallback_channel == "email" else normalize_phone(to_phone)
                    _test_otp_sink(dest, fallback_channel, purpose, otp)
                resp = _send_with_retries(
                    fallback_channel, to_email, to_phone, name, otp, purpose, expire_minutes
                )
                return DeliveryResult(
                    channel=fallback_channel,
                    provider=resp.get("provider", "unknown"),
                    fallback_used=True,
                    provider_response=resp,
                )
            except Exception as fallback_exc:
                raise OTPDeliveryError(
                    "We couldn't send the OTP. Please try again or use another method.",
                    provider_details=f"primary={primary_error}; fallback={fallback_exc}",
                )

    raise OTPDeliveryError(
        "We couldn't send the OTP. Please try again or use another method.",
        provider_details=str(primary_error or ""),
    )


def send_security_alert_email(to_email: str, name: str, ip_address: str, user_agent: str) -> None:
    subject = "New Sign-In Detected on Your VillageConnect Account"
    plain = (
        f"Hi {name},\n\n"
        f"We noticed a new sign-in to your VillageConnect account from an unrecognized device or IP.\n"
        f"IP Address: {ip_address or 'Unknown'}\n"
        f"Device: {user_agent or 'Unknown'}\n\n"
        f"If this was you, no action is needed. If not, reset your password immediately.\n"
    )
    try:
        if settings.otp_delivery_mode == "smtp":
            _send_email_via_smtp(to_email, subject, plain)
        elif settings.otp_delivery_mode == "resend":
            _send_email_via_resend(to_email, subject, plain, f"<p>{html.escape(plain)}</p>")
        elif settings.is_development:
            print(f"[DEV SECURITY ALERT] to={to_email} ip={ip_address} ua={user_agent}")
    except Exception as exc:
        logger.warning("Failed to send security alert email: %s", exc)
