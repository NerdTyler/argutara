# SPDX-License-Identifier: MIT
# Argutara — Fishing Loot Module (Round 6, Lane 6)
# Clean-room dark-fantasy biome catch tables across all 8 Argutara biomes,
# weather & time-of-day modifiers, deterministic seeded rolling, treasure roll
# rules (no boss drops, no burned currency), UI snapshot (KBM + controller
# parity), and Federation kind-30078 sync serialization.
#
# Director default: OFF.
class_name FishingLoot
extends RefCounted

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_DOMAIN := "argutara-fishing-loot"
const FED_NETWORK_TAG := "argutus-fed"
const MAX_APPLIED_IDS := 8192

const BIOMES := [
	"realm_plains",
	"taiga",
	"marsh",
	"highland",
	"coast",
	"ashland",
	"emberdeep",
	"hollow",
]

const WEATHERS := ["clear", "rain", "fog", "storm", "ashfall"]
const TIMES_OF_DAY := ["dawn", "day", "dusk", "night"]
const CATEGORIES := ["fish", "junk", "reagent", "treasure"]

# Base category weights before weather/time/luck adjustments.
const BASE_CATEGORY_WEIGHTS := {
	"fish": 58.0,
	"junk": 20.0,
	"reagent": 15.0,
	"treasure": 7.0,
}

# Multiplicative category modifiers by weather.
const WEATHER_MODIFIERS := {
	"clear": {"fish": 1.0, "junk": 1.0, "reagent": 0.95, "treasure": 1.0},
	"rain": {"fish": 1.25, "junk": 0.85, "reagent": 1.15, "treasure": 1.05},
	"fog": {"fish": 1.05, "junk": 0.90, "reagent": 1.35, "treasure": 1.20},
	"storm": {"fish": 0.90, "junk": 1.25, "reagent": 1.20, "treasure": 1.45},
	"ashfall": {"fish": 0.75, "junk": 1.15, "reagent": 1.40, "treasure": 1.30},
}

# Multiplicative category modifiers by time of day.
const TIME_MODIFIERS := {
	"dawn": {"fish": 1.20, "junk": 0.95, "reagent": 1.15, "treasure": 1.05},
	"day": {"fish": 1.0, "junk": 1.05, "reagent": 0.90, "treasure": 0.95},
	"dusk": {"fish": 1.18, "junk": 0.90, "reagent": 1.20, "treasure": 1.15},
	"night": {"fish": 0.92, "junk": 0.85, "reagent": 1.35, "treasure": 1.35},
}

