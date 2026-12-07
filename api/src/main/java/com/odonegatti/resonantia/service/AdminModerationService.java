package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.dto.AdminTrackModerationDto;
import com.odonegatti.resonantia.dto.AdminTrackModerationPageResponse;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.model.AdminTrackModerationRow;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.repository.BeatmapRepository;
import com.odonegatti.resonantia.repository.BlockedTrackRepository;
import com.odonegatti.resonantia.repository.TrackRepository;
import com.odonegatti.resonantia.validation.Sha256Validator;
import org.springframework.stereotype.Service;

import java.net.URI;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

@Service
public class AdminModerationService {

    public static final int MAX_PAGE_SIZE = 50;
    private static final Pattern TIKTOK_VIDEO_ID_PATTERN = Pattern.compile("/video/(\\d{8,32})");

    private final TrackRepository trackRepository;
    private final BeatmapRepository beatmapRepository;
    private final BlockedTrackRepository blockedTrackRepository;
    private final AudioStorageService audioStorageService;
    private final RedisStreamPublisher redisStreamPublisher;
    private final TrackCatalogService trackCatalogService;

    public AdminModerationService(
            TrackRepository trackRepository,
            BeatmapRepository beatmapRepository,
            BlockedTrackRepository blockedTrackRepository,
            AudioStorageService audioStorageService,
            RedisStreamPublisher redisStreamPublisher,
            TrackCatalogService trackCatalogService
    ) {
        this.trackRepository = trackRepository;
        this.beatmapRepository = beatmapRepository;
        this.blockedTrackRepository = blockedTrackRepository;
        this.audioStorageService = audioStorageService;
        this.redisStreamPublisher = redisStreamPublisher;
        this.trackCatalogService = trackCatalogService;
    }

    public AdminTrackModerationPageResponse listTracks(ModerationStatus status, int page, int size) {
        if (page < 0) {
            throw new IllegalArgumentException("Parameter 'page' must be >= 0");
        }
        if (size < 1 || size > MAX_PAGE_SIZE) {
            throw new IllegalArgumentException("Parameter 'size' must be between 1 and " + MAX_PAGE_SIZE);
        }
        ModerationStatus effectiveStatus = status != null ? status : ModerationStatus.PENDING_REVIEW;
        long total = trackRepository.countModerationTracks(effectiveStatus);
        int totalPages = total == 0 ? 0 : (int) ((total + size - 1) / size);
        long offsetLong = (long) page * size;
        List<AdminTrackModerationDto> items;
        if (total == 0 || offsetLong >= total || offsetLong > Integer.MAX_VALUE) {
            items = List.of();
        } else {
            items = trackRepository.findModerationPage(effectiveStatus, size, (int) offsetLong).stream()
                    .map(AdminModerationService::toDto)
                    .toList();
        }
        return new AdminTrackModerationPageResponse(page, size, total, totalPages, items);
    }

    public TrackCatalogService.AudioFileResult loadAdminTrackAudio(String rawSha256) {
        return trackCatalogService.loadAdminTrackAudio(rawSha256);
    }

    public AdminTrackModerationDto approveTrack(String rawSha256) {
        String sha256 = Sha256Validator.normalizeAndValidate(rawSha256);
        TrackEntity existing = trackRepository.findBySha256(sha256)
                .orElseThrow(() -> new ResourceNotFoundException("Track", sha256));

        if (existing.moderationStatus() != ModerationStatus.APPROVED) {
            trackRepository.approveTrack(sha256);
        }

        beatmapRepository.findChartJsonByTrackSha256(sha256)
                .ifPresent(chartJson -> redisStreamPublisher.cacheChartJson(sha256, chartJson));

        return findRowOrFallback(sha256, ModerationStatus.APPROVED, existing);
    }

    public AdminTrackModerationDto rejectTrack(String rawSha256, String reason, boolean blockHash) {
        String sha256 = Sha256Validator.normalizeAndValidate(rawSha256);
        TrackEntity existing = trackRepository.findBySha256(sha256)
                .orElseThrow(() -> new ResourceNotFoundException("Track", sha256));

        String safeReason = (reason == null || reason.isBlank()) ? "Rejected by administrator" : reason.trim();
        trackRepository.rejectTrack(sha256, safeReason);
        audioStorageService.deleteConfinedIfExists(existing.storagePath());
        redisStreamPublisher.evictTrackCaches(sha256);

        if (blockHash) {
            String mediaKey = extractCanonicalMediaKey(existing.sourceUrl());
            blockedTrackRepository.blockTrack(sha256, mediaKey, safeReason);
        }

        return findRowOrFallback(sha256, ModerationStatus.REJECTED, existing);
    }

    public static String extractCanonicalMediaKey(String sourceUrl) {
        if (sourceUrl == null || sourceUrl.isBlank()) {
            return null;
        }
        try {
            URI uri = URI.create(sourceUrl.trim());
            String path = uri.getRawPath();
            if (path == null) {
                return null;
            }
            Matcher matcher = TIKTOK_VIDEO_ID_PATTERN.matcher(path);
            if (matcher.find()) {
                return "tiktok:" + matcher.group(1);
            }
        } catch (IllegalArgumentException ignored) {
            return null;
        }
        return null;
    }

    private AdminTrackModerationDto findRowOrFallback(
            String sha256,
            ModerationStatus fallbackStatus,
            TrackEntity fallbackEntity
    ) {
        TrackEntity reloaded = trackRepository.findBySha256(sha256).orElse(fallbackEntity);
        var beatmap = beatmapRepository.findByTrackSha256(sha256).orElse(null);
        return new AdminTrackModerationDto(
                sha256,
                reloaded.title(),
                reloaded.artist(),
                reloaded.sourceType(),
                reloaded.sourceUrl(),
                reloaded.moderationStatus() != null ? reloaded.moderationStatus() : fallbackStatus,
                reloaded.durationSec(),
                beatmap != null ? beatmap.bpm() : null,
                beatmap != null,
                reloaded.sizeBytes(),
                reloaded.createdAt(),
                reloaded.reviewedAt(),
                reloaded.rejectionReason()
        );
    }

    private static AdminTrackModerationDto toDto(AdminTrackModerationRow row) {
        return new AdminTrackModerationDto(
                row.sha256().trim(),
                row.title(),
                row.artist(),
                row.sourceType(),
                row.sourceUrl(),
                row.moderationStatus(),
                row.durationSec(),
                row.bpm(),
                row.hasChart(),
                row.sizeBytes(),
                row.createdAt(),
                row.reviewedAt(),
                row.rejectionReason()
        );
    }
}
