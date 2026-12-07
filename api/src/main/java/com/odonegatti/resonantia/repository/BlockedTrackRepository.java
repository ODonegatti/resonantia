package com.odonegatti.resonantia.repository;

import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

@Repository
public class BlockedTrackRepository {

    private static final String SQL_EXISTS_SHA256 = """
            SELECT EXISTS(
                SELECT 1
                FROM blocked_track_hashes
                WHERE sha256 = CAST(:sha256 AS CHAR(64))
            )
            """;

    private static final String SQL_EXISTS_MEDIA_KEY = """
            SELECT EXISTS(
                SELECT 1
                FROM blocked_track_hashes
                WHERE external_media_key = :mediaKey
            )
            """;

    private static final String SQL_UPSERT_BLOCK = """
            INSERT INTO blocked_track_hashes (sha256, external_media_key, reason)
            VALUES (:sha256, :mediaKey, :reason)
            ON CONFLICT (sha256) DO UPDATE SET
                external_media_key = COALESCE(EXCLUDED.external_media_key, blocked_track_hashes.external_media_key),
                reason = EXCLUDED.reason,
                blocked_at = NOW()
            """;

    private final JdbcClient jdbcClient;

    public BlockedTrackRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public boolean isSha256Blocked(String sha256) {
        Boolean exists = jdbcClient.sql(SQL_EXISTS_SHA256)
                .param("sha256", sha256)
                .query(Boolean.class)
                .single();
        return Boolean.TRUE.equals(exists);
    }

    public boolean isExternalMediaKeyBlocked(String mediaKey) {
        if (mediaKey == null || mediaKey.isBlank()) {
            return false;
        }
        Boolean exists = jdbcClient.sql(SQL_EXISTS_MEDIA_KEY)
                .param("mediaKey", mediaKey.trim())
                .query(Boolean.class)
                .single();
        return Boolean.TRUE.equals(exists);
    }

    public void blockTrack(String sha256, String externalMediaKey, String reason) {
        String safeReason = (reason == null || reason.isBlank()) ? "Rejected by moderator" : reason.trim();
        if (safeReason.length() > 255) {
            safeReason = safeReason.substring(0, 255);
        }
        String safeMediaKey = (externalMediaKey == null || externalMediaKey.isBlank()) ? null : externalMediaKey.trim();
        jdbcClient.sql(SQL_UPSERT_BLOCK)
                .param("sha256", sha256)
                .param("mediaKey", safeMediaKey)
                .param("reason", safeReason)
                .update();
    }
}
