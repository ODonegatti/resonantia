"""Pipelines de treinamento, losses mascaradas e data augmentation."""

from __future__ import annotations

from resonantia_ml.training.dataset import (
    AugmentationConfig,
    ManifestTrackEntry,
    ResonantiaManifestDataset,
    SpecAugment,
    build_dataloader,
    collate_padded_batch,
)
from resonantia_ml.training.losses import (
    LossBreakdown,
    LossConfig,
    MaskedMultiHeadBCELoss,
)
from resonantia_ml.training.train import (
    EpochMetrics,
    TrainConfig,
    TrainResult,
    load_checkpoint,
    save_checkpoint,
    train_model,
)

__all__ = [
    "AugmentationConfig",
    "EpochMetrics",
    "LossBreakdown",
    "LossConfig",
    "ManifestTrackEntry",
    "MaskedMultiHeadBCELoss",
    "ResonantiaManifestDataset",
    "SpecAugment",
    "TrainConfig",
    "TrainResult",
    "build_dataloader",
    "collate_padded_batch",
    "load_checkpoint",
    "save_checkpoint",
    "train_model",
]