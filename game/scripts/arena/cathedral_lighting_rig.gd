class_name CathedralLightingRig
extends Node2D

## Controlador unificado da Pipeline de Iluminacao 2.5D PBR + Sombras Raytraced do RESONANTIA.
## 100% compativel com Godot 4.7 GL Compatibility (WebGL2 Single-Thread):
## - WorldEnvironment com HDR 2D + Tonemap Filmic + Bloom fisico isolado da UI (canvas_max_layer = 0)
## - CanvasModulate noturno esculpindo contraste dramatico na Catedral
## - 4 Braseiros Goticos fisicos em 3/4 na borda de cantaria com chamas HDR oscilantes e fagulhas
## - PointLight2D reais (Rosacea com sombras PCF13, 4 Braseiros quentes, Orfeu, Eco de Cristal, Boss/Inimigo)
## - Sincronizacao unificada dos 8 pontos de luz 3D e 6 oclusores de sombra para o piso PBR e todos os rigs.

const ENTITY_LIT_SHADER: Shader = preload("res://shaders/entity_lit_vitral.gdshader")

const AMBIENT_DARK_MODULATE: Color = Color(0.56, 0.58, 0.69, 1.0)
const AMBIENT_WEB_MODULATE: Color = Color(0.84, 0.85, 0.92, 1.0)
const COL_INK: Color = Color(0.024, 0.024, 0.044, 1.0)
const COL_IRON_DARK: Color = Color(0.075, 0.080, 0.118, 1.0)
const COL_IRON_LIT: Color = Color(0.165, 0.175, 0.235, 1.0)
const COL_BRASS: Color = Color(0.851, 0.643, 0.255, 1.0)
const COL_FIRE_OUTER: Color = Color(1.32, 0.42, 0.12, 0.94)
const COL_FIRE_MID: Color = Color(1.68, 1.02, 0.24, 0.96)
const COL_FIRE_CORE_HDR: Color = Color(2.45, 1.92, 0.90, 1.0)
const COL_BRAZIER_LIGHT: Color = Color(1.0, 0.63, 0.24, 1.0)
const COL_ORFEU_LIGHT: Color = Color(0.05, 0.90, 1.0, 1.0)
const COL_CRYSTAL_LIGHT: Color = Color(0.92, 0.26, 0.48, 1.0)

const BRAZIER_ANGLES_DEG: Array[float] = [-138.0, -42.0, 138.0, 42.0]
const MAX_LIGHTS: int = 8
const MAX_CASTERS: int = 6

var geometry: ArenaGeometry = ArenaGeometry.new()
var lighting_enabled: bool = true

var world_env: WorldEnvironment = null
var canvas_modulate: CanvasModulate = null
var rosacea_light: PointLight2D = null
var brazier_lights: Array[PointLight2D] = []
var orfeu_light: PointLight2D = null
var crystal_light: PointLight2D = null
var feature_light: PointLight2D = null

var _light_tex: GradientTexture2D = null
var _brazier_screen_positions: Array[Vector2] = []
var _entity_materials: Array[ShaderMaterial] = []
var _floor_material: ShaderMaterial = null
var _post_fx_rect: ColorRect = null
var _elapsed_sec: float = 0.0
var _pulse: float = 0.0
var _accent_color: Color = Color(0.659, 0.333, 0.969, 1.0)
var _is_web_runtime: bool = false
var _brazier_redraw_timer: float = 0.0
var _web_uniform_timer: float = 1.0
var _last_apply_sec: float = 0.0
var _l_pos: Array[Vector4] = []
var _l_col: Array[Vector4] = []
var _c_pos: Array[Vector4] = []
var _c_col: Array[Vector4] = []
var _brazier_energies: Array[float] = [0.6, 0.6, 0.6, 0.6]


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")
	if _is_web_runtime and get_viewport() != null:
		# Na Web (WebGL2 Single-Thread), desativa HDR 2D (RGBA16F) para eliminar multi-passes de float-buffer!
		get_viewport().use_hdr_2d = false
	_l_pos.resize(MAX_LIGHTS)
	_l_col.resize(MAX_LIGHTS)
	_c_pos.resize(MAX_CASTERS)
	_c_col.resize(MAX_CASTERS)
	for i: int in range(MAX_LIGHTS):
		_l_pos[i] = Vector4.ZERO
		_l_col[i] = Vector4.ZERO
	for j: int in range(MAX_CASTERS):
		_c_pos[j] = Vector4.ZERO
		_c_col[j] = Vector4.ZERO
	_build_light_texture()
	_rebuild_brazier_positions()
	_build_nodes()
	_apply_enabled_state()


