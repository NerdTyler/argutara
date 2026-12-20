class_name TutorialQuests
extends RefCounted
## Data-driven core-loop tutorial quest chain (Remaining Lane 4):
## standalone, main.gd-free module on branch contrib/gemini/tutorial-quests.
##
## Covers 12 ordered core-loop steps with dark-fantasy original terminology:
## The Realm, Emberdeep, The Hollow, Grave-token, Embersteel, Voidglass,
## Runewire, Sorcery, Shrine of dominion, and drop key G.
##
## Conventions matched to NerdTyler/argutara (f7bb93a), argutus-market (7bb917d),
## and Argutus-factions (24fd1d2):
## - Keyed by actor_npub so progress syncs across argutara / vanilla / hybrid.
## - Outer Nostr envelope: {id, pubkey, kind: 30078, created_at, tags, content, sig}
##   tags: [["d", "argutara-tutorial"], ["t", "argutus-fed"], ["node", node_id]]
## - Bounded dedup cursor: MAX_APPLIED_IDS := 8192 (FIFO eviction).
## - LWW conflict resolution: seq > ts > node_id > id.
## - No burned money: coin rewards require a valid source treasury OR explicit
##   starter_grant=true mint flag; double-claim blocked by idempotency keys.
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "tutorial"

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"

## Ordered 12-quest core-loop chain (no bosses, original dark-fantasy names).
const QUEST_CHAIN := [
	{
		"id": "tq:01_move_drop",
		"order": 1,
		"title": "First Steps in The Realm",
		"summary": "Move, look around, and drop an item with [G] (or controller drop button).",
		"action": "drop_item",
		"target": 1,
		"prereq": "",
		"reward_coins": 5,
		"reward_item": "item:dried_ration",
		"hint_kbm": "WASD move, mouse look, G drop",
		"hint_pad": "Left stick move, Right stick look, Down D-pad drop",
	},
	{
		"id": "tq:02_gather",
		"order": 2,
		"title": "Gather Timber & Stone",
		"summary": "Harvest logs and rough stone from The Realm.",
		"action": "gather_material",
		"target": 6,
		"prereq": "tq:01_move_drop",
		"reward_coins": 10,
		"reward_item": "item:torch_bundle",
		"hint_kbm": "Left-click to harvest",
		"hint_pad": "RT to harvest",
	},
	{
		"id": "tq:03_craft_bench",
		"order": 3,
		"title": "Shape the Workbench",
		"summary": "Craft planks, a workbench, and your first pickaxe.",
		"action": "craft_tool",
		"target": 1,
		"prereq": "tq:02_gather",
		"reward_coins": 15,
		"reward_item": "item:iron_nail_kit",
		"hint_kbm": "E/Tab inventory & craft",
		"hint_pad": "Y/Triangle inventory & craft",
	},
	{
		"id": "tq:04_shelter",
		"order": 4,
		"title": "Raise a Shelter",
		"summary": "Place walls and a roof to keep out the night chill.",
		"action": "place_block",
		"target": 12,
		"prereq": "tq:03_craft_bench",
		"reward_coins": 15,
		"reward_item": "",
		"hint_kbm": "Right-click to place",
		"hint_pad": "LT to place",
	},
	{
		"id": "tq:05_hearth",
		"order": 5,
		"title": "Light the Hearth",
		"summary": "Place a tallow torch or lit hearth inside your shelter.",
		"action": "light_hearth",
		"target": 1,
		"prereq": "tq:04_shelter",
		"reward_coins": 10,
		"reward_item": "item:ember_coal",
		"hint_kbm": "Select torch, Right-click",
		"hint_pad": "LB/RB select, LT place",
	},
	{
		"id": "tq:06_claim_land",
		"order": 6,
		"title": "Stake Your Claim",
		"summary": "Protect your shelter from outsiders with a land claim.",
		"action": "claim_land",
		"target": 1,
		"prereq": "tq:05_hearth",
		"reward_coins": 20,
		"reward_item": "",
		"hint_kbm": "/claim to stake land",
		"hint_pad": "Open menu -> Land Claim",
	},
	{
		"id": "tq:07_market_trade",
		"order": 7,
		"title": "Visit the Bazaar",
		"summary": "Buy or sell at a faction market stall or company shop.",
		"action": "market_trade",
		"target": 1,
		"prereq": "tq:06_claim_land",
		"reward_coins": 20,
		"reward_item": "",
		"hint_kbm": "Interact, Enter to trade",
		"hint_pad": "A to interact & trade",
	},
	{
		"id": "tq:08_equip_gear",
		"order": 8,
		"title": "Don Your Armor",
		"summary": "Equip forged iron or embersteel gear in an armor slot.",
		"action": "equip_gear",
		"target": 1,
		"prereq": "tq:07_market_trade",
		"reward_coins": 15,
		"reward_item": "item:embersteel_shard",
		"hint_kbm": "Open inventory, equip slot",
		"hint_pad": "A on gear slot",
	},
	{
		"id": "tq:09_grave_token",
		"order": 9,
		"title": "Keep the Grave-token",
		"summary": "Inspect grave loot recovery — dropped graves never decay.",
		"action": "recover_grave",
		"target": 1,
		"prereq": "tq:08_equip_gear",
		"reward_coins": 20,
		"reward_item": "item:grave_token",
		"hint_kbm": "Follow death marker on map",
		"hint_pad": "Map button -> death marker",
	},
	{
		"id": "tq:10_shrine_cleanse",
		"order": 10,
		"title": "Shrine of dominion",
		"summary": "Use a sorcery reagent at a shrine to mend personal Hollowing.",
		"action": "cleanse_shrine",
		"target": 1,
		"prereq": "tq:09_grave_token",
		"reward_coins": 25,
		"reward_item": "item:sorcery_scroll_ward",
		"hint_kbm": "Q cast / interact at shrine",
		"hint_pad": "X/Square cast at shrine",
	},
	{
		"id": "tq:11_runewire",
		"order": 11,
		"title": "Spark of Runewire",
		"summary": "Link a Runewire trigger to a door, lamp, or ward relay.",
		"action": "place_runewire",
		"target": 2,
		"prereq": "tq:10_shrine_cleanse",
		"reward_coins": 25,
		"reward_item": "item:voidglass_shard",
		"hint_kbm": "Place Runewire nodes",
		"hint_pad": "LT place Runewire nodes",
	},
	{
		"id": "tq:12_frontier",
		"order": 12,
		"title": "Beyond the Frontier",
		"summary": "Chart a path toward Emberdeep or The Hollow across the infinite map.",
		"action": "discover_biome",
		"target": 1,
		"prereq": "tq:11_runewire",
		"reward_coins": 40,
		"reward_item": "item:voidglass_shard",
		"hint_kbm": "Open map to track regions",
		"hint_pad": "Map button to track regions",
	},
]

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Per-player progress: actor_npub -> {progress: {qid: int}, completed: {qid: bool}, claimed: {qid: bool}, skipped: bool}
var players: Dictionary = {}

