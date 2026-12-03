class_name SpikeArena
extends Node2D

## Cena Spike da Sprint 1: reproduz metronomo 120 BPM sincronizado ao RhythmClock
## e pulsa um poligono procedural de vitral gotico na batida.

const COLOR_CALM: Color = Color(0.659, 0.333, 0.969, 1.0)      # #A855F7 Ametista
const COLOR_BUILDUP: Color = Color(0.063, 0.725, 0.506, 1.0)   # #10B981 Esmeralda
const COLOR_DROP: Color = Color(0.957, 0.247, 0.369, 1.0)      # #F43F5E Rubi
const COLOR_COOLDOWN: Color = Color(0.0, 0.898, 1.0, 1.0)      # #00E5FF Ciano
const COLOR_LEAD: Color = Color(0.071, 0.071, 0.102, 0.95)     # #12121A Chumbo
const COLOR_LEAD_DARK: Color = Color(0.047, 0.047, 0.071, 0.96)
const COLOR_BRASS: Color = Color(0.851, 0.643, 0.255, 0.38)    # #D9A441 Latao
const COLOR_BRASS_SUBTLE: Color = Color(0.851, 0.643, 0.255, 0.18)

@export var auto_start_audio: bool = true

@onready var metronome_player: AudioStreamPlayer = $MetronomePlayer as AudioStreamPlayer
@onready var rhythm_clock: RhythmClock = $RhythmClock as RhythmClock
@onready var arena_center: Node2D = $ArenaCenter as Node2D
@onready var vitral_polygon: VitralPolygon = $ArenaCenter/VitralPolygon as VitralPolygon
@onready var debug_hud: CanvasLayer = $DebugHud as CanvasLayer
@onready var status_label: Label = $DebugHud/MarginContainer/StatusLabel as Label
@onready var web_bridge: WebBridge = $WebBridge as WebBridge

var _current_accent_color: Color = COLOR_CALM
var _beats_received_count: int = 0
var _chart_loaded_via_bridge: bool = false
var _last_chart_error: String = ""
var _standby_time_sec: float = 0.0


func _ready() -> void:
	# Mantem PLAYBACK_TYPE_DEFAULT (Sample na Web Single-Thread para audio limpo sem engasgos; Stream no Desktop).
	metronome_player.playback_type = AudioServer.PLAYBACK_TYPE_DEFAULT
	if metronome_player.stream == null:
		metronome_player.stream = MetronomeAudio.build_stream()

	rhythm_clock.bind_audio_player(metronome_player)
	if rhythm_clock.chart == null:
		rhythm_clock.set_chart(EncounterChart.create_metronome_default(120.0, 16.0, 4))

	if not rhythm_clock.beat_triggered.is_connected(_on_beat_triggered):
		rhythm_clock.beat_triggered.connect(_on_beat_triggered)
	if not rhythm_clock.section_changed.is_connected(_on_section_changed):
		rhythm_clock.section_changed.connect(_on_section_changed)

	_current_accent_color = _color_for_section(rhythm_clock.current_section_type)
	if web_bridge != null:
		web_bridge.bind_arena(self)

	var is_web: bool = OS.has_feature("web")
	if is_web and debug_hud != null:
		debug_hud.visible = false

	_sync_visuals()

	# Em navegadores, respeita a politica de Autoplay e aguarda gesto do usuario no Web Shell.
	if auto_start_audio and not is_web:
		start_playback()

	if web_bridge != null:
		web_bridge.call_deferred("notify_ready")


func _exit_tree() -> void:
	if metronome_player != null and metronome_player.playing:
		metronome_player.stop()


func _process(delta: float) -> void:
	if not metronome_player.playing and not rhythm_clock.manual_clock_enabled:
		_standby_time_sec += maxf(delta, 0.0)
	_sync_visuals()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and not key_event.echo and key_event.keycode == KEY_SPACE:
			toggle_playback()


func start_playback() -> void:
	rhythm_clock.manual_clock_enabled = false
	rhythm_clock.reset_clock()
	_beats_received_count = 0
	_current_accent_color = _color_for_section(rhythm_clock.current_section_type)
	if metronome_player.stream != null:
		metronome_player.play(0.0)
		rhythm_clock.notify_playback_started()
	_sync_visuals()
	if web_bridge != null:
		web_bridge.push_telemetry()


func stop_playback() -> void:
	rhythm_clock.notify_playback_stopped()
	metronome_player.stop()
	_sync_visuals()
	if web_bridge != null:
		web_bridge.push_telemetry()


func toggle_playback() -> void:
	if metronome_player.playing:
		stop_playback()
	else:
		start_playback()


