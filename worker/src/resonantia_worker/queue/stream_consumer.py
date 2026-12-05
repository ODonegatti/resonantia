"""Consumidor de Redis Streams via Consumer Group com reclaim (`XAUTOCLAIM`) e DLQ."""

from __future__ import annotations

import logging
import threading
import time
from collections.abc import Callable, Mapping
from dataclasses import dataclass, field
from typing import Any, Protocol

from redis.exceptions import RedisError, ResponseError

from resonantia_worker.errors import (
    PermanentJobError,
    TransientJobError,
    WorkerJobError,
    classify_exception,
)
from resonantia_worker.queue.dlq import DeadLetterPublisher, DlqErrorType


class RedisStreamClient(Protocol):
    """Subconjunto tipado da API Redis utilizado pelo consumidor de Stream."""

    def ping(self) -> bool: ...

    def xgroup_create(
        self,
        name: str,
        groupname: str,
        id: str = "$",
        mkstream: bool = False,
    ) -> Any: ...

    def xreadgroup(
        self,
        groupname: str,
        consumername: str,
        streams: Mapping[str, str],
        count: int | None = None,
        block: int | None = None,
    ) -> list[Any]: ...

    def xack(self, name: str, groupname: str, *ids: str) -> int: ...

    def close(self) -> None: ...


@dataclass(frozen=True, slots=True)
class StreamJob:
    """Representação tipada de uma mensagem recebida do Redis Stream."""

    message_id: str
    job_id: str
    track_sha256: str
    payload: dict[str, str]
    attempt_count: int = field(default=1)


JobHandler = Callable[[StreamJob], None]
FailureCallback = Callable[[StreamJob, WorkerJobError, DlqErrorType], None]


def _decode_str(value: Any) -> str:
    if isinstance(value, bytes):
        return value.decode("utf-8")
    return str(value)


def parse_stream_message(
    message_id: str | bytes,
    raw_fields: Mapping[Any, Any],
    *,
    attempt_count: int = 1,
) -> StreamJob:
    """Converte uma entrada bruta do Redis Stream em um `StreamJob` tipado."""
    normalized_id = _decode_str(message_id)
    payload: dict[str, str] = {
        _decode_str(key): _decode_str(val)
        for key, val in raw_fields.items()
    }
    job_id = payload.get("job_id") or normalized_id
    track_sha256 = payload.get("sha256") or payload.get("track_sha256") or job_id

    return StreamJob(
        message_id=normalized_id,
        job_id=job_id,
        track_sha256=track_sha256,
        payload=payload,
        attempt_count=max(1, int(attempt_count)),
    )


