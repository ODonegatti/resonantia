"""Dataset PyTorch, crops aleatórios, padding mascarado e SpecAugment para /ml."""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import asdict, dataclass
import json
import math
from pathlib import Path
import random
from typing import Any

import numpy as np
import torch
from torch.utils.data import DataLoader, Dataset

from resonantia_ml.data.audio_features import DEFAULT_N_MELS
from resonantia_ml.data.prepare_dataset import SplitName


@dataclass(frozen=True, slots=True)
class AugmentationConfig:
    """Configuração de Data Augmentation no domínio Log-Mel (aplicada apenas no treino)."""

    enabled: bool = True
    gain_db_range: tuple[float, float] = (-6.0, 6.0)
    gain_prob: float = 0.8
    num_freq_masks: int = 2
    max_freq_mask_width: int = 12
    freq_mask_prob: float = 0.7
    num_time_masks: int = 2
    max_time_mask_width: int = 24
    time_mask_prob: float = 0.7
    noise_std: float = 0.01
    noise_prob: float = 0.3

    def __post_init__(self) -> None:
        lo, hi = self.gain_db_range
        if not (math.isfinite(lo) and math.isfinite(hi)) or lo > hi:
            raise ValueError(f"gain_db_range inválido: {self.gain_db_range}")
        for name, prob in (
            ("gain_prob", self.gain_prob),
            ("freq_mask_prob", self.freq_mask_prob),
            ("time_mask_prob", self.time_mask_prob),
            ("noise_prob", self.noise_prob),
        ):
            if not (0.0 <= prob <= 1.0):
                raise ValueError(f"{name} deve estar em [0, 1]; recebido: {prob}")
        if self.num_freq_masks < 0 or self.max_freq_mask_width < 0:
            raise ValueError("Parâmetros de freq mask devem ser >= 0.")
        if self.num_time_masks < 0 or self.max_time_mask_width < 0:
            raise ValueError("Parâmetros de time mask devem ser >= 0.")
        if self.noise_std < 0.0:
            raise ValueError(f"noise_std deve ser >= 0; recebido: {self.noise_std}")

    def to_dict(self) -> dict[str, Any]:
        """Serializa configuração para checkpoints e relatórios."""
        payload = asdict(self)
        payload["gain_db_range"] = list(self.gain_db_range)
        return payload

    @classmethod
    def from_dict(cls, payload: dict[str, Any]) -> AugmentationConfig:
        """Reconstrói AugmentationConfig a partir de dicionário."""
        raw_gain = payload.get("gain_db_range", (-6.0, 6.0))
        return cls(
            enabled=bool(payload.get("enabled", True)),
            gain_db_range=(float(raw_gain[0]), float(raw_gain[1])),
            gain_prob=float(payload.get("gain_prob", 0.8)),
            num_freq_masks=int(payload.get("num_freq_masks", 2)),
            max_freq_mask_width=int(payload.get("max_freq_mask_width", 12)),
            freq_mask_prob=float(payload.get("freq_mask_prob", 0.7)),
            num_time_masks=int(payload.get("num_time_masks", 2)),
            max_time_mask_width=int(payload.get("max_time_mask_width", 24)),
            time_mask_prob=float(payload.get("time_mask_prob", 0.7)),
            noise_std=float(payload.get("noise_std", 0.01)),
            noise_prob=float(payload.get("noise_prob", 0.3)),
        )


