class_name TestArtEnemyRigs
extends RefCounted

## Suite headless do Passo 3 de Arte (Inimigos & Boss + Galeria ArtShowcase):
## - ShardVisualRig (Melee): estados IDLE/TELEGRAPH/STRIKE/HURT, avanco de telegraph e paleta shatter
## - PrismaVisualRig (Ranged): estados IDLE/CHARGE_ONSET/FIRE/HURT, carga e paleta shatter
## - SeraphVisualRig (Boss): 6 fases (CALM -> DROP_CLIMAX/ATTACK/HURT), pulso e paleta shatter
## - ArtShowcase.tscn: instanciacao completa com 5 entidades, troca dos modos 1..5, rotacao do Orfeu e shatter 2.5D.


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("art_enemy_rigs_states_palettes_and_updates", func() -> void:
		_test_enemy_rigs(tree, h)
	)
	h.run_test("art_showcase_scene_modes_and_shatter_burst", func() -> void:
		_test_art_showcase_scene(tree, h)
	)


static func _test_enemy_rigs(tree: SceneTree, h: TestHarness) -> void:
	# 1. ShardVisualRig (Melee)
	var shard: ShardVisualRig = ShardVisualRig.new()
	tree.root.add_child(shard)
	h.expect(shard.get_state_name() == "IDLE", "Shard deve iniciar em IDLE")
	shard.set_state(ShardVisualRig.State.TELEGRAPH, 0.2)
	shard.pulse_on_beat(0.9)
	shard.update_rig(Vector2(1.0, 0.25), 0.15)
	h.expect(shard.get_state_name() == "TELEGRAPH", "Shard deve estar em TELEGRAPH")
	h.expect(shard.telegraph_progress > 0.2, "Shard telegraph_progress deve avancar no update_rig")
	shard.set_state(ShardVisualRig.State.STRIKE, 1.0)
	shard.update_rig(Vector2(1.0, 0.0), 0.05)
	h.expect(shard.get_state_name() == "STRIKE", "Shard deve alternar para STRIKE")
	shard.set_state(ShardVisualRig.State.HURT, 0.0)
	h.expect(shard.get_state_name() == "HURT", "Shard deve alternar para HURT")
	h.expect(ShardVisualRig.get_shatter_palette().size() >= 4, "Shard deve fornecer paleta de estilhacamento Rubi/Ambar")
	tree.root.remove_child(shard)
	shard.free()

	# 2. PrismaVisualRig (Ranged)
	var prisma: PrismaVisualRig = PrismaVisualRig.new()
	tree.root.add_child(prisma)
	h.expect(prisma.get_state_name() == "IDLE", "Prisma deve iniciar em IDLE")
	prisma.set_state(PrismaVisualRig.State.CHARGE_ONSET, 0.15)
	prisma.pulse_on_beat(0.85)
	prisma.update_rig(Vector2(-1.0, 0.4), 0.20)
	h.expect(prisma.get_state_name() == "CHARGE_ONSET", "Prisma deve estar em CHARGE_ONSET")
	h.expect(prisma.charge_progress > 0.15, "Prisma charge_progress deve avancar no update_rig")
	prisma.set_state(PrismaVisualRig.State.FIRE, 1.0)
	prisma.update_rig(Vector2(-1.0, 0.4), 0.05)
	h.expect(prisma.get_state_name() == "FIRE", "Prisma deve alternar para FIRE")
	prisma.set_state(PrismaVisualRig.State.HURT, 0.0)
	h.expect(prisma.get_state_name() == "HURT", "Prisma deve alternar para HURT")
	h.expect(PrismaVisualRig.get_shatter_palette().size() >= 4, "Prisma deve fornecer paleta de estilhacamento Esmeralda/Latao")
	tree.root.remove_child(prisma)
	prisma.free()

	# 3. SeraphVisualRig (Boss)
	var seraph: SeraphVisualRig = SeraphVisualRig.new()
	tree.root.add_child(seraph)
	h.expect(seraph.get_phase_name() == "CALM", "Serafim deve iniciar em CALM")
	var phases: Array[SeraphVisualRig.Phase] = [
		SeraphVisualRig.Phase.BUILDUP,
		SeraphVisualRig.Phase.DROP_CLIMAX,
		SeraphVisualRig.Phase.TELEGRAPH,
		SeraphVisualRig.Phase.ATTACK,
		SeraphVisualRig.Phase.HURT,
	]
	var expected_names: Array[String] = ["BUILDUP", "DROP_CLIMAX", "TELEGRAPH", "ATTACK", "HURT"]
	for i: int in range(phases.size()):
		seraph.set_phase(phases[i])
		seraph.pulse_on_beat(1.0)
		seraph.update_rig(Vector2(0.0, 1.0), 0.05)
		h.expect(seraph.get_phase_name() == expected_names[i], "Serafim fase esperada %s (obtida %s)" % [expected_names[i], seraph.get_phase_name()])
	h.expect(SeraphVisualRig.get_shatter_palette().size() >= 5, "Serafim deve fornecer paleta prismatica completa de shatter")
	tree.root.remove_child(seraph)
	seraph.free()


