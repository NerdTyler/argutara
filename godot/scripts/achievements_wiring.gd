class_name AchievementsWiring
extends RefCounted
## Event-to-criterion dispatch layer complementing `advancement_tree.gd`.
## Provides declarative gameplay event bindings, an idempotent reward grant
## ledger (zero burned coins, required source/grant tags), a prioritized toast
## presentation queue with KBM + controller parity, UI snapshots, and
## Nostr-compatible federation sync envelopes.
##
## Clean-room MIT implementation. Does NOT touch `godot/scripts/main.gd`.
## Director hooks default OFF. Zero boss events or boss-themed rewards.
##
## Integration note (Godot 4.8 class_name trap fix):
##   const AchievementsWiringMod = preload("res://scripts/achievements_wiring.gd")
##   var wiring = AchievementsWiringMod.new()

const VERSION := "1.0.0"
const FED_EVENT_KIND := 30078
const FED_TAG_D := "argutara-achievements-wiring"
const FED_TAG_T := "argutus-fed"
const MAX_APPLIED_IDS := 8192

const MAX_TOAST_QUEUE := 64
const DEFAULT_TOAST_DURATION_SEC := 4.5
const MIN_TOAST_DURATION_SEC := 1.5
const MAX_TOAST_DURATION_SEC := 12.0

const VALID_INPUT_MODES := ["kbm", "controller"]
const VALID_CATEGORIES := [
	"all",
	"craft",
	"realm",
	"trade",
	"diplomacy",
	"faith",
	"lore",
	"valor",
	"quests",
]
const VALID_EVENT_NAMES := [
	"block_mined",
	"item_crafted",
	"claim_created",
	"trade_completed",
	"treaty_signed",
	"shrine_cleansed",
	"relic_recovered",
	"tournament_won",
	"quest_completed",
	"ruin_explored",
	"banner_raised",
	"ritual_performed",
]
const VALID_FED_EVENT_TYPES := [
	"criterion_progress",
	"achievement_unlocked",
	"reward_granted",
	"toast_dismissed",
	"binding_registered",
]

const KBM_BINDINGS := {
	"move_up": "W / Up",
	"move_down": "S / Down",
	"category_prev": "Q / Shift+Tab",
	"category_next": "E / Tab",
	"inspect": "Enter / Space",
	"dismiss_toast": "F / Esc",
	"claim_reward": "R",
	"back": "Esc",
}

const CONTROLLER_BINDINGS := {
	"move_up": "D-Pad Up / L-Stick Up",
	"move_down": "D-Pad Down / L-Stick Down",
	"category_prev": "LB / L1",
	"category_next": "RB / R1",
	"inspect": "A / Cross",
	"dismiss_toast": "X / Square",
	"claim_reward": "Y / Triangle",
	"back": "B / Circle",
}

