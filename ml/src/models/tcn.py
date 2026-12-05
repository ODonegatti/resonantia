"""Arquitetura Conv2D Frontend + Dilated TCN Multi-Head do RESONANTIA.

Especificação oficial da Sprint 2:
  - Entrada: Log-Mel Spectrogram [B, 1, 80, T] (22.05 kHz, hop_length=256, ~11.6 ms/frame)
  - Saída: Logits [B, 3, T] na ordem (beat, downbeat, onset)
  - Orçamento alvo: ~300K–480K parâmetros (~359K padrão; ~1.5 MB em TorchScript .pt)
  - Campo receptivo: >= 12s (~23.84s / 2.053 frames via dilatações 1..512)
  - 100% compatível com torch.jit.script para durações arbitrárias T >= 1.

Nota: este módulo evita intencionalmente `from __future__ import annotations` para
manter anotações nativas totalmente compatíveis com o parser AST do TorchScript.
"""

from dataclasses import asdict, dataclass
import math
from pathlib import Path
from typing import Any, Dict, Optional, Sequence, Tuple

import torch
import torch.nn as nn

from resonantia_ml.data.audio_features import DEFAULT_HOP_LENGTH, DEFAULT_N_MELS, DEFAULT_SAMPLE_RATE

MIN_RECOMMENDED_PARAMS: int = 300_000
MAX_RECOMMENDED_PARAMS: int = 480_000
MIN_RECEPTIVE_FIELD_SEC: float = 12.0

HEAD_NAMES: Tuple[str, str, str] = ("beat", "downbeat", "onset")


@dataclass(frozen=True, slots=True)
class TCNConfig:
    """Configuração imutável e validada da arquitetura ResonantiaTCN."""

    n_mels: int = DEFAULT_N_MELS
    frontend_channels: Tuple[int, int, int] = (16, 24, 32)
    tcn_channels: int = 64
    dilations: Tuple[int, ...] = (1, 2, 4, 8, 16, 32, 64, 128, 256, 512)
    tcn_kernel_size: int = 3
    head_hidden_channels: int = 32
    dropout: float = 0.15
    head_bias_init: float = -2.2

    def __post_init__(self) -> None:
        if self.n_mels < 16 or self.n_mels % 16 != 0:
            raise ValueError(
                f"n_mels deve ser >= 16 e divisível por 16 (pool 2x4x2); recebido: {self.n_mels}"
            )
        if len(self.frontend_channels) != 3 or any(c < 4 for c in self.frontend_channels):
            raise ValueError(
                f"frontend_channels deve conter 3 inteiros >= 4; recebido: {self.frontend_channels}"
            )
        if self.tcn_channels < 8:
            raise ValueError(f"tcn_channels deve ser >= 8; recebido: {self.tcn_channels}")
        if not self.dilations or any(d < 1 for d in self.dilations):
            raise ValueError(
                f"dilations deve ser tupla não-vazia de inteiros >= 1; recebido: {self.dilations}"
            )
        if self.tcn_kernel_size < 3 or self.tcn_kernel_size % 2 == 0:
            raise ValueError(
                f"tcn_kernel_size deve ser inteiro ímpar >= 3; recebido: {self.tcn_kernel_size}"
            )
        if self.head_hidden_channels < 4:
            raise ValueError(
                f"head_hidden_channels deve ser >= 4; recebido: {self.head_hidden_channels}"
            )
        if not (0.0 <= self.dropout <= 0.5):
            raise ValueError(f"dropout deve estar em [0.0, 0.5]; recebido: {self.dropout}")
        if not math.isfinite(self.head_bias_init):
            raise ValueError(f"head_bias_init deve ser finito; recebido: {self.head_bias_init}")

    def to_dict(self) -> Dict[str, Any]:
        """Serializa configuração para gravação no meta.json / checkpoints."""
        payload = asdict(self)
        payload["frontend_channels"] = list(self.frontend_channels)
        payload["dilations"] = list(self.dilations)
        return payload

    @classmethod
    def from_dict(cls, payload: Dict[str, Any]) -> "TCNConfig":
        """Reconstrói TCNConfig a partir de dicionário JSON."""
        raw_fe = payload.get("frontend_channels", (16, 24, 32))
        raw_dil = payload.get("dilations", (1, 2, 4, 8, 16, 32, 64, 128, 256, 512))
        return cls(
            n_mels=int(payload.get("n_mels", DEFAULT_N_MELS)),
            frontend_channels=(int(raw_fe[0]), int(raw_fe[1]), int(raw_fe[2])),
            tcn_channels=int(payload.get("tcn_channels", 64)),
            dilations=tuple(int(d) for d in raw_dil),
            tcn_kernel_size=int(payload.get("tcn_kernel_size", 3)),
            head_hidden_channels=int(payload.get("head_hidden_channels", 32)),
            dropout=float(payload.get("dropout", 0.15)),
            head_bias_init=float(payload.get("head_bias_init", -2.2)),
        )