static func _test_art_showcase_scene(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/ui/ArtShowcase.tscn")
	h.expect(packed is PackedScene, "ArtShowcase.tscn deve carregar como PackedScene")
	var showcase: ArtShowcase = (packed as PackedScene).instantiate() as ArtShowcase
	tree.root.add_child(showcase)

	h.expect(showcase.orfeu_rig != null, "ArtShowcase deve instanciar OrfeuVisualRig")
	h.expect(showcase.training_crystal != null, "ArtShowcase deve instanciar TrainingCrystal")
	h.expect(showcase.shard_rig != null, "ArtShowcase deve instanciar ShardVisualRig")
	h.expect(showcase.prisma_rig != null, "ArtShowcase deve instanciar PrismaVisualRig")
	h.expect(showcase.seraph_rig != null, "ArtShowcase deve instanciar SeraphVisualRig")
	h.expect(showcase.vitral_shatter_fx != null, "ArtShowcase deve instanciar VitralShatterFx")
	h.expect(showcase.combat_vfx_layer != null, "ArtShowcase deve instanciar CombatVfxLayer")

	# Modo 2: TELEGRAPH
	showcase.set_showcase_mode(ArtShowcase.MODE_TELEGRAPH)
	showcase.step_showcase(0.05)
	h.expect(showcase.shard_rig.state == ShardVisualRig.State.TELEGRAPH, "Modo 2 deve colocar Shard em TELEGRAPH")
	h.expect(showcase.prisma_rig.state == PrismaVisualRig.State.CHARGE_ONSET, "Modo 2 deve colocar Prisma em CHARGE_ONSET")
	h.expect(showcase.seraph_rig.phase == SeraphVisualRig.Phase.TELEGRAPH, "Modo 2 deve colocar Serafim em TELEGRAPH")

	# Modo 3: ATTACK (gera slash smear do Orfeu e disparos)
	showcase.set_showcase_mode(ArtShowcase.MODE_ATTACK)
	showcase.step_showcase(0.05)
	h.expect(showcase.shard_rig.state == ShardVisualRig.State.STRIKE, "Modo 3 deve colocar Shard em STRIKE")
	h.expect(showcase.prisma_rig.state == PrismaVisualRig.State.FIRE, "Modo 3 deve colocar Prisma em FIRE")
	h.expect(showcase.seraph_rig.phase == SeraphVisualRig.Phase.ATTACK, "Modo 3 deve colocar Serafim em ATTACK")
	h.expect(showcase.combat_vfx_layer.get_active_effect_count() > 0, "Modo 3 deve gerar VFX de corte no CombatVfxLayer")

	# Modo 4: DROP CLIMAX
	showcase.set_showcase_mode(ArtShowcase.MODE_DROP)
	showcase.step_showcase(0.52) # atravessa 1 batida de 120 BPM
	h.expect(showcase.seraph_rig.phase == SeraphVisualRig.Phase.DROP_CLIMAX, "Modo 4 deve colocar Serafim em DROP_CLIMAX")

	# Modo 5: SHATTER TEST 2.5D
	showcase.set_showcase_mode(ArtShowcase.MODE_SHATTER)
	h.expect(showcase.vitral_shatter_fx.get_active_shard_count() >= 40, "Modo 5 deve gerar >= 40 cacos 2.5D nas entidades (obtido %d)" % showcase.vitral_shatter_fx.get_active_shard_count())
	for _s: int in range(8):
		showcase.step_showcase(0.04)
		h.expect(showcase.vitral_shatter_fx.get_min_shard_height() >= 0.0, "Cacos 2.5D no ArtShowcase devem manter altura z >= 0")

	# Rotacao de vistas do Orfeu e toggle de pulso
	var initial_facing: String = showcase.orfeu_rig.get_facing_name()
	showcase.cycle_orfeu_facing()
	h.expect(showcase.orfeu_rig.get_facing_name() != initial_facing, "cycle_orfeu_facing deve alternar vista real do Orfeu")
	showcase.toggle_beat_pulse()
	h.expect(not showcase.beat_pulse_enabled, "toggle_beat_pulse deve pausar o pulso automatico")

	tree.root.remove_child(showcase)
	showcase.free()
