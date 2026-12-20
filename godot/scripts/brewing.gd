# SPDX-License-Identifier: MIT
# Argutara — Brewing Module (Round 6, Lane 5)
# Clean-room dark-fantasy potion/draught brewing state machine, active effect
# ticker with stacking rules, UI snapshot (KBM + controller parity), and
# Federation kind-30078 sync serialization.
#
# Director default: OFF. No bosses, no burned currency.
class_name Brewing
extends RefCounted

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_DOMAIN := "argutara-brewing"
const FED_NETWORK_TAG := "argutus-fed"
const MAX_APPLIED_IDS := 8192
const MAX_EXTEND_MULT := 2.0
const DEFAULT_MAX_STACKS := 3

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

enum CauldronState {
	IDLE,
	HEATING,
	INFUSING,
	MODIFYING,
	READY,
	SPOILED,
}

enum StackRule {
	REFRESH,
	STACK_INTENSITY,
	EXTEND_DURATION,
	HIGHER_WINS,
}

const BASES := {
	"spring_water": {"name": "Spring Water", "heat_time": 4.0, "biomes": ["realm_plains", "highland"]},
	"brine_distillate": {"name": "Brine Distillate", "heat_time": 5.0, "biomes": ["coast", "marsh"]},
	"ember_tea": {"name": "Ember Tea", "heat_time": 6.0, "biomes": ["ashland", "emberdeep"]},
	"hollow_dew": {"name": "Hollow Dew", "heat_time": 5.5, "biomes": ["hollow", "taiga"]},
}

const MODIFIERS := {
	"none": {
		"name": "Unmodified",
		"duration_mult": 1.0,
		"potency_mult": 1.0,
		"form": "draught",
		"aoe_radius_m": 0.0,
		"reagent_cost": {},
	},
	"amber_resin": {
		"name": "Amber Resin (Duration Boost)",
		"duration_mult": 1.5,
		"potency_mult": 1.0,
		"form": "draught",
		"aoe_radius_m": 0.0,
		"reagent_cost": {"amber_resin": 1},
	},
	"cinder_salt": {
		"name": "Cinder Salt (Potency Boost)",
		"duration_mult": 0.75,
		"potency_mult": 1.5,
		"form": "draught",
		"aoe_radius_m": 0.0,
		"reagent_cost": {"cinder_salt": 1},
	},
	"mist_ampoule": {
		"name": "Mist Ampoule (Splash Form)",
		"duration_mult": 0.75,
		"potency_mult": 1.0,
		"form": "splash",
		"aoe_radius_m": 3.5,
		"reagent_cost": {"glass_ampoule": 1},
	},
	"grave_censer": {
		"name": "Grave Censer (Lingering Mist)",
		"duration_mult": 0.9,
		"potency_mult": 0.85,
		"form": "phial_mist",
		"aoe_radius_m": 4.5,
		"reagent_cost": {"censer_dust": 1},
	},
}

