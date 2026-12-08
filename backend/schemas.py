from datetime import datetime
from typing import Literal, Optional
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


class WorkerProfileBase(BaseModel):
    profession: str
    starting_price: float


class WorkerProfileCreate(WorkerProfileBase):
    pass


class WorkerProfileResponse(WorkerProfileBase):
    id: int
    user_id: int
    rating: float
    completed_jobs: int
    is_available: bool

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
