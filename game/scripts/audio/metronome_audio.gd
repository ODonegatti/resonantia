class_name MetronomeAudio
extends RefCounted

## Sintetizador deterministico de audio de metronomo 120 BPM (16.0s, 22050 Hz, PCM 16-bit mono).
## Alinhado 1:1 ao contrato EncounterChart JSON v1 (spike-120bpm.chart.json: 32 batidas em 4/4).

const DEFAULT_BPM: float = 120.0
const DEFAULT_DURATION_SEC: float = 16.0
const DEFAULT_SAMPLE_RATE: int = 22050
const DEFAULT_BEATS_PER_BAR: int = 4
const DEFAULT_WAV_PATH: String = "res://assets/audio/metronome_120bpm.wav"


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

	for beat_index: int in range(beat_count):
		var beat_time_sec: float = float(beat_index) * beat_interval_sec
		var start_sample: int = int(round(beat_time_sec * float(sample_rate)))
		var beat_in_bar: int = (beat_index % beats_per_bar) + 1
		var is_downbeat: bool = beat_in_bar == 1
		var is_drop_window: bool = beat_time_sec >= 8.0 and beat_time_sec < 12.0

		if is_downbeat:
			_stamp_chime(mix_buffer, start_sample, sample_rate, 880.0, 1320.0, 0.35, 0.095, 34.0, 0.64)
			_stamp_bass_thump(mix_buffer, start_sample, sample_rate, 110.0, 55.0, 0.09, 26.0, 0.22)
		else:
			_stamp_chime(mix_buffer, start_sample, sample_rate, 587.33, 1174.66, 0.20, 0.065, 48.0, 0.44)

		if is_drop_window:
			_stamp_bass_thump(mix_buffer, start_sample, sample_rate, 128.0, 52.0, 0.14, 18.0, 0.30)

	var pcm_bytes: PackedByteArray = PackedByteArray()
	pcm_bytes.resize(total_samples * 2)
	for sample_index: int in range(total_samples):
		var clamped: float = clampf(mix_buffer[sample_index], -0.98, 0.98)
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
