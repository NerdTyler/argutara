class_name DataPackExamples
extends RefCounted
## Sample MIT-licensed data packs and manifest validator for Argutara (Round 7, Lane 8).
##
## Embeds four complete, valid JSON-safe data packs demonstrating the public
## modding API with zero disk I/O required for selftest():
##   1. sample:ashland_flora        (biome plants, reagents, drops)
##   2. sample:embersteel_smithing  (smelting/crafting recipes & tool stats)
##   3. sample:frontier_ruin_loot   (structure template metadata & weighted loot, has_boss: false)
##   4. sample:hearth_festival_pack (seasonal festival, NPC dialogue barks, ambience cue override)
##
## Includes a strict manifest validator, a loader/merger simulator with conflict
## reporting, and Federation sync-serializable events (kind 30078, LWW).

const DOMAIN := "argutara-data-pack-examples"
const FED_TAG := "argutus-fed"
const FED_KIND := 30078
const SCHEMA_VERSION := 1
const SUPPORTED_API_VERSION := "0.23"
const REQUIRED_LICENSE := "MIT"

const MAX_PACKS_LOADED := 128
const MAX_ENTRIES_PER_CATEGORY := 512
const MAX_APPLIED_IDS := 8192

const REQUIRED_MANIFEST_KEYS := [
	"id",
	"name",
	"version",
	"license",
	"api_version",
	"author",
	"has_boss",
	"content",
]

const VALID_CONTENT_CATEGORIES := [
	"plants",
	"reagents",
	"drops",
	"smelting_recipes",
	"crafting_recipes",
	"tools",
	"structures",
	"loot_tables",
	"events",
	"dialogue_barks",
	"ambience_cues",
]

var node_id: String = "local-node"
var instance_id: String = "inst-default"
var actor_npub: String = ""
var director_enabled: bool = false

var _seq: int = 0
var _last_event_id: String = ""
var _loaded_packs: Dictionary = {}
var _load_order: Array = []
var _merged_registry: Dictionary = {}
var _conflicts: Array = []

var _applied_ids: Dictionary = {}
var _applied_order: Array = []
var _last_lww_by_pack: Dictionary = {}


func _init(p_node_id: String = "local-node", p_instance_id: String = "inst-default", p_actor_npub: String = "") -> void:
	node_id = p_node_id if not p_node_id.is_empty() else "local-node"
	instance_id = p_instance_id if not p_instance_id.is_empty() else "inst-default"
	actor_npub = p_actor_npub
	director_enabled = false


# ---------------------------------------------------------------------------
# Built-in Sample MIT Data Packs (Pure JSON-Safe Dicts, Zero Disk I/O)
# ---------------------------------------------------------------------------

static func sample_ashland_flora() -> Dictionary:
	return {
		"id": "sample:ashland_flora",
		"name": "Ashland Flora",
		"version": "1.0.0",
		"license": "MIT",
		"api_version": SUPPORTED_API_VERSION,
		"author": "Argutara Sample Authors",
		"description": "Custom dark-fantasy plants, alchemical reagents, and harvest drops for the Ashland biome.",
		"has_boss": false,
		"content": {
			"plants": {
				"sample:cinder_briar": {
					"biome": "ashland_wastes",
					"soil": "ash_slate",
					"growth_stages": 4,
					"light_level": 2,
					"drop_table": "sample:drop_cinder_briar",
				},
				"sample:pale_asphodel": {
					"biome": "ashland_barrows",
					"soil": "hearth_clay",
					"growth_stages": 3,
					"light_level": 0,
					"drop_table": "sample:drop_pale_asphodel",
				},
			},
			"reagents": {
				"sample:soot_petal": {
					"rarity": "common",
					"stack_max": 32,
					"alchemy_tags": ["char", "ward"],
				},
				"sample:asphodel_dew": {
					"rarity": "uncommon",
					"stack_max": 16,
					"alchemy_tags": ["calm", "mender"],
				},
			},
			"drops": {
				"sample:drop_cinder_briar": {
					"entries": [
						{"item": "sample:soot_petal", "min": 1, "max": 3, "weight": 80},
						{"item": "sample:asphodel_dew", "min": 1, "max": 1, "weight": 20},
					],
				},
				"sample:drop_pale_asphodel": {
					"entries": [
						{"item": "sample:asphodel_dew", "min": 1, "max": 2, "weight": 100},
					],
				},
			},
		},
	}


