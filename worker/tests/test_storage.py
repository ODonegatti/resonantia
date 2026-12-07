"""Testes unitários de persistência PostgreSQL (`psycopg` v3) e cache/PubSub Redis."""

from __future__ import annotations

from contextlib import contextmanager
import json
from typing import Any
import uuid

import pytest

from resonantia_worker.storage import (
    PostgresRepository,
    RedisJobStore,
    chart_cache_key,
    job_events_channel,
    job_snapshot_key,
)


class _FakeCursor:
    def __init__(self, executed: list[tuple[str, tuple[Any, ...] | None]]) -> None:
        self._executed = executed
        self.rowcount = 1

    def execute(self, query: str, params: tuple[Any, ...] | None = None) -> None:
        self._executed.append((query, params))


class _FakeConnection:
    def __init__(self) -> None:
        self.executed: list[tuple[str, tuple[Any, ...] | None]] = []
        self.tx_started = 0
        self.tx_committed = 0
        self.tx_rolled_back = 0
        self.closed = False

    @contextmanager
    def transaction(self) -> Any:
        self.tx_started += 1
        try:
            yield self
        except Exception:
            self.tx_rolled_back += 1
            raise
        else:
            self.tx_committed += 1

    @contextmanager
    def cursor(self) -> Any:
        yield _FakeCursor(self.executed)

    def close(self) -> None:
        self.closed = True


class _FakeRedisPipeline:
    def __init__(self, store: _FakeRedisClient) -> None:
        self._store = store
        self._ops: list[tuple[str, tuple[Any, ...]]] = []

    def set(self, name: str, value: str, ex: int | None = None) -> None:
        self._ops.append(("set", (name, value, ex)))

    def hset(self, name: str, mapping: dict[str, str | int]) -> None:
        self._ops.append(("hset", (name, dict(mapping))))

    def expire(self, name: str, time: int) -> None:
        self._ops.append(("expire", (name, time)))

    def publish(self, channel: str, message: str) -> None:
        self._ops.append(("publish", (channel, message)))

    def execute(self) -> list[Any]:
        results: list[Any] = []
        for op, args in self._ops:
            if op == "set":
                key, val, ex = args
                self._store.kv[key] = (val, ex)
                results.append(True)
            elif op == "hset":
                key, mapping = args
                self._store.hashes.setdefault(key, {}).update(
                    {k: str(v) for k, v in mapping.items()}
                )
                results.append(len(mapping))
            elif op == "expire":
                key, ttl = args
                self._store.ttls[key] = ttl
                results.append(True)
            elif op == "publish":
                channel, message = args
                self._store.published.append((channel, message))
                results.append(1)
        self._ops.clear()
        return results


class _FakeRedisClient:
    def __init__(self) -> None:
        self.kv: dict[str, tuple[str, int | None]] = {}
        self.hashes: dict[str, dict[str, str]] = {}
        self.ttls: dict[str, int] = {}
        self.published: list[tuple[str, str]] = []

    def get(self, name: str) -> str | None:
        item = self.kv.get(name)
        return item[0] if item is not None else None

    def pipeline(self) -> _FakeRedisPipeline:
        return _FakeRedisPipeline(self)


def _sample_chart(sha256: str) -> dict[str, Any]:
    return {
        "schema_version": "1.0",
        "track": {
            "sha256": sha256,
            "title": "Cathedral Test",
            "artist": "Test Artist",
            "duration_sec": 12.0,
            "sample_rate_hz": 22050,
        },
        "analysis": {
            "model_version": "resonantia_tcn_v1",
            "seed": 424242,
            "generated_at": "2026-12-05T16:00:00Z",
        },
        "bpm": 120.0,
        "time_signature": {"beats_per_bar": 4, "beat_unit": 4},
        "beats": [],
        "onsets": [],
        "sections": [],
        "events": [],
    }