const DEFAULT_BINDINGS := [
	{
		"binding_id": "bind-quarry-hand",
		"event_name": "block_mined",
		"achievement_id": "ach_quarry_hand",
		"criterion_id": "crit_stone_mined",
		"target": 25,
		"title": "Quarry Hand",
		"category": "craft",
		"icon_id": "icon_pick_iron",
		"duration_sec": 4.0,
		"priority": 1,
		"source_tag": "src:gathering",
		"grant_tag": "grant:ach_quarry_hand",
		"reward_coins": 15,
		"reward_title": "Stonebearer",
	},
	{
		"binding_id": "bind-hearth-wright",
		"event_name": "item_crafted",
		"achievement_id": "ach_hearth_wright",
		"criterion_id": "crit_items_crafted",
		"target": 10,
		"title": "Hearthwright",
		"category": "craft",
		"icon_id": "icon_anvil_glow",
		"duration_sec": 4.5,
		"priority": 2,
		"source_tag": "src:crafting",
		"grant_tag": "grant:ach_hearth_wright",
		"reward_coins": 25,
		"reward_title": "Artisan",
	},
	{
		"binding_id": "bind-first-boundary",
		"event_name": "claim_created",
		"achievement_id": "ach_first_boundary",
		"criterion_id": "crit_claims_staked",
		"target": 1,
		"title": "First Boundary",
		"category": "realm",
		"icon_id": "icon_banner_oak",
		"duration_sec": 5.0,
		"priority": 3,
		"source_tag": "src:claims",
		"grant_tag": "grant:ach_first_boundary",
		"reward_coins": 20,
		"reward_title": "Freeholder",
	},
	{
		"binding_id": "bind-market-charter",
		"event_name": "trade_completed",
		"achievement_id": "ach_market_charter",
		"criterion_id": "crit_trades_closed",
		"target": 5,
		"title": "Market Charter",
		"category": "trade",
		"icon_id": "icon_scale_brass",
		"duration_sec": 4.5,
		"priority": 2,
		"source_tag": "src:commerce",
		"grant_tag": "grant:ach_market_charter",
		"reward_coins": 30,
		"reward_title": "Factor",
	},
	{
		"binding_id": "bind-ink-and-wax",
		"event_name": "treaty_signed",
		"achievement_id": "ach_ink_and_wax",
		"criterion_id": "crit_treaties_signed",
		"target": 1,
		"title": "Ink and Wax",
		"category": "diplomacy",
		"icon_id": "icon_seal_crimson",
		"duration_sec": 5.5,
		"priority": 4,
		"source_tag": "src:diplomacy",
		"grant_tag": "grant:ach_ink_and_wax",
		"reward_coins": 35,
		"reward_title": "Envoy",
	},
	{
		"binding_id": "bind-ash-banisher",
		"event_name": "shrine_cleansed",
		"achievement_id": "ach_ash_banisher",
		"criterion_id": "crit_shrines_cleansed",
		"target": 3,
		"title": "Ash Banisher",
		"category": "faith",
		"icon_id": "icon_lantern_amber",
		"duration_sec": 5.5,
		"priority": 4,
		"source_tag": "src:faith",
		"grant_tag": "grant:ach_ash_banisher",
		"reward_coins": 40,
		"reward_title": "Warden of Lanterns",
	},
	{
		"binding_id": "bind-keeper-of-shards",
		"event_name": "relic_recovered",
		"achievement_id": "ach_keeper_of_shards",
		"criterion_id": "crit_relics_found",
		"target": 2,
		"title": "Keeper of Shards",
		"category": "lore",
		"icon_id": "icon_relic_slate",
		"duration_sec": 6.0,
		"priority": 5,
		"source_tag": "src:relics",
		"grant_tag": "grant:ach_keeper_of_shards",
		"reward_coins": 50,
		"reward_title": "Archivist",
	},
	{
		"binding_id": "bind-lists-champion",
		"event_name": "tournament_won",
		"achievement_id": "ach_lists_champion",
		"criterion_id": "crit_tournaments_won",
		"target": 1,
		"title": "Champion of the Lists",
		"category": "valor",
		"icon_id": "icon_laurel_silver",
		"duration_sec": 6.0,
		"priority": 5,
		"source_tag": "src:tournaments",
		"grant_tag": "grant:ach_lists_champion",
		"reward_coins": 60,
		"reward_title": "Tourney Victor",
	},
	{
		"binding_id": "bind-chronicle-fulfilled",
		"event_name": "quest_completed",
		"achievement_id": "ach_chronicle_fulfilled",
		"criterion_id": "crit_quests_done",
		"target": 3,
		"title": "Chronicle Fulfilled",
		"category": "quests",
		"icon_id": "icon_quill_pale",
		"duration_sec": 5.0,
		"priority": 3,
		"source_tag": "src:quests",
		"grant_tag": "grant:ach_chronicle_fulfilled",
		"reward_coins": 30,
		"reward_title": "Oathkeeper",
	},
]

var node_id: String = "local-node"
var instance_id: String = "argutara-local"
var actor_npub: String = ""
var director_enabled: bool = false

var _seq: int = 0
var _last_event_id: String = ""
var _last_clock_ts: int = 0
var _applied_ids: Array = []
var _applied_id_set: Dictionary = {}
var _entity_versions: Dictionary = {} # entity_key -> {seq, ts, node_id, id}

var _bindings: Dictionary = {} # binding_id -> Dictionary
var _progress: Dictionary = {} # "<player_id>:<achievement_id>:<criterion_id>" -> int
var _unlocked: Dictionary = {} # "<player_id>:<achievement_id>" -> Dictionary
var _reward_ledger: Dictionary = {} # grant_id -> Dictionary
var _toast_queue: Array = [] # Array of Dictionary
var _toast_counter: int = 0


func _init(
	p_node_id: String = "local-node",
	p_instance_id: String = "argutara-local",
	p_actor_npub: String = "",
	p_director_enabled: bool = false,
	load_defaults: bool = true
) -> void:
	node_id = _sanitize_id(p_node_id, "local-node")
	instance_id = _sanitize_id(p_instance_id, "argutara-local")
	actor_npub = str(p_actor_npub).strip_edges()
	director_enabled = bool(p_director_enabled)
	if load_defaults:
		for b in DEFAULT_BINDINGS:
			register_binding(b)


func _now(override_ts: int = -1) -> int:
	if override_ts >= 0:
		_last_clock_ts = maxi(_last_clock_ts, override_ts)
		return override_ts
	var t: int = int(Time.get_unix_time_from_system())
	if t < _last_clock_ts:
		t = _last_clock_ts
	_last_clock_ts = t
	return t


