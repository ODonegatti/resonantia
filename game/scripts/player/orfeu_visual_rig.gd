class_name OrfeuVisualRig
extends Node2D

## Rig visual autoral 100% procedural do protagonista ORFEU (Art Bible: docs/design-refs/orfeu-art-bible.md).
## Linguagem grafica: tinta preta dura (estilo Hades / Mike Mignola / Curse of the Dead Gods),
## proporcao estilizada 3/4 (~76px), 4 vistas reais (FRONT, BACK, LEFT, RIGHT),
## penacho cinetico de 6 segmentos fisicos (Celeste / Hyper Light Drifter),
## manto assimetrico com forro de vitral (Hollow Knight / Transistor),
## Espada-Diapasao (Lamina da Lira) e Escudo Ogival com Rosacea de Perfect Parry.

enum Facing {
	FRONT,
	BACK,
	LEFT,
	RIGHT,
}

const COL_INK: Color = Color(0.027, 0.027, 0.051, 1.0)         # #07070D Tinta preta dura
const COL_OBSIDIAN: Color = Color(0.082, 0.090, 0.149, 1.0)    # #151726 Armadura base
const COL_STEEL_MID: Color = Color(0.169, 0.188, 0.290, 1.0)   # #2B304A Plano iluminado
const COL_STEEL_HI: Color = Color(0.282, 0.322, 0.467, 1.0)    # #485277 Chanfro metalico
const COL_CLOAK_OUT: Color = Color(0.051, 0.055, 0.094, 1.0)   # #0D0E18 Manto externo
const COL_CLOAK_FOLD: Color = Color(0.098, 0.106, 0.173, 1.0)  # #191B2C Dobra do manto
const COL_CLOAK_LINING: Color = Color(0.388, 0.176, 0.788, 1.0)# #632DC9 Forro vitral ametista
const COL_BRASS: Color = Color(0.851, 0.643, 0.255, 1.0)       # #D9A441 Latao envelhecido
const COL_BRASS_HI: Color = Color(0.961, 0.824, 0.490, 1.0)    # #F5D27D Brilho latao
const COL_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)            # #00E5FF Ciano prismatico
const COL_WHITE_PRISM: Color = Color(0.941, 0.992, 1.0, 1.0)   # #F0FDFF Nucleo cristal
const COL_AMETHYST: Color = Color(0.659, 0.333, 0.969, 1.0)    # #A855F7 Ametista
const COL_DEEP_VIOLET: Color = Color(0.267, 0.098, 0.510, 1.0) # #441982 Sombra vitral
const COL_INDIGO_GLASS: Color = Color(0.125, 0.165, 0.388, 1.0)# #202A63 Painel escudo
const COL_SHADOW: Color = Color(0.015, 0.015, 0.032, 0.72)

const PLUME_NODES: int = 6
const PLUME_SEG_LENGTHS: Array[float] = [9.5, 9.0, 8.5, 7.5, 6.5]
const CLOAK_NODES: int = 4
const CLOAK_SEG_LENGTHS: Array[float] = [12.0, 13.0, 13.0]

var facing: Facing = Facing.BACK
var aim_dir: Vector2 = Vector2(0.0, -1.0)
var velocity_logical: Vector2 = Vector2.ZERO
var y_scale: float = ArenaGeometry.DEFAULT_Y_SCALE

var _elapsed_sec: float = 0.0
var _walk_phase: float = 0.0
var _beat_pulse: float = 0.0
var _slash_progress: float = -1.0 # -1 = inativo; [0..1] durante o golpe
var _slash_flip: float = 1.0
var _slash_color: Color = COL_CYAN
var _slash_half_arc: float = 0.95
var _dash_ratio: float = 0.0
var _dash_dir: Vector2 = Vector2(0.0, -1.0)
var _shield_ratio: float = 0.0
var _shield_is_perfect_parry: bool = false
var _shield_color: Color = COL_CYAN
var _flash_ratio: float = 0.0
var _flash_color: Color = COL_CYAN
var _hurt_ratio: float = 0.0
var _parry_flare_ratio: float = 0.0
var _string_vibration: float = 0.0
var _squash_scale: Vector2 = Vector2.ONE

# Cadeias fisicas em coordenadas globais de tela para inercia natural
var _plume_world: PackedVector2Array = PackedVector2Array()
var _cloak_world: PackedVector2Array = PackedVector2Array()
var _chains_initialized: bool = false
var _is_web_runtime: bool = false


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")
	reset_chains(global_position)


func reset_chains(origin_screen: Vector2) -> void:
	_plume_world.resize(PLUME_NODES)
	var crest: Vector2 = origin_screen + Vector2(0.0, -64.0)
	for i: int in range(PLUME_NODES):
		_plume_world[i] = crest + Vector2(-float(i) * 7.5, -float(i) * 1.4)

	_cloak_world.resize(CLOAK_NODES)
	var shoulder: Vector2 = origin_screen + Vector2(-6.0, -44.0)
	for j: int in range(CLOAK_NODES):
		_cloak_world[j] = shoulder + Vector2(-float(j) * 4.5, float(j) * 11.5)

	_chains_initialized = true


func trigger_dash_stretch(dir_logical: Vector2) -> void:
	_dash_dir = dir_logical.normalized() if dir_logical.length_squared() > 0.001 else Vector2(0.0, -1.0)
	_squash_scale = Vector2(1.24, 0.80)


func trigger_parry_flare() -> void:
	_parry_flare_ratio = 1.0
	_string_vibration = 1.0


func trigger_beat_vibration(strength: float) -> void:
	_beat_pulse = maxf(_beat_pulse, clampf(strength, 0.25, 1.0))
	_string_vibration = maxf(_string_vibration, clampf(strength * 0.85, 0.2, 1.0))


