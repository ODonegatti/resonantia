package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.ModerationProperties;
import com.odonegatti.resonantia.exception.QueuePublishException;
import com.odonegatti.resonantia.exception.TrackModerationException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.model.AudioFormat;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import com.odonegatti.resonantia.repository.BeatmapRepository;
import com.odonegatti.resonantia.repository.BlockedTrackRepository;
import com.odonegatti.resonantia.repository.TrackRepository;
import com.odonegatti.resonantia.validation.AudioUploadValidator;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InOrder;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.mock.web.MockMultipartFile;
import org.springframework.transaction.TransactionStatus;
import org.springframework.transaction.support.TransactionCallback;
import org.springframework.transaction.support.TransactionTemplate;

import java.time.Instant;
import java.util.Optional;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyBoolean;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.inOrder;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class TrackIngestionServiceTest {

    private static final String SHA = "c".repeat(64);
    private static final String PATH = "cc/" + SHA + ".wav";
    private static final Instant NOW = Instant.parse("2026-12-05T21:00:00Z");

    @Mock
    private AudioStorageService audioStorageService;
    @Mock
    private TrackRepository trackRepository;
    @Mock
    private AnalysisJobRepository analysisJobRepository;
    @Mock
    private BeatmapRepository beatmapRepository;
    @Mock
    private RedisStreamPublisher redisStreamPublisher;
    @Mock
    private TransactionTemplate transactionTemplate;

    private TrackIngestionService service;
    private MockMultipartFile wavFile;
    private AudioStorageService.InspectedUpload inspected;

    @BeforeEach
    void setUp() {
        AudioUploadValidator validator = new AudioUploadValidator(20L * 1024L * 1024L);
        service = new TrackIngestionService(
                audioStorageService,
                validator,
                trackRepository,
                analysisJobRepository,
                beatmapRepository,
                redisStreamPublisher,
                transactionTemplate
        );
        wavFile = new MockMultipartFile("file", "cathedral.wav", "audio/wav", "RIFF1234WAVEfmt ".getBytes());
        inspected = new AudioStorageService.InspectedUpload(SHA, AudioFormat.WAV, 16L, "cathedral.wav", PATH);
        when(audioStorageService.inspectAndHash(wavFile)).thenReturn(inspected);
    }

    @Test
    void shouldReturnImmediate200OnRedisCacheHitWithoutDiskOrDbAccess() {
        when(redisStreamPublisher.hasCachedChart(SHA)).thenReturn(true);

        TrackIngestionService.IngestResult result = service.ingest(wavFile, "Cathedral", "ODonegatti");

        assertThat(result.readyImmediately()).isTrue();
        assertThat(result.response().status()).isEqualTo("COMPLETED");
        assertThat(result.response().deduplicated()).isTrue();
        assertThat(result.response().cacheHit()).isTrue();
        assertThat(result.response().chartUrl()).isEqualTo("/api/tracks/" + SHA + "/chart");

        verify(audioStorageService, never()).storeAtomically(any(), any());
        verifyNoInteractions(trackRepository, analysisJobRepository, beatmapRepository, transactionTemplate);
    }

    @Test
    void shouldWarmRedisAndReturn200WhenBeatmapExistsInPostgres() {
        when(redisStreamPublisher.hasCachedChart(SHA)).thenReturn(false);
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.of("{\"schema_version\":\"1.0\"}"));
        when(trackRepository.findBySha256(SHA)).thenReturn(Optional.of(
                new TrackEntity(SHA, "Stored Title", "Stored Artist", "cathedral.wav", "audio/wav", 16L, 10.0, 22050, PATH, NOW)
        ));
        UUID completedId = UUID.randomUUID();
        when(analysisJobRepository.findLatestByTrackSha256(SHA)).thenReturn(Optional.of(
                new AnalysisJobEntity(completedId, SHA, AnalysisJobStatus.COMPLETED, 1, "w1", "1-0", null, null, 150, NOW, NOW, NOW)
        ));

        TrackIngestionService.IngestResult result = service.ingest(wavFile, null, null);

        assertThat(result.readyImmediately()).isTrue();
        assertThat(result.response().deduplicated()).isTrue();
        assertThat(result.response().cacheHit()).isFalse();
        assertThat(result.response().jobId()).isEqualTo(completedId);
        assertThat(result.response().title()).isEqualTo("Stored Title");
        verify(redisStreamPublisher).cacheChartJson(SHA, "{\"schema_version\":\"1.0\"}");
        verify(audioStorageService, never()).storeAtomically(any(), any());
    }

    @Test
    void shouldReuseActiveJobWithoutDuplicateEnqueue() {
        UUID activeId = UUID.randomUUID();
        when(redisStreamPublisher.hasCachedChart(SHA)).thenReturn(false);
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(analysisJobRepository.findActiveByTrackSha256(SHA)).thenReturn(Optional.of(
                new AnalysisJobEntity(activeId, SHA, AnalysisJobStatus.PROCESSING, 1, "worker-1", "1-0", null, null, null, NOW, NOW, null)
        ));
        when(trackRepository.findBySha256(SHA)).thenReturn(Optional.empty());

        TrackIngestionService.IngestResult result = service.ingest(wavFile, "Aria", "Anon");

        assertThat(result.readyImmediately()).isFalse();
        assertThat(result.response().deduplicated()).isTrue();
        assertThat(result.response().jobId()).isEqualTo(activeId);
        assertThat(result.response().status()).isEqualTo("PROCESSING");
        assertThat(result.response().streamUrl()).isEqualTo("/api/jobs/" + activeId + "/stream");
        verify(audioStorageService, never()).storeAtomically(any(), any());
    }

    @Test
    void shouldStoreAtomicallyCommitDbThenPublishToRedisStreamInStrictOrder() {
        UUID jobId = UUID.randomUUID();
        AnalysisJobEntity queuedJob = new AnalysisJobEntity(
                jobId, SHA, AnalysisJobStatus.QUEUED, 0, null, null, null, null, null, NOW, null, null
        );
        when(redisStreamPublisher.hasCachedChart(SHA)).thenReturn(false);
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(analysisJobRepository.findActiveByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(audioStorageService.storeAtomically(wavFile, inspected)).thenReturn(PATH);
        when(transactionTemplate.execute(any())).thenAnswer(inv -> {
            TransactionCallback<AnalysisJobEntity> cb = inv.getArgument(0);
            return cb.doInTransaction(mock(TransactionStatus.class));
        });
        when(analysisJobRepository.insertQueued(any(UUID.class), eq(SHA))).thenReturn(queuedJob);
        when(redisStreamPublisher.publishTrackAnalysisJob(jobId, SHA, PATH, "Nocturne", "Composer", true))
                .thenReturn("173344-0");

        TrackIngestionService.IngestResult result = service.ingest(wavFile, "Nocturne", "Composer");

        assertThat(result.readyImmediately()).isFalse();
        assertThat(result.response().deduplicated()).isFalse();
        assertThat(result.response().jobId()).isEqualTo(jobId);
        assertThat(result.response().status()).isEqualTo("QUEUED");

        InOrder order = inOrder(audioStorageService, trackRepository, analysisJobRepository, redisStreamPublisher);
        order.verify(audioStorageService).storeAtomically(wavFile, inspected);
        order.verify(trackRepository).insertIfAbsent(any(TrackEntity.class));
        order.verify(analysisJobRepository).insertQueued(any(UUID.class), eq(SHA));
        order.verify(redisStreamPublisher).publishTrackAnalysisJob(jobId, SHA, PATH, "Nocturne", "Composer", true);
        order.verify(analysisJobRepository).updateStreamMessageId(jobId, "173344-0");
    }

    @Test
    void shouldCompensateJobAsFailedWhenRedisPublishFailsAfterDbCommit() {
        UUID jobId = UUID.randomUUID();
        AnalysisJobEntity queuedJob = new AnalysisJobEntity(
                jobId, SHA, AnalysisJobStatus.QUEUED, 0, null, null, null, null, null, NOW, null, null
        );
        when(redisStreamPublisher.hasCachedChart(SHA)).thenReturn(false);
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(analysisJobRepository.findActiveByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(audioStorageService.storeAtomically(wavFile, inspected)).thenReturn(PATH);
        when(transactionTemplate.execute(any())).thenReturn(queuedJob);
        when(redisStreamPublisher.publishTrackAnalysisJob(eq(jobId), eq(SHA), eq(PATH), anyString(), anyString(), eq(true)))
                .thenThrow(new QueuePublishException("Redis down", new RuntimeException("conn refused")));

        assertThatThrownBy(() -> service.ingest(wavFile, "Nocturne", "Composer"))
                .isInstanceOf(QueuePublishException.class);

        verify(analysisJobRepository).markFailed(eq(jobId), eq("QUEUE_PUBLISH_FAILED"), anyString());
    }

    @Test
    void shouldDeduplicateGracefullyOnActiveJobUniqueIndexRace() {
        UUID winnerJobId = UUID.randomUUID();
        when(redisStreamPublisher.hasCachedChart(SHA)).thenReturn(false);
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.empty(), Optional.empty());
        when(analysisJobRepository.findActiveByTrackSha256(SHA)).thenReturn(
                Optional.empty(),
                Optional.of(new AnalysisJobEntity(winnerJobId, SHA, AnalysisJobStatus.QUEUED, 0, null, null, null, null, null, NOW, null, null))
        );
        when(audioStorageService.storeAtomically(wavFile, inspected)).thenReturn(PATH);
        when(transactionTemplate.execute(any())).thenThrow(new DuplicateKeyException("uq_analysis_jobs_active_track"));
        when(trackRepository.findBySha256(SHA)).thenReturn(Optional.empty());

        TrackIngestionService.IngestResult result = service.ingest(wavFile, "Race Track", "Artist");

        assertThat(result.readyImmediately()).isFalse();
        assertThat(result.response().deduplicated()).isTrue();
        assertThat(result.response().jobId()).isEqualTo(winnerJobId);
        verify(redisStreamPublisher, never()).publishTrackAnalysisJob(any(), any(), any(), any(), any(), anyBoolean());
    }

    @Test
    void shouldQuarantineCommunityUploadIssueChartTokenAndRejectBlockedOrFullQueue() {
        BlockedTrackRepository blockedRepo = mock(BlockedTrackRepository.class);
        ModerationProperties modProps = new ModerationProperties(true, true, 1, "unit-secret", 3600L);
        ChartAccessTokenService tokenService = new ChartAccessTokenService(modProps);
        TrackIngestionService moderatedService = new TrackIngestionService(
                audioStorageService,
                new AudioUploadValidator(20L * 1024L * 1024L),
                trackRepository,
                analysisJobRepository,
                beatmapRepository,
                redisStreamPublisher,
                transactionTemplate,
                blockedRepo,
                modProps,
                tokenService
        );

        when(blockedRepo.isSha256Blocked(SHA)).thenReturn(true);
        assertThatThrownBy(() -> moderatedService.ingest(wavFile, "Bad", "Hacker", false, TrackSourceType.COMMUNITY_UPLOAD, null))
                .isInstanceOf(TrackModerationException.class);

        when(blockedRepo.isSha256Blocked(SHA)).thenReturn(false);
        when(redisStreamPublisher.hasCachedChart(SHA)).thenReturn(false);
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(analysisJobRepository.findActiveByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(trackRepository.countPendingReview()).thenReturn(1L);
        assertThatThrownBy(() -> moderatedService.ingest(wavFile, "Flood", "User", false, TrackSourceType.COMMUNITY_UPLOAD, null))
                .isInstanceOf(TrackModerationException.class);

        when(trackRepository.countPendingReview()).thenReturn(0L);
        UUID jobId = UUID.randomUUID();
        AnalysisJobEntity queuedJob = new AnalysisJobEntity(
                jobId, SHA, AnalysisJobStatus.QUEUED, 0, null, null, null, null, null, NOW, null, null
        );
        when(audioStorageService.storeAtomically(wavFile, inspected)).thenReturn(PATH);
        when(transactionTemplate.execute(any())).thenReturn(queuedJob);
        when(redisStreamPublisher.publishTrackAnalysisJob(jobId, SHA, PATH, "Community Song", "Indie", false))
                .thenReturn("1-0");

        TrackIngestionService.IngestResult communityRes = moderatedService.ingest(
                wavFile, "Community Song", "Indie", false, TrackSourceType.COMMUNITY_UPLOAD, null
        );
        assertThat(communityRes.response().moderationStatus()).isEqualTo(ModerationStatus.PENDING_REVIEW.name());
        assertThat(tokenService.isValid(SHA, communityRes.response().chartAccessToken())).isTrue();

        when(redisStreamPublisher.publishTrackAnalysisJob(jobId, SHA, PATH, "Owner Song", "ODonegatti", true))
                .thenReturn("2-0");
        TrackIngestionService.IngestResult adminRes = moderatedService.ingest(
                wavFile, "Owner Song", "ODonegatti", true, TrackSourceType.ADMIN_UPLOAD, null
        );
        assertThat(adminRes.response().moderationStatus()).isEqualTo(ModerationStatus.APPROVED.name());
        assertThat(adminRes.response().chartAccessToken()).isNull();
    }

    @Test
    void shouldUseSanitizedSha256RecordCdrAliasAndResolveSubsequentUploadsViaFastPath() {
        BlockedTrackRepository blockedRepo = mock(BlockedTrackRepository.class);
        AudioSanitizer sanitizer = mock(AudioSanitizer.class);
        ModerationProperties modProps = new ModerationProperties(true, true, 50, "unit-secret", 3600L);
        ChartAccessTokenService tokenService = new ChartAccessTokenService(modProps);
        TrackIngestionService cdrService = new TrackIngestionService(
                audioStorageService,
                new AudioUploadValidator(20L * 1024L * 1024L),
                trackRepository,
                analysisJobRepository,
                beatmapRepository,
                redisStreamPublisher,
                transactionTemplate,
                blockedRepo,
                modProps,
                tokenService,
                sanitizer
        );

        String cleanSha = "f".repeat(64);
        String cleanPath = "ff/" + cleanSha + ".wav";
        UUID jobId = UUID.randomUUID();
        AnalysisJobEntity queuedJob = new AnalysisJobEntity(
                jobId, cleanSha, AnalysisJobStatus.QUEUED, 0, null, null, null, null, null, NOW, null, null
        );

        when(redisStreamPublisher.resolveCdrAlias(SHA)).thenReturn(Optional.empty(), Optional.of(cleanSha));
        when(redisStreamPublisher.hasCachedChart(SHA)).thenReturn(false);
        when(redisStreamPublisher.hasCachedChart(cleanSha)).thenReturn(false, true);
        when(beatmapRepository.findChartJsonByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(analysisJobRepository.findActiveByTrackSha256(SHA)).thenReturn(Optional.empty());
        when(audioStorageService.storeSanitizedAtomically(wavFile, inspected, sanitizer))
                .thenReturn(new AudioStorageService.StoredUpload(cleanSha, AudioFormat.WAV, 128L, "cathedral.wav", cleanPath));
        when(beatmapRepository.findChartJsonByTrackSha256(cleanSha)).thenReturn(Optional.empty());
        when(analysisJobRepository.findActiveByTrackSha256(cleanSha)).thenReturn(Optional.empty());
        when(transactionTemplate.execute(any())).thenReturn(queuedJob);
        when(redisStreamPublisher.publishTrackAnalysisJob(jobId, cleanSha, cleanPath, "Cathedral", "ODonegatti", true))
                .thenReturn("99-0");

        TrackIngestionService.IngestResult first = cdrService.ingest(
                wavFile, "Cathedral", "ODonegatti", true, TrackSourceType.ADMIN_UPLOAD, null
        );
        assertThat(first.response().trackSha256()).isEqualTo(cleanSha);
        verify(redisStreamPublisher).recordCdrAlias(SHA, cleanSha);

        TrackIngestionService.IngestResult second = cdrService.ingest(
                wavFile, "Cathedral", "ODonegatti", true, TrackSourceType.ADMIN_UPLOAD, null
        );
        assertThat(second.readyImmediately()).isTrue();
        assertThat(second.response().cacheHit()).isTrue();
        assertThat(second.response().trackSha256()).isEqualTo(cleanSha);
    }
}
