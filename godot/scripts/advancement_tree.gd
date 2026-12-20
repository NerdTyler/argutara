# Argutara — Advancement Tree (Remaining Lane 5)
# Clean-room, MIT-licensed standalone module for Godot 4.8.
# Co-author credit: Tyler Berberian (design), Gord (integration & publishing).
#
# Rules enforced:
# - Zero FileAccess / user:// I/O (JSON-safe to_dict / from_dict only).
# - Zero burned money in rewards (title badges, renown XP, cosmetic emblems, items).
# - Dark fantasy original names only (no Minecraft, DokuCraft, or boss advancements).
# - Drop key = "G", Director auto-run default OFF, KBM + controller parity.
# - Federation sync-serializable (kind 30078, LWW seq > ts > node_id > id, dedup 8192).
# - Inside static func selftest(), use load() + untyped vars (no AdvancementTree.new()).
class_name AdvancementTree
extends RefCounted

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_D_TAG := "argutara-advancements"
const FED_T_TAG := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192
const DROP_KEY_ACTION := "G"
const DIRECTOR_AUTO_RUN_DEFAULT := false

const CATEGORY_ORDER := [
	"survival",
	"craft_smith",
	"realm_civic",
	"sorcery_wire",
	"exploration",
]

# State keyed by actor_npub
var _categories: Dictionary = {}
var _nodes: Dictionary = {}
var _node_order: Array = []
var _progress: Dictionary = {}
var _unlocked: Dictionary = {}
var _claimed_rewards: Dictionary = {}

# Federation replication state
var _seq: int = 0
var _last_event_id: String = ""
var _applied_ids: Dictionary = {}
var _applied_order: Array = []
var _lww_cursors: Dictionary = {}
var _node_id: String = DEFAULT_NODE_ID


func _init(node_id: String = DEFAULT_NODE_ID) -> void:
	_node_id = node_id if node_id != "" else DEFAULT_NODE_ID
	_build_default_categories()
	_build_default_nodes()


func _build_default_categories() -> void:
	_categories = {
		"survival": {
			"id": "survival",
			"title": "Survival",
			"description": "Basics of endurance in The Realm.",
			"icon": "icon_cat_survival",
			"order": 0,
		},
		"craft_smith": {
			"id": "craft_smith",
			"title": "Craft & Smith",
			"description": "Tools, kilns, Embersteel, and Voidglass shaping.",
			"icon": "icon_cat_craft_smith",
			"order": 1,
		},
		"realm_civic": {
			"id": "realm_civic",
			"title": "Realm & Civic",
			"description": "Claims, uniform tax charters, market stalls, diplomacy, and court stewardship.",
			"icon": "icon_cat_realm_civic",
			"order": 2,
		},
		"sorcery_wire": {
			"id": "sorcery_wire",
			"title": "Sorcery & Runewire",
			"description": "Runewire circuits, Sorcery foci, the Shrine of dominion, and Grave-token rites.",
			"icon": "icon_cat_sorcery_wire",
			"order": 3,
		},
		"exploration": {
			"id": "exploration",
			"title": "Exploration",
			"description": "Biomes, ruins, Emberdeep, and The Hollow.",
			"icon": "icon_cat_exploration",
			"order": 4,
		},
	}


