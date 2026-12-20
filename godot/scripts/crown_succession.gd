class_name CrownSuccession
extends RefCounted
## Monarchy rules, succession laws, coronation & regency (Round 5, Lane 2):
## standalone, main.gd-free module on branch contrib/gemini/crown-succession.
##
## Conventions:
## - Succession laws: primogeniture, elective, seniority, merit.
## - Outer Nostr envelope: {id, pubkey, kind: 30078, created_at, tags, content, sig}
##   tags: [["d", "argutara-crown"], ["t", "argutus-fed"], ["node", node_id]]
## - Bounded dedup cursor: MAX_APPLIED_IDS := 8192 (FIFO eviction).
## - LWW conflict resolution: seq > ts > node_id > id.
## - No burned money: optional coronation fee routes to a valid realm treasury
##   or rejects cleanly (STATUS_REJECTED_BURN).
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "crown"

const LAWS := ["primogeniture", "elective", "seniority", "merit"]
const ADULT_AGE := 18

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Crowns keyed by realm_id -> Dictionary.
var crowns: Dictionary = {}

## Claimant disputes keyed by dispute_id -> Dictionary.
var disputes: Dictionary = {}

## Append-only ledger matching ArgutusSystems.ledger shape.
var ledger: Array = []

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


func applied_count() -> int:
	return _applied_order.size()


func _record_applied(event_id: String) -> void:
	if event_id.is_empty() or _applied_set.has(event_id):
		return
	_applied_set[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest = str(_applied_order.pop_front())
		_applied_set.erase(oldest)


func _append_ledger(from_key: String, to_key: String, amount: int, reason: String) -> void:
	ledger.append({"from": from_key, "to": to_key, "amount": amount, "reason": reason})


func _mint_id(prefix: String) -> String:
	var out = "%s:%d" % [prefix, _next_id]
	_next_id += 1
	return out


# ---------------------------------------------------------------------------
# Crown creation, laws & ordered heir ranking
# ---------------------------------------------------------------------------

func register_crown(realm_id: String, monarch_npub: String, law: String = "primogeniture", opts: Dictionary = {}) -> Dictionary:
	var rid = realm_id.strip_edges()
	var lk = law.strip_edges().to_lower()
	if rid.is_empty():
		return {"ok": false, "reason": "empty_realm"}
	if not LAWS.has(lk):
		return {"ok": false, "reason": "invalid_law"}
	if crowns.has(rid):
		return {"ok": false, "reason": "duplicate_realm"}
	var rec = {
		"realm_id": rid,
		"monarch_npub": monarch_npub.strip_edges(),
		"regent_npub": str(opts.get("regent_npub", "")).strip_edges(),
		"law": lk,
		"heirs": [], # Array of {npub, birth_order, age, votes, merit, eligible, present}
		"coronated_count": 1 if not monarch_npub.strip_edges().is_empty() else 0,
		"in_regency": false,
	}
	crowns[rid] = rec
	return {"ok": true, "reason": "", "crown": rec.duplicate(true)}


func set_law(realm_id: String, new_law: String) -> Dictionary:
	if not crowns.has(realm_id):
		return {"ok": false, "reason": "realm_not_found"}
	var lk = new_law.strip_edges().to_lower()
	if not LAWS.has(lk):
		return {"ok": false, "reason": "invalid_law"}
	crowns[realm_id]["law"] = lk
	return {"ok": true, "reason": "", "law": lk}


func add_heir(realm_id: String, npub: String, opts: Dictionary = {}) -> Dictionary:
	if not crowns.has(realm_id):
		return {"ok": false, "reason": "realm_not_found"}
	var key = npub.strip_edges()
	if key.is_empty():
		return {"ok": false, "reason": "empty_npub"}
	var heirs: Array = crowns[realm_id]["heirs"]
	for h in heirs:
		if str(h["npub"]) == key:
			return {"ok": false, "reason": "duplicate_heir"}
	var rec = {
		"npub": key,
		"birth_order": int(opts.get("birth_order", heirs.size() + 1)),
		"age": int(opts.get("age", 25)),
		"votes": int(opts.get("votes", 0)),
		"merit": int(opts.get("merit", 0)),
		"eligible": bool(opts.get("eligible", true)),
		"present": bool(opts.get("present", true)),
	}
	heirs.append(rec)
	return {"ok": true, "reason": "", "heir": rec.duplicate(true)}


func ordered_heirs(realm_id: String) -> Array:
	if not crowns.has(realm_id):
		return []
	var c: Dictionary = crowns[realm_id]
	var law = str(c["law"])
	var list: Array = []
	for h in c["heirs"]:
		if bool(h.get("eligible", true)):
			list.append((h as Dictionary).duplicate(true))
	list.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if law == "primogeniture":
			if int(a["birth_order"]) != int(b["birth_order"]):
				return int(a["birth_order"]) < int(b["birth_order"])
		elif law == "elective":
			if int(a["votes"]) != int(b["votes"]):
				return int(a["votes"]) > int(b["votes"])
		elif law == "seniority":
			if int(a["age"]) != int(b["age"]):
				return int(a["age"]) > int(b["age"])
		elif law == "merit":
			if int(a["merit"]) != int(b["merit"]):
				return int(a["merit"]) > int(b["merit"])
		return str(a["npub"]) < str(b["npub"])
	)
	return list


