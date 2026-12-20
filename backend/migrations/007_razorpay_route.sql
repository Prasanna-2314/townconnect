-- 007_razorpay_route.sql
-- Safe additive migration for Razorpay Route linked accounts, split payments, and idempotent webhooks.

ALTER TABLE worker_profiles ADD COLUMN razorpay_account_id VARCHAR(64);
ALTER TABLE worker_profiles ADD COLUMN razorpay_stakeholder_id VARCHAR(64);
ALTER TABLE worker_profiles ADD COLUMN razorpay_product_id VARCHAR(64);
ALTER TABLE worker_profiles ADD COLUMN kyc_status VARCHAR(32) NOT NULL DEFAULT 'not_submitted';
ALTER TABLE worker_profiles ADD COLUMN payout_method VARCHAR(16);
ALTER TABLE worker_profiles ADD COLUMN payout_account_last4 VARCHAR(32);
ALTER TABLE worker_profiles ADD COLUMN payout_ifsc VARCHAR(20);
ALTER TABLE worker_profiles ADD COLUMN payout_upi_id VARCHAR(120);
ALTER TABLE worker_profiles ADD COLUMN payout_business_type VARCHAR(32) NOT NULL DEFAULT 'individual';
ALTER TABLE worker_profiles ADD COLUMN payout_beneficiary_name VARCHAR(120);
ALTER TABLE worker_profiles ADD COLUMN payout_kyc_notes VARCHAR(255);

ALTER TABLE bookings ADD COLUMN agreed_price FLOAT;
ALTER TABLE bookings ADD COLUMN customer_confirmed_at TIMESTAMP;
ALTER TABLE bookings ADD COLUMN completed_at TIMESTAMP;
ALTER TABLE bookings ADD COLUMN dispute_status VARCHAR(32);
ALTER TABLE bookings ADD COLUMN dispute_reason VARCHAR(255);

CREATE TABLE IF NOT EXISTS payments (
    id INTEGER PRIMARY KEY,
    booking_id INTEGER NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
    customer_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    worker_profile_id INTEGER NOT NULL REFERENCES worker_profiles(id) ON DELETE CASCADE,
    amount_paise INTEGER NOT NULL,
    commission_paise INTEGER NOT NULL,
    worker_amount_paise INTEGER NOT NULL,
    commission_percent FLOAT NOT NULL,
    currency VARCHAR(8) NOT NULL DEFAULT 'INR',
    razorpay_order_id VARCHAR(64) NOT NULL UNIQUE,
    razorpay_payment_id VARCHAR(64) UNIQUE,
    razorpay_transfer_id VARCHAR(64),
    razorpay_refund_id VARCHAR(64),
    status VARCHAR(32) NOT NULL DEFAULT 'created',
    failure_reason VARCHAR(255),
    created_at TIMESTAMP NOT NULL,
    updated_at TIMESTAMP NOT NULL
);

CREATE TABLE IF NOT EXISTS webhook_events (
    id INTEGER PRIMARY KEY,
    event_id VARCHAR(128) NOT NULL UNIQUE,
    event_type VARCHAR(64) NOT NULL,
    payload_hash VARCHAR(64) NOT NULL,
    processed_at TIMESTAMP NOT NULL
);
