class_name EncounterDirector
extends Node2D

## Orquestrador deterministico da Sprint 6 que le EncounterChart JSON v1:
## - Consome events[] ordenados com lookahead de telegraph_sec (selos runicos no piso)
## - Emite spawn_requested, enemy_attack_requested e boss_phase_requested no timestamp exato
## - Executa ondas expansivas ARENA_PULSE com resolucao PERFECT_PARRY / BLOCKED / DODGED / HIT
## - Escaneia onsets[] musicais (onset_triggered) para sincronizar disparos do Prisma
## - Reseta limpo no wrap de loop (on_loop_wrapped) sem duplicar eventos.

signal event_telegraphed(evt: Dictionary)
signal event_triggered(evt: Dictionary)
signal spawn_requested(enemy_type: String, logical_pos: Vector2, evt: Dictionary)
signal enemy_attack_requested(enemy_type: String, logical_pos: Vector2, evt: Dictionary)
signal boss_phase_requested(evt: Dictionary)
signal onset_triggered(onset: Dictionary)
signal arena_pulse_resolved(outcome: String, origin_logical: Vector2)

const COL_INK: Color = Color(0.024, 0.024, 0.044, 0.92)
const COL_SHARD: Color = Color(0.957, 0.165, 0.275, 1.0)
const COL_PRISMA: Color = Color(0.063, 0.725, 0.506, 1.0)
const COL_SERAPH: Color = Color(0.961, 0.620, 0.043, 1.0)
const COL_PULSE_BASS: Color = Color(0.957, 0.145, 0.255, 1.0)
const COL_PULSE_MID: Color = Color(0.985, 0.320, 0.125, 1.0)
const COL_PULSE_HIGH: Color = Color(0.975, 0.460, 0.105, 1.0)
const COL_PULSE_CORE: Color = Color(1.0, 0.80, 0.48, 1.0)
const COL_PULSE: Color = Color(0.957, 0.220, 0.200, 1.0)
const COL_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COL_WHITE: Color = Color(0.965, 0.992, 1.0, 1.0)

const PULSE_SPEED_PX_SEC: float = 210.0
const PULSE_MAX_RADIUS: float = 420.0
const PULSE_RING_HALF_THICKNESS: float = 13.0
const PULSE_DAMAGE: int = 8
const MAX_TELEGRAPH_LOOKAHEAD_SEC: float = 10.5

var geometry: ArenaGeometry = ArenaGeometry.new()
var chart: EncounterChart = null
var active: bool = true

var telegraphed_count: int = 0
var triggered_count: int = 0
var onsets_fired_count: int = 0

var _telegraphed_ids: Dictionary = {}
var _triggered_ids: Dictionary = {}
var _event_scan_idx: int = 0
var _next_onset_idx: int = 0
var _spawn_seals: Array[Dictionary] = []
var _pending_strong_pulses: Array[Dictionary] = []
var _arena_pulses: Array[Dictionary] = []
var _elapsed_sec: float = 0.0
var _had_visuals_last_frame: bool = false
var _is_web_runtime: bool = false


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")


func setup(p_geometry: ArenaGeometry, p_chart: EncounterChart) -> void:
	if p_geometry != null:
		geometry = p_geometry
	chart = p_chart
	reset_director()


func set_chart(p_chart: EncounterChart) -> void:
	chart = p_chart
	reset_director()


func reset_director() -> void:
	_telegraphed_ids.clear()
	_triggered_ids.clear()
	_event_scan_idx = 0
	_next_onset_idx = 0
	_spawn_seals.clear()
	_pending_strong_pulses.clear()
	_arena_pulses.clear()
	telegraphed_count = 0
	triggered_count = 0
	onsets_fired_count = 0
	queue_redraw()


func on_loop_wrapped(_loop_count: int) -> void:
	# Novo loop da faixa: limpa controles por-ciclo preservando ondas ja em voo
	_telegraphed_ids.clear()
	_triggered_ids.clear()
	_event_scan_idx = 0
	_next_onset_idx = 0
	_spawn_seals.clear()
	_pending_strong_pulses.clear()
	queue_redraw()


