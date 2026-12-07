-- ==============================================================================
-- RESONANTIA — Flyway Migration V4: Moderação do Setlist, Blocklist & Imports Assíncronos
-- ==============================================================================

ALTER TABLE tracks
    ADD COLUMN moderation_status VARCHAR(24) NOT NULL DEFAULT 'APPROVED',
    ADD COLUMN source_type       VARCHAR(24) NOT NULL DEFAULT 'UPLOAD',
    ADD COLUMN source_url        VARCHAR(512) NULL,
    ADD COLUMN reviewed_at       TIMESTAMPTZ  NULL,
    ADD COLUMN rejection_reason  VARCHAR(255) NULL;

ALTER TABLE tracks
    ADD CONSTRAINT chk_tracks_moderation_status
        CHECK (moderation_status IN ('APPROVED', 'PENDING_REVIEW', 'REJECTED')),
    ADD CONSTRAINT chk_tracks_source_type
        CHECK (source_type IN ('DEMO_CC0', 'UPLOAD', 'ADMIN_UPLOAD', 'ADMIN_TIKTOK', 'COMMUNITY_UPLOAD', 'COMMUNITY_TIKTOK'));

CREATE INDEX idx_tracks_moderation_created
    ON tracks (moderation_status, created_at DESC);

CREATE TABLE blocked_track_hashes (
    sha256             CHAR(64)     PRIMARY KEY,
    external_media_key VARCHAR(128) NULL,
    reason             VARCHAR(255) NOT NULL,
    blocked_at         TIMESTAMPTZ  NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_blocked_tracks_sha256_hex
        CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    CONSTRAINT chk_blocked_tracks_reason_not_blank
        CHECK (char_length(btrim(reason)) >= 1)
);

CREATE INDEX idx_blocked_external_media_key
    ON blocked_track_hashes (external_media_key)
    WHERE external_media_key IS NOT NULL;

CREATE TABLE media_imports (
    id                  UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    source_type         VARCHAR(24)  NOT NULL,
    source_url          VARCHAR(512) NOT NULL,
    canonical_media_key VARCHAR(128) NULL,
    requested_title     VARCHAR(160) NULL,
    requested_artist    VARCHAR(160) NULL,
    submitted_by_admin  BOOLEAN      NOT NULL DEFAULT FALSE,
    status              VARCHAR(24)  NOT NULL DEFAULT 'FETCHING',
    track_sha256        CHAR(64)     NULL REFERENCES tracks (sha256) ON DELETE SET NULL,
    analysis_job_id     UUID         NULL REFERENCES analysis_jobs (id) ON DELETE SET NULL,
    error_code          VARCHAR(64)  NULL,
    error_message       TEXT         NULL,
    created_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    updated_at          TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    finished_at         TIMESTAMPTZ  NULL,

    CONSTRAINT chk_media_imports_source_type
        CHECK (source_type IN ('TIKTOK')),
    CONSTRAINT chk_media_imports_status
        CHECK (status IN ('FETCHING', 'QUEUED', 'COMPLETED', 'FAILED'))
);

CREATE INDEX idx_media_imports_canonical_status
    ON media_imports (canonical_media_key, status)
    WHERE canonical_media_key IS NOT NULL;
