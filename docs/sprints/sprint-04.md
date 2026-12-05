# Sprint 4 — Spring Boot API & Escala (Semana 4)

> **Meta da Sprint:** Implementar o back-end REST e SSE completo em `/api` (**Java 21 + Spring Boot 3.5 + JDBC puro + Flyway + Redis 7 + PostgreSQL 16**): ingestão atômica de áudio (`POST /api/tracks`) com validação binária e deduplicação **SHA-256** em 3 níveis (`cache hit < 25 ms p95` sem I/O redundante em disco), publicação pós-commit em **Redis Streams** (`resonantia:tracks:stream`) com compensação contra *deadlock* de fila, streaming reativo **SSE** thread-safe via Redis Pub/Sub (`GET /api/jobs/{jobId}/stream`), entrega Cache-Aside resiliente de `EncounterChart JSON v1` (`GET /api/tracks/{sha256}/chart`), rankings paginados **zero N+1** com dual-write **PostgreSQL + Redis `ZSET`** atômico via Lua Script (`POST /runs` & `GET /leaderboard`), e **Rate Limiter distribuído** resistente a spoofing de IP (`429 Too Many Requests` + RFC 7807 `ProblemDetail`) — tudo atrás do proxy Nginx configurado e validado contra o pool `--scale worker=4`.  
> **Orçamento estimado:** 15h 30m (8 cards de 1h30–2h30 · dentro da janela de 14–16h do Blueprint)  
> **Branch ativa:** `sprint/04-spring-api-scale` (criada a partir da `main` pós-Sprint 3)  
> **Status da Sprint 4:** **CONCLUÍDA (8/8 cards · Validação E2E multi-worker e 261/261 testes do monorepo aprovados)** — pronta para revisão da PR `sprint/04-spring-api-scale` → `main`.

---

## Configuração Base Aplicada no Setup da Sprint 4

Antes do Card #1, toda a infraestrutura de configuração e contratos de runtime da Sprint 4 foi preparada e auditada na branch `sprint/04-spring-api-scale`:
- **Governança & Branching:** `main` atualizada com a PR #3 (`032c37b`), branch `sprint/04-spring-api-scale` criada a partir da `main` e [`AGENTS.md`](../../AGENTS.md) apontando para `docs/sprints/sprint-04.md`.
- **Variáveis de Ambiente & Compose:** [`.env.example`](../../.env.example), `.env` local e [`docker-compose.yml`](../../docker-compose.yml) atualizados com `MAX_UPLOAD_SIZE_MB`, `MAX_UPLOAD_REQUEST_MB`, `REDIS_STREAM_KEY`, `REDIS_CONSUMER_GROUP`, `REDIS_DLQ_KEY`, `CHART_CACHE_TTL_SEC`, `JOB_SNAPSHOT_TTL_SEC`, `LEADERBOARD_CACHE_TTL_SEC`, `SSE_TIMEOUT_MS`, `SSE_HEARTBEAT_MS`, `RATE_LIMIT_ENABLED`, `RATE_LIMIT_UPLOADS_PER_MIN`, `RATE_LIMIT_RUNS_PER_MIN`, `RATE_LIMIT_WINDOW_SEC` e `RATE_LIMIT_TRUST_FORWARDED_FOR`.
- **Proxy Nginx (`/web/nginx.conf`):** limite `client_max_body_size 25m` em `/api/`, timeouts adequados para uploads (`30s` preservando `proxy_connect_timeout 2s` para fallback `STATIC DEMO`) e location dedicado para SSE (`^/api/jobs/[^/]+/stream$`) com `proxy_buffering off`, `proxy_cache off`, `add_header Cache-Control "no-cache" always`, `add_header X-Accel-Buffering "no" always` e `proxy_read_timeout 310s`.
- **Spring Boot Configuration (`/api`):** [`application.yml`](../../api/src/main/resources/application.yml) com `spring.servlet.multipart` (`max-file-size`, `max-request-size`, `file-size-threshold: 2MB` para hashing em memória no fast-path), `spring.mvc.async.request-timeout`, e árvore `resonantia.*` ligada à classe `record` validada [`ResonantiaProperties.java`](../../api/src/main/java/com/odonegatti/resonantia/config/ResonantiaProperties.java) (`@ConfigurationPropertiesScan` em [`ResonantiaApiApplication.java`](../../api/src/main/java/com/odonegatti/resonantia/ResonantiaApiApplication.java)) incluindo validações cruzadas (`heartbeatIntervalMs < timeoutMs`, `defaultPageSize <= maxPageSize`) e testes JUnit 5.

---

## Decisões Arquiteturais Definidas e Auditadas no Planejamento