func update_rig(state: Dictionary, delta: float) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	_elapsed_sec += safe_delta

	aim_dir = (state.get("aim_dir", Vector2(0.0, -1.0)) as Vector2).normalized()
	if aim_dir.length_squared() < 0.001:
		aim_dir = Vector2(0.0, -1.0)
	velocity_logical = state.get("velocity_logical", Vector2.ZERO) as Vector2
	y_scale = float(state.get("y_scale", ArenaGeometry.DEFAULT_Y_SCALE))
	_walk_phase = float(state.get("walk_phase", _walk_phase))
	_beat_pulse = maxf(float(state.get("beat_pulse", 0.0)), maxf(0.0, _beat_pulse - safe_delta * 4.5))
	_slash_progress = float(state.get("slash_progress", -1.0))
	_slash_flip = float(state.get("slash_flip", 1.0))
	_slash_color = state.get("slash_color", COL_CYAN) as Color
	_slash_half_arc = float(state.get("slash_half_arc", 0.95))
	_dash_ratio = clampf(float(state.get("dash_ratio", 0.0)), 0.0, 1.0)
	_shield_ratio = clampf(float(state.get("shield_ratio", 0.0)), 0.0, 1.0)
	_shield_is_perfect_parry = bool(state.get("shield_is_perfect_parry", false))
	_shield_color = state.get("shield_color", COL_CYAN) as Color
	_flash_ratio = clampf(float(state.get("flash_ratio", 0.0)), 0.0, 1.0)
	_flash_color = state.get("flash_color", COL_CYAN) as Color
	_hurt_ratio = clampf(float(state.get("hurt_ratio", 0.0)), 0.0, 1.0)
	_parry_flare_ratio = maxf(0.0, _parry_flare_ratio - safe_delta * 4.2)
	_string_vibration = maxf(0.0, _string_vibration - safe_delta * 2.8)

	facing = _resolve_facing(aim_dir, facing)

	# Squash & stretch elastico no Dash e retorno suave
	var target_squash: Vector2 = Vector2.ONE
	if _dash_ratio > 0.05:
		target_squash = Vector2(1.18, 0.85)
	elif _shield_ratio > 0.05:
		target_squash = Vector2(1.06, 0.94)
	_squash_scale = _squash_scale.lerp(target_squash, clampf(safe_delta * 16.0, 0.0, 1.0))

	if not _chains_initialized:
		reset_chains(global_position)
	_step_secondary_physics(safe_delta)
	queue_redraw()


func get_facing_name() -> String:
	match facing:
		Facing.FRONT:
			return "FRONT"
		Facing.BACK:
			return "BACK"
		Facing.LEFT:
			return "LEFT"
		_:
			return "RIGHT"


func get_plume_points_world() -> PackedVector2Array:
	return _plume_world.duplicate()


func get_cloak_points_world() -> PackedVector2Array:
	return _cloak_world.duplicate()


func capture_dash_silhouette_snapshot() -> Dictionary:
	return {
		"screen_pos": global_position,
		"facing": facing,
		"aim_dir": aim_dir,
		"squash": _squash_scale,
		"plume_local": _world_to_local_array(_plume_world),
	}


func _resolve_facing(dir: Vector2, current: Facing) -> Facing:
	var ax: float = absf(dir.x)
	var ay: float = absf(dir.y)
	# Histerese de 0.14 evita oscilacao nas diagonais exatas (45 graus)
	var vertical_bias: float = 0.08 if (current == Facing.FRONT or current == Facing.BACK) else -0.08
	if ay + vertical_bias > ax:
		return Facing.BACK if dir.y < 0.0 else Facing.FRONT
	return Facing.LEFT if dir.x < 0.0 else Facing.RIGHT


func _step_secondary_physics(delta: float) -> void:
	var anchor_crest: Vector2 = global_position + _get_crest_anchor_local()
	var anchor_shoulder: Vector2 = global_position + _get_cloak_anchor_local()

	# Se teleportou (reset/respawn), reposiciona sem esticar
	if anchor_crest.distance_to(_plume_world[0]) > 140.0:
		reset_chains(global_position)

	var move_screen_vel: Vector2 = Vector2(velocity_logical.x, velocity_logical.y * y_scale)
	var flow_dir: Vector2 = -Vector2(aim_dir.x, aim_dir.y * y_scale).normalized()
	if move_screen_vel.length() > 35.0:
		flow_dir = flow_dir.lerp(-move_screen_vel.normalized(), 0.70).normalized()

	# 1. Penacho Cinetico (6 segmentos estilo Celeste / Hyper Light Drifter)
	_plume_world[0] = anchor_crest
	for i: int in range(1, PLUME_NODES):
		var prev: Vector2 = _plume_world[i - 1]
		var curr: Vector2 = _plume_world[i]
		var wave_perp: Vector2 = Vector2(-flow_dir.y, flow_dir.x)
		var wave: float = sin(_elapsed_sec * (8.5 + 4.0 * _beat_pulse) - float(i) * 0.95) * (2.8 + 2.4 * _beat_pulse)
		var lift: Vector2 = Vector2(0.0, -3.5 - 2.0 * _beat_pulse)
		var drift_force: Vector2 = (flow_dir * (62.0 + 95.0 * _dash_ratio) + wave_perp * wave * 12.0 + lift * 10.0) * delta
		var target_pt: Vector2 = curr + drift_force
		var to_pt: Vector2 = target_pt - prev
		if to_pt.length_squared() < 0.0001:
			to_pt = flow_dir
		var seg_len: float = PLUME_SEG_LENGTHS[i - 1] * (1.18 if _dash_ratio > 0.1 else 1.0)
		_plume_world[i] = prev + to_pt.normalized() * seg_len

	# 2. Manto Assimetrico (4 nos com peso de tecido + flare no ataque/dash)
	_cloak_world[0] = anchor_shoulder
	for j: int in range(1, CLOAK_NODES):
		var prev_c: Vector2 = _cloak_world[j - 1]
		var curr_c: Vector2 = _cloak_world[j]
		var gravity_pull: Vector2 = Vector2(0.0, 96.0)
		var wind_pull: Vector2 = flow_dir * (38.0 + 135.0 * _dash_ratio + (65.0 if _slash_progress >= 0.0 else 0.0))
		var flutter: float = sin(_elapsed_sec * 6.0 - float(j) * 1.1) * 16.0
		var next_c: Vector2 = curr_c + (gravity_pull + wind_pull + Vector2(flutter, 0.0)) * delta
		var diff_c: Vector2 = next_c - prev_c
		if diff_c.length_squared() < 0.0001:
			diff_c = Vector2(0.0, 1.0)
		_cloak_world[j] = prev_c + diff_c.normalized() * CLOAK_SEG_LENGTHS[j - 1]