func _build_default_nodes() -> void:
	_nodes = {}
	_node_order = []

	# --- survival (6 nodes) ---
	_register_node(
		"surv_first_light",
		"survival",
		"",
		"First Light in The Realm",
		"Step into The Realm and begin your ledger.",
		{"type": "flag", "key": "entered_realm"},
		{"title_badge": "Wayfarer", "renown_xp": 25, "emblem": "emblem_realm_dawn", "items": []}
	)
	_register_node(
		"surv_gather_timber",
		"survival",
		"surv_first_light",
		"Felled Timber",
		"Harvest timber to raise walls and stoke hearths.",
		{"type": "count", "key": "wood_harvested", "target": 8},
		{"title_badge": "Woodcutter", "renown_xp": 40, "emblem": "emblem_timber", "items": [{"id": "timber_bundle", "qty": 4}]}
	)
	_register_node(
		"surv_hearth_shelter",
		"survival",
		"surv_gather_timber",
		"Shelter Before Dusk",
		"Complete an enclosed shelter before night settles over The Realm.",
		{"type": "flag", "key": "built_shelter"},
		{"title_badge": "Hearthkeeper", "renown_xp": 60, "emblem": "emblem_hearth", "items": [{"id": "tallow_candle", "qty": 2}]}
	)
	_register_node(
		"surv_drop_share",
		"survival",
		"surv_gather_timber",
		"Gift on the Ground",
		"Drop a carried item using G to share or leave supplies for another traveler.",
		{"type": "flag", "key": "dropped_item_g"},
		{"title_badge": "Open Hand", "renown_xp": 30, "emblem": "emblem_open_hand", "items": []}
	)
	_register_node(
		"surv_torch_ward",
		"survival",
		"surv_hearth_shelter",
		"Ward Against the Dark",
		"Set six torches to keep Husk scouts away from your threshold.",
		{"type": "count", "key": "torches_placed", "target": 6},
		{"title_badge": "Lamplighter", "renown_xp": 75, "emblem": "emblem_torch_ward", "items": [{"id": "resin_torch", "qty": 4}]}
	)
	_register_node(
		"surv_first_dawn",
		"survival",
		"surv_torch_ward",
		"Dawn Survived",
		"Endure a full night cycle and recover your strength.",
		{
			"type": "all_of",
			"criteria": [
				{"type": "count", "key": "nights_survived", "target": 1},
				{"type": "count", "key": "health_restored", "target": 1},
			],
		},
		{"title_badge": "Nightwatch", "renown_xp": 120, "emblem": "emblem_first_dawn", "items": [{"id": "hearth_ration", "qty": 3}]}
	)

	# --- craft_smith (6 nodes) ---
	_register_node(
		"craft_timber_tools",
		"craft_smith",
		"",
		"Hewn Tools",
		"Shape your first timber tool on a work bench.",
		{"type": "count", "key": "wood_tools_crafted", "target": 1},
		{"title_badge": "Apprentice Wright", "renown_xp": 35, "emblem": "emblem_mallet", "items": []}
	)
	_register_node(
		"craft_quarry_stone",
		"craft_smith",
		"craft_timber_tools",
		"Stone Quarry",
		"Cut twenty-four blocks of stone from hillside or cavern.",
		{"type": "count", "key": "stone_mined", "target": 24},
		{"title_badge": "Quarrier", "renown_xp": 60, "emblem": "emblem_pick", "items": [{"id": "whetstone", "qty": 1}]}
	)
	_register_node(
		"craft_ember_kiln",
		"craft_smith",
		"craft_quarry_stone",
		"Ember Kiln",
		"Assemble a stone kiln hot enough to smelt dark ores.",
		{"type": "flag", "key": "built_forge"},
		{"title_badge": "Kiln Tender", "renown_xp": 90, "emblem": "emblem_kiln", "items": [{"id": "charcoal_sack", "qty": 2}]}
	)
	_register_node(
		"craft_embersteel_ingot",
		"craft_smith",
		"craft_ember_kiln",
		"Tempered Embersteel",
		"Forge four Embersteel ingots over kiln embers.",
		{"type": "count", "key": "embersteel_forged", "target": 4},
		{"title_badge": "Ember-Smith", "renown_xp": 150, "emblem": "emblem_embersteel", "items": [{"id": "embersteel_rivet", "qty": 4}]}
	)
	_register_node(
		"craft_embersteel_edge",
		"craft_smith",
		"craft_embersteel_ingot",
		"Embersteel Edge",
		"Craft any tool or blade forged from Embersteel.",
		{"type": "flag", "key": "crafted_embersteel_tool"},
		{"title_badge": "Master Bladewright", "renown_xp": 200, "emblem": "emblem_ember_blade", "items": [{"id": "oilskin_wrap", "qty": 1}]}
	)
	_register_node(
		"craft_voidglass_lens",
		"craft_smith",
		"craft_embersteel_ingot",
		"Voidglass Shaper",
		"Fuse three panes or lenses of Voidglass.",
		{"type": "count", "key": "voidglass_crafted", "target": 3},
		{"title_badge": "Glassbinder", "renown_xp": 220, "emblem": "emblem_voidglass", "items": [{"id": "voidglass_shard", "qty": 2}]}
	)

	# --- realm_civic (6 nodes) ---
	_register_node(
		"civic_first_claim",
		"realm_civic",
		"",
		"Marked Boundary",
		"Claim a parcel of land under your banner.",
		{"type": "flag", "key": "land_claimed"},
		{"title_badge": "Freeholder", "renown_xp": 50, "emblem": "emblem_boundary", "items": [{"id": "boundary_stake", "qty": 4}]}
	)
	_register_node(
		"civic_tax_charter",
		"realm_civic",
		"civic_first_claim",
		"Charter of Uniform Tax",
		"Declare a uniform tax rate matching your settlement's government type.",
		{"type": "flag", "key": "tax_policy_set"},
		{"title_badge": "Charter Keeper", "renown_xp": 80, "emblem": "emblem_charter", "items": []}
	)
	_register_node(
		"civic_market_stall",
		"realm_civic",
		"civic_first_claim",
		"Open Stall",
		"Set up a market stall for citizens and travelers.",
		{"type": "flag", "key": "market_stall_opened"},
		{"title_badge": "Stallholder", "renown_xp": 75, "emblem": "emblem_stall", "items": [{"id": "awning_cloth", "qty": 1}]}
	)
	_register_node(
		"civic_company_shop",
		"realm_civic",
		"civic_market_stall",
		"Merchant Ledger",
		"Complete five fair trades through stalls or company shops.",
		{"type": "count", "key": "trades_completed", "target": 5},
		{"title_badge": "Guild Factor", "renown_xp": 140, "emblem": "emblem_ledger", "items": [{"id": "wax_seal", "qty": 2}]}
	)
	_register_node(
		"civic_diplomacy_pact",
		"realm_civic",
		"civic_tax_charter",
		"Signed Accord",
		"Conclude a treaty or broker a truce with another faction.",
		{
			"type": "any_of",
			"criteria": [
				{"type": "flag", "key": "treaty_signed"},
				{"type": "flag", "key": "truce_brokered"},
			],
		},
		{"title_badge": "Envoy", "renown_xp": 160, "emblem": "emblem_envoy", "items": [{"id": "parchment_scroll", "qty": 2}]}
	)
	_register_node(
		"civic_court_steward",
		"realm_civic",
		"civic_diplomacy_pact",
		"Court Steward",
		"Resolve a bounty, dispute, or trial record at the local court.",
		{"type": "count", "key": "cases_resolved", "target": 1},
		{"title_badge": "Magistrate", "renown_xp": 190, "emblem": "emblem_scales", "items": []}
	)

	# --- sorcery_wire (5 nodes) ---
	_register_node(
		"wire_first_runewire",
		"sorcery_wire",
		"",
		"Spark in the Stone",
		"Lay six segments of Runewire to carry a signal.",
		{"type": "count", "key": "runewire_placed", "target": 6},
		{"title_badge": "Wirewright", "renown_xp": 60, "emblem": "emblem_runewire", "items": [{"id": "runewire_coil", "qty": 3}]}
	)
	_register_node(
		"wire_signal_gate",
		"sorcery_wire",
		"wire_first_runewire",
		"Bound Signal",
		"Assemble a functioning Runewire logic gate or relay.",
		{"type": "flag", "key": "runewire_gate_built"},
		{"title_badge": "Relay Keeper", "renown_xp": 100, "emblem": "emblem_signal_gate", "items": [{"id": "brass_relay", "qty": 2}]}
	)
	_register_node(
		"wire_sorcery_focus",
		"sorcery_wire",
		"wire_signal_gate",
		"Arcane Focus",
		"Channel your first Sorcery invocation.",
		{"type": "flag", "key": "sorcery_cast"},
		{"title_badge": "Initiate of Sorcery", "renown_xp": 120, "emblem": "emblem_sorcery", "items": [{"id": "ash_incense", "qty": 2}]}
	)
	_register_node(
		"wire_shrine_dominion",
		"sorcery_wire",
		"wire_sorcery_focus",
		"Shrine of Dominion",
		"Attune a Shrine of dominion to anchor local wards.",
		{"type": "flag", "key": "shrine_attuned"},
		{"title_badge": "Shrinewarden", "renown_xp": 180, "emblem": "emblem_shrine", "items": [{"id": "ward_salt", "qty": 2}]}
	)
	_register_node(
		"wire_grave_token_rite",
		"sorcery_wire",
		"wire_shrine_dominion",
		"Grave-Token Cleansing",
		"Offer a Grave-token and cleanse lingering corruption from a shrine site.",
		{
			"type": "all_of",
			"criteria": [
				{"type": "count", "key": "grave_token_offered", "target": 1},
				{"type": "count", "key": "corruption_cleansed", "target": 1},
			],
		},
		{"title_badge": "Ash Cleanser", "renown_xp": 240, "emblem": "emblem_grave_token", "items": [{"id": "grave_token", "qty": 1}]}
	)

	# --- exploration (5 nodes, zero bosses) ---
	_register_node(
		"expl_biome_wanderer",
		"exploration",
		"",
		"Paths of The Realm",
		"Set foot in three distinct biomes across the open world.",
		{"type": "count", "key": "biomes_visited", "target": 3},
		{"title_badge": "Strider", "renown_xp": 65, "emblem": "emblem_compass", "items": [{"id": "waybread", "qty": 2}]}
	)
	_register_node(
		"expl_forgotten_ruin",
		"exploration",
		"expl_biome_wanderer",
		"Broken Masonry",
		"Discover two weathered ruins left by older settlers.",
		{"type": "count", "key": "ruins_discovered", "target": 2},
		{"title_badge": "Ruin Seeker", "renown_xp": 100, "emblem": "emblem_ruin", "items": [{"id": "survey_chalk", "qty": 3}]}
	)
	_register_node(
		"expl_emberdeep_descent",
		"exploration",
		"expl_forgotten_ruin",
		"Emberdeep Descent",
		"Descend into the lower volcanic reaches of Emberdeep.",
		{"type": "flag", "key": "entered_emberdeep"},
		{"title_badge": "Ember Delver", "renown_xp": 160, "emblem": "emblem_emberdeep", "items": [{"id": "cooling_salve", "qty": 2}]}
	)
	_register_node(
		"expl_hollow_threshold",
		"exploration",
		"expl_emberdeep_descent",
		"Threshold of The Hollow",
		"Cross safely into The Hollow and return to record the passage.",
		{"type": "flag", "key": "entered_the_hollow"},
		{"title_badge": "Hollow Scout", "renown_xp": 210, "emblem": "emblem_hollow", "items": [{"id": "hollow_lantern", "qty": 1}]}
	)
	_register_node(
		"expl_night_stalkers",
		"exploration",
		"expl_hollow_threshold",
		"Weathered the Night",
		"Repel a Husk, a Bone archer, and a Hollow-walker in the field.",
		{
			"type": "all_of",
			"criteria": [
				{"type": "count", "key": "husk_repelled", "target": 1},
				{"type": "count", "key": "bone_archer_repelled", "target": 1},
				{"type": "count", "key": "hollow_walker_repelled", "target": 1},
			],
		},
		{"title_badge": "Vigil Keeper", "renown_xp": 260, "emblem": "emblem_vigil", "items": [{"id": "embersteel_badge", "qty": 1}]}
	)


