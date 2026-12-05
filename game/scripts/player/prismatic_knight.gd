class_name PrismaticKnight
extends Node2D

## Cavaleiro Prismatico 100% procedural (silhueta abissal #06060B com contorno neon Ciano #00E5FF,
## escudo geometrico e lamina prismatica).
## Suporta movimento 8 direcoes no espaco logico circular da ArenaGeometry, mira twin-stick
## (Mouse ou Controle PS5 DualSense), Golpe Prismatico, Dash Ritmico com i-frames e
## Escudo / Perfect Parry sincronizados ao RhythmJudge.

signal attack_performed(origin_logical: Vector2, aim_dir: Vector2, reach_px: float, half_arc_rad: float, judgment: Dictionary)
signal dash_performed(start_logical: Vector2, dir: Vector2, judgment: Dictionary)
signal shield_activated(judgment: Dictionary, is_perfect_parry: bool)
signal parry_succeeded(is_perfect_parry: bool, source_logical: Vector2)
signal hit_taken(source_logical: Vector2)
signal input_mode_changed(new_mode: String)

const COLOR_BODY_FILL: Color = Color(0.028, 0.032, 0.058, 0.98)
const COLOR_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COLOR_CYAN_GLOW: Color = Color(0.0, 0.898, 1.0, 0.34)
const COLOR_BLADE_CORE: Color = Color(0.88, 0.98, 1.0, 0.98)
const COLOR_BLADE_HILT: Color = Color(0.659, 0.333, 0.969, 0.92)
const COLOR_SHADOW: Color = Color(0.015, 0.015, 0.030, 0.62)

const BODY_RADIUS: float = 22.0
const MOVE_SPEED: float = 280.0
const ACCEL_RATE: float = 2500.0
const FRICTION_RATE: float = 2200.0

const ATTACK_COOLDOWN_SEC: float = 0.14
const ATTACK_VISUAL_DURATION_SEC: float = 0.19
const DASH_COOLDOWN_SEC: float = 0.22
const SHIELD_COOLDOWN_SEC: float = 0.20

var geometry: ArenaGeometry = ArenaGeometry.new()
var rhythm_judge: RhythmJudge = null
var combat_sfx: CombatSfxAudio = null

var logical_pos: Vector2 = Vector2(0.0, 96.0)
var velocity_logical: Vector2 = Vector2.ZERO
var aim_dir: Vector2 = Vector2(0.0, -1.0)
var input_enabled: bool = true
var input_mode: String = InputBindings.MODE_KEYBOARD_MOUSE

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
var _dash_color: Color = COLOR_CYAN
var _iframe_timer: float = 0.0
var _afterimages: Array[Dictionary] = []
var _afterimage_spawn_acc: float = 0.0

var _shield_cooldown: float = 0.0
var _shield_timer: float = 0.0
var _shield_max_duration: float = 0.24
var _shield_is_perfect_parry: bool = false
var _shield_color: Color = COLOR_CYAN

var _action_flash_timer: float = 0.0
var _action_flash_color: Color = COLOR_CYAN
var _hurt_flash_timer: float = 0.0
var _sparks: Array[Dictionary] = []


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
	_sync_screen_position()


func setup(p_geometry: ArenaGeometry, p_judge: RhythmJudge) -> void:
	if p_geometry != null:
		geometry = p_geometry
	rhythm_judge = p_judge
	logical_pos = geometry.clamp_logical(logical_pos, BODY_RADIUS)
	_sync_screen_position()


func reset_to_spawn() -> void:
	logical_pos = geometry.clamp_logical(Vector2(0.0, 96.0), BODY_RADIUS)
	velocity_logical = Vector2.ZERO
	aim_dir = Vector2(0.0, -1.0)
	_attack_cooldown = 0.0
	_slash_timer = 0.0
	_dash_cooldown = 0.0
	_dash_timer = 0.0
	_iframe_timer = 0.0
	_shield_cooldown = 0.0
	_shield_timer = 0.0
	_shield_is_perfect_parry = false
	_action_flash_timer = 0.0
	_hurt_flash_timer = 0.0
	_afterimages.clear()
	_sparks.clear()
	_sync_screen_position()
	queue_redraw()


func pulse_on_beat(strength: float) -> void:
	_beat_bob = clampf(strength, 0.2, 1.0)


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
	step_simulation(delta, move_vec)


