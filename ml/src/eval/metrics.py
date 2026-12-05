"""Métricas padrão MIR (±70 ms) e calibração de thresholds no split de validação.

Implementa:
  - Emparelhamento bipartido 1-para-1 exato dentro de tolerância `±70 ms` (Precision,
    Recall, F1 e erro absoluto médio em ms), matematicamente equivalente ao `mir_eval`
    em complexidade O(N + M) sobre timestamps ordenados;
  - Coleta determinística de probabilidades de faixa inteira (`torch.inference_mode()`);
  - Avaliação estratificada por dataset (`ballroom`, `gtzan`, `synthetic`) respeitando
    máscaras de supervisão (`has_beat`, `has_downbeat`, `has_onset`);
  - Calibração em 2 estágios (grade grossa + refinamento fino) no split `val`.
"""

from __future__ import annotations

from collections import defaultdict
from collections.abc import Sequence
from dataclasses import asdict, dataclass
import json
import math
from pathlib import Path
from typing import Any, Literal

import numpy as np
import torch

from resonantia_ml.data.audio_features import LogMelConfig
from resonantia_ml.data.prepare_dataset import SplitName
from resonantia_ml.eval.postprocess import (
    DEFAULT_FRAME_DURATION_SEC,
    PostProcessConfig,
    pick_peaks_1d,
    pick_peaks_multihead,
)
from resonantia_ml.models.tcn import HEAD_NAMES

DEFAULT_TOLERANCE_MS: float = 70.0
DEFAULT_TRIM_START_MS: float = 0.0

CalibrationObjective = Literal["dataset_macro_f1", "track_macro_f1"]


@dataclass(frozen=True, slots=True)
class EventMatchResult:
    """Resultado de emparelhamento 1-para-1 de eventos temporais em uma faixa."""

    tp: int
    fp: int
    fn: int
    precision: float
    recall: float
    f1: float
    mean_abs_error_ms: float | None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True, slots=True)
class TrackPrediction:
    """Probabilidades preditas para uma faixa inteira pareadas ao ground-truth em ms."""

    track_uid: str
    dataset: str
    genre: str
    split: SplitName
    probabilities: np.ndarray
    ground_truth_ms: dict[str, tuple[float, ...]]
    head_mask: dict[str, bool]
    duration_sec: float
    frame_duration_sec: float


@dataclass(frozen=True, slots=True)
class HeadEvaluationSummary:
    """Agregação macro e micro de Precision/Recall/F1 para uma cabeça."""

    head: str
    num_tracks: int
    total_tp: int
    total_fp: int
    total_fn: int
    macro_precision: float
    macro_recall: float
    macro_f1: float
    micro_precision: float
    micro_recall: float
    micro_f1: float
    mean_abs_error_ms: float | None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True, slots=True)
class SplitEvaluationReport:
    """Relatório completo de avaliação MIR em um split (val ou test)."""

    split: SplitName
    tolerance_ms: float
    trim_start_ms: float
    thresholds: dict[str, float]
    overall_by_head: dict[str, HeadEvaluationSummary]
    dataset_macro_f1_by_head: dict[str, float]
    by_dataset: dict[str, dict[str, HeadEvaluationSummary]]
    track_counts_by_dataset: dict[str, int]

    def to_dict(self) -> dict[str, Any]:
        return {
            "split": self.split,
            "tolerance_ms": self.tolerance_ms,
            "trim_start_ms": self.trim_start_ms,
            "thresholds": dict(self.thresholds),
            "overall_by_head": {k: v.to_dict() for k, v in self.overall_by_head.items()},
            "dataset_macro_f1_by_head": dict(self.dataset_macro_f1_by_head),
            "by_dataset": {
                ds: {head: summary.to_dict() for head, summary in head_map.items()}
                for ds, head_map in self.by_dataset.items()
            },
            "track_counts_by_dataset": dict(self.track_counts_by_dataset),
        }


@dataclass(frozen=True, slots=True)
class CalibrationResult:
    """Resumo da calibração de thresholds executada no split de validação."""

    thresholds: dict[str, float]
    objective: CalibrationObjective
    tolerance_ms: float
    trim_start_ms: float
    val_score_by_head: dict[str, float]
    val_dataset_f1_by_head: dict[str, dict[str, float]]
    evaluated_candidates_per_head: dict[str, int]

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


def _prepare_event_times(events_ms: Sequence[float], trim_start_ms: float) -> list[float]:
    return sorted(
        float(t)
        for t in events_ms
        if math.isfinite(float(t)) and float(t) >= trim_start_ms
    )