func _register_node(
	id: String,
	category_id: String,
	parent_id: String,
	title: String,
	description: String,
	criterion: Dictionary,
	rewards: Dictionary
) -> void:
	var norm_rewards = {
		"title_badge": str(rewards.get("title_badge", "")),
		"renown_xp": max(0, int(rewards.get("renown_xp", 0))),
		"emblem": str(rewards.get("emblem", "")),
		"items": _clone_items(rewards.get("items", [])),
	}
	_nodes[id] = {
		"id": id,
		"category_id": category_id,
		"parent_id": parent_id,
		"title": title,
		"description": description,
		"criterion": criterion.duplicate(true),
		"rewards": norm_rewards,
	}
	_node_order.append(id)


func _clone_items(raw_items: Variant) -> Array:
	var out: Array = []
	if typeof(raw_items) != TYPE_ARRAY:
		return out
	for item in raw_items:
		if typeof(item) == TYPE_DICTIONARY:
			var item_id: String = str(item.get("id", ""))
			var qty: int = max(0, int(item.get("qty", 0)))
			if item_id != "" and qty > 0:
				out.append({"id": item_id, "qty": qty})
	return out


func _ensure_actor(actor_npub: String) -> void:
	if not _progress.has(actor_npub):
		_progress[actor_npub] = {"counts": {}, "flags": {}}
	if not _unlocked.has(actor_npub):
		_unlocked[actor_npub] = {}
	if not _claimed_rewards.has(actor_npub):
		_claimed_rewards[actor_npub] = {}