func step_simulation(delta: float, move_input: Vector2, aim_override: Vector2 = Vector2.ZERO) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	if aim_override.length_squared() > 0.001:
		aim_dir = aim_override.normalized()

	_tick_timers(safe_delta)

	if _dash_timer > 0.0:
		logical_pos += _dash_velocity * safe_delta
		_afterimage_spawn_acc += safe_delta
		if _afterimage_spawn_acc >= 0.025:
			_afterimage_spawn_acc = 0.0
			_afterimages.append({
				"screen_pos": geometry.logical_to_screen(logical_pos),
				"aim_dir": aim_dir,
				"color": _dash_color,
				"alpha": 0.52,
			})
	else:
		var clamped_input: Vector2 = move_input.normalized() if move_input.length() > 1.0 else move_input
		var target_vel: Vector2 = clamped_input * MOVE_SPEED
		var rate: float = ACCEL_RATE if clamped_input.length_squared() > 0.001 else FRICTION_RATE
		velocity_logical = velocity_logical.move_toward(target_vel, rate * safe_delta)
		logical_pos += velocity_logical * safe_delta
		if clamped_input.length_squared() > 0.02:
			_move_cycle_phase += safe_delta * 11.0 * clamped_input.length()

	logical_pos = geometry.clamp_logical(logical_pos, BODY_RADIUS)
	_sync_screen_position()
	queue_redraw()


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
	_spawn_sparks(_slash_dir * (reach * 0.68), col, 12 if grade == RhythmJudge.GRADE_PERFECT else 7)

	if combat_sfx != null:
		combat_sfx.play_attack(grade)

	attack_performed.emit(logical_pos, _slash_dir, _slash_reach, _slash_half_arc, judgment)
	queue_redraw()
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
	_dash_duration = duration_sec
	_dash_timer = duration_sec
	_dash_velocity = dash_dir * (distance_px / duration_sec)
	_dash_color = col
	_iframe_timer = maxf(_iframe_timer, iframes_sec)
	_afterimage_spawn_acc = 0.0
	_action_flash_timer = 0.18
	_action_flash_color = col
	aim_dir = dash_dir

	_spawn_sparks(-dash_dir * 14.0, col, 10 if grade == RhythmJudge.GRADE_PERFECT else 6)
	if combat_sfx != null:
		combat_sfx.play_dash(grade)

	dash_performed.emit(start_pos, dash_dir, judgment)
	queue_redraw()
	return judgment


func trigger_shield(query_song_time_sec: float = -1.0) -> Dictionary:
	if _shield_cooldown > 0.0:
		return {}

	var judgment: Dictionary = _evaluate_with_judge(RhythmJudge.ACTION_SHIELD, query_song_time_sec)
	var grade: String = str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT))
	var col: Color = judgment.get("color", COLOR_CYAN) as Color

	var shield_duration: float = 0.11
	var is_perfect_parry: bool = false
	if grade == RhythmJudge.GRADE_PERFECT:
		shield_duration = 0.24
		is_perfect_parry = true
	elif grade == RhythmJudge.GRADE_GREAT:
		shield_duration = 0.20

	_shield_cooldown = SHIELD_COOLDOWN_SEC
	_shield_max_duration = shield_duration
	_shield_timer = shield_duration
	_shield_is_perfect_parry = is_perfect_parry
	_shield_color = col
	_action_flash_timer = 0.18
	_action_flash_color = col

	if combat_sfx != null:
		combat_sfx.play_shield(grade)

	shield_activated.emit(judgment, is_perfect_parry)
	queue_redraw()
	return judgment


func is_invulnerable() -> bool:
	return _iframe_timer > 0.0


func is_shield_active() -> bool:
	return _shield_timer > 0.0


func is_parry_active() -> bool:
	return _shield_timer > 0.0 and _shield_is_perfect_parry


func is_dashing() -> bool:
	return _dash_timer > 0.0


func get_glow_strength() -> float:
	var base_glow: float = 0.55
	if is_parry_active():
		return 1.35
	if is_invulnerable() or _slash_timer > 0.0:
		return 1.05
	return base_glow + 0.28 * _beat_bob


