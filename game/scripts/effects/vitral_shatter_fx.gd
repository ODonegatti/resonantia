class_name VitralShatterFx
extends Node2D

## Sistema reutilizavel de estilhaco de vidro/vitral 2.5D (Eco de Cristal + inimigos da Sprint 6:
## Shard, Prisma e Serafim da Rosacea).
## Inspiracao: Hyper Light Drifter + Superhot + Dead Cells.
## Cada caco e um poligono irregular de 3-5 lados com contorno de chumbo (#07070D),
## simulacao de giro 3D, altura z, gravidade, quique fisico no piso da arena e sombra propria.

const COL_INK: Color = Color(0.024, 0.024, 0.044, 1.0)
const COL_WHITE: Color = Color(0.96, 0.995, 1.0, 1.0)
const COL_SHADOW: Color = Color(0.015, 0.015, 0.030, 0.52)

const GRAVITY_Z: float = 690.0
const BOUNCE_DAMPING: float = 0.44
const GROUND_FRICTION: float = 4.2
const MAX_SHARDS: int = 120
const MAX_SHARDS_WEB: int = 44

var y_scale: float = ArenaGeometry.DEFAULT_Y_SCALE

var _shards: Array[Dictionary] = []
var _beams: Array[Dictionary] = []
var _seed_counter: int = 17
var _is_web_runtime: bool = false
var _had_fx_last_frame: bool = false


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")


func reset_fx() -> void:
	_shards.clear()
	_beams.clear()
	queue_redraw()


func spawn_shatter(
	origin_screen: Vector2,
	palette: Array[Color],
	shard_count: int = 20,
	power: float = 1.0,
	launch_height: float = 28.0
) -> void:
	var safe_palette: Array[Color] = palette
	if safe_palette.is_empty():
		safe_palette = [
			Color(0.659, 0.333, 0.969, 1.0),
			Color(0.957, 0.247, 0.369, 1.0),
			Color(0.0, 0.898, 1.0, 1.0),
		]

	var count: int = clampi(shard_count, 4, 40)
	if _is_web_runtime:
		count = clampi(int(ceil(float(count) * 0.55)), 4, 22)
	for i: int in range(count):
		_seed_counter = int((_seed_counter * 1103515245 + 12345) & 0x7fffffff)
		var r1: float = float(_seed_counter % 1000) / 1000.0
		_seed_counter = int((_seed_counter * 1103515245 + 12345) & 0x7fffffff)
		var r2: float = float(_seed_counter % 1000) / 1000.0

		var ang: float = (TAU * float(i) / float(count)) + (r1 - 0.5) * 0.45
		var horiz_speed: float = (85.0 + r2 * 165.0) * clampf(power, 0.5, 1.8)
		var vz: float = (135.0 + r1 * 185.0) * clampf(power, 0.6, 1.5)
		var sides: int = 3 + (i % 3) # 3, 4 ou 5 lados irregulares
		var base_sz: float = (5.0 + r2 * 6.5) * clampf(power, 0.75, 1.35)

		var local_poly: PackedVector2Array = _build_irregular_shard(sides, base_sz, i)
		var col: Color = safe_palette[i % safe_palette.size()]

		_shards.append({
			"ground": origin_screen,
			"vel": Vector2(cos(ang) * horiz_speed, sin(ang) * horiz_speed * y_scale),
			"z": maxf(4.0, launch_height + (r1 - 0.5) * 18.0),
			"vz": vz,
			"poly": local_poly,
			"color": col,
			"rot": ang,
			"spin": (7.5 + r1 * 9.0) * (1.0 if (i % 2 == 0) else -1.0),
			"tumble": r2 * TAU,
			"tumble_speed": 6.5 + r1 * 8.0,
			"bounces": 0,
			"age": 0.0,
			"life": 0.72 + r2 * 0.46,
		})

	var max_cap: int = MAX_SHARDS_WEB if _is_web_runtime else MAX_SHARDS
	while _shards.size() > max_cap:
		_shards.pop_front()
	_had_fx_last_frame = true
	queue_redraw()


