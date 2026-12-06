class_name TrackProgressBar
extends Control

## Barra de Progresso Musical procedural em estetica Vitral Gotico (Sprint 7 — Card #1):
## - Renderiza os segmentos reais de chart.sections[] nas cores oficiais do Blueprint:
##     CALM (#A855F7), BUILDUP (#10B981), DROP (#F43F5E), COOLDOWN (#00E5FF)
## - Diferencia trecho percorrido (luminoso) vs restante (sombrio) com playhead ciano/ouro
## - Dirty-check estrito para manter 60 FPS no WebGL2 Single-Thread.

const COL_TROUGH: Color = Color(0.045, 0.045, 0.082, 0.95)
const COL_BRASS: Color = Color(0.851, 0.643, 0.255, 0.78)
const COL_CALM: Color = Color(0.659, 0.333, 0.969, 1.0)
const COL_BUILDUP: Color = Color(0.063, 0.725, 0.506, 1.0)
const COL_DROP: Color = Color(0.957, 0.247, 0.369, 1.0)
const COL_COOLDOWN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COL_PLAYHEAD: Color = Color(0.96, 0.99, 1.0, 1.0)

var _sections: Array[Dictionary] = []
var _duration_sec: float = 16.0
var _progress_norm: float = 0.0
var _last_drawn_progress: float = -1.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(428.0, 12.0)


func set_sections(sections_raw: Array, duration_sec: float) -> void:
	_sections.clear()
	_duration_sec = maxf(0.1, duration_sec)
	for sec_item: Variant in sections_raw:
		if sec_item is Dictionary:
			var sec_dict: Dictionary = sec_item as Dictionary
			var start_s: float = clampf(float(sec_dict.get("start_sec", 0.0)), 0.0, _duration_sec)
			var end_s: float = clampf(float(sec_dict.get("end_sec", _duration_sec)), start_s, _duration_sec)
			_sections.append({
				"start_norm": start_s / _duration_sec,
				"end_norm": end_s / _duration_sec,
				"type": str(sec_dict.get("type", "CALM")),
			})
	_last_drawn_progress = -1.0
	queue_redraw()


func set_progress(progress_norm: float) -> void:
	var clamped: float = clampf(progress_norm, 0.0, 1.0)
	if absf(clamped - _last_drawn_progress) < 0.002:
		return
	_progress_norm = clamped
	_last_drawn_progress = clamped
	queue_redraw()


func get_section_count() -> int:
	return _sections.size()


func _draw() -> void:
	var w: float = maxf(size.x, custom_minimum_size.x)
	var h: float = maxf(size.y, custom_minimum_size.y)
	var outer: Rect2 = Rect2(Vector2.ZERO, Vector2(w, h))
	draw_rect(outer, COL_TROUGH, true)

	var inner_x: float = 1.5
	var inner_y: float = 1.5
	var inner_w: float = maxf(1.0, w - 3.0)
	var inner_h: float = maxf(1.0, h - 3.0)
	var playhead_x: float = inner_x + inner_w * _progress_norm

	if _sections.is_empty():
		var fill_w: float = inner_w * _progress_norm
		if fill_w > 0.5:
			draw_rect(Rect2(inner_x, inner_y, fill_w, inner_h), COL_COOLDOWN, true)
	else:
		for seg: Dictionary in _sections:
			var s_norm: float = float(seg.get("start_norm", 0.0))
			var e_norm: float = float(seg.get("end_norm", 1.0))
			var seg_x0: float = inner_x + inner_w * s_norm
			var seg_x1: float = inner_x + inner_w * e_norm
			var seg_w: float = maxf(0.0, seg_x1 - seg_x0)
			if seg_w <= 0.25:
				continue
			var base_col: Color = _color_for_section(str(seg.get("type", "CALM")))
			# Fundo sombrio da secao futura
			draw_rect(
				Rect2(seg_x0, inner_y, seg_w, inner_h),
				Color(base_col.r, base_col.g, base_col.b, 0.24),
				true
			)
			# Trecho ja percorrido em brilho pleno
			var lit_x1: float = minf(seg_x1, playhead_x)
			if lit_x1 > seg_x0 + 0.25:
				draw_rect(
					Rect2(seg_x0, inner_y, lit_x1 - seg_x0, inner_h),
					Color(base_col.r, base_col.g, base_col.b, 0.92),
					true
				)
			# Divisoria de chumbo entre secoes
			if s_norm > 0.005:
				draw_line(
					Vector2(seg_x0, inner_y),
					Vector2(seg_x0, inner_y + inner_h),
					Color(0.02, 0.02, 0.04, 0.92),
					1.5
				)

	# Moldura externa de latao
	draw_rect(outer, COL_BRASS, false, 1.0)

	# Playhead luminoso em diamante/barra vertical
	var marker_x: float = clampf(playhead_x, inner_x, inner_x + inner_w)
	draw_line(Vector2(marker_x, 0.0), Vector2(marker_x, h), COL_PLAYHEAD, 2.2)
	var mid_y: float = h * 0.5
	var diamond: PackedVector2Array = PackedVector2Array([
		Vector2(marker_x, mid_y - 4.0),
		Vector2(marker_x + 3.5, mid_y),
		Vector2(marker_x, mid_y + 4.0),
		Vector2(marker_x - 3.5, mid_y),
	])
	draw_colored_polygon(diamond, COL_PLAYHEAD)


func _color_for_section(sec_type: String) -> Color:
	match sec_type:
		"BUILDUP":
			return COL_BUILDUP
		"DROP":
			return COL_DROP
		"COOLDOWN":
			return COL_COOLDOWN
		_:
			return COL_CALM
