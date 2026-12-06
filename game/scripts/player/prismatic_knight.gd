class_name PrismaticKnight
extends Node2D

## Controlador do protagonista ORFEU (Cavaleiro Prismatico).
## Delega a renderizacao autoral em 4 vistas + fisica de penacho/manto ao OrfeuVisualRig
## e os smear frames / dash ghosts / impact stars ao CombatVfxLayer.
## Mantem 100% da interface publica de combate ritmico (Sprint 5/6) e suporte Teclado+Mouse+PS5.

signal attack_performed(origin_logical: Vector2, aim_dir: Vector2, reach_px: float, half_arc_rad: float, judgment: Dictionary)
signal dash_performed(start_logical: Vector2, dir: Vector2, judgment: Dictionary)
signal shield_activated(judgment: Dictionary, is_perfect_parry: bool)
signal parry_succeeded(is_perfect_parry: bool, source_logical: Vector2)
signal hit_taken(source_logical: Vector2)
signal hp_changed(current_hp: int, max_hp: int, delta_hp: int)
signal knight_defeated()
signal input_mode_changed(new_mode: String)

const COLOR_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COLOR_GUARD_HOLD: Color = Color(0.851, 0.643, 0.255, 1.0)

const BODY_RADIUS: float = 22.0
const MAX_HP: int = 100
const POST_HIT_IFRAMES_SEC: float = 0.65
const GUARD_CHIP_IFRAMES_SEC: float = 0.38
const GUARD_DAMAGE_MULTIPLIER: float = 0.35
const GUARD_MOVE_SPEED_MUL: float = 0.58
const PARRY_HEAL_HP: int = 4
const MOVE_SPEED: float = 280.0
const ACCEL_RATE: float = 2500.0
const FRICTION_RATE: float = 2200.0

const ATTACK_COOLDOWN_SEC: float = 0.14
const ATTACK_VISUAL_DURATION_SEC: float = 0.18
const DASH_COOLDOWN_SEC: float = 0.22
const SHIELD_COOLDOWN_SEC: float = 0.20

var geometry: ArenaGeometry = ArenaGeometry.new()
var rhythm_judge: RhythmJudge = null
var combat_sfx: CombatSfxAudio = null
var visual_rig: OrfeuVisualRig = null
var combat_vfx: CombatVfxLayer = null

var logical_pos: Vector2 = Vector2(0.0, 96.0)
var velocity_logical: Vector2 = Vector2.ZERO
var aim_dir: Vector2 = Vector2(0.0, -1.0)
var input_enabled: bool = true
var input_mode: String = InputBindings.MODE_KEYBOARD_MOUSE
var current_hp: int = MAX_HP
var is_defeated: bool = false
var total_damage_taken: int = 0
var hits_taken_count: int = 0

var _use_mouse_aim: bool = false
var _last_mouse_screen: Vector2 = Vector2.ZERO
var _move_cycle_phase: float = 0.0
var _beat_bob: float = 0.0

var _attack_cooldown: float = 0.0
var _slash_timer: float = 0.0
var _slash_dir: Vector2 = Vector2(0.0, -1.0)
var _slash_reach: float = 110.0
var _slash_half_arc: float = 0.95
var _slash_color: Color = COLOR_CYAN
var _slash_flip: float = 1.0

var _dash_cooldown: float = 0.0
var _dash_timer: float = 0.0
var _dash_duration: float = 0.15
var _dash_velocity: Vector2 = Vector2.ZERO
var _dash_grade: String = RhythmJudge.GRADE_PERFECT
var _iframe_timer: float = 0.0
var _dash_ghost_acc: float = 0.0
var _dash_ghost_index: int = 0

var _shield_cooldown: float = 0.0
var _shield_timer: float = 0.0
var _shield_max_duration: float = 0.24
var _shield_is_perfect_parry: bool = false
var _shield_color: Color = COLOR_CYAN
var _is_holding_guard: bool = false

var _action_flash_timer: float = 0.0
var _action_flash_color: Color = COLOR_CYAN
var _hurt_flash_timer: float = 0.0


