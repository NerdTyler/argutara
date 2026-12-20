# Weather, Seasons & Calendar (`weather-seasons`)
# Round 4, Lane 6 — MIT License, clean-room implementation for Argutara (Godot 4.8).
# Global deterministic dark-fantasy calendar across infinite map nodes
# ("argutara", "vanilla", "hybrid"), per-biome weather roller, seasonal events
# (festivals, harvest days, omens — zero boss spawns), and federation sync.
class_name WeatherSeasons
extends RefCounted

const DEFAULT_NODE_ID := "argutara"
const SUPPORTED_NODES := ["argutara", "vanilla", "hybrid"]

# Federation protocol constants (Nostr kind 30078 addressable event)
const FED_KIND := 30078
const FED_D_TAG := "argutara-calendar"
const FED_T_TAG := "argutus-fed"
const MAX_APPLIED_IDS := 8192
const MAX_EVENT_LOG := 128

# Tyler's ruling: Director auto-run defaults to OFF
const DIRECTOR_AUTO_RUN_DEFAULT := false

# Calendar constants
const DEFAULT_DAYS_PER_SEASON := 28
const SEASONS := ["thaw", "highsun", "reaping", "frost"]
const SEASON_LABELS := {
	"thaw": "Thaw",
	"highsun": "Highsun",
	"reaping": "Reaping",
	"frost": "Frost",
}

# Weather keys aligned verbatim with biome_ambience.gd
const WEATHER_KEYS := ["clear", "rain", "fog", "storm", "ashfall"]
const WEATHER_LABELS := {
	"clear": "Clear",
	"rain": "Rain",
	"fog": "Fog",
	"storm": "Storm",
	"ashfall": "Ashfall",
}

# All 8 canonical Argutara biomes
const BIOME_IDS := [
	"realm_plains",
	"taiga",
	"marsh",
	"highland",
	"coast",
	"ashland",
	"emberdeep",
	"hollow",
]

const EVENT_KINDS := ["festival", "harvest", "omen"]

# Neutral baseline modifiers merged through season -> biome -> weather -> events
const BASE_MODIFIERS := {
	"crop_yield_mult": 1.0,
	"market_bonus_mult": 1.0,
	"corruption_pressure_delta": 0.0,
	"visibility_mult": 1.0,
	"scatter_ambience_intensity": 1.0,
	"travel_speed_mult": 1.0,
	"stamina_drain_mult": 1.0,
	"festival_morale_bonus": 0.0,
	"light_level_delta": 0.0,
}

# Per-season modifier adjustments
const SEASON_MODIFIERS := {
	"thaw": {
		"crop_yield_mult": 1.05,
		"visibility_mult": 0.96,
		"scatter_ambience_intensity": 1.05,
	},
	"highsun": {
		"crop_yield_mult": 1.10,
		"visibility_mult": 1.06,
		"travel_speed_mult": 1.04,
		"light_level_delta": 0.06,
	},
	"reaping": {
		"crop_yield_mult": 1.25,
		"market_bonus_mult": 1.12,
		"scatter_ambience_intensity": 1.10,
		"corruption_pressure_delta": 0.05,
	},
	"frost": {
		"crop_yield_mult": 0.72,
		"visibility_mult": 0.88,
		"travel_speed_mult": 0.92,
		"stamina_drain_mult": 1.14,
		"light_level_delta": -0.06,
	},
}

# Base integer weather weights per biome (matching biome_ambience.gd keys)
const BIOME_WEATHER_WEIGHTS := {
	"realm_plains": {"clear": 46, "rain": 24, "fog": 14, "storm": 14, "ashfall": 2},
	"taiga": {"clear": 34, "rain": 16, "fog": 24, "storm": 22, "ashfall": 4},
	"marsh": {"clear": 18, "rain": 28, "fog": 38, "storm": 14, "ashfall": 2},
	"highland": {"clear": 36, "rain": 18, "fog": 18, "storm": 24, "ashfall": 4},
	"coast": {"clear": 30, "rain": 26, "fog": 22, "storm": 20, "ashfall": 2},
	"ashland": {"clear": 16, "rain": 4, "fog": 20, "storm": 12, "ashfall": 48},
	"emberdeep": {"clear": 12, "rain": 2, "fog": 22, "storm": 10, "ashfall": 54},
	"hollow": {"clear": 16, "rain": 12, "fog": 40, "storm": 16, "ashfall": 16},
}

# Additive seasonal shifts to biome weather weights (clamped >= 0)
const SEASON_WEATHER_WEIGHT_MODS := {
	"thaw": {"clear": -2, "rain": 12, "fog": 8, "storm": 2, "ashfall": 0},
	"highsun": {"clear": 16, "rain": -6, "fog": -6, "storm": -2, "ashfall": 2},
	"reaping": {"clear": -4, "rain": 6, "fog": 10, "storm": 6, "ashfall": 4},
	"frost": {"clear": -6, "rain": -4, "fog": 12, "storm": 10, "ashfall": 6},
}

# Per-biome baseline ambience modifiers
const BIOME_AMBIENCE_MODIFIERS := {
	"realm_plains": {"visibility_mult": 1.02, "corruption_pressure_delta": 0.00, "scatter_ambience_intensity": 0.95},
	"taiga": {"visibility_mult": 0.94, "corruption_pressure_delta": 0.02, "scatter_ambience_intensity": 1.05, "stamina_drain_mult": 1.06},
	"marsh": {"visibility_mult": 0.84, "corruption_pressure_delta": 0.08, "scatter_ambience_intensity": 1.18, "travel_speed_mult": 0.92},
	"highland": {"visibility_mult": 1.04, "corruption_pressure_delta": 0.02, "scatter_ambience_intensity": 1.06, "stamina_drain_mult": 1.05},
	"coast": {"visibility_mult": 0.98, "corruption_pressure_delta": 0.00, "scatter_ambience_intensity": 1.08},
	"ashland": {"visibility_mult": 0.78, "corruption_pressure_delta": 0.14, "scatter_ambience_intensity": 1.30, "stamina_drain_mult": 1.08},
	"emberdeep": {"visibility_mult": 0.72, "corruption_pressure_delta": 0.18, "scatter_ambience_intensity": 1.38, "light_level_delta": -0.08},
	"hollow": {"visibility_mult": 0.74, "corruption_pressure_delta": 0.22, "scatter_ambience_intensity": 1.42, "light_level_delta": -0.10},
}

