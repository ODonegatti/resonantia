class_name RhythmJudge
extends Node

## Motor de julgamento ritmico estilo Hi-Fi RUSH (permissivo-recompensador):
##   - PERFECT: |delta_ms| <= 45 ms  -> 100% potencia, Ciano #00E5FF, combo/score cheios
##   - GREAT:   |delta_ms| <= 90 ms  ->  75% potencia, Esmeralda #10B981, mantem combo
##   - OFF-BEAT:|delta_ms| >  90 ms  ->  40% potencia (nunca trava controles), Rubi #F43F5E, zera combo
##
## Acumula telemetria compativel 1:1 com SubmitRunRequest (POST /api/tracks/{sha256}/runs).

signal action_judged(result: Dictionary)

const WINDOW_PERFECT_MS: float = 45.0
const WINDOW_GREAT_MS: float = 90.0
const BOUNDARY_EPSILON_MS: float = 0.05
const ON_BEAT_HINT_THRESHOLD_MS: float = 12.0

const GRADE_PERFECT: String = "PERFECT"
const GRADE_GREAT: String = "GREAT"
const GRADE_OFF_BEAT: String = "OFF-BEAT"

const ACTION_ATTACK: String = "ATTACK"
const ACTION_DASH: String = "DASH"
const ACTION_SHIELD: String = "SHIELD"

const COLOR_PERFECT: Color = Color(0.0, 0.898, 1.0, 1.0)      # #00E5FF Ciano
const COLOR_GREAT: Color = Color(0.063, 0.725, 0.506, 1.0)    # #10B981 Esmeralda
const COLOR_OFF_BEAT: Color = Color(0.957, 0.247, 0.369, 1.0) # #F43F5E Rubi

const BASE_SCORE_PERFECT: int = 100
const BASE_SCORE_GREAT: int = 60
const PARRY_BONUS_PERFECT: int = 150
const PARRY_BONUS_GREAT: int = 50
const BOSS_SHATTER_BONUS: int = 1500
const MAX_CONSUMED_HISTORY: int = 64

var score: int = 0
var combo: int = 0
var max_combo: int = 0
var perfect_count: int = 0
var great_count: int = 0
var off_beat_count: int = 0
var early_count: int = 0
var late_count: int = 0
var perfect_parry_count: int = 0
var dashes_on_beat: int = 0
var attacks_on_beat: int = 0
var enemies_defeated: int = 0
var shards_defeated: int = 0
var prismas_defeated: int = 0
var seraph_defeated: int = 0
var boss_shatter_count: int = 0
var boss_shatter_bonus_total: int = 0
var projectiles_reflected: int = 0
var damage_taken: int = 0
var hits_taken: int = 0
var last_grade: String = ""
var last_delta_ms: float = 0.0
var last_timing_hint: String = ""

var _clock: RhythmClock = null
var _offset_sum_ms: float = 0.0
var _offset_samples: int = 0
var _consumed_beat_keys: Dictionary = {}
var _consumed_order: Array[String] = []


func bind_clock(clock: RhythmClock) -> void:
	_clock = clock


func reset_stats() -> void:
	score = 0
	combo = 0
	max_combo = 0
	perfect_count = 0
	great_count = 0
	off_beat_count = 0
	early_count = 0
	late_count = 0
	perfect_parry_count = 0
	dashes_on_beat = 0
	attacks_on_beat = 0
	enemies_defeated = 0
	shards_defeated = 0
	prismas_defeated = 0
	seraph_defeated = 0
	boss_shatter_count = 0
	boss_shatter_bonus_total = 0
	projectiles_reflected = 0
	damage_taken = 0
	hits_taken = 0
	last_grade = ""
	last_delta_ms = 0.0
	last_timing_hint = ""
	_offset_sum_ms = 0.0
	_offset_samples = 0
	_consumed_beat_keys.clear()
	_consumed_order.clear()


func get_multiplier() -> int:
	if combo >= 32:
		return 4
	if combo >= 16:
		return 3
	if combo >= 8:
		return 2
	return 1


func get_total_judged() -> int:
	return perfect_count + great_count + off_beat_count


func get_accuracy_percent() -> float:
	var total: int = get_total_judged()
	if total <= 0:
		return 0.0
	var weighted: float = float(perfect_count) + (float(great_count) * 0.75)
	var pct: float = clampf((weighted / float(total)) * 100.0, 0.0, 100.0)
	return snappedf(pct, 0.01)