func _now_ts(ts: int) -> int:
	if ts > 0:
		return ts
	return int(Time.get_unix_time_from_system())


func get_categories() -> Array:
	var out: Array = []
	for cat_id in CATEGORY_ORDER:
		if _categories.has(cat_id):
			out.append(_categories[cat_id].duplicate(true))
	return out


func get_node(adv_id: String) -> Dictionary:
	if not _nodes.has(adv_id):
		return {}
	return _nodes[adv_id].duplicate(true)


func get_node_ids() -> Array:
	return _node_order.duplicate()


func get_actor_progress(actor_npub: String) -> Dictionary:
	_ensure_actor(actor_npub)
	return {
		"actor_npub": actor_npub,
		"counts": _progress[actor_npub]["counts"].duplicate(true),
		"flags": _progress[actor_npub]["flags"].duplicate(true),
		"unlocked": _unlocked[actor_npub].duplicate(true),
		"claimed_rewards": _claimed_rewards[actor_npub].duplicate(true),
	}


func record_count(actor_npub: String, key: String, delta: int = 1, ts: int = 0) -> Array:
	if actor_npub == "" or key == "" or delta == 0:
		return []
	_ensure_actor(actor_npub)
	var counts: Dictionary = _progress[actor_npub]["counts"]
	var current: int = int(counts.get(key, 0))
	var updated: int = max(0, current + delta)
	counts[key] = updated
	return evaluate_all(actor_npub, ts)


func set_flag(actor_npub: String, key: String, value: bool = true, ts: int = 0) -> Array:
	if actor_npub == "" or key == "":
		return []
	_ensure_actor(actor_npub)
	var flags: Dictionary = _progress[actor_npub]["flags"]
	flags[key] = value
	return evaluate_all(actor_npub, ts)


func is_unlocked(actor_npub: String, adv_id: String) -> bool:
	if not _unlocked.has(actor_npub):
		return false
	return _unlocked[actor_npub].has(adv_id)


func is_reward_claimed(actor_npub: String, adv_id: String) -> bool:
	if not _claimed_rewards.has(actor_npub):
		return false
	return bool(_claimed_rewards[actor_npub].get(adv_id, false))


func evaluate_criterion(actor_npub: String, criterion: Dictionary) -> Dictionary:
	_ensure_actor(actor_npub)
	var counts: Dictionary = _progress[actor_npub]["counts"]
	var flags: Dictionary = _progress[actor_npub]["flags"]
	var ctype: String = str(criterion.get("type", ""))

	if ctype == "count":
		var key: String = str(criterion.get("key", ""))
		var target: int = max(1, int(criterion.get("target", 1)))
		var val: int = int(counts.get(key, 0))
		var ratio: float = clampf(float(val) / float(target), 0.0, 1.0)
		return {
			"met": val >= target,
			"progress": min(val, target),
			"target": target,
			"ratio": ratio,
			"type": "count",
			"key": key,
		}

	if ctype == "flag":
		var fkey: String = str(criterion.get("key", ""))
		var set_val: bool = bool(flags.get(fkey, false))
		return {
			"met": set_val,
			"progress": 1 if set_val else 0,
			"target": 1,
			"ratio": 1.0 if set_val else 0.0,
			"type": "flag",
			"key": fkey,
		}

	if ctype == "all_of":
		var sub_list: Array = criterion.get("criteria", [])
		if sub_list.is_empty():
			return {"met": false, "progress": 0, "target": 0, "ratio": 0.0, "type": "all_of", "details": []}
		var met_count: int = 0
		var details: Array = []
		for sub in sub_list:
			if typeof(sub) == TYPE_DICTIONARY:
				var res: Dictionary = evaluate_criterion(actor_npub, sub)
				details.append(res)
				if bool(res.get("met", false)):
					met_count += 1
		var total: int = details.size()
		return {
			"met": total > 0 and met_count == total,
			"progress": met_count,
			"target": total,
			"ratio": float(met_count) / float(max(1, total)),
			"type": "all_of",
			"details": details,
		}

	if ctype == "any_of":
		var any_list: Array = criterion.get("criteria", [])
		if any_list.is_empty():
			return {"met": false, "progress": 0, "target": 1, "ratio": 0.0, "type": "any_of", "details": []}
		var any_met: bool = false
		var any_details: Array = []
		for sub in any_list:
			if typeof(sub) == TYPE_DICTIONARY:
				var res: Dictionary = evaluate_criterion(actor_npub, sub)
				any_details.append(res)
				if bool(res.get("met", false)):
					any_met = true
		return {
			"met": any_met,
			"progress": 1 if any_met else 0,
			"target": 1,
			"ratio": 1.0 if any_met else 0.0,
			"type": "any_of",
			"details": any_details,
		}

	return {"met": false, "progress": 0, "target": 1, "ratio": 0.0, "type": ctype, "error": "unknown_criterion_type"}


