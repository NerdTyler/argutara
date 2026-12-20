class_name MmoProgression
extends RefCounted
## Levels, skills, XP curves, milestone perks & prestige progression (Round 7, Lane 1):
## standalone, main.gd-free module on branch contrib/gemini/mmo-progression.
##
## Plugin alignment & flagged ambiguity:
## - No public Argutus-mmo repository exists among NerdTyler's 16 public GitHub repos;
##   XP curve coefficients, milestone levels, and prestige bonuses are exposed as
##   clean configurable constants so Gord/Tyler can tune them without refactoring.
## - Prestige reset NEVER burns items/coins or removes earned relic provenance.
## - Federation sync-serializable (kind 30078, d=argutara-mmo, MAX_APPLIED_IDS := 8192).
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "mmo"

const MAX_LEVEL := 100
const XP_BASE := 100
const XP_LINEAR_STEP := 50
const PRESTIGE_MIN_LEVEL := 50
const PRESTIGE_BONUS_PCT_PER_RANK := 5

const SKILLS := [
	"mining",
	"woodcutting",
	"farming",
	"smithing",
	"combat",
	"alchemy",
	"fishing",
	"diplomacy",
	"sorcery",
]

const MILESTONE_PERKS := {
	10: {"id": "perk:novice_stride", "label": "Apprentice's Cadence", "kind": "access"},
	25: {"id": "perk:steady_hand", "label": "Artisan's Focus", "kind": "title"},
	50: {"id": "perk:realm_veteran", "label": "Veteran of The Realm", "kind": "prestige_unlock"},
	75: {"id": "perk:embersteel_aptitude", "label": "Embersteel Mastery", "kind": "title"},
	100: {"id": "perk:hollow_warden", "label": "Voidglass Paragon", "kind": "relic_banner"},
}

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Per-player progression keyed by actor_npub:
## {skills: {skill_id: {xp: int, level: int}}, prestige: int, unlocked_perks: Array, relic_provenance: Array}
var players: Dictionary = {}

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}


# ---------------------------------------------------------------------------
# Pure XP curve & level math
# ---------------------------------------------------------------------------

static func xp_for_level(level: int) -> int:
	if level <= 1:
		return 0
	var total = 0
	for l in range(1, mini(level, MAX_LEVEL)):
		total += XP_BASE + (l - 1) * XP_LINEAR_STEP
	return total


static func level_for_xp(xp: int) -> int:
	var val = maxi(0, xp)
	var lvl = 1
	while lvl < MAX_LEVEL:
		var need = xp_for_level(lvl + 1)
		if val < need:
			break
		lvl += 1
	return lvl


static func prestige_xp_multiplier_pct(prestige_rank: int) -> int:
	return 100 + maxi(0, prestige_rank) * PRESTIGE_BONUS_PCT_PER_RANK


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


func _ensure_player(actor_npub: String) -> Dictionary:
	var key = actor_npub.strip_edges()
	if not players.has(key):
		var sk = {}
		for s in SKILLS:
			sk[s] = {"xp": 0, "level": 1}
		players[key] = {
			"skills": sk,
			"prestige": 0,
			"unlocked_perks": [],
			"relic_provenance": [],
		}
	return players[key]


# ---------------------------------------------------------------------------
# XP grants, milestone perks & lossless prestige reset
# ---------------------------------------------------------------------------

func grant_xp(actor_npub: String, skill_id: String, base_xp: int, opts: Dictionary = {}) -> Dictionary:
	var key = actor_npub.strip_edges()
	var sk = skill_id.strip_edges().to_lower()
	if key.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "empty_npub"}
	if not SKILLS.has(sk):
		return {"ok": false, "status": STATUS_INVALID, "reason": "unknown_skill"}
	if base_xp <= 0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_xp"}
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}

	var p = _ensure_player(key)
	var mult_pct = prestige_xp_multiplier_pct(int(p["prestige"]))
	var awarded = int((base_xp * mult_pct) / 100)
	var rec: Dictionary = p["skills"][sk]
	var prev_lvl = int(rec["level"])
	rec["xp"] = int(rec["xp"]) + awarded
	var next_lvl = level_for_xp(int(rec["xp"]))
	rec["level"] = next_lvl

	var new_perks: Array = []
	var perks: Array = p["unlocked_perks"]
	for ml_v in MILESTONE_PERKS.keys():
		var ml = int(ml_v)
		if next_lvl >= ml:
			var pid = str((MILESTONE_PERKS[ml] as Dictionary)["id"])
			if not perks.has(pid):
				perks.append(pid)
				new_perks.append(pid)

	if not idem.is_empty():
		_record_applied(idem)
	return {
		"ok": true,
		"status": STATUS_APPLIED,
		"skill": sk,
		"awarded_xp": awarded,
		"prev_level": prev_lvl,
		"level": next_lvl,
		"new_perks": new_perks,
	}


