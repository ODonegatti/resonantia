class_name SeraphVisualRig
extends Node2D

## Rig visual autoral do Boss SERAFIM DA ROSACEA (entra nas secoes DROP / CLIMAX).
## Referencias: Hollow Knight (The Radiance), Bayonetta (anjos Ophanim de aneis contra-rotativos),
## Blasphemous (iconografia sacra monumental) e docs/design-refs/start-screen-concept.jpg.
## Construido em camadas modulares: 6 asas facetadas de vitral chumbado, 2 aneis concentricos
## contra-rotativos com 8 olhos/gemas, coroa ogival de latao e nucleo ocular solar.

enum Phase {
	CALM,
	BUILDUP,
	DROP_CLIMAX,
	TELEGRAPH,
	ATTACK,
	HURT,
}

const COL_INK: Color = Color(0.024, 0.024, 0.044, 1.0)
const COL_OBSIDIAN: Color = Color(0.080, 0.082, 0.135, 1.0)
const COL_BRASS: Color = Color(0.851, 0.643, 0.255, 1.0)
const COL_BRASS_HI: Color = Color(0.961, 0.824, 0.490, 1.0)
const COL_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COL_AMETHYST: Color = Color(0.659, 0.333, 0.969, 1.0)
const COL_DEEP_VIOLET: Color = Color(0.285, 0.115, 0.560, 1.0)
const COL_EMERALD: Color = Color(0.063, 0.725, 0.506, 1.0)
const COL_RUBY: Color = Color(0.957, 0.247, 0.369, 1.0)
const COL_AMBER: Color = Color(0.961, 0.620, 0.043, 1.0)
const COL_WHITE: Color = Color(0.975, 0.995, 1.0, 1.0)

var phase: Phase = Phase.CALM
var look_target_dir: Vector2 = Vector2(0.0, 1.0)
var wing_span_scale: float = 1.0

var _elapsed_sec: float = 0.0
var _inner_ring_rot: float = 0.0
var _outer_ring_rot: float = 0.0
var _beat_pulse: float = 0.0
var _hurt_flash: float = 0.0
var _attack_flare: float = 0.0
var _is_web_runtime: bool = false
var _web_redraw_acc: float = 0.0


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")


static func get_shatter_palette() -> Array[Color]:
	return [COL_CYAN, COL_AMETHYST, COL_RUBY, COL_AMBER, COL_BRASS_HI, COL_WHITE]


func set_phase(new_phase: Phase) -> void:
	phase = new_phase
	if new_phase == Phase.HURT:
		_hurt_flash = 1.0
	elif new_phase == Phase.ATTACK:
		_attack_flare = 1.0
	queue_redraw()


func pulse_on_beat(strength: float) -> void:
	_beat_pulse = maxf(_beat_pulse, clampf(strength, 0.3, 1.0))


func update_rig(p_look_dir: Vector2, delta: float) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	_elapsed_sec += safe_delta
	if p_look_dir.length_squared() > 0.001:
		look_target_dir = p_look_dir.normalized()

	var speed_mul: float = 1.0
	if phase == Phase.DROP_CLIMAX or phase == Phase.ATTACK:
		speed_mul = 2.35
	elif phase == Phase.BUILDUP or phase == Phase.TELEGRAPH:
		speed_mul = 1.55

	_inner_ring_rot += safe_delta * 0.55 * speed_mul
	_outer_ring_rot -= safe_delta * 0.38 * speed_mul
	_beat_pulse = maxf(0.0, _beat_pulse - safe_delta * 3.2)
	_hurt_flash = maxf(0.0, _hurt_flash - safe_delta * 5.5)
	_attack_flare = maxf(0.0, _attack_flare - safe_delta * 3.5)
	if not _is_web_runtime or _hurt_flash > 0.05 or _attack_flare > 0.05:
		queue_redraw()
	else:
		_web_redraw_acc += safe_delta
		if _web_redraw_acc >= 0.032:
			_web_redraw_acc = 0.0
			queue_redraw()


