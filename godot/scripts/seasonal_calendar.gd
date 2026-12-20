# MIT License - Argutara (clean-room contribution)
# Round 8, Lane 7: seasonal-calendar
# Complements Round 4's weather_seasons.gd (does NOT roll or duplicate weather).
# Provides multi-year recurring festivals, harvest days, and omens tied to
# SEASONS (thaw, highsun, reaping, frost) and day_of_season, plus custom
# host/federation scheduling with conflict detection, reminder hooks,
# grid/agenda UI snapshots (KBM + controller parity), and Nostr kind 30078 sync.
# Director hooks default OFF. Zero bosses. Original dark-fantasy names only.

class_name SeasonalCalendar
extends RefCounted

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_DOMAIN := "argutara-seasonal-calendar"
const FED_TAG := "argutus-fed"
const MAX_APPLIED_IDS := 8192
const MAX_REMINDERS := 512

const SEASONS := ["thaw", "highsun", "reaping", "frost"]
const DEFAULT_DAYS_PER_SEASON := 28
const EVENT_CATEGORIES := ["festival", "harvest", "omen", "market", "remembrance", "custom"]
const OMEN_SEVERITIES := ["faint", "marked", "grave"]
const VIEW_MODES := ["agenda", "grid"]
const DEFAULT_DIRECTOR_ENABLED := false

# Built-in recurring annual calendar entries. year == 0 means every year.
# Strictly atmospheric/social/economic hooks — no boss spawns, no weather rolling.
const BUILTIN_EVENTS := [
	{
		"id": "candle_break_vigil",
		"title": "Candle-Break Vigil",
		"category": "festival",
		"season": "thaw",
		"day_of_season": 1,
		"duration_days": 1,
		"year": 0,
		"recurring": true,
		"omen_severity": "",
		"summary": "Lanterns are hung along stone thresholds to mark the retreat of winter rime.",
		"hooks": {"ambient_cue": "lantern_bell", "market_bonus": false},
	},
	{
		"id": "sod_turning_tithe",
		"title": "Sod-Turning Tithe",
		"category": "harvest",
		"season": "thaw",
		"day_of_season": 12,
		"duration_days": 1,
		"year": 0,
		"recurring": true,
		"omen_severity": "",
		"summary": "Villagers bring iron plowshares and seed grain for the first furrow blessing.",
		"hooks": {"ambient_cue": "hearth_horn", "market_bonus": false},
	},
	{
		"id": "pale_mist_reading",
		"title": "Pale Mist Reading",
		"category": "omen",
		"season": "thaw",
		"day_of_season": 21,
		"duration_days": 1,
		"year": 0,
		"recurring": true,
		"omen_severity": "faint",
		"summary": "River-watchers read dawn vapor drifting across the reeds for signs of late frost.",
		"hooks": {"ambient_cue": "distant_chime", "market_bonus": false},
	},
	{
		"id": "brass_hearth_market",
		"title": "Brass Hearth Market",
		"category": "market",
		"season": "highsun",
		"day_of_season": 4,
		"duration_days": 2,
		"year": 0,
		"recurring": true,
		"omen_severity": "",
		"summary": "Itinerant tinkers and chandlers raise linen stalls around the common square.",
		"hooks": {"ambient_cue": "market_bell", "market_bonus": true},
	},
	{
		"id": "zenith_ember_day",
		"title": "Zenith Ember Day",
		"category": "festival",
		"season": "highsun",
		"day_of_season": 14,
		"duration_days": 1,
		"year": 0,
		"recurring": true,
		"omen_severity": "",
		"summary": "The longest daylight is honored with communal ash-free bonfires and reed songs.",
		"hooks": {"ambient_cue": "ember_drum", "market_bonus": false},
	},
	{
		"id": "dry_well_augury",
		"title": "Dry-Well Augury",
		"category": "omen",
		"season": "highsun",
		"day_of_season": 25,
		"duration_days": 1,
		"year": 0,
		"recurring": true,
		"omen_severity": "marked",
		"summary": "Stewards plumb town cisterns and ration salt water if the stone rings hollow.",
		"hooks": {"ambient_cue": "well_knock", "market_bonus": false},
	},
	{
		"id": "first_sheaf_cut",
		"title": "First Sheaf Cut",
		"category": "harvest",
		"season": "reaping",
		"day_of_season": 6,
		"duration_days": 2,
		"year": 0,
		"recurring": true,
		"omen_severity": "",
		"summary": "Barley and spelt bundles are weighed at the granary gate and tallied on oak rods.",
		"hooks": {"ambient_cue": "harvest_horn", "market_bonus": true},
	},
	{
		"id": "cinder_lantern_night",
		"title": "Cinder Lantern Night",
		"category": "remembrance",
		"season": "reaping",
		"day_of_season": 15,
		"duration_days": 1,
		"year": 0,
		"recurring": true,
		"omen_severity": "",
		"summary": "Families float clay oil saucers downstream in memory of quiet kin.",
		"hooks": {"ambient_cue": "soft_vesper", "market_bonus": false},
	},
	{
		"id": "red_moon_reckoning",
		"title": "Red-Moon Reckoning",
		"category": "omen",
		"season": "reaping",
		"day_of_season": 26,
		"duration_days": 1,
		"year": 0,
		"recurring": true,
		"omen_severity": "grave",
		"summary": "Wardens inspect cellar seals and call an early curfew beneath copper-red skies.",
		"hooks": {"ambient_cue": "iron_bell", "market_bonus": false},
	},
	{
		"id": "salt_tallow_fair",
		"title": "Salt and Tallow Fair",
		"category": "market",
		"season": "frost",
		"day_of_season": 5,
		"duration_days": 2,
		"year": 0,
		"recurring": true,
		"omen_severity": "",
		"summary": "Merchants trade cured pork, tallow bricks, and coarse sea salt before roads glaze over.",
		"hooks": {"ambient_cue": "market_bell", "market_bonus": true},
	},
	{
		"id": "long_night_feast",
		"title": "Long-Night Feast",
		"category": "festival",
		"season": "frost",
		"day_of_season": 16,
		"duration_days": 1,
		"year": 0,
		"recurring": true,
		"omen_severity": "",
		"summary": "Hearth halls stay lit until dawn with roasted roots, mulled cider, and hearth tales.",
		"hooks": {"ambient_cue": "hearth_horn", "market_bonus": false},
	},
	{
		"id": "ash_bell_watch",
		"title": "Ash-Bell Watch",
		"category": "omen",
		"season": "frost",
		"day_of_season": 27,
		"duration_days": 1,
		"year": 0,
		"recurring": true,
		"omen_severity": "marked",
		"summary": "Sentries strike the frost-coated gate bell three times at dusk to close the old year.",
		"hooks": {"ambient_cue": "iron_bell", "market_bonus": false},
	},
]