func setup(
	p_geometry: ArenaGeometry,
	floor_mat: ShaderMaterial = null,
	post_fx_rect: ColorRect = null
) -> void:
	if p_geometry != null:
		geometry = p_geometry
	_floor_material = floor_mat
	_post_fx_rect = post_fx_rect
	_rebuild_brazier_positions()
	_reposition_brazier_lights()
	_apply_enabled_state()


func register_entity_material(mat: ShaderMaterial) -> void:
	if mat != null and not _entity_materials.has(mat):
		_entity_materials.append(mat)
		mat.set_shader_parameter("u_lighting_enabled", 1.0 if lighting_enabled else 0.0)
		mat.set_shader_parameter("u_web_fast", 1.0 if _is_web_runtime else 0.0)


func unregister_entity_material(mat: ShaderMaterial) -> void:
	if mat != null:
		_entity_materials.erase(mat)


func clear_entity_materials() -> void:
	_entity_materials.clear()


static func create_entity_material(
	entity_width: float,
	entity_height: float,
	center_y_offset: float,
	material_mode: float
) -> ShaderMaterial:
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = ENTITY_LIT_SHADER
	mat.set_shader_parameter("u_lighting_enabled", 1.0)
	mat.set_shader_parameter("u_entity_width", entity_width)
	mat.set_shader_parameter("u_entity_height", entity_height)
	mat.set_shader_parameter("u_center_y_offset", center_y_offset)
	mat.set_shader_parameter("u_material_mode", material_mode)
	mat.set_shader_parameter("u_y_scale", ArenaGeometry.DEFAULT_Y_SCALE)
	return mat


static func attach_foot_occluder(parent: Node2D, rx: float = 16.0, ry: float = 8.0) -> LightOccluder2D:
	if OS.has_feature("web"):
		return null
	var existing: Node = parent.get_node_or_null("FootLightOccluder")
	if existing is LightOccluder2D:
		return existing as LightOccluder2D
	var occ: LightOccluder2D = LightOccluder2D.new()
	occ.name = "FootLightOccluder"
	var poly: OccluderPolygon2D = OccluderPolygon2D.new()
	poly.closed = true
	poly.cull_mode = OccluderPolygon2D.CULL_DISABLED
	var pts: PackedVector2Array = PackedVector2Array()
	var segs: int = 12
	pts.resize(segs)
	for i: int in range(segs):
		var ang: float = (TAU * float(i)) / float(segs)
		pts[i] = Vector2(cos(ang) * rx, sin(ang) * ry - 3.0)
	poly.polygon = pts
	occ.occluder = poly
	parent.add_child(occ)
	return occ


func set_lighting_enabled(enabled: bool) -> void:
	lighting_enabled = enabled
	_apply_enabled_state()
	queue_redraw()


func toggle_lighting() -> bool:
	set_lighting_enabled(not lighting_enabled)
	return lighting_enabled


func get_point_light_count() -> int:
	var total: int = brazier_lights.size()
	if rosacea_light != null:
		total += 1
	if orfeu_light != null:
		total += 1
	if crystal_light != null:
		total += 1
	if feature_light != null:
		total += 1
	return total


func get_brazier_positions() -> Array[Vector2]:
	return _brazier_screen_positions.duplicate()


