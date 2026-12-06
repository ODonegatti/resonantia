class_name TestArtCathedralStage
extends RefCounted

## Suite headless do Passe de Arte do Palco (Fundo + Arena 3/4):
## - Nave gotica em 3 planos de paralaxe (0.25x fundo, 0.42x arco/Rosacea, 1.0x primeiro plano)
## - Rosacea-equalizador fixa (rotation == 0, u_equalizer_mode == 1.0)
## - Shader abyss_mist.gdshader carregado e reativo + 8 marcos cardeais na borda da ArenaFloor.


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("art_stage_three_parallax_planes_equalizer_rosacea_and_mist", func() -> void:
		_test_cathedral_stage(tree, h)
	)


static func _test_cathedral_stage(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	h.expect(arena.backdrop_nave != null, "CathedralArena deve possuir CathedralBackdropLayer")
	h.expect(arena.abyss_mist_rect != null and arena.abyss_mist_rect.material is ShaderMaterial, "CathedralArena deve possuir AbyssMist com ShaderMaterial")
	if arena.abyss_mist_rect != null and arena.abyss_mist_rect.material is ShaderMaterial:
		var mist_mat: ShaderMaterial = arena.abyss_mist_rect.material as ShaderMaterial
		h.expect(mist_mat.shader != null and mist_mat.shader.resource_path.ends_with("abyss_mist.gdshader"), "Shader de neblina abissal incorreto")

	# Rosacea-equalizador fixa (estrutura de pedra nao gira)
	h.expect(arena.backdrop_rosacea.equalizer_mode, "BackdropRosacea deve operar em equalizer_mode=true")
	h.expect_approx(arena.backdrop_rosacea.rotation_speed_rad, 0.0, 0.0001, "Rosacea fixa deve ter rotation_speed_rad=0")
	arena.step_manual_clock(4.0, 0.5)
	h.expect_approx(arena.backdrop_rosacea.rotation, 0.0, 0.0001, "Rotacao da Rosacea deve permanecer fixa em 0 rad")
	var ros_mat: ShaderMaterial = arena.backdrop_rosacea.material as ShaderMaterial
	if ros_mat != null:
		h.expect_approx(float(ros_mat.get_shader_parameter("u_equalizer_mode")), 1.0, 0.01, "Uniform u_equalizer_mode deve ser 1.0")

	# 3 velocidades distintas de paralaxe (fundo < meio < primeiro plano)
	arena.set_player_focus_logical(Vector2(220.0, 0.0), 0.8)
	arena.step_manual_clock(4.5, 0.5)
	var far_x: float = absf(arena.backdrop_nave.get_far_parallax_offset().x)
	var mid_x: float = absf(arena.backdrop_nave.get_mid_parallax_offset().x)
	var fg_x: float = absf(arena.parallax_layer.get_current_parallax_offset().x)
	h.expect(far_x > 1.0 and mid_x > far_x and fg_x > mid_x, "Paralaxe deve escalar em 3 planos (far=%.2f < mid=%.2f < fg=%.2f)" % [far_x, mid_x, fg_x])

	# 8 marcos cardeais de latao na borda da arena
	h.expect(arena.arena_floor.get_cardinal_marker_count() == 8, "ArenaFloor deve expor 8 marcos cardeais")

	tree.root.remove_child(arena)
	arena.free()
