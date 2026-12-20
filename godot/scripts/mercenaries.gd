class_name Mercenaries
extends RefCounted

## Standalone mercenary contracts, treasury payroll, loyalty, and no-burn
## escrow management for Argutara. Federation sync-serializable via kind 30078.

const EVENT_KIND := 30078
const FED_DOMAIN := "argutara-mercenaries"
const FED_TOPIC := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192
const DIRECTOR_AUTO_RUN_DEFAULT := false

const LOYALTY_MIN := 0
const LOYALTY_MAX := 100
const LOYALTY_DEFAULT := 70
const LOYALTY_GAIN_ON_PAY := 4
const LOYALTY_DROP_ON_MISSED_PAY := 20
const LOYALTY_DROP_ON_CANCEL := 5
const MUTINY_THRESHOLD := 20

const ROLE_GUARD := "guard"
const ROLE_ESCORT := "escort"
const ROLE_GARRISON := "garrison"
const ROLE_SKIRMISH := "skirmish"
const VALID_ROLES := [ROLE_GUARD, ROLE_ESCORT, ROLE_GARRISON, ROLE_SKIRMISH]

const STATUS_ACTIVE := "active"
const STATUS_COMPLETED := "completed"
const STATUS_CANCELLED := "cancelled"
const STATUS_MUTINIED := "mutinied"

var node_id: String = DEFAULT_NODE_ID
var instance_id: String = "default"
var seq: int = 0
var last_event_id: String = ""

## company_id -> Dictionary
var companies: Dictionary = {}
## faction_id -> int (Grave-tokens)
var faction_treasuries: Dictionary = {}
## contract_id -> Dictionary
var contracts: Dictionary = {}
## Strict zero-sum transfer ledger (no burned currency)
var ledger: Array = []

var applied_event_ids: Array = []
var applied_event_set: Dictionary = {}
## idempotency_key -> Dictionary (cached result payload)
var applied_idempotency_keys: Dictionary = {}
## entity_key -> {seq, ts, node_id, id}
var lww_cursor: Dictionary = {}

var _next_contract_num: int = 1
var _next_event_num: int = 1


func _init(p_node_id: String = DEFAULT_NODE_ID, p_instance_id: String = "default") -> void:
	node_id = p_node_id if not p_node_id.is_empty() else DEFAULT_NODE_ID
	instance_id = p_instance_id if not p_instance_id.is_empty() else "default"


func seed_default_companies(actor_npub: String = "npub1system", ts: int = 1) -> void:
	var defaults = [
		{
			"company_id": "ironwatch_co",
			"name": "Ironwatch Company",
			"home_region": "Emberdeep",
			"specialty_role": ROLE_GUARD,
			"headcount": 12,
			"daily_rate": 25,
			"wallet_balance": 0,
			"reputation": 72,
			"equipment_note": "Embersteel halberds and ash-tanned brigandine"
		},
		{
			"company_id": "hollow_road_wardens",
			"name": "Hollow Road Wardens",
			"home_region": "The Hollow",
			"specialty_role": ROLE_ESCORT,
			"headcount": 8,
			"daily_rate": 20,
			"wallet_balance": 0,
			"reputation": 68,
			"equipment_note": "Runewire lanterns and hooked pikes"
		},
		{
			"company_id": "grave_token_bastion",
			"name": "Grave-token Bastion",
			"home_region": "Emberdeep",
			"specialty_role": ROLE_GARRISON,
			"headcount": 16,
			"daily_rate": 32,
			"wallet_balance": 0,
			"reputation": 80,
			"equipment_note": "Heavy tower shields forged with Embersteel ribs"
		},
		{
			"company_id": "voidglass_outriders",
			"name": "Voidglass Outriders",
			"home_region": "The Hollow",
			"specialty_role": ROLE_SKIRMISH,
			"headcount": 10,
			"daily_rate": 30,
			"wallet_balance": 0,
			"reputation": 64,
			"equipment_note": "Voidglass throwing blades and blight-proof cloaks"
		}
	]
	for entry in defaults:
		if not companies.has(entry["company_id"]):
			register_company(entry, actor_npub, ts)


