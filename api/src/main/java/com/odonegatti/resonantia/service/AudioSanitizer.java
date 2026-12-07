package com.odonegatti.resonantia.service;

import com.odonegatti.resonantia.model.AudioFormat;

import java.nio.file.Path;

/**
 * Sanitizador CDR (Content Disarm & Reconstruction) para arquivos de áudio enviados ao RESONANTIA.
 * Valida a estrutura interna do container e reconstrói apenas o stream de áudio sem metadados nem payloads ocultos.
 */
public interface AudioSanitizer {

    SanitizedAudio sanitize(Path rawInputFile, Path cleanOutputFile, AudioFormat expectedFormat, long maxOutputBytes);

    record SanitizedAudio(
            AudioFormat format,
            double durationSeconds,
            int sampleRateHz,
            int channels,
            long sizeBytes
    ) {
    }
}
