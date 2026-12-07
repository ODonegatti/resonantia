package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.ModerationProperties;
import com.odonegatti.resonantia.dto.TrackUploadResponse;
import com.odonegatti.resonantia.exception.QueuePublishException;
import com.odonegatti.resonantia.exception.TrackModerationException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import com.odonegatti.resonantia.repository.BeatmapRepository;
import com.odonegatti.resonantia.repository.BlockedTrackRepository;
import com.odonegatti.resonantia.repository.TrackRepository;
import com.odonegatti.resonantia.validation.AudioUploadValidator;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.multipart.MultipartFile;

import java.time.Instant;
import java.util.Optional;
import java.util.UUID;

@Service
public class TrackIngestionService {

    private static final Logger log = LoggerFactory.getLogger(TrackIngestionService.class);
    private static final ModerationProperties DEFAULT_UNIT_TEST_MODERATION =
            new ModerationProperties(false, true, 50, "", 7_200L);

    private final AudioStorageService audioStorageService;
    private final AudioUploadValidator uploadValidator;
    private final TrackRepository trackRepository;
    private final AnalysisJobRepository analysisJobRepository;
    private final BeatmapRepository beatmapRepository;
    private final RedisStreamPublisher redisStreamPublisher;
    private final TransactionTemplate transactionTemplate;
    private final BlockedTrackRepository blockedTrackRepository;
    private final ModerationProperties moderationProperties;
    private final ChartAccessTokenService chartAccessTokenService;
    private final AudioSanitizer audioSanitizer;

    @Autowired
    public TrackIngestionService(
            AudioStorageService audioStorageService,
            AudioUploadValidator uploadValidator,
            TrackRepository trackRepository,
            AnalysisJobRepository analysisJobRepository,
            BeatmapRepository beatmapRepository,
            RedisStreamPublisher redisStreamPublisher,
            TransactionTemplate transactionTemplate,
            ObjectProvider<BlockedTrackRepository> blockedTrackRepositoryProvider,
            ObjectProvider<ModerationProperties> moderationPropertiesProvider,
            ObjectProvider<ChartAccessTokenService> chartAccessTokenServiceProvider,
            ObjectProvider<AudioSanitizer> audioSanitizerProvider
    ) {
        this(
                audioStorageService,
                uploadValidator,
                trackRepository,
                analysisJobRepository,
                beatmapRepository,
                redisStreamPublisher,
                transactionTemplate,
                blockedTrackRepositoryProvider != null ? blockedTrackRepositoryProvider.getIfAvailable() : null,
                moderationPropertiesProvider != null && moderationPropertiesProvider.getIfAvailable() != null
                        ? moderationPropertiesProvider.getIfAvailable()
                        : DEFAULT_UNIT_TEST_MODERATION,
                chartAccessTokenServiceProvider != null ? chartAccessTokenServiceProvider.getIfAvailable() : null,
                audioSanitizerProvider != null ? audioSanitizerProvider.getIfAvailable() : null
        );
    }

    public TrackIngestionService(
            AudioStorageService audioStorageService,
            AudioUploadValidator uploadValidator,
            TrackRepository trackRepository,
            AnalysisJobRepository analysisJobRepository,
            BeatmapRepository beatmapRepository,
            RedisStreamPublisher redisStreamPublisher,
            TransactionTemplate transactionTemplate
    ) {
        this(
                audioStorageService,
                uploadValidator,
                trackRepository,
                analysisJobRepository,
                beatmapRepository,
                redisStreamPublisher,
                transactionTemplate,
                null,
                DEFAULT_UNIT_TEST_MODERATION,
                null,
                null
        );
    }

