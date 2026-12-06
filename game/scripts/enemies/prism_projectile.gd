class_name PrismProjectile
extends Node2D

## Projetil prismatico da Sprint 6 (disparado por PrismaEnemy e SeraphBoss).
## - Em voo inimigo: agulha Esmeralda (Prisma) ou Rubi/Ambar (Serafim) com nucleo branco HDR
## - Ao sofrer PERFECT PARRY do Orfeu: inverte rota para o remetente (1.65x velocidade),
##   muda para Ciano prismatico HDR e causa dano massivo (140) no inimigo ou Boss!

signal projectile_reflected(proj: PrismProjectile)
signal projectile_hit_player(proj: PrismProjectile, outcome: String)

const COL_INK: Color = Color(0.024, 0.024, 0.044, 0.95)
const COL_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COL_WHITE: Color = Color(0.965, 0.995, 1.0, 1.0)
const COL_EMERALD: Color = Color(0.204, 0.827, 0.600, 1.0)

const DEFAULT_SPEED_PX: float = 215.0
const REFLECT_SPEED_MUL: float = 1.85
const DEFAULT_PLAYER_DAMAGE: int = 10
const DEFAULT_REFLECT_DAMAGE: int = 140
const HIT_RADIUS: float = 14.0
const MAX_LIFETIME_SEC: float = 4.2

var geometry: ArenaGeometry = ArenaGeometry.new()
var logical_pos: Vector2 = Vector2.ZERO
var direction: Vector2 = Vector2.DOWN
var speed_px_sec: float = DEFAULT_SPEED_PX
var damage_to_player: int = DEFAULT_PLAYER_DAMAGE
var damage_on_reflect: int = DEFAULT_REFLECT_DAMAGE
var bolt_color: Color = COL_EMERALD
var source_type: String = "PRISMA"
var source_node: Node2D = null
var reflected: bool = false
var is_expired: bool = false

var _age_sec: float = 0.0
var _trail_screen: Array[Vector2] = []
var _is_web_runtime: bool = false

static var _shared_unshaded_mat: CanvasItemMaterial = null


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")
	z_index = 8
	if _shared_unshaded_mat == null:
		_shared_unshaded_mat = CanvasItemMaterial.new()
		_shared_unshaded_mat.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	material = _shared_unshaded_mat


func setup(
	p_geometry: ArenaGeometry,
	start_logical: Vector2,
	dir_logical: Vector2,
	p_speed: float = DEFAULT_SPEED_PX,
	p_player_damage: int = DEFAULT_PLAYER_DAMAGE,
	p_color: Color = COL_EMERALD,
	p_source_type: String = "PRISMA",
	p_source_node: Node2D = null
) -> void:
	if p_geometry != null:
		geometry = p_geometry
	logical_pos = start_logical
	direction = dir_logical.normalized() if dir_logical.length_squared() > 0.001 else Vector2.DOWN
	speed_px_sec = maxf(60.0, p_speed)
	damage_to_player = maxi(1, p_player_damage)
	bolt_color = p_color
	source_type = p_source_type
	source_node = p_source_node
	reflected = false
	is_expired = false
	_age_sec = 0.0
	_trail_screen.clear()
	_sync_screen_position()


func step_projectile(delta: float, knight: PrismaticKnight) -> String:
	if is_expired:
		return ""
	var safe_delta: float = maxf(delta, 0.0)
	_age_sec += safe_delta

	_trail_screen.append(position)
	var max_trail: int = 3 if _is_web_runtime else 6
	if _trail_screen.size() > max_trail:
		_trail_screen.pop_front()

	logical_pos += direction * (speed_px_sec * safe_delta)
	_sync_screen_position()

	if _age_sec >= MAX_LIFETIME_SEC or logical_pos.length() > geometry.radius + 58.0:
		is_expired = true
		queue_redraw()
		return "EXPIRED"

	if not reflected and knight != null and not knight.is_defeated:
		var dist_k: float = logical_pos.distance_to(knight.logical_pos)
		if dist_k <= HIT_RADIUS + PrismaticKnight.BODY_RADIUS:
			var outcome: String = knight.consume_incoming_hit(logical_pos, damage_to_player)
			if outcome == "PERFECT_PARRY":
				_reflect_from_knight(knight)
				projectile_reflected.emit(self)
				queue_redraw()
				return "REFLECTED"
			elif outcome == "BLOCKED" or outcome == "GUARDED":
				is_expired = true
				projectile_hit_player.emit(self, outcome)
				queue_redraw()
				return outcome
			elif outcome == "HIT":
				is_expired = true
				projectile_hit_player.emit(self, outcome)
				queue_redraw()
				return "HIT"
			# Em DODGED (i-frames do Dash), o projetil atravessa limpo sem expirar!

	queue_redraw()
	return ""


