import os
from dataclasses import dataclass
from pathlib import Path
from typing import List


def _load_dotenv_file(env_path: Path) -> None:
    """Load key=value pairs from .env into os.environ if not already set."""
    if not env_path.exists():
        return
    for raw_line in env_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, _, value = line.partition("=")
        key = key.strip()
        value = value.strip().strip('"').strip("'")
        if key and key not in os.environ:
            os.environ[key] = value


_ROOT_DIR = Path(__file__).resolve().parent.parent
_load_dotenv_file(_ROOT_DIR / ".env")


def _get_bool(key: str, default: bool = False) -> bool:
    val = os.getenv(key)
    if val is None:
        return default
    return val.strip().lower() in {"1", "true", "yes", "on"}


def _get_int(key: str, default: int) -> int:
    val = os.getenv(key)
    if val is None or not val.strip():
        return default
    return int(val.strip())


def _get_float(key: str, default: float) -> float:
    val = os.getenv(key)
    if val is None or not val.strip():
        return default
    return float(val.strip())


def _get_list(key: str, default: List[str]) -> List[str]:
    val = os.getenv(key)
    if val is None or not val.strip():
        return default
    return [item.strip() for item in val.split(",") if item.strip()]


def _require_env_vars(vars_map: dict, context_label: str) -> None:
    missing = [name for name, val in vars_map.items() if not val]
    if missing:
        raise RuntimeError(
            f"Missing required environment variables for {context_label}: {', '.join(missing)}. "
            "Check your .env configuration."
        )


@dataclass(frozen=True)
class Settings:
    app_env: str
    node_env: str
    https_only: bool
    secret_key: str
    otp_hmac_secret: str
    algorithm: str
    access_token_expire_minutes: int
    refresh_token_expire_days: int
    cookie_secure: bool
    cookie_samesite: str
    database_url: str
    allowed_origins: List[str]
    signup_otp_expire_minutes: int
    reset_otp_expire_minutes: int
    otp_max_attempts: int
    otp_resend_cooldown_seconds: int
    otp_max_resends_per_hour: int
    otp_retry_count: int
    otp_retry_backoff_seconds: float
    login_max_failed_attempts: int
    login_lockout_minutes: int
    otp_delivery_mode: str
    smtp_host: str
    smtp_port: int
    smtp_user: str
    smtp_pass: str
    smtp_from: str
    smtp_use_tls: bool
    smtp_use_ssl: bool
    resend_api_key: str
    brevo_api_key: str
    sms_provider: str
    default_phone_country_code: str
    msg91_auth_key: str
    msg91_sender_id: str
    msg91_dlt_template_id: str
    dlt_entity_id: str
    twilio_account_sid: str
    twilio_auth_token: str
    twilio_from_number: str
    twilio_verify_service_sid: str
    razorpay_key_id: str
    razorpay_key_secret: str
    razorpay_webhook_secret: str
    commission_percent: float

    @property
    def is_production(self) -> bool:
        return self.app_env == "production" or self.node_env == "production"

    @property
    def is_development(self) -> bool:
        return self.app_env == "development" or self.node_env == "development"