func _ready() -> void:
	InputBindings.ensure_default_actions()
	if combat_sfx == null:
		var child_sfx: Node = get_node_or_null("CombatSfxAudio")
		if child_sfx is CombatSfxAudio:
			combat_sfx = child_sfx as CombatSfxAudio
		else:
			combat_sfx = CombatSfxAudio.new()
			combat_sfx.name = "CombatSfxAudio"
			add_child(combat_sfx)

	if visual_rig == null:
		var child_rig: Node = get_node_or_null("OrfeuVisualRig")
		if child_rig is OrfeuVisualRig:
			visual_rig = child_rig as OrfeuVisualRig
		else:
			visual_rig = OrfeuVisualRig.new()
			visual_rig.name = "OrfeuVisualRig"
			add_child(visual_rig)

	_sync_screen_position()
	if visual_rig != null:
		visual_rig.reset_chains(global_position)
		_push_rig_state(0.0)


func setup(p_geometry: ArenaGeometry, p_judge: RhythmJudge) -> void:
	if p_geometry != null:
		geometry = p_geometry
	rhythm_judge = p_judge
	logical_pos = geometry.clamp_logical(logical_pos, BODY_RADIUS)
	_sync_screen_position()
	if visual_rig != null:
		visual_rig.reset_chains(global_position)
		_push_rig_state(0.0)


func bind_vfx_layer(vfx_layer: CombatVfxLayer) -> void:
	combat_vfx = vfx_layer


func get_facing_name() -> String:
	return visual_rig.get_facing_name() if visual_rig != null else "BACK"


func reset_to_spawn() -> void:
	logical_pos = geometry.clamp_logical(Vector2(0.0, 96.0), BODY_RADIUS)
	velocity_logical = Vector2.ZERO
	aim_dir = Vector2(0.0, -1.0)
	_attack_cooldown = 0.0
	_slash_timer = 0.0
	_dash_cooldown = 0.0
	_dash_timer = 0.0
	_iframe_timer = 0.0
	_dash_ghost_acc = 0.0
	_dash_ghost_index = 0
	_shield_cooldown = 0.0
	_shield_timer = 0.0
	_shield_is_perfect_parry = false
	_is_holding_guard = false
	_action_flash_timer = 0.0
	_hurt_flash_timer = 0.0
	current_hp = MAX_HP
	is_defeated = false
	total_damage_taken = 0
	hits_taken_count = 0
	_sync_screen_position()
	if visual_rig != null:
		visual_rig.reset_chains(global_position)
		_push_rig_state(0.0)
	hp_changed.emit(current_hp, MAX_HP, 0)


func pulse_on_beat(strength: float) -> void:
	_beat_bob = clampf(strength, 0.2, 1.0)
	if visual_rig != null:
		visual_rig.trigger_beat_vibration(strength)


func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return

	if InputBindings.is_gamepad_event(event):
		_set_input_mode(InputBindings.MODE_GAMEPAD)
		_use_mouse_aim = false
	elif event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		if mm.position.distance_squared_to(_last_mouse_screen) > 4.0:
			_last_mouse_screen = mm.position
			_use_mouse_aim = true
			_set_input_mode(InputBindings.MODE_KEYBOARD_MOUSE)
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		_last_mouse_screen = mb.position
		_use_mouse_aim = true
		_set_input_mode(InputBindings.MODE_KEYBOARD_MOUSE)
	elif event is InputEventKey:
		_set_input_mode(InputBindings.MODE_KEYBOARD_MOUSE)

	if event.is_action_pressed(InputBindings.ACTION_ATTACK):
		trigger_attack()
	elif event.is_action_pressed(InputBindings.ACTION_DASH):
		trigger_dash(InputBindings.get_move_vector())
	elif event.is_action_pressed(InputBindings.ACTION_SHIELD):
		trigger_shield()


