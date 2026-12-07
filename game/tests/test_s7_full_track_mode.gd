class_name TestS7FullTrackMode
extends RefCounted

## Suite headless do Card #1 (Sprint 7 — Modo Faixa Completa & WebBridge v2.1):
## - Inferencia automatica FULL_TRACK (> 20.5s, loop=false) vs SPIKE_LOOP (<= 20.5s, loop=true)
## - Barra de Progresso Musical no ArenaHud com segmentos de secoes
## - Ciclo do Boss Serafim nos DROPs: derrotar no DROP #1 NAO encerra a faixa, concede +1500 BOSS SHATTER BONUS,
##   retorna no DROP #2 e recua graciosamente ao entrar em COOLDOWN (0 vazamentos ObjectDB)
## - Cursor O(1) no EncounterDirector sobre chart longo de 180s (400+ eventos)
## - Vitoria deterministica via WebBridge.handle_notify_audio_ended() com telemetria SubmitRunRequest completa.


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("s7_card01_full_track_boss_cycle_bonus_retreat_and_victory", func() -> void:
		_test_full_track_boss_cycle_and_victory(tree, h)
	)
	h.run_test("s7_card01_director_o1_cursor_on_180s_chart", func() -> void:
		_test_director_o1_cursor_long_chart(tree, h)
	)


static func _build_long_chart_json(duration_sec: float, extra_events_count: int = 0) -> String:
	var beats: Array[Dictionary] = []
	var beat_idx: int = 0
	var t: float = 0.0
	while t < duration_sec:
		var bar_num: int = (beat_idx / 4) + 1
		var bib: int = (beat_idx % 4) + 1
		beats.append({
			"time_sec": snappedf(t, 0.001),
			"bar": bar_num,
			"beat_in_bar": bib,
			"strength": 1.0 if bib == 1 else 0.72,
			"energy": {"bass": 0.7, "mid": 0.55, "high": 0.5},
		})
		beat_idx += 1
		t += 0.5

	var sections: Array[Dictionary] = [
		{"id": "sec-01", "type": "CALM", "start_sec": 0.0, "end_sec": 12.0, "intensity": 0.35},
		{"id": "sec-02", "type": "DROP", "start_sec": 12.0, "end_sec": 30.0, "intensity": 0.92},
		{"id": "sec-03", "type": "COOLDOWN", "start_sec": 30.0, "end_sec": 44.0, "intensity": 0.42},
		{"id": "sec-04", "type": "DROP", "start_sec": 44.0, "end_sec": 62.0, "intensity": 0.95},
		{"id": "sec-05", "type": "COOLDOWN", "start_sec": 62.0, "end_sec": duration_sec, "intensity": 0.30},
	]

	var events: Array[Dictionary] = [
		{
			"id": "evt-boss-drop1",
			"time_sec": 12.0,
			"telegraph_sec": 1.0,
			"type": "BOSS_PHASE",
			"enemy_type": "SERAPH_ROSACEA",
			"angle_deg": 0.0,
			"radius_norm": 0.25,
			"band": "BASS",
			"intensity": 0.95,
		},
		{
			"id": "evt-boss-drop2",
			"time_sec": 44.0,
			"telegraph_sec": 1.0,
			"type": "BOSS_PHASE",
			"enemy_type": "SERAPH_ROSACEA",
			"angle_deg": 0.0,
			"radius_norm": 0.25,
			"band": "BASS",
			"intensity": 0.95,
		},
	]

	for i: int in range(extra_events_count):
		var ev_t: float = 2.0 + (float(i) * ((duration_sec - 4.0) / float(maxi(1, extra_events_count))))
		events.append({
			"id": "evt-bulk-%04d" % i,
			"time_sec": snappedf(ev_t, 0.001),
			"telegraph_sec": 0.5,
			"type": "SPAWN_ENEMY",
			"enemy_type": "SHARD" if (i % 2 == 0) else "PRISMA",
			"angle_deg": fmod(float(i) * 37.0, 360.0),
			"radius_norm": 0.84,
			"band": "BASS" if (i % 2 == 0) else "MID",
			"intensity": 0.65,
		})

	events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("time_sec", 0.0)) < float(b.get("time_sec", 0.0))
	)

	var payload: Dictionary = {
		"schema_version": "1.0",
		"track": {
			"sha256": "1111111111111111111111111111111111111111111111111111111111111111",
			"title": "Cathedral Full Track Test",
			"artist": "RESONANTIA Suite",
			"duration_sec": duration_sec,
			"sample_rate_hz": 22050,
		},
		"analysis": {
			"model_version": "resonantia_tcn_v1",
			"seed": 424242,
			"generated_at": "2026-12-06T00:00:00Z",
		},
		"bpm": 120.0,
		"time_signature": {"beats_per_bar": 4, "beat_unit": 4},
		"beats": beats,
		"onsets": [{"time_sec": 4.0, "strength": 0.85, "band": "MID"}],
		"sections": sections,
		"events": events,
	}
	return JSON.stringify(payload)


