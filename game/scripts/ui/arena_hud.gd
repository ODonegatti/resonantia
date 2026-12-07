class_name ArenaHud
extends CanvasLayer

## HUD minimalista in-canvas na estetica Vitral Gotico & Latao (#06060B / #12121A / #D9A441 / #00E5FF)
## + Overlay interativo de PAUSA acionado por Esc / P / Options (PS5 DualSense).

signal resume_requested()
signal restart_requested()
signal toggle_crystal_requested()
signal run_summary_closed()
signal exit_requested()

const COLOR_BG: Color = Color(0.055, 0.055, 0.085, 0.84)
const COLOR_PAUSE_BACKDROP: Color = Color(0.024, 0.024, 0.043, 0.80)
const COLOR_BRASS: Color = Color(0.851, 0.643, 0.255, 0.85)
const COLOR_BRASS_SOFT: Color = Color(0.851, 0.643, 0.255, 0.45)
const COLOR_CYAN: Color = Color(0.0, 0.898, 1.0, 1.0)
const COLOR_AMBER: Color = Color(0.961, 0.620, 0.043, 1.0)
const COLOR_RUBY: Color = Color(0.957, 0.247, 0.369, 1.0)
const COLOR_TEXT: Color = Color(0.94, 0.95, 0.98, 1.0)
const COLOR_MUTED: Color = Color(0.68, 0.72, 0.82, 0.92)

var _score_label: Label = null
var _meta_label: Label = null
var _hp_label: Label = null
var _hp_bar: ProgressBar = null
var _hp_fill_style: StyleBoxFlat = null
var _top_center_vbox: VBoxContainer = null
var _track_progress_panel: PanelContainer = null
var _track_progress_label: Label = null
var _track_progress_bar: TrackProgressBar = null
var _boss_panel: PanelContainer = null
var _boss_title_label: Label = null
var _boss_hp_bar: ProgressBar = null
var _boss_fill_style: StyleBoxFlat = null
var _combo_label: Label = null
var _counts_label: Label = null
var _device_label: Label = null
var _controls_hint_label: Label = null

var _pause_overlay: ColorRect = null
var _pause_stats_label: Label = null
var _btn_resume: Button = null
var _btn_restart: Button = null
var _btn_crystal: Button = null

var _summary_overlay: Control = null
var _summary_backdrop: RunSummaryBackdrop = null
var _summary_stats_style: StyleBoxFlat = null
var _summary_title_label: Label = null
var _summary_subtitle_label: Label = null
var _summary_score_label: Label = null
var _summary_rhythm_label: Label = null
var _summary_combat_label: Label = null
var _btn_summary_restart: Button = null
var _btn_summary_menu: Button = null
var _btn_summary_exit: Button = null
var _summary_restart_style: StyleBoxFlat = null
var _summary_left_gem: ColorRect = null
var _summary_right_gem: ColorRect = null

# Dirty-check cache (impede reshape HarfBuzz/Control layout 60x/s na WASM Single-Thread!)
var _prev_score_text: String = ""
var _prev_meta_text: String = ""
var _prev_hp_text: String = ""
var _prev_hp_val: int = -1
var _prev_hp_max: int = -1
var _prev_hp_dead: int = -1
var _prev_hp_band: int = -1
var _prev_boss_visible: int = -1
var _prev_boss_mode: int = -1
var _prev_boss_title: String = ""
var _prev_boss_hp: int = -1
var _prev_boss_max: int = -1
var _prev_track_bar_visible: int = -1
var _prev_track_progress_label: String = ""
var _prev_combo_text: String = ""
var _prev_combo_state: int = -1
var _prev_counts_text: String = ""
var _prev_device_text: String = ""
var _prev_input_mode: String = ""
var _prev_pause_stats_text: String = ""
var _prev_crystal_state: int = -1


func _ready() -> void:
	layer = 10
	_build_hud_ui()
	_build_pause_overlay()
	_build_run_summary_overlay()
	set_pause_visible(false)
	hide_run_summary()


func set_track_sections(sections_raw: Array, duration_sec: float) -> void:
	if _track_progress_bar != null:
		_track_progress_bar.set_sections(sections_raw, duration_sec)


func is_track_progress_visible() -> bool:
	return _track_progress_panel != null and _track_progress_panel.visible