var days_per_season: int = DEFAULT_DAYS_PER_SEASON
var node_id: String = "local-node"
var instance_id: String = "argutara-default"
var director_enabled: bool = DEFAULT_DIRECTOR_ENABLED

var custom_events: Dictionary = {}
var disabled_builtin_ids: Array = []
var reminders: Array = []
var reminder_keys_seen: Dictionary = {}

var applied_ids: Array = []
var applied_id_set: Dictionary = {}
var lww_state: Dictionary = {}
var last_seq: int = 0
var last_event_id: String = ""


func _init(p_days_per_season: int = DEFAULT_DAYS_PER_SEASON, p_node_id: String = "local-node", p_instance_id: String = "argutara-default") -> void:
	days_per_season = max(1, p_days_per_season)
	node_id = p_node_id if not p_node_id.is_empty() else "local-node"
	instance_id = p_instance_id if not p_instance_id.is_empty() else "argutara-default"
	director_enabled = DEFAULT_DIRECTOR_ENABLED


func days_per_year() -> int:
	return days_per_season * SEASONS.size()


func calendar_date_for_day(world_day: int) -> Dictionary:
	var safe_day: int = max(0, world_day)
	var dpy: int = days_per_year()
	var year_index: int = safe_day / dpy
	var day_of_year_zero: int = safe_day % dpy
	var season_index: int = day_of_year_zero / days_per_season
	var day_of_season: int = (day_of_year_zero % days_per_season) + 1
	return {
		"world_day": safe_day,
		"year": year_index + 1,
		"season": SEASONS[season_index],
		"season_index": season_index,
		"day_of_season": day_of_season,
		"day_of_year": day_of_year_zero + 1,
		"days_per_season": days_per_season,
		"days_per_year": dpy,
	}


