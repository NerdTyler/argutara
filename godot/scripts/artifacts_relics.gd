class_name ArtifactsRelics
extends RefCounted

# Argutara Round 4, Lane 3: artifacts-relics
# Clean-room, MIT-licensed standalone module.
# Unique 1-of-1 dark-fantasy relic catalog with append-only provenance chain,
# grave-token custody (lossless, zero decay/burn), and kind 30078 federation sync.

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_D_TAG := "argutara-relics"
const FED_T_TAG := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192
const DIRECTOR_AUTO_RUN_DEFAULT := false

const VALID_SLOTS := ["weapon", "armor", "talisman", "codex", "banner", "instrument"]
const VALID_HOLDER_TYPES := ["player", "faction", "shrine", "grave", "escrow"]
const VALID_EVENTS := ["mint", "transfer", "grave_deposit", "grave_claim", "shrine_bind"]

var node_id: String = DEFAULT_NODE_ID
var director_auto_run: bool = DIRECTOR_AUTO_RUN_DEFAULT
var catalog: Dictionary = {}
var instances: Dictionary = {}
var applied_ids: Array = []
var applied_id_set: Dictionary = {}
var seq_counter: int = 0


func _init(p_node_id: String = DEFAULT_NODE_ID) -> void:
	node_id = p_node_id if not p_node_id.is_empty() else DEFAULT_NODE_ID
	director_auto_run = DIRECTOR_AUTO_RUN_DEFAULT
	catalog = default_catalog()