# Weather-driven gameplay/ambience modifiers
const WEATHER_MODIFIERS := {
	"clear": {
		"visibility_mult": 1.00,
		"scatter_ambience_intensity": 0.95,
	},
	"rain": {
		"crop_yield_mult": 1.08,
		"visibility_mult": 0.88,
		"scatter_ambience_intensity": 1.12,
		"stamina_drain_mult": 1.04,
	},
	"fog": {
		"visibility_mult": 0.68,
		"scatter_ambience_intensity": 1.25,
		"travel_speed_mult": 0.94,
	},
	"storm": {
		"visibility_mult": 0.74,
		"scatter_ambience_intensity": 1.35,
		"travel_speed_mult": 0.88,
		"stamina_drain_mult": 1.12,
		"light_level_delta": -0.08,
	},
	"ashfall": {
		"crop_yield_mult": 0.88,
		"visibility_mult": 0.66,
		"scatter_ambience_intensity": 1.40,
		"corruption_pressure_delta": 0.10,
		"stamina_drain_mult": 1.10,
		"light_level_delta": -0.10,
	},
}

# Original dark-fantasy seasonal events catalog.
# Strict ruling: NO bosses, NO boss omen spawns anywhere in this catalog.
const SEASONAL_EVENTS_CATALOG := {
	# --- Festivals ---
	"first_hearth": {
		"id": "first_hearth",
		"kind": "festival",
		"label": "First Hearth",
		"description": "Braziers are relit across settlements as the thaw breaks winter's hold.",
		"season": "thaw",
		"day_in_season": 1,
		"duration_days": 2,
		"biomes": [],
		"weather_override": "",
		"modifiers": {
			"market_bonus_mult": 1.10,
			"festival_morale_bonus": 0.20,
			"corruption_pressure_delta": -0.08,
			"light_level_delta": 0.04,
		},
	},
	"sunturn_fair": {
		"id": "sunturn_fair",
		"kind": "festival",
		"label": "Sunturn Fair",
		"description": "Caravans and market stalls gather under the longest pale sun of the year.",
		"season": "highsun",
		"day_in_season": 14,
		"duration_days": 2,
		"biomes": [],
		"weather_override": "clear",
		"modifiers": {
			"market_bonus_mult": 1.18,
			"festival_morale_bonus": 0.25,
			"travel_speed_mult": 1.06,
		},
	},
	"lantern_wake": {
		"id": "lantern_wake",
		"kind": "festival",
		"label": "Lantern Wake",
		"description": "Glass lanterns line roads and docks to steady travelers against autumn dread.",
		"season": "reaping",
		"day_in_season": 26,
		"duration_days": 2,
		"biomes": [],
		"weather_override": "",
		"modifiers": {
			"market_bonus_mult": 1.12,
			"festival_morale_bonus": 0.22,
			"visibility_mult": 1.08,
			"corruption_pressure_delta": -0.10,
			"light_level_delta": 0.05,
		},
	},
	"ember_vigil": {
		"id": "ember_vigil",
		"kind": "festival",
		"label": "Ember Vigil",
		"description": "Midwinter watchfires warm stone halls and ease the toll of frostbound roads.",
		"season": "frost",
		"day_in_season": 15,
		"duration_days": 2,
		"biomes": [],
		"weather_override": "",
		"modifiers": {
			"market_bonus_mult": 1.08,
			"festival_morale_bonus": 0.24,
			"stamina_drain_mult": 0.90,
			"corruption_pressure_delta": -0.06,
		},
	},
	# --- Harvest Days ---
	"green_shoot_tithe": {
		"id": "green_shoot_tithe",
		"kind": "harvest",
		"label": "Green Shoot Tithe",
		"description": "First tender crops draw eager buyers to village market stalls.",
		"season": "thaw",
		"day_in_season": 21,
		"duration_days": 1,
		"biomes": [],
		"weather_override": "",
		"modifiers": {
			"crop_yield_mult": 1.22,
			"market_bonus_mult": 1.14,
		},
	},
	"highsun_sheaf": {
		"id": "highsun_sheaf",
		"kind": "harvest",
		"label": "Highsun Sheaf",
		"description": "Warm ridge terraces yield early grain bundles and dry-herb surpluses.",
		"season": "highsun",
		"day_in_season": 24,
		"duration_days": 1,
		"biomes": [],
		"weather_override": "",
		"modifiers": {
			"crop_yield_mult": 1.28,
			"market_bonus_mult": 1.16,
		},
	},
	"great_reaping": {
		"id": "great_reaping",
		"kind": "harvest",
		"label": "Great Reaping",
		"description": "Peak autumn harvest across the realms; full stalls and heavy granary yields.",
		"season": "reaping",
		"day_in_season": 12,
		"duration_days": 3,
		"biomes": [],
		"weather_override": "",
		"modifiers": {
			"crop_yield_mult": 1.45,
			"market_bonus_mult": 1.25,
		},
	},
	"cinder_cellar_day": {
		"id": "cinder_cellar_day",
		"kind": "harvest",
		"label": "Cinder Cellar Day",
		"description": "Smoked roots and salted stores open for midwinter barter.",
		"season": "frost",
		"day_in_season": 6,
		"duration_days": 1,
		"biomes": [],
		"weather_override": "",
		"modifiers": {
			"crop_yield_mult": 1.12,
			"market_bonus_mult": 1.20,
		},
	},
	# --- Omens (ambience, visibility, corruption pressure only — NO boss spawns) ---
	"red_moon": {
		"id": "red_moon",
		"kind": "omen",
		"label": "Red Moon",
		"description": "A rust-rimmed moon thickens corruption pressure and deepens night shadows.",
		"season": "reaping",
		"day_in_season": 28,
		"duration_days": 1,
		"biomes": [],
		"weather_override": "",
		"modifiers": {
			"corruption_pressure_delta": 0.35,
			"visibility_mult": 0.85,
			"scatter_ambience_intensity": 1.40,
			"light_level_delta": -0.15,
		},
	},
	"ash_drift": {
		"id": "ash_drift",
		"kind": "omen",
		"label": "Ash Drift",
		"description": "High-altitude cinders drift outward from the wastes, dimming sightlines.",
		"season": "highsun",
		"day_in_season": 9,
		"duration_days": 1,
		"biomes": [],
		"weather_override": "ashfall",
		"modifiers": {
			"corruption_pressure_delta": 0.15,
			"visibility_mult": 0.70,
			"scatter_ambience_intensity": 1.50,
			"crop_yield_mult": 0.90,
		},
	},
	"pale_tide": {
		"id": "pale_tide",
		"kind": "omen",
		"label": "Pale Tide",
		"description": "Cold river mist creeps inland, muffling sound and narrowing lantern range.",
		"season": "thaw",
		"day_in_season": 13,
		"duration_days": 1,
		"biomes": [],
		"weather_override": "fog",
		"modifiers": {
			"corruption_pressure_delta": 0.12,
			"visibility_mult": 0.65,
			"scatter_ambience_intensity": 1.35,
		},
	},
	"hollow_whisper": {
		"id": "hollow_whisper",
		"kind": "omen",
		"label": "Hollow Whisper",
		"description": "Low wind carries distant echoes through frostbound valleys, unsettling camps.",
		"season": "frost",
		"day_in_season": 27,
		"duration_days": 1,
		"biomes": [],
		"weather_override": "",
		"modifiers": {
			"corruption_pressure_delta": 0.28,
			"visibility_mult": 0.78,
			"scatter_ambience_intensity": 1.55,
			"light_level_delta": -0.10,
		},
	},
}

