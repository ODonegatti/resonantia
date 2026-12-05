"""Sintetizador determinístico de `EncounterChart JSON v1` no `/worker`.

Transforma `MusicalStructure` + metadados da faixa em coreografia de combate rítmico
100% determinística semeada por `seed_from_sha256(sha256)`, respeitando:
  - Hard cap estrito das 3 entidades do MVP: `SHARD`, `PRISMA`, `SERAPH_ROSACEA`;
  - Paleta de Vitral (`BASS`, `MID`, `HIGH`);
  - Invariantes temporais (`telegraph_sec <= time_sec`, seções contínuas, ordenação);
  - Validação imediata contra `encounter-chart.v1.schema.json`.
"""

from __future__ import annotations

import math
import random
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any, Literal

from resonantia_worker.audio.postprocess import DetectedOnset
from resonantia_worker.audio.spectral import BandName
from resonantia_worker.audio.structure import (
    MusicalStructure,
    MusicSection,
    StructuredBeat,
)
from resonantia_worker.chart.validator import validate_encounter_chart
from resonantia_worker.model.runtime import DEFAULT_SAMPLE_RATE, seed_from_sha256

EventType = Literal["SPAWN_ENEMY", "ENEMY_ATTACK", "ARENA_PULSE", "BOSS_PHASE"]
EnemyType = Literal["SHARD", "PRISMA", "SERAPH_ROSACEA"]

SCHEMA_VERSION: str = "1.0"
DEFAULT_MODEL_VERSION: str = "resonantia_tcn_v1"

_EVENT_TYPE_PRIORITY: dict[EventType, int] = {
    "BOSS_PHASE": 0,
    "ARENA_PULSE": 1,
    "SPAWN_ENEMY": 2,
    "ENEMY_ATTACK": 3,
}


@dataclass(frozen=True, slots=True)
class TrackMetadataInput:
    """Metadados da faixa utilizados na construção do bloco `track` do chart."""

    sha256: str
    title: str = "Untitled Track"
    artist: str = "Unknown Artist"
    sample_rate_hz: int = DEFAULT_SAMPLE_RATE


@dataclass(frozen=True, slots=True)
class ChartGeneratorConfig:
    """Parâmetros determinísticos de densidade e telemetria por seção."""

    calm_spawn_cooldown_beats: float = 2.0
    buildup_onset_cooldown_beats: float = 0.75
    drop_escort_cooldown_beats: float = 1.25
    cooldown_onset_cooldown_beats: float = 2.0
    max_events_per_second: float = 6.0


def _sanitize_text(value: str, fallback: str, *, max_length: int) -> str:
    cleaned = " ".join(value.strip().split())
    if not cleaned:
        return fallback
    return cleaned[:max_length]


def _format_generated_at(generated_at: datetime | str | None) -> str:
    if generated_at is None:
        dt = datetime.now(timezone.utc).replace(microsecond=0)
    elif isinstance(generated_at, str):
        parsed = datetime.fromisoformat(generated_at.replace("Z", "+00:00"))
        dt = (
            parsed.replace(tzinfo=timezone.utc)
            if parsed.tzinfo is None
            else parsed.astimezone(timezone.utc)
        ).replace(microsecond=0)
    else:
        dt = (
            generated_at.replace(tzinfo=timezone.utc)
            if generated_at.tzinfo is None
            else generated_at.astimezone(timezone.utc)
        ).replace(microsecond=0)
    return dt.isoformat().replace("+00:00", "Z")


def _safe_angle_deg(angle: float) -> float:
    rounded = round(angle % 360.0, 2)
    return 0.0 if rounded >= 360.0 else rounded


def _safe_unit(value: float) -> float:
    return round(min(1.0, max(0.0, float(value))), 4)


def _safe_telegraph(target_sec: float, event_time_sec: float) -> float:
    bounded = min(10.0, max(0.0, target_sec), max(0.0, event_time_sec))
    return round(bounded, 4)


def _dominant_beat_band(beat: StructuredBeat) -> BandName:
    scores: tuple[tuple[float, int, BandName], ...] = (
        (beat.energy.bass, 2, "BASS"),
        (beat.energy.mid, 1, "MID"),
        (beat.energy.high, 0, "HIGH"),
    )
    return max(scores, key=lambda item: (item[0], item[1]))[2]


