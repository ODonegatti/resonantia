"""Testes E2E do pipeline completo do worker e da CLI offline `generate-chart`."""

from __future__ import annotations

import json
import math
import subprocess
import sys
import uuid
from contextlib import contextmanager
from pathlib import Path
from typing import Any

import numpy as np
import soundfile as sf

from resonantia_worker.audio import DEFAULT_SAMPLE_RATE, compute_file_sha256
from resonantia_worker.chart import validate_encounter_chart
from resonantia_worker.main import main, parse_args
from resonantia_worker.model import load_tcn_model
from resonantia_worker.pipeline import AudioAnalysisPipeline
from resonantia_worker.queue import DeadLetterPublisher, RedisStreamConsumer
from resonantia_worker.storage import (
    PostgresRepository,
    RedisJobStore,
    chart_cache_key,
    job_events_channel,
    job_snapshot_key,
)


def _resolve_release_model_path() -> Path:
    candidates = (
        Path("/app/models/resonantia_tcn_v1.pt"),
        Path(__file__).resolve().parents[1] / "models" / "resonantia_tcn_v1.pt",
    )
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    return candidates[0]


def _write_percussive_wav(path: Path, duration_sec: float = 8.0) -> str:
    sr = DEFAULT_SAMPLE_RATE
    total_samples = int(round(sr * duration_sec))
    audio = np.zeros((total_samples,), dtype=np.float32)

    kick_t = np.arange(int(sr * 0.14), dtype=np.float32) / float(sr)
    kick = 0.65 * np.exp(-kick_t / 0.05) * np.sin(2.0 * math.pi * 80.0 * kick_t)
    for idx in range(int(duration_sec / 0.5)):
        start = int(round(idx * 0.5 * sr))
        end = min(total_samples, start + kick.size)
        audio[start:end] += kick[: end - start]

    t = np.arange(total_samples, dtype=np.float32) / float(sr)
    audio += 0.08 * np.sin(2.0 * math.pi * 110.0 * t)
    sf.write(str(path), audio.astype(np.float32), sr, subtype="PCM_16")
    return compute_file_sha256(path)


class _FakePgCursor:
    def __init__(self, log: list[tuple[str, tuple[Any, ...] | None]]) -> None:
        self._log = log
        self.rowcount = 1

    def execute(self, query: str, params: tuple[Any, ...] | None = None) -> None:
        self._log.append((query, params))


class _FakePgConnection:
    def __init__(self, shared_log: list[tuple[str, tuple[Any, ...] | None]]) -> None:
        self._log = shared_log

    @contextmanager
    def transaction(self) -> Any:
        yield self

    @contextmanager
    def cursor(self) -> Any:
        yield _FakePgCursor(self._log)

    def close(self) -> None:
        return None


class _FakeRedisPipeline:
    def __init__(self, client: _FakeFullRedis) -> None:
        self._client = client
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
        out: list[Any] = []
        for op, args in self._ops:
            if op == "set":
                self._client.kv[args[0]] = (args[1], args[2])
                out.append(True)
            elif op == "hset":
                self._client.hashes.setdefault(args[0], {}).update(
                    {k: str(v) for k, v in args[1].items()}
                )
                out.append(len(args[1]))
            elif op == "expire":
                out.append(True)
            elif op == "publish":
                self._client.published.append((args[0], args[1]))
                out.append(1)
        self._ops.clear()
        return out


