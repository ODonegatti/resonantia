class_name WebBridge
extends Node

## Ponte bidirecional segura v2 entre o Web Shell (HTML/JS) e a cena de arena ativa
## (CathedralArena ou SpikeArena) via JavaScriptBridge.
## Em ambientes desktop/headless (OS.has_feature("web") == false), opera em modo seguro local
## para permitir testes automatizados sem depender do runtime de navegador.

const BRIDGE_GLOBAL_NAME: String = "ResonantiaBridge"
const BRIDGE_VERSION: String = "2.2"

var _arena: Node = null
var _is_web_runtime: bool = false
var _is_registered: bool = false
var _window_js_object: JavaScriptObject = null
var _bridge_js_object: JavaScriptObject = null
var _js_callbacks: Array[JavaScriptObject] = []
var _last_result_json: String = ""
var _last_telemetry_json: String = ""
var _last_run_summary_json: String = ""
var _summary_closed_notified: bool = false
var _last_web_telemetry_push_msec: int = -1000


func bind_arena(arena: Node) -> void:
	_arena = arena
	_is_web_runtime = OS.has_feature("web")
	if _is_web_runtime and not _is_registered:
		_register_web_interface()


func is_web_runtime() -> bool:
	return _is_web_runtime


func is_registered() -> bool:
	return _is_registered


func get_last_result_json() -> String:
	return _last_result_json


func get_last_telemetry_json() -> String:
	return _last_telemetry_json


func get_last_run_summary_json() -> String:
	return _last_run_summary_json


func handle_load_chart(json_text: String, auto_start: bool, loop_override: Variant = null) -> Dictionary:
	if _arena == null or not _arena.has_method("load_chart_from_bridge"):
		return _finalize_result({
			"ok": false,
			"action": "loadChartAndStart" if auto_start else "loadChart",
			"error": "Arena nao inicializada.",
		})

	var result: Dictionary = {}
	if _arena is CathedralArena:
		result = (_arena as CathedralArena).load_chart_from_bridge(json_text, auto_start, loop_override)
	else:
		result = _arena.call("load_chart_from_bridge", json_text, auto_start) as Dictionary
	_finalize_result(result)
	push_telemetry(true)
	return result


func handle_set_loop_enabled(enabled: bool) -> Dictionary:
	if _arena == null:
		return _finalize_result({
			"ok": false,
			"action": "setLoopEnabled",
			"error": "Arena nao inicializada.",
		})
	var applied: bool = enabled
	if _arena.has_method("set_loop_enabled"):
		applied = bool(_arena.call("set_loop_enabled", enabled))
	elif _arena.get("rhythm_clock") is RhythmClock:
		(_arena.get("rhythm_clock") as RhythmClock).set_loop_enabled(enabled)
	var result: Dictionary = {
		"ok": true,
		"action": "setLoopEnabled",
		"loop_enabled": applied,
		"telemetry": _read_arena_telemetry(),
	}
	_finalize_result(result)
	push_telemetry(true)
	return result


func handle_notify_audio_ended() -> Dictionary:
	if _arena == null:
		return _finalize_result({
			"ok": false,
			"action": "notifyAudioEnded",
			"error": "Arena nao inicializada.",
		})
	if _arena.has_method("notify_audio_ended"):
		_arena.call("notify_audio_ended")
	elif _arena.get("rhythm_clock") is RhythmClock:
		(_arena.get("rhythm_clock") as RhythmClock).force_track_finished()
	var result: Dictionary = {
		"ok": true,
		"action": "notifyAudioEnded",
		"telemetry": _read_arena_telemetry(),
	}
	_finalize_result(result)
	push_telemetry(true)
	return result


func handle_playback_command(action: String) -> Dictionary:
	if _arena == null:
		return _finalize_result({
			"ok": false,
			"action": action,
			"error": "Arena nao inicializada.",
		})

	match action:
		"start":
			if _arena.has_method("start_playback"):
				_arena.call("start_playback")
		"stop":
			if _arena.has_method("stop_playback"):
				_arena.call("stop_playback")
		"pause":
			if _arena.has_method("pause_playback"):
				_arena.call("pause_playback")
			elif _arena.has_method("stop_playback"):
				_arena.call("stop_playback")
		"resume":
			if _arena.has_method("resume_playback"):
				_arena.call("resume_playback")
			elif _arena.has_method("start_playback"):
				_arena.call("start_playback")
		"toggle":
			if _arena.has_method("toggle_playback"):
				_arena.call("toggle_playback")
		_:
			return _finalize_result({
				"ok": false,
				"action": action,
				"error": "Comando de playback desconhecido: %s" % action,
			})

	var snapshot: Dictionary = _read_arena_telemetry()
	var result: Dictionary = {
		"ok": true,
		"action": action,
		"playing": bool(snapshot.get("playing", false)),
		"paused": bool(snapshot.get("paused", false)),
		"telemetry": snapshot,
	}
	_finalize_result(result)
	push_telemetry(true)
	return result


