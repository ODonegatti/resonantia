class_name GraceCrossPickup
extends Node2D

## Coletavel ambiental de cura da Sprint 6 — CRUZ DE GRACA (Vitral Gotico Luminoso).
## - Restaura +25 HP imediatamente ao tocar, dar Dash atraves ou golpear com a lamina
## - Coleta em Dash/Ataque na batida (PERFECT/GREAT) concede +150 Score bonus (GRACE +25 HP!)
## - Em HP cheio (100/100) nao desperdice: converte em OVERCHIME +200 para busca de Rank S
## - Visual: Cruz ogival gotica em Ouro-Marfim HDR + feixe vertical da catedral + PointLight2D.

signal grace_collected(
	pickup: GraceCrossPickup,
	healed_hp: int,
	bonus_score: int,
	is_overchime: bool,
	is_rhythm_bonus: bool
)

const HEAL_AMOUNT: int = 25
const RHYTHM_BONUS_SCORE: int = 150
const OVERCHIME_BONUS_SCORE: int = 200
const PICKUP_RADIUS: float = 34.0
const LIFETIME_BEATS: int = 12
const EXPIRE_WARN_BEATS: int = 3

const COL_INK: Color = Color(0.024, 0.024, 0.044, 0.94)
const COL_GOLD_PANE: Color = Color(1.0, 0.875, 0.420, 1.0)
const COL_GOLD_HDR: Color = Color(1.42, 1.20, 0.52, 1.0)
const COL_IVORY_HDR: Color = Color(1.32, 1.29, 1.16, 1.0)
const COL_HALO_WARM: Color = Color(1.0, 0.92, 0.62, 1.0)
const COL_SKY_RIM: Color = Color(0.76, 0.94, 1.0, 1.0)

var geometry: ArenaGeometry = ArenaGeometry.new()
var logical_pos: Vector2 = Vector2.ZERO
var is_collected: bool = false
var is_expired: bool = false

var _age_sec: float = 0.0
var _spawn_anim: float = 0.0
var _beat_pulse: float = 0.0
var _beats_lived: int = 0
var _sanctuary_light: PointLight2D = null
var _is_web_runtime: bool = false

static var _shared_unshaded_mat: CanvasItemMaterial = null


func _ready() -> void:
	_is_web_runtime = OS.has_feature("web")
	z_index = 6
	if _shared_unshaded_mat == null:
		_shared_unshaded_mat = CanvasItemMaterial.new()
		_shared_unshaded_mat.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	material = _shared_unshaded_mat
	_ensure_sanctuary_light()


func setup(p_geometry: ArenaGeometry, spawn_logical: Vector2) -> void:
	if p_geometry != null:
		geometry = p_geometry
	logical_pos = geometry.clamp_logical(spawn_logical, 42.0)
	is_collected = false
	is_expired = false
	_age_sec = 0.0
	_spawn_anim = 0.0
	_beat_pulse = 1.0
	_beats_lived = 0
	_ensure_sanctuary_light()
	_sync_screen_position()
	queue_redraw()


func on_beat(_beat_in_bar: int, strength: float) -> void:
	if is_collected or is_expired:
		return
	_beat_pulse = clampf(0.65 + strength * 0.45, 0.6, 1.15)
	_beats_lived += 1
	if _beats_lived >= LIFETIME_BEATS:
		is_expired = true
	queue_redraw()


func step_pickup(delta: float, knight: PrismaticKnight) -> bool:
	if is_collected or is_expired:
		return false
	var safe_delta: float = maxf(delta, 0.0)
	_age_sec += safe_delta
	_spawn_anim = minf(1.0, _spawn_anim + safe_delta * 4.2)
	_beat_pulse = maxf(0.0, _beat_pulse - safe_delta * 3.0)

	if _sanctuary_light != null:
		var warn_mul: float = _compute_visibility_alpha()
		_sanctuary_light.energy = (0.72 + _beat_pulse * 0.42) * _spawn_anim * warn_mul

	if knight != null and not knight.is_defeated:
		var dist: float = logical_pos.distance_to(knight.logical_pos)
		if dist <= PICKUP_RADIUS + PrismaticKnight.BODY_RADIUS:
			var dash_grade: String = knight.get_last_dash_grade()
			var is_rhythm_dash: bool = knight.is_dashing() and (
				dash_grade == RhythmJudge.GRADE_PERFECT or dash_grade == RhythmJudge.GRADE_GREAT
			)
			_collect_for_knight(knight, is_rhythm_dash)
			return true

	queue_redraw()
	return false


