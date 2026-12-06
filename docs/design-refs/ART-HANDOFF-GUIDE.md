# Guia de Direção de Arte & Handoff para Artistas 2D — **RESONANTIA**

> **Para quem é este guia:** qualquer artista 2D (ilustrador, animador de sprites, artista de cenário ou VFX artist) que queira **substituir ou refazer a arte procedural atual do RESONANTIA por arte 2D final**, mantendo 100% de compatibilidade com a câmera, shaders WebGL2, hitboxes e ritmo do jogo na Godot 4.7+.

---

## 1. Bíblia Visual Global (Regras Inegociáveis)

### 1.1. Câmera, Resolução e Projeção
- **Resolução lógica do viewport:** `1280 × 720 px` (`aspect: keep`, `stretch: canvas_items`).
- **Perspectiva:** **Híbrida Top-Down 3/4** com compressão vertical oficial **`Y_SCALE = 0.82`**.
  - Um círculo lógico de raio `R` no chão aparece na tela como uma elipse de raio horizontal `R` e raio vertical `R × 0.82`.
  - Centro da arena jogável: **`(640, 412)`** · Raio jogável: **`295 px`** (elipse de `590 × 484 px` no chão).
- **Resolução de Produção (2× Super-Sampling):** desenhar todos os personagens/entidades em **2× o tamanho final em tela** (ex.: personagem de ~76 px na tela desenhado em canvas de `256 × 256 px`, importado em escala `0.5`) para manter linhas nítidas em monitores HiDPI / 1440p / 4K.

### 1.2. Escola Gráfica (Anti-IA / Estética Autoral)
- **Linha & Sombra (*Hard Black Ink*):** contornos externos firmes em tinta preta (`#07070D`, espessura final de **`2–3 px`** em 720p) e **grandes blocos chapados de sombra preta** (escola **Hades / Jen Zee / Mike Mignola** + **Curse of the Dead Gods** + **Darkest Dungeon**).
- **Zero Aerógrafo Borrado:** evitar gradientes neon pastéis esfumaçados e excesso de micro-filigranas que viram ruído em movimento. Usar **2–3 degraus sólidos de cel-shading** + **divisórias grossas de chumbo (`#12121A`)** separando cores de joia.
- **Luz Principal:** vem da **Rosácea no topo central `(640, 206)`** descendo sobre a arena — aplica *rim-light* fino e cortante nas arestas voltadas para cima.
- **Hierarquia Tonal (Legibilidade de Combate 10/10):**
  - **Fundo distante:** valor `V <= 18%`, baixa saturação.
  - **Piso da arena (centro):** valor `V <= 28%`, contraste contido (*Hades*).
  - **Personagens, telegrafias e projéteis:** valor alto (`V = 65–100%`) com contorno de tinta preta destacando sobre qualquer painel do vitral.

### 1.3. Paleta Oficial (Hex)

| Papel Semântico | Cor | Hex | Uso Obrigatório |
| :--- | :--- | :---: | :--- |
| **Tinta / Sombra Dura** | Abismo Ink | `#07070D` | Contornos externos, sombras chapadas e soldas de chumbo |
| **Armadura Base** | Obsidiana / Aço | `#151726` / `#2B304A` | Corpo do Orfeu e estruturas metálicas |
| **Latão Envelhecido** | Ouro / Latão | `#D9A441` / `#F5D27D` | Detalhes pontuais (gola, guarda da lira, molduras, UI) |
| **Orfeu / `PERFECT` / Agudos** | Ciano Prismático | `#00E5FF` / `#F0FDFF` | Contorno/lâmina/viseira do Orfeu, *Perfect Parry*, `PERFECT` |
| **Pulso Base / `CALM`** | Ametista / Violeta | `#A855F7` / `#7C3AED` | Rosácea, manto interno, atmosfera base |
| **`Prisma` (Ranged) / `GREAT` / Médios** | Esmeralda | `#10B981` / `#34D399` | Inimigo ranged `Prisma`, projéteis de `onset`, `GREAT` |
| **`Shard` (Melee) / `DROP` / Perigo** | Rubi / Âmbar | `#F43F5E` / `#F59E0B` | Inimigo melee `Shard`, telegrafias de ataque, `Serafim` no `DROP`, `OFF-BEAT` |

