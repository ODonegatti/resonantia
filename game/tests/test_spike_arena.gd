extends SceneTree

## Suite de testes headless dos Cards #6 e #7 (Spike Godot 4 + WebBridge).
## Execucao:
##   godot_console --headless --audio-driver Dummy --path game --script res://tests/test_spike_arena.gd

var _passed: int = 0
var _failed: int = 0
var _failure_messages: PackedStringArray = PackedStringArray()


func _init() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	print("=== RESONANTIA Godot Headless Test Suite (Cards #6 & #7) ===")
	_run_test("project_settings_compatibility_and_main_scene", _test_project_settings)
	_run_test("metronome_audio_asset_loaded_and_looping", _test_metronome_audio_asset)
	_run_test("encounter_chart_v1_real_fixture_and_validation", _test_encounter_chart_v1)
	_run_test("rhythm_clock_120bpm_sync_sections_calibration_and_loop", _test_rhythm_clock)
	_run_test("spike_arena_scene_instantiation_and_vitral_pulse", _test_spike_arena_scene)
	_run_test("web_bridge_json_contract_and_headless_safety", _test_web_bridge_contract)

	print("------------------------------------------------------")
	print("Resumo: %d passaram, %d falharam." % [_passed, _failed])
	if _failed > 0:
		for msg: String in _failure_messages:
			printerr("  - %s" % msg)
		quit(1)
		return
	quit(0)


func _run_test(test_name: String, test_callable: Callable) -> void:
	var errors_before: int = _failure_messages.size()
	test_callable.call()
	if _failure_messages.size() == errors_before:
		_passed += 1
		print("[PASS] %s" % test_name)
	else:
		_failed += 1
		printerr("[FAIL] %s" % test_name)


func _expect(condition: bool, message: String) -> void:
	if not condition:
		_failure_messages.append(message)


func _expect_approx(actual: float, expected: float, tolerance: float, label: String) -> void:
	if absf(actual - expected) > tolerance:
		_failure_messages.append("%s: esperado %.4f (+/- %.4f), obtido %.4f" % [label, expected, tolerance, actual])


func _load_spike_fixture_json() -> String:
	var fixture_abs_path: String = ProjectSettings.globalize_path("res://../web/assets/demos/spike-120bpm.chart.json")
	_expect(FileAccess.file_exists(fixture_abs_path), "Fixture nao encontrado em %s" % fixture_abs_path)
	if not FileAccess.file_exists(fixture_abs_path):
		return ""
	return FileAccess.get_file_as_string(fixture_abs_path)


func _test_project_settings() -> void:
	var renderer: String = str(ProjectSettings.get_setting("rendering/renderer/rendering_method", ""))
	var renderer_mobile: String = str(ProjectSettings.get_setting("rendering/renderer/rendering_method.mobile", ""))
	var main_scene: String = str(ProjectSettings.get_setting("application/run/main_scene", ""))

	_expect(renderer == "gl_compatibility", "Renderer deve ser gl_compatibility, obtido: %s" % renderer)
	_expect(renderer_mobile == "gl_compatibility", "Renderer mobile deve ser gl_compatibility, obtido: %s" % renderer_mobile)
	_expect(
		main_scene == "res://scenes/arena/CathedralArena.tscn" or main_scene == "res://scenes/arena/SpikeArena.tscn",
		"main_scene incorreta: %s" % main_scene
	)


func _test_metronome_audio_asset() -> void:
	var stream_res: Resource = ResourceLoader.load("res://assets/audio/metronome_120bpm.wav")
	_expect(stream_res != null, "Falha ao carregar res://assets/audio/metronome_120bpm.wav")
	_expect(stream_res is AudioStreamWAV, "Recurso de metronomo deve ser AudioStreamWAV")
	if not (stream_res is AudioStreamWAV):
		return

	var wav: AudioStreamWAV = stream_res as AudioStreamWAV
	_expect(wav.mix_rate == 22050, "mix_rate esperado 22050, obtido %d" % wav.mix_rate)
	_expect(not wav.stereo, "Metronomo deve ser mono")
	_expect(wav.data.size() > 0, "AudioStreamWAV sem dados PCM")
	_expect_approx(wav.get_length(), 16.0, 0.05, "Duracao do metronomo")
	_expect(wav.loop_mode == AudioStreamWAV.LOOP_FORWARD, "loop_mode esperado LOOP_FORWARD (%d), obtido %d" % [AudioStreamWAV.LOOP_FORWARD, wav.loop_mode])


