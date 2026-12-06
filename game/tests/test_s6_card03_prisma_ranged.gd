class_name TestS6Card03PrismaRanged
extends RefCounted

## Suite headless do Card #3 (Sprint 6 — Inimigo Ranged PRISMA + PrismProjectile refletivel):
## - Spawn de PrismaEnemy com material PBR + LightOccluder2D em orbita periferica
## - Carregamento em CHARGE_ONSET (diafragma + laser) disparando PrismProjectile
## - Perfect Parry do Orfeu reflete o projetil em Ciano HDR (1.68x velocidade) de volta ao Prisma
## - Impacto do projetil refletido estilhaca o Prisma (140 dmg -> kill instantaneo + contadores + 0 leaks).


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("s6_card03_prisma_onset_fire_parry_reflect_and_shatter", func() -> void:
		_test_prisma_and_reflect(tree, h)
	)


static func _test_prisma_and_reflect(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var k: PrismaticKnight = arena.knight
	k.input_enabled = false
	k.logical_pos = Vector2(0.0, 40.0)

	# 1. Spawn Prisma na borda direita
	var prisma: PrismaEnemy = arena.spawn_prisma(Vector2(180.0, 40.0))
	h.expect(prisma != null, "spawn_prisma deve criar e registrar PrismaEnemy")
	h.expect(prisma.visual_rig != null and prisma.visual_rig.material is ShaderMaterial, "Prisma deve receber material PBR")
	h.expect(prisma.get_node_or_null("FootLightOccluder") is LightOccluder2D, "Prisma deve possuir LightOccluder2D")

	# 2. Fora da batida Prisma NAO dispara; arma o tiro, abre carga na batida 1 e dispara na batida 2!
	var armed: bool = prisma.request_onset_charge(k.logical_pos)
	h.expect(armed and prisma.get_ai_state_name() == "ORBIT", "request_onset_charge deve armar o disparo para a proxima batida")
	prisma.step_enemy(0.60, k)
	h.expect(arena.get_active_projectile_count() == 0, "Prisma nao pode disparar fora da batida")
	prisma.on_beat(1, 1.0, 0.50, k.logical_pos)
	h.expect(prisma.get_ai_state_name() == "CHARGE_ONSET", "Prisma deve iniciar CHARGE_ONSET estritamente na batida")
	prisma.step_enemy(0.45, k)
	h.expect(arena.get_active_projectile_count() == 0, "Prisma aguarda a proxima batida para soltar o projetil")
	prisma.on_beat(2, 0.8, 0.50, k.logical_pos)
	h.expect(arena.get_active_projectile_count() == 1, "Prisma deve disparar 1 PrismProjectile exatamente na batida (obtidos %d)" % arena.get_active_projectile_count())

	# 2b. Testa tambem o corte de projetil com golpe PERFECT da Lamina da Lira!
	var slice_bolt: PrismProjectile = arena.spawn_prism_projectile(k.logical_pos + Vector2(0.0, -52.0), Vector2(0.0, 1.0))
	k.aim_dir = Vector2(0.0, -1.0)
	arena.step_manual_clock(0.500, 0.016)
	k.trigger_attack()
	h.expect(slice_bolt.is_expired, "Golpe PERFECT da espada deve cortar projetil inimigo no arco")
	k.step_simulation(0.30, Vector2.ZERO)

	var bolt: PrismProjectile = arena.active_projectiles[0]
	h.expect(not bolt.reflected, "Projetil recem disparado inicia nao-refletido")

	# 3. Ativa Perfect Parry do Orfeu em t=1.000 e posiciona o projetil entrando no escudo -> REFLETE!
	arena.step_manual_clock(1.000, 0.016)
	k.trigger_shield()
	h.expect(k.is_parry_active(), "Orfeu deve estar com Perfect Parry ativo")
	bolt.logical_pos = k.logical_pos + Vector2(44.0, 0.0)
	bolt.direction = Vector2(-1.0, 0.0)

	# Avanca simulacao ate o projetil refletir e acertar o Prisma!
	for _r: int in range(45):
		arena.step_manual_clock(1.000 + float(_r) * 0.016, 0.016)
		if prisma.is_dead:
			break

	h.expect(arena.rhythm_judge.projectiles_reflected == 1, "Perfect Parry deve contabilizar 1 projetil refletido (obtidos %d)" % arena.rhythm_judge.projectiles_reflected)
	h.expect(prisma.is_dead, "Projetil refletido (140 dmg) deve estilhacar o Prisma de volta")
	h.expect(arena.rhythm_judge.prismas_defeated == 1 and arena.rhythm_judge.enemies_defeated == 1, "RhythmJudge deve contabilizar 1 Prisma derrotado")
	h.expect(arena.vitral_shatter_fx.get_active_shard_count() >= 18, "Morte do Prisma deve gerar >= 18 cacos 2.5D Esmeralda/Latao")

	tree.root.remove_child(arena)
	arena.free()
