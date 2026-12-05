class_name TestCard04PrismaticKnight
extends RefCounted

## Suite headless do Card #4 (Sprint 5):
## - PrismaticKnight instanciado em CathedralArena com CombatSfxAudio procedural
## - Movimento 8 direcoes confinado a ArenaGeometry (com margem de corpo)
## - Golpe Prismatico, Dash Ritmico (i-frames PERFECT > GREAT > OFF-BEAT=0) e Escudo / Perfect Parry
## - consume_incoming_hit(): PERFECT_PARRY, BLOCKED, DODGED e HIT


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("card04_knight_movement_clamping_and_sfx_synth", func() -> void:
		_test_movement_and_sfx(tree, h)
	)
	h.run_test("card04_knight_attack_dash_iframes_and_perfect_parry", func() -> void:
		_test_combat_states(tree, h)
	)


static func _test_movement_and_sfx(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	h.expect(packed is PackedScene, "Falha ao carregar CathedralArena.tscn")
	if not (packed is PackedScene):
		return

	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	h.expect(arena.knight != null, "CathedralArena deve conter PrismaticKnight em CombatLayer")
	var k: PrismaticKnight = arena.knight
	h.expect(k.combat_sfx != null, "PrismaticKnight deve possuir CombatSfxAudio")
	h.expect(k.combat_sfx.has_stream("attack_perfect"), "SFX procedural attack_perfect ausente")
	h.expect(k.combat_sfx.has_stream("parry_perfect"), "SFX procedural parry_perfect ausente")
	h.expect(k.combat_sfx.has_stream("dash_perfect"), "SFX procedural dash_perfect ausente")

	# Movimento diagonal em 8 direcoes e confinamento dentro da arena circular
	k.input_enabled = false
	var start_pos: Vector2 = k.logical_pos
	for _step: int in range(15):
		k.step_simulation(0.05, Vector2(1.0, -1.0))
	h.expect(k.logical_pos.x > start_pos.x + 20.0, "Movimento diagonal deve avancar em +X")
	h.expect(k.logical_pos.y < start_pos.y - 20.0, "Movimento diagonal deve avancar em -Y")

	# Empurra bem para fora da arena -> deve respeitar clamp circular com BODY_RADIUS
	for _step2: int in range(60):
		k.step_simulation(0.05, Vector2(1.0, 0.0))
	h.expect(arena.geometry.is_inside(k.logical_pos, PrismaticKnight.BODY_RADIUS), "Cavaleiro deve permanecer confinado dentro do raio da arena")
	var expected_screen: Vector2 = arena.geometry.logical_to_screen(k.logical_pos)
	h.expect_approx(k.position.x, expected_screen.x, 0.5, "Posicao de tela X do Cavaleiro")
	h.expect_approx(k.position.y, expected_screen.y, 0.5, "Posicao de tela Y (3/4) do Cavaleiro")

	tree.root.remove_child(arena)
	arena.free()


static func _test_combat_states(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var k: PrismaticKnight = arena.knight
	k.input_enabled = false

	# 1) Golpe Prismatico em PERFECT (t=0.500s) -> emite sinal com reach=128 e registra no RhythmJudge
	var captured_reaches: Array[float] = []
	k.attack_performed.connect(func(_o: Vector2, _d: Vector2, reach: float, _arc: float, _j: Dictionary) -> void:
		captured_reaches.append(reach)
	)
	arena.step_manual_clock(0.500, 0.016)
	var atk_res: Dictionary = k.trigger_attack()
	h.expect(str(atk_res.get("grade", "")) == RhythmJudge.GRADE_PERFECT, "Golpe em t=0.50s deve ser PERFECT")
	h.expect(captured_reaches.size() == 1 and is_equal_approx(captured_reaches[0], 128.0), "Alcance PERFECT esperado 128px")

	# 2) Dash PERFECT (t=1.000s) -> ativa i-frames e esquiva de impacto (DODGED)
	arena.step_manual_clock(1.000, 0.016)
	k.step_simulation(0.25, Vector2.ZERO) # libera cooldowns
	var dash_res: Dictionary = k.trigger_dash(Vector2(1.0, 0.0))
	h.expect(str(dash_res.get("grade", "")) == RhythmJudge.GRADE_PERFECT, "Dash em t=1.00s deve ser PERFECT")
	h.expect(k.is_dashing(), "Cavaleiro deve entrar em estado dashing")
	h.expect(k.is_invulnerable(), "Dash PERFECT deve conceder i-frames")
	h.expect(k.consume_incoming_hit(Vector2.ZERO) == "DODGED", "Impacto durante i-frames do Dash deve retornar DODGED")

	# 3) Dash OFF-BEAT (t=1.250s = contratempo exato 250ms) -> executa sem travar mas sem i-frames
	k.step_simulation(0.35, Vector2.ZERO)
	arena.step_manual_clock(1.250, 0.016)
	var dash_off: Dictionary = k.trigger_dash(Vector2(0.0, -1.0))
	h.expect(str(dash_off.get("grade", "")) == RhythmJudge.GRADE_OFF_BEAT, "Dash em t=1.25s deve ser OFF-BEAT")
	h.expect(k.is_dashing(), "Dash OFF-BEAT nao deve travar o jogador")
	h.expect(not k.is_invulnerable(), "Dash OFF-BEAT nao deve conceder bonus de i-frames")

	# 4) Escudo PERFECT (t=1.500s) -> ativa PERFECT PARRY e pontua bonus no RhythmJudge
	k.step_simulation(0.35, Vector2.ZERO)
	arena.step_manual_clock(1.500, 0.016)
	var shield_p: Dictionary = k.trigger_shield()
	h.expect(str(shield_p.get("grade", "")) == RhythmJudge.GRADE_PERFECT, "Escudo em t=1.50s deve ser PERFECT")
	h.expect(k.is_parry_active(), "Escudo PERFECT deve ativar janela PERFECT PARRY")
	var score_before_parry: int = arena.rhythm_judge.score
	var parry_outcome: String = k.consume_incoming_hit(Vector2(0.0, -120.0))
	h.expect(parry_outcome == "PERFECT_PARRY", "Impacto durante Perfect Parry deve retornar PERFECT_PARRY")
	h.expect(arena.rhythm_judge.perfect_parry_count == 1, "perfect_parry_count deve incrementar para 1")
	h.expect(arena.rhythm_judge.score > score_before_parry, "Score deve receber bonus de Perfect Parry")

	# 5) Escudo GREAT (t=2.070s = +70ms) -> BLOCKED (sem perfect parry)
	k.step_simulation(0.35, Vector2.ZERO)
	arena.step_manual_clock(2.070, 0.016)
	var shield_g: Dictionary = k.trigger_shield()
	h.expect(str(shield_g.get("grade", "")) == RhythmJudge.GRADE_GREAT, "Escudo em t=2.07s deve ser GREAT")
	h.expect(k.is_shield_active() and not k.is_parry_active(), "Escudo GREAT deve bloquear sem Perfect Parry")
	h.expect(k.consume_incoming_hit(Vector2(0.0, -120.0)) == "BLOCKED", "Impacto durante escudo GREAT deve retornar BLOCKED")

	# 6) Sem escudo e sem dash -> HIT
	k.step_simulation(0.35, Vector2.ZERO)
	h.expect(k.consume_incoming_hit(Vector2(0.0, -120.0)) == "HIT", "Sem escudo nem i-frames deve retornar HIT")

	tree.root.remove_child(arena)
	arena.free()