const RECIPES := {
	"bloodwort_salve": {
		"id": "bloodwort_salve",
		"name": "Bloodwort Salve",
		"category": "healing",
		"base": "spring_water",
		"reagents": {"bloodwort_leaf": 2, "crushed_moss": 1},
		"biome_origin": "realm_plains",
		"brew_time": 8.0,
		"effect_id": "mending",
		"potency": 28.0,
		"duration": 18.0,
		"stack_rule": StackRule.REFRESH,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Closes cuts and steadies pulse with warm crimson sap.",
	},
	"stamina_cordial": {
		"id": "stamina_cordial",
		"name": "Stamina Cordial",
		"category": "stamina",
		"base": "spring_water",
		"reagents": {"rowan_berry": 2, "oat_honey": 1},
		"biome_origin": "realm_plains",
		"brew_time": 6.5,
		"effect_id": "second_wind",
		"potency": 24.0,
		"duration": 45.0,
		"stack_rule": StackRule.EXTEND_DURATION,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Restores lung and stride during long marches across open stone.",
	},
	"hearth_tallow": {
		"id": "hearth_tallow",
		"name": "Hearth Tallow Draught",
		"category": "warmth",
		"base": "spring_water",
		"reagents": {"pine_pitch": 2, "clove_bark": 1},
		"biome_origin": "taiga",
		"brew_time": 7.5,
		"effect_id": "inner_hearth",
		"potency": 35.0,
		"duration": 90.0,
		"stack_rule": StackRule.REFRESH,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Holds frostbite at bay beneath northern wind and sleet.",
	},
	"aegis_tincture": {
		"id": "aegis_tincture",
		"name": "Aegis Tincture",
		"category": "ward",
		"base": "hollow_dew",
		"reagents": {"pale_lichen": 2, "iron_filings": 1},
		"biome_origin": "highland",
		"brew_time": 10.0,
		"effect_id": "runic_ward",
		"potency": 18.0,
		"duration": 60.0,
		"stack_rule": StackRule.HIGHER_WINS,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Thin silver film that blunts cursed edges and stray hexes.",
	},
	"blight_purge": {
		"id": "blight_purge",
		"name": "Blight-Purge Philter",
		"category": "cleanse",
		"base": "brine_distillate",
		"reagents": {"bog_charcoal": 2, "bitter_fennel": 1},
		"biome_origin": "marsh",
		"brew_time": 9.0,
		"effect_id": "purge_blight",
		"potency": 100.0,
		"duration": 6.0,
		"stack_rule": StackRule.REFRESH,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Clears rot, mire venom, and foul fever from the blood.",
	},
	"lantern_sight": {
		"id": "lantern_sight",
		"name": "Lantern-Sight Elixir",
		"category": "perception",
		"base": "hollow_dew",
		"reagents": {"moth_scale": 2, "phosphor_cap": 1},
		"biome_origin": "hollow",
		"brew_time": 8.5,
		"effect_id": "dim_sight",
		"potency": 14.0,
		"duration": 120.0,
		"stack_rule": StackRule.EXTEND_DURATION,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Sharpens night vision and outlines faint chalk marks in gloom.",
	},
	"iron_skin_decoction": {
		"id": "iron_skin_decoction",
		"name": "Iron-Skin Decoction",
		"category": "defense",
		"base": "spring_water",
		"reagents": {"granite_moss": 2, "slag_crumb": 1},
		"biome_origin": "highland",
		"brew_time": 11.0,
		"effect_id": "iron_skin",
		"potency": 12.0,
		"duration": 50.0,
		"stack_rule": StackRule.STACK_INTENSITY,
		"max_stacks": 3,
		"polarity": "positive",
		"description": "Hardens sinew against blunt falls and timber blows.",
	},
	"quicksilver_haste": {
		"id": "quicksilver_haste",
		"name": "Quicksilver Haste",
		"category": "haste",
		"base": "brine_distillate",
		"reagents": {"silver_kelp": 2, "nettle_spur": 1},
		"biome_origin": "coast",
		"brew_time": 9.5,
		"effect_id": "swift_step",
		"potency": 0.22,
		"duration": 35.0,
		"stack_rule": StackRule.HIGHER_WINS,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Quickens footwork and tool swings at the cost of a dry throat.",
	},
	"ash_breath_elixir": {
		"id": "ash_breath_elixir",
		"name": "Ash-Breath Elixir",
		"category": "resistance",
		"base": "ember_tea",
		"reagents": {"soot_mint": 2, "basalt_salt": 1},
		"biome_origin": "ashland",
		"brew_time": 10.5,
		"effect_id": "ash_lungs",
		"potency": 45.0,
		"duration": 75.0,
		"stack_rule": StackRule.REFRESH,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Coats the throat against cinder smoke and sulfurous vents.",
	},
	"grave_calm_draught": {
		"id": "grave_calm_draught",
		"name": "Grave-Calm Draught",
		"category": "morale",
		"base": "hollow_dew",
		"reagents": {"white_yarrow": 2, "candle_wax": 1},
		"biome_origin": "hollow",
		"brew_time": 8.0,
		"effect_id": "grave_calm",
		"potency": 30.0,
		"duration": 80.0,
		"stack_rule": StackRule.STACK_INTENSITY,
		"max_stacks": 2,
		"polarity": "positive",
		"description": "Silences dread tremors near cairns and unlit corridors.",
	},
	"marsh_reed_antidote": {
		"id": "marsh_reed_antidote",
		"name": "Marsh-Reed Antidote",
		"category": "cleanse",
		"base": "brine_distillate",
		"reagents": {"sedge_root": 2, "peat_ash": 1},
		"biome_origin": "marsh",
		"brew_time": 7.0,
		"effect_id": "venom_ward",
		"potency": 40.0,
		"duration": 40.0,
		"stack_rule": StackRule.EXTEND_DURATION,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Neutralizes leech toxin and steadies shivering limbs.",
	},
	"hollow_veil_phial": {
		"id": "hollow_veil_phial",
		"name": "Hollow-Veil Phial",
		"category": "stealth",
		"base": "hollow_dew",
		"reagents": {"night_fern": 2, "ash_silk": 1},
		"biome_origin": "hollow",
		"brew_time": 11.5,
		"effect_id": "hushed_tread",
		"potency": 0.35,
		"duration": 40.0,
		"stack_rule": StackRule.HIGHER_WINS,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Dampens boot echo and softens lantern silhouette.",
	},
	"ember_marrow_tonic": {
		"id": "ember_marrow_tonic",
		"name": "Ember-Marrow Tonic",
		"category": "resistance",
		"base": "ember_tea",
		"reagents": {"cinder_root": 2, "red_ochre": 1},
		"biome_origin": "emberdeep",
		"brew_time": 12.0,
		"effect_id": "ember_ward",
		"potency": 50.0,
		"duration": 65.0,
		"stack_rule": StackRule.REFRESH,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Lets delvers haul timber and ore near scorched fissures.",
	},
	"tide_salt_restorative": {
		"id": "tide_salt_restorative",
		"name": "Tide-Salt Restorative",
		"category": "recovery",
		"base": "brine_distillate",
		"reagents": {"sea_thrift": 2, "kelp_ash": 1},
		"biome_origin": "coast",
		"brew_time": 7.0,
		"effect_id": "deep_breath",
		"potency": 32.0,
		"duration": 70.0,
		"stack_rule": StackRule.EXTEND_DURATION,
		"max_stacks": 1,
		"polarity": "positive",
		"description": "Extends breath underwater and relieves salt fatigue.",
	},
}

