package com.odonegatti.resonantia.controller;

import com.odonegatti.resonantia.dto.MediaImportResponse;
import com.odonegatti.resonantia.dto.TrackCatalogItemDto;
import com.odonegatti.resonantia.dto.TrackCatalogPageResponse;
import com.odonegatti.resonantia.dto.TrackMetadataResponse;
import com.odonegatti.resonantia.dto.TrackUploadResponse;
import com.odonegatti.resonantia.exception.AnalysisConflictException;
import com.odonegatti.resonantia.exception.ExternalMediaImportException;
import com.odonegatti.resonantia.exception.GlobalExceptionHandler;
import com.odonegatti.resonantia.exception.ResourceNotFoundException;
import com.odonegatti.resonantia.exception.UnsupportedAudioMediaException;
import com.odonegatti.resonantia.model.AnalysisJobStatus;
import com.odonegatti.resonantia.model.TrackSourceType;
import com.odonegatti.resonantia.service.AdminSessionService;
import com.odonegatti.resonantia.service.BeatmapQueryService;
import com.odonegatti.resonantia.service.TikTokTrackImportService;
import com.odonegatti.resonantia.service.TrackCatalogService;
import com.odonegatti.resonantia.service.TrackIngestionService;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.http.HttpStatus;
import org.springframework.http.MediaType;
import org.springframework.mock.web.MockMultipartFile;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.math.BigDecimal;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Instant;
import java.util.List;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.multipart;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@WebMvcTest(controllers = TrackController.class)
@Import(GlobalExceptionHandler.class)
class TrackControllerTest {

    private static final String SHA = "f".repeat(64);

    @Autowired
    private MockMvc mockMvc;

    @MockitoBean
    private TrackIngestionService trackIngestionService;

    @MockitoBean
    private BeatmapQueryService beatmapQueryService;

    @MockitoBean
    private TrackCatalogService trackCatalogService;

    @MockitoBean
    private TikTokTrackImportService tikTokTrackImportService;

    @MockitoBean
    private AdminSessionService adminSessionService;

