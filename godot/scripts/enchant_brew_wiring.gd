class_name EnchantBrewWiring
extends RefCounted
## Live-wiring adapter specs for Enchant Table, Anvil & Brewing Cauldron
## (Parity Phase, Lane 2): standalone, main.gd-free module on contrib/gemini/enchant-brew-wiring.
##
## Rules:
## - Pure interaction contracts & cost math (ZERO edits to main.gd).
## - No burned money: optional table fees strictly require a valid recipient wallet.
## - Lossless cancel/interrupt refunds for brewing & anvil preview.
## - Controller + KBM parity metadata (focus_order, ui_accept, ui_cancel).
## - Federation sync-serializable (kind 30078, d=argutara-enchant-brew, MAX_APPLIED_IDS := 8192).
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "enchant-brew"

const ANVIL_MAX_COST := 39
const CAULDRON_SLOTS := 3
const CAULDRON_BREW_TICKS := 400

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

static func _compare_version(a: Dictionary, b: Dictionary) -> int:
	var seq_a := int(a.get("seq", -1))
	var seq_b := int(b.get("seq", -1))
	if seq_a != seq_b:
		return 1 if seq_a > seq_b else -1
	var ts_a := int(a.get("ts", -1))
	var ts_b := int(b.get("ts", -1))
	if ts_a != ts_b:
		return 1 if ts_a > ts_b else -1
	var node_a := str(a.get("node_id", ""))
	var node_b := str(b.get("node_id", ""))
	if node_a != node_b:
		return 1 if node_a > node_b else -1
	var id_a := str(a.get("id", ""))
	var id_b := str(b.get("id", ""))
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
		var oldest := str(_applied_order.pop_front())
		_applied_set.erase(oldest)


# ---------------------------------------------------------------------------
# Enchant Table contract (shelf scaling, XP levels, reagent & no-burn fee)
# ---------------------------------------------------------------------------

static func enchant_preview(shelf_count: int, seed_val: int) -> Dictionary:
	var shelves := clampi(shelf_count, 0, 15)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var base := rng.randi_range(1, 8) + int(shelves / 2) + rng.randi_range(0, shelves)
	var tier1 := maxi(1, int(base / 3))
	var tier2 := maxi(2, int((base * 2) / 3) + 1)
	var tier3 := maxi(tier2 + 1, maxi(base, shelves * 2))
	return {
		"ok": true,
		"shelves": shelves,
		"seed": seed_val,
		"tiers": [
			{"slot": 0, "xp_level_cost": 1, "power": tier1, "reagent_cost": 1},
			{"slot": 1, "xp_level_cost": 2, "power": tier2, "reagent_cost": 2},
			{"slot": 2, "xp_level_cost": 3, "power": tier3, "reagent_cost": 3},
		],
		"focus_order": ["slot_0", "slot_1", "slot_2", "confirm", "cancel"],
	}


func apply_enchant_tx(
		player_xp_levels: int,
		reagent_count: int,
		tier_spec: Dictionary,
		wallets: Dictionary,
		payer_key: String,
		fee_recipient_key: String,
		fee_coins: int = 0,
		opts: Dictionary = {}) -> Dictionary:
	var idem := str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}
	var need_xp := int(tier_spec.get("xp_level_cost", 1))
	var need_reag := int(tier_spec.get("reagent_cost", 1))
	if player_xp_levels < need_xp:
		return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_xp"}
	if reagent_count < need_reag:
		return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_reagent"}
	if fee_coins > 0:
		if fee_recipient_key.is_empty() or not wallets.has(fee_recipient_key):
			return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_fee_recipient"}
		if not wallets.has(payer_key) or int(wallets[payer_key]) < fee_coins:
			return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_funds"}
		wallets[payer_key] = int(wallets[payer_key]) - fee_coins
		wallets[fee_recipient_key] = int(wallets[fee_recipient_key]) + fee_coins
	if not idem.is_empty():
		_record_applied(idem)
	return {
		"ok": true,
		"status": STATUS_APPLIED,
		"xp_remaining": player_xp_levels - need_xp,
		"reagent_remaining": reagent_count - need_reag,
		"power": int(tier_spec.get("power", 1)),
		"fee_paid": fee_coins,
	}


