"""Testes automatizados para o gerador determinístico de relatórios (`ml/reports/`)."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any

import pytest

from resonantia_ml.eval import (
    REPORT_SCHEMA_VERSION,
    ReportConfig,
    generate_reports,
    render_markdown_report,
    verify_model_artifact_integrity,
)
from resonantia_ml.eval import report as report_module


def _head_metrics(
    head: str,
    *,
    num_tracks: int,
    f1: float,
    precision: float,
    recall: float,
    mae_ms: float,
    tp: int = 100,
    fp: int = 10,
    fn: int = 8,
) -> dict[str, Any]:
    return {
        "head": head,
        "num_tracks": num_tracks,
        "total_tp": tp,
        "total_fp": fp,
        "total_fn": fn,
        "macro_precision": precision,
        "macro_recall": recall,
        "macro_f1": f1,
        "micro_precision": precision,
        "micro_recall": recall,
        "micro_f1": f1,
        "mean_abs_error_ms": mae_ms,
    }


def _stage_stats(mean_ms: float, p95_ms: float) -> dict[str, float]:
    return {
        "mean_ms": mean_ms,
        "p50_ms": mean_ms,
        "p95_ms": p95_ms,
        "min_ms": mean_ms * 0.95,
        "max_ms": p95_ms * 1.02,
    }


def _write_sample_artifacts(tmp_path: Path) -> dict[str, Path]:
    pt_bytes = b"RESONANTIA_DUMMY_TORCHSCRIPT_PAYLOAD_V1" * 128
    pt_path = tmp_path / "worker" / "models" / "resonantia_tcn_v1.pt"
    pt_path.parent.mkdir(parents=True, exist_ok=True)
    pt_path.write_bytes(pt_bytes)
    pt_sha256 = hashlib.sha256(pt_bytes).hexdigest()

    meta_payload: dict[str, Any] = {
        "schema_version": "1.0",
        "generated_at_utc": "2026-12-05T02:42:59+00:00",
        "model_version": "resonantia_tcn_v1",
        "model_format": "torchscript",
        "model_file": "resonantia_tcn_v1.pt",
        "model_sha256": pt_sha256,
        "model_size_bytes": len(pt_bytes),
        "model_size_mb": round(len(pt_bytes) / (1024.0 * 1024.0), 4),
        "runtime": {
            "torch_version": "2.6.0+cpu",
            "torchaudio_version": "2.6.0+cpu",
            "device": "cpu",
        },
        "head_names": ["beat", "downbeat", "onset"],
        "architecture": {
            "architecture": "ResonantiaTCN",
            "head_names": ["beat", "downbeat", "onset"],
            "config": {
                "n_mels": 80,
                "frontend_channels": [16, 24, 32],
                "tcn_channels": 64,
                "dilations": [1, 2, 4, 8, 16, 32, 64, 128, 256, 512],
                "tcn_kernel_size": 3,
                "head_hidden_channels": 32,
                "dropout": 0.15,
                "head_bias_init": -2.2,
            },
            "total_parameters": 358979,
            "trainable_parameters": 358979,
            "receptive_field_frames": 2053,
            "receptive_field_seconds": 23.8353,
            "estimated_fp32_size_mb": 1.3808,
        },
        "log_mel_config": {
            "sample_rate": 22050,
            "n_fft": 1024,
            "hop_length": 256,
            "n_mels": 80,
            "f_min": 0.0,
            "f_max": None,
            "normalize_audio": True,
            "target_rms": 0.1,
            "max_peak": 0.99,
            "frame_duration_sec": 0.01160998,
        },
        "parity_check": {
            "test_lengths": [64, 257, 1024, 15504],
            "tolerance": 1e-5,
            "max_abs_diff_logits": 0.0,
            "max_abs_diff_proba": 0.0,
            "passed": True,
        },
        "postprocess_config": {
            "beat": {"threshold": 0.46, "min_distance_ms": 250.0},
            "downbeat": {"threshold": 0.58, "min_distance_ms": 600.0},
            "onset": {"threshold": 0.60, "min_distance_ms": 50.0},
        },
        "calibration": {
            "thresholds": {"beat": 0.46, "downbeat": 0.58, "onset": 0.60},
            "objective": "dataset_macro_f1",
            "tolerance_ms": 70.0,
            "trim_start_ms": 0.0,
            "val_score_by_head": {"beat": 0.92, "downbeat": 0.76, "onset": 1.0},
        },
        "training_summary": {
            "checkpoint_epoch": 8,
            "best_val_loss": 0.261234,
            "train_config": {
                "manifest_path": "/app/datasets/processed/manifest.json",
                "checkpoint_dir": "/app/checkpoints",
                "run_name": "tcn_v1",
                "seed": 42,
                "num_threads": 8,
                "epochs": 10,
                "batch_size": 16,
                "val_batch_size": 8,
                "crop_frames": 1024,
                "learning_rate": 0.002,
                "min_lr": 1e-5,
                "weight_decay": 0.0001,
                "grad_clip_norm": 1.0,
                "early_stopping_patience": 7,
                "loss": {"pos_weight": [5.0, 12.0, 3.0], "head_weights": [1.0, 1.0, 1.0]},
                "augmentation": {"enabled": True},
            },
            "checkpoint_metrics": {"epoch": 8, "train_loss": 0.275, "val_loss": 0.261234},
            "dataset_summary": {
                "total_tracks": 120,
                "skipped_tracks_count": 2,
                "by_dataset": {"ballroom": 50, "gtzan": 50, "synthetic": 20},
                "by_split": {"train": 96, "val": 12, "test": 12},
                "by_dataset_and_split": {
                    "ballroom": {"train": 40, "val": 5, "test": 5},
                    "gtzan": {"train": 40, "val": 5, "test": 5},
                    "synthetic": {"train": 16, "val": 2, "test": 2},
                },
            },
        },
        "validation_metrics": {
            "split": "val",
            "tolerance_ms": 70.0,
            "trim_start_ms": 0.0,
            "thresholds": {"beat": 0.46, "downbeat": 0.58, "onset": 0.60},
            "overall_by_head": {
                "beat": _head_metrics("beat", num_tracks=12, f1=0.90, precision=0.89, recall=0.91, mae_ms=10.1),
                "downbeat": _head_metrics("downbeat", num_tracks=12, f1=0.70, precision=0.65, recall=0.78, mae_ms=10.5),
                "onset": _head_metrics("onset", num_tracks=2, f1=1.0, precision=1.0, recall=1.0, mae_ms=2.2),
            },
            "dataset_macro_f1_by_head": {"beat": 0.919, "downbeat": 0.76, "onset": 1.0},
            "by_dataset": {
                "ballroom": {
                    "beat": _head_metrics("beat", num_tracks=5, f1=0.925, precision=0.91, recall=0.94, mae_ms=9.4),
                    "downbeat": _head_metrics("downbeat", num_tracks=5, f1=0.75, precision=0.70, recall=0.85, mae_ms=8.8),
                },
                "gtzan": {
                    "beat": _head_metrics("beat", num_tracks=5, f1=0.84, precision=0.85, recall=0.86, mae_ms=13.2),
                    "downbeat": _head_metrics("downbeat", num_tracks=5, f1=0.57, precision=0.52, recall=0.72, mae_ms=13.5),
                },
                "synthetic": {
                    "beat": _head_metrics("beat", num_tracks=2, f1=0.992, precision=0.988, recall=1.0, mae_ms=2.0),
                    "downbeat": _head_metrics("downbeat", num_tracks=2, f1=0.96, precision=0.93, recall=1.0, mae_ms=2.0),
                    "onset": _head_metrics("onset", num_tracks=2, f1=1.0, precision=1.0, recall=1.0, mae_ms=2.2),
                },
            },
            "track_counts_by_dataset": {"ballroom": 5, "gtzan": 5, "synthetic": 2},
        },
        "test_metrics": {
            "split": "test",
            "tolerance_ms": 70.0,
            "trim_start_ms": 0.0,
            "thresholds": {"beat": 0.46, "downbeat": 0.58, "onset": 0.60},
            "overall_by_head": {
                "beat": _head_metrics("beat", num_tracks=12, f1=0.88, precision=0.87, recall=0.89, mae_ms=10.4),
                "downbeat": _head_metrics("downbeat", num_tracks=12, f1=0.66, precision=0.61, recall=0.74, mae_ms=10.6),
                "onset": _head_metrics("onset", num_tracks=2, f1=0.999, precision=0.998, recall=1.0, mae_ms=2.25),
            },
            "dataset_macro_f1_by_head": {"beat": 0.9078, "downbeat": 0.7369, "onset": 0.999},
            "by_dataset": {
                "ballroom": {
                    "beat": _head_metrics("beat", num_tracks=5, f1=0.9159, precision=0.9005, recall=0.9422, mae_ms=9.77),
                    "downbeat": _head_metrics("downbeat", num_tracks=5, f1=0.7307, precision=0.6757, recall=0.8263, mae_ms=9.99),
                },
                "gtzan": {
                    "beat": _head_metrics("beat", num_tracks=5, f1=0.8206, precision=0.8380, recall=0.8388, mae_ms=12.62),
                    "downbeat": _head_metrics("downbeat", num_tracks=5, f1=0.5337, precision=0.4927, recall=0.6469, mae_ms=12.79),
                },
                "synthetic": {
                    "beat": _head_metrics("beat", num_tracks=2, f1=0.9869, precision=0.9760, recall=1.0, mae_ms=1.95),
                    "downbeat": _head_metrics("downbeat", num_tracks=2, f1=0.9463, precision=0.9194, recall=0.9877, mae_ms=2.06),
                    "onset": _head_metrics("onset", num_tracks=2, f1=0.9990, precision=0.9980, recall=1.0, mae_ms=2.25),
                },
            },
            "track_counts_by_dataset": {"ballroom": 5, "gtzan": 5, "synthetic": 2},
        },
        "cpu_latency_benchmark": {
            "audio_duration_sec": 180.0,
            "sample_rate": 22050,
            "hop_length": 256,
            "num_samples": 3969000,
            "num_frames": 15504,
            "model_format": "torchscript",
            "model_path": "resonantia_tcn_v1.pt",
            "torch_version": "2.6.0+cpu",
            "cpu_count": 12,
            "platform": "Linux-test-x86_64",
            "results_by_threads": [
                {
                    "num_threads": 1,
                    "warmup_runs": 2,
                    "measured_runs": 5,
                    "log_mel": _stage_stats(200.0, 210.0),
                    "inference": _stage_stats(800.0, 820.0),
                    "postprocess": _stage_stats(50.0, 55.0),
                    "end_to_end": _stage_stats(1050.0, 1080.0),
                    "realtime_factor": 171.43,
                },
                {
                    "num_threads": 2,
                    "warmup_runs": 2,
                    "measured_runs": 5,
                    "log_mel": _stage_stats(120.0, 128.0),
                    "inference": _stage_stats(480.0, 500.0),
                    "postprocess": _stage_stats(55.0, 60.0),
                    "end_to_end": _stage_stats(655.0, 680.0),
                    "realtime_factor": 274.81,
                },
                {
                    "num_threads": 4,
                    "warmup_runs": 2,
                    "measured_runs": 5,
                    "log_mel": _stage_stats(90.0, 100.0),
                    "inference": _stage_stats(320.0, 345.0),
                    "postprocess": _stage_stats(55.0, 60.0),
                    "end_to_end": _stage_stats(465.0, 490.0),
                    "realtime_factor": 387.10,
                },
            ],
        },
    }
    meta_path = pt_path.with_suffix(".meta.json")
    meta_path.write_text(json.dumps(meta_payload, indent=2), encoding="utf-8")

    history_payload = {
        "run_name": "tcn_v1",
        "best_epoch": 8,
        "best_val_loss": 0.261234,
        "stopped_early": False,
        "epochs_ran": 10,
        "history": [
            {
                "epoch": ep,
                "lr": round(0.002 * (0.9 ** (ep - 1)), 6),
                "train_loss": round(0.42 - ep * 0.015, 6),
                "val_loss": round(0.35 - ep * 0.01, 6),
                "val_dataset_losses": {
                    "ballroom": round(0.32 - ep * 0.01, 6),
                    "gtzan": round(0.38 - ep * 0.008, 6),
                    "synthetic": round(0.24 - ep * 0.007, 6),
                },
                "duration_sec": 70.0,
            }
            for ep in range(1, 11)
        ],
    }
    history_path = tmp_path / "checkpoints" / "tcn_v1_history.json"
    history_path.parent.mkdir(parents=True, exist_ok=True)
    history_path.write_text(json.dumps(history_payload, indent=2), encoding="utf-8")

    manifest_payload = {
        "schema_version": "1.0",
        "split_ratios": {"train": 0.8, "val": 0.1, "test": 0.1},
        "target_widening": {"radius": 2, "weights": [1.0, 0.5, 0.25]},
        "near_duplicate_cosine_threshold": 0.995,
        "skipped_tracks": [
            {
                "dataset": "gtzan",
                "source_audio": "/app/datasets/raw/gtzan/dup.wav",
                "reason": "duplicate_sha256_of:gtzan__metal__metal.00040",
            },
            {
                "dataset": "gtzan",
                "source_audio": "/app/datasets/raw/gtzan/jazz.00054.wav",
                "reason": "decode_error: bad data offset",
            },
        ],
        "tracks": [
            {
                "dataset": "ballroom",
                "genre": "ChaChaCha",
                "duration_sec": 30.0,
                "has_beat": True,
                "has_downbeat": True,
                "has_onset": False,
                "num_beats": 60,
                "num_downbeats": 15,
                "num_onsets": 0,
            },
            {
                "dataset": "gtzan",
                "genre": "rock",
                "duration_sec": 30.0,
                "has_beat": True,
                "has_downbeat": True,
                "has_onset": False,
                "num_beats": 58,
                "num_downbeats": 14,
                "num_onsets": 0,
            },
            {
                "dataset": "synthetic",
                "genre": "synth_4_4",
                "duration_sec": 20.0,
                "has_beat": True,
                "has_downbeat": True,
                "has_onset": True,
                "num_beats": 40,
                "num_downbeats": 10,
                "num_onsets": 120,
            },
        ],
    }
    manifest_path = tmp_path / "processed" / "manifest.json"
    manifest_path.parent.mkdir(parents=True, exist_ok=True)
    manifest_path.write_text(json.dumps(manifest_payload, indent=2), encoding="utf-8")

    return {
        "pt": pt_path,
        "meta": meta_path,
        "history": history_path,
        "manifest": manifest_path,
    }


def test_generate_reports_end_to_end_and_determinism(tmp_path: Path) -> None:
    paths = _write_sample_artifacts(tmp_path)
    out_json_1 = tmp_path / "reports_a" / "tcn_v1_eval.json"
    out_md_1 = tmp_path / "reports_a" / "tcn_v1_report.md"

    report_1, md_1 = generate_reports(
        ReportConfig(
            meta_path=paths["meta"],
            model_pt_path=paths["pt"],
            history_path=paths["history"],
            manifest_path=paths["manifest"],
            output_json_path=out_json_1,
            output_md_path=out_md_1,
        )
    )

    assert out_json_1.is_file()
    assert out_md_1.is_file()
    disk_json = json.loads(out_json_1.read_text(encoding="utf-8"))
    assert disk_json == report_1

    assert report_1["schema_version"] == REPORT_SCHEMA_VERSION
    assert report_1["model"]["artifact_integrity_verified"] is True
    assert report_1["blueprint_targets_check"]["all_core_targets_passed"] is True
    assert report_1["dataset"]["manifest_enriched"] is True
    assert report_1["dataset"]["skipped_by_reason"] == {
        "decode_error": 1,
        "duplicate_sha256": 1,
    }
    assert report_1["dataset"]["supervision_by_dataset"]["ballroom"]["onset"] is False
    assert report_1["dataset"]["supervision_by_dataset"]["synthetic"]["onset"] is True

    assert report_1["training"]["history_included"] is True
    assert report_1["training"]["epochs_ran"] == 10
    assert report_1["training"]["total_train_duration_sec"] == 700.0
    assert "manifest_path" not in report_1["training"]["hyperparameters"]

    bench_rows = report_1["cpu_latency_benchmark"]["results_by_threads"]
    assert [r["num_threads"] for r in bench_rows] == [1, 2, 4]
    assert bench_rows[0]["speedup_vs_1t_end_to_end"] == 1.0
    assert bench_rows[2]["speedup_vs_1t_inference"] == 2.5
    assert bench_rows[2]["speedup_vs_1t_end_to_end"] == round(1050.0 / 465.0, 2)

    for expected_heading in (
        "## 1. Resumo Executivo",
        "## 2. Arquitetura, Features Log-Mel",
        "## 3. Composição do Dataset",
        "## 4. Convergência do Treinamento",
        "## 5. Calibração de Thresholds",
        "## 6. Benchmark Real de Latência CPU",
        "## 7. Análise Crítica",
        "## 8. Reprodutibilidade",
    ):
        assert expected_heading in md_1
    assert "Ballroom" in md_1
    assert "GTZAN Rhythm" in md_1
    assert "Sintético" in md_1
    assert "358,979" in md_1

    # Determinismo estrito byte-a-byte
    out_json_2 = tmp_path / "reports_b" / "tcn_v1_eval.json"
    out_md_2 = tmp_path / "reports_b" / "tcn_v1_report.md"
    generate_reports(
        ReportConfig(
            meta_path=paths["meta"],
            model_pt_path=paths["pt"],
            history_path=paths["history"],
            manifest_path=paths["manifest"],
            output_json_path=out_json_2,
            output_md_path=out_md_2,
        )
    )
    assert out_json_1.read_bytes() == out_json_2.read_bytes()
    assert out_md_1.read_bytes() == out_md_2.read_bytes()


def test_generate_reports_without_optional_inputs(tmp_path: Path) -> None:
    paths = _write_sample_artifacts(tmp_path)
    out_json = tmp_path / "reports" / "eval.json"
    out_md = tmp_path / "reports" / "report.md"

    report, md = generate_reports(
        ReportConfig(
            meta_path=paths["meta"],
            model_pt_path=None,
            history_path=None,
            manifest_path=None,
            output_json_path=out_json,
            output_md_path=out_md,
        )
    )

    assert report["model"]["artifact_integrity_verified"] is False
    assert report["dataset"]["manifest_enriched"] is False
    assert report["training"]["history_included"] is False
    assert report["blueprint_targets_check"]["all_core_targets_passed"] is True
    assert "## 5. Calibração de Thresholds" in md


def test_verify_model_artifact_integrity_rejects_mismatch(tmp_path: Path) -> None:
    paths = _write_sample_artifacts(tmp_path)
    meta_payload = json.loads(paths["meta"].read_text(encoding="utf-8"))

    with pytest.raises(FileNotFoundError):
        verify_model_artifact_integrity(meta_payload, tmp_path / "missing.pt")

    tampered_sha = dict(meta_payload)
    tampered_sha["model_sha256"] = "0" * 64
    with pytest.raises(ValueError, match="SHA-256"):
        verify_model_artifact_integrity(tampered_sha, paths["pt"])

    tampered_size = dict(meta_payload)
    tampered_size["model_size_bytes"] = int(meta_payload["model_size_bytes"]) + 1
    with pytest.raises(ValueError, match="Tamanho divergente"):
        verify_model_artifact_integrity(tampered_size, paths["pt"])


def test_cli_main_generates_reports(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    paths = _write_sample_artifacts(tmp_path)
    out_json = tmp_path / "cli_out" / "tcn_v1_eval.json"
    out_md = tmp_path / "cli_out" / "tcn_v1_report.md"

    exit_code = report_module.main(
        [
            "--meta",
            str(paths["meta"]),
            "--model-pt",
            str(paths["pt"]),
            "--history",
            str(paths["history"]),
            "--manifest",
            str(paths["manifest"]),
            "--output-json",
            str(out_json),
            "--output-md",
            str(out_md),
        ]
    )

    assert exit_code == 0
    assert out_json.is_file()
    assert out_md.is_file()
    printed = json.loads(capsys.readouterr().out)
    assert printed["model_version"] == "resonantia_tcn_v1"
    assert printed["artifact_integrity_verified"] is True
    assert printed["all_core_targets_passed"] is True


def _resolve_repo_root() -> Path | None:
    candidates = (
        Path("/repo"),
        Path(__file__).resolve().parents[2],
    )
    for candidate in candidates:
        if (candidate / "worker" / "models" / "resonantia_tcn_v1.meta.json").is_file():
            return candidate
    return None


def test_committed_reports_are_synced_with_release_metadata() -> None:
    repo_root = _resolve_repo_root()
    if repo_root is None:
        pytest.skip("Artefatos do repositório completo não montados no ambiente isolado.")

    meta_path = repo_root / "worker" / "models" / "resonantia_tcn_v1.meta.json"
    pt_path = repo_root / "worker" / "models" / "resonantia_tcn_v1.pt"
    eval_json_path = repo_root / "ml" / "reports" / "tcn_v1_eval.json"
    report_md_path = repo_root / "ml" / "reports" / "tcn_v1_report.md"

    if not eval_json_path.is_file() or not report_md_path.is_file():
        pytest.skip("Relatórios versionados ainda não gerados em ml/reports/.")

    meta_payload = json.loads(meta_path.read_text(encoding="utf-8"))
    eval_payload = json.loads(eval_json_path.read_text(encoding="utf-8"))

    # Integridade real do .pt em disco
    verify_model_artifact_integrity(meta_payload, pt_path)

    # Sincronia exata entre o sidecar oficial do worker e o relatório JSON
    assert eval_payload["model"]["model_sha256"] == meta_payload["model_sha256"]
    assert eval_payload["model"]["model_size_bytes"] == meta_payload["model_size_bytes"]
    assert (
        eval_payload["model"]["architecture"]["total_parameters"]
        == meta_payload["architecture"]["total_parameters"]
    )
    assert eval_payload["calibration"] == meta_payload["calibration"]
    assert eval_payload["evaluation"]["val"] == meta_payload["validation_metrics"]
    assert eval_payload["evaluation"]["test"] == meta_payload["test_metrics"]
    assert eval_payload["blueprint_targets_check"]["all_core_targets_passed"] is True

    # Relatório Markdown 100% reproduzível a partir de tcn_v1_eval.json
    rendered_md = render_markdown_report(eval_payload)
    assert report_md_path.read_text(encoding="utf-8") == rendered_md
