# RESONANTIA — Relatório Real de Benchmarks (PyTorch CPU + k6)

> **Gerado em (UTC):** `2026-12-06T21:51:16Z`  
> **Alvo de execução:** `http://web:80/api` (via proxy Nginx + Spring Boot 3 + Redis 7 + PostgreSQL 16 + PyTorch CPU `TORCH_NUM_THREADS=2`)  
> **Garantia de integridade:** 100% dos números abaixo provêm de execuções reais reproduzíveis via `loadtests/run_benchmarks.ps1` e `ml/reports/tcn_v1_eval.json`.

---

## 1. Cenário #1 — Escalabilidade Horizontal (`scale-workers.js`: 1 vs 2 vs 4 Workers)

Rajada simultânea de **12 faixas MP3 distintas de 120s** (`RATE_LIMIT_ENABLED=false` para isolamento de throughput puro).

| Workers | Concluídos | Wall-Clock (s) | Throughput (faixas/min) | Speedup vs 1W | Job E2E p50 / p95 (ms) | Worker CPU p50 / p95 (ms) | XPENDING / DLQ |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **1** | 12/12 | **9.87 s** | **72.95** | **`1.00x`** | 4900.5 / 8277.7 | 662.5 / 773.9 | `0 / 0` |
| **2** | 12/12 | **5.95 s** | **121.01** | **`1.66x`** | 2899.0 / 4722.3 | 722.0 / 881.2 | `0 / 0` |
| **4** | 12/12 | **4.70 s** | **153.19** | **`2.10x`** | 2506.0 / 3519.0 | 1116.0 / 1197.8 | `0 / 0` |

---

## 2. Cenário #2 — Deduplicação SHA-256 & Cache-Aside (`dedup-cache.js`: 200 VUs)

| Métrica | Meta Blueprint | Resultado Real |
| :--- | :---: | :---: |
| **Uploads concorrentes repetidos (`POST /api/tracks`)** | `200 VUs` | **200 VUs** (`6088` reqs) |
| **Latência `POST /api/tracks` Cache Hit (p50 / p95 / max)** | `p95 < 25 ms` | **2.67 / 6.33 / 18.03 ms** |
| **Taxa `SHA-256 cacheHit=true`** | `100%` | **100.00%** |
| **Jobs duplicados criados no PostgreSQL** | `0` | **`0`** |
| **Leitura `GET /chart` (`100 VUs`, `X-Cache: HIT`) p50 / p95** | `p95 < 20 ms` | **1.46 / 3.02 ms** (`100.00% HIT`) |

---

## 3. Cenário #3 — Stress de Rankings & Rate Limit `429` (`leaderboard-stress.js`: 150–300 VUs)

| Métrica | Meta Blueprint | Resultado Real |
| :--- | :---: | :---: |
| **Pico de VUs simultâneos (`GET /leaderboard`)** | `150–300 VUs` | **300 VUs** (`37873` reqs · `1343.1 req/s`) |
| **Leitura `GET /leaderboard` Redis ZSET (p50 / p95)** | `p95 < 50 ms` | **2.41 / 4.52 ms** (`100.00% HIT`) |
| **Escritas persistidas `POST /runs` (`201 Created`)** | `>= 20` | **30** (`p95 = 90.10 ms`) |
| **Bloqueios reais `429 Too Many Requests` (`Retry-After` + RFC 7807)** | `>= 20` | **45** (`p95 = 28.24 ms`) |
| **Erros inesperados (`4xx/5xx`)** | `0` | **`0`** |

---

## 4. Rede Neural Própria em PyTorch (`ResonantiaTCN v1` · Sprint 2)

- **Modelo:** `worker/models/resonantia_tcn_v1.pt` (`1.4943 MB`, `358,979` parâmetros, campo receptivo `23.84 s`)
- **Dataset-Macro F1 (`±70 ms`):** Beat **`0.9078`** · Downbeat **`0.7369`** · Onset **`0.9990`**
- **Latência CPU (faixa 3 min):** 1T `1071.1 ms` · 2T `662.9 ms` · 4T `472.1 ms`
