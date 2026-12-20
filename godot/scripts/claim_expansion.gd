class_name ClaimExpansion
extends RefCounted
## Faction claim expansion, progressive upkeep, border disputes & decay rules
## (Round 6, Lane 2): standalone, main.gd-free module on contrib/gemini/claim-expansion.
##
## Rules matched verbatim to NerdTyler/Argutus-factions (24fd1d2) & docs/PLUGIN_SCOPE.md:
## - Claim cap (no separate "power" stat): 10 base + 5 * members
##   (monarchy +20%, republic +10 flat, warband half, anarchist +3/member, feudal +15/lord).
## - Enclaves allowed: contiguity gate removed in plugin 1.6.3 (2026-11-28).
## - Progressive daily upkeep: chunks 1-20 = 2/day, 21-40 = 5/day, 41+ = 10/day
##   (35 chunks = 115/day). Gov modifiers: monarchy/anarchist -25%,
##   theocracy/fascist -15%, oligarchy/collective/technocracy -10%,
##   warband 0 for first 15 chunks, feudal -15% in own fief, junta -20% at war.
## - Claim decay: warning at empty treasury -> oldest claims auto-drop after
##   24h grace (12h for anarchist). Zero silent wipes; zero burned items/escrow.
## - Wartime overclaim cost: 100/chunk (non-home claim; enemy keeps > 1 claim).
## - FLAGGED AMBIGUITY: SPEC.md lists flat claim cost 50 (home chunk free), while
##   CROSS-SERVER-DESIGN.md also references tiers 25/40/50. Configurable via opts["claim_cost"].
## - Federation sync-serializable (kind 30078, d=argutara-claim-expansion, MAX_APPLIED_IDS := 8192).
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "claim-expansion"

const BASE_CLAIM_CAP := 10
const CAP_PER_MEMBER := 5
const DEFAULT_CLAIM_COST := 50
const DEFAULT_OVERCLAIM_COST := 100
const DEFAULT_GRACE_HOURS := 24
const ANARCHIST_GRACE_HOURS := 12

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Per-faction claim records: faction_id -> {government, claims: Array[{id, pos, is_home, acquired_ts}], grace_started_ts: int, grace_active: bool}
var factions_state: Dictionary = {}

## Active border disputes: dispute_id -> {id, claim_id, defender, challenger, started_ts, expires_ts, status}
var disputes: Dictionary = {}

## Append-only ledger matching ArgutusSystems.ledger shape.
var ledger: Array = []

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}
var _next_id: int = 1


# ---------------------------------------------------------------------------
# Pure Argutus-factions math
# ---------------------------------------------------------------------------

static func claim_cap(government: String, member_count: int, lord_count: int = 0) -> int:
	var gov = government.strip_edges().to_lower()
	var m = maxi(0, member_count)
	var cap = BASE_CLAIM_CAP + (CAP_PER_MEMBER * m)
	if gov == "anarchist":
		cap = BASE_CLAIM_CAP + (3 * m)
	elif gov == "monarchy":
		cap = int(cap * 120 / 100)
	elif gov == "republic":
		cap += 10
	elif gov == "warband":
		cap = maxi(1, int(cap / 2))
	elif gov == "feudal":
		cap += 15 * maxi(0, lord_count)
	return cap


static func grace_hours_for(government: String) -> int:
	return ANARCHIST_GRACE_HOURS if government.strip_edges().to_lower() == "anarchist" else DEFAULT_GRACE_HOURS


static func daily_upkeep(chunk_count: int, government: String, opts: Dictionary = {}) -> int:
	var n = maxi(0, chunk_count)
	if n == 0:
		return 0
	var gov = government.strip_edges().to_lower()
	var billable = n
	if gov == "warband":
		billable = maxi(0, n - 15)
	if billable == 0:
		return 0

	var tier1 = mini(billable, 20)
	var tier2 = mini(maxi(0, billable - 20), 20)
	var tier3 = maxi(0, billable - 40)
	var raw = tier1 * 2 + tier2 * 5 + tier3 * 10

	var mult = 100
	if gov == "monarchy" or gov == "anarchist":
		mult = 75
	elif gov == "theocracy" or gov == "fascist":
		mult = 85
	elif gov == "oligarchy" or gov == "collective" or gov == "technocracy":
		mult = 90
	elif gov == "feudal" and bool(opts.get("in_own_fief", false)):
		mult = 85
	elif gov == "junta" and bool(opts.get("at_war", false)):
		mult = 80
	return int((raw * mult) / 100)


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


