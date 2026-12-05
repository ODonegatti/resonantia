# Sprint 3 — Audio-to-Encounter & Worker Escalável (Semana 3)

> **Meta da Sprint:** Transformar o esqueleto de `/worker` no motor completo **Audio-to-Encounter** do **RESONANTIA**: decodificar arquivos reais (`MP3/WAV/OGG`) com validação estrita de `SHA-256`, executar a `ResonantiaTCN` TorchScript (`worker/models/resonantia_tcn_v1.pt`, `TORCH_NUM_THREADS=2`) combinada com extração espectral determinística (`BASS/MID/HIGH` + fluxo espectral), sintetizar `EncounterChart JSON v1` 100% determinístico e validado em runtime, persistir em **PostgreSQL 16 (Flyway V1 + `psycopg` v3)** e **Redis 7 (cache `SHA-256` + Pub/Sub pronto para SSE)**, e operar horizontalmente (`--scale worker=4`) com recuperação de órfãos (`XPENDING`/`XAUTOCLAIM`) e Dead-Letter Queue (`resonantia:tracks:dlq`).  
> **Orçamento estimado:** 14h 30m (8 cards de 1h30–2h30 · dentro da janela de 12–15h do Blueprint)  
> **Branch ativa:** `sprint/03-audio-encounter` (criada a partir da `main` pós-Sprint 2)  
> **Status da Sprint 3:** **CONCLUÍDA (8/8 cards · Todas as validações multi-worker e testes aprovados)** — pronta para revisão da PR `sprint/03-audio-encounter` → `main`.

---

## Decisões Arquiteturais Definidas no Planejamento (`/plan`)

1. **Persistência Contract-First (`PostgreSQL 16` + `Flyway V1` + `Redis 7`):**
   - Antecipar a migration oficial `api/src/main/resources/db/migration/V1__initial_schema.sql` (gerenciada pelo Flyway em `/api`) criando as **4 tabelas oficiais do Blueprint** (`tracks`, `analysis_jobs`, `beatmaps` com `JSONB` e `runs` com índice composto `(track_sha256, score DESC, created_at ASC)`).
   - No `/worker`, persistir diretamente no PostgreSQL via **`psycopg` v3** (transições atômicas de `analysis_jobs` e upsert idempotente em `beatmaps`) e gravar em paralelo no Redis: cache **`resonantia:chart:{sha256}`** (TTL configurável, preparando o cache hit `< 20ms p95` do k6) e eventos **`HSET resonantia:job:{job_id}`** + **`PUBLISH resonantia:jobs:{job_id}:events`** (prontos para o endpoint SSE da Sprint 4 sem polling pesado no banco).
2. **Transporte Escalável de Áudio (`uploads_data:/data/uploads`):**
   - Montar volume Docker nomeado `uploads_data:/data/uploads` no `docker-compose.yml` como `rw` na `api` e **`:ro` (somente leitura)** nos containers `worker` (`--scale worker=4`).
   - A mensagem no Redis Stream trafega `audio_path` relativo a `AUDIO_STORAGE_DIR`; o worker resolve o caminho com bloqueio estrito contra *path traversal* e recalcula o `SHA-256` em streaming para validar integridade antes da inferência.
