"""Testes de carregamento e inferência real do TorchScript (.pt) no /worker."""

from __future__ import annotations

import json
from pathlib import Path

import pytest
import torch

from resonantia_worker.model import (
    EXPECTED_HEAD_NAMES,
    load_tcn_model,
)
from resonantia_worker.model.runtime import (
    DEFAULT_HOP_LENGTH,
    DEFAULT_N_FFT,
    DEFAULT_N_MELS,
    DEFAULT_SAMPLE_RATE,
)


def _resolve_release_model_path() -> Path:
    """Resolve `worker/models/resonantia_tcn_v1.pt` tanto em Docker (/app/models) quanto local."""
    candidates = (
        Path("/app/models/resonantia_tcn_v1.pt"),
        Path(__file__).resolve().parents[1] / "models" / "resonantia_tcn_v1.pt",
    )
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    return candidates[0]


def test_load_real_torchscript_release_model_and_metadata() -> None:
    model_path = _resolve_release_model_path()
    meta_path = model_path.with_suffix(".meta.json")

    assert model_path.is_file(), f"Peso TorchScript real ausente: {model_path}"
    assert meta_path.is_file(), f"Sidecar meta.json real ausente: {meta_path}"

    loaded = load_tcn_model(model_path, verify_sha256=True)

    # Peso compacto conforme Blueprint (~1.5 - 3.0 MB)
    size_mb = loaded.model_size_bytes / (1024.0 * 1024.0)
    assert 0.5 <= size_mb <= 3.0

    assert loaded.metadata is not None
    assert loaded.metadata.model_version == "resonantia_tcn_v1"
    assert loaded.metadata.head_names == EXPECTED_HEAD_NAMES
    assert loaded.metadata.sample_rate == DEFAULT_SAMPLE_RATE
    assert loaded.metadata.n_fft == DEFAULT_N_FFT
    assert loaded.metadata.hop_length == DEFAULT_HOP_LENGTH
    assert loaded.metadata.n_mels == DEFAULT_N_MELS
    assert set(loaded.metadata.thresholds.keys()) == set(EXPECTED_HEAD_NAMES)
    assert all(0.0 < v < 1.0 for v in loaded.metadata.thresholds.values())
    assert loaded.mel_transform.n_mels == DEFAULT_N_MELS
    assert loaded.mel_transform.n_fft == DEFAULT_N_FFT
    assert loaded.mel_transform.hop_length == DEFAULT_HOP_LENGTH


@pytest.mark.parametrize("num_frames", [64, 257, 1024])
def test_real_torchscript_variable_length_inference_and_bounds(num_frames: int) -> None:
    loaded = load_tcn_model(_resolve_release_model_path(), verify_sha256=True)
    gen = torch.Generator(device="cpu").manual_seed(100 + num_frames)
    log_mel = torch.rand((1, DEFAULT_N_MELS, num_frames), generator=gen, dtype=torch.float32) * 3.0

    result = loaded.predict_proba(log_mel)
    assert result.frames == num_frames
    assert result.head_names == EXPECTED_HEAD_NAMES
    assert result.probabilities.shape == (3, num_frames)
    assert result.probabilities.dtype == torch.float32
    assert torch.isfinite(result.probabilities).all()
    assert float(result.probabilities.min().item()) >= 0.0
    assert float(result.probabilities.max().item()) <= 1.0


def test_real_torchscript_smoke_inference_is_deterministic() -> None:
    loaded = load_tcn_model(_resolve_release_model_path(), verify_sha256=True)
    sha_a = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    sha_b = "a665a45920422f9d417e4867efdc4fb8a04a1f3fff1fa07e998e86f7f7a27ae3"

    first = loaded.smoke_infer_from_sha256(sha_a, duration_seconds=0.75)
    second = loaded.smoke_infer_from_sha256(sha_a, duration_seconds=0.75)
    other = loaded.smoke_infer_from_sha256(sha_b, duration_seconds=0.75)

    assert first.frames == second.frames > 0
    assert torch.equal(first.probabilities, second.probabilities)
    assert first.mean_probs == second.mean_probs
    assert not torch.equal(first.probabilities, other.probabilities)


def test_load_tcn_model_error_handling_and_sha256_mismatch(tmp_path: Path) -> None:
    with pytest.raises(FileNotFoundError):
        load_tcn_model(tmp_path / "missing.pt")

    real_model = _resolve_release_model_path()
    real_meta = real_model.with_suffix(".meta.json")
    tampered_meta = json.loads(real_meta.read_text(encoding="utf-8"))
    tampered_meta["model_sha256"] = "0" * 64
    tampered_meta_path = tmp_path / "tampered.meta.json"
    tampered_meta_path.write_text(json.dumps(tampered_meta), encoding="utf-8")

    with pytest.raises(ValueError, match="SHA-256"):
        load_tcn_model(real_model, metadata_path=tampered_meta_path, verify_sha256=True)

    loaded = load_tcn_model(real_model, verify_sha256=True)
    with pytest.raises(ValueError):
        loaded.predict_proba(torch.zeros((1, 40, 32), dtype=torch.float32))
    with pytest.raises(ValueError):
        loaded.predict_proba(torch.zeros((2, 1, 80, 32), dtype=torch.float32))
