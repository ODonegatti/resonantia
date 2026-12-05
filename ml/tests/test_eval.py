"""Testes unitários de peak-picking adaptativo, métricas MIR (±70 ms) e benchmark CPU."""

from __future__ import annotations

import json
import math
from pathlib import Path

import numpy as np
import pytest
import torch

from resonantia_ml.data import LogMelConfig, SplitRatios, prepare_datasets
from resonantia_ml.eval import (
    DEFAULT_FRAME_DURATION_SEC,
    DEFAULT_TOLERANCE_MS,
    HeadPeakConfig,
    PostProcessConfig,
    TrackPrediction,
    benchmark_cpu_latency,
    calibrate_thresholds_on_predictions,
    collect_split_predictions,
    evaluate_predictions,
    match_events_with_tolerance,
    pick_peaks_1d,
    pick_peaks_multihead,
    smooth_probabilities,
)
from resonantia_ml.models import ResonantiaTCN, TCNConfig, export_torchscript


def test_postprocess_config_roundtrip_and_validation() -> None:
    cfg = PostProcessConfig()
    rebuilt = PostProcessConfig.from_dict(cfg.to_dict())
    assert rebuilt == cfg

    updated = cfg.with_thresholds(beat=0.42, downbeat=0.61, onset=0.33)
    assert updated.thresholds_dict() == {"beat": 0.42, "downbeat": 0.61, "onset": 0.33}
    assert updated.beat.min_distance_ms == cfg.beat.min_distance_ms

    with pytest.raises(ValueError):
        HeadPeakConfig(threshold=0.0)
    with pytest.raises(ValueError):
        HeadPeakConfig(threshold=1.0)
    with pytest.raises(ValueError):
        HeadPeakConfig(smooth_window_frames=4)
    with pytest.raises(ValueError):
        HeadPeakConfig(adaptive_window_frames=4)
    with pytest.raises(ValueError):
        HeadPeakConfig(min_distance_ms=-10.0)
    with pytest.raises(ValueError):
        cfg.get_head("tempo")


def test_smooth_probabilities_preserves_length_and_peaks() -> None:
    probs = np.zeros(64, dtype=np.float32)
    probs[20] = 1.0
    smoothed = smooth_probabilities(probs, window_frames=3)

    assert smoothed.shape == probs.shape
    assert smoothed.dtype == np.float32
    assert int(np.argmax(smoothed)) == 20
    assert math.isclose(float(smoothed[20]), 0.5, rel_tol=1e-5)
    assert math.isclose(float(smoothed[19]), 0.25, rel_tol=1e-5)
    assert math.isclose(float(smoothed[21]), 0.25, rel_tol=1e-5)


def test_pick_peaks_refractory_prefers_stronger_peak_and_refines_subframe() -> None:
    dt_sec = 0.01  # 10 ms por frame para contas exatas
    probs = np.zeros(120, dtype=np.float32)

    # Pico 1 assimétrico em torno do frame 20-21 (vértice deslocado para ~20.25 -> ~202.5 ms)
    probs[19] = 0.40
    probs[20] = 0.90
    probs[21] = 0.70

    # Pico secundário mais fraco dentro da janela refratária (250 ms) no frame 32 (320 ms)
    # e pico dominante mais forte no frame 36 (360 ms) -> refratário deve suprimir frame 32
    # quando comparado ao 20 (120ms < 250ms) e 36 (160ms < 250ms). Colocamos outro pico em 55 (550ms)
    # e um vizinho fraco em 60 (600ms) para validar que 55 vs 60 mantém o maior!
    probs[55] = 0.65
    probs[60] = 0.95

    cfg = HeadPeakConfig(
        threshold=0.40,
        min_distance_ms=200.0,
        smooth_window_frames=1,
        local_max_radius=1,
        adaptive_window_frames=0,
        adaptive_delta=0.0,
        subframe_interpolation=True,
    )
    peaks = pick_peaks_1d(probs, cfg, frame_duration_sec=dt_sec)
    assert len(peaks) == 2

    # Primeiro pico refinado sub-frame deve estar entre 200 ms e 205 ms (exato ~202.14 ms)
    assert 200.0 < peaks[0] < 205.0
    # Entre frame 55 (0.65) e frame 60 (0.95), distantes 50 ms < 200 ms, o dominante (600 ms) vence
    assert math.isclose(peaks[1], 600.0, abs_tol=1e-3)


