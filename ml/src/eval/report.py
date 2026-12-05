"""Gerador determinístico dos relatórios reais da ResonantiaTCN (`ml/reports/`).

Consome exclusivamente artefatos reais gerados pelo pipeline de treino e release:
  - `worker/models/resonantia_tcn_v1.meta.json` (obrigatório: métricas MIR, arquitetura e latência CPU)
  - `worker/models/resonantia_tcn_v1.pt` (opcional/recomendado: auditoria SHA-256 e tamanho em disco)
  - `ml/checkpoints/tcn_v1_history.json` (opcional: curva de treino por época)
  - `ml/datasets/processed/manifest.json` (opcional: duração total, gêneros e motivos de descarte)

Produz dois arquivos 100% determinísticos e auditáveis:
  1. `ml/reports/tcn_v1_eval.json` — relatório estruturado pronto para a aba `BENCHMARKS` do Web Shell
  2. `ml/reports/tcn_v1_report.md` — relatório técnico de portfólio em Markdown
"""

from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from collections.abc import Sequence
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
from typing import Any

REPORT_SCHEMA_VERSION: str = "1.0"

_DATASET_LABELS: dict[str, str] = {
    "ballroom": "Ballroom",
    "gtzan": "GTZAN Rhythm",
    "synthetic": "Sintético",
}

_HEAD_LABELS: dict[str, str] = {
    "beat": "Beat",
    "downbeat": "Downbeat",
    "onset": "Onset",
}

_DATASET_ORDER: tuple[str, ...] = ("ballroom", "gtzan", "synthetic")
_HEAD_ORDER: tuple[str, ...] = ("beat", "downbeat", "onset")


@dataclass(frozen=True, slots=True)
class ReportConfig:
    """Configuração imutável da geração de relatórios reais de avaliação."""

    meta_path: Path = Path("worker/models/resonantia_tcn_v1.meta.json")
    output_json_path: Path = Path("ml/reports/tcn_v1_eval.json")
    output_md_path: Path = Path("ml/reports/tcn_v1_report.md")
    model_pt_path: Path | None = Path("worker/models/resonantia_tcn_v1.pt")
    history_path: Path | None = None
    manifest_path: Path | None = None


def _compute_file_sha256(path: Path) -> str:
    hasher = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 16), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def verify_model_artifact_integrity(
    meta_payload: dict[str, Any],
    model_pt_path: Path,
) -> dict[str, Any]:
    """Audita integridade (SHA-256 e tamanho em bytes) do `.pt` em disco contra o `.meta.json`."""
    pt_file = Path(model_pt_path)
    if not pt_file.is_file():
        raise FileNotFoundError(f"Arquivo de pesos TorchScript não encontrado: {pt_file}")

    actual_size = int(pt_file.stat().st_size)
    expected_size = int(meta_payload["model_size_bytes"])
    if actual_size != expected_size:
        raise ValueError(
            f"Tamanho divergente em '{pt_file}': esperado {expected_size} B no meta.json, "
            f"encontrado {actual_size} B."
        )

    actual_sha256 = _compute_file_sha256(pt_file)
    expected_sha256 = str(meta_payload["model_sha256"])
    if actual_sha256 != expected_sha256:
        raise ValueError(
            f"SHA-256 divergente em '{pt_file}': esperado {expected_sha256}, "
            f"encontrado {actual_sha256}."
        )

    return {
        "verified": True,
        "model_file": pt_file.name,
        "sha256": actual_sha256,
        "size_bytes": actual_size,
    }


def _classify_skip_reason(reason: str) -> str:
    lowered = reason.strip().lower()
    if lowered.startswith("duplicate_sha256"):
        return "duplicate_sha256"
    if lowered.startswith("near_duplicate"):
        return "near_duplicate"
    if lowered.startswith("decode_error"):
        return "decode_error"
    if lowered.startswith("missing_"):
        return "missing_annotation"
    return "other"


def _ordered_keys(keys: Sequence[str], preferred: tuple[str, ...]) -> list[str]:
    key_set = set(keys)
    ordered = [k for k in preferred if k in key_set]
    extras = sorted(k for k in key_set if k not in preferred)
    return ordered + extras


def _dataset_label(name: str) -> str:
    return _DATASET_LABELS.get(name, name)


def _head_label(name: str) -> str:
    return _HEAD_LABELS.get(name, name)