# Instance state (JSON-serializable via to_dict / from_dict)
var world_seed: int = 1337
var days_per_season: int = DEFAULT_DAYS_PER_SEASON
var node_id: String = DEFAULT_NODE_ID
var instance_id: String = "world-default"
var director_auto_run: bool = DIRECTOR_AUTO_RUN_DEFAULT
var current_world_day: int = 0
var seq: int = 0
var last_event_id: String = ""
var last_ts: int = 0

var _applied_ids: Array = []
var _applied_set: Dictionary = {}
var _override_events: Dictionary = {}
var _lww_state: Dictionary = {"seq": -1, "ts": -1, "node_id": "", "id": ""}
var _event_log: Array = []


func _init(
	p_world_seed: int = 1337,
	p_days_per_season: int = DEFAULT_DAYS_PER_SEASON,
	p_node_id: String = DEFAULT_NODE_ID,
	p_instance_id: String = "world-default"
) -> void:
	world_seed = p_world_seed
	days_per_season = max(1, p_days_per_season)
	node_id = p_node_id if p_node_id in SUPPORTED_NODES else DEFAULT_NODE_ID
	instance_id = p_instance_id if p_instance_id != "" else "world-default"
	director_auto_run = DIRECTOR_AUTO_RUN_DEFAULT


# --- Deterministic integer hash (platform/node independent, zero global RNG) ---
static func _hash_int(seed_val: int, world_day: int, salt: String) -> int:
	var h: int = 2166136261
	h = ((h ^ (seed_val & 0x7fffffff)) * 16777619) & 0x7fffffff
	h = ((h ^ ((world_day + 104729) & 0x7fffffff)) * 16777619) & 0x7fffffff
	for i in range(salt.length()):
		h = ((h ^ salt.unicode_at(i)) * 16777619) & 0x7fffffff
	# Final avalanche mix
	h = ((h ^ (h >> 16)) * 2246822507) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 3266489909) & 0x7fffffff
	h = (h ^ (h >> 16)) & 0x7fffffff
	return abs(h)


static func _make_idempotency_key(prefix: String, node: String, event_seq: int, ts_val: int, salt: String) -> String:
	var digest = _hash_int(event_seq * 31 + ts_val, event_seq, prefix + "|" + node + "|" + salt)
	return "%s-%s-%d-%x" % [prefix, node, event_seq, digest]


# --- Strict LWW comparison: seq > ts > node_id > id ---
static func compare_lww(a: Dictionary, b: Dictionary) -> int:
	var a_seq: int = int(a.get("seq", -1))
	var b_seq: int = int(b.get("seq", -1))
	if a_seq != b_seq:
		return 1 if a_seq > b_seq else -1

	var a_ts: int = int(a.get("ts", -1))
	var b_ts: int = int(b.get("ts", -1))
	if a_ts != b_ts:
		return 1 if a_ts > b_ts else -1

	var a_node: String = str(a.get("node_id", ""))
	var b_node: String = str(b.get("node_id", ""))
	if a_node != b_node:
		return 1 if a_node > b_node else -1

	var a_id: String = str(a.get("id", ""))
	var b_id: String = str(b.get("id", ""))
	if a_id != b_id:
		return 1 if a_id > b_id else -1

	return 0


# --- Dedup cursor (FIFO bounded at MAX_APPLIED_IDS := 8192) ---
func _has_applied_id(dedup_id: String) -> bool:
	if dedup_id == "":
		return false
	return _applied_set.has(dedup_id)


func _record_applied_id(dedup_id: String) -> void:
	if dedup_id == "" or _applied_set.has(dedup_id):
		return
	while _applied_ids.size() >= MAX_APPLIED_IDS:
		var evicted = _applied_ids.pop_front()
		_applied_set.erase(str(evicted))
	_applied_ids.append(dedup_id)
	_applied_set[dedup_id] = true


func _push_event_log(entry: Dictionary) -> void:
	while _event_log.size() >= MAX_EVENT_LOG:
		_event_log.pop_front()
	_event_log.append(entry.duplicate(true))


# --- Core Calendar ---
func set_world_day(world_day: int) -> Dictionary:
	current_world_day = max(0, world_day)
	return get_calendar_state(current_world_day)


func get_calendar_state(world_day: int = -1) -> Dictionary:
	var day: int = current_world_day if world_day < 0 else max(0, world_day)
	var season_count: int = SEASONS.size()
	var days_per_year: int = days_per_season * season_count
	var year: int = int(day / days_per_year) + 1
	var day_of_year: int = day % days_per_year
	var season_index: int = int(day_of_year / days_per_season)
	var season_id: String = SEASONS[season_index]
	var day_in_season: int = (day_of_year % days_per_season) + 1
	var active_events: Array = get_active_events(day)
	return {
		"world_day": day,
		"year": year,
		"day_of_year": day_of_year + 1,
		"season_index": season_index,
		"season_id": season_id,
		"season_label": SEASON_LABELS.get(season_id, season_id),
		"day_in_season": day_in_season,
		"days_per_season": days_per_season,
		"days_per_year": days_per_year,
		"progress_in_season": float(day_in_season) / float(days_per_season),
		"progress_in_year": float(day_of_year + 1) / float(days_per_year),
		"node_id": node_id,
		"instance_id": instance_id,
		"director_auto_run": director_auto_run,
		"active_events": active_events,
		"override_count": _override_events.size(),
	}