def _compute_prf(tp: int, fp: int, fn: int) -> tuple[float, float, float]:
    if tp == 0 and fp == 0 and fn == 0:
        return 1.0, 1.0, 1.0
    precision = float(tp) / float(tp + fp) if (tp + fp) > 0 else 1.0
    recall = float(tp) / float(tp + fn) if (tp + fn) > 0 else 1.0
    denom = precision + recall
    f1 = (2.0 * precision * recall / denom) if denom > 0.0 else 0.0
    return precision, recall, f1


def match_events_with_tolerance(
    reference_ms: Sequence[float],
    predicted_ms: Sequence[float],
    *,
    tolerance_ms: float = DEFAULT_TOLERANCE_MS,
    trim_start_ms: float = DEFAULT_TRIM_START_MS,
) -> EventMatchResult:
    """Calcula Precision, Recall e F1 padrão MIR com emparelhamento 1-para-1 ótimo.

    Para eventos 1D ordenados e janelas simétricas de mesmo raio `±tolerance_ms`,
    o algoritmo guloso two-pointer encontra emparelhamento bipartido de cardinalidade
    máxima exata em O(N + M).
    """
    if not math.isfinite(tolerance_ms) or tolerance_ms < 0.0:
        raise ValueError(f"tolerance_ms deve ser >= 0.0; recebido: {tolerance_ms}")
    if not math.isfinite(trim_start_ms) or trim_start_ms < 0.0:
        raise ValueError(f"trim_start_ms deve ser >= 0.0; recebido: {trim_start_ms}")

    ref = _prepare_event_times(reference_ms, trim_start_ms)
    pred = _prepare_event_times(predicted_ms, trim_start_ms)

    n_ref = len(ref)
    n_pred = len(pred)
    if n_ref == 0 and n_pred == 0:
        return EventMatchResult(
            tp=0,
            fp=0,
            fn=0,
            precision=1.0,
            recall=1.0,
            f1=1.0,
            mean_abs_error_ms=None,
        )
    if n_ref == 0:
        return EventMatchResult(
            tp=0,
            fp=n_pred,
            fn=0,
            precision=0.0,
            recall=1.0,
            f1=0.0,
            mean_abs_error_ms=None,
        )
    if n_pred == 0:
        return EventMatchResult(
            tp=0,
            fp=0,
            fn=n_ref,
            precision=1.0,
            recall=0.0,
            f1=0.0,
            mean_abs_error_ms=None,
        )

    tol = float(tolerance_ms) + 1e-9
    i = 0
    j = 0
    tp = 0
    abs_err_sum = 0.0

    while i < n_ref and j < n_pred:
        diff = pred[j] - ref[i]
        if abs(diff) <= tol:
            tp += 1
            abs_err_sum += abs(diff)
            i += 1
            j += 1
        elif pred[j] < ref[i] - tol:
            j += 1
        else:
            i += 1

    fp = n_pred - tp
    fn = n_ref - tp
    precision, recall, f1 = _compute_prf(tp, fp, fn)
    mae_ms = round(abs_err_sum / float(tp), 4) if tp > 0 else None
    return EventMatchResult(
        tp=tp,
        fp=fp,
        fn=fn,
        precision=round(precision, 6),
        recall=round(recall, 6),
        f1=round(f1, 6),
        mean_abs_error_ms=mae_ms,
    )


def _predict_probabilities(
    model: torch.nn.Module | torch.jit.ScriptModule,
    log_mel_batch: torch.Tensor,
) -> torch.Tensor:
    if hasattr(model, "predict_proba"):
        return model.predict_proba(log_mel_batch)  # type: ignore[operator]
    return torch.sigmoid(model(log_mel_batch))


