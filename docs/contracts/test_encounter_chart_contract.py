"""Testes de contrato para EncounterChart JSON v1 e fixture demo 120 BPM."""

from __future__ import annotations

import copy
import json
from pathlib import Path
from typing import Any

import jsonschema
import pytest
from jsonschema import Draft202012Validator

from resonantia_worker.model.runtime import seed_from_sha256

REPO_ROOT = Path(__file__).resolve().parents[2]
SCHEMA_PATH = REPO_ROOT / "docs" / "contracts" / "encounter-chart.v1.schema.json"
DEMO_CHART_PATH = REPO_ROOT / "web" / "assets" / "demos" / "spike-120bpm.chart.json"


@pytest.fixture(scope="module")
def schema() -> dict[str, Any]:
    return json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))


@pytest.fixture(scope="module")
def demo_chart() -> dict[str, Any]:
    return json.loads(DEMO_CHART_PATH.read_text(encoding="utf-8"))


def test_schema_is_valid_json_schema_draft_2020_12(schema: dict[str, Any]) -> None:
    Draft202012Validator.check_schema(schema)


def test_demo_fixture_conforms_to_contract_schema(
    schema: dict[str, Any],
    demo_chart: dict[str, Any],
) -> None:
    validator = Draft202012Validator(schema, format_checker=jsonschema.FormatChecker())
    errors = sorted(validator.iter_errors(demo_chart), key=lambda err: list(err.path))
    assert errors == [], f"Erros de validação do schema: {[e.message for e in errors]}"


