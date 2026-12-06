class_name InputBindings
extends RefCounted

## Configuracao e utilitarios do InputMap unificado do RESONANTIA:
## Teclado + Mouse (Twin-Stick) e Controle PS5 DualSense / Gamepad padrao SDL.
## Mapeamento PS5 (SDL/Godot JoyButton):
##   - Analógico Esquerdo / D-Pad: mover & mirar
##   - Quadrado (JOY_BUTTON_X): Golpe Prismatico
##   - X / Cruz (JOY_BUTTON_A): Dash Ritmico
##   - Bola / Circulo (JOY_BUTTON_B): Escudo / Defesa Ritmica
##   - Options (JOY_BUTTON_START): Pausa
##   - Triangulo (JOY_BUTTON_Y): Alternar Eco de Cristal (treino S5)

const ACTION_MOVE_LEFT: StringName = &"move_left"
const ACTION_MOVE_RIGHT: StringName = &"move_right"
const ACTION_MOVE_UP: StringName = &"move_up"
const ACTION_MOVE_DOWN: StringName = &"move_down"
const ACTION_ATTACK: StringName = &"attack_prism"
const ACTION_DASH: StringName = &"dash_rhythm"
const ACTION_SHIELD: StringName = &"shield_parry"
const ACTION_PAUSE: StringName = &"pause_game"
const ACTION_TOGGLE_CRYSTAL: StringName = &"toggle_training_crystal"

const LEFT_STICK_DEADZONE: float = 0.20
const RIGHT_STICK_DEADZONE: float = 0.35

const MODE_KEYBOARD_MOUSE: String = "KEYBOARD+MOUSE"
const MODE_GAMEPAD: String = "GAMEPAD"


static func ensure_default_actions() -> void:
	_ensure_action(ACTION_MOVE_LEFT, LEFT_STICK_DEADZONE, [
		_make_key(KEY_A),
		_make_key(KEY_LEFT),
		_make_joy_axis(JOY_AXIS_LEFT_X, -1.0),
		_make_joy_button(JOY_BUTTON_DPAD_LEFT),
	])
	_ensure_action(ACTION_MOVE_RIGHT, LEFT_STICK_DEADZONE, [
		_make_key(KEY_D),
		_make_key(KEY_RIGHT),
		_make_joy_axis(JOY_AXIS_LEFT_X, 1.0),
		_make_joy_button(JOY_BUTTON_DPAD_RIGHT),
	])
	_ensure_action(ACTION_MOVE_UP, LEFT_STICK_DEADZONE, [
		_make_key(KEY_W),
		_make_key(KEY_UP),
		_make_joy_axis(JOY_AXIS_LEFT_Y, -1.0),
		_make_joy_button(JOY_BUTTON_DPAD_UP),
	])
	_ensure_action(ACTION_MOVE_DOWN, LEFT_STICK_DEADZONE, [
		_make_key(KEY_S),
		_make_key(KEY_DOWN),
		_make_joy_axis(JOY_AXIS_LEFT_Y, 1.0),
		_make_joy_button(JOY_BUTTON_DPAD_DOWN),
	])
	_ensure_action(ACTION_ATTACK, 0.20, [
		_make_mouse_button(MOUSE_BUTTON_LEFT),
		_make_key(KEY_J),
		_make_key(KEY_Z),
		_make_joy_button(JOY_BUTTON_X), # Quadrado no PS5 DualSense
	])
	_ensure_action(ACTION_DASH, 0.20, [
		_make_key(KEY_SPACE),
		_make_key(KEY_SHIFT),
		_make_key(KEY_K),
		_make_key(KEY_X),
		_make_joy_button(JOY_BUTTON_A), # X / Cruz no PS5 DualSense
	])
	_ensure_action(ACTION_SHIELD, 0.20, [
		_make_mouse_button(MOUSE_BUTTON_RIGHT),
		_make_key(KEY_E),
		_make_key(KEY_L),
		_make_key(KEY_C),
		_make_joy_button(JOY_BUTTON_B), # Bola / Circulo no PS5 DualSense
	])
	_ensure_action(ACTION_PAUSE, 0.20, [
		_make_key(KEY_ESCAPE),
		_make_key(KEY_P),
		_make_joy_button(JOY_BUTTON_START), # Options no PS5 DualSense
	])
	_ensure_action(ACTION_TOGGLE_CRYSTAL, 0.20, [
		_make_key(KEY_T),
		_make_joy_button(JOY_BUTTON_Y), # Triangulo no PS5 DualSense
	])


static func get_all_action_names() -> Array[StringName]:
	return [
		ACTION_MOVE_LEFT,
		ACTION_MOVE_RIGHT,
		ACTION_MOVE_UP,
		ACTION_MOVE_DOWN,
		ACTION_ATTACK,
		ACTION_DASH,
		ACTION_SHIELD,
		ACTION_PAUSE,
		ACTION_TOGGLE_CRYSTAL,
	]