static func _test_full_track_boss_cycle_and_victory(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var bridge: WebBridge = arena.web_bridge
	h.expect(WebBridge.BRIDGE_VERSION == "2.1", "WebBridge deve estar na versao 2.1")

	# 1. Carrega faixa longa de 72s via WebBridge -> deve inferir FULL_TRACK (loop_enabled=false)
	var load_res: Dictionary = bridge.handle_load_chart(_build_long_chart_json(72.0), true)
	h.expect(bool(load_res.get("ok", false)), "loadChartAndStart deve aceitar chart longo de 72s")
	h.expect(not bool(load_res.get("loop_enabled", true)), "Faixa > 20.5s deve inferir loop_enabled=false")
	h.expect(str(load_res.get("track_mode", "")) == CathedralArena.TRACK_MODE_FULL_TRACK, "track_mode deve ser FULL_TRACK")
	h.expect(arena.is_full_track_mode(), "CathedralArena.is_full_track_mode() deve ser true")
	h.expect(arena.arena_hud.is_track_progress_visible(), "Barra de Progresso Musical deve estar visivel em FULL_TRACK")

	var k: PrismaticKnight = arena.knight
	k.input_enabled = false
	k.logical_pos = Vector2(0.0, 50.0)
	k.aim_dir = Vector2(0.0, -1.0)

	# 2. Avanca para DROP #1 (t=12.05s) -> Serafim desce
	arena.step_manual_clock(12.05, 0.016)
	h.expect(arena.active_boss != null and not arena.active_boss.is_dead, "DROP #1 deve invocar SeraphBoss")
	var boss1: SeraphBoss = arena.active_boss
	var score_before_kill: int = arena.rhythm_judge.score

	# 3. Derrota o Serafim no DROP #1 -> NAO interrompe a musica e concede +1500 BOSS SHATTER BONUS!
	boss1.current_hp = 80
	k.logical_pos = boss1.logical_pos + Vector2(0.0, 72.0)
	k.aim_dir = Vector2(0.0, -1.0)
	arena.step_manual_clock(13.00, 0.016)
	k.trigger_attack()
	h.expect(boss1.is_dead, "Ataque PERFECT deve estilhacar Serafim no DROP #1")
	h.expect(arena.rhythm_judge.boss_shatter_count == 1, "boss_shatter_count deve ser 1")
	h.expect(arena.rhythm_judge.boss_shatter_bonus_total == RhythmJudge.BOSS_SHATTER_BONUS, "boss_shatter_bonus_total deve ser 1500")
	h.expect(arena.rhythm_judge.score >= score_before_kill + RhythmJudge.BOSS_SHATTER_BONUS, "Score deve somar +1500 BOSS SHATTER BONUS")

	# Avanca 1.5s: em FULL_TRACK a vitoria NAO pode disparar prematuramente!
	for step_i: int in range(8):
		arena.step_manual_clock(13.20 + float(step_i) * 0.20, 0.20)
	h.expect(not arena.arena_hud.is_run_summary_visible(), "Em FULL_TRACK, derrotar o Serafim NAO deve encerrar a musica")
	h.expect(arena.active_boss == null, "Serafim derrotado no DROP #1 deve ser limpo da arena")

	# 4. Avanca para DROP #2 (t=44.05s) -> Serafim retorna com HP cheio!
	arena.step_manual_clock(32.0, 0.016)
	arena.step_manual_clock(44.05, 0.016)
	h.expect(arena.active_boss != null and not arena.active_boss.is_dead, "DROP #2 deve invocar o Serafim novamente")
	h.expect(arena.active_boss.current_hp == SeraphBoss.MAX_HP, "Serafim no DROP #2 deve renascer com HP cheio")

	# 5. Entra em COOLDOWN (t=62.10s) com Boss vivo -> Serafim recua graciosamente e e liberado!
	arena.step_manual_clock(62.10, 0.016)
	h.expect(arena.active_boss != null and arena.active_boss.is_retreating, "Entrar em COOLDOWN deve acionar request_retreat() no Serafim")
	for r_i: int in range(10):
		arena.step_manual_clock(62.20 + float(r_i) * 0.12, 0.12)
	h.expect(arena.active_boss == null, "Apos concluir recuo, instancia do Serafim deve ser removida sem leaks")

	# 6. WebBridge.handle_notify_audio_ended() finaliza a faixa com VITORIA e payload SubmitRunRequest
	var end_res: Dictionary = bridge.handle_notify_audio_ended()
	h.expect(bool(end_res.get("ok", false)), "handle_notify_audio_ended deve retornar ok=true")
	h.expect(arena.arena_hud.is_run_summary_visible(), "notifyAudioEnded em FULL_TRACK deve abrir tela de Vitoria")
	var raw_summary: String = bridge.get_last_run_summary_json()
	var parsed: Variant = JSON.parse_string(raw_summary)
	h.expect(parsed is Dictionary, "RunSummary JSON deve ser valido")
	if parsed is Dictionary:
		var tel: Dictionary = (parsed as Dictionary).get("telemetryJson", {}) as Dictionary
		h.expect(str(tel.get("outcome", "")) == "VICTORY", "outcome deve ser VICTORY")
		h.expect(str(tel.get("trackMode", "")) == CathedralArena.TRACK_MODE_FULL_TRACK, "telemetryJson.trackMode deve ser FULL_TRACK")
		h.expect(int(tel.get("bossShatterCount", 0)) == 1, "telemetryJson.bossShatterCount deve ser 1")
		h.expect(int(tel.get("bossShatterBonus", 0)) == 1500, "telemetryJson.bossShatterBonus deve ser 1500")

	# 7. WebBridge.handle_set_loop_enabled(true) volta para SPIKE_LOOP limpando barra FULL_TRACK
	var loop_res: Dictionary = bridge.handle_set_loop_enabled(true)
	h.expect(bool(loop_res.get("ok", false)) and bool(loop_res.get("loop_enabled", false)), "handle_set_loop_enabled(true) deve ativar loop")
	h.expect(not arena.is_full_track_mode(), "set_loop_enabled(true) deve retornar para SPIKE_LOOP")
	h.expect(not arena.arena_hud.is_track_progress_visible(), "Barra FULL_TRACK deve ocultar em SPIKE_LOOP")

	tree.root.remove_child(arena)
	arena.free()


static func _test_director_o1_cursor_long_chart(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var long_json: String = _build_long_chart_json(180.0, 420)
	var load_res: Dictionary = arena.web_bridge.handle_load_chart(long_json, true, false)
	h.expect(bool(load_res.get("ok", false)), "Chart de 180s com 422 eventos deve carregar via bridge")
	var total_events: int = arena.rhythm_clock.chart.events.size()
	h.expect(total_events >= 420, "Chart longo deve conter >= 420 eventos (obtido %d)" % total_events)

	# Desativa spawns pesados de nos no teste de cursor puro apenas avanca em saltos controlados
	arena.step_manual_clock(45.0, 0.016)
	var cursor_45: int = arena.encounter_director.get_event_scan_cursor()
	h.expect(cursor_45 >= 80, "Cursor O(1) em t=45s deve ter avancado sobre eventos disparados (cursor=%d)" % cursor_45)

	arena.step_manual_clock(120.0, 0.016)
	var cursor_120: int = arena.encounter_director.get_event_scan_cursor()
	h.expect(cursor_120 > cursor_45 + 120, "Cursor O(1) em t=120s deve continuar avancando monotonicamente (cursor=%d)" % cursor_120)

	arena.step_manual_clock(179.9, 0.016)
	var cursor_end: int = arena.encounter_director.get_event_scan_cursor()
	h.expect(cursor_end == total_events, "Ao fim da faixa, cursor O(1) deve alcancar total_events (%d == %d)" % [cursor_end, total_events])

	tree.root.remove_child(arena)
	arena.free()