## Bounded FIFO applied-ID cursor (SyncCursor.java parity, max 8192).
var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

static func quest_by_id(quest_id: String) -> Dictionary:
	for q in QUEST_CHAIN:
		if str(q["id"]) == quest_id:
			return (q as Dictionary).duplicate(true)
	return {}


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


func _ensure_player(actor_npub: String) -> Dictionary:
	var key = actor_npub.strip_edges()
	if not players.has(key):
		players[key] = {
			"progress": {},
			"completed": {},
			"claimed": {},
			"skipped": false,
		}
	return players[key]


# ---------------------------------------------------------------------------
# Quest progress, skip/reset & reward claiming
# ---------------------------------------------------------------------------

func current_quest(actor_npub: String) -> Dictionary:
	var p = _ensure_player(actor_npub)
	if bool(p.get("skipped", false)):
		return {}
	var completed: Dictionary = p["completed"]
	for q in QUEST_CHAIN:
		var qid = str(q["id"])
		if not bool(completed.get(qid, false)):
			return (q as Dictionary).duplicate(true)
	return {}


func record_action(actor_npub: String, action_id: String, amount: int = 1, meta: Dictionary = {}) -> Dictionary:
	var key = actor_npub.strip_edges()
	if key.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "empty_npub"}
	if amount <= 0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_amount"}
	var idem = str(meta.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_action"}

	var p = _ensure_player(key)
	if bool(p.get("skipped", false)):
		return {"ok": true, "status": STATUS_APPLIED, "advanced": [], "completed": []}
	var prog: Dictionary = p["progress"]
	var done: Dictionary = p["completed"]
	var act = action_id.strip_edges().to_lower()
	var advanced: Array = []
	var newly_completed: Array = []

	for q in QUEST_CHAIN:
		var qid = str(q["id"])
		if bool(done.get(qid, false)):
			continue
		var prereq = str(q["prereq"])
		if not prereq.is_empty() and not bool(done.get(prereq, false)):
			continue
		if str(q["action"]) != act:
			continue
		var target = int(q["target"])
		var cur = mini(target, int(prog.get(qid, 0)) + amount)
		prog[qid] = cur
		advanced.append(qid)
		if cur >= target:
			done[qid] = true
			newly_completed.append(qid)

	if not idem.is_empty():
		_record_applied(idem)
	return {
		"ok": true,
		"status": STATUS_APPLIED,
		"advanced": advanced,
		"completed": newly_completed,
	}


## Claims a completed quest reward with idempotency dedup and no-burn treasury check.
## Coin rewards require either a valid source wallet (`source_wallet_key` present in
## `wallets`) OR explicit `opts.get("starter_grant", false) == true`.
func claim_reward(
		actor_npub: String,
		quest_id: String,
		wallets: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	var key = actor_npub.strip_edges()
	if key.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "empty_npub"}
	var q = quest_by_id(quest_id)
	if q.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "quest_not_found"}
	var p = _ensure_player(key)
	if not bool((p["completed"] as Dictionary).get(quest_id, false)):
		return {"ok": false, "status": STATUS_INVALID, "reason": "quest_not_completed"}
	if bool((p["claimed"] as Dictionary).get(quest_id, false)):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "already_claimed"}

	var idem = str(opts.get("idempotency_key", "reward:%s:%s" % [key, quest_id]))
	if has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}

	var coins = int(q.get("reward_coins", 0))
	var src_key = str(opts.get("source_wallet_key", "")).strip_edges()
	var starter_grant = bool(opts.get("starter_grant", false))
	if coins > 0:
		if not wallets.has(key):
			return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_player_wallet"}
		if not starter_grant:
			if src_key.is_empty() or not wallets.has(src_key):
				return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_reward_source"}
			if int(wallets[src_key]) < coins:
				return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_source_funds"}
			wallets[src_key] = int(wallets[src_key]) - coins
		wallets[key] = int(wallets[key]) + coins

	(p["claimed"] as Dictionary)[quest_id] = true
	_record_applied(idem)
	return {
		"ok": true,
		"status": STATUS_APPLIED,
		"quest_id": quest_id,
		"coins": coins,
		"reward_item": str(q.get("reward_item", "")),
		"source": "starter_grant" if starter_grant else src_key,
		"idempotency_key": idem,
	}


