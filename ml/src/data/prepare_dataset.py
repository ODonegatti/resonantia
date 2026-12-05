"""Pipeline de preparação, splits sem vazamento e pré-computação Log-Mel (/ml).

Unifica Ballroom, GTZAN Rhythm e o Gerador Sintético Determinístico em:
  - Tensores pré-computados `ml/datasets/processed/<dataset>/<track_uid>.pt`
    compatíveis com `torch.load(..., weights_only=True)` (PyTorch 2.6+);
  - Alvos frame-a-frame `[3, T]` (`beat`, `downbeat`, `onset`) com target widening;
  - Máscaras `[3]` (`has_beat`, `has_downbeat`, `has_onset`) para masked BCEWithLogitsLoss;
  - Manifesto reproduzível `ml/datasets/processed/manifest.json` com splits
    estratificados `train/val/test` sem vazamento (dedup SHA-256 + agrupamento acústico).
"""

from __future__ import annotations

import argparse
import hashlib
import json
import logging
import math
import re
from collections import Counter, defaultdict
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Literal

import torch

from resonantia_ml.data.audio_features import (
    LogMelConfig,
    build_mel_transform,
    extract_log_mel,
    extract_log_mel_from_file,
)
from resonantia_ml.data.download_datasets import (
    ANNOTATION_EXTENSIONS,
    AUDIO_EXTENSIONS,
)
from resonantia_ml.data.synthetic_generator import generate_synthetic_dataset

logger = logging.getLogger(__name__)

SourceDataset = Literal["ballroom", "gtzan", "synthetic"]
SplitName = Literal["train", "val", "test"]

ALL_SOURCE_DATASETS: tuple[SourceDataset, ...] = ("ballroom", "gtzan", "synthetic")
MANIFEST_SCHEMA_VERSION: str = "1.0"
DEFAULT_NEAR_DUPLICATE_COSINE: float = 0.995
_IGNORED_TEXT_STEMS: frozenset[str] = frozenset({"readme", "license", "copying", "changes", "authors"})
_SAFE_UID_RE = re.compile(r"[^A-Za-z0-9._-]+")


@dataclass(frozen=True, slots=True)
class TargetWideningConfig:
    """Configuração de suavização temporal (±radius frames) para alvos esparsos."""

    radius: int = 2
    weights: tuple[float, ...] = (1.0, 0.5, 0.25)

    def __post_init__(self) -> None:
        if self.radius < 0:
            raise ValueError(f"radius deve ser >= 0; recebido: {self.radius}")
        if len(self.weights) != self.radius + 1:
            raise ValueError(
                f"len(weights) deve ser radius + 1 ({self.radius + 1}); recebido: {len(self.weights)}"
            )
        if not math.isclose(self.weights[0], 1.0, abs_tol=1e-6):
            raise ValueError(f"weights[0] deve ser 1.0; recebido: {self.weights[0]}")
        if any(not (0.0 <= float(w) <= 1.0) for w in self.weights):
            raise ValueError(f"Todos os pesos devem estar em [0.0, 1.0]; recebido: {self.weights}")

    def to_dict(self) -> dict[str, Any]:
        return {"radius": self.radius, "weights": list(self.weights)}


@dataclass(frozen=True, slots=True)
class SplitRatios:
    """Proporções alvo para divisão estratificada train / val / test."""

    train: float = 0.80
    val: float = 0.10
    test: float = 0.10

    def __post_init__(self) -> None:
        for name, val in (("train", self.train), ("val", self.val), ("test", self.test)):
            if not (0.0 < val < 1.0):
                raise ValueError(f"SplitRatios.{name} deve estar em (0, 1); recebido: {val}")
        total = self.train + self.val + self.test
        if not math.isclose(total, 1.0, abs_tol=1e-6):
            raise ValueError(f"SplitRatios deve somar 1.0; soma recebida: {total:.6f}")

    def to_dict(self) -> dict[str, float]:
        return {"train": self.train, "val": self.val, "test": self.test}