func on_beat(beat_in_bar: int, _strength: float) -> void:
	# Shockwaves ARENA_PULSE SO podem disparar no toque forte do metronomo (beat_in_bar == 1)!
	if beat_in_bar != 1 or _pending_strong_pulses.is_empty():
		return
	var queued: Array[Dictionary] = _pending_strong_pulses.duplicate(true)
	_pending_strong_pulses.clear()
	for p: Dictionary in queued:
		var origin: Vector2 = p.get("origin", Vector2.ZERO) as Vector2
		var band: String = str(p.get("band", "BASS"))
		var intensity: float = float(p.get("intensity", 0.6))
		_launch_arena_pulse_now(origin, band, intensity)
	queue_redraw()


func get_pending_strong_pulse_count() -> int:
	return _pending_strong_pulses.size()


func get_active_seal_count() -> int:
	return _spawn_seals.size()


func get_active_pulse_count() -> int:
	return _arena_pulses.size()


func queue_strong_beat_pulse(origin_logical: Vector2, band: String, intensity: float) -> void:
	# Arma a shockwave com aviso visual e dispara estritamente no proximo toque forte (beat 1)!
	var clamped_origin: Vector2 = geometry.clamp_logical(origin_logical, 28.0)
	if _pending_strong_pulses.size() >= 2:
		return
	_pending_strong_pulses.append({
		"origin": clamped_origin,
		"band": band,
		"intensity": clampf(intensity, 0.0, 1.0),
		"color": _color_for_band(band),
	})
	queue_redraw()


func spawn_arena_pulse(origin_logical: Vector2, band: String, intensity: float) -> void:
	# Garante regra de ouro: toda shockwave aguarda o toque forte do metronomo (beat 1)
	queue_strong_beat_pulse(origin_logical, band, intensity)


func launch_strong_beat_pulse_now(origin_logical: Vector2, band: String, intensity: float) -> void:
	# Chamado exclusivamente quando ja estamos no toque forte do metronomo (beat_in_bar == 1)
	_launch_arena_pulse_now(origin_logical, band, intensity)


func _launch_arena_pulse_now(origin_logical: Vector2, band: String, intensity: float) -> void:
	var col: Color = _color_for_band(band)
	_arena_pulses.append({
		"origin": geometry.clamp_logical(origin_logical, 28.0),
		"radius": 24.0,
		"speed": PULSE_SPEED_PX_SEC * lerpf(0.92, 1.08, clampf(intensity, 0.0, 1.0)),
		"color": col,
		"resolved": false,
		"alpha": 0.96,
	})
	queue_redraw()


func step_director(song_time_sec: float, delta: float, knight: PrismaticKnight) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	_elapsed_sec += safe_delta

	if active and chart != null:
		_process_chart_events(song_time_sec)
		_process_chart_onsets(song_time_sec)

	_step_spawn_seals(song_time_sec)
	_step_arena_pulses(safe_delta, knight)
	var has_visuals: bool = (not _spawn_seals.is_empty()) or (not _pending_strong_pulses.is_empty()) or (not _arena_pulses.is_empty())
	if has_visuals or _had_visuals_last_frame:
		_had_visuals_last_frame = has_visuals
		queue_redraw()


func get_event_scan_cursor() -> int:
	return _event_scan_idx