func consume_incoming_hit(source_logical: Vector2) -> String:
	if is_parry_active():
		_spawn_sparks(Vector2.ZERO, COLOR_CYAN, 16)
		_action_flash_timer = 0.24
		_action_flash_color = COLOR_CYAN
		if combat_sfx != null:
			combat_sfx.play_parry_deflect(true)
		parry_succeeded.emit(true, source_logical)
		return "PERFECT_PARRY"

	if is_shield_active():
		_spawn_sparks(Vector2.ZERO, RhythmJudge.COLOR_GREAT, 10)
		if combat_sfx != null:
			combat_sfx.play_parry_deflect(false)
		parry_succeeded.emit(false, source_logical)
		return "BLOCKED"

	if is_invulnerable():
		return "DODGED"

	_hurt_flash_timer = 0.28
	_spawn_sparks(Vector2.ZERO, RhythmJudge.COLOR_OFF_BEAT, 10)
	hit_taken.emit(source_logical)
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
		var mouse_pos: Vector2 = get_viewport().get_mouse_position()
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

	var a_idx: int = _afterimages.size() - 1
	while a_idx >= 0:
		var img: Dictionary = _afterimages[a_idx]
		var alpha: float = float(img.get("alpha", 0.0)) - delta * 2.8
		if alpha <= 0.02:
			_afterimages.remove_at(a_idx)
		else:
			img["alpha"] = alpha
		a_idx -= 1

	var s_idx: int = _sparks.size() - 1
	while s_idx >= 0:
		var sp: Dictionary = _sparks[s_idx]
		var life: float = float(sp.get("life", 0.0)) - delta
		if life <= 0.0:
			_sparks.remove_at(s_idx)
		else:
			sp["life"] = life
			var pos_v: Vector2 = sp.get("pos", Vector2.ZERO) as Vector2
			var vel_v: Vector2 = sp.get("vel", Vector2.ZERO) as Vector2
			sp["pos"] = pos_v + vel_v * delta
			sp["vel"] = vel_v * exp(-delta * 6.5)
		s_idx -= 1


func _spawn_sparks(local_origin: Vector2, color: Color, count: int) -> void:
	for i: int in range(count):
		var angle: float = (TAU * float(i) / float(maxi(1, count))) + fmod(float(i) * 0.73, 0.45)
		var speed: float = 90.0 + float((i * 37) % 130)
		_sparks.append({
			"pos": Vector2(local_origin.x, local_origin.y * geometry.y_scale) + Vector2(0.0, -18.0),
			"vel": Vector2(cos(angle) * speed, sin(angle) * speed * 0.85),
			"color": color,
			"life": 0.24 + float(i % 3) * 0.06,
			"max_life": 0.36,
			"size": 2.2 + float(i % 3) * 0.9,
		})


func _sync_screen_position() -> void:
	position = geometry.logical_to_screen(logical_pos)


func _draw() -> void:
	# 1. Afterimages de Dash em coordenadas locais relativas a posicao atual
	for img: Dictionary in _afterimages:
		var rel: Vector2 = (img.get("screen_pos", position) as Vector2) - position
		var col: Color = img.get("color", COLOR_CYAN) as Color
		col.a = float(img.get("alpha", 0.3))
		_draw_knight_silhouette(rel, col, Color(col.r, col.g, col.b, col.a * 0.22), false)

	# 2. Sombra eliptica no piso
	var shadow_pts: PackedVector2Array = _build_ellipse(Vector2(0.0, 4.0), 21.0, 11.0, 24)
	draw_colored_polygon(shadow_pts, COLOR_SHADOW)

	# 3. Arco do Golpe Prismatico (slash sweep em 3/4)
	if _slash_timer > 0.0:
		_draw_slash_arc()

	# 4. Corpo principal do Cavaleiro Prismatico (fiel ao concept art)
	var walk_bob: float = sin(_move_cycle_phase) * 2.2 if velocity_logical.length() > 15.0 else 0.0
	var beat_lift: float = -_beat_bob * 2.5
	var body_offset: Vector2 = Vector2(0.0, walk_bob + beat_lift)

	var outline_col: Color = COLOR_CYAN
	if _hurt_flash_timer > 0.0:
		outline_col = RhythmJudge.COLOR_OFF_BEAT
	elif _action_flash_timer > 0.0:
		outline_col = COLOR_CYAN.lerp(_action_flash_color, 0.72)

	# Halo externo neon ciano sutil
	_draw_knight_silhouette(body_offset, Color(outline_col.r, outline_col.g, outline_col.b, 0.28), Color(0, 0, 0, 0), true)
	# Corpo preenchido abissal + contorno neon principal
	_draw_knight_silhouette(body_offset, outline_col, COLOR_BODY_FILL, false)

	# 5. Lamina Prismatica rotacionada para aim_dir
	_draw_prismatic_blade(body_offset)

	# 6. Domo hexagonal do Escudo / Perfect Parry
	if _shield_timer > 0.0:
		_draw_shield_dome(body_offset)

	# 7. Faiscas prismaticas
	for sp: Dictionary in _sparks:
		var life: float = float(sp.get("life", 0.0))
		var max_life: float = maxf(0.01, float(sp.get("max_life", 0.3)))
		var alpha: float = clampf(life / max_life, 0.0, 1.0)
		var col: Color = sp.get("color", COLOR_CYAN) as Color
		col.a = alpha
		draw_circle(sp.get("pos", Vector2.ZERO) as Vector2, float(sp.get("size", 2.5)) * alpha, col)


