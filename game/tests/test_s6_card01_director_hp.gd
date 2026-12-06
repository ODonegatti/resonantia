class_name TestS6Card01DirectorHp
extends RefCounted

## Suite headless do Card #1 (Sprint 6):
## - EncounterChart parseia onsets[] e ordena events[] (com fixture real spike-120bpm.chart.json)
## - EncounterDirector dispara telegrafia (time_sec - telegraph_sec), selos runicos,
##   eventos SPAWN_ENEMY / ENEMY_ATTACK / BOSS_PHASE / ARENA_PULSE e reset no wrap de loop
## - PrismaticKnight HP/Dano/i-frames pos-dano, cura Rally (+4 HP no Perfect Parry),
##   quebra de combo ao tomar dano e derrota limpa em 0 HP
## - CombatSfxAudio sintetiza os 5 novos SFX da Sprint 6 e RhythmJudge exporta campos de combate.


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("s6_card01_encounter_director_telegraph_dispatch_and_loop", func() -> void:
		_test_director_scheduling(tree, h)
	)
	h.run_test("s6_card01_orfeu_hp_rally_post_hit_iframes_and_defeat", func() -> void:
		_test_knight_hp_and_defeat(tree, h)
	)


static func _test_director_scheduling(tree: SceneTree, h: TestHarness) -> void:
	var fixture_abs: String = ProjectSettings.globalize_path("res://../web/assets/demos/spike-120bpm.chart.json")
	h.expect(FileAccess.file_exists(fixture_abs), "Fixture spike-120bpm.chart.json deve existir")
	var chart: EncounterChart = EncounterChart.from_json_string(FileAccess.get_file_as_string(fixture_abs))
	h.expect(chart.is_valid(), "Chart fixture deve ser valido")
	h.expect(chart.onsets.size() == 13, "Esperados 13 onsets no fixture (obtidos %d)" % chart.onsets.size())
	h.expect(chart.events.size() == 7, "Esperados 7 events no fixture (obtidos %d)" % chart.events.size())

	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	h.expect(arena.encounter_director != null, "CathedralArena deve possuir EncounterDirector")
	arena.load_encounter_chart_json(FileAccess.get_file_as_string(fixture_abs))

	var spawned_types: Array[String] = []
	var counters: Dictionary = {"boss": 0, "onsets": 0}
	arena.encounter_director.spawn_requested.connect(func(etype: String, _pos: Vector2, _evt: Dictionary) -> void:
		spawned_types.append(etype)
	)
	arena.encounter_director.boss_phase_requested.connect(func(_evt: Dictionary) -> void:
		counters["boss"] = int(counters["boss"]) + 1
	)
	arena.encounter_director.onset_triggered.connect(func(_onset: Dictionary) -> void:
		counters["onsets"] = int(counters["onsets"]) + 1
	)

	# t=0.60 -> evt-001 (ARENA_PULSE em t=1.0, telegraph=0.5 -> inicio em 0.5) deve gerar selo de telegrafia!
	arena.step_manual_clock(0.60, 0.016)
	h.expect(arena.encounter_director.get_active_seal_count() == 1, "Em t=0.60 deve haver 1 selo de telegrafia ativo")
	h.expect(arena.encounter_director.triggered_count == 0, "Antes de t=1.0 nenhum evento deve disparar")

	# t=1.05 (beat 3 = fraco) -> evt-001 ARMA a shockwave mas NAO dispara fora do toque forte!
	h.expect(EncounterDirector.PULSE_DAMAGE == 8, "Shockwave ARENA_PULSE deve causar dano reduzido (8 HP)")
	arena.step_manual_clock(1.05, 0.016)
	h.expect(arena.encounter_director.get_pending_strong_pulse_count() == 1, "Em beat fraco (t=1.05) ARENA_PULSE deve aguardar o toque forte")
	h.expect(arena.encounter_director.get_active_pulse_count() == 0, "ARENA_PULSE nao pode disparar fora do toque forte (beat 1)")

	# t=2.05 (bar 2, beat 1 = TOQUE FORTE!) -> dispara ARENA_PULSE + evt-002 SPAWN_ENEMY SHARD
	arena.step_manual_clock(2.05, 0.016)
	h.expect(arena.encounter_director.get_active_pulse_count() == 1, "No toque forte (beat 1, t=2.0) ARENA_PULSE deve disparar")
	h.expect(spawned_types.has("SHARD"), "Em t=2.05 SHARD deve ser requisitado")

	# t=4.55 -> evt-003 dispara SPAWN_ENEMY PRISMA
	arena.step_manual_clock(4.55, 0.016)
	h.expect(spawned_types.has("PRISMA"), "Em t=4.55 PRISMA deve ser requisitado")

	# t=8.05 -> evt-005 dispara BOSS_PHASE SERAPH_ROSACEA
	arena.step_manual_clock(8.05, 0.016)
	h.expect(int(counters["boss"]) == 1, "Em t=8.05 BOSS_PHASE deve disparar")
	h.expect(int(counters["onsets"]) >= 7, "Onsets ate t=8.05 devem ter disparado (obtidos %d)" % int(counters["onsets"]))

	# Loop wrap permite re-execucao limpa no proximo ciclo
	arena.encounter_director.on_loop_wrapped(1)
	arena.step_manual_clock(2.05, 0.016)
	h.expect(spawned_types.size() >= 3, "Apos loop wrap eventos devem disparar novamente de forma deterministica")

	tree.root.remove_child(arena)
	arena.free()


