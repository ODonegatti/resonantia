class_name PrismaVisualRig
extends Node2D

## Rig visual autoral do inimigo Ranged PRISMA (Esmeralda #10B981 + Latao #D9A441 + Chumbo #07070D).
## Referencias: Transistor (The Process — geometria suspensa que abre o nucleo), Hades (Brimstone),
## Hyper Light Drifter (linha laser de mira antes do disparo nos onsets).

enum State {
	IDLE,
	CHARGE_ONSET,
	FIRE,
	HURT,
}

const COL_INK: Color = Color(0.024, 0.024, 0.044, 1.0)
const COL_EMERALD_DARK: Color = Color(0.045, 0.335, 0.245, 1.0)
const COL_EMERALD: Color = Color(0.063, 0.725, 0.506, 1.0)
const COL_EMERALD_BRIGHT: Color = Color(0.204, 0.827, 0.600, 1.0)
const COL_BRASS: Color = Color(0.851, 0.643, 0.255, 1.0)
const COL_BRASS_HI: Color = Color(0.961, 0.824, 0.490, 1.0)
const COL_WHITE: Color = Color(0.955, 1.0, 0.985, 1.0)
const COL_SHADOW: Color = Color(0.014, 0.014, 0.028, 0.65)

var state: State = State.IDLE
var aim_dir: Vector2 = Vector2(-1.0, 0.5).normalized()
var y_scale: float = ArenaGeometry.DEFAULT_Y_SCALE
var charge_progress: float = 0.0
var aim_line_length_px: float = 175.0

var _elapsed_sec: float = 0.0
var _ring_angle: float = 0.0
var _beat_pulse: float = 0.0
var _hurt_flash: float = 0.0
var _fire_recoil: float = 0.0
var _is_web_runtime: bool = false
var _web_redraw_acc: float = 0.0


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")


static func get_shatter_palette() -> Array[Color]:
	return [COL_EMERALD, COL_EMERALD_BRIGHT, COL_EMERALD_DARK, COL_BRASS_HI, COL_WHITE]


static func draw_prisma_bolt(canvas: CanvasItem, pos: Vector2, dir_screen: Vector2, scale_mul: float = 1.0) -> void:
	var d: Vector2 = dir_screen.normalized() if dir_screen.length_squared() > 0.001 else Vector2.RIGHT
	var p: Vector2 = Vector2(-d.y, d.x)
	var needle: PackedVector2Array = PackedVector2Array([
		pos + d * (18.0 * scale_mul),
		pos + p * (5.2 * scale_mul),
		pos - d * (12.0 * scale_mul),
		pos - p * (5.2 * scale_mul),
	])
	canvas.draw_colored_polygon(needle, COL_EMERALD_BRIGHT)
	canvas.draw_line(pos - d * (6.0 * scale_mul), pos + d * (14.0 * scale_mul), COL_WHITE, 2.4 * scale_mul, true)
	var closed: PackedVector2Array = needle.duplicate()
	closed.append(needle[0])
	canvas.draw_polyline(closed, COL_INK, 1.8, true)


func set_state(new_state: State, p_charge_progress: float = 0.0) -> void:
	state = new_state
	charge_progress = clampf(p_charge_progress, 0.0, 1.0)
	if new_state == State.HURT:
		_hurt_flash = 1.0
	elif new_state == State.FIRE:
		_fire_recoil = 1.0
	queue_redraw()


func pulse_on_beat(strength: float) -> void:
	_beat_pulse = maxf(_beat_pulse, clampf(strength, 0.25, 1.0))


func update_rig(p_aim_dir: Vector2, delta: float) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	_elapsed_sec += safe_delta
	if p_aim_dir.length_squared() > 0.001:
		aim_dir = p_aim_dir.normalized()

	var spin_speed: float = 1.8 + (4.2 * charge_progress if state == State.CHARGE_ONSET else 0.0)
	_ring_angle += safe_delta * spin_speed
	_beat_pulse = maxf(0.0, _beat_pulse - safe_delta * 4.0)
	_hurt_flash = maxf(0.0, _hurt_flash - safe_delta * 6.0)
	_fire_recoil = maxf(0.0, _fire_recoil - safe_delta * 5.2)
	if state == State.CHARGE_ONSET:
		charge_progress = clampf(charge_progress + safe_delta * 1.5, 0.0, 1.0)
	if not _is_web_runtime or _hurt_flash > 0.05 or _fire_recoil > 0.05 or state == State.CHARGE_ONSET:
		queue_redraw()
	else:
		_web_redraw_acc += safe_delta
		if _web_redraw_acc >= 0.032:
			_web_redraw_acc = 0.0
			queue_redraw()


