"""Losses mascaradas multi-head para treinamento em datasets heterogêneos."""

from __future__ import annotations

from dataclasses import asdict, dataclass
import math
from typing import Any

import torch
import torch.nn as nn
import torch.nn.functional as F

from resonantia_ml.models.tcn import HEAD_NAMES


@dataclass(frozen=True, slots=True)
class LossConfig:
    """Configuração imutável e validada da MaskedMultiHeadBCELoss."""

    pos_weight: tuple[float, float, float] = (5.0, 12.0, 3.0)
    head_weights: tuple[float, float, float] = (1.0, 1.0, 1.0)
    eps: float = 1e-8

    def __post_init__(self) -> None:
        if len(self.pos_weight) != 3 or any(
            not math.isfinite(w) or w <= 0.0 for w in self.pos_weight
        ):
            raise ValueError(
                f"pos_weight deve conter 3 floats finitos > 0; recebido: {self.pos_weight}"
            )
        if len(self.head_weights) != 3 or any(
            not math.isfinite(w) or w < 0.0 for w in self.head_weights
        ):
            raise ValueError(
                f"head_weights deve conter 3 floats finitos >= 0; recebido: {self.head_weights}"
            )
        if not any(w > 0.0 for w in self.head_weights):
            raise ValueError("Ao menos um peso em head_weights deve ser > 0.")
        if not math.isfinite(self.eps) or self.eps <= 0.0:
            raise ValueError(f"eps deve ser finito e > 0; recebido: {self.eps}")

    def to_dict(self) -> dict[str, Any]:
        """Serializa configuração para gravação em checkpoints e relatórios."""
        payload = asdict(self)
        payload["pos_weight"] = list(self.pos_weight)
        payload["head_weights"] = list(self.head_weights)
        return payload

    @classmethod
    def from_dict(cls, payload: dict[str, Any]) -> LossConfig:
        """Reconstrói LossConfig a partir de dicionário JSON/checkpoint."""
        pw = payload.get("pos_weight", (5.0, 12.0, 3.0))
        hw = payload.get("head_weights", (1.0, 1.0, 1.0))
        return cls(
            pos_weight=(float(pw[0]), float(pw[1]), float(pw[2])),
            head_weights=(float(hw[0]), float(hw[1]), float(hw[2])),
            eps=float(payload.get("eps", 1e-8)),
        )


@dataclass(frozen=True, slots=True)
class LossBreakdown:
    """Resultado detalhado da loss total e por cabeça ativa."""

    total: torch.Tensor
    beat: float | None
    downbeat: float | None
    onset: float | None
    active_heads: int

    def as_float_dict(self) -> dict[str, float | int | None]:
        """Converte métricas da loss para dicionário serializável."""
        return {
            "total": float(self.total.detach().item()),
            "beat": self.beat,
            "downbeat": self.downbeat,
            "onset": self.onset,
            "active_heads": self.active_heads,
        }


class MaskedMultiHeadBCELoss(nn.Module):
    """BCEWithLogitsLoss mascarada por cabeça ativa (beat/downbeat/onset) e frames válidos."""

    pos_weight: torch.Tensor
    head_weights: torch.Tensor

    def __init__(self, config: LossConfig | None = None) -> None:
        super().__init__()
        cfg = config if config is not None else LossConfig()
        self.config = cfg
        self.register_buffer(
            "pos_weight",
            torch.tensor(cfg.pos_weight, dtype=torch.float32).view(1, 3, 1),
        )
        self.register_buffer(
            "head_weights",
            torch.tensor(cfg.head_weights, dtype=torch.float32),
        )

    def forward_with_breakdown(
        self,
        logits: torch.Tensor,
        targets: torch.Tensor,
        head_mask: torch.Tensor,
        valid_mask: torch.Tensor | None = None,
    ) -> LossBreakdown:
        """Calcula a loss total mascarada e o breakdown escalar por cabeça."""
        if logits.ndim != 3 or logits.size(1) != 3:
            raise ValueError(
                f"logits deve ter shape [B, 3, T]; recebido: {tuple(logits.shape)}"
            )
        if targets.shape != logits.shape:
            raise ValueError(
                f"targets deve ter o mesmo shape de logits {tuple(logits.shape)}; "
                f"recebido: {tuple(targets.shape)}"
            )
        batch_size, _, num_frames = logits.shape
        if head_mask.shape != (batch_size, 3):
            raise ValueError(
                f"head_mask deve ter shape ({batch_size}, 3); recebido: {tuple(head_mask.shape)}"
            )
        if valid_mask is not None and valid_mask.shape != (batch_size, num_frames):
            raise ValueError(
                f"valid_mask deve ter shape ({batch_size}, {num_frames}); "
                f"recebido: {tuple(valid_mask.shape)}"
            )

        raw_loss = F.binary_cross_entropy_with_logits(
            logits,
            targets.to(dtype=logits.dtype),
            pos_weight=self.pos_weight.to(device=logits.device, dtype=logits.dtype),
            reduction="none",
        )

        effective_mask = (head_mask.to(device=logits.device, dtype=logits.dtype) > 0.0).to(
            dtype=logits.dtype
        ).unsqueeze(-1)
        if valid_mask is not None:
            valid_f = (valid_mask.to(device=logits.device, dtype=logits.dtype) > 0.0).to(
                dtype=logits.dtype
            ).unsqueeze(1)
            effective_mask = effective_mask * valid_f
        effective_mask = effective_mask.expand_as(raw_loss)

        per_head_values: dict[str, float | None] = {name: None for name in HEAD_NAMES}
        weighted_sum = logits.new_zeros(())
        weight_sum = 0.0
        active_heads = 0

        for head_idx, head_name in enumerate(HEAD_NAMES):
            head_m = effective_mask[:, head_idx, :]
            denom = head_m.sum()
            if float(denom.detach().item()) <= self.config.eps:
                continue

            head_loss = (raw_loss[:, head_idx, :] * head_m).sum() / denom
            per_head_values[head_name] = float(head_loss.detach().item())

            weight = float(self.head_weights[head_idx].item())
            if weight > 0.0:
                weighted_sum = weighted_sum + head_loss * weight
                weight_sum += weight
            active_heads += 1

        if weight_sum <= self.config.eps:
            total = (logits * 0.0).sum()
        else:
            total = weighted_sum / weight_sum

        return LossBreakdown(
            total=total,
            beat=per_head_values["beat"],
            downbeat=per_head_values["downbeat"],
            onset=per_head_values["onset"],
            active_heads=active_heads,
        )

    def forward(
        self,
        logits: torch.Tensor,
        targets: torch.Tensor,
        head_mask: torch.Tensor,
        valid_mask: torch.Tensor | None = None,
    ) -> torch.Tensor:
        """Retorna apenas o tensor escalar da loss total mascarada."""
        return self.forward_with_breakdown(
            logits, targets, head_mask, valid_mask=valid_mask
        ).total
