"""Configuração do worker carregada exclusivamente via variáveis de ambiente."""

from __future__ import annotations

import os
import socket
from collections.abc import Mapping
from dataclasses import dataclass, field
from pathlib import Path

from psycopg.conninfo import make_conninfo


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
    postgres_host: str
    postgres_port: int
    postgres_db: str
    postgres_user: str
    postgres_password: str = field(repr=False)
    audio_storage_dir: Path
    worker_id: str
    model_path: str
    max_retries: int
    claim_min_idle_ms: int
    chart_cache_ttl_sec: int
    log_level: str
    torch_num_threads: int
    block_ms: int
    ready_file: Path

    @property
    def postgres_conninfo(self) -> str:
        """Constrói string de conexão psycopg v3 sem expor credenciais no repr."""
        params: dict[str, str] = {
            "host": self.postgres_host,
            "port": str(self.postgres_port),
            "dbname": self.postgres_db,
            "user": self.postgres_user,
            "connect_timeout": "5",
        }
        if self.postgres_password:
            params["password"] = self.postgres_password
        return make_conninfo(**params)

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
            postgres_host=_parse_str(source, "POSTGRES_HOST", "postgres"),
            postgres_port=_parse_int(source, "POSTGRES_PORT", 5432, min_value=1, max_value=65535),
            postgres_db=_parse_str(source, "POSTGRES_DB", "resonantia"),
            postgres_user=_parse_str(source, "POSTGRES_USER", "resonantia"),
            postgres_password=_parse_str(source, "POSTGRES_PASSWORD", ""),
            audio_storage_dir=Path(_parse_str(source, "AUDIO_STORAGE_DIR", "/data/uploads")),
            worker_id=_parse_str(source, "WORKER_ID", default_worker_id),
            model_path=_parse_str(source, "WORKER_MODEL_PATH", "/app/models/resonantia_tcn_v1.pt"),
            max_retries=_parse_int(source, "WORKER_MAX_RETRIES", 3, min_value=1),
            claim_min_idle_ms=_parse_int(source, "WORKER_CLAIM_MIN_IDLE_MS", 180_000, min_value=1_000),
            chart_cache_ttl_sec=_parse_int(source, "WORKER_CHART_CACHE_TTL_SEC", 86_400, min_value=1),
            log_level=_parse_str(source, "WORKER_LOG_LEVEL", "INFO").upper(),
            torch_num_threads=_parse_int(source, "TORCH_NUM_THREADS", 2, min_value=1),
            block_ms=_parse_int(source, "WORKER_BLOCK_MS", 5000, min_value=100),
            ready_file=Path(_parse_str(source, "WORKER_READY_FILE", "/tmp/worker.ready")),
        )