func world_day_for_date(year: int, season: String, day_of_season: int) -> int:
	var s_idx: int = SEASONS.find(season)
	if s_idx < 0:
		return -1
	if year < 1 or day_of_season < 1 or day_of_season > days_per_season:
		return -1
	return (year - 1) * days_per_year() + s_idx * days_per_season + (day_of_season - 1)


func all_events(include_disabled: bool = false) -> Array:
	var out: Array = []
	for ev in BUILTIN_EVENTS:
		var ev_copy: Dictionary = _duplicate_event(ev)
		ev_copy["source"] = "builtin"
		ev_copy["enabled"] = not disabled_builtin_ids.has(str(ev_copy["id"]))
		if include_disabled or bool(ev_copy["enabled"]):
			out.append(ev_copy)
	var custom_keys: Array = custom_events.keys()
	custom_keys.sort()
	for k in custom_keys:
		var c_copy: Dictionary = _duplicate_event(custom_events[k])
		c_copy["source"] = "custom"
		c_copy["enabled"] = true
		out.append(c_copy)
	return out


func _duplicate_event(ev: Dictionary) -> Dictionary:
	return {
		"id": str(ev.get("id", "")),
		"title": str(ev.get("title", "")),
		"category": str(ev.get("category", "custom")),
		"season": str(ev.get("season", "thaw")),
		"day_of_season": int(ev.get("day_of_season", 1)),
		"duration_days": max(1, int(ev.get("duration_days", 1))),
		"year": int(ev.get("year", 0)),
		"recurring": bool(ev.get("recurring", false)),
		"omen_severity": str(ev.get("omen_severity", "")),
		"summary": str(ev.get("summary", "")),
		"hooks": (ev.get("hooks", {}) as Dictionary).duplicate(true),
		"host_npub": str(ev.get("host_npub", "")),
		"source": str(ev.get("source", "custom")),
		"enabled": bool(ev.get("enabled", true)),
	}


func _event_active_on_date(ev: Dictionary, year: int, world_day: int) -> bool:
	var ev_year: int = int(ev.get("year", 0))
	var start_year: int = year if bool(ev.get("recurring", false)) and ev_year == 0 else ev_year
	if start_year < 1:
		return false
	var start_day: int = world_day_for_date(start_year, str(ev.get("season", "")), int(ev.get("day_of_season", 0)))
	if start_day < 0:
		return false
	var end_day: int = start_day + max(1, int(ev.get("duration_days", 1))) - 1
	return world_day >= start_day and world_day <= end_day


func events_on_day(world_day: int) -> Array:
	var cal: Dictionary = calendar_date_for_day(world_day)
	var year: int = int(cal["year"])
	var safe_day: int = int(cal["world_day"])
	var active: Array = []
	for ev in all_events(false):
		if _event_active_on_date(ev, year, safe_day):
			active.append(ev)
		elif bool(ev.get("recurring", false)) and int(ev.get("year", 0)) == 0 and year > 1:
			# Handle events that wrap across the end of the previous year.
			if _event_active_on_date(ev, year - 1, safe_day):
				active.append(ev)
	active.sort_custom(func(a, b): return str(a["id"]) < str(b["id"]))
	return active


func next_occurrence_day(world_day: int, ev: Dictionary) -> int:
	var cal: Dictionary = calendar_date_for_day(world_day)
	var safe_day: int = int(cal["world_day"])
	var year: int = int(cal["year"])
	var duration: int = max(1, int(ev.get("duration_days", 1)))
	var ev_year: int = int(ev.get("year", 0))

	if bool(ev.get("recurring", false)) and ev_year == 0:
		for candidate_year in [year - 1, year, year + 1]:
			if candidate_year < 1:
				continue
			var start_day: int = world_day_for_date(candidate_year, str(ev.get("season", "")), int(ev.get("day_of_season", 0)))
			if start_day < 0:
				continue
			var end_day: int = start_day + duration - 1
			if safe_day <= end_day:
				return max(safe_day, start_day)
		return -1

	if ev_year < 1:
		return -1
	var fixed_start: int = world_day_for_date(ev_year, str(ev.get("season", "")), int(ev.get("day_of_season", 0)))
	if fixed_start < 0:
		return -1
	if safe_day <= fixed_start + duration - 1:
		return max(safe_day, fixed_start)
	return -1


