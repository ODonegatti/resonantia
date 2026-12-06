class_name EncounterChart
extends RefCounted

## Representacao estritamente tipada do contrato EncounterChart JSON v1.
## Compativel com docs/contracts/encounter-chart.v1.schema.json.

const SUPPORTED_SCHEMA_VERSION: String = "1.0"

var schema_version: String = SUPPORTED_SCHEMA_VERSION
var track_sha256: String = ""
var track_title: String = "Spike Cathedral 120 BPM"
var track_artist: String = "RESONANTIA"
var duration_sec: float = 16.0
var sample_rate_hz: int = 22050
var bpm: float = 120.0
var beats_per_bar: int = 4
var beat_unit: int = 4
var beats: Array[Dictionary] = []
var onsets: Array[Dictionary] = []
var sections: Array[Dictionary] = []
var events: Array[Dictionary] = []
var parse_error: String = ""


func is_valid() -> bool:
	return parse_error.is_empty() and bpm > 0.0 and duration_sec > 0.0 and not beats.is_empty()


func get_beat_interval_sec() -> float:
	return 60.0 / maxf(bpm, 1.0)


func get_beat_at(index: int) -> Dictionary:
	if index < 0 or index >= beats.size():
		return {}
	return beats[index]


func find_active_beat_index(song_time_sec: float) -> int:
	if beats.is_empty():
		return -1
	var first_time: float = float(beats[0].get("time_sec", 0.0))
	if song_time_sec < first_time:
		return -1

	var low: int = 0
	var high: int = beats.size() - 1
	var result: int = 0
	while low <= high:
		var mid: int = low + ((high - low) >> 1)
		var mid_time: float = float(beats[mid].get("time_sec", 0.0))
		if mid_time <= song_time_sec:
			result = mid
			low = mid + 1
		else:
			high = mid - 1
	return result


func get_section_at(song_time_sec: float) -> Dictionary:
	for section: Dictionary in sections:
		var start_sec: float = float(section.get("start_sec", 0.0))
		var end_sec: float = float(section.get("end_sec", 0.0))
		if song_time_sec >= start_sec and song_time_sec < end_sec:
			return section
	if not sections.is_empty():
		return sections[sections.size() - 1]
	return {
		"id": "sec-default",
		"type": "CALM",
		"start_sec": 0.0,
		"end_sec": duration_sec,
		"intensity": 0.35,
	}