func _get_crest_anchor_local() -> Vector2:
	var crouch: float = 4.0 * _shield_ratio
	match facing:
		Facing.LEFT:
			return Vector2(2.0, -64.0 + crouch)
		Facing.RIGHT:
			return Vector2(-2.0, -64.0 + crouch)
		Facing.BACK:
			return Vector2(0.0, -63.0 + crouch)
		_:
			return Vector2(0.0, -65.0 + crouch)


func _get_cloak_anchor_local() -> Vector2:
	var crouch: float = 4.0 * _shield_ratio
	match facing:
		Facing.LEFT:
			return Vector2(5.0, -45.0 + crouch)
		Facing.RIGHT:
			return Vector2(-5.0, -45.0 + crouch)
		Facing.BACK:
			return Vector2(0.0, -45.0 + crouch)
		_:
			return Vector2(-8.0, -44.0 + crouch)


func _world_to_local_array(world_pts: PackedVector2Array) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	out.resize(world_pts.size())
	var origin: Vector2 = global_position
	for i: int in range(world_pts.size()):
		out[i] = world_pts[i] - origin
	return out


func _draw() -> void:
	# 1. Sombra projetada dura no piso vitral (estilo Curse of the Dead Gods / Hades)
	var shadow_rx: float = 22.0 + 4.0 * _dash_ratio
	var shadow_pts: PackedVector2Array = _build_ellipse(Vector2(0.0, 3.0), shadow_rx, 10.5, 14 if _is_web_runtime else 24)
	draw_colored_polygon(shadow_pts, COL_SHADOW)
	# Filete ciano muito discreto ancorando a silhueta no piso
	var shadow_rim: PackedVector2Array = shadow_pts.duplicate()
	shadow_rim.append(shadow_pts[0])
	draw_polyline(shadow_rim, Color(COL_CYAN.r, COL_CYAN.g, COL_CYAN.b, 0.18 + 0.16 * _beat_pulse), 1.2, not _is_web_runtime)

	# Transformacao de squash & stretch + leve inclinacao de corrida/ataque
	var speed_norm: float = clampf(velocity_logical.length() / 280.0, 0.0, 1.0)
	var walk_bob: float = absf(sin(_walk_phase)) * -3.5 * speed_norm
	var beat_lift: float = -_beat_pulse * 1.8
	var shield_crouch: float = 4.0 * _shield_ratio
	var lean_x: float = clampf(velocity_logical.x / 280.0, -1.0, 1.0) * 3.0
	var torso_offset: Vector2 = Vector2(lean_x, walk_bob + beat_lift + shield_crouch)

	var rim_col: Color = COL_CYAN
	if _hurt_ratio > 0.05:
		rim_col = RhythmJudge.COLOR_OFF_BEAT
	elif _flash_ratio > 0.05:
		rim_col = COL_CYAN.lerp(_flash_color, 0.72)

	# Aplica squash/stretch no corpo (mantendo a sombra no chao)
	draw_set_transform(Vector2.ZERO, 0.0, _squash_scale)

	# Ordenacao de camadas por vista real (FRONT, BACK, LEFT, RIGHT)
	match facing:
		Facing.BACK:
			_draw_prismatic_lyre_blade(torso_offset, rim_col, true)
			_draw_ogival_shield(torso_offset, rim_col, true)
			_draw_legs(torso_offset, speed_norm, rim_col)
			_draw_armor_torso(torso_offset, rim_col)
			_draw_asymmetric_cloak(torso_offset, true)
			_draw_ogival_helm(torso_offset, rim_col)
			_draw_kinetic_plume(rim_col)
		Facing.FRONT:
			_draw_asymmetric_cloak(torso_offset, false)
			_draw_kinetic_plume(rim_col)
			_draw_legs(torso_offset, speed_norm, rim_col)
			_draw_armor_torso(torso_offset, rim_col)
			_draw_ogival_helm(torso_offset, rim_col)
			_draw_prismatic_lyre_blade(torso_offset, rim_col, false)
			_draw_ogival_shield(torso_offset, rim_col, false)
		Facing.LEFT:
			_draw_asymmetric_cloak(torso_offset, false)
			_draw_legs(torso_offset, speed_norm, rim_col)
			_draw_prismatic_lyre_blade(torso_offset, rim_col, false)
			_draw_armor_torso(torso_offset, rim_col)
			_draw_ogival_helm(torso_offset, rim_col)
			_draw_kinetic_plume(rim_col)
			_draw_ogival_shield(torso_offset, rim_col, false)
		Facing.RIGHT:
			_draw_asymmetric_cloak(torso_offset, false)
			_draw_legs(torso_offset, speed_norm, rim_col)
			_draw_ogival_shield(torso_offset, rim_col, false)
			_draw_armor_torso(torso_offset, rim_col)
			_draw_ogival_helm(torso_offset, rim_col)
			_draw_kinetic_plume(rim_col)
			_draw_prismatic_lyre_blade(torso_offset, rim_col, false)

	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Barreira de Escudo / Rosacea de Perfect Parry (acima de tudo, sem distorcao de squash)
	if _shield_ratio > 0.02 or _parry_flare_ratio > 0.02:
		_draw_parry_rosacea_barrier(torso_offset)