1. **Persistência JDBC Direta (`JdbcClient` + Java 21 `record` + Flyway V2 — Zero ORM / Zero N+1):**
   - Manter `spring-boot-starter-jdbc` (`JdbcClient` + transações explícitas via `TransactionTemplate` / `@Transactional`) sem JPA/Hibernate, garantindo SQL explícito, colunas `JSONB` nativas (`::jsonb`), zero lazy-loading e zero consultas N+1.
   - Adicionar migration **`V2__sprint4_indexes_and_guards.sql`** contendo:
     1. Índice único parcial `uq_analysis_jobs_active_track ON analysis_jobs (track_sha256) WHERE status IN ('QUEUED', 'PROCESSING')`, eliminando *race conditions* em uploads concorrentes da mesma faixa nova (`dedup-cache.js` com 200 VUs), sem bloquear reprocessamento pós-`FAILED`.
     2. Índice composto `idx_runs_track_player_best ON runs (track_sha256, player_tag, score DESC, created_at ASC)` para que o warmup do leaderboard (`DISTINCT ON (player_tag) ... ORDER BY player_tag, score DESC, created_at ASC`) execute via **Index Scan puro** sem *filesort* em `runs`.
2. **Ingestão Atômica Sem I/O Redundante & Publicação Pós-Commit com Compensação (`POST /api/tracks`):**
   - Validar presença do arquivo, tamanho máximo (`MAX_UPLOAD_SIZE_MB=20`), extensão e assinatura binária (*magic bytes*: `RIFF....WAVE` → `wav`, `ID3` ou frame sync MPEG `0xFF 0xE0+` → `mp3`, `OggS` → `ogg`), derivando a **extensão canônica dos bytes** (não do nome enviado pelo cliente) e sanitizando `title` e `artist`.
   - **Passagem 1 em Streaming (Zero Disco em `/data/uploads` no Fast-Path):** ler `MultipartFile.getInputStream()` em streaming para validar *magic bytes* e calcular `SHA-256` em memória (`file-size-threshold: 2MB`).
   - **Fast-path 1 (Redis Cache Hit):** se `resonantia:chart:{sha256}` existir no Redis, responder imediatamente **`200 OK`** (`deduplicated: true`, `cacheHit: true`, `status: "COMPLETED"`, `chartUrl`) **sem gravar nada em `/data/uploads` e sem consultar PostgreSQL** — garantindo `p95 < 25 ms` sob 200 uploads concorrentes no k6.
   - **Fast-path 2 (PostgreSQL Beatmap ou Job Ativo):** se `beatmaps` existir no PostgreSQL, reaquecer `resonantia:chart:{sha256}` e retornar **`200 OK`**; se houver job `QUEUED`/`PROCESSING` (ou conflito em `uq_analysis_jobs_active_track`), retornar **`202 Accepted`** apontando para o `jobId` e `streamUrl` ativos.
   - **Caminho Novo / Retry pós-`FAILED` (Ordem Estrita de Consistência):**
     1. Gravar no temporário `AUDIO_STORAGE_DIR/.tmp/<uuid>.tmp` e promover atomicamente (`Files.move(..., ATOMIC_MOVE, REPLACE_EXISTING)`) para o caminho **POSIX normalizado** (`<sha256[0..1]>/<sha256>.<ext>`, sempre usando `/`, inclusive em testes no Windows, compatível com `chk_tracks_storage_path_relative` e o worker Linux), limpando `.tmp` em `finally` e varrendo órfãos antigos no startup.
     2. **Commitar transação PostgreSQL** (`tracks` com `ON CONFLICT (sha256) DO NOTHING` + `analysis_jobs (QUEUED)`) via `TransactionTemplate` **ANTES** de publicar no Redis Stream — garantindo que nenhum worker leia o job antes do commit (evitando `0 rows updated` ou FK violation em `beatmaps`).
     3. **Publicar `XADD resonantia:tracks:stream`** (`job_id`, `sha256`, `audio_path`, `title`, `artist`) + snapshot inicial `QUEUED` em `resonantia:job:{job_id}` **após o commit**.
     4. **Ação compensatória em falha de `XADD`:** se o Redis falhar após o commit no PostgreSQL, marcar imediatamente o job como `FAILED` (`error_code = 'QUEUE_PUBLISH_FAILED'`) para liberar `uq_analysis_jobs_active_track` (impedindo travamento permanente da faixa) e responder `503 Service Unavailable` (`ProblemDetail`).
3. **SSE Reativo Thread-Safe com Contrato Unificado (`GET /api/jobs/{jobId}/stream` + `GET /api/jobs/{jobId}`):**
   - **Contrato único `JobStatusEventDto` (`camelCase`):** normalizar tanto os snapshots/eventos `snake_case` emitidos pelo worker Python (`job_id`, `sha256`, `worker_id`, `attempt`, `processing_ms`, `error_code`, `updated_at`, convertendo `""` → `null`) quanto os registros do PostgreSQL para o mesmo DTO `record` (`jobId`, `trackSha256`, `status`, `workerId`, `attemptCount`, `processingMs`, `errorCode`, `errorMessage`, `updatedAt`), evitando mistura de esquemas no mesmo stream SSE.
   - **Subscribe-Before-Snapshot + Serialização Thread-Safe:** registrar o listener em `resonantia:jobs:{jobId}:events` **antes** de consultar `resonantia:job:{jobId}` / `analysis_jobs`; proteger todas as escritas no `SseEmitter` (snapshot inicial, eventos Pub/Sub e heartbeats) com lock por assinatura + máquina de estados monotônica (`QUEUED < PROCESSING < COMPLETED|FAILED`) para impedir corrupção concorrente de frames e suprimir estados duplicados/regressivos.
   - **Lifecycle & Broken Pipe:** manter `ScheduledExecutorService` dedicado e limitado para heartbeats (`SSE_HEARTBEAT_MS=15000`), cancelar o `ScheduledFuture` e remover o `MessageListener` de forma idempotente em `onCompletion`/`onTimeout`/`onError`/estado terminal, e tratar `AsyncRequestNotUsableException`/`AsyncRequestTimeoutException` sem tentar serializar `ProblemDetail` sobre `text/event-stream`.
