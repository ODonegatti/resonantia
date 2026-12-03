"""Testes unitários do pipeline torchaudio Log-Mel em resonantia_ml.data.audio_features."""

from __future__ import annotations

import math
import shutil
import subprocess
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf
import torch
import torchaudio

from resonantia_ml.data.audio_features import (
    DEFAULT_HOP_LENGTH,
    DEFAULT_N_FFT,
    DEFAULT_N_MELS,
    DEFAULT_SAMPLE_RATE,
    LogMelConfig,
    compute_file_sha256,
    extract_log_mel,
    extract_log_mel_from_file,
    load_audio_mono,
    mix_to_mono,
    normalize_waveform,
)


def _make_sine_stereo(sample_rate: int, duration_sec: float, freq_hz: float = 440.0) -> np.ndarray:
    num_samples = int(round(sample_rate * duration_sec))
    t = np.arange(num_samples, dtype=np.float32) / float(sample_rate)
    left = 0.25 * np.sin(2.0 * math.pi * freq_hz * t)
    right = 0.15 * np.sin(2.0 * math.pi * (freq_hz * 1.5) * t)
    return np.stack([left, right], axis=1).astype(np.float32)


def test_log_mel_config_blueprint_defaults_and_roundtrip() -> None:
    cfg = LogMelConfig()
    assert cfg.sample_rate == 22_050
    assert cfg.n_fft == 1_024
    assert cfg.hop_length == 256
    assert cfg.n_mels == 80
    assert math.isclose(cfg.frame_duration_sec, 256.0 / 22_050.0, rel_tol=1e-6)
    assert cfg.time_to_frame(0.0) == 0
    assert cfg.time_to_frame(1.0) == 86
    assert math.isclose(cfg.frame_to_time(86), 86 * 256 / 22_050, rel_tol=1e-6)

    reconstructed = LogMelConfig.from_dict(cfg.to_dict())
    assert reconstructed == cfg


@pytest.mark.parametrize(
    "kwargs",
    [
        {"sample_rate": 4000},
        {"n_fft": 32},
        {"hop_length": 0},
        {"hop_length": 2048},
        {"n_mels": 4},
        {"f_min": -1.0},
        {"f_max": 20_000.0},
        {"target_rms": 0.0},
        {"max_peak": 1.2},
    ],
)
def test_log_mel_config_rejects_invalid_params(kwargs: dict[str, object]) -> None:
    with pytest.raises(ValueError):
        LogMelConfig(**kwargs)  # type: ignore[arg-type]


def test_mix_to_mono_sanitizes_and_validates() -> None:
    stereo = torch.tensor([[1.0, float("nan"), 0.5], [0.0, 0.5, float("inf")]], dtype=torch.float32)
    mono = mix_to_mono(stereo)
    assert mono.shape == (1, 3)
    assert torch.isfinite(mono).all()
    assert math.isclose(float(mono[0, 0].item()), 0.5, abs_tol=1e-6)

    with pytest.raises(ValueError):
        mix_to_mono(torch.empty(0))

    with pytest.raises(ValueError):
        mix_to_mono(torch.zeros((1, 2, 10)))


def test_normalize_waveform_handles_silence_and_peak_limit() -> None:
    silence = torch.zeros((1, 2048), dtype=torch.float32)
    norm_silence = normalize_waveform(silence)
    assert torch.equal(norm_silence, silence)

    # Sinal com impulso forte: limitador deve manter pico <= max_peak
    spiky = torch.zeros((1, 4096), dtype=torch.float32)
    spiky[0, 512] = 1.0
    norm_spiky = normalize_waveform(spiky, target_rms=0.2, max_peak=0.95)
    assert float(norm_spiky.abs().max().item()) <= 0.9501

    # Sinal senoidal constante deve atingir target_rms
    t = torch.arange(22_050, dtype=torch.float32) / 22_050.0
    sine = 0.02 * torch.sin(2.0 * math.pi * 220.0 * t).unsqueeze(0)
    norm_sine = normalize_waveform(sine, target_rms=0.1, max_peak=0.99)
    rms = float(torch.sqrt(torch.mean(norm_sine * norm_sine)).item())
    assert math.isclose(rms, 0.1, rel_tol=1e-3)