3. **Motor Musical Híbrido (TCN TorchScript + DSP Espectral Determinístico):**
   - Decodificação determinística (`libsndfile1` + `ffmpeg` no `worker/Dockerfile`, pipeline `soundfile → torchaudio → ffmpeg`) para `22.05 kHz` mono normalizado (`target_rms=0.10`, `max_peak=0.99`), preservando paridade numérica exata com `ml/src/data/audio_features.py` sem importar código de `/ml`.
   - Inferência CPU com `LoadedTCNModel` (`resonantia_tcn_v1.pt` carregado uma única vez no boot, `TORCH_NUM_THREADS=2`, `torch.inference_mode()`) + peak-picking adaptativo lendo `postprocess_config` diretamente do sidecar `resonantia_tcn_v1.meta.json` (`beat=0.46`, `downbeat=0.58`, `onset=0.60`).
   - Extração determinística das 3 bandas do vitral sobre os 80 bins Mel (`BASS` ~20–250 Hz, `MID` ~250–2500 Hz, `HIGH` ~2500–11025 Hz) normalizadas por percentil (`p5`–`p95`) em `[0, 1]`, fusão híbrida **`0.65 * onset_prob + 0.35 * norm_spectral_flux`** (conforme diretriz #2 do fechamento da Sprint 2) para disparos responsivos em músicas reais, estimação robusta de `bpm`/`time_signature` (`3/4` ou `4/4`) e segmentação contínua `[0.0, duration_sec]` em `CALM`, `BUILDUP`, `DROP` e `COOLDOWN`.
4. **Coreografia Determinística & Conformidade Estrita (`EncounterChart JSON v1`):**
   - Síntese guiada por PRNG local isolado `random.Random(seed_from_sha256(sha256))`, respeitando o hard cap das **3 entidades do MVP** (`SHARD`, `PRISMA`, `SERAPH_ROSACEA`), todas as invariantes temporais (`time_sec - telegraph_sec >= 0.0`, continuidade exata de `sections`, ordenação por `time_sec`, fallback mínimo para áudios sem percussão) e validação embutida contra `docs/contracts/encounter-chart.v1.schema.json` (JSON Schema Draft 2020-12).
5. **Confiabilidade em Fila Horizontal (`PEL` + `XAUTOCLAIM` + `DLQ`):**
   - Classificação explícita entre `PermanentJobError` (payload inválido, *path traversal*, `SHA-256` divergente, áudio corrompido/duração fora de `[1s, 3600s]`, violação de schema) e `TransientJobError` (falha temporária de PG/Redis/I/O ou crash de container).
   - `PermanentJobError` publica imediatamente na DLQ (`resonantia:tracks:dlq`), marca `FAILED` no PostgreSQL/Redis e executa `XACK` no stream principal.
   - `TransientJobError` / worker morto permanece no PEL e é reivindicado por qualquer worker saudável via `XAUTOCLAIM` (`WORKER_CLAIM_MIN_IDLE_MS`) inspecionando `XPENDING` (`times_delivered`); ao atingir `WORKER_MAX_RETRIES=3`, move para `resonantia:tracks:dlq`, marca `FAILED` e confirma com `XACK` para nunca travar a fila.

---

## Contratos de Fronteira (Sprint 3 ↔ Sprint 4)

### 1. Schema SQL Oficial (`V1__initial_schema.sql`)

| Tabela | Chave Primária | Colunas & Índices Essenciais | Consumidores |
| :--- | :--- | :--- | :--- |
| `tracks` | `sha256 CHAR(64)` | `title`, `artist`, `original_filename`, `content_type`, `size_bytes`, `duration_sec`, `sample_rate_hz`, `storage_path`, `created_at` | `/api` (insert/dedup) · `/worker` (atualiza `duration_sec`/`sample_rate_hz` se necessário) |
| `analysis_jobs` | `id UUID` | `track_sha256 FK`, `status` (`QUEUED`, `PROCESSING`, `COMPLETED`, `FAILED`), `attempt_count`, `worker_id`, `stream_message_id`, `error_code`, `error_message`, `processing_ms`, `created_at`, `started_at`, `finished_at` + índice `(track_sha256, status)` | `/api` (cria `QUEUED` + SSE) · `/worker` (atualiza ciclo de vida) |
| `beatmaps` | `track_sha256 CHAR(64) FK` | `schema_version`, `model_version`, `model_sha256`, `seed BIGINT`, `bpm NUMERIC(6,2)`, `chart_json JSONB NOT NULL`, `generated_at` | `/worker` (upsert idempotente) · `/api` (`GET /chart`) |
| `runs` | `id UUID` | `track_sha256 FK`, `player_tag VARCHAR(32)`, `score INT`, `accuracy NUMERIC(5,2)`, `max_combo INT`, `perfect_count`, `great_count`, `off_beat_count`, `telemetry_json JSONB`, `created_at` + índice composto `(track_sha256, score DESC, created_at ASC)` | `/api` (Sprint 4 — leaderboard zero N+1) |

### 2. Chaves e Payloads Redis (`resonantia:*`)

| Primitiva | Chave / Canal | Contrato de Dados |
| :--- | :--- | :--- |
| **Stream principal** | `resonantia:tracks:stream` | Entrada (`XADD`): `job_id`, `sha256`, `audio_path` (relativo a `/data/uploads`), `title`, `artist`. Consumer Group: `audio-workers`. |
| **Dead-Letter Queue** | `resonantia:tracks:dlq` | Saída (`XADD`): campos originais + `original_stream_id`, `error_type` (`PERMANENT` \| `MAX_RETRIES_EXCEEDED`), `error_code`, `error_message`, `delivery_count`, `worker_id`, `failed_at`. |
| **Cache-Aside Chart** | `resonantia:chart:{sha256}` | `STRING` com JSON compacto validado de `EncounterChart JSON v1` (`EX = WORKER_CHART_CACHE_TTL_SEC`, default `86400`). |
| **Snapshot & Eventos SSE** | `resonantia:job:{job_id}` (Hash) · `resonantia:jobs:{job_id}:events` (Pub/Sub) | JSON estruturado: `job_id`, `sha256`, `status` (`PROCESSING` \| `COMPLETED` \| `FAILED`), `worker_id`, `attempt`, `processing_ms`, `error_code`, `updated_at`. |

### 3. Mapeamento Musical → Coreografia Determinística (`EncounterChart JSON v1`)

| Seção / Sinal | Entidades & Eventos Gerados | Regras de Telemetria & Invariantes |
| :--- | :--- | :--- |
| **`CALM`** | `ARENA_PULSE` (`enemy_type: null`) em downbeats + spawns espaçados de `SHARD` (`BASS`) | `radius_norm ∈ [0.80, 0.92]`, `telegraph_sec = min(beat_period, time_sec)` |
| **`BUILDUP`** | Alternância `SHARD` (`BASS`) + `PRISMA` (`MID`/`HIGH`) com `SPAWN_ENEMY` e `ENEMY_ATTACK` nos `onsets` fortes | Densidade progressiva acompanhando intensidade da seção; ângulos distribuídos via `rng(seed)` em `[0.0, 360.0)` |
| **`DROP`** | `BOSS_PHASE` (`enemy_type: "SERAPH_ROSACEA"`) na abertura + `ENEMY_ATTACK` radial do Boss nos beats fortes + escolta controlada (`SHARD`/`PRISMA`) | `telegraph_sec = min(2 * beat_period, time_sec)` na abertura do Boss; hard cap estrito de 3 entidades |
| **`COOLDOWN`** | `ARENA_PULSE` + spawns/ataques leves permitindo respiro e recuperação de combo | `sections[]` contínuas de `0.0` até `duration_sec`; eventos estritamente ordenados por `(time_sec, id)` |

---

## Backlog da Sprint 3

- **Card #1:** `[Infra/API] #01 - Migration Flyway V1 (Schema Oficial PostgreSQL) e Volume Compartilhado de Uploads` — **[CONCLUÍDO]**
  - *Critérios:* Adicionar `flyway-core` e `flyway-database-postgresql` em `api/pom.xml`, criar `api/src/main/resources/db/migration/V1__initial_schema.sql` com as 4 tabelas oficiais (`tracks`, `analysis_jobs`, `beatmaps` `JSONB`, `runs` + índices compostos e constraints `CHECK`), configurar Flyway em `api/src/main/resources/application.yml` mantendo os testes JUnit 5 isolados passando, adicionar volume `uploads_data:/data/uploads` (`rw` em `api`, `:ro` em `worker`) e envs de PostgreSQL/storage/DLQ no `docker-compose.yml` e `.env.example`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test` + verificação da migration aplicando sem erros no PostgreSQL 16 via Docker Compose.
  - *Estimativa:* 1h 30m

- **Card #2:** `[Worker/Audio] #02 - Decodificação Real MP3/WAV/OGG, Guardrails SHA-256 e Extrator Espectral (Bass/Mid/High)` — **[CONCLUÍDO]**
  - *Critérios:* Atualizar `worker/Dockerfile` (`libsndfile1`, `ffmpeg`) e `worker/requirements.txt` (`soundfile`, `scipy`, `jsonschema`, `psycopg[binary]`); implementar `worker/src/resonantia_worker/audio/decoder.py` (confinamento estrito de `audio_path` em `AUDIO_STORAGE_DIR`, validação `SHA-256` em streaming, checagem de duração `[1s, 3600s]`, decodificação `soundfile → torchaudio → ffmpeg` para `22.05 kHz` mono normalizado + Log-Mel `80` bandas em paridade numérica exata com `/ml`) e `worker/src/resonantia_worker/audio/spectral.py` (extração determinística de energia normalizada `[0, 1]` nas bandas `BASS`/`MID`/`HIGH` por frame + fluxo espectral positivo por banda) + suíte `pytest` cobrindo `WAV/MP3/OGG`, áudio corrompido, silêncio e *path traversal*.
  - *Validação:* `docker build --target test -t resonantia-worker:test ./worker` + `docker run --rm resonantia-worker:test pytest -v` (`41/41 PASS`) + paridade exata `/worker` vs `/ml` (`max_abs_diff = 0.0`) + contrato (`9/9 PASS`).
  - *Estimativa:* 2h

- **Card #3:** `[Worker/Audio] #03 - Pós-Processamento Musical: Peak-Picking TCN, Fusão Híbrida de Onsets, BPM/Compasso e Seções` — **[CONCLUÍDO]**
  - *Critérios:* Implementar `worker/src/resonantia_worker/audio/postprocess.py` (peak-picking adaptativo autocontido carregando `postprocess_config` do `resonantia_tcn_v1.meta.json`, fusão híbrida `0.65 * onset_prob + 0.35 * norm_spectral_flux` e classificação de `band` por pico) e `worker/src/resonantia_worker/audio/structure.py` (estimativa robusta de `bpm ∈ [30, 300]` e `time_signature` `3/4` ou `4/4`, indexação `bar`/`beat_in_bar` com fallback determinístico para áudio sem percussão, amostragem de `energy.{bass,mid,high}` em cada beat e segmentação contínua `[0.0, duration_sec]` em `CALM/BUILDUP/DROP/COOLDOWN`) + testes `pytest` sobre sinais sintéticos controlados e inferência real da TCN.
  - *Validação:* `docker build --target test -t resonantia-worker:test ./worker` + `docker run --rm resonantia-worker:test pytest -v` (`53/53 PASS`) + paridade exata de peak-picking `/worker` vs `/ml` (`max_diff = 0.0`) + contrato (`9/9 PASS`).
  - *Estimativa:* 2h

- **Card #4:** `[Worker/Chart] #04 - Sintetizador Determinístico de EncounterChart JSON v1 e Validador de Contrato` — **[CONCLUÍDO]**
  - *Critérios:* Implementar `worker/src/resonantia_worker/chart/generator.py` (coreografia determinística semeada por `seed_from_sha256(sha256)` gerando `ARENA_PULSE`, `SPAWN_ENEMY`, `ENEMY_ATTACK` e `BOSS_PHASE` apenas para `SHARD`, `PRISMA` e `SERAPH_ROSACEA`, com `telegraph_sec <= time_sec`, controle de densidade por seção e `generated_at` injetável para testes determinísticos) e `worker/src/resonantia_worker/chart/validator.py` (validação contra `encounter-chart.v1.schema.json` Draft 2020-12 + invariantes temporais/musicais); empacotar schema acessível no container do worker e provar via `pytest` determinismo bit-a-bit (mesmo áudio → mesmo JSON canônico) e conformidade na suíte `docs/contracts/test_encounter_chart_contract.py`.
  - *Validação:* `docker build --target test -t resonantia-worker:test ./worker` + `docker run --rm resonantia-worker:test pytest -v` (`57/57 PASS`) + `docs/contracts/test_encounter_chart_contract.py` (`11/11 PASS`) + schema validado no stage `runtime`.
  - *Estimativa:* 2h 30m

- **Card #5:** `[Worker/Store] #05 - Persistência PostgreSQL (psycopg v3), Cache SHA-256 e Eventos Pub/Sub no Redis` — **[CONCLUÍDO]**
  - *Critérios:* Expandir `worker/src/resonantia_worker/config.py` com env vars de PostgreSQL, `AUDIO_STORAGE_DIR`, `WORKER_CHART_CACHE_TTL_SEC` e `WORKER_CLAIM_MIN_IDLE_MS`; implementar `worker/src/resonantia_worker/storage/postgres_repo.py` (transições `PROCESSING` / `COMPLETED` / `FAILED` em `analysis_jobs` com `worker_id`, `attempt_count`, `processing_ms`, `error_code`, `error_message` e upsert idempotente em `beatmaps` JSONB) e `worker/src/resonantia_worker/storage/redis_store.py` (cache `resonantia:chart:{sha256}` com TTL + snapshot hash `resonantia:job:{job_id}` + `PUBLISH resonantia:jobs:{job_id}:events`) + testes `pytest` validando idempotência e contratos de escrita.
  - *Validação:* `docker build --target test -t resonantia-worker:test ./worker` + `docker run --rm resonantia-worker:test pytest -v` (`63/63 PASS`).
  - *Estimativa:* 1h 30m

- **Card #6:** `[Worker/Queue] #06 - Resiliência em Redis Streams: Classificação de Erros, Reclaim (XAUTOCLAIM) e Dead-Letter Queue` — **[CONCLUÍDO]**
  - *Critérios:* Criar hierarquia `PermanentJobError` vs `TransientJobError` em `worker/src/resonantia_worker/errors.py`; evoluir `worker/src/resonantia_worker/queue/stream_consumer.py` e criar `worker/src/resonantia_worker/queue/dlq.py` implementando varredura periódica do PEL via `XAUTOCLAIM`, consulta de `delivery_count` (`XPENDING`), envio estruturado para `resonantia:tracks:dlq` em erro permanente ou ao atingir `WORKER_MAX_RETRIES=3`, callback de falha (`FAILED` no PG/Redis) e `XACK` garantido após roteamento à DLQ + testes `pytest` simulando crash de worker, retry com recuperação na 2ª tentativa, estouro de 3 tentativas e *poison pill* permanente.
  - *Validação:* `docker build --target test -t resonantia-worker:test ./worker` + `docker run --rm resonantia-worker:test pytest -v` (`68/68 PASS`).
  - *Estimativa:* 2h

- **Card #7:** `[Worker/Pipeline] #07 - Orquestração End-to-End do Worker e CLI Offline para Pré-Geração de Demos` — **[CONCLUÍDO]**
  - *Critérios:* Implementar `worker/src/resonantia_worker/pipeline.py` ligando `decoder → LoadedTCNModel → spectral → postprocess/structure → generator/validator → postgres_repo + redis_store` com logs estruturados (`worker_id`, `job_id`, `sha256`, tempos por etapa); atualizar `worker/src/resonantia_worker/main.py` carregando `resonantia_tcn_v1.pt` uma única vez no startup antes de tocar `/tmp/worker.ready` e substituindo `handle_skeleton_job`; adicionar subcomando CLI `python -m resonantia_worker generate-chart <input> --output <out.chart.json>` para gerar charts offline (base das demos CC0 da Sprint 7) + testes `pytest` E2E do pipeline e da CLI.
  - *Validação:* `docker build --target test -t resonantia-worker:test ./worker` + `docker run --rm resonantia-worker:test pytest -v` (`70/70 PASS`) + entrypoint `resonantia-worker:runtime` validado.
  - *Estimativa:* 1h 30m

- **Card #8:** `[Review] #08 - Validação Integrada Multi-Worker (--scale worker=4) no Docker Compose e Fechamento da Sprint 3` — **[CONCLUÍDO]**
  - *Critérios:* Subir `docker compose up -d --build --scale worker=4` verificando todos os serviços `healthy` e a migration Flyway V1 aplicada; executar validação real em lote com áudios `WAV/MP3/OGG` + 1 *poison pill* corrompido no `resonantia:tracks:stream`, comprovando distribuição entre múltiplos `worker_id`, charts válidos em `beatmaps` (`JSONB`) e `resonantia:chart:{sha256}`, eventos de status e envio da falha à `resonantia:tracks:dlq`; rodar 100% das suítes do monorepo (`worker`, `docs/contracts`, `api`, `ml`, `game`), registrar métricas/evidências reais de fechamento em `docs/sprints/sprint-03.md` e abrir PR `sprint/03-audio-encounter` → `main`.
  - *Validação:* `8/8` containers `(healthy)`, lote de `9` jobs (`8` `WAV/MP3/OGG` `COMPLETED` distribuídos entre `4` `worker_id`s em `530,95 ms` + `1` *poison pill* em `resonantia:tracks:dlq`) e **189/189** testes do monorepo aprovados sem *skips*.
  - *Estimativa:* 1h 30m

---

## Definition of Done & Conferência da Sprint 3

Antes de abrir a PR `sprint/03-audio-encounter` → `main`, todas as verificações abaixo deverão ser executadas com sucesso e registradas no fechamento desta sprint:

| Camada / Verificação | Comando Reproduzível | Critério de Aprovação |
| :--- | :--- | :--- |
| **API Java 21 / Spring Boot 3 + Flyway (`api`)** | `.\api\mvnw.cmd -f api\pom.xml -B test` | 100% PASS (JUnit 5) + migration `V1__initial_schema.sql` aplicada no PostgreSQL 16 |
| **Worker Python 3.12 / PyTorch CPU (`worker`)** | `docker build --target test -t resonantia-worker:test ./worker` + `docker run --rm resonantia-worker:test pytest -v` | 100% PASS (decoder, spectral, postprocess, generator, storage, queue/DLQ, pipeline, CLI) |
| **Contrato `EncounterChart JSON v1` (`docs/contracts`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-worker:test pytest -v /repo/docs/contracts/test_encounter_chart_contract.py` | 100% PASS (Draft 2020-12 + invariantes em charts reais gerados pela TCN) |
| **ML PyTorch (`ml`) & Godot 4 Headless (`game`)** | `pytest` em `ml` + `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` | Zero regressões nas camadas anteriores |
| **Pool Horizontal Real (`--scale worker=4`)** | `docker compose up -d --build --scale worker=4` + lote de jobs reais + *poison pill* | Distribuição comprovada entre workers, `beatmaps` JSONB populado, cache Redis ativo e DLQ validada |

---

## Fechamento da Sprint 3 — Evidências Reais & Conferência do Monorepo

- **Data do fechamento:** 2026-12-05

### 1. Validação Integrada Multi-Worker (`docker compose up -d --build --scale worker=4`)
- **Containers saudáveis (`8/8`):** `postgres:16-alpine`, `redis:7-alpine`, `api`, `web` e 4 réplicas `worker` (`worker-1` a `worker-4`) todos em estado `(healthy)`.
- **Flyway V1 no PostgreSQL 16:** `installed_rank=1`, `version=1`, `description="initial schema"`, `success=t` criando `tracks`, `analysis_jobs`, `beatmaps`, `runs` e `flyway_schema_history`; `GET /api/health` retornando `UP` (`postgres: UP`, `redis: PONG`).
- **Lote real em rajada (`9` jobs = `3 WAV` + `3 MP3` + `2 OGG` de `10 s` + `1` *poison pill* corrompido):**
  - **Tempo total de parede do lote (`9` jobs):** **`530,95 ms`** (`mean_processing_ms = 148,62 ms` por faixa).
  - **Distribuição horizontal real entre os `4` workers:** `worker-b56a6e9f3ecb` (`3`), `worker-00560262f312` (`2`), `worker-899e0711c4f3` (`2`), `worker-d4fa76aa736f` (`2`).
  - **Persistência & Contrato:** `8/8` faixas válidas persistidas em `beatmaps` (`JSONB`) e cacheadas em `resonantia:chart:{sha256}`, todas validadas contra `encounter-chart.v1.schema.json`.
  - **Eventos SSE & DLQ:** `18/18` eventos capturados em `resonantia:jobs:*:events` (`PROCESSING` + `COMPLETED`/`FAILED`); o *poison pill* foi marcado `FAILED`, roteado para `resonantia:tracks:dlq` (`error_type=PERMANENT`, `error_code=AUDIO_DECODE_FAILED`, `delivery_count=1`) e `XPENDING` encerrou em **`0`** pendentes.

### 2. Conferência Final das Suítes do Monorepo (**189/189** Testes Passando)

| Camada / Verificação | Comando Executado | Resultado |
| :--- | :--- | :---: |
| **Worker Python 3.12 / PyTorch CPU (`worker`)** | `docker run --rm resonantia-worker:test pytest -v` | **70/70 PASS** (`5,84 s`) |
| **Contrato `EncounterChart JSON v1` (`docs/contracts`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-worker:test pytest -v /repo/docs/contracts/test_encounter_chart_contract.py` | **11/11 PASS** (`2,12 s`) |
| **API Java 21 / Spring Boot 3 + Flyway (`api`)** | `.\api\mvnw.cmd -f api\pom.xml -B test` | **12/12 PASS** (`5,15 s`) |
| **ML Python 3.12 / PyTorch CPU (`ml`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-ml:test pytest -v` | **90/90 PASS** (`12,06 s`) |
| **Godot 4.7.2 Headless (`game`)** | `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` | **6/6 PASS** |

### 3. Fronteira Registrada para a Sprint 4 (Spring Boot API & Escala)
1. **Ingestão atômica na API Java (`/api`):** ao receber upload, gravar primeiro em arquivo temporário no volume `AUDIO_STORAGE_DIR` (`/data/uploads`) e promover atomicamente (`Files.move(..., ATOMIC_MOVE)`) *antes* de inserir `tracks` + `analysis_jobs (QUEUED)` e publicar `XADD resonantia:tracks:stream` (`job_id`, `sha256`, `audio_path`, `title`, `artist`), garantindo que o worker nunca encontre arquivo incompleto/ausente (`AudioFileNotFoundError` é classificada como `PermanentJobError`).
2. **SSE & Cache-Aside na API:** assinar `resonantia:jobs:{job_id}:events` + ler fallback em `resonantia:job:{job_id}` / `analysis_jobs`; servir `GET /api/tracks/{sha256}/chart` direto de `resonantia:chart:{sha256}` com fallback em `beatmaps.chart_json`.
