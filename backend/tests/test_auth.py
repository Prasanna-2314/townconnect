from datetime import timedelta
import http.cookiejar
import json
import os
import socket
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request

# Configure isolated test DB and secrets before importing backend modules.
_TEST_DB_FILE = os.path.join(tempfile.gettempdir(), "towncare_auth_test.db")
if os.path.exists(_TEST_DB_FILE):
    os.remove(_TEST_DB_FILE)

os.environ["APP_ENV"] = "test"
os.environ["NODE_ENV"] = "test"
os.environ["HTTPS_ONLY"] = "false"
os.environ["DATABASE_URL"] = f"sqlite:///{_TEST_DB_FILE}"
os.environ["SECRET_KEY"] = "test-secret-key-at-least-32-bytes-long-12345"
os.environ["OTP_HMAC_SECRET"] = "test-otp-hmac-secret-at-least-32-bytes-long"
os.environ["OTP_DELIVERY_MODE"] = "console"
os.environ["SMS_PROVIDER"] = "console"
os.environ["OTP_RETRY_BACKOFF_SECONDS"] = "0.01"

import uvicorn  # noqa: E402

from backend import auth_utils, models  # noqa: E402
from backend.database import SessionLocal  # noqa: E402
from backend.main import app  # noqa: E402
from backend.services.email_service import (  # noqa: E402
    set_test_otp_sink,
    set_test_transport_override,
)
from backend.services.rate_limiter import rate_limiter  # noqa: E402


def _find_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