func _draw_legs(offset: Vector2, speed_norm: float, rim_col: Color) -> void:
	var stride: float = sin(_walk_phase) * 7.5 * speed_norm
	var lift_l: float = maxf(0.0, cos(_walk_phase)) * 4.5 * speed_norm
	var lift_r: float = maxf(0.0, -cos(_walk_phase)) * 4.5 * speed_norm
	var stance_w: float = 8.0 if (facing == Facing.FRONT or facing == Facing.BACK) else 5.5
	var flip_x: float = -1.0 if facing == Facing.LEFT else 1.0

	# Perna traseira / esquerda
	var hip_l: Vector2 = offset + Vector2(-stance_w * flip_x, -22.0)
	var foot_l: Vector2 = Vector2(-stance_w * flip_x - stride * 0.85, 0.0 - lift_l)
	_draw_armored_leg(hip_l, foot_l, COL_OBSIDIAN, COL_INK, rim_col, false)

	# Perna dianteira / direita
	var hip_r: Vector2 = offset + Vector2(stance_w * flip_x, -22.0)
	var foot_r: Vector2 = Vector2(stance_w * flip_x + stride * 0.85, 1.0 - lift_r)
	_draw_armored_leg(hip_r, foot_r, COL_STEEL_MID, COL_OBSIDIAN, rim_col, true)


func _draw_armored_leg(hip: Vector2, foot: Vector2, lit_col: Color, dark_col: Color, rim_col: Color, draw_brass_knee: bool) -> void:
	var knee: Vector2 = hip.lerp(foot, 0.48) + Vector2(2.0 if foot.x >= hip.x else -2.0, -1.5)
	var poly: PackedVector2Array = PackedVector2Array([
		hip + Vector2(-4.2, 0.0),
		hip + Vector2(4.2, 0.0),
		knee + Vector2(4.5, 0.0),
		foot + Vector2(4.8, 0.0),
		foot + Vector2(-3.8, 0.0),
		knee + Vector2(-3.6, 0.0),
	])
	# Base escura + plano iluminado duro (cel-shading em 2 tons, zero gradiente)
	draw_colored_polygon(poly, dark_col)
	var lit_slice: PackedVector2Array = PackedVector2Array([
		hip + Vector2(-0.5, 0.0),
		hip + Vector2(4.0, 0.0),
		knee + Vector2(4.2, 0.0),
		foot + Vector2(4.2, -1.0),
		foot + Vector2(0.0, -1.0),
		knee + Vector2(0.2, 0.0),
	])
	draw_colored_polygon(lit_slice, lit_col)
	_stroke_closed(poly, COL_INK, 2.2)

	if draw_brass_knee:
		# Joelheira gotica pontiaguda em latao (detalhe pontual limpo)
		var knee_gem: PackedVector2Array = PackedVector2Array([
			knee + Vector2(0.0, -4.5),
			knee + Vector2(3.8, 0.0),
			knee + Vector2(0.0, 4.5),
			knee + Vector2(-3.2, 0.0),
		])
		draw_colored_polygon(knee_gem, COL_BRASS)
		_stroke_closed(knee_gem, COL_INK, 1.4)

	# Rim-light sutil na aresta superior da bota
	draw_line(knee + Vector2(3.5, 0.0), foot + Vector2(4.0, -1.0), Color(rim_col.r, rim_col.g, rim_col.b, 0.42), 1.3, true)


func _draw_armor_torso(offset: Vector2, rim_col: Color) -> void:
	var side_sign: float = -1.0 if facing == Facing.LEFT else 1.0
	var is_side: bool = (facing == Facing.LEFT or facing == Facing.RIGHT)
	var torso_half_w: float = 10.5 if is_side else 13.5

	# Tasset / faixas da cintura (silhueta gotica em V)
	var tasset: PackedVector2Array = PackedVector2Array([
		offset + Vector2(-torso_half_w * 0.88, -24.0),
		offset + Vector2(torso_half_w * 0.88, -24.0),
		offset + Vector2(torso_half_w * 1.02, -11.0),
		offset + Vector2(0.0, -6.5),
		offset + Vector2(-torso_half_w * 1.02, -11.0),
	])
	draw_colored_polygon(tasset, COL_INK)
	var tasset_center: PackedVector2Array = PackedVector2Array([
		offset + Vector2(-4.8, -23.0),
		offset + Vector2(4.8, -23.0),
		offset + Vector2(3.6, -10.5),
		offset + Vector2(0.0, -7.2),
		offset + Vector2(-3.6, -10.5),
	])
	draw_colored_polygon(tasset_center, COL_OBSIDIAN)
	_stroke_closed(tasset, COL_INK, 2.2)
	# Filete fino de latao na borda do tasset central
	draw_polyline(PackedVector2Array([tasset_center[2], tasset_center[3], tasset_center[4]]), COL_BRASS, 1.6, true)

	# Peitoral facetado (blocos grandes: sombra dura de um lado, aco medio do outro)
	var chest: PackedVector2Array = PackedVector2Array([
		offset + Vector2(-torso_half_w, -45.0),
		offset + Vector2(0.0, -48.5),
		offset + Vector2(torso_half_w, -45.0),
		offset + Vector2(torso_half_w * 0.82, -23.5),
		offset + Vector2(0.0, -21.0),
		offset + Vector2(-torso_half_w * 0.82, -23.5),
	])
	draw_colored_polygon(chest, COL_OBSIDIAN)

	# Bloco de sombra dura Mignola/Hades no lado oposto a luz
	var shadow_half: PackedVector2Array = PackedVector2Array([
		offset + Vector2(-torso_half_w, -45.0),
		offset + Vector2(-1.5 * side_sign, -48.0),
		offset + Vector2(-2.0 * side_sign, -21.5),
		offset + Vector2(-torso_half_w * 0.82, -23.5),
	])
	draw_colored_polygon(shadow_half, COL_INK)

	# Plano de luz duro no peitoral superior
	var lit_half: PackedVector2Array = PackedVector2Array([
		offset + Vector2(0.0, -48.0),
		offset + Vector2(torso_half_w, -45.0),
		offset + Vector2(torso_half_w * 0.72, -31.0),
		offset + Vector2(0.5, -29.0),
	])
	draw_colored_polygon(lit_half, COL_STEEL_MID)
	_stroke_closed(chest, COL_INK, 2.4)

	# Gola gotica + fivela unica de latao (ponto focal 1 de 3)
	var collar: PackedVector2Array = PackedVector2Array([
		offset + Vector2(-9.5, -45.5),
		offset + Vector2(0.0, -41.0),
		offset + Vector2(9.5, -45.5),
	])
	draw_polyline(collar, COL_BRASS, 2.4, true)
	draw_circle(offset + Vector2(0.0, -24.0), 3.0, COL_BRASS)

	# Ombreiras goticas assimetricas (esquerda maior onde prende o manto)
	var pauldron_l: PackedVector2Array = PackedVector2Array([
		offset + Vector2(-torso_half_w - 6.5, -42.0),
		offset + Vector2(-torso_half_w - 2.0, -51.5),
		offset + Vector2(-torso_half_w + 6.5, -47.5),
		offset + Vector2(-torso_half_w + 5.0, -37.5),
		offset + Vector2(-torso_half_w - 3.0, -36.5),
	])
	draw_colored_polygon(pauldron_l, COL_OBSIDIAN)
	draw_polyline(PackedVector2Array([pauldron_l[0], pauldron_l[1], pauldron_l[2]]), COL_BRASS_HI, 1.8, true)
	draw_line(pauldron_l[1], pauldron_l[2], rim_col, 1.6, true)
	_stroke_closed(pauldron_l, COL_INK, 2.2)

	var pauldron_r: PackedVector2Array = PackedVector2Array([
		offset + Vector2(torso_half_w + 5.5, -41.5),
		offset + Vector2(torso_half_w + 1.5, -50.0),
		offset + Vector2(torso_half_w - 6.0, -46.5),
		offset + Vector2(torso_half_w - 4.5, -37.5),
		offset + Vector2(torso_half_w + 2.5, -37.0),
	])
	draw_colored_polygon(pauldron_r, COL_STEEL_MID)
	draw_line(pauldron_r[1], pauldron_r[0], rim_col, 1.8, true)
	_stroke_closed(pauldron_r, COL_INK, 2.2)


