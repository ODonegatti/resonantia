"""Pipeline de dados, extração de features de áudio e gerador sintético."""

from __future__ import annotations

from resonantia_ml.data.audio_features import (
    DEFAULT_HOP_LENGTH,
    DEFAULT_N_FFT,
    DEFAULT_N_MELS,
    DEFAULT_SAMPLE_RATE,
    DEFAULT_TARGET_RMS,
    AudioMetadata,
    LogMelConfig,
    build_mel_transform,
    compute_file_sha256,
    extract_log_mel,
    extract_log_mel_from_file,
    load_audio_mono,
    mix_to_mono,
    normalize_waveform,
    resample_waveform,
)

__all__ = [
    "DEFAULT_HOP_LENGTH",
    "DEFAULT_N_FFT",
    "DEFAULT_N_MELS",
    "DEFAULT_SAMPLE_RATE",
    "DEFAULT_TARGET_RMS",
    "AudioMetadata",
    "LogMelConfig",
    "build_mel_transform",
    "compute_file_sha256",
    "extract_log_mel",
    "extract_log_mel_from_file",
    "load_audio_mono",
    "mix_to_mono",
    "normalize_waveform",
    "resample_waveform",
]
