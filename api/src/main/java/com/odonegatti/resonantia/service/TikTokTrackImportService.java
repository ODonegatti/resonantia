package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.ModerationProperties;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.config.TikTokImportProperties;
import com.odonegatti.resonantia.dto.MediaImportResponse;
import com.odonegatti.resonantia.dto.TrackUploadResponse;
import com.odonegatti.resonantia.exception.AudioSanitizationException;
import com.odonegatti.resonantia.exception.ExternalMediaImportException;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.exception.TrackModerationException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.model.MediaImportEntity;
import com.odonegatti.resonantia.model.MediaImportStatus;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import com.odonegatti.resonantia.repository.BlockedTrackRepository;
import com.odonegatti.resonantia.repository.MediaImportRepository;
import com.odonegatti.resonantia.repository.TrackRepository;
import com.odonegatti.resonantia.validation.TikTokUrlValidator;
import jakarta.annotation.PreDestroy;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.multipart.MaxUploadSizeExceededException;

import java.time.Instant;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

@Service
public class TikTokTrackImportService {

    private static final Logger log = LoggerFactory.getLogger(TikTokTrackImportService.class);
    private static final int MAX_CONCURRENT_EXTRACTIONS = 4;
    private static final ModerationProperties DEFAULT_MODERATION =
            new ModerationProperties(false, true, 50, "", 7_200L);

    private final TikTokImportProperties tiktokProperties;
    private final ResonantiaProperties resonantiaProperties;
    private final TikTokAudioExtractorClient extractorClient;
    private final TrackIngestionService trackIngestionService;
    private final MediaImportRepository mediaImportRepository;
    private final TrackRepository trackRepository;
    private final AnalysisJobRepository analysisJobRepository;
    private final BlockedTrackRepository blockedTrackRepository;
    private final ModerationProperties moderationProperties;
    private final ChartAccessTokenService chartAccessTokenService;
    private final Executor asyncExecutor;
    private final ExecutorService ownedExecutorService;

    @Autowired
    public TikTokTrackImportService(
            TikTokImportProperties tiktokProperties,
            ResonantiaProperties resonantiaProperties,
            TikTokAudioExtractorClient extractorClient,
            TrackIngestionService trackIngestionService,
            ObjectProvider<MediaImportRepository> mediaImportRepositoryProvider,
            ObjectProvider<TrackRepository> trackRepositoryProvider,
            ObjectProvider<AnalysisJobRepository> analysisJobRepositoryProvider,
            ObjectProvider<BlockedTrackRepository> blockedTrackRepositoryProvider,
            ObjectProvider<ModerationProperties> moderationPropertiesProvider,
            ObjectProvider<ChartAccessTokenService> chartAccessTokenServiceProvider
    ) {
        this.tiktokProperties = tiktokProperties;
        this.resonantiaProperties = resonantiaProperties;
        this.extractorClient = extractorClient;
        this.trackIngestionService = trackIngestionService;
        this.mediaImportRepository = mediaImportRepositoryProvider != null ? mediaImportRepositoryProvider.getIfAvailable() : null;
        this.trackRepository = trackRepositoryProvider != null ? trackRepositoryProvider.getIfAvailable() : null;
        this.analysisJobRepository = analysisJobRepositoryProvider != null ? analysisJobRepositoryProvider.getIfAvailable() : null;
        this.blockedTrackRepository = blockedTrackRepositoryProvider != null ? blockedTrackRepositoryProvider.getIfAvailable() : null;
        this.moderationProperties = moderationPropertiesProvider != null && moderationPropertiesProvider.getIfAvailable() != null
                ? moderationPropertiesProvider.getIfAvailable()
                : DEFAULT_MODERATION;
        this.chartAccessTokenService = chartAccessTokenServiceProvider != null ? chartAccessTokenServiceProvider.getIfAvailable() : null;
        this.ownedExecutorService = Executors.newFixedThreadPool(MAX_CONCURRENT_EXTRACTIONS, r -> {
            Thread t = new Thread(r, "tiktok-import-worker");
            t.setDaemon(true);
            return t;
        });
        this.asyncExecutor = this.ownedExecutorService;
    }

    public TikTokTrackImportService(
            TikTokImportProperties tiktokProperties,
            ResonantiaProperties resonantiaProperties,
            TikTokAudioExtractorClient extractorClient,
            TrackIngestionService trackIngestionService
    ) {
        this(
                tiktokProperties,
                resonantiaProperties,
                extractorClient,
                trackIngestionService,
                null,
                null,
                null,
                null,
                DEFAULT_MODERATION,
                null,
                Runnable::run
        );
    }

