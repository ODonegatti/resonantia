"""Testes unitários do runtime PyTorch/torchaudio CPU e determinismo."""

from __future__ import annotations

import pytest

from resonantia_worker.model.runtime import (
    DEFAULT_N_MELS,
    configure_torch_cpu,
    run_smoke_inference,
    seed_from_sha256,
)


def test_configure_torch_cpu_sets_threads_and_reports_cpu_runtime() -> None:
    info = configure_torch_cpu(2)

    assert info.device == "cpu"
    assert info.cuda_available is False
    assert info.num_threads == 2
    assert info.torch_version != ""
    assert info.torchaudio_version != ""


def test_configure_torch_cpu_rejects_non_positive_threads() -> None:
    with pytest.raises(ValueError):
        configure_torch_cpu(0)


def test_seed_from_sha256_is_deterministic_and_sensitive_to_input() -> None:
    digest_a = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    digest_b = "a665a45920422f9d417e4867efdc4fb8a04a1f3fff1fa07e998e86f7f7a27ae3"

    seed_a1 = seed_from_sha256(digest_a)
    seed_a2 = seed_from_sha256(digest_a.upper())
    seed_b = seed_from_sha256(digest_b)

    assert seed_a1 == seed_a2
    assert seed_a1 != seed_b
    assert 0 <= seed_a1 < 2**63


def test_seed_from_sha256_rejects_blank_input() -> None:
    with pytest.raises(ValueError):
        seed_from_sha256("   ")


def test_run_smoke_inference_is_deterministic_and_uses_blueprint_mel_bins() -> None:
    track_sha256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    first = run_smoke_inference(track_sha256, duration_seconds=0.25)
    second = run_smoke_inference(track_sha256, duration_seconds=0.25)
    other = run_smoke_inference("0000000000000000000000000000000000000000000000000000000000000001", duration_seconds=0.25)

    assert first == second
    assert first.mel_bins == DEFAULT_N_MELS
    assert first.frames > 0
    assert first.mean_energy > 0.0
    assert len(first.fingerprint) == 16
    assert first.fingerprint != other.fingerprint
