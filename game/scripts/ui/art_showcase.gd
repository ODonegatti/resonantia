class_name ArtShowcase
extends Node2D

## Galeria interativa de direcao de arte do RESONANTIA (Shift+F6 na Godot Desktop).
## Exibe lado a lado no palco real da Catedral:
## - Orfeu (OrfeuVisualRig)
## - Eco de Cristal (TrainingCrystal)
## - Shard (ShardVisualRig — Melee)
## - Prisma (PrismaVisualRig — Ranged)
## - Serafim da Rosacea (SeraphVisualRig — Boss)
## Teclas: [1] IDLE/CALM · [2] TELEGRAPH · [3] ATTACK · [4] DROP CLIMAX · [5] SHATTER TEST
##         [SPACE] Pausa/Retoma pulso 120 BPM · [R] Gira vista do Orfeu (FRONT/RIGHT/BACK/LEFT)

const MODE_IDLE: int = 1
const MODE_TELEGRAPH: int = 2
const MODE_ATTACK: int = 3
const MODE_DROP: int = 4
const MODE_SHATTER: int = 5

const ACCENT_CALM: Color = Color(0.659, 0.333, 0.969, 1.0)
const ACCENT_TELEGRAPH: Color = Color(0.063, 0.725, 0.506, 1.0)
const ACCENT_ATTACK: Color = Color(0.0, 0.898, 1.0, 1.0)
const ACCENT_DROP: Color = Color(0.957, 0.247, 0.369, 1.0)
const ACCENT_SHATTER: Color = Color(0.961, 0.620, 0.043, 1.0)

const COL_INK: Color = Color(0.024, 0.024, 0.044, 0.92)
const COL_BRASS: Color = Color(0.851, 0.643, 0.255, 0.95)
const COL_TEXT: Color = Color(0.941, 0.975, 1.0, 0.96)
const COL_MUTED: Color = Color(0.680, 0.740, 0.860, 0.88)

const BEAT_PERIOD_SEC: float = 0.500 # 120 BPM

@onready var backdrop_layer: CathedralBackdropLayer = $CathedralBackdropLayer as CathedralBackdropLayer
@onready var backdrop_rosacea: VitralPolygon = $BackdropRosacea as VitralPolygon
@onready var god_rays_rect: ColorRect = $GodRays as ColorRect
@onready var abyss_mist_rect: ColorRect = $AbyssMist as ColorRect
@onready var arena_floor: ArenaFloor = $ArenaFloor as ArenaFloor
@onready var training_crystal: TrainingCrystal = $ShowcaseLayer/TrainingCrystal as TrainingCrystal
@onready var orfeu_rig: OrfeuVisualRig = $ShowcaseLayer/OrfeuVisualRig as OrfeuVisualRig
@onready var shard_rig: ShardVisualRig = $ShowcaseLayer/ShardVisualRig as ShardVisualRig
@onready var prisma_rig: PrismaVisualRig = $ShowcaseLayer/PrismaVisualRig as PrismaVisualRig
@onready var seraph_rig: SeraphVisualRig = $ShowcaseLayer/SeraphVisualRig as SeraphVisualRig
@onready var vitral_shatter_fx: VitralShatterFx = $VitralShatterFx as VitralShatterFx
@onready var combat_vfx_layer: CombatVfxLayer = $CombatVfxLayer as CombatVfxLayer
@onready var gothic_parallax: GothicParallaxLayer = $GothicParallaxLayer as GothicParallaxLayer
@onready var mode_label: Label = $ShowcaseHud/TopBar/VBox/ModeLine as Label
@onready var controls_label: Label = $ShowcaseHud/TopBar/VBox/ControlsLine as Label

var geometry: ArenaGeometry = ArenaGeometry.new()
var current_mode: int = MODE_IDLE
var beat_pulse_enabled: bool = true