### 1.4. Formato Técnico de Entrega (Godot 4 WebGL2)
- **Arquivos:** `PNG` 32-bit RGBA (fundo 100% transparente, sem *premultiplied alpha* borrado), organizados em `game/assets/sprites/<entidade>/`.
- **Nomenclatura:** `snake_case` descritivo — ex.: `orfeu_front_run_01.png` ou spritesheet uniforme `orfeu_sheet.png` (grade quadrada exata, sem *trim* irregular).
- **Orçamento Web Export:** o bundle `.pck` final deve permanecer enxuto (`< 8–12 MB` mesmo com arte 2D completa), usando compressão lossless/WebP/VRAM adequada no `.import` da Godot.

---

## 2. Especificação Elemento por Elemento

### Elemento 1 — **Orfeu** (Protagonista · Cavaleiro Prismático)
- **Conceito:** Guerreiro-músico gótico em armadura obsidiana sóbria, manto assimétrico escuro (forro vitral ametista), elmo ogival vertical, penacho cinético luminoso, **Espada-Diapasão (Lâmina da Lira)** e **Escudo Ogival de Vitral**.
- **Tamanho em tela / Canvas:** `~76 px` de altura em 720p → desenhar em **`256 × 256 px`** por frame (escala `0.5`), **pivô fixo nos pés em `(128, 224)`**.
- **Direções obrigatórias:** `4` vistas reais (`front`, `back`, `left`, `right`).
- **Lista de Animações:**
  - `idle`: 4 frames (respiração sutil sincronizada a 1 compasso).
  - `run`: 6 ou 8 frames em loop (ciclo firme de corrida com manto aberto atrás).
  - `attack_a` / `attack_b`: 4 frames cada (`1 anticipation + 1 smear pose + 2 follow-through`, alternando forehand/backhand). **Não pintar o arco de corte no sprite do corpo** — o arco entra como camada VFX separada para mudar de cor em `PERFECT`/`GREAT`/`OFF-BEAT`!
  - `dash`: 2 frames (arrancada esticada + recuperação).
  - `shield_guard`: 3 frames (erguendo o Escudo Ogival à frente do torso).
  - `hurt`: 2 frames (recuo breve).
- **Dica de separação de camadas (opcional):** se o artista entregar o **penacho** e/ou **forro do manto** em camada separada (ou deixar a física do penacho via código), eles continuam reagindo em tempo real ao BPM da música!
- **Referências:** *Hades* (Zagreus), *Hyper Light Drifter*, *Blasphemous* (elmo), *Hollow Knight* (manto), *Transistor* (espada), *Celeste* (penacho).
- **Ponto de plug na Godot:** substituir/estender `OrfeuVisualRig` em [PrismaticKnight.tscn](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/scenes/player/PrismaticKnight.tscn) sem alterar [prismatic_knight.gd](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/scripts/player/prismatic_knight.gd).

---

### Elemento 2 — **Fundo da Catedral** (Nave, Rosácea, Neblina & Grades)
- **Conceito:** Nave gótica monumental em **3 planos reais de paralaxe**, envolvendo a arena suspensa sobre o abismo.
- **Dimensões obrigatórias (com overscan para paralaxe):**
  - `bg_far_nave.png` (**paralaxe `0.25x`**, `z = -28`): **`1360 × 760 px`** — colunas altas, abóbadas ogivais, 4 janelas lanceoladas verticais e gradiente abissal profundo.
  - `bg_mid_rosacea_arch.png` (**paralaxe `0.42x`**, `z = -26`): **`1360 × 760 px`** (RGBA) — grande arco de pedra esculpida emoldurando a Rosácea centrada em `(680, 226)`.
  - `bg_rosacea_tracery_mask.png` (**`600 × 600 px`**, RGBA): traceria de pedra e chumbo **opaca** com os **vidros vazados em transparência** (ou canal de máscara) para o shader [stained_glass_vitral.gdshader](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/shaders/stained_glass_vitral.gdshader) continuar acendendo o equalizador por `bass`/`mid`/`high` por trás da arte desenhada!
  - `fg_wrought_iron_arches.png` (**paralaxe `1.0x`**, `z = 20`): **`1408 × 780 px`** (RGBA) — silhuetas escuras de arcos ogivais, grades de ferro forjado com pontas de lança e correntes laterais deixando o centro (`x = 240..1040`) 100% livre para gameplay.
