package com.odonegatti.resonantia.repository;

import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.model.BeatmapEntity;
import com.odonegatti.resonantia.model.PlayerBestRun;
import com.odonegatti.resonantia.model.MediaImportEntity;
import com.odonegatti.resonantia.model.MediaImportStatus;
import com.odonegatti.resonantia.model.RunEntity;
import com.odonegatti.resonantia.model.TrackCatalogRow;
import com.odonegatti.resonantia.model.TrackEntity;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.core.simple.JdbcClient;

import java.math.BigDecimal;
import java.sql.ResultSet;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class JdbcRepositoriesTest {

    private static final String SHA = "a".repeat(64);
    private static final Instant NOW = Instant.parse("2026-12-05T20:00:00Z");

    @Test
    void shouldMapTrackEntityAndExecuteUpsertSql() throws Exception {
        JdbcClient jdbc = mock(JdbcClient.class);
        JdbcClient.StatementSpec spec = mock(JdbcClient.StatementSpec.class);
        JdbcClient.MappedQuerySpec<TrackEntity> mapped = mock(JdbcClient.MappedQuerySpec.class);

        when(jdbc.sql(anyString())).thenReturn(spec);
        when(spec.param(anyString(), any())).thenReturn(spec);
        when(spec.query(any(RowMapper.class))).thenReturn(mapped);
        when(spec.update()).thenReturn(1);

        TrackRepository repo = new TrackRepository(jdbc);
        TrackEntity track = new TrackEntity(
                SHA, "Cathedral", "Composer", "cathedral.mp3", "audio/mpeg",
                12345L, null, null, "aa/" + SHA + ".mp3", NOW
        );
        assertThat(repo.insertIfAbsent(track)).isEqualTo(1);

        ArgumentCaptor<String> sqlCaptor = ArgumentCaptor.forClass(String.class);
        verify(jdbc).sql(sqlCaptor.capture());
        assertThat(sqlCaptor.getValue()).contains("ON CONFLICT (sha256) DO NOTHING");

        when(mapped.optional()).thenReturn(Optional.of(track));
        assertThat(repo.findBySha256(SHA)).contains(track);

        ArgumentCaptor<RowMapper<TrackEntity>> mapperCaptor = ArgumentCaptor.forClass(RowMapper.class);
        verify(spec).query(mapperCaptor.capture());

        ResultSet rs = mock(ResultSet.class);
        when(rs.getString("sha256")).thenReturn(SHA);
        when(rs.getString("title")).thenReturn("Cathedral");
        when(rs.getString("artist")).thenReturn("Composer");
        when(rs.getString("original_filename")).thenReturn("cathedral.mp3");
        when(rs.getString("content_type")).thenReturn("audio/mpeg");
        when(rs.getLong("size_bytes")).thenReturn(12345L);
        when(rs.getDouble("duration_sec")).thenReturn(0.0);
        when(rs.getInt("sample_rate_hz")).thenReturn(0);
        when(rs.wasNull()).thenReturn(true, true);
        when(rs.getString("storage_path")).thenReturn("aa/" + SHA + ".mp3");
        when(rs.getObject("created_at", OffsetDateTime.class)).thenReturn(NOW.atOffset(ZoneOffset.UTC));
        when(rs.getString("moderation_status")).thenReturn("APPROVED");
        when(rs.getString("source_type")).thenReturn("UPLOAD");

        TrackEntity mappedTrack = mapperCaptor.getValue().mapRow(rs, 0);
        assertThat(mappedTrack).isEqualTo(track);
        assertThat(mappedTrack.durationSec()).isNull();
        assertThat(mappedTrack.sampleRateHz()).isNull();
    }

    @Test
    void shouldMapAnalysisJobAndTruncateFailedErrorFieldsSafely() throws Exception {
        JdbcClient jdbc = mock(JdbcClient.class);
        JdbcClient.StatementSpec spec = mock(JdbcClient.StatementSpec.class);
        JdbcClient.MappedQuerySpec<AnalysisJobEntity> mapped = mock(JdbcClient.MappedQuerySpec.class);

        when(jdbc.sql(anyString())).thenReturn(spec);
        when(spec.param(anyString(), any())).thenReturn(spec);
        when(spec.query(any(RowMapper.class))).thenReturn(mapped);
        when(spec.update()).thenReturn(1);

        UUID jobId = UUID.randomUUID();
        AnalysisJobEntity entity = new AnalysisJobEntity(
                jobId, SHA, AnalysisJobStatus.QUEUED, 0, null, null, null, null, null, NOW, null, null
        );
        when(mapped.single()).thenReturn(entity);

        AnalysisJobRepository repo = new AnalysisJobRepository(jdbc);
        assertThat(repo.insertQueued(jobId, SHA)).isEqualTo(entity);
        assertThat(repo.markFailed(jobId, "QUEUE_PUBLISH_FAILED", "Redis unreachable")).isEqualTo(1);

        ArgumentCaptor<RowMapper<AnalysisJobEntity>> mapperCaptor = ArgumentCaptor.forClass(RowMapper.class);
        verify(spec).query(mapperCaptor.capture());

        ResultSet rs = mock(ResultSet.class);
        when(rs.getObject("id")).thenReturn(jobId);
        when(rs.getString("track_sha256")).thenReturn(SHA);
        when(rs.getString("status")).thenReturn("QUEUED");
        when(rs.getInt("attempt_count")).thenReturn(0);
        when(rs.getInt("processing_ms")).thenReturn(0);
        when(rs.wasNull()).thenReturn(true);
        when(rs.getObject("created_at", OffsetDateTime.class)).thenReturn(NOW.atOffset(ZoneOffset.UTC));

        AnalysisJobEntity row = mapperCaptor.getValue().mapRow(rs, 0);
        assertThat(row.id()).isEqualTo(jobId);
        assertThat(row.status()).isEqualTo(AnalysisJobStatus.QUEUED);
        assertThat(row.processingMs()).isNull();
    }

    @Test
    void shouldQueryBeatmapChartJsonAndRunsDistinctOnSql() throws Exception {
        JdbcClient jdbc = mock(JdbcClient.class);
        JdbcClient.StatementSpec spec = mock(JdbcClient.StatementSpec.class);
        JdbcClient.MappedQuerySpec<String> stringMapped = mock(JdbcClient.MappedQuerySpec.class);
        JdbcClient.MappedQuerySpec<PlayerBestRun> bestMapped = mock(JdbcClient.MappedQuerySpec.class);

        when(jdbc.sql(anyString())).thenReturn(spec);
        when(spec.param(anyString(), any())).thenReturn(spec);
        when(spec.query(String.class)).thenReturn(stringMapped);
        when(spec.query(any(RowMapper.class))).thenReturn(bestMapped);
        when(stringMapped.optional()).thenReturn(Optional.of("{\"schema_version\":\"1.0\"}"));
        when(bestMapped.list()).thenReturn(List.of());

        BeatmapRepository beatmapRepo = new BeatmapRepository(jdbc);
        assertThat(beatmapRepo.findChartJsonByTrackSha256(SHA)).contains("{\"schema_version\":\"1.0\"}");

        RunRepository runRepo = new RunRepository(jdbc);
        assertThat(runRepo.findAllPlayerBestRuns(SHA)).isEmpty();
        assertThat(runRepo.findLeaderboardPage(SHA, 20, 0)).isEmpty();

        ArgumentCaptor<String> sqlCaptor = ArgumentCaptor.forClass(String.class);
        verify(jdbc, org.mockito.Mockito.times(3)).sql(sqlCaptor.capture());
        assertThat(sqlCaptor.getAllValues().get(0)).contains("chart_json::text");
        assertThat(sqlCaptor.getAllValues().get(1)).contains("DISTINCT ON (player_tag)");
        assertThat(sqlCaptor.getAllValues().get(2)).contains("LIMIT :limit OFFSET :offset");
    }

    @Test
    void shouldMapBeatmapAndRunRecords() {
        BeatmapEntity beatmap = new BeatmapEntity(
                SHA, "1.0", "resonantia-tcn-v1", "b".repeat(64),
                42L, new BigDecimal("128.00"), "{}", NOW
        );
        RunEntity run = new RunEntity(
                UUID.randomUUID(), SHA, "ODonegatti", 98500,
                new BigDecimal("97.50"), 142, 120, 15, 2, "{\"offsetMs\":10}", NOW
        );
        assertThat(beatmap.bpm()).isEqualByComparingTo("128.00");
        assertThat(run.playerTag()).isEqualTo("ODonegatti");
    }

    @Test
    void shouldQueryTrackCatalogWithZeroNPlusOneLateralSql() throws Exception {
        JdbcClient jdbc = mock(JdbcClient.class);
        JdbcClient.StatementSpec spec = mock(JdbcClient.StatementSpec.class);
        JdbcClient.MappedQuerySpec<Long> countMapped = mock(JdbcClient.MappedQuerySpec.class);
        JdbcClient.MappedQuerySpec<TrackCatalogRow> rowMapped = mock(JdbcClient.MappedQuerySpec.class);

        when(jdbc.sql(anyString())).thenReturn(spec);
        when(spec.param(anyString(), any())).thenReturn(spec);
        when(spec.query(Long.class)).thenReturn(countMapped);
        when(spec.query(any(RowMapper.class))).thenReturn(rowMapped);
        when(countMapped.single()).thenReturn(2L);
        when(rowMapped.list()).thenReturn(List.of());

        TrackRepository repo = new TrackRepository(jdbc);
        assertThat(repo.countCatalogTracks(null)).isEqualTo(2L);
        assertThat(repo.findCatalogPage("%vitral%", 20, 0)).isEmpty();

        ArgumentCaptor<String> sqlCaptor = ArgumentCaptor.forClass(String.class);
        verify(jdbc, org.mockito.Mockito.times(2)).sql(sqlCaptor.capture());
        assertThat(sqlCaptor.getAllValues().get(0)).contains("INNER JOIN beatmaps");
        assertThat(sqlCaptor.getAllValues().get(1))
                .contains("LEFT JOIN LATERAL")
                .contains("LOWER(t.title) LIKE :pattern ESCAPE")
                .contains("LIMIT :limit OFFSET :offset");
    }

    @Test
    void shouldPersistAndUpdateMediaImportRowsViaJdbcClient() {
        JdbcClient jdbc = mock(JdbcClient.class);
        JdbcClient.StatementSpec spec = mock(JdbcClient.StatementSpec.class);
        JdbcClient.MappedQuerySpec<MediaImportEntity> mapped = mock(JdbcClient.MappedQuerySpec.class);
        UUID importId = UUID.randomUUID();
        MediaImportEntity entity = new MediaImportEntity(
                importId, "TIKTOK", "https://vm.tiktok.com/ZM8abc/", "tiktok:123",
                "Track", "Artist", false, MediaImportStatus.FETCHING,
                null, null, null, null, NOW, NOW, null
        );

        when(jdbc.sql(anyString())).thenReturn(spec);
        when(spec.param(anyString(), any())).thenReturn(spec);
        when(spec.param(anyString(), any(), anyInt())).thenReturn(spec);
        when(spec.query(any(RowMapper.class))).thenReturn(mapped);
        when(mapped.single()).thenReturn(entity);
        when(spec.update()).thenReturn(1);

        MediaImportRepository repo = new MediaImportRepository(jdbc);
        assertThat(repo.insertFetching(importId, "TIKTOK", "https://vm.tiktok.com/ZM8abc/", "tiktok:123", "Track", "Artist", false))
                .isEqualTo(entity);
        assertThat(repo.updateLinkedJob(importId, MediaImportStatus.QUEUED, SHA, UUID.randomUUID())).isEqualTo(1);
        assertThat(repo.markFailed(importId, "TIKTOK_TIMEOUT", "Timed out")).isEqualTo(1);

        ArgumentCaptor<String> sqlCaptor = ArgumentCaptor.forClass(String.class);
        verify(jdbc, org.mockito.Mockito.times(3)).sql(sqlCaptor.capture());
        assertThat(sqlCaptor.getAllValues().get(0)).contains("INSERT INTO media_imports");
        assertThat(sqlCaptor.getAllValues().get(1)).contains("UPDATE media_imports");
        assertThat(sqlCaptor.getAllValues().get(2)).contains("status = 'FAILED'");
    }
}