static func create_metronome_default(
	p_bpm: float = 120.0,
	p_duration_sec: float = 16.0,
	p_beats_per_bar: int = 4
) -> EncounterChart:
	var chart: EncounterChart = EncounterChart.new()
	chart.schema_version = SUPPORTED_SCHEMA_VERSION
	chart.track_title = "Spike Cathedral 120 BPM"
	chart.track_artist = "RESONANTIA Metronome"
	chart.bpm = p_bpm
	chart.duration_sec = p_duration_sec
	chart.sample_rate_hz = 22050
	chart.beats_per_bar = p_beats_per_bar
	chart.beat_unit = 4

	var quarter: float = p_duration_sec * 0.25
	chart.sections = [
		{"id": "sec-01", "type": "CALM", "start_sec": 0.0, "end_sec": quarter, "intensity": 0.35},
		{"id": "sec-02", "type": "BUILDUP", "start_sec": quarter, "end_sec": quarter * 2.0, "intensity": 0.68},
		{"id": "sec-03", "type": "DROP", "start_sec": quarter * 2.0, "end_sec": quarter * 3.0, "intensity": 0.95},
		{"id": "sec-04", "type": "COOLDOWN", "start_sec": quarter * 3.0, "end_sec": p_duration_sec, "intensity": 0.40},
	]

	var beat_interval: float = 60.0 / p_bpm
	var beat_count: int = int(floor(p_duration_sec / beat_interval))
	for i: int in range(beat_count):
		var t: float = float(i) * beat_interval
		var bar: int = int(i / p_beats_per_bar) + 1
		var beat_in_bar: int = (i % p_beats_per_bar) + 1
		var sec: Dictionary = chart.get_section_at(t)
		var sec_type: String = str(sec.get("type", "CALM"))
		var intensity: float = float(sec.get("intensity", 0.35))
		var strength: float = 1.0 if beat_in_bar == 1 else (0.85 if sec_type == "DROP" else 0.68)
		var bass: float = clampf(intensity + (0.12 if beat_in_bar == 1 else -0.05), 0.15, 1.0)
		var mid: float = clampf(intensity * 0.9, 0.15, 1.0)
		var high: float = clampf(intensity * 0.85 + (0.08 if beat_in_bar == 3 else 0.0), 0.15, 1.0)
		chart.beats.append({
			"time_sec": t,
			"bar": bar,
			"beat_in_bar": beat_in_bar,
			"strength": strength,
			"energy": {"bass": bass, "mid": mid, "high": high},
		})

	# Onsets e eventos de combate padrao (alinhados a spike-120bpm.chart.json para Desktop F5 e testes)
	if p_duration_sec >= 12.0:
		chart.onsets = [
			{"time_sec": 0.0, "strength": 0.85, "band": "BASS"},
			{"time_sec": 1.0, "strength": 0.62, "band": "MID"},
			{"time_sec": 2.0, "strength": 0.88, "band": "BASS"},
			{"time_sec": 3.5, "strength": 0.68, "band": "HIGH"},
			{"time_sec": 4.0, "strength": 0.82, "band": "MID"},
			{"time_sec": 5.5, "strength": 0.76, "band": "MID"},
			{"time_sec": 7.0, "strength": 0.90, "band": "HIGH"},
			{"time_sec": 8.0, "strength": 0.98, "band": "BASS"},
			{"time_sec": 9.0, "strength": 0.92, "band": "MID"},
			{"time_sec": 10.0, "strength": 0.96, "band": "BASS"},
			{"time_sec": 11.0, "strength": 0.89, "band": "HIGH"},
			{"time_sec": 12.0, "strength": 0.74, "band": "MID"},
			{"time_sec": 14.0, "strength": 0.66, "band": "HIGH"},
		]
		chart.events = [
			{"id": "evt-001", "time_sec": 1.0, "telegraph_sec": 0.5, "type": "ARENA_PULSE", "enemy_type": null, "angle_deg": 0.0, "radius_norm": 0.50, "band": "BASS", "intensity": 0.55},
			{"id": "evt-002", "time_sec": 2.0, "telegraph_sec": 0.5, "type": "SPAWN_ENEMY", "enemy_type": "SHARD", "angle_deg": 45.0, "radius_norm": 0.85, "band": "BASS", "intensity": 0.65},
			{"id": "evt-003", "time_sec": 4.5, "telegraph_sec": 0.5, "type": "SPAWN_ENEMY", "enemy_type": "PRISMA", "angle_deg": 210.0, "radius_norm": 0.80, "band": "MID", "intensity": 0.72},
			{"id": "evt-004", "time_sec": 6.0, "telegraph_sec": 0.5, "type": "ENEMY_ATTACK", "enemy_type": "PRISMA", "angle_deg": 210.0, "radius_norm": 0.65, "band": "MID", "intensity": 0.78},
			{"id": "evt-005", "time_sec": 8.0, "telegraph_sec": 1.0, "type": "BOSS_PHASE", "enemy_type": "SERAPH_ROSACEA", "angle_deg": 90.0, "radius_norm": 0.25, "band": "BASS", "intensity": 0.96},
			{"id": "evt-006", "time_sec": 9.5, "telegraph_sec": 0.5, "type": "ENEMY_ATTACK", "enemy_type": "SERAPH_ROSACEA", "angle_deg": 270.0, "radius_norm": 0.75, "band": "HIGH", "intensity": 0.92},
			{"id": "evt-007", "time_sec": 10.5, "telegraph_sec": 0.5, "type": "SPAWN_ENEMY", "enemy_type": "SHARD", "angle_deg": 315.0, "radius_norm": 0.84, "band": "BASS", "intensity": 0.88},
			{"id": "evt-008", "time_sec": 12.0, "telegraph_sec": 0.5, "type": "ARENA_PULSE", "enemy_type": null, "angle_deg": 180.0, "radius_norm": 0.40, "band": "MID", "intensity": 0.48},
		]
	return chart


