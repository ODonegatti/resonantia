class_name TestCard05CrystalHudPause
extends RefCounted

## Suite headless do Card #5 (Sprint 5):
## - Eco de Cristal (TrainingCrystal): deteccao de arco/alcance do Golpe Prismatico, hitstop e shake
## - Onda ritmica de treino (downbeat): resolucao PERFECT_PARRY (com contra-dano), DODGED e HIT
## - ArenaHud & Pausa (Esc/P/Options): congela relogio/inputs, exibe PauseOverlay e integra WebBridge v2


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("card05_training_crystal_strike_hitstop_and_toggle", func() -> void:
		_test_crystal_strike_and_toggle(tree, h)
	)
	h.run_test("card05_training_wave_parry_dodge_and_hit", func() -> void:
		_test_training_wave_interactions(tree, h)
	)
	h.run_test("card05_arena_hud_pause_overlay_and_bridge_v2", func() -> void:
		_test_hud_pause_and_bridge(tree, h)
	)


static func _test_crystal_strike_and_toggle(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	h.expect(arena.training_crystal != null, "CathedralArena deve conter TrainingCrystal")
	var crystal: TrainingCrystal = arena.training_crystal
	var k: PrismaticKnight = arena.knight
	k.input_enabled = false

	# Posiciona Cavaleiro fora de alcance mirando para baixo -> nao deve acertar
	k.logical_pos = Vector2(0.0, 160.0)
	k.aim_dir = Vector2(0.0, 1.0)
	arena.step_manual_clock(0.500, 0.016)
	k.trigger_attack()
	h.expect(crystal.hit_count == 0, "Golpe fora de alcance/angulo nao deve acertar Eco de Cristal")

	# Posiciona proximo ao cristal mirando para cima -> golpe PERFECT deve acertar, dar dano 100 e ativar hitstop/shake
	k.step_simulation(0.25, Vector2.ZERO)
	k.logical_pos = Vector2(0.0, -5.0)
	k.aim_dir = Vector2(0.0, -1.0)
	arena.step_manual_clock(1.000, 0.016)
	k.trigger_attack()
	h.expect(crystal.hit_count == 1, "Golpe dentro do arco deve acertar o Eco de Cristal (obtido %d)" % crystal.hit_count)
	h.expect(crystal.total_damage_taken == 100, "Dano PERFECT no cristal esperado 100, obtido %d" % crystal.total_damage_taken)
	h.expect(arena.is_hitstop_active(), "Acerto PERFECT no cristal deve ativar hitstop curto")
	h.expect(arena.get_camera_shake_strength() >= 0.30, "Acerto PERFECT no cristal deve acionar camera shake")

	# Desabilitar Eco de Cristal via WebBridge oculta no e impede novos acertos
	var toggle_res: Dictionary = arena.web_bridge.handle_set_training_crystal_enabled(false)
	h.expect(bool(toggle_res.get("ok", false)), "WebBridge.handle_set_training_crystal_enabled deve retornar ok=true")
	h.expect(not crystal.visible and not crystal.crystal_enabled, "TrainingCrystal desabilitado deve ficar oculto e inativo")

	tree.root.remove_child(arena)
	arena.free()


static func _test_training_wave_interactions(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var crystal: TrainingCrystal = arena.training_crystal
	var k: PrismaticKnight = arena.knight
	k.input_enabled = false

	var outcomes: Array[String] = []
	crystal.training_wave_resolved.connect(func(out: String) -> void:
		outcomes.append(out)
	)

	# 1) Downbeat t=0.0 dispara onda -> Cavaleiro a ~78px com PERFECT PARRY ativo reflete dano (+150) no cristal!
	k.logical_pos = Vector2(0.0, 0.0) # distancia 78px do cristal em (0, -78)
	arena.step_manual_clock(0.000, 0.016)
	h.expect(crystal.get_active_wave_count() == 1, "Downbeat em t=0.0 deve disparar onda de treino")
	k.trigger_shield()
	h.expect(k.is_parry_active(), "Escudo em t=0.0 deve ativar Perfect Parry")

	# Avanca onda ate cruzar dist=78px (~0.21s em 245px/s a partir de r=26px)
	var dmg_before: int = crystal.total_damage_taken
	for step_i: int in range(12):
		crystal.step_crystal(0.02, k)
	h.expect(outcomes.size() == 1 and outcomes[0] == "PERFECT_PARRY", "Onda contra Perfect Parry deve resolver como PERFECT_PARRY (obtido %s)" % str(outcomes))
	h.expect(crystal.total_damage_taken == dmg_before + 150, "Perfect Parry deve refletir +150 de dano no cristal")

	# 2) Onda contra Dash PERFECT (i-frames) -> DODGED
	crystal.reset_state()
	k.step_simulation(0.40, Vector2.ZERO)
	k.logical_pos = Vector2(0.0, 0.0)
	arena.step_manual_clock(2.000, 0.016) # bar 2.1 downbeat -> nova onda
	k.trigger_dash(Vector2(1.0, 0.0))
	for step_j: int in range(12):
		crystal.step_crystal(0.02, k)
	h.expect(outcomes.size() == 2 and outcomes[1] == "DODGED", "Onda durante i-frames do Dash deve resolver como DODGED (obtido %s)" % str(outcomes))

	# 3) Onda contra Cavaleiro sem escudo/dash -> HIT
	crystal.reset_state()
	k.step_simulation(0.45, Vector2.ZERO)
	k.logical_pos = Vector2(0.0, 0.0)
	crystal.spawn_training_wave()
	for step_m: int in range(14):
		crystal.step_crystal(0.02, k)
	h.expect(outcomes.size() == 3 and outcomes[2] == "HIT", "Onda sem defesa deve resolver como HIT (obtido %s)" % str(outcomes))

	tree.root.remove_child(arena)
	arena.free()


static func _test_hud_pause_and_bridge(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	h.expect(arena.arena_hud != null, "CathedralArena deve conter ArenaHud")
	h.expect(not arena.arena_hud.is_pause_visible(), "PauseOverlay deve iniciar oculto")

	arena.step_manual_clock(1.000, 0.016)
	arena.toggle_pause_from_input()
	h.expect(arena.rhythm_clock.is_paused, "Pausa deve congelar RhythmClock")
	h.expect(arena.arena_hud.is_pause_visible(), "PauseOverlay deve ficar visivel quando pausado")
	h.expect(not arena.knight.input_enabled, "Input do Cavaleiro deve pausar durante PauseOverlay")

	# Avancar relogio enquanto pausado nao altera song_time_sec
	arena.step_manual_clock(3.000, 0.016)
	h.expect_approx(arena.rhythm_clock.song_time_sec, 1.0, 0.01, "song_time_sec nao pode avancar durante pausa")

	# Retoma via WebBridge v2 ("resume")
	var resume_res: Dictionary = arena.web_bridge.handle_playback_command("resume")
	h.expect(bool(resume_res.get("ok", false)), "WebBridge resume deve retornar ok=true")
	h.expect(not arena.rhythm_clock.is_paused, "RhythmClock deve retomar apos resume")
	h.expect(not arena.arena_hud.is_pause_visible(), "PauseOverlay deve ocultar apos resume")
	h.expect(arena.knight.input_enabled, "Input do Cavaleiro deve voltar apos resume")

	# Telemetria consolidada
	var snap: Dictionary = arena.get_telemetry_snapshot()
	h.expect(snap.has("score") and snap.has("combo") and snap.has("accuracy"), "Telemetria deve expor score, combo e accuracy")
	h.expect(snap.has("calibration_offset_ms") and snap.has("input_mode"), "Telemetria deve expor offset e input_mode")

	tree.root.remove_child(arena)
	arena.free()
