"""Testes unitários e ponta-a-ponta da estrutura musical (`BPM`, compasso, beats e seções)."""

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
    DetectedPeak,
    PostProcessConfig,
    PostProcessResult,
    postprocess_tcn_outputs,
)
from resonantia_worker.audio.spectral import extract_spectral_features
from resonantia_worker.audio.structure import (
    DEFAULT_FALLBACK_BPM,
    MAX_BPM,
    MIN_BPM,
    TimeSignature,
    analyze_musical_structure,
    build_structured_beats,
    estimate_bpm,
    estimate_time_signature,
    segment_sections,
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


def _synthesize_structured_track(
    *,
    bpm: float,
    beats_per_bar: int,
    duration_sec: float,
    seed: int = 123,
    dynamic_arc: bool = True,
) -> np.ndarray:
    """Sintetiza faixa multi-timbre controlada com arco dinâmico CALM→BUILDUP→DROP→COOLDOWN."""
    sr = DEFAULT_SAMPLE_RATE
    total_samples = int(round(sr * duration_sec))
    audio = np.zeros((total_samples,), dtype=np.float32)
    rng = np.random.default_rng(seed)

    beat_period = 60.0 / bpm
    num_beats = int(math.floor(duration_sec / beat_period))

    kick_t = np.arange(int(sr * 0.14), dtype=np.float32) / float(sr)
    # Kick com sweep 140 -> 50 Hz para marcação forte na TCN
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

    def _section_gain(t_sec: float) -> tuple[float, bool, bool]:
        if not dynamic_arc or duration_sec < 12.0:
            return 0.75, True, True
        frac = t_sec / duration_sec
        if frac < 0.25:
            return 0.22, False, False  # CALM: leve pulso sem hi-hat/snare
        if frac < 0.50:
            ramp = 0.40 + 0.35 * ((frac - 0.25) / 0.25)
            return ramp, True, False  # BUILDUP: adiciona snare crescente
        if frac < 0.75:
            return 1.00, True, True  # DROP: máxima energia + hi-hat dobrado
        return 0.26, False, False  # COOLDOWN: retorna para respiro

    for beat_idx in range(num_beats):
        t_sec = beat_idx * beat_period
        gain, use_snare, use_double_hat = _section_gain(t_sec)
        beat_in_bar = (beat_idx % beats_per_bar) + 1
        start = int(round(t_sec * sr))

        # Downbeat sempre marcado com kick reforçado; tempos médios e snare conforme compasso
        if beat_in_bar == 1:
            pulse = (1.15 * gain) * kick
        elif beats_per_bar == 4 and beat_in_bar == 3:
            pulse = (0.85 * gain) * kick
        elif use_snare and (
            (beats_per_bar == 4 and beat_in_bar in (2, 4))
            or (beats_per_bar == 3 and beat_in_bar in (2, 3))
        ):
            pulse = (0.75 * gain) * snare
        else:
            pulse = (0.40 * gain) * kick

        end = min(total_samples, start + pulse.size)
        audio[start:end] += pulse[: end - start]

        if use_double_hat:
            for sub in (0.0, 0.5):
                hat_start = int(round((t_sec + sub * beat_period) * sr))
                if hat_start < total_samples:
                    hat_end = min(total_samples, hat_start + hat.size)
                    audio[hat_start:hat_end] += (0.35 * gain) * hat[: hat_end - hat_start]

    # Fundo harmônico contínuo suave variando conforme o arco para sustentar total_energy
    t_full = np.arange(total_samples, dtype=np.float32) / float(sr)
    pad_env = np.ones_like(t_full) * 0.08
    if dynamic_arc and duration_sec >= 12.0:
        q1 = int(0.25 * total_samples)
        q2 = int(0.50 * total_samples)
        q3 = int(0.75 * total_samples)
        pad_env[:q1] = 0.05
        pad_env[q1:q2] = np.linspace(0.08, 0.20, q2 - q1, dtype=np.float32)
        pad_env[q2:q3] = 0.28
        pad_env[q3:] = 0.06
    audio += pad_env * np.sin(2.0 * math.pi * 110.0 * t_full)
    return audio.astype(np.float32)


@pytest.mark.parametrize("target_bpm", [90.0, 120.0, 150.0])
def test_estimate_bpm_recovers_tempo_even_with_missed_beats(target_bpm: float) -> None:
    period = 60.0 / target_bpm
    # Remove beat #4 e #11 propositalmente para testar robustez contra outliers
    beats = tuple(
        DetectedPeak(time_sec=round(i * period, 4), strength=0.9, frame_index=i * 20)
        for i in range(16)
        if i not in (4, 11)
    )
    estimated = estimate_bpm(beats)
    assert MIN_BPM <= estimated <= MAX_BPM
    assert estimated == pytest.approx(target_bpm, abs=0.5)


def test_estimate_bpm_uses_autocorr_or_default_fallback() -> None:
    assert estimate_bpm(()) == DEFAULT_FALLBACK_BPM

    dt = DEFAULT_FRAME_DURATION_SEC
    # Curva periódica a 125 BPM (0.48s) com apenas 1 pico acima do limiar
    t_frames = np.arange(600, dtype=np.float64)
    period_frames = 0.48 / dt
    beat_probs = (0.20 + 0.15 * np.cos(2.0 * math.pi * t_frames / period_frames)).astype(
        np.float32
    )
    est = estimate_bpm(
        (DetectedPeak(time_sec=0.0, strength=0.8, frame_index=0),),
        beat_probs=beat_probs,
        frame_duration_sec=dt,
    )
    assert 120.0 <= est <= 130.0


def test_estimate_time_signature_and_anacruse_phase_alignment() -> None:
    # 3/4 com anacruse de 1 batida (primeiro downbeat na batida índice 1)
    period_34 = 0.5
    beats_34 = tuple(
        DetectedPeak(time_sec=round(i * period_34, 4), strength=0.85, frame_index=i * 10)
        for i in range(13)
    )
    downbeats_34 = tuple(
        DetectedPeak(time_sec=round(i * period_34, 4), strength=0.92, frame_index=i * 10)
        for i in range(13)
        if i % 3 == 1
    )
    sig_34, phase_34 = estimate_time_signature(beats_34, downbeats_34, bpm=120.0)
    assert sig_34 == TimeSignature(beats_per_bar=3, beat_unit=4)
    assert phase_34 == 1

    # 4/4 com anacruse de 2 batidas (downbeat no índice 2)
    beats_44 = tuple(
        DetectedPeak(time_sec=round(i * 0.5, 4), strength=0.85, frame_index=i * 10)
        for i in range(16)
    )
    downbeats_44 = tuple(
        DetectedPeak(time_sec=round(i * 0.5, 4), strength=0.95, frame_index=i * 10)
        for i in range(16)
        if i % 4 == 2
    )
    sig_44, phase_44 = estimate_time_signature(beats_44, downbeats_44, bpm=120.0)
    assert sig_44 == TimeSignature(beats_per_bar=4, beat_unit=4)
    assert phase_44 == 2

    cfg = AudioDecodeConfig()
    spec = extract_spectral_features(
        extract_log_mel(torch.zeros((1, DEFAULT_SAMPLE_RATE * 8)), cfg),
        config=cfg,
    )
    structured, used_fallback = build_structured_beats(
        beats_44,
        spec,
        duration_sec=8.0,
        bpm=120.0,
        time_signature=sig_44,
        downbeat_phase=phase_44,
    )
    assert used_fallback is False
    # Índice 0,1 = compasso 1 (tempos 3,4); índice 2 = compasso 2 tempo 1 (downbeat!)
    assert (structured[0].bar, structured[0].beat_in_bar) == (1, 3)
    assert (structured[1].bar, structured[1].beat_in_bar) == (1, 4)
    assert (structured[2].bar, structured[2].beat_in_bar) == (2, 1)
    assert (structured[6].bar, structured[6].beat_in_bar) == (3, 1)


def test_structure_fallback_handles_non_percussive_silence_and_short_tracks() -> None:
    cfg = AudioDecodeConfig()
    duration_sec = 6.0
    silence_mel = extract_log_mel(
        torch.zeros((1, int(DEFAULT_SAMPLE_RATE * duration_sec))),
        cfg,
    )
    spec = extract_spectral_features(silence_mel, config=cfg)

    empty_pp = PostProcessResult(
        beats=(),
        downbeats=(),
        onsets=(),
        hybrid_onset_curve=np.zeros((spec.frames,), dtype=np.float32),
    )
    structure = analyze_musical_structure(empty_pp, spec, duration_sec=duration_sec)

    assert structure.used_beat_fallback is True
    assert structure.bpm == DEFAULT_FALLBACK_BPM
    assert structure.time_signature == TimeSignature(beats_per_bar=4, beat_unit=4)
    assert len(structure.beats) == 12
    assert structure.sections[0].start_sec == 0.0
    assert structure.sections[-1].end_sec == pytest.approx(duration_sec)
    assert all(sec.type == "CALM" and sec.intensity == 0.0 for sec in structure.sections)

    # Faixa curta de 2.0s também garante continuidade exata [0.0, 2.0]
    short_spec = extract_spectral_features(
        extract_log_mel(torch.zeros((1, DEFAULT_SAMPLE_RATE * 2)), cfg),
        config=cfg,
    )
    short_secs = segment_sections(
        structure.beats[:4],
        short_spec,
        duration_sec=2.0,
        time_signature=structure.time_signature,
    )
    assert len(short_secs) == 1
    assert short_secs[0].start_sec == 0.0
    assert short_secs[0].end_sec == pytest.approx(2.0)


def test_end_to_end_real_tcn_audio_to_structure_4_4_and_3_4(tmp_path: Path) -> None:
    loaded = load_tcn_model(_resolve_release_model_path(), verify_sha256=True)
    assert loaded.metadata is not None
    decode_cfg = AudioDecodeConfig.from_model_metadata(loaded.metadata)
    pp_cfg = PostProcessConfig.from_model_metadata(loaded.metadata)

    # 1) Faixa 120 BPM 4/4 (16s) com arco CALM -> BUILDUP -> DROP -> COOLDOWN
    wav_44 = tmp_path / "cathedral_120_4_4.wav"
    audio_44 = _synthesize_structured_track(
        bpm=120.0,
        beats_per_bar=4,
        duration_sec=16.0,
        seed=101,
        dynamic_arc=True,
    )
    sf.write(str(wav_44), audio_44, DEFAULT_SAMPLE_RATE, subtype="PCM_16")

    dec_44 = decode_audio_file(wav_44, config=decode_cfg)
    spec_44 = extract_spectral_features(dec_44.log_mel, config=dec_44.config)
    tcn_44 = loaded.predict_proba(dec_44.log_mel)
    pp_44 = postprocess_tcn_outputs(
        tcn_44.probabilities,
        spec_44,
        config=pp_cfg,
        duration_sec=dec_44.metadata.duration_sec,
    )
    struct_44 = analyze_musical_structure(
        pp_44,
        spec_44,
        duration_sec=dec_44.metadata.duration_sec,
        beat_probs=tcn_44.probabilities[0],
        downbeat_probs=tcn_44.probabilities[1],
    )

    assert struct_44.used_beat_fallback is False
    assert 115.0 <= struct_44.bpm <= 125.0
    assert struct_44.time_signature == TimeSignature(beats_per_bar=4, beat_unit=4)
    assert len(struct_44.beats) >= 20
    assert all(0.0 <= b.time_sec < dec_44.metadata.duration_sec for b in struct_44.beats)
    assert all(1 <= b.beat_in_bar <= 4 and b.bar >= 1 for b in struct_44.beats)
    assert all(
        0.0 <= b.energy.bass <= 1.0
        and 0.0 <= b.energy.mid <= 1.0
        and 0.0 <= b.energy.high <= 1.0
        for b in struct_44.beats
    )

    # Verifica continuidade exata e cobertura das fases dinâmicas incluindo DROP e CALM/COOLDOWN
    assert struct_44.sections[0].start_sec == 0.0
    assert struct_44.sections[-1].end_sec == pytest.approx(dec_44.metadata.duration_sec, abs=1e-4)
    for prev_sec, next_sec in zip(struct_44.sections[:-1], struct_44.sections[1:], strict=True):
        assert prev_sec.end_sec == pytest.approx(next_sec.start_sec)
        assert prev_sec.end_sec > prev_sec.start_sec
    section_types = {sec.type for sec in struct_44.sections}
    assert "DROP" in section_types
    assert "CALM" in section_types or "COOLDOWN" in section_types

    # Determinismo entre duas chamadas sobre a mesma saída
    struct_44_repeat = analyze_musical_structure(
        pp_44,
        spec_44,
        duration_sec=dec_44.metadata.duration_sec,
        beat_probs=tcn_44.probabilities[0],
        downbeat_probs=tcn_44.probabilities[1],
    )
    assert struct_44 == struct_44_repeat

    # 2) Faixa 105 BPM 3/4 (14s) validando inferência ternária real com a TCN
    wav_34 = tmp_path / "waltz_105_3_4.wav"
    audio_34 = _synthesize_structured_track(
        bpm=105.0,
        beats_per_bar=3,
        duration_sec=14.0,
        seed=202,
        dynamic_arc=False,
    )
    sf.write(str(wav_34), audio_34, DEFAULT_SAMPLE_RATE, subtype="PCM_16")

    dec_34 = decode_audio_file(wav_34, config=decode_cfg)
    spec_34 = extract_spectral_features(dec_34.log_mel, config=dec_34.config)
    tcn_34 = loaded.predict_proba(dec_34.log_mel)
    pp_34 = postprocess_tcn_outputs(
        tcn_34.probabilities,
        spec_34,
        config=pp_cfg,
        duration_sec=dec_34.metadata.duration_sec,
    )
    struct_34 = analyze_musical_structure(
        pp_34,
        spec_34,
        duration_sec=dec_34.metadata.duration_sec,
        beat_probs=tcn_34.probabilities[0],
        downbeat_probs=tcn_34.probabilities[1],
    )
    assert 100.0 <= struct_34.bpm <= 110.0
    assert struct_34.time_signature == TimeSignature(beats_per_bar=3, beat_unit=4)
    assert all(1 <= b.beat_in_bar <= 3 for b in struct_34.beats)