func get_state_name() -> String:
	match state:
		State.CHARGE_ONSET:
			return "CHARGE_ONSET"
		State.FIRE:
			return "FIRE"
		State.HURT:
			return "HURT"
		_:
			return "IDLE"


func _draw() -> void:
	var screen_dir: Vector2 = Vector2(aim_dir.x, aim_dir.y * y_scale).normalized()
	if screen_dir.length_squared() < 0.001:
		screen_dir = Vector2.LEFT

	# 1. Sombra no piso
	var shadow_pts: PackedVector2Array = _build_ellipse(Vector2(0.0, 4.0), 19.0, 9.5, 12 if _is_web_runtime else 22)
	draw_colored_polygon(shadow_pts, COL_SHADOW)

	var bob: float = sin(_elapsed_sec * 3.1) * 5.0 - _beat_pulse * 3.0
	var recoil: Vector2 = -screen_dir * (10.0 * _fire_recoil)
	var hurt_jitter: Vector2 = Vector2(sin(_elapsed_sec * 75.0) * 4.0, 0.0) if state == State.HURT else Vector2.ZERO
	var center_c: Vector2 = Vector2(0.0, -38.0 + bob) + recoil + hurt_jitter

	# 2. Linha laser fina de telegrafia em CHARGE_ONSET (Hyper Light Drifter)
	if state == State.CHARGE_ONSET:
		var line_end: Vector2 = center_c + screen_dir * aim_line_length_px
		var w: float = lerpf(1.4, 3.8, charge_progress)
		draw_line(center_c, line_end, Color(COL_INK.r, COL_INK.g, COL_INK.b, 0.72), w + 2.4, true)
		draw_line(center_c, line_end, Color(COL_EMERALD_BRIGHT.r, COL_EMERALD_BRIGHT.g, COL_EMERALD_BRIGHT.b, 0.55 + 0.45 * charge_progress), w, true)
		if charge_progress > 0.65:
			draw_line(center_c, line_end, COL_WHITE, 1.3, true)

	# 3. Metade TRASEIRA dos aneis astrolabio de latao
	_draw_astrolabe_ring(center_c, 28.0, 11.5, 0.28, _ring_angle, true)
	_draw_astrolabe_ring(center_c, 24.0, 10.0, -0.46, -_ring_angle * 1.25, true)

	# 4. Octaedro partido ao meio (separa as duas metades abrindo o diafragma no CHARGE_ONSET!)
	var split_gap: float = 3.0 + (9.5 * charge_progress if state == State.CHARGE_ONSET else 0.0) + (5.5 * _fire_recoil)
	var flash: float = _hurt_flash

	# Nucleo esmeralda-branco visivel na fenda central
	var core_r: float = (5.5 if state == State.IDLE else 8.5 + 3.5 * charge_progress) + 1.8 * _beat_pulse
	var core_diamond: PackedVector2Array = PackedVector2Array([
		center_c + Vector2(0.0, -core_r),
		center_c + Vector2(core_r * 1.15, 0.0),
		center_c + Vector2(0.0, core_r),
		center_c + Vector2(-core_r * 1.15, 0.0),
	])
	draw_colored_polygon(core_diamond, COL_WHITE if (state == State.FIRE or charge_progress > 0.78) else COL_EMERALD_BRIGHT)
	_stroke_closed(core_diamond, COL_INK, 1.6)

	# Piramide SUPERIOR do octaedro
	var top_apex: Vector2 = center_c + Vector2(0.0, -30.0 - split_gap)
	var top_l: Vector2 = center_c + Vector2(-15.5, -split_gap)
	var top_m: Vector2 = center_c + Vector2(2.0, 3.5 - split_gap)
	var top_r: Vector2 = center_c + Vector2(15.5, -split_gap)
	_draw_facet(PackedVector2Array([top_apex, top_l, top_m]), COL_EMERALD_DARK.lerp(COL_WHITE, flash * 0.85))
	_draw_facet(PackedVector2Array([top_apex, top_m, top_r]), COL_EMERALD_BRIGHT.lerp(COL_WHITE, flash * 0.90))
	draw_polyline(PackedVector2Array([top_l, top_m, top_r]), COL_BRASS_HI, 2.2, true)

	# Piramide INFERIOR do octaedro
	var bot_apex: Vector2 = center_c + Vector2(0.0, 28.0 + split_gap)
	var bot_l: Vector2 = center_c + Vector2(-15.5, split_gap)
	var bot_m: Vector2 = center_c + Vector2(-2.0, -3.5 + split_gap)
	var bot_r: Vector2 = center_c + Vector2(15.5, split_gap)
	_draw_facet(PackedVector2Array([bot_l, bot_apex, bot_m]), COL_EMERALD_DARK.lerp(COL_WHITE, flash * 0.85))
	_draw_facet(PackedVector2Array([bot_m, bot_apex, bot_r]), COL_EMERALD.lerp(COL_WHITE, flash * 0.88))
	draw_polyline(PackedVector2Array([bot_l, bot_m, bot_r]), COL_BRASS, 2.2, true)

	# 5. Metade FRONTAL dos aneis astrolabio de latao (depth-sorting real!)
	_draw_astrolabe_ring(center_c, 28.0, 11.5, 0.28, _ring_angle, false)
	_draw_astrolabe_ring(center_c, 24.0, 10.0, -0.46, -_ring_angle * 1.25, false)

	# 6. Clarão de disparo + preview do projetil no estado FIRE
	if state == State.FIRE and _fire_recoil > 0.05:
		var muzzle: Vector2 = center_c + screen_dir * 24.0
		var burst_r: float = 16.0 * _fire_recoil
		var star: PackedVector2Array = PackedVector2Array([
			muzzle + Vector2(0.0, -burst_r),
			muzzle + Vector2(burst_r * 0.3, -burst_r * 0.3),
			muzzle + Vector2(burst_r, 0.0),
			muzzle + Vector2(burst_r * 0.3, burst_r * 0.3),
			muzzle + Vector2(0.0, burst_r),
			muzzle + Vector2(-burst_r * 0.3, burst_r * 0.3),
			muzzle + Vector2(-burst_r, 0.0),
			muzzle + Vector2(-burst_r * 0.3, -burst_r * 0.3),
		])
		draw_colored_polygon(star, COL_WHITE)
		_stroke_closed(star, COL_EMERALD_BRIGHT, 1.8)
		draw_prisma_bolt(self, center_c + screen_dir * (38.0 + (1.0 - _fire_recoil) * 44.0), screen_dir, 1.0)


