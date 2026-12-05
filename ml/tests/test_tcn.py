"""Testes unitários, campo receptivo empírico e TorchScript para ResonantiaTCN."""

from __future__ import annotations

import math
from pathlib import Path

import pytest
import torch
import torch.nn as nn

from resonantia_ml.data import LogMelConfig, TargetWideningConfig, build_frame_targets
from resonantia_ml.models import (
    MAX_RECOMMENDED_PARAMS,
    MIN_RECEPTIVE_FIELD_SEC,
    MIN_RECOMMENDED_PARAMS,
    ResonantiaTCN,
    TCNConfig,
    export_torchscript,
)


def test_parameter_budget_summary_and_config_roundtrip() -> None:
    cfg = TCNConfig()
    reconstructed = TCNConfig.from_dict(cfg.to_dict())
    assert reconstructed == cfg

    model = ResonantiaTCN(cfg)
    total_params = model.count_parameters(trainable_only=False)
    trainable_params = model.count_parameters(trainable_only=True)

    assert total_params == trainable_params
    assert MIN_RECOMMENDED_PARAMS <= total_params <= MAX_RECOMMENDED_PARAMS
    assert total_params == 358_979

    summary = model.summary_dict()
    assert summary["architecture"] == "ResonantiaTCN"
    assert summary["head_names"] == ["beat", "downbeat", "onset"]
    assert summary["total_parameters"] == total_params
    assert summary["receptive_field_frames"] == 2_053
    assert summary["receptive_field_seconds"] >= MIN_RECEPTIVE_FIELD_SEC
    assert 1.2 <= summary["estimated_fp32_size_mb"] <= 2.5


def test_receptive_field_analytical_and_empirical_via_autograd() -> None:
    # Desativa dropout para inspeção determinística da propagação exata de gradientes
    cfg = TCNConfig(dropout=0.0)
    model = ResonantiaTCN(cfg)
    model.eval()

    rf_frames = model.receptive_field_frames()
    rf_sec = model.receptive_field_seconds(hop_length=256, sample_rate=22_050)
    assert rf_frames == 2_053
    assert rf_sec >= MIN_RECEPTIVE_FIELD_SEC
    assert math.isclose(rf_sec, 2053 * 256 / 22_050, rel_tol=1e-6)

    total_frames = 2_200
    center = total_frames // 2

    for head_idx in (0, 2):  # 0=beat (rhythmic_head), 2=onset (onset_head)
        model.zero_grad(set_to_none=True)
        gen = torch.Generator(device="cpu").manual_seed(100 + head_idx)
        x = torch.randn((1, 1, 80, total_frames), generator=gen, dtype=torch.float32)
        x.requires_grad_(True)

        logits = model(x)
        logits[0, head_idx, center].backward()

        assert x.grad is not None
        grad_per_frame = x.grad.abs().sum(dim=(0, 1, 2))
        active_indices = torch.nonzero(grad_per_frame > 0.0, as_tuple=False).squeeze(-1)

        min_idx = int(active_indices.min().item())
        max_idx = int(active_indices.max().item())
        empirical_span = max_idx - min_idx + 1

        half_rf = (rf_frames - 1) // 2
        assert min_idx == center - half_rf
        assert max_idx == center + half_rf
        assert empirical_span == rf_frames
        assert float(empirical_span * 256) / 22_050.0 >= MIN_RECEPTIVE_FIELD_SEC


@pytest.mark.parametrize("num_frames", [1, 7, 64, 257, 1_024])
def test_arbitrary_durations_and_initial_bias(num_frames: int) -> None:
    torch.manual_seed(2026)
    model = ResonantiaTCN()
    model.eval()

    x = torch.randn((2, 1, 80, num_frames), dtype=torch.float32)
    with torch.inference_mode():
        logits = model(x)
        probs = model.predict_proba(x)

    assert logits.shape == (2, 3, num_frames)
    assert logits.dtype == torch.float32
    assert torch.isfinite(logits).all()

    assert probs.shape == (2, 3, num_frames)
    assert float(probs.min().item()) > 0.0
    assert float(probs.max().item()) < 1.0
    assert torch.allclose(probs, torch.sigmoid(logits), atol=1e-6)

    # Com input nulo e pesos de saída inicializados próximos da média negativa (-2.2),
    # BatchNorm em eval mantém ativação inicial contida e probabilidades bem abaixo de 0.5
    with torch.inference_mode():
        zero_probs = model.predict_proba(torch.zeros((1, 1, 80, 32), dtype=torch.float32))
    assert float(zero_probs.mean().item()) < 0.25


