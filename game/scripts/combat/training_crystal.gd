class_name TrainingCrystal
extends Node2D

## Eco de Cristal (alvo ressonante opcional da Sprint 5):
## - Recebe o Golpe Prismatico do Cavaleiro com flash, recuo elastico, particulas e dano ritmico.
## - Telegrafa no beat 4 e dispara uma onda ritmica de treino no downbeat (beat 1) para testar
##   esquiva com Dash (X / Espaco) e Escudo / Perfect Parry (Bola / Clique Dir) antes da Sprint 6.

signal crystal_struck(damage: int, grade: String, is_counter: bool)
signal training_wave_resolved(outcome: String)

const COLOR_LEAD: Color = Color(0.071, 0.071, 0.102, 0.96)
const COLOR_AMETHYST: Color = Color(0.659, 0.333, 0.969, 0.92)
const COLOR_EMERALD: Color = Color(0.063, 0.725, 0.506, 0.92)
const COLOR_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COLOR_RUBY: Color = Color(0.957, 0.247, 0.369, 0.95)
const COLOR_AMBER: Color = Color(0.961, 0.620, 0.043, 0.95)

const DEFAULT_LOGICAL_POS: Vector2 = Vector2(0.0, -78.0)
const HIT_RADIUS: float = 32.0
const WAVE_SPEED_PX_SEC: float = 245.0
const WAVE_MAX_RADIUS: float = 340.0
const WAVE_RING_HALF_THICKNESS: float = 18.0

var geometry: ArenaGeometry = ArenaGeometry.new()
var logical_pos: Vector2 = DEFAULT_LOGICAL_POS
var crystal_enabled: bool = true
var total_damage_taken: int = 0
var hit_count: int = 0

var _elapsed_sec: float = 0.0
var _beat_pulse: float = 0.0
var _hit_flash_timer: float = 0.0
var _hit_flash_color: Color = COLOR_CYAN
var _recoil_offset: Vector2 = Vector2.ZERO
var _telegraph_charge: float = 0.0
var _waves: Array[Dictionary] = []
var _shards: Array[Dictionary] = []


func setup(p_geometry: ArenaGeometry) -> void:
	if p_geometry != null:
		geometry = p_geometry
	logical_pos = geometry.clamp_logical(DEFAULT_LOGICAL_POS, 40.0)
	_sync_screen_position()


func set_crystal_enabled(enabled: bool) -> void:
	crystal_enabled = enabled
	visible = enabled
	if not enabled:
		_waves.clear()
		_telegraph_charge = 0.0
	queue_redraw()


func reset_state() -> void:
	total_damage_taken = 0
	hit_count = 0
	_hit_flash_timer = 0.0
	_recoil_offset = Vector2.ZERO
	_telegraph_charge = 0.0
	_waves.clear()
	_shards.clear()
	_sync_screen_position()
	queue_redraw()


func on_beat(beat_in_bar: int, strength: float) -> void:
	if not crystal_enabled:
		return
	_beat_pulse = clampf(strength, 0.25, 1.0)
	if beat_in_bar == 4:
		# Telegrafia 1 batida antes do downbeat
		_telegraph_charge = 1.0
	elif beat_in_bar == 1:
		_telegraph_charge = 0.0
		spawn_training_wave()
	queue_redraw()


func spawn_training_wave() -> void:
	if not crystal_enabled:
		return
	_waves.append({
		"radius": 26.0,
		"resolved": false,
		"color": COLOR_RUBY.lerp(COLOR_AMBER, 0.35),
		"alpha": 0.92,
	})
	queue_redraw()


func get_active_wave_count() -> int:
	return _waves.size()


