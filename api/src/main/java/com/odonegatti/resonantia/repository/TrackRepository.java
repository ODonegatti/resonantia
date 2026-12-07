package com.odonegatti.resonantia.repository;

import com.odonegatti.resonantia.model.AdminTrackModerationRow;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackCatalogRow;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.model.TrackSourceType;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

import java.util.List;
import java.util.Optional;

@Repository
public class TrackRepository {

    private static final String SQL_FIND_BY_SHA256 = """
            SELECT sha256, title, artist, original_filename, content_type,
                   size_bytes, duration_sec, sample_rate_hz, storage_path, created_at,
                   moderation_status, source_type, source_url, reviewed_at, rejection_reason
            FROM tracks
            WHERE sha256 = CAST(:sha256 AS CHAR(64))
            """;

    private static final String SQL_EXISTS_BY_SHA256 = """
            SELECT EXISTS(SELECT 1 FROM tracks WHERE sha256 = CAST(:sha256 AS CHAR(64)))
            """;

    private static final String SQL_IS_APPROVED_BY_SHA256 = """
            SELECT EXISTS(
                SELECT 1 FROM tracks
                WHERE sha256 = CAST(:sha256 AS CHAR(64))
                  AND moderation_status = 'APPROVED'
            )
            """;

    private static final String SQL_COUNT_PENDING_REVIEW = """
            SELECT COUNT(*)
            FROM tracks
            WHERE moderation_status = 'PENDING_REVIEW'
            """;

    private static final String SQL_INSERT_IF_ABSENT = """
            INSERT INTO tracks (
                sha256, title, artist, original_filename, content_type,
                size_bytes, duration_sec, sample_rate_hz, storage_path,
                moderation_status, source_type, source_url, reviewed_at, rejection_reason
            )
            VALUES (
                :sha256, :title, :artist, :originalFilename, :contentType,
                :sizeBytes, :durationSec, :sampleRateHz, :storagePath,
                :moderationStatus, :sourceType, :sourceUrl, :reviewedAt, :rejectionReason
            )
            ON CONFLICT (sha256) DO NOTHING
            """;

    private static final String SQL_COUNT_CATALOG_ALL = """
            SELECT COUNT(*)
            FROM tracks t
            INNER JOIN beatmaps b ON b.track_sha256 = t.sha256
            WHERE t.moderation_status = 'APPROVED'
            """;

    private static final String SQL_COUNT_CATALOG_FILTERED = """
            SELECT COUNT(*)
            FROM tracks t
            INNER JOIN beatmaps b ON b.track_sha256 = t.sha256
            WHERE t.moderation_status = 'APPROVED'
              AND (LOWER(t.title) LIKE :pattern ESCAPE '\\'
                   OR LOWER(t.artist) LIKE :pattern ESCAPE '\\')
            """;

    private static final String SQL_FIND_CATALOG_PAGE_ALL = """
            WITH page_tracks AS (
                SELECT t.sha256,
                       t.title,
                       t.artist,
                       t.original_filename,
                       t.content_type,
                       t.size_bytes,
                       COALESCE(
                           t.duration_sec,
                           NULLIF(b.chart_json->'track'->>'duration_sec', '')::DOUBLE PRECISION
                       ) AS duration_sec,
                       b.bpm,
                       t.created_at
                FROM tracks t
                INNER JOIN beatmaps b ON b.track_sha256 = t.sha256
                WHERE t.moderation_status = 'APPROVED'
                ORDER BY t.created_at DESC, t.sha256 ASC
                LIMIT :limit OFFSET :offset
            )
            SELECT pt.sha256,
                   pt.title,
                   pt.artist,
                   pt.original_filename,
                   pt.content_type,
                   pt.size_bytes,
                   pt.duration_sec,
                   pt.bpm,
                   COALESCE(rs.players_count, 0) AS players_count,
                   rs.top_score,
                   pt.created_at
            FROM page_tracks pt
            LEFT JOIN LATERAL (
                SELECT COUNT(DISTINCT r.player_tag)::INTEGER AS players_count,
                       MAX(r.score) AS top_score
                FROM runs r
                WHERE r.track_sha256 = pt.sha256
            ) rs ON TRUE
            ORDER BY pt.created_at DESC, pt.sha256 ASC
            """;