def _section_for_time(sections: tuple[MusicSection, ...], time_sec: float) -> MusicSection:
    for idx, section in enumerate(sections):
        if idx == len(sections) - 1:
            if section.start_sec <= time_sec <= section.end_sec:
                return section
        elif section.start_sec <= time_sec < section.end_sec:
            return section
    return sections[-1]


def _make_event_dict(
    *,
    time_sec: float,
    telegraph_sec: float,
    event_type: EventType,
    enemy_type: EnemyType | None,
    angle_deg: float,
    radius_norm: float,
    band: BandName,
    intensity: float,
) -> dict[str, Any]:
    return {
        "time_sec": round(max(0.0, time_sec), 4),
        "telegraph_sec": _safe_telegraph(telegraph_sec, time_sec),
        "type": event_type,
        "enemy_type": enemy_type,
        "angle_deg": _safe_angle_deg(angle_deg),
        "radius_norm": _safe_unit(radius_norm),
        "band": band,
        "intensity": _safe_unit(intensity),
    }


def _synthesize_events(
    structure: MusicalStructure,
    *,
    rng: random.Random,
    config: ChartGeneratorConfig,
) -> list[dict[str, Any]]:
    duration_sec = structure.duration_sec
    beat_period = 60.0 / structure.bpm
    raw_events: list[dict[str, Any]] = []

    # Rastreia seções DROP já iniciadas para disparar BOSS_PHASE na abertura de cada clímax
    drop_sections_opened: set[str] = set()
    last_spawn_or_attack_time: float = -10.0
    buildup_toggle = 0

    # 1. Eventos orientados por batida (ARENA_PULSE, BOSS_PHASE e ataques radiais do Boss)
    for beat in structure.beats:
        section = _section_for_time(structure.sections, beat.time_sec)
        beat_band = _dominant_beat_band(beat)

        if section.type == "DROP" and section.id not in drop_sections_opened:
            drop_sections_opened.add(section.id)
            raw_events.append(
                _make_event_dict(
                    time_sec=beat.time_sec,
                    telegraph_sec=2.0 * beat_period,
                    event_type="BOSS_PHASE",
                    enemy_type="SERAPH_ROSACEA",
                    angle_deg=rng.uniform(0.0, 360.0),
                    radius_norm=rng.uniform(0.20, 0.35),
                    band="BASS",
                    intensity=max(0.75, section.intensity, beat.strength),
                )
            )
            continue

        if section.type in ("CALM", "BUILDUP", "COOLDOWN") and beat.beat_in_bar == 1:
            raw_events.append(
                _make_event_dict(
                    time_sec=beat.time_sec,
                    telegraph_sec=beat_period,
                    event_type="ARENA_PULSE",
                    enemy_type=None,
                    angle_deg=0.0,
                    radius_norm=rng.uniform(0.80, 0.92),
                    band="BASS" if section.type == "CALM" else beat_band,
                    intensity=max(0.30, 0.70 * beat.strength + 0.30 * section.intensity),
                )
            )

        if section.type == "CALM":
            min_gap = config.calm_spawn_cooldown_beats * beat_period
            if (
                beat.beat_in_bar == 1
                and beat.bar % 2 == 1
                and (beat.time_sec - last_spawn_or_attack_time) >= min_gap
            ):
                last_spawn_or_attack_time = beat.time_sec
                raw_events.append(
                    _make_event_dict(
                        time_sec=beat.time_sec,
                        telegraph_sec=beat_period,
                        event_type="SPAWN_ENEMY",
                        enemy_type="SHARD",
                        angle_deg=rng.uniform(0.0, 360.0),
                        radius_norm=rng.uniform(0.80, 0.92),
                        band="BASS",
                        intensity=max(0.35, min(0.75, beat.strength)),
                    )
                )

        elif section.type == "DROP":
            strong_beat = beat.beat_in_bar in (1, 3) or beat.strength >= 0.72
            if strong_beat:
                raw_events.append(
                    _make_event_dict(
                        time_sec=beat.time_sec,
                        telegraph_sec=beat_period,
                        event_type="ENEMY_ATTACK",
                        enemy_type="SERAPH_ROSACEA",
                        angle_deg=rng.uniform(0.0, 360.0),
                        radius_norm=rng.uniform(0.55, 0.85),
                        band=beat_band,
                        intensity=max(0.70, 0.60 * beat.strength + 0.40 * section.intensity),
                    )
                )

    # Garante abertura de BOSS_PHASE caso algum DROP não contenha beats em seu intervalo
    for section in structure.sections:
        if section.type == "DROP" and section.id not in drop_sections_opened:
            drop_sections_opened.add(section.id)
            t_open = min(duration_sec, section.start_sec)
            raw_events.append(
                _make_event_dict(
                    time_sec=t_open,
                    telegraph_sec=2.0 * beat_period,
                    event_type="BOSS_PHASE",
                    enemy_type="SERAPH_ROSACEA",
                    angle_deg=rng.uniform(0.0, 360.0),
                    radius_norm=0.25,
                    band="BASS",
                    intensity=max(0.75, section.intensity),
                )
            )

    # 2. Eventos orientados por onsets híbridos (SHARD e PRISMA)
    last_onset_event_time = -10.0
    for onset in structure.onsets:
        if onset.time_sec > duration_sec:
            continue
        section = _section_for_time(structure.sections, onset.time_sec)
        sec_dur = max(1e-3, section.end_sec - section.start_sec)
        progress = (onset.time_sec - section.start_sec) / sec_dur

        if section.type == "CALM":
            continue

        if section.type == "BUILDUP":
            cooldown = config.buildup_onset_cooldown_beats * beat_period * (1.15 - 0.35 * progress)
            if (onset.time_sec - last_onset_event_time) < max(0.20, cooldown):
                continue
            last_onset_event_time = onset.time_sec
            enemy = _enemy_for_onset(onset, toggle=buildup_toggle)
            buildup_toggle += 1
            evt_type: EventType = "SPAWN_ENEMY" if (buildup_toggle % 2 == 1) else "ENEMY_ATTACK"
            raw_events.append(
                _make_event_dict(
                    time_sec=onset.time_sec,
                    telegraph_sec=0.85 * beat_period,
                    event_type=evt_type,
                    enemy_type=enemy,
                    angle_deg=rng.uniform(0.0, 360.0),
                    radius_norm=rng.uniform(0.65, 0.90) if evt_type == "SPAWN_ENEMY" else rng.uniform(0.50, 0.80),
                    band=onset.band,
                    intensity=max(0.45, 0.65 * onset.strength + 0.35 * section.intensity),
                )
            )

        elif section.type == "DROP":
            cooldown = config.drop_escort_cooldown_beats * beat_period
            if onset.strength < 0.35 or (onset.time_sec - last_onset_event_time) < max(0.25, cooldown):
                continue
            last_onset_event_time = onset.time_sec
            enemy = _enemy_for_onset(onset, toggle=buildup_toggle)
            buildup_toggle += 1
            evt_type = "SPAWN_ENEMY" if (buildup_toggle % 3 == 0) else "ENEMY_ATTACK"
            raw_events.append(
                _make_event_dict(
                    time_sec=onset.time_sec,
                    telegraph_sec=0.75 * beat_period,
                    event_type=evt_type,
                    enemy_type=enemy,
                    angle_deg=rng.uniform(0.0, 360.0),
                    radius_norm=rng.uniform(0.65, 0.90),
                    band=onset.band,
                    intensity=max(0.65, 0.60 * onset.strength + 0.40 * section.intensity),
                )
            )

        elif section.type == "COOLDOWN":
            cooldown = config.cooldown_onset_cooldown_beats * beat_period
            if onset.strength < 0.40 or (onset.time_sec - last_onset_event_time) < max(0.35, cooldown):
                continue
            last_onset_event_time = onset.time_sec
            enemy = "SHARD" if onset.band == "BASS" else "PRISMA"
            raw_events.append(
                _make_event_dict(
                    time_sec=onset.time_sec,
                    telegraph_sec=beat_period,
                    event_type="SPAWN_ENEMY",
                    enemy_type=enemy,
                    angle_deg=rng.uniform(0.0, 360.0),
                    radius_norm=rng.uniform(0.75, 0.90),
                    band=onset.band,
                    intensity=max(0.35, min(0.70, onset.strength)),
                )
            )

    # Garante pelo menos 1 ARENA_PULSE se faixa curta sem downbeat não gerou eventos
    if not raw_events and structure.beats:
        first_beat = structure.beats[0]
        raw_events.append(
            _make_event_dict(
                time_sec=first_beat.time_sec,
                telegraph_sec=beat_period,
                event_type="ARENA_PULSE",
                enemy_type=None,
                angle_deg=0.0,
                radius_norm=0.85,
                band="BASS",
                intensity=max(0.35, first_beat.strength),
            )
        )

    # Ordena deterministicamente antes de aplicar teto global e atribuir IDs sequenciais
    raw_events.sort(
        key=lambda evt: (
            evt["time_sec"],
            _EVENT_TYPE_PRIORITY[evt["type"]],
            evt["angle_deg"],
            evt["band"],
        )
    )

    max_events = max(4, int(math.ceil(duration_sec * config.max_events_per_second)))
    if len(raw_events) > max_events:
        # Preserva obrigatoriamente BOSS_PHASE e ARENA_PULSE; filtra excedente por maior intensidade
        must_keep = [e for e in raw_events if e["type"] in ("BOSS_PHASE", "ARENA_PULSE")]
        optional = [e for e in raw_events if e["type"] not in ("BOSS_PHASE", "ARENA_PULSE")]
        remaining_slots = max(0, max_events - len(must_keep))
        optional.sort(key=lambda evt: (-evt["intensity"], evt["time_sec"]))
        raw_events = must_keep + optional[:remaining_slots]
        raw_events.sort(
            key=lambda evt: (
                evt["time_sec"],
                _EVENT_TYPE_PRIORITY[evt["type"]],
                evt["angle_deg"],
                evt["band"],
            )
        )

    pad_width = 4 if len(raw_events) >= 1000 else 3
    final_events: list[dict[str, Any]] = []
    for idx, evt in enumerate(raw_events, start=1):
        ordered_evt = {
            "id": f"evt-{idx:0{pad_width}d}",
            "time_sec": evt["time_sec"],
            "telegraph_sec": evt["telegraph_sec"],
            "type": evt["type"],
            "enemy_type": evt["enemy_type"],
            "angle_deg": evt["angle_deg"],
            "radius_norm": evt["radius_norm"],
            "band": evt["band"],
            "intensity": evt["intensity"],
        }
        final_events.append(ordered_evt)

    return final_events


