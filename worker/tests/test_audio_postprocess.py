"""Testes unitários e de integração do pós-processamento TCN e fusão híbrida de onsets."""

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
from resonantia_worker.audio.postprocess import (
    DEFAULT_FRAME_DURATION_SEC,
    HeadPeakConfig,
    PostProcessConfig,
    fuse_hybrid_onset_curve,
    pick_peaks_1d,
    postprocess_tcn_outputs,
    smooth_probabilities,
)
from resonantia_worker.audio.spectral import extract_spectral_features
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


def _make_pulse_curve(
    num_frames: int,
    peak_times_sec: list[tuple[float, float]],
    *,
    sigma_frames: float = 1.2,
    dt: float = DEFAULT_FRAME_DURATION_SEC,
) -> np.ndarray:
    curve = np.zeros((num_frames,), dtype=np.float32)
    frames = np.arange(num_frames, dtype=np.float64)
    for time_sec, amp in peak_times_sec:
        center = time_sec / dt
        gauss = amp * np.exp(-0.5 * ((frames - center) / sigma_frames) ** 2)
        curve = np.maximum(curve, gauss.astype(np.float32))
    return curve


def test_load_postprocess_config_from_real_tcn_metadata() -> None:
    model_path = _resolve_release_model_path()
    meta_path = model_path.with_suffix(".meta.json")
    loaded = load_tcn_model(model_path, verify_sha256=True)
    assert loaded.metadata is not None

    cfg_from_model = PostProcessConfig.from_model_metadata(loaded.metadata)
    cfg_from_file = PostProcessConfig.from_meta_json_file(meta_path)

    assert cfg_from_model == cfg_from_file
    assert cfg_from_model.beat.threshold == pytest.approx(0.46)
    assert cfg_from_model.downbeat.threshold == pytest.approx(0.58)
    assert cfg_from_model.onset.threshold == pytest.approx(0.60)
    assert cfg_from_model.beat.min_distance_ms == pytest.approx(250.0)
    assert cfg_from_model.downbeat.min_distance_ms == pytest.approx(600.0)
    assert cfg_from_model.onset.min_distance_ms == pytest.approx(50.0)
    assert cfg_from_model.onset_tcn_weight == pytest.approx(0.65)
    assert cfg_from_model.onset_flux_weight == pytest.approx(0.35)


def test_pick_peaks_1d_subframe_plateau_and_refractory_suppression() -> None:
    dt = 0.01  # 10 ms/frame para conta exata
    curve = np.zeros((200,), dtype=np.float32)
    # Platô simétrico em 20..22 (centro 21 -> 0.210s)
    curve[20:23] = 0.90
    # Pico assimétrico próximo a 50.25 frames (0.5025s) e pico mais fraco dentro da janela refratária (0.58s)
    curve[49] = 0.55
    curve[50] = 0.92
    curve[51] = 0.72
    curve[58] = 0.70  # < 150ms de 0.50s -> deve ser suprimido
    # Pico claro em 100 (1.00s) com suporte realista de janela
    curve[99] = 0.45
    curve[100] = 0.90
    curve[101] = 0.45

    smoothed = smooth_probabilities(curve, window_frames=3)
    assert smoothed.shape == curve.shape

    peaks = pick_peaks_1d(
        curve,
        HeadPeakConfig(
            threshold=0.50,
            min_distance_ms=150.0,
            smooth_window_frames=3,
            local_max_radius=2,
            adaptive_window_frames=17,
            adaptive_delta=0.05,
            subframe_interpolation=True,
        ),
        frame_duration_sec=dt,
        duration_sec=2.0,
    )
    assert len(peaks) == 3
    assert peaks[0].time_sec == pytest.approx(0.21, abs=0.01)
    assert 0.50 < peaks[1].time_sec < 0.515
    assert peaks[2].time_sec == pytest.approx(1.00, abs=0.01)
    assert all(0.0 < p.strength <= 1.0 for p in peaks)


