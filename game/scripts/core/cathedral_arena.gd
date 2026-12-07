class_name CathedralArena
extends Node2D

## Cena principal da arena RESONANTIA em perspectiva Hibrida Top-Down 3/4.
## Orquestra fundo abissal, Rosacea-equalizador translucida, god-rays WebGL2,
## piso circular de vitral, arcos goticos em paralaxe, camera com screen-shake,
## RhythmClock v2 e WebBridge v2.

const COLOR_CALM: Color = Color(0.659, 0.333, 0.969, 1.0)      # #A855F7 Ametista
const COLOR_BUILDUP: Color = Color(0.063, 0.725, 0.506, 1.0)   # #10B981 Esmeralda
const COLOR_DROP: Color = Color(0.957, 0.247, 0.369, 1.0)      # #F43F5E Rubi
const COLOR_COOLDOWN: Color = Color(0.0, 0.898, 1.0, 1.0)      # #00E5FF Ciano

const CAMERA_BASE_POS: Vector2 = Vector2(640.0, 360.0)
const ROSACEA_BASE_POS: Vector2 = Vector2(640.0, 206.0)
const MAX_SHAKE_PX: float = 5.5
const SHAKE_DECAY_RATE: float = 24.0
const MAX_ACTIVE_SHARDS: int = 3
const MAX_ACTIVE_PRISMAS: int = 2
const MAX_ACTIVE_PROJECTILES: int = 28
const MAX_ACTIVE_GRACE_CROSSES: int = 1
const GRACE_SPAWN_CADENCE_BARS: int = 4
const GRACE_MERCY_CADENCE_BARS: int = 2
const GRACE_MERCY_HP_THRESHOLD: int = 45
const VICTORY_CELEBRATION_SEC: float = 1.0
const TRACK_MODE_SPIKE_LOOP: String = "SPIKE_LOOP"
const TRACK_MODE_FULL_TRACK: String = "FULL_TRACK"
const FULL_TRACK_DURATION_THRESHOLD_SEC: float = 20.5
const BOSS_SHATTER_BANNER_DURATION_SEC: float = 2.6

@export var auto_start_audio: bool = true

@onready var background_rect: ColorRect = $Background as ColorRect
@onready var backdrop_nave: CathedralBackdropLayer = $CathedralBackdropLayer as CathedralBackdropLayer
@onready var backdrop_rosacea: VitralPolygon = $BackdropRosacea as VitralPolygon
@onready var god_rays_rect: ColorRect = $GodRays as ColorRect
@onready var abyss_mist_rect: ColorRect = $AbyssMist as ColorRect
@onready var arena_floor: ArenaFloor = $ArenaFloor as ArenaFloor
@onready var lighting_rig: CathedralLightingRig = $CathedralLightingRig as CathedralLightingRig
@onready var encounter_director: EncounterDirector = $EncounterDirector as EncounterDirector
@onready var post_fx_rect: ColorRect = $CathedralPostFx as ColorRect
@onready var combat_layer: Node2D = $CombatLayer as Node2D
@onready var training_crystal: TrainingCrystal = $CombatLayer/TrainingCrystal as TrainingCrystal
@onready var knight: PrismaticKnight = $CombatLayer/PrismaticKnight as PrismaticKnight
@onready var vitral_shatter_fx: VitralShatterFx = $VitralShatterFx as VitralShatterFx
@onready var combat_vfx: CombatVfxLayer = $CombatVfxLayer as CombatVfxLayer
@onready var parallax_layer: GothicParallaxLayer = $GothicParallaxLayer as GothicParallaxLayer
@onready var beat_guide_overlay: BeatGuideOverlay = $BeatGuideOverlay as BeatGuideOverlay
@onready var arena_camera: Camera2D = $ArenaCamera as Camera2D
@onready var music_player: AudioStreamPlayer = $MusicPlayer as AudioStreamPlayer
@onready var rhythm_clock: RhythmClock = $RhythmClock as RhythmClock
@onready var rhythm_judge: RhythmJudge = $RhythmJudge as RhythmJudge
@onready var web_bridge: WebBridge = $WebBridge as WebBridge
@onready var arena_hud: ArenaHud = $ArenaHud as ArenaHud

var geometry: ArenaGeometry = ArenaGeometry.new()
var active_shards: Array[ShardEnemy] = []
var active_prismas: Array[PrismaEnemy] = []
var active_projectiles: Array[PrismProjectile] = []
var active_grace_crosses: Array[GraceCrossPickup] = []
var active_boss: SeraphBoss = null

var _grace_rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _bars_since_grace_spawn: int = 0
var _grace_spawn_serial: int = 0

var _current_accent_color: Color = COLOR_CALM
var _display_accent_color: Color = COLOR_CALM
var _beats_received_count: int = 0
var _chart_loaded_via_bridge: bool = false
var _last_chart_error: String = ""
var _standby_time_sec: float = 0.0
var _player_focus_logical: Vector2 = Vector2.ZERO
var _player_glow_strength: float = 0.55
var _shake_strength: float = 0.0
var _shake_phase: float = 0.0
var _hitstop_remaining_sec: float = 0.0
var _resume_input_grace_sec: float = 0.0
var _input_mode: String = InputBindings.MODE_KEYBOARD_MOUSE
var _training_crystal_enabled: bool = true
var _is_web_runtime: bool = false
var _web_hud_acc: float = 0.0
var _web_godrays_acc: float = 1.0
var _web_rosacea_acc: float = 1.0
var _web_lighting_acc: float = 1.0
var _victory_pending: bool = false
var _victory_delay_sec: float = 0.0
var _victory_triggered: bool = false
var _boss_spawn_time_sec: float = -1.0
var _track_mode: String = TRACK_MODE_SPIKE_LOOP
var _boss_shatter_banner_sec: float = 0.0


func _ready() -> void:
	InputBindings.ensure_default_actions()

	if arena_floor != null:
		arena_floor.position = geometry.center
		arena_floor.arena_radius = geometry.radius
		arena_floor.y_scale = geometry.y_scale
		arena_floor.rebuild_geometry()

	if backdrop_rosacea != null:
		backdrop_rosacea.position = ROSACEA_BASE_POS
		backdrop_rosacea.base_radius = 252.0
		backdrop_rosacea.sides = 32
		backdrop_rosacea.vitral_opacity = 0.72
		backdrop_rosacea.show_outer_shockwave = false
		backdrop_rosacea.equalizer_mode = true
		backdrop_rosacea.max_pulse_scale_delta = 0.015
		backdrop_rosacea.rotation_speed_rad = 0.0
		backdrop_rosacea.rebuild_geometry()

	if arena_camera != null:
		arena_camera.position = CAMERA_BASE_POS
		arena_camera.enabled = true

	# Mantem PLAYBACK_TYPE_DEFAULT (Sample na Web / Stream no Desktop).
	if music_player != null:
		music_player.playback_type = AudioServer.PLAYBACK_TYPE_DEFAULT
		if music_player.stream == null:
			music_player.stream = MetronomeAudio.build_stream()

	if rhythm_clock != null:
		rhythm_clock.bind_audio_player(music_player)
		if rhythm_clock.chart == null:
			rhythm_clock.set_chart(EncounterChart.create_metronome_default(120.0, 16.0, 4))
		if not rhythm_clock.beat_triggered.is_connected(_on_beat_triggered):
			rhythm_clock.beat_triggered.connect(_on_beat_triggered)
		if not rhythm_clock.section_changed.is_connected(_on_section_changed):
			rhythm_clock.section_changed.connect(_on_section_changed)
		if not rhythm_clock.track_looped.is_connected(_on_track_looped):
			rhythm_clock.track_looped.connect(_on_track_looped)
		if not rhythm_clock.track_finished.is_connected(_on_track_finished):
			rhythm_clock.track_finished.connect(_on_track_finished)

	if encounter_director != null:
		encounter_director.setup(geometry, rhythm_clock.chart if rhythm_clock != null else null)
		if not encounter_director.arena_pulse_resolved.is_connected(_on_arena_pulse_resolved):
			encounter_director.arena_pulse_resolved.connect(_on_arena_pulse_resolved)
		if not encounter_director.event_triggered.is_connected(_on_director_event_triggered):
			encounter_director.event_triggered.connect(_on_director_event_triggered)
		if not encounter_director.spawn_requested.is_connected(_on_director_spawn_requested):
			encounter_director.spawn_requested.connect(_on_director_spawn_requested)
		if not encounter_director.enemy_attack_requested.is_connected(_on_director_enemy_attack_requested):
			encounter_director.enemy_attack_requested.connect(_on_director_enemy_attack_requested)
		if not encounter_director.onset_triggered.is_connected(_on_director_onset_triggered):
			encounter_director.onset_triggered.connect(_on_director_onset_triggered)
		if not encounter_director.boss_phase_requested.is_connected(_on_director_boss_phase_requested):
			encounter_director.boss_phase_requested.connect(_on_director_boss_phase_requested)

	if rhythm_judge != null:
		rhythm_judge.bind_clock(rhythm_clock)

	if InputBindings.is_gamepad_connected():
		_input_mode = InputBindings.MODE_GAMEPAD

	if vitral_shatter_fx != null:
		vitral_shatter_fx.y_scale = geometry.y_scale

	if training_crystal != null:
		training_crystal.setup(geometry)
		training_crystal.bind_shatter_fx(vitral_shatter_fx)
		training_crystal.set_crystal_enabled(_training_crystal_enabled)
		if not training_crystal.training_wave_resolved.is_connected(_on_training_wave_resolved):
			training_crystal.training_wave_resolved.connect(_on_training_wave_resolved)
		if not training_crystal.crystal_shattered.is_connected(_on_crystal_shattered):
			training_crystal.crystal_shattered.connect(_on_crystal_shattered)

	if combat_vfx != null:
		combat_vfx.y_scale = geometry.y_scale

	if knight != null:
		knight.setup(geometry, rhythm_judge)
		knight.bind_vfx_layer(combat_vfx)
		knight.input_mode = _input_mode
		set_player_focus_logical(knight.logical_pos, knight.get_glow_strength())
		if not knight.attack_performed.is_connected(_on_knight_attack_performed):
			knight.attack_performed.connect(_on_knight_attack_performed)
		if not knight.dash_performed.is_connected(_on_knight_dash_performed):
			knight.dash_performed.connect(_on_knight_dash_performed)
		if not knight.shield_activated.is_connected(_on_knight_shield_activated):
			knight.shield_activated.connect(_on_knight_shield_activated)
		if not knight.parry_succeeded.is_connected(_on_knight_parry_succeeded):
			knight.parry_succeeded.connect(_on_knight_parry_succeeded)
		if not knight.input_mode_changed.is_connected(_on_knight_input_mode_changed):
			knight.input_mode_changed.connect(_on_knight_input_mode_changed)
		if not knight.knight_defeated.is_connected(_on_knight_defeated):
			knight.knight_defeated.connect(_on_knight_defeated)

	_setup_lighting_pipeline()

	if arena_hud != null:
		if not arena_hud.resume_requested.is_connected(_on_hud_resume_requested):
			arena_hud.resume_requested.connect(_on_hud_resume_requested)
		if not arena_hud.restart_requested.is_connected(_on_hud_restart_requested):
			arena_hud.restart_requested.connect(_on_hud_restart_requested)
		if not arena_hud.toggle_crystal_requested.is_connected(_on_hud_toggle_crystal_requested):
			arena_hud.toggle_crystal_requested.connect(_on_hud_toggle_crystal_requested)
		if not arena_hud.run_summary_closed.is_connected(_on_hud_run_summary_closed):
			arena_hud.run_summary_closed.connect(_on_hud_run_summary_closed)
		if not arena_hud.exit_requested.is_connected(_on_hud_exit_requested):
			arena_hud.exit_requested.connect(_on_hud_exit_requested)

	_current_accent_color = _color_for_section(rhythm_clock.current_section_type)
	_display_accent_color = _current_accent_color
	_reseed_grace_rng()
	_refresh_boss_spawn_time()
	if arena_hud != null and rhythm_clock != null and rhythm_clock.chart != null:
		arena_hud.set_track_sections(rhythm_clock.chart.sections, rhythm_clock.chart.duration_sec)

	if web_bridge != null:
		web_bridge.bind_arena(self)

	_sync_visuals(0.0)

	var is_web: bool = OS.has_feature("web")
	_is_web_runtime = is_web
	if is_web and abyss_mist_rect != null:
		# Na Web (WebGL2 Single-Thread), elimina ~626k px/frame de overdraw atmosferico
		abyss_mist_rect.visible = false
	if is_web and god_rays_rect != null:
		# Na Web, recorta o quad dos GodRays para o cone real da Rosacea (-40% fillrate) + perfil leve
		god_rays_rect.offset_left = 128.0
		god_rays_rect.offset_right = 1152.0
		god_rays_rect.offset_top = 36.0
		god_rays_rect.offset_bottom = 576.0
		if god_rays_rect.material is ShaderMaterial:
			var wray_mat: ShaderMaterial = god_rays_rect.material as ShaderMaterial
			wray_mat.set_shader_parameter("u_web_fast", 1.0)
			wray_mat.set_shader_parameter("u_origin", Vector2(0.5, 0.28))
	if auto_start_audio and not is_web:
		start_playback()

	if web_bridge != null:
		web_bridge.call_deferred("notify_ready")