static func get_move_vector() -> Vector2:
	var vec: Vector2 = Input.get_vector(
		ACTION_MOVE_LEFT,
		ACTION_MOVE_RIGHT,
		ACTION_MOVE_UP,
		ACTION_MOVE_DOWN,
		LEFT_STICK_DEADZONE
	)
	if vec.length() > 1.0:
		return vec.normalized()
	return vec


static func get_right_stick_vector(device_id: int = 0) -> Vector2:
	if Input.get_connected_joypads().is_empty():
		return Vector2.ZERO
	var rx: float = Input.get_joy_axis(device_id, JOY_AXIS_RIGHT_X)
	var ry: float = Input.get_joy_axis(device_id, JOY_AXIS_RIGHT_Y)
	var raw: Vector2 = Vector2(rx, ry)
	if raw.length() < RIGHT_STICK_DEADZONE:
		return Vector2.ZERO
	return raw.normalized()


static func is_gamepad_connected() -> bool:
	return not Input.get_connected_joypads().is_empty()


static func get_primary_gamepad_name() -> String:
	var pads: Array[int] = Input.get_connected_joypads()
	if pads.is_empty():
		return ""
	return Input.get_joy_name(pads[0])


static func is_gamepad_event(event: InputEvent) -> bool:
	if event is InputEventJoypadButton:
		return true
	if event is InputEventJoypadMotion:
		var motion: InputEventJoypadMotion = event as InputEventJoypadMotion
		return absf(motion.axis_value) >= LEFT_STICK_DEADZONE
	return false


static func has_joy_button_binding(action: StringName, button_index: JoyButton) -> bool:
	if not InputMap.has_action(action):
		return false
	for ev: InputEvent in InputMap.action_get_events(action):
		if ev is InputEventJoypadButton:
			if (ev as InputEventJoypadButton).button_index == button_index:
				return true
	return false


static func has_key_binding(action: StringName, keycode: Key) -> bool:
	if not InputMap.has_action(action):
		return false
	for ev: InputEvent in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var key_ev: InputEventKey = ev as InputEventKey
			if key_ev.keycode == keycode or key_ev.physical_keycode == keycode:
				return true
	return false


static func has_mouse_button_binding(action: StringName, button_index: MouseButton) -> bool:
	if not InputMap.has_action(action):
		return false
	for ev: InputEvent in InputMap.action_get_events(action):
		if ev is InputEventMouseButton:
			if (ev as InputEventMouseButton).button_index == button_index:
				return true
	return false


static func _ensure_action(action: StringName, deadzone: float, events: Array[InputEvent]) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, deadzone)
	else:
		InputMap.action_set_deadzone(action, deadzone)

	for ev: InputEvent in events:
		if not _action_contains_event(action, ev):
			InputMap.action_add_event(action, ev)


static func _action_contains_event(action: StringName, candidate: InputEvent) -> bool:
	for existing: InputEvent in InputMap.action_get_events(action):
		if existing is InputEventKey and candidate is InputEventKey:
			var e_key: InputEventKey = existing as InputEventKey
			var c_key: InputEventKey = candidate as InputEventKey
			if e_key.keycode == c_key.keycode and e_key.physical_keycode == c_key.physical_keycode:
				return true
		elif existing is InputEventMouseButton and candidate is InputEventMouseButton:
			if (existing as InputEventMouseButton).button_index == (candidate as InputEventMouseButton).button_index:
				return true
		elif existing is InputEventJoypadButton and candidate is InputEventJoypadButton:
			if (existing as InputEventJoypadButton).button_index == (candidate as InputEventJoypadButton).button_index:
				return true
		elif existing is InputEventJoypadMotion and candidate is InputEventJoypadMotion:
			var e_mot: InputEventJoypadMotion = existing as InputEventJoypadMotion
			var c_mot: InputEventJoypadMotion = candidate as InputEventJoypadMotion
			if e_mot.axis == c_mot.axis and is_equal_approx(e_mot.axis_value, c_mot.axis_value):
				return true
	return false


static func _make_key(keycode: Key) -> InputEventKey:
	var ev: InputEventKey = InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	return ev


static func _make_mouse_button(button_index: MouseButton) -> InputEventMouseButton:
	var ev: InputEventMouseButton = InputEventMouseButton.new()
	ev.button_index = button_index
	return ev


static func _make_joy_button(button_index: JoyButton) -> InputEventJoypadButton:
	var ev: InputEventJoypadButton = InputEventJoypadButton.new()
	ev.button_index = button_index
	ev.device = -1
	return ev


static func _make_joy_axis(axis: JoyAxis, axis_value: float) -> InputEventJoypadMotion:
	var ev: InputEventJoypadMotion = InputEventJoypadMotion.new()
	ev.axis = axis
	ev.axis_value = axis_value
	ev.device = -1
	return ev