func _sanitize_id(raw: String, fallback: String = "") -> String:
	var s: String = raw.strip_edges().to_lower()
	var out: String = ""
	for i in range(s.length()):
		var ch: String = s.substr(i, 1)
		var code: int = ch.unicode_at(0)
		var is_alnum: bool = (code >= 97 and code <= 122) or (code >= 48 and code <= 57)
		if is_alnum or ch == "-" or ch == "_" or ch == "." or ch == ":":
			out += ch
		elif ch == " ":
			out += "-"
	if out.is_empty():
		return fallback
	return out.substr(0, 80)


func _contains_forbidden_term(text: String) -> bool:
	var low: String = text.to_lower()
	return low.find("boss") != -1 or low.find("raid_boss") != -1 or low.find("world_boss") != -1


func _remember_applied_id(evt_id: String) -> void:
	if evt_id.is_empty() or _applied_id_set.has(evt_id):
		return
	_applied_ids.append(evt_id)
	_applied_id_set[evt_id] = true
	while _applied_ids.size() > MAX_APPLIED_IDS:
		var oldest: String = str(_applied_ids.pop_front())
		_applied_id_set.erase(oldest)


func _lww_compare(a: Dictionary, b: Dictionary) -> int:
	# Strict LWW precedence: seq > ts > node_id > id
	var a_seq: int = int(a.get("seq", 0))
	var b_seq: int = int(b.get("seq", 0))
	if a_seq != b_seq:
		return 1 if a_seq > b_seq else -1

	var a_ts: int = int(a.get("ts", 0))
	var b_ts: int = int(b.get("ts", 0))
	if a_ts != b_ts:
		return 1 if a_ts > b_ts else -1

	var a_node: String = str(a.get("node_id", ""))
	var b_node: String = str(b.get("node_id", ""))
	if a_node != b_node:
		return 1 if a_node > b_node else -1

	var a_id: String = str(a.get("id", ""))
	var b_id: String = str(b.get("id", ""))
	if a_id != b_id:
		return 1 if a_id > b_id else -1
	return 0


func _check_and_record_lww(entity_key: String, candidate: Dictionary) -> bool:
	if entity_key.is_empty():
		return true
	if _entity_versions.has(entity_key):
		var current: Dictionary = _entity_versions[entity_key]
		if _lww_compare(candidate, current) <= 0:
			return false
	_entity_versions[entity_key] = {
		"seq": int(candidate.get("seq", 0)),
		"ts": int(candidate.get("ts", 0)),
		"node_id": str(candidate.get("node_id", "")),
		"id": str(candidate.get("id", "")),
	}
	return true


func register_binding(raw: Dictionary) -> Dictionary:
	var binding_id: String = _sanitize_id(str(raw.get("binding_id", "")), "")
	var event_name: String = str(raw.get("event_name", "")).strip_edges().to_lower()
	var achievement_id: String = _sanitize_id(str(raw.get("achievement_id", "")), "")
	var criterion_id: String = _sanitize_id(str(raw.get("criterion_id", "")), "")

	if binding_id.is_empty() or achievement_id.is_empty() or criterion_id.is_empty():
		return {"ok": false, "error": "missing_binding_ids"}
	if _contains_forbidden_term(event_name) or _contains_forbidden_term(achievement_id) or _contains_forbidden_term(str(raw.get("title", ""))):
		return {"ok": false, "error": "forbidden_boss_event"}
	if not (event_name in VALID_EVENT_NAMES):
		return {"ok": false, "error": "unsupported_event_name"}

	var source_tag: String = str(raw.get("source_tag", "")).strip_edges()
	var grant_tag: String = str(raw.get("grant_tag", "")).strip_edges()
	if source_tag.is_empty() or grant_tag.is_empty():
		return {"ok": false, "error": "missing_grant_or_source_tag"}

	var reward_coins: int = int(raw.get("reward_coins", 0))
	if reward_coins < 0:
		return {"ok": false, "error": "negative_coins_disallowed"}

	var category: String = str(raw.get("category", "quests")).strip_edges().to_lower()
	if not (category in VALID_CATEGORIES) or category == "all":
		category = "quests"

	var dur: float = clampf(float(raw.get("duration_sec", DEFAULT_TOAST_DURATION_SEC)), MIN_TOAST_DURATION_SEC, MAX_TOAST_DURATION_SEC)
	var binding: Dictionary = {
		"binding_id": binding_id,
		"event_name": event_name,
		"achievement_id": achievement_id,
		"criterion_id": criterion_id,
		"target": maxi(1, int(raw.get("target", 1))),
		"title": str(raw.get("title", achievement_id)).strip_edges().substr(0, 64),
		"category": category,
		"icon_id": _sanitize_id(str(raw.get("icon_id", "icon_quill_pale")), "icon_quill_pale"),
		"duration_sec": dur,
		"priority": clampi(int(raw.get("priority", 1)), 1, 10),
		"source_tag": source_tag.substr(0, 64),
		"grant_tag": grant_tag.substr(0, 64),
		"reward_coins": reward_coins,
		"reward_title": str(raw.get("reward_title", "")).strip_edges().substr(0, 48),
		"filter_key": str(raw.get("filter_key", "")).strip_edges(),
		"filter_value": raw.get("filter_value", null),
	}
	_bindings[binding_id] = binding
	return {"ok": true, "binding": binding.duplicate(true)}


