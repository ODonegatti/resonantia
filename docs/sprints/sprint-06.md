# Sprint 6 — Godot 4: Inimigos, Serafim Boss & Telemetria Pós-Partida (Semana 6)

> **Meta da Sprint:** Dar vida ao combate rítmico completo do **RESONANTIA** em `/game` (**Godot 4.7.2 · GL Compatibility / WebGL2 Single-Thread · GDScript estritamente tipado**), respeitando rigorosamente o **Hard Cap de 3 Entidades** do Blueprint (`Shard`, `Prisma`, `Serafim da Rosácea`) já desenhadas no Passe de Arte, orquestradas de forma 100% determinística a partir dos eventos reais de `EncounterChart JSON v1` (`SPAWN_ENEMY`, `ENEMY_ATTACK`, `ARENA_PULSE`, `BOSS_PHASE` e `onsets[]`), com sistema de vida/escudo do Orfeu, projéteis refletíveis via `Perfect Parry`, estilhaçamento 2.5D (`VitralShatterFx`), iluminação dinâmica no `CathedralLightingRig` e **Tela Pós-Partida + payload 1:1 com `SubmitRunRequest`**.  
> **Orçamento estimado:** 14h–16h (7 cards · dentro da janela do Blueprint)  
> **Branch ativa:** `sprint/06-enemies-seraph-boss` (criada a partir da `main` pós-PR #6 `3218e59`)  
> **Status da Sprint 6:** **EM ANDAMENTO**

---

## Mapa de Checkpoints & Autonomia

| Card | Foco | Quem executa | Sua participação |
| :---: | :--- | :--- | :--- |
| **#1** | `EncounterDirector`, parser completo de `onsets[]`/`events[]`, ondas `ARENA_PULSE`, HP/Dano do Orfeu & barra de vida no HUD | Agente + testes headless | Nenhuma (revisão no Checkpoint #1) |
| **#2** | Inimigo Melee **`Shard`** (`ShardEnemy` + `ShardVisualRig` + cone de bote + *Perfect Parry* stun/counter + `VitralShatterFx`) | Agente + testes headless | Nenhuma (revisão no Checkpoint #1) |
| **#3** | Inimigo Ranged **`Prisma`** (`PrismaEnemy` + `PrismaVisualRig` + `PrismProjectile` refletível via `Perfect Parry`!) | Agente + testes headless | Nenhuma (revisão no Checkpoint #1) |
| **#4** | Boss **`Serafim da Rosácea`** (`SeraphBoss` + `SeraphVisualRig` + barra de HP monumental + padrões de `DROP` + luz dinâmica) | Agente + testes headless | Nenhuma (revisão no Checkpoint #1) |
| **#5** | **Checkpoint #1 — Combate Completo no Desktop (`F5`) + PS5 DualSense / Teclado+Mouse** | Agente entrega Cards #1–#4 → **Pausa para você** | **ALTA — Balanceamento, ritmo, *parry* de projéteis e *game feel* do Boss** |
| **#6** | Tela Pós-Partida (`RunSummaryOverlay` · Rank `S/A/B/C`) + `WebBridge` `onResonantiaTrackFinished` 1:1 com `SubmitRunRequest` | Agente + testes headless | Nenhuma (validação no Checkpoint #2) |
| **#7** | Web Export Single-Thread (`< 2 MB`), **Checkpoint #2** no navegador (`http://localhost:3000`), suíte completa do monorepo & fechamento da Sprint 6 | Agente gera build/testes → **Pausa para você** | **ALTA — Cross-browser + revisão/merge da PR na `main`** |

---

## Decisões Arquiteturais da Sprint 6

1. **Orquestração 100% Determinística (`EncounterDirector`):**
   - Lê `chart.events[]` ordenados por `time_sec`, disparando **fase de telegrafia** em `time_sec - telegraph_sec` (ex.: selo rúnico de spawn no piso antes de materializar o inimigo, ou aviso pré-onda em `ARENA_PULSE`) e **execução exata** em `time_sec`.
   - Mapeia coordenadas polares `(angle_deg, radius_norm)` para espaço lógico circular via `ArenaGeometry.polar_to_logical()`, com limite simultâneo seguro na arena (`MAX_ACTIVE_SHARDS = 5`, `MAX_ACTIVE_PRISMAS = 3`, `1` `SeraphBoss`) para preservar 60 FPS no WebGL2 e legibilidade de combate.
   - Suporta looping contínuo da demo (`loop_count` em `RhythmClock`) disparando novamente os eventos de forma limpa e determinística, ou modo run única (`loop_enabled = false`) finalizando com `RunSummaryOverlay`.
2. **Sistema de Vida & Dano do Orfeu (Justo e Rítmico):**
   - `MAX_HP = 100` (5 segmentos de 20 HP no HUD superior esquerdo em Ciano/Ouro).
   - **Dano padrão:** `Shard` lunge `15 HP`, `PrismProjectile` `12 HP`, `ARENA_PULSE` / feixe do `Serafim` `18 HP`.
   - **Proteção pós-dano:** `0.65s` de *i-frames* pós-hit (impede derretimento instantâneo em rajadas), `hit_taken` zera combo atual mas **nunca trava controles**; `Perfect Parry` recupera `+4 HP` (até `MAX_HP`) recompensando jogo rítmico agressivo (*Bloodborne / Hi-Fi RUSH* rally)!
   - Ao chegar a `0 HP`: entra em estado `DEFEATED` exibindo a Tela Pós-Partida com opção imediata de `TRY AGAIN` (sem tela de loading).
3. **Interação Tática de `Perfect Parry` (Core Loop):**
   - Contra **`Shard`**: *Perfect Parry* no bote atordoa o Shard (`STUNNED`), reflete `90` de dano com feixe de contra-ataque (`VitralShatterFx.spawn_parry_counter_beam`) e concede bônus de score!
   - Contra **`Prisma` (`PrismProjectile`)**: *Perfect Parry* **inverte e acelera o projétil** (`reflected = true`, muda de Esmeralda para Ciano prismático HDR) acertando o `Prisma` ou o `Serafim` com dano massivo (`140`)!
   - Contra **`Serafim da Rosácea`**: *Perfect Parry* em rajadas ou ondas de choque dispara contra-feixe prismático direto no núcleo solar do Boss (`120` de dano) + câmera shake sutil!
4. **Integração Automática de Luz & Estilhaço:**
   - Todo `Shard`, `Prisma` e `Serafim` nasce já com `entity_lit_vitral.gdshader` + `LightOccluder2D` registrados no `CathedralLightingRig` e faz `unregister_entity_material()` limpo ao morrer/estilhaçar (zero vazamentos de `ObjectDB`).
   - Ao morrer, cada entidade aciona `VitralShatterFx.spawn_shatter(...)` usando sua própria paleta (`get_shatter_palette()`), som procedural de vidro estilhaçando (`CombatSfxAudio.play_shatter()`) e pontuação proporcional ao julgamento rítmico.

---

## Backlog Detalhado

- [x] **Card #1:** `EncounterChart` (`onsets[]` + eventos demo padrão), `EncounterDirector`, ondas `ARENA_PULSE`, HP/Dano/Rally do Orfeu, barra de vida no `ArenaHud` + `test_s6_card01_director_hp.gd`.
- [x] **Card #2:** Inimigo Melee `ShardEnemy` (`game/scripts/enemies/shard_enemy.gd`) + SFX de vidro/estocada + `test_s6_card02_shard_melee.gd`.
- [x] **Card #3:** Inimigo Ranged `PrismaEnemy` + `PrismProjectile` (`game/scripts/enemies/prisma_enemy.gd`, `prism_projectile.gd`) com reflexão via `Perfect Parry` + `test_s6_card03_prisma_ranged.gd`.
- [x] **Card #4:** Boss `SeraphBoss` (`game/scripts/boss/seraph_boss.gd`) + barra de HP monumental no `ArenaHud` + padrões musicais de `DROP` + `test_s6_card04_seraph_boss.gd`.
- [x] **Card #5:** **Checkpoint #1** — playtest presencial no Desktop Godot (`F5`) com Controle PS5 DualSense & Teclado+Mouse (aprovado após rebalanceamento rítmico e Guarda Segurada).
- [x] **Card #6:** Tela Pós-Partida (`RunSummaryOverlay` com Rank `S/A/B/C`) + telemetria de combate estendida 1:1 com `SubmitRunRequest` + `WebBridge` + `test_s6_card06_run_summary.gd`.
- [ ] **Card #7:** Re-export Web Single-Thread (`< 2 MB`), **Checkpoint #2** cross-browser em `http://localhost:3000`, verificação completa do monorepo e fechamento da Sprint 6.
