class_name PrismaEnemy
extends Node2D

## Inimigo Ranged PRISMA (Sprint 6 — Card #3):
## Acopla comportamento orbital e disparos nos onsets sobre o PrismaVisualRig autoral:
## - Mantem orbita periferica na borda do vitral (evita colar no jogador)
## - Abre o diafragma e projeta linha laser Esmeralda em CHARGE_ONSET (1 batida de telegrafia)
## - Dispara PrismProjectile refletivel via Perfect Parry (1 reflexao = 140 dmg -> kill instantaneo!)
## - Estilhaca em cacos 2.5D Esmeralda/Latao no VitralShatterFx ao morrer.

signal projectile_fired(enemy: PrismaEnemy, start_logical: Vector2, dir_logical: Vector2)
signal enemy_damaged(enemy: PrismaEnemy, damage: int, grade: String, is_reflected: bool)
signal enemy_shattered(enemy: PrismaEnemy, enemy_type: String, screen_pos: Vector2, score_value: int, killed_by_reflect: bool)

enum AiState {
	ORBIT,
	CHARGE_ONSET,
	FIRE_RECOIL,
	STUNNED,
	DEAD,
}

const ENEMY_TYPE: String = "PRISMA"
const MAX_HP: int = 140
const HIT_RADIUS: float = 28.0
const BODY_RADIUS: float = 22.0
const PREFERRED_RADIUS_NORM: float = 0.78
const ORBIT_SPEED_RAD: float = 0.44
const FIRE_RECOIL_SEC: float = 0.28
const STUN_DURATION_SEC: float = 0.70
const BEAT_COOLDOWN_BEATS: int = 3
const SCORE_VALUE: int = 250

const COL_INK: Color = Color(0.024, 0.024, 0.044, 0.92)
const COL_EMERALD: Color = Color(0.063, 0.725, 0.506, 1.0)
const COL_BRASS: Color = Color(0.961, 0.824, 0.490, 1.0)

var geometry: ArenaGeometry = ArenaGeometry.new()
var shatter_fx: VitralShatterFx = null
var lighting_rig: CathedralLightingRig = null
var visual_rig: PrismaVisualRig = null
var pbr_material: ShaderMaterial = null

var logical_pos: Vector2 = Vector2(190.0, -70.0)
var aim_dir: Vector2 = Vector2(-1.0, 0.4).normalized()
var ai_state: AiState = AiState.ORBIT
var current_hp: int = MAX_HP
var is_dead: bool = false

var _orbit_angle: float = 0.0
var _orbit_dir: float = 1.0
var _beat_interval_sec: float = 0.50
var _state_timer: float = 0.0
var _charge_duration: float = 0.50
var _beats_until_ready: int = 2
var _armed_shot: bool = false
var _locked_aim_dir: Vector2 = Vector2.LEFT
var _knockback_vel: Vector2 = Vector2.ZERO


func _ready() -> void:
	_ensure_visual_rig()
	_sync_screen_position()


func _exit_tree() -> void:
	if lighting_rig != null and pbr_material != null:
		lighting_rig.unregister_entity_material(pbr_material)


func setup(
	p_geometry: ArenaGeometry,
	spawn_logical: Vector2,
	p_shatter_fx: VitralShatterFx = null,
	p_lighting_rig: CathedralLightingRig = null,
	p_beat_interval_sec: float = 0.50
) -> void:
	if p_geometry != null:
		geometry = p_geometry
	shatter_fx = p_shatter_fx
	lighting_rig = p_lighting_rig
	_beat_interval_sec = clampf(p_beat_interval_sec, 0.32, 0.75)
	logical_pos = geometry.clamp_logical(spawn_logical, BODY_RADIUS)
	_orbit_angle = atan2(logical_pos.y, logical_pos.x)
	_orbit_dir = 1.0 if spawn_logical.x >= 0.0 else -1.0
	current_hp = MAX_HP
	is_dead = false
	ai_state = AiState.ORBIT
	_beats_until_ready = 2
	_armed_shot = false
	_ensure_visual_rig()
	if lighting_rig != null and visual_rig != null and pbr_material == null:
		pbr_material = CathedralLightingRig.create_entity_material(58.0, 74.0, -38.0, 1.0)
		visual_rig.material = pbr_material
		lighting_rig.register_entity_material(pbr_material)
		CathedralLightingRig.attach_foot_occluder(self, 15.0, 7.5)
	_sync_screen_position()