class RedisStreamConsumer:
    """Gerencia Consumer Group, leitura (`XREADGROUP`), reclaim (`XAUTOCLAIM`), DLQ e `XACK`."""

    def __init__(
        self,
        client: RedisStreamClient,
        *,
        stream_key: str,
        consumer_group: str,
        worker_id: str,
        block_ms: int = 5_000,
        claim_min_idle_ms: int = 60_000,
        max_retries: int = 3,
        dlq_publisher: DeadLetterPublisher | None = None,
        on_terminal_failure: FailureCallback | None = None,
        logger: logging.Logger | None = None,
    ) -> None:
        self._client = client
        self._stream_key = stream_key
        self._consumer_group = consumer_group
        self._worker_id = worker_id
        self._block_ms = block_ms
        self._claim_min_idle_ms = max(1, int(claim_min_idle_ms))
        self._max_retries = max(1, int(max_retries))
        self._dlq_publisher = dlq_publisher
        self._on_terminal_failure = on_terminal_failure
        self._logger = logger or logging.getLogger("resonantia_worker.queue")

    def ping(self) -> bool:
        """Verifica conectividade com o Redis."""
        return bool(self._client.ping())

    def ensure_consumer_group(self) -> bool:
        """Garante existência do Stream e do Consumer Group de forma idempotente."""
        try:
            self._client.xgroup_create(
                name=self._stream_key,
                groupname=self._consumer_group,
                id="0",
                mkstream=True,
            )
            self._logger.info(
                "Consumer group criado no Redis Stream",
                extra={
                    "event": "consumer_group_created",
                    "stream_key": self._stream_key,
                    "consumer_group": self._consumer_group,
                },
            )
            return True
        except ResponseError as exc:
            if "BUSYGROUP" in str(exc):
                self._logger.info(
                    "Consumer group já existente; reutilizando",
                    extra={
                        "event": "consumer_group_reused",
                        "stream_key": self._stream_key,
                        "consumer_group": self._consumer_group,
                    },
                )
                return False
            raise

    def _get_delivery_count(self, message_id: str) -> int:
        xpending_range = getattr(self._client, "xpending_range", None)
        if xpending_range is None:
            return 1
        entries = xpending_range(
            self._stream_key,
            self._consumer_group,
            min=message_id,
            max=message_id,
            count=1,
        )
        if not entries:
            return 1
        first = entries[0]
        if isinstance(first, Mapping):
            return max(1, int(first.get("times_delivered", 1)))
        if isinstance(first, (tuple, list)) and len(first) >= 4:
            return max(1, int(first[3]))
        return 1

    def claim_stale_pending(self, *, count: int = 1) -> list[StreamJob]:
        """Reivindica mensagens órfãs/pendentes do PEL via `XAUTOCLAIM` + `XPENDING`."""
        xautoclaim = getattr(self._client, "xautoclaim", None)
        if xautoclaim is None:
            return []

        response = xautoclaim(
            self._stream_key,
            self._consumer_group,
            self._worker_id,
            self._claim_min_idle_ms,
            start_id="0-0",
            count=count,
        )
        if not response or len(response) < 2:
            return []

        claimed_entries = response[1] or []
        jobs: list[StreamJob] = []
        for entry in claimed_entries:
            if not isinstance(entry, (tuple, list)) or len(entry) < 2:
                continue
            raw_id, raw_fields = entry[0], entry[1]
            msg_id = _decode_str(raw_id)
            if raw_fields is None:
                # Entrada removida do stream antes do claim; confirma ACK para limpar PEL
                self.ack(msg_id)
                continue
            delivery_count = self._get_delivery_count(msg_id)
            jobs.append(
                parse_stream_message(
                    msg_id,
                    raw_fields,
                    attempt_count=delivery_count,
                )
            )
        return jobs

    def read_next(self, *, count: int = 1, block_ms: int | None = None) -> list[StreamJob]:
        """Lê novas mensagens (`>`) atribuídas a este consumer via `XREADGROUP`."""
        effective_block_ms = self._block_ms if block_ms is None else block_ms
        response = self._client.xreadgroup(
            groupname=self._consumer_group,
            consumername=self._worker_id,
            streams={self._stream_key: ">"},
            count=count,
            block=effective_block_ms,
        )
        if not response:
            return []

        jobs: list[StreamJob] = []
        for _stream_name, entries in response:
            for message_id, raw_fields in entries:
                jobs.append(parse_stream_message(message_id, raw_fields, attempt_count=1))
        return jobs

    def ack(self, message_id: str) -> int:
        """Confirma processamento da mensagem no Consumer Group via `XACK`."""
        return int(self._client.xack(self._stream_key, self._consumer_group, message_id))

    def _route_to_dlq_and_ack(
        self,
        job: StreamJob,
        err: WorkerJobError,
        dlq_error_type: DlqErrorType,
    ) -> None:
        assert self._dlq_publisher is not None
        dlq_entry_id = self._dlq_publisher.publish(
            original_stream_id=job.message_id,
            original_payload=job.payload,
            error_type=dlq_error_type,
            error_code=err.error_code,
            error_message=str(err),
            delivery_count=job.attempt_count,
            worker_id=self._worker_id,
        )
        self._logger.error(
            "Job movido para Dead-Letter Queue",
            extra={
                "event": "job_routed_to_dlq",
                "job_id": job.job_id,
                "stream_id": job.message_id,
                "sha256": job.track_sha256,
                "dlq_key": self._dlq_publisher.dlq_key,
                "dlq_entry_id": dlq_entry_id,
                "error_type": dlq_error_type,
                "error_code": err.error_code,
                "attempt": job.attempt_count,
            },
        )
        if self._on_terminal_failure is not None:
            try:
                self._on_terminal_failure(job, err, dlq_error_type)
            except Exception:
                self._logger.exception(
                    "Falha ao executar callback terminal de erro após envio à DLQ",
                    extra={
                        "event": "terminal_failure_callback_error",
                        "job_id": job.job_id,
                        "stream_id": job.message_id,
                    },
                )
        self.ack(job.message_id)

    def _handle_single_job(self, job: StreamJob, handler: JobHandler, *, reclaimed: bool) -> int:
        started_at = time.perf_counter()
        self._logger.info(
            "Mensagem reivindicada do PEL" if reclaimed else "Mensagem recebida do Redis Stream",
            extra={
                "event": "job_reclaimed" if reclaimed else "job_received",
                "job_id": job.job_id,
                "stream_id": job.message_id,
                "sha256": job.track_sha256,
                "attempt": job.attempt_count,
            },
        )

        # Mensagem que já excedeu max_retries (ex.: crash anterior na última tentativa) vai direto à DLQ
        if self._dlq_publisher is not None and job.attempt_count > self._max_retries:
            exceeded = TransientJobError(
                f"Limite de tentativas ({self._max_retries}) excedido no PEL (delivery_count={job.attempt_count}).",
                error_code="MAX_RETRIES_EXCEEDED",
            )
            self._route_to_dlq_and_ack(job, exceeded, "MAX_RETRIES_EXCEEDED")
            return 1

        try:
            handler(job)
        except Exception as exc:
            elapsed_ms = round((time.perf_counter() - started_at) * 1_000.0, 2)
            if self._dlq_publisher is None:
                self._logger.exception(
                    "Falha ao processar mensagem; XACK não enviado",
                    extra={
                        "event": "job_failed",
                        "job_id": job.job_id,
                        "stream_id": job.message_id,
                        "sha256": job.track_sha256,
                        "duration_ms": elapsed_ms,
                    },
                )
                raise

            classified = classify_exception(exc)
            if isinstance(classified, PermanentJobError):
                self._logger.warning(
                    "Erro permanente no processamento do job; enviando à DLQ",
                    extra={
                        "event": "job_permanent_failure",
                        "job_id": job.job_id,
                        "stream_id": job.message_id,
                        "sha256": job.track_sha256,
                        "error_code": classified.error_code,
                        "attempt": job.attempt_count,
                        "duration_ms": elapsed_ms,
                    },
                )
                self._route_to_dlq_and_ack(job, classified, "PERMANENT")
                return 1

            if job.attempt_count >= self._max_retries:
                self._logger.error(
                    "Tentativas esgotadas após erro transitório; enviando à DLQ",
                    extra={
                        "event": "job_max_retries_exceeded",
                        "job_id": job.job_id,
                        "stream_id": job.message_id,
                        "sha256": job.track_sha256,
                        "error_code": classified.error_code,
                        "attempt": job.attempt_count,
                        "max_retries": self._max_retries,
                        "duration_ms": elapsed_ms,
                    },
                )
                self._route_to_dlq_and_ack(job, classified, "MAX_RETRIES_EXCEEDED")
                return 1

            self._logger.warning(
                "Erro transitório no processamento; mantendo mensagem no PEL para retry",
                extra={
                    "event": "job_transient_failure",
                    "job_id": job.job_id,
                    "stream_id": job.message_id,
                    "sha256": job.track_sha256,
                    "error_code": classified.error_code,
                    "attempt": job.attempt_count,
                    "max_retries": self._max_retries,
                    "duration_ms": elapsed_ms,
                },
            )
            return 0

        self.ack(job.message_id)
        elapsed_ms = round((time.perf_counter() - started_at) * 1_000.0, 2)
        self._logger.info(
            "Mensagem processada e confirmada com XACK",
            extra={
                "event": "job_acknowledged",
                "job_id": job.job_id,
                "stream_id": job.message_id,
                "sha256": job.track_sha256,
                "attempt": job.attempt_count,
                "duration_ms": elapsed_ms,
            },
        )
        return 1

    def process_once(self, handler: JobHandler, *, block_ms: int | None = None) -> int:
        """Reivindica pendentes órfãs (se habilitado) ou consome 1 nova mensagem do Stream."""
        if self._dlq_publisher is not None:
            reclaimed_jobs = self.claim_stale_pending(count=1)
            if reclaimed_jobs:
                processed = 0
                for job in reclaimed_jobs:
                    processed += self._handle_single_job(job, handler, reclaimed=True)
                return processed

        jobs = self.read_next(count=1, block_ms=block_ms)
        if not jobs:
            return 0

        processed = 0
        for job in jobs:
            processed += self._handle_single_job(job, handler, reclaimed=False)
        return processed

    def run_forever(
        self,
        handler: JobHandler,
        stop_event: threading.Event,
        *,
        error_backoff_seconds: float = 1.0,
    ) -> None:
        """Loop contínuo de consumo até `stop_event` ser sinalizado."""
        self._logger.info(
            "Loop de consumo do Redis Stream iniciado",
            extra={
                "event": "consumer_loop_started",
                "stream_key": self._stream_key,
                "consumer_group": self._consumer_group,
                "block_ms": self._block_ms,
                "claim_min_idle_ms": self._claim_min_idle_ms,
                "max_retries": self._max_retries,
            },
        )
        while not stop_event.is_set():
            try:
                self.process_once(handler)
            except RedisError:
                self._logger.exception(
                    "Erro transitório de comunicação com o Redis; aguardando backoff",
                    extra={
                        "event": "redis_stream_error",
                        "backoff_seconds": error_backoff_seconds,
                    },
                )
                stop_event.wait(error_backoff_seconds)
            except Exception:
                self._logger.exception(
                    "Erro inesperado no loop do consumidor; aguardando breve backoff",
                    extra={"event": "consumer_unexpected_error"},
                )
                stop_event.wait(0.25)
