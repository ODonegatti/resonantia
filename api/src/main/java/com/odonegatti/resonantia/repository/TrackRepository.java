package com.odonegatti.resonantia.repository;

import com.odonegatti.resonantia.model.TrackEntity;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

import java.util.Optional;

@Repository
public class TrackRepository {

    private static final String SQL_FIND_BY_SHA256 = """
            SELECT sha256, title, artist, original_filename, content_type,
                   size_bytes, duration_sec, sample_rate_hz, storage_path, created_at
            FROM tracks
            WHERE sha256 = CAST(:sha256 AS CHAR(64))
            """;

    private static final String SQL_EXISTS_BY_SHA256 = """
            SELECT EXISTS(SELECT 1 FROM tracks WHERE sha256 = CAST(:sha256 AS CHAR(64)))
            """;

    private static final String SQL_INSERT_IF_ABSENT = """
            INSERT INTO tracks (
                sha256, title, artist, original_filename, content_type,
                size_bytes, duration_sec, sample_rate_hz, storage_path
            )
            VALUES (
                :sha256, :title, :artist, :originalFilename, :contentType,
                :sizeBytes, :durationSec, :sampleRateHz, :storagePath
            )
            ON CONFLICT (sha256) DO NOTHING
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
            JdbcMappingUtils.getInstant(rs, "created_at")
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

    public int insertIfAbsent(TrackEntity track) {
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
                .update();
    }
}
