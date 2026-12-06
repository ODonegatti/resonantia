extends Node

## Autoload responsavel por registrar todas as acoes do InputMap (Teclado, Mouse e PS5 DualSense)
## assim que o runtime Godot (Desktop ou Web) inicia.

const InputBindingsScript: GDScript = preload("res://scripts/core/input_bindings.gd")


func _enter_tree() -> void:
	InputBindingsScript.ensure_default_actions()
