class_name Mounts
extends RefCounted

# Argutara Mounts Module (Round 6, Lane 7)
# MIT License — clean-room dark fantasy mount species, taming state machine,
# lossless saddle & barding gear slots, stat resolver, ownership/stable registry,
# UI snapshot, and federation-sync-serializable event log.
#
# Preload convention (Godot 4.8 class_name trap fix):
#   const MountsMod := preload("res://scripts/mounts.gd")
# Never shadow `class_name Mounts` with a `const Mounts := preload(...)`.
# Inside selftest(), load via `load("res://scripts/mounts.gd")` with untyped vars.

const FED_KIND := 30078
const FED_DOMAIN_TAG := "argutara-mounts"
const FED_TOPIC_TAG := "argutus-fed"
const SCHEMA_VERSION := 1
const MAX_APPLIED_IDS := 8192
const MAX_STABLE_SLOTS_DEFAULT := 8
const SUMMON_COOLDOWN_SEC := 8.0
const SPOOK_COOLDOWN_SEC := 12.0
const DROP_KEY_ACTION := "G"
const TAME_THRESHOLD_DEFAULT := 100
const TRUST_MIN := 0
const TRUST_MAX := 100

const GEAR_SLOTS := ["saddle", "barding", "bridle", "saddlebag"]

const TAME_STATES := ["wild", "wary", "calming", "bonding", "tamed", "spooked"]

const SPECIES_CATALOG := {
	"warhorse": {
		"id": "warhorse",
		"name": "Ironshod Warhorse",
		"title": "Heavy Banner Steed",
		"biome": "ashen_plains",
		"temper": "steadfast",
		"preferred_feed": "oats_bundle",
		"secondary_feed": "dried_clover",
		"base_stats": {
			"speed": 9.2,
			"sprint_speed": 13.4,
			"stamina_max": 120.0,
			"stamina_regen": 11.0,
			"jump_height": 2.4,
			"swim_speed": 3.2,
			"carry_capacity": 160.0,
			"armor_base": 4.0,
			"fall_resist": 0.15,
			"climb_grade": 32.0
		},
		"base_trust_gain": 18,
		"tame_threshold": 100,
		"allowed_slots": ["saddle", "barding", "bridle", "saddlebag"]
	},
	"steppe_courser": {
		"id": "steppe_courser",
		"name": "Steppe Courser",
		"title": "Wind-Cleft Runner",
		"biome": "amber_steppe",
		"temper": "skittish",
		"preferred_feed": "honeyed_millet",
		"secondary_feed": "oats_bundle",
		"base_stats": {
			"speed": 11.4,
			"sprint_speed": 16.8,
			"stamina_max": 140.0,
			"stamina_regen": 13.5,
			"jump_height": 2.8,
			"swim_speed": 3.8,
			"carry_capacity": 100.0,
			"armor_base": 1.0,
			"fall_resist": 0.10,
			"climb_grade": 30.0
		},
		"base_trust_gain": 14,
		"tame_threshold": 100,
		"allowed_slots": ["saddle", "barding", "bridle", "saddlebag"]
	},
	"marsh_strider": {
		"id": "marsh_strider",
		"name": "Marsh Strider",
		"title": "Bog-Wading Stalker",
		"biome": "mire_fen",
		"temper": "stoic",
		"preferred_feed": "reed_tubers",
		"secondary_feed": "salted_minnows",
		"base_stats": {
			"speed": 7.6,
			"sprint_speed": 10.6,
			"stamina_max": 115.0,
			"stamina_regen": 12.0,
			"jump_height": 2.1,
			"swim_speed": 7.4,
			"carry_capacity": 135.0,
			"armor_base": 2.5,
			"fall_resist": 0.20,
			"climb_grade": 28.0
		},
		"base_trust_gain": 16,
		"tame_threshold": 100,
		"allowed_slots": ["saddle", "barding", "bridle", "saddlebag"]
	},
	"ashland_stag": {
		"id": "ashland_stag",
		"name": "Ashland Stag",
		"title": "Cinder-Antlered Hart",
		"biome": "cinder_wood",
		"temper": "proud",
		"preferred_feed": "ember_lichen",
		"secondary_feed": "dried_clover",
		"base_stats": {
			"speed": 10.5,
			"sprint_speed": 15.2,
			"stamina_max": 130.0,
			"stamina_regen": 14.0,
			"jump_height": 3.9,
			"swim_speed": 4.2,
			"carry_capacity": 95.0,
			"armor_base": 2.0,
			"fall_resist": 0.35,
			"climb_grade": 38.0
		},
		"base_trust_gain": 12,
		"tame_threshold": 100,
		"allowed_slots": ["saddle", "barding", "bridle", "saddlebag"]
	},
	"crag_ram": {
		"id": "crag_ram",
		"name": "Crag Ram",
		"title": "Slate-Hoofed Climber",
		"biome": "basalt_peaks",
		"temper": "stubborn",
		"preferred_feed": "frost_thistle",
		"secondary_feed": "salt_lick",
		"base_stats": {
			"speed": 7.9,
			"sprint_speed": 11.5,
			"stamina_max": 145.0,
			"stamina_regen": 10.5,
			"jump_height": 3.6,
			"swim_speed": 2.8,
			"carry_capacity": 150.0,
			"armor_base": 5.5,
			"fall_resist": 0.45,
			"climb_grade": 52.0
		},
		"base_trust_gain": 13,
		"tame_threshold": 100,
		"allowed_slots": ["saddle", "barding", "bridle", "saddlebag"]
	},
	"hollow_hound": {
		"id": "hollow_hound",
		"name": "Hollow Hound",
		"title": "Grave-Track Runner",
		"biome": "gloom_hollows",
		"temper": "feral",
		"preferred_feed": "charred_marrow",
		"secondary_feed": "raw_sinew",
		"base_stats": {
			"speed": 10.9,
			"sprint_speed": 16.0,
			"stamina_max": 110.0,
			"stamina_regen": 15.5,
			"jump_height": 3.3,
			"swim_speed": 4.9,
			"carry_capacity": 85.0,
			"armor_base": 3.0,
			"fall_resist": 0.25,
			"climb_grade": 40.0
		},
		"base_trust_gain": 11,
		"tame_threshold": 100,
		"allowed_slots": ["saddle", "barding", "bridle", "saddlebag"]
	}
}