    private static final String SQL_FIND_CATALOG_PAGE_FILTERED = """
            WITH page_tracks AS (
                SELECT t.sha256,
                       t.title,
                       t.artist,
                       t.original_filename,
                       t.content_type,
                       t.size_bytes,
                       COALESCE(
                           t.duration_sec,
                           NULLIF(b.chart_json->'track'->>'duration_sec', '')::DOUBLE PRECISION
                       ) AS duration_sec,
                       b.bpm,
                       t.created_at
                FROM tracks t
                INNER JOIN beatmaps b ON b.track_sha256 = t.sha256
                WHERE t.moderation_status = 'APPROVED'
                  AND (LOWER(t.title) LIKE :pattern ESCAPE '\\'
                       OR LOWER(t.artist) LIKE :pattern ESCAPE '\\')
                ORDER BY t.created_at DESC, t.sha256 ASC
                LIMIT :limit OFFSET :offset
            )
            SELECT pt.sha256,
                   pt.title,
                   pt.artist,
                   pt.original_filename,
                   pt.content_type,
                   pt.size_bytes,
                   pt.duration_sec,
                   pt.bpm,
                   COALESCE(rs.players_count, 0) AS players_count,
                   rs.top_score,
                   pt.created_at
            FROM page_tracks pt
            LEFT JOIN LATERAL (
                SELECT COUNT(DISTINCT r.player_tag)::INTEGER AS players_count,
                       MAX(r.score) AS top_score
                FROM runs r
                WHERE r.track_sha256 = pt.sha256
            ) rs ON TRUE
            ORDER BY pt.created_at DESC, pt.sha256 ASC
            """;

    private static final String SQL_COUNT_MODERATION_BY_STATUS = """
            SELECT COUNT(*)
            FROM tracks
            WHERE moderation_status = :status
            """;

    private static final String SQL_FIND_MODERATION_PAGE = """
            SELECT t.sha256,
                   t.title,
                   t.artist,
                   t.source_type,
                   t.source_url,
                   t.moderation_status,
                   COALESCE(
                       t.duration_sec,
                       NULLIF(b.chart_json->'track'->>'duration_sec', '')::DOUBLE PRECISION
                   ) AS duration_sec,
                   b.bpm,
                   (b.track_sha256 IS NOT NULL) AS has_chart,
                   t.size_bytes,
                   t.created_at,
                   t.reviewed_at,
                   t.rejection_reason
            FROM tracks t
            LEFT JOIN beatmaps b ON b.track_sha256 = t.sha256
            WHERE t.moderation_status = :status
            ORDER BY t.created_at DESC, t.sha256 ASC
            LIMIT :limit OFFSET :offset
            """;

    private static final String SQL_APPROVE_TRACK = """
            UPDATE tracks
            SET moderation_status = 'APPROVED',
                reviewed_at = NOW(),
                rejection_reason = NULL
            WHERE sha256 = CAST(:sha256 AS CHAR(64))
            """;

    private static final String SQL_REJECT_TRACK = """
            UPDATE tracks
            SET moderation_status = 'REJECTED',
                reviewed_at = NOW(),
                rejection_reason = :reason
            WHERE sha256 = CAST(:sha256 AS CHAR(64))
            """;

    private static final RowMapper<TrackEntity> ROW_MAPPER = (rs, rowNum) -> new TrackEntity(
            rs.getString("sha256"),
            rs.getString("title"),
            rs.getString("artist"),
            rs.getString("original_filename"),
            rs.getString("content_type"),
            rs.getLong("size_bytes"),
            JdbcMappingUtils.getNullableDouble(rs, "duration_sec"),
            JdbcMappingUtils.getNullableInt(rs, "sample_rate_hz"),
            rs.getString("storage_path"),
            JdbcMappingUtils.getInstant(rs, "created_at"),
            ModerationStatus.valueOf(rs.getString("moderation_status")),
            TrackSourceType.valueOf(rs.getString("source_type")),
            rs.getString("source_url"),
            JdbcMappingUtils.getInstant(rs, "reviewed_at"),
            rs.getString("rejection_reason")
    );

    private static final RowMapper<TrackCatalogRow> CATALOG_ROW_MAPPER = (rs, rowNum) -> new TrackCatalogRow(
            rs.getString("sha256"),
            rs.getString("title"),
            rs.getString("artist"),
            rs.getString("original_filename"),
            rs.getString("content_type"),
            rs.getLong("size_bytes"),
            JdbcMappingUtils.getNullableDouble(rs, "duration_sec"),
            rs.getBigDecimal("bpm"),
            rs.getInt("players_count"),
            JdbcMappingUtils.getNullableInt(rs, "top_score"),
            JdbcMappingUtils.getInstant(rs, "created_at")
    );

    private static final RowMapper<AdminTrackModerationRow> MODERATION_ROW_MAPPER = (rs, rowNum) -> new AdminTrackModerationRow(
            rs.getString("sha256"),
            rs.getString("title"),
            rs.getString("artist"),
            TrackSourceType.valueOf(rs.getString("source_type")),
            rs.getString("source_url"),
            ModerationStatus.valueOf(rs.getString("moderation_status")),
            JdbcMappingUtils.getNullableDouble(rs, "duration_sec"),
            rs.getBigDecimal("bpm"),
            rs.getBoolean("has_chart"),
            rs.getLong("size_bytes"),
            JdbcMappingUtils.getInstant(rs, "created_at"),
            JdbcMappingUtils.getInstant(rs, "reviewed_at"),
            rs.getString("rejection_reason")
    );