func _test_encounter_chart_v1() -> void:
	var raw_json: String = _load_spike_fixture_json()
	if raw_json.is_empty():
		return

	var chart: EncounterChart = EncounterChart.from_json_string(raw_json)
	_expect(chart.is_valid(), "Fixture spike-120bpm.chart.json deveria ser valido: %s" % chart.parse_error)
	_expect(chart.schema_version == "1.0", "schema_version esperada 1.0")
	_expect_approx(chart.bpm, 120.0, 0.001, "BPM do fixture")
	_expect_approx(chart.duration_sec, 16.0, 0.001, "Duracao do fixture")
	_expect(chart.beats.size() == 32, "Esperadas 32 batidas, obtidas %d" % chart.beats.size())
	_expect(chart.sections.size() == 4, "Esperadas 4 secoes, obtidas %d" % chart.sections.size())
	_expect(chart.events.size() == 7, "Esperados 7 eventos, obtidos %d" % chart.events.size())

	_expect(chart.find_active_beat_index(0.0) == 0, "Beat index em t=0.0 deve ser 0")
	_expect(chart.find_active_beat_index(0.49) == 0, "Beat index em t=0.49 deve ser 0")
	_expect(chart.find_active_beat_index(0.50) == 1, "Beat index em t=0.50 deve ser 1")
	_expect(chart.find_active_beat_index(8.00) == 16, "Beat index em t=8.00 deve ser 16")
	_expect(chart.find_active_beat_index(15.50) == 31, "Beat index em t=15.50 deve ser 31")

	var invalid_json: EncounterChart = EncounterChart.from_json_string("{invalido")
	_expect(not invalid_json.is_valid(), "JSON malformado deve falhar na validacao")
	_expect(not invalid_json.parse_error.is_empty(), "parse_error deve explicar a falha")

	var wrong_version: EncounterChart = EncounterChart.from_json_string('{"schema_version":"2.0","bpm":120}')
	_expect(not wrong_version.is_valid(), "schema_version 2.0 deve ser rejeitada")