4. **Entrega Cache-Aside Resiliente de Beatmaps (`GET /api/tracks/{sha256}/chart` + `GET /api/tracks/{sha256}`):**
   - Aceitar `sha256` validado (`^[0-9a-fA-F]{64}$`) e normalizado para minúsculo.
   - `GET /api/tracks/{sha256}/chart` lê `resonantia:chart:{sha256}` como `String` JSON bruto e devolve `200 OK` (`Content-Type: application/json`, `X-Cache: HIT`) sem parse/re-serialização (`< 20 ms p95`).
   - Em miss (ou falha transitória de Redis, com degradação graciosa `X-Cache: BYPASS` + log `WARN`), consulta `beatmaps.chart_json` no PostgreSQL, tenta repopular `resonantia:chart:{sha256}` (`EX = CHART_CACHE_TTL_SEC`) e devolve `X-Cache: MISS`. Se houver job `QUEUED`/`PROCESSING` sem beatmap pronto, responde `409 Conflict` (`ProblemDetail` com `jobId`, `jobStatus` e `streamUrl`); se inexistente, `404 Not Found`.
5. **Leaderboard Dual-Write Atômico com Proteção Contra Cache Parcial (`POST /runs` & `GET /leaderboard`):**
   - Sem login/JWT (trava de escopo do MVP): jogador identificado por `playerTag` validado (`^[A-Za-z0-9_-]{2,32}$`).
   - `POST /api/tracks/{sha256}/runs`:
     - Valida que `tracks` e `beatmaps` existem (`404` se faixa inexistente; `409` se beatmap ainda não estiver pronto), evitando runs em faixas corrompidas/em fila.
     - Tipifica `telemetryJson` como objeto JSON (`Map<String, Object>` ou `ObjectNode`) com limite máximo serializado (`resonantia.runs.max-telemetry-bytes = 16384`), respeitando `CHECK (jsonb_typeof(telemetry_json) = 'object')` de `V1` e prevenindo payload bombs.
     - Persiste a partida em PostgreSQL (`runs`) e executa **1 único Lua Script atômico no Redis** que:
       1. Verifica a chave sentinela **`resonantia:leaderboard:{sha256}:warmed`** — se o cache estiver **frio/expirado**, retorna `warmed = 0` **sem gravar um ZSET parcial**; nesse caso o serviço executa o warmup completo a partir do PostgreSQL (já incluindo a run recém-commitada!) e calcula o `rank` real.
       2. Se estiver **quente**, compara `ZSCORE`, atualiza `ZADD` + `HSET :meta` atomicamente **somente se `newScore > currentScore` (ou jogador inédito)**, renova TTL (`LEADERBOARD_CACHE_TTL_SEC`) e retorna `{personalBest, bestScore, rank}` em 1 round-trip — eliminando tanto a corrupção de cache parcial quanto a *race condition* entre `ZSET` e `:meta`.
   - `GET /api/tracks/{sha256}/leaderboard?page=0&size=20`: valida `page >= 0` e `size ∈ [1, maxPageSize=100]`; verifica `:warmed` → lê direto do Redis (`ZREVRANGE` + `ZCARD` + `HMGET`, `X-Cache: HIT`); em miss, reconstrói via query SQL única indexada por `idx_runs_track_player_best` (`DISTINCT ON (player_tag)`, zero N+1, `X-Cache: MISS`), marcando `:warmed` inclusive para faixas com 0 runs (com TTL curto `emptySentinelTtlSeconds = 60`). Em indisponibilidade do Redis, degrada graciosamente para PostgreSQL (`X-Cache: BYPASS`).
6. **Rate Limiting Distribuído Anti-Spoofing no Redis (`429 Too Many Requests`):**
   - Aplicar via anotação explícita **`@RateLimited(RateLimitScope.UPLOAD | RateLimitScope.RUN)`** nos métodos `POST` dos controllers + `RateLimitInterceptor` (evitando bloqueio acidental de rotas `GET` sob `/api/tracks/**`).
   - **Prevenção contra bypass de IP (`ClientIpResolver`):** quando `trust-forwarded-for=true` (atrás do Nginx), priorizar **`X-Real-IP`** (definido diretamente pelo Nginx como `$remote_addr`, imune a forja) e usar o **último (mais à direita)** IP de `X-Forwarded-For` como fallback — nunca o primeiro (mais à esquerda), que pode ser forjado pelo cliente!
   - Usar **Lua Script atômico** (`INCR` + `EXPIRE` na criação da janela) sobre `resonantia:ratelimit:{scope}:{clientIp}:{bucket}`, emitindo `X-RateLimit-Limit`, `X-RateLimit-Remaining`, `X-RateLimit-Reset` em todas as rotas protegidas e `Retry-After` + `429 Too Many Requests` (`ProblemDetail`) ao exceder, com *fail-open* logado em queda transitória do Redis.
   - Nota para **Sprint 7 (k6)**: `dedup-cache.js` e `scale-workers.js` podem ajustar `RATE_LIMIT_UPLOADS_PER_MIN` / `RATE_LIMIT_ENABLED` via `.env`, enquanto `leaderboard-stress.js` valida explicitamente o `429` usando `RATE_LIMIT_RUNS_PER_MIN`.
