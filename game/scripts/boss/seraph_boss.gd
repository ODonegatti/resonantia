class_name SeraphBoss
extends Node2D

## Boss SERAFIM DA ROSACEA (Sprint 6 — Card #4):
## Entra nas secoes DROP / CLIMAX via evento BOSS_PHASE do EncounterChart JSON v1.
## Acopla logica monumental de chefe sobre o SeraphVisualRig autoral:
## - Barra de HP no topo da tela (900 HP) + iluminacao solar dinamica no CathedralLightingRig
## - 3 padroes musicais deterministicos com telegrafia clara:
##     0: PATTERN_RADIAL_FAN   (leque simetrico de 5 agulhas Rubi/Ambar refletiveis via Perfect Parry!)
##     1: PATTERN_ROSACEA_PULSE (rajada circular 360 graus de 8 projeteis destrutiveis com a espada / refletiveis!)
##     2: PATTERN_SOLAR_CROSS  (4 feixes solares em cruz/X no piso com telegrafia de 2 batidas)
## - Estilhacamento prismatico monumental em 36 cacos 2.5D ao ser derrotado.

signal boss_bolt_fired(boss: SeraphBoss, start_logical: Vector2, dir_logical: Vector2)
signal boss_pulse_requested(boss: SeraphBoss, origin_logical: Vector2, intensity: float)
signal boss_beam_hit_player(boss: SeraphBoss, outcome: String)
signal boss_damaged(boss: SeraphBoss, damage: int, grade: String, is_counter: bool)
signal boss_shattered(boss: SeraphBoss, enemy_type: String, screen_pos: Vector2, score_value: int, killed_by_counter: bool)
signal boss_retreated(boss: SeraphBoss)

enum BossState {
	ENTERING,
	ACTIVE,
	TELEGRAPH,
	ATTACK_FLARE,
	RETREATING,
	DEFEATED,
}

const PATTERN_RADIAL_FAN: int = 0
const PATTERN_ROSACEA_PULSE: int = 1
const PATTERN_SOLAR_CROSS: int = 2

const ENEMY_TYPE: String = "SERAPH_ROSACEA"
const MAX_HP: int = 900
const HIT_RADIUS: float = 64.0
const SCORE_VALUE: int = 1200
const BOLT_SPEED_PX: float = 195.0
const RING_BOLT_COUNT: int = 8
const BOLT_DAMAGE: int = 10
const BEAM_DAMAGE: int = 14
const PARRY_COUNTER_DAMAGE: int = 120
const HOME_LOGICAL_POS: Vector2 = Vector2(0.0, -148.0)

const COL_INK: Color = Color(0.024, 0.024, 0.044, 0.92)
const COL_RUBY: Color = Color(0.957, 0.247, 0.369, 1.0)
const COL_AMBER: Color = Color(0.961, 0.620, 0.043, 1.0)
const COL_WHITE: Color = Color(0.98, 0.995, 1.0, 1.0)

var geometry: ArenaGeometry = ArenaGeometry.new()
var shatter_fx: VitralShatterFx = null
var lighting_rig: CathedralLightingRig = null
var visual_rig: SeraphVisualRig = null
var pbr_material: ShaderMaterial = null

var logical_pos: Vector2 = HOME_LOGICAL_POS
var boss_state: BossState = BossState.ENTERING
var current_hp: int = MAX_HP
var is_dead: bool = false
var is_retreating: bool = false
var current_section_type: String = "DROP"

var _elapsed_sec: float = 0.0
var _beat_interval_sec: float = 0.50
var _state_timer: float = 0.0
var _telegraph_duration: float = 0.50
var _enter_progress: float = 0.0
var _retreat_progress: float = 0.0
var _beats_since_attack: int = 0
var _telegraph_beats_left: int = 0
var _armed_pattern: int = -1
var _next_pattern_idx: int = 0
var _active_pattern: int = PATTERN_RADIAL_FAN
var _locked_aim_dir: Vector2 = Vector2(0.0, 1.0)
var _solar_cross_angle: float = 0.0
var _ring_angle_offset: float = 0.0
var _solar_beam_hit_checked: bool = false
var _hurt_timer: float = 0.0
var _is_web_runtime: bool = false


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")
	_ensure_visual_rig()
	_sync_screen_position()


