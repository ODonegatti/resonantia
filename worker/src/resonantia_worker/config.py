"""Configuração do worker carregada exclusivamente via variáveis de ambiente."""

from __future__ import annotations

import os
import socket
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path


def _parse_str(env: Mapping[str, str], key: str, default: str) -> str:
    raw = env.get(key)
    if raw is None or not raw.strip():
        return default
    return raw.strip()


def _parse_int(
    env: Mapping[str, str],
    key: str,
    default: int,
    *,
    min_value: int,
    max_value: int | None = None,
) -> int:
    raw = env.get(key)
    if raw is None or not raw.strip():
        value = default
    else:
        try:
            value = int(raw.strip())
        except ValueError as exc:
            raise ValueError(f"Variável {key} deve ser um inteiro válido; recebido: {raw!r}") from exc

    if value < min_value:
        raise ValueError(f"Variável {key} deve ser >= {min_value}; recebido: {value}")
    if max_value is not None and value > max_value:
        raise ValueError(f"Variável {key} deve ser <= {max_value}; recebido: {value}")
    return value


@dataclass(frozen=True, slots=True)
class WorkerConfig:
    """Parâmetros operacionais do worker RESONANTIA."""

    redis_host: str
    redis_port: int
    redis_stream_key: str
    redis_consumer_group: str
    redis_dlq_key: str
    worker_id: str
    model_path: str
    max_retries: int
    log_level: str
    torch_num_threads: int
    block_ms: int
    ready_file: Path

    @classmethod
    def from_env(cls, env: Mapping[str, str] | None = None) -> WorkerConfig:
        """Constrói a configuração a partir do dicionário de ambiente informado (ou os.environ)."""
        source: Mapping[str, str] = os.environ if env is None else env
        default_worker_id = f"worker-{socket.gethostname()}"

        return cls(
            redis_host=_parse_str(source, "REDIS_HOST", "redis"),
            redis_port=_parse_int(source, "REDIS_PORT", 6379, min_value=1, max_value=65535),
            redis_stream_key=_parse_str(source, "REDIS_STREAM_KEY", "resonantia:tracks:stream"),
            redis_consumer_group=_parse_str(source, "REDIS_CONSUMER_GROUP", "audio-workers"),
            redis_dlq_key=_parse_str(source, "REDIS_DLQ_KEY", "resonantia:tracks:dlq"),
            worker_id=_parse_str(source, "WORKER_ID", default_worker_id),
            model_path=_parse_str(source, "WORKER_MODEL_PATH", "/app/models/resonantia_tcn_v1.pt"),
            max_retries=_parse_int(source, "WORKER_MAX_RETRIES", 3, min_value=1),
            log_level=_parse_str(source, "WORKER_LOG_LEVEL", "INFO").upper(),
            torch_num_threads=_parse_int(source, "TORCH_NUM_THREADS", 2, min_value=1),
            block_ms=_parse_int(source, "WORKER_BLOCK_MS", 5000, min_value=100),
            ready_file=Path(_parse_str(source, "WORKER_READY_FILE", "/tmp/worker.ready")),
        )
