-- ==============================================================================
-- RESONANTIA — Flyway Migration V3: Índices de Busca do Catálogo de Músicas
-- ==============================================================================

-- Acelera busca case-insensitive por título e artista em GET /api/tracks?q=...
-- (text_pattern_ops suporta prefixos e padrões LIKE sem exigir extensões externas).
CREATE INDEX idx_tracks_title_lower
    ON tracks (LOWER(title) text_pattern_ops);

CREATE INDEX idx_tracks_artist_lower
    ON tracks (LOWER(artist) text_pattern_ops);