func load_encounter_chart_json(json_text: String) -> bool:
	var parsed: EncounterChart = EncounterChart.from_json_string(json_text)
	if not parsed.is_valid():
		_last_chart_error = parsed.parse_error
		push_warning("SpikeArena rejeitou EncounterChart JSON: %s" % parsed.parse_error)
		return false
	_last_chart_error = ""
	rhythm_clock.set_chart(parsed)
	_beats_received_count = 0
	_current_accent_color = _color_for_section(rhythm_clock.current_section_type)
	_sync_visuals()
	return true


func load_chart_from_bridge(json_text: String, auto_start: bool = true) -> Dictionary:
	var loaded: bool = load_encounter_chart_json(json_text)
	if not loaded:
		return {
			"ok": false,
			"action": "loadChartAndStart" if auto_start else "loadChart",
			"error": _last_chart_error,
		}

	_chart_loaded_via_bridge = true
	if auto_start:
		start_playback()

	var chart_ref: EncounterChart = rhythm_clock.chart
	return {
		"ok": true,
		"action": "loadChartAndStart" if auto_start else "loadChart",
		"title": chart_ref.track_title if chart_ref != null else "",
		"artist": chart_ref.track_artist if chart_ref != null else "",
		"bpm": chart_ref.bpm if chart_ref != null else 0.0,
		"beats_count": chart_ref.beats.size() if chart_ref != null else 0,
		"sections_count": chart_ref.sections.size() if chart_ref != null else 0,
		"events_count": chart_ref.events.size() if chart_ref != null else 0,
		"playing": metronome_player.playing,
		"telemetry": get_telemetry_snapshot(),
	}


func get_telemetry_json() -> String:
	return JSON.stringify(get_telemetry_snapshot())


func step_manual_clock(raw_song_time_sec: float, delta: float) -> void:
	rhythm_clock.manual_clock_enabled = true
	rhythm_clock.update_clock(raw_song_time_sec, delta)
	_sync_visuals()


func get_beats_received_count() -> int:
	return _beats_received_count


func get_telemetry_snapshot() -> Dictionary:
	var bpm_value: float = rhythm_clock.chart.bpm if rhythm_clock.chart != null else 0.0
	var title_value: String = rhythm_clock.chart.track_title if rhythm_clock.chart != null else ""
	var beats_total: int = rhythm_clock.chart.beats.size() if rhythm_clock.chart != null else 0
	var sections_total: int = rhythm_clock.chart.sections.size() if rhythm_clock.chart != null else 0
	return {
		"track_title": title_value,
		"bpm": bpm_value,
		"song_time_sec": rhythm_clock.song_time_sec,
		"bar": rhythm_clock.current_bar,
		"beat_in_bar": rhythm_clock.current_beat_in_bar,
		"beat_index": rhythm_clock.current_beat_index,
		"section": rhythm_clock.current_section_type,
		"pulse": rhythm_clock.pulse_value,
		"loop_count": rhythm_clock.loop_count,
		"playing": metronome_player.playing,
		"beats_received": _beats_received_count,
		"beats_total": beats_total,
		"sections_total": sections_total,
		"chart_loaded_via_bridge": _chart_loaded_via_bridge,
	}


func _on_beat_triggered(
	_beat_index: int,
	_bar: int,
	_beat_in_bar: int,
	_strength: float,
	_energy: Dictionary
) -> void:
	_beats_received_count += 1
	if web_bridge != null:
		web_bridge.push_telemetry()


func _on_section_changed(section_type: String, _intensity: float) -> void:
	_current_accent_color = _color_for_section(section_type)
	if web_bridge != null:
		web_bridge.push_telemetry()


func _sync_visuals() -> void:
	var energy: Dictionary = rhythm_clock.current_energy
	var bass: float = float(energy.get("bass", 0.4))
	var mid: float = float(energy.get("mid", 0.3))
	var high: float = float(energy.get("high", 0.25))

	var active_pulse: float = rhythm_clock.pulse_value
	var active_time: float = rhythm_clock.song_time_sec
	if not metronome_player.playing and not rhythm_clock.manual_clock_enabled:
		# Respiracao ambiente suave em standby (antes do clique em PLAY DEMO na Web).
		active_pulse = 0.08 + 0.05 * (0.5 + 0.5 * sin(_standby_time_sec * 1.8))
		active_time = _standby_time_sec

	vitral_polygon.apply_beat_state(
		active_pulse,
		rhythm_clock.beat_phase,
		bass,
		mid,
		high,
		_current_accent_color,
		active_time
	)

	var bpm_display: float = rhythm_clock.chart.bpm if rhythm_clock.chart != null else 120.0
	var title_display: String = rhythm_clock.chart.track_title if rhythm_clock.chart != null else "Metronome"
	var state_text: String = "PLAYING" if metronome_player.playing else ("MANUAL" if rhythm_clock.manual_clock_enabled else "PAUSED")
	status_label.text = (
		"RESONANTIA // SPIKE ARENA (%s)\n"
		+ "BPM: %.1f | BAR %d.%d | SECTION: %s\n"
		+ "CLOCK: %.3fs | PULSE: %.2f | STATUS: %s  [SPACE: PLAY/PAUSE]"
	) % [
		title_display,
		bpm_display,
		rhythm_clock.current_bar,
		rhythm_clock.current_beat_in_bar,
		rhythm_clock.current_section_type,
		rhythm_clock.song_time_sec,
		rhythm_clock.pulse_value,
		state_text,
	]
	queue_redraw()