def test_extract_log_mel_exact_parity_with_worker_formula() -> None:
    generator = torch.Generator(device="cpu").manual_seed(2026)
    waveform = torch.randn((1, DEFAULT_SAMPLE_RATE), generator=generator, dtype=torch.float32)

    cfg = LogMelConfig(normalize_audio=False)
    actual = extract_log_mel(waveform, cfg)

    worker_transform = torchaudio.transforms.MelSpectrogram(
        sample_rate=DEFAULT_SAMPLE_RATE,
        n_fft=DEFAULT_N_FFT,
        hop_length=DEFAULT_HOP_LENGTH,
        n_mels=DEFAULT_N_MELS,
    )
    expected = torch.log1p(worker_transform(waveform))

    assert actual.shape == (1, 80, expected.shape[-1])
    assert actual.dtype == torch.float32
    assert torch.allclose(actual, expected, atol=1e-6)


def test_load_and_extract_wav_stereo_44100_and_ogg(tmp_path: Path) -> None:
    audio_44k = _make_sine_stereo(sample_rate=44_100, duration_sec=2.0, freq_hz=440.0)
    wav_path = tmp_path / "stereo_44k.wav"
    ogg_path = tmp_path / "stereo_44k.ogg"

    sf.write(str(wav_path), audio_44k, 44_100, subtype="PCM_16")
    sf.write(str(ogg_path), audio_44k, 44_100, format="OGG", subtype="VORBIS")

    log_mel_wav, meta_wav = extract_log_mel_from_file(wav_path)
    assert meta_wav.sha256 == compute_file_sha256(wav_path)
    assert len(meta_wav.sha256) == 64
    assert meta_wav.original_sample_rate == 44_100
    assert meta_wav.original_channels == 2
    assert meta_wav.sample_rate == DEFAULT_SAMPLE_RATE
    assert math.isclose(meta_wav.duration_sec, 2.0, abs_tol=0.02)
    assert log_mel_wav.shape[0] == 1
    assert log_mel_wav.shape[1] == DEFAULT_N_MELS
    assert log_mel_wav.shape[2] >= 170
    assert torch.isfinite(log_mel_wav).all()
    assert float(log_mel_wav.min().item()) >= 0.0

    # Determinismo entre chamadas repetidas
    log_mel_repeat, _ = extract_log_mel_from_file(wav_path)
    assert torch.equal(log_mel_wav, log_mel_repeat)

    # Decodificação OGG Vorbis
    log_mel_ogg, meta_ogg = extract_log_mel_from_file(ogg_path)
    assert meta_ogg.sample_rate == DEFAULT_SAMPLE_RATE
    assert log_mel_ogg.shape[1] == DEFAULT_N_MELS
    assert torch.isfinite(log_mel_ogg).all()


def test_load_and_extract_mp3_via_ffmpeg_or_soundfile(tmp_path: Path) -> None:
    ffmpeg_bin = shutil.which("ffmpeg")
    if ffmpeg_bin is None:
        pytest.skip("ffmpeg não disponível fora do container /ml")

    audio = _make_sine_stereo(sample_rate=44_100, duration_sec=1.5, freq_hz=330.0)
    wav_path = tmp_path / "source.wav"
    mp3_path = tmp_path / "encoded.mp3"
    sf.write(str(wav_path), audio, 44_100, subtype="PCM_16")

    completed = subprocess.run(
        [ffmpeg_bin, "-y", "-v", "error", "-i", str(wav_path), "-b:a", "128k", str(mp3_path)],
        capture_output=True,
        check=False,
    )
    assert completed.returncode == 0, completed.stderr.decode("utf-8", errors="replace")

    waveform, meta = load_audio_mono(mp3_path)
    assert waveform.shape[0] == 1
    assert meta.sample_rate == DEFAULT_SAMPLE_RATE
    assert 1.4 <= meta.duration_sec <= 1.7

    log_mel, _ = extract_log_mel_from_file(mp3_path)
    assert log_mel.shape[0] == 1
    assert log_mel.shape[1] == DEFAULT_N_MELS
    assert torch.isfinite(log_mel).all()


def test_missing_audio_file_raises_file_not_found(tmp_path: Path) -> None:
    with pytest.raises(FileNotFoundError):
        load_audio_mono(tmp_path / "nao_existe.wav")