class Conv2DFrontend(nn.Module):
    """Frontend espectro-temporal Conv2D que colapsa F=n_mels para 1 preservando T exato."""

    def __init__(
        self,
        n_mels: int,
        frontend_channels: Tuple[int, int, int],
        out_channels: int,
        dropout: float,
    ) -> None:
        super().__init__()
        c1, c2, c3 = frontend_channels
        freq_after_pools = n_mels // 16

        self.net = nn.Sequential(
            # Estágio 1: [B, 1, 80, T] -> [B, c1, 40, T]
            nn.Conv2d(1, c1, kernel_size=(3, 3), padding=(1, 1), bias=False),
            nn.BatchNorm2d(c1),
            nn.ELU(),
            nn.MaxPool2d(kernel_size=(2, 1), stride=(2, 1)),
            nn.Dropout2d(p=dropout * 0.5),
            # Estágio 2: [B, c1, 40, T] -> [B, c2, 10, T]
            nn.Conv2d(c1, c2, kernel_size=(3, 3), padding=(1, 1), bias=False),
            nn.BatchNorm2d(c2),
            nn.ELU(),
            nn.MaxPool2d(kernel_size=(4, 1), stride=(4, 1)),
            nn.Dropout2d(p=dropout * 0.5),
            # Estágio 3: [B, c2, 10, T] -> [B, c3, 5, T]
            nn.Conv2d(c2, c3, kernel_size=(3, 3), padding=(1, 1), bias=False),
            nn.BatchNorm2d(c3),
            nn.ELU(),
            nn.MaxPool2d(kernel_size=(2, 1), stride=(2, 1)),
            nn.Dropout2d(p=dropout * 0.5),
            # Colapso espectral final: [B, c3, 5, T] -> [B, out_channels, 1, T]
            nn.Conv2d(c3, out_channels, kernel_size=(freq_after_pools, 1), padding=(0, 0), bias=False),
            nn.BatchNorm2d(out_channels),
            nn.ELU(),
        )

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        h = self.net(x)
        return h.squeeze(2)


class GatedTCNBlock(nn.Module):
    """Bloco residual dilatado com ativação gated (tanh * sigmoid) e saída skip 1x1."""

    def __init__(
        self,
        channels: int,
        kernel_size: int,
        dilation: int,
        dropout: float,
    ) -> None:
        super().__init__()
        padding = dilation * (kernel_size - 1) // 2
        self.channels = channels

        self.conv = nn.Conv1d(
            channels,
            channels * 2,
            kernel_size=kernel_size,
            padding=padding,
            dilation=dilation,
            bias=False,
        )
        self.norm = nn.BatchNorm1d(channels * 2)
        self.dropout = nn.Dropout(p=dropout)
        self.res_proj = nn.Conv1d(channels, channels, kernel_size=1)
        self.skip_proj = nn.Conv1d(channels, channels, kernel_size=1)

    def forward(self, x: torch.Tensor) -> Tuple[torch.Tensor, torch.Tensor]:
        z = self.norm(self.conv(x))
        a, b = torch.split(z, self.channels, dim=1)
        gated = torch.tanh(a) * torch.sigmoid(b)
        gated = self.dropout(gated)

        residual = x + self.res_proj(gated)
        skip = self.skip_proj(gated)
        return residual, skip


