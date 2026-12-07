package com.odonegatti.resonantia.repository;

import com.odonegatti.resonantia.model.MediaImportEntity;
import com.odonegatti.resonantia.model.MediaImportStatus;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

import java.sql.Types;
import java.util.Optional;
import java.util.UUID;

@Repository
public class MediaImportRepository {

    private static final String COLUMNS = """
            id, source_type, source_url, canonical_media_key,
            requested_title, requested_artist, submitted_by_admin, status,
            track_sha256, analysis_job_id, error_code, error_message,
            created_at, updated_at, finished_at
            """;

    private static final String SQL_INSERT_FETCHING = """
            INSERT INTO media_imports (
                id, source_type, source_url, canonical_media_key,
                requested_title, requested_artist, submitted_by_admin, status
            )
            VALUES (
                :id, :sourceType, :sourceUrl, :canonicalMediaKey,
                :requestedTitle, :requestedArtist, :submittedByAdmin, 'FETCHING'
            )
            RETURNING """ + COLUMNS;

    private static final String SQL_FIND_BY_ID = "SELECT " + COLUMNS + """
            FROM media_imports
            WHERE id = :id
            """;

    private static final String SQL_FIND_ACTIVE_BY_KEY = "SELECT " + COLUMNS + """
            FROM media_imports
            WHERE canonical_media_key = :canonicalMediaKey
              AND status IN ('FETCHING', 'QUEUED')
            ORDER BY created_at DESC
            LIMIT 1
            """;

    private static final String SQL_UPDATE_LINKED_JOB = """
            UPDATE media_imports
            SET status = :status,
                track_sha256 = :trackSha256,
                analysis_job_id = :analysisJobId,
                error_code = NULL,
                error_message = NULL,
                updated_at = NOW(),
                finished_at = CASE WHEN :status = 'COMPLETED' THEN NOW() ELSE finished_at END
            WHERE id = :id
            """;

    private static final String SQL_MARK_FAILED = """
            UPDATE media_imports
            SET status = 'FAILED',
                error_code = :errorCode,
                error_message = :errorMessage,
                updated_at = NOW(),
                finished_at = NOW()
            WHERE id = :id
            """;

    static final RowMapper<MediaImportEntity> ROW_MAPPER = (rs, rowNum) -> {
        String rawSha = rs.getString("track_sha256");
        return new MediaImportEntity(
                JdbcMappingUtils.getUuid(rs, "id"),
                rs.getString("source_type"),
                rs.getString("source_url"),
                rs.getString("canonical_media_key"),
                rs.getString("requested_title"),
                rs.getString("requested_artist"),
                rs.getBoolean("submitted_by_admin"),
                MediaImportStatus.fromString(rs.getString("status")),
                rawSha != null ? rawSha.trim() : null,
                JdbcMappingUtils.getUuid(rs, "analysis_job_id"),
                rs.getString("error_code"),
                rs.getString("error_message"),
                JdbcMappingUtils.getInstant(rs, "created_at"),
                JdbcMappingUtils.getInstant(rs, "updated_at"),
                JdbcMappingUtils.getInstant(rs, "finished_at")
        );
    };

    private final JdbcClient jdbcClient;

    public MediaImportRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public MediaImportEntity insertFetching(
            UUID id,
            String sourceType,
            String sourceUrl,
            String canonicalMediaKey,
            String requestedTitle,
            String requestedArtist,
            boolean submittedByAdmin
    ) {
        return jdbcClient.sql(SQL_INSERT_FETCHING)
                .param("id", id)
                .param("sourceType", sourceType)
                .param("sourceUrl", sourceUrl)
                .param("canonicalMediaKey", canonicalMediaKey, Types.VARCHAR)
                .param("requestedTitle", requestedTitle, Types.VARCHAR)
                .param("requestedArtist", requestedArtist, Types.VARCHAR)
                .param("submittedByAdmin", submittedByAdmin)
                .query(ROW_MAPPER)
                .single();
    }

    public Optional<MediaImportEntity> findById(UUID id) {
        return jdbcClient.sql(SQL_FIND_BY_ID)
                .param("id", id)
                .query(ROW_MAPPER)
                .optional();
    }

    public Optional<MediaImportEntity> findActiveByCanonicalMediaKey(String canonicalMediaKey) {
        if (canonicalMediaKey == null || canonicalMediaKey.isBlank()) {
            return Optional.empty();
        }
        return jdbcClient.sql(SQL_FIND_ACTIVE_BY_KEY)
                .param("canonicalMediaKey", canonicalMediaKey.trim())
                .query(ROW_MAPPER)
                .optional();
    }

    public int updateLinkedJob(UUID id, MediaImportStatus status, String trackSha256, UUID analysisJobId) {
        return jdbcClient.sql(SQL_UPDATE_LINKED_JOB)
                .param("id", id)
                .param("status", status.name())
                .param("trackSha256", trackSha256, Types.CHAR)
                .param("analysisJobId", analysisJobId, Types.OTHER)
                .update();
    }

    public int markFailed(UUID id, String errorCode, String errorMessage) {
        return jdbcClient.sql(SQL_MARK_FAILED)
                .param("id", id)
                .param("errorCode", truncate(errorCode, 64), Types.VARCHAR)
                .param("errorMessage", errorMessage, Types.VARCHAR)
                .update();
    }

    private static String truncate(String raw, int maxLen) {
        if (raw == null || raw.isBlank()) {
            return null;
        }
        String trimmed = raw.trim();
        return trimmed.length() <= maxLen ? trimmed : trimmed.substring(0, maxLen);
    }
}