static func sample_embersteel_smithing() -> Dictionary:
	return {
		"id": "sample:embersteel_smithing",
		"name": "Embersteel Smithing",
		"version": "1.0.0",
		"license": "MIT",
		"api_version": SUPPORTED_API_VERSION,
		"author": "Argutara Sample Authors",
		"description": "Custom smelting recipes, forge crafting patterns, and balanced embersteel tool stats.",
		"has_boss": false,
		"content": {
			"smelting_recipes": {
				"sample:smelt_embersteel_ingot": {
					"input": "iron_wrought",
					"catalyst": "cinder_dust",
					"output": "sample:embersteel_ingot",
					"output_count": 1,
					"fuel_ticks": 240,
					"station": "hearth_furnace",
				},
			},
			"crafting_recipes": {
				"sample:craft_embersteel_pick": {
					"ingredients": [
						{"item": "sample:embersteel_ingot", "count": 3},
						{"item": "thorn_oak_handle", "count": 2},
					],
					"output": "sample:embersteel_pick",
					"output_count": 1,
					"station": "anvil_stone",
				},
				"sample:craft_embersteel_cleaver": {
					"ingredients": [
						{"item": "sample:embersteel_ingot", "count": 2},
						{"item": "thorn_oak_handle", "count": 1},
					],
					"output": "sample:embersteel_cleaver",
					"output_count": 1,
					"station": "anvil_stone",
				},
			},
			"tools": {
				"sample:embersteel_pick": {
					"slot": "main_hand",
					"durability": 420,
					"harvest_speed": 1.45,
					"tier": 3,
					"damage": 4,
				},
				"sample:embersteel_cleaver": {
					"slot": "main_hand",
					"durability": 360,
					"harvest_speed": 1.1,
					"tier": 3,
					"damage": 7,
				},
			},
		},
	}


static func sample_frontier_ruin_loot() -> Dictionary:
	return {
		"id": "sample:frontier_ruin_loot",
		"name": "Frontier Ruin Loot",
		"version": "1.0.0",
		"license": "MIT",
		"api_version": SUPPORTED_API_VERSION,
		"author": "Argutara Sample Authors",
		"description": "Structure template metadata and weighted ruin chest loot table. Strictly boss-free.",
		"has_boss": false,
		"content": {
			"structures": {
				"sample:watchtower_hollow": {
					"size": {"x": 9, "y": 14, "z": 9},
					"biomes": ["frontier_moor", "ashland_wastes"],
					"min_spacing_chunks": 12,
					"has_boss": false,
					"loot_table": "sample:loot_watchtower_chest",
					"materials": ["ash_slate", "void_marble", "thorn_oak"],
				},
			},
			"loot_tables": {
				"sample:loot_watchtower_chest": {
					"rolls_min": 2,
					"rolls_max": 4,
					"has_boss_drop": false,
					"entries": [
						{"item": "sample:embersteel_ingot", "min": 1, "max": 2, "weight": 25},
						{"item": "sample:soot_petal", "min": 2, "max": 5, "weight": 40},
						{"item": "hearth_coin", "min": 4, "max": 12, "weight": 55},
						{"item": "pale_limestone_chisel", "min": 1, "max": 1, "weight": 15},
					],
				},
			},
		},
	}