func handle_set_calibration_offset_ms(offset_ms: float) -> Dictionary:
	if _arena == null:
		return _finalize_result({
			"ok": false,
			"action": "setCalibrationOffsetMs",
			"error": "Arena nao inicializada.",
		})

	var applied_ms: float = clampf(offset_ms, RhythmClock.MIN_CALIBRATION_OFFSET_MS, RhythmClock.MAX_CALIBRATION_OFFSET_MS)
	if _arena.has_method("set_calibration_offset_ms"):
		applied_ms = float(_arena.call("set_calibration_offset_ms", offset_ms))
	elif _arena.get("rhythm_clock") is RhythmClock:
		var clk: RhythmClock = _arena.get("rhythm_clock") as RhythmClock
		applied_ms = clk.set_calibration_offset_ms(offset_ms)

	var result: Dictionary = {
		"ok": true,
		"action": "setCalibrationOffsetMs",
		"calibration_offset_ms": applied_ms,
		"telemetry": _read_arena_telemetry(),
	}
	_finalize_result(result)
	push_telemetry(true)
	return result


func handle_set_external_clock_mode(enabled: bool) -> Dictionary:
	if _arena == null:
		return _finalize_result({
			"ok": false,
			"action": "setExternalClockMode",
			"error": "Arena nao inicializada.",
		})

	if _arena.has_method("set_external_clock_mode"):
		_arena.call("set_external_clock_mode", enabled)
	elif _arena.get("rhythm_clock") is RhythmClock:
		(_arena.get("rhythm_clock") as RhythmClock).set_external_clock_enabled(enabled)

	return _finalize_result({
		"ok": true,
		"action": "setExternalClockMode",
		"external_clock_enabled": enabled,
	})


func handle_sync_external_clock(time_sec: float, playing: bool, duration_sec: float = -1.0) -> void:
	if _arena == null:
		return
	if _arena.has_method("sync_external_clock"):
		_arena.call("sync_external_clock", time_sec, playing, duration_sec)
	elif _arena.get("rhythm_clock") is RhythmClock:
		(_arena.get("rhythm_clock") as RhythmClock).sync_external_clock(time_sec, playing, duration_sec)


func handle_set_training_crystal_enabled(enabled: bool) -> Dictionary:
	if _arena == null:
		return _finalize_result({
			"ok": false,
			"action": "setTrainingCrystalEnabled",
			"error": "Arena nao inicializada.",
		})
	var applied: bool = enabled
	if _arena.has_method("set_training_crystal_enabled"):
		applied = bool(_arena.call("set_training_crystal_enabled", enabled))
	var result: Dictionary = {
		"ok": true,
		"action": "setTrainingCrystalEnabled",
		"training_crystal_enabled": applied,
		"telemetry": _read_arena_telemetry(),
	}
	_finalize_result(result)
	push_telemetry(true)
	return result


func notify_pause_requested(paused: bool) -> void:
	if not _is_web_runtime or _bridge_js_object == null:
		return
	_bridge_js_object.set("pauseRequestedState", paused)
	JavaScriptBridge.eval(
		"if (typeof window.onResonantiaPauseRequested === 'function') { window.onResonantiaPauseRequested(Boolean(window.ResonantiaBridge.pauseRequestedState)); }"
	)


func notify_restart_requested() -> void:
	if not _is_web_runtime or _bridge_js_object == null:
		return
	JavaScriptBridge.eval(
		"if (typeof window.onResonantiaRestartRequested === 'function') { window.onResonantiaRestartRequested(); }"
	)


func notify_track_finished(run_summary: Dictionary) -> String:
	var summary_json: String = JSON.stringify(run_summary)
	_last_run_summary_json = summary_json
	_summary_closed_notified = false
	if _is_web_runtime and _bridge_js_object != null:
		_bridge_js_object.set("lastRunSummaryJson", summary_json)
		JavaScriptBridge.eval(
			"if (typeof window.onResonantiaTrackFinished === 'function') { window.onResonantiaTrackFinished(window.ResonantiaBridge.lastRunSummaryJson); }"
		)
	return summary_json


func notify_run_summary_closed() -> String:
	if _summary_closed_notified:
		return ""
	_summary_closed_notified = true
	if _is_web_runtime and _bridge_js_object != null:
		JavaScriptBridge.eval(
			"if (typeof window.onResonantiaRunSummaryClosed === 'function') { window.onResonantiaRunSummaryClosed(window.ResonantiaBridge.lastRunSummaryJson); }"
		)
	return _last_run_summary_json