# --- Deterministic Weather Roller ---
func roll_weather(world_day: int, biome_id: String) -> Dictionary:
	var day: int = max(0, world_day)
	var norm_biome: String = biome_id if biome_id in BIOME_IDS else "realm_plains"
	var cal: Dictionary = get_calendar_state(day)
	var season_id: String = str(cal["season_id"])

	# Check active events for an explicit weather override (latest override wins)
	var active: Array = get_active_events(day, norm_biome)
	var override_weather: String = ""
	var overridden_by: String = ""
	for ev in active:
		var w_ovr: String = str(ev.get("weather_override", ""))
		if w_ovr != "" and w_ovr in WEATHER_KEYS:
			override_weather = w_ovr
			overridden_by = str(ev.get("id", ""))

	var seed_hash: int = _hash_int(world_seed, day, norm_biome + "|" + season_id)
	var intensity_hash: int = _hash_int(world_seed, day, "intensity|" + norm_biome)
	var intensity: float = 0.35 + (float(intensity_hash % 651) / 1000.0)

	if override_weather != "":
		return {
			"world_day": day,
			"biome_id": norm_biome,
			"season_id": season_id,
			"weather_key": override_weather,
			"weather_label": WEATHER_LABELS.get(override_weather, override_weather),
			"intensity": min(1.0, intensity + 0.15),
			"seed_hash": seed_hash,
			"source": "event_override",
			"overridden_by": overridden_by,
		}

	var base_weights: Dictionary = BIOME_WEATHER_WEIGHTS.get(norm_biome, BIOME_WEATHER_WEIGHTS["realm_plains"])
	var season_mods: Dictionary = SEASON_WEATHER_WEIGHT_MODS.get(season_id, {})
	var weights: Array = []
	var total_weight: int = 0
	for wkey in WEATHER_KEYS:
		var w: int = max(0, int(base_weights.get(wkey, 0)) + int(season_mods.get(wkey, 0)))
		weights.append(w)
		total_weight += w

	var chosen_key: String = "clear"
	if total_weight > 0:
		var roll: int = seed_hash % total_weight
		var acc: int = 0
		for i in range(WEATHER_KEYS.size()):
			acc += int(weights[i])
			if roll < acc:
				chosen_key = WEATHER_KEYS[i]
				break

	return {
		"world_day": day,
		"biome_id": norm_biome,
		"season_id": season_id,
		"weather_key": chosen_key,
		"weather_label": WEATHER_LABELS.get(chosen_key, chosen_key),
		"intensity": intensity,
		"seed_hash": seed_hash,
		"source": "deterministic_roll",
		"overridden_by": "",
	}


func roll_all_biomes_weather(world_day: int) -> Dictionary:
	var result: Dictionary = {}
	for biome_id in BIOME_IDS:
		result[biome_id] = roll_weather(world_day, biome_id)
	return result


# --- Seasonal Events Catalog & Active Events ---
func get_event_catalog(kind_filter: String = "") -> Array:
	var out: Array = []
	for event_id in SEASONAL_EVENTS_CATALOG.keys():
		var ev: Dictionary = SEASONAL_EVENTS_CATALOG[event_id]
		if kind_filter == "" or str(ev.get("kind", "")) == kind_filter:
			out.append(ev.duplicate(true))
	return out


func get_event_definition(event_id: String) -> Dictionary:
	if SEASONAL_EVENTS_CATALOG.has(event_id):
		return SEASONAL_EVENTS_CATALOG[event_id].duplicate(true)
	return {}


func _event_matches_biome(ev: Dictionary, biome_id: String) -> bool:
	if biome_id == "":
		return true
	var biomes: Array = ev.get("biomes", [])
	if biomes.size() == 0:
		return true
	return biome_id in biomes


func get_active_events(world_day: int, biome_id: String = "") -> Array:
	var day: int = max(0, world_day)
	var season_count: int = SEASONS.size()
	var days_per_year: int = days_per_season * season_count
	var day_of_year: int = day % days_per_year
	var season_index: int = int(day_of_year / days_per_season)
	var season_id: String = SEASONS[season_index]
	var day_in_season: int = (day_of_year % days_per_season) + 1

	var active: Array = []

	# 1. Recurring catalog events
	for event_id in SEASONAL_EVENTS_CATALOG.keys():
		var ev: Dictionary = SEASONAL_EVENTS_CATALOG[event_id]
		if str(ev.get("season", "")) != season_id:
			continue
		var start_d: int = int(ev.get("day_in_season", 1))
		var dur: int = max(1, int(ev.get("duration_days", 1)))
		# Clamp scheduled day into configured days_per_season for short test seasons
		var eff_start: int = min(start_d, days_per_season)
		if day_in_season >= eff_start and day_in_season < eff_start + dur:
			if _event_matches_biome(ev, biome_id):
				var entry: Dictionary = ev.duplicate(true)
				entry["source"] = "catalog"
				active.append(entry)

	# 2. Host-scheduled or federation-synced overrides
	for ovr_id in _override_events.keys():
		var ovr: Dictionary = _override_events[ovr_id]
		if bool(ovr.get("cleared", false)):
			continue
		var o_start: int = int(ovr.get("start_day", 0))
		var o_dur: int = max(1, int(ovr.get("duration_days", 1)))
		if day >= o_start and day < o_start + o_dur:
			if _event_matches_biome(ovr, biome_id):
				var entry: Dictionary = ovr.duplicate(true)
				entry["source"] = "override"
				active.append(entry)

	return active


