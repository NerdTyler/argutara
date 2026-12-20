class_name DimensionContent
extends RefCounted

## Argutara Parity Phase — Lane 4: Dimension Content (Emberdeep & The Hollow)
## Original dark-fantasy structures, non-boss mobs, and deterministic seeded loot tables.
##
## Merge note (Godot 4.8 class_name trap fix):
##   Use `const DimensionContentMod := preload("res://scripts/dimension_content.gd")`
##   in integration code instead of shadowing the class_name.
##
## Strict guarantees:
##   - Zero edits to godot/scripts/main.gd
##   - NO bosses / NO boss rooms (explicit has_boss: false on EVERY structure, mob, and loot table)
##   - Zero burned coins (burn_bps: 0, burned_coins: 0)
##   - Canonical ArgutusSystems.TAX_RATES preserved
##   - Director default OFF (DIRECTOR_DEFAULT_ENABLED := false)
##   - Federation sync-serializable (kind 30078, LWW seq > ts > node_id > id, MAX_APPLIED_IDS := 8192)
##   - MIT / clean-room original dark-fantasy naming only

const VERSION := "1.0.0"
const BASE_TAG := "v0.23.18"
const DOMAIN := "argutara-dimension-content"
const FED_KIND := 30078
const FED_TOPIC := "argutus-fed"
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const HAS_BOSS := false

const DIMENSIONS := ["emberdeep", "the_hollow"]
const RARITY_TIERS := ["common", "uncommon", "rare", "relic"]

## Canonical ArgutusSystems.TAX_RATES in exact integer basis points (bps).
## fascist 10%, 7 governed 5%, oligarchy 1%, anarchist/warband/wilderness 0%.
const TAX_RATES_BPS := {
	"fascist": 1000,
	"monarchy": 500,
	"junta": 500,
	"theocracy": 500,
	"feudal": 500,
	"technocracy": 500,
	"republic": 500,
	"collective": 500,
	"oligarchy": 100,
	"anarchist": 0,
	"warband": 0,
	"wilderness": 0,
}