# ---------------------------------------------------------------------------
# Anvil contract (prior-work penalty curve & too-costly guard)
# ---------------------------------------------------------------------------

static func prior_work_penalty(prior_uses: int) -> int:
	var n := clampi(prior_uses, 0, 10)
	return (1 << n) - 1


static func anvil_quote(prior_uses_a: int, prior_uses_b: int, base_cost: int, is_repair: bool = true) -> Dictionary:
	var penalty := prior_work_penalty(prior_uses_a) + (0 if is_repair else prior_work_penalty(prior_uses_b))
	var total := maxi(1, base_cost) + penalty
	var too_costly := total > ANVIL_MAX_COST
	return {
		"ok": not too_costly,
		"reason": "too_costly" if too_costly else "",
		"xp_cost": total,
		"prior_work_penalty": penalty,
		"next_prior_uses": maxi(prior_uses_a, prior_uses_b) + 1,
		"too_costly": too_costly,
		"focus_order": ["input_a", "input_b", "rename", "confirm", "cancel"],
	}


# ---------------------------------------------------------------------------
# Brewing Cauldron contract (fuel, 3-slot flasks, interrupt refund)
# ---------------------------------------------------------------------------

static func create_cauldron_state() -> Dictionary:
	return {
		"fuel": 0,
		"brew_progress": 0,
		"active": false,
		"heat_band": "cold",
		"ingredient": "",
		"flasks": ["", "", ""],
		"focus_order": ["ingredient", "flask_0", "flask_1", "flask_2", "fuel", "cancel"],
	}


static func step_cauldron(state: Dictionary, delta_ticks: int) -> Dictionary:
	var s := state.duplicate(true)
	if not bool(s["active"]) or str(s["ingredient"]).is_empty():
		s["heat_band"] = "cold"
		return s
	if int(s["fuel"]) <= 0:
		s["active"] = false
		s["heat_band"] = "cold"
		return s
	s["heat_band"] = "simmering"
	s["brew_progress"] = mini(CAULDRON_BREW_TICKS, int(s["brew_progress"]) + maxi(0, delta_ticks))
	if int(s["brew_progress"]) >= CAULDRON_BREW_TICKS:
		s["fuel"] = maxi(0, int(s["fuel"]) - 1)
		s["brew_progress"] = 0
		s["active"] = false
		s["heat_band"] = "complete"
		s["ingredient"] = ""
	return s


static func cancel_cauldron(state: Dictionary) -> Dictionary:
	var s := state.duplicate(true)
	var refunded_ingredient := str(s["ingredient"])
	s["ingredient"] = ""
	s["brew_progress"] = 0
	s["active"] = false
	s["heat_band"] = "cold"
	return {"state": s, "refunded_ingredient": refunded_ingredient}


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_wiring_event(opts: Dictionary = {}) -> Dictionary:
	var seq := int(opts.get("seq", _event_seq))
	if seq >= _event_seq:
		_event_seq = seq + 1
	var ts_ms := int(opts.get("ts", 0))
	var inst := str(opts.get("node_id", node_id))
	var actor := str(opts.get("actor_npub", node_pubkey))
	var prev_id := str(opts.get("prev", str(_last_version.get("id", ""))))
	var idem := str(opts.get("idempotency_key", "%s:%s:%d:%d" % [inst, DOMAIN, seq, ts_ms]))
	var inner := {
		"seq": seq,
		"instance": inst,
		"ts": ts_ms,
		"type": "ENCHANT_BREW_SYNC",
		"prev": prev_id,
		"data": {
			"domain": DOMAIN,
			"idempotency-key": idem,
			"actor-npub": actor,
			"payload": to_dict(),
		},
	}
	var content_json := JSON.stringify(inner)
	var eid := ("%s\n%d\n%s\n%d\n%s\n%s" % [DOMAIN, seq, inst, ts_ms, prev_id, content_json]).sha256_text()
	return {
		"id": eid,
		"pubkey": actor,
		"kind": KIND_APP_DATA,
		"created_at": int(ts_ms / 1000) if ts_ms > 0 else 0,
		"tags": [["d", "argutara-" + DOMAIN], ["t", "argutus-fed"], ["node", inst]],
		"content": content_json,
		"sig": str(opts.get("sig", "")),
	}