func get_phase_name() -> String:
	match phase:
		Phase.BUILDUP:
			return "BUILDUP"
		Phase.DROP_CLIMAX:
			return "DROP_CLIMAX"
		Phase.TELEGRAPH:
			return "TELEGRAPH"
		Phase.ATTACK:
			return "ATTACK"
		Phase.HURT:
			return "HURT"
		_:
			return "CALM"


func _draw() -> void:
	var hover_y: float = sin(_elapsed_sec * 2.1) * 7.0 - _beat_pulse * 4.5
	var jitter: Vector2 = Vector2(sin(_elapsed_sec * 80.0) * 5.0, 0.0) if phase == Phase.HURT else Vector2.ZERO
	var c: Vector2 = Vector2(0.0, hover_y) + jitter

	var primary_col: Color = COL_AMETHYST
	var secondary_col: Color = COL_CYAN
	if phase == Phase.BUILDUP:
		primary_col = COL_EMERALD
		secondary_col = COL_CYAN
	elif phase == Phase.DROP_CLIMAX or phase == Phase.ATTACK:
		primary_col = COL_RUBY
		secondary_col = COL_AMBER
	elif phase == Phase.TELEGRAPH:
		primary_col = COL_AMBER
		secondary_col = COL_WHITE

	var flash: float = _hurt_flash

	# 1. Raios de telegrafia geometricos em TELEGRAPH / ATTACK (Radiance / Bayonetta)
	if phase == Phase.TELEGRAPH or (phase == Phase.ATTACK and _attack_flare > 0.05):
		var ray_count: int = 8
		var ray_len: float = 155.0 if phase == Phase.TELEGRAPH else 220.0
		var ray_w: float = 2.6 if phase == Phase.TELEGRAPH else 7.5 * _attack_flare
		for r_i: int in range(ray_count):
			var ang: float = _outer_ring_rot + (TAU * float(r_i) / float(ray_count))
			var dir_r: Vector2 = Vector2(cos(ang), sin(ang))
			draw_line(c + dir_r * 58.0, c + dir_r * ray_len, Color(COL_INK.r, COL_INK.g, COL_INK.b, 0.8), ray_w + 3.0, not _is_web_runtime)
			draw_line(c + dir_r * 58.0, c + dir_r * ray_len, primary_col.lerp(COL_WHITE, 0.55), ray_w, not _is_web_runtime)

	# 2. 6 Asas Monumentais de Vitral Chumbado (3 a esquerda, 3 a direita — batida no ritmo!)
	var flap: float = sin(_elapsed_sec * 3.6) * 0.08 + _beat_pulse * 0.14 + (0.16 if phase == Phase.DROP_CLIMAX else 0.0)
	var base_angles: Array[float] = [-0.62, -0.05, 0.56]
	var wing_lengths: Array[float] = [94.0, 118.0, 88.0]
	for side_x: float in [-1.0, 1.0]:
		for tier: int in range(3):
			var w_ang: float = base_angles[tier] - flap * (1.2 - float(tier) * 0.25)
			var wing_col_a: Color = secondary_col if tier == 1 else primary_col
			var wing_col_b: Color = COL_DEEP_VIOLET.lerp(primary_col, 0.55)
			_draw_stained_glass_wing(
				c + Vector2(side_x * 46.0, float(tier - 1) * 18.0),
				side_x,
				w_ang,
				wing_lengths[tier] * wing_span_scale,
				wing_col_a.lerp(COL_WHITE, flash * 0.85),
				wing_col_b.lerp(COL_WHITE, flash * 0.80)
			)

	# 3. Coroa Ogival Superior em Latao e Cristal
	_draw_seraph_crown(c + Vector2(0.0, -64.0), secondary_col.lerp(COL_WHITE, flash * 0.85))

	# 4. Anel Externo Contra-Rotativo (Chumbo + Latao + 8 Olhos/Gemas Ophanim)
	_draw_outer_ophanim_ring(c, 58.0, primary_col, secondary_col, flash)

	# 5. Anel Interno de 12 Paineis de Vitral Rotativos
	_draw_inner_rosacea_ring(c, 42.0, primary_col, secondary_col, flash)

	# 6. Nucleo Ocular Solar Radiante (olha para o Orfeu!)
	var core_r: float = 22.0 + 3.0 * _beat_pulse + 4.0 * _attack_flare
	var eye_outer: PackedVector2Array = _build_polygon(c, core_r, 12 if _is_web_runtime else 16, 0.0)
	draw_colored_polygon(eye_outer, COL_WHITE)
	_stroke_closed(eye_outer, COL_INK, 3.2)

	var iris_pts: PackedVector2Array = _build_polygon(c + look_target_dir * 3.5, core_r * 0.64, 10 if _is_web_runtime else 12, _inner_ring_rot)
	draw_colored_polygon(iris_pts, secondary_col.lerp(COL_WHITE, 0.30 + flash * 0.65))
	_stroke_closed(iris_pts, COL_INK, 1.8)

	# Pupila ogival vertical gotica seguindo look_target_dir
	var pupil_c: Vector2 = c + look_target_dir * 5.2
	var pupil_w: float = 3.6 if phase != Phase.DROP_CLIMAX else 2.2
	var pupil: PackedVector2Array = PackedVector2Array([
		pupil_c + Vector2(0.0, -core_r * 0.52),
		pupil_c + Vector2(pupil_w, 0.0),
		pupil_c + Vector2(0.0, core_r * 0.52),
		pupil_c + Vector2(-pupil_w, 0.0),
	])
	draw_colored_polygon(pupil, COL_INK)
	draw_circle(pupil_c + Vector2(-1.5, -3.5), 2.2, COL_WHITE)


