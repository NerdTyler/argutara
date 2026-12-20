class_name ServerBrowser
extends RefCounted
## Relay-sourced server browser, presence heartbeat expiry, multi-filter/sort
## queries, party finder listings, KBM + controller UI snapshots, and
## Nostr-compatible federation sync envelopes for Argutara.
##
## Clean-room MIT implementation. Does NOT touch `godot/scripts/main.gd`.
## Director hooks default OFF. No boss encounters or boss-themed listings.
##
## Integration note (Godot 4.8 class_name trap fix):
##   const ServerBrowserMod = preload("res://scripts/server_browser.gd")
##   var browser = ServerBrowserMod.new()

const VERSION := "1.0.0"
const FED_EVENT_KIND := 30078
const FED_TAG_D := "argutara-server-browser"
const FED_TAG_T := "argutus-fed"
const MAX_APPLIED_IDS := 8192

const DEFAULT_STALE_TTL_SEC := 180
const MAX_SERVERS := 512
const MAX_PARTIES := 512
const MAX_TAGS_PER_LISTING := 12
const PARTY_MIN_SIZE := 2
const PARTY_MAX_SIZE_CAP := 16
const MAX_PENDING_REQUESTS := 32

const VALID_NODE_TYPES := ["argutara", "vanilla", "hybrid"]
const VALID_MODES := ["survival", "realm", "chronicle", "skirmish", "sanctuary", "coop"]
const VALID_SORT_KEYS := ["ping", "players", "open_slots", "recent", "name"]
const VALID_INPUT_MODES := ["kbm", "controller"]
const VALID_EVENT_TYPES := [
	"server_upsert",
	"server_heartbeat",
	"server_remove",
	"party_upsert",
	"party_join_request",
	"party_invite",
	"party_accept",
	"party_leave",
	"party_close",
	"prune_stale",
]

const KBM_BINDINGS := {
	"move_up": "W / Up",
	"move_down": "S / Down",
	"tab_prev": "Q / Shift+Tab",
	"tab_next": "E / Tab",
	"confirm": "Enter / Space",
	"refresh": "R",
	"toggle_filters": "F",
	"join_or_request": "J",
	"invite": "I",
	"leave_party": "L",
	"back": "Esc",
}

const CONTROLLER_BINDINGS := {
	"move_up": "D-Pad Up / L-Stick Up",
	"move_down": "D-Pad Down / L-Stick Down",
	"tab_prev": "LB / L1",
	"tab_next": "RB / R1",
	"confirm": "A / Cross",
	"refresh": "Y / Triangle",
	"toggle_filters": "X / Square",
	"join_or_request": "A / Cross",
	"invite": "View / Share",
	"leave_party": "LT / L2",
	"back": "B / Circle",
}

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

var _servers: Dictionary = {} # server_id -> Dictionary
var _parties: Dictionary = {} # party_id -> Dictionary


func _init(
	p_node_id: String = "local-node",
	p_instance_id: String = "argutara-local",
	p_actor_npub: String = "",
	p_director_enabled: bool = false
) -> void:
	node_id = _sanitize_id(p_node_id, "local-node")
	instance_id = _sanitize_id(p_instance_id, "argutara-local")
	actor_npub = str(p_actor_npub).strip_edges()
	director_enabled = bool(p_director_enabled)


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
		if is_alnum or ch == "-" or ch == "_" or ch == ".":
			out += ch
		elif ch == " ":
			out += "-"
	if out.is_empty():
		return fallback
	return out.substr(0, 64)


func _normalize_tags(raw_tags) -> Array:
	var seen: Dictionary = {}
	var out: Array = []
	if typeof(raw_tags) != TYPE_ARRAY:
		return out
	for item in raw_tags:
		var t: String = _sanitize_id(str(item), "")
		if t.is_empty() or seen.has(t):
			continue
		seen[t] = true
		out.append(t)
		if out.size() >= MAX_TAGS_PER_LISTING:
			break
	return out


func _normalize_node_type(raw: String) -> String:
	var nt: String = raw.strip_edges().to_lower()
	if nt in VALID_NODE_TYPES:
		return nt
	return "argutara"


func _normalize_mode(raw: String) -> String:
	var m: String = raw.strip_edges().to_lower()
	if m in VALID_MODES:
		return m
	return "realm"


func _make_event_id(evt_type: String, seq_num: int, ts: int, seed_key: String = "") -> String:
	var base: String = "%s:%d:%d:%s:%s" % [node_id, seq_num, ts, evt_type, seed_key]
	return "sb-%s" % base.sha256_text().substr(0, 20)


func _remember_applied_id(evt_id: String) -> void:
	if evt_id.is_empty() or _applied_id_set.has(evt_id):
		return
	_applied_ids.append(evt_id)
	_applied_id_set[evt_id] = true
	while _applied_ids.size() > MAX_APPLIED_IDS:
		var oldest: String = str(_applied_ids.pop_front())
		_applied_id_set.erase(oldest)


