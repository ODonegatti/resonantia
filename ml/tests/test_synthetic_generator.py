"""Testes unitários e acústicos do gerador sintético em resonantia_ml.data.synthetic_generator."""

from __future__ import annotations

import json
import math
import random
from pathlib import Path

import numpy as np
import pytest
import torch

from resonantia_ml.data import (
    DEFAULT_N_MELS,
    DEFAULT_SAMPLE_RATE,
    MAX_BPM,
    MIN_BPM,
    LogMelConfig,
    SyntheticGroundTruth,
    SyntheticTrackConfig,
    compute_file_sha256,
    extract_log_mel,
    extract_log_mel_from_file,
    generate_synthetic_dataset,
    generate_synthetic_track,
    save_synthetic_track,
)
from resonantia_ml.data.synthetic_generator import main as cli_main


def test_determinism_same_seed_and_global_rng_isolation() -> None:
    random.seed(999)
    np.random.seed(999)
    py_state_before = random.getstate()
    np_state_before = np.random.get_state()[1].copy()

    cfg = SyntheticTrackConfig(seed=2026, duration_sec=8.0)
    track_a = generate_synthetic_track(cfg)
    track_b = generate_synthetic_track(cfg)

    py_state_after = random.getstate()
    np_state_after = np.random.get_state()[1]

    assert py_state_before == py_state_after
    assert np.array_equal(np_state_before, np_state_after)

    assert torch.equal(track_a.waveform, track_b.waveform)
    assert track_a.ground_truth == track_b.ground_truth
    assert track_a.metadata == track_b.metadata

    track_c = generate_synthetic_track(cfg, seed=2027)
    assert track_c.metadata.seed == 2027
    assert track_c.metadata.waveform_sha256 != track_a.metadata.waveform_sha256
    assert not torch.equal(track_a.waveform, track_c.waveform)


@pytest.mark.parametrize(
    "kwargs",
    [
        {"seed": -1},
        {"duration_sec": 1.5},
        {"duration_sec": 301.0},
        {"sample_rate": 4_000},
        {"bpm": 69.5},
        {"bpm": 175.5},
        {"time_signature": "5/4"},
        {"lead_in_sec": -0.1},
        {"lead_in_sec": 15.5, "duration_sec": 16.0},
        {"swing_ratio": -0.05},
        {"swing_ratio": 0.30},
        {"noise_floor_db": -15.0},
        {"min_onset_separation_ms": -1.0},
        {"target_rms": 0.0},
        {"max_peak": 1.05},
        {"track_id": "   "},
    ],
)
def test_config_validation_rejects_invalid_parameters(kwargs: dict[str, object]) -> None:
    with pytest.raises(ValueError):
        SyntheticTrackConfig(**kwargs)  # type: ignore[arg-type]


@pytest.mark.parametrize(
    ("bpm", "time_sig", "expected_beats_per_bar"),
    [
        (70.0, "4/4", 4),
        (120.0, "4/4", 4),
        (175.0, "4/4", 4),
        (90.0, "3/4", 3),
        (145.0, "3/4", 3),
    ],
)
def test_bpm_grid_and_time_signatures_3_4_and_4_4(
    bpm: float,
    time_sig: str,
    expected_beats_per_bar: int,
) -> None:
    cfg = SyntheticTrackConfig(
        seed=101,
        duration_sec=14.0,
        bpm=bpm,
        time_signature=time_sig,  # type: ignore[arg-type]
        lead_in_sec=0.40,
        swing_ratio=0.0,
    )
    track = generate_synthetic_track(cfg)
    gt = track.ground_truth

    assert track.metadata.bpm == bpm
    assert track.metadata.time_signature == time_sig
    assert track.metadata.beats_per_bar == expected_beats_per_bar

    assert len(gt.beats_ms) >= 12
    assert math.isclose(gt.beats_ms[0], 400.0, abs_tol=0.1)
    assert gt.beats_ms[-1] < 14_000.0

    expected_period_ms = 60_000.0 / bpm
    diffs = np.diff(np.asarray(gt.beats_ms, dtype=np.float64))
    assert np.allclose(diffs, expected_period_ms, atol=0.12)

    assert gt.downbeats_ms == gt.beats_ms[::expected_beats_per_bar]
    assert set(gt.downbeats_ms).issubset(set(gt.beats_ms))

    # Roundtrip JSON e conversão ms -> sec
    assert SyntheticGroundTruth.from_dict(gt.to_dict()) == gt
    assert len(gt.beats_sec) == len(gt.beats_ms)
    assert len(gt.downbeats_sec) == len(gt.downbeats_ms)
    assert len(gt.onsets_sec) == len(gt.onsets_ms)
    assert math.isclose(gt.beats_sec[0], gt.beats_ms[0] / 1000.0, abs_tol=1e-5)