static func _test_knight_hp_and_defeat(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var k: PrismaticKnight = arena.knight
	k.input_enabled = false
	h.expect(k.current_hp == PrismaticKnight.MAX_HP, "Orfeu deve iniciar com HP cheio (100)")
	h.expect(k.combat_sfx.has_stream("glass_shatter") and k.combat_sfx.has_stream("boss_roar"), "Novos SFX da Sprint 6 devem estar sintetizados")

	# Constroi combo e sofre 1 hit de 25 -> HP vai a 75, combo zera, i-frames pos-dano protegem hit imediato
	arena.step_manual_clock(0.500, 0.016)
	k.trigger_attack()
	h.expect(arena.rhythm_judge.combo == 1, "Golpe PERFECT deve iniciar combo")
	var res1: String = k.consume_incoming_hit(Vector2(0.0, -80.0), 25)
	h.expect(res1 == "HIT" and k.current_hp == 75, "Hit de 25 deve reduzir HP para 75 (obtido %d)" % k.current_hp)
	h.expect(arena.rhythm_judge.combo == 0, "Sofrer dano deve zerar o combo atual")
	var res_iframe: String = k.consume_incoming_hit(Vector2(0.0, -80.0), 25)
	h.expect(res_iframe == "DODGED" and k.current_hp == 75, "i-frames pos-dano devem proteger contra dano imediato consecutivo")

	# Passam i-frames; Perfect Parry cura +4 HP (rally: 75 -> 79)
	k.step_simulation(0.80, Vector2.ZERO)
	arena.step_manual_clock(1.500, 0.016)
	k.trigger_shield()
	var res_parry: String = k.consume_incoming_hit(Vector2(0.0, -80.0), 20)
	h.expect(res_parry == "PERFECT_PARRY" and k.current_hp == 79, "Perfect Parry deve curar +4 HP (esperado 79, obtido %d)" % k.current_hp)

	# Guarda segurada (segurar RMB / Bolinha PS5): reduz 65% do dano (20 -> 7 HP) e preserva combo!
	k.step_simulation(0.80, Vector2.ZERO)
	arena.step_manual_clock(2.500, 0.016)
	k.trigger_attack()
	var combo_before_guard: int = arena.rhythm_judge.combo
	k.set_guard_held(true)
	h.expect(k.is_guard_held(), "set_guard_held(true) deve ativar guarda sustentada")
	var res_guard: String = k.consume_incoming_hit(Vector2(0.0, -80.0), 20)
	h.expect(res_guard == "GUARDED" and k.current_hp == 72, "Guarda segurada deve reduzir 20 dmg para 7 (HP esperado 72, obtido %d)" % k.current_hp)
	h.expect(arena.rhythm_judge.combo == combo_before_guard, "Guarda segurada nao deve quebrar combo")
	k.set_guard_held(false)

	# Dano fatal zera HP, ativa is_defeated e envia run_summary via WebBridge
	k.step_simulation(0.80, Vector2.ZERO)
	var flags: Dictionary = {"defeated": false}
	k.knight_defeated.connect(func() -> void:
		flags["defeated"] = true
	)
	var res_fatal: String = k.consume_incoming_hit(Vector2.ZERO, 99)
	h.expect(res_fatal == "HIT" and k.current_hp == 0 and k.is_defeated and bool(flags["defeated"]), "Dano fatal deve zerar HP e emitir knight_defeated")

	var summary: Dictionary = arena.rhythm_judge.build_run_summary()
	var tel: Dictionary = summary.get("telemetryJson", {}) as Dictionary
	h.expect(tel.has("enemiesDefeated") and tel.has("projectilesReflected") and int(tel.get("damageTaken", 0)) >= 100, "telemetryJson deve conter contadores de combate da Sprint 6")

	tree.root.remove_child(arena)
	arena.free()
