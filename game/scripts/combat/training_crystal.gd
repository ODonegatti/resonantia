class_name TrainingCrystal
extends Node2D

## Eco de Cristal (Monolito de Vitral Engastado em Latao — Passe de Arte Passo 2):
## Inspiracao: Hollow Knight (Crystal Peak / Soul Totems) + Transistor (The Process) + Hades (Skelly).
## - Silhueta assimetrica de 8 facetas duras com soldas de chumbo (#07070D) e jaula de latao
## - 3 lascas satelites orbitando em profundidade 3/4 real (atras e a frente do monolito)
## - Rachaduras progressivas em 3 estagios (Intacto -> Trincado -> Critico) + quebra total com
##   VitralShatterFx 2.5D e reforma automatica apos 2 batidas (treino infinito satisfatorio)
## - Telegrafia hard-edge no beat 4 (anel octogonal + 4 setas) e onda facetada no downbeat (beat 1).

signal crystal_struck(damage: int, grade: String, is_counter: bool)
signal crystal_shattered()
signal crystal_reformed()
signal training_wave_resolved(outcome: String)

const COLOR_INK: Color = Color(0.024, 0.024, 0.044, 1.0)
const COLOR_LEAD: Color = Color(0.062, 0.064, 0.098, 0.98)
const COLOR_BRASS: Color = Color(0.851, 0.643, 0.255, 1.0)
const COLOR_BRASS_HI: Color = Color(0.961, 0.824, 0.490, 1.0)
const COLOR_DEEP_VIOLET: Color = Color(0.240, 0.105, 0.460, 1.0)
const COLOR_AMETHYST: Color = Color(0.585, 0.275, 0.910, 1.0)
const COLOR_INDIGO: Color = Color(0.160, 0.155, 0.390, 1.0)
const COLOR_RUBY: Color = Color(0.945, 0.235, 0.365, 1.0)
const COLOR_RUBY_DARK: Color = Color(0.540, 0.095, 0.215, 1.0)
const COLOR_AMBER: Color = Color(0.961, 0.620, 0.043, 1.0)
const COLOR_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COLOR_EMERALD: Color = Color(0.063, 0.725, 0.506, 1.0)
const COLOR_WHITE: Color = Color(0.965, 0.992, 1.0, 1.0)

const DEFAULT_LOGICAL_POS: Vector2 = Vector2(0.0, -78.0)
const HIT_RADIUS: float = 34.0
const MAX_INTEGRITY_HP: int = 400
const REFORM_DELAY_BEATS: int = 2
const WAVE_SPEED_PX_SEC: float = 245.0
const WAVE_MAX_RADIUS: float = 340.0
const WAVE_RING_HALF_THICKNESS: float = 18.0

var geometry: ArenaGeometry = ArenaGeometry.new()
var shatter_fx: VitralShatterFx = null
var logical_pos: Vector2 = DEFAULT_LOGICAL_POS
var crystal_enabled: bool = true
var total_damage_taken: int = 0
var hit_count: int = 0
var current_hp: int = MAX_INTEGRITY_HP
var shatter_count: int = 0

var _elapsed_sec: float = 0.0
var _beat_pulse: float = 0.0
var _hit_flash_timer: float = 0.0
var _hit_flash_color: Color = COLOR_WHITE
var _recoil_offset: Vector2 = Vector2.ZERO
var _telegraph_charge: float = 0.0
var _is_shattered: bool = false
var _reform_beats_left: int = 0
var _reform_flash: float = 0.0
var _waves: Array[Dictionary] = []


var _is_web_runtime: bool = false


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")


func setup(p_geometry: ArenaGeometry) -> void:
	if p_geometry != null:
		geometry = p_geometry
	logical_pos = geometry.clamp_logical(DEFAULT_LOGICAL_POS, 40.0)
	_sync_screen_position()


func bind_shatter_fx(fx: VitralShatterFx) -> void:
	shatter_fx = fx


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
	current_hp = MAX_INTEGRITY_HP
	shatter_count = 0
	_hit_flash_timer = 0.0
	_recoil_offset = Vector2.ZERO
	_telegraph_charge = 0.0
	_is_shattered = false
	_reform_beats_left = 0
	_reform_flash = 0.0
	_waves.clear()
	_sync_screen_position()
	queue_redraw()


func is_shattered() -> bool:
	return _is_shattered


func get_crack_stage() -> int:
	if _is_shattered:
		return 3
	var ratio: float = float(current_hp) / float(MAX_INTEGRITY_HP)
	if ratio <= 0.35:
		return 2
	if ratio <= 0.72:
		return 1
	return 0