static func sample_hearth_festival_pack() -> Dictionary:
	return {
		"id": "sample:hearth_festival_pack",
		"name": "Hearth Festival Pack",
		"version": "1.0.0",
		"license": "MIT",
		"api_version": SUPPORTED_API_VERSION,
		"author": "Argutara Sample Authors",
		"description": "Seasonal hearth-lighting festival event, NPC dialogue barks, and ambience cue overrides.",
		"has_boss": false,
		"content": {
			"events": {
				"sample:lantern_vigil": {
					"season": "autumn",
					"duration_days": 3,
					"settlement_radius": 48,
					"director_required": false,
					"has_boss": false,
					"activities": ["light_brazier", "share_broth", "bell_chime"],
				},
			},
			"dialogue_barks": {
				"sample:bark_lantern_keeper": {
					"speaker_role": "lamplighter",
					"lines": [
						"Keep the wick dry; the wind off the ridge bites cold.",
						"Three lanterns lit before dusk buys a quiet watch.",
						"Warm broth waits by the south gate once the bell rings.",
					],
				},
			},
			"ambience_cues": {
				"sample:cue_hearth_vigil": {
					"biome_override": "settlement_square",
					"time_of_day": "dusk",
					"loop_tag": "hearth_chimes_soft",
					"volume_db": -6.0,
					"fade_ms": 1200,
				},
			},
		},
	}


static func get_all_sample_packs() -> Array:
	return [
		sample_ashland_flora(),
		sample_embersteel_smithing(),
		sample_frontier_ruin_loot(),
		sample_hearth_festival_pack(),
	]


# ---------------------------------------------------------------------------
# Built-In Pack Manifest Validator
# ---------------------------------------------------------------------------

static func _is_semver(ver: String) -> bool:
	var parts = ver.split(".")
	if parts.size() != 3:
		return false
	for p in parts:
		if p.is_empty() or not p.is_valid_int():
			return false
		if int(p) < 0:
			return false
	return true


static func _is_namespaced_id(id_str: String) -> bool:
	var parts = id_str.split(":")
	if parts.size() != 2:
		return false
	return not parts[0].is_empty() and not parts[1].is_empty()


static func validate_pack(pack: Dictionary) -> Dictionary:
	var errors: Array = []

	for key in REQUIRED_MANIFEST_KEYS:
		if not pack.has(key):
			errors.append("missing_key:" + key)

	var pack_id = str(pack.get("id", ""))
	if not _is_namespaced_id(pack_id):
		errors.append("invalid_id_format")

	var ver = str(pack.get("version", ""))
	if not _is_semver(ver):
		errors.append("invalid_version_semver")

	var lic = str(pack.get("license", ""))
	if lic != REQUIRED_LICENSE:
		errors.append("license_must_be_MIT")

	var api_ver = str(pack.get("api_version", ""))
	if api_ver != SUPPORTED_API_VERSION:
		errors.append("unsupported_api_version")

	if bool(pack.get("has_boss", false)):
		errors.append("boss_content_forbidden")

	var content = pack.get("content", null)
	if not (content is Dictionary):
		errors.append("content_must_be_dict")
	else:
		for cat in content.keys():
			if not (str(cat) in VALID_CONTENT_CATEGORIES):
				errors.append("unknown_category:" + str(cat))
				continue
			var bucket = content[cat]
			if not (bucket is Dictionary):
				errors.append("category_not_dict:" + str(cat))
				continue
			if bucket.size() > MAX_ENTRIES_PER_CATEGORY:
				errors.append("category_cap_exceeded:" + str(cat))
			for entry_id in bucket.keys():
				var entry = bucket[entry_id]
				if entry is Dictionary:
					if bool(entry.get("has_boss", false)) or bool(entry.get("has_boss_drop", false)):
						errors.append("boss_entry_forbidden:" + str(entry_id))
				if cat == "loot_tables" and entry is Dictionary:
					var entries = entry.get("entries", [])
					var total_weight = 0
					for le in entries:
						if le is Dictionary:
							var w = int(le.get("weight", 0))
							if w <= 0:
								errors.append("invalid_loot_weight:" + str(entry_id))
							total_weight += w
					if entries.is_empty() or total_weight <= 0:
						errors.append("empty_loot_table:" + str(entry_id))

	return {
		"ok": errors.is_empty(),
		"id": pack_id,
		"errors": errors,
	}


# ---------------------------------------------------------------------------
# Loader / Merger Simulation with Conflict Reporting
# ---------------------------------------------------------------------------