func update_hud(snapshot: Dictionary) -> void:
	if _score_label == null:
		return

	var score_val: int = int(snapshot.get("score", 0))
	var acc_val: float = float(snapshot.get("accuracy", 0.0))
	var bar_val: int = int(snapshot.get("bar", 1))
	var beat_val: int = int(snapshot.get("beat_in_bar", 1))
	var section_val: String = str(snapshot.get("section", "CALM"))
	var combo_val: int = int(snapshot.get("combo", 0))
	var mult_val: int = int(snapshot.get("multiplier", 1))
	var perf_val: int = int(snapshot.get("perfect_count", 0))
	var great_val: int = int(snapshot.get("great_count", 0))
	var off_val: int = int(snapshot.get("off_beat_count", 0))
	var max_combo_val: int = int(snapshot.get("max_combo", 0))
	var cal_ms: int = int(round(float(snapshot.get("calibration_offset_ms", 0.0))))
	var mode_str: String = str(snapshot.get("input_mode", InputBindings.MODE_KEYBOARD_MOUSE))
	var crystal_on: bool = bool(snapshot.get("training_crystal_enabled", true))
	var player_hp: int = int(snapshot.get("player_hp", PrismaticKnight.MAX_HP))
	var player_max_hp: int = maxi(1, int(snapshot.get("player_max_hp", PrismaticKnight.MAX_HP)))
	var enemies_killed: int = int(snapshot.get("enemies_defeated", 0))
	var boss_active: bool = bool(snapshot.get("boss_active", false))
	var boss_hp: int = int(snapshot.get("boss_hp", 0))
	var boss_max_hp: int = maxi(1, int(snapshot.get("boss_max_hp", 1000)))
	var boss_phase_txt: String = str(snapshot.get("boss_phase", "CALM"))
	var boss_eta_sec: float = float(snapshot.get("boss_eta_sec", -1.0))
	var boss_total_sec: float = maxf(1.0, float(snapshot.get("boss_arrival_total_sec", 8.0)))
	var victory_pending: bool = bool(snapshot.get("victory_pending", false))
	var track_mode: String = str(snapshot.get("track_mode", "SPIKE_LOOP"))
	var is_full_track: bool = track_mode == "FULL_TRACK"
	var song_time_sec: float = maxf(0.0, float(snapshot.get("song_time_sec", 0.0)))
	var track_duration_sec: float = maxf(0.1, float(snapshot.get("track_duration_sec", 16.0)))
	var track_progress_norm: float = clampf(float(snapshot.get("track_progress_norm", song_time_sec / track_duration_sec)), 0.0, 1.0)
	var boss_shatter_banner: bool = bool(snapshot.get("boss_shatter_banner_active", false))

	var next_score: String = "%06d" % score_val
	if next_score != _prev_score_text:
		_prev_score_text = next_score
		_score_label.text = next_score

	var next_meta: String = "ACC %.1f%%  |  BAR %d.%d  |  %s" % [acc_val, bar_val, beat_val, section_val]
	if next_meta != _prev_meta_text:
		_prev_meta_text = next_meta
		_meta_label.text = next_meta

	if _hp_bar != null and _hp_label != null:
		if player_max_hp != _prev_hp_max:
			_prev_hp_max = player_max_hp
			_hp_bar.max_value = float(player_max_hp)
		if player_hp != _prev_hp_val:
			_prev_hp_val = player_hp
			_hp_bar.value = float(player_hp)
		var is_dead_hud: bool = bool(snapshot.get("player_defeated", false)) or player_hp <= 0
		var dead_code: int = 1 if is_dead_hud else 0
		var next_hp_text: String = ("ORFEU HP  0 / %d   •   FALHOU" % player_max_hp) if is_dead_hud else ("ORFEU HP  %d / %d   •   KILLS: %d" % [player_hp, player_max_hp, enemies_killed])
		if next_hp_text != _prev_hp_text:
			_prev_hp_text = next_hp_text
			_hp_label.text = next_hp_text
		if dead_code != _prev_hp_dead:
			_prev_hp_dead = dead_code
			_hp_label.add_theme_color_override("font_color", COLOR_RUBY if is_dead_hud else COLOR_CYAN)
		if _hp_fill_style != null:
			var hp_ratio: float = float(player_hp) / float(player_max_hp)
			var hp_band: int = 0 if hp_ratio <= 0.25 else (1 if hp_ratio <= 0.50 else 2)
			if hp_band != _prev_hp_band:
				_prev_hp_band = hp_band
				_hp_fill_style.bg_color = COLOR_RUBY if hp_band == 0 else (COLOR_AMBER if hp_band == 1 else COLOR_CYAN)

	if _track_progress_panel != null:
		var track_vis_code: int = 1 if is_full_track else 0
		if track_vis_code != _prev_track_bar_visible:
			_prev_track_bar_visible = track_vis_code
			_track_progress_panel.visible = is_full_track
		if is_full_track:
			var cur_fmt: String = _format_mm_ss(song_time_sec)
			var dur_fmt: String = _format_mm_ss(track_duration_sec)
			var next_prog_lbl: String = "%s / %s   •   %s   •   SOBREVIVA ATE O FIM" % [cur_fmt, dur_fmt, section_val]
			if next_prog_lbl != _prev_track_progress_label:
				_prev_track_progress_label = next_prog_lbl
				_track_progress_label.text = next_prog_lbl
			if _track_progress_bar != null:
				_track_progress_bar.set_progress(track_progress_norm)

	if _boss_panel != null:
		# Modo 2 = Boss ativo, Modo 4 = Bonus de Estilhaco do Boss em FULL_TRACK, Modo 3 = Celebracao Vitoria (SPIKE_LOOP), Modo 1 = ETA (SPIKE_LOOP), Modo 0 = Oculto
		var obj_mode: int = 0
		if boss_active:
			obj_mode = 2
		elif is_full_track:
			obj_mode = 4 if boss_shatter_banner else 0
		else:
			obj_mode = 3 if victory_pending else (1 if boss_eta_sec >= 0.0 else 0)
		var panel_vis: int = 1 if obj_mode > 0 else 0
		if panel_vis != _prev_boss_visible:
			_prev_boss_visible = panel_vis
			_boss_panel.visible = obj_mode > 0
		if obj_mode > 0 and _boss_hp_bar != null and _boss_title_label != null:
			if obj_mode != _prev_boss_mode:
				_prev_boss_mode = obj_mode
				if _boss_fill_style != null:
					_boss_fill_style.bg_color = COLOR_RUBY if obj_mode == 2 else (COLOR_CYAN if (obj_mode == 3 or obj_mode == 4) else COLOR_BRASS)
				_boss_title_label.add_theme_color_override("font_color", COLOR_AMBER if obj_mode == 2 else (COLOR_CYAN if (obj_mode == 3 or obj_mode == 4) else COLOR_TEXT))
			if obj_mode == 2:
				if boss_max_hp != _prev_boss_max:
					_prev_boss_max = boss_max_hp
					_boss_hp_bar.max_value = float(boss_max_hp)
				if boss_hp != _prev_boss_hp:
					_prev_boss_hp = boss_hp
					_boss_hp_bar.value = float(boss_hp)
				var boss_prefix: String = "SERAFIM DA ROSACEA" if is_full_track else "OBJETIVO: DERROTE O SERAFIM"
				var next_boss_title: String = "%s  //  %s  (%d / %d)" % [boss_prefix, boss_phase_txt, boss_hp, boss_max_hp]
				if next_boss_title != _prev_boss_title:
					_prev_boss_title = next_boss_title
					_boss_title_label.text = next_boss_title
			elif obj_mode == 4:
				if _prev_boss_max != 100:
					_prev_boss_max = 100
					_boss_hp_bar.max_value = 100.0
				if _prev_boss_hp != 100:
					_prev_boss_hp = 100
					_boss_hp_bar.value = 100.0
				var bonus_title: String = "SERAFIM ESTILHACADO!  //  +%d BOSS SHATTER BONUS!" % RhythmJudge.BOSS_SHATTER_BONUS
				if bonus_title != _prev_boss_title:
					_prev_boss_title = bonus_title
					_boss_title_label.text = bonus_title
			elif obj_mode == 3:
				if _prev_boss_max != 100:
					_prev_boss_max = 100
					_boss_hp_bar.max_value = 100.0
				if _prev_boss_hp != 100:
					_prev_boss_hp = 100
					_boss_hp_bar.value = 100.0
				var win_title: String = "SERAFIM ESTILHACADO!  //  VITORIA!"
				if win_title != _prev_boss_title:
					_prev_boss_title = win_title
					_boss_title_label.text = win_title
			else:
				var eta_ceil: int = int(ceil(boss_eta_sec))
				var prog_pct: int = clampi(int(round(((boss_total_sec - boss_eta_sec) / boss_total_sec) * 100.0)), 0, 100)
				if _prev_boss_max != 100:
					_prev_boss_max = 100
					_boss_hp_bar.max_value = 100.0
				if prog_pct != _prev_boss_hp:
					_prev_boss_hp = prog_pct
					_boss_hp_bar.value = float(prog_pct)
				var eta_title: String = "OBJETIVO: DERROTE O SERAFIM  •  CHEGA EM %ds" % eta_ceil if eta_ceil > 0 else "OBJETIVO: DERROTE O SERAFIM DA ROSACEA!"
				if eta_title != _prev_boss_title:
					_prev_boss_title = eta_title
					_boss_title_label.text = eta_title

	var next_combo_text: String = ("%d COMBO  (x%d)" % [combo_val, mult_val]) if combo_val > 0 else "READY  (x1)"
	if next_combo_text != _prev_combo_text:
		_prev_combo_text = next_combo_text
		_combo_label.text = next_combo_text
	var combo_state: int = 2 if (combo_val > 0 and mult_val >= 2) else (1 if combo_val > 0 else 0)
	if combo_state != _prev_combo_state:
		_prev_combo_state = combo_state
		_combo_label.add_theme_color_override("font_color", COLOR_CYAN if combo_state == 2 else (COLOR_TEXT if combo_state == 1 else COLOR_MUTED))

	var next_counts: String = "P:%d  G:%d  OFF:%d  |  OFFSET %+dms" % [perf_val, great_val, off_val, cal_ms]
	if next_counts != _prev_counts_text:
		_prev_counts_text = next_counts
		_counts_label.text = next_counts

	var crystal_tag: String = "CRYSTAL: ON" if crystal_on else "CRYSTAL: OFF"
	var next_device: String = "%s  •  %s" % [mode_str, crystal_tag]
	if next_device != _prev_device_text:
		_prev_device_text = next_device
		_device_label.text = next_device

	if mode_str != _prev_input_mode:
		_prev_input_mode = mode_str
		if mode_str == InputBindings.MODE_GAMEPAD:
			_controls_hint_label.text = "[L-Stick] Move   [Square] Strike   [X] Dash\n[Circle] Guard / Parry   [Triangle] Crystal   [Options] Pause"
		else:
			_controls_hint_label.text = "[WASD] Move   [LMB/J] Strike   [Space/Shift] Dash\n[RMB/E] Guard / Parry   [T] Crystal   [Esc/P] Pause"

	if _pause_stats_label != null and _pause_overlay != null and _pause_overlay.visible:
		var next_pause_stats: String = (
			"SCORE: %d   |   MAX COMBO: %d   |   ACCURACY: %.1f%%\n"
			+ "PERFECT: %d   •   GREAT: %d   •   OFF-BEAT: %d   •   OFFSET: %+dms"
		) % [score_val, max_combo_val, acc_val, perf_val, great_val, off_val, cal_ms]
		if next_pause_stats != _prev_pause_stats_text:
			_prev_pause_stats_text = next_pause_stats
			_pause_stats_label.text = next_pause_stats

	var crystal_code: int = 1 if crystal_on else 0
	if _btn_crystal != null and crystal_code != _prev_crystal_state:
		_prev_crystal_state = crystal_code
		_btn_crystal.text = "TRAINING CRYSTAL: %s" % ("ON" if crystal_on else "OFF")