func try_collect_by_attack(
	origin_logical: Vector2,
	attack_aim_dir: Vector2,
	reach_px: float,
	half_arc_rad: float,
	judgment: Dictionary,
	knight: PrismaticKnight
) -> bool:
	if is_collected or is_expired or knight == null or knight.is_defeated:
		return false
	var to_cross: Vector2 = logical_pos - origin_logical
	var dist: float = to_cross.length()
	if dist > reach_px + PICKUP_RADIUS:
		return false
	var norm_aim: Vector2 = attack_aim_dir.normalized() if attack_aim_dir.length_squared() > 0.001 else Vector2(0.0, -1.0)
	var in_arc: bool = dist <= (PICKUP_RADIUS + 18.0)
	if not in_arc and dist > 0.001:
		var cos_ang: float = clampf(norm_aim.dot(to_cross / dist), -1.0, 1.0)
		in_arc = acos(cos_ang) <= (half_arc_rad + 0.30)
	if not in_arc:
		return false

	var grade: String = str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT))
	var is_on_beat: bool = (grade == RhythmJudge.GRADE_PERFECT or grade == RhythmJudge.GRADE_GREAT)
	_collect_for_knight(knight, is_on_beat)
	return true


func get_beats_remaining() -> int:
	return maxi(0, LIFETIME_BEATS - _beats_lived)


static func get_shatter_palette() -> Array[Color]:
	return [COL_GOLD_PANE, COL_IVORY_HDR, COL_SKY_RIM]


func _collect_for_knight(knight: PrismaticKnight, is_rhythm_bonus: bool) -> void:
	is_collected = true
	var healed: int = knight.heal(HEAL_AMOUNT)
	var is_overchime: bool = healed <= 0
	var bonus_score: int = OVERCHIME_BONUS_SCORE if is_overchime else (RHYTHM_BONUS_SCORE if is_rhythm_bonus else 0)
	if _sanctuary_light != null:
		_sanctuary_light.energy = 0.0
	grace_collected.emit(self, healed, bonus_score, is_overchime, is_rhythm_bonus)
	queue_redraw()


func _sync_screen_position() -> void:
	position = geometry.logical_to_screen(logical_pos)


func _compute_visibility_alpha() -> float:
	var rem: int = LIFETIME_BEATS - _beats_lived
	if rem > EXPIRE_WARN_BEATS:
		return 1.0
	return 0.48 + 0.52 * absf(sin(_age_sec * 11.0))


func _ensure_sanctuary_light() -> void:
	if _sanctuary_light != null or OS.has_feature("web"):
		return
	var light: PointLight2D = PointLight2D.new()
	light.name = "SanctuaryLight"
	light.position = Vector2(0.0, -18.0)
	light.color = COL_HALO_WARM
	light.energy = 0.85
	light.texture_scale = 1.15
	light.blend_mode = Light2D.BLEND_MODE_ADD
	var grad: Gradient = Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.42, 1.0])
	grad.colors = PackedColorArray([
		Color(1.0, 1.0, 1.0, 1.0),
		Color(1.0, 0.92, 0.68, 0.35),
		Color(1.0, 0.85, 0.45, 0.0),
	])
	var tex: GradientTexture2D = GradientTexture2D.new()
	tex.width = 128
	tex.height = 128
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.gradient = grad
	light.texture = tex
	add_child(light)
	_sanctuary_light = light


