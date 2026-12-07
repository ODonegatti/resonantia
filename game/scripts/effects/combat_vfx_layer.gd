class_name CombatVfxLayer
extends Node2D

## Camada de VFX graficos hard-edge (zero aerografo borrado):
## - Smear Frames de golpe multi-camada (Hollow Knight + Hades + vitral rachado)
## - Estrelas ritmicas geometricas em PERFECT (Hi-Fi RUSH)
## - Silhuetas solidas em degraus de cor + speed lines no Dash (Hyper Light Drifter)
## - Claroes de impacto, aneis facetados e breve impact frame no Perfect Parry (Dead Cells / 3rd Strike).

const COL_INK: Color = Color(0.027, 0.027, 0.051, 1.0)
const COL_WHITE: Color = Color(0.96, 0.995, 1.0, 1.0)
const COL_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COL_VIOLET: Color = Color(0.545, 0.278, 0.949, 1.0)
const COL_INDIGO: Color = Color(0.184, 0.145, 0.451, 1.0)
const COL_BRASS: Color = Color(0.95, 0.81, 0.46, 1.0)

var y_scale: float = ArenaGeometry.DEFAULT_Y_SCALE

var _slashes: Array[Dictionary] = []
var _dash_ghosts: Array[Dictionary] = []
var _speed_lines: Array[Dictionary] = []
var _bursts: Array[Dictionary] = []
var _shards: Array[Dictionary] = []
var _impact_flash_timer: float = 0.0
var _impact_flash_color: Color = COL_CYAN
var _is_web_runtime: bool = false
var _had_vfx_last_frame: bool = false


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")


func _request_redraw_if_needed() -> void:
	var has_vfx: bool = (not _slashes.is_empty()) or (not _dash_ghosts.is_empty()) or (not _speed_lines.is_empty()) or (not _bursts.is_empty()) or (not _shards.is_empty()) or (_impact_flash_timer > 0.0)
	if has_vfx or _had_vfx_last_frame:
		_had_vfx_last_frame = has_vfx
		queue_redraw()


func reset_vfx() -> void:
	_slashes.clear()
	_dash_ghosts.clear()
	_speed_lines.clear()
	_bursts.clear()
	_shards.clear()
	_impact_flash_timer = 0.0
	_request_redraw_if_needed()


func spawn_slash_smear(
	origin_screen: Vector2,
	aim_dir_logical: Vector2,
	reach_px: float,
	half_arc_rad: float,
	grade: String,
	color: Color,
	flip: float
) -> void:
	var dir: Vector2 = aim_dir_logical.normalized() if aim_dir_logical.length_squared() > 0.001 else Vector2(0.0, -1.0)
	var lifetime: float = 0.17 if grade == RhythmJudge.GRADE_PERFECT else (0.14 if grade == RhythmJudge.GRADE_GREAT else 0.11)
	_slashes.append({
		"origin": origin_screen + Vector2(0.0, -24.0),
		"angle": atan2(dir.y, dir.x),
		"reach": reach_px,
		"half_arc": half_arc_rad,
		"grade": grade,
		"color": color,
		"flip": flip,
		"age": 0.0,
		"life": lifetime,
	})

	# Em PERFECT, adiciona estrela ritmica (Hi-Fi RUSH) e cacos triangulares tangentes ao corte
	var tip_screen: Vector2 = origin_screen + Vector2(dir.x * reach_px * 0.78, dir.y * reach_px * 0.78 * y_scale - 24.0)
	if grade == RhythmJudge.GRADE_PERFECT:
		spawn_impact_star(tip_screen, color, 28.0, false)
	_spawn_glass_shards(tip_screen, dir, color, 11 if grade == RhythmJudge.GRADE_PERFECT else 6)
	_request_redraw_if_needed()


func spawn_dash_ghost(snapshot: Dictionary, step_index: int, grade: String) -> void:
	# Degraus solidos de cor estilo Hyper Light Drifter (sem transparencia acinzentada)
	var step_col: Color = COL_CYAN
	if grade == RhythmJudge.GRADE_OFF_BEAT:
		step_col = RhythmJudge.COLOR_OFF_BEAT
	elif step_index == 1:
		step_col = COL_VIOLET
	elif step_index >= 2:
		step_col = COL_INDIGO

	_dash_ghosts.append({
		"pos": snapshot.get("screen_pos", Vector2.ZERO) as Vector2,
		"squash": snapshot.get("squash", Vector2.ONE) as Vector2,
		"plume": snapshot.get("plume_local", PackedVector2Array()) as PackedVector2Array,
		"color": step_col,
		"age": 0.0,
		"life": 0.20,
	})
	_request_redraw_if_needed()


