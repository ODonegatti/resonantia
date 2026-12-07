class_name ShardVisualRig
extends Node2D

## Rig visual autoral do inimigo Melee SHARD (Rubi #F43F5E + Ambar #F59E0B + Chumbo #07070D).
## Referencias: Hyper Light Drifter (melee compacto agressivo), Hades (white flash + cone no chao),
## Hollow Knight (estocada limpa). Pronto para acoplamento direto na Sprint 6.

enum State {
	IDLE,
	TELEGRAPH,
	STRIKE,
	HURT,
}

const COL_INK: Color = Color(0.024, 0.024, 0.044, 1.0)
const COL_OBSIDIAN: Color = Color(0.085, 0.075, 0.125, 1.0)
const COL_RUBY_DARK: Color = Color(0.510, 0.085, 0.195, 1.0)
const COL_RUBY: Color = Color(0.957, 0.247, 0.369, 1.0)
const COL_AMBER: Color = Color(0.961, 0.620, 0.043, 1.0)
const COL_BRASS: Color = Color(0.851, 0.643, 0.255, 1.0)
const COL_WHITE: Color = Color(0.975, 0.992, 1.0, 1.0)
const COL_SHADOW: Color = Color(0.014, 0.014, 0.028, 0.68)

var state: State = State.IDLE
var aim_dir: Vector2 = Vector2(0.0, 1.0)
var y_scale: float = ArenaGeometry.DEFAULT_Y_SCALE
var telegraph_progress: float = 0.0
var telegraph_reach_px: float = 108.0

var _elapsed_sec: float = 0.0
var _beat_pulse: float = 0.0
var _hurt_flash: float = 0.0
var _strike_flash: float = 0.0
var _is_web_runtime: bool = false
var _web_redraw_acc: float = 0.0


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")


static func get_shatter_palette() -> Array[Color]:
	return [COL_RUBY, COL_AMBER, COL_RUBY_DARK, COL_OBSIDIAN, COL_WHITE]


func set_state(new_state: State, p_telegraph_progress: float = 0.0) -> void:
	state = new_state
	telegraph_progress = clampf(p_telegraph_progress, 0.0, 1.0)
	if new_state == State.HURT:
		_hurt_flash = 1.0
	elif new_state == State.STRIKE:
		_strike_flash = 1.0
	queue_redraw()


func pulse_on_beat(strength: float) -> void:
	_beat_pulse = maxf(_beat_pulse, clampf(strength, 0.25, 1.0))


func update_rig(p_aim_dir: Vector2, delta: float) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	_elapsed_sec += safe_delta
	if p_aim_dir.length_squared() > 0.001:
		aim_dir = p_aim_dir.normalized()
	_beat_pulse = maxf(0.0, _beat_pulse - safe_delta * 4.2)
	_hurt_flash = maxf(0.0, _hurt_flash - safe_delta * 6.0)
	_strike_flash = maxf(0.0, _strike_flash - safe_delta * 5.0)
	if state == State.TELEGRAPH:
		telegraph_progress = clampf(telegraph_progress + safe_delta * 1.6, 0.0, 1.0)
	if not _is_web_runtime or _hurt_flash > 0.05 or _strike_flash > 0.05 or state == State.TELEGRAPH:
		queue_redraw()
	else:
		_web_redraw_acc += safe_delta
		if _web_redraw_acc >= 0.032:
			_web_redraw_acc = 0.0
			queue_redraw()


func get_state_name() -> String:
	match state:
		State.TELEGRAPH:
			return "TELEGRAPH"
		State.STRIKE:
			return "STRIKE"
		State.HURT:
			return "HURT"
		_:
			return "IDLE"