func _process_chart_events(song_time_sec: float) -> void:
	var total_events: int = chart.events.size()
	while _event_scan_idx < total_events:
		var head_evt: Dictionary = chart.events[_event_scan_idx]
		var head_id: String = str(head_evt.get("id", "evt_%d" % _event_scan_idx))
		if _triggered_ids.has(head_id):
			_event_scan_idx += 1
		else:
			break

	var lookahead_limit_sec: float = song_time_sec + MAX_TELEGRAPH_LOOKAHEAD_SEC
	for idx: int in range(_event_scan_idx, total_events):
		var evt: Dictionary = chart.events[idx]
		var evt_id: String = str(evt.get("id", "evt_%d" % idx))
		var evt_time: float = float(evt.get("time_sec", 0.0))
		if evt_time > lookahead_limit_sec:
			break
		var tele_sec: float = maxf(0.0, float(evt.get("telegraph_sec", 0.5)))
		var tele_start: float = maxf(0.0, evt_time - tele_sec)

		# 1. Fase de Telegrafia (telegraph_sec antes do evento)
		if tele_sec > 0.001 and not _telegraphed_ids.has(evt_id) and not _triggered_ids.has(evt_id):
			if song_time_sec >= tele_start and song_time_sec < evt_time:
				_telegraphed_ids[evt_id] = true
				telegraphed_count += 1
				_register_telegraph_visual(evt_id, evt, tele_start, evt_time)
				event_telegraphed.emit(evt)

		# 2. Execucao no timestamp exato (ou apos salto de relogio)
		if not _triggered_ids.has(evt_id) and song_time_sec >= evt_time:
			if not _telegraphed_ids.has(evt_id):
				_telegraphed_ids[evt_id] = true
				telegraphed_count += 1
			_triggered_ids[evt_id] = true
			triggered_count += 1
			_remove_seal(evt_id)
			_dispatch_event(evt)
			event_triggered.emit(evt)

	while _event_scan_idx < total_events:
		var tail_evt: Dictionary = chart.events[_event_scan_idx]
		var tail_id: String = str(tail_evt.get("id", "evt_%d" % _event_scan_idx))
		if _triggered_ids.has(tail_id):
			_event_scan_idx += 1
		else:
			break


func _process_chart_onsets(song_time_sec: float) -> void:
	while _next_onset_idx < chart.onsets.size():
		var onset: Dictionary = chart.onsets[_next_onset_idx]
		if float(onset.get("time_sec", 0.0)) <= song_time_sec:
			_next_onset_idx += 1
			onsets_fired_count += 1
			onset_triggered.emit(onset)
		else:
			break


func _register_telegraph_visual(evt_id: String, evt: Dictionary, start_sec: float, end_sec: float) -> void:
	var evt_type: String = str(evt.get("type", ""))
	if evt_type != "SPAWN_ENEMY" and evt_type != "ARENA_PULSE" and evt_type != "BOSS_PHASE":
		return
	var pos_l: Vector2 = _event_to_logical(evt)
	var enemy_type: String = str(evt.get("enemy_type", ""))
	var col: Color = _color_for_event(evt_type, enemy_type, str(evt.get("band", "MID")))
	var max_r: float = 54.0 if evt_type == "BOSS_PHASE" else (42.0 if evt_type == "ARENA_PULSE" else 34.0)
	_spawn_seals.append({
		"id": evt_id,
		"logical_pos": pos_l,
		"start_sec": start_sec,
		"end_sec": maxf(end_sec, start_sec + 0.05),
		"progress": 0.0,
		"color": col,
		"max_r": max_r,
		"is_boss": evt_type == "BOSS_PHASE",
	})


func _dispatch_event(evt: Dictionary) -> void:
	var evt_type: String = str(evt.get("type", ""))
	var enemy_type: String = str(evt.get("enemy_type", ""))
	var pos_l: Vector2 = _event_to_logical(evt)

	match evt_type:
		"SPAWN_ENEMY":
			spawn_requested.emit(enemy_type, pos_l, evt)
		"ENEMY_ATTACK":
			enemy_attack_requested.emit(enemy_type, pos_l, evt)
		"BOSS_PHASE":
			boss_phase_requested.emit(evt)
		"ARENA_PULSE":
			spawn_arena_pulse(pos_l, str(evt.get("band", "BASS")), float(evt.get("intensity", 0.6)))


