# Bíblia Técnica de Iluminação 2.5D (Estilo Raytracing & PBR em WebGL2) — **RESONANTIA**

> **Problema resolvido:** Formas procedurais 2D (`_draw()`) sem resposta física de superfície, normais 3D, sombras projetadas reais e bloom HDR denunciam o aspecto "vetorial/scriptado".  
> **Solução técnica (Godot 4.7 `gl_compatibility` / WebGL2):** Combinar **pontos de luz reais com sombras PCF13**, **normais 3D procedurais + reflexo especular Fresnel (PBR)**, **sombras analíticas 2.5D de penumbra suave + luz rebatida (GI)**, **cáusticas cromáticas de vitral**, **micro-textura pictórica** e **HDR 2D com Tonemap Filmic + Bloom físico** — mantendo 60 FPS no Desktop e no Navegador (Single-Thread WebGL2).

---

## 1. Arquitetura das 5 Camadas de Luz & Sombra

| Camada | Arquivo / Nó Godot | O que faz na prática | Referência Principal |
| :--- | :--- | :--- | :--- |
| **1. HDR 2D & Bloom Óptico** | `project.godot` (`hdr_2d = true`) + `WorldEnvironment` (`BG_CANVAS`, `canvas_max_layer = 0`, `Filmic`) | Só picos emissivos e reflexos especulares (`> 0.96` RGB) geram halo óptico físico; UI (`CanvasLayer >= 1`) permanece 100% nítida | **Replaced** / **Ori and the Will of the Wisps** |
| **2. Pontos de Luz & Braseiros** | `CathedralLightingRig` (`CanvasModulate` + `PointLight2D` + `LightOccluder2D` + 4 Braseiros Góticos 3/4) | Luz principal da Rosácea (fria/música, com sombras reais PCF13) contrastando com **4 Braseiros quentes de fogo âmbar** na borda da arena + luz dinâmica no Orfeu, Eco de Cristal e inimigos/Boss | **Curse of the Dead Gods** / **Darkwood** / **Eastward** |
| **3. Piso Vitral PBR & Cáusticas** | `game/shaders/arena_floor_vitral.gdshader` | Normais 3D matemáticas por painel (vidro martelado brilhante `roughness 0.14`, chumbo chanfrado, cantaria fosca `0.86`, latão escovado `0.20`), reflexo especular de todas as 8 luzes, sombras 2.5D de penumbra suave, luz rebatida sob entidades e cáusticas cromáticas | **V Rising** / **Path of Exile 2** (*Radiance Cascades* / luz em vitrais) / **Diablo IV** |
| **4. Volume 3D & Granulação nas Entidades** | `game/shaders/entity_lit_vitral.gdshader` | Normal 3D cilíndrica/facetada via coordenadas locais + micro-textura orgânica de tinta/metal martelado (remove aspecto plano de script), *rim-light* quente dos braseiros + luz fria da Rosácea, *floor bounce GI* e *boost* HDR nos cristais/lâmina | **Hades II** / **Dead Cells** / **Replaced** |
| **5. Óptica Cinematográfica** | `game/shaders/cathedral_post_fx.gdshader` | Dispersão prismática sutil nas bordas extremas da lente, granulação fina de papel/filme (~2%) unificando as camadas e vinheta gótica suave | **Darkest Dungeon** / **Blasphemous** |

---

## 2. Por que Híbrido (e não Compute Shaders / `CanvasGroup + light()`)?
- O `/game` tem requisito rígido de exportação **WebGL2 Single-Thread (`gl_compatibility`)** (`AGENTS.md`).
- **Compute Shaders** (usados em implementações Vulkan de *Radiance Cascades*) **não existem em WebGL2**.
- **`CanvasGroup` + função `light()` customizada** possui bugs conhecidos no backend Compatibility/WebGL2 (clipping/tela branca).
- Portanto, o pipeline usa:
  1. `PointLight2D` + `LightOccluder2D` + `CanvasModulate` nativos na arquitetura/piso da Catedral;
  2. Iluminação **analítica 3D multi-luz + sombras de penumbra suave + GI + cáusticas** diretamente em `fragment()` com loops fixos (100% determinístico em GLSL ES 3.0 / WebGL2), evitando também o bug clássico de *self-shadowing* de `LightOccluder2D` sobre o próprio tronco dos personagens!

---

## 3. Lista Consolidada de Referências em Jogos (para conferência)
1. **Replaced** (*Sad Cat Studios*): referência máxima de **iluminação cinematográfica 2.5D / pseudo-raytracing** sobre arte 2D — *rim-lights* recortados, reflexos especulares no piso, névoa volumétrica e bloom HDR físico.
2. **Curse of the Dead Gods** (*Passtech Games*): contraste dramático **braseiros de fogo quente vs. sombras abissais frias** em arena isométrica/3/4, onde os pontos de luz esculpem a leitura do combate.
3. **Eastward** (*Pixpil*): iluminação 2D multi-fonte rica em **luz colorida rebatida (bounce)** de tochas, magias e cristais sobre paredes e piso.
4. **Hades / Hades II** (*Supergiant Games*): equilíbrio entre iluminação dramática/especular na arena e legibilidade absoluta de combate, com *rim-lighting* nos personagens e piso de contraste controlado.
5. **Dead Cells** (*Motion Twin*): uso de **normais dinâmicas em 2D** fazendo personagens e armas reagirem a tochas, explosões e fontes mágicas em tempo real.
6. **Path of Exile 2** (*Grinding Gear Games* — *Radiance Cascades*) & **V Rising** (*Stunlock Studios*): iluminação gótica de catedral com **sombras direcionais suaves** e **projeção de luz/cáusticas através de vitrais coloridos** sobre o piso de pedra.
7. **Darkwood** (*Acid Wizard Studio*): sombras 2D projetadas em tempo real por oclusores criando sensação imediata de profundidade física em perspectiva top-down.
8. **Ori and the Will of the Wisps** (*Moon Studios*): **HDR Bloom físico calibrado** onde apenas núcleos luminosos e reflexos intensos "florescem", mantendo o restante da arte nítido e pictórico.