func upcoming_events(world_day: int, horizon_days: int = 28) -> Array:
	var cal: Dictionary = calendar_date_for_day(world_day)
	var safe_day: int = int(cal["world_day"])
	var clamped_horizon: int = max(0, horizon_days)
	var results: Array = []

	for ev in all_events(false):
		var occ_day: int = next_occurrence_day(safe_day, ev)
		if occ_day < 0:
			continue
		var countdown: int = occ_day - safe_day
		if countdown <= clamped_horizon:
			var occ_cal: Dictionary = calendar_date_for_day(occ_day)
			var entry: Dictionary = _duplicate_event(ev)
			entry["occurrence_day"] = occ_day
			entry["occurrence_year"] = int(occ_cal["year"])
			entry["days_until"] = countdown
			entry["is_active"] = (countdown == 0)
			results.append(entry)

	results.sort_custom(func(a, b):
		var da: int = int(a["days_until"])
		var db: int = int(b["days_until"])
		if da != db:
			return da < db
		return str(a["id"]) < str(b["id"])
	)
	return results


func detect_conflicts(season: String, day_of_season: int, year: int = 0, duration_days: int = 1, exclude_id: String = "") -> Array:
	var s_idx: int = SEASONS.find(season)
	if s_idx < 0 or day_of_season < 1 or day_of_season > days_per_season:
		return []
	var dur: int = max(1, duration_days)
	var new_start_y: int = s_idx * days_per_season + (day_of_season - 1)
	var new_end_y: int = new_start_y + dur - 1
	var conflicts: Array = []

	for ev in all_events(false):
		if str(ev["id"]) == exclude_id:
			continue
		var ev_year: int = int(ev.get("year", 0))
		# If both are fixed one-off events in different years, they cannot conflict.
		if year > 0 and ev_year > 0 and year != ev_year:
			continue
		var ev_s_idx: int = SEASONS.find(str(ev.get("season", "")))
		if ev_s_idx < 0:
			continue
		var ev_start_y: int = ev_s_idx * days_per_season + (int(ev.get("day_of_season", 1)) - 1)
		var ev_end_y: int = ev_start_y + max(1, int(ev.get("duration_days", 1))) - 1
		if new_start_y <= ev_end_y and ev_start_y <= new_end_y:
			conflicts.append({
				"id": str(ev["id"]),
				"title": str(ev["title"]),
				"season": str(ev["season"]),
				"day_of_season": int(ev["day_of_season"]),
				"duration_days": int(ev["duration_days"]),
				"year": ev_year,
				"source": str(ev["source"]),
			})
	conflicts.sort_custom(func(a, b): return str(a["id"]) < str(b["id"]))
	return conflicts


