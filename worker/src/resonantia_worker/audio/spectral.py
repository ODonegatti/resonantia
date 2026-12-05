"""Extração espectral determinística por bandas do vitral (`BASS`, `MID`, `HIGH`) e fluxo espectral.

Opera diretamente sobre o tensor Log-Mel `[1, 80, T]` produzido pelo decoder para alimentar:
  - energias normalizadas `[0, 1]` por beat (`energy.{bass, mid, high}` no `EncounterChart`);
  - fluxo espectral positivo para fusão híbrida de onsets e atribuição de banda no Card #3;
  - energia total normalizada `[0, 1]` para segmentação de seções (`CALM/BUILDUP/DROP/COOLDOWN`).
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Literal

import numpy as np
import torch

from resonantia_worker.audio.decoder import (
    DEFAULT_F_MAX,
    DEFAULT_F_MIN,
    DEFAULT_N_MELS,
    DEFAULT_SAMPLE_RATE,
    AudioDecodeConfig,
)

BandName = Literal["BASS", "MID", "HIGH"]
BAND_NAMES: tuple[BandName, BandName, BandName] = ("BASS", "MID", "HIGH")

DEFAULT_BASS_MAX_HZ: float = 250.0
DEFAULT_MID_MAX_HZ: float = 2_500.0
DEFAULT_ENERGY_FLOOR: float = 1e-3
DEFAULT_FLUX_FLOOR: float = 1e-3


def _hz_to_htk_mel(freq_hz: float) -> float:
    return 2595.0 * math.log10(1.0 + (freq_hz / 700.0))


def _htk_mel_to_hz(mel_val: np.ndarray) -> np.ndarray:
    return 700.0 * (np.power(10.0, mel_val / 2595.0) - 1.0)


@dataclass(frozen=True, slots=True)
class MelBandSlices:
    """Índices contíguos dos bins Mel atribuídos a `BASS`, `MID` e `HIGH`."""

    bass: slice
    mid: slice
    high: slice
    center_freqs_hz: tuple[float, ...]

    def as_dict(self) -> dict[BandName, slice]:
        """Retorna mapa banda -> slice no eixo Mel."""
        return {"BASS": self.bass, "MID": self.mid, "HIGH": self.high}


@dataclass(frozen=True, slots=True)
class SpectralFeatures:
    """Séries temporais espectrais frame-a-frame `[T]` alinhadas ao tensor Log-Mel."""

    frames: int
    frame_duration_sec: float
    bass: np.ndarray
    mid: np.ndarray
    high: np.ndarray
    total_energy: np.ndarray
    flux_bass: np.ndarray
    flux_mid: np.ndarray
    flux_high: np.ndarray
    spectral_flux: np.ndarray
    raw_bass: np.ndarray
    raw_mid: np.ndarray
    raw_high: np.ndarray
    raw_flux_bass: np.ndarray
    raw_flux_mid: np.ndarray
    raw_flux_high: np.ndarray
    band_slices: MelBandSlices

    def _window_bounds(self, time_sec: float, window_radius: int) -> tuple[int, int]:
        if window_radius < 0:
            raise ValueError(f"window_radius deve ser >= 0; recebido: {window_radius}")
        if self.frames < 1:
            raise ValueError("SpectralFeatures não possui frames.")

        center = int(round(max(0.0, time_sec) / self.frame_duration_sec))
        center = max(0, min(self.frames - 1, center))
        lo = max(0, center - window_radius)
        hi = min(self.frames, center + window_radius + 1)
        return lo, hi

    def energy_at_time(self, time_sec: float, *, window_radius: int = 1) -> dict[str, float]:
        """Amostra médias normalizadas `{bass, mid, high}` em `[0, 1]` ao redor de `time_sec`."""
        lo, hi = self._window_bounds(time_sec, window_radius)
        return {
            "bass": round(min(1.0, max(0.0, float(self.bass[lo:hi].mean()))), 6),
            "mid": round(min(1.0, max(0.0, float(self.mid[lo:hi].mean()))), 6),
            "high": round(min(1.0, max(0.0, float(self.high[lo:hi].mean()))), 6),
        }

    def dominant_band_at_time(self, time_sec: float, *, window_radius: int = 1) -> BandName:
        """Retorna a banda dominante (`BASS`, `MID` ou `HIGH`) pelo fluxo e energia brutos locais."""
        lo, hi = self._window_bounds(time_sec, window_radius)
        candidates: list[tuple[float, float, int, BandName]] = [
            (
                float(self.raw_flux_bass[lo:hi].max()),
                float(self.raw_bass[lo:hi].mean()),
                2,
                "BASS",
            ),
            (
                float(self.raw_flux_mid[lo:hi].max()),
                float(self.raw_mid[lo:hi].mean()),
                1,
                "MID",
            ),
            (
                float(self.raw_flux_high[lo:hi].max()),
                float(self.raw_high[lo:hi].mean()),
                0,
                "HIGH",
            ),
        ]
        # Em empate exato, prioriza BASS > MID > HIGH (índice de desempate maior)
        best = max(candidates, key=lambda item: (round(item[0], 6), round(item[1], 6), item[2]))
        return best[3]


def compute_mel_band_slices(
    *,
    sample_rate: int = DEFAULT_SAMPLE_RATE,
    n_mels: int = DEFAULT_N_MELS,
    f_min: float = DEFAULT_F_MIN,
    f_max: float | None = DEFAULT_F_MAX,
    bass_max_hz: float = DEFAULT_BASS_MAX_HZ,
    mid_max_hz: float = DEFAULT_MID_MAX_HZ,
) -> MelBandSlices:
    """Calcula partição contígua dos `n_mels` filtros HTK em `BASS`, `MID` e `HIGH`."""
    if sample_rate < 8_000:
        raise ValueError(f"sample_rate deve ser >= 8000 Hz; recebido: {sample_rate}")
    if n_mels < 8:
        raise ValueError(f"n_mels deve ser >= 8; recebido: {n_mels}")
    if f_min < 0.0:
        raise ValueError(f"f_min deve ser >= 0.0; recebido: {f_min}")
    nyquist = sample_rate / 2.0
    effective_f_max = nyquist if f_max is None else float(f_max)
    if effective_f_max <= f_min or effective_f_max > nyquist:
        raise ValueError(
            f"f_max deve estar em (f_min={f_min}, nyquist={nyquist}]; recebido: {effective_f_max}"
        )
    if not (0.0 < bass_max_hz < mid_max_hz < effective_f_max):
        raise ValueError(
            "Limites de banda inválidos: esperado 0 < bass_max_hz < mid_max_hz < f_max; "
            f"recebido: bass_max_hz={bass_max_hz}, mid_max_hz={mid_max_hz}, f_max={effective_f_max}"
        )

    mel_min = _hz_to_htk_mel(f_min)
    mel_max = _hz_to_htk_mel(effective_f_max)
    mel_points = np.linspace(mel_min, mel_max, num=n_mels + 2, dtype=np.float64)
    center_freqs = _htk_mel_to_hz(mel_points[1:-1])

    bass_end = int(np.searchsorted(center_freqs, bass_max_hz, side="left"))
    mid_end = int(np.searchsorted(center_freqs, mid_max_hz, side="left"))

    if bass_end < 1 or mid_end <= bass_end or mid_end >= n_mels:
        raise ValueError(
            f"Configuração Mel ({n_mels} bins, f_max={effective_f_max}) produziu banda vazia: "
            f"bass_end={bass_end}, mid_end={mid_end}"
        )

    return MelBandSlices(
        bass=slice(0, bass_end),
        mid=slice(bass_end, mid_end),
        high=slice(mid_end, n_mels),
        center_freqs_hz=tuple(round(float(freq), 4) for freq in center_freqs),
    )


def _to_2d_log_mel(log_mel: torch.Tensor | np.ndarray, expected_n_mels: int) -> np.ndarray:
    if isinstance(log_mel, torch.Tensor):
        arr = log_mel.detach().to(device="cpu", dtype=torch.float32).numpy()
    else:
        arr = np.asarray(log_mel, dtype=np.float32)

    if arr.ndim == 4 and arr.shape[0] == 1 and arr.shape[1] == 1:
        arr = arr[0, 0]
    elif arr.ndim == 3 and arr.shape[0] == 1:
        arr = arr[0]
    elif arr.ndim != 2:
        raise ValueError(
            f"log_mel deve ter shape [n_mels, T], [1, n_mels, T] ou [1, 1, n_mels, T]; "
            f"recebido: {arr.shape}"
        )

    if int(arr.shape[0]) != expected_n_mels:
        raise ValueError(
            f"Esperado n_mels={expected_n_mels}; recebido: {int(arr.shape[0])}"
        )
    if int(arr.shape[1]) < 1:
        raise ValueError("log_mel deve conter ao menos 1 frame temporal (T >= 1).")
    if not np.isfinite(arr).all():
        raise ValueError("log_mel contém valores não-finitos (NaN/Inf).")

    return np.ascontiguousarray(arr, dtype=np.float32)


def _normalize_energy_series(
    raw: np.ndarray,
    *,
    global_p95: float,
    energy_floor: float,
    min_span_ratio: float = 0.05,
) -> np.ndarray:
    if raw.size == 0 or global_p95 < energy_floor:
        return np.zeros(raw.shape, dtype=np.float32)

    p5 = float(np.percentile(raw, 5))
    p95 = float(np.percentile(raw, 95))
    span = p95 - p5
    min_span = max(energy_floor, min_span_ratio * global_p95)

    # Banda constante ou sustentada com energia ativa (variação < min_span) preserva nível relativo
    if span < min_span and p95 >= min_span:
        norm = np.clip(raw / max(global_p95, energy_floor), 0.0, 1.0)
    else:
        eff_span = max(span, min_span)
        norm = np.clip((raw - p5) / eff_span, 0.0, 1.0)

    return np.ascontiguousarray(norm.astype(np.float32, copy=False))


def _flux_reference(values: np.ndarray, flux_floor: float) -> float:
    if values.size == 0:
        return 0.0
    p99 = float(np.percentile(values, 99))
    if p99 > flux_floor:
        return p99
    peak = float(np.max(values))
    return peak if peak > flux_floor else 0.0


def _normalize_flux_series(
    raw_flux: np.ndarray,
    *,
    global_flux_ref: float,
    flux_floor: float,
    min_ref_ratio: float = 0.05,
) -> np.ndarray:
    if raw_flux.size == 0 or global_flux_ref <= flux_floor:
        return np.zeros(raw_flux.shape, dtype=np.float32)

    band_ref = _flux_reference(raw_flux, flux_floor)
    eff_ref = max(band_ref, flux_floor, min_ref_ratio * global_flux_ref)
    norm = np.clip(raw_flux / eff_ref, 0.0, 1.0)
    return np.ascontiguousarray(norm.astype(np.float32, copy=False))


def extract_spectral_features(
    log_mel: torch.Tensor | np.ndarray,
    *,
    config: AudioDecodeConfig | None = None,
    band_slices: MelBandSlices | None = None,
    bass_max_hz: float = DEFAULT_BASS_MAX_HZ,
    mid_max_hz: float = DEFAULT_MID_MAX_HZ,
    energy_floor: float = DEFAULT_ENERGY_FLOOR,
    flux_floor: float = DEFAULT_FLUX_FLOOR,
) -> SpectralFeatures:
    """Extrai energias `BASS/MID/HIGH` e fluxo espectral positivo em `[0, 1]` por frame."""
    cfg = config or AudioDecodeConfig()
    slices = (
        band_slices
        if band_slices is not None
        else compute_mel_band_slices(
            sample_rate=cfg.sample_rate,
            n_mels=cfg.n_mels,
            f_min=cfg.f_min,
            f_max=cfg.f_max,
            bass_max_hz=bass_max_hz,
            mid_max_hz=mid_max_hz,
        )
    )

    mel_2d = _to_2d_log_mel(log_mel, cfg.n_mels)
    num_frames = int(mel_2d.shape[1])

    raw_bass = mel_2d[slices.bass, :].mean(axis=0, dtype=np.float64)
    raw_mid = mel_2d[slices.mid, :].mean(axis=0, dtype=np.float64)
    raw_high = mel_2d[slices.high, :].mean(axis=0, dtype=np.float64)
    raw_total = (raw_bass + raw_mid + raw_high) / 3.0

    global_p95 = max(
        float(np.percentile(raw_bass, 95)),
        float(np.percentile(raw_mid, 95)),
        float(np.percentile(raw_high, 95)),
    )
    total_p95 = float(np.percentile(raw_total, 95))

    bass = _normalize_energy_series(raw_bass, global_p95=global_p95, energy_floor=energy_floor)
    mid = _normalize_energy_series(raw_mid, global_p95=global_p95, energy_floor=energy_floor)
    high = _normalize_energy_series(raw_high, global_p95=global_p95, energy_floor=energy_floor)
    total_energy = _normalize_energy_series(
        raw_total,
        global_p95=total_p95,
        energy_floor=energy_floor,
    )

    # Fluxo espectral positivo (half-wave rectified 1st-order difference) preservando T exato
    pos_diff = np.zeros_like(mel_2d, dtype=np.float64)
    if num_frames > 1:
        pos_diff[:, 1:] = np.maximum(
            mel_2d[:, 1:].astype(np.float64) - mel_2d[:, :-1].astype(np.float64),
            0.0,
        )

    raw_flux_bass = pos_diff[slices.bass, :].mean(axis=0, dtype=np.float64)
    raw_flux_mid = pos_diff[slices.mid, :].mean(axis=0, dtype=np.float64)
    raw_flux_high = pos_diff[slices.high, :].mean(axis=0, dtype=np.float64)
    raw_flux_total = (raw_flux_bass + raw_flux_mid + raw_flux_high) / 3.0

    global_flux_ref = max(
        _flux_reference(raw_flux_bass, flux_floor),
        _flux_reference(raw_flux_mid, flux_floor),
        _flux_reference(raw_flux_high, flux_floor),
    )

    flux_bass = _normalize_flux_series(
        raw_flux_bass,
        global_flux_ref=global_flux_ref,
        flux_floor=flux_floor,
    )
    flux_mid = _normalize_flux_series(
        raw_flux_mid,
        global_flux_ref=global_flux_ref,
        flux_floor=flux_floor,
    )
    flux_high = _normalize_flux_series(
        raw_flux_high,
        global_flux_ref=global_flux_ref,
        flux_floor=flux_floor,
    )
    spectral_flux = _normalize_flux_series(
        raw_flux_total,
        global_flux_ref=global_flux_ref / 3.0,
        flux_floor=flux_floor,
    )

    return SpectralFeatures(
        frames=num_frames,
        frame_duration_sec=cfg.frame_duration_sec,
        bass=bass,
        mid=mid,
        high=high,
        total_energy=total_energy,
        flux_bass=flux_bass,
        flux_mid=flux_mid,
        flux_high=flux_high,
        spectral_flux=spectral_flux,
        raw_bass=np.ascontiguousarray(raw_bass.astype(np.float32)),
        raw_mid=np.ascontiguousarray(raw_mid.astype(np.float32)),
        raw_high=np.ascontiguousarray(raw_high.astype(np.float32)),
        raw_flux_bass=np.ascontiguousarray(raw_flux_bass.astype(np.float32)),
        raw_flux_mid=np.ascontiguousarray(raw_flux_mid.astype(np.float32)),
        raw_flux_high=np.ascontiguousarray(raw_flux_high.astype(np.float32)),
        band_slices=slices,
    )