func on_beat(_beat_in_bar: int, strength: float, beat_interval_sec: float = 0.50, target_logical: Vector2 = Vector2.ZERO) -> void:
	if is_dead:
		return
	_beat_interval_sec = clampf(beat_interval_sec, 0.32, 0.75)
	if visual_rig != null:
		visual_rig.pulse_on_beat(strength)

	# REGRA RITMICA: Prisma SO abre carga na batida e SO dispara exatamente na batida seguinte!
	if ai_state == AiState.CHARGE_ONSET:
		_fire_bolt()
		return

	if ai_state == AiState.ORBIT:
		_beats_until_ready = maxi(0, _beats_until_ready - 1)
		if _beats_until_ready <= 0 and (_armed_shot or _beats_until_ready == 0):
			_armed_shot = false
			_begin_charge(target_logical)


func request_onset_charge(_target_logical: Vector2) -> bool:
	if is_dead or ai_state != AiState.ORBIT:
		return false
	# Arma o disparo para abrir a carga exatamente na proxima batida!
	_armed_shot = true
	if _beats_until_ready > 1:
		_beats_until_ready = 1
	return true


func _begin_charge(target_logical: Vector2) -> void:
	ai_state = AiState.CHARGE_ONSET
	_state_timer = 0.0
	_charge_duration = clampf(_beat_interval_sec, 0.42, 0.70)
	var delta_v: Vector2 = target_logical - logical_pos
	_locked_aim_dir = delta_v.normalized() if delta_v.length_squared() > 0.001 else aim_dir
	aim_dir = _locked_aim_dir
	if visual_rig != null:
		visual_rig.aim_line_length_px = clampf(delta_v.length(), 140.0, 290.0)
		visual_rig.set_state(PrismaVisualRig.State.CHARGE_ONSET, 0.0)


func step_enemy(delta: float, knight: PrismaticKnight) -> void:
	if is_dead:
		return
	var safe_delta: float = maxf(delta, 0.0)

	var target_pos: Vector2 = knight.logical_pos if knight != null else Vector2.ZERO
	var to_target: Vector2 = target_pos - logical_pos
	var dist_target: float = to_target.length()
	var dir_to_target: Vector2 = (to_target / dist_target) if dist_target > 0.001 else aim_dir

	if _knockback_vel.length_squared() > 1.0:
		logical_pos += _knockback_vel * safe_delta
		_knockback_vel = _knockback_vel.lerp(Vector2.ZERO, clampf(safe_delta * 10.0, 0.0, 1.0))

	match ai_state:
		AiState.ORBIT:
			aim_dir = dir_to_target
			_orbit_angle += ORBIT_SPEED_RAD * _orbit_dir * safe_delta
			var desired_r: float = geometry.radius * PREFERRED_RADIUS_NORM
			var desired_pos: Vector2 = Vector2(cos(_orbit_angle) * desired_r, sin(_orbit_angle) * desired_r)
			if dist_target < 105.0 and dist_target > 0.001:
				desired_pos -= dir_to_target * 42.0
			logical_pos = logical_pos.lerp(desired_pos, clampf(safe_delta * 2.8, 0.0, 1.0))
		AiState.CHARGE_ONSET:
			_state_timer += safe_delta
			var prog: float = clampf(_state_timer / maxf(_charge_duration, 0.1), 0.0, 1.0)
			if prog < 0.55:
				_locked_aim_dir = dir_to_target
				aim_dir = _locked_aim_dir
			if visual_rig != null:
				visual_rig.charge_progress = prog
				visual_rig.aim_line_length_px = clampf(dist_target, 140.0, 310.0)
		AiState.FIRE_RECOIL:
			_state_timer += safe_delta
			if _state_timer >= FIRE_RECOIL_SEC:
				ai_state = AiState.ORBIT
				_state_timer = 0.0
				_beats_until_ready = BEAT_COOLDOWN_BEATS
				if visual_rig != null:
					visual_rig.set_state(PrismaVisualRig.State.IDLE, 0.0)
		AiState.STUNNED:
			_state_timer += safe_delta
			if _state_timer >= STUN_DURATION_SEC:
				ai_state = AiState.ORBIT
				_state_timer = 0.0
				_beats_until_ready = 2
				if visual_rig != null:
					visual_rig.set_state(PrismaVisualRig.State.IDLE, 0.0)

	logical_pos = geometry.clamp_logical(logical_pos, BODY_RADIUS)
	_orbit_angle = atan2(logical_pos.y, logical_pos.x)
	_sync_screen_position()
	if visual_rig != null:
		visual_rig.y_scale = geometry.y_scale
		visual_rig.update_rig(aim_dir, safe_delta)
	queue_redraw()