func import_wiring_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != KIND_APP_DATA:
		return {"ok": false, "status": STATUS_INVALID, "reason": "wrong_kind"}
	var eid := str(event.get("id", "")).strip_edges()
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
	var candidate := {
		"seq": int(inner.get("seq", 0)),
		"ts": int(inner.get("ts", 0)),
		"node_id": str(inner.get("instance", "")),
		"id": eid,
	}
	if not _last_version.is_empty() and _compare_version(candidate, _last_version) <= 0:
		_record_applied(eid)
		return {"ok": false, "status": STATUS_STALE, "event_id": eid}
	var res := from_dict(data.get("payload", {}))
	if not bool(res.get("ok", false)):
		return {"ok": false, "status": STATUS_INVALID, "reason": str(res.get("reason", "restore_failed"))}
	_last_version = candidate
	_record_applied(eid)
	return {"ok": true, "status": STATUS_APPLIED, "event_id": eid}


func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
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
	var _script = load("res://scripts/enchant_brew_wiring.gd")
	var eb = _script.new()
	eb.node_id = "argutara"
	_expect(failures, not eb.director_enabled, "director_enabled must default false")

	# 1. Deterministic enchant preview & no-burn fee tx
	var p1 = enchant_preview(15, 777)
	var p2 = enchant_preview(15, 777)
	_expect(failures, JSON.stringify(p1["tiers"]) == JSON.stringify(p2["tiers"]), "preview must be deterministic")
	var wallets = {"npub1alice": 50, "shrine:fee": 0}
	var bad_tx = eb.apply_enchant_tx(10, 5, p1["tiers"][2], wallets, "npub1alice", "", 10)
	_expect(failures, str(bad_tx["status"]) == STATUS_REJECTED_BURN, "fee > 0 without recipient must reject")
	var ok_tx = eb.apply_enchant_tx(10, 5, p1["tiers"][2], wallets, "npub1alice", "shrine:fee", 10, {"idempotency_key": "enc:1"})
	_expect(failures, bool(ok_tx["ok"]) and int(wallets["shrine:fee"]) == 10 and int(ok_tx["xp_remaining"]) == 7,
		"enchant tx math mismatch")
	_expect(failures, str(eb.apply_enchant_tx(10, 5, p1["tiers"][2], wallets, "npub1alice", "shrine:fee", 10, {"idempotency_key": "enc:1"})["status"]) == STATUS_DUPLICATE,
		"duplicate enchant key must drop")

	# 2. Anvil prior-work penalty & too-costly guard
	_expect(failures, prior_work_penalty(0) == 0 and prior_work_penalty(3) == 7, "prior-work penalty curve mismatch")
	_expect(failures, bool(anvil_quote(2, 0, 5, true)["ok"]), "affordable anvil quote should pass")
	_expect(failures, bool(anvil_quote(6, 0, 5, true)["too_costly"]), "excessive anvil cost must trigger too_costly")

	# 3. Brewing cauldron progression & lossless cancel refund
	var ca = create_cauldron_state()
	ca["fuel"] = 2
	ca["ingredient"] = "herb:veil_spore"
	ca["active"] = true
	var mid = step_cauldron(ca, 200)
	_expect(failures, str(mid["heat_band"]) == "simmering" and int(mid["brew_progress"]) == 200, "cauldron mid-brew mismatch")
	var can = cancel_cauldron(mid)
	_expect(failures, str(can["refunded_ingredient"]) == "herb:veil_spore" and int(can["state"]["brew_progress"]) == 0,
		"cancel must refund ingredient cleanly")
	var done = step_cauldron(mid, 250)
	_expect(failures, str(done["heat_band"]) == "complete" and int(done["fuel"]) == 1, "completed brew consumes 1 fuel")

	# 4. Federation export/import & JSON round-trip
	var ev = eb.export_wiring_event({"seq": 2, "ts": 1000, "node_id": "argutara"})
	var eb2 = _script.new()
	_expect(failures, str(eb2.import_wiring_event(ev)["status"]) == STATUS_APPLIED, "import failed")
	_expect(failures, str(eb2.import_wiring_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate must drop")

	return failures
