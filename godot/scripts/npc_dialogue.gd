class_name NpcDialogue
extends RefCounted
## Branching NPC conversations, reputation gates, state-driven barks & quest hooks
## (Round 6, Lane 1): standalone, main.gd-free module on contrib/gemini/npc-dialogue.
##
## Plugin alignment (NerdTyler/argutus-npcs @ 48b6640 & docs/PLUGIN_SCOPE.md):
## - NOTE / AMBIGUITY FLAGGED: argutus-npcs SPEC.md has NO branching dialogue trees
##   (0 hits); this module adds them cleanly for docs/QUEUE.md while strictly keeping:
##   * Reputation ("access, never power"): gates dialogue/plot/access options only,
##     NEVER grants tax, rate, damage, or payout buffs.
##   * Local barks (§24.2): radius 24 blocks, max 3/NPC/day, priority unpaid_wage >
##     tourism_report > role_flavor; marked bridge_excluded := true.
##   * Quest hooks (§73): C1..C5 / F1 families matching QuestNeedsMath priority
##     (C4 -> C2 -> C1 -> F1 -> C5) + fail-soft hook emission.
## - Federation sync-serializable (kind 30078, d=argutara-dialogue, MAX_APPLIED_IDS := 8192).
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "dialogue"

const BARK_RADIUS_BLOCKS := 24
const BARK_MAX_PER_NPC_PER_DAY := 3
const QUEST_FAMILY_PRIORITY := ["C4", "C2", "C1", "F1", "C5"]

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Conversation trees keyed by tree_id -> {id, entry_node, nodes: {node_id: {speaker, text, choices: [...]}}}
var trees: Dictionary = {}

## Per-player/NPC reputation standing ("access, never power"): "npub::npc_or_faction" -> int.
var reputation: Dictionary = {}

## Daily bark counters: "npc_id::day" -> int (capped at BARK_MAX_PER_NPC_PER_DAY).
var _bark_counts: Dictionary = {}

## Emitted quest hooks (for MmoHook / TutorialQuests consumer).
var pending_quest_hooks: Array = []

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

static func rep_key(actor_npub: String, target_id: String) -> String:
	return "%s::%s" % [actor_npub.strip_edges(), target_id.strip_edges()]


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


# ---------------------------------------------------------------------------
# Reputation ("access, never power") & condition evaluation
# ---------------------------------------------------------------------------

func get_reputation(actor_npub: String, target_id: String) -> int:
	return int(reputation.get(rep_key(actor_npub, target_id), 0))


func add_reputation(actor_npub: String, target_id: String, delta: int) -> int:
	var k = rep_key(actor_npub, target_id)
	var next_val = clampi(int(reputation.get(k, 0)) + delta, -100, 100)
	reputation[k] = next_val
	return next_val


func eval_condition(cond: Dictionary, actor_npub: String, ctx: Dictionary = {}) -> bool:
	if cond.is_empty():
		return true
	if cond.has("min_rep"):
		var target = str(cond.get("rep_target", ctx.get("npc_id", "")))
		if get_reputation(actor_npub, target) < int(cond["min_rep"]):
			return false
	if cond.has("max_rep"):
		var target2 = str(cond.get("rep_target", ctx.get("npc_id", "")))
		if get_reputation(actor_npub, target2) > int(cond["max_rep"]):
			return false
	if cond.has("requires_flag"):
		var flags: Dictionary = ctx.get("flags", {})
		if not bool(flags.get(str(cond["requires_flag"]), false)):
			return false
	return true


# ---------------------------------------------------------------------------
# Branching dialogue trees & quest hook emission
# ---------------------------------------------------------------------------

func register_tree(tree_id: String, entry_node: String, nodes: Dictionary) -> Dictionary:
	var tid = tree_id.strip_edges()
	if tid.is_empty() or entry_node.is_empty() or not nodes.has(entry_node):
		return {"ok": false, "reason": "invalid_tree"}
	trees[tid] = {
		"id": tid,
		"entry_node": entry_node,
		"nodes": nodes.duplicate(true),
	}
	return {"ok": true, "reason": "", "tree_id": tid}