func _exit_tree() -> void:
	if music_player != null:
		music_player.stream_paused = false
		music_player.stop()
		music_player.stream = null


func _input(event: InputEvent) -> void:
	if arena_hud != null and arena_hud.is_run_summary_visible():
		if event is InputEventKey:
			var kev: InputEventKey = event as InputEventKey
			if kev.pressed and not kev.echo and (kev.keycode == KEY_ENTER or kev.keycode == KEY_KP_ENTER):
				arena_hud.dismiss_run_summary(false)
				get_viewport().set_input_as_handled()
				return
			if kev.pressed and not kev.echo and kev.keycode == KEY_R:
				_on_hud_restart_requested()
				get_viewport().set_input_as_handled()
				return
			if kev.pressed and not kev.echo and kev.keycode == KEY_ESCAPE:
				arena_hud.request_exit_from_summary()
				get_viewport().set_input_as_handled()
				return
		if event is InputEventJoypadButton:
			var jb: InputEventJoypadButton = event as InputEventJoypadButton
			if jb.pressed and jb.button_index == JOY_BUTTON_A:
				arena_hud.dismiss_run_summary(false)
				get_viewport().set_input_as_handled()
				return
			if jb.pressed and jb.button_index == JOY_BUTTON_Y:
				_on_hud_restart_requested()
				get_viewport().set_input_as_handled()
				return
			if jb.pressed and jb.button_index == JOY_BUTTON_B:
				arena_hud.request_exit_from_summary()
				get_viewport().set_input_as_handled()
				return
	if event.is_action_pressed(InputBindings.ACTION_PAUSE):
		toggle_pause_from_input()
		get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(InputBindings.ACTION_TOGGLE_CRYSTAL):
		set_training_crystal_enabled(not _training_crystal_enabled)
		get_viewport().set_input_as_handled()
	elif event is InputEventKey:
		var kev: InputEventKey = event as InputEventKey
		if kev.pressed and not kev.echo and kev.keycode == KEY_F2 and lighting_rig != null:
			lighting_rig.toggle_lighting()
			get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	if _hitstop_remaining_sec > 0.0:
		_hitstop_remaining_sec = maxf(0.0, _hitstop_remaining_sec - safe_delta)
	if _resume_input_grace_sec > 0.0:
		_resume_input_grace_sec = maxf(0.0, _resume_input_grace_sec - safe_delta)
	if _boss_shatter_banner_sec > 0.0:
		_boss_shatter_banner_sec = maxf(0.0, _boss_shatter_banner_sec - safe_delta)

	if not _is_track_running() and not rhythm_clock.manual_clock_enabled and not rhythm_clock.is_paused:
		_standby_time_sec += safe_delta

	var combat_frozen: bool = rhythm_clock.is_paused or is_hitstop_active()
	if knight != null:
		# Hitstop micro nunca bloqueia inputs/movimento do jogador (evita sensacao de travamento!)
		knight.input_enabled = (not rhythm_clock.is_paused) and (not knight.is_defeated) and (_resume_input_grace_sec <= 0.0)
		set_player_focus_logical(knight.logical_pos, knight.get_glow_strength())

	if encounter_director != null and not combat_frozen and (_is_track_running() or rhythm_clock.manual_clock_enabled):
		encounter_director.step_director(rhythm_clock.song_time_sec, safe_delta, knight)
	if not combat_frozen:
		_step_active_enemies(safe_delta)
	if training_crystal != null and not combat_frozen:
		training_crystal.step_crystal(safe_delta, knight)
	if vitral_shatter_fx != null and not rhythm_clock.is_paused:
		vitral_shatter_fx.step_shatter(safe_delta)
	if combat_vfx != null and not rhythm_clock.is_paused:
		combat_vfx.step_vfx(safe_delta)

	_step_victory_timer(safe_delta)
	_update_camera_shake(safe_delta)
	_sync_visuals(safe_delta)


func _reset_arena_state() -> void:
	rhythm_clock.manual_clock_enabled = false
	rhythm_clock.reset_clock()
	if rhythm_judge != null:
		rhythm_judge.reset_stats()
	if knight != null:
		knight.reset_to_spawn()
		set_player_focus_logical(knight.logical_pos, knight.get_glow_strength())
	if training_crystal != null:
		training_crystal.reset_state()
		# Em faixas com eventos de combate da Sprint 6, oculta o Eco de Cristal por padrao (re-ativavel com T / Triangulo)
		if rhythm_clock != null and rhythm_clock.chart != null and not rhythm_clock.chart.events.is_empty():
			_training_crystal_enabled = false
			training_crystal.set_crystal_enabled(false)
	if encounter_director != null:
		encounter_director.set_chart(rhythm_clock.chart if rhythm_clock != null else null)
	clear_active_enemies()
	_bars_since_grace_spawn = 0
	_grace_spawn_serial = 0
	_victory_pending = false
	_victory_delay_sec = 0.0
	_victory_triggered = false
	_boss_shatter_banner_sec = 0.0
	_reseed_grace_rng()
	_refresh_boss_spawn_time()
	if arena_hud != null and rhythm_clock != null and rhythm_clock.chart != null:
		arena_hud.set_track_sections(rhythm_clock.chart.sections, rhythm_clock.chart.duration_sec)
	if vitral_shatter_fx != null:
		vitral_shatter_fx.reset_fx()
	if combat_vfx != null:
		combat_vfx.reset_vfx()
	if arena_hud != null:
		arena_hud.set_pause_visible(false)
		arena_hud.hide_run_summary()
	if web_bridge != null:
		web_bridge.reset_summary_state()
	_beats_received_count = 0
	_current_accent_color = _color_for_section(rhythm_clock.current_section_type)
	_display_accent_color = _current_accent_color


func start_playback() -> void:
	_reset_arena_state()

	if not rhythm_clock.external_clock_enabled and music_player != null and music_player.stream != null:
		music_player.stream_paused = false
		if AudioServer.get_driver_name() != "Dummy":
			music_player.play(0.0)
		rhythm_clock.notify_playback_started()
	elif rhythm_clock.external_clock_enabled:
		rhythm_clock.notify_playback_started()

	_sync_visuals(0.0)
	if web_bridge != null:
		web_bridge.push_telemetry()


func stop_playback() -> void:
	rhythm_clock.notify_playback_stopped()
	if music_player != null:
		music_player.stream_paused = false
		music_player.stop()
	_sync_visuals(0.0)
	if web_bridge != null:
		web_bridge.push_telemetry()


func pause_playback() -> void:
	if not rhythm_clock.is_paused:
		rhythm_clock.set_paused(true)
	if knight != null:
		knight.input_enabled = false
	if arena_hud != null:
		arena_hud.set_pause_visible(true)
	_sync_visuals(0.0)
	if web_bridge != null:
		web_bridge.push_telemetry()


func resume_playback() -> void:
	if rhythm_clock.is_paused:
		rhythm_clock.set_paused(false)
	if knight != null:
		knight.input_enabled = true
	if arena_hud != null:
		arena_hud.set_pause_visible(false)
		arena_hud.hide_run_summary()
	if web_bridge != null:
		web_bridge.reset_summary_state()
	_sync_visuals(0.0)
	if web_bridge != null:
		web_bridge.push_telemetry()


func toggle_pause_from_input() -> void:
	if arena_hud != null and arena_hud.is_run_summary_visible():
		return
	if rhythm_clock.is_paused:
		resume_playback()
	else:
		pause_playback()
	if web_bridge != null:
		web_bridge.notify_pause_requested(rhythm_clock.is_paused)


func toggle_playback() -> void:
	if rhythm_clock.is_paused:
		resume_playback()
	elif _is_track_running():
		pause_playback()
	else:
		start_playback()


func set_calibration_offset_ms(offset_ms: float) -> float:
	return rhythm_clock.set_calibration_offset_ms(offset_ms)


