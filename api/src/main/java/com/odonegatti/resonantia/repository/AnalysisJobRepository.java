package com.odonegatti.resonantia.repository;

import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

import java.util.Optional;
import java.util.UUID;

@Repository
public class AnalysisJobRepository {

    private static final String BASE_SELECT = """
            SELECT id, track_sha256, status, attempt_count, worker_id,
                   stream_message_id, error_code, error_message, processing_ms,
                   created_at, started_at, finished_at
            FROM analysis_jobs
            """;

    private static final String SQL_FIND_BY_ID = BASE_SELECT + """
            WHERE id = :id
            """;

    private static final String SQL_FIND_ACTIVE_BY_TRACK = BASE_SELECT + """
            WHERE track_sha256 = CAST(:sha256 AS CHAR(64))
              AND status IN ('QUEUED', 'PROCESSING')
            ORDER BY created_at DESC
            LIMIT 1
            """;

    private static final String SQL_FIND_LATEST_BY_TRACK = BASE_SELECT + """
            WHERE track_sha256 = CAST(:sha256 AS CHAR(64))
            ORDER BY created_at DESC
            LIMIT 1
            """;

    private static final String SQL_INSERT_QUEUED = """
            INSERT INTO analysis_jobs (id, track_sha256, status)
            VALUES (:id, :sha256, 'QUEUED')
            RETURNING id, track_sha256, status, attempt_count, worker_id,
                      stream_message_id, error_code, error_message, processing_ms,
                      created_at, started_at, finished_at
            """;

    private static final String SQL_UPDATE_STREAM_MESSAGE_ID = """
            UPDATE analysis_jobs
            SET stream_message_id = COALESCE(stream_message_id, :streamMessageId)
            WHERE id = :id
            """;

    private static final String SQL_MARK_FAILED = """
            UPDATE analysis_jobs
            SET status = 'FAILED',
                error_code = :errorCode,
                error_message = :errorMessage,
                finished_at = NOW()
            WHERE id = :id
              AND status <> 'COMPLETED'
            """;

    private static final RowMapper<AnalysisJobEntity> ROW_MAPPER = (rs, rowNum) -> new AnalysisJobEntity(
            JdbcMappingUtils.getUuid(rs, "id"),
            rs.getString("track_sha256"),
            AnalysisJobStatus.fromString(rs.getString("status")),
            rs.getInt("attempt_count"),
            rs.getString("worker_id"),
            rs.getString("stream_message_id"),
            rs.getString("error_code"),
            rs.getString("error_message"),
            JdbcMappingUtils.getNullableInt(rs, "processing_ms"),
            JdbcMappingUtils.getInstant(rs, "created_at"),
            JdbcMappingUtils.getInstant(rs, "started_at"),
            JdbcMappingUtils.getInstant(rs, "finished_at")
    );

    private final JdbcClient jdbcClient;

    public AnalysisJobRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public Optional<AnalysisJobEntity> findById(UUID jobId) {
        return jdbcClient.sql(SQL_FIND_BY_ID)
                .param("id", jobId)
                .query(ROW_MAPPER)
                .optional();
    }

    public Optional<AnalysisJobEntity> findActiveByTrackSha256(String trackSha256) {
        return jdbcClient.sql(SQL_FIND_ACTIVE_BY_TRACK)
                .param("sha256", trackSha256)
                .query(ROW_MAPPER)
                .optional();
    }

    public Optional<AnalysisJobEntity> findLatestByTrackSha256(String trackSha256) {
        return jdbcClient.sql(SQL_FIND_LATEST_BY_TRACK)
                .param("sha256", trackSha256)
                .query(ROW_MAPPER)
                .optional();
    }

    public AnalysisJobEntity insertQueued(UUID jobId, String trackSha256) {
        return jdbcClient.sql(SQL_INSERT_QUEUED)
                .param("id", jobId)
                .param("sha256", trackSha256)
                .query(ROW_MAPPER)
                .single();
    }

    public int updateStreamMessageId(UUID jobId, String streamMessageId) {
        String safeId = streamMessageId != null && streamMessageId.length() > 64
                ? streamMessageId.substring(0, 64)
                : streamMessageId;
        return jdbcClient.sql(SQL_UPDATE_STREAM_MESSAGE_ID)
                .param("id", jobId)
                .param("streamMessageId", safeId)
                .update();
    }

    public int markFailed(UUID jobId, String errorCode, String errorMessage) {
        String safeCode = (errorCode == null || errorCode.isBlank()) ? "API_ERROR" : errorCode.trim();
        if (safeCode.length() > 64) {
            safeCode = safeCode.substring(0, 64);
        }
        String safeMessage = (errorMessage == null || errorMessage.isBlank())
                ? "Job failed during ingestion"
                : errorMessage.trim();
        if (safeMessage.length() > 4000) {
            safeMessage = safeMessage.substring(0, 4000);
        }
        return jdbcClient.sql(SQL_MARK_FAILED)
                .param("id", jobId)
                .param("errorCode", safeCode)
                .param("errorMessage", safeMessage)
                .update();
    }
}