func _draw_stained_glass_wing(
	root: Vector2,
	side_x: float,
	angle_rad: float,
	wing_len: float,
	col_bright: Color,
	col_deep: Color
) -> void:
	# 4 penas-paineis facetadas rigidas em leque (estilo Bayonetta + vitral chumbado)
	for f: int in range(4):
		var frac: float = float(f) / 3.0
		var f_ang: float = angle_rad + (frac - 0.35) * 0.34
		var f_len: float = wing_len * (1.0 - frac * 0.24)
		var dir_v: Vector2 = Vector2(cos(f_ang) * side_x, sin(f_ang))
		var perp_v: Vector2 = Vector2(-dir_v.y, dir_v.x)

		var p0: Vector2 = root + perp_v * (float(f) * 3.2 * side_x)
		var p1: Vector2 = p0 + dir_v * (f_len * 0.55) + perp_v * (7.5 * side_x)
		var p2: Vector2 = p0 + dir_v * f_len
		var p3: Vector2 = p0 + dir_v * (f_len * 0.58) - perp_v * (4.5 * side_x)

		var feather: PackedVector2Array = PackedVector2Array([p0, p1, p2, p3])
		var f_col: Color = col_bright if (f % 2 == 0) else col_deep
		draw_colored_polygon(feather, f_col)
		# Nervura interna de chumbo + brilho na ponta
		var aa_w: bool = not _is_web_runtime
		draw_line(p0, p2, COL_INK, 1.5, aa_w)
		draw_line(p1, p2, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, 0.72), 1.4, aa_w)
		_stroke_closed(feather, COL_INK, 2.2)

	# Engaste de latao na raiz da asa
	draw_circle(root, 4.8, COL_INK)
	draw_circle(root, 3.0, COL_BRASS_HI)


func _draw_seraph_crown(top_c: Vector2, gem_col: Color) -> void:
	var crown: PackedVector2Array = PackedVector2Array([
		top_c + Vector2(0.0, -34.0),
		top_c + Vector2(12.0, -6.0),
		top_c + Vector2(24.0, -18.0),
		top_c + Vector2(18.0, 8.0),
		top_c + Vector2(-18.0, 8.0),
		top_c + Vector2(-24.0, -18.0),
		top_c + Vector2(-12.0, -6.0),
	])
	draw_colored_polygon(crown, COL_OBSIDIAN)
	draw_polyline(PackedVector2Array([crown[6], crown[0], crown[1]]), COL_BRASS_HI, 2.4, true)
	_stroke_closed(crown, COL_INK, 2.4)

	var spire_gem: PackedVector2Array = PackedVector2Array([
		top_c + Vector2(0.0, -24.0),
		top_c + Vector2(5.5, -10.0),
		top_c + Vector2(0.0, 0.0),
		top_c + Vector2(-5.5, -10.0),
	])
	draw_colored_polygon(spire_gem, gem_col)
	_stroke_closed(spire_gem, COL_INK, 1.4)