@dataclass(frozen=True, slots=True)
class ParsedAnnotation:
    """Eventos temporais normalizados em milissegundos e máscaras de supervisão."""

    beats_ms: tuple[float, ...]
    downbeats_ms: tuple[float, ...]
    onsets_ms: tuple[float, ...]
    has_beat: bool
    has_downbeat: bool
    has_onset: bool


@dataclass(slots=True)
class _PreparedCandidate:
    """Registro intermediário em memória antes da atribuição final de splits."""

    track_uid: str
    dataset: SourceDataset
    genre: str
    audio_sha256: str
    duration_sec: float
    num_frames: int
    log_mel: torch.Tensor
    targets: torch.Tensor
    mask: torch.Tensor
    annotation: ParsedAnnotation
    profile_vec: torch.Tensor
    source_audio: str
    source_annotation: str | None
    leakage_group_id: str = ""
    split: SplitName = "train"


def _sanitize_uid(raw: str) -> str:
    cleaned = _SAFE_UID_RE.sub("_", raw.strip()).strip("_.")
    return cleaned or "track"


def _dedup_sorted_ms(values: Sequence[float]) -> tuple[float, ...]:
    valid = sorted({round(float(v), 4) for v in values if math.isfinite(v) and v >= 0.0})
    return tuple(valid)


def parse_beat_text_annotation(path: str | Path) -> ParsedAnnotation:
    """Lê arquivos `.beats` (Ballroom) ou `.txt` (GTZAN Rhythm) em 1 ou 2 colunas."""
    ann_path = Path(path)
    if not ann_path.is_file():
        raise FileNotFoundError(f"Arquivo de anotação não encontrado: {ann_path}")

    beats: list[float] = []
    downbeats: list[float] = []
    has_position_col = False

    for raw_line in ann_path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw_line.strip()
        if not line or line.startswith(("#", "%", "//")):
            continue
        tokens = line.replace(",", " ").split()
        if not tokens:
            continue
        try:
            time_sec = float(tokens[0])
        except ValueError:
            continue
        if not math.isfinite(time_sec) or time_sec < 0.0:
            continue

        ts_ms = round(time_sec * 1000.0, 4)
        beats.append(ts_ms)

        if len(tokens) >= 2:
            try:
                pos_val = float(tokens[1])
            except ValueError:
                pos_val = float("nan")
            if math.isfinite(pos_val) and pos_val > 0.0:
                has_position_col = True
                if int(round(pos_val)) == 1:
                    downbeats.append(ts_ms)

    beats_t = _dedup_sorted_ms(beats)
    downbeats_t = _dedup_sorted_ms(downbeats) if has_position_col else ()
    return ParsedAnnotation(
        beats_ms=beats_t,
        downbeats_ms=downbeats_t,
        onsets_ms=(),
        has_beat=len(beats_t) > 0,
        has_downbeat=has_position_col and len(downbeats_t) > 0,
        has_onset=False,
    )