# Biome catch tables across all 8 Argutara biomes.
const CATCH_TABLES := {
	"realm_plains": {
		"fish": [
			{"id": "reed_perch", "name": "Reed Perch", "weight": 40, "rarity": "common", "value": 8},
			{"id": "meadow_trout", "name": "Meadow Trout", "weight": 35, "rarity": "common", "value": 10},
			{"id": "silver_dace", "name": "Silver Dace", "weight": 20, "rarity": "uncommon", "value": 16},
		],
		"junk": [
			{"id": "frayed_twine", "name": "Frayed Twine", "weight": 45, "rarity": "common", "value": 1},
			{"id": "sodden_boot", "name": "Sodden Boot", "weight": 35, "rarity": "common", "value": 2},
			{"id": "bent_spindle", "name": "Bent Spindle", "weight": 20, "rarity": "common", "value": 3},
		],
		"reagent": [
			{"id": "bloodwort_leaf", "name": "Bloodwort Leaf", "weight": 45, "rarity": "common", "value": 6},
			{"id": "crushed_moss", "name": "Crushed Moss", "weight": 35, "rarity": "common", "value": 5},
			{"id": "amber_resin", "name": "Amber Resin", "weight": 20, "rarity": "uncommon", "value": 18},
		],
		"treasure": [
			{"id": "grave_token", "name": "Grave Token", "weight": 40, "rarity": "rare", "value": 45},
			{"id": "relic_shard", "name": "Relic Shard", "weight": 35, "rarity": "rare", "value": 55},
			{"id": "sunken_signet", "name": "Sunken Signet", "weight": 25, "rarity": "epic", "value": 85},
		],
	},
	"taiga": {
		"fish": [
			{"id": "frost_char", "name": "Frost Char", "weight": 40, "rarity": "common", "value": 11},
			{"id": "pine_pike", "name": "Pine Pike", "weight": 35, "rarity": "uncommon", "value": 18},
			{"id": "pale_grayling", "name": "Pale Grayling", "weight": 25, "rarity": "uncommon", "value": 20},
		],
		"junk": [
			{"id": "cracked_lantern_rim", "name": "Cracked Lantern Rim", "weight": 40, "rarity": "common", "value": 2},
			{"id": "frozen_rope_coil", "name": "Frozen Rope Coil", "weight": 40, "rarity": "common", "value": 2},
			{"id": "split_oar_blade", "name": "Split Oar Blade", "weight": 20, "rarity": "common", "value": 3},
		],
		"reagent": [
			{"id": "pine_pitch", "name": "Pine Pitch", "weight": 45, "rarity": "common", "value": 7},
			{"id": "hollow_dew_vial", "name": "Hollow Dew Vial", "weight": 30, "rarity": "uncommon", "value": 16},
			{"id": "clove_bark", "name": "Clove Bark", "weight": 25, "rarity": "uncommon", "value": 12},
		],
		"treasure": [
			{"id": "cairn_key_fragment", "name": "Cairn Key Fragment", "weight": 40, "rarity": "rare", "value": 50},
			{"id": "relic_shard", "name": "Relic Shard", "weight": 35, "rarity": "rare", "value": 55},
			{"id": "voidglass_sliver", "name": "Voidglass Sliver", "weight": 25, "rarity": "epic", "value": 90},
		],
	},
	"marsh": {
		"fish": [
			{"id": "mire_catfish", "name": "Mire Catfish", "weight": 45, "rarity": "common", "value": 9},
			{"id": "sedge_eel", "name": "Sedge Eel", "weight": 35, "rarity": "uncommon", "value": 15},
			{"id": "blind_loach", "name": "Blind Loach", "weight": 20, "rarity": "uncommon", "value": 19},
		],
		"junk": [
			{"id": "peat_clump", "name": "Peat Clump", "weight": 40, "rarity": "common", "value": 1},
			{"id": "rusted_hook", "name": "Rusted Hook", "weight": 35, "rarity": "common", "value": 2},
			{"id": "moth_eaten_satchel", "name": "Moth-Eaten Satchel", "weight": 25, "rarity": "common", "value": 3},
		],
		"reagent": [
			{"id": "bog_charcoal", "name": "Bog Charcoal", "weight": 40, "rarity": "common", "value": 8},
			{"id": "sedge_root", "name": "Sedge Root", "weight": 35, "rarity": "common", "value": 7},
			{"id": "bitter_fennel", "name": "Bitter Fennel", "weight": 25, "rarity": "uncommon", "value": 14},
		],
		"treasure": [
			{"id": "grave_token", "name": "Grave Token", "weight": 45, "rarity": "rare", "value": 45},
			{"id": "sunken_signet", "name": "Sunken Signet", "weight": 30, "rarity": "rare", "value": 65},
			{"id": "voidglass_sliver", "name": "Voidglass Sliver", "weight": 25, "rarity": "epic", "value": 90},
		],
	},
	"highland": {
		"fish": [
			{"id": "crag_trout", "name": "Crag Trout", "weight": 45, "rarity": "common", "value": 12},
			{"id": "slate_minnow", "name": "Slate Minnow", "weight": 30, "rarity": "common", "value": 10},
			{"id": "wind_salmon", "name": "Wind Salmon", "weight": 25, "rarity": "uncommon", "value": 22},
		],
		"junk": [
			{"id": "chipped_whetstone", "name": "Chipped Whetstone", "weight": 40, "rarity": "common", "value": 3},
			{"id": "snap_buckle", "name": "Snapped Buckle", "weight": 35, "rarity": "common", "value": 2},
			{"id": "slate_shingle", "name": "Slate Shingle", "weight": 25, "rarity": "common", "value": 1},
		],
		"reagent": [
			{"id": "granite_moss", "name": "Granite Moss", "weight": 40, "rarity": "common", "value": 8},
			{"id": "pale_lichen", "name": "Pale Lichen", "weight": 35, "rarity": "uncommon", "value": 14},
			{"id": "iron_filings", "name": "Iron Filings", "weight": 25, "rarity": "uncommon", "value": 15},
		],
		"treasure": [
			{"id": "relic_shard", "name": "Relic Shard", "weight": 40, "rarity": "rare", "value": 55},
			{"id": "cairn_key_fragment", "name": "Cairn Key Fragment", "weight": 35, "rarity": "rare", "value": 50},
			{"id": "embersteel_shard", "name": "Embersteel Shard", "weight": 25, "rarity": "epic", "value": 95},
		],
	},
	"coast": {
		"fish": [
			{"id": "brine_cod", "name": "Brine Cod", "weight": 40, "rarity": "common", "value": 10},
			{"id": "gull_herring", "name": "Gull Herring", "weight": 35, "rarity": "common", "value": 9},
			{"id": "lantern_mackerel", "name": "Lantern Mackerel", "weight": 25, "rarity": "uncommon", "value": 19},
		],
		"junk": [
			{"id": "barnacle_jar", "name": "Barnacle Jar", "weight": 40, "rarity": "common", "value": 2},
			{"id": "tangled_net", "name": "Tangled Net", "weight": 35, "rarity": "common", "value": 2},
			{"id": "drift_cask_stave", "name": "Drift Cask Stave", "weight": 25, "rarity": "common", "value": 3},
		],
		"reagent": [
			{"id": "silver_kelp", "name": "Silver Kelp", "weight": 40, "rarity": "common", "value": 9},
			{"id": "sea_thrift", "name": "Sea Thrift", "weight": 35, "rarity": "common", "value": 8},
			{"id": "kelp_ash", "name": "Kelp Ash", "weight": 25, "rarity": "uncommon", "value": 14},
		],
		"treasure": [
			{"id": "sunken_signet", "name": "Sunken Signet", "weight": 40, "rarity": "rare", "value": 65},
			{"id": "grave_token", "name": "Grave Token", "weight": 35, "rarity": "rare", "value": 45},
			{"id": "relic_shard", "name": "Relic Shard", "weight": 25, "rarity": "epic", "value": 75},
		],
	},
	"ashland": {
		"fish": [
			{"id": "soot_barbel", "name": "Soot Barbel", "weight": 45, "rarity": "uncommon", "value": 16},
			{"id": "cinder_carp", "name": "Cinder Carp", "weight": 35, "rarity": "uncommon", "value": 21},
			{"id": "gray_sculpin", "name": "Gray Sculpin", "weight": 20, "rarity": "rare", "value": 28},
		],
		"junk": [
			{"id": "pumice_chunk", "name": "Pumice Chunk", "weight": 40, "rarity": "common", "value": 2},
			{"id": "scorched_tin", "name": "Scorched Tin", "weight": 35, "rarity": "common", "value": 2},
			{"id": "ash_rag", "name": "Ash-Stiffened Rag", "weight": 25, "rarity": "common", "value": 1},
		],
		"reagent": [
			{"id": "soot_mint", "name": "Soot Mint", "weight": 40, "rarity": "uncommon", "value": 12},
			{"id": "basalt_salt", "name": "Basalt Salt", "weight": 35, "rarity": "uncommon", "value": 15},
			{"id": "cinder_salt", "name": "Cinder Salt", "weight": 25, "rarity": "rare", "value": 22},
		],
		"treasure": [
			{"id": "embersteel_shard", "name": "Embersteel Shard", "weight": 45, "rarity": "rare", "value": 85},
			{"id": "relic_shard", "name": "Relic Shard", "weight": 30, "rarity": "rare", "value": 55},
			{"id": "grave_token", "name": "Grave Token", "weight": 25, "rarity": "rare", "value": 45},
		],
	},
	"emberdeep": {
		"fish": [
			{"id": "coal_eel", "name": "Coal Eel", "weight": 45, "rarity": "uncommon", "value": 22},
			{"id": "fissure_gar", "name": "Fissure Gar", "weight": 35, "rarity": "rare", "value": 30},
			{"id": "glow_lamprey", "name": "Glow Lamprey", "weight": 20, "rarity": "rare", "value": 34},
		],
		"junk": [
			{"id": "slag_nodule", "name": "Slag Nodule", "weight": 45, "rarity": "common", "value": 3},
			{"id": "warped_nail", "name": "Warped Nail", "weight": 35, "rarity": "common", "value": 2},
			{"id": "charred_pick_wedge", "name": "Charred Pick Wedge", "weight": 20, "rarity": "common", "value": 4},
		],
		"reagent": [
			{"id": "cinder_root", "name": "Cinder Root", "weight": 40, "rarity": "uncommon", "value": 16},
			{"id": "red_ochre", "name": "Red Ochre", "weight": 35, "rarity": "uncommon", "value": 14},
			{"id": "cinder_salt", "name": "Cinder Salt", "weight": 25, "rarity": "rare", "value": 24},
		],
		"treasure": [
			{"id": "embersteel_shard", "name": "Embersteel Shard", "weight": 50, "rarity": "epic", "value": 100},
			{"id": "voidglass_sliver", "name": "Voidglass Sliver", "weight": 25, "rarity": "epic", "value": 90},
			{"id": "relic_shard", "name": "Relic Shard", "weight": 25, "rarity": "rare", "value": 60},
		],
	},
	"hollow": {
		"fish": [
			{"id": "pallid_goby", "name": "Pallid Goby", "weight": 40, "rarity": "uncommon", "value": 18},
			{"id": "shroud_carp", "name": "Shroud Carp", "weight": 35, "rarity": "rare", "value": 26},
			{"id": "vein_tetra", "name": "Vein Tetra", "weight": 25, "rarity": "rare", "value": 32},
		],
		"junk": [
			{"id": "hollow_bone_pin", "name": "Hollow Bone Pin", "weight": 40, "rarity": "common", "value": 3},
			{"id": "damp_parchment", "name": "Damp Parchment", "weight": 35, "rarity": "common", "value": 2},
			{"id": "tarnished_bell_clapper", "name": "Tarnished Bell Clapper", "weight": 25, "rarity": "common", "value": 4},
		],
		"reagent": [
			{"id": "moth_scale", "name": "Moth Scale", "weight": 40, "rarity": "uncommon", "value": 15},
			{"id": "phosphor_cap", "name": "Phosphor Cap", "weight": 35, "rarity": "uncommon", "value": 18},
			{"id": "night_fern", "name": "Night Fern", "weight": 25, "rarity": "rare", "value": 22},
		],
		"treasure": [
			{"id": "voidglass_sliver", "name": "Voidglass Sliver", "weight": 45, "rarity": "epic", "value": 95},
			{"id": "grave_token", "name": "Grave Token", "weight": 30, "rarity": "rare", "value": 50},
			{"id": "cairn_key_fragment", "name": "Cairn Key Fragment", "weight": 25, "rarity": "rare", "value": 55},
		],
	},
}

