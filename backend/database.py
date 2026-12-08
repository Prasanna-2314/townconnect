from sqlalchemy import create_engine, inspect, text
from sqlalchemy.orm import declarative_base, sessionmaker
from .config import settings

connect_args = {"check_same_thread": False} if settings.database_url.startswith("sqlite") else {}

engine = create_engine(settings.database_url, connect_args=connect_args)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)

Base = declarative_base()


def init_db() -> None:
    """Create missing tables and safely upgrade legacy SQLite tables if needed."""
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

    Base.metadata.create_all(bind=engine)


def get_db():
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