func set_external_clock_mode(enabled: bool) -> void:
	rhythm_clock.set_external_clock_enabled(enabled)
	if enabled and music_player != null and music_player.playing:
		music_player.stop()


func sync_external_clock(time_sec: float, playing: bool, duration_sec: float = -1.0) -> void:
	rhythm_clock.sync_external_clock(time_sec, playing, duration_sec)


func is_full_track_mode() -> bool:
	return _track_mode == TRACK_MODE_FULL_TRACK


func set_loop_enabled(enabled: bool) -> bool:
	if rhythm_clock != null:
		rhythm_clock.set_loop_enabled(enabled)
	_track_mode = TRACK_MODE_SPIKE_LOOP if enabled else TRACK_MODE_FULL_TRACK
	if arena_hud != null and rhythm_clock != null and rhythm_clock.chart != null:
		arena_hud.set_track_sections(rhythm_clock.chart.sections, rhythm_clock.chart.duration_sec)
	_sync_visuals(0.0)
	if web_bridge != null:
		web_bridge.push_telemetry(true)
	return enabled


func notify_audio_ended() -> void:
	if not is_full_track_mode():
		return
	if _victory_triggered or (knight != null and knight.is_defeated):
		return
	if rhythm_clock != null:
		rhythm_clock.force_track_finished()


func set_training_crystal_enabled(enabled: bool) -> bool:
	_training_crystal_enabled = enabled
	if training_crystal != null:
		training_crystal.set_crystal_enabled(enabled)
	_sync_visuals(0.0)
	if web_bridge != null:
		web_bridge.push_telemetry()
	return _training_crystal_enabled


func set_player_focus_logical(logical_pos: Vector2, glow_strength: float = 0.55) -> void:
	_player_focus_logical = geometry.clamp_logical(logical_pos)
	_player_glow_strength = clampf(glow_strength, 0.0, 1.5)
	var focus_norm: Vector2 = geometry.logical_to_norm(_player_focus_logical)
	if backdrop_nave != null:
		backdrop_nave.set_focus_norm(focus_norm)
	if parallax_layer != null:
		parallax_layer.set_focus_norm(focus_norm)


func add_camera_shake(amount: float) -> void:
	_shake_strength = clampf(maxf(_shake_strength, amount), 0.0, 1.0)


func trigger_hitstop(duration_sec: float) -> void:
	_hitstop_remaining_sec = maxf(_hitstop_remaining_sec, clampf(duration_sec, 0.0, 0.12))


func is_hitstop_active() -> bool:
	return _hitstop_remaining_sec > 0.0


func get_camera_shake_strength() -> float:
	return _shake_strength


func load_encounter_chart_json(json_text: String) -> bool:
	var parsed: EncounterChart = EncounterChart.from_json_string(json_text)
	if not parsed.is_valid():
		_last_chart_error = parsed.parse_error
		push_warning("CathedralArena rejeitou EncounterChart JSON: %s" % parsed.parse_error)
		return false
	_last_chart_error = ""
	rhythm_clock.set_chart(parsed)
	if encounter_director != null:
		encounter_director.set_chart(parsed)
	clear_active_enemies()
	_bars_since_grace_spawn = 0
	_grace_spawn_serial = 0
	_victory_pending = false
	_victory_delay_sec = 0.0
	_victory_triggered = false
	_boss_shatter_banner_sec = 0.0
	_reseed_grace_rng()
	_refresh_boss_spawn_time()
	if arena_hud != null:
		arena_hud.set_track_sections(parsed.sections, parsed.duration_sec)
	_beats_received_count = 0
	_current_accent_color = _color_for_section(rhythm_clock.current_section_type)
	_display_accent_color = _current_accent_color
	_sync_visuals(0.0)
	return true


func load_chart_from_bridge(json_text: String, auto_start: bool = true, loop_override: Variant = null) -> Dictionary:
	var loaded: bool = load_encounter_chart_json(json_text)
	if not loaded:
		return {
			"ok": false,
			"action": "loadChartAndStart" if auto_start else "loadChart",
			"error": _last_chart_error,
		}

	var chart_ref: EncounterChart = rhythm_clock.chart
	var desired_loop: bool = true
	if loop_override is bool:
		desired_loop = bool(loop_override)
	elif chart_ref != null:
		desired_loop = chart_ref.duration_sec <= FULL_TRACK_DURATION_THRESHOLD_SEC
	set_loop_enabled(desired_loop)

	_chart_loaded_via_bridge = true
	if auto_start:
		start_playback()

	return {
		"ok": true,
		"action": "loadChartAndStart" if auto_start else "loadChart",
		"title": chart_ref.track_title if chart_ref != null else "",
		"artist": chart_ref.track_artist if chart_ref != null else "",
		"bpm": chart_ref.bpm if chart_ref != null else 0.0,
		"duration_sec": chart_ref.duration_sec if chart_ref != null else 0.0,
		"loop_enabled": desired_loop,
		"track_mode": _track_mode,
		"beats_count": chart_ref.beats.size() if chart_ref != null else 0,
		"sections_count": chart_ref.sections.size() if chart_ref != null else 0,
		"events_count": chart_ref.events.size() if chart_ref != null else 0,
		"playing": _is_track_running(),
		"paused": rhythm_clock.is_paused,
		"telemetry": get_telemetry_snapshot(),
	}


func step_manual_clock(raw_song_time_sec: float, delta: float) -> void:
	var safe_delta: float = maxf(delta, 0.0)
	if _hitstop_remaining_sec > 0.0:
		_hitstop_remaining_sec = maxf(0.0, _hitstop_remaining_sec - safe_delta)
	if _boss_shatter_banner_sec > 0.0:
		_boss_shatter_banner_sec = maxf(0.0, _boss_shatter_banner_sec - safe_delta)
	rhythm_clock.manual_clock_enabled = true
	rhythm_clock.update_clock(raw_song_time_sec, delta)
	if encounter_director != null and not rhythm_clock.is_paused and not is_hitstop_active():
		encounter_director.step_director(rhythm_clock.song_time_sec, delta, knight)
	if not rhythm_clock.is_paused and not is_hitstop_active():
		_step_active_enemies(delta)
	if training_crystal != null and not rhythm_clock.is_paused and not is_hitstop_active():
		training_crystal.step_crystal(delta, knight)
	if vitral_shatter_fx != null and not rhythm_clock.is_paused:
		vitral_shatter_fx.step_shatter(delta)
	if combat_vfx != null and not rhythm_clock.is_paused:
		combat_vfx.step_vfx(delta)
	_step_victory_timer(safe_delta)
	_update_camera_shake(delta)
	_sync_visuals(delta)


func get_telemetry_json() -> String:
	return JSON.stringify(get_telemetry_snapshot())


func get_telemetry_snapshot() -> Dictionary:
	var bpm_value: float = rhythm_clock.chart.bpm if rhythm_clock.chart != null else 0.0
	var title_value: String = rhythm_clock.chart.track_title if rhythm_clock.chart != null else ""
	var duration_val: float = rhythm_clock.chart.duration_sec if rhythm_clock.chart != null else 16.0
	var progress_norm: float = clampf(rhythm_clock.song_time_sec / maxf(0.1, duration_val), 0.0, 1.0)
	var beats_total: int = rhythm_clock.chart.beats.size() if rhythm_clock.chart != null else 0
	var sections_total: int = rhythm_clock.chart.sections.size() if rhythm_clock.chart != null else 0
	return {
		"track_title": title_value,
		"bpm": bpm_value,
		"track_mode": _track_mode,
		"loop_enabled": rhythm_clock.loop_enabled if rhythm_clock != null else true,
		"track_duration_sec": duration_val,
		"track_progress_norm": progress_norm,
		"song_time_sec": rhythm_clock.song_time_sec,
		"bar": rhythm_clock.current_bar,
		"beat_in_bar": rhythm_clock.current_beat_in_bar,
		"beat_index": rhythm_clock.current_beat_index,
		"section": rhythm_clock.current_section_type,
		"pulse": rhythm_clock.pulse_value,
		"loop_count": rhythm_clock.loop_count,
		"playing": _is_track_running(),
		"paused": rhythm_clock.is_paused,
		"external_clock": rhythm_clock.external_clock_enabled,
		"calibration_offset_ms": rhythm_clock.get_calibration_offset_ms(),
		"input_mode": _input_mode,
		"training_crystal_enabled": _training_crystal_enabled,
		"score": rhythm_judge.score if rhythm_judge != null else 0,
		"combo": rhythm_judge.combo if rhythm_judge != null else 0,
		"max_combo": rhythm_judge.max_combo if rhythm_judge != null else 0,
		"multiplier": rhythm_judge.get_multiplier() if rhythm_judge != null else 1,
		"accuracy": rhythm_judge.get_accuracy_percent() if rhythm_judge != null else 0.0,
		"perfect_count": rhythm_judge.perfect_count if rhythm_judge != null else 0,
		"great_count": rhythm_judge.great_count if rhythm_judge != null else 0,
		"off_beat_count": rhythm_judge.off_beat_count if rhythm_judge != null else 0,
		"last_judgment": rhythm_judge.last_grade if rhythm_judge != null else "",
		"player_hp": knight.current_hp if knight != null else PrismaticKnight.MAX_HP,
		"player_max_hp": PrismaticKnight.MAX_HP,
		"player_defeated": knight.is_defeated if knight != null else false,
		"enemies_defeated": rhythm_judge.enemies_defeated if rhythm_judge != null else 0,
		"active_enemies": get_active_enemy_count(),
		"director_triggered_events": encounter_director.triggered_count if encounter_director != null else 0,
		"boss_active": active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead and not active_boss.is_retreating,
		"boss_hp": active_boss.current_hp if (active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead and not active_boss.is_retreating) else 0,
		"boss_max_hp": SeraphBoss.MAX_HP,
		"boss_phase": active_boss.get_phase_label() if (active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead and not active_boss.is_retreating) else "CALM",
		"boss_eta_sec": _get_boss_arrival_eta_sec(),
		"boss_arrival_total_sec": _boss_spawn_time_sec,
		"boss_shatter_count": rhythm_judge.boss_shatter_count if rhythm_judge != null else 0,
		"boss_shatter_bonus": rhythm_judge.boss_shatter_bonus_total if rhythm_judge != null else 0,
		"boss_shatter_banner_active": _boss_shatter_banner_sec > 0.0,
		"victory_pending": _victory_pending,
		"beats_received": _beats_received_count,
		"beats_total": beats_total,
		"sections_total": sections_total,
		"chart_loaded_via_bridge": _chart_loaded_via_bridge,
	}


