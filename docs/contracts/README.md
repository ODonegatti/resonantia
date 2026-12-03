# Contratos Oficiais — RESONANTIA

Este diretório centraliza os contratos JSON versionados compartilhados entre `/worker` (Python/PyTorch), `/api` (Spring Boot), `/web` (Web Shell) e `/game` (Godot 4).

## `EncounterChart JSON v1`

- **Schema:** [`encounter-chart.v1.schema.json`](encounter-chart.v1.schema.json) (`JSON Schema Draft 2020-12`)
- **Fixture Demo (120 BPM):** [`../../web/assets/demos/spike-120bpm.chart.json`](../../web/assets/demos/spike-120bpm.chart.json)
- **Suíte de Validação:** [`test_encounter_chart_contract.py`](test_encounter_chart_contract.py)

### Política de Versionamento e Determinismo
1. O contrato `1.0` é **agnóstico de transporte**: não contém URLs de storage, CDN ou endpoints HTTP, garantindo que o payload gerado pelo worker a partir do `sha256` seja idêntico nos modos Full-Stack e Estático.
2. Todos os timestamps (`time_sec`, `start_sec`, `end_sec`, `telegraph_sec`) são expressos em **segundos** (`float`), alinhados diretamente ao relógio de áudio (`AudioStreamPlayer.get_playback_position()`) na Godot 4.
3. Posições na arena circular usam **coordenadas polares normalizadas** (`angle_deg` ∈ `[0, 360)` e `radius_norm` ∈ `[0, 1]`).
4. Quebras incompatíveis de estrutura exigem nova versão (`v2`) e novo arquivo de schema sem quebrar consumidores `v1`.

### Mapeamento Áudio → Paleta de Vitral → Entidades MVP

| Campo / Enum | Valores Permitidos | Papel no Vitral & Combate (MVP) |
| :--- | :--- | :--- |
| `band` | `BASS`, `MID`, `HIGH` | `BASS` = Rubi/Âmbar (`#F43F5E`/`#F59E0B`), `MID` = Esmeralda (`#10B981`), `HIGH` = Ciano (`#00E5FF`). |
| `sections[].type` | `CALM`, `BUILDUP`, `DROP`, `COOLDOWN` | Ritmo macro da arena, iluminação da rosácea e entrada do Boss no `DROP`. |
| `events[].type` | `SPAWN_ENEMY`, `ENEMY_ATTACK`, `ARENA_PULSE`, `BOSS_PHASE` | Ações sincronizadas ao relógio da música com `telegraph_sec` explícito. |
| `events[].enemy_type` | `SHARD`, `PRISMA`, `SERAPH_ROSACEA` | Hard cap de **3 entidades inimigas** do MVP. `BOSS_PHASE` exige `SERAPH_ROSACEA`; `ARENA_PULSE` não possui inimigo (`null`/omitido). |

### Validação Reproduzível (via Docker `test` stage)

```powershell
docker build --target test -t resonantia-worker:test ./worker
docker run --rm -v "${PWD}:/repo:ro" resonantia-worker:test pytest -v -p no:cacheprovider /repo/docs/contracts/test_encounter_chart_contract.py
```