var node_id: String = "node-local"
var instance_id: String = "world-default"
var director_enabled: bool = false # Director default OFF
var seq: int = 0
var last_event_id: String = ""

var total_casts: int = 0
var category_counts: Dictionary = {"fish": 0, "junk": 0, "reagent": 0, "treasure": 0}
var recent_catches: Array = []
var pity_counter: int = 0 # Increments on non-treasure rolls; caps treasure floor cleanly.

var applied_ids: Array = []
var applied_id_set: Dictionary = {}
var lww_index: Dictionary = {}

func _init(p_node_id: String = "node-local", p_instance_id: String = "world-default") -> void:
	node_id = p_node_id
	instance_id = p_instance_id

func get_effective_category_weights(weather: String, time_of_day: String, luck_bonus: float = 0.0) -> Dictionary:
	var w_mod: Dictionary = WEATHER_MODIFIERS.get(weather, WEATHER_MODIFIERS["clear"])
	var t_mod: Dictionary = TIME_MODIFIERS.get(time_of_day, TIME_MODIFIERS["day"])
	var clamped_luck: float = clampf(luck_bonus, 0.0, 1.5)
	var pity_boost: float = 1.0 + minf(float(pity_counter) * 0.05, 0.75)
	var weights: Dictionary = {
		"fish": float(BASE_CATEGORY_WEIGHTS["fish"]) * float(w_mod["fish"]) * float(t_mod["fish"]),
		"junk": maxf(2.0, float(BASE_CATEGORY_WEIGHTS["junk"]) * float(w_mod["junk"]) * float(t_mod["junk"]) * (1.0 - clamped_luck * 0.25)),
		"reagent": float(BASE_CATEGORY_WEIGHTS["reagent"]) * float(w_mod["reagent"]) * float(t_mod["reagent"]) * (1.0 + clamped_luck * 0.20),
		"treasure": float(BASE_CATEGORY_WEIGHTS["treasure"]) * float(w_mod["treasure"]) * float(t_mod["treasure"]) * (1.0 + clamped_luck * 0.50) * pity_boost,
	}
	return weights