def parse_jams_annotation(path: str | Path) -> ParsedAnnotation:
    """Lê arquivo `.jams` JSON extraindo namespaces `beat_position`, `beat` e `onset`."""
    ann_path = Path(path)
    if not ann_path.is_file():
        raise FileNotFoundError(f"Arquivo JAMS não encontrado: {ann_path}")

    payload = json.loads(ann_path.read_text(encoding="utf-8"))
    beats: list[float] = []
    downbeats: list[float] = []
    onsets: list[float] = []
    saw_beat_positions = False

    for ann in payload.get("annotations", []):
        if not isinstance(ann, dict):
            continue
        namespace = str(ann.get("namespace", "")).strip().lower()
        data = ann.get("data", [])
        if not isinstance(data, list):
            continue

        if namespace in ("beat_position", "beat"):
            for obs in data:
                if not isinstance(obs, dict) or "time" not in obs:
                    continue
                try:
                    t_sec = float(obs["time"])
                except (TypeError, ValueError):
                    continue
                if not math.isfinite(t_sec) or t_sec < 0.0:
                    continue
                ts_ms = round(t_sec * 1000.0, 4)
                beats.append(ts_ms)

                val = obs.get("value")
                pos: int | None = None
                if isinstance(val, dict) and "position" in val:
                    try:
                        pos = int(round(float(val["position"])))
                    except (TypeError, ValueError):
                        pos = None
                elif val is not None and not isinstance(val, bool):
                    try:
                        parsed = float(val)
                        if math.isfinite(parsed) and parsed > 0.0:
                            pos = int(round(parsed))
                    except (TypeError, ValueError):
                        pos = None

                if pos is not None and pos >= 1:
                    saw_beat_positions = True
                    if pos == 1:
                        downbeats.append(ts_ms)
        elif namespace == "onset":
            for obs in data:
                if not isinstance(obs, dict) or "time" not in obs:
                    continue
                try:
                    t_sec = float(obs["time"])
                except (TypeError, ValueError):
                    continue
                if math.isfinite(t_sec) and t_sec >= 0.0:
                    onsets.append(round(t_sec * 1000.0, 4))

    beats_t = _dedup_sorted_ms(beats)
    downbeats_t = _dedup_sorted_ms(downbeats) if saw_beat_positions else ()
    onsets_t = _dedup_sorted_ms(onsets)
    return ParsedAnnotation(
        beats_ms=beats_t,
        downbeats_ms=downbeats_t,
        onsets_ms=onsets_t,
        has_beat=len(beats_t) > 0,
        has_downbeat=saw_beat_positions and len(downbeats_t) > 0,
        has_onset=len(onsets_t) > 0,
    )


def parse_annotation_file(path: str | Path) -> ParsedAnnotation:
    """Despacha parser conforme extensão `.jams`, `.beats` ou `.txt`."""
    ann_path = Path(path)
    if ann_path.suffix.lower() == ".jams":
        return parse_jams_annotation(ann_path)
    return parse_beat_text_annotation(ann_path)


def build_frame_targets(
    num_frames: int,
    *,
    beats_ms: Sequence[float],
    downbeats_ms: Sequence[float],
    onsets_ms: Sequence[float],
    has_beat: bool,
    has_downbeat: bool,
    has_onset: bool,
    mel_config: LogMelConfig | None = None,
    widening: TargetWideningConfig | None = None,
) -> tuple[torch.Tensor, torch.Tensor]:
    """Constrói tensores `targets [3, T]` (com target widening) e `mask [3]`."""
    if num_frames < 1:
        raise ValueError(f"num_frames deve ser >= 1; recebido: {num_frames}")

    cfg = mel_config or LogMelConfig()
    wid = widening or TargetWideningConfig()

    targets = torch.zeros((3, num_frames), dtype=torch.float32)
    mask = torch.tensor(
        [
            1.0 if has_beat else 0.0,
            1.0 if has_downbeat else 0.0,
            1.0 if has_onset else 0.0,
        ],
        dtype=torch.float32,
    )

    channels: tuple[tuple[int, Sequence[float], bool], ...] = (
        (0, beats_ms, has_beat),
        (1, downbeats_ms, has_downbeat),
        (2, onsets_ms, has_onset),
    )

    for channel_idx, events_ms, enabled in channels:
        if not enabled:
            continue
        for ts_ms in events_ms:
            if not math.isfinite(ts_ms) or ts_ms < 0.0:
                continue
            center = cfg.time_to_frame(float(ts_ms) / 1000.0)
            if center >= num_frames:
                continue
            for offset in range(-wid.radius, wid.radius + 1):
                frame_idx = center + offset
                if 0 <= frame_idx < num_frames:
                    weight = float(wid.weights[abs(offset)])
                    if weight > float(targets[channel_idx, frame_idx].item()):
                        targets[channel_idx, frame_idx] = weight

    return targets, mask


