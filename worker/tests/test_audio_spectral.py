"""Testes unitários e determinísticos do extrator espectral (`BASS/MID/HIGH` + fluxo)."""

from __future__ import annotations

import math
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf
import torch

from resonantia_worker.audio.decoder import (
    DEFAULT_SAMPLE_RATE,
    AudioDecodeConfig,
    decode_audio_file,
    extract_log_mel,
)
from resonantia_worker.audio.spectral import (
    BAND_NAMES,
    DEFAULT_BASS_MAX_HZ,
    DEFAULT_MID_MAX_HZ,
    compute_mel_band_slices,
    extract_spectral_features,
)
from resonantia_worker.model import load_tcn_model


def _resolve_release_model_path() -> Path:
    candidates = (
        Path("/app/models/resonantia_tcn_v1.pt"),
        Path(__file__).resolve().parents[1] / "models" / "resonantia_tcn_v1.pt",
    )
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    return candidates[0]


def test_compute_mel_band_slices_covers_all_80_bins_contiguously() -> None:
    slices = compute_mel_band_slices()
    assert slices.bass.start == 0
    assert slices.bass.stop == slices.mid.start
    assert slices.mid.stop == slices.high.start
    assert slices.high.stop == 80
    assert len(slices.center_freqs_hz) == 80

    assert all(f < DEFAULT_BASS_MAX_HZ for f in slices.center_freqs_hz[slices.bass])
    assert all(
        DEFAULT_BASS_MAX_HZ <= f < DEFAULT_MID_MAX_HZ
        for f in slices.center_freqs_hz[slices.mid]
    )
    assert all(f >= DEFAULT_MID_MAX_HZ for f in slices.center_freqs_hz[slices.high])


def test_spectral_features_discriminate_bass_mid_high_segments(tmp_path: Path) -> None:
    sr = DEFAULT_SAMPLE_RATE
    seg_samples = int(sr * 1.0)
    t = np.arange(seg_samples, dtype=np.float32) / float(sr)

    # 3 segundos: 90 Hz (BASS) -> 1000 Hz (MID) -> 5500 Hz (HIGH)
    bass_seg = 0.25 * np.sin(2.0 * math.pi * 90.0 * t)
    mid_seg = 0.25 * np.sin(2.0 * math.pi * 1_000.0 * t)
    high_seg = 0.25 * np.sin(2.0 * math.pi * 5_500.0 * t)
    mono = np.concatenate([bass_seg, mid_seg, high_seg]).astype(np.float32)

    wav_path = tmp_path / "bands.wav"
    sf.write(str(wav_path), mono, sr, subtype="PCM_16")

    decoded = decode_audio_file(wav_path)
    spectral = extract_spectral_features(decoded.log_mel, config=decoded.config)

    assert spectral.frames == decoded.metadata.num_frames
    for series in (
        spectral.bass,
        spectral.mid,
        spectral.high,
        spectral.total_energy,
        spectral.flux_bass,
        spectral.flux_mid,
        spectral.flux_high,
        spectral.spectral_flux,
    ):
        assert series.shape == (spectral.frames,)
        assert series.dtype == np.float32
        assert np.isfinite(series).all()
        assert float(series.min()) >= 0.0
        assert float(series.max()) <= 1.0

    e_bass = spectral.energy_at_time(0.5, window_radius=2)
    e_mid = spectral.energy_at_time(1.5, window_radius=2)
    e_high = spectral.energy_at_time(2.5, window_radius=2)

    assert e_bass["bass"] > 0.75 and e_bass["mid"] < 0.15 and e_bass["high"] < 0.15
    assert e_mid["mid"] > 0.75 and e_mid["bass"] < 0.15 and e_mid["high"] < 0.15
    assert e_high["high"] > 0.75 and e_high["bass"] < 0.15 and e_high["mid"] < 0.15