# Core runtime state
var node_id: String = "node-local"
var instance_id: String = "world-default"
var director_enabled: bool = false # Director default OFF
var seq: int = 0
var last_event_id: String = ""

# Cauldron state machine
var cauldron_state: int = CauldronState.IDLE
var active_base: String = ""
var active_recipe_id: String = ""
var active_modifier_id: String = "none"
var progress_sec: float = 0.0
var target_sec: float = 0.0
var heat_level: float = 0.0 # 0.0..1.0 safe band 0.35..0.90
var last_brewed_item: Dictionary = {}

# Actor -> Array of effect Dictionaries
var active_effects: Dictionary = {}

# Federation LWW & idempotency tracking
var applied_ids: Array = []
var applied_id_set: Dictionary = {}
var lww_index: Dictionary = {} # key -> {seq, ts, node_id, id}

func _init(p_node_id: String = "node-local", p_instance_id: String = "world-default") -> void:
	node_id = p_node_id
	instance_id = p_instance_id

func get_recipe(recipe_id: String) -> Dictionary:
	if RECIPES.has(recipe_id):
		return RECIPES[recipe_id].duplicate(true)
	return {}

func list_recipes(biome_filter: String = "") -> Array:
	var out: Array = []
	for key in RECIPES.keys():
		var r: Dictionary = RECIPES[key]
		if biome_filter == "" or str(r.get("biome_origin", "")) == biome_filter:
			out.append(r.duplicate(true))
	return out

func get_state_name(state: int = -1) -> String:
	var s: int = cauldron_state if state < 0 else state
	match s:
		CauldronState.IDLE:
			return "IDLE"
		CauldronState.HEATING:
			return "HEATING"
		CauldronState.INFUSING:
			return "INFUSING"
		CauldronState.MODIFYING:
			return "MODIFYING"
		CauldronState.READY:
			return "READY"
		CauldronState.SPOILED:
			return "SPOILED"
		_:
			return "UNKNOWN"