- **Referências:** *Hollow Knight* (*City of Tears*), *Blasphemous* (*Mother of Mothers*), *Castlevania: SotN* (*Royal Chapel*), *Ender Lilies*.
- **Ponto de plug na Godot:** [CathedralArena.tscn](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/scenes/arena/CathedralArena.tscn) (`CathedralBackdropLayer`, `BackdropRosacea`, `GothicParallaxLayer`).

---

### Elemento 3 — **Arena Circular 3/4** (Piso Vitral + Pedestal de Cantaria)
- **Conceito:** Plataforma elevada circular vista em 3/4 sobre o abismo, com mosaico de vitral sóbrio no centro e borda espessa de cantaria esculpida + 8 marcos cardeais de latão.
- **Geometria obrigatória (exata para bater com a hitbox circular!):**
  - Canvas **`1280 × 1080 px`** (escala `0.5` → `640 × 540 px` em tela), centrado no ponto **`(640, 412)`** da cena.
  - Borda jogável da elipse de vitral: raio horizontal **`rx = 295 px`**, raio vertical **`ry = 242 px`** (`295 × 0.82`).
  - Altura da parede frontal do pedestal de pedra: **`34–40 px`** em tela abaixo da elipse.
- **Camadas recomendadas (2 PNGs):**
  1. `arena_pedestal_and_rim.png`: parede frontal de cantaria, nichos ogivais, anel externo de pedra e 8 marcos de latão (com o miolo do vitral transparente).
  2. `arena_vitral_lead_overlay.png`: apenas as divisórias de chumbo, trincas artesanais e detalhes pintados sobre o vidro — permitindo manter o shader reativo [arena_floor_vitral.gdshader](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/shaders/arena_floor_vitral.gdshader) (painéis sob o Orfeu + onda rítmica) brilhando por baixo!
- **Regra crítica de contraste:** luminosidade média do centro do piso **≤ 28%**.
- **Referências:** *Hades* (*Tartarus* / *Elysium*), *Curse of the Dead Gods*, *Transistor* (*Cloudbank*).
- **Ponto de plug na Godot:** [arena_floor.gd](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/scripts/arena/arena_floor.gd) (`ArenaFloor`).

---

### Elemento 4 — **Eco de Cristal** (Monólito de Treino)
- **Conceito:** Relicário/monólito assimétrico de vitral Rubi/Ametista engastado em latão, com 3 lascas satélites orbitando e rachaduras progressivas até estilhaçar.
- **Tamanho em tela / Canvas:** `~86 px` de altura → **`256 × 256 px`** (escala `0.5`), pivô na sombra `(128, 224)`.
- **Sprites obrigatórios:**
  - `crystal_stage_0_intact.png` (intacto)
  - `crystal_stage_1_cracked.png` (rachaduras iniciais com luz interna)
  - `crystal_stage_2_critical.png` (prestes a quebrar, núcleo branco/ciano vazando)
  - `crystal_satellite_01..03.png` (`64 × 64 px` cada, orbitam por código com depth-sorting 3/4 real!)
  - `crystal_reform_seal.png` (`128 × 128 px`, runa de reforma no chão enquanto estilhaçado).
- **Referências:** *Hollow Knight* (*Crystal Peak* / *Soul Totems*), *Transistor* (*The Process*), *Hades* (*Skelly*).
- **Ponto de plug na Godot:** [training_crystal.gd](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/scripts/combat/training_crystal.gd).

---