## 8 Original Dark-Fantasy Structures (4 Emberdeep + 4 The Hollow), ALL has_boss: false.
const STRUCTURES := {
	"obsidian_causeway": {
		"id": "obsidian_causeway",
		"name": "Obsidian Causeway",
		"dimension": "emberdeep",
		"size_xyz": [28, 12, 9],
		"palette": ["charred_basalt", "obsidian_brick", "embersteel_grate", "ash_lantern"],
		"connectors": [
			{"face": "west", "offset": [0, 3, 4], "tag": "road_link"},
			{"face": "east", "offset": [27, 3, 4], "tag": "road_link"},
		],
		"loot_table_id": "emberdeep_causeway_loot",
		"claim_radius": 20,
		"min_spacing": 96,
		"biome_tags": ["cinder_wastes", "basalt_rift"],
		"has_boss": false,
	},
	"slag_foundry": {
		"id": "slag_foundry",
		"name": "Slag Foundry",
		"dimension": "emberdeep",
		"size_xyz": [22, 16, 20],
		"palette": ["soot_stone", "embersteel_beam", "cracked_crucible", "glowing_slag_channel"],
		"connectors": [
			{"face": "south", "offset": [11, 1, 19], "tag": "foundry_gate"},
			{"face": "north", "offset": [11, 4, 0], "tag": "exhaust_flue"},
		],
		"loot_table_id": "emberdeep_foundry_loot",
		"claim_radius": 24,
		"min_spacing": 128,
		"biome_tags": ["ash_fields", "magma_terrace"],
		"has_boss": false,
	},
	"cinder_bridge_tower": {
		"id": "cinder_bridge_tower",
		"name": "Cinder Bridge Tower",
		"dimension": "emberdeep",
		"size_xyz": [14, 26, 14],
		"palette": ["scorched_granite", "ember_slate", "iron_brazier", "ash_mortar"],
		"connectors": [
			{"face": "east", "offset": [13, 8, 7], "tag": "bridge_span"},
			{"face": "west", "offset": [0, 8, 7], "tag": "bridge_span"},
		],
		"loot_table_id": "emberdeep_tower_loot",
		"claim_radius": 18,
		"min_spacing": 112,
		"biome_tags": ["basalt_rift", "ember_cliff"],
		"has_boss": false,
	},
	"ash_reliquary": {
		"id": "ash_reliquary",
		"name": "Ash Reliquary",
		"dimension": "emberdeep",
		"size_xyz": [18, 15, 18],
		"palette": ["pale_ashstone", "obsidian_inlay", "cinder_urn", "embersteel_frame"],
		"connectors": [
			{"face": "south", "offset": [9, 1, 17], "tag": "sanctum_door"},
		],
		"loot_table_id": "emberdeep_reliquary_loot",
		"claim_radius": 22,
		"min_spacing": 144,
		"biome_tags": ["cinder_wastes", "ash_fields"],
		"has_boss": false,
	},
	"pale_archway": {
		"id": "pale_archway",
		"name": "Pale Archway",
		"dimension": "the_hollow",
		"size_xyz": [16, 18, 8],
		"palette": ["bleached_slate", "voidglass_shard_block", "pale_moss", "silent_stone"],
		"connectors": [
			{"face": "north", "offset": [8, 2, 0], "tag": "pilgrim_path"},
			{"face": "south", "offset": [8, 2, 7], "tag": "pilgrim_path"},
		],
		"loot_table_id": "hollow_archway_loot",
		"claim_radius": 16,
		"min_spacing": 88,
		"biome_tags": ["veil_moor", "pale_grove"],
		"has_boss": false,
	},
	"veil_cistern": {
		"id": "veil_cistern",
		"name": "Veil Cistern",
		"dimension": "the_hollow",
		"size_xyz": [20, 14, 20],
		"palette": ["damp_limestone", "voidglass_tile", "hollow_basalt", "still_mist_basin"],
		"connectors": [
			{"face": "west", "offset": [0, 3, 10], "tag": "aqueduct_mouth"},
			{"face": "east", "offset": [19, 3, 10], "tag": "aqueduct_mouth"},
		],
		"loot_table_id": "hollow_cistern_loot",
		"claim_radius": 22,
		"min_spacing": 120,
		"biome_tags": ["veil_moor", "mist_hollow"],
		"has_boss": false,
	},
	"echo_belltower": {
		"id": "echo_belltower",
		"name": "Echo Belltower",
		"dimension": "the_hollow",
		"size_xyz": [12, 30, 12],
		"palette": ["weathered_ashlar", "grave_iron", "voidglass_lancet", "pale_timber"],
		"connectors": [
			{"face": "south", "offset": [6, 1, 11], "tag": "tower_entry"},
		],
		"loot_table_id": "hollow_belltower_loot",
		"claim_radius": 20,
		"min_spacing": 128,
		"biome_tags": ["echo_barrens", "pale_grove"],
		"has_boss": false,
	},
	"hollow_library": {
		"id": "hollow_library",
		"name": "Hollow Library",
		"dimension": "the_hollow",
		"size_xyz": [24, 18, 22],
		"palette": ["dusky_oak", "silent_stone", "parchment_shelf", "voidglass_lantern"],
		"connectors": [
			{"face": "north", "offset": [12, 1, 0], "tag": "cloister_arch"},
			{"face": "south", "offset": [12, 1, 21], "tag": "reading_court"},
		],
		"loot_table_id": "hollow_library_loot",
		"claim_radius": 26,
		"min_spacing": 160,
		"biome_tags": ["mist_hollow", "echo_barrens"],
		"has_boss": false,
	},
}