def collect_split_predictions(
    model: torch.nn.Module | torch.jit.ScriptModule,
    manifest_path: str | Path,
    *,
    split: SplitName,
    datasets: Sequence[str] | None = None,
) -> list[TrackPrediction]:
    """Executa inferência em faixa inteira no split informado e coleta ground-truth em ms."""
    manifest_file = Path(manifest_path)
    if not manifest_file.is_file():
        raise FileNotFoundError(f"manifest.json não encontrado: {manifest_file}")

    payload = json.loads(manifest_file.read_text(encoding="utf-8"))
    allowed_datasets = set(datasets) if datasets is not None else None
    root_dir = manifest_file.parent

    default_mel_cfg = (
        LogMelConfig.from_dict(payload["log_mel_config"])
        if isinstance(payload.get("log_mel_config"), dict)
        else LogMelConfig()
    )

    was_training = bool(getattr(model, "training", False))
    model.eval()
    predictions: list[TrackPrediction] = []

    try:
        with torch.inference_mode():
            for raw in payload.get("tracks", []):
                if raw.get("split") != split:
                    continue
                ds_name = str(raw.get("dataset", ""))
                if allowed_datasets is not None and ds_name not in allowed_datasets:
                    continue

                tensor_path = root_dir / str(raw["tensor_path"])
                if not tensor_path.is_file():
                    raise FileNotFoundError(f"Tensor pré-computado ausente: {tensor_path}")

                bundle = torch.load(tensor_path, map_location="cpu", weights_only=True)
                log_mel = bundle["log_mel"].to(dtype=torch.float32).contiguous()
                mask = bundle["mask"].to(dtype=torch.float32).tolist()

                probs = _predict_probabilities(model, log_mel.unsqueeze(0))[0]
                probs_np = probs.detach().to(device="cpu", dtype=torch.float32).numpy().copy()

                sr = int(bundle.get("sample_rate", default_mel_cfg.sample_rate))
                hop = int(bundle.get("hop_length", default_mel_cfg.hop_length))
                frame_dur_sec = float(hop) / float(sr)

                gt_map: dict[str, tuple[float, ...]] = {
                    "beat": tuple(float(v) for v in bundle["beats_ms"].tolist()),
                    "downbeat": tuple(float(v) for v in bundle["downbeats_ms"].tolist()),
                    "onset": tuple(float(v) for v in bundle["onsets_ms"].tolist()),
                }
                head_mask: dict[str, bool] = {
                    "beat": bool(mask[0] > 0.0 and len(gt_map["beat"]) > 0),
                    "downbeat": bool(mask[1] > 0.0 and len(gt_map["downbeat"]) > 0),
                    "onset": bool(mask[2] > 0.0 and len(gt_map["onset"]) > 0),
                }

                predictions.append(
                    TrackPrediction(
                        track_uid=str(raw["track_uid"]),
                        dataset=ds_name,
                        genre=str(raw.get("genre", "unknown")),
                        split=split,
                        probabilities=probs_np,
                        ground_truth_ms=gt_map,
                        head_mask=head_mask,
                        duration_sec=float(bundle.get("duration_sec", raw.get("duration_sec", 0.0))),
                        frame_duration_sec=frame_dur_sec,
                    )
                )
    finally:
        if was_training:
            model.train()

    if not predictions:
        raise ValueError(
            f"Nenhuma faixa encontrada em '{manifest_file}' para split={split!r}"
        )
    return predictions


def _aggregate_head_results(
    head: str,
    results: Sequence[EventMatchResult],
) -> HeadEvaluationSummary:
    n = len(results)
    if n == 0:
        return HeadEvaluationSummary(
            head=head,
            num_tracks=0,
            total_tp=0,
            total_fp=0,
            total_fn=0,
            macro_precision=0.0,
            macro_recall=0.0,
            macro_f1=0.0,
            micro_precision=0.0,
            micro_recall=0.0,
            micro_f1=0.0,
            mean_abs_error_ms=None,
        )

    total_tp = sum(r.tp for r in results)
    total_fp = sum(r.fp for r in results)
    total_fn = sum(r.fn for r in results)
    macro_p = sum(r.precision for r in results) / float(n)
    macro_r = sum(r.recall for r in results) / float(n)
    macro_f1 = sum(r.f1 for r in results) / float(n)
    micro_p, micro_r, micro_f1 = _compute_prf(total_tp, total_fp, total_fn)

    mae_values = [r.mean_abs_error_ms for r in results if r.mean_abs_error_ms is not None]
    mean_mae = round(sum(mae_values) / float(len(mae_values)), 4) if mae_values else None

    return HeadEvaluationSummary(
        head=head,
        num_tracks=n,
        total_tp=total_tp,
        total_fp=total_fp,
        total_fn=total_fn,
        macro_precision=round(macro_p, 6),
        macro_recall=round(macro_r, 6),
        macro_f1=round(macro_f1, 6),
        micro_precision=round(micro_p, 6),
        micro_recall=round(micro_r, 6),
        micro_f1=round(micro_f1, 6),
        mean_abs_error_ms=mean_mae,
    )


