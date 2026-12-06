# Sprint 5 — Godot 4: Arena, Sync & Cavaleiro (Semana 5)

> **Meta da Sprint:** Construir a arena jogável e o combate rítmico base do **RESONANTIA** em `/game` (**Godot 4.7.2 · GL Compatibility / WebGL2 Single-Thread · GDScript estritamente tipado**) integrado ao `/web`: cena principal `CathedralArena.tscn` em perspectiva **Híbrida Top-Down 3/4** (piso circular de vitral inclinado `Y ≈ 0.82`, Rosácea-equalizador translúcida atrás do arco superior, *god-rays* e arcos góticos em paralaxe), **motor de áudio híbrido** (**Web Audio API** no Web Shell com normalização de loudness e relógio de hardware sincronizando a Godot + `AudioStreamPlayer` PCM puro sem QOA no Desktop/Headless), **Cavaleiro Prismático 100% procedural** com suporte unificado **Teclado + Mouse + Controle PS5 DualSense** (`InputMap`), **julgamento rítmico estilo *Hi-Fi RUSH*** (`PERFECT ±45ms`, `GREAT ±90ms`, `OFF-BEAT`), **Eco de Cristal** de treino opcional e modal interativo **`CALIBRATE AUDIO`** no Web Shell (Tap-to-Beat Teclado/Mouse/PS5 + slider `-250ms` a `+250ms` + `localStorage`).  
> **Orçamento estimado:** 14h 30m (8 cards de 1h30–2h15 · dentro da janela de 12–15h do Blueprint)  
> **Branch ativa:** `sprint/05-godot-arena-knight` (criada a partir da `main` pós-PR #4 `c165465`)  
> **Status da Sprint 5:** **CONCLUÍDA (8/8 cards · Checkpoints #1 e #2 aprovados · 279/279 testes do monorepo aprovados)** — pronta para revisão da PR `sprint/05-godot-arena-knight` → `main`.

---

## Quando a Sua Participação Será Mais Necessária (Mapa de Checkpoints)

Diferente da Sprint 4 (quase 100% validável por JUnit/Docker/curl), a Sprint 5 entrega **estética procedural, sensação de combate (*game feel*), áudio real em navegadores e suporte físico ao controle PS5 DualSense**. Para maximizar velocidade sem sacrificar qualidade de produto, o trabalho segue **autonomia total do agente nos blocos lógicos/estruturais** com **2 Checkpoints Presenciais Estratégicos** onde a sua presença é indispensável:

### Checkpoint #1 — Meio da Sprint (Fim do Card #5 · ~10–15 min · Godot Desktop + Controle PS5)
- **Por que depende de você:** testes headless provam matemática (`±45ms`/`±90ms`, projeção 3/4, *i-frames*, *parry* e uniforms de shader), mas **apenas olhos e mãos humanos** conseguem julgar composição visual da catedral, conforto de movimentação e resposta física do controle **PS5 DualSense** no Windows.
- **O que você vai fazer:**
  1. Abrir `game/project.godot` na Godot 4.7.2 (ou rodar direto `CathedralArena.tscn` com `F5`).
  2. Validar a leitura visual da arena **Híbrida Top-Down 3/4** (piso vitral, Rosácea translúcida atrás do arco superior, contraste do Cavaleiro Ciano sobre o piso, guia visual de batida).
  3. Testar o **Controle PS5 DualSense** (Analógico Esq/D-Pad movimenta, **Quadrado** golpeia, **X** dá Dash, **Bola** defende/faz *Perfect Parry*, **Options** pausa) **e** o esquema **Teclado + Mouse** (`WASD` + cliques/`Espaço`/`Esc`).
  4. Bater no **Eco de Cristal** e defender/esquivar da onda rítmica de treino para aprovar (ou pedir ajuste fino em) velocidade de movimento, alcance do golpe, distância do dash, duração do *hitstop* e *feel* das janelas `PERFECT`/`GREAT`/`OFF-BEAT`.

### Checkpoint #2 — Fechamento da Sprint (Card #8 · ~10–15 min · Cross-Browser + Web Audio + PR)
- **Por que depende de você:** áudio real sob políticas de Autoplay, eliminação definitiva da oscilação de volume da Sprint 1 nos 4 navegadores, latência física do seu fone/caixa de som no `CALIBRATE AUDIO`, Gamepad API do PS5 no browser e revisão/merge da PR na `main`.
- **O que você vai fazer:**
  1. Subir o container Web (`docker compose up -d --build web`) e abrir `http://localhost:3000` em **Chrome, Edge, Opera GX e Brave**.
  2. Confirmar que o áudio da demo toca com **volume 100% uniforme** (resolvendo o adendo da Sprint 1) e sincronia firme.
  3. Abrir **`CALIBRATE AUDIO`**, testar o **Tap-to-Beat** tanto no teclado/clique quanto no **controle PS5**, ajustar o slider manual, recarregar a página e confirmar a persistência em `localStorage`.
  4. Jogar uma rodada completa no navegador com controle PS5 e Teclado+Mouse, aprovar o resultado e revisar/mergear a PR `sprint/05-godot-arena-knight` → `main`.

### Matriz de Autonomia por Card

| Card | Foco | Quem executa | Sua participação |
| :---: | :--- | :--- | :--- |
| **#1** | Áudio PCM sem QOA, `RhythmClock` v2 & `InputMap` (Teclado/Mouse + PS5) | Agente + testes headless | Nenhuma (acompanhamento opcional) |
| **#2** | Cena `CathedralArena.tscn` (Top-Down 3/4), Shaders Vitral, Rosácea & Paralaxe | Agente + testes headless | Nenhuma (revisão visual no Checkpoint #1) |
| **#3** | Motor `RhythmJudge` (`±45ms`/`±90ms`), Guia de Pulso & Combo *Hi-Fi RUSH* | Agente + testes headless | Nenhuma (validação de *feel* no Checkpoint #1) |
| **#4** | `PrismaticKnight` procedural (8 direções, Golpe, Dash, Escudo/Parry & SFX) | Agente + testes headless | Nenhuma (teste físico no Checkpoint #1) |
| **#5** | Eco de Cristal de treino, HUD minimalista, Pausa & **Checkpoint #1** | Agente implementa → **Pausa para você** | **ALTA — Visual, *Game Feel* e Controle PS5 no Desktop** |
| **#6** | Motor **Web Audio API** (`web/js/audio-engine.js`), Normalização & `WebBridge` v2 | Agente + testes headless/JS | Nenhuma (teste real no Checkpoint #2) |
| **#7** | Modal **`CALIBRATE AUDIO`** (Tap-to-Beat Teclado/Mouse/PS5, Slider & `localStorage`) | Agente + testes headless/JS | Nenhuma (calibração física no Checkpoint #2) |
| **#8** | Export Web Single-Thread, **Checkpoint #2**, Conferência Monorepo & PR | Agente gera build/testes → **Pausa para você** | **ALTA — Cross-Browser, Áudio, Calibração, PS5 Web & Merge PR** |

---

## Decisões Arquiteturais Definidas no Planejamento

1. **Perspectiva & Geometria da Arena — Híbrido Top-Down 3/4 (`ArenaGeometry`):**
   - A simulação lógica de jogabilidade (movimentação do Cavaleiro, confinamento no círculo da arena, hitboxes, alcance do Golpe Prismático e, na Sprint 6, spawn polar `(angle_deg, radius_norm)` e trajetórias de projéteis) opera em **espaço lógico circular isotrópico** (`arena_radius = 290.0 px` centrada em `(0, 0)`), garantindo combate 360° limpo e previsível.
   - A projeção para o viewport `1280x720` aplica inclinação suave **`Y_SCALE = 0.82`** (`screen = arena_center + Vector2(logical.x, logical.y * 0.82)`) com inversão exata para a mira do mouse (`logical = Vector2(dx, dy / 0.82)`).
   - Composição de camadas fiel a [`docs/design-refs/start-screen-concept.jpg`](../design-refs/start-screen-concept.jpg):
     1. Fundo abissal (`#06060B`) + **Rosácea-equalizador translúcida** posicionada atrás do arco superior da arena, reagindo às bandas `bass`, `mid`, `high` e `beat_phase`.
     2. **Raios de luz volumétricos (*god-rays*)** procedurais partindo da Rosácea e intensificando nas seções `BUILDUP` e `DROP`.
     3. **Piso circular de vitral** em perspectiva 3/4 com shader próprio (`arena_floor_vitral.gdshader`), anéis concêntricos de chumbo/latão e onda expansiva no tempo da batida.
     4. Camada de combate (`Y-sort` leve pelo `logical.y` para profundidade natural entre Cavaleiro, Eco de Cristal e futuros inimigos da Sprint 6).
     5. **Silhuetas de arcos góticos e pilares laterais** em primeiro plano com **paralaxe suave** acoplada à posição normalizada do Cavaleiro.
   - Todos os shaders são 100% **GL Compatibility (WebGL2)** — sem `pow()` de base negativa, sem recursos Forward+/Vulkan e sem dependência de texturas pesadas.

2. **Motor de Áudio Híbrido — Web Audio API (Web) + `AudioStreamPlayer` PCM (Desktop/Headless):**
   - **Na Web (`/web/js/audio-engine.js`):** o Web Shell decodifica e toca a faixa musical nativamente via `AudioContext` + `AudioBufferSourceNode` + `GainNode` com **normalização de loudness (RMS/Peak alvo uniforme)** + `DynamicsCompressorNode` suave — resolvendo definitivamente o adendo da Sprint 1 (oscilação de volume nos 4 navegadores), mantendo o `.pck` da Godot abaixo de `1 MB` e deixando a arquitetura pronta para as 4–5 faixas CC0 e uploads arbitrários `MP3/WAV/OGG` da Sprint 7 sem transferir buffers grandes para o WASM.
   - **Sincronia do Relógio (`RhythmClock` v2):** na Web, `AudioEngine` envia o tempo de hardware (`audioCtx.currentTime - startCtxTime - safeLatency`) para a Godot via `WebBridge.syncExternalClock(timeSec, playing, durationSec)` a cada frame (`requestAnimationFrame`); a Godot interpola monotonicamente entre atualizações, aplica `calibration_offset_sec`, emite `beat_triggered`, `section_changed`, `track_looped` (quando `loop_enabled = true`) e `track_finished` (quando `loop_enabled = false`).
   - **No Desktop / Editor Godot / Headless:** `AudioStreamPlayer` nativo continua 100% funcional tocando `game/assets/audio/metronome_120bpm.wav` re-sintetizado com **ganho normalizado uniforme** e reimportado em **PCM 16-bit puro (`compress/mode=0`, sem QOA)**, mantendo `PLAYBACK_TYPE_DEFAULT`. A mesma faixa normalizada é espelhada em `web/assets/demos/spike-120bpm.wav` para reprodução pela Web Audio API na Sprint 5.
   - **SFX do Cavaleiro:** efeitos curtos procedurais (golpe prismático, chime `PERFECT`, ressonância de `GREAT`, clique seco `OFF-BEAT`, whoosh do Dash, timbre cristalino do Escudo / *Perfect Parry*) sintetizados em PCM 16-bit curto em memória (`CombatSfxAudio`) e tocados via pool leve de `AudioStreamPlayer` na Godot (`PLAYBACK_TYPE_DEFAULT`), sem inchar o `.pck`.

3. **Controles Unificados: Teclado + Mouse + Controle PS5 DualSense (`InputMap`):**
   - Todas as entradas passam pelo `InputMap` oficial configurado em `game/project.godot` + módulo `InputBindings` (com detecção dinâmica do último dispositivo ativo: `MOUSE_KEYBOARD` vs `GAMEPAD`, deadzone `0.20` no analógico esquerdo e `0.35` no analógico direito opcional).
   - **Separação explícita de Dash e Escudo:** diferente do esboço inicial onde ambos dividiam a mesma tecla, **Dash Rítmico** e **Escudo / Defesa Rítmica** são ações dedicadas para oferecer controle tático completo tanto no controle PS5 (**X** vs **Bola**) quanto no Teclado+Mouse (**Espaço/Shift** vs **Clique Dir/K**).
   - **Resolução do conflito de `Espaço` no Web Shell:** a pausa passa para **`Esc` / `P` / `Options` (PS5)** e o botão da barra de telemetria; a tecla **`Espaço`** fica 100% dedicada ao **Dash Rítmico** dentro do jogo (e ao *tap* dentro do modal `CALIBRATE AUDIO`), com `preventDefault()` seguro para nunca rolar a página.

4. **Julgamento Rítmico Estilo *Hi-Fi RUSH* (`RhythmJudge`):**
   - **Permissivo-Recompensador:** o jogador **nunca fica travado** ao errar o tempo — toda ação executa imediatamente, mas o timing em relação à batida mais próxima no `EncounterChart` (busca binária entre beat anterior e próximo, já ajustado por `calibration_offset_sec`) determina a qualidade:
     - **`PERFECT` (`|delta_ms| <= 45.0 ms`):** `100%` de potência, flash **Ciano `#00E5FF`**, +1 combo, multiplicador progressivo (`1x` → `2x` a 8 combo → `3x` a 16 → `4x` a 32), `+100 × mult` pontos; Dash ganha *i-frames* estendidos (`260 ms`) + rastro prismático; Escudo ativa **`PERFECT PARRY`** (`220 ms`, pronto para refletir projéteis na Sprint 6).
     - **`GREAT` (`45.0 ms < |delta_ms| <= 90.0 ms`):** `75%` de potência, flash **Esmeralda `#10B981`**, +1 combo, `+60 × mult` pontos; Dash concede *i-frames* padrão (`180 ms`); Escudo realiza bloqueio comum (`200 ms`, absorve sem contra-ataque).
     - **`OFF-BEAT` (`|delta_ms| > 90.0 ms`):** `40%` de potência, feedback discreto **Rubi `#F43F5E`** + rótulo `EARLY`/`LATE`, zera combo, Dash curto (`65%` da distância, sem bônus de *i-frames*), Escudo breve (`110 ms`, sem *parry*).
   - **Anti-spam por batida:** cada batida (`beat_index` + `loop_count`) só pode ser pontuada **uma vez por categoria de ação**, impedindo inflar combo/score com *button mashing*.
   - **Telemetria pronta para a API da Sprint 4 (`SubmitRunRequest`):** acumula `score`, `accuracy` (`0.00–100.00`), `maxCombo`, `perfectCount`, `greatCount`, `offBeatCount` e `telemetryJson` compacto (`meanOffsetMs`, `earlyCount`, `lateCount`, `perfectParries`, `dashesOnBeat`, `calibrationOffsetMs`, `inputMode`, muito abaixo do teto de `16 KB`).

5. **Cavaleiro Prismático (`PrismaticKnight`) & Eco de Cristal (`TrainingCrystal`):**
   - **Cavaleiro 100% procedural:** corpo estilizado em silhueta abissal (`#06060B`) com contorno neon **Ciano `#00E5FF`**, escudo prismático acoplado, lâmina luminosa orientada à mira, arco de corte procedural (*slash sweep*), *afterimages* no Dash e domo hexagonal brilhante no Escudo/*Perfect Parry*.
   - **Eco de Cristal (modo treino opcional da Sprint 5, alternável por `T` ou botão no HUD/Web Shell):** cristal geométrico de vitral posicionado no topo da arena para validar fisicamente o combate antes dos inimigos da Sprint 6 — reage ao Golpe Prismático com *hitstop* (`35 ms`), *screen-shake* sutil, flash colorido por julgamento e partículas de faíscas, além de emitir uma **onda rítmica de treino nos downbeats** para testar esquiva com Dash (`X`) e absorção/*Perfect Parry* com Escudo (`Bola`).

6. **Calibração de Áudio (`CALIBRATE AUDIO`) no Web Shell:**
   - Modal em estética Vitral Gótico que pausa a arena, toca um pulso limpo 120 BPM via `AudioEngine` com anel visual sincronizado e captura **8 batidas válidas** via **teclado (`Espaço`/`Enter`), clique ou controle PS5 (`X`/`Quadrado` via `navigator.getGamepads()`)**.
   - Descarta outliers (remoção do menor/maior desvio ou filtro IQR) e calcula a mediana do desvio em `ms` (limitada a `[-250, +250] ms`).
   - Slider de ajuste fino (`-250 ms` a `+250 ms`, passo de `5 ms`), botão `RESET (0 ms)` e `APLICAR & SALVAR`: grava em `localStorage["resonantia.calibrationOffsetMs"]` e injeta imediatamente no `RhythmClock` via `WebBridge.setCalibrationOffsetMs(ms)` (e reaplica automaticamente no boot da Godot).

7. **Evolução Segura da Cena Principal & Suíte Headless Unificada:**
   - `game/scenes/arena/CathedralArena.tscn` passa a ser `application/run/main_scene` em `game/project.godot`.
   - `SpikeArena.tscn` permanece funcional para regressão do contrato base (atualizando apenas a asserção de `main_scene` ou mantendo cobertura dedicada), enquanto a Sprint 5 adiciona testes headless modulares (`test_rhythm_judge.gd`, `test_prismatic_knight.gd`, `test_cathedral_arena.gd`) orquestrados por um runner único `game/tests/run_all_tests.gd`.

---

## Contratos de Fronteira (Sprint 5 ↔ Sprint 6 ↔ Sprint 7)

### 1. Mapeamento Oficial de Controles (`InputMap` — Teclado/Mouse + PS5 DualSense)

| Ação (`InputMap`) | Teclado + Mouse | Controle PS5 DualSense (`JoyButton` / `JoyAxis` SDL) | Comportamento |
| :--- | :--- | :--- | :--- |
| `move_left` / `move_right` / `move_up` / `move_down` | `A/D/W/S` ou Setas | **Analógico Esquerdo** (`AXIS_LEFT_X/Y`, deadzone `0.20`) + **D-Pad** | Movimento 8 direções no espaço lógico circular da arena |
| Mira do Golpe / Dash | Cursor do Mouse (projetado `1/0.82`) ou direção de movimento | Direção do **Analógico Esquerdo** (ou **Analógico Direito** se `> 0.35`) | Define ângulo do arco do Golpe Prismático e direção do Dash |
| `attack_prism` | `Clique Esquerdo` ou `J` / `Z` | **Quadrado** (`JOY_BUTTON_X`, índice `2`) | Executa **Golpe Prismático** julgado pelo `RhythmJudge` |
| `dash_rhythm` | `Espaço` ou `Shift` ou `K` / `X` | **X / Cruz** (`JOY_BUTTON_A`, índice `0`) | Executa **Dash Rítmico** com *i-frames* escalados pelo julgamento |
| `shield_parry` | `Clique Direito` ou `E` / `L` / `C` | **Bola / Círculo** (`JOY_BUTTON_B`, índice `1`) | Aciona **Escudo Rítmico** (`PERFECT` = *Perfect Parry*; `GREAT` = bloqueio) |
| `pause_game` | `Esc` ou `P` | **Options** (`JOY_BUTTON_START`, índice `6`) | Alterna pausa (sincronizada com `AudioEngine` na Web) |
| `toggle_training_crystal` | `T` | **Triângulo** (`JOY_BUTTON_Y`, índice `3`) | Ativa/desativa o Eco de Cristal de treino na Sprint 5 |

### 2. Contrato `window.ResonantiaBridge` v2 (Web Shell ↔ Godot 4)

| Método / Callback | Direção | Payload & Semântica |
| :--- | :---: | :--- |
| `loadChart(json)` / `loadChartAndStart(json)` | JS → Godot | Valida e carrega `EncounterChart JSON v1`; na Web inicia em modo relógio externo (`AudioEngine`) |
| `setExternalClockMode(enabled)` | JS → Godot | Alterna `RhythmClock` entre relógio externo (Web Audio API) e `AudioStreamPlayer` interno (Desktop) |
| `syncExternalClock(timeSec, playing, durationSec)` | JS → Godot | Atualiza tempo de hardware da trilha em `requestAnimationFrame` sem stutter |
| `setCalibrationOffsetMs(offsetMs)` | JS → Godot | Aplica offset `[-250, +250] ms` imediatamente no `RhythmClock` e devolve ACK JSON |
| `startPlayback()` / `stopPlayback()` / `pausePlayback()` / `resumePlayback()` / `togglePlayback()` | JS → Godot | Controle determinístico de estado de jogo e pausa sincronizado ao Web Shell |
| `setTrainingCrystalEnabled(enabled)` | JS → Godot | Liga/desliga o Eco de Cristal de treino da Sprint 5 |
| `requestTelemetry()` | JS → Godot | Força snapshot imediato (incluindo `score`, `combo`, `max_combo`, `accuracy`, `last_judgment`, `calibration_offset_ms`, `input_mode`, `paused`) |
| `onResonantiaGodotReady()` | Godot → JS | Dispara quando `CathedralArena` está pronta; Web Shell injeta imediatamente `calibrationOffsetMs` salvo no `localStorage` |
| `onResonantiaTelemetry(json)` | Godot → JS | Atualiza barra de telemetria (bar/beat, seção, combo, accuracy, dispositivo ativo, estado de pausa) |
| `onResonantiaResult(json)` | Godot → JS | Retorna ACK/erro padronizado dos comandos da bridge |
| `onResonantiaPauseRequested(paused)` | Godot → JS | Notifica o Web Shell quando o jogador aperta `Esc`/`P`/`Options` dentro da Godot para pausar/retomar o `AudioEngine` em sincronia |
| `onResonantiaTrackFinished(runSummaryJson)` | Godot → JS | Contrato preparado para S6/S7 emitir resumo compatível com `POST /api/tracks/{sha256}/runs` |

### 3. Preparação de Fronteira para Sprints 6 e 7
- **Para a Sprint 6 (Inimigos `Shard`, `Prisma`, `Serafim da Rosácea`):**
  - `ArenaGeometry` já expõe `polar_to_logical(angle_deg, radius_norm)` e `logical_to_screen(pos)` para posicionar eventos do `EncounterChart JSON v1` com precisão na perspectiva 3/4.
  - `PrismaticKnight` já expõe sinais `attack_performed(origin_logical, dir, radius, arc_rad, judgment, power)`, `dash_performed(...)`, `shield_activated(judgment, is_perfect_parry)` e estado `is_invulnerable()` / `is_parry_active()` prontos para colidir com inimigos e projéteis.
- **Para a Sprint 7 (Integração E2E + 4–5 faixas CC0 + uploads):**
  - `web/js/audio-engine.js` já aceita `loadAudioUrl(url)` e `loadAudioBlob(blob)` (MP3/WAV/OGG) com normalização automática de loudness — bastando plugar o fluxo de upload/SSE e catálogo CC0 sem mexer na sincronia interna da Godot.

---

## Backlog da Sprint 5

- **Card #1:** `[Game/Audio] #01 - Áudio Normalizado Sem QOA, RhythmClock v2 (Híbrido + Fim de Faixa) e InputMap Unificado (Teclado/Mouse + PS5 DualSense)` — **[CONCLUÍDO]**
  - *Critérios:* Atualizar `game/scripts/audio/metronome_audio.gd` para sintetizar batidas com **loudness uniforme** (mantendo distinção timbral clara entre downbeat e contratempo sem picos bruscos de volume), regenerar `game/assets/audio/metronome_120bpm.wav` com `compress/mode=0` (PCM 16-bit puro, sem QOA) e exportar cópia espelho em `web/assets/demos/spike-120bpm.wav`; evoluir `game/scripts/audio/rhythm_clock.gd` para suportar modo de **relógio externo** (`external_clock_enabled`, `sync_external_clock(...)`, interpolação monotônica entre frames, `set_calibration_offset_ms`, clamp `[-250, +250] ms`, suporte a `pause`/`resume` sem salto de tempo e sinal `track_finished` quando `loop_enabled == false`) + helper `find_nearest_beat_delta_ms(song_time_sec)`; configurar `InputMap` completo em `game/project.godot` + `game/scripts/core/input_bindings.gd` (Teclado/Mouse + Controle PS5 DualSense: Analógico Esq/D-Pad, Quadrado, X, Bola, Options, Triângulo) + testes headless validando relógio externo, pausa, `track_finished`, offset em ms e mapeamento de ações.
  - *Validação:* `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` (**6/6 PASS**) + `godot_console --headless --audio-driver Dummy --path game --script res://tests/run_all_tests.gd` (**4/4 PASS** · variação de loudness entre as 32 batidas `<= 0.12`, PCM sem QOA, espelho `web/assets/demos/spike-120bpm.wav` gerado e `InputMap` Teclado/Mouse/PS5 validado).
  - *Participação do autor:* Nenhuma (100% automatizado).
  - *Estimativa:* 1h 45m

- **Card #2:** `[Game/Arena] #02 - Cena CathedralArena.tscn (Híbrido Top-Down 3/4), Shaders de Vitral WebGL2, Rosácea-Equalizador, God-Rays e Arcos em Paralaxe` — **[CONCLUÍDO]**
  - *Critérios:* Criar `game/scripts/arena/arena_geometry.gd` encapsulando projeção 3/4 (`Y_SCALE = 0.82`), confinamento circular, conversão polar `(angle_deg, radius_norm)` e conversão de mira do mouse; criar shader `game/shaders/arena_floor_vitral.gdshader` (piso circular de vitral gótico com divisórias de chumbo, brilho radial por `bass`/`mid`/`high`, anel de borda em latão e onda na batida) e `game/shaders/god_rays.gdshader` (feixes prismáticos suaves atrás da arena reagindo à seção `CALM`/`BUILDUP`/`DROP`/`COOLDOWN`); evoluir `VitralPolygon` para compor a **Rosácea-equalizador translúcida** atrás do arco superior; construir `game/scenes/arena/CathedralArena.tscn` + `game/scripts/core/cathedral_arena.gd` com arcos/pilares góticos laterais em paralaxe acoplada ao jogador, câmera com *screen-shake* amortecido e `CathedralArena.tscn` como `run/main_scene` oficial + testes headless validando projeção 3/4, carregamento de shaders Compatibility e resposta às seções/bandas.
  - *Validação:* `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` (**6/6 PASS**) + `godot_console --headless --audio-driver Dummy --path game --script res://tests/run_all_tests.gd` (**6/6 PASS** · `ArenaGeometry` 3/4, shaders WebGL2 `arena_floor_vitral`/`god_rays`/`stained_glass_vitral`, paralaxe e *screen-shake* validados).
  - *Participação do autor:* Nenhuma ainda (inspeção visual acontece no Checkpoint #1).
  - *Estimativa:* 2h 15m

- **Card #3:** `[Game/Rhythm] #03 - Motor de Julgamento Rítmico (RhythmJudge: PERFECT ±45ms / GREAT ±90ms / OFF-BEAT), Guia de Pulso e Telemetria de Run` — **[CONCLUÍDO]**
  - *Critérios:* Criar `game/scripts/combat/rhythm_judge.gd` implementando avaliação em ms contra `EncounterChart.beats[]` (`PERFECT <= 45 ms`, `GREAT <= 90 ms`, `OFF-BEAT > 90 ms`, com flag `EARLY`/`LATE`), política **permissivo-recompensadora (*Hi-Fi RUSH*)**, guarda anti-spam por batida/categoria de ação, multiplicador de combo (`1x`–`4x`), cálculo de `score`, `accuracy` (`0.00–100.00`) e geração do resumo de partida compatível 1:1 com `SubmitRunRequest` da API Java (`score`, `accuracy`, `maxCombo`, `perfectCount`, `greatCount`, `offBeatCount`, `telemetryJson <= 16 KB`); criar guia visual procedural de batida (`game/scripts/effects/beat_guide_overlay.gd`: anel sutil convergindo no piso/pés do Cavaleiro + medidor minimalista de pulso na base da arena + *popups* flutuantes `PERFECT`/`GREAT`/`OFF-BEAT` nas cores oficiais Ciano/Esmeralda/Rubi) + suíte headless determinística (`test_rhythm_judge.gd`) cobrindo fronteiras exatas (`44ms`, `45ms`, `46ms`, `90ms`, `91ms`), anti-spam, wrap de loop, calibração e schema de telemetria.
  - *Validação:* `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` (**6/6 PASS**) + `godot_console --headless --audio-driver Dummy --path game --script res://tests/run_all_tests.gd` (**9/9 PASS** · `test_card03_rhythm_judge.gd` validando fronteiras exatas, multiplicador, anti-spam, wrap-around, `SubmitRunRequest` `< 4 KB` e `BeatGuideOverlay`).
  - *Participação do autor:* Nenhuma (100% automatizado).
  - *Estimativa:* 1h 45m

- **Card #4:** `[Game/Player] #04 - Cavaleiro Prismático Procedural (8 Direções + PS5/Twin-Stick, Golpe Prismático, Dash Rítmico, Escudo/Perfect Parry & SFX)` — **[CONCLUÍDO]**
  - *Critérios:* Criar `game/scenes/player/PrismaticKnight.tscn` + `game/scripts/player/prismatic_knight.gd` com visual 100% procedural fiel ao concept (silhueta abissal `#06060B`, contorno neon Ciano `#00E5FF`, lâmina prismática rotacionada para a mira, escudo geométrico, *slash sweep* luminoso com partículas de faíscas, *afterimages* no Dash e domo hexagonal no Escudo/*Perfect Parry*); implementar movimentação 8 direções no espaço lógico circular da `ArenaGeometry` com suporte fluido a **Teclado+Mouse** e **Controle PS5 DualSense** (Analógico Esq/D-Pad, **Quadrado**=Golpe, **X**=Dash com *i-frames* escalados por `PERFECT`/`GREAT`/`OFF-BEAT`, **Bola**=Escudo com janela `PERFECT PARRY`); criar sintetizador leve `game/scripts/audio/combat_sfx_audio.gd` (SFX PCM curtos para golpe, chime `PERFECT`, `GREAT`, `OFF-BEAT`, dash e parry); expor sinais e hitbox/hurtbox prontos para a Sprint 6 + testes headless (`test_prismatic_knight.gd`) cobrindo confinamento na arena, direção de mira, janelas de *i-frames*, *Perfect Parry* e integração com `RhythmJudge`.
  - *Validação:* `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` (**6/6 PASS**) + `godot_console --headless --audio-driver Dummy --path game --script res://tests/run_all_tests.gd` (**11/11 PASS**, zero leaks · `test_card04_prismatic_knight.gd` validando movimento 8 direções confinado, Golpe, Dash *i-frames*, *Perfect Parry*, `BLOCKED`, `DODGED`, `HIT` e 13 SFX procedurais).
  - *Participação do autor:* Nenhuma ainda (teste presencial acontece no Card #5).
  - *Estimativa:* 2h 15m

- **Card #5:** `[Game/HUD] #05 - Eco de Cristal (Treino Opcional), HUD Minimalista, Pausa (Options/Esc/P) e CHECKPOINT HUMANO #1 (Desktop + Controle PS5)` — **[CONCLUÍDO — CHECKPOINT #1 APROVADO]**
  - *Critérios:* Criar `game/scripts/combat/training_crystal.gd` (Eco de Cristal opcional alternável via `T` / `Triângulo` que recebe o Golpe Prismático com *hitstop* `35 ms`, *screen-shake* suave e faíscas coloridas, além de pulsar uma onda de treino nos downbeats para testar Dash com *i-frames* e Escudo/*Perfect Parry*); implementar HUD in-canvas enxuto na estética Vitral/Latão (Score, Combo + Multiplicador, Accuracy %, indicador discreto de dispositivo `KEYBOARD+MOUSE` / `GAMEPAD`, estado do Escudo/Parry e overlay de **PAUSA** acionado por `Esc`/`P`/`Options`); conectar `CathedralArena` + `PrismaticKnight` + `RhythmJudge` + `TrainingCrystal` + `WebBridge` v2 e validar via testes headless (`test_cathedral_arena.gd`); **PAUSAR PARA CHECKPOINT HUMANO #1**: autor abre na Godot Desktop, testa visual 3/4, *game feel* e controle **PS5 DualSense** físico, aplicando ajustes finos de tuning solicitados antes de seguir para a camada Web.
  - *Validação:* Boot real `godot_console --headless --audio-driver Dummy --path game --quit-after 5` (0 erros) + `test_spike_arena.gd` (**6/6 PASS**) + `run_all_tests.gd` (**14/14 PASS**, zero leaks) + **Checkpoint #1 aprovado pelo autor** (gameplay, ritmo e controles aprovados; autor sinalizou criação de concept arts estilo ficha de RPG em `docs/design-refs/` para elevar a direção de arte e efeitos visuais nas próximas iterações).
  - *Participação do autor:* **CONCLUÍDA (Checkpoint #1)** — gameplay/controles aprovados; evolução visual com fichas de concept art registrada.
  - *Estimativa:* 1h 30m

- **Card #6:** `[Web/Audio] #06 - Motor Web Audio API (/web/js/audio-engine.js), Normalização de Loudness e Sincronia WebBridge v2` — **[CONCLUÍDO]**
  - *Critérios:* Criar `web/js/audio-engine.js` usando `AudioContext` + `decodeAudioData` + análise de pico/RMS para **normalização uniforme de loudness** + `DynamicsCompressorNode` transparente, suportando `loadAudioUrl(url)` (usando `./assets/demos/spike-120bpm.wav` na S5 e pronto para faixas CC0/uploads na S7), `play(loop)`, `pause()`, `resume()`, `stop()` e leitura de tempo compensada (`currentTime - startTime - safeOutputLatency`); evoluir `game/scripts/core/web_bridge.gd` e `web/js/main.js` para o contrato **`ResonantiaBridge` v2** (modo relógio externo, loop `requestAnimationFrame` enviando `syncExternalClock`, sincronia bidirecional de pausa `Esc`/`P`/`Options` ↔ `AudioEngine`, liberação da tecla `Espaço` para o Dash do Cavaleiro sem rolar a página e atualização da barra de telemetria com Combo/Accuracy/Offset ms) + testes headless da bridge v2 e validação de sintaxe/contratos JS.
  - *Validação:* `test_spike_arena.gd` (**6/6 PASS**) + `run_all_tests.gd` (**16/16 PASS**, zero leaks · `test_card06_web_bridge_v2.gd` validando modo relógio externo, offset `-45ms`, pausa/resume bidirecional e `notifyTrackFinished`).
  - *Participação do autor:* Nenhuma (teste nos 4 navegadores acontece no Checkpoint #2).
  - *Estimativa:* 1h 45m

- **Card #7:** `[Web/Calib] #07 - Modal Interativo CALIBRATE AUDIO (Tap-to-Beat Teclado/Mouse/PS5 Gamepad API, Slider -250ms..+250ms e localStorage)` — **[CONCLUÍDO]**
  - *Critérios:* Habilitar o botão **`CALIBRATE AUDIO`** em `web/index.html` e criar `web/js/calibration-modal.js` + estilos Vitral Gótico em `web/css/styles.css`: ao abrir, pausa a arena e apresenta metrônomo limpo 120 BPM via `AudioEngine` com anel visual pulsante; captura batidas de teste via **teclado (`Espaço`/`Enter`), clique no alvo visual e Controle PS5 (`X`/`Quadrado` via `navigator.getGamepads()`)**, calcula mediana aparada (descartando outliers) após 8 batidas, exibe gráfico/lista simples de desvio em ms, oferece **slider manual `-250 ms` a `+250 ms`** (passo `5 ms`) + `RESET`, persiste em `localStorage["resonantia.calibrationOffsetMs"]`, envia imediatamente via `ResonantiaBridge.setCalibrationOffsetMs(ms)` e reaplica no boot da Godot; exibir badge discreto do offset ativo (ex.: `OFFSET: +15 ms`) na telemetria/sidebar + testes unitários da matemática de mediana/outliers e testes headless de aplicação de offset na `WebBridge`.
  - *Validação:* `test_spike_arena.gd` (**6/6 PASS**) + `run_all_tests.gd` (**18/18 PASS**, zero leaks · `test_card07_calibration_contract.gd` validando convenção de sinal `±ms` no `RhythmJudge` e contrato HTML/JS/PS5 Gamepad API/`localStorage`).
  - *Participação do autor:* Nenhuma ainda (calibração com fone/controle real no Checkpoint #2).
  - *Estimativa:* 1h 45m

- **Card #8:** `[Review/Web] #08 - Export Web Single-Thread, CHECKPOINT HUMANO #2 (Cross-Browser, Loudness, Calibração & PS5 Web), Conferência do Monorepo e Fechamento da Sprint 5` — **[CONCLUÍDO — CHECKPOINT #2 APROVADO]**
  - *Critérios:* Executar `.\game\export_web.ps1 -Mode release` verificando tamanho enxuto do bundle (`resonantia.pck < 1 MB`) e subir `docker compose up -d --build web` (e validação opcional com full stack); **PAUSAR PARA CHECKPOINT HUMANO #2**: autor valida `http://localhost:3000` em **Chrome, Edge, Opera GX e Brave** (volume uniforme sem oscilação da Sprint 1, sincronia rítmica, modal `CALIBRATE AUDIO` com teclado e PS5 + persistência em `localStorage`, gameplay completo no navegador com controle PS5 e Teclado+Mouse); rodar conferência completa das suítes do monorepo (`game`, `api`, `worker`, `ml`, `docs/contracts`), registrar evidências reais em `docs/sprints/sprint-05.md` e preparar PR `sprint/05-godot-arena-knight` → `main` para revisão/merge pelo autor.
  - *Validação:* Export Web release gerado sem erros (`resonantia.pck = 0,842 MB < 1 MB`), **Checkpoint #2 aprovado pelo autor** no navegador (`http://localhost:3000`) e **279/279** testes do monorepo aprovados sem *skips*.
  - *Participação do autor:* **CONCLUÍDA (Checkpoint #2 aprovado)** — pronta para revisão/merge da PR na `main`.
  - *Estimativa:* 1h 30m

---

## Definition of Done & Conferência da Sprint 5

Antes de abrir a PR `sprint/05-godot-arena-knight` → `main`, todas as verificações abaixo deverão ser executadas com sucesso e registradas no fechamento desta sprint:

| Camada / Verificação | Comando Reproduzível | Critério de Aprovação |
| :--- | :--- | :--- |
| **Godot 4.7.2 Headless (`game`)** | `godot_console --headless --audio-driver Dummy --path game --script res://tests/run_all_tests.gd` | 100% PASS (`test_spike_arena`, `test_rhythm_judge`, `test_prismatic_knight`, `test_cathedral_arena` + contratos `WebBridge` v2 e `InputMap`) |
| **Export Web Single-Thread (`game` → `web`)** | `.\game\export_web.ps1 -Mode release` | Build sem erros, `GL Compatibility` + Single-Thread preservados, `resonantia.pck < 1 MB` |
| **API Java 21 / Spring Boot 3 (`api`)** | `.\api\mvnw.cmd -f api\pom.xml -B test` | Zero regressões (84/84 PASS) |
| **Worker, ML & Contratos (`worker`, `ml`, `docs/contracts`)** | `pytest` nos containers `resonantia-worker:test` e `resonantia-ml:test` | Zero regressões |
| **Validação Cross-Browser Real (Checkpoint #2)** | `docker compose up -d --build web` → `http://localhost:3000` (Chrome, Edge, Opera GX, Brave) | Loudness uniforme (adendo S1 resolvido), `CALIBRATE AUDIO` funcional com `localStorage`, Cavaleiro responsivo em Teclado+Mouse e Controle PS5 DualSense |

---

## Fechamento da Sprint 5 — Evidências Reais & Conferência do Monorepo

- **Data do fechamento:** 2026-12-05

### 1. Bundle Web Export Single-Thread (`web/game-export/`) & Validação Presencial
- **Comando de exportação:** `godot_console --headless --path game --export-release "Web" "..\web\game-export\resonantia.html"` (GL Compatibility / WebGL2 Single-Thread, zero erros).
- **Tamanhos reais gerados em disco:**
  - `resonantia.pck`: **`0,842 MB`** (`883.024 B` — abaixo da meta `< 1 MB`, mantendo áudio musical fora do `.pck` via Web Audio API).
  - `resonantia.js`: `0,267 MB` (`279.815 B`).
  - `resonantia.wasm`: `37,684 MB` (`39.514.754 B`).
  - `resonantia.audio.worklet.js` + `resonantia.audio.position.worklet.js`: `0,010 MB` (`10.271 B`).
- **Checkpoints Presenciais Aprovados:**
  - **Checkpoint #1 (Godot Desktop + Controle PS5 DualSense):** arena Híbrida Top-Down 3/4, controles Teclado+Mouse e PS5 (`Analógico Esq/D-Pad`, `Quadrado`, `X`, `Bola`, `Triângulo`, `Options`), `RhythmJudge` estilo *Hi-Fi RUSH*, `TrainingCrystal` e `ArenaHud` aprovados.
  - **Checkpoint #2 (Navegador em `http://localhost:3000`):** Web Audio API normalizado, `WebBridge` v2, modal `CALIBRATE AUDIO` (Tap-to-Beat + slider + `localStorage`) e gameplay no browser aprovados.

### 2. Conferência Final das Suítes do Monorepo (**279/279** Testes Passando)

| Camada / Verificação | Comando Executado | Resultado |
| :--- | :--- | :---: |
| **Godot 4.7.2 Headless — Sprint 5 (`game`)** | `godot_console --headless --audio-driver Dummy --path game --script res://tests/run_all_tests.gd` | **18/18 PASS** (0 leaks) |
| **Godot 4.7.2 Headless — Regressão Spike (`game`)** | `godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd` | **6/6 PASS** |
| **API Java 21 / Spring Boot 3 (`api`)** | `.\api\mvnw.cmd -f api\pom.xml -B test` | **84/84 PASS** (`17,27 s`) |
| **Worker Python 3.12 / PyTorch CPU (`worker`)** | `docker run --rm resonantia-worker:test pytest -v` | **70/70 PASS** (`8,73 s`) |
| **Contrato `EncounterChart JSON v1` (`docs/contracts`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-worker:test pytest -v -p no:cacheprovider /repo/docs/contracts/test_encounter_chart_contract.py` | **11/11 PASS** (`2,08 s`) |
| **ML Python 3.12 / PyTorch CPU (`ml`)** | `docker run --rm -v "${PWD}:/repo:ro" resonantia-ml:test pytest -v` | **90/90 PASS** (`15,37 s`) |

### 3. Fronteira Registrada para o Passe de Arte & Sprint 6 (Inimigos & Serafim Boss)
1. **Passe de Direção de Arte & Efeitos Visuais (pré-Sprint 6):** o autor iniciou a coleta de referências locais de personagem/inimigos/boss (protegidas no `.gitignore` via `docs/design-refs/concept-art-ai-generated-*` e `docs/design-refs/drafts/`). Antes de iniciar os cards de gameplay da Sprint 6, faremos um passe dedicado para elevar a arte do Cavaleiro (**Orfeu**) e os efeitos visuais (*shaders*, partículas, *slash* e impacto).
2. **Contratos prontos para `Shard`, `Prisma` e `Serafim da Rosácea` (Sprint 6):** `ArenaGeometry.polar_to_logical(angle_deg, radius_norm)`, `PrismaticKnight.consume_incoming_hit(source_logical)` (`PERFECT_PARRY`/`BLOCKED`/`DODGED`/`HIT`), `RhythmClock.track_finished` e `RhythmJudge.build_run_summary()` (1:1 com `SubmitRunRequest`) já estão estáveis e cobertos por testes headless.
3. **Contratos prontos para E2E & Catálogo CC0 (Sprint 7):** `web/js/audio-engine.js` já suporta `loadAudioUrl(url)` e `loadAudioBlob(blob)` com normalização de loudness e relógio de hardware sincronizando a `WebBridge` v2.
