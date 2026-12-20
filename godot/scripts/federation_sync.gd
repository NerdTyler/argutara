class_name FederationSync
extends RefCounted
## Federation sync wrappers & deterministic conflict resolution (Round 3, Lane 1):
## standalone, main.gd-free module on branch contrib/gemini/federation-sync.
##
## Wraps all three integrated Round 1 domains:
## - claim_protection
## - company_shops
## - market_stalls
##
## Wire conventions matched to NerdTyler/argutus-market (7bb917d) & Argutus-factions (24fd1d2):
## - Outer Nostr envelope: {id, pubkey, kind: 30078, created_at, tags, content, sig}
##   tags: [["d", "argutara-<domain>"], ["t", "argutus-fed"], ["node", node_id]]
## - Inner MarketEvent payload: {seq, instance, ts, type, prev, data}
## - SyncCursor-style bounded dedup set (MAX_APPLIED_IDS := 8192, FIFO eviction).
## - Deterministic LWW conflict resolution: seq > ts > node_id > id.
## - Hard guards: Director never claims land (director_enabled default false);
##   no burned money (tax > 0 without named treasury_recipient rejected);
##   uniform tax rates by government type.
## - Plugin M11 (Tyler, copy plugins exactly): prices/trends travel,
##   balances NEVER public. Balance/treasury/wallet amounts are stripped
##   recursively from public kind:30078 payloads on export AND import.
##   Identifier keys (treasury_recipient, treasury_key, wallet_key...)
##   are names, not amounts, and travel.
## - Unitary law: identity/roster/diplomacy/government/treasury-record
##   (not amounts) are unitary; claims/towns are PER-WORLD. Claims
##   exports are marked local_only_per_world - a per-world record,
##   never the unitary faction record.
##
## Godot 4.8 headless safety:
## - NEVER call FederationSync.new() inside selftest(); use load() + untyped vars.
## - Zero FileAccess / user:// I/O.

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false

const DOMAIN_CLAIMS := "claim_protection"
const DOMAIN_SHOPS := "company_shops"
const DOMAIN_STALLS := "market_stalls"

const VALID_DOMAINS := [DOMAIN_CLAIMS, DOMAIN_SHOPS, DOMAIN_STALLS]
const VALID_NODES := ["argutara", "vanilla", "hybrid"]

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_DIRECTOR := "rejected_director"
const STATUS_REJECTED_BURN := "rejected_burn"

const CLAIMS_SCOPE_LOCAL_ONLY := "local_only_per_world"

# Amount-bearing keys that must never ride a public event. Exact
# names plus any *_balance / *_balances suffix (see
# _is_private_balance_key). Recipient/key identifiers are not here.
const PRIVATE_BALANCE_KEYS := [
	"balance", "balances", "wallet", "wallets", "treasury",
	"treasuries", "treasury_ledger", "treasury_amount",
	"treasury_funds", "wallet_amount", "purse", "purses",
	"funds", "net_worth", "account_amount",
]

const TAX_RATES := {
	"fascist": 10,
	"monarchy": 5,
	"junta": 5,
	"theocracy": 5,
	"feudal": 5,
	"technocracy": 5,
	"republic": 5,
	"collective": 5,
	"oligarchy": 1,
	"anarchist": 0,
	"warband": 0,
	"wilderness": 0,
}

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Bounded FIFO applied-ID cursor (SyncCursor.java parity, max 8192).
var _applied_order: Array = []
var _applied_set: Dictionary = {}

## Per-domain canonical state & winning version metadata.
## domain -> {"seq": int, "ts": int, "node_id": String, "id": String, "prev": String, "payload": Dictionary}
var domains: Dictionary = {}

## Outgoing sequence counter per domain.
var _seq_by_domain: Dictionary = {}


# ---------------------------------------------------------------------------
# Pure helpers
# ---------------------------------------------------------------------------

static func tax_rate_for_government(government: String) -> int:
	var gov := government.strip_edges().to_lower()
	if gov.is_empty() or gov == "wilderness" or gov == "none":
		return 0
	return int(TAX_RATES.get(gov, 0))