def test_onsets_invariants_and_acoustic_transient_alignment() -> None:
    cfg = SyntheticTrackConfig(
        seed=777,
        duration_sec=10.0,
        bpm=125.0,
        time_signature="4/4",
        lead_in_sec=0.50,
        swing_ratio=0.12,
        enable_dynamic_sections=False,
        add_ambient_noise=False,
        min_onset_separation_ms=15.0,
    )
    track = generate_synthetic_track(cfg)
    sr = track.metadata.sample_rate
    mono = track.waveform.squeeze(0).numpy()
    onsets_ms = track.ground_truth.onsets_ms

    assert track.waveform.shape == (1, int(round(10.0 * sr)))
    assert track.waveform.dtype == torch.float32
    assert torch.isfinite(track.waveform).all()
    assert float(track.waveform.abs().max().item()) <= cfg.max_peak + 1e-4

    # Estritamente crescente e respeitando separação mínima e lead-in
    assert len(onsets_ms) >= 20
    assert onsets_ms[0] >= 499.9
    assert onsets_ms[-1] < 10_000.0
    onset_diffs = np.diff(np.asarray(onsets_ms, dtype=np.float64))
    assert float(np.min(onset_diffs)) >= 14.9

    # Antes do lead-in deve ser silêncio absoluto (zero pré-ringing de filtros)
    lead_end = int(round(0.48 * sr))
    assert float(np.max(np.abs(mono[:lead_end]))) == 0.0

    # Janela curta [t, t + 25 ms] após cada onset deve conter transiente acústico real
    win_samples = int(round(0.025 * sr))
    onset_rms_values: list[float] = []
    for ts_ms in onsets_ms:
        start = int(round((ts_ms / 1000.0) * sr))
        end = min(mono.shape[0], start + win_samples)
        segment = mono[start:end]
        rms = float(np.sqrt(np.mean(segment * segment)))
        onset_rms_values.append(rms)

    assert float(np.median(onset_rms_values)) > 0.04
    assert min(onset_rms_values) > 0.005


