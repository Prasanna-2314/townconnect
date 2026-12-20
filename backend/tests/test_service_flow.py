import sqlite3
from datetime import timedelta
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

from backend import auth_utils, models
from backend.database import Base, get_db, init_db
from backend.main import app


@pytest.fixture()
def client_and_db(tmp_path: Path):
    db_file = tmp_path / "test_service_flow.db"
    engine = create_engine(
        f"sqlite:///{db_file}",
        connect_args={"check_same_thread": False},
    )
    TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
    Base.metadata.create_all(bind=engine)

    def override_get_db():
        db = TestingSessionLocal()
        try:
            yield db
        finally:
            db.close()

    app.dependency_overrides[get_db] = override_get_db
    try:
        with TestClient(app) as client:
            yield client, TestingSessionLocal
    finally:
        app.dependency_overrides.clear()
        engine.dispose()


def _create_user_and_headers(session_factory, *, name: str, email: str, phone: str, role: str):
    db = session_factory()
    try:
        user = models.User(
            name=name,
            email=email,
            phone=phone,
            password_hash=auth_utils.get_password_hash("StrongPass@123"),
            role=role,
            is_verified=True,
            preferred_verification_channel="email",
        )
        db.add(user)
        db.flush()
        refresh_token = auth_utils.generate_refresh_token()
        sess = models.Session(
            user_id=user.id,
            refresh_token_hash=auth_utils.hash_token(refresh_token),
            expires_at=auth_utils.utcnow() + timedelta(days=7),
            revoked=False,
        )
        db.add(sess)
        db.commit()
        db.refresh(user)
        token = auth_utils.create_access_token(
            user_id=user.id,
            role=user.role,
            session_id=sess.id,
        )
        return user.id, {"Authorization": f"Bearer {token}"}
    finally:
        db.close()


def test_worker_profile_upsert_without_duplicates_and_get_me(client_and_db):
    client, session_factory = client_and_db
    worker_id, worker_headers = _create_user_and_headers(
        session_factory,
        name="Ramesh Plumber",
        email="ramesh.worker@example.com",
        phone="+919876543210",
        role="Worker",
    )

    missing_res = client.get("/workers/me", headers=worker_headers)
    assert missing_res.status_code == 404

    payload = {
        "profession": "Plumber",
        "starting_price": 299.0,
        "experience_years": 7,
        "bio": "Pipe fitting, tank cleaning, and emergency leak repair.",
        "skills": "Pipe fitting, Leak repair, Tap installation",
        "service_area": "Indiranagar, Bangalore",
        "service_radius_km": 12,
        "languages": "English, Kannada, Hindi",
        "is_available": True,
        "location_lat": 12.9784,
        "location_lng": 77.6408,
    }
    create_res = client.put("/workers/me", json=payload, headers=worker_headers)
    assert create_res.status_code == 200
    created = create_res.json()
    assert created["user_id"] == worker_id
    assert created["profession"] == "Plumber"
    assert created["starting_price"] == 299.0
    assert created["experience_years"] == 7
    assert created["service_radius_km"] == 12
    assert created["location_lat"] == pytest.approx(12.9784)

    # Second PUT updates the same row rather than creating a duplicate.
    updated_payload = {
        **payload,
        "profession": "Electrician",
        "starting_price": 350.0,
        "skills": "Wiring, MCB, Inverter",
    }
    update_res = client.put("/workers/me", json=updated_payload, headers=worker_headers)
    assert update_res.status_code == 200
    assert update_res.json()["id"] == created["id"]
    assert update_res.json()["profession"] == "Electrician"
    assert update_res.json()["starting_price"] == 350.0

    # Legacy POST /workers/profile also upserts without creating duplicates.
    legacy_res = client.post(
        "/workers/profile",
        json={"profession": "Plumber", "starting_price": 325.0},
        headers=worker_headers,
    )
    assert legacy_res.status_code == 200
    assert legacy_res.json()["id"] == created["id"]
    assert legacy_res.json()["profession"] == "Plumber"

    db = session_factory()
    try:
        count = db.query(models.WorkerProfile).filter(models.WorkerProfile.user_id == worker_id).count()
        assert count == 1
    finally:
        db.close()

    me_res = client.get("/workers/me", headers=worker_headers)
    assert me_res.status_code == 200
    assert me_res.json()["starting_price"] == 325.0