    @Test
    void shouldReturn202AcceptedWithLocationWhenTrackIsQueued() throws Exception {
        UUID jobId = UUID.fromString("22222222-2222-2222-2222-222222222222");
        MockMultipartFile file = new MockMultipartFile("file", "song.wav", "audio/wav", "RIFF1234WAVE".getBytes());

        TrackUploadResponse response = new TrackUploadResponse(
                SHA, jobId, "QUEUED", false, false, "Vitral", "Composer",
                "/api/jobs/" + jobId + "/stream", "/api/tracks/" + SHA + "/chart"
        );
        when(adminSessionService.isAdminRequest(any())).thenReturn(false);
        when(trackIngestionService.ingest(any(), eq("Vitral"), eq("Composer"), eq(false), eq(TrackSourceType.COMMUNITY_UPLOAD), eq(null)))
                .thenReturn(new TrackIngestionService.IngestResult(response, false));

        mockMvc.perform(multipart("/api/tracks")
                        .file(file)
                        .param("title", "Vitral")
                        .param("artist", "Composer"))
                .andExpect(status().isAccepted())
                .andExpect(header().string("Location", "/api/jobs/" + jobId))
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_JSON))
                .andExpect(jsonPath("$.trackSha256").value(SHA))
                .andExpect(jsonPath("$.jobId").value(jobId.toString()))
                .andExpect(jsonPath("$.status").value("QUEUED"))
                .andExpect(jsonPath("$.deduplicated").value(false))
                .andExpect(jsonPath("$.streamUrl").value("/api/jobs/" + jobId + "/stream"));
    }

    @Test
    void shouldReturn200OkOnSha256CacheHit() throws Exception {
        MockMultipartFile file = new MockMultipartFile("file", "song.mp3", "audio/mpeg", "ID3abc".getBytes());

        TrackUploadResponse response = new TrackUploadResponse(
                SHA, null, "COMPLETED", true, true, "song", "Unknown Artist",
                null, "/api/tracks/" + SHA + "/chart"
        );
        when(trackIngestionService.ingest(any(), eq(null), eq(null), eq(false), eq(TrackSourceType.COMMUNITY_UPLOAD), eq(null)))
                .thenReturn(new TrackIngestionService.IngestResult(response, true));

        mockMvc.perform(multipart("/api/tracks").file(file))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.status").value("COMPLETED"))
                .andExpect(jsonPath("$.deduplicated").value(true))
                .andExpect(jsonPath("$.cacheHit").value(true))
                .andExpect(jsonPath("$.chartUrl").value("/api/tracks/" + SHA + "/chart"));
    }

    @Test
    void shouldReturn415ProblemDetailForInvalidAudioAnd400WhenFilePartIsMissing() throws Exception {
        MockMultipartFile badFile = new MockMultipartFile("file", "bad.txt", "text/plain", "hello".getBytes());
        when(trackIngestionService.ingest(any(), any(), any(), eq(false), any(), any()))
                .thenThrow(new UnsupportedAudioMediaException("Unsupported audio format"));

        mockMvc.perform(multipart("/api/tracks").file(badFile))
                .andExpect(status().isUnsupportedMediaType())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.title").value("Unsupported Audio Format"));

        mockMvc.perform(multipart("/api/tracks"))
                .andExpect(status().isBadRequest())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON));
    }

    @Test
    void shouldReturnRawChartJsonWithXCacheHeader() throws Exception {
        when(beatmapQueryService.getChart(SHA, null, false))
                .thenReturn(new BeatmapQueryService.ChartLookupResult("{\"schema_version\":\"1.0\",\"bpm\":128}", "HIT"));

        mockMvc.perform(get("/api/tracks/{sha256}/chart", SHA))
                .andExpect(status().isOk())
                .andExpect(header().string("X-Cache", "HIT"))
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_JSON))
                .andExpect(jsonPath("$.schema_version").value("1.0"))
                .andExpect(jsonPath("$.bpm").value(128));
    }

    @Test
    void shouldReturn409ForInFlightChartAnd200ForTrackMetadata() throws Exception {
        UUID jobId = UUID.fromString("77777777-7777-7777-7777-777777777777");
        when(beatmapQueryService.getChart(SHA, null, false)).thenThrow(new AnalysisConflictException(
                "Beatmap in progress", jobId, SHA, AnalysisJobStatus.QUEUED, "/api/jobs/" + jobId + "/stream"
        ));

        mockMvc.perform(get("/api/tracks/{sha256}/chart", SHA))
                .andExpect(status().isConflict())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.status").value(409))
                .andExpect(jsonPath("$.jobStatus").value("QUEUED"));

        when(beatmapQueryService.getTrackMetadata(SHA, false)).thenReturn(new TrackMetadataResponse(
                SHA, "Cathedral", "ODonegatti", "cathedral.wav", "audio/wav", 2048L,
                10.0, 22050, false, "/api/tracks/" + SHA + "/chart",
                jobId, AnalysisJobStatus.QUEUED, "/api/jobs/" + jobId + "/stream",
                Instant.parse("2026-12-05T21:55:00Z")
        ));

        mockMvc.perform(get("/api/tracks/{sha256}", SHA))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.sha256").value(SHA))
                .andExpect(jsonPath("$.hasChart").value(false))
                .andExpect(jsonPath("$.latestJobStatus").value("QUEUED"));

        when(beatmapQueryService.getTrackMetadata("0".repeat(64), false))
                .thenThrow(new ResourceNotFoundException("Track", "0".repeat(64)));

        mockMvc.perform(get("/api/tracks/{sha256}", "0".repeat(64)))
                .andExpect(status().isNotFound())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON));
    }

    @Test
    void shouldSearchTrackCatalogWithPaginationAndStreamAudio(@TempDir Path tempDir) throws Exception {
        TrackCatalogPageResponse catalogPage = new TrackCatalogPageResponse(
                "vitral",
                0,
                20,
                1,
                1,
                List.of(new TrackCatalogItemDto(
                        SHA,
                        "Vitral Requiem",
                        "ODonegatti",
                        "vitral.mp3",
                        "audio/mpeg",
                        512_000L,
                        138.2,
                        new BigDecimal("128.00"),
                        true,
                        7,
                        95_400,
                        "/api/tracks/" + SHA + "/audio",
                        "/api/tracks/" + SHA + "/chart",
                        Instant.parse("2026-12-06T20:00:00Z")
                ))
        );
        when(trackCatalogService.searchCatalog("vitral", 0, 20)).thenReturn(catalogPage);

        mockMvc.perform(get("/api/tracks").param("q", "vitral").param("page", "0").param("size", "20"))
                .andExpect(status().isOk())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_JSON))
                .andExpect(jsonPath("$.query").value("vitral"))
                .andExpect(jsonPath("$.totalTracks").value(1))
                .andExpect(jsonPath("$.items[0].trackSha256").value(SHA))
                .andExpect(jsonPath("$.items[0].title").value("Vitral Requiem"))
                .andExpect(jsonPath("$.items[0].playersCount").value(7))
                .andExpect(jsonPath("$.items[0].audioUrl").value("/api/tracks/" + SHA + "/audio"));

        Path audioFile = tempDir.resolve("vitral.mp3");
        byte[] audioBytes = "ID3demo-audio-stream".getBytes();
        Files.write(audioFile, audioBytes);

        when(trackCatalogService.loadTrackAudio(SHA)).thenReturn(
                new TrackCatalogService.AudioFileResult(
                        audioFile,
                        MediaType.parseMediaType("audio/mpeg"),
                        audioBytes.length,
                        "vitral.mp3"
                )
        );

        mockMvc.perform(get("/api/tracks/{sha256}/audio", SHA))
                .andExpect(status().isOk())
                .andExpect(content().contentType("audio/mpeg"))
                .andExpect(header().string("Cache-Control", org.hamcrest.Matchers.containsString("immutable")))
                .andExpect(content().bytes(audioBytes));
    }

    @Test
    void shouldImportTikTokUrlAndReturnProblemDetailOnExtractionError() throws Exception {
        UUID importId = UUID.fromString("88888888-8888-8888-8888-888888888888");
        MediaImportResponse response = new MediaImportResponse(
                importId, "FETCHING", "TIKTOK", null, null, null,
                "Cathedral Edit", "TikTok DJ", null, null,
                "/api/imports/" + importId, null, null, null, null,
                Instant.parse("2026-12-06T22:00:00Z")
        );
        when(tikTokTrackImportService.startAsyncTikTokImport(
                "https://vm.tiktok.com/ZM8abc/", "Cathedral Edit", "TikTok DJ", false
        )).thenReturn(response);

        mockMvc.perform(post("/api/tracks/import-tiktok")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"url":"https://vm.tiktok.com/ZM8abc/","title":"Cathedral Edit","artist":"TikTok DJ"}
                                """))
                .andExpect(status().isAccepted())
                .andExpect(header().string("Location", "/api/imports/" + importId))
                .andExpect(jsonPath("$.importId").value(importId.toString()))
                .andExpect(jsonPath("$.status").value("FETCHING"))
                .andExpect(jsonPath("$.statusUrl").value("/api/imports/" + importId));

        when(tikTokTrackImportService.startAsyncTikTokImport("https://vm.tiktok.com/private/", null, null, false))
                .thenThrow(new ExternalMediaImportException(
                        HttpStatus.UNPROCESSABLE_ENTITY,
                        "TIKTOK_VIDEO_UNAVAILABLE",
                        "Vídeo privado."
                ));

        mockMvc.perform(post("/api/tracks/import-tiktok")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"url":"https://vm.tiktok.com/private/"}
                                """))
                .andExpect(status().isUnprocessableEntity())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.errorCode").value("TIKTOK_VIDEO_UNAVAILABLE"))
                .andExpect(jsonPath("$.detail").value("Vídeo privado."));
    }
}