def _enemy_for_onset(onset: DetectedOnset, *, toggle: int) -> EnemyType:
    if onset.band == "BASS":
        return "SHARD"
    if onset.band in ("MID", "HIGH"):
        return "PRISMA" if (toggle % 4 != 3) else "SHARD"
    return "PRISMA"


def generate_encounter_chart(
    structure: MusicalStructure,
    *,
    track: TrackMetadataInput,
    model_version: str = DEFAULT_MODEL_VERSION,
    generated_at: datetime | str | None = None,
    config: ChartGeneratorConfig | None = None,
) -> dict[str, Any]:
    """Sintetiza e valida `EncounterChart JSON v1` determinístico a partir do `sha256`."""
    sha256 = track.sha256.strip().lower()
    seed = seed_from_sha256(sha256)
    rng = random.Random(seed)
    cfg = config if config is not None else ChartGeneratorConfig()

    events = _synthesize_events(structure, rng=rng, config=cfg)
    chart: dict[str, Any] = {
        "schema_version": SCHEMA_VERSION,
        "track": {
            "sha256": sha256,
            "title": _sanitize_text(track.title, "Untitled Track", max_length=160),
            "artist": _sanitize_text(track.artist, "Unknown Artist", max_length=160),
            "duration_sec": round(structure.duration_sec, 4),
            "sample_rate_hz": int(track.sample_rate_hz),
        },
        "analysis": {
            "model_version": _sanitize_text(model_version, DEFAULT_MODEL_VERSION, max_length=64),
            "seed": seed,
            "generated_at": _format_generated_at(generated_at),
        },
        "bpm": round(structure.bpm, 2),
        "time_signature": structure.time_signature.to_dict(),
        "beats": [beat.to_dict() for beat in structure.beats],
        "onsets": [onset.to_dict() for onset in structure.onsets],
        "sections": [section.to_dict() for section in structure.sections],
        "events": events,
    }

    validate_encounter_chart(chart)
    return chart