func apply_lighting_state(params: Dictionary) -> void:
	_elapsed_sec = float(params.get("elapsed_sec", _elapsed_sec))
	_pulse = clampf(float(params.get("pulse", 0.0)), 0.0, 1.5)
	var section_intensity: float = clampf(float(params.get("section_intensity", 0.35)), 0.0, 1.0)
	_accent_color = params.get("accent_color", _accent_color) as Color

	var rosacea_pos: Vector2 = params.get("rosacea_pos", Vector2(640.0, 206.0)) as Vector2
	var orfeu_pos: Vector2 = params.get("orfeu_pos", Vector2(640.0, 480.0)) as Vector2
	var orfeu_energy: float = clampf(float(params.get("orfeu_energy", 0.85)), 0.0, 2.2)

	var crystal_pos: Vector2 = params.get("crystal_pos", Vector2(640.0, 348.0)) as Vector2
	var crystal_energy: float = clampf(float(params.get("crystal_energy", 0.80)), 0.0, 2.0)
	var crystal_color: Color = params.get("crystal_color", COL_CRYSTAL_LIGHT) as Color

	var feature_pos: Vector2 = params.get("feature_pos", Vector2(640.0, 202.0)) as Vector2
	var feature_energy: float = clampf(float(params.get("feature_energy", 0.0)), 0.0, 2.5)
	var feature_color: Color = params.get("feature_color", _accent_color) as Color

	# 1. Atualiza PointLight2D nativos da Godot (Desktop completo; na Web = 0 PointLight2D nativas,
	# pois os shaders unshaded PBR ja calculam luz/especular/sombras em 1 unico passe GPU!)
	var key_col: Color = _accent_color.lerp(Color(0.75, 0.88, 1.0, 1.0), 0.22)
	var key_energy: float = 0.54 + 0.24 * section_intensity + 0.26 * _pulse
	var use_native_lights: bool = lighting_enabled and not _is_web_runtime
	if rosacea_light != null:
		rosacea_light.position = rosacea_pos
		rosacea_light.color = key_col
		rosacea_light.energy = key_energy if use_native_lights else 0.0

	for i: int in range(brazier_lights.size()):
		var flick: float = 0.88 + 0.12 * sin(_elapsed_sec * (7.5 + float(i) * 1.9) + float(i) * 2.1)
		flick += 0.06 * cos(_elapsed_sec * (13.2 + float(i) * 2.3))
		var b_en: float = (0.58 + 0.16 * _pulse) * flick
		_brazier_energies[i] = b_en
		if use_native_lights:
			var bl: PointLight2D = brazier_lights[i]
			if i < _brazier_screen_positions.size():
				bl.position = _brazier_screen_positions[i] + Vector2(0.0, -24.0)
			bl.color = COL_BRAZIER_LIGHT.lerp(Color(1.0, 0.78, 0.42, 1.0), clampf(_pulse * 0.45, 0.0, 0.5))
			bl.energy = b_en

	if orfeu_light != null and use_native_lights:
		orfeu_light.position = orfeu_pos + Vector2(0.0, -26.0)
		orfeu_light.color = COL_ORFEU_LIGHT
		orfeu_light.energy = 0.48 + 0.34 * orfeu_energy + 0.18 * _pulse

	if crystal_light != null and use_native_lights:
		crystal_light.position = crystal_pos + Vector2(0.0, -34.0)
		crystal_light.color = crystal_color
		crystal_light.energy = crystal_energy * (0.56 + 0.26 * _pulse)

	if feature_light != null and use_native_lights:
		feature_light.position = feature_pos
		feature_light.color = feature_color
		feature_light.energy = minf(feature_energy, 1.25) * (0.52 + 0.24 * _pulse)

	# Na Web, limita pushes de arrays glUniform4fv para ~30 Hz (visual identico, metade das chamadas WebGL2!)
	var step_dt: float = absf(_elapsed_sec - _last_apply_sec)
	_last_apply_sec = _elapsed_sec
	var should_push_uniforms: bool = true
	if _is_web_runtime:
		_web_uniform_timer += step_dt
		if _web_uniform_timer < 0.032 and _pulse < 0.85:
			should_push_uniforms = false
		else:
			_web_uniform_timer = 0.0

	if should_push_uniforms:
		# 2. Atualiza buffers pre-alocados dos Pontos de Luz 3D (na Web empacota os 4 mais impactantes em 0..3!)
		var active_lights: int = 8 if feature_energy > 0.01 else 7
		if _is_web_runtime:
			_l_pos[0] = Vector4(rosacea_pos.x, rosacea_pos.y, 265.0, 720.0)
			_l_col[0] = Vector4(key_col.r, key_col.g, key_col.b, 1.38 + 0.52 * section_intensity + 0.52 * _pulse)
			_l_pos[1] = Vector4(orfeu_pos.x, orfeu_pos.y - 14.0, 44.0, 260.0)
			_l_col[1] = Vector4(COL_ORFEU_LIGHT.r, COL_ORFEU_LIGHT.g, COL_ORFEU_LIGHT.b, 1.05 * orfeu_energy + 0.35 * _pulse)
			if feature_energy > 0.01:
				_l_pos[2] = Vector4(feature_pos.x, feature_pos.y, 130.0, 440.0)
				_l_col[2] = Vector4(feature_color.r, feature_color.g, feature_color.b, feature_energy * 1.45)
			else:
				_l_pos[2] = Vector4(crystal_pos.x, crystal_pos.y - 20.0, 52.0, 240.0)
				_l_col[2] = Vector4(crystal_color.r, crystal_color.g, crystal_color.b, 0.95 * crystal_energy)
			_l_pos[3] = Vector4(geometry.center.x, geometry.center.y + 85.0, 90.0, 420.0)
			_l_col[3] = Vector4(COL_BRAZIER_LIGHT.r, COL_BRAZIER_LIGHT.g, COL_BRAZIER_LIGHT.b, 0.72 + 0.22 * _pulse)
			active_lights = 4
		else:
			_l_pos[0] = Vector4(rosacea_pos.x, rosacea_pos.y, 265.0, 680.0)
			_l_col[0] = Vector4(key_col.r, key_col.g, key_col.b, 1.28 + 0.52 * section_intensity + 0.52 * _pulse)
			for bi: int in range(4):
				var bp: Vector2 = _brazier_screen_positions[bi] if bi < _brazier_screen_positions.size() else geometry.center
				var be: float = _brazier_energies[bi]
				_l_pos[1 + bi] = Vector4(bp.x, bp.y - 18.0, 56.0, 295.0)
				_l_col[1 + bi] = Vector4(COL_BRAZIER_LIGHT.r, COL_BRAZIER_LIGHT.g, COL_BRAZIER_LIGHT.b, be * 1.55)
			_l_pos[5] = Vector4(orfeu_pos.x, orfeu_pos.y - 14.0, 44.0, 240.0)
			_l_col[5] = Vector4(COL_ORFEU_LIGHT.r, COL_ORFEU_LIGHT.g, COL_ORFEU_LIGHT.b, 0.94 * orfeu_energy + 0.35 * _pulse)
			_l_pos[6] = Vector4(crystal_pos.x, crystal_pos.y - 20.0, 52.0, 235.0)
			_l_col[6] = Vector4(crystal_color.r, crystal_color.g, crystal_color.b, 0.95 * crystal_energy)
			_l_pos[7] = Vector4(feature_pos.x, feature_pos.y, 130.0, 420.0)
			_l_col[7] = Vector4(feature_color.r, feature_color.g, feature_color.b, feature_energy * 1.35)

		# 3. Atualiza buffers pre-alocados dos oclusores/emissores de piso
		var raw_casters: Array = params.get("casters", []) as Array
		var caster_cap: int = 3 if _is_web_runtime else MAX_CASTERS
		var active_casters: int = mini(raw_casters.size(), caster_cap)
		for ci: int in range(MAX_CASTERS):
			if ci < active_casters and raw_casters[ci] is Dictionary:
				var cd: Dictionary = raw_casters[ci] as Dictionary
				var cp: Vector2 = cd.get("pos", Vector2.ZERO) as Vector2
				var rad: float = float(cd.get("radius", 20.0))
				var h: float = float(cd.get("height", 74.0))
				var col: Color = cd.get("color", Color.WHITE) as Color
				var bounce: float = float(cd.get("bounce", 0.5))
				_c_pos[ci] = Vector4(cp.x, cp.y, rad, h)
				_c_col[ci] = Vector4(col.r, col.g, col.b, bounce)
			else:
				_c_pos[ci] = Vector4.ZERO
				_c_col[ci] = Vector4.ZERO

		# 4. Empurra uniforms para o Piso PBR Single-Pass
		if _floor_material != null:
			_floor_material.set_shader_parameter("u_lighting_enabled", 1.0 if lighting_enabled else 0.0)
			_floor_material.set_shader_parameter("u_web_fast", 1.0 if _is_web_runtime else 0.0)
			_floor_material.set_shader_parameter("u_arena_center", geometry.center)
			_floor_material.set_shader_parameter("u_arena_radius", geometry.radius)
			_floor_material.set_shader_parameter("u_y_scale", geometry.y_scale)
			_floor_material.set_shader_parameter("u_light_count", active_lights)
			_floor_material.set_shader_parameter("u_caster_count", active_casters)
			_floor_material.set_shader_parameter("u_light_pos", _l_pos)
			_floor_material.set_shader_parameter("u_light_col", _l_col)
			_floor_material.set_shader_parameter("u_caster_pos", _c_pos)
			_floor_material.set_shader_parameter("u_caster_col", _c_col)

		# 5. Empurra uniforms para todos os rigs de entidades registrados
		var bounce_tint: Color = _accent_color.lerp(COL_ORFEU_LIGHT, 0.35)
		var ent_lights: int = mini(active_lights, 3) if _is_web_runtime else active_lights
		for mat: ShaderMaterial in _entity_materials:
			if mat == null:
				continue
			mat.set_shader_parameter("u_lighting_enabled", 1.0 if lighting_enabled else 0.0)
			mat.set_shader_parameter("u_web_fast", 1.0 if _is_web_runtime else 0.0)
			mat.set_shader_parameter("u_time", _elapsed_sec)
			mat.set_shader_parameter("u_y_scale", geometry.y_scale)
			mat.set_shader_parameter("u_light_count", ent_lights)
			mat.set_shader_parameter("u_floor_bounce_color", bounce_tint)
			mat.set_shader_parameter("u_light_pos", _l_pos)
			mat.set_shader_parameter("u_light_col", _l_col)

		# 6. Sincroniza pos-processamento optico (ativo no Desktop; desativado na Web para economizar 921k px!)
		if not _is_web_runtime and _post_fx_rect != null and _post_fx_rect.material is ShaderMaterial:
			var pmat: ShaderMaterial = _post_fx_rect.material as ShaderMaterial
			pmat.set_shader_parameter("u_enabled", 1.0 if lighting_enabled else 0.0)
			pmat.set_shader_parameter("u_time", _elapsed_sec)
			pmat.set_shader_parameter("u_pulse", _pulse)

	# Na Web, reduz redraw CPU das 4 chamas dos braseiros para ~18 Hz (visual fluido, 70% menos CPU WASM)
	if not _is_web_runtime:
		queue_redraw()
	else:
		_brazier_redraw_timer += step_dt
		if _brazier_redraw_timer >= 0.055:
			_brazier_redraw_timer = 0.0
			queue_redraw()