func register_company(company_data: Dictionary, actor_npub: String = "", ts: int = 0) -> Dictionary:
	var company_id: String = str(company_data.get("company_id", "")).strip_edges()
	if company_id.is_empty():
		return {"ok": false, "error": "missing_company_id"}
	var role: String = str(company_data.get("specialty_role", ROLE_GUARD))
	if not VALID_ROLES.has(role):
		return {"ok": false, "error": "invalid_role", "role": role}
	var daily_rate: int = int(company_data.get("daily_rate", 10))
	if daily_rate <= 0:
		return {"ok": false, "error": "invalid_daily_rate"}
	var headcount: int = max(1, int(company_data.get("headcount", 1)))
	var wallet_balance: int = max(0, int(company_data.get("wallet_balance", 0)))
	var record = {
		"company_id": company_id,
		"name": str(company_data.get("name", company_id)),
		"home_region": str(company_data.get("home_region", "Emberdeep")),
		"specialty_role": role,
		"headcount": headcount,
		"daily_rate": daily_rate,
		"wallet_balance": wallet_balance,
		"reputation": clampi(int(company_data.get("reputation", 50)), LOYALTY_MIN, LOYALTY_MAX),
		"equipment_note": str(company_data.get("equipment_note", "")),
		"active": bool(company_data.get("active", true)),
		"updated_ts": ts,
		"actor_npub": actor_npub
	}
	companies[company_id] = record
	return {"ok": true, "company": record.duplicate(true)}


func get_company(company_id: String) -> Dictionary:
	if not companies.has(company_id):
		return {}
	return companies[company_id].duplicate(true)


func list_companies(role_filter: String = "") -> Array:
	var out: Array = []
	var keys = companies.keys()
	keys.sort()
	for cid in keys:
		var c: Dictionary = companies[cid]
		if role_filter.is_empty() or str(c.get("specialty_role", "")) == role_filter:
			out.append(c.duplicate(true))
	return out


func set_faction_treasury(faction_id: String, balance: int) -> Dictionary:
	if faction_id.is_empty():
		return {"ok": false, "error": "missing_faction_id"}
	if balance < 0:
		return {"ok": false, "error": "negative_treasury_disallowed"}
	faction_treasuries[faction_id] = balance
	return {"ok": true, "faction_id": faction_id, "balance": balance}


func get_faction_treasury(faction_id: String) -> int:
	return int(faction_treasuries.get(faction_id, 0))


func get_company_wallet(company_id: String) -> int:
	if not companies.has(company_id):
		return 0
	return int(companies[company_id].get("wallet_balance", 0))


func create_contract(params: Dictionary, actor_npub: String = "", idempotency_key: String = "", ts: int = 0) -> Dictionary:
	if not idempotency_key.is_empty() and applied_idempotency_keys.has(idempotency_key):
		var cached: Dictionary = applied_idempotency_keys[idempotency_key].duplicate(true)
		cached["duplicate"] = true
		return cached

	var company_id: String = str(params.get("company_id", ""))
	var faction_id: String = str(params.get("faction_id", ""))
	var role: String = str(params.get("role", ROLE_GUARD))
	var duration_days: int = int(params.get("duration_days", 0))
	var escrow_retainer: int = int(params.get("escrow_retainer", 0))

	if company_id.is_empty() or not companies.has(company_id):
		return {"ok": false, "error": "unknown_company"}
	if faction_id.is_empty():
		return {"ok": false, "error": "missing_faction_id"}
	if not VALID_ROLES.has(role):
		return {"ok": false, "error": "invalid_role", "role": role}
	if duration_days <= 0:
		return {"ok": false, "error": "invalid_duration"}
	if escrow_retainer < 0:
		return {"ok": false, "error": "negative_escrow_disallowed"}

	var company: Dictionary = companies[company_id]
	var daily_wage: int = int(params.get("daily_wage", company.get("daily_rate", 1)))
	if daily_wage <= 0:
		return {"ok": false, "error": "invalid_daily_wage"}

	# Strict no-burn escrow lock: treasury must cover full retainer upfront.
	var treasury_bal: int = get_faction_treasury(faction_id)
	if treasury_bal < escrow_retainer:
		return {
			"ok": false,
			"error": "insufficient_treasury_for_escrow",
			"required": escrow_retainer,
			"available": treasury_bal
		}

	var contract_id: String = str(params.get("contract_id", ""))
	if contract_id.is_empty():
		contract_id = "ctr_%s_%d" % [node_id, _next_contract_num]
		_next_contract_num += 1
	if contracts.has(contract_id):
		return {"ok": false, "error": "contract_id_exists", "contract_id": contract_id}

	if escrow_retainer > 0:
		faction_treasuries[faction_id] = treasury_bal - escrow_retainer
		_record_transfer(
			idempotency_key if not idempotency_key.is_empty() else "escrow_lock_" + contract_id,
			"faction:" + faction_id,
			"escrow:" + contract_id,
			escrow_retainer,
			"escrow_retainer_lock",
			contract_id,
			ts,
			actor_npub
		)

	var contract = {
		"contract_id": contract_id,
		"company_id": company_id,
		"faction_id": faction_id,
		"role": role,
		"target_location": str(params.get("target_location", company.get("home_region", "Emberdeep"))),
		"duration_days": duration_days,
		"days_elapsed": 0,
		"days_paid": 0,
		"daily_wage": daily_wage,
		"escrow_retainer": escrow_retainer,
		"escrow_remaining": escrow_retainer,
		"loyalty": LOYALTY_DEFAULT,
		"status": STATUS_ACTIVE,
		"created_ts": ts,
		"updated_ts": ts,
		"last_pay_ts": ts,
		"actor_npub": actor_npub,
		"notes": str(params.get("notes", ""))
	}
	contracts[contract_id] = contract

	var result = {
		"ok": true,
		"duplicate": false,
		"contract_id": contract_id,
		"contract": contract.duplicate(true),
		"treasury_balance": get_faction_treasury(faction_id)
	}
	if not idempotency_key.is_empty():
		_store_idempotency(idempotency_key, result)
	return result