func reset_summary_state() -> void:
	_summary_closed_notified = false


func notify_exit_requested() -> void:
	_summary_closed_notified = false
	if _is_web_runtime:
		JavaScriptBridge.eval(
			"if (typeof window.onResonantiaExitRequested === 'function') { window.onResonantiaExitRequested(); }"
		)


func is_summary_closed_notified() -> bool:
	return _summary_closed_notified


func push_telemetry(force: bool = false) -> String:
	if _arena == null:
		return "{}"
	if _is_web_runtime and not force:
		# Na Web, o HUD nativo da Godot ja atualiza em tempo real; a barra HTML externa
		# so precisa de refresh a ~5 Hz (200ms), evitando churn de JSON/DOM no main thread!
		var now_msec: int = Time.get_ticks_msec()
		if now_msec - _last_web_telemetry_push_msec < 200:
			return _last_telemetry_json
		_last_web_telemetry_push_msec = now_msec
	var telemetry_json: String = "{}"
	if _arena.has_method("get_telemetry_json"):
		telemetry_json = str(_arena.call("get_telemetry_json"))
	else:
		telemetry_json = JSON.stringify(_read_arena_telemetry())
	_last_telemetry_json = telemetry_json

	if _is_web_runtime and _bridge_js_object != null:
		_bridge_js_object.set("lastTelemetryJson", telemetry_json)
		if _window_js_object != null and _window_js_object.get("onResonantiaTelemetry") != null:
			_window_js_object.call("onResonantiaTelemetry", telemetry_json)
		else:
			JavaScriptBridge.eval(
				"if (typeof window.onResonantiaTelemetry === 'function') { window.onResonantiaTelemetry(window.ResonantiaBridge.lastTelemetryJson); }"
			)
	return telemetry_json


func notify_ready() -> void:
	push_telemetry(true)
	if not _is_web_runtime:
		return
	if _bridge_js_object != null:
		_bridge_js_object.set("ready", true)
	JavaScriptBridge.eval(
		"if (typeof window.onResonantiaGodotReady === 'function') { window.onResonantiaGodotReady(); }"
	)


func _read_arena_telemetry() -> Dictionary:
	if _arena != null and _arena.has_method("get_telemetry_snapshot"):
		return _arena.call("get_telemetry_snapshot") as Dictionary
	return {}


func _register_web_interface() -> void:
	var window_obj: JavaScriptObject = JavaScriptBridge.get_interface("window")
	if window_obj == null:
		push_warning("WebBridge: interface 'window' indisponivel.")
		return

	var bridge_obj: JavaScriptObject = JavaScriptBridge.create_object("Object")
	if bridge_obj == null:
		push_warning("WebBridge: falha ao criar objeto JS ResonantiaBridge.")
		return

	_js_callbacks.clear()
	var cb_load_chart: JavaScriptObject = JavaScriptBridge.create_callback(_js_load_chart)
	var cb_load_chart_and_start: JavaScriptObject = JavaScriptBridge.create_callback(_js_load_chart_and_start)
	var cb_start: JavaScriptObject = JavaScriptBridge.create_callback(_js_start_playback)
	var cb_stop: JavaScriptObject = JavaScriptBridge.create_callback(_js_stop_playback)
	var cb_pause: JavaScriptObject = JavaScriptBridge.create_callback(_js_pause_playback)
	var cb_resume: JavaScriptObject = JavaScriptBridge.create_callback(_js_resume_playback)
	var cb_toggle: JavaScriptObject = JavaScriptBridge.create_callback(_js_toggle_playback)
	var cb_telemetry: JavaScriptObject = JavaScriptBridge.create_callback(_js_request_telemetry)
	var cb_set_calibration: JavaScriptObject = JavaScriptBridge.create_callback(_js_set_calibration_offset_ms)
	var cb_set_ext_mode: JavaScriptObject = JavaScriptBridge.create_callback(_js_set_external_clock_mode)
	var cb_sync_ext: JavaScriptObject = JavaScriptBridge.create_callback(_js_sync_external_clock)
	var cb_set_crystal: JavaScriptObject = JavaScriptBridge.create_callback(_js_set_training_crystal_enabled)
	var cb_set_loop: JavaScriptObject = JavaScriptBridge.create_callback(_js_set_loop_enabled)
	var cb_audio_ended: JavaScriptObject = JavaScriptBridge.create_callback(_js_notify_audio_ended)

	# Retem referencias na instancia para impedir coleta de lixo (GC) dos callbacks JS.
	_js_callbacks.append_array([
		cb_load_chart,
		cb_load_chart_and_start,
		cb_start,
		cb_stop,
		cb_pause,
		cb_resume,
		cb_toggle,
		cb_telemetry,
		cb_set_calibration,
		cb_set_ext_mode,
		cb_sync_ext,
		cb_set_crystal,
		cb_set_loop,
		cb_audio_ended,
	])

	bridge_obj.set("version", BRIDGE_VERSION)
	bridge_obj.set("ready", false)
	bridge_obj.set("lastResultJson", "")
	bridge_obj.set("lastTelemetryJson", "")
	bridge_obj.set("lastRunSummaryJson", "")
	bridge_obj.set("pauseRequestedState", false)
	bridge_obj.set("loadChart", cb_load_chart)
	bridge_obj.set("loadChartAndStart", cb_load_chart_and_start)
	bridge_obj.set("startPlayback", cb_start)
	bridge_obj.set("stopPlayback", cb_stop)
	bridge_obj.set("pausePlayback", cb_pause)
	bridge_obj.set("resumePlayback", cb_resume)
	bridge_obj.set("togglePlayback", cb_toggle)
	bridge_obj.set("requestTelemetry", cb_telemetry)
	bridge_obj.set("setCalibrationOffsetMs", cb_set_calibration)
	bridge_obj.set("setExternalClockMode", cb_set_ext_mode)
	bridge_obj.set("syncExternalClock", cb_sync_ext)
	bridge_obj.set("setTrainingCrystalEnabled", cb_set_crystal)
	bridge_obj.set("setLoopEnabled", cb_set_loop)
	bridge_obj.set("notifyAudioEnded", cb_audio_ended)

	window_obj.set(BRIDGE_GLOBAL_NAME, bridge_obj)
	_window_js_object = window_obj
	_bridge_js_object = bridge_obj
	_is_registered = true