def test_demo_fixture_satisfies_temporal_and_musical_invariants(
    demo_chart: dict[str, Any],
) -> None:
    duration_sec = float(demo_chart["track"]["duration_sec"])
    bpm = float(demo_chart["bpm"])
    beats = demo_chart["beats"]
    onsets = demo_chart["onsets"]
    sections = demo_chart["sections"]
    events = demo_chart["events"]

    assert bpm == pytest.approx(120.0)
    assert len(beats) == 32

    beat_interval = 60.0 / bpm
    for index, beat in enumerate(beats):
        assert beat["time_sec"] == pytest.approx(index * beat_interval)
        assert 0.0 <= beat["time_sec"] < duration_sec
        assert beat["bar"] == (index // 4) + 1
        assert beat["beat_in_bar"] == (index % 4) + 1

    onset_times = [float(onset["time_sec"]) for onset in onsets]
    assert onset_times == sorted(onset_times)
    assert all(0.0 <= t <= duration_sec for t in onset_times)

    # Seções contínuas cobrindo [0, duration_sec] e todas as 4 fases do Blueprint
    assert sections[0]["start_sec"] == pytest.approx(0.0)
    assert sections[-1]["end_sec"] == pytest.approx(duration_sec)
    for prev, curr in zip(sections[:-1], sections[1:], strict=True):
        assert prev["end_sec"] == pytest.approx(curr["start_sec"])
    assert {sec["type"] for sec in sections} == {"CALM", "BUILDUP", "DROP", "COOLDOWN"}

    # Eventos ordenados, IDs únicos, telegraph válido e cobertura das 3 entidades MVP
    event_ids = [evt["id"] for evt in events]
    assert len(event_ids) == len(set(event_ids))
    event_times = [float(evt["time_sec"]) for evt in events]
    assert event_times == sorted(event_times)
    for evt in events:
        assert 0.0 <= float(evt["time_sec"]) <= duration_sec
        assert float(evt["time_sec"]) - float(evt["telegraph_sec"]) >= 0.0

    enemies_present = {evt["enemy_type"] for evt in events if evt.get("enemy_type") is not None}
    assert enemies_present == {"SHARD", "PRISMA", "SERAPH_ROSACEA"}


def test_demo_fixture_seed_matches_worker_deterministic_sha256_seed(
    demo_chart: dict[str, Any],
) -> None:
    expected_seed = seed_from_sha256(demo_chart["track"]["sha256"])
    assert demo_chart["analysis"]["seed"] == expected_seed


def test_contract_rejects_invalid_schema_version(
    schema: dict[str, Any],
    demo_chart: dict[str, Any],
) -> None:
    broken = copy.deepcopy(demo_chart)
    broken["schema_version"] = "2.0"

    with pytest.raises(jsonschema.ValidationError):
        jsonschema.validate(instance=broken, schema=schema)


def test_contract_rejects_additional_unknown_property(
    schema: dict[str, Any],
    demo_chart: dict[str, Any],
) -> None:
    broken = copy.deepcopy(demo_chart)
    broken["unexpected_field"] = "not-allowed"

    with pytest.raises(jsonschema.ValidationError):
        jsonschema.validate(instance=broken, schema=schema)


def test_contract_rejects_enemy_outside_mvp_hard_cap(
    schema: dict[str, Any],
    demo_chart: dict[str, Any],
) -> None:
    broken = copy.deepcopy(demo_chart)
    broken["events"][1]["enemy_type"] = "GARGOYLE_KING"

    with pytest.raises(jsonschema.ValidationError):
        jsonschema.validate(instance=broken, schema=schema)


def test_contract_rejects_boss_phase_with_non_boss_enemy(
    schema: dict[str, Any],
    demo_chart: dict[str, Any],
) -> None:
    broken = copy.deepcopy(demo_chart)
    boss_event = next(evt for evt in broken["events"] if evt["type"] == "BOSS_PHASE")
    boss_event["enemy_type"] = "SHARD"

    with pytest.raises(jsonschema.ValidationError):
        jsonschema.validate(instance=broken, schema=schema)


def test_contract_rejects_out_of_range_beat_energy(
    schema: dict[str, Any],
    demo_chart: dict[str, Any],
) -> None:
    broken = copy.deepcopy(demo_chart)
    broken["beats"][0]["energy"]["bass"] = 1.25

    with pytest.raises(jsonschema.ValidationError):
        jsonschema.validate(instance=broken, schema=schema)


def test_worker_packaged_schema_matches_official_contract(schema: dict[str, Any]) -> None:
    from resonantia_worker.chart import load_encounter_chart_schema

    assert load_encounter_chart_schema() == schema


def test_real_tcn_generated_chart_conforms_to_official_contract(
    schema: dict[str, Any],
    tmp_path: Path,
) -> None:
    import math
    import numpy as np
    import soundfile as sf
    from resonantia_worker.audio import (
        DEFAULT_SAMPLE_RATE,
        AudioDecodeConfig,
        PostProcessConfig,
        analyze_musical_structure,
        decode_audio_file,
        extract_spectral_features,
        postprocess_tcn_outputs,
    )
    from resonantia_worker.chart import TrackMetadataInput, generate_encounter_chart
    from resonantia_worker.model import load_tcn_model

    sr = DEFAULT_SAMPLE_RATE
    total_samples = sr * 8
    t = np.arange(int(sr * 0.12), dtype=np.float32) / float(sr)
    kick = 0.6 * np.exp(-t / 0.045) * np.sin(2.0 * math.pi * 80.0 * t)
    audio = np.zeros((total_samples,), dtype=np.float32)
    for beat_idx in range(16):
        start = int(round(beat_idx * 0.5 * sr))
        audio[start : start + kick.size] += kick

    wav_path = tmp_path / "contract_smoke.wav"
    sf.write(str(wav_path), audio, sr, subtype="PCM_16")

    model_candidates = (
        Path("/app/models/resonantia_tcn_v1.pt"),
        REPO_ROOT / "worker" / "models" / "resonantia_tcn_v1.pt",
    )
    model_path = next((p for p in model_candidates if p.is_file()), model_candidates[0])
    loaded = load_tcn_model(model_path, verify_sha256=True)
    assert loaded.metadata is not None

    decoded = decode_audio_file(wav_path, config=AudioDecodeConfig.from_model_metadata(loaded.metadata))
    spectral = extract_spectral_features(decoded.log_mel, config=decoded.config)
    tcn_out = loaded.predict_proba(decoded.log_mel)
    pp = postprocess_tcn_outputs(
        tcn_out.probabilities,
        spectral,
        config=PostProcessConfig.from_model_metadata(loaded.metadata),
        duration_sec=decoded.metadata.duration_sec,
    )
    structure = analyze_musical_structure(
        pp,
        spectral,
        duration_sec=decoded.metadata.duration_sec,
        beat_probs=tcn_out.probabilities[0],
        downbeat_probs=tcn_out.probabilities[1],
    )
    chart = generate_encounter_chart(
        structure,
        track=TrackMetadataInput(sha256=decoded.metadata.sha256, title="Contract Smoke", artist="TCN"),
        model_version=loaded.metadata.model_version,
        generated_at="2026-12-05T16:00:00Z",
    )

    validator = Draft202012Validator(schema, format_checker=jsonschema.FormatChecker())
    errors = sorted(validator.iter_errors(chart), key=lambda err: list(err.path))
    assert errors == [], f"Erros de contrato no chart real da TCN: {[e.message for e in errors]}"


def test_cc0_demo_catalog_and_all_precomputed_charts_conform_to_contract(
    schema: dict[str, Any],
) -> None:
    import hashlib

    demos_dir = REPO_ROOT / "web" / "assets" / "demos"
    catalog_path = demos_dir / "catalog.json"
    assert catalog_path.is_file(), "web/assets/demos/catalog.json deve existir"

    catalog = json.loads(catalog_path.read_text(encoding="utf-8"))
    assert catalog["schema_version"] == "1.0"
    tracks = catalog.get("tracks", [])
    assert 4 <= len(tracks) <= 5, f"Blueprint exige 4-5 faixas CC0 (obtido {len(tracks)})"

    validator = Draft202012Validator(schema, format_checker=jsonschema.FormatChecker())
    total_mp3_bytes = 0
    seen_sha: set[str] = set()

    for entry in tracks:
        assert entry["license"] == "CC0-1.0"
        audio_path = demos_dir / Path(entry["audio_url"]).name
        chart_path = demos_dir / Path(entry["chart_url"]).name
        assert audio_path.is_file(), f"Áudio CC0 ausente: {audio_path}"
        assert chart_path.is_file(), f"Chart CC0 ausente: {chart_path}"

        mp3_bytes = audio_path.read_bytes()
        total_mp3_bytes += len(mp3_bytes)
        actual_sha = hashlib.sha256(mp3_bytes).hexdigest()
        assert actual_sha == entry["sha256"], f"SHA-256 divergente para {entry['id']}"
        assert actual_sha not in seen_sha, f"Faixa duplicada no catálogo: {entry['id']}"
        seen_sha.add(actual_sha)

        chart = json.loads(chart_path.read_text(encoding="utf-8"))
        errors = sorted(validator.iter_errors(chart), key=lambda err: list(err.path))
        assert errors == [], f"Erros de schema em {chart_path.name}: {[e.message for e in errors]}"

        assert chart["track"]["sha256"] == actual_sha
        assert chart["analysis"]["seed"] == seed_from_sha256(actual_sha)
        assert float(chart["track"]["duration_sec"]) > 20.5
        assert len(chart["beats"]) >= 32
        assert len(chart["sections"]) >= 1
        assert len(chart["events"]) >= 10

        sections = chart["sections"]
        assert sections[0]["start_sec"] == pytest.approx(0.0)
        assert sections[-1]["end_sec"] == pytest.approx(float(chart["track"]["duration_sec"]))
        for prev, curr in zip(sections[:-1], sections[1:], strict=True):
            assert prev["end_sec"] == pytest.approx(curr["start_sec"])

        event_times = [float(evt["time_sec"]) for evt in chart["events"]]
        assert event_times == sorted(event_times)
        for evt in chart["events"]:
            assert float(evt["time_sec"]) - float(evt["telegraph_sec"]) >= 0.0

    assert total_mp3_bytes <= 12 * 1024 * 1024, f"Catálogo CC0 excedeu orçamento de 12 MB ({total_mp3_bytes} B)"