func _draw_outer_ophanim_ring(c: Vector2, r: float, primary_col: Color, secondary_col: Color, flash: float) -> void:
	var ring_segs: int = 16 if _is_web_runtime else 24
	var outer_pts: PackedVector2Array = _build_polygon(c, r, ring_segs, _outer_ring_rot)
	var inner_pts: PackedVector2Array = _build_polygon(c, r - 11.0, ring_segs, _outer_ring_rot)
	draw_colored_polygon(outer_pts, COL_OBSIDIAN.lerp(COL_WHITE, flash * 0.7))
	_stroke_closed(outer_pts, COL_INK, 3.4)
	_stroke_closed(outer_pts, COL_BRASS_HI, 1.8)
	_stroke_closed(inner_pts, COL_BRASS, 1.6)

	# 8 olhos/gemas radiais + pontas ogivais de latao no anel externo
	for i: int in range(8):
		var ang: float = _outer_ring_rot + (TAU * float(i) / 8.0)
		var dv: Vector2 = Vector2(cos(ang), sin(ang))
		var pv: Vector2 = Vector2(-dv.y, dv.x)
		var gem_c: Vector2 = c + dv * (r - 5.5)
		var tip_out: Vector2 = c + dv * (r + 11.0 + 3.0 * _beat_pulse)

		var spike: PackedVector2Array = PackedVector2Array([
			c + dv * (r - 1.0) + pv * 4.5,
			tip_out,
			c + dv * (r - 1.0) - pv * 4.5,
		])
		draw_colored_polygon(spike, COL_BRASS_HI if (i % 2 == 0) else COL_BRASS)
		_stroke_closed(spike, COL_INK, 1.6)

		var col_g: Color = (secondary_col if i % 2 == 0 else primary_col).lerp(COL_WHITE, flash * 0.85)
		draw_circle(gem_c, 4.4, COL_INK)
		draw_circle(gem_c, 2.8, col_g)


func _draw_inner_rosacea_ring(c: Vector2, r: float, primary_col: Color, secondary_col: Color, flash: float) -> void:
	var segs: int = 12
	var r_in: float = 23.0
	for i: int in range(segs):
		var a0: float = _inner_ring_rot + (TAU * float(i) / float(segs))
		var a1: float = _inner_ring_rot + (TAU * float(i + 1) / float(segs))
		var quad: PackedVector2Array = PackedVector2Array([
			c + Vector2(cos(a0), sin(a0)) * r_in,
			c + Vector2(cos(a0), sin(a0)) * r,
			c + Vector2(cos(a1), sin(a1)) * r,
			c + Vector2(cos(a1), sin(a1)) * r_in,
		])
		var col: Color = (primary_col if i % 2 == 0 else secondary_col).lerp(COL_WHITE, flash * 0.85)
		if i % 3 == 0:
			col = col.lerp(COL_DEEP_VIOLET, 0.35)
		draw_colored_polygon(quad, col)
		_stroke_closed(quad, COL_INK, 1.8)


func _build_polygon(c: Vector2, r: float, segs: int, rot: float) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(segs)
	for i: int in range(segs):
		var ang: float = rot + (TAU * float(i) / float(segs))
		pts[i] = c + Vector2(cos(ang) * r, sin(ang) * r)
	return pts


func _stroke_closed(poly: PackedVector2Array, color: Color, width: float) -> void:
	if poly.size() < 2:
		return
	var closed: PackedVector2Array = poly.duplicate()
	closed.append(poly[0])
	draw_polyline(closed, color, width, not _is_web_runtime)
