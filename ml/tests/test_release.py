"""Testes end-to-end do pipeline de release TorchScript (.pt + meta.json)."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path

import torch

from resonantia_ml.data import SplitRatios, prepare_datasets
from resonantia_ml.eval import ReleaseConfig, export_and_evaluate_release
from resonantia_ml.models import TCNConfig
from resonantia_ml.training import AugmentationConfig, TrainConfig, train_model


def test_release_pipeline_calibrates_exports_verifies_parity_and_benchmarks(tmp_path: Path) -> None:
    processed_dir = tmp_path / "processed"
    prepare_datasets(
        raw_root=tmp_path / "empty_raw",
        output_dir=processed_dir,
        datasets=("synthetic",),
        num_synthetic_tracks=18,
        synthetic_base_seed=1200,
        synthetic_duration_range_sec=(3.5, 4.5),
        split_ratios=SplitRatios(train=0.6, val=0.2, test=0.2),
        seed=42,
    )
    manifest_path = processed_dir / "manifest.json"

    train_res = train_model(
        TrainConfig(
            manifest_path=manifest_path,
            checkpoint_dir=tmp_path / "checkpoints",
            run_name="tiny_release",
            seed=42,
            num_threads=2,
            epochs=2,
            batch_size=4,
            val_batch_size=4,
            crop_frames=256,
            model=TCNConfig(
                frontend_channels=(8, 12, 16),
                tcn_channels=16,
                dilations=(1, 2, 4, 8),
                head_hidden_channels=8,
                dropout=0.0,
            ),
            augmentation=AugmentationConfig(enabled=False),
        )
    )

    out_pt = tmp_path / "models" / "resonantia_tcn_tiny.pt"
    out_meta = tmp_path / "models" / "resonantia_tcn_tiny.meta.json"

    payload = export_and_evaluate_release(
        ReleaseConfig(
            checkpoint_path=train_res.best_checkpoint_path,
            manifest_path=manifest_path,
            output_pt_path=out_pt,
            output_meta_path=out_meta,
            model_version="resonantia_tcn_tiny",
            parity_test_lengths=(32, 129, 256),
            benchmark_duration_sec=5.0,
            benchmark_threads=(1, 2),
            benchmark_warmup_runs=1,
            benchmark_measured_runs=2,
            seed=42,
            num_threads=2,
        )
    )

    assert out_pt.is_file()
    assert out_meta.is_file()

    disk_meta = json.loads(out_meta.read_text(encoding="utf-8"))
    assert disk_meta == payload
    assert disk_meta["model_version"] == "resonantia_tcn_tiny"
    assert disk_meta["model_file"] == out_pt.name
    assert disk_meta["parity_check"]["passed"] is True
    assert disk_meta["parity_check"]["max_abs_diff_logits"] < 1e-5
    assert disk_meta["parity_check"]["max_abs_diff_proba"] < 1e-5

    actual_sha = hashlib.sha256(out_pt.read_bytes()).hexdigest()
    assert disk_meta["model_sha256"] == actual_sha
    assert disk_meta["model_size_bytes"] == out_pt.stat().st_size

    thresholds = disk_meta["calibration"]["thresholds"]
    assert set(thresholds.keys()) == {"beat", "downbeat", "onset"}
    assert all(0.0 < float(v) < 1.0 for v in thresholds.values())

    assert "synthetic" in disk_meta["test_metrics"]["by_dataset"]
    assert len(disk_meta["cpu_latency_benchmark"]["results_by_threads"]) == 2

    # Recarga direta sem importar a definição do modelo (simula /worker)
    reloaded = torch.jit.load(str(out_pt), map_location="cpu")
    reloaded.eval()
    with torch.inference_mode():
        probs = reloaded.predict_proba(torch.zeros((1, 1, 80, 99), dtype=torch.float32))
    assert probs.shape == (1, 3, 99)
    assert torch.isfinite(probs).all()
    assert float(probs.min().item()) >= 0.0
    assert float(probs.max().item()) <= 1.0