class SpecAugment:
    """Aplica ganho físico (em log1p), SpecAugment (freq/time masking) e ruído leve."""

    def __init__(self, config: AugmentationConfig | None = None) -> None:
        self.config = config if config is not None else AugmentationConfig()

    @staticmethod
    def _rand_float(generator: torch.Generator | None) -> float:
        return float(torch.rand((), generator=generator).item())

    @staticmethod
    def _rand_int(low: int, high: int, generator: torch.Generator | None) -> int:
        if high <= low:
            return low
        return int(torch.randint(low, high, (), generator=generator).item())

    def __call__(
        self,
        log_mel: torch.Tensor,
        *,
        generator: torch.Generator | None = None,
    ) -> torch.Tensor:
        """Aplica augmentations apenas no espectrograma `[1, n_mels, T]` sem alterar alvos."""
        if log_mel.ndim != 3 or log_mel.size(0) != 1:
            raise ValueError(
                f"log_mel deve ter shape [1, n_mels, T]; recebido: {tuple(log_mel.shape)}"
            )
        cfg = self.config
        if not cfg.enabled:
            return log_mel

        out = log_mel.clone()
        _, n_mels, num_frames = out.shape

        # 1. Ganho de amplitude no domínio linear de energia Mel (preserva log1p >= 0)
        lo_db, hi_db = cfg.gain_db_range
        if cfg.gain_prob > 0.0 and lo_db < hi_db and self._rand_float(generator) < cfg.gain_prob:
            gain_db = lo_db + (hi_db - lo_db) * self._rand_float(generator)
            scale = 10.0 ** (gain_db / 10.0)
            mel = torch.expm1(torch.clamp(out, min=0.0))
            out = torch.log1p(torch.clamp(mel * scale, min=0.0))

        # 2. Frequency masking (SpecAugment)
        if (
            cfg.num_freq_masks > 0
            and cfg.max_freq_mask_width > 0
            and self._rand_float(generator) < cfg.freq_mask_prob
        ):
            max_w = min(cfg.max_freq_mask_width, n_mels)
            for _ in range(cfg.num_freq_masks):
                width = self._rand_int(0, max_w + 1, generator)
                if width > 0 and n_mels - width >= 0:
                    f0 = self._rand_int(0, n_mels - width + 1, generator)
                    out[:, f0 : f0 + width, :] = 0.0

        # 3. Time masking (SpecAugment)
        if (
            cfg.num_time_masks > 0
            and cfg.max_time_mask_width > 0
            and num_frames > 1
            and self._rand_float(generator) < cfg.time_mask_prob
        ):
            max_w = min(cfg.max_time_mask_width, max(1, num_frames // 4))
            for _ in range(cfg.num_time_masks):
                width = self._rand_int(0, max_w + 1, generator)
                if width > 0 and num_frames - width >= 0:
                    t0 = self._rand_int(0, num_frames - width + 1, generator)
                    out[:, :, t0 : t0 + width] = 0.0

        # 4. Ruído gaussiano leve com clamp não-negativo
        if cfg.noise_std > 0.0 and cfg.noise_prob > 0.0 and self._rand_float(generator) < cfg.noise_prob:
            noise = torch.randn(
                out.shape,
                generator=generator,
                dtype=out.dtype,
                device=out.device,
            ) * cfg.noise_std
            out = torch.clamp(out + noise, min=0.0)

        return out


@dataclass(frozen=True, slots=True)
class ManifestTrackEntry:
    """Metadados de uma faixa indexada no manifest.json do Card #3."""

    track_uid: str
    dataset: str
    genre: str
    split: SplitName
    tensor_path: Path
    num_frames: int
    duration_sec: float


class ResonantiaManifestDataset(Dataset[dict[str, Any]]):
    """Dataset PyTorch que lê manifest.json + bundles .pt (weights_only=True)."""

    def __init__(
        self,
        manifest_path: str | Path,
        *,
        split: SplitName,
        datasets: Sequence[str] | None = None,
        crop_frames: int | None = 1024,
        random_crop: bool = True,
        augmentation: SpecAugment | AugmentationConfig | None = None,
        cache_in_memory: bool = True,
        seed: int = 42,
    ) -> None:
        super().__init__()
        self.manifest_path = Path(manifest_path)
        if not self.manifest_path.is_file():
            raise FileNotFoundError(f"manifest.json não encontrado: {self.manifest_path}")
        if crop_frames is not None and crop_frames < 1:
            raise ValueError(f"crop_frames deve ser >= 1; recebido: {crop_frames}")

        self.split = split
        self.crop_frames = crop_frames
        self.random_crop = random_crop
        self.cache_in_memory = cache_in_memory
        self.seed = seed

        if isinstance(augmentation, SpecAugment):
            self.augmenter: SpecAugment | None = augmentation
        elif isinstance(augmentation, AugmentationConfig):
            self.augmenter = SpecAugment(augmentation) if augmentation.enabled else None
        else:
            self.augmenter = None

        payload = json.loads(self.manifest_path.read_text(encoding="utf-8"))
        allowed_datasets = set(datasets) if datasets is not None else None
        root_dir = self.manifest_path.parent

        entries: list[ManifestTrackEntry] = []
        for raw in payload.get("tracks", []):
            if raw.get("split") != split:
                continue
            ds_name = str(raw.get("dataset", ""))
            if allowed_datasets is not None and ds_name not in allowed_datasets:
                continue
            tensor_abs = root_dir / str(raw["tensor_path"])
            if not tensor_abs.is_file():
                raise FileNotFoundError(f"Tensor pré-computado ausente: {tensor_abs}")
            entries.append(
                ManifestTrackEntry(
                    track_uid=str(raw["track_uid"]),
                    dataset=ds_name,
                    genre=str(raw.get("genre", "unknown")),
                    split=split,
                    tensor_path=tensor_abs,
                    num_frames=int(raw["num_frames"]),
                    duration_sec=float(raw["duration_sec"]),
                )
            )

        if not entries:
            raise ValueError(
                f"Nenhuma faixa encontrada no manifest '{self.manifest_path}' para split={split!r}"
            )

        self.entries = entries
        self._cache: dict[int, tuple[torch.Tensor, torch.Tensor, torch.Tensor]] = {}
        self._rng = torch.Generator(device="cpu").manual_seed(seed)

    def reseed(self, seed: int) -> None:
        """Reinicializa o gerador interno do dataset (usado por DataLoader multi-worker)."""
        self._rng = torch.Generator(device="cpu").manual_seed(int(seed))

    def __len__(self) -> int:
        return len(self.entries)

    def _load_tensors(self, index: int) -> tuple[torch.Tensor, torch.Tensor, torch.Tensor]:
        if self.cache_in_memory and index in self._cache:
            return self._cache[index]

        entry = self.entries[index]
        bundle = torch.load(entry.tensor_path, map_location="cpu", weights_only=True)
        log_mel = bundle["log_mel"].to(dtype=torch.float32).contiguous()
        targets = bundle["targets"].to(dtype=torch.float32).contiguous()
        mask = bundle["mask"].to(dtype=torch.float32).contiguous()

        if log_mel.ndim != 3 or log_mel.size(0) != 1 or log_mel.size(1) != DEFAULT_N_MELS:
            raise ValueError(
                f"Shape inválido de log_mel em {entry.tensor_path}: {tuple(log_mel.shape)}"
            )
        if targets.ndim != 2 or targets.size(0) != 3 or targets.size(1) != log_mel.size(2):
            raise ValueError(
                f"Shape inválido de targets em {entry.tensor_path}: {tuple(targets.shape)}"
            )
        if mask.shape != (3,):
            raise ValueError(
                f"Shape inválido de mask em {entry.tensor_path}: {tuple(mask.shape)}"
            )

        loaded = (log_mel, targets, mask)
        if self.cache_in_memory:
            self._cache[index] = loaded
        return loaded

    def __getitem__(self, index: int) -> dict[str, Any]:
        entry = self.entries[index]
        log_mel, targets, head_mask = self._load_tensors(index)
        total_frames = int(log_mel.size(-1))

        if self.crop_frames is None:
            x = log_mel.clone()
            y = targets.clone()
            valid_mask = torch.ones((total_frames,), dtype=torch.float32)
        elif total_frames > self.crop_frames:
            if self.random_crop:
                max_start = total_frames - self.crop_frames
                start = int(torch.randint(0, max_start + 1, (), generator=self._rng).item())
            else:
                start = (total_frames - self.crop_frames) // 2
            end = start + self.crop_frames
            x = log_mel[:, :, start:end].clone()
            y = targets[:, start:end].clone()
            valid_mask = torch.ones((self.crop_frames,), dtype=torch.float32)
        elif total_frames < self.crop_frames:
            pad_len = self.crop_frames - total_frames
            x = torch.zeros((1, log_mel.size(1), self.crop_frames), dtype=torch.float32)
            y = torch.zeros((3, self.crop_frames), dtype=torch.float32)
            valid_mask = torch.zeros((self.crop_frames,), dtype=torch.float32)
            x[:, :, :total_frames] = log_mel
            y[:, :total_frames] = targets
            valid_mask[:total_frames] = 1.0
            if pad_len < 0:  # pragma: no cover - guarda defensiva
                raise AssertionError("pad_len negativo inesperado")
        else:
            x = log_mel.clone()
            y = targets.clone()
            valid_mask = torch.ones((total_frames,), dtype=torch.float32)

        if self.augmenter is not None:
            x = self.augmenter(x, generator=self._rng)
            if total_frames < (self.crop_frames or total_frames):
                x[:, :, total_frames:] = 0.0

        return {
            "log_mel": x,
            "targets": y,
            "head_mask": head_mask.clone(),
            "valid_mask": valid_mask,
            "track_uid": entry.track_uid,
            "dataset": entry.dataset,
        }


def collate_padded_batch(batch: Sequence[dict[str, Any]]) -> dict[str, Any]:
    """Agrupa amostras de comprimentos possivelmente variáveis fazendo right-padding."""
    if not batch:
        raise ValueError("Batch não pode estar vazio.")

    max_frames = max(int(item["log_mel"].size(-1)) for item in batch)
    n_mels = int(batch[0]["log_mel"].size(1))
    batch_size = len(batch)

    log_mels = torch.zeros((batch_size, 1, n_mels, max_frames), dtype=torch.float32)
    targets = torch.zeros((batch_size, 3, max_frames), dtype=torch.float32)
    head_masks = torch.stack([item["head_mask"] for item in batch], dim=0).to(dtype=torch.float32)
    valid_masks = torch.zeros((batch_size, max_frames), dtype=torch.float32)

    track_uids: list[str] = []
    datasets: list[str] = []

    for idx, item in enumerate(batch):
        t_len = int(item["log_mel"].size(-1))
        log_mels[idx, :, :, :t_len] = item["log_mel"]
        targets[idx, :, :t_len] = item["targets"]
        valid_masks[idx, :t_len] = item["valid_mask"]
        track_uids.append(str(item["track_uid"]))
        datasets.append(str(item["dataset"]))

    return {
        "log_mel": log_mels,
        "targets": targets,
        "head_mask": head_masks,
        "valid_mask": valid_masks,
        "track_uid": track_uids,
        "dataset": datasets,
    }


def _worker_init_fn(worker_id: int) -> None:
    worker_seed = torch.initial_seed() % (2**32)
    np.random.seed(worker_seed)
    random.seed(worker_seed)
    torch.manual_seed(worker_seed + worker_id)
    worker_info = torch.utils.data.get_worker_info()
    if worker_info is not None and isinstance(worker_info.dataset, ResonantiaManifestDataset):
        worker_info.dataset.reseed(worker_seed + worker_id)


def build_dataloader(
    dataset: ResonantiaManifestDataset,
    *,
    batch_size: int,
    shuffle: bool,
    seed: int = 42,
    num_workers: int = 0,
) -> DataLoader[dict[str, Any]]:
    """Cria DataLoader determinístico com collate_padded_batch."""
    if batch_size < 1:
        raise ValueError(f"batch_size deve ser >= 1; recebido: {batch_size}")
    if num_workers < 0:
        raise ValueError(f"num_workers deve ser >= 0; recebido: {num_workers}")

    generator = torch.Generator(device="cpu").manual_seed(seed)
    return DataLoader(
        dataset,
        batch_size=batch_size,
        shuffle=shuffle,
        num_workers=num_workers,
        collate_fn=collate_padded_batch,
        generator=generator if shuffle else None,
        worker_init_fn=_worker_init_fn if num_workers > 0 else None,
        pin_memory=False,
        drop_last=False,
    )
