class_name TestCard01AudioClockInput
extends RefCounted

## Suite headless do Card #1 (Sprint 5):
## - Loudness uniforme de MetronomeAudio + PCM puro sem QOA + espelho web/assets/demos/spike-120bpm.wav
## - RhythmClock v2: relogio externo, calibracao em ms [-250, +250], pausa, track_finished, wrap-around de batida
## - InputBindings: mapeamento unificado Teclado + Mouse + Controle PS5 DualSense


static func run(_tree: SceneTree, h: TestHarness) -> void:
	h.run_test("card01_metronome_uniform_loudness_pcm_and_web_mirror", func() -> void:
		_test_metronome_loudness_and_pcm(h)
	)
	h.run_test("card01_rhythm_clock_v2_external_pause_finish_and_calibration", func() -> void:
		_test_rhythm_clock_v2(h)
	)
	h.run_test("card01_rhythm_clock_nearest_beat_and_loop_wrap", func() -> void:
		_test_nearest_beat_wrap(h)
	)
	h.run_test("card01_input_bindings_keyboard_mouse_and_ps5_dualsense", func() -> void:
		_test_input_bindings(h)
	)


static func _test_metronome_loudness_and_pcm(h: TestHarness) -> void:
	var stream: AudioStreamWAV = MetronomeAudio.build_stream()
	h.expect(stream != null, "MetronomeAudio.build_stream() deve retornar AudioStreamWAV")
	h.expect(stream.format == AudioStreamWAV.FORMAT_16_BITS, "Formato deve ser PCM 16-bit")

	var peaks: PackedFloat32Array = MetronomeAudio.compute_beat_peaks(stream, 120.0)
	h.expect(peaks.size() == 32, "Esperados 32 picos de batida, obtidos %d" % peaks.size())
	var min_peak: float = 1.0
	var max_peak: float = 0.0
	for p: float in peaks:
		min_peak = minf(min_peak, p)
		max_peak = maxf(max_peak, p)
	h.expect(min_peak >= 0.65, "Pico minimo muito baixo (%.3f) — possivel oscilacao de volume" % min_peak)
	h.expect(max_peak <= 0.90, "Pico maximo acima do teto seguro (%.3f)" % max_peak)
	h.expect((max_peak - min_peak) <= 0.12, "Variacao de loudness entre batidas deve ser <= 0.12 (obtido %.3f)" % (max_peak - min_peak))

	# Confirma configuracao de importacao sem QOA (compress/mode=0)
	var import_path: String = ProjectSettings.globalize_path("res://assets/audio/metronome_120bpm.wav.import")
	h.expect(FileAccess.file_exists(import_path), ".import de metronome_120bpm.wav ausente")
	if FileAccess.file_exists(import_path):
		var import_txt: String = FileAccess.get_file_as_string(import_path)
		h.expect(import_txt.contains("compress/mode=0"), "metronome_120bpm.wav.import deve usar compress/mode=0 (PCM sem QOA)")

	# Confirma presenca do espelho WAV para Web Audio API
	var web_wav_path: String = ProjectSettings.globalize_path(MetronomeAudio.WEB_DEMO_WAV_PATH)
	h.expect(FileAccess.file_exists(web_wav_path), "Espelho Web WAV ausente em %s" % web_wav_path)
	if FileAccess.file_exists(web_wav_path):
		var wav_bytes: PackedByteArray = FileAccess.get_file_as_bytes(web_wav_path)
		h.expect(wav_bytes.size() > 500000, "Espelho Web WAV deve conter 16s de audio PCM (bytes=%d)" % wav_bytes.size())
		h.expect(wav_bytes.slice(0, 4).get_string_from_ascii() == "RIFF", "Cabecalho RIFF ausente no espelho Web WAV")


static func _test_rhythm_clock_v2(h: TestHarness) -> void:
	var chart: EncounterChart = EncounterChart.create_metronome_default(120.0, 16.0, 4)
	var clock: RhythmClock = RhythmClock.new()
	clock.manual_clock_enabled = true
	clock.set_chart(chart)

	# Calibracao em ms com clamp [-250, +250]
	var c_high: float = clock.set_calibration_offset_ms(400.0)
	h.expect_approx(c_high, 250.0, 0.001, "Clamp superior de calibracao")
	h.expect_approx(clock.calibration_offset_sec, 0.25, 0.0001, "calibration_offset_sec +250ms")

	var c_low: float = clock.set_calibration_offset_ms(-999.0)
	h.expect_approx(c_low, -250.0, 0.001, "Clamp inferior de calibracao")
	clock.set_calibration_offset_ms(0.0)

	# Modo relogio externo + pausa congela tempo e batidas
	var beats_seen: Array[int] = []
	var finish_count: Array[int] = [0]
	clock.beat_triggered.connect(func(idx: int, _b: int, _bib: int, _s: float, _e: Dictionary) -> void:
		beats_seen.append(idx)
	)
	clock.track_finished.connect(func() -> void:
		finish_count[0] = finish_count[0] + 1
	)

	clock.loop_enabled = false
	clock.set_external_clock_enabled(true)
	clock.step_external_clock(0.0, 0.016, true)
	h.expect(beats_seen.size() == 1 and beats_seen[0] == 0, "Relogio externo deve disparar beat 0 em t=0.0")
	h.expect(clock.is_external_playing(), "Relogio externo deve reportar playing=true")

	clock.set_paused(true)
	h.expect(clock.is_paused, "RhythmClock deve estar pausado")
	clock.step_external_clock(2.0, 0.016, true)
	h.expect_approx(clock.song_time_sec, 0.0, 0.001, "Tempo congelado durante pausa")
	h.expect(beats_seen.size() == 1, "Nenhuma batida deve disparar enquanto pausado")

	clock.set_paused(false)
	clock.step_external_clock(8.0, 0.016, true)
	h.expect(clock.current_section_type == "DROP", "Apos retomar, t=8.0 deve estar em DROP")
	h.expect(finish_count[0] == 0, "track_finished nao deve disparar antes do fim")

	# Fim da faixa com loop_enabled=false dispara track_finished exatamente uma vez
	clock.step_external_clock(16.05, 0.016, true)
	h.expect(clock.has_finished, "has_finished deve ser true ao atingir duration_sec")
	h.expect(finish_count[0] == 1, "track_finished deveria emitir exatamente 1 vez (obtido %d)" % finish_count[0])
	clock.step_external_clock(16.50, 0.016, true)
	h.expect(finish_count[0] == 1, "track_finished nao deve redisparar apos concluido")

	clock.free()


