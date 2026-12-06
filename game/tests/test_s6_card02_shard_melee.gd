class_name TestS6Card02ShardMelee
extends RefCounted

## Suite headless do Card #2 (Sprint 6 — Inimigo Melee SHARD):
## - Spawn via EncounterDirector (SPAWN_ENEMY SHARD) com PBR material + LightOccluder2D
## - Perseguicao ritmica confinada a ArenaGeometry, telegrafia de 1 batida e estocada cortante
## - Perfect Parry no bote: atordoa Shard, aplica 90 de dano de contra-ataque e dispara feixe
## - Golpe Prismatico do Orfeu elimina o Shard -> VitralShatterFx Rubi/Ambar, score + contadores e 0 vazamentos.


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("s6_card02_shard_spawn_telegraph_parry_counter_and_shatter", func() -> void:
		_test_shard_combat_lifecycle(tree, h)
	)


static func _test_shard_combat_lifecycle(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var k: PrismaticKnight = arena.knight
	k.input_enabled = false
	k.logical_pos = Vector2(0.0, 40.0)
	k.aim_dir = Vector2(0.0, -1.0)

	# 1. Spawn direto de 1 Shard proximo ao Orfeu
	var shard: ShardEnemy = arena.spawn_shard(Vector2(0.0, -35.0))
	h.expect(shard != null, "spawn_shard deve criar e registrar ShardEnemy na CombatLayer")
	h.expect(arena.get_active_enemy_count() == 1, "active_enemies deve ser 1 apos spawn")
	h.expect(shard.visual_rig != null and shard.visual_rig.material is ShaderMaterial, "Shard deve receber material PBR entity_lit_vitral")
	h.expect(shard.get_node_or_null("FootLightOccluder") is LightOccluder2D, "Shard deve possuir LightOccluder2D")

	# 2. Fora da batida, step_enemy NAO pode disparar ataque; SO entra em TELEGRAPH na batida (on_beat)!
	shard.step_enemy(0.50, k)
	h.expect(shard.get_ai_state_name() == "CHASE", "Shard nao deve atacar fora da batida (obtido %s)" % shard.get_ai_state_name())
	shard.logical_pos = Vector2(0.0, -35.0)
	shard.on_beat(1, 1.0, 0.50, k.logical_pos)
	h.expect(shard.get_ai_state_name() == "TELEGRAPH", "Shard dentro do alcance deve entrar em TELEGRAPH na batida (obtido %s)" % shard.get_ai_state_name())
	h.expect(shard.visual_rig.state == ShardVisualRig.State.TELEGRAPH, "ShardVisualRig deve exibir cone de TELEGRAPH")

	# 3. Ativa Perfect Parry do Orfeu em t=1.000 -> a batida dispara o LUNGE e o Shard sofre contra-dano 90 + STUNNED!
	k.trigger_shield(1.000)
	h.expect(k.is_parry_active(), "Orfeu deve estar com Perfect Parry ativo")
	shard.on_beat(2, 0.8, 0.50, k.logical_pos)
	h.expect(shard.get_ai_state_name() == "LUNGE", "Shard deve iniciar LUNGE estritamente na batida seguinte")
	for _step: int in range(16):
		shard.step_enemy(0.02, k)
		if shard.current_hp < ShardEnemy.MAX_HP:
			break
	h.expect(shard.current_hp == ShardEnemy.MAX_HP - ShardEnemy.PARRY_COUNTER_DAMAGE, "Perfect Parry deve aplicar 90 de contra-dano no Shard (obtido HP=%d)" % shard.current_hp)
	h.expect(shard.get_ai_state_name() == "STUNNED", "Shard aparado por Perfect Parry deve ficar STUNNED (obtido %s)" % shard.get_ai_state_name())

	# 4. Orfeu golpeia PERFECT -> finaliza os 70 HP restantes e estilhaca no VitralShatterFx!
	k.step_simulation(0.30, Vector2.ZERO)
	k.logical_pos = shard.logical_pos + Vector2(0.0, 52.0)
	k.aim_dir = Vector2(0.0, -1.0)
	arena.step_manual_clock(1.500, 0.016)
	k.trigger_attack()
	h.expect(shard.is_dead, "Golpe PERFECT (100 dmg) deve matar Shard com 70 HP restantes")
	h.expect(arena.vitral_shatter_fx.get_active_shard_count() >= 18, "Morte do Shard deve gerar >= 18 cacos 2.5D Rubi/Ambar")
	h.expect(arena.rhythm_judge.enemies_defeated == 1 and arena.rhythm_judge.shards_defeated == 1, "RhythmJudge deve contabilizar 1 Shard derrotado")

	# Passo seguinte remove Shard morto da lista ativa
	arena.step_manual_clock(1.550, 0.02)
	h.expect(arena.get_active_enemy_count() == 0, "Shard morto deve ser removido de active_enemies")

	tree.root.remove_child(arena)
	arena.free()