func set_pause_visible(is_visible: bool) -> void:
	if _pause_overlay == null:
		return
	_pause_overlay.visible = is_visible
	if is_visible and _btn_resume != null:
		_btn_resume.grab_focus()


func is_pause_visible() -> bool:
	return _pause_overlay != null and _pause_overlay.visible


func show_run_summary(summary: Dictionary, defeated: bool = false) -> void:
	if _summary_overlay == null:
		return
	set_pause_visible(false)

	var score_val: int = int(summary.get("score", 0))
	var acc_val: float = float(summary.get("accuracy", 0.0))
	var max_combo_val: int = int(summary.get("maxCombo", 0))
	var perf_val: int = int(summary.get("perfectCount", 0))
	var great_val: int = int(summary.get("greatCount", 0))
	var off_val: int = int(summary.get("offBeatCount", 0))
	var tel_raw: Variant = summary.get("telemetryJson", {})
	var tel: Dictionary = tel_raw as Dictionary if tel_raw is Dictionary else {}
	var rank_str: String = str(tel.get("rank", RhythmJudge.compute_rank(acc_val, defeated)))
	var mean_ms: float = float(tel.get("meanOffsetMs", 0.0))
	var kills_total: int = int(tel.get("enemiesDefeated", 0))
	var shards_k: int = int(tel.get("shardsDefeated", 0))
	var prismas_k: int = int(tel.get("prismasDefeated", 0))
	var seraph_k: int = int(tel.get("seraphDefeated", 0))
	var boss_bonus: int = int(tel.get("bossShatterBonus", 0))
	var parries_val: int = int(tel.get("perfectParries", 0))
	var reflects_val: int = int(tel.get("projectilesReflected", 0))
	var rem_hp: int = int(tel.get("remainingHp", 0 if defeated else PrismaticKnight.MAX_HP))

	if _summary_backdrop != null:
		_summary_backdrop.set_defeat_mode(defeated)

	var accent_col: Color = COLOR_RUBY if defeated else (COLOR_CYAN if rank_str == "S" else (Color(0.063, 0.725, 0.506, 1.0) if rank_str == "A" else COLOR_AMBER))
	if _summary_stats_style != null:
		_summary_stats_style.border_color = Color(accent_col.r, accent_col.g, accent_col.b, 0.55)
	if _summary_left_gem != null:
		_summary_left_gem.color = accent_col
	if _summary_right_gem != null:
		_summary_right_gem.color = accent_col

	_summary_title_label.text = "FORA DA BATIDA!" if defeated else "RESSONANCIA COMPLETA!"
	_summary_title_label.add_theme_color_override("font_color", Color(0.98, 0.24, 0.30, 1.0) if defeated else accent_col)
	_summary_title_label.add_theme_color_override("font_shadow_color", Color(0.32, 0.02, 0.06, 0.92) if defeated else Color(0.02, 0.16, 0.28, 0.92))

	_summary_subtitle_label.text = "// GAME OVER //" if defeated else ("// RANK %s  •  VITORIA //" % rank_str)
	_summary_subtitle_label.add_theme_color_override("font_color", Color(0.95, 0.92, 0.92, 0.95) if defeated else COLOR_BRASS)

	_summary_score_label.text = "SCORE %06d   |   ACCURACY %.1f%%   |   MAX COMBO %d" % [score_val, acc_val, max_combo_val]
	_summary_rhythm_label.text = "PERFECT %d   •   GREAT %d   •   OFF-BEAT %d   •   OFFSET %+.1fms" % [perf_val, great_val, off_val, mean_ms]
	var bonus_suffix: String = ("   •   BOSS BONUS +%d" % boss_bonus) if boss_bonus > 0 else ""
	_summary_combat_label.text = (
		"ESTILHACADOS: %d  (Shard %d / Prisma %d / Serafim %d)%s   •   PARRIES: %d   •   REFLECTS: %d   •   HP: %d/%d"
	) % [kills_total, shards_k, prismas_k, seraph_k, bonus_suffix, parries_val, reflects_val, rem_hp, PrismaticKnight.MAX_HP]

	_btn_summary_menu.text = "[ENTER / X]  CONTINUAR / REGISTRAR SCORE"
	_btn_summary_restart.text = "[R / TRIANGULO]  TENTAR NOVAMENTE" if defeated else "[R / TRIANGULO]  JOGAR NOVAMENTE"
	if _btn_summary_exit != null:
		_btn_summary_exit.text = "[ESC / BOLINHA]  SAIR"
	_summary_overlay.visible = true