# --- Event Override API (host-scheduled or federation-synced) ---
func schedule_event_override(
	event_id: String,
	start_day: int,
	duration_days: int = 1,
	biome_filter: Array = [],
	extra_data: Dictionary = {},
	idempotency_key: String = "",
	actor_npub: String = "",
	event_ts: int = 0
) -> Dictionary:
	var has_def: bool = SEASONAL_EVENTS_CATALOG.has(event_id)
	if not has_def and str(extra_data.get("kind", "")) == "":
		return {"ok": false, "reason": "unknown_event_id", "event_id": event_id}

	var next_seq: int = seq + 1
	var ts_val: int = event_ts if event_ts > 0 else max(last_ts + 1, int(Time.get_unix_time_from_system()))
	var idem_key: String = idempotency_key if idempotency_key != "" else _make_idempotency_key("ovr", node_id, next_seq, ts_val, event_id + ":" + str(start_day))

	if _has_applied_id(idem_key):
		return {"ok": true, "applied": false, "reason": "duplicate_idempotency_key", "idempotency_key": idem_key}

	var base_def: Dictionary = get_event_definition(event_id) if has_def else {}
	var ovr_id: String = str(extra_data.get("override_id", "ovr:%s:%d" % [event_id, max(0, start_day)]))
	var ovr_kind: String = str(extra_data.get("kind", base_def.get("kind", "festival")))
	if not (ovr_kind in EVENT_KINDS):
		return {"ok": false, "reason": "invalid_event_kind", "kind": ovr_kind}

	var ovr_mods: Dictionary = base_def.get("modifiers", {}).duplicate(true)
	if extra_data.has("modifiers") and typeof(extra_data["modifiers"]) == TYPE_DICTIONARY:
		for mk in extra_data["modifiers"].keys():
			ovr_mods[mk] = extra_data["modifiers"][mk]

	var override_record = {
		"override_id": ovr_id,
		"id": event_id,
		"kind": ovr_kind,
		"label": str(extra_data.get("label", base_def.get("label", event_id))),
		"description": str(extra_data.get("description", base_def.get("description", ""))),
		"start_day": max(0, start_day),
		"duration_days": max(1, duration_days),
		"biomes": biome_filter.duplicate(),
		"weather_override": str(extra_data.get("weather_override", base_def.get("weather_override", ""))),
		"modifiers": ovr_mods,
		"cleared": false,
		"actor_npub": actor_npub,
		"idempotency_key": idem_key,
		"lww": {"seq": next_seq, "ts": ts_val, "node_id": node_id, "id": idem_key},
	}

	seq = next_seq
	last_ts = ts_val
	last_event_id = idem_key
	_override_events[ovr_id] = override_record
	_record_applied_id(idem_key)
	_push_event_log({"type": "event_override", "override_id": ovr_id, "event_id": event_id, "seq": seq, "ts": ts_val})

	return {
		"ok": true,
		"applied": true,
		"override_id": ovr_id,
		"event_id": event_id,
		"idempotency_key": idem_key,
		"override": override_record.duplicate(true),
	}


func clear_event_override(
	override_id: String,
	idempotency_key: String = "",
	actor_npub: String = "",
	event_ts: int = 0
) -> Dictionary:
	if not _override_events.has(override_id):
		return {"ok": false, "reason": "override_not_found", "override_id": override_id}

	var next_seq: int = seq + 1
	var ts_val: int = event_ts if event_ts > 0 else max(last_ts + 1, int(Time.get_unix_time_from_system()))
	var idem_key: String = idempotency_key if idempotency_key != "" else _make_idempotency_key("clr", node_id, next_seq, ts_val, override_id)
	if _has_applied_id(idem_key):
		return {"ok": true, "applied": false, "reason": "duplicate_idempotency_key", "idempotency_key": idem_key}

	var rec: Dictionary = _override_events[override_id]
	rec["cleared"] = true
	rec["actor_npub"] = actor_npub
	rec["idempotency_key"] = idem_key
	rec["lww"] = {"seq": next_seq, "ts": ts_val, "node_id": node_id, "id": idem_key}
	_override_events[override_id] = rec

	seq = next_seq
	last_ts = ts_val
	last_event_id = idem_key
	_record_applied_id(idem_key)
	_push_event_log({"type": "event_clear", "override_id": override_id, "seq": seq, "ts": ts_val})
	return {"ok": true, "applied": true, "override_id": override_id, "idempotency_key": idem_key}


# --- Gameplay Modifier Resolver ---
static func _merge_modifier_dict(target: Dictionary, layer: Dictionary) -> void:
	for k in layer.keys():
		if not target.has(k):
			continue
		var v: float = float(layer[k])
		if k.ends_with("_mult"):
			target[k] = float(target[k]) * v
		else:
			target[k] = float(target[k]) + v


func get_active_modifiers(world_day: int, biome_id: String) -> Dictionary:
	var day: int = max(0, world_day)
	var norm_biome: String = biome_id if biome_id in BIOME_IDS else "realm_plains"
	var cal: Dictionary = get_calendar_state(day)
	var season_id: String = str(cal["season_id"])
	var weather: Dictionary = roll_weather(day, norm_biome)
	var weather_key: String = str(weather["weather_key"])
	var active: Array = get_active_events(day, norm_biome)

	var mods: Dictionary = BASE_MODIFIERS.duplicate(true)
	_merge_modifier_dict(mods, SEASON_MODIFIERS.get(season_id, {}))
	_merge_modifier_dict(mods, BIOME_AMBIENCE_MODIFIERS.get(norm_biome, {}))
	_merge_modifier_dict(mods, WEATHER_MODIFIERS.get(weather_key, {}))

	var event_ids: Array = []
	for ev in active:
		event_ids.append(str(ev.get("id", "")))
		var ev_mods: Dictionary = ev.get("modifiers", {})
		_merge_modifier_dict(mods, ev_mods)

	# Guard safe gameplay bounds
	mods["visibility_mult"] = clamp(float(mods["visibility_mult"]), 0.30, 1.50)
	mods["crop_yield_mult"] = clamp(float(mods["crop_yield_mult"]), 0.25, 3.00)
	mods["market_bonus_mult"] = clamp(float(mods["market_bonus_mult"]), 0.50, 2.50)
	mods["travel_speed_mult"] = clamp(float(mods["travel_speed_mult"]), 0.50, 1.50)
	mods["stamina_drain_mult"] = clamp(float(mods["stamina_drain_mult"]), 0.50, 2.00)
	mods["scatter_ambience_intensity"] = clamp(float(mods["scatter_ambience_intensity"]), 0.25, 2.50)
	mods["corruption_pressure_delta"] = clamp(float(mods["corruption_pressure_delta"]), -0.50, 1.00)
	mods["light_level_delta"] = clamp(float(mods["light_level_delta"]), -0.40, 0.40)

	mods["world_day"] = day
	mods["season_id"] = season_id
	mods["biome_id"] = norm_biome
	mods["weather_key"] = weather_key
	mods["active_event_ids"] = event_ids
	return mods


func get_biome_ambience_payload(world_day: int, biome_id: String) -> Dictionary:
	var weather: Dictionary = roll_weather(world_day, biome_id)
	var mods: Dictionary = get_active_modifiers(world_day, biome_id)
	return {
		"world_day": int(mods["world_day"]),
		"biome_id": str(mods["biome_id"]),
		"season_id": str(mods["season_id"]),
		"weather_key": str(weather["weather_key"]),
		"weather_label": str(weather["weather_label"]),
		"intensity": float(weather["intensity"]),
		"visibility_mult": float(mods["visibility_mult"]),
		"scatter_ambience_intensity": float(mods["scatter_ambience_intensity"]),
		"corruption_pressure_delta": float(mods["corruption_pressure_delta"]),
		"light_level_delta": float(mods["light_level_delta"]),
		"active_event_ids": mods["active_event_ids"],
	}