class _FakeFullRedis:
    def __init__(self) -> None:
        self.streams: dict[str, list[tuple[str, dict[str, str]]]] = {}
        self.pel: dict[str, dict[str, Any]] = {}
        self.acked: list[str] = []
        self.kv: dict[str, tuple[str, int | None]] = {}
        self.hashes: dict[str, dict[str, str]] = {}
        self.published: list[tuple[str, str]] = []
        self._seq = 0

    def ping(self) -> bool:
        return True

    def xgroup_create(self, name: str, groupname: str, id: str = "$", mkstream: bool = False) -> bool:
        if mkstream:
            self.streams.setdefault(name, [])
        return True

    def xadd(self, name: str, fields: dict[str, Any]) -> str:
        self._seq += 1
        msg_id = f"1700000001000-{self._seq}"
        self.streams.setdefault(name, []).append(
            (msg_id, {str(k): str(v) for k, v in fields.items()})
        )
        return msg_id

    def xreadgroup(
        self,
        groupname: str,
        consumername: str,
        streams: dict[str, str],
        count: int | None = None,
        block: int | None = None,
    ) -> list[Any]:
        stream_name = next(iter(streams))
        delivered = set(self.pel) | set(self.acked)
        unread = [e for e in self.streams.get(stream_name, []) if e[0] not in delivered]
        if not unread:
            return []
        batch = unread[: (count or 1)]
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
        return ["0-0", [], []]

    def xpending_range(self, *args: Any, **kwargs: Any) -> list[dict[str, Any]]:
        return []

    def xack(self, name: str, groupname: str, *ids: str) -> int:
        cnt = 0
        for msg_id in ids:
            if msg_id in self.pel:
                del self.pel[msg_id]
                self.acked.append(msg_id)
                cnt += 1
        return cnt

    def get(self, name: str) -> str | None:
        item = self.kv.get(name)
        return item[0] if item is not None else None

    def pipeline(self) -> _FakeRedisPipeline:
        return _FakeRedisPipeline(self)

    def close(self) -> None:
        return None


def test_end_to_end_pipeline_processes_valid_track_and_poison_pill(tmp_path: Path) -> None:
    storage_dir = tmp_path / "uploads"
    storage_dir.mkdir()
    wav_path = storage_dir / "valid_track.wav"
    sha256 = _write_percussive_wav(wav_path, duration_sec=8.0)

    loaded_model = load_tcn_model(_resolve_release_model_path(), verify_sha256=True)
    pg_log: list[tuple[str, tuple[Any, ...] | None]] = []
    pg_repo = PostgresRepository(
        "host=postgres dbname=resonantia",
        connect_fn=lambda _dsn: _FakePgConnection(pg_log),
    )
    fake_redis = _FakeFullRedis()
    redis_store = RedisJobStore(fake_redis, chart_cache_ttl_sec=86_400)
    dlq = DeadLetterPublisher(fake_redis, dlq_key="resonantia:tracks:dlq")

    pipeline = AudioAnalysisPipeline(
        loaded_model=loaded_model,
        storage_dir=storage_dir,
        postgres_repo=pg_repo,
        redis_store=redis_store,
        worker_id="worker-e2e",
    )
    consumer = RedisStreamConsumer(
        fake_redis,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-e2e",
        dlq_publisher=dlq,
        on_terminal_failure=pipeline.handle_terminal_failure,
    )

    valid_job_id = str(uuid.uuid4())
    fake_redis.xadd(
        "resonantia:tracks:stream",
        {
            "job_id": valid_job_id,
            "sha256": sha256,
            "audio_path": "valid_track.wav",
            "title": "E2E Track",
            "artist": "Test Unit",
        },
    )

    assert consumer.process_once(lambda j: pipeline.process_job(j)) == 1
    assert fake_redis.pel == {}
    assert len(fake_redis.acked) == 1

    # Cache Redis + snapshot Hash + Pub/Sub SSE gravados
    cached_json = fake_redis.get(chart_cache_key(sha256))
    assert cached_json is not None
    chart = json.loads(cached_json)
    validate_encounter_chart(chart)
    assert chart["track"]["title"] == "E2E Track"
    assert fake_redis.hashes[job_snapshot_key(valid_job_id)]["status"] == "COMPLETED"
    statuses = [
        json.loads(msg)["status"]
        for ch, msg in fake_redis.published
        if ch == job_events_channel(valid_job_id)
    ]
    assert statuses == ["PROCESSING", "COMPLETED"]

    # PG recebeu PROCESSING, UPDATE tracks, UPSERT beatmaps e COMPLETED
    sql_joined = "\n".join(sql for sql, _ in pg_log)
    assert "status = 'PROCESSING'" in sql_joined
    assert "INSERT INTO beatmaps" in sql_joined
    assert "status = 'COMPLETED'" in sql_joined

    # Agora injeta um poison pill com path traversal -> deve ir direto para DLQ + FAILED + ACK
    poison_job_id = str(uuid.uuid4())
    fake_redis.xadd(
        "resonantia:tracks:stream",
        {
            "job_id": poison_job_id,
            "sha256": sha256,
            "audio_path": "../outside.wav",
        },
    )
    assert consumer.process_once(lambda j: pipeline.process_job(j)) == 1
    assert len(fake_redis.streams["resonantia:tracks:dlq"]) == 1
    dlq_item = fake_redis.streams["resonantia:tracks:dlq"][0][1]
    assert dlq_item["error_type"] == "PERMANENT"
    assert dlq_item["error_code"] == "INVALID_AUDIO_PATH"
    assert fake_redis.hashes[job_snapshot_key(poison_job_id)]["status"] == "FAILED"
    assert "status = 'FAILED'" in "\n".join(sql for sql, _ in pg_log)


