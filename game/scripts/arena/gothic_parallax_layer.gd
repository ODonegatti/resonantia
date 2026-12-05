class_name GothicParallaxLayer
extends Node2D

## Silhuetas procedurais de arcos ogivais goticos, traceria e poeira luminosa atmosferica
## com deslocamento suave em paralaxe acoplado a posicao normalizada do jogador.

const COLOR_SILHOUETTE: Color = Color(0.035, 0.035, 0.055, 0.96)
const COLOR_LEAD: Color = Color(0.071, 0.071, 0.102, 0.95)
const COLOR_BRASS: Color = Color(0.851, 0.643, 0.255, 0.34)
const COLOR_BRASS_FAINT: Color = Color(0.851, 0.643, 0.255, 0.15)

@export var max_parallax_px: Vector2 = Vector2(22.0, 9.0)
@export var smoothing_speed: float = 6.5

var _target_focus_norm: Vector2 = Vector2.ZERO
var _current_offset: Vector2 = Vector2.ZERO
var _pulse: float = 0.0
var _high_energy: float = 0.25
var _accent_color: Color = Color(0.659, 0.333, 0.969, 1.0)
var _elapsed_sec: float = 0.0


func set_focus_norm(norm_pos: Vector2) -> void:
	_target_focus_norm = Vector2(clampf(norm_pos.x, -1.0, 1.0), clampf(norm_pos.y, -1.0, 1.0))


func apply_atmosphere(
	pulse: float,
	high_energy: float,
	accent_color: Color,
	elapsed_sec: float,
	delta: float
) -> void:
	_pulse = clampf(pulse, 0.0, 1.5)
	_high_energy = clampf(high_energy, 0.0, 1.0)
	_accent_color = accent_color
	_elapsed_sec = elapsed_sec

	var desired_offset: Vector2 = Vector2(
		-_target_focus_norm.x * max_parallax_px.x,
		-_target_focus_norm.y * max_parallax_px.y
	)
	var t: float = clampf(smoothing_speed * maxf(delta, 0.0), 0.0, 1.0)
	if t <= 0.0:
		_current_offset = desired_offset
	else:
		_current_offset = _current_offset.lerp(desired_offset, t)
	queue_redraw()


func get_current_parallax_offset() -> Vector2:
	return _current_offset


func _draw() -> void:
	# Silhuetas de arcos goticos laterais em primeiro plano (paralaxe completa)
	_draw_gothic_arch_side(true, _current_offset)
	_draw_gothic_arch_side(false, _current_offset)

	# Motes atmosfericos de poeira prismatica flutuando na nave da catedral (meia paralaxe)
	var mote_shift: Vector2 = _current_offset * 0.45
	for i: int in range(22):
		var seed_f: float = float(i) * 1.6180339
		var base_x: float = fmod(120.0 + float(i) * 53.7, 1040.0) + 120.0
		var drift_x: float = sin(_elapsed_sec * (0.45 + fmod(seed_f, 0.35)) + seed_f * 5.0) * 16.0
		var y_cycle: float = fmod((_elapsed_sec * (14.0 + float(i % 5) * 4.5)) + float(i) * 41.0, 680.0)
		var pos: Vector2 = Vector2(base_x + drift_x, 700.0 - y_cycle) + mote_shift
		var twinkle: float = 0.35 + 0.65 * (0.5 + 0.5 * sin(_elapsed_sec * 2.8 + seed_f * 7.0))
		var alpha: float = (0.12 + 0.24 * _high_energy + 0.22 * _pulse) * twinkle
		var col: Color = _accent_color.lerp(Color(0.0, 0.898, 1.0, 1.0), float(i % 3) * 0.35)
		col.a = clampf(alpha, 0.0, 0.72)
		var radius: float = 1.4 + float(i % 3) * 0.7 + 0.5 * _pulse
		draw_circle(pos, radius, col)


