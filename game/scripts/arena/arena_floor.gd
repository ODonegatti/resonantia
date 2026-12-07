class_name ArenaFloor
extends Node2D

## Piso circular de vitral gotico em perspectiva Hibrida Top-Down 3/4 (escala Y = 0.82).
## Evolucao do Passe de Arte (Hades + Curse of the Dead Gods + Transistor):
## - Pedestal cilindrico espesso com blocos individuais de cantaria chanfrada e tinta preta dura
## - Nichos ogivais esculpidos na parede frontal do pedestal
## - 8 marcos cardeais de latao (bussola / mostrador musical) gravados na borda da arena
## - Shader arena_floor_vitral.gdshader com paineis individuais reativos sob o Orfeu.

const COLOR_INK: Color = Color(0.024, 0.024, 0.044, 0.99)
const COLOR_STONE_DARK: Color = Color(0.062, 0.066, 0.102, 0.99)
const COLOR_STONE_MID: Color = Color(0.105, 0.112, 0.165, 0.99)
const COLOR_STONE_LIT: Color = Color(0.165, 0.178, 0.252, 0.98)
const COLOR_STONE_SHADOW: Color = Color(0.012, 0.012, 0.026, 0.86)
const COLOR_BRASS: Color = Color(0.851, 0.643, 0.255, 0.92)
const COLOR_BRASS_HI: Color = Color(0.961, 0.824, 0.490, 0.95)
const COLOR_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)

@export var arena_radius: float = ArenaGeometry.DEFAULT_RADIUS
@export var y_scale: float = ArenaGeometry.DEFAULT_Y_SCALE
@export var pedestal_depth_px: float = 34.0
@export var segments: int = 64

var _floor_polygon: Polygon2D = null
var _shader_mat: ShaderMaterial = null
var _current_pulse: float = 0.0
var _current_beat_phase: float = 0.0
var _current_accent: Color = Color(0.659, 0.333, 0.969, 1.0)
var _current_section_intensity: float = 0.35
var _outer_points: PackedVector2Array = PackedVector2Array()
var _pedestal_points: PackedVector2Array = PackedVector2Array()
var _shadow_points: PackedVector2Array = PackedVector2Array()
var _last_drawn_pulse: float = -1.0
var _last_drawn_phase: float = -1.0
var _last_drawn_accent: Color = Color(0.0, 0.0, 0.0, 0.0)
var _last_static_accent: Color = Color(0.0, 0.0, 0.0, 0.0)
var _static_pedestal: Node2D = null
var _is_web_runtime: bool = false
var _web_wave_redraw_acc: float = 0.0
var _last_beat_time: float = -1.0
var _had_wave_last_frame: bool = false


class _StaticFloorPedestal extends Node2D:
	var owner_floor: ArenaFloor = null

	func _draw() -> void:
		if owner_floor != null:
			owner_floor._draw_static_pedestal_onto(self)


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")
	_ensure_static_pedestal()
	_ensure_floor_polygon()
	rebuild_geometry()


func _ensure_static_pedestal() -> void:
	if _static_pedestal != null:
		return
	var node: _StaticFloorPedestal = _StaticFloorPedestal.new()
	node.name = "StaticFloorPedestal"
	node.owner_floor = self
	node.z_index = 0
	add_child(node)
	move_child(node, 0)
	_static_pedestal = node