## 8 Original Non-Boss Mobs (4 Emberdeep + 4 The Hollow), ALL has_boss: false.
const MOBS := {
	"cinder_husk": {
		"id": "cinder_husk",
		"name": "Cinder Husk",
		"dimension": "emberdeep",
		"hp": 42,
		"attack": 7,
		"defense": 3,
		"speed": 3.4,
		"biome_tags": ["cinder_wastes", "ash_fields"],
		"behavior_archetype": "slow_shambler",
		"loot_table_id": "emberdeep_causeway_loot",
		"drops": [
			{"item_id": "ash_cinder", "min_qty": 1, "max_qty": 3, "weight_bps": 7500},
			{"item_id": "embersteel_shard", "min_qty": 1, "max_qty": 1, "weight_bps": 2500},
		],
		"has_boss": false,
	},
	"ash_hound": {
		"id": "ash_hound",
		"name": "Ash Hound",
		"dimension": "emberdeep",
		"hp": 30,
		"attack": 9,
		"defense": 1,
		"speed": 5.8,
		"biome_tags": ["basalt_rift", "ember_cliff"],
		"behavior_archetype": "pack_skirmisher",
		"loot_table_id": "emberdeep_tower_loot",
		"drops": [
			{"item_id": "charred_fang", "min_qty": 1, "max_qty": 2, "weight_bps": 8000},
			{"item_id": "ash_cinder", "min_qty": 1, "max_qty": 2, "weight_bps": 6000},
		],
		"has_boss": false,
	},
	"slag_crawler": {
		"id": "slag_crawler",
		"name": "Slag Crawler",
		"dimension": "emberdeep",
		"hp": 54,
		"attack": 8,
		"defense": 6,
		"speed": 2.9,
		"biome_tags": ["magma_terrace", "ash_fields"],
		"behavior_archetype": "armored_stalker",
		"loot_table_id": "emberdeep_foundry_loot",
		"drops": [
			{"item_id": "slag_crust", "min_qty": 1, "max_qty": 3, "weight_bps": 8500},
			{"item_id": "embersteel_ingot", "min_qty": 1, "max_qty": 1, "weight_bps": 1800},
		],
		"has_boss": false,
	},
	"ember_acolyte": {
		"id": "ember_acolyte",
		"name": "Ember Acolyte",
		"dimension": "emberdeep",
		"hp": 36,
		"attack": 11,
		"defense": 2,
		"speed": 4.0,
		"biome_tags": ["cinder_wastes", "basalt_rift"],
		"behavior_archetype": "ranged_chanter",
		"loot_table_id": "emberdeep_reliquary_loot",
		"drops": [
			{"item_id": "cinder_lens", "min_qty": 1, "max_qty": 1, "weight_bps": 4000},
			{"item_id": "ash_talisman", "min_qty": 1, "max_qty": 1, "weight_bps": 1200},
		],
		"has_boss": false,
	},
	"hollow_walker": {
		"id": "hollow_walker",
		"name": "Hollow Walker",
		"dimension": "the_hollow",
		"hp": 40,
		"attack": 6,
		"defense": 2,
		"speed": 3.6,
		"biome_tags": ["veil_moor", "echo_barrens"],
		"behavior_archetype": "patrol_sentinel",
		"loot_table_id": "hollow_archway_loot",
		"drops": [
			{"item_id": "grave_token", "min_qty": 1, "max_qty": 2, "weight_bps": 5500},
			{"item_id": "veil_thread", "min_qty": 1, "max_qty": 2, "weight_bps": 7000},
		],
		"has_boss": false,
	},
	"veil_moth": {
		"id": "veil_moth",
		"name": "Veil Moth",
		"dimension": "the_hollow",
		"hp": 22,
		"attack": 5,
		"defense": 0,
		"speed": 6.2,
		"biome_tags": ["pale_grove", "mist_hollow"],
		"behavior_archetype": "drifting_flier",
		"loot_table_id": "hollow_cistern_loot",
		"drops": [
			{"item_id": "veil_dust", "min_qty": 1, "max_qty": 3, "weight_bps": 8000},
			{"item_id": "voidglass_shard", "min_qty": 1, "max_qty": 1, "weight_bps": 2200},
		],
		"has_boss": false,
	},
	"bone_archer": {
		"id": "bone_archer",
		"name": "Bone Archer",
		"dimension": "the_hollow",
		"hp": 32,
		"attack": 10,
		"defense": 2,
		"speed": 4.2,
		"biome_tags": ["echo_barrens", "veil_moor"],
		"behavior_archetype": "ranged_marksman",
		"loot_table_id": "hollow_belltower_loot",
		"drops": [
			{"item_id": "pale_arrow", "min_qty": 2, "max_qty": 6, "weight_bps": 8500},
			{"item_id": "grave_token", "min_qty": 1, "max_qty": 1, "weight_bps": 3500},
		],
		"has_boss": false,
	},
	"pale_sentry": {
		"id": "pale_sentry",
		"name": "Pale Sentry",
		"dimension": "the_hollow",
		"hp": 58,
		"attack": 9,
		"defense": 5,
		"speed": 3.1,
		"biome_tags": ["mist_hollow", "pale_grove"],
		"behavior_archetype": "warding_guard",
		"loot_table_id": "hollow_library_loot",
		"drops": [
			{"item_id": "voidglass_pane", "min_qty": 1, "max_qty": 1, "weight_bps": 3000},
			{"item_id": "hollow_codex_leaf", "min_qty": 1, "max_qty": 1, "weight_bps": 1600},
		],
		"has_boss": false,
	},
}