func start_base(base_id: String) -> Dictionary:
	if cauldron_state != CauldronState.IDLE:
		return {"ok": false, "error": "cauldron_busy", "state": get_state_name()}
	if not BASES.has(base_id):
		return {"ok": false, "error": "unknown_base", "base_id": base_id}
	var base: Dictionary = BASES[base_id]
	active_base = base_id
	active_recipe_id = ""
	active_modifier_id = "none"
	progress_sec = 0.0
	target_sec = float(base.get("heat_time", 5.0))
	heat_level = 0.5
	cauldron_state = CauldronState.HEATING
	last_brewed_item = {}
	return {"ok": true, "state": get_state_name(), "base_id": base_id, "target_sec": target_sec}

func add_reagent_recipe(recipe_id: String) -> Dictionary:
	if cauldron_state != CauldronState.HEATING and cauldron_state != CauldronState.INFUSING:
		return {"ok": false, "error": "invalid_state_for_reagent", "state": get_state_name()}
	if not RECIPES.has(recipe_id):
		return {"ok": false, "error": "unknown_recipe", "recipe_id": recipe_id}
	var recipe: Dictionary = RECIPES[recipe_id]
	if str(recipe.get("base", "")) != active_base:
		return {
			"ok": false,
			"error": "base_mismatch",
			"expected_base": str(recipe.get("base", "")),
			"active_base": active_base,
		}
	active_recipe_id = recipe_id
	progress_sec = 0.0
	target_sec = float(recipe.get("brew_time", 8.0))
	cauldron_state = CauldronState.INFUSING
	return {"ok": true, "state": get_state_name(), "recipe_id": recipe_id, "target_sec": target_sec}

func apply_modifier(modifier_id: String) -> Dictionary:
	if cauldron_state != CauldronState.INFUSING and cauldron_state != CauldronState.MODIFYING:
		return {"ok": false, "error": "invalid_state_for_modifier", "state": get_state_name()}
	if not MODIFIERS.has(modifier_id):
		return {"ok": false, "error": "unknown_modifier", "modifier_id": modifier_id}
	active_modifier_id = modifier_id
	cauldron_state = CauldronState.MODIFYING
	return {"ok": true, "state": get_state_name(), "modifier_id": modifier_id}

func set_heat(level: float) -> void:
	heat_level = clampf(level, 0.0, 1.0)

func tick_cauldron(delta: float) -> Dictionary:
	if delta <= 0.0:
		return {"state": get_state_name(), "progress_sec": progress_sec, "target_sec": target_sec}
	if cauldron_state == CauldronState.IDLE or cauldron_state == CauldronState.READY or cauldron_state == CauldronState.SPOILED:
		return {"state": get_state_name(), "progress_sec": progress_sec, "target_sec": target_sec}
	if heat_level > 0.95 or heat_level < 0.05:
		cauldron_state = CauldronState.SPOILED
		return {"state": get_state_name(), "spoiled": true, "reason": "temperature_out_of_band"}
	progress_sec += delta
	if progress_sec >= target_sec:
		progress_sec = target_sec
		if cauldron_state == CauldronState.INFUSING or cauldron_state == CauldronState.MODIFYING:
			cauldron_state = CauldronState.READY
			last_brewed_item = _build_brewed_item()
	return {
		"state": get_state_name(),
		"progress_sec": progress_sec,
		"target_sec": target_sec,
		"ready": cauldron_state == CauldronState.READY,
	}

