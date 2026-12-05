"""Análise estrutural musical: BPM, compasso, grade de beats e segmentação de seções.

Transforma os picos pós-processados (`DetectedPeak`, `DetectedOnset`) e `SpectralFeatures`
em uma estrutura musical determinística compatível com o contrato `EncounterChart JSON v1`:
  - `bpm ∈ [30.0, 300.0]`
  - `time_signature` (`3/4` ou `4/4`) com suporte a anacruse e quedas ocasionais de beat
  - `beats[]` com `bar >= 1`, `beat_in_bar ∈ [1, beats_per_bar]`, `strength` e `energy.{bass,mid,high}`
  - `sections[]` contínuas de `0.0` até `duration_sec` em `CALM`, `BUILDUP`, `DROP`, `COOLDOWN`
"""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Any, Literal

import numpy as np
import torch

from resonantia_worker.audio.postprocess import (
    DEFAULT_FRAME_DURATION_SEC,
    DetectedOnset,
    DetectedPeak,
    PostProcessResult,
)
from resonantia_worker.audio.spectral import SpectralFeatures

SectionType = Literal["CALM", "BUILDUP", "DROP", "COOLDOWN"]
SECTION_TYPES: tuple[SectionType, ...] = ("CALM", "BUILDUP", "DROP", "COOLDOWN")

MIN_BPM: float = 30.0
MAX_BPM: float = 300.0
DEFAULT_FALLBACK_BPM: float = 120.0


@dataclass(frozen=True, slots=True)
class TimeSignature:
    """Compasso musical inferido (`3/4` ou `4/4`)."""

    beats_per_bar: int
    beat_unit: int = 4

    def __post_init__(self) -> None:
        if not (1 <= self.beats_per_bar <= 16):
            raise ValueError(
                f"beats_per_bar deve estar em [1, 16]; recebido: {self.beats_per_bar}"
            )
        if self.beat_unit not in (2, 4, 8, 16):
            raise ValueError(
                f"beat_unit deve ser 2, 4, 8 ou 16; recebido: {self.beat_unit}"
            )

    def to_dict(self) -> dict[str, int]:
        """Serializa compasso no formato oficial do `EncounterChart JSON v1`."""
        return {
            "beats_per_bar": self.beats_per_bar,
            "beat_unit": self.beat_unit,
        }


@dataclass(frozen=True, slots=True)
class BeatEnergy:
    """Energias espectrais normalizadas `[0, 1]` amostradas na batida."""

    bass: float
    mid: float
    high: float

    def to_dict(self) -> dict[str, float]:
        """Serializa energias por banda no formato oficial."""
        return {
            "bass": self.bass,
            "mid": self.mid,
            "high": self.high,
        }


@dataclass(frozen=True, slots=True)
class StructuredBeat:
    """Batida indexada musicalmente (`bar`, `beat_in_bar`) com energia espectral."""

    time_sec: float
    bar: int
    beat_in_bar: int
    strength: float
    energy: BeatEnergy

    def to_dict(self) -> dict[str, Any]:
        """Serializa beat no formato oficial do `EncounterChart JSON v1`."""
        return {
            "time_sec": self.time_sec,
            "bar": self.bar,
            "beat_in_bar": self.beat_in_bar,
            "strength": self.strength,
            "energy": self.energy.to_dict(),
        }


@dataclass(frozen=True, slots=True)
class MusicSection:
    """Seção estrutural contínua da faixa (`CALM`, `BUILDUP`, `DROP`, `COOLDOWN`)."""

    id: str
    type: SectionType
    start_sec: float
    end_sec: float
    intensity: float

    def to_dict(self) -> dict[str, Any]:
        """Serializa seção no formato oficial do `EncounterChart JSON v1`."""
        return {
            "id": self.id,
            "type": self.type,
            "start_sec": self.start_sec,
            "end_sec": self.end_sec,
            "intensity": self.intensity,
        }


@dataclass(frozen=True, slots=True)
class MusicalStructure:
    """Estrutura musical completa extraída pelo `/worker` para sintetizar o `EncounterChart`."""

    duration_sec: float
    bpm: float
    time_signature: TimeSignature
    beats: tuple[StructuredBeat, ...]
    onsets: tuple[DetectedOnset, ...]
    sections: tuple[MusicSection, ...]
    used_beat_fallback: bool