func get_mean_offset_ms() -> float:
	if _offset_samples <= 0:
		return 0.0
	return snappedf(_offset_sum_ms / float(_offset_samples), 0.01)


func evaluate_action(action_type: String, query_song_time_sec: float = -1.0) -> Dictionary:
	if _clock == null:
		return _build_fallback_result(action_type)

	var nearest: Dictionary = _clock.find_nearest_beat_info(query_song_time_sec)
	if not bool(nearest.get("valid", false)):
		return _build_fallback_result(action_type)

	var delta_ms: float = float(nearest.get("delta_ms", 0.0))
	var abs_delta_ms: float = absf(delta_ms)
	var beat_key: String = str(nearest.get("beat_key", "0:0"))
	var beat_index: int = int(nearest.get("beat_index", 0))
	var timing_hint: String = _compute_timing_hint(delta_ms)

	var grade: String = GRADE_OFF_BEAT
	if abs_delta_ms <= WINDOW_PERFECT_MS + BOUNDARY_EPSILON_MS:
		grade = GRADE_PERFECT
	elif abs_delta_ms <= WINDOW_GREAT_MS + BOUNDARY_EPSILON_MS:
		grade = GRADE_GREAT

	var consume_key: String = "%s|%s" % [beat_key, action_type]
	var is_duplicate_beat: bool = false
	var scored: bool = true
	var power: float = 0.40
	var points_awarded: int = 0

	if grade == GRADE_PERFECT or grade == GRADE_GREAT:
		if _consumed_beat_keys.has(consume_key):
			# Protecao anti-spam: evita farmar combo/pontos apertando repetidamente na mesma batida.
			is_duplicate_beat = true
			scored = false
			power = 0.55
		else:
			_mark_beat_consumed(consume_key)
			combo += 1
			if combo > max_combo:
				max_combo = combo

			var mult: int = get_multiplier()
			if grade == GRADE_PERFECT:
				perfect_count += 1
				power = 1.0
				points_awarded = BASE_SCORE_PERFECT * mult
			else:
				great_count += 1
				power = 0.75
				points_awarded = BASE_SCORE_GREAT * mult

			score += points_awarded
			if action_type == ACTION_ATTACK:
				attacks_on_beat += 1
			elif action_type == ACTION_DASH:
				dashes_on_beat += 1
	else:
		combo = 0
		off_beat_count += 1
		power = 0.40
		points_awarded = 0

	if scored:
		_offset_sum_ms += delta_ms
		_offset_samples += 1
		if timing_hint == "EARLY":
			early_count += 1
		elif timing_hint == "LATE":
			late_count += 1

	last_grade = grade
	last_delta_ms = delta_ms
	last_timing_hint = timing_hint

	var result: Dictionary = {
		"action": action_type,
		"grade": grade,
		"color": get_color_for_grade(grade),
		"delta_ms": snappedf(delta_ms, 0.1),
		"abs_delta_ms": snappedf(abs_delta_ms, 0.1),
		"timing_hint": timing_hint,
		"power": power,
		"scored": scored,
		"is_duplicate_beat": is_duplicate_beat,
		"points_awarded": points_awarded,
		"combo": combo,
		"max_combo": max_combo,
		"multiplier": get_multiplier(),
		"score": score,
		"accuracy": get_accuracy_percent(),
		"beat_index": beat_index,
		"beat_key": beat_key,
	}
	action_judged.emit(result)
	return result


func register_parry_success(is_perfect_parry: bool) -> int:
	var bonus: int = (PARRY_BONUS_PERFECT * get_multiplier()) if is_perfect_parry else PARRY_BONUS_GREAT
	score += bonus
	if is_perfect_parry:
		perfect_parry_count += 1
	return bonus


func register_hit_bonus(points: int) -> void:
	if points > 0:
		score += points


func register_enemy_defeated(enemy_type: String, base_points: int = 200) -> int:
	enemies_defeated += 1
	match enemy_type:
		"SHARD":
			shards_defeated += 1
		"PRISMA":
			prismas_defeated += 1
		"SERAPH_ROSACEA":
			seraph_defeated += 1
	var awarded: int = maxi(0, base_points) * get_multiplier()
	score += awarded
	return awarded


