# VillageConnect (`towncare`)

Flutter + FastAPI application with a complete, reliable authentication system: Sign Up with Email or Mobile (`+91`) OTP verification, unverified login method selection, verified password login (no OTP), Forgot/Reset Password, JWT access + rotating `HttpOnly` refresh sessions, rate limiting, and route guards.

---

## Project Structure
- `lib/` — Flutter frontend (`AuthService`, `AuthNotifier`, `AuthGuard`, `RegisterScreen`, `ChooseVerificationMethodScreen`, `OtpVerificationScreen`, `LoginScreen`, `ForgotPasswordScreen`, `ResetPasswordScreen`, Customer & Worker Home screens)
- `backend/` — FastAPI + SQLAlchemy backend (`config.py`, `models.py`, `schemas.py`, `auth_utils.py`, `routers/auth.py`, `routers/dev.py`, `services/email_service.py`, `services/rate_limiter.py`)
- `backend/migrations/` — SQL migrations (`001_auth_schema.sql`, `002_otp_channels_and_sessions.sql`)
- `backend/scripts/test_otp_delivery.py` — CLI verification script for Email and SMS OTP delivery
- `backend/tests/test_auth.py` — Backend auth & delivery tests
- `test/widget_test.dart` — Flutter widget & auth flow tests

---

## Setup & Environment Variables

1. Copy `.env.example` to `.env` (a local development `.env` is already generated and gitignored):
   ```powershell
   copy .env.example .env
   ```
2. Configure `.env` variables:
   - `APP_ENV` / `NODE_ENV`: `development` or `production` (startup blocks `console` OTP delivery in `production` and disables `/api/dev/test-otp`).
   - `SECRET_KEY` & `OTP_HMAC_SECRET`: strong random secrets (32+ bytes).
   - `DATABASE_URL`: `sqlite:///./villageconnect.db` by default (supports PostgreSQL URLs).
   - `ALLOWED_ORIGINS`: comma-separated allowed frontend origins for CORS.
   - `OTP_RETRY_COUNT` (`2`) & `OTP_RETRY_BACKOFF_SECONDS` (`0.5`): retries before falling back to the alternate channel.

---

## Email OTP Provider Setup (Reliable Delivery)

- **Gmail SMTP (App Password):**
  1. Enable **2-Step Verification** on the Google account.
  2. Create an **App Password** under Google Account → Security → App passwords.
  3. Set in `.env`:
     ```env
     OTP_DELIVERY_MODE=smtp
     SMTP_HOST=smtp.gmail.com
     SMTP_PORT=587
     SMTP_USE_TLS=true
     SMTP_USE_SSL=false
     SMTP_USER=youraddress@gmail.com
     SMTP_PASS=your-16-char-app-password
     SMTP_FROM=youraddress@gmail.com
     ```
     *(Use `SMTP_PORT=465` and `SMTP_USE_SSL=true`, `SMTP_USE_TLS=false` if your host requires implicit SSL.)*
- **Resend HTTPS API:** Set `OTP_DELIVERY_MODE=resend`, `RESEND_API_KEY=re_...`, and a verified `SMTP_FROM=no-reply@yourdomain.com`.
- **SPF, DKIM & DMARC (for custom domains to avoid spam):**
  - **SPF (`TXT` on `@`):** include your provider (`v=spf1 include:_spf.google.com ~all` or Resend/SendGrid SPF record).
  - **DKIM (`TXT` / `CNAME`):** publish your provider's DKIM selector keys in DNS and verify domain status in their dashboard.
  - **DMARC (`TXT` on `_dmarc`):** `v=DMARC1; p=quarantine; rua=mailto:dmarc@yourdomain.com`.

---

## India SMS OTP Setup (`+91` & TRAI DLT)

All phone numbers are normalized to E.164 (`+91XXXXXXXXXX` for 10-digit Indian numbers).

- **MSG91 (Recommended for India):**
  1. Register your Entity ID, Sender ID (6-char header), and OTP SMS template on a TRAI DLT portal (Jio TrueConnect / Airtel / Vodafone / BSNL).
  2. Wait for DLT template approval (must include `{#var#}` for the OTP).
  3. Configure `.env`:
     ```env
     SMS_PROVIDER=msg91
     MSG91_AUTH_KEY=your-auth-key
     MSG91_SENDER_ID=VLCONCT
     MSG91_DLT_TEMPLATE_ID=your-approved-dlt-template-id
     DLT_ENTITY_ID=your-dlt-entity-id
     ```
- **Twilio / Twilio Verify:**
  - Set `SMS_PROVIDER=twilio` with `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN`, `TWILIO_FROM_NUMBER` (or `SMS_PROVIDER=twilio_verify` with `TWILIO_VERIFY_SERVICE_SID` and custom code enabled).
  - **Trial accounts:** Twilio trial accounts can only send SMS to phone numbers verified in your Twilio Console.

---

## Running Backend, Frontend & Verifying OTP Delivery

### 1. Start the FastAPI Backend (from project root)
```powershell
cd c:\Users\admin\Desktop\towncare
.\.venv312\Scripts\python.exe -m uvicorn backend.main:app --reload --port 8000
```
- Swagger docs: `http://127.0.0.1:8000/docs`
- In `development` mode, `[DEV OTP EMAIL]` and `[DEV OTP SMS]` print to the server terminal when using `console` mode.