func load_pack(pack: Dictionary) -> Dictionary:
	var v = validate_pack(pack)
	if not v["ok"]:
		return {"ok": false, "id": v["id"], "errors": v["errors"]}
	var pack_id = str(pack["id"])
	if not _loaded_packs.has(pack_id) and _loaded_packs.size() >= MAX_PACKS_LOADED:
		return {"ok": false, "id": pack_id, "errors": ["max_packs_loaded"]}

	_loaded_packs[pack_id] = pack.duplicate(true)
	if not (pack_id in _load_order):
		_load_order.append(pack_id)
	return {"ok": true, "id": pack_id, "version": str(pack["version"])}


func merge_packs(packs: Array = []) -> Dictionary:
	var loaded_now = 0
	var rejected: Array = []

	for p in packs:
		if p is Dictionary:
			var r = load_pack(p)
			if r["ok"]:
				loaded_now += 1
			else:
				rejected.append(r)

	_merged_registry = {}
	_conflicts = []

	for pid in _load_order:
		var pack: Dictionary = _loaded_packs[pid]
		var content: Dictionary = pack.get("content", {})
		for cat in content.keys():
			if not _merged_registry.has(cat):
				_merged_registry[cat] = {}
			var src_bucket: Dictionary = content[cat]
			var dst_bucket: Dictionary = _merged_registry[cat]
			for entry_id in src_bucket.keys():
				if dst_bucket.has(entry_id):
					var prev_source = str(dst_bucket[entry_id].get("_source_pack", ""))
					_conflicts.append({
						"category": str(cat),
						"entry_id": str(entry_id),
						"previous_pack": prev_source,
						"override_pack": str(pid),
					})
				var stored: Dictionary = src_bucket[entry_id].duplicate(true)
				stored["_source_pack"] = str(pid)
				dst_bucket[entry_id] = stored

	return {
		"ok": true,
		"loaded_count": _loaded_packs.size(),
		"loaded_now": loaded_now,
		"rejected": rejected,
		"conflict_count": _conflicts.size(),
		"conflicts": _conflicts.duplicate(true),
		"categories": _merged_registry.keys(),
	}


func get_merged_registry() -> Dictionary:
	return _merged_registry.duplicate(true)


func get_conflicts() -> Array:
	return _conflicts.duplicate(true)


func loaded_pack_ids() -> Array:
	return _load_order.duplicate()


# ---------------------------------------------------------------------------
# Federation Sync-Serializable Events (kind 30078, LWW)
# ---------------------------------------------------------------------------

func _next_seq() -> int:
	_seq += 1
	return _seq


func _make_event_id(ts: int, seq_val: int, ev_type: String, pack_id: String) -> String:
	var raw = "%s:%s:%s:%d:%d:%s:%s" % [DOMAIN, node_id, instance_id, seq_val, ts, ev_type, pack_id]
	return raw.sha256_text().substr(0, 24)


func _make_idempotency_key(ev_type: String, seq_val: int, ts: int, pack_id: String) -> String:
	var raw = "%s|%s|%s|%d|%d|%s" % [node_id, ev_type, pack_id, seq_val, ts, actor_npub]
	return raw.sha256_text().substr(0, 32)


func _is_applied(event_id: String) -> bool:
	return _applied_ids.has(event_id)