# --- Federation Sync Export / Import (kind: 30078, LWW) ---
func export_calendar_event(
	event_type: String,
	data: Dictionary,
	idempotency_key: String = "",
	actor_npub: String = "",
	ts_override: int = 0
) -> Dictionary:
	var next_seq: int = seq + 1
	var ts_val: int = ts_override if ts_override > 0 else max(last_ts + 1, int(Time.get_unix_time_from_system()))
	var idem_key: String = idempotency_key if idempotency_key != "" else _make_idempotency_key("cal", node_id, next_seq, ts_val, event_type)
	var prev_id: String = last_event_id

	var payload = {
		"seq": next_seq,
		"instance": instance_id,
		"ts": ts_val,
		"type": event_type,
		"prev": prev_id,
		"data": data.duplicate(true),
	}

	var tags = [
		["d", FED_D_TAG],
		["t", FED_T_TAG],
		["node", node_id],
		["idempotency-key", idem_key],
		["actor-npub", actor_npub],
	]

	seq = next_seq
	last_ts = ts_val
	last_event_id = idem_key
	_record_applied_id(idem_key)

	return {
		"id": idem_key,
		"kind": FED_KIND,
		"created_at": ts_val,
		"tags": tags,
		"content": JSON.stringify(payload),
		"payload": payload,
	}


static func _get_tag_value(tags: Array, key: String) -> String:
	for entry in tags:
		if typeof(entry) == TYPE_ARRAY and entry.size() >= 2 and str(entry[0]) == key:
			return str(entry[1])
	return ""


func import_calendar_event(envelope: Dictionary) -> Dictionary:
	if int(envelope.get("kind", -1)) != FED_KIND:
		return {"ok": false, "applied": false, "reason": "invalid_kind"}

	var tags: Array = envelope.get("tags", [])
	if _get_tag_value(tags, "d") != FED_D_TAG:
		return {"ok": false, "applied": false, "reason": "invalid_d_tag"}
	if _get_tag_value(tags, "t") != FED_T_TAG:
		return {"ok": false, "applied": false, "reason": "invalid_t_tag"}

	var src_node: String = _get_tag_value(tags, "node")
	if src_node == "":
		return {"ok": false, "applied": false, "reason": "missing_node_tag"}

	var idem_key: String = _get_tag_value(tags, "idempotency-key")
	if idem_key == "":
		idem_key = str(envelope.get("id", ""))
	if idem_key == "":
		return {"ok": false, "applied": false, "reason": "missing_idempotency_key"}

	if _has_applied_id(idem_key):
		return {"ok": true, "applied": false, "reason": "duplicate_idempotency_key", "idempotency_key": idem_key}

	var actor_npub: String = _get_tag_value(tags, "actor-npub")

	var payload: Dictionary = {}
	if envelope.has("content") and typeof(envelope["content"]) == TYPE_STRING and str(envelope["content"]) != "":
		var parsed = JSON.parse_string(str(envelope["content"]))
		if typeof(parsed) == TYPE_DICTIONARY:
			payload = parsed
		else:
			return {"ok": false, "applied": false, "reason": "invalid_json_content"}
	elif envelope.has("payload") and typeof(envelope["payload"]) == TYPE_DICTIONARY:
		payload = envelope["payload"]
	else:
		return {"ok": false, "applied": false, "reason": "missing_payload"}

	var ev_seq: int = int(payload.get("seq", 0))
	var ev_ts: int = int(payload.get("ts", int(envelope.get("created_at", 0))))
	var ev_type: String = str(payload.get("type", ""))
	var ev_data: Dictionary = payload.get("data", {}) if typeof(payload.get("data", {})) == TYPE_DICTIONARY else {}
	var incoming_lww = {"seq": ev_seq, "ts": ev_ts, "node_id": src_node, "id": idem_key}

	var applied: bool = false
	var reason: String = "unsupported_type"

	if ev_type == "calendar_state":
		if compare_lww(incoming_lww, _lww_state) > 0:
			_lww_state = incoming_lww
			if ev_data.has("world_seed"):
				world_seed = int(ev_data["world_seed"])
			if ev_data.has("days_per_season"):
				days_per_season = max(1, int(ev_data["days_per_season"]))
			if ev_data.has("current_world_day"):
				current_world_day = max(0, int(ev_data["current_world_day"]))
			if ev_data.has("director_auto_run"):
				director_auto_run = bool(ev_data["director_auto_run"])
			if ev_seq > seq:
				seq = ev_seq
			if ev_ts > last_ts:
				last_ts = ev_ts
			last_event_id = idem_key
			applied = true
			reason = "applied_calendar_state"
		else:
			reason = "lost_lww"
	elif ev_type == "event_override":
		var event_id: String = str(ev_data.get("id", ev_data.get("event_id", "")))
		var ovr_id: String = str(ev_data.get("override_id", "ovr:%s:%d" % [event_id, int(ev_data.get("start_day", 0))]))
		var existing_lww: Dictionary = _override_events[ovr_id].get("lww", {"seq": -1, "ts": -1, "node_id": "", "id": ""}) if _override_events.has(ovr_id) else {"seq": -1, "ts": -1, "node_id": "", "id": ""}
		if compare_lww(incoming_lww, existing_lww) > 0:
			var rec: Dictionary = ev_data.duplicate(true)
			rec["override_id"] = ovr_id
			rec["id"] = event_id
			rec["cleared"] = bool(ev_data.get("cleared", false))
			rec["actor_npub"] = actor_npub
			rec["idempotency_key"] = idem_key
			rec["lww"] = incoming_lww
			_override_events[ovr_id] = rec
			if ev_seq > seq:
				seq = ev_seq
			if ev_ts > last_ts:
				last_ts = ev_ts
			last_event_id = idem_key
			applied = true
			reason = "applied_event_override"
		else:
			reason = "lost_lww"
	elif ev_type == "event_clear":
		var clr_id: String = str(ev_data.get("override_id", ""))
		if clr_id != "":
			var cur_lww: Dictionary = _override_events[clr_id].get("lww", {"seq": -1, "ts": -1, "node_id": "", "id": ""}) if _override_events.has(clr_id) else {"seq": -1, "ts": -1, "node_id": "", "id": ""}
			if compare_lww(incoming_lww, cur_lww) > 0:
				var rec: Dictionary = _override_events.get(clr_id, {"override_id": clr_id}).duplicate(true)
				rec["cleared"] = true
				rec["actor_npub"] = actor_npub
				rec["idempotency_key"] = idem_key
				rec["lww"] = incoming_lww
				_override_events[clr_id] = rec
				if ev_seq > seq:
					seq = ev_seq
				if ev_ts > last_ts:
					last_ts = ev_ts
				last_event_id = idem_key
				applied = true
				reason = "applied_event_clear"
			else:
				reason = "lost_lww"
		else:
			reason = "missing_override_id"

	_record_applied_id(idem_key)
	_push_event_log({"type": ev_type, "id": idem_key, "node": src_node, "seq": ev_seq, "ts": ev_ts, "applied": applied, "reason": reason})

	return {
		"ok": true,
		"applied": applied,
		"reason": reason,
		"type": ev_type,
		"seq": ev_seq,
		"node_id": src_node,
		"idempotency_key": idem_key,
	}


