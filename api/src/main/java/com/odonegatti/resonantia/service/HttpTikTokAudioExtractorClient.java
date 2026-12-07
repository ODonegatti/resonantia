package com.odonegatti.resonantia.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.odonegatti.resonantia.config.TikTokImportProperties;
import com.odonegatti.resonantia.exception.ExternalMediaImportException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URI;
import java.net.URLDecoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.net.http.HttpTimeoutException;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.Map;

@Component
public class HttpTikTokAudioExtractorClient implements TikTokAudioExtractorClient {

    private static final Logger log = LoggerFactory.getLogger(HttpTikTokAudioExtractorClient.class);

    private final TikTokImportProperties properties;
    private final ObjectMapper objectMapper;
    private final HttpClient httpClient;

    public HttpTikTokAudioExtractorClient(
            TikTokImportProperties properties,
            ObjectMapper objectMapper
    ) {
        this.properties = properties;
        this.objectMapper = objectMapper;
        this.httpClient = HttpClient.newBuilder()
                .connectTimeout(Duration.ofSeconds(5))
                .followRedirects(HttpClient.Redirect.NEVER)
                .build();
    }

    @Override
    public ExtractedAudio extractAudio(String canonicalTikTokUrl, long maxBytes, int maxDurationSec) {
        String baseUrl = properties.extractorUrl().replaceAll("/+$", "");
        URI endpoint = URI.create(baseUrl + "/extract");

        String requestBody;
        try {
            requestBody = objectMapper.writeValueAsString(Map.of(
                    "url", canonicalTikTokUrl,
                    "maxBytes", maxBytes,
                    "maxDurationSec", maxDurationSec
            ));
        } catch (IOException ex) {
            throw new ExternalMediaImportException(
                    HttpStatus.INTERNAL_SERVER_ERROR,
                    "SERIALIZATION_ERROR",
                    "Erro interno ao montar requisição de extração do TikTok.",
                    ex
            );
        }

        HttpRequest request = HttpRequest.newBuilder(endpoint)
                .timeout(Duration.ofMillis(properties.timeoutMs()))
                .header("Content-Type", "application/json")
                .header("Accept", "audio/mpeg, application/json")
                .POST(HttpRequest.BodyPublishers.ofString(requestBody, StandardCharsets.UTF_8))
                .build();

        HttpResponse<InputStream> response;
        try {
            response = httpClient.send(request, HttpResponse.BodyHandlers.ofInputStream());
        } catch (HttpTimeoutException ex) {
            throw new ExternalMediaImportException(
                    HttpStatus.GATEWAY_TIMEOUT,
                    "TIKTOK_TIMEOUT",
                    "Tempo limite excedido ao extrair o áudio do link do TikTok.",
                    ex
            );
        } catch (InterruptedException ex) {
            Thread.currentThread().interrupt();
            throw new ExternalMediaImportException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "TIKTOK_INTERRUPTED",
                    "Extração de áudio do TikTok interrompida.",
                    ex
            );
        } catch (IOException ex) {
            log.warn("media-extractor unreachable at {}: {}", endpoint, ex.getMessage());
            throw new ExternalMediaImportException(
                    HttpStatus.SERVICE_UNAVAILABLE,
                    "EXTRACTOR_UNAVAILABLE",
                    "Serviço interno media-extractor indisponível no momento. Verifique se o container está ativo.",
                    ex
            );
        }

        int statusCode = response.statusCode();
        try (InputStream bodyStream = response.body()) {
            if (statusCode != 200) {
                byte[] errBytes = readUpTo(bodyStream, 16_384);
                throw mapRemoteError(statusCode, errBytes);
            }

            byte[] audioBytes = readBoundedAudio(bodyStream, maxBytes);
            if (audioBytes.length == 0) {
                throw new ExternalMediaImportException(
                        HttpStatus.UNPROCESSABLE_ENTITY,
                        "TIKTOK_EMPTY_AUDIO",
                        "O extrator retornou um áudio vazio para este link do TikTok."
                );
            }

            String contentType = response.headers().firstValue("Content-Type").orElse("audio/mpeg");
            String title = decodeHeader(response.headers().firstValue("X-Track-Title").orElse(""));
            String artist = decodeHeader(response.headers().firstValue("X-Track-Artist").orElse(""));
            String filename = decodeHeader(response.headers().firstValue("X-Original-Filename").orElse("tiktok_audio.mp3"));
            Double durationSec = parseNullableDouble(response.headers().firstValue("X-Track-Duration-Sec").orElse(""));

            return new ExtractedAudio(audioBytes, contentType, filename, title, artist, durationSec);
        } catch (IOException ex) {
            throw new ExternalMediaImportException(
                    HttpStatus.BAD_GATEWAY,
                    "EXTRACTOR_IO_ERROR",
                    "Erro ao ler o stream de áudio retornado pelo extrator do TikTok.",
                    ex
            );
        }
    }

    private ExternalMediaImportException mapRemoteError(int statusCode, byte[] errBytes) {
        String code = "TIKTOK_EXTRACTION_FAILED";
        String message = "Não foi possível extrair o áudio deste link do TikTok.";
        if (errBytes.length > 0) {
            try {
                JsonNode node = objectMapper.readTree(errBytes);
                if (node.hasNonNull("code")) {
                    code = node.get("code").asText(code);
                }
                if (node.hasNonNull("message")) {
                    message = node.get("message").asText(message);
                }
            } catch (IOException ignored) {
                // Keep default message when error response is non-JSON
            }
        }
        HttpStatus mappedStatus = switch (statusCode) {
            case 400 -> HttpStatus.BAD_REQUEST;
            case 413 -> HttpStatus.PAYLOAD_TOO_LARGE;
            case 422 -> HttpStatus.UNPROCESSABLE_ENTITY;
            case 503 -> HttpStatus.SERVICE_UNAVAILABLE;
            case 504 -> HttpStatus.GATEWAY_TIMEOUT;
            default -> HttpStatus.BAD_GATEWAY;
        };
        return new ExternalMediaImportException(mappedStatus, code, message);
    }

    private static byte[] readBoundedAudio(InputStream in, long maxBytes) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[65_536];
        long total = 0;
        int read;
        while ((read = in.read(buf)) != -1) {
            total += read;
            if (total > maxBytes) {
                throw new ExternalMediaImportException(
                        HttpStatus.PAYLOAD_TOO_LARGE,
                        "TIKTOK_FILE_TOO_LARGE",
                        "O áudio extraído excede o limite máximo permitido."
                );
            }
            out.write(buf, 0, read);
        }
        return out.toByteArray();
    }

    private static byte[] readUpTo(InputStream in, int maxBytes) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[4096];
        int remaining = maxBytes;
        int read;
        while (remaining > 0 && (read = in.read(buf, 0, Math.min(buf.length, remaining))) != -1) {
            out.write(buf, 0, read);
            remaining -= read;
        }
        return out.toByteArray();
    }

    private static String decodeHeader(String raw) {
        if (raw == null || raw.isBlank()) {
            return "";
        }
        try {
            return URLDecoder.decode(raw, StandardCharsets.UTF_8);
        } catch (IllegalArgumentException ex) {
            return raw;
        }
    }

    private static Double parseNullableDouble(String raw) {
        if (raw == null || raw.isBlank()) {
            return null;
        }
        try {
            double val = Double.parseDouble(raw.trim());
            return Double.isFinite(val) && val > 0 ? val : null;
        } catch (NumberFormatException ex) {
            return null;
        }
    }
}