func _draw_ogival_helm(offset: Vector2, rim_col: Color) -> void:
	var dir_x: float = 0.0
	if facing == Facing.LEFT:
		dir_x = -1.0
	elif facing == Facing.RIGHT:
		dir_x = 1.0

	var head_c: Vector2 = offset + Vector2(dir_x * 1.5, -55.0)

	# Silhueta vertical ogival (inspirada em Blasphemous + arco de catedral)
	var helm_poly: PackedVector2Array = PackedVector2Array([
		head_c + Vector2(0.0, -16.5),                 # ponta superior ogival
		head_c + Vector2(8.5 + dir_x * 1.8, -6.5),
		head_c + Vector2(9.2 + dir_x * 2.5, 4.5),
		head_c + Vector2(2.0 + dir_x * 3.0, 9.8),     # queixo afilado
		head_c + Vector2(-7.8 + dir_x * 1.0, 5.5),
		head_c + Vector2(-8.6, -6.0),
	])
	draw_colored_polygon(helm_poly, COL_OBSIDIAN)

	# Bloco de tinta preta dura em metade do elmo (chiaroscuro Mignola)
	var helm_ink: PackedVector2Array = PackedVector2Array([
		head_c + Vector2(0.0, -16.5),
		head_c + Vector2(-0.8, 9.2),
		head_c + Vector2(-7.8 + dir_x * 1.0, 5.5),
		head_c + Vector2(-8.6, -6.0),
	])
	draw_colored_polygon(helm_ink, COL_INK)

	# Plano iluminado de aco frio no lado oposto
	var helm_lit: PackedVector2Array = PackedVector2Array([
		head_c + Vector2(0.0, -16.5),
		head_c + Vector2(8.2 + dir_x * 1.6, -6.5),
		head_c + Vector2(8.0 + dir_x * 2.0, 2.5),
		head_c + Vector2(0.5, 4.0),
	])
	draw_colored_polygon(helm_lit, COL_STEEL_HI)
	_stroke_closed(helm_poly, COL_INK, 2.5)

	# Crista dorsal fina de latao (encaixe do penacho)
	draw_line(head_c + Vector2(0.0, -16.5), head_c + Vector2(0.0, -6.0), COL_BRASS_HI, 2.2, true)
	# Rim-light ciano cortante na borda superior direita do elmo
	draw_polyline(PackedVector2Array([helm_poly[0], helm_poly[1], helm_poly[2]]), Color(rim_col.r, rim_col.g, rim_col.b, 0.85), 1.8, true)

	# Viseira ogival vertical luminosa (visivel em FRONT, LEFT e RIGHT; em BACK mostra placa da nuca)
	if facing == Facing.FRONT:
		var slit_bg: PackedVector2Array = PackedVector2Array([
			head_c + Vector2(0.0, -7.5),
			head_c + Vector2(4.2, -1.5),
			head_c + Vector2(0.0, 5.2),
			head_c + Vector2(-4.2, -1.5),
		])
		draw_colored_polygon(slit_bg, COL_INK)
		draw_line(head_c + Vector2(0.0, -5.5), head_c + Vector2(0.0, 3.6), rim_col, 2.4, true)
		draw_line(head_c + Vector2(-3.2, -1.2), head_c + Vector2(3.2, -1.2), COL_WHITE_PRISM, 1.8, true)
	elif facing == Facing.LEFT or facing == Facing.RIGHT:
		var eye_x: float = dir_x * 5.2
		draw_line(head_c + Vector2(eye_x - dir_x * 2.5, -2.5), head_c + Vector2(eye_x + dir_x * 2.2, -1.0), COL_INK, 4.2, true)
		draw_line(head_c + Vector2(eye_x - dir_x * 1.8, -2.2), head_c + Vector2(eye_x + dir_x * 2.0, -1.2), rim_col, 2.1, true)
		draw_circle(head_c + Vector2(eye_x + dir_x * 0.5, -1.6), 1.5, COL_WHITE_PRISM)
	else:
		# Nuca blindada com linha vertical de latao
		draw_line(head_c + Vector2(0.0, -4.0), head_c + Vector2(0.0, 6.5), COL_BRASS, 1.8, true)