func _test_rhythm_clock() -> void:
	var raw_json: String = _load_spike_fixture_json()
	var chart: EncounterChart = EncounterChart.from_json_string(raw_json)
	if not chart.is_valid():
		return

	var clock: RhythmClock = RhythmClock.new()
	clock.manual_clock_enabled = true
	clock.set_chart(chart)

	var triggered_beats: Array[int] = []
	var triggered_sections: Array[String] = []
	var loop_events: Array[int] = []

	clock.beat_triggered.connect(func(beat_index: int, _bar: int, _beat_in_bar: int, _strength: float, _energy: Dictionary) -> void:
		triggered_beats.append(beat_index)
	)
	clock.section_changed.connect(func(section_type: String, _intensity: float) -> void:
		triggered_sections.append(section_type)
	)
	clock.track_looped.connect(func(count: int) -> void:
		loop_events.append(count)
	)

	# Pre-roll negativo de latencia (-40ms) nao deve disparar beat 0 adiantado
	clock.update_clock(-0.04, 0.016)
	_expect(triggered_beats.is_empty(), "Pre-roll negativo (-0.04s) nao deve disparar beat 0")
	_expect(clock.current_beat_index == -1, "current_beat_index deve permanecer -1 durante pre-roll")

	# Batida 0 (downbeat t=0.0)
	clock.update_clock(0.0, 0.016)
	_expect(triggered_beats.size() == 1 and triggered_beats[0] == 0, "Beat 0 deveria disparar em t=0.0")
	_expect(clock.current_bar == 1 and clock.current_beat_in_bar == 1, "Esperado compasso 1.1 em t=0.0")
	_expect_approx(clock.pulse_value, 1.0, 0.01, "Pulse em downbeat t=0.0")
	_expect(clock.current_section_type == "CALM", "Secao em t=0.0 deve ser CALM")

	# Contratempo (t=0.25): sem nova batida e decaimento visivel do pulso
	clock.update_clock(0.25, 0.25)
	_expect(triggered_beats.size() == 1, "Nenhuma batida extra deve disparar em t=0.25")
	_expect_approx(clock.beat_phase, 0.5, 0.02, "beat_phase em t=0.25")
	_expect(clock.pulse_value < 0.25, "pulse_value deve decair no contratempo (obtido %.3f)" % clock.pulse_value)

	# Batida 1 (t=0.50)
	clock.update_clock(0.50, 0.25)
	_expect(triggered_beats.size() == 2 and triggered_beats[1] == 1, "Beat 1 deveria disparar em t=0.50")
	_expect(clock.current_bar == 1 and clock.current_beat_in_bar == 2, "Esperado compasso 1.2 em t=0.50")
	_expect(clock.pulse_value > 0.75, "pulse_value deve subir na batida 1 (obtido %.3f)" % clock.pulse_value)

	# Avanca pelas secoes BUILDUP (4.0s), DROP (8.0s), COOLDOWN (12.0s) e final (15.5s)
	clock.update_clock(4.0, 0.016)
	_expect(clock.current_section_type == "BUILDUP", "Secao em t=4.0 deve ser BUILDUP")

	clock.update_clock(8.0, 0.016)
	_expect(clock.current_section_type == "DROP", "Secao em t=8.0 deve ser DROP")
	_expect(clock.current_bar == 5 and clock.current_beat_in_bar == 1, "t=8.0 deve ser compasso 5.1")

	clock.update_clock(12.0, 0.016)
	_expect(clock.current_section_type == "COOLDOWN", "Secao em t=12.0 deve ser COOLDOWN")

	clock.update_clock(15.5, 0.016)
	_expect(clock.current_beat_index == 31, "Beat index final em t=15.5 deve ser 31")
	_expect(triggered_beats.size() == 32, "Todas as 32 batidas deveriam ter disparado (obtido %d)" % triggered_beats.size())
	_expect(triggered_sections == ["CALM", "BUILDUP", "DROP", "COOLDOWN"], "Transicoes de secao inesperadas: %s" % str(triggered_sections))

	# Wrap-around de loop nativo (Desktop: 15.5s -> 0.02s)
	clock.update_clock(0.02, 0.02)
	_expect(loop_events.size() == 1 and loop_events[0] == 1, "track_looped deveria emitir loop_count=1")
	_expect(clock.current_beat_index == 0 and clock.current_bar == 1, "Loop deve reiniciar no beat 0 / compasso 1")
	_expect(clock.current_section_type == "CALM", "Loop deve retornar para secao CALM")
	_expect(triggered_beats.size() == 33, "Beat 0 deve redisparar apos o loop")

	# Wrap-around de loop monotonico (Web Single-Thread AudioWorklet: 15.5s -> 16.02s -> 15.995s jitter -> 24.0s -> 32.02s)
	clock.reset_clock()
	triggered_beats.clear()
	loop_events.clear()
	clock.update_clock(15.5, 0.016)
	_expect(clock.current_section_type == "COOLDOWN", "Pre-loop monotonico em 15.5s deve ser COOLDOWN")
	clock.update_clock(16.02, 0.016)
	_expect(loop_events.size() == 1 and loop_events[0] == 1, "Loop monotonico em 16.02s deve emitir loop_count=1")
	_expect(clock.current_beat_index == 0 and clock.current_bar == 1 and clock.current_beat_in_bar == 1, "Loop monotonico em 16.02s deve reiniciar em BAR 1.1")
	_expect(clock.current_section_type == "CALM", "Loop monotonico em 16.02s deve retornar para CALM")
	_expect(clock.pulse_value >= 0.95, "Vitral deve voltar a pulsar no beat 0 apos loop monotonico")
	# Micro-jitter regressivo cruzando a fronteira 16.0s nao deve voltar para o fim do ciclo anterior
	clock.update_clock(15.995, 0.016)
	_expect(clock.current_beat_index == 0 and clock.current_section_type == "CALM", "Micro-jitter em 15.995s nao deve regredir o ciclo")
	# Segundo ciclo atinge DROP em 24.0s (16.0 + 8.0)
	clock.update_clock(24.0, 0.016)
	_expect(clock.current_section_type == "DROP" and clock.current_bar == 5, "t=24.0s no ciclo 2 deve atingir DROP BAR 5.1")
	# Terceiro ciclo em 32.02s
	clock.update_clock(32.02, 0.016)
	_expect(clock.loop_count == 2 and clock.current_section_type == "CALM" and clock.current_bar == 1, "t=32.02s deve iniciar ciclo 3 em CALM BAR 1.1")

	# Validacao do offset de calibracao (+50ms antecipa batida de 0.50s em raw=0.46s)
	clock.reset_clock()
	clock.calibration_offset_sec = 0.05
	clock.update_clock(0.46, 0.016)
	_expect(clock.current_beat_index == 1, "Offset +50ms em raw=0.46s deve atingir beat 1 (t=0.50s)")

	clock.free()