func _draw_astrolabe_ring(center_pt: Vector2, rx: float, ry: float, tilt: float, spin: float, back_half: bool) -> void:
	var segs: int = 10 if _is_web_runtime else 16
	var aa: bool = not _is_web_runtime
	var start_ang: float = PI if back_half else 0.0
	var end_ang: float = TAU if back_half else PI
	var pts: PackedVector2Array = PackedVector2Array()
	for i: int in range(segs + 1):
		var ang: float = lerpf(start_ang, end_ang, float(i) / float(segs))
		var local_p: Vector2 = Vector2(cos(ang) * rx, sin(ang) * ry).rotated(tilt)
		pts.append(center_pt + local_p)
	var col: Color = COL_BRASS.darkened(0.35) if back_half else COL_BRASS_HI
	draw_polyline(pts, COL_INK, 4.4, aa)
	draw_polyline(pts, col, 2.0, aa)

	# 2 marcadores orbitais de esmeralda no anel
	for m: int in range(2):
		var m_ang: float = fposmod(spin + float(m) * PI, TAU)
		var is_back: bool = m_ang >= PI
		if is_back != back_half:
			continue
		var m_pos: Vector2 = center_pt + Vector2(cos(m_ang) * rx, sin(m_ang) * ry).rotated(tilt)
		draw_circle(m_pos, 3.8, COL_INK)
		draw_circle(m_pos, 2.4, COL_EMERALD_BRIGHT if not back_half else COL_EMERALD_DARK)


func _draw_facet(poly: PackedVector2Array, fill: Color) -> void:
	draw_colored_polygon(poly, fill)
	_stroke_closed(poly, COL_INK, 2.2)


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