func spawn_dash_burst(origin_screen: Vector2, dash_dir_logical: Vector2, color: Color, is_perfect: bool) -> void:
	var dir_s: Vector2 = Vector2(dash_dir_logical.x, dash_dir_logical.y * y_scale).normalized()
	if dir_s.length_squared() < 0.001:
		dir_s = Vector2(0.0, -1.0)
	var perp: Vector2 = Vector2(-dir_s.y, dir_s.x)

	# 4 linhas de velocidade cortantes na direcao oposta ao Dash
	for i: int in range(4):
		var lateral: float = (float(i) - 1.5) * 11.0
		_speed_lines.append({
			"start": origin_screen + Vector2(0.0, -24.0) + perp * lateral,
			"dir": -dir_s,
			"length": (64.0 if is_perfect else 44.0) + float(i % 2) * 16.0,
			"color": COL_WHITE if i == 1 else color,
			"age": 0.0,
			"life": 0.16,
		})

	# Anel geometrico facetado de poeira no piso na arrancada
	_bursts.append({
		"pos": origin_screen,
		"color": color,
		"max_radius": 44.0 if is_perfect else 30.0,
		"star_size": 0.0,
		"sides": 8,
		"is_floor": true,
		"age": 0.0,
		"life": 0.22,
	})
	_request_redraw_if_needed()


func spawn_impact_star(pos_screen: Vector2, color: Color, star_size: float, trigger_impact_frame: bool) -> void:
	_bursts.append({
		"pos": pos_screen,
		"color": color,
		"max_radius": star_size * 2.2,
		"star_size": star_size,
		"sides": 10,
		"is_floor": false,
		"age": 0.0,
		"life": 0.24,
	})
	_spawn_glass_shards(pos_screen, Vector2.UP, color, 14 if trigger_impact_frame else 8)
	if trigger_impact_frame:
		_impact_flash_timer = 0.048
		_impact_flash_color = color
	_request_redraw_if_needed()


func step_vfx(delta: float) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	if _impact_flash_timer > 0.0:
		_impact_flash_timer = maxf(0.0, _impact_flash_timer - safe_delta)

	_tick_array(_slashes, safe_delta)
	_tick_array(_dash_ghosts, safe_delta)
	_tick_array(_speed_lines, safe_delta)
	_tick_array(_bursts, safe_delta)

	var idx: int = _shards.size() - 1
	while idx >= 0:
		var sh: Dictionary = _shards[idx]
		var age: float = float(sh.get("age", 0.0)) + safe_delta
		if age >= float(sh.get("life", 0.25)):
			_shards.remove_at(idx)
		else:
			sh["age"] = age
			var p: Vector2 = sh.get("pos", Vector2.ZERO) as Vector2
			var v: Vector2 = sh.get("vel", Vector2.ZERO) as Vector2
			sh["pos"] = p + v * safe_delta
			sh["vel"] = v * exp(-safe_delta * 5.8)
			sh["rot"] = float(sh.get("rot", 0.0)) + float(sh.get("spin", 6.0)) * safe_delta
		idx -= 1

	_request_redraw_if_needed()


func get_active_effect_count() -> int:
	return _slashes.size() + _dash_ghosts.size() + _speed_lines.size() + _bursts.size() + _shards.size()


func _tick_array(arr: Array[Dictionary], delta: float) -> void:
	var idx: int = arr.size() - 1
	while idx >= 0:
		var item: Dictionary = arr[idx]
		var age: float = float(item.get("age", 0.0)) + delta
		if age >= float(item.get("life", 0.15)):
			arr.remove_at(idx)
		else:
			item["age"] = age
		idx -= 1