func start_conversation(tree_id: String, actor_npub: String, ctx: Dictionary = {}) -> Dictionary:
	if not trees.has(tree_id):
		return {"ok": false, "reason": "tree_not_found"}
	var tree: Dictionary = trees[tree_id]
	return _render_node(tree, str(tree["entry_node"]), actor_npub, ctx)


func choose_option(
		tree_id: String,
		node_key: String,
		choice_index: int,
		actor_npub: String,
		ctx: Dictionary = {}) -> Dictionary:
	if not trees.has(tree_id):
		return {"ok": false, "reason": "tree_not_found"}
	var tree: Dictionary = trees[tree_id]
	var nodes: Dictionary = tree["nodes"]
	if not nodes.has(node_key):
		return {"ok": false, "reason": "node_not_found"}
	var rendered = _render_node(tree, node_key, actor_npub, ctx)
	var avail: Array = rendered["choices"]
	if choice_index < 0 or choice_index >= avail.size():
		return {"ok": false, "reason": "invalid_choice_index"}
	var ch: Dictionary = avail[choice_index]

	# Apply optional reputation delta (access only, never buffs/taxes)
	if ch.has("rep_delta"):
		var rt = str(ch.get("rep_target", ctx.get("npc_id", "")))
		add_reputation(actor_npub, rt, int(ch["rep_delta"]))

	# Emit optional quest hook (fail-soft if MMO/tutorial hook not wired)
	if ch.has("emit_quest_hook"):
		var qh: Dictionary = (ch["emit_quest_hook"] as Dictionary).duplicate(true)
		qh["actor_npub"] = actor_npub
		qh["npc_id"] = str(ctx.get("npc_id", ""))
		pending_quest_hooks.append(qh)

	var next_key = str(ch.get("next", ""))
	if next_key.is_empty():
		return {"ok": true, "ended": true, "node": {}, "choices": []}
	if not nodes.has(next_key):
		return {"ok": false, "reason": "next_node_not_found"}
	return _render_node(tree, next_key, actor_npub, ctx)


func _render_node(tree: Dictionary, node_key: String, actor_npub: String, ctx: Dictionary) -> Dictionary:
	var n: Dictionary = (tree["nodes"] as Dictionary)[node_key]
	var visible_choices: Array = []
	var idx = 0
	for cv in n.get("choices", []):
		if not (cv is Dictionary):
			continue
		var c: Dictionary = cv
		if not eval_condition(c.get("condition", {}), actor_npub, ctx):
			continue
		var out_c = c.duplicate(true)
		out_c["index"] = idx
		visible_choices.append(out_c)
		idx += 1
	return {
		"ok": true,
		"ended": false,
		"tree_id": str(tree["id"]),
		"node_key": node_key,
		"speaker": str(n.get("speaker", "")),
		"text": str(n.get("text", "")),
		"choices": visible_choices,
		"initial_focus_index": 0 if not visible_choices.is_empty() else -1,
		"controls": {"confirm": "choose", "alt": "skip_line", "back": "close"},
	}


func drain_quest_hooks() -> Array:
	var out = pending_quest_hooks.duplicate(true)
	pending_quest_hooks.clear()
	return out


# ---------------------------------------------------------------------------
# Local barks (argutus-npcs §24.2 — NEVER bridged)
# ---------------------------------------------------------------------------

func select_bark(npc_id: String, day: int, state: Dictionary) -> Dictionary:
	var key = "%s::%d" % [npc_id, day]
	var used = int(_bark_counts.get(key, 0))
	if used >= BARK_MAX_PER_NPC_PER_DAY:
		return {"ok": false, "reason": "daily_bark_cap", "bridge_excluded": true}
	var line = ""
	var kind = "role"
	if bool(state.get("unpaid_wages", false)):
		line = "Still waiting on my wages..."
		kind = "unpaid_wage"
	elif not str(state.get("tourism_report", "")).is_empty():
		line = str(state["tourism_report"])
		kind = "tourism_report"
	else:
		line = str(state.get("role_line", "Quiet day in The Realm."))
		kind = "role"
	_bark_counts[key] = used + 1
	return {
		"ok": true,
		"npc_id": npc_id,
		"kind": kind,
		"text": line,
		"radius_blocks": BARK_RADIUS_BLOCKS,
		"bridge_excluded": true,
	}