7. **Padronização RFC 7807 (`ProblemDetail`) & Segurança de Entrada:**
   - Centralizar no `GlobalExceptionHandler` os status `400`, `404`, `409`, `413` (`MaxUploadSizeExceededException`), `415` (`UnsupportedAudioMediaException`), `429` (`RateLimitExceededException`), `503` (`ServiceUnavailableException` em falha de publicação na fila) e `500`, ignorando desconexões normais de SSE (`AsyncRequestNotUsableException` / `AsyncRequestTimeoutException`).

---

## Contratos de Fronteira (Sprint 3 ↔ Sprint 4 ↔ Sprints 5/7)

### 1. API REST & SSE Oficial (`/api`)

| Método & Rota | Entrada / Parâmetros | Saídas & Status HTTP | Headers & Observações |
| :--- | :--- | :--- | :--- |
| **`GET /api/health`** *(existente)* | — | `200 OK` (`UP`) / `503` (`DOWN`) | Verifica PG + Redis; usado pelo Web Shell para `API ONLINE` vs `STATIC DEMO` |
| **`POST /api/tracks`** | `multipart/form-data`: `file` (`MP3/WAV/OGG <= 20MB`), `title?`, `artist?` | `200 OK` (cache/beatmap hit) · `202 Accepted` (`QUEUED`/`PROCESSING`) · `400` / `413` / `415` / `429` / `503` | `@RateLimited(UPLOAD)`; fast-path sem disco; escrita atômica + commit PG antes de `XADD`; `Location` em `202` |
| **`GET /api/jobs/{jobId}`** | `jobId` (`UUID`) | `200 OK` (`JobStatusEventDto`: `jobId`, `trackSha256`, `status`, `workerId`, `attemptCount`, `processingMs`, `errorCode`, `errorMessage`, `updatedAt`) · `400` / `404` | Consulta snapshot Redis com fallback PG (enriquece `errorMessage` em `FAILED`) |
| **`GET /api/jobs/{jobId}/stream`** | `jobId` (`UUID`) | `200 OK` (`text/event-stream`) · `400` / `404` | Eventos `job-status` (`JobStatusEventDto` normalizado) + `: keepalive`; thread-safe; fecha em estado terminal |
| **`GET /api/tracks/{sha256}`** | `sha256` (`64 hex`) | `200 OK` (metadados + `hasChart` + último job) · `400` / `404` | Base para seleção/reabertura de faixa no Web Shell |
| **`GET /api/tracks/{sha256}/chart`** | `sha256` (`64 hex`) | `200 OK` (`EncounterChart JSON v1` bruto) · `409` (job em andamento) · `400` / `404` | Header `X-Cache: HIT \| MISS \| BYPASS`; fallback PostgreSQL `beatmaps.chart_json` |
| **`POST /api/tracks/{sha256}/runs`** | JSON `{ playerTag, score, accuracy, maxCombo, perfectCount, greatCount, offBeatCount, telemetryJson? }` | `201 Created` (`runId`, `trackSha256`, `playerTag`, `score`, `bestScore`, `rank`, `personalBest`, `createdAt`) · `400` / `404` / `409` / `429` | `@RateLimited(RUN)`; exige beatmap pronto; `telemetryJson` objeto `<= 16KB`; Lua ZSET atômico com guarda `:warmed` |
| **`GET /api/tracks/{sha256}/leaderboard`** | `page` (`>= 0`, default `0`), `size` (`1..100`, default `20`) | `200 OK` (`trackSha256`, `page`, `size`, `totalPlayers`, `totalPages`, `entries[]`) · `400` / `404` | Header `X-Cache: HIT \| MISS \| BYPASS`; Redis `ZSET` com warmup indexado (`idx_runs_track_player_best`) |

### 2. Chaves e Estruturas Redis Compartilhadas (`resonantia:*`)

