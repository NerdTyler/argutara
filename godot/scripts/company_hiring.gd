class_name CompanyHiring
extends RefCounted
## NPC employee roster, treasury payroll, strikes & opt-in Director guard
## (Round 7, Lane 2): standalone, main.gd-free module on contrib/gemini/company-hiring.
##
## Plugin alignment (NerdTyler/Argutus-companies SPEC.md & docs/PLUGIN_SCOPE.md):
## - Draw order on 04:00 daily reset: wages and upkeep FIRST, then loan service.
## - Dry treasury = no pay -> arrears accumulate -> unpaid quit/strike threshold.
## - Strikes (§9): majority of non-board employees on dry treasury pause industry
##   perks; firing a striker sets a rejoin cooldown.
## - Hard Director opt-in default OFF (director_enabled := false): NEVER hires,
##   fires, or spends automatically unless explicitly toggled ON by caller.
## - FLAGGED AMBIGUITIES: Argutus-companies delegates NPC-specific caps & quit day
##   threshold to ArgutusNPCs (unpaid day 3 quit noted in PLUGIN_SCOPE.md), and
##   leaves board cap / payday interval / strike duration / rejoin cooldown as TBD
##   config knobs. All are isolated constants here.
## - Federation sync-serializable (kind 30078, d=argutara-hiring, MAX_APPLIED_IDS := 8192).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "hiring"

const UNPAID_QUIT_DAYS := 3
const REJOIN_COOLDOWN_DAYS := 7
const ROLES := ["miner", "lumberjack", "farmer", "smith", "merchant", "builder", "guard"]
const ROLE_PRODUCTIVITY := {
	"miner": 1.0,
	"lumberjack": 1.0,
	"farmer": 1.1,
	"smith": 1.2,
	"merchant": 1.15,
	"builder": 0.28, # PLUGIN_SCOPE.md: Builder at 28% rate to chests only
	"guard": 1.0,
}

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"
const STATUS_DIRECTOR_OFF := "director_off"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Company rosters keyed by company_id -> {employees: {emp_id: Dictionary}, striking: bool, rejoin_blocked_until: {emp_id: int}}
var companies: Dictionary = {}

## Append-only ledger matching ArgutusSystems.ledger shape.
var ledger: Array = []

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}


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


func _append_ledger(from_key: String, to_key: String, amount: int, reason: String) -> void:
	ledger.append({"from": from_key, "to": to_key, "amount": amount, "reason": reason})


func _ensure_company(company_id: String) -> Dictionary:
	if not companies.has(company_id):
		companies[company_id] = {
			"employees": {},
			"striking": false,
			"rejoin_blocked_until": {},
		}
	return companies[company_id]


# ---------------------------------------------------------------------------
# Hiring, firing & hard Director opt-in guard
# ---------------------------------------------------------------------------

func hire_employee(
		company_id: String,
		emp_id: String,
		role: String,
		daily_wage: int,
		opts: Dictionary = {}) -> Dictionary:
	if bool(opts.get("by_director", false)) and not director_enabled:
		return {"ok": false, "status": STATUS_DIRECTOR_OFF, "reason": "director_auto_run_disabled"}
	var cid = company_id.strip_edges()
	var eid = emp_id.strip_edges()
	var r = role.strip_edges().to_lower()
	if cid.is_empty() or eid.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "empty_id"}
	if not ROLES.has(r):
		return {"ok": false, "status": STATUS_INVALID, "reason": "unknown_role"}
	if daily_wage < 0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_wage"}
	var c = _ensure_company(cid)
	var emps: Dictionary = c["employees"]
	if emps.has(eid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "already_hired"}
	var day = int(opts.get("day", 0))
	var blocked_until = int((c["rejoin_blocked_until"] as Dictionary).get(eid, -1))
	if blocked_until >= 0 and day < blocked_until:
		return {"ok": false, "status": STATUS_INVALID, "reason": "rejoin_cooldown"}

	var rec = {
		"id": eid,
		"name": str(opts.get("name", eid)),
		"role": r,
		"daily_wage": daily_wage,
		"wallet_key": str(opts.get("wallet_key", "citizen:" + eid)),
		"productivity": float(ROLE_PRODUCTIVITY[r]),
		"arrears": 0,
		"unpaid_days": 0,
		"striking": false,
	}
	emps[eid] = rec
	return {"ok": true, "status": STATUS_APPLIED, "employee": rec.duplicate(true)}


