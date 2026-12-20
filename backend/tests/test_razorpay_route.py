import hashlib
import hmac
import json
from datetime import timedelta
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker

from backend import auth_utils, config, models
from backend.database import Base, get_db
from backend.main import app
from backend.razorpay_client import RazorpayRouteClient, get_razorpay_client


class _FakeRazorpayClient(RazorpayRouteClient):
    def __init__(self):
        super().__init__(
            key_id="rzp_test_unit_key_id",
            key_secret="unit_test_razorpay_secret_12345",
        )
        self.created_accounts = []
        self.created_orders = []
        self.released_transfers = []
        self.refunded_payments = []
        self._counter = 0

    def create_linked_account(self, **kwargs):
        self._counter += 1
        self.created_accounts.append(kwargs)
        return {"id": f"acc_test_{self._counter}", "status": "created"}

    def create_stakeholder(self, **kwargs):
        self._counter += 1
        return {"id": f"sth_test_{self._counter}", "name": kwargs["name"]}

    def request_and_configure_route_product(self, **kwargs):
        self._counter += 1
        return {
            "id": f"prd_test_{self._counter}",
            "product_name": "route",
            "activation_status": "under_review",
        }

    def create_order_with_transfer(
        self,
        *,
        amount_paise: int,
        receipt: str,
        worker_account_id: str,
        worker_amount_paise: int,
        booking_id: int,
    ):
        self._counter += 1
        order_id = f"order_test_{self._counter}"
        transfer_id = f"trf_test_{self._counter}"
        payload = {
            "id": order_id,
            "amount": amount_paise,
            "currency": "INR",
            "notes": {"job_id": str(booking_id)},
            "transfers": [
                {
                    "id": transfer_id,
                    "account": worker_account_id,
                    "amount": worker_amount_paise,
                    "currency": "INR",
                    "on_hold": True,
                }
            ],
        }
        self.created_orders.append(payload)
        return payload

    def release_transfer(self, transfer_id: str):
        self.released_transfers.append(transfer_id)
        return {"id": transfer_id, "on_hold": False, "status": "processed"}

    def refund_payment(self, *, payment_id: str, amount_paise: int, notes=None):
        self._counter += 1
        refund_id = f"rfnd_test_{self._counter}"
        self.refunded_payments.append(
            {"payment_id": payment_id, "amount_paise": amount_paise, "notes": notes}
        )
        return {"id": refund_id, "payment_id": payment_id, "status": "processed"}


def _sign_checkout(order_id: str, payment_id: str, secret: str) -> str:
    return hmac.new(
        secret.encode("utf-8"),
        f"{order_id}|{payment_id}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()


def _sign_webhook(raw_body: bytes, secret: str) -> str:
    return hmac.new(secret.encode("utf-8"), raw_body, hashlib.sha256).hexdigest()


@pytest.fixture()
def payment_env(tmp_path: Path, monkeypatch):
    db_file = tmp_path / "test_razorpay_route.db"
    engine = create_engine(
        f"sqlite:///{db_file}",
        connect_args={"check_same_thread": False},
    )
    TestingSessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)
    Base.metadata.create_all(bind=engine)

    fake_rzp = _FakeRazorpayClient()
    monkeypatch.setattr(
        config,
        "settings",
        config.Settings(
            **{
                **config.settings.__dict__,
                "razorpay_key_id": "rzp_test_unit_key_id",
                "razorpay_key_secret": "unit_test_razorpay_secret_12345",
                "razorpay_webhook_secret": "unit_test_webhook_secret_67890",
                "commission_percent": 10.0,
            }
        ),
    )
    # Also ensure modules that imported `settings` directly see updated values
    from backend.routers import payments as payments_router

    monkeypatch.setattr(payments_router, "settings", config.settings)
    from backend import razorpay_client as rzp_mod

    monkeypatch.setattr(rzp_mod, "settings", config.settings)

    def override_get_db():
        db = TestingSessionLocal()
        try:
            yield db
        finally:
            db.close()

    app.dependency_overrides[get_db] = override_get_db
    app.dependency_overrides[get_razorpay_client] = lambda: fake_rzp

    try:
        with TestClient(app) as client:
            yield client, TestingSessionLocal, fake_rzp
    finally:
        app.dependency_overrides.clear()
        engine.dispose()


def _make_user(session_factory, *, name: str, email: str, phone: str, role: str):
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


