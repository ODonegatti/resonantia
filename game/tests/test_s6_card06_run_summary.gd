class_name TestS6Card06RunSummary
extends RefCounted

## Suite headless do Card #6 (Sprint 6 — Tela Pos-Partida & Contrato SubmitRunRequest):
## - Calculo deterministico de Rank S / A / B / C / SHATTERED
## - Fluxo Game Over (0 HP): exibe RunSummaryOverlay, bloqueia PauseOverlay, gera JSON < 16KB
##   1:1 com SubmitRunRequest (score, accuracy, maxCombo, perfectCount, greatCount, offBeatCount, telemetryJson)
## - Fluxo Vitoria (track_finished com loop_enabled=false): exibe Rank correto e restart restaura 100% do estado.


static func run(tree: SceneTree, h: TestHarness) -> void:
	h.run_test("s6_card06_rank_boundaries_and_submit_run_contract", func() -> void:
		_test_ranks_and_contract(h)
	)
	h.run_test("s6_card06_defeat_victory_overlays_and_clean_restart", func() -> void:
		_test_overlays_and_restart(tree, h)
	)


static func _test_ranks_and_contract(h: TestHarness) -> void:
	h.expect(RhythmJudge.compute_rank(95.0, false) == "S", "Accuracy >= 90%% deve gerar Rank S")
	h.expect(RhythmJudge.compute_rank(90.0, false) == "S", "Accuracy == 90%% deve gerar Rank S")
	h.expect(RhythmJudge.compute_rank(80.0, false) == "A", "Accuracy 75..89%% deve gerar Rank A")
	h.expect(RhythmJudge.compute_rank(60.0, false) == "B", "Accuracy 55..74%% deve gerar Rank B")
	h.expect(RhythmJudge.compute_rank(40.0, false) == "C", "Accuracy < 55%% deve gerar Rank C")
	h.expect(RhythmJudge.compute_rank(99.0, true) == "SHATTERED", "Derrota deve gerar rank SHATTERED independente da accuracy")

	# Valida callbacks do Web Shell (web/js/main.js) para restart limpo e SubmitRunRequest
	var main_js_path: String = ProjectSettings.globalize_path("res://../web/js/main.js")
	var main_js: String = FileAccess.get_file_as_string(main_js_path)
	h.expect(main_js.find("onResonantiaRestartRequested") != -1, "web/js/main.js deve registrar onResonantiaRestartRequested")
	h.expect(main_js.find("audioEngine.play({") != -1, "onResonantiaRestartRequested deve reiniciar via audioEngine.play")
	h.expect(main_js.find("audioEngine.start(") == -1, "web/js/main.js nao deve chamar metodo inexistente audioEngine.start")
	h.expect(main_js.find("__resonantiaLastRunSummary") != -1, "web/js/main.js deve expor window.__resonantiaLastRunSummary")
	h.expect(WebBridge.BRIDGE_VERSION == "2.2", "WebBridge deve estar na versao 2.2 para fechamento pos-resumo")
	h.expect(main_js.find("window.onResonantiaRunSummaryClosed") != -1, "web/js/main.js deve registrar window.onResonantiaRunSummaryClosed")
	var finish_idx: int = main_js.find("window.onResonantiaTrackFinished")
	var closed_idx: int = main_js.find("window.onResonantiaRunSummaryClosed")
	h.expect(finish_idx != -1 and closed_idx > finish_idx, "onResonantiaRunSummaryClosed deve suceder onResonantiaTrackFinished")
	var finish_slice: String = main_js.substr(finish_idx, closed_idx - finish_idx)
	h.expect(finish_slice.find("openPostRun") == -1, "onResonantiaTrackFinished NAO pode abrir openPostRun antes do jogador fechar Vitoria/Derrota")
	h.expect(main_js.find("window.onResonantiaExitRequested") != -1, "web/js/main.js deve registrar window.onResonantiaExitRequested para Esc/Bolinha")