func hide_run_summary() -> void:
	if _summary_overlay != null:
		_summary_overlay.visible = false


func dismiss_run_summary(open_pause_menu: bool = false) -> void:
	if not is_run_summary_visible():
		return
	hide_run_summary()
	set_pause_visible(open_pause_menu)
	run_summary_closed.emit()


func request_exit_from_summary() -> void:
	if not is_run_summary_visible():
		return
	hide_run_summary()
	set_pause_visible(false)
	exit_requested.emit()


func is_run_summary_visible() -> bool:
	return _summary_overlay != null and _summary_overlay.visible


func _build_hud_ui() -> void:
	var root_ctrl: Control = Control.new()
	root_ctrl.name = "HudRoot"
	root_ctrl.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root_ctrl)

	# Painel Superior Esquerdo: Score + Accuracy/Bar/Section
	var left_panel: PanelContainer = _make_card_panel()
	left_panel.position = Vector2(22.0, 18.0)
	left_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_ctrl.add_child(left_panel)

	var left_box: VBoxContainer = VBoxContainer.new()
	left_box.add_theme_constant_override("separation", 2)
	left_panel.add_child(left_box)

	var score_caption: Label = _make_label("RESONANCE SCORE", 11, COLOR_BRASS)
	_score_label = _make_label("000000", 26, COLOR_TEXT)
	_meta_label = _make_label("ACC 0.0%  |  BAR 1.1  |  CALM", 12, COLOR_MUTED)
	_hp_label = _make_label("ORFEU HP  100 / 100   •   KILLS: 0", 11, COLOR_CYAN)
	_hp_bar = ProgressBar.new()
	_hp_bar.custom_minimum_size = Vector2(246.0, 10.0)
	_hp_bar.max_value = 100.0
	_hp_bar.value = 100.0
	_hp_bar.show_percentage = false
	var hp_bg: StyleBoxFlat = StyleBoxFlat.new()
	hp_bg.bg_color = Color(0.08, 0.08, 0.14, 0.95)
	hp_bg.border_color = COLOR_BRASS_SOFT
	hp_bg.set_border_width_all(1)
	hp_bg.set_corner_radius_all(2)
	_hp_fill_style = StyleBoxFlat.new()
	_hp_fill_style.bg_color = COLOR_CYAN
	_hp_fill_style.set_corner_radius_all(1)
	_hp_bar.add_theme_stylebox_override("background", hp_bg)
	_hp_bar.add_theme_stylebox_override("fill", _hp_fill_style)
	left_box.add_child(score_caption)
	left_box.add_child(_score_label)
	left_box.add_child(_meta_label)
	left_box.add_child(_hp_label)
	left_box.add_child(_hp_bar)

	# Coluna Superior Central: Barra de Progresso Musical (FULL_TRACK) + Painel Monumental do Boss Serafim
	_top_center_vbox = VBoxContainer.new()
	_top_center_vbox.position = Vector2(410.0, 18.0)
	_top_center_vbox.custom_minimum_size = Vector2(460.0, 0.0)
	_top_center_vbox.add_theme_constant_override("separation", 6)
	_top_center_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_ctrl.add_child(_top_center_vbox)

	_track_progress_panel = _make_card_panel(5, 16)
	_track_progress_panel.custom_minimum_size = Vector2(460.0, 0.0)
	_track_progress_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_track_progress_panel.visible = false
	_top_center_vbox.add_child(_track_progress_panel)

	var prog_box: VBoxContainer = VBoxContainer.new()
	prog_box.add_theme_constant_override("separation", 4)
	_track_progress_panel.add_child(prog_box)
	_track_progress_label = _make_label("00:00 / 00:00   •   CALM   •   SOBREVIVA ATE O FIM", 11, COLOR_TEXT)
	_track_progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_track_progress_bar = TrackProgressBar.new()
	prog_box.add_child(_track_progress_label)
	prog_box.add_child(_track_progress_bar)

	_boss_panel = _make_card_panel(6, 16)
	_boss_panel.custom_minimum_size = Vector2(460.0, 0.0)
	_boss_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_panel.visible = false
	_top_center_vbox.add_child(_boss_panel)

	var boss_box: VBoxContainer = VBoxContainer.new()
	boss_box.add_theme_constant_override("separation", 4)
	_boss_panel.add_child(boss_box)
	_boss_title_label = _make_label("SERAFIM DA ROSACEA", 12, COLOR_AMBER)
	_boss_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_boss_hp_bar = ProgressBar.new()
	_boss_hp_bar.custom_minimum_size = Vector2(428.0, 12.0)
	_boss_hp_bar.max_value = 1000.0
	_boss_hp_bar.value = 1000.0
	_boss_hp_bar.show_percentage = false
	var boss_bg: StyleBoxFlat = hp_bg.duplicate() as StyleBoxFlat
	_boss_fill_style = StyleBoxFlat.new()
	_boss_fill_style.bg_color = COLOR_RUBY
	_boss_fill_style.set_corner_radius_all(1)
	_boss_hp_bar.add_theme_stylebox_override("background", boss_bg)
	_boss_hp_bar.add_theme_stylebox_override("fill", _boss_fill_style)
	boss_box.add_child(_boss_title_label)
	boss_box.add_child(_boss_hp_bar)

	# Painel Superior Direito: Combo + Contadores + Dispositivo
	var right_panel: PanelContainer = _make_card_panel()
	right_panel.position = Vector2(936.0, 18.0)
	right_panel.custom_minimum_size = Vector2(322.0, 0.0)
	right_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_ctrl.add_child(right_panel)

	var right_box: VBoxContainer = VBoxContainer.new()
	right_box.add_theme_constant_override("separation", 2)
	right_panel.add_child(right_box)

	_combo_label = _make_label("READY  (x1)", 22, COLOR_CYAN)
	_combo_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_counts_label = _make_label("P:0  G:0  OFF:0  |  OFFSET +0ms", 12, COLOR_MUTED)
	_counts_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_device_label = _make_label("KEYBOARD+MOUSE  •  CRYSTAL: ON", 11, COLOR_BRASS)
	_device_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	right_box.add_child(_combo_label)
	right_box.add_child(_counts_label)
	right_box.add_child(_device_label)

	# Legenda discreta de controles em 2 linhas no canto inferior esquerdo (sem sobrepor a barra ritmica central)
	_controls_hint_label = _make_label(
		"[WASD] Move   [LMB/J] Strike   [Space/Shift] Dash\n[RMB/E] Guard / Parry   [T] Crystal   [Esc/P] Pause",
		11,
		Color(0.76, 0.80, 0.88, 0.78)
	)
	_controls_hint_label.position = Vector2(22.0, 668.0)
	_controls_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_ctrl.add_child(_controls_hint_label)