## Loot Tables (common, uncommon, rare, relic), zero burned coins, ALL has_boss: false.
const LOOT_TABLES := {
	"emberdeep_causeway_loot": {
		"dimension": "emberdeep",
		"has_boss": false,
		"burn_bps": 0,
		"coin_range": [4, 14],
		"entries": [
			{"item_id": "ash_cinder", "tier": "common", "min_qty": 2, "max_qty": 5, "weight": 50},
			{"item_id": "embersteel_shard", "tier": "uncommon", "min_qty": 1, "max_qty": 3, "weight": 30},
			{"item_id": "embersteel_ingot", "tier": "rare", "min_qty": 1, "max_qty": 2, "weight": 15},
			{"item_id": "cinder_signet", "tier": "relic", "min_qty": 1, "max_qty": 1, "weight": 5},
		],
	},
	"emberdeep_foundry_loot": {
		"dimension": "emberdeep",
		"has_boss": false,
		"burn_bps": 0,
		"coin_range": [8, 22],
		"entries": [
			{"item_id": "slag_crust", "tier": "common", "min_qty": 2, "max_qty": 6, "weight": 48},
			{"item_id": "embersteel_shard", "tier": "uncommon", "min_qty": 2, "max_qty": 4, "weight": 30},
			{"item_id": "slag_prism", "tier": "rare", "min_qty": 1, "max_qty": 2, "weight": 17},
			{"item_id": "foundry_seal_relic", "tier": "relic", "min_qty": 1, "max_qty": 1, "weight": 5},
		],
	},
	"emberdeep_tower_loot": {
		"dimension": "emberdeep",
		"has_boss": false,
		"burn_bps": 0,
		"coin_range": [6, 18],
		"entries": [
			{"item_id": "charred_fang", "tier": "common", "min_qty": 1, "max_qty": 4, "weight": 48},
			{"item_id": "cinder_lens", "tier": "uncommon", "min_qty": 1, "max_qty": 2, "weight": 30},
			{"item_id": "embersteel_ingot", "tier": "rare", "min_qty": 1, "max_qty": 2, "weight": 17},
			{"item_id": "watchfire_medallion", "tier": "relic", "min_qty": 1, "max_qty": 1, "weight": 5},
		],
	},
	"emberdeep_reliquary_loot": {
		"dimension": "emberdeep",
		"has_boss": false,
		"burn_bps": 0,
		"coin_range": [10, 28],
		"entries": [
			{"item_id": "ash_cinder", "tier": "common", "min_qty": 2, "max_qty": 5, "weight": 44},
			{"item_id": "ash_talisman", "tier": "uncommon", "min_qty": 1, "max_qty": 2, "weight": 32},
			{"item_id": "embersteel_ingot", "tier": "rare", "min_qty": 1, "max_qty": 3, "weight": 18},
			{"item_id": "reliquary_ember_core", "tier": "relic", "min_qty": 1, "max_qty": 1, "weight": 6},
		],
	},
	"hollow_archway_loot": {
		"dimension": "the_hollow",
		"has_boss": false,
		"burn_bps": 0,
		"coin_range": [4, 14],
		"entries": [
			{"item_id": "veil_thread", "tier": "common", "min_qty": 2, "max_qty": 5, "weight": 50},
			{"item_id": "grave_token", "tier": "uncommon", "min_qty": 1, "max_qty": 2, "weight": 30},
			{"item_id": "voidglass_shard", "tier": "rare", "min_qty": 1, "max_qty": 2, "weight": 15},
			{"item_id": "pilgrim_grave_token", "tier": "relic", "min_qty": 1, "max_qty": 1, "weight": 5},
		],
	},
	"hollow_cistern_loot": {
		"dimension": "the_hollow",
		"has_boss": false,
		"burn_bps": 0,
		"coin_range": [6, 18],
		"entries": [
			{"item_id": "veil_dust", "tier": "common", "min_qty": 2, "max_qty": 6, "weight": 48},
			{"item_id": "voidglass_shard", "tier": "uncommon", "min_qty": 1, "max_qty": 3, "weight": 30},
			{"item_id": "voidglass_pane", "tier": "rare", "min_qty": 1, "max_qty": 2, "weight": 17},
			{"item_id": "cistern_pearl_relic", "tier": "relic", "min_qty": 1, "max_qty": 1, "weight": 5},
		],
	},
	"hollow_belltower_loot": {
		"dimension": "the_hollow",
		"has_boss": false,
		"burn_bps": 0,
		"coin_range": [8, 22],
		"entries": [
			{"item_id": "pale_arrow", "tier": "common", "min_qty": 3, "max_qty": 8, "weight": 46},
			{"item_id": "grave_token", "tier": "uncommon", "min_qty": 1, "max_qty": 3, "weight": 30},
			{"item_id": "echo_tuning_fork", "tier": "rare", "min_qty": 1, "max_qty": 1, "weight": 18},
			{"item_id": "hollow_chime_relic", "tier": "relic", "min_qty": 1, "max_qty": 1, "weight": 6},
		],
	},
	"hollow_library_loot": {
		"dimension": "the_hollow",
		"has_boss": false,
		"burn_bps": 0,
		"coin_range": [10, 30],
		"entries": [
			{"item_id": "pale_parchment", "tier": "common", "min_qty": 2, "max_qty": 5, "weight": 42},
			{"item_id": "hollow_codex_leaf", "tier": "uncommon", "min_qty": 1, "max_qty": 2, "weight": 32},
			{"item_id": "voidglass_pane", "tier": "rare", "min_qty": 1, "max_qty": 2, "weight": 19},
			{"item_id": "archivist_grave_token", "tier": "relic", "min_qty": 1, "max_qty": 1, "weight": 7},
		],
	},
}

