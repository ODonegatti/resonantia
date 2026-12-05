class_name TestCard07CalibrationContract
extends RefCounted

## Suite headless do Card #7 (Sprint 5):
## - Valida aplicacao de offset negativo/positivo via WebBridge compensando atraso de fone Bluetooth
## - Valida contrato HTML/JS/CSS do modal CALIBRATE AUDIO (localStorage, slider [-250,+250],
##   pointerdown e suporte ao Controle PS5 via navigator.getGamepads).


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("card07_calibration_sign_convention_on_rhythm_judge", func() -> void:
		_test_calibration_sign_convention(tree, h)
	)
	h.run_test("card07_calibration_modal_web_contract", func() -> void:
		_test_calibration_web_contract(h)
	)


static func _test_calibration_sign_convention(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	# Cenario real de fone Bluetooth com +60ms de atraso:
	# O jogador ouve a batida t=0.500s apenas quando o relogio de audio ja esta em raw=0.560s.
	# Calibrando com offset = -60ms via WebBridge, o toque em raw=0.560s vira effective_time=0.500s -> PERFECT (0ms)!
	var cal_res: Dictionary = arena.web_bridge.handle_set_calibration_offset_ms(-60.0)
	h.expect(bool(cal_res.get("ok", false)), "Aplicacao de offset -60ms deve retornar ok=true")
	arena.step_manual_clock(0.560, 0.016)
	var judged: Dictionary = arena.rhythm_judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	h.expect(str(judged.get("grade", "")) == RhythmJudge.GRADE_PERFECT, "Offset -60ms deve compensar fone atrasado +60ms -> PERFECT")
	h.expect_approx(float(judged.get("delta_ms", 99.0)), 0.0, 1.0, "Delta compensado esperado ~0ms")

	# Cenario inverso: offset +50ms antecipa raw=0.950s para effective_time=1.000s -> PERFECT (0ms)
	arena.web_bridge.handle_set_calibration_offset_ms(50.0)
	arena.step_manual_clock(0.950, 0.016)
	var judged_pos: Dictionary = arena.rhythm_judge.evaluate_action(RhythmJudge.ACTION_DASH)
	h.expect(str(judged_pos.get("grade", "")) == RhythmJudge.GRADE_PERFECT, "Offset +50ms em raw=0.950s deve resultar em PERFECT")

	tree.root.remove_child(arena)
	arena.free()


static func _test_calibration_web_contract(h: TestHarness) -> void:
	var index_path: String = ProjectSettings.globalize_path("res://../web/index.html")
	var modal_path: String = ProjectSettings.globalize_path("res://../web/js/calibration-modal.js")
	var core_path: String = ProjectSettings.globalize_path("res://../web/js/calibration-core.js")

	h.expect(FileAccess.file_exists(index_path), "web/index.html ausente")
	h.expect(FileAccess.file_exists(modal_path), "web/js/calibration-modal.js ausente")
	h.expect(FileAccess.file_exists(core_path), "web/js/calibration-core.js ausente")

	if FileAccess.file_exists(index_path):
		var html: String = FileAccess.get_file_as_string(index_path)
		h.expect(html.contains('id="btn-calibrate-audio"'), "Botao btn-calibrate-audio ausente no HTML")
		h.expect(html.contains('id="calibration-modal"'), "Modal calibration-modal ausente no HTML")
		h.expect(html.contains('id="calib-offset-slider"'), "Slider calib-offset-slider ausente no HTML")
		h.expect(html.contains('min="-250"') and html.contains('max="250"'), "Faixa [-250, +250] ausente no slider")

	if FileAccess.file_exists(modal_path):
		var modal_js: String = FileAccess.get_file_as_string(modal_path)
		h.expect(modal_js.contains("navigator.getGamepads"), "Suporte PS5/Gamepad API ausente em calibration-modal.js")
		h.expect(modal_js.contains("pointerdown"), "Evento pointerdown de baixa latencia ausente em calibration-modal.js")

	if FileAccess.file_exists(core_path):
		var core_js: String = FileAccess.get_file_as_string(core_path)
		h.expect(core_js.contains("resonantia.calibrationOffsetMs"), "Chave localStorage ausente em calibration-core.js")
		h.expect(core_js.contains("computeCalibratedOffset"), "Funcao computeCalibratedOffset ausente em calibration-core.js")