func _draw_knight_silhouette(offset: Vector2, outline_col: Color, fill_col: Color, is_halo: bool) -> void:
	var line_w: float = 5.5 if is_halo else 2.2
	var facing_sign: float = -1.0 if aim_dir.x < -0.15 else 1.0

	# Pernas / base em postura de guarda
	var body_poly: PackedVector2Array = PackedVector2Array([
		offset + Vector2(-11.0 * facing_sign, 2.0),
		offset + Vector2(-7.0 * facing_sign, -13.0),
		offset + Vector2(-13.0 * facing_sign, -22.0), # ombreira traseira
		offset + Vector2(-9.0 * facing_sign, -32.0),
		offset + Vector2(-4.0 * facing_sign, -36.0),
		offset + Vector2(0.0, -45.0),                  # crista do elmo gotico
		offset + Vector2(5.0 * facing_sign, -36.0),
		offset + Vector2(11.0 * facing_sign, -30.0),   # ombreira frontal
		offset + Vector2(9.0 * facing_sign, -14.0),
		offset + Vector2(12.0 * facing_sign, 2.0),
		offset + Vector2(5.0 * facing_sign, 2.0),
		offset + Vector2(1.0 * facing_sign, -10.0),
		offset + Vector2(-4.0 * facing_sign, 2.0),
	])
	if fill_col.a > 0.01:
		draw_colored_polygon(body_poly, fill_col)
	var closed_body: PackedVector2Array = body_poly.duplicate()
	closed_body.append(body_poly[0])
	draw_polyline(closed_body, outline_col, line_w, true)

	# Viseira luminosa do elmo
	if not is_halo:
		draw_line(
			offset + Vector2(1.0 * facing_sign, -35.0),
			offset + Vector2(6.5 * facing_sign, -34.0),
			COLOR_BLADE_CORE,
			2.0,
			true
		)

	# Escudo heraldico geometrico no lado oposto a espada
	var shield_x: float = -14.0 * facing_sign
	var shield_poly: PackedVector2Array = PackedVector2Array([
		offset + Vector2(shield_x - 5.0 * facing_sign, -30.0),
		offset + Vector2(shield_x + 5.0 * facing_sign, -27.0),
		offset + Vector2(shield_x + 4.0 * facing_sign, -12.0),
		offset + Vector2(shield_x - 3.0 * facing_sign, -6.0),
		offset + Vector2(shield_x - 8.0 * facing_sign, -16.0),
	])
	if fill_col.a > 0.01:
		draw_colored_polygon(shield_poly, fill_col)
	var closed_shield: PackedVector2Array = shield_poly.duplicate()
	closed_shield.append(shield_poly[0])
	draw_polyline(closed_shield, outline_col, line_w * 0.9, true)


func _draw_prismatic_blade(offset: Vector2) -> void:
	var screen_aim: Vector2 = Vector2(aim_dir.x, aim_dir.y * geometry.y_scale).normalized()
	if screen_aim.length_squared() < 0.001:
		screen_aim = Vector2(0.0, -1.0)
	var swing_angle_offset: float = 0.0
	if _slash_timer > 0.0:
		var p: float = 1.0 - (_slash_timer / ATTACK_VISUAL_DURATION_SEC)
		swing_angle_offset = lerpf(-_slash_half_arc * 0.9, _slash_half_arc * 0.9, p) * _slash_flip

	var blade_dir: Vector2 = screen_aim.rotated(swing_angle_offset)
	var perp: Vector2 = Vector2(-blade_dir.y, blade_dir.x)
	var grip: Vector2 = offset + Vector2(0.0, -21.0) + blade_dir * 11.0
	var tip: Vector2 = grip + blade_dir * 38.0
	var mid_l: Vector2 = grip + blade_dir * 10.0 + perp * 4.6
	var mid_r: Vector2 = grip + blade_dir * 10.0 - perp * 4.6

	var blade_poly: PackedVector2Array = PackedVector2Array([grip, mid_l, tip, mid_r])
	# Glow externo da lamina
	draw_line(grip, tip, Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, 0.36), 10.0, true)
	draw_colored_polygon(blade_poly, COLOR_BLADE_HILT.lerp(COLOR_CYAN, 0.65))
	draw_line(grip + blade_dir * 4.0, tip, COLOR_BLADE_CORE, 2.5, true)
	# Guarda cruzada da espada
	draw_line(grip - perp * 6.5, grip + perp * 6.5, COLOR_CYAN, 2.2, true)