| Chave / Canal | Tipo | Produtor → Consumidor | Contrato & TTL |
| :--- | :--- | :--- | :--- |
| **`resonantia:tracks:stream`** | `STREAM` | `/api` (`XADD` pós-commit) → `/worker` (`XREADGROUP`) | Campos obrigatórios: `job_id`, `sha256`, `audio_path` (POSIX relativo), `title`, `artist` |
| **`resonantia:job:{job_id}`** | `HASH` | `/api` (`QUEUED`) & `/worker` → `/api` (SSE/GET) | `job_id`, `sha256`, `status`, `worker_id`, `attempt`, `processing_ms`, `error_code`, `updated_at` (`EX = 86400`, `snake_case`) |
| **`resonantia:jobs:{job_id}:events`** | `PUB/SUB` | `/worker` (`PUBLISH`) → `/api` (SSE) | JSON `snake_case` do worker convertido para `JobStatusEventDto` antes de emitir SSE |
| **`resonantia:chart:{sha256}`** | `STRING` | `/worker` & `/api` (miss) → `/api` (dedup & `GET /chart`) | `EncounterChart JSON v1` compacto (`EX = 86400`) |
| **`resonantia:leaderboard:{sha256}`** | `ZSET` | `/api` (`POST /runs` Lua & warmup) → `/api` (`GET /leaderboard`) | Membro `player_tag`, score `best_score` (`EX = 3600`) |
| **`resonantia:leaderboard:{sha256}:meta`** | `HASH` | `/api` (Lua atômico & warmup) → `/api` (`GET /leaderboard`) | Campo `player_tag` → JSON compacto `{ runId, accuracy, maxCombo, achievedAt }` (`EX = 3600`) |
| **`resonantia:leaderboard:{sha256}:warmed`** | `STRING` | `/api` (warmup) → `/api` (Lua & `GET /leaderboard`) | Sentinela `"1"` garantindo que o `ZSET` é espelho completo do PG (`EX = 3600`, ou `60s` se vazio) |
| **`resonantia:ratelimit:{scope}:{ip}:{bucket}`** | `STRING` | `/api` (`RedisRateLimiter`) | Contador atômico Lua `INCR` + `EXPIRE` (`windowSeconds`) |

---

## Backlog da Sprint 4