func _event_to_logical(evt: Dictionary) -> Vector2:
	var angle_deg: float = float(evt.get("angle_deg", 0.0))
	var radius_norm: float = clampf(float(evt.get("radius_norm", 0.75)), 0.0, 0.92)
	var raw_pos: Vector2 = geometry.polar_to_logical(angle_deg, radius_norm)
	return geometry.clamp_logical(raw_pos, 32.0)


func _remove_seal(evt_id: String) -> void:
	var idx: int = _spawn_seals.size() - 1
	while idx >= 0:
		if str(_spawn_seals[idx].get("id", "")) == evt_id:
			_spawn_seals.remove_at(idx)
		idx -= 1


func _step_spawn_seals(song_time_sec: float) -> void:
	var idx: int = _spawn_seals.size() - 1
	while idx >= 0:
		var seal: Dictionary = _spawn_seals[idx]
		var s0: float = float(seal.get("start_sec", 0.0))
		var s1: float = float(seal.get("end_sec", 1.0))
		var prog: float = clampf((song_time_sec - s0) / maxf(s1 - s0, 0.001), 0.0, 1.0)
		seal["progress"] = prog
		if song_time_sec > s1 + 0.12:
			_spawn_seals.remove_at(idx)
		idx -= 1


func _step_arena_pulses(delta: float, knight: PrismaticKnight) -> void:
	var idx: int = _arena_pulses.size() - 1
	while idx >= 0:
		var pulse: Dictionary = _arena_pulses[idx]
		var origin: Vector2 = pulse.get("origin", Vector2.ZERO) as Vector2
		var prev_r: float = float(pulse.get("radius", 0.0))
		var speed: float = float(pulse.get("speed", PULSE_SPEED_PX_SEC))
		var next_r: float = prev_r + speed * delta
		pulse["radius"] = next_r
		pulse["alpha"] = clampf(1.0 - (next_r / PULSE_MAX_RADIUS), 0.0, 1.0)

		if knight != null and not knight.is_defeated and not bool(pulse.get("resolved", false)):
			var dist_k: float = origin.distance_to(knight.logical_pos)
			var crossed: bool = (prev_r <= dist_k + PULSE_RING_HALF_THICKNESS) and (next_r >= dist_k - PULSE_RING_HALF_THICKNESS)
			if crossed:
				pulse["resolved"] = true
				var outcome: String = knight.consume_incoming_hit(origin, PULSE_DAMAGE)
				if outcome == "PERFECT_PARRY":
					pulse["color"] = COL_CYAN
				elif outcome == "BLOCKED":
					pulse["color"] = COL_PRISMA
				arena_pulse_resolved.emit(outcome, origin)

		if next_r >= PULSE_MAX_RADIUS:
			_arena_pulses.remove_at(idx)
		idx -= 1


func _color_for_event(evt_type: String, enemy_type: String, band: String) -> Color:
	if evt_type == "BOSS_PHASE" or enemy_type == "SERAPH_ROSACEA":
		return COL_SERAPH
	if enemy_type == "SHARD":
		return COL_SHARD
	if enemy_type == "PRISMA":
		return COL_PRISMA
	return _color_for_band(band)


func _color_for_band(band: String) -> Color:
	# Shockwaves de dano usam exclusivamente tons quentes de perigo (Carmesim / Escarlate / Brasa),
	# nunca azul/ciano/verde, para diferenciar 100% de cura e parry!
	match band:
		"BASS":
			return COL_PULSE_BASS
		"MID":
			return COL_PULSE_MID
		"HIGH":
			return COL_PULSE_HIGH
		_:
			return COL_PULSE