func _process(delta: float) -> void:
	var move_vec: Vector2 = Vector2.ZERO
	if input_enabled:
		move_vec = InputBindings.get_move_vector()
		_update_aim_from_devices(move_vec)
		var shield_down: bool = Input.is_action_pressed(InputBindings.ACTION_SHIELD)
		_is_holding_guard = shield_down and _dash_timer <= 0.0 and _slash_timer <= 0.0 and not is_defeated
	else:
		_is_holding_guard = false
	step_simulation(delta, move_vec)


func set_guard_held(held: bool) -> void:
	_is_holding_guard = held and not is_defeated
	if _is_holding_guard:
		_push_rig_state(0.0)


func is_guard_held() -> bool:
	return _is_holding_guard and not is_defeated


func step_simulation(delta: float, move_input: Vector2, aim_override: Vector2 = Vector2.ZERO) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	if aim_override.length_squared() > 0.001:
		aim_dir = aim_override.normalized()

	_tick_timers(safe_delta)

	if _dash_timer > 0.0:
		logical_pos += _dash_velocity * safe_delta
		_dash_ghost_acc += safe_delta
		if _dash_ghost_acc >= 0.038 and _dash_ghost_index < 3:
			_dash_ghost_acc = 0.0
			if combat_vfx != null and visual_rig != null:
				combat_vfx.spawn_dash_ghost(visual_rig.capture_dash_silhouette_snapshot(), _dash_ghost_index, _dash_grade)
			_dash_ghost_index += 1
	else:
		var clamped_input: Vector2 = move_input.normalized() if move_input.length() > 1.0 else move_input
		var speed_mul: float = GUARD_MOVE_SPEED_MUL if _is_holding_guard else 1.0
		var target_vel: Vector2 = clamped_input * (MOVE_SPEED * speed_mul)
		var rate: float = ACCEL_RATE if clamped_input.length_squared() > 0.001 else FRICTION_RATE
		velocity_logical = velocity_logical.move_toward(target_vel, rate * safe_delta)
		logical_pos += velocity_logical * safe_delta
		if clamped_input.length_squared() > 0.02:
			_move_cycle_phase += safe_delta * 11.5 * clamped_input.length()

	logical_pos = geometry.clamp_logical(logical_pos, BODY_RADIUS)
	_sync_screen_position()
	_push_rig_state(safe_delta)


func trigger_attack(query_song_time_sec: float = -1.0) -> Dictionary:
	if _attack_cooldown > 0.0:
		return {}

	var judgment: Dictionary = _evaluate_with_judge(RhythmJudge.ACTION_ATTACK, query_song_time_sec)
	var grade: String = str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT))
	var col: Color = judgment.get("color", COLOR_CYAN) as Color

	var reach: float = 84.0
	var half_arc_deg: float = 36.0
	var lunge_px: float = 6.0
	if grade == RhythmJudge.GRADE_PERFECT:
		reach = 128.0
		half_arc_deg = 59.0
		lunge_px = 18.0
	elif grade == RhythmJudge.GRADE_GREAT:
		reach = 110.0
		half_arc_deg = 49.0
		lunge_px = 12.0

	_attack_cooldown = ATTACK_COOLDOWN_SEC
	_is_holding_guard = false
	_slash_timer = ATTACK_VISUAL_DURATION_SEC
	_slash_dir = aim_dir.normalized() if aim_dir.length_squared() > 0.001 else Vector2(0.0, -1.0)
	_slash_reach = reach
	_slash_half_arc = deg_to_rad(half_arc_deg)
	_slash_color = col
	_slash_flip = -_slash_flip
	_action_flash_timer = 0.16
	_action_flash_color = col

	logical_pos = geometry.clamp_logical(logical_pos + _slash_dir * lunge_px, BODY_RADIUS)
	_sync_screen_position()

	if visual_rig != null:
		visual_rig.trigger_beat_vibration(1.0 if grade == RhythmJudge.GRADE_PERFECT else 0.55)
		_push_rig_state(0.0)

	if combat_vfx != null:
		combat_vfx.spawn_slash_smear(position, _slash_dir, _slash_reach, _slash_half_arc, grade, col, _slash_flip)

	if combat_sfx != null:
		combat_sfx.play_attack(grade)

	attack_performed.emit(logical_pos, _slash_dir, _slash_reach, _slash_half_arc, judgment)
	return judgment