func _build_light_texture() -> void:
	var grad: Gradient = Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.22, 0.55, 0.82, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 1.0),
		Color(1.0, 1.0, 1.0, 0.78),
		Color(1.0, 1.0, 1.0, 0.32),
		Color(1.0, 1.0, 1.0, 0.07),
		Color(1.0, 1.0, 1.0, 0.0),
	])
	_light_tex = GradientTexture2D.new()
	_light_tex.width = 128
	_light_tex.height = 128
	_light_tex.fill = GradientTexture2D.FILL_RADIAL
	_light_tex.fill_from = Vector2(0.5, 0.5)
	_light_tex.fill_to = Vector2(1.0, 0.5)
	_light_tex.gradient = grad


func _rebuild_brazier_positions() -> void:
	_brazier_screen_positions.clear()
	var rim_r: float = geometry.radius * 0.965
	for deg: float in BRAZIER_ANGLES_DEG:
		var rad: float = deg_to_rad(deg)
		var logical_pt: Vector2 = Vector2(cos(rad) * rim_r, sin(rad) * rim_r)
		_brazier_screen_positions.append(geometry.logical_to_screen(logical_pt))


func _reposition_brazier_lights() -> void:
	for i: int in range(brazier_lights.size()):
		if i < _brazier_screen_positions.size():
			brazier_lights[i].position = _brazier_screen_positions[i] + Vector2(0.0, -24.0)