func spawn_parry_counter_beam(from_screen: Vector2, to_screen: Vector2, color: Color) -> void:
	_beams.append({
		"from": from_screen,
		"to": to_screen,
		"color": color,
		"age": 0.0,
		"life": 0.22,
	})
	queue_redraw()


func step_shatter(delta: float) -> void:
	var safe_delta: float = maxf(delta, 0.0)

	var s_idx: int = _shards.size() - 1
	while s_idx >= 0:
		var sh: Dictionary = _shards[s_idx]
		var age: float = float(sh.get("age", 0.0)) + safe_delta
		var life: float = float(sh.get("life", 0.8))
		if age >= life:
			_shards.remove_at(s_idx)
			s_idx -= 1
			continue

		sh["age"] = age
		var ground: Vector2 = sh.get("ground", Vector2.ZERO) as Vector2
		var vel: Vector2 = sh.get("vel", Vector2.ZERO) as Vector2
		var z: float = float(sh.get("z", 0.0))
		var vz: float = float(sh.get("vz", 0.0))
		var bounces: int = int(sh.get("bounces", 0))

		ground += vel * safe_delta
		vz -= GRAVITY_Z * safe_delta
		z += vz * safe_delta

		if z <= 0.0:
			z = 0.0
			if absf(vz) > 48.0 and bounces < 3:
				vz = -vz * BOUNCE_DAMPING
				vel *= 0.72
				bounces += 1
				sh["spin"] = float(sh.get("spin", 0.0)) * 0.65
				sh["tumble_speed"] = float(sh.get("tumble_speed", 0.0)) * 0.60
			else:
				vz = 0.0
				vel *= exp(-GROUND_FRICTION * safe_delta)
				sh["spin"] = float(sh.get("spin", 0.0)) * exp(-8.0 * safe_delta)
				sh["tumble_speed"] = float(sh.get("tumble_speed", 0.0)) * exp(-8.0 * safe_delta)

		sh["ground"] = ground
		sh["vel"] = vel
		sh["z"] = z
		sh["vz"] = vz
		sh["bounces"] = bounces
		sh["rot"] = float(sh.get("rot", 0.0)) + float(sh.get("spin", 0.0)) * safe_delta
		sh["tumble"] = float(sh.get("tumble", 0.0)) + float(sh.get("tumble_speed", 0.0)) * safe_delta
		s_idx -= 1

	var b_idx: int = _beams.size() - 1
	while b_idx >= 0:
		var bm: Dictionary = _beams[b_idx]
		var b_age: float = float(bm.get("age", 0.0)) + safe_delta
		if b_age >= float(bm.get("life", 0.22)):
			_beams.remove_at(b_idx)
		else:
			bm["age"] = b_age
		b_idx -= 1

	var has_fx: bool = (not _shards.is_empty()) or (not _beams.is_empty())
	if has_fx or _had_fx_last_frame:
		_had_fx_last_frame = has_fx
		queue_redraw()


func get_active_shard_count() -> int:
	return _shards.size()


func get_active_beam_count() -> int:
	return _beams.size()


func get_min_shard_height() -> float:
	if _shards.is_empty():
		return 0.0
	var min_z: float = INF
	for sh: Dictionary in _shards:
		min_z = minf(min_z, float(sh.get("z", 0.0)))
	return min_z