func fire_employee(company_id: String, emp_id: String, opts: Dictionary = {}) -> Dictionary:
	if bool(opts.get("by_director", false)) and not director_enabled:
		return {"ok": false, "status": STATUS_DIRECTOR_OFF, "reason": "director_auto_run_disabled"}
	if not companies.has(company_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "company_not_found"}
	var c: Dictionary = companies[company_id]
	var emps: Dictionary = c["employees"]
	if not emps.has(emp_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "employee_not_found"}
	var e: Dictionary = emps[emp_id]
	if bool(e.get("striking", false)):
		var day = int(opts.get("day", 0))
		(c["rejoin_blocked_until"] as Dictionary)[emp_id] = day + REJOIN_COOLDOWN_DAYS
	emps.erase(emp_id)
	_recompute_strike_state(c)
	return {"ok": true, "status": STATUS_APPLIED, "employee_id": emp_id}


func _recompute_strike_state(c: Dictionary) -> void:
	var emps: Dictionary = c["employees"]
	if emps.is_empty():
		c["striking"] = false
		return
	var strikers = 0
	for eid in emps.keys():
		if bool((emps[eid] as Dictionary).get("striking", false)):
			strikers += 1
	c["striking"] = strikers * 2 > emps.size() # majority of employees


# ---------------------------------------------------------------------------
# Treasury payroll (strict no-burn, idempotency dedup, arrears & quit/strike)
# ---------------------------------------------------------------------------

func pay_payroll(
		company_id: String,
		treasury_key: String,
		wallets: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	if bool(opts.get("by_director", false)) and not director_enabled:
		return {"ok": false, "status": STATUS_DIRECTOR_OFF, "reason": "director_auto_run_disabled"}
	if not companies.has(company_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "company_not_found"}
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}
	if treasury_key.is_empty() or not wallets.has(treasury_key):
		return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_company_treasury"}

	var c: Dictionary = companies[company_id]
	var emps: Dictionary = c["employees"]
	var keys = emps.keys()
	keys.sort()
	var total_paid = 0
	var unpaid: Array = []
	var quit_ids: Array = []

	for eid in keys:
		var e: Dictionary = emps[eid]
		var wkey = str(e["wallet_key"])
		var due = int(e["daily_wage"]) + int(e["arrears"])
		if due <= 0:
			continue
		if not wallets.has(wkey):
			return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_employee_wallet:" + str(eid)}
		if int(wallets[treasury_key]) >= due:
			wallets[treasury_key] = int(wallets[treasury_key]) - due
			wallets[wkey] = int(wallets[wkey]) + due
			total_paid += due
			e["arrears"] = 0
			e["unpaid_days"] = 0
			e["striking"] = false
			_append_ledger(treasury_key, wkey, due, "payroll %s (%s)" % [company_id, str(eid)])
		else:
			e["arrears"] = due
			e["unpaid_days"] = int(e["unpaid_days"]) + 1
			e["striking"] = true
			unpaid.append(str(eid))
			if int(e["unpaid_days"]) >= UNPAID_QUIT_DAYS:
				quit_ids.append(str(eid))

	for qid in quit_ids:
		emps.erase(qid)
	_recompute_strike_state(c)
	if not idem.is_empty():
		_record_applied(idem)
	return {
		"ok": true,
		"status": STATUS_APPLIED,
		"paid_total": total_paid,
		"unpaid_ids": unpaid,
		"quit_ids": quit_ids,
		"company_striking": bool(c["striking"]),
	}


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_hiring_event(opts: Dictionary = {}) -> Dictionary:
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
		"type": "HIRING_SYNC",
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


func import_hiring_event(event: Dictionary) -> Dictionary:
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


func build_hiring_ui_snapshot(company_id: String) -> Dictionary:
	var c: Dictionary = companies.get(company_id, {"employees": {}, "striking": false})
	var emps: Dictionary = c["employees"]
	var keys = emps.keys()
	keys.sort()
	var rows: Array = []
	for i in range(keys.size()):
		var e: Dictionary = emps[keys[i]]
		rows.append({
			"index": i,
			"id": str(e["id"]),
			"name": str(e["name"]),
			"role": str(e["role"]),
			"daily_wage": int(e["daily_wage"]),
			"arrears": int(e["arrears"]),
			"unpaid_days": int(e["unpaid_days"]),
			"striking": bool(e["striking"]),
		})
	return {
		"ok": true,
		"company_id": company_id,
		"striking": bool(c["striking"]),
		"director_enabled": director_enabled,
		"node_id": node_id,
		"initial_focus_index": 0 if not rows.is_empty() else -1,
		"controls": {"confirm": "inspect_employee", "alt": "fire", "back": "close"},
		"rows": rows,
	}