func _mark_applied(event_id: String) -> void:
	if _applied_ids.has(event_id):
		return
	_applied_ids[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = str(_applied_order.pop_front())
		_applied_ids.erase(oldest)


static func _lww_wins(incoming: Dictionary, existing: Dictionary) -> bool:
	var in_seq = int(incoming.get("seq", 0))
	var ex_seq = int(existing.get("seq", 0))
	if in_seq != ex_seq:
		return in_seq > ex_seq
	var in_ts = int(incoming.get("ts", 0))
	var ex_ts = int(existing.get("ts", 0))
	if in_ts != ex_ts:
		return in_ts > ex_ts
	var in_node = str(incoming.get("node_id", ""))
	var ex_node = str(existing.get("node_id", ""))
	if in_node != ex_node:
		return in_node > ex_node
	return str(incoming.get("id", "")) > str(existing.get("id", ""))


static func _extract_node_tag(tags: Array) -> String:
	for t in tags:
		if t is Array and t.size() >= 2 and str(t[0]) == "node":
			return str(t[1])
	return ""


func export_pack_event(pack: Dictionary, ts: int = 0, ev_type: String = "pack_publish") -> Dictionary:
	var v = validate_pack(pack)
	if not v["ok"]:
		return {"ok": false, "errors": v["errors"]}
	var pack_id = str(pack["id"])
	var seq_val = _next_seq()
	var prev_id = _last_event_id
	var ev_id = _make_event_id(ts, seq_val, ev_type, pack_id)
	var idem_key = _make_idempotency_key(ev_type, seq_val, ts, pack_id)
	_last_event_id = ev_id
	_mark_applied(ev_id)

	var content = {
		"seq": seq_val,
		"instance": instance_id,
		"ts": ts,
		"type": ev_type,
		"prev": prev_id,
		"data": {
			"schema_version": SCHEMA_VERSION,
			"pack": pack.duplicate(true),
		},
	}

	return {
		"ok": true,
		"id": ev_id,
		"kind": FED_KIND,
		"created_at": ts,
		"tags": [
			["d", DOMAIN],
			["t", FED_TAG],
			["node", node_id],
			["idempotency-key", idem_key],
			["actor-npub", actor_npub],
		],
		"content": content,
	}


func import_pack_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	var has_domain = false
	var has_fed = false
	var ev_node = _extract_node_tag(tags)
	for t in tags:
		if t is Array and t.size() >= 2:
			var k = str(t[0])
			var v = str(t[1])
			if k == "d" and v == DOMAIN:
				has_domain = true
			elif k == "t" and v == FED_TAG:
				has_fed = true
	if not has_domain or not has_fed or ev_node.is_empty():
		return {"ok": false, "error": "invalid_tags"}

	var ev_id = str(event.get("id", ""))
	if ev_id.is_empty():
		return {"ok": false, "error": "missing_event_id"}
	if _is_applied(ev_id):
		return {"ok": true, "applied": false, "reason": "duplicate_id", "id": ev_id}

	var content = event.get("content", {})
	if typeof(content) == TYPE_STRING:
		var parsed = JSON.parse_string(content)
		if parsed is Dictionary:
			content = parsed
		else:
			return {"ok": false, "error": "invalid_content_json"}
	if not (content is Dictionary):
		return {"ok": false, "error": "invalid_content"}

	var ev_seq = int(content.get("seq", 0))
	var ev_ts = int(content.get("ts", int(event.get("created_at", 0))))
	var data: Dictionary = content.get("data", {})
	var pack = data.get("pack", {})
	if not (pack is Dictionary):
		return {"ok": false, "error": "missing_pack_data"}

	var v = validate_pack(pack)
	if not v["ok"]:
		return {"ok": false, "error": "invalid_pack", "errors": v["errors"]}

	var pack_id = str(pack["id"])
	var incoming_meta = {
		"seq": ev_seq,
		"ts": ev_ts,
		"node_id": ev_node,
		"id": ev_id,
	}
	if _last_lww_by_pack.has(pack_id):
		if not _lww_wins(incoming_meta, _last_lww_by_pack[pack_id]):
			_mark_applied(ev_id)
			return {"ok": true, "applied": false, "reason": "lww_stale", "id": ev_id}

	var load_res = load_pack(pack)
	if not load_res["ok"]:
		return {"ok": false, "error": "load_failed", "errors": load_res["errors"]}

	_last_lww_by_pack[pack_id] = incoming_meta
	_mark_applied(ev_id)
	if ev_seq > _seq:
		_seq = ev_seq
	_last_event_id = ev_id
	merge_packs([])

	return {
		"ok": true,
		"applied": true,
		"id": ev_id,
		"pack_id": pack_id,
	}


# ---------------------------------------------------------------------------
# Serialization
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"domain": DOMAIN,
		"node_id": node_id,
		"instance_id": instance_id,
		"actor_npub": actor_npub,
		"director_enabled": director_enabled,
		"seq": _seq,
		"last_event_id": _last_event_id,
		"loaded_packs": _loaded_packs.duplicate(true),
		"load_order": _load_order.duplicate(),
		"conflicts": _conflicts.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"last_lww_by_pack": _last_lww_by_pack.duplicate(true),
	}


