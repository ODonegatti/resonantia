"""Testes unitários para carregamento e validação de WorkerConfig."""

from __future__ import annotations

from pathlib import Path

import pytest

from resonantia_worker.config import WorkerConfig


def test_from_env_uses_expected_defaults() -> None:
    config = WorkerConfig.from_env({})

    assert config.redis_host == "redis"
    assert config.redis_port == 6379
    assert config.redis_stream_key == "resonantia:tracks:stream"
    assert config.redis_consumer_group == "audio-workers"
    assert config.redis_dlq_key == "resonantia:tracks:dlq"
    assert config.worker_id.startswith("worker-")
    assert config.model_path == "/app/models/resonantia_tcn_v1.pt"
    assert config.max_retries == 3
    assert config.log_level == "INFO"
    assert config.torch_num_threads == 2
    assert config.block_ms == 5000
    assert config.ready_file == Path("/tmp/worker.ready")


def test_from_env_applies_overrides() -> None:
    config = WorkerConfig.from_env(
        {
            "REDIS_HOST": "127.0.0.1",
            "REDIS_PORT": "6380",
            "REDIS_STREAM_KEY": "custom:stream",
            "REDIS_CONSUMER_GROUP": "custom-group",
            "REDIS_DLQ_KEY": "custom:dlq",
            "WORKER_ID": "worker-alpha",
            "WORKER_MODEL_PATH": "/models/custom.pt",
            "WORKER_MAX_RETRIES": "5",
            "WORKER_LOG_LEVEL": "debug",
            "TORCH_NUM_THREADS": "4",
            "WORKER_BLOCK_MS": "2500",
            "WORKER_READY_FILE": "/tmp/custom.ready",
        }
    )

    assert config.redis_host == "127.0.0.1"
    assert config.redis_port == 6380
    assert config.redis_stream_key == "custom:stream"
    assert config.redis_consumer_group == "custom-group"
    assert config.redis_dlq_key == "custom:dlq"
    assert config.worker_id == "worker-alpha"
    assert config.model_path == "/models/custom.pt"
    assert config.max_retries == 5
    assert config.log_level == "DEBUG"
    assert config.torch_num_threads == 4
    assert config.block_ms == 2500
    assert config.ready_file == Path("/tmp/custom.ready")


@pytest.mark.parametrize(
    ("env_var", "invalid_value"),
    [
        ("REDIS_PORT", "not-a-port"),
        ("REDIS_PORT", "0"),
        ("REDIS_PORT", "70000"),
        ("TORCH_NUM_THREADS", "0"),
        ("WORKER_MAX_RETRIES", "-1"),
        ("WORKER_BLOCK_MS", "50"),
    ],
)
def test_from_env_rejects_invalid_numeric_values(env_var: str, invalid_value: str) -> None:
    with pytest.raises(ValueError):
        WorkerConfig.from_env({env_var: invalid_value})