func evaluate_advancement(actor_npub: String, adv_id: String) -> Dictionary:
	if not _nodes.has(adv_id):
		return {"met": false, "progress": 0, "target": 1, "ratio": 0.0, "error": "unknown_advancement"}
	var node: Dictionary = _nodes[adv_id]
	var eval_res: Dictionary = evaluate_criterion(actor_npub, node["criterion"])
	var parent_id: String = str(node.get("parent_id", ""))
	var parent_unlocked: bool = parent_id == "" or is_unlocked(actor_npub, parent_id)
	eval_res["parent_unlocked"] = parent_unlocked
	eval_res["already_unlocked"] = is_unlocked(actor_npub, adv_id)
	return eval_res


func evaluate_all(actor_npub: String, ts: int = 0) -> Array:
	_ensure_actor(actor_npub)
	var unlocked_now: Array = []
	var resolved_ts: int = _now_ts(ts)
	var changed: bool = true
	while changed:
		changed = false
		for adv_id in _node_order:
			if is_unlocked(actor_npub, adv_id):
				continue
			var node: Dictionary = _nodes[adv_id]
			var parent_id: String = str(node.get("parent_id", ""))
			if parent_id != "" and not is_unlocked(actor_npub, parent_id):
				continue
			var res: Dictionary = evaluate_criterion(actor_npub, node["criterion"])
			if bool(res.get("met", false)):
				_unlocked[actor_npub][adv_id] = {
					"unlocked_at": resolved_ts,
					"node_id": _node_id,
				}
				unlocked_now.append(adv_id)
				changed = true
	return unlocked_now


func claim_rewards(actor_npub: String, adv_id: String) -> Dictionary:
	if actor_npub == "" or not _nodes.has(adv_id):
		return {"ok": false, "claimed": false, "already_claimed": false, "rewards": {}, "error": "invalid_actor_or_advancement"}
	_ensure_actor(actor_npub)
	if not is_unlocked(actor_npub, adv_id):
		return {"ok": false, "claimed": false, "already_claimed": false, "rewards": {}, "error": "advancement_locked"}
	if is_reward_claimed(actor_npub, adv_id):
		return {"ok": true, "claimed": false, "already_claimed": true, "rewards": {}, "error": ""}
	_claimed_rewards[actor_npub][adv_id] = true
	var rewards: Dictionary = _nodes[adv_id]["rewards"].duplicate(true)
	return {
		"ok": true,
		"claimed": true,
		"already_claimed": false,
		"rewards": rewards,
		"error": "",
	}


func _compute_event_id(payload_str: String) -> String:
	return payload_str.sha256_text()