func try_slice_by_attack(
	origin_logical: Vector2,
	attack_aim_dir: Vector2,
	reach_px: float,
	half_arc_rad: float,
	_grade: String
) -> bool:
	if is_expired or reflected:
		return false
	var to_bolt: Vector2 = logical_pos - origin_logical
	var dist: float = to_bolt.length()
	if dist > reach_px + HIT_RADIUS + 10.0:
		return false
	var norm_aim: Vector2 = attack_aim_dir.normalized() if attack_aim_dir.length_squared() > 0.001 else Vector2(0.0, -1.0)
	var in_arc: bool = dist <= (HIT_RADIUS + 28.0)
	if not in_arc and dist > 0.001:
		var cos_ang: float = clampf(norm_aim.dot(to_bolt / dist), -1.0, 1.0)
		in_arc = acos(cos_ang) <= (half_arc_rad + 0.30)
	if not in_arc:
		return false
	is_expired = true
	queue_redraw()
	return true


func _reflect_from_knight(knight: PrismaticKnight) -> void:
	reflected = true
	speed_px_sec *= REFLECT_SPEED_MUL
	bolt_color = COL_CYAN
	_age_sec = 0.0
	_trail_screen.clear()

	# Redireciona diretamente ao remetente vivo (ou inverte rota)
	var target_dir: Vector2 = -direction
	if is_instance_valid(source_node) and source_node.get("logical_pos") is Vector2:
		var src_pos: Vector2 = source_node.get("logical_pos") as Vector2
		var to_src: Vector2 = src_pos - knight.logical_pos
		if to_src.length_squared() > 4.0:
			target_dir = to_src.normalized()
	direction = target_dir
	logical_pos = knight.logical_pos + direction * (PrismaticKnight.BODY_RADIUS + HIT_RADIUS + 4.0)
	_sync_screen_position()


func _sync_screen_position() -> void:
	position = geometry.logical_to_screen(logical_pos)


func _draw() -> void:
	if is_expired:
		return
	var dir_s: Vector2 = Vector2(direction.x, direction.y * geometry.y_scale).normalized()
	if dir_s.length_squared() < 0.001:
		dir_s = Vector2.DOWN
	var perp: Vector2 = Vector2(-dir_s.y, dir_s.x)
	var draw_pos: Vector2 = Vector2(0.0, -24.0)

	# Sombra eliptica sutil no piso
	draw_circle(Vector2.ZERO, 6.0, Color(0.015, 0.015, 0.032, 0.45))

	# Rastro cinetico atras do projetil
	var trail_col: Color = COL_CYAN if reflected else bolt_color
	for i: int in range(_trail_screen.size()):
		var frac: float = float(i + 1) / float(_trail_screen.size() + 1)
		var local_pt: Vector2 = (_trail_screen[i] - position) + draw_pos
		draw_circle(local_pt, (4.8 if reflected else 3.4) * frac, Color(trail_col.r, trail_col.g, trail_col.b, 0.48 * frac))

	# Agulha prismatica facetada com contorno de tinta preta + nucleo branco HDR
	var scale_m: float = 1.28 if reflected else 1.05
	var needle: PackedVector2Array = PackedVector2Array([
		draw_pos + dir_s * (18.0 * scale_m),
		draw_pos + perp * (5.6 * scale_m),
		draw_pos - dir_s * (13.0 * scale_m),
		draw_pos - perp * (5.6 * scale_m),
	])
	var hdr_col: Color = Color(trail_col.r * 1.35, trail_col.g * 1.35, trail_col.b * 1.35, 1.0)
	var aa: bool = not _is_web_runtime
	draw_colored_polygon(needle, hdr_col)
	draw_line(draw_pos - dir_s * (7.0 * scale_m), draw_pos + dir_s * (14.5 * scale_m), Color(1.4, 1.45, 1.5, 1.0), 2.6 * scale_m, aa)
	var closed: PackedVector2Array = needle.duplicate()
	closed.append(needle[0])
	draw_polyline(closed, COL_INK, 2.0, aa)
