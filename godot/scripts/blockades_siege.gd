class_name BlockadesSiege
extends RefCounted
## Warfare logistics, supply lines, blockades & surrender terms (Round 5, Lane 1):
## standalone, main.gd-free module on branch contrib/gemini/blockades-siege.
##
## Conventions:
## - Coordinates: world-block Vector2i(x, z) matching SiteGen / ClaimProtection.
## - Outer Nostr envelope: {id, pubkey, kind: 30078, created_at, tags, content, sig}
##   tags: [["d", "argutara-siege"], ["t", "argutus-fed"], ["node", node_id]]
## - Bounded dedup cursor: MAX_APPLIED_IDS := 8192 (FIFO eviction).
## - LWW conflict resolution: seq > ts > node_id > id.
## - No burned money: surrender indemnities strictly reject missing treasury recipients.
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "siege"

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Supply routes keyed by route_id -> {id, faction_id, from_pos: Vector2i, to_pos: Vector2i, active: bool}
var routes: Dictionary = {}

## Active & historical sieges keyed by siege_id -> Dictionary.
var sieges: Dictionary = {}

## Append-only ledger matching ArgutusSystems.ledger shape: {from, to, amount, reason}.
var ledger: Array = []

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}
var _next_id: int = 1


# ---------------------------------------------------------------------------
# Pure geometry & helpers
# ---------------------------------------------------------------------------

static func _dist_sq_xz(ax: int, az: int, bx: int, bz: int) -> int:
	var dx = ax - bx
	var dz = az - bz
	return dx * dx + dz * dz


static func _segment_intersects_circle(
		ax: int, az: int, bx: int, bz: int,
		cx: int, cz: int, r: int) -> bool:
	var abx = float(bx - ax)
	var abz = float(bz - az)
	var ab2 = abx * abx + abz * abz
	var t = 0.0
	if ab2 > 0.0:
		t = clampf(((float(cx - ax) * abx) + (float(cz - az) * abz)) / ab2, 0.0, 1.0)
	var nx = float(ax) + t * abx
	var nz = float(az) + t * abz
	var dx = nx - float(cx)
	var dz = nz - float(cz)
	return (dx * dx + dz * dz) <= float(r * r)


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
# Supply routes & severance checks
# ---------------------------------------------------------------------------

func add_supply_route(
		faction_id: String,
		from_pos: Vector2i,
		to_pos: Vector2i,
		opts: Dictionary = {}) -> Dictionary:
	var fid = faction_id.strip_edges()
	if fid.is_empty():
		return {"ok": false, "reason": "empty_faction"}
	var rid = str(opts.get("id", _mint_id("route")))
	if routes.has(rid):
		return {"ok": false, "reason": "duplicate_route_id"}
	var rec = {
		"id": rid,
		"faction_id": fid,
		"from_pos": from_pos,
		"to_pos": to_pos,
		"active": true,
	}
	routes[rid] = rec
	return {"ok": true, "reason": "", "route": rec.duplicate(true)}


func is_route_severed(route_id: String) -> bool:
	if not routes.has(route_id):
		return true
	var rt: Dictionary = routes[route_id]
	var a: Vector2i = rt["from_pos"]
	var b: Vector2i = rt["to_pos"]
	var rfid = str(rt["faction_id"])
	for sid in sieges.keys():
		var s: Dictionary = sieges[sid]
		if str(s["status"]) != "active":
			continue
		if str(s["attacker_faction"]) == rfid:
			continue
		var c: Vector2i = s["pos"]
		if _segment_intersects_circle(a.x, a.y, b.x, b.y, c.x, c.y, int(s["radius"])):
			return true
	return false


# ---------------------------------------------------------------------------
# Active sieges, attrition, lift & surrender (no burned money)
# ---------------------------------------------------------------------------

func start_siege(
		attacker_faction: String,
		defender_faction: String,
		pos: Vector2i,
		radius: int = 32,
		opts: Dictionary = {}) -> Dictionary:
	var att = attacker_faction.strip_edges()
	var def = defender_faction.strip_edges()
	if att.is_empty() or def.is_empty() or att == def:
		return {"ok": false, "reason": "invalid_factions"}
	var sid = str(opts.get("id", _mint_id("siege")))
	if sieges.has(sid):
		return {"ok": false, "reason": "duplicate_siege_id"}
	var rec = {
		"id": sid,
		"attacker_faction": att,
		"defender_faction": def,
		"pos": pos,
		"radius": clampi(radius, 8, 128),
		"supply_integrity": clampi(int(opts.get("supply_integrity", 100)), 0, 100),
		"attrition_rate": clampi(int(opts.get("attrition_rate", 10)), 1, 50),
		"status": "active",
		"started_day": int(opts.get("day", 0)),
		"indemnity_paid": 0,
	}
	sieges[sid] = rec
	return {"ok": true, "reason": "", "siege": rec.duplicate(true)}