func pay_wages(contract_id: String, days: int = 1, actor_npub: String = "", idempotency_key: String = "", ts: int = 0) -> Dictionary:
	# Idempotency guard prevents double-charging wages on replay or sync retry.
	if not idempotency_key.is_empty() and applied_idempotency_keys.has(idempotency_key):
		var cached: Dictionary = applied_idempotency_keys[idempotency_key].duplicate(true)
		cached["duplicate"] = true
		return cached

	if not contracts.has(contract_id):
		return {"ok": false, "error": "unknown_contract"}
	if days <= 0:
		return {"ok": false, "error": "invalid_days"}

	var contract: Dictionary = contracts[contract_id]
	if str(contract.get("status", "")) != STATUS_ACTIVE:
		return {"ok": false, "error": "contract_not_active", "status": str(contract.get("status", ""))}

	var faction_id: String = str(contract["faction_id"])
	var company_id: String = str(contract["company_id"])
	if not companies.has(company_id):
		return {"ok": false, "error": "unknown_company"}

	var remaining_days: int = int(contract["duration_days"]) - int(contract["days_paid"])
	var billable_days: int = min(days, remaining_days)
	if billable_days <= 0:
		return {"ok": false, "error": "contract_already_paid_in_full"}

	var total_due: int = int(contract["daily_wage"]) * billable_days
	var treasury_bal: int = get_faction_treasury(faction_id)

	# Strict no-burn policy: route full amount treasury -> company wallet, or reject cleanly.
	if treasury_bal < total_due:
		var missed_res = _apply_missed_pay(contract, actor_npub, ts, idempotency_key)
		return {
			"ok": false,
			"error": "insufficient_treasury",
			"required": total_due,
			"available": treasury_bal,
			"loyalty": int(contract["loyalty"]),
			"status": str(contract["status"]),
			"mutinied": bool(missed_res.get("mutinied", false)),
			"escrow_settled_to": str(missed_res.get("escrow_settled_to", "")),
			"escrow_settled_amount": int(missed_res.get("escrow_settled_amount", 0))
		}

	faction_treasuries[faction_id] = treasury_bal - total_due
	companies[company_id]["wallet_balance"] = int(companies[company_id]["wallet_balance"]) + total_due
	_record_transfer(
		idempotency_key if not idempotency_key.is_empty() else "wage_%s_%d_%d" % [contract_id, int(contract["days_paid"]), billable_days],
		"faction:" + faction_id,
		"company:" + company_id,
		total_due,
		"wage_payroll",
		contract_id,
		ts,
		actor_npub
	)

	contract["days_paid"] = int(contract["days_paid"]) + billable_days
	contract["days_elapsed"] = int(contract["days_elapsed"]) + billable_days
	contract["loyalty"] = clampi(int(contract["loyalty"]) + LOYALTY_GAIN_ON_PAY, LOYALTY_MIN, LOYALTY_MAX)
	contract["last_pay_ts"] = ts
	contract["updated_ts"] = ts

	var escrow_refunded: int = 0
	if int(contract["days_paid"]) >= int(contract["duration_days"]):
		contract["status"] = STATUS_COMPLETED
		escrow_refunded = _refund_escrow_to_faction(contract, "completion_escrow_refund", actor_npub, ts, idempotency_key)

	var result = {
		"ok": true,
		"duplicate": false,
		"contract_id": contract_id,
		"paid_amount": total_due,
		"days_paid_now": billable_days,
		"total_days_paid": int(contract["days_paid"]),
		"loyalty": int(contract["loyalty"]),
		"status": str(contract["status"]),
		"escrow_refunded": escrow_refunded,
		"treasury_balance": get_faction_treasury(faction_id),
		"company_wallet": get_company_wallet(company_id)
	}
	if not idempotency_key.is_empty():
		_store_idempotency(idempotency_key, result)
	return result


