class_name TestArtOrfeuRig
extends RefCounted

## Suite headless do Passe de Arte do ORFEU (docs/design-refs/orfeu-art-bible.md):
## - 4 vistas direcionais reais (FRONT, BACK, LEFT, RIGHT) com histerese
## - Cadeias fisicas do penacho cinetico (6 segmentos) e manto assimetrico (4 segmentos) sem NaN/INF
## - CombatVfxLayer: smear frames de ataque, silhuetas chapadas de dash e estrela/impact frame de parry


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("art_orfeu_four_facings_and_secondary_physics", func() -> void:
		_test_four_facings_and_physics(tree, h)
	)
	h.run_test("art_orfeu_combat_vfx_smear_dash_and_parry", func() -> void:
		_test_combat_vfx(tree, h)
	)


static func _test_four_facings_and_physics(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var k: PrismaticKnight = arena.knight
	k.input_enabled = false
	h.expect(k.visual_rig != null, "PrismaticKnight deve possuir OrfeuVisualRig")
	h.expect(arena.combat_vfx != null, "CathedralArena deve possuir CombatVfxLayer")

	# Valida as 4 vistas direcionais (FRONT, BACK, LEFT, RIGHT)
	k.step_simulation(0.05, Vector2.ZERO, Vector2(0.0, 1.0))
	h.expect(k.get_facing_name() == "FRONT", "aim (0, 1) deve selecionar vista FRONT (obtido %s)" % k.get_facing_name())

	k.step_simulation(0.05, Vector2.ZERO, Vector2(0.0, -1.0))
	h.expect(k.get_facing_name() == "BACK", "aim (0, -1) deve selecionar vista BACK (obtido %s)" % k.get_facing_name())

	k.step_simulation(0.05, Vector2.ZERO, Vector2(-1.0, 0.0))
	h.expect(k.get_facing_name() == "LEFT", "aim (-1, 0) deve selecionar vista LEFT (obtido %s)" % k.get_facing_name())

	k.step_simulation(0.05, Vector2.ZERO, Vector2(1.0, 0.0))
	h.expect(k.get_facing_name() == "RIGHT", "aim (1, 0) deve selecionar vista RIGHT (obtido %s)" % k.get_facing_name())

	# Valida cadeias fisicas do penacho (6 nos) e manto (4 nos) durante corrida
	for _i: int in range(12):
		k.step_simulation(0.03, Vector2(1.0, 0.3))
	var plume: PackedVector2Array = k.visual_rig.get_plume_points_world()
	var cloak: PackedVector2Array = k.visual_rig.get_cloak_points_world()
	h.expect(plume.size() == OrfeuVisualRig.PLUME_NODES, "Penacho deve possuir 6 nos fisicos")
	h.expect(cloak.size() == OrfeuVisualRig.CLOAK_NODES, "Manto deve possuir 4 nos fisicos")
	for pt: Vector2 in plume:
		h.expect(pt.is_finite(), "No do penacho deve permanecer finito")
	for cpt: Vector2 in cloak:
		h.expect(cpt.is_finite(), "No do manto deve permanecer finito")

	tree.root.remove_child(arena)
	arena.free()


static func _test_combat_vfx(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var k: PrismaticKnight = arena.knight
	var vfx: CombatVfxLayer = arena.combat_vfx
	k.input_enabled = false

	# 1) Golpe PERFECT -> gera smear frame + estrela ritmica + cacos
	arena.step_manual_clock(0.500, 0.016)
	k.trigger_attack()
	h.expect(vfx.get_active_effect_count() >= 5, "Golpe PERFECT deve gerar smear, estrela e estilhacos (obtido %d)" % vfx.get_active_effect_count())

	# 2) Dash PERFECT -> gera silhuetas chapadas + speed lines + anel no piso
	k.step_simulation(0.25, Vector2.ZERO)
	arena.step_manual_clock(1.000, 0.016)
	k.trigger_dash(Vector2(1.0, 0.0))
	for _d: int in range(5):
		k.step_simulation(0.03, Vector2.ZERO)
		vfx.step_vfx(0.03)
	h.expect(vfx.get_active_effect_count() > 0, "Dash PERFECT deve manter efeitos ativos durante a arrancada")

	# 3) Perfect Parry -> estrela + impact frame
	k.step_simulation(0.35, Vector2.ZERO)
	arena.step_manual_clock(1.500, 0.016)
	k.trigger_shield()
	var outcome: String = k.consume_incoming_hit(Vector2(0.0, -80.0))
	h.expect(outcome == "PERFECT_PARRY", "Escudo em t=1.50s deve produzir PERFECT_PARRY")

	# Avanca > 0.6s -> todos os efeitos de curta duracao devem expirar limpos
	for _c: int in range(16):
		vfx.step_vfx(0.05)
	h.expect(vfx.get_active_effect_count() == 0, "Todos os VFX temporarios devem expirar apos 0.8s (restaram %d)" % vfx.get_active_effect_count())

	tree.root.remove_child(arena)
	arena.free()
