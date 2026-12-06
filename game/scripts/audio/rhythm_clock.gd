class_name RhythmClock
extends Node

## Relogio ritmico v2 sincronizado ao AudioStreamPlayer (Desktop/Headless) ou ao motor
## externo Web Audio API (Web Shell via WebBridge).
## Suporta calibracao em ms [-250, +250], pausa sem salto temporal, fim de faixa
## (track_finished) e busca da batida mais proxima com suporte a wrap-around de loop.

signal beat_triggered(beat_index: int, bar: int, beat_in_bar: int, strength: float, energy: Dictionary)
signal section_changed(section_type: String, intensity: float)
signal track_looped(loop_count: int)
signal track_finished()
signal paused_changed(is_paused: bool)
signal calibration_changed(offset_ms: float)

const LOOP_WRAP_THRESHOLD_SEC: float = 0.5
const MIN_CALIBRATION_OFFSET_MS: float = -250.0
const MAX_CALIBRATION_OFFSET_MS: float = 250.0
const MAX_EXTERNAL_INTERP_SEC: float = 0.08

@export var audio_player_path: NodePath
@export var calibration_offset_sec: float = 0.0
@export var pulse_decay_rate: float = 7.5
@export var manual_clock_enabled: bool = false
@export var loop_enabled: bool = true
@export var use_monotonic_web_clock: bool = true
@export var external_clock_enabled: bool = false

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
var is_paused: bool = false
var has_finished: bool = false

var _audio_player: AudioStreamPlayer = null
var _last_raw_audio_time: float = 0.0
var _last_unwrapped_raw: float = 0.0
var _last_cycle_index: int = 0
var _has_started_tracking: bool = false
var _section_initialized: bool = false
var _web_clock_active: bool = false
var _web_clock_start_usec: int = 0
var _pause_started_usec: int = 0
var _paused_accumulated_usec: int = 0
var _external_time_sec: float = 0.0
var _external_playing: bool = false
var _external_last_sync_usec: int = 0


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


func set_loop_enabled(enabled: bool) -> void:
	loop_enabled = enabled


func force_track_finished() -> void:
	if has_finished:
		return
	if chart != null and chart.is_valid() and chart.duration_sec > 0.0:
		if not loop_enabled:
			update_clock(chart.duration_sec, 0.0)
	_external_playing = false
	if not has_finished:
		has_finished = true
		track_finished.emit()


func set_calibration_offset_ms(offset_ms: float) -> float:
	var clamped_ms: float = clampf(offset_ms, MIN_CALIBRATION_OFFSET_MS, MAX_CALIBRATION_OFFSET_MS)
	calibration_offset_sec = clamped_ms / 1000.0
	calibration_changed.emit(clamped_ms)
	return clamped_ms


func get_calibration_offset_ms() -> float:
	return calibration_offset_sec * 1000.0


func set_external_clock_enabled(enabled: bool) -> void:
	external_clock_enabled = enabled
	if enabled:
		_web_clock_active = false
		_external_playing = false
		_external_time_sec = 0.0
		_external_last_sync_usec = Time.get_ticks_usec()


func sync_external_clock(raw_time_sec: float, playing: bool, duration_sec: float = -1.0) -> void:
	_external_time_sec = maxf(0.0, raw_time_sec)
	_external_playing = playing
	_external_last_sync_usec = Time.get_ticks_usec()
	if duration_sec > 0.0 and chart != null and chart.duration_sec <= 0.0:
		chart.duration_sec = duration_sec


func step_external_clock(raw_time_sec: float, delta: float, playing: bool = true) -> void:
	external_clock_enabled = true
	sync_external_clock(raw_time_sec, playing)
	if playing and not is_paused:
		update_clock(raw_time_sec, delta)


func is_external_playing() -> bool:
	return external_clock_enabled and _external_playing and not is_paused


func is_actively_playing() -> bool:
	if is_paused or has_finished:
		return false
	if external_clock_enabled:
		return _external_playing
	if manual_clock_enabled:
		return _has_started_tracking
	return _audio_player != null and _audio_player.playing


func set_paused(paused: bool) -> void:
	if is_paused == paused:
		return
	is_paused = paused
	if is_paused:
		_pause_started_usec = Time.get_ticks_usec()
		if _audio_player != null and not external_clock_enabled:
			_audio_player.stream_paused = true
	else:
		if _pause_started_usec > 0:
			_paused_accumulated_usec += maxi(0, Time.get_ticks_usec() - _pause_started_usec)
			_pause_started_usec = 0
		_external_last_sync_usec = Time.get_ticks_usec()
		if _audio_player != null and not external_clock_enabled:
			_audio_player.stream_paused = false
	paused_changed.emit(is_paused)