func try_receive_attack(
	origin_logical: Vector2,
	attack_aim_dir: Vector2,
	reach_px: float,
	half_arc_rad: float,
	judgment: Dictionary
) -> Dictionary:
	if is_dead:
		return {"hit": false}

	var to_me: Vector2 = logical_pos - origin_logical
	var dist: float = to_me.length()
	if dist > reach_px + HIT_RADIUS:
		return {"hit": false}

	var norm_aim: Vector2 = attack_aim_dir.normalized() if attack_aim_dir.length_squared() > 0.001 else Vector2(0.0, -1.0)
	var in_arc: bool = dist <= (HIT_RADIUS + 18.0)
	if not in_arc and dist > 0.001:
		var cos_ang: float = clampf(norm_aim.dot(to_me / dist), -1.0, 1.0)
		in_arc = acos(cos_ang) <= (half_arc_rad + 0.24)
	if not in_arc:
		return {"hit": false}

	var grade: String = str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT))
	var dmg: int = 100 if grade == RhythmJudge.GRADE_PERFECT else (75 if grade == RhythmJudge.GRADE_GREAT else 35)
	var kb_dir: Vector2 = (to_me / dist) if dist > 0.001 else norm_aim
	var killed: bool = apply_damage(dmg, grade, kb_dir * 220.0, false)
	return {
		"hit": true,
		"damage": dmg,
		"killed": killed,
		"enemy_type": ENEMY_TYPE,
		"bonus_score": 50 if grade == RhythmJudge.GRADE_PERFECT else (30 if grade == RhythmJudge.GRADE_GREAT else 10),
	}


func apply_damage(damage: int, grade: String, knockback_vec: Vector2, is_reflected: bool) -> bool:
	if is_dead:
		return false
	var applied: int = maxi(0, damage)
	current_hp = maxi(0, current_hp - applied)
	_knockback_vel = knockback_vec
	if visual_rig != null:
		visual_rig.set_state(PrismaVisualRig.State.HURT, 0.0)
	if shatter_fx != null:
		shatter_fx.spawn_shatter(position, PrismaVisualRig.get_shatter_palette(), 9 if is_reflected else 6, 0.9, 34.0)
	enemy_damaged.emit(self, applied, grade, is_reflected)

	if current_hp <= 0:
		_trigger_death(is_reflected)
		return true

	if is_reflected or grade == RhythmJudge.GRADE_PERFECT:
		ai_state = AiState.STUNNED
		_state_timer = 0.0
	queue_redraw()
	return false


func get_ai_state_name() -> String:
	match ai_state:
		AiState.CHARGE_ONSET:
			return "CHARGE_ONSET"
		AiState.FIRE_RECOIL:
			return "FIRE_RECOIL"
		AiState.STUNNED:
			return "STUNNED"
		AiState.DEAD:
			return "DEAD"
		_:
			return "ORBIT"


func _fire_bolt() -> void:
	ai_state = AiState.FIRE_RECOIL
	_state_timer = 0.0
	_knockback_vel = -_locked_aim_dir * 120.0
	if visual_rig != null:
		visual_rig.set_state(PrismaVisualRig.State.FIRE, 1.0)
	projectile_fired.emit(self, logical_pos + _locked_aim_dir * 24.0, _locked_aim_dir)


func _trigger_death(killed_by_reflect: bool) -> void:
	is_dead = true
	ai_state = AiState.DEAD
	if shatter_fx != null:
		shatter_fx.spawn_shatter(position, PrismaVisualRig.get_shatter_palette(), 24, 1.18, 38.0)
	enemy_shattered.emit(self, ENEMY_TYPE, position, SCORE_VALUE, killed_by_reflect)


func _ensure_visual_rig() -> void:
	if visual_rig != null:
		return
	var existing: Node = get_node_or_null("PrismaVisualRig")
	if existing is PrismaVisualRig:
		visual_rig = existing as PrismaVisualRig
	else:
		visual_rig = PrismaVisualRig.new()
		visual_rig.name = "PrismaVisualRig"
		add_child(visual_rig)
	visual_rig.y_scale = geometry.y_scale


func _sync_screen_position() -> void:
	position = geometry.logical_to_screen(logical_pos)


func _draw() -> void:
	if is_dead or current_hp >= MAX_HP:
		return
	var ratio: float = clampf(float(current_hp) / float(MAX_HP), 0.0, 1.0)
	var bar_w: float = 36.0
	var bar_h: float = 4.0
	var top_left: Vector2 = Vector2(-bar_w * 0.5, -80.0)
	draw_rect(Rect2(top_left - Vector2(1.0, 1.0), Vector2(bar_w + 2.0, bar_h + 2.0)), COL_INK, true)
	draw_rect(Rect2(top_left, Vector2(bar_w * ratio, bar_h)), COL_BRASS if ai_state == AiState.STUNNED else COL_EMERALD, true)