func _exit_tree() -> void:
	if lighting_rig != null and pbr_material != null:
		lighting_rig.unregister_entity_material(pbr_material)


func setup(
	p_geometry: ArenaGeometry,
	p_shatter_fx: VitralShatterFx = null,
	p_lighting_rig: CathedralLightingRig = null,
	p_beat_interval_sec: float = 0.50,
	section_type: String = "DROP"
) -> void:
	if p_geometry != null:
		geometry = p_geometry
	shatter_fx = p_shatter_fx
	lighting_rig = p_lighting_rig
	_beat_interval_sec = clampf(p_beat_interval_sec, 0.32, 0.75)
	current_section_type = section_type
	logical_pos = HOME_LOGICAL_POS
	current_hp = MAX_HP
	is_dead = false
	is_retreating = false
	boss_state = BossState.ENTERING
	_enter_progress = 0.0
	_retreat_progress = 0.0
	modulate = Color.WHITE
	_state_timer = 0.0
	_beats_since_attack = 0
	_telegraph_beats_left = 0
	_armed_pattern = -1
	_next_pattern_idx = 0
	_ensure_visual_rig()
	if visual_rig != null:
		visual_rig.wing_span_scale = 0.88
		visual_rig.set_phase(_phase_for_section(section_type))
	if lighting_rig != null and visual_rig != null and pbr_material == null:
		pbr_material = CathedralLightingRig.create_entity_material(320.0, 180.0, 0.0, 2.0)
		visual_rig.material = pbr_material
		lighting_rig.register_entity_material(pbr_material)
	_sync_screen_position()


func set_music_section(section_type: String) -> void:
	current_section_type = section_type
	if not is_dead and boss_state == BossState.ACTIVE and visual_rig != null:
		visual_rig.set_phase(_phase_for_section(section_type))


func request_retreat() -> void:
	if is_dead or boss_state == BossState.RETREATING:
		return
	boss_state = BossState.RETREATING
	is_retreating = true
	_retreat_progress = 0.0
	_armed_pattern = -1
	_telegraph_beats_left = 0
	if visual_rig != null:
		visual_rig.set_phase(SeraphVisualRig.Phase.CALM)


func on_beat(beat_in_bar: int, strength: float, beat_interval_sec: float = 0.50, target_logical: Vector2 = Vector2.ZERO, knight: PrismaticKnight = null) -> void:
	if is_dead or boss_state == BossState.RETREATING:
		return
	_beat_interval_sec = clampf(beat_interval_sec, 0.32, 0.75)
	if visual_rig != null:
		visual_rig.pulse_on_beat(strength)

	# REGRA RITMICA: Serafim SO entra em TELEGRAPH na batida e SO executa o padrao na batida!
	if boss_state == BossState.TELEGRAPH:
		_telegraph_beats_left -= 1
		if _active_pattern == PATTERN_ROSACEA_PULSE:
			# Shockwave do Boss SO dispara no toque forte do metronomo (beat_in_bar == 1)!
			if beat_in_bar == 1 and _telegraph_beats_left <= 0:
				_execute_active_pattern(knight)
		elif _telegraph_beats_left <= 0:
			_execute_active_pattern(knight)
		return

	if boss_state == BossState.ACTIVE:
		_beats_since_attack += 1
		var cadence: int = 3 if current_section_type == "DROP" else 4
		if _armed_pattern >= 0 or _beats_since_attack >= cadence:
			var pat: int = _armed_pattern if _armed_pattern >= 0 else (_next_pattern_idx % 3)
			_armed_pattern = -1
			_begin_pattern_telegraph(target_logical, pat, beat_in_bar)


