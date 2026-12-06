class_name ShardEnemy
extends Node2D

## Inimigo Melee SHARD (Sprint 6 — Card #2):
## Acopla logica de combate ritmico sobre o ShardVisualRig autoral:
## - Perseguicao ritmica pela arena circular (ArenaGeometry)
## - Telegrafia obrigatoria de 1 batida antes do bote (cone Rubi/Ambar no piso)
## - Estocada cortante resolvida contra Orfeu (PERFECT_PARRY atordoa + contra-dano + feixe)
## - Knockback, flash de impacto, micro-lascas e estilhacamento 2.5D total ao morrer.

signal enemy_damaged(enemy: ShardEnemy, damage: int, grade: String, is_counter: bool)
signal enemy_shattered(enemy: ShardEnemy, enemy_type: String, screen_pos: Vector2, score_value: int, killed_by_parry: bool)
signal lunge_resolved(enemy: ShardEnemy, outcome: String)

enum AiState {
	CHASE,
	TELEGRAPH,
	LUNGE,
	STUNNED,
	RECOVER,
	DEAD,
}

const ENEMY_TYPE: String = "SHARD"
const MAX_HP: int = 160
const HIT_RADIUS: float = 26.0
const BODY_RADIUS: float = 20.0
const CHASE_SPEED: float = 114.0
const ENGAGE_RANGE_PX: float = 114.0
const LUNGE_SPEED: float = 385.0
const LUNGE_DURATION_SEC: float = 0.22
const LUNGE_DAMAGE: int = 12
const PARRY_COUNTER_DAMAGE: int = 90
const STUN_DURATION_SEC: float = 0.95
const RECOVER_DURATION_SEC: float = 0.34
const BEAT_COOLDOWN_BEATS: int = 2
const SCORE_VALUE: int = 200

const COL_INK: Color = Color(0.024, 0.024, 0.044, 0.92)
const COL_RUBY: Color = Color(0.957, 0.247, 0.369, 1.0)
const COL_AMBER: Color = Color(0.961, 0.620, 0.043, 1.0)
const COL_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)

var geometry: ArenaGeometry = ArenaGeometry.new()
var shatter_fx: VitralShatterFx = null
var lighting_rig: CathedralLightingRig = null
var visual_rig: ShardVisualRig = null
var pbr_material: ShaderMaterial = null

var logical_pos: Vector2 = Vector2(160.0, -80.0)
var aim_dir: Vector2 = Vector2(-1.0, 0.5).normalized()
var ai_state: AiState = AiState.CHASE
var current_hp: int = MAX_HP
var is_dead: bool = false

var _beat_interval_sec: float = 0.50
var _state_timer: float = 0.0
var _telegraph_duration: float = 0.50
var _lunge_dir: Vector2 = Vector2(0.0, 1.0)
var _lunge_hit_checked: bool = false
var _beats_until_ready: int = 1
var _armed_attack: bool = false
var _knockback_vel: Vector2 = Vector2.ZERO
var _beat_hop_vel: Vector2 = Vector2.ZERO
var _strafe_sign: float = 1.0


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
	_strafe_sign = 1.0 if spawn_logical.x >= 0.0 else -1.0
	current_hp = MAX_HP
	is_dead = false
	ai_state = AiState.CHASE
	_beats_until_ready = 1
	_armed_attack = false
	_ensure_visual_rig()
	if lighting_rig != null and visual_rig != null and pbr_material == null:
		pbr_material = CathedralLightingRig.create_entity_material(46.0, 66.0, -30.0, 1.0)
		visual_rig.material = pbr_material
		lighting_rig.register_entity_material(pbr_material)
		CathedralLightingRig.attach_foot_occluder(self, 14.0, 7.5)
	_sync_screen_position()


func on_beat(_beat_in_bar: int, strength: float, beat_interval_sec: float = 0.50, target_logical: Vector2 = Vector2.ZERO) -> void:
	if is_dead:
		return
	_beat_interval_sec = clampf(beat_interval_sec, 0.32, 0.75)
	if visual_rig != null:
		visual_rig.pulse_on_beat(strength)

	# REGRA RITMICA: Shard SO telegrafa na batida e SO da o bote na batida seguinte!
	if ai_state == AiState.TELEGRAPH:
		_begin_lunge()
		return

	if ai_state == AiState.CHASE:
		_beats_until_ready = maxi(0, _beats_until_ready - 1)
		var dist_t: float = logical_pos.distance_to(target_logical)
		if (_armed_attack or dist_t <= ENGAGE_RANGE_PX + 12.0) and _beats_until_ready <= 0:
			_armed_attack = false
			_begin_telegraph(target_logical)
		else:
			_beat_hop_vel = aim_dir * 62.0