class AuthFlowTests(unittest.TestCase):
    server: uvicorn.Server
    thread: threading.Thread
    base_url: str
    captured_otps: list

    @classmethod
    def setUpClass(cls) -> None:
        cls.captured_otps = []
        set_test_otp_sink(
            lambda dest, channel, purpose, otp: cls.captured_otps.append(
                (dest, channel, purpose, otp)
            )
        )

        port = _find_free_port()
        cls.base_url = f"http://127.0.0.1:{port}"
        config = uvicorn.Config(app, host="127.0.0.1", port=port, log_level="error")
        cls.server = uvicorn.Server(config)
        cls.thread = threading.Thread(target=cls.server.run, daemon=True)
        cls.thread.start()

        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        for _ in range(50):
            try:
                with opener.open(f"{cls.base_url}/", timeout=1) as resp:
                    if resp.status == 200:
                        break
            except Exception:
                time.sleep(0.1)
        else:
            raise RuntimeError("Test uvicorn server failed to start.")

    @classmethod
    def tearDownClass(cls) -> None:
        set_test_otp_sink(None)
        set_test_transport_override(None)
        cls.server.should_exit = True
        cls.thread.join(timeout=5)
        if os.path.exists(_TEST_DB_FILE):
            try:
                os.remove(_TEST_DB_FILE)
            except OSError:
                pass

    def setUp(self) -> None:
        rate_limiter.reset()
        set_test_transport_override(None)
        self.__class__.captured_otps.clear()
        with SessionLocal() as db:
            db.query(models.Session).delete()
            db.query(models.OTP).delete()
            db.query(models.Requirement).delete()
            db.query(models.WorkerProfile).delete()
            db.query(models.User).delete()
            db.commit()

    def _request(
        self,
        method: str,
        path: str,
        body: dict = None,
        token: str = None,
        cookie_jar: http.cookiejar.CookieJar = None,
    ):
        data = json.dumps(body).encode("utf-8") if body is not None else None
        headers = {"Content-Type": "application/json"}
        if token:
            headers["Authorization"] = f"Bearer {token}"

        handlers = [urllib.request.ProxyHandler({})]
        if cookie_jar is not None:
            handlers.append(urllib.request.HTTPCookieProcessor(cookie_jar))
        opener = urllib.request.build_opener(*handlers)
        req = urllib.request.Request(
            f"{self.base_url}{path}",
            data=data,
            headers=headers,
            method=method,
        )
        try:
            with opener.open(req, timeout=5) as resp:
                raw = resp.read().decode("utf-8")
                return resp.status, json.loads(raw) if raw else {}, dict(resp.headers)
        except urllib.error.HTTPError as err:
            raw = err.read().decode("utf-8")
            return err.code, json.loads(raw) if raw else {}, dict(err.headers)

    def _last_otp(self, purpose: str, channel: str = None) -> str:
        matches = [
            otp
            for (_dest, ch, p, otp) in self.captured_otps
            if p == purpose and (channel is None or ch == channel)
        ]
        self.assertTrue(matches, f"Expected OTP for purpose={purpose} channel={channel}")
        return matches[-1]

    def test_signup_channels_phone_normalization_and_duplicates(self) -> None:
        # Weak password rejected
        status, _, _ = self._request(
            "POST",
            "/auth/signup",
            {
                "name": "Alice Doe",
                "email": "alice@example.com",
                "phone": "9876543210",
                "password": "weak",
                "confirm_password": "weak",
                "channel": "email",
            },
        )
        self.assertEqual(status, 422)

        # Valid signup via SMS normalizes +91 and returns masked mobile destination
        status, body, _ = self._request(
            "POST",
            "/auth/signup",
            {
                "name": "Alice Doe",
                "email": "Alice@Gmail.com",
                "phone": "9876543210",
                "password": "Password@123",
                "confirm_password": "Password@123",
                "channel": "sms",
            },
        )
        self.assertEqual(status, 201)
        self.assertEqual(body["channel"], "sms")
        self.assertEqual(body["masked_destination"], "+91 ******3210")
        self.assertNotIn("otp", body)
        self.assertEqual(len(self._last_otp("signup", "sms")), 6)

        # Duplicate email (case-insensitive) blocked
        status, _, _ = self._request(
            "POST",
            "/auth/signup",
            {
                "name": "Bob",
                "email": "alice@gmail.com",
                "phone": "9998887776",
                "password": "Password@123",
                "confirm_password": "Password@123",
                "channel": "email",
            },
        )
        self.assertEqual(status, 409)

        # Duplicate phone (+91 format vs local 10-digit) blocked
        status, _, _ = self._request(
            "POST",
            "/auth/signup",
            {
                "name": "Bob",
                "email": "bob@example.com",
                "phone": "+91 98765 43210",
                "password": "Password@123",
                "confirm_password": "Password@123",
                "channel": "email",
            },
        )
        self.assertEqual(status, 409)

    def test_otp_attempts_expiry_cooldown_and_channel_switch(self) -> None:
        status, body, _ = self._request(
            "POST",
            "/auth/signup",
            {
                "name": "Carol",
                "email": "carol@gmail.com",
                "phone": "9123456780",
                "password": "Password@123",
                "confirm_password": "Password@123",
                "channel": "email",
            },
        )
        self.assertEqual(status, 201)
        self.assertEqual(body["masked_destination"], "c***@gmail.com")
        valid_otp = self._last_otp("signup", "email")
        wrong_otp = "000000" if valid_otp != "000000" else "111111"

        # Resend on same channel within 60s blocked
        status, _, _ = self._request(
            "POST",
            "/auth/resend-otp",
            {"identifier": "carol@gmail.com", "purpose": "signup", "channel": "email"},
        )
        self.assertEqual(status, 429)

        # Switching to alternate channel ("Try another method") succeeds immediately
        status, switched, _ = self._request(
            "POST",
            "/auth/resend-otp",
            {"identifier": "carol@gmail.com", "purpose": "signup", "channel": "sms"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(switched["channel"], "sms")
        self.assertEqual(switched["masked_destination"], "+91 ******6780")
        sms_otp = self._last_otp("signup", "sms")

        # 4 wrong attempts -> "Invalid OTP", 5th -> "Too many attempts..."
        for _ in range(4):
            status, body, _ = self._request(
                "POST",
                "/auth/verify-otp",
                {"identifier": "carol@gmail.com", "otp": wrong_otp, "purpose": "signup"},
            )
            self.assertEqual(status, 400)
            self.assertEqual(body["detail"], "Invalid OTP")

        status, body, _ = self._request(
            "POST",
            "/auth/verify-otp",
            {"identifier": "carol@gmail.com", "otp": wrong_otp, "purpose": "signup"},
        )
        self.assertEqual(status, 400)
        self.assertEqual(body["detail"], "Too many attempts. Please request a new OTP.")

        # Valid OTP invalidated after 5 wrong attempts
        status, _, _ = self._request(
            "POST",
            "/auth/verify-otp",
            {"identifier": "carol@gmail.com", "otp": sms_otp, "purpose": "signup"},
        )
        self.assertEqual(status, 400)

        # Backdate OTP timestamps, resend, then expire -> "OTP expired"
        with SessionLocal() as db:
            for rec in db.query(models.OTP).all():
                rec.created_at = auth_utils.utcnow() - timedelta(seconds=65)
            db.commit()

        status, _, _ = self._request(
            "POST",
            "/auth/resend-otp",
            {"identifier": "carol@gmail.com", "purpose": "signup", "channel": "email"},
        )
        self.assertEqual(status, 200)
        expired_otp = self._last_otp("signup", "email")

        with SessionLocal() as db:
            latest = db.query(models.OTP).order_by(models.OTP.id.desc()).first()
            latest.expires_at = auth_utils.utcnow() - timedelta(seconds=1)
            latest.created_at = auth_utils.utcnow() - timedelta(seconds=65)
            db.commit()

        status, body, _ = self._request(
            "POST",
            "/auth/verify-otp",
            {"identifier": "carol@gmail.com", "otp": expired_otp, "purpose": "signup"},
        )
        self.assertEqual(status, 400)
        self.assertEqual(body["detail"], "OTP expired")

        # Final resend + verify succeeds
        status, _, _ = self._request(
            "POST",
            "/auth/resend-otp",
            {"identifier": "carol@gmail.com", "purpose": "signup", "channel": "email"},
        )
        self.assertEqual(status, 200)
        final_otp = self._last_otp("signup", "email")

        jar = http.cookiejar.CookieJar()
        status, body, _ = self._request(
            "POST",
            "/auth/verify-otp",
            {"identifier": "carol@gmail.com", "otp": final_otp, "purpose": "signup"},
            cookie_jar=jar,
        )
        self.assertEqual(status, 200)
        self.assertTrue(body["user"]["is_verified"])
        self.assertTrue(any(c.name == "vc_refresh_token" for c in jar))

    def test_reliable_delivery_retries_fallback_and_failure(self) -> None:
        # Simulate email failing on all attempts -> retries 2x (3 calls) then falls back to SMS!
        attempts = []

        def flaky_transport(channel, dest, name, otp, expire_minutes):
            attempts.append((channel, dest))
            if channel == "email":
                raise RuntimeError("SMTP timeout")
            return {"provider": "mock_sms", "status": "200"}

        set_test_transport_override(flaky_transport)
        status, body, _ = self._request(
            "POST",
            "/auth/signup",
            {
                "name": "Fallback User",
                "email": "fallback@example.com",
                "phone": "9888777666",
                "password": "Password@123",
                "confirm_password": "Password@123",
                "channel": "email",
            },
        )
        self.assertEqual(status, 201)
        self.assertTrue(body["fallback_used"])
        self.assertEqual(body["channel"], "sms")
        self.assertEqual(attempts.count(("email", "fallback@example.com")), 3)
        self.assertEqual(attempts.count(("sms", "+919888777666")), 1)

        # Simulate BOTH channels failing -> returns 502 with friendly error & rolls back user
        def failing_transport(channel, dest, name, otp, expire_minutes):
            raise RuntimeError("Provider down")

        set_test_transport_override(failing_transport)
        status, body, _ = self._request(
            "POST",
            "/auth/signup",
            {
                "name": "Failed User",
                "email": "failed@example.com",
                "phone": "9777666555",
                "password": "Password@123",
                "confirm_password": "Password@123",
                "channel": "email",
            },
        )
        self.assertEqual(status, 502)
        self.assertEqual(
            body["detail"],
            "We couldn't send the OTP. Please try again or use another method.",
        )
        with SessionLocal() as db:
            self.assertIsNone(
                db.query(models.User).filter(models.User.email == "failed@example.com").first()
            )

    def test_unverified_login_channel_choice_verified_login_and_lockout(self) -> None:
        # Missing account
        status, body, _ = self._request(
            "POST",
            "/auth/login",
            {"identifier": "missing@example.com", "password": "Password@123"},
        )
        self.assertEqual(status, 404)
        self.assertEqual(body["detail"], "Account not found. Please create an account first.")

        # Sign up unverified user
        self._request(
            "POST",
            "/auth/signup",
            {
                "name": "Dave",
                "email": "dave@example.com",
                "phone": "9234567890",
                "password": "Password@123",
                "confirm_password": "Password@123",
                "channel": "email",
            },
        )

        # Unverified login returns 403 with masked destinations so user can choose channel
        status, body, _ = self._request(
            "POST",
            "/auth/login",
            {"identifier": "dave@example.com", "password": "Password@123"},
        )
        self.assertEqual(status, 403)
        self.assertEqual(body["code"], "UNVERIFIED_ACCOUNT")
        self.assertEqual(body["masked_email"], "d***@example.com")
        self.assertEqual(body["masked_phone"], "+91 ******7890")

        # User chooses SMS channel via /auth/send-verification-otp and verifies
        status, sent, _ = self._request(
            "POST",
            "/auth/send-verification-otp",
            {"identifier": "dave@example.com", "channel": "sms"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(sent["channel"], "sms")
        fresh_otp = self._last_otp("signup", "sms")

        status, _, _ = self._request(
            "POST",
            "/auth/verify-otp",
            {"identifier": "dave@example.com", "otp": fresh_otp, "purpose": "signup"},
        )
        self.assertEqual(status, 200)

        # Verified user logs in with 10-digit phone directly WITHOUT OTP
        status, body, _ = self._request(
            "POST",
            "/auth/login",
            {"identifier": "9234567890", "password": "Password@123"},
        )
        self.assertEqual(status, 200)
        self.assertIn("access_token", body)

        # Wrong password -> 5th failure locks account for 15 minutes
        for _ in range(4):
            status, body, _ = self._request(
                "POST",
                "/auth/login",
                {"identifier": "dave@example.com", "password": "WrongPassword@1"},
            )
            self.assertEqual(status, 401)
            self.assertEqual(body["detail"], "Incorrect password. Please try again.")

        status, _, _ = self._request(
            "POST",
            "/auth/login",
            {"identifier": "dave@example.com", "password": "WrongPassword@1"},
        )
        self.assertEqual(status, 423)

    def test_forgot_reset_password_and_dev_endpoint(self) -> None:
        # Dev test-otp endpoint works in non-production
        status, dev_res, _ = self._request(
            "POST",
            "/api/dev/test-otp",
            {"email": "devtest@example.com", "phone": "9876543210", "purpose": "signup"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(dev_res["results"]["email"]["status"], "accepted")
        self.assertEqual(dev_res["results"]["sms"]["normalized_phone"], "+919876543210")

        # Register & verify Eve
        self._request(
            "POST",
            "/auth/signup",
            {
                "name": "Eve",
                "email": "eve@example.com",
                "phone": "9345678901",
                "password": "Password@123",
                "confirm_password": "Password@123",
                "channel": "email",
            },
        )
        otp = self._last_otp("signup", "email")
        status, session_data, _ = self._request(
            "POST",
            "/auth/verify-otp",
            {"identifier": "eve@example.com", "otp": otp, "purpose": "signup"},
        )
        self.assertEqual(status, 200)
        old_access = session_data["access_token"]
        old_refresh = session_data["refresh_token"]

        # Forgot password using SMS channel -> verify reset OTP -> reset password
        status, forgot_res, _ = self._request(
            "POST",
            "/auth/forgot-password",
            {"identifier": "eve@example.com", "channel": "sms"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(forgot_res["channel"], "sms")
        reset_otp = self._last_otp("reset", "sms")

        status, reset_verify, _ = self._request(
            "POST",
            "/auth/verify-reset-otp",
            {"identifier": "eve@example.com", "otp": reset_otp, "purpose": "reset"},
        )
        self.assertEqual(status, 200)

        status, _, _ = self._request(
            "POST",
            "/auth/reset-password",
            {
                "reset_token": reset_verify["reset_token"],
                "new_password": "NewPassword@456",
                "confirm_password": "NewPassword@456",
            },
        )
        self.assertEqual(status, 200)

        # Old access & refresh tokens invalidated
        status, _, _ = self._request("GET", "/auth/me", token=old_access)
        self.assertEqual(status, 401)
        status, _, _ = self._request("POST", "/auth/refresh", {"refresh_token": old_refresh})
        self.assertEqual(status, 401)

        # Login with new password & logout
        status, new_login, _ = self._request(
            "POST",
            "/auth/login",
            {"identifier": "eve@example.com", "password": "NewPassword@456"},
        )
        self.assertEqual(status, 200)

        status, _, _ = self._request(
            "POST",
            "/auth/logout",
            {"refresh_token": new_login["refresh_token"]},
            token=new_login["access_token"],
        )
        self.assertEqual(status, 200)
        status, _, _ = self._request("GET", "/auth/me", token=new_login["access_token"])
        self.assertEqual(status, 401)

    def test_brevo_email_dispatch(self) -> None:
        from unittest.mock import patch
        from backend import config as cfg
        from backend.services import email_service

        captured = {}

        class _FakeResp:
            status = 201

            def __enter__(self):
                return self

            def __exit__(self, *args):
                return False

            def read(self):
                return json.dumps({"messageId": "<brevo-msg-1>"}).encode("utf-8")

        def _fake_urlopen(req, timeout=15):
            captured["url"] = req.full_url
            captured["headers"] = dict(req.header_items())
            captured["body"] = json.loads(req.data.decode("utf-8"))
            return _FakeResp()

        patched_settings = cfg.Settings(
            **{
                **cfg.settings.__dict__,
                "otp_delivery_mode": "brevo",
                "brevo_api_key": "xkeysib-test-123",
                "smtp_from": "VillageConnect <sender@gmail.com>",
            }
        )
        with patch.object(email_service, "settings", patched_settings), patch.object(
            urllib.request, "urlopen", _fake_urlopen
        ):
            res = email_service._dispatch_single_channel(
                "email",
                "anynewuser@gmail.com",
                "+919876543210",
                "New User",
                "123456",
                "signup",
                5,
            )

        self.assertEqual(res["provider"], "brevo")
        self.assertEqual(res["message_id"], "<brevo-msg-1>")
        self.assertEqual(captured["url"], "https://api.brevo.com/v3/smtp/email")
        self.assertEqual(captured["body"]["to"], [{"email": "anynewuser@gmail.com"}])
        self.assertEqual(captured["body"]["sender"]["email"], "sender@gmail.com")
        self.assertIn("123456", captured["body"]["textContent"])


if __name__ == "__main__":
    unittest.main()