    TikTokTrackImportService(
            TikTokImportProperties tiktokProperties,
            ResonantiaProperties resonantiaProperties,
            TikTokAudioExtractorClient extractorClient,
            TrackIngestionService trackIngestionService,
            MediaImportRepository mediaImportRepository,
            TrackRepository trackRepository,
            AnalysisJobRepository analysisJobRepository,
            BlockedTrackRepository blockedTrackRepository,
            ModerationProperties moderationProperties,
            ChartAccessTokenService chartAccessTokenService,
            Executor asyncExecutor
    ) {
        this.tiktokProperties = tiktokProperties;
        this.resonantiaProperties = resonantiaProperties;
        this.extractorClient = extractorClient;
        this.trackIngestionService = trackIngestionService;
        this.mediaImportRepository = mediaImportRepository;
        this.trackRepository = trackRepository;
        this.analysisJobRepository = analysisJobRepository;
        this.blockedTrackRepository = blockedTrackRepository;
        this.moderationProperties = moderationProperties != null ? moderationProperties : DEFAULT_MODERATION;
        this.chartAccessTokenService = chartAccessTokenService;
        this.ownedExecutorService = null;
        this.asyncExecutor = asyncExecutor != null ? asyncExecutor : Runnable::run;
    }

    @PreDestroy
    void shutdownExecutor() {
        if (ownedExecutorService != null) {
            ownedExecutorService.shutdown();
        }
    }

    public MediaImportResponse startAsyncTikTokImport(
            String rawUrl,
            String customTitle,
            String customArtist,
            boolean isAdmin
    ) {
        assertFeatureEnabled();
        if (!isAdmin && !moderationProperties.communityUploadsEnabled()) {
            throw new TrackModerationException(
                    HttpStatus.FORBIDDEN,
                    "COMMUNITY_UPLOADS_DISABLED",
                    "Envios da comunidade estão desabilitados nesta instância."
            );
        }

        String canonicalUrl = TikTokUrlValidator.normalizeAndValidate(rawUrl);
        String canonicalMediaKey = AdminModerationService.extractCanonicalMediaKey(canonicalUrl);
        if (canonicalMediaKey != null
                && blockedTrackRepository != null
                && blockedTrackRepository.isExternalMediaKeyBlocked(canonicalMediaKey)) {
            throw new TrackModerationException(
                    HttpStatus.FORBIDDEN,
                    "TRACK_BLOCKED",
                    "Este conteúdo do TikTok foi bloqueado pela curadoria."
            );
        }

        if (!isAdmin
                && moderationProperties.requireApproval()
                && trackRepository != null
                && trackRepository.countPendingReview() >= moderationProperties.maxPendingTracks()) {
            throw new TrackModerationException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "MODERATION_QUEUE_FULL",
                    "Fila de revisão da curadoria cheia no momento. Tente novamente mais tarde."
            );
        }

        String normalizedTitle = trimToNull(customTitle, 160);
        String normalizedArtist = trimToNull(customArtist, 160);

        if (mediaImportRepository == null) {
            TrackIngestionService.IngestResult syncResult =
                    importFromTikTokUrl(canonicalUrl, normalizedTitle, normalizedArtist, isAdmin);
            return fromSyncIngestResult(UUID.randomUUID(), syncResult);
        }

        if (canonicalMediaKey != null) {
            Optional<MediaImportEntity> active = mediaImportRepository.findActiveByCanonicalMediaKey(canonicalMediaKey);
            if (active.isPresent()) {
                return buildImportResponse(active.get(), isAdmin);
            }
        }

        UUID importId = UUID.randomUUID();
        MediaImportEntity created = mediaImportRepository.insertFetching(
                importId,
                "TIKTOK",
                canonicalUrl,
                canonicalMediaKey,
                normalizedTitle,
                normalizedArtist,
                isAdmin
        );

