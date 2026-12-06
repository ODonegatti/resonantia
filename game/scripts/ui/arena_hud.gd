class_name ArenaHud
extends CanvasLayer

## HUD minimalista in-canvas na estetica Vitral Gotico & Latao (#06060B / #12121A / #D9A441 / #00E5FF)
## + Overlay interativo de PAUSA acionado por Esc / P / Options (PS5 DualSense).

signal resume_requested()
signal restart_requested()
signal toggle_crystal_requested()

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
var _boss_panel: PanelContainer = null
var _boss_title_label: Label = null
var _boss_hp_bar: ProgressBar = null
var _combo_label: Label = null
var _counts_label: Label = null
var _device_label: Label = null
var _controls_hint_label: Label = null

var _pause_overlay: ColorRect = null
var _pause_stats_label: Label = null
var _btn_resume: Button = null
var _btn_restart: Button = null
var _btn_crystal: Button = null

var _summary_overlay: ColorRect = null
var _summary_card_style: StyleBoxFlat = null
var _summary_title_label: Label = null
var _summary_rank_label: Label = null
var _summary_score_label: Label = null
var _summary_rhythm_label: Label = null
var _summary_combat_label: Label = null
var _btn_summary_restart: Button = null


func _ready() -> void:
	layer = 10
	_build_hud_ui()
	_build_pause_overlay()
	_build_run_summary_overlay()
	set_pause_visible(false)
	hide_run_summary()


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

	_score_label.text = "%06d" % score_val
	_meta_label.text = "ACC %.1f%%  |  BAR %d.%d  |  %s" % [acc_val, bar_val, beat_val, section_val]

	if _hp_bar != null and _hp_label != null:
		_hp_bar.max_value = float(player_max_hp)
		_hp_bar.value = float(player_hp)
		_hp_label.text = "ORFEU HP  %d / %d   •   KILLS: %d" % [player_hp, player_max_hp, enemies_killed]
		if _hp_fill_style != null:
			var hp_ratio: float = float(player_hp) / float(player_max_hp)
			_hp_fill_style.bg_color = COLOR_RUBY if hp_ratio <= 0.25 else (COLOR_AMBER if hp_ratio <= 0.50 else COLOR_CYAN)

	if _boss_panel != null:
		_boss_panel.visible = boss_active
		if boss_active and _boss_hp_bar != null and _boss_title_label != null:
			_boss_hp_bar.max_value = float(boss_max_hp)
			_boss_hp_bar.value = float(boss_hp)
			_boss_title_label.text = "SERAFIM DA ROSACEA  //  %s  (%d / %d)" % [boss_phase_txt, boss_hp, boss_max_hp]

	if combo_val > 0:
		_combo_label.text = "%d COMBO  (x%d)" % [combo_val, mult_val]
		_combo_label.add_theme_color_override("font_color", COLOR_CYAN if mult_val >= 2 else COLOR_TEXT)
	else:
		_combo_label.text = "READY  (x1)"
		_combo_label.add_theme_color_override("font_color", COLOR_MUTED)

	_counts_label.text = "P:%d  G:%d  OFF:%d  |  OFFSET %+dms" % [perf_val, great_val, off_val, cal_ms]

	var crystal_tag: String = "CRYSTAL: ON" if crystal_on else "CRYSTAL: OFF"
	_device_label.text = "%s  •  %s" % [mode_str, crystal_tag]

	if mode_str == InputBindings.MODE_GAMEPAD:
		_controls_hint_label.text = "[L-Stick] Move   [Square] Strike   [X] Dash\n[Circle] Guard / Parry   [Triangle] Crystal   [Options] Pause"
	else:
		_controls_hint_label.text = "[WASD] Move   [LMB/J] Strike   [Space/Shift] Dash\n[RMB/E] Guard / Parry   [T] Crystal   [Esc/P] Pause"

	if _pause_stats_label != null:
		_pause_stats_label.text = (
			"SCORE: %d   |   MAX COMBO: %d   |   ACCURACY: %.1f%%\n"
			+ "PERFECT: %d   •   GREAT: %d   •   OFF-BEAT: %d   •   OFFSET: %+dms"
		) % [score_val, max_combo_val, acc_val, perf_val, great_val, off_val, cal_ms]

	if _btn_crystal != null:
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
	var parries_val: int = int(tel.get("perfectParries", 0))
	var reflects_val: int = int(tel.get("projectilesReflected", 0))
	var rem_hp: int = int(tel.get("remainingHp", 0 if defeated else PrismaticKnight.MAX_HP))

	var accent_col: Color = COLOR_RUBY if defeated else (COLOR_CYAN if rank_str == "S" else (Color(0.063, 0.725, 0.506, 1.0) if rank_str == "A" else COLOR_AMBER))
	if _summary_card_style != null:
		_summary_card_style.border_color = accent_col

	_summary_title_label.text = "SHATTERED  //  GAME OVER" if defeated else "RESONANCE COMPLETE"
	_summary_title_label.add_theme_color_override("font_color", COLOR_RUBY if defeated else COLOR_BRASS)

	_summary_rank_label.text = "SHATTERED" if defeated else ("RANK  %s" % rank_str)
	_summary_rank_label.add_theme_color_override("font_color", accent_col)

	_summary_score_label.text = "SCORE: %06d   |   ACCURACY: %.1f%%   |   MAX COMBO: %d" % [score_val, acc_val, max_combo_val]
	_summary_rhythm_label.text = "PERFECT: %d   •   GREAT: %d   •   OFF-BEAT: %d   •   AVG OFFSET: %+.1fms" % [perf_val, great_val, off_val, mean_ms]
	_summary_combat_label.text = (
		"ENEMIES SHATTERED: %d  (Shard %d / Prisma %d / Serafim %d)\n"
		+ "PERFECT PARRIES: %d   •   BOLTS REFLECTED: %d   •   HP: %d/%d"
	) % [kills_total, shards_k, prismas_k, seraph_k, parries_val, reflects_val, rem_hp, PrismaticKnight.MAX_HP]

	_btn_summary_restart.text = "TRY AGAIN  (PLAY AGAIN)" if defeated else "PLAY AGAIN"
	_summary_overlay.visible = true
	_btn_summary_restart.grab_focus()


