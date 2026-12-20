class_name CitizenSchedules
extends RefCounted
## Daily citizen schedules & promotion bridge (Lane 1 remainder: Argutus in-world depth):
## standalone, main.gd-free module on branch contrib/gemini/citizen-schedules.
##
## Conventions matched to the repo (main @ f7bb93a / v0.23.18):
## - Coordinates: world-block Vector2i(x, z) matching SiteGen and EcsRtsim.
## - World clock: integer minute_of_day in 0..1439 (1440 minutes/day).
## - Director: auto-run default OFF (director_enabled := false).
## - Selftest: static func selftest() -> Array returning failure strings ([] = pass).

const SAVE_VERSION := 1
const DIRECTOR_DEFAULT_ENABLED := false
const MINUTES_PER_DAY := 1440

const ACT_SLEEP := "sleep"
const ACT_COMMUTE := "commute"
const ACT_WORK := "work"
const ACT_MARKET := "market"
const ACT_TAVERN := "tavern"
const ACT_GUARD := "guard"
const ACT_SHELTER := "shelter"

const ROLES := [
	"farmer",
	"merchant",
	"blacksmith",
	"guard",
	"priest",
	"builder",
	"scribe",
	"mayor",
]

## Each block: [start_min, end_min, activity, anchor_key].
## Wraps cleanly around midnight via half-open [start, end) or wrap-around ranges.
const ROLE_SCHEDULES := {
	"farmer": [
		[0, 330, ACT_SLEEP, "home"],
		[330, 360, ACT_COMMUTE, "work"],
		[360, 720, ACT_WORK, "work"],
		[720, 810, ACT_MARKET, "market"],
		[810, 1080, ACT_WORK, "work"],
		[1080, 1260, ACT_TAVERN, "tavern"],
		[1260, 1440, ACT_SLEEP, "home"],
	],
	"merchant": [
		[0, 390, ACT_SLEEP, "home"],
		[390, 420, ACT_COMMUTE, "market"],
		[420, 1140, ACT_MARKET, "market"],
		[1140, 1290, ACT_TAVERN, "tavern"],
		[1290, 1440, ACT_SLEEP, "home"],
	],
	"blacksmith": [
		[0, 360, ACT_SLEEP, "home"],
		[360, 390, ACT_COMMUTE, "work"],
		[390, 750, ACT_WORK, "work"],
		[750, 810, ACT_MARKET, "market"],
		[810, 1110, ACT_WORK, "work"],
		[1110, 1290, ACT_TAVERN, "tavern"],
		[1290, 1440, ACT_SLEEP, "home"],
	],
	"guard": [
		[0, 360, ACT_GUARD, "plaza"],
		[360, 720, ACT_SLEEP, "home"],
		[720, 750, ACT_COMMUTE, "plaza"],
		[750, 1080, ACT_GUARD, "plaza"],
		[1080, 1170, ACT_TAVERN, "tavern"],
		[1170, 1440, ACT_GUARD, "plaza"],
	],
	"priest": [
		[0, 360, ACT_SLEEP, "home"],
		[360, 390, ACT_COMMUTE, "work"],
		[390, 690, ACT_WORK, "work"],
		[690, 840, ACT_MARKET, "plaza"],
		[840, 1110, ACT_WORK, "work"],
		[1110, 1230, ACT_TAVERN, "tavern"],
		[1230, 1440, ACT_SLEEP, "home"],
	],
	"builder": [
		[0, 360, ACT_SLEEP, "home"],
		[360, 390, ACT_COMMUTE, "work"],
		[390, 720, ACT_WORK, "work"],
		[720, 780, ACT_MARKET, "market"],
		[780, 1080, ACT_WORK, "work"],
		[1080, 1260, ACT_TAVERN, "tavern"],
		[1260, 1440, ACT_SLEEP, "home"],
	],
	"scribe": [
		[0, 420, ACT_SLEEP, "home"],
		[420, 450, ACT_COMMUTE, "work"],
		[450, 750, ACT_WORK, "work"],
		[750, 840, ACT_MARKET, "market"],
		[840, 1110, ACT_WORK, "work"],
		[1110, 1290, ACT_TAVERN, "tavern"],
		[1290, 1440, ACT_SLEEP, "home"],
	],
	"mayor": [
		[0, 420, ACT_SLEEP, "home"],
		[420, 450, ACT_COMMUTE, "plaza"],
		[450, 720, ACT_WORK, "plaza"],
		[720, 900, ACT_MARKET, "market"],
		[900, 1140, ACT_WORK, "work"],
		[1140, 1320, ACT_TAVERN, "tavern"],
		[1320, 1440, ACT_SLEEP, "home"],
	],
}

