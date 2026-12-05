class_name TestCard06WebBridgeV2
extends RefCounted

## Suite headless do Card #6 (Sprint 5):
## - Contrato WebBridge v2 completo na CathedralArena:
##   setExternalClockMode, syncExternalClock, pause/resume, setCalibrationOffsetMs e notifyTrackFinished.
## - Presenca dos modulos Web Audio API e calibracao em /web/js/.


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("card06_web_bridge_v2_external_clock_and_run_summary", func() -> void:
		_test_web_bridge_v2_flow(tree, h)
	)
	h.run_test("card06_web_audio_and_calibration_modules_present", func() -> void:
		_test_web_modules_exist(h)
	)


static func _test_web_bridge_v2_flow(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var bridge: WebBridge = arena.web_bridge
	h.expect(bridge != null, "CathedralArena deve possuir WebBridge")

	var ext_res: Dictionary = bridge.handle_set_external_clock_mode(true)
	h.expect(bool(ext_res.get("ok", false)), "handle_set_external_clock_mode(true) deve retornar ok=true")
	h.expect(arena.rhythm_clock.external_clock_enabled, "RhythmClock deve ativar external_clock_enabled")

	var cal_res: Dictionary = bridge.handle_set_calibration_offset_ms(-45.0)
	h.expect(bool(cal_res.get("ok", false)), "handle_set_calibration_offset_ms deve retornar ok=true")
	h.expect_approx(float(cal_res.get("calibration_offset_ms", 0.0)), -45.0, 0.01, "Offset -45ms aplicado via bridge")

	var fixture_path: String = ProjectSettings.globalize_path("res://../web/assets/demos/spike-120bpm.chart.json")
	var raw_json: String = FileAccess.get_file_as_string(fixture_path)
	var load_res: Dictionary = bridge.handle_load_chart(raw_json, true)
	h.expect(bool(load_res.get("ok", false)), "loadChartAndStart deve aceitar spike-120bpm.chart.json")

	# Simula sincronia do Web Audio API avancando ate 8.045s (com offset -45ms -> t efetivo = 8.000s DROP!)
	arena.rhythm_clock.step_external_clock(8.045, 0.016, true)
	var snap: Dictionary = arena.get_telemetry_snapshot()
	h.expect(str(snap.get("section", "")) == "DROP", "Sync externa em 8.045s com offset -45ms deve atingir DROP")
	h.expect(bool(snap.get("external_clock", false)), "Telemetria deve indicar external_clock=true")

	# Pausa e retomada via WebBridge
	var pause_res: Dictionary = bridge.handle_playback_command("pause")
	h.expect(bool(pause_res.get("ok", false)) and bool(pause_res.get("paused", false)), "Comando pause via bridge deve pausar")
	var resume_res: Dictionary = bridge.handle_playback_command("resume")
	h.expect(bool(resume_res.get("ok", false)) and not bool(resume_res.get("paused", true)), "Comando resume via bridge deve retomar")

	# Resumo de fim de faixa (SubmitRunRequest) serializado pela bridge
	var summary_json: String = bridge.notify_track_finished(arena.rhythm_judge.build_run_summary(InputBindings.MODE_KEYBOARD_MOUSE))
	h.expect(not summary_json.is_empty() and bridge.get_last_run_summary_json() == summary_json, "last_run_summary_json deve ser gravado")

	tree.root.remove_child(arena)
	arena.free()


static func _test_web_modules_exist(h: TestHarness) -> void:
	var required_files: Array[String] = [
		"res://../web/js/audio-engine.js",
		"res://../web/js/calibration-core.js",
		"res://../web/js/main.js",
		"res://../web/assets/demos/spike-120bpm.wav",
	]
	for rel_path: String in required_files:
		var abs_path: String = ProjectSettings.globalize_path(rel_path)
		h.expect(FileAccess.file_exists(abs_path), "Arquivo Web obrigatorio ausente: %s" % abs_path)