def test_postgres_repository_executes_idempotent_lifecycle_and_upsert() -> None:
    connections: list[_FakeConnection] = []

    def _fake_connect(_conninfo: str) -> _FakeConnection:
        conn = _FakeConnection()
        connections.append(conn)
        return conn

    repo = PostgresRepository("host=postgres dbname=resonantia", connect_fn=_fake_connect)
    job_id = str(uuid.uuid4())
    track_sha = "a" * 64
    model_sha = "b" * 64
    chart = _sample_chart(track_sha)

    assert repo.mark_job_processing(
        job_id=job_id,
        worker_id="worker-1",
        attempt_count=1,
        stream_message_id="1700000000000-0",
    ) == 1
    assert repo.save_beatmap_and_complete_job(
        job_id=job_id,
        track_sha256=track_sha,
        chart=chart,
        model_sha256=model_sha,
        worker_id="worker-1",
        attempt_count=1,
        processing_ms=640,
    ) == 1
    # Reexecução idempotente do mesmo beatmap
    assert repo.save_beatmap_and_complete_job(
        job_id=job_id,
        track_sha256=track_sha,
        chart=chart,
        model_sha256=model_sha,
        worker_id="worker-2",
        attempt_count=2,
        processing_ms=615,
    ) == 1
    assert repo.mark_job_failed(
        job_id=job_id,
        worker_id="worker-1",
        attempt_count=3,
        error_code="X" * 80,
        error_message="Falha permanente simulada",
        processing_ms=42,
    ) == 1

    assert len(connections) == 4
    assert all(c.tx_committed == 1 and c.closed for c in connections)

    proc_sql, proc_params = connections[0].executed[0]
    assert "status = 'PROCESSING'" in proc_sql
    assert "status <> 'COMPLETED'" in proc_sql
    assert proc_params == ("worker-1", 1, "1700000000000-0", job_id)

    track_sql, track_params = connections[1].executed[0]
    upsert_sql, upsert_params = connections[1].executed[1]
    done_sql, done_params = connections[1].executed[2]
    assert "UPDATE tracks" in track_sql
    assert track_params == (12.0, 22050, track_sha)
    assert "ON CONFLICT (track_sha256) DO UPDATE" in upsert_sql
    assert upsert_params[0] == track_sha
    assert upsert_params[3] == model_sha
    assert json.loads(upsert_params[6])["bpm"] == 120.0
    assert "status = 'COMPLETED'" in done_sql
    assert done_params == ("worker-1", 1, 640, job_id)

    fail_sql, fail_params = connections[3].executed[0]
    assert "status = 'FAILED'" in fail_sql
    assert len(fail_params[2]) == 64  # truncado no limite VARCHAR(64)

    with pytest.raises(ValueError, match="UUID"):
        repo.mark_job_processing(
            job_id="not-a-uuid",
            worker_id="worker-1",
            attempt_count=1,
            stream_message_id="1-0",
        )


def test_redis_job_store_caches_chart_snapshots_hash_and_publishes_sse_events() -> None:
    client = _FakeRedisClient()
    store = RedisJobStore(client, chart_cache_ttl_sec=7200, job_snapshot_ttl_sec=3600)

    job_id = str(uuid.uuid4())
    sha = "c" * 64
    chart = _sample_chart(sha)

    ev_proc = store.publish_processing(
        job_id=job_id,
        sha256=sha,
        worker_id="worker-alpha",
        attempt=1,
        updated_at="2026-12-05T16:00:00Z",
    )
    assert ev_proc["status"] == "PROCESSING"
    assert client.hashes[job_snapshot_key(job_id)]["status"] == "PROCESSING"
    assert client.ttls[job_snapshot_key(job_id)] == 3600

    ev_done = store.cache_chart_and_publish_completed(
        job_id=job_id,
        sha256=sha,
        chart=chart,
        worker_id="worker-alpha",
        attempt=1,
        processing_ms=520,
        updated_at="2026-12-05T16:00:01Z",
    )
    assert ev_done["status"] == "COMPLETED"
    cached_raw = store.get_cached_chart_json(sha)
    assert cached_raw is not None
    assert json.loads(cached_raw)["track"]["sha256"] == sha
    assert client.kv[chart_cache_key(sha)][1] == 7200

    ev_fail = store.publish_failed(
        job_id=job_id,
        sha256=sha,
        worker_id="worker-beta",
        attempt=3,
        error_code="SHA256_MISMATCH",
        processing_ms=12,
        updated_at="2026-12-05T16:00:02Z",
    )
    assert ev_fail["status"] == "FAILED"
    assert client.hashes[job_snapshot_key(job_id)]["error_code"] == "SHA256_MISMATCH"

    channel = job_events_channel(job_id)
    assert [c for c, _ in client.published] == [channel, channel, channel]
    published_statuses = [json.loads(msg)["status"] for _, msg in client.published]
    assert published_statuses == ["PROCESSING", "COMPLETED", "FAILED"]


def test_redis_job_store_skips_public_chart_cache_when_cache_chart_is_false() -> None:
    client = _FakeRedisClient()
    store = RedisJobStore(client, chart_cache_ttl_sec=7200, job_snapshot_ttl_sec=3600)

    job_id = str(uuid.uuid4())
    sha = "d" * 64
    chart = _sample_chart(sha)

    ev_done = store.cache_chart_and_publish_completed(
        job_id=job_id,
        sha256=sha,
        chart=chart,
        worker_id="worker-pending",
        attempt=1,
        processing_ms=310,
        updated_at="2026-12-06T20:00:00Z",
        cache_chart=False,
    )
    assert ev_done["status"] == "COMPLETED"
    assert store.get_cached_chart_json(sha) is None
    assert chart_cache_key(sha) not in client.kv
    assert client.hashes[job_snapshot_key(job_id)]["status"] == "COMPLETED"