func _lww_compare(a: Dictionary, b: Dictionary) -> int:
	# Returns 1 if a wins over b, -1 if b wins over a, 0 if identical.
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


func _ensure_server_capacity() -> void:
	if _servers.size() < MAX_SERVERS:
		return
	var oldest_id: String = ""
	var oldest_ts: int = 9223372036854775807
	for sid in _servers.keys():
		var ts: int = int(_servers[sid].get("last_seen_ts", 0))
		if ts < oldest_ts:
			oldest_ts = ts
			oldest_id = str(sid)
	if not oldest_id.is_empty():
		_servers.erase(oldest_id)


func _ensure_party_capacity() -> void:
	if _parties.size() < MAX_PARTIES:
		return
	var oldest_id: String = ""
	var oldest_ts: int = 9223372036854775807
	for pid in _parties.keys():
		var ts: int = int(_parties[pid].get("last_seen_ts", 0))
		if ts < oldest_ts:
			oldest_ts = ts
			oldest_id = str(pid)
	if not oldest_id.is_empty():
		_parties.erase(oldest_id)


func upsert_server(raw: Dictionary, now_ts: int = -1) -> Dictionary:
	var server_id: String = _sanitize_id(str(raw.get("server_id", raw.get("id", ""))), "")
	if server_id.is_empty():
		return {"ok": false, "error": "missing_server_id"}
	var ts: int = int(raw.get("last_seen_ts", -1))
	if ts < 0:
		ts = _now(now_ts)

	var cap: int = maxi(1, int(raw.get("player_cap", 24)))
	var count: int = clampi(int(raw.get("player_count", 0)), 0, cap)
	var ping_raw: int = int(raw.get("ping_ms", -1))
	var ping_ms: int = ping_raw if ping_raw >= 0 else -1
	var nt: String = _normalize_node_type(str(raw.get("node_type", "argutara")))
	var federated: bool = bool(raw.get("federated", nt != "vanilla"))

	var record: Dictionary = {
		"server_id": server_id,
		"name": str(raw.get("name", server_id)).strip_edges().substr(0, 64),
		"summary": str(raw.get("summary", "")).strip_edges().substr(0, 180),
		"node_type": nt,
		"region": _sanitize_id(str(raw.get("region", "na-east")), "na-east"),
		"version": str(raw.get("version", "0.23.18")).strip_edges().substr(0, 24),
		"mode": _normalize_mode(str(raw.get("mode", "realm"))),
		"player_count": count,
		"player_cap": cap,
		"open_slots": maxi(0, cap - count),
		"tags": _normalize_tags(raw.get("tags", [])),
		"ping_ms": ping_ms,
		"federated": federated,
		"relay_url": str(raw.get("relay_url", "")).strip_edges().substr(0, 160),
		"endpoint": str(raw.get("endpoint", "")).strip_edges().substr(0, 160),
		"host_node_id": _sanitize_id(str(raw.get("host_node_id", node_id)), node_id),
		"director_enabled": bool(raw.get("director_enabled", false)),
		"last_seen_ts": ts,
	}

	if not _servers.has(server_id):
		_ensure_server_capacity()
	_servers[server_id] = record
	return {"ok": true, "server": record.duplicate(true)}


func record_heartbeat(
	server_id: String,
	now_ts: int = -1,
	player_count: int = -1,
	ping_ms: int = -2
) -> Dictionary:
	var sid: String = _sanitize_id(server_id, "")
	if not _servers.has(sid):
		return {"ok": false, "error": "server_not_found"}
	var ts: int = _now(now_ts)
	var rec: Dictionary = _servers[sid]
	rec["last_seen_ts"] = ts
	if player_count >= 0:
		var cap: int = maxi(1, int(rec.get("player_cap", 24)))
		var clamped: int = clampi(player_count, 0, cap)
		rec["player_count"] = clamped
		rec["open_slots"] = maxi(0, cap - clamped)
	if ping_ms >= -1:
		rec["ping_ms"] = ping_ms
	_servers[sid] = rec
	return {"ok": true, "server": rec.duplicate(true)}


func remove_server(server_id: String) -> Dictionary:
	var sid: String = _sanitize_id(server_id, "")
	if not _servers.has(sid):
		return {"ok": false, "error": "server_not_found"}
	_servers.erase(sid)
	return {"ok": true, "server_id": sid}


func get_server(server_id: String) -> Dictionary:
	var sid: String = _sanitize_id(server_id, "")
	if not _servers.has(sid):
		return {}
	return _servers[sid].duplicate(true)