def evaluate_predictions(
    predictions: Sequence[TrackPrediction],
    postprocess_config: PostProcessConfig | None = None,
    *,
    split: SplitName = "test",
    tolerance_ms: float = DEFAULT_TOLERANCE_MS,
    trim_start_ms: float = DEFAULT_TRIM_START_MS,
    mel_config: LogMelConfig | None = None,
) -> SplitEvaluationReport:
    """Avalia predições pré-coletadas reportando métricas MIR globais e por dataset."""
    if not predictions:
        raise ValueError("predictions não pode estar vazio.")

    pp_cfg = postprocess_config if postprocess_config is not None else PostProcessConfig()
    overall_results: dict[str, list[EventMatchResult]] = {head: [] for head in HEAD_NAMES}
    by_dataset_results: dict[str, dict[str, list[EventMatchResult]]] = defaultdict(
        lambda: {head: [] for head in HEAD_NAMES}
    )
    track_counts: dict[str, int] = defaultdict(int)

    for pred in predictions:
        track_counts[pred.dataset] += 1
        dt_sec = mel_config.frame_duration_sec if mel_config is not None else pred.frame_duration_sec
        detected = pick_peaks_multihead(
            pred.probabilities,
            pp_cfg,
            frame_duration_sec=dt_sec,
        )
        for head in HEAD_NAMES:
            if not pred.head_mask.get(head, False):
                continue
            res = match_events_with_tolerance(
                pred.ground_truth_ms[head],
                detected[head],
                tolerance_ms=tolerance_ms,
                trim_start_ms=trim_start_ms,
            )
            overall_results[head].append(res)
            by_dataset_results[pred.dataset][head].append(res)

    overall_by_head = {
        head: _aggregate_head_results(head, overall_results[head])
        for head in HEAD_NAMES
    }

    by_dataset: dict[str, dict[str, HeadEvaluationSummary]] = {}
    for ds_name in sorted(by_dataset_results.keys()):
        by_dataset[ds_name] = {
            head: _aggregate_head_results(head, by_dataset_results[ds_name][head])
            for head in HEAD_NAMES
            if by_dataset_results[ds_name][head]
        }

    dataset_macro_f1: dict[str, float] = {}
    for head in HEAD_NAMES:
        ds_scores = [
            by_dataset[ds][head].macro_f1
            for ds in sorted(by_dataset.keys())
            if head in by_dataset[ds] and by_dataset[ds][head].num_tracks > 0
        ]
        dataset_macro_f1[head] = (
            round(sum(ds_scores) / float(len(ds_scores)), 6) if ds_scores else 0.0
        )

    return SplitEvaluationReport(
        split=split,
        tolerance_ms=tolerance_ms,
        trim_start_ms=trim_start_ms,
        thresholds=pp_cfg.thresholds_dict(),
        overall_by_head=overall_by_head,
        dataset_macro_f1_by_head=dataset_macro_f1,
        by_dataset=by_dataset,
        track_counts_by_dataset={ds: track_counts[ds] for ds in sorted(track_counts.keys())},
    )


def _score_head_threshold(
    predictions: Sequence[TrackPrediction],
    head_idx: int,
    head_name: str,
    head_cfg: Any,
    *,
    tolerance_ms: float,
    trim_start_ms: float,
    objective: CalibrationObjective,
    mel_config: LogMelConfig | None,
) -> tuple[float, dict[str, float]]:
    by_ds: dict[str, list[float]] = defaultdict(list)
    all_f1: list[float] = []

    for pred in predictions:
        if not pred.head_mask.get(head_name, False):
            continue
        dt_sec = mel_config.frame_duration_sec if mel_config is not None else pred.frame_duration_sec
        detected_ms = pick_peaks_1d(
            pred.probabilities[head_idx],
            head_cfg,
            frame_duration_sec=dt_sec,
        )
        res = match_events_with_tolerance(
            pred.ground_truth_ms[head_name],
            detected_ms,
            tolerance_ms=tolerance_ms,
            trim_start_ms=trim_start_ms,
        )
        all_f1.append(res.f1)
        by_ds[pred.dataset].append(res.f1)

    if not all_f1:
        return 0.0, {}

    ds_means = {
        ds: round(sum(vals) / float(len(vals)), 6)
        for ds, vals in sorted(by_ds.items())
        if vals
    }
    if objective == "dataset_macro_f1":
        score = sum(ds_means.values()) / float(len(ds_means))
    else:
        score = sum(all_f1) / float(len(all_f1))
    return score, ds_means