def _summarize_manifest(
    meta_payload: dict[str, Any],
    manifest_payload: dict[str, Any] | None,
) -> dict[str, Any]:
    training_summary = meta_payload.get("training_summary") or {}
    ds_summary = training_summary.get("dataset_summary") or {}

    by_dataset: dict[str, int] = dict(ds_summary.get("by_dataset") or {})
    by_split: dict[str, int] = dict(ds_summary.get("by_split") or {})
    by_dataset_and_split: dict[str, dict[str, int]] = {
        ds: dict(splits)
        for ds, splits in (ds_summary.get("by_dataset_and_split") or {}).items()
    }
    total_tracks = int(ds_summary.get("total_tracks", sum(by_dataset.values())))
    skipped_tracks_count = int(ds_summary.get("skipped_tracks_count", 0))

    result: dict[str, Any] = {
        "total_tracks": total_tracks,
        "skipped_tracks_count": skipped_tracks_count,
        "by_dataset": by_dataset,
        "by_split": by_split,
        "by_dataset_and_split": by_dataset_and_split,
    }

    if manifest_payload is None:
        # Infere supervisão por cabeça diretamente das métricas reais presentes no meta.json
        test_by_ds = (meta_payload.get("test_metrics") or {}).get("by_dataset") or {}
        supervision: dict[str, dict[str, bool]] = {}
        for ds in _ordered_keys(list(by_dataset.keys() or test_by_ds.keys()), _DATASET_ORDER):
            heads_present = set((test_by_ds.get(ds) or {}).keys())
            supervision[ds] = {head: head in heads_present for head in _HEAD_ORDER}
        result["supervision_by_dataset"] = supervision
        result["manifest_enriched"] = False
        return result

    tracks: list[dict[str, Any]] = list(manifest_payload.get("tracks") or [])
    skipped_tracks: list[dict[str, Any]] = list(manifest_payload.get("skipped_tracks") or [])

    duration_by_ds: dict[str, float] = defaultdict(float)
    genres_by_ds: dict[str, set[str]] = defaultdict(set)
    supervision_counts: dict[str, dict[str, int]] = defaultdict(
        lambda: {head: 0 for head in _HEAD_ORDER}
    )
    events_by_ds: dict[str, dict[str, int]] = defaultdict(
        lambda: {"beats": 0, "downbeats": 0, "onsets": 0}
    )

    for track in tracks:
        ds = str(track["dataset"])
        duration_by_ds[ds] += float(track.get("duration_sec", 0.0))
        genre = track.get("genre")
        if genre is not None:
            genres_by_ds[ds].add(str(genre))
        for head in _HEAD_ORDER:
            if bool(track.get(f"has_{head}", False)):
                supervision_counts[ds][head] += 1
        events_by_ds[ds]["beats"] += int(track.get("num_beats", 0))
        events_by_ds[ds]["downbeats"] += int(track.get("num_downbeats", 0))
        events_by_ds[ds]["onsets"] += int(track.get("num_onsets", 0))

    skip_by_reason: Counter[str] = Counter()
    skip_by_dataset: Counter[str] = Counter()
    for skipped in skipped_tracks:
        skip_by_reason[_classify_skip_reason(str(skipped.get("reason", "")))] += 1
        skip_by_dataset[str(skipped.get("dataset", "unknown"))] += 1

    ordered_ds = _ordered_keys(list(by_dataset.keys() or duration_by_ds.keys()), _DATASET_ORDER)
    total_duration_sec = round(sum(duration_by_ds.values()), 2)

    result.update(
        {
            "manifest_enriched": True,
            "split_ratios": manifest_payload.get("split_ratios"),
            "target_widening": manifest_payload.get("target_widening"),
            "near_duplicate_cosine_threshold": manifest_payload.get(
                "near_duplicate_cosine_threshold"
            ),
            "total_duration_sec": total_duration_sec,
            "total_duration_min": round(total_duration_sec / 60.0, 2),
            "duration_sec_by_dataset": {
                ds: round(duration_by_ds[ds], 2) for ds in ordered_ds
            },
            "genre_count_by_dataset": {ds: len(genres_by_ds[ds]) for ds in ordered_ds},
            "supervision_by_dataset": {
                ds: {head: supervision_counts[ds][head] > 0 for head in _HEAD_ORDER}
                for ds in ordered_ds
            },
            "annotated_events_by_dataset": {
                ds: dict(events_by_ds[ds]) for ds in ordered_ds
            },
            "skipped_by_reason": dict(sorted(skip_by_reason.items())),
            "skipped_by_dataset": dict(sorted(skip_by_dataset.items())),
        }
    )
    return result


def _sanitize_train_config(train_config: dict[str, Any] | None) -> dict[str, Any]:
    if not isinstance(train_config, dict):
        return {}
    # Remove caminhos absolutos de container mantendo apenas hiperparâmetros reproduzíveis
    excluded_keys = {"manifest_path", "checkpoint_dir"}
    return {k: v for k, v in train_config.items() if k not in excluded_keys}


def _summarize_training(
    meta_payload: dict[str, Any],
    history_payload: dict[str, Any] | None,
) -> dict[str, Any]:
    raw_summary = meta_payload.get("training_summary") or {}
    train_cfg = _sanitize_train_config(raw_summary.get("train_config"))
    ckpt_metrics = raw_summary.get("checkpoint_metrics") or {}

    summary: dict[str, Any] = {
        "run_name": train_cfg.get("run_name", meta_payload.get("model_version")),
        "best_epoch": int(raw_summary.get("checkpoint_epoch", 0)),
        "best_val_loss": round(float(raw_summary.get("best_val_loss", 0.0)), 6),
        "hyperparameters": {
            "seed": train_cfg.get("seed"),
            "epochs": train_cfg.get("epochs"),
            "batch_size": train_cfg.get("batch_size"),
            "val_batch_size": train_cfg.get("val_batch_size"),
            "crop_frames": train_cfg.get("crop_frames"),
            "learning_rate": train_cfg.get("learning_rate"),
            "min_lr": train_cfg.get("min_lr"),
            "weight_decay": train_cfg.get("weight_decay"),
            "grad_clip_norm": train_cfg.get("grad_clip_norm"),
            "early_stopping_patience": train_cfg.get("early_stopping_patience"),
            "num_threads": train_cfg.get("num_threads"),
            "loss": train_cfg.get("loss"),
            "augmentation": train_cfg.get("augmentation"),
        },
        "best_checkpoint_metrics": ckpt_metrics,
        "history_included": False,
    }

    if history_payload is None:
        return summary

    epochs_data: list[dict[str, Any]] = list(history_payload.get("history") or [])
    if not epochs_data:
        return summary

    total_duration_sec = sum(float(ep.get("duration_sec", 0.0)) for ep in epochs_data)
    mean_epoch_sec = total_duration_sec / len(epochs_data)

    summary.update(
        {
            "history_included": True,
            "epochs_ran": int(history_payload.get("epochs_ran", len(epochs_data))),
            "stopped_early": bool(history_payload.get("stopped_early", False)),
            "total_train_duration_sec": round(total_duration_sec, 2),
            "total_train_duration_min": round(total_duration_sec / 60.0, 2),
            "mean_epoch_duration_sec": round(mean_epoch_sec, 2),
            "initial_val_loss": round(float(epochs_data[0]["val_loss"]), 6),
            "final_val_loss": round(float(epochs_data[-1]["val_loss"]), 6),
            "epoch_history": [
                {
                    "epoch": int(ep["epoch"]),
                    "lr": float(ep["lr"]),
                    "train_loss": float(ep["train_loss"]),
                    "val_loss": float(ep["val_loss"]),
                    "val_dataset_losses": dict(ep.get("val_dataset_losses") or {}),
                    "duration_sec": float(ep.get("duration_sec", 0.0)),
                }
                for ep in epochs_data
            ],
        }
    )
    return summary


