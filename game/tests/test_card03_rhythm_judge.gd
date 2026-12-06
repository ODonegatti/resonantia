class_name TestCard03RhythmJudge
extends RefCounted

## Suite headless do Card #3 (Sprint 5):
## - Fronteiras exatas PERFECT (<=45ms), GREAT (<=90ms), OFF-BEAT (>90ms) + EARLY/LATE
## - Estilo Hi-Fi RUSH (sem travar controles), multiplicador progressivo (1x..4x), accuracy ponderada
## - Guarda anti-spam por batida + categoria de acao
## - Wrap-around de loop + calibracao em ms
## - Schema 1:1 com SubmitRunRequest (POST /api/tracks/{sha256}/runs) e BeatGuideOverlay


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("card03_rhythm_judge_boundaries_and_early_late", func() -> void:
		_test_boundaries(h)
	)
	h.run_test("card03_rhythm_judge_combo_multiplier_antispam_and_wrap", func() -> void:
		_test_combo_antispam_and_wrap(h)
	)
	h.run_test("card03_submit_run_request_schema_and_beat_guide_overlay", func() -> void:
		_test_run_summary_and_overlay(tree, h)
	)


static func _test_boundaries(h: TestHarness) -> void:
	var chart: EncounterChart = EncounterChart.create_metronome_default(120.0, 16.0, 4)
	var clock: RhythmClock = RhythmClock.new()
	clock.manual_clock_enabled = true
	clock.set_chart(chart)

	var judge: RhythmJudge = RhythmJudge.new()
	judge.bind_clock(clock)

	# t=0.500 -> 0ms PERFECT
	clock.update_clock(0.500, 0.016)
	var r0: Dictionary = judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	h.expect(str(r0.get("grade", "")) == RhythmJudge.GRADE_PERFECT, "0ms deve ser PERFECT")
	h.expect(str(r0.get("timing_hint", "")) == "ON", "0ms deve ter timing_hint ON")
	h.expect_approx(float(r0.get("power", 0.0)), 1.0, 0.001, "Potencia PERFECT deve ser 1.0")

	# t=1.045 -> +45ms PERFECT LATE
	clock.update_clock(1.045, 0.016)
	var r45: Dictionary = judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	h.expect(str(r45.get("grade", "")) == RhythmJudge.GRADE_PERFECT, "+45ms exatos deve ser PERFECT")
	h.expect(str(r45.get("timing_hint", "")) == "LATE", "+45ms deve reportar LATE")

	# t=1.454 -> -46ms antes de 1.500 -> GREAT EARLY
	clock.update_clock(1.454, 0.016)
	var r46: Dictionary = judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	h.expect(str(r46.get("grade", "")) == RhythmJudge.GRADE_GREAT, "-46ms deve ser GREAT")
	h.expect(str(r46.get("timing_hint", "")) == "EARLY", "-46ms deve reportar EARLY")
	h.expect_approx(float(r46.get("power", 0.0)), 0.75, 0.001, "Potencia GREAT deve ser 0.75")

	# t=2.090 -> +90ms exatos -> GREAT LATE
	clock.update_clock(2.090, 0.016)
	var r90: Dictionary = judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	h.expect(str(r90.get("grade", "")) == RhythmJudge.GRADE_GREAT, "+90ms exatos deve ser GREAT")

	# t=2.591 -> +91ms -> OFF-BEAT (zera combo, mas ainda entrega potencia 0.40 sem travar!)
	clock.update_clock(2.591, 0.016)
	var r91: Dictionary = judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	h.expect(str(r91.get("grade", "")) == RhythmJudge.GRADE_OFF_BEAT, "+91ms deve ser OFF-BEAT")
	h.expect_approx(float(r91.get("power", 0.0)), 0.40, 0.001, "OFF-BEAT estilo Hi-Fi RUSH deve manter potencia 0.40")
	h.expect(judge.combo == 0, "OFF-BEAT deve zerar combo")
	h.expect(judge.max_combo == 4, "max_combo deve preservar sequencia de 4")

	# Accuracy: 2 PERFECT (2.0) + 2 GREAT (1.5) + 1 OFF-BEAT (0.0) = 3.5 / 5 = 70.00%
	h.expect_approx(judge.get_accuracy_percent(), 70.0, 0.01, "Accuracy ponderada 3.5/5 = 70%")

	judge.free()
	clock.free()