func request_telegraph_attack(_target_logical: Vector2) -> bool:
	if is_dead or ai_state != AiState.CHASE:
		return false
	# Arma o ataque para entrar em TELEGRAPH exatamente na proxima batida!
	_armed_attack = true
	_beats_until_ready = 0
	return true


func step_enemy(delta: float, knight: PrismaticKnight) -> void:
	if is_dead:
		return
	var safe_delta: float = maxf(delta, 0.0)

	var target_pos: Vector2 = knight.logical_pos if knight != null else Vector2.ZERO
	var to_target: Vector2 = target_pos - logical_pos
	var dist_target: float = to_target.length()
	var dir_to_target: Vector2 = (to_target / dist_target) if dist_target > 0.001 else aim_dir

	# Aplica knockback e impulso ritmico amortecidos
	if _knockback_vel.length_squared() > 1.0:
		logical_pos += _knockback_vel * safe_delta
		_knockback_vel = _knockback_vel.lerp(Vector2.ZERO, clampf(safe_delta * 11.0, 0.0, 1.0))
	if _beat_hop_vel.length_squared() > 1.0:
		logical_pos += _beat_hop_vel * safe_delta
		_beat_hop_vel = _beat_hop_vel.lerp(Vector2.ZERO, clampf(safe_delta * 9.0, 0.0, 1.0))

	match ai_state:
		AiState.CHASE:
			aim_dir = dir_to_target
			var perp: Vector2 = Vector2(-dir_to_target.y, dir_to_target.x) * _strafe_sign
			var move_dir: Vector2 = (dir_to_target + perp * 0.24).normalized()
			if dist_target > 68.0:
				logical_pos += move_dir * (CHASE_SPEED * safe_delta)
		AiState.TELEGRAPH:
			_state_timer += safe_delta
			var prog: float = clampf(_state_timer / maxf(_telegraph_duration, 0.1), 0.0, 1.0)
			# Acompanha o jogador apenas nos primeiros 40% da batida de aviso, depois trava o cone!
			if prog < 0.40:
				_lunge_dir = dir_to_target
				aim_dir = _lunge_dir
			if visual_rig != null:
				visual_rig.telegraph_progress = prog
		AiState.LUNGE:
			_state_timer += safe_delta
			logical_pos += _lunge_dir * (LUNGE_SPEED * safe_delta)
			if not _lunge_hit_checked and knight != null and not knight.is_defeated:
				var hit_dist: float = logical_pos.distance_to(knight.logical_pos)
				if hit_dist <= HIT_RADIUS + PrismaticKnight.BODY_RADIUS + 6.0:
					_lunge_hit_checked = true
					_resolve_lunge_impact(knight)
			if not is_dead and ai_state == AiState.LUNGE and _state_timer >= LUNGE_DURATION_SEC:
				ai_state = AiState.RECOVER
				_state_timer = 0.0
				_beats_until_ready = BEAT_COOLDOWN_BEATS
				if visual_rig != null:
					visual_rig.set_state(ShardVisualRig.State.IDLE, 0.0)
		AiState.STUNNED:
			_state_timer += safe_delta
			if _state_timer >= STUN_DURATION_SEC:
				ai_state = AiState.CHASE
				_state_timer = 0.0
				_beats_until_ready = 1
				if visual_rig != null:
					visual_rig.set_state(ShardVisualRig.State.IDLE, 0.0)
		AiState.RECOVER:
			aim_dir = dir_to_target
			_state_timer += safe_delta
			if _state_timer >= RECOVER_DURATION_SEC:
				ai_state = AiState.CHASE
				_state_timer = 0.0

	logical_pos = geometry.clamp_logical(logical_pos, BODY_RADIUS)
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
	var kb_strength: float = 290.0 if grade == RhythmJudge.GRADE_PERFECT else (210.0 if grade == RhythmJudge.GRADE_GREAT else 120.0)
	var killed: bool = apply_damage(dmg, grade, kb_dir * kb_strength, false)
	return {
		"hit": true,
		"damage": dmg,
		"killed": killed,
		"enemy_type": ENEMY_TYPE,
		"bonus_score": 45 if grade == RhythmJudge.GRADE_PERFECT else (25 if grade == RhythmJudge.GRADE_GREAT else 10),
	}