func total_level(actor_npub: String) -> int:
	var p = _ensure_player(actor_npub)
	var total = 0
	for s in SKILLS:
		total += int((p["skills"][s] as Dictionary)["level"])
	return total


func record_relic_provenance(actor_npub: String, relic_id: String) -> Dictionary:
	var p = _ensure_player(actor_npub)
	var rid = relic_id.strip_edges()
	if rid.is_empty():
		return {"ok": false, "reason": "empty_relic_id"}
	var prov: Array = p["relic_provenance"]
	if not prov.has(rid):
		prov.append(rid)
	return {"ok": true, "relic_provenance": prov.duplicate()}


## Resets skill XP/levels to 1 and increments prestige rank (+5% XP bonus/rank).
## NEVER touches wallets, items, or earned relic_provenance.
func prestige_reset(actor_npub: String, skill_id: String = "") -> Dictionary:
	var p = _ensure_player(actor_npub)
	var qualifies = false
	if not skill_id.is_empty():
		var sk = skill_id.strip_edges().to_lower()
		if not SKILLS.has(sk):
			return {"ok": false, "reason": "unknown_skill"}
		qualifies = int((p["skills"][sk] as Dictionary)["level"]) >= PRESTIGE_MIN_LEVEL
	else:
		for s in SKILLS:
			if int((p["skills"][s] as Dictionary)["level"]) >= PRESTIGE_MIN_LEVEL:
				qualifies = true
				break
	if not qualifies:
		return {"ok": false, "reason": "below_prestige_level"}

	p["prestige"] = int(p["prestige"]) + 1
	for s in SKILLS:
		p["skills"][s] = {"xp": 0, "level": 1}
	return {
		"ok": true,
		"prestige": int(p["prestige"]),
		"xp_multiplier_pct": prestige_xp_multiplier_pct(int(p["prestige"])),
		"relic_provenance_preserved": (p["relic_provenance"] as Array).size(),
	}


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_mmo_event(actor_npub: String, opts: Dictionary = {}) -> Dictionary:
	var key = actor_npub.strip_edges()
	var p = _ensure_player(key).duplicate(true)
	var seq = int(opts.get("seq", _event_seq))
	if seq >= _event_seq:
		_event_seq = seq + 1
	var ts_ms = int(opts.get("ts", 0))
	var inst = str(opts.get("node_id", node_id))
	var prev_id = str(opts.get("prev", str(_last_version.get("id", ""))))
	var idem = str(opts.get("idempotency_key", "%s:%s:%s:%d" % [inst, DOMAIN, key, seq]))
	var inner = {
		"seq": seq,
		"instance": inst,
		"ts": ts_ms,
		"type": "MMO_SYNC",
		"prev": prev_id,
		"data": {
			"domain": DOMAIN,
			"idempotency-key": idem,
			"actor-npub": key,
			"payload": p,
		},
	}
	var content_json = JSON.stringify(inner)
	var eid = ("%s\n%d\n%s\n%d\n%s\n%s" % [DOMAIN, seq, inst, ts_ms, prev_id, content_json]).sha256_text()
	return {
		"id": eid,
		"pubkey": key,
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


func import_mmo_event(event: Dictionary) -> Dictionary:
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
	var actor = str(data.get("actor-npub", "")).strip_edges()
	if actor.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_actor_npub"}
	var payload_v: Variant = data.get("payload", {})
	if not (payload_v is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_payload"}

	var candidate = {
		"seq": int(inner.get("seq", 0)),
		"ts": int(inner.get("ts", 0)),
		"node_id": str(inner.get("instance", "")),
		"id": eid,
	}
	var cur_ver: Dictionary = _last_version.get(actor, {})
	if not cur_ver.is_empty() and _compare_version(candidate, cur_ver) <= 0:
		_record_applied(eid)
		return {"ok": false, "status": STATUS_STALE, "event_id": eid}
	players[actor] = (payload_v as Dictionary).duplicate(true)
	_last_version[actor] = candidate
	_record_applied(eid)
	return {"ok": true, "status": STATUS_APPLIED, "actor_npub": actor, "event_id": eid}


func build_mmo_ui_snapshot(actor_npub: String) -> Dictionary:
	var p = _ensure_player(actor_npub)
	var rows: Array = []
	for i in range(SKILLS.size()):
		var sk: String = SKILLS[i]
		var rec: Dictionary = p["skills"][sk]
		var lvl = int(rec["level"])
		rows.append({
			"index": i,
			"skill": sk,
			"level": lvl,
			"xp": int(rec["xp"]),
			"next_level_xp": xp_for_level(lvl + 1) if lvl < MAX_LEVEL else 0,
		})
	return {
		"ok": true,
		"actor_npub": actor_npub,
		"total_level": total_level(actor_npub),
		"prestige": int(p["prestige"]),
		"xp_multiplier_pct": prestige_xp_multiplier_pct(int(p["prestige"])),
		"unlocked_perks": (p["unlocked_perks"] as Array).duplicate(),
		"relic_provenance": (p["relic_provenance"] as Array).duplicate(),
		"node_id": node_id,
		"initial_focus_index": 0,
		"controls": {"confirm": "inspect_skill", "alt": "prestige", "back": "close"},
		"rows": rows,
	}


func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"players": players.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	if data.get("players", {}) is Dictionary:
		players = (data["players"] as Dictionary).duplicate(true)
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
	var _script = load("res://scripts/mmo_progression.gd")
	var mp = _script.new()
	var npub = "npub1hero00000000000000000000000000000000000000000000000000000"
	_expect(failures, not mp.director_enabled, "director_enabled must default false")
	_expect(failures, SKILLS.size() == 9, "must have 9 skills")

	# 1. XP curve & grant_xp with idempotency dedup
	var need10 = xp_for_level(10)
	var g1 = mp.grant_xp(npub, "mining", need10, {"idempotency_key": "xp:1"})
	_expect(failures, bool(g1["ok"]) and int(g1["level"]) == 10, "mining should reach level 10")
	_expect(failures, (g1["new_perks"] as Array).has("perk:novice_stride"), "level 10 milestone perk missing")
	_expect(failures, str(mp.grant_xp(npub, "mining", 500, {"idempotency_key": "xp:1"})["status"]) == STATUS_DUPLICATE,
		"duplicate XP key must drop")

	# 2. Prestige preserves relic provenance & grants +5% XP bonus
	mp.record_relic_provenance(npub, "relic:embersteel_crown")
	_expect(failures, not bool(mp.prestige_reset(npub, "mining")["ok"]), "prestige below 50 must fail")
	mp.grant_xp(npub, "mining", xp_for_level(50))
	var pr = mp.prestige_reset(npub, "mining")
	_expect(failures, bool(pr["ok"]) and int(pr["prestige"]) == 1 and int(pr["xp_multiplier_pct"]) == 105,
		"prestige reset should bump rank and multiplier")
	_expect(failures, int(pr["relic_provenance_preserved"]) == 1, "relic provenance must never be burned on prestige")
	var g2 = mp.grant_xp(npub, "smithing", 100)
	_expect(failures, int(g2["awarded_xp"]) == 105, "prestige +5% XP bonus should apply")

	# 3. Federation export/import & LWW
	var ev = mp.export_mmo_event(npub, {"seq": 3, "ts": 1000, "node_id": "argutara"})
	var mp2 = _script.new()
	_expect(failures, str(mp2.import_mmo_event(ev)["status"]) == STATUS_APPLIED, "import MMO event failed")
	_expect(failures, str(mp2.import_mmo_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate event must drop")
	var ev_old = mp.export_mmo_event(npub, {"seq": 1, "ts": 100, "node_id": "vanilla"})
	_expect(failures, str(mp2.import_mmo_event(ev_old)["status"]) == STATUS_STALE, "stale event must reject")

	# 4. UI snapshot & JSON round-trip
	var snap = mp2.build_mmo_ui_snapshot(npub)
	_expect(failures, bool(snap["ok"]) and (snap["rows"] as Array).size() == 9, "UI snapshot row count mismatch")
	var parsed = JSON.parse_string(JSON.stringify(mp2.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