def test_spectral_flux_captures_percussive_attacks_and_band_dominance(tmp_path: Path) -> None:
    sr = DEFAULT_SAMPLE_RATE
    total_samples = int(sr * 2.2)
    audio = np.zeros((total_samples,), dtype=np.float32)

    # Três ataques isolados em 0.50s (BASS), 1.00s (MID) e 1.50s (HIGH)
    burst_specs = [
        (0.50, 90.0, 0.05),
        (1.00, 1_000.0, 0.04),
        (1.50, 5_500.0, 0.03),
    ]
    burst_len = int(sr * 0.25)
    burst_t = np.arange(burst_len, dtype=np.float32) / float(sr)
    for start_sec, freq_hz, decay in burst_specs:
        start_idx = int(round(start_sec * sr))
        env = np.exp(-burst_t / decay)
        audio[start_idx : start_idx + burst_len] += 0.5 * env * np.sin(
            2.0 * math.pi * freq_hz * burst_t
        )

    wav_path = tmp_path / "attacks.wav"
    sf.write(str(wav_path), audio, sr, subtype="PCM_16")

    decoded = decode_audio_file(wav_path)
    spectral = extract_spectral_features(decoded.log_mel, config=decoded.config)

    def _max_window(series: np.ndarray, time_sec: float, radius: int = 3) -> float:
        idx = decoded.config.time_to_frame(time_sec)
        lo = max(0, idx - radius)
        hi = min(spectral.frames, idx + radius + 1)
        return float(series[lo:hi].max())

    assert _max_window(spectral.flux_bass, 0.50) > 0.70
    assert _max_window(spectral.flux_mid, 1.00) > 0.70
    assert _max_window(spectral.flux_high, 1.50) > 0.70

    assert _max_window(spectral.spectral_flux, 0.50) > 0.40
    assert _max_window(spectral.spectral_flux, 1.00) > 0.40
    assert _max_window(spectral.spectral_flux, 1.50) > 0.40

    # Região de silêncio antes do primeiro golpe deve ter fluxo ~0
    assert _max_window(spectral.spectral_flux, 0.20) < 0.05

    assert spectral.dominant_band_at_time(0.50, window_radius=3) == "BASS"
    assert spectral.dominant_band_at_time(1.00, window_radius=3) == "MID"
    assert spectral.dominant_band_at_time(1.50, window_radius=3) == "HIGH"


def test_spectral_handles_silence_steady_tone_and_determinism() -> None:
    cfg = AudioDecodeConfig()
    silence_waveform = torch.zeros((1, DEFAULT_SAMPLE_RATE), dtype=torch.float32)
    silence_mel = extract_log_mel(silence_waveform, cfg)
    silence_spec = extract_spectral_features(silence_mel, config=cfg)

    for arr in (
        silence_spec.bass,
        silence_spec.mid,
        silence_spec.high,
        silence_spec.total_energy,
        silence_spec.flux_bass,
        silence_spec.flux_mid,
        silence_spec.flux_high,
        silence_spec.spectral_flux,
    ):
        assert float(arr.max()) == 0.0
        assert float(arr.min()) == 0.0

    # Tom contínuo de 100 Hz deve manter energia BASS ativa e fluxo quase nulo no miolo
    t = torch.arange(DEFAULT_SAMPLE_RATE * 2, dtype=torch.float32) / float(DEFAULT_SAMPLE_RATE)
    steady_wave = 0.2 * torch.sin(2.0 * math.pi * 100.0 * t).unsqueeze(0)
    steady_mel = extract_log_mel(steady_wave, cfg)
    steady_a = extract_spectral_features(steady_mel, config=cfg)
    steady_b = extract_spectral_features(steady_mel, config=cfg)

    e_mid = steady_a.energy_at_time(1.0, window_radius=2)
    assert e_mid["bass"] > 0.80
    assert e_mid["mid"] < 0.10
    assert e_mid["high"] < 0.10
    assert steady_a.dominant_band_at_time(1.0, window_radius=2) in BAND_NAMES
    assert float(steady_a.spectral_flux[10:-10].max()) < 0.05

    assert np.array_equal(steady_a.bass, steady_b.bass)
    assert np.array_equal(steady_a.spectral_flux, steady_b.spectral_flux)


def test_spectral_aligns_with_real_tcn_inference_frames(tmp_path: Path) -> None:
    sr = DEFAULT_SAMPLE_RATE
    t = np.arange(int(sr * 1.5), dtype=np.float32) / float(sr)
    wave = 0.2 * np.sin(2.0 * math.pi * 120.0 * t) + 0.1 * np.sin(2.0 * math.pi * 1500.0 * t)
    wav_path = tmp_path / "combo.wav"
    sf.write(str(wav_path), wave.astype(np.float32), sr, subtype="PCM_16")

    loaded = load_tcn_model(_resolve_release_model_path(), verify_sha256=True)
    assert loaded.metadata is not None
    cfg = AudioDecodeConfig.from_model_metadata(loaded.metadata)

    decoded = decode_audio_file(wav_path, config=cfg)
    spectral = extract_spectral_features(decoded.log_mel, config=cfg)
    tcn_out = loaded.predict_proba(decoded.log_mel)

    assert spectral.frames == tcn_out.frames == decoded.metadata.num_frames
