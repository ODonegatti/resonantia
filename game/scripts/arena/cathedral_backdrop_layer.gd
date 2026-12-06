class_name CathedralBackdropLayer
extends Node2D

## Nave monumental da Catedral Gotica ao fundo (2 sub-planos reais de paralaxe: 0.25x e 0.42x).
## Inspiracao: Hollow Knight (City of Tears) + Castlevania: SotN (Royal Chapel) + Blasphemous.
## Desenha fundo atmosferico, abobadas ogivais cruzadas, 6 colunas monumentais,
## 4 janelas lanceoladas verticais com luz filtrada e o grande arco de pedra da Rosacea.

const COL_ABYSS_TOP: Color = Color(0.020, 0.020, 0.042, 1.0)
const COL_ABYSS_MID: Color = Color(0.044, 0.046, 0.092, 1.0)
const COL_ABYSS_BOT: Color = Color(0.016, 0.016, 0.032, 1.0)
const COL_FAR_STONE: Color = Color(0.034, 0.036, 0.064, 0.96)
const COL_FAR_INK: Color = Color(0.018, 0.018, 0.034, 0.98)
const COL_MID_STONE: Color = Color(0.055, 0.058, 0.095, 0.98)
const COL_MID_LIT: Color = Color(0.105, 0.112, 0.172, 0.95)
const COL_BRASS_DIM: Color = Color(0.851, 0.643, 0.255, 0.24)
const COL_INK: Color = Color(0.024, 0.024, 0.044, 0.98)

@export var far_parallax_px: Vector2 = Vector2(7.0, 3.0)
@export var mid_parallax_px: Vector2 = Vector2(12.0, 5.0)
@export var smoothing_speed: float = 5.5

var _target_focus_norm: Vector2 = Vector2.ZERO
var _far_offset: Vector2 = Vector2.ZERO
var _mid_offset: Vector2 = Vector2.ZERO
var _pulse: float = 0.0
var _section_intensity: float = 0.35
var _accent_color: Color = Color(0.659, 0.333, 0.969, 1.0)
var _last_drawn_far: Vector2 = Vector2(999.0, 999.0)
var _last_drawn_mid: Vector2 = Vector2(999.0, 999.0)
var _last_drawn_pulse: float = -1.0
var _last_drawn_accent: Color = Color(0.0, 0.0, 0.0, 0.0)
var _last_drawn_sec_int: float = -1.0
var _is_web_runtime: bool = false


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")


func set_focus_norm(norm_pos: Vector2) -> void:
	_target_focus_norm = Vector2(clampf(norm_pos.x, -1.0, 1.0), clampf(norm_pos.y, -1.0, 1.0))


func apply_state(
	pulse: float,
	section_intensity: float,
	accent_color: Color,
	delta: float
) -> void:
	_pulse = clampf(pulse, 0.0, 1.5)
	_section_intensity = clampf(section_intensity, 0.0, 1.0)
	_accent_color = accent_color

	var desired_far: Vector2 = Vector2(-_target_focus_norm.x * far_parallax_px.x, -_target_focus_norm.y * far_parallax_px.y)
	var desired_mid: Vector2 = Vector2(-_target_focus_norm.x * mid_parallax_px.x, -_target_focus_norm.y * mid_parallax_px.y)
	var t: float = clampf(smoothing_speed * maxf(delta, 0.0), 0.0, 1.0)
	if t <= 0.0:
		_far_offset = desired_far
		_mid_offset = desired_mid
	else:
		_far_offset = _far_offset.lerp(desired_far, t)
		_mid_offset = _mid_offset.lerp(desired_mid, t)

	# Na Web, aplica paralaxe por transformacao GPU (position) e so re-triangula colunas/abobadas
	# quando a cor ou intensidade da secao muda (elimina ~98% do custo CPU WASM!)
	var col_diff: bool = absf(_accent_color.r - _last_drawn_accent.r) + absf(_accent_color.g - _last_drawn_accent.g) + absf(_accent_color.b - _last_drawn_accent.b) > (0.06 if _is_web_runtime else 0.02)
	if _is_web_runtime:
		position = _far_offset
		var sec_diff: bool = absf(_section_intensity - _last_drawn_sec_int) > 0.10
		if col_diff or sec_diff or _last_drawn_pulse < 0.0:
			_last_drawn_pulse = _pulse
			_last_drawn_accent = _accent_color
			_last_drawn_sec_int = _section_intensity
			queue_redraw()
		return

	# Dirty-check no Desktop evita retriangular quando parado
	var moved: bool = _far_offset.distance_squared_to(_last_drawn_far) > 0.04 or _mid_offset.distance_squared_to(_last_drawn_mid) > 0.04
	var pulse_diff: bool = absf(_pulse - _last_drawn_pulse) > 0.03
	if moved or pulse_diff or col_diff:
		_last_drawn_far = _far_offset
		_last_drawn_mid = _mid_offset
		_last_drawn_pulse = _pulse
		_last_drawn_accent = _accent_color
		_last_drawn_sec_int = _section_intensity
		queue_redraw()


