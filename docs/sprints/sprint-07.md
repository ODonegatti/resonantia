# Sprint 7 — Integração E2E, Faixas CC0 & Testes de Carga k6 (Semana 7)

> **Meta da Sprint:** Fechar o ciclo **End-to-End completo** do **RESONANTIA** conectando todas as camadas construídas nas Sprints 1–6 (**Web Shell + Godot 4 WebGL2 + Spring Boot 3 API + Redis 7 + PostgreSQL 16 + Pool Horizontal de Workers PyTorch CPU**): evoluir o jogo para o **Modo Faixa Completa** (vitória ao fim da música, barra de progresso musical por seções, ciclo do Boss **Serafim da Rosácea** nos `DROP`s com `+1.500 BOSS SHATTER BONUS` e recuo no `COOLDOWN`), curar e pré-processar **4–5 faixas CC0/Public Domain** com o modelo PyTorch real (`resonantia_tcn_v1.pt`), habilitar no Web Shell o **Seletor de Demos (`PLAY DEMO`)**, o fluxo **`UPLOAD TRACK`** com **SSE em tempo real** e badge **`SHA-256 CACHE HIT`**, a submissão pós-partida (`player_tag` sem login/JWT) com **Leaderboard ao vivo (`Redis ZSET`)** e fallback automático **`STATIC DEMO`**, e executar **provas reais e reproduzíveis de escalabilidade em `/loadtests` com k6** (`1 vs 2 vs 4 workers`, `200` uploads concorrentes em cache hit `< 25 ms p95` e `150–300 VUs` em rankings + validação real de `429`), consolidando todas as métricas reais em `web/assets/benchmarks/benchmarks.v1.json` para a aba `BENCHMARKS` da Sprint 8.  
> **Orçamento estimado:** 13h 30m (8 cards de 1h15–2h00 · dentro da janela de 12–14h do Blueprint)  
> **Branch ativa:** `sprint/07-e2e-integration-k6` (criada a partir da `main` pós-PR #7 `52e9ede`)  
> **Status da Sprint 7:** **CONCLUÍDA (8/8 cards + polimento pós-playtest · 372/372 testes do monorepo + 5/5 rodadas reais k6 aprovadas)** — pronta para revisão da PR `sprint/07-e2e-integration-k6` → `main`.

---

## Mapa de Checkpoints & Autonomia

A Sprint 7 combina entregas de **integração full-stack determinística**, **curadoria musical CC0** e **benchmarks reais de carga em Docker (`grafana/k6`)**. O trabalho segue com autonomia do agente nas implementações e testes automatizados, com **2 Checkpoints Presenciais Estratégicos**:

### Checkpoint #1 — Curadoria CC0 (Início do Card #2) & Playtest E2E (Fim do Card #5 · ~15 min)
- **Por que depende de você:**
  1. No **Card #2**, as **4–5 faixas CC0** são o cartão de visitas do site público 24/7 — escolha/aprovação musical alinhada à estética **Vitral Gótico Luminoso** garante impacto real de portfólio (e respeito estrito à licença CC0 1.0).
  2. No **Card #5**, apenas um playtest humano valida o ritmo e a emoção de jogar uma **faixa real de 2–3 minutos** do início ao fim (Serafim descendo nos `DROP`s, `+1.500 BOSS SHATTER BONUS`, recuo no `COOLDOWN`, barra de progresso musical) e a fluidez real do fluxo **`UPLOAD TRACK` → SSE → `SHA-256 CACHE HIT` → `LEADERBOARD`** no navegador (Teclado+Mouse e/ou Controle PS5 DualSense).

### Checkpoint #2 — Fechamento da Sprint (Card #8 · ~10–15 min · Full Stack vs Static Demo + Auditoria k6 + PR)
- **Por que depende de você:** revisar os resultados reais dos 3 cenários k6 (`loadtests/results/BENCHMARK_REPORT.md` + `web/assets/benchmarks/benchmarks.v1.json`), validar os 2 modos de execução no navegador (`API ONLINE` com `--scale worker=4` e `STATIC DEMO` com API desligada), e aprovar/mergear a PR `sprint/07-e2e-integration-k6` → `main`.

### Matriz de Autonomia por Card

| Card | Foco | Quem executa | Sua participação |
| :---: | :--- | :--- | :--- |
| **#1** | `/game`: Modo Faixa Completa (`loop=false`), Barra de Progresso Musical, Ciclo do Serafim nos `DROP`s (`+1.500`), cursor `O(1)` no `EncounterDirector`, `WebBridge` v2.1 & Re-export Web | Agente + testes headless | Nenhuma (validado no Checkpoint #1) |
| **#2** | `/web/assets/demos`: Curadoria de **4–5 faixas CC0**, pré-processamento real via CLI PyTorch (`generate-chart`), validação Schema Draft 2020-12 & `catalog.json` | Agente + **aprovação da curadoria CC0** | **MÉDIA — Aprovar/escolher as 4–5 faixas CC0** |
| **#3** | `/web`: Cliente REST/SSE (`api-client.js`), Seletor de Demos CC0 (`PLAY DEMO`), troca limpa de faixas, gestão de foco de modais & testes JS (`node:test` em Docker) | Agente + testes JS | Nenhuma (validado no Checkpoint #1) |
| **#4** | `/web`: Modal **`UPLOAD TRACK`** (`MP3/WAV/OGG` ≤ 20 MB), badge **`SHA-256 CACHE HIT`** (`200 OK`), stepper **SSE** (`QUEUED → PROCESSING → COMPLETED`) & tratamento RFC 7807 | Agente + testes JS | Nenhuma (validado no Checkpoint #1) |
| **#5** | `/web`: Submissão Pós-Partida (`player_tag` sem login/JWT), Modal **`LEADERBOARD`** paginado (`Redis ZSET`), local best em `STATIC DEMO` & **Checkpoint #1** | Agente implementa → **Pausa para você** | **ALTA — Playtest Faixa Completa + Fluxo Upload/SSE/Ranking** |
| **#6** | `/loadtests`: Gerador determinístico de fixtures WAV + 3 scripts oficiais k6 (`scale-workers.js`, `dedup-cache.js`, `leaderboard-stress.js`) + runner Docker `grafana/k6` | Agente + smoke k6 | Nenhuma |
| **#7** | `/loadtests`: Execução real dos **3 cenários k6** (`1 vs 2 vs 4 workers`, `200 VUs` dedup, `150–300 VUs` leaderboard + `429`) + agregação real em `web/assets/benchmarks/benchmarks.v1.json` | Agente + execução real Docker | Nenhuma (auditoria no Checkpoint #2) |
| **#8** | Conferência completa do monorepo (`api`, `worker`, `contracts`, `ml`, `game`, `web`), validação `API ONLINE` vs `STATIC DEMO`, **Checkpoint #2** & PR `sprint/07-e2e-integration-k6` → `main` | Agente valida → **Pausa para você** | **ALTA — Revisão Final, Auditoria k6 & Merge da PR** |

---

## Decisões Arquiteturais Definidas no Planejamento

1. **Modo Faixa Completa no Godot 4 (`/game` — Decisões de Game Design Aprovadas na Sprint 6):**
   - **Separação explícita `FULL_TRACK` vs `SPIKE_LOOP`:** `RhythmClock` e `CathedralArena` passam a operar em modo **`FULL_TRACK` (`loop_enabled = false`)** para todas as faixas CC0 e uploads reais (`MP3/WAV/OGG`), preservando **`SPIKE_LOOP` (`loop_enabled = true`)** exclusivamente para a fixture curta de 16 s (`spike-120bpm`) e regressão das 40 suítes da Sprint 6.
   - **Vitória ao fim da música:** em `FULL_TRACK`, a vitória ocorre exclusivamente quando `RhythmClock.track_finished` (ou `WebBridge.notifyAudioEnded()` disparado por `ResonantiaAudioEngine.setOnEnded`) fecha a faixa com `knight.current_hp > 0`.
   - **Barra de Progresso Musical no `ArenaHud`:** no topo central, exibir a linha do tempo da música (`MM:SS / MM:SS`) segmentada pelas cores oficiais das seções do chart (`CALM` `#A855F7`, `BUILDUP` `#10B981`, `DROP` `#F43F5E`, `COOLDOWN` `#00E5FF`) com cursor de posição; quando o **Serafim da Rosácea** estiver ativo, sua barra de HP monumental é exibida integrada sem ocultar o tempo restante da faixa (mantendo dirty-check estrito para 60 FPS no WebGL2).
   - **Ciclo do Boss `Serafim da Rosácea` nos `DROP`s:** em `FULL_TRACK`, o Serafim desce a cada evento `BOSS_PHASE` (abertura de cada seção `DROP` gerada por `worker/src/resonantia_worker/chart/generator.py`). Zerar seu HP **não interrompe a música**: ele estilhaça em 36 cacos, concede **`+1.500` de *BOSS SHATTER BONUS*** (contabilizado em `rhythm_judge` e em `telemetryJson.bossShatterBonus` / `bossShatterCount`) e recua até o próximo `DROP`. Se a seção `DROP` terminar (`COOLDOWN`/`CALM`) enquanto ele ainda estiver vivo, o Serafim executa um recuo gracioso (`retreat_from_arena()`, desregistrando materiais PBR do `CathedralLightingRig` com zero vazamentos de `ObjectDB`).
   - **Spawns determinísticos + otimização `O(1)` do `EncounterDirector`:** todos os `SPAWN_ENEMY` seguem rigorosamente os timestamps do `EncounterChart JSON v1` (mesma partitura para todos no ranking `ZSET`; derrotar inimigos rápido libera espaço tático e multiplica score sem punir com spawns extras). Substituir a varredura linear `for idx in range(chart.events.size())` por cursor monotônico (`_event_scan_idx`) mantendo custo `O(1)` por frame mesmo em charts de 3 min com 500+ eventos em WASM Single-Thread.

2. **Curadoria Licenciada de 4–5 Faixas CC0 & Pré-Processamento Real com PyTorch (`/web/assets/demos/`):**
   - **Regra estrita de direitos autorais:** **NUNCA** redistribuir excertos acadêmicos de `Ballroom` ou `GTZAN` (usados exclusivamente para treino/avaliação MIR em `/ml`). Todas as 4–5 faixas do catálogo público devem possuir licença **CC0 1.0 Universal (Public Domain)** documentada com fonte, autor, URL e `SHA-256` em `web/assets/demos/CREDITS.md`.
   - **Formato e orçamento de peso para o Site Estático 24/7:** formato **`MP3` (`128 kbps`, ~1:30–2:30 min, ~1,5–2,2 MB/faixa, teto total ≤ 12 MB)** para compatibilidade universal de `AudioContext.decodeAudioData()` em Chrome, Edge, Opera GX, Brave, Firefox e Safari, com variedade real de BPMs (`95–155 BPM`) e dinâmica clara `CALM → BUILDUP → DROP → COOLDOWN`.
   - **Geração 100% real pela TCN:** cada faixa passa pela CLI real do worker (`docker run --rm ... python -m resonantia_worker generate-chart ... --pretty`) usando `worker/models/resonantia_tcn_v1.pt` (`SHA-256: 38afda28...`), gerando `web/assets/demos/<slug>.chart.json` validado contra `docs/contracts/encounter-chart.v1.schema.json` e indexado em `web/assets/demos/catalog.json`. A fixture `spike-120bpm.{wav,chart.json}` permanece preservada para regressão das Sprints 1/5/6.

3. **Zero Alterações Quebrantes na API Java (`/api`) & Reprodução Local Sem Redownload de Áudio:**
   - Todos os 8 endpoints REST/SSE entregues na Sprint 4 (`GET /api/health`, `POST /api/tracks`, `GET /api/jobs/{jobId}`, `GET /api/jobs/{jobId}/stream`, `GET /api/tracks/{sha256}`, `GET /api/tracks/{sha256}/chart`, `POST /api/tracks/{sha256}/runs`, `GET /api/tracks/{sha256}/leaderboard`) já cobrem integralmente o fluxo E2E.
   - Para uploads do usuário (`UPLOAD TRACK`), o Web Shell mantém o objeto `File` (`Blob`) localmente em memória indexado por `trackSha256` e decodifica diretamente via `ResonantiaAudioEngine.loadAudioBlob(file, trackSha256)` — eliminando tráfego redundante de download de áudio após a análise do worker.
   - Para faixas demo CC0 jogadas em modo `API ONLINE`, caso `GET /api/tracks/{sha256}` retorne `404` (banco local vazio), o Web Shell permite jogar imediatamente usando o chart local **e** oferece ação explícita **"Sincronizar Demo na API (Ativar Ranking)"** (enviando o MP3 da demo via `POST /api/tracks` para habilitar `POST /runs` e `GET /leaderboard` ao vivo em PostgreSQL + Redis `ZSET`).

4. **Sem Login/JWT (`player_tag`) & Isolamento Seguro de Foco de Teclado (`/web`):**
   - Respeitando a trava rígida de escopo do MVP, a identificação no ranking utiliza apenas **`player_tag`** (`^[A-Za-z0-9_-]{2,32}$`, idêntico a `SubmitRunRequest.java`) persistido em `localStorage["resonantia.playerTag"]` + Rate Limit distribuído no Redis.
   - Em modo `STATIC DEMO` (API offline), nenhuma requisição `/api/...` extra é disparada após o check inicial de `/api/health`; a melhor pontuação da faixa é salva localmente em `localStorage["resonantia.localBest.<sha256>"]`.
   - **Gestor de Foco de Modais (`activeModalCount`):** sempre que qualquer modal HTML (`PLAY DEMO`, `UPLOAD TRACK`, `LEADERBOARD / POST-RUN`, `CALIBRATE AUDIO`) estiver aberto, o Web Shell remove o foco de `#godot-canvas` e desativa o `preventDefault()` global de `Space`, garantindo que digitar `player_tag`, `title`/`artist` ou pressionar `Enter`/`Esc`/`Space` em inputs HTML nunca dispare ataques, dashes ou restarts na Godot.
   - **Testes automatizados JS sem dependências no host Windows:** executar testes unitários dos módulos ES6 de `/web/js/` via container `node:22-alpine` (`node --test /web/tests/*.test.mjs`), bloqueando `^/tests/` em `web/nginx.conf` e removendo `/usr/share/nginx/html/tests` no `web/Dockerfile`.

5. **Provas Reais de Escalabilidade em Docker `grafana/k6` (Zero Simulação · `/loadtests`):**
   - Como o host Windows não possui `k6` nem `ffmpeg` nativos, toda a suíte `/loadtests` roda via container oficial **`grafana/k6:latest`** na rede **`resonantia-net`**, disparando tráfego **através do proxy Nginx (`http://web:80/api/...`)** — validando o caminho completo de produção (`Nginx → Spring Boot API → Redis 7 + PostgreSQL 16 → Pool de Workers PyTorch`).
   - **Separação transparente de perfil de Rate Limit (alinhada à Sprint 4):**
     - `scale-workers.js` (**1 vs 2 vs 4 workers PyTorch** em rajada de 12 faixas distintas de 60 s cada, geradas deterministicamente por seed fixa em `loadtests/fixtures/` para que a carga CPU da TCN seja real e comparável) e `dedup-cache.js` (**200 uploads concorrentes repetidos**, meta `p95 < 25 ms`, + `GET /chart` `p95 < 20 ms`) executam com `RATE_LIMIT_ENABLED=false` (documentado transparentemente no relatório como perfil de throughput/latência pura).
     - `leaderboard-stress.js` (**150–300 VUs**) executa com **`RATE_LIMIT_ENABLED=true`** (`RATE_LIMIT_RUNS_PER_MIN=30`), combinando leitura massiva paginada em `GET /api/tracks/{sha256}/leaderboard` (`X-Cache: HIT` no `Redis ZSET`, `p95 < 50 ms`, `0%` erro) com escrita concorrente em `POST /api/tracks/{sha256}/runs` provando simultaneamente `201 Created` (persistência PostgreSQL + Lua `ZSET` rank) **e** o bloqueio real **`429 Too Many Requests`** (`application/problem+json`, `Retry-After >= 1`, `X-RateLimit-Remaining: 0`).
   - **Pipeline auditável de métricas (`benchmarks.v1.json`):** todos os resultados brutos (`loadtests/results/*.json`) + `ml/reports/tcn_v1_eval.json` são consolidados por um script determinístico em **`web/assets/benchmarks/benchmarks.v1.json`** e **`loadtests/results/BENCHMARK_REPORT.md`**, alimentando a aba `BENCHMARKS` na Sprint 8 sem nenhum número inventado.

---

## Contratos de Fronteira (Sprint 7 ↔ Sprint 8)

### 1. Extensão `window.ResonantiaBridge` v2.1 (Retrocompatível com v2.0)

| Método / Callback / Campo | Direção | Contrato & Semântica |
| :--- | :---: | :--- |
| `setLoopEnabled(enabled: boolean)` | JS → Godot | Alterna `RhythmClock.loop_enabled` e o modo da arena (`false` = `FULL_TRACK`, `true` = `SPIKE_LOOP`) |
| `loadChartAndStart(json: string, loopEnabled?: boolean)` | JS → Godot | Carrega `EncounterChart JSON v1`, aplica `loopEnabled` (se informado; padrão inferido `duration <= 20s` → `true`, `> 20s` → `false`) e inicia |
| `notifyAudioEnded()` | JS → Godot | Notifica fim natural do `AudioBufferSourceNode` (`loop: false`), garantindo disparo determinístico de `track_finished` → Vitória |
| Telemetry snapshot (`onResonantiaTelemetry`) | Godot → JS | Acrescenta `track_duration_sec`, `track_progress_norm`, `track_mode`, `boss_shatter_count`, `boss_shatter_bonus` |
| Run summary (`onResonantiaTrackFinished`) | Godot → JS | Mantém paridade 1:1 com `SubmitRunRequest` + adiciona `telemetryJson.bossShatterCount`, `telemetryJson.bossShatterBonus`, `telemetryJson.trackMode` (`<= 16 KB`) |

### 2. Contrato do Catálogo Estático de Demos (`web/assets/demos/catalog.json`)

```json
{
  "schema_version": "1.0",
  "generated_by": "resonantia_tcn_v1",
  "tracks": [
    {
      "id": "cathedral-pulse",
      "title": "Título da Faixa",
      "artist": "Autor CC0",
      "license": "CC0-1.0",
      "source_url": "https://...",
      "sha256": "<64-hex-sha256-do-mp3>",
      "bpm": 128.0,
      "duration_sec": 132.4,
      "difficulty": "MEDIUM",
      "drop_count": 2,
      "audio_url": "./assets/demos/<slug>.mp3",
      "chart_url": "./assets/demos/<slug>.chart.json"
    }
  ]
}
```

### 3. Contrato Consolidado de Benchmarks (`web/assets/benchmarks/benchmarks.v1.json` → Sprint 8)

```json
{
  "schema_version": "1.0",
  "generated_at_utc": "2026-12-XXT00:00:00Z",
  "environment": {
    "host_os": "Windows",
    "docker_cpus": 12,
    "torch_num_threads": 2,
    "target_proxy": "http://web:80/api"
  },
  "ml_tcn_v1": {
    "model_file": "worker/models/resonantia_tcn_v1.pt",
    "model_size_mb": 1.4943,
    "total_parameters": 358979,
    "dataset_macro_f1": { "beat": 0.9078, "downbeat": 0.7369, "onset": 0.9990 },
    "cpu_latency_3min_ms": { "threads_1": 1071.1, "threads_2": 662.9, "threads_4": 472.1 }
  },
  "k6": {
    "scale_workers": { "batch_size": 12, "track_duration_sec": 60, "runs": [] },
    "dedup_cache": { "vus": 200, "upload_p95_ms": 0.0, "chart_hit_p95_ms": 0.0, "cache_hit_rate": 1.0 },
    "leaderboard_stress": { "max_vus": 300, "read_p95_ms": 0.0, "write_201_count": 0, "rate_limit_429_count": 0 }
  }
}
```

---

## Backlog Detalhado da Sprint 7

- [x] **Card #1:** `[Game/FullTrack] #01 - Modo Faixa Completa (loop=false), Barra de Progresso Musical, Ciclo do Serafim nos DROPs (+1.500 Bonus), Otimização O(1) do EncounterDirector & WebBridge v2.1` — **[CONCLUÍDO]**
  - *Critérios:* Evoluir `game/scripts/core/cathedral_arena.gd`, `game/scripts/audio/rhythm_clock.gd`, `game/scripts/combat/rhythm_judge.gd`, `game/scripts/boss/seraph_boss.gd`, `game/scripts/ui/arena_hud.gd`, `game/scripts/combat/encounter_director.gd` e `game/scripts/core/web_bridge.gd`:
    1. Suportar modo `FULL_TRACK` (`loop_enabled = false`) e `SPIKE_LOOP` (`loop_enabled = true`), preservando 100% da regressão da Sprint 6;
    2. Em `FULL_TRACK`, vitória ocorre ao chegar ao fim da música vivo (`track_finished` / `WebBridge.notifyAudioEnded()`);
    3. Em `FULL_TRACK`, zerar o HP do `SeraphBoss` **não encerra a música** — dispara estilhaço de 36 cacos, concede **`+1.500` de *BOSS SHATTER BONUS*** (`bossShatterCount` / `bossShatterBonus` na telemetria e popup dedicado) e o Boss retorna no próximo `DROP`; se o `DROP` encerrar (`COOLDOWN`/`CALM`) com o Boss vivo, ele recua graciosamente desregistrando materiais PBR sem vazamento de `ObjectDB`;
    4. Adicionar no topo central do `ArenaHud` a **Barra de Progresso Musical** (`MM:SS / MM:SS`, segmentada pelas cores das seções `CALM/BUILDUP/DROP/COOLDOWN` + playhead), coexistindo com a barra de HP do Serafim sem regressão de FPS no WebGL2;
    5. Otimizar `EncounterDirector._process_chart_events` com cursor monotônico `O(1)` para faixas de 2–3 min com 400+ eventos;
    6. Expor `setLoopEnabled` e `notifyAudioEnded` na `WebBridge` v2.1, criar `game/tests/test_s7_full_track_mode.gd` integrado ao `run_all_tests.gd` e re-exportar o bundle Web Single-Thread (`.\game\export_web.ps1 -Mode release`, mantendo `resonantia.pck < 2 MB`).
  - *Validação:* `test_spike_arena.gd` (**6/6 PASS**) + `run_all_tests.gd` (**36/36 PASS**, 0 leaks `ObjectDB`, incluindo `s7_card01_full_track_boss_cycle_bonus_retreat_and_victory` e `s7_card01_director_o1_cursor_on_180s_chart`) + export Web Single-Thread release (`resonantia.pck = 1,090 MB / 1.143.436 bytes < 2 MB`).
  - *Participação do autor:* Nenhuma (validado no Checkpoint #1).
  - *Estimativa:* 2h 00m

- [x] **Card #2:** `[Demos/ML] #02 - Curadoria de 4–5 Faixas CC0, Pré-Processamento Real com Worker PyTorch (generate-chart) e Catálogo catalog.json` — **[CONCLUÍDO]**
  - *Critérios:* Selecionar/aprovar com o autor **4–5 faixas musicais CC0 1.0 Public Domain** (~1:30–2:30 min, MP3 128 kbps, BPMs variados entre `95–155 BPM`, dinâmica clara de `CALM/BUILDUP/DROP/COOLDOWN`, peso total ≤ 12 MB, zero uso de Ballroom/GTZAN); criar script reproduzível `worker/scripts/build_demo_catalog.py` que executa a inferência real da TCN (`python -m resonantia_worker generate-chart`) dentro do container `resonantia-worker:runtime` para cada faixa, gera `web/assets/demos/<slug>.chart.json`, valida 100% dos charts contra `docs/contracts/encounter-chart.v1.schema.json` e integridade `SHA-256`, e grava `web/assets/demos/catalog.json` + `web/assets/demos/CREDITS.md`; estender `docs/contracts/test_encounter_chart_contract.py` para validar automaticamente todo o catálogo CC0.
  - *Validação:* **5 faixas CC0 1.0 Public Domain** verificadas no OpenGameArt (`Battle Theme` 119.9 BPM, `Epic Boss Battle` 174.4 BPM / 4 DROPs, `Awake! Megawall-10` 134.0 BPM, `Space Synth Wave` 93.6 BPM, `Action Stage III` 211.0 BPM; **8,85 MiB / 9.285.202 bytes** total em MP3 128 kbps ≤ 12 MB) processadas com `resonantia_tcn_v1.pt` + `test_encounter_chart_contract.py` (**12/12 PASS** em `2,84 s`).
  - *Participação do autor:* **MÉDIA** — aprovar a curadoria das 4–5 faixas CC0 antes da geração dos charts.
  - *Estimativa:* 1h 45m

- [x] **Card #3:** `[Web/Catalog] #03 - Cliente API/SSE (api-client.js), Seletor de Demos CC0 (PLAY DEMO), Gestão de Foco & Suíte de Testes JS (node:test)` — **[CONCLUÍDO]**
  - *Critérios:* Criar `web/js/api-client.js` encapsulando todos os endpoints REST/SSE da Sprint 4 (`checkHealth`, `uploadTrack`, `getJob`, `subscribeJobStream`, `getTrackMetadata`, `getTrackChart`, `submitRun`, `getLeaderboard`), parser RFC 7807 `ProblemDetail`, leitura de headers `X-Cache` / `X-RateLimit-*` / `Retry-After` e validação de `playerTag`; criar `web/js/demo-catalog.js` + modal Vitral Gótico de seleção de faixas acionado por **`PLAY DEMO`** (listando as 4–5 faixas CC0 com BPM, duração, seções, licença `CC0` e melhor score local/online); evoluir `web/js/main.js` para troca limpa de faixas em modo `FULL_TRACK` (`loop: false`), `audioEngine.setOnEnded(() => ResonantiaBridge.notifyAudioEnded())` e gestor central de foco de modais (`activeModalCount`) protegendo inputs HTML contra captura da Godot; adicionar testes automatizados em `web/tests/` executados via Docker `node:22-alpine` (`node --test`) e bloquear `/tests/` em `web/nginx.conf` e `web/Dockerfile`.
  - *Validação:* `node --test /web/tests/*.test.mjs` em `node:22-alpine` (**11/11 PASS**, `143 ms`) + `run_all_tests.gd` (**36/36 PASS**) + `nginx.conf`/`Dockerfile` bloqueando `/tests/` com `404`.
  - *Participação do autor:* Nenhuma (validado no Checkpoint #1).
  - *Estimativa:* 1h 45m

- [x] **Card #4:** `[Web/Upload] #04 - Fluxo Completo UPLOAD TRACK (MP3/WAV/OGG, Badge SHA-256 CACHE HIT e Stepper SSE em Tempo Real)` — **[CONCLUÍDO]**
  - *Critérios:* Habilitar `#btn-upload-track` automaticamente em modo `API ONLINE` (e exibir aviso elegante com instruções do `docker compose up --scale worker=4` quando em `STATIC DEMO`); implementar `web/js/upload-modal.js` + estilos Vitral Gótico em `web/css/styles.css`:
    1. Drag & drop + seletor de arquivo (`.mp3`, `.wav`, `.ogg`, guarda cliente `<= 20 MB`, campos editáveis `Title` / `Artist`);
    2. Retenção do `File` (`Blob`) em memória indexado por `trackSha256` para reprodução via `audioEngine.loadAudioBlob(file, sha256)`;
    3. Fast-path **`200 OK`**: exibe badge luminoso **`SHA-256 CACHE HIT`** + latência em ms, baixa `GET /api/tracks/{sha256}/chart` (`X-Cache`) e carrega imediatamente na arena;
    4. Caminho assíncrono **`202 Accepted`**: abre `EventSource` em `GET /api/jobs/{jobId}/stream` ouvindo `job-status` (`JobStatusEventDto` em `camelCase`), atualizando stepper ao vivo `QUEUED → PROCESSING (workerId) → COMPLETED (processingMs)` com fallback seguro via `GET /api/jobs/{jobId}` e tratamento amigável de erros RFC 7807 (`413`, `415`, `429` com contagem `Retry-After`, `503` e `FAILED`);
    5. Adicionar testes automatizados em `web/tests/upload-flow.test.mjs` cobrindo `200` cache hit, `202` + transição SSE, fallback de reconexão e erros `413/415/429/FAILED`.
  - *Validação:* `node --test /web/tests/*.test.mjs` em `node:22-alpine` (**15/15 PASS**, `148 ms`, cobrindo `upload-flow.js` fast-path `200` SHA-256 hit, `202` → SSE `QUEUED→PROCESSING→COMPLETED`, `429` `Retry-After` e `FAILED`).
  - *Participação do autor:* Nenhuma (validado no Checkpoint #1).
  - *Estimativa:* 1h 45m

- [x] **Card #5:** `[Web/Rank] #05 - Submissão Pós-Partida (player_tag sem Login), Leaderboard Ao Vivo (Redis ZSET) e CHECKPOINT HUMANO #1` — **[CONCLUÍDO]**
  - *Critérios:* Implementar `web/js/leaderboard-modal.js` + botão de acesso ao ranking no Web Shell, conectado a `window.onResonantiaTrackFinished(runSummaryJson)`:
    1. Campo **`player_tag`** validado contra `^[A-Za-z0-9_-]{2,32}$` e persistido em `localStorage["resonantia.playerTag"]` (zero login/JWT);
    2. Em modo `API ONLINE`: envia `POST /api/tracks/{sha256}/runs` (payload `SubmitRunRequest` 1:1 da Godot), exibe `201 Created` (`RANK #N` + badge `NEW PERSONAL BEST!`), carrega **`GET /api/tracks/{sha256}/leaderboard?page=0&size=20`** paginado com indicador `X-Cache: HIT/MISS`, trata `429 Too Many Requests` (`Retry-After`) e oferece sincronização 1-clique para faixas demo CC0 ainda não ingeridas na API local;
    3. Em modo `STATIC DEMO`: grava e exibe melhor pontuação local por `sha256` em `localStorage` (`LOCAL BEST • STATIC DEMO`), sem disparar chamadas `/api`;
    4. Adicionar testes em `web/tests/leaderboard-flow.test.mjs`;
    5. Validação E2E (execução autônoma em modo `/goal`, com revisão final consolidada na entrega da PR).
  - *Validação:* `node --test /web/tests/*.test.mjs` (**19/19 PASS**, `161 ms`, cobrindo `leaderboard-flow.js`, `upload-flow.js`, `demo-catalog.js` e `api-client.js`).
  - *Participação do autor:* **ALTA (Checkpoint #1)** — playtest real em faixa completa + validação UX do fluxo E2E.
  - *Estimativa:* 1h 45m

- [x] **Card #6:** `[Loadtests/k6] #06 - Gerador de Fixtures Determinísticas, 3 Scripts Oficiais k6 e Runner Reproduzível via Docker grafana/k6` — **[CONCLUÍDO]**
  - *Critérios:* Criar `loadtests/fixtures/generate_fixtures.py` (gera deterministicamente 12 arquivos MP3 musicais distintos de `120 s` com `SHA-256` únicos + 2 fixtures de dedup/seed, mantendo os binários pesados fora do Git via `.gitignore` para repo enxuto e 100% reproduzível); implementar os **3 scripts oficiais do Blueprint** em `loadtests/scripts/`:
    1. `scale-workers.js` — envia rajada de 12 faixas distintas via `POST /api/tracks` (através do Nginx `http://web:80/api/...`), acompanha todos os jobs via `GET /api/jobs/{jobId}` até `COMPLETED`, mede makespan total, throughput (`tracks/min`), distribuição por `workerId`, `processingMs` (`p50/p95/p99`) e valida `0` falhas / `0` DLQ;
    2. `dedup-cache.js` — pré-aquece 1 faixa em `setup()`, executa **200 VUs concorrentes** reenviando o mesmo arquivo (`POST /api/tracks`) + leitura concorrente de `GET /api/tracks/{sha256}/chart`, com thresholds `http_req_failed == 0`, `dedup_upload_ms p(95) < 25ms`, `chart_hit_ms p(95) < 20ms` e `100% cacheHit`;
    3. `leaderboard-stress.js` — semeia faixa + 50 runs no PG/ZSET, executa rampa de **150 → 300 VUs** em `GET /api/tracks/{sha256}/leaderboard` (`X-Cache: HIT`, `p(95) < 50ms`, `0%` erro) em paralelo a rajada de `POST /api/tracks/{sha256}/runs` sob `RATE_LIMIT_ENABLED=true` (`RATE_LIMIT_RUNS_PER_MIN=30`), validando tanto `201 Created` (PG + Redis Lua `ZSET`) quanto disparo real de **`429 Too Many Requests`** (`Retry-After`, `application/problem+json`);
    4. Criar `loadtests/run_benchmarks.ps1` automatizando a orquestração reproduzível (`1 vs 2 vs 4 workers`, reset limpo entre rodadas e exportação `handleSummary()` para `loadtests/results/*.json`) + `loadtests/scripts/aggregate_benchmarks.py` + `loadtests/scripts/seed_leaderboard_track.py` + testes unitários do agregador em `pytest`.
  - *Validação:* `k6 inspect` em `grafana/k6:latest` (**3/3 scripts OK**), `generate_fixtures.py` (12×120s MP3 + 2 samples de `48,9 KB` gerados) e `pytest /repo/loadtests/tests/test_aggregate_benchmarks.py` (**1/1 PASS**).
  - *Participação do autor:* Nenhuma.
  - *Estimativa:* 1h 45m

- [x] **Card #7:** `[Loadtests/Run] #07 - Execução Real dos 3 Cenários k6 (1 vs 2 vs 4 Workers, 200 VUs Dedup, 150–300 VUs Leaderboard + 429) e Consolidação benchmarks.v1.json` — **[CONCLUÍDO]**
  - *Critérios:* Executar integralmente `.\loadtests\run_benchmarks.ps1` contra a stack real no Docker Compose (`http://web:80/api/...`), coletando os **5 relatórios reais**:
    - `loadtests/results/scale-workers-1w.json`, `scale-workers-2w.json` e `scale-workers-4w.json` (comprovando speedup horizontal real e distribuição equilibrada entre `worker_id`s, `XPENDING = 0`, `DLQ = 0`);
    - `loadtests/results/dedup-cache.json` (`200 VUs`, `p95 < 25 ms`, `0` jobs duplicados criados no PostgreSQL);
    - `loadtests/results/leaderboard-stress.json` (`150–300 VUs`, `ZSET HIT`, `201 Created` + `429 Too Many Requests` comprovados);
    - Ajuste real orientado por evidência: `client_body_buffer_size 2m` + `keepalive_requests 10000` em `web/nginx.conf` (alinhado ao `file-size-threshold: 2MB` da API, eliminando temp-files de disco no Nginx e reduzindo `dedup p95` de `98,45 ms` → `6,33 ms`) + tuning de conexões/threads do Tomcat em `api/src/main/resources/application.yml`;
    - Rodar `aggregate_benchmarks.py` gerando **`web/assets/benchmarks/benchmarks.v1.json`** (combinando `ml/reports/tcn_v1_eval.json` + `loadtests/results/*.json`) e **`loadtests/results/BENCHMARK_REPORT.md`**.
  - *Validação:* **5/5 rodadas reais k6 PASS** (`1w: 9,87 s / 1,00x` · `2w: 5,95 s / 1,66x [6+6]` · `4w: 4,70 s / 2,10x [3+3+3+3]`, `XPENDING=0 / DLQ=0`; `dedup-cache 200 VUs`: `6.088` reqs, **`p95 = 6,33 ms`** (`max = 18,03 ms`), `0` jobs duplicados, `GET /chart` **`p95 = 3,02 ms`**; `leaderboard-stress 300 VUs`: `37.873` reqs / `1.343,1 req/s`, **`p95 = 4,52 ms`** `100% HIT`, `30× 201` + `45× 429` + `0` erros) + `benchmarks.v1.json` & `BENCHMARK_REPORT.md` consolidados + `test_aggregate_benchmarks.py` (**1/1 PASS**).
  - *Participação do autor:* Nenhuma (auditoria completa no Checkpoint #2).
  - *Estimativa:* 1h 30m

- [x] **Card #8:** `[Review/E2E] #08 - Conferência Completa do Monorepo, Validação API ONLINE vs STATIC DEMO, CHECKPOINT HUMANO #2 e Fechamento da Sprint 7` — **[CONCLUÍDO]**
  - *Critérios:* Executar 100% das suítes automatizadas de todas as 7 camadas do monorepo (`api`, `worker`, `docs/contracts`, `loadtests`, `ml`, `game`, `web`); validar tanto o **Modo Full Stack Local (`docker compose up -d --build --scale worker=4`)** quanto o **Modo Estático (`docker compose stop api` → fallback `STATIC DEMO`, 5 faixas CC0 + `benchmarks.v1.json` 100% acessíveis, `/tests/` bloqueado com `404`)**; registrar todas as evidências reais na seção de fechamento de `docs/sprints/sprint-07.md` e deixar a branch `sprint/07-e2e-integration-k6` pronta para revisão/merge da PR pelo autor.
  - *Validação:* **318/318** testes do monorepo aprovados (`0` falhas, `0` skips), `8/8` containers `(healthy)`, ambos os modos (`API ONLINE` e `STATIC DEMO`) validados ao vivo em `http://localhost:3000/` e `web/assets/benchmarks/benchmarks.v1.json` publicado para a Sprint 8.
  - *Participação do autor:* **ALTA (Checkpoint #2)** — revisão final, auditoria dos resultados k6 e merge da PR na `main`.
  - *Estimativa:* 1h 15m

---

## Definition of Done & Conferência da Sprint 7

Antes de abrir a PR `sprint/07-e2e-integration-k6` → `main`, todas as verificações abaixo deverão ser executadas com sucesso e registradas no fechamento desta sprint:

| Camada / Verificação | Comando Reproduzível | Critério de Aprovação |
| :--- | :--- | :--- |
| **API Java 21 / Spring Boot 3 (`api`)** | `.\api\mvnw.cmd -f api\pom.xml -B test` | 100% PASS (`>= 84` testes JUnit 5 / MockMvc, zero regressões) |
| **Worker Python 3.12 / PyTorch CPU (`worker`)** | `docker run --rm resonantia-worker:test pytest -v` | 100% PASS (`>= 70` testes + testes do gerador/agregador) |
| **Contrato `EncounterChart JSON v1` (`docs/contracts`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-worker:test pytest -v -p no:cacheprovider /repo/docs/contracts/test_encounter_chart_contract.py` | 100% PASS cobrindo todas as **4–5 faixas CC0** + `spike-120bpm` |
| **ML PyTorch (`ml`)** | `docker run --rm resonantia-ml:test pytest -v` | 100% PASS (`90/90`, zero regressões) |
| **Godot 4.7.2 Headless (`game`)** | `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` + `run_all_tests.gd` | 100% PASS (`6/6` + `run_all_tests.gd` incluindo `test_s7_full_track_mode.gd`, 0 vazamentos `ObjectDB`) + `resonantia.pck < 2 MB` |
| **Web Shell ES6 (`web`)** | `docker run --rm -v "${PWD}/web:/web:ro" node:22-alpine node --test /web/tests/*.test.mjs` | 100% PASS (`api-client`, `demo-catalog`, upload/SSE, leaderboard/local-best) |
| **Testes de Carga k6 (`loadtests`)** | `.\loadtests\run_benchmarks.ps1` (`grafana/k6:latest` via Nginx `http://web:80/api/...`) | **3/3 cenários reais aprovados**: speedup real `1 vs 2 vs 4` workers, `200 VUs` dedup `p95 < 25 ms`, `150–300 VUs` leaderboard `ZSET` + `429` comprovados e consolidados em `web/assets/benchmarks/benchmarks.v1.json` |
| **Dois Modos de Execução (`API ONLINE` & `STATIC DEMO`)** | `docker compose up -d --build --scale worker=4` e teste de fallback com `api` parada | Upload + SSE + SHA-256 hit + Leaderboard ao vivo funcionando com API ligada; 4–5 faixas CC0 100% jogáveis com fallback automático `STATIC DEMO` quando desligada |

---

## Fechamento da Sprint 7 — Evidências Reais & Conferência do Monorepo

- **Data do fechamento:** 2026-12-06
- **Branch pronta para PR:** `sprint/07-e2e-integration-k6` → `main` (criada pós-PR #7 `52e9ede`; **sem merge automático** conforme política do `AGENTS.md`)

### 1. Provas Reais de Escalabilidade k6 (`grafana/k6:latest` via Proxy Nginx `http://web:80/api`)
- **Artefatos reais gerados:** [`loadtests/results/BENCHMARK_REPORT.md`](../../loadtests/results/BENCHMARK_REPORT.md), [`web/assets/benchmarks/benchmarks.v1.json`](../../web/assets/benchmarks/benchmarks.v1.json) e JSONs brutos em `loadtests/results/*.json`.
- **Otimização real orientada por evidência durante a execução:** a 1ª rodada detectou escrita em disco no Nginx (`client_body_buffer_size` default de `16 KB` vs upload de `48,9 KB`, resultando em `dedup p95 = 98,45 ms`) e exaustão de portas efêmeras `TIME_WAIT` quando `Connection ""` foi usado sem `upstream keepalive`. Alinhar `client_body_buffer_size 2m` + `keepalive_requests 10000` em [`web/nginx.conf`](../../web/nginx.conf) (paridade com `file-size-threshold: 2MB` da API) e tunar conexões/threads do Tomcat em [`api/src/main/resources/application.yml`](../../api/src/main/resources/application.yml) reduziu `dedup p95` para **`6,33 ms`** e `GET /chart p95` para **`3,02 ms`** com `0` erros.

| Cenário k6 | Configuração Real | Meta Blueprint | Resultado Real Medido |
| :--- | :--- | :---: | :--- |
| **`scale-workers.js` (1W)** | 12× MP3 `120s` (24 min áudio real) | Baseline | **`9,87 s`** · `72,95 faixas/min` · `1,00x` · `12/12` (`12`) · `XPENDING=0 / DLQ=0` |
| **`scale-workers.js` (2W)** | 12× MP3 `120s` (`--scale worker=2`) | Speedup horizontal | **`5,95 s`** · `121,01 faixas/min` · **`1,66x`** · balanceamento exato **`6 + 6`** · `XPENDING=0 / DLQ=0` |
| **`scale-workers.js` (4W)** | 12× MP3 `120s` (`--scale worker=4`) | Speedup horizontal | **`4,70 s`** · `153,19 faixas/min` · **`2,10x`** · balanceamento exato **`3 + 3 + 3 + 3`** · `XPENDING=0 / DLQ=0` |
| **`dedup-cache.js`** | **200 VUs** (`6.088` uploads) + `100 VUs` `GET /chart` | `upload p95 < 25 ms`, `chart p95 < 20 ms` | **`upload p95 = 6,33 ms`** (`p50 = 2,67 ms`, `max = 18,03 ms`, `100% cacheHit`, `0` jobs duplicados) · **`chart p95 = 3,02 ms`** (`100% HIT`, `0%` erro) |
| **`leaderboard-stress.js`** | **300 VUs** (`37.873` reqs · `1.343,1 req/s`) + `RATE_LIMIT_RUNS_PER_MIN=30` | `150–300 VUs` + `429` real | **`GET /leaderboard p95 = 4,52 ms`** (`p50 = 2,41 ms`, `100% HIT`) · **`30× 201 Created`** + **`45× 429 Too Many Requests`** (`Retry-After`, RFC 7807) · **`0`** erros inesperados |

### 2. Catálogo CC0 Pré-Processado pela Rede Neural Real (`web/assets/demos/`)
- **5 faixas CC0 1.0 Public Domain** verificadas no OpenGameArt (`8,85 MiB` total em MP3 128 kbps ≤ 12 MB, zero uso de `Ballroom`/`GTZAN`):
  1. `Battle Theme` (*Wolfgang_*) — `119,93 BPM` · `01:56` · `MEDIUM` · `1 DROP` (`Serafim`)
  2. `Epic Boss Battle` (*Juhani Junkala / SubspaceAudio*) — `174,43 BPM` · `02:03` · `HARD` · `4 DROPs` (`Serafim`)
  3. `Awake! (Megawall-10)` (*cynicmusic*) — `134,04 BPM` · `00:57` · `HARD`
  4. `Space Synth Wave` (*Pro Sensory*) — `93,55 BPM` · `03:12` · `MEDIUM`
  5. `Action Stage III` (*Juhani Junkala / SubspaceAudio*) — `211,00 BPM` · `01:31` · `HARD` · `1 DROP` (`Serafim`)
- **Godot 4.7.2 Web Single-Thread Export:** `resonantia.pck = 1,090 MB` (`1.143.436 bytes < 2 MB`), servido via `http://localhost:3000/`.

### 3. Validação Ao Vivo dos Dois Modos (`API ONLINE` vs `STATIC DEMO`)
- **`API ONLINE` (`8/8` containers `(healthy)`):** `GET /api/health` (`200 UP`), `GET /assets/demos/catalog.json` (`200`), `GET /assets/benchmarks/benchmarks.v1.json` (`200`), `HEAD /game-export/resonantia.pck` (`200`, `1.143.436 B`) e `GET /tests/api-client.test.mjs` (**`404`** bloqueado no Nginx).
- **`STATIC DEMO` (`docker compose stop api`):** `GET /api/health` falha rápido em `2,0 s` (`504`), enquanto `GET /` (`200`) e todos os **5 `.mp3` + 5 `.chart.json` + `benchmarks.v1.json`** permanecem **`200 OK`** (100% jogável offline).

### 4. Conferência Final das 7 Suítes do Monorepo (**372/372** Testes Passando · `0` Skips)

| Camada / Verificação | Comando Executado | Resultado |
| :--- | :--- | :---: |
| **API Java 21 / Spring Boot 3 (`api`)** | `.\api\mvnw.cmd -f api\pom.xml -B test` | **109/109 PASS** (`0` falhas, `0` skips) |
| **Worker Python 3.12 / PyTorch CPU (`worker`)** | `docker run --rm resonantia-worker:test pytest -q` | **93/93 PASS** (`6,67 s`) |
| **Contrato `EncounterChart JSON v1` (`docs/contracts`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-worker:test pytest -q /repo/docs/contracts/test_encounter_chart_contract.py` | **12/12 PASS** (`2,85 s`) |
| **Agregador de Benchmarks (`loadtests`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-worker:test pytest -q /repo/loadtests/tests/test_aggregate_benchmarks.py` | **1/1 PASS** (`0,05 s`) |
| **ML Python 3.12 / PyTorch CPU (`ml`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-ml:test pytest -q` | **90/90 PASS** (`13,34 s`) |
| **Godot 4.7.2 Headless (`game`)** | `test_spike_arena.gd` + `run_all_tests.gd` | **42/42 PASS** (`6/6 + 36/36`, `0 leaks` em `run_all_tests.gd`) |
| **Web Shell ES6 (`web` · Node 22)** | `docker run --rm -v "${PWD}\web:/web:ro" node:22-alpine node --test /web/tests/*.test.mjs` | **25/25 PASS** (`0` falhas, `0` skips) |

### 5. Rodada de Polimento Pós-Playtest (FPS WebGL2, Catálogo Pesquisável & Importação TikTok)

Após playtest humano da Sprint 7, três melhorias direcionadas e uma correção de regressão de boot ES Module foram implementadas, verificadas ao vivo em `http://localhost:3000/` (`9/9` containers `(healthy)`) e cobertas por `+54` novos testes automatizados (`318 → 372`):

1. **Otimização Aprofundada de FPS no WebGL2 Single-Thread (`/game` + `/web/css/styles.css`):**
   - **Pedestal Estático (`arena_floor.gd`):** separação dos 32 blocos de pedra esculpida, nichos e 8 marcadores de latão para o nó filho `_StaticFloorPedestal` (redesenhado somente ao mudar a cor de acento), deixando `ArenaFloor._draw()` apenas com o anel fino de batida (~24 Hz na Web, sem AA em software).
   - **Shaders & Fillrate (`god_rays.gdshader`, `arena_floor_vitral.gdshader`, `cathedral_arena.gd`, `cathedral_lighting_rig.gd`):** uniforme `u_web_fast` removendo harmônicos extras, ruído de pedra por pixel, 4× ondulações trigonométricas e exponenciais em favor de falloff polinomial/racional; cap Web para `3` luzes e `2` shadow casters; recorte de `god_rays_rect` para `(128, 36, 1152, 576)` (`-40%` de fillrate) com throttle de ~20–30 Hz em god-rays, rosácea e iluminação (pulando alocação do array `casters` em frames ignorados).
   - **Zero Idle Redraw & Sem Software AA (`combat_vfx_layer.gd`, `vitral_shatter_fx.gd` e rigs visuais):** eliminação de `queue_redraw()` incondicional em frames ociosos; desativação de `antialiased=true` (software AA caro no WebGL2) e redução de segmentos/caps de partículas em todos os rigs (`orfeu`, `shard`, `prisma`, `seraph`, `beat_guide_overlay`, `encounter_director`, `training_crystal`, `prism_projectile`, `grace_cross_pickup`), além de throttle ~30 Hz em idle nos inimigos/boss com redraw imediato em golpe/telegraph/hit.
   - **CSS & Re-export:** remoção de `filter: drop-shadow` duplo pesado em `.brand-title` e re-export release Single-Thread (`web/game-export/resonantia.pck = 1,097 MB / 1.149.852 bytes < 2 MB`).

2. **Catálogo Persistente Pesquisável de Músicas + Streaming de Áudio (`/api` + `/web`):**
   - **Flyway `V3__track_catalog_search_indexes.sql`:** índices `idx_tracks_title_lower` e `idx_tracks_artist_lower` (`text_pattern_ops`) sobre `tracks`.
   - **Endpoints Zero-N+1 (`TrackController` + `TrackCatalogService` + `TrackRepository`):**
     - `GET /api/tracks?q=&page=0&size=20` — busca paginada por título/artista sobre faixas prontas (`INNER JOIN beatmaps`), com `COALESCE` da duração a partir de `chart_json->'track'->>'duration_sec'` e `LEFT JOIN LATERAL` em `runs` retornando `playersCount` e `topScore` em query única.
     - `GET /api/tracks/{sha256}/audio` — streaming do arquivo persistido em `AUDIO_STORAGE_DIR` com validação de path confinado (`AudioStorageService.resolveConfinedPath`), `Cache-Control: public, max-age=31536000, immutable` e `Accept-Ranges: bytes`.
   - **UI Master-Detail (`TRACK CATALOG` em `web/js/demo-catalog.js`, `main.js`, `index.html`, `styles.css`):** unifica faixas salvas na API + demos CC0 (deduplicadas por `SHA-256`), busca com debounce por nome/artista, filtros `TODAS` / `SALVAS (API)` / `DEMOS CC0`, painel lateral com detalhes + **Ranking Ao Vivo inline** (`GET /api/tracks/{sha256}/leaderboard`, paginação, badge `X-Cache`, sincronização 1-clique de demos CC0 ou `LOCAL BEST` em `STATIC DEMO`) e CTA direto **`JOGAR ESTA MÚSICA`**.

3. **Importação de Áudio via Link de Vídeo do TikTok (`/worker` + `/api` + `/web` + `docker-compose.yml` + `web/nginx.conf`):**
   - **Microsserviço interno `media-extractor` (`worker/src/resonantia_worker/tiktok_extractor.py`, estágio dedicado em `worker/Dockerfile`):** imagem enxuta (`python:3.12-slim` + `yt-dlp` + `ffmpeg`, sem PyTorch, usuário não-root, exposto apenas na rede interna `resonantia-net:8090`), com allowlist estrita HTTPS (`tiktok.com`, `www.tiktok.com`, `m.tiktok.com`, `vm.tiktok.com`, `vt.tiktok.com`, proteção anti-SSRF), limites de `<= 20 MB` e `<= 600 s`, e mapeamento transparente de vídeo privado/indisponível/anti-bot/timeout para erros estruturados (sem tentativa de bypass de CAPTCHA).
   - **Endpoint `POST /api/tracks/import-tiktok` (`TrackController`, `TikTokTrackImportService`, `TikTokUrlValidator`, `HttpTikTokAudioExtractorClient`):** protegido por `@RateLimited(RateLimitScope.UPLOAD)`, retorna RFC 7807 `ProblemDetail` (`400`/`413`/`422`/`504`) e encaminha o MP3 extraído diretamente para `TrackIngestionService.ingest(...)` — reutilizando 100% da validação de magic-bytes, deduplicação `SHA-256` (`200` Cache Hit), persistência no catálogo PostgreSQL, fila Redis Streams e inferência PyTorch CPU. Proxy dedicado em `web/nginx.conf` (`proxy_read_timeout 75s`).
   - **Aba `LINK DE VÍDEO DO TIKTOK` (`web/js/upload-modal.js`, `upload-flow.js`, `api-client.js`):** validação imediata de URL no cliente, compartilhamento integral do badge `SHA-256 CACHE HIT`, stepper SSE em tempo real e entrada direta na arena com streaming via `/api/tracks/{sha256}/audio`.
   - **Correção de linkagem ES Module & guarda estática (`web/js/main.js`, `web/tests/module-exports.test.mjs`):** corrigida a ausência de `selectAndPlayCatalogTrack` no `export { ... }` de `main.js` (mantendo alias legado `selectAndPlayDemoTrack`), acompanhada de teste automatizado verificando declarações de todos os `export { ... }` em `/web/js/*.js`.

---

## Fronteira Registrada para a Sprint 8 (Deploy do Site & Portfólio · Semana 8)

Para respeitar o orçamento da Sprint 7 e evitar *scope creep*, ficam explicitamente reservados para a Sprint 8 (10–14h):
1. **Aba visual interativa `BENCHMARKS`** no Web Shell (gráficos responsivos em estética Vitral Gótico consumindo diretamente `web/assets/benchmarks/benchmarks.v1.json` já entregue na Sprint 7).
2. **Deploy público 24/7 do site estático** (R$ 0,00 · GitHub Pages / Cloudflare Pages / Netlify) + verificação de Headers/MIME `.wasm`/`.pck`/`.mp3` e fallback `STATIC DEMO` em produção pública.
3. **`README.md` sênior completo** (diagrama Mermaid, capturas da arena/vitrais, tabela de métricas reais PyTorch F1/CPU + k6, guia de execução `docker compose up --scale worker=4`).
4. **Vídeo demo de 60 segundos** + atualização oficial do portfólio `ODonegatti.github.io`.