        asyncExecutor.execute(() -> processAsyncImport(importId, canonicalUrl, normalizedTitle, normalizedArtist, isAdmin));
        return buildImportResponse(created, isAdmin);
    }

    public MediaImportResponse getImportStatus(UUID importId, boolean isAdmin) {
        if (mediaImportRepository == null) {
            throw new ResourceNotFoundException("MediaImport", importId.toString());
        }
        MediaImportEntity entity = mediaImportRepository.findById(importId)
                .orElseThrow(() -> new ResourceNotFoundException("MediaImport", importId.toString()));
        return buildImportResponse(entity, isAdmin);
    }

    void processAsyncImport(
            UUID importId,
            String canonicalUrl,
            String customTitle,
            String customArtist,
            boolean isAdmin
    ) {
        try {
            TrackIngestionService.IngestResult result =
                    importFromTikTokUrl(canonicalUrl, customTitle, customArtist, isAdmin);
            TrackUploadResponse resp = result.response();
            MediaImportStatus nextStatus = result.readyImmediately()
                    ? MediaImportStatus.COMPLETED
                    : MediaImportStatus.QUEUED;
            mediaImportRepository.updateLinkedJob(importId, nextStatus, resp.trackSha256(), resp.jobId());
        } catch (ExternalMediaImportException ex) {
            log.info("Async TikTok import {} failed ({}): {}", importId, ex.getErrorCode(), ex.getMessage());
            mediaImportRepository.markFailed(importId, ex.getErrorCode(), ex.getMessage());
        } catch (TrackModerationException ex) {
            log.info("Async TikTok import {} blocked/moderated ({}): {}", importId, ex.getErrorCode(), ex.getMessage());
            mediaImportRepository.markFailed(importId, ex.getErrorCode(), ex.getMessage());
        } catch (AudioSanitizationException ex) {
            log.info("Async TikTok import {} rejected by CDR ({}): {}", importId, ex.getErrorCode(), ex.getMessage());
            mediaImportRepository.markFailed(importId, ex.getErrorCode(), ex.getMessage());
        } catch (MaxUploadSizeExceededException ex) {
            mediaImportRepository.markFailed(
                    importId,
                    "TIKTOK_FILE_TOO_LARGE",
                    "O áudio extraído excede o tamanho máximo permitido."
            );
        } catch (Exception ex) {
            log.error("Unexpected async TikTok import failure for {}", importId, ex);
            mediaImportRepository.markFailed(
                    importId,
                    "TIKTOK_EXTRACTION_FAILED",
                    "Falha inesperada ao processar o link do TikTok."
            );
        }
    }

    public TrackIngestionService.IngestResult importFromTikTokUrl(
            String rawUrl,
            String customTitle,
            String customArtist
    ) {
        return importFromTikTokUrl(rawUrl, customTitle, customArtist, false);
    }

    public TrackIngestionService.IngestResult importFromTikTokUrl(
            String rawUrl,
            String customTitle,
            String customArtist,
            boolean isAdmin
    ) {
        assertFeatureEnabled();
        String canonicalUrl = TikTokUrlValidator.normalizeAndValidate(rawUrl);

        TikTokAudioExtractorClient.ExtractedAudio extracted = extractorClient.extractAudio(
                canonicalUrl,
                resonantiaProperties.storage().maxUploadSizeBytes(),
                tiktokProperties.maxDurationSeconds()
        );

        String resolvedTitle = hasText(customTitle)
                ? customTitle.trim()
                : (hasText(extracted.detectedTitle()) ? extracted.detectedTitle().trim() : "TikTok Track");
        String resolvedArtist = hasText(customArtist)
                ? customArtist.trim()
                : (hasText(extracted.detectedArtist()) ? extracted.detectedArtist().trim() : "TikTok Import");
        String filename = hasText(extracted.originalFilename())
                ? extracted.originalFilename().trim()
                : "tiktok_audio.mp3";
        String contentType = hasText(extracted.contentType())
                ? extracted.contentType().trim()
                : "audio/mpeg";

        InMemoryAudioMultipartFile multipartFile = new InMemoryAudioMultipartFile(
                "file",
                filename,
                contentType,
                extracted.audioBytes()
        );

        TrackSourceType sourceType = isAdmin ? TrackSourceType.ADMIN_TIKTOK : TrackSourceType.COMMUNITY_TIKTOK;
        return trackIngestionService.ingest(multipartFile, resolvedTitle, resolvedArtist, isAdmin, sourceType, canonicalUrl);
    }

    private MediaImportResponse buildImportResponse(MediaImportEntity entity, boolean isAdmin) {
        MediaImportStatus status = entity.status();
        UUID jobId = entity.analysisJobId();
        String sha256 = entity.trackSha256();
        String jobStatus = null;
        String errorCode = entity.errorCode();
        String errorMessage = entity.errorMessage();

        if (status == MediaImportStatus.QUEUED && jobId != null && analysisJobRepository != null) {
            Optional<AnalysisJobEntity> jobOpt = analysisJobRepository.findById(jobId);
            if (jobOpt.isPresent()) {
                AnalysisJobEntity job = jobOpt.get();
                jobStatus = job.status().name();
                if (job.status() == AnalysisJobStatus.COMPLETED) {
                    status = MediaImportStatus.COMPLETED;
                    mediaImportRepository.updateLinkedJob(entity.id(), MediaImportStatus.COMPLETED, sha256, jobId);
                } else if (job.status() == AnalysisJobStatus.FAILED) {
                    status = MediaImportStatus.FAILED;
                    errorCode = job.errorCode() != null ? job.errorCode() : "WORKER_FAILED";
                    errorMessage = job.errorMessage() != null ? job.errorMessage() : "Falha ao gerar mapa da música.";
                    mediaImportRepository.markFailed(entity.id(), errorCode, errorMessage);
                }
            }
        } else if (status == MediaImportStatus.COMPLETED) {
            jobStatus = AnalysisJobStatus.COMPLETED.name();
        } else if (status == MediaImportStatus.QUEUED) {
            jobStatus = AnalysisJobStatus.QUEUED.name();
        }

        String resolvedTitle = entity.requestedTitle();
        String resolvedArtist = entity.requestedArtist();
        String moderationStatus = null;
        String chartAccessToken = null;

        if (sha256 != null && !sha256.isBlank() && trackRepository != null) {
            Optional<TrackEntity> trackOpt = trackRepository.findBySha256(sha256);
            if (trackOpt.isPresent()) {
                TrackEntity track = trackOpt.get();
                resolvedTitle = track.title();
                resolvedArtist = track.artist();
                ModerationStatus modStatus = track.moderationStatus() != null
                        ? track.moderationStatus()
                        : ModerationStatus.APPROVED;
                moderationStatus = modStatus.name();
                if (modStatus == ModerationStatus.REJECTED && !isAdmin) {
                    status = MediaImportStatus.FAILED;
                    errorCode = "TRACK_BLOCKED";
                    errorMessage = "Este áudio foi bloqueado pela curadoria.";
                } else if (modStatus == ModerationStatus.PENDING_REVIEW && chartAccessTokenService != null) {
                    chartAccessToken = chartAccessTokenService.issueToken(sha256);
                }
            }
        }

        String streamUrl = (jobId != null && status == MediaImportStatus.QUEUED)
                ? TrackIngestionService.streamUrl(jobId)
                : null;
        String chartUrl = (sha256 != null && !sha256.isBlank())
                ? TrackIngestionService.chartUrl(sha256)
                : null;

        return new MediaImportResponse(
                entity.id(),
                status.name(),
                entity.sourceType(),
                sha256,
                jobId,
                jobStatus,
                resolvedTitle,
                resolvedArtist,
                streamUrl,
                chartUrl,
                importStatusUrl(entity.id()),
                moderationStatus,
                chartAccessToken,
                errorCode,
                errorMessage,
                entity.updatedAt() != null ? entity.updatedAt() : Instant.now()
        );
    }

    private MediaImportResponse fromSyncIngestResult(UUID importId, TrackIngestionService.IngestResult result) {
        TrackUploadResponse resp = result.response();
        MediaImportStatus status = result.readyImmediately()
                ? MediaImportStatus.COMPLETED
                : MediaImportStatus.QUEUED;
        return new MediaImportResponse(
                importId,
                status.name(),
                "TIKTOK",
                resp.trackSha256(),
                resp.jobId(),
                resp.status(),
                resp.title(),
                resp.artist(),
                resp.streamUrl(),
                resp.chartUrl(),
                importStatusUrl(importId),
                resp.moderationStatus(),
                resp.chartAccessToken(),
                null,
                null,
                Instant.now()
        );
    }

    private void assertFeatureEnabled() {
        if (!tiktokProperties.enabled()) {
            throw new ExternalMediaImportException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "TIKTOK_IMPORT_DISABLED",
                    "Importação de áudio via link do TikTok está desabilitada nesta instância."
            );
        }
    }

    public static String importStatusUrl(UUID importId) {
        return "/api/imports/" + importId;
    }

    private static boolean hasText(String value) {
        return value != null && !value.isBlank();
    }

    private static String trimToNull(String value, int maxLen) {
        if (value == null || value.isBlank()) {
            return null;
        }
        String trimmed = value.trim();
        return trimmed.length() <= maxLen ? trimmed : trimmed.substring(0, maxLen);
    }
}