func trigger_dash(direction_hint: Vector2 = Vector2.ZERO, query_song_time_sec: float = -1.0) -> Dictionary:
	if _dash_cooldown > 0.0:
		return {}

	var judgment: Dictionary = _evaluate_with_judge(RhythmJudge.ACTION_DASH, query_song_time_sec)
	var grade: String = str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT))
	var col: Color = judgment.get("color", COLOR_CYAN) as Color

	var dash_dir: Vector2 = direction_hint.normalized() if direction_hint.length() > 0.1 else aim_dir.normalized()
	if dash_dir.length_squared() < 0.001:
		dash_dir = Vector2(0.0, -1.0)

	var distance_px: float = 104.0
	var duration_sec: float = 0.13
	var iframes_sec: float = 0.0
	if grade == RhythmJudge.GRADE_PERFECT:
		distance_px = 166.0
		duration_sec = 0.15
		iframes_sec = 0.26
	elif grade == RhythmJudge.GRADE_GREAT:
		distance_px = 142.0
		duration_sec = 0.15
		iframes_sec = 0.18

	var start_pos: Vector2 = logical_pos
	_dash_cooldown = DASH_COOLDOWN_SEC
	_is_holding_guard = false
	_dash_duration = duration_sec
	_dash_timer = duration_sec
	_dash_velocity = dash_dir * (distance_px / duration_sec)
	_dash_grade = grade
	_iframe_timer = maxf(_iframe_timer, iframes_sec)
	_dash_ghost_acc = 0.0
	_dash_ghost_index = 0
	_action_flash_timer = 0.18
	_action_flash_color = col
	aim_dir = dash_dir

	if visual_rig != null:
		visual_rig.trigger_dash_stretch(dash_dir)
		_push_rig_state(0.0)
	if combat_vfx != null:
		combat_vfx.spawn_dash_burst(position, dash_dir, col, grade == RhythmJudge.GRADE_PERFECT)
		if visual_rig != null:
			combat_vfx.spawn_dash_ghost(visual_rig.capture_dash_silhouette_snapshot(), 0, grade)
			_dash_ghost_index = 1

	if combat_sfx != null:
		combat_sfx.play_dash(grade)

	dash_performed.emit(start_pos, dash_dir, judgment)
	return judgment


func trigger_shield(query_song_time_sec: float = -1.0) -> Dictionary:
	if _shield_cooldown > 0.0:
		return {}

	var judgment: Dictionary = _evaluate_with_judge(RhythmJudge.ACTION_SHIELD, query_song_time_sec)
	var grade: String = str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT))
	var col: Color = judgment.get("color", COLOR_CYAN) as Color

	var shield_duration: float = 0.0
	var is_perfect_parry: bool = false
	if grade == RhythmJudge.GRADE_PERFECT:
		shield_duration = 0.30
		is_perfect_parry = true
	elif grade == RhythmJudge.GRADE_GREAT:
		shield_duration = 0.26

	_shield_cooldown = SHIELD_COOLDOWN_SEC
	_shield_max_duration = maxf(shield_duration, 0.14)
	_shield_timer = shield_duration
	_shield_is_perfect_parry = is_perfect_parry
	_shield_color = col if shield_duration > 0.0 else COLOR_GUARD_HOLD
	_action_flash_timer = 0.18 if shield_duration > 0.0 else 0.10
	_action_flash_color = _shield_color

	if visual_rig != null:
		_push_rig_state(0.0)
	if combat_sfx != null:
		combat_sfx.play_shield(grade)

	shield_activated.emit(judgment, is_perfect_parry)
	return judgment


func is_invulnerable() -> bool:
	return _iframe_timer > 0.0


func is_shield_active() -> bool:
	return _shield_timer > 0.0


func is_parry_active() -> bool:
	return _shield_timer > 0.0 and _shield_is_perfect_parry