func _append_ledger(from_key: String, to_key: String, amount: int, reason: String) -> void:
	ledger.append({"from": from_key, "to": to_key, "amount": amount, "reason": reason})


func _ensure_faction(faction_id: String, government: String) -> Dictionary:
	if not factions_state.has(faction_id):
		factions_state[faction_id] = {
			"government": government.strip_edges().to_lower(),
			"claims": [],
			"grace_active": false,
			"grace_started_ts": 0,
		}
	return factions_state[faction_id]


# ---------------------------------------------------------------------------
# Claim expansion, upkeep tick, decay & border disputes
# ---------------------------------------------------------------------------

func add_claim(
		faction_id: String,
		government: String,
		chunk_pos: Vector2i,
		member_count: int,
		factions_treasury: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	if bool(opts.get("is_director", false)):
		return {"ok": false, "status": STATUS_INVALID, "reason": "director_cannot_claim"}
	var st = _ensure_faction(faction_id, government)
	var claims: Array = st["claims"]
	var is_home = claims.is_empty()
	var cap = claim_cap(government, member_count, int(opts.get("lord_count", 0)))
	if claims.size() >= cap:
		return {"ok": false, "status": STATUS_INVALID, "reason": "claim_cap_reached"}

	var cost = 0 if is_home else maxi(0, int(opts.get("claim_cost", DEFAULT_CLAIM_COST)))
	if cost > 0:
		var recip = str(opts.get("upkeep_recipient_key", "")).strip_edges()
		if recip.is_empty() or not factions_treasury.has(recip):
			return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_fee_recipient"}
		if not factions_treasury.has(faction_id):
			return {"ok": false, "status": STATUS_INVALID, "reason": "missing_faction_treasury"}
		var bal = int(factions_treasury[faction_id]["treasury"])
		if bal < cost:
			return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_funds"}
		factions_treasury[faction_id]["treasury"] = bal - cost
		factions_treasury[recip]["treasury"] = int(factions_treasury[recip]["treasury"]) + cost
		_append_ledger("faction:" + faction_id, "faction:" + recip, cost, "claim expand")

	var cid = "fclm:%d" % _next_id
	_next_id += 1
	var rec = {
		"id": cid,
		"pos": chunk_pos,
		"is_home": is_home,
		"acquired_ts": int(opts.get("ts", 0)),
	}
	claims.append(rec)
	return {"ok": true, "status": STATUS_APPLIED, "claim": rec.duplicate(true), "cost": cost}


func tick_upkeep(
		faction_id: String,
		now_ts: int,
		factions_treasury: Dictionary,
		upkeep_recipient_key: String,
		opts: Dictionary = {}) -> Dictionary:
	if not factions_state.has(faction_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "faction_not_found"}
	var st: Dictionary = factions_state[faction_id]
	var claims: Array = st["claims"]
	if claims.is_empty():
		return {"ok": true, "status": STATUS_APPLIED, "paid": 0, "dropped": []}
	var gov = str(st["government"])
	var due = daily_upkeep(claims.size(), gov, opts)
	if due == 0:
		st["grace_active"] = false
		return {"ok": true, "status": STATUS_APPLIED, "paid": 0, "dropped": []}

	if upkeep_recipient_key.is_empty() or not factions_treasury.has(upkeep_recipient_key):
		return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_upkeep_recipient"}
	var bal = int(factions_treasury.get(faction_id, {}).get("treasury", 0))
	if bal >= due:
		factions_treasury[faction_id]["treasury"] = bal - due
		factions_treasury[upkeep_recipient_key]["treasury"] = int(factions_treasury[upkeep_recipient_key]["treasury"]) + due
		st["grace_active"] = false
		st["grace_started_ts"] = 0
		_append_ledger("faction:" + faction_id, "faction:" + upkeep_recipient_key, due, "daily land upkeep")
		return {"ok": true, "status": STATUS_APPLIED, "paid": due, "warning": false, "dropped": []}

	# Empty / short treasury -> warning + grace period -> drop oldest non-home claim
	if not bool(st["grace_active"]):
		st["grace_active"] = true
		st["grace_started_ts"] = now_ts
		return {"ok": true, "status": STATUS_APPLIED, "paid": 0, "warning": true, "dropped": []}

	var grace_sec = grace_hours_for(gov) * 3600
	if now_ts - int(st["grace_started_ts"]) < grace_sec:
		return {"ok": true, "status": STATUS_APPLIED, "paid": 0, "warning": true, "dropped": []}

	var dropped: Array = []
	var oldest_idx = -1
	for i in range(claims.size()):
		if not bool(claims[i]["is_home"]):
			oldest_idx = i
			break
	if oldest_idx >= 0:
		dropped.append(claims[oldest_idx]["id"])
		claims.remove_at(oldest_idx)
	st["grace_started_ts"] = now_ts
	return {"ok": true, "status": STATUS_APPLIED, "paid": 0, "warning": true, "dropped": dropped}


func challenge_border(
		claim_id: String,
		defender_faction: String,
		challenger_faction: String,
		now_ts: int,
		duration_sec: int = 14400) -> Dictionary:
	if defender_faction == challenger_faction or defender_faction.is_empty() or challenger_faction.is_empty():
		return {"ok": false, "reason": "invalid_factions"}
	var did = "bdisp:%d" % _next_id
	_next_id += 1
	var rec = {
		"id": did,
		"claim_id": claim_id,
		"defender": defender_faction,
		"challenger": challenger_faction,
		"started_ts": now_ts,
		"expires_ts": now_ts + maxi(60, duration_sec),
		"status": "contested",
	}
	disputes[did] = rec
	return {"ok": true, "reason": "", "dispute": rec.duplicate(true)}


func resolve_dispute(
		dispute_id: String,
		winner_faction: String,
		factions_treasury: Dictionary,
		overclaim_recipient_key: String,
		overclaim_cost: int = DEFAULT_OVERCLAIM_COST) -> Dictionary:
	if not disputes.has(dispute_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "dispute_not_found"}
	var d: Dictionary = disputes[dispute_id]
	if str(d["status"]) != "contested":
		return {"ok": false, "status": STATUS_INVALID, "reason": "dispute_not_contested"}
	var def = str(d["defender"])
	var chl = str(d["challenger"])
	if winner_faction == chl:
		if not factions_state.has(def):
			return {"ok": false, "status": STATUS_INVALID, "reason": "defender_missing"}
		var dclaims: Array = factions_state[def]["claims"]
		if dclaims.size() <= 1:
			return {"ok": false, "status": STATUS_INVALID, "reason": "defender_must_keep_one_claim"}
		if overclaim_cost > 0:
			if overclaim_recipient_key.is_empty() or not factions_treasury.has(overclaim_recipient_key):
				return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_overclaim_recipient"}
			var bal = int(factions_treasury.get(chl, {}).get("treasury", 0))
			if bal < overclaim_cost:
				return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_funds"}
			factions_treasury[chl]["treasury"] = bal - overclaim_cost
			factions_treasury[overclaim_recipient_key]["treasury"] = int(factions_treasury[overclaim_recipient_key]["treasury"]) + overclaim_cost
			_append_ledger("faction:" + chl, "faction:" + overclaim_recipient_key, overclaim_cost, "overclaim " + str(d["claim_id"]))
		for i in range(dclaims.size()):
			if str(dclaims[i]["id"]) == str(d["claim_id"]) and not bool(dclaims[i]["is_home"]):
				var moved: Dictionary = dclaims[i]
				dclaims.remove_at(i)
				var cst = _ensure_faction(chl, "monarchy")
				(cst["claims"] as Array).append(moved)
				break
	d["status"] = "resolved"
	d["winner"] = winner_faction
	return {"ok": true, "status": STATUS_APPLIED, "winner": winner_faction}


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_claim_expansion_event(opts: Dictionary = {}) -> Dictionary:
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
		"type": "CLAIM_EXPANSION_SYNC",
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


func import_claim_expansion_event(event: Dictionary) -> Dictionary:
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


func build_expansion_ui_snapshot(faction_id: String, member_count: int = 1) -> Dictionary:
	var st: Dictionary = factions_state.get(faction_id, {"government": "monarchy", "claims": [], "grace_active": false})
	var gov = str(st.get("government", "monarchy"))
	var claims: Array = st.get("claims", [])
	return {
		"ok": true,
		"faction_id": faction_id,
		"government": gov,
		"claim_count": claims.size(),
		"claim_cap": claim_cap(gov, member_count),
		"daily_upkeep": daily_upkeep(claims.size(), gov),
		"grace_hours": grace_hours_for(gov),
		"grace_active": bool(st.get("grace_active", false)),
		"node_id": node_id,
		"initial_focus_index": 0 if not claims.is_empty() else -1,
		"controls": {"confirm": "inspect_claim", "alt": "expand_or_unclaim", "back": "close"},
		"rows": claims.duplicate(true),
	}


func to_dict() -> Dictionary:
	var fs_out = {}
	for fid in factions_state.keys():
		var st: Dictionary = factions_state[fid]
		var cl_out: Array = []
		for c in st["claims"]:
			var p: Vector2i = c["pos"]
			var cc: Dictionary = (c as Dictionary).duplicate(true)
			cc["pos"] = [p.x, p.y]
			cl_out.append(cc)
		fs_out[str(fid)] = {
			"government": str(st["government"]),
			"claims": cl_out,
			"grace_active": bool(st["grace_active"]),
			"grace_started_ts": int(st["grace_started_ts"]),
		}
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"factions_state": fs_out,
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
	factions_state.clear()
	var fs_in: Dictionary = data.get("factions_state", {})
	for fid in fs_in.keys():
		var st: Dictionary = fs_in[fid]
		var cl_in: Array = []
		for c in st.get("claims", []):
			var cc: Dictionary = (c as Dictionary).duplicate(true)
			var pa: Array = cc["pos"]
			cc["pos"] = Vector2i(int(pa[0]), int(pa[1]))
			cl_in.append(cc)
		factions_state[str(fid)] = {
			"government": str(st["government"]),
			"claims": cl_in,
			"grace_active": bool(st["grace_active"]),
			"grace_started_ts": int(st["grace_started_ts"]),
		}
	disputes = (data.get("disputes", {}) as Dictionary).duplicate(true)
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
	var _script = load("res://scripts/claim_expansion.gd")
	var ce = _script.new()
	ce.node_id = "argutara"
	_expect(failures, not ce.director_enabled, "director_enabled must default false")

	# 1. Exact Argutus-factions claim cap & progressive upkeep math
	_expect(failures, claim_cap("republic", 2) == 30, "republic 2 members cap should be 30")
	_expect(failures, claim_cap("warband", 2) == 10, "warband 2 members cap should be 10")
	_expect(failures, claim_cap("monarchy", 2) == 24, "monarchy 2 members cap should be 24")
	_expect(failures, daily_upkeep(35, "republic") == 115, "35 chunks base upkeep should be 115/day")
	_expect(failures, daily_upkeep(15, "warband") == 0, "warband first 15 chunks upkeep should be 0")
	_expect(failures, grace_hours_for("anarchist") == 12, "anarchist grace should be 12h")

	# 2. Home chunk free, 2nd chunk costs 50 with strict no-burn recipient check
	var treasuries = {"Argutus": {"treasury": 100}, "realm:upkeep": {"treasury": 0}}
	var c1 = ce.add_claim("Argutus", "monarchy", Vector2i(0, 0), 2, treasuries, {"ts": 100})
	_expect(failures, bool(c1["ok"]) and int(c1["cost"]) == 0, "founding home chunk must be free")
	var c2_bad = ce.add_claim("Argutus", "monarchy", Vector2i(5, 5), 2, treasuries, {"ts": 200})
	_expect(failures, str(c2_bad["status"]) == STATUS_REJECTED_BURN, "missing upkeep recipient must reject")
	var c2 = ce.add_claim("Argutus", "monarchy", Vector2i(5, 5), 2, treasuries, {"ts": 200, "upkeep_recipient_key": "realm:upkeep"})
	_expect(failures, bool(c2["ok"]) and int(treasuries["Argutus"]["treasury"]) == 50, "2nd chunk should cost 50")

	# 3. Director cannot claim
	_expect(failures, not bool(ce.add_claim("Argutus", "monarchy", Vector2i(9, 9), 2, treasuries, {"is_director": true})["ok"]),
		"director must never claim land")

	# 4. Upkeep warning + 24h grace -> oldest non-home claim drops
	treasuries["Argutus"]["treasury"] = 0
	var u1 = ce.tick_upkeep("Argutus", 1000, treasuries, "realm:upkeep")
	_expect(failures, bool(u1["warning"]) and (u1["dropped"] as Array).is_empty(), "first short tick should warn only")
	var u2 = ce.tick_upkeep("Argutus", 1000 + 25 * 3600, treasuries, "realm:upkeep")
	_expect(failures, (u2["dropped"] as Array).size() == 1, "after 24h grace oldest non-home claim should drop")

	# 5. Federation export/import & LWW
	var ev = ce.export_claim_expansion_event({"seq": 3, "ts": 2000, "node_id": "argutara"})
	var ce2 = _script.new()
	_expect(failures, str(ce2.import_claim_expansion_event(ev)["status"]) == STATUS_APPLIED, "import failed")
	_expect(failures, str(ce2.import_claim_expansion_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate must drop")
	var ev_old = ce.export_claim_expansion_event({"seq": 1, "ts": 100, "node_id": "vanilla"})
	_expect(failures, str(ce2.import_claim_expansion_event(ev_old)["status"]) == STATUS_STALE, "stale must reject")

	return failures
