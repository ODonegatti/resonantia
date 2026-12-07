# RESONANTIA

**Arena de combate rítmico em estética Vitral Gótico** ([Godot 4.7.2 WebGL2](game/)) onde uma **rede neural própria em PyTorch** ([`ResonantiaTCN v1`](ml/)) analisa qualquer música (`MP3`, `WAV` ou `OGG`) e gera batalhas determinísticas na batida — orquestrada por um **back-end poliglota escalável** em Java 21 (Spring Boot 3), Redis 7, PostgreSQL 16 e provada com suíte de testes de carga **k6**.

> **Jogue agora no navegador (24/7, sem instalação):** [`https://odonegatti.github.io/resonantia/`](https://odonegatti.github.io/resonantia/) *(publicado automaticamente a partir da `main` via [GitHub Pages CI](.github/workflows/deploy-pages.yml), com fallback `Modo Local` para as 5 faixas CC0 pré-processadas e painel interativo **Desempenho**).*  
> **Vídeo Demo (60s · 1080p):** [`docs/portfolio/resonantia-demo-60s.mp4`](docs/portfolio/resonantia-demo-60s.mp4) *(roteiro em [`demo-video-60s-script.md`](docs/portfolio/demo-video-60s-script.md)).*

![RESONANTIA — Arena Vitral Gótico com o Boss Serafim da Rosácea durante o DROP](docs/design-refs/screenshots/01-arena-cathedral.png)

---

## Sumário

- [Visão do Produto & Dois Modos de Operação](#visão-do-produto--dois-modos-de-operação)
- [Arquitetura do Sistema](#arquitetura-do-sistema)
- [Métricas Reais de Engenharia (PyTorch CPU + k6)](#métricas-reais-de-engenharia-pytorch-cpu--k6)
- [Capturas da Aplicação](#capturas-da-aplicação)
- [Estrutura do Monorepo](#estrutura-do-monorepo)
- [Como Executar Localmente (Full Stack Docker)](#como-executar-localmente-full-stack-docker)
- [Testes Automatizados das 7 Camadas](#testes-automatizados-das-7-camadas)
- [Licenças, Créditos Musicais & Compliance](#licenças-créditos-musicais--compliance)

---

## Visão do Produto & Dois Modos de Operação

| Modo | Onde Roda | O que Entrega |
| :--- | :--- | :--- |
| **Site Estático 24/7 (`Modo Local`)** | GitHub Pages (R\$ 0,00 · zero servidor ligado) | Executa Godot 4 WebGL2 Single-Thread direto no browser com **5 faixas CC0 1.0** pré-processadas pela `ResonantiaTCN v1`, calibração de latência em milissegundos, recordes locais em `localStorage` e painel visual **Desempenho** alimentado por [`benchmarks.v1.json`](web/assets/benchmarks/benchmarks.v1.json). |
| **Stack Completa Local (`Setlist Online`)** | `docker compose up -d --build --scale worker=4` | Habilita upload de qualquer áudio (`MP3/WAV/OGG` até 30 MB) ou link público do TikTok, sanitização **CDR** (*Content Disarm & Reconstruction* via `ffprobe`/`ffmpeg`), deduplicação instantânea por **SHA-256**, fila **Redis Streams** com múltiplos workers PyTorch CPU, progresso em tempo real via **SSE**, placar ao vivo (**Redis `ZSET` + PostgreSQL 16**), Rate Limit distribuído (`429 Too Many Requests`) e painel discreto de **Curadoria Admin** (sessão `HttpOnly`, zero login exigido dos jogadores). |

---

## Arquitetura do Sistema

```mermaid
flowchart LR
    Browser["Web Shell (HTML5 / CSS3 / ES6+) + Godot 4.7.2 WebGL2"]

    subgraph StaticMode["Site Público 24/7 (Fallback Automático)"]
        Browser -.->|"GET /api/health indisponível"| Demos["5 Faixas CC0 + EncounterCharts JSON + benchmarks.v1.json"]
    end

    subgraph FullStack["Modo Full Stack Local (docker compose up --scale worker=N)"]
        Browser -->|"REST / Multipart / SSE"| Nginx["Nginx Proxy (web:80)"]
        Nginx -->|"/api/*"| API["Spring Boot 3 API (Java 21 · CDR ffmpeg · Flyway V1–V4)"]
        API -->|"Cache SHA-256 · Rate Limit · ZSET Rankings · Streams"| Redis[("Redis 7")]
        API -->|"tracks · analysis_jobs · beatmaps JSONB · runs"| PG[("PostgreSQL 16")]
        API -.->|"POST /extract (rede interna isolada)"| Extractor["Media Extractor (yt-dlp + ffmpeg · read-only)"]
        Redis -->|"Consumer Group: audio-workers"| W1["Worker PyTorch CPU #1"]
        Redis -->|"Consumer Group: audio-workers"| W2["Worker PyTorch CPU #2"]
        Redis -->|"Consumer Group: audio-workers"| WN["Worker PyTorch CPU #N"]
        W1 & W2 & WN -->|"EncounterChart JSON v1 (seed SHA-256)"| PG
        W1 -.->|"Após 3 falhas"| DLQ["Redis DLQ (tracks:dlq)"]
    end
```

### Decisões-Chave de Engenharia

- **Inferência Musical Determinística em CPU ([`/ml`](ml/) & [`/worker`](worker/)):** arquitetura **Conv2D Frontend + Dilated TCN** (`358.979` parâmetros, `1,49 MB` em [`resonantia_tcn_v1.pt`](worker/models/resonantia_tcn_v1.pt), campo receptivo de `23,84 s`) sobre espectrograma Log-Mel (`80` bandas, `22,05 kHz`), produzindo `beat_prob(t)`, `downbeat_prob(t)`, `onset_prob(t)`, bandas `bass/mid/high` e seções musicais (`CALM`, `BUILDUP`, `DROP`, `COOLDOWN`) com seed derivada do `SHA-256` da música.
- **Back-End Orientado a Contenção & Integridade ([`/api`](api/)):** Java 21 + Spring Boot 3 com `record` DTOs, erros padronizados **RFC 7807 (`ProblemDetail`)**, deduplicação **SHA-256**, sanitização **CDR** antes da persistência, proteção HMAC de partituras em revisão (`ChartAccessTokenService`), queries indexadas sem N+1 (Flyway `V1`–`V4`) e Rate Limiting distribuído no Redis.
- **Arena Procedural em Godot 4.7.2 ([`/game`](game/)):** renderer `GL Compatibility` (WebGL2 Single-Thread, `resonantia.pck` com `~1,10 MB`), shaders `CanvasItem` de vitral e god-rays, ponte bidirecional `WebBridge` v2.2 sincronizada a `AudioContext.currentTime` (~25 Hz) e julgamento rítmico (`PERFECT ±45 ms`, `GREAT ±90 ms`, `OFF-BEAT`) contra 3 entidades: **Shard** (melee), **Prisma** (ranged) e **Serafim da Rosácea** (Boss nos `DROP`s).

---

## Métricas Reais de Engenharia (PyTorch CPU + k6)

> **Garantia de integridade:** 100% dos números abaixo foram medidos em execuções reais reproduzíveis e consolidados em [`web/assets/benchmarks/benchmarks.v1.json`](web/assets/benchmarks/benchmarks.v1.json) e [`loadtests/results/BENCHMARK_REPORT.md`](loadtests/results/BENCHMARK_REPORT.md).

### 1. Rede Neural `ResonantiaTCN v1` (Avaliação & Latência em CPU)

| Métrica / Dataset | Resultado Real |
| :--- | :--- |
| **Tamanho do modelo / Parâmetros** | `1,4943 MB` · `358.979` parâmetros · campo receptivo `23,84 s` |
| **Macro-F1 Global (`±70 ms`)** | Beat: **`0,9078`** · Downbeat: **`0,7369`** · Onset: **`0,9990`** |
| **Por dataset (Beat F1 / MAE)** | **Ballroom (69):** `0,9159` (`9,77 ms`) · **GTZAN (101):** `0,8206` (`12,62 ms`) · **Sintético (21):** `0,9869` (`1,95 ms`) |
| **Latência CPU p/ música de 3 min (1T / 2T / 4T)** | `1.071,1 ms` (`168× realtime`) → `662,9 ms` (`272×`) → **`472,1 ms` (`381× realtime`, `2,27×` speedup)** |

### 2. Escalabilidade Horizontal (`k6` — `1 vs 2 vs 4 Workers` · 12× MP3 de 120s)

| Workers | Concluídos | Wall-Clock | Throughput | Speedup vs 1W | Job E2E `p50 / p95` | Distribuição Exata | `XPENDING / DLQ` |
| :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **1** | `12/12` | `9,87 s` | `72,95 faixas/min` | `1,00×` | `4.900,5 / 8.277,7 ms` | `12` | `0 / 0` |
| **2** | `12/12` | `5,95 s` | `121,01 faixas/min` | **`1,66×`** | `2.899,0 / 4.722,3 ms` | `6 + 6` | `0 / 0` |
| **4** | `12/12` | `4,70 s` | `153,19 faixas/min` | **`2,10×`** | `2.506,0 / 3.519,0 ms` | `3 + 3 + 3 + 3` | `0 / 0` |

### 3. Deduplicação `SHA-256` & Stress de Rankings (`Redis ZSET` + Rate Limit `429`)

| Cenário (`grafana/k6` via proxy Nginx `http://web:80/api`) | Meta | Resultado Real Medido |
| :--- | :---: | :--- |
| **`dedup-cache.js` (`200 VUs` · `6.088` uploads repetidos)** | `p95 < 25 ms` | **`p95 = 6,33 ms`** (`p50 = 2,67 ms`, `máx = 18,03 ms`), **`100% cacheHit`**, **`0`** jobs duplicados |
| **`dedup-cache.js` (`100 VUs` · `GET /chart`)** | `p95 < 20 ms` | **`p95 = 3,02 ms`** (`p50 = 1,46 ms`), **`100% X-Cache: HIT`**, `0%` erro |
| **`leaderboard-stress.js` (`300 VUs` · `37.873` reqs · `1.343,1 req/s`)** | `p95 < 50 ms` + `429` | **`GET /leaderboard p95 = 4,52 ms`** (`100% HIT`), **`30× 201 Created`** + **`45× 429 Too Many Requests`** (`Retry-After`), `0` erros inesperados |

---

## Capturas da Aplicação

| Setlist Oficial (5 Faixas CC0 + Placar) | Envio de Música (Arquivo Local / TikTok + SSE) | Painel Interativo `Desempenho` (k6 + PyTorch) |
| :---: | :---: | :---: |
| ![Setlist Oficial](docs/design-refs/screenshots/02-setlist-catalog.png) | ![Nova Música e SSE](docs/design-refs/screenshots/03-upload-sse-flow.png) | ![Painel Desempenho](docs/design-refs/screenshots/04-benchmarks-panel.png) |

---

## Estrutura do Monorepo

| Diretório | Responsabilidade | Stack Principal |
| :--- | :--- | :--- |
| [`/api`](api/) | API REST, ingestão/CDR de áudio, dedup SHA-256, SSE, Rate Limit & `ZSET`, moderação Admin, Flyway | Java 21, Spring Boot 3, Maven |
| [`/worker`](worker/) | Pool horizontal (`--scale worker=N`), consumer groups Redis Streams, inferência TCN CPU, extrator TikTok isolado | Python 3.12, PyTorch, torchaudio, yt-dlp, ffmpeg |
| [`/ml`](ml/) | Preparação de datasets, arquitetura TCN, treino, relatório F1-score e latência CPU | Python 3.12, PyTorch, torchaudio |
| [`/game`](game/) | Arena rítmica procedural, shaders Vitral Gótico, WebBridge v2.2 e testes headless | Godot 4.7.2 (`GL Compatibility`), GDScript tipado |
| [`/web`](web/) | Web Shell minimalista, engine Web Audio, modais acessíveis, aba `Desempenho`, modo demo estático e Nginx proxy | HTML5, CSS3, ES6+, Nginx 1.27 |
| [`/loadtests`](loadtests/) | Gerador determinístico de fixtures, scripts k6, runner Docker e agregador de métricas | k6 (`grafana/k6`), PowerShell, Python |
| [`/docs`](docs/) | Blueprint, JSON Schema Draft 2020-12, sprints, documentos legais e material de portfólio | Markdown, JSON Schema |

---

## Como Executar Localmente (Full Stack Docker)

### Pré-requisitos
- **Docker Desktop / Docker Engine** com Docker Compose v2
- *(Opcional, apenas para re-exportar o jogo)* **Godot `4.7.2-stable`** com templates Web instalados (`export_web.ps1`)
- *(Opcional, apenas para rodar testes JS fora do Docker)* **Node.js 22+**

### Subindo toda a arquitetura (`4` workers PyTorch em paralelo)

1. Crie seu arquivo de ambiente a partir do modelo:
   ```powershell
   Copy-Item .env.example .env
   ```
   Ajuste `ADMIN_PASSWORD` e `CHART_ACCESS_SECRET` no `.env` para uso local seguro.

2. Caso `web/game-export/resonantia.wasm` ainda não exista localmente (arquivos de export Web da Godot ficam no `.gitignore`), exporte o bundle Single-Thread com:
   ```powershell
   .\game\export_web.ps1 -Mode release
   ```

3. Suba todos os serviços com 4 workers PyTorch:
   ```powershell
   docker compose up -d --build --scale worker=4
   ```

4. Acesse no navegador: **`http://localhost:3000/`**
   - Para testar o fallback **`Modo Local` (Site Estático)**: execute `docker compose stop api` e recarregue `http://localhost:3000/`.
   - Para reproduzir os benchmarks k6 completos: execute `.\loadtests\run_benchmarks.ps1`.

---

## Testes Automatizados das 7 Camadas

| Camada | Comando Reproduzível |
| :--- | :--- |
| **API Java 21 (`api`)** | `.\api\mvnw.cmd -f api\pom.xml -B test` |
| **Worker Python (`worker`)** | `docker run --rm resonantia-worker:test pytest -q` |
| **ML PyTorch (`ml`)** | `docker run --rm -v "${PWD}:/repo" -w /repo/ml resonantia-ml:test pytest -q` |
| **Contrato `EncounterChart JSON v1` & Agregador** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-worker:test pytest -q -p no:cacheprovider /repo/docs/contracts/test_encounter_chart_contract.py /repo/loadtests/tests/test_aggregate_benchmarks.py` |
| **Godot 4.7.2 Headless (`game`)** | `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` e `res://tests/run_all_tests.gd` |
| **Web Shell ES6 (`web`)** | `node --test web/tests/*.test.mjs` *(ou via Docker `node:22-alpine`)* |

---

## Licenças, Créditos Musicais & Compliance

- **Faixas musicais oficiais do catálogo público:** 5 obras sob licença **CC0 1.0 Universal (Public Domain)** documentadas com autor, origem e `SHA-256` em [`web/assets/demos/CREDITS.md`](web/assets/demos/CREDITS.md).
- **Componentes de terceiros e código aberto:** listados em [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md).
- **Política de direitos autorais, remoção (DMCA/Marco Civil) e riscos jurídicos:** [`docs/legal/COPYRIGHT_AND_LEGAL_RISKS.md`](docs/legal/COPYRIGHT_AND_LEGAL_RISKS.md) e [`docs/legal/DMCA_AND_TAKEDOWN.md`](docs/legal/DMCA_AND_TAKEDOWN.md).