func record_missed_pay(contract_id: String, actor_npub: String = "", ts: int = 0) -> Dictionary:
	if not contracts.has(contract_id):
		return {"ok": false, "error": "unknown_contract"}
	var contract: Dictionary = contracts[contract_id]
	if str(contract.get("status", "")) != STATUS_ACTIVE:
		return {"ok": false, "error": "contract_not_active", "status": str(contract.get("status", ""))}
	return _apply_missed_pay(contract, actor_npub, ts, "")


func cancel_contract(contract_id: String, actor_npub: String = "", idempotency_key: String = "", ts: int = 0) -> Dictionary:
	if not idempotency_key.is_empty() and applied_idempotency_keys.has(idempotency_key):
		var cached: Dictionary = applied_idempotency_keys[idempotency_key].duplicate(true)
		cached["duplicate"] = true
		return cached

	if not contracts.has(contract_id):
		return {"ok": false, "error": "unknown_contract"}
	var contract: Dictionary = contracts[contract_id]
	if str(contract.get("status", "")) != STATUS_ACTIVE:
		return {"ok": false, "error": "contract_not_active", "status": str(contract.get("status", ""))}

	# Lossless 100% escrow refund strictly back to faction treasury.
	var refunded: int = _refund_escrow_to_faction(contract, "cancel_escrow_refund", actor_npub, ts, idempotency_key)
	contract["loyalty"] = clampi(int(contract["loyalty"]) - LOYALTY_DROP_ON_CANCEL, LOYALTY_MIN, LOYALTY_MAX)
	contract["status"] = STATUS_CANCELLED
	contract["updated_ts"] = ts

	var result = {
		"ok": true,
		"duplicate": false,
		"contract_id": contract_id,
		"status": STATUS_CANCELLED,
		"escrow_refunded": refunded,
		"loyalty": int(contract["loyalty"]),
		"treasury_balance": get_faction_treasury(str(contract["faction_id"]))
	}
	if not idempotency_key.is_empty():
		_store_idempotency(idempotency_key, result)
	return result


func adjust_loyalty(contract_id: String, delta: int, reason: String = "", ts: int = 0) -> Dictionary:
	if not contracts.has(contract_id):
		return {"ok": false, "error": "unknown_contract"}
	var contract: Dictionary = contracts[contract_id]
	var prev_loyalty: int = int(contract.get("loyalty", LOYALTY_DEFAULT))
	var next_loyalty: int = clampi(prev_loyalty + delta, LOYALTY_MIN, LOYALTY_MAX)
	contract["loyalty"] = next_loyalty
	contract["updated_ts"] = ts
	var mutinied = false
	if str(contract.get("status", "")) == STATUS_ACTIVE and next_loyalty <= MUTINY_THRESHOLD:
		mutinied = true
		contract["status"] = STATUS_MUTINIED
		_release_escrow_to_company(contract, "mutiny_breach_settlement", "", ts, "")
	return {
		"ok": true,
		"contract_id": contract_id,
		"previous_loyalty": prev_loyalty,
		"loyalty": next_loyalty,
		"reason": reason,
		"status": str(contract["status"]),
		"mutinied": mutinied
	}


func get_total_value_conservation() -> Dictionary:
	var treasuries_total: int = 0
	for fid in faction_treasuries.keys():
		treasuries_total += int(faction_treasuries[fid])
	var wallets_total: int = 0
	for cid in companies.keys():
		wallets_total += int(companies[cid].get("wallet_balance", 0))
	var escrows_total: int = 0
	for ctr_id in contracts.keys():
		escrows_total += int(contracts[ctr_id].get("escrow_remaining", 0))
	return {
		"faction_treasuries_total": treasuries_total,
		"company_wallets_total": wallets_total,
		"escrows_total": escrows_total,
		"grand_total": treasuries_total + wallets_total + escrows_total,
		"burned_amount": 0
	}