static func _is_private_balance_key(key: String) -> bool:
	var k := key.strip_edges().to_lower()
	if PRIVATE_BALANCE_KEYS.has(k):
		return true
	return k.ends_with("_balance") or k.ends_with("_balances")


static func contains_private_balance_key(value: Variant) -> bool:
	if value is Dictionary:
		for k in (value as Dictionary).keys():
			if _is_private_balance_key(str(k)):
				return true
			if contains_private_balance_key((value as Dictionary)[k]):
				return true
	elif value is Array:
		for entry in value:
			if contains_private_balance_key(entry):
				return true
	return false


static func strip_private_balances(value: Variant) -> Variant:
	# Deep copy with every balance/treasury/wallet amount removed,
	# at any nesting depth. Prices, tax rates/amounts, and named
	# recipients are not balances and pass through.
	if value is Dictionary:
		var out := {}
		for k in (value as Dictionary).keys():
			if _is_private_balance_key(str(k)):
				continue
			out[k] = strip_private_balances((value as Dictionary)[k])
		return out
	if value is Array:
		var out_arr: Array = []
		for entry in value:
			out_arr.append(strip_private_balances(entry))
		return out_arr
	return value


static func _deterministic_id(domain: String, seq: int, inst: String, ts_ms: int, prev_id: String, body_json: String) -> String:
	var raw := "%s\n%d\n%s\n%d\n%s\n%s" % [domain, seq, inst, ts_ms, prev_id, body_json]
	return raw.sha256_text()


static func _is_director_actor(actor: String, rec: Dictionary) -> bool:
	if bool(rec.get("owner_is_director", false)) or bool(rec.get("is_director", false)):
		return true
	var key := actor.strip_edges().to_lower()
	return key == "director" or key == "ai_director" or key.begins_with("director:")


static func _compare_version(a: Dictionary, b: Dictionary) -> int:
	# Returns > 0 if `a` wins over `b`, < 0 if `b` wins over `a`, 0 if identical.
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


func applied_count() -> int:
	return _applied_order.size()