    TrackIngestionService(
            AudioStorageService audioStorageService,
            AudioUploadValidator uploadValidator,
            TrackRepository trackRepository,
            AnalysisJobRepository analysisJobRepository,
            BeatmapRepository beatmapRepository,
            RedisStreamPublisher redisStreamPublisher,
            TransactionTemplate transactionTemplate,
            BlockedTrackRepository blockedTrackRepository,
            ModerationProperties moderationProperties,
            ChartAccessTokenService chartAccessTokenService
    ) {
        this(
                audioStorageService,
                uploadValidator,
                trackRepository,
                analysisJobRepository,
                beatmapRepository,
                redisStreamPublisher,
                transactionTemplate,
                blockedTrackRepository,
                moderationProperties,
                chartAccessTokenService,
                null
        );
    }

    TrackIngestionService(
            AudioStorageService audioStorageService,
            AudioUploadValidator uploadValidator,
            TrackRepository trackRepository,
            AnalysisJobRepository analysisJobRepository,
            BeatmapRepository beatmapRepository,
            RedisStreamPublisher redisStreamPublisher,
            TransactionTemplate transactionTemplate,
            BlockedTrackRepository blockedTrackRepository,
            ModerationProperties moderationProperties,
            ChartAccessTokenService chartAccessTokenService,
            AudioSanitizer audioSanitizer
    ) {
        this.audioStorageService = audioStorageService;
        this.uploadValidator = uploadValidator;
        this.trackRepository = trackRepository;
        this.analysisJobRepository = analysisJobRepository;
        this.beatmapRepository = beatmapRepository;
        this.redisStreamPublisher = redisStreamPublisher;
        this.transactionTemplate = transactionTemplate;
        this.blockedTrackRepository = blockedTrackRepository;
        this.moderationProperties = moderationProperties != null ? moderationProperties : DEFAULT_UNIT_TEST_MODERATION;
        this.chartAccessTokenService = chartAccessTokenService;
        this.audioSanitizer = audioSanitizer;
    }

    public record IngestResult(TrackUploadResponse response, boolean readyImmediately) {
    }

    public IngestResult ingest(MultipartFile file, String rawTitle, String rawArtist) {
        return ingest(file, rawTitle, rawArtist, false, null, null);
    }

    public IngestResult ingest(
            MultipartFile file,
            String rawTitle,
            String rawArtist,
            boolean isAdmin,
            TrackSourceType explicitSourceType,
            String sourceUrl
    ) {
        if (!isAdmin && !moderationProperties.communityUploadsEnabled()) {
            throw new TrackModerationException(
                    HttpStatus.FORBIDDEN,
                    "COMMUNITY_UPLOADS_DISABLED",
                    "Envios da comunidade estão desabilitados nesta instância."
            );
        }

        AudioStorageService.InspectedUpload inspected = audioStorageService.inspectAndHash(file);
        String rawSha256 = inspected.sha256();
        assertNotBlocked(rawSha256);

        String lookupSha = resolveLookupSha256(rawSha256);
        if (!lookupSha.equals(rawSha256)) {
            assertNotBlocked(lookupSha);
        }

        String title = uploadValidator.sanitizeTitle(rawTitle, inspected.originalFilename());
        String artist = uploadValidator.sanitizeArtist(rawArtist);

        Optional<IngestResult> fastPath = tryFastPathReuse(lookupSha, title, artist, isAdmin);
        if (fastPath.isPresent()) {
            return fastPath.get();
        }

        boolean needsApproval = !isAdmin && moderationProperties.requireApproval();
        ModerationStatus targetStatus = needsApproval ? ModerationStatus.PENDING_REVIEW : ModerationStatus.APPROVED;
        TrackSourceType resolvedSource = explicitSourceType != null
                ? explicitSourceType
                : (isAdmin ? TrackSourceType.ADMIN_UPLOAD : TrackSourceType.COMMUNITY_UPLOAD);

        if (targetStatus == ModerationStatus.PENDING_REVIEW
                && trackRepository.countPendingReview() >= moderationProperties.maxPendingTracks()) {
            throw new TrackModerationException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "MODERATION_QUEUE_FULL",
                    "Fila de revisão da curadoria cheia no momento. Tente novamente mais tarde."
            );
        }

