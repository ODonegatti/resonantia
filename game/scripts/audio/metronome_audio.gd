class_name MetronomeAudio
extends RefCounted

## Sintetizador deterministico de audio de metronomo 120 BPM (16.0s, 22050 Hz, PCM 16-bit mono).
## Alinhado 1:1 ao contrato EncounterChart JSON v1 (spike-120bpm.chart.json: 32 batidas em 4/4).
## Sprint 5: loudness uniforme entre batidas (distincao timbral sem oscilacao brusca de volume)
## e exportacao PCM 16-bit pura (sem compressao QOA).

const DEFAULT_BPM: float = 120.0
const DEFAULT_DURATION_SEC: float = 16.0
const DEFAULT_SAMPLE_RATE: int = 22050
const DEFAULT_BEATS_PER_BAR: int = 4
const DEFAULT_WAV_PATH: String = "res://assets/audio/metronome_120bpm.wav"
const WEB_DEMO_WAV_PATH: String = "res://../web/assets/demos/spike-120bpm.wav"
const TARGET_BEAT_PEAK: float = 0.78


static func build_stream(
	bpm: float = DEFAULT_BPM,
	duration_sec: float = DEFAULT_DURATION_SEC,
	sample_rate: int = DEFAULT_SAMPLE_RATE,
	beats_per_bar: int = DEFAULT_BEATS_PER_BAR
) -> AudioStreamWAV:
	assert(bpm > 0.0, "BPM deve ser positivo.")
	assert(duration_sec > 0.0, "Duracao deve ser positiva.")
	assert(sample_rate >= 8000, "Sample rate minimo e 8000 Hz.")
	assert(beats_per_bar >= 1, "Beats por compasso deve ser >= 1.")

	var total_samples: int = int(round(duration_sec * float(sample_rate)))
	var mix_buffer: PackedFloat32Array = PackedFloat32Array()
	mix_buffer.resize(total_samples)

	var beat_interval_sec: float = 60.0 / bpm
	var beat_count: int = int(floor(duration_sec / beat_interval_sec))
	var beat_window_samples: int = maxi(1, int(round(minf(beat_interval_sec, 0.25) * float(sample_rate))))

	for beat_index: int in range(beat_count):
		var beat_time_sec: float = float(beat_index) * beat_interval_sec
		var start_sample: int = int(round(beat_time_sec * float(sample_rate)))
		var beat_in_bar: int = (beat_index % beats_per_bar) + 1
		var is_downbeat: bool = beat_in_bar == 1
		var is_drop_window: bool = beat_time_sec >= 8.0 and beat_time_sec < 12.0

		var local_buf: PackedFloat32Array = PackedFloat32Array()
		local_buf.resize(beat_window_samples)

		if is_downbeat:
			# Downbeat: timbre de sino gotico A5 + sub-grave controlado
			_stamp_chime(local_buf, 0, sample_rate, 880.0, 1320.0, 0.30, 0.11, 30.0, 0.62)
			_stamp_bass_thump(local_buf, 0, sample_rate, 118.0, 56.0, 0.11, 24.0, 0.34)
		else:
			# Contratempo: timbre cristalino D5 + leve corpo medio para manter mesma presenca perceptual
			_stamp_chime(local_buf, 0, sample_rate, 587.33, 1174.66, 0.24, 0.085, 38.0, 0.64)
			_stamp_bass_thump(local_buf, 0, sample_rate, 164.81, 88.0, 0.075, 34.0, 0.24)

		if is_drop_window:
			# No DROP, enriquece o espectro (sub-harmonico + brilho) antes da normalizacao por batida
			# para destacar a secao sem causar salto brusco de volume.
			_stamp_bass_thump(local_buf, 0, sample_rate, 128.0, 52.0, 0.13, 20.0, 0.28)
			_stamp_chime(local_buf, 0, sample_rate, 1760.0, 2637.02, 0.15, 0.05, 58.0, 0.16)

		# Normaliza o pico da batida para loudness uniforme em toda a faixa (adendo Sprint 1)
		var local_peak: float = 0.0
		for j: int in range(beat_window_samples):
			local_peak = maxf(local_peak, absf(local_buf[j]))

		var beat_target: float = TARGET_BEAT_PEAK if is_downbeat else (TARGET_BEAT_PEAK * 0.94)
		var norm_gain: float = (beat_target / local_peak) if local_peak > 0.0001 else 1.0

		for j: int in range(beat_window_samples):
			var target_index: int = start_sample + j
			if target_index >= total_samples:
				break
			mix_buffer[target_index] += local_buf[j] * norm_gain

	# Normalizacao global de seguranca (soft ceiling) para evitar qualquer clipping
	var global_peak: float = 0.0
	for s_idx: int in range(total_samples):
		global_peak = maxf(global_peak, absf(mix_buffer[s_idx]))
	var global_scale: float = (0.88 / global_peak) if global_peak > 0.88 else 1.0

	var pcm_bytes: PackedByteArray = PackedByteArray()
	pcm_bytes.resize(total_samples * 2)
	for sample_index: int in range(total_samples):
		var clamped: float = clampf(mix_buffer[sample_index] * global_scale, -0.96, 0.96)
		var pcm_value: int = int(round(clamped * 32767.0))
		pcm_bytes.encode_s16(sample_index * 2, pcm_value)

	var stream: AudioStreamWAV = AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.stereo = false
	stream.data = pcm_bytes
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = total_samples
	return stream