# --- Controller / KBM UI Snapshot ---
func build_calendar_ui_snapshot(world_day: int = -1, biome_id: String = "realm_plains") -> Dictionary:
	var day: int = current_world_day if world_day < 0 else max(0, world_day)
	var cal: Dictionary = get_calendar_state(day)
	var weather: Dictionary = roll_weather(day, biome_id)
	var mods: Dictionary = get_active_modifiers(day, biome_id)
	var badges: Array = []
	for ev in cal["active_events"]:
		if _event_matches_biome(ev, str(mods["biome_id"])):
			badges.append({
				"id": str(ev.get("id", "")),
				"kind": str(ev.get("kind", "")),
				"label": str(ev.get("label", "")),
				"description": str(ev.get("description", "")),
				"source": str(ev.get("source", "catalog")),
			})

	var mod_chips: Array = [
		{"key": "crop_yield_mult", "label": "Crops", "value": snapped(float(mods["crop_yield_mult"]), 0.01)},
		{"key": "market_bonus_mult", "label": "Market", "value": snapped(float(mods["market_bonus_mult"]), 0.01)},
		{"key": "visibility_mult", "label": "Visibility", "value": snapped(float(mods["visibility_mult"]), 0.01)},
		{"key": "corruption_pressure_delta", "label": "Corruption", "value": snapped(float(mods["corruption_pressure_delta"]), 0.01)},
		{"key": "stamina_drain_mult", "label": "Stamina", "value": snapped(float(mods["stamina_drain_mult"]), 0.01)},
	]

	return {
		"title": "%s — Day %d, Year %d" % [str(cal["season_label"]), int(cal["day_in_season"]), int(cal["year"])],
		"subtitle": "%s · %s" % [str(weather["weather_label"]), str(mods["biome_id"]).replace("_", " ").capitalize()],
		"world_day": day,
		"year": int(cal["year"]),
		"season_id": str(cal["season_id"]),
		"season_label": str(cal["season_label"]),
		"day_in_season": int(cal["day_in_season"]),
		"days_per_season": int(cal["days_per_season"]),
		"progress_in_season": float(cal["progress_in_season"]),
		"biome_id": str(mods["biome_id"]),
		"weather_key": str(weather["weather_key"]),
		"weather_label": str(weather["weather_label"]),
		"weather_intensity": snapped(float(weather["intensity"]), 0.01),
		"event_badges": badges,
		"modifier_chips": mod_chips,
		"director_auto_run": director_auto_run,
		"controls": {
			"kbm": {"toggle_panel": "K", "next_day_preview": "Right", "prev_day_preview": "Left", "close": "Esc"},
			"gamepad": {"toggle_panel": "Select", "next_day_preview": "RB", "prev_day_preview": "LB", "close": "B"},
		},
		"focus_order": ["season_header", "weather_strip", "event_badges", "modifier_chips", "close_button"],
	}


# --- JSON-Safe Serialization ---
func to_dict() -> Dictionary:
	return {
		"version": 1,
		"world_seed": world_seed,
		"days_per_season": days_per_season,
		"node_id": node_id,
		"instance_id": instance_id,
		"director_auto_run": director_auto_run,
		"current_world_day": current_world_day,
		"seq": seq,
		"last_event_id": last_event_id,
		"last_ts": last_ts,
		"applied_ids": _applied_ids.duplicate(),
		"override_events": _override_events.duplicate(true),
		"lww_state": _lww_state.duplicate(true),
		"event_log": _event_log.duplicate(true),
	}


func from_dict(d: Dictionary) -> bool:
	if typeof(d) != TYPE_DICTIONARY or d.is_empty():
		return false
	world_seed = int(d.get("world_seed", world_seed))
	days_per_season = max(1, int(d.get("days_per_season", DEFAULT_DAYS_PER_SEASON)))
	var n_id: String = str(d.get("node_id", DEFAULT_NODE_ID))
	node_id = n_id if n_id in SUPPORTED_NODES else DEFAULT_NODE_ID
	instance_id = str(d.get("instance_id", "world-default"))
	director_auto_run = bool(d.get("director_auto_run", DIRECTOR_AUTO_RUN_DEFAULT))
	current_world_day = max(0, int(d.get("current_world_day", 0)))
	seq = max(0, int(d.get("seq", 0)))
	last_event_id = str(d.get("last_event_id", ""))
	last_ts = int(d.get("last_ts", 0))

	_applied_ids.clear()
	_applied_set.clear()
	var saved_ids: Array = d.get("applied_ids", [])
	for raw_id in saved_ids:
		_record_applied_id(str(raw_id))

	_override_events.clear()
	var saved_ovrs: Dictionary = d.get("override_events", {})
	if typeof(saved_ovrs) == TYPE_DICTIONARY:
		for ok in saved_ovrs.keys():
			if typeof(saved_ovrs[ok]) == TYPE_DICTIONARY:
				_override_events[str(ok)] = saved_ovrs[ok].duplicate(true)

	var saved_lww: Dictionary = d.get("lww_state", {})
	if typeof(saved_lww) == TYPE_DICTIONARY:
		_lww_state = {
			"seq": int(saved_lww.get("seq", -1)),
			"ts": int(saved_lww.get("ts", -1)),
			"node_id": str(saved_lww.get("node_id", "")),
			"id": str(saved_lww.get("id", "")),
		}

	_event_log.clear()
	var saved_log: Array = d.get("event_log", [])
	if typeof(saved_log) == TYPE_ARRAY:
		for item in saved_log:
			if typeof(item) == TYPE_DICTIONARY:
				_push_event_log(item)

	return true