func _draw_asymmetric_cloak(offset: Vector2, is_front_of_torso: bool) -> void:
	var local_pts: PackedVector2Array = _world_to_local_array(_cloak_world)
	if local_pts.size() < CLOAK_NODES:
		return

	var p0: Vector2 = local_pts[0]
	var p1: Vector2 = local_pts[1]
	var p2: Vector2 = local_pts[2]
	var p3: Vector2 = local_pts[3]

	var flare: float = 1.0 + 0.55 * _dash_ratio + (0.45 if _slash_progress >= 0.0 else 0.0)
	var base_w: float = (13.0 if is_front_of_torso else 9.0) * flare
	var mid_w: float = (18.5 if is_front_of_torso else 14.0) * flare
	var tail_w: float = (23.0 if is_front_of_torso else 17.5) * flare

	var dir_tail: Vector2 = (p3 - p0).normalized()
	if dir_tail.length_squared() < 0.001:
		dir_tail = Vector2(0.0, 1.0)
	var perp: Vector2 = Vector2(-dir_tail.y, dir_tail.x)

	# Forro interno de vitral (revelado nas pontas e ampliado no giro/Dash)
	var lining_poly: PackedVector2Array = PackedVector2Array([
		p0 + perp * (base_w * 0.85),
		p2 + perp * (mid_w * 0.92),
		p3 + perp * (tail_w * 0.88) + dir_tail * 5.0,
		p3 + dir_tail * 8.0,
		p3 - perp * (tail_w * 0.72) + dir_tail * 4.0,
		p1 - perp * (mid_w * 0.70),
	])
	var lining_col: Color = COL_CLOAK_LINING.lerp(COL_CYAN, 0.35 * _dash_ratio + 0.25 * _beat_pulse)
	draw_colored_polygon(lining_poly, lining_col)
	_stroke_closed(lining_poly, COL_INK, 2.0)

	# Manto externo escuro com 3 pontas rasgadas angulares (estilo Hollow Knight)
	var outer_poly: PackedVector2Array = PackedVector2Array([
		p0 - perp * (base_w * 0.78),
		p0 + perp * (base_w * 0.92),
		p1 + perp * (mid_w * 0.82),
		p2 + perp * (mid_w * 0.96),
		p3 + perp * (tail_w * 0.76) + dir_tail * 2.0,
		p3 + perp * (tail_w * 0.24) - dir_tail * 5.0,
		p3 - perp * (tail_w * 0.14) + dir_tail * 5.5,
		p3 - perp * (tail_w * 0.52) - dir_tail * 4.0,
		p3 - perp * (tail_w * 0.86) + dir_tail * 1.0,
		p1 - perp * (mid_w * 0.74),
	])
	draw_colored_polygon(outer_poly, COL_CLOAK_OUT)

	# Dobra grafica dura do manto (sem gradiente)
	var fold_poly: PackedVector2Array = PackedVector2Array([
		p0 + perp * 2.0,
		p1 + perp * (mid_w * 0.45),
		p3 + perp * (tail_w * 0.24) - dir_tail * 5.0,
		p2 - perp * 1.5,
	])
	draw_colored_polygon(fold_poly, COL_CLOAK_FOLD)
	_stroke_closed(outer_poly, COL_INK, 2.4)

	# Broche de latao no ombro esquerdo (ponto focal 2 de 3)
	if is_front_of_torso or facing == Facing.FRONT:
		var clasp_pos: Vector2 = offset + Vector2(-9.0 if facing == Facing.FRONT else 0.0, -44.0)
		draw_circle(clasp_pos, 3.6, COL_INK)
		draw_circle(clasp_pos, 2.4, COL_BRASS_HI)


func _draw_kinetic_plume(rim_col: Color) -> void:
	var pts: PackedVector2Array = _world_to_local_array(_plume_world)
	if pts.size() < PLUME_NODES:
		return

	# Constroi fita geometrica facetada em 2 faixas solidas (zero aerografo borrado!)
	var top_edge: PackedVector2Array = PackedVector2Array()
	var mid_spine: PackedVector2Array = PackedVector2Array()
	var bot_edge: PackedVector2Array = PackedVector2Array()
	var widths: Array[float] = [4.2, 6.2, 5.4, 4.0, 2.4, 0.5]

	for i: int in range(PLUME_NODES):
		var curr: Vector2 = pts[i]
		var tangent: Vector2
		if i == 0:
			tangent = (pts[1] - pts[0]).normalized()
		elif i == PLUME_NODES - 1:
			tangent = (pts[i] - pts[i - 1]).normalized()
		else:
			tangent = (pts[i + 1] - pts[i - 1]).normalized()
		if tangent.length_squared() < 0.001:
			tangent = Vector2(-1.0, 0.0)
		var perp: Vector2 = Vector2(-tangent.y, tangent.x)
		var w: float = widths[i] * (1.0 + 0.18 * _beat_pulse)
		top_edge.append(curr - perp * w)
		mid_spine.append(curr)
		bot_edge.append(curr + perp * w)

	# Segmentos facetados de vitral (Ciano na base -> Ametista no centro -> Cristal branco na ponta)
	var seg_top_colors: Array[Color] = [
		rim_col,
		rim_col.lerp(COL_AMETHYST, 0.38),
		COL_AMETHYST,
		COL_AMETHYST.lerp(COL_CYAN, 0.45),
		COL_WHITE_PRISM,
	]
	var seg_bot_colors: Array[Color] = [
		COL_DEEP_VIOLET.lerp(rim_col, 0.35),
		COL_DEEP_VIOLET,
		COL_DEEP_VIOLET.lerp(COL_AMETHYST, 0.40),
		COL_AMETHYST,
		rim_col,
	]

	for s: int in range(PLUME_NODES - 1):
		var quad_top: PackedVector2Array = PackedVector2Array([
			top_edge[s], top_edge[s + 1], mid_spine[s + 1], mid_spine[s]
		])
		var quad_bot: PackedVector2Array = PackedVector2Array([
			mid_spine[s], mid_spine[s + 1], bot_edge[s + 1], bot_edge[s]
		])
		draw_colored_polygon(quad_top, seg_top_colors[s])
		draw_colored_polygon(quad_bot, seg_bot_colors[s])
		# Divisoria fina de chumbo entre segmentos (identidade de vitral!)
		if s > 0:
			draw_line(top_edge[s], bot_edge[s], COL_INK, 1.3, true)

	# Contorno duro de nanquim envolvendo todo o penacho
	var outline: PackedVector2Array = PackedVector2Array()
	for pt: Vector2 in top_edge:
		outline.append(pt)
	for r_i: int in range(PLUME_NODES - 1, -1, -1):
		outline.append(bot_edge[r_i])
	_stroke_closed(outline, COL_INK, 2.0)