def test_role_checks_and_validation_errors(client_and_db):
    client, session_factory = client_and_db
    _, customer_headers = _create_user_and_headers(
        session_factory,
        name="Asha Customer",
        email="asha.cust@example.com",
        phone="+919876543211",
        role="Customer",
    )
    _, worker_headers = _create_user_and_headers(
        session_factory,
        name="Vikram Worker",
        email="vikram.work@example.com",
        phone="+919876543212",
        role="Worker",
    )

    # Customer cannot manage worker profiles
    assert client.get("/workers/me", headers=customer_headers).status_code == 403
    assert client.put(
        "/workers/me",
        json={"profession": "Plumber", "starting_price": 200},
        headers=customer_headers,
    ).status_code == 403
    assert client.patch(
        "/workers/me/availability",
        json={"is_available": True},
        headers=customer_headers,
    ).status_code == 403

    # Validation errors on worker profile upsert
    bad_price = client.put(
        "/workers/me",
        json={"profession": "Plumber", "starting_price": -10},
        headers=worker_headers,
    )
    assert bad_price.status_code == 422

    bad_exp = client.put(
        "/workers/me",
        json={"profession": "Plumber", "starting_price": 200, "experience_years": 61},
        headers=worker_headers,
    )
    assert bad_exp.status_code == 422

    bad_bio = client.put(
        "/workers/me",
        json={"profession": "Plumber", "starting_price": 200, "bio": "x" * 501},
        headers=worker_headers,
    )
    assert bad_bio.status_code == 422

    bad_lat = client.put(
        "/workers/me",
        json={"profession": "Plumber", "starting_price": 200, "location_lat": 95.0},
        headers=worker_headers,
    )
    assert bad_lat.status_code == 422

    bad_lng = client.put(
        "/workers/me",
        json={"profession": "Plumber", "starting_price": 200, "location_lng": 185.0},
        headers=worker_headers,
    )
    assert bad_lng.status_code == 422

    # Worker cannot create a customer booking
    assert client.post(
        "/bookings",
        json={
            "worker_profile_id": 1,
            "service_type": "Plumber",
            "description": "Sink leaking badly",
            "preferred_date": "Tomorrow",
            "preferred_time": "10:00 AM",
            "customer_lat": 12.9716,
            "customer_lng": 77.5946,
        },
        headers=worker_headers,
    ).status_code == 403


def test_workers_listing_filters_and_availability_toggle(client_and_db):
    client, session_factory = client_and_db
    _, w1_headers = _create_user_and_headers(
        session_factory,
        name="Suresh Plumber",
        email="suresh@example.com",
        phone="+919876543213",
        role="Worker",
    )
    w2_id, w2_headers = _create_user_and_headers(
        session_factory,
        name="Kiran Electrician",
        email="kiran@example.com",
        phone="+919876543214",
        role="Worker",
    )

    client.put(
        "/workers/me",
        json={
            "profession": "Plumber",
            "starting_price": 250,
            "skills": "Bathroom fittings, overhead tank",
            "service_area": "Whitefield",
            "is_available": True,
            "location_lat": 12.9698,
            "location_lng": 77.7500,
        },
        headers=w1_headers,
    )
    client.put(
        "/workers/me",
        json={
            "profession": "Electrician",
            "starting_price": 350,
            "skills": "Solar inverter, House wiring",
            "service_area": "Koramangala",
            "is_available": False,
        },
        headers=w2_headers,
    )

    # Insert an incomplete profile with empty profession directly; GET /workers/ must exclude it.
    cust_id, cust_headers = _create_user_and_headers(
        session_factory,
        name="Browse Customer",
        email="browse.cust@example.com",
        phone="+919876543299",
        role="Customer",
    )
    blank_worker_id, _ = _create_user_and_headers(
        session_factory,
        name="Incomplete Worker",
        email="incomplete.work@example.com",
        phone="+919876543298",
        role="Worker",
    )
    db = session_factory()
    try:
        db.add(models.WorkerProfile(user_id=blank_worker_id, profession="  ", starting_price=100))
        db.commit()
    finally:
        db.close()

    assert client.get("/workers/").status_code == 401
    all_res = client.get("/workers/", headers=cust_headers)
    assert all_res.status_code == 200
    assert len(all_res.json()) == 2

    plumbers = client.get("/workers/?category=Plumber", headers=cust_headers).json()
    assert len(plumbers) == 1
    assert plumbers[0]["worker_name"] == "Suresh Plumber"
    assert plumbers[0]["location_lat"] == pytest.approx(12.9698)

    search_res = client.get("/workers/?search=Koramangala", headers=cust_headers).json()
    assert len(search_res) == 1
    assert search_res[0]["worker_name"] == "Kiran Electrician"

    avail_only = client.get("/workers/?is_available=true", headers=cust_headers).json()
    assert len(avail_only) == 1
    assert avail_only[0]["worker_name"] == "Suresh Plumber"

    # Toggle availability on for Kiran with new coordinates
    patch_res = client.patch(
        "/workers/me/availability",
        json={"is_available": True, "location_lat": 12.9352, "location_lng": 77.6245},
        headers=w2_headers,
    )
    assert patch_res.status_code == 200
    assert patch_res.json()["is_available"] is True
    assert patch_res.json()["location_lat"] == pytest.approx(12.9352)

    avail_after = client.get("/workers/?is_available=true", headers=cust_headers).json()
    assert len(avail_after) == 2