var _elapsed_sec: float = 0.0
var _beat_accum_sec: float = 0.0
var _beat_counter: int = 0
var _beat_pulse: float = 0.0
var _orfeu_facing_index: int = 0
var _orfeu_slash_progress: float = -1.0
var _orfeu_slash_flip: float = 1.0
var _accent_color: Color = ACCENT_CALM
var _target_accent: Color = ACCENT_CALM
var _section_intensity: float = 0.35
var _target_intensity: float = 0.35

const ORFEU_FACING_DIRS: Array[Vector2] = [
	Vector2(0.0, 1.0),   # FRONT
	Vector2(1.0, 0.0),   # RIGHT
	Vector2(0.0, -1.0),  # BACK
	Vector2(-1.0, 0.0),  # LEFT
]


func _ready() -> void:
	_setup_positions()
	set_showcase_mode(MODE_IDLE)
	step_showcase(0.016)


func _setup_positions() -> void:
	if arena_floor != null:
		arena_floor.position = geometry.center
		arena_floor.arena_radius = geometry.radius
		arena_floor.y_scale = geometry.y_scale
		arena_floor.rebuild_geometry()

	if training_crystal != null:
		training_crystal.setup(geometry)
		training_crystal.logical_pos = geometry.clamp_logical(Vector2(-188.0, -18.0), 36.0)
		training_crystal.position = geometry.logical_to_screen(training_crystal.logical_pos)
		training_crystal.bind_shatter_fx(vitral_shatter_fx)

	if shard_rig != null:
		shard_rig.y_scale = geometry.y_scale
		shard_rig.position = geometry.logical_to_screen(Vector2(-122.0, 102.0))

	if orfeu_rig != null:
		orfeu_rig.position = geometry.logical_to_screen(Vector2(0.0, 139.0))
		orfeu_rig.reset_chains(orfeu_rig.position)

	if prisma_rig != null:
		prisma_rig.y_scale = geometry.y_scale
		prisma_rig.position = geometry.logical_to_screen(Vector2(168.0, 37.0))

	if seraph_rig != null:
		seraph_rig.position = Vector2(640.0, 202.0)
		seraph_rig.wing_span_scale = 0.96


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_ev: InputEventKey = event as InputEventKey
		if not key_ev.pressed or key_ev.echo:
			return
		match key_ev.keycode:
			KEY_1:
				set_showcase_mode(MODE_IDLE)
			KEY_2:
				set_showcase_mode(MODE_TELEGRAPH)
			KEY_3:
				set_showcase_mode(MODE_ATTACK)
			KEY_4:
				set_showcase_mode(MODE_DROP)
			KEY_5:
				set_showcase_mode(MODE_SHATTER)
			KEY_SPACE:
				toggle_beat_pulse()
			KEY_R:
				cycle_orfeu_facing()


func _process(delta: float) -> void:
	var mouse_pos: Vector2 = get_viewport().get_mouse_position()
	var norm_focus: Vector2 = Vector2(
		clampf((mouse_pos.x - 640.0) / 640.0, -1.0, 1.0),
		clampf((mouse_pos.y - 360.0) / 360.0, -1.0, 1.0)
	)
	if backdrop_layer != null:
		backdrop_layer.set_focus_norm(norm_focus)
	if gothic_parallax != null:
		gothic_parallax.set_focus_norm(norm_focus)

	step_showcase(delta)


func toggle_beat_pulse() -> void:
	beat_pulse_enabled = not beat_pulse_enabled
	_refresh_hud_text()


func cycle_orfeu_facing() -> void:
	_orfeu_facing_index = (_orfeu_facing_index + 1) % ORFEU_FACING_DIRS.size()
	step_showcase(0.0)
	_refresh_hud_text()


func get_mode_name() -> String:
	match current_mode:
		MODE_TELEGRAPH:
			return "TELEGRAPH / CHARGE"
		MODE_ATTACK:
			return "ATTACK / STRIKE / FIRE"
		MODE_DROP:
			return "DROP / CLIMAX"
		MODE_SHATTER:
			return "SHATTER TEST (2.5D)"
		_:
			return "IDLE / CALM"