func rebuild_geometry() -> void:
	_ensure_floor_polygon()
	var count: int = maxi(24, segments)
	var vertices: PackedVector2Array = PackedVector2Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	vertices.resize(count)
	uvs.resize(count)

	_outer_points.resize(count + 1)
	_pedestal_points.resize(count)
	_shadow_points.resize(count)

	for i: int in range(count):
		var angle: float = (TAU * float(i)) / float(count)
		var c: float = cos(angle)
		var s: float = sin(angle)
		var pt: Vector2 = Vector2(c * arena_radius, s * arena_radius * y_scale)
		vertices[i] = pt
		uvs[i] = Vector2(0.5 + c * 0.5, 0.5 + s * 0.5)
		_outer_points[i] = pt
		_pedestal_points[i] = pt + Vector2(0.0, pedestal_depth_px)
		_shadow_points[i] = Vector2(c * (arena_radius + 26.0), s * (arena_radius + 26.0) * y_scale) + Vector2(0.0, pedestal_depth_px + 14.0)
	_outer_points[count] = _outer_points[0]

	_floor_polygon.polygon = vertices
	_floor_polygon.uv = uvs
	_last_drawn_pulse = -1.0
	_last_static_accent = Color(0.0, 0.0, 0.0, 0.0)
	_ensure_static_pedestal()
	if _static_pedestal != null:
		_static_pedestal.queue_redraw()
	queue_redraw()


func apply_beat_state(
	pulse: float,
	beat_phase: float,
	bass: float,
	mid: float,
	high: float,
	section_intensity: float,
	accent_color: Color,
	elapsed_sec: float,
	player_uv: Vector2 = Vector2(0.5, 0.5),
	player_glow: float = 0.55
) -> void:
	_current_pulse = clampf(pulse, 0.0, 1.5)
	_current_beat_phase = clampf(beat_phase, 0.0, 1.0)
	_current_section_intensity = clampf(section_intensity, 0.0, 1.0)
	_current_accent = accent_color

	var mat: ShaderMaterial = _ensure_shader_material()
	if mat != null:
		mat.set_shader_parameter("u_pulse", _current_pulse)
		mat.set_shader_parameter("u_beat_phase", _current_beat_phase)
		mat.set_shader_parameter("u_bass", clampf(bass, 0.0, 1.0))
		mat.set_shader_parameter("u_mid", clampf(mid, 0.0, 1.0))
		mat.set_shader_parameter("u_high", clampf(high, 0.0, 1.0))
		mat.set_shader_parameter("u_section_intensity", _current_section_intensity)
		mat.set_shader_parameter("u_time", elapsed_sec)
		mat.set_shader_parameter("u_accent_color", _current_accent)
		mat.set_shader_parameter("u_player_uv", player_uv)
		mat.set_shader_parameter("u_player_glow", clampf(player_glow, 0.0, 1.5))

	# A cantaria pesada (32 blocos + nichos + 8 marcos) fica cacheada em _StaticFloorPedestal
	# e so retriangula quando a cor de secao muda; aqui so redesenhamos a onda externa leve!
	var col_diff: bool = absf(_current_accent.r - _last_static_accent.r) + absf(_current_accent.g - _last_static_accent.g) + absf(_current_accent.b - _last_static_accent.b) > (0.08 if _is_web_runtime else 0.025)
	if col_diff or _last_drawn_pulse < 0.0:
		_last_static_accent = _current_accent
		if _static_pedestal != null:
			_static_pedestal.queue_redraw()

	var step_dt: float = absf(elapsed_sec - _last_beat_time) if _last_beat_time >= 0.0 else 0.05
	_last_beat_time = elapsed_sec
	var wave_active: bool = _current_pulse > 0.05
	if not wave_active and not _had_wave_last_frame:
		return

	if _is_web_runtime:
		_web_wave_redraw_acc += step_dt
		if wave_active and _had_wave_last_frame and _web_wave_redraw_acc < 0.040:
			return
		_web_wave_redraw_acc = 0.0
	else:
		var pulse_diff: bool = absf(_current_pulse - _last_drawn_pulse) > 0.035
		var phase_diff: bool = wave_active and (absf(_current_beat_phase - _last_drawn_phase) > 0.045)
		if wave_active and _had_wave_last_frame and not (pulse_diff or phase_diff or col_diff):
			return

	_last_drawn_pulse = _current_pulse
	_last_drawn_phase = _current_beat_phase
	_last_drawn_accent = _current_accent
	_had_wave_last_frame = wave_active
	queue_redraw()


func get_shader_material() -> ShaderMaterial:
	return _ensure_shader_material()


func get_floor_polygon() -> Polygon2D:
	return _floor_polygon


func get_cardinal_marker_count() -> int:
	return 8


