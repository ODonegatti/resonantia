class_name ArenaFloor
extends Node2D

## Piso circular de vitral gotico em perspectiva Hibrida Top-Down 3/4 (escala Y = 0.82).
## Renderiza o pedestal cilindrico de pedra, o mosaico procedural de vitral (arena_floor_vitral.gdshader)
## e o anel externo luminoso sincronizado ao RhythmClock.

const COLOR_STONE_SIDE: Color = Color(0.068, 0.070, 0.105, 0.98)
const COLOR_STONE_SHADOW: Color = Color(0.020, 0.020, 0.036, 0.88)
const COLOR_LEAD: Color = Color(0.071, 0.071, 0.102, 0.96)
const COLOR_BRASS: Color = Color(0.851, 0.643, 0.255, 0.72)

@export var arena_radius: float = ArenaGeometry.DEFAULT_RADIUS
@export var y_scale: float = ArenaGeometry.DEFAULT_Y_SCALE
@export var pedestal_depth_px: float = 24.0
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


func _ready() -> void:
	_ensure_floor_polygon()
	rebuild_geometry()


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
		_shadow_points[i] = Vector2(c * (arena_radius + 18.0), s * (arena_radius + 18.0) * y_scale) + Vector2(0.0, pedestal_depth_px + 10.0)
	_outer_points[count] = _outer_points[0]

	_floor_polygon.polygon = vertices
	_floor_polygon.uv = uvs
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

	queue_redraw()


func get_shader_material() -> ShaderMaterial:
	return _ensure_shader_material()


func get_floor_polygon() -> Polygon2D:
	return _floor_polygon


func _draw() -> void:
	if _outer_points.size() < 3:
		return

	# Sombra projetada da plataforma na nevoa abissal
	draw_colored_polygon(_shadow_points, COLOR_STONE_SHADOW)

	# Aura prismatica sutil abaixo da borda da arena
	var aura_color: Color = Color(
		_current_accent.r,
		_current_accent.g,
		_current_accent.b,
		0.08 + 0.13 * _current_pulse + 0.05 * _current_section_intensity
	)
	draw_colored_polygon(_pedestal_points, COLOR_STONE_SIDE)

	# Lateral esculpida do pedestal (faixa frontal de pedra em 3/4)
	var half_count: int = int(segments / 2)
	var skirt_pts: PackedVector2Array = PackedVector2Array()
	for i: int in range(0, half_count + 1):
		skirt_pts.append(_outer_points[i])
	for i: int in range(half_count, -1, -1):
		skirt_pts.append(_pedestal_points[i % segments])
	if skirt_pts.size() >= 4:
		draw_colored_polygon(skirt_pts, COLOR_STONE_SIDE)

	# Frisos verticais sutis de pedra no pedestal frontal
	for i: int in range(2, half_count, 3):
		var top_p: Vector2 = _outer_points[i]
		var bot_p: Vector2 = _pedestal_points[i]
		draw_line(top_p, bot_p, COLOR_LEAD, 2.0, true)

	# Borda inferior do pedestal em chumbo e brilho sutil da secao
	var bot_arc: PackedVector2Array = PackedVector2Array()
	for i: int in range(0, half_count + 1):
		bot_arc.append(_pedestal_points[i % segments])
	draw_polyline(bot_arc, COLOR_LEAD, 3.5, true)
	draw_polyline(bot_arc, aura_color, 5.0, true)

	# Contorno externo de chumbo + latao na borda do piso
	draw_polyline(_outer_points, COLOR_LEAD, 6.0, true)
	var rim_brass: Color = Color(COLOR_BRASS.r, COLOR_BRASS.g, COLOR_BRASS.b, 0.45 + 0.35 * _current_pulse)
	draw_polyline(_outer_points, rim_brass, 1.8, true)

	# Onda de choque externa sutil no tempo da batida
	if _current_pulse > 0.04:
		var expand: float = lerpf(4.0, 26.0, _current_beat_phase)
		var wave_pts: PackedVector2Array = PackedVector2Array()
		wave_pts.resize(segments + 1)
		for i: int in range(segments + 1):
			var angle: float = (TAU * float(i % segments)) / float(segments)
			wave_pts[i] = Vector2(
				cos(angle) * (arena_radius + expand),
				sin(angle) * (arena_radius + expand) * y_scale
			)
		var wave_alpha: float = (1.0 - _current_beat_phase) * _current_pulse * 0.48
		var wave_col: Color = Color(_current_accent.r, _current_accent.g, _current_accent.b, wave_alpha)
		draw_polyline(wave_pts, wave_col, 2.2, true)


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