    private final JdbcClient jdbcClient;

    public TrackRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public Optional<TrackEntity> findBySha256(String sha256) {
        return jdbcClient.sql(SQL_FIND_BY_SHA256)
                .param("sha256", sha256)
                .query(ROW_MAPPER)
                .optional();
    }

    public boolean existsBySha256(String sha256) {
        Boolean exists = jdbcClient.sql(SQL_EXISTS_BY_SHA256)
                .param("sha256", sha256)
                .query(Boolean.class)
                .single();
        return Boolean.TRUE.equals(exists);
    }

    public boolean isApprovedBySha256(String sha256) {
        Boolean approved = jdbcClient.sql(SQL_IS_APPROVED_BY_SHA256)
                .param("sha256", sha256)
                .query(Boolean.class)
                .single();
        return Boolean.TRUE.equals(approved);
    }

    public long countPendingReview() {
        Long count = jdbcClient.sql(SQL_COUNT_PENDING_REVIEW)
                .query(Long.class)
                .single();
        return count != null ? count : 0L;
    }

    public int insertIfAbsent(TrackEntity track) {
        ModerationStatus status = track.moderationStatus() != null ? track.moderationStatus() : ModerationStatus.APPROVED;
        TrackSourceType source = track.sourceType() != null ? track.sourceType() : TrackSourceType.UPLOAD;
        return jdbcClient.sql(SQL_INSERT_IF_ABSENT)
                .param("sha256", track.sha256())
                .param("title", track.title())
                .param("artist", track.artist())
                .param("originalFilename", track.originalFilename())
                .param("contentType", track.contentType())
                .param("sizeBytes", track.sizeBytes())
                .param("durationSec", track.durationSec())
                .param("sampleRateHz", track.sampleRateHz())
                .param("storagePath", track.storagePath())
                .param("moderationStatus", status.name())
                .param("sourceType", source.name())
                .param("sourceUrl", track.sourceUrl())
                .param("reviewedAt", track.reviewedAt() != null ? java.sql.Timestamp.from(track.reviewedAt()) : null)
                .param("rejectionReason", track.rejectionReason())
                .update();
    }

    public long countCatalogTracks(String likePattern) {
        Long count;
        if (likePattern == null || likePattern.isBlank()) {
            count = jdbcClient.sql(SQL_COUNT_CATALOG_ALL)
                    .query(Long.class)
                    .single();
        } else {
            count = jdbcClient.sql(SQL_COUNT_CATALOG_FILTERED)
                    .param("pattern", likePattern)
                    .query(Long.class)
                    .single();
        }
        return count != null ? count : 0L;
    }

    public List<TrackCatalogRow> findCatalogPage(String likePattern, int limit, int offset) {
        if (likePattern == null || likePattern.isBlank()) {
            return jdbcClient.sql(SQL_FIND_CATALOG_PAGE_ALL)
                    .param("limit", limit)
                    .param("offset", offset)
                    .query(CATALOG_ROW_MAPPER)
                    .list();
        }
        return jdbcClient.sql(SQL_FIND_CATALOG_PAGE_FILTERED)
                .param("pattern", likePattern)
                .param("limit", limit)
                .param("offset", offset)
                .query(CATALOG_ROW_MAPPER)
                .list();
    }

    public long countModerationTracks(ModerationStatus status) {
        Long count = jdbcClient.sql(SQL_COUNT_MODERATION_BY_STATUS)
                .param("status", status.name())
                .query(Long.class)
                .single();
        return count != null ? count : 0L;
    }

    public List<AdminTrackModerationRow> findModerationPage(ModerationStatus status, int limit, int offset) {
        return jdbcClient.sql(SQL_FIND_MODERATION_PAGE)
                .param("status", status.name())
                .param("limit", limit)
                .param("offset", offset)
                .query(MODERATION_ROW_MAPPER)
                .list();
    }

    public int approveTrack(String sha256) {
        return jdbcClient.sql(SQL_APPROVE_TRACK)
                .param("sha256", sha256)
                .update();
    }

    public int rejectTrack(String sha256, String reason) {
        String safeReason = (reason == null || reason.isBlank()) ? "Rejected by administrator" : reason.trim();
        if (safeReason.length() > 255) {
            safeReason = safeReason.substring(0, 255);
        }
        return jdbcClient.sql(SQL_REJECT_TRACK)
                .param("sha256", sha256)
                .param("reason", safeReason)
                .update();
    }
}