func _build_pause_overlay() -> void:
	_pause_overlay = ColorRect.new()
	_pause_overlay.name = "PauseOverlay"
	_pause_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.color = COLOR_PAUSE_BACKDROP
	_pause_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_pause_overlay)

	var center_box: CenterContainer = CenterContainer.new()
	center_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pause_overlay.add_child(center_box)

	var card: PanelContainer = _make_card_panel(18, 28)
	card.custom_minimum_size = Vector2(460.0, 0.0)
	center_box.add_child(card)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	card.add_child(vbox)

	var title: Label = _make_label("RESONANTIA  //  PAUSED", 24, COLOR_BRASS)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	_pause_stats_label = _make_label("SCORE: 0", 13, COLOR_TEXT)
	_pause_stats_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_pause_stats_label)

	_btn_resume = _make_button("RESUME  (ESC / P / OPTIONS)")
	_btn_restart = _make_button("RESTART TRACK")
	_btn_crystal = _make_button("TRAINING CRYSTAL: ON")

	_btn_resume.pressed.connect(func() -> void:
		resume_requested.emit()
	)
	_btn_restart.pressed.connect(func() -> void:
		restart_requested.emit()
	)
	_btn_crystal.pressed.connect(func() -> void:
		toggle_crystal_requested.emit()
	)

	vbox.add_child(_btn_resume)
	vbox.add_child(_btn_restart)
	vbox.add_child(_btn_crystal)