## Runtime federation state (in-memory only; zero local disk I/O).
var discovered_structures: Dictionary = {} ## placement_id -> Dictionary
var roll_history: Array = []               ## Bounded audit log of deterministic rolls
var applied_ids: Array = []                ## Bounded dedup ring (MAX_APPLIED_IDS)
var applied_id_set: Dictionary = {}
var lww_cursor: Dictionary = {}            ## entity_key -> { seq, ts, node_id, id }


func _init() -> void:
	reset_state()


func reset_state() -> void:
	discovered_structures.clear()
	roll_history.clear()
	applied_ids.clear()
	applied_id_set.clear()
	lww_cursor.clear()


# ---------------------------------------------------------------------------
# Deterministic Seeded Loot Roller (pure integer LCG, zero burned coins)
# ---------------------------------------------------------------------------

func _lcg_next(state: int) -> int:
	## 31-bit deterministic LCG (POSIX-safe positive int).
	return (state * 1103515245 + 12345) & 0x7FFFFFFF


func roll_loot(table_id: String, seed_val: int, roll_count: int = 3) -> Dictionary:
	if not LOOT_TABLES.has(table_id):
		return {"ok": false, "error": "unknown_loot_table", "table_id": table_id}
	var count := clampi(roll_count, 1, 10)
	var tbl: Dictionary = LOOT_TABLES[table_id]
	var entries: Array = tbl["entries"]
	var total_weight := 0
	for e in entries:
		total_weight += int(e["weight"])
	if total_weight <= 0:
		return {"ok": false, "error": "empty_weight_table"}

	var rng_state := seed_val & 0x7FFFFFFF
	var coin_range: Array = tbl["coin_range"]
	var cmin := int(coin_range[0])
	var cmax := int(coin_range[1])
	rng_state = _lcg_next(rng_state)
	var coins := cmin + (rng_state % (maxi(1, cmax - cmin + 1)))

	var items: Array = []
	for _i in range(count):
		rng_state = _lcg_next(rng_state)
		var pick := rng_state % total_weight
		var acc := 0
		var chosen: Dictionary = entries[0]
		for e in entries:
			acc += int(e["weight"])
			if pick < acc:
				chosen = e
				break
		rng_state = _lcg_next(rng_state)
		var qmin := int(chosen["min_qty"])
		var qmax := int(chosen["max_qty"])
		var qty := qmin + (rng_state % maxi(1, qmax - qmin + 1))
		items.append({
			"item_id": str(chosen["item_id"]),
			"tier": str(chosen["tier"]),
			"qty": qty,
		})

	var result := {
		"ok": true,
		"table_id": table_id,
		"dimension": str(tbl["dimension"]),
		"seed": seed_val,
		"coins": coins,
		"burn_bps": 0,
		"burned_coins": 0,
		"has_boss": false,
		"items": items,
	}
	roll_history.append({"table_id": table_id, "seed": seed_val, "coins": coins, "item_count": items.size()})
	while roll_history.size() > 256:
		roll_history.pop_front()
	return result


