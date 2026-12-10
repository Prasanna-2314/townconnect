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
    service_address: Optional[str] = Field(default=None, max_length=255)
    customer_lat: float = Field(..., ge=-90.0, le=90.0)
    customer_lng: float = Field(..., ge=-180.0, le=180.0)
    consent_shared: bool = Field(default=True)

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
    status: str
    customer_lat: Optional[float] = None
    customer_lng: Optional[float] = None
    worker_lat: Optional[float] = None
    worker_lng: Optional[float] = None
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
    status: str
    customer_lat: Optional[float] = None
    customer_lng: Optional[float] = None
    worker_lat: Optional[float] = None
    worker_lng: Optional[float] = None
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
    worker_base_lat: Optional[float] = None
    worker_base_lng: Optional[float] = None
    customer_lat: Optional[float] = None
    customer_lng: Optional[float] = None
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