### Elemento 5 — **`Shard`** (Inimigo Melee — Sprint 6)
- **Conceito:** Estilhaço/sentinela melee agressivo feito de vidro Rubi/Âmbar + armadura de chumbo afiada (como uma lâmina de vitral viva que flutuando se inclina para o bote).
- **Paleta dominante:** **Rubi (`#F43F5E`) + Âmbar (`#F59E0B`) + Chumbo (`#07070D`)**.
- **Tamanho em tela / Canvas:** `~62 px` de altura (menor e mais rápido que o Orfeu) → **`192 × 192 px`** (escala `0.5`), pivô na sombra `(96, 168)`.
- **Animações (2 lados basta, com `flip_h`):**
  - `hover_move`: 4 frames (avanço inclinado no ritmo).
  - `telegraph`: 2 frames (1 batida antes do bote — corpo recua e brilha em Âmbar/Branco!).
  - `lunge_attack`: 3 frames (estocada cortante).
  - `hurt`: 1 frame (flash branco) — a morte usa o sistema `VitralShatterFx` com paleta Rubi/Âmbar!
- **Referências:** *Hollow Knight* (*Primal Aspid* / *Mantis*), *Hyper Light Drifter* (*Dirks* / *Crystal Spiders*), *Hades* (*Wretches*).
- **Art Bible & Ponto de plug na Godot:** [enemies-art-bible.md](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/docs/design-refs/enemies-art-bible.md) · substituir/estender `ShardVisualRig` em [shard_visual_rig.gd](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/scripts/enemies/shard_visual_rig.gd) mantendo `set_state`, `update_rig`, `pulse_on_beat` e `get_shatter_palette()`.

---

### Elemento 6 — **`Prisma`** (Inimigo Ranged — Sprint 6)
- **Conceito:** Monólito/octaedro flutuante hierático em **Esmeralda Luminosa (`#10B981`)** cercado por anéis geométricos de **Latão (`#D9A441`)** que se abrem como diafragma para disparar projéteis nos `onsets` musicais.
- **Paleta dominante:** **Esmeralda (`#10B981` / `#34D399`) + Latão (`#D9A441`) + Chumbo (`#07070D`)**.
- **Tamanho em tela / Canvas:** `~68 px` de altura → **`192 × 192 px`** (escala `0.5`), pivô na sombra `(96, 168)`.
- **Animações (rotação/simetria reduz custo de produção!):**
  - `idle_orbit`: 4 frames (anéis de latão girando).
  - `charge_onset`: 3 frames (facetas abrem expondo núcleo branco-esmeralda).
  - `fire_recoil`: 2 frames (disparo com recuo).
  - **Projétil (`prisma_bolt.png`):** `64 × 32 px` (losango/agulha esmeralda com núcleo branco puro e contorno escuro — leitura instantânea sobre o piso!).
- **Referências:** *Transistor* (*YoungLady* / *Snapshot*), *Hyper Light Drifter* (torres/drones cristalinos), *Hades* (*Brimstone* / *Spreaders*).
- **Art Bible & Ponto de plug na Godot:** [enemies-art-bible.md](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/docs/design-refs/enemies-art-bible.md) · substituir/estender `PrismaVisualRig` em [prisma_visual_rig.gd](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/scripts/enemies/prisma_visual_rig.gd) mantendo `set_state`, `update_rig`, `pulse_on_beat`, `draw_prisma_bolt` e `get_shatter_palette()`.

---

### Elemento 7 — **`Serafim da Rosácea`** (Boss — Sprint 6)
- **Conceito:** Entidade monumental inspirada diretamente no topo direito de [start-screen-concept.jpg](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/docs/design-refs/start-screen-concept.jpg) — anéis concêntricos de vitral e latão ao redor de um olho/núcleo solar radiante, com **6 asas prismáticas de vitral** que se abrem dramaticamente nas seções `DROP / CLIMAX`.
- **Paleta dominante:** **Ciano + Ametista + Rubi/Âmbar** (muda o acento conforme a fase da música) + **Latão Envelhecido** + **Tinta Preta**.
- **Tamanho em tela / Canvas:** `~240–270 px` de envergadura → construir em **partes modulares separadas** para animação fluida e leve na Godot (evitando spritesheets gigantes de 4K!):
  - `seraph_core_eye.png` (`160 × 160 px`) — núcleo central pulsante.
  - `seraph_inner_ring.png` (`256 × 256 px`) — anel interno de vitral (gira horário por código).
  - `seraph_outer_ring.png` (`384 × 384 px`) — anel externo de chumbo e latão (gira anti-horário por código).
  - `seraph_wing_large.png` (`220 × 120 px`, pivô na raiz) — reutilizada/espelhada para as 6 asas articuladas batendo no ritmo!
  - `seraph_halo_crown.png` (`320 × 160 px`) — coroa ogival superior.