func on_beat(beat_in_bar: int, strength: float) -> void:
	if not crystal_enabled:
		return
	_beat_pulse = clampf(strength, 0.25, 1.0)

	if _is_shattered:
		_reform_beats_left -= 1
		if _reform_beats_left <= 0:
			_reform_crystal()
		queue_redraw()
		return

	if beat_in_bar == 4:
		_telegraph_charge = 1.0
	elif beat_in_bar == 1:
		_telegraph_charge = 0.0
		spawn_training_wave()
	queue_redraw()


func spawn_training_wave() -> void:
	if not crystal_enabled or _is_shattered:
		return
	_waves.append({
		"radius": 28.0,
		"resolved": false,
		"color": COLOR_RUBY.lerp(COLOR_AMBER, 0.25),
		"alpha": 0.96,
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
	if not crystal_enabled or _is_shattered:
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

	var did_shatter: bool = _apply_damage(damage, grade, col, norm_aim, false)

	return {
		"hit": true,
		"damage": damage,
		"bonus_score": bonus_score,
		"grade": grade,
		"shattered": did_shatter,
		"screen_pos": position,
	}


func step_crystal(delta: float, knight: PrismaticKnight) -> void:
	if not crystal_enabled:
		return
	var safe_delta: float = maxf(delta, 0.0)
	_elapsed_sec += safe_delta
	_beat_pulse = maxf(0.0, _beat_pulse - safe_delta * 3.8)
	_hit_flash_timer = maxf(0.0, _hit_flash_timer - safe_delta)
	_reform_flash = maxf(0.0, _reform_flash - safe_delta * 3.2)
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
					if shatter_fx != null:
						shatter_fx.spawn_shatter(knight.position, [COLOR_CYAN, COLOR_WHITE, COLOR_AMETHYST], 10, 0.9, 20.0)
						shatter_fx.spawn_parry_counter_beam(knight.position + Vector2(0.0, -26.0), position + Vector2(0.0, -34.0), COLOR_CYAN)
					_apply_damage(150, RhythmJudge.GRADE_PERFECT, COLOR_CYAN, Vector2(0.0, -1.0), true)
				elif outcome == "BLOCKED":
					wave["color"] = COLOR_EMERALD
				training_wave_resolved.emit(outcome)

		if next_r >= WAVE_MAX_RADIUS:
			_waves.remove_at(w_idx)
		w_idx -= 1

	_sync_screen_position()
	queue_redraw()


func _apply_damage(damage: int, grade: String, flash_col: Color, recoil_dir: Vector2, is_counter: bool) -> bool:
	total_damage_taken += damage
	hit_count += 1
	current_hp = maxi(0, current_hp - damage)
	_hit_flash_timer = 0.22 if is_counter else 0.16
	_hit_flash_color = COLOR_WHITE if grade == RhythmJudge.GRADE_PERFECT else flash_col
	_recoil_offset = recoil_dir * (9.5 if grade == RhythmJudge.GRADE_PERFECT else 5.5)

	if shatter_fx != null:
		var chip_palette: Array[Color] = [COLOR_RUBY, COLOR_AMETHYST, flash_col]
		shatter_fx.spawn_shatter(position, chip_palette, 8 if grade == RhythmJudge.GRADE_PERFECT else 5, 0.85, 32.0)

	crystal_struck.emit(damage, grade, is_counter)

	if current_hp <= 0 and not _is_shattered:
		_trigger_full_shatter()
		return true

	queue_redraw()
	return false


func _trigger_full_shatter() -> void:
	_is_shattered = true
	_reform_beats_left = REFORM_DELAY_BEATS
	_telegraph_charge = 0.0
	shatter_count += 1
	if shatter_fx != null:
		shatter_fx.spawn_shatter(
			position,
			[COLOR_RUBY, COLOR_AMETHYST, COLOR_DEEP_VIOLET, COLOR_CYAN, COLOR_BRASS_HI],
			24,
			1.28,
			38.0
		)
	crystal_shattered.emit()
	queue_redraw()


func _reform_crystal() -> void:
	_is_shattered = false
	current_hp = MAX_INTEGRITY_HP
	_reform_flash = 1.0
	_beat_pulse = 1.0
	crystal_reformed.emit()


func _sync_screen_position() -> void:
	position = geometry.logical_to_screen(logical_pos) + Vector2(_recoil_offset.x, _recoil_offset.y * geometry.y_scale)


func _draw() -> void:
	if not crystal_enabled:
		return

	# 1. Ondas ritmicas facetadas em 2 camadas (frente branca-rubi de hitbox + trilha escura de nanquim)
	for wave: Dictionary in _waves:
		var r: float = float(wave.get("radius", 24.0))
		var alpha: float = float(wave.get("alpha", 0.5))
		var col: Color = wave.get("color", COLOR_RUBY) as Color
		var outer_pts: PackedVector2Array = _build_ring(Vector2.ZERO, r, 36)
		var inner_pts: PackedVector2Array = _build_ring(Vector2.ZERO, maxf(6.0, r - 6.0), 36)
		draw_polyline(inner_pts, Color(COLOR_INK.r, COLOR_INK.g, COLOR_INK.b, alpha * 0.82), 5.5, true)
		draw_polyline(outer_pts, Color(col.r, col.g, col.b, alpha * 0.96), 3.6, true)
		draw_polyline(outer_pts, Color(COLOR_WHITE.r, COLOR_WHITE.g, COLOR_WHITE.b, alpha * 0.78), 1.4, true)

	# 2. Telegrafia hard-edge no beat 4 (anel octogonal ambar/rubi contraindo + 4 setas convergentes)
	if _telegraph_charge > 0.05 and not _is_shattered:
		var tele_r: float = lerpf(58.0, 30.0, 1.0 - _beat_pulse)
		var oct_pts: PackedVector2Array = _build_ring(Vector2.ZERO, tele_r, 8)
		var tele_col: Color = COLOR_AMBER.lerp(COLOR_RUBY, 0.45)
		draw_polyline(oct_pts, COLOR_INK, 5.4, true)
		draw_polyline(oct_pts, tele_col, 2.6, true)
		for a_i: int in range(4):
			var ang: float = (PI * 0.5) * float(a_i) + (PI * 0.25)
			var dir_a: Vector2 = Vector2(cos(ang), sin(ang) * geometry.y_scale)
			var perp_a: Vector2 = Vector2(-dir_a.y, dir_a.x).normalized()
			var tip_a: Vector2 = dir_a * (tele_r - 12.0)
			var base_a: Vector2 = dir_a * (tele_r + 6.0)
			var arrow: PackedVector2Array = PackedVector2Array([
				tip_a, base_a + perp_a * 5.0, base_a - perp_a * 5.0
			])
			draw_colored_polygon(arrow, COLOR_WHITE.lerp(tele_col, 0.5))
			_stroke_closed(arrow, COLOR_INK, 1.4)

	# 3. Pedestal/runa no chao (se estilhacado, mostra selo prismatico reunindo energia para reformar!)
	var shadow_pts: PackedVector2Array = _build_ring(Vector2(0.0, 5.0), 26.0, 24)
	draw_colored_polygon(shadow_pts, Color(0.014, 0.014, 0.028, 0.72))

	if _is_shattered:
		var seal_r: float = 22.0 + 6.0 * _beat_pulse
		var seal_pts: PackedVector2Array = _build_ring(Vector2.ZERO, seal_r, 8)
		draw_polyline(seal_pts, Color(COLOR_AMETHYST.r, COLOR_AMETHYST.g, COLOR_AMETHYST.b, 0.55 + 0.35 * _beat_pulse), 2.2, true)
		draw_circle(Vector2(0.0, -4.0), 5.0 + 3.0 * _beat_pulse, Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, 0.75))
		return

	var float_y: float = sin(_elapsed_sec * 3.0) * 5.5 - _beat_pulse * 4.0
	var center_c: Vector2 = Vector2(0.0, -38.0 + float_y)
	var hit_blend: float = clampf(_hit_flash_timer / 0.18, 0.0, 1.0)
	var scale_p: float = 1.0 + 0.07 * _beat_pulse + 0.10 * hit_blend + 0.16 * _reform_flash

	# 4. Lascas satelites ATRAS do monolito (depth-sorting 3/4 real: sin(ang) < 0)
	_draw_orbiting_satellites(center_c, true, hit_blend)

	# 5. Monolito principal assimetrico de 8 facetas duras + jaula de latao
	_draw_reliquary_monolith(center_c, scale_p, hit_blend)

	# 6. Lascas satelites A FRENTE do monolito (sin(ang) >= 0)
	_draw_orbiting_satellites(center_c, false, hit_blend)


func _draw_reliquary_monolith(center_c: Vector2, sc: float, hit_blend: float) -> void:
	# Vertices assimetricos do cristal principal (silhueta gotica pontiaguda, zero losango generico!)
	var v_apex: Vector2 = center_c + Vector2(2.0, -44.0) * sc
	var v_upper_l: Vector2 = center_c + Vector2(-17.0, -21.0) * sc
	var v_upper_r: Vector2 = center_c + Vector2(20.0, -14.0) * sc
	var v_waist_l: Vector2 = center_c + Vector2(-21.0, 4.0) * sc
	var v_waist_r: Vector2 = center_c + Vector2(18.0, 11.0) * sc
	var v_base: Vector2 = center_c + Vector2(-2.0, 32.0) * sc
	var v_core_top: Vector2 = center_c + Vector2(-2.0, -14.0) * sc
	var v_core_bot: Vector2 = center_c + Vector2(1.0, 8.0) * sc

	# 7 facetas solidas de vitral (contraste quente Rubi/Ametista vs Orfeu frio Ciano)
	var f_tl: Color = COLOR_AMETHYST.lerp(_hit_flash_color, hit_blend * 0.88)
	var f_tr: Color = COLOR_RUBY.lerp(_hit_flash_color, hit_blend * 0.90)
	var f_ml: Color = COLOR_DEEP_VIOLET.lerp(_hit_flash_color, hit_blend * 0.80)
	var f_mc: Color = COLOR_RUBY.lerp(COLOR_AMETHYST, 0.35).lerp(_hit_flash_color, hit_blend * 0.92)
	var f_mr: Color = COLOR_RUBY_DARK.lerp(_hit_flash_color, hit_blend * 0.82)
	var f_bl: Color = COLOR_INDIGO.lerp(_hit_flash_color, hit_blend * 0.80)
	var f_br: Color = COLOR_DEEP_VIOLET.lerp(_hit_flash_color, hit_blend * 0.84)

	var facets: Array[PackedVector2Array] = [
		PackedVector2Array([v_apex, v_upper_l, v_core_top]),
		PackedVector2Array([v_apex, v_core_top, v_upper_r]),
		PackedVector2Array([v_upper_l, v_waist_l, v_core_bot, v_core_top]),
		PackedVector2Array([v_core_top, v_core_bot, v_upper_r]),
		PackedVector2Array([v_upper_r, v_core_bot, v_waist_r]),
		PackedVector2Array([v_waist_l, v_base, v_core_bot]),
		PackedVector2Array([v_core_bot, v_base, v_waist_r]),
	]
	var colors: Array[Color] = [f_tl, f_tr, f_ml, f_mc, f_mr, f_bl, f_br]

	for i: int in range(facets.size()):
		draw_colored_polygon(facets[i], colors[i])
		_stroke_closed(facets[i], COLOR_INK, 2.0)

	# Reflexo especular duro em uma faceta (estilo Hollow Knight Crystal Peak)
	var glint_poly: PackedVector2Array = PackedVector2Array([
		v_apex.lerp(v_core_top, 0.18),
		v_apex.lerp(v_upper_r, 0.48),
		v_core_top.lerp(v_upper_r, 0.25),
	])
	draw_colored_polygon(glint_poly, Color(COLOR_WHITE.r, COLOR_WHITE.g, COLOR_WHITE.b, 0.45 + 0.35 * _beat_pulse))

	# Cinturao / Jaula de Latao Envelhecido engastando o monolito (identidade de relicario)
	var collar_bot: PackedVector2Array = PackedVector2Array([
		v_waist_l + Vector2(-3.0, 2.0),
		v_core_bot + Vector2(0.0, 5.0),
		v_waist_r + Vector2(3.0, 0.0),
	])
	draw_polyline(collar_bot, COLOR_INK, 6.2, true)
	draw_polyline(collar_bot, COLOR_BRASS_HI, 3.0, true)

	# Coroa de latao na base inferior do cristal
	var spike_base: PackedVector2Array = PackedVector2Array([
		v_base + Vector2(-7.0, -8.0),
		v_base + Vector2(0.0, 3.0),
		v_base + Vector2(7.0, -7.0),
	])
	draw_polyline(spike_base, COLOR_INK, 5.0, true)
	draw_polyline(spike_base, COLOR_BRASS, 2.4, true)

	# Contorno externo de nanquim grosso (escola Hades / Mignola)
	var outer_sil: PackedVector2Array = PackedVector2Array([
		v_apex, v_upper_r, v_waist_r, v_base, v_waist_l, v_upper_l
	])
	_stroke_closed(outer_sil, COLOR_INK, 3.0)

	# Rachaduras progressivas (estagios 1 e 2) com luz branca/ciano vazando de dentro!
	var crack_stage: int = get_crack_stage()
	if crack_stage >= 1:
		var crack_a: PackedVector2Array = PackedVector2Array([
			v_upper_l.lerp(v_core_top, 0.35),
			v_core_top + Vector2(-3.0, 3.0),
			v_core_bot + Vector2(4.0, -4.0),
			v_waist_r.lerp(v_core_bot, 0.45),
		])
		draw_polyline(crack_a, COLOR_INK, 3.6, true)
		draw_polyline(crack_a, COLOR_WHITE.lerp(COLOR_CYAN, 0.35), 1.4, true)

	if crack_stage >= 2:
		var crack_b: PackedVector2Array = PackedVector2Array([
			v_apex.lerp(v_core_top, 0.45),
			v_core_top + Vector2(2.0, -1.0),
			v_core_bot + Vector2(-4.0, 4.0),
			v_base.lerp(v_waist_l, 0.35),
		])
		var crack_c: PackedVector2Array = PackedVector2Array([
			v_upper_r.lerp(v_core_top, 0.4),
			v_core_top + Vector2(5.0, 6.0),
		])
		draw_polyline(crack_b, COLOR_INK, 4.2, true)
		draw_polyline(crack_b, COLOR_WHITE, 1.9, true)
		draw_polyline(crack_c, COLOR_INK, 3.2, true)
		draw_polyline(crack_c, COLOR_CYAN, 1.4, true)

	# Nucleo luminoso interno (pulsa mais intenso quanto mais perto de quebrar ou telegrafar)
	var core_r: float = (4.5 if crack_stage == 0 else (6.0 if crack_stage == 1 else 7.8)) + 2.2 * _beat_pulse
	var core_col: Color = COLOR_AMBER if _telegraph_charge > 0.1 else (COLOR_WHITE if crack_stage >= 2 else COLOR_CYAN)
	var core_gem: PackedVector2Array = PackedVector2Array([
		v_core_top + Vector2(0.0, -core_r * 1.3),
		v_core_top + Vector2(core_r * 0.85, 0.0),
		v_core_top + Vector2(0.0, core_r * 1.3),
		v_core_top + Vector2(-core_r * 0.85, 0.0),
	])
	draw_colored_polygon(core_gem, core_col)
	_stroke_closed(core_gem, COLOR_INK, 1.6)


func _draw_orbiting_satellites(center_c: Vector2, draw_behind: bool, hit_blend: float) -> void:
	var sat_colors: Array[Color] = [COLOR_RUBY, COLOR_AMETHYST, COLOR_CYAN]
	for idx: int in range(3):
		var ang: float = _elapsed_sec * (1.35 + float(idx) * 0.18) + (TAU * float(idx) / 3.0)
		var is_behind: bool = sin(ang) < 0.0
		if is_behind != draw_behind:
			continue

		var orbit_rx: float = 36.0 + float(idx % 2) * 7.0
		var orbit_ry: float = 13.5
		var bob_y: float = float(idx - 1) * 9.0
		var pos: Vector2 = center_c + Vector2(cos(ang) * orbit_rx, sin(ang) * orbit_ry + bob_y)
		var sz: float = (10.5 if not is_behind else 8.2) + 1.5 * _beat_pulse
		var tilt: float = 0.22 if idx == 0 else (-0.28 if idx == 1 else 0.12)

		var shard: PackedVector2Array = PackedVector2Array([
			pos + Vector2(0.0, -sz * 1.35).rotated(tilt),
			pos + Vector2(sz * 0.58, -sz * 0.10).rotated(tilt),
			pos + Vector2(sz * 0.12, sz * 1.05).rotated(tilt),
			pos + Vector2(-sz * 0.54, sz * 0.15).rotated(tilt),
		])
		var col: Color = sat_colors[idx].lerp(COLOR_WHITE, hit_blend * 0.72)
		if is_behind:
			col = col.darkened(0.28)
		draw_colored_polygon(shard, col)
		draw_line(shard[0], shard[2], COLOR_INK, 1.5, true)
		_stroke_closed(shard, COLOR_INK, 2.0)


func _stroke_closed(poly: PackedVector2Array, color: Color, width: float) -> void:
	if poly.size() < 2:
		return
	var closed: PackedVector2Array = poly.duplicate()
	closed.append(poly[0])
	draw_polyline(closed, color, width, not _is_web_runtime)


func _build_ring(center_pt: Vector2, radius_px: float, segs: int) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(segs + 1)
	for i: int in range(segs + 1):
		var ang: float = (TAU * float(i % segs)) / float(segs)
		pts[i] = center_pt + Vector2(cos(ang) * radius_px, sin(ang) * radius_px * geometry.y_scale)
	return pts
