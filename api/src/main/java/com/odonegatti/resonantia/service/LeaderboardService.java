package com.odonegatti.resonantia.service;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.dto.LeaderboardEntryDto;
import com.odonegatti.resonantia.dto.LeaderboardPageResponse;
import com.odonegatti.resonantia.dto.SubmitRunRequest;
import com.odonegatti.resonantia.dto.SubmitRunResponse;
import com.odonegatti.resonantia.exception.AnalysisConflictException;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.exception.TrackModerationException;
import com.odonegatti.resonantia.model.AnalysisJobEntity;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.PlayerBestRun;
import com.odonegatti.resonantia.model.RunEntity;
import com.odonegatti.resonantia.model.TrackEntity;
import org.springframework.http.HttpStatus;
import com.odonegatti.resonantia.repository.AnalysisJobRepository;
import com.odonegatti.resonantia.repository.BeatmapRepository;
import com.odonegatti.resonantia.repository.RunRepository;
import com.odonegatti.resonantia.repository.TrackRepository;
import com.odonegatti.resonantia.validation.Sha256Validator;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataAccessException;
import org.springframework.stereotype.Service;

import java.math.RoundingMode;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

@Service
public class LeaderboardService {

    private static final Logger log = LoggerFactory.getLogger(LeaderboardService.class);

    private final TrackRepository trackRepository;
    private final BeatmapRepository beatmapRepository;
    private final AnalysisJobRepository analysisJobRepository;
    private final RunRepository runRepository;
    private final LeaderboardRedisStore redisStore;
    private final ObjectMapper objectMapper;
    private final ResonantiaProperties properties;

    public LeaderboardService(
            TrackRepository trackRepository,
            BeatmapRepository beatmapRepository,
            AnalysisJobRepository analysisJobRepository,
            RunRepository runRepository,
            LeaderboardRedisStore redisStore,
            ObjectMapper objectMapper,
            ResonantiaProperties properties
    ) {
        this.trackRepository = trackRepository;
        this.beatmapRepository = beatmapRepository;
        this.analysisJobRepository = analysisJobRepository;
        this.runRepository = runRepository;
        this.redisStore = redisStore;
        this.objectMapper = objectMapper;
        this.properties = properties;
    }

    public record LeaderboardQueryResult(LeaderboardPageResponse response, String cacheStatus) {
    }

    public SubmitRunResponse submitRun(String rawSha256, SubmitRunRequest request) {
        String sha256 = Sha256Validator.normalizeAndValidate(rawSha256);
        ensureBeatmapReadyForRuns(sha256);

        String telemetryJsonText = serializeAndValidateTelemetry(request.telemetryJson());

        RunEntity toInsert = new RunEntity(
                UUID.randomUUID(),
                sha256,
                request.playerTag().trim(),
                request.score(),
                request.accuracy().setScale(2, RoundingMode.HALF_UP),
                request.maxCombo(),
                request.perfectCount(),
                request.greatCount(),
                request.offBeatCount(),
                telemetryJsonText,
                null
        );
        RunEntity persisted = runRepository.insert(toInsert);

        LeaderboardRedisStore.AtomicUpdateResult redisResult = redisStore.updateIfWarm(sha256, persisted);
        if (redisResult.warm()) {
            return new SubmitRunResponse(
                    persisted.id(),
                    sha256,
                    persisted.playerTag(),
                    persisted.score(),
                    redisResult.bestScore(),
                    redisResult.rank(),
                    redisResult.personalBest(),
                    persisted.createdAt()
            );
        }

        // Cache frio ou Redis indisponível: lê ranking completo via índice idx_runs_track_player_best
        // evitando corrupção de cache parcial no ZSET.
        List<PlayerBestRun> allBest = runRepository.findAllPlayerBestRuns(sha256);
        if (!redisResult.redisUnavailable()) {
            redisStore.warmLeaderboard(sha256, allBest);
        }

        long rank = 1L;
        int bestScore = persisted.score();
        boolean personalBest = true;
        for (int i = 0; i < allBest.size(); i++) {
            PlayerBestRun entry = allBest.get(i);
            if (entry.playerTag().equals(persisted.playerTag())) {
                rank = i + 1L;
                bestScore = entry.score();
                personalBest = entry.runId().equals(persisted.id());
                break;
            }
        }

        return new SubmitRunResponse(
                persisted.id(),
                sha256,
                persisted.playerTag(),
                persisted.score(),
                bestScore,
                rank,
                personalBest,
                persisted.createdAt()
        );
    }