def test_hybrid_onset_fusion_balances_tcn_flux_and_classifies_band(tmp_path: Path) -> None:
    sr = DEFAULT_SAMPLE_RATE
    total_samples = int(sr * 2.2)
    audio = np.zeros((total_samples,), dtype=np.float32)

    # Três ataques curtos em 0.50s (BASS), 1.00s (MID) e 1.50s (HIGH)
    bursts = [(0.50, 90.0, 0.05), (1.00, 1_000.0, 0.04), (1.50, 5_500.0, 0.03)]
    burst_t = np.arange(int(sr * 0.20), dtype=np.float32) / float(sr)
    for start_sec, freq_hz, decay in bursts:
        idx = int(round(start_sec * sr))
        env = np.exp(-burst_t / decay)
        audio[idx : idx + burst_t.size] += 0.5 * env * np.sin(2.0 * math.pi * freq_hz * burst_t)

    wav_path = tmp_path / "hybrid_onsets.wav"
    sf.write(str(wav_path), audio, sr, subtype="PCM_16")
    decoded = decode_audio_file(wav_path)
    spectral = extract_spectral_features(decoded.log_mel, config=decoded.config)
    n_frames = spectral.frames

    # TCN traz onset em 0.50s e 1.00s (~0.85), mas fica abaixo do corte (0.30) em 1.50s onde o fluxo auxilia
    beat_probs = _make_pulse_curve(n_frames, [(0.50, 0.90), (1.00, 0.90), (1.50, 0.90)])
    downbeat_probs = _make_pulse_curve(n_frames, [(0.50, 0.85)])
    onset_probs = _make_pulse_curve(n_frames, [(0.50, 0.85), (1.00, 0.85), (1.50, 0.30)])

    hybrid = fuse_hybrid_onset_curve(onset_probs, spectral.spectral_flux)
    assert hybrid.shape == (n_frames,)
    assert float(hybrid.min()) >= 0.0
    assert float(hybrid.max()) <= 1.0

    # No pico de 0.50s, a fórmula 0.65 * onset + 0.35 * flux eleva ambos os sinais
    idx_05 = decoded.config.time_to_frame(0.50)
    expected_val = 0.65 * float(onset_probs[idx_05]) + 0.35 * float(spectral.spectral_flux[idx_05])
    assert float(hybrid[idx_05]) == pytest.approx(expected_val, abs=1e-5)

    # TCN pura em 0.35 perderia 1.50s (0.30 < 0.35); com fusão híbrida e limiar 0.30, 1.50s dispara
    cfg_relaxed = PostProcessConfig(
        onset=HeadPeakConfig(
            threshold=0.30,
            min_distance_ms=50.0,
            smooth_window_frames=3,
            local_max_radius=1,
            adaptive_window_frames=17,
            adaptive_delta=0.05,
        )
    )
    probs = np.stack([beat_probs, downbeat_probs, onset_probs], axis=0)
    result = postprocess_tcn_outputs(
        probs,
        spectral,
        config=cfg_relaxed,
        duration_sec=decoded.metadata.duration_sec,
    )

    assert len(result.onsets) >= 3
    bands_by_target = {}
    for target in (0.50, 1.00, 1.50):
        nearest = min(result.onsets, key=lambda o: abs(o.time_sec - target))
        assert abs(nearest.time_sec - target) <= 0.04
        bands_by_target[target] = nearest.band

    assert bands_by_target == {0.50: "BASS", 1.00: "MID", 1.50: "HIGH"}


