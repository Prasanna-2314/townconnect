-- 008_app_version.sql
-- Stores remote app release metadata served at GET /api/app-version.

CREATE TABLE IF NOT EXISTS app_version_config (
    id INTEGER PRIMARY KEY,
    latest_version VARCHAR(32) NOT NULL DEFAULT '1.0.0',
    min_required_version VARCHAR(32) NOT NULL DEFAULT '1.0.0',
    apk_url VARCHAR(500) NOT NULL DEFAULT '',
    release_notes TEXT NOT NULL DEFAULT '',
    updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
);

INSERT OR IGNORE INTO app_version_config (
    id,
    latest_version,
    min_required_version,
    apk_url,
    release_notes
) VALUES (
    1,
    '1.0.0',
    '1.0.0',
    '',
    ''
);