func tick_siege(siege_id: String, days: int = 1) -> Dictionary:
	if not sieges.has(siege_id):
		return {"ok": false, "reason": "siege_not_found"}
	var s: Dictionary = sieges[siege_id]
	if str(s["status"]) != "active":
		return {"ok": false, "reason": "siege_not_active"}
	var step = maxi(1, days)
	var loss = int(s["attrition_rate"]) * step
	s["supply_integrity"] = clampi(int(s["supply_integrity"]) - loss, 0, 100)
	if int(s["supply_integrity"]) == 0:
		s["status"] = "starved"
	return {"ok": true, "reason": "", "siege": s.duplicate(true)}


func lift_siege(siege_id: String, reason: String = "lifted") -> Dictionary:
	if not sieges.has(siege_id):
		return {"ok": false, "reason": "siege_not_found"}
	var s: Dictionary = sieges[siege_id]
	if str(s["status"]) != "active" and str(s["status"]) != "starved":
		return {"ok": false, "reason": "already_ended"}
	s["status"] = reason.strip_edges().to_lower() if not reason.strip_edges().is_empty() else "lifted"
	return {"ok": true, "reason": "", "siege_id": siege_id, "status": str(s["status"])}


func accept_surrender(
		siege_id: String,
		indemnity: int,
		factions: Dictionary,
		wallets: Dictionary = {},
		opts: Dictionary = {}) -> Dictionary:
	if not sieges.has(siege_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "siege_not_found"}
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}
	var s: Dictionary = sieges[siege_id]
	if str(s["status"]) != "active" and str(s["status"]) != "starved":
		return {"ok": false, "status": STATUS_INVALID, "reason": "siege_not_open"}
	if indemnity < 0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_indemnity"}

	var def = str(s["defender_faction"])
	var att = str(s["attacker_faction"])
	if indemnity > 0:
		var src_mode = "faction" if (factions.has(def) and (factions[def] as Dictionary).has("treasury")) else ("wallet" if wallets.has(def) else "")
		if src_mode.is_empty():
			return {"ok": false, "status": STATUS_INVALID, "reason": "missing_defender_treasury"}
		var dst_mode = "faction" if (factions.has(att) and (factions[att] as Dictionary).has("treasury")) else ("wallet" if wallets.has(att) else "")
		if dst_mode.is_empty():
			return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_attacker_treasury"}
		var src_bal = int(factions[def]["treasury"]) if src_mode == "faction" else int(wallets[def])
		if src_bal < indemnity:
			return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_funds"}
		if src_mode == "faction":
			factions[def]["treasury"] = src_bal - indemnity
		else:
			wallets[def] = src_bal - indemnity
		if dst_mode == "faction":
			factions[att]["treasury"] = int(factions[att]["treasury"]) + indemnity
		else:
			wallets[att] = int(wallets[att]) + indemnity
		_append_ledger(def, att, indemnity, "siege surrender %s" % siege_id)

	s["status"] = "surrendered"
	s["indemnity_paid"] = indemnity
	if not idem.is_empty():
		_record_applied(idem)
	return {"ok": true, "status": STATUS_APPLIED, "siege_id": siege_id, "indemnity": indemnity}


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_siege_event(opts: Dictionary = {}) -> Dictionary:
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
		"type": "SIEGE_SYNC",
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


func import_siege_event(event: Dictionary) -> Dictionary:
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

func build_siege_ui_snapshot(faction_id: String) -> Dictionary:
	var rows: Array = []
	var idx = 0
	var keys = sieges.keys()
	keys.sort()
	for sid in keys:
		var s: Dictionary = sieges[sid]
		if str(s["attacker_faction"]) != faction_id and str(s["defender_faction"]) != faction_id:
			continue
		rows.append({
			"index": idx,
			"id": str(s["id"]),
			"attacker": str(s["attacker_faction"]),
			"defender": str(s["defender_faction"]),
			"pos": s["pos"],
			"radius": int(s["radius"]),
			"supply_integrity": int(s["supply_integrity"]),
			"status": str(s["status"]),
		})
		idx += 1
	return {
		"ok": true,
		"faction_id": faction_id,
		"node_id": node_id,
		"initial_focus_index": 0 if not rows.is_empty() else -1,
		"controls": {"confirm": "inspect", "alt": "surrender_or_lift", "back": "close"},
		"rows": rows,
	}