static func save_default_wav(target_path: String = DEFAULT_WAV_PATH) -> Error:
	var stream: AudioStreamWAV = build_stream()
	return stream.save_to_wav(target_path)


static func save_web_demo_wav(target_path: String = WEB_DEMO_WAV_PATH) -> Error:
	var stream: AudioStreamWAV = build_stream()
	var abs_path: String = ProjectSettings.globalize_path(target_path)
	return stream.save_to_wav(abs_path)


static func compute_beat_peaks(
	stream: AudioStreamWAV,
	bpm: float = DEFAULT_BPM
) -> PackedFloat32Array:
	var peaks: PackedFloat32Array = PackedFloat32Array()
	if stream == null or stream.format != AudioStreamWAV.FORMAT_16_BITS or stream.data.is_empty():
		return peaks

	var sample_rate: int = maxi(1, stream.mix_rate)
	var bytes_per_sample: int = 4 if stream.stereo else 2
	var total_samples: int = int(stream.data.size() / bytes_per_sample)
	var duration_sec: float = float(total_samples) / float(sample_rate)
	var beat_interval_sec: float = 60.0 / maxf(bpm, 1.0)
	var beat_count: int = int(floor(duration_sec / beat_interval_sec))
	var window_samples: int = maxi(1, int(round(0.15 * float(sample_rate))))

	for i: int in range(beat_count):
		var start_sample: int = int(round(float(i) * beat_interval_sec * float(sample_rate)))
		var peak: float = 0.0
		for offset: int in range(window_samples):
			var s_idx: int = start_sample + offset
			if s_idx >= total_samples:
				break
			var pcm_val: int = stream.data.decode_s16(s_idx * bytes_per_sample)
			peak = maxf(peak, absf(float(pcm_val)) / 32767.0)
		peaks.append(peak)
	return peaks


static func _stamp_chime(
	buffer: PackedFloat32Array,
	start_sample: int,
	sample_rate: int,
	freq_hz: float,
	harmonic_hz: float,
	harmonic_gain: float,
	length_sec: float,
	decay_rate: float,
	amplitude: float
) -> void:
	var total_samples: int = buffer.size()
	var click_samples: int = int(round(length_sec * float(sample_rate)))
	for offset: int in range(click_samples):
		var target_index: int = start_sample + offset
		if target_index >= total_samples:
			break
		var t: float = float(offset) / float(sample_rate)
		var attack: float = minf(1.0, t / 0.002)
		var envelope: float = attack * exp(-t * decay_rate)
		var wave: float = sin(TAU * freq_hz * t) + harmonic_gain * sin(TAU * harmonic_hz * t)
		buffer[target_index] += wave * envelope * amplitude


static func _stamp_bass_thump(
	buffer: PackedFloat32Array,
	start_sample: int,
	sample_rate: int,
	start_freq_hz: float,
	end_freq_hz: float,
	length_sec: float,
	decay_rate: float,
	amplitude: float
) -> void:
	var total_samples: int = buffer.size()
	var thump_samples: int = int(round(length_sec * float(sample_rate)))
	var phase: float = 0.0
	for offset: int in range(thump_samples):
		var target_index: int = start_sample + offset
		if target_index >= total_samples:
			break
		var t: float = float(offset) / float(sample_rate)
		var progress: float = clampf(t / length_sec, 0.0, 1.0)
		var instant_freq: float = lerpf(start_freq_hz, end_freq_hz, progress)
		phase += TAU * instant_freq / float(sample_rate)
		var attack: float = minf(1.0, t / 0.003)
		var envelope: float = attack * exp(-t * decay_rate)
		buffer[target_index] += sin(phase) * envelope * amplitude