        // Caminho novo / reprocessamento pós-FAILED:
        // 1. Gravação atômica com sanitização CDR obrigatória ANTES do banco e do stream
        String sha256;
        long storedSizeBytes;
        String relativePath;
        if (audioSanitizer == null) {
            sha256 = rawSha256;
            storedSizeBytes = inspected.sizeBytes();
            relativePath = audioStorageService.storeAtomically(file, inspected);
        } else {
            AudioStorageService.StoredUpload stored = audioStorageService.storeSanitizedAtomically(
                    file, inspected, audioSanitizer
            );
            sha256 = stored.sha256();
            storedSizeBytes = stored.sizeBytes();
            relativePath = stored.relativeStoragePath();
            if (!sha256.equals(rawSha256)) {
                if (blockedTrackRepository != null && blockedTrackRepository.isSha256Blocked(sha256)) {
                    if (trackRepository.findBySha256(sha256).isEmpty()) {
                        audioStorageService.deleteConfinedIfExists(relativePath);
                    }
                    throw new TrackModerationException(
                            HttpStatus.FORBIDDEN,
                            "TRACK_BLOCKED",
                            "Este áudio foi bloqueado pela curadoria e não pode ser enviado."
                    );
                }
                Optional<IngestResult> postCdrReuse = tryFastPathReuse(sha256, title, artist, isAdmin);
                if (postCdrReuse.isPresent()) {
                    redisStreamPublisher.recordCdrAlias(rawSha256, sha256);
                    return postCdrReuse.get();
                }
            }
        }

        // 2. Commit explícito no PostgreSQL ANTES do XADD (evita worker ler job antes do commit)
        AnalysisJobEntity createdJob;
        try {
            Instant reviewedAt = (targetStatus == ModerationStatus.APPROVED && isAdmin) ? Instant.now() : null;
            createdJob = transactionTemplate.execute(status -> {
                TrackEntity track = new TrackEntity(
                        sha256,
                        title,
                        artist,
                        inspected.originalFilename(),
                        inspected.format().contentType(),
                        storedSizeBytes,
                        null,
                        null,
                        relativePath,
                        null,
                        targetStatus,
                        resolvedSource,
                        sourceUrl,
                        reviewedAt,
                        null
                );
                trackRepository.insertIfAbsent(track);
                return analysisJobRepository.insertQueued(UUID.randomUUID(), sha256);
            });
        } catch (DuplicateKeyException raceEx) {
            redisStreamPublisher.recordCdrAlias(rawSha256, sha256);
            return resolveConcurrentUploadRace(sha256, title, artist, isAdmin, raceEx);
        }

        if (createdJob == null) {
            throw new IllegalStateException("Transaction failed to create queued analysis job for " + sha256);
        }

        // 3. Publicação pós-commit no Redis Stream com ação compensatória em falha
        boolean cacheChartInPublicRedis = targetStatus == ModerationStatus.APPROVED;
        try {
            String streamMessageId = redisStreamPublisher.publishTrackAnalysisJob(
                    createdJob.id(),
                    sha256,
                    relativePath,
                    title,
                    artist,
                    cacheChartInPublicRedis
            );
            try {
                analysisJobRepository.updateStreamMessageId(createdJob.id(), streamMessageId);
            } catch (Exception ex) {
                log.warn("Best-effort stream_message_id update failed for job {}: {}", createdJob.id(), ex.getMessage());
            }
        } catch (RuntimeException publishEx) {
            compensateFailedQueuePublish(createdJob.id(), publishEx);
            if (publishEx instanceof QueuePublishException qpe) {
                throw qpe;
            }
            throw new QueuePublishException("Failed to enqueue job " + createdJob.id(), publishEx);
        }