func _draw() -> void:
	# 1. Feixes cortantes de contra-ataque (Perfect Parry)
	for bm: Dictionary in _beams:
		var t: float = 1.0 - clampf(float(bm.get("age", 0.0)) / maxf(0.01, float(bm.get("life", 0.22))), 0.0, 1.0)
		var p_from: Vector2 = bm.get("from", Vector2.ZERO) as Vector2
		var p_to: Vector2 = bm.get("to", Vector2.ZERO) as Vector2
		var col: Color = bm.get("color", Color(0.0, 0.898, 1.0, 1.0)) as Color
		var dir: Vector2 = (p_to - p_from).normalized()
		var perp: Vector2 = Vector2(-dir.y, dir.x)
		var half_w: float = 9.0 * t
		var ribbon: PackedVector2Array = PackedVector2Array([
			p_from + perp * (half_w * 0.4),
			p_to + perp * half_w,
			p_to - perp * half_w,
			p_from - perp * (half_w * 0.4),
		])
		draw_colored_polygon(ribbon, Color(col.r, col.g, col.b, 0.85 * t))
		draw_line(p_from, p_to, Color(COL_INK.r, COL_INK.g, COL_INK.b, 0.85 * t), 5.5 * t, not _is_web_runtime)
		draw_line(p_from, p_to, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, 0.96 * t), 3.0 * t, not _is_web_runtime)

	# 2. Cacos de vitral 2.5D com sombra no piso, giro 3D simulado e contorno de chumbo
	for sh: Dictionary in _shards:
		var age: float = float(sh.get("age", 0.0))
		var life: float = maxf(0.01, float(sh.get("life", 0.8)))
		var remain: float = 1.0 - clampf(age / life, 0.0, 1.0)
		# Degrau grafico de desaparecimento (estilo hard-edge)
		var alpha: float = 1.0 if remain > 0.30 else (0.62 if remain > 0.14 else 0.28)

		var ground: Vector2 = sh.get("ground", Vector2.ZERO) as Vector2
		var z: float = float(sh.get("z", 0.0))
		var draw_pos: Vector2 = ground + Vector2(0.0, -z)
		var rot: float = float(sh.get("rot", 0.0))
		var tumble: float = float(sh.get("tumble", 0.0))
		var flip_scale: float = maxf(0.28, absf(cos(tumble)))
		var glint: float = smoothstep(0.72, 0.98, absf(sin(tumble)))

		# Sombra individual do caco no piso (diminui conforme altura z)
		var shadow_r: float = clampf(4.2 - z * 0.03, 1.6, 4.5)
		draw_circle(ground, shadow_r, Color(COL_SHADOW.r, COL_SHADOW.g, COL_SHADOW.b, COL_SHADOW.a * alpha))

		var base_poly: PackedVector2Array = sh.get("poly", PackedVector2Array()) as PackedVector2Array
		if base_poly.size() < 3:
			continue

		var transformed: PackedVector2Array = PackedVector2Array()
		transformed.resize(base_poly.size())
		var c: float = cos(rot)
		var s: float = sin(rot)
		for i: int in range(base_poly.size()):
			var lp: Vector2 = Vector2(base_poly[i].x, base_poly[i].y * flip_scale)
			transformed[i] = draw_pos + Vector2(lp.x * c - lp.y * s, lp.x * s + lp.y * c)

		var col: Color = sh.get("color", Color(0.0, 0.898, 1.0, 1.0)) as Color
		var lit_col: Color = col.lerp(COL_WHITE, glint * 0.72)
		lit_col.a = alpha
		draw_colored_polygon(transformed, lit_col)

		var closed: PackedVector2Array = transformed.duplicate()
		closed.append(transformed[0])
		draw_polyline(closed, Color(COL_INK.r, COL_INK.g, COL_INK.b, alpha * 0.95), 1.6, not _is_web_runtime)


static func _build_irregular_shard(sides: int, size: float, idx: int) -> PackedVector2Array:
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(sides)
	for i: int in range(sides):
		var ang: float = (TAU * float(i)) / float(sides) + float((idx + i) % 3) * 0.18
		var r_mul: float = 1.28 if i == 0 else (0.68 if (i % 2 == 1) else 0.96)
		pts[i] = Vector2(cos(ang) * size * r_mul, sin(ang) * size * r_mul * 0.82)
	return pts