func prune_stale(now_ts: int = -1, ttl_sec: int = DEFAULT_STALE_TTL_SEC) -> Dictionary:
	var ts: int = _now(now_ts)
	var effective_ttl: int = maxi(1, ttl_sec)
	var removed_servers: Array = []
	var removed_parties: Array = []

	for sid in _servers.keys().duplicate():
		var last_seen: int = int(_servers[sid].get("last_seen_ts", 0))
		if ts - last_seen > effective_ttl:
			removed_servers.append(str(sid))
			_servers.erase(sid)

	for pid in _parties.keys().duplicate():
		var last_seen_p: int = int(_parties[pid].get("last_seen_ts", 0))
		if ts - last_seen_p > effective_ttl:
			removed_parties.append(str(pid))
			_parties.erase(pid)

	return {
		"ok": true,
		"now_ts": ts,
		"ttl_sec": effective_ttl,
		"removed_servers": removed_servers,
		"removed_parties": removed_parties,
		"remaining_servers": _servers.size(),
		"remaining_parties": _parties.size(),
	}


func query_servers(filters: Dictionary = {}, sort_by: String = "ping") -> Array:
	var federated_only: bool = bool(filters.get("federated_only", false))
	var node_type_filter: String = str(filters.get("node_type", "")).strip_edges().to_lower()
	var mode_filter: String = str(filters.get("mode", "")).strip_edges().to_lower()
	var region_filter: String = str(filters.get("region", "")).strip_edges().to_lower()
	var open_slots_only: bool = bool(filters.get("open_slots_only", false))
	var min_open_slots: int = int(filters.get("min_open_slots", 1 if open_slots_only else 0))
	var max_ping_ms: int = int(filters.get("max_ping_ms", -1))
	var text_query: String = str(filters.get("query", "")).strip_edges().to_lower()
	var single_tag: String = _sanitize_id(str(filters.get("tag", "")), "")
	var required_tags: Array = _normalize_tags(filters.get("tags", []))
	if not single_tag.is_empty() and not (single_tag in required_tags):
		required_tags.append(single_tag)

	var matches: Array = []
	for sid in _servers.keys():
		var rec: Dictionary = _servers[sid]
		if federated_only and not bool(rec.get("federated", false)):
			continue
		if not node_type_filter.is_empty() and str(rec.get("node_type", "")) != node_type_filter:
			continue
		if not mode_filter.is_empty() and str(rec.get("mode", "")) != mode_filter:
			continue
		if not region_filter.is_empty() and str(rec.get("region", "")) != region_filter:
			continue
		var open_slots: int = int(rec.get("open_slots", 0))
		if min_open_slots > 0 and open_slots < min_open_slots:
			continue
		var ping_ms: int = int(rec.get("ping_ms", -1))
		if max_ping_ms >= 0 and (ping_ms < 0 or ping_ms > max_ping_ms):
			continue
		if required_tags.size() > 0:
			var rec_tags: Array = rec.get("tags", [])
			var all_present: bool = true
			for req in required_tags:
				if not (req in rec_tags):
					all_present = false
					break
			if not all_present:
				continue
		if not text_query.is_empty():
			var haystack: String = "%s %s %s %s %s %s" % [
				str(rec.get("server_id", "")),
				str(rec.get("name", "")),
				str(rec.get("summary", "")),
				str(rec.get("region", "")),
				str(rec.get("mode", "")),
				" ".join(rec.get("tags", [])),
			]
			if haystack.to_lower().find(text_query) == -1:
				continue
		matches.append(rec.duplicate(true))

	var sort_key: String = sort_by.strip_edges().to_lower()
	if not (sort_key in VALID_SORT_KEYS):
		sort_key = "ping"
	var sort_desc: bool = bool(filters.get("sort_desc", false))

	matches.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var cmp: int = 0
		match sort_key:
			"ping":
				var ap: int = int(a.get("ping_ms", -1))
				var bp: int = int(b.get("ping_ms", -1))
				var a_eff: int = ap if ap >= 0 else 999999
				var b_eff: int = bp if bp >= 0 else 999999
				cmp = a_eff - b_eff
			"players":
				cmp = int(b.get("player_count", 0)) - int(a.get("player_count", 0))
			"open_slots":
				cmp = int(b.get("open_slots", 0)) - int(a.get("open_slots", 0))
			"recent":
				cmp = int(b.get("last_seen_ts", 0)) - int(a.get("last_seen_ts", 0))
			"name":
				var an: String = str(a.get("name", "")).to_lower()
				var bn: String = str(b.get("name", "")).to_lower()
				cmp = -1 if an < bn else (1 if an > bn else 0)
		if sort_desc:
			cmp = -cmp
		if cmp == 0:
			return str(a.get("server_id", "")) < str(b.get("server_id", ""))
		return cmp < 0
	)
	return matches


