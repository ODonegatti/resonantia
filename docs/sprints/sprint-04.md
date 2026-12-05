# Sprint 4 — Spring Boot API & Escala (Semana 4)

> **Meta da Sprint:** Implementar o back-end REST e SSE completo em `/api` (**Java 21 + Spring Boot 3.5 + JDBC puro + Flyway + Redis 7 + PostgreSQL 16**): ingestão atômica de áudio (`POST /api/tracks`) com validação binária e deduplicação **SHA-256** em 3 níveis (`cache hit < 25 ms p95`), publicação em **Redis Streams** (`resonantia:tracks:stream`), streaming reativo **SSE** via Redis Pub/Sub (`GET /api/jobs/{jobId}/stream`), entrega Cache-Aside de `EncounterChart JSON v1` (`GET /api/tracks/{sha256}/chart`), rankings paginados **zero N+1** com dual-write **PostgreSQL + Redis `ZSET`** (`POST /runs` & `GET /leaderboard`), e **Rate Limiter distribuído** via Lua Script (`429 Too Many Requests` + RFC 7807 `ProblemDetail`) — tudo atrás do proxy Nginx configurado e validado contra o pool `--scale worker=4`.  
> **Orçamento estimado:** 15h 00m (8 cards de 1h30–2h30 · dentro da janela de 14–16h do Blueprint)  
> **Branch ativa:** `sprint/04-spring-api-scale` (criada a partir da `main` pós-Sprint 3)  
> **Status da Sprint 4:** **EM ANDAMENTO (0/8 cards · Ambiente, Branch, Configs Spring/Docker/Nginx configurados)**

---

## Configuração Base Aplicada no Setup da Sprint 4

Antes do Card #1, toda a infraestrutura de configuração e contratos de runtime da Sprint 4 foi preparada na branch `sprint/04-spring-api-scale`:
- **Governança & Branching:** `main` atualizada com a PR #3 (`032c37b`), branch `sprint/04-spring-api-scale` criada a partir da `main` e [`AGENTS.md`](../../AGENTS.md) apontando para `docs/sprints/sprint-04.md`.
- **Variáveis de Ambiente & Compose:** [`.env.example`](../../.env.example), `.env` local e [`docker-compose.yml`](../../docker-compose.yml) atualizados com `MAX_UPLOAD_SIZE_MB`, `MAX_UPLOAD_REQUEST_MB`, `REDIS_STREAM_KEY`, `REDIS_CONSUMER_GROUP`, `REDIS_DLQ_KEY`, `CHART_CACHE_TTL_SEC`, `JOB_SNAPSHOT_TTL_SEC`, `LEADERBOARD_CACHE_TTL_SEC`, `SSE_TIMEOUT_MS`, `SSE_HEARTBEAT_MS`, `RATE_LIMIT_ENABLED`, `RATE_LIMIT_UPLOADS_PER_MIN`, `RATE_LIMIT_RUNS_PER_MIN`, `RATE_LIMIT_WINDOW_SEC` e `RATE_LIMIT_TRUST_FORWARDED_FOR`.
- **Proxy Nginx (`/web/nginx.conf`):** limite `client_max_body_size 25m` em `/api/`, timeouts adequados para uploads (`30s` preservando `proxy_connect_timeout 2s` para fallback `STATIC DEMO`) e location dedicado para SSE (`^/api/jobs/[^/]+/stream$`) com `proxy_buffering off`, `proxy_cache off` e `proxy_read_timeout 310s`.
- **Spring Boot Configuration (`/api`):** [`application.yml`](../../api/src/main/resources/application.yml) com limites `spring.servlet.multipart` e `spring.mvc.async.request-timeout`, ligados à classe tipada [`ResonantiaProperties.java`](../../api/src/main/java/com/odonegatti/resonantia/config/ResonantiaProperties.java) (`@ConfigurationPropertiesScan` em [`ResonantiaApiApplication.java`](../../api/src/main/java/com/odonegatti/resonantia/ResonantiaApiApplication.java)) com validação JSR-380 e testes JUnit 5.

---

## Decisões Arquiteturais Definidas no Planejamento