func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"companies": companies.duplicate(true),
		"ledger": ledger.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	if data.get("companies", {}) is Dictionary:
		companies = (data["companies"] as Dictionary).duplicate(true)
	if data.get("ledger", []) is Array:
		ledger = (data["ledger"] as Array).duplicate(true)
	_applied_order.clear()
	_applied_set.clear()
	for eid in data.get("applied_order", []):
		_record_applied(str(eid))
	_event_seq = maxi(1, int(data.get("event_seq", 1)))
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------------------
# Selftest — uses load() + untyped vars (NO ClassName.new() trap in 4.8!)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures = []
	var _script = load("res://scripts/company_hiring.gd")
	var ch = _script.new()
	ch.node_id = "argutara"

	# 1. Hard Director opt-in default OFF guard
	_expect(failures, not ch.director_enabled, "director_enabled must default false")
	_expect(failures, str(ch.hire_employee("Ironworks", "e1", "miner", 10, {"by_director": true})["status"]) == STATUS_DIRECTOR_OFF,
		"director hire must block when default OFF")

	# 2. Normal hire & payroll no-burn + idempotency
	_expect(failures, bool(ch.hire_employee("Ironworks", "e1", "smith", 20)["ok"]), "hire smith failed")
	_expect(failures, bool(ch.hire_employee("Ironworks", "e2", "builder", 10)["ok"]), "hire builder failed")
	var wallets = {"company:Ironworks": 100, "citizen:e1": 0, "citizen:e2": 0}
	_expect(failures, str(ch.pay_payroll("Ironworks", "", wallets)["status"]) == STATUS_REJECTED_BURN,
		"missing company treasury must reject (no burn)")
	var p1 = ch.pay_payroll("Ironworks", "company:Ironworks", wallets, {"idempotency_key": "pay:d1"})
	_expect(failures, bool(p1["ok"]) and int(p1["paid_total"]) == 30 and int(wallets["company:Ironworks"]) == 70,
		"payroll math mismatch")
	_expect(failures, str(ch.pay_payroll("Ironworks", "company:Ironworks", wallets, {"idempotency_key": "pay:d1"})["status"]) == STATUS_DUPLICATE,
		"duplicate payroll key must drop")

	# 3. Unpaid wages -> strike -> day 3 quit
	wallets["company:Ironworks"] = 0
	ch.pay_payroll("Ironworks", "company:Ironworks", wallets, {"idempotency_key": "pay:d2"})
	_expect(failures, bool(ch.companies["Ironworks"]["striking"]), "majority unpaid should trigger strike")
	ch.pay_payroll("Ironworks", "company:Ironworks", wallets, {"idempotency_key": "pay:d3"})
	var p4 = ch.pay_payroll("Ironworks", "company:Ironworks", wallets, {"idempotency_key": "pay:d4"})
	_expect(failures, (p4["quit_ids"] as Array).size() == 2, "day 3 unpaid should trigger quits")

	# 4. Federation export/import & LWW
	var ev = ch.export_hiring_event({"seq": 3, "ts": 1000, "node_id": "argutara"})
	var ch2 = _script.new()
	_expect(failures, str(ch2.import_hiring_event(ev)["status"]) == STATUS_APPLIED, "import hiring event failed")
	_expect(failures, str(ch2.import_hiring_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate event must drop")
	var ev_old = ch.export_hiring_event({"seq": 1, "ts": 100, "node_id": "vanilla"})
	_expect(failures, str(ch2.import_hiring_event(ev_old)["status"]) == STATUS_STALE, "stale event must reject")

	# 5. UI snapshot & JSON round-trip
	var snap = ch2.build_hiring_ui_snapshot("Ironworks")
	_expect(failures, bool(snap["ok"]), "UI snapshot failed")
	var parsed = JSON.parse_string(JSON.stringify(ch2.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
