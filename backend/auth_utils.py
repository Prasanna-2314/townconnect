import hashlib
import hmac
import re
import secrets
from datetime import datetime, timedelta, timezone
from typing import Optional

from jose import JWTError, jwt
from passlib.context import CryptContext

from .config import settings

pwd_context = CryptContext(schemes=["bcrypt"], deprecated="auto")

EMAIL_REGEX = re.compile(r"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$")
PHONE_STRIP_REGEX = re.compile(r"[\s\-\(\)]+")
E164_REGEX = re.compile(r"^\+[1-9]\d{7,14}$")
INDIA_LOCAL_REGEX = re.compile(r"^[6-9]\d{9}$")


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def ensure_utc(dt: Optional[datetime]) -> Optional[datetime]:
    """Normalize naive datetimes returned by SQLite into timezone-aware UTC."""
    if dt is None:
        return None
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def sanitize_text(value: str) -> str:
    return " ".join(value.strip().split())


def normalize_email(email: str) -> str:
    return email.strip().lower()


def is_valid_email(email: str) -> bool:
    return bool(EMAIL_REGEX.match(email.strip()))


def normalize_phone(phone: str) -> str:
    """Normalize phone numbers to E.164, supporting India (+91) local and prefixed formats."""
    cleaned = PHONE_STRIP_REGEX.sub("", phone.strip())
    if not cleaned:
        return ""
    if cleaned.startswith("+"):
        return cleaned
    if cleaned.startswith("00"):
        return "+" + cleaned[2:]
    if cleaned.startswith("0") and len(cleaned) == 11:
        cleaned = cleaned[1:]
    if len(cleaned) == 10 and cleaned.isdigit():
        return f"{settings.default_phone_country_code}{cleaned}"
    if len(cleaned) == 12 and cleaned.startswith("91") and cleaned.isdigit():
        return f"+{cleaned}"
    return f"+{cleaned}" if cleaned.isdigit() else cleaned


def is_valid_phone(phone: str) -> bool:
    normalized = normalize_phone(phone)
    if not E164_REGEX.match(normalized):
        return False
    if normalized.startswith("+91"):
        local = normalized[3:]
        return bool(INDIA_LOCAL_REGEX.match(local))
    return True


def mask_email(email: str) -> str:
    cleaned = normalize_email(email)
    if "@" not in cleaned:
        return "***"
    local, _, domain = cleaned.partition("@")
    prefix = local[0] if local else "*"
    return f"{prefix}***@{domain}"


def mask_phone(phone: str) -> str:
    normalized = normalize_phone(phone)
    if len(normalized) <= 4:
        return "****"
    last4 = normalized[-4:]
    if normalized.startswith("+91"):
        return f"+91 ******{last4}"
    return f"{'*' * max(4, len(normalized) - 4)}{last4}"


def validate_password_strength(password: str) -> Optional[str]:
    """Return an error string if password fails policy, otherwise None."""
    if len(password) < 8:
        return "Password must be at least 8 characters long."
    if not re.search(r"[A-Z]", password):
        return "Password must include at least one uppercase letter."
    if not re.search(r"[a-z]", password):
        return "Password must include at least one lowercase letter."
    if not re.search(r"\d", password):
        return "Password must include at least one number."
    if not re.search(r"[^A-Za-z0-9]", password):
        return "Password must include at least one special character."
    return None


def verify_password(plain_password: str, password_hash: str) -> bool:
    return pwd_context.verify(plain_password, password_hash)


def get_password_hash(password: str) -> str:
    return pwd_context.hash(password)


def generate_secure_otp() -> str:
    """Generate a cryptographically secure 6-digit OTP."""
    return f"{secrets.randbelow(1_000_000):06d}"


def hash_otp(user_id: int, purpose: str, otp: str) -> str:
    """Hash OTP with HMAC-SHA256 keyed by OTP_HMAC_SECRET and bound to user_id + purpose."""
    message = f"{user_id}:{purpose}:{otp}".encode("utf-8")
    return hmac.new(
        settings.otp_hmac_secret.encode("utf-8"),
        message,
        hashlib.sha256,
    ).hexdigest()


def verify_otp_hash(user_id: int, purpose: str, otp: str, expected_hash: str) -> bool:
    candidate = hash_otp(user_id, purpose, otp)
    return hmac.compare_digest(candidate, expected_hash)


def generate_refresh_token() -> str:
    return secrets.token_urlsafe(48)


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def create_access_token(user_id: int, role: str, session_id: int) -> str:
    now = utcnow()
    expire = now + timedelta(minutes=settings.access_token_expire_minutes)
    payload = {
        "sub": str(user_id),
        "role": role,
        "sid": session_id,
        "type": "access",
        "iat": int(now.timestamp()),
        "exp": int(expire.timestamp()),
    }
    return jwt.encode(payload, settings.secret_key, algorithm=settings.algorithm)


def create_reset_token(user_id: int, otp_id: int) -> str:
    now = utcnow()
    expire = now + timedelta(minutes=settings.reset_otp_expire_minutes)
    payload = {
        "sub": str(user_id),
        "otp_id": otp_id,
        "type": "reset",
        "iat": int(now.timestamp()),
        "exp": int(expire.timestamp()),
    }
    return jwt.encode(payload, settings.secret_key, algorithm=settings.algorithm)


def decode_token(token: str, expected_type: str) -> Optional[dict]:
    try:
        payload = jwt.decode(token, settings.secret_key, algorithms=[settings.algorithm])
    except JWTError:
        return None
    if payload.get("type") != expected_type:
        return None
    return payload