# --- Headless Selftest (Godot 4.8 safe: load() + untyped vars, zero ClassName.new()) ---
static func selftest() -> Array:
	var results: Array = []
	var _script = load("res://scripts/weather_seasons.gd")
	if _script == null:
		return ["weather_seasons: load_script failed"]

	var ws = _script.new(4242, 28, "argutara", "test-instance")
	var ws_vanilla = _script.new(4242, 28, "vanilla", "test-instance")
	var ws_hybrid = _script.new(4242, 28, "hybrid", "test-instance")

	# 1. Director auto-run defaults OFF
	results.append({
		"name": "director_default_off",
		"ok": ws.director_auto_run == false,
		"detail": str(ws.director_auto_run),
	})

	# 2. Calendar transitions across all 4 seasons and year boundary
	var cal0 = ws.get_calendar_state(0)
	var cal28 = ws.get_calendar_state(28)
	var cal56 = ws.get_calendar_state(56)
	var cal84 = ws.get_calendar_state(84)
	var cal112 = ws.get_calendar_state(112)
	var seasons_ok = (
		str(cal0["season_id"]) == "thaw"
		and str(cal28["season_id"]) == "highsun"
		and str(cal56["season_id"]) == "reaping"
		and str(cal84["season_id"]) == "frost"
		and int(cal112["year"]) == 2
		and str(cal112["season_id"]) == "thaw"
	)
	results.append({"name": "calendar_seasons_rollover", "ok": seasons_ok, "detail": "%s/%s/%s/%s/Y%d" % [cal0["season_id"], cal28["season_id"], cal56["season_id"], cal84["season_id"], int(cal112["year"])]})

	# 3. Deterministic weather keys across all 8 biomes + cross-node parity
	var weather_ok = true
	for b in _script.BIOME_IDS:
		var w_a = ws.roll_weather(17, b)
		var w_v = ws_vanilla.roll_weather(17, b)
		var w_h = ws_hybrid.roll_weather(17, b)
		if not (str(w_a["weather_key"]) in _script.WEATHER_KEYS):
			weather_ok = false
		if str(w_a["weather_key"]) != str(w_v["weather_key"]) or str(w_a["weather_key"]) != str(w_h["weather_key"]):
			weather_ok = false
	results.append({"name": "weather_determinism_all_biomes", "ok": weather_ok, "detail": "8 biomes x 3 nodes"})

	# 4. Catalog covers festival, harvest, omen with no spawn flags
	var fest_count = ws.get_event_catalog("festival").size()
	var harv_count = ws.get_event_catalog("harvest").size()
	var omen_count = ws.get_event_catalog("omen").size()
	results.append({
		"name": "catalog_categories",
		"ok": fest_count >= 3 and harv_count >= 3 and omen_count >= 4,
		"detail": "fest=%d harv=%d omen=%d" % [fest_count, harv_count, omen_count],
	})

	# 5. Active modifiers reflect harvest day & omen effects
	var mods_reap = ws.get_active_modifiers(56 + 11, "realm_plains")
	var mods_red_moon = ws.get_active_modifiers(56 + 27, "hollow")
	var mods_ok = float(mods_reap["crop_yield_mult"]) > 1.3 and float(mods_red_moon["corruption_pressure_delta"]) > 0.3
	results.append({"name": "active_modifiers", "ok": mods_ok, "detail": "reap_crop=%.2f redmoon_corr=%.2f" % [float(mods_reap["crop_yield_mult"]), float(mods_red_moon["corruption_pressure_delta"])]})

	# 6. Event override + idempotency dedup
	var ovr1 = ws.schedule_event_override("sunturn_fair", 5, 2, ["realm_plains"], {}, "idem-ovr-1", "npub1host", 1000)
	var ovr_dup = ws.schedule_event_override("sunturn_fair", 5, 2, ["realm_plains"], {}, "idem-ovr-1", "npub1host", 1001)
	var ovr_ok = bool(ovr1.get("ok", false)) and bool(ovr1.get("applied", false)) and not bool(ovr_dup.get("applied", true))
	results.append({"name": "override_idempotency", "ok": ovr_ok, "detail": str(ovr_dup.get("reason", ""))})

	# 7. Federation export/import round-trip + LWW precedence + dedup
	var env = ws.export_calendar_event("calendar_state", {"world_seed": 4242, "days_per_season": 28, "current_world_day": 14, "director_auto_run": false}, "idem-fed-100", "npub1host", 2000)
	var env_ok = int(env.get("kind", -1)) == 30078
	var imp1 = ws_vanilla.import_calendar_event(env)
	var imp_dup = ws_vanilla.import_calendar_event(env)
	var stale_env = {
		"id": "idem-fed-stale",
		"kind": 30078,
		"created_at": 1999,
		"tags": [["d", "argutara-calendar"], ["t", "argutus-fed"], ["node", "hybrid"], ["idempotency-key", "idem-fed-stale"], ["actor-npub", "npub1peer"]],
		"content": JSON.stringify({"seq": 1, "instance": "test-instance", "ts": 1999, "type": "calendar_state", "prev": "", "data": {"current_world_day": 3}}),
	}
	var imp_stale = ws_vanilla.import_calendar_event(stale_env)
	var fed_ok = env_ok and bool(imp1.get("applied", false)) and not bool(imp_dup.get("applied", true)) and not bool(imp_stale.get("applied", true)) and ws_vanilla.current_world_day == 14
	results.append({"name": "federation_sync_lww", "ok": fed_ok, "detail": "day=%d stale=%s" % [ws_vanilla.current_world_day, str(imp_stale.get("reason", ""))]})

	# 8. MAX_APPLIED_IDS constant verification
	results.append({"name": "max_applied_ids", "ok": _script.MAX_APPLIED_IDS == 8192, "detail": str(_script.MAX_APPLIED_IDS)})

	# 9. Controller/KBM UI snapshot check
	var snap = ws.build_calendar_ui_snapshot(14, "marsh")
	var snap_ok = snap.has("controls") and snap.has("event_badges") and snap.has("modifier_chips") and snap.has("title")
	results.append({"name": "ui_snapshot", "ok": snap_ok, "detail": str(snap.get("title", ""))})

	# 10. JSON-safe to_dict / from_dict round-trip
	var json_str = JSON.stringify(ws.to_dict())
	var parsed = JSON.parse_string(json_str)
	var ws_restored = _script.new()
	var rt_ok = typeof(parsed) == TYPE_DICTIONARY and ws_restored.from_dict(parsed) and ws_restored.world_seed == ws.world_seed and ws_restored.seq == ws.seq
	results.append({"name": "json_roundtrip", "ok": rt_ok, "detail": "bytes=%d" % json_str.length()})

	var failures: Array = []
	for r in results:
		if not bool(r.get("ok", false)):
			failures.append("weather_seasons: " + str(r.get("name", "?")) + " " + str(r.get("detail", "")))
	return failures