func _pick_weighted_key(weights: Dictionary, rng: RandomNumberGenerator) -> String:
	var total: float = 0.0
	for k in CATEGORIES:
		total += maxf(0.0, float(weights.get(k, 0.0)))
	var roll: float = rng.randf() * total
	var acc: float = 0.0
	for k in CATEGORIES:
		acc += maxf(0.0, float(weights.get(k, 0.0)))
		if roll <= acc:
			return k
	return "fish"

func _pick_weighted_entry(entries: Array, rng: RandomNumberGenerator) -> Dictionary:
	if entries.is_empty():
		return {}
	var total: float = 0.0
	for e in entries:
		total += float(e.get("weight", 1.0))
	var roll: float = rng.randf() * total
	var acc: float = 0.0
	for e in entries:
		acc += float(e.get("weight", 1.0))
		if roll <= acc:
			return e.duplicate(true)
	return entries[0].duplicate(true)

func roll_catch(
	biome: String,
	weather: String = "clear",
	time_of_day: String = "day",
	seed_val: int = 0,
	luck_bonus: float = 0.0,
	record_stats: bool = true
) -> Dictionary:
	var safe_biome: String = biome if CATCH_TABLES.has(biome) else "realm_plains"
	var safe_weather: String = weather if WEATHER_MODIFIERS.has(weather) else "clear"
	var safe_time: String = time_of_day if TIME_MODIFIERS.has(time_of_day) else "day"

	var rng = RandomNumberGenerator.new()
	rng.seed = int(seed_val)
	var weights: Dictionary = get_effective_category_weights(safe_weather, safe_time, luck_bonus)
	var category: String = _pick_weighted_key(weights, rng)
	var table: Dictionary = CATCH_TABLES[safe_biome]
	var entry: Dictionary = _pick_weighted_entry(table.get(category, []), rng)

	var weight_kg: float = roundf((0.25 + rng.randf() * 3.75) * 100.0) / 100.0
	var result: Dictionary = {
		"biome": safe_biome,
		"weather": safe_weather,
		"time_of_day": safe_time,
		"seed": seed_val,
		"category": category,
		"item_id": str(entry.get("id", "unknown")),
		"name": str(entry.get("name", "Unknown Catch")),
		"rarity": str(entry.get("rarity", "common")),
		"value": int(entry.get("value", 1)),
		"weight_kg": weight_kg if category == "fish" else 0.0,
		"boss_drop": false,
		"burned_currency": false,
	}

	if record_stats:
		total_casts += 1
		category_counts[category] = int(category_counts.get(category, 0)) + 1
		if category == "treasure":
			pity_counter = 0
		else:
			pity_counter += 1
		recent_catches.append(result.duplicate(true))
		while recent_catches.size() > 16:
			recent_catches.pop_front()
	return result