## Registered citizens keyed by citizen_id (String -> Dictionary).
var citizens: Dictionary = {}

## Currently materialized (promoted) body IDs bridging EcsRtsim on_promote / on_demote.
var promoted_ids: Dictionary = {}

## Active alert override mode: "", "storm", "raid", or "emergency".
var active_alert: String = ""

## Opt-in AI Director auto-run toggle. Default OFF.
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED


# ---------------------------------------------------------------------------
# Pure schedule evaluation
# ---------------------------------------------------------------------------

static func schedule_for_role(role: String) -> Array:
	var key := role.strip_edges().to_lower()
	return ROLE_SCHEDULES.get(key, ROLE_SCHEDULES["farmer"])


static func slot_at(role: String, minute_of_day: int) -> Dictionary:
	var m := posmod(minute_of_day, MINUTES_PER_DAY)
	var sched := schedule_for_role(role)
	for entry_v in sched:
		var entry: Array = entry_v
		var s := int(entry[0])
		var e := int(entry[1])
		if m >= s and m < e:
			return {
				"start_minute": s,
				"end_minute": e,
				"activity": str(entry[2]),
				"anchor_key": str(entry[3]),
			}
	return {"start_minute": 0, "end_minute": MINUTES_PER_DAY, "activity": ACT_SLEEP, "anchor_key": "home"}


# ---------------------------------------------------------------------------
# Citizen registry & anchor resolution
# ---------------------------------------------------------------------------