func _draw() -> void:
	if _outer_points.size() < 3:
		return
	if _static_pedestal == null:
		_draw_static_pedestal_onto(self)

	# Onda externa cortante hard-edge no tempo da batida (unico elemento dinamico em _draw!)
	if _current_pulse > 0.05:
		var aa: bool = not _is_web_runtime
		var wave_segs: int = 36 if _is_web_runtime else segments
		var expand: float = lerpf(4.0, 22.0, _current_beat_phase)
		var wave_pts: PackedVector2Array = PackedVector2Array()
		wave_pts.resize(wave_segs + 1)
		for i: int in range(wave_segs + 1):
			var angle: float = (TAU * float(i % wave_segs)) / float(wave_segs)
			wave_pts[i] = Vector2(
				cos(angle) * (arena_radius + expand),
				sin(angle) * (arena_radius + expand) * y_scale
			)
		var wave_alpha: float = (1.0 - _current_beat_phase) * _current_pulse * 0.52
		var wave_col: Color = Color(_current_accent.r, _current_accent.g, _current_accent.b, wave_alpha)
		draw_polyline(wave_pts, wave_col, 2.0, aa)


func _draw_static_pedestal_onto(target: CanvasItem) -> void:
	if _outer_points.size() < 3:
		return
	var aa: bool = not _is_web_runtime

	# 1. Sombra abissal projetada pela plataforma suspensa
	target.draw_colored_polygon(_shadow_points, COLOR_STONE_SHADOW)

	# 2. Pedestal de cantaria esculpida 3/4 (parede frontal segmentada em blocos chanfrados)
	var half_count: int = int(segments / 2)
	var block_stride: int = 2
	for i: int in range(0, half_count, block_stride):
		var next_i: int = mini(i + block_stride, half_count)
		var tl: Vector2 = _outer_points[i]
		var tr: Vector2 = _outer_points[next_i]
		var br: Vector2 = _pedestal_points[next_i % segments]
		var bl: Vector2 = _pedestal_points[i % segments]

		# Iluminacao 3D dura ao longo do cilindro (frente mais iluminada, laterais em sombra)
		var norm_angle: float = float(i) / float(maxi(1, half_count))
		var front_lit: float = sin(norm_angle * PI)
		var block_col: Color = COLOR_STONE_DARK
		if front_lit > 0.72:
			block_col = COLOR_STONE_LIT if ((i / block_stride) % 2 == 0) else COLOR_STONE_MID
		elif front_lit > 0.32:
			block_col = COLOR_STONE_MID if ((i / block_stride) % 2 == 0) else COLOR_STONE_DARK

		var quad: PackedVector2Array = PackedVector2Array([tl, tr, br, bl])
		target.draw_colored_polygon(quad, block_col)

		# Faixa de sombra sob a cornija superior
		var cornice_shadow: PackedVector2Array = PackedVector2Array([
			tl, tr, tr + Vector2(0.0, 7.0), tl + Vector2(0.0, 7.0)
		])
		target.draw_colored_polygon(cornice_shadow, COLOR_INK)

		# Nicho ogival gotico esculpido a cada 2 blocos frontais
		if front_lit > 0.22 and ((i / block_stride) % 2 == 1):
			var mid_top: Vector2 = tl.lerp(tr, 0.5) + Vector2(0.0, 10.0)
			var mid_bot: Vector2 = bl.lerp(br, 0.5) + Vector2(0.0, -4.0)
			var niche_w: float = tl.distance_to(tr) * 0.28
			var niche: PackedVector2Array = PackedVector2Array([
				mid_top,
				mid_top + Vector2(niche_w, 6.0),
				mid_bot + Vector2(niche_w, 0.0),
				mid_bot + Vector2(-niche_w, 0.0),
				mid_top + Vector2(-niche_w, 6.0),
			])
			target.draw_colored_polygon(niche, COLOR_INK)
			# Micro-brilho da secao no fundo do nicho
			target.draw_line(
				mid_top + Vector2(0.0, 5.0),
				mid_bot + Vector2(0.0, -3.0),
				Color(_current_accent.r, _current_accent.g, _current_accent.b, 0.38),
				1.6,
				aa
			)

		# Junta dura de tinta preta entre blocos
		target.draw_line(tl, bl, COLOR_INK, 2.2, aa)
		target.draw_line(tr, br, COLOR_INK, 2.2, aa)

	# 3. Cornija inferior + friso de latao + aura contida sob o pedestal
	var bot_arc: PackedVector2Array = PackedVector2Array()
	for i: int in range(0, half_count + 1):
		bot_arc.append(_pedestal_points[i % segments])
	var aura_col: Color = Color(
		_current_accent.r,
		_current_accent.g,
		_current_accent.b,
		0.22 + 0.08 * _current_section_intensity
	)
	target.draw_polyline(bot_arc, aura_col, 7.0, aa)
	target.draw_polyline(bot_arc, COLOR_INK, 4.0, aa)
	target.draw_polyline(bot_arc, Color(COLOR_BRASS.r, COLOR_BRASS.g, COLOR_BRASS.b, 0.58), 1.5, aa)

	# 4. Contorno externo de tinta dura + filete de latao na borda do piso
	target.draw_polyline(_outer_points, COLOR_INK, 6.5, aa)
	var rim_brass: Color = Color(COLOR_BRASS_HI.r, COLOR_BRASS_HI.g, COLOR_BRASS_HI.b, 0.72)
	target.draw_polyline(_outer_points, rim_brass, 1.8, aa)

	# 5. 8 marcos cardeais de latao (mostrador musical / bussola de combate na borda da arena)
	for m: int in range(8):
		var ang: float = (TAU * float(m)) / 8.0
		var is_major: bool = (m % 2 == 0)
		var dir_v: Vector2 = Vector2(cos(ang), sin(ang) * y_scale)
		var tan_v: Vector2 = Vector2(-sin(ang), cos(ang) * y_scale).normalized()
		var center_m: Vector2 = dir_v * (arena_radius * 0.935)
		var len_m: float = 9.5 if is_major else 6.5
		var wid_m: float = 5.2 if is_major else 3.6
		var diamond: PackedVector2Array = PackedVector2Array([
			center_m + dir_v.normalized() * len_m,
			center_m + tan_v * wid_m,
			center_m - dir_v.normalized() * len_m,
			center_m - tan_v * wid_m,
		])
		target.draw_colored_polygon(diamond, COLOR_BRASS_HI if is_major else COLOR_BRASS)
		var closed_d: PackedVector2Array = diamond.duplicate()
		closed_d.append(diamond[0])
		target.draw_polyline(closed_d, COLOR_INK, 1.5, aa)
		if is_major:
			var dot_col: Color = COLOR_CYAN.lerp(_current_accent, 0.45)
			dot_col.a = 0.78
			target.draw_circle(center_m, 2.2, dot_col)


func _ensure_floor_polygon() -> void:
	if _floor_polygon != null:
		return
	var existing: Node = get_node_or_null("FloorPolygon")
	if existing is Polygon2D:
		_floor_polygon = existing as Polygon2D
	else:
		_floor_polygon = Polygon2D.new()
		_floor_polygon.name = "FloorPolygon"
		add_child(_floor_polygon)
	if _floor_polygon.texture == null:
		var img: Image = Image.create(1, 1, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		_floor_polygon.texture = ImageTexture.create_from_image(img)
	_ensure_shader_material()


func _ensure_shader_material() -> ShaderMaterial:
	if _floor_polygon == null:
		return null
	if _floor_polygon.material is ShaderMaterial:
		_shader_mat = _floor_polygon.material as ShaderMaterial
		return _shader_mat
	var shader_res: Resource = load("res://shaders/arena_floor_vitral.gdshader")
	if shader_res is Shader:
		var mat: ShaderMaterial = ShaderMaterial.new()
		mat.shader = shader_res as Shader
		_floor_polygon.material = mat
		_shader_mat = mat
		return mat
	return null
