class_name ArenaGeometry
extends RefCounted

## Geometria da Arena em perspectiva Hibrida Top-Down 3/4.
## A simulacao de movimento, colisoes e spawn polar (EncounterChart v1) ocorre em espaco logico
## circular isotropico (raio = arena_radius), projetado para a tela com compressao vertical Y_SCALE.

const DEFAULT_CENTER: Vector2 = Vector2(640.0, 412.0)
const DEFAULT_RADIUS: float = 295.0
const DEFAULT_Y_SCALE: float = 0.82

var center: Vector2 = DEFAULT_CENTER
var radius: float = DEFAULT_RADIUS
var y_scale: float = DEFAULT_Y_SCALE


func _init(
	p_center: Vector2 = DEFAULT_CENTER,
	p_radius: float = DEFAULT_RADIUS,
	p_y_scale: float = DEFAULT_Y_SCALE
) -> void:
	center = p_center
	radius = maxf(32.0, p_radius)
	y_scale = clampf(p_y_scale, 0.35, 1.0)


func logical_to_screen(logical_pos: Vector2) -> Vector2:
	return Vector2(
		center.x + logical_pos.x,
		center.y + (logical_pos.y * y_scale)
	)


func screen_to_logical(screen_pos: Vector2) -> Vector2:
	return Vector2(
		screen_pos.x - center.x,
		(screen_pos.y - center.y) / y_scale
	)


func clamp_logical(logical_pos: Vector2, margin: float = 0.0) -> Vector2:
	var max_r: float = maxf(4.0, radius - maxf(0.0, margin))
	var dist: float = logical_pos.length()
	if dist > max_r and dist > 0.0001:
		return logical_pos * (max_r / dist)
	return logical_pos


func is_inside(logical_pos: Vector2, margin: float = 0.0) -> bool:
	var max_r: float = maxf(0.0, radius - maxf(0.0, margin))
	return logical_pos.length() <= max_r + 0.001


func polar_to_logical(angle_deg: float, radius_norm: float) -> Vector2:
	var rad: float = deg_to_rad(angle_deg)
	var r: float = clampf(radius_norm, 0.0, 1.0) * radius
	return Vector2(cos(rad) * r, sin(rad) * r)


func logical_to_norm(logical_pos: Vector2) -> Vector2:
	return Vector2(
		clampf(logical_pos.x / radius, -1.0, 1.0),
		clampf(logical_pos.y / radius, -1.0, 1.0)
	)


func logical_to_uv(logical_pos: Vector2) -> Vector2:
	return Vector2(
		0.5 + (logical_pos.x / (radius * 2.0)),
		0.5 + (logical_pos.y / (radius * 2.0))
	)


func build_ellipse_points(
	p_radius: float = -1.0,
	segments: int = 64,
	offset: Vector2 = Vector2.ZERO
) -> PackedVector2Array:
	var effective_r: float = radius if p_radius < 0.0 else p_radius
	var count: int = maxi(12, segments)
	var pts: PackedVector2Array = PackedVector2Array()
	pts.resize(count)
	for i: int in range(count):
		var angle: float = (TAU * float(i)) / float(count)
		pts[i] = offset + Vector2(cos(angle) * effective_r, sin(angle) * effective_r * y_scale)
	return pts
