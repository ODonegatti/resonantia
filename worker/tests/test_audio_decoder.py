"""Testes unitários e de integração do decoder de áudio determinístico (`/worker`)."""

from __future__ import annotations

import math
import os
import shutil
import subprocess
from pathlib import Path

import numpy as np
import pytest
import soundfile as sf
import torch
import torchaudio

from resonantia_worker.audio.decoder import (
    DEFAULT_HOP_LENGTH,
    DEFAULT_N_FFT,
    DEFAULT_N_MELS,
    DEFAULT_SAMPLE_RATE,
    AudioDecodeConfig,
    AudioDurationError,
    AudioFileNotFoundError,
    AudioFormatError,
    AudioIntegrityError,
    AudioPathSecurityError,
    compute_file_sha256,
    decode_audio_file,
    decode_stored_audio,
    extract_log_mel,
    resolve_confined_audio_path,
)
from resonantia_worker.model import load_tcn_model


def _make_sine_stereo(sample_rate: int, duration_sec: float, freq_hz: float = 440.0) -> np.ndarray:
    num_samples = int(round(sample_rate * duration_sec))
    t = np.arange(num_samples, dtype=np.float32) / float(sample_rate)
    left = 0.25 * np.sin(2.0 * math.pi * freq_hz * t)
    right = 0.15 * np.sin(2.0 * math.pi * (freq_hz * 1.5) * t)
    return np.stack([left, right], axis=1).astype(np.float32)


def _resolve_release_model_path() -> Path:
    candidates = (
        Path("/app/models/resonantia_tcn_v1.pt"),
        Path(__file__).resolve().parents[1] / "models" / "resonantia_tcn_v1.pt",
    )
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    return candidates[0]


def test_decode_wav_and_ogg_stereo_44100_is_deterministic_and_aligned(tmp_path: Path) -> None:
    audio_44k = _make_sine_stereo(sample_rate=44_100, duration_sec=2.0, freq_hz=440.0)
    wav_path = tmp_path / "stereo_44k.wav"
    ogg_path = tmp_path / "stereo_44k.ogg"

    sf.write(str(wav_path), audio_44k, 44_100, subtype="PCM_16")
    sf.write(str(ogg_path), audio_44k, 44_100, format="OGG", subtype="VORBIS")

    expected_wav_sha = compute_file_sha256(wav_path)
    decoded_wav = decode_audio_file(wav_path, expected_sha256=expected_wav_sha.upper())
    decoded_wav_repeat = decode_audio_file(wav_path)

    assert decoded_wav.metadata.sha256 == expected_wav_sha
    assert decoded_wav.metadata.original_sample_rate == 44_100
    assert decoded_wav.metadata.original_channels == 2
    assert decoded_wav.metadata.sample_rate == DEFAULT_SAMPLE_RATE
    assert decoded_wav.metadata.duration_sec == pytest.approx(2.0, abs=0.02)
    assert decoded_wav.metadata.is_silent is False
    assert decoded_wav.metadata.decoder_backend == "soundfile"
    assert decoded_wav.waveform.shape[0] == 1
    assert decoded_wav.log_mel.shape == (1, DEFAULT_N_MELS, decoded_wav.metadata.num_frames)
    assert decoded_wav.log_mel.dtype == torch.float32
    assert torch.isfinite(decoded_wav.log_mel).all()
    assert float(decoded_wav.log_mel.min().item()) >= 0.0

    assert torch.equal(decoded_wav.waveform, decoded_wav_repeat.waveform)
    assert torch.equal(decoded_wav.log_mel, decoded_wav_repeat.log_mel)

    decoded_ogg = decode_audio_file(ogg_path)
    assert decoded_ogg.metadata.sample_rate == DEFAULT_SAMPLE_RATE
    assert decoded_ogg.metadata.duration_sec == pytest.approx(2.0, abs=0.05)
    assert decoded_ogg.log_mel.shape[1] == DEFAULT_N_MELS
    assert torch.isfinite(decoded_ogg.log_mel).all()