func _record_applied_id(event_id: String) -> void:
	if _applied_ids.has(event_id):
		return
	_applied_ids[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = str(_applied_order.pop_front())
		_applied_ids.erase(oldest)


func _compare_lww(a_seq: int, a_ts: int, a_node: String, a_id: String, b: Dictionary) -> int:
	var b_seq: int = int(b.get("seq", -1))
	if a_seq != b_seq:
		return 1 if a_seq > b_seq else -1
	var b_ts: int = int(b.get("ts", -1))
	if a_ts != b_ts:
		return 1 if a_ts > b_ts else -1
	var b_node: String = str(b.get("node_id", ""))
	if a_node != b_node:
		return 1 if a_node > b_node else -1
	var b_id: String = str(b.get("id", ""))
	if a_id != b_id:
		return 1 if a_id > b_id else -1
	return 0


func export_advancement_event(
	actor_npub: String,
	adv_id: String,
	node_id: String = "",
	instance: String = "default",
	ts: int = 0,
	event_type: String = "advancement_unlock"
) -> Dictionary:
	if actor_npub == "" or not _nodes.has(adv_id):
		return {"ok": false, "error": "invalid_actor_or_advancement"}
	_ensure_actor(actor_npub)
	var resolved_node: String = node_id if node_id != "" else _node_id
	var event_ts: int = _now_ts(ts)
	_seq += 1
	var idempotency_key: String = "%s:%s:%s:%d" % [actor_npub, adv_id, event_type, _seq]
	var unlocked_entry: Dictionary = _unlocked[actor_npub].get(adv_id, {})
	var unlock_ts: int = int(unlocked_entry.get("unlocked_at", event_ts))
	var claimed_flag: bool = is_reward_claimed(actor_npub, adv_id)
	var node: Dictionary = _nodes[adv_id]

	var content_dict = {
		"seq": _seq,
		"instance": instance,
		"ts": event_ts,
		"type": event_type,
		"prev": _last_event_id,
		"data": {
			"advancement_id": adv_id,
			"category_id": str(node.get("category_id", "")),
			"unlocked": is_unlocked(actor_npub, adv_id),
			"unlocked_at": unlock_ts,
			"reward_claimed": claimed_flag,
			"node_id": resolved_node,
			"actor_npub": actor_npub,
			"idempotency_key": idempotency_key,
		},
	}
	var content_json: String = JSON.stringify(content_dict)
	var id_basis: String = "%d|%s|%d|%s" % [FED_KIND, actor_npub, event_ts, content_json]
	var event_id: String = _compute_event_id(id_basis)
	_last_event_id = event_id
	_record_applied_id(event_id)
	var lww_key: String = "%s:%s" % [actor_npub, adv_id]
	_lww_cursors[lww_key] = {"seq": _seq, "ts": event_ts, "node_id": resolved_node, "id": event_id}

	return {
		"kind": FED_KIND,
		"pubkey": actor_npub,
		"created_at": event_ts,
		"tags": [
			["d", FED_D_TAG],
			["t", FED_T_TAG],
			["node", resolved_node],
			["idempotency-key", idempotency_key],
			["actor-npub", actor_npub],
		],
		"content": content_json,
		"id": event_id,
		"sig": "",
	}


func _extract_tag(tags: Array, key: String) -> String:
	for entry in tags:
		if typeof(entry) == TYPE_ARRAY and entry.size() >= 2 and str(entry[0]) == key:
			return str(entry[1])
	return ""


func import_advancement_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "applied": false, "reason": "wrong_kind"}

	var raw_tags: Variant = event.get("tags", [])
	if typeof(raw_tags) != TYPE_ARRAY:
		return {"ok": false, "applied": false, "reason": "missing_tags"}
	var tags: Array = raw_tags
	if _extract_tag(tags, "d") != FED_D_TAG:
		return {"ok": false, "applied": false, "reason": "wrong_d_tag"}
	if _extract_tag(tags, "t") != FED_T_TAG:
		return {"ok": false, "applied": false, "reason": "wrong_t_tag"}
	var tag_node: String = _extract_tag(tags, "node")
	if tag_node == "":
		return {"ok": false, "applied": false, "reason": "missing_node_tag"}

	var raw_content: Variant = event.get("content", "")
	var parsed: Variant = null
	if typeof(raw_content) == TYPE_STRING:
		parsed = JSON.parse_string(raw_content)
	elif typeof(raw_content) == TYPE_DICTIONARY:
		parsed = raw_content
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "applied": false, "reason": "invalid_content_json"}

	var content: Dictionary = parsed
	var data: Variant = content.get("data", {})
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "applied": false, "reason": "invalid_content_data"}

	var adv_id: String = str(data.get("advancement_id", ""))
	if not _nodes.has(adv_id):
		return {"ok": false, "applied": false, "reason": "unknown_advancement"}

	var actor_npub: String = str(data.get("actor_npub", _extract_tag(tags, "actor-npub")))
	if actor_npub == "":
		actor_npub = str(event.get("pubkey", ""))
	if actor_npub == "":
		return {"ok": false, "applied": false, "reason": "missing_actor_npub"}

	var event_id: String = str(event.get("id", ""))
	if event_id == "":
		event_id = _compute_event_id(JSON.stringify(content))
	if _applied_ids.has(event_id):
		return {"ok": true, "applied": false, "reason": "duplicate_event_id"}

	var ev_seq: int = int(content.get("seq", 0))
	var ev_ts: int = int(content.get("ts", int(event.get("created_at", 0))))
	var ev_node: String = str(data.get("node_id", tag_node))
	var lww_key: String = "%s:%s" % [actor_npub, adv_id]

	var prev_cursor: Variant = _lww_cursors.get(lww_key, null)
	var is_newer: bool = true
	if typeof(prev_cursor) == TYPE_DICTIONARY:
		if _compare_lww(ev_seq, ev_ts, ev_node, event_id, prev_cursor) <= 0:
			is_newer = false

	_ensure_actor(actor_npub)
	var mut_applied: bool = false

	# Monotonic union semantics: unlocks and reward claims never regress.
	var ev_unlocked: bool = bool(data.get("unlocked", false))
	var ev_type: String = str(content.get("type", "advancement_unlock"))
	if ev_unlocked or ev_type == "advancement_unlock":
		if not _unlocked[actor_npub].has(adv_id):
			_unlocked[actor_npub][adv_id] = {
				"unlocked_at": int(data.get("unlocked_at", ev_ts)),
				"node_id": ev_node,
			}
			mut_applied = true
		elif is_newer:
			var existing_ts: int = int(_unlocked[actor_npub][adv_id].get("unlocked_at", ev_ts))
			var incoming_ts: int = int(data.get("unlocked_at", ev_ts))
			_unlocked[actor_npub][adv_id]["unlocked_at"] = min(existing_ts, incoming_ts)

	var ev_claimed: bool = bool(data.get("reward_claimed", false))
	if ev_claimed or ev_type == "advancement_claim":
		if not bool(_claimed_rewards[actor_npub].get(adv_id, false)):
			_claimed_rewards[actor_npub][adv_id] = true
			mut_applied = true

	if is_newer:
		_lww_cursors[lww_key] = {"seq": ev_seq, "ts": ev_ts, "node_id": ev_node, "id": event_id}
	if ev_seq > _seq:
		_seq = ev_seq
	_last_event_id = event_id
	_record_applied_id(event_id)

	return {
		"ok": true,
		"applied": mut_applied or is_newer,
		"reason": "merged_union" if mut_applied else ("lww_cursor_updated" if is_newer else "monotonic_preserved"),
		"advancement_id": adv_id,
		"actor_npub": actor_npub,
	}