def test_sparse_onset_fallback_activates_on_real_signal_but_stays_zero_on_silence(
    tmp_path: Path,
) -> None:
    cfg = AudioDecodeConfig()
    silence_mel = extract_log_mel(torch.zeros((1, DEFAULT_SAMPLE_RATE * 2)), cfg)
    silence_spec = extract_spectral_features(silence_mel, config=cfg)
    zero_probs = np.zeros((3, silence_spec.frames), dtype=np.float32)

    silent_res = postprocess_tcn_outputs(zero_probs, silence_spec, duration_sec=2.0)
    assert silent_res.beats == ()
    assert silent_res.downbeats == ()
    assert silent_res.onsets == ()

    # Faixa com ataque nítido no fluxo (flux≈1.0 -> hybrid≈0.35) mas onset_prob TCN zerado
    sr = DEFAULT_SAMPLE_RATE
    audio = np.zeros((int(sr * 1.5),), dtype=np.float32)
    burst_t = np.arange(int(sr * 0.2), dtype=np.float32) / float(sr)
    idx = int(round(0.6 * sr))
    audio[idx : idx + burst_t.size] = 0.5 * np.exp(-burst_t / 0.04) * np.sin(
        2.0 * math.pi * 800.0 * burst_t
    )
    wav_path = tmp_path / "acoustic_flux_only.wav"
    sf.write(str(wav_path), audio, sr, subtype="PCM_16")
    decoded = decode_audio_file(wav_path)
    spec = extract_spectral_features(decoded.log_mel, config=decoded.config)

    conservative_tcn = np.zeros((3, spec.frames), dtype=np.float32)
    conservative_tcn[2] = 0.15  # abaixo de 0.60 mesmo somado a 0.35 * 1.0 = 0.4475
    res = postprocess_tcn_outputs(
        conservative_tcn,
        spec,
        config=PostProcessConfig(),
        duration_sec=decoded.metadata.duration_sec,
    )
    assert len(res.onsets) >= 1
    assert any(abs(o.time_sec - 0.60) <= 0.05 and o.band == "MID" for o in res.onsets)


def test_real_tcn_inference_and_postprocess_are_deterministic(tmp_path: Path) -> None:
    sr = DEFAULT_SAMPLE_RATE
    duration_sec = 6.0
    total_samples = int(sr * duration_sec)
    audio = np.zeros((total_samples,), dtype=np.float32)

    # Batida 120 BPM (0.5s) com kick nos tempos 1 e 3 e snare nos tempos 2 e 4
    beat_period = 0.5
    kick_t = np.arange(int(sr * 0.15), dtype=np.float32) / float(sr)
    kick = 0.6 * np.exp(-kick_t / 0.05) * np.sin(2.0 * math.pi * 75.0 * kick_t)
    snare_t = np.arange(int(sr * 0.10), dtype=np.float32) / float(sr)
    rng = np.random.default_rng(7)
    snare = 0.4 * np.exp(-snare_t / 0.03) * (
        np.sin(2.0 * math.pi * 1_100.0 * snare_t) + 0.3 * rng.standard_normal(snare_t.size)
    ).astype(np.float32)

    for beat_idx in range(12):
        start = int(round(beat_idx * beat_period * sr))
        pulse = kick if (beat_idx % 2 == 0) else snare
        end = min(total_samples, start + pulse.size)
        audio[start:end] += pulse[: end - start]

    wav_path = tmp_path / "real_tcn_120bpm.wav"
    sf.write(str(wav_path), audio, sr, subtype="PCM_16")

    loaded = load_tcn_model(_resolve_release_model_path(), verify_sha256=True)
    assert loaded.metadata is not None
    decode_cfg = AudioDecodeConfig.from_model_metadata(loaded.metadata)
    pp_cfg = PostProcessConfig.from_model_metadata(loaded.metadata)

    decoded = decode_audio_file(wav_path, config=decode_cfg)
    spectral = extract_spectral_features(decoded.log_mel, config=decoded.config)
    probs = loaded.predict_proba(decoded.log_mel).probabilities

    res_a = postprocess_tcn_outputs(
        probs,
        spectral,
        config=pp_cfg,
        duration_sec=decoded.metadata.duration_sec,
    )
    res_b = postprocess_tcn_outputs(
        probs,
        spectral,
        config=pp_cfg,
        duration_sec=decoded.metadata.duration_sec,
    )

    assert res_a.beats == res_b.beats
    assert res_a.downbeats == res_b.downbeats
    assert res_a.onsets == res_b.onsets
    assert np.array_equal(res_a.hybrid_onset_curve, res_b.hybrid_onset_curve)
    assert len(res_a.beats) >= 8
    assert len(res_a.onsets) >= 8