func from_dict(d: Dictionary) -> void:
	node_id = str(d.get("node_id", "local-node"))
	instance_id = str(d.get("instance_id", "inst-default"))
	actor_npub = str(d.get("actor_npub", ""))
	director_enabled = bool(d.get("director_enabled", false))
	_seq = int(d.get("seq", 0))
	_last_event_id = str(d.get("last_event_id", ""))
	_loaded_packs = d.get("loaded_packs", {}).duplicate(true)
	_load_order = d.get("load_order", []).duplicate()
	_applied_order = []
	_applied_ids = {}
	for eid in d.get("applied_order", []):
		_mark_applied(str(eid))
	_last_lww_by_pack = d.get("last_lww_by_pack", {}).duplicate(true)
	merge_packs([])


# ---------------------------------------------------------------------------
# Headless Selftest (Godot 4.8 class_name-safe)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var results: Array = []
	var _script = load("res://scripts/data_pack_examples.gd")
	var mgr = _script.new("node-alpha", "inst-test", "npub1testalpha")

	# 1. All 4 embedded sample packs pass strict validation
	var samples: Array = _script.get_all_sample_packs()
	results.append({"name": "four_sample_packs_present", "ok": samples.size() == 4})
	for p in samples:
		var vr = _script.validate_pack(p)
		results.append({"name": "valid_" + str(p["id"]), "ok": vr["ok"]})

	# 2. Validator rejects non-MIT license and has_boss: true
	var bad_lic = _script.sample_ashland_flora()
	bad_lic["license"] = "GPL-3.0"
	results.append({"name": "reject_non_mit", "ok": not _script.validate_pack(bad_lic)["ok"]})

	var bad_boss = _script.sample_frontier_ruin_loot()
	bad_boss["has_boss"] = true
	results.append({"name": "reject_has_boss_true", "ok": not _script.validate_pack(bad_boss)["ok"]})

	# 3. Merge all 4 packs cleanly (zero conflicts)
	var m_res = mgr.merge_packs(samples)
	results.append({"name": "merge_4_packs_ok", "ok": m_res["ok"] and m_res["loaded_count"] == 4})
	results.append({"name": "merge_zero_conflicts", "ok": m_res["conflict_count"] == 0})

	# 4. Conflict reporting when a second pack overrides an entry ID
	var clash_pack = _script.sample_ashland_flora()
	clash_pack["id"] = "sample:ashland_flora_override"
	var m_clash = mgr.merge_packs([clash_pack])
	results.append({"name": "conflict_detected", "ok": m_clash["conflict_count"] > 0})

	# 5. Federation export / import & dedup
	var ev = mgr.export_pack_event(_script.sample_hearth_festival_pack(), 500)
	results.append({"name": "fed_event_kind_30078", "ok": ev["ok"] and int(ev["kind"]) == 30078})
	var peer = _script.new("node-beta", "inst-test", "npub1testbeta")
	var imp1 = peer.import_pack_event(ev)
	var imp2 = peer.import_pack_event(ev)
	results.append({"name": "fed_import_ok", "ok": imp1["ok"] and imp1["applied"]})
	results.append({"name": "fed_dedup_ok", "ok": imp2["ok"] and not imp2["applied"]})

	# 6. Serialization roundtrip
	var snap = mgr.to_dict()
	var restored = _script.new()
	restored.from_dict(snap)
	results.append({"name": "roundtrip_loaded_count", "ok": restored.loaded_pack_ids().size() == 5})
	results.append({"name": "director_default_off", "ok": not restored.director_enabled})

	var failures: Array = []
	for r in results:
		if r is Dictionary and not bool(r.get("pass", r.get("ok", false))):
			failures.append("data_pack_examples: " + str(r.get("name", "?")))
		elif r is String:
			failures.append(r)
	return failures