func register_boss_shatter_bonus(bonus_points: int = BOSS_SHATTER_BONUS) -> int:
	var awarded: int = maxi(0, bonus_points)
	boss_shatter_count += 1
	boss_shatter_bonus_total += awarded
	score += awarded
	return awarded


func register_projectile_reflected(base_points: int = 120) -> int:
	projectiles_reflected += 1
	var awarded: int = maxi(0, base_points) * get_multiplier()
	score += awarded
	return awarded


func register_player_hit(damage: int) -> void:
	hits_taken += 1
	damage_taken += maxi(0, damage)
	combo = 0


static func compute_rank(accuracy_pct: float, defeated: bool = false) -> String:
	if defeated:
		return "SHATTERED"
	if accuracy_pct >= 90.0:
		return "S"
	if accuracy_pct >= 75.0:
		return "A"
	if accuracy_pct >= 55.0:
		return "B"
	return "C"


func build_run_summary(
	input_mode: String = InputBindings.MODE_KEYBOARD_MOUSE,
	remaining_hp: int = PrismaticKnight.MAX_HP,
	defeated: bool = false,
	track_mode: String = "SPIKE_LOOP"
) -> Dictionary:
	var sha256: String = ""
	var bpm_val: float = 0.0
	var cal_ms: float = 0.0
	if _clock != null:
		cal_ms = snappedf(_clock.get_calibration_offset_ms(), 0.1)
		if _clock.chart != null:
			sha256 = _clock.chart.track_sha256
			bpm_val = _clock.chart.bpm

	var acc: float = get_accuracy_percent()
	var rank_str: String = compute_rank(acc, defeated)
	return {
		"score": score,
		"accuracy": acc,
		"maxCombo": max_combo,
		"perfectCount": perfect_count,
		"greatCount": great_count,
		"offBeatCount": off_beat_count,
		"telemetryJson": {
			"rank": rank_str,
			"outcome": "DEFEATED" if defeated else "VICTORY",
			"trackMode": track_mode,
			"remainingHp": clampi(remaining_hp, 0, PrismaticKnight.MAX_HP),
			"meanOffsetMs": get_mean_offset_ms(),
			"earlyCount": early_count,
			"lateCount": late_count,
			"perfectParries": perfect_parry_count,
			"dashesOnBeat": dashes_on_beat,
			"attacksOnBeat": attacks_on_beat,
			"enemiesDefeated": enemies_defeated,
			"shardsDefeated": shards_defeated,
			"prismasDefeated": prismas_defeated,
			"seraphDefeated": seraph_defeated,
			"bossShatterCount": boss_shatter_count,
			"bossShatterBonus": boss_shatter_bonus_total,
			"projectilesReflected": projectiles_reflected,
			"damageTaken": damage_taken,
			"hitsTaken": hits_taken,
			"calibrationOffsetMs": cal_ms,
			"inputMode": input_mode,
			"trackSha256": sha256,
			"bpm": bpm_val,
		},
	}


static func get_color_for_grade(grade: String) -> Color:
	match grade:
		GRADE_PERFECT:
			return COLOR_PERFECT
		GRADE_GREAT:
			return COLOR_GREAT
		_:
			return COLOR_OFF_BEAT


func _compute_timing_hint(delta_ms: float) -> String:
	if absf(delta_ms) <= ON_BEAT_HINT_THRESHOLD_MS:
		return "ON"
	return "EARLY" if delta_ms < 0.0 else "LATE"


func _mark_beat_consumed(consume_key: String) -> void:
	_consumed_beat_keys[consume_key] = true
	_consumed_order.append(consume_key)
	while _consumed_order.size() > MAX_CONSUMED_HISTORY:
		var oldest: String = _consumed_order.pop_front() as String
		_consumed_beat_keys.erase(oldest)


func _build_fallback_result(action_type: String) -> Dictionary:
	return {
		"action": action_type,
		"grade": GRADE_OFF_BEAT,
		"color": COLOR_OFF_BEAT,
		"delta_ms": 0.0,
		"abs_delta_ms": 0.0,
		"timing_hint": "ON",
		"power": 0.40,
		"scored": false,
		"is_duplicate_beat": false,
		"points_awarded": 0,
		"combo": combo,
		"max_combo": max_combo,
		"multiplier": get_multiplier(),
		"score": score,
		"accuracy": get_accuracy_percent(),
		"beat_index": -1,
		"beat_key": "",
	}