func try_receive_attack(
	origin_logical: Vector2,
	aim_dir: Vector2,
	reach_px: float,
	half_arc_rad: float,
	judgment: Dictionary
) -> Dictionary:
	if not crystal_enabled:
		return {"hit": false}

	var to_crystal: Vector2 = logical_pos - origin_logical
	var dist: float = to_crystal.length()
	if dist > reach_px + HIT_RADIUS:
		return {"hit": false}

	var norm_aim: Vector2 = aim_dir.normalized() if aim_dir.length_squared() > 0.001 else Vector2(0.0, -1.0)
	var in_arc: bool = dist <= (HIT_RADIUS + 20.0)
	if not in_arc and dist > 0.001:
		var cos_ang: float = clampf(norm_aim.dot(to_crystal / dist), -1.0, 1.0)
		var angle_diff: float = acos(cos_ang)
		in_arc = angle_diff <= (half_arc_rad + 0.26)

	if not in_arc:
		return {"hit": false}

	var grade: String = str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT))
	var col: Color = judgment.get("color", COLOR_CYAN) as Color
	var damage: int = 35
	var bonus_score: int = 10
	if grade == RhythmJudge.GRADE_PERFECT:
		damage = 100
		bonus_score = 40
	elif grade == RhythmJudge.GRADE_GREAT:
		damage = 75
		bonus_score = 25

	total_damage_taken += damage
	hit_count += 1
	_hit_flash_timer = 0.20
	_hit_flash_color = col
	_recoil_offset = norm_aim * (14.0 if grade == RhythmJudge.GRADE_PERFECT else 8.0)
	_spawn_shards(col, 14 if grade == RhythmJudge.GRADE_PERFECT else 8)
	crystal_struck.emit(damage, grade, false)
	queue_redraw()

	return {
		"hit": true,
		"damage": damage,
		"bonus_score": bonus_score,
		"grade": grade,
		"screen_pos": position,
	}


func step_crystal(delta: float, knight: PrismaticKnight) -> void:
	if not crystal_enabled:
		return
	var safe_delta: float = maxf(delta, 0.0)
	_elapsed_sec += safe_delta
	_beat_pulse = maxf(0.0, _beat_pulse - safe_delta * 3.8)
	_hit_flash_timer = maxf(0.0, _hit_flash_timer - safe_delta)
	_recoil_offset = _recoil_offset.lerp(Vector2.ZERO, clampf(safe_delta * 14.0, 0.0, 1.0))

	# Atualiza ondas ritmicas de treino e checa intersecao com o Cavaleiro
	var w_idx: int = _waves.size() - 1
	while w_idx >= 0:
		var wave: Dictionary = _waves[w_idx]
		var prev_r: float = float(wave.get("radius", 0.0))
		var next_r: float = prev_r + WAVE_SPEED_PX_SEC * safe_delta
		wave["radius"] = next_r
		wave["alpha"] = clampf(1.0 - (next_r / WAVE_MAX_RADIUS), 0.0, 1.0)

		if knight != null and not bool(wave.get("resolved", false)):
			var dist_to_knight: float = logical_pos.distance_to(knight.logical_pos)
			var crossed: bool = (prev_r <= dist_to_knight + WAVE_RING_HALF_THICKNESS) and (next_r >= dist_to_knight - WAVE_RING_HALF_THICKNESS)
			if crossed:
				wave["resolved"] = true
				var outcome: String = knight.consume_incoming_hit(logical_pos)
				if outcome == "PERFECT_PARRY":
					wave["color"] = COLOR_CYAN
					_apply_parry_counter()
				elif outcome == "BLOCKED":
					wave["color"] = COLOR_EMERALD
				training_wave_resolved.emit(outcome)

		if next_r >= WAVE_MAX_RADIUS:
			_waves.remove_at(w_idx)
		w_idx -= 1

	# Atualiza estilhacos de vidro
	var s_idx: int = _shards.size() - 1
	while s_idx >= 0:
		var sh: Dictionary = _shards[s_idx]
		var life: float = float(sh.get("life", 0.0)) - safe_delta
		if life <= 0.0:
			_shards.remove_at(s_idx)
		else:
			sh["life"] = life
			var p: Vector2 = sh.get("pos", Vector2.ZERO) as Vector2
			var v: Vector2 = sh.get("vel", Vector2.ZERO) as Vector2
			sh["pos"] = p + v * safe_delta
			sh["vel"] = v * exp(-safe_delta * 4.5)
			sh["rot"] = float(sh.get("rot", 0.0)) + float(sh.get("spin", 4.0)) * safe_delta
		s_idx -= 1

	_sync_screen_position()
	queue_redraw()