def _post_webhook(client: TestClient, event_id: str, payload: dict, secret: str = "unit_test_webhook_secret_67890"):
    raw = json.dumps(payload).encode("utf-8")
    sig = _sign_webhook(raw, secret)
    return client.post(
        "/webhooks/razorpay",
        content=raw,
        headers={
            "Content-Type": "application/json",
            "X-Razorpay-Signature": sig,
            "X-Razorpay-Event-Id": event_id,
        },
    )


def test_kyc_gate_payout_setup_split_hold_release_and_earnings(payment_env):
    client, session_factory, fake_rzp = payment_env
    _, cust_h = _make_user(
        session_factory,
        name="Anita Customer",
        email="anita@example.com",
        phone="+919800000001",
        role="Customer",
    )
    _, worker_h = _make_user(
        session_factory,
        name="Ramesh Plumber",
        email="ramesh.rzp@example.com",
        phone="+919800000002",
        role="Worker",
    )

    wp = client.put(
        "/workers/me",
        json={
            "profession": "Plumber",
            "starting_price": 500,
            "is_available": True,
            "location_lat": 12.9716,
            "location_lng": 77.5946,
        },
        headers=worker_h,
    ).json()
    wp_id = wp["id"]
    assert wp["kyc_status"] == "not_submitted"

    booking = client.post(
        "/bookings",
        json={
            "worker_profile_id": wp_id,
            "service_type": "Plumber",
            "description": "Pipe repair",
            "preferred_date": "Today",
            "preferred_time": "10:00 AM",
            "work_address": "Padil, Mangalore",
            "work_lat": 12.8741,
            "work_lng": 74.8853,
            "consent_shared": True,
        },
        headers=cust_h,
    ).json()
    job_id = booking["id"]

    # Unverified KYC worker cannot accept jobs -> 403
    unverified_accept = client.patch(
        f"/bookings/{job_id}/status",
        json={"status": "Accepted"},
        headers=worker_h,
    )
    assert unverified_accept.status_code == 403

    # Worker submits payout details; only last 4 digits saved
    payout_res = client.post(
        "/workers/payout-account",
        json={
            "full_name": "Ramesh Plumber",
            "phone": "9800000002",
            "email": "ramesh.rzp@example.com",
            "pan": "ABCDE1234F",
            "bank_account_number": "123456789012",
            "ifsc_code": "HDFC0001234",
            "business_type": "individual",
        },
        headers=worker_h,
    )
    assert payout_res.status_code == 200
    payout_data = payout_res.json()
    assert payout_data["razorpay_account_id"] == "acc_test_1"
    assert payout_data["kyc_status"] == "under_review"
    assert payout_data["payout_account_last4"] == "9012"
    assert "123456789012" not in json.dumps(payout_data)

    # Still under_review -> accept still blocked -> 403
    assert (
        client.patch(
            f"/bookings/{job_id}/status",
            json={"status": "Accepted"},
            headers=worker_h,
        ).status_code
        == 403
    )

    # Invalid webhook signature -> 400
    assert (
        client.post(
            "/webhooks/razorpay",
            content=b'{"event":"account.activated"}',
            headers={"X-Razorpay-Signature": "bad_sig"},
        ).status_code
        == 400
    )

    # Webhook activates KYC -> worker can accept
    wh_kyc = _post_webhook(
        client,
        "evt_kyc_1",
        {
            "event": "product.route.activated",
            "payload": {
                "product": {
                    "entity": {
                        "id": "prd_test_3",
                        "account_id": "acc_test_1",
                        "activation_status": "activated",
                    }
                }
            },
        },
    )
    assert wh_kyc.status_code == 200
    assert client.get("/workers/me", headers=worker_h).json()["kyc_status"] == "activated"

    assert (
        client.patch(
            f"/bookings/{job_id}/status",
            json={"status": "Accepted"},
            headers=worker_h,
        ).status_code
        == 200
    )

    # Customer initiates Razorpay Route split payment (500 INR = 50000 paise -> 5000 commission, 45000 worker)
    pay_res = client.post(f"/jobs/{job_id}/pay", json={}, headers=cust_h)
    assert pay_res.status_code == 200
    order_data = pay_res.json()
    assert order_data["amount"] == 50000
    assert order_data["commission_paise"] == 5000
    assert order_data["worker_amount_paise"] == 45000
    assert order_data["key_id"] == "rzp_test_unit_key_id"
    assert "unit_test_razorpay_secret_12345" not in json.dumps(order_data)
    assert fake_rzp.created_orders[0]["transfers"][0]["on_hold"] is True
    assert fake_rzp.created_orders[0]["transfers"][0]["account"] == "acc_test_1"
    assert fake_rzp.created_orders[0]["notes"] == {"job_id": str(job_id)}

    order_id = order_data["order_id"]
    transfer_id = fake_rzp.created_orders[0]["transfers"][0]["id"]

    # Bad signature rejected
    assert (
        client.post(
            "/payments/verify",
            json={
                "razorpay_order_id": order_id,
                "razorpay_payment_id": "pay_test_1",
                "razorpay_signature": "0" * 64,
            },
            headers=cust_h,
        ).status_code
        == 400
    )

    # Valid signature -> paid
    good_sig = _sign_checkout(order_id, "pay_test_1", "unit_test_razorpay_secret_12345")
    verify_res = client.post(
        "/payments/verify",
        json={
            "razorpay_order_id": order_id,
            "razorpay_payment_id": "pay_test_1",
            "razorpay_signature": good_sig,
        },
        headers=cust_h,
    )
    assert verify_res.status_code == 200
    assert verify_res.json()["status"] == "paid"

    # Webhooks: payment.captured & transfer.processed (on_hold: True) -> held
    assert (
        _post_webhook(
            client,
            "evt_cap_1",
            {
                "event": "payment.captured",
                "payload": {"payment": {"entity": {"id": "pay_test_1", "order_id": order_id}}},
            },
        ).status_code
        == 200
    )
    assert (
        _post_webhook(
            client,
            "evt_trf_1",
            {
                "event": "transfer.processed",
                "payload": {
                    "transfer": {
                        "entity": {
                            "id": transfer_id,
                            "source": "pay_test_1",
                            "on_hold": True,
                            "notes": {"job_id": str(job_id)},
                        }
                    }
                },
            },
        ).status_code
        == 200
    )
    assert client.get(f"/jobs/{job_id}/payment", headers=worker_h).json()["status"] == "held"

    # Duplicate webhook is ignored idempotently
    dup_res = _post_webhook(
        client,
        "evt_trf_1",
        {
            "event": "transfer.processed",
            "payload": {"transfer": {"entity": {"id": transfer_id, "on_hold": False}}},
        },
    )
    assert dup_res.status_code == 200
    assert dup_res.json()["status"] == "duplicate_ignored"
    assert client.get(f"/jobs/{job_id}/payment", headers=worker_h).json()["status"] == "held"

    # Earnings shows pending_held = 45000, released = 0
    earn_before = client.get("/workers/me/earnings", headers=worker_h).json()
    assert earn_before["total_earned_paise"] == 45000
    assert earn_before["pending_held_paise"] == 45000
    assert earn_before["released_paise"] == 0
    assert earn_before["total_commission_paise"] == 5000

    # Worker marks complete; release before confirmation/24h -> 409
    assert (
        client.patch(
            f"/bookings/{job_id}/status",
            json={"status": "OnTheWay"},
            headers=worker_h,
        ).status_code
        == 200
    )
    assert (
        client.patch(
            f"/bookings/{job_id}/status",
            json={"status": "Completed"},
            headers=worker_h,
        ).status_code
        == 200
    )
    assert client.post(f"/jobs/{job_id}/release-payout", headers=worker_h).status_code == 409

    # Customer confirms completion -> transfer released (on_hold=False)
    rel_res = client.post(f"/jobs/{job_id}/confirm-completion", headers=cust_h)
    assert rel_res.status_code == 200
    assert rel_res.json()["status"] == "released"
    assert transfer_id in fake_rzp.released_transfers

    earn_after = client.get("/workers/me/earnings", headers=worker_h).json()
    assert earn_after["pending_held_paise"] == 0
    assert earn_after["released_paise"] == 45000


