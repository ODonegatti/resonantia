"""Pós-processamento musical determinístico e fusão híbrida de onsets no `/worker`.

Opera de forma autocontida (sem importar `/ml`) sobre:
  - probabilidades multi-head `[3, T]` da `ResonantiaTCN` (`beat`, `downbeat`, `onset`);
  - sidecar `resonantia_tcn_v1.meta.json` (`postprocess_config`);
  - `SpectralFeatures` do Card #2 para fusão híbrida `0.65 * onset_prob + 0.35 * spectral_flux`
    e atribuição de banda dominante (`BASS`, `MID`, `HIGH`) por evento.
"""

from __future__ import annotations

import json
import math
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING, Any

import numpy as np
import torch
from scipy.ndimage import maximum_filter1d

from resonantia_worker.audio.decoder import DEFAULT_HOP_LENGTH, DEFAULT_SAMPLE_RATE
from resonantia_worker.audio.spectral import BandName, SpectralFeatures

if TYPE_CHECKING:
    from resonantia_worker.model.tcn_loader import TCNModelMetadata

EXPECTED_HEAD_NAMES: tuple[str, str, str] = ("beat", "downbeat", "onset")
DEFAULT_FRAME_DURATION_SEC: float = float(DEFAULT_HOP_LENGTH) / float(DEFAULT_SAMPLE_RATE)
DEFAULT_ONSET_TCN_WEIGHT: float = 0.65
DEFAULT_ONSET_FLUX_WEIGHT: float = 0.35
DEFAULT_SPARSE_ONSET_MIN_SIGNAL: float = 0.25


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
        """Serializa configuração de peak-picking da cabeça."""
        return asdict(self)

    @classmethod
    def from_dict(
        cls,
        payload: dict[str, Any],
        *,
        fallback: HeadPeakConfig | None = None,
    ) -> HeadPeakConfig:
        """Reconstrói `HeadPeakConfig` a partir de dicionário JSON."""
        base = fallback if fallback is not None else cls()
        return cls(
            threshold=float(payload.get("threshold", base.threshold)),
            min_distance_ms=float(payload.get("min_distance_ms", base.min_distance_ms)),
            smooth_window_frames=int(
                payload.get("smooth_window_frames", base.smooth_window_frames)
            ),
            local_max_radius=int(payload.get("local_max_radius", base.local_max_radius)),
            adaptive_window_frames=int(
                payload.get("adaptive_window_frames", base.adaptive_window_frames)
            ),
            adaptive_delta=float(payload.get("adaptive_delta", base.adaptive_delta)),
            subframe_interpolation=bool(
                payload.get("subframe_interpolation", base.subframe_interpolation)
            ),
        )


def _default_beat_config() -> HeadPeakConfig:
    return HeadPeakConfig(
        threshold=0.46,
        min_distance_ms=250.0,
        smooth_window_frames=3,
        local_max_radius=2,
        adaptive_window_frames=25,
        adaptive_delta=0.05,
        subframe_interpolation=True,
    )


def _default_downbeat_config() -> HeadPeakConfig:
    return HeadPeakConfig(
        threshold=0.58,
        min_distance_ms=600.0,
        smooth_window_frames=5,
        local_max_radius=3,
        adaptive_window_frames=41,
        adaptive_delta=0.05,
        subframe_interpolation=True,
    )


def _default_onset_config() -> HeadPeakConfig:
    return HeadPeakConfig(
        threshold=0.60,
        min_distance_ms=50.0,
        smooth_window_frames=3,
        local_max_radius=1,
        adaptive_window_frames=17,
        adaptive_delta=0.05,
        subframe_interpolation=True,
    )