# ---------------------------------------------------------------------------
# Coronation (no burned money), regency fallback, abdication & disputes
# ---------------------------------------------------------------------------

func coronate(
		realm_id: String,
		candidate_npub: String,
		factions: Dictionary,
		wallets: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	if not crowns.has(realm_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "realm_not_found"}
	var cand = candidate_npub.strip_edges()
	if cand.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "empty_candidate"}
	var fee = maxi(0, int(opts.get("fee", 0)))
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}

	if fee > 0:
		if not wallets.has(cand):
			return {"ok": false, "status": STATUS_INVALID, "reason": "missing_candidate_wallet"}
		if not (factions.has(realm_id) and (factions[realm_id] as Dictionary).has("treasury")):
			return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_realm_treasury"}
		if int(wallets[cand]) < fee:
			return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_funds"}
		wallets[cand] = int(wallets[cand]) - fee
		factions[realm_id]["treasury"] = int(factions[realm_id]["treasury"]) + fee
		_append_ledger(cand, "faction:" + realm_id, fee, "coronation fee %s" % realm_id)

	var c: Dictionary = crowns[realm_id]
	c["monarch_npub"] = cand
	c["in_regency"] = false
	c["coronated_count"] = int(c["coronated_count"]) + 1
	if not idem.is_empty():
		_record_applied(idem)
	return {"ok": true, "status": STATUS_APPLIED, "monarch_npub": cand, "fee": fee}


func abdicate(realm_id: String, actor_npub: String) -> Dictionary:
	if not crowns.has(realm_id):
		return {"ok": false, "reason": "realm_not_found"}
	var c: Dictionary = crowns[realm_id]
	if str(c["monarch_npub"]) != actor_npub:
		return {"ok": false, "reason": "not_monarch"}
	var ranked = ordered_heirs(realm_id)
	if ranked.is_empty():
		c["monarch_npub"] = ""
		c["in_regency"] = true
		return {"ok": true, "reason": "no_heir_regency", "in_regency": true, "ruler": str(c["regent_npub"])}
	var top: Dictionary = ranked[0]
	var needs_regency = (int(top["age"]) < ADULT_AGE) or (not bool(top["present"]))
	c["monarch_npub"] = str(top["npub"])
	c["in_regency"] = needs_regency
	return {
		"ok": true,
		"reason": "regency" if needs_regency else "succeeded",
		"in_regency": needs_regency,
		"monarch_npub": str(top["npub"]),
		"ruler": str(c["regent_npub"]) if needs_regency else str(top["npub"]),
	}


func file_dispute(realm_id: String, claimant_npub: String, reason: String = "claim") -> Dictionary:
	if not crowns.has(realm_id):
		return {"ok": false, "reason": "realm_not_found"}
	var cl = claimant_npub.strip_edges()
	if cl.is_empty():
		return {"ok": false, "reason": "empty_claimant"}
	var did = _mint_id("disp")
	var rec = {
		"id": did,
		"realm_id": realm_id,
		"claimant_npub": cl,
		"reason": reason,
		"status": "open",
	}
	disputes[did] = rec
	return {"ok": true, "reason": "", "dispute": rec.duplicate(true)}


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_crown_event(opts: Dictionary = {}) -> Dictionary:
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
		"type": "CROWN_SYNC",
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
		"tags": [
			["d", "argutara-" + DOMAIN],
			["t", "argutus-fed"],
			["node", inst],
		],
		"content": content_json,
		"sig": str(opts.get("sig", "")),
	}


func import_crown_event(event: Dictionary) -> Dictionary:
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


# ---------------------------------------------------------------------------
# UI snapshot & JSON-safe serialization
# ---------------------------------------------------------------------------

func build_crown_ui_snapshot(realm_id: String) -> Dictionary:
	if not crowns.has(realm_id):
		return {"ok": false, "reason": "realm_not_found"}
	var c: Dictionary = crowns[realm_id]
	var ranked = ordered_heirs(realm_id)
	var rows: Array = []
	for i in range(ranked.size()):
		var h: Dictionary = ranked[i]
		rows.append({
			"index": i,
			"npub": str(h["npub"]),
			"age": int(h["age"]),
			"birth_order": int(h["birth_order"]),
			"votes": int(h["votes"]),
			"merit": int(h["merit"]),
			"present": bool(h["present"]),
		})
	return {
		"ok": true,
		"realm_id": realm_id,
		"monarch_npub": str(c["monarch_npub"]),
		"regent_npub": str(c["regent_npub"]),
		"in_regency": bool(c["in_regency"]),
		"law": str(c["law"]),
		"node_id": node_id,
		"initial_focus_index": 0 if not rows.is_empty() else -1,
		"controls": {"confirm": "inspect_heir", "alt": "change_law", "back": "close"},
		"rows": rows,
	}