def test_failed_payment_cancel_refund_and_dispute_flows(payment_env):
    client, session_factory, fake_rzp = payment_env
    _, cust_h = _make_user(
        session_factory,
        name="Cust Two",
        email="cust2@example.com",
        phone="+919800000011",
        role="Customer",
    )
    _, worker_h = _make_user(
        session_factory,
        name="Worker Two",
        email="worker2@example.com",
        phone="+919800000012",
        role="Worker",
    )
    _, admin_h = _make_user(
        session_factory,
        name="Admin User",
        email="admin@example.com",
        phone="+919800000099",
        role="Admin",
    )

    wp_id = client.put(
        "/workers/me",
        json={"profession": "Electrician", "starting_price": 400},
        headers=worker_h,
    ).json()["id"]
    db = session_factory()
    try:
        wp = db.query(models.WorkerProfile).filter(models.WorkerProfile.id == wp_id).first()
        wp.razorpay_account_id = "acc_worker_2"
        wp.kyc_status = "activated"
        db.commit()
    finally:
        db.close()

    # 1. Failed payment webhook flow
    j1 = client.post(
        "/bookings",
        json={
            "worker_profile_id": wp_id,
            "service_type": "Electrician",
            "description": "Fan fix",
            "preferred_date": "Today",
            "preferred_time": "11:00 AM",
            "work_address": "MG Road, Bangalore",
            "work_lat": 12.9716,
            "work_lng": 77.5946,
            "consent_shared": True,
        },
        headers=cust_h,
    ).json()["id"]
    client.patch(f"/bookings/{j1}/status", json={"status": "Accepted"}, headers=worker_h)
    o1 = client.post(f"/jobs/{j1}/pay", json={}, headers=cust_h).json()["order_id"]
    assert (
        _post_webhook(
            client,
            "evt_fail_1",
            {
                "event": "payment.failed",
                "payload": {
                    "payment": {
                        "entity": {
                            "id": "pay_fail_1",
                            "order_id": o1,
                            "error_description": "Card declined",
                        }
                    }
                },
            },
        ).status_code
        == 200
    )
    p1 = client.get(f"/jobs/{j1}/payment", headers=cust_h).json()
    assert p1["status"] == "failed"
    assert p1["failure_reason"] == "Card declined"

    # 2. Cancel with automatic refund
    o2 = client.post(f"/jobs/{j1}/pay", json={}, headers=cust_h).json()["order_id"]
    sig2 = _sign_checkout(o2, "pay_ok_2", "unit_test_razorpay_secret_12345")
    client.post(
        "/payments/verify",
        json={"razorpay_order_id": o2, "razorpay_payment_id": "pay_ok_2", "razorpay_signature": sig2},
        headers=cust_h,
    )
    cancel_res = client.patch(f"/bookings/{j1}/status", json={"status": "Cancelled"}, headers=cust_h)
    assert cancel_res.status_code == 200
    assert client.get(f"/jobs/{j1}/payment", headers=cust_h).json()["status"] == "refunded"
    assert len(fake_rzp.refunded_payments) == 1

    # 3. Dispute keeps transfer on hold until admin resolves
    j2 = client.post(
        "/bookings",
        json={
            "worker_profile_id": wp_id,
            "service_type": "Electrician",
            "description": "Switchboard",
            "preferred_date": "Today",
            "preferred_time": "02:00 PM",
            "work_address": "Indiranagar, Bangalore",
            "work_lat": 12.9784,
            "work_lng": 77.6408,
            "consent_shared": True,
        },
        headers=cust_h,
    ).json()["id"]
    client.patch(f"/bookings/{j2}/status", json={"status": "Accepted"}, headers=worker_h)
    o3 = client.post(f"/jobs/{j2}/pay", json={}, headers=cust_h).json()["order_id"]
    sig3 = _sign_checkout(o3, "pay_ok_3", "unit_test_razorpay_secret_12345")
    client.post(
        "/payments/verify",
        json={"razorpay_order_id": o3, "razorpay_payment_id": "pay_ok_3", "razorpay_signature": sig3},
        headers=cust_h,
    )
    client.patch(f"/bookings/{j2}/status", json={"status": "OnTheWay"}, headers=worker_h)
    client.patch(f"/bookings/{j2}/status", json={"status": "Completed"}, headers=worker_h)

    dispute_res = client.post(
        f"/jobs/{j2}/dispute",
        json={"reason": "Issue still persists after repair"},
        headers=cust_h,
    )
    assert dispute_res.status_code == 200
    assert dispute_res.json()["dispute_status"] == "open"
    assert client.post(f"/jobs/{j2}/confirm-completion", headers=cust_h).status_code == 409
    assert client.post(f"/jobs/{j2}/release-payout", headers=worker_h).status_code == 409

    # Non-admin cannot resolve -> 403; Admin resolves with release
    assert (
        client.post(
            f"/admin/jobs/{j2}/resolve-dispute",
            json={"decision": "release"},
            headers=worker_h,
        ).status_code
        == 403
    )
    admin_res = client.post(
        f"/admin/jobs/{j2}/resolve-dispute",
        json={"decision": "release"},
        headers=admin_h,
    )
    assert admin_res.status_code == 200
    assert admin_res.json()["status"] == "released"
    assert admin_res.json()["dispute_status"] == "resolved_release"
