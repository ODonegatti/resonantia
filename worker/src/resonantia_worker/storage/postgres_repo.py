"""Repositório PostgreSQL (`psycopg` v3) para `tracks`, `analysis_jobs` e `beatmaps`."""

from __future__ import annotations

from collections.abc import Callable, Mapping
from contextlib import AbstractContextManager
import logging
from typing import Any, Protocol
import uuid

import psycopg

from resonantia_worker.chart.validator import canonical_chart_json


class CursorProtocol(Protocol):
    """Subconjunto tipado de cursor `psycopg` v3."""

    rowcount: int

    def execute(self, query: str, params: tuple[Any, ...] | None = None) -> Any: ...


class ConnectionProtocol(Protocol):
    """Subconjunto tipado de conexão `psycopg` v3 com suporte a transações."""

    def cursor(self) -> AbstractContextManager[CursorProtocol]: ...

    def transaction(self) -> AbstractContextManager[Any]: ...

    def close(self) -> None: ...


ConnectFn = Callable[[str], ConnectionProtocol]


def _default_connect(conninfo: str) -> psycopg.Connection[Any]:
    return psycopg.connect(conninfo, autocommit=False)


def _is_valid_uuid(value: str) -> bool:
    try:
        uuid.UUID(value)
        return True
    except ValueError:
        return False


_SQL_MARK_PROCESSING = """
UPDATE analysis_jobs
SET status = 'PROCESSING',
    worker_id = %s,
    attempt_count = GREATEST(attempt_count, %s),
    stream_message_id = %s,
    started_at = COALESCE(started_at, NOW()),
    error_code = NULL,
    error_message = NULL
WHERE id = %s::uuid
  AND status <> 'COMPLETED'
"""

_SQL_UPDATE_TRACK_AUDIO_METADATA = """
UPDATE tracks
SET duration_sec = %s,
    sample_rate_hz = %s
WHERE sha256 = %s
"""

_SQL_UPSERT_BEATMAP = """
INSERT INTO beatmaps (
    track_sha256,
    schema_version,
    model_version,
    model_sha256,
    seed,
    bpm,
    chart_json,
    generated_at
)
VALUES (%s, %s, %s, %s, %s, %s, %s::jsonb, %s::timestamptz)
ON CONFLICT (track_sha256) DO UPDATE SET
    schema_version = EXCLUDED.schema_version,
    model_version = EXCLUDED.model_version,
    model_sha256 = EXCLUDED.model_sha256,
    seed = EXCLUDED.seed,
    bpm = EXCLUDED.bpm,
    chart_json = EXCLUDED.chart_json,
    generated_at = EXCLUDED.generated_at
"""

_SQL_MARK_COMPLETED = """
UPDATE analysis_jobs
SET status = 'COMPLETED',
    worker_id = %s,
    attempt_count = GREATEST(attempt_count, %s),
    processing_ms = %s,
    error_code = NULL,
    error_message = NULL,
    finished_at = NOW()
WHERE id = %s::uuid
"""

_SQL_MARK_FAILED = """
UPDATE analysis_jobs
SET status = 'FAILED',
    worker_id = %s,
    attempt_count = GREATEST(attempt_count, %s),
    error_code = %s,
    error_message = %s,
    processing_ms = %s,
    finished_at = NOW()
WHERE id = %s::uuid
  AND status <> 'COMPLETED'
"""