# ---------------------------------------------------------------------------
# Queries & Validation
# ---------------------------------------------------------------------------

func get_structures_for_dimension(dimension: String) -> Array:
	var out: Array = []
	for sid in STRUCTURES.keys():
		var s: Dictionary = STRUCTURES[sid]
		if str(s["dimension"]) == dimension:
			out.append(s.duplicate(true))
	return out


func get_mobs_for_dimension(dimension: String) -> Array:
	var out: Array = []
	for mid in MOBS.keys():
		var m: Dictionary = MOBS[mid]
		if str(m["dimension"]) == dimension:
			out.append(m.duplicate(true))
	return out


func validate_all() -> Dictionary:
	var errors: Array = []
	var ember_structures := 0
	var hollow_structures := 0
	var ember_mobs := 0
	var hollow_mobs := 0

	for sid in STRUCTURES.keys():
		var s: Dictionary = STRUCTURES[sid]
		if bool(s.get("has_boss", true)):
			errors.append("structure_has_boss:%s" % sid)
		if not LOOT_TABLES.has(str(s.get("loot_table_id", ""))):
			errors.append("structure_missing_loot_table:%s" % sid)
		var size_arr: Array = s.get("size_xyz", [])
		if size_arr.size() != 3:
			errors.append("structure_invalid_size:%s" % sid)
		if str(s.get("dimension", "")) == "emberdeep":
			ember_structures += 1
		elif str(s.get("dimension", "")) == "the_hollow":
			hollow_structures += 1

	for mid in MOBS.keys():
		var m: Dictionary = MOBS[mid]
		if bool(m.get("has_boss", true)):
			errors.append("mob_has_boss:%s" % mid)
		if not LOOT_TABLES.has(str(m.get("loot_table_id", ""))):
			errors.append("mob_missing_loot_table:%s" % mid)
		if int(m.get("hp", 0)) <= 0:
			errors.append("mob_invalid_hp:%s" % mid)
		if str(m.get("dimension", "")) == "emberdeep":
			ember_mobs += 1
		elif str(m.get("dimension", "")) == "the_hollow":
			hollow_mobs += 1

	for tid in LOOT_TABLES.keys():
		var t: Dictionary = LOOT_TABLES[tid]
		if bool(t.get("has_boss", true)):
			errors.append("loot_table_has_boss:%s" % tid)
		if int(t.get("burn_bps", -1)) != 0:
			errors.append("loot_table_nonzero_burn:%s" % tid)
		var entries: Array = t.get("entries", [])
		if entries.is_empty():
			errors.append("loot_table_empty:%s" % tid)
		for e in entries:
			if not RARITY_TIERS.has(str(e.get("tier", ""))):
				errors.append("loot_invalid_tier:%s" % tid)
			if int(e.get("weight", 0)) <= 0:
				errors.append("loot_invalid_weight:%s" % tid)

	if ember_structures != 4 or hollow_structures != 4:
		errors.append("expected_4_structures_per_dimension")
	if ember_mobs != 4 or hollow_mobs != 4:
		errors.append("expected_4_mobs_per_dimension")

	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"ember_structures": ember_structures,
		"hollow_structures": hollow_structures,
		"ember_mobs": ember_mobs,
		"hollow_mobs": hollow_mobs,
		"loot_tables": LOOT_TABLES.size(),
		"has_boss": false,
		"burn_bps": 0,
	}