func apply_damage(damage: int, grade: String, knockback_vec: Vector2, is_counter: bool) -> bool:
	if is_dead:
		return false
	var applied: int = maxi(0, damage)
	current_hp = maxi(0, current_hp - applied)
	_knockback_vel = knockback_vec
	if visual_rig != null:
		visual_rig.set_state(ShardVisualRig.State.HURT, 0.0)
	if shatter_fx != null:
		var chips: int = 8 if (grade == RhythmJudge.GRADE_PERFECT or is_counter) else 5
		shatter_fx.spawn_shatter(position, ShardVisualRig.get_shatter_palette(), chips, 0.85, 26.0)
	enemy_damaged.emit(self, applied, grade, is_counter)

	if current_hp <= 0:
		_trigger_death(is_counter)
		return true

	# Interrompe ataque em curso em PERFECT ou contra-ataque de Parry
	if is_counter or grade == RhythmJudge.GRADE_PERFECT:
		ai_state = AiState.STUNNED
		_state_timer = 0.0 if is_counter else (STUN_DURATION_SEC * 0.55)
	queue_redraw()
	return false


func get_ai_state_name() -> String:
	match ai_state:
		AiState.TELEGRAPH:
			return "TELEGRAPH"
		AiState.LUNGE:
			return "LUNGE"
		AiState.STUNNED:
			return "STUNNED"
		AiState.RECOVER:
			return "RECOVER"
		AiState.DEAD:
			return "DEAD"
		_:
			return "CHASE"


func _begin_telegraph(target_logical: Vector2) -> void:
	ai_state = AiState.TELEGRAPH
	_state_timer = 0.0
	_telegraph_duration = clampf(_beat_interval_sec, 0.38, 0.65)
	var delta_v: Vector2 = target_logical - logical_pos
	_lunge_dir = delta_v.normalized() if delta_v.length_squared() > 0.001 else aim_dir
	aim_dir = _lunge_dir
	if visual_rig != null:
		visual_rig.telegraph_reach_px = ENGAGE_RANGE_PX
		visual_rig.set_state(ShardVisualRig.State.TELEGRAPH, 0.0)


func _begin_lunge() -> void:
	ai_state = AiState.LUNGE
	_state_timer = 0.0
	_lunge_hit_checked = false
	if visual_rig != null:
		visual_rig.set_state(ShardVisualRig.State.STRIKE, 1.0)


func _resolve_lunge_impact(knight: PrismaticKnight) -> void:
	var outcome: String = knight.consume_incoming_hit(logical_pos, LUNGE_DAMAGE)
	lunge_resolved.emit(self, outcome)
	if outcome == "PERFECT_PARRY":
		var away: Vector2 = (logical_pos - knight.logical_pos).normalized()
		if away.length_squared() < 0.001:
			away = -_lunge_dir
		if shatter_fx != null:
			shatter_fx.spawn_parry_counter_beam(knight.position + Vector2(0.0, -26.0), position + Vector2(0.0, -28.0), COL_CYAN)
		apply_damage(PARRY_COUNTER_DAMAGE, RhythmJudge.GRADE_PERFECT, away * 360.0, true)
	elif outcome == "BLOCKED" or outcome == "GUARDED":
		_knockback_vel = -_lunge_dir * 220.0
		ai_state = AiState.RECOVER
		_state_timer = 0.0
		_beats_until_ready = BEAT_COOLDOWN_BEATS
		if visual_rig != null:
			visual_rig.set_state(ShardVisualRig.State.IDLE, 0.0)


func _trigger_death(killed_by_parry: bool) -> void:
	is_dead = true
	ai_state = AiState.DEAD
	if shatter_fx != null:
		shatter_fx.spawn_shatter(position, ShardVisualRig.get_shatter_palette(), 22, 1.15, 30.0)
	enemy_shattered.emit(self, ENEMY_TYPE, position, SCORE_VALUE, killed_by_parry)


func _ensure_visual_rig() -> void:
	if visual_rig != null:
		return
	var existing: Node = get_node_or_null("ShardVisualRig")
	if existing is ShardVisualRig:
		visual_rig = existing as ShardVisualRig
	else:
		visual_rig = ShardVisualRig.new()
		visual_rig.name = "ShardVisualRig"
		add_child(visual_rig)
	visual_rig.y_scale = geometry.y_scale


func _sync_screen_position() -> void:
	position = geometry.logical_to_screen(logical_pos)


func _draw() -> void:
	if is_dead or current_hp >= MAX_HP:
		return
	# Mini barra diegetica de HP acima do Shard apenas quando ferido
	var ratio: float = clampf(float(current_hp) / float(MAX_HP), 0.0, 1.0)
	var bar_w: float = 34.0
	var bar_h: float = 4.0
	var top_left: Vector2 = Vector2(-bar_w * 0.5, -72.0)
	draw_rect(Rect2(top_left - Vector2(1.0, 1.0), Vector2(bar_w + 2.0, bar_h + 2.0)), COL_INK, true)
	draw_rect(Rect2(top_left, Vector2(bar_w * ratio, bar_h)), COL_AMBER if ai_state == AiState.STUNNED else COL_RUBY, true)