class ResonantiaTCN(nn.Module):
    """Rede neural Conv2D + Dilated TCN Multi-Head para (beat, downbeat, onset)."""

    def __init__(self, config: Optional[TCNConfig] = None) -> None:
        super().__init__()
        cfg = config if config is not None else TCNConfig()
        self.config = cfg
        self.n_mels: int = cfg.n_mels
        self.tcn_channels: int = cfg.tcn_channels
        self.dilations: Tuple[int, ...] = cfg.dilations
        self.tcn_kernel_size: int = cfg.tcn_kernel_size

        self.frontend = Conv2DFrontend(
            n_mels=cfg.n_mels,
            frontend_channels=cfg.frontend_channels,
            out_channels=cfg.tcn_channels,
            dropout=cfg.dropout,
        )

        self.blocks = nn.ModuleList(
            [
                GatedTCNBlock(
                    channels=cfg.tcn_channels,
                    kernel_size=cfg.tcn_kernel_size,
                    dilation=d,
                    dropout=cfg.dropout,
                )
                for d in cfg.dilations
            ]
        )

        self.skip_norm = nn.Sequential(
            nn.BatchNorm1d(cfg.tcn_channels),
            nn.ELU(),
        )

        # Cabeça rítmica acopla pulso e estrutura métrica (beat, downbeat)
        self.rhythmic_head = nn.Sequential(
            nn.Conv1d(cfg.tcn_channels, cfg.head_hidden_channels, kernel_size=1),
            nn.ELU(),
            nn.Dropout(p=cfg.dropout),
            nn.Conv1d(cfg.head_hidden_channels, 2, kernel_size=1),
        )

        # Cabeça de transientes combina nitidez local do frontend Conv2D com contexto da TCN
        self.onset_head = nn.Sequential(
            nn.Conv1d(cfg.tcn_channels * 2, cfg.head_hidden_channels, kernel_size=1),
            nn.ELU(),
            nn.Dropout(p=cfg.dropout),
            nn.Conv1d(cfg.head_hidden_channels, 1, kernel_size=1),
        )

        self._init_weights(cfg.head_bias_init)

    def _init_weights(self, head_bias_init: float) -> None:
        for module in self.modules():
            if isinstance(module, (nn.Conv1d, nn.Conv2d)):
                nn.init.kaiming_normal_(module.weight, nonlinearity="linear")
                if module.bias is not None:
                    nn.init.zeros_(module.bias)
            elif isinstance(module, (nn.BatchNorm1d, nn.BatchNorm2d)):
                nn.init.ones_(module.weight)
                nn.init.zeros_(module.bias)

        # Inicializa bias de saída negativo refletindo esparsidade de eventos por frame
        rhythmic_out = self.rhythmic_head[-1]
        onset_out = self.onset_head[-1]
        if isinstance(rhythmic_out, nn.Conv1d) and rhythmic_out.bias is not None:
            nn.init.constant_(rhythmic_out.bias, head_bias_init)
        if isinstance(onset_out, nn.Conv1d) and onset_out.bias is not None:
            nn.init.constant_(onset_out.bias, head_bias_init)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        """Executa passagem forward: `[B, 1, n_mels, T]` -> logits `[B, 3, T]`."""
        if x.dim() != 4:
            raise ValueError("Entrada deve ser tensor 4D [B, 1, n_mels, T].")
        if x.size(1) != 1:
            raise ValueError("Entrada deve ter canal único (C=1).")
        if x.size(2) != self.n_mels:
            raise ValueError("Entrada deve ter n_mels bandas espectrais compatíveis com o modelo.")
        if x.size(3) < 1:
            raise ValueError("Entrada deve ter ao menos 1 frame temporal (T >= 1).")

        frontend_feat = self.frontend(x)
        h = frontend_feat
        skip_sum = torch.zeros_like(frontend_feat)

        for block in self.blocks:
            h, skip = block(h)
            skip_sum = skip_sum + skip

        tcn_feat = self.skip_norm(skip_sum + h)
        rhythmic_logits = self.rhythmic_head(tcn_feat)
        onset_input = torch.cat((frontend_feat, tcn_feat), dim=1)
        onset_logits = self.onset_head(onset_input)

        return torch.cat((rhythmic_logits, onset_logits), dim=1)

    @torch.jit.export
    def predict_proba(self, x: torch.Tensor) -> torch.Tensor:
        """Retorna probabilidades `[0, 1]` de forma `[B, 3, T]` para inferência."""
        return torch.sigmoid(self.forward(x))

    def count_parameters(self, trainable_only: bool = False) -> int:
        """Conta parâmetros totais ou treináveis do modelo."""
        if trainable_only:
            return sum(p.numel() for p in self.parameters() if p.requires_grad)
        return sum(p.numel() for p in self.parameters())

    def receptive_field_frames(self) -> int:
        """Calcula o campo receptivo temporal exato em frames (frontend + TCN)."""
        # 3 camadas Conv2d 3x3 preservando T -> 1 + 3*(3 - 1) = 7 frames
        frontend_rf = 7
        tcn_extra = sum((self.tcn_kernel_size - 1) * d for d in self.dilations)
        return frontend_rf + tcn_extra

    def receptive_field_seconds(
        self,
        hop_length: int = DEFAULT_HOP_LENGTH,
        sample_rate: int = DEFAULT_SAMPLE_RATE,
    ) -> float:
        """Converte o campo receptivo temporal para segundos."""
        return float(self.receptive_field_frames() * hop_length) / float(sample_rate)

    def estimate_size_mb(self) -> float:
        """Estima tamanho dos parâmetros e buffers em megabytes (FP32)."""
        total_bytes = sum(p.numel() * p.element_size() for p in self.parameters()) + sum(
            b.numel() * b.element_size() for b in self.buffers()
        )
        return float(total_bytes) / (1024.0 * 1024.0)

    def summary_dict(
        self,
        hop_length: int = DEFAULT_HOP_LENGTH,
        sample_rate: int = DEFAULT_SAMPLE_RATE,
    ) -> Dict[str, Any]:
        """Retorna resumo estruturado de arquitetura, parâmetros e campo receptivo."""
        return {
            "architecture": "ResonantiaTCN",
            "head_names": list(HEAD_NAMES),
            "config": self.config.to_dict(),
            "total_parameters": self.count_parameters(trainable_only=False),
            "trainable_parameters": self.count_parameters(trainable_only=True),
            "receptive_field_frames": self.receptive_field_frames(),
            "receptive_field_seconds": round(
                self.receptive_field_seconds(hop_length=hop_length, sample_rate=sample_rate), 4
            ),
            "estimated_fp32_size_mb": round(self.estimate_size_mb(), 4),
        }