def test_multi_timbre_coverage_dynamic_sections_and_log_mel_integration() -> None:
    cfg = SyntheticTrackConfig(
        seed=42,
        duration_sec=20.0,
        bpm=128.0,
        time_signature="4/4",
        lead_in_sec=0.30,
        enable_dynamic_sections=True,
    )
    track = generate_synthetic_track(cfg)
    counts = track.metadata.instrument_event_counts

    # Todos os 5 grupos exigidos nos critérios (kick, snare, hihat, bass, acordes/arpejos) ativos
    for instrument in ("kick", "snare", "hihat", "bass", "chords", "arp"):
        assert counts[instrument] > 0, f"Instrumento sem eventos: {instrument}"

    section_names = [sec.name for sec in track.metadata.sections]
    assert "calm" in section_names
    assert "drop" in section_names
    assert len(track.metadata.sections) >= 4

    # Contraste dinâmico real entre a seção calm e a seção drop no waveform
    sr = track.metadata.sample_rate
    mono = track.waveform.squeeze(0).numpy()
    bar_dur_sec = (60.0 / track.metadata.bpm) * track.metadata.beats_per_bar
    lead_sec = track.metadata.lead_in_ms / 1000.0

    def _section_rms(sec_name: str) -> float:
        sec = next(s for s in track.metadata.sections if s.name == sec_name)
        s0 = int(round((lead_sec + sec.start_bar * bar_dur_sec) * sr))
        s1 = min(mono.shape[0], int(round((lead_sec + (sec.start_bar + sec.num_bars) * bar_dur_sec) * sr)))
        chunk = mono[s0:s1]
        return float(np.sqrt(np.mean(chunk * chunk)))

    rms_calm = _section_rms("calm")
    rms_drop = _section_rms("drop")
    assert rms_drop > rms_calm * 1.35

    # Integração direta com o extrator Log-Mel do Card #1
    mel_cfg = LogMelConfig(sample_rate=DEFAULT_SAMPLE_RATE, normalize_audio=False)
    log_mel = extract_log_mel(track.waveform, mel_cfg)
    assert log_mel.shape[0] == 1
    assert log_mel.shape[1] == DEFAULT_N_MELS
    assert torch.isfinite(log_mel).all()
    assert float(log_mel.min().item()) >= 0.0

    # Presença de energia espectral em graves, médios e agudos
    low_energy = float(log_mel[0, :20, :].mean().item())
    mid_energy = float(log_mel[0, 20:55, :].mean().item())
    high_energy = float(log_mel[0, 55:, :].mean().item())
    assert low_energy > 0.02
    assert mid_energy > 0.01
    assert high_energy > 0.003


def test_save_synthetic_track_and_stratified_dataset_generation(tmp_path: Path) -> None:
    track = generate_synthetic_track(
        SyntheticTrackConfig(seed=314, duration_sec=6.0, bpm=110.0, time_signature="3/4")
    )
    single_dir = tmp_path / "single"
    wav_path, json_path = save_synthetic_track(track, single_dir)

    assert wav_path.is_file()
    assert json_path.is_file()

    payload = json.loads(json_path.read_text(encoding="utf-8"))
    assert payload["has_beat"] is True
    assert payload["has_downbeat"] is True
    assert payload["has_onset"] is True
    assert payload["audio_file"] == wav_path.name
    assert payload["audio_sha256"] == compute_file_sha256(wav_path)
    assert SyntheticGroundTruth.from_dict(payload["ground_truth"]) == track.ground_truth

    log_mel, audio_meta = extract_log_mel_from_file(wav_path)
    assert audio_meta.sample_rate == DEFAULT_SAMPLE_RATE
    assert log_mel.shape[1] == DEFAULT_N_MELS

    # Lote estratificado para consumo futuro em prepare_dataset.py (Card #3)
    batch_dir = tmp_path / "batch"
    dataset = generate_synthetic_dataset(
        6,
        base_seed=5_000,
        duration_range_sec=(6.0, 8.0),
        output_dir=batch_dir,
    )
    assert len(dataset) == 6
    time_sigs = {t.metadata.time_signature for t in dataset}
    assert time_sigs == {"3/4", "4/4"}

    bpms = [t.metadata.bpm for t in dataset]
    assert min(bpms) < 95.0
    assert max(bpms) > 150.0
    assert all(MIN_BPM <= b <= MAX_BPM for b in bpms)
    assert len({t.metadata.track_id for t in dataset}) == 6
    assert len(list(batch_dir.glob("*.wav"))) == 6
    assert len(list(batch_dir.glob("*.json"))) == 6

    # Smoke do CLI
    cli_dir = tmp_path / "cli_out"
    rc = cli_main(["--num-tracks", "2", "--base-seed", "900", "--output-dir", str(cli_dir)])
    assert rc == 0
    assert len(list(cli_dir.glob("*.wav"))) == 2