1. **Persistência JDBC Direta (`JdbcClient` + Java 21 `record` + Flyway V2 — Zero ORM / Zero N+1):**
   - Manter `spring-boot-starter-jdbc` (`JdbcClient` + transações declarativas `@Transactional`) sem JPA/Hibernate, garantindo SQL explícito, colunas `JSONB` nativas (`::jsonb`), zero lazy-loading e zero consultas N+1.
   - Adicionar migration `V2__active_job_guard.sql` com o índice único parcial `uq_analysis_jobs_active_track ON analysis_jobs (track_sha256) WHERE status IN ('QUEUED', 'PROCESSING')`, eliminando *race conditions* quando múltiplos clientes enviam o mesmo áudio inédito em paralelo (`dedup-cache.js` com 200 VUs), sem bloquear reenvios caso um job anterior tenha terminado em `FAILED`.
2. **Ingestão Atômica em `/data/uploads` & Deduplicação `SHA-256` em 3 Níveis (`POST /api/tracks`):**
   - Validar presença do arquivo, extensão permitida (`mp3`, `wav`, `ogg`), tamanho máximo (`MAX_UPLOAD_SIZE_MB=20`) e assinatura binária (*magic bytes*: `RIFF....WAVE`, `ID3` ou frame sync MPEG `0xFF 0xE0+`, `OggS`), sanitizando `title` e `artist`.
   - Calcular `SHA-256` em streaming durante gravação em arquivo temporário dentro de `AUDIO_STORAGE_DIR/.tmp/` (mesmo filesystem do volume Docker `uploads_data`).
   - **Fast-path 1 (Redis Cache Hit):** se `resonantia:chart:{sha256}` existir no Redis, descartar o temporário e responder imediatamente **`200 OK`** (`deduplicated: true`, `cacheHit: true`, `status: "COMPLETED"`, `chartUrl`) — viabilizando `p95 < 25 ms` no k6.
   - **Fast-path 2 (PostgreSQL Beatmap ou Job Ativo):** se `beatmaps` existir no PostgreSQL, reaquecer `resonantia:chart:{sha256}` e retornar **`200 OK`**; se houver job `QUEUED`/`PROCESSING` (ou violação de `uq_analysis_jobs_active_track`), descartar o temporário e retornar **`202 Accepted`** apontando para o `jobId` e `streamUrl` já em andamento.
   - **Caminho Novo / Retry pós-`FAILED`:** promover atomicamente `Files.move(tempPath, targetPath, ATOMIC_MOVE, REPLACE_EXISTING)` para o caminho relativo `<sha256[0..1]>/<sha256>.<ext>` **antes** de inserir `tracks` (`ON CONFLICT (sha256) DO NOTHING`) + `analysis_jobs (QUEUED)` e publicar `XADD resonantia:tracks:stream` (`job_id`, `sha256`, `audio_path`, `title`, `artist`). Assim, os workers nunca recebem `AudioFileNotFoundError` por gravação incompleta.
3. **SSE Reativo Sem Polling em Banco (`GET /api/jobs/{jobId}/stream` + `GET /api/jobs/{jobId}`):**
   - Registrar a assinatura no canal Redis Pub/Sub `resonantia:jobs:{jobId}:events` via `RedisMessageListenerContainer` **antes** de consultar o snapshot (`HGETALL resonantia:job:{jobId}` com fallback em `analysis_jobs`), fechando qualquer janela de perda de evento entre `QUEUED → PROCESSING → COMPLETED/FAILED`.
   - Se o job já estiver terminal (`COMPLETED`/`FAILED`), emitir o evento imediatamente e fechar o `SseEmitter`; caso contrário, emitir o estado atual, manter heartbeats SSE periódicos (`SSE_HEARTBEAT_MS=15000`) e encerrar automaticamente ao receber `COMPLETED` ou `FAILED` (garantindo remoção do listener em `onCompletion`/`onTimeout`/`onError`).
   - Expor `GET /api/jobs/{jobId}` como consulta JSON síncrona para reconciliação, debug e scripts k6.
4. **Entrega Cache-Aside de Beatmaps (`GET /api/tracks/{sha256}/chart` + `GET /api/tracks/{sha256}`):**
   - `GET /api/tracks/{sha256}/chart` lê `resonantia:chart:{sha256}` diretamente como `String` JSON e devolve `200 OK` (`Content-Type: application/json`, `X-Cache: HIT`) sem parse/re-serialização em memória, mantendo latência `< 20 ms p95`.
   - Em miss, consulta `beatmaps.chart_json` no PostgreSQL, popula `resonantia:chart:{sha256}` (`EX = CHART_CACHE_TTL_SEC`) e devolve com `X-Cache: MISS`. Se a faixa tiver job `QUEUED`/`PROCESSING` sem beatmap pronto, responde `409 Conflict` (`ProblemDetail` com `jobId`, `status` e `streamUrl`); se inexistente, `404 Not Found`.