func list_bindings(event_name: String = "") -> Array:
	var filter_ev: String = event_name.strip_edges().to_lower()
	var out: Array = []
	for bid in _bindings.keys():
		var b: Dictionary = _bindings[bid]
		if not filter_ev.is_empty() and str(b.get("event_name", "")) != filter_ev:
			continue
		out.append(b.duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("binding_id", "")) < str(b.get("binding_id", ""))
	)
	return out


func _progress_key(player_id: String, achievement_id: String, criterion_id: String) -> String:
	return "%s:%s:%s" % [player_id, achievement_id, criterion_id]


func _unlock_key(player_id: String, achievement_id: String) -> String:
	return "%s:%s" % [player_id, achievement_id]


func grant_reward(
	grant_id: String,
	player_id: String,
	achievement_id: String,
	source_tag: String,
	grant_tag: String,
	coins: int,
	reward_title: String = "",
	items: Array = [],
	now_ts: int = -1
) -> Dictionary:
	var gid: String = _sanitize_id(grant_id, "")
	var plid: String = _sanitize_id(player_id, "")
	var aid: String = _sanitize_id(achievement_id, "")
	var s_tag: String = source_tag.strip_edges()
	var g_tag: String = grant_tag.strip_edges()

	if gid.is_empty() or plid.is_empty() or aid.is_empty():
		return {"ok": false, "error": "missing_grant_fields"}
	if s_tag.is_empty() or g_tag.is_empty():
		return {"ok": false, "error": "missing_source_or_grant_tag"}
	if coins < 0:
		return {"ok": false, "error": "coin_burn_disallowed"}
	if _reward_ledger.has(gid):
		return {"ok": true, "deduped": true, "entry": _reward_ledger[gid].duplicate(true)}

	var ts: int = _now(now_ts)
	var entry: Dictionary = {
		"grant_id": gid,
		"player_id": plid,
		"achievement_id": aid,
		"source_tag": s_tag.substr(0, 64),
		"grant_tag": g_tag.substr(0, 64),
		"coins": coins,
		"burned_coins": 0,
		"reward_title": reward_title.strip_edges().substr(0, 48),
		"items": items.duplicate(true),
		"ts": ts,
	}
	_reward_ledger[gid] = entry
	return {"ok": true, "deduped": false, "entry": entry.duplicate(true)}


func get_reward_ledger() -> Array:
	var out: Array = []
	for gid in _reward_ledger.keys():
		out.append(_reward_ledger[gid].duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var at: int = int(a.get("ts", 0))
		var bt: int = int(b.get("ts", 0))
		if at != bt:
			return at < bt
		return str(a.get("grant_id", "")) < str(b.get("grant_id", ""))
	)
	return out


func _enqueue_toast(binding: Dictionary, player_id: String, ts: int) -> Dictionary:
	_toast_counter += 1
	var tid: String = "toast-%d-%s" % [_toast_counter, str(binding.get("achievement_id", "ach"))]
	var toast: Dictionary = {
		"toast_id": tid,
		"player_id": player_id,
		"achievement_id": str(binding.get("achievement_id", "")),
		"title": str(binding.get("title", "")),
		"category": str(binding.get("category", "quests")),
		"icon_id": str(binding.get("icon_id", "icon_quill_pale")),
		"duration_sec": float(binding.get("duration_sec", DEFAULT_TOAST_DURATION_SEC)),
		"priority": int(binding.get("priority", 1)),
		"kbm_dismiss": KBM_BINDINGS["dismiss_toast"],
		"controller_dismiss": CONTROLLER_BINDINGS["dismiss_toast"],
		"created_ts": ts,
		"dismissed": false,
		"dismiss_reason": "",
	}
	_toast_queue.append(toast)
	_toast_queue.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ap: int = int(a.get("priority", 1))
		var bp: int = int(b.get("priority", 1))
		if ap != bp:
			return ap > bp
		return int(a.get("created_ts", 0)) < int(b.get("created_ts", 0))
	)
	while _toast_queue.size() > MAX_TOAST_QUEUE:
		_toast_queue.pop_back()
	return toast.duplicate(true)


func get_toast_queue(include_dismissed: bool = false) -> Array:
	var out: Array = []
	for t in _toast_queue:
		if not include_dismissed and bool(t.get("dismissed", false)):
			continue
		out.append(t.duplicate(true))
	return out


func peek_next_toast() -> Dictionary:
	for t in _toast_queue:
		if not bool(t.get("dismissed", false)):
			return t.duplicate(true)
	return {}