func _build_brewed_item() -> Dictionary:
	var recipe: Dictionary = RECIPES.get(active_recipe_id, {})
	var mod: Dictionary = MODIFIERS.get(active_modifier_id, MODIFIERS["none"])
	var duration: float = float(recipe.get("duration", 10.0)) * float(mod.get("duration_mult", 1.0))
	var potency: float = float(recipe.get("potency", 1.0)) * float(mod.get("potency_mult", 1.0))
	return {
		"recipe_id": active_recipe_id,
		"name": str(recipe.get("name", active_recipe_id)),
		"category": str(recipe.get("category", "misc")),
		"effect_id": str(recipe.get("effect_id", "")),
		"modifier_id": active_modifier_id,
		"form": str(mod.get("form", "draught")),
		"aoe_radius_m": float(mod.get("aoe_radius_m", 0.0)),
		"potency": potency,
		"duration": duration,
		"base_duration": float(recipe.get("duration", 10.0)),
		"stack_rule": int(recipe.get("stack_rule", StackRule.REFRESH)),
		"max_stacks": int(recipe.get("max_stacks", 1)),
		"polarity": str(recipe.get("polarity", "positive")),
	}

func collect_brew() -> Dictionary:
	if cauldron_state != CauldronState.READY:
		return {"ok": false, "error": "not_ready", "state": get_state_name()}
	var item: Dictionary = last_brewed_item.duplicate(true)
	reset_cauldron()
	return {"ok": true, "item": item}

func reset_cauldron() -> void:
	cauldron_state = CauldronState.IDLE
	active_base = ""
	active_recipe_id = ""
	active_modifier_id = "none"
	progress_sec = 0.0
	target_sec = 0.0
	heat_level = 0.0
	last_brewed_item = {}

func apply_effect(actor_id: String, brewed_item: Dictionary) -> Dictionary:
	if actor_id == "" or not brewed_item.has("effect_id"):
		return {"ok": false, "error": "invalid_effect_payload"}
	var effect_id: String = str(brewed_item.get("effect_id", ""))
	if effect_id == "":
		return {"ok": false, "error": "empty_effect_id"}
	var polarity: String = str(brewed_item.get("polarity", "positive"))
	if effect_id == "purge_blight":
		var purged: int = purge_negative_effects(actor_id)
		return {"ok": true, "action": "purged", "removed_count": purged}

	if not active_effects.has(actor_id):
		active_effects[actor_id] = []
	var list: Array = active_effects[actor_id]
	var rule: int = int(brewed_item.get("stack_rule", StackRule.REFRESH))
	var new_potency: float = float(brewed_item.get("potency", 1.0))
	var new_duration: float = float(brewed_item.get("duration", 10.0))
	var base_duration: float = float(brewed_item.get("base_duration", new_duration))
	var max_stacks: int = int(brewed_item.get("max_stacks", DEFAULT_MAX_STACKS))

	for i in range(list.size()):
		var cur: Dictionary = list[i]
		if str(cur.get("effect_id", "")) == effect_id:
			match rule:
				StackRule.REFRESH:
					cur["remaining"] = maxf(float(cur.get("remaining", 0.0)), new_duration)
					cur["potency"] = new_potency
					cur["form"] = str(brewed_item.get("form", "draught"))
				StackRule.STACK_INTENSITY:
					var stacks: int = mini(int(cur.get("stacks", 1)) + 1, max_stacks)
					cur["stacks"] = stacks
					cur["remaining"] = new_duration
					cur["potency"] = new_potency * float(stacks)
				StackRule.EXTEND_DURATION:
					var cap: float = base_duration * MAX_EXTEND_MULT
					cur["remaining"] = minf(float(cur.get("remaining", 0.0)) + new_duration, cap)
				StackRule.HIGHER_WINS:
					if new_potency >= float(cur.get("potency", 0.0)):
						cur["potency"] = new_potency
						cur["remaining"] = new_duration
						cur["form"] = str(brewed_item.get("form", "draught"))
			list[i] = cur
			active_effects[actor_id] = list
			return {"ok": true, "action": "updated", "effect": cur.duplicate(true)}

	var entry: Dictionary = {
		"effect_id": effect_id,
		"recipe_id": str(brewed_item.get("recipe_id", "")),
		"name": str(brewed_item.get("name", effect_id)),
		"potency": new_potency,
		"remaining": new_duration,
		"max_duration": new_duration,
		"base_duration": base_duration,
		"stacks": 1,
		"max_stacks": max_stacks,
		"stack_rule": rule,
		"form": str(brewed_item.get("form", "draught")),
		"aoe_radius_m": float(brewed_item.get("aoe_radius_m", 0.0)),
		"polarity": polarity,
	}
	list.append(entry)
	active_effects[actor_id] = list
	return {"ok": true, "action": "applied", "effect": entry.duplicate(true)}