func build_ui_snapshot(biome: String = "realm_plains", weather: String = "clear", time_of_day: String = "day", focus_id: String = "cast_button") -> Dictionary:
	return {
		"panel": "fishing_log",
		"focus_id": focus_id,
		"director_enabled": director_enabled,
		"biome": biome if CATCH_TABLES.has(biome) else "realm_plains",
		"weather": weather if WEATHER_MODIFIERS.has(weather) else "clear",
		"time_of_day": time_of_day if TIME_MODIFIERS.has(time_of_day) else "day",
		"category_weights": get_effective_category_weights(weather, time_of_day, 0.0),
		"total_casts": total_casts,
		"category_counts": category_counts.duplicate(true),
		"pity_counter": pity_counter,
		"recent_catches": recent_catches.duplicate(true),
		"action_prompts": [
			{"id": "cast_line", "label": "Cast Line", "kbm": "LMB / E", "pad": "A / Cross"},
			{"id": "reel_in", "label": "Reel In", "kbm": "Space", "pad": "RT / R2"},
			{"id": "toggle_log", "label": "Catch Log", "kbm": "J", "pad": "Y / Triangle"},
			{"id": "stow_rod", "label": "Stow Rod", "kbm": "Esc", "pad": "B / Circle"},
		],
	}

func _next_idempotency_key(event_type: String, ts: int, seq_num: int) -> String:
	return "%s:%s:%d:%d" % [node_id, event_type, ts, seq_num]

