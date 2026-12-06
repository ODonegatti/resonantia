class_name BeatGuideOverlay
extends Node2D

## Guia visual minimalista de ritmo na estetica Vitral Gotico:
## 1. Anel eliptico fino convergindo sob os pes do Cavaleiro no ritmo do beat_phase.
## 2. Barra horizontal minimalista de pulso na base da tela com dois indicadores convergindo
##    para o diamante central + marcador do ultimo desvio (EARLY/LATE em ms).
## 3. Popups flutuantes procedurais (PERFECT / GREAT / OFF-BEAT) sem alocacao de nos.

const COLOR_LEAD: Color = Color(0.071, 0.071, 0.102, 0.88)
const COLOR_BRASS: Color = Color(0.851, 0.643, 0.255, 0.75)
const COLOR_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COLOR_AMETHYST: Color = Color(0.659, 0.333, 0.969, 0.85)

const BAR_CENTER: Vector2 = Vector2(640.0, 684.0)
const BAR_HALF_WIDTH: float = 156.0
const POPUP_LIFETIME_SEC: float = 0.68
const MAX_POPUPS: int = 12

var _beat_phase: float = 0.0
var _pulse: float = 0.0
var _accent_color: Color = COLOR_AMETHYST
var _player_screen_pos: Vector2 = ArenaGeometry.DEFAULT_CENTER
var _y_scale: float = ArenaGeometry.DEFAULT_Y_SCALE
var _show_player_ring: bool = true
var _last_delta_ms: float = 0.0
var _last_grade_color: Color = COLOR_CYAN
var _last_hit_flash: float = 0.0
var _popups: Array[Dictionary] = []
var _is_web_runtime: bool = false


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")


func update_state(
	beat_phase: float,
	pulse: float,
	accent_color: Color,
	player_screen_pos: Vector2,
	y_scale: float,
	delta: float
) -> void:
	_beat_phase = clampf(beat_phase, 0.0, 1.0)
	_pulse = clampf(pulse, 0.0, 1.5)
	_accent_color = accent_color
	_player_screen_pos = player_screen_pos
	_y_scale = clampf(y_scale, 0.4, 1.0)

	var safe_delta: float = maxf(delta, 0.0)
	if _last_hit_flash > 0.0:
		_last_hit_flash = maxf(0.0, _last_hit_flash - safe_delta * 2.2)

	var i: int = _popups.size() - 1
	while i >= 0:
		var item: Dictionary = _popups[i]
		var age: float = float(item.get("age", 0.0)) + safe_delta
		if age >= POPUP_LIFETIME_SEC:
			_popups.remove_at(i)
		else:
			item["age"] = age
		i -= 1

	queue_redraw()


func spawn_judgment_popup(
	screen_pos: Vector2,
	grade: String,
	timing_hint: String,
	delta_ms: float,
	custom_label: String = ""
) -> void:
	var col: Color = RhythmJudge.get_color_for_grade(grade)
	_last_delta_ms = clampf(delta_ms, -180.0, 180.0)
	_last_grade_color = col
	_last_hit_flash = 1.0

	var label_text: String = custom_label if not custom_label.is_empty() else grade
	var sub_text: String = ""
	if grade == RhythmJudge.GRADE_OFF_BEAT and (timing_hint == "EARLY" or timing_hint == "LATE"):
		sub_text = "%s %+dms" % [timing_hint, int(round(delta_ms))]
	elif grade == RhythmJudge.GRADE_GREAT:
		sub_text = "%+dms" % int(round(delta_ms))

	_popups.append({
		"pos": screen_pos,
		"label": label_text,
		"sub": sub_text,
		"color": col,
		"age": 0.0,
	})
	while _popups.size() > MAX_POPUPS:
		_popups.pop_front()
	queue_redraw()


func get_active_popup_count() -> int:
	return _popups.size()


func set_show_player_ring(enabled: bool) -> void:
	_show_player_ring = enabled
	queue_redraw()


func _draw() -> void:
	if _show_player_ring:
		_draw_player_beat_ring()
	_draw_bottom_rhythm_bar()
	_draw_popups()


func _draw_player_beat_ring() -> void:
	# Anel de referencia estatico bem sutil sob os pes (raio = 26px)
	var segs: int = 20 if _is_web_runtime else 32
	var aa: bool = not _is_web_runtime
	var base_pts: PackedVector2Array = _build_ring(_player_screen_pos, 26.0, segs)
	var near_beat: float = 1.0 - minf(_beat_phase, 1.0 - _beat_phase) * 2.0
	var sweet_spot: float = smoothstep(0.72, 1.0, near_beat)

	var base_col: Color = COLOR_CYAN.lerp(_accent_color, 0.35)
	base_col.a = 0.22 + 0.42 * sweet_spot + 0.16 * _pulse
	draw_polyline(base_pts, base_col, 1.6 + 1.4 * sweet_spot, aa)

	# Anel convergente vindo de 60px ate 26px ao longo do beat_phase
	var conv_r: float = lerpf(60.0, 26.0, _beat_phase)
	var conv_pts: PackedVector2Array = _build_ring(_player_screen_pos, conv_r, segs)
	var conv_alpha: float = (0.14 + 0.45 * _beat_phase) * (0.65 + 0.35 * sweet_spot)
	var conv_col: Color = _accent_color.lerp(COLOR_CYAN, sweet_spot)
	conv_col.a = clampf(conv_alpha, 0.0, 0.78)
	draw_polyline(conv_pts, conv_col, 1.4 + 0.8 * sweet_spot, aa)