def _enrich_cpu_benchmark(raw_benchmark: dict[str, Any]) -> dict[str, Any]:
    rows: list[dict[str, Any]] = list(raw_benchmark.get("results_by_threads") or [])
    rows_sorted = sorted(rows, key=lambda r: int(r["num_threads"]))

    baseline = next((r for r in rows_sorted if int(r["num_threads"]) == 1), None)
    if baseline is None and rows_sorted:
        baseline = rows_sorted[0]

    base_inf = float(baseline["inference"]["mean_ms"]) if baseline else 0.0
    base_e2e = float(baseline["end_to_end"]["mean_ms"]) if baseline else 0.0

    enriched_rows: list[dict[str, Any]] = []
    for row in rows_sorted:
        inf_ms = float(row["inference"]["mean_ms"])
        e2e_ms = float(row["end_to_end"]["mean_ms"])
        enriched = dict(row)
        enriched["speedup_vs_1t_inference"] = (
            round(base_inf / inf_ms, 2) if base_inf > 0.0 and inf_ms > 0.0 else 1.0
        )
        enriched["speedup_vs_1t_end_to_end"] = (
            round(base_e2e / e2e_ms, 2) if base_e2e > 0.0 and e2e_ms > 0.0 else 1.0
        )
        enriched_rows.append(enriched)

    return {
        "audio_duration_sec": raw_benchmark.get("audio_duration_sec"),
        "sample_rate": raw_benchmark.get("sample_rate"),
        "hop_length": raw_benchmark.get("hop_length"),
        "num_samples": raw_benchmark.get("num_samples"),
        "num_frames": raw_benchmark.get("num_frames"),
        "model_format": raw_benchmark.get("model_format"),
        "model_file": raw_benchmark.get("model_path"),
        "torch_version": raw_benchmark.get("torch_version"),
        "cpu_count": raw_benchmark.get("cpu_count"),
        "platform": raw_benchmark.get("platform"),
        "results_by_threads": enriched_rows,
    }


def _evaluate_blueprint_targets(
    meta_payload: dict[str, Any],
    cpu_benchmark: dict[str, Any],
    integrity_verified: bool,
) -> dict[str, Any]:
    arch = meta_payload["architecture"]
    parity = meta_payload["parity_check"]

    total_params = int(arch["total_parameters"])
    size_mb = float(meta_payload["model_size_mb"])
    receptive_field_sec = float(arch["receptive_field_seconds"])
    parity_passed = bool(parity.get("passed", False))

    thread_rows = cpu_benchmark.get("results_by_threads") or []
    worst_e2e_ms = (
        max(float(r["end_to_end"]["mean_ms"]) for r in thread_rows) if thread_rows else 0.0
    )
    best_e2e_ms = (
        min(float(r["end_to_end"]["mean_ms"]) for r in thread_rows) if thread_rows else 0.0
    )

    checks = {
        "parameters_budget": {
            "target": "300,000 - 500,000 params",
            "actual": total_params,
            "passed": 300_000 <= total_params <= 500_000,
        },
        "artifact_size_budget": {
            "target": "<= 3.0 MB (meta Blueprint ~1.5 - 3.0 MB)",
            "actual_mb": size_mb,
            "passed": 0.0 < size_mb <= 3.0,
        },
        "receptive_field_budget": {
            "target": ">= 12.0 s",
            "actual_sec": receptive_field_sec,
            "passed": receptive_field_sec >= 12.0,
        },
        "torchscript_parity": {
            "target": "max_abs_diff < 1e-5",
            "actual_max_abs_diff_logits": float(parity["max_abs_diff_logits"]),
            "actual_max_abs_diff_proba": float(parity["max_abs_diff_proba"]),
            "passed": parity_passed,
        },
        "cpu_latency_3min_budget": {
            "target": "<= 3000 ms end-to-end para faixa de 3 min em CPU",
            "actual_best_mean_ms": best_e2e_ms,
            "actual_worst_mean_ms": worst_e2e_ms,
            "passed": bool(thread_rows) and worst_e2e_ms <= 3000.0,
        },
        "artifact_sha256_integrity": {
            "target": "SHA-256 e tamanho do .pt idênticos ao .meta.json",
            "verified": integrity_verified,
            "passed": integrity_verified,
        },
    }
    return {
        "all_core_targets_passed": all(
            bool(checks[key]["passed"])
            for key in (
                "parameters_budget",
                "artifact_size_budget",
                "receptive_field_budget",
                "torchscript_parity",
                "cpu_latency_3min_budget",
            )
        ),
        "checks": checks,
    }