func upsert_party(raw: Dictionary, now_ts: int = -1) -> Dictionary:
	var party_id: String = _sanitize_id(str(raw.get("party_id", raw.get("id", ""))), "")
	var host_id: String = _sanitize_id(str(raw.get("host_id", "")), "")
	if party_id.is_empty():
		return {"ok": false, "error": "missing_party_id"}
	if host_id.is_empty():
		return {"ok": false, "error": "missing_host_id"}
	var ts: int = int(raw.get("last_seen_ts", -1))
	if ts < 0:
		ts = _now(now_ts)

	var max_size: int = clampi(int(raw.get("max_size", 4)), PARTY_MIN_SIZE, PARTY_MAX_SIZE_CAP)
	var members: Array = []
	var seen_members: Dictionary = {}
	var raw_members = raw.get("members", [host_id])
	if typeof(raw_members) == TYPE_ARRAY:
		for m in raw_members:
			var mid: String = _sanitize_id(str(m), "")
			if mid.is_empty() or seen_members.has(mid):
				continue
			seen_members[mid] = true
			members.append(mid)
			if members.size() >= max_size:
				break
	if not seen_members.has(host_id):
		if members.size() >= max_size:
			members.pop_back()
		members.insert(0, host_id)

	var pending_clean: Array = []
	var raw_pending = raw.get("pending_requests", [])
	if typeof(raw_pending) == TYPE_ARRAY:
		for req in raw_pending:
			if typeof(req) == TYPE_DICTIONARY:
				var pid_req: String = _sanitize_id(str(req.get("player_id", "")), "")
				if pid_req.is_empty() or pid_req in members:
					continue
				pending_clean.append({
					"player_id": pid_req,
					"note": str(req.get("note", "")).strip_edges().substr(0, 120),
					"ts": int(req.get("ts", ts)),
				})

	var invited_clean: Array = []
	var raw_invited = raw.get("invited_ids", [])
	if typeof(raw_invited) == TYPE_ARRAY:
		for inv in raw_invited:
			var iid: String = _sanitize_id(str(inv), "")
			if iid.is_empty() or iid in members or iid in invited_clean:
				continue
			invited_clean.append(iid)

	var rec: Dictionary = {
		"party_id": party_id,
		"host_id": host_id,
		"title": str(raw.get("title", party_id)).strip_edges().substr(0, 64),
		"server_id": _sanitize_id(str(raw.get("server_id", "")), ""),
		"mode": _normalize_mode(str(raw.get("mode", "realm"))),
		"region": _sanitize_id(str(raw.get("region", "na-east")), "na-east"),
		"max_size": max_size,
		"members": members,
		"open_slots": maxi(0, max_size - members.size()),
		"pending_requests": pending_clean,
		"invited_ids": invited_clean,
		"tags": _normalize_tags(raw.get("tags", [])),
		"federated": bool(raw.get("federated", true)),
		"status": str(raw.get("status", "open")).strip_edges().to_lower(),
		"last_seen_ts": ts,
	}
	if rec["status"] != "closed":
		rec["status"] = "full" if rec["members"].size() >= max_size else "open"

	if not _parties.has(party_id):
		_ensure_party_capacity()
	_parties[party_id] = rec
	return {"ok": true, "party": rec.duplicate(true)}


func get_party(party_id: String) -> Dictionary:
	var pid: String = _sanitize_id(party_id, "")
	if not _parties.has(pid):
		return {}
	return _parties[pid].duplicate(true)


func query_parties(filters: Dictionary = {}) -> Array:
	var federated_only: bool = bool(filters.get("federated_only", false))
	var mode_filter: String = str(filters.get("mode", "")).strip_edges().to_lower()
	var region_filter: String = str(filters.get("region", "")).strip_edges().to_lower()
	var open_slots_only: bool = bool(filters.get("open_slots_only", false))
	var text_query: String = str(filters.get("query", "")).strip_edges().to_lower()
	var server_filter: String = _sanitize_id(str(filters.get("server_id", "")), "")

	var out: Array = []
	for pid in _parties.keys():
		var p: Dictionary = _parties[pid]
		if str(p.get("status", "open")) == "closed":
			continue
		if federated_only and not bool(p.get("federated", false)):
			continue
		if not mode_filter.is_empty() and str(p.get("mode", "")) != mode_filter:
			continue
		if not region_filter.is_empty() and str(p.get("region", "")) != region_filter:
			continue
		if not server_filter.is_empty() and str(p.get("server_id", "")) != server_filter:
			continue
		if open_slots_only and int(p.get("open_slots", 0)) <= 0:
			continue
		if not text_query.is_empty():
			var haystack: String = "%s %s %s %s %s" % [
				str(p.get("party_id", "")),
				str(p.get("title", "")),
				str(p.get("mode", "")),
				str(p.get("region", "")),
				" ".join(p.get("tags", [])),
			]
			if haystack.to_lower().find(text_query) == -1:
				continue
		out.append(p.duplicate(true))

	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ao: int = int(a.get("open_slots", 0))
		var bo: int = int(b.get("open_slots", 0))
		if ao != bo:
			return ao > bo
		var at: int = int(a.get("last_seen_ts", 0))
		var bt: int = int(b.get("last_seen_ts", 0))
		if at != bt:
			return at > bt
		return str(a.get("party_id", "")) < str(b.get("party_id", ""))
	)
	return out