- **Card #1:** `[API/DB] #01 - Migration Flyway V2 (Guarda de Job Ativo + Índice de Leaderboard), Modelos Record, Validador Binário e Contratos RFC 7807` — **[CONCLUÍDO]**
  - *Critérios:* Criar `api/src/main/resources/db/migration/V2__sprint4_indexes_and_guards.sql` com `uq_analysis_jobs_active_track` (`WHERE status IN ('QUEUED', 'PROCESSING')`) e `idx_runs_track_player_best` (`(track_sha256, player_tag, score DESC, created_at ASC)`); atualizar `FlywayMigrationContractTest` validando `V1` e `V2`; criar os `record`s de domínio (`TrackEntity`, `AnalysisJobEntity`, `BeatmapEntity`, `RunEntity`), exceções tipadas (`ResourceNotFoundException`, `AnalysisConflictException`, `UnsupportedAudioMediaException`, `RateLimitExceededException`, `AudioStorageException`, `QueuePublishException`) e expandir `GlobalExceptionHandler` para RFC 7807 `ProblemDetail` (`400`, `404`, `409`, `413`, `415`, `429` com `Retry-After`, `503`) + tratamento silencioso de `AsyncRequestNotUsableException`/`AsyncRequestTimeoutException`; implementar `AudioUploadValidator` (extensão canônica derivada de *magic bytes* `MP3/WAV/OGG`, limite de bytes, sanitização de `title`/`artist` e normalização `SHA-256`) + testes JUnit 5/MockMvc.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test` (**28/28 PASS** · `byte-buddy-agent` configurado no Surefire)
  - *Estimativa:* 1h 45m

- **Card #2:** `[API/Store] #02 - Repositórios JDBC Indexados (Zero N+1), Armazenamento Atômico POSIX em `/data/uploads` e Verificação SQL em PG 16` — **[CONCLUÍDO]**
  - *Critérios:* Implementar `TrackRepository`, `AnalysisJobRepository`, `BeatmapRepository` e `RunRepository` sobre `JdbcClient` com SQL explícito, `ON CONFLICT` idempotente, `DISTINCT ON (player_tag)` indexado por `idx_runs_track_player_best`, paginação zero N+1 e marcação compensatória `markFailed`; implementar `AudioStorageService` com 2 estágios (`inspectAndHash` em streaming sem disco para o fast-path de cache hit + `storeAtomically` gravando em `.tmp/<uuid>.tmp`, bloqueando *path traversal*, promovendo via `Files.move(..., ATOMIC_MOVE, REPLACE_EXISTING)` para caminho **POSIX `/`** `<sha2>/<sha256>.<ext>` com limpeza em `finally` e varredura de órfãos `.tmp` no startup); executar testes unitários (`@TempDir` + mocks `JdbcClient`) e checkpoint rápido de aplicação da `V2` + `EXPLAIN` das queries SQL contra o PostgreSQL 16 do Docker Compose.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test` (**37/37 PASS**) + PostgreSQL 16 (`V1`/`V2` `success=t`, `uq_analysis_jobs_active_track_OK`, `EXPLAIN` confirmado com `Index Scan using idx_runs_track_player_best` após `CAST(:sha256 AS CHAR(64))` + `api` `(healthy)` no Docker Compose)
  - *Estimativa:* 2h

- **Card #3:** `[API/Ingest] #03 - Ingestão `POST /api/tracks`, Deduplicação `SHA-256` Zero-Disco e Publicação Pós-Commit em Redis Streams` — **[CONCLUÍDO]**
  - *Critérios:* Implementar `RedisStreamPublisher` (`XADD resonantia:tracks:stream` com `job_id`, `sha256`, `audio_path` POSIX, `title`, `artist` + snapshot inicial `QUEUED` em `resonantia:job:{job_id}`), `TrackIngestionService` e `POST /api/tracks` em `TrackController` com DTOs `record`; garantir fast-path `200 OK` para `resonantia:chart:{sha256}` **sem gravar em `/data/uploads`**, reaquecimento de `beatmaps` existente, reaproveitamento `202 Accepted` de job `QUEUED`/`PROCESSING` (incluindo captura de `DuplicateKeyException` em `uq_analysis_jobs_active_track`), promoção atômica + commit PostgreSQL via `TransactionTemplate` **antes** do `XADD` e compensação (`markFailed` + `503`) caso o `XADD` falhe + testes unitários e `@WebMvcTest`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test` (**48/48 PASS**)
  - *Estimativa:* 2h 30m

- **Card #4:** `[API/SSE] #04 - Streaming Reativo Thread-Safe `GET /api/jobs/{jobId}/stream` (Redis Pub/Sub) e `GET /api/jobs/{jobId}`` — **[CONCLUÍDO]**
  - *Critérios:* Configurar `RedisMessageListenerContainer` (executor limitado) e `ScheduledExecutorService` para heartbeats; implementar `JobStatusEventMapper` normalizando payloads `snake_case` do worker Redis (`""` → `null`) e entidades PG para o DTO único `JobStatusEventDto`; implementar `JobStatusService` e `JobController` expondo `GET /api/jobs/{jobId}` (`200 OK` / `404`, enriquecendo `errorMessage` via PG em `FAILED`) e `GET /api/jobs/{jobId}/stream` (`SseEmitter` com subscribe antes do snapshot, lock por assinatura + progressão monotônica de estados sem duplicatas, heartbeat `: keepalive`, fechamento automático em `COMPLETED`/`FAILED` e `cleanup()` idempotente) + testes JUnit 5/MockMvc cobrindo concorrência, conversão `snake_case → camelCase`, terminal imediato e `404`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test` (**59/59 PASS**)
  - *Estimativa:* 2h 15m

- **Card #5:** `[API/Chart] #05 - Consulta Cache-Aside Resiliente `GET /api/tracks/{sha256}/chart` e Metadados `GET /api/tracks/{sha256}`` — **[CONCLUÍDO]**
  - *Critérios:* Implementar `BeatmapQueryService` e endpoints em `TrackController`: `GET /api/tracks/{sha256}/chart` servindo JSON bruto de `resonantia:chart:{sha256}` com `X-Cache: HIT` (zero re-serialização), fallback em `beatmaps.chart_json` com warmup no Redis (`X-Cache: MISS`) e degradação graciosa para PG em falha de Redis (`X-Cache: BYPASS`), respondendo `409 Conflict` (`ProblemDetail` com `jobId`/`jobStatus`/`streamUrl`) quando o job está `QUEUED`/`PROCESSING` e `404` quando inexistente; adicionar `GET /api/tracks/{sha256}` retornando metadados da faixa + status atual + `hasChart` + testes unitários e `@WebMvcTest`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test` (**66/66 PASS**)
  - *Estimativa:* 1h 30m

- **Card #6:** `[API/Rank] #06 - Rankings Escaláveis (`POST /runs` & `GET /leaderboard`) com Lua Script Atômico e Guarda `:warmed`` — **[CONCLUÍDO]**
  - *Critérios:* Implementar `LeaderboardRedisStore` (Lua Script atômico verificando `:warmed`, comparando `ZSCORE`, atualizando `ZADD` + `HSET :meta` somente se `newScore > currentScore`, renovando TTL e retornando `{warmed, personalBest, bestScore, rank}`), `LeaderboardService` e `LeaderboardController`: `POST /api/tracks/{sha256}/runs` exigindo beatmap existente (`404`/`409`), validando `playerTag`, `score`, `accuracy`, contagens e `telemetryJson` (objeto JSON `<= 16KB`), persistindo em `runs` (PG) e atualizando/aquecendo o `ZSET` sem jamais criar cache parcial (`201 Created`); `GET /api/tracks/{sha256}/leaderboard?page=0&size=20` validando paginação (`size <= 100`), lendo do `ZSET` (`X-Cache: HIT`), reconstruindo via `idx_runs_track_player_best` em miss (`X-Cache: MISS`, com sentinela curta para lista vazia) e degradando para PG em queda do Redis (`X-Cache: BYPASS`) + testes unitários e `@WebMvcTest`.
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test` (**77/77 PASS**)
  - *Estimativa:* 2h

- **Card #7:** `[API/Scale] #07 - Rate Limiter Distribuído Anti-Spoofing no Redis (`429 Too Many Requests`) com `@RateLimited` e Lua Script` — **[CONCLUÍDO]**
  - *Critérios:* Criar anotação `@RateLimited(RateLimitScope)`, `ClientIpResolver` (priorizando `X-Real-IP` do Nginx e o IP mais à direita de `X-Forwarded-For`, impedindo bypass por spoofing de header), `RedisRateLimiter` (Lua Script atômico `INCR` + `EXPIRE`), e `RateLimitInterceptor` protegendo exclusivamente métodos anotados (`POST /api/tracks` e `POST /api/tracks/{sha256}/runs`); anexar `X-RateLimit-Limit`, `X-RateLimit-Remaining`, `X-RateLimit-Reset` e lançar `RateLimitExceededException` (`429` RFC 7807 + `Retry-After`) ao exceder, com *fail-open* logado em falha transitória do Redis + testes unitários e `@WebMvcTest` (incluindo teste de tentativa de spoofing em `X-Forwarded-For` e garantia de que `GET`s não são bloqueados).
  - *Validação:* `.\api\mvnw.cmd -f api\pom.xml -B test` (**84/84 PASS**)
  - *Estimativa:* 1h 30m