func _draw_prismatic_lyre_blade(offset: Vector2, rim_col: Color, behind_body: bool) -> void:
	var screen_aim: Vector2 = Vector2(aim_dir.x, aim_dir.y * y_scale).normalized()
	if screen_aim.length_squared() < 0.001:
		screen_aim = Vector2(0.0, -1.0)

	# Posicao de guarda elegante quando parado vs swing completo no ataque
	var blade_angle_offset: float = 0.38 if not behind_body else -0.35
	if _shield_ratio > 0.05:
		blade_angle_offset = 1.25 # Recolhe a espada atras durante guarda de escudo
	elif _slash_progress >= 0.0:
		# Anticipation rapida (0..0.18) -> rasgo completo (0.18..1.0)
		var swing_t: float = clampf(_slash_progress, 0.0, 1.0)
		var eased: float = 1.0 - pow(1.0 - swing_t, 3.0)
		blade_angle_offset = lerpf(-_slash_half_arc * 1.05, _slash_half_arc * 1.08, eased) * _slash_flip

	var blade_dir: Vector2 = screen_aim.rotated(blade_angle_offset)
	var perp: Vector2 = Vector2(-blade_dir.y, blade_dir.x)

	var hand_anchor: Vector2 = offset + Vector2(12.0 if facing != Facing.LEFT else -10.0, -29.0)
	if facing == Facing.BACK:
		hand_anchor = offset + Vector2(13.0, -30.0)
	var grip: Vector2 = hand_anchor + blade_dir * 7.0
	var pommel: Vector2 = grip - blade_dir * 9.0
	var guard_base: Vector2 = grip + blade_dir * 4.0

	# Cabo + pomo de latao
	draw_line(pommel, guard_base, COL_INK, 5.2, true)
	draw_line(pommel, guard_base, COL_OBSIDIAN, 2.6, true)
	draw_circle(pommel, 2.6, COL_BRASS_HI)

	# Guarda em arco de LIRA de latao (assinatura mitologica de Orfeu!)
	var lyre_arc: PackedVector2Array = PackedVector2Array([
		guard_base - perp * 9.5 + blade_dir * 5.0,
		guard_base - perp * 8.0 - blade_dir * 1.5,
		guard_base,
		guard_base + perp * 8.0 - blade_dir * 1.5,
		guard_base + perp * 9.5 + blade_dir * 5.0,
	])
	draw_polyline(lyre_arc, COL_INK, 4.6, true)
	draw_polyline(lyre_arc, COL_BRASS_HI, 2.4, true)

	# Espada-Diapasao: duas laminas paralelas de cristal afiadas com fenda central
	var blade_len: float = 46.0 if _slash_progress < 0.0 else 54.0
	var prong_gap: float = 3.4
	var prong_w: float = 3.6
	var blade_col: Color = _slash_color if _slash_progress >= 0.0 else rim_col

	for side: float in [-1.0, 1.0]:
		var base_in: Vector2 = guard_base + blade_dir * 3.0 + perp * (side * prong_gap * 0.55)
		var base_out: Vector2 = guard_base + blade_dir * 2.0 + perp * (side * (prong_gap + prong_w))
		var mid_out: Vector2 = guard_base + blade_dir * (blade_len * 0.72) + perp * (side * (prong_gap * 0.85 + prong_w * 0.75))
		var tip: Vector2 = guard_base + blade_dir * blade_len + perp * (side * (prong_gap * 0.5))
		var mid_in: Vector2 = guard_base + blade_dir * (blade_len * 0.68) + perp * (side * (prong_gap * 0.42))
		var prong: PackedVector2Array = PackedVector2Array([base_in, base_out, mid_out, tip, mid_in])
		draw_colored_polygon(prong, COL_STEEL_HI.lerp(blade_col, 0.55))
		# Chanfro branco cortante na aresta externa
		draw_polyline(PackedVector2Array([base_out, mid_out, tip]), COL_WHITE_PRISM, 1.5, true)
		_stroke_closed(prong, COL_INK, 1.8)

	# Filamento / Corda Musical central vibrando entre as duas hastes do diapasao!
	var string_pts: PackedVector2Array = PackedVector2Array()
	var vib_amp: float = (1.1 + 3.2 * _string_vibration + (2.5 if _slash_progress >= 0.0 else 0.0))
	for k: int in range(9):
		var frac: float = float(k) / 8.0
		var along: float = lerpf(4.0, blade_len - 3.0, frac)
		var env: float = sin(frac * PI)
		var osc: float = sin(_elapsed_sec * 42.0 + frac * PI * 2.0) * vib_amp * env
		string_pts.append(guard_base + blade_dir * along + perp * osc)
	draw_polyline(string_pts, blade_col, 2.8 + 1.4 * _string_vibration, true)
	draw_polyline(string_pts, COL_WHITE_PRISM, 1.3, true)


