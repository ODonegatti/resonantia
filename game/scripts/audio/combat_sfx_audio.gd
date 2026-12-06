class_name CombatSfxAudio
extends Node

## Sintetizador procedural de SFX curtos em PCM 16-bit (22050 Hz mono) para o Cavaleiro Prismatico.
## Nao depende de arquivos externos (mantem .pck leve) e usa PLAYBACK_TYPE_DEFAULT para
## compatibilidade 100% com Godot 4 Web Single-Thread.

const SAMPLE_RATE: int = 22050
const POOL_SIZE: int = 4
const SFX_VOLUME_DB: float = -7.5

var _players: Array[AudioStreamPlayer] = []
var _next_player_idx: int = 0
var _streams: Dictionary = {}


func _ready() -> void:
	_build_streams()
	_ensure_player_pool()


func _exit_tree() -> void:
	for p: AudioStreamPlayer in _players:
		if is_instance_valid(p):
			p.stop()
			p.stream = null
	_streams.clear()


func play_attack(grade: String) -> void:
	match grade:
		RhythmJudge.GRADE_PERFECT:
			_play_key("attack_perfect", 0.0)
		RhythmJudge.GRADE_GREAT:
			_play_key("attack_great", -1.5)
		_:
			_play_key("attack_offbeat", -3.0)


func play_dash(grade: String) -> void:
	match grade:
		RhythmJudge.GRADE_PERFECT:
			_play_key("dash_perfect", -1.0)
		RhythmJudge.GRADE_GREAT:
			_play_key("dash_great", -2.0)
		_:
			_play_key("dash_offbeat", -4.0)


func play_shield(grade: String) -> void:
	match grade:
		RhythmJudge.GRADE_PERFECT:
			_play_key("shield_perfect", -1.0)
		RhythmJudge.GRADE_GREAT:
			_play_key("shield_great", -2.5)
		_:
			_play_key("shield_offbeat", -4.5)


func play_parry_deflect(is_perfect: bool) -> void:
	_play_key("parry_perfect" if is_perfect else "parry_block", 0.5 if is_perfect else -1.5)


func play_crystal_hit(grade: String) -> void:
	_play_key("crystal_perfect" if grade == RhythmJudge.GRADE_PERFECT else "crystal_hit", -2.0)


func play_shatter() -> void:
	_play_key("glass_shatter", -0.5)


func play_enemy_spawn() -> void:
	_play_key("enemy_spawn", -3.0)


func play_player_hurt() -> void:
	_play_key("player_hurt", -1.0)


func play_arena_pulse() -> void:
	_play_key("arena_pulse", -2.5)


func play_boss_roar() -> void:
	_play_key("boss_roar", 0.5)


func play_heal_chime() -> void:
	_play_key("heal_chime", -0.5)


func has_stream(key: String) -> bool:
	return _streams.has(key)


func _ensure_player_pool() -> void:
	if not _players.is_empty():
		return
	for i: int in range(POOL_SIZE):
		var p: AudioStreamPlayer = AudioStreamPlayer.new()
		p.name = "SfxPlayer_%d" % i
		p.playback_type = AudioServer.PLAYBACK_TYPE_DEFAULT
		p.volume_db = SFX_VOLUME_DB
		add_child(p)
		_players.append(p)


func _play_key(key: String, db_offset: float) -> void:
	if _players.is_empty() or not _streams.has(key):
		return
	var player: AudioStreamPlayer = _players[_next_player_idx]
	_next_player_idx = (_next_player_idx + 1) % _players.size()
	player.stream = _streams[key] as AudioStreamWAV
	player.volume_db = SFX_VOLUME_DB + db_offset
	if AudioServer.get_driver_name() == "Dummy":
		return
	player.play(0.0)


