"""Testes unitários e smoke test determinístico do pipeline de treino (/ml)."""

from __future__ import annotations

import json
from pathlib import Path

import pytest
import torch

from resonantia_ml.data import SplitRatios, prepare_datasets
from resonantia_ml.models import TCNConfig
from resonantia_ml.training import (
    AugmentationConfig,
    LossConfig,
    MaskedMultiHeadBCELoss,
    ResonantiaManifestDataset,
    SpecAugment,
    TrainConfig,
    collate_padded_batch,
    load_checkpoint,
    train_model,
)


def test_masked_loss_ignores_masked_heads_and_padded_frames() -> None:
    criterion = MaskedMultiHeadBCELoss(
        LossConfig(pos_weight=(2.0, 4.0, 1.5), head_weights=(1.0, 1.0, 1.0))
    )

    logits = torch.tensor(
        [
            [
                [0.2, -0.5, 1.1, 3.0],
                [0.8, -1.2, 0.3, -2.5],
                [-0.4, 0.9, -0.7, 4.0],
            ]
        ],
        dtype=torch.float32,
        requires_grad=True,
    )
    targets = torch.tensor(
        [
            [
                [1.0, 0.0, 0.5, 1.0],
                [0.0, 1.0, 0.0, 1.0],
                [1.0, 0.0, 1.0, 0.0],
            ]
        ],
        dtype=torch.float32,
    )
    # onset mascarado (0.0) e último frame é padding (valid_mask[0, 3] == 0.0)
    head_mask = torch.tensor([[1.0, 1.0, 0.0]], dtype=torch.float32)
    valid_mask = torch.tensor([[1.0, 1.0, 1.0, 0.0]], dtype=torch.float32)

    breakdown = criterion.forward_with_breakdown(
        logits, targets, head_mask, valid_mask=valid_mask
    )
    assert breakdown.active_heads == 2
    assert breakdown.beat is not None
    assert breakdown.downbeat is not None
    assert breakdown.onset is None
    assert torch.isfinite(breakdown.total)

    breakdown.total.backward()
    assert logits.grad is not None
    # Cabeça onset (idx 2) deve ter gradiente exatamente 0
    assert torch.all(logits.grad[:, 2, :] == 0.0)
    # Frame de padding (t=3) deve ter gradiente exatamente 0 em todas as cabeças
    assert torch.all(logits.grad[:, :, 3] == 0.0)
    # Cabeças ativas nos frames válidos devem ter gradiente não-nulo
    assert float(logits.grad[:, :2, :3].abs().sum().item()) > 0.0


def test_masked_loss_all_heads_masked_and_validation_errors() -> None:
    criterion = MaskedMultiHeadBCELoss()
    logits = torch.randn((2, 3, 16), requires_grad=True)
    targets = torch.zeros((2, 3, 16))
    head_mask = torch.zeros((2, 3))

    breakdown = criterion.forward_with_breakdown(logits, targets, head_mask)
    assert breakdown.active_heads == 0
    assert float(breakdown.total.item()) == 0.0
    breakdown.total.backward()
    assert logits.grad is not None
    assert torch.all(logits.grad == 0.0)

    with pytest.raises(ValueError):
        LossConfig(pos_weight=(1.0, -2.0, 1.0))
    with pytest.raises(ValueError):
        LossConfig(head_weights=(0.0, 0.0, 0.0))


def test_dataset_cropping_padding_augmentation_and_collate(tmp_path: Path) -> None:
    out_dir = tmp_path / "processed"
    prepare_datasets(
        raw_root=tmp_path / "raw_empty",
        output_dir=out_dir,
        datasets=("synthetic",),
        num_synthetic_tracks=18,
        synthetic_base_seed=500,
        synthetic_duration_range_sec=(4.0, 5.0),
        split_ratios=SplitRatios(train=0.6, val=0.2, test=0.2),
        seed=42,
    )
    manifest_path = out_dir / "manifest.json"

    # 1. Crop menor que a duração (~4s => ~345 frames) -> recorte exato sem padding
    aug = SpecAugment(AugmentationConfig(enabled=True, gain_prob=1.0, freq_mask_prob=1.0, time_mask_prob=1.0))
    ds_crop = ResonantiaManifestDataset(
        manifest_path,
        split="train",
        crop_frames=128,
        random_crop=True,
        augmentation=aug,
        seed=123,
    )
    sample = ds_crop[0]
    assert sample["log_mel"].shape == (1, 80, 128)
    assert sample["targets"].shape == (3, 128)
    assert sample["head_mask"].shape == (3,)
    assert sample["valid_mask"].shape == (128,)
    assert torch.all(sample["valid_mask"] == 1.0)
    assert float(sample["log_mel"].min().item()) >= 0.0

    # 2. Crop maior que a duração -> right-padding com valid_mask marcando zeros à direita
    ds_pad = ResonantiaManifestDataset(
        manifest_path,
        split="train",
        crop_frames=1024,
        random_crop=True,
        augmentation=None,
        seed=123,
    )
    padded = ds_pad[0]
    assert padded["log_mel"].shape == (1, 80, 1024)
    assert float(padded["valid_mask"][:300].sum().item()) == 300.0
    assert float(padded["valid_mask"][-100:].sum().item()) == 0.0
    assert torch.all(padded["log_mel"][:, :, -100:] == 0.0)

    # 3. Collate dinâmico com comprimentos variáveis
    ds_val = ResonantiaManifestDataset(
        manifest_path,
        split="val",
        crop_frames=None,
        random_crop=False,
        augmentation=None,
    )
    batch = collate_padded_batch([ds_crop[0], ds_val[0]])
    max_t = max(128, int(ds_val[0]["log_mel"].size(-1)))
    assert batch["log_mel"].shape == (2, 1, 80, max_t)
    assert batch["targets"].shape == (2, 3, max_t)
    assert batch["head_mask"].shape == (2, 3)
    assert batch["valid_mask"].shape == (2, max_t)