static func _test_nearest_beat_wrap(h: TestHarness) -> void:
	var chart: EncounterChart = EncounterChart.create_metronome_default(120.0, 16.0, 4)
	var clock: RhythmClock = RhythmClock.new()
	clock.manual_clock_enabled = true
	clock.loop_enabled = true
	clock.set_chart(chart)

	# 20ms atrasado apos batida 1 (0.50s -> 0.52s)
	clock.update_clock(0.52, 0.016)
	var info_late: Dictionary = clock.find_nearest_beat_info()
	h.expect(bool(info_late.get("valid", false)), "find_nearest_beat_info deve ser valido")
	h.expect(int(info_late.get("beat_index", -1)) == 1, "Batida mais proxima de 0.52s deve ser 1")
	h.expect_approx(float(info_late.get("delta_ms", 999.0)), 20.0, 0.5, "Delta em 0.52s (+20ms LATE)")

	# 35ms adiantado antes da batida 2 (1.00s -> 0.965s)
	clock.update_clock(0.965, 0.016)
	var info_early: Dictionary = clock.find_nearest_beat_info()
	h.expect(int(info_early.get("beat_index", -1)) == 2, "Batida mais proxima de 0.965s deve ser 2")
	h.expect_approx(float(info_early.get("delta_ms", 999.0)), -35.0, 0.5, "Delta em 0.965s (-35ms EARLY)")

	# Wrap-around de loop: 15.97s esta 30ms antes da batida 0 do proximo ciclo (16.0s)
	clock.update_clock(15.97, 0.016)
	var info_wrap: Dictionary = clock.find_nearest_beat_info()
	h.expect(int(info_wrap.get("beat_index", -1)) == 0, "Em 15.97s (loop), batida mais proxima deve ser beat 0 do proximo ciclo")
	h.expect_approx(float(info_wrap.get("delta_ms", 999.0)), -30.0, 0.5, "Delta no wrap-around 15.97s (-30ms)")
	h.expect(str(info_wrap.get("beat_key", "")) == "1:0", "beat_key no wrap-around deve ser '1:0', obtido '%s'" % str(info_wrap.get("beat_key", "")))

	clock.free()


static func _test_input_bindings(h: TestHarness) -> void:
	InputBindings.ensure_default_actions()
	for action: StringName in InputBindings.get_all_action_names():
		h.expect(InputMap.has_action(action), "Acao obrigatoria ausente no InputMap: %s" % String(action))

	# Teclado + Mouse
	h.expect(InputBindings.has_key_binding(InputBindings.ACTION_MOVE_UP, KEY_W), "W deve mapear move_up")
	h.expect(InputBindings.has_key_binding(InputBindings.ACTION_MOVE_LEFT, KEY_A), "A deve mapear move_left")
	h.expect(InputBindings.has_mouse_button_binding(InputBindings.ACTION_ATTACK, MOUSE_BUTTON_LEFT), "Clique Esq deve mapear attack_prism")
	h.expect(InputBindings.has_key_binding(InputBindings.ACTION_DASH, KEY_SPACE), "Espaco deve mapear dash_rhythm")
	h.expect(InputBindings.has_mouse_button_binding(InputBindings.ACTION_SHIELD, MOUSE_BUTTON_RIGHT), "Clique Dir deve mapear shield_parry")
	h.expect(InputBindings.has_key_binding(InputBindings.ACTION_PAUSE, KEY_ESCAPE), "Esc deve mapear pause_game")
	h.expect(InputBindings.has_key_binding(InputBindings.ACTION_PAUSE, KEY_P), "P deve mapear pause_game")

	# Controle PS5 DualSense (SDL/Godot JoyButton)
	h.expect(InputBindings.has_joy_button_binding(InputBindings.ACTION_ATTACK, JOY_BUTTON_X), "PS5 Quadrado (JOY_BUTTON_X) deve mapear attack_prism")
	h.expect(InputBindings.has_joy_button_binding(InputBindings.ACTION_DASH, JOY_BUTTON_A), "PS5 X (JOY_BUTTON_A) deve mapear dash_rhythm")
	h.expect(InputBindings.has_joy_button_binding(InputBindings.ACTION_SHIELD, JOY_BUTTON_B), "PS5 Bola (JOY_BUTTON_B) deve mapear shield_parry")
	h.expect(InputBindings.has_joy_button_binding(InputBindings.ACTION_PAUSE, JOY_BUTTON_START), "PS5 Options (JOY_BUTTON_START) deve mapear pause_game")
	h.expect(InputBindings.has_joy_button_binding(InputBindings.ACTION_TOGGLE_CRYSTAL, JOY_BUTTON_Y), "PS5 Triangulo (JOY_BUTTON_Y) deve mapear toggle_training_crystal")
	h.expect(InputBindings.has_joy_button_binding(InputBindings.ACTION_MOVE_LEFT, JOY_BUTTON_DPAD_LEFT), "PS5 D-Pad Left deve mapear move_left")
