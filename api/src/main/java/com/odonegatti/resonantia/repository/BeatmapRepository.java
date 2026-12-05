package com.odonegatti.resonantia.repository;

import com.odonegatti.resonantia.model.BeatmapEntity;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

import java.util.Optional;

@Repository
public class BeatmapRepository {

    private static final String SQL_FIND_BY_TRACK = """
            SELECT track_sha256, schema_version, model_version, model_sha256,
                   seed, bpm, chart_json::text AS chart_json, generated_at
            FROM beatmaps
            WHERE track_sha256 = CAST(:sha256 AS CHAR(64))
            """;

    private static final String SQL_FIND_CHART_JSON = """
            SELECT chart_json::text
            FROM beatmaps
            WHERE track_sha256 = CAST(:sha256 AS CHAR(64))
            """;

    private static final String SQL_EXISTS_BY_TRACK = """
            SELECT EXISTS(SELECT 1 FROM beatmaps WHERE track_sha256 = CAST(:sha256 AS CHAR(64)))
            """;

    private static final RowMapper<BeatmapEntity> ROW_MAPPER = (rs, rowNum) -> new BeatmapEntity(
            rs.getString("track_sha256"),
            rs.getString("schema_version"),
            rs.getString("model_version"),
            rs.getString("model_sha256"),
            rs.getLong("seed"),
            rs.getBigDecimal("bpm"),
            rs.getString("chart_json"),
            JdbcMappingUtils.getInstant(rs, "generated_at")
    );

    private final JdbcClient jdbcClient;

    public BeatmapRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public Optional<BeatmapEntity> findByTrackSha256(String trackSha256) {
        return jdbcClient.sql(SQL_FIND_BY_TRACK)
                .param("sha256", trackSha256)
                .query(ROW_MAPPER)
                .optional();
    }

    public Optional<String> findChartJsonByTrackSha256(String trackSha256) {
        return jdbcClient.sql(SQL_FIND_CHART_JSON)
                .param("sha256", trackSha256)
                .query(String.class)
                .optional();
    }

    public boolean existsByTrackSha256(String trackSha256) {
        Boolean exists = jdbcClient.sql(SQL_EXISTS_BY_TRACK)
                .param("sha256", trackSha256)
                .query(Boolean.class)
                .single();
        return Boolean.TRUE.equals(exists);
    }
}