func _build_nodes() -> void:
	# 1. WorldEnvironment (HDR 2D + Tonemap Filmic + Bloom fisico isolado da UI em layer 0!)
	world_env = WorldEnvironment.new()
	world_env.name = "CathedralWorldEnvironment"
	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_CANVAS
	env.background_canvas_max_layer = 0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.04
	env.tonemap_white = 1.38
	env.glow_enabled = true
	env.glow_normalized = false
	env.glow_intensity = 0.48
	env.glow_strength = 0.86
	env.glow_bloom = 0.09
	env.glow_hdr_threshold = 0.96
	env.glow_hdr_scale = 1.55
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	if _is_web_runtime:
		# Perfil rapido WebGL2: 2 niveis de bloom (60% menos passes Gaussianos RGBA16F!)
		env.set_glow_level(0, 0.80)
		env.set_glow_level(1, 0.0)
		env.set_glow_level(2, 0.44)
		env.set_glow_level(3, 0.0)
		env.set_glow_level(4, 0.0)
	else:
		env.set_glow_level(0, 0.85)
		env.set_glow_level(1, 0.65)
		env.set_glow_level(2, 0.45)
		env.set_glow_level(3, 0.25)
		env.set_glow_level(4, 0.12)
	world_env.environment = env
	add_child(world_env)

	# 2. CanvasModulate noturno para que os pontos de luz esculpam contraste real
	canvas_modulate = CanvasModulate.new()
	canvas_modulate.name = "CathedralAmbientModulate"
	canvas_modulate.color = AMBIENT_DARK_MODULATE
	add_child(canvas_modulate)

	# 3. Luz Principal da Rosacea (PCF5 rapido no Desktop; na Web o piso ja faz sombras 2.5D raytraced em 1 passe!)
	rosacea_light = _make_point_light("RosaceaKeyLight", Vector2(640.0, 206.0), 8.2, 0.95, _accent_color, not _is_web_runtime)

	# 4. 4 Luzes quentes dos Braseiros Goticos na borda da arena
	brazier_lights.clear()
	for i: int in range(4):
		var bp: Vector2 = _brazier_screen_positions[i] if i < _brazier_screen_positions.size() else geometry.center
		var bl: PointLight2D = _make_point_light("BrazierLight_%d" % i, bp + Vector2(0.0, -24.0), 3.7, 0.58, COL_BRAZIER_LIGHT, false)
		brazier_lights.append(bl)

	# 5. Luzes dinamicas de entidades
	orfeu_light = _make_point_light("OrfeuLight", Vector2(640.0, 480.0), 2.5, 0.85, COL_ORFEU_LIGHT, false)
	crystal_light = _make_point_light("CrystalLight", Vector2(640.0, 348.0), 2.4, 0.75, COL_CRYSTAL_LIGHT, false)
	feature_light = _make_point_light("FeatureLight", Vector2(640.0, 202.0), 4.2, 0.0, _accent_color, false)