func _record_applied(event_id: String) -> void:
	if event_id.is_empty() or _applied_set.has(event_id):
		return
	_applied_set[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest := str(_applied_order.pop_front())
		_applied_set.erase(oldest)


func _next_seq(domain: String) -> int:
	var cur := int(_seq_by_domain.get(domain, 0)) + 1
	_seq_by_domain[domain] = cur
	return cur


# ---------------------------------------------------------------------------
# Export signed-event-shaped envelopes (all 3 Round 1 domains)
# ---------------------------------------------------------------------------

func _export_domain_event(
		domain: String,
		ev_type: String,
		payload: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	var seq := int(opts.get("seq", _next_seq(domain)))
	var ts_ms := int(opts.get("ts", 0))
	var prev_id := str(opts.get("prev", str((domains.get(domain, {}) as Dictionary).get("id", ""))))
	var actor_npub := str(opts.get("actor_npub", node_pubkey))
	var inst := str(opts.get("node_id", node_id))
	var idem := str(opts.get("idempotency_key", "%s:%s:%d:%d" % [inst, domain, seq, ts_ms]))

	var clean_payload: Dictionary = strip_private_balances(payload)
	if domain == DOMAIN_CLAIMS:
		# Claims are per-world, not unitary: mark, don't pretend
		# this is the single cross-server record.
		clean_payload["_federation_scope"] = CLAIMS_SCOPE_LOCAL_ONLY
		clean_payload["unitary"] = false
	var data := {
		"domain": domain,
		"revision": str(seq),
		"idempotency-key": idem,
		"actor-npub": actor_npub,
		"payload": clean_payload,
	}
	if domain == DOMAIN_CLAIMS:
		data["scope"] = CLAIMS_SCOPE_LOCAL_ONLY
	var inner := {
		"seq": seq,
		"instance": inst,
		"ts": ts_ms,
		"type": ev_type,
		"prev": prev_id,
		"data": data,
	}
	var content_json := JSON.stringify(inner)
	var eid := _deterministic_id(domain, seq, inst, ts_ms, prev_id, content_json)
	var created_at := int(ts_ms / 1000) if ts_ms > 0 else 0
	return {
		"id": eid,
		"pubkey": actor_npub,
		"kind": KIND_APP_DATA,
		"created_at": created_at,
		"tags": [
			["d", "argutara-" + domain],
			["t", "argutus-fed"],
			["node", inst],
		],
		"content": content_json,
		"sig": str(opts.get("sig", "")),
	}


func export_claims_event(claims_dict: Dictionary, opts: Dictionary = {}) -> Dictionary:
	return _export_domain_event(DOMAIN_CLAIMS, "CLAIMS_SYNC", claims_dict, opts)


func export_shops_event(shops_dict: Dictionary, opts: Dictionary = {}) -> Dictionary:
	return _export_domain_event(DOMAIN_SHOPS, "SHOPS_SYNC", shops_dict, opts)


func export_stalls_event(stalls_dict: Dictionary, opts: Dictionary = {}) -> Dictionary:
	return _export_domain_event(DOMAIN_STALLS, "STALLS_SYNC", stalls_dict, opts)


# ---------------------------------------------------------------------------
# Safety guards on imported domain payloads
# ---------------------------------------------------------------------------

static func _validate_domain_safety(domain: String, payload: Dictionary) -> String:
	# 1. Director non-claim guard for claim_protection
	if domain == DOMAIN_CLAIMS:
		var claims_v: Variant = payload.get("claims", [])
		if claims_v is Array:
			for cv in claims_v:
				if cv is Dictionary:
					var cd: Dictionary = cv
					var owner := str(cd.get("owner_id", ""))
					if _is_director_actor(owner, cd):
						return STATUS_REJECTED_DIRECTOR

	# 2. No-burn tax guard & uniform tax verification across shops / stalls
	if domain == DOMAIN_SHOPS or domain == DOMAIN_STALLS:
		var txs_v: Variant = payload.get("transactions", [])
		if txs_v is Array:
			for tv in txs_v:
				if tv is Dictionary:
					var td: Dictionary = tv
					var gov := str(td.get("government", ""))
					var expected_rate := tax_rate_for_government(gov)
					var given_rate := int(td.get("tax_rate", expected_rate))
					if given_rate != expected_rate:
						return STATUS_INVALID
					var tax_amt := int(td.get("tax", 0))
					var recip := str(td.get("treasury_recipient", "")).strip_edges()
					if tax_amt > 0 and recip.is_empty():
						return STATUS_REJECTED_BURN
	return ""


# ---------------------------------------------------------------------------
# Import & deterministic LWW conflict resolution
# ---------------------------------------------------------------------------

func import_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != KIND_APP_DATA:
		return {"ok": false, "status": STATUS_INVALID, "reason": "wrong_kind"}
	var eid := str(event.get("id", "")).strip_edges()
	if eid.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_id"}
	if has_applied(eid):
		return {"ok": false, "status": STATUS_DUPLICATE, "event_id": eid}

	var content_v: Variant = event.get("content", "")
	if not (content_v is String):
		return {"ok": false, "status": STATUS_INVALID, "reason": "content_not_string"}
	var parsed: Variant = JSON.parse_string(str(content_v))
	if not (parsed is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_content_json"}
	var inner: Dictionary = parsed
	var data_v: Variant = inner.get("data", {})
	if not (data_v is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_data"}
	var data: Dictionary = data_v

	var domain := str(data.get("domain", "")).strip_edges()
	if not VALID_DOMAINS.has(domain):
		return {"ok": false, "status": STATUS_INVALID, "reason": "unknown_domain"}
	var payload_v: Variant = data.get("payload", {})
	if not (payload_v is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_payload"}
	var raw_payload: Dictionary = payload_v
	var had_private_balances := contains_private_balance_key(raw_payload)
	var payload: Dictionary = strip_private_balances(raw_payload)
	if domain == DOMAIN_CLAIMS:
		payload["_federation_scope"] = CLAIMS_SCOPE_LOCAL_ONLY
		payload["unitary"] = false

	# Safety checks BEFORE touching cursor or canonical state
	var guard := _validate_domain_safety(domain, payload)
	if not guard.is_empty():
		return {"ok": false, "status": guard, "domain": domain, "event_id": eid}

	var candidate := {
		"seq": int(inner.get("seq", 0)),
		"ts": int(inner.get("ts", 0)),
		"node_id": str(inner.get("instance", "")),
		"id": eid,
		"prev": str(inner.get("prev", "")),
		"payload": payload.duplicate(true),
	}

	var cur: Dictionary = domains.get(domain, {})
	if not cur.is_empty():
		var cmp := _compare_version(candidate, cur)
		if cmp <= 0:
			_record_applied(eid)
			return {"ok": false, "status": STATUS_STALE, "domain": domain, "event_id": eid}

	domains[domain] = candidate
	_record_applied(eid)
	var cur_seq := int(_seq_by_domain.get(domain, 0))
	if int(candidate["seq"]) > cur_seq:
		_seq_by_domain[domain] = int(candidate["seq"])
	return {
		"ok": true, "status": STATUS_APPLIED, "domain": domain,
		"event_id": eid,
		"stripped_private_balances": had_private_balances,
		"scope": CLAIMS_SCOPE_LOCAL_ONLY if domain == DOMAIN_CLAIMS else "unitary",
	}


func merge_batch(events: Array) -> Dictionary:
	var counts := {
		STATUS_APPLIED: 0,
		STATUS_DUPLICATE: 0,
		STATUS_STALE: 0,
		STATUS_INVALID: 0,
		STATUS_REJECTED_DIRECTOR: 0,
		STATUS_REJECTED_BURN: 0,
	}
	for ev in events:
		if not (ev is Dictionary):
			counts[STATUS_INVALID] = int(counts[STATUS_INVALID]) + 1
			continue
		var res := import_event(ev)
		var st := str(res.get("status", STATUS_INVALID))
		counts[st] = int(counts.get(st, 0)) + 1
	return counts


func get_domain_payload(domain: String) -> Dictionary:
	if not domains.has(domain):
		return {}
	return ((domains[domain] as Dictionary)["payload"] as Dictionary).duplicate(true)


# ---------------------------------------------------------------------------
# Hermetic JSON-safe serialization (zero FileAccess / user:// I/O)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"applied_order": _applied_order.duplicate(),
		"domains": domains.duplicate(true),
		"seq_by_domain": _seq_by_domain.duplicate(true),
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	_applied_order.clear()
	_applied_set.clear()
	var ord_v: Variant = data.get("applied_order", [])
	if ord_v is Array:
		for eid in ord_v:
			_record_applied(str(eid))
	if data.get("domains", {}) is Dictionary:
		domains = strip_private_balances((data["domains"] as Dictionary).duplicate(true))
	if data.get("seq_by_domain", {}) is Dictionary:
		_seq_by_domain = (data["seq_by_domain"] as Dictionary).duplicate(true)
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------------------
# Selftest — uses load() + untyped vars (NO ClassName.new() trap in 4.8!)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures = []
	var _script = load("res://scripts/federation_sync.gd")
	var fs = _script.new()
	fs.node_id = "argutara"
	fs.node_pubkey = "npub1argutara000000000000000000000000000000000000000000000000"

	_expect(failures, not fs.director_enabled, "director_enabled must default false")

	# 1. Export/import round-trip for all 3 Round 1 domains
	var ev_claims = fs.export_claims_event({"claims": [{"id": "c1", "owner_id": "alice", "radius": 12}]}, {"seq": 1, "ts": 1000})
	var ev_shops = fs.export_shops_event({"shops": [{"id": "s1"}], "transactions": [{"government": "monarchy", "tax_rate": 5, "tax": 5, "treasury_recipient": "faction:Argutus"}]}, {"seq": 1, "ts": 1000})
	var ev_stalls = fs.export_stalls_event({"stalls": [{"id": "m1"}], "transactions": [{"government": "fascist", "tax_rate": 10, "tax": 10, "treasury_recipient": "faction:Iron"}]}, {"seq": 1, "ts": 1000})

	var fs_peer = _script.new()
	fs_peer.node_id = "hybrid"
	_expect(failures, str(fs_peer.import_event(ev_claims)["status"]) == STATUS_APPLIED, "claims import failed")
	_expect(failures, str(fs_peer.import_event(ev_shops)["status"]) == STATUS_APPLIED, "shops import failed")
	_expect(failures, str(fs_peer.import_event(ev_stalls)["status"]) == STATUS_APPLIED, "stalls import failed")
	_expect(failures, fs_peer.get_domain_payload(DOMAIN_CLAIMS)["claims"].size() == 1, "claims payload mismatch")

	# 2. Duplicate idempotency drop
	_expect(failures, str(fs_peer.import_event(ev_claims)["status"]) == STATUS_DUPLICATE, "duplicate event must be dropped")

	# 3. Stale rejection
	var old_claims = fs.export_claims_event({"claims": []}, {"seq": 0, "ts": 500})
	_expect(failures, str(fs_peer.import_event(old_claims)["status"]) == STATUS_STALE, "stale seq must be rejected")

	# 4. Deterministic tie-break across argutara / vanilla / hybrid (seq equal, ts equal -> higher node_id wins)
	var tie_a = fs.export_claims_event({"claims": [{"id": "from_argutara"}]}, {"seq": 5, "ts": 2000, "node_id": "argutara"})
	var tie_v = fs.export_claims_event({"claims": [{"id": "from_vanilla"}]}, {"seq": 5, "ts": 2000, "node_id": "vanilla"})
	var fs_ab = _script.new()
	var fs_ba = _script.new()
	fs_ab.merge_batch([tie_a, tie_v])
	fs_ba.merge_batch([tie_v, tie_a])
	_expect(failures, str(fs_ab.get_domain_payload(DOMAIN_CLAIMS)["claims"][0]["id"]) == "from_vanilla", "tie-break should prefer higher node_id 'vanilla'")
	_expect(failures, JSON.stringify(fs_ab.get_domain_payload(DOMAIN_CLAIMS)) == JSON.stringify(fs_ba.get_domain_payload(DOMAIN_CLAIMS)), "merge must be commutative")

	# 5. Director non-claim guard
	var bad_dir = fs.export_claims_event({"claims": [{"id": "d1", "owner_id": "director", "owner_is_director": true}]}, {"seq": 9, "ts": 3000})
	_expect(failures, str(fs_peer.import_event(bad_dir)["status"]) == STATUS_REJECTED_DIRECTOR, "director claim must be rejected")

	# 6. No-burn tax guard & uniform tax mismatch
	var bad_burn = fs.export_shops_event({"transactions": [{"government": "monarchy", "tax_rate": 5, "tax": 5, "treasury_recipient": ""}]}, {"seq": 9, "ts": 3000})
	_expect(failures, str(fs_peer.import_event(bad_burn)["status"]) == STATUS_REJECTED_BURN, "missing treasury_recipient must be rejected")
	var bad_rate = fs.export_stalls_event({"transactions": [{"government": "oligarchy", "tax_rate": 10, "tax": 10, "treasury_recipient": "faction:X"}]}, {"seq": 9, "ts": 3000})
	_expect(failures, str(fs_peer.import_event(bad_rate)["status"]) == STATUS_INVALID, "wrong tax rate for oligarchy must be rejected")

	# 7. SyncCursor 8192 FIFO eviction boundary
	var fs_cap = _script.new()
	var i = 0
	while i < MAX_APPLIED_IDS + 5:
		fs_cap._record_applied("ev:%d" % i)
		i += 1
	_expect(failures, fs_cap.applied_count() == MAX_APPLIED_IDS, "cursor size must cap at 8192")
	_expect(failures, not fs_cap.has_applied("ev:0"), "oldest evicted id should be removed")
	_expect(failures, fs_cap.has_applied("ev:%d" % (MAX_APPLIED_IDS + 4)), "newest id should remain")

	# 8. Hermetic JSON round-trip
	var saved = fs_peer.to_dict()
	var parsed = JSON.parse_string(JSON.stringify(saved))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")
	if parsed is Dictionary:
		var fs2 = _script.new()
		_expect(failures, bool(fs2.from_dict(parsed)["ok"]), "from_dict failed")
		_expect(failures, fs2.applied_count() == fs_peer.applied_count(), "applied_count preserved")

	# 9. M11: balances never public - stripped on export at any
	# depth; prices and named recipients still travel.
	var ev_rich = fs.export_shops_event({
		"shops": [{"id": "s9", "treasury": 987654, "wallet_balance": 987654,
			"treasury_key": "faction:Argutus",
			"listings": [{"item_id": "gem", "price": 42, "player_balance": 987654}]}],
		"balances": {"alice": 987654},
		"treasury_ledger": {"faction:Argutus": 987654},
		"transactions": [{"government": "monarchy", "tax_rate": 5, "tax": 5,
			"treasury_recipient": "faction:Argutus"}],
	}, {"seq": 20, "ts": 4000})
	var rich_content := str(ev_rich["content"])
	_expect(failures, not rich_content.contains("987654"), "export leaked a balance amount")
	for leak_key in ["wallet_balance", "player_balance", "treasury_ledger", "\"balances\"", "\"treasury\":"]:
		_expect(failures, not rich_content.contains(leak_key), "export leaked key " + leak_key)
	_expect(failures, rich_content.contains("treasury_recipient"), "named treasury recipient must travel")
	_expect(failures, rich_content.contains("\"price\":42") or rich_content.contains("\"price\": 42"), "prices must travel")
	var fs_rich = _script.new()
	var rich_res = fs_rich.import_event(ev_rich)
	_expect(failures, str(rich_res["status"]) == STATUS_APPLIED, "stripped export must import")
	_expect(failures, not contains_private_balance_key(fs_rich.get_domain_payload(DOMAIN_SHOPS)), "stored payload carries a balance key")

	# 10. Balances stripped on import too (peer that did not strip).
	var dirty_inner = JSON.parse_string(str(ev_rich["content"]))
	dirty_inner["seq"] = 21
	dirty_inner["data"]["payload"]["wallet"] = 555111
	dirty_inner["data"]["payload"]["shops"][0]["faction_balance"] = 555111
	var dirty_ev = ev_rich.duplicate(true)
	dirty_ev["id"] = "dirty-event-id-1"
	dirty_ev["content"] = JSON.stringify(dirty_inner)
	var dirty_res = fs_rich.import_event(dirty_ev)
	_expect(failures, str(dirty_res["status"]) == STATUS_APPLIED, "dirty import must apply after stripping")
	_expect(failures, bool(dirty_res.get("stripped_private_balances", false)), "import must report stripped balances")
	_expect(failures, not contains_private_balance_key(fs_rich.get_domain_payload(DOMAIN_SHOPS)), "import stored a balance key")
	_expect(failures, not JSON.stringify(fs_rich.get_domain_payload(DOMAIN_SHOPS)).contains("555111"), "import stored a balance amount")

	# 11. Claims are per-world: marked local-only on export/import,
	# never unitary; shops/stalls are not so marked.
	var claims_payload = fs_peer.get_domain_payload(DOMAIN_CLAIMS)
	_expect(failures, str(claims_payload.get("_federation_scope", "")) == CLAIMS_SCOPE_LOCAL_ONLY, "claims payload must be marked local-only per-world")
	_expect(failures, not bool(claims_payload.get("unitary", true)), "claims must not claim unitary")
	var ev_claims2 = fs.export_claims_event({"claims": [{"id": "c2", "owner_id": "alice"}]}, {"seq": 30, "ts": 5000})
	_expect(failures, str(ev_claims2["content"]).contains(CLAIMS_SCOPE_LOCAL_ONLY), "claims export must carry local-only marker")
	var fs_claims = _script.new()
	var claims_res = fs_claims.import_event(ev_claims2)
	_expect(failures, str(claims_res.get("scope", "")) == CLAIMS_SCOPE_LOCAL_ONLY, "claims import must report local-only scope")
	_expect(failures, not str(ev_shops["content"]).contains(CLAIMS_SCOPE_LOCAL_ONLY), "shops export must not be marked local-only")

	# 12. Unknown government tax is 0 (PLUGIN_SCOPE cross-cutting).
	_expect(failures, tax_rate_for_government("martian_empire") == 0, "unknown government tax must be 0")
	_expect(failures, tax_rate_for_government("fascist") == 10, "fascist tax must be 10")
	_expect(failures, tax_rate_for_government("oligarchy") == 1, "oligarchy tax must be 1")

	return failures
