class_name RunewireDepth
extends RefCounted
## Clean-room Runewire timing, push-plates, block-watch observers & measure comparators
## (Parity Phase, Lane 1): standalone, main.gd-free module on contrib/gemini/runewire-depth.
##
## Rules:
## - Quasi-connectivity is explicitly DISABLED (clean-room determinism per DESIGN/MC_PARITY_STUDY).
## - Push-plate limit: MAX_PUSH_BLOCKS := 12; immovable block tags blocked cleanly.
## - Signal strength range: 0..15.
## - Federation sync-serializable (kind 30078, d=argutara-runewire, MAX_APPLIED_IDS := 8192).
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "runewire"

const MAX_SIGNAL := 15
const MAX_PUSH_BLOCKS := 12
const QUASI_CONNECTIVITY_ENABLED := false
const REPEATER_MIN_DELAY := 1
const REPEATER_MAX_DELAY := 4
const OBSERVER_PULSE_TICKS := 1
const IMMOVABLE_TAGS := ["bedrock", "obsidian", "portal_frame", "claim_anchor", "grave_marker"]

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

var tick_now: int = 0
## Scheduled signal events: Array of {fire_tick: int, target_id: String, strength: int, source: String}
var queue: Array = []

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}


# ---------------------------------------------------------------------------
# Pure signal timing queue (game-tick vs signal-tick repeaters)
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


func schedule_signal(target_id: String, strength: int, delay_ticks: int, source: String = "relay") -> Dictionary:
	var tid := target_id.strip_edges()
	if tid.is_empty():
		return {"ok": false, "reason": "empty_target"}
	var d := clampi(delay_ticks, 0, 200)
	var ev := {
		"fire_tick": tick_now + d,
		"target_id": tid,
		"strength": clampi(strength, 0, MAX_SIGNAL),
		"source": source,
	}
	queue.append(ev)
	return {"ok": true, "event": ev.duplicate(true)}


func schedule_repeater(target_id: String, strength: int, repeater_setting: int) -> Dictionary:
	var setting := clampi(repeater_setting, REPEATER_MIN_DELAY, REPEATER_MAX_DELAY)
	# 1 signal-tick = 2 game-ticks (20 TPS game loop).
	return schedule_signal(target_id, MAX_SIGNAL if strength > 0 else 0, setting * 2, "repeater")


func advance_ticks(game_ticks: int = 1) -> Array:
	var steps := maxi(0, game_ticks)
	var fired: Array = []
	for _i in range(steps):
		tick_now += 1
		var remain: Array = []
		for ev in queue:
			if int(ev["fire_tick"]) <= tick_now:
				fired.append((ev as Dictionary).duplicate(true))
			else:
				remain.append(ev)
		queue = remain
	return fired


# ---------------------------------------------------------------------------
# Push-plates (standard & sticky; quasi-connectivity disabled)
# ---------------------------------------------------------------------------

static func can_push_blocks(blocks: Array) -> Dictionary:
	if blocks.size() > MAX_PUSH_BLOCKS:
		return {"ok": false, "reason": "exceeds_max_push_blocks", "count": blocks.size()}
	for b in blocks:
		var tag := str(b).strip_edges().to_lower()
		if IMMOVABLE_TAGS.has(tag):
			return {"ok": false, "reason": "immovable_block:" + tag}
	return {"ok": true, "reason": "", "count": blocks.size()}


func push_plate_action(blocks: Array, is_sticky: bool, retracting: bool) -> Dictionary:
	if retracting and not is_sticky:
		return {"ok": true, "moved": [], "delay_ticks": 2, "quasi_connectivity": QUASI_CONNECTIVITY_ENABLED}
	var chk := can_push_blocks(blocks)
	if not bool(chk["ok"]):
		return {"ok": false, "reason": str(chk["reason"]), "moved": [], "quasi_connectivity": QUASI_CONNECTIVITY_ENABLED}
	return {
		"ok": true,
		"moved": blocks.duplicate(),
		"delay_ticks": 2,
		"sticky": is_sticky,
		"retracting": retracting,
		"quasi_connectivity": QUASI_CONNECTIVITY_ENABLED,
	}


# ---------------------------------------------------------------------------
# Block-watch observer (1-tick pulse of strength 15 + cooldown)
# ---------------------------------------------------------------------------

static func observer_pulse(
		prev_state: String,
		new_state: String,
		last_trigger_tick: int,
		now_tick: int,
		cooldown_ticks: int = 2) -> Dictionary:
	if prev_state == new_state:
		return {"triggered": false, "strength": 0, "pulse_ticks": 0, "next_trigger_tick": last_trigger_tick}
	if last_trigger_tick >= 0 and (now_tick - last_trigger_tick) < cooldown_ticks:
		return {"triggered": false, "strength": 0, "pulse_ticks": 0, "next_trigger_tick": last_trigger_tick}
	return {
		"triggered": true,
		"strength": MAX_SIGNAL,
		"pulse_ticks": OBSERVER_PULSE_TICKS,
		"next_trigger_tick": now_tick,
	}


