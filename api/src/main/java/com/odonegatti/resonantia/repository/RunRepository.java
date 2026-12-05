package com.odonegatti.resonantia.repository;

import com.odonegatti.resonantia.model.PlayerBestRun;
import com.odonegatti.resonantia.model.RunEntity;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

import java.util.List;

@Repository
public class RunRepository {

    private static final String SQL_INSERT = """
            INSERT INTO runs (
                id, track_sha256, player_tag, score, accuracy,
                max_combo, perfect_count, great_count, off_beat_count, telemetry_json
            )
            VALUES (
                :id, :trackSha256, :playerTag, :score, :accuracy,
                :maxCombo, :perfectCount, :greatCount, :offBeatCount, CAST(:telemetryJson AS jsonb)
            )
            RETURNING id, track_sha256, player_tag, score, accuracy,
                      max_combo, perfect_count, great_count, off_beat_count,
                      telemetry_json::text AS telemetry_json, created_at
            """;

    private static final String SQL_ALL_PLAYER_BEST_RUNS = """
            SELECT best.id, best.track_sha256, best.player_tag, best.score,
                   best.accuracy, best.max_combo, best.created_at
            FROM (
                SELECT DISTINCT ON (player_tag)
                    id, track_sha256, player_tag, score, accuracy, max_combo, created_at
                FROM runs
                WHERE track_sha256 = CAST(:sha256 AS CHAR(64))
                ORDER BY player_tag, score DESC, created_at ASC
            ) best
            ORDER BY best.score DESC, best.created_at ASC
            """;

    private static final String SQL_LEADERBOARD_PAGE = SQL_ALL_PLAYER_BEST_RUNS + """
            LIMIT :limit OFFSET :offset
            """;

    private static final String SQL_COUNT_DISTINCT_PLAYERS = """
            SELECT COUNT(DISTINCT player_tag)
            FROM runs
            WHERE track_sha256 = CAST(:sha256 AS CHAR(64))
            """;

    private static final RowMapper<RunEntity> RUN_ROW_MAPPER = (rs, rowNum) -> new RunEntity(
            JdbcMappingUtils.getUuid(rs, "id"),
            rs.getString("track_sha256"),
            rs.getString("player_tag"),
            rs.getInt("score"),
            rs.getBigDecimal("accuracy"),
            rs.getInt("max_combo"),
            rs.getInt("perfect_count"),
            rs.getInt("great_count"),
            rs.getInt("off_beat_count"),
            rs.getString("telemetry_json"),
            JdbcMappingUtils.getInstant(rs, "created_at")
    );

    private static final RowMapper<PlayerBestRun> BEST_RUN_ROW_MAPPER = (rs, rowNum) -> new PlayerBestRun(
            JdbcMappingUtils.getUuid(rs, "id"),
            rs.getString("track_sha256"),
            rs.getString("player_tag"),
            rs.getInt("score"),
            rs.getBigDecimal("accuracy"),
            rs.getInt("max_combo"),
            JdbcMappingUtils.getInstant(rs, "created_at")
    );

    private final JdbcClient jdbcClient;

    public RunRepository(JdbcClient jdbcClient) {
        this.jdbcClient = jdbcClient;
    }

    public RunEntity insert(RunEntity run) {
        return jdbcClient.sql(SQL_INSERT)
                .param("id", run.id())
                .param("trackSha256", run.trackSha256())
                .param("playerTag", run.playerTag())
                .param("score", run.score())
                .param("accuracy", run.accuracy())
                .param("maxCombo", run.maxCombo())
                .param("perfectCount", run.perfectCount())
                .param("greatCount", run.greatCount())
                .param("offBeatCount", run.offBeatCount())
                .param("telemetryJson", run.telemetryJson())
                .query(RUN_ROW_MAPPER)
                .single();
    }

    public List<PlayerBestRun> findAllPlayerBestRuns(String trackSha256) {
        return jdbcClient.sql(SQL_ALL_PLAYER_BEST_RUNS)
                .param("sha256", trackSha256)
                .query(BEST_RUN_ROW_MAPPER)
                .list();
    }

    public List<PlayerBestRun> findLeaderboardPage(String trackSha256, int limit, int offset) {
        return jdbcClient.sql(SQL_LEADERBOARD_PAGE)
                .param("sha256", trackSha256)
                .param("limit", limit)
                .param("offset", offset)
                .query(BEST_RUN_ROW_MAPPER)
                .list();
    }

    public long countDistinctPlayers(String trackSha256) {
        Long count = jdbcClient.sql(SQL_COUNT_DISTINCT_PLAYERS)
                .param("sha256", trackSha256)
                .query(Long.class)
                .single();
        return count != null ? count : 0L;
    }
}