func request_join_party(
	party_id: String,
	player_id: String,
	note: String = "",
	now_ts: int = -1
) -> Dictionary:
	var pid: String = _sanitize_id(party_id, "")
	var plid: String = _sanitize_id(player_id, "")
	if not _parties.has(pid):
		return {"ok": false, "error": "party_not_found"}
	if plid.is_empty():
		return {"ok": false, "error": "missing_player_id"}
	var p: Dictionary = _parties[pid]
	if str(p.get("status", "open")) == "closed":
		return {"ok": false, "error": "party_closed"}
	var members: Array = p.get("members", [])
	if plid in members:
		return {"ok": false, "error": "already_member"}
	if members.size() >= int(p.get("max_size", 4)):
		return {"ok": false, "error": "party_full"}
	var pending: Array = p.get("pending_requests", [])
	for existing in pending:
		if str(existing.get("player_id", "")) == plid:
			return {"ok": false, "error": "request_already_pending"}
	if pending.size() >= MAX_PENDING_REQUESTS:
		return {"ok": false, "error": "pending_queue_full"}

	var ts: int = _now(now_ts)
	pending.append({
		"player_id": plid,
		"note": note.strip_edges().substr(0, 120),
		"ts": ts,
	})
	p["pending_requests"] = pending
	p["last_seen_ts"] = ts
	_parties[pid] = p
	return {"ok": true, "party": p.duplicate(true)}


func invite_to_party(
	party_id: String,
	host_id: String,
	target_id: String,
	now_ts: int = -1
) -> Dictionary:
	var pid: String = _sanitize_id(party_id, "")
	var hid: String = _sanitize_id(host_id, "")
	var tid: String = _sanitize_id(target_id, "")
	if not _parties.has(pid):
		return {"ok": false, "error": "party_not_found"}
	if tid.is_empty():
		return {"ok": false, "error": "missing_target_id"}
	var p: Dictionary = _parties[pid]
	if str(p.get("host_id", "")) != hid:
		return {"ok": false, "error": "not_party_host"}
	if str(p.get("status", "open")) == "closed":
		return {"ok": false, "error": "party_closed"}
	var members: Array = p.get("members", [])
	if tid in members:
		return {"ok": false, "error": "already_member"}
	if members.size() >= int(p.get("max_size", 4)):
		return {"ok": false, "error": "party_full"}
	var invited: Array = p.get("invited_ids", [])
	if tid in invited:
		return {"ok": false, "error": "already_invited"}

	var ts: int = _now(now_ts)
	invited.append(tid)
	p["invited_ids"] = invited
	p["last_seen_ts"] = ts
	_parties[pid] = p
	return {"ok": true, "party": p.duplicate(true)}


func accept_party_member(
	party_id: String,
	actor_id: String,
	player_id: String,
	now_ts: int = -1
) -> Dictionary:
	var pid: String = _sanitize_id(party_id, "")
	var aid: String = _sanitize_id(actor_id, "")
	var plid: String = _sanitize_id(player_id, "")
	if not _parties.has(pid):
		return {"ok": false, "error": "party_not_found"}
	var p: Dictionary = _parties[pid]
	if str(p.get("status", "open")) == "closed":
		return {"ok": false, "error": "party_closed"}

	var members: Array = p.get("members", [])
	if plid in members:
		return {"ok": false, "error": "already_member"}
	if members.size() >= int(p.get("max_size", 4)):
		return {"ok": false, "error": "party_full"}

	var invited: Array = p.get("invited_ids", [])
	var pending: Array = p.get("pending_requests", [])
	var is_host: bool = (aid == str(p.get("host_id", "")))
	var is_invited_self: bool = (aid == plid and (plid in invited))
	var has_pending: bool = false
	for req in pending:
		if str(req.get("player_id", "")) == plid:
			has_pending = true
			break

	if not is_invited_self and not (is_host and (has_pending or (plid in invited))):
		return {"ok": false, "error": "unauthorized_accept"}

	var ts: int = _now(now_ts)
	members.append(plid)
	p["members"] = members
	invited.erase(plid)
	p["invited_ids"] = invited

	var new_pending: Array = []
	for req in pending:
		if str(req.get("player_id", "")) != plid:
			new_pending.append(req)
	p["pending_requests"] = new_pending

	var max_size: int = int(p.get("max_size", 4))
	p["open_slots"] = maxi(0, max_size - members.size())
	p["status"] = "full" if members.size() >= max_size else "open"
	p["last_seen_ts"] = ts
	_parties[pid] = p
	return {"ok": true, "party": p.duplicate(true)}