def test_pick_peaks_adaptive_local_contrast_and_plateaus() -> None:
    dt_sec = 0.01
    # Curva elevada constantemente em 0.60 (sem contraste local) com um único pico real em 0.95
    probs = np.full(100, 0.60, dtype=np.float32)
    probs[40] = 0.95
    probs[41] = 0.95  # platô de 2 frames -> colapsa deterministicamente

    cfg = HeadPeakConfig(
        threshold=0.50,
        min_distance_ms=100.0,
        smooth_window_frames=1,
        local_max_radius=2,
        adaptive_window_frames=15,
        adaptive_delta=0.10,
        subframe_interpolation=False,
    )
    peaks = pick_peaks_1d(probs, cfg, frame_duration_sec=dt_sec)
    assert len(peaks) == 1
    assert peaks[0] in (400.0, 410.0)


def test_pick_peaks_multihead_accepts_3d_and_2d_tensors() -> None:
    probs = torch.zeros((1, 3, 200), dtype=torch.float32)
    probs[0, 0, 50] = 0.95
    probs[0, 1, 100] = 0.95
    probs[0, 2, 150] = 0.95

    cfg = PostProcessConfig(
        beat=HeadPeakConfig(threshold=0.5, smooth_window_frames=1, adaptive_window_frames=0, adaptive_delta=0.0),
        downbeat=HeadPeakConfig(threshold=0.5, smooth_window_frames=1, adaptive_window_frames=0, adaptive_delta=0.0),
        onset=HeadPeakConfig(threshold=0.5, smooth_window_frames=1, adaptive_window_frames=0, adaptive_delta=0.0),
    )
    detected = pick_peaks_multihead(probs, cfg)
    assert set(detected.keys()) == {"beat", "downbeat", "onset"}
    assert len(detected["beat"]) == 1
    assert len(detected["downbeat"]) == 1
    assert len(detected["onset"]) == 1
    assert math.isclose(detected["beat"][0], 50.0 * DEFAULT_FRAME_DURATION_SEC * 1000.0, abs_tol=1e-2)


def test_match_events_tolerance_boundaries_one_to_one_and_edge_cases() -> None:
    # 1. Fronteira exata ±70.0 ms conta como TP; 70.01 ms falha
    exact_edge = match_events_with_tolerance([1000.0, 2000.0], [1070.0, 2070.01], tolerance_ms=DEFAULT_TOLERANCE_MS)
    assert exact_edge.tp == 1
    assert exact_edge.fp == 1
    assert exact_edge.fn == 1
    assert math.isclose(exact_edge.f1, 0.5, abs_tol=1e-6)
    assert exact_edge.mean_abs_error_ms == 70.0

    # 2. Matching estritamente 1-para-1: 2 predições próximas da mesma referência => 1 TP + 1 FP
    double_pred = match_events_with_tolerance([1000.0], [985.0, 1015.0], tolerance_ms=70.0)
    assert double_pred.tp == 1
    assert double_pred.fp == 1
    assert double_pred.fn == 0
    assert math.isclose(double_pred.precision, 0.5, abs_tol=1e-6)
    assert math.isclose(double_pred.recall, 1.0, abs_tol=1e-6)

    # 3. trim_start_ms filtra eventos iniciais
    trimmed = match_events_with_tolerance([500.0, 6000.0], [6020.0], tolerance_ms=70.0, trim_start_ms=5000.0)
    assert trimmed.tp == 1
    assert trimmed.fp == 0
    assert trimmed.fn == 0
    assert trimmed.f1 == 1.0

    # 4. Edge cases vazios
    both_empty = match_events_with_tolerance([], [])
    assert both_empty.f1 == 1.0 and both_empty.mean_abs_error_ms is None
    only_fp = match_events_with_tolerance([], [500.0, 1000.0])
    assert only_fp.tp == 0 and only_fp.fp == 2 and only_fp.f1 == 0.0
    only_fn = match_events_with_tolerance([500.0], [])
    assert only_fn.tp == 0 and only_fn.fn == 1 and only_fn.f1 == 0.0