func _draw() -> void:
	var screen_dir: Vector2 = Vector2(aim_dir.x, aim_dir.y * y_scale).normalized()
	if screen_dir.length_squared() < 0.001:
		screen_dir = Vector2(0.0, 1.0)
	var perp: Vector2 = Vector2(-screen_dir.y, screen_dir.x)

	# 1. Telegrafia no chao (1 batida antes do bote — cone hard-edge Rubi/Ambar)
	if state == State.TELEGRAPH:
		_draw_lunge_telegraph(screen_dir, perp)

	# 2. Sombra eliptica dura no piso
	var shadow_pts: PackedVector2Array = _build_ellipse(Vector2(0.0, 4.0), 18.0, 9.0, 12 if _is_web_runtime else 20)
	draw_colored_polygon(shadow_pts, COL_SHADOW)

	# 3. Postura dinamica por estado (recuo no TELEGRAPH, esticada no STRIKE, tremor no HURT)
	var bob: float = sin(_elapsed_sec * 5.2) * 3.5 - _beat_pulse * 3.0
	var lunge_offset: Vector2 = Vector2.ZERO
	var scale_x: float = 1.0
	var scale_y: float = 1.0
	if state == State.TELEGRAPH:
		lunge_offset = -screen_dir * (10.0 + 7.0 * telegraph_progress)
		scale_x = 0.88
		scale_y = 1.12
	elif state == State.STRIKE:
		lunge_offset = screen_dir * (16.0 * _strike_flash)
		scale_x = 1.24
		scale_y = 0.80
	elif state == State.HURT:
		lunge_offset = Vector2(sin(_elapsed_sec * 70.0) * 4.5, 0.0)

	var body_c: Vector2 = Vector2(0.0, -30.0 + bob) + lunge_offset
	var facing_x: float = -1.0 if aim_dir.x < -0.1 else 1.0
	var flash: float = maxf(_hurt_flash, (0.65 if (state == State.TELEGRAPH and telegraph_progress > 0.72) else 0.0))

	draw_set_transform(body_c, aim_dir.x * 0.22, Vector2(scale_x, scale_y))

	# 4. Aletas laterais serrilhadas em chumbo/obsidiana (espalham no TELEGRAPH)
	var wing_spread: float = 1.0 + (0.35 if state == State.TELEGRAPH else 0.0) + 0.14 * _beat_pulse
	for side: float in [-1.0, 1.0]:
		var fin: PackedVector2Array = PackedVector2Array([
			Vector2(side * 6.0, -10.0),
			Vector2(side * 22.0 * wing_spread, -18.0),
			Vector2(side * 16.0 * wing_spread, 4.0),
			Vector2(side * 7.0, 10.0),
		])
		var fin_col: Color = COL_OBSIDIAN.lerp(COL_AMBER, flash * 0.75)
		draw_colored_polygon(fin, fin_col)
		draw_line(fin[0], fin[1], COL_RUBY.lerp(COL_WHITE, flash), 1.8, true)
		_stroke_closed(fin, COL_INK, 2.2)

	# 5. Corpo principal em ponta de lanca gotica (3 planos duros de vitral Rubi/Ambar)
	var apex: Vector2 = Vector2(2.0 * facing_x, -30.0)
	var left_pt: Vector2 = Vector2(-13.0, -4.0)
	var right_pt: Vector2 = Vector2(13.0, -4.0)
	var tail_pt: Vector2 = Vector2(-1.5 * facing_x, 26.0)
	var spine_mid: Vector2 = Vector2(1.0 * facing_x, -4.0)

	var col_lit: Color = COL_RUBY.lerp(COL_WHITE, flash * 0.88)
	var col_dark: Color = COL_RUBY_DARK.lerp(COL_WHITE, flash * 0.80)
	var col_tip: Color = COL_AMBER.lerp(COL_WHITE, flash * 0.90)

	var f1: PackedVector2Array = PackedVector2Array([apex, left_pt, spine_mid])
	var f2: PackedVector2Array = PackedVector2Array([apex, spine_mid, right_pt])
	var f3: PackedVector2Array = PackedVector2Array([left_pt, tail_pt, spine_mid])
	var f4: PackedVector2Array = PackedVector2Array([spine_mid, tail_pt, right_pt])

	draw_colored_polygon(f1, col_dark)
	draw_colored_polygon(f2, col_lit)
	draw_colored_polygon(f3, COL_OBSIDIAN.lerp(COL_WHITE, flash * 0.75))
	draw_colored_polygon(f4, col_tip)

	_stroke_closed(f1, COL_INK, 1.8)
	_stroke_closed(f2, COL_INK, 1.8)
	_stroke_closed(f3, COL_INK, 1.8)
	_stroke_closed(f4, COL_INK, 1.8)

	# Contorno externo de nanquim grosso + filete de latao na coroa
	var outer: PackedVector2Array = PackedVector2Array([apex, right_pt, tail_pt, left_pt])
	_stroke_closed(outer, COL_INK, 2.8)
	draw_polyline(PackedVector2Array([left_pt + Vector2(3.0, -7.0), apex, right_pt + Vector2(-3.0, -7.0)]), COL_BRASS, 1.6, true)

	# 6. Fenda ocular agressiva em Ambar/Branco (pisca forte no TELEGRAPH)
	var eye_c: Vector2 = Vector2(2.0 * facing_x, -9.0)
	var eye_w: float = 5.5 + (2.5 if state == State.TELEGRAPH else 0.0)
	var eye_poly: PackedVector2Array = PackedVector2Array([
		eye_c + Vector2(-eye_w, -2.5),
		eye_c + Vector2(eye_w, 0.5),
		eye_c + Vector2(0.0, 4.2),
	])
	draw_colored_polygon(eye_poly, COL_INK)
	draw_line(eye_c + Vector2(-eye_w * 0.65, -1.0), eye_c + Vector2(eye_w * 0.75, 0.5), COL_WHITE if flash > 0.3 else COL_AMBER, 2.4, true)

	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# 7. Ponta de estocada cortante no STRIKE
	if state == State.STRIKE and _strike_flash > 0.05:
		var tip_s: Vector2 = body_c + screen_dir * 48.0
		var base_s: Vector2 = body_c + screen_dir * 10.0
		var spike: PackedVector2Array = PackedVector2Array([
			base_s + perp * 11.0,
			tip_s,
			base_s - perp * 11.0,
		])
		draw_colored_polygon(spike, Color(COL_RUBY.r, COL_RUBY.g, COL_RUBY.b, 0.85 * _strike_flash))
		draw_line(base_s, tip_s, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, 0.95 * _strike_flash), 3.0, true)
		_stroke_closed(spike, Color(COL_INK.r, COL_INK.g, COL_INK.b, 0.85 * _strike_flash), 1.8)