func request_pattern_attack(_target_logical: Vector2, forced_pattern: int = -1) -> bool:
	if is_dead or boss_state == BossState.RETREATING or (boss_state != BossState.ACTIVE and boss_state != BossState.ENTERING):
		return false
	if boss_state == BossState.ENTERING and _enter_progress < 0.75:
		return false
	# Arma o padrao para iniciar telegrafia estritamente na proxima batida!
	_armed_pattern = forced_pattern if forced_pattern >= 0 else (_next_pattern_idx % 3)
	_beats_since_attack = 99
	return true


func _begin_pattern_telegraph(target_logical: Vector2, pattern_id: int, beat_in_bar: int) -> void:
	boss_state = BossState.TELEGRAPH
	_state_timer = 0.0
	_beats_since_attack = 0
	_active_pattern = pattern_id
	_next_pattern_idx += 1
	if _active_pattern == PATTERN_SOLAR_CROSS:
		_telegraph_beats_left = 2
	elif _active_pattern == PATTERN_ROSACEA_PULSE:
		# Se iniciar em beat 4, dispara ja no proximo beat 1; garante pelo menos 1 batida de aviso
		_telegraph_beats_left = 1 if beat_in_bar == 4 else 1
	else:
		_telegraph_beats_left = 1
	_telegraph_duration = clampf(_beat_interval_sec * float(_telegraph_beats_left), 0.42, 1.35)
	var delta_v: Vector2 = target_logical - logical_pos
	_locked_aim_dir = delta_v.normalized() if delta_v.length_squared() > 0.001 else Vector2(0.0, 1.0)
	_solar_cross_angle = 0.0 if (_next_pattern_idx % 2 == 0) else (PI * 0.25)
	_ring_angle_offset = 0.0 if (_next_pattern_idx % 2 == 0) else (PI / float(RING_BOLT_COUNT))
	_solar_beam_hit_checked = false
	if visual_rig != null:
		visual_rig.set_phase(SeraphVisualRig.Phase.TELEGRAPH)


func step_boss(delta: float, knight: PrismaticKnight) -> void:
	if is_dead:
		return
	var safe_delta: float = maxf(delta, 0.0)
	_elapsed_sec += safe_delta
	_hurt_timer = maxf(0.0, _hurt_timer - safe_delta)

	var target_pos: Vector2 = knight.logical_pos if knight != null else Vector2(0.0, 96.0)
	var look_dir: Vector2 = (target_pos - logical_pos).normalized() if target_pos.distance_to(logical_pos) > 1.0 else Vector2(0.0, 1.0)

	# Flutuacao majestosa no arco superior da arena
	var sway_x: float = sin(_elapsed_sec * 0.85) * 58.0
	var sway_y: float = cos(_elapsed_sec * 1.15) * 14.0
	logical_pos = geometry.clamp_logical(HOME_LOGICAL_POS + Vector2(sway_x, sway_y), 48.0)

	match boss_state:
		BossState.ENTERING:
			_enter_progress = clampf(_enter_progress + safe_delta / 0.65, 0.0, 1.0)
			if _enter_progress >= 1.0:
				boss_state = BossState.ACTIVE
				_state_timer = 0.0
				if visual_rig != null:
					visual_rig.set_phase(_phase_for_section(current_section_type))
		BossState.ACTIVE:
			if _hurt_timer <= 0.0 and visual_rig != null and visual_rig.phase == SeraphVisualRig.Phase.HURT:
				visual_rig.set_phase(_phase_for_section(current_section_type))
		BossState.TELEGRAPH:
			_state_timer += safe_delta
			if _state_timer < _telegraph_duration * 0.50:
				_locked_aim_dir = look_dir
		BossState.ATTACK_FLARE:
			_state_timer += safe_delta
			if _active_pattern == PATTERN_SOLAR_CROSS and not _solar_beam_hit_checked and knight != null and not knight.is_defeated:
				if _is_knight_inside_solar_cross(knight.logical_pos):
					_solar_beam_hit_checked = true
					var outcome: String = knight.consume_incoming_hit(logical_pos, BEAM_DAMAGE)
					boss_beam_hit_player.emit(self, outcome)
					if outcome == "PERFECT_PARRY":
						if shatter_fx != null:
							shatter_fx.spawn_parry_counter_beam(knight.position + Vector2(0.0, -26.0), position + Vector2(0.0, -20.0), Color(0.0, 0.898, 1.0, 1.0))
						apply_damage(PARRY_COUNTER_DAMAGE, RhythmJudge.GRADE_PERFECT, true)
			if not is_dead and _state_timer >= 0.30:
				boss_state = BossState.ACTIVE
				_state_timer = 0.0
				if visual_rig != null:
					visual_rig.set_phase(_phase_for_section(current_section_type))
		BossState.RETREATING:
			_retreat_progress = clampf(_retreat_progress + safe_delta / 0.70, 0.0, 1.0)
			modulate.a = clampf(1.0 - _retreat_progress, 0.0, 1.0)
			if _retreat_progress >= 1.0:
				is_dead = true
				boss_retreated.emit(self)

	_sync_screen_position()
	if visual_rig != null:
		visual_rig.update_rig(look_dir, safe_delta)
	queue_redraw()


