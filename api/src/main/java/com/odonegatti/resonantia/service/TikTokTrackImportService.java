package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.config.TikTokImportProperties;
import com.odonegatti.resonantia.exception.ExternalMediaImportException;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.validation.TikTokUrlValidator;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;

@Service
public class TikTokTrackImportService {

    private final TikTokImportProperties tiktokProperties;
    private final ResonantiaProperties resonantiaProperties;
    private final TikTokAudioExtractorClient extractorClient;
    private final TrackIngestionService trackIngestionService;

    public TikTokTrackImportService(
            TikTokImportProperties tiktokProperties,
            ResonantiaProperties resonantiaProperties,
            TikTokAudioExtractorClient extractorClient,
            TrackIngestionService trackIngestionService
    ) {
        this.tiktokProperties = tiktokProperties;
        this.resonantiaProperties = resonantiaProperties;
        this.extractorClient = extractorClient;
        this.trackIngestionService = trackIngestionService;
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
        if (!tiktokProperties.enabled()) {
            throw new ExternalMediaImportException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "TIKTOK_IMPORT_DISABLED",
                    "Importação de áudio via link do TikTok está desabilitada nesta instância."
            );
        }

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

    private static boolean hasText(String value) {
        return value != null && !value.isBlank();
    }
}
