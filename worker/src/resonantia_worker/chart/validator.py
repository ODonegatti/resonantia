"""Validador estrito de contrato `EncounterChart JSON v1` (Draft 2020-12 + invariantes)."""

from __future__ import annotations

import json
import math
from collections.abc import Mapping
from datetime import datetime
from functools import lru_cache
from importlib.resources import files
from typing import Any

import jsonschema
from jsonschema import Draft202012Validator

ALLOWED_MVP_ENEMIES: frozenset[str] = frozenset({"SHARD", "PRISMA", "SERAPH_ROSACEA"})
_SCHEMA_RESOURCE_PATH = "schemas/encounter-chart.v1.schema.json"


class ChartValidationError(ValueError):
    """Erro disparado quando um `EncounterChart` viola o schema v1 ou invariantes musicais."""

    def __init__(self, message: str, *, violations: tuple[str, ...] = ()) -> None:
        super().__init__(message)
        self.error_code = "CHART_VALIDATION_FAILED"
        self.violations = violations


@lru_cache(maxsize=1)
def load_encounter_chart_schema() -> dict[str, Any]:
    """Carrega e armazena em cache o JSON Schema oficial empacotado no `/worker`."""
    schema_file = files("resonantia_worker.chart").joinpath(_SCHEMA_RESOURCE_PATH)
    raw = schema_file.read_text(encoding="utf-8")
    schema: dict[str, Any] = json.loads(raw)
    Draft202012Validator.check_schema(schema)
    return schema


def canonical_chart_json(chart: Mapping[str, Any]) -> str:
    """Serializa `EncounterChart` em JSON compacto determinístico para cache/DB."""
    return json.dumps(chart, ensure_ascii=False, separators=(",", ":"))


def _validate_temporal_and_musical_invariants(chart: Mapping[str, Any]) -> list[str]:
    errors: list[str] = []

    track = chart.get("track", {})
    duration_sec = float(track.get("duration_sec", 0.0))
    if not math.isfinite(duration_sec) or duration_sec <= 0.0 or duration_sec > 3600.0:
        errors.append(f"track.duration_sec inválido: {duration_sec}")

    generated_at = str(chart.get("analysis", {}).get("generated_at", ""))
    try:
        parsed_dt = datetime.fromisoformat(generated_at.replace("Z", "+00:00"))
        if parsed_dt.tzinfo is None:
            errors.append("analysis.generated_at deve incluir timezone (ex.: 'Z' ou '+00:00').")
    except ValueError:
        errors.append(f"analysis.generated_at não é um date-time ISO-8601 válido: {generated_at!r}")

    beats_per_bar = int(chart.get("time_signature", {}).get("beats_per_bar", 4))
    beats = chart.get("beats", [])
    prev_beat_time = -1.0
    for idx, beat in enumerate(beats):
        t = float(beat["time_sec"])
        if t < 0.0 or t >= duration_sec:
            errors.append(f"beats[{idx}].time_sec={t} fora de [0.0, {duration_sec})")
        if t < prev_beat_time:
            errors.append(f"beats[{idx}].time_sec={t} fora de ordem (< {prev_beat_time})")
        prev_beat_time = t
        beat_in_bar = int(beat["beat_in_bar"])
        if beat_in_bar > beats_per_bar:
            errors.append(
                f"beats[{idx}].beat_in_bar={beat_in_bar} excede beats_per_bar={beats_per_bar}"
            )

    onsets = chart.get("onsets", [])
    prev_onset_time = -1.0
    for idx, onset in enumerate(onsets):
        t = float(onset["time_sec"])
        if t < 0.0 or t > duration_sec:
            errors.append(f"onsets[{idx}].time_sec={t} fora de [0.0, {duration_sec}]")
        if t < prev_onset_time:
            errors.append(f"onsets[{idx}].time_sec={t} fora de ordem (< {prev_onset_time})")
        prev_onset_time = t

    sections = chart.get("sections", [])
    if not sections:
        errors.append("sections não pode estar vazio.")
    else:
        if not math.isclose(float(sections[0]["start_sec"]), 0.0, abs_tol=1e-4):
            errors.append(f"sections[0].start_sec deve ser 0.0; obtido {sections[0]['start_sec']}")
        if not math.isclose(float(sections[-1]["end_sec"]), duration_sec, abs_tol=1e-4):
            errors.append(
                f"sections[-1].end_sec={sections[-1]['end_sec']} difere de duration_sec={duration_sec}"
            )
        seen_section_ids: set[str] = set()
        for idx, sec in enumerate(sections):
            sec_id = str(sec["id"])
            if sec_id in seen_section_ids:
                errors.append(f"sections[{idx}].id duplicado: {sec_id!r}")
            seen_section_ids.add(sec_id)
            start_sec = float(sec["start_sec"])
            end_sec = float(sec["end_sec"])
            if end_sec <= start_sec:
                errors.append(f"sections[{idx}] possui end_sec={end_sec} <= start_sec={start_sec}")
            if idx > 0:
                prev_end = float(sections[idx - 1]["end_sec"])
                if not math.isclose(prev_end, start_sec, abs_tol=1e-4):
                    errors.append(
                        f"Descontinuidade entre sections[{idx - 1}].end_sec={prev_end} "
                        f"e sections[{idx}].start_sec={start_sec}"
                    )

    events = chart.get("events", [])
    seen_event_ids: set[str] = set()
    prev_event_time = -1.0
    for idx, evt in enumerate(events):
        evt_id = str(evt["id"])
        if evt_id in seen_event_ids:
            errors.append(f"events[{idx}].id duplicado: {evt_id!r}")
        seen_event_ids.add(evt_id)

        t = float(evt["time_sec"])
        telegraph = float(evt["telegraph_sec"])
        if t < 0.0 or t > duration_sec:
            errors.append(f"events[{idx}].time_sec={t} fora de [0.0, {duration_sec}]")
        if t - telegraph < -1e-6:
            errors.append(
                f"events[{idx}] possui telegraph_sec={telegraph} > time_sec={t}"
            )
        if t < prev_event_time:
            errors.append(f"events[{idx}].time_sec={t} fora de ordem (< {prev_event_time})")
        prev_event_time = t

        enemy_type = evt.get("enemy_type")
        if enemy_type is not None and enemy_type not in ALLOWED_MVP_ENEMIES:
            errors.append(f"events[{idx}].enemy_type fora do hard cap MVP: {enemy_type!r}")

    return errors


def validate_encounter_chart(chart: Mapping[str, Any]) -> None:
    """Valida `EncounterChart` contra o JSON Schema Draft 2020-12 e invariantes musicais."""
    if not isinstance(chart, Mapping):
        raise ChartValidationError(
            "EncounterChart deve ser um objeto JSON/Mapping.",
            violations=("Tipo raiz inválido",),
        )

    schema = load_encounter_chart_schema()
    validator = Draft202012Validator(schema, format_checker=jsonschema.FormatChecker())
    schema_errors = sorted(validator.iter_errors(dict(chart)), key=lambda err: list(err.path))

    violations: list[str] = []
    for err in schema_errors:
        path = ".".join(str(part) for part in err.path) or "<root>"
        violations.append(f"schema[{path}]: {err.message}")

    if not violations:
        violations.extend(_validate_temporal_and_musical_invariants(chart))

    if violations:
        joined = "; ".join(violations[:5])
        raise ChartValidationError(
            f"EncounterChart JSON v1 inválido ({len(violations)} violação(ões)): {joined}",
            violations=tuple(violations),
        )