def compute_acoustic_profile(log_mel: torch.Tensor) -> torch.Tensor:
    """Extrai vetor L2-normalizado `[160]` (mean + std das 80 bandas Mel) para anti-leakage."""
    if log_mel.ndim == 3:
        spec = log_mel[0]
    elif log_mel.ndim == 2:
        spec = log_mel
    else:
        raise ValueError(f"log_mel deve ter 2D ou 3D; shape recebido: {tuple(log_mel.shape)}")

    mean_vec = spec.mean(dim=-1)
    std_vec = spec.std(dim=-1, unbiased=False)
    profile = torch.cat([mean_vec, std_vec], dim=0).to(dtype=torch.float32)
    norm = float(torch.linalg.vector_norm(profile).item())
    if norm > 1e-8:
        profile = profile / norm
    return profile


def _assign_leakage_groups(
    candidates: list[_PreparedCandidate],
    *,
    cosine_threshold: float = DEFAULT_NEAR_DUPLICATE_COSINE,
) -> None:
    """Agrupa gravações acusticamente quase-idênticas dentro de cada dataset (Union-Find)."""
    by_dataset: dict[SourceDataset, list[int]] = defaultdict(list)
    for idx, cand in enumerate(candidates):
        by_dataset[cand.dataset].append(idx)

    for dataset, indices in by_dataset.items():
        n = len(indices)
        if n == 0:
            continue
        parent = list(range(n))

        def _find(x: int) -> int:
            while parent[x] != x:
                parent[x] = parent[parent[x]]
                x = parent[x]
            return x

        def _union(a: int, b: int) -> None:
            ra, rb = _find(a), _find(b)
            if ra != rb:
                parent[rb] = ra

        if n > 1 and cosine_threshold <= 1.0:
            profiles = torch.stack([candidates[i].profile_vec for i in indices], dim=0)
            sim_matrix = profiles @ profiles.T
            pairs = torch.nonzero(torch.triu(sim_matrix >= cosine_threshold, diagonal=1), as_tuple=False)
            for pair in pairs.tolist():
                _union(int(pair[0]), int(pair[1]))

        components: dict[int, list[int]] = defaultdict(list)
        for local_i, global_i in enumerate(indices):
            components[_find(local_i)].append(global_i)

        for comp_members in components.values():
            anchor_uid = min(candidates[i].track_uid for i in comp_members)
            group_id = f"{dataset}__grp_{anchor_uid}"
            for global_i in comp_members:
                candidates[global_i].leakage_group_id = group_id


def assign_stratified_splits(
    candidates: list[_PreparedCandidate],
    *,
    ratios: SplitRatios | None = None,
    seed: int = 42,
    near_duplicate_cosine: float = DEFAULT_NEAR_DUPLICATE_COSINE,
) -> None:
    """Atribui splits train/val/test estratificados por (dataset, genre) sem vazamento."""
    split_ratios = ratios or SplitRatios()
    _assign_leakage_groups(candidates, cosine_threshold=near_duplicate_cosine)

    groups_by_id: dict[str, list[_PreparedCandidate]] = defaultdict(list)
    for cand in candidates:
        groups_by_id[cand.leakage_group_id].append(cand)

    strata: dict[tuple[SourceDataset, str], list[str]] = defaultdict(list)
    for group_id, members in groups_by_id.items():
        dataset = members[0].dataset
        genre_counts = Counter(m.genre for m in members)
        primary_genre = sorted(genre_counts.items(), key=lambda kv: (-kv[1], kv[0]))[0][0]
        strata[(dataset, primary_genre)].append(group_id)

    for (dataset, genre), group_ids in sorted(strata.items()):
        ordered_groups = sorted(
            group_ids,
            key=lambda gid: hashlib.sha256(f"{seed}:{dataset}:{genre}:{gid}".encode("utf-8")).hexdigest(),
        )
        g_count = len(ordered_groups)

        if g_count == 1:
            n_test, n_val = 0, 0
        elif g_count == 2:
            parity = int(hashlib.sha256(f"{seed}:{dataset}:{genre}".encode("utf-8")).hexdigest(), 16) % 2
            n_test = 1 if parity == 0 else 0
            n_val = 1 - n_test
        else:
            n_test = max(1, int(round(g_count * split_ratios.test)))
            n_val = max(1, int(round(g_count * split_ratios.val)))
            while n_test + n_val >= g_count:
                if n_val >= n_test and n_val > 1:
                    n_val -= 1
                elif n_test > 1:
                    n_test -= 1
                else:
                    n_val = max(0, n_val - 1)
                    break

        for idx, gid in enumerate(ordered_groups):
            if idx < n_test:
                assigned: SplitName = "test"
            elif idx < n_test + n_val:
                assigned = "val"
            else:
                assigned = "train"
            for member in groups_by_id[gid]:
                member.split = assigned