5. **Leaderboard Dual-Write + Paginação Zero N+1 (`POST /runs` & `GET /leaderboard`):**
   - Sem login/JWT (trava de escopo do MVP): jogador identificado por `player_tag` validado (`^[A-Za-z0-9_-]{2,32}$`).
   - `POST /api/tracks/{sha256}/runs` valida faixa/beatmap existente (`404` se ausente), persiste a partida em `runs` (PostgreSQL 16) e executa atualização atômica no Redis `ZSET` `resonantia:leaderboard:{sha256}` (`ZADD GT` preservando o maior `score` do `player_tag`) + hash `resonantia:leaderboard:{sha256}:meta` (JSON compacto por `player_tag` com `runId`, `accuracy`, `maxCombo`, `achievedAt`), retornando `201 Created` com `runId`, `rank` (1-based) e `personalBest`.
   - `GET /api/tracks/{sha256}/leaderboard?page=0&size=20` serve a página diretamente via `ZREVRANGE` + `ZCARD` + `HMGET` (`X-Cache: HIT`); em cache miss, reconstrói o `ZSET` com uma única query SQL indexada (`DISTINCT ON (player_tag)` por melhor `score DESC, created_at ASC`, zero N+1) e TTL `LEADERBOARD_CACHE_TTL_SEC`, usando chave sentinela curta para faixas ainda sem runs.
6. **Rate Limiting Distribuído no Redis (`429 Too Many Requests`):**
   - Implementar filtro/interceptor Spring MVC usando **Lua Script atômico** (`INCR` + `EXPIRE` na criação da janela) sobre `resonantia:ratelimit:{scope}:{clientIp}:{window}`:
     - `POST /api/tracks`: `RATE_LIMIT_UPLOADS_PER_MIN` (default `5`/min).
     - `POST /api/tracks/{sha256}/runs`: `RATE_LIMIT_RUNS_PER_MIN` (default `30`/min).
   - Emitir headers `X-RateLimit-Limit`, `X-RateLimit-Remaining`, `X-RateLimit-Reset` em todas as chamadas protegidas e `Retry-After` + `429 Too Many Requests` (RFC 7807 `ProblemDetail`) ao exceder o limite, com modo *fail-open* logado em indisponibilidade pontual do Redis.
7. **Padronização RFC 7807 (`ProblemDetail`) & Segurança de Entrada:**
   - Centralizar no `GlobalExceptionHandler` os status `400`, `404`, `409`, `413` (`MaxUploadSizeExceededException`), `415` (`UnsupportedAudioMediaException`), `429` (`RateLimitExceededException`) e `500`, mantendo `traceId`/`timestamp` consistentes e validando `sha256` (`^[0-9a-f]{64}$`) e `jobId` (`UUID`) na borda HTTP.

---

## Contratos de Fronteira (Sprint 3 ↔ Sprint 4 ↔ Sprints 5/7)

### 1. API REST & SSE Oficial (`/api`)