@dataclass(frozen=True, slots=True)
class PostProcessConfig:
    """Configurações calibradas das 3 cabeças e pesos da fusão híbrida de onsets."""

    beat: HeadPeakConfig = field(default_factory=_default_beat_config)
    downbeat: HeadPeakConfig = field(default_factory=_default_downbeat_config)
    onset: HeadPeakConfig = field(default_factory=_default_onset_config)
    onset_tcn_weight: float = DEFAULT_ONSET_TCN_WEIGHT
    onset_flux_weight: float = DEFAULT_ONSET_FLUX_WEIGHT

    def __post_init__(self) -> None:
        if not math.isfinite(self.onset_tcn_weight) or self.onset_tcn_weight < 0.0:
            raise ValueError(
                f"onset_tcn_weight deve ser >= 0.0; recebido: {self.onset_tcn_weight}"
            )
        if not math.isfinite(self.onset_flux_weight) or self.onset_flux_weight < 0.0:
            raise ValueError(
                f"onset_flux_weight deve ser >= 0.0; recebido: {self.onset_flux_weight}"
            )
        weight_sum = self.onset_tcn_weight + self.onset_flux_weight
        if not math.isclose(weight_sum, 1.0, abs_tol=1e-5):
            raise ValueError(
                "onset_tcn_weight + onset_flux_weight deve somar 1.0; "
                f"recebido: {self.onset_tcn_weight} + {self.onset_flux_weight} = {weight_sum}"
            )

    def get_head(self, head_name: str) -> HeadPeakConfig:
        """Retorna a configuração de peak-picking da cabeça informada."""
        if head_name == "beat":
            return self.beat
        if head_name == "downbeat":
            return self.downbeat
        if head_name == "onset":
            return self.onset
        raise ValueError(
            f"Cabeça desconhecida: {head_name!r}. Esperado uma de {EXPECTED_HEAD_NAMES}"
        )

    def to_dict(self) -> dict[str, Any]:
        """Serializa configuração completa de pós-processamento."""
        return {
            "beat": self.beat.to_dict(),
            "downbeat": self.downbeat.to_dict(),
            "onset": self.onset.to_dict(),
            "onset_tcn_weight": self.onset_tcn_weight,
            "onset_flux_weight": self.onset_flux_weight,
        }

    @classmethod
    def from_dict(cls, payload: dict[str, Any]) -> PostProcessConfig:
        """Reconstrói `PostProcessConfig` a partir de dicionário JSON."""
        beat_raw = payload.get("beat")
        downbeat_raw = payload.get("downbeat")
        onset_raw = payload.get("onset")
        return cls(
            beat=(
                HeadPeakConfig.from_dict(beat_raw, fallback=_default_beat_config())
                if isinstance(beat_raw, dict)
                else _default_beat_config()
            ),
            downbeat=(
                HeadPeakConfig.from_dict(downbeat_raw, fallback=_default_downbeat_config())
                if isinstance(downbeat_raw, dict)
                else _default_downbeat_config()
            ),
            onset=(
                HeadPeakConfig.from_dict(onset_raw, fallback=_default_onset_config())
                if isinstance(onset_raw, dict)
                else _default_onset_config()
            ),
            onset_tcn_weight=float(payload.get("onset_tcn_weight", DEFAULT_ONSET_TCN_WEIGHT)),
            onset_flux_weight=float(payload.get("onset_flux_weight", DEFAULT_ONSET_FLUX_WEIGHT)),
        )

    @classmethod
    def from_model_metadata(
        cls,
        metadata: TCNModelMetadata,
        *,
        onset_tcn_weight: float = DEFAULT_ONSET_TCN_WEIGHT,
        onset_flux_weight: float = DEFAULT_ONSET_FLUX_WEIGHT,
    ) -> PostProcessConfig:
        """Constrói configuração usando `postprocess_config` e `thresholds` do sidecar."""
        pp = metadata.postprocess_config
        payload: dict[str, Any] = {
            "onset_tcn_weight": onset_tcn_weight,
            "onset_flux_weight": onset_flux_weight,
        }
        defaults = {
            "beat": _default_beat_config().to_dict(),
            "downbeat": _default_downbeat_config().to_dict(),
            "onset": _default_onset_config().to_dict(),
        }
        for head in EXPECTED_HEAD_NAMES:
            head_dict = dict(defaults[head])
            if head in pp and isinstance(pp[head], dict):
                head_dict.update(pp[head])
            if head in metadata.thresholds:
                head_dict["threshold"] = float(metadata.thresholds[head])
            payload[head] = head_dict
        return cls.from_dict(payload)

    @classmethod
    def from_meta_json_file(
        cls,
        path: str | Path,
        *,
        onset_tcn_weight: float = DEFAULT_ONSET_TCN_WEIGHT,
        onset_flux_weight: float = DEFAULT_ONSET_FLUX_WEIGHT,
    ) -> PostProcessConfig:
        """Carrega `postprocess_config` diretamente de um arquivo `<model>.meta.json`."""
        meta_path = Path(path)
        if not meta_path.is_file():
            raise FileNotFoundError(f"Arquivo de metadados não encontrado: {meta_path}")
        raw = json.loads(meta_path.read_text(encoding="utf-8"))
        pp_raw = raw.get("postprocess_config", raw)
        if not isinstance(pp_raw, dict):
            raise ValueError(f"postprocess_config inválido em {meta_path}")
        merged = dict(pp_raw)
        merged.setdefault("onset_tcn_weight", onset_tcn_weight)
        merged.setdefault("onset_flux_weight", onset_flux_weight)
        return cls.from_dict(merged)