def test_booking_lifecycle_ownership_and_tracking(client_and_db):
    client, session_factory = client_and_db
    _, customer_headers = _create_user_and_headers(
        session_factory,
        name="Meera Customer",
        email="meera@example.com",
        phone="+919876543215",
        role="Customer",
    )
    _, other_customer_headers = _create_user_and_headers(
        session_factory,
        name="Other Customer",
        email="other@example.com",
        phone="+919876543216",
        role="Customer",
    )
    _, worker_headers = _create_user_and_headers(
        session_factory,
        name="Arjun Plumber",
        email="arjun@example.com",
        phone="+919876543217",
        role="Worker",
    )
    _, other_worker_headers = _create_user_and_headers(
        session_factory,
        name="Other Worker",
        email="other.worker@example.com",
        phone="+919876543218",
        role="Worker",
    )

    wp_res = client.put(
        "/workers/me",
        json={
            "profession": "Plumber",
            "starting_price": 300,
            "is_available": True,
            "location_lat": 12.9800,
            "location_lng": 77.6000,
        },
        headers=worker_headers,
    )
    worker_profile_id = wp_res.json()["id"]
    db = session_factory()
    try:
        wp = db.query(models.WorkerProfile).filter(models.WorkerProfile.id == worker_profile_id).first()
        wp.kyc_status = "activated"
        db.commit()
    finally:
        db.close()

    # Customer creates booking
    booking_res = client.post(
        "/bookings",
        json={
            "worker_profile_id": worker_profile_id,
            "service_type": "Plumber",
            "description": "Kitchen sink pipe is leaking.",
            "preferred_date": "Today",
            "preferred_time": "11:30 AM",
            "service_address": "MG Road, Bangalore",
            "customer_lat": 12.9716,
            "customer_lng": 77.5946,
        },
        headers=customer_headers,
    )
    assert booking_res.status_code == 201
    booking = booking_res.json()
    booking_id = booking["id"]
    assert booking["status"] == "Requested"
    assert booking["worker_name"] == "Arjun Plumber"

    # Both customer and worker see it in /bookings/mine
    cust_mine = client.get("/bookings/mine", headers=customer_headers).json()
    work_mine = client.get("/bookings/mine", headers=worker_headers).json()
    assert [b["id"] for b in cust_mine] == [booking_id]
    assert [b["id"] for b in work_mine] == [booking_id]

    # Other users cannot update or track this booking
    assert client.patch(
        f"/bookings/{booking_id}/status",
        json={"status": "Accepted"},
        headers=other_worker_headers,
    ).status_code == 403
    assert client.get(f"/bookings/{booking_id}/tracking", headers=other_customer_headers).status_code == 403

    # Invalid transition before acceptance: OnTheWay from Requested -> 400
    assert client.patch(
        f"/bookings/{booking_id}/status",
        json={"status": "OnTheWay"},
        headers=worker_headers,
    ).status_code == 400

    # Customer cannot accept their own booking -> 403
    assert client.patch(
        f"/bookings/{booking_id}/status",
        json={"status": "Accepted"},
        headers=customer_headers,
    ).status_code == 403

    # Cannot push worker location while Requested -> 400
    assert client.patch(
        f"/bookings/{booking_id}/location",
        json={"worker_lat": 12.975, "worker_lng": 77.596},
        headers=worker_headers,
    ).status_code == 400

    # Valid transition sequence: Requested -> Accepted -> OnTheWay -> Arrived -> Completed
    assert client.patch(
        f"/bookings/{booking_id}/status",
        json={"status": "Accepted"},
        headers=worker_headers,
    ).json()["status"] == "Accepted"

    assert client.patch(
        f"/bookings/{booking_id}/status",
        json={"status": "OnTheWay"},
        headers=worker_headers,
    ).json()["status"] == "OnTheWay"

    # Worker updates live location
    loc_res = client.patch(
        f"/bookings/{booking_id}/location",
        json={"worker_lat": 12.9742, "worker_lng": 77.5959},
        headers=worker_headers,
    )
    assert loc_res.status_code == 200
    assert loc_res.json()["worker_lat"] == pytest.approx(12.9742)

    # Customer polls tracking
    track_res = client.get(f"/bookings/{booking_id}/tracking", headers=customer_headers)
    assert track_res.status_code == 200
    tracked = track_res.json()
    assert tracked["status"] == "OnTheWay"
    assert tracked["worker_name"] == "Arjun Plumber"
    assert tracked["worker_lat"] == pytest.approx(12.9742)
    assert tracked["customer_lat"] == pytest.approx(12.9716)

    # Arrived -> Completed
    assert client.patch(
        f"/bookings/{booking_id}/status",
        json={"status": "Arrived"},
        headers=worker_headers,
    ).json()["status"] == "Arrived"

    comp_res = client.patch(
        f"/bookings/{booking_id}/status",
        json={"status": "Completed"},
        headers=worker_headers,
    )
    assert comp_res.status_code == 200
    assert comp_res.json()["status"] == "Completed"

    # Customer cancel check on a fresh booking
    booking2_id = client.post(
        "/bookings",
        json={
            "worker_profile_id": worker_profile_id,
            "service_type": "Plumber",
            "description": "Tap replacement",
            "preferred_date": "Tomorrow",
            "preferred_time": "09:00 AM",
            "customer_lat": 12.9716,
            "customer_lng": 77.5946,
        },
        headers=customer_headers,
    ).json()["id"]
    cancel_res = client.patch(
        f"/bookings/{booking2_id}/status",
        json={"status": "Cancelled"},
        headers=customer_headers,
    )
    assert cancel_res.status_code == 200
    assert cancel_res.json()["status"] == "Cancelled"


