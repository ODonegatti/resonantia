"""Arquiteturas PyTorch (Conv2D Frontend + Dilated TCN) do RESONANTIA."""

from __future__ import annotations

from resonantia_ml.models.tcn import (
    HEAD_NAMES,
    MAX_RECOMMENDED_PARAMS,
    MIN_RECEPTIVE_FIELD_SEC,
    MIN_RECOMMENDED_PARAMS,
    Conv2DFrontend,
    GatedTCNBlock,
    ResonantiaTCN,
    TCNConfig,
    export_torchscript,
)

__all__ = [
    "HEAD_NAMES",
    "MAX_RECOMMENDED_PARAMS",
    "MIN_RECEPTIVE_FIELD_SEC",
    "MIN_RECOMMENDED_PARAMS",
    "Conv2DFrontend",
    "GatedTCNBlock",
    "ResonantiaTCN",
    "TCNConfig",
    "export_torchscript",
]