def _to_1d_optional(values: np.ndarray | torch.Tensor | None) -> np.ndarray | None:
    if values is None:
        return None
    if isinstance(values, torch.Tensor):
        arr = values.detach().to(device="cpu", dtype=torch.float32).numpy()
    else:
        arr = np.asarray(values, dtype=np.float32)
    if arr.ndim != 1:
        raise ValueError(f"Curva de probabilidade deve ser 1D [T]; shape recebido: {arr.shape}")
    if arr.size == 0:
        return np.empty((0,), dtype=np.float32)
    if not np.isfinite(arr).all():
        arr = np.nan_to_num(arr, nan=0.0, posinf=1.0, neginf=0.0)
    return np.ascontiguousarray(arr, dtype=np.float32)


def _estimate_bpm_from_autocorr(
    beat_probs: np.ndarray,
    *,
    frame_duration_sec: float,
    min_bpm: float = 60.0,
    max_bpm: float = 200.0,
) -> float | None:
    """Fallback de estimativa de BPM via autocorrelação normalizada da curva `beat_prob`."""
    lag_min = max(1, int(round((60.0 / max_bpm) / frame_duration_sec)))
    lag_max = int(round((60.0 / min_bpm) / frame_duration_sec))
    if beat_probs.size <= lag_max + 2 or lag_max <= lag_min:
        return None

    centered = beat_probs.astype(np.float64) - float(np.mean(beat_probs))
    energy = float(np.dot(centered, centered))
    if energy <= 1e-6:
        return None

    best_lag = lag_min
    best_corr = -1.0
    for lag in range(lag_min, lag_max + 1):
        corr = float(np.dot(centered[:-lag], centered[lag:])) / energy
        if corr > best_corr:
            best_corr = corr
            best_lag = lag

    if best_corr < 0.25:
        return None
    bpm = 60.0 / (float(best_lag) * frame_duration_sec)
    return round(min(MAX_BPM, max(MIN_BPM, bpm)), 2)


def estimate_bpm(
    beat_peaks: tuple[DetectedPeak, ...],
    *,
    beat_probs: np.ndarray | torch.Tensor | None = None,
    frame_duration_sec: float = DEFAULT_FRAME_DURATION_SEC,
    default_bpm: float = DEFAULT_FALLBACK_BPM,
) -> float:
    """Estima BPM robusto em `[30.0, 300.0]` resistente a beats perdidos e duplicados."""
    if not math.isfinite(frame_duration_sec) or frame_duration_sec <= 0.0:
        raise ValueError(f"frame_duration_sec deve ser > 0; recebido: {frame_duration_sec}")
    if not (MIN_BPM <= default_bpm <= MAX_BPM):
        raise ValueError(
            f"default_bpm deve estar em [{MIN_BPM}, {MAX_BPM}]; recebido: {default_bpm}"
        )

    probs_arr = _to_1d_optional(beat_probs)

    if len(beat_peaks) >= 2:
        min_ibi = 60.0 / MAX_BPM
        max_ibi = 60.0 / MIN_BPM
        raw_ibis = [
            b2.time_sec - b1.time_sec
            for b1, b2 in zip(beat_peaks[:-1], beat_peaks[1:], strict=True)
        ]
        valid_ibis = np.asarray(
            [ibi for ibi in raw_ibis if min_ibi <= ibi <= max_ibi],
            dtype=np.float64,
        )
        if valid_ibis.size > 0:
            med_ibi = float(np.median(valid_ibis))
            inliers = valid_ibis[np.abs(valid_ibis - med_ibi) <= 0.20 * med_ibi]
            chosen_ibi = float(np.mean(inliers)) if inliers.size > 0 else med_ibi
            if chosen_ibi > 0.0:
                bpm = 60.0 / chosen_ibi
                return round(min(MAX_BPM, max(MIN_BPM, bpm)), 2)

    if probs_arr is not None:
        autocorr_bpm = _estimate_bpm_from_autocorr(
            probs_arr,
            frame_duration_sec=frame_duration_sec,
        )
        if autocorr_bpm is not None:
            return autocorr_bpm

    return round(default_bpm, 2)