| Método & Rota | Entrada / Parâmetros | Saídas & Status HTTP | Headers & Observações |
| :--- | :--- | :--- | :--- |
| **`GET /api/health`** *(existente)* | — | `200 OK` (`UP`) / `503` (`DOWN`) | Verifica PG + Redis; usado pelo Web Shell para `API ONLINE` vs `STATIC DEMO` |
| **`POST /api/tracks`** | `multipart/form-data`: `file` (`MP3/WAV/OGG <= 20MB`), `title?`, `artist?` | `200 OK` (cache/beatmap hit) · `202 Accepted` (`QUEUED`/`PROCESSING`) · `400` / `413` / `415` / `429` | Rate limit `uploads`; escrita atômica antes de `XADD`; `Location` em `202` |
| **`GET /api/jobs/{jobId}`** | `jobId` (`UUID`) | `200 OK` (`jobId`, `trackSha256`, `status`, `workerId`, `attemptCount`, `processingMs`, `errorCode`, `errorMessage`, `updatedAt`) · `404` | Consulta snapshot Redis com fallback PG |
| **`GET /api/jobs/{jobId}/stream`** | `jobId` (`UUID`) | `200 OK` (`text/event-stream`) · `404` | Eventos `job-status` (`QUEUED`, `PROCESSING`, `COMPLETED`, `FAILED`) + `: keepalive`; fecha em estado terminal |
| **`GET /api/tracks/{sha256}`** | `sha256` (`64 hex`) | `200 OK` (metadados + `hasChart` + último job) · `400` / `404` | Base para seleção/reabertura de faixa no Web Shell |
| **`GET /api/tracks/{sha256}/chart`** | `sha256` (`64 hex`) | `200 OK` (`EncounterChart JSON v1`) · `409` (job em andamento) · `404` | Header `X-Cache: HIT \| MISS`; fallback PostgreSQL `beatmaps.chart_json` |
| **`POST /api/tracks/{sha256}/runs`** | JSON `{ playerTag, score, accuracy, maxCombo, perfectCount, greatCount, offBeatCount, telemetryJson? }` | `201 Created` (`runId`, `trackSha256`, `playerTag`, `score`, `bestScore`, `rank`, `personalBest`, `createdAt`) · `400` / `404` / `429` | Rate limit `runs`; dual-write PostgreSQL `runs` + Redis `ZSET` (`GT`) |
| **`GET /api/tracks/{sha256}/leaderboard`** | `page` (`>= 0`, default `0`), `size` (`1..100`, default `20`) | `200 OK` (`trackSha256`, `page`, `size`, `totalPlayers`, `totalPages`, `entries[]`) · `400` / `404` | Header `X-Cache: HIT \| MISS`; leitura via Redis `ZSET` com warmup SQL único |

### 2. Chaves e Estruturas Redis Compartilhadas (`resonantia:*`)

| Chave / Canal | Tipo | Produtor → Consumidor | Contrato & TTL |
| :--- | :--- | :--- | :--- |
| **`resonantia:tracks:stream`** | `STREAM` | `/api` (`XADD`) → `/worker` (`XREADGROUP`) | Campos obrigatórios: `job_id`, `sha256`, `audio_path` (relativo), `title`, `artist` |
| **`resonantia:job:{job_id}`** | `HASH` | `/api` (`QUEUED`) & `/worker` → `/api` (SSE/GET) | `job_id`, `sha256`, `status`, `worker_id`, `attempt`, `processing_ms`, `error_code`, `updated_at` (`EX = 86400`) |
| **`resonantia:jobs:{job_id}:events`** | `PUB/SUB` | `/worker` (`PUBLISH`) → `/api` (SSE) | JSON `build_job_status_event` emitido em `PROCESSING`, `COMPLETED` e `FAILED` |
| **`resonantia:chart:{sha256}`** | `STRING` | `/worker` & `/api` (miss) → `/api` (dedup & `GET /chart`) | `EncounterChart JSON v1` compacto (`EX = 86400`) |
| **`resonantia:leaderboard:{sha256}`** | `ZSET` | `/api` (`POST /runs` & warmup) → `/api` (`GET /leaderboard`) | Membro `player_tag`, score `best_score` (`ZADD GT`, `EX = 3600`) |
| **`resonantia:leaderboard:{sha256}:meta`** | `HASH` | `/api` → `/api` (`GET /leaderboard`) | Campo `player_tag` → JSON compacto `{ runId, accuracy, maxCombo, achievedAt }` (`EX = 3600`) |
| **`resonantia:ratelimit:{scope}:{ip}:{bucket}`** | `STRING` | `/api` (`RedisRateLimiter`) | Contador atômico Lua `INCR` + `EXPIRE` (`windowSeconds`) |

---

## Backlog da Sprint 4