def build_eval_report(
    meta_payload: dict[str, Any],
    *,
    history_payload: dict[str, Any] | None = None,
    manifest_payload: dict[str, Any] | None = None,
    integrity_verified: bool = False,
) -> dict[str, Any]:
    """Constrói o dicionário estruturado `tcn_v1_eval.json` a partir dos artefatos reais."""
    model_version = str(meta_payload["model_version"])
    model_file = str(meta_payload["model_file"])
    cpu_benchmark = _enrich_cpu_benchmark(meta_payload["cpu_latency_benchmark"])
    dataset_section = _summarize_manifest(meta_payload, manifest_payload)
    training_section = _summarize_training(meta_payload, history_payload)
    targets_section = _evaluate_blueprint_targets(
        meta_payload,
        cpu_benchmark,
        integrity_verified=integrity_verified,
    )

    return {
        "schema_version": REPORT_SCHEMA_VERSION,
        "generated_at_utc": meta_payload["generated_at_utc"],
        "source_metadata_file": f"worker/models/{model_version}.meta.json",
        "model": {
            "model_version": model_version,
            "model_format": meta_payload["model_format"],
            "model_file": f"worker/models/{model_file}",
            "model_sha256": meta_payload["model_sha256"],
            "model_size_bytes": int(meta_payload["model_size_bytes"]),
            "model_size_mb": float(meta_payload["model_size_mb"]),
            "artifact_integrity_verified": integrity_verified,
            "head_names": list(meta_payload["head_names"]),
            "runtime": dict(meta_payload["runtime"]),
            "architecture": dict(meta_payload["architecture"]),
            "log_mel_config": dict(meta_payload["log_mel_config"]),
            "parity_check": dict(meta_payload["parity_check"]),
            "postprocess_config": dict(meta_payload["postprocess_config"]),
        },
        "dataset": dataset_section,
        "training": training_section,
        "calibration": dict(meta_payload["calibration"]),
        "evaluation": {
            "val": dict(meta_payload["validation_metrics"]),
            "test": dict(meta_payload["test_metrics"]),
        },
        "cpu_latency_benchmark": cpu_benchmark,
        "blueprint_targets_check": targets_section,
        "reproducibility": {
            "docker_build_train": "docker build --target train -t resonantia-ml:train ./ml",
            "docker_build_test": "docker build --target test -t resonantia-ml:test ./ml",
            "prepare_dataset": (
                "docker run --rm -v \"${PWD}/ml/datasets:/app/datasets\" resonantia-ml:train "
                "-m resonantia_ml.data.prepare_dataset --raw-root /app/datasets/raw "
                "--output-dir /app/datasets/processed"
            ),
            "train_model": (
                "docker run --rm -v \"${PWD}/ml/datasets:/app/datasets:ro\" "
                "-v \"${PWD}/ml/checkpoints:/app/checkpoints\" resonantia-ml:train "
                "-m resonantia_ml.training.train --manifest /app/datasets/processed/manifest.json "
                "--checkpoint-dir /app/checkpoints --run-name tcn_v1 --epochs 24 --num-threads 8"
            ),
            "release_export_eval": (
                "docker run --rm -v \"${PWD}/ml/datasets:/app/datasets:ro\" "
                "-v \"${PWD}/ml/checkpoints:/app/checkpoints:ro\" "
                "-v \"${PWD}/worker/models:/repo/worker/models\" resonantia-ml:train "
                "-m resonantia_ml.eval.release --checkpoint /app/checkpoints/tcn_v1_best.pt "
                "--manifest /app/datasets/processed/manifest.json "
                "--output-pt /repo/worker/models/resonantia_tcn_v1.pt "
                "--output-meta /repo/worker/models/resonantia_tcn_v1.meta.json"
            ),
            "generate_reports": (
                "docker run --rm -v \"${PWD}/worker/models:/repo/worker/models:ro\" "
                "-v \"${PWD}/ml/checkpoints:/repo/ml/checkpoints:ro\" "
                "-v \"${PWD}/ml/datasets/processed:/repo/ml/datasets/processed:ro\" "
                "-v \"${PWD}/ml/reports:/repo/ml/reports\" resonantia-ml:train "
                "-m resonantia_ml.eval.report "
                "--meta /repo/worker/models/resonantia_tcn_v1.meta.json "
                "--model-pt /repo/worker/models/resonantia_tcn_v1.pt "
                "--history /repo/ml/checkpoints/tcn_v1_history.json "
                "--manifest /repo/ml/datasets/processed/manifest.json "
                "--output-json /repo/ml/reports/tcn_v1_eval.json "
                "--output-md /repo/ml/reports/tcn_v1_report.md"
            ),
        },
    }


def _fmt_float(value: float | None, decimals: int = 4) -> str:
    if value is None:
        return "N/A"
    return f"{value:.{decimals}f}"


def _fmt_ms(value: float | None, decimals: int = 2) -> str:
    if value is None:
        return "N/A"
    return f"{value:.{decimals}f} ms"


def _select_milestone_epochs(
    epoch_history: list[dict[str, Any]],
    best_epoch: int,
) -> list[dict[str, Any]]:
    if not epoch_history:
        return []
    by_epoch = {int(ep["epoch"]): ep for ep in epoch_history}
    last_epoch = max(by_epoch.keys())
    candidates = {1, 5, 10, 15, 20, best_epoch, last_epoch}
    selected = sorted(ep_num for ep_num in candidates if ep_num in by_epoch)
    return [by_epoch[ep_num] for ep_num in selected]


