-- Migration 002: Add verification channel columns and standardize sessions.refresh_token_hash

ALTER TABLE users ADD COLUMN preferred_verification_channel VARCHAR(16) NOT NULL DEFAULT 'email';
ALTER TABLE otps ADD COLUMN channel VARCHAR(16) NOT NULL DEFAULT 'email';
ALTER TABLE sessions RENAME COLUMN token_hash TO refresh_token_hash;