# ---------------------------------------------------------------------------
# Measure comparator (compare / subtract / container fill readout 0..15)
# ---------------------------------------------------------------------------

static func comparator_output(rear: int, left: int, right: int, subtract_mode: bool = false) -> int:
	var r := clampi(rear, 0, MAX_SIGNAL)
	var side_max := maxi(clampi(left, 0, MAX_SIGNAL), clampi(right, 0, MAX_SIGNAL))
	if subtract_mode:
		return maxi(0, r - side_max)
	return r if r >= side_max else 0


static func container_fill_signal(item_count: int, capacity: int) -> int:
	if capacity <= 0 or item_count <= 0:
		return 0
	var ratio := clampf(float(item_count) / float(capacity), 0.0, 1.0)
	return clampi(int(ceil(ratio * 14.0)) + (1 if item_count > 0 else 0) - 1, 0, MAX_SIGNAL)


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_runewire_event(opts: Dictionary = {}) -> Dictionary:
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
		"type": "RUNEWIRE_SYNC",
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


func import_runewire_event(event: Dictionary) -> Dictionary:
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
	var payload_v: Variant = data.get("payload", {})
	if not (payload_v is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_payload"}
	var candidate := {
		"seq": int(inner.get("seq", 0)),
		"ts": int(inner.get("ts", 0)),
		"node_id": str(inner.get("instance", "")),
		"id": eid,
	}
	if not _last_version.is_empty() and _compare_version(candidate, _last_version) <= 0:
		_record_applied(eid)
		return {"ok": false, "status": STATUS_STALE, "event_id": eid}
	var res := from_dict(payload_v)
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
		"tick_now": tick_now,
		"queue": queue.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	tick_now = maxi(0, int(data.get("tick_now", 0)))
	if data.get("queue", []) is Array:
		queue = (data["queue"] as Array).duplicate(true)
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
	var _script = load("res://scripts/runewire_depth.gd")
	var rw = _script.new()
	rw.node_id = "argutara"
	_expect(failures, not rw.director_enabled, "director_enabled must default false")
	_expect(failures, not QUASI_CONNECTIVITY_ENABLED, "quasi-connectivity must stay disabled")

	# 1. Repeater timing queue (setting 2 = 4 game ticks)
	rw.schedule_repeater("lamp:1", 8, 2)
	_expect(failures, rw.advance_ticks(3).is_empty(), "repeater should not fire at tick 3")
	var fired = rw.advance_ticks(1)
	_expect(failures, fired.size() == 1 and int(fired[0]["strength"]) == 15, "repeater fires full 15 at tick 4")

	# 2. Push-plate rules (max 12 blocks & immovable tags)
	var ok_push = rw.push_plate_action(["stone", "planks"], true, false)
	_expect(failures, bool(ok_push["ok"]) and (ok_push["moved"] as Array).size() == 2, "valid push failed")
	_expect(failures, not bool(can_push_blocks(["obsidian"])["ok"]), "obsidian must be immovable")
	var too_many = []
	var i = 0
	while i < 13:
		too_many.append("stone")
		i += 1
	_expect(failures, not bool(can_push_blocks(too_many)["ok"]), "13 blocks must exceed MAX_PUSH_BLOCKS")

	# 3. Block-watch observer
	var o1 = observer_pulse("off", "on", -1, 10)
	_expect(failures, bool(o1["triggered"]) and int(o1["strength"]) == 15 and int(o1["pulse_ticks"]) == 1, "observer pulse mismatch")
	var o2 = observer_pulse("on", "off", 10, 11, 2)
	_expect(failures, not bool(o2["triggered"]), "observer cooldown should block retrigger")

	# 4. Measure comparator & container fill
	_expect(failures, comparator_output(10, 7, 8, false) == 10, "compare mode rear>=max")
	_expect(failures, comparator_output(5, 7, 8, false) == 0, "compare mode rear<max")
	_expect(failures, comparator_output(10, 7, 4, true) == 3, "subtract mode rear-max")
	_expect(failures, container_fill_signal(0, 64) == 0 and container_fill_signal(64, 64) >= 14, "container fill bounds")

	# 5. Federation export/import & JSON round-trip
	var ev = rw.export_runewire_event({"seq": 2, "ts": 1000, "node_id": "argutara"})
	var rw2 = _script.new()
	_expect(failures, str(rw2.import_runewire_event(ev)["status"]) == STATUS_APPLIED, "import failed")
	_expect(failures, str(rw2.import_runewire_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate must drop")
	var parsed = JSON.parse_string(JSON.stringify(rw2.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