func get_ui_snapshot(faction_id: String = "") -> Dictionary:
	var active_contracts: Array = []
	var closed_contracts: Array = []
	var keys = contracts.keys()
	keys.sort()
	for cid in keys:
		var c: Dictionary = contracts[cid]
		if not faction_id.is_empty() and str(c.get("faction_id", "")) != faction_id:
			continue
		var loyalty: int = int(c.get("loyalty", LOYALTY_DEFAULT))
		var band: String = "steadfast"
		if loyalty <= MUTINY_THRESHOLD:
			band = "mutinous"
		elif loyalty < 45:
			band = "wavering"
		elif loyalty < 75:
			band = "steady"
		var row = c.duplicate(true)
		row["loyalty_band"] = band
		if str(c.get("status", "")) == STATUS_ACTIVE:
			active_contracts.append(row)
		else:
			closed_contracts.append(row)

	return {
		"domain": FED_DOMAIN,
		"director_auto_run": DIRECTOR_AUTO_RUN_DEFAULT,
		"treasury_balance": get_faction_treasury(faction_id) if not faction_id.is_empty() else 0,
		"companies": list_companies(),
		"active_contracts": active_contracts,
		"closed_contracts": closed_contracts,
		"conservation": get_total_value_conservation(),
		"controls": {
			"kbm": {"hire": "Enter", "pay_wages": "P", "cancel": "Backspace"},
			"controller": {"hire": "A", "pay_wages": "X", "cancel": "B"}
		}
	}


func export_mercenary_event(event_type: String, data: Dictionary, actor_npub: String = "", idempotency_key: String = "", ts: int = 0) -> Dictionary:
	seq += 1
	var prev_id: String = last_event_id
	var event_id: String = "ev_%s_%d_%d" % [node_id, seq, _next_event_num]
	_next_event_num += 1
	last_event_id = event_id
	var idem: String = idempotency_key if not idempotency_key.is_empty() else "idem_%s" % event_id

	var envelope = {
		"seq": seq,
		"instance": instance_id,
		"ts": ts,
		"type": event_type,
		"prev": prev_id,
		"data": data.duplicate(true)
	}
	var tags: Array = [
		["d", FED_DOMAIN],
		["t", FED_TOPIC],
		["node", node_id],
		["idempotency-key", idem],
		["actor-npub", actor_npub]
	]
	return {
		"id": event_id,
		"kind": EVENT_KIND,
		"created_at": ts,
		"tags": tags,
		"content": JSON.stringify(envelope)
	}


func import_mercenary_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != EVENT_KIND:
		return {"ok": false, "error": "invalid_event_kind"}

	var event_id: String = str(event.get("id", ""))
	if event_id.is_empty():
		return {"ok": false, "error": "missing_event_id"}
	if applied_event_set.has(event_id):
		return {"ok": true, "applied": false, "reason": "duplicate_event_id"}

	var tag_map = _parse_tags(event.get("tags", []))
	if str(tag_map.get("d", "")) != FED_DOMAIN:
		return {"ok": false, "error": "invalid_domain_tag"}
	if str(tag_map.get("t", "")) != FED_TOPIC:
		return {"ok": false, "error": "invalid_topic_tag"}
	var ev_node: String = str(tag_map.get("node", ""))
	if ev_node.is_empty():
		return {"ok": false, "error": "missing_node_tag"}
	var idem: String = str(tag_map.get("idempotency-key", ""))
	var actor_npub: String = str(tag_map.get("actor-npub", ""))

	var raw_content: Variant = event.get("content", "")
	var envelope: Dictionary = {}
	if typeof(raw_content) == TYPE_DICTIONARY:
		envelope = raw_content
	else:
		var parsed: Variant = JSON.parse_string(str(raw_content))
		if typeof(parsed) != TYPE_DICTIONARY:
			return {"ok": false, "error": "invalid_envelope_json"}
		envelope = parsed

	for req_key in ["seq", "instance", "ts", "type", "prev", "data"]:
		if not envelope.has(req_key):
			return {"ok": false, "error": "missing_envelope_field", "field": req_key}

	var ev_seq: int = int(envelope["seq"])
	var ev_ts: int = int(envelope["ts"])
	var ev_type: String = str(envelope["type"])
	var data: Dictionary = envelope["data"] if typeof(envelope["data"]) == TYPE_DICTIONARY else {}

	var entity_key: String = _entity_key_for_event(ev_type, data, event_id)
	var candidate = {"seq": ev_seq, "ts": ev_ts, "node_id": ev_node, "id": event_id}
	if lww_cursor.has(entity_key) and not _is_lww_newer(candidate, lww_cursor[entity_key]):
		_remember_event_id(event_id)
		return {"ok": true, "applied": false, "reason": "lww_older", "entity_key": entity_key}

	var apply_res: Dictionary = {"ok": true}
	if ev_type == "company_register":
		apply_res = register_company(data, actor_npub, ev_ts)
	elif ev_type == "treasury_set":
		apply_res = set_faction_treasury(str(data.get("faction_id", "")), int(data.get("balance", 0)))
	elif ev_type == "contract_create":
		apply_res = create_contract(data, actor_npub, idem, ev_ts)
	elif ev_type == "wage_pay":
		apply_res = pay_wages(str(data.get("contract_id", "")), int(data.get("days", 1)), actor_npub, idem, ev_ts)
	elif ev_type == "contract_cancel":
		apply_res = cancel_contract(str(data.get("contract_id", "")), actor_npub, idem, ev_ts)
	elif ev_type == "loyalty_adjust":
		apply_res = adjust_loyalty(str(data.get("contract_id", "")), int(data.get("delta", 0)), str(data.get("reason", "")), ev_ts)
	else:
		return {"ok": false, "error": "unknown_event_type", "type": ev_type}

	if not bool(apply_res.get("ok", false)):
		return {"ok": false, "error": "apply_failed", "detail": apply_res}

	lww_cursor[entity_key] = candidate
	_remember_event_id(event_id)
	if ev_seq > seq:
		seq = ev_seq
	last_event_id = event_id
	return {"ok": true, "applied": true, "entity_key": entity_key, "result": apply_res}


