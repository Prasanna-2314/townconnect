from sqlalchemy import create_engine, inspect, text
from sqlalchemy.orm import declarative_base, sessionmaker
from .config import settings

connect_args = {"check_same_thread": False} if settings.database_url.startswith("sqlite") else {}

engine = create_engine(settings.database_url, connect_args=connect_args)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

Base = declarative_base()


def init_db() -> None:
    """Create missing tables and safely add any missing columns without deleting data."""
    from . import models  # noqa: F401

    inspector = inspect(engine)
    if engine.dialect.name == "sqlite":
        table_names = set(inspector.get_table_names())
        if "users" in table_names:
            existing_cols = {col["name"] for col in inspector.get_columns("users")}
            if "password_hash" not in existing_cols and "hashed_password" in existing_cols:
                with engine.begin() as conn:
                    conn.execute(text("ALTER TABLE users RENAME COLUMN hashed_password TO password_hash"))
                    existing_cols.add("password_hash")
            alter_user_cols = {
                "email": "VARCHAR(255)",
                "is_verified": "BOOLEAN NOT NULL DEFAULT 0",
                "preferred_verification_channel": "VARCHAR(16) NOT NULL DEFAULT 'email'",
                "failed_login_attempts": "INTEGER NOT NULL DEFAULT 0",
                "locked_until": "TIMESTAMP",
                "last_login_ip": "VARCHAR(64)",
                "last_login_ua": "VARCHAR(255)",
                "created_at": "TIMESTAMP",
                "updated_at": "TIMESTAMP",
            }
            with engine.begin() as conn:
                for col_name, col_type in alter_user_cols.items():
                    if col_name not in existing_cols:
                        conn.execute(text(f"ALTER TABLE users ADD COLUMN {col_name} {col_type}"))

        if "otps" in table_names:
            otp_cols = {col["name"] for col in inspector.get_columns("otps")}
            if "channel" not in otp_cols:
                with engine.begin() as conn:
                    conn.execute(text("ALTER TABLE otps ADD COLUMN channel VARCHAR(16) NOT NULL DEFAULT 'email'"))

        if "sessions" in table_names:
            sess_cols = {col["name"] for col in inspector.get_columns("sessions")}
            if "refresh_token_hash" not in sess_cols and "token_hash" in sess_cols:
                with engine.begin() as conn:
                    conn.execute(text("ALTER TABLE sessions RENAME COLUMN token_hash TO refresh_token_hash"))

        if "worker_profiles" in table_names:
            wp_cols = {col["name"] for col in inspector.get_columns("worker_profiles")}
            alter_wp_cols = {
                "bio": "TEXT NOT NULL DEFAULT ''",
                "skills": "VARCHAR(500) NOT NULL DEFAULT ''",
                "experience_years": "INTEGER NOT NULL DEFAULT 0",
                "service_area": "VARCHAR(255) NOT NULL DEFAULT ''",
                "service_radius_km": "INTEGER NOT NULL DEFAULT 5",
                "languages": "VARCHAR(255) NOT NULL DEFAULT ''",
                "phone_public": "VARCHAR(32)",
                "razorpay_account_id": "VARCHAR(64)",
                "razorpay_stakeholder_id": "VARCHAR(64)",
                "razorpay_product_id": "VARCHAR(64)",
                "kyc_status": "VARCHAR(32) NOT NULL DEFAULT 'not_submitted'",
                "payout_method": "VARCHAR(16)",
                "payout_account_last4": "VARCHAR(32)",
                "payout_ifsc": "VARCHAR(20)",
                "payout_upi_id": "VARCHAR(120)",
                "payout_business_type": "VARCHAR(32) NOT NULL DEFAULT 'individual'",
                "payout_beneficiary_name": "VARCHAR(120)",
                "payout_kyc_notes": "VARCHAR(255)",
                "updated_at": "TIMESTAMP",
            }
            with engine.begin() as conn:
                for col_name, col_type in alter_wp_cols.items():
                    if col_name not in wp_cols:
                        conn.execute(text(f"ALTER TABLE worker_profiles ADD COLUMN {col_name} {col_type}"))
                dup_check = conn.execute(
                    text("SELECT user_id FROM worker_profiles GROUP BY user_id HAVING COUNT(*) > 1")
                ).fetchone()
                if dup_check is None:
                    conn.execute(
                        text(
                            "CREATE UNIQUE INDEX IF NOT EXISTS ix_worker_profiles_user_id_unique "
                            "ON worker_profiles (user_id)"
                        )
                    )

        if "bookings" in table_names:
            booking_cols = {col["name"] for col in inspector.get_columns("bookings")}
            alter_booking_cols = {
                "service_address": "VARCHAR(255)",
                "customer_lat": "FLOAT",
                "customer_lng": "FLOAT",
                "work_lat": "FLOAT",
                "work_lng": "FLOAT",
                "work_address": "VARCHAR(255)",
                "work_landmark": "VARCHAR(255)",
                "work_locality": "VARCHAR(120)",
                "work_location_updated_at": "TIMESTAMP",
                "worker_lat": "FLOAT",
                "worker_lng": "FLOAT",
                "worker_heading": "FLOAT",
                "worker_location_updated_at": "TIMESTAMP",
                "agreed_price": "FLOAT",
                "customer_confirmed_at": "TIMESTAMP",
                "completed_at": "TIMESTAMP",
                "dispute_status": "VARCHAR(32)",
                "dispute_reason": "VARCHAR(255)",
                "created_at": "TIMESTAMP",
                "updated_at": "TIMESTAMP",
            }
            with engine.begin() as conn:
                for col_name, col_type in alter_booking_cols.items():
                    if col_name not in booking_cols:
                        conn.execute(text(f"ALTER TABLE bookings ADD COLUMN {col_name} {col_type}"))
                conn.execute(
                    text(
                        "UPDATE bookings SET "
                        "work_lat = COALESCE(work_lat, customer_lat), "
                        "work_lng = COALESCE(work_lng, customer_lng), "
                        "work_address = COALESCE(work_address, service_address) "
                        "WHERE work_lat IS NULL OR work_lng IS NULL OR work_address IS NULL"
                    )
                )

    Base.metadata.create_all(bind=engine)
    with SessionLocal() as db:
        if db.query(models.AppVersionConfig).filter(models.AppVersionConfig.id == 1).first() is None:
            db.add(
                models.AppVersionConfig(
                    id=1,
                    latest_version="1.0.0",
                    min_required_version="1.0.0",
                    apk_url="",
                    release_notes="",
                )
            )
            db.commit()


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
