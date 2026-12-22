import re
from datetime import datetime
from typing import Annotated, Literal, Optional, Union
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from .auth_utils import (
    is_valid_email,
    is_valid_phone,
    normalize_email,
    normalize_phone,
    sanitize_text,
    validate_password_strength,
)


class SignUpRequest(BaseModel):
    name: str = Field(..., min_length=2, max_length=120)
    email: str = Field(..., max_length=255)
    phone: str = Field(..., max_length=32)
    password: str = Field(..., min_length=8, max_length=128)
    confirm_password: str = Field(..., min_length=8, max_length=128)
    channel: Literal["email", "sms"] = "email"
    role: Literal["Customer", "Worker"] = "Customer"

    @field_validator("name")
    @classmethod
    def clean_name(cls, v: str) -> str:
        cleaned = sanitize_text(v)
        if len(cleaned) < 2:
            raise ValueError("Full name must be at least 2 characters.")
        return cleaned

    @field_validator("email")
    @classmethod
    def check_email(cls, v: str) -> str:
        normalized = normalize_email(v)
        if not is_valid_email(normalized):
            raise ValueError("Please enter a valid email address.")
        return normalized

    @field_validator("phone")
    @classmethod
    def check_phone(cls, v: str) -> str:
        normalized = normalize_phone(v)
        if not is_valid_phone(normalized):
            raise ValueError("Please enter a valid phone number (e.g. +919876543210 or 10-digit mobile).")
        return normalized

    @field_validator("password")
    @classmethod
    def check_password(cls, v: str) -> str:
        err = validate_password_strength(v)
        if err:
            raise ValueError(err)
        return v

    @model_validator(mode="after")
    def passwords_match(self) -> "SignUpRequest":
        if self.password != self.confirm_password:
            raise ValueError("Passwords do not match.")
        return self


class SendVerificationOTPRequest(BaseModel):
    identifier: str = Field(..., min_length=3, max_length=255)
    channel: Literal["email", "sms"] = "email"

    @field_validator("identifier")
    @classmethod
    def clean_identifier(cls, v: str) -> str:
        return v.strip()