def test_decode_mp3_real_and_explicit_fallback_chain(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    ffmpeg_bin = shutil.which("ffmpeg")
    assert ffmpeg_bin is not None, "ffmpeg deve estar disponível no container /worker"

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

    decoded_mp3 = decode_audio_file(mp3_path)
    assert decoded_mp3.metadata.sample_rate == DEFAULT_SAMPLE_RATE
    assert 1.4 <= decoded_mp3.metadata.duration_sec <= 1.7
    assert decoded_mp3.log_mel.shape[:2] == (1, DEFAULT_N_MELS)
    assert torch.isfinite(decoded_mp3.log_mel).all()

    # Força fallback para torchaudio simulando falha do soundfile
    def _fail_sf(*_args: object, **_kwargs: object) -> object:
        raise RuntimeError("soundfile indisponível")

    monkeypatch.setattr("resonantia_worker.audio.decoder.sf.read", _fail_sf)
    decoded_ta = decode_audio_file(wav_path)
    assert decoded_ta.metadata.decoder_backend == "torchaudio"
    assert torch.allclose(decoded_ta.log_mel, decode_audio_file(wav_path).log_mel, atol=1e-6)

    # Força fallback final para ffmpeg simulando falha de soundfile e torchaudio
    def _fail_ta(*_args: object, **_kwargs: object) -> object:
        raise RuntimeError("torchaudio indisponível")

    monkeypatch.setattr("resonantia_worker.audio.decoder.torchaudio.load", _fail_ta)
    decoded_ff = decode_audio_file(mp3_path)
    assert decoded_ff.metadata.decoder_backend == "ffmpeg"
    assert 1.4 <= decoded_ff.metadata.duration_sec <= 1.7
    assert torch.isfinite(decoded_ff.log_mel).all()


def test_log_mel_exact_parity_with_ml_and_tcn_inference(tmp_path: Path) -> None:
    generator = torch.Generator(device="cpu").manual_seed(2026)
    waveform = torch.randn((1, DEFAULT_SAMPLE_RATE), generator=generator, dtype=torch.float32)

    cfg = AudioDecodeConfig(normalize_audio=False)
    actual = extract_log_mel(waveform, cfg)

    expected_transform = torchaudio.transforms.MelSpectrogram(
        sample_rate=DEFAULT_SAMPLE_RATE,
        n_fft=DEFAULT_N_FFT,
        hop_length=DEFAULT_HOP_LENGTH,
        n_mels=DEFAULT_N_MELS,
    )
    expected = torch.log1p(torch.clamp(expected_transform(waveform), min=0.0))
    assert actual.shape == expected.shape
    assert torch.allclose(actual, expected, atol=1e-6)

    # Integração ponta-a-ponta com TorchScript real e sidecar .meta.json
    loaded = load_tcn_model(_resolve_release_model_path(), verify_sha256=True)
    assert loaded.metadata is not None
    model_cfg = AudioDecodeConfig.from_model_metadata(loaded.metadata)

    wav_path = tmp_path / "track.wav"
    sf.write(
        str(wav_path),
        _make_sine_stereo(sample_rate=22_050, duration_sec=1.5, freq_hz=220.0),
        22_050,
        subtype="PCM_16",
    )
    decoded = decode_audio_file(wav_path, config=model_cfg)
    tcn_out = loaded.predict_proba(decoded.log_mel)
    assert tcn_out.frames == decoded.metadata.num_frames


def test_decode_silence_digital_produces_finite_zeros(tmp_path: Path) -> None:
    silence_path = tmp_path / "silence.wav"
    sf.write(str(silence_path), np.zeros((22_050 * 2,), dtype=np.float32), 22_050, subtype="PCM_16")

    decoded = decode_audio_file(silence_path)
    assert decoded.metadata.is_silent is True
    assert decoded.metadata.rms_amplitude == 0.0
    assert decoded.metadata.peak_amplitude == 0.0
    assert torch.isfinite(decoded.waveform).all()
    assert torch.isfinite(decoded.log_mel).all()
    assert float(decoded.waveform.abs().max().item()) == 0.0
    assert float(decoded.log_mel.abs().max().item()) == 0.0


def test_decode_rejects_corrupted_empty_and_missing_files(tmp_path: Path) -> None:
    with pytest.raises(AudioFileNotFoundError) as missing_exc:
        decode_audio_file(tmp_path / "missing.wav")
    assert missing_exc.value.error_code == "AUDIO_FILE_NOT_FOUND"

    empty_path = tmp_path / "empty.wav"
    empty_path.write_bytes(b"")
    with pytest.raises(AudioFormatError) as empty_exc:
        decode_audio_file(empty_path)
    assert empty_exc.value.error_code == "AUDIO_DECODE_FAILED"

    corrupt_path = tmp_path / "corrupt.mp3"
    corrupt_path.write_bytes(b"not-a-valid-mp3-payload-\x00\xff\x12\x34" * 32)
    with pytest.raises(AudioFormatError) as corrupt_exc:
        decode_audio_file(corrupt_path)
    assert corrupt_exc.value.error_code == "AUDIO_DECODE_FAILED"


def test_decode_rejects_sha256_mismatch_and_invalid_hex(tmp_path: Path) -> None:
    wav_path = tmp_path / "valid.wav"
    sf.write(
        str(wav_path),
        _make_sine_stereo(sample_rate=22_050, duration_sec=1.2),
        22_050,
        subtype="PCM_16",
    )

    with pytest.raises(AudioIntegrityError) as invalid_hex:
        decode_audio_file(wav_path, expected_sha256="not-a-sha256")
    assert invalid_hex.value.error_code == "INVALID_SHA256"

    wrong_hash = "0" * 64
    with pytest.raises(AudioIntegrityError) as mismatch:
        decode_audio_file(wav_path, expected_sha256=wrong_hash)
    assert mismatch.value.error_code == "SHA256_MISMATCH"


def test_decode_enforces_duration_guardrails(tmp_path: Path) -> None:
    short_path = tmp_path / "short.wav"
    sf.write(
        str(short_path),
        _make_sine_stereo(sample_rate=22_050, duration_sec=0.5),
        22_050,
        subtype="PCM_16",
    )
    with pytest.raises(AudioDurationError) as short_exc:
        decode_audio_file(short_path)
    assert short_exc.value.error_code == "AUDIO_DURATION_OUT_OF_RANGE"

    # Limite inferior exato (1.0s) deve ser aceito
    exact_min_path = tmp_path / "exact_1s.wav"
    sf.write(
        str(exact_min_path),
        _make_sine_stereo(sample_rate=22_050, duration_sec=1.0),
        22_050,
        subtype="PCM_16",
    )
    decoded_min = decode_audio_file(exact_min_path)
    assert decoded_min.metadata.duration_sec == pytest.approx(1.0, abs=1e-4)

    # Limite superior configurável validado em áudio de 2.5s
    long_path = tmp_path / "too_long_for_cap.wav"
    sf.write(
        str(long_path),
        _make_sine_stereo(sample_rate=22_050, duration_sec=2.5),
        22_050,
        subtype="PCM_16",
    )
    with pytest.raises(AudioDurationError) as long_exc:
        decode_audio_file(long_path, config=AudioDecodeConfig(max_duration_sec=2.0))
    assert long_exc.value.error_code == "AUDIO_DURATION_OUT_OF_RANGE"


def test_confined_storage_blocks_path_traversal_and_symlink_escape(tmp_path: Path) -> None:
    storage_dir = tmp_path / "uploads"
    storage_dir.mkdir()
    nested = storage_dir / "2026"
    nested.mkdir()
    track_path = nested / "track.wav"
    sf.write(
        str(track_path),
        _make_sine_stereo(sample_rate=22_050, duration_sec=1.2),
        22_050,
        subtype="PCM_16",
    )

    outside_file = tmp_path / "secret.wav"
    sf.write(
        str(outside_file),
        _make_sine_stereo(sample_rate=22_050, duration_sec=1.2),
        22_050,
        subtype="PCM_16",
    )

    decoded = decode_stored_audio("2026/track.wav", storage_dir)
    assert decoded.metadata.sha256 == compute_file_sha256(track_path)

    for malicious in (
        "",
        "   ",
        "../secret.wav",
        "2026/../../secret.wav",
        "2026/../2026/track.wav",
        "/etc/passwd",
        "2026\\track.wav",
        "2026/track.wav\x00.mp3",
        ".",
        "2026",
    ):
        with pytest.raises(AudioPathSecurityError) as sec_exc:
            resolve_confined_audio_path(malicious, storage_dir)
        assert sec_exc.value.error_code == "INVALID_AUDIO_PATH"

    escape_link = storage_dir / "escape_link.wav"
    try:
        os.symlink(outside_file, escape_link)
    except OSError:
        pytest.skip("Ambiente sem permissão de criação de symlink")

    with pytest.raises(AudioPathSecurityError) as link_exc:
        decode_stored_audio("escape_link.wav", storage_dir)
    assert link_exc.value.error_code == "INVALID_AUDIO_PATH"
