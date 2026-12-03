"""Testes unitários de configuração determinística CPU em resonantia_ml.runtime."""

from __future__ import annotations

import pytest
import torch

from resonantia_ml.runtime import configure_ml_runtime, resolve_cpu_threads


def test_configure_ml_runtime_is_deterministic() -> None:
    info_a = configure_ml_runtime(seed=1234, num_threads=2)
    sample_a = torch.randn(8)

    info_b = configure_ml_runtime(seed=1234, num_threads=2)
    sample_b = torch.randn(8)

    assert info_a.device == "cpu"
    assert info_a.num_threads == 2
    assert info_a.seed == 1234
    assert info_a == info_b
    assert torch.equal(sample_a, sample_b)


def test_resolve_cpu_threads_reads_env_and_validates(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("TORCH_NUM_THREADS", "3")
    assert resolve_cpu_threads() == 3

    monkeypatch.setenv("TORCH_NUM_THREADS", "0")
    with pytest.raises(ValueError, match=">= 1"):
        resolve_cpu_threads()

    monkeypatch.setenv("TORCH_NUM_THREADS", "invalido")
    with pytest.raises(ValueError, match="inválido"):
        resolve_cpu_threads()


def test_configure_ml_runtime_rejects_negative_seed() -> None:
    with pytest.raises(ValueError, match="seed"):
        configure_ml_runtime(seed=-1, num_threads=1)