func _draw_lunge_telegraph(screen_dir: Vector2, perp: Vector2) -> void:
	var reach: float = telegraph_reach_px * lerpf(0.55, 1.0, telegraph_progress)
	var tip: Vector2 = screen_dir * reach
	var half_w: float = 17.0
	var lane: PackedVector2Array = PackedVector2Array([
		perp * (half_w * 0.6),
		tip + perp * (half_w * 0.25),
		tip + screen_dir * 14.0,
		tip - perp * (half_w * 0.25),
		-perp * (half_w * 0.6),
	])
	var col: Color = COL_AMBER.lerp(COL_RUBY, telegraph_progress)
	draw_colored_polygon(lane, Color(col.r, col.g, col.b, 0.20 + 0.26 * telegraph_progress))
	_stroke_closed(lane, Color(COL_INK.r, COL_INK.g, COL_INK.b, 0.85), 3.4)
	_stroke_closed(lane, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, 0.65 + 0.35 * telegraph_progress), 1.6)


func _stroke_closed(poly: PackedVector2Array, color: Color, width: float) -> void:
	if poly.size() < 2:
		return
	var closed: PackedVector2Array = poly.duplicate()
	closed.append(poly[0])
	draw_polyline(closed, color, width, not _is_web_runtime)


func _build_ellipse(center_pt: Vector2, rx: float, ry: float, segs: int) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(segs)
	for i: int in range(segs):
		var ang: float = (TAU * float(i)) / float(segs)
		pts[i] = center_pt + Vector2(cos(ang) * rx, sin(ang) * ry)
	return pts