func _is_track_running() -> bool:
	if rhythm_clock == null:
		return false
	if rhythm_clock.is_paused or rhythm_clock.has_finished:
		return false
	if rhythm_clock.external_clock_enabled:
		return rhythm_clock.is_external_playing()
	return music_player != null and music_player.playing


func _on_beat_triggered(
	_beat_index: int,
	_bar: int,
	beat_in_bar: int,
	strength: float,
	_energy: Dictionary
) -> void:
	_beats_received_count += 1
	if knight != null:
		knight.pulse_on_beat(strength)
	if training_crystal != null:
		training_crystal.on_beat(beat_in_bar, strength)
	if encounter_director != null:
		var pulses_before: int = encounter_director.get_active_pulse_count()
		encounter_director.on_beat(beat_in_bar, strength)
		if encounter_director.get_active_pulse_count() > pulses_before and knight != null and knight.combat_sfx != null:
			knight.combat_sfx.play_arena_pulse()
	var beat_interval: float = rhythm_clock.chart.get_beat_interval_sec() if (rhythm_clock != null and rhythm_clock.chart != null) else 0.50
	var k_pos: Vector2 = knight.logical_pos if knight != null else Vector2.ZERO
	for shard: ShardEnemy in active_shards:
		if is_instance_valid(shard) and not shard.is_dead:
			shard.on_beat(beat_in_bar, strength, beat_interval, k_pos)
	for prisma: PrismaEnemy in active_prismas:
		if is_instance_valid(prisma) and not prisma.is_dead:
			prisma.on_beat(beat_in_bar, strength, beat_interval, k_pos)
	if active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead:
		active_boss.on_beat(beat_in_bar, strength, beat_interval, k_pos, knight)
	for cross: GraceCrossPickup in active_grace_crosses:
		if is_instance_valid(cross) and not cross.is_collected and not cross.is_expired:
			cross.on_beat(beat_in_bar, strength)
	if beat_in_bar == 1 and knight != null and not knight.is_defeated and (_is_track_running() or rhythm_clock.manual_clock_enabled):
		# So conta compassos para o proximo spawn quando NAO ha nenhuma Cruz ativa em campo (max 1 por vez!)
		if get_active_grace_cross_count() < MAX_ACTIVE_GRACE_CROSSES:
			_bars_since_grace_spawn += 1
			var grace_cadence_bars: int = GRACE_MERCY_CADENCE_BARS if knight.current_hp < GRACE_MERCY_HP_THRESHOLD else GRACE_SPAWN_CADENCE_BARS
			if _bars_since_grace_spawn >= grace_cadence_bars:
				_bars_since_grace_spawn = 0
				spawn_random_grace_cross()
		else:
			_bars_since_grace_spawn = 0
	if web_bridge != null:
		web_bridge.push_telemetry()


func _on_section_changed(section_type: String, _intensity: float) -> void:
	_current_accent_color = _color_for_section(section_type)
	if active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead:
		if is_full_track_mode() and (section_type == "COOLDOWN" or section_type == "CALM"):
			if not active_boss.is_retreating:
				active_boss.request_retreat()
				if beat_guide_overlay != null:
					beat_guide_overlay.spawn_judgment_popup(Vector2(640.0, 236.0), RhythmJudge.GRADE_GREAT, "ON", 0.0, "SERAFIM RECUA...")
		else:
			active_boss.set_music_section(section_type)
	if web_bridge != null:
		web_bridge.push_telemetry()


func _on_track_looped(loop_count: int) -> void:
	if encounter_director != null:
		encounter_director.on_loop_wrapped(loop_count)


func _on_director_event_triggered(evt: Dictionary) -> void:
	if knight == null or knight.combat_sfx == null:
		return
	var etype: String = str(evt.get("type", ""))
	if etype == "SPAWN_ENEMY":
		knight.combat_sfx.play_enemy_spawn()
	elif etype == "BOSS_PHASE":
		knight.combat_sfx.play_boss_roar()
		add_camera_shake(0.32)


func _on_arena_pulse_resolved(outcome: String, _origin_logical: Vector2) -> void:
	if beat_guide_overlay == null or knight == null:
		return
	if outcome == "PERFECT_PARRY":
		if active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead:
			if vitral_shatter_fx != null:
				vitral_shatter_fx.spawn_parry_counter_beam(knight.position + Vector2(0.0, -26.0), active_boss.position + Vector2(0.0, -20.0), PrismaticKnight.COLOR_CYAN)
			active_boss.apply_damage(SeraphBoss.PARRY_COUNTER_DAMAGE, RhythmJudge.GRADE_PERFECT, true)
			beat_guide_overlay.spawn_judgment_popup(active_boss.position, RhythmJudge.GRADE_PERFECT, "ON", 0.0, "COUNTER +%d" % SeraphBoss.PARRY_COUNTER_DAMAGE)
	elif outcome == "GUARDED":
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_GREAT, "ON", 0.0, "GUARDED")
	elif outcome == "DODGED":
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_PERFECT, "ON", 0.0, "PULSE DODGE!")
	elif outcome == "HIT":
		add_camera_shake(0.24)
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_OFF_BEAT, "ON", 0.0, "-%d HP" % EncounterDirector.PULSE_DAMAGE)


func _on_knight_defeated() -> void:
	add_camera_shake(0.45)
	if vitral_shatter_fx != null and knight != null:
		vitral_shatter_fx.spawn_shatter(knight.position, [PrismaticKnight.COLOR_CYAN, Color.WHITE, COLOR_CALM], 26, 1.25, 34.0)
	if knight != null and knight.combat_sfx != null:
		knight.combat_sfx.play_shatter()
	if rhythm_clock != null and not rhythm_clock.is_paused:
		rhythm_clock.set_paused(true)
	if music_player != null and music_player.playing:
		music_player.stream_paused = true
	var summary: Dictionary = rhythm_judge.build_run_summary(_input_mode, 0, true, _track_mode) if rhythm_judge != null else {}
	if arena_hud != null:
		arena_hud.show_run_summary(summary, true)
	if web_bridge != null:
		web_bridge.notify_pause_requested(true)
		web_bridge.notify_track_finished(summary)


func _on_track_finished() -> void:
	_trigger_victory_summary()


func _step_victory_timer(delta: float) -> void:
	if not _victory_pending or _victory_triggered:
		return
	_victory_delay_sec = maxf(0.0, _victory_delay_sec - maxf(delta, 0.0))
	if _victory_delay_sec <= 0.0:
		_victory_pending = false
		_trigger_victory_summary()


func _trigger_victory_summary() -> void:
	if _victory_triggered:
		return
	if knight != null and knight.is_defeated:
		return
	_victory_triggered = true
	_victory_pending = false
	if rhythm_clock != null and not rhythm_clock.is_paused:
		rhythm_clock.set_paused(true)
	if music_player != null:
		music_player.stream_paused = false
		music_player.stop()
	if knight != null:
		knight.input_enabled = false
	var rem_hp: int = knight.current_hp if knight != null else PrismaticKnight.MAX_HP
	var summary: Dictionary = rhythm_judge.build_run_summary(_input_mode, rem_hp, false, _track_mode) if rhythm_judge != null else {}
	if arena_hud != null:
		arena_hud.show_run_summary(summary, false)
	if web_bridge != null:
		web_bridge.notify_pause_requested(true)
		web_bridge.notify_track_finished(summary)


func _refresh_boss_spawn_time() -> void:
	_boss_spawn_time_sec = -1.0
	if rhythm_clock == null or rhythm_clock.chart == null:
		return
	for evt: Dictionary in rhythm_clock.chart.events:
		if str(evt.get("type", "")) == "BOSS_PHASE":
			var t_val: float = float(evt.get("time_sec", -1.0))
			if t_val >= 0.0 and (_boss_spawn_time_sec < 0.0 or t_val < _boss_spawn_time_sec):
				_boss_spawn_time_sec = t_val


func _get_boss_arrival_eta_sec() -> float:
	if _boss_spawn_time_sec < 0.0 or _victory_pending or _victory_triggered:
		return -1.0
	if active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead:
		return -1.0
	if rhythm_judge != null and rhythm_judge.seraph_defeated > 0:
		return -1.0
	var now_t: float = rhythm_clock.song_time_sec if rhythm_clock != null else 0.0
	return maxf(0.0, _boss_spawn_time_sec - now_t)


func _on_knight_attack_performed(
	origin_logical: Vector2,
	aim_dir: Vector2,
	reach_px: float,
	half_arc_rad: float,
	judgment: Dictionary
) -> void:
	var grade: String = str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT))
	_emit_knight_judgment_feedback(judgment, "")

	if training_crystal != null and _training_crystal_enabled:
		var hit_res: Dictionary = training_crystal.try_receive_attack(
			origin_logical,
			aim_dir,
			reach_px,
			half_arc_rad,
			judgment
		)
		if bool(hit_res.get("hit", false)):
			var bonus: int = int(hit_res.get("bonus_score", 0))
			if rhythm_judge != null and bonus > 0:
				rhythm_judge.register_hit_bonus(bonus)
			if knight != null and knight.combat_sfx != null:
				knight.combat_sfx.play_crystal_hit(grade)
			if grade == RhythmJudge.GRADE_PERFECT:
				trigger_hitstop(0.012)
				add_camera_shake(0.32)
				if combat_vfx != null:
					combat_vfx.spawn_impact_star(training_crystal.position + Vector2(0.0, -26.0), RhythmJudge.COLOR_PERFECT, 26.0, false)
			elif grade == RhythmJudge.GRADE_GREAT:
				add_camera_shake(0.14)
				if combat_vfx != null:
					combat_vfx.spawn_impact_star(training_crystal.position + Vector2(0.0, -26.0), RhythmJudge.COLOR_GREAT, 18.0, false)
			if beat_guide_overlay != null:
				var dmg: int = int(hit_res.get("damage", 0))
				beat_guide_overlay.spawn_judgment_popup(
					training_crystal.position,
					grade,
					"ON",
					0.0,
					"+%d" % dmg
				)

	_apply_knight_attack_to_enemies(origin_logical, aim_dir, reach_px, half_arc_rad, judgment)

	if web_bridge != null:
		web_bridge.push_telemetry()


func _on_knight_dash_performed(
	_start_logical: Vector2,
	_dir: Vector2,
	judgment: Dictionary
) -> void:
	_emit_knight_judgment_feedback(judgment, "PERFECT DASH" if str(judgment.get("grade", "")) == RhythmJudge.GRADE_PERFECT else "")
	if web_bridge != null:
		web_bridge.push_telemetry()


