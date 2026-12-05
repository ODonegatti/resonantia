class_name TestCard02CathedralArena
extends RefCounted

## Suite headless do Card #2 (Sprint 5):
## - ArenaGeometry: projecao Hibrida Top-Down 3/4 (Y_SCALE=0.82), inversao de mira, confinamento e polar->logico
## - CathedralArena.tscn: main_scene oficial, GL Compatibility, shaders WebGL2 carregados,
##   resposta visual a secoes/batidas, paralaxe reativa e screen-shake amortecido.


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("card02_arena_geometry_projection_clamping_and_polar", func() -> void:
		_test_arena_geometry(h)
	)
	h.run_test("card02_cathedral_arena_scene_shaders_parallax_and_shake", func() -> void:
		_test_cathedral_arena_scene(tree, h)
	)


static func _test_arena_geometry(h: TestHarness) -> void:
	var geo: ArenaGeometry = ArenaGeometry.new()
	h.expect_approx(geo.y_scale, 0.82, 0.0001, "Y_SCALE oficial 3/4")
	h.expect_approx(geo.radius, 295.0, 0.001, "Raio logico da arena")

	# Round-trip logico -> tela -> logico
	var sample_logical: Vector2 = Vector2(120.0, -150.0)
	var screen_pt: Vector2 = geo.logical_to_screen(sample_logical)
	h.expect_approx(screen_pt.x, geo.center.x + 120.0, 0.001, "Projecao X")
	h.expect_approx(screen_pt.y, geo.center.y - 150.0 * 0.82, 0.001, "Projecao Y 3/4")
	var back_logical: Vector2 = geo.screen_to_logical(screen_pt)
	h.expect_approx(back_logical.x, sample_logical.x, 0.001, "Inversao X")
	h.expect_approx(back_logical.y, sample_logical.y, 0.001, "Inversao Y")

	# Confinamento circular com margem
	var far_out: Vector2 = Vector2(600.0, 0.0)
	var clamped: Vector2 = geo.clamp_logical(far_out, 20.0)
	h.expect_approx(clamped.length(), geo.radius - 20.0, 0.01, "Confinamento circular com margem")
	h.expect(geo.is_inside(clamped, 20.0), "Ponto clampado deve estar dentro da arena")
	h.expect(not geo.is_inside(far_out), "Ponto distante deve estar fora da arena")

	# Coordenadas polares do contrato EncounterChart v1 (0, 90, 180, 270 graus)
	var p0: Vector2 = geo.polar_to_logical(0.0, 1.0)
	h.expect_approx(p0.x, geo.radius, 0.01, "Polar 0 deg X")
	h.expect_approx(p0.y, 0.0, 0.01, "Polar 0 deg Y")
	var p90: Vector2 = geo.polar_to_logical(90.0, 0.5)
	h.expect_approx(p90.x, 0.0, 0.01, "Polar 90 deg X")
	h.expect_approx(p90.y, geo.radius * 0.5, 0.01, "Polar 90 deg Y")

	# UV para o shader do piso
	var uv_center: Vector2 = geo.logical_to_uv(Vector2.ZERO)
	h.expect_approx(uv_center.x, 0.5, 0.001, "UV centro X")
	h.expect_approx(uv_center.y, 0.5, 0.001, "UV centro Y")


static func _test_cathedral_arena_scene(tree: SceneTree, h: TestHarness) -> void:
	var main_scene: String = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	h.expect(main_scene == "res://scenes/arena/CathedralArena.tscn", "main_scene oficial deve ser CathedralArena.tscn (obtido %s)" % main_scene)

	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	h.expect(packed is PackedScene, "Falha ao carregar CathedralArena.tscn")
	if not (packed is PackedScene):
		return

	var instance: Node = (packed as PackedScene).instantiate()
	h.expect(instance is CathedralArena, "Raiz de CathedralArena.tscn deve ser CathedralArena")
	if not (instance is CathedralArena):
		instance.free()
		return

	var arena: CathedralArena = instance as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	# Verifica nos e shaders WebGL2 Compatibility carregados
	h.expect(arena.backdrop_rosacea != null and arena.backdrop_rosacea.material is ShaderMaterial, "BackdropRosacea deve possuir ShaderMaterial")
	h.expect(arena.god_rays_rect != null and arena.god_rays_rect.material is ShaderMaterial, "GodRays deve possuir ShaderMaterial")
	h.expect(arena.arena_floor != null and arena.arena_floor.get_shader_material() != null, "ArenaFloor deve possuir ShaderMaterial")

	var floor_mat: ShaderMaterial = arena.arena_floor.get_shader_material()
	if floor_mat != null:
		h.expect(floor_mat.shader != null and floor_mat.shader.resource_path.ends_with("arena_floor_vitral.gdshader"), "Shader do piso incorreto")
	var rays_mat: ShaderMaterial = arena.god_rays_rect.material as ShaderMaterial
	if rays_mat != null:
		h.expect(rays_mat.shader != null and rays_mat.shader.resource_path.ends_with("god_rays.gdshader"), "Shader de god-rays incorreto")

	# Atualiza foco do jogador -> verifica UV no piso e deslocamento de paralaxe oposto
	arena.set_player_focus_logical(Vector2(147.5, 0.0), 0.9)
	arena.step_manual_clock(0.0, 0.016)
	arena.step_manual_clock(0.05, 0.5)
	if floor_mat != null:
		var player_uv: Vector2 = floor_mat.get_shader_parameter("u_player_uv") as Vector2
		h.expect_approx(player_uv.x, 0.75, 0.01, "Uniform u_player_uv.x deve refletir foco logico")
	var parallax_offset: Vector2 = arena.parallax_layer.get_current_parallax_offset()
	h.expect(parallax_offset.x < -2.0, "Paralaxe deve deslocar no sentido oposto ao jogador (obtido %.2f)" % parallax_offset.x)

	# Avanco para DROP (t=8.0) -> pulso forte nos shaders e secao DROP na telemetria
	arena.step_manual_clock(8.0, 0.016)
	var snap: Dictionary = arena.get_telemetry_snapshot()
	h.expect(str(snap.get("section", "")) == "DROP", "Secao em t=8.0 deve ser DROP")
	if floor_mat != null:
		var floor_pulse: float = float(floor_mat.get_shader_parameter("u_pulse"))
		h.expect(floor_pulse >= 0.95, "Uniform u_pulse do piso deve pulsar forte no DROP (obtido %.3f)" % floor_pulse)

	# Screen-shake amortecido volta a zero
	arena.add_camera_shake(0.8)
	h.expect(arena.get_camera_shake_strength() >= 0.79, "Screen-shake deve ser registrado")
	arena.step_manual_clock(8.1, 0.016)
	h.expect(arena.arena_camera.offset.length() > 0.1, "Camera deve deslocar durante screen-shake")
	arena.step_manual_clock(9.0, 1.0)
	h.expect_approx(arena.get_camera_shake_strength(), 0.0, 0.01, "Screen-shake deve decair para 0")
	h.expect_approx(arena.arena_camera.offset.length(), 0.0, 0.01, "Camera offset deve restaurar para (0,0)")

	# WebBridge acoplada na nova cena
	var cal_res: Dictionary = arena.web_bridge.handle_set_calibration_offset_ms(35.0)
	h.expect(bool(cal_res.get("ok", false)), "WebBridge.handle_set_calibration_offset_ms deve retornar ok=true")
	h.expect_approx(arena.rhythm_clock.get_calibration_offset_ms(), 35.0, 0.01, "Offset aplicado pela WebBridge")

	tree.root.remove_child(arena)
	arena.free()