func _apply_parry_counter() -> void:
	total_damage_taken += 150
	hit_count += 1
	_hit_flash_timer = 0.28
	_hit_flash_color = COLOR_CYAN
	_spawn_shards(COLOR_CYAN, 18)
	crystal_struck.emit(150, RhythmJudge.GRADE_PERFECT, true)


func _spawn_shards(color: Color, count: int) -> void:
	for i: int in range(count):
		var ang: float = (TAU * float(i) / float(maxi(1, count))) + fmod(float(i) * 0.61, 0.4)
		var spd: float = 95.0 + float((i * 43) % 145)
		_shards.append({
			"pos": Vector2(0.0, -26.0),
			"vel": Vector2(cos(ang) * spd, sin(ang) * spd * 0.82 - 20.0),
			"color": color.lerp(Color.WHITE, float(i % 3) * 0.18),
			"life": 0.34 + float(i % 4) * 0.06,
			"max_life": 0.52,
			"size": 4.0 + float(i % 3) * 2.2,
			"rot": ang,
			"spin": 5.0 if (i % 2 == 0) else -6.5,
		})


func _sync_screen_position() -> void:
	position = geometry.logical_to_screen(logical_pos) + Vector2(_recoil_offset.x, _recoil_offset.y * geometry.y_scale)