func _on_knight_shield_activated(judgment: Dictionary, is_perfect_parry: bool) -> void:
	_emit_knight_judgment_feedback(judgment, "PARRY READY" if is_perfect_parry else "")
	if web_bridge != null:
		web_bridge.push_telemetry()


func _on_knight_parry_succeeded(is_perfect_parry: bool, _source_logical: Vector2) -> void:
	if rhythm_judge != null:
		rhythm_judge.register_parry_success(is_perfect_parry)
	if beat_guide_overlay != null and knight != null:
		var grade_str: String = RhythmJudge.GRADE_PERFECT if is_perfect_parry else RhythmJudge.GRADE_GREAT
		var label_str: String = "PERFECT PARRY!" if is_perfect_parry else "BLOCKED"
		beat_guide_overlay.spawn_judgment_popup(knight.position, grade_str, "ON", 0.0, label_str)
	if is_perfect_parry:
		add_camera_shake(0.28)
		trigger_hitstop(0.016)
	if web_bridge != null:
		web_bridge.push_telemetry()


func _on_knight_input_mode_changed(new_mode: String) -> void:
	_input_mode = new_mode
	if web_bridge != null:
		web_bridge.push_telemetry()


func _on_training_wave_resolved(outcome: String) -> void:
	if beat_guide_overlay == null or knight == null:
		return
	if outcome == "DODGED":
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_PERFECT, "ON", 0.0, "DODGE!")
	elif outcome == "HIT":
		add_camera_shake(0.24)
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_OFF_BEAT, "ON", 0.0, "WAVE HIT")


func _on_crystal_shattered() -> void:
	trigger_hitstop(0.018)
	add_camera_shake(0.36)
	if combat_vfx != null and training_crystal != null:
		combat_vfx.spawn_impact_star(training_crystal.position + Vector2(0.0, -34.0), RhythmJudge.COLOR_PERFECT, 34.0, false)
	if beat_guide_overlay != null and training_crystal != null:
		beat_guide_overlay.spawn_judgment_popup(training_crystal.position, RhythmJudge.GRADE_PERFECT, "ON", 0.0, "SHATTERED!")


func _on_hud_resume_requested() -> void:
	_resume_input_grace_sec = 0.08
	resume_playback()
	if web_bridge != null:
		web_bridge.notify_pause_requested(false)


func _on_hud_restart_requested() -> void:
	_resume_input_grace_sec = 0.08
	start_playback()
	if web_bridge != null:
		web_bridge.notify_restart_requested()


func _on_hud_toggle_crystal_requested() -> void:
	set_training_crystal_enabled(not _training_crystal_enabled)


func _on_hud_run_summary_closed() -> void:
	if web_bridge != null:
		web_bridge.notify_run_summary_closed()


func exit_run_to_idle() -> void:
	_reset_arena_state()
	stop_playback()
	if knight != null:
		knight.input_enabled = false
	if web_bridge != null:
		web_bridge.notify_exit_requested()


func _on_hud_exit_requested() -> void:
	exit_run_to_idle()


func _emit_knight_judgment_feedback(judgment: Dictionary, custom_label: String) -> void:
	if beat_guide_overlay == null or knight == null:
		return
	beat_guide_overlay.spawn_judgment_popup(
		knight.position,
		str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT)),
		str(judgment.get("timing_hint", "ON")),
		float(judgment.get("delta_ms", 0.0)),
		custom_label
	)


func _update_camera_shake(delta: float) -> void:
	if arena_camera == null:
		return
	if _shake_strength <= 0.001:
		_shake_strength = 0.0
		arena_camera.offset = Vector2.ZERO
		return

	_shake_phase += maxf(delta, 0.016) * 58.0
	var mag: float = _shake_strength * MAX_SHAKE_PX
	arena_camera.offset = Vector2(
		sin(_shake_phase * 1.37) * mag,
		cos(_shake_phase * 1.91) * mag * 0.78
	)
	_shake_strength = maxf(0.0, _shake_strength * exp(-SHAKE_DECAY_RATE * maxf(delta, 0.0)))
	if _shake_strength < 0.005:
		_shake_strength = 0.0
		arena_camera.offset = Vector2.ZERO


func _sync_visuals(delta: float) -> void:
	var energy: Dictionary = rhythm_clock.current_energy
	var bass: float = float(energy.get("bass", 0.4))
	var mid: float = float(energy.get("mid", 0.3))
	var high: float = float(energy.get("high", 0.25))
	var section_intensity: float = rhythm_clock.current_section_intensity

	var color_lerp_t: float = clampf(delta * 5.0, 0.0, 1.0)
	if color_lerp_t <= 0.0:
		_display_accent_color = _current_accent_color
	else:
		_display_accent_color = _display_accent_color.lerp(_current_accent_color, color_lerp_t)

	var active_pulse: float = rhythm_clock.pulse_value
	var active_time: float = rhythm_clock.song_time_sec
	if not _is_track_running() and not rhythm_clock.manual_clock_enabled:
		active_pulse = 0.09 + 0.06 * (0.5 + 0.5 * sin(_standby_time_sec * 1.8))
		active_time = _standby_time_sec

	if backdrop_nave != null:
		backdrop_nave.apply_state(
			active_pulse,
			section_intensity,
			_display_accent_color,
			delta
		)

	if backdrop_rosacea != null:
		if backdrop_nave != null:
			backdrop_rosacea.position = ROSACEA_BASE_POS + backdrop_nave.get_mid_parallax_offset()
		var push_rosacea: bool = true
		if _is_web_runtime and delta > 0.0:
			_web_rosacea_acc += delta
			if _web_rosacea_acc < 0.040 and active_pulse < 0.85:
				push_rosacea = false
			else:
				_web_rosacea_acc = 0.0
		if push_rosacea:
			backdrop_rosacea.vitral_opacity = clampf(0.58 + 0.22 * section_intensity + 0.14 * active_pulse, 0.48, 0.90)
			backdrop_rosacea.apply_beat_state(
				active_pulse,
				rhythm_clock.beat_phase,
				bass,
				mid,
				high,
				_display_accent_color,
				active_time
			)

	if god_rays_rect != null and god_rays_rect.visible and god_rays_rect.material is ShaderMaterial:
		var push_rays: bool = true
		if _is_web_runtime and delta > 0.0:
			_web_godrays_acc += delta
			if _web_godrays_acc < 0.050 and active_pulse < 0.85:
				push_rays = false
			else:
				_web_godrays_acc = 0.0
		if push_rays:
			var ray_mat: ShaderMaterial = god_rays_rect.material as ShaderMaterial
			ray_mat.set_shader_parameter("u_pulse", active_pulse)
			ray_mat.set_shader_parameter("u_bass", clampf(bass, 0.0, 1.0))
			ray_mat.set_shader_parameter("u_high", clampf(high, 0.0, 1.0))
			ray_mat.set_shader_parameter("u_section_intensity", section_intensity)
			ray_mat.set_shader_parameter("u_time", active_time)
			ray_mat.set_shader_parameter("u_accent_color", _display_accent_color)

	if abyss_mist_rect != null and abyss_mist_rect.visible and abyss_mist_rect.material is ShaderMaterial:
		var mist_mat: ShaderMaterial = abyss_mist_rect.material as ShaderMaterial
		mist_mat.set_shader_parameter("u_time", active_time)
		mist_mat.set_shader_parameter("u_pulse", active_pulse)
		mist_mat.set_shader_parameter("u_section_intensity", section_intensity)
		mist_mat.set_shader_parameter("u_accent_color", _display_accent_color)

	if arena_floor != null:
		arena_floor.apply_beat_state(
			active_pulse,
			rhythm_clock.beat_phase,
			bass,
			mid,
			high,
			section_intensity,
			_display_accent_color,
			active_time,
			geometry.logical_to_uv(_player_focus_logical),
			_player_glow_strength
		)

	if lighting_rig != null:
		var push_lighting: bool = true
		if _is_web_runtime and delta > 0.0:
			_web_lighting_acc += delta
			if _web_lighting_acc < 0.032 and active_pulse < 0.85:
				push_lighting = false
			else:
				_web_lighting_acc = 0.0
		if push_lighting:
			var orfeu_screen: Vector2 = knight.position if knight != null else geometry.logical_to_screen(_player_focus_logical)
			var crystal_active: bool = training_crystal != null and training_crystal.crystal_enabled and not training_crystal.is_shattered()
			var crystal_screen: Vector2 = training_crystal.position if training_crystal != null else geometry.logical_to_screen(TrainingCrystal.DEFAULT_LOGICAL_POS)
			var casters: Array[Dictionary] = [
				{
					"pos": orfeu_screen,
					"radius": 20.0,
					"height": 76.0,
					"color": CathedralLightingRig.COL_ORFEU_LIGHT,
					"bounce": 0.45 + 0.50 * _player_glow_strength,
				},
			]
			var caster_limit: int = 2 if _is_web_runtime else CathedralLightingRig.MAX_CASTERS
			if crystal_active and casters.size() < caster_limit:
				casters.append({
					"pos": crystal_screen,
					"radius": 24.0,
					"height": 88.0,
					"color": CathedralLightingRig.COL_CRYSTAL_LIGHT.lerp(_display_accent_color, 0.35),
					"bounce": 0.68,
				})
			for shard: ShardEnemy in active_shards:
				if casters.size() >= caster_limit:
					break
				if is_instance_valid(shard) and not shard.is_dead:
					casters.append({
						"pos": shard.position,
						"radius": 18.0,
						"height": 64.0,
						"color": COLOR_DROP,
						"bounce": 0.72 if shard.ai_state == ShardEnemy.AiState.TELEGRAPH else 0.48,
					})
			for prisma: PrismaEnemy in active_prismas:
				if casters.size() >= caster_limit:
					break
				if is_instance_valid(prisma) and not prisma.is_dead:
					casters.append({
						"pos": prisma.position,
						"radius": 18.0,
						"height": 72.0,
						"color": COLOR_BUILDUP,
						"bounce": 0.80 if prisma.ai_state == PrismaEnemy.AiState.CHARGE_ONSET else 0.52,
					})
			var boss_alive: bool = active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead
			lighting_rig.apply_lighting_state({
				"elapsed_sec": active_time,
				"pulse": active_pulse,
				"section_intensity": section_intensity,
				"accent_color": _display_accent_color,
				"rosacea_pos": backdrop_rosacea.position if backdrop_rosacea != null else ROSACEA_BASE_POS,
				"orfeu_pos": orfeu_screen,
				"orfeu_energy": 0.65 + 0.72 * _player_glow_strength,
				"crystal_pos": crystal_screen,
				"crystal_energy": 0.85 if crystal_active else 0.06,
				"crystal_color": CathedralLightingRig.COL_CRYSTAL_LIGHT.lerp(_display_accent_color, 0.35),
				"feature_pos": active_boss.position if boss_alive else ROSACEA_BASE_POS,
				"feature_energy": (1.40 if rhythm_clock.current_section_type == "DROP" else 0.95) if boss_alive else 0.0,
				"feature_color": active_boss.get_glow_color() if boss_alive else _display_accent_color,
				"casters": casters,
			})

	if parallax_layer != null:
		parallax_layer.apply_atmosphere(
			active_pulse,
			high,
			_display_accent_color,
			active_time,
			delta
		)

	if beat_guide_overlay != null:
		beat_guide_overlay.update_state(
			rhythm_clock.beat_phase,
			active_pulse,
			_display_accent_color,
			geometry.logical_to_screen(_player_focus_logical),
			geometry.y_scale,
			delta
		)

	if arena_hud != null:
		if not _is_web_runtime or delta <= 0.0:
			arena_hud.update_hud(get_telemetry_snapshot())
		else:
			_web_hud_acc += delta
			if _web_hud_acc >= 0.05:
				_web_hud_acc = 0.0
				arena_hud.update_hud(get_telemetry_snapshot())


