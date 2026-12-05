"""Pós-processamento e peak-picking adaptativo para as 3 cabeças da ResonantiaTCN.

Converte curvas frame-a-frame de probabilidade (`beat`, `downbeat`, `onset`) em
timestamps ordenados em milissegundos usando:
  1. Suavização temporal simétrica (janela Hann normalizada preservando T exato);
  2. Máximos locais em janela `[-r, +r]` combinando limiar absoluto calibrável e
     contraste adaptativo sobre média móvel local;
  3. Supressão não-máxima refratária (`min_distance_ms`) priorizando os picos mais altos;
  4. Interpolação parabólica sub-frame opcional reduzindo erro de quantização.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
import math
from typing import Any

import numpy as np
from scipy.ndimage import maximum_filter1d
import torch

from resonantia_ml.data.audio_features import (
    DEFAULT_HOP_LENGTH,
    DEFAULT_SAMPLE_RATE,
    LogMelConfig,
)
from resonantia_ml.models.tcn import HEAD_NAMES

DEFAULT_FRAME_DURATION_SEC: float = float(DEFAULT_HOP_LENGTH) / float(DEFAULT_SAMPLE_RATE)


@dataclass(frozen=True, slots=True)
class HeadPeakConfig:
    """Hiperparâmetros imutáveis de peak-picking para uma cabeça específica."""

    threshold: float = 0.50
    min_distance_ms: float = 250.0
    smooth_window_frames: int = 3
    local_max_radius: int = 2
    adaptive_window_frames: int = 25
    adaptive_delta: float = 0.05
    subframe_interpolation: bool = True

    def __post_init__(self) -> None:
        if not math.isfinite(self.threshold) or not (0.0 < self.threshold < 1.0):
            raise ValueError(f"threshold deve estar em (0, 1); recebido: {self.threshold}")
        if not math.isfinite(self.min_distance_ms) or self.min_distance_ms < 0.0:
            raise ValueError(
                f"min_distance_ms deve ser >= 0.0; recebido: {self.min_distance_ms}"
            )
        if self.smooth_window_frames < 1 or self.smooth_window_frames % 2 == 0:
            raise ValueError(
                "smooth_window_frames deve ser inteiro ímpar >= 1; "
                f"recebido: {self.smooth_window_frames}"
            )
        if self.local_max_radius < 1:
            raise ValueError(
                f"local_max_radius deve ser >= 1; recebido: {self.local_max_radius}"
            )
        if self.adaptive_window_frames != 0 and (
            self.adaptive_window_frames < 3 or self.adaptive_window_frames % 2 == 0
        ):
            raise ValueError(
                "adaptive_window_frames deve ser 0 ou inteiro ímpar >= 3; "
                f"recebido: {self.adaptive_window_frames}"
            )
        if not math.isfinite(self.adaptive_delta) or not (0.0 <= self.adaptive_delta < 1.0):
            raise ValueError(
                f"adaptive_delta deve estar em [0, 1); recebido: {self.adaptive_delta}"
            )

    def with_threshold(self, threshold: float) -> HeadPeakConfig:
        """Retorna nova configuração alterando apenas o limiar absoluto."""
        return HeadPeakConfig(
            threshold=float(threshold),
            min_distance_ms=self.min_distance_ms,
            smooth_window_frames=self.smooth_window_frames,
            local_max_radius=self.local_max_radius,
            adaptive_window_frames=self.adaptive_window_frames,
            adaptive_delta=self.adaptive_delta,
            subframe_interpolation=self.subframe_interpolation,
        )

    def to_dict(self) -> dict[str, Any]:
        """Serializa configuração para gravação no meta.json / relatórios."""
        return asdict(self)

    @classmethod
    def from_dict(cls, payload: dict[str, Any]) -> HeadPeakConfig:
        """Reconstrói HeadPeakConfig a partir de dicionário JSON."""
        return cls(
            threshold=float(payload.get("threshold", 0.50)),
            min_distance_ms=float(payload.get("min_distance_ms", 250.0)),
            smooth_window_frames=int(payload.get("smooth_window_frames", 3)),
            local_max_radius=int(payload.get("local_max_radius", 2)),
            adaptive_window_frames=int(payload.get("adaptive_window_frames", 25)),
            adaptive_delta=float(payload.get("adaptive_delta", 0.05)),
            subframe_interpolation=bool(payload.get("subframe_interpolation", True)),
        )


def _default_beat_config() -> HeadPeakConfig:
    return HeadPeakConfig(
        threshold=0.50,
        min_distance_ms=250.0,
        smooth_window_frames=3,
        local_max_radius=2,
        adaptive_window_frames=25,
        adaptive_delta=0.05,
        subframe_interpolation=True,
    )


def _default_downbeat_config() -> HeadPeakConfig:
    return HeadPeakConfig(
        threshold=0.50,
        min_distance_ms=600.0,
        smooth_window_frames=5,
        local_max_radius=3,
        adaptive_window_frames=41,
        adaptive_delta=0.05,
        subframe_interpolation=True,
    )


def _default_onset_config() -> HeadPeakConfig:
    return HeadPeakConfig(
        threshold=0.45,
        min_distance_ms=50.0,
        smooth_window_frames=3,
        local_max_radius=1,
        adaptive_window_frames=17,
        adaptive_delta=0.05,
        subframe_interpolation=True,
    )


@dataclass(frozen=True, slots=True)
class PostProcessConfig:
    """Conjunto completo de configurações de peak-picking das 3 cabeças."""

    beat: HeadPeakConfig = field(default_factory=_default_beat_config)
    downbeat: HeadPeakConfig = field(default_factory=_default_downbeat_config)
    onset: HeadPeakConfig = field(default_factory=_default_onset_config)

    def get_head(self, head_name: str) -> HeadPeakConfig:
        """Obtém a configuração correspondente ao nome da cabeça."""
        if head_name == "beat":
            return self.beat
        if head_name == "downbeat":
            return self.downbeat
        if head_name == "onset":
            return self.onset
        raise ValueError(f"Cabeça desconhecida: {head_name!r}. Esperado um de {HEAD_NAMES}")

    def thresholds_dict(self) -> dict[str, float]:
        """Retorna mapa simples de thresholds por cabeça."""
        return {
            "beat": round(self.beat.threshold, 4),
            "downbeat": round(self.downbeat.threshold, 4),
            "onset": round(self.onset.threshold, 4),
        }

    def with_thresholds(
        self,
        *,
        beat: float | None = None,
        downbeat: float | None = None,
        onset: float | None = None,
    ) -> PostProcessConfig:
        """Retorna nova instância atualizando os thresholds informados."""
        return PostProcessConfig(
            beat=self.beat.with_threshold(beat) if beat is not None else self.beat,
            downbeat=self.downbeat.with_threshold(downbeat) if downbeat is not None else self.downbeat,
            onset=self.onset.with_threshold(onset) if onset is not None else self.onset,
        )

    def to_dict(self) -> dict[str, Any]:
        """Serializa configuração completa para JSON."""
        return {
            "beat": self.beat.to_dict(),
            "downbeat": self.downbeat.to_dict(),
            "onset": self.onset.to_dict(),
        }

    @classmethod
    def from_dict(cls, payload: dict[str, Any]) -> PostProcessConfig:
        """Reconstrói PostProcessConfig a partir de dicionário JSON."""
        return cls(
            beat=HeadPeakConfig.from_dict(payload["beat"]) if "beat" in payload else _default_beat_config(),
            downbeat=(
                HeadPeakConfig.from_dict(payload["downbeat"])
                if "downbeat" in payload
                else _default_downbeat_config()
            ),
            onset=(
                HeadPeakConfig.from_dict(payload["onset"])
                if "onset" in payload
                else _default_onset_config()
            ),
        )


def _to_1d_float_array(probs: np.ndarray | torch.Tensor) -> np.ndarray:
    if isinstance(probs, torch.Tensor):
        arr = probs.detach().to(device="cpu", dtype=torch.float32).numpy()
    else:
        arr = np.asarray(probs, dtype=np.float32)

    if arr.ndim != 1:
        raise ValueError(f"probs deve ser 1D [T]; shape recebido: {arr.shape}")
    if arr.size == 0:
        return np.empty((0,), dtype=np.float32)
    if not np.isfinite(arr).all():
        arr = np.nan_to_num(arr, nan=0.0, posinf=1.0, neginf=0.0)
    return np.ascontiguousarray(arr, dtype=np.float32)


def smooth_probabilities(
    probs: np.ndarray | torch.Tensor,
    window_frames: int = 3,
) -> np.ndarray:
    """Aplica suavização temporal simétrica (Hann normalizado) preservando T exato."""
    if window_frames < 1 or window_frames % 2 == 0:
        raise ValueError(f"window_frames deve ser inteiro ímpar >= 1; recebido: {window_frames}")

    arr = _to_1d_float_array(probs)
    if arr.size == 0 or window_frames == 1:
        return arr.copy()

    # Janela Hann estendida sem zeros nas extremidades (ex.: w=3 -> [0.25, 0.5, 0.25])
    kernel = np.hanning(window_frames + 2)[1:-1].astype(np.float64)
    kernel = kernel / kernel.sum()

    pad = window_frames // 2
    padded = np.pad(arr.astype(np.float64), pad_width=pad, mode="edge")
    smoothed = np.convolve(padded, kernel, mode="valid")
    return smoothed.astype(np.float32, copy=False)


def _local_moving_average(values: np.ndarray, window_frames: int) -> np.ndarray:
    """Calcula média móvel local centrada em O(T) com padding de borda."""
    if values.size == 0 or window_frames <= 1:
        return values.copy()

    pad = window_frames // 2
    padded = np.pad(values.astype(np.float64), pad_width=pad, mode="edge")
    cumsum = np.empty(padded.size + 1, dtype=np.float64)
    cumsum[0] = 0.0
    np.cumsum(padded, out=cumsum[1:])
    avg = (cumsum[window_frames:] - cumsum[:-window_frames]) / float(window_frames)
    return avg.astype(np.float32, copy=False)


def _collapse_plateaus(indices: np.ndarray, values: np.ndarray) -> np.ndarray:
    """Reduz platôs contíguos de máximo idêntico ao índice central determinístico."""
    if indices.size <= 1:
        return indices

    collapsed: list[int] = []
    run_start = 0
    for pos in range(1, indices.size):
        is_contiguous = int(indices[pos]) == int(indices[pos - 1]) + 1
        same_val = abs(float(values[indices[pos]]) - float(values[indices[pos - 1]])) <= 1e-7
        if not (is_contiguous and same_val):
            mid = (run_start + pos - 1) // 2
            collapsed.append(int(indices[mid]))
            run_start = pos

    mid = (run_start + indices.size - 1) // 2
    collapsed.append(int(indices[mid]))
    return np.asarray(collapsed, dtype=np.int64)


def _refine_subframe_index(values: np.ndarray, idx: int) -> float:
    """Refina posição de pico via interpolação parabólica sobre (idx-1, idx, idx+1)."""
    if idx <= 0 or idx >= values.size - 1:
        return float(idx)
    y_l = float(values[idx - 1])
    y_c = float(values[idx])
    y_r = float(values[idx + 1])
    denom = y_l - 2.0 * y_c + y_r
    if denom >= -1e-12:
        return float(idx)
    delta = 0.5 * (y_l - y_r) / denom
    delta = max(-0.5, min(0.5, delta))
    return max(0.0, float(idx) + delta)


def pick_peaks_1d(
    probs: np.ndarray | torch.Tensor,
    config: HeadPeakConfig | None = None,
    *,
    frame_duration_sec: float = DEFAULT_FRAME_DURATION_SEC,
) -> tuple[float, ...]:
    """Detecta picos em curva 1D de probabilidades e retorna timestamps ordenados em ms."""
    if not math.isfinite(frame_duration_sec) or frame_duration_sec <= 0.0:
        raise ValueError(f"frame_duration_sec deve ser > 0; recebido: {frame_duration_sec}")

    cfg = config if config is not None else HeadPeakConfig()
    arr = _to_1d_float_array(probs)
    if arr.size == 0:
        return ()

    smoothed = smooth_probabilities(arr, window_frames=cfg.smooth_window_frames)

    if cfg.adaptive_window_frames >= 3 and cfg.adaptive_delta > 0.0:
        local_mean = _local_moving_average(smoothed, cfg.adaptive_window_frames)
        eff_threshold = np.maximum(
            np.float32(cfg.threshold),
            local_mean + np.float32(cfg.adaptive_delta),
        )
    else:
        eff_threshold = np.full_like(smoothed, np.float32(cfg.threshold))

    window_size = 2 * cfg.local_max_radius + 1
    local_max = maximum_filter1d(smoothed, size=window_size, mode="nearest")
    candidate_mask = (smoothed >= eff_threshold) & (smoothed >= local_max - np.float32(1e-7))
    candidate_indices = np.flatnonzero(candidate_mask)
    if candidate_indices.size == 0:
        return ()

    candidate_indices = _collapse_plateaus(candidate_indices, smoothed)

    # Calcula timestamp (com refinamento sub-frame opcional) para cada candidato
    frame_ms = frame_duration_sec * 1000.0
    candidates: list[tuple[float, int, float]] = []
    for idx_np in candidate_indices:
        idx = int(idx_np)
        score = float(smoothed[idx])
        refined_idx = _refine_subframe_index(smoothed, idx) if cfg.subframe_interpolation else float(idx)
        ts_ms = round(refined_idx * frame_ms, 4)
        candidates.append((score, idx, ts_ms))

    # Supressão não-máxima refratária: prioriza picos de maior probabilidade
    candidates.sort(key=lambda item: (-item[0], item[1]))
    accepted_ms: list[float] = []
    min_dist = cfg.min_distance_ms

    for _score, _idx, ts_ms in candidates:
        if min_dist > 0.0 and any(abs(ts_ms - existing) < min_dist for existing in accepted_ms):
            continue
        accepted_ms.append(ts_ms)

    accepted_ms.sort()
    return tuple(accepted_ms)


def pick_peaks_multihead(
    probs: np.ndarray | torch.Tensor,
    config: PostProcessConfig | None = None,
    *,
    mel_config: LogMelConfig | None = None,
    frame_duration_sec: float | None = None,
) -> dict[str, tuple[float, ...]]:
    """Executa peak-picking nas 3 cabeças `(beat, downbeat, onset)` simultaneamente."""
    if isinstance(probs, torch.Tensor):
        arr = probs.detach().to(device="cpu", dtype=torch.float32).numpy()
    else:
        arr = np.asarray(probs, dtype=np.float32)

    if arr.ndim == 3 and arr.shape[0] == 1:
        arr = arr[0]
    if arr.ndim != 2 or arr.shape[0] != 3:
        raise ValueError(f"probs deve ter shape [3, T] ou [1, 3, T]; recebido: {arr.shape}")

    cfg = config if config is not None else PostProcessConfig()
    if frame_duration_sec is not None:
        dt_sec = frame_duration_sec
    elif mel_config is not None:
        dt_sec = mel_config.frame_duration_sec
    else:
        dt_sec = DEFAULT_FRAME_DURATION_SEC

    return {
        head_name: pick_peaks_1d(
            arr[head_idx],
            cfg.get_head(head_name),
            frame_duration_sec=dt_sec,
        )
        for head_idx, head_name in enumerate(HEAD_NAMES)
    }
