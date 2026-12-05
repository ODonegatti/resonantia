-- ==============================================================================
-- RESONANTIA — Flyway Migration V1: Schema Oficial PostgreSQL 16
-- Tabelas: tracks, analysis_jobs, beatmaps (JSONB), runs (leaderboard indexado)
-- ==============================================================================

CREATE TABLE tracks (
    sha256            CHAR(64)         PRIMARY KEY,
    title             VARCHAR(160)     NOT NULL,
    artist            VARCHAR(160)     NOT NULL,
    original_filename VARCHAR(255)     NOT NULL,
    content_type      VARCHAR(100)     NOT NULL,
    size_bytes        BIGINT           NOT NULL,
    duration_sec      DOUBLE PRECISION NULL,
    sample_rate_hz    INTEGER          NULL,
    storage_path      VARCHAR(512)     NOT NULL,
    created_at        TIMESTAMPTZ      NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_tracks_sha256_hex
        CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    CONSTRAINT chk_tracks_title_not_blank
        CHECK (char_length(btrim(title)) >= 1),
    CONSTRAINT chk_tracks_artist_not_blank
        CHECK (char_length(btrim(artist)) >= 1),
    CONSTRAINT chk_tracks_filename_not_blank
        CHECK (char_length(btrim(original_filename)) >= 1),
    CONSTRAINT chk_tracks_content_type_not_blank
        CHECK (char_length(btrim(content_type)) >= 1),
    CONSTRAINT chk_tracks_size_bytes_positive
        CHECK (size_bytes > 0),
    CONSTRAINT chk_tracks_duration_range
        CHECK (duration_sec IS NULL OR (duration_sec > 0.0 AND duration_sec <= 3600.0)),
    CONSTRAINT chk_tracks_sample_rate_range
        CHECK (sample_rate_hz IS NULL OR (sample_rate_hz >= 8000 AND sample_rate_hz <= 192000)),
    CONSTRAINT chk_tracks_storage_path_relative
        CHECK (
            char_length(btrim(storage_path)) >= 1
            AND left(storage_path, 1) <> '/'
            AND left(storage_path, 1) <> '\'
            AND storage_path !~ '(^|[\\/])\.\.([\\/]|$)'
        )
);

CREATE INDEX idx_tracks_created_at
    ON tracks (created_at DESC);

COMMENT ON TABLE tracks IS 'Metadados de faixas de áudio deduplicadas por SHA-256.';


CREATE TABLE analysis_jobs (
    id                UUID         PRIMARY KEY DEFAULT gen_random_uuid(),
    track_sha256      CHAR(64)     NOT NULL REFERENCES tracks (sha256) ON DELETE CASCADE,
    status            VARCHAR(16)  NOT NULL DEFAULT 'QUEUED',
    attempt_count     INTEGER      NOT NULL DEFAULT 0,
    worker_id         VARCHAR(128) NULL,
    stream_message_id VARCHAR(64)  NULL,
    error_code        VARCHAR(64)  NULL,
    error_message     TEXT         NULL,
    processing_ms     INTEGER      NULL,
    created_at        TIMESTAMPTZ  NOT NULL DEFAULT NOW(),
    started_at        TIMESTAMPTZ  NULL,
    finished_at       TIMESTAMPTZ  NULL,

    CONSTRAINT chk_analysis_jobs_status
        CHECK (status IN ('QUEUED', 'PROCESSING', 'COMPLETED', 'FAILED')),
    CONSTRAINT chk_analysis_jobs_attempt_count
        CHECK (attempt_count >= 0),
    CONSTRAINT chk_analysis_jobs_processing_ms
        CHECK (processing_ms IS NULL OR processing_ms >= 0)
);

CREATE INDEX idx_analysis_jobs_track_status
    ON analysis_jobs (track_sha256, status);

CREATE INDEX idx_analysis_jobs_track_created_at
    ON analysis_jobs (track_sha256, created_at DESC);

COMMENT ON TABLE analysis_jobs IS 'Ciclo de vida dos jobs assíncronos de análise musical processados pelo pool de workers.';


CREATE TABLE beatmaps (
    track_sha256   CHAR(64)      PRIMARY KEY REFERENCES tracks (sha256) ON DELETE CASCADE,
    schema_version VARCHAR(16)   NOT NULL,
    model_version  VARCHAR(64)   NOT NULL,
    model_sha256   CHAR(64)      NOT NULL,
    seed           BIGINT        NOT NULL,
    bpm            NUMERIC(6, 2) NOT NULL,
    chart_json     JSONB         NOT NULL,
    generated_at   TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_beatmaps_schema_version_not_blank
        CHECK (char_length(btrim(schema_version)) >= 1),
    CONSTRAINT chk_beatmaps_model_version_not_blank
        CHECK (char_length(btrim(model_version)) >= 1),
    CONSTRAINT chk_beatmaps_model_sha256_hex
        CHECK (model_sha256 ~ '^[0-9a-f]{64}$'),
    CONSTRAINT chk_beatmaps_seed_non_negative
        CHECK (seed >= 0),
    CONSTRAINT chk_beatmaps_bpm_range
        CHECK (bpm >= 30.00 AND bpm <= 300.00),
    CONSTRAINT chk_beatmaps_chart_json_object
        CHECK (jsonb_typeof(chart_json) = 'object')
);

COMMENT ON TABLE beatmaps IS 'EncounterChart JSON v1 determinístico gerado pela ResonantiaTCN, indexado por SHA-256 da faixa.';


CREATE TABLE runs (
    id             UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
    track_sha256   CHAR(64)      NOT NULL REFERENCES tracks (sha256) ON DELETE CASCADE,
    player_tag     VARCHAR(32)   NOT NULL,
    score          INTEGER       NOT NULL,
    accuracy       NUMERIC(5, 2) NOT NULL,
    max_combo      INTEGER       NOT NULL DEFAULT 0,
    perfect_count  INTEGER       NOT NULL DEFAULT 0,
    great_count    INTEGER       NOT NULL DEFAULT 0,
    off_beat_count INTEGER       NOT NULL DEFAULT 0,
    telemetry_json JSONB         NULL,
    created_at     TIMESTAMPTZ   NOT NULL DEFAULT NOW(),

    CONSTRAINT chk_runs_player_tag_not_blank
        CHECK (char_length(btrim(player_tag)) >= 1),
    CONSTRAINT chk_runs_score_non_negative
        CHECK (score >= 0),
    CONSTRAINT chk_runs_accuracy_range
        CHECK (accuracy >= 0.00 AND accuracy <= 100.00),
    CONSTRAINT chk_runs_max_combo_non_negative
        CHECK (max_combo >= 0),
    CONSTRAINT chk_runs_perfect_count_non_negative
        CHECK (perfect_count >= 0),
    CONSTRAINT chk_runs_great_count_non_negative
        CHECK (great_count >= 0),
    CONSTRAINT chk_runs_off_beat_count_non_negative
        CHECK (off_beat_count >= 0),
    CONSTRAINT chk_runs_telemetry_json_object
        CHECK (telemetry_json IS NULL OR jsonb_typeof(telemetry_json) = 'object')
);

CREATE INDEX idx_runs_leaderboard
    ON runs (track_sha256, score DESC, created_at ASC);

COMMENT ON TABLE runs IS 'Partidas registradas por faixa para rankings determinísticos paginados (zero N+1).';