func reset_clock() -> void:
	song_time_sec = 0.0
	beat_phase = 0.0
	pulse_value = 0.0
	current_beat_index = -1
	current_bar = 1
	current_beat_in_bar = 1
	loop_count = 0
	is_paused = false
	has_finished = false
	_last_raw_audio_time = 0.0
	_last_unwrapped_raw = 0.0
	_last_cycle_index = 0
	_has_started_tracking = false
	_section_initialized = false
	_web_clock_active = false
	_web_clock_start_usec = 0
	_pause_started_usec = 0
	_paused_accumulated_usec = 0
	_external_time_sec = 0.0
	_external_playing = false
	_external_last_sync_usec = Time.get_ticks_usec()
	if _audio_player != null:
		_audio_player.stream_paused = false
	if chart != null:
		var initial_sec: Dictionary = chart.get_section_at(0.0)
		current_section_type = str(initial_sec.get("type", "CALM"))
		current_section_intensity = float(initial_sec.get("intensity", 0.35))
		var first_beat: Dictionary = chart.get_beat_at(0)
		if first_beat.has("energy") and first_beat["energy"] is Dictionary:
			current_energy = (first_beat["energy"] as Dictionary).duplicate()


func notify_playback_started() -> void:
	has_finished = false
	is_paused = false
	_pause_started_usec = 0
	_paused_accumulated_usec = 0
	_web_clock_start_usec = Time.get_ticks_usec()
	_web_clock_active = (not external_clock_enabled) and use_monotonic_web_clock and OS.has_feature("web")


func notify_playback_stopped() -> void:
	_web_clock_active = false
	_external_playing = false
	is_paused = false
	_pause_started_usec = 0


func is_web_monotonic_clock_active() -> bool:
	return _web_clock_active


func sample_raw_audio_time() -> float:
	if external_clock_enabled:
		if not _external_playing:
			return _last_raw_audio_time
		var since_sync_sec: float = float(maxi(0, Time.get_ticks_usec() - _external_last_sync_usec)) / 1000000.0
		return _external_time_sec + clampf(since_sync_sec, 0.0, MAX_EXTERNAL_INTERP_SEC)

	if _audio_player == null or not _audio_player.playing:
		return _last_raw_audio_time
	if _web_clock_active:
		# Na Web Single-Thread (Sample playback), evita o bug upstream do PositionWorklet (delay de 1s no reset)
		# usando o relogio monotonico de alta precisao ancorado no start do AudioBufferSourceNode.
		var active_usec: int = maxi(0, Time.get_ticks_usec() - _web_clock_start_usec - _paused_accumulated_usec)
		var elapsed_sec: float = float(active_usec) / 1000000.0
		var safe_latency: float = clampf(AudioServer.get_output_latency(), 0.0, 0.25)
		return elapsed_sec - safe_latency
	var raw_pos: float = _audio_player.get_playback_position()
	raw_pos += AudioServer.get_time_since_last_mix()
	raw_pos -= AudioServer.get_output_latency()
	return raw_pos


func _process(delta: float) -> void:
	if manual_clock_enabled or is_paused:
		return
	if external_clock_enabled:
		if not _external_playing:
			pulse_value = maxf(0.0, pulse_value * exp(-pulse_decay_rate * maxf(delta, 0.0)))
			return
		var ext_raw: float = sample_raw_audio_time()
		update_clock(ext_raw, delta)
		return

	if _audio_player == null or not _audio_player.playing:
		pulse_value = maxf(0.0, pulse_value * exp(-pulse_decay_rate * maxf(delta, 0.0)))
		return
	var sampled_raw_time: float = sample_raw_audio_time()
	update_clock(sampled_raw_time, delta)


func update_clock(raw_song_time_sec: float, delta: float) -> void:
	if chart == null or not chart.is_valid():
		return
	if is_paused or has_finished:
		return

	var safe_delta: float = maxf(delta, 0.0)
	pulse_value = maxf(0.0, pulse_value * exp(-pulse_decay_rate * safe_delta))

	# Pre-roll negativo inicial: aguarda o buffer de latencia de saida atingir t=0.0 nos alto-falantes
	# para evitar que a batida 0 dispare adiantada e estique o intervalo ate a batida 1.
	if not _has_started_tracking and (raw_song_time_sec + calibration_offset_sec) < 0.0:
		song_time_sec = 0.0
		beat_phase = 0.0
		return

	var wraps_loop: bool = _should_wrap_loop()
	var raw_clamped: float = maxf(0.0, raw_song_time_sec)
	if wraps_loop and _has_started_tracking and (raw_clamped + LOOP_WRAP_THRESHOLD_SEC) < _last_unwrapped_raw:
		# Wrap nativo (Desktop / Stream ou Web Audio API em loop): posicao voltou do fim para o inicio.
		loop_count += 1
		_last_cycle_index = 0
		current_beat_index = -1
		_last_unwrapped_raw = raw_clamped
		_last_raw_audio_time = raw_clamped
		track_looped.emit(loop_count)
	elif _has_started_tracking and raw_clamped < _last_unwrapped_raw:
		# Evita micro-jitter regressivo entre janelas de mixagem do AudioServer (inclusive na virada do loop).
		raw_clamped = _last_unwrapped_raw
	else:
		_last_unwrapped_raw = raw_clamped

	_has_started_tracking = true

	# Na Web Single-Thread (AudioWorklet SamplePlayback), get_playback_position() cresce monotonicamente
	# mesmo quando o AudioBufferSourceNode faz loop. Aplicamos fmod por ciclo de duracao do chart.
	var normalized_raw: float = raw_clamped
	if chart.duration_sec > 0.0 and wraps_loop:
		var cycle_index: int = int(floor(raw_clamped / chart.duration_sec))
		if cycle_index > 0:
			normalized_raw = fmod(raw_clamped, chart.duration_sec)
		if cycle_index > _last_cycle_index:
			loop_count += (cycle_index - _last_cycle_index)
			_last_cycle_index = cycle_index
			current_beat_index = -1
			_last_raw_audio_time = normalized_raw
			track_looped.emit(loop_count)
		else:
			_last_raw_audio_time = normalized_raw
	else:
		_last_raw_audio_time = normalized_raw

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

	if not wraps_loop and chart.duration_sec > 0.0 and normalized_raw >= chart.duration_sec and not has_finished:
		has_finished = true
		track_finished.emit()