func _draw_gothic_arch_side(is_left: bool, offset: Vector2) -> void:
	var pillar_x: float = (128.0 if is_left else 1152.0) + offset.x
	var edge_x: float = (-32.0 if is_left else 1312.0) + offset.x
	var dir: float = 1.0 if is_left else -1.0
	var oy: float = offset.y

	# Recuo lateral sombrio
	var alcove_left: float = minf(edge_x, pillar_x)
	var alcove_width: float = absf(pillar_x - edge_x)
	draw_rect(Rect2(alcove_left, -30.0 + oy, alcove_width, 780.0), COLOR_SILHOUETTE, true)

	# Gradeado gotico fino dentro da janela lateral
	for idx: int in range(1, 5):
		var bar_x: float = lerpf(edge_x, pillar_x, float(idx) / 5.0)
		draw_line(Vector2(bar_x, 120.0 + oy), Vector2(bar_x, 750.0 + oy), COLOR_LEAD, 3.0)
		draw_line(Vector2(bar_x, 120.0 + oy), Vector2(bar_x, 750.0 + oy), COLOR_BRASS_FAINT, 1.0)

	# Travessa horizontal + pequena roseta gotica vazada na grade lateral
	var rose_x: float = lerpf(edge_x, pillar_x, 0.55)
	var rose_y: float = 255.0 + oy
	draw_line(Vector2(edge_x, 320.0 + oy), Vector2(pillar_x, 320.0 + oy), COLOR_LEAD, 6.0)
	draw_line(Vector2(edge_x, 320.0 + oy), Vector2(pillar_x, 320.0 + oy), COLOR_BRASS_FAINT, 1.2)
	draw_arc(Vector2(rose_x, rose_y), 24.0, 0.0, TAU, 24, COLOR_LEAD, 4.5, true)
	draw_arc(Vector2(rose_x, rose_y), 24.0, 0.0, TAU, 24, COLOR_BRASS, 1.1, true)
	draw_arc(Vector2(rose_x, rose_y), 11.0, 0.0, TAU, 16, COLOR_BRASS_FAINT, 1.0, true)

	# Arco ogival superior conectando o pilar ao topo da nave
	var arch_points: PackedVector2Array = PackedVector2Array()
	var steps: int = 18
	for i: int in range(steps + 1):
		var t: float = float(i) / float(steps)
		var x: float = pillar_x + dir * (t * 210.0)
		var y: float = (225.0 * pow(1.0 - t, 1.85)) - 12.0 + oy
		arch_points.append(Vector2(x, y))
	draw_polyline(arch_points, COLOR_SILHOUETTE, 22.0, true)
	draw_polyline(arch_points, COLOR_LEAD, 12.0, true)
	var brass_rim: Color = Color(COLOR_BRASS.r, COLOR_BRASS.g, COLOR_BRASS.b, 0.25 + 0.22 * _pulse)
	draw_polyline(arch_points, brass_rim, 1.5, true)

	# Pilar principal com capitel, nervuras e pedestal
	draw_rect(Rect2(pillar_x - 24.0, -30.0 + oy, 48.0, 780.0), COLOR_SILHOUETTE, true)
	draw_rect(Rect2(pillar_x - 34.0, 178.0 + oy, 68.0, 18.0), COLOR_LEAD, true)
	draw_rect(Rect2(pillar_x - 36.0, 668.0 + oy, 72.0, 64.0), COLOR_LEAD, true)
	draw_line(Vector2(pillar_x - 24.0, -30.0 + oy), Vector2(pillar_x - 24.0, 750.0 + oy), COLOR_BRASS, 1.1)
	draw_line(Vector2(pillar_x + 24.0, -30.0 + oy), Vector2(pillar_x + 24.0, 750.0 + oy), COLOR_BRASS, 1.1)
	draw_line(Vector2(pillar_x, 196.0 + oy), Vector2(pillar_x, 668.0 + oy), COLOR_BRASS_FAINT, 1.0)
	draw_rect(Rect2(pillar_x - 34.0, 178.0 + oy, 68.0, 18.0), COLOR_BRASS, false, 1.1)
	draw_rect(Rect2(pillar_x - 36.0, 668.0 + oy, 72.0, 64.0), COLOR_BRASS, false, 1.1)
