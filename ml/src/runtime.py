"""Configuração determinística de seeds e paralelismo CPU para treino/avaliação."""

from __future__ import annotations

import os
import random
from dataclasses import dataclass

import numpy as np
import torch
import torchaudio


@dataclass(frozen=True, slots=True)
class MLRuntimeInfo:
    """Metadados do ambiente PyTorch CPU utilizado em /ml."""

    torch_version: str
    torchaudio_version: str
    device: str
    num_threads: int
    seed: int


def resolve_cpu_threads(num_threads: int | None = None) -> int:
    """Resolve quantidade de threads CPU via argumento explícito ou variável TORCH_NUM_THREADS."""
    if num_threads is not None:
        if num_threads < 1:
            raise ValueError(f"num_threads deve ser >= 1; recebido: {num_threads}")
        return num_threads

    raw_env = os.getenv("TORCH_NUM_THREADS", "").strip()
    if raw_env:
        try:
            parsed = int(raw_env)
        except ValueError as exc:
            raise ValueError(f"TORCH_NUM_THREADS inválido: {raw_env!r}") from exc
        if parsed < 1:
            raise ValueError(f"TORCH_NUM_THREADS deve ser >= 1; recebido: {parsed}")
        return parsed

    cpu_count = os.cpu_count() or 4
    return max(1, min(cpu_count, 8))


def configure_ml_runtime(seed: int = 42, num_threads: int | None = None) -> MLRuntimeInfo:
    """Configura seeds determinísticas (Python, NumPy, PyTorch) e threads CPU."""
    if seed < 0:
        raise ValueError(f"seed deve ser >= 0; recebido: {seed}")

    resolved_threads = resolve_cpu_threads(num_threads)
    torch.set_num_threads(resolved_threads)

    random.seed(seed)
    np.random.seed(seed % (2**32))
    torch.manual_seed(seed)
    torch.use_deterministic_algorithms(True, warn_only=True)

    return MLRuntimeInfo(
        torch_version=str(torch.__version__),
        torchaudio_version=str(torchaudio.__version__),
        device="cpu",
        num_threads=int(torch.get_num_threads()),
        seed=seed,
    )