func dismiss_toast(toast_id: String, input_mode: String = "kbm", reason: String = "manual") -> Dictionary:
	var mode_norm: String = input_mode.strip_edges().to_lower()
	if not (mode_norm in VALID_INPUT_MODES):
		mode_norm = "kbm"
	for i in range(_toast_queue.size()):
		if str(_toast_queue[i].get("toast_id", "")) == toast_id:
			_toast_queue[i]["dismissed"] = true
			_toast_queue[i]["dismiss_reason"] = "%s:%s" % [mode_norm, reason.strip_edges().to_lower()]
			return {"ok": true, "toast": _toast_queue[i].duplicate(true)}
	return {"ok": false, "error": "toast_not_found"}


func dispatch_event(
	event_name: String,
	payload: Dictionary = {},
	now_ts: int = -1,
	event_id: String = ""
) -> Dictionary:
	var ev: String = event_name.strip_edges().to_lower()
	if _contains_forbidden_term(ev):
		return {"ok": false, "error": "forbidden_boss_event"}
	if not (ev in VALID_EVENT_NAMES):
		return {"ok": false, "error": "unsupported_event_name"}

	var dedup_id: String = event_id.strip_edges()
	if not dedup_id.is_empty() and _applied_id_set.has(dedup_id):
		return {"ok": true, "deduped": true, "event_id": dedup_id}

	var player_id: String = _sanitize_id(str(payload.get("player_id", "local-player")), "local-player")
	var amount: int = maxi(1, int(payload.get("amount", 1)))
	var ts: int = _now(now_ts)

	var updates: Array = []
	var unlocks: Array = []
	var grants: Array = []
	var toasts: Array = []

	for bid in _bindings.keys():
		var b: Dictionary = _bindings[bid]
		if str(b.get("event_name", "")) != ev:
			continue
		var f_key: String = str(b.get("filter_key", ""))
		if not f_key.is_empty():
			if not payload.has(f_key) or payload[f_key] != b.get("filter_value", null):
				continue

		var aid: String = str(b["achievement_id"])
		var cid: String = str(b["criterion_id"])
		var target: int = int(b["target"])
		var pkey: String = _progress_key(player_id, aid, cid)
		var prev_val: int = int(_progress.get(pkey, 0))
		var next_val: int = mini(target, prev_val + amount)
		_progress[pkey] = next_val

		updates.append({
			"achievement_id": aid,
			"criterion_id": cid,
			"previous": prev_val,
			"current": next_val,
			"target": target,
		})

		var ukey: String = _unlock_key(player_id, aid)
		if next_val >= target and not _unlocked.has(ukey):
			_unlocked[ukey] = {
				"player_id": player_id,
				"achievement_id": aid,
				"title": str(b["title"]),
				"category": str(b["category"]),
				"icon_id": str(b["icon_id"]),
				"unlocked_ts": ts,
			}
			unlocks.append(_unlocked[ukey].duplicate(true))

			var gid: String = "grant:%s:%s" % [player_id, aid]
			var g_res: Dictionary = grant_reward(
				gid,
				player_id,
				aid,
				str(b["source_tag"]),
				str(b["grant_tag"]),
				int(b["reward_coins"]),
				str(b.get("reward_title", "")),
				[],
				ts
			)
			if bool(g_res.get("ok", false)) and not bool(g_res.get("deduped", false)):
				grants.append(g_res["entry"])

			toasts.append(_enqueue_toast(b, player_id, ts))

	if not dedup_id.is_empty():
		_remember_applied_id(dedup_id)

	return {
		"ok": true,
		"event_name": ev,
		"player_id": player_id,
		"updates": updates,
		"unlocks": unlocks,
		"grants": grants,
		"toasts": toasts,
		"ts": ts,
	}


func get_player_progress(player_id: String) -> Dictionary:
	var plid: String = _sanitize_id(player_id, "local-player")
	var items: Array = []
	for bid in _bindings.keys():
		var b: Dictionary = _bindings[bid]
		var aid: String = str(b["achievement_id"])
		var cid: String = str(b["criterion_id"])
		var pkey: String = _progress_key(plid, aid, cid)
		var ukey: String = _unlock_key(plid, aid)
		items.append({
			"achievement_id": aid,
			"criterion_id": cid,
			"title": str(b["title"]),
			"category": str(b["category"]),
			"icon_id": str(b["icon_id"]),
			"current": int(_progress.get(pkey, 0)),
			"target": int(b["target"]),
			"unlocked": _unlocked.has(ukey),
			"reward_coins": int(b["reward_coins"]),
			"reward_title": str(b.get("reward_title", "")),
			"source_tag": str(b["source_tag"]),
			"grant_tag": str(b["grant_tag"]),
		})
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("achievement_id", "")) < str(b.get("achievement_id", ""))
	)
	return {
		"player_id": plid,
		"achievements": items,
		"unlocked_count": _count_unlocked_for_player(plid),
		"total_count": items.size(),
	}


