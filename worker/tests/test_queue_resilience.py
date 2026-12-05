"""Testes de resiliência em Redis Streams: classificação, XAUTOCLAIM, retries e DLQ."""

from __future__ import annotations

from collections.abc import Mapping
from typing import Any

import psycopg
import pytest
from redis.exceptions import RedisError

from resonantia_worker.audio.decoder import (
    AudioDurationError,
    AudioFormatError,
    AudioIntegrityError,
    AudioPathSecurityError,
)
from resonantia_worker.chart.validator import ChartValidationError
from resonantia_worker.errors import (
    PermanentJobError,
    TransientJobError,
    WorkerJobError,
    classify_exception,
)
from resonantia_worker.queue import (
    DeadLetterPublisher,
    DlqErrorType,
    RedisStreamConsumer,
    StreamJob,
)


class _StatefulFakeStreamRedis:
    """Simulador fiel de Redis Stream + PEL + XAUTOCLAIM + XPENDING + DLQ."""

    def __init__(self) -> None:
        self.streams: dict[str, list[tuple[str, dict[str, str]]]] = {}
        self.pel: dict[str, dict[str, Any]] = {}
        self.acked_ids: list[str] = []
        self._seq = 0

    def ping(self) -> bool:
        return True

    def xgroup_create(
        self,
        name: str,
        groupname: str,
        id: str = "$",
        mkstream: bool = False,
    ) -> bool:
        if mkstream:
            self.streams.setdefault(name, [])
        return True

    def xadd(self, name: str, fields: Mapping[str, Any]) -> str:
        self._seq += 1
        msg_id = f"1700000000000-{self._seq}"
        self.streams.setdefault(name, []).append(
            (msg_id, {str(k): str(v) for k, v in fields.items()})
        )
        return msg_id

    def push_existing_pel(
        self,
        stream_name: str,
        msg_id: str,
        fields: dict[str, str],
        *,
        consumer: str,
        idle_ms: int,
        times_delivered: int,
    ) -> None:
        self.streams.setdefault(stream_name, []).append((msg_id, dict(fields)))
        self.pel[msg_id] = {
            "consumer": consumer,
            "idle_ms": idle_ms,
            "times_delivered": times_delivered,
            "fields": dict(fields),
        }

    def xreadgroup(
        self,
        groupname: str,
        consumername: str,
        streams: Mapping[str, str],
        count: int | None = None,
        block: int | None = None,
    ) -> list[Any]:
        stream_name = next(iter(streams))
        entries = self.streams.get(stream_name, [])
        delivered_set = set(self.pel) | set(self.acked_ids)
        unread = [item for item in entries if item[0] not in delivered_set]
        if not unread:
            return []
        limit = count if count is not None else 1
        batch = unread[:limit]
        for msg_id, fields in batch:
            self.pel[msg_id] = {
                "consumer": consumername,
                "idle_ms": 0,
                "times_delivered": 1,
                "fields": dict(fields),
            }
        return [(stream_name, batch)]

    def xautoclaim(
        self,
        name: str,
        groupname: str,
        consumername: str,
        min_idle_time: int,
        start_id: str = "0-0",
        count: int | None = None,
        justid: bool = False,
    ) -> list[Any]:
        claimed: list[tuple[str, dict[str, str]]] = []
        limit = count if count is not None else 100
        for msg_id, meta in list(self.pel.items()):
            if meta["idle_ms"] >= min_idle_time:
                meta["consumer"] = consumername
                meta["idle_ms"] = 0
                meta["times_delivered"] += 1
                claimed.append((msg_id, dict(meta["fields"])))
                if len(claimed) >= limit:
                    break
        return ["0-0", claimed, []]

    def xpending_range(
        self,
        name: str,
        groupname: str,
        min: str,
        max: str,
        count: int,
        consumername: str | None = None,
        idle: int | None = None,
    ) -> list[dict[str, Any]]:
        meta = self.pel.get(min)
        if meta is None:
            return []
        return [
            {
                "message_id": min,
                "consumer": meta["consumer"],
                "time_since_delivered": meta["idle_ms"],
                "times_delivered": meta["times_delivered"],
            }
        ]

    def xack(self, name: str, groupname: str, *ids: str) -> int:
        count = 0
        for msg_id in ids:
            if msg_id in self.pel:
                del self.pel[msg_id]
                self.acked_ids.append(msg_id)
                count += 1
        return count

    def close(self) -> None:
        return None