func _draw() -> void:
	# Silhuetas procedurais de catedral gotica e anel luminoso da arena circular ao fundo
	var center: Vector2 = arena_center.position if arena_center != null else Vector2(640.0, 360.0)
	var pulse: float = vitral_polygon.get_current_pulse() if vitral_polygon != null else 0.0

	var outer_aura: Color = Color(
		_current_accent_color.r,
		_current_accent_color.g,
		_current_accent_color.b,
		0.05 + 0.11 * pulse
	)
	var inner_aura: Color = Color(
		_current_accent_color.r,
		_current_accent_color.g,
		_current_accent_color.b,
		0.09 + 0.16 * pulse
	)
	draw_circle(center, 302.0 + 22.0 * pulse, outer_aura)
	draw_circle(center, 260.0 + 14.0 * pulse, inner_aura)
	draw_arc(center, 272.0, 0.0, TAU, 72, COLOR_LEAD, 9.0, true)
	draw_arc(center, 278.0, 0.0, TAU, 72, COLOR_BRASS, 1.5, true)

	# Arcos goticos laterais e pilares simetricos (fiel ao concept visual RESONANTIA)
	_draw_gothic_side_arch(true)
	_draw_gothic_side_arch(false)


func _draw_gothic_side_arch(is_left: bool) -> void:
	var pillar_x: float = 112.0 if is_left else 1168.0
	var edge_x: float = 0.0 if is_left else 1280.0
	var dir: float = 1.0 if is_left else -1.0

	# Recuo lateral sombrio de janela ogival
	var alcove_left: float = minf(edge_x, pillar_x)
	var alcove_width: float = absf(pillar_x - edge_x)
	draw_rect(Rect2(alcove_left, 0.0, alcove_width, 720.0), COLOR_LEAD_DARK, true)

	# Gradeado vertical gotico sutil dentro do arco lateral
	for idx: int in range(1, 4):
		var bar_x: float = lerpf(edge_x, pillar_x, float(idx) / 4.0)
		draw_line(Vector2(bar_x, 120.0), Vector2(bar_x, 720.0), COLOR_LEAD, 3.0)
		draw_line(Vector2(bar_x, 120.0), Vector2(bar_x, 720.0), COLOR_BRASS_SUBTLE, 1.0)

	# Arco ogival superior conectando o pilar ao topo da arena
	var arch_points: PackedVector2Array = PackedVector2Array()
	var steps: int = 16
	for i: int in range(steps + 1):
		var t: float = float(i) / float(steps)
		var x: float = pillar_x + dir * (t * 145.0)
		var y: float = 210.0 * pow(1.0 - t, 1.85)
		arch_points.append(Vector2(x, y))
	draw_polyline(arch_points, COLOR_LEAD, 14.0, true)
	draw_polyline(arch_points, COLOR_BRASS, 1.4, true)

	# Pilar principal com capitel e pedestal
	var pillar_rect: Rect2 = Rect2(pillar_x - 24.0, 0.0, 48.0, 720.0)
	draw_rect(pillar_rect, COLOR_LEAD, true)
	draw_rect(Rect2(pillar_x - 32.0, 175.0, 64.0, 18.0), COLOR_LEAD, true)
	draw_rect(Rect2(pillar_x - 34.0, 668.0, 68.0, 52.0), COLOR_LEAD, true)
	draw_line(Vector2(pillar_x - 24.0, 0.0), Vector2(pillar_x - 24.0, 720.0), COLOR_BRASS, 1.1)
	draw_line(Vector2(pillar_x + 24.0, 0.0), Vector2(pillar_x + 24.0, 720.0), COLOR_BRASS, 1.1)
	draw_line(Vector2(pillar_x, 193.0), Vector2(pillar_x, 668.0), COLOR_BRASS_SUBTLE, 1.0)
	draw_rect(Rect2(pillar_x - 32.0, 175.0, 64.0, 18.0), COLOR_BRASS, false, 1.1)
	draw_rect(Rect2(pillar_x - 34.0, 668.0, 68.0, 52.0), COLOR_BRASS, false, 1.1)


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