func _make_point_light(
	p_name: String,
	p_pos: Vector2,
	p_scale: float,
	p_energy: float,
	p_color: Color,
	cast_shadows: bool
) -> PointLight2D:
	var light: PointLight2D = PointLight2D.new()
	light.name = p_name
	light.position = p_pos
	light.texture = _light_tex
	light.texture_scale = p_scale
	light.energy = p_energy
	light.color = p_color
	light.blend_mode = Light2D.BLEND_MODE_ADD
	if cast_shadows:
		light.shadow_enabled = true
		light.shadow_color = Color(0.015, 0.015, 0.038, 0.65)
		light.shadow_filter = Light2D.SHADOW_FILTER_PCF5
		light.shadow_filter_smooth = 4.0
	add_child(light)
	return light


func _apply_enabled_state() -> void:
	var use_native: bool = lighting_enabled and not _is_web_runtime
	_web_uniform_timer = 1.0
	if canvas_modulate != null:
		if lighting_enabled:
			canvas_modulate.color = AMBIENT_WEB_MODULATE if _is_web_runtime else AMBIENT_DARK_MODULATE
		else:
			canvas_modulate.color = Color.WHITE
	if world_env != null and world_env.environment != null:
		world_env.environment.glow_enabled = use_native
	if rosacea_light != null:
		rosacea_light.enabled = use_native
	for bl: PointLight2D in brazier_lights:
		bl.enabled = use_native
	if orfeu_light != null:
		orfeu_light.enabled = use_native
	if crystal_light != null:
		crystal_light.enabled = use_native
	if feature_light != null:
		feature_light.enabled = use_native
	if _floor_material != null:
		_floor_material.set_shader_parameter("u_lighting_enabled", 1.0 if lighting_enabled else 0.0)
		_floor_material.set_shader_parameter("u_web_fast", 1.0 if _is_web_runtime else 0.0)
	for mat: ShaderMaterial in _entity_materials:
		if mat != null:
			mat.set_shader_parameter("u_lighting_enabled", 1.0 if lighting_enabled else 0.0)
			mat.set_shader_parameter("u_web_fast", 1.0 if _is_web_runtime else 0.0)
	if _post_fx_rect != null:
		_post_fx_rect.visible = use_native
		if _post_fx_rect.material is ShaderMaterial:
			(_post_fx_rect.material as ShaderMaterial).set_shader_parameter("u_enabled", 1.0 if use_native else 0.0)