func skip_tutorial(actor_npub: String) -> Dictionary:
	var p = _ensure_player(actor_npub)
	p["skipped"] = true
	return {"ok": true, "actor_npub": actor_npub, "skipped": true}


func reset_tutorial(actor_npub: String) -> Dictionary:
	var key = actor_npub.strip_edges()
	players[key] = {"progress": {}, "completed": {}, "claimed": {}, "skipped": false}
	return {"ok": true, "actor_npub": key}


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_progress_event(actor_npub: String, opts: Dictionary = {}) -> Dictionary:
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
		"type": "TUTORIAL_SYNC",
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


func import_progress_event(event: Dictionary) -> Dictionary:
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

	var p: Dictionary = (payload_v as Dictionary).duplicate(true)
	players[actor] = {
		"progress": (p.get("progress", {}) as Dictionary).duplicate(true),
		"completed": (p.get("completed", {}) as Dictionary).duplicate(true),
		"claimed": (p.get("claimed", {}) as Dictionary).duplicate(true),
		"skipped": bool(p.get("skipped", false)),
	}
	_last_version[actor] = candidate
	_record_applied(eid)
	return {"ok": true, "status": STATUS_APPLIED, "actor_npub": actor, "event_id": eid}


# ---------------------------------------------------------------------------
# Controller / KBM UI snapshot
# ---------------------------------------------------------------------------

func build_quest_ui_snapshot(actor_npub: String) -> Dictionary:
	var p = _ensure_player(actor_npub)
	var prog: Dictionary = p["progress"]
	var done: Dictionary = p["completed"]
	var claimed: Dictionary = p["claimed"]
	var cur = current_quest(actor_npub)
	var cur_id = str(cur.get("id", ""))
	var rows: Array = []
	var focus_idx = 0
	for i in range(QUEST_CHAIN.size()):
		var q: Dictionary = QUEST_CHAIN[i]
		var qid = str(q["id"])
		var is_cur = (qid == cur_id)
		if is_cur:
			focus_idx = i
		rows.append({
			"index": i,
			"id": qid,
			"title": str(q["title"]),
			"summary": str(q["summary"]),
			"progress": int(prog.get(qid, 0)),
			"target": int(q["target"]),
			"completed": bool(done.get(qid, false)),
			"claimed": bool(claimed.get(qid, false)),
			"is_current": is_cur,
			"reward_coins": int(q["reward_coins"]),
			"reward_item": str(q["reward_item"]),
			"hint_kbm": str(q["hint_kbm"]),
			"hint_pad": str(q["hint_pad"]),
		})
	return {
		"ok": true,
		"actor_npub": actor_npub,
		"node_id": node_id,
		"skipped": bool(p.get("skipped", false)),
		"current_quest_id": cur_id,
		"completed_count": done.size(),
		"total_count": QUEST_CHAIN.size(),
		"initial_focus_index": focus_idx if not rows.is_empty() else -1,
		"controls": {"confirm": "claim_reward", "alt": "skip_tutorial", "back": "close"},
		"rows": rows,
	}