static func _test_overlays_and_restart(tree: SceneTree, h: TestHarness) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/arena/CathedralArena.tscn")
	var arena: CathedralArena = (packed as PackedScene).instantiate() as CathedralArena
	arena.auto_start_audio = false
	tree.root.add_child(arena)

	var k: PrismaticKnight = arena.knight
	k.input_enabled = false
	h.expect(not arena.arena_hud.is_run_summary_visible(), "RunSummaryOverlay deve iniciar oculto")

	# 1. Simula acoes ritmicas + 1 kill + derrota (0 HP) -> abre Game Over e grava JSON 1:1 SubmitRunRequest
	arena.step_manual_clock(0.500, 0.016)
	k.trigger_attack()
	arena.rhythm_judge.register_enemy_defeated("SHARD", 200)
	k.consume_incoming_hit(Vector2.ZERO, 150)

	h.expect(k.is_defeated, "Dano fatal deve derrotar Orfeu")
	h.expect(arena.arena_hud.is_run_summary_visible(), "Derrota deve abrir RunSummaryOverlay automaticamente")
	h.expect(arena.rhythm_clock.is_paused, "Derrota deve pausar RhythmClock")

	# Esc/Pausa nao deve abrir PauseOverlay por cima do RunSummaryOverlay
	arena.toggle_pause_from_input()
	h.expect(not arena.arena_hud.is_pause_visible(), "PauseOverlay nao deve sobrepor RunSummaryOverlay")

	# Valida contrato JSON 1:1 com Java SubmitRunRequest.java (< 16KB)
	var raw_json: String = arena.web_bridge.get_last_run_summary_json()
	h.expect(not raw_json.is_empty() and raw_json.length() < 16384, "Payload run_summary deve existir e ter < 16KB")
	var parsed_var: Variant = JSON.parse_string(raw_json)
	h.expect(parsed_var is Dictionary, "run_summary JSON deve ser um objeto valido")
	if parsed_var is Dictionary:
		var d: Dictionary = parsed_var as Dictionary
		var required_keys: Array[String] = ["score", "accuracy", "maxCombo", "perfectCount", "greatCount", "offBeatCount", "telemetryJson"]
		for key: String in required_keys:
			h.expect(d.has(key), "SubmitRunRequest obrigatorio ausente: %s" % key)
		var tel: Dictionary = d.get("telemetryJson", {}) as Dictionary
		h.expect(str(tel.get("outcome", "")) == "DEFEATED", "telemetryJson.outcome esperado DEFEATED")
		h.expect(str(tel.get("rank", "")) == "SHATTERED", "telemetryJson.rank esperado SHATTERED")
		h.expect(int(tel.get("shardsDefeated", 0)) == 1, "telemetryJson.shardsDefeated esperado 1")

	# 2. Restart limpa overlay, restaura 100 HP e zera inimigos
	arena.start_playback()
	h.expect(not arena.arena_hud.is_run_summary_visible(), "start_playback deve ocultar RunSummaryOverlay")
	h.expect(k.current_hp == PrismaticKnight.MAX_HP and not k.is_defeated, "Restart deve restaurar HP cheio")

	# 2b. Botao R e Triangulo (JOY_BUTTON_Y) reiniciam imediatamente sem abrir score modal
	var r_ev: InputEventKey = InputEventKey.new()
	r_ev.pressed = true
	r_ev.keycode = KEY_R
	arena._input(r_ev)
	h.expect(not arena.arena_hud.is_run_summary_visible(), "[R] deve reiniciar e fechar RunSummaryOverlay")
	h.expect(k.current_hp == PrismaticKnight.MAX_HP and not k.is_defeated, "[R] deve restaurar HP cheio")
	h.expect(not arena.web_bridge.is_summary_closed_notified(), "[R] nao pode abrir modal de registro de score")

	k.consume_incoming_hit(Vector2.ZERO, 150)
	h.expect(arena.arena_hud.is_run_summary_visible(), "Segunda derrota deve reabrir RunSummaryOverlay")
	var tri_ev: InputEventJoypadButton = InputEventJoypadButton.new()
	tri_ev.pressed = true
	tri_ev.button_index = JOY_BUTTON_Y
	arena._input(tri_ev)
	h.expect(not arena.arena_hud.is_run_summary_visible(), "Triangulo (JOY_BUTTON_Y) deve reiniciar")
	h.expect(not arena.web_bridge.is_summary_closed_notified(), "Triangulo nao pode abrir modal de score")

	# 2c. ESC e Bolinha (JOY_BUTTON_B) saem para estado inativo sem abrir modal de score
	k.consume_incoming_hit(Vector2.ZERO, 150)
	h.expect(arena.arena_hud.is_run_summary_visible(), "Terceira derrota deve reabrir RunSummaryOverlay")
	var esc_ev: InputEventKey = InputEventKey.new()
	esc_ev.pressed = true
	esc_ev.keycode = KEY_ESCAPE
	arena._input(esc_ev)
	h.expect(not arena.arena_hud.is_run_summary_visible(), "[ESC] deve sair e fechar RunSummaryOverlay")
	h.expect(k.current_hp == PrismaticKnight.MAX_HP and not k.is_defeated, "[ESC] deve limpar derrota ao sair")
	h.expect(not arena.rhythm_clock.is_actively_playing(), "[ESC] ao sair deve parar reproducao")
	h.expect(not arena.web_bridge.is_summary_closed_notified(), "[ESC] nao pode abrir modal de score ao sair")

	arena.start_playback()
	k.consume_incoming_hit(Vector2.ZERO, 150)
	var circle_ev: InputEventJoypadButton = InputEventJoypadButton.new()
	circle_ev.pressed = true
	circle_ev.button_index = JOY_BUTTON_B
	arena._input(circle_ev)
	h.expect(not arena.arena_hud.is_run_summary_visible(), "Bolinha (JOY_BUTTON_B) deve sair e fechar RunSummaryOverlay")
	h.expect(not arena.web_bridge.is_summary_closed_notified(), "Bolinha nao pode abrir modal de score ao sair")

	# 3. Fluxo de Vitoria (loop_enabled=false atingindo fim da faixa) -> [ENTER] e [X / JOY_BUTTON_A] seguem para score
	arena.start_playback()
	arena.rhythm_clock.loop_enabled = false
	arena.step_manual_clock(0.500, 0.016)
	k.trigger_attack() # 100% PERFECT
	arena.step_manual_clock(16.050, 0.016)
	h.expect(arena.arena_hud.is_run_summary_visible(), "Fim da faixa deve exibir RunSummaryOverlay de vitoria")
	h.expect(not arena.web_bridge.is_summary_closed_notified(), "Fechamento do resumo nao deve disparar antes do usuario confirmar")
	var enter_ev: InputEventKey = InputEventKey.new()
	enter_ev.pressed = true
	enter_ev.keycode = KEY_ENTER
	arena._input(enter_ev)
	h.expect(not arena.arena_hud.is_run_summary_visible(), "[ENTER] deve fechar tela de Vitoria/Derrota")
	h.expect(not arena.arena_hud.is_pause_visible(), "Seguir para score nao deve abrir PauseOverlay")
	h.expect(arena.web_bridge.is_summary_closed_notified(), "[ENTER] deve disparar notify_run_summary_closed() para registrar score")
	h.expect(arena.web_bridge.notify_run_summary_closed() == "", "Segunda chamada a notify_run_summary_closed() deve ser idempotente")

	# Restart direto ([R / Triangulo]) com tela aberta NUNCA deve disparar onResonantiaRunSummaryClosed
	arena.start_playback()
	h.expect(not arena.web_bridge.is_summary_closed_notified(), "start_playback deve limpar estado de summary_closed_notified")

	var win_json: Variant = JSON.parse_string(arena.web_bridge.get_last_run_summary_json())
	if win_json is Dictionary:
		var wtel: Dictionary = (win_json as Dictionary).get("telemetryJson", {}) as Dictionary
		h.expect(str(wtel.get("outcome", "")) == "VICTORY", "Fim da faixa deve registrar outcome=VICTORY")
		h.expect(str(wtel.get("rank", "")) == "S", "100%% accuracy deve registrar rank=S (obtido %s)" % str(wtel.get("rank", "")))

	tree.root.remove_child(arena)
	arena.free()
