class_name VitralPolygon
extends Polygon2D

## Poligono procedural de vitral gotico (rosacea de 16 lados) sincronizado ao RhythmClock.

@export var sides: int = 16
@export var base_radius: float = 205.0
@export var max_pulse_scale_delta: float = 0.14
@export var rotation_speed_rad: float = 0.16
@export var vitral_opacity: float = 1.0
@export var show_outer_shockwave: bool = true
@export var equalizer_mode: bool = false

var _current_pulse: float = 0.0
var _current_beat_phase: float = 0.0
var _current_accent: Color = Color(0.659, 0.333, 0.969, 1.0)
var _shockwave_strength: float = 0.0
var _is_web_runtime: bool = false
var _last_redraw_time: float = -1.0


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")
	if texture == null:
		var img: Image = Image.create(1, 1, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		texture = ImageTexture.create_from_image(img)
	rebuild_geometry()
	_ensure_shader_material()


func rebuild_geometry() -> void:
	var vertex_count: int = maxi(6, sides)
	var vertices: PackedVector2Array = PackedVector2Array()
	var uvs: PackedVector2Array = PackedVector2Array()
	vertices.resize(vertex_count)
	uvs.resize(vertex_count)

	for i: int in range(vertex_count):
		var angle: float = (TAU * float(i) / float(vertex_count)) - (PI * 0.5)
		var dir: Vector2 = Vector2(cos(angle), sin(angle))
		vertices[i] = dir * base_radius
		uvs[i] = Vector2(0.5, 0.5) + dir * 0.5

	polygon = vertices
	uv = uvs
	queue_redraw()


func apply_beat_state(
	pulse: float,
	beat_phase: float,
	bass: float,
	mid: float,
	high: float,
	accent_color: Color,
	elapsed_sec: float
) -> void:
	_current_pulse = clampf(pulse, 0.0, 1.5)
	_current_beat_phase = clampf(beat_phase, 0.0, 1.0)
	_current_accent = accent_color
	_shockwave_strength = clampf(_current_pulse * 0.85, 0.0, 1.0)

	var scale_factor: float = 1.0 + (_current_pulse * max_pulse_scale_delta)
	scale = Vector2(scale_factor, scale_factor)
	rotation = elapsed_sec * rotation_speed_rad

	var shader_mat: ShaderMaterial = _ensure_shader_material()
	if shader_mat != null:
		shader_mat.set_shader_parameter("u_pulse", _current_pulse)
		shader_mat.set_shader_parameter("u_beat_phase", _current_beat_phase)
		shader_mat.set_shader_parameter("u_bass", clampf(bass, 0.0, 1.0))
		shader_mat.set_shader_parameter("u_mid", clampf(mid, 0.0, 1.0))
		shader_mat.set_shader_parameter("u_high", clampf(high, 0.0, 1.0))
		shader_mat.set_shader_parameter("u_accent_color", _current_accent)
		shader_mat.set_shader_parameter("u_time", elapsed_sec)
		shader_mat.set_shader_parameter("u_opacity", clampf(vitral_opacity, 0.0, 1.0))
		shader_mat.set_shader_parameter("u_equalizer_mode", 1.0 if equalizer_mode else 0.0)

	if not _is_web_runtime:
		queue_redraw()
	elif _last_redraw_time < 0.0 or absf(elapsed_sec - _last_redraw_time) >= 0.033:
		_last_redraw_time = elapsed_sec
		queue_redraw()


func get_current_pulse() -> float:
	return _current_pulse


func get_shader_pulse_uniform() -> float:
	if material is ShaderMaterial:
		var shader_mat: ShaderMaterial = material as ShaderMaterial
		var raw_val: Variant = shader_mat.get_shader_parameter("u_pulse")
		if raw_val is float or raw_val is int:
			return float(raw_val)
	return 0.0


func _draw() -> void:
	# Moldura externa de latao/chumbo e onda de choque ritmica ao redor da rosacea
	var arc_segs: int = 32 if _is_web_runtime else 64
	var rim_color: Color = Color(0.851, 0.643, 0.255, (0.55 + 0.35 * _current_pulse) * vitral_opacity)
	draw_arc(Vector2.ZERO, base_radius + 6.0, 0.0, TAU, arc_segs, rim_color, 2.5, not _is_web_runtime)

	var outer_lead: Color = Color(0.071, 0.071, 0.102, 0.9 * vitral_opacity)
	draw_arc(Vector2.ZERO, base_radius + 12.0, 0.0, TAU, arc_segs, outer_lead, 4.0, not _is_web_runtime)

	if show_outer_shockwave and _shockwave_strength > 0.02:
		var wave_radius: float = base_radius + lerpf(8.0, 72.0, _current_beat_phase)
		var wave_alpha: float = (1.0 - _current_beat_phase) * _shockwave_strength * 0.7 * vitral_opacity
		var wave_color: Color = Color(_current_accent.r, _current_accent.g, _current_accent.b, wave_alpha)
		draw_arc(Vector2.ZERO, wave_radius, 0.0, TAU, arc_segs, wave_color, 2.0 + 2.5 * _current_pulse, not _is_web_runtime)


func _ensure_shader_material() -> ShaderMaterial:
	if material is ShaderMaterial:
		return material as ShaderMaterial
	var shader_res: Resource = load("res://shaders/stained_glass_vitral.gdshader")
	if shader_res is Shader:
		var shader_mat: ShaderMaterial = ShaderMaterial.new()
		shader_mat.shader = shader_res as Shader
		material = shader_mat
		return shader_mat
	return null