func register_citizen(
		citizen_id: String,
		name: String,
		role: String,
		faction: String,
		anchors: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	var cid := citizen_id.strip_edges()
	if cid.is_empty():
		return {"ok": false, "reason": "empty_citizen_id"}
	if citizens.has(cid):
		return {"ok": false, "reason": "duplicate_citizen_id"}
	var r := role.strip_edges().to_lower()
	if not ROLES.has(r):
		return {"ok": false, "reason": "unknown_role"}
	var home: Vector2i = anchors.get("home", Vector2i.ZERO)
	var clean_anchors := {
		"home": home,
		"work": anchors.get("work", home),
		"market": anchors.get("market", home),
		"tavern": anchors.get("tavern", home),
		"plaza": anchors.get("plaza", home),
		"shelter": anchors.get("shelter", home),
	}
	var rec := {
		"id": cid,
		"name": name.strip_edges() if not name.strip_edges().is_empty() else cid,
		"role": r,
		"faction": faction.strip_edges(),
		"village_id": str(opts.get("village_id", "")),
		"anchors": clean_anchors,
		"override_activity": "",
		"override_anchor": "",
	}
	citizens[cid] = rec
	return {"ok": true, "reason": "", "citizen": rec.duplicate(true)}


func get_citizen(citizen_id: String) -> Dictionary:
	if not citizens.has(citizen_id):
		return {}
	return (citizens[citizen_id] as Dictionary).duplicate(true)


func set_alert_mode(mode: String) -> Dictionary:
	var m := mode.strip_edges().to_lower()
	if m != "" and m != "storm" and m != "raid" and m != "emergency":
		return {"ok": false, "reason": "invalid_alert_mode"}
	active_alert = m
	return {"ok": true, "reason": "", "active_alert": active_alert}


func set_citizen_override(citizen_id: String, activity: String, anchor_key: String = "shelter") -> Dictionary:
	if not citizens.has(citizen_id):
		return {"ok": false, "reason": "citizen_not_found"}
	var c: Dictionary = citizens[citizen_id]
	c["override_activity"] = activity.strip_edges().to_lower()
	c["override_anchor"] = anchor_key.strip_edges().to_lower()
	return {"ok": true, "reason": ""}


func clear_citizen_override(citizen_id: String) -> Dictionary:
	return set_citizen_override(citizen_id, "", "")


## Evaluates where a citizen should be at `minute_of_day`.
## Alert precedence: citizen override > global alert (guards hold plaza on raid;
## everyone else takes shelter) > normal role schedule.
func resolve_target(citizen_id: String, minute_of_day: int, opts: Dictionary = {}) -> Dictionary:
	if not citizens.has(citizen_id):
		return {"ok": false, "reason": "citizen_not_found"}
	var c: Dictionary = citizens[citizen_id]
	var anchors: Dictionary = c["anchors"]
	var role := str(c["role"])
	var activity := ""
	var anchor_key := ""
	var source := "schedule"

	var ov_act := str(c.get("override_activity", ""))
	var alert := str(opts.get("alert", active_alert)).strip_edges().to_lower()
	if not ov_act.is_empty():
		activity = ov_act
		anchor_key = str(c.get("override_anchor", "shelter"))
		source = "citizen_override"
	elif not alert.is_empty():
		if alert == "raid" and role == "guard":
			activity = ACT_GUARD
			anchor_key = "plaza"
			source = "alert_raid_guard"
		else:
			activity = ACT_SHELTER
			anchor_key = "shelter"
			source = "alert_" + alert
	else:
		var slot := slot_at(role, minute_of_day)
		activity = str(slot["activity"])
		anchor_key = str(slot["anchor_key"])

	if not anchors.has(anchor_key):
		anchor_key = "home"
	var target_pos: Vector2i = anchors[anchor_key]
	return {
		"ok": true,
		"citizen_id": citizen_id,
		"name": str(c["name"]),
		"role": role,
		"activity": activity,
		"anchor_key": anchor_key,
		"target_pos": target_pos,
		"source": source,
		"promoted": promoted_ids.has(citizen_id),
	}


# ---------------------------------------------------------------------------
# EcsRtsim on_promote / on_demote bridge helpers
# ---------------------------------------------------------------------------

func on_promote(citizen_id: String, minute_of_day: int, opts: Dictionary = {}) -> Dictionary:
	var target := resolve_target(citizen_id, minute_of_day, opts)
	if not bool(target.get("ok", false)):
		return target
	promoted_ids[citizen_id] = true
	target["promoted"] = true
	target["action"] = "materialize_body"
	return target


func on_demote(citizen_id: String) -> Dictionary:
	var was_promoted := promoted_ids.has(citizen_id)
	promoted_ids.erase(citizen_id)
	return {
		"ok": true,
		"citizen_id": citizen_id,
		"was_promoted": was_promoted,
		"action": "despawn_body",
	}


# ---------------------------------------------------------------------------
# Controller / KBM UI inspection snapshot
# ---------------------------------------------------------------------------

func build_citizen_ui_snapshot(citizen_id: String, minute_of_day: int) -> Dictionary:
	if not citizens.has(citizen_id):
		return {"ok": false, "reason": "citizen_not_found"}
	var c: Dictionary = citizens[citizen_id]
	var current := resolve_target(citizen_id, minute_of_day)
	var rows: Array = []
	var idx := 0
	for entry_v in schedule_for_role(str(c["role"])):
		var e: Array = entry_v
		var m := posmod(minute_of_day, MINUTES_PER_DAY)
		var is_now := m >= int(e[0]) and m < int(e[1])
		rows.append({
			"index": idx,
			"start_minute": int(e[0]),
			"end_minute": int(e[1]),
			"activity": str(e[2]),
			"anchor_key": str(e[3]),
			"is_current": is_now,
		})
		idx += 1
	return {
		"ok": true,
		"citizen_id": citizen_id,
		"name": str(c["name"]),
		"role": str(c["role"]),
		"faction": str(c["faction"]),
		"village_id": str(c["village_id"]),
		"active_alert": active_alert,
		"current_activity": str(current["activity"]),
		"current_anchor": str(current["anchor_key"]),
		"target_pos": current["target_pos"],
		"promoted": promoted_ids.has(citizen_id),
		"initial_focus_index": 0 if not rows.is_empty() else -1,
		"controls": {"confirm": "inspect", "alt": "follow", "back": "close"},
		"rows": rows,
	}


# ---------------------------------------------------------------------------
# Hermetic JSON-safe serialization (zero disk I/O)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var list: Array = []
	var keys := citizens.keys()
	keys.sort()
	for cid in keys:
		var c: Dictionary = citizens[cid]
		var anchors: Dictionary = c["anchors"]
		var a_out := {}
		for ak in anchors.keys():
			var p: Vector2i = anchors[ak]
			a_out[str(ak)] = [p.x, p.y]
		list.append({
			"id": str(c["id"]),
			"name": str(c["name"]),
			"role": str(c["role"]),
			"faction": str(c["faction"]),
			"village_id": str(c["village_id"]),
			"anchors": a_out,
			"override_activity": str(c["override_activity"]),
			"override_anchor": str(c["override_anchor"]),
		})
	var prom := promoted_ids.keys()
	prom.sort()
	return {
		"version": SAVE_VERSION,
		"director_enabled": director_enabled,
		"active_alert": active_alert,
		"promoted_ids": prom,
		"citizens": list,
	}


func from_dict(data: Dictionary) -> Dictionary:
	var ver := int(data.get("version", -1))
	if ver != SAVE_VERSION:
		return {"ok": false, "loaded": 0, "skipped": 0, "errors": ["unsupported_version:%d" % ver]}
	citizens.clear()
	promoted_ids.clear()
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	var alert := str(data.get("active_alert", ""))
	active_alert = alert if (alert == "" or alert == "storm" or alert == "raid" or alert == "emergency") else ""
	var list_v: Variant = data.get("citizens", [])
	if not (list_v is Array):
		return {"ok": false, "loaded": 0, "skipped": 0, "errors": ["invalid_citizens_list"]}
	var errors: Array = []
	var loaded := 0
	var skipped := 0
	for item_v in list_v:
		if not (item_v is Dictionary):
			skipped += 1
			errors.append("non_dict_citizen")
			continue
		var item: Dictionary = item_v
		var a_in: Variant = item.get("anchors", {})
		var anchors := {}
		if a_in is Dictionary:
			for ak in (a_in as Dictionary).keys():
				var pv: Variant = a_in[ak]
				if pv is Array and (pv as Array).size() == 2:
					anchors[str(ak)] = Vector2i(int(pv[0]), int(pv[1]))
		var res := register_citizen(
			str(item.get("id", "")),
			str(item.get("name", "")),
			str(item.get("role", "")),
			str(item.get("faction", "")),
			anchors,
			{"village_id": str(item.get("village_id", ""))})
		if not bool(res.get("ok", false)):
			skipped += 1
			errors.append(str(res.get("reason", "register_failed")))
			continue
		var cid := str(item.get("id", ""))
		if not str(item.get("override_activity", "")).is_empty():
			set_citizen_override(cid, str(item.get("override_activity", "")), str(item.get("override_anchor", "shelter")))
		loaded += 1
	var prom_v: Variant = data.get("promoted_ids", [])
	if prom_v is Array:
		for pid in prom_v:
			var ps := str(pid)
			if citizens.has(ps):
				promoted_ids[ps] = true
	return {"ok": true, "loaded": loaded, "skipped": skipped, "errors": errors}


# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures: Array = []
	var cs = load("res://scripts/citizen_schedules.gd").new()
	_expect(failures, not cs.director_enabled, "director_enabled must default OFF")

	# 1. Every role covers full 0..1439 cleanly
	for r in ROLES:
		var s := slot_at(r, 0)
		var noon := slot_at(r, 720)
		var late := slot_at(r, 1439)
		_expect(failures, not str(s["activity"]).is_empty(), "role %s midnight activity empty" % r)
		_expect(failures, not str(noon["activity"]).is_empty(), "role %s noon activity empty" % r)
		_expect(failures, not str(late["activity"]).is_empty(), "role %s 23:59 activity empty" % r)

	# 2. Register citizens & validate role
	var anchors := {
		"home": Vector2i(10, 10),
		"work": Vector2i(20, 12),
		"market": Vector2i(30, 15),
		"tavern": Vector2i(25, 25),
		"plaza": Vector2i(28, 20),
		"shelter": Vector2i(10, 10),
	}
	_expect(failures, bool(cs.register_citizen("cit:1", "Alden", "farmer", "Argutus", anchors, {"village_id": "village:0,0"})["ok"]),
		"register farmer failed")
	_expect(failures, bool(cs.register_citizen("cit:2", "Bram", "guard", "Argutus", anchors, {"village_id": "village:0,0"})["ok"]),
		"register guard failed")
	_expect(failures, not bool(cs.register_citizen("cit:bad", "X", "dragon", "Argutus", anchors)["ok"]),
		"unknown role must be rejected")

	# 3. Normal schedule resolution
	var t_sleep = cs.resolve_target("cit:1", 60)
	_expect(failures, str(t_sleep["activity"]) == ACT_SLEEP and t_sleep["target_pos"] == Vector2i(10, 10), "farmer 01:00 sleep")
	var t_work = cs.resolve_target("cit:1", 500)
	_expect(failures, str(t_work["activity"]) == ACT_WORK and t_work["target_pos"] == Vector2i(20, 12), "farmer 08:20 work")
	var t_mkt = cs.resolve_target("cit:1", 750)
	_expect(failures, str(t_mkt["activity"]) == ACT_MARKET and t_mkt["target_pos"] == Vector2i(30, 15), "farmer 12:30 market")
	var t_tav = cs.resolve_target("cit:1", 1140)
	_expect(failures, str(t_tav["activity"]) == ACT_TAVERN and t_tav["target_pos"] == Vector2i(25, 25), "farmer 19:00 tavern")

	# 4. Weather / raid alert overrides
	_expect(failures, bool(cs.set_alert_mode("storm")["ok"]), "set storm alert")
	_expect(failures, str(cs.resolve_target("cit:1", 500)["activity"]) == ACT_SHELTER, "farmer shelters in storm")
	_expect(failures, str(cs.resolve_target("cit:2", 500)["activity"]) == ACT_SHELTER, "guard shelters in storm")
	_expect(failures, bool(cs.set_alert_mode("raid")["ok"]), "set raid alert")
	_expect(failures, str(cs.resolve_target("cit:1", 500)["activity"]) == ACT_SHELTER, "farmer shelters in raid")
	_expect(failures, str(cs.resolve_target("cit:2", 500)["activity"]) == ACT_GUARD and cs.resolve_target("cit:2", 500)["target_pos"] == Vector2i(28, 20),
		"guard holds plaza in raid")
	cs.set_alert_mode("")

	# 5. Citizen override precedence
	cs.set_citizen_override("cit:1", ACT_MARKET, "market")
	_expect(failures, str(cs.resolve_target("cit:1", 60)["activity"]) == ACT_MARKET, "citizen override wins")
	cs.clear_citizen_override("cit:1")

	# 6. on_promote / on_demote bridge
	var p = cs.on_promote("cit:1", 500)
	_expect(failures, bool(p["ok"]) and bool(p["promoted"]) and str(p["action"]) == "materialize_body", "on_promote payload")
	_expect(failures, cs.promoted_ids.has("cit:1"), "cit:1 should be tracked as promoted")
	var d = cs.on_demote("cit:1")
	_expect(failures, bool(d["was_promoted"]) and not cs.promoted_ids.has("cit:1"), "on_demote clears promoted")

	# 7. UI snapshot
	var snap = cs.build_citizen_ui_snapshot("cit:1", 500)
	_expect(failures, bool(snap["ok"]) and int(snap["initial_focus_index"]) == 0 and (snap["rows"] as Array).size() == 7,
		"UI snapshot rows/focus mismatch")

	# 8. Hermetic JSON round-trip
	cs.on_promote("cit:2", 500)
	var saved = cs.to_dict()
	var parsed: Variant = JSON.parse_string(JSON.stringify(saved))
	_expect(failures, parsed is Dictionary, "JSON round-trip must parse as Dictionary")
	if parsed is Dictionary:
		var cs2 = load("res://scripts/citizen_schedules.gd").new()
		var lr = cs2.from_dict(parsed)
		_expect(failures, bool(lr["ok"]) and int(lr["loaded"]) == 2 and cs2.promoted_ids.has("cit:2"),
			"from_dict should restore citizens and promoted state")

	return failures