func leave_party(party_id: String, player_id: String, now_ts: int = -1) -> Dictionary:
	var pid: String = _sanitize_id(party_id, "")
	var plid: String = _sanitize_id(player_id, "")
	if not _parties.has(pid):
		return {"ok": false, "error": "party_not_found"}
	var p: Dictionary = _parties[pid]
	var members: Array = p.get("members", [])
	var invited: Array = p.get("invited_ids", [])
	var pending: Array = p.get("pending_requests", [])

	var changed: bool = false
	if plid in members:
		members.erase(plid)
		changed = true
	if plid in invited:
		invited.erase(plid)
		changed = true
	var new_pending: Array = []
	for req in pending:
		if str(req.get("player_id", "")) == plid:
			changed = true
		else:
			new_pending.append(req)

	if not changed:
		return {"ok": false, "error": "not_in_party"}

	var ts: int = _now(now_ts)
	p["members"] = members
	p["invited_ids"] = invited
	p["pending_requests"] = new_pending
	p["last_seen_ts"] = ts

	if members.is_empty():
		p["open_slots"] = int(p.get("max_size", 4))
		p["status"] = "closed"
	else:
		if str(p.get("host_id", "")) == plid:
			p["host_id"] = str(members[0])
		p["open_slots"] = maxi(0, int(p.get("max_size", 4)) - members.size())
		p["status"] = "open"
	_parties[pid] = p
	return {"ok": true, "party": p.duplicate(true)}


func close_party(party_id: String, actor_id: String, now_ts: int = -1) -> Dictionary:
	var pid: String = _sanitize_id(party_id, "")
	var aid: String = _sanitize_id(actor_id, "")
	if not _parties.has(pid):
		return {"ok": false, "error": "party_not_found"}
	var p: Dictionary = _parties[pid]
	if str(p.get("host_id", "")) != aid:
		return {"ok": false, "error": "not_party_host"}
	var ts: int = _now(now_ts)
	p["status"] = "closed"
	p["last_seen_ts"] = ts
	_parties[pid] = p
	return {"ok": true, "party": p.duplicate(true)}


func build_ui_snapshot(
	filters: Dictionary = {},
	input_mode: String = "kbm",
	sort_by: String = "ping",
	focus_index: int = 0,
	active_tab: String = "servers"
) -> Dictionary:
	var mode_norm: String = input_mode.strip_edges().to_lower()
	if not (mode_norm in VALID_INPUT_MODES):
		mode_norm = "kbm"
	var tab_norm: String = active_tab.strip_edges().to_lower()
	if tab_norm != "servers" and tab_norm != "parties":
		tab_norm = "servers"

	var server_rows: Array = query_servers(filters, sort_by)
	var party_rows: Array = query_parties(filters)
	var active_count: int = server_rows.size() if tab_norm == "servers" else party_rows.size()
	var safe_focus: int = clampi(focus_index, 0, maxi(0, active_count - 1)) if active_count > 0 else -1

	var bindings: Dictionary = CONTROLLER_BINDINGS.duplicate(true) if mode_norm == "controller" else KBM_BINDINGS.duplicate(true)
	var active_filter_pills: Array = []
	if bool(filters.get("federated_only", false)):
		active_filter_pills.append("federated")
	if not str(filters.get("node_type", "")).is_empty():
		active_filter_pills.append("node:" + str(filters.get("node_type")))
	if not str(filters.get("mode", "")).is_empty():
		active_filter_pills.append("mode:" + str(filters.get("mode")))
	if not str(filters.get("region", "")).is_empty():
		active_filter_pills.append("region:" + str(filters.get("region")))
	if bool(filters.get("open_slots_only", false)):
		active_filter_pills.append("open-slots")
	if int(filters.get("max_ping_ms", -1)) >= 0:
		active_filter_pills.append("ping<=" + str(int(filters.get("max_ping_ms"))))

	return {
		"screen": "server_browser",
		"input_mode": mode_norm,
		"bindings": bindings,
		"director_enabled": director_enabled,
		"active_tab": tab_norm,
		"sort_by": sort_by,
		"focus_index": safe_focus,
		"filter_pills": active_filter_pills,
		"servers": server_rows,
		"parties": party_rows,
		"counts": {
			"servers_visible": server_rows.size(),
			"servers_total": _servers.size(),
			"parties_visible": party_rows.size(),
			"parties_total": _parties.size(),
		},
		"empty_state": active_count == 0,
	}


func export_listing_event(
	event_type: String,
	payload: Dictionary = {},
	now_ts: int = -1,
	idempotency_key: String = ""
) -> Dictionary:
	var et: String = event_type.strip_edges().to_lower()
	if not (et in VALID_EVENT_TYPES):
		return {"ok": false, "error": "invalid_event_type"}
	var ts: int = _now(now_ts)
	_seq += 1
	var prev_id: String = _last_event_id
	var seed_key: String = idempotency_key if not idempotency_key.is_empty() else "%s:%d" % [et, _seq]
	var evt_id: String = _make_event_id(et, _seq, ts, seed_key)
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