func schedule_custom_event(spec: Dictionary, allow_conflict: bool = false) -> Dictionary:
	var ev_id: String = str(spec.get("id", "")).strip_edges()
	var title: String = str(spec.get("title", "")).strip_edges()
	var season: String = str(spec.get("season", "")).strip_edges()
	var day_of_season: int = int(spec.get("day_of_season", 0))
	var duration_days: int = max(1, int(spec.get("duration_days", 1)))
	var category: String = str(spec.get("category", "custom")).strip_edges()
	var omen_severity: String = str(spec.get("omen_severity", "")).strip_edges()
	var recurring: bool = bool(spec.get("recurring", false))
	var ev_year: int = int(spec.get("year", 0 if recurring else 1))

	if ev_id.is_empty():
		return {"ok": false, "error": "missing_id"}
	if title.is_empty():
		return {"ok": false, "error": "missing_title"}
	if not SEASONS.has(season):
		return {"ok": false, "error": "invalid_season"}
	if day_of_season < 1 or day_of_season > days_per_season:
		return {"ok": false, "error": "invalid_day_of_season"}
	if not EVENT_CATEGORIES.has(category):
		return {"ok": false, "error": "invalid_category"}
	if not omen_severity.is_empty() and not OMEN_SEVERITIES.has(omen_severity):
		return {"ok": false, "error": "invalid_omen_severity"}
	if not recurring and ev_year < 1:
		return {"ok": false, "error": "invalid_year"}

	for b in BUILTIN_EVENTS:
		if str(b["id"]) == ev_id:
			return {"ok": false, "error": "collides_with_builtin_id"}

	var conflicts: Array = detect_conflicts(season, day_of_season, ev_year, duration_days, ev_id)
	if not conflicts.is_empty() and not allow_conflict:
		return {"ok": false, "error": "schedule_conflict", "conflicts": conflicts}

	var stored: Dictionary = {
		"id": ev_id,
		"title": title,
		"category": category,
		"season": season,
		"day_of_season": day_of_season,
		"duration_days": duration_days,
		"year": 0 if recurring else ev_year,
		"recurring": recurring,
		"omen_severity": omen_severity,
		"summary": str(spec.get("summary", "")),
		"hooks": (spec.get("hooks", {}) as Dictionary).duplicate(true) if spec.get("hooks", {}) is Dictionary else {},
		"host_npub": str(spec.get("host_npub", "")),
		"source": "custom",
		"enabled": true,
	}
	custom_events[ev_id] = stored
	return {
		"ok": true,
		"event": _duplicate_event(stored),
		"conflicts": conflicts,
	}


func cancel_custom_event(event_id: String) -> Dictionary:
	if not custom_events.has(event_id):
		return {"ok": false, "error": "not_found"}
	var removed: Dictionary = _duplicate_event(custom_events[event_id])
	custom_events.erase(event_id)
	return {"ok": true, "removed": removed}


func set_builtin_enabled(event_id: String, enabled: bool) -> Dictionary:
	var found: bool = false
	for b in BUILTIN_EVENTS:
		if str(b["id"]) == event_id:
			found = true
			break
	if not found:
		return {"ok": false, "error": "builtin_not_found"}
	if enabled:
		disabled_builtin_ids.erase(event_id)
	else:
		if not disabled_builtin_ids.has(event_id):
			disabled_builtin_ids.append(event_id)
			disabled_builtin_ids.sort()
	return {"ok": true, "id": event_id, "enabled": enabled}


func poll_reminders(world_day: int, lead_days: int = 3) -> Array:
	var clamped_lead: int = max(0, lead_days)
	var due: Array = upcoming_events(world_day, clamped_lead)
	var created: Array = []
	for item in due:
		var ev_id: String = str(item["id"])
		var occ_year: int = int(item["occurrence_year"])
		var days_until: int = int(item["days_until"])
		var phase: String = "day_of" if days_until == 0 else "upcoming"
		var dedupe_key: String = "%d:%s:%s" % [occ_year, ev_id, phase]
		if reminder_keys_seen.has(dedupe_key):
			continue
		reminder_keys_seen[dedupe_key] = true
		var rec: Dictionary = {
			"key": dedupe_key,
			"event_id": ev_id,
			"title": str(item["title"]),
			"category": str(item["category"]),
			"phase": phase,
			"world_day": max(0, world_day),
			"occurrence_day": int(item["occurrence_day"]),
			"days_until": days_until,
			"omen_severity": str(item["omen_severity"]),
			"director_hook_eligible": director_enabled,
			"announcement": _format_announcement(item, phase),
		}
		reminders.append(rec)
		created.append(rec.duplicate(true))
	while reminders.size() > MAX_REMINDERS:
		reminders.pop_front()
	return created


func _format_announcement(item: Dictionary, phase: String) -> String:
	var title: String = str(item["title"])
	if phase == "day_of":
		return "%s begins today." % title
	var d: int = int(item["days_until"])
	return "%s arrives in %d day%s." % [title, d, "" if d == 1 else "s"]


func get_recent_reminders(limit: int = 20) -> Array:
	var n: int = max(0, limit)
	if n == 0 or reminders.is_empty():
		return []
	var start: int = max(0, reminders.size() - n)
	var out: Array = []
	for i in range(start, reminders.size()):
		out.append((reminders[i] as Dictionary).duplicate(true))
	return out


func clear_reminders() -> void:
	reminders.clear()
	reminder_keys_seen.clear()


