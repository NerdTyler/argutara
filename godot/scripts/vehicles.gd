class_name Vehicles
extends RefCounted
## Multiblock vehicle specs, crew roles, hull damage & lossless cargo recovery
## (Round 8, Lane 1): standalone, main.gd-free module on contrib/gemini/vehicles.
##
## Covers: skiff_boat, longship, cargo_wagon, ash_cart, ember_airship, ironclad_barge.
## - Structural failure disables movement rather than deleting cargo (lossless recovery).
## - Repair costs strictly route to a valid recipient wallet/treasury (no burned coins).
## - Federation sync-serializable (kind 30078, d=argutara-vehicles, MAX_APPLIED_IDS := 8192).
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "vehicles"

const CREW_ROLES := ["helm", "gunner", "engineer", "navigator", "passenger"]

const VEHICLE_SPECS := {
	"skiff_boat": {
		"name": "Skiff Boat",
		"domain": "water",
		"size": Vector3i(3, 2, 5),
		"core_blocks": {"helm": 1, "hull_plank": 6},
		"max_hull": 100,
		"max_crew": 2,
		"cargo_slots": 6,
		"repair_coin_per_hp": 1,
		"speed_mps": 6.5,
	},
	"longship": {
		"name": "Realm Longship",
		"domain": "water",
		"size": Vector3i(5, 4, 13),
		"core_blocks": {"helm": 1, "mast": 1, "hull_plank": 18},
		"max_hull": 260,
		"max_crew": 8,
		"cargo_slots": 20,
		"repair_coin_per_hp": 2,
		"speed_mps": 8.0,
	},
	"cargo_wagon": {
		"name": "Cargo Wagon",
		"domain": "land",
		"size": Vector3i(3, 3, 6),
		"core_blocks": {"helm": 1, "axle": 2, "wheel": 4},
		"max_hull": 120,
		"max_crew": 3,
		"cargo_slots": 16,
		"repair_coin_per_hp": 1,
		"speed_mps": 4.8,
	},
	"ash_cart": {
		"name": "Ashland Cart",
		"domain": "land",
		"size": Vector3i(2, 2, 4),
		"core_blocks": {"helm": 1, "wheel": 2},
		"max_hull": 80,
		"max_crew": 2,
		"cargo_slots": 10,
		"repair_coin_per_hp": 1,
		"speed_mps": 5.5,
	},
	"ember_airship": {
		"name": "Ember Airship",
		"domain": "air",
		"size": Vector3i(7, 8, 17),
		"core_blocks": {"helm": 1, "ember_engine": 2, "ballast": 4, "hull_plank": 24},
		"max_hull": 340,
		"max_crew": 10,
		"cargo_slots": 24,
		"repair_coin_per_hp": 3,
		"speed_mps": 10.5,
	},
	"ironclad_barge": {
		"name": "Ironclad Barge",
		"domain": "water",
		"size": Vector3i(7, 5, 19),
		"core_blocks": {"helm": 1, "ember_engine": 1, "iron_plate": 20},
		"max_hull": 500,
		"max_crew": 12,
		"cargo_slots": 36,
		"repair_coin_per_hp": 3,
		"speed_mps": 5.0,
	},
}

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Active vehicles keyed by vehicle_id -> Dictionary.
var vehicles: Dictionary = {}

## Claimable recovered cargo escrow keyed by owner_npub -> Dictionary(item_id -> int).
var cargo_escrow: Dictionary = {}

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}
var _next_id: int = 1


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

static func _compare_version(a: Dictionary, b: Dictionary) -> int:
	var seq_a = int(a.get("seq", -1))
	var seq_b = int(b.get("seq", -1))
	if seq_a != seq_b:
		return 1 if seq_a > seq_b else -1
	var ts_a = int(a.get("ts", -1))
	var ts_b = int(b.get("ts", -1))
	if ts_a != ts_b:
		return 1 if ts_a > ts_b else -1
	var node_a = str(a.get("node_id", ""))
	var node_b = str(b.get("node_id", ""))
	if node_a != node_b:
		return 1 if node_a > node_b else -1
	var id_a = str(a.get("id", ""))
	var id_b = str(b.get("id", ""))
	if id_a != id_b:
		return 1 if id_a > id_b else -1
	return 0


func has_applied(event_id: String) -> bool:
	return _applied_set.has(event_id)