func to_dict() -> Dictionary:
	return {
		"node_id": node_id,
		"instance_id": instance_id,
		"seq": seq,
		"last_event_id": last_event_id,
		"companies": companies.duplicate(true),
		"faction_treasuries": faction_treasuries.duplicate(true),
		"contracts": contracts.duplicate(true),
		"ledger": ledger.duplicate(true),
		"applied_event_ids": applied_event_ids.duplicate(true),
		"applied_idempotency_keys": applied_idempotency_keys.duplicate(true),
		"lww_cursor": lww_cursor.duplicate(true),
		"_next_contract_num": _next_contract_num,
		"_next_event_num": _next_event_num
	}


func from_dict(data: Dictionary) -> void:
	node_id = str(data.get("node_id", DEFAULT_NODE_ID))
	instance_id = str(data.get("instance_id", "default"))
	seq = int(data.get("seq", 0))
	last_event_id = str(data.get("last_event_id", ""))
	companies = (data.get("companies", {}) as Dictionary).duplicate(true)
	faction_treasuries = (data.get("faction_treasuries", {}) as Dictionary).duplicate(true)
	contracts = (data.get("contracts", {}) as Dictionary).duplicate(true)
	ledger = (data.get("ledger", []) as Array).duplicate(true)
	applied_event_ids = (data.get("applied_event_ids", []) as Array).duplicate(true)
	applied_event_set.clear()
	for eid in applied_event_ids:
		applied_event_set[str(eid)] = true
	applied_idempotency_keys = (data.get("applied_idempotency_keys", {}) as Dictionary).duplicate(true)
	lww_cursor = (data.get("lww_cursor", {}) as Dictionary).duplicate(true)
	_next_contract_num = int(data.get("_next_contract_num", 1))
	_next_event_num = int(data.get("_next_event_num", 1))


func _apply_missed_pay(contract: Dictionary, actor_npub: String, ts: int, idempotency_key: String) -> Dictionary:
	contract["loyalty"] = clampi(int(contract["loyalty"]) - LOYALTY_DROP_ON_MISSED_PAY, LOYALTY_MIN, LOYALTY_MAX)
	contract["updated_ts"] = ts
	var mutinied = false
	var settled_to = ""
	var settled_amt = 0
	if int(contract["loyalty"]) <= MUTINY_THRESHOLD and str(contract["status"]) == STATUS_ACTIVE:
		contract["status"] = STATUS_MUTINIED
		mutinied = true
		settled_amt = _release_escrow_to_company(contract, "mutiny_breach_settlement", actor_npub, ts, idempotency_key)
		settled_to = "company:" + str(contract["company_id"])
	return {"mutinied": mutinied, "escrow_settled_to": settled_to, "escrow_settled_amount": settled_amt}


func _refund_escrow_to_faction(contract: Dictionary, reason: String, actor_npub: String, ts: int, idempotency_key: String) -> int:
	var remaining: int = int(contract.get("escrow_remaining", 0))
	if remaining <= 0:
		return 0
	var faction_id: String = str(contract["faction_id"])
	var contract_id: String = str(contract["contract_id"])
	faction_treasuries[faction_id] = get_faction_treasury(faction_id) + remaining
	contract["escrow_remaining"] = 0
	_record_transfer(
		idempotency_key + "_refund" if not idempotency_key.is_empty() else "refund_" + contract_id,
		"escrow:" + contract_id,
		"faction:" + faction_id,
		remaining,
		reason,
		contract_id,
		ts,
		actor_npub
	)
	return remaining