# ---------------------------------------------------------------------------
# Serialization & Federation (kind 30078, LWW seq > ts > node_id > id)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"version": VERSION,
		"base_tag": BASE_TAG,
		"domain": DOMAIN,
		"director_default_enabled": DIRECTOR_DEFAULT_ENABLED,
		"has_boss": HAS_BOSS,
		"discovered_structures": discovered_structures.duplicate(true),
		"roll_history": roll_history.duplicate(true),
		"applied_ids": applied_ids.duplicate(),
		"lww_cursor": lww_cursor.duplicate(true),
	}


func from_dict(data: Dictionary) -> void:
	reset_state()
	if data.has("discovered_structures") and data["discovered_structures"] is Dictionary:
		discovered_structures = data["discovered_structures"].duplicate(true)
	if data.has("roll_history") and data["roll_history"] is Array:
		roll_history = data["roll_history"].duplicate(true)
	if data.has("applied_ids") and data["applied_ids"] is Array:
		for eid in data["applied_ids"]:
			_mark_applied_id(str(eid))
	if data.has("lww_cursor") and data["lww_cursor"] is Dictionary:
		lww_cursor = data["lww_cursor"].duplicate(true)


func _mark_applied_id(event_id: String) -> void:
	if applied_id_set.has(event_id):
		return
	applied_ids.append(event_id)
	applied_id_set[event_id] = true
	while applied_ids.size() > MAX_APPLIED_IDS:
		var evicted := str(applied_ids.pop_front())
		applied_id_set.erase(evicted)


func _is_lww_newer(entity_key: String, seq: int, ts: int, node_id: String, event_id: String) -> bool:
	if not lww_cursor.has(entity_key):
		return true
	var cur: Dictionary = lww_cursor[entity_key]
	if seq != int(cur["seq"]):
		return seq > int(cur["seq"])
	if ts != int(cur["ts"]):
		return ts > int(cur["ts"])
	if node_id != str(cur["node_id"]):
		return node_id > str(cur["node_id"])
	return event_id > str(cur["id"])


func _get_tag_value(tags: Array, key: String) -> String:
	for t in tags:
		if t is Array and t.size() >= 2 and str(t[0]) == key:
			return str(t[1])
	return ""


func export_dimension_event(
	node_id: String,
	actor_npub: String,
	seq: int,
	instance: String,
	ts: int,
	event_type: String,
	prev: String,
	data: Dictionary,
	idempotency_key: String
) -> Dictionary:
	var payload := {
		"seq": seq,
		"instance": instance,
		"ts": ts,
		"type": event_type,
		"prev": prev,
		"data": data.duplicate(true),
	}
	var event_id := "%s:%s:%d:%s" % [node_id, instance, seq, idempotency_key]
	return {
		"id": event_id,
		"kind": FED_KIND,
		"created_at": ts,
		"tags": [
			["d", DOMAIN],
			["t", FED_TOPIC],
			["node", node_id],
			["idempotency-key", idempotency_key],
			["actor-npub", actor_npub],
		],
		"content": JSON.stringify(payload),
	}


