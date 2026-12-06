class_name TestHarness
extends RefCounted

## Utilitario enxuto de assercoes para suites headless Godot 4 (run_all_tests.gd).

var passed: int = 0
var failed: int = 0
var failure_messages: PackedStringArray = PackedStringArray()


func run_test(test_name: String, test_callable: Callable) -> void:
	var errors_before: int = failure_messages.size()
	test_callable.call()
	if failure_messages.size() == errors_before:
		passed += 1
		print("[PASS] %s" % test_name)
	else:
		failed += 1
		printerr("[FAIL] %s" % test_name)


func expect(condition: bool, message: String) -> void:
	if not condition:
		failure_messages.append(message)


func expect_approx(actual: float, expected: float, tolerance: float, label: String) -> void:
	if absf(actual - expected) > tolerance:
		failure_messages.append("%s: esperado %.4f (+/- %.4f), obtido %.4f" % [label, expected, tolerance, actual])
