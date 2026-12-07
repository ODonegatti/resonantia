package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.dto.TrackCatalogItemDto;
import com.odonegatti.resonantia.dto.TrackCatalogPageResponse;
import com.odonegatti.resonantia.exception.AudioStorageException;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.model.ModerationStatus;
import com.odonegatti.resonantia.model.TrackCatalogRow;
import com.odonegatti.resonantia.model.TrackEntity;
import com.odonegatti.resonantia.repository.TrackRepository;
import com.odonegatti.resonantia.validation.Sha256Validator;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Service;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.Locale;

@Service
public class TrackCatalogService {

    public static final int DEFAULT_PAGE_SIZE = 20;
    public static final int MAX_PAGE_SIZE = 50;
    public static final int MAX_QUERY_LENGTH = 120;

    private final TrackRepository trackRepository;
    private final AudioStorageService audioStorageService;

    public TrackCatalogService(
            TrackRepository trackRepository,
            AudioStorageService audioStorageService
    ) {
        this.trackRepository = trackRepository;
        this.audioStorageService = audioStorageService;
    }

    public record AudioFileResult(
            Path path,
            MediaType mediaType,
            long contentLength,
            String filename
    ) {
    }

    public TrackCatalogPageResponse searchCatalog(String rawQuery, int page, int size) {
        if (page < 0) {
            throw new IllegalArgumentException("Parameter 'page' must be greater than or equal to 0");
        }
        if (size < 1 || size > MAX_PAGE_SIZE) {
            throw new IllegalArgumentException("Parameter 'size' must be between 1 and " + MAX_PAGE_SIZE);
        }

        String normalizedQuery = normalizeQuery(rawQuery);
        String likePattern = normalizedQuery.isEmpty() ? null : buildSafeLikePattern(normalizedQuery);
        long offsetLong = (long) page * size;
        if (offsetLong > Integer.MAX_VALUE) {
            throw new IllegalArgumentException("Requested catalog page offset is too large");
        }

        long totalTracks = trackRepository.countCatalogTracks(likePattern);
        int totalPages = totalTracks == 0 ? 0 : (int) ((totalTracks + size - 1) / size);
        List<TrackCatalogItemDto> items;
        if (totalTracks == 0 || offsetLong >= totalTracks) {
            items = List.of();
        } else {
            items = trackRepository.findCatalogPage(likePattern, size, (int) offsetLong).stream()
                    .map(TrackCatalogService::toDto)
                    .toList();
        }

        return new TrackCatalogPageResponse(
                normalizedQuery,
                page,
                size,
                totalTracks,
                totalPages,
                items
        );
    }

    public AudioFileResult loadTrackAudio(String rawSha256) {
        return loadTrackAudio(rawSha256, false);
    }

    public AudioFileResult loadAdminTrackAudio(String rawSha256) {
        return loadTrackAudio(rawSha256, true);
    }

    private AudioFileResult loadTrackAudio(String rawSha256, boolean allowPendingForAdmin) {
        String sha256 = Sha256Validator.normalizeAndValidate(rawSha256);
        TrackEntity track = trackRepository.findBySha256(sha256)
                .orElseThrow(() -> new ResourceNotFoundException("Track", sha256));

        ModerationStatus status = track.moderationStatus() != null
                ? track.moderationStatus()
                : ModerationStatus.APPROVED;
        if (status == ModerationStatus.REJECTED) {
            throw new ResourceNotFoundException("Track", sha256);
        }
        if (status != ModerationStatus.APPROVED && !allowPendingForAdmin) {
            throw new ResourceNotFoundException("Track", sha256);
        }

        Path resolvedPath = audioStorageService.resolveConfinedPath(track.storagePath());
        if (!Files.isRegularFile(resolvedPath)) {
            throw new ResourceNotFoundException("AudioFile", sha256);
        }

        long contentLength;
        try {
            contentLength = Files.size(resolvedPath);
        } catch (IOException ex) {
            throw new AudioStorageException("Failed to read stored audio file metadata for " + sha256, ex);
        }

        MediaType mediaType = parseSafeAudioMediaType(track.contentType());
        return new AudioFileResult(resolvedPath, mediaType, contentLength, track.originalFilename());
    }

    static String normalizeQuery(String rawQuery) {
        if (rawQuery == null) {
            return "";
        }
        String trimmed = rawQuery.trim().replaceAll("\\s+", " ");
        if (trimmed.length() > MAX_QUERY_LENGTH) {
            return trimmed.substring(0, MAX_QUERY_LENGTH);
        }
        return trimmed;
    }

    static String buildSafeLikePattern(String normalizedQuery) {
        String lower = normalizedQuery.toLowerCase(Locale.ROOT);
        String escaped = lower
                .replace("\\", "\\\\")
                .replace("%", "\\%")
                .replace("_", "\\_");
        return "%" + escaped + "%";
    }

    private static MediaType parseSafeAudioMediaType(String contentType) {
        if (contentType == null || contentType.isBlank()) {
            return MediaType.APPLICATION_OCTET_STREAM;
        }
        try {
            return MediaType.parseMediaType(contentType);
        } catch (IllegalArgumentException ex) {
            return MediaType.APPLICATION_OCTET_STREAM;
        }
    }

    private static TrackCatalogItemDto toDto(TrackCatalogRow row) {
        String sha = row.sha256().trim();
        return new TrackCatalogItemDto(
                sha,
                row.title(),
                row.artist(),
                row.originalFilename(),
                row.contentType(),
                row.sizeBytes(),
                row.durationSec(),
                row.bpm(),
                true,
                row.playersCount(),
                row.topScore(),
                TrackIngestionService.audioUrl(sha),
                TrackIngestionService.chartUrl(sha),
                row.createdAt()
        );
    }
}