func _count_unlocked_for_player(player_id: String) -> int:
	var prefix: String = player_id + ":"
	var cnt: int = 0
	for k in _unlocked.keys():
		if str(k).begins_with(prefix):
			cnt += 1
	return cnt


func build_ui_snapshot(
	player_id: String = "local-player",
	input_mode: String = "kbm",
	active_category: String = "all",
	focus_index: int = 0
) -> Dictionary:
	var mode_norm: String = input_mode.strip_edges().to_lower()
	if not (mode_norm in VALID_INPUT_MODES):
		mode_norm = "kbm"
	var cat_norm: String = active_category.strip_edges().to_lower()
	if not (cat_norm in VALID_CATEGORIES):
		cat_norm = "all"

	var prog: Dictionary = get_player_progress(player_id)
	var rows: Array = []
	for item in prog["achievements"]:
		if cat_norm != "all" and str(item.get("category", "")) != cat_norm:
			continue
		rows.append(item)

	var safe_focus: int = clampi(focus_index, 0, maxi(0, rows.size() - 1)) if rows.size() > 0 else -1
	var bindings: Dictionary = CONTROLLER_BINDINGS.duplicate(true) if mode_norm == "controller" else KBM_BINDINGS.duplicate(true)

	return {
		"screen": "achievements_wiring",
		"player_id": str(prog["player_id"]),
		"input_mode": mode_norm,
		"bindings": bindings,
		"director_enabled": director_enabled,
		"active_category": cat_norm,
		"categories": VALID_CATEGORIES.duplicate(),
		"focus_index": safe_focus,
		"achievements": rows,
		"unlocked_count": int(prog["unlocked_count"]),
		"total_count": int(prog["total_count"]),
		"active_toast": peek_next_toast(),
		"pending_toast_count": get_toast_queue(false).size(),
		"reward_ledger_count": _reward_ledger.size(),
	}


func export_achievement_event(
	event_type: String,
	payload: Dictionary = {},
	now_ts: int = -1,
	idempotency_key: String = ""
) -> Dictionary:
	var et: String = event_type.strip_edges().to_lower()
	if not (et in VALID_FED_EVENT_TYPES):
		return {"ok": false, "error": "invalid_event_type"}
	var ts: int = _now(now_ts)
	_seq += 1
	var prev_id: String = _last_event_id
	var seed: String = "%s:%d:%d:%s:%s" % [node_id, _seq, ts, et, idempotency_key]
	var evt_id: String = "aw-%s" % seed.sha256_text().substr(0, 20)
	var idem: String = idempotency_key if not idempotency_key.is_empty() else evt_id
	_last_event_id = evt_id

	var envelope: Dictionary = {
		"seq": _seq,
		"instance": instance_id,
		"ts": ts,
		"type": et,
		"prev": prev_id,
		"data": payload.duplicate(true),
	}
	var tags: Array = [
		["d", FED_TAG_D],
		["t", FED_TAG_T],
		["node", node_id],
		["idempotency-key", idem],
	]
	if not actor_npub.is_empty():
		tags.append(["actor-npub", actor_npub])

	_remember_applied_id(evt_id)
	return {
		"id": evt_id,
		"kind": FED_EVENT_KIND,
		"node_id": node_id,
		"created_at": ts,
		"idempotency-key": idem,
		"actor-npub": actor_npub,
		"tags": tags,
		"content": JSON.stringify(envelope),
		"envelope": envelope,
	}