def _normalize_annotation_stem(path: Path) -> str:
    """Remove extensões simples ou duplas (ex.: `blues.00000.wav.jams` -> `blues.00000`)."""
    name = path.name
    lower = name.lower()
    for ext in (".wav.jams", ".au.jams", ".mp3.jams", ".ogg.jams", ".flac.jams"):
        if lower.endswith(ext):
            return name[: -len(ext)].lower()
    return path.stem.lower()


def _index_annotations(dataset_dir: Path) -> dict[str, Path]:
    """Indexa arquivos de anotação válidos (`.beats`, `.txt`, `.jams`) por stem normalizado."""
    index: dict[str, Path] = {}
    for item in sorted(dataset_dir.rglob("*")):
        if not item.is_file():
            continue
        if item.name.startswith("."):
            continue
        if item.suffix.lower() not in ANNOTATION_EXTENSIONS:
            continue
        if item.stem.lower() in _IGNORED_TEXT_STEMS:
            continue
        parts_lower = {p.lower() for p in item.parts}
        if "_archives" in parts_lower:
            continue
        if "tempo" in parts_lower and "beats" not in parts_lower:
            continue
        stem = _normalize_annotation_stem(item)
        # Prioriza `.beats` e `.jams` sobre `.txt` genérico se houver colisão
        if stem not in index or item.suffix.lower() in (".beats", ".jams"):
            index[stem] = item
    return index


def _infer_genre(dataset: Literal["ballroom", "gtzan"], audio_path: Path) -> str:
    parent_name = audio_path.parent.name.strip()
    if dataset == "gtzan" and "." in audio_path.stem:
        prefix = audio_path.stem.split(".", 1)[0].strip()
        if prefix:
            return prefix.lower()
    if parent_name and parent_name.lower() not in ("audio", "ballroomdata", "genres", dataset):
        return parent_name
    return "unknown"


def _discover_real_pairs(
    dataset: Literal["ballroom", "gtzan"],
    raw_root: Path,
) -> list[tuple[Path, Path, str]]:
    """Encontra pares `(audio_path, annotation_path, genre)` em `raw_root/<dataset>`."""
    dataset_dir = raw_root / dataset
    if not dataset_dir.is_dir():
        return []

    ann_index = _index_annotations(dataset_dir)
    pairs: list[tuple[Path, Path, str]] = []
    for audio_path in sorted(dataset_dir.rglob("*")):
        if not audio_path.is_file():
            continue
        # Ignora arquivos ocultos/AppleDouble de tarballs macOS (ex.: `._blues.00000.wav`)
        if audio_path.name.startswith("."):
            continue
        if audio_path.suffix.lower() not in AUDIO_EXTENSIONS:
            continue
        if "_archives" in {p.lower() for p in audio_path.parts}:
            continue
        stem = audio_path.stem.lower()
        ann_path = ann_index.get(stem)
        if ann_path is None and dataset == "gtzan":
            # Layout oficial `TempoBeatDownbeat/gtzan_tempo_beat`: `gtzan_blues_00000.beats`
            underscored = stem.replace(".", "_")
            ann_path = ann_index.get(f"gtzan_{underscored}") or ann_index.get(underscored)
        if ann_path is None:
            continue
        genre = _infer_genre(dataset, audio_path)
        pairs.append((audio_path, ann_path, genre))
    return pairs


def _synthetic_stratum_label(time_signature: str, bpm: float) -> str:
    meter = time_signature.replace("/", "_")
    if bpm < 105.0:
        band = "slow"
    elif bpm < 140.0:
        band = "mid"
    else:
        band = "fast"
    return f"{meter}_{band}"