@dataclass(frozen=True, slots=True)
class DetectedPeak:
    """Pico temporal detectado em uma curva frame-a-frame."""

    time_sec: float
    strength: float
    frame_index: int


@dataclass(frozen=True, slots=True)
class DetectedOnset:
    """Onset classificado por banda espectral dominante (`BASS`, `MID`, `HIGH`)."""

    time_sec: float
    strength: float
    band: BandName
    frame_index: int

    def to_dict(self) -> dict[str, Any]:
        """Serializa onset no formato oficial do `EncounterChart JSON v1`."""
        return {
            "time_sec": self.time_sec,
            "strength": self.strength,
            "band": self.band,
        }


@dataclass(frozen=True, slots=True)
class PostProcessResult:
    """Saída consolidada de picos TCN e fusão híbrida de onsets."""

    beats: tuple[DetectedPeak, ...]
    downbeats: tuple[DetectedPeak, ...]
    onsets: tuple[DetectedOnset, ...]
    hybrid_onset_curve: np.ndarray


def _to_1d_float_array(values: np.ndarray | torch.Tensor) -> np.ndarray:
    if isinstance(values, torch.Tensor):
        arr = values.detach().to(device="cpu", dtype=torch.float32).numpy()
    else:
        arr = np.asarray(values, dtype=np.float32)

    if arr.ndim != 1:
        raise ValueError(f"Curva deve ser 1D [T]; shape recebido: {arr.shape}")
    if arr.size == 0:
        return np.empty((0,), dtype=np.float32)
    if not np.isfinite(arr).all():
        arr = np.nan_to_num(arr, nan=0.0, posinf=1.0, neginf=0.0)
    return np.ascontiguousarray(arr, dtype=np.float32)