def test_pipeline_skips_public_redis_chart_cache_when_cache_chart_is_false(tmp_path: Path) -> None:
    storage_dir = tmp_path / "uploads"
    storage_dir.mkdir()
    wav_path = storage_dir / "pending_community.wav"
    sha256 = _write_percussive_wav(wav_path, duration_sec=6.0)

    loaded_model = load_tcn_model(_resolve_release_model_path(), verify_sha256=True)
    pg_log: list[tuple[str, tuple[Any, ...] | None]] = []
    pg_repo = PostgresRepository(
        "host=postgres dbname=resonantia",
        connect_fn=lambda _dsn: _FakePgConnection(pg_log),
    )
    fake_redis = _FakeFullRedis()
    redis_store = RedisJobStore(fake_redis, chart_cache_ttl_sec=86_400)
    dlq = DeadLetterPublisher(fake_redis, dlq_key="resonantia:tracks:dlq")

    pipeline = AudioAnalysisPipeline(
        loaded_model=loaded_model,
        storage_dir=storage_dir,
        postgres_repo=pg_repo,
        redis_store=redis_store,
        worker_id="worker-pending",
    )
    consumer = RedisStreamConsumer(
        fake_redis,
        stream_key="resonantia:tracks:stream",
        consumer_group="audio-workers",
        worker_id="worker-pending",
        dlq_publisher=dlq,
        on_terminal_failure=pipeline.handle_terminal_failure,
    )

    pending_job_id = str(uuid.uuid4())
    fake_redis.xadd(
        "resonantia:tracks:stream",
        {
            "job_id": pending_job_id,
            "sha256": sha256,
            "audio_path": "pending_community.wav",
            "title": "Community Pending",
            "artist": "Indie",
            "cache_chart": "false",
        },
    )

    assert consumer.process_once(lambda j: pipeline.process_job(j)) == 1
    assert fake_redis.get(chart_cache_key(sha256)) is None
    assert fake_redis.hashes[job_snapshot_key(pending_job_id)]["status"] == "COMPLETED"
    assert "INSERT INTO beatmaps" in "\n".join(sql for sql, _ in pg_log)


def test_parse_args_and_offline_generate_chart_cli(tmp_path: Path) -> None:
    worker_args = parse_args(["--once"])
    assert worker_args.command is None
    assert worker_args.once is True

    wav_path = tmp_path / "demo_input.wav"
    _write_percussive_wav(wav_path, duration_sec=6.0)
    out_a = tmp_path / "out_a.chart.json"
    out_b = tmp_path / "out_b.chart.json"
    model_path = _resolve_release_model_path()

    rc_a = main(
        [
            "generate-chart",
            str(wav_path),
            "--output",
            str(out_a),
            "--title",
            "Cathedral Demo",
            "--artist",
            "RESONANTIA",
            "--model",
            str(model_path),
            "--generated-at",
            "2026-12-05T17:00:00Z",
        ]
    )
    assert rc_a == 0
    assert out_a.is_file()
    parsed = json.loads(out_a.read_text(encoding="utf-8"))
    validate_encounter_chart(parsed)
    assert parsed["track"]["title"] == "Cathedral Demo"
    assert parsed["track"]["artist"] == "RESONANTIA"

    # Execução via `python -m resonantia_worker generate-chart` em subprocesso real
    completed = subprocess.run(
        [
            sys.executable,
            "-m",
            "resonantia_worker",
            "generate-chart",
            str(wav_path),
            "--output",
            str(out_b),
            "--title",
            "Cathedral Demo",
            "--artist",
            "RESONANTIA",
            "--model",
            str(model_path),
            "--generated-at",
            "2026-12-05T17:00:00Z",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    assert completed.returncode == 0, completed.stderr
    assert out_a.read_text(encoding="utf-8") == out_b.read_text(encoding="utf-8")