func _setup_lighting_pipeline() -> void:
	if lighting_rig == null:
		return
	var floor_mat: ShaderMaterial = arena_floor.get_shader_material() if arena_floor != null else null
	lighting_rig.setup(geometry, floor_mat, post_fx_rect)

	if knight != null:
		CathedralLightingRig.attach_foot_occluder(knight, 15.0, 8.0)
		if knight.visual_rig != null:
			var orfeu_mat: ShaderMaterial = CathedralLightingRig.create_entity_material(56.0, 80.0, -36.0, 0.0)
			knight.visual_rig.material = orfeu_mat
			lighting_rig.register_entity_material(orfeu_mat)

	if training_crystal != null:
		CathedralLightingRig.attach_foot_occluder(training_crystal, 19.0, 9.5)
		var crystal_mat: ShaderMaterial = CathedralLightingRig.create_entity_material(56.0, 90.0, -44.0, 1.0)
		training_crystal.material = crystal_mat
		lighting_rig.register_entity_material(crystal_mat)


func spawn_shard(logical_pos: Vector2) -> ShardEnemy:
	if combat_layer == null or active_shards.size() >= MAX_ACTIVE_SHARDS:
		return null
	var shard: ShardEnemy = ShardEnemy.new()
	shard.name = "Shard_%d" % Time.get_ticks_usec()
	combat_layer.add_child(shard)
	var beat_iv: float = rhythm_clock.chart.get_beat_interval_sec() if (rhythm_clock != null and rhythm_clock.chart != null) else 0.50
	shard.setup(geometry, logical_pos, vitral_shatter_fx, lighting_rig, beat_iv)
	shard.enemy_shattered.connect(_on_enemy_shattered)
	shard.lunge_resolved.connect(_on_shard_lunge_resolved)
	active_shards.append(shard)
	return shard


func spawn_prisma(logical_pos: Vector2) -> PrismaEnemy:
	if combat_layer == null or active_prismas.size() >= MAX_ACTIVE_PRISMAS:
		return null
	var prisma: PrismaEnemy = PrismaEnemy.new()
	prisma.name = "Prisma_%d" % Time.get_ticks_usec()
	combat_layer.add_child(prisma)
	var beat_iv: float = rhythm_clock.chart.get_beat_interval_sec() if (rhythm_clock != null and rhythm_clock.chart != null) else 0.50
	prisma.setup(geometry, logical_pos, vitral_shatter_fx, lighting_rig, beat_iv)
	prisma.projectile_fired.connect(_on_prisma_projectile_fired)
	prisma.enemy_shattered.connect(_on_enemy_shattered)
	active_prismas.append(prisma)
	return prisma


func spawn_prism_projectile(
	start_logical: Vector2,
	dir_logical: Vector2,
	speed_px: float = PrismProjectile.DEFAULT_SPEED_PX,
	player_dmg: int = PrismProjectile.DEFAULT_PLAYER_DAMAGE,
	bolt_col: Color = PrismProjectile.COL_EMERALD,
	src_type: String = "PRISMA",
	src_node: Node2D = null
) -> PrismProjectile:
	if combat_layer == null or active_projectiles.size() >= MAX_ACTIVE_PROJECTILES:
		return null
	var proj: PrismProjectile = PrismProjectile.new()
	proj.name = "PrismBolt_%d" % Time.get_ticks_usec()
	add_child(proj)
	proj.setup(geometry, start_logical, dir_logical, speed_px, player_dmg, bolt_col, src_type, src_node)
	proj.projectile_reflected.connect(_on_projectile_reflected)
	proj.projectile_hit_player.connect(_on_projectile_hit_player)
	active_projectiles.append(proj)
	return proj


func spawn_seraph_boss() -> SeraphBoss:
	if combat_layer == null:
		return null
	if active_boss != null and is_instance_valid(active_boss):
		if not active_boss.is_dead and not active_boss.is_retreating:
			active_boss.set_music_section(rhythm_clock.current_section_type if rhythm_clock != null else "DROP")
			return active_boss
		if active_boss.get_parent() != null:
			active_boss.get_parent().remove_child(active_boss)
		active_boss.free()
		active_boss = null
	var boss: SeraphBoss = SeraphBoss.new()
	boss.name = "SeraphBoss"
	combat_layer.add_child(boss)
	var beat_iv: float = rhythm_clock.chart.get_beat_interval_sec() if (rhythm_clock != null and rhythm_clock.chart != null) else 0.50
	var sec_t: String = rhythm_clock.current_section_type if rhythm_clock != null else "DROP"
	boss.setup(geometry, vitral_shatter_fx, lighting_rig, beat_iv, sec_t)
	boss.boss_bolt_fired.connect(_on_boss_bolt_fired)
	boss.boss_pulse_requested.connect(_on_boss_pulse_requested)
	boss.boss_beam_hit_player.connect(_on_boss_beam_hit_player)
	boss.boss_shattered.connect(_on_enemy_shattered)
	active_boss = boss
	return boss


func clear_active_enemies() -> void:
	for shard: ShardEnemy in active_shards:
		if is_instance_valid(shard):
			if shard.get_parent() != null:
				shard.get_parent().remove_child(shard)
			shard.free()
	active_shards.clear()

	for prisma: PrismaEnemy in active_prismas:
		if is_instance_valid(prisma):
			if prisma.get_parent() != null:
				prisma.get_parent().remove_child(prisma)
			prisma.free()
	active_prismas.clear()

	for proj: PrismProjectile in active_projectiles:
		if is_instance_valid(proj):
			if proj.get_parent() != null:
				proj.get_parent().remove_child(proj)
			proj.free()
	active_projectiles.clear()

	if active_boss != null and is_instance_valid(active_boss):
		if active_boss.get_parent() != null:
			active_boss.get_parent().remove_child(active_boss)
		active_boss.free()
	active_boss = null

	for cross: GraceCrossPickup in active_grace_crosses:
		if is_instance_valid(cross):
			if cross.get_parent() != null:
				cross.get_parent().remove_child(cross)
			cross.free()
	active_grace_crosses.clear()


func spawn_grace_cross(logical_pos: Vector2) -> GraceCrossPickup:
	if combat_layer == null or get_active_grace_cross_count() >= MAX_ACTIVE_GRACE_CROSSES:
		return null
	var cross: GraceCrossPickup = GraceCrossPickup.new()
	cross.name = "GraceCross_%d_%d" % [_grace_spawn_serial, Time.get_ticks_usec()]
	_grace_spawn_serial += 1
	combat_layer.add_child(cross)
	cross.setup(geometry, logical_pos)
	cross.grace_collected.connect(_on_grace_cross_collected)
	active_grace_crosses.append(cross)
	if combat_vfx != null:
		combat_vfx.spawn_impact_star(cross.position + Vector2(0.0, -24.0), GraceCrossPickup.COL_GOLD_PANE, 20.0, false)
	return cross


func spawn_random_grace_cross() -> GraceCrossPickup:
	if get_active_grace_cross_count() >= MAX_ACTIVE_GRACE_CROSSES:
		return null
	var candidate: Vector2 = Vector2(0.0, 120.0)
	for _attempt: int in range(12):
		var angle_deg: float = _grace_rng.randf_range(0.0, 360.0)
		var radius_norm: float = _grace_rng.randf_range(0.30, 0.78)
		var pos: Vector2 = geometry.polar_to_logical(angle_deg, radius_norm)
		if knight != null and pos.distance_to(knight.logical_pos) < 110.0:
			continue
		if active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead and pos.distance_to(active_boss.logical_pos) < 105.0:
			continue
		var too_close_other: bool = false
		for existing: GraceCrossPickup in active_grace_crosses:
			if is_instance_valid(existing) and not existing.is_collected and not existing.is_expired:
				if pos.distance_to(existing.logical_pos) < 95.0:
					too_close_other = true
					break
		if too_close_other:
			continue
		candidate = pos
		break
	return spawn_grace_cross(candidate)


func get_active_grace_cross_count() -> int:
	var count: int = 0
	for cross: GraceCrossPickup in active_grace_crosses:
		if is_instance_valid(cross) and not cross.is_collected and not cross.is_expired:
			count += 1
	return count


func _reseed_grace_rng() -> void:
	var seed_val: int = 20261206
	if rhythm_clock != null and rhythm_clock.chart != null:
		seed_val = int(abs(hash(rhythm_clock.chart.track_title))) ^ int(round(rhythm_clock.chart.bpm * 100.0))
	_grace_rng.seed = maxi(1, seed_val)


func get_active_enemy_count() -> int:
	var count: int = 0
	for shard: ShardEnemy in active_shards:
		if is_instance_valid(shard) and not shard.is_dead:
			count += 1
	for prisma: PrismaEnemy in active_prismas:
		if is_instance_valid(prisma) and not prisma.is_dead:
			count += 1
	if active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead:
		count += 1
	return count


func get_active_projectile_count() -> int:
	var count: int = 0
	for proj: PrismProjectile in active_projectiles:
		if is_instance_valid(proj) and not proj.is_expired:
			count += 1
	return count