func _draw() -> void:
	if not crystal_enabled:
		return

	# 1. Ondas ritmicas expandindo no plano 3/4 da arena
	for wave: Dictionary in _waves:
		var r: float = float(wave.get("radius", 20.0))
		var alpha: float = float(wave.get("alpha", 0.5))
		var col: Color = wave.get("color", COLOR_RUBY) as Color
		var pts: PackedVector2Array = _build_ring(Vector2.ZERO, r, 48)
		draw_polyline(pts, Color(col.r, col.g, col.b, alpha * 0.35), 8.5, true)
		draw_polyline(pts, Color(col.r, col.g, col.b, alpha * 0.92), 2.8, true)

	# 2. Telegrafia de carga no beat 4 (anel rubi/ambar contraindo antes do downbeat)
	if _telegraph_charge > 0.05:
		var tele_r: float = lerpf(44.0, 26.0, 1.0 - _beat_pulse)
		var tele_pts: PackedVector2Array = _build_ring(Vector2.ZERO, tele_r, 32)
		var tele_col: Color = COLOR_AMBER.lerp(COLOR_RUBY, 0.5)
		tele_col.a = 0.72
		draw_polyline(tele_pts, tele_col, 3.0, true)

	# 3. Sombra e base luminosa sob o cristal
	var shadow_pts: PackedVector2Array = _build_ring(Vector2(0.0, 6.0), 22.0, 24)
	draw_colored_polygon(shadow_pts, Color(0.015, 0.015, 0.032, 0.65))

	var float_y: float = sin(_elapsed_sec * 3.1) * 5.0 - _beat_pulse * 3.5
	var center_c: Vector2 = Vector2(0.0, -28.0 + float_y)
	var hit_blend: float = clampf(_hit_flash_timer / 0.20, 0.0, 1.0)

	# 4. Fragmentos satelites menores orbitando suavemente (fiel ao concept art)
	for side_idx: int in range(2):
		var orbit_ang: float = _elapsed_sec * 1.45 + float(side_idx) * PI
		var sat_pos: Vector2 = center_c + Vector2(cos(orbit_ang) * 32.0, sin(orbit_ang) * 11.0 + 4.0)
		var sat_col: Color = (COLOR_CYAN if side_idx == 0 else COLOR_EMERALD).lerp(Color.WHITE, hit_blend * 0.65)
		var sat_poly: PackedVector2Array = PackedVector2Array([
			sat_pos + Vector2(0.0, -13.0),
			sat_pos + Vector2(6.0, 0.0),
			sat_pos + Vector2(0.0, 11.0),
			sat_pos + Vector2(-6.0, 0.0),
		])
		draw_colored_polygon(sat_poly, sat_col)
		var closed_sat: PackedVector2Array = sat_poly.duplicate()
		closed_sat.append(sat_poly[0])
		draw_polyline(closed_sat, COLOR_LEAD, 1.8, true)

	# 5. Cristal principal multifacetado de vitral
	var scale_pulse: float = 1.0 + 0.09 * _beat_pulse + 0.12 * hit_blend
	var top_pt: Vector2 = center_c + Vector2(0.0, -34.0 * scale_pulse)
	var bot_pt: Vector2 = center_c + Vector2(0.0, 26.0 * scale_pulse)
	var mid_l: Vector2 = center_c + Vector2(-17.0 * scale_pulse, -4.0)
	var mid_r: Vector2 = center_c + Vector2(17.0 * scale_pulse, -4.0)
	var core_pt: Vector2 = center_c + Vector2(0.0, -6.0)

	var c_left: Color = COLOR_AMETHYST.lerp(_hit_flash_color, hit_blend * 0.85)
	var c_right: Color = COLOR_RUBY.lerp(_hit_flash_color, hit_blend * 0.85)
	var c_low_l: Color = COLOR_CYAN.lerp(Color.WHITE, hit_blend * 0.80)
	var c_low_r: Color = COLOR_EMERALD.lerp(_hit_flash_color, hit_blend * 0.85)

	# Aura prismatica atras do cristal
	var aura_col: Color = (_hit_flash_color if hit_blend > 0.1 else COLOR_AMETHYST)
	aura_col.a = 0.22 + 0.25 * _beat_pulse + 0.35 * hit_blend
	draw_circle(center_c, 32.0 * scale_pulse, aura_col)

	draw_colored_polygon(PackedVector2Array([top_pt, mid_l, core_pt]), c_left)
	draw_colored_polygon(PackedVector2Array([top_pt, core_pt, mid_r]), c_right)
	draw_colored_polygon(PackedVector2Array([mid_l, bot_pt, core_pt]), c_low_l)
	draw_colored_polygon(PackedVector2Array([core_pt, bot_pt, mid_r]), c_low_r)

	# Divisorias de chumbo e brilho central
	draw_polyline(PackedVector2Array([top_pt, mid_l, bot_pt, mid_r, top_pt]), COLOR_LEAD, 2.6, true)
	draw_line(top_pt, bot_pt, COLOR_LEAD, 1.8, true)
	draw_line(mid_l, mid_r, COLOR_LEAD, 1.8, true)
	draw_circle(core_pt, 4.5 + 2.0 * _beat_pulse, Color(1.0, 1.0, 1.0, 0.85))

	# 6. Estilhacos prismaticos de impacto
	for sh: Dictionary in _shards:
		var life: float = float(sh.get("life", 0.0))
		var max_life: float = maxf(0.01, float(sh.get("max_life", 0.4)))
		var a: float = clampf(life / max_life, 0.0, 1.0)
		var p: Vector2 = sh.get("pos", Vector2.ZERO) as Vector2
		var sz: float = float(sh.get("size", 5.0)) * (0.4 + 0.6 * a)
		var rot: float = float(sh.get("rot", 0.0))
		var col: Color = sh.get("color", COLOR_CYAN) as Color
		col.a = a
		var tri: PackedVector2Array = PackedVector2Array([
			p + Vector2(cos(rot) * sz, sin(rot) * sz),
			p + Vector2(cos(rot + 2.2) * sz * 0.7, sin(rot + 2.2) * sz * 0.7),
			p + Vector2(cos(rot - 2.2) * sz * 0.7, sin(rot - 2.2) * sz * 0.7),
		])
		draw_colored_polygon(tri, col)


func _build_ring(center_pt: Vector2, radius_px: float, segs: int) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(segs + 1)
	for i: int in range(segs + 1):
		var ang: float = (TAU * float(i % segs)) / float(segs)
		pts[i] = center_pt + Vector2(cos(ang) * radius_px, sin(ang) * radius_px * geometry.y_scale)
	return pts