static func _test_combo_antispam_and_wrap(h: TestHarness) -> void:
	var chart: EncounterChart = EncounterChart.create_metronome_default(120.0, 16.0, 4)
	var clock: RhythmClock = RhythmClock.new()
	clock.manual_clock_enabled = true
	clock.loop_enabled = true
	clock.set_chart(chart)

	var judge: RhythmJudge = RhythmJudge.new()
	judge.bind_clock(clock)

	# Anti-spam: 2 ataques na mesma batida (t=0.50 e t=0.51) contam apenas 1x
	clock.update_clock(0.50, 0.016)
	var first_atk: Dictionary = judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	clock.update_clock(0.51, 0.010)
	var spam_atk: Dictionary = judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	h.expect(bool(first_atk.get("scored", false)), "Primeiro ataque na batida deve pontuar")
	h.expect(bool(spam_atk.get("is_duplicate_beat", false)), "Segundo ataque na mesma batida deve ser marcado como duplicado")
	h.expect(not bool(spam_atk.get("scored", true)), "Segundo ataque na mesma batida nao deve pontuar")
	h.expect(judge.perfect_count == 1 and judge.combo == 1, "Anti-spam deve manter perfect_count=1 e combo=1")

	# Acao diferente (DASH) na mesma batida 1 deve pontuar normalmente
	var dash_same_beat: Dictionary = judge.evaluate_action(RhythmJudge.ACTION_DASH)
	h.expect(bool(dash_same_beat.get("scored", false)), "DASH na mesma batida de ATTACK deve pontuar")
	h.expect(judge.combo == 2 and judge.dashes_on_beat == 1, "Combo deve subir para 2 e dashes_on_beat=1")

	# Atinge multiplicador 2x em 8 combo
	for b: int in range(2, 8):
		clock.update_clock(float(b) * 0.5, 0.016)
		judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	h.expect(judge.combo == 8, "Combo esperado 8, obtido %d" % judge.combo)
	h.expect(judge.get_multiplier() == 2, "Multiplicador em combo 8 deve ser 2x")

	# Wrap-around de loop em 15.97s (-30ms da batida 0 do proximo ciclo) -> PERFECT!
	clock.update_clock(15.97, 0.016)
	var wrap_res: Dictionary = judge.evaluate_action(RhythmJudge.ACTION_SHIELD)
	h.expect(str(wrap_res.get("grade", "")) == RhythmJudge.GRADE_PERFECT, "Wrap-around em 15.97s (-30ms) deve ser PERFECT")

	# Calibracao +40ms compensa raw=0.465s -> song_time=0.505s -> PERFECT (+5ms)
	clock.reset_clock()
	judge.reset_stats()
	clock.set_calibration_offset_ms(40.0)
	clock.update_clock(0.465, 0.016)
	var cal_res: Dictionary = judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	h.expect(str(cal_res.get("grade", "")) == RhythmJudge.GRADE_PERFECT, "Calibracao +40ms em raw=0.465s deve resultar em PERFECT")

	judge.free()
	clock.free()


static func _test_run_summary_and_overlay(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	h.expect(packed is PackedScene, "Falha ao carregar CathedralArena.tscn")
	if not (packed is PackedScene):
		return

	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	h.expect(arena.rhythm_judge != null, "CathedralArena deve possuir RhythmJudge")
	h.expect(arena.beat_guide_overlay != null, "CathedralArena deve possuir BeatGuideOverlay")

	arena.step_manual_clock(0.50, 0.016)
	var res: Dictionary = arena.rhythm_judge.evaluate_action(RhythmJudge.ACTION_ATTACK)
	arena.rhythm_judge.register_parry_success(true)
	arena.beat_guide_overlay.spawn_judgment_popup(
		arena.geometry.center,
		str(res.get("grade", "")),
		str(res.get("timing_hint", "")),
		float(res.get("delta_ms", 0.0))
	)
	h.expect(arena.beat_guide_overlay.get_active_popup_count() == 1, "BeatGuideOverlay deve registrar popup ativo")

	# Avanca > 0.7s para confirmar expiracao limpa do popup
	arena.step_manual_clock(1.25, 0.75)
	h.expect(arena.beat_guide_overlay.get_active_popup_count() == 0, "Popup deve expirar apos 0.68s")

	# Valida contrato 1:1 com SubmitRunRequest da API Java (Sprint 4)
	var summary: Dictionary = arena.rhythm_judge.build_run_summary(InputBindings.MODE_GAMEPAD)
	for required_key: String in ["score", "accuracy", "maxCombo", "perfectCount", "greatCount", "offBeatCount", "telemetryJson"]:
		h.expect(summary.has(required_key), "Campo obrigatorio ausente no SubmitRunRequest: %s" % required_key)
	h.expect(int(summary.get("score", 0)) >= 250, "Score deve incluir ataque + bonus Perfect Parry")
	var acc: float = float(summary.get("accuracy", -1.0))
	h.expect(acc >= 0.0 and acc <= 100.0, "Accuracy deve estar em [0.00, 100.00]")
	h.expect(summary.get("telemetryJson") is Dictionary, "telemetryJson deve ser objeto JSON (Dictionary)")
	var tel_bytes: int = JSON.stringify(summary.get("telemetryJson", {})).to_utf8_buffer().size()
	h.expect(tel_bytes > 10 and tel_bytes < 4096, "telemetryJson compacto esperado < 4KB (obtido %d bytes)" % tel_bytes)

	tree.root.remove_child(arena)
	arena.free()