func _step_active_enemies(delta: float) -> void:
	var idx: int = active_shards.size() - 1
	while idx >= 0:
		var shard: ShardEnemy = active_shards[idx]
		if not is_instance_valid(shard) or shard.is_dead:
			if is_instance_valid(shard):
				if shard.get_parent() != null:
					shard.get_parent().remove_child(shard)
				shard.free()
			active_shards.remove_at(idx)
		else:
			shard.step_enemy(delta, knight)
		idx -= 1

	var pidx: int = active_prismas.size() - 1
	while pidx >= 0:
		var prisma: PrismaEnemy = active_prismas[pidx]
		if not is_instance_valid(prisma) or prisma.is_dead:
			if is_instance_valid(prisma):
				if prisma.get_parent() != null:
					prisma.get_parent().remove_child(prisma)
				prisma.free()
			active_prismas.remove_at(pidx)
		else:
			prisma.step_enemy(delta, knight)
		pidx -= 1

	if active_boss != null:
		if not is_instance_valid(active_boss) or active_boss.is_dead:
			if is_instance_valid(active_boss):
				if active_boss.get_parent() != null:
					active_boss.get_parent().remove_child(active_boss)
				active_boss.free()
			active_boss = null
		else:
			active_boss.step_boss(delta, knight)

	_step_active_projectiles(delta)
	_step_active_grace_crosses(delta)


func _step_active_grace_crosses(delta: float) -> void:
	var gidx: int = active_grace_crosses.size() - 1
	while gidx >= 0:
		var cross: GraceCrossPickup = active_grace_crosses[gidx]
		if not is_instance_valid(cross) or cross.is_collected or cross.is_expired:
			if is_instance_valid(cross):
				if cross.get_parent() != null:
					cross.get_parent().remove_child(cross)
				cross.free()
			active_grace_crosses.remove_at(gidx)
			gidx -= 1
			continue

		cross.step_pickup(delta, knight)
		if cross.is_collected or cross.is_expired:
			if cross.get_parent() != null:
				cross.get_parent().remove_child(cross)
			cross.free()
			active_grace_crosses.remove_at(gidx)
		gidx -= 1


func _on_grace_cross_collected(
	pickup: GraceCrossPickup,
	healed_hp: int,
	bonus_score: int,
	is_overchime: bool,
	is_rhythm_bonus: bool
) -> void:
	if rhythm_judge != null and bonus_score > 0:
		rhythm_judge.register_hit_bonus(bonus_score)
	if knight != null and knight.combat_sfx != null:
		knight.combat_sfx.play_heal_chime()
	if vitral_shatter_fx != null:
		vitral_shatter_fx.spawn_shatter(pickup.position + Vector2(0.0, -24.0), GraceCrossPickup.get_shatter_palette(), 12, 0.95, 34.0)
	if combat_vfx != null:
		combat_vfx.spawn_impact_star(pickup.position + Vector2(0.0, -24.0), GraceCrossPickup.COL_GOLD_PANE, 30.0 if (is_rhythm_bonus or is_overchime) else 22.0, false)
	if beat_guide_overlay != null:
		var label_txt: String = "OVERCHIME +%d" % bonus_score if is_overchime else ("GRACE +%d HP!" % healed_hp if is_rhythm_bonus else "+%d HP" % healed_hp)
		beat_guide_overlay.spawn_judgment_popup(pickup.position, RhythmJudge.GRADE_PERFECT if (is_rhythm_bonus or is_overchime) else RhythmJudge.GRADE_GREAT, "ON", 0.0, label_txt)
	if web_bridge != null:
		web_bridge.push_telemetry()


func _step_active_projectiles(delta: float) -> void:
	var bidx: int = active_projectiles.size() - 1
	while bidx >= 0:
		var proj: PrismProjectile = active_projectiles[bidx]
		if not is_instance_valid(proj) or proj.is_expired:
			if is_instance_valid(proj):
				if proj.get_parent() != null:
					proj.get_parent().remove_child(proj)
				proj.free()
			active_projectiles.remove_at(bidx)
			bidx -= 1
			continue

		proj.step_projectile(delta, knight)
		if proj.reflected and not proj.is_expired:
			_check_reflected_projectile_hits(proj)

		if proj.is_expired:
			if proj.get_parent() != null:
				proj.get_parent().remove_child(proj)
			proj.free()
			active_projectiles.remove_at(bidx)
		bidx -= 1


func _check_reflected_projectile_hits(proj: PrismProjectile) -> void:
	if active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead:
		if proj.logical_pos.distance_to(active_boss.logical_pos) <= PrismProjectile.HIT_RADIUS + SeraphBoss.HIT_RADIUS:
			proj.is_expired = true
			active_boss.apply_damage(proj.damage_on_reflect, RhythmJudge.GRADE_PERFECT, true)
			if combat_vfx != null:
				combat_vfx.spawn_impact_star(active_boss.position + Vector2(0.0, -24.0), RhythmJudge.COLOR_PERFECT, 38.0, false)
			if beat_guide_overlay != null:
				beat_guide_overlay.spawn_judgment_popup(active_boss.position, RhythmJudge.GRADE_PERFECT, "ON", 0.0, "REFLECT +%d" % proj.damage_on_reflect)
			return

	for prisma: PrismaEnemy in active_prismas:
		if is_instance_valid(prisma) and not prisma.is_dead:
			if proj.logical_pos.distance_to(prisma.logical_pos) <= PrismProjectile.HIT_RADIUS + PrismaEnemy.HIT_RADIUS:
				proj.is_expired = true
				prisma.apply_damage(proj.damage_on_reflect, RhythmJudge.GRADE_PERFECT, proj.direction * 320.0, true)
				if combat_vfx != null:
					combat_vfx.spawn_impact_star(prisma.position + Vector2(0.0, -30.0), RhythmJudge.COLOR_PERFECT, 32.0, false)
				if beat_guide_overlay != null:
					beat_guide_overlay.spawn_judgment_popup(prisma.position, RhythmJudge.GRADE_PERFECT, "ON", 0.0, "REFLECT +%d" % proj.damage_on_reflect)
				return

	for shard: ShardEnemy in active_shards:
		if is_instance_valid(shard) and not shard.is_dead:
			if proj.logical_pos.distance_to(shard.logical_pos) <= PrismProjectile.HIT_RADIUS + ShardEnemy.HIT_RADIUS:
				proj.is_expired = true
				shard.apply_damage(proj.damage_on_reflect, RhythmJudge.GRADE_PERFECT, proj.direction * 320.0, true)
				if combat_vfx != null:
					combat_vfx.spawn_impact_star(shard.position + Vector2(0.0, -26.0), RhythmJudge.COLOR_PERFECT, 30.0, false)
				if beat_guide_overlay != null:
					beat_guide_overlay.spawn_judgment_popup(shard.position, RhythmJudge.GRADE_PERFECT, "ON", 0.0, "REFLECT +%d" % proj.damage_on_reflect)
				return


func _apply_knight_attack_to_enemies(
	origin_logical: Vector2,
	aim_dir: Vector2,
	reach_px: float,
	half_arc_rad: float,
	judgment: Dictionary
) -> void:
	var grade: String = str(judgment.get("grade", RhythmJudge.GRADE_OFF_BEAT))
	var hit_any: bool = false
	for shard: ShardEnemy in active_shards:
		if not is_instance_valid(shard) or shard.is_dead:
			continue
		var res: Dictionary = shard.try_receive_attack(origin_logical, aim_dir, reach_px, half_arc_rad, judgment)
		if bool(res.get("hit", false)):
			hit_any = true
			_reward_enemy_hit(shard.position, grade, int(res.get("damage", 0)), int(res.get("bonus_score", 0)))

	for prisma: PrismaEnemy in active_prismas:
		if not is_instance_valid(prisma) or prisma.is_dead:
			continue
		var res_p: Dictionary = prisma.try_receive_attack(origin_logical, aim_dir, reach_px, half_arc_rad, judgment)
		if bool(res_p.get("hit", false)):
			hit_any = true
			_reward_enemy_hit(prisma.position, grade, int(res_p.get("damage", 0)), int(res_p.get("bonus_score", 0)))

	if active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead:
		var res_b: Dictionary = active_boss.try_receive_attack(origin_logical, aim_dir, reach_px, half_arc_rad, judgment)
		if bool(res_b.get("hit", false)):
			hit_any = true
			_reward_enemy_hit(active_boss.position, grade, int(res_b.get("damage", 0)), int(res_b.get("bonus_score", 0)))

	# Qualquer golpe da Lamina da Lira destroi projeteis inimigos no arco (bonus de score em PERFECT/GREAT!)
	for proj: PrismProjectile in active_projectiles:
		if is_instance_valid(proj) and not proj.is_expired and not proj.reflected:
			if proj.try_slice_by_attack(origin_logical, aim_dir, reach_px, half_arc_rad, grade):
				hit_any = true
				var slice_bonus: int = 45 if grade == RhythmJudge.GRADE_PERFECT else (25 if grade == RhythmJudge.GRADE_GREAT else 0)
				if rhythm_judge != null and slice_bonus > 0:
					rhythm_judge.register_hit_bonus(slice_bonus)
				if vitral_shatter_fx != null:
					vitral_shatter_fx.spawn_shatter(proj.position + Vector2(0.0, -24.0), [proj.bolt_color, Color.WHITE], 5, 0.72, 22.0)
				if combat_vfx != null:
					var star_c: Color = RhythmJudge.COLOR_PERFECT if grade == RhythmJudge.GRADE_PERFECT else (RhythmJudge.COLOR_GREAT if grade == RhythmJudge.GRADE_GREAT else Color(0.86, 0.88, 0.94, 1.0))
					combat_vfx.spawn_impact_star(proj.position + Vector2(0.0, -24.0), star_c, 22.0 if slice_bonus > 0 else 15.0, false)
				if beat_guide_overlay != null:
					beat_guide_overlay.spawn_judgment_popup(proj.position, grade, "ON", 0.0, "SLICE!" if slice_bonus > 0 else "CUT")

	# Golpear uma Cruz de Graca com a espada tambem a coleta ("tocar a reliquia na batida")
	for cross: GraceCrossPickup in active_grace_crosses:
		if is_instance_valid(cross) and not cross.is_collected and not cross.is_expired:
			if cross.try_collect_by_attack(origin_logical, aim_dir, reach_px, half_arc_rad, judgment, knight):
				hit_any = true

	if hit_any:
		if knight != null and knight.combat_sfx != null:
			knight.combat_sfx.play_crystal_hit(grade)
		if grade == RhythmJudge.GRADE_PERFECT:
			trigger_hitstop(0.014)
			add_camera_shake(0.28)
		elif grade == RhythmJudge.GRADE_GREAT:
			add_camera_shake(0.14)


