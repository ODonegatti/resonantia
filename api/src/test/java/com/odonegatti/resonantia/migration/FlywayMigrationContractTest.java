package com.odonegatti.resonantia.migration;

import org.flywaydb.core.Flyway;
import org.flywaydb.core.api.configuration.Configuration;
import org.flywaydb.core.extensibility.Plugin;
import org.junit.jupiter.api.Test;
import org.springframework.core.io.ClassPathResource;
import org.springframework.core.io.Resource;
import org.springframework.core.io.support.PathMatchingResourcePatternResolver;
import org.yaml.snakeyaml.Yaml;

import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.ServiceLoader;

import static org.assertj.core.api.Assertions.assertThat;

class FlywayMigrationContractTest {

    private static final String V1_MIGRATION_PATH = "db/migration/V1__initial_schema.sql";
    private static final String V2_MIGRATION_PATH = "db/migration/V2__sprint4_indexes_and_guards.sql";
    private static final String V3_MIGRATION_PATH = "db/migration/V3__track_catalog_search_indexes.sql";
    private static final String V4_MIGRATION_PATH = "db/migration/V4__moderation_blocklist_and_async_imports.sql";

    @Test
    void shouldResolveOnlyValidSqlMigrationsInClasspath() throws IOException {
        PathMatchingResourcePatternResolver resolver = new PathMatchingResourcePatternResolver();
        Resource[] resources = resolver.getResources("classpath*:db/migration/*");

        List<String> filenames = Arrays.stream(resources)
                .map(Resource::getFilename)
                .sorted()
                .toList();

        assertThat(filenames)
                .containsExactly(
                        "V1__initial_schema.sql",
                        "V2__sprint4_indexes_and_guards.sql",
                        "V3__track_catalog_search_indexes.sql",
                        "V4__moderation_blocklist_and_async_imports.sql"
                )
                .allMatch(name -> name != null && name.matches("^V\\d+__[a-z0-9_]+\\.sql$"));
    }

    @Test
    void shouldRegisterFlywayConfigurationAndPostgreSqlDatabaseSupport() {
        Configuration config = Flyway.configure()
                .locations("classpath:db/migration")
                .baselineOnMigrate(false)
                .validateOnMigrate(true)
                .outOfOrder(false);

        assertThat(config.getLocations())
                .extracting(Object::toString)
                .containsExactly("classpath:db/migration");
        assertThat(config.isBaselineOnMigrate()).isFalse();
        assertThat(config.isValidateOnMigrate()).isTrue();
        assertThat(config.isOutOfOrder()).isFalse();

        List<String> pluginClassNames = ServiceLoader.load(Plugin.class).stream()
                .map(provider -> provider.type().getName())
                .toList();
        assertThat(pluginClassNames)
                .contains("org.flywaydb.database.postgresql.PostgreSQLDatabaseType");
    }

    @Test
    void shouldDeclareAllOfficialTablesConstraintsAndIndexesInV1Migration() throws IOException {
        ClassPathResource migration = new ClassPathResource(V1_MIGRATION_PATH);
        assertThat(migration.exists()).isTrue();

        String sql = migration.getContentAsString(StandardCharsets.UTF_8);

        assertThat(sql)
                .contains("CREATE TABLE tracks")
                .contains("CREATE TABLE analysis_jobs")
                .contains("CREATE TABLE beatmaps")
                .contains("CREATE TABLE runs")
                .contains("chart_json     JSONB         NOT NULL")
                .contains("telemetry_json JSONB         NULL")
                .contains("CHECK (status IN ('QUEUED', 'PROCESSING', 'COMPLETED', 'FAILED'))")
                .contains("CHECK (jsonb_typeof(chart_json) = 'object')")
                .contains("CHECK (bpm >= 30.00 AND bpm <= 300.00)")
                .contains("CHECK (accuracy >= 0.00 AND accuracy <= 100.00)")
                .contains("CREATE INDEX idx_analysis_jobs_track_status")
                .contains("ON analysis_jobs (track_sha256, status)")
                .contains("CREATE INDEX idx_runs_leaderboard")
                .contains("ON runs (track_sha256, score DESC, created_at ASC)");
    }

    @Test
    void shouldDeclareActiveJobGuardAndLeaderboardBestIndexInV2Migration() throws IOException {
        ClassPathResource migration = new ClassPathResource(V2_MIGRATION_PATH);
        assertThat(migration.exists()).isTrue();

        String sql = migration.getContentAsString(StandardCharsets.UTF_8);

        assertThat(sql)
                .contains("CREATE UNIQUE INDEX uq_analysis_jobs_active_track")
                .contains("ON analysis_jobs (track_sha256)")
                .contains("WHERE status IN ('QUEUED', 'PROCESSING')")
                .contains("CREATE INDEX idx_runs_track_player_best")
                .contains("ON runs (track_sha256, player_tag, score DESC, created_at ASC)");
    }

    @Test
    void shouldDeclareCatalogSearchIndexesInV3Migration() throws IOException {
        ClassPathResource migration = new ClassPathResource(V3_MIGRATION_PATH);
        assertThat(migration.exists()).isTrue();

        String sql = migration.getContentAsString(StandardCharsets.UTF_8);

        assertThat(sql)
                .contains("CREATE INDEX idx_tracks_title_lower")
                .contains("ON tracks (LOWER(title) text_pattern_ops)")
                .contains("CREATE INDEX idx_tracks_artist_lower")
                .contains("ON tracks (LOWER(artist) text_pattern_ops)");
    }

    @Test
    void shouldDeclareModerationBlocklistAndAsyncImportsInV4Migration() throws IOException {
        ClassPathResource migration = new ClassPathResource(V4_MIGRATION_PATH);
        assertThat(migration.exists()).isTrue();

        String sql = migration.getContentAsString(StandardCharsets.UTF_8);

        assertThat(sql)
                .contains("ALTER TABLE tracks")
                .contains("moderation_status")
                .contains("CHECK (moderation_status IN ('APPROVED', 'PENDING_REVIEW', 'REJECTED'))")
                .contains("CREATE TABLE blocked_track_hashes")
                .contains("CREATE TABLE media_imports")
                .contains("CHECK (status IN ('FETCHING', 'QUEUED', 'COMPLETED', 'FAILED'))");
    }

    @Test
    @SuppressWarnings("unchecked")
    void shouldConfigureFlywayAndAudioStorageDefaultsInApplicationYml() throws IOException {
        ClassPathResource appYml = new ClassPathResource("application.yml");
        assertThat(appYml.exists()).isTrue();

        Map<String, Object> root;
        try (InputStream input = appYml.getInputStream()) {
            root = new Yaml().load(input);
        }

        Map<String, Object> spring = (Map<String, Object>) root.get("spring");
        Map<String, Object> flyway = (Map<String, Object>) spring.get("flyway");
        assertThat(flyway.get("enabled")).isEqualTo("${SPRING_FLYWAY_ENABLED:true}");
        assertThat(flyway.get("locations")).isEqualTo("classpath:db/migration");
        assertThat(flyway.get("baseline-on-migrate")).isEqualTo(false);
        assertThat(flyway.get("validate-on-migrate")).isEqualTo(true);
        assertThat(flyway.get("out-of-order")).isEqualTo(false);

        Map<String, Object> resonantia = (Map<String, Object>) root.get("resonantia");
        Map<String, Object> storage = (Map<String, Object>) resonantia.get("storage");
        assertThat(storage.get("audio-dir")).isEqualTo("${AUDIO_STORAGE_DIR:/data/uploads}");
    }
}