func apply_negative_effect(actor_id: String, effect_id: String, potency: float, duration: float) -> Dictionary:
	return apply_effect(actor_id, {
		"effect_id": effect_id,
		"recipe_id": "status_" + effect_id,
		"name": effect_id.capitalize(),
		"potency": potency,
		"duration": duration,
		"base_duration": duration,
		"stack_rule": StackRule.REFRESH,
		"max_stacks": 1,
		"form": "draught",
		"aoe_radius_m": 0.0,
		"polarity": "negative",
	})

func purge_negative_effects(actor_id: String) -> int:
	if not active_effects.has(actor_id):
		return 0
	var list: Array = active_effects[actor_id]
	var kept: Array = []
	var removed: int = 0
	for eff in list:
		if str(eff.get("polarity", "positive")) == "negative":
			removed += 1
		else:
			kept.append(eff)
	active_effects[actor_id] = kept
	return removed

func get_actor_effects(actor_id: String) -> Array:
	if not active_effects.has(actor_id):
		return []
	var out: Array = []
	for eff in active_effects[actor_id]:
		out.append(eff.duplicate(true))
	return out

func tick_effects(delta: float) -> int:
	if delta <= 0.0:
		return 0
	var expired_total: int = 0
	for actor_id in active_effects.keys():
		var list: Array = active_effects[actor_id]
		var kept: Array = []
		for eff in list:
			var rem: float = float(eff.get("remaining", 0.0)) - delta
			if rem > 0.0:
				eff["remaining"] = rem
				kept.append(eff)
			else:
				expired_total += 1
		active_effects[actor_id] = kept
	return expired_total