func _spawn_glass_shards(origin_screen: Vector2, base_dir: Vector2, color: Color, count: int) -> void:
	var eff_count: int = maxi(3, int(ceil(float(count) * 0.55))) if _is_web_runtime else count
	var base_ang: float = atan2(base_dir.y, base_dir.x)
	for i: int in range(eff_count):
		var spread: float = (TAU * float(i) / float(maxi(1, eff_count))) + base_ang
		var speed: float = 125.0 + float((i * 53) % 185)
		_shards.append({
			"pos": origin_screen,
			"vel": Vector2(cos(spread) * speed, sin(spread) * speed * 0.85),
			"color": COL_WHITE if (i % 4 == 0) else color,
			"size": 4.5 + float(i % 3) * 2.4,
			"rot": spread,
			"spin": 9.0 if (i % 2 == 0) else -11.0,
			"age": 0.0,
			"life": 0.22 + float(i % 3) * 0.06,
		})
	var shard_cap: int = 28 if _is_web_runtime else 72
	while _shards.size() > shard_cap:
		_shards.pop_front()


func _draw() -> void:
	# 1. Silhuetas chapadas de Dash (Hyper Light Drifter)
	for ghost: Dictionary in _dash_ghosts:
		_draw_dash_ghost(ghost)

	# 2. Linhas de velocidade do Dash
	for line: Dictionary in _speed_lines:
		var t: float = 1.0 - clampf(float(line.get("age", 0.0)) / maxf(0.01, float(line.get("life", 0.15))), 0.0, 1.0)
		var st: Vector2 = line.get("start", Vector2.ZERO) as Vector2
		var dir_v: Vector2 = line.get("dir", Vector2.LEFT) as Vector2
		var length: float = float(line.get("length", 50.0)) * (0.4 + 0.6 * t)
		var col: Color = line.get("color", COL_CYAN) as Color
		col.a = t
		draw_line(st, st + dir_v * length, COL_INK, 4.4 * t, not _is_web_runtime)
		draw_line(st, st + dir_v * length, col, 2.2 * t, not _is_web_runtime)

	# 3. Smear frames graficos de golpe (Hollow Knight + Hades)
	for sl: Dictionary in _slashes:
		_draw_slash_smear(sl)

	# 4. Aneis facetados & Estrelas ritmicas de impacto (Hi-Fi RUSH + Dead Cells)
	for burst: Dictionary in _bursts:
		_draw_burst(burst)

	# 5. Estilhacos geometricos de vitral com contorno de nanquim
	for sh: Dictionary in _shards:
		var t_sh: float = 1.0 - clampf(float(sh.get("age", 0.0)) / maxf(0.01, float(sh.get("life", 0.25))), 0.0, 1.0)
		var p: Vector2 = sh.get("pos", Vector2.ZERO) as Vector2
		var sz: float = float(sh.get("size", 5.0)) * (0.35 + 0.65 * t_sh)
		var rot: float = float(sh.get("rot", 0.0))
		var col_sh: Color = sh.get("color", COL_CYAN) as Color
		col_sh.a = clampf(t_sh * 1.3, 0.0, 1.0)
		var diamond: PackedVector2Array = PackedVector2Array([
			p + Vector2(cos(rot) * sz * 1.45, sin(rot) * sz * 1.45),
			p + Vector2(cos(rot + 1.57) * sz * 0.45, sin(rot + 1.57) * sz * 0.45),
			p + Vector2(cos(rot + PI) * sz * 0.9, sin(rot + PI) * sz * 0.9),
			p + Vector2(cos(rot - 1.57) * sz * 0.45, sin(rot - 1.57) * sz * 0.45),
		])
		draw_colored_polygon(diamond, col_sh)
		var closed_d: PackedVector2Array = diamond.duplicate()
		closed_d.append(diamond[0])
		draw_polyline(closed_d, Color(COL_INK.r, COL_INK.g, COL_INK.b, col_sh.a), 1.3, not _is_web_runtime)

	# 6. Breve flash de impacto (impact frame de alto contraste no Perfect Parry)
	if _impact_flash_timer > 0.0:
		var f_alpha: float = clampf((_impact_flash_timer / 0.048) * 0.16, 0.0, 0.18)
		draw_rect(Rect2(0.0, 0.0, 1280.0, 720.0), Color(_impact_flash_color.r, _impact_flash_color.g, _impact_flash_color.b, f_alpha), true)