func _build_run_summary_overlay() -> void:
	# Layout fiel a docs/design-refs/concept-art-game-over.jpg:
	# fundo translucido rubi/ciano + titulo monumental direto sobre a Catedral + botoes com gemas laterais
	_summary_overlay = Control.new()
	_summary_overlay.name = "RunSummaryOverlay"
	_summary_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_summary_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_summary_overlay)

	_summary_backdrop = RunSummaryBackdrop.new()
	_summary_backdrop.name = "RunSummaryBackdrop"
	_summary_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_summary_overlay.add_child(_summary_backdrop)

	var center_box: CenterContainer = CenterContainer.new()
	center_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_summary_overlay.add_child(center_box)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.custom_minimum_size = Vector2(760.0, 0.0)
	vbox.add_theme_constant_override("separation", 14)
	center_box.add_child(vbox)

	# 1. Titulo Monumental Gotico ("FORA DA BATIDA!" / "RESSONANCIA COMPLETA!")
	_summary_title_label = _make_label("FORA DA BATIDA!", 64, COLOR_RUBY)
	_summary_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_title_label.add_theme_color_override("font_outline_color", Color(0.024, 0.014, 0.032, 0.98))
	_summary_title_label.add_theme_constant_override("outline_size", 10)
	_summary_title_label.add_theme_color_override("font_shadow_color", Color(0.32, 0.02, 0.06, 0.92))
	_summary_title_label.add_theme_constant_override("shadow_offset_x", 0)
	_summary_title_label.add_theme_constant_override("shadow_offset_y", 5)
	_summary_title_label.add_theme_constant_override("shadow_outline_size", 12)
	vbox.add_child(_summary_title_label)

	# 2. Subtitulo estilizado ("// GAME OVER //" ou "// RANK S • VITORIA //")
	_summary_subtitle_label = _make_label("// GAME OVER //", 22, COLOR_TEXT)
	_summary_subtitle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_subtitle_label.add_theme_color_override("font_outline_color", Color(0.02, 0.02, 0.04, 0.95))
	_summary_subtitle_label.add_theme_constant_override("outline_size", 4)
	vbox.add_child(_summary_subtitle_label)

	# 3. Faixa compacta e translucida de telemetria da run (nao tampa a catedral!)
	var stats_panel: PanelContainer = PanelContainer.new()
	_summary_stats_style = StyleBoxFlat.new()
	_summary_stats_style.bg_color = Color(0.032, 0.026, 0.052, 0.72)
	_summary_stats_style.border_color = Color(COLOR_RUBY.r, COLOR_RUBY.g, COLOR_RUBY.b, 0.55)
	_summary_stats_style.set_border_width_all(1)
	_summary_stats_style.set_corner_radius_all(3)
	_summary_stats_style.content_margin_left = 20
	_summary_stats_style.content_margin_right = 20
	_summary_stats_style.content_margin_top = 10
	_summary_stats_style.content_margin_bottom = 10
	stats_panel.add_theme_stylebox_override("panel", _summary_stats_style)
	vbox.add_child(stats_panel)

	var stats_vbox: VBoxContainer = VBoxContainer.new()
	stats_vbox.add_theme_constant_override("separation", 4)
	stats_panel.add_child(stats_vbox)

	_summary_score_label = _make_label("SCORE 000000", 15, COLOR_TEXT)
	_summary_score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_rhythm_label = _make_label("PERFECT 0", 12, COLOR_MUTED)
	_summary_rhythm_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_summary_combat_label = _make_label("ESTILHACADOS: 0", 12, COLOR_BRASS)
	_summary_combat_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stats_vbox.add_child(_summary_score_label)
	stats_vbox.add_child(_summary_rhythm_label)
	stats_vbox.add_child(_summary_combat_label)

	# 4. Botoes goticos centralizados com gemas laterais de diamante (concept-art-game-over.jpg)
	var btn_center_1: CenterContainer = CenterContainer.new()
	vbox.add_child(btn_center_1)
	var primary_row: HBoxContainer = HBoxContainer.new()
	primary_row.add_theme_constant_override("separation", 0)
	primary_row.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_center_1.add_child(primary_row)

	var left_wrap: Control = _make_diamond_gem_holder(COLOR_RUBY, true)
	var right_wrap: Control = _make_diamond_gem_holder(COLOR_RUBY, false)
	_btn_summary_menu = _make_gothic_action_button("[ENTER / X]  CONTINUAR / REGISTRAR SCORE", true)
	_btn_summary_menu.focus_mode = Control.FOCUS_NONE
	_btn_summary_menu.pressed.connect(func() -> void:
		dismiss_run_summary(false)
	)
	primary_row.add_child(left_wrap)
	primary_row.add_child(_btn_summary_menu)
	primary_row.add_child(right_wrap)

	var btn_center_2: CenterContainer = CenterContainer.new()
	vbox.add_child(btn_center_2)
	var secondary_row: HBoxContainer = HBoxContainer.new()
	secondary_row.add_theme_constant_override("separation", 12)
	secondary_row.alignment = BoxContainer.ALIGNMENT_CENTER
	btn_center_2.add_child(secondary_row)

	_btn_summary_restart = _make_gothic_action_button("[R / TRIANGULO]  TENTAR NOVAMENTE", false)
	_btn_summary_restart.custom_minimum_size = Vector2(268.0, 44.0)
	_btn_summary_restart.focus_mode = Control.FOCUS_NONE
	_btn_summary_restart.pressed.connect(func() -> void:
		restart_requested.emit()
	)
	secondary_row.add_child(_btn_summary_restart)

	_btn_summary_exit = _make_gothic_action_button("[ESC / BOLINHA]  SAIR", false)
	_btn_summary_exit.custom_minimum_size = Vector2(204.0, 44.0)
	_btn_summary_exit.focus_mode = Control.FOCUS_NONE
	_btn_summary_exit.pressed.connect(func() -> void:
		request_exit_from_summary()
	)
	secondary_row.add_child(_btn_summary_exit)


