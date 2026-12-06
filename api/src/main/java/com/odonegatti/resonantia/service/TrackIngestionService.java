package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.dto.TrackUploadResponse;
import com.odonegatti.resonantia.exception.QueuePublishException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import com.odonegatti.resonantia.repository.BeatmapRepository;
import com.odonegatti.resonantia.repository.TrackRepository;
import com.odonegatti.resonantia.validation.AudioUploadValidator;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.support.TransactionTemplate;
import org.springframework.web.multipart.MultipartFile;

import java.util.Optional;
import java.util.UUID;

@Service
public class TrackIngestionService {

    private static final Logger log = LoggerFactory.getLogger(TrackIngestionService.class);

    private final AudioStorageService audioStorageService;
    private final AudioUploadValidator uploadValidator;
    private final TrackRepository trackRepository;
    private final AnalysisJobRepository analysisJobRepository;
    private final BeatmapRepository beatmapRepository;
    private final RedisStreamPublisher redisStreamPublisher;
    private final TransactionTemplate transactionTemplate;

    public TrackIngestionService(
            AudioStorageService audioStorageService,
            AudioUploadValidator uploadValidator,
            TrackRepository trackRepository,
            AnalysisJobRepository analysisJobRepository,
            BeatmapRepository beatmapRepository,
            RedisStreamPublisher redisStreamPublisher,
            TransactionTemplate transactionTemplate
    ) {
        this.audioStorageService = audioStorageService;
        this.uploadValidator = uploadValidator;
        this.trackRepository = trackRepository;
        this.analysisJobRepository = analysisJobRepository;
        this.beatmapRepository = beatmapRepository;
        this.redisStreamPublisher = redisStreamPublisher;
        this.transactionTemplate = transactionTemplate;
    }

    public record IngestResult(TrackUploadResponse response, boolean readyImmediately) {
    }

    public IngestResult ingest(MultipartFile file, String rawTitle, String rawArtist) {
        AudioStorageService.InspectedUpload inspected = audioStorageService.inspectAndHash(file);
        String sha256 = inspected.sha256();
        String title = uploadValidator.sanitizeTitle(rawTitle, inspected.originalFilename());
        String artist = uploadValidator.sanitizeArtist(rawArtist);

        // Fast-path 1: Redis cache hit — zero disk write em /data/uploads e zero round-trip no PostgreSQL
        if (redisStreamPublisher.hasCachedChart(sha256)) {
            return new IngestResult(
                    new TrackUploadResponse(
                            sha256,
                            null,
                            AnalysisJobStatus.COMPLETED.name(),
                            true,
                            true,
                            title,
                            artist,
                            null,
                            chartUrl(sha256)
                    ),
                    true
            );
        }

        // Fast-path 2: Beatmap já pronto no PostgreSQL — reaquece Redis e devolve 200 OK
        Optional<String> existingChart = beatmapRepository.findChartJsonByTrackSha256(sha256);
        if (existingChart.isPresent()) {
            redisStreamPublisher.cacheChartJson(sha256, existingChart.get());
            TrackEntity existingTrack = trackRepository.findBySha256(sha256).orElse(null);
            String resolvedTitle = existingTrack != null ? existingTrack.title() : title;
            String resolvedArtist = existingTrack != null ? existingTrack.artist() : artist;
            UUID completedJobId = analysisJobRepository.findLatestByTrackSha256(sha256)
                    .filter(job -> job.status() == AnalysisJobStatus.COMPLETED)
                    .map(AnalysisJobEntity::id)
                    .orElse(null);
            return new IngestResult(
                    new TrackUploadResponse(
                            sha256,
                            completedJobId,
                            AnalysisJobStatus.COMPLETED.name(),
                            true,
                            false,
                            resolvedTitle,
                            resolvedArtist,
                            null,
                            chartUrl(sha256)
                    ),
                    true
            );
        }

        // Fast-path 3: Job já ativo (QUEUED/PROCESSING) — reaproveita sem duplicar processamento
        Optional<AnalysisJobEntity> activeJob = analysisJobRepository.findActiveByTrackSha256(sha256);
        if (activeJob.isPresent()) {
            return deduplicatedActiveResult(sha256, activeJob.get(), title, artist);
        }

        // Caminho novo / reprocessamento pós-FAILED:
        // 1. Gravação atômica em /data/uploads ANTES do banco e do stream
        String relativePath = audioStorageService.storeAtomically(file, inspected);

        // 2. Commit explícito no PostgreSQL ANTES do XADD (evita worker ler job antes do commit)
        AnalysisJobEntity createdJob;
        try {
            createdJob = transactionTemplate.execute(status -> {
                TrackEntity track = new TrackEntity(
                        sha256,
                        title,
                        artist,
                        inspected.originalFilename(),
                        inspected.format().contentType(),
                        inspected.sizeBytes(),
                        null,
                        null,
                        relativePath,
                        null
                );
                trackRepository.insertIfAbsent(track);
                return analysisJobRepository.insertQueued(UUID.randomUUID(), sha256);
            });
        } catch (DuplicateKeyException raceEx) {
            return resolveConcurrentUploadRace(sha256, title, artist, raceEx);
        }

        if (createdJob == null) {
            throw new IllegalStateException("Transaction failed to create queued analysis job for " + sha256);
        }

        // 3. Publicação pós-commit no Redis Stream com ação compensatória em falha
        try {
            String streamMessageId = redisStreamPublisher.publishTrackAnalysisJob(
                    createdJob.id(),
                    sha256,
                    relativePath,
                    title,
                    artist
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
                        chartUrl(sha256)
                ),
                false
        );
    }

    private IngestResult resolveConcurrentUploadRace(
            String sha256,
            String title,
            String artist,
            DuplicateKeyException raceEx
    ) {
        log.info("Concurrent upload deduplicated via uq_analysis_jobs_active_track for {}", sha256);

        Optional<String> finishedChart = beatmapRepository.findChartJsonByTrackSha256(sha256);
        if (finishedChart.isPresent()) {
            redisStreamPublisher.cacheChartJson(sha256, finishedChart.get());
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
                            chartUrl(sha256)
                    ),
                    true
            );
        }

        return analysisJobRepository.findActiveByTrackSha256(sha256)
                .map(existing -> deduplicatedActiveResult(sha256, existing, title, artist))
                .orElseThrow(() -> raceEx);
    }

    private IngestResult deduplicatedActiveResult(
            String sha256,
            AnalysisJobEntity activeJob,
            String fallbackTitle,
            String fallbackArtist
    ) {
        TrackEntity existingTrack = trackRepository.findBySha256(sha256).orElse(null);
        String resolvedTitle = existingTrack != null ? existingTrack.title() : fallbackTitle;
        String resolvedArtist = existingTrack != null ? existingTrack.artist() : fallbackArtist;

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
                        chartUrl(sha256)
                ),
                false
        );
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