func to_dict() -> Dictionary:
	var r_out = {}
	for rid in routes.keys():
		var rt: Dictionary = routes[rid]
		var fp: Vector2i = rt["from_pos"]
		var tp: Vector2i = rt["to_pos"]
		r_out[str(rid)] = {"id": str(rt["id"]), "faction_id": str(rt["faction_id"]), "from_pos": [fp.x, fp.y], "to_pos": [tp.x, tp.y], "active": bool(rt["active"])}
	var s_out = {}
	for sid in sieges.keys():
		var s: Dictionary = sieges[sid]
		var p: Vector2i = s["pos"]
		var sc = s.duplicate(true)
		sc["pos"] = [p.x, p.y]
		s_out[str(sid)] = sc
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"routes": r_out,
		"sieges": s_out,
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
	routes.clear()
	var r_in: Dictionary = data.get("routes", {})
	for rid in r_in.keys():
		var rt: Dictionary = r_in[rid]
		var fp: Array = rt["from_pos"]
		var tp: Array = rt["to_pos"]
		routes[str(rid)] = {"id": str(rt["id"]), "faction_id": str(rt["faction_id"]), "from_pos": Vector2i(int(fp[0]), int(fp[1])), "to_pos": Vector2i(int(tp[0]), int(tp[1])), "active": bool(rt["active"])}
	sieges.clear()
	var s_in: Dictionary = data.get("sieges", {})
	for sid in s_in.keys():
		var s: Dictionary = (s_in[sid] as Dictionary).duplicate(true)
		var p: Array = s["pos"]
		s["pos"] = Vector2i(int(p[0]), int(p[1]))
		sieges[str(sid)] = s
	ledger = (data.get("ledger", []) as Array).duplicate(true)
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
	var _script = load("res://scripts/blockades_siege.gd")
	var bs = _script.new()
	bs.node_id = "argutara"
	_expect(failures, not bs.director_enabled, "director_enabled must default false")

	# 1. Supply route severance by blockade
	var rt = bs.add_supply_route("Argutus", Vector2i(0, 0), Vector2i(100, 0))
	var rid = str(rt["route"]["id"])
	_expect(failures, not bs.is_route_severed(rid), "clear route should not be severed")
	var sg = bs.start_siege("Iron", "Argutus", Vector2i(50, 0), 20, {"attrition_rate": 25})
	var sid = str(sg["siege"]["id"])
	_expect(failures, bs.is_route_severed(rid), "blockade on route must sever supply")

	# 2. Attrition ticking
	bs.tick_siege(sid, 2)
	_expect(failures, int(bs.sieges[sid]["supply_integrity"]) == 50, "2 days @ 25 should leave 50 integrity")

	# 3. Surrender no-burn treasury routing
	var bad_factions = {"Argutus": {"treasury": 200}}
	_expect(failures, str(bs.accept_surrender(sid, 100, bad_factions)["status"]) == STATUS_REJECTED_BURN,
		"missing attacker treasury must reject (no burn)")
	var factions = {"Argutus": {"treasury": 200}, "Iron": {"treasury": 50}}
	var ok_s = bs.accept_surrender(sid, 100, factions, {}, {"idempotency_key": "sur:1"})
	_expect(failures, bool(ok_s["ok"]) and int(factions["Argutus"]["treasury"]) == 100 and int(factions["Iron"]["treasury"]) == 150,
		"surrender indemnity math mismatch")
	_expect(failures, str(bs.accept_surrender(sid, 100, factions, {}, {"idempotency_key": "sur:1"})["status"]) == STATUS_DUPLICATE,
		"duplicate surrender key must drop")
	_expect(failures, not bs.is_route_severed(rid), "ended siege should restore supply route")

	# 4. Federation export/import & LWW
	var ev = bs.export_siege_event({"seq": 4, "ts": 1000, "node_id": "argutara"})
	var bs2 = _script.new()
	_expect(failures, str(bs2.import_siege_event(ev)["status"]) == STATUS_APPLIED, "import siege event failed")
	_expect(failures, str(bs2.import_siege_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate event must drop")
	var ev_old = bs.export_siege_event({"seq": 1, "ts": 100, "node_id": "vanilla"})
	_expect(failures, str(bs2.import_siege_event(ev_old)["status"]) == STATUS_STALE, "stale event must reject")

	# 5. UI snapshot & JSON round-trip
	var snap = bs2.build_siege_ui_snapshot("Argutus")
	_expect(failures, bool(snap["ok"]) and (snap["rows"] as Array).size() == 1, "UI snapshot row mismatch")
	var parsed = JSON.parse_string(JSON.stringify(bs2.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