def calibrate_thresholds_on_predictions(
    val_predictions: Sequence[TrackPrediction],
    base_config: PostProcessConfig | None = None,
    *,
    tolerance_ms: float = DEFAULT_TOLERANCE_MS,
    trim_start_ms: float = DEFAULT_TRIM_START_MS,
    coarse_grid: Sequence[float] | None = None,
    refine_step: float = 0.01,
    refine_radius: float = 0.05,
    objective: CalibrationObjective = "dataset_macro_f1",
    mel_config: LogMelConfig | None = None,
) -> tuple[PostProcessConfig, CalibrationResult]:
    """Calibra thresholds de beat, downbeat e onset maximizando F1 (±70 ms) no split val."""
    if not val_predictions:
        raise ValueError("val_predictions não pode estar vazio.")
    if objective not in ("dataset_macro_f1", "track_macro_f1"):
        raise ValueError(f"objective inválido: {objective!r}")
    if refine_step <= 0.0 or refine_radius < 0.0:
        raise ValueError("refine_step deve ser > 0 e refine_radius >= 0.")

    base = base_config if base_config is not None else PostProcessConfig()
    coarse = (
        tuple(round(float(t), 4) for t in coarse_grid)
        if coarse_grid is not None
        else tuple(round(0.10 + 0.05 * i, 4) for i in range(17))  # 0.10 .. 0.90
    )
    if not coarse or any(not (0.0 < t < 1.0) for t in coarse):
        raise ValueError(f"coarse_grid deve conter floats em (0, 1); recebido: {coarse}")

    calibrated_thresholds: dict[str, float] = {}
    best_scores: dict[str, float] = {}
    best_ds_f1: dict[str, dict[str, float]] = {}
    candidates_counted: dict[str, int] = {}

    for head_idx, head_name in enumerate(HEAD_NAMES):
        head_base = base.get_head(head_name)
        has_any = any(p.head_mask.get(head_name, False) for p in val_predictions)
        if not has_any:
            calibrated_thresholds[head_name] = round(head_base.threshold, 4)
            best_scores[head_name] = 0.0
            best_ds_f1[head_name] = {}
            candidates_counted[head_name] = 0
            continue

        evaluated: dict[float, tuple[float, dict[str, float]]] = {}

        def _eval_candidate(th: float) -> tuple[float, dict[str, float]]:
            key = round(float(th), 4)
            if key not in evaluated:
                evaluated[key] = _score_head_threshold(
                    val_predictions,
                    head_idx,
                    head_name,
                    head_base.with_threshold(key),
                    tolerance_ms=tolerance_ms,
                    trim_start_ms=trim_start_ms,
                    objective=objective,
                    mel_config=mel_config,
                )
            return evaluated[key]

        # Estágio 1: busca em grade grossa
        best_th = coarse[0]
        best_score = -1.0
        best_ds_map: dict[str, float] = {}

        for th in coarse:
            score, ds_map = _eval_candidate(th)
            if score > best_score + 1e-9:
                best_score = score
                best_th = th
                best_ds_map = ds_map

        # Estágio 2: refinamento fino ao redor do melhor ponto
        if refine_radius > 0.0:
            lo = max(0.05, best_th - refine_radius)
            hi = min(0.95, best_th + refine_radius)
            steps = int(round((hi - lo) / refine_step))
            for k in range(steps + 1):
                th = round(lo + k * refine_step, 4)
                if not (0.01 <= th <= 0.99):
                    continue
                score, ds_map = _eval_candidate(th)
                if score > best_score + 1e-9:
                    best_score = score
                    best_th = th
                    best_ds_map = ds_map

        calibrated_thresholds[head_name] = round(best_th, 4)
        best_scores[head_name] = round(best_score, 6)
        best_ds_f1[head_name] = best_ds_map
        candidates_counted[head_name] = len(evaluated)

    calibrated_cfg = base.with_thresholds(
        beat=calibrated_thresholds["beat"],
        downbeat=calibrated_thresholds["downbeat"],
        onset=calibrated_thresholds["onset"],
    )
    result = CalibrationResult(
        thresholds=calibrated_thresholds,
        objective=objective,
        tolerance_ms=tolerance_ms,
        trim_start_ms=trim_start_ms,
        val_score_by_head=best_scores,
        val_dataset_f1_by_head=best_ds_f1,
        evaluated_candidates_per_head=candidates_counted,
    )
    return calibrated_cfg, result