static func default_catalog() -> Dictionary:
	return {
		"ashen_signet": {
			"relic_id": "ashen_signet",
			"name": "Ashen Signet",
			"slot": "talisman",
			"origin": "Emberdeep",
			"rarity": "unique",
			"lore": "A heavy seal cast from cooled hearthstone, still warm near ancient masonry.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "emissary_vault",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"voidglass_astrolabe": {
			"relic_id": "voidglass_astrolabe",
			"name": "Voidglass Astrolabe",
			"slot": "instrument",
			"origin": "The Hollow",
			"rarity": "unique",
			"lore": "Nested Voidglass rings calibrated to chart starless passages beneath the basin.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "survey_cache",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"embersteel_aegis": {
			"relic_id": "embersteel_aegis",
			"name": "Embersteel Aegis",
			"slot": "armor",
			"origin": "Emberdeep",
			"rarity": "unique",
			"lore": "A riveted heater shield forged in Embersteel and stamped with the first hearth mark.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "founding_armory",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"hearthkeepers_bell": {
			"relic_id": "hearthkeepers_bell",
			"name": "Hearthkeeper's Bell",
			"slot": "instrument",
			"origin": "Shrine of dominion",
			"rarity": "unique",
			"lore": "A muted bronze ward-bell rung to settle restless dust along old stone roads.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "sanctuary_archive",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"ledger_of_oaths": {
			"relic_id": "ledger_of_oaths",
			"name": "Ledger of Oaths",
			"slot": "codex",
			"origin": "Shrine of dominion",
			"rarity": "unique",
			"lore": "Iron-clasped vellum preserving the earliest charters and sworn clan vows.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "council_registry",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"lantern_of_vigil": {
			"relic_id": "lantern_of_vigil",
			"name": "Lantern of Vigil",
			"slot": "talisman",
			"origin": "The Hollow",
			"rarity": "unique",
			"lore": "A Runewire caged lantern whose pale ember steadies without oil or wick.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "watchtower_crypt",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"hollow_edge_halberd": {
			"relic_id": "hollow_edge_halberd",
			"name": "Hollow-Edge Halberd",
			"slot": "weapon",
			"origin": "The Hollow",
			"rarity": "unique",
			"lore": "A long ash-shafted polearm ground from quenched Embersteel for gatehouse watch.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "border_reliquary",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"cinder_pin_stiletto": {
			"relic_id": "cinder_pin_stiletto",
			"name": "Cinder-Pin Stiletto",
			"slot": "weapon",
			"origin": "Emberdeep",
			"rarity": "unique",
			"lore": "A slender Sorcery-etched blade used to trace and unseal Runewire mortises.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "artisan_vault",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"pall_of_emberdeep": {
			"relic_id": "pall_of_emberdeep",
			"name": "Pall of Emberdeep",
			"slot": "armor",
			"origin": "Emberdeep",
			"rarity": "unique",
			"lore": "An ash-woven mantle threaded with fine Runewire to turn aside cellar chill.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "kiln_sanctum",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"grimoire_of_runewire": {
			"relic_id": "grimoire_of_runewire",
			"name": "Grimoire of Runewire",
			"slot": "codex",
			"origin": "Emberdeep",
			"rarity": "unique",
			"lore": "A field treatise detailing how woven Sorcery conduits hold steady under load.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "scriptorium_cellar",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"standard_of_ashwatch": {
			"relic_id": "standard_of_ashwatch",
			"name": "Standard of the Ashwatch",
			"slot": "banner",
			"origin": "Shrine of dominion",
			"rarity": "unique",
			"lore": "A weathered charcoal banner flown when a faction pledges to keep the peace.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "pact_ceremony",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		},
		"pennant_of_hollow": {
			"relic_id": "pennant_of_hollow",
			"name": "Pennant of The Hollow",
			"slot": "banner",
			"origin": "The Hollow",
			"rarity": "unique",
			"lore": "A black-silk standard bearing the woven Grave-token emblem of safe return.",
			"bound_rule": "shrine_or_holder",
			"acquisition": "catacomb_seal",
			"decayable": false,
			"burnable": false,
			"grave_safe": true,
			"fed_unique": true
		}
	}


func get_catalog_entry(relic_id: String) -> Dictionary:
	if not catalog.has(relic_id):
		return {}
	return catalog[relic_id].duplicate(true)


func list_relic_ids() -> Array:
	var ids: Array = catalog.keys()
	ids.sort()
	return ids


func has_relic(relic_id: String) -> bool:
	return instances.has(relic_id)


func get_instance(relic_id: String) -> Dictionary:
	if not instances.has(relic_id):
		return {}
	return instances[relic_id].duplicate(true)


func _next_seq(min_seq: int = 0) -> int:
	if min_seq > seq_counter:
		seq_counter = min_seq
	else:
		seq_counter += 1
	return seq_counter


func _make_idempotency_key(relic_id: String, event_type: String, seq_num: int, origin_node: String) -> String:
	return "%s:%s:%s:%d" % [origin_node, relic_id, event_type, seq_num]


func _record_applied_id(event_id: String) -> void:
	if event_id.is_empty():
		return
	if applied_id_set.has(event_id):
		return
	applied_ids.append(event_id)
	applied_id_set[event_id] = true
	while applied_ids.size() > MAX_APPLIED_IDS:
		var evicted: String = str(applied_ids.pop_front())
		applied_id_set.erase(evicted)


static func _compare_cursor(a: Dictionary, b: Dictionary) -> int:
	var a_seq = int(a.get("seq", 0))
	var b_seq = int(b.get("seq", 0))
	if a_seq != b_seq:
		return 1 if a_seq > b_seq else -1
	var a_ts = int(a.get("ts", 0))
	var b_ts = int(b.get("ts", 0))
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


func mint_relic(
	relic_id: String,
	holder_id: String,
	holder_type: String,
	ts: int,
	reason: String = "mint",
	idempotency_key: String = "",
	origin_node: String = ""
) -> Dictionary:
	if not catalog.has(relic_id):
		return {"ok": false, "error": "unknown_relic_id"}
	if holder_id.is_empty():
		return {"ok": false, "error": "empty_holder_id"}
	if not VALID_HOLDER_TYPES.has(holder_type):
		return {"ok": false, "error": "invalid_holder_type"}
	if instances.has(relic_id):
		return {"ok": false, "error": "duplicate_mint_rejected", "relic_id": relic_id}

	var src_node = origin_node if not origin_node.is_empty() else node_id
	var seq = _next_seq()
	var key = idempotency_key if not idempotency_key.is_empty() else _make_idempotency_key(relic_id, "mint", seq, src_node)
	var instance_id = "%s@%s" % [relic_id, src_node]

	var entry = {
		"seq": seq,
		"event": "mint",
		"from_id": "origin",
		"to_id": holder_id,
		"from_type": "origin",
		"to_type": holder_type,
		"node_id": src_node,
		"ts": ts,
		"reason": reason,
		"idempotency_key": key
	}

	var inst = {
		"relic_id": relic_id,
		"instance_id": instance_id,
		"holder_id": holder_id,
		"holder_type": holder_type,
		"minted_node": src_node,
		"minted_seq": seq,
		"minted_ts": ts,
		"bound_shrine_id": holder_id if holder_type == "shrine" else "",
		"gravetoken_id": "",
		"state": "shrine_bound" if holder_type == "shrine" else ("grave_held" if holder_type == "grave" else "active"),
		"last_seq": seq,
		"last_ts": ts,
		"last_node": src_node,
		"last_event_id": key,
		"history": [entry]
	}

	instances[relic_id] = inst
	_record_applied_id(key)
	return {"ok": true, "relic_id": relic_id, "instance": inst.duplicate(true)}


func transfer_relic(
	relic_id: String,
	to_id: String,
	to_type: String,
	ts: int,
	reason: String = "transfer",
	idempotency_key: String = "",
	origin_node: String = ""
) -> Dictionary:
	if not instances.has(relic_id):
		return {"ok": false, "error": "relic_not_minted"}
	if to_id.is_empty():
		return {"ok": false, "error": "empty_holder_id"}
	if not VALID_HOLDER_TYPES.has(to_type):
		return {"ok": false, "error": "invalid_holder_type"}
	var inst: Dictionary = instances[relic_id]
	if str(inst.get("holder_type", "")) == "grave":
		return {"ok": false, "error": "use_claim_from_grave"}

	var src_node = origin_node if not origin_node.is_empty() else node_id
	var seq = _next_seq(int(inst.get("last_seq", 0)) + 1)
	var key = idempotency_key if not idempotency_key.is_empty() else _make_idempotency_key(relic_id, "transfer", seq, src_node)
	if applied_id_set.has(key):
		return {"ok": false, "error": "duplicate_idempotency_key"}

	var entry = {
		"seq": seq,
		"event": "transfer",
		"from_id": str(inst.get("holder_id", "")),
		"to_id": to_id,
		"from_type": str(inst.get("holder_type", "")),
		"to_type": to_type,
		"node_id": src_node,
		"ts": ts,
		"reason": reason,
		"idempotency_key": key
	}

	inst["holder_id"] = to_id
	inst["holder_type"] = to_type
	inst["bound_shrine_id"] = to_id if to_type == "shrine" else ""
	inst["state"] = "shrine_bound" if to_type == "shrine" else ("grave_held" if to_type == "grave" else "active")
	inst["last_seq"] = seq
	inst["last_ts"] = ts
	inst["last_node"] = src_node
	inst["last_event_id"] = key
	inst["history"].append(entry)
	instances[relic_id] = inst
	_record_applied_id(key)
	return {"ok": true, "relic_id": relic_id, "instance": inst.duplicate(true)}


func deposit_in_grave(
	relic_id: String,
	grave_holder_id: String,
	grave_token_id: String,
	ts: int,
	reason: String = "grave_deposit",
	idempotency_key: String = ""
) -> Dictionary:
	if not instances.has(relic_id):
		return {"ok": false, "error": "relic_not_minted"}
	if grave_holder_id.is_empty() or grave_token_id.is_empty():
		return {"ok": false, "error": "missing_grave_token"}
	var inst: Dictionary = instances[relic_id]
	var seq = _next_seq(int(inst.get("last_seq", 0)) + 1)
	var key = idempotency_key if not idempotency_key.is_empty() else _make_idempotency_key(relic_id, "grave_deposit", seq, node_id)
	if applied_id_set.has(key):
		return {"ok": false, "error": "duplicate_idempotency_key"}

	var entry = {
		"seq": seq,
		"event": "grave_deposit",
		"from_id": str(inst.get("holder_id", "")),
		"to_id": grave_holder_id,
		"from_type": str(inst.get("holder_type", "")),
		"to_type": "grave",
		"node_id": node_id,
		"ts": ts,
		"reason": reason,
		"idempotency_key": key
	}

	inst["holder_id"] = grave_holder_id
	inst["holder_type"] = "grave"
	inst["gravetoken_id"] = grave_token_id
	inst["bound_shrine_id"] = ""
	inst["state"] = "grave_held"
	inst["last_seq"] = seq
	inst["last_ts"] = ts
	inst["last_node"] = node_id
	inst["last_event_id"] = key
	inst["history"].append(entry)
	instances[relic_id] = inst
	_record_applied_id(key)
	return {"ok": true, "relic_id": relic_id, "gravetoken_id": grave_token_id, "instance": inst.duplicate(true)}


func claim_from_grave(
	relic_id: String,
	claimant_id: String,
	claimant_type: String,
	grave_token_id: String,
	ts: int,
	reason: String = "grave_claim",
	idempotency_key: String = ""
) -> Dictionary:
	if not instances.has(relic_id):
		return {"ok": false, "error": "relic_not_minted"}
	var inst: Dictionary = instances[relic_id]
	if str(inst.get("holder_type", "")) != "grave":
		return {"ok": false, "error": "relic_not_in_grave"}
	if grave_token_id.is_empty() or grave_token_id != str(inst.get("gravetoken_id", "")):
		return {"ok": false, "error": "grave_token_mismatch"}
	if claimant_id.is_empty() or not VALID_HOLDER_TYPES.has(claimant_type) or claimant_type == "grave":
		return {"ok": false, "error": "invalid_claimant"}

	var seq = _next_seq(int(inst.get("last_seq", 0)) + 1)
	var key = idempotency_key if not idempotency_key.is_empty() else _make_idempotency_key(relic_id, "grave_claim", seq, node_id)
	if applied_id_set.has(key):
		return {"ok": false, "error": "duplicate_idempotency_key"}

	var entry = {
		"seq": seq,
		"event": "grave_claim",
		"from_id": str(inst.get("holder_id", "")),
		"to_id": claimant_id,
		"from_type": "grave",
		"to_type": claimant_type,
		"node_id": node_id,
		"ts": ts,
		"reason": reason,
		"idempotency_key": key
	}

	inst["holder_id"] = claimant_id
	inst["holder_type"] = claimant_type
	inst["gravetoken_id"] = ""
	inst["bound_shrine_id"] = claimant_id if claimant_type == "shrine" else ""
	inst["state"] = "shrine_bound" if claimant_type == "shrine" else "active"
	inst["last_seq"] = seq
	inst["last_ts"] = ts
	inst["last_node"] = node_id
	inst["last_event_id"] = key
	inst["history"].append(entry)
	instances[relic_id] = inst
	_record_applied_id(key)
	return {"ok": true, "relic_id": relic_id, "instance": inst.duplicate(true)}


func bind_to_shrine(
	relic_id: String,
	shrine_id: String,
	ts: int,
	reason: String = "shrine_bind",
	idempotency_key: String = ""
) -> Dictionary:
	if not instances.has(relic_id):
		return {"ok": false, "error": "relic_not_minted"}
	if shrine_id.is_empty():
		return {"ok": false, "error": "empty_shrine_id"}
	var inst: Dictionary = instances[relic_id]
	if str(inst.get("holder_type", "")) == "grave":
		return {"ok": false, "error": "use_claim_from_grave"}

	var seq = _next_seq(int(inst.get("last_seq", 0)) + 1)
	var key = idempotency_key if not idempotency_key.is_empty() else _make_idempotency_key(relic_id, "shrine_bind", seq, node_id)
	if applied_id_set.has(key):
		return {"ok": false, "error": "duplicate_idempotency_key"}

	var entry = {
		"seq": seq,
		"event": "shrine_bind",
		"from_id": str(inst.get("holder_id", "")),
		"to_id": shrine_id,
		"from_type": str(inst.get("holder_type", "")),
		"to_type": "shrine",
		"node_id": node_id,
		"ts": ts,
		"reason": reason,
		"idempotency_key": key
	}

	inst["holder_id"] = shrine_id
	inst["holder_type"] = "shrine"
	inst["bound_shrine_id"] = shrine_id
	inst["state"] = "shrine_bound"
	inst["last_seq"] = seq
	inst["last_ts"] = ts
	inst["last_node"] = node_id
	inst["last_event_id"] = key
	inst["history"].append(entry)
	instances[relic_id] = inst
	_record_applied_id(key)
	return {"ok": true, "relic_id": relic_id, "shrine_id": shrine_id, "instance": inst.duplicate(true)}


func verify_provenance(relic_id: String) -> Dictionary:
	var errors: Array = []
	if not catalog.has(relic_id):
		errors.append("missing_catalog_entry")
	if not instances.has(relic_id):
		errors.append("relic_not_minted")
		return {"ok": false, "relic_id": relic_id, "errors": errors, "chain_length": 0}

	var inst: Dictionary = instances[relic_id]
	var inst_id = str(inst.get("instance_id", ""))
	if inst_id.is_empty():
		errors.append("missing_instance_id")
	var seen_inst_ids: Dictionary = {}
	for other_key in instances.keys():
		var other_inst: Dictionary = instances[other_key]
		var other_id = str(other_inst.get("instance_id", ""))
		if seen_inst_ids.has(other_id):
			errors.append("duplicate_instance_id:%s" % other_id)
		seen_inst_ids[other_id] = true

	var hist: Array = inst.get("history", [])
	if hist.is_empty():
		errors.append("empty_history")
		return {"ok": false, "relic_id": relic_id, "errors": errors, "chain_length": 0}

	var prev_seq = -1
	var prev_to_id = ""
	var prev_to_type = ""
	var seen_keys: Dictionary = {}

	for i in range(hist.size()):
		var h: Dictionary = hist[i]
		var ev = str(h.get("event", ""))
		var seq_val = int(h.get("seq", -1))
		var from_id = str(h.get("from_id", ""))
		var to_id = str(h.get("to_id", ""))
		var from_type = str(h.get("from_type", ""))
		var to_type = str(h.get("to_type", ""))
		var key = str(h.get("idempotency_key", ""))

		if ev == "decay" or ev == "burn":
			errors.append("forbidden_loss_event:%d" % i)
		if not VALID_EVENTS.has(ev):
			errors.append("invalid_event:%s" % ev)
		if i == 0 and ev != "mint":
			errors.append("first_event_not_mint")
		if i > 0 and ev == "mint":
			errors.append("duplicate_mint_in_history:%d" % i)
		if seq_val <= prev_seq:
			errors.append("non_monotonic_seq:%d" % i)
		if i > 0 and (from_id != prev_to_id or from_type != prev_to_type):
			errors.append("broken_custody_chain:%d" % i)
		if not VALID_HOLDER_TYPES.has(to_type):
			errors.append("invalid_to_type:%d" % i)
		if key.is_empty():
			errors.append("missing_idempotency_key:%d" % i)
		elif seen_keys.has(key):
			errors.append("duplicate_idempotency_key:%s" % key)
		else:
			seen_keys[key] = true

		prev_seq = seq_val
		prev_to_id = to_id
		prev_to_type = to_type

	if prev_to_id != str(inst.get("holder_id", "")):
		errors.append("holder_id_mismatch")
	if prev_to_type != str(inst.get("holder_type", "")):
		errors.append("holder_type_mismatch")

	return {
		"ok": errors.is_empty(),
		"relic_id": relic_id,
		"errors": errors,
		"chain_length": hist.size(),
		"current_holder_id": str(inst.get("holder_id", "")),
		"current_holder_type": str(inst.get("holder_type", ""))
	}


func verify_all_provenance() -> Dictionary:
	var results: Dictionary = {}
	var all_ok = true
	for relic_id in instances.keys():
		var res = verify_provenance(str(relic_id))
		results[relic_id] = res
		if not bool(res.get("ok", false)):
			all_ok = false
	return {"ok": all_ok, "checked": instances.size(), "results": results}


func list_relics_by_holder(holder_id: String) -> Array:
	var out: Array = []
	for relic_id in instances.keys():
		var inst: Dictionary = instances[relic_id]
		if str(inst.get("holder_id", "")) == holder_id:
			out.append(inst.duplicate(true))
	return out


func list_relics_by_slot(slot: String) -> Array:
	var out: Array = []
	for relic_id in list_relic_ids():
		var entry: Dictionary = catalog[relic_id]
		if str(entry.get("slot", "")) == slot:
			out.append(entry.duplicate(true))
	return out


func export_relic_event(
	relic_id: String,
	event_type: String = "",
	actor_npub: String = "",
	idempotency_key: String = ""
) -> Dictionary:
	if not instances.has(relic_id):
		return {"ok": false, "error": "relic_not_minted"}
	var inst: Dictionary = instances[relic_id]
	var hist: Array = inst.get("history", [])
	if hist.is_empty():
		return {"ok": false, "error": "empty_history"}
	var last_entry: Dictionary = hist[hist.size() - 1]
	var prev_key = str(hist[hist.size() - 2].get("idempotency_key", "")) if hist.size() > 1 else ""
	var ev_type = event_type if not event_type.is_empty() else str(last_entry.get("event", "transfer"))
	var key = idempotency_key if not idempotency_key.is_empty() else str(last_entry.get("idempotency_key", ""))
	var seq_val = int(last_entry.get("seq", 0))
	var ts_val = int(last_entry.get("ts", 0))
	var ev_node = str(last_entry.get("node_id", node_id))

	var content = {
		"seq": seq_val,
		"instance": str(inst.get("instance_id", "")),
		"ts": ts_val,
		"type": ev_type,
		"prev": prev_key,
		"data": {
			"relic_id": relic_id,
			"from_id": str(last_entry.get("from_id", "")),
			"to_id": str(last_entry.get("to_id", "")),
			"from_type": str(last_entry.get("from_type", "")),
			"to_type": str(last_entry.get("to_type", "")),
			"reason": str(last_entry.get("reason", "")),
			"gravetoken_id": str(inst.get("gravetoken_id", "")),
			"bound_shrine_id": str(inst.get("bound_shrine_id", ""))
		}
	}

	var event_id = key
	var tags: Array = [
		["d", FED_D_TAG],
		["t", FED_T_TAG],
		["node", ev_node],
		["idempotency-key", key],
		["actor-npub", actor_npub]
	]

	return {
		"kind": FED_KIND,
		"tags": tags,
		"id": event_id,
		"node_id": ev_node,
		"idempotency_key": key,
		"actor_npub": actor_npub,
		"content": content
	}


func _get_tag_value(tags: Array, key: String) -> String:
	for t in tags:
		if typeof(t) == TYPE_ARRAY and t.size() >= 2 and str(t[0]) == key:
			return str(t[1])
	return ""


func import_relic_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	if _get_tag_value(tags, "d") != FED_D_TAG:
		return {"ok": false, "error": "invalid_d_tag"}
	if _get_tag_value(tags, "t") != FED_T_TAG:
		return {"ok": false, "error": "invalid_t_tag"}

	var content: Dictionary = event.get("content", {})
	var data: Dictionary = content.get("data", {})
	var relic_id = str(data.get("relic_id", ""))
	if not catalog.has(relic_id):
		return {"ok": false, "error": "unknown_relic_id"}

	var ev_node = _get_tag_value(tags, "node")
	if ev_node.is_empty():
		ev_node = str(event.get("node_id", DEFAULT_NODE_ID))
	var key = _get_tag_value(tags, "idempotency-key")
	if key.is_empty():
		key = str(event.get("idempotency_key", ""))
	var ev_id = str(event.get("id", key))
	if key.is_empty():
		return {"ok": false, "error": "missing_idempotency_key"}
	if applied_id_set.has(key) or applied_id_set.has(ev_id):
		return {"ok": true, "applied": false, "reason": "deduplicated"}

	var ev_seq = int(content.get("seq", 0))
	var ev_ts = int(content.get("ts", 0))
	var ev_type = str(content.get("type", ""))
	if not VALID_EVENTS.has(ev_type):
		return {"ok": false, "error": "invalid_event_type"}

	var incoming_cursor = {"seq": ev_seq, "ts": ev_ts, "node_id": ev_node, "id": ev_id}
	var to_id = str(data.get("to_id", ""))
	var to_type = str(data.get("to_type", ""))
	var from_id = str(data.get("from_id", ""))
	var from_type = str(data.get("from_type", ""))
	var reason = str(data.get("reason", ev_type))

	if to_id.is_empty() or not VALID_HOLDER_TYPES.has(to_type):
		return {"ok": false, "error": "invalid_holder"}

	if ev_type == "mint":
		if instances.has(relic_id):
			var existing: Dictionary = instances[relic_id]
			var existing_cursor = {
				"seq": int(existing.get("minted_seq", 0)),
				"ts": int(existing.get("minted_ts", 0)),
				"node_id": str(existing.get("minted_node", "")),
				"id": str(existing.get("history", [{}])[0].get("idempotency_key", ""))
			}
			# Lower mint cursor wins genesis (earliest authoritative mint), preventing duplicate minting.
			if _compare_cursor(incoming_cursor, existing_cursor) >= 0:
				_record_applied_id(key)
				return {"ok": true, "applied": false, "reason": "duplicate_mint_rejected"}
			# Incoming genesis is earlier: replace genesis only if no later non-mint history exists.
			if existing.get("history", []).size() > 1:
				_record_applied_id(key)
				return {"ok": true, "applied": false, "reason": "duplicate_mint_rejected"}

		var new_inst = {
			"relic_id": relic_id,
			"instance_id": str(content.get("instance", "%s@%s" % [relic_id, ev_node])),
			"holder_id": to_id,
			"holder_type": to_type,
			"minted_node": ev_node,
			"minted_seq": ev_seq,
			"minted_ts": ev_ts,
			"bound_shrine_id": str(data.get("bound_shrine_id", "")),
			"gravetoken_id": str(data.get("gravetoken_id", "")),
			"state": "shrine_bound" if to_type == "shrine" else ("grave_held" if to_type == "grave" else "active"),
			"last_seq": ev_seq,
			"last_ts": ev_ts,
			"last_node": ev_node,
			"last_event_id": ev_id,
			"history": [{
				"seq": ev_seq,
				"event": "mint",
				"from_id": from_id if not from_id.is_empty() else "origin",
				"to_id": to_id,
				"from_type": from_type if not from_type.is_empty() else "origin",
				"to_type": to_type,
				"node_id": ev_node,
				"ts": ev_ts,
				"reason": reason,
				"idempotency_key": key
			}]
		}
		instances[relic_id] = new_inst
		_next_seq(ev_seq)
		_record_applied_id(key)
		return {"ok": true, "applied": true, "relic_id": relic_id, "event": "mint"}

	if not instances.has(relic_id):
		return {"ok": false, "error": "relic_not_minted"}

	var inst: Dictionary = instances[relic_id]
	var cur_cursor = {
		"seq": int(inst.get("last_seq", 0)),
		"ts": int(inst.get("last_ts", 0)),
		"node_id": str(inst.get("last_node", "")),
		"id": str(inst.get("last_event_id", ""))
	}
	if _compare_cursor(incoming_cursor, cur_cursor) <= 0:
		_record_applied_id(key)
		return {"ok": true, "applied": false, "reason": "stale_lww"}

	var entry = {
		"seq": ev_seq,
		"event": ev_type,
		"from_id": str(inst.get("holder_id", "")),
		"to_id": to_id,
		"from_type": str(inst.get("holder_type", "")),
		"to_type": to_type,
		"node_id": ev_node,
		"ts": ev_ts,
		"reason": reason,
		"idempotency_key": key
	}

	inst["holder_id"] = to_id
	inst["holder_type"] = to_type
	inst["gravetoken_id"] = str(data.get("gravetoken_id", "")) if to_type == "grave" else ""
	inst["bound_shrine_id"] = str(data.get("bound_shrine_id", to_id)) if to_type == "shrine" else ""
	inst["state"] = "shrine_bound" if to_type == "shrine" else ("grave_held" if to_type == "grave" else "active")
	inst["last_seq"] = ev_seq
	inst["last_ts"] = ev_ts
	inst["last_node"] = ev_node
	inst["last_event_id"] = ev_id
	inst["history"].append(entry)
	instances[relic_id] = inst
	_next_seq(ev_seq)
	_record_applied_id(key)
	return {"ok": true, "applied": true, "relic_id": relic_id, "event": ev_type}


func build_relic_ui_snapshot(focus_holder_id: String = "", selected_relic_id: String = "") -> Dictionary:
	var total_in_grave = 0
	var total_at_shrine = 0
	var relics: Array = []

	for relic_id in list_relic_ids():
		var meta: Dictionary = catalog[relic_id]
		var minted = instances.has(relic_id)
		var holder_id = ""
		var holder_type = "unminted"
		var state = "unminted"
		var chain_len = 0
		var gravetoken_id = ""
		var bound_shrine_id = ""

		if minted:
			var inst: Dictionary = instances[relic_id]
			holder_id = str(inst.get("holder_id", ""))
			holder_type = str(inst.get("holder_type", ""))
			state = str(inst.get("state", "active"))
			chain_len = inst.get("history", []).size()
			gravetoken_id = str(inst.get("gravetoken_id", ""))
			bound_shrine_id = str(inst.get("bound_shrine_id", ""))
			if holder_type == "grave":
				total_in_grave += 1
			elif holder_type == "shrine":
				total_at_shrine += 1

		if not focus_holder_id.is_empty() and holder_id != focus_holder_id:
			continue

		relics.append({
			"relic_id": relic_id,
			"name": str(meta.get("name", relic_id)),
			"slot": str(meta.get("slot", "")),
			"origin": str(meta.get("origin", "")),
			"minted": minted,
			"holder_id": holder_id,
			"holder_type": holder_type,
			"state": state,
			"chain_length": chain_len,
			"gravetoken_id": gravetoken_id,
			"bound_shrine_id": bound_shrine_id,
			"grave_safe": bool(meta.get("grave_safe", true)),
			"decayable": false
		})

	var detail: Dictionary = {}
	if not selected_relic_id.is_empty() and catalog.has(selected_relic_id):
		detail = {
			"meta": get_catalog_entry(selected_relic_id),
			"instance": get_instance(selected_relic_id),
			"provenance": verify_provenance(selected_relic_id) if instances.has(selected_relic_id) else {"ok": true, "chain_length": 0, "errors": []}
		}

	return {
		"schema": SCHEMA_VERSION,
		"node_id": node_id,
		"director_auto_run": director_auto_run,
		"total_catalog": catalog.size(),
		"total_minted": instances.size(),
		"total_in_grave": total_in_grave,
		"total_at_shrine": total_at_shrine,
		"focus_holder_id": focus_holder_id,
		"selected_relic_id": selected_relic_id,
		"slots": VALID_SLOTS.duplicate(),
		"input_hints": {
			"kbm": {
				"cycle_slot": "Tab",
				"move": "Up/Down",
				"inspect": "Enter",
				"grave_claim": "G",
				"bind_shrine": "B",
				"close": "Esc"
			},
			"controller": {
				"cycle_slot": "LB/RB",
				"move": "D-Pad",
				"inspect": "A",
				"grave_claim": "X",
				"bind_shrine": "Y",
				"close": "B"
			}
		},
		"relics": relics,
		"selected_detail": detail
	}


func to_dict() -> Dictionary:
	return {
		"schema": SCHEMA_VERSION,
		"node_id": node_id,
		"director_auto_run": director_auto_run,
		"seq_counter": seq_counter,
		"instances": instances.duplicate(true),
		"applied_ids": applied_ids.duplicate()
	}


func from_dict(d: Dictionary) -> Dictionary:
	var errors: Array = []
	if typeof(d) != TYPE_DICTIONARY:
		return {"ok": false, "errors": ["invalid_payload"]}
	node_id = str(d.get("node_id", DEFAULT_NODE_ID))
	director_auto_run = bool(d.get("director_auto_run", DIRECTOR_AUTO_RUN_DEFAULT))
	seq_counter = int(d.get("seq_counter", 0))
	catalog = default_catalog()
	instances = {}
	var raw_instances: Dictionary = d.get("instances", {})
	for rid in raw_instances.keys():
		var rid_str = str(rid)
		if not catalog.has(rid_str):
			errors.append("unknown_relic:%s" % rid_str)
			continue
		instances[rid_str] = raw_instances[rid].duplicate(true)
	applied_ids = []
	applied_id_set = {}
	var raw_ids: Array = d.get("applied_ids", [])
	for aid in raw_ids:
		_record_applied_id(str(aid))
	var prov = verify_all_provenance()
	if not bool(prov.get("ok", false)):
		errors.append("provenance_check_failed")
	return {"ok": errors.is_empty(), "errors": errors}


static func selftest() -> Array:
	var fails: Array = []
	var _script = load("res://scripts/artifacts_relics.gd")
	if _script == null:
		return ["load_failed"]

	var a = _script.new("argutara")
	var b = _script.new("vanilla")

	if a.director_auto_run != false:
		fails.append("director_auto_run_must_default_off")
	if a.MAX_APPLIED_IDS != 8192:
		fails.append("max_applied_ids_mismatch")
	if a.list_relic_ids().size() != 12:
		fails.append("expected_12_catalog_relics")

	for slot_name in a.VALID_SLOTS:
		if a.list_relics_by_slot(slot_name).size() != 2:
			fails.append("slot_count_mismatch:%s" % slot_name)

	var m1 = a.mint_relic("ashen_signet", "player_1", "player", 1000, "found_vault", "k-mint-1")
	if not m1.get("ok", false):
		fails.append("mint_failed")
	var m_dup = a.mint_relic("ashen_signet", "player_2", "player", 1001, "dup_attempt", "k-mint-dup")
	if m_dup.get("ok", false):
		fails.append("duplicate_mint_allowed")

	var t1 = a.transfer_relic("ashen_signet", "clan_ash", "faction", 1010, "pledge", "k-xfer-1")
	if not t1.get("ok", false):
		fails.append("transfer_failed")

	var g_dep = a.deposit_in_grave("ashen_signet", "grave_01", "gt-777", 1020, "buried", "k-gdep-1")
	if not g_dep.get("ok", false):
		fails.append("grave_deposit_failed")
	var g_bad = a.claim_from_grave("ashen_signet", "player_1", "player", "gt-wrong", 1025, "bad_claim", "k-gclm-bad")
	if g_bad.get("ok", false):
		fails.append("wrong_grave_token_accepted")
	var g_ok = a.claim_from_grave("ashen_signet", "player_1", "player", "gt-777", 1030, "reclaimed", "k-gclm-ok")
	if not g_ok.get("ok", false):
		fails.append("grave_claim_failed")

	var s_bind = a.bind_to_shrine("ashen_signet", "shrine_north", 1040, "consecrated", "k-shrine-1")
	if not s_bind.get("ok", false):
		fails.append("shrine_bind_failed")

	var prov = a.verify_provenance("ashen_signet")
	if not prov.get("ok", false) or int(prov.get("chain_length", 0)) != 5:
		fails.append("provenance_verify_failed")

	# Federation export/import + duplicate mint prevention
	var ev_mint = a.export_relic_event("ashen_signet", "mint", "npub1test")
	ev_mint["content"]["seq"] = 1
	ev_mint["content"]["ts"] = 1000
	ev_mint["content"]["type"] = "mint"
	ev_mint["content"]["data"]["to_id"] = "player_1"
	ev_mint["content"]["data"]["to_type"] = "player"
	ev_mint["idempotency_key"] = "k-fed-mint-1"
	ev_mint["id"] = "k-fed-mint-1"
	ev_mint["tags"][3] = ["idempotency-key", "k-fed-mint-1"]
	if int(ev_mint.get("kind", -1)) != 30078:
		fails.append("fed_kind_mismatch")
	var imp1 = b.import_relic_event(ev_mint)
	if not imp1.get("ok", false) or not imp1.get("applied", false):
		fails.append("fed_mint_import_failed")

	var ev_dup_mint = ev_mint.duplicate(true)
	ev_dup_mint["idempotency_key"] = "k-fed-mint-2"
	ev_dup_mint["id"] = "k-fed-mint-2"
	ev_dup_mint["tags"][3] = ["idempotency-key", "k-fed-mint-2"]
	ev_dup_mint["content"]["seq"] = 2
	ev_dup_mint["content"]["ts"] = 1005
	var imp_dup = b.import_relic_event(ev_dup_mint)
	if imp_dup.get("applied", true):
		fails.append("fed_duplicate_mint_applied")

	var ev_xfer = a.export_relic_event("ashen_signet", "shrine_bind", "npub1test")
	var imp_x = b.import_relic_event(ev_xfer)
	if not imp_x.get("ok", false) or not imp_x.get("applied", false):
		fails.append("fed_state_import_failed")

	var ui = a.build_relic_ui_snapshot("", "ashen_signet")
	if int(ui.get("total_catalog", 0)) != 12 or int(ui.get("total_at_shrine", 0)) != 1:
		fails.append("ui_snapshot_mismatch")

	var raw_json = JSON.stringify(a.to_dict())
	var parsed = JSON.parse_string(raw_json)
	var c = _script.new("hybrid")
	var restored = c.from_dict(parsed)
	if not restored.get("ok", false):
		fails.append("json_roundtrip_failed")

	return fails
