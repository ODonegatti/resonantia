class_name TestArtCrystalShatter
extends RefCounted

## Suite headless do Passo 2 de Arte (Eco de Cristal + VitralShatterFx 2.5D):
## - Fisica 2.5D dos estilhacos (altura z >= 0, gravidade, quique no piso e expiracao limpa)
## - Rachaduras progressivas (estagio 0 -> 1 -> 2), estilhacamento total em 0 HP
##   e reforma automatica apos 2 batidas (estilo Skelly em Hades).


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("art_crystal_shatter_2_5d_physics_and_reform_cycle", func() -> void:
		_test_crystal_shatter_cycle(tree, h)
	)


static func _test_crystal_shatter_cycle(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	h.expect(arena.vitral_shatter_fx != null, "CathedralArena deve possuir VitralShatterFx")
	var crystal: TrainingCrystal = arena.training_crystal
	var fx: VitralShatterFx = arena.vitral_shatter_fx
	var k: PrismaticKnight = arena.knight
	k.input_enabled = false
	k.logical_pos = Vector2(0.0, -5.0)
	k.aim_dir = Vector2(0.0, -1.0)

	h.expect(crystal.get_crack_stage() == 0 and not crystal.is_shattered(), "Cristal deve iniciar intacto (stage 0)")

	# 1o golpe PERFECT (100 dano -> 300/400 HP = 75% -> ainda stage 0)
	arena.step_manual_clock(0.500, 0.016)
	k.trigger_attack()
	h.expect(crystal.current_hp == 300, "Apos 1 golpe PERFECT, HP esperado 300 (obtido %d)" % crystal.current_hp)
	h.expect(fx.get_active_shard_count() >= 6, "Acerto no cristal deve soltar lascas no VitralShatterFx")

	# 2o golpe PERFECT (200/400 HP = 50% -> stage 1 trincado)
	k.step_simulation(0.25, Vector2.ZERO)
	arena.step_manual_clock(1.000, 0.016)
	k.trigger_attack()
	h.expect(crystal.get_crack_stage() == 1, "Em 50%% HP deve atingir estagio de rachadura 1 (obtido %d)" % crystal.get_crack_stage())

	# 3o golpe PERFECT (100/400 HP = 25% -> stage 2 critico)
	k.step_simulation(0.25, Vector2.ZERO)
	arena.step_manual_clock(1.500, 0.016)
	k.trigger_attack()
	h.expect(crystal.get_crack_stage() == 2, "Em 25%% HP deve atingir estagio critico 2 (obtido %d)" % crystal.get_crack_stage())

	# 4o golpe PERFECT (0 HP -> estilhaca completamente em 24 cacos 2.5D!)
	k.step_simulation(0.25, Vector2.ZERO)
	arena.step_manual_clock(2.000, 0.016)
	k.trigger_attack()
	h.expect(crystal.is_shattered() and crystal.shatter_count == 1, "Em 0 HP o cristal deve estilhacar completamente")
	h.expect(fx.get_active_shard_count() >= 20, "Estilhacamento total deve gerar >= 20 cacos 2.5D (obtido %d)" % fx.get_active_shard_count())

	# Simula fisica de queda e quique: nenhum caco pode atravessar abaixo do piso (z >= 0)
	for _step: int in range(20):
		fx.step_shatter(0.04)
		h.expect(fx.get_min_shard_height() >= 0.0, "Cacos 2.5D nunca devem ficar com altura z negativa")

	# Apos 2 batidas, o Eco de Cristal reforma automaticamente com 400 HP
	crystal.on_beat(2, 0.7)
	h.expect(crystal.is_shattered(), "Apos 1 batida ainda deve aguardar reforma")
	crystal.on_beat(3, 0.7)
	h.expect(not crystal.is_shattered() and crystal.current_hp == TrainingCrystal.MAX_INTEGRITY_HP, "Apos 2 batidas o cristal deve reformar com HP cheio")

	# Apos tempo suficiente (>1.3s), todos os cacos devem expirar limpos
	for _end: int in range(25):
		fx.step_shatter(0.06)
	h.expect(fx.get_active_shard_count() == 0, "Cacos devem expirar limpos apos vida util")

	tree.root.remove_child(arena)
	arena.free()