func _draw_dash_ghost(ghost: Dictionary) -> void:
	var t: float = 1.0 - clampf(float(ghost.get("age", 0.0)) / maxf(0.01, float(ghost.get("life", 0.20))), 0.0, 1.0)
	# Degrau duro de opacidade (visual grafico, nao fumaca borrada)
	var stepped_alpha: float = 0.78 if t > 0.55 else (0.46 if t > 0.22 else 0.20)
	var pos: Vector2 = ghost.get("pos", Vector2.ZERO) as Vector2
	var col: Color = ghost.get("color", COL_CYAN) as Color
	col.a = stepped_alpha

	var sil: PackedVector2Array = PackedVector2Array([
		pos + Vector2(0.0, -68.0),
		pos + Vector2(11.0, -52.0),
		pos + Vector2(16.0, -34.0),
		pos + Vector2(12.0, -6.0),
		pos + Vector2(6.0, 0.0),
		pos + Vector2(-9.0, 0.0),
		pos + Vector2(-17.0, -24.0),
		pos + Vector2(-14.0, -50.0),
	])
	draw_colored_polygon(sil, col)
	var closed_s: PackedVector2Array = sil.duplicate()
	closed_s.append(sil[0])
	draw_polyline(closed_s, Color(COL_INK.r, COL_INK.g, COL_INK.b, stepped_alpha * 0.9), 1.8, not _is_web_runtime)

	var plume: PackedVector2Array = ghost.get("plume", PackedVector2Array()) as PackedVector2Array
	if plume.size() >= 3:
		var shifted: PackedVector2Array = PackedVector2Array()
		for pt: Vector2 in plume:
			shifted.append(pos + pt)
		draw_polyline(shifted, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, stepped_alpha * 0.85), 3.0, not _is_web_runtime)


func _draw_slash_smear(sl: Dictionary) -> void:
	var age: float = float(sl.get("age", 0.0))
	var life: float = maxf(0.01, float(sl.get("life", 0.16)))
	var p: float = clampf(age / life, 0.0, 1.0)
	var fade: float = 1.0 - smoothstep(0.50, 1.0, p)

	var origin: Vector2 = sl.get("origin", Vector2.ZERO) as Vector2
	var base_angle: float = float(sl.get("angle", 0.0))
	var reach: float = float(sl.get("reach", 110.0)) * lerpf(0.94, 1.06, p)
	var half_arc: float = float(sl.get("half_arc", 0.95))
	var flip: float = float(sl.get("flip", 1.0))
	var grade: String = str(sl.get("grade", RhythmJudge.GRADE_PERFECT))
	var col: Color = sl.get("color", COL_CYAN) as Color

	var segs: int = 12 if _is_web_runtime else 20
	var outer_pts: PackedVector2Array = PackedVector2Array()
	var mid_pts: PackedVector2Array = PackedVector2Array()
	var inner_pts: PackedVector2Array = PackedVector2Array()

	# Crescente assimetrico pontiagudo (grosso na frente do golpe, fino na cauda — estilo Hollow Knight/Hades)
	var max_thick: float = 0.44 if grade == RhythmJudge.GRADE_PERFECT else (0.34 if grade == RhythmJudge.GRADE_GREAT else 0.22)
	for i: int in range(segs + 1):
		var u: float = float(i) / float(segs)
		# Cauda recua conforme p avanca, criando sensacao de velocidade cortante!
		var span_u: float = lerpf(p * 0.38, 1.0, u)
		var ang: float = base_angle + lerpf(-half_arc, half_arc, span_u) * flip
		var taper: float = sin(u * PI) * (0.45 + 0.55 * u)
		var r_out: float = reach * (0.86 + 0.14 * sin(u * PI))
		var r_in: float = r_out * (1.0 - max_thick * taper)
		var r_mid: float = lerpf(r_in, r_out, 0.72)

		var dv: Vector2 = Vector2(cos(ang), sin(ang) * y_scale)
		outer_pts.append(origin + dv * r_out)
		mid_pts.append(origin + dv * r_mid)
		inner_pts.append(origin + dv * r_in)

	# 1) Silhueta de contorno de nanquim por tras do corte
	var full_ribbon: PackedVector2Array = _stitch_ribbon(outer_pts, inner_pts)
	draw_colored_polygon(full_ribbon, Color(col.r, col.g, col.b, 0.92 * fade))

	# 2) Borda externa branco puro afiada (edge flash)
	var white_ribbon: PackedVector2Array = _stitch_ribbon(outer_pts, mid_pts)
	draw_colored_polygon(white_ribbon, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, 0.96 * fade))

	# 3) Fendas graficas de nanquim (estilo vitral rachado / traco de pincel seco — tira 100% a cara de IA!)
	if grade != RhythmJudge.GRADE_OFF_BEAT and segs >= 12:
		var i_a: int = int(segs * 0.25)
		var i_b: int = int(segs * 0.50)
		var i_c: int = int(segs * 0.72)
		var slit_a: PackedVector2Array = PackedVector2Array([
			inner_pts[i_a].lerp(mid_pts[i_a], 0.35),
			inner_pts[i_b].lerp(mid_pts[i_b], 0.55),
			inner_pts[i_c].lerp(mid_pts[i_c], 0.25),
		])
		draw_polyline(slit_a, Color(COL_INK.r, COL_INK.g, COL_INK.b, 0.88 * fade), 2.8, not _is_web_runtime)

	# 4) Contorno fino de nanquim na aresta externa
	draw_polyline(outer_pts, Color(COL_INK.r, COL_INK.g, COL_INK.b, 0.75 * fade), 1.6, not _is_web_runtime)