func hide_run_summary() -> void:
	if _summary_overlay != null:
		_summary_overlay.visible = false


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

	# Painel Superior Central (oculto ate o Boss Serafim da Rosacea entrar na arena)
	_boss_panel = _make_card_panel(6, 16)
	_boss_panel.position = Vector2(410.0, 18.0)
	_boss_panel.custom_minimum_size = Vector2(460.0, 0.0)
	_boss_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_panel.visible = false
	root_ctrl.add_child(_boss_panel)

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
	var boss_fill: StyleBoxFlat = StyleBoxFlat.new()
	boss_fill.bg_color = COLOR_RUBY
	boss_fill.set_corner_radius_all(1)
	_boss_hp_bar.add_theme_stylebox_override("background", boss_bg)
	_boss_hp_bar.add_theme_stylebox_override("fill", boss_fill)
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
	_summary_overlay = ColorRect.new()
	_summary_overlay.name = "RunSummaryOverlay"
	_summary_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_summary_overlay.color = Color(0.018, 0.016, 0.036, 0.88)
	_summary_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_summary_overlay)

	var center_box: CenterContainer = CenterContainer.new()
	center_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_summary_overlay.add_child(center_box)

	var card: PanelContainer = PanelContainer.new()
	card.custom_minimum_size = Vector2(620.0, 0.0)
	_summary_card_style = StyleBoxFlat.new()
	_summary_card_style.bg_color = Color(0.042, 0.042, 0.072, 0.96)
	_summary_card_style.border_color = COLOR_BRASS
	_summary_card_style.set_border_width_all(2)
	_summary_card_style.set_corner_radius_all(4)
	_summary_card_style.content_margin_left = 32
	_summary_card_style.content_margin_right = 32
	_summary_card_style.content_margin_top = 24
	_summary_card_style.content_margin_bottom = 24
	card.add_theme_stylebox_override("panel", _summary_card_style)
	center_box.add_child(card)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	card.add_child(vbox)

	_summary_title_label = _make_label("RESONANCE COMPLETE", 22, COLOR_BRASS)
	_summary_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_summary_title_label)

	_summary_rank_label = _make_label("RANK  S", 42, COLOR_CYAN)
	_summary_rank_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_summary_rank_label)

	_summary_score_label = _make_label("SCORE: 000000", 16, COLOR_TEXT)
	_summary_score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_summary_score_label)

	_summary_rhythm_label = _make_label("PERFECT: 0", 13, COLOR_MUTED)
	_summary_rhythm_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_summary_rhythm_label)

	_summary_combat_label = _make_label("ENEMIES SHATTERED: 0", 13, COLOR_TEXT)
	_summary_combat_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_summary_combat_label)

	_btn_summary_restart = _make_button("PLAY AGAIN")
	_btn_summary_restart.pressed.connect(func() -> void:
		restart_requested.emit()
	)
	vbox.add_child(_btn_summary_restart)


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