def _compute_beat_grid_indices(
    beat_peaks: tuple[DetectedPeak, ...],
    beat_period: float,
) -> list[int]:
    """Atribui índices inteiros na grade de beats tolerando rubato e saltos isolados."""
    if not beat_peaks:
        return []
    indices = [0]
    for prev_beat, curr_beat in zip(beat_peaks[:-1], beat_peaks[1:], strict=True):
        step = max(1, int(round((curr_beat.time_sec - prev_beat.time_sec) / beat_period)))
        indices.append(indices[-1] + step)
    return indices


def estimate_time_signature(
    beat_peaks: tuple[DetectedPeak, ...],
    downbeat_peaks: tuple[DetectedPeak, ...],
    *,
    downbeat_probs: np.ndarray | torch.Tensor | None = None,
    bpm: float = DEFAULT_FALLBACK_BPM,
    frame_duration_sec: float = DEFAULT_FRAME_DURATION_SEC,
) -> tuple[TimeSignature, int]:
    """Infere compasso (`3/4` vs `4/4`) e fase inicial do downbeat (`0..beats_per_bar-1`)."""
    probs_arr = _to_1d_optional(downbeat_probs)
    if len(beat_peaks) < 3:
        return TimeSignature(beats_per_bar=4, beat_unit=4), 0

    beat_period = 60.0 / min(MAX_BPM, max(MIN_BPM, bpm))
    match_tol_sec = min(0.15, 0.35 * beat_period)
    radius_frames = max(1, int(round(0.045 / frame_duration_sec)))

    db_scores: list[float] = []
    for beat in beat_peaks:
        score = 0.0
        if probs_arr is not None and probs_arr.size > 0:
            center = int(round(max(0.0, beat.time_sec) / frame_duration_sec))
            center = max(0, min(probs_arr.size - 1, center))
            lo = max(0, center - radius_frames)
            hi = min(probs_arr.size, center + radius_frames + 1)
            score = max(score, float(probs_arr[lo:hi].max()))

        for db in downbeat_peaks:
            if abs(db.time_sec - beat.time_sec) <= match_tol_sec:
                score = max(score, db.strength)

        db_scores.append(score)

    grid_indices = _compute_beat_grid_indices(beat_peaks, beat_period)

    best_by_meter: dict[int, tuple[float, int]] = {}
    for meter in (3, 4):
        best_score = -1.0
        best_phase = 0
        for phase in range(meter):
            on_vals = [
                db_scores[i]
                for i, g_idx in enumerate(grid_indices)
                if (g_idx % meter) == phase
            ]
            off_vals = [
                db_scores[i]
                for i, g_idx in enumerate(grid_indices)
                if (g_idx % meter) != phase
            ]
            if not on_vals or not off_vals:
                continue
            contrast = float(np.mean(on_vals)) - float(np.mean(off_vals))
            if contrast > best_score + 1e-9:
                best_score = contrast
                best_phase = phase
        best_by_meter[meter] = (best_score, best_phase)

    score_3, phase_3 = best_by_meter[3]
    score_4, phase_4 = best_by_meter[4]

    # Adota 3/4 apenas quando superar 4/4 com margem clara de contraste periódico
    if score_3 >= 0.12 and score_3 > score_4 + 0.05:
        return TimeSignature(beats_per_bar=3, beat_unit=4), phase_3
    if score_4 >= 0.08:
        return TimeSignature(beats_per_bar=4, beat_unit=4), phase_4
    return TimeSignature(beats_per_bar=4, beat_unit=4), 0


def _sample_beat_energy(spectral: SpectralFeatures, time_sec: float) -> BeatEnergy:
    raw = spectral.energy_at_time(time_sec, window_radius=1)
    return BeatEnergy(
        bass=raw["bass"],
        mid=raw["mid"],
        high=raw["high"],
    )


