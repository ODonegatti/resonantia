"""Armazenamento Redis 7 para cache SHA-256, snapshot de status e Pub/Sub SSE."""

from __future__ import annotations

import json
from collections.abc import Mapping
from datetime import datetime, timezone
from typing import Any, Literal, Protocol

from resonantia_worker.chart.validator import canonical_chart_json

JobStatus = Literal["PROCESSING", "COMPLETED", "FAILED"]


class RedisPipelineProtocol(Protocol):
    """Subconjunto tipado do pipeline Redis usado pelo `RedisJobStore`."""

    def set(self, name: str, value: str, ex: int | None = None) -> Any: ...

    def hset(self, name: str, mapping: Mapping[str, str | int]) -> Any: ...

    def expire(self, name: str, time: int) -> Any: ...

    def publish(self, channel: str, message: str) -> Any: ...

    def execute(self) -> list[Any]: ...


class RedisStoreClient(Protocol):
    """Subconjunto tipado do cliente Redis utilizado pelo `RedisJobStore`."""

    def get(self, name: str) -> str | bytes | None: ...

    def pipeline(self) -> RedisPipelineProtocol: ...


def chart_cache_key(sha256: str) -> str:
    """Retorna a chave oficial de cache-aside para `EncounterChart JSON v1`."""
    return f"resonantia:chart:{sha256.strip().lower()}"


def job_snapshot_key(job_id: str) -> str:
    """Retorna a chave Hash de snapshot de status do job."""
    return f"resonantia:job:{job_id.strip()}"


def job_events_channel(job_id: str) -> str:
    """Retorna o canal Pub/Sub para streaming SSE do ciclo de vida do job."""
    return f"resonantia:jobs:{job_id.strip()}:events"


def _utc_iso_now() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def build_job_status_event(
    *,
    job_id: str,
    sha256: str,
    status: JobStatus,
    worker_id: str,
    attempt: int,
    processing_ms: int | None = None,
    error_code: str | None = None,
    updated_at: str | None = None,
) -> dict[str, Any]:
    """Constrói o payload estruturado oficial publicado em `resonantia:jobs:{job_id}:events`."""
    return {
        "job_id": job_id,
        "sha256": sha256,
        "status": status,
        "worker_id": worker_id,
        "attempt": max(1, int(attempt)),
        "processing_ms": int(processing_ms) if processing_ms is not None else None,
        "error_code": error_code,
        "updated_at": updated_at if updated_at is not None else _utc_iso_now(),
    }


class RedisJobStore:
    """Gerencia cache SHA-256 de beatmaps, snapshots Hash e eventos Pub/Sub SSE no Redis."""

    def __init__(
        self,
        client: RedisStoreClient,
        *,
        chart_cache_ttl_sec: int = 86_400,
        job_snapshot_ttl_sec: int = 86_400,
    ) -> None:
        if chart_cache_ttl_sec < 1:
            raise ValueError(
                f"chart_cache_ttl_sec deve ser >= 1; recebido: {chart_cache_ttl_sec}"
            )
        if job_snapshot_ttl_sec < 1:
            raise ValueError(
                f"job_snapshot_ttl_sec deve ser >= 1; recebido: {job_snapshot_ttl_sec}"
            )
        self._client = client
        self._chart_cache_ttl_sec = chart_cache_ttl_sec
        self._job_snapshot_ttl_sec = job_snapshot_ttl_sec

    def _publish_status_event(
        self,
        pipe: RedisPipelineProtocol,
        event: Mapping[str, Any],
    ) -> None:
        job_id = str(event["job_id"])
        snapshot_mapping: dict[str, str] = {
            "job_id": job_id,
            "sha256": str(event["sha256"]),
            "status": str(event["status"]),
            "worker_id": str(event["worker_id"]),
            "attempt": str(event["attempt"]),
            "processing_ms": (
                "" if event["processing_ms"] is None else str(event["processing_ms"])
            ),
            "error_code": "" if event["error_code"] is None else str(event["error_code"]),
            "updated_at": str(event["updated_at"]),
        }
        snapshot_key = job_snapshot_key(job_id)
        pipe.hset(snapshot_key, mapping=snapshot_mapping)
        pipe.expire(snapshot_key, self._job_snapshot_ttl_sec)
        pipe.publish(
            job_events_channel(job_id),
            json.dumps(event, ensure_ascii=False, separators=(",", ":")),
        )

    def publish_processing(
        self,
        *,
        job_id: str,
        sha256: str,
        worker_id: str,
        attempt: int,
        updated_at: str | None = None,
    ) -> dict[str, Any]:
        """Atualiza snapshot Hash para `PROCESSING` e publica evento SSE no Pub/Sub."""
        event = build_job_status_event(
            job_id=job_id,
            sha256=sha256,
            status="PROCESSING",
            worker_id=worker_id,
            attempt=attempt,
            processing_ms=None,
            error_code=None,
            updated_at=updated_at,
        )
        pipe = self._client.pipeline()
        self._publish_status_event(pipe, event)
        pipe.execute()
        return event

    def cache_chart_and_publish_completed(
        self,
        *,
        job_id: str,
        sha256: str,
        chart: Mapping[str, Any],
        worker_id: str,
        attempt: int,
        processing_ms: int,
        chart_json_text: str | None = None,
        updated_at: str | None = None,
        cache_chart: bool = True,
    ) -> dict[str, Any]:
        """Grava chart validado no cache `resonantia:chart:{sha256}` (quando aprovado) e publica `COMPLETED`."""
        payload_json = (
            chart_json_text if chart_json_text is not None else canonical_chart_json(chart)
        )
        event = build_job_status_event(
            job_id=job_id,
            sha256=sha256,
            status="COMPLETED",
            worker_id=worker_id,
            attempt=attempt,
            processing_ms=max(0, int(processing_ms)),
            error_code=None,
            updated_at=updated_at,
        )
        pipe = self._client.pipeline()
        if cache_chart:
            pipe.set(chart_cache_key(sha256), payload_json, ex=self._chart_cache_ttl_sec)
        self._publish_status_event(pipe, event)
        pipe.execute()
        return event

    def publish_failed(
        self,
        *,
        job_id: str,
        sha256: str,
        worker_id: str,
        attempt: int,
        error_code: str,
        processing_ms: int | None = None,
        updated_at: str | None = None,
    ) -> dict[str, Any]:
        """Atualiza snapshot Hash para `FAILED` e publica evento de falha no Pub/Sub."""
        event = build_job_status_event(
            job_id=job_id,
            sha256=sha256,
            status="FAILED",
            worker_id=worker_id,
            attempt=attempt,
            processing_ms=processing_ms,
            error_code=error_code,
            updated_at=updated_at,
        )
        pipe = self._client.pipeline()
        self._publish_status_event(pipe, event)
        pipe.execute()
        return event

    def get_cached_chart_json(self, sha256: str) -> str | None:
        """Lê JSON em cache para o `sha256` informado (ou `None` em cache miss)."""
        raw = self._client.get(chart_cache_key(sha256))
        if raw is None:
            return None
        return raw.decode("utf-8") if isinstance(raw, bytes) else str(raw)