def test_init_db_safe_sqlite_migration_preserves_existing_data(tmp_path: Path, monkeypatch):
    legacy_db = tmp_path / "legacy_villageconnect.db"
    conn = sqlite3.connect(legacy_db)
    conn.executescript(
        """
        CREATE TABLE users (
            id INTEGER PRIMARY KEY,
            name VARCHAR(255) NOT NULL,
            email VARCHAR(255),
            phone VARCHAR(32) NOT NULL,
            password_hash VARCHAR(255) NOT NULL,
            role VARCHAR(32) NOT NULL DEFAULT 'Customer'
        );
        INSERT INTO users (id, name, email, phone, password_hash, role)
        VALUES (1, 'Legacy Worker', 'legacy@example.com', '+919900112233', 'hash', 'Worker');

        CREATE TABLE worker_profiles (
            id INTEGER PRIMARY KEY,
            user_id INTEGER NOT NULL,
            profession VARCHAR(120) NOT NULL,
            rating FLOAT DEFAULT 5.0,
            completed_jobs INTEGER DEFAULT 0,
            starting_price FLOAT DEFAULT 0.0,
            is_available BOOLEAN DEFAULT 1,
            location_lat FLOAT,
            location_lng FLOAT
        );
        INSERT INTO worker_profiles (id, user_id, profession, starting_price)
        VALUES (10, 1, 'Carpenter', 450.0);
        """
    )
    conn.commit()
    conn.close()

    from backend import database as db_mod

    temp_engine = create_engine(
        f"sqlite:///{legacy_db}",
        connect_args={"check_same_thread": False},
    )
    monkeypatch.setattr(db_mod, "engine", temp_engine)
    try:
        init_db()
    finally:
        temp_engine.dispose()

    verify_conn = sqlite3.connect(legacy_db)
    try:
        wp_cols = {row[1] for row in verify_conn.execute("PRAGMA table_info(worker_profiles)").fetchall()}
        assert {"bio", "skills", "experience_years", "service_area", "service_radius_km", "languages"}.issubset(
            wp_cols
        )
        tables = {row[0] for row in verify_conn.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
        assert "bookings" in tables
        row = verify_conn.execute("SELECT profession, starting_price FROM worker_profiles WHERE id = 10").fetchone()
        assert row == ("Carpenter", 450.0)
    finally:
        verify_conn.close()