- **Card #8:** `[Review/E2E] #08 - Validação Integrada End-to-End (API + Nginx + `--scale worker=4`) e Fechamento da Sprint 4` — **[CONCLUÍDO]**
  - *Critérios:* Subir `docker compose up -d --build --scale worker=4` verificando `8/8` containers `(healthy)` e migrations Flyway `V1` + `V2` aplicadas; validar via Nginx (`http://localhost:3000/api/...`) e API (`http://localhost:8080/api/...`) o ciclo completo: upload `MP3/WAV/OGG` → stream SSE `QUEUED → PROCESSING → COMPLETED` (schema único `camelCase`) → cache hit `SHA-256` (`200 OK` sem reprocessamento) → `GET /chart` (`HIT`/`MISS`) → `POST /runs` + `GET /leaderboard` paginado (incluindo teste de flush/expiração do Redis provando reconstrução completa sem cache parcial!) → disparo real de `429 Too Many Requests` (e bloqueio de spoofing `X-Forwarded-For`); rodar todas as suítes do monorepo (`api`, `worker`, `docs/contracts`, `ml`, `game`), registrar métricas/evidências reais em `docs/sprints/sprint-04.md` e abrir PR `sprint/04-spring-api-scale` → `main`.
  - *Validação:* `8/8` containers `(healthy)`, E2E completo via Nginx aprovado (SSE `QUEUED→PROCESSING→COMPLETED`, dedup `6,09 ms`, chart HIT `2,45–3,83 ms`, rebuild pós-flush sem cache parcial, `429` anti-spoofing) e **261/261** testes do monorepo aprovados sem *skips*.
  - *Estimativa:* 2h

---

## Definition of Done & Conferência da Sprint 4

Antes de abrir a PR `sprint/04-spring-api-scale` → `main`, todas as verificações abaixo deverão ser executadas com sucesso e registradas no fechamento desta sprint:

| Camada / Verificação | Comando Reproduzível | Critério de Aprovação |
| :--- | :--- | :--- |
| **API Java 21 / Spring Boot 3 (`api`)** | `.\api\mvnw.cmd -f api\pom.xml -B test` | 100% PASS (JUnit 5 + MockMvc + `FlywayMigrationContractTest` `V1`/`V2` + `ResonantiaPropertiesTest`) |
| **Worker & Contratos (`worker`, `docs/contracts`)** | `docker run --rm resonantia-worker:test pytest -v` + `test_encounter_chart_contract.py` | Zero regressões na integração `XADD → worker → PG/Redis` |
| **ML (`ml`) & Godot 4 Headless (`game`)** | `pytest` em `ml` + `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` | Zero regressões nas camadas existentes |
| **Full Stack Docker Compose (`--scale worker=4`)** | `docker compose up -d --build --scale worker=4` + smoke E2E via Nginx (`:3000/api/...`) | Upload atômico pós-commit, SSE sem race/schema drift, dedup SHA-256 `< 25ms`, ZSET sem cache parcial e `429` anti-spoofing comprovados |

---

## Fechamento da Sprint 4 — Evidências Reais & Conferência do Monorepo

- **Data do fechamento:** 2026-12-05

### 1. Validação Integrada End-to-End (`docker compose up -d --build --scale worker=4`)
- **Containers saudáveis (`8/8`):** `postgres:16-alpine`, `redis:7-alpine`, `api` (startup em `2,93 s`, zero erros em log), `web` (Nginx `1.27-alpine`) e `4` réplicas `worker` (`worker-1` a `worker-4`), todos `(healthy)`.
- **Flyway V1 & V2 no PostgreSQL 16:** `version=1 ("initial schema", success=t)` e `version=2 ("sprint4 indexes and guards", success=t)`; `EXPLAIN` confirmado com `Index Scan using idx_runs_track_player_best` após `CAST(:sha256 AS CHAR(64))` e guarda `uq_analysis_jobs_active_track` validada contra duplicação concorrente e liberação pós-`FAILED`.
- **Healthcheck via Proxy Nginx (`http://localhost:3000/api/health`) e API (`http://localhost:8080/api/health`):** ambos retornando `200 UP` (`4,13 ms` via Nginx).
- **Fluxo Real Multi-Formato & SSE (`WAV`, `MP3`, `OGG` via Nginx):**
  - Upload `WAV` retornou `202 Accepted` com `X-RateLimit-Limit: 5` e `X-RateLimit-Remaining: 4`.
  - Stream SSE `GET /api/jobs/{jobId}/stream` via Nginx (`X-Accel-Buffering: no`, `Cache-Control: no-cache`) entregou em tempo real a sequência completa **`QUEUED → PROCESSING → COMPLETED`** em schema único `camelCase` (`JobStatusEventDto`) e encerrou automaticamente no estado terminal (`processingMs = 64 ms`).
  - As 3 faixas (`WAV`, `MP3`, `OGG`) foram distribuídas entre **3 workers distintos** (`worker-f13558aec6f9`, `worker-e9fcdf720c12`, `worker-68169c7ab622`).