const DEFAULT_GEAR_CATALOG := {
	"saddle_hide": {
		"item_id": "saddle_hide",
		"slot": "saddle",
		"name": "Stitched Hide Saddle",
		"tier": 1,
		"modifiers": {"stamina_regen": 1.0, "speed": 0.2},
		"weight": 6.0,
		"max_condition": 100
	},
	"saddle_ranger": {
		"item_id": "saddle_ranger",
		"slot": "saddle",
		"name": "Warden Trail Saddle",
		"tier": 2,
		"modifiers": {"speed": 0.6, "sprint_speed": 0.9, "stamina_max": 15.0},
		"weight": 7.5,
		"max_condition": 150
	},
	"barding_boiled_leather": {
		"item_id": "barding_boiled_leather",
		"slot": "barding",
		"name": "Boiled Leather Barding",
		"tier": 1,
		"modifiers": {"armor_base": 3.0, "speed": -0.3},
		"weight": 12.0,
		"max_condition": 120
	},
	"barding_blackiron": {
		"item_id": "barding_blackiron",
		"slot": "barding",
		"name": "Blackiron Plate Barding",
		"tier": 3,
		"modifiers": {"armor_base": 9.0, "speed": -0.9, "sprint_speed": -1.1, "jump_height": -0.3},
		"weight": 28.0,
		"max_condition": 260
	},
	"bridle_hemp": {
		"item_id": "bridle_hemp",
		"slot": "bridle",
		"name": "Braided Hemp Bridle",
		"tier": 1,
		"modifiers": {"stamina_regen": 0.8},
		"weight": 2.0,
		"max_condition": 80
	},
	"bridle_silverbit": {
		"item_id": "bridle_silverbit",
		"slot": "bridle",
		"name": "Silverbit Command Bridle",
		"tier": 2,
		"modifiers": {"stamina_regen": 2.0, "sprint_speed": 0.6, "climb_grade": 3.0},
		"weight": 2.5,
		"max_condition": 140
	},
	"saddlebag_waxed": {
		"item_id": "saddlebag_waxed",
		"slot": "saddlebag",
		"name": "Waxed Canvas Panniers",
		"tier": 1,
		"modifiers": {"carry_capacity": 45.0, "speed": -0.2},
		"weight": 5.0,
		"max_condition": 100
	},
	"saddlebag_merchant": {
		"item_id": "saddlebag_merchant",
		"slot": "saddlebag",
		"name": "Chartered Pack Frame",
		"tier": 2,
		"modifiers": {"carry_capacity": 95.0, "speed": -0.5, "swim_speed": -0.4},
		"weight": 9.0,
		"max_condition": 160
	}
}

const BIOME_TERRAIN_MULTIPLIERS := {
	"ashen_plains": {"speed": 1.0, "swim": 1.0},
	"amber_steppe": {"speed": 1.08, "swim": 0.95},
	"mire_fen": {"speed": 0.78, "swim": 1.15},
	"cinder_wood": {"speed": 0.94, "swim": 0.9},
	"basalt_peaks": {"speed": 0.86, "swim": 0.85},
	"gloom_hollows": {"speed": 0.96, "swim": 0.92}
}

var instance_id: String = "local"
var node_id: String = "node-local"
var director_enabled: bool = false
var seq_counter: int = 0
var last_event_id: String = ""

# mount_id -> mount record dictionary
var mounts: Dictionary = {}
# actor_npub -> {active_mount_id, mounted, stable_slots, max_slots, last_summon_ts}
var registries: Dictionary = {}
# Applied federation event ids (FIFO-capped at MAX_APPLIED_IDS)
var applied_ids: Dictionary = {}
var applied_order: Array = []
# LWW cursor per mount_id -> {seq, ts, node_id, id}
var lww_index: Dictionary = {}
var _id_counter: int = 0


func _init(p_instance_id: String = "local", p_node_id: String = "node-local") -> void:
	instance_id = p_instance_id
	node_id = p_node_id
	director_enabled = false


static func get_species_ids() -> Array:
	var ids: Array = SPECIES_CATALOG.keys()
	ids.sort()
	return ids


static func get_species(species_id: String) -> Dictionary:
	if SPECIES_CATALOG.has(species_id):
		return SPECIES_CATALOG[species_id].duplicate(true)
	return {}


