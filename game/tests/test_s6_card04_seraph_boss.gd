class_name TestS6Card04SeraphBoss
extends RefCounted

## Suite headless do Card #4 (Sprint 6 — Boss SERAFIM DA ROSACEA):
## - Entrada via evento BOSS_PHASE (DROP), material PBR, luz solar dinamica e barra de HP na telemetria
## - Padrao PATTERN_RADIAL_FAN: telegrafia de 1 batida e disparo de 5 projeteis Rubi/Ambar refletiveis
## - Reflexao via Perfect Parry acerta o Boss (-140 HP) + ataques melee PERFECT eliminam o Boss
## - Estilhacamento prismatico monumental (36 cacos 2.5D), contador seraph_defeated=1 e 0 leaks.


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("s6_card04_seraph_boss_spawn_radial_fan_reflect_and_defeat", func() -> void:
		_test_seraph_boss_encounter(tree, h)
	)


static func _test_seraph_boss_encounter(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var k: PrismaticKnight = arena.knight
	k.input_enabled = false
	k.logical_pos = Vector2(0.0, 50.0)
	k.aim_dir = Vector2(0.0, -1.0)

	# 1. Avanca ate t=8.05 (DROP -> evt-005 BOSS_PHASE SERAPH_ROSACEA)
	arena.step_manual_clock(8.05, 0.016)
	h.expect(arena.active_boss != null and not arena.active_boss.is_dead, "BOSS_PHASE em t=8.0 deve invocar SeraphBoss")
	var snap: Dictionary = arena.get_telemetry_snapshot()
	h.expect(bool(snap.get("boss_active", false)), "Telemetria deve sinalizar boss_active=true para barra do HUD")
	h.expect(int(snap.get("boss_hp", 0)) == SeraphBoss.MAX_HP, "SeraphBoss deve iniciar com %d HP" % SeraphBoss.MAX_HP)
	h.expect(arena.active_boss.visual_rig != null and arena.active_boss.visual_rig.material is ShaderMaterial, "SeraphBoss deve receber material PBR")

	var boss: SeraphBoss = arena.active_boss
	# Completa descida de entrada (0.65s)
	for _e: int in range(12):
		boss.step_boss(0.07, k)
	h.expect(boss.boss_state == SeraphBoss.BossState.ACTIVE, "Apos descida, SeraphBoss deve entrar em estado ACTIVE")

	# 2. Dispara padrao PATTERN_RADIAL_FAN estritamente na batida (arma -> beat 1 telegrafa -> beat 2 dispara 5 projeteis no DROP)
	var armed_fan: bool = boss.request_pattern_attack(k.logical_pos, SeraphBoss.PATTERN_RADIAL_FAN)
	h.expect(armed_fan and boss.boss_state == SeraphBoss.BossState.ACTIVE, "request_pattern_attack deve armar para a proxima batida")
	var bolts_before: int = arena.get_active_projectile_count()
	boss.on_beat(2, 0.85, 0.50, k.logical_pos, k)
	h.expect(boss.boss_state == SeraphBoss.BossState.TELEGRAPH, "SeraphBoss deve entrar em TELEGRAPH na batida")
	boss.step_boss(0.45, k)
	h.expect(arena.get_active_projectile_count() == bolts_before, "SeraphBoss nao deve disparar fora da batida")
	boss.on_beat(3, 0.90, 0.50, k.logical_pos, k)
	h.expect(arena.get_active_projectile_count() >= bolts_before + 5, "PATTERN_RADIAL_FAN deve disparar 5 projeteis no DROP na batida")

	# 2b. Verifica regra de ouro: PATTERN_ROSACEA_PULSE SO dispara no toque forte (beat_in_bar == 1)!
	for _c: int in range(8):
		boss.step_boss(0.05, k)
	boss.request_pattern_attack(k.logical_pos, SeraphBoss.PATTERN_ROSACEA_PULSE)
	boss.on_beat(3, 0.85, 0.50, k.logical_pos, k) # entra em TELEGRAPH no beat 3
	var pulses_before_strong: int = arena.encounter_director.get_active_pulse_count()
	boss.on_beat(4, 0.85, 0.50, k.logical_pos, k) # beat 4 = fraco -> NAO pode disparar shockwave!
	h.expect(arena.encounter_director.get_active_pulse_count() == pulses_before_strong, "Shockwave do Boss NAO deve disparar em beat fraco (beat 4)")
	boss.on_beat(1, 1.0, 0.50, k.logical_pos, k) # beat 1 = TOQUE FORTE -> dispara shockwave!
	h.expect(arena.encounter_director.get_active_pulse_count() == pulses_before_strong + 1, "Shockwave do Boss DEVE disparar no toque forte (beat 1)")

	# 3. Perfect Parry reflete 1 projetil do Serafim direto de volta no Boss (-140 HP)!
	arena.encounter_director.reset_director()
	k.trigger_shield(9.000)
	var bolt: PrismProjectile = arena.active_projectiles[arena.active_projectiles.size() - 1]
	bolt.logical_pos = k.logical_pos + Vector2(0.0, -40.0)
	bolt.direction = Vector2(0.0, 1.0)
	var hp_before: int = boss.current_hp
	for _r: int in range(55):
		arena.step_manual_clock(9.000 + float(_r) * 0.016, 0.016)
		if boss.current_hp <= hp_before - PrismProjectile.DEFAULT_REFLECT_DAMAGE:
			break
	h.expect(boss.current_hp <= hp_before - PrismProjectile.DEFAULT_REFLECT_DAMAGE, "Projetil refletido deve causar >= 140 de dano no Serafim (antes=%d, depois=%d)" % [hp_before, boss.current_hp])

	# 4. Finaliza o Boss com golpe melee PERFECT no alcance -> explosao prismatica 36 cacos + seraph_defeated=1!
	boss.current_hp = 80
	k.step_simulation(0.30, Vector2.ZERO)
	k.logical_pos = boss.logical_pos + Vector2(0.0, 80.0)
	k.aim_dir = Vector2(0.0, -1.0)
	arena.step_manual_clock(10.000, 0.016)
	k.trigger_attack()
	h.expect(boss.is_dead, "Golpe PERFECT (100 dmg) deve derrotar o Serafim com 80 HP restantes")
	h.expect(arena.rhythm_judge.seraph_defeated == 1, "RhythmJudge deve contabilizar seraph_defeated == 1")
	h.expect(arena.vitral_shatter_fx.get_active_shard_count() >= 30, "Morte do Serafim deve gerar >= 30 cacos 2.5D prismaticos")

	# Passo seguinte libera no morto e oculta barra de boss
	arena.step_manual_clock(10.050, 0.02)
	var snap_after: Dictionary = arena.get_telemetry_snapshot()
	h.expect(not bool(snap_after.get("boss_active", true)), "Apos morte do Boss, boss_active deve voltar para false")

	tree.root.remove_child(arena)
	arena.free()
