-- 005_work_location.sql
-- Safe additive migration for job work location fields & locality privacy.

ALTER TABLE bookings ADD COLUMN work_lat FLOAT;
ALTER TABLE bookings ADD COLUMN work_lng FLOAT;
ALTER TABLE bookings ADD COLUMN work_address VARCHAR(255);
ALTER TABLE bookings ADD COLUMN work_landmark VARCHAR(255);
ALTER TABLE bookings ADD COLUMN work_locality VARCHAR(120);
ALTER TABLE bookings ADD COLUMN work_location_updated_at TIMESTAMP;

UPDATE bookings
SET
    work_lat = COALESCE(work_lat, customer_lat),
    work_lng = COALESCE(work_lng, customer_lng),
    work_address = COALESCE(work_address, service_address)
WHERE work_lat IS NULL OR work_lng IS NULL OR work_address IS NULL;
