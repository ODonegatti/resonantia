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
	h.run_test("s6_card04_grace_cross_heal_overchime_and_mercy_spawn", func() -> void:
		_test_grace_cross_pickup(tree, h)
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

	# 2b. Verifica novo PATTERN_ROSACEA_PULSE: dispara rajada circular de 8 projeteis destrutiveis no beat forte (0 shockwaves!)
	for _c: int in range(8):
		boss.step_boss(0.05, k)
	boss.request_pattern_attack(k.logical_pos, SeraphBoss.PATTERN_ROSACEA_PULSE)
	boss.on_beat(3, 0.85, 0.50, k.logical_pos, k) # entra em TELEGRAPH no beat 3
	var pulses_before_strong: int = arena.encounter_director.get_active_pulse_count()
	var bolts_before_ring: int = arena.get_active_projectile_count()
	boss.on_beat(4, 0.85, 0.50, k.logical_pos, k) # beat 4 = fraco -> NAO pode disparar rajada circular!
	h.expect(arena.get_active_projectile_count() == bolts_before_ring, "Rajada circular do Boss NAO deve disparar em beat fraco (beat 4)")
	boss.on_beat(1, 1.0, 0.50, k.logical_pos, k) # beat 1 = TOQUE FORTE -> dispara 8 projeteis em 360 graus!
	h.expect(arena.encounter_director.get_active_pulse_count() == pulses_before_strong, "PATTERN_ROSACEA_PULSE nao deve mais disparar shockwave")
	h.expect(arena.get_active_projectile_count() >= bolts_before_ring + SeraphBoss.RING_BOLT_COUNT, "PATTERN_ROSACEA_PULSE deve disparar %d projeteis em 360 graus no beat 1" % SeraphBoss.RING_BOLT_COUNT)

	# 2c. Ataque de espada do Orfeu destroi projeteis da rajada circular (SLICE!)
	var ring_bolt: PrismProjectile = arena.active_projectiles[arena.active_projectiles.size() - 1]
	ring_bolt.logical_pos = k.logical_pos + Vector2(0.0, -52.0)
	k.aim_dir = Vector2(0.0, -1.0)
	arena.step_manual_clock(8.500, 0.016)
	k.trigger_attack()
	h.expect(ring_bolt.is_expired, "Golpe da espada deve destruir projeteis da rajada circular do Boss")

	# 3. Perfect Parry reflete 1 projetil do Serafim direto de volta no Boss (-140 HP)!
	arena.encounter_director.reset_director()
	k.trigger_shield(9.000)
	var bolt: PrismProjectile = null
	for p: PrismProjectile in arena.active_projectiles:
		if is_instance_valid(p) and not p.is_expired and not p.reflected:
			bolt = p
			break
	h.expect(bolt != null, "Deve haver projetil ativo do Serafim para teste de reflexao")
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

	# Passo seguinte libera no morto, oculta barra de boss e apos 1.0s de celebracao abre Tela de Vitoria!
	arena.step_manual_clock(10.050, 0.02)
	var snap_after: Dictionary = arena.get_telemetry_snapshot()
	h.expect(not bool(snap_after.get("boss_active", true)), "Apos morte do Boss, boss_active deve voltar para false")
	h.expect(bool(snap_after.get("victory_pending", false)), "Morte do Serafim deve iniciar contagem de celebracao de vitoria")
	for _v: int in range(6):
		arena.step_manual_clock(10.050 + float(_v + 1) * 0.20, 0.20)
	h.expect(arena.arena_hud.is_run_summary_visible(), "Apos celebracao da derrota do Serafim, RunSummaryOverlay de Vitoria deve abrir automaticamente")
	var v_raw: String = arena.web_bridge.get_last_run_summary_json()
	var v_parsed: Variant = JSON.parse_string(v_raw)
	if v_parsed is Dictionary:
		var v_tel: Dictionary = (v_parsed as Dictionary).get("telemetryJson", {}) as Dictionary
		h.expect(str(v_tel.get("outcome", "")) == "VICTORY", "Derrotar o Serafim deve registrar outcome=VICTORY")

	# Valida que NENHUMA shockwave de dano tem tom azul/ciano (r sempre dominante sobre b e g!)
	for b_name: String in ["BASS", "MID", "HIGH", "OTHER"]:
		var sc: Color = arena.encounter_director._color_for_band(b_name)
		h.expect(sc.r > 0.85 and sc.b < 0.35, "Shockwave de banda %s deve usar tom quente de perigo sem azul (obtido %s)" % [b_name, str(sc)])

	tree.root.remove_child(arena)
	arena.free()


static func _test_grace_cross_pickup(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var k: PrismaticKnight = arena.knight
	k.input_enabled = false
	k.logical_pos = Vector2(0.0, 80.0)
	h.expect(k.combat_sfx.has_stream("heal_chime"), "CombatSfxAudio deve sintetizar heal_chime para Cruz de Graca")

	# 1. Coleta por toque restaura exatamente +25 HP (60 -> 85)
	k.current_hp = 60
	var cross1: GraceCrossPickup = arena.spawn_grace_cross(k.logical_pos + Vector2(8.0, 0.0))
	h.expect(cross1 != null and arena.get_active_grace_cross_count() == 1, "spawn_grace_cross deve criar Cruz ativa na arena")
	arena.step_manual_clock(0.500, 0.016)
	h.expect(k.current_hp == 85, "Cruz de Graca deve restaurar +25 HP (esperado 85, obtido %d)" % k.current_hp)
	h.expect(arena.get_active_grace_cross_count() == 0, "Cruz coletada deve ser removida da arena")

	# 2. Coleta com golpe da espada na batida em HP cheio (fora do raio de toque, dentro do alcance da lamina!) converte em OVERCHIME +200 Score!
	k.current_hp = PrismaticKnight.MAX_HP
	k.aim_dir = Vector2(0.0, -1.0)
	var score_before: int = arena.rhythm_judge.score
	var cross2: GraceCrossPickup = arena.spawn_grace_cross(k.logical_pos + Vector2(0.0, -82.0))
	h.expect(cross2 != null, "Deve criar segunda Cruz para teste de OVERCHIME")
	arena.step_manual_clock(1.000, 0.016)
	h.expect(is_instance_valid(cross2) and not cross2.is_collected, "Cruz a 82px nao deve ser coletada por toque antes do golpe")
	k.trigger_attack()
	h.expect(cross2.is_collected, "Golpe da espada deve coletar Cruz de Graca")
	h.expect(arena.rhythm_judge.score >= score_before + GraceCrossPickup.OVERCHIME_BONUS_SCORE, "Coleta em HP cheio deve conceder OVERCHIME +200")

	# 3. Mercy Cadence (< 45 HP -> 2 compassos) e limite rigido de NO MAXIMO 1 Cruz simultanea em campo!
	arena.clear_active_enemies()
	k.current_hp = 40
	arena.step_manual_clock(2.010, 0.016) # bar 2 beat 1 -> 1o compasso sem cruz (ainda nao spawna)
	h.expect(arena.get_active_grace_cross_count() == 0, "Cruz de Graca nao deve spawnar abundante ja no 1o compasso")
	arena.step_manual_clock(4.010, 0.016) # bar 3 beat 1 -> 2o compasso (< 45 HP Mercy Cadence -> spawna 1a cruz!)
	h.expect(arena.get_active_grace_cross_count() == 1, "Abaixo de 45 HP, Cruz de Graca deve spawnar apos 2 compassos (Mercy Cadence)")
	arena.step_manual_clock(6.010, 0.016) # bar 4 beat 1 -> ja existe 1 cruz ativa, NAO pode spawnar 2a!
	arena.step_manual_clock(8.010, 0.016) # bar 5 beat 1 -> limite rigido de 1 cruz simultanea!
	h.expect(arena.get_active_grace_cross_count() <= 1, "Arena NUNCA deve ter mais de 1 Cruz de Graca ativa em campo")
	h.expect(arena.spawn_grace_cross(Vector2(-120.0, 40.0)) == null, "spawn_grace_cross deve respeitar limite rigido de 1 Cruz em campo")

	tree.root.remove_child(arena)
	arena.free()