def test_classify_exception_separates_permanent_and_transient_errors() -> None:
    for exc in (
        AudioPathSecurityError("path traversal"),
        AudioIntegrityError("sha mismatch"),
        AudioDurationError("too short"),
        AudioFormatError("corrupt mp3"),
        ChartValidationError("invalid schema"),
        ValueError("missing field"),
        psycopg.DataError("invalid uuid"),
    ):
        classified = classify_exception(exc)
        assert isinstance(classified, PermanentJobError)

    for exc in (
        RedisError("connection lost"),
        psycopg.OperationalError("pg restarting"),
        TimeoutError("timeout"),
        OSError("io error"),
    ):
        classified = classify_exception(exc)
        assert isinstance(classified, TransientJobError)


def test_permanent_poison_pill_routes_to_dlq_immediately_and_acks() -> None:
    fake = _StatefulFakeStreamRedis()
    fake.xadd(
        "resonantia:tracks:stream",
        {
            "job_id": "job-poison",
            "sha256": "a" * 64,
            "audio_path": "../escape.mp3",
            "title": "Poison",
            "artist": "Bad",
        },
    )

    dlq = DeadLetterPublisher(fake, dlq_key="resonantia:tracks:dlq")
    terminal_calls: list[tuple[str, str, DlqErrorType]] = []

    def _on_fail(job: StreamJob, err: WorkerJobError, err_type: DlqErrorType) -> None:
        terminal_calls.append((job.job_id, err.error_code, err_type))

    consumer = RedisStreamConsumer(
        fake,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-1",
        dlq_publisher=dlq,
        on_terminal_failure=_on_fail,
    )

    def _handler(_job: StreamJob) -> None:
        raise AudioPathSecurityError("path traversal bloqueado")

    processed = consumer.process_once(_handler)
    assert processed == 1
    assert len(fake.pel) == 0
    assert len(fake.acked_ids) == 1
    assert terminal_calls == [("job-poison", "INVALID_AUDIO_PATH", "PERMANENT")]

    dlq_entries = fake.streams["resonantia:tracks:dlq"]
    assert len(dlq_entries) == 1
    dlq_fields = dlq_entries[0][1]
    assert dlq_fields["job_id"] == "job-poison"
    assert dlq_fields["error_type"] == "PERMANENT"
    assert dlq_fields["error_code"] == "INVALID_AUDIO_PATH"
    assert dlq_fields["delivery_count"] == "1"
    assert dlq_fields["worker_id"] == "worker-1"


def test_reclaim_after_worker_crash_succeeds_on_second_attempt() -> None:
    fake = _StatefulFakeStreamRedis()
    # Simula mensagem entregue ao worker-dead que morreu antes do ACK (idle >= min_idle_ms)
    fake.push_existing_pel(
        "resonantia:tracks:stream",
        "1700000000001-0",
        {"job_id": "job-crash", "sha256": "b" * 64, "audio_path": "ok.wav"},
        consumer="worker-dead",
        idle_ms=65_000,
        times_delivered=1,
    )

    dlq = DeadLetterPublisher(fake, dlq_key="resonantia:tracks:dlq")
    consumer_b = RedisStreamConsumer(
        fake,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-healthy",
        claim_min_idle_ms=60_000,
        max_retries=3,
        dlq_publisher=dlq,
    )

    seen_attempts: list[int] = []

    def _handler(job: StreamJob) -> None:
        seen_attempts.append(job.attempt_count)

    assert consumer_b.process_once(_handler) == 1
    assert seen_attempts == [2]
    assert fake.pel == {}
    assert fake.acked_ids == ["1700000000001-0"]
    assert "resonantia:tracks:dlq" not in fake.streams