func _draw_slash_arc() -> void:
	var t: float = clampf(_slash_timer / ATTACK_VISUAL_DURATION_SEC, 0.0, 1.0)
	var base_angle: float = atan2(_slash_dir.y, _slash_dir.x)
	var segments: int = 18
	var outer_pts: PackedVector2Array = PackedVector2Array()
	var inner_pts: PackedVector2Array = PackedVector2Array()
	var origin: Vector2 = Vector2(0.0, -16.0)
	var outer_r: float = _slash_reach * lerpf(1.06, 0.88, t)
	var inner_r: float = outer_r * 0.60

	for i: int in range(segments + 1):
		var frac: float = float(i) / float(segments)
		var ang: float = base_angle + lerpf(-_slash_half_arc, _slash_half_arc, frac)
		var dir_v: Vector2 = Vector2(cos(ang), sin(ang) * geometry.y_scale)
		outer_pts.append(origin + dir_v * outer_r)
		inner_pts.append(origin + dir_v * inner_r)

	var ribbon: PackedVector2Array = PackedVector2Array()
	for pt: Vector2 in outer_pts:
		ribbon.append(pt)
	for i: int in range(segments, -1, -1):
		ribbon.append(inner_pts[i])

	var fill_col: Color = Color(_slash_color.r, _slash_color.g, _slash_color.b, t * 0.42)
	var edge_col: Color = Color(_slash_color.r, _slash_color.g, _slash_color.b, t * 0.95)
	draw_colored_polygon(ribbon, fill_col)
	draw_polyline(outer_pts, edge_col, 3.8, true)
	draw_polyline(outer_pts, Color(1.0, 1.0, 1.0, t * 0.72), 1.6, true)


func _draw_shield_dome(offset: Vector2) -> void:
	var t: float = clampf(_shield_timer / maxf(0.01, _shield_max_duration), 0.0, 1.0)
	var center_pt: Vector2 = offset + Vector2(0.0, -18.0)
	var dome_r: float = (44.0 if _shield_is_perfect_parry else 36.0) + (1.0 - t) * 5.0

	var hex: PackedVector2Array = PackedVector2Array()
	for i: int in range(6):
		var ang: float = (TAU * float(i) / 6.0) - (PI * 0.5)
		hex.append(center_pt + Vector2(cos(ang) * dome_r, sin(ang) * dome_r * 0.90))

	var fill_col: Color = Color(_shield_color.r, _shield_color.g, _shield_color.b, (0.28 if _shield_is_perfect_parry else 0.16) * t)
	draw_colored_polygon(hex, fill_col)
	var closed_hex: PackedVector2Array = hex.duplicate()
	closed_hex.append(hex[0])
	draw_polyline(closed_hex, Color(_shield_color.r, _shield_color.g, _shield_color.b, 0.92 * t), 3.0 if _shield_is_perfect_parry else 2.0, true)

	if _shield_is_perfect_parry:
		var inner_hex: PackedVector2Array = PackedVector2Array()
		for i: int in range(7):
			var ang: float = (TAU * float(i % 6) / 6.0) - (PI * 0.5) + 0.18
			inner_hex.append(center_pt + Vector2(cos(ang) * (dome_r * 0.72), sin(ang) * (dome_r * 0.72) * 0.90))
		draw_polyline(inner_hex, Color(1.0, 1.0, 1.0, 0.72 * t), 1.4, true)


func _build_ellipse(center_pt: Vector2, rx: float, ry: float, segs: int) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(segs)
	for i: int in range(segs):
		var ang: float = (TAU * float(i)) / float(segs)
		pts[i] = center_pt + Vector2(cos(ang) * rx, sin(ang) * ry)
	return pts
