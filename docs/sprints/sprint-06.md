# Sprint 6 — Godot 4: Inimigos, Serafim Boss & Telemetria Pós-Partida (Semana 6)

> **Meta da Sprint:** Dar vida ao combate rítmico completo do **RESONANTIA** em `/game` (**Godot 4.7.2 · GL Compatibility / WebGL2 Single-Thread · GDScript estritamente tipado**), respeitando rigorosamente o **Hard Cap de 3 Entidades** do Blueprint (`Shard`, `Prisma`, `Serafim da Rosácea`) já desenhadas no Passe de Arte, orquestradas de forma 100% determinística a partir dos eventos reais de `EncounterChart JSON v1` (`SPAWN_ENEMY`, `ENEMY_ATTACK`, `ARENA_PULSE`, `BOSS_PHASE` e `onsets[]`), com sistema de vida/escudo do Orfeu, projéteis refletíveis via `Perfect Parry`, estilhaçamento 2.5D (`VitralShatterFx`), iluminação dinâmica no `CathedralLightingRig` e **Tela Pós-Partida + payload 1:1 com `SubmitRunRequest`**.  
> **Orçamento estimado:** 14h–16h (7 cards · dentro da janela do Blueprint)  
> **Branch ativa:** `sprint/06-enemies-seraph-boss` (criada a partir da `main` pós-PR #6 `3218e59`)  
> **Status da Sprint 6:** **CONCLUÍDA — PRONTA PARA PR (`sprint/06-enemies-seraph-boss` → `main`)**

---

## Mapa de Checkpoints & Autonomia

| Card | Foco | Quem executa | Sua participação |
| :---: | :--- | :--- | :--- |
| **#1** | `EncounterDirector`, parser completo de `onsets[]`/`events[]`, ondas `ARENA_PULSE`, HP/Dano do Orfeu & barra de vida no HUD | Agente + testes headless | Nenhuma (revisão no Checkpoint #1) |
| **#2** | Inimigo Melee **`Shard`** (`ShardEnemy` + `ShardVisualRig` + cone de bote + *Perfect Parry* stun/counter + `VitralShatterFx`) | Agente + testes headless | Nenhuma (revisão no Checkpoint #1) |
| **#3** | Inimigo Ranged **`Prisma`** (`PrismaEnemy` + `PrismaVisualRig` + `PrismProjectile` refletível via `Perfect Parry`!) | Agente + testes headless | Nenhuma (revisão no Checkpoint #1) |
| **#4** | Boss **`Serafim da Rosácea`** (`SeraphBoss` + `SeraphVisualRig` + barra de HP monumental + padrões de `DROP` + luz dinâmica) | Agente + testes headless | Nenhuma (revisão no Checkpoint #1) |
| **#5** | **Checkpoint #1 — Combate Completo no Desktop (`F5`) + PS5 DualSense / Teclado+Mouse** | Agente entrega Cards #1–#4 → **Pausa para você** | **CONCLUÍDO & APROVADO** |
| **#6** | Tela Pós-Partida (`RunSummaryOverlay` estilizada pela concept art · Rank `S/A/B/C/SHATTERED`) + `WebBridge` `onResonantiaTrackFinished` 1:1 com `SubmitRunRequest` | Agente + testes headless | Nenhuma (validação no Checkpoint #2) |
| **#7** | Web Export Single-Thread (`1,08 MB < 2 MB`), otimização WebGL2 60 FPS, **Checkpoint #2** no navegador (`http://localhost:3000`) & fechamento da Sprint 6 | Agente + playtest Web | **CONCLUÍDO & APROVADO** |

---

## Decisões Arquiteturais da Sprint 6 (Pós-Rebalanceamento do Checkpoint #1)

1. **Orquestração 100% Determinística & Estritamente na Batida (`EncounterDirector`):**
   - Lê `chart.events[]` ordenados por `time_sec`, disparando **fase de telegrafia** em `time_sec - telegraph_sec` (selo rúnico de spawn no piso) e **execução sincronizada estritamente no pulso (`on_beat`)**.
   - **Regra rítmica de ataques:** `Shard`, `Prisma` e `Serafim da Rosácea` só executam ataques **no beat exato** (1 batida inteira de telegrafia → disparo na batida seguinte; 2 batidas no feixe `SOLAR_CROSS`).
   - **Ondas de choque (`ARENA_PULSE`):** eventos de chart disparados **exclusivamente no toque forte (`beat_in_bar == 1`)** (`8 HP`, `210 px/s`) com paleta estritamente quente de perigo (**Carmesim / Escarlate / Brasa**, zero tons azuis/ciano antes do Parry). No Boss **Serafim da Rosácea**, o padrão `PATTERN_ROSACEA_PULSE` dispara uma **rajada circular 360° de 8 projéteis prismáticos** no toque forte — todos **destrutíveis com a espada** e refletíveis via `Perfect Parry`!
   - **Vitória & HUD de Objetivo (Modo Demo):** indicador no topo central exibe a contagem regressiva até o Serafim (`OBJETIVO: DERROTE O SERAFIM • CHEGA EM Xs`) e a barra de HP (`900 / 900`). Derrotar o Serafim estilhaça inimigos/projéteis restantes e abre a tela de **Vitória (`RESSONANCIA COMPLETA!`)** após `1,0s` de celebração.
   - **Coletável Ambiental — Cruz de Graça (`GraceCrossPickup`):** cruz ogival gótica em Ouro-Marfim HDR com feixe vertical, spawnando no beat forte a cada **4 compassos** (ou **2 compassos** abaixo de `45 HP` — *Mercy Cadence*), com limite rígido de **no máximo 1 cruz simultânea em campo** (o cooldown só conta após a coleta/expiração). Restaura **`+25 HP`** ao tocar/dar Dash/golpear, concede **`+150` Score** na batida e converte em **`OVERCHIME +200`** em HP cheio.
   - Limite simultâneo seguro na arena (`MAX_ACTIVE_SHARDS = 3`, `MAX_ACTIVE_PRISMAS = 2`, `1` `SeraphBoss`) para manter legibilidade de combate e 60 FPS no WebGL2.
2. **Sistema de Vida, Guarda Segurada & `Perfect Parry` do Orfeu:**
   - `MAX_HP = 100` (5 segmentos de 20 HP no HUD superior esquerdo em Ciano/Ouro; estado `0 / 100 • FALHOU` na derrota).
   - **Dano balanceado:** `Shard` lunge `12 HP`, `PrismProjectile` / rajadas do `Serafim` `10 HP`, `ARENA_PULSE` `8 HP`, feixe `SOLAR_CROSS` `14 HP`.
   - **Guarda Segurada (`Hold-to-Guard`):** segurar `RMB`/`E` ou `Bolinha (○)` no DualSense mantém o Escudo Ogival erguido em Latão/Ouro (`0.58×` velocidade), reduzindo dano em **65%** (`GUARDED`, mínimo `2 HP` de chip), absorvendo projéteis, repelindo botes de `Shard` e **preservando o combo**.
   - **`Perfect Parry` (`±45ms` na batida):** `0%` de dano, recupera **`+4 HP` (Rally)**, atordoa/contra-ataca `Shard` (`90` dano), reflete projéteis de `Prisma`/`Serafim` em Ciano HDR (`140` dano) e dispara contra-feixe prismático no Boss (`120` dano).
   - **Corte de projéteis (`SLICE!`):** qualquer ataque da Lâmina da Lira destrói projéteis inimigos (`Prisma` e rajadas do `Serafim`), concedendo bônus de score e `SLICE!` em `PERFECT`/`GREAT`.
   - **Proteção pós-dano:** `0.65s` de *i-frames* pós-hit; ao chegar a `0 HP`, exibe o `RunSummaryOverlay` (`FORA DA BATIDA! // GAME OVER //`) com restart instantâneo via `[ENTER]` / `X` do DualSense.
3. **Integração Automática de Luz & Estilhaço:**
   - Todo `Shard`, `Prisma` e `Serafim` nasce já com `entity_lit_vitral.gdshader` + `LightOccluder2D` registrados no `CathedralLightingRig` e faz `unregister_entity_material()` limpo ao morrer/estilhaçar (**zero vazamentos de `ObjectDB`**).
   - Ao morrer, cada entidade aciona `VitralShatterFx.spawn_shatter(...)` usando sua própria paleta (`get_shatter_palette()`), som procedural de vidro estilhaçando (`CombatSfxAudio.play_shatter()`) e pontuação proporcional ao julgamento rítmico.

---

## Evidências de Build & Testes (Card #7 · Checkpoint #2)

- **Godot 4.7.2 Web Single-Thread Export (`web/game-export/resonantia.*`):**
  - `resonantia.pck`: **`1,08 MB`** (`1.130.608 bytes` — meta `< 2 MB` atendida com folga)
  - `resonantia.js`: `273,26 KB` · `resonantia.wasm`: `37,68 MB` (runtime Godot 4.7.2 WebGL2 Single-Thread)
  - Servido ao vivo pelo container `resonantia-web-1` em `http://localhost:3000/` (`HTTP 200`, `Content-Length: 1130608`).
  - **Perfil WebGL2 60 FPS dedicado (`OS.has_feature("web")`):** `viewport/hdr_2d.web=false` (elimina framebuffer `RGBA16F` + Bloom multi-pass), 0 `PointLight2D` nativas na Web, shaders PBR fast-path (`u_web_fast`: 4 luzes/3 casters no piso e 3 luzes nas entidades sem `pow()`/`vnoise`), `ArenaHud` com dirty-check (zero reshape HarfBuzz 60×/s), arcos estáticos cacheados em GPU (`StaticGothicArches`), e bridge JS↔WASM throttled (`25 Hz` sync + `5 Hz` telemetria sem `eval()`).
- **Suítes automatizadas Godot Headless (40/40 PASS):**
  - `run_all_tests.gd`: **34/34 PASS** (0 falhas, 0 erros, 0 vazamentos `ObjectDB`).
  - `test_spike_arena.gd`: **6/6 PASS** (0 falhas).
- **Monorepo intocado na Sprint 6:** `/api`, `/worker`, `/ml`, `/loadtests` e `/docs/contracts` permaneceram sem alterações (mantendo 255/255 testes da `main`, somando **295 testes** verdes no monorepo).

---

## Backlog Detalhado

- [x] **Card #1:** `EncounterChart` (`onsets[]` + eventos demo padrão), `EncounterDirector`, ondas `ARENA_PULSE`, HP/Dano/Rally do Orfeu, barra de vida no `ArenaHud` + `test_s6_card01_director_hp.gd`.
- [x] **Card #2:** Inimigo Melee `ShardEnemy` (`game/scripts/enemies/shard_enemy.gd`) + SFX de vidro/estocada + `test_s6_card02_shard_melee.gd`.
- [x] **Card #3:** Inimigo Ranged `PrismaEnemy` + `PrismProjectile` (`game/scripts/enemies/prisma_enemy.gd`, `prism_projectile.gd`) com reflexão via `Perfect Parry` + `test_s6_card03_prisma_ranged.gd`.
- [x] **Card #4:** Boss `SeraphBoss` (`game/scripts/boss/seraph_boss.gd`) + barra de HP monumental no `ArenaHud` + padrões musicais de `DROP` + `test_s6_card04_seraph_boss.gd`.
- [x] **Card #5:** **Checkpoint #1** — playtest presencial no Desktop Godot (`F5`) com Controle PS5 DualSense & Teclado+Mouse (aprovado após rebalanceamento rítmico e Guarda Segurada).
- [x] **Card #6:** Tela Pós-Partida (`RunSummaryOverlay` + `RunSummaryBackdrop` fiel à `concept-art-game-over.jpg`, Rank `S/A/B/C/SHATTERED`, atalho `[ENTER]`) + telemetria 1:1 com `SubmitRunRequest` + `WebBridge` + `test_s6_card06_run_summary.gd`.
- [x] **Card #7:** Re-export Web Single-Thread (`1,08 MB`), otimização WebGL2 60 FPS, **Checkpoint #2 aprovado** no navegador em `http://localhost:3000` e documentação finalizada para abertura da PR `sprint/06-enemies-seraph-boss` → `main`.

---

## Decisões de Game Design Aprovadas para a Sprint 7

1. **Condição de Vitória em Faixas Reais (CC0 & Uploads `MP3/WAV/OGG`):** vencer ao **chegar ao fim da música vivo** (`loop_enabled = false`), com barra de progresso musical e seções (`CALM → BUILDUP → DROP → COOLDOWN`) no topo central.
2. **Spawns Determinísticos + Recompensa por Agressividade:** `SPAWN_ENEMY` segue rigorosamente os timestamps do `EncounterChart JSON v1` (mesma partitura para todos no ranking `ZSET`), de modo que derrotar inimigos rápido libera espaço tático e multiplica o score sem punir com spawns extras.
3. **Ciclo do Boss `Serafim da Rosácea` nos `DROP`s:** em faixas completas (2–3 min), o Serafim desce nos `DROP`s; zerar seu HP **não interrompe a música** — ele explode em 36 cacos, concede **`+1.500` de *BOSS SHATTER BONUS*** e recua até o próximo `DROP` (diferenciando Rank `S` / Top 1 do ranking).