def smooth_probabilities(
    probs: np.ndarray | torch.Tensor,
    window_frames: int = 3,
) -> np.ndarray:
    """Aplica suavização temporal simétrica (janela Hann normalizada) preservando `T` exato."""
    if window_frames < 1 or window_frames % 2 == 0:
        raise ValueError(f"window_frames deve ser inteiro ímpar >= 1; recebido: {window_frames}")

    arr = _to_1d_float_array(probs)
    if arr.size == 0 or window_frames == 1:
        return arr.copy()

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
    """Refina posição de pico via interpolação parabólica sobre `(idx-1, idx, idx+1)`."""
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
    duration_sec: float | None = None,
) -> tuple[DetectedPeak, ...]:
    """Detecta picos em curva 1D e retorna `DetectedPeak` ordenados no tempo."""
    if not math.isfinite(frame_duration_sec) or frame_duration_sec <= 0.0:
        raise ValueError(f"frame_duration_sec deve ser > 0; recebido: {frame_duration_sec}")
    if duration_sec is not None and (not math.isfinite(duration_sec) or duration_sec <= 0.0):
        raise ValueError(f"duration_sec deve ser > 0; recebido: {duration_sec}")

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

    frame_ms = frame_duration_sec * 1000.0
    candidates: list[tuple[float, int, float, float]] = []
    for idx_np in candidate_indices:
        idx = int(idx_np)
        score = float(smoothed[idx])
        refined_idx = (
            _refine_subframe_index(smoothed, idx) if cfg.subframe_interpolation else float(idx)
        )
        ts_ms = round(refined_idx * frame_ms, 4)
        if duration_sec is not None:
            ts_ms = min(ts_ms, round(duration_sec * 1000.0, 4))
        time_sec = round(max(0.0, ts_ms / 1000.0), 4)
        if duration_sec is not None and time_sec > duration_sec:
            time_sec = round(duration_sec, 4)
        strength = round(min(1.0, max(0.0, score)), 6)
        candidates.append((score, idx, ts_ms, time_sec))

    # Supressão não-máxima refratária priorizando picos de maior ativação
    candidates.sort(key=lambda item: (-item[0], item[1]))
    accepted: list[tuple[float, DetectedPeak]] = []
    min_dist = cfg.min_distance_ms

    for score, idx, ts_ms, time_sec in candidates:
        if min_dist > 0.0 and any(abs(ts_ms - prev_ms) < min_dist for prev_ms, _ in accepted):
            continue
        strength = round(min(1.0, max(0.0, score)), 6)
        accepted.append(
            (
                ts_ms,
                DetectedPeak(time_sec=time_sec, strength=strength, frame_index=idx),
            )
        )

    accepted.sort(key=lambda item: (item[1].time_sec, item[1].frame_index))
    return tuple(peak for _, peak in accepted)


def fuse_hybrid_onset_curve(
    onset_probs: np.ndarray | torch.Tensor,
    spectral_flux: np.ndarray | torch.Tensor,
    *,
    tcn_weight: float = DEFAULT_ONSET_TCN_WEIGHT,
    flux_weight: float = DEFAULT_ONSET_FLUX_WEIGHT,
) -> np.ndarray:
    """Combina probabilidade `onset` da TCN e fluxo espectral normalizado (`0.65 / 0.35`)."""
    if not math.isfinite(tcn_weight) or tcn_weight < 0.0:
        raise ValueError(f"tcn_weight deve ser >= 0.0; recebido: {tcn_weight}")
    if not math.isfinite(flux_weight) or flux_weight < 0.0:
        raise ValueError(f"flux_weight deve ser >= 0.0; recebido: {flux_weight}")
    if not math.isclose(tcn_weight + flux_weight, 1.0, abs_tol=1e-5):
        raise ValueError(
            f"tcn_weight + flux_weight deve somar 1.0; recebido: {tcn_weight + flux_weight}"
        )

    tcn_arr = _to_1d_float_array(onset_probs)
    flux_arr = _to_1d_float_array(spectral_flux)
    if tcn_arr.shape != flux_arr.shape:
        raise ValueError(
            "onset_probs e spectral_flux devem ter mesmo comprimento T; "
            f"recebido: {tcn_arr.shape} vs {flux_arr.shape}"
        )

    hybrid = (tcn_weight * tcn_arr.astype(np.float64)) + (
        flux_weight * flux_arr.astype(np.float64)
    )
    clipped = np.clip(hybrid, 0.0, 1.0).astype(np.float32, copy=False)
    return np.ascontiguousarray(clipped)