def test_calibrate_thresholds_and_evaluate_masked_datasets() -> None:
    dt_sec = 0.01  # 10 ms/frame
    t_len = 500  # 5.0 s

    def _make_pred(track_uid: str, dataset: str, *, has_onset: bool, beat_peak_val: float) -> TrackPrediction:
        probs = np.full((3, t_len), 0.05, dtype=np.float32)
        beats_ms = (500.0, 1500.0, 2500.0, 3500.0, 4500.0)
        downbeats_ms = (500.0, 2500.0, 4500.0)
        onsets_ms = (500.0, 1000.0, 1500.0, 2500.0, 3500.0) if has_onset else ()

        for ms in beats_ms:
            probs[0, int(round(ms / 10.0))] = beat_peak_val
        # Ruído falso em 0.25 que threshold baixo capturaria
        probs[0, 100] = 0.25
        probs[0, 300] = 0.25

        for ms in downbeats_ms:
            probs[1, int(round(ms / 10.0))] = 0.72
        probs[1, 150] = 0.20

        if has_onset:
            for ms in onsets_ms:
                probs[2, int(round(ms / 10.0))] = 0.62
            probs[2, 200] = 0.22

        return TrackPrediction(
            track_uid=track_uid,
            dataset=dataset,
            genre="test",
            split="val",
            probabilities=probs,
            ground_truth_ms={"beat": beats_ms, "downbeat": downbeats_ms, "onset": onsets_ms},
            head_mask={"beat": True, "downbeat": True, "onset": has_onset},
            duration_sec=5.0,
            frame_duration_sec=dt_sec,
        )

    val_preds = [
        _make_pred("b1", "ballroom", has_onset=False, beat_peak_val=0.45),
        _make_pred("s1", "synthetic", has_onset=True, beat_peak_val=0.45),
        _make_pred("s2", "synthetic", has_onset=True, beat_peak_val=0.45),
    ]

    base_cfg = PostProcessConfig(
        beat=HeadPeakConfig(threshold=0.80, min_distance_ms=250.0, smooth_window_frames=1, adaptive_window_frames=0, adaptive_delta=0.0),
        downbeat=HeadPeakConfig(threshold=0.85, min_distance_ms=600.0, smooth_window_frames=1, adaptive_window_frames=0, adaptive_delta=0.0),
        onset=HeadPeakConfig(threshold=0.85, min_distance_ms=50.0, smooth_window_frames=1, adaptive_window_frames=0, adaptive_delta=0.0),
    )

    calibrated_cfg, cal_result = calibrate_thresholds_on_predictions(
        val_preds,
        base_cfg,
        objective="dataset_macro_f1",
    )

    # Limiar de beat deve cair entre 0.26 e 0.45 para atingir F1 perfeito
    assert 0.26 <= calibrated_cfg.beat.threshold <= 0.45
    assert cal_result.val_score_by_head["beat"] == 1.0
    assert cal_result.val_score_by_head["downbeat"] == 1.0
    assert cal_result.val_score_by_head["onset"] == 1.0

    report = evaluate_predictions(val_preds, calibrated_cfg, split="val")
    assert report.overall_by_head["beat"].num_tracks == 3
    assert report.overall_by_head["onset"].num_tracks == 2  # ballroom mascarado
    assert "onset" not in report.by_dataset["ballroom"]
    assert report.by_dataset["synthetic"]["onset"].macro_f1 == 1.0
    assert report.dataset_macro_f1_by_head["beat"] == 1.0


def test_collect_split_predictions_and_cpu_benchmark_with_torchscript(tmp_path: Path) -> None:
    out_dir = tmp_path / "processed"
    prepare_datasets(
        raw_root=tmp_path / "empty_raw",
        output_dir=out_dir,
        datasets=("synthetic",),
        num_synthetic_tracks=18,
        synthetic_base_seed=900,
        synthetic_duration_range_sec=(3.0, 3.5),
        split_ratios=SplitRatios(train=0.6, val=0.2, test=0.2),
        seed=42,
    )

    model = ResonantiaTCN(
        TCNConfig(
            frontend_channels=(8, 12, 16),
            tcn_channels=16,
            dilations=(1, 2, 4, 8),
            head_hidden_channels=8,
            dropout=0.0,
        )
    )
    scripted = export_torchscript(model, tmp_path / "tiny_tcn.pt", verify_parity=True)

    preds = collect_split_predictions(scripted, out_dir / "manifest.json", split="val")
    assert len(preds) >= 1
    assert preds[0].probabilities.shape[0] == 3
    assert float(preds[0].probabilities.min()) >= 0.0
    assert float(preds[0].probabilities.max()) <= 1.0

    prev_threads = torch.get_num_threads()
    report = benchmark_cpu_latency(
        scripted,
        audio_duration_sec=5.0,
        threads_list=(1, 2),
        warmup_runs=1,
        measured_runs=2,
        mel_config=LogMelConfig(),
        model_format="torchscript",
        model_path=str(tmp_path / "tiny_tcn.pt"),
    )

    # Deve restaurar a contagem original de threads do processo
    assert torch.get_num_threads() == prev_threads
    assert len(report.results_by_threads) == 2
    assert [r.num_threads for r in report.results_by_threads] == [1, 2]
    for item in report.results_by_threads:
        assert item.log_mel.mean_ms > 0.0
        assert item.inference.mean_ms > 0.0
        assert item.postprocess.mean_ms >= 0.0
        assert item.end_to_end.mean_ms > 0.0
        assert item.realtime_factor > 0.0

    # Serialização JSON limpa
    serialized = json.loads(json.dumps(report.to_dict()))
    assert serialized["audio_duration_sec"] == 5.0
    assert serialized["model_format"] == "torchscript"