        redisStreamPublisher.recordCdrAlias(rawSha256, sha256);
        String token = (targetStatus == ModerationStatus.PENDING_REVIEW) ? issueSessionChartToken(sha256) : null;
        return new IngestResult(
                new TrackUploadResponse(
                        sha256,
                        createdJob.id(),
                        AnalysisJobStatus.QUEUED.name(),
                        false,
                        false,
                        title,
                        artist,
                        streamUrl(createdJob.id()),
                        chartUrl(sha256),
                        targetStatus.name(),
                        token
                ),
                false
        );
    }

    private void assertNotBlocked(String sha256) {
        if (blockedTrackRepository != null && blockedTrackRepository.isSha256Blocked(sha256)) {
            throw new TrackModerationException(
                    HttpStatus.FORBIDDEN,
                    "TRACK_BLOCKED",
                    "Este áudio foi bloqueado pela curadoria e não pode ser enviado."
            );
        }
    }

    private String resolveLookupSha256(String rawSha256) {
        return redisStreamPublisher.resolveCdrAlias(rawSha256)
                .filter(mapped -> !mapped.isBlank())
                .orElse(rawSha256);
    }

    private Optional<IngestResult> tryFastPathReuse(
            String sha256,
            String title,
            String artist,
            boolean isAdmin
    ) {
        // Fast-path 1: Redis cache hit — exclusivo para faixas APPROVED no Setlist
        if (redisStreamPublisher.hasCachedChart(sha256)) {
            return Optional.of(new IngestResult(
                    new TrackUploadResponse(
                            sha256,
                            null,
                            AnalysisJobStatus.COMPLETED.name(),
                            true,
                            true,
                            title,
                            artist,
                            null,
                            chartUrl(sha256),
                            ModerationStatus.APPROVED.name(),
                            null
                    ),
                    true
            ));
        }

        // Fast-path 2: Beatmap já pronto no PostgreSQL
        Optional<String> existingChart = beatmapRepository.findChartJsonByTrackSha256(sha256);
        if (existingChart.isPresent()) {
            TrackEntity existingTrack = trackRepository.findBySha256(sha256).orElse(null);
            ModerationStatus existingStatus = existingTrack != null && existingTrack.moderationStatus() != null
                    ? existingTrack.moderationStatus()
                    : ModerationStatus.APPROVED;

            if (existingStatus == ModerationStatus.REJECTED) {
                throw new TrackModerationException(
                        HttpStatus.FORBIDDEN,
                        "TRACK_BLOCKED",
                        "Este áudio foi recusado pela curadoria."
                );
            }

            if (existingStatus == ModerationStatus.PENDING_REVIEW && isAdmin) {
                trackRepository.approveTrack(sha256);
                existingStatus = ModerationStatus.APPROVED;
            }

            if (existingStatus == ModerationStatus.APPROVED) {
                redisStreamPublisher.cacheChartJson(sha256, existingChart.get());
            }

            String resolvedTitle = existingTrack != null ? existingTrack.title() : title;
            String resolvedArtist = existingTrack != null ? existingTrack.artist() : artist;
            UUID completedJobId = analysisJobRepository.findLatestByTrackSha256(sha256)
                    .filter(job -> job.status() == AnalysisJobStatus.COMPLETED)
                    .map(AnalysisJobEntity::id)
                    .orElse(null);
            String token = (existingStatus == ModerationStatus.PENDING_REVIEW)
                    ? issueSessionChartToken(sha256)
                    : null;

            return Optional.of(new IngestResult(
                    new TrackUploadResponse(
                            sha256,
                            completedJobId,
                            AnalysisJobStatus.COMPLETED.name(),
                            true,
                            false,
                            resolvedTitle,
                            resolvedArtist,
                            null,
                            chartUrl(sha256),
                            existingStatus.name(),
                            token
                    ),
                    true
            ));
        }

        // Fast-path 3: Job já ativo (QUEUED/PROCESSING) — reaproveita sem duplicar processamento
        Optional<AnalysisJobEntity> activeJob = analysisJobRepository.findActiveByTrackSha256(sha256);
        if (activeJob.isPresent()) {
            return Optional.of(deduplicatedActiveResult(sha256, activeJob.get(), title, artist, isAdmin));
        }

        return Optional.empty();
    }

    private IngestResult resolveConcurrentUploadRace(
            String sha256,
            String title,
            String artist,
            boolean isAdmin,
            DuplicateKeyException raceEx
    ) {
        log.info("Concurrent upload deduplicated via uq_analysis_jobs_active_track for {}", sha256);

        Optional<String> finishedChart = beatmapRepository.findChartJsonByTrackSha256(sha256);
        if (finishedChart.isPresent()) {
            TrackEntity existingTrack = trackRepository.findBySha256(sha256).orElse(null);
            ModerationStatus status = existingTrack != null && existingTrack.moderationStatus() != null
                    ? existingTrack.moderationStatus()
                    : ModerationStatus.APPROVED;
            if (status == ModerationStatus.APPROVED) {
                redisStreamPublisher.cacheChartJson(sha256, finishedChart.get());
            }
            String token = (status == ModerationStatus.PENDING_REVIEW) ? issueSessionChartToken(sha256) : null;
            return new IngestResult(
                    new TrackUploadResponse(
                            sha256,
                            null,
                            AnalysisJobStatus.COMPLETED.name(),
                            true,
                            false,
                            title,
                            artist,
                            null,
                            chartUrl(sha256),
                            status.name(),
                            token
                    ),
                    true
            );
        }

        return analysisJobRepository.findActiveByTrackSha256(sha256)
                .map(existing -> deduplicatedActiveResult(sha256, existing, title, artist, isAdmin))
                .orElseThrow(() -> raceEx);
    }

    private IngestResult deduplicatedActiveResult(
            String sha256,
            AnalysisJobEntity activeJob,
            String fallbackTitle,
            String fallbackArtist,
            boolean isAdmin
    ) {
        TrackEntity existingTrack = trackRepository.findBySha256(sha256).orElse(null);
        String resolvedTitle = existingTrack != null ? existingTrack.title() : fallbackTitle;
        String resolvedArtist = existingTrack != null ? existingTrack.artist() : fallbackArtist;
        ModerationStatus status = existingTrack != null && existingTrack.moderationStatus() != null
                ? existingTrack.moderationStatus()
                : (moderationProperties.requireApproval() && !isAdmin
                        ? ModerationStatus.PENDING_REVIEW
                        : ModerationStatus.APPROVED);
        if (status == ModerationStatus.PENDING_REVIEW && isAdmin && existingTrack != null) {
            trackRepository.approveTrack(sha256);
            status = ModerationStatus.APPROVED;
        }
        String token = (status == ModerationStatus.PENDING_REVIEW) ? issueSessionChartToken(sha256) : null;

        return new IngestResult(
                new TrackUploadResponse(
                        sha256,
                        activeJob.id(),
                        activeJob.status().name(),
                        true,
                        false,
                        resolvedTitle,
                        resolvedArtist,
                        streamUrl(activeJob.id()),
                        chartUrl(sha256),
                        status.name(),
                        token
                ),
                false
        );
    }

    private String issueSessionChartToken(String sha256) {
        return chartAccessTokenService != null ? chartAccessTokenService.issueToken(sha256) : null;
    }

    private void compensateFailedQueuePublish(UUID jobId, RuntimeException publishEx) {
        try {
            analysisJobRepository.markFailed(
                    jobId,
                    "QUEUE_PUBLISH_FAILED",
                    publishEx.getMessage()
            );
            log.warn("Compensated failed Redis XADD by marking job {} as FAILED", jobId);
        } catch (Exception compEx) {
            log.error("Failed to compensate job {} after Redis XADD failure", jobId, compEx);
        }
    }

    public static String streamUrl(UUID jobId) {
        return "/api/jobs/" + jobId + "/stream";
    }

    public static String chartUrl(String sha256) {
        return "/api/tracks/" + sha256 + "/chart";
    }

    public static String audioUrl(String sha256) {
        return "/api/tracks/" + sha256 + "/audio";
    }
}
