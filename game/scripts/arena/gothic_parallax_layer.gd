class_name GothicParallaxLayer
extends Node2D

## Primeiro plano em paralaxe (1.0x): arcos ogivais goticos com traceria trilobada,
## grades de ferro forjado com pontas de lanca, correntes suspensas balancando na batida
## e motes prismaticos em losangos afiados.
## Inspiracao: Hollow Knight (City of Tears) + Blasphemous (Mother of Mothers).

const COLOR_SILHOUETTE: Color = Color(0.022, 0.022, 0.038, 0.98)
const COLOR_LEAD: Color = Color(0.056, 0.058, 0.090, 0.97)
const COLOR_IRON_HI: Color = Color(0.115, 0.122, 0.180, 0.95)
const COLOR_BRASS: Color = Color(0.851, 0.643, 0.255, 0.20)
const COLOR_BRASS_FAINT: Color = Color(0.851, 0.643, 0.255, 0.09)

@export var max_parallax_px: Vector2 = Vector2(24.0, 10.0)
@export var smoothing_speed: float = 6.5

var _target_focus_norm: Vector2 = Vector2.ZERO
var _current_offset: Vector2 = Vector2.ZERO
var _pulse: float = 0.0
var _high_energy: float = 0.25
var _accent_color: Color = Color(0.659, 0.333, 0.969, 1.0)
var _elapsed_sec: float = 0.0
var _is_web_runtime: bool = false
var _redraw_acc: float = 0.0
var _static_arches: Node2D = null


class _StaticGothicArches extends Node2D:
	var owner_layer: GothicParallaxLayer = null

	func _draw() -> void:
		if owner_layer != null:
			owner_layer._draw_static_arches_onto(self)


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")
	_ensure_static_arches()


func _ensure_static_arches() -> void:
	if _static_arches != null:
		return
	var frame: _StaticGothicArches = _StaticGothicArches.new()
	frame.name = "StaticGothicArches"
	frame.owner_layer = self
	add_child(frame)
	_static_arches = frame
	_static_arches.queue_redraw()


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

	if _static_arches != null:
		_static_arches.position = _current_offset

	if not _is_web_runtime:
		queue_redraw()
	else:
		_redraw_acc += maxf(delta, 0.0)
		if _redraw_acc >= 0.042 or delta <= 0.0:
			_redraw_acc = 0.0
			queue_redraw()


func get_current_parallax_offset() -> Vector2:
	return _current_offset


func _draw() -> void:
	# 1. Correntes suspensas sutis nos cantos superiores (Blasphemous)
	_draw_hanging_chain(Vector2(228.0, -10.0) + _current_offset * 0.72, 175.0, 0.0)
	_draw_hanging_chain(Vector2(1052.0, -10.0) + _current_offset * 0.72, 165.0, 1.8)

	# 2. Silhuetas de arcos goticos agora ficam cacheadas em _StaticGothicArches (desenhadas 1 unica vez!)
	if _static_arches == null:
		_draw_gothic_arch_side(self, true, _current_offset)
		_draw_gothic_arch_side(self, false, _current_offset)

	# 3. Motes atmosfericos em losangos prismáticos nítidos (10 na Web, 20 no Desktop)
	var mote_shift: Vector2 = _current_offset * 0.48
	var mote_count: int = 10 if _is_web_runtime else 20
	for i: int in range(mote_count):
		var seed_f: float = float(i) * 1.6180339
		var base_x: float = fmod(145.0 + float(i) * 51.3, 990.0) + 145.0
		var drift_x: float = sin(_elapsed_sec * (0.42 + fmod(seed_f, 0.35)) + seed_f * 5.0) * 14.0
		var y_cycle: float = fmod((_elapsed_sec * (13.0 + float(i % 5) * 4.2)) + float(i) * 43.0, 660.0)
		var pos: Vector2 = Vector2(base_x + drift_x, 690.0 - y_cycle) + mote_shift
		var twinkle: float = 0.35 + 0.65 * (0.5 + 0.5 * sin(_elapsed_sec * 3.1 + seed_f * 7.0))
		var alpha: float = (0.14 + 0.24 * _high_energy + 0.24 * _pulse) * twinkle
		var col: Color = _accent_color.lerp(Color(0.0, 0.898, 1.0, 1.0), float(i % 3) * 0.35)
		col.a = clampf(alpha, 0.0, 0.76)
		var sz: float = 2.0 + float(i % 3) * 0.9 + 0.5 * _pulse
		var diamond: PackedVector2Array = PackedVector2Array([
			pos + Vector2(0.0, -sz * 1.35),
			pos + Vector2(sz * 0.75, 0.0),
			pos + Vector2(0.0, sz * 1.35),
			pos + Vector2(-sz * 0.75, 0.0),
		])
		draw_colored_polygon(diamond, col)