func _draw_ogival_shield(offset: Vector2, rim_col: Color, behind_body: bool) -> void:
	var shield_center: Vector2
	var shield_scale: float = 1.0

	if _shield_ratio > 0.05:
		# Postura real de defesa: traz o escudo para frente na direcao da mira!
		var guard_dir: Vector2 = Vector2(aim_dir.x, aim_dir.y * y_scale).normalized()
		shield_center = offset + Vector2(0.0, -30.0) + guard_dir * 16.0
		shield_scale = 1.18
	else:
		match facing:
			Facing.FRONT:
				shield_center = offset + Vector2(-15.0, -28.0)
			Facing.BACK:
				shield_center = offset + Vector2(-15.0, -30.0)
			Facing.LEFT:
				shield_center = offset + Vector2(-11.0, -28.0)
			_:
				shield_center = offset + Vector2(11.0, -28.0)

	if behind_body and _shield_ratio <= 0.05:
		shield_scale = 0.92

	var rx: float = 10.5 * shield_scale
	var ry: float = 15.5 * shield_scale

	# Silhueta ogival gotica limpa (sem ruído de arabescos de IA)
	var shield_poly: PackedVector2Array = PackedVector2Array([
		shield_center + Vector2(0.0, -ry),
		shield_center + Vector2(rx, -ry * 0.52),
		shield_center + Vector2(rx * 0.84, ry * 0.36),
		shield_center + Vector2(0.0, ry),
		shield_center + Vector2(-rx * 0.84, ry * 0.36),
		shield_center + Vector2(-rx, -ry * 0.52),
	])
	draw_colored_polygon(shield_poly, COL_INDIGO_GLASS)

	# 3 paineis solidos de vitral chumbado
	var left_pane: PackedVector2Array = PackedVector2Array([
		shield_poly[0], shield_center, shield_poly[3], shield_poly[4], shield_poly[5]
	])
	var right_pane: PackedVector2Array = PackedVector2Array([
		shield_poly[0], shield_poly[1], shield_poly[2], shield_poly[3], shield_center
	])
	draw_colored_polygon(left_pane, COL_DEEP_VIOLET)
	draw_colored_polygon(right_pane, COL_INDIGO_GLASS)

	# Divisoria central em chumbo + moldura de latao (ponto focal 3 de 3)
	draw_line(shield_poly[0], shield_poly[3], COL_INK, 2.0, true)
	draw_line(shield_poly[5], shield_poly[1], COL_INK, 1.8, true)
	_stroke_closed(shield_poly, COL_BRASS_HI, 2.6)
	_stroke_closed(shield_poly, COL_INK, 1.3)

	# Gema central em losango Ciano
	var gem_r: float = (4.2 if _shield_ratio <= 0.05 else 5.8)
	var gem: PackedVector2Array = PackedVector2Array([
		shield_center + Vector2(0.0, -gem_r * 1.25),
		shield_center + Vector2(gem_r, 0.0),
		shield_center + Vector2(0.0, gem_r * 1.25),
		shield_center + Vector2(-gem_r, 0.0),
	])
	var gem_col: Color = _shield_color if _shield_ratio > 0.05 else rim_col
	draw_colored_polygon(gem, gem_col)
	draw_circle(shield_center, gem_r * 0.42, COL_WHITE_PRISM)
	_stroke_closed(gem, COL_INK, 1.4)


func _draw_parry_rosacea_barrier(offset: Vector2) -> void:
	var c: Vector2 = offset + Vector2(0.0, -28.0)
	var active: float = maxf(_shield_ratio, _parry_flare_ratio)
	var is_perfect: bool = _shield_is_perfect_parry or _parry_flare_ratio > 0.05
	var col: Color = COL_CYAN if is_perfect else _shield_color
	var radius_outer: float = (46.0 if is_perfect else 36.0) + (1.0 - active) * 8.0

	# Poligono facetado de vitral (8 pontas em Perfect Parry / 6 em bloqueio comum)
	var sides: int = 8 if is_perfect else 6
	var outer_pts: PackedVector2Array = PackedVector2Array()
	for i: int in range(sides):
		var ang: float = (TAU * float(i) / float(sides)) - (PI * 0.5) + (_elapsed_sec * 1.2 if is_perfect else 0.0)
		outer_pts.append(c + Vector2(cos(ang) * radius_outer, sin(ang) * radius_outer * 0.88))

	# Preenchimento vitral leve + bordas duras graficas (zero bola esfumacada)
	draw_colored_polygon(outer_pts, Color(col.r, col.g, col.b, (0.20 if is_perfect else 0.13) * active))
	_stroke_closed(outer_pts, Color(COL_INK.r, COL_INK.g, COL_INK.b, 0.85 * active), 4.2)
	_stroke_closed(outer_pts, Color(col.r, col.g, col.b, 0.96 * active), 2.4)

	if is_perfect:
		# Mini-rosacea interna + 4 raios cortantes estilo Dead Cells / 3rd Strike
		var inner_pts: PackedVector2Array = PackedVector2Array()
		for i: int in range(sides):
			var ang: float = (TAU * float(i) / float(sides)) - (PI * 0.5) + (PI / float(sides)) - _elapsed_sec * 1.4
			inner_pts.append(c + Vector2(cos(ang) * radius_outer * 0.72, sin(ang) * radius_outer * 0.72 * 0.88))
		_stroke_closed(inner_pts, Color(COL_BRASS_HI.r, COL_BRASS_HI.g, COL_BRASS_HI.b, 0.90 * active), 1.6)

		var ray_len: float = radius_outer * (1.25 + 0.35 * _parry_flare_ratio)
		for r_i: int in range(4):
			var r_ang: float = (PI * 0.5) * float(r_i)
			var dir_r: Vector2 = Vector2(cos(r_ang), sin(r_ang) * 0.88)
			var perp_r: Vector2 = Vector2(-dir_r.y, dir_r.x)
			var spike: PackedVector2Array = PackedVector2Array([
				c + dir_r * (radius_outer * 0.65) + perp_r * 3.5,
				c + dir_r * ray_len,
				c + dir_r * (radius_outer * 0.65) - perp_r * 3.5,
			])
			draw_colored_polygon(spike, Color(COL_WHITE_PRISM.r, COL_WHITE_PRISM.g, COL_WHITE_PRISM.b, 0.92 * active))


func _stroke_closed(poly: PackedVector2Array, color: Color, width: float) -> void:
	if poly.size() < 2:
		return
	var closed: PackedVector2Array = poly.duplicate()
	closed.append(poly[0])
	draw_polyline(closed, color, width, not _is_web_runtime)


func _build_ellipse(center_pt: Vector2, rx: float, ry: float, segs: int) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(segs)
	for i: int in range(segs):
		var ang: float = (TAU * float(i)) / float(segs)
		pts[i] = center_pt + Vector2(cos(ang) * rx, sin(ang) * ry)
	return pts