func import_dimension_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	var domain := _get_tag_value(tags, "d")
	var topic := _get_tag_value(tags, "t")
	var node_id := _get_tag_value(tags, "node")
	var idem := _get_tag_value(tags, "idempotency-key")
	var actor := _get_tag_value(tags, "actor-npub")
	if domain != DOMAIN or topic != FED_TOPIC or node_id.is_empty() or idem.is_empty() or actor.is_empty():
		return {"ok": false, "error": "invalid_tags"}

	var event_id := str(event.get("id", ""))
	if event_id.is_empty():
		event_id = "%s:%s" % [node_id, idem]
	if applied_id_set.has(event_id):
		return {"ok": true, "duplicate": true, "id": event_id}

	var parsed = JSON.parse_string(str(event.get("content", "")))
	if not (parsed is Dictionary):
		return {"ok": false, "error": "invalid_json_content"}

	var seq := int(parsed.get("seq", 0))
	var ts := int(parsed.get("ts", 0))
	var ev_type := str(parsed.get("type", ""))
	var ev_data: Dictionary = parsed.get("data", {})
	var entity_key := "%s:%s" % [ev_type, str(ev_data.get("placement_id", ev_data.get("structure_id", "global")))]

	if not _is_lww_newer(entity_key, seq, ts, node_id, event_id):
		_mark_applied_id(event_id)
		return {"ok": true, "applied": false, "reason": "stale_lww", "id": event_id}

	lww_cursor[entity_key] = {"seq": seq, "ts": ts, "node_id": node_id, "id": event_id}
	_mark_applied_id(event_id)

	if ev_type == "structure_discovered":
		var pid := str(ev_data.get("placement_id", ""))
		var sid := str(ev_data.get("structure_id", ""))
		if not pid.is_empty() and STRUCTURES.has(sid):
			discovered_structures[pid] = {
				"placement_id": pid,
				"structure_id": sid,
				"dimension": str(STRUCTURES[sid]["dimension"]),
				"has_boss": false,
				"discovered_by": actor,
			}

	return {"ok": true, "applied": true, "duplicate": false, "id": event_id, "type": ev_type}


# ---------------------------------------------------------------------------
# Headless Selftest (Godot 4.8 class_name trap fix: load() + untyped vars)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var results := []
	var mod_script = load("res://scripts/dimension_content.gd")
	var inst = mod_script.new()

	var val = inst.validate_all()
	results.append({"name": "validate_all_no_boss_no_burn", "ok": bool(val.get("ok", false)) and int(val.get("ember_structures", 0)) == 4 and int(val.get("hollow_structures", 0)) == 4 and int(val.get("ember_mobs", 0)) == 4 and int(val.get("hollow_mobs", 0)) == 4})

	var roll_a = inst.roll_loot("emberdeep_reliquary_loot", 424242, 3)
	var roll_b = inst.roll_loot("emberdeep_reliquary_loot", 424242, 3)
	var det_ok = bool(roll_a.get("ok", false)) and int(roll_a.get("coins", -1)) == int(roll_b.get("coins", -2)) and int(roll_a.get("burned_coins", 1)) == 0 and not bool(roll_a.get("has_boss", true))
	results.append({"name": "deterministic_loot_roll_emberdeep", "ok": det_ok})

	var hroll = inst.roll_loot("hollow_library_loot", 991199, 4)
	results.append({"name": "deterministic_loot_roll_hollow", "ok": bool(hroll.get("ok", false)) and int(hroll.get("burned_coins", 1)) == 0 and not bool(hroll.get("has_boss", true))})

	var ev = inst.export_dimension_event("node_1", "npub1dim", 1, "inst_h", 1700001000, "structure_discovered", "", {"placement_id": "plc_01", "structure_id": "hollow_library"}, "dim_idem_01")
	var imp1 = inst.import_dimension_event(ev)
	var imp2 = inst.import_dimension_event(ev)
	results.append({"name": "federation_roundtrip_and_dedup", "ok": bool(imp1.get("applied", false)) and bool(imp2.get("duplicate", false))})

	var saved = inst.to_dict()
	var inst2 = mod_script.new()
	inst2.from_dict(saved)
	results.append({"name": "serialization_roundtrip", "ok": inst2.discovered_structures.has("plc_01") and not bool(inst2.to_dict().get("has_boss", true))})

	var failures: Array = []
	for r in results:
		if not bool(r.get("pass", r.get("ok", false))):
			failures.append("dimension_content: " + str(r.get("name", "?")) + " " + str(r.get("detail", "")))
	return failures