class PostgresRepository:
    """Persistência transacional e idempotente dos jobs e beatmaps no PostgreSQL 16."""

    def __init__(
        self,
        conninfo: str,
        *,
        connect_fn: ConnectFn | None = None,
        logger: logging.Logger | None = None,
    ) -> None:
        self._conninfo = conninfo
        self._connect: ConnectFn = connect_fn if connect_fn is not None else _default_connect
        self._logger = logger or logging.getLogger("resonantia_worker.storage.postgres")

    def mark_job_processing(
        self,
        *,
        job_id: str,
        worker_id: str,
        attempt_count: int,
        stream_message_id: str,
    ) -> int:
        """Transiciona o job para `PROCESSING` atualizando worker, tentativa e stream ID."""
        if not _is_valid_uuid(job_id):
            raise ValueError(f"job_id deve ser UUID válido para PostgreSQL; recebido: {job_id!r}")

        conn = self._connect(self._conninfo)
        try:
            with conn.transaction():
                with conn.cursor() as cur:
                    cur.execute(
                        _SQL_MARK_PROCESSING,
                        (worker_id, max(1, attempt_count), stream_message_id[:64], job_id),
                    )
                    updated = int(cur.rowcount)
            if updated == 0:
                self._logger.warning(
                    "analysis_jobs não atualizado em PROCESSING (inexistente ou já COMPLETED)",
                    extra={"event": "pg_job_not_updated", "job_id": job_id},
                )
            return updated
        finally:
            conn.close()

    def save_beatmap_and_complete_job(
        self,
        *,
        job_id: str,
        track_sha256: str,
        chart: Mapping[str, Any],
        model_sha256: str,
        worker_id: str,
        attempt_count: int,
        processing_ms: int,
        chart_json_text: str | None = None,
    ) -> int:
        """Atualiza metadados da faixa, faz upsert idempotente em `beatmaps` e conclui o job."""
        if not _is_valid_uuid(job_id):
            raise ValueError(f"job_id deve ser UUID válido para PostgreSQL; recebido: {job_id!r}")

        track = chart["track"]
        analysis = chart["analysis"]
        payload_json = (
            chart_json_text if chart_json_text is not None else canonical_chart_json(chart)
        )
        duration_sec = float(track["duration_sec"])
        sample_rate_hz = int(track["sample_rate_hz"])
        schema_version = str(chart["schema_version"])
        model_version = str(analysis["model_version"])
        seed = int(analysis["seed"])
        bpm = round(float(chart["bpm"]), 2)
        generated_at = str(analysis["generated_at"])

        conn = self._connect(self._conninfo)
        try:
            with conn.transaction():
                with conn.cursor() as cur:
                    cur.execute(
                        _SQL_UPDATE_TRACK_AUDIO_METADATA,
                        (duration_sec, sample_rate_hz, track_sha256),
                    )
                    cur.execute(
                        _SQL_UPSERT_BEATMAP,
                        (
                            track_sha256,
                            schema_version,
                            model_version,
                            model_sha256,
                            seed,
                            bpm,
                            payload_json,
                            generated_at,
                        ),
                    )
                    cur.execute(
                        _SQL_MARK_COMPLETED,
                        (worker_id, max(1, attempt_count), max(0, processing_ms), job_id),
                    )
                    updated = int(cur.rowcount)
            return updated
        finally:
            conn.close()

    def mark_job_failed(
        self,
        *,
        job_id: str,
        worker_id: str,
        attempt_count: int,
        error_code: str,
        error_message: str,
        processing_ms: int | None = None,
    ) -> int:
        """Registra falha terminal (`FAILED`) em `analysis_jobs` preservando jobs já concluídos."""
        if not _is_valid_uuid(job_id):
            raise ValueError(f"job_id deve ser UUID válido para PostgreSQL; recebido: {job_id!r}")

        safe_code = (error_code or "WORKER_FAILED").strip()[:64]
        safe_message = (error_message or "Falha sem descrição").strip()[:4000]
        safe_ms = max(0, processing_ms) if processing_ms is not None else None

        conn = self._connect(self._conninfo)
        try:
            with conn.transaction():
                with conn.cursor() as cur:
                    cur.execute(
                        _SQL_MARK_FAILED,
                        (
                            worker_id,
                            max(1, attempt_count),
                            safe_code,
                            safe_message,
                            safe_ms,
                            job_id,
                        ),
                    )
                    updated = int(cur.rowcount)
            return updated
        finally:
            conn.close()