func _record_applied_id(event_id: String) -> void:
	if event_id == "" or applied_id_set.has(event_id):
		return
	applied_ids.append(event_id)
	applied_id_set[event_id] = true
	while applied_ids.size() > MAX_APPLIED_IDS:
		var old_id: String = str(applied_ids.pop_front())
		applied_id_set.erase(old_id)

func _lww_wins(candidate: Dictionary, existing: Dictionary) -> bool:
	var c_seq: int = int(candidate.get("seq", 0))
	var e_seq: int = int(existing.get("seq", 0))
	if c_seq != e_seq:
		return c_seq > e_seq
	var c_ts: int = int(candidate.get("ts", 0))
	var e_ts: int = int(existing.get("ts", 0))
	if c_ts != e_ts:
		return c_ts > e_ts
	var c_node: String = str(candidate.get("node_id", ""))
	var e_node: String = str(existing.get("node_id", ""))
	if c_node != e_node:
		return c_node > e_node
	return str(candidate.get("id", "")) > str(existing.get("id", ""))

func export_fishing_event(event_type: String, data: Dictionary, actor_npub: String = "", ts: int = 0) -> Dictionary:
	seq += 1
	var event_ts: int = ts if ts > 0 else int(Time.get_unix_time_from_system())
	var idem_key: String = _next_idempotency_key(event_type, event_ts, seq)
	var prev_id: String = last_event_id
	last_event_id = idem_key
	var payload: Dictionary = {
		"seq": seq,
		"instance": instance_id,
		"ts": event_ts,
		"type": event_type,
		"prev": prev_id,
		"data": data.duplicate(true),
	}
	var tags: Array = [
		["d", FED_DOMAIN],
		["t", FED_NETWORK_TAG],
		["node", node_id],
		["idempotency-key", idem_key],
	]
	if actor_npub != "":
		tags.append(["actor-npub", actor_npub])
	_record_applied_id(idem_key)
	lww_index[event_type] = {
		"seq": seq,
		"ts": event_ts,
		"node_id": node_id,
		"id": idem_key,
	}
	return {
		"kind": FED_KIND,
		"id": idem_key,
		"idempotency-key": idem_key,
		"actor-npub": actor_npub,
		"tags": tags,
		"content": payload,
	}