func _finalize_result(result: Dictionary) -> Dictionary:
	var result_json: String = JSON.stringify(result)
	_last_result_json = result_json
	if _is_web_runtime and _bridge_js_object != null:
		_bridge_js_object.set("lastResultJson", result_json)
		JavaScriptBridge.eval(
			"if (typeof window.onResonantiaResult === 'function') { window.onResonantiaResult(window.ResonantiaBridge.lastResultJson); }"
		)
	return result


func _js_load_chart(args: Array) -> void:
	var json_text: String = str(args[0]) if not args.is_empty() else ""
	var loop_override: Variant = bool(args[1]) if args.size() >= 2 and args[1] != null else null
	handle_load_chart(json_text, false, loop_override)


func _js_load_chart_and_start(args: Array) -> void:
	var json_text: String = str(args[0]) if not args.is_empty() else ""
	var loop_override: Variant = bool(args[1]) if args.size() >= 2 and args[1] != null else null
	handle_load_chart(json_text, true, loop_override)


func _js_start_playback(_args: Array) -> void:
	handle_playback_command("start")


func _js_stop_playback(_args: Array) -> void:
	handle_playback_command("stop")


func _js_pause_playback(_args: Array) -> void:
	handle_playback_command("pause")


func _js_resume_playback(_args: Array) -> void:
	handle_playback_command("resume")


func _js_toggle_playback(_args: Array) -> void:
	handle_playback_command("toggle")


func _js_request_telemetry(_args: Array) -> void:
	push_telemetry()


func _js_set_calibration_offset_ms(args: Array) -> void:
	var offset_ms: float = float(args[0]) if not args.is_empty() else 0.0
	handle_set_calibration_offset_ms(offset_ms)


func _js_set_external_clock_mode(args: Array) -> void:
	var enabled: bool = bool(args[0]) if not args.is_empty() else false
	handle_set_external_clock_mode(enabled)


func _js_sync_external_clock(args: Array) -> void:
	var time_sec: float = float(args[0]) if args.size() >= 1 else 0.0
	var playing: bool = bool(args[1]) if args.size() >= 2 else false
	var duration_sec: float = float(args[2]) if args.size() >= 3 else -1.0
	handle_sync_external_clock(time_sec, playing, duration_sec)


func _js_set_training_crystal_enabled(args: Array) -> void:
	var enabled: bool = bool(args[0]) if not args.is_empty() else true
	handle_set_training_crystal_enabled(enabled)


func _js_set_loop_enabled(args: Array) -> void:
	var enabled: bool = bool(args[0]) if not args.is_empty() else false
	handle_set_loop_enabled(enabled)


func _js_notify_audio_ended(_args: Array) -> void:
	handle_notify_audio_ended()