func _reward_enemy_hit(screen_pos: Vector2, grade: String, dmg: int, bonus: int) -> void:
	if rhythm_judge != null and bonus > 0:
		rhythm_judge.register_hit_bonus(bonus)
	if combat_vfx != null:
		var star_col: Color = RhythmJudge.get_color_for_grade(grade)
		combat_vfx.spawn_impact_star(screen_pos + Vector2(0.0, -26.0), star_col, 24.0 if grade == RhythmJudge.GRADE_PERFECT else 16.0, false)
	if beat_guide_overlay != null:
		beat_guide_overlay.spawn_judgment_popup(screen_pos, grade, "ON", 0.0, "+%d" % dmg)


func _on_director_spawn_requested(enemy_type: String, logical_pos: Vector2, _evt: Dictionary) -> void:
	if _victory_pending or _victory_triggered:
		return
	if enemy_type == ShardEnemy.ENEMY_TYPE:
		spawn_shard(logical_pos)
	elif enemy_type == PrismaEnemy.ENEMY_TYPE:
		spawn_prisma(logical_pos)


func _on_director_enemy_attack_requested(enemy_type: String, _logical_pos: Vector2, _evt: Dictionary) -> void:
	if knight == null or _victory_pending or _victory_triggered:
		return
	if enemy_type == ShardEnemy.ENEMY_TYPE:
		var best: ShardEnemy = null
		var best_dist: float = 999999.0
		for shard: ShardEnemy in active_shards:
			if is_instance_valid(shard) and not shard.is_dead and shard.ai_state == ShardEnemy.AiState.CHASE:
				var d: float = shard.logical_pos.distance_to(knight.logical_pos)
				if d < best_dist:
					best_dist = d
					best = shard
		if best != null:
			best.request_telegraph_attack(knight.logical_pos)
	elif enemy_type == PrismaEnemy.ENEMY_TYPE:
		for prisma: PrismaEnemy in active_prismas:
			if is_instance_valid(prisma) and not prisma.is_dead and prisma.request_onset_charge(knight.logical_pos):
				break
	elif enemy_type == SeraphBoss.ENEMY_TYPE:
		if active_boss != null and is_instance_valid(active_boss) and not active_boss.is_dead:
			active_boss.request_pattern_attack(knight.logical_pos)


func _on_director_boss_phase_requested(_evt: Dictionary) -> void:
	if _victory_pending or _victory_triggered:
		return
	var boss: SeraphBoss = spawn_seraph_boss()
	if boss != null and beat_guide_overlay != null:
		beat_guide_overlay.spawn_judgment_popup(Vector2(640.0, 240.0), RhythmJudge.GRADE_OFF_BEAT, "ON", 0.0, "SERAFIM DA ROSACEA!")


func _on_boss_bolt_fired(boss: SeraphBoss, start_logical: Vector2, dir_logical: Vector2) -> void:
	spawn_prism_projectile(start_logical, dir_logical, SeraphBoss.BOLT_SPEED_PX, SeraphBoss.BOLT_DAMAGE, COLOR_DROP, SeraphBoss.ENEMY_TYPE, boss)


func _on_boss_pulse_requested(_boss: SeraphBoss, origin_logical: Vector2, intensity: float) -> void:
	# Boss so emite boss_pulse_requested estritamente no toque forte (beat_in_bar == 1)!
	if encounter_director != null:
		encounter_director.launch_strong_beat_pulse_now(origin_logical, "BASS", intensity)
	if knight != null and knight.combat_sfx != null:
		knight.combat_sfx.play_arena_pulse()


func _on_boss_beam_hit_player(_boss: SeraphBoss, outcome: String) -> void:
	if beat_guide_overlay == null or knight == null:
		return
	if outcome == "GUARDED":
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_GREAT, "ON", 0.0, "GUARDED")
	elif outcome == "HIT":
		add_camera_shake(0.32)
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_OFF_BEAT, "ON", 0.0, "SOLAR -%d HP" % SeraphBoss.BEAM_DAMAGE)


func _on_director_onset_triggered(onset: Dictionary) -> void:
	if knight == null or active_prismas.is_empty():
		return
	var band: String = str(onset.get("band", "MID"))
	if band == "MID" or band == "HIGH":
		for prisma: PrismaEnemy in active_prismas:
			if is_instance_valid(prisma) and not prisma.is_dead and prisma.request_onset_charge(knight.logical_pos):
				break


func _on_prisma_projectile_fired(enemy: PrismaEnemy, start_logical: Vector2, dir_logical: Vector2) -> void:
	spawn_prism_projectile(start_logical, dir_logical, PrismProjectile.DEFAULT_SPEED_PX, PrismProjectile.DEFAULT_PLAYER_DAMAGE, PrismProjectile.COL_EMERALD, PrismaEnemy.ENEMY_TYPE, enemy)
	if knight != null and knight.combat_sfx != null:
		knight.combat_sfx.play_enemy_spawn()


func _on_projectile_reflected(_proj: PrismProjectile) -> void:
	if rhythm_judge != null:
		rhythm_judge.register_projectile_reflected()
	add_camera_shake(0.24)
	trigger_hitstop(0.014)
	if beat_guide_overlay != null and knight != null:
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_PERFECT, "ON", 0.0, "PARRY REFLECT!")


func _on_projectile_hit_player(_proj: PrismProjectile, outcome: String) -> void:
	if beat_guide_overlay == null or knight == null:
		return
	if outcome == "GUARDED":
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_GREAT, "ON", 0.0, "GUARDED")
	elif outcome == "HIT":
		add_camera_shake(0.22)
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_OFF_BEAT, "ON", 0.0, "-%d HP" % PrismProjectile.DEFAULT_PLAYER_DAMAGE)


func _on_enemy_shattered(
	_enemy: Node2D,
	enemy_type: String,
	screen_pos: Vector2,
	score_value: int,
	killed_by_special: bool
) -> void:
	var awarded: int = score_value
	if rhythm_judge != null:
		awarded = rhythm_judge.register_enemy_defeated(enemy_type, score_value)
	if knight != null and knight.combat_sfx != null:
		knight.combat_sfx.play_shatter()
	trigger_hitstop(0.018)
	add_camera_shake(0.34)
	if combat_vfx != null:
		combat_vfx.spawn_impact_star(screen_pos + Vector2(0.0, -28.0), RhythmJudge.COLOR_PERFECT, 32.0, false)
	if beat_guide_overlay != null:
		var tag: String = "PARRY SHATTER +%d" % awarded if killed_by_special else "SHATTER +%d" % awarded
		beat_guide_overlay.spawn_judgment_popup(screen_pos, RhythmJudge.GRADE_PERFECT, "ON", 0.0, tag)

	# Comportamento ao derrotar o Boss Serafim da Rosacea:
	# - FULL_TRACK (faixas CC0 / uploads): NAO encerra a musica; concede +1.500 BOSS SHATTER BONUS e recua ate o proximo DROP!
	# - SPIKE_LOOP (demo curta de 16s / Sprint 6): celebra 1.0s e abre Tela de Vitoria.
	if enemy_type == SeraphBoss.ENEMY_TYPE and not _victory_pending and not _victory_triggered:
		if is_full_track_mode():
			var shatter_bonus: int = RhythmJudge.BOSS_SHATTER_BONUS
			if rhythm_judge != null:
				shatter_bonus = rhythm_judge.register_boss_shatter_bonus(RhythmJudge.BOSS_SHATTER_BONUS)
			_boss_shatter_banner_sec = BOSS_SHATTER_BANNER_DURATION_SEC
			_clear_boss_projectiles_only()
			if knight != null and knight.combat_sfx != null:
				knight.combat_sfx.play_heal_chime()
			if beat_guide_overlay != null:
				beat_guide_overlay.spawn_judgment_popup(Vector2(640.0, 260.0), RhythmJudge.GRADE_PERFECT, "ON", 0.0, "BOSS SHATTER BONUS +%d!" % shatter_bonus)
			if arena_hud != null:
				arena_hud.update_hud(get_telemetry_snapshot())
			if web_bridge != null:
				web_bridge.push_telemetry(true)
		else:
			_victory_pending = true
			_victory_delay_sec = VICTORY_CELEBRATION_SEC
			_clear_minions_and_hazards_on_victory()
			if knight != null and knight.combat_sfx != null:
				knight.combat_sfx.play_heal_chime()
			if beat_guide_overlay != null:
				beat_guide_overlay.spawn_judgment_popup(Vector2(640.0, 260.0), RhythmJudge.GRADE_PERFECT, "ON", 0.0, "SERAFIM ESTILHACADO! VITORIA!")
			if arena_hud != null:
				arena_hud.update_hud(get_telemetry_snapshot())


func _clear_boss_projectiles_only() -> void:
	for proj: PrismProjectile in active_projectiles:
		if is_instance_valid(proj) and not proj.is_expired and proj.source_type == SeraphBoss.ENEMY_TYPE:
			proj.is_expired = true


func _clear_minions_and_hazards_on_victory() -> void:
	for proj: PrismProjectile in active_projectiles:
		if is_instance_valid(proj):
			proj.is_expired = true
	for shard: ShardEnemy in active_shards:
		if is_instance_valid(shard) and not shard.is_dead:
			if vitral_shatter_fx != null:
				vitral_shatter_fx.spawn_shatter(shard.position + Vector2(0.0, -24.0), ShardVisualRig.get_shatter_palette(), 8, 0.9, 28.0)
			shard.is_dead = true
	for prisma: PrismaEnemy in active_prismas:
		if is_instance_valid(prisma) and not prisma.is_dead:
			if vitral_shatter_fx != null:
				vitral_shatter_fx.spawn_shatter(prisma.position + Vector2(0.0, -28.0), PrismaVisualRig.get_shatter_palette(), 8, 0.9, 28.0)
			prisma.is_dead = true
	if encounter_director != null:
		encounter_director.reset_director()


func _on_shard_lunge_resolved(_enemy: ShardEnemy, outcome: String) -> void:
	if beat_guide_overlay == null or knight == null:
		return
	if outcome == "GUARDED":
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_GREAT, "ON", 0.0, "GUARDED")
	elif outcome == "DODGED":
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_PERFECT, "ON", 0.0, "DODGE!")
	elif outcome == "HIT":
		add_camera_shake(0.26)
		beat_guide_overlay.spawn_judgment_popup(knight.position, RhythmJudge.GRADE_OFF_BEAT, "ON", 0.0, "-%d HP" % ShardEnemy.LUNGE_DAMAGE)


func _color_for_section(section_type: String) -> Color:
	match section_type:
		"BUILDUP":
			return COLOR_BUILDUP
		"DROP":
			return COLOR_DROP
		"COOLDOWN":
			return COLOR_COOLDOWN
		_:
			return COLOR_CALM