def test_train_smoke_determinism_early_stopping_and_checkpoint_reload(tmp_path: Path) -> None:
    out_dir = tmp_path / "processed"
    prepare_datasets(
        raw_root=tmp_path / "raw_empty",
        output_dir=out_dir,
        datasets=("synthetic",),
        num_synthetic_tracks=18,
        synthetic_base_seed=900,
        synthetic_duration_range_sec=(3.0, 4.0),
        split_ratios=SplitRatios(train=0.6, val=0.2, test=0.2),
        seed=42,
    )
    manifest_path = out_dir / "manifest.json"
    compact_model = TCNConfig(
        frontend_channels=(8, 12, 16),
        tcn_channels=16,
        dilations=(1, 2, 4),
        head_hidden_channels=8,
        dropout=0.1,
    )

    cfg1 = TrainConfig(
        manifest_path=manifest_path,
        checkpoint_dir=tmp_path / "ckpt_run1",
        run_name="smoke",
        seed=77,
        num_threads=2,
        epochs=3,
        batch_size=2,
        val_batch_size=2,
        crop_frames=128,
        early_stopping_patience=5,
        model=compact_model,
    )
    res1 = train_model(cfg1)

    assert res1.epochs_ran == 3
    assert not res1.stopped_early
    assert res1.best_checkpoint_path.is_file()
    assert res1.last_checkpoint_path.is_file()
    assert res1.history_path.is_file()

    history_json = json.loads(res1.history_path.read_text(encoding="utf-8"))
    assert len(history_json["history"]) == 3
    assert all("synthetic" in ep["val_dataset_losses"] for ep in history_json["history"])

    # Recarrega checkpoint com weights_only=True e valida inferência
    loaded_model, ckpt_payload = load_checkpoint(res1.best_checkpoint_path)
    assert ckpt_payload["epoch"] == res1.best_epoch
    assert ckpt_payload["log_mel_config"]["n_mels"] == 80
    sample_in = torch.randn((1, 1, 80, 128))
    with torch.inference_mode():
        out = loaded_model(sample_in)
    assert out.shape == (1, 3, 128)
    assert torch.isfinite(out).all()

    # Segunda execução com mesma seed deve produzir histórico e pesos bit-a-bit idênticos
    cfg2 = TrainConfig(
        manifest_path=manifest_path,
        checkpoint_dir=tmp_path / "ckpt_run2",
        run_name="smoke",
        seed=77,
        num_threads=2,
        epochs=3,
        batch_size=2,
        val_batch_size=2,
        crop_frames=128,
        early_stopping_patience=5,
        model=compact_model,
    )
    res2 = train_model(cfg2)

    for ep1, ep2 in zip(res1.history, res2.history, strict=True):
        assert ep1.train_loss == ep2.train_loss
        assert ep1.val_loss == ep2.val_loss
        assert ep1.val_head_losses == ep2.val_head_losses

    loaded_model_2, _ = load_checkpoint(res2.best_checkpoint_path)
    for p1, p2 in zip(loaded_model.parameters(), loaded_model_2.parameters(), strict=True):
        assert torch.equal(p1, p2)

    # Early stopping deve interromper na época 2 com patience=1 e min_delta alto
    cfg_es = TrainConfig(
        manifest_path=manifest_path,
        checkpoint_dir=tmp_path / "ckpt_es",
        run_name="smoke_es",
        seed=77,
        num_threads=2,
        epochs=5,
        batch_size=2,
        val_batch_size=2,
        crop_frames=128,
        early_stopping_patience=1,
        early_stopping_min_delta=10.0,
        model=compact_model,
    )
    res_es = train_model(cfg_es)
    assert res_es.stopped_early is True
    assert res_es.epochs_ran == 2
    assert res_es.best_epoch == 1