# ---------------------------------------------------------------------------
# Hermetic JSON-safe serialization (zero FileAccess / user:// I/O)
# ---------------------------------------------------------------------------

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
	var ord_v: Variant = data.get("applied_order", [])
	if ord_v is Array:
		for eid in ord_v:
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
	var _script = load("res://scripts/tutorial_quests.gd")
	var tq = _script.new()
	var npub = "npub1player000000000000000000000000000000000000000000000000000"

	_expect(failures, not tq.director_enabled, "director_enabled must default false")
	_expect(failures, QUEST_CHAIN.size() == 12, "tutorial chain must have 12 quests")
	_expect(failures, str(tq.current_quest(npub)["id"]) == "tq:01_move_drop", "first quest mismatch")

	# 1. Prerequisite gating: cannot complete quest 2 before quest 1
	var r_premature = tq.record_action(npub, "gather_material", 6)
	_expect(failures, (r_premature["completed"] as Array).is_empty(), "prereq gating must block quest 2")

	# 2. Complete quest 1 (drop with G) & test reward claiming + no-burn + no double-claim
	var r1 = tq.record_action(npub, "drop_item", 1, {"idempotency_key": "act:1"})
	_expect(failures, (r1["completed"] as Array).has("tq:01_move_drop"), "quest 1 should complete")
	_expect(failures, str(tq.record_action(npub, "drop_item", 1, {"idempotency_key": "act:1"})["status"]) == STATUS_DUPLICATE,
		"duplicate action idempotency key must drop")
	_expect(failures, str(tq.current_quest(npub)["id"]) == "tq:02_gather", "current quest should advance to 2")

	var wallets = {npub: 0}
	var bad_src = tq.claim_reward(npub, "tq:01_move_drop", wallets)
	_expect(failures, str(bad_src["status"]) == STATUS_REJECTED_BURN, "missing source wallet must reject unless starter_grant")
	wallets["treasury:starter"] = 100
	var ok_rew = tq.claim_reward(npub, "tq:01_move_drop", wallets, {"source_wallet_key": "treasury:starter"})
	_expect(failures, bool(ok_rew["ok"]) and int(wallets[npub]) == 5 and int(wallets["treasury:starter"]) == 95,
		"reward transfer math mismatch")
	var dup_rew = tq.claim_reward(npub, "tq:01_move_drop", wallets, {"source_wallet_key": "treasury:starter"})
	_expect(failures, str(dup_rew["status"]) == STATUS_DUPLICATE, "double claim must be blocked")

	# 3. Federation export/import & LWW
	var ev = tq.export_progress_event(npub, {"seq": 3, "ts": 1500, "node_id": "argutara"})
	var tq2 = _script.new()
	tq2.node_id = "vanilla"
	_expect(failures, str(tq2.import_progress_event(ev)["status"]) == STATUS_APPLIED, "import tutorial event failed")
	_expect(failures, str(tq2.import_progress_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate event must drop")
	var ev_old = tq.export_progress_event(npub, {"seq": 1, "ts": 500, "node_id": "hybrid"})
	_expect(failures, str(tq2.import_progress_event(ev_old)["status"]) == STATUS_STALE, "stale event must reject")
	_expect(failures, str(tq2.current_quest(npub)["id"]) == "tq:02_gather", "restored progress mismatch")

	# 4. UI snapshot + skip/reset + JSON round-trip
	var snap = tq2.build_quest_ui_snapshot(npub)
	_expect(failures, bool(snap["ok"]) and int(snap["completed_count"]) == 1 and int(snap["initial_focus_index"]) == 1,
		"UI snapshot count/focus mismatch")
	tq2.skip_tutorial(npub)
	_expect(failures, tq2.current_quest(npub).is_empty(), "skipped tutorial should have no current quest")
	tq2.reset_tutorial(npub)
	_expect(failures, str(tq2.current_quest(npub)["id"]) == "tq:01_move_drop", "reset should return quest 1")
	var parsed = JSON.parse_string(JSON.stringify(tq2.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
