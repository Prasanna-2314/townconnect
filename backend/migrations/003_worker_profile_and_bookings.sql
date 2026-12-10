-- Migration 003: Extended worker_profiles and bookings table

ALTER TABLE worker_profiles ADD COLUMN bio TEXT NOT NULL DEFAULT '';
ALTER TABLE worker_profiles ADD COLUMN skills VARCHAR(500) NOT NULL DEFAULT '';
ALTER TABLE worker_profiles ADD COLUMN experience_years INTEGER NOT NULL DEFAULT 0;
ALTER TABLE worker_profiles ADD COLUMN service_area VARCHAR(255) NOT NULL DEFAULT '';
ALTER TABLE worker_profiles ADD COLUMN service_radius_km INTEGER NOT NULL DEFAULT 5;
ALTER TABLE worker_profiles ADD COLUMN languages VARCHAR(255) NOT NULL DEFAULT '';
ALTER TABLE worker_profiles ADD COLUMN updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP;

CREATE UNIQUE INDEX IF NOT EXISTS ix_worker_profiles_user_id_unique ON worker_profiles (user_id);

CREATE TABLE IF NOT EXISTS bookings (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    customer_id INTEGER NOT NULL,
    worker_profile_id INTEGER NOT NULL,
    service_type VARCHAR(100) NOT NULL,
    description TEXT NOT NULL,
    preferred_date VARCHAR(64) NOT NULL,
    preferred_time VARCHAR(64) NOT NULL,
    service_address VARCHAR(255) NULL,
    status VARCHAR(32) NOT NULL DEFAULT 'Requested',
    customer_lat FLOAT NULL,
    customer_lng FLOAT NULL,
    worker_lat FLOAT NULL,
    worker_lng FLOAT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    FOREIGN KEY (customer_id) REFERENCES users (id) ON DELETE CASCADE,
    FOREIGN KEY (worker_profile_id) REFERENCES worker_profiles (id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS ix_bookings_customer_id ON bookings (customer_id);
CREATE INDEX IF NOT EXISTS ix_bookings_worker_profile_id ON bookings (worker_profile_id);
CREATE INDEX IF NOT EXISTS ix_bookings_status ON bookings (status);