func _draw_hanging_chain(anchor: Vector2, total_len: float, phase_offset: float) -> void:
	var sway_ang: float = sin(_elapsed_sec * 1.35 + phase_offset) * (0.045 + 0.025 * _pulse)
	var links: int = 11
	var seg_len: float = total_len / float(links)
	var prev: Vector2 = anchor
	for k: int in range(1, links + 1):
		var frac: float = float(k) / float(links)
		var x: float = anchor.x + sin(sway_ang) * (total_len * frac * frac)
		var y: float = anchor.y + cos(sway_ang) * (seg_len * float(k))
		var curr: Vector2 = Vector2(x, y)
		var w: float = 3.2 if (k % 2 == 0) else 1.8
		draw_line(prev, curr, COLOR_SILHOUETTE, w + 1.4, true)
		draw_line(prev, curr, COLOR_IRON_HI, w * 0.65, true)
		prev = curr

	# Pequeno pingente/turibulo gotico na ponta da corrente
	var pendant: PackedVector2Array = PackedVector2Array([
		prev + Vector2(0.0, -3.0),
		prev + Vector2(6.5, 6.0),
		prev + Vector2(0.0, 16.0),
		prev + Vector2(-6.5, 6.0),
	])
	draw_colored_polygon(pendant, COLOR_SILHOUETTE)
	var closed_p: PackedVector2Array = pendant.duplicate()
	closed_p.append(pendant[0])
	draw_polyline(closed_p, COLOR_BRASS, 1.1, true)
	draw_circle(prev + Vector2(0.0, 6.0), 2.0, Color(_accent_color.r, _accent_color.g, _accent_color.b, 0.45 + 0.45 * _pulse))


func _draw_static_arches_onto(target: CanvasItem) -> void:
	_draw_gothic_arch_side(target, true, Vector2.ZERO)
	_draw_gothic_arch_side(target, false, Vector2.ZERO)