func import_achievement_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_EVENT_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags = event.get("tags", [])
	if typeof(tags) != TYPE_ARRAY:
		return {"ok": false, "error": "missing_tags"}

	var has_d: bool = false
	var has_t: bool = false
	var tag_node: String = ""
	var tag_idem: String = ""
	for pair in tags:
		if typeof(pair) != TYPE_ARRAY or pair.size() < 2:
			continue
		var k: String = str(pair[0])
		var v: String = str(pair[1])
		if k == "d" and v == FED_TAG_D:
			has_d = true
		elif k == "t" and v == FED_TAG_T:
			has_t = true
		elif k == "node":
			tag_node = _sanitize_id(v, "")
		elif k == "idempotency-key":
			tag_idem = v.strip_edges()

	if not has_d or not has_t:
		return {"ok": false, "error": "invalid_federation_tags"}

	var evt_id: String = str(event.get("id", "")).strip_edges()
	var dedup_key: String = evt_id if not evt_id.is_empty() else tag_idem
	if not dedup_key.is_empty() and _applied_id_set.has(dedup_key):
		return {"ok": true, "deduped": true, "id": dedup_key}

	var envelope: Dictionary = {}
	if event.has("envelope") and typeof(event["envelope"]) == TYPE_DICTIONARY:
		envelope = event["envelope"]
	elif event.has("content") and typeof(event["content"]) == TYPE_STRING:
		var parsed = JSON.parse_string(str(event["content"]))
		if typeof(parsed) == TYPE_DICTIONARY:
			envelope = parsed
	if envelope.is_empty():
		return {"ok": false, "error": "invalid_envelope"}

	var evt_type: String = str(envelope.get("type", "")).strip_edges().to_lower()
	if not (evt_type in VALID_FED_EVENT_TYPES):
		return {"ok": false, "error": "invalid_event_type"}
	var ts: int = int(envelope.get("ts", event.get("created_at", 0)))
	var seq: int = int(envelope.get("seq", 0))
	var src_node: String = tag_node if not tag_node.is_empty() else _sanitize_id(str(event.get("node_id", "remote")), "remote")
	var data: Dictionary = envelope.get("data", {}) if typeof(envelope.get("data", {})) == TYPE_DICTIONARY else {}

	var entity_key: String = "%s:%s:%s" % [
		evt_type,
		_sanitize_id(str(data.get("player_id", "global")), "global"),
		_sanitize_id(str(data.get("achievement_id", data.get("grant_id", data.get("binding_id", "")))), "default"),
	]
	var candidate: Dictionary = {
		"seq": seq,
		"ts": ts,
		"node_id": src_node,
		"id": dedup_key,
	}
	if not _check_and_record_lww(entity_key, candidate):
		if not dedup_key.is_empty():
			_remember_applied_id(dedup_key)
		return {"ok": true, "ignored_stale_lww": true, "entity_key": entity_key, "id": dedup_key}

	var res: Dictionary = {"ok": false, "error": "unhandled_event"}
	match evt_type:
		"binding_registered":
			res = register_binding(data)
		"criterion_progress":
			res = dispatch_event(str(data.get("event_name", "")), data, ts, dedup_key)
		"achievement_unlocked":
			var plid: String = _sanitize_id(str(data.get("player_id", "local-player")), "local-player")
			var aid: String = _sanitize_id(str(data.get("achievement_id", "")), "")
			if aid.is_empty() or _contains_forbidden_term(aid):
				res = {"ok": false, "error": "invalid_achievement_id"}
			else:
				_unlocked[_unlock_key(plid, aid)] = {
					"player_id": plid,
					"achievement_id": aid,
					"title": str(data.get("title", aid)),
					"category": str(data.get("category", "quests")),
					"icon_id": str(data.get("icon_id", "icon_quill_pale")),
					"unlocked_ts": ts,
				}
				res = {"ok": true, "unlocked": _unlocked[_unlock_key(plid, aid)].duplicate(true)}
		"reward_granted":
			res = grant_reward(
				str(data.get("grant_id", "")),
				str(data.get("player_id", "")),
				str(data.get("achievement_id", "")),
				str(data.get("source_tag", "")),
				str(data.get("grant_tag", "")),
				int(data.get("coins", 0)),
				str(data.get("reward_title", "")),
				data.get("items", []) if typeof(data.get("items", [])) == TYPE_ARRAY else [],
				ts
			)
		"toast_dismissed":
			res = dismiss_toast(
				str(data.get("toast_id", "")),
				str(data.get("input_mode", "kbm")),
				str(data.get("reason", "fed_sync"))
			)

	if not dedup_key.is_empty():
		_remember_applied_id(dedup_key)
	res["applied_id"] = dedup_key
	res["seq"] = seq
	return res