func is_dashing() -> bool:
	return _dash_timer > 0.0


func get_last_dash_grade() -> String:
	return _dash_grade


func get_glow_strength() -> float:
	if is_parry_active():
		return 1.35
	if is_invulnerable() or _slash_timer > 0.0:
		return 1.05
	return 0.55 + 0.28 * _beat_bob


func heal(amount: int) -> int:
	if is_defeated or amount <= 0:
		return 0
	var prev_hp: int = current_hp
	current_hp = mini(MAX_HP, current_hp + amount)
	var healed: int = current_hp - prev_hp
	if healed > 0:
		hp_changed.emit(current_hp, MAX_HP, healed)
	return healed


func consume_incoming_hit(source_logical: Vector2, damage: int = 15) -> String:
	if is_defeated:
		return "DEFEATED"

	if is_parry_active():
		_action_flash_timer = 0.24
		_action_flash_color = COLOR_CYAN
		heal(PARRY_HEAL_HP)
		if visual_rig != null:
			visual_rig.trigger_parry_flare()
		if combat_vfx != null:
			combat_vfx.spawn_impact_star(position + Vector2(0.0, -28.0), COLOR_CYAN, 42.0, true)
		if combat_sfx != null:
			combat_sfx.play_parry_deflect(true)
		parry_succeeded.emit(true, source_logical)
		return "PERFECT_PARRY"

	if is_shield_active():
		if combat_vfx != null:
			combat_vfx.spawn_impact_star(position + Vector2(0.0, -28.0), RhythmJudge.COLOR_GREAT, 24.0, false)
		if combat_sfx != null:
			combat_sfx.play_parry_deflect(false)
		parry_succeeded.emit(false, source_logical)
		return "BLOCKED"

	if is_invulnerable():
		return "DODGED"

	# Guarda sustentada (segurando Botao Direito / Bolinha PS5): reduz 65% do dano sem quebrar combo!
	if is_guard_held():
		var chip_dmg: int = maxi(2, int(round(float(maxi(1, damage)) * GUARD_DAMAGE_MULTIPLIER)))
		_iframe_timer = maxf(_iframe_timer, GUARD_CHIP_IFRAMES_SEC)
		_action_flash_timer = 0.16
		_action_flash_color = COLOR_GUARD_HOLD
		current_hp = maxi(0, current_hp - chip_dmg)
		total_damage_taken += chip_dmg
		if combat_sfx != null:
			combat_sfx.play_parry_deflect(false)
		if combat_vfx != null:
			combat_vfx.spawn_impact_star(position + Vector2(0.0, -26.0), COLOR_GUARD_HOLD, 18.0, false)
		hp_changed.emit(current_hp, MAX_HP, -chip_dmg)
		if current_hp <= 0:
			is_defeated = true
			_is_holding_guard = false
			input_enabled = false
			knight_defeated.emit()
		return "GUARDED"

	var applied_dmg: int = maxi(0, damage)
	_hurt_flash_timer = 0.28
	_iframe_timer = maxf(_iframe_timer, POST_HIT_IFRAMES_SEC)
	current_hp = maxi(0, current_hp - applied_dmg)
	total_damage_taken += applied_dmg
	hits_taken_count += 1
	if rhythm_judge != null:
		rhythm_judge.register_player_hit(applied_dmg)
	if combat_sfx != null:
		combat_sfx.play_player_hurt()
	if combat_vfx != null:
		combat_vfx.spawn_impact_star(position + Vector2(0.0, -26.0), RhythmJudge.COLOR_OFF_BEAT, 20.0, false)
	hp_changed.emit(current_hp, MAX_HP, -applied_dmg)
	hit_taken.emit(source_logical)
	if current_hp <= 0:
		is_defeated = true
		input_enabled = false
		knight_defeated.emit()
	return "HIT"