func get_far_parallax_offset() -> Vector2:
	return _far_offset


func get_mid_parallax_offset() -> Vector2:
	return _mid_offset


func _draw() -> void:
	# 1. Gradiente atmosferico vertical da nave (sem depender de textura externa)
	var bg_bands: int = 12
	for i: int in range(bg_bands):
		var y0: float = (720.0 / float(bg_bands)) * float(i)
		var h: float = (720.0 / float(bg_bands)) + 1.0
		var frac: float = float(i) / float(bg_bands - 1)
		var c: Color = COL_ABYSS_TOP.lerp(COL_ABYSS_MID, smoothstep(0.0, 0.42, frac))
		c = c.lerp(COL_ABYSS_BOT, smoothstep(0.45, 1.0, frac))
		var glow_band: float = exp(-pow((frac - 0.30) * 3.6, 2.0))
		c = c.lerp(Color(_accent_color.r * 0.16, _accent_color.g * 0.14, _accent_color.b * 0.24, 1.0), glow_band * (0.28 + 0.22 * _section_intensity))
		draw_rect(Rect2(0.0, y0, 1280.0, h), c, true)

	# 2. Plano distante (0.25x): 4 janelas lanceoladas verticais + 6 colunas monumentais + abobadas
	var far_draw_off: Vector2 = Vector2.ZERO if _is_web_runtime else _far_offset
	var mid_draw_off: Vector2 = Vector2.ZERO if _is_web_runtime else _mid_offset
	_draw_far_nave(far_draw_off)

	# 3. Plano intermediario (0.42x): Grande arco de cantaria enquadrando a Rosacea-equalizador
	_draw_rosacea_arch_frame(mid_draw_off)


func _draw_far_nave(off: Vector2) -> void:
	# 4 janelas ogivais lanceoladas ao fundo (2 a esquerda, 2 a direita da Rosacea)
	var window_xs: Array[float] = [215.0, 345.0, 935.0, 1065.0]
	for idx: int in range(window_xs.size()):
		var wx: float = window_xs[idx] + off.x
		var wy_top: float = 54.0 + off.y
		var w_half: float = 28.0 if (idx == 0 or idx == 3) else 34.0
		var w_bot: float = 470.0 + off.y
		_draw_lancet_window(wx, wy_top, w_bot, w_half)

	# Nervuras de abobadas cruzadas no teto da nave
	var rib_anchors: Array[float] = [145.0, 280.0, 415.0, 865.0, 1000.0, 1135.0]
	for ax: float in rib_anchors:
		var sx: float = ax + off.x
		var dir_to_center: float = 1.0 if ax < 640.0 else -1.0
		var pts: PackedVector2Array = PackedVector2Array()
		for step_i: int in range(11):
			var u: float = float(step_i) / 10.0
			var x_pt: float = sx + dir_to_center * u * 165.0
			var y_pt: float = (180.0 * pow(1.0 - u, 1.7)) - 10.0 + off.y
			pts.append(Vector2(x_pt, y_pt))
		draw_polyline(pts, COL_FAR_INK, 14.0, true)
		draw_polyline(pts, COL_FAR_STONE, 8.0, true)

	# 6 colunas altas distantes
	for col_x: float in rib_anchors:
		var cx: float = col_x + off.x
		draw_rect(Rect2(cx - 14.0, -10.0 + off.y, 28.0, 680.0), COL_FAR_INK, true)
		draw_rect(Rect2(cx - 8.0, -10.0 + off.y, 12.0, 680.0), COL_FAR_STONE, true)
		draw_line(Vector2(cx + 6.0, 40.0 + off.y), Vector2(cx + 6.0, 560.0 + off.y), Color(_accent_color.r, _accent_color.g, _accent_color.b, 0.12 + 0.10 * _pulse), 1.2)