- **Card #1:** `[API/DB] #01 - Migration Flyway V2 (Guarda de Job Ativo), Modelos Record, Validador Binário e Contratos RFC 7807` — **[PENDENTE]**
  - *Critérios:* Criar `api/src/main/resources/db/migration/V2__active_job_guard.sql` com índice único parcial `uq_analysis_jobs_active_track` (`WHERE status IN ('QUEUED', 'PROCESSING')`); atualizar `FlywayMigrationContractTest`; criar os `record`s de domínio alinhados ao schema (`TrackEntity`, `AnalysisJobEntity`, `BeatmapEntity`, `RunEntity`), exceções tipadas (`ResourceNotFoundException`, `AnalysisConflictException`, `UnsupportedAudioMediaException`, `RateLimitExceededException`, `AudioStorageException`) e expandir `GlobalExceptionHandler` para retornar RFC 7807 `ProblemDetail` (`400`, `404`, `409`, `413`, `415`, `429` com `Retry-After`); implementar `AudioUploadValidator` (validação de *magic bytes* `MP3/WAV/OGG`, extensão, limite de bytes e sanitização de metadados) + testes JUnit 5/MockMvc.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test`
  - *Estimativa:* 1h 30m

- **Card #2:** `[API/Store] #02 - Repositórios JDBC Indexados (Zero N+1) e Armazenamento Atômico em `/data/uploads`` — **[PENDENTE]**
  - *Critérios:* Implementar `TrackRepository`, `AnalysisJobRepository`, `BeatmapRepository` e `RunRepository` sobre `JdbcClient` com SQL explícito, `ON CONFLICT` idempotente, paginação indexada e projeções enxutas (zero N+1); implementar `AudioStorageService` realizando hash `SHA-256` em streaming para arquivo temporário em `AUDIO_STORAGE_DIR/.tmp/`, bloqueio estrito contra *path traversal* e promoção atômica (`Files.move(..., ATOMIC_MOVE, REPLACE_EXISTING)`) para `<sha256[0..1]>/<sha256>.<ext>` com limpeza garantida de temporários em erro ou cache hit + testes JUnit 5 (`@TempDir` + mocks `JdbcClient`).
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test`
  - *Estimativa:* 2h

- **Card #3:** `[API/Ingest] #03 - Ingestão `POST /api/tracks`, Deduplicação `SHA-256` em 3 Níveis e Publicação em Redis Streams` — **[PENDENTE]**
  - *Critérios:* Implementar `RedisStreamPublisher` (`XADD resonantia:tracks:stream` com `job_id`, `sha256`, `audio_path`, `title`, `artist` + snapshot inicial `QUEUED` em `resonantia:job:{job_id}`), `TrackIngestionService` e `POST /api/tracks` em `TrackController` com DTOs `record`; garantir fast-path `200 OK` para `resonantia:chart:{sha256}` (cache hit sem gravar faixa duplicada), reaquecimento de `beatmaps` existente, reaproveitamento `202 Accepted` de job `QUEUED`/`PROCESSING` (incluindo proteção a corrida via `uq_analysis_jobs_active_track`) e promoção atômica + transação DB + `XADD` para novas faixas ou reprocessamento pós-`FAILED` + testes unitários e `@WebMvcTest`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test`
  - *Estimativa:* 2h 30m

- **Card #4:** `[API/SSE] #04 - Streaming Reativo `GET /api/jobs/{jobId}/stream` (Redis Pub/Sub) e `GET /api/jobs/{jobId}`` — **[PENDENTE]**
  - *Critérios:* Configurar `RedisMessageListenerContainer` e `JobEventBridge` com registro do listener Pub/Sub **antes** da leitura de snapshot (`resonantia:job:{jobId}` / `analysis_jobs`); implementar `JobStatusService` e `JobController` expondo `GET /api/jobs/{jobId}/stream` (`SseEmitter` emitindo eventos `job-status`, heartbeats periódicos `: keepalive`, fechamento automático em `COMPLETED`/`FAILED` e limpeza de listener no `onCompletion`/`onTimeout`/`onError`) + `GET /api/jobs/{jobId}` (`200 OK` ou `404`) + testes JUnit 5/MockMvc cobrindo estados iniciais, transição assíncrona, estado terminal imediato e `404`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test`
  - *Estimativa:* 2h

- **Card #5:** `[API/Chart] #05 - Consulta Cache-Aside `GET /api/tracks/{sha256}/chart` e Metadados `GET /api/tracks/{sha256}`` — **[PENDENTE]**
  - *Critérios:* Implementar `BeatmapQueryService` e endpoints em `TrackController`: `GET /api/tracks/{sha256}/chart` servindo JSON bruto de `resonantia:chart:{sha256}` com `X-Cache: HIT` (zero re-serialização) e fallback em `beatmaps.chart_json` com warmup no Redis (`X-Cache: MISS`), respondendo `409 Conflict` (`ProblemDetail`) quando o job ainda está `QUEUED`/`PROCESSING` e `404` quando inexistente; adicionar `GET /api/tracks/{sha256}` retornando metadados da faixa + status atual + `hasChart` + testes unitários e `@WebMvcTest`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test`
  - *Estimativa:* 1h 30m

- **Card #6:** `[API/Rank] #06 - Rankings Escaláveis (`POST /runs` & `GET /leaderboard`) com Dual-Write PostgreSQL + Redis `ZSET`` — **[PENDENTE]**
  - *Critérios:* Implementar `LeaderboardService` e `LeaderboardController`: `POST /api/tracks/{sha256}/runs` validando `playerTag`, `score`, `accuracy`, `maxCombo`, contagens de julgamento e `telemetryJson` opcional, persistindo em `runs` (PostgreSQL) e executando script Lua/ZADD `GT` atômico em `resonantia:leaderboard:{sha256}` + hash `:meta` para retornar `201 Created` (`runId`, `rank`, `bestScore`, `personalBest`); `GET /api/tracks/{sha256}/leaderboard?page=0&size=20` lendo diretamente do `ZSET` (`X-Cache: HIT`) e reconstruindo via query SQL única em miss (`X-Cache: MISS`, zero N+1) + testes unitários e `@WebMvcTest`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test`
  - *Estimativa:* 2h

- **Card #7:** `[API/Scale] #07 - Rate Limiter Distribuído no Redis (`429 Too Many Requests`) com Lua Script Atômico` — **[PENDENTE]**
  - *Critérios:* Implementar `RedisRateLimiter` (Lua Script atômico `INCR` + `EXPIRE`), `ClientIpResolver` (respeitando `trust-forwarded-for`), e `RateLimitInterceptor` protegendo `POST /api/tracks` (`RATE_LIMIT_UPLOADS_PER_MIN`) e `POST /api/tracks/{sha256}/runs` (`RATE_LIMIT_RUNS_PER_MIN`); anexar headers `X-RateLimit-Limit`, `X-RateLimit-Remaining`, `X-RateLimit-Reset` e lançar `RateLimitExceededException` (`429` RFC 7807 + `Retry-After`) ao exceder o limite, com fallback *fail-open* logado em indisponibilidade transitória do Redis + testes unitários e `@WebMvcTest`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test`
  - *Estimativa:* 1h 30m

- **Card #8:** `[Review/E2E] #08 - Validação Integrada End-to-End (API + Nginx + `--scale worker=4`) e Fechamento da Sprint 4` — **[PENDENTE]**
  - *Critérios:* Subir `docker compose up -d --build --scale worker=4` verificando `8/8` containers `(healthy)` e migrations Flyway `V1` + `V2` aplicadas; validar via Nginx (`http://localhost:3000/api/...`) e API (`http://localhost:8080/api/...`) o ciclo completo: upload `MP3/WAV/OGG` → stream SSE `QUEUED → PROCESSING → COMPLETED` → cache hit `SHA-256` (`200 OK`) → `GET /chart` (`MISS` → `HIT`) → `POST /runs` + `GET /leaderboard` paginado → disparo real de `429 Too Many Requests`; rodar todas as suítes do monorepo (`api`, `worker`, `docs/contracts`, `ml`, `game`), registrar métricas/evidências reais em `docs/sprints/sprint-04.md` e abrir PR `sprint/04-spring-api-scale` → `main`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test` + suítes do monorepo + smoke E2E real no Docker Compose.
  - *Estimativa:* 2h

---

## Definition of Done & Conferência da Sprint 4

Antes de abrir a PR `sprint/04-spring-api-scale` → `main`, todas as verificações abaixo deverão ser executadas com sucesso e registradas no fechamento desta sprint:

| Camada / Verificação | Comando Reproduzível | Critério de Aprovação |
| :--- | :--- | :--- |
| **API Java 21 / Spring Boot 3 (`api`)** | `.\api\mvnw.cmd -f api\pom.xml -B test` | 100% PASS (JUnit 5 + MockMvc + `FlywayMigrationContractTest`) |
| **Worker & Contratos (`worker`, `docs/contracts`)** | `docker run --rm resonantia-worker:test pytest -v` + `test_encounter_chart_contract.py` | Zero regressões na integração `XADD → worker → PG/Redis` |
| **ML (`ml`) & Godot 4 Headless (`game`)** | `pytest` em `ml` + `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` | Zero regressões nas camadas existentes |
| **Full Stack Docker Compose (`--scale worker=4`)** | `docker compose up -d --build --scale worker=4` + smoke E2E via Nginx (`:3000/api/...`) | Upload atômico, SSE em tempo real, dedup SHA-256, cache hit `< 20ms`, ZSET leaderboard e `429` comprovados |