func _evaluate_with_judge(action_type: String, query_song_time_sec: float) -> Dictionary:
	if rhythm_judge != null:
		return rhythm_judge.evaluate_action(action_type, query_song_time_sec)
	return {
		"action": action_type,
		"grade": RhythmJudge.GRADE_PERFECT,
		"color": COLOR_CYAN,
		"delta_ms": 0.0,
		"abs_delta_ms": 0.0,
		"timing_hint": "ON",
		"power": 1.0,
		"scored": false,
	}


func _update_aim_from_devices(move_vec: Vector2) -> void:
	if input_mode == InputBindings.MODE_GAMEPAD:
		var rstick: Vector2 = InputBindings.get_right_stick_vector()
		if rstick.length_squared() > 0.01:
			aim_dir = rstick.normalized()
			return
		if move_vec.length_squared() > 0.02:
			aim_dir = move_vec.normalized()
		return

	if _use_mouse_aim and get_viewport() != null:
		var mouse_pos: Vector2 = get_global_mouse_position()
		var mouse_logical: Vector2 = geometry.screen_to_logical(mouse_pos)
		var delta_vec: Vector2 = mouse_logical - logical_pos
		if delta_vec.length_squared() > 16.0:
			aim_dir = delta_vec.normalized()
	elif move_vec.length_squared() > 0.02:
		aim_dir = move_vec.normalized()


func _set_input_mode(new_mode: String) -> void:
	if input_mode == new_mode:
		return
	input_mode = new_mode
	input_mode_changed.emit(input_mode)


func _tick_timers(delta: float) -> void:
	_attack_cooldown = maxf(0.0, _attack_cooldown - delta)
	_slash_timer = maxf(0.0, _slash_timer - delta)
	_dash_cooldown = maxf(0.0, _dash_cooldown - delta)
	_dash_timer = maxf(0.0, _dash_timer - delta)
	_iframe_timer = maxf(0.0, _iframe_timer - delta)
	_shield_cooldown = maxf(0.0, _shield_cooldown - delta)
	_shield_timer = maxf(0.0, _shield_timer - delta)
	if _shield_timer <= 0.0:
		_shield_is_perfect_parry = false
	_action_flash_timer = maxf(0.0, _action_flash_timer - delta)
	_hurt_flash_timer = maxf(0.0, _hurt_flash_timer - delta)
	_beat_bob = maxf(0.0, _beat_bob - delta * 4.5)


func _push_rig_state(delta: float) -> void:
	if visual_rig == null:
		return
	var slash_prog: float = -1.0
	if _slash_timer > 0.0:
		slash_prog = 1.0 - clampf(_slash_timer / ATTACK_VISUAL_DURATION_SEC, 0.0, 1.0)
	var timed_shield_ratio: float = clampf(_shield_timer / maxf(0.01, _shield_max_duration), 0.0, 1.0)
	var visual_shield_ratio: float = maxf(timed_shield_ratio, 0.74 if _is_holding_guard else 0.0)
	var visual_shield_col: Color = _shield_color if _shield_timer > 0.0 else COLOR_GUARD_HOLD
	visual_rig.update_rig({
		"aim_dir": aim_dir,
		"velocity_logical": velocity_logical if _dash_timer <= 0.0 else _dash_velocity,
		"y_scale": geometry.y_scale,
		"walk_phase": _move_cycle_phase,
		"beat_pulse": _beat_bob,
		"slash_progress": slash_prog,
		"slash_flip": _slash_flip,
		"slash_color": _slash_color,
		"slash_half_arc": _slash_half_arc,
		"dash_ratio": clampf(_dash_timer / maxf(0.01, _dash_duration), 0.0, 1.0),
		"shield_ratio": visual_shield_ratio,
		"shield_is_perfect_parry": _shield_is_perfect_parry,
		"shield_color": visual_shield_col,
		"flash_ratio": clampf(_action_flash_timer / 0.18, 0.0, 1.0),
		"flash_color": _action_flash_color,
		"hurt_ratio": clampf(_hurt_flash_timer / 0.28, 0.0, 1.0),
	}, delta)


func _sync_screen_position() -> void:
	position = geometry.logical_to_screen(logical_pos)
