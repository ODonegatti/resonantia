"""Ingere `leaderboard_seed.mp3` via Nginx (`POST /api/tracks`) e aguarda COMPLETED."""

from __future__ import annotations

import json
import sys
import time
import urllib.request
import uuid
from pathlib import Path


def post_multipart_track(base_url: str, file_path: Path, title: str, artist: str) -> dict:
    boundary = f"----ResonantiaK6{uuid.uuid4().hex}"
    file_bytes = file_path.read_bytes()
    parts: list[bytes] = []

    for name, value in (("title", title), ("artist", artist)):
        parts.append(
            (
                f"--{boundary}\r\n"
                f'Content-Disposition: form-data; name="{name}"\r\n\r\n'
                f"{value}\r\n"
            ).encode("utf-8")
        )

    parts.append(
        (
            f"--{boundary}\r\n"
            f'Content-Disposition: form-data; name="file"; filename="{file_path.name}"\r\n'
            f"Content-Type: audio/mpeg\r\n\r\n"
        ).encode("utf-8")
        + file_bytes
        + b"\r\n"
    )
    parts.append(f"--{boundary}--\r\n".encode("utf-8"))
    body = b"".join(parts)

    req = urllib.request.Request(
        f"{base_url.rstrip('/')}/tracks",
        data=body,
        method="POST",
        headers={
            "Content-Type": f"multipart/form-data; boundary={boundary}",
            "Accept": "application/json",
        },
    )
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode("utf-8"))


def main() -> int:
    base_url = sys.argv[1] if len(sys.argv) > 1 else "http://web:80/api"
    file_path = Path(sys.argv[2] if len(sys.argv) > 2 else "/loadtests/fixtures/leaderboard_seed.mp3")
    res = post_multipart_track(base_url, file_path, "Leaderboard Stress Track", "k6 LoadTest")
    sha256 = res["trackSha256"]
    job_id = res.get("jobId")

    if res.get("status") != "COMPLETED" and job_id:
        deadline = time.monotonic() + 60.0
        while time.monotonic() < deadline:
            with urllib.request.urlopen(f"{base_url.rstrip('/')}/jobs/{job_id}", timeout=10) as poll:
                dto = json.loads(poll.read().decode("utf-8"))
                if dto.get("status") == "COMPLETED":
                    break
                if dto.get("status") == "FAILED":
                    raise RuntimeError(f"Seed job FAILED: {dto}")
            time.sleep(0.1)
        else:
            raise TimeoutError(f"Timeout aguardando seed job {job_id}")

    print(json.dumps({"status": "COMPLETED", "trackSha256": sha256}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