func import_listing_event(event: Dictionary) -> Dictionary:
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
	if not (evt_type in VALID_EVENT_TYPES):
		return {"ok": false, "error": "invalid_event_type"}
	var ts: int = int(envelope.get("ts", event.get("created_at", 0)))
	var seq: int = int(envelope.get("seq", 0))
	var src_node: String = tag_node if not tag_node.is_empty() else _sanitize_id(str(event.get("node_id", "remote")), "remote")
	var data: Dictionary = envelope.get("data", {}) if typeof(envelope.get("data", {})) == TYPE_DICTIONARY else {}

	var candidate: Dictionary = {
		"seq": seq,
		"ts": ts,
		"node_id": src_node,
		"id": dedup_key,
	}

	var entity_key: String = ""
	if evt_type in ["server_upsert", "server_heartbeat", "server_remove"]:
		var sid: String = _sanitize_id(str(data.get("server_id", data.get("id", ""))), "")
		if not sid.is_empty():
			entity_key = "server:" + sid
	elif evt_type in ["party_upsert", "party_join_request", "party_invite", "party_accept", "party_leave", "party_close"]:
		var pid: String = _sanitize_id(str(data.get("party_id", data.get("id", ""))), "")
		if not pid.is_empty():
			entity_key = "party:" + pid

	if not _check_and_record_lww(entity_key, candidate):
		if not dedup_key.is_empty():
			_remember_applied_id(dedup_key)
		return {"ok": true, "ignored_stale_lww": true, "entity_key": entity_key, "id": dedup_key}

	var result: Dictionary = {"ok": false, "error": "unhandled_event"}
	match evt_type:
		"server_upsert":
			result = upsert_server(data, ts)
		"server_heartbeat":
			result = record_heartbeat(
				str(data.get("server_id", "")),
				ts,
				int(data.get("player_count", -1)),
				int(data.get("ping_ms", -2))
			)
		"server_remove":
			result = remove_server(str(data.get("server_id", "")))
		"party_upsert":
			result = upsert_party(data, ts)
		"party_join_request":
			result = request_join_party(
				str(data.get("party_id", "")),
				str(data.get("player_id", "")),
				str(data.get("note", "")),
				ts
			)
		"party_invite":
			result = invite_to_party(
				str(data.get("party_id", "")),
				str(data.get("host_id", "")),
				str(data.get("target_id", "")),
				ts
			)
		"party_accept":
			result = accept_party_member(
				str(data.get("party_id", "")),
				str(data.get("actor_id", "")),
				str(data.get("player_id", "")),
				ts
			)
		"party_leave":
			result = leave_party(
				str(data.get("party_id", "")),
				str(data.get("player_id", "")),
				ts
			)
		"party_close":
			result = close_party(
				str(data.get("party_id", "")),
				str(data.get("actor_id", "")),
				ts
			)
		"prune_stale":
			result = prune_stale(ts, int(data.get("ttl_sec", DEFAULT_STALE_TTL_SEC)))

	if not dedup_key.is_empty():
		_remember_applied_id(dedup_key)
	result["applied_id"] = dedup_key
	result["seq"] = seq
	return result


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
		"servers": _servers.duplicate(true),
		"parties": _parties.duplicate(true),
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

	_applied_ids = []
	_applied_id_set = {}
	var raw_ids = data.get("applied_ids", [])
	if typeof(raw_ids) == TYPE_ARRAY:
		for eid in raw_ids:
			_remember_applied_id(str(eid))

	_entity_versions = {}
	var raw_vers = data.get("entity_versions", {})
	if typeof(raw_vers) == TYPE_DICTIONARY:
		_entity_versions = raw_vers.duplicate(true)

	_servers = {}
	var raw_servers = data.get("servers", {})
	if typeof(raw_servers) == TYPE_DICTIONARY:
		for sid in raw_servers.keys():
			if typeof(raw_servers[sid]) == TYPE_DICTIONARY:
				upsert_server(raw_servers[sid], int(raw_servers[sid].get("last_seen_ts", _last_clock_ts)))

	_parties = {}
	var raw_parties = data.get("parties", {})
	if typeof(raw_parties) == TYPE_DICTIONARY:
		for pid in raw_parties.keys():
			if typeof(raw_parties[pid]) == TYPE_DICTIONARY:
				upsert_party(raw_parties[pid], int(raw_parties[pid].get("last_seen_ts", _last_clock_ts)))

	return {"ok": true, "servers": _servers.size(), "parties": _parties.size()}


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/server_browser.gd")
	if _script == null:
		errors.append("failed to load res://scripts/server_browser.gd")
		return errors

	var browser = _script.new("node-a", "inst-a", "npub1testalpha")
	if browser.director_enabled:
		errors.append("director_enabled must default to false")

	var s1 = browser.upsert_server({
		"server_id": "oakhaven-keep",
		"name": "Oakhaven Keep",
		"node_type": "argutara",
		"region": "na-east",
		"version": "0.23.18",
		"mode": "realm",
		"player_count": 12,
		"player_cap": 24,
		"tags": ["rp", "claims", "trading"],
		"ping_ms": 42,
		"federated": true,
	}, 1000)
	var s2 = browser.upsert_server({
		"server_id": "vaelor-reach",
		"name": "Vaelor Reach",
		"node_type": "vanilla",
		"region": "eu-central",
		"version": "0.23.18",
		"mode": "survival",
		"player_count": 16,
		"player_cap": 16,
		"tags": ["vanilla", "hardcore"],
		"ping_ms": 115,
		"federated": false,
	}, 1005)
	var s3 = browser.upsert_server({
		"server_id": "ashenmire-ward",
		"name": "Ashenmire Ward",
		"node_type": "hybrid",
		"region": "na-east",
		"version": "0.23.18",
		"mode": "chronicle",
		"player_count": 4,
		"player_cap": 12,
		"tags": ["claims", "sanctuary"],
		"ping_ms": 28,
		"federated": true,
	}, 1010)
	if not (bool(s1.get("ok", false)) and bool(s2.get("ok", false)) and bool(s3.get("ok", false))):
		errors.append("server upserts failed")

	var fed_open = browser.query_servers({"federated_only": true, "open_slots_only": true, "max_ping_ms": 60}, "ping")
	if fed_open.size() != 2 or str(fed_open[0].get("server_id", "")) != "ashenmire-ward":
		errors.append("federated/open/ping filter or sort mismatch")

	var q_text = browser.query_servers({"query": "oakhaven"}, "name")
	if q_text.size() != 1 or str(q_text[0].get("server_id", "")) != "oakhaven-keep":
		errors.append("text query mismatch")

	var p_res = browser.upsert_party({
		"party_id": "bramblewatch-delvers",
		"host_id": "player-host",
		"title": "Bramblewatch Delvers",
		"server_id": "oakhaven-keep",
		"mode": "realm",
		"region": "na-east",
		"max_size": 2,
		"tags": ["ruins", "coop"],
	}, 1020)
	if not bool(p_res.get("ok", false)):
		errors.append("party upsert failed")

	var jr = browser.request_join_party("bramblewatch-delvers", "player-two", "Lantern bearer ready", 1025)
	if not bool(jr.get("ok", false)):
		errors.append("party join request failed")

	var acc = browser.accept_party_member("bramblewatch-delvers", "player-host", "player-two", 1030)
	if not bool(acc.get("ok", false)) or str(acc["party"].get("status", "")) != "full":
		errors.append("party accept or full status failed")

	var inv_full = browser.invite_to_party("bramblewatch-delvers", "player-host", "player-three", 1035)
	if bool(inv_full.get("ok", false)) or str(inv_full.get("error", "")) != "party_full":
		errors.append("party max_size cap not enforced")

	var lv = browser.leave_party("bramblewatch-delvers", "player-two", 1040)
	if not bool(lv.get("ok", false)) or str(lv["party"].get("status", "")) != "open":
		errors.append("party leave failed")

	var ui_kbm = browser.build_ui_snapshot({"federated_only": true}, "kbm", "ping", 0, "servers")
	var ui_pad = browser.build_ui_snapshot({"federated_only": true}, "controller", "ping", 0, "servers")
	if str(ui_kbm.get("input_mode", "")) != "kbm" or str(ui_pad.get("input_mode", "")) != "controller":
		errors.append("ui snapshot input mode mismatch")
	if ui_kbm["bindings"].keys().size() != ui_pad["bindings"].keys().size():
		errors.append("kbm and controller binding parity mismatch")

	var evt = browser.export_listing_event("server_upsert", {
		"server_id": "sablecrest",
		"name": "Sablecrest",
		"node_type": "argutara",
		"region": "na-west",
		"mode": "sanctuary",
		"player_count": 3,
		"player_cap": 10,
		"ping_ms": 55,
		"federated": true,
	}, 1050, "idem-sable-1")
	if int(evt.get("kind", 0)) != 30078:
		errors.append("federation event kind must be 30078")

	var peer = _script.new("node-b", "inst-b", "npub1testbeta")
	var imp1 = peer.import_listing_event(evt)
	var imp2 = peer.import_listing_event(evt)
	if not bool(imp1.get("ok", false)) or not bool(imp2.get("deduped", false)):
		errors.append("federation import or dedup failed")

	var stale_evt = browser.export_listing_event("server_upsert", {
		"server_id": "sablecrest",
		"name": "Stale Sablecrest",
		"node_type": "argutara",
		"region": "na-west",
		"mode": "sanctuary",
		"player_count": 1,
		"player_cap": 10,
		"ping_ms": 99,
		"federated": true,
	}, 1040, "idem-sable-stale")
	stale_evt["envelope"]["seq"] = 0
	var imp_stale = peer.import_listing_event(stale_evt)
	if not bool(imp_stale.get("ignored_stale_lww", false)):
		errors.append("LWW stale rejection failed")

	var pruned = browser.prune_stale(1300, 180)
	if int(pruned.get("remaining_servers", -1)) != 0:
		errors.append("prune_stale did not expire old servers")

	var saved = peer.to_dict()
	var restored = _script.new("node-c", "inst-c")
	var r_res = restored.from_dict(saved)
	if not bool(r_res.get("ok", false)) or restored.get_server("sablecrest").is_empty():
		errors.append("to_dict/from_dict round-trip failed")

	return errors
