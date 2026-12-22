from datetime import datetime, timezone
from sqlalchemy import Boolean, Column, DateTime, Float, ForeignKey, Integer, String, Text, UniqueConstraint
from sqlalchemy.orm import relationship
from .database import Base


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


class User(Base):
    __tablename__ = "users"

    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(120), nullable=False)
    email = Column(String(255), unique=True, index=True, nullable=False)
    phone = Column(String(32), unique=True, index=True, nullable=False)
    password_hash = Column(String(255), nullable=False)
    role = Column(String(32), nullable=False, default="Customer")
    is_verified = Column(Boolean, nullable=False, default=False)
    preferred_verification_channel = Column(String(16), nullable=False, default="email")
    failed_login_attempts = Column(Integer, nullable=False, default=0)
    locked_until = Column(DateTime(timezone=True), nullable=True)
    last_login_ip = Column(String(64), nullable=True)
    last_login_ua = Column(String(255), nullable=True)
    created_at = Column(DateTime(timezone=True), nullable=False, default=utcnow)
    updated_at = Column(DateTime(timezone=True), nullable=False, default=utcnow, onupdate=utcnow)

    worker_profile = relationship("WorkerProfile", back_populates="user", uselist=False)
    otps = relationship("OTP", back_populates="user", cascade="all, delete-orphan")
    sessions = relationship("Session", back_populates="user", cascade="all, delete-orphan")
    customer_bookings = relationship("Booking", back_populates="customer", cascade="all, delete-orphan")


class OTP(Base):
    __tablename__ = "otps"

    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    otp_hash = Column(String(128), nullable=False)
    channel = Column(String(16), nullable=False, default="email")
    purpose = Column(String(16), nullable=False, index=True)
    expires_at = Column(DateTime(timezone=True), nullable=False)
    attempts = Column(Integer, nullable=False, default=0)
    used = Column(Boolean, nullable=False, default=False)
    created_at = Column(DateTime(timezone=True), nullable=False, default=utcnow)

    user = relationship("User", back_populates="otps")


class Session(Base):
    __tablename__ = "sessions"

    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    refresh_token_hash = Column(String(128), unique=True, index=True, nullable=False)
    expires_at = Column(DateTime(timezone=True), nullable=False)
    revoked = Column(Boolean, nullable=False, default=False)
    device_info = Column(String(255), nullable=True)
    ip_address = Column(String(64), nullable=True)
    created_at = Column(DateTime(timezone=True), nullable=False, default=utcnow)

    user = relationship("User", back_populates="sessions")


class WorkerProfile(Base):
    __tablename__ = "worker_profiles"

    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), unique=True, index=True, nullable=False)
    profession = Column(String(80), index=True, nullable=False, default="")
    bio = Column(Text, nullable=False, default="")
    skills = Column(String(500), nullable=False, default="")
    experience_years = Column(Integer, nullable=False, default=0)
    service_area = Column(String(255), nullable=False, default="")
    service_radius_km = Column(Integer, nullable=False, default=5)
    languages = Column(String(255), nullable=False, default="")
    rating = Column(Float, nullable=False, default=5.0)
    completed_jobs = Column(Integer, nullable=False, default=0)
    starting_price = Column(Float, nullable=False, default=0.0)
    is_available = Column(Boolean, nullable=False, default=True)
    phone_public = Column(String(32), nullable=True)
    location_lat = Column(Float, nullable=True)
    location_lng = Column(Float, nullable=True)
    razorpay_account_id = Column(String(64), nullable=True, index=True)
    razorpay_stakeholder_id = Column(String(64), nullable=True)
    razorpay_product_id = Column(String(64), nullable=True)
    kyc_status = Column(String(32), nullable=False, default="not_submitted")
    payout_method = Column(String(16), nullable=True)
    payout_account_last4 = Column(String(32), nullable=True)
    payout_ifsc = Column(String(20), nullable=True)
    payout_upi_id = Column(String(120), nullable=True)
    payout_business_type = Column(String(32), nullable=False, default="individual")
    payout_beneficiary_name = Column(String(120), nullable=True)
    payout_kyc_notes = Column(String(255), nullable=True)
    updated_at = Column(DateTime(timezone=True), nullable=False, default=utcnow, onupdate=utcnow)

    user = relationship("User", back_populates="worker_profile")
    bookings = relationship("Booking", back_populates="worker_profile", cascade="all, delete-orphan")
    payments = relationship("Payment", back_populates="worker_profile", cascade="all, delete-orphan")