func _draw() -> void:
	# 1. Selos runicos de telegrafia de spawn/pulso no piso 3/4
	for seal: Dictionary in _spawn_seals:
		var pos_s: Vector2 = geometry.logical_to_screen(seal.get("logical_pos", Vector2.ZERO) as Vector2)
		var prog: float = float(seal.get("progress", 0.0))
		var col: Color = seal.get("color", COL_PULSE) as Color
		var max_r: float = float(seal.get("max_r", 34.0))
		var cur_r: float = lerpf(max_r * 1.45, max_r * 0.62, prog)
		var segs: int = 8 if bool(seal.get("is_boss", false)) else 6
		var rot: float = _elapsed_sec * (2.6 if bool(seal.get("is_boss", false)) else 1.8)

		var fill_pts: PackedVector2Array = _build_ellipse_poly(pos_s, cur_r, cur_r * geometry.y_scale, segs, rot)
		draw_colored_polygon(fill_pts, Color(col.r, col.g, col.b, 0.14 + 0.24 * prog))
		_stroke_closed(fill_pts, COL_INK, 4.2)
		_stroke_closed(fill_pts, Color(col.r, col.g, col.b, 0.72 + 0.28 * prog), 2.2)

		var inner_pts: PackedVector2Array = _build_ellipse_poly(pos_s, max_r * 0.55 * prog, max_r * 0.55 * prog * geometry.y_scale, segs, -rot * 1.4)
		_stroke_closed(inner_pts, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, 0.55 + 0.45 * prog), 1.5)

	# 1b. Selos pulsantes das shockwaves aguardando o proximo toque forte (beat 1)
	for pending: Dictionary in _pending_strong_pulses:
		var pos_w: Vector2 = geometry.logical_to_screen(pending.get("origin", Vector2.ZERO) as Vector2)
		var col_w: Color = pending.get("color", COL_SHARD) as Color
		var beat_wobble: float = 0.5 + 0.5 * sin(_elapsed_sec * 12.0)
		var r_w: float = lerpf(28.0, 40.0, beat_wobble)
		var wait_pts: PackedVector2Array = _build_ellipse_poly(pos_w, r_w, r_w * geometry.y_scale, 8, _elapsed_sec * 2.2)
		draw_colored_polygon(wait_pts, Color(col_w.r, col_w.g, col_w.b, 0.16 + 0.14 * beat_wobble))
		_stroke_closed(wait_pts, COL_INK, 4.0)
		_stroke_closed(wait_pts, Color(col_w.r, col_w.g, col_w.b, 0.85), 2.2)

	# 2. Ondas expansivas facetadas ARENA_PULSE (16 lados em perspectiva 3/4, paleta quente de perigo)
	for pulse: Dictionary in _arena_pulses:
		var pos_p: Vector2 = geometry.logical_to_screen(pulse.get("origin", Vector2.ZERO) as Vector2)
		var r: float = float(pulse.get("radius", 24.0))
		var alpha: float = float(pulse.get("alpha", 1.0))
		var col_p: Color = pulse.get("color", COL_PULSE_BASS) as Color
		var is_parried_ring: bool = col_p == COL_CYAN
		var core_col: Color = COL_WHITE if is_parried_ring else COL_PULSE_CORE
		var ring_pts: PackedVector2Array = _build_ellipse_poly(pos_p, r, r * geometry.y_scale, 16 if _is_web_runtime else 24, _elapsed_sec * 0.4)
		_stroke_closed(ring_pts, Color(COL_INK.r, COL_INK.g, COL_INK.b, alpha * 0.88), 7.2)
		_stroke_closed(ring_pts, Color(col_p.r, col_p.g, col_p.b, alpha * 0.96), 3.8)
		_stroke_closed(ring_pts, Color(core_col.r, core_col.g, core_col.b, alpha * 0.78), 1.5)


func _build_ellipse_poly(center_pt: Vector2, rx: float, ry: float, segs: int, rot: float) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(segs)
	for i: int in range(segs):
		var ang: float = rot + (TAU * float(i)) / float(segs)
		pts[i] = center_pt + Vector2(cos(ang) * rx, sin(ang) * ry)
	return pts


func _stroke_closed(poly: PackedVector2Array, color: Color, width: float) -> void:
	if poly.size() < 2:
		return
	var closed: PackedVector2Array = poly.duplicate()
	closed.append(poly[0])
	draw_polyline(closed, color, width, not _is_web_runtime)