func try_receive_attack(
	origin_logical: Vector2,
	attack_aim_dir: Vector2,
	reach_px: float,
	half_arc_rad: float,
	judgment: Dictionary
) -> Dictionary:
	if is_dead or boss_state == BossState.RETREATING:
		return {"hit": false}

	var to_boss: Vector2 = logical_pos - origin_logical
	var dist: float = to_boss.length()
	if dist > reach_px + HIT_RADIUS:
		return {"hit": false}

	var norm_aim: Vector2 = attack_aim_dir.normalized() if attack_aim_dir.length_squared() > 0.001 else Vector2(0.0, -1.0)
	var in_arc: bool = dist <= (HIT_RADIUS + 20.0)
	if not in_arc and dist > 0.001:
		var cos_ang: float = clampf(norm_aim.dot(to_boss / dist), -1.0, 1.0)
		in_arc = acos(cos_ang) <= (half_arc_rad + 0.30)
	if not in_arc:
		return {"hit": false}

	var grade: String = str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT))
	var dmg: int = 100 if grade == RhythmJudge.GRADE_PERFECT else (75 if grade == RhythmJudge.GRADE_GREAT else 35)
	var killed: bool = apply_damage(dmg, grade, false)
	return {
		"hit": true,
		"damage": dmg,
		"killed": killed,
		"enemy_type": ENEMY_TYPE,
		"bonus_score": 65 if grade == RhythmJudge.GRADE_PERFECT else (40 if grade == RhythmJudge.GRADE_GREAT else 15),
	}


func apply_damage(damage: int, grade: String, is_counter: bool) -> bool:
	if is_dead or boss_state == BossState.RETREATING:
		return false
	var applied: int = maxi(0, damage)
	current_hp = maxi(0, current_hp - applied)
	_hurt_timer = 0.20
	if visual_rig != null:
		visual_rig.set_phase(SeraphVisualRig.Phase.HURT)
	if shatter_fx != null:
		shatter_fx.spawn_shatter(position + Vector2(0.0, -18.0), SeraphVisualRig.get_shatter_palette(), 12 if is_counter else 7, 1.05, 42.0)
	boss_damaged.emit(self, applied, grade, is_counter)

	if current_hp <= 0:
		_trigger_death(is_counter)
		return true
	queue_redraw()
	return false


func get_phase_label() -> String:
	if visual_rig != null:
		return visual_rig.get_phase_name()
	return current_section_type


func get_glow_color() -> Color:
	if current_section_type == "DROP" or boss_state == BossState.ATTACK_FLARE:
		return COL_RUBY
	if boss_state == BossState.TELEGRAPH:
		return COL_AMBER
	return Color(0.659, 0.333, 0.969, 1.0)