static func get_gear_template(item_id: String) -> Dictionary:
	if DEFAULT_GEAR_CATALOG.has(item_id):
		var tpl: Dictionary = DEFAULT_GEAR_CATALOG[item_id].duplicate(true)
		tpl["condition"] = tpl.get("max_condition", 100)
		return tpl
	return {}


func _next_mount_id(species_id: String) -> String:
	_id_counter += 1
	return "mnt_%s_%d_%d" % [species_id, seq_counter, _id_counter]


func _ensure_registry(actor_npub: String) -> Dictionary:
	if not registries.has(actor_npub):
		registries[actor_npub] = {
			"actor_npub": actor_npub,
			"active_mount_id": "",
			"mounted": false,
			"stable_slots": [],
			"max_slots": MAX_STABLE_SLOTS_DEFAULT,
			"last_summon_ts": -9999.0
		}
	return registries[actor_npub]


func spawn_wild_mount(species_id: String, custom_id: String = "", now_ts: float = 0.0) -> Dictionary:
	if not SPECIES_CATALOG.has(species_id):
		return {"ok": false, "error": "unknown_species", "species_id": species_id}
	var spec: Dictionary = SPECIES_CATALOG[species_id]
	var mid = custom_id if custom_id != "" else _next_mount_id(species_id)
	var base: Dictionary = spec["base_stats"]
	var record = {
		"mount_id": mid,
		"species_id": species_id,
		"name": spec["name"],
		"owner_npub": "",
		"tame_state": "wild",
		"trust": 0,
		"tame_threshold": int(spec.get("tame_threshold", TAME_THRESHOLD_DEFAULT)),
		"stamina": float(base.get("stamina_max", 100.0)),
		"load_weight": 0.0,
		"spook_until_ts": 0.0,
		"summoned": false,
		"stabled": false,
		"last_biome": spec.get("biome", "ashen_plains"),
		"updated_ts": now_ts,
		"gear": {
			"saddle": null,
			"barding": null,
			"bridle": null,
			"saddlebag": null
		}
	}
	mounts[mid] = record
	return {"ok": true, "mount": record.duplicate(true)}


func get_mount(mount_id: String) -> Dictionary:
	if mounts.has(mount_id):
		return mounts[mount_id].duplicate(true)
	return {}


func list_actor_mounts(actor_npub: String) -> Array:
	var result: Array = []
	for mid in mounts.keys():
		var m: Dictionary = mounts[mid]
		if str(m.get("owner_npub", "")) == actor_npub:
			result.append(m.duplicate(true))
	return result


# Taming state machine: wild -> wary -> calming -> bonding -> tamed (or spooked cooldown)
func _advance_tame_state(m: Dictionary, now_ts: float) -> void:
	if str(m.get("tame_state", "wild")) == "tamed":
		return
	var spook_until = float(m.get("spook_until_ts", 0.0))
	if str(m.get("tame_state", "wild")) == "spooked" and now_ts < spook_until:
		return
	var trust = int(m.get("trust", 0))
	var threshold = int(m.get("tame_threshold", TAME_THRESHOLD_DEFAULT))
	if trust >= threshold:
		m["tame_state"] = "tamed"
	elif trust >= 65:
		m["tame_state"] = "bonding"
	elif trust >= 30:
		m["tame_state"] = "calming"
	elif trust > 0:
		m["tame_state"] = "wary"
	else:
		m["tame_state"] = "wild"