### 2. Verify OTP Delivery Directly (Dev Only)
- **CLI Script:**
  ```powershell
  .\.venv312\Scripts\python.exe -m backend.scripts.test_otp_delivery --email you@example.com --phone +919876543210
  ```
- **HTTP Endpoint (disabled in production):**
  `POST http://127.0.0.1:8000/api/dev/test-otp` with `{"email": "you@example.com", "phone": "+919876543210"}`.

### 3. Start the Flutter Frontend
```powershell
cd c:\Users\admin\Desktop\towncare
flutter pub get
flutter run -d chrome --web-port 8080
```

### 4. Run Automated Tests
```powershell
# Backend tests
.\.venv312\Scripts\python.exe -m unittest backend.tests.test_auth -v

# Flutter static analysis & widget tests
flutter analyze
$env:NO_PROXY='127.0.0.1,localhost'
flutter test
```

---

## OTP Delivery Troubleshooting

| Problem | Cause | Fix |
|---|---|---|
| Email arrives in Spam/Junk | Missing SPF/DKIM/DMARC or unverified `From` address | Verify sender domain in Resend/SendGrid/Brevo, add SPF/DKIM/DMARC DNS records, use verified `SMTP_FROM` |
| Gmail SMTP `535 Authentication Failed` | Regular Gmail password used instead of App Password | Turn on 2-Step Verification and generate a 16-char Gmail **App Password** for `SMTP_PASS` |
| SMTP hangs or connection refused | Wrong port or TLS/SSL flag mismatch | Use `SMTP_PORT=587` with `SMTP_USE_TLS=true, SMTP_USE_SSL=false`, or `SMTP_PORT=465` with `SMTP_USE_SSL=true, SMTP_USE_TLS=false` |
| Startup fails immediately | Missing required env variables in `.env` | Check startup error message and fill all required keys in `.env` (compared against `.env.example`) |
| Indian SMS OTP rejected / dropped | TRAI DLT Sender ID or Template ID missing/unapproved | Register Entity, Sender ID, and OTP template on DLT and set `MSG91_DLT_TEMPLATE_ID` & `MSG91_SENDER_ID` |
| Twilio SMS fails for new users | Twilio trial account restriction | Verify the recipient phone number in Twilio Console or upgrade from trial |

---

## Google Maps Setup (Android, iOS, Web)

Google Maps API keys must **never** be committed to source control or placed in `web/index.html`.

1. **Create & restrict a Google Maps API key:**
   - Open [Google Cloud Console → Credentials](https://console.cloud.google.com/apis/credentials).
   - Enable **Maps JavaScript API** (Web), **Maps SDK for Android** (Android), **Maps SDK for iOS** (iOS), **Places API**, **Directions API**, and **Geocoding API**.
   - Restrict the key per platform:
     - **Web (HTTP referrers):** `http://localhost:8080/*`, `http://127.0.0.1:8080/*` (and your production domain).
     - **Android:** package name (`com.example.village_connect`) and SHA-1 certificate fingerprint.
     - **iOS:** bundle identifier (`com.example.villageConnect`).
2. **Run with `--dart-define=GOOGLE_MAPS_API_KEY=YOUR_KEY` (all platforms):**
   ```powershell
   flutter run --dart-define=GOOGLE_MAPS_API_KEY=YOUR_KEY
   ```
   Or on Chrome Web:
   ```powershell
   flutter run -d chrome --web-port 8080 --dart-define=GOOGLE_MAPS_API_KEY=YOUR_KEY
   ```
   Dart reads the key consistently from `String.fromEnvironment('GOOGLE_MAPS_API_KEY')` in `lib/core/config/app_config.dart`. If omitted, embedded map previews are hidden cleanly and `"Open in Google Maps"` directions remain available.
3. **Configure Android native manifest (gitignored local secrets):**
   - Copy `android/secrets.properties.example` to `android/secrets.properties` (or add to `android/local.properties`, both gitignored) and set:
     ```properties
     MAPS_API_KEY=YOUR_KEY
     ```
   - `android/app/build.gradle.kts` reads `GOOGLE_MAPS_API_KEY` from `--dart-define` or `MAPS_API_KEY`/`GOOGLE_MAPS_API_KEY` from `secrets.properties` into `manifestPlaceholders["MAPS_API_KEY"]` for `com.google.android.geo.API_KEY` in `android/app/src/main/AndroidManifest.xml`.
4. **Configure iOS native AppDelegate / Info.plist (gitignored local secrets):**
   - Copy `ios/Flutter/Secrets.xcconfig.example` to `ios/Flutter/Secrets.xcconfig` (gitignored) and set:
     ```text
     GOOGLE_MAPS_API_KEY=YOUR_KEY
     ```
   - `ios/Runner/Info.plist` exposes `$(GOOGLE_MAPS_API_KEY)` as `GoogleMapsApiKey`, and `ios/Runner/AppDelegate.swift` calls `GMSServices.provideAPIKey(...)` when present.
5. **Windows desktop fallback:** `google_maps_flutter` does not support Windows desktop; `AppMap` automatically uses OpenStreetMap (`flutter_map`) on Windows.