class VerifyOTPRequest(BaseModel):
    identifier: str = Field(..., min_length=3, max_length=255)
    otp: str = Field(..., min_length=6, max_length=6)
    purpose: Literal["signup", "reset"] = "signup"

    @field_validator("identifier")
    @classmethod
    def clean_identifier(cls, v: str) -> str:
        return v.strip()

    @field_validator("otp")
    @classmethod
    def check_otp(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned.isdigit() or len(cleaned) != 6:
            raise ValueError("OTP must be a 6-digit number.")
        return cleaned


class ResendOTPRequest(BaseModel):
    identifier: str = Field(..., min_length=3, max_length=255)
    purpose: Literal["signup", "reset"] = "signup"
    channel: Optional[Literal["email", "sms"]] = None

    @field_validator("identifier")
    @classmethod
    def clean_identifier(cls, v: str) -> str:
        return v.strip()


class LoginRequest(BaseModel):
    identifier: str = Field(..., min_length=3, max_length=255)
    password: str = Field(..., min_length=1, max_length=128)
    device_info: Optional[str] = Field(default=None, max_length=255)

    @field_validator("identifier")
    @classmethod
    def clean_identifier(cls, v: str) -> str:
        return v.strip()


class ForgotPasswordRequest(BaseModel):
    identifier: str = Field(..., min_length=3, max_length=255)
    channel: Literal["email", "sms"] = "email"

    @field_validator("identifier")
    @classmethod
    def clean_identifier(cls, v: str) -> str:
        return v.strip()


class ResetPasswordRequest(BaseModel):
    reset_token: str = Field(..., min_length=10)
    new_password: str = Field(..., min_length=8, max_length=128)
    confirm_password: str = Field(..., min_length=8, max_length=128)

    @field_validator("new_password")
    @classmethod
    def check_new_password(cls, v: str) -> str:
        err = validate_password_strength(v)
        if err:
            raise ValueError(err)
        return v

    @model_validator(mode="after")
    def passwords_match(self) -> "ResetPasswordRequest":
        if self.new_password != self.confirm_password:
            raise ValueError("Passwords do not match.")
        return self


class RefreshTokenRequest(BaseModel):
    refresh_token: Optional[str] = None


class LogoutRequest(BaseModel):
    refresh_token: Optional[str] = None


class DevTestOTPRequest(BaseModel):
    email: Optional[str] = None
    phone: Optional[str] = None
    purpose: Literal["signup", "reset"] = "signup"


class UserResponse(BaseModel):
    id: int
    name: str
    email: str
    phone: str
    role: str
    is_verified: bool
    preferred_verification_channel: str
    created_at: datetime

    model_config = ConfigDict(from_attributes=True)


class AuthSessionResponse(BaseModel):
    message: str
    access_token: str
    refresh_token: str
    token_type: str = "bearer"
    expires_in: int
    user: UserResponse


class OTPChallengeResponse(BaseModel):
    message: str
    identifier: str
    channel: Literal["email", "sms"]
    masked_destination: str
    purpose: Literal["signup", "reset"]
    cooldown_seconds: int
    expires_in_seconds: int
    fallback_used: bool = False


class VerifyResetOTPResponse(BaseModel):
    message: str
    reset_token: str
    expires_in_seconds: int


class MessageResponse(BaseModel):
    message: str


class WorkerProfileUpsertRequest(BaseModel):
    profession: str = Field(..., min_length=2, max_length=80)
    starting_price: float = Field(..., ge=0.0)
    experience_years: int = Field(default=0, ge=0, le=60)
    bio: str = Field(default="", max_length=500)
    skills: str = Field(default="", max_length=500)
    service_area: str = Field(default="", max_length=255)
    service_radius_km: int = Field(default=5, ge=1, le=100)
    languages: str = Field(default="", max_length=255)
    is_available: bool = True
    phone_public: Optional[str] = Field(default=None, max_length=32)
    location_lat: Optional[float] = Field(default=None, ge=-90.0, le=90.0)
    location_lng: Optional[float] = Field(default=None, ge=-180.0, le=180.0)

    @field_validator("phone_public")
    @classmethod
    def clean_phone_public(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        if not cleaned:
            return None
        if not is_valid_phone(cleaned):
            raise ValueError("Enter a valid public phone number.")
        return normalize_phone(cleaned)

    @field_validator("profession")
    @classmethod
    def check_profession(cls, v: str) -> str:
        cleaned = sanitize_text(v)
        if len(cleaned) < 2:
            raise ValueError("Profession is required.")
        return cleaned

    @field_validator("bio", "skills", "service_area", "languages")
    @classmethod
    def clean_optional_text(cls, v: str) -> str:
        return v.strip()


class WorkerAvailabilityUpdate(BaseModel):
    is_available: bool
    location_lat: Optional[float] = Field(default=None, ge=-90.0, le=90.0)
    location_lng: Optional[float] = Field(default=None, ge=-180.0, le=180.0)


class WorkerProfileCreate(BaseModel):
    profession: str = Field(..., min_length=2, max_length=80)
    starting_price: float = Field(..., ge=0.0)


class WorkerProfileResponse(BaseModel):
    id: int
    user_id: int
    worker_name: str = ""
    worker_phone: str = ""
    profession: str
    bio: str = ""
    skills: str = ""
    experience_years: int = 0
    service_area: str = ""
    service_radius_km: int = 5
    languages: str = ""
    rating: float
    completed_jobs: int
    starting_price: float
    is_available: bool
    phone_public: Optional[str] = None
    location_lat: Optional[float] = None
    location_lng: Optional[float] = None
    razorpay_account_id: Optional[str] = None
    kyc_status: str = "not_submitted"
    payout_method: Optional[str] = None
    payout_account_last4: Optional[str] = None
    payout_ifsc: Optional[str] = None
    payout_upi_id: Optional[str] = None
    payout_business_type: str = "individual"
    payout_beneficiary_name: Optional[str] = None
    payout_kyc_notes: Optional[str] = None
    updated_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)


BookingStatusType = Literal[
    "Requested",
    "Accepted",
    "OnTheWay",
    "Arrived",
    "Completed",
    "Cancelled",
    "Rejected",
]


class BookingCreateRequest(BaseModel):
    worker_profile_id: int = Field(..., ge=1)
    service_type: str = Field(..., min_length=2, max_length=100)
    description: str = Field(..., min_length=3, max_length=1000)
    preferred_date: str = Field(..., min_length=1, max_length=64)
    preferred_time: str = Field(..., min_length=1, max_length=64)
    work_address: Optional[str] = Field(default=None, max_length=255)
    work_landmark: Optional[str] = Field(default=None, max_length=255)
    work_lat: Optional[float] = Field(default=None, ge=-90.0, le=90.0)
    work_lng: Optional[float] = Field(default=None, ge=-180.0, le=180.0)
    service_address: Optional[str] = Field(default=None, max_length=255)
    customer_lat: Optional[float] = Field(default=None, ge=-90.0, le=90.0)
    customer_lng: Optional[float] = Field(default=None, ge=-180.0, le=180.0)
    consent_shared: bool = Field(default=True)

    @model_validator(mode="after")
    def normalize_work_location(self) -> "BookingCreateRequest":
        resolved_lat = self.work_lat if self.work_lat is not None else self.customer_lat
        resolved_lng = self.work_lng if self.work_lng is not None else self.customer_lng
        if resolved_lat is None or resolved_lng is None:
            raise ValueError("Work location coordinates (work_lat, work_lng) are required.")
        if abs(resolved_lat) < 1e-6 and abs(resolved_lng) < 1e-6:
            raise ValueError("Work location coordinates cannot be (0.0, 0.0).")
        self.work_lat = resolved_lat
        self.work_lng = resolved_lng
        self.customer_lat = resolved_lat
        self.customer_lng = resolved_lng

        raw_addr = self.work_address if self.work_address is not None else self.service_address
        cleaned_addr = raw_addr.strip() if raw_addr else None
        self.work_address = cleaned_addr or None
        self.service_address = self.work_address
        self.work_landmark = (self.work_landmark.strip() or None) if self.work_landmark else None
        return self

    @field_validator("service_type", "description", "preferred_date", "preferred_time")
    @classmethod
    def check_required_text(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Field cannot be empty.")
        return cleaned

    @field_validator("consent_shared")
    @classmethod
    def check_consent(cls, v: bool) -> bool:
        if not v:
            raise ValueError("Consent is required to share phone number and location with the worker.")
        return v


class BookingWorkLocationUpdateRequest(BaseModel):
    work_lat: float = Field(..., ge=-90.0, le=90.0)
    work_lng: float = Field(..., ge=-180.0, le=180.0)
    work_address: str = Field(..., min_length=2, max_length=255)
    work_landmark: Optional[str] = Field(default=None, max_length=255)

    @model_validator(mode="after")
    def validate_non_zero_coords(self) -> "BookingWorkLocationUpdateRequest":
        if abs(self.work_lat) < 1e-6 and abs(self.work_lng) < 1e-6:
            raise ValueError("Work location coordinates cannot be (0.0, 0.0).")
        return self

    @field_validator("work_address")
    @classmethod
    def clean_work_address(cls, v: str) -> str:
        cleaned = v.strip()
        if len(cleaned) < 2:
            raise ValueError("Work address is required.")
        return cleaned

    @field_validator("work_landmark")
    @classmethod
    def clean_work_landmark(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        cleaned = v.strip()
        return cleaned or None


class BookingStatusUpdateRequest(BaseModel):
    status: Literal[
        "Accepted",
        "Rejected",
        "OnTheWay",
        "Arrived",
        "Completed",
        "Cancelled",
    ]


class BookingLocationUpdateRequest(BaseModel):
    worker_lat: float = Field(..., ge=-90.0, le=90.0)
    worker_lng: float = Field(..., ge=-180.0, le=180.0)
    worker_heading: Optional[float] = Field(default=None, ge=0.0, le=360.0)


class WorkerLocationPayload(BaseModel):
    lat: float
    lng: float
    heading: Optional[float] = None
    updated_at: Optional[datetime] = None


class BookingCustomerView(BaseModel):
    viewer_role: Literal["Customer"] = "Customer"
    id: int
    customer_id: int
    worker_profile_id: int
    worker_user_id: Optional[int] = None
    customer_name: str = ""
    worker_name: str = ""
    worker_phone: str = ""
    worker_profession: str = ""
    worker_rating: float = 5.0
    worker_base_lat: Optional[float] = None
    worker_base_lng: Optional[float] = None
    service_type: str
    description: str
    preferred_date: str
    preferred_time: str
    service_address: Optional[str] = None
    work_address: Optional[str] = None
    work_landmark: Optional[str] = None
    work_locality: Optional[str] = None
    work_lat: Optional[float] = None
    work_lng: Optional[float] = None
    work_location_updated_at: Optional[datetime] = None
    approx_lat: Optional[float] = None
    approx_lng: Optional[float] = None
    distance_km: Optional[float] = None
    status: str
    customer_lat: Optional[float] = None
    customer_lng: Optional[float] = None
    worker_lat: Optional[float] = None
    worker_lng: Optional[float] = None
    worker_heading: Optional[float] = None
    worker_location_updated_at: Optional[datetime] = None
    worker_location: Optional[WorkerLocationPayload] = None
    created_at: datetime
    updated_at: datetime

    model_config = ConfigDict(from_attributes=True)


class BookingWorkerView(BaseModel):
    viewer_role: Literal["Worker"] = "Worker"
    id: int
    customer_id: int
    worker_profile_id: int
    worker_user_id: Optional[int] = None
    customer_name: str = ""
    customer_phone: Optional[str] = None
    worker_name: str = ""
    worker_profession: str = ""
    worker_rating: float = 5.0
    service_type: str
    description: str
    preferred_date: str
    preferred_time: str
    service_address: Optional[str] = None
    work_address: Optional[str] = None
    work_landmark: Optional[str] = None
    work_locality: Optional[str] = None
    work_lat: Optional[float] = None
    work_lng: Optional[float] = None
    work_location_updated_at: Optional[datetime] = None
    approx_lat: Optional[float] = None
    approx_lng: Optional[float] = None
    distance_km: Optional[float] = None
    status: str
    customer_lat: Optional[float] = None
    customer_lng: Optional[float] = None
    worker_lat: Optional[float] = None
    worker_lng: Optional[float] = None
    worker_heading: Optional[float] = None
    worker_location_updated_at: Optional[datetime] = None
    worker_location: Optional[WorkerLocationPayload] = None
    created_at: datetime
    updated_at: datetime

    model_config = ConfigDict(from_attributes=True)


BookingResponse = Annotated[
    Union[BookingCustomerView, BookingWorkerView],
    Field(discriminator="viewer_role"),
]


class BookingTrackingResponse(BaseModel):
    booking_id: int
    status: str
    worker_user_id: Optional[int] = None
    worker_name: str
    worker_profession: str
    worker_phone: Optional[str] = None
    worker_lat: Optional[float] = None
    worker_lng: Optional[float] = None
    worker_heading: Optional[float] = None
    worker_location_updated_at: Optional[datetime] = None
    worker_location: Optional[WorkerLocationPayload] = None
    worker_base_lat: Optional[float] = None
    worker_base_lng: Optional[float] = None
    customer_lat: Optional[float] = None
    customer_lng: Optional[float] = None
    work_lat: Optional[float] = None
    work_lng: Optional[float] = None
    work_address: Optional[str] = None
    work_landmark: Optional[str] = None
    work_locality: Optional[str] = None
    work_location_updated_at: Optional[datetime] = None
    approx_lat: Optional[float] = None
    approx_lng: Optional[float] = None
    distance_km: Optional[float] = None
    updated_at: datetime


class ConversationCreateRequest(BaseModel):
    other_user_id: int = Field(..., ge=1)
    booking_id: Optional[int] = Field(default=None, ge=1)


class ConversationResponse(BaseModel):
    id: int
    customer_id: int
    worker_user_id: int
    booking_id: Optional[int] = None
    other_user_id: int
    other_user_name: str
    other_user_role: str
    last_message_preview: Optional[str] = None
    last_message_type: Optional[str] = None
    last_message_at: datetime
    unread_count: int = 0
    created_at: datetime


class MessageCreateRequest(BaseModel):
    text: str = Field(..., min_length=1, max_length=1000)

    @field_validator("text")
    @classmethod
    def clean_text(cls, v: str) -> str:
        cleaned = v.strip()
        if not cleaned:
            raise ValueError("Message text cannot be empty.")
        if len(cleaned) > 1000:
            raise ValueError("Message cannot exceed 1000 characters.")
        return cleaned


class ChatMessageResponse(BaseModel):
    id: int
    conversation_id: int
    sender_id: int
    type: Literal["text", "voice"]
    text: Optional[str] = None
    audio_url: Optional[str] = None
    audio_duration_sec: Optional[int] = None
    created_at: datetime
    read_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)


class RequirementBase(BaseModel):
    service_category: str
    description: str
    date: str
    time: str
    budget: float


class RequirementCreate(RequirementBase):
    pass


class RequirementResponse(RequirementBase):
    id: int
    customer_id: int
    status: str

    model_config = ConfigDict(from_attributes=True)


KycStatusType = Literal[
    "not_submitted",
    "created",
    "under_review",
    "activated",
    "needs_clarification",
    "rejected",
]


class PayoutAccountCreateRequest(BaseModel):
    full_name: str = Field(..., min_length=2, max_length=120)
    phone: str = Field(..., min_length=10, max_length=32)
    email: str = Field(..., max_length=255)
    pan: str = Field(..., min_length=10, max_length=10)
    business_type: Literal[
        "individual",
        "proprietorship",
        "partnership",
        "private_limited",
    ] = "individual"
    bank_account_number: Optional[str] = Field(default=None, max_length=24)
    ifsc_code: Optional[str] = Field(default=None, max_length=16)
    upi_id: Optional[str] = Field(default=None, max_length=120)

    @model_validator(mode="after")
    def validate_payout_fields(self) -> "PayoutAccountCreateRequest":
        import re

        self.full_name = sanitize_text(self.full_name)
        if len(self.full_name) < 2:
            raise ValueError("Full name is required.")
        if not is_valid_phone(self.phone):
            raise ValueError("Enter a valid mobile number.")
        self.phone = normalize_phone(self.phone)
        if not is_valid_email(self.email):
            raise ValueError("Enter a valid email address.")
        self.email = normalize_email(self.email)

        clean_pan = self.pan.strip().upper()
        if not re.match(r"^[A-Z]{5}[0-9]{4}[A-Z]$", clean_pan):
            raise ValueError("Enter a valid 10-character PAN (e.g. ABCDE1234F).")
        self.pan = clean_pan

        acct = self.bank_account_number.strip() if self.bank_account_number else ""
        ifsc = self.ifsc_code.strip().upper() if self.ifsc_code else ""
        upi = self.upi_id.strip() if self.upi_id else ""

        if acct:
            if not re.match(r"^[0-9]{9,18}$", acct):
                raise ValueError("Bank account number must be 9 to 18 digits.")
            if not re.match(r"^[A-Z]{4}0[A-Z0-9]{6}$", ifsc):
                raise ValueError("Enter a valid 11-character IFSC code (e.g. HDFC0001234).")
            self.bank_account_number = acct
            self.ifsc_code = ifsc
            self.upi_id = None
        elif upi:
            if not re.match(r"^[a-zA-Z0-9._-]{2,}@[a-zA-Z0-9._-]{2,}$", upi):
                raise ValueError("Enter a valid UPI ID (e.g. name@okaxis).")
            self.upi_id = upi
            self.bank_account_number = None
            self.ifsc_code = None
        else:
            raise ValueError("Provide either Bank Account + IFSC or a UPI ID.")
        return self


class JobPayRequest(BaseModel):
    amount_inr: Optional[float] = Field(default=None, gt=0.0, le=500000.0)


class JobPayOrderResponse(BaseModel):
    payment_id: int
    booking_id: int
    order_id: str
    amount: int
    commission_paise: int
    worker_amount_paise: int
    currency: str = "INR"
    key_id: str


class PaymentVerifyRequest(BaseModel):
    razorpay_order_id: str = Field(..., min_length=4, max_length=64)
    razorpay_payment_id: str = Field(..., min_length=4, max_length=64)
    razorpay_signature: str = Field(..., min_length=16, max_length=256)


class PaymentResponse(BaseModel):
    id: int
    booking_id: int
    customer_id: int
    worker_profile_id: int
    amount_paise: int
    commission_paise: int
    worker_amount_paise: int
    commission_percent: float
    currency: str
    razorpay_order_id: str
    razorpay_payment_id: Optional[str] = None
    razorpay_transfer_id: Optional[str] = None
    razorpay_refund_id: Optional[str] = None
    status: str
    failure_reason: Optional[str] = None
    service_type: str = ""
    customer_name: str = ""
    booking_status: str = ""
    customer_confirmed_at: Optional[datetime] = None
    dispute_status: Optional[str] = None
    dispute_reason: Optional[str] = None
    created_at: datetime
    updated_at: datetime

    model_config = ConfigDict(from_attributes=True)


class JobDisputeRequest(BaseModel):
    reason: str = Field(..., min_length=4, max_length=255)


class DisputeResolveRequest(BaseModel):
    decision: Literal["release", "refund"]


class WorkerEarningsResponse(BaseModel):
    kyc_status: str
    razorpay_account_id: Optional[str] = None
    payout_account_last4: Optional[str] = None
    total_earned_paise: int
    pending_held_paise: int
    released_paise: int
    total_commission_paise: int
    transactions: list[PaymentResponse] = []


def _parse_version_tuple(raw: str) -> tuple[int, ...]:
    core = raw.strip().split("+", 1)[0]
    parts = [int(p) for p in core.split(".")]
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts)


class AppVersionResponse(BaseModel):
    latest_version: str
    min_required_version: str
    apk_url: str
    release_notes: str
    updated_at: Optional[datetime] = None

    model_config = ConfigDict(from_attributes=True)


class AppVersionUpdateRequest(BaseModel):
    latest_version: str = Field(..., min_length=3, max_length=32)
    min_required_version: str = Field(..., min_length=3, max_length=32)
    apk_url: str = Field(default="", max_length=500)
    release_notes: str = Field(default="", max_length=4000)

    @field_validator("latest_version", "min_required_version")
    @classmethod
    def validate_semver(cls, value: str) -> str:
        cleaned = value.strip()
        if not re.match(r"^\d+\.\d+\.\d+(\+\d+)?$", cleaned):
            raise ValueError("Version must follow MAJOR.MINOR.PATCH (e.g. 1.2.0 or 1.2.0+5).")
        return cleaned

    @field_validator("apk_url")
    @classmethod
    def validate_apk_url(cls, value: str) -> str:
        cleaned = value.strip()
        if cleaned and not (
            cleaned.startswith("https://") or cleaned.startswith("http://")
        ):
            raise ValueError("apk_url must start with http:// or https://.")
        return cleaned

    @model_validator(mode="after")
    def check_version_order(self):
        if _parse_version_tuple(self.min_required_version) > _parse_version_tuple(
            self.latest_version
        ):
            raise ValueError(
                "min_required_version cannot be higher than latest_version."
            )
        self.release_notes = self.release_notes.strip()
        return self