func _execute_active_pattern(knight: PrismaticKnight) -> void:
	boss_state = BossState.ATTACK_FLARE
	_state_timer = 0.0
	if visual_rig != null:
		visual_rig.set_phase(SeraphVisualRig.Phase.ATTACK)

	match _active_pattern:
		PATTERN_RADIAL_FAN:
			var base_ang: float = atan2(_locked_aim_dir.y, _locked_aim_dir.x)
			# Leque mais aberto e legivel: 5 agulhas no DROP, 3 agulhas nas secoes mais calmas
			var offsets: Array[float] = [-0.42, 0.0, 0.42]
			if current_section_type == "DROP":
				offsets = [-0.72, -0.36, 0.0, 0.36, 0.72]
			for off: float in offsets:
				var d: Vector2 = Vector2(cos(base_ang + off), sin(base_ang + off))
				boss_bolt_fired.emit(self, logical_pos + d * 42.0, d)
		PATTERN_ROSACEA_PULSE:
			# Rajada circular 360 graus de 8 projeteis prismatico-rubis (destrutiveis com a espada e refletiveis via Parry!)
			for k: int in range(RING_BOLT_COUNT):
				var ang: float = _ring_angle_offset + (TAU * float(k) / float(RING_BOLT_COUNT))
				var d_ring: Vector2 = Vector2(cos(ang), sin(ang))
				boss_bolt_fired.emit(self, logical_pos + d_ring * 44.0, d_ring)
		PATTERN_SOLAR_CROSS:
			if knight != null and not knight.is_defeated and _is_knight_inside_solar_cross(knight.logical_pos):
				_solar_beam_hit_checked = true
				var outcome: String = knight.consume_incoming_hit(logical_pos, BEAM_DAMAGE)
				boss_beam_hit_player.emit(self, outcome)
				if outcome == "PERFECT_PARRY":
					if shatter_fx != null:
						shatter_fx.spawn_parry_counter_beam(knight.position + Vector2(0.0, -26.0), position + Vector2(0.0, -20.0), Color(0.0, 0.898, 1.0, 1.0))
					apply_damage(PARRY_COUNTER_DAMAGE, RhythmJudge.GRADE_PERFECT, true)


func _is_knight_inside_solar_cross(knight_logical: Vector2) -> bool:
	var rel: Vector2 = knight_logical - logical_pos
	for k: int in range(4):
		var ang: float = _solar_cross_angle + (PI * 0.5 * float(k))
		var dir_b: Vector2 = Vector2(cos(ang), sin(ang))
		var proj: float = rel.dot(dir_b)
		if proj >= 24.0 and proj <= 460.0:
			var perp_dist: float = absf(rel.x * (-dir_b.y) + rel.y * dir_b.x)
			if perp_dist <= 22.0 + PrismaticKnight.BODY_RADIUS * 0.7:
				return true
	return false


func _trigger_death(killed_by_counter: bool) -> void:
	is_dead = true
	boss_state = BossState.DEFEATED
	if shatter_fx != null:
		shatter_fx.spawn_shatter(position + Vector2(0.0, -18.0), SeraphVisualRig.get_shatter_palette(), 36, 1.45, 56.0)
	boss_shattered.emit(self, ENEMY_TYPE, position, SCORE_VALUE, killed_by_counter)


func _phase_for_section(sec_type: String) -> SeraphVisualRig.Phase:
	match sec_type:
		"DROP":
			return SeraphVisualRig.Phase.DROP_CLIMAX
		"BUILDUP":
			return SeraphVisualRig.Phase.BUILDUP
		_:
			return SeraphVisualRig.Phase.CALM


func _ensure_visual_rig() -> void:
	if visual_rig != null:
		return
	var existing: Node = get_node_or_null("SeraphVisualRig")
	if existing is SeraphVisualRig:
		visual_rig = existing as SeraphVisualRig
	else:
		visual_rig = SeraphVisualRig.new()
		visual_rig.name = "SeraphVisualRig"
		visual_rig.position = Vector2(0.0, -34.0)
		add_child(visual_rig)