# ---------------------------------------------------------------------------
# Federation export / import (reputation & trees only; barks excluded!)
# ---------------------------------------------------------------------------

func export_dialogue_event(opts: Dictionary = {}) -> Dictionary:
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
		"type": "DIALOGUE_SYNC",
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


func import_dialogue_event(event: Dictionary) -> Dictionary:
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


func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"trees": trees.duplicate(true),
		"reputation": reputation.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	if data.get("trees", {}) is Dictionary:
		trees = (data["trees"] as Dictionary).duplicate(true)
	if data.get("reputation", {}) is Dictionary:
		reputation = (data["reputation"] as Dictionary).duplicate(true)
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
	var _script = load("res://scripts/npc_dialogue.gd")
	var nd = _script.new()
	nd.node_id = "argutara"
	_expect(failures, not nd.director_enabled, "director_enabled must default false")

	# 1. Register branching tree with rep gate & quest hook
	nd.register_tree("dlg:merchant", "root", {
		"root": {
			"speaker": "Alden",
			"text": "What brings you to the bazaar?",
			"choices": [
				{"text": "Show me work.", "next": "", "emit_quest_hook": {"family": "C1", "action": "market_trade"}},
				{"text": "Any charter plots?", "next": "vip", "condition": {"min_rep": 10, "rep_target": "npc:alden"}},
			],
		},
		"vip": {
			"speaker": "Alden",
			"text": "You have supplier standing — first pick of plots.",
			"choices": [{"text": "Thanks.", "next": ""}],
		},
	})

	var ctx = {"npc_id": "npc:alden"}
	var s1 = nd.start_conversation("dlg:merchant", "npub1alice", ctx)
	_expect(failures, (s1["choices"] as Array).size() == 1, "low rep should hide gated choice")
	nd.add_reputation("npub1alice", "npc:alden", 15)
	var s2 = nd.start_conversation("dlg:merchant", "npub1alice", ctx)
	_expect(failures, (s2["choices"] as Array).size() == 2, "high rep should unlock access choice")

	# 2. Choosing option emits quest hook & navigates branch
	var c1 = nd.choose_option("dlg:merchant", "root", 0, "npub1alice", ctx)
	_expect(failures, bool(c1["ended"]), "first choice should end conversation")
	var hooks = nd.drain_quest_hooks()
	_expect(failures, hooks.size() == 1 and str(hooks[0]["family"]) == "C1", "quest hook emission mismatch")
	var c2 = nd.choose_option("dlg:merchant", "root", 1, "npub1alice", ctx)
	_expect(failures, str(c2["node_key"]) == "vip", "second choice should jump to vip node")

	# 3. Local barks priority & daily cap (bridge_excluded == true)
	var b1 = nd.select_bark("npc:alden", 1, {"unpaid_wages": true, "tourism_report": "Nice inn."})
	_expect(failures, str(b1["kind"]) == "unpaid_wage" and bool(b1["bridge_excluded"]), "unpaid wage outranks tourism & excluded from bridge")
	nd.select_bark("npc:alden", 1, {"tourism_report": "Great tavern."})
	nd.select_bark("npc:alden", 1, {"role_line": "Fresh grain."})
	_expect(failures, not bool(nd.select_bark("npc:alden", 1, {})["ok"]), "4th bark on same day must be capped")

	# 4. Federation export/import & LWW (barks not included in to_dict)
	var ev = nd.export_dialogue_event({"seq": 2, "ts": 1000, "node_id": "argutara"})
	var nd2 = _script.new()
	_expect(failures, str(nd2.import_dialogue_event(ev)["status"]) == STATUS_APPLIED, "import dialogue event failed")
	_expect(failures, str(nd2.import_dialogue_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate event must drop")
	_expect(failures, nd2.get_reputation("npub1alice", "npc:alden") == 15, "reputation synced across nodes")

	return failures