func set_showcase_mode(mode_id: int) -> void:
	current_mode = clampi(mode_id, MODE_IDLE, MODE_SHATTER)

	if training_crystal != null and training_crystal.is_shattered() and current_mode != MODE_SHATTER:
		training_crystal.reset_state()
		training_crystal.logical_pos = geometry.clamp_logical(Vector2(-188.0, -18.0), 36.0)
		training_crystal.position = geometry.logical_to_screen(training_crystal.logical_pos)

	match current_mode:
		MODE_IDLE:
			_target_accent = ACCENT_CALM
			_target_intensity = 0.35
			if shard_rig != null:
				shard_rig.set_state(ShardVisualRig.State.IDLE, 0.0)
			if prisma_rig != null:
				prisma_rig.set_state(PrismaVisualRig.State.IDLE, 0.0)
			if seraph_rig != null:
				seraph_rig.set_phase(SeraphVisualRig.Phase.CALM)
		MODE_TELEGRAPH:
			_target_accent = ACCENT_TELEGRAPH
			_target_intensity = 0.62
			if shard_rig != null:
				shard_rig.set_state(ShardVisualRig.State.TELEGRAPH, 0.35)
			if prisma_rig != null:
				prisma_rig.set_state(PrismaVisualRig.State.CHARGE_ONSET, 0.35)
			if seraph_rig != null:
				seraph_rig.set_phase(SeraphVisualRig.Phase.TELEGRAPH)
			if training_crystal != null:
				training_crystal.on_beat(4, 0.95)
		MODE_ATTACK:
			_target_accent = ACCENT_ATTACK
			_target_intensity = 0.78
			_trigger_attack_volley()
		MODE_DROP:
			_target_accent = ACCENT_DROP
			_target_intensity = 1.0
			if shard_rig != null:
				shard_rig.set_state(ShardVisualRig.State.TELEGRAPH, 0.55)
			if prisma_rig != null:
				prisma_rig.set_state(PrismaVisualRig.State.CHARGE_ONSET, 0.55)
			if seraph_rig != null:
				seraph_rig.set_phase(SeraphVisualRig.Phase.DROP_CLIMAX)
			if orfeu_rig != null:
				orfeu_rig.trigger_parry_flare()
		MODE_SHATTER:
			_target_accent = ACCENT_SHATTER
			_target_intensity = 0.88
			trigger_shatter_showcase()

	_refresh_hud_text()


func trigger_shatter_showcase() -> void:
	if shard_rig != null:
		shard_rig.set_state(ShardVisualRig.State.HURT, 0.0)
		if vitral_shatter_fx != null:
			vitral_shatter_fx.spawn_shatter(shard_rig.position, ShardVisualRig.get_shatter_palette(), 18, 1.05, 30.0)
	if prisma_rig != null:
		prisma_rig.set_state(PrismaVisualRig.State.HURT, 0.0)
		if vitral_shatter_fx != null:
			vitral_shatter_fx.spawn_shatter(prisma_rig.position, PrismaVisualRig.get_shatter_palette(), 18, 1.05, 38.0)
	if seraph_rig != null:
		seraph_rig.set_phase(SeraphVisualRig.Phase.HURT)
		if vitral_shatter_fx != null:
			vitral_shatter_fx.spawn_shatter(seraph_rig.position + Vector2(0.0, 26.0), SeraphVisualRig.get_shatter_palette(), 28, 1.30, 52.0)
	if training_crystal != null and vitral_shatter_fx != null:
		vitral_shatter_fx.spawn_shatter(training_crystal.position, [TrainingCrystal.COLOR_RUBY, TrainingCrystal.COLOR_AMETHYST, TrainingCrystal.COLOR_CYAN, TrainingCrystal.COLOR_WHITE], 16, 1.0, 34.0)
		if orfeu_rig != null:
			vitral_shatter_fx.spawn_parry_counter_beam(orfeu_rig.position + Vector2(0.0, -28.0), training_crystal.position + Vector2(0.0, -34.0), ACCENT_ATTACK)
	if combat_vfx_layer != null and orfeu_rig != null:
		combat_vfx_layer.spawn_impact_star(orfeu_rig.position + Vector2(0.0, -30.0), ACCENT_ATTACK, 34.0, true)


