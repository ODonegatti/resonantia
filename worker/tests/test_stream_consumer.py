"""Testes unitários do consumidor de Redis Streams via Consumer Group."""

from __future__ import annotations

from collections.abc import Mapping
from typing import Any

import pytest
from redis.exceptions import ResponseError

from resonantia_worker.queue.stream_consumer import (
    RedisStreamConsumer,
    StreamJob,
    parse_stream_message,
)


class FakeRedisStreamClient:
    """Fake enxuto para testar `RedisStreamConsumer` sem dependência de rede."""

    def __init__(self) -> None:
        self.created_groups: list[tuple[str, str, str, bool]] = []
        self.queued_responses: list[list[Any]] = []
        self.acked: list[tuple[str, str, tuple[str, ...]]] = []
        self.group_error: Exception | None = None
        self.closed: bool = False

    def ping(self) -> bool:
        return True

    def xgroup_create(
        self,
        name: str,
        groupname: str,
        id: str = "$",
        mkstream: bool = False,
    ) -> bool:
        if self.group_error is not None:
            raise self.group_error
        self.created_groups.append((name, groupname, id, mkstream))
        return True

    def xreadgroup(
        self,
        groupname: str,
        consumername: str,
        streams: Mapping[str, str],
        count: int | None = None,
        block: int | None = None,
    ) -> list[Any]:
        if not self.queued_responses:
            return []
        return self.queued_responses.pop(0)

    def xack(self, name: str, groupname: str, *ids: str) -> int:
        self.acked.append((name, groupname, ids))
        return len(ids)

    def close(self) -> None:
        self.closed = True


def test_parse_stream_message_handles_bytes_and_fallbacks() -> None:
    job = parse_stream_message(
        b"1733250000000-0",
        {b"filename": b"spike.wav"},
    )

    assert job.message_id == "1733250000000-0"
    assert job.job_id == "1733250000000-0"
    assert job.track_sha256 == "1733250000000-0"
    assert job.payload == {"filename": "spike.wav"}


def test_ensure_consumer_group_creates_with_mkstream_and_zero_id() -> None:
    fake_redis = FakeRedisStreamClient()
    consumer = RedisStreamConsumer(
        fake_redis,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-1",
    )

    created = consumer.ensure_consumer_group()

    assert created is True
    assert fake_redis.created_groups == [
        ("resonantia:tracks:stream", "audio-workers", "0", True)
    ]


def test_ensure_consumer_group_ignores_busygroup_idempotently() -> None:
    fake_redis = FakeRedisStreamClient()
    fake_redis.group_error = ResponseError("BUSYGROUP Consumer Group name already exists")
    consumer = RedisStreamConsumer(
        fake_redis,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-1",
    )

    created = consumer.ensure_consumer_group()

    assert created is False


def test_ensure_consumer_group_reraises_unexpected_redis_error() -> None:
    fake_redis = FakeRedisStreamClient()
    fake_redis.group_error = ResponseError("WRONGTYPE Operation against a key holding the wrong kind of value")
    consumer = RedisStreamConsumer(
        fake_redis,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-1",
    )

    with pytest.raises(ResponseError, match="WRONGTYPE"):
        consumer.ensure_consumer_group()


def test_process_once_reads_handles_and_acks_single_message() -> None:
    fake_redis = FakeRedisStreamClient()
    fake_redis.queued_responses.append(
        [
            (
                "resonantia:tracks:stream",
                [
                    (
                        "1733250000001-0",
                        {
                            "job_id": "job-001",
                            "sha256": "abc123",
                            "filename": "spike-120bpm.wav",
                        },
                    )
                ],
            )
        ]
    )
    consumer = RedisStreamConsumer(
        fake_redis,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-1",
    )
    handled_jobs: list[StreamJob] = []

    processed = consumer.process_once(handled_jobs.append)

    assert processed == 1
    assert len(handled_jobs) == 1
    assert handled_jobs[0].job_id == "job-001"
    assert handled_jobs[0].track_sha256 == "abc123"
    assert fake_redis.acked == [
        ("resonantia:tracks:stream", "audio-workers", ("1733250000001-0",))
    ]


def test_process_once_does_not_ack_when_handler_fails() -> None:
    fake_redis = FakeRedisStreamClient()
    fake_redis.queued_responses.append(
        [
            (
                "resonantia:tracks:stream",
                [("1733250000002-0", {"job_id": "job-fail", "sha256": "deadbeef"})],
            )
        ]
    )
    consumer = RedisStreamConsumer(
        fake_redis,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-1",
    )

    def _failing_handler(_job: StreamJob) -> None:
        raise RuntimeError("erro simulado no processamento")

    with pytest.raises(RuntimeError, match="erro simulado"):
        consumer.process_once(_failing_handler)

    assert fake_redis.acked == []


def test_process_once_returns_zero_when_stream_is_empty() -> None:
    fake_redis = FakeRedisStreamClient()
    consumer = RedisStreamConsumer(
        fake_redis,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-1",
    )

    processed = consumer.process_once(lambda _job: None, block_ms=100)

    assert processed == 0
    assert fake_redis.acked == []