func _draw() -> void:
	if is_collected or is_expired:
		return

	var vis_a: float = _spawn_anim * _compute_visibility_alpha()
	var scale_pop: float = lerpf(0.25, 1.0, ease(_spawn_anim, -2.2)) * (1.0 + _beat_pulse * 0.09)
	var hover_y: float = -26.0 + sin(_age_sec * 4.2) * 4.2 - _beat_pulse * 4.5

	# 1. Feixe vertical suave da catedral (legibilidade instantanea na arena)
	var beam_top: float = -182.0
	var beam_w_top: float = 9.0 + _beat_pulse * 3.5
	var beam_w_bot: float = 24.0 + _beat_pulse * 5.0
	var beam_poly: PackedVector2Array = PackedVector2Array([
		Vector2(-beam_w_top, beam_top),
		Vector2(beam_w_top, beam_top),
		Vector2(beam_w_bot, 4.0),
		Vector2(-beam_w_bot, 4.0),
	])
	var beam_cols: PackedColorArray = PackedColorArray([
		Color(COL_HALO_WARM.r, COL_HALO_WARM.g, COL_HALO_WARM.b, 0.0),
		Color(COL_HALO_WARM.r, COL_HALO_WARM.g, COL_HALO_WARM.b, 0.0),
		Color(COL_HALO_WARM.r, COL_HALO_WARM.g, COL_HALO_WARM.b, (0.14 + _beat_pulse * 0.08) * vis_a),
		Color(COL_HALO_WARM.r, COL_HALO_WARM.g, COL_HALO_WARM.b, (0.14 + _beat_pulse * 0.08) * vis_a),
	])
	draw_polygon(beam_poly, beam_cols)

	# 2. Anel runico eliptico no piso 3/4 (contrai no pulso da batida)
	var aa: bool = not _is_web_runtime
	var ring_segs: int = 20 if _is_web_runtime else 32
	var ring_r: float = (26.0 + _beat_pulse * 7.5) * _spawn_anim
	var ring_pts: PackedVector2Array = PackedVector2Array()
	for i: int in range(ring_segs + 1):
		var a: float = (float(i) / float(ring_segs)) * TAU
		ring_pts.append(Vector2(cos(a) * ring_r, sin(a) * ring_r * geometry.y_scale))
	draw_colored_polygon(ring_pts, Color(COL_GOLD_PANE.r, COL_GOLD_PANE.g, COL_GOLD_PANE.b, 0.14 * vis_a))
	draw_polyline(ring_pts, Color(COL_HALO_WARM.r, COL_HALO_WARM.g, COL_HALO_WARM.b, (0.62 + _beat_pulse * 0.30) * vis_a), 1.8, aa)

	# 4 pontas de diamante cardeais ao redor do anel do piso
	for k: int in range(4):
		var ca: float = float(k) * (PI * 0.5) + _age_sec * 0.75
		var pip_c: Vector2 = Vector2(cos(ca) * (ring_r + 3.0), sin(ca) * (ring_r + 3.0) * geometry.y_scale)
		draw_circle(pip_c, 2.2, Color(COL_IVORY_HDR.r, COL_IVORY_HDR.g, COL_IVORY_HDR.b, 0.85 * vis_a))

	# 3. Halo radial atras da Cruz de Vitral
	var center: Vector2 = Vector2(0.0, hover_y)
	draw_circle(center, (24.0 + _beat_pulse * 6.0) * scale_pop, Color(COL_GOLD_PANE.r, COL_GOLD_PANE.g, COL_GOLD_PANE.b, 0.22 * vis_a))
	draw_circle(center, 15.0 * scale_pop, Color(COL_SKY_RIM.r, COL_SKY_RIM.g, COL_SKY_RIM.b, 0.16 * vis_a))

	# 4. Cruz Gotica Ogival de Vitral (12 vertices com pontas afiadas de catedral)
	var s: float = scale_pop
	var arm_w: float = 4.6 * s
	var flare: float = 6.2 * s
	var top_y: float = -19.5 * s
	var bot_y: float = 22.5 * s
	var side_x: float = 15.0 * s
	var bar_y: float = -3.0 * s
	var cross_pts: PackedVector2Array = PackedVector2Array([
		center + Vector2(0.0, top_y),                           # Ponta superior
		center + Vector2(flare, top_y + 5.0 * s),
		center + Vector2(arm_w, bar_y - arm_w),                 # Entroncamento sup-dir
		center + Vector2(side_x - 4.5 * s, bar_y - flare),
		center + Vector2(side_x, bar_y),                        # Ponta direita
		center + Vector2(side_x - 4.5 * s, bar_y + flare),
		center + Vector2(arm_w, bar_y + arm_w),                 # Entroncamento inf-dir
		center + Vector2(flare, bot_y - 5.5 * s),
		center + Vector2(0.0, bot_y),                           # Ponta inferior longa
		center + Vector2(-flare, bot_y - 5.5 * s),
		center + Vector2(-arm_w, bar_y + arm_w),                # Entroncamento inf-esq
		center + Vector2(-side_x + 4.5 * s, bar_y + flare),
		center + Vector2(-side_x, bar_y),                       # Ponta esquerda
		center + Vector2(-side_x + 4.5 * s, bar_y - flare),
		center + Vector2(-arm_w, bar_y - arm_w),                # Entroncamento sup-esq
		center + Vector2(-flare, top_y + 5.0 * s),
	])
	var gold_col: Color = Color(COL_GOLD_HDR.r, COL_GOLD_HDR.g, COL_GOLD_HDR.b, vis_a)
	draw_colored_polygon(cross_pts, gold_col)

	# Nervuras internas luminosas em Marfim HDR
	var ivory_col: Color = Color(COL_IVORY_HDR.r, COL_IVORY_HDR.g, COL_IVORY_HDR.b, vis_a)
	draw_line(center + Vector2(0.0, top_y + 3.0 * s), center + Vector2(0.0, bot_y - 3.5 * s), ivory_col, 2.4 * s, aa)
	draw_line(center + Vector2(-side_x + 3.0 * s, bar_y), center + Vector2(side_x - 3.0 * s, bar_y), ivory_col, 2.4 * s, aa)

	# Gema central em diamante de cristal branco-ciano
	var gem_c: Vector2 = center + Vector2(0.0, bar_y)
	var gem_r: float = 5.4 * s
	var gem_pts: PackedVector2Array = PackedVector2Array([
		gem_c + Vector2(0.0, -gem_r),
		gem_c + Vector2(gem_r * 0.85, 0.0),
		gem_c + Vector2(0.0, gem_r),
		gem_c + Vector2(-gem_r * 0.85, 0.0),
	])
	draw_colored_polygon(gem_pts, ivory_col)

	# Contorno chumbo gotico de vitral
	var closed: PackedVector2Array = cross_pts.duplicate()
	closed.append(cross_pts[0])
	draw_polyline(closed, Color(COL_INK.r, COL_INK.g, COL_INK.b, COL_INK.a * vis_a), 2.3, aa)
	var gem_closed: PackedVector2Array = gem_pts.duplicate()
	gem_closed.append(gem_pts[0])
	draw_polyline(gem_closed, Color(COL_INK.r, COL_INK.g, COL_INK.b, 0.72 * vis_a), 1.4, aa)

	# 5. Particulas douradas ascendentes ao redor da Cruz
	for m: int in range(3):
		var ph: float = fmod(_age_sec * 0.85 + float(m) * 0.333, 1.0)
		var ang: float = float(m) * 2.1 + _age_sec * 2.2
		var mx: float = cos(ang) * (13.0 + ph * 8.0)
		var my: float = 2.0 - ph * 54.0
		var ma: float = sin(ph * PI) * 0.88 * vis_a
		draw_circle(Vector2(mx, my), 1.9 * (1.0 - ph * 0.4), Color(COL_IVORY_HDR.r, COL_IVORY_HDR.g, COL_IVORY_HDR.b, ma))
