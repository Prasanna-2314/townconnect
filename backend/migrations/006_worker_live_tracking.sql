-- 006_worker_live_tracking.sql
-- Safe additive migration for worker live heading and timestamp.

ALTER TABLE bookings ADD COLUMN worker_heading FLOAT;
ALTER TABLE bookings ADD COLUMN worker_location_updated_at TIMESTAMP;