func build_ui_snapshot(actor_id: String, focus_id: String = "recipe_list") -> Dictionary:
	return {
		"panel": "brewing_cauldron",
		"focus_id": focus_id,
		"director_enabled": director_enabled,
		"cauldron": {
			"state": get_state_name(),
			"base_id": active_base,
			"recipe_id": active_recipe_id,
			"modifier_id": active_modifier_id,
			"progress_sec": progress_sec,
			"target_sec": target_sec,
			"heat_level": heat_level,
		},
		"recipe_count": RECIPES.size(),
		"modifier_ids": MODIFIERS.keys(),
		"active_effects": get_actor_effects(actor_id),
		"action_prompts": [
			{"id": "select_recipe", "label": "Select Recipe", "kbm": "Click / E", "pad": "A / Cross"},
			{"id": "apply_modifier", "label": "Add Modifier", "kbm": "M", "pad": "X / Square"},
			{"id": "collect", "label": "Bottle Brew", "kbm": "F", "pad": "Y / Triangle"},
			{"id": "cancel", "label": "Empty Cauldron", "kbm": "Esc", "pad": "B / Circle"},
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

func export_brewing_event(event_type: String, data: Dictionary, actor_npub: String = "", ts: int = 0) -> Dictionary:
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

func import_brewing_event(event: Dictionary) -> Dictionary:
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
	var lww_key: String = event_type
	var data: Dictionary = payload.get("data", {})
	if data.has("actor_id"):
		lww_key = "%s:%s" % [event_type, str(data.get("actor_id", ""))]
	var candidate = {
		"seq": int(payload.get("seq", 0)),
		"ts": int(payload.get("ts", 0)),
		"node_id": src_node,
		"id": idem_key,
	}
	if lww_index.has(lww_key) and not _lww_wins(candidate, lww_index[lww_key]):
		_record_applied_id(idem_key)
		return {"ok": true, "stale": true, "applied": false}

	_record_applied_id(idem_key)
	lww_index[lww_key] = candidate
	if int(candidate.get("seq", 0)) > seq:
		seq = int(candidate.get("seq", 0))
	last_event_id = idem_key

	match event_type:
		"brew_completed":
			last_brewed_item = data.get("item", {}).duplicate(true)
		"effect_applied":
			var aid: String = str(data.get("actor_id", ""))
			var item: Dictionary = data.get("item", {})
			if aid != "" and not item.is_empty():
				apply_effect(aid, item)
		"effects_purged":
			var paid: String = str(data.get("actor_id", ""))
			if paid != "":
				purge_negative_effects(paid)
	return {"ok": true, "duplicate": false, "stale": false, "applied": true, "type": event_type}

func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"node_id": node_id,
		"instance_id": instance_id,
		"director_enabled": director_enabled,
		"seq": seq,
		"last_event_id": last_event_id,
		"cauldron_state": cauldron_state,
		"active_base": active_base,
		"active_recipe_id": active_recipe_id,
		"active_modifier_id": active_modifier_id,
		"progress_sec": progress_sec,
		"target_sec": target_sec,
		"heat_level": heat_level,
		"last_brewed_item": last_brewed_item.duplicate(true),
		"active_effects": active_effects.duplicate(true),
		"applied_ids": applied_ids.duplicate(),
		"lww_index": lww_index.duplicate(true),
	}

func from_dict(d: Dictionary) -> void:
	node_id = str(d.get("node_id", node_id))
	instance_id = str(d.get("instance_id", instance_id))
	director_enabled = bool(d.get("director_enabled", false))
	seq = int(d.get("seq", 0))
	last_event_id = str(d.get("last_event_id", ""))
	cauldron_state = int(d.get("cauldron_state", CauldronState.IDLE))
	active_base = str(d.get("active_base", ""))
	active_recipe_id = str(d.get("active_recipe_id", ""))
	active_modifier_id = str(d.get("active_modifier_id", "none"))
	progress_sec = float(d.get("progress_sec", 0.0))
	target_sec = float(d.get("target_sec", 0.0))
	heat_level = float(d.get("heat_level", 0.0))
	last_brewed_item = d.get("last_brewed_item", {}).duplicate(true)
	active_effects = d.get("active_effects", {}).duplicate(true)
	applied_ids = []
	applied_id_set = {}
	for eid in d.get("applied_ids", []):
		_record_applied_id(str(eid))
	lww_index = d.get("lww_index", {}).duplicate(true)

static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/brewing.gd")
	var b = _script.new("node-test", "inst-test")

	if b.RECIPES.size() < 12:
		errors.append("Expected at least 12 recipes")
	if b.director_enabled != false:
		errors.append("Director must default to OFF")

	var s1 = b.start_base("spring_water")
	if not s1.get("ok", false):
		errors.append("start_base failed")
	var s2 = b.add_reagent_recipe("bloodwort_salve")
	if not s2.get("ok", false):
		errors.append("add_reagent_recipe failed")
	var s3 = b.apply_modifier("amber_resin")
	if not s3.get("ok", false):
		errors.append("apply_modifier failed")
	b.tick_cauldron(10.0)
	var col = b.collect_brew()
	if not col.get("ok", false):
		errors.append("collect_brew failed")
	var item = col.get("item", {})
	if absf(float(item.get("duration", 0.0)) - 27.0) > 0.01:
		errors.append("Duration modifier math mismatch")

	b.apply_negative_effect("p1", "mire_rot", 5.0, 12.0)
	var purge = b.apply_effect("p1", b.get_recipe("blight_purge"))
	if int(purge.get("removed_count", 0)) != 1:
		errors.append("blight_purge should remove mire_rot")

	var ev = b.export_brewing_event("brew_completed", {"item": item}, "npub1test", 1700000001)
	if int(ev.get("kind", 0)) != 30078:
		errors.append("Federation kind must be 30078")
	var b2 = _script.new("node-peer", "inst-test")
	var imp1 = b2.import_brewing_event(ev)
	if not imp1.get("applied", false):
		errors.append("Peer import should apply")
	var imp2 = b2.import_brewing_event(ev)
	if not imp2.get("duplicate", false):
		errors.append("Duplicate import must be flagged")

	var b3 = _script.new("node-load", "inst-test")
	b3.from_dict(b2.to_dict())
	if b3.last_event_id != b2.last_event_id:
		errors.append("to_dict/from_dict roundtrip mismatch")

	return errors