func import_fishing_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "reason": "wrong_kind"}
	var tags: Array = event.get("tags", [])
	var domain_ok: bool = false
	var net_ok: bool = false
	var src_node: String = ""
	var idem_key: String = str(event.get("idempotency-key", event.get("id", "")))
	for tag in tags:
		if tag is Array and tag.size() >= 2:
			var k: String = str(tag[0])
			var v: String = str(tag[1])
			if k == "d" and v == FED_DOMAIN:
				domain_ok = true
			elif k == "t" and v == FED_NETWORK_TAG:
				net_ok = true
			elif k == "node":
				src_node = v
			elif k == "idempotency-key" and idem_key == "":
				idem_key = v
	if not domain_ok or not net_ok:
		return {"ok": false, "reason": "invalid_tags"}
	if idem_key == "":
		return {"ok": false, "reason": "missing_idempotency_key"}
	if applied_id_set.has(idem_key):
		return {"ok": true, "duplicate": true, "applied": false}

	var payload: Dictionary = event.get("content", {})
	var event_type: String = str(payload.get("type", ""))
	var candidate = {
		"seq": int(payload.get("seq", 0)),
		"ts": int(payload.get("ts", 0)),
		"node_id": src_node,
		"id": idem_key,
	}
	if lww_index.has(event_type) and not _lww_wins(candidate, lww_index[event_type]):
		_record_applied_id(idem_key)
		return {"ok": true, "stale": true, "applied": false}

	_record_applied_id(idem_key)
	lww_index[event_type] = candidate
	if int(candidate.get("seq", 0)) > seq:
		seq = int(candidate.get("seq", 0))
	last_event_id = idem_key

	if event_type == "catch_logged":
		var entry: Dictionary = payload.get("data", {}).get("catch", {})
		if not entry.is_empty():
			var cat: String = str(entry.get("category", "fish"))
			total_casts += 1
			category_counts[cat] = int(category_counts.get(cat, 0)) + 1
			recent_catches.append(entry.duplicate(true))
			while recent_catches.size() > 16:
				recent_catches.pop_front()
	return {"ok": true, "duplicate": false, "stale": false, "applied": true, "type": event_type}

func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"node_id": node_id,
		"instance_id": instance_id,
		"director_enabled": director_enabled,
		"seq": seq,
		"last_event_id": last_event_id,
		"total_casts": total_casts,
		"category_counts": category_counts.duplicate(true),
		"recent_catches": recent_catches.duplicate(true),
		"pity_counter": pity_counter,
		"applied_ids": applied_ids.duplicate(),
		"lww_index": lww_index.duplicate(true),
	}

func from_dict(d: Dictionary) -> void:
	node_id = str(d.get("node_id", node_id))
	instance_id = str(d.get("instance_id", instance_id))
	director_enabled = bool(d.get("director_enabled", false))
	seq = int(d.get("seq", 0))
	last_event_id = str(d.get("last_event_id", ""))
	total_casts = int(d.get("total_casts", 0))
	category_counts = d.get("category_counts", {"fish": 0, "junk": 0, "reagent": 0, "treasure": 0}).duplicate(true)
	recent_catches = d.get("recent_catches", []).duplicate(true)
	pity_counter = int(d.get("pity_counter", 0))
	applied_ids = []
	applied_id_set = {}
	for eid in d.get("applied_ids", []):
		_record_applied_id(str(eid))
	lww_index = d.get("lww_index", {}).duplicate(true)

static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/fishing_loot.gd")
	var f = _script.new("node-test", "inst-test")

	if f.director_enabled != false:
		errors.append("Director must default to OFF")
	if f.CATCH_TABLES.size() != 8:
		errors.append("Expected exactly 8 biome catch tables")
	for biome in f.BIOMES:
		if not f.CATCH_TABLES.has(biome):
			errors.append("Missing biome table: " + biome)

	var c1 = f.roll_catch("emberdeep", "storm", "night", 4242, 0.2, false)
	var c2 = f.roll_catch("emberdeep", "storm", "night", 4242, 0.2, false)
	if str(c1.get("item_id", "")) != str(c2.get("item_id", "")):
		errors.append("Seeded roll_catch must be deterministic")
	if bool(c1.get("boss_drop", true)):
		errors.append("Boss drops must be disabled")

	var logged = f.roll_catch("hollow", "fog", "dusk", 99, 0.0, true)
	var ev = f.export_fishing_event("catch_logged", {"catch": logged}, "npub1test", 1700000002)
	if int(ev.get("kind", 0)) != 30078:
		errors.append("Federation kind must be 30078")
	var f2 = _script.new("node-peer", "inst-test")
	var imp1 = f2.import_fishing_event(ev)
	if not imp1.get("applied", false):
		errors.append("Peer import should apply")
	var imp2 = f2.import_fishing_event(ev)
	if not imp2.get("duplicate", false):
		errors.append("Duplicate import must be flagged")

	var f3 = _script.new("node-load", "inst-test")
	f3.from_dict(f2.to_dict())
	if f3.total_casts != f2.total_casts:
		errors.append("to_dict/from_dict roundtrip mismatch")

	return errors