func to_dict() -> Dictionary:
	return {
		"version": VERSION,
		"node_id": node_id,
		"instance_id": instance_id,
		"actor_npub": actor_npub,
		"director_enabled": director_enabled,
		"seq": _seq,
		"last_event_id": _last_event_id,
		"last_clock_ts": _last_clock_ts,
		"applied_ids": _applied_ids.duplicate(),
		"entity_versions": _entity_versions.duplicate(true),
		"bindings": _bindings.duplicate(true),
		"progress": _progress.duplicate(true),
		"unlocked": _unlocked.duplicate(true),
		"reward_ledger": _reward_ledger.duplicate(true),
		"toast_queue": _toast_queue.duplicate(true),
		"toast_counter": _toast_counter,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "error": "invalid_data"}
	node_id = _sanitize_id(str(data.get("node_id", node_id)), "local-node")
	instance_id = _sanitize_id(str(data.get("instance_id", instance_id)), "argutara-local")
	actor_npub = str(data.get("actor_npub", actor_npub)).strip_edges()
	director_enabled = bool(data.get("director_enabled", false))
	_seq = maxi(0, int(data.get("seq", 0)))
	_last_event_id = str(data.get("last_event_id", ""))
	_last_clock_ts = maxi(0, int(data.get("last_clock_ts", 0)))
	_toast_counter = maxi(0, int(data.get("toast_counter", 0)))

	_applied_ids = []
	_applied_id_set = {}
	var raw_ids = data.get("applied_ids", [])
	if typeof(raw_ids) == TYPE_ARRAY:
		for eid in raw_ids:
			_remember_applied_id(str(eid))

	_entity_versions = data.get("entity_versions", {}).duplicate(true) if typeof(data.get("entity_versions", {})) == TYPE_DICTIONARY else {}
	_bindings = data.get("bindings", {}).duplicate(true) if typeof(data.get("bindings", {})) == TYPE_DICTIONARY else {}
	_progress = data.get("progress", {}).duplicate(true) if typeof(data.get("progress", {})) == TYPE_DICTIONARY else {}
	_unlocked = data.get("unlocked", {}).duplicate(true) if typeof(data.get("unlocked", {})) == TYPE_DICTIONARY else {}
	_reward_ledger = data.get("reward_ledger", {}).duplicate(true) if typeof(data.get("reward_ledger", {})) == TYPE_DICTIONARY else {}
	_toast_queue = data.get("toast_queue", []).duplicate(true) if typeof(data.get("toast_queue", [])) == TYPE_ARRAY else []

	return {"ok": true, "bindings": _bindings.size(), "unlocked": _unlocked.size(), "grants": _reward_ledger.size()}


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/achievements_wiring.gd")
	if _script == null:
		errors.append("failed to load res://scripts/achievements_wiring.gd")
		return errors

	var aw = _script.new("node-a", "inst-a", "npub1testalpha")
	if aw.director_enabled:
		errors.append("director_enabled must default to false")

	var boss_attempt = aw.dispatch_event("boss_killed", {"player_id": "p1"}, 1000)
	if bool(boss_attempt.get("ok", false)):
		errors.append("forbidden boss event was not rejected")

	var r1 = aw.dispatch_event("claim_created", {"player_id": "p1", "amount": 1}, 1005, "ev-claim-1")
	if not bool(r1.get("ok", false)) or r1["unlocks"].size() != 1:
		errors.append("claim_created unlock failed")
	if r1["grants"].size() != 1 or int(r1["grants"][0].get("burned_coins", -1)) != 0:
		errors.append("reward grant missing or burned coins non-zero")

	var r_dup = aw.dispatch_event("claim_created", {"player_id": "p1", "amount": 1}, 1006, "ev-claim-1")
	if not bool(r_dup.get("deduped", false)):
		errors.append("event deduplication failed")

	var bad_grant = aw.grant_reward("g-bad", "p1", "ach_x", "src:test", "grant:test", -5)
	if bool(bad_grant.get("ok", false)):
		errors.append("negative coin burn grant was not rejected")

	var g_dup = aw.grant_reward("grant:p1:ach_first_boundary", "p1", "ach_first_boundary", "src:claims", "grant:ach_first_boundary", 20)
	if not bool(g_dup.get("deduped", false)):
		errors.append("reward grant ledger idempotency failed")

	var next_t = aw.peek_next_toast()
	if next_t.is_empty():
		errors.append("toast queue should contain unlocked toast")
	else:
		var dm = aw.dismiss_toast(str(next_t["toast_id"]), "controller", "manual")
		if not bool(dm.get("ok", false)) or not bool(dm["toast"].get("dismissed", false)):
			errors.append("controller toast dismiss failed")

	var ui_kbm = aw.build_ui_snapshot("p1", "kbm", "all", 0)
	var ui_pad = aw.build_ui_snapshot("p1", "controller", "all", 0)
	if ui_kbm["bindings"].keys().size() != ui_pad["bindings"].keys().size():
		errors.append("kbm/controller binding parity mismatch")

	var evt = aw.export_achievement_event("criterion_progress", {
		"event_name": "treaty_signed",
		"player_id": "p2",
		"achievement_id": "ach_ink_and_wax",
		"amount": 1,
	}, 1020, "idem-treaty-1")
	if int(evt.get("kind", 0)) != 30078:
		errors.append("federation event kind must be 30078")

	var peer = _script.new("node-b", "inst-b", "npub1testbeta")
	var imp1 = peer.import_achievement_event(evt)
	var imp2 = peer.import_achievement_event(evt)
	if not bool(imp1.get("ok", false)) or not bool(imp2.get("deduped", false)):
		errors.append("federation import or dedup failed")

	var stale_evt = aw.export_achievement_event("criterion_progress", {
		"event_name": "treaty_signed",
		"player_id": "p2",
		"achievement_id": "ach_ink_and_wax",
		"amount": 1,
	}, 1010, "idem-treaty-stale")
	stale_evt["envelope"]["seq"] = 0
	var imp_stale = peer.import_achievement_event(stale_evt)
	if not bool(imp_stale.get("ignored_stale_lww", false)):
		errors.append("LWW stale rejection failed")

	var saved = aw.to_dict()
	var restored = _script.new("node-c", "inst-c", "", false, false)
	var r_res = restored.from_dict(saved)
	if not bool(r_res.get("ok", false)) or int(r_res.get("unlocked", 0)) != 1:
		errors.append("to_dict/from_dict round-trip failed")

	return errors