def test_transient_error_retries_and_routes_to_dlq_after_max_retries() -> None:
    fake = _StatefulFakeStreamRedis()
    fake.xadd(
        "resonantia:tracks:stream",
        {"job_id": "job-flaky", "sha256": "c" * 64, "audio_path": "track.wav"},
    )

    dlq = DeadLetterPublisher(fake, dlq_key="resonantia:tracks:dlq")
    terminal_calls: list[tuple[str, int, DlqErrorType]] = []

    def _on_fail(job: StreamJob, err: WorkerJobError, err_type: DlqErrorType) -> None:
        terminal_calls.append((err.error_code, job.attempt_count, err_type))

    consumer = RedisStreamConsumer(
        fake,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-1",
        claim_min_idle_ms=1_000,
        max_retries=3,
        dlq_publisher=dlq,
        on_terminal_failure=_on_fail,
    )

    attempts_seen: list[int] = []

    def _always_transient_fail(job: StreamJob) -> None:
        attempts_seen.append(job.attempt_count)
        raise psycopg.OperationalError("banco temporariamente indisponível")

    # Tentativa 1: falha transitória -> fica no PEL sem ACK e sem DLQ
    assert consumer.process_once(_always_transient_fail) == 0
    assert attempts_seen == [1]
    assert len(fake.pel) == 1
    assert "resonantia:tracks:dlq" not in fake.streams

    # Envelhece PEL para simular expiração de idle antes da tentativa 2
    msg_id = next(iter(fake.pel))
    fake.pel[msg_id]["idle_ms"] = 2_000

    # Tentativa 2: reclaim via XAUTOCLAIM -> ainda < max_retries (3), permanece no PEL
    assert consumer.process_once(_always_transient_fail) == 0
    assert attempts_seen == [1, 2]
    assert len(fake.pel) == 1
    assert "resonantia:tracks:dlq" not in fake.streams

    # Tentativa 3: reclaim via XAUTOCLAIM -> atinge max_retries=3 -> envia à DLQ + XACK
    fake.pel[msg_id]["idle_ms"] = 2_000
    assert consumer.process_once(_always_transient_fail) == 1
    assert attempts_seen == [1, 2, 3]
    assert len(fake.pel) == 0
    assert fake.acked_ids == [msg_id]
    assert terminal_calls == [("TRANSIENT_INFRA_ERROR", 3, "MAX_RETRIES_EXCEEDED")]

    dlq_fields = fake.streams["resonantia:tracks:dlq"][0][1]
    assert dlq_fields["error_type"] == "MAX_RETRIES_EXCEEDED"
    assert dlq_fields["error_code"] == "TRANSIENT_INFRA_ERROR"
    assert dlq_fields["delivery_count"] == "3"


def test_exceeded_pel_from_crash_moves_directly_to_dlq_without_rerunning_handler() -> None:
    fake = _StatefulFakeStreamRedis()
    fake.push_existing_pel(
        "resonantia:tracks:stream",
        "1700000000009-0",
        {"job_id": "job-already-exhausted", "sha256": "d" * 64},
        consumer="worker-crashed",
        idle_ms=70_000,
        times_delivered=3,  # XAUTOCLAIM incrementará para 4 (> max_retries=3)
    )
    dlq = DeadLetterPublisher(fake, dlq_key="resonantia:tracks:dlq")
    consumer = RedisStreamConsumer(
        fake,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-2",
        claim_min_idle_ms=60_000,
        max_retries=3,
        dlq_publisher=dlq,
    )

    called = False

    def _should_not_run(_job: StreamJob) -> None:
        nonlocal called
        called = True

    assert consumer.process_once(_should_not_run) == 1
    assert called is False
    assert fake.acked_ids == ["1700000000009-0"]
    assert fake.streams["resonantia:tracks:dlq"][0][1]["error_type"] == "MAX_RETRIES_EXCEEDED"
