extends SceneTree

## Runner unificado de testes headless do RESONANTIA (/game).
## Execucao:
##   godot_console --headless --audio-driver Dummy --path game --script res://tests/run_all_tests.gd

const TestHarnessScript: GDScript = preload("res://tests/test_harness.gd")
const TestCard01Script: GDScript = preload("res://tests/test_card01_audio_clock_input.gd")
const TestCard02Script: GDScript = preload("res://tests/test_card02_cathedral_arena.gd")
const TestCard03Script: GDScript = preload("res://tests/test_card03_rhythm_judge.gd")
const TestCard04Script: GDScript = preload("res://tests/test_card04_prismatic_knight.gd")
const TestCard05Script: GDScript = preload("res://tests/test_card05_crystal_hud_pause.gd")
const TestCard06Script: GDScript = preload("res://tests/test_card06_web_bridge_v2.gd")
const TestCard07Script: GDScript = preload("res://tests/test_card07_calibration_contract.gd")
const TestArtOrfeuScript: GDScript = preload("res://tests/test_art_orfeu_rig.gd")
const TestArtStageScript: GDScript = preload("res://tests/test_art_cathedral_stage.gd")
const TestArtCrystalScript: GDScript = preload("res://tests/test_art_crystal_shatter.gd")
const TestArtEnemiesScript: GDScript = preload("res://tests/test_art_enemy_rigs.gd")
const TestArtLightingScript: GDScript = preload("res://tests/test_art_raytraced_lighting.gd")
const TestS6Card01Script: GDScript = preload("res://tests/test_s6_card01_director_hp.gd")
const TestS6Card02Script: GDScript = preload("res://tests/test_s6_card02_shard_melee.gd")
const TestS6Card03Script: GDScript = preload("res://tests/test_s6_card03_prisma_ranged.gd")
const TestS6Card04Script: GDScript = preload("res://tests/test_s6_card04_seraph_boss.gd")
const TestS6Card06Script: GDScript = preload("res://tests/test_s6_card06_run_summary.gd")
const TestS7Card01Script: GDScript = preload("res://tests/test_s7_full_track_mode.gd")


func _init() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	print("=== RESONANTIA Godot Headless Full Test Suite ===")
	var harness: TestHarness = TestHarnessScript.new()

	TestCard01Script.run(self, harness)
	TestCard02Script.run(self, harness)
	TestCard03Script.run(self, harness)
	TestCard04Script.run(self, harness)
	TestCard05Script.run(self, harness)
	TestCard06Script.run(self, harness)
	TestCard07Script.run(self, harness)
	TestArtOrfeuScript.run(self, harness)
	TestArtStageScript.run(self, harness)
	TestArtCrystalScript.run(self, harness)
	TestArtEnemiesScript.run(self, harness)
	TestArtLightingScript.run(self, harness)
	TestS6Card01Script.run(self, harness)
	TestS6Card02Script.run(self, harness)
	TestS6Card03Script.run(self, harness)
	TestS6Card04Script.run(self, harness)
	TestS6Card06Script.run(self, harness)
	TestS7Card01Script.run(self, harness)

	print("------------------------------------------------------")
	print("Resumo total: %d passaram, %d falharam." % [harness.passed, harness.failed])
	if harness.failed > 0:
		for msg: String in harness.failure_messages:
			printerr("  - %s" % msg)
		quit(1)
		return
	quit(0)
