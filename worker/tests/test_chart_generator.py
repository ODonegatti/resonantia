"""Testes unitários e E2E do sintetizador determinístico `EncounterChart JSON v1`."""

from __future__ import annotations

import math
from pathlib import Path

import numpy as np
import soundfile as sf

from resonantia_worker.audio import (
    DEFAULT_SAMPLE_RATE,
    AudioDecodeConfig,
    PostProcessConfig,
    analyze_musical_structure,
    decode_audio_file,
    extract_spectral_features,
    postprocess_tcn_outputs,
)
from resonantia_worker.chart import (
    ALLOWED_MVP_ENEMIES,
    TrackMetadataInput,
    canonical_chart_json,
    generate_encounter_chart,
    validate_encounter_chart,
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


def _build_full_arc_audio(duration_sec: float = 16.0, bpm: float = 120.0) -> np.ndarray:
    sr = DEFAULT_SAMPLE_RATE
    total_samples = int(round(sr * duration_sec))
    audio = np.zeros((total_samples,), dtype=np.float32)
    rng = np.random.default_rng(314)
    beat_period = 60.0 / bpm
    num_beats = int(math.floor(duration_sec / beat_period))

    kick_t = np.arange(int(sr * 0.14), dtype=np.float32) / float(sr)
    kick_phase = 2.0 * math.pi * (50.0 * kick_t + 90.0 * (1.0 - np.exp(-kick_t / 0.03)) * 0.03)
    kick = np.exp(-kick_t / 0.055) * np.sin(kick_phase)

    snare_t = np.arange(int(sr * 0.11), dtype=np.float32) / float(sr)
    snare = np.exp(-snare_t / 0.032) * (
        0.55 * np.sin(2.0 * math.pi * 220.0 * snare_t)
        + 0.45 * rng.standard_normal(snare_t.size)
    ).astype(np.float32)

    hat_t = np.arange(int(sr * 0.045), dtype=np.float32) / float(sr)
    hat = np.exp(-hat_t / 0.012) * (
        0.65 * np.sin(2.0 * math.pi * 6_200.0 * hat_t)
        + 0.35 * rng.standard_normal(hat_t.size)
    ).astype(np.float32)

    for beat_idx in range(num_beats):
        t_sec = beat_idx * beat_period
        frac = t_sec / duration_sec
        if frac < 0.25:
            gain, use_snare, use_hat = 0.22, False, False
        elif frac < 0.50:
            gain, use_snare, use_hat = 0.58, True, False
        elif frac < 0.75:
            gain, use_snare, use_hat = 1.00, True, True
        else:
            gain, use_snare, use_hat = 0.26, False, False

        beat_in_bar = (beat_idx % 4) + 1
        start = int(round(t_sec * sr))
        if beat_in_bar == 1:
            pulse = (1.15 * gain) * kick
        elif beat_in_bar == 3:
            pulse = (0.85 * gain) * kick
        elif use_snare:
            pulse = (0.75 * gain) * snare
        else:
            pulse = (0.40 * gain) * kick

        end = min(total_samples, start + pulse.size)
        audio[start:end] += pulse[: end - start]

        if use_hat:
            for sub in (0.0, 0.5):
                hat_start = int(round((t_sec + sub * beat_period) * sr))
                if hat_start < total_samples:
                    hat_end = min(total_samples, hat_start + hat.size)
                    audio[hat_start:hat_end] += (0.35 * gain) * hat[: hat_end - hat_start]

    t_full = np.arange(total_samples, dtype=np.float32) / float(sr)
    pad_env = np.empty_like(t_full)
    q1, q2, q3 = int(0.25 * total_samples), int(0.50 * total_samples), int(0.75 * total_samples)
    pad_env[:q1] = 0.05
    pad_env[q1:q2] = np.linspace(0.08, 0.20, q2 - q1, dtype=np.float32)
    pad_env[q2:q3] = 0.28
    pad_env[q3:] = 0.06
    audio += pad_env * np.sin(2.0 * math.pi * 110.0 * t_full)
    return audio.astype(np.float32)


def test_generate_encounter_chart_is_bit_deterministic_and_valid_with_real_tcn(
    tmp_path: Path,
) -> None:
    wav_path = tmp_path / "cathedral_boss.wav"
    sf.write(str(wav_path), _build_full_arc_audio(), DEFAULT_SAMPLE_RATE, subtype="PCM_16")

    loaded = load_tcn_model(_resolve_release_model_path(), verify_sha256=True)
    assert loaded.metadata is not None
    decode_cfg = AudioDecodeConfig.from_model_metadata(loaded.metadata)
    pp_cfg = PostProcessConfig.from_model_metadata(loaded.metadata)

    decoded = decode_audio_file(wav_path, config=decode_cfg)
    spectral = extract_spectral_features(decoded.log_mel, config=decoded.config)
    tcn_out = loaded.predict_proba(decoded.log_mel)
    pp_res = postprocess_tcn_outputs(
        tcn_out.probabilities,
        spectral,
        config=pp_cfg,
        duration_sec=decoded.metadata.duration_sec,
    )
    structure = analyze_musical_structure(
        pp_res,
        spectral,
        duration_sec=decoded.metadata.duration_sec,
        beat_probs=tcn_out.probabilities[0],
        downbeat_probs=tcn_out.probabilities[1],
    )

    fixed_ts = "2026-12-05T16:00:00Z"
    track_input = TrackMetadataInput(
        sha256=decoded.metadata.sha256,
        title="Cathedral Boss",
        artist="Resonantia Synth",
        sample_rate_hz=decoded.metadata.sample_rate,
    )

    chart_a = generate_encounter_chart(
        structure,
        track=track_input,
        model_version=loaded.metadata.model_version,
        generated_at=fixed_ts,
    )
    chart_b = generate_encounter_chart(
        structure,
        track=track_input,
        model_version=loaded.metadata.model_version,
        generated_at=fixed_ts,
    )

    assert canonical_chart_json(chart_a) == canonical_chart_json(chart_b)
    validate_encounter_chart(chart_a)

    events = chart_a["events"]
    assert len(events) >= 10
    present_enemies = {
        evt["enemy_type"] for evt in events if evt.get("enemy_type") is not None
    }
    assert present_enemies.issubset(ALLOWED_MVP_ENEMIES)
    assert present_enemies == ALLOWED_MVP_ENEMIES
    assert any(evt["type"] == "BOSS_PHASE" and evt["enemy_type"] == "SERAPH_ROSACEA" for evt in events)
    assert any(evt["type"] == "ARENA_PULSE" and evt["enemy_type"] is None for evt in events)
    assert all(0.0 <= evt["angle_deg"] < 360.0 for evt in events)
    assert all(evt["time_sec"] - evt["telegraph_sec"] >= 0.0 for evt in events)


def test_generate_encounter_chart_sanitizes_blank_metadata_and_handles_silence(
    tmp_path: Path,
) -> None:
    silence_path = tmp_path / "silence.wav"
    sf.write(str(silence_path), np.zeros((DEFAULT_SAMPLE_RATE * 4,), dtype=np.float32), DEFAULT_SAMPLE_RATE)

    loaded = load_tcn_model(_resolve_release_model_path(), verify_sha256=True)
    assert loaded.metadata is not None
    decoded = decode_audio_file(
        silence_path,
        config=AudioDecodeConfig.from_model_metadata(loaded.metadata),
    )
    spectral = extract_spectral_features(decoded.log_mel, config=decoded.config)
    tcn_out = loaded.predict_proba(decoded.log_mel)
    pp_res = postprocess_tcn_outputs(
        tcn_out.probabilities,
        spectral,
        config=PostProcessConfig.from_model_metadata(loaded.metadata),
        duration_sec=decoded.metadata.duration_sec,
    )
    structure = analyze_musical_structure(
        pp_res,
        spectral,
        duration_sec=decoded.metadata.duration_sec,
        beat_probs=tcn_out.probabilities[0],
        downbeat_probs=tcn_out.probabilities[1],
    )

    chart = generate_encounter_chart(
        structure,
        track=TrackMetadataInput(sha256=decoded.metadata.sha256, title="   ", artist=""),
        generated_at="2026-12-05T16:00:00Z",
    )
    validate_encounter_chart(chart)
    assert chart["track"]["title"] == "Untitled Track"
    assert chart["track"]["artist"] == "Unknown Artist"
    assert len(chart["beats"]) >= 1
    assert len(chart["events"]) >= 1