    public LeaderboardQueryResult getLeaderboard(String rawSha256, int page, Integer rawSize) {
        String sha256 = Sha256Validator.normalizeAndValidate(rawSha256);
        int size = resolveAndValidateSize(rawSize);
        if (page < 0) {
            throw new IllegalArgumentException("page must be >= 0");
        }

        boolean redisUnavailable = false;
        try {
            Optional<LeaderboardPageResponse> cachedPage = redisStore.readPageIfWarm(sha256, page, size);
            if (cachedPage.isPresent()) {
                return new LeaderboardQueryResult(cachedPage.get(), BeatmapQueryService.CACHE_HIT);
            }
        } catch (DataAccessException ex) {
            redisUnavailable = true;
            log.warn("Redis unavailable during leaderboard query for {}; degrading to PostgreSQL: {}", sha256, ex.getMessage());
        }

        if (!trackRepository.isApprovedBySha256(sha256)) {
            throw new ResourceNotFoundException("Track", sha256);
        }

        if (!redisUnavailable) {
            List<PlayerBestRun> allBest = runRepository.findAllPlayerBestRuns(sha256);
            redisStore.warmLeaderboard(sha256, allBest);
            return new LeaderboardQueryResult(
                    slicePage(sha256, allBest, page, size),
                    BeatmapQueryService.CACHE_MISS
            );
        }

        long totalPlayers = runRepository.countDistinctPlayers(sha256);
        int totalPages = totalPlayers == 0 ? 0 : (int) Math.ceil((double) totalPlayers / size);
        long offsetLong = (long) page * size;
        if (totalPlayers == 0 || offsetLong >= totalPlayers || offsetLong > Integer.MAX_VALUE) {
            return new LeaderboardQueryResult(
                    new LeaderboardPageResponse(sha256, page, size, totalPlayers, totalPages, List.of()),
                    BeatmapQueryService.CACHE_BYPASS
            );
        }

        List<PlayerBestRun> dbPage = runRepository.findLeaderboardPage(sha256, size, (int) offsetLong);
        List<LeaderboardEntryDto> entries = toEntries(dbPage, offsetLong);
        return new LeaderboardQueryResult(
                new LeaderboardPageResponse(sha256, page, size, totalPlayers, totalPages, entries),
                BeatmapQueryService.CACHE_BYPASS
        );
    }

    private void ensureBeatmapReadyForRuns(String sha256) {
        Optional<TrackEntity> trackOpt = trackRepository.findBySha256(sha256);
        if (trackOpt.isPresent()) {
            ModerationStatus status = trackOpt.get().moderationStatus() != null
                    ? trackOpt.get().moderationStatus()
                    : ModerationStatus.APPROVED;
            if (status == ModerationStatus.REJECTED) {
                throw new ResourceNotFoundException("Track", sha256);
            }
            if (status != ModerationStatus.APPROVED) {
                throw new TrackModerationException(
                        HttpStatus.FORBIDDEN,
                        "TRACK_NOT_APPROVED",
                        "Apenas músicas aprovadas no Setlist aceitam pontuação no ranking."
                );
            }
        }
        if (beatmapRepository.existsByTrackSha256(sha256)) {
            return;
        }
        Optional<AnalysisJobEntity> activeJob = analysisJobRepository.findActiveByTrackSha256(sha256);
        if (activeJob.isPresent()) {
            AnalysisJobEntity job = activeJob.get();
            throw new AnalysisConflictException(
                    "Cannot submit run while beatmap analysis is " + job.status().name(),
                    job.id(),
                    sha256,
                    job.status(),
                    TrackIngestionService.streamUrl(job.id())
            );
        }
        if (trackRepository.existsBySha256(sha256)) {
            throw new AnalysisConflictException(
                    "Track exists but does not have a completed beatmap yet",
                    null,
                    sha256,
                    null,
                    null
            );
        }
        throw new ResourceNotFoundException("Track", sha256);
    }

    private int resolveAndValidateSize(Integer rawSize) {
        int size = rawSize != null ? rawSize : properties.leaderboard().defaultPageSize();
        int maxSize = properties.leaderboard().maxPageSize();
        if (size < 1 || size > maxSize) {
            throw new IllegalArgumentException("size must be between 1 and " + maxSize);
        }
        return size;
    }

    private String serializeAndValidateTelemetry(Map<String, Object> telemetry) {
        if (telemetry == null) {
            return null;
        }
        try {
            String json = objectMapper.writeValueAsString(telemetry);
            int byteSize = json.getBytes(StandardCharsets.UTF_8).length;
            int maxBytes = properties.runs().maxTelemetryBytes();
            if (byteSize > maxBytes) {
                throw new IllegalArgumentException(
                        "telemetryJson exceeds maximum allowed size of " + maxBytes + " bytes"
                );
            }
            return json;
        } catch (JsonProcessingException ex) {
            throw new IllegalArgumentException("telemetryJson could not be serialized as JSON object", ex);
        }
    }

    private static LeaderboardPageResponse slicePage(
            String sha256,
            List<PlayerBestRun> allBest,
            int page,
            int size
    ) {
        long totalPlayers = allBest.size();
        int totalPages = totalPlayers == 0 ? 0 : (int) Math.ceil((double) totalPlayers / size);
        long startLong = (long) page * size;
        if (totalPlayers == 0 || startLong >= totalPlayers) {
            return new LeaderboardPageResponse(sha256, page, size, totalPlayers, totalPages, List.of());
        }
        int start = (int) startLong;
        int end = (int) Math.min(startLong + size, totalPlayers);
        List<LeaderboardEntryDto> entries = toEntries(allBest.subList(start, end), startLong);
        return new LeaderboardPageResponse(sha256, page, size, totalPlayers, totalPages, entries);
    }

    private static List<LeaderboardEntryDto> toEntries(List<PlayerBestRun> runs, long startOffset) {
        List<LeaderboardEntryDto> entries = new ArrayList<>(runs.size());
        for (int i = 0; i < runs.size(); i++) {
            PlayerBestRun run = runs.get(i);
            entries.add(new LeaderboardEntryDto(
                    startOffset + i + 1L,
                    run.playerTag(),
                    run.score(),
                    run.accuracy(),
                    run.maxCombo(),
                    run.runId(),
                    run.achievedAt()
            ));
        }
        return entries;
    }
}