- **Referências:** *Bayonetta* (anjos geométricos), *Blasphemous* (bosses sacros monumentais), *Hollow Knight* (*The Radiance*), *Hades* (fases de boss com mudança de arena).
- **Art Bible & Ponto de plug na Godot:** [enemies-art-bible.md](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/docs/design-refs/enemies-art-bible.md) · substituir/estender `SeraphVisualRig` em [seraph_visual_rig.gd](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/scripts/boss/seraph_visual_rig.gd) mantendo `set_phase`, `update_rig`, `pulse_on_beat` e `get_shatter_palette()`.

---

### Elemento 8 — **VFX, Estilhaços & UI/HUD**
- **Regra de ouro para VFX em sprites:** exportar **sempre em Branco Puro + Contorno Preto (`#FFFFFF` + `#07070D`)** sobre fundo transparente para o código da Godot tintar dinamicamente (`modulate`) em **Ciano (`PERFECT`)**, **Esmeralda (`GREAT`)** ou **Rubi (`OFF-BEAT` / Perigo)**!
- **Pacote enxuto de sprites VFX recomendados:**
  - `vfx_slash_smear_01..03.png` (`256 × 192 px`): 3 frames de arco de corte gráfico (*Hollow Knight* / *Hades*).
  - `vfx_impact_star_01..03.png` (`128 × 128 px`): explosão geométrica de 4/8 pontas (*Hi-Fi RUSH*).
  - `vfx_parry_rosacea.png` (`256 × 256 px`): mini-rosácea facetada do `Perfect Parry`.
  - `vfx_vitral_shard_01..06.png` (`48 × 48 px` cada): 6 formatos irregulares de caco de vidro com borda de chumbo para plugar direto no [vitral_shatter_fx.gd](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/scripts/effects/vitral_shatter_fx.gd).

---

## 3. Como Plugar a Arte Final na Godot Sem Quebrar Lógica ou Testes

A arquitetura do `/game` separa **100% lógica de combate** (`PrismaticKnight`, `RhythmJudge`, `ArenaGeometry`, `TrainingCrystal`) de **renderização visual** (`OrfeuVisualRig`, `ShardVisualRig`, `PrismaVisualRig`, `SeraphVisualRig`, `ArenaFloor`, `CathedralBackdropLayer`, `CombatVfxLayer`, `VitralShatterFx`):
1. Colocar os PNGs finais em `game/assets/sprites/<entidade>/`.
2. Dentro do respectivo `*VisualRig` (ou nó visual filho), adicionar `AnimatedSprite2D` / `Sprite2D` com o mesmo pivô nos pés e aplicar um pequeno shader de *hit-flash* (`u_flash_amount`) + *outline*.
3. Conferir todas as entidades lado a lado sob a iluminação real da Catedral abrindo [ArtShowcase.tscn](file:///c:/Users/Administrador/OneDrive/%C3%81rea%20de%20Trabalho/resonantia/game/scenes/ui/ArtShowcase.tscn) na Godot e pressionando **`Shift+F6`** (teclas `1`–`5` para estados, `Space` para pulso 120 BPM, `R` para girar o Orfeu).
4. Manter os métodos públicos e sinais (`update_rig`, `get_facing_name`, `set_state`, `set_phase`, `get_shatter_palette`, `spawn_shatter`, `get_cardinal_marker_count`) → **todos os testes headless (`run_all_tests.gd`), hitboxes, controles PS5 e sincronia Web Audio continuam passando sem alterar 1 linha da lógica do jogo!**