func _make_diamond_gem_holder(col: Color, is_left: bool) -> Control:
	var holder: Control = Control.new()
	holder.custom_minimum_size = Vector2(20.0, 20.0)
	holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var gem: ColorRect = ColorRect.new()
	gem.position = Vector2(5.0, 5.0)
	gem.size = Vector2(10.0, 10.0)
	gem.pivot_offset = Vector2(5.0, 5.0)
	gem.rotation_degrees = 45.0
	gem.color = col
	gem.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(gem)
	if is_left:
		_summary_left_gem = gem
	else:
		_summary_right_gem = gem
	return holder


func _make_gothic_action_button(text_val: String, is_primary: bool) -> Button:
	var btn: Button = Button.new()
	btn.text = text_val
	btn.custom_minimum_size = Vector2(400.0, 50.0 if is_primary else 44.0)
	btn.add_theme_font_size_override("font_size", 16 if is_primary else 14)
	btn.add_theme_color_override("font_color", Color(0.98, 0.94, 0.86, 1.0) if is_primary else Color(0.84, 0.82, 0.86, 0.92))
	btn.add_theme_color_override("font_focus_color", Color(1.0, 0.96, 0.82, 1.0))
	btn.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.82, 1.0))

	var normal: StyleBoxFlat = StyleBoxFlat.new()
	normal.bg_color = Color(0.11, 0.045, 0.068, 0.90) if is_primary else Color(0.065, 0.055, 0.088, 0.86)
	normal.border_color = COLOR_BRASS if is_primary else COLOR_BRASS_SOFT
	normal.set_border_width_all(2 if is_primary else 1)
	normal.set_corner_radius_all(2)

	var focused: StyleBoxFlat = normal.duplicate() as StyleBoxFlat
	focused.bg_color = Color(0.20, 0.065, 0.095, 0.96) if is_primary else Color(0.11, 0.095, 0.145, 0.94)
	focused.border_color = Color(0.98, 0.84, 0.50, 1.0)
	focused.set_border_width_all(2)

	if is_primary:
		_summary_restart_style = normal
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", focused)
	btn.add_theme_stylebox_override("focus", focused)
	btn.add_theme_stylebox_override("pressed", focused)
	return btn