def build_structured_beats(
    beat_peaks: tuple[DetectedPeak, ...],
    spectral: SpectralFeatures,
    *,
    duration_sec: float,
    bpm: float,
    time_signature: TimeSignature,
    downbeat_phase: int = 0,
) -> tuple[tuple[StructuredBeat, ...], bool]:
    """Indexa beats em `bar`/`beat_in_bar` com fallback determinístico para áudio sem percussão."""
    if not math.isfinite(duration_sec) or duration_sec <= 0.0:
        raise ValueError(f"duration_sec deve ser > 0; recebido: {duration_sec}")

    meter = time_signature.beats_per_bar
    phase = downbeat_phase % meter
    offset = (meter - phase) % meter
    beat_period = 60.0 / min(MAX_BPM, max(MIN_BPM, bpm))

    valid_peaks = tuple(peak for peak in beat_peaks if 0.0 <= peak.time_sec < duration_sec)
    min_expected_beats = 2 if duration_sec < 4.0 else max(2, int(duration_sec / 4.0))

    if len(valid_peaks) < min_expected_beats:
        fallback_beats: list[StructuredBeat] = []
        idx = 0
        while True:
            t_sec = round(idx * beat_period, 4)
            if t_sec >= duration_sec - 1e-4 and fallback_beats:
                break
            if t_sec >= duration_sec:
                t_sec = 0.0
            effective = idx + offset
            bar = 1 + (effective // meter)
            beat_in_bar = 1 + (effective % meter)
            if beat_in_bar == 1:
                strength = 1.0
            elif meter == 4 and beat_in_bar == 3:
                strength = 0.75
            else:
                strength = 0.65
            fallback_beats.append(
                StructuredBeat(
                    time_sec=t_sec,
                    bar=bar,
                    beat_in_bar=beat_in_bar,
                    strength=strength,
                    energy=_sample_beat_energy(spectral, t_sec),
                )
            )
            idx += 1
            if idx * beat_period >= duration_sec:
                break
        return tuple(fallback_beats), True

    grid_indices = _compute_beat_grid_indices(valid_peaks, beat_period)
    structured: list[StructuredBeat] = []
    for peak, g_idx in zip(valid_peaks, grid_indices, strict=True):
        effective = g_idx + offset
        bar = 1 + (effective // meter)
        beat_in_bar = 1 + (effective % meter)
        structured.append(
            StructuredBeat(
                time_sec=peak.time_sec,
                bar=bar,
                beat_in_bar=beat_in_bar,
                strength=peak.strength,
                energy=_sample_beat_energy(spectral, peak.time_sec),
            )
        )
    return tuple(structured), False


def _block_activity_stats(
    activity_curve: np.ndarray,
    frame_duration_sec: float,
    start_sec: float,
    end_sec: float,
) -> tuple[float, float]:
    n_frames = activity_curve.size
    if n_frames == 0:
        return 0.0, 0.0

    lo = max(0, min(n_frames - 1, int(round(start_sec / frame_duration_sec))))
    hi = max(lo + 1, min(n_frames, int(round(end_sec / frame_duration_sec))))
    segment = activity_curve[lo:hi]
    mean_energy = float(segment.mean())
    if segment.size < 4:
        return mean_energy, 0.0

    mid = segment.size // 2
    slope = float(segment[mid:].mean()) - float(segment[:mid].mean())
    return mean_energy, slope


def _build_section_boundaries(
    beats: tuple[StructuredBeat, ...],
    *,
    duration_sec: float,
    time_signature: TimeSignature,
) -> list[tuple[float, float]]:
    total_end = round(duration_sec, 4)
    if duration_sec < 4.0:
        return [(0.0, total_end)]

    if duration_sec < 8.0:
        downbeats = [b.time_sec for b in beats if b.beat_in_bar == 1 and 1.5 <= b.time_sec <= duration_sec - 1.5]
        split = round(downbeats[0], 4) if downbeats else round(duration_sec / 2.0, 4)
        if 0.0 < split < total_end:
            return [(0.0, split), (split, total_end)]
        return [(0.0, total_end)]

    max_bar = max((b.bar for b in beats), default=1)
    if max_bar <= 6:
        bars_per_block = 1
    elif max_bar <= 16:
        bars_per_block = 2
    elif max_bar <= 48:
        bars_per_block = 4
    else:
        bars_per_block = 8

    # Seleciona os inícios de bloco alinhados ao primeiro beat de cada bloco de compassos
    seen_block_starts: dict[int, float] = {}
    for beat in beats:
        block_idx = (beat.bar - 1) // bars_per_block
        if block_idx not in seen_block_starts:
            seen_block_starts[block_idx] = beat.time_sec

    raw_cuts = [0.0]
    for block_idx in sorted(seen_block_starts):
        if block_idx == 0:
            continue
        t_cut = round(seen_block_starts[block_idx], 4)
        if t_cut > raw_cuts[-1] + 0.5:
            raw_cuts.append(t_cut)

    min_tail_sec = min(2.0, duration_sec * 0.20)
    while len(raw_cuts) > 1 and (total_end - raw_cuts[-1]) < min_tail_sec:
        raw_cuts.pop()

    if len(raw_cuts) == 1:
        # Caso degenerado sem múltiplos blocos de compassos: divide em 4 blocos uniformes
        num_chunks = 4 if duration_sec >= 12.0 else 2
        step = duration_sec / float(num_chunks)
        raw_cuts = [round(i * step, 4) for i in range(num_chunks)]

    boundaries: list[tuple[float, float]] = []
    for i, start_sec in enumerate(raw_cuts):
        end_sec = raw_cuts[i + 1] if i + 1 < len(raw_cuts) else total_end
        if end_sec > start_sec:
            boundaries.append((start_sec, end_sec))

    if not boundaries:
        return [(0.0, total_end)]
    return boundaries


def segment_sections(
    beats: tuple[StructuredBeat, ...],
    spectral: SpectralFeatures,
    *,
    duration_sec: float,
    time_signature: TimeSignature,
) -> tuple[MusicSection, ...]:
    """Segmenta `[0.0, duration_sec]` continuamente em `CALM`, `BUILDUP`, `DROP` e `COOLDOWN`."""
    if not math.isfinite(duration_sec) or duration_sec <= 0.0:
        raise ValueError(f"duration_sec deve ser > 0; recebido: {duration_sec}")

    activity_curve = (
        0.55 * spectral.total_energy.astype(np.float64)
        + 0.30 * spectral.bass.astype(np.float64)
        + 0.15 * spectral.spectral_flux.astype(np.float64)
    )
    boundaries = _build_section_boundaries(
        beats,
        duration_sec=duration_sec,
        time_signature=time_signature,
    )

    block_stats = [
        _block_activity_stats(activity_curve, spectral.frame_duration_sec, start, end)
        for start, end in boundaries
    ]
    energies = [stat[0] for stat in block_stats]
    slopes = [stat[1] for stat in block_stats]

    e_min = min(energies)
    e_max = max(energies)
    dyn_range = e_max - e_min

    block_types: list[SectionType] = []
    if e_max < 0.08 or dyn_range < 0.08:
        # Áudio silencioso ou praticamente plano: evita criar DROP artificial sem contraste
        flat_type: SectionType = "CALM" if e_max < 0.45 else "BUILDUP"
        block_types = [flat_type] * len(boundaries)
    else:
        rel_energies = [(val - e_min) / dyn_range for val in energies]
        peak_idx = int(np.argmax(energies))
        allow_drop = dyn_range >= 0.12 and e_max >= 0.25
        is_drop = [
            allow_drop and ((rel >= 0.72 and val >= 0.25) or (i == peak_idx and val >= 0.25))
            for i, (rel, val) in enumerate(zip(rel_energies, energies, strict=True))
        ]

        seen_drop = False
        for i, (rel, val, slope) in enumerate(
            zip(rel_energies, energies, slopes, strict=True)
        ):
            if is_drop[i]:
                block_types.append("DROP")
                seen_drop = True
                continue

            next_is_drop = (i + 1 < len(boundaries)) and is_drop[i + 1]
            if rel < 0.35:
                if seen_drop:
                    block_types.append("COOLDOWN")
                elif next_is_drop and (rel >= 0.25 or slope > 0.06):
                    block_types.append("BUILDUP")
                else:
                    block_types.append("CALM")
            else:
                if next_is_drop or not seen_drop:
                    block_types.append("BUILDUP")
                elif val <= energies[i - 1] + 0.03:
                    block_types.append("COOLDOWN")
                else:
                    block_types.append("BUILDUP")

    # Funde blocos adjacentes de mesmo tipo com média ponderada pela duração
    merged: list[tuple[SectionType, float, float, float]] = []
    for sec_type, (start, end), energy in zip(block_types, boundaries, energies, strict=True):
        dur = end - start
        clamped_energy = min(1.0, max(0.0, energy))
        if not merged or merged[-1][0] != sec_type:
            merged.append((sec_type, start, end, clamped_energy))
        else:
            prev_type, prev_start, prev_end, prev_energy = merged[-1]
            prev_dur = prev_end - prev_start
            weighted = ((prev_energy * prev_dur) + (clamped_energy * dur)) / (prev_dur + dur)
            merged[-1] = (prev_type, prev_start, end, weighted)

    total_end = round(duration_sec, 4)
    sections: list[MusicSection] = []
    for idx, (sec_type, start, end, intensity) in enumerate(merged):
        start_val = 0.0 if idx == 0 else sections[-1].end_sec
        end_val = total_end if idx == len(merged) - 1 else round(end, 4)
        if end_val <= start_val:
            continue
        sections.append(
            MusicSection(
                id=f"sec-{len(sections) + 1:02d}",
                type=sec_type,
                start_sec=start_val,
                end_sec=end_val,
                intensity=round(min(1.0, max(0.0, intensity)), 4),
            )
        )

    if not sections:
        return (
            MusicSection(
                id="sec-01",
                type="CALM",
                start_sec=0.0,
                end_sec=total_end,
                intensity=round(min(1.0, max(0.0, e_max)), 4),
            ),
        )

    # Garante fechamento exato do último segmento em duration_sec
    last = sections[-1]
    if last.end_sec != total_end:
        sections[-1] = MusicSection(
            id=last.id,
            type=last.type,
            start_sec=last.start_sec,
            end_sec=total_end,
            intensity=last.intensity,
        )

    return tuple(sections)


def analyze_musical_structure(
    postprocess: PostProcessResult,
    spectral: SpectralFeatures,
    *,
    duration_sec: float,
    beat_probs: np.ndarray | torch.Tensor | None = None,
    downbeat_probs: np.ndarray | torch.Tensor | None = None,
    default_bpm: float = DEFAULT_FALLBACK_BPM,
) -> MusicalStructure:
    """Orquestra BPM, compasso, grade de beats com energia e seções contínuas da faixa."""
    if not math.isfinite(duration_sec) or duration_sec <= 0.0:
        raise ValueError(f"duration_sec deve ser > 0; recebido: {duration_sec}")

    bpm = estimate_bpm(
        postprocess.beats,
        beat_probs=beat_probs,
        frame_duration_sec=spectral.frame_duration_sec,
        default_bpm=default_bpm,
    )
    time_signature, downbeat_phase = estimate_time_signature(
        postprocess.beats,
        postprocess.downbeats,
        downbeat_probs=downbeat_probs,
        bpm=bpm,
        frame_duration_sec=spectral.frame_duration_sec,
    )
    beats, used_fallback = build_structured_beats(
        postprocess.beats,
        spectral,
        duration_sec=duration_sec,
        bpm=bpm,
        time_signature=time_signature,
        downbeat_phase=downbeat_phase,
    )
    sections = segment_sections(
        beats,
        spectral,
        duration_sec=duration_sec,
        time_signature=time_signature,
    )

    clamped_onsets = tuple(
        onset
        for onset in postprocess.onsets
        if 0.0 <= onset.time_sec <= round(duration_sec, 4)
    )

    return MusicalStructure(
        duration_sec=round(duration_sec, 4),
        bpm=bpm,
        time_signature=time_signature,
        beats=beats,
        onsets=clamped_onsets,
        sections=sections,
        used_beat_fallback=used_fallback,
    )