func build_ui_snapshot(world_day: int, view_mode: String = "agenda", horizon_days: int = 28, focus_index: int = 0) -> Dictionary:
	var mode: String = view_mode if VIEW_MODES.has(view_mode) else "agenda"
	var cal: Dictionary = calendar_date_for_day(world_day)
	var agenda: Array = upcoming_events(world_day, horizon_days)
	var grid_cells: Array = []

	if mode == "grid":
		var season_start_day: int = world_day_for_date(int(cal["year"]), str(cal["season"]), 1)
		for d in range(1, days_per_season + 1):
			var cell_day: int = season_start_day + (d - 1)
			var evs: Array = events_on_day(cell_day)
			var compact: Array = []
			for ev in evs:
				compact.append({
					"id": str(ev["id"]),
					"title": str(ev["title"]),
					"category": str(ev["category"]),
					"omen_severity": str(ev["omen_severity"]),
				})
			grid_cells.append({
				"day_of_season": d,
				"world_day": cell_day,
				"is_today": (cell_day == int(cal["world_day"])),
				"events": compact,
			})

	var item_count: int = grid_cells.size() if mode == "grid" else agenda.size()
	var safe_focus: int = 0
	if item_count > 0:
		safe_focus = clamp(focus_index, 0, item_count - 1)

	return {
		"schema_version": SCHEMA_VERSION,
		"view_mode": mode,
		"date": cal,
		"director_enabled": director_enabled,
		"focus_index": safe_focus,
		"agenda": agenda,
		"grid": grid_cells,
		"active_today": events_on_day(world_day),
		"controls": {
			"kbm": {
				"toggle_view": "Tab",
				"move": "Arrow Keys / WASD",
				"select": "Enter",
				"schedule_custom": "N",
				"close": "Esc",
			},
			"controller": {
				"toggle_view": "Y / Triangle",
				"move": "D-Pad / Left Stick",
				"select": "A / Cross",
				"schedule_custom": "X / Square",
				"close": "B / Circle",
			},
		},
	}


# --- Federation Sync (Nostr kind 30078, LWW: seq > ts > node_id > id) ---

func _record_applied_id(ev_id: String) -> void:
	if applied_id_set.has(ev_id):
		return
	applied_id_set[ev_id] = true
	applied_ids.append(ev_id)
	while applied_ids.size() > MAX_APPLIED_IDS:
		var evicted: String = str(applied_ids.pop_front())
		applied_id_set.erase(evicted)


func _is_lww_newer(incoming: Dictionary, existing: Dictionary) -> bool:
	var inc_seq: int = int(incoming.get("seq", 0))
	var ex_seq: int = int(existing.get("seq", 0))
	if inc_seq != ex_seq:
		return inc_seq > ex_seq
	var inc_ts: int = int(incoming.get("ts", 0))
	var ex_ts: int = int(existing.get("ts", 0))
	if inc_ts != ex_ts:
		return inc_ts > ex_ts
	var inc_node: String = str(incoming.get("node_id", ""))
	var ex_node: String = str(existing.get("node_id", ""))
	if inc_node != ex_node:
		return inc_node > ex_node
	return str(incoming.get("id", "")) > str(existing.get("id", ""))


func _extract_tag(tags: Array, key: String) -> String:
	for tag in tags:
		if tag is Array and tag.size() >= 2 and str(tag[0]) == key:
			return str(tag[1])
	return ""


func export_calendar_schedule_event(event_type: String, data: Dictionary, actor_npub: String = "", idempotency_key: String = "", ts: int = -1) -> Dictionary:
	last_seq += 1
	var now_ts: int = ts if ts >= 0 else int(Time.get_unix_time_from_system())
	var idem: String = idempotency_key if not idempotency_key.is_empty() else "%s:%d:%s" % [node_id, last_seq, event_type]
	var ev_id: String = "%s-%d-%s" % [node_id, last_seq, event_type]
	var prev_id: String = last_event_id
	last_event_id = ev_id

	var payload: Dictionary = {
		"seq": last_seq,
		"instance": instance_id,
		"ts": now_ts,
		"type": event_type,
		"prev": prev_id,
		"data": data.duplicate(true),
	}
	var tags: Array = [
		["d", FED_DOMAIN],
		["t", FED_TAG],
		["node", node_id],
		["idempotency-key", idem],
		["actor-npub", actor_npub],
	]
	_record_applied_id(ev_id)
	return {
		"id": ev_id,
		"kind": FED_KIND,
		"pubkey": actor_npub,
		"created_at": now_ts,
		"tags": tags,
		"content": JSON.stringify(payload),
	}