func find_nearest_beat_info(query_song_time_sec: float = -1.0) -> Dictionary:
	if chart == null or not chart.is_valid() or chart.beats.is_empty():
		return {"valid": false}

	var t: float = song_time_sec if query_song_time_sec < 0.0 else query_song_time_sec
	var active_idx: int = chart.find_active_beat_index(t)
	var candidate_indices: Array[int] = []
	var candidate_times: Array[float] = []
	var candidate_cycle_offsets: Array[int] = []

	if active_idx >= 0:
		candidate_indices.append(active_idx)
		candidate_times.append(float(chart.beats[active_idx].get("time_sec", 0.0)))
		candidate_cycle_offsets.append(0)
	if active_idx + 1 < chart.beats.size():
		candidate_indices.append(active_idx + 1)
		candidate_times.append(float(chart.beats[active_idx + 1].get("time_sec", 0.0)))
		candidate_cycle_offsets.append(0)
	if active_idx < 0 and not chart.beats.is_empty():
		candidate_indices.append(0)
		candidate_times.append(float(chart.beats[0].get("time_sec", 0.0)))
		candidate_cycle_offsets.append(0)

	# Wrap-around em loop: evita penalizar o jogador nos ultimos ms antes da batida 0 do proximo ciclo
	# ou nos primeiros ms logo apos a ultima batida do ciclo anterior.
	if _should_wrap_loop() and chart.duration_sec > 0.0:
		var first_beat_time: float = float(chart.beats[0].get("time_sec", 0.0))
		candidate_indices.append(0)
		candidate_times.append(chart.duration_sec + first_beat_time)
		candidate_cycle_offsets.append(1)

		if loop_count > 0:
			var last_idx: int = chart.beats.size() - 1
			var last_beat_time: float = float(chart.beats[last_idx].get("time_sec", 0.0))
			candidate_indices.append(last_idx)
			candidate_times.append(last_beat_time - chart.duration_sec)
			candidate_cycle_offsets.append(-1)

	var best_pos: int = 0
	var best_abs_delta_sec: float = INF
	for i: int in range(candidate_indices.size()):
		var abs_diff: float = absf(t - candidate_times[i])
		if abs_diff < best_abs_delta_sec:
			best_abs_delta_sec = abs_diff
			best_pos = i

	var best_idx: int = candidate_indices[best_pos]
	var best_time: float = candidate_times[best_pos]
	var cycle_offset: int = candidate_cycle_offsets[best_pos]
	var delta_ms: float = (t - best_time) * 1000.0
	var beat_cycle: int = maxi(0, loop_count + cycle_offset)
	var beat_data: Dictionary = chart.get_beat_at(best_idx)

	return {
		"valid": true,
		"beat_index": best_idx,
		"beat_time_sec": best_time,
		"delta_ms": delta_ms,
		"abs_delta_ms": absf(delta_ms),
		"cycle_offset": cycle_offset,
		"beat_cycle": beat_cycle,
		"beat_key": "%d:%d" % [beat_cycle, best_idx],
		"bar": int(beat_data.get("bar", 1)),
		"beat_in_bar": int(beat_data.get("beat_in_bar", 1)),
	}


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


func _should_wrap_loop() -> bool:
	if not loop_enabled:
		return false
	if external_clock_enabled:
		return loop_enabled
	if _audio_player != null and _audio_player.stream != null:
		if _audio_player.stream is AudioStreamWAV:
			return (_audio_player.stream as AudioStreamWAV).loop_mode != AudioStreamWAV.LOOP_DISABLED
		if _audio_player.stream.has_method("has_loop"):
			return bool(_audio_player.stream.call("has_loop"))
	return loop_enabled
