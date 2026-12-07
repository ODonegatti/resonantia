package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.config.ResonantiaProperties;
import com.odonegatti.resonantia.config.TikTokImportProperties;
import com.odonegatti.resonantia.dto.TrackUploadResponse;
import com.odonegatti.resonantia.exception.ExternalMediaImportException;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.validation.TikTokUrlValidator;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.mockito.ArgumentCaptor;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.http.HttpStatus;
import org.springframework.web.multipart.MultipartFile;

import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

@ExtendWith(MockitoExtension.class)
class TikTokTrackImportServiceTest {

    private static final String SHA = "e".repeat(64);

    @Mock
    private TikTokAudioExtractorClient extractorClient;

    @Mock
    private TrackIngestionService trackIngestionService;

    private ResonantiaProperties resonantiaProperties;
    private TikTokTrackImportService service;

    @BeforeEach
    void setUp() {
        resonantiaProperties = new ResonantiaProperties(
                new ResonantiaProperties.HealthProperties(2),
                new ResonantiaProperties.StorageProperties("/data/uploads", 20),
                new ResonantiaProperties.RedisProperties(
                        "resonantia:tracks:stream", "audio-workers", "resonantia:tracks:dlq",
                        86_400, 86_400, 3_600
                ),
                new ResonantiaProperties.SseProperties(300_000, 15_000),
                new ResonantiaProperties.RateLimitProperties(true, 5, 30, 60, true),
                new ResonantiaProperties.LeaderboardProperties(20, 100, 60),
                new ResonantiaProperties.RunsProperties(16_384)
        );
        TikTokImportProperties tiktokProperties = new TikTokImportProperties(
                true,
                "http://media-extractor:8090",
                55_000L,
                600
        );
        service = new TikTokTrackImportService(
                tiktokProperties,
                resonantiaProperties,
                extractorClient,
                trackIngestionService
        );
    }

    @ParameterizedTest
    @ValueSource(strings = {
            "https://www.tiktok.com/@creator/video/7345678901234567890",
            "https://tiktok.com/@creator/video/7345678901234567890?lang=pt",
            "https://vm.tiktok.com/ZM8abc123/",
            "https://vt.tiktok.com/ZS8xyz999/",
            "https://m.tiktok.com/v/7345678901234567890.html"
    })
    void shouldAcceptOfficialHttpsTikTokUrls(String url) {
        assertThat(TikTokUrlValidator.normalizeAndValidate("  " + url + "  ")).isEqualTo(url);
    }

    @ParameterizedTest
    @ValueSource(strings = {
            "",
            "http://www.tiktok.com/@creator/video/123",
            "https://localhost/@creator/video/123",
            "https://127.0.0.1/@creator/video/123",
            "https://169.254.169.254/latest/meta-data/",
            "https://youtube.com/watch?v=123",
            "https://evil-tiktok.com/@creator/video/123",
            "https://tiktok.com.evil.com/@creator/video/123",
            "https://user:pass@www.tiktok.com/@creator/video/123",
            "https://www.tiktok.com:8443/@creator/video/123",
            "https://www.tiktok.com/"
    })
    void shouldRejectNonTikTokAndSsrfUrlsBeforeCallingExtractor(String badUrl) {
        assertThatThrownBy(() -> service.importFromTikTokUrl(badUrl, null, null))
                .isInstanceOf(IllegalArgumentException.class);
        verifyNoInteractions(extractorClient, trackIngestionService);
    }

    @Test
    void shouldExtractTikTokMp3AndForwardDirectlyToTrackIngestionPipeline() throws Exception {
        String url = "https://www.tiktok.com/@djvitral/video/7345678901234567890";
        byte[] fakeMp3 = "ID3\u0003\u0000fake-mp3-data".getBytes();
        UUID jobId = UUID.fromString("33333333-3333-3333-3333-333333333333");

        when(extractorClient.extractAudio(url, 20L * 1024 * 1024, 600))
                .thenReturn(new TikTokAudioExtractorClient.ExtractedAudio(
                        fakeMp3,
                        "audio/mpeg",
                        "cathedral_phonk.mp3",
                        "Cathedral Phonk",
                        "DJ Vitral",
                        45.2
                ));

        TrackUploadResponse expectedResponse = new TrackUploadResponse(
                SHA, jobId, "QUEUED", false, false, "Cathedral Phonk", "DJ Vitral",
                "/api/jobs/" + jobId + "/stream", "/api/tracks/" + SHA + "/chart"
        );
        when(trackIngestionService.ingest(
                any(MultipartFile.class),
                eq("Cathedral Phonk"),
                eq("DJ Vitral"),
                eq(false),
                eq(TrackSourceType.COMMUNITY_TIKTOK),
                eq(url)
        ))
                .thenReturn(new TrackIngestionService.IngestResult(expectedResponse, false));

        TrackIngestionService.IngestResult result = service.importFromTikTokUrl(url, "", "   ");

        assertThat(result.readyImmediately()).isFalse();
        assertThat(result.response()).isEqualTo(expectedResponse);

        ArgumentCaptor<MultipartFile> fileCaptor = ArgumentCaptor.forClass(MultipartFile.class);
        verify(trackIngestionService).ingest(
                fileCaptor.capture(),
                eq("Cathedral Phonk"),
                eq("DJ Vitral"),
                eq(false),
                eq(TrackSourceType.COMMUNITY_TIKTOK),
                eq(url)
        );
        assertThat(fileCaptor.getValue().getOriginalFilename()).isEqualTo("cathedral_phonk.mp3");
        assertThat(fileCaptor.getValue().getContentType()).isEqualTo("audio/mpeg");
        assertThat(fileCaptor.getValue().getBytes()).isEqualTo(fakeMp3);
    }

    @Test
    void shouldRejectWith503WhenTikTokImportFeatureIsDisabled() {
        TikTokTrackImportService disabledService = new TikTokTrackImportService(
                new TikTokImportProperties(false, "http://media-extractor:8090", 55_000L, 600),
                resonantiaProperties,
                extractorClient,
                trackIngestionService
        );

        assertThatThrownBy(() -> disabledService.importFromTikTokUrl("https://vm.tiktok.com/ZM8abc/", null, null))
                .isInstanceOf(ExternalMediaImportException.class)
                .satisfies(ex -> {
                    ExternalMediaImportException importEx = (ExternalMediaImportException) ex;
                    assertThat(importEx.getStatus()).isEqualTo(HttpStatus.SERVICE_UNAVAILABLE);
                    assertThat(importEx.getErrorCode()).isEqualTo("TIKTOK_IMPORT_DISABLED");
                });
        verifyNoInteractions(extractorClient, trackIngestionService);
    }
}
