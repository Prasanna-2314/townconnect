from datetime import timedelta
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

from backend import auth_utils, models
from backend.database import Base, get_db
from backend.main import app
from backend.routers import chat as chat_router
from backend.services.rate_limiter import rate_limiter


@pytest.fixture()
def client_db_and_uploads(tmp_path: Path, monkeypatch):
    db_file = tmp_path / "test_chat_privacy.db"
    upload_dir = tmp_path / "voice_uploads"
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

    monkeypatch.setattr(chat_router, "VOICE_UPLOAD_DIR", upload_dir)
    rate_limiter.reset()
    app.dependency_overrides[get_db] = override_get_db
    try:
        with TestClient(app) as client:
            yield client, TestingSessionLocal, upload_dir
    finally:
        app.dependency_overrides.clear()
        rate_limiter.reset()
        engine.dispose()


def _create_user(session_factory, *, name: str, email: str, phone: str, role: str):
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
        sess = models.Session(
            user_id=user.id,
            refresh_token_hash=auth_utils.hash_token(auth_utils.generate_refresh_token()),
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


def test_chat_access_control_stranger_block_text_voice_and_unread(client_db_and_uploads):
    client, session_factory, upload_dir = client_db_and_uploads

    cust_id, cust_headers = _create_user(
        session_factory,
        name="Asha Customer",
        email="asha.chat@example.com",
        phone="+919800000001",
        role="Customer",
    )
    worker_id, worker_headers = _create_user(
        session_factory,
        name="Ramesh Worker",
        email="ramesh.chat@example.com",
        phone="+919800000002",
        role="Worker",
    )
    stranger_id, stranger_headers = _create_user(
        session_factory,
        name="Stranger User",
        email="stranger.chat@example.com",
        phone="+919800000003",
        role="Customer",
    )

    # Worker cannot start a conversation with a customer who never booked/contacted them
    stranger_try = client.post(
        "/chat/conversations",
        json={"other_user_id": cust_id},
        headers=worker_headers,
    )
    assert stranger_try.status_code == 403

    # Customer can start a conversation with any worker
    conv_res = client.post(
        "/chat/conversations",
        json={"other_user_id": worker_id},
        headers=cust_headers,
    )
    assert conv_res.status_code == 200
    conv_id = conv_res.json()["id"]

    # Calling again returns the same conversation (no duplicate)
    conv_res2 = client.post(
        "/chat/conversations",
        json={"other_user_id": worker_id},
        headers=cust_headers,
    )
    assert conv_res2.json()["id"] == conv_id

    # Worker can now open/get the conversation started by the customer
    w_conv_res = client.post(
        "/chat/conversations",
        json={"other_user_id": cust_id},
        headers=worker_headers,
    )
    assert w_conv_res.status_code == 200
    assert w_conv_res.json()["id"] == conv_id

    # Outsider gets 403 on every chat endpoint
    assert client.get(f"/chat/conversations/{conv_id}/messages", headers=stranger_headers).status_code == 403
    assert (
        client.post(
            f"/chat/conversations/{conv_id}/messages",
            json={"text": "Intruder"},
            headers=stranger_headers,
        ).status_code
        == 403
    )
    assert client.post(f"/chat/conversations/{conv_id}/read", headers=stranger_headers).status_code == 403

    # Text message validation (empty / >1000 chars rejected)
    assert (
        client.post(
            f"/chat/conversations/{conv_id}/messages",
            json={"text": "   "},
            headers=cust_headers,
        ).status_code
        == 422
    )
    assert (
        client.post(
            f"/chat/conversations/{conv_id}/messages",
            json={"text": "x" * 1001},
            headers=cust_headers,
        ).status_code
        == 422
    )

    # Customer sends text
    t_res = client.post(
        f"/chat/conversations/{conv_id}/messages",
        json={"text": "  Hello Ramesh, available today?  "},
        headers=cust_headers,
    )
    assert t_res.status_code == 201
    t_msg = t_res.json()
    assert t_msg["type"] == "text"
    assert t_msg["text"] == "Hello Ramesh, available today?"

    # Voice validation: bad MIME rejected, >5MB rejected, >120s rejected
    bad_mime = client.post(
        f"/chat/conversations/{conv_id}/voice",
        data={"duration_sec": "5"},
        files={"file": ("evil.txt", b"not audio", "text/plain")},
        headers=cust_headers,
    )
    assert bad_mime.status_code == 400

    too_long = client.post(
        f"/chat/conversations/{conv_id}/voice",
        data={"duration_sec": "121"},
        files={"file": ("clip.webm", b"RIFFDATA", "audio/webm")},
        headers=cust_headers,
    )
    assert too_long.status_code == 400

    oversized = client.post(
        f"/chat/conversations/{conv_id}/voice",
        data={"duration_sec": "10"},
        files={"file": ("huge.webm", b"a" * (5 * 1024 * 1024 + 10), "audio/webm")},
        headers=cust_headers,
    )
    assert oversized.status_code == 413

    # Valid voice upload with adversarial client filename (saved cleanly with UUID under upload_dir)
    audio_bytes = b"OggS-fake-voice-payload-12345"
    v_res = client.post(
        f"/chat/conversations/{conv_id}/voice",
        data={"duration_sec": "14"},
        files={"file": ("../../evil.exe", audio_bytes, "audio/webm;codecs=opus")},
        headers=cust_headers,
    )
    assert v_res.status_code == 201
    v_msg = v_res.json()
    assert v_msg["type"] == "voice"
    assert v_msg["audio_duration_sec"] == 14
    assert v_msg["audio_url"] == f"/chat/voice/{v_msg['id']}"
    saved_files = list(upload_dir.glob("*.webm"))
    assert len(saved_files) == 1 and "evil" not in saved_files[0].name

    # Worker sees unread_count == 2 and can fetch messages + stream voice; outsider gets 403
    w_convs = client.get("/chat/conversations", headers=worker_headers).json()
    assert len(w_convs) == 1
    assert w_convs[0]["unread_count"] == 2
    assert w_convs[0]["other_user_name"] == "Asha Customer"
    assert w_convs[0]["last_message_preview"] == "Voice message (0:14)"

    assert client.get(f"/chat/voice/{v_msg['id']}", headers=stranger_headers).status_code == 403
    voice_dl = client.get(f"/chat/voice/{v_msg['id']}", headers=worker_headers)
    assert voice_dl.status_code == 200
    assert voice_dl.content == audio_bytes

    # Incremental polling ?after_id=
    after_first = client.get(
        f"/chat/conversations/{conv_id}/messages?after_id={t_msg['id']}",
        headers=worker_headers,
    ).json()
    assert [m["id"] for m in after_first] == [v_msg["id"]]

    # Worker marks read -> unread_count becomes 0 & read_at populated
    read_res = client.post(f"/chat/conversations/{conv_id}/read", headers=worker_headers)
    assert read_res.status_code == 200
    assert read_res.json()["marked_read"] == 2
    w_convs_after = client.get("/chat/conversations", headers=worker_headers).json()
    assert w_convs_after[0]["unread_count"] == 0

    msgs_for_cust = client.get(
        f"/chat/conversations/{conv_id}/messages", headers=cust_headers
    ).json()
    assert all(m["read_at"] is not None for m in msgs_for_cust)


def test_phone_visibility_and_tracking_privacy_rules(client_db_and_uploads):
    client, session_factory, _ = client_db_and_uploads

    cust_id, cust_headers = _create_user(
        session_factory,
        name="Priya Customer",
        email="priya.priv@example.com",
        phone="+919811111111",
        role="Customer",
    )
    _, worker_headers = _create_user(
        session_factory,
        name="Suresh Electrician",
        email="suresh.priv@example.com",
        phone="+919822222222",
        role="Worker",
    )
    _, other_worker_headers = _create_user(
        session_factory,
        name="Other Worker",
        email="other.priv@example.com",
        phone="+919833333333",
        role="Worker",
    )

    wp_res = client.put(
        "/workers/me",
        json={
            "profession": "Electrician",
            "starting_price": 300,
            "is_available": True,
            "location_lat": 12.9800,
            "location_lng": 77.6100,
        },
        headers=worker_headers,
    )
    assert wp_res.status_code == 200
    wp_id = wp_res.json()["id"]
    db = session_factory()
    try:
        wp = db.query(models.WorkerProfile).filter(models.WorkerProfile.id == wp_id).first()
        wp.kyc_status = "activated"
        db.commit()
    finally:
        db.close()

    # Worker list exposes worker phone to customers, NEVER any customer phone
    workers_list = client.get("/workers/", headers=cust_headers).json()
    assert len(workers_list) == 1
    assert workers_list[0]["worker_phone"] == "+919822222222"
    assert "customer_phone" not in workers_list[0]

    # Booking requires customer_lat/lng and consent_shared=True
    missing_coords = client.post(
        "/bookings",
        json={
            "worker_profile_id": wp_id,
            "service_type": "Electrician",
            "description": "Fan regulator faulty",
            "preferred_date": "Today",
            "preferred_time": "10:00 AM",
        },
        headers=cust_headers,
    )
    assert missing_coords.status_code == 422

    # Reject (0.0, 0.0) work location
    assert (
        client.post(
            "/bookings",
            json={
                "worker_profile_id": wp_id,
                "service_type": "Electrician",
                "description": "Fan regulator",
                "preferred_date": "Today",
                "preferred_time": "10:00 AM",
                "work_address": "Bad Coords",
                "work_lat": 0.0,
                "work_lng": 0.0,
                "consent_shared": True,
            },
            headers=cust_headers,
        ).status_code
        == 422
    )

    booking = client.post(
        "/bookings",
        json={
            "worker_profile_id": wp_id,
            "service_type": "Electrician",
            "description": "Fan regulator faulty",
            "preferred_date": "Today",
            "preferred_time": "10:00 AM",
            "work_address": "12 MG Road, Indiranagar, Bangalore",
            "work_landmark": "Near Blue Gate",
            "work_lat": 12.9716,
            "work_lng": 77.5946,
            "consent_shared": True,
        },
        headers=cust_headers,
    ).json()
    b_id = booking["id"]

    # Customer sees worker_phone & exact work location, NEVER customer_phone field
    assert booking["worker_phone"] == "+919822222222"
    assert booking["work_lat"] == pytest.approx(12.9716)
    assert booking["work_lng"] == pytest.approx(77.5946)
    assert booking["work_address"] == "12 MG Road, Indiranagar, Bangalore"
    assert booking["work_landmark"] == "Near Blue Gate"
    assert "customer_phone" not in booking

    # While Requested: tracking returns NO live worker_lat/lng (None), only worker base coords
    req_track = client.get(f"/bookings/{b_id}/tracking", headers=cust_headers).json()
    assert req_track["status"] == "Requested"
    assert req_track["worker_lat"] is None
    assert req_track["worker_lng"] is None
    assert req_track["worker_base_lat"] == pytest.approx(12.9800)

    # While Requested: worker sees ONLY approx area + locality + distance, NOT exact pin/address/phone
    w_mine_req = client.get("/bookings/mine", headers=worker_headers).json()
    assert w_mine_req[0]["customer_phone"] is None
    assert w_mine_req[0]["work_lat"] is None
    assert w_mine_req[0]["work_lng"] is None
    assert w_mine_req[0]["customer_lat"] is None
    assert w_mine_req[0]["customer_lng"] is None
    assert w_mine_req[0]["work_address"] is None
    assert w_mine_req[0]["service_address"] is None
    assert w_mine_req[0]["work_landmark"] is None
    assert w_mine_req[0]["approx_lat"] is not None
    assert w_mine_req[0]["approx_lng"] is not None
    assert w_mine_req[0]["approx_lat"] != pytest.approx(12.9716, abs=1e-4)
    assert w_mine_req[0]["work_locality"] == "Indiranagar, Bangalore"
    assert w_mine_req[0]["distance_km"] is not None

    # Worker tracking endpoint while Requested also withholds exact coords
    w_track_req = client.get(f"/bookings/{b_id}/tracking", headers=worker_headers).json()
    assert w_track_req["work_lat"] is None
    assert w_track_req["work_address"] is None
    assert w_track_req["approx_lat"] is not None

    # Other worker cannot post location -> 403
    assert (
        client.patch(
            f"/bookings/{b_id}/location",
            json={"worker_lat": 12.975, "worker_lng": 77.600},
            headers=other_worker_headers,
        ).status_code
        == 403
    )

    # Assigned worker cannot post location while Requested -> 400
    assert (
        client.patch(
            f"/bookings/{b_id}/location",
            json={"worker_lat": 12.975, "worker_lng": 77.600},
            headers=worker_headers,
        ).status_code
        == 400
    )

    # Accept -> customer_phone & exact work_lat/lng/address/landmark visible & live tracking enabled
    assert (
        client.patch(
            f"/bookings/{b_id}/status",
            json={"status": "Accepted"},
            headers=worker_headers,
        ).status_code
        == 200
    )
    w_mine_acc = client.get("/bookings/mine", headers=worker_headers).json()
    assert w_mine_acc[0]["customer_phone"] == "+919811111111"
    assert w_mine_acc[0]["work_lat"] == pytest.approx(12.9716)
    assert w_mine_acc[0]["work_lng"] == pytest.approx(77.5946)
    assert w_mine_acc[0]["work_address"] == "12 MG Road, Indiranagar, Bangalore"
    assert w_mine_acc[0]["work_landmark"] == "Near Blue Gate"
    assert w_mine_acc[0]["work_location_updated_at"] is None

    # Customer edits work location after Accepted -> worker gets updated pin & work_location_updated_at
    # Other customer or worker cannot edit -> 403
    assert (
        client.patch(
            f"/bookings/{b_id}/work-location",
            json={
                "work_lat": 12.9650,
                "work_lng": 77.6100,
                "work_address": "88 Church St, Ashoka Nagar, Bangalore",
                "work_landmark": "Opposite Coffee House",
            },
            headers=worker_headers,
        ).status_code
        == 403
    )
    edit_res = client.patch(
        f"/bookings/{b_id}/work-location",
        json={
            "work_lat": 12.9650,
            "work_lng": 77.6100,
            "work_address": "88 Church St, Ashoka Nagar, Bangalore",
            "work_landmark": "Opposite Coffee House",
        },
        headers=cust_headers,
    )
    assert edit_res.status_code == 200
    w_mine_edited = client.get("/bookings/mine", headers=worker_headers).json()
    assert w_mine_edited[0]["work_lat"] == pytest.approx(12.9650)
    assert w_mine_edited[0]["work_lng"] == pytest.approx(77.6100)
    assert w_mine_edited[0]["work_address"] == "88 Church St, Ashoka Nagar, Bangalore"
    assert w_mine_edited[0]["work_landmark"] == "Opposite Coffee House"
    assert w_mine_edited[0]["work_location_updated_at"] is not None

    assert (
        client.patch(
            f"/bookings/{b_id}/location",
            json={"worker_lat": 12.977, "worker_lng": 77.605, "worker_heading": 135.5},
            headers=worker_headers,
        ).status_code
        == 200
    )
    acc_track = client.get(f"/bookings/{b_id}/tracking", headers=cust_headers).json()
    assert acc_track["worker_lat"] == pytest.approx(12.977)
    assert acc_track["worker_lng"] == pytest.approx(77.605)
    assert acc_track["worker_heading"] == pytest.approx(135.5)
    assert acc_track["worker_location_updated_at"] is not None
    assert acc_track["worker_location"]["lat"] == pytest.approx(12.977)
    assert acc_track["worker_location"]["lng"] == pytest.approx(77.605)
    assert acc_track["worker_location"]["heading"] == pytest.approx(135.5)
    assert acc_track["work_lat"] == pytest.approx(12.9650)

    # OnTheWay & Arrived keep customer_phone and exact work location visible
    assert (
        client.patch(
            f"/bookings/{b_id}/status",
            json={"status": "OnTheWay"},
            headers=worker_headers,
        ).status_code
        == 200
    )
    w_mine_otw = client.get("/bookings/mine", headers=worker_headers).json()
    assert w_mine_otw[0]["customer_phone"] == "+919811111111"
    assert w_mine_otw[0]["work_lat"] == pytest.approx(12.9650)
    assert (
        client.patch(
            f"/bookings/{b_id}/status",
            json={"status": "Arrived"},
            headers=worker_headers,
        ).status_code
        == 200
    )
    w_mine_arr = client.get("/bookings/mine", headers=worker_headers).json()
    assert w_mine_arr[0]["customer_phone"] == "+919811111111"
    assert w_mine_arr[0]["work_address"] == "88 Church St, Ashoka Nagar, Bangalore"

    # Complete -> customer_phone, exact & approx work location hidden from worker, live location cleared
    assert (
        client.patch(
            f"/bookings/{b_id}/status",
            json={"status": "Completed"},
            headers=worker_headers,
        ).status_code
        == 200
    )
    w_mine_done = client.get("/bookings/mine", headers=worker_headers).json()
    assert w_mine_done[0]["customer_phone"] is None
    assert w_mine_done[0]["customer_lat"] is None
    assert w_mine_done[0]["customer_lng"] is None
    assert w_mine_done[0]["work_lat"] is None
    assert w_mine_done[0]["work_lng"] is None
    assert w_mine_done[0]["approx_lat"] is None
    assert w_mine_done[0]["work_address"] is None
    assert w_mine_done[0]["work_landmark"] is None
    assert w_mine_done[0]["service_address"] is None

    done_track = client.get(f"/bookings/{b_id}/tracking", headers=cust_headers).json()
    assert done_track["worker_lat"] is None
    assert done_track["worker_lng"] is None
    assert done_track["worker_heading"] is None
    assert done_track["worker_location_updated_at"] is None
    assert done_track["worker_location"] is None

    # Rejected booking also hides customer phone & location from worker
    b2 = client.post(
        "/bookings",
        json={
            "worker_profile_id": wp_id,
            "service_type": "Electrician",
            "description": "Switch board",
            "preferred_date": "Tomorrow",
            "preferred_time": "11:00 AM",
            "service_address": "Secret Home",
            "customer_lat": 12.9720,
            "customer_lng": 77.5950,
        },
        headers=cust_headers,
    ).json()
    assert (
        client.patch(
            f"/bookings/{b2['id']}/status",
            json={"status": "Rejected"},
            headers=worker_headers,
        ).status_code
        == 200
    )
    w_mine_after_reject = client.get("/bookings/mine", headers=worker_headers).json()
    rejected_item = next(x for x in w_mine_after_reject if x["id"] == b2["id"])
    assert rejected_item["customer_phone"] is None
    assert rejected_item["customer_lat"] is None
    assert rejected_item["service_address"] is None

    # Cancelled booking also hides customer phone & location from worker
    b3 = client.post(
        "/bookings",
        json={
            "worker_profile_id": wp_id,
            "service_type": "Electrician",
            "description": "Doorbell",
            "preferred_date": "Tomorrow",
            "preferred_time": "02:00 PM",
            "service_address": "Secret Flat",
            "customer_lat": 12.9730,
            "customer_lng": 77.5960,
        },
        headers=cust_headers,
    ).json()
    assert (
        client.patch(
            f"/bookings/{b3['id']}/status",
            json={"status": "Cancelled"},
            headers=cust_headers,
        ).status_code
        == 200
    )
    w_mine_after_cancel = client.get("/bookings/mine", headers=worker_headers).json()
    cancelled_item = next(x for x in w_mine_after_cancel if x["id"] == b3["id"])
    assert cancelled_item["customer_phone"] is None
    assert cancelled_item["customer_lat"] is None
    assert cancelled_item["service_address"] is None