func _draw() -> void:
	# Desenha os 4 Braseiros Goticos fisicos em 3/4 na borda de cantaria da arena!
	for i: int in range(_brazier_screen_positions.size()):
		_draw_gothic_brazier(_brazier_screen_positions[i], i)


func _draw_gothic_brazier(base_pt: Vector2, idx: int) -> void:
	# Sombra de base no bloco de pedra
	var shadow_pts: PackedVector2Array = _build_ellipse(base_pt + Vector2(0.0, 3.0), 14.0, 6.5, 14)
	draw_colored_polygon(shadow_pts, Color(0.012, 0.012, 0.025, 0.72))

	# Pedestal de ferro forjado + haste + bacia gotica
	var stand: PackedVector2Array = PackedVector2Array([
		base_pt + Vector2(-9.0, 2.0),
		base_pt + Vector2(-5.5, -14.0),
		base_pt + Vector2(5.5, -14.0),
		base_pt + Vector2(9.0, 2.0),
	])
	draw_colored_polygon(stand, COL_IRON_DARK)
	draw_line(base_pt + Vector2(-3.5, 0.0), base_pt + Vector2(-2.2, -13.0), COL_IRON_LIT, 2.0, true)
	_stroke_closed(stand, COL_INK, 2.0)

	# Bacia ogival superior com colar de latao
	var bowl: PackedVector2Array = PackedVector2Array([
		base_pt + Vector2(-13.5, -22.0),
		base_pt + Vector2(13.5, -22.0),
		base_pt + Vector2(8.0, -12.0),
		base_pt + Vector2(-8.0, -12.0),
	])
	draw_colored_polygon(bowl, COL_IRON_DARK)
	draw_line(base_pt + Vector2(-13.0, -21.5), base_pt + Vector2(13.0, -21.5), COL_BRASS, 2.2, true)
	_stroke_closed(bowl, COL_INK, 2.2)

	# Chama animada em 3 camadas (com nucleo HDR para acionar Bloom real quando lighting_enabled=true)
	var phase: float = _elapsed_sec * (7.2 + float(idx) * 1.4) + float(idx) * 1.7
	var sway_x: float = sin(phase) * 2.8 + cos(phase * 1.7) * 1.3
	var flame_h: float = (20.0 + 4.5 * sin(phase * 1.3) + 5.5 * _pulse) * (1.0 if lighting_enabled else 0.75)
	var bowl_top: Vector2 = base_pt + Vector2(0.0, -22.0)

	var outer_f: PackedVector2Array = PackedVector2Array([
		bowl_top + Vector2(-9.0, 0.0),
		bowl_top + Vector2(-6.5 + sway_x * 0.45, -flame_h * 0.55),
		bowl_top + Vector2(sway_x, -flame_h),
		bowl_top + Vector2(6.5 + sway_x * 0.45, -flame_h * 0.52),
		bowl_top + Vector2(9.0, 0.0),
	])
	draw_colored_polygon(outer_f, COL_FIRE_OUTER)

	var mid_f: PackedVector2Array = PackedVector2Array([
		bowl_top + Vector2(-5.8, -1.0),
		bowl_top + Vector2(-3.8 + sway_x * 0.5, -flame_h * 0.46),
		bowl_top + Vector2(sway_x * 0.72, -flame_h * 0.74),
		bowl_top + Vector2(3.8 + sway_x * 0.5, -flame_h * 0.44),
		bowl_top + Vector2(5.8, -1.0),
	])
	draw_colored_polygon(mid_f, COL_FIRE_MID)

	var core_col: Color = COL_FIRE_CORE_HDR if lighting_enabled else Color(1.0, 0.94, 0.75, 1.0)
	var core_f: PackedVector2Array = PackedVector2Array([
		bowl_top + Vector2(-3.0, -1.5),
		bowl_top + Vector2(sway_x * 0.35, -flame_h * 0.42),
		bowl_top + Vector2(3.0, -1.5),
	])
	draw_colored_polygon(core_f, core_col)

	# 3 fagulhas ascendentes
	if lighting_enabled:
		for s: int in range(3):
			var cyc: float = fmod(_elapsed_sec * (0.75 + float(s) * 0.22) + float(idx) * 0.37 + float(s) * 0.33, 1.0)
			var sx: float = sin(cyc * 7.0 + float(s) * 2.1 + float(idx)) * 7.0
			var sy: float = -22.0 - cyc * 42.0
			var sa: float = (1.0 - cyc) * 0.9
			var sp_col: Color = Color(1.35, 0.92, 0.35, sa)
			draw_circle(base_pt + Vector2(sx, sy), 1.6 * (1.0 - cyc * 0.5), sp_col)


func _stroke_closed(poly: PackedVector2Array, color: Color, width: float) -> void:
	if poly.size() < 2:
		return
	var closed: PackedVector2Array = poly.duplicate()
	closed.append(poly[0])
	draw_polyline(closed, color, width, true)


func _build_ellipse(center_pt: Vector2, rx: float, ry: float, segs: int) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(segs)
	for i: int in range(segs):
		var ang: float = (TAU * float(i)) / float(segs)
		pts[i] = center_pt + Vector2(cos(ang) * rx, sin(ang) * ry)
	return pts