def prepare_datasets(
    *,
    raw_root: str | Path = Path("ml/datasets/raw"),
    output_dir: str | Path = Path("ml/datasets/processed"),
    datasets: Sequence[SourceDataset] = ALL_SOURCE_DATASETS,
    num_synthetic_tracks: int = 240,
    synthetic_base_seed: int = 10_000,
    synthetic_duration_range_sec: tuple[float, float] = (16.0, 24.0),
    mel_config: LogMelConfig | None = None,
    widening: TargetWideningConfig | None = None,
    split_ratios: SplitRatios | None = None,
    seed: int = 42,
    near_duplicate_cosine: float = DEFAULT_NEAR_DUPLICATE_COSINE,
) -> dict[str, Any]:
    """Executa pré-computação completa e gera `manifest.json` + tensores `.pt` seguros."""
    raw_path = Path(raw_root)
    out_path = Path(output_dir)
    out_path.mkdir(parents=True, exist_ok=True)

    cfg = mel_config or LogMelConfig()
    wid = widening or TargetWideningConfig()
    ratios = split_ratios or SplitRatios()
    mel_transform = build_mel_transform(cfg)

    candidates: list[_PreparedCandidate] = []
    skipped_tracks: list[dict[str, str]] = []
    seen_sha256: dict[str, str] = {}

    # 1. Datasets reais (Ballroom & GTZAN Rhythm)
    for ds_name in datasets:
        if ds_name == "synthetic":
            continue
        if ds_name not in ("ballroom", "gtzan"):
            raise ValueError(f"Dataset desconhecido: {ds_name!r}")

        pairs = _discover_real_pairs(ds_name, raw_path)
        for audio_path, ann_path, genre in pairs:
            track_uid = _sanitize_uid(f"{ds_name}__{genre}__{audio_path.stem}")
            try:
                log_mel, audio_meta = extract_log_mel_from_file(
                    audio_path, cfg, mel_transform=mel_transform
                )
            except Exception as exc:  # noqa: BLE001
                logger.warning("Ignorando áudio corrompido/ilegível '%s': %s", audio_path.name, exc)
                skipped_tracks.append(
                    {
                        "dataset": ds_name,
                        "source_audio": str(audio_path),
                        "reason": f"decode_error: {exc}",
                    }
                )
                continue

            if audio_meta.sha256 in seen_sha256:
                skipped_tracks.append(
                    {
                        "dataset": ds_name,
                        "source_audio": str(audio_path),
                        "reason": f"duplicate_sha256_of:{seen_sha256[audio_meta.sha256]}",
                    }
                )
                continue

            try:
                annotation = parse_annotation_file(ann_path)
            except Exception as exc:  # noqa: BLE001
                skipped_tracks.append(
                    {
                        "dataset": ds_name,
                        "source_audio": str(audio_path),
                        "reason": f"annotation_error: {exc}",
                    }
                )
                continue

            if not (annotation.has_beat or annotation.has_downbeat or annotation.has_onset):
                skipped_tracks.append(
                    {
                        "dataset": ds_name,
                        "source_audio": str(audio_path),
                        "reason": "empty_annotation",
                    }
                )
                continue

            seen_sha256[audio_meta.sha256] = track_uid
            num_frames = int(log_mel.shape[-1])
            targets, mask = build_frame_targets(
                num_frames,
                beats_ms=annotation.beats_ms,
                downbeats_ms=annotation.downbeats_ms,
                onsets_ms=annotation.onsets_ms,
                has_beat=annotation.has_beat,
                has_downbeat=annotation.has_downbeat,
                has_onset=annotation.has_onset,
                mel_config=cfg,
                widening=wid,
            )
            profile_vec = compute_acoustic_profile(log_mel)
            candidates.append(
                _PreparedCandidate(
                    track_uid=track_uid,
                    dataset=ds_name,
                    genre=genre,
                    audio_sha256=audio_meta.sha256,
                    duration_sec=audio_meta.duration_sec,
                    num_frames=num_frames,
                    log_mel=log_mel,
                    targets=targets,
                    mask=mask,
                    annotation=annotation,
                    profile_vec=profile_vec,
                    source_audio=str(audio_path),
                    source_annotation=str(ann_path),
                )
            )

    # 2. Dataset Sintético Determinístico (Card #2)
    if "synthetic" in datasets and num_synthetic_tracks > 0:
        synth_tracks = generate_synthetic_dataset(
            num_synthetic_tracks,
            base_seed=synthetic_base_seed,
            sample_rate=cfg.sample_rate,
            duration_range_sec=synthetic_duration_range_sec,
            output_dir=None,
        )
        # Waveform sintético já sai normalizado por normalize_waveform
        synth_mel_cfg = LogMelConfig(
            sample_rate=cfg.sample_rate,
            n_fft=cfg.n_fft,
            hop_length=cfg.hop_length,
            n_mels=cfg.n_mels,
            f_min=cfg.f_min,
            f_max=cfg.f_max,
            normalize_audio=False,
            target_rms=cfg.target_rms,
            max_peak=cfg.max_peak,
            eps=cfg.eps,
        )
        for track in synth_tracks:
            genre = _synthetic_stratum_label(track.metadata.time_signature, track.metadata.bpm)
            track_uid = _sanitize_uid(f"synthetic__{track.metadata.track_id}")
            log_mel = extract_log_mel(track.waveform, synth_mel_cfg, mel_transform=mel_transform)
            num_frames = int(log_mel.shape[-1])
            annotation = ParsedAnnotation(
                beats_ms=track.ground_truth.beats_ms,
                downbeats_ms=track.ground_truth.downbeats_ms,
                onsets_ms=track.ground_truth.onsets_ms,
                has_beat=len(track.ground_truth.beats_ms) > 0,
                has_downbeat=len(track.ground_truth.downbeats_ms) > 0,
                has_onset=len(track.ground_truth.onsets_ms) > 0,
            )
            targets, mask = build_frame_targets(
                num_frames,
                beats_ms=annotation.beats_ms,
                downbeats_ms=annotation.downbeats_ms,
                onsets_ms=annotation.onsets_ms,
                has_beat=annotation.has_beat,
                has_downbeat=annotation.has_downbeat,
                has_onset=annotation.has_onset,
                mel_config=cfg,
                widening=wid,
            )
            profile_vec = compute_acoustic_profile(log_mel)
            candidates.append(
                _PreparedCandidate(
                    track_uid=track_uid,
                    dataset="synthetic",
                    genre=genre,
                    audio_sha256=track.metadata.waveform_sha256,
                    duration_sec=track.metadata.duration_sec,
                    num_frames=num_frames,
                    log_mel=log_mel,
                    targets=targets,
                    mask=mask,
                    annotation=annotation,
                    profile_vec=profile_vec,
                    source_audio=f"synthetic://seed/{track.metadata.seed}",
                    source_annotation=None,
                )
            )

    # 3. Atribuição determinística de splits sem vazamento
    assign_stratified_splits(
        candidates,
        ratios=ratios,
        seed=seed,
        near_duplicate_cosine=near_duplicate_cosine,
    )

    # 4. Gravação segura de bundles `.pt` (PyTorch 2.6 weights_only=True) e `manifest.json`
    manifest_tracks: list[dict[str, Any]] = []
    counts_by_dataset: Counter[str] = Counter()
    counts_by_split: Counter[str] = Counter()
    counts_by_dataset_split: dict[str, dict[str, int]] = defaultdict(
        lambda: {"train": 0, "val": 0, "test": 0}
    )

    for cand in sorted(candidates, key=lambda c: (c.dataset, c.split, c.track_uid)):
        rel_tensor_path = Path(cand.dataset) / f"{cand.track_uid}.pt"
        abs_tensor_path = out_path / rel_tensor_path
        abs_tensor_path.parent.mkdir(parents=True, exist_ok=True)

        bundle: dict[str, Any] = {
            "track_uid": cand.track_uid,
            "dataset": cand.dataset,
            "genre": cand.genre,
            "split": cand.split,
            "log_mel": cand.log_mel.to(dtype=torch.float32).contiguous(),
            "targets": cand.targets.to(dtype=torch.float32).contiguous(),
            "mask": cand.mask.to(dtype=torch.float32).contiguous(),
            "beats_ms": torch.tensor(cand.annotation.beats_ms, dtype=torch.float32),
            "downbeats_ms": torch.tensor(cand.annotation.downbeats_ms, dtype=torch.float32),
            "onsets_ms": torch.tensor(cand.annotation.onsets_ms, dtype=torch.float32),
            "duration_sec": float(cand.duration_sec),
            "sample_rate": int(cfg.sample_rate),
            "hop_length": int(cfg.hop_length),
        }
        torch.save(bundle, abs_tensor_path)

        counts_by_dataset[cand.dataset] += 1
        counts_by_split[cand.split] += 1
        counts_by_dataset_split[cand.dataset][cand.split] += 1

        manifest_tracks.append(
            {
                "track_uid": cand.track_uid,
                "dataset": cand.dataset,
                "genre": cand.genre,
                "split": cand.split,
                "leakage_group_id": cand.leakage_group_id,
                "tensor_path": rel_tensor_path.as_posix(),
                "num_frames": cand.num_frames,
                "duration_sec": round(cand.duration_sec, 4),
                "audio_sha256": cand.audio_sha256,
                "has_beat": cand.annotation.has_beat,
                "has_downbeat": cand.annotation.has_downbeat,
                "has_onset": cand.annotation.has_onset,
                "num_beats": len(cand.annotation.beats_ms),
                "num_downbeats": len(cand.annotation.downbeats_ms),
                "num_onsets": len(cand.annotation.onsets_ms),
            }
        )

    manifest: dict[str, Any] = {
        "schema_version": MANIFEST_SCHEMA_VERSION,
        "seed": seed,
        "log_mel_config": cfg.to_dict(),
        "target_widening": wid.to_dict(),
        "split_ratios": ratios.to_dict(),
        "near_duplicate_cosine_threshold": near_duplicate_cosine,
        "summary": {
            "total_tracks": len(manifest_tracks),
            "skipped_tracks_count": len(skipped_tracks),
            "by_dataset": dict(counts_by_dataset),
            "by_split": dict(counts_by_split),
            "by_dataset_and_split": {k: dict(v) for k, v in counts_by_dataset_split.items()},
        },
        "skipped_tracks": skipped_tracks,
        "tracks": manifest_tracks,
    }

    manifest_path = out_path / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False), encoding="utf-8")
    return manifest