def _extract_probs_3xT(probabilities: np.ndarray | torch.Tensor) -> np.ndarray:
    if isinstance(probabilities, torch.Tensor):
        arr = probabilities.detach().to(device="cpu", dtype=torch.float32).numpy()
    else:
        arr = np.asarray(probabilities, dtype=np.float32)

    if arr.ndim == 3 and arr.shape[0] == 1:
        arr = arr[0]
    if arr.ndim != 2 or arr.shape[0] != 3:
        raise ValueError(
            f"probabilities deve ter shape [3, T] ou [1, 3, T]; recebido: {arr.shape}"
        )
    if arr.shape[1] < 1:
        raise ValueError("probabilities deve conter ao menos 1 frame temporal (T >= 1).")
    if not np.isfinite(arr).all():
        raise ValueError("probabilities contém valores não-finitos (NaN/Inf).")
    return np.ascontiguousarray(arr, dtype=np.float32)


def postprocess_tcn_outputs(
    probabilities: np.ndarray | torch.Tensor,
    spectral: SpectralFeatures,
    *,
    config: PostProcessConfig | None = None,
    duration_sec: float | None = None,
    allow_sparse_onset_fallback: bool = True,
) -> PostProcessResult:
    """Executa peak-picking nas 3 cabeças, fusão híbrida de onsets e classificação por banda."""
    probs = _extract_probs_3xT(probabilities)
    if int(probs.shape[1]) != spectral.frames:
        raise ValueError(
            "Desalinhamento temporal entre probabilities e SpectralFeatures: "
            f"T_probs={int(probs.shape[1])} != T_spectral={spectral.frames}"
        )

    cfg = config if config is not None else PostProcessConfig()
    dt_sec = spectral.frame_duration_sec

    beats = pick_peaks_1d(
        probs[0],
        cfg.beat,
        frame_duration_sec=dt_sec,
        duration_sec=duration_sec,
    )
    downbeats = pick_peaks_1d(
        probs[1],
        cfg.downbeat,
        frame_duration_sec=dt_sec,
        duration_sec=duration_sec,
    )

    hybrid_onset = fuse_hybrid_onset_curve(
        probs[2],
        spectral.spectral_flux,
        tcn_weight=cfg.onset_tcn_weight,
        flux_weight=cfg.onset_flux_weight,
    )

    onset_peaks = pick_peaks_1d(
        hybrid_onset,
        cfg.onset,
        frame_duration_sec=dt_sec,
        duration_sec=duration_sec,
    )

    # Fallback determinístico para músicas reais onde onset_prob TCN é conservador mas há fluxo espectral
    if allow_sparse_onset_fallback and not onset_peaks and hybrid_onset.size > 0:
        max_hybrid = float(hybrid_onset.max())
        if max_hybrid >= DEFAULT_SPARSE_ONSET_MIN_SIGNAL:
            relaxed_threshold = min(
                cfg.onset.threshold,
                max(DEFAULT_SPARSE_ONSET_MIN_SIGNAL, round(0.60 * max_hybrid, 4)),
            )
            if relaxed_threshold < cfg.onset.threshold:
                onset_peaks = pick_peaks_1d(
                    hybrid_onset,
                    cfg.onset.with_threshold(relaxed_threshold),
                    frame_duration_sec=dt_sec,
                    duration_sec=duration_sec,
                )

    classified_onsets = tuple(
        DetectedOnset(
            time_sec=peak.time_sec,
            strength=peak.strength,
            band=spectral.dominant_band_at_time(peak.time_sec, window_radius=1),
            frame_index=peak.frame_index,
        )
        for peak in onset_peaks
    )

    return PostProcessResult(
        beats=beats,
        downbeats=downbeats,
        onsets=classified_onsets,
        hybrid_onset_curve=hybrid_onset,
    )