func _sync_screen_position() -> void:
	var target_screen: Vector2 = geometry.logical_to_screen(logical_pos)
	var enter_offset_y: float = lerpf(-135.0, 0.0, ease(_enter_progress, -2.0))
	var retreat_offset_y: float = lerpf(0.0, -165.0, ease(_retreat_progress, 2.0)) if is_retreating else 0.0
	position = target_screen + Vector2(0.0, enter_offset_y + retreat_offset_y)


func _draw() -> void:
	if is_dead:
		return
	# Telegrafia circular 360 graus da rajada de 8 projeteis (PATTERN_ROSACEA_PULSE)
	var aa: bool = not _is_web_runtime
	if _active_pattern == PATTERN_ROSACEA_PULSE and boss_state == BossState.TELEGRAPH:
		var rprog: float = clampf(_state_timer / maxf(_telegraph_duration, 0.1), 0.0, 1.0)
		var ring_r: float = lerpf(86.0, 52.0, rprog)
		var ring_segs: int = 20 if _is_web_runtime else 36
		var ring_pts: PackedVector2Array = PackedVector2Array()
		for i: int in range(ring_segs + 1):
			var a: float = (float(i) / float(ring_segs)) * TAU
			ring_pts.append(Vector2(cos(a) * ring_r, sin(a) * ring_r * geometry.y_scale))
		draw_polyline(ring_pts, Color(COL_AMBER.r, COL_AMBER.g, COL_AMBER.b, 0.35 + 0.55 * rprog), 2.2, aa)
		for k: int in range(RING_BOLT_COUNT):
			var ang: float = _ring_angle_offset + (TAU * float(k) / float(RING_BOLT_COUNT))
			var ds: Vector2 = Vector2(cos(ang), sin(ang) * geometry.y_scale).normalized()
			draw_line(ds * 36.0, ds * lerpf(58.0, 96.0, rprog), Color(COL_RUBY.r, COL_RUBY.g, COL_RUBY.b, 0.30 + 0.60 * rprog), 2.2, aa)
			draw_circle(ds * 46.0, 3.6 + 2.2 * rprog, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, 0.55 + 0.45 * rprog))
	# Desenha as faixas de telegrafia / disparo do padrao SOLAR_CROSS no piso 3/4
	if _active_pattern == PATTERN_SOLAR_CROSS and (boss_state == BossState.TELEGRAPH or boss_state == BossState.ATTACK_FLARE):
		var is_firing: bool = boss_state == BossState.ATTACK_FLARE
		var prog: float = clampf(_state_timer / maxf(_telegraph_duration, 0.1), 0.0, 1.0)
		var beam_len: float = 440.0
		var half_w: float = 20.0 if is_firing else lerpf(6.0, 16.0, prog)
		var col: Color = COL_RUBY if is_firing else COL_AMBER
		var alpha_f: float = (1.0 - _state_timer / 0.30) if is_firing else (0.18 + 0.34 * prog)

		for k: int in range(4):
			var ang: float = _solar_cross_angle + (PI * 0.5 * float(k))
			var d_s: Vector2 = Vector2(cos(ang), sin(ang) * geometry.y_scale).normalized()
			var p_s: Vector2 = Vector2(-d_s.y, d_s.x)
			var start_p: Vector2 = d_s * 34.0
			var end_p: Vector2 = d_s * beam_len
			var quad: PackedVector2Array = PackedVector2Array([
				start_p + p_s * half_w,
				end_p + p_s * half_w,
				end_p - p_s * half_w,
				start_p - p_s * half_w,
			])
			draw_colored_polygon(quad, Color(col.r, col.g, col.b, clampf(alpha_f, 0.0, 0.85)))
			if is_firing:
				draw_line(start_p, end_p, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, clampf(alpha_f * 1.2, 0.0, 1.0)), 6.0, aa)
			else:
				draw_line(start_p, end_p, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, 0.55 + 0.45 * prog), 1.8, aa)