def _build_cli() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Pré-computa tensores Log-Mel, alvos com target widening e manifest.json sem vazamento."
    )
    parser.add_argument(
        "--raw-dir",
        type=Path,
        default=Path("ml/datasets/raw"),
        help="Diretório com os datasets brutos baixados (ballroom/ e gtzan/).",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path("ml/datasets/processed"),
        help="Diretório de saída para manifest.json e tensores .pt.",
    )
    parser.add_argument(
        "--datasets",
        nargs="+",
        choices=ALL_SOURCE_DATASETS,
        default=list(ALL_SOURCE_DATASETS),
        help="Fontes de dados a incluir na preparação.",
    )
    parser.add_argument(
        "--num-synthetic",
        type=int,
        default=240,
        help="Quantidade de faixas sintéticas determinísticas a gerar.",
    )
    parser.add_argument(
        "--synthetic-base-seed",
        type=int,
        default=10_000,
        help="Seed base determinística para as faixas sintéticas.",
    )
    parser.add_argument(
        "--seed",
        type=int,
        default=42,
        help="Seed determinística para os splits estratificados.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(name)s: %(message)s")
    args = _build_cli().parse_args(argv)
    manifest = prepare_datasets(
        raw_root=args.raw_dir,
        output_dir=args.output_dir,
        datasets=args.datasets,
        num_synthetic_tracks=args.num_synthetic,
        synthetic_base_seed=args.synthetic_base_seed,
        seed=args.seed,
    )
    print(json.dumps(manifest["summary"], indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