func import_calendar_schedule_event(envelope: Dictionary) -> Dictionary:
	if int(envelope.get("kind", -1)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags: Array = envelope.get("tags", [])
	if _extract_tag(tags, "d") != FED_DOMAIN:
		return {"ok": false, "error": "invalid_domain"}
	if _extract_tag(tags, "t") != FED_TAG:
		return {"ok": false, "error": "invalid_fed_tag"}
	var ev_id: String = str(envelope.get("id", "")).strip_edges()
	var sender_node: String = _extract_tag(tags, "node")
	if ev_id.is_empty() or sender_node.is_empty():
		return {"ok": false, "error": "missing_identity"}
	if applied_id_set.has(ev_id):
		return {"ok": true, "status": "duplicate", "id": ev_id}

	var idem_key: String = _extract_tag(tags, "idempotency-key")
	if not idem_key.is_empty() and applied_id_set.has("idem:" + idem_key):
		return {"ok": true, "status": "duplicate_idempotency_key", "id": ev_id}

	var raw_content = envelope.get("content", "")
	var parsed = JSON.parse_string(raw_content) if raw_content is String else raw_content
	if not (parsed is Dictionary):
		return {"ok": false, "error": "invalid_payload_json"}

	var payload: Dictionary = parsed
	for req_key in ["seq", "instance", "ts", "type", "prev", "data"]:
		if not payload.has(req_key):
			return {"ok": false, "error": "missing_payload_field_" + req_key}

	var ev_type: String = str(payload["type"])
	var data: Dictionary = payload["data"] if payload["data"] is Dictionary else {}
	var target_key: String = "%s:%s" % [ev_type, str(data.get("id", "global"))]

	var meta: Dictionary = {
		"seq": int(payload["seq"]),
		"ts": int(payload["ts"]),
		"node_id": sender_node,
		"id": ev_id,
	}
	if lww_state.has(target_key) and not _is_lww_newer(meta, lww_state[target_key]):
		_record_applied_id(ev_id)
		return {"ok": true, "status": "ignored_stale_lww", "id": ev_id}

	var apply_res: Dictionary = {"ok": false, "error": "unknown_event_type"}
	if ev_type == "custom_schedule":
		apply_res = schedule_custom_event(data, bool(data.get("allow_conflict", false)))
	elif ev_type == "custom_cancel":
		apply_res = cancel_custom_event(str(data.get("id", "")))
	elif ev_type == "builtin_toggle":
		apply_res = set_builtin_enabled(str(data.get("id", "")), bool(data.get("enabled", true)))
	else:
		return apply_res

	if not bool(apply_res.get("ok", false)):
		return apply_res

	lww_state[target_key] = meta
	_record_applied_id(ev_id)
	if not idem_key.is_empty():
		_record_applied_id("idem:" + idem_key)
	last_seq = max(last_seq, int(payload["seq"]))
	last_event_id = ev_id
	return {"ok": true, "status": "applied", "id": ev_id, "type": ev_type, "result": apply_res}


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"days_per_season": days_per_season,
		"node_id": node_id,
		"instance_id": instance_id,
		"director_enabled": director_enabled,
		"custom_events": custom_events.duplicate(true),
		"disabled_builtin_ids": disabled_builtin_ids.duplicate(),
		"reminders": reminders.duplicate(true),
		"reminder_keys_seen": reminder_keys_seen.duplicate(true),
		"applied_ids": applied_ids.duplicate(),
		"lww_state": lww_state.duplicate(true),
		"last_seq": last_seq,
		"last_event_id": last_event_id,
	}