static func from_json_string(json_text: String) -> EncounterChart:
	var chart: EncounterChart = EncounterChart.new()
	var parser: JSON = JSON.new()
	var err: Error = parser.parse(json_text)
	if err != OK:
		chart.parse_error = "JSON invalido na linha %d: %s" % [parser.get_error_line(), parser.get_error_message()]
		return chart

	if not (parser.data is Dictionary):
		chart.parse_error = "Raiz do EncounterChart deve ser um objeto JSON."
		return chart

	var root: Dictionary = parser.data as Dictionary
	var version: String = str(root.get("schema_version", ""))
	if version != SUPPORTED_SCHEMA_VERSION:
		chart.parse_error = "schema_version nao suportada: '%s' (esperado '%s')." % [version, SUPPORTED_SCHEMA_VERSION]
		return chart
	chart.schema_version = version

	var bpm_val: Variant = root.get("bpm", null)
	if not (bpm_val is float or bpm_val is int):
		chart.parse_error = "Campo 'bpm' ausente ou invalido."
		return chart
	chart.bpm = float(bpm_val)
	if chart.bpm < 30.0 or chart.bpm > 300.0:
		chart.parse_error = "Campo 'bpm' fora do intervalo permitido [30, 300]."
		return chart

	var track_val: Variant = root.get("track", null)
	if not (track_val is Dictionary):
		chart.parse_error = "Objeto 'track' obrigatorio ausente."
		return chart
	var track_dict: Dictionary = track_val as Dictionary
	chart.track_sha256 = str(track_dict.get("sha256", ""))
	chart.track_title = str(track_dict.get("title", "Untitled"))
	chart.track_artist = str(track_dict.get("artist", "Unknown"))
	chart.duration_sec = float(track_dict.get("duration_sec", 0.0))
	chart.sample_rate_hz = int(track_dict.get("sample_rate_hz", 22050))
	if chart.duration_sec <= 0.0:
		chart.parse_error = "track.duration_sec deve ser positivo."
		return chart

	var ts_val: Variant = root.get("time_signature", null)
	if ts_val is Dictionary:
		var ts_dict: Dictionary = ts_val as Dictionary
		chart.beats_per_bar = maxi(1, int(ts_dict.get("beats_per_bar", 4)))
		chart.beat_unit = maxi(2, int(ts_dict.get("beat_unit", 4)))

	var beats_val: Variant = root.get("beats", null)
	if not (beats_val is Array) or (beats_val as Array).is_empty():
		chart.parse_error = "Array 'beats' obrigatorio e nao pode estar vazio."
		return chart
	var raw_beats: Array = beats_val as Array
	for item: Variant in raw_beats:
		if not (item is Dictionary):
			chart.parse_error = "Elemento invalido em 'beats'."
			return chart
		var beat_dict: Dictionary = item as Dictionary
		var energy_raw: Variant = beat_dict.get("energy", {})
		var energy_dict: Dictionary = energy_raw as Dictionary if energy_raw is Dictionary else {}
		chart.beats.append({
			"time_sec": maxf(0.0, float(beat_dict.get("time_sec", 0.0))),
			"bar": maxi(1, int(beat_dict.get("bar", 1))),
			"beat_in_bar": maxi(1, int(beat_dict.get("beat_in_bar", 1))),
			"strength": clampf(float(beat_dict.get("strength", 0.7)), 0.0, 1.0),
			"energy": {
				"bass": clampf(float(energy_dict.get("bass", 0.4)), 0.0, 1.0),
				"mid": clampf(float(energy_dict.get("mid", 0.3)), 0.0, 1.0),
				"high": clampf(float(energy_dict.get("high", 0.25)), 0.0, 1.0),
			},
		})
	chart.beats.sort_custom(_compare_beats_by_time)

	var sections_val: Variant = root.get("sections", null)
	if not (sections_val is Array) or (sections_val as Array).is_empty():
		chart.parse_error = "Array 'sections' obrigatorio e nao pode estar vazio."
		return chart
	var raw_sections: Array = sections_val as Array
	for sec_item: Variant in raw_sections:
		if not (sec_item is Dictionary):
			chart.parse_error = "Elemento invalido em 'sections'."
			return chart
		var sec_dict: Dictionary = sec_item as Dictionary
		chart.sections.append({
			"id": str(sec_dict.get("id", "sec")),
			"type": str(sec_dict.get("type", "CALM")),
			"start_sec": maxf(0.0, float(sec_dict.get("start_sec", 0.0))),
			"end_sec": maxf(0.0, float(sec_dict.get("end_sec", chart.duration_sec))),
			"intensity": clampf(float(sec_dict.get("intensity", 0.5)), 0.0, 1.0),
		})

	var onsets_val: Variant = root.get("onsets", [])
	if onsets_val is Array:
		for onset_item: Variant in (onsets_val as Array):
			if onset_item is Dictionary:
				var od: Dictionary = onset_item as Dictionary
				chart.onsets.append({
					"time_sec": maxf(0.0, float(od.get("time_sec", 0.0))),
					"strength": clampf(float(od.get("strength", 0.6)), 0.0, 1.0),
					"band": str(od.get("band", "MID")),
				})
		chart.onsets.sort_custom(_compare_beats_by_time)

	var events_val: Variant = root.get("events", [])
	if events_val is Array:
		for evt_item: Variant in (events_val as Array):
			if evt_item is Dictionary:
				chart.events.append((evt_item as Dictionary).duplicate(true))
		chart.events.sort_custom(_compare_beats_by_time)

	return chart


static func _compare_beats_by_time(a: Dictionary, b: Dictionary) -> bool:
	return float(a.get("time_sec", 0.0)) < float(b.get("time_sec", 0.0))