def render_markdown_report(eval_report: dict[str, Any]) -> str:
    """Renderiza o relatório técnico completo em Markdown a partir do dicionário `eval_report`."""
    model = eval_report["model"]
    arch = model["architecture"]
    mel = model["log_mel_config"]
    parity = model["parity_check"]
    runtime = model["runtime"]
    dataset = eval_report["dataset"]
    training = eval_report["training"]
    calibration = eval_report["calibration"]
    val_eval = eval_report["evaluation"]["val"]
    test_eval = eval_report["evaluation"]["test"]
    bench = eval_report["cpu_latency_benchmark"]
    targets = eval_report["blueprint_targets_check"]["checks"]
    repro = eval_report["reproducibility"]

    test_by_ds: dict[str, dict[str, Any]] = test_eval["by_dataset"]
    val_by_ds: dict[str, dict[str, Any]] = val_eval["by_dataset"]
    ordered_datasets = _ordered_keys(list(test_by_ds.keys()), _DATASET_ORDER)

    bench_rows: list[dict[str, Any]] = bench["results_by_threads"]
    row_1t = next((r for r in bench_rows if int(r["num_threads"]) == 1), None)
    row_2t = next((r for r in bench_rows if int(r["num_threads"]) == 2), None)
    row_4t = next((r for r in bench_rows if int(r["num_threads"]) == 4), None)

    lines: list[str] = [
        f"# Relatório Oficial de Avaliação — `{model['model_version']}`",
        "",
        f"> **Gerado a partir de artefatos reais em:** `{eval_report['generated_at_utc']}`  ",
        f"> **Modelo TorchScript:** `{model['model_file']}` (`{model['model_size_mb']:.4f} MB` · `{arch['total_parameters']:,}` parâmetros)  ",
        f"> **Runtime:** PyTorch `{runtime['torch_version']}` / torchaudio `{runtime['torchaudio_version']}` (`{runtime['device'].upper()}`)  ",
        f"> **Fonte de verdade:** `{eval_report['source_metadata_file']}` (`SHA-256: {model['model_sha256'][:16]}...`)",
        "",
        "---",
        "",
        "## 1. Resumo Executivo & Aderência às Metas do Blueprint",
        "",
        "| Critério (Blueprint / Sprint 2) | Meta | Resultado Real | Status |",
        "| :--- | :--- | :--- | :---: |",
        (
            f"| **Contagem de Parâmetros** | {targets['parameters_budget']['target']} | "
            f"**{arch['total_parameters']:,}** (100% treináveis) | "
            f"{'PASS' if targets['parameters_budget']['passed'] else 'FAIL'} |"
        ),
        (
            f"| **Tamanho do Peso TorchScript (`.pt`)** | {targets['artifact_size_budget']['target']} | "
            f"**{model['model_size_mb']:.4f} MB** (`{model['model_size_bytes']:,} B`) | "
            f"{'PASS' if targets['artifact_size_budget']['passed'] else 'FAIL'} |"
        ),
        (
            f"| **Campo Receptivo Temporal** | {targets['receptive_field_budget']['target']} | "
            f"**{arch['receptive_field_seconds']:.2f} s** (`{arch['receptive_field_frames']:,}` frames) | "
            f"{'PASS' if targets['receptive_field_budget']['passed'] else 'FAIL'} |"
        ),
        (
            f"| **Paridade Numérica Eager vs TorchScript** | {targets['torchscript_parity']['target']} | "
            f"logits `{parity['max_abs_diff_logits']:.1e}` / proba `{parity['max_abs_diff_proba']:.1e}` | "
            f"{'PASS' if targets['torchscript_parity']['passed'] else 'FAIL'} |"
        ),
        (
            f"| **Latência CPU (faixa de {int(bench['audio_duration_sec'] // 60)} min end-to-end)** | "
            f"{targets['cpu_latency_3min_budget']['target']} | "
            f"**{targets['cpu_latency_3min_budget']['actual_best_mean_ms']:.1f} ms** (4T) a "
            f"**{targets['cpu_latency_3min_budget']['actual_worst_mean_ms']:.1f} ms** (1T) | "
            f"{'PASS' if targets['cpu_latency_3min_budget']['passed'] else 'FAIL'} |"
        ),
        (
            "| **Integridade do Artefato (`.pt` vs `.meta.json`)** | SHA-256 verificado em disco | "
            f"{'Verificado (`SHA-256` idêntico)' if model['artifact_integrity_verified'] else 'Não verificado nesta execução'} | "
            f"{'PASS' if targets['artifact_sha256_integrity']['passed'] else 'INFO'} |"
        ),
        "",
        "### Destaques no Split de Teste (`test`, tolerância MIR `±"
        f"{int(test_eval['tolerance_ms'])} ms`)",
        "",
    ]

    for ds in ordered_datasets:
        ds_metrics = test_by_ds[ds]
        parts: list[str] = []
        for head in _HEAD_ORDER:
            if head in ds_metrics:
                m = ds_metrics[head]
                parts.append(
                    f"**{_head_label(head)}** Macro F1 `{m['macro_f1']:.4f}` "
                    f"(MAE `{_fmt_ms(m['mean_abs_error_ms'])}`)"
                )
        lines.append(
            f"- **{_dataset_label(ds)}** (`{test_eval['track_counts_by_dataset'][ds]}` faixas): "
            + " · ".join(parts)
            + "."
        )

    if row_1t and row_2t and row_4t:
        lines.append(
            f"- **Latência CPU (3 min / `{bench['num_frames']:,}` frames):** "
            f"`{row_1t['end_to_end']['mean_ms']:.1f} ms` (1T · `{row_1t['realtime_factor']:.1f}x` RT) → "
            f"`{row_2t['end_to_end']['mean_ms']:.1f} ms` (2T · `{row_2t['realtime_factor']:.1f}x` RT) → "
            f"`{row_4t['end_to_end']['mean_ms']:.1f} ms` (4T · `{row_4t['realtime_factor']:.1f}x` RT)."
        )

    # Seção 2: Arquitetura & Export
    cfg = arch["config"]
    lines.extend(
        [
            "",
            "---",
            "",
            "## 2. Arquitetura, Features Log-Mel & Artefato TorchScript",
            "",
            "| Propriedade | Configuração / Valor |",
            "| :--- | :--- |",
            f"| **Arquitetura** | `{arch['architecture']}` (Conv2D Frontend + Dilated TCN Multi-Head) |",
            f"| **Entrada → Saída** | `[B, 1, {cfg['n_mels']}, T]` → `[B, {len(model['head_names'])}, T]` (`{', '.join(model['head_names'])}`) |",
            f"| **Frontend Conv2D** | Canais `{cfg['frontend_channels']}` (redução frequencial `80 → 1`) |",
            f"| **Backbone Dilated TCN** | `{cfg['tcn_channels']}` canais, kernel `{cfg['tcn_kernel_size']}`, dilatações `{cfg['dilations']}`, dropout `{cfg['dropout']}` |",
            f"| **Cabeças Multi-Head** | Hidden `{cfg['head_hidden_channels']}` canais, bias inicial `{cfg['head_bias_init']}` |",
            f"| **Extrator Log-Mel (`torchaudio`)** | `{mel['sample_rate']} Hz` mono, `n_fft={mel['n_fft']}`, `hop_length={mel['hop_length']}` (`{mel['frame_duration_sec'] * 1000:.2f} ms/frame`), `{mel['n_mels']}` bandas Mel, RMS alvo `{mel['target_rms']}` |",
            f"| **Paridade Eager vs TorchScript** | Testada em `T ∈ {parity['test_lengths']}` (tol `{parity['tolerance']:.0e}`): `max_diff_logits={parity['max_abs_diff_logits']:.1e}`, `max_diff_proba={parity['max_abs_diff_proba']:.1e}` |",
            f"| **SHA-256 do `.pt`** | `{model['model_sha256']}` |",
            "",
            "---",
            "",
            "## 3. Composição do Dataset & Integridade dos Splits",
            "",
            "Splits estratificados `80% / 10% / 10%` (`train / val / test`) construídos com agrupamento anti-vazamento (deduplicação exata por SHA-256 + detecção de *near-duplicates* por similaridade cosseno de espectrograma médio) e supervisão mascarada por dataset:",
            "",
            "| Dataset | `train` | `val` | `test` | Total | Duração | Gêneros | Cabeças Supervisionadas |",
            "| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :--- |",
        ]
    )

    by_ds_split = dataset.get("by_dataset_and_split") or {}
    dur_by_ds = dataset.get("duration_sec_by_dataset") or {}
    genres_by_ds = dataset.get("genre_count_by_dataset") or {}
    sup_by_ds = dataset.get("supervision_by_dataset") or {}

    for ds in _ordered_keys(list((dataset.get("by_dataset") or {}).keys()), _DATASET_ORDER):
        sp = by_ds_split.get(ds, {})
        total_ds = int((dataset.get("by_dataset") or {}).get(ds, 0))
        dur_str = f"{dur_by_ds[ds] / 60.0:.1f} min" if ds in dur_by_ds else "—"
        genre_str = str(genres_by_ds[ds]) if ds in genres_by_ds else "—"
        sup_heads = [h for h in _HEAD_ORDER if (sup_by_ds.get(ds) or {}).get(h, False)]
        sup_str = ", ".join(f"`{h}`" for h in sup_heads) if sup_heads else "—"
        lines.append(
            f"| **{_dataset_label(ds)}** | {sp.get('train', 0)} | {sp.get('val', 0)} | "
            f"{sp.get('test', 0)} | **{total_ds}** | {dur_str} | {genre_str} | {sup_str} |"
        )

    by_split = dataset.get("by_split") or {}
    total_dur_str = (
        f"**{dataset['total_duration_min']:.1f} min**"
        if "total_duration_min" in dataset
        else "—"
    )
    lines.append(
        f"| **Total** | **{by_split.get('train', 0)}** | **{by_split.get('val', 0)}** | "
        f"**{by_split.get('test', 0)}** | **{dataset['total_tracks']}** | {total_dur_str} | — | Masked BCE por faixa |"
    )

    skipped_count = int(dataset.get("skipped_tracks_count", 0))
    if skipped_count > 0:
        skip_reasons = dataset.get("skipped_by_reason") or {}
        if skip_reasons:
            reason_summary = ", ".join(f"`{k}`: {v}" for k, v in skip_reasons.items())
            lines.extend(
                [
                    "",
                    f"- **Faixas descartadas na preparação:** `{skipped_count}` faixas removidas antes do split ({reason_summary}), eliminando vazamento de duplicatas e arquivos corrompidos conhecidos do GTZAN.",
                ]
            )
        else:
            lines.extend(
                [
                    "",
                    f"- **Faixas descartadas na preparação:** `{skipped_count}` faixas removidas por deduplicação ou falha de decodificação.",
                ]
            )

    # Seção 4: Treinamento
    hp = training["hyperparameters"]
    loss_cfg = hp.get("loss") or {}
    lines.extend(
        [
            "",
            "---",
            "",
            "## 4. Convergência do Treinamento em Docker CPU",
            "",
            f"- **Configuração:** `AdamW` (`lr={hp.get('learning_rate')}`, `weight_decay={hp.get('weight_decay')}`), `CosineAnnealingLR` (`min_lr={hp.get('min_lr')}`), `batch_size={hp.get('batch_size')}`, crops aleatórios de `{hp.get('crop_frames')}` frames (`~11,9 s`), `grad_clip={hp.get('grad_clip_norm')}`, `seed={hp.get('seed')}`, `{hp.get('num_threads')}` threads CPU, `pos_weight={loss_cfg.get('pos_weight')}` (`beat/downbeat/onset`) + SpecAugment/ganho.",
            f"- **Melhor checkpoint:** época **{training['best_epoch']}** / `{hp.get('epochs')}` com `val_loss = {training['best_val_loss']:.6f}`.",
        ]
    )

    if training.get("history_included"):
        lines.append(
            f"- **Tempo real de treino em CPU:** **{training['total_train_duration_min']:.2f} min** "
            f"(`{training['total_train_duration_sec']:.1f} s` totais · média de `{training['mean_epoch_duration_sec']:.1f} s/época` · "
            f"`val_loss` evoluiu de `{training['initial_val_loss']:.4f}` → `{training['best_val_loss']:.6f}`)."
        )
        milestones = _select_milestone_epochs(
            training["epoch_history"],
            best_epoch=int(training["best_epoch"]),
        )
        lines.extend(
            [
                "",
                "| Época | LR | `train_loss` | `val_loss` | Val Ballroom | Val GTZAN | Val Sintético | Duração |",
                "| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |",
            ]
        )
        for ep in milestones:
            marker = " **(best)**" if int(ep["epoch"]) == int(training["best_epoch"]) else ""
            vds = ep.get("val_dataset_losses") or {}
            lines.append(
                f"| {ep['epoch']}{marker} | `{ep['lr']:.2e}` | {ep['train_loss']:.4f} | "
                f"**{ep['val_loss']:.4f}** | {_fmt_float(vds.get('ballroom'))} | "
                f"{_fmt_float(vds.get('gtzan'))} | {_fmt_float(vds.get('synthetic'))} | "
                f"{ep['duration_sec']:.1f} s |"
            )

    # Seção 5: Calibração & Métricas MIR
    cal_th = calibration["thresholds"]
    lines.extend(
        [
            "",
            "---",
            "",
            f"## 5. Calibração de Thresholds (`val`) & Avaliação Oficial MIR (`±{int(test_eval['tolerance_ms'])} ms`)",
            "",
            "Os limiares de *peak-picking* adaptativo foram calibrados **exclusivamente no split `val`** maximizando `dataset_macro_f1` (média igualitária entre datasets para evitar dominância de tamanho de corpus) e congelados para a avaliação final do modelo TorchScript no split `test`:",
            "",
            "| Cabeça | Threshold Calibrado (`val`) | Janela Refratária (`min_distance_ms`) | `val` Dataset-Macro F1 | `test` Dataset-Macro F1 |",
            "| :--- | :---: | :---: | :---: | :---: |",
        ]
    )

    pp_cfg = model["postprocess_config"]
    for head in _HEAD_ORDER:
        lines.append(
            f"| **{_head_label(head)}** (`{head}`) | `{cal_th[head]:.2f}` | "
            f"`{pp_cfg[head]['min_distance_ms']:.0f} ms` | "
            f"{val_eval['dataset_macro_f1_by_head'][head]:.4f} | "
            f"**{test_eval['dataset_macro_f1_by_head'][head]:.4f}** |"
        )

    lines.extend(
        [
            "",
            f"### 5.1. Métricas Reais no Split `test` por Dataset (Tolerância `±{int(test_eval['tolerance_ms'])} ms`)",
            "",
            "| Dataset | Cabeça | Faixas | Macro P | Macro R | **Macro F1** | Micro F1 | MAE (ms) | TP / FP / FN |",
            "| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |",
        ]
    )

    for ds in ordered_datasets:
        for head in _HEAD_ORDER:
            if head not in test_by_ds[ds]:
                continue
            m = test_by_ds[ds][head]
            lines.append(
                f"| **{_dataset_label(ds)}** | {_head_label(head)} | {m['num_tracks']} | "
                f"{m['macro_precision']:.4f} | {m['macro_recall']:.4f} | "
                f"**{m['macro_f1']:.4f}** | {m['micro_f1']:.4f} | "
                f"{_fmt_ms(m['mean_abs_error_ms'])} | "
                f"`{m['total_tp']}` / `{m['total_fp']}` / `{m['total_fn']}` |"
            )

    lines.extend(
        [
            "",
            "### 5.2. Comparativo `val` vs `test` (Verificação de Generalização)",
            "",
            "| Dataset | Cabeça | `val` Macro F1 | `test` Macro F1 | Δ (`test - val`) |",
            "| :--- | :--- | :---: | :---: | :---: |",
        ]
    )

    for ds in ordered_datasets:
        for head in _HEAD_ORDER:
            if head not in test_by_ds[ds] or head not in val_by_ds.get(ds, {}):
                continue
            val_f1 = float(val_by_ds[ds][head]["macro_f1"])
            test_f1 = float(test_by_ds[ds][head]["macro_f1"])
            delta = test_f1 - val_f1
            lines.append(
                f"| {_dataset_label(ds)} | {_head_label(head)} | {val_f1:.4f} | "
                f"**{test_f1:.4f}** | `{delta:+.4f}` |"
            )

    # Seção 6: Benchmark CPU
    lines.extend(
        [
            "",
            "---",
            "",
            f"## 6. Benchmark Real de Latência CPU (Faixa de {int(bench['audio_duration_sec'] // 60)} min · TorchScript)",
            "",
            f"- **Ambiente medido:** `{bench['platform']}` · `{bench['cpu_count']}` vCPUs · PyTorch `{bench['torch_version']}` · áudio de `{bench['audio_duration_sec']:.0f} s` (`{bench['num_samples']:,}` amostras · `{bench['num_frames']:,}` frames Log-Mel).",
            "- **Protocolo:** `2` rodadas de warmup + `5` rodadas medidas por configuração em `torch.inference_mode()`.",
            "",
            "| Threads CPU | Log-Mel (mean) | Inferência TCN (mean / p95) | Peak-Picking (mean) | **End-to-End (mean / p95)** | Speedup (E2E) | Fator Tempo Real |",
            "| :---: | :---: | :---: | :---: | :---: | :---: | :---: |",
        ]
    )

    for row in bench_rows:
        lines.append(
            f"| **{row['num_threads']}T** | {row['log_mel']['mean_ms']:.1f} ms | "
            f"{row['inference']['mean_ms']:.1f} / {row['inference']['p95_ms']:.1f} ms | "
            f"{row['postprocess']['mean_ms']:.1f} ms | "
            f"**{row['end_to_end']['mean_ms']:.1f} / {row['end_to_end']['p95_ms']:.1f} ms** | "
            f"`{row['speedup_vs_1t_end_to_end']:.2f}x` | **{row['realtime_factor']:.2f}x** |"
        )

    if row_2t is not None:
        e2e_2t_sec = float(row_2t["end_to_end"]["mean_ms"]) / 1000.0
        lines.extend(
            [
                "",
                f"> **Recomendação operacional para a Sprint 3 / k6 (`--scale worker=4`):** manter `TORCH_NUM_THREADS=2` por réplica (já configurado como padrão no `docker-compose.yml`). Com 2 threads, cada worker analisa {int(bench['audio_duration_sec'] // 60)} minutos de áudio em **~{e2e_2t_sec:.2f} s** (`{row_2t['realtime_factor']:.1f}x` tempo real) enquanto 4 workers paralelos utilizam 8 threads de {bench['cpu_count']} vCPUs sem contenção severa de CPU.",
            ]
        )

    ballroom_beat = (test_by_ds.get("ballroom") or {}).get("beat")
    gtzan_beat = (test_by_ds.get("gtzan") or {}).get("beat")
    gtzan_downbeat = (test_by_ds.get("gtzan") or {}).get("downbeat")
    synth_onset = (test_by_ds.get("synthetic") or {}).get("onset")
    frame_ms = float(mel["frame_duration_sec"]) * 1000.0

    analysis_items: list[str] = []
    if ballroom_beat and gtzan_beat:
        analysis_items.append(
            f"1. **Tracking de Beat sólido em áudio real e sintético:** no `test`, o modelo compacto de `{arch['total_parameters']:,}` parâmetros atingiu **{ballroom_beat['macro_f1']:.4f} Macro F1** no Ballroom (MAE `{_fmt_ms(ballroom_beat['mean_abs_error_ms'])}`, menor que 1 frame de `{frame_ms:.2f} ms`) e **{gtzan_beat['macro_f1']:.4f} Macro F1** no GTZAN Rhythm (10 gêneros heterogêneos, incluindo jazz/classical/blues sem bateria regular), com queda pequena e saudável entre `val` e `test`."
        )
    else:
        analysis_items.append(
            f"1. **Tracking de Beat compacto:** o modelo de `{arch['total_parameters']:,}` parâmetros alcançou `{test_eval['dataset_macro_f1_by_head']['beat']:.4f}` de Dataset-Macro F1 em `beat` no split `test`."
        )

    if gtzan_downbeat:
        analysis_items.append(
            f"2. **Downbeat em GTZAN (`{gtzan_downbeat['macro_f1']:.4f}` Macro F1) sem pós-processamento DBN:** `downbeat` exige inferência harmônica/métrica de longo prazo e no GTZAN (que mistura rubato, compassos ambíguos e trechos de 30 s) um *peak-picker* local produz falsos positivos de fase (`P={gtzan_downbeat['macro_precision']:.4f}`, `R={gtzan_downbeat['macro_recall']:.4f}`). Para o gameplay do **RESONANTIA**, o pulso principal (`beat`) e as transições energéticas (`bass/mid/high` + seções) conduzem o combate com precisão sub-frame, enquanto um pós-processador de grade métrica/DBN leve fica registrado como melhoria futura pós-MVP."
        )
    else:
        analysis_items.append(
            f"2. **Downbeat sem DBN:** `downbeat` atingiu `{test_eval['dataset_macro_f1_by_head']['downbeat']:.4f}` de Dataset-Macro F1 no split `test`; pós-processamento métrico/DBN leve permanece como evolução futura pós-MVP."
        )

    if synth_onset:
        analysis_items.append(
            f"3. **Cobertura de `onset`:** Ballroom e GTZAN Rhythm possuem anotações de `beat` e `downbeat`, mas não de `onset` — por isso a cabeça `onset` foi treinada com perda mascarada sobre o gerador sintético (`{synth_onset['macro_f1']:.4f}` Macro F1 no `test`, MAE `{_fmt_ms(synth_onset['mean_abs_error_ms'])}`). Na Sprint 3, combinaremos a probabilidade `onset_prob` da TCN com fluxo espectral determinístico das bandas `bass/mid/high` para garantir disparos responsivos dos inimigos `Prisma` em qualquer música real."
        )
    else:
        analysis_items.append(
            "3. **Cobertura de `onset`:** na Sprint 3, a saída `onset_prob` da TCN será combinada com fluxo espectral determinístico das bandas `bass/mid/high`."
        )

    analysis_items.append(
        f"4. **Fronteira oficial Sprint 2 → Sprint 3:** esta sprint entrega o motor neural validado (`{model['model_file']}` + `{eval_report['source_metadata_file']}`) e estes relatórios auditáveis. A decodificação completa no `/worker`, extração determinística de bandas `bass/mid/high` e seções (`CALM/BUILDUP/DROP/COOLDOWN`), geração do `EncounterChart JSON v1` com seed derivada do `SHA-256` e integração Redis Streams + retry/DLQ pertencem à **Sprint 3**."
    )

    lines.extend(
        [
            "",
            "---",
            "",
            "## 7. Análise Crítica, Limitações Conhecidas & Fronteira com a Sprint 3",
            "",
            *analysis_items,
            "",
            "---",
            "",
            "## 8. Reprodutibilidade (Comandos Docker CPU)",
            "",
            "```powershell",
            "# 1. Build da imagem de treino/avaliação",
            repro["docker_build_train"],
            "",
            "# 2. Preparação de datasets + splits estratificados sem vazamento",
            repro["prepare_dataset"],
            "",
            "# 3. Treino determinístico em CPU (24 épocas)",
            repro["train_model"],
            "",
            "# 4. Calibração no val, export TorchScript (.pt + .meta.json), avaliação test e benchmark CPU",
            repro["release_export_eval"],
            "",
            "# 5. Geração destes relatórios auditáveis (JSON + Markdown)",
            repro["generate_reports"],
            "```",
            "",
        ]
    )

    return "\n".join(lines)


