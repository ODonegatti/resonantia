package com.odonegatti.resonantia.service;

public interface TikTokAudioExtractorClient {

    record ExtractedAudio(
            byte[] audioBytes,
            String contentType,
            String originalFilename,
            String detectedTitle,
            String detectedArtist,
            Double durationSec
    ) {
    }

    ExtractedAudio extractAudio(String canonicalTikTokUrl, long maxBytes, int maxDurationSec);
}
