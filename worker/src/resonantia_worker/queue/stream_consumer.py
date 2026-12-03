"""Consumidor de Redis Streams via Consumer Group para o worker RESONANTIA."""

from __future__ import annotations

import logging
import threading
import time
from collections.abc import Callable, Mapping
from dataclasses import dataclass
from typing import Any, Protocol

from redis.exceptions import RedisError, ResponseError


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


JobHandler = Callable[[StreamJob], None]


def _decode_str(value: Any) -> str:
    if isinstance(value, bytes):
        return value.decode("utf-8")
    return str(value)


def parse_stream_message(message_id: str | bytes, raw_fields: Mapping[Any, Any]) -> StreamJob:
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
    )


class RedisStreamConsumer:
    """Gerencia Consumer Group, leitura bloqueante (`XREADGROUP`) e confirmação (`XACK`)."""

    def __init__(
        self,
        client: RedisStreamClient,
        *,
        stream_key: str,
        consumer_group: str,
        worker_id: str,
        block_ms: int = 5_000,
        logger: logging.Logger | None = None,
    ) -> None:
        self._client = client
        self._stream_key = stream_key
        self._consumer_group = consumer_group
        self._worker_id = worker_id
        self._block_ms = block_ms
        self._logger = logger or logging.getLogger("resonantia_worker.queue")

    def ping(self) -> bool:
        """Verifica conectividade com o Redis."""
        return bool(self._client.ping())

    def ensure_consumer_group(self) -> bool:
        """Garante existência do Stream e do Consumer Group de forma idempotente.

        Usa `id="0"` com `mkstream=True` para que mensagens enfileiradas antes da subida
        do primeiro worker também sejam processadas. Retorna `True` se o grupo foi criado
        agora e `False` se já existia (`BUSYGROUP`).
        """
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
                jobs.append(parse_stream_message(message_id, raw_fields))
        return jobs

    def ack(self, message_id: str) -> int:
        """Confirma processamento da mensagem no Consumer Group via `XACK`."""
        return int(self._client.xack(self._stream_key, self._consumer_group, message_id))

    def process_once(self, handler: JobHandler, *, block_ms: int | None = None) -> int:
        """Consome, processa e confirma no máximo 1 mensagem do Stream."""
        jobs = self.read_next(count=1, block_ms=block_ms)
        if not jobs:
            return 0

        processed = 0
        for job in jobs:
            started_at = time.perf_counter()
            self._logger.info(
                "Mensagem recebida do Redis Stream",
                extra={
                    "event": "job_received",
                    "job_id": job.job_id,
                    "stream_id": job.message_id,
                    "sha256": job.track_sha256,
                },
            )
            try:
                handler(job)
            except Exception:
                elapsed_ms = round((time.perf_counter() - started_at) * 1_000.0, 2)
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

            self.ack(job.message_id)
            elapsed_ms = round((time.perf_counter() - started_at) * 1_000.0, 2)
            self._logger.info(
                "Mensagem processada e confirmada com XACK",
                extra={
                    "event": "job_acknowledged",
                    "job_id": job.job_id,
                    "stream_id": job.message_id,
                    "sha256": job.track_sha256,
                    "duration_ms": elapsed_ms,
                },
            )
            processed += 1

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
                # Em Sprint 3, falhas de job serão tratadas pelo fluxo de retry/DLQ.
                stop_event.wait(0.1)