func _trigger_attack_volley() -> void:
	if shard_rig != null:
		shard_rig.set_state(ShardVisualRig.State.STRIKE, 1.0)
	if prisma_rig != null:
		prisma_rig.set_state(PrismaVisualRig.State.FIRE, 1.0)
	if seraph_rig != null:
		seraph_rig.set_phase(SeraphVisualRig.Phase.ATTACK)
	if training_crystal != null:
		training_crystal.spawn_training_wave()

	_orfeu_slash_progress = 0.0
	_orfeu_slash_flip = -_orfeu_slash_flip
	if orfeu_rig != null:
		orfeu_rig.trigger_beat_vibration(1.0)
		if combat_vfx_layer != null:
			var aim_v: Vector2 = ORFEU_FACING_DIRS[_orfeu_facing_index]
			combat_vfx_layer.spawn_slash_smear(
				orfeu_rig.position,
				aim_v,
				86.0,
				0.98,
				RhythmJudge.GRADE_PERFECT,
				ACCENT_ATTACK,
				_orfeu_slash_flip
			)


func step_showcase(delta: float) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	_elapsed_sec += safe_delta

	if beat_pulse_enabled:
		_beat_accum_sec += safe_delta
		while _beat_accum_sec >= BEAT_PERIOD_SEC:
			_beat_accum_sec -= BEAT_PERIOD_SEC
			_on_showcase_beat()

	_beat_pulse = maxf(0.0, _beat_pulse - safe_delta * 3.4)
	_accent_color = _accent_color.lerp(_target_accent, clampf(safe_delta * 6.0, 0.0, 1.0))
	_section_intensity = lerpf(_section_intensity, _target_intensity, clampf(safe_delta * 5.0, 0.0, 1.0))

	if _orfeu_slash_progress >= 0.0:
		_orfeu_slash_progress += safe_delta * 5.8
		if _orfeu_slash_progress >= 1.0:
			_orfeu_slash_progress = -1.0

	var beat_phase: float = clampf(_beat_accum_sec / BEAT_PERIOD_SEC, 0.0, 1.0)
	var bass_e: float = clampf(0.32 + 0.50 * _beat_pulse + 0.25 * _section_intensity, 0.0, 1.0)
	var mid_e: float = clampf(0.28 + 0.34 * sin(_elapsed_sec * 3.0) * 0.5 + 0.35 * _section_intensity, 0.0, 1.0)
	var high_e: float = clampf(0.24 + 0.42 * _beat_pulse + 0.25 * _section_intensity, 0.0, 1.0)

	# 1. Palco da Catedral (idêntico à CathedralArena)
	if backdrop_layer != null:
		backdrop_layer.apply_state(_beat_pulse, _section_intensity, _accent_color, safe_delta)
	if backdrop_rosacea != null:
		backdrop_rosacea.apply_beat_state(_beat_pulse, beat_phase, bass_e, mid_e, high_e, _accent_color, _elapsed_sec)
	if arena_floor != null:
		var player_uv: Vector2 = Vector2(0.5, 0.5 + (139.0 / geometry.radius) * 0.5)
		arena_floor.apply_beat_state(_beat_pulse, beat_phase, bass_e, mid_e, high_e, _section_intensity, _accent_color, _elapsed_sec, player_uv, 0.72 + 0.35 * _beat_pulse)
	if gothic_parallax != null:
		gothic_parallax.apply_atmosphere(_beat_pulse, high_e, _accent_color, _elapsed_sec, safe_delta)

	_update_stage_shader(god_rays_rect, bass_e, high_e)
	_update_mist_shader(abyss_mist_rect)

	# 2. Entidades em cena
	var orfeu_pos: Vector2 = orfeu_rig.position if orfeu_rig != null else Vector2(640.0, 526.0)
	if orfeu_rig != null:
		var aim_dir: Vector2 = ORFEU_FACING_DIRS[_orfeu_facing_index]
		var shield_r: float = 0.92 if (current_mode == MODE_TELEGRAPH or current_mode == MODE_DROP) else 0.0
		var is_parry: bool = current_mode == MODE_DROP
		orfeu_rig.update_rig({
			"aim_dir": aim_dir,
			"velocity_logical": Vector2.ZERO,
			"y_scale": geometry.y_scale,
			"walk_phase": 0.0,
			"beat_pulse": _beat_pulse,
			"slash_progress": _orfeu_slash_progress,
			"slash_flip": _orfeu_slash_flip,
			"slash_color": ACCENT_ATTACK,
			"slash_half_arc": 0.95,
			"dash_ratio": 0.0,
			"shield_ratio": shield_r,
			"shield_is_perfect_parry": is_parry,
			"shield_color": ACCENT_ATTACK,
			"flash_ratio": 0.28 * _beat_pulse if current_mode == MODE_DROP else 0.0,
			"flash_color": ACCENT_ATTACK,
			"hurt_ratio": 0.0,
		}, safe_delta)

	if shard_rig != null:
		var to_orfeu_s: Vector2 = (orfeu_pos - shard_rig.position).normalized()
		shard_rig.update_rig(to_orfeu_s, safe_delta)
		if current_mode == MODE_TELEGRAPH and shard_rig.telegraph_progress >= 0.99:
			shard_rig.telegraph_progress = 0.25

	if prisma_rig != null:
		var to_orfeu_p: Vector2 = (orfeu_pos - prisma_rig.position).normalized()
		prisma_rig.update_rig(to_orfeu_p, safe_delta)
		if current_mode == MODE_TELEGRAPH and prisma_rig.charge_progress >= 0.99:
			prisma_rig.charge_progress = 0.25

	if seraph_rig != null:
		var to_orfeu_b: Vector2 = (orfeu_pos - seraph_rig.position).normalized()
		seraph_rig.update_rig(to_orfeu_b, safe_delta)

	if training_crystal != null:
		training_crystal.step_crystal(safe_delta, null)

	if vitral_shatter_fx != null:
		vitral_shatter_fx.step_shatter(safe_delta)
	if combat_vfx_layer != null:
		combat_vfx_layer.step_vfx(safe_delta)

	queue_redraw()