func _test_spike_arena_scene() -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/SpikeArena.tscn")
	_expect(packed is PackedScene, "Falha ao carregar res://scenes/arena/SpikeArena.tscn")
	if not (packed is PackedScene):
		return

	var instance: Node = (packed as PackedScene).instantiate()
	_expect(instance is SpikeArena, "Raiz de SpikeArena.tscn deve ser SpikeArena")
	if not (instance is SpikeArena):
		instance.free()
		return

	var arena: SpikeArena = instance as SpikeArena
	arena.auto_start_audio = false
	root.add_child(arena)

	_expect(arena.metronome_player != null and arena.metronome_player.stream != null, "MetronomePlayer deve possuir stream carregado")
	_expect(arena.metronome_player.playback_type == AudioServer.PLAYBACK_TYPE_DEFAULT, "MetronomePlayer deve usar PLAYBACK_TYPE_DEFAULT (Sample na Web Single-Thread)")
	_expect(arena.rhythm_clock.use_monotonic_web_clock, "RhythmClock deve habilitar relogio monotonico na Web para evitar bug de 1s do PositionWorklet")
	_expect(arena.vitral_polygon != null, "VitralPolygon deve existir na cena")
	_expect(arena.vitral_polygon.polygon.size() == 16, "VitralPolygon deve possuir 16 vertices")
	_expect(arena.vitral_polygon.uv.size() == 16, "VitralPolygon deve possuir 16 UVs")
	_expect(arena.vitral_polygon.material is ShaderMaterial, "VitralPolygon deve usar ShaderMaterial")
	if arena.vitral_polygon.material is ShaderMaterial:
		var smat: ShaderMaterial = arena.vitral_polygon.material as ShaderMaterial
		_expect(smat.shader != null and smat.shader.resource_path.ends_with("stained_glass_vitral.gdshader"), "Shader de vitral nao atribuido corretamente")

	var raw_json: String = _load_spike_fixture_json()
	_expect(arena.load_encounter_chart_json(raw_json), "SpikeArena deveria aceitar fixture EncounterChart v1 valido")
	_expect(not arena.load_encounter_chart_json("{}"), "SpikeArena deveria rejeitar JSON vazio/invalido")

	# Pulso na batida t=0.0
	arena.step_manual_clock(0.0, 0.016)
	var pulse_on_beat: float = arena.vitral_polygon.get_current_pulse()
	var uniform_on_beat: float = arena.vitral_polygon.get_shader_pulse_uniform()
	var scale_on_beat: float = arena.vitral_polygon.scale.x
	_expect(pulse_on_beat >= 0.95, "Vitral deveria pulsar no downbeat t=0.0 (obtido %.3f)" % pulse_on_beat)
	_expect_approx(uniform_on_beat, pulse_on_beat, 0.001, "Uniform u_pulse do shader na batida")
	_expect(scale_on_beat > 1.10, "Escala do vitral deveria expandir na batida (obtido %.3f)" % scale_on_beat)

	# Decaimento no contratempo t=0.25
	arena.step_manual_clock(0.25, 0.25)
	var pulse_off_beat: float = arena.vitral_polygon.get_current_pulse()
	var scale_off_beat: float = arena.vitral_polygon.scale.x
	_expect(pulse_off_beat < 0.30, "Pulso do vitral deveria decair no contratempo (obtido %.3f)" % pulse_off_beat)
	_expect(scale_off_beat < scale_on_beat, "Escala do vitral deveria retrair entre batidas")

	# Climax DROP em t=8.0
	arena.step_manual_clock(8.0, 0.016)
	var snapshot: Dictionary = arena.get_telemetry_snapshot()
	_expect(str(snapshot.get("section", "")) == "DROP", "Telemetria em t=8.0 deve reportar DROP")
	_expect(int(snapshot.get("bar", 0)) == 5, "Telemetria em t=8.0 deve reportar bar=5")
	_expect(int(snapshot.get("beat_in_bar", 0)) == 1, "Telemetria em t=8.0 deve reportar beat_in_bar=1")
	_expect_approx(float(snapshot.get("bpm", 0.0)), 120.0, 0.001, "BPM na telemetria")
	_expect(arena.vitral_polygon.get_current_pulse() >= 0.95, "Vitral deveria pulsar forte no DROP (t=8.0)")

	root.remove_child(arena)
	arena.free()


