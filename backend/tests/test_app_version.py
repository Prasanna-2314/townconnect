from datetime import timedelta

from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

from backend import auth_utils, models
from backend.database import Base, get_db
from backend.main import app


def _setup_test_client(tmp_path):
    db_file = tmp_path / "app_version_test.db"
    engine = create_engine(
        f"sqlite:///{db_file}",
        connect_args={"check_same_thread": False},
    )
    testing_session = sessionmaker(autocommit=False, autoflush=False, bind=engine)
    Base.metadata.create_all(bind=engine)

    def override_get_db():
        db = testing_session()
        try:
            yield db
        finally:
            db.close()

    app.dependency_overrides[get_db] = override_get_db
    return TestClient(app), testing_session


def _create_user_and_token(db, *, name: str, email: str, phone: str, role: str) -> str:
    user = models.User(
        name=name,
        email=email,
        phone=phone,
        password_hash=auth_utils.get_password_hash("StrongPass@1"),
        role=role,
        is_verified=True,
        created_at=auth_utils.utcnow(),
        updated_at=auth_utils.utcnow(),
    )
    db.add(user)
    db.commit()
    db.refresh(user)
    session = models.Session(
        user_id=user.id,
        refresh_token_hash=auth_utils.hash_token(f"ref-{user.id}"),
        expires_at=auth_utils.utcnow() + timedelta(days=7),
        created_at=auth_utils.utcnow(),
    )
    db.add(session)
    db.commit()
    db.refresh(session)
    return auth_utils.create_access_token(user.id, user.role, session.id)


def test_app_version_public_get_and_admin_update_controls(tmp_path):
    client, testing_session = _setup_test_client(tmp_path)
    try:
        resp = client.get("/api/app-version")
        assert resp.status_code == 200
        body = resp.json()
        assert body["latest_version"] == "1.0.0"
        assert body["min_required_version"] == "1.0.0"
        assert body["apk_url"] == ""
        assert body["release_notes"] == ""

        with testing_session() as db:
            customer_token = _create_user_and_token(
                db,
                name="Cust",
                email="cust_ver@example.com",
                phone="+919800000101",
                role="Customer",
            )
            admin_token = _create_user_and_token(
                db,
                name="Admin",
                email="admin_ver@example.com",
                phone="+919800000102",
                role="Admin",
            )

        # Unauthenticated update blocked
        unauth = client.put(
            "/api/app-version",
            json={
                "latest_version": "1.1.0",
                "min_required_version": "1.0.0",
                "apk_url": "https://example.com/app.apk",
                "release_notes": "Notes",
            },
        )
        assert unauth.status_code == 401

        # Customer update forbidden
        forbidden = client.put(
            "/api/app-version",
            headers={"Authorization": f"Bearer {customer_token}"},
            json={
                "latest_version": "1.1.0",
                "min_required_version": "1.0.0",
                "apk_url": "https://example.com/app.apk",
                "release_notes": "Notes",
            },
        )
        assert forbidden.status_code == 403

        # Validation rejects min_required_version > latest_version
        invalid_order = client.put(
            "/api/app-version",
            headers={"Authorization": f"Bearer {admin_token}"},
            json={
                "latest_version": "1.1.0",
                "min_required_version": "1.2.0",
                "apk_url": "https://example.com/app.apk",
                "release_notes": "Bad order",
            },
        )
        assert invalid_order.status_code == 422

        # Validation rejects non-http URL
        invalid_url = client.put(
            "/api/app-version",
            headers={"Authorization": f"Bearer {admin_token}"},
            json={
                "latest_version": "1.1.0",
                "min_required_version": "1.0.0",
                "apk_url": "ftp://example.com/app.apk",
                "release_notes": "Bad URL",
            },
        )
        assert invalid_url.status_code == 422

        # Admin update succeeds
        ok = client.put(
            "/api/app-version",
            headers={"Authorization": f"Bearer {admin_token}"},
            json={
                "latest_version": "1.2.0",
                "min_required_version": "1.1.0",
                "apk_url": "https://downloads.townconnect.app/v1.2.0.apk",
                "release_notes": "- Live map fixes\n- In-app updater",
            },
        )
        assert ok.status_code == 200
        updated = ok.json()
        assert updated["latest_version"] == "1.2.0"
        assert updated["min_required_version"] == "1.1.0"
        assert updated["apk_url"] == "https://downloads.townconnect.app/v1.2.0.apk"
        assert "In-app updater" in updated["release_notes"]

        fetched = client.get("/api/app-version")
        assert fetched.status_code == 200
        assert fetched.json()["latest_version"] == "1.2.0"
        assert fetched.json()["min_required_version"] == "1.1.0"
    finally:
        app.dependency_overrides.clear()
