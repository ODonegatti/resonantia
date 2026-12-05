"""Testes unitários do validador de contrato `EncounterChart JSON v1` no `/worker`."""

from __future__ import annotations

import copy
from typing import Any

import pytest

from resonantia_worker.chart import (
    ALLOWED_MVP_ENEMIES,
    ChartValidationError,
    canonical_chart_json,
    load_encounter_chart_schema,
    validate_encounter_chart,
)


def _minimal_valid_chart() -> dict[str, Any]:
    return {
        "schema_version": "1.0",
        "track": {
            "sha256": "a" * 64,
            "title": "Test Track",
            "artist": "Test Artist",
            "duration_sec": 4.0,
            "sample_rate_hz": 22050,
        },
        "analysis": {
            "model_version": "resonantia_tcn_v1",
            "seed": 123456,
            "generated_at": "2026-12-05T12:00:00Z",
        },
        "bpm": 120.0,
        "time_signature": {"beats_per_bar": 4, "beat_unit": 4},
        "beats": [
            {
                "time_sec": 0.0,
                "bar": 1,
                "beat_in_bar": 1,
                "strength": 0.9,
                "energy": {"bass": 0.5, "mid": 0.3, "high": 0.2},
            },
            {
                "time_sec": 0.5,
                "bar": 1,
                "beat_in_bar": 2,
                "strength": 0.7,
                "energy": {"bass": 0.4, "mid": 0.4, "high": 0.3},
            },
        ],
        "onsets": [
            {"time_sec": 0.5, "strength": 0.8, "band": "MID"},
        ],
        "sections": [
            {
                "id": "sec-01",
                "type": "CALM",
                "start_sec": 0.0,
                "end_sec": 4.0,
                "intensity": 0.4,
            }
        ],
        "events": [
            {
                "id": "evt-001",
                "time_sec": 1.0,
                "telegraph_sec": 0.5,
                "type": "SPAWN_ENEMY",
                "enemy_type": "SHARD",
                "angle_deg": 45.0,
                "radius_norm": 0.85,
                "band": "BASS",
                "intensity": 0.6,
            }
        ],
    }


def test_load_packaged_schema_and_validate_valid_chart() -> None:
    schema = load_encounter_chart_schema()
    assert schema["$schema"] == "https://json-schema.org/draft/2020-12/schema"
    assert ALLOWED_MVP_ENEMIES == frozenset({"SHARD", "PRISMA", "SERAPH_ROSACEA"})

    chart = _minimal_valid_chart()
    validate_encounter_chart(chart)
    serialized = canonical_chart_json(chart)
    assert " " not in serialized.replace("Test Track", "").replace("Test Artist", "")


def test_validator_rejects_schema_and_invariant_violations() -> None:
    base = _minimal_valid_chart()

    # 1) Campo desconhecido (additionalProperties: false)
    unknown = copy.deepcopy(base)
    unknown["extra_prop"] = True
    with pytest.raises(ChartValidationError) as exc_unknown:
        validate_encounter_chart(unknown)
    assert exc_unknown.value.error_code == "CHART_VALIDATION_FAILED"

    # 2) Inimigo fora do hard cap do MVP
    bad_enemy = copy.deepcopy(base)
    bad_enemy["events"][0]["enemy_type"] = "VOID_DRAGON"
    with pytest.raises(ChartValidationError):
        validate_encounter_chart(bad_enemy)

    # 3) telegraph_sec maior que time_sec (invariante temporal)
    bad_telegraph = copy.deepcopy(base)
    bad_telegraph["events"][0]["time_sec"] = 0.25
    bad_telegraph["events"][0]["telegraph_sec"] = 0.50
    with pytest.raises(ChartValidationError, match="telegraph_sec"):
        validate_encounter_chart(bad_telegraph)

    # 4) Seções descontínuas
    gap_sections = copy.deepcopy(base)
    gap_sections["sections"] = [
        {"id": "sec-01", "type": "CALM", "start_sec": 0.0, "end_sec": 1.8, "intensity": 0.4},
        {"id": "sec-02", "type": "DROP", "start_sec": 2.1, "end_sec": 4.0, "intensity": 0.9},
    ]
    with pytest.raises(ChartValidationError, match="Descontinuidade"):
        validate_encounter_chart(gap_sections)

    # 5) Eventos fora de ordem temporal
    unsorted_events = copy.deepcopy(base)
    evt2 = copy.deepcopy(unsorted_events["events"][0])
    evt2["id"] = "evt-002"
    evt2["time_sec"] = 0.6
    unsorted_events["events"].append(evt2)
    with pytest.raises(ChartValidationError, match="fora de ordem"):
        validate_encounter_chart(unsorted_events)