class Booking(Base):
    __tablename__ = "bookings"

    id = Column(Integer, primary_key=True, index=True)
    customer_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    worker_profile_id = Column(Integer, ForeignKey("worker_profiles.id", ondelete="CASCADE"), nullable=False, index=True)
    service_type = Column(String(100), nullable=False)
    description = Column(Text, nullable=False)
    preferred_date = Column(String(64), nullable=False)
    preferred_time = Column(String(64), nullable=False)
    service_address = Column(String(255), nullable=True)
    work_lat = Column(Float, nullable=True)
    work_lng = Column(Float, nullable=True)
    work_address = Column(String(255), nullable=True)
    work_landmark = Column(String(255), nullable=True)
    work_locality = Column(String(120), nullable=True)
    work_location_updated_at = Column(DateTime(timezone=True), nullable=True)
    status = Column(String(32), nullable=False, default="Requested", index=True)
    customer_lat = Column(Float, nullable=True)
    customer_lng = Column(Float, nullable=True)
    worker_lat = Column(Float, nullable=True)
    worker_lng = Column(Float, nullable=True)
    worker_heading = Column(Float, nullable=True)
    worker_location_updated_at = Column(DateTime(timezone=True), nullable=True)
    agreed_price = Column(Float, nullable=True)
    customer_confirmed_at = Column(DateTime(timezone=True), nullable=True)
    completed_at = Column(DateTime(timezone=True), nullable=True)
    dispute_status = Column(String(32), nullable=True)
    dispute_reason = Column(String(255), nullable=True)
    created_at = Column(DateTime(timezone=True), nullable=False, default=utcnow)
    updated_at = Column(DateTime(timezone=True), nullable=False, default=utcnow, onupdate=utcnow)

    customer = relationship("User", back_populates="customer_bookings")
    worker_profile = relationship("WorkerProfile", back_populates="bookings")
    payments = relationship("Payment", back_populates="booking", cascade="all, delete-orphan")


class Conversation(Base):
    __tablename__ = "conversations"
    __table_args__ = (
        UniqueConstraint("customer_id", "worker_user_id", name="uq_conversation_customer_worker"),
    )

    id = Column(Integer, primary_key=True, index=True)
    customer_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    worker_user_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    booking_id = Column(Integer, ForeignKey("bookings.id", ondelete="SET NULL"), nullable=True, index=True)
    created_at = Column(DateTime(timezone=True), nullable=False, default=utcnow)
    last_message_at = Column(DateTime(timezone=True), nullable=False, default=utcnow, index=True)

    customer = relationship("User", foreign_keys=[customer_id])
    worker_user = relationship("User", foreign_keys=[worker_user_id])
    booking = relationship("Booking")
    messages = relationship("Message", back_populates="conversation", cascade="all, delete-orphan")


class Message(Base):
    __tablename__ = "messages"

    id = Column(Integer, primary_key=True, index=True)
    conversation_id = Column(Integer, ForeignKey("conversations.id", ondelete="CASCADE"), nullable=False, index=True)
    sender_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    type = Column(String(16), nullable=False, default="text")
    text = Column(Text, nullable=True)
    audio_path = Column(String(255), nullable=True)
    audio_duration_sec = Column(Integer, nullable=True)
    created_at = Column(DateTime(timezone=True), nullable=False, default=utcnow, index=True)
    read_at = Column(DateTime(timezone=True), nullable=True)

    conversation = relationship("Conversation", back_populates="messages")
    sender = relationship("User", foreign_keys=[sender_id])


class Requirement(Base):
    __tablename__ = "requirements"

    id = Column(Integer, primary_key=True, index=True)
    customer_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    service_category = Column(String, index=True)
    description = Column(String)
    date = Column(String)
    time = Column(String)
    budget = Column(Float)
    status = Column(String, default="Open")


class Payment(Base):
    __tablename__ = "payments"

    id = Column(Integer, primary_key=True, index=True)
    booking_id = Column(Integer, ForeignKey("bookings.id", ondelete="CASCADE"), nullable=False, index=True)
    customer_id = Column(Integer, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, index=True)
    worker_profile_id = Column(Integer, ForeignKey("worker_profiles.id", ondelete="CASCADE"), nullable=False, index=True)
    amount_paise = Column(Integer, nullable=False)
    commission_paise = Column(Integer, nullable=False)
    worker_amount_paise = Column(Integer, nullable=False)
    commission_percent = Column(Float, nullable=False)
    currency = Column(String(8), nullable=False, default="INR")
    razorpay_order_id = Column(String(64), unique=True, index=True, nullable=False)
    razorpay_payment_id = Column(String(64), unique=True, index=True, nullable=True)
    razorpay_transfer_id = Column(String(64), index=True, nullable=True)
    razorpay_refund_id = Column(String(64), nullable=True)
    status = Column(String(32), nullable=False, default="created", index=True)
    failure_reason = Column(String(255), nullable=True)
    created_at = Column(DateTime(timezone=True), nullable=False, default=utcnow)
    updated_at = Column(DateTime(timezone=True), nullable=False, default=utcnow, onupdate=utcnow)

    booking = relationship("Booking", back_populates="payments")
    customer = relationship("User")
    worker_profile = relationship("WorkerProfile", back_populates="payments")


class WebhookEvent(Base):
    __tablename__ = "webhook_events"

    id = Column(Integer, primary_key=True, index=True)
    event_id = Column(String(128), unique=True, index=True, nullable=False)
    event_type = Column(String(64), nullable=False)
    payload_hash = Column(String(64), nullable=False)
    processed_at = Column(DateTime(timezone=True), nullable=False, default=utcnow)


class AppVersionConfig(Base):
    __tablename__ = "app_version_config"

    id = Column(Integer, primary_key=True, index=True)
    latest_version = Column(String(32), nullable=False, default="1.0.0")
    min_required_version = Column(String(32), nullable=False, default="1.0.0")
    apk_url = Column(String(500), nullable=False, default="")
    release_notes = Column(Text, nullable=False, default="")
    updated_at = Column(DateTime(timezone=True), nullable=False, default=utcnow, onupdate=utcnow)