def test_torchscript_export_save_reload_and_variable_length_parity(tmp_path: Path) -> None:
    torch.manual_seed(42)
    model = ResonantiaTCN()
    model.eval()

    pt_path = tmp_path / "resonantia_tcn_test.pt"
    loaded = export_torchscript(
        model,
        pt_path,
        verify_parity=True,
        test_lengths=(17, 256, 777),
        max_abs_diff_tol=1e-5,
    )

    assert pt_path.is_file()
    size_mb = pt_path.stat().st_size / (1024.0 * 1024.0)
    assert 1.2 <= size_mb <= 2.5

    # Valida que a mesma instância torch.jit.load aceita comprimentos T arbitrários sem trace fixo
    reloaded = torch.jit.load(str(pt_path), map_location="cpu")
    reloaded.eval()
    assert loaded is not None

    gen = torch.Generator(device="cpu").manual_seed(777)
    with torch.inference_mode():
        for t_len in (17, 256, 777):
            sample = torch.randn((1, 1, 80, t_len), generator=gen, dtype=torch.float32)
            eager_logits = model(sample)
            script_logits = reloaded(sample)
            assert script_logits.shape == (1, 3, t_len)
            assert float((eager_logits - script_logits).abs().max().item()) < 1e-5

            eager_probs = model.predict_proba(sample)
            script_probs = reloaded.predict_proba(sample)
            assert float((eager_probs - script_probs).abs().max().item()) < 1e-5


@pytest.mark.parametrize(
    "kwargs",
    [
        {"n_mels": 12},
        {"n_mels": 82},
        {"frontend_channels": (16, 24)},
        {"frontend_channels": (2, 16, 24)},
        {"tcn_channels": 4},
        {"dilations": ()},
        {"dilations": (1, 0, 4)},
        {"tcn_kernel_size": 4},
        {"head_hidden_channels": 2},
        {"dropout": 0.6},
        {"head_bias_init": float("nan")},
    ],
)
def test_tcn_config_and_input_validation_errors(kwargs: dict[str, object]) -> None:
    with pytest.raises(ValueError):
        TCNConfig(**kwargs)  # type: ignore[arg-type]

    model = ResonantiaTCN()
    model.eval()

    with pytest.raises(ValueError):
        model(torch.zeros((1, 80, 32)))  # 3D em vez de 4D
    with pytest.raises(ValueError):
        model(torch.zeros((1, 2, 80, 32)))  # C != 1
    with pytest.raises(ValueError):
        model(torch.zeros((1, 1, 64, 32)))  # n_mels != 80
    with pytest.raises(ValueError):
        model(torch.zeros((1, 1, 80, 0)))  # T == 0


def test_training_gradient_flow_with_card3_frame_targets() -> None:
    torch.manual_seed(123)
    model = ResonantiaTCN()
    model.train()

    mel_cfg = LogMelConfig()
    wid = TargetWideningConfig(radius=2, weights=(1.0, 0.5, 0.25))
    num_frames = 256
    targets, mask = build_frame_targets(
        num_frames,
        beats_ms=(500.0, 1000.0, 1500.0, 2000.0),
        downbeats_ms=(500.0, 2000.0),
        onsets_ms=(500.0, 750.0, 1000.0, 1500.0, 2000.0),
        has_beat=True,
        has_downbeat=True,
        has_onset=True,
        mel_config=mel_cfg,
        widening=wid,
    )

    x = torch.randn((2, 1, 80, num_frames), dtype=torch.float32)
    y = targets.unsqueeze(0).expand(2, -1, -1)
    m = mask.view(1, 3, 1).expand(2, -1, num_frames)

    logits = model(x)
    loss_fn = nn.BCEWithLogitsLoss(reduction="none")
    loss = (loss_fn(logits, y) * m).sum() / m.sum()
    assert torch.isfinite(loss)
    loss.backward()

    grads = [p.grad for p in model.parameters() if p.requires_grad]
    assert all(g is not None for g in grads)
    assert all(torch.isfinite(g).all() for g in grads if g is not None)
    assert all(float(g.abs().sum().item()) > 0.0 for g in grads if g is not None)