func _build_streams() -> void:
	if not _streams.is_empty():
		return
	_streams["attack_perfect"] = _synth_sweep(0.11, 620.0, 1480.0, 1046.5, 0.35, 32.0, 0.72)
	_streams["attack_great"] = _synth_sweep(0.09, 440.0, 920.0, 784.0, 0.22, 38.0, 0.58)
	_streams["attack_offbeat"] = _synth_sweep(0.07, 260.0, 140.0, 0.0, 0.18, 52.0, 0.42)
	_streams["dash_perfect"] = _synth_sweep(0.12, 320.0, 1180.0, 880.0, 0.45, 28.0, 0.62)
	_streams["dash_great"] = _synth_sweep(0.10, 280.0, 820.0, 587.33, 0.35, 34.0, 0.50)
	_streams["dash_offbeat"] = _synth_sweep(0.075, 220.0, 150.0, 0.0, 0.25, 48.0, 0.36)
	_streams["shield_perfect"] = _synth_chord(0.14, PackedFloat32Array([523.25, 783.99, 1318.51]), 22.0, 0.68)
	_streams["shield_great"] = _synth_chord(0.11, PackedFloat32Array([392.0, 587.33]), 28.0, 0.54)
	_streams["shield_offbeat"] = _synth_chord(0.06, PackedFloat32Array([210.0, 255.0]), 54.0, 0.38)
	_streams["parry_perfect"] = _synth_chord(0.22, PackedFloat32Array([1046.5, 1567.98, 2093.0]), 14.0, 0.80)
	_streams["parry_block"] = _synth_chord(0.10, PackedFloat32Array([293.66, 440.0]), 34.0, 0.58)
	_streams["crystal_perfect"] = _synth_chord(0.13, PackedFloat32Array([1174.66, 1760.0, 2349.32]), 24.0, 0.66)
	_streams["crystal_hit"] = _synth_chord(0.09, PackedFloat32Array([783.99, 1174.66]), 34.0, 0.52)
	_streams["glass_shatter"] = _synth_sweep(0.24, 2400.0, 420.0, 1864.66, 0.72, 13.0, 0.74)
	_streams["enemy_spawn"] = _synth_chord(0.16, PackedFloat32Array([329.63, 493.88, 659.25]), 18.0, 0.46)
	_streams["player_hurt"] = _synth_sweep(0.18, 220.0, 68.0, 0.0, 0.48, 18.0, 0.76)
	_streams["arena_pulse"] = _synth_sweep(0.22, 150.0, 52.0, 293.66, 0.22, 12.0, 0.60)
	_streams["boss_roar"] = _synth_chord(0.36, PackedFloat32Array([146.83, 220.0, 293.66, 440.0, 587.33]), 7.5, 0.82)
	_streams["heal_chime"] = _synth_chord(0.28, PackedFloat32Array([523.25, 659.25, 783.99, 1046.5, 1318.51]), 9.5, 0.72)


static func _synth_sweep(
	duration_sec: float,
	start_hz: float,
	end_hz: float,
	chime_hz: float,
	noise_mix: float,
	decay_rate: float,
	gain: float
) -> AudioStreamWAV:
	var count: int = maxi(64, int(round(duration_sec * float(SAMPLE_RATE))))
	var pcm: PackedByteArray = PackedByteArray()
	pcm.resize(count * 2)
	var phase: float = 0.0
	var lcg: int = 1337
	for i: int in range(count):
		var t: float = float(i) / float(SAMPLE_RATE)
		var p: float = clampf(t / duration_sec, 0.0, 1.0)
		var freq: float = lerpf(start_hz, end_hz, p)
		phase += TAU * freq / float(SAMPLE_RATE)
		lcg = int((lcg * 1103515245 + 12345) & 0x7fffffff)
		var noise: float = (float(lcg) / 1073741824.0) - 1.0
		var attack: float = minf(1.0, t / 0.003)
		var env: float = attack * exp(-t * decay_rate)
		var sample_val: float = sin(phase) * (1.0 - noise_mix) + noise * noise_mix * 0.45
		if chime_hz > 0.0:
			sample_val += 0.42 * sin(TAU * chime_hz * t)
		var clamped: float = clampf(sample_val * env * gain, -0.95, 0.95)
		pcm.encode_s16(i * 2, int(round(clamped * 32767.0)))
	return _wrap_pcm(pcm)


static func _synth_chord(
	duration_sec: float,
	freqs: PackedFloat32Array,
	decay_rate: float,
	gain: float
) -> AudioStreamWAV:
	var count: int = maxi(64, int(round(duration_sec * float(SAMPLE_RATE))))
	var pcm: PackedByteArray = PackedByteArray()
	pcm.resize(count * 2)
	var inv_n: float = 1.0 / maxf(1.0, float(freqs.size()))
	for i: int in range(count):
		var t: float = float(i) / float(SAMPLE_RATE)
		var attack: float = minf(1.0, t / 0.002)
		var env: float = attack * exp(-t * decay_rate)
		var acc: float = 0.0
		for f: float in freqs:
			acc += sin(TAU * f * t)
		var clamped: float = clampf(acc * inv_n * env * gain, -0.95, 0.95)
		pcm.encode_s16(i * 2, int(round(clamped * 32767.0)))
	return _wrap_pcm(pcm)


static func _wrap_pcm(pcm: PackedByteArray) -> AudioStreamWAV:
	var wav: AudioStreamWAV = AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = SAMPLE_RATE
	wav.stereo = false
	wav.data = pcm
	wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
	return wav