func _on_showcase_beat() -> void:
	_beat_counter += 1
	var beat_in_bar: int = ((_beat_counter - 1) % 4) + 1
	var strength: float = 1.0 if beat_in_bar == 1 else 0.72
	_beat_pulse = strength

	if orfeu_rig != null:
		orfeu_rig.trigger_beat_vibration(strength)
	if shard_rig != null:
		shard_rig.pulse_on_beat(strength)
	if prisma_rig != null:
		prisma_rig.pulse_on_beat(strength)
	if seraph_rig != null:
		seraph_rig.pulse_on_beat(strength)
	if training_crystal != null:
		if current_mode == MODE_IDLE:
			training_crystal.on_beat(2, strength * 0.75)
		elif current_mode == MODE_TELEGRAPH and beat_in_bar == 4:
			training_crystal.on_beat(4, 1.0)

	if current_mode == MODE_ATTACK and (beat_in_bar == 1 or beat_in_bar == 3):
		_trigger_attack_volley()
	elif current_mode == MODE_DROP and beat_in_bar == 1 and orfeu_rig != null:
		orfeu_rig.trigger_parry_flare()


func _update_stage_shader(rect: ColorRect, bass_e: float, high_e: float) -> void:
	if rect == null or not (rect.material is ShaderMaterial):
		return
	var mat: ShaderMaterial = rect.material as ShaderMaterial
	mat.set_shader_parameter("u_pulse", _beat_pulse)
	mat.set_shader_parameter("u_bass", bass_e)
	mat.set_shader_parameter("u_high", high_e)
	mat.set_shader_parameter("u_section_intensity", _section_intensity)
	mat.set_shader_parameter("u_time", _elapsed_sec)
	mat.set_shader_parameter("u_accent_color", _accent_color)