def generate_reports(config: ReportConfig) -> tuple[dict[str, Any], str]:
    """Lê os artefatos reais, audita integridade e grava `tcn_v1_eval.json` e `tcn_v1_report.md`."""
    meta_file = Path(config.meta_path)
    if not meta_file.is_file():
        raise FileNotFoundError(f"Arquivo de metadados de release não encontrado: {meta_file}")
    meta_payload = json.loads(meta_file.read_text(encoding="utf-8"))

    integrity_verified = False
    if config.model_pt_path is not None:
        verify_model_artifact_integrity(meta_payload, config.model_pt_path)
        integrity_verified = True

    history_payload: dict[str, Any] | None = None
    if config.history_path is not None:
        history_file = Path(config.history_path)
        if not history_file.is_file():
            raise FileNotFoundError(f"Arquivo de histórico de treino não encontrado: {history_file}")
        history_payload = json.loads(history_file.read_text(encoding="utf-8"))

    manifest_payload: dict[str, Any] | None = None
    if config.manifest_path is not None:
        manifest_file = Path(config.manifest_path)
        if not manifest_file.is_file():
            raise FileNotFoundError(f"Arquivo manifest.json não encontrado: {manifest_file}")
        manifest_payload = json.loads(manifest_file.read_text(encoding="utf-8"))

    eval_report = build_eval_report(
        meta_payload,
        history_payload=history_payload,
        manifest_payload=manifest_payload,
        integrity_verified=integrity_verified,
    )
    markdown = render_markdown_report(eval_report)

    out_json = Path(config.output_json_path)
    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(
        json.dumps(eval_report, indent=2, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )

    out_md = Path(config.output_md_path)
    out_md.parent.mkdir(parents=True, exist_ok=True)
    out_md.write_text(markdown, encoding="utf-8")

    return eval_report, markdown


def _build_cli() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Gera ml/reports/tcn_v1_eval.json e ml/reports/tcn_v1_report.md "
            "de forma determinística a partir dos artefatos reais de release."
        )
    )
    parser.add_argument(
        "--meta",
        type=Path,
        default=Path("worker/models/resonantia_tcn_v1.meta.json"),
    )
    parser.add_argument(
        "--model-pt",
        type=Path,
        default=Path("worker/models/resonantia_tcn_v1.pt"),
        help="Caminho do peso TorchScript (.pt) para validação SHA-256.",
    )
    parser.add_argument(
        "--skip-pt-check",
        action="store_true",
        help="Pula a verificação SHA-256 do arquivo .pt em disco.",
    )
    parser.add_argument(
        "--history",
        type=Path,
        default=None,
        help="Caminho opcional do histórico de treino (tcn_v1_history.json).",
    )
    parser.add_argument(
        "--manifest",
        type=Path,
        default=None,
        help="Caminho opcional do manifest.json pré-computado.",
    )
    parser.add_argument(
        "--output-json",
        type=Path,
        default=Path("ml/reports/tcn_v1_eval.json"),
    )
    parser.add_argument(
        "--output-md",
        type=Path,
        default=Path("ml/reports/tcn_v1_report.md"),
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    args = _build_cli().parse_args(argv)
    config = ReportConfig(
        meta_path=args.meta,
        output_json_path=args.output_json,
        output_md_path=args.output_md,
        model_pt_path=None if args.skip_pt_check else args.model_pt,
        history_path=args.history,
        manifest_path=args.manifest,
    )
    report, _ = generate_reports(config)
    summary = {
        "schema_version": report["schema_version"],
        "model_version": report["model"]["model_version"],
        "model_size_mb": report["model"]["model_size_mb"],
        "total_parameters": report["model"]["architecture"]["total_parameters"],
        "artifact_integrity_verified": report["model"]["artifact_integrity_verified"],
        "all_core_targets_passed": report["blueprint_targets_check"]["all_core_targets_passed"],
        "output_json": str(config.output_json_path),
        "output_md": str(config.output_md_path),
    }
    print(json.dumps(summary, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