func _make_card_panel(pad_v: int = 8, pad_h: int = 14) -> PanelContainer:
	var panel: PanelContainer = PanelContainer.new()
	var style: StyleBoxFlat = StyleBoxFlat.new()
	style.bg_color = COLOR_BG
	style.border_color = COLOR_BRASS_SOFT
	style.set_border_width_all(1)
	style.set_corner_radius_all(3)
	style.content_margin_left = pad_h
	style.content_margin_right = pad_h
	style.content_margin_top = pad_v
	style.content_margin_bottom = pad_v
	panel.add_theme_stylebox_override("panel", style)
	return panel


func _make_label(text_val: String, size_px: int, color_val: Color) -> Label:
	var lbl: Label = Label.new()
	lbl.text = text_val
	lbl.add_theme_font_size_override("font_size", size_px)
	lbl.add_theme_color_override("font_color", color_val)
	return lbl


func _make_button(text_val: String) -> Button:
	var btn: Button = Button.new()
	btn.text = text_val
	btn.custom_minimum_size = Vector2(360.0, 40.0)
	btn.add_theme_font_size_override("font_size", 14)
	btn.add_theme_color_override("font_color", COLOR_TEXT)
	btn.add_theme_color_override("font_focus_color", COLOR_CYAN)
	btn.add_theme_color_override("font_hover_color", COLOR_CYAN)

	var normal: StyleBoxFlat = StyleBoxFlat.new()
	normal.bg_color = Color(0.08, 0.08, 0.13, 0.94)
	normal.border_color = COLOR_BRASS
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(2)

	var focused: StyleBoxFlat = normal.duplicate() as StyleBoxFlat
	focused.bg_color = Color(0.11, 0.14, 0.22, 0.98)
	focused.border_color = COLOR_CYAN
	focused.set_border_width_all(2)

	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", focused)
	btn.add_theme_stylebox_override("focus", focused)
	btn.add_theme_stylebox_override("pressed", focused)
	return btn


static func _format_mm_ss(sec_val: float) -> String:
	var total_sec: int = maxi(0, int(floor(sec_val)))
	var mins: int = total_sec / 60
	var secs: int = total_sec % 60
	return "%02d:%02d" % [mins, secs]
