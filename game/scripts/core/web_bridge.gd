class_name WebBridge
extends Node

## Ponte bidirecional segura entre o Web Shell (HTML/JS) e a cena SpikeArena via JavaScriptBridge.
## Em ambientes desktop/headless (OS.has_feature("web") == false), opera em modo seguro local
## para permitir testes automatizados sem depender do runtime de navegador.

const BRIDGE_GLOBAL_NAME: String = "ResonantiaBridge"

var _arena: SpikeArena = null
var _is_web_runtime: bool = false
var _is_registered: bool = false
var _bridge_js_object: JavaScriptObject = null
var _js_callbacks: Array[JavaScriptObject] = []
var _last_result_json: String = ""
var _last_telemetry_json: String = ""


func bind_arena(arena: SpikeArena) -> void:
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


func handle_load_chart(json_text: String, auto_start: bool) -> Dictionary:
	if _arena == null:
		return _finalize_result({
			"ok": false,
			"action": "loadChartAndStart" if auto_start else "loadChart",
			"error": "SpikeArena nao inicializada.",
		})

	var result: Dictionary = _arena.load_chart_from_bridge(json_text, auto_start)
	_finalize_result(result)
	push_telemetry()
	return result


func handle_playback_command(action: String) -> Dictionary:
	if _arena == null:
		return _finalize_result({
			"ok": false,
			"action": action,
			"error": "SpikeArena nao inicializada.",
		})

	match action:
		"start":
			_arena.start_playback()
		"stop":
			_arena.stop_playback()
		"toggle":
			_arena.toggle_playback()
		_:
			return _finalize_result({
				"ok": false,
				"action": action,
				"error": "Comando de playback desconhecido: %s" % action,
			})

	var snapshot: Dictionary = _arena.get_telemetry_snapshot()
	var result: Dictionary = {
		"ok": true,
		"action": action,
		"playing": bool(snapshot.get("playing", false)),
		"telemetry": snapshot,
	}
	_finalize_result(result)
	push_telemetry()
	return result


func push_telemetry() -> String:
	if _arena == null:
		return "{}"
	var telemetry_json: String = _arena.get_telemetry_json()
	_last_telemetry_json = telemetry_json

	if _is_web_runtime and _bridge_js_object != null:
		_bridge_js_object.set("lastTelemetryJson", telemetry_json)
		JavaScriptBridge.eval(
			"if (typeof window.onResonantiaTelemetry === 'function') { window.onResonantiaTelemetry(window.ResonantiaBridge.lastTelemetryJson); }"
		)
	return telemetry_json


func notify_ready() -> void:
	push_telemetry()
	if not _is_web_runtime:
		return
	if _bridge_js_object != null:
		_bridge_js_object.set("ready", true)
	JavaScriptBridge.eval(
		"if (typeof window.onResonantiaGodotReady === 'function') { window.onResonantiaGodotReady(); }"
	)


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
	var cb_toggle: JavaScriptObject = JavaScriptBridge.create_callback(_js_toggle_playback)
	var cb_telemetry: JavaScriptObject = JavaScriptBridge.create_callback(_js_request_telemetry)

	# Retem referencias na instancia para impedir coleta de lixo (GC) dos callbacks JS.
	_js_callbacks.append(cb_load_chart)
	_js_callbacks.append(cb_load_chart_and_start)
	_js_callbacks.append(cb_start)
	_js_callbacks.append(cb_stop)
	_js_callbacks.append(cb_toggle)
	_js_callbacks.append(cb_telemetry)

	bridge_obj.set("version", "1.0")
	bridge_obj.set("ready", false)
	bridge_obj.set("lastResultJson", "")
	bridge_obj.set("lastTelemetryJson", "")
	bridge_obj.set("loadChart", cb_load_chart)
	bridge_obj.set("loadChartAndStart", cb_load_chart_and_start)
	bridge_obj.set("startPlayback", cb_start)
	bridge_obj.set("stopPlayback", cb_stop)
	bridge_obj.set("togglePlayback", cb_toggle)
	bridge_obj.set("requestTelemetry", cb_telemetry)

	window_obj.set(BRIDGE_GLOBAL_NAME, bridge_obj)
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
	handle_load_chart(json_text, false)


func _js_load_chart_and_start(args: Array) -> void:
	var json_text: String = str(args[0]) if not args.is_empty() else ""
	handle_load_chart(json_text, true)


func _js_start_playback(_args: Array) -> void:
	handle_playback_command("start")


func _js_stop_playback(_args: Array) -> void:
	handle_playback_command("stop")


func _js_toggle_playback(_args: Array) -> void:
	handle_playback_command("toggle")


func _js_request_telemetry(_args: Array) -> void:
	push_telemetry()