func feed_mount(mount_id: String, feed_item_id: String, actor_npub: String, now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found"}
	var m: Dictionary = mounts[mount_id]
	var spec: Dictionary = SPECIES_CATALOG[m["species_id"]]
	if str(m.get("tame_state", "wild")) == "spooked" and now_ts < float(m.get("spook_until_ts", 0.0)):
		return {"ok": false, "error": "mount_spooked", "spook_until_ts": m["spook_until_ts"]}
	var gain = int(spec.get("base_trust_gain", 12))
	var quality = "basic"
	if feed_item_id == str(spec.get("preferred_feed", "")):
		gain = int(round(float(gain) * 1.6))
		quality = "preferred"
	elif feed_item_id == str(spec.get("secondary_feed", "")):
		gain = int(round(float(gain) * 1.25))
		quality = "secondary"
	else:
		gain = maxi(4, int(round(float(gain) * 0.6)))
	var old_trust = int(m.get("trust", 0))
	var new_trust = clampi(old_trust + gain, TRUST_MIN, TRUST_MAX)
	m["trust"] = new_trust
	# Restore stamina when fed
	var max_stam = float(resolve_stats(mount_id).get("stamina_max", 100.0))
	m["stamina"] = minf(max_stam, float(m.get("stamina", 0.0)) + 25.0)
	var prev_state = str(m.get("tame_state", "wild"))
	_advance_tame_state(m, now_ts)
	m["updated_ts"] = now_ts
	return {
		"ok": true,
		"mount_id": mount_id,
		"actor_npub": actor_npub,
		"feed_quality": quality,
		"trust_gain": new_trust - old_trust,
		"trust": new_trust,
		"prev_state": prev_state,
		"tame_state": m["tame_state"]
	}


func calm_mount(mount_id: String, actor_npub: String, skill_bonus: int = 0, now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found"}
	var m: Dictionary = mounts[mount_id]
	var prev_state = str(m.get("tame_state", "wild"))
	var cleared_spook = false
	if prev_state == "spooked":
		m["spook_until_ts"] = 0.0
		m["tame_state"] = "wary"
		cleared_spook = true
	var gain = clampi(10 + skill_bonus, 4, 30)
	m["trust"] = clampi(int(m.get("trust", 0)) + gain, TRUST_MIN, TRUST_MAX)
	_advance_tame_state(m, now_ts)
	m["updated_ts"] = now_ts
	return {
		"ok": true,
		"mount_id": mount_id,
		"actor_npub": actor_npub,
		"cleared_spook": cleared_spook,
		"trust": m["trust"],
		"tame_state": m["tame_state"]
	}


func attempt_mount_tame(mount_id: String, actor_npub: String, now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found"}
	var m: Dictionary = mounts[mount_id]
	var state = str(m.get("tame_state", "wild"))
	if state == "tamed":
		if str(m.get("owner_npub", "")) != "" and str(m.get("owner_npub", "")) != actor_npub:
			return {"ok": false, "error": "owned_by_other", "owner_npub": m["owner_npub"]}
		if str(m.get("owner_npub", "")) == "":
			m["owner_npub"] = actor_npub
		var reg = _ensure_registry(actor_npub)
		reg["active_mount_id"] = mount_id
		reg["mounted"] = true
		m["summoned"] = true
		m["stabled"] = false
		m["updated_ts"] = now_ts
		return {"ok": true, "tamed": true, "mounted": true, "mount_id": mount_id, "tame_state": "tamed"}
	if state == "spooked" and now_ts < float(m.get("spook_until_ts", 0.0)):
		return {"ok": false, "error": "mount_spooked", "spook_until_ts": m["spook_until_ts"]}
	var trust = int(m.get("trust", 0))
	var threshold = int(m.get("tame_threshold", TAME_THRESHOLD_DEFAULT))
	if trust >= threshold:
		m["tame_state"] = "tamed"
		m["owner_npub"] = actor_npub
		m["summoned"] = true
		m["stabled"] = false
		m["updated_ts"] = now_ts
		var reg2 = _ensure_registry(actor_npub)
		reg2["active_mount_id"] = mount_id
		reg2["mounted"] = true
		if not reg2["stable_slots"].has(mount_id) and reg2["stable_slots"].size() < int(reg2["max_slots"]):
			reg2["stable_slots"].append(mount_id)
		return {"ok": true, "tamed": true, "mounted": true, "mount_id": mount_id, "trust": trust, "tame_state": "tamed"}
	if trust >= 65:
		# Bonding attempt succeeds partially without spooking
		m["trust"] = clampi(trust + 12, TRUST_MIN, TRUST_MAX)
		_advance_tame_state(m, now_ts)
		if str(m["tame_state"]) == "tamed":
			m["owner_npub"] = actor_npub
			m["summoned"] = true
			var reg3 = _ensure_registry(actor_npub)
			reg3["active_mount_id"] = mount_id
			reg3["mounted"] = true
			if not reg3["stable_slots"].has(mount_id) and reg3["stable_slots"].size() < int(reg3["max_slots"]):
				reg3["stable_slots"].append(mount_id)
		m["updated_ts"] = now_ts
		return {
			"ok": true,
			"tamed": str(m["tame_state"]) == "tamed",
			"mounted": str(m["tame_state"]) == "tamed",
			"mount_id": mount_id,
			"trust": m["trust"],
			"tame_state": m["tame_state"]
		}
	# Premature mount attempt spooks the animal and slightly reduces trust
	m["tame_state"] = "spooked"
	m["spook_until_ts"] = now_ts + SPOOK_COOLDOWN_SEC
	m["trust"] = clampi(trust - 8, TRUST_MIN, TRUST_MAX)
	m["updated_ts"] = now_ts
	return {
		"ok": false,
		"error": "spooked_early_mount",
		"tamed": false,
		"mounted": false,
		"mount_id": mount_id,
		"trust": m["trust"],
		"tame_state": "spooked",
		"spook_until_ts": m["spook_until_ts"]
	}


# Lossless gear equip/unequip — NEVER destroys or burns displaced items.
# Returns displaced_item Dictionary (or null) so the caller returns it to inventory.
func equip_gear(mount_id: String, slot: String, item: Dictionary, actor_npub: String, now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found", "returned_item": item}
	if not GEAR_SLOTS.has(slot):
		return {"ok": false, "error": "invalid_slot", "returned_item": item}
	var m: Dictionary = mounts[mount_id]
	if str(m.get("owner_npub", "")) != "" and str(m.get("owner_npub", "")) != actor_npub:
		return {"ok": false, "error": "not_owner", "returned_item": item}
	var item_slot = str(item.get("slot", ""))
	if item_slot != slot:
		return {"ok": false, "error": "slot_mismatch", "expected": slot, "actual": item_slot, "returned_item": item}
	var gear: Dictionary = m["gear"]
	var displaced = gear.get(slot, null)
	if displaced is Dictionary:
		displaced = displaced.duplicate(true)
	var normalized = {
		"item_id": str(item.get("item_id", "")),
		"slot": slot,
		"name": str(item.get("name", item.get("item_id", "Gear"))),
		"tier": int(item.get("tier", 1)),
		"modifiers": item.get("modifiers", {}).duplicate(true),
		"weight": float(item.get("weight", 0.0)),
		"condition": int(item.get("condition", item.get("max_condition", 100))),
		"max_condition": int(item.get("max_condition", 100))
	}
	gear[slot] = normalized
	m["gear"] = gear
	m["updated_ts"] = now_ts
	return {
		"ok": true,
		"mount_id": mount_id,
		"slot": slot,
		"equipped": normalized.duplicate(true),
		"displaced_item": displaced
	}


func unequip_gear(mount_id: String, slot: String, actor_npub: String, now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found", "returned_item": null}
	if not GEAR_SLOTS.has(slot):
		return {"ok": false, "error": "invalid_slot", "returned_item": null}
	var m: Dictionary = mounts[mount_id]
	if str(m.get("owner_npub", "")) != "" and str(m.get("owner_npub", "")) != actor_npub:
		return {"ok": false, "error": "not_owner", "returned_item": null}
	var gear: Dictionary = m["gear"]
	var existing = gear.get(slot, null)
	if existing == null:
		return {"ok": true, "mount_id": mount_id, "slot": slot, "returned_item": null, "was_empty": true}
	var returned = (existing as Dictionary).duplicate(true)
	gear[slot] = null
	m["gear"] = gear
	m["updated_ts"] = now_ts
	return {
		"ok": true,
		"mount_id": mount_id,
		"slot": slot,
		"returned_item": returned,
		"was_empty": false
	}


func resolve_stats(mount_id: String, biome_id: String = "", rider_bonus: Dictionary = {}) -> Dictionary:
	if not mounts.has(mount_id):
		return {}
	var m: Dictionary = mounts[mount_id]
	var spec: Dictionary = SPECIES_CATALOG[m["species_id"]]
	var stats: Dictionary = spec["base_stats"].duplicate(true)
	var gear: Dictionary = m.get("gear", {})
	var gear_weight = 0.0
	for slot in GEAR_SLOTS:
		var item = gear.get(slot, null)
		if item is Dictionary:
			gear_weight += float(item.get("weight", 0.0))
			var mods: Dictionary = item.get("modifiers", {})
			for stat_key in mods.keys():
				stats[stat_key] = float(stats.get(stat_key, 0.0)) + float(mods[stat_key])
	for b_key in rider_bonus.keys():
		stats[b_key] = float(stats.get(b_key, 0.0)) + float(rider_bonus[b_key])

	var effective_biome = biome_id if biome_id != "" else str(m.get("last_biome", "ashen_plains"))
	var b_mult: Dictionary = BIOME_TERRAIN_MULTIPLIERS.get(effective_biome, {"speed": 1.0, "swim": 1.0})
	stats["speed"] = float(stats.get("speed", 6.0)) * float(b_mult.get("speed", 1.0))
	stats["sprint_speed"] = float(stats.get("sprint_speed", 9.0)) * float(b_mult.get("speed", 1.0))
	stats["swim_speed"] = float(stats.get("swim_speed", 2.5)) * float(b_mult.get("swim", 1.0))

	# Encumbrance penalty if cargo + gear exceeds carry capacity
	var total_load = float(m.get("load_weight", 0.0)) + gear_weight
	var cap = maxf(20.0, float(stats.get("carry_capacity", 100.0)))
	var encumbered = total_load > cap
	if encumbered:
		var ratio = clampf(cap / maxf(total_load, 0.01), 0.45, 1.0)
		stats["speed"] = float(stats["speed"]) * ratio
		stats["sprint_speed"] = float(stats["sprint_speed"]) * ratio
		stats["jump_height"] = float(stats["jump_height"]) * ratio

	# Safe floors/clamps
	stats["speed"] = maxf(2.0, snappedf(float(stats["speed"]), 0.01))
	stats["sprint_speed"] = maxf(float(stats["speed"]), snappedf(float(stats["sprint_speed"]), 0.01))
	stats["stamina_max"] = maxf(20.0, snappedf(float(stats["stamina_max"]), 0.01))
	stats["stamina_regen"] = maxf(1.0, snappedf(float(stats["stamina_regen"]), 0.01))
	stats["jump_height"] = maxf(0.8, snappedf(float(stats["jump_height"]), 0.01))
	stats["swim_speed"] = maxf(1.0, snappedf(float(stats["swim_speed"]), 0.01))
	stats["carry_capacity"] = maxf(20.0, snappedf(cap, 0.01))
	stats["armor_base"] = maxf(0.0, snappedf(float(stats["armor_base"]), 0.01))
	stats["fall_resist"] = clampf(snappedf(float(stats["fall_resist"]), 0.01), 0.0, 0.85)
	stats["climb_grade"] = clampf(snappedf(float(stats["climb_grade"]), 0.01), 15.0, 65.0)
	stats["encumbered"] = encumbered
	stats["total_load"] = snappedf(total_load, 0.01)
	stats["biome"] = effective_biome
	return stats


func set_load_weight(mount_id: String, load_kg: float, now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found"}
	mounts[mount_id]["load_weight"] = maxf(0.0, load_kg)
	mounts[mount_id]["updated_ts"] = now_ts
	return {"ok": true, "mount_id": mount_id, "load_weight": mounts[mount_id]["load_weight"]}


func rename_mount(mount_id: String, new_name: String, actor_npub: String, now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found"}
	var m: Dictionary = mounts[mount_id]
	if str(m.get("owner_npub", "")) != actor_npub:
		return {"ok": false, "error": "not_owner"}
	var trimmed = new_name.strip_edges()
	if trimmed == "":
		return {"ok": false, "error": "empty_name"}
	m["name"] = trimmed.substr(0, 40)
	m["updated_ts"] = now_ts
	return {"ok": true, "mount_id": mount_id, "name": m["name"]}


func stable_mount(mount_id: String, actor_npub: String, now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found"}
	var m: Dictionary = mounts[mount_id]
	if str(m.get("owner_npub", "")) != actor_npub:
		return {"ok": false, "error": "not_owner"}
	var reg = _ensure_registry(actor_npub)
	var slots: Array = reg["stable_slots"]
	if not slots.has(mount_id):
		if slots.size() >= int(reg["max_slots"]):
			return {"ok": false, "error": "stable_full", "max_slots": reg["max_slots"]}
		slots.append(mount_id)
	reg["stable_slots"] = slots
	if str(reg.get("active_mount_id", "")) == mount_id:
		reg["mounted"] = false
	m["summoned"] = false
	m["stabled"] = true
	m["updated_ts"] = now_ts
	return {"ok": true, "mount_id": mount_id, "stabled": true, "slots_used": slots.size()}


func summon_mount(mount_id: String, actor_npub: String, now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found"}
	var m: Dictionary = mounts[mount_id]
	if str(m.get("owner_npub", "")) != actor_npub:
		return {"ok": false, "error": "not_owner"}
	var reg = _ensure_registry(actor_npub)
	if now_ts - float(reg.get("last_summon_ts", -9999.0)) < SUMMON_COOLDOWN_SEC:
		return {"ok": false, "error": "summon_cooldown", "ready_at_ts": float(reg["last_summon_ts"]) + SUMMON_COOLDOWN_SEC}
	reg["active_mount_id"] = mount_id
	reg["last_summon_ts"] = now_ts
	m["summoned"] = true
	m["stabled"] = false
	m["updated_ts"] = now_ts
	return {"ok": true, "mount_id": mount_id, "summoned": true, "active_mount_id": mount_id}


func dismiss_mount(actor_npub: String, now_ts: float = 0.0) -> Dictionary:
	var reg = _ensure_registry(actor_npub)
	var mid = str(reg.get("active_mount_id", ""))
	if mid == "" or not mounts.has(mid):
		return {"ok": false, "error": "no_active_mount"}
	mounts[mid]["summoned"] = false
	mounts[mid]["updated_ts"] = now_ts
	reg["mounted"] = false
	reg["active_mount_id"] = ""
	return {"ok": true, "mount_id": mid, "dismissed": true}


func transfer_ownership(mount_id: String, from_npub: String, to_npub: String, now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found"}
	var m: Dictionary = mounts[mount_id]
	if str(m.get("owner_npub", "")) != from_npub:
		return {"ok": false, "error": "not_owner"}
	if to_npub == "":
		return {"ok": false, "error": "invalid_recipient"}
	var from_reg = _ensure_registry(from_npub)
	from_reg["stable_slots"].erase(mount_id)
	if str(from_reg.get("active_mount_id", "")) == mount_id:
		from_reg["active_mount_id"] = ""
		from_reg["mounted"] = false
	var to_reg = _ensure_registry(to_npub)
	if to_reg["stable_slots"].size() < int(to_reg["max_slots"]) and not to_reg["stable_slots"].has(mount_id):
		to_reg["stable_slots"].append(mount_id)
	m["owner_npub"] = to_npub
	m["updated_ts"] = now_ts
	return {"ok": true, "mount_id": mount_id, "owner_npub": to_npub}


func build_ui_snapshot(actor_npub: String, biome_id: String = "") -> Dictionary:
	var reg = _ensure_registry(actor_npub)
	var owned = list_actor_mounts(actor_npub)
	var active_id = str(reg.get("active_mount_id", ""))
	var active_summary: Dictionary = {}
	if active_id != "" and mounts.has(active_id):
		active_summary = {
			"mount": mounts[active_id].duplicate(true),
			"stats": resolve_stats(active_id, biome_id)
		}
	return {
		"actor_npub": actor_npub,
		"director_enabled": director_enabled,
		"active_mount_id": active_id,
		"mounted": bool(reg.get("mounted", false)),
		"stable_used": reg["stable_slots"].size(),
		"stable_max": int(reg["max_slots"]),
		"owned_mounts": owned,
		"active_summary": active_summary,
		"controls": {
			"kbm": {
				"mount_dismount": "E",
				"summon": "H",
				"sprint": "Shift",
				"jump": "Space",
				"drop_item": DROP_KEY_ACTION
			},
			"controller": {
				"mount_dismount": "West (X/Square)",
				"summon": "D-Pad Up",
				"sprint": "L3",
				"jump": "South (A/Cross)",
				"drop_item": "B/Circle (Hold) / G-parity"
			},
			"touch": {
				"mount_dismount": "Tap Mount Badge",
				"summon": "Whistle Button",
				"sprint": "Sprint Toggle",
				"jump": "Jump Button",
				"drop_item": "Drop Action (G)"
			},
			"vr": {
				"mount_dismount": "Grip + Trigger",
				"summon": "Left Menu Tap",
				"sprint": "Thumbstick Click",
				"jump": "Right A",
				"drop_item": "Right B (G)"
			}
		}
	}


# Federation sync-serializable event export/import (kind: 30078, LWW seq > ts > node_id > id)
func _record_applied_id(event_id: String) -> void:
	if applied_ids.has(event_id):
		return
	applied_ids[event_id] = true
	applied_order.append(event_id)
	while applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = str(applied_order.pop_front())
		applied_ids.erase(oldest)


func _compare_lww(a: Dictionary, b: Dictionary) -> int:
	# Returns 1 if a > b, -1 if a < b, 0 if equal
	var a_seq = int(a.get("seq", 0))
	var b_seq = int(b.get("seq", 0))
	if a_seq != b_seq:
		return 1 if a_seq > b_seq else -1
	var a_ts = float(a.get("ts", 0.0))
	var b_ts = float(b.get("ts", 0.0))
	if a_ts != b_ts:
		return 1 if a_ts > b_ts else -1
	var a_node = str(a.get("node_id", ""))
	var b_node = str(b.get("node_id", ""))
	if a_node != b_node:
		return 1 if a_node > b_node else -1
	var a_id = str(a.get("id", ""))
	var b_id = str(b.get("id", ""))
	if a_id != b_id:
		return 1 if a_id > b_id else -1
	return 0


func export_mount_event(mount_id: String, actor_npub: String, event_type: String = "mount.upsert", now_ts: float = 0.0) -> Dictionary:
	if not mounts.has(mount_id):
		return {"ok": false, "error": "mount_not_found"}
	seq_counter += 1
	var prev_id = last_event_id
	var ts_val = now_ts if now_ts > 0.0 else float(mounts[mount_id].get("updated_ts", 0.0))
	var idempotency_key = "%s:%s:%s:%d" % [FED_DOMAIN_TAG, node_id, mount_id, seq_counter]
	var event_id = "ev_%s_%d" % [node_id, seq_counter]
	last_event_id = event_id
	var payload = {
		"seq": seq_counter,
		"instance": instance_id,
		"ts": ts_val,
		"type": event_type,
		"prev": prev_id,
		"data": {
			"mount": mounts[mount_id].duplicate(true)
		}
	}
	var event = {
		"id": event_id,
		"kind": FED_KIND,
		"tags": [
			["d", FED_DOMAIN_TAG],
			["t", FED_TOPIC_TAG],
			["node", node_id],
			["idempotency-key", idempotency_key],
			["actor-npub", actor_npub]
		],
		"content": JSON.stringify(payload),
		"payload": payload,
		"idempotency-key": idempotency_key,
		"actor-npub": actor_npub
	}
	_record_applied_id(event_id)
	lww_index[mount_id] = {
		"seq": seq_counter,
		"ts": ts_val,
		"node_id": node_id,
		"id": event_id
	}
	return event


func _extract_tag(tags: Array, key: String) -> String:
	for entry in tags:
		if entry is Array and entry.size() >= 2 and str(entry[0]) == key:
			return str(entry[1])
	return ""


func import_mount_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", 0)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	if _extract_tag(tags, "d") != FED_DOMAIN_TAG:
		return {"ok": false, "error": "invalid_domain_tag"}
	if _extract_tag(tags, "t") != FED_TOPIC_TAG:
		return {"ok": false, "error": "invalid_topic_tag"}
	var ev_node = _extract_tag(tags, "node")
	var ev_id = str(event.get("id", ""))
	if ev_id == "":
		return {"ok": false, "error": "missing_event_id"}
	if applied_ids.has(ev_id):
		return {"ok": true, "applied": false, "reason": "duplicate_id"}
	var idem = _extract_tag(tags, "idempotency-key")
	if idem == "":
		idem = str(event.get("idempotency-key", ""))
	if idem == "":
		return {"ok": false, "error": "missing_idempotency_key"}
	var actor = _extract_tag(tags, "actor-npub")
	if actor == "":
		actor = str(event.get("actor-npub", ""))

	var payload: Dictionary = {}
	if event.has("payload") and event["payload"] is Dictionary:
		payload = event["payload"]
	elif event.has("content") and event["content"] is String:
		var parsed = JSON.parse_string(str(event["content"]))
		if parsed is Dictionary:
			payload = parsed
	if payload.is_empty():
		return {"ok": false, "error": "invalid_payload"}

	var data: Dictionary = payload.get("data", {})
	var mount_data: Dictionary = data.get("mount", {})
	var mid = str(mount_data.get("mount_id", ""))
	if mid == "" or not SPECIES_CATALOG.has(str(mount_data.get("species_id", ""))):
		return {"ok": false, "error": "invalid_mount_data"}

	var incoming_cursor = {
		"seq": int(payload.get("seq", 0)),
		"ts": float(payload.get("ts", 0.0)),
		"node_id": ev_node,
		"id": ev_id
	}
	if lww_index.has(mid):
		var cmp = _compare_lww(incoming_cursor, lww_index[mid])
		if cmp <= 0:
			_record_applied_id(ev_id)
			return {"ok": true, "applied": false, "reason": "lww_stale"}

	mounts[mid] = mount_data.duplicate(true)
	lww_index[mid] = incoming_cursor
	_record_applied_id(ev_id)
	var owner = str(mount_data.get("owner_npub", actor))
	if owner != "":
		var reg = _ensure_registry(owner)
		if not reg["stable_slots"].has(mid) and reg["stable_slots"].size() < int(reg["max_slots"]):
			reg["stable_slots"].append(mid)
	return {"ok": true, "applied": true, "mount_id": mid, "actor_npub": owner}


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"instance_id": instance_id,
		"node_id": node_id,
		"director_enabled": director_enabled,
		"seq_counter": seq_counter,
		"last_event_id": last_event_id,
		"_id_counter": _id_counter,
		"mounts": mounts.duplicate(true),
		"registries": registries.duplicate(true),
		"applied_order": applied_order.duplicate(),
		"lww_index": lww_index.duplicate(true)
	}


func from_dict(data: Dictionary) -> void:
	instance_id = str(data.get("instance_id", "local"))
	node_id = str(data.get("node_id", "node-local"))
	director_enabled = bool(data.get("director_enabled", false))
	seq_counter = int(data.get("seq_counter", 0))
	last_event_id = str(data.get("last_event_id", ""))
	_id_counter = int(data.get("_id_counter", 0))
	mounts = data.get("mounts", {}).duplicate(true)
	registries = data.get("registries", {}).duplicate(true)
	applied_order = data.get("applied_order", []).duplicate()
	applied_ids = {}
	for eid in applied_order:
		applied_ids[str(eid)] = true
	lww_index = data.get("lww_index", {}).duplicate(true)


static func selftest() -> Array:
	var checks: Array = []
	var _script = load("res://scripts/mounts.gd")
	var sys = _script.new("test-inst", "node-a")
	checks.append({"name": "director_default_off", "ok": not sys.director_enabled})

	var sp_ids = sys.get_species_ids()
	checks.append({"name": "species_count_ge_6", "ok": sp_ids.size() >= 6})

	var spawned = sys.spawn_wild_mount("warhorse", "mnt_test_1", 10.0)
	checks.append({"name": "spawn_wild_mount", "ok": bool(spawned.get("ok", false))})

	# Early mount attempt should spook without taming
	var spook = sys.attempt_mount_tame("mnt_test_1", "npub1rider", 11.0)
	checks.append({"name": "early_mount_spooks", "ok": (not bool(spook.get("ok", true))) and str(spook.get("tame_state", "")) == "spooked"})

	var calm = sys.calm_mount("mnt_test_1", "npub1rider", 5, 12.0)
	checks.append({"name": "calm_clears_spook", "ok": bool(calm.get("ok", false)) and bool(calm.get("cleared_spook", false))})

	# Feed preferred food until tame
	var feed_ok = true
	for i in range(4):
		var fr = sys.feed_mount("mnt_test_1", "oats_bundle", "npub1rider", 13.0 + float(i))
		if not bool(fr.get("ok", false)):
			feed_ok = false
	var tamed = sys.attempt_mount_tame("mnt_test_1", "npub1rider", 20.0)
	checks.append({"name": "tame_loop_completes", "ok": feed_ok and bool(tamed.get("tamed", false))})

	# Lossless gear equip & swap
	var s1 = sys.get_gear_template("saddle_hide")
	var s2 = sys.get_gear_template("saddle_ranger")
	var eq1 = sys.equip_gear("mnt_test_1", "saddle", s1, "npub1rider", 21.0)
	var eq2 = sys.equip_gear("mnt_test_1", "saddle", s2, "npub1rider", 22.0)
	var disp = eq2.get("displaced_item", null)
	checks.append({"name": "lossless_gear_swap", "ok": bool(eq1.get("ok", false)) and (disp is Dictionary) and str(disp.get("item_id", "")) == "saddle_hide"})

	var un = sys.unequip_gear("mnt_test_1", "saddle", "npub1rider", 23.0)
	var ret = un.get("returned_item", null)
	checks.append({"name": "lossless_gear_unequip", "ok": bool(un.get("ok", false)) and (ret is Dictionary) and str(ret.get("item_id", "")) == "saddle_ranger"})

	# Re-equip barding and verify speed stat delta
	var stats_bare = sys.resolve_stats("mnt_test_1", "ashen_plains")
	var barding = sys.get_gear_template("barding_blackiron")
	sys.equip_gear("mnt_test_1", "barding", barding, "npub1rider", 24.0)
	var stats_armored = sys.resolve_stats("mnt_test_1", "ashen_plains")
	checks.append({
		"name": "barding_trades_speed_for_armor",
		"ok": float(stats_armored.get("armor_base", 0.0)) > float(stats_bare.get("armor_base", 0.0)) and float(stats_armored.get("speed", 0.0)) < float(stats_bare.get("speed", 0.0))
	})

	# Federation export/import + LWW
	var ev = sys.export_mount_event("mnt_test_1", "npub1rider", "mount.upsert", 25.0)
	var sys2 = _script.new("test-inst", "node-b")
	var imp1 = sys2.import_mount_event(ev)
	var imp_dup = sys2.import_mount_event(ev)
	checks.append({
		"name": "fed_export_import_dedupe",
		"ok": int(ev.get("kind", 0)) == 30078 and bool(imp1.get("applied", false)) and (not bool(imp_dup.get("applied", true)))
	})

	# Round-trip serialization
	var snap = sys.to_dict()
	var sys3 = _script.new("test-inst", "node-c")
	sys3.from_dict(snap)
	var ui = sys3.build_ui_snapshot("npub1rider", "ashen_plains")
	checks.append({
		"name": "serialization_and_ui_snapshot",
		"ok": ui.get("owned_mounts", []).size() == 1 and str(ui.get("controls", {}).get("kbm", {}).get("drop_item", "")) == "G"
	})

	var failures: Array = []
	for r in checks:
		if r is Dictionary and not bool(r.get("pass", r.get("ok", false))):
			failures.append("mounts: " + str(r.get("name", "?")))
		elif r is String:
			failures.append(r)
	return failures