func _draw_burst(burst: Dictionary) -> void:
	var age: float = float(burst.get("age", 0.0))
	var life: float = maxf(0.01, float(burst.get("life", 0.22)))
	var p: float = clampf(age / life, 0.0, 1.0)
	var fade: float = 1.0 - p
	var pos: Vector2 = burst.get("pos", Vector2.ZERO) as Vector2
	var col: Color = burst.get("color", COL_CYAN) as Color
	var max_r: float = float(burst.get("max_radius", 50.0))
	var sides: int = int(burst.get("sides", 8))
	var is_floor: bool = bool(burst.get("is_floor", false))
	var star_sz: float = float(burst.get("star_size", 0.0))

	# Anel poligonal duro expandindo
	var r: float = lerpf(8.0, max_r, 1.0 - pow(1.0 - p, 2.0))
	var ring: PackedVector2Array = PackedVector2Array()
	for i: int in range(sides + 1):
		var ang: float = (TAU * float(i % sides)) / float(sides)
		ring.append(pos + Vector2(cos(ang) * r, sin(ang) * r * (y_scale if is_floor else 0.90)))
	draw_polyline(ring, Color(COL_INK.r, COL_INK.g, COL_INK.b, 0.75 * fade), 4.2, not _is_web_runtime)
	draw_polyline(ring, Color(col.r, col.g, col.b, 0.95 * fade), 2.2, not _is_web_runtime)

	# Estrela geometrica de 4 pontas (Hi-Fi RUSH / Hades)
	if star_sz > 1.0:
		var s: float = star_sz * (0.45 + 0.85 * sin(minf(p * 1.4, 1.0) * PI * 0.5)) * (1.0 - p * 0.45)
		var inner_s: float = s * 0.22
		var star: PackedVector2Array = PackedVector2Array()
		for k: int in range(8):
			var ang_s: float = (TAU * float(k)) / 8.0
			var rad_s: float = s if (k % 2 == 0) else inner_s
			star.append(pos + Vector2(cos(ang_s) * rad_s, sin(ang_s) * rad_s))
		draw_colored_polygon(star, Color(COL_WHITE.r, COL_WHITE.g, COL_WHITE.b, 0.95 * fade))
		var closed_star: PackedVector2Array = star.duplicate()
		closed_star.append(star[0])
		draw_polyline(closed_star, Color(col.r, col.g, col.b, 0.95 * fade), 2.0, not _is_web_runtime)


func _stitch_ribbon(outer_pts: PackedVector2Array, inner_pts: PackedVector2Array) -> PackedVector2Array:
	var poly: PackedVector2Array = PackedVector2Array()
	for pt: Vector2 in outer_pts:
		poly.append(pt)
	for i: int in range(inner_pts.size() - 1, -1, -1):
		poly.append(inner_pts[i])
	return poly