- **Deduplicação SHA-256 & Cache-Aside de Beatmaps:**
  - Reupload do `WAV` retornou `200 OK` (`deduplicated=true`, `cacheHit=true`) em **`6,09 ms`** (meta `< 25 ms`).
  - `GET /api/tracks/{sha256}/chart` validado contra `encounter-chart.v1.schema.json` (Draft 2020-12): `X-Cache: HIT` inicial em **`3,83 ms`**, `X-Cache: MISS` pós-`DEL` no Redis em **`6,64 ms`**, e `X-Cache: HIT` reaquecido em **`2,45 ms`** (meta `< 20 ms`).
- **Leaderboard Dual-Write (`POST /runs` & `GET /leaderboard`) & Proteção Contra Cache Parcial:**
  - Submissões `Alpha (85k)`, `Beta (95k)`, `Gamma (70k)`, `Alpha (60k → personalBest=false, bestScore=85k, rank=2)` e `Alpha (99k → personalBest=true, rank=1)` validadas com `GET /leaderboard` (`X-Cache: HIT`) em **`16,79 ms`**.
  - Após `DEL` de todas as chaves do leaderboard no Redis, a submissão de `Delta (50k)` reconstruiu o ranking completo a partir do PostgreSQL retornando **`rank = 4`** e **`totalPlayers = 4`** (zero corrupção de cache parcial).
- **Rate Limiter `429 Too Many Requests`, Anti-Spoofing & Validação Binária (`415`):**
  - 5º upload com conteúdo falso retornou `415 Unsupported Media Type` (`X-RateLimit-Remaining: 0`).
  - 6º upload enviando header forjado `X-Forwarded-For: 203.0.113.254` foi bloqueado com **`429 Too Many Requests`** (`application/problem+json`, `Retry-After >= 1`) graças à priorização de `X-Real-IP` do Nginx, mantendo `GET /api/tracks/{sha256}/chart` em `200 OK`.

### 2. Conferência Final das Suítes do Monorepo (**261/261** Testes Passando)

| Camada / Verificação | Comando Executado | Resultado |
| :--- | :--- | :---: |
| **API Java 21 / Spring Boot 3 (`api`)** | `.\api\mvnw.cmd -f api\pom.xml -B test` | **84/84 PASS** (`10,12 s`) |
| **Worker Python 3.12 / PyTorch CPU (`worker`)** | `docker run --rm resonantia-worker:test pytest -v` | **70/70 PASS** (`5,95 s`) |
| **Contrato `EncounterChart JSON v1` (`docs/contracts`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-worker:test pytest -v -p no:cacheprovider /repo/docs/contracts/test_encounter_chart_contract.py` | **11/11 PASS** (`2,13 s`) |
| **ML Python 3.12 / PyTorch CPU (`ml`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-ml:test pytest -v` | **90/90 PASS** (`15,46 s`) |
| **Godot 4.7.2 Headless (`game`)** | `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` | **6/6 PASS** |

### 3. Fronteira Registrada para a Sprint 5 (Godot 4: Arena, Sync & Cavaleiro)
1. **API REST/SSE pronta para integração futura (Sprint 7):** todos os contratos `POST /api/tracks`, `GET /api/jobs/{jobId}/stream` (`JobStatusEventDto` em `camelCase`), `GET /api/tracks/{sha256}/chart` (`EncounterChart JSON v1`), `POST /api/tracks/{sha256}/runs` e `GET /api/tracks/{sha256}/leaderboard` estão estáveis e disponíveis via Nginx em `/api/...`.
2. **Telemetria pós-partida para `POST /runs`:** a Godot 4 deve emitir no fechamento da partida o objeto de telemetria (`telemetryJson` como objeto JSON `<= 16 KB`) junto a `score`, `accuracy` (`0.00–100.00`), `maxCombo`, `perfectCount`, `greatCount` e `offBeatCount`, compatível 1:1 com `SubmitRunRequest`.
3. **Normalização de áudio na Web (adendo da Sprint 1):** na Sprint 5 validar calibração de offset em ms (`CALIBRATE AUDIO`), ganho uniforme na reprodução Web Single-Thread (`PLAYBACK_TYPE_DEFAULT`) e julgamento `PERFECT ±45ms / GREAT ±90ms / OFF-BEAT`.
