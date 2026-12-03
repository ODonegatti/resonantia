class_name RhythmClock
extends Node

## Relogio ritmico sincronizado ao AudioStreamPlayer com compensacao de latencia do AudioServer.
## Suporta avanco deterministico (manual_clock_enabled) para testes headless.

signal beat_triggered(beat_index: int, bar: int, beat_in_bar: int, strength: float, energy: Dictionary)
signal section_changed(section_type: String, intensity: float)
signal track_looped(loop_count: int)

const LOOP_WRAP_THRESHOLD_SEC: float = 0.5

@export var audio_player_path: NodePath
@export var calibration_offset_sec: float = 0.0
@export var pulse_decay_rate: float = 7.5
@export var manual_clock_enabled: bool = false

var chart: EncounterChart = null
var song_time_sec: float = 0.0
var beat_phase: float = 0.0
var pulse_value: float = 0.0
var current_beat_index: int = -1
var current_bar: int = 1
var current_beat_in_bar: int = 1
var current_section_type: String = "CALM"
var current_section_intensity: float = 0.35
var current_energy: Dictionary = {"bass": 0.4, "mid": 0.3, "high": 0.25}
var loop_count: int = 0

var _audio_player: AudioStreamPlayer = null
var _last_raw_audio_time: float = 0.0
var _has_started_tracking: bool = false
var _section_initialized: bool = false


func _ready() -> void:
	if not audio_player_path.is_empty():
		var candidate: Node = get_node_or_null(audio_player_path)
		if candidate is AudioStreamPlayer:
			_audio_player = candidate as AudioStreamPlayer
	if chart == null:
		set_chart(EncounterChart.create_metronome_default())


func bind_audio_player(player: AudioStreamPlayer) -> void:
	_audio_player = player


func set_chart(new_chart: EncounterChart) -> void:
	if new_chart == null or not new_chart.is_valid():
		push_warning("RhythmClock ignorou EncounterChart invalido.")
		return
	chart = new_chart
	reset_clock()


func reset_clock() -> void:
	song_time_sec = 0.0
	beat_phase = 0.0
	pulse_value = 0.0
	current_beat_index = -1
	current_bar = 1
	current_beat_in_bar = 1
	loop_count = 0
	_last_raw_audio_time = 0.0
	_has_started_tracking = false
	_section_initialized = false
	if chart != null:
		var initial_sec: Dictionary = chart.get_section_at(0.0)
		current_section_type = str(initial_sec.get("type", "CALM"))
		current_section_intensity = float(initial_sec.get("intensity", 0.35))
		var first_beat: Dictionary = chart.get_beat_at(0)
		if first_beat.has("energy") and first_beat["energy"] is Dictionary:
			current_energy = (first_beat["energy"] as Dictionary).duplicate()


func sample_raw_audio_time() -> float:
	if _audio_player == null or not _audio_player.playing:
		return _last_raw_audio_time
	var raw_pos: float = _audio_player.get_playback_position()
	raw_pos += AudioServer.get_time_since_last_mix()
	raw_pos -= AudioServer.get_output_latency()
	return maxf(0.0, raw_pos)


func _process(delta: float) -> void:
	if manual_clock_enabled:
		return
	if _audio_player == null or not _audio_player.playing:
		pulse_value = maxf(0.0, pulse_value * exp(-pulse_decay_rate * maxf(delta, 0.0)))
		return
	var sampled_raw_time: float = sample_raw_audio_time()
	update_clock(sampled_raw_time, delta)


func update_clock(raw_song_time_sec: float, delta: float) -> void:
	if chart == null or not chart.is_valid():
		return

	var safe_delta: float = maxf(delta, 0.0)
	pulse_value = maxf(0.0, pulse_value * exp(-pulse_decay_rate * safe_delta))

	var normalized_raw: float = maxf(0.0, raw_song_time_sec)
	if _has_started_tracking and (normalized_raw + LOOP_WRAP_THRESHOLD_SEC) < _last_raw_audio_time:
		loop_count += 1
		current_beat_index = -1
		_last_raw_audio_time = normalized_raw
		track_looped.emit(loop_count)
	elif _has_started_tracking and normalized_raw < _last_raw_audio_time:
		# Evita micro-jitter regressivo entre janelas de mixagem do AudioServer.
		normalized_raw = _last_raw_audio_time
	else:
		_last_raw_audio_time = normalized_raw

	_has_started_tracking = true

	var effective_time: float = maxf(0.0, normalized_raw + calibration_offset_sec)
	if chart.duration_sec > 0.0:
		effective_time = minf(effective_time, chart.duration_sec)
	song_time_sec = effective_time

	var target_beat_index: int = chart.find_active_beat_index(song_time_sec)
	if target_beat_index > current_beat_index:
		for idx: int in range(current_beat_index + 1, target_beat_index + 1):
			_trigger_beat(idx)

	_update_beat_phase()
	_update_section()


func _trigger_beat(beat_index: int) -> void:
	var beat: Dictionary = chart.get_beat_at(beat_index)
	if beat.is_empty():
		return

	current_beat_index = beat_index
	current_bar = int(beat.get("bar", 1))
	current_beat_in_bar = int(beat.get("beat_in_bar", 1))
	var strength: float = clampf(float(beat.get("strength", 0.7)), 0.0, 1.0)
	var energy_raw: Variant = beat.get("energy", {})
	if energy_raw is Dictionary:
		current_energy = (energy_raw as Dictionary).duplicate()

	var target_pulse: float = clampf(0.45 + 0.55 * strength, 0.0, 1.0)
	pulse_value = maxf(pulse_value, target_pulse)

	beat_triggered.emit(current_beat_index, current_bar, current_beat_in_bar, strength, current_energy)


func _update_beat_phase() -> void:
	var fallback_interval: float = chart.get_beat_interval_sec()
	if current_beat_index < 0:
		beat_phase = 0.0
		return

	var current_beat: Dictionary = chart.get_beat_at(current_beat_index)
	var current_time: float = float(current_beat.get("time_sec", 0.0))
	var next_time: float = current_time + fallback_interval
	if current_beat_index + 1 < chart.beats.size():
		var next_beat: Dictionary = chart.get_beat_at(current_beat_index + 1)
		next_time = float(next_beat.get("time_sec", next_time))

	var span: float = maxf(next_time - current_time, 0.001)
	beat_phase = clampf((song_time_sec - current_time) / span, 0.0, 1.0)


func _update_section() -> void:
	var sec: Dictionary = chart.get_section_at(song_time_sec)
	var next_type: String = str(sec.get("type", "CALM"))
	var next_intensity: float = clampf(float(sec.get("intensity", 0.35)), 0.0, 1.0)

	if not _section_initialized or next_type != current_section_type:
		_section_initialized = true
		current_section_type = next_type
		current_section_intensity = next_intensity
		section_changed.emit(current_section_type, current_section_intensity)
	else:
		current_section_intensity = next_intensity