def load_settings() -> Settings:
    secret_key = os.getenv("SECRET_KEY", "").strip()
    otp_hmac_secret = os.getenv("OTP_HMAC_SECRET", "").strip()
    if not secret_key or secret_key.startswith("replace-with"):
        raise RuntimeError(
            "SECRET_KEY is missing or using placeholder value. Configure .env before starting."
        )
    if not otp_hmac_secret or otp_hmac_secret.startswith("replace-with"):
        raise RuntimeError(
            "OTP_HMAC_SECRET is missing or using placeholder value. Configure .env before starting."
        )

    app_env = os.getenv("APP_ENV", os.getenv("NODE_ENV", "development")).strip().lower()
    node_env = os.getenv("NODE_ENV", app_env).strip().lower()
    is_prod = app_env == "production" or node_env == "production"

    otp_delivery_mode = os.getenv("OTP_DELIVERY_MODE", "console").strip().lower()
    smtp_host = os.getenv("SMTP_HOST", "").strip()
    smtp_port = _get_int("SMTP_PORT", 587)
    smtp_user = os.getenv("SMTP_USER", "").strip()
    smtp_pass = os.getenv("SMTP_PASS", "").strip()
    smtp_from = os.getenv("SMTP_FROM", "no-reply@villageconnect.local").strip()
    smtp_use_tls = _get_bool("SMTP_USE_TLS", True)
    smtp_use_ssl = _get_bool("SMTP_USE_SSL", False)
    resend_api_key = os.getenv("RESEND_API_KEY", "").strip()
    brevo_api_key = os.getenv("BREVO_API_KEY", "").strip()

    sms_provider = os.getenv("SMS_PROVIDER", "console").strip().lower()
    msg91_auth_key = os.getenv("MSG91_AUTH_KEY", "").strip()
    msg91_sender_id = os.getenv("MSG91_SENDER_ID", "").strip()
    msg91_dlt_template_id = os.getenv("MSG91_DLT_TEMPLATE_ID", "").strip()
    dlt_entity_id = os.getenv("DLT_ENTITY_ID", "").strip()
    twilio_account_sid = os.getenv("TWILIO_ACCOUNT_SID", "").strip()
    twilio_auth_token = os.getenv("TWILIO_AUTH_TOKEN", "").strip()
    twilio_from_number = os.getenv("TWILIO_FROM_NUMBER", "").strip()
    twilio_verify_service_sid = os.getenv("TWILIO_VERIFY_SERVICE_SID", "").strip()
    razorpay_key_id = os.getenv("RAZORPAY_KEY_ID", "").strip()
    razorpay_key_secret = os.getenv("RAZORPAY_KEY_SECRET", "").strip()
    razorpay_webhook_secret = os.getenv("RAZORPAY_WEBHOOK_SECRET", "").strip()
    commission_percent = max(0.0, min(50.0, _get_float("COMMISSION_PERCENT", 10.0)))

    # Fail loudly at startup if configured providers are missing required secrets.
    if otp_delivery_mode == "smtp":
        _require_env_vars(
            {
                "SMTP_HOST": smtp_host,
                "SMTP_PORT": str(smtp_port),
                "SMTP_USER": smtp_user,
                "SMTP_PASS": smtp_pass,
                "SMTP_FROM": smtp_from,
            },
            "SMTP Email OTP",
        )
    elif otp_delivery_mode == "resend":
        _require_env_vars(
            {"RESEND_API_KEY": resend_api_key, "SMTP_FROM": smtp_from},
            "Resend Email OTP",
        )
    elif otp_delivery_mode == "brevo":
        _require_env_vars(
            {"BREVO_API_KEY": brevo_api_key, "SMTP_FROM": smtp_from},
            "Brevo Email OTP",
        )
    elif otp_delivery_mode == "console":
        if is_prod:
            raise RuntimeError(
                "OTP_DELIVERY_MODE=console is not allowed in production. Configure 'smtp', 'resend', or 'brevo'."
            )
    else:
        raise RuntimeError(f"Unsupported OTP_DELIVERY_MODE: {otp_delivery_mode}")

    if sms_provider == "msg91":
        _require_env_vars(
            {
                "MSG91_AUTH_KEY": msg91_auth_key,
                "MSG91_SENDER_ID": msg91_sender_id,
                "MSG91_DLT_TEMPLATE_ID": msg91_dlt_template_id,
            },
            "MSG91 SMS OTP",
        )
    elif sms_provider == "twilio":
        _require_env_vars(
            {
                "TWILIO_ACCOUNT_SID": twilio_account_sid,
                "TWILIO_AUTH_TOKEN": twilio_auth_token,
                "TWILIO_FROM_NUMBER": twilio_from_number,
            },
            "Twilio SMS OTP",
        )
    elif sms_provider == "twilio_verify":
        _require_env_vars(
            {
                "TWILIO_ACCOUNT_SID": twilio_account_sid,
                "TWILIO_AUTH_TOKEN": twilio_auth_token,
                "TWILIO_VERIFY_SERVICE_SID": twilio_verify_service_sid,
            },
            "Twilio Verify SMS OTP",
        )
    elif sms_provider == "console":
        if is_prod:
            raise RuntimeError(
                "SMS_PROVIDER=console is not allowed in production. Configure 'msg91', 'twilio', 'twilio_verify', or 'none'."
            )
    elif sms_provider != "none":
        raise RuntimeError(f"Unsupported SMS_PROVIDER: {sms_provider}")

    raw_database_url = os.getenv("DATABASE_URL", "sqlite:///./villageconnect.db").strip()
    if raw_database_url.startswith("postgres://"):
        raw_database_url = "postgresql://" + raw_database_url[len("postgres://"):]

    return Settings(
        app_env=app_env,
        node_env=node_env,
        https_only=_get_bool("HTTPS_ONLY", is_prod),
        secret_key=secret_key,
        otp_hmac_secret=otp_hmac_secret,
        algorithm=os.getenv("ALGORITHM", "HS256").strip(),
        access_token_expire_minutes=_get_int("ACCESS_TOKEN_EXPIRE_MINUTES", 15),
        refresh_token_expire_days=_get_int("REFRESH_TOKEN_EXPIRE_DAYS", 7),
        cookie_secure=_get_bool("COOKIE_SECURE", is_prod),
        cookie_samesite=os.getenv("COOKIE_SAMESITE", "lax").strip().lower(),
        database_url=raw_database_url,
        allowed_origins=_get_list(
            "ALLOWED_ORIGINS",
            ["http://localhost:8080", "http://127.0.0.1:8080"],
        ),
        signup_otp_expire_minutes=_get_int("SIGNUP_OTP_EXPIRE_MINUTES", 5),
        reset_otp_expire_minutes=_get_int("RESET_OTP_EXPIRE_MINUTES", 15),
        otp_max_attempts=_get_int("OTP_MAX_ATTEMPTS", 5),
        otp_resend_cooldown_seconds=_get_int("OTP_RESEND_COOLDOWN_SECONDS", 60),
        otp_max_resends_per_hour=_get_int("OTP_MAX_RESENDS_PER_HOUR", 5),
        otp_retry_count=_get_int("OTP_RETRY_COUNT", 2),
        otp_retry_backoff_seconds=_get_float("OTP_RETRY_BACKOFF_SECONDS", 0.5),
        login_max_failed_attempts=_get_int("LOGIN_MAX_FAILED_ATTEMPTS", 5),
        login_lockout_minutes=_get_int("LOGIN_LOCKOUT_MINUTES", 15),
        otp_delivery_mode=otp_delivery_mode,
        smtp_host=smtp_host,
        smtp_port=smtp_port,
        smtp_user=smtp_user,
        smtp_pass=smtp_pass,
        smtp_from=smtp_from,
        smtp_use_tls=smtp_use_tls,
        smtp_use_ssl=smtp_use_ssl,
        resend_api_key=resend_api_key,
        brevo_api_key=brevo_api_key,
        sms_provider=sms_provider,
        default_phone_country_code=os.getenv("DEFAULT_PHONE_COUNTRY_CODE", "+91").strip(),
        msg91_auth_key=msg91_auth_key,
        msg91_sender_id=msg91_sender_id,
        msg91_dlt_template_id=msg91_dlt_template_id,
        dlt_entity_id=dlt_entity_id,
        twilio_account_sid=twilio_account_sid,
        twilio_auth_token=twilio_auth_token,
        twilio_from_number=twilio_from_number,
        twilio_verify_service_sid=twilio_verify_service_sid,
        razorpay_key_id=razorpay_key_id,
        razorpay_key_secret=razorpay_key_secret,
        razorpay_webhook_secret=razorpay_webhook_secret,
        commission_percent=commission_percent,
    )


settings = load_settings()