func validate_tree() -> Dictionary:
	var errors: Array = []
	var seen_ids: Dictionary = {}

	for adv_id in _node_order:
		if seen_ids.has(adv_id):
			errors.append("duplicate_node_id:%s" % adv_id)
		seen_ids[adv_id] = true
		if not _nodes.has(adv_id):
			errors.append("missing_node_entry:%s" % adv_id)
			continue
		var node: Dictionary = _nodes[adv_id]
		var cat_id: String = str(node.get("category_id", ""))
		if not _categories.has(cat_id):
			errors.append("unknown_category:%s->%s" % [adv_id, cat_id])
		var parent_id: String = str(node.get("parent_id", ""))
		if parent_id == adv_id:
			errors.append("self_cycle:%s" % adv_id)
		elif parent_id != "" and not _nodes.has(parent_id):
			errors.append("missing_parent:%s->%s" % [adv_id, parent_id])
		_validate_criterion(adv_id, node.get("criterion", {}), errors)

	# 3-color DFS cycle detection (0=unvisited, 1=visiting, 2=visited)
	var color: Dictionary = {}
	for adv_id in _node_order:
		color[adv_id] = 0
	for adv_id in _node_order:
		if int(color.get(adv_id, 0)) == 0:
			_dfs_cycle(adv_id, color, errors)

	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"node_count": _node_order.size(),
		"category_count": _categories.size(),
	}


func _validate_criterion(adv_id: String, crit: Variant, errors: Array) -> void:
	if typeof(crit) != TYPE_DICTIONARY:
		errors.append("invalid_criterion_type:%s" % adv_id)
		return
	var ctype: String = str(crit.get("type", ""))
	if ctype == "count":
		if str(crit.get("key", "")) == "" or int(crit.get("target", 0)) <= 0:
			errors.append("invalid_count_criterion:%s" % adv_id)
	elif ctype == "flag":
		if str(crit.get("key", "")) == "":
			errors.append("invalid_flag_criterion:%s" % adv_id)
	elif ctype == "all_of" or ctype == "any_of":
		var subs: Variant = crit.get("criteria", [])
		if typeof(subs) != TYPE_ARRAY or subs.is_empty():
			errors.append("empty_composite_criterion:%s" % adv_id)
			return
		for sub in subs:
			_validate_criterion(adv_id, sub, errors)
	else:
		errors.append("unknown_criterion_type:%s:%s" % [adv_id, ctype])


func _dfs_cycle(adv_id: String, color: Dictionary, errors: Array) -> void:
	color[adv_id] = 1
	var parent_id: String = str(_nodes[adv_id].get("parent_id", ""))
	if parent_id != "" and _nodes.has(parent_id):
		var pcolor: int = int(color.get(parent_id, 0))
		if pcolor == 1:
			errors.append("cycle_detected:%s->%s" % [adv_id, parent_id])
		elif pcolor == 0:
			_dfs_cycle(parent_id, color, errors)
	color[adv_id] = 2


func build_tree_ui_snapshot(
	actor_npub: String,
	category_id: String = "",
	selected_id: String = "",
	input_mode: String = "kbm"
) -> Dictionary:
	_ensure_actor(actor_npub)
	var active_cat: String = category_id if _categories.has(category_id) else "survival"
	var tabs: Array = []
	var total_unlocked: int = 0
	var total_claimed: int = 0

	for cat_id in CATEGORY_ORDER:
		var cat_unlocked: int = 0
		var cat_total: int = 0
		for adv_id in _node_order:
			var n: Dictionary = _nodes[adv_id]
			if str(n.get("category_id", "")) == cat_id:
				cat_total += 1
				if is_unlocked(actor_npub, adv_id):
					cat_unlocked += 1
					total_unlocked += 1
				if is_reward_claimed(actor_npub, adv_id):
					total_claimed += 1
		var cat_meta: Dictionary = _categories[cat_id]
		tabs.append({
			"id": cat_id,
			"title": str(cat_meta.get("title", cat_id)),
			"icon": str(cat_meta.get("icon", "")),
			"unlocked": cat_unlocked,
			"total": cat_total,
			"active": cat_id == active_cat,
		})

	var visible_nodes: Array = []
	for adv_id in _node_order:
		var node: Dictionary = _nodes[adv_id]
		if str(node.get("category_id", "")) != active_cat:
			continue
		var eval_res: Dictionary = evaluate_advancement(actor_npub, adv_id)
		var unlocked_flag: bool = is_unlocked(actor_npub, adv_id)
		var claimed_flag: bool = is_reward_claimed(actor_npub, adv_id)
		var status: String = "locked"
		if unlocked_flag and claimed_flag:
			status = "claimed"
		elif unlocked_flag:
			status = "unlocked"
		elif bool(eval_res.get("parent_unlocked", false)):
			status = "available"
		visible_nodes.append({
			"id": adv_id,
			"parent_id": str(node.get("parent_id", "")),
			"title": str(node.get("title", "")),
			"description": str(node.get("description", "")),
			"status": status,
			"progress": int(eval_res.get("progress", 0)),
			"target": int(eval_res.get("target", 1)),
			"ratio": float(eval_res.get("ratio", 0.0)),
			"selected": adv_id == selected_id,
			"rewards": node["rewards"].duplicate(true),
		})

	var is_pad: bool = input_mode == "controller"
	return {
		"schema_version": SCHEMA_VERSION,
		"actor_npub": actor_npub,
		"active_category": active_cat,
		"input_mode": "controller" if is_pad else "kbm",
		"drop_key": DROP_KEY_ACTION,
		"director_auto_run": DIRECTOR_AUTO_RUN_DEFAULT,
		"controls": {
			"prev_tab": "LB" if is_pad else "Q",
			"next_tab": "RB" if is_pad else "E",
			"move_focus": "D-Pad / Left Stick" if is_pad else "Arrow Keys / WASD",
			"claim_reward": "A" if is_pad else "Enter",
			"close": "B" if is_pad else "Esc",
			"drop_item": DROP_KEY_ACTION,
		},
		"summary": {
			"unlocked": total_unlocked,
			"claimed": total_claimed,
			"total": _node_order.size(),
		},
		"tabs": tabs,
		"nodes": visible_nodes,
	}


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"node_id": _node_id,
		"seq": _seq,
		"last_event_id": _last_event_id,
		"progress": _progress.duplicate(true),
		"unlocked": _unlocked.duplicate(true),
		"claimed_rewards": _claimed_rewards.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"lww_cursors": _lww_cursors.duplicate(true),
	}