func _release_escrow_to_company(contract: Dictionary, reason: String, actor_npub: String, ts: int, idempotency_key: String) -> int:
	var remaining: int = int(contract.get("escrow_remaining", 0))
	if remaining <= 0:
		return 0
	var company_id: String = str(contract["company_id"])
	var contract_id: String = str(contract["contract_id"])
	if companies.has(company_id):
		companies[company_id]["wallet_balance"] = int(companies[company_id]["wallet_balance"]) + remaining
		contract["escrow_remaining"] = 0
		_record_transfer(
			idempotency_key + "_breach" if not idempotency_key.is_empty() else "breach_" + contract_id,
			"escrow:" + contract_id,
			"company:" + company_id,
			remaining,
			reason,
			contract_id,
			ts,
			actor_npub
		)
		return remaining
	return _refund_escrow_to_faction(contract, "fallback_faction_refund", actor_npub, ts, idempotency_key)


func _record_transfer(idempotency_key: String, from_acct: String, to_acct: String, amount: int, reason: String, contract_id: String, ts: int, actor_npub: String) -> void:
	ledger.append({
		"idempotency_key": idempotency_key,
		"from_account": from_acct,
		"to_account": to_acct,
		"amount": amount,
		"reason": reason,
		"contract_id": contract_id,
		"ts": ts,
		"actor_npub": actor_npub
	})


func _remember_event_id(event_id: String) -> void:
	if applied_event_set.has(event_id):
		return
	applied_event_ids.append(event_id)
	applied_event_set[event_id] = true
	while applied_event_ids.size() > MAX_APPLIED_IDS:
		var evicted: String = str(applied_event_ids.pop_front())
		applied_event_set.erase(evicted)


func _store_idempotency(key: String, result: Dictionary) -> void:
	applied_idempotency_keys[key] = result.duplicate(true)
	if applied_idempotency_keys.size() > MAX_APPLIED_IDS:
		var oldest = str(applied_idempotency_keys.keys()[0])
		applied_idempotency_keys.erase(oldest)