func _test_web_bridge_contract() -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/SpikeArena.tscn")
	_expect(packed is PackedScene, "Falha ao carregar SpikeArena.tscn para teste de WebBridge")
	if not (packed is PackedScene):
		return

	var arena: SpikeArena = (packed as PackedScene).instantiate() as SpikeArena
	arena.auto_start_audio = false
	root.add_child(arena)

	_expect(arena.web_bridge != null, "No WebBridge deve existir em SpikeArena.tscn")
	if arena.web_bridge == null:
		root.remove_child(arena)
		arena.free()
		return

	_expect(not arena.web_bridge.is_web_runtime(), "Em headless, is_web_runtime deve ser false")
	_expect(not arena.web_bridge.is_registered(), "Em headless, bridge JS nao deve tentar registrar no window")

	# Rejeicao segura de JSON invalido
	var bad_res: Dictionary = arena.web_bridge.handle_load_chart("{invalido", false)
	_expect(not bool(bad_res.get("ok", true)), "WebBridge deveria rejeitar JSON malformado")
	_expect(not str(bad_res.get("error", "")).is_empty(), "WebBridge deveria preencher campo error")

	# Carregamento valido do fixture oficial EncounterChart v1 + auto_start
	var raw_json: String = _load_spike_fixture_json()
	var ok_res: Dictionary = arena.web_bridge.handle_load_chart(raw_json, true)
	_expect(bool(ok_res.get("ok", false)), "WebBridge deveria aceitar fixture oficial: %s" % str(ok_res.get("error", "")))
	_expect(str(ok_res.get("title", "")) == "Spike Cathedral 120 BPM", "Titulo retornado pela bridge inesperado")
	_expect_approx(float(ok_res.get("bpm", 0.0)), 120.0, 0.001, "BPM retornado pela bridge")
	_expect(int(ok_res.get("beats_count", 0)) == 32, "beats_count esperado 32")
	_expect(int(ok_res.get("sections_count", 0)) == 4, "sections_count esperado 4")
	_expect(not arena.web_bridge.get_last_result_json().is_empty(), "last_result_json deve ser serializado")

	# Telemetria JSON estruturada apos avanco de secao
	arena.step_manual_clock(8.0, 0.016)
	var telemetry_json: String = arena.web_bridge.push_telemetry()
	var parser: JSON = JSON.new()
	_expect(parser.parse(telemetry_json) == OK, "Telemetria JSON da WebBridge deve ser JSON valido")
	if parser.data is Dictionary:
		var telemetry_dict: Dictionary = parser.data as Dictionary
		_expect(str(telemetry_dict.get("track_title", "")) == "Spike Cathedral 120 BPM", "track_title na telemetria")
		_expect(str(telemetry_dict.get("section", "")) == "DROP", "section na telemetria em t=8.0 deve ser DROP")
		_expect(int(telemetry_dict.get("bar", 0)) == 5, "bar na telemetria em t=8.0 deve ser 5")
		_expect(bool(telemetry_dict.get("chart_loaded_via_bridge", false)), "chart_loaded_via_bridge deve ser true")

	# Comandos de playback pela bridge
	var stop_res: Dictionary = arena.web_bridge.handle_playback_command("stop")
	_expect(bool(stop_res.get("ok", false)), "Comando stop deve retornar ok=true")
	_expect(not bool(stop_res.get("playing", true)), "Apos stop, playing deve ser false")

	var unknown_res: Dictionary = arena.web_bridge.handle_playback_command("invalid_cmd")
	_expect(not bool(unknown_res.get("ok", true)), "Comando desconhecido deve retornar ok=false")

	root.remove_child(arena)
	arena.free()
