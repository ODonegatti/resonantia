class_name SpikeArena
extends Node2D

## Cena Spike da Sprint 1: reproduz metronomo 120 BPM sincronizado ao RhythmClock
## e pulsa um poligono procedural de vitral gotico na batida.

const COLOR_CALM: Color = Color(0.659, 0.333, 0.969, 1.0)      # #A855F7 Ametista
const COLOR_BUILDUP: Color = Color(0.063, 0.725, 0.506, 1.0)   # #10B981 Esmeralda
const COLOR_DROP: Color = Color(0.957, 0.247, 0.369, 1.0)      # #F43F5E Rubi
const COLOR_COOLDOWN: Color = Color(0.0, 0.898, 1.0, 1.0)      # #00E5FF Ciano
const COLOR_LEAD: Color = Color(0.071, 0.071, 0.102, 0.95)     # #12121A Chumbo
const COLOR_BRASS: Color = Color(0.851, 0.643, 0.255, 0.35)    # #D9A441 Latao

@export var auto_start_audio: bool = true

@onready var metronome_player: AudioStreamPlayer = $MetronomePlayer as AudioStreamPlayer
@onready var rhythm_clock: RhythmClock = $RhythmClock as RhythmClock
@onready var arena_center: Node2D = $ArenaCenter as Node2D
@onready var vitral_polygon: VitralPolygon = $ArenaCenter/VitralPolygon as VitralPolygon
@onready var status_label: Label = $DebugHud/MarginContainer/StatusLabel as Label

var _current_accent_color: Color = COLOR_CALM
var _beats_received_count: int = 0


func _ready() -> void:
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
	_sync_visuals()

	if auto_start_audio:
		start_playback()


func _exit_tree() -> void:
	if metronome_player != null and metronome_player.playing:
		metronome_player.stop()


func _process(_delta: float) -> void:
	_sync_visuals()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_event: InputEventKey = event as InputEventKey
		if key_event.pressed and not key_event.echo and key_event.keycode == KEY_SPACE:
			toggle_playback()


func start_playback() -> void:
	rhythm_clock.reset_clock()
	_beats_received_count = 0
	if metronome_player.stream != null:
		metronome_player.play(0.0)
	_sync_visuals()


func stop_playback() -> void:
	metronome_player.stop()
	_sync_visuals()


func toggle_playback() -> void:
	if metronome_player.playing:
		stop_playback()
	else:
		start_playback()


func load_encounter_chart_json(json_text: String) -> bool:
	var parsed: EncounterChart = EncounterChart.from_json_string(json_text)
	if not parsed.is_valid():
		push_warning("SpikeArena rejeitou EncounterChart JSON: %s" % parsed.parse_error)
		return false
	rhythm_clock.set_chart(parsed)
	_beats_received_count = 0
	_current_accent_color = _color_for_section(rhythm_clock.current_section_type)
	_sync_visuals()
	return true


func step_manual_clock(raw_song_time_sec: float, delta: float) -> void:
	rhythm_clock.manual_clock_enabled = true
	rhythm_clock.update_clock(raw_song_time_sec, delta)
	_sync_visuals()


func get_beats_received_count() -> int:
	return _beats_received_count


func get_telemetry_snapshot() -> Dictionary:
	var bpm_value: float = rhythm_clock.chart.bpm if rhythm_clock.chart != null else 0.0
	var title_value: String = rhythm_clock.chart.track_title if rhythm_clock.chart != null else ""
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
	}


func _on_beat_triggered(
	_beat_index: int,
	_bar: int,
	_beat_in_bar: int,
	_strength: float,
	_energy: Dictionary
) -> void:
	_beats_received_count += 1


func _on_section_changed(section_type: String, _intensity: float) -> void:
	_current_accent_color = _color_for_section(section_type)


func _sync_visuals() -> void:
	var energy: Dictionary = rhythm_clock.current_energy
	var bass: float = float(energy.get("bass", 0.4))
	var mid: float = float(energy.get("mid", 0.3))
	var high: float = float(energy.get("high", 0.25))

	vitral_polygon.apply_beat_state(
		rhythm_clock.pulse_value,
		rhythm_clock.beat_phase,
		bass,
		mid,
		high,
		_current_accent_color,
		rhythm_clock.song_time_sec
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
	# Silhuetas sutis de arcos goticos e anel da arena circular ao fundo
	var center: Vector2 = arena_center.position if arena_center != null else Vector2(640.0, 360.0)
	var pulse: float = rhythm_clock.pulse_value if rhythm_clock != null else 0.0

	var aura_color: Color = Color(
		_current_accent_color.r,
		_current_accent_color.g,
		_current_accent_color.b,
		0.08 + 0.14 * pulse
	)
	draw_circle(center, 275.0 + 18.0 * pulse, aura_color)
	draw_arc(center, 285.0, 0.0, TAU, 72, COLOR_LEAD, 8.0, true)
	draw_arc(center, 290.0, 0.0, TAU, 72, COLOR_BRASS, 1.5, true)

	# Pilares goticos laterais procedurais
	for x_pos: float in [110.0, 1170.0]:
		var pillar_rect: Rect2 = Rect2(x_pos - 22.0, 0.0, 44.0, 720.0)
		draw_rect(pillar_rect, COLOR_LEAD, true)
		draw_line(Vector2(x_pos - 22.0, 0.0), Vector2(x_pos - 22.0, 720.0), COLOR_BRASS, 1.0)
		draw_line(Vector2(x_pos + 22.0, 0.0), Vector2(x_pos + 22.0, 720.0), COLOR_BRASS, 1.0)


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