func from_dict(data: Dictionary) -> void:
	days_per_season = max(1, int(data.get("days_per_season", DEFAULT_DAYS_PER_SEASON)))
	node_id = str(data.get("node_id", "local-node"))
	instance_id = str(data.get("instance_id", "argutara-default"))
	director_enabled = bool(data.get("director_enabled", DEFAULT_DIRECTOR_ENABLED))
	custom_events = (data.get("custom_events", {}) as Dictionary).duplicate(true)
	disabled_builtin_ids = (data.get("disabled_builtin_ids", []) as Array).duplicate()
	reminders = (data.get("reminders", []) as Array).duplicate(true)
	reminder_keys_seen = (data.get("reminder_keys_seen", {}) as Dictionary).duplicate(true)
	applied_ids = (data.get("applied_ids", []) as Array).duplicate()
	applied_id_set.clear()
	for aid in applied_ids:
		applied_id_set[str(aid)] = true
	lww_state = (data.get("lww_state", {}) as Dictionary).duplicate(true)
	last_seq = int(data.get("last_seq", 0))
	last_event_id = str(data.get("last_event_id", ""))


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/seasonal_calendar.gd")
	var cal = _script.new(28, "node-alpha", "inst-test")

	if cal.director_enabled != false:
		errors.append("director_enabled must default to false")

	var d0 = cal.calendar_date_for_day(0)
	if str(d0["season"]) != "thaw" or int(d0["day_of_season"]) != 1 or int(d0["year"]) != 1:
		errors.append("day 0 mapping failed")

	var d_next_year = cal.calendar_date_for_day(112)
	if str(d_next_year["season"]) != "thaw" or int(d_next_year["year"]) != 2:
		errors.append("year rollover mapping failed")

	var roundtrip_day = cal.world_day_for_date(2, "reaping", 15)
	var roundtrip_date = cal.calendar_date_for_day(roundtrip_day)
	if int(roundtrip_date["year"]) != 2 or str(roundtrip_date["season"]) != "reaping" or int(roundtrip_date["day_of_season"]) != 15:
		errors.append("date roundtrip failed")

	var up = cal.upcoming_events(0, 28)
	if up.size() < 3 or str(up[0]["id"]) != "candle_break_vigil":
		errors.append("upcoming_events ordering failed")

	var conflict_res = cal.schedule_custom_event({
		"id": "guild_supper",
		"title": "Guild Supper",
		"season": "thaw",
		"day_of_season": 1,
		"year": 1,
	}, false)
	if bool(conflict_res.get("ok", true)) or str(conflict_res.get("error", "")) != "schedule_conflict":
		errors.append("conflict detection failed")

	var ok_res = cal.schedule_custom_event({
		"id": "guild_supper",
		"title": "Guild Supper",
		"season": "thaw",
		"day_of_season": 8,
		"duration_days": 1,
		"year": 1,
		"category": "custom",
		"summary": "Lantern-lit supper for masons.",
	}, false)
	if not bool(ok_res.get("ok", false)):
		errors.append("custom scheduling failed")

	var rem1 = cal.poll_reminders(5, 4)
	var rem2 = cal.poll_reminders(5, 4)
	if rem1.is_empty() or not rem2.is_empty():
		errors.append("reminder deduplication failed")

	var snap_agenda = cal.build_ui_snapshot(0, "agenda", 28, 1)
	var snap_grid = cal.build_ui_snapshot(0, "grid", 28, 5)
	if str(snap_agenda["view_mode"]) != "agenda" or (snap_grid["grid"] as Array).size() != 28:
		errors.append("ui snapshot grid/agenda failed")

	var env = cal.export_calendar_schedule_event("custom_schedule", {
		"id": "autumn_moot",
		"title": "Autumn Moot",
		"season": "reaping",
		"day_of_season": 10,
		"year": 1,
		"category": "custom",
	}, "npub1host", "idem-autumn-1", 1700000100)

	var peer = _script.new(28, "node-beta", "inst-test")
	var imp1 = peer.import_calendar_schedule_event(env)
	var imp2 = peer.import_calendar_schedule_event(env)
	if str(imp1.get("status", "")) != "applied" or str(imp2.get("status", "")) != "duplicate":
		errors.append("federation import/dedupe failed")

	var saved = peer.to_dict()
	var restored = _script.new()
	restored.from_dict(saved)
	if not restored.custom_events.has("autumn_moot"):
		errors.append("persistence roundtrip failed")

	return errors