func _update_mist_shader(rect: ColorRect) -> void:
	if rect == null or not (rect.material is ShaderMaterial):
		return
	var mat: ShaderMaterial = rect.material as ShaderMaterial
	mat.set_shader_parameter("u_time", _elapsed_sec)
	mat.set_shader_parameter("u_pulse", _beat_pulse)
	mat.set_shader_parameter("u_section_intensity", _section_intensity)
	mat.set_shader_parameter("u_accent_color", _accent_color)


func _refresh_hud_text() -> void:
	if mode_label != null:
		var pulse_txt: String = "ON" if beat_pulse_enabled else "OFF"
		var facing_txt: String = orfeu_rig.get_facing_name() if orfeu_rig != null else "FRONT"
		mode_label.text = "RESONANTIA · GALERIA DE ARTE   |   ESTADO: %s   |   PULSO 120 BPM: %s   |   ORFEU: %s" % [
			get_mode_name(),
			pulse_txt,
			facing_txt,
		]
	if controls_label != null:
		controls_label.text = "[1] IDLE/CALM   [2] TELEGRAPH   [3] ATTACK   [4] DROP CLIMAX   [5] SHATTER 2.5D   [SPACE] PULSO   [R] GIRAR ORFEU"


func _draw() -> void:
	var font: Font = ThemeDB.fallback_font
	if font == null:
		return
	# Placas sutis de identificacao sob cada entidade para conferencia visual rapida
	_draw_entity_tag(font, Vector2(640.0, 302.0), "SERAFIM DA ROSACEA · BOSS", ACCENT_DROP if current_mode == MODE_DROP else ACCENT_CALM)
	if training_crystal != null:
		_draw_entity_tag(font, training_crystal.position + Vector2(0.0, 26.0), "ECO DE CRISTAL", ACCENT_CALM)
	if shard_rig != null:
		_draw_entity_tag(font, shard_rig.position + Vector2(0.0, 26.0), "SHARD · MELEE", ACCENT_DROP)
	if orfeu_rig != null:
		_draw_entity_tag(font, orfeu_rig.position + Vector2(0.0, 28.0), "ORFEU · HEROI", ACCENT_ATTACK)
	if prisma_rig != null:
		_draw_entity_tag(font, prisma_rig.position + Vector2(0.0, 26.0), "PRISMA · RANGED", ACCENT_TELEGRAPH)


func _draw_entity_tag(font: Font, center_pt: Vector2, label_txt: String, accent: Color) -> void:
	var fsize: int = 12
	var sz: Vector2 = font.get_string_size(label_txt, HORIZONTAL_ALIGNMENT_CENTER, -1, fsize)
	var pad: Vector2 = Vector2(10.0, 4.0)
	var box: Rect2 = Rect2(center_pt - Vector2(sz.x * 0.5 + pad.x, sz.y * 0.5 + pad.y), sz + pad * 2.0)
	draw_rect(box, COL_INK, true)
	draw_rect(box, Color(accent.r, accent.g, accent.b, 0.78), false, 1.4)
	draw_string(font, Vector2(box.position.x + pad.x, box.position.y + sz.y + pad.y - 2.0), label_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, COL_TEXT)