func _record_applied(event_id: String) -> void:
	if event_id.is_empty() or _applied_set.has(event_id):
		return
	_applied_set[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest = str(_applied_order.pop_front())
		_applied_set.erase(oldest)


static func repair_cost(spec_id: String, missing_hp: int) -> int:
	if not VEHICLE_SPECS.has(spec_id) or missing_hp <= 0:
		return 0
	return missing_hp * int((VEHICLE_SPECS[spec_id] as Dictionary)["repair_coin_per_hp"])


# ---------------------------------------------------------------------------
# Vehicle creation, crew assignment, damage, lossless recovery & repair
# ---------------------------------------------------------------------------

func register_vehicle(
		spec_id: String,
		owner_npub: String,
		pos: Vector3i,
		opts: Dictionary = {}) -> Dictionary:
	var sk = spec_id.strip_edges().to_lower()
	if not VEHICLE_SPECS.has(sk):
		return {"ok": false, "reason": "unknown_spec"}
	var owner = owner_npub.strip_edges()
	if owner.is_empty():
		return {"ok": false, "reason": "empty_owner"}
	var spec: Dictionary = VEHICLE_SPECS[sk]
	var vid = str(opts.get("id", "veh:%d" % _next_id))
	_next_id += 1
	var rec = {
		"id": vid,
		"spec_id": sk,
		"name": str(opts.get("name", spec["name"])),
		"owner_npub": owner,
		"pos": pos,
		"hull": int(spec["max_hull"]),
		"max_hull": int(spec["max_hull"]),
		"disabled": false,
		"crew": {}, # npub -> role
		"cargo": {}, # item_id -> int
	}
	vehicles[vid] = rec
	return {"ok": true, "reason": "", "vehicle": rec.duplicate(true)}


func assign_crew(vehicle_id: String, npub: String, role: String) -> Dictionary:
	if not vehicles.has(vehicle_id):
		return {"ok": false, "reason": "vehicle_not_found"}
	var r = role.strip_edges().to_lower()
	if not CREW_ROLES.has(r):
		return {"ok": false, "reason": "invalid_role"}
	var v: Dictionary = vehicles[vehicle_id]
	var spec: Dictionary = VEHICLE_SPECS[str(v["spec_id"])]
	var crew: Dictionary = v["crew"]
	if not crew.has(npub) and crew.size() >= int(spec["max_crew"]):
		return {"ok": false, "reason": "crew_full"}
	crew[npub] = r
	return {"ok": true, "reason": "", "crew_count": crew.size()}


func load_cargo(vehicle_id: String, item_id: String, qty: int) -> Dictionary:
	if not vehicles.has(vehicle_id):
		return {"ok": false, "reason": "vehicle_not_found"}
	if qty <= 0 or item_id.strip_edges().is_empty():
		return {"ok": false, "reason": "invalid_cargo"}
	var v: Dictionary = vehicles[vehicle_id]
	var cargo: Dictionary = v["cargo"]
	var spec: Dictionary = VEHICLE_SPECS[str(v["spec_id"])]
	if not cargo.has(item_id) and cargo.size() >= int(spec["cargo_slots"]):
		return {"ok": false, "reason": "cargo_full"}
	cargo[item_id] = int(cargo.get(item_id, 0)) + qty
	return {"ok": true, "reason": "", "qty": int(cargo[item_id])}


## Structural failure disables the vehicle cleanly instead of destroying cargo.
func apply_damage(vehicle_id: String, amount: int) -> Dictionary:
	if not vehicles.has(vehicle_id):
		return {"ok": false, "reason": "vehicle_not_found"}
	if amount < 0:
		return {"ok": false, "reason": "invalid_damage"}
	var v: Dictionary = vehicles[vehicle_id]
	v["hull"] = maxi(0, int(v["hull"]) - amount)
	if int(v["hull"]) == 0:
		v["disabled"] = true
	return {"ok": true, "hull": int(v["hull"]), "disabled": bool(v["disabled"])}


func recover_cargo_to_escrow(vehicle_id: String) -> Dictionary:
	if not vehicles.has(vehicle_id):
		return {"ok": false, "reason": "vehicle_not_found"}
	var v: Dictionary = vehicles[vehicle_id]
	var owner = str(v["owner_npub"])
	var cargo: Dictionary = v["cargo"]
	if not cargo_escrow.has(owner):
		cargo_escrow[owner] = {}
	var bag: Dictionary = cargo_escrow[owner]
	var moved = 0
	for iid in cargo.keys():
		var q = int(cargo[iid])
		bag[str(iid)] = int(bag.get(str(iid), 0)) + q
		moved += q
	cargo.clear()
	return {"ok": true, "owner_npub": owner, "moved_count": moved}


func repair_vehicle(
		vehicle_id: String,
		payer_key: String,
		recipient_key: String,
		wallets: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	if not vehicles.has(vehicle_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "vehicle_not_found"}
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}
	var v: Dictionary = vehicles[vehicle_id]
	var missing = int(v["max_hull"]) - int(v["hull"])
	if missing <= 0:
		return {"ok": true, "status": STATUS_APPLIED, "cost": 0, "repaired": 0}
	var cost = repair_cost(str(v["spec_id"]), missing)
	if cost > 0:
		if recipient_key.is_empty() or not wallets.has(recipient_key):
			return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_repair_recipient"}
		if not wallets.has(payer_key):
			return {"ok": false, "status": STATUS_INVALID, "reason": "missing_payer_wallet"}
		if int(wallets[payer_key]) < cost:
			return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_funds"}
		wallets[payer_key] = int(wallets[payer_key]) - cost
		wallets[recipient_key] = int(wallets[recipient_key]) + cost
	v["hull"] = int(v["max_hull"])
	v["disabled"] = false
	if not idem.is_empty():
		_record_applied(idem)
	return {"ok": true, "status": STATUS_APPLIED, "cost": cost, "repaired": missing}


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_vehicle_event(opts: Dictionary = {}) -> Dictionary:
	var seq = int(opts.get("seq", _event_seq))
	if seq >= _event_seq:
		_event_seq = seq + 1
	var ts_ms = int(opts.get("ts", 0))
	var inst = str(opts.get("node_id", node_id))
	var actor = str(opts.get("actor_npub", node_pubkey))
	var prev_id = str(opts.get("prev", str(_last_version.get("id", ""))))
	var idem = str(opts.get("idempotency_key", "%s:%s:%d:%d" % [inst, DOMAIN, seq, ts_ms]))
	var inner = {
		"seq": seq,
		"instance": inst,
		"ts": ts_ms,
		"type": "VEHICLES_SYNC",
		"prev": prev_id,
		"data": {
			"domain": DOMAIN,
			"idempotency-key": idem,
			"actor-npub": actor,
			"payload": to_dict(),
		},
	}
	var content_json = JSON.stringify(inner)
	var eid = ("%s\n%d\n%s\n%d\n%s\n%s" % [DOMAIN, seq, inst, ts_ms, prev_id, content_json]).sha256_text()
	return {
		"id": eid,
		"pubkey": actor,
		"kind": KIND_APP_DATA,
		"created_at": int(ts_ms / 1000) if ts_ms > 0 else 0,
		"tags": [["d", "argutara-" + DOMAIN], ["t", "argutus-fed"], ["node", inst]],
		"content": content_json,
		"sig": str(opts.get("sig", "")),
	}


func import_vehicle_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != KIND_APP_DATA:
		return {"ok": false, "status": STATUS_INVALID, "reason": "wrong_kind"}
	var eid = str(event.get("id", "")).strip_edges()
	if eid.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_id"}
	if has_applied(eid):
		return {"ok": false, "status": STATUS_DUPLICATE, "event_id": eid}
	var parsed: Variant = JSON.parse_string(str(event.get("content", "")))
	if not (parsed is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_content_json"}
	var inner: Dictionary = parsed
	var data: Dictionary = inner.get("data", {})
	if str(data.get("domain", "")) != DOMAIN:
		return {"ok": false, "status": STATUS_INVALID, "reason": "wrong_domain"}
	var payload_v: Variant = data.get("payload", {})
	if not (payload_v is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_payload"}

	var candidate = {
		"seq": int(inner.get("seq", 0)),
		"ts": int(inner.get("ts", 0)),
		"node_id": str(inner.get("instance", "")),
		"id": eid,
	}
	if not _last_version.is_empty() and _compare_version(candidate, _last_version) <= 0:
		_record_applied(eid)
		return {"ok": false, "status": STATUS_STALE, "event_id": eid}
	var res = from_dict(payload_v)
	if not bool(res.get("ok", false)):
		return {"ok": false, "status": STATUS_INVALID, "reason": str(res.get("reason", "restore_failed"))}
	_last_version = candidate
	_record_applied(eid)
	return {"ok": true, "status": STATUS_APPLIED, "event_id": eid}


func build_vehicle_ui_snapshot(owner_npub: String) -> Dictionary:
	var rows: Array = []
	var idx = 0
	var keys = vehicles.keys()
	keys.sort()
	for vid in keys:
		var v: Dictionary = vehicles[vid]
		if str(v["owner_npub"]) != owner_npub:
			continue
		rows.append({
			"index": idx,
			"id": str(v["id"]),
			"name": str(v["name"]),
			"spec_id": str(v["spec_id"]),
			"hull": int(v["hull"]),
			"max_hull": int(v["max_hull"]),
			"disabled": bool(v["disabled"]),
			"crew_count": (v["crew"] as Dictionary).size(),
			"cargo_kinds": (v["cargo"] as Dictionary).size(),
		})
		idx += 1
	return {
		"ok": true,
		"owner_npub": owner_npub,
		"node_id": node_id,
		"initial_focus_index": 0 if not rows.is_empty() else -1,
		"controls": {"confirm": "inspect", "alt": "repair", "back": "close"},
		"rows": rows,
	}


func to_dict() -> Dictionary:
	var v_out = {}
	for vid in vehicles.keys():
		var v: Dictionary = vehicles[vid]
		var p: Vector3i = v["pos"]
		var vc = v.duplicate(true)
		vc["pos"] = [p.x, p.y, p.z]
		v_out[str(vid)] = vc
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"vehicles": v_out,
		"cargo_escrow": cargo_escrow.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
		"next_id": _next_id,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	vehicles.clear()
	var v_in: Dictionary = data.get("vehicles", {})
	for vid in v_in.keys():
		var vc: Dictionary = (v_in[vid] as Dictionary).duplicate(true)
		var pa: Array = vc["pos"]
		vc["pos"] = Vector3i(int(pa[0]), int(pa[1]), int(pa[2]))
		vehicles[str(vid)] = vc
	cargo_escrow = (data.get("cargo_escrow", {}) as Dictionary).duplicate(true)
	_applied_order.clear()
	_applied_set.clear()
	for eid in data.get("applied_order", []):
		_record_applied(str(eid))
	_event_seq = maxi(1, int(data.get("event_seq", 1)))
	_next_id = maxi(1, int(data.get("next_id", 1)))
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------------------
# Selftest — uses load() + untyped vars (NO ClassName.new() trap in 4.8!)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures = []
	var _script = load("res://scripts/vehicles.gd")
	var vh = _script.new()
	vh.node_id = "argutara"
	_expect(failures, not vh.director_enabled, "director_enabled must default false")
	_expect(failures, VEHICLE_SPECS.size() == 6, "must define 6 vehicle specs")

	var reg = vh.register_vehicle("ember_airship", "npub1cap", Vector3i(0, 80, 0))
	_expect(failures, bool(reg["ok"]), "register ember_airship failed")
	var vid = str(reg["vehicle"]["id"])
	_expect(failures, bool(vh.assign_crew(vid, "npub1cap", "helm")["ok"]), "assign helm failed")
	_expect(failures, bool(vh.load_cargo(vid, "item:embersteel_ingot", 5)["ok"]), "load cargo failed")

	# Structural failure disables rather than deleting cargo
	var dmg = vh.apply_damage(vid, 999)
	_expect(failures, int(dmg["hull"]) == 0 and bool(dmg["disabled"]), "0 hull must disable vehicle")
	var rec = vh.recover_cargo_to_escrow(vid)
	_expect(failures, int(rec["moved_count"]) == 5 and int(vh.cargo_escrow["npub1cap"]["item:embersteel_ingot"]) == 5,
		"lossless cargo recovery mismatch")

	# Repair no-burn guard & idempotency
	var wallets = {"npub1cap": 2000, "smith:dock": 0}
	_expect(failures, str(vh.repair_vehicle(vid, "npub1cap", "", wallets)["status"]) == STATUS_REJECTED_BURN,
		"missing repair recipient must reject (no burn)")
	var rep = vh.repair_vehicle(vid, "npub1cap", "smith:dock", wallets, {"idempotency_key": "rep:1"})
	_expect(failures, bool(rep["ok"]) and int(rep["cost"]) == 1020 and int(wallets["smith:dock"]) == 1020,
		"repair math mismatch")
	_expect(failures, str(vh.repair_vehicle(vid, "npub1cap", "smith:dock", wallets, {"idempotency_key": "rep:1"})["status"]) == STATUS_DUPLICATE,
		"duplicate repair key must drop")

	# Federation export/import & LWW
	var ev = vh.export_vehicle_event({"seq": 2, "ts": 1000, "node_id": "argutara"})
	var vh2 = _script.new()
	_expect(failures, str(vh2.import_vehicle_event(ev)["status"]) == STATUS_APPLIED, "import failed")
	_expect(failures, str(vh2.import_vehicle_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate must drop")
	var parsed = JSON.parse_string(JSON.stringify(vh2.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