def export_torchscript(
    model: ResonantiaTCN,
    output_path: Optional[Path] = None,
    *,
    verify_parity: bool = True,
    test_lengths: Sequence[int] = (64, 257),
    max_abs_diff_tol: float = 1e-5,
) -> torch.jit.ScriptModule:
    """Compila ResonantiaTCN via torch.jit.script, salva opcionalmente e valida paridade."""
    if not test_lengths or any(t < 1 for t in test_lengths):
        raise ValueError(f"test_lengths deve conter inteiros >= 1; recebido: {test_lengths}")

    was_training = model.training
    model.eval()
    try:
        scripted: torch.jit.ScriptModule = torch.jit.script(model)
        scripted.eval()

        if output_path is not None:
            dest = Path(output_path)
            dest.parent.mkdir(parents=True, exist_ok=True)
            scripted.save(str(dest))
            loaded: torch.jit.ScriptModule = torch.jit.load(str(dest), map_location="cpu")
            loaded.eval()
        else:
            loaded = scripted

        if verify_parity:
            gen = torch.Generator(device="cpu").manual_seed(2026)
            with torch.inference_mode():
                for t_len in test_lengths:
                    sample = torch.randn(
                        (1, 1, model.n_mels, int(t_len)),
                        generator=gen,
                        dtype=torch.float32,
                    )
                    eager_logits = model(sample)
                    script_logits = loaded(sample)
                    diff_logits = float((eager_logits - script_logits).abs().max().item())
                    if diff_logits >= max_abs_diff_tol:
                        raise RuntimeError(
                            f"Divergência TorchScript em forward (T={t_len}): "
                            f"max_abs_diff={diff_logits:.2e} >= {max_abs_diff_tol:.2e}"
                        )

                    eager_proba = model.predict_proba(sample)
                    script_proba = loaded.predict_proba(sample)
                    diff_proba = float((eager_proba - script_proba).abs().max().item())
                    if diff_proba >= max_abs_diff_tol:
                        raise RuntimeError(
                            f"Divergência TorchScript em predict_proba (T={t_len}): "
                            f"max_abs_diff={diff_proba:.2e} >= {max_abs_diff_tol:.2e}"
                        )
        return loaded
    finally:
        if was_training:
            model.train()