func _draw_gothic_arch_side(target: CanvasItem, is_left: bool, offset: Vector2) -> void:
	var pillar_x: float = (122.0 if is_left else 1158.0) + offset.x
	var edge_x: float = (-38.0 if is_left else 1318.0) + offset.x
	var dir: float = 1.0 if is_left else -1.0
	var oy: float = offset.y

	# Recuo lateral sombrio
	var alcove_left: float = minf(edge_x, pillar_x)
	var alcove_width: float = absf(pillar_x - edge_x)
	target.draw_rect(Rect2(alcove_left, -36.0 + oy, alcove_width, 792.0), COLOR_SILHOUETTE, true)

	# Gradeado de ferro forjado com pontas de lanca goticas
	for idx: int in range(1, 5):
		var bar_x: float = lerpf(edge_x, pillar_x, float(idx) / 5.0)
		target.draw_line(Vector2(bar_x, 128.0 + oy), Vector2(bar_x, 756.0 + oy), COLOR_LEAD, 3.4)
		target.draw_line(Vector2(bar_x, 128.0 + oy), Vector2(bar_x, 756.0 + oy), COLOR_BRASS_FAINT, 1.0)
		# Ponta de lanca na travessa intermediaria (y=360)
		var spear: PackedVector2Array = PackedVector2Array([
			Vector2(bar_x, 344.0 + oy),
			Vector2(bar_x + 4.5, 358.0 + oy),
			Vector2(bar_x, 366.0 + oy),
			Vector2(bar_x - 4.5, 358.0 + oy),
		])
		target.draw_colored_polygon(spear, COLOR_LEAD)
		target.draw_polyline(PackedVector2Array([spear[0], spear[1], spear[2], spear[3], spear[0]]), COLOR_BRASS_FAINT, 1.0, true)

	# Dupla travessa + traceria gotica trilobada (trevo de 3 oculos) dentro da grade lateral
	var rose_x: float = lerpf(edge_x, pillar_x, 0.54)
	var rose_y: float = 248.0 + oy
	target.draw_line(Vector2(edge_x, 360.0 + oy), Vector2(pillar_x, 360.0 + oy), COLOR_LEAD, 7.0)
	target.draw_line(Vector2(edge_x, 360.0 + oy), Vector2(pillar_x, 360.0 + oy), COLOR_BRASS, 1.1)
	target.draw_arc(Vector2(rose_x, rose_y), 27.0, 0.0, TAU, 24, COLOR_LEAD, 5.0, true)
	target.draw_arc(Vector2(rose_x, rose_y), 27.0, 0.0, TAU, 24, COLOR_BRASS, 1.2, true)
	for lobe: int in range(3):
		var lang: float = (TAU * float(lobe) / 3.0) - (PI * 0.5)
		var lpos: Vector2 = Vector2(rose_x, rose_y) + Vector2(cos(lang) * 11.5, sin(lang) * 11.5)
		target.draw_arc(lpos, 9.5, 0.0, TAU, 16, COLOR_LEAD, 3.0, true)
		target.draw_arc(lpos, 9.5, 0.0, TAU, 16, COLOR_BRASS_FAINT, 1.0, true)

	# Grande arco ogival superior com intradorso duplo e filete de latao
	var arch_points: PackedVector2Array = PackedVector2Array()
	var inner_arch: PackedVector2Array = PackedVector2Array()
	var steps: int = 20
	for i: int in range(steps + 1):
		var t: float = float(i) / float(steps)
		var x: float = pillar_x + dir * (t * 235.0)
		var y: float = (242.0 * pow(1.0 - t, 1.82)) - 16.0 + oy
		arch_points.append(Vector2(x, y))
		inner_arch.append(Vector2(x + dir * 10.0, y + 18.0))
	target.draw_polyline(arch_points, COLOR_SILHOUETTE, 26.0, true)
	target.draw_polyline(arch_points, COLOR_LEAD, 14.0, true)
	target.draw_polyline(inner_arch, COLOR_SILHOUETTE, 8.0, true)
	var brass_rim: Color = Color(COLOR_BRASS.r, COLOR_BRASS.g, COLOR_BRASS.b, 0.34)
	target.draw_polyline(arch_points, brass_rim, 1.5, true)
	target.draw_polyline(inner_arch, COLOR_BRASS_FAINT, 1.0, true)

	# Pilar chanfrado com nervuras, capitel esculpido e pedestal
	target.draw_rect(Rect2(pillar_x - 26.0, -36.0 + oy, 52.0, 792.0), COLOR_SILHOUETTE, true)
	target.draw_rect(Rect2(pillar_x - 16.0, -36.0 + oy, 14.0, 792.0), COLOR_LEAD, true)
	target.draw_rect(Rect2(pillar_x - 36.0, 174.0 + oy, 72.0, 20.0), COLOR_LEAD, true)
	target.draw_rect(Rect2(pillar_x - 32.0, 194.0 + oy, 64.0, 10.0), COLOR_SILHOUETTE, true)
	target.draw_rect(Rect2(pillar_x - 38.0, 664.0 + oy, 76.0, 68.0), COLOR_LEAD, true)

	target.draw_line(Vector2(pillar_x - 26.0, -36.0 + oy), Vector2(pillar_x - 26.0, 756.0 + oy), COLOR_BRASS, 1.2)
	target.draw_line(Vector2(pillar_x + 26.0, -36.0 + oy), Vector2(pillar_x + 26.0, 756.0 + oy), COLOR_BRASS, 1.2)
	target.draw_line(Vector2(pillar_x, 204.0 + oy), Vector2(pillar_x, 664.0 + oy), COLOR_BRASS_FAINT, 1.0)
	target.draw_rect(Rect2(pillar_x - 36.0, 174.0 + oy, 72.0, 20.0), COLOR_BRASS, false, 1.2)
	target.draw_rect(Rect2(pillar_x - 38.0, 664.0 + oy, 76.0, 68.0), COLOR_BRASS, false, 1.2)