func _draw_bottom_rhythm_bar() -> void:
	var aa: bool = not _is_web_runtime
	var left_x: float = BAR_CENTER.x - BAR_HALF_WIDTH
	var right_x: float = BAR_CENTER.x + BAR_HALF_WIDTH
	var y: float = BAR_CENTER.y

	# Placa estreita de fundo em chumbo + moldura de latao
	var bg_rect: Rect2 = Rect2(left_x - 16.0, y - 13.0, (BAR_HALF_WIDTH + 16.0) * 2.0, 26.0)
	draw_rect(bg_rect, COLOR_LEAD, true)
	draw_rect(bg_rect, Color(COLOR_BRASS.r, COLOR_BRASS.g, COLOR_BRASS.b, 0.42 + 0.25 * _pulse), false, 1.2)

	# Linha central e faixas sutis de janela GREAT / PERFECT
	draw_line(Vector2(left_x, y), Vector2(right_x, y), Color(0.851, 0.643, 0.255, 0.24), 1.5, aa)
	var perfect_px: float = BAR_HALF_WIDTH * (RhythmJudge.WINDOW_PERFECT_MS / 250.0)
	var great_px: float = BAR_HALF_WIDTH * (RhythmJudge.WINDOW_GREAT_MS / 250.0)
	draw_rect(Rect2(BAR_CENTER.x - great_px, y - 4.0, great_px * 2.0, 8.0), Color(0.063, 0.725, 0.506, 0.18), true)
	draw_rect(Rect2(BAR_CENTER.x - perfect_px, y - 5.0, perfect_px * 2.0, 10.0), Color(0.0, 0.898, 1.0, 0.26), true)

	# Dois pulsos simetricos convergindo das extremidades para o centro no tempo da batida
	var dist_to_center: float = (1.0 - _beat_phase) * BAR_HALF_WIDTH
	var pulse_col: Color = _accent_color.lerp(COLOR_CYAN, _beat_phase)
	pulse_col.a = 0.35 + 0.65 * _beat_phase
	for sign_x: float in [-1.0, 1.0]:
		var px: float = BAR_CENTER.x + sign_x * dist_to_center
		draw_line(Vector2(px, y - 8.0), Vector2(px, y + 8.0), pulse_col, 3.0, aa)

	# Marcador do ultimo desvio (EARLY esquerda / LATE direita)
	if _last_hit_flash > 0.02:
		var marker_norm: float = clampf(_last_delta_ms / 180.0, -1.0, 1.0)
		var mx: float = BAR_CENTER.x + marker_norm * BAR_HALF_WIDTH
		var m_col: Color = Color(_last_grade_color.r, _last_grade_color.g, _last_grade_color.b, _last_hit_flash)
		draw_circle(Vector2(mx, y), 4.5, m_col)

	# Diamante central da batida (pulsa forte no beat)
	var d_size: float = 7.0 + 4.0 * _pulse
	var diamond: PackedVector2Array = PackedVector2Array([
		Vector2(BAR_CENTER.x, y - d_size),
		Vector2(BAR_CENTER.x + d_size * 0.85, y),
		Vector2(BAR_CENTER.x, y + d_size),
		Vector2(BAR_CENTER.x - d_size * 0.85, y),
	])
	var gem_col: Color = COLOR_CYAN.lerp(_accent_color, 0.35)
	if _last_hit_flash > 0.25:
		gem_col = gem_col.lerp(_last_grade_color, _last_hit_flash * 0.7)
	draw_colored_polygon(diamond, gem_col)
	draw_polyline(PackedVector2Array([diamond[0], diamond[1], diamond[2], diamond[3], diamond[0]]), COLOR_BRASS, 1.3, aa)


func _draw_popups() -> void:
	var font: Font = ThemeDB.fallback_font
	if font == null:
		return

	for item: Dictionary in _popups:
		var age: float = float(item.get("age", 0.0))
		var t: float = clampf(age / POPUP_LIFETIME_SEC, 0.0, 1.0)
		var alpha: float = 1.0 - smoothstep(0.45, 1.0, t)
		var base_pos: Vector2 = item.get("pos", ArenaGeometry.DEFAULT_CENTER) as Vector2
		var rise: float = 34.0 * (1.0 - pow(1.0 - t, 2.0))
		var draw_pos: Vector2 = base_pos + Vector2(0.0, -44.0 - rise)
		var col: Color = item.get("color", COLOR_CYAN) as Color
		var label_text: String = str(item.get("label", ""))
		var sub_text: String = str(item.get("sub", ""))

		var font_size: int = 18 if label_text == RhythmJudge.GRADE_PERFECT else 15
		var text_size: Vector2 = font.get_string_size(label_text, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
		var origin: Vector2 = Vector2(draw_pos.x - text_size.x * 0.5, draw_pos.y)

		# Sombra sutil + texto principal
		draw_string(font, origin + Vector2(1.5, 1.5), label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0.02, 0.02, 0.04, alpha * 0.85))
		draw_string(font, origin, label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(col.r, col.g, col.b, alpha))

		if not sub_text.is_empty():
			var sub_size: Vector2 = font.get_string_size(sub_text, HORIZONTAL_ALIGNMENT_CENTER, -1, 12)
			var sub_origin: Vector2 = Vector2(draw_pos.x - sub_size.x * 0.5, draw_pos.y + 15.0)
			draw_string(font, sub_origin, sub_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(col.r, col.g, col.b, alpha * 0.82))


func _build_ring(center_pt: Vector2, radius_px: float, segments: int) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(segments + 1)
	for i: int in range(segments + 1):
		var angle: float = (TAU * float(i % segments)) / float(segments)
		pts[i] = center_pt + Vector2(cos(angle) * radius_px, sin(angle) * radius_px * _y_scale)
	return pts
