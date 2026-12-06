class_name RunSummaryBackdrop
extends Control

## Fundo cinematografico animado da tela Pos-Partida / Game Over (inspirado em concept-art-game-over.jpg):
## - Lavagem translucida rubi-abissal (Game Over) ou ciano-ametista (Vitoria) mantendo a Catedral visivel atras
## - Vinheta gotica intensa nas bordas + halo dramatico atras do titulo central
## - Cacos de vitral e fagulhas luminosas flutuando em tempo real a 60 FPS.

var is_defeat: bool = true
var _elapsed_sec: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_defeat_mode(defeated: bool) -> void:
	is_defeat = defeated
	queue_redraw()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_elapsed_sec += maxf(delta, 0.0)
	queue_redraw()


func _draw() -> void:
	var sz: Vector2 = size
	if sz.x <= 1.0 or sz.y <= 1.0:
		sz = Vector2(1280.0, 720.0)

	var tint_dark: Color = Color(0.11, 0.012, 0.024, 0.62) if is_defeat else Color(0.022, 0.024, 0.068, 0.62)
	var accent: Color = Color(0.957, 0.215, 0.310, 1.0) if is_defeat else Color(0.0, 0.898, 1.0, 1.0)
	var ember: Color = Color(1.0, 0.42, 0.18, 1.0) if is_defeat else Color(0.851, 0.643, 0.255, 1.0)

	# 1. Lavagem translucida deixando o vitral da Catedral e o Orfeu caido visiveis ao fundo
	draw_rect(Rect2(Vector2.ZERO, sz), tint_dark, true)

	# 2. Vinheta gotica profunda nos 4 lados (moldura dramatica)
	var band_h: float = 135.0
	for i: int in range(6):
		var frac: float = 1.0 - (float(i) / 6.0)
		var a: float = frac * frac * 0.26
		var edge_col: Color = Color(0.18, 0.01, 0.025, a) if is_defeat else Color(0.015, 0.025, 0.075, a)
		var h_step: float = band_h * (float(i + 1) / 6.0)
		draw_rect(Rect2(0.0, 0.0, sz.x, h_step), edge_col, true)
		draw_rect(Rect2(0.0, sz.y - h_step, sz.x, h_step), edge_col, true)
		var w_step: float = 180.0 * (float(i + 1) / 6.0)
		draw_rect(Rect2(0.0, 0.0, w_step, sz.y), edge_col, true)
		draw_rect(Rect2(sz.x - w_step, 0.0, w_step, sz.y), edge_col, true)

	# 3. Halo luminoso atras do titulo monumental central
	var title_center: Vector2 = Vector2(sz.x * 0.5, sz.y * 0.36)
	for g: int in range(4):
		var rx: float = 340.0 - float(g) * 65.0
		var ry: float = 78.0 - float(g) * 14.0
		var ga: float = 0.065 + float(g) * 0.028
		draw_colored_polygon(_ellipse_pts(title_center, rx, ry, 24), Color(accent.r, accent.g, accent.b, ga))

	# 4. Cacos de vitral e fagulhas luminosas flutuando lentamente pela tela
	for k: int in range(28):
		var seed_f: float = float(k) * 1.6180339
		var x_base: float = fmod(65.0 + float(k) * 47.3, sz.x - 130.0) + 65.0
		var drift_x: float = sin(_elapsed_sec * (0.45 + fmod(seed_f, 0.35)) + seed_f * 4.0) * 26.0
		var speed_y: float = 16.0 + float(k % 5) * 7.5
		var y_pos: float = fposmod(sz.y - (_elapsed_sec * speed_y + float(k) * 53.0), sz.y + 40.0) - 20.0
		var pos: Vector2 = Vector2(x_base + drift_x, y_pos)
		var alpha_p: float = 0.28 + 0.42 * (0.5 + 0.5 * sin(_elapsed_sec * 2.4 + seed_f * 6.0))

		if k % 3 == 0:
			# Caco poligonal de vidro rubi/ciano
			var r_s: float = 5.5 + float(k % 4) * 2.4
			var rot: float = _elapsed_sec * (0.9 if k % 2 == 0 else -0.7) + seed_f
			var tri: PackedVector2Array = PackedVector2Array([
				pos + Vector2(cos(rot), sin(rot)) * r_s,
				pos + Vector2(cos(rot + 2.2), sin(rot + 2.2)) * (r_s * 0.72),
				pos + Vector2(cos(rot + 4.3), sin(rot + 4.3)) * (r_s * 0.88),
			])
			draw_colored_polygon(tri, Color(accent.r, accent.g, accent.b, alpha_p * 0.72))
			draw_line(tri[0], tri[1], Color(1.0, 0.92, 0.94, alpha_p * 0.65), 1.2, true)
		else:
			# Fagulha incandescente alongada
			var col_e: Color = ember if k % 2 == 0 else accent
			var sz_e: float = 2.2 + float(k % 3) * 1.1
			draw_circle(pos, sz_e * 1.9, Color(col_e.r, col_e.g, col_e.b, alpha_p * 0.25))
			draw_circle(pos, sz_e, Color(col_e.r, col_e.g, col_e.b, alpha_p * 0.92))


func _ellipse_pts(c: Vector2, rx: float, ry: float, segs: int) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(segs)
	for i: int in range(segs):
		var ang: float = (TAU * float(i)) / float(segs)
		pts[i] = c + Vector2(cos(ang) * rx, sin(ang) * ry)
	return pts