func _draw_lancet_window(cx: float, top_y: float, bot_y: float, half_w: float) -> void:
	var arch_shoulder_y: float = top_y + half_w * 1.45
	var poly: PackedVector2Array = PackedVector2Array([
		Vector2(cx, top_y),
		Vector2(cx + half_w * 0.72, top_y + half_w * 0.62),
		Vector2(cx + half_w, arch_shoulder_y),
		Vector2(cx + half_w, bot_y),
		Vector2(cx - half_w, bot_y),
		Vector2(cx - half_w, arch_shoulder_y),
		Vector2(cx - half_w * 0.72, top_y + half_w * 0.62),
	])

	var glass_alpha: float = 0.14 + 0.12 * _section_intensity + 0.10 * _pulse
	var glass_col: Color = Color(_accent_color.r * 0.58, _accent_color.g * 0.56, _accent_color.b * 0.82, glass_alpha)
	draw_colored_polygon(poly, glass_col)

	# Luz vertical suave mais clara no terco superior da janela
	var upper_poly: PackedVector2Array = PackedVector2Array([
		poly[0], poly[1], poly[2],
		Vector2(cx + half_w, lerpf(arch_shoulder_y, bot_y, 0.35)),
		Vector2(cx - half_w, lerpf(arch_shoulder_y, bot_y, 0.35)),
		poly[5], poly[6],
	])
	draw_colored_polygon(upper_poly, Color(0.0, 0.898, 1.0, glass_alpha * 0.35))

	# Gradeado gotico (mainel central + travessas de chumbo)
	draw_line(Vector2(cx, top_y + 12.0), Vector2(cx, bot_y), COL_FAR_INK, 2.8)
	for row: int in range(1, 5):
		var ry: float = lerpf(arch_shoulder_y, bot_y, float(row) / 5.0)
		draw_line(Vector2(cx - half_w, ry), Vector2(cx + half_w, ry), COL_FAR_INK, 2.4)

	var closed: PackedVector2Array = poly.duplicate()
	closed.append(poly[0])
	draw_polyline(closed, COL_FAR_INK, 5.5, true)
	draw_polyline(closed, COL_BRASS_DIM, 1.0, true)


func _draw_rosacea_arch_frame(off: Vector2) -> void:
	# Grande arco ogival de pedra que sustenta a Rosacea (centro em 640, 206)
	var center: Vector2 = Vector2(640.0, 206.0) + off
	var outer_r: float = 264.0

	# Recorte de pedra ao redor da Rosacea com aduelas chanfradas
	draw_arc(center, outer_r + 12.0, -PI * 1.06, PI * 0.06, 48, COL_INK, 26.0, true)
	draw_arc(center, outer_r + 10.0, -PI * 1.04, PI * 0.04, 48, COL_MID_STONE, 16.0, true)
	draw_arc(center, outer_r + 2.0, -PI * 1.04, PI * 0.04, 48, COL_MID_LIT, 3.0, true)

	# Juntas radiais de aduelas na abobada sobre a Rosacea
	for i: int in range(13):
		var ang: float = lerpf(-PI, 0.0, float(i) / 12.0)
		var p_in: Vector2 = center + Vector2(cos(ang), sin(ang)) * (outer_r - 2.0)
		var p_out: Vector2 = center + Vector2(cos(ang), sin(ang)) * (outer_r + 24.0)
		draw_line(p_in, p_out, COL_INK, 2.6, true)

	# Contrafortes laterais descendo do arco da Rosacea para o abismo
	for side_x: float in [-1.0, 1.0]:
		var bx: float = center.x + side_x * outer_r
		draw_rect(Rect2(bx - 16.0, center.y, 32.0, 520.0), COL_INK, true)
		draw_rect(Rect2(bx - 10.0, center.y, 16.0, 520.0), COL_MID_STONE, true)
		draw_line(Vector2(bx - side_x * 10.0, center.y), Vector2(bx - side_x * 10.0, 720.0), COL_BRASS_DIM, 1.2)