func _parse_tags(tags_raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if typeof(tags_raw) != TYPE_ARRAY:
		return out
	for pair in tags_raw:
		if typeof(pair) == TYPE_ARRAY and pair.size() >= 2:
			out[str(pair[0])] = str(pair[1])
	return out


func _entity_key_for_event(ev_type: String, data: Dictionary, fallback_id: String) -> String:
	if data.has("contract_id"):
		return "contract:" + str(data["contract_id"])
	if data.has("company_id"):
		return "company:" + str(data["company_id"])
	if data.has("faction_id"):
		return "faction:" + str(data["faction_id"])
	return ev_type + ":" + fallback_id


func _is_lww_newer(candidate: Dictionary, current: Dictionary) -> bool:
	var c_seq = int(candidate.get("seq", 0))
	var cur_seq = int(current.get("seq", 0))
	if c_seq != cur_seq:
		return c_seq > cur_seq
	var c_ts = int(candidate.get("ts", 0))
	var cur_ts = int(current.get("ts", 0))
	if c_ts != cur_ts:
		return c_ts > cur_ts
	var c_node = str(candidate.get("node_id", ""))
	var cur_node = str(current.get("node_id", ""))
	if c_node != cur_node:
		return c_node > cur_node
	return str(candidate.get("id", "")) > str(current.get("id", ""))


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/mercenaries.gd")
	var m = _script.new("argutara", "test_inst")

	if int(m.EVENT_KIND) != 30078:
		errors.append("EVENT_KIND must be 30078")
	if int(m.MAX_APPLIED_IDS) != 8192:
		errors.append("MAX_APPLIED_IDS must be 8192")
	if bool(m.DIRECTOR_AUTO_RUN_DEFAULT) != false:
		errors.append("DIRECTOR_AUTO_RUN_DEFAULT must be false")

	m.seed_default_companies("npub1seed", 10)
	if m.list_companies().size() < 4:
		errors.append("Expected 4 default mercenary companies")

	m.set_faction_treasury("emberdeep_guild", 500)
	var before_total = int(m.get_total_value_conservation()["grand_total"])

	# Create contract with escrow retainer.
	var c_res: Dictionary = m.create_contract({
		"contract_id": "ctr_test_1",
		"company_id": "ironwatch_co",
		"faction_id": "emberdeep_guild",
		"role": "guard",
		"duration_days": 3,
		"daily_wage": 50,
		"escrow_retainer": 100
	}, "npub1lord", "idem_ctr_1", 20)
	if not bool(c_res.get("ok", false)):
		errors.append("Contract creation failed")
	if m.get_faction_treasury("emberdeep_guild") != 400:
		errors.append("Escrow retainer not locked from treasury")

	# Duplicate create_contract with same idempotency key must not double-lock.
	var c_dup: Dictionary = m.create_contract({
		"contract_id": "ctr_test_1",
		"company_id": "ironwatch_co",
		"faction_id": "emberdeep_guild",
		"role": "guard",
		"duration_days": 3,
		"daily_wage": 50,
		"escrow_retainer": 100
	}, "npub1lord", "idem_ctr_1", 21)
	if not bool(c_dup.get("duplicate", false)):
		errors.append("Duplicate contract idempotency key not detected")

	# Pay 1 day wage + idempotency replay.
	var p_res: Dictionary = m.pay_wages("ctr_test_1", 1, "npub1lord", "idem_pay_1", 30)
	if not bool(p_res.get("ok", false)):
		errors.append("Wage payment failed")
	var p_dup: Dictionary = m.pay_wages("ctr_test_1", 1, "npub1lord", "idem_pay_1", 31)
	if not bool(p_dup.get("duplicate", false)):
		errors.append("Wage payment idempotency replay not detected")
	if m.get_company_wallet("ironwatch_co") != 50:
		errors.append("Company wallet should equal 50 after single day pay")
	if int(m.get_total_value_conservation()["grand_total"]) != before_total:
		errors.append("No-burn invariant violated after wage payment")

	# Cancel refunds remaining escrow losslessly back to treasury.
	var x_res: Dictionary = m.cancel_contract("ctr_test_1", "npub1lord", "idem_cancel_1", 40)
	if not bool(x_res.get("ok", false)) or int(x_res.get("escrow_refunded", 0)) != 100:
		errors.append("Cancel did not refund full escrow")
	if int(m.get_total_value_conservation()["grand_total"]) != before_total:
		errors.append("No-burn invariant violated after cancel refund")

	# Missed pay drops loyalty and triggers mutiny threshold.
	m.set_faction_treasury("hollow_band", 10)
	m.create_contract({
		"contract_id": "ctr_mutiny",
		"company_id": "hollow_road_wardens",
		"faction_id": "hollow_band",
		"role": "escort",
		"duration_days": 5,
		"daily_wage": 20,
		"escrow_retainer": 10
	}, "npub1band", "idem_mut_1", 50)
	var mut_hit = false
	for i in range(4):
		var fail_p: Dictionary = m.pay_wages("ctr_mutiny", 1, "npub1band", "", 60 + i)
		if bool(fail_p.get("ok", false)):
			errors.append("Expected insufficient_treasury rejection")
		if str(fail_p.get("status", "")) == "mutinied":
			mut_hit = true
			break
	if not mut_hit:
		errors.append("Repeated missed pay should trigger mutiny")

	# Federation export / import + LWW test.
	var peer = _script.new("vanilla", "test_inst")
	peer.seed_default_companies("npub1seed", 10)
	var ev: Dictionary = m.export_mercenary_event("treasury_set", {"faction_id": "emberdeep_guild", "balance": 999}, "npub1lord", "idem_ev_1", 100)
	var imp: Dictionary = peer.import_mercenary_event(ev)
	if not bool(imp.get("ok", false)) or not bool(imp.get("applied", false)):
		errors.append("Federation import failed")
	if peer.get_faction_treasury("emberdeep_guild") != 999:
		errors.append("Federation treasury sync mismatch")
	var older_ev: Dictionary = {
		"id": "ev_old_1",
		"kind": 30078,
		"created_at": 50,
		"tags": [["d", "argutara-mercenaries"], ["t", "argutus-fed"], ["node", "hybrid"], ["idempotency-key", "idem_old"], ["actor-npub", "npub1old"]],
		"content": JSON.stringify({"seq": 0, "instance": "test_inst", "ts": 50, "type": "treasury_set", "prev": "", "data": {"faction_id": "emberdeep_guild", "balance": 1}})
	}
	var imp_old: Dictionary = peer.import_mercenary_event(older_ev)
	if bool(imp_old.get("applied", true)):
		errors.append("LWW should reject older event")

	# Persistence roundtrip.
	var saved: Dictionary = m.to_dict()
	var restored = _script.new()
	restored.from_dict(saved)
	if restored.get_company_wallet("ironwatch_co") != 50:
		errors.append("from_dict restore mismatch")

	# UI snapshot.
	var snap: Dictionary = m.get_ui_snapshot("emberdeep_guild")
	if not snap.has("active_contracts") or bool(snap.get("director_auto_run", true)) != false:
		errors.append("UI snapshot missing required fields")

	return errors
