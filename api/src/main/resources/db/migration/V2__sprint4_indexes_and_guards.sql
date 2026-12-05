-- ==============================================================================
-- RESONANTIA — Flyway Migration V2: Guarda de Job Ativo & Índice de Leaderboard
-- ==============================================================================

-- Impede condição de corrida criando múltiplos jobs ativos (QUEUED/PROCESSING)
-- para o mesmo track_sha256, mantendo permitido reprocessamento após FAILED.
CREATE UNIQUE INDEX uq_analysis_jobs_active_track
    ON analysis_jobs (track_sha256)
    WHERE status IN ('QUEUED', 'PROCESSING');

-- Permite Index Scan puro para warmup do leaderboard via DISTINCT ON (player_tag)
-- ordenado pela maior pontuação (e menor created_at em empate) por faixa.
CREATE INDEX idx_runs_track_player_best
    ON runs (track_sha256, player_tag, score DESC, created_at ASC);