func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"crowns": crowns.duplicate(true),
		"disputes": disputes.duplicate(true),
		"ledger": ledger.duplicate(true),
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
	if data.get("crowns", {}) is Dictionary:
		crowns = (data["crowns"] as Dictionary).duplicate(true)
	if data.get("disputes", {}) is Dictionary:
		disputes = (data["disputes"] as Dictionary).duplicate(true)
	if data.get("ledger", []) is Array:
		ledger = (data["ledger"] as Array).duplicate(true)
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
	var _script = load("res://scripts/crown_succession.gd")
	var cs = _script.new()
	cs.node_id = "argutara"
	_expect(failures, not cs.director_enabled, "director_enabled must default false")

	# 1. Register crown & heirs across all 4 succession laws
	_expect(failures, bool(cs.register_crown("Argutus", "npub1king", "primogeniture", {"regent_npub": "npub1regent"})["ok"]),
		"register_crown failed")
	cs.add_heir("Argutus", "npub1young", {"birth_order": 1, "age": 12, "votes": 1, "merit": 20})
	cs.add_heir("Argutus", "npub1elder", {"birth_order": 2, "age": 40, "votes": 5, "merit": 50})
	cs.add_heir("Argutus", "npub1champ", {"birth_order": 3, "age": 28, "votes": 3, "merit": 90})

	_expect(failures, str(cs.ordered_heirs("Argutus")[0]["npub"]) == "npub1young", "primogeniture picks birth_order 1")
	cs.set_law("Argutus", "elective")
	_expect(failures, str(cs.ordered_heirs("Argutus")[0]["npub"]) == "npub1elder", "elective picks highest votes")
	cs.set_law("Argutus", "seniority")
	_expect(failures, str(cs.ordered_heirs("Argutus")[0]["npub"]) == "npub1elder", "seniority picks oldest")
	cs.set_law("Argutus", "merit")
	_expect(failures, str(cs.ordered_heirs("Argutus")[0]["npub"]) == "npub1champ", "merit picks highest merit")

	# 2. Abdication into regency when heir is underage
	cs.set_law("Argutus", "primogeniture")
	var ab = cs.abdicate("Argutus", "npub1king")
	_expect(failures, bool(ab["ok"]) and bool(ab["in_regency"]) and str(ab["ruler"]) == "npub1regent",
		"underage heir must trigger regency")

	# 3. Coronation fee no-burn guard & idempotency
	var wallets = {"npub1champ": 100}
	_expect(failures, str(cs.coronate("Argutus", "npub1champ", {}, wallets, {"fee": 40})["status"]) == STATUS_REJECTED_BURN,
		"missing realm treasury must reject coronation fee (no burn)")
	var factions = {"Argutus": {"treasury": 200}}
	var cor = cs.coronate("Argutus", "npub1champ", factions, wallets, {"fee": 40, "idempotency_key": "cor:1"})
	_expect(failures, bool(cor["ok"]) and int(wallets["npub1champ"]) == 60 and int(factions["Argutus"]["treasury"]) == 240,
		"coronation fee math mismatch")
	_expect(failures, str(cs.coronate("Argutus", "npub1champ", factions, wallets, {"fee": 40, "idempotency_key": "cor:1"})["status"]) == STATUS_DUPLICATE,
		"duplicate coronation key must drop")

	# 4. Federation export/import & LWW
	var ev = cs.export_crown_event({"seq": 3, "ts": 1000, "node_id": "argutara"})
	var cs2 = _script.new()
	_expect(failures, str(cs2.import_crown_event(ev)["status"]) == STATUS_APPLIED, "import crown event failed")
	_expect(failures, str(cs2.import_crown_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate event must drop")
	var ev_old = cs.export_crown_event({"seq": 1, "ts": 200, "node_id": "vanilla"})
	_expect(failures, str(cs2.import_crown_event(ev_old)["status"]) == STATUS_STALE, "stale event must reject")

	# 5. UI snapshot & JSON round-trip
	var snap = cs2.build_crown_ui_snapshot("Argutus")
	_expect(failures, bool(snap["ok"]) and (snap["rows"] as Array).size() == 3, "UI snapshot heir count mismatch")
	var parsed = JSON.parse_string(JSON.stringify(cs2.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