func from_dict(data: Dictionary) -> Dictionary:
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "error": "invalid_dict"}
	if int(data.get("schema_version", 0)) != SCHEMA_VERSION:
		return {"ok": false, "error": "schema_version_mismatch"}
	_node_id = str(data.get("node_id", DEFAULT_NODE_ID))
	_seq = int(data.get("seq", 0))
	_last_event_id = str(data.get("last_event_id", ""))

	var p: Variant = data.get("progress", {})
	_progress = p.duplicate(true) if typeof(p) == TYPE_DICTIONARY else {}

	var u: Variant = data.get("unlocked", {})
	_unlocked = u.duplicate(true) if typeof(u) == TYPE_DICTIONARY else {}

	var c: Variant = data.get("claimed_rewards", {})
	_claimed_rewards = c.duplicate(true) if typeof(c) == TYPE_DICTIONARY else {}

	var lww: Variant = data.get("lww_cursors", {})
	_lww_cursors = lww.duplicate(true) if typeof(lww) == TYPE_DICTIONARY else {}

	_applied_ids = {}
	_applied_order = []
	var order: Variant = data.get("applied_order", [])
	if typeof(order) == TYPE_ARRAY:
		for raw_id in order:
			_record_applied_id(str(raw_id))

	return {"ok": true, "error": ""}


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/advancement_tree.gd")
	if _script == null:
		errors.append("failed_to_load_script")
		return errors

	var tree = _script.new("argutara")
	var val_res = tree.validate_tree()
	if not bool(val_res.get("ok", false)):
		errors.append("validate_tree_failed:%s" % str(val_res.get("errors", [])))
	if int(val_res.get("category_count", 0)) != 5:
		errors.append("expected_5_categories")
	var ncount = int(val_res.get("node_count", 0))
	if ncount < 25 or ncount > 30:
		errors.append("node_count_out_of_range:%d" % ncount)

	var actor = "npub1selftest0000000000000000000000000000000000000000000000000"
	var u1 = tree.set_flag(actor, "entered_realm", true, 1000)
	if not u1.has("surv_first_light"):
		errors.append("flag_unlock_failed:surv_first_light")

	var u2 = tree.record_count(actor, "wood_harvested", 8, 1001)
	if not u2.has("surv_gather_timber"):
		errors.append("count_unlock_failed:surv_gather_timber")

	var claim1 = tree.claim_rewards(actor, "surv_gather_timber")
	if not bool(claim1.get("ok", false)) or not bool(claim1.get("claimed", false)):
		errors.append("first_reward_claim_failed")
	var claim2 = tree.claim_rewards(actor, "surv_gather_timber")
	if not bool(claim2.get("ok", false)) or not bool(claim2.get("already_claimed", false)) or bool(claim2.get("claimed", true)):
		errors.append("idempotent_reward_claim_failed")

	tree.set_flag(actor, "land_claimed", true, 1002)
	tree.set_flag(actor, "tax_policy_set", true, 1003)
	var u_any = tree.set_flag(actor, "treaty_signed", true, 1004)
	if not u_any.has("civic_diplomacy_pact"):
		errors.append("any_of_unlock_failed")

	tree.set_flag(actor, "built_shelter", true, 1005)
	tree.record_count(actor, "torches_placed", 6, 1006)
	tree.record_count(actor, "nights_survived", 1, 1007)
	var u_all = tree.record_count(actor, "health_restored", 1, 1008)
	if not u_all.has("surv_first_dawn"):
		errors.append("all_of_unlock_failed")

	var ev = tree.export_advancement_event(actor, "surv_gather_timber", "argutara", "inst-a", 1010)
	if int(ev.get("kind", 0)) != 30078:
		errors.append("export_wrong_kind")

	var peer = _script.new("vanilla")
	var imp1 = peer.import_advancement_event(ev)
	if not bool(imp1.get("ok", false)) or not peer.is_unlocked(actor, "surv_gather_timber"):
		errors.append("import_unlock_failed")
	if not peer.is_reward_claimed(actor, "surv_gather_timber"):
		errors.append("import_claim_union_failed")
	var imp_dup = peer.import_advancement_event(ev)
	if str(imp_dup.get("reason", "")) != "duplicate_event_id":
		errors.append("dedup_failed")

	var snap_pad = tree.build_tree_ui_snapshot(actor, "survival", "surv_gather_timber", "controller")
	var snap_kbm = tree.build_tree_ui_snapshot(actor, "survival", "surv_gather_timber", "kbm")
	if str(snap_pad.get("drop_key", "")) != "G" or str(snap_kbm.get("drop_key", "")) != "G":
		errors.append("drop_key_mismatch")

	var serialized = tree.to_dict()
	var json_str = JSON.stringify(serialized)
	var reparsed = JSON.parse_string(json_str)
	var restored = _script.new("argutara")
	var from_res = restored.from_dict(reparsed)
	if not bool(from_res.get("ok", false)) or not restored.is_unlocked(actor, "surv_first_dawn"):
		errors.append("roundtrip_restore_failed")

	return errors
