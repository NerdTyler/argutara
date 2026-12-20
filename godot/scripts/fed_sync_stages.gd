# MIT License — Argutara clean-room contribution (Lane 6: fed-sync-stages)
# Staged federation sync contract covering:
#   Stage 1: Roster (unitary faction membership across argutara/vanilla/hybrid)
#   Stage 2: Claims (chunk ownership, home chunk protection, enclaves, upkeep, LWW disputes)
#   Stage 3: Diplomacy (canonical sorted pair relations, war/peace/treaty transitions)
#
# Alignment note: NerdTyler/Argutus-factions @ 24fd1d2 & docs/FEDERATION.md were NOT
# readable from the offline authoring sandbox. Every unverified or open-ruling area is
# explicitly flagged in DIVERGENCE_FLAGS rather than guessed.
#
# Godot 4.8 class_name trap fix:
#   External callers MUST alias preload with *Mod suffix:
#     const FedSyncStagesMod = preload("res://scripts/fed_sync_stages.gd")
#   Inside selftest(), use load() + untyped vars (never FedSyncStages.new()).

class_name FedSyncStages
extends RefCounted

# ---------------------------------------------------------------------------
# Constants & Federation Contract
# ---------------------------------------------------------------------------
const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_DOMAIN := "argutara-fed-sync-stages"
const FED_TOPIC := "argutus-fed"
const MAX_APPLIED_IDS := 8192

const DIRECTOR_DEFAULT_ENABLED := false
const HAS_BOSS := false
const BURN_BPS := 0
const BURN_ON_CLAIM := false

# Stage ordering constants
const STAGE_ROSTER := 1
const STAGE_CLAIMS := 2
const STAGE_DIPLOMACY := 3

const STAGE_NAMES := {
	STAGE_ROSTER: "roster",
	STAGE_CLAIMS: "claims",
	STAGE_DIPLOMACY: "diplomacy",
}

# Stage 1: Roster constants
const VALID_MODES := ["argutara", "vanilla", "hybrid"]
const VALID_RANKS := ["recruit", "member", "officer", "leader"]
const RANK_ORDER := {
	"recruit": 0,
	"member": 1,
	"officer": 2,
	"leader": 3,
}

# Stage 2: Claims constants
const VALID_UPKEEP_STATES := ["current", "grace", "delinquent", "forfeitable"]

# Stage 3: Diplomacy constants
const VALID_RELATIONS := ["neutral", "truce", "ally", "vassal", "war"]
const AUTO_PEACE_POLICY := "pending_tyler_ruling"
const AUTO_PEACE_DEFAULT_ENABLED := false

# Allowed transitions (open ruling note: war -> truce/neutral auto-peace NOT enabled by default)
const DIPLOMACY_TRANSITIONS := {
	"neutral": ["truce", "ally", "vassal", "war"],
	"truce": ["neutral", "ally", "war"],
	"ally": ["neutral", "truce", "vassal", "war"],
	"vassal": ["neutral", "truce", "ally", "war"],
	"war": ["truce", "neutral"],
}

# Explicit divergence & readability flags (never silently guess)
const DIVERGENCE_FLAGS := [
	{
		"id": "diplomacy_auto_peace",
		"stage": "diplomacy",
		"status": "open_tyler_ruling",
		"detail": "Auto-peace timers/transitions after inactivity are flagged pending Tyler ruling; AUTO_PEACE_DEFAULT_ENABLED is false.",
	},
	{
		"id": "argutus_factions_24fd1d2_unreadable",
		"stage": "all",
		"status": "external_verification_required",
		"detail": "NerdTyler/Argutus-factions @ 24fd1d2 and docs/FEDERATION.md were unreachable from the offline sandbox; field names follow the Argutara kind-30078 envelope contract and must be diff-checked by Gord before merge.",
	},
	{
		"id": "relay_schnorr_sig_external",
		"stage": "all",
		"status": "relay_layer_responsibility",
		"detail": "Nostr Schnorr sig verification is handled in Gord's relay layer; this module validates envelope shape, idempotency-key dedup, and LWW ordering.",
	},
	{
		"id": "enclave_policy_configurable",
		"stage": "claims",
		"status": "needs_parity_check",
		"detail": "allow_enclaves defaults to true with explicit enclave tagging; confirm exact default against Argutus-factions 24fd1d2.",
	},
	{
		"id": "upkeep_burn_disabled",
		"stage": "claims",
		"status": "argutara_rule_enforced",
		"detail": "BURN_BPS := 0 and BURN_ON_CLAIM := false; upkeep delinquency flags forfeitable status without burning coins.",
	},
]

# ---------------------------------------------------------------------------
# Instance State (Federation Sync-Serializable)
# ---------------------------------------------------------------------------
var node_id: String = "local-node"
var instance_id: String = "argutara-default"
## Fail-closed author allowlist: empty = reject all federation events.
## Wiring layer pins node author keys here; no home-IP dialing in module.
var author_allowlist: Array = []
var default_actor_id: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED
var auto_peace_enabled: bool = AUTO_PEACE_DEFAULT_ENABLED
var allow_enclaves_default: bool = true
var burned_coins: int = 0

var last_seq: int = 0
var last_event_id: String = ""
var applied_ids: Array = []
var applied_id_set: Dictionary = {}
var lww_cursor: Dictionary = {} # key -> {seq, ts, node_id, id}

# Stage 1: factions[faction_id] = {id, name, mode, home_chunk, allow_enclaves, upkeep_status, members: {npub: {npub, rank, role, mode, joined_ts}}}
var factions: Dictionary = {}
# Reverse index: member_to_faction[npub] = faction_id (enforces single-faction guard)
var member_to_faction: Dictionary = {}

# Stage 2: claims[chunk_key] = {chunk_key, faction_id, is_home, is_enclave, upkeep_status, claimed_meta}
var claims: Dictionary = {}

# Stage 3: diplomacy[pair_key] = {pair_key, faction_a, faction_b, relation, treaty_id, updated_meta}
var diplomacy: Dictionary = {}

# ---------------------------------------------------------------------------
# Shared Helpers (LWW, Canonical Keys, Dedup Cursor)
# ---------------------------------------------------------------------------
static func compare_lww(a: Dictionary, b: Dictionary) -> int:
	# Strict LWW order: seq > ts > node_id > id
	var seq_a := int(a.get("seq", 0))
	var seq_b := int(b.get("seq", 0))
	if seq_a != seq_b:
		return 1 if seq_a > seq_b else -1
	var ts_a := int(a.get("ts", 0))
	var ts_b := int(b.get("ts", 0))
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

static func canonical_pair_key(a: String, b: String) -> String:
	if a <= b:
		return "%s|%s" % [a, b]
	return "%s|%s" % [b, a]

static func canonical_chunk_key(cx: int, cz: int) -> String:
	return "%d,%d" % [cx, cz]

static func parse_chunk_key(key: String) -> Vector2i:
	var parts := key.split(",")
	if parts.size() != 2:
		return Vector2i(0, 0)
	return Vector2i(int(parts[0]), int(parts[1]))

static func stage_for_event_type(ev_type: String) -> int:
	if ev_type in ["faction_create", "member_join", "member_leave", "member_promote", "faction_mode"]:
		return STAGE_ROSTER
	if ev_type in ["claim_add", "claim_release", "claim_set_home", "claim_upkeep"]:
		return STAGE_CLAIMS
	if ev_type in ["diplomacy_set", "diplomacy_war", "diplomacy_peace", "diplomacy_treaty"]:
		return STAGE_DIPLOMACY
	return 0

static func get_divergence_flags() -> Array:
	return DIVERGENCE_FLAGS.duplicate(true)

func _record_applied_id(idem_key: String) -> void:
	if idem_key == "" or applied_id_set.has(idem_key):
		return
	applied_ids.append(idem_key)
	applied_id_set[idem_key] = true
	while applied_ids.size() > MAX_APPLIED_IDS:
		var evicted := str(applied_ids.pop_front())
		applied_id_set.erase(evicted)

func _is_lww_fresh(lww_key: String, ev_meta: Dictionary) -> bool:
	if not lww_cursor.has(lww_key):
		return true
	return compare_lww(ev_meta, lww_cursor[lww_key]) > 0

func _is_adjacent_to_faction(faction_id: String, chunk_key: String) -> bool:
	var c := parse_chunk_key(chunk_key)
	var neighbors := [
		canonical_chunk_key(c.x + 1, c.y),
		canonical_chunk_key(c.x - 1, c.y),
		canonical_chunk_key(c.x, c.y + 1),
		canonical_chunk_key(c.x, c.y - 1),
	]
	for nk in neighbors:
		if claims.has(nk) and str(claims[nk].get("faction_id", "")) == faction_id:
			return true
	return false

func _faction_claim_keys(faction_id: String) -> Array:
	var keys: Array = []
	for ck in claims.keys():
		if str(claims[ck].get("faction_id", "")) == faction_id:
			keys.append(str(ck))
	keys.sort()
	return keys

# ---------------------------------------------------------------------------
# Stage 1: Roster Application
# ---------------------------------------------------------------------------
func _apply_roster_event(ev_type: String, data: Dictionary, ev_meta: Dictionary) -> Dictionary:
	var fid := str(data.get("faction_id", ""))
	if fid == "":
		return {"applied": false, "reason": "missing_faction_id"}

	if ev_type == "faction_create":
		var mode := str(data.get("mode", "argutara"))
		if not (mode in VALID_MODES):
			return {"applied": false, "reason": "invalid_mode"}
		var lww_key := "roster:faction:%s" % fid
		if not _is_lww_fresh(lww_key, ev_meta):
			return {"applied": false, "reason": "lww_stale"}
		if not factions.has(fid):
			factions[fid] = {
				"id": fid,
				"name": str(data.get("name", fid)),
				"mode": mode,
				"home_chunk": str(data.get("home_chunk", "")),
				"allow_enclaves": bool(data.get("allow_enclaves", allow_enclaves_default)),
				"upkeep_status": "current",
				"members": {},
			}
		else:
			factions[fid]["name"] = str(data.get("name", factions[fid]["name"]))
			factions[fid]["mode"] = mode
			factions[fid]["allow_enclaves"] = bool(data.get("allow_enclaves", factions[fid]["allow_enclaves"]))
		lww_cursor[lww_key] = ev_meta
		return {"applied": true, "reason": "ok", "stage": "roster", "type": ev_type}

	if ev_type == "faction_mode":
		if not factions.has(fid):
			return {"applied": false, "reason": "unknown_faction"}
		var mode_u := str(data.get("mode", ""))
		if not (mode_u in VALID_MODES):
			return {"applied": false, "reason": "invalid_mode"}
		var lww_key_m := "roster:faction_mode:%s" % fid
		if not _is_lww_fresh(lww_key_m, ev_meta):
			return {"applied": false, "reason": "lww_stale"}
		factions[fid]["mode"] = mode_u
		lww_cursor[lww_key_m] = ev_meta
		return {"applied": true, "reason": "ok", "stage": "roster", "type": ev_type}

	var npub := str(data.get("npub", ""))
	if npub == "":
		return {"applied": false, "reason": "missing_npub"}

	if ev_type == "member_join":
		if not factions.has(fid):
			return {"applied": false, "reason": "unknown_faction"}
		# Unitary single-faction membership guard
		if member_to_faction.has(npub) and str(member_to_faction[npub]) != fid:
			return {"applied": false, "reason": "single_faction_guard_conflict"}
		var rank := str(data.get("rank", "recruit"))
		if not (rank in VALID_RANKS):
			return {"applied": false, "reason": "invalid_rank"}
		var m_mode := str(data.get("mode", factions[fid]["mode"]))
		if not (m_mode in VALID_MODES):
			return {"applied": false, "reason": "invalid_mode"}
		var lww_key_j := "roster:member:%s" % npub
		if not _is_lww_fresh(lww_key_j, ev_meta):
			return {"applied": false, "reason": "lww_stale"}
		factions[fid]["members"][npub] = {
			"npub": npub,
			"rank": rank,
			"role": str(data.get("role", "warden")),
			"mode": m_mode,
			"joined_ts": int(ev_meta.get("ts", 0)),
		}
		member_to_faction[npub] = fid
		lww_cursor[lww_key_j] = ev_meta
		return {"applied": true, "reason": "ok", "stage": "roster", "type": ev_type}

	if ev_type == "member_leave":
		if not factions.has(fid):
			return {"applied": false, "reason": "unknown_faction"}
		var lww_key_l := "roster:member:%s" % npub
		if not _is_lww_fresh(lww_key_l, ev_meta):
			return {"applied": false, "reason": "lww_stale"}
		factions[fid]["members"].erase(npub)
		if member_to_faction.has(npub) and str(member_to_faction[npub]) == fid:
			member_to_faction.erase(npub)
		lww_cursor[lww_key_l] = ev_meta
		return {"applied": true, "reason": "ok", "stage": "roster", "type": ev_type}

	if ev_type == "member_promote":
		if not factions.has(fid):
			return {"applied": false, "reason": "unknown_faction"}
		var members: Dictionary = factions[fid]["members"]
		if not members.has(npub):
			return {"applied": false, "reason": "member_not_found"}
		var new_rank := str(data.get("rank", ""))
		if not (new_rank in VALID_RANKS):
			return {"applied": false, "reason": "invalid_rank"}
		var lww_key_p := "roster:member:%s" % npub
		if not _is_lww_fresh(lww_key_p, ev_meta):
			return {"applied": false, "reason": "lww_stale"}
		members[npub]["rank"] = new_rank
		if data.has("role"):
			members[npub]["role"] = str(data["role"])
		lww_cursor[lww_key_p] = ev_meta
		return {"applied": true, "reason": "ok", "stage": "roster", "type": ev_type}

	return {"applied": false, "reason": "unknown_roster_event"}

# ---------------------------------------------------------------------------
# Stage 2: Claims Application
# ---------------------------------------------------------------------------
func _apply_claims_event(ev_type: String, data: Dictionary, ev_meta: Dictionary) -> Dictionary:
	var fid := str(data.get("faction_id", ""))
	if fid == "" or not factions.has(fid):
		return {"applied": false, "reason": "unknown_faction"}

	if ev_type == "claim_upkeep":
		var status := str(data.get("upkeep_status", "current"))
		if not (status in VALID_UPKEEP_STATES):
			return {"applied": false, "reason": "invalid_upkeep_status"}
		var lww_key_u := "claims:upkeep:%s" % fid
		if not _is_lww_fresh(lww_key_u, ev_meta):
			return {"applied": false, "reason": "lww_stale"}
		factions[fid]["upkeep_status"] = status
		for ck in _faction_claim_keys(fid):
			claims[ck]["upkeep_status"] = status
		lww_cursor[lww_key_u] = ev_meta
		# Strictly zero burned coins
		burned_coins = 0
		return {"applied": true, "reason": "ok", "stage": "claims", "type": ev_type, "burned_coins": 0}

	var chunk_key := str(data.get("chunk_key", ""))
	if chunk_key == "" and data.has("cx") and data.has("cz"):
		chunk_key = canonical_chunk_key(int(data["cx"]), int(data["cz"]))
	if chunk_key == "":
		return {"applied": false, "reason": "missing_chunk_key"}

	if ev_type == "claim_add":
		var lww_key_c := "claims:chunk:%s" % chunk_key
		var existing_claim: Dictionary = claims.get(chunk_key, {})
		var is_overclaim := (not existing_claim.is_empty() and str(existing_claim.get("faction_id", "")) != fid)

		if is_overclaim:
			# Home chunk protection: home chunks cannot be overclaimed directly
			if bool(existing_claim.get("is_home", false)):
				return {"applied": false, "reason": "home_chunk_protected"}
			# Resolve overclaim dispute strictly via LWW seq > ts > node_id > id
			var prev_meta: Dictionary = existing_claim.get("claimed_meta", {})
			if compare_lww(ev_meta, prev_meta) <= 0:
				return {"applied": false, "reason": "overclaim_lost_lww"}
		elif not _is_lww_fresh(lww_key_c, ev_meta):
			return {"applied": false, "reason": "lww_stale"}

		var owned := _faction_claim_keys(fid)
		var is_home := bool(data.get("is_home", false))
		if is_home and str(factions[fid].get("home_chunk", "")) == "":
			factions[fid]["home_chunk"] = chunk_key
		var is_enclave := false
		if owned.size() > 0 and not owned.has(chunk_key):
			is_enclave = not _is_adjacent_to_faction(fid, chunk_key)
			if is_enclave and not bool(factions[fid].get("allow_enclaves", allow_enclaves_default)):
				return {"applied": false, "reason": "enclave_not_allowed"}

		claims[chunk_key] = {
			"chunk_key": chunk_key,
			"faction_id": fid,
			"is_home": is_home or str(factions[fid].get("home_chunk", "")) == chunk_key,
			"is_enclave": is_enclave,
			"upkeep_status": str(factions[fid].get("upkeep_status", "current")),
			"claimed_meta": ev_meta.duplicate(true),
		}
		lww_cursor[lww_key_c] = ev_meta
		return {
			"applied": true,
			"reason": "overclaim_won_lww" if is_overclaim else "ok",
			"stage": "claims",
			"type": ev_type,
			"is_enclave": is_enclave,
			"burned_coins": 0,
		}

	if ev_type == "claim_set_home":
		if not claims.has(chunk_key) or str(claims[chunk_key]["faction_id"]) != fid:
			return {"applied": false, "reason": "home_chunk_not_owned"}
		var lww_key_h := "claims:home:%s" % fid
		if not _is_lww_fresh(lww_key_h, ev_meta):
			return {"applied": false, "reason": "lww_stale"}
		var old_home := str(factions[fid].get("home_chunk", ""))
		if old_home != "" and claims.has(old_home):
			claims[old_home]["is_home"] = false
		factions[fid]["home_chunk"] = chunk_key
		claims[chunk_key]["is_home"] = true
		lww_cursor[lww_key_h] = ev_meta
		return {"applied": true, "reason": "ok", "stage": "claims", "type": ev_type}

	if ev_type == "claim_release":
		if not claims.has(chunk_key) or str(claims[chunk_key]["faction_id"]) != fid:
			return {"applied": false, "reason": "claim_not_owned"}
		if bool(claims[chunk_key].get("is_home", false)) and _faction_claim_keys(fid).size() > 1:
			return {"applied": false, "reason": "home_chunk_protected"}
		var lww_key_r := "claims:chunk:%s" % chunk_key
		if not _is_lww_fresh(lww_key_r, ev_meta):
			return {"applied": false, "reason": "lww_stale"}
		if bool(claims[chunk_key].get("is_home", false)):
			factions[fid]["home_chunk"] = ""
		claims.erase(chunk_key)
		lww_cursor[lww_key_r] = ev_meta
		return {"applied": true, "reason": "ok", "stage": "claims", "type": ev_type}

	return {"applied": false, "reason": "unknown_claims_event"}

# ---------------------------------------------------------------------------
# Stage 3: Diplomacy Application
# ---------------------------------------------------------------------------
func _apply_diplomacy_event(ev_type: String, data: Dictionary, ev_meta: Dictionary) -> Dictionary:
	var fa := str(data.get("faction_a", ""))
	var fb := str(data.get("faction_b", ""))
	if fa == "" or fb == "" or fa == fb:
		return {"applied": false, "reason": "invalid_faction_pair"}
	if not factions.has(fa) or not factions.has(fb):
		return {"applied": false, "reason": "unknown_faction"}

	var pair_key := canonical_pair_key(fa, fb)
	var sorted_a := fa if fa <= fb else fb
	var sorted_b := fb if fa <= fb else fa
	var lww_key := "diplomacy:%s" % pair_key
	if not _is_lww_fresh(lww_key, ev_meta):
		return {"applied": false, "reason": "lww_stale"}

	var target_rel := ""
	if ev_type == "diplomacy_war":
		target_rel = "war"
	elif ev_type == "diplomacy_peace":
		target_rel = str(data.get("relation", "truce"))
		if not (target_rel in ["truce", "neutral"]):
			return {"applied": false, "reason": "invalid_peace_relation"}
	elif ev_type == "diplomacy_treaty":
		target_rel = str(data.get("relation", "ally"))
	elif ev_type == "diplomacy_set":
		target_rel = str(data.get("relation", "neutral"))
	else:
		return {"applied": false, "reason": "unknown_diplomacy_event"}

	if not (target_rel in VALID_RELATIONS):
		return {"applied": false, "reason": "invalid_relation"}

	var cur_rel := "neutral"
	if diplomacy.has(pair_key):
		cur_rel = str(diplomacy[pair_key].get("relation", "neutral"))

	# Validate transition graph when changing state
	if target_rel != cur_rel:
		var allowed: Array = DIPLOMACY_TRANSITIONS.get(cur_rel, [])
		if not (target_rel in allowed):
			return {"applied": false, "reason": "invalid_transition"}

	diplomacy[pair_key] = {
		"pair_key": pair_key,
		"faction_a": sorted_a,
		"faction_b": sorted_b,
		"relation": target_rel,
		"treaty_id": str(data.get("treaty_id", "")),
		"auto_peace_policy": AUTO_PEACE_POLICY,
		"updated_meta": ev_meta.duplicate(true),
	}
	lww_cursor[lww_key] = ev_meta
	return {
		"applied": true,
		"reason": "ok",
		"stage": "diplomacy",
		"type": ev_type,
		"pair_key": pair_key,
		"relation": target_rel,
		"auto_peace_policy": AUTO_PEACE_POLICY,
	}

# ---------------------------------------------------------------------------
# Federation Event Packing, Single Apply & Ordered Stage Batch Replay
# ---------------------------------------------------------------------------
func build_fed_event(event_type: String, data: Dictionary, meta: Dictionary = {}) -> Dictionary:
	last_seq += 1
	var seq := int(meta.get("seq", last_seq))
	var ts := int(meta.get("ts", 0))
	var actor_npub := str(meta.get("actor-npub", meta.get("actor_npub", default_actor_id)))
	var ev_id := str(meta.get("id", "%s:%d:%d" % [node_id, seq, ts]))
	var idem_key := str(meta.get("idempotency-key", meta.get("idempotency_key", "%s:%s:%d" % [FED_DOMAIN, node_id, seq])))

	var payload := {
		"seq": seq,
		"instance": str(meta.get("instance", instance_id)),
		"ts": ts,
		"type": event_type,
		"prev": str(meta.get("prev", last_event_id)),
		"data": data.duplicate(true),
	}
	last_event_id = ev_id
	return {
		"id": ev_id,
		"kind": FED_KIND,
		"tags": [
			["d", FED_DOMAIN],
			["t", FED_TOPIC],
			["node", node_id],
			["idempotency-key", idem_key],
			["actor-npub", actor_npub],
		],
		"node_id": node_id,
		"idempotency-key": idem_key,
		"actor-npub": actor_npub,
		"content": JSON.stringify(payload),
		"payload": payload,
	}

func _extract_payload(event: Dictionary) -> Dictionary:
	var payload: Dictionary = event.get("payload", {})
	if payload.is_empty() and event.has("content"):
		var parsed = JSON.parse_string(str(event["content"]))
		if parsed is Dictionary:
			payload = parsed
	return payload

func apply_fed_event(event: Dictionary) -> Dictionary:
	var actor := str(event.get("actor-npub", event.get("actor_npub", "")))
	if author_allowlist.is_empty() or not author_allowlist.has(actor):
		return {"applied": false, "reason": "author_not_allowlisted_fail_closed"}
	if int(event.get("kind", -1)) != FED_KIND:
		return {"applied": false, "reason": "invalid_kind"}
	var idem_key := str(event.get("idempotency-key", ""))
	if idem_key != "" and applied_id_set.has(idem_key):
		return {"applied": false, "reason": "duplicate_idempotency_key"}

	var payload := _extract_payload(event)
	if payload.is_empty():
		return {"applied": false, "reason": "empty_payload"}

	var ev_type := str(payload.get("type", ""))
	var stage := stage_for_event_type(ev_type)
	if stage == 0:
		return {"applied": false, "reason": "unknown_event_type"}

	var data: Dictionary = payload.get("data", {})
	var ev_meta := {
		"seq": int(payload.get("seq", 0)),
		"ts": int(payload.get("ts", 0)),
		"node_id": str(event.get("node_id", "")),
		"id": str(event.get("id", idem_key)),
	}

	var result: Dictionary = {}
	if stage == STAGE_ROSTER:
		result = _apply_roster_event(ev_type, data, ev_meta)
	elif stage == STAGE_CLAIMS:
		result = _apply_claims_event(ev_type, data, ev_meta)
	elif stage == STAGE_DIPLOMACY:
		result = _apply_diplomacy_event(ev_type, data, ev_meta)

	if bool(result.get("applied", false)):
		last_seq = max(last_seq, int(ev_meta["seq"]))
		last_event_id = str(ev_meta["id"])
		_record_applied_id(idem_key)
	elif str(result.get("reason", "")) in ["lww_stale", "overclaim_lost_lww"]:
		_record_applied_id(idem_key)

	return result

func apply_stage_batch(events: Array) -> Dictionary:
	# Partition into ordered stages (1: Roster -> 2: Claims -> 3: Diplomacy)
	var buckets := {
		STAGE_ROSTER: [],
		STAGE_CLAIMS: [],
		STAGE_DIPLOMACY: [],
	}
	var rejected: Array = []

	for ev in events:
		var payload := _extract_payload(ev)
		var ev_type := str(payload.get("type", ""))
		var stage := stage_for_event_type(ev_type)
		if stage == 0:
			rejected.append({"id": str(ev.get("id", "")), "reason": "unknown_event_type"})
			continue
		buckets[stage].append(ev)

	# Deterministic ascending LWW replay order within each stage
	var sort_fn := func(a, b):
		var pa := _extract_payload(a)
		var pb := _extract_payload(b)
		var ma := {
			"seq": int(pa.get("seq", 0)),
			"ts": int(pa.get("ts", 0)),
			"node_id": str(a.get("node_id", "")),
			"id": str(a.get("id", "")),
		}
		var mb := {
			"seq": int(pb.get("seq", 0)),
			"ts": int(pb.get("ts", 0)),
			"node_id": str(b.get("node_id", "")),
			"id": str(b.get("id", "")),
		}
		return compare_lww(ma, mb) < 0

	var applied_count := 0
	var skipped_count := 0
	var stage_summary := {}

	for st in [STAGE_ROSTER, STAGE_CLAIMS, STAGE_DIPLOMACY]:
		var list: Array = buckets[st]
		list.sort_custom(sort_fn)
		var st_applied := 0
		var st_skipped := 0
		for ev in list:
			var res := apply_fed_event(ev)
			if bool(res.get("applied", false)):
				st_applied += 1
				applied_count += 1
			else:
				st_skipped += 1
				skipped_count += 1
				rejected.append({"id": str(ev.get("id", "")), "stage": STAGE_NAMES[st], "reason": str(res.get("reason", ""))})
		stage_summary[STAGE_NAMES[st]] = {"total": list.size(), "applied": st_applied, "skipped": st_skipped}

	return {
		"applied_count": applied_count,
		"skipped_count": skipped_count,
		"stages": stage_summary,
		"rejected": rejected,
		"integrity": validate_integrity(),
	}

# ---------------------------------------------------------------------------
# Cross-Stage Referential Integrity Validator
# ---------------------------------------------------------------------------
func validate_integrity() -> Dictionary:
	var errors: Array = []
	var seen_members: Dictionary = {}

	# Stage 1 checks
	for fid in factions.keys():
		var f: Dictionary = factions[fid]
		if not (str(f.get("mode", "")) in VALID_MODES):
			errors.append("invalid faction mode for %s" % fid)
		var home_ck := str(f.get("home_chunk", ""))
		if home_ck != "":
			if not claims.has(home_ck):
				errors.append("faction %s home_chunk %s missing from claims" % [fid, home_ck])
			elif str(claims[home_ck].get("faction_id", "")) != str(fid):
				errors.append("faction %s home_chunk %s owned by %s" % [fid, home_ck, str(claims[home_ck].get("faction_id", ""))])
		var members: Dictionary = f.get("members", {})
		for npub in members.keys():
			if seen_members.has(npub):
				errors.append("member %s in multiple factions (%s, %s)" % [npub, str(seen_members[npub]), fid])
			seen_members[npub] = fid
			if str(member_to_faction.get(npub, "")) != str(fid):
				errors.append("member_to_faction mismatch for %s" % npub)

	# Stage 2 checks
	for ck in claims.keys():
		var c: Dictionary = claims[ck]
		var owner := str(c.get("faction_id", ""))
		if not factions.has(owner):
			errors.append("claim %s references unknown faction %s" % [ck, owner])
		if not (str(c.get("upkeep_status", "")) in VALID_UPKEEP_STATES):
			errors.append("claim %s has invalid upkeep_status" % ck)

	# Stage 3 checks
	for pk in diplomacy.keys():
		var d: Dictionary = diplomacy[pk]
		var fa := str(d.get("faction_a", ""))
		var fb := str(d.get("faction_b", ""))
		if fa == fb:
			errors.append("self-pair diplomacy entry %s" % pk)
		if canonical_pair_key(fa, fb) != pk:
			errors.append("non-canonical pair_key %s" % pk)
		if not factions.has(fa) or not factions.has(fb):
			errors.append("diplomacy %s references unknown faction" % pk)
		if not (str(d.get("relation", "")) in VALID_RELATIONS):
			errors.append("diplomacy %s has invalid relation" % pk)

	# Global invariant checks
	if burned_coins != 0:
		errors.append("burned_coins must remain 0")
	if applied_ids.size() > MAX_APPLIED_IDS:
		errors.append("applied_ids exceeded MAX_APPLIED_IDS")

	return {
		"ok": errors.size() == 0,
		"error_count": errors.size(),
		"errors": errors,
		"faction_count": factions.size(),
		"member_count": member_to_faction.size(),
		"claim_count": claims.size(),
		"diplomacy_count": diplomacy.size(),
		"divergence_flag_count": DIVERGENCE_FLAGS.size(),
		"auto_peace_policy": AUTO_PEACE_POLICY,
		"burned_coins": burned_coins,
		"has_boss": HAS_BOSS,
		"director_enabled": director_enabled,
	}

# ---------------------------------------------------------------------------
# Serialization
# ---------------------------------------------------------------------------
func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"fed_kind": FED_KIND,
		"fed_domain": FED_DOMAIN,
		"fed_topic": FED_TOPIC,
		"max_applied_ids": MAX_APPLIED_IDS,
		"director_enabled": director_enabled,
		"auto_peace_policy": AUTO_PEACE_POLICY,
		"auto_peace_enabled": auto_peace_enabled,
		"allow_enclaves_default": allow_enclaves_default,
		"has_boss": HAS_BOSS,
		"burn_bps": BURN_BPS,
		"burn_on_claim": BURN_ON_CLAIM,
		"burned_coins": burned_coins,
		"node_id": node_id,
		"instance_id": instance_id,
		"last_seq": last_seq,
		"last_event_id": last_event_id,
		"applied_ids": applied_ids.duplicate(),
		"lww_cursor": lww_cursor.duplicate(true),
		"factions": factions.duplicate(true),
		"member_to_faction": member_to_faction.duplicate(true),
		"claims": claims.duplicate(true),
		"diplomacy": diplomacy.duplicate(true),
		"divergence_flags": get_divergence_flags(),
	}

static func from_dict(d: Dictionary) -> FedSyncStages:
	var inst = load("res://scripts/fed_sync_stages.gd").new()
	inst.node_id = str(d.get("node_id", "local-node"))
	inst.instance_id = str(d.get("instance_id", "argutara-default"))
	inst.director_enabled = bool(d.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	inst.auto_peace_enabled = bool(d.get("auto_peace_enabled", AUTO_PEACE_DEFAULT_ENABLED))
	inst.allow_enclaves_default = bool(d.get("allow_enclaves_default", true))
	inst.burned_coins = 0
	inst.last_seq = int(d.get("last_seq", 0))
	inst.last_event_id = str(d.get("last_event_id", ""))
	inst.applied_ids = []
	inst.applied_id_set = {}
	for k in d.get("applied_ids", []):
		inst._record_applied_id(str(k))
	inst.lww_cursor = d.get("lww_cursor", {}).duplicate(true)
	inst.factions = d.get("factions", {}).duplicate(true)
	inst.member_to_faction = d.get("member_to_faction", {}).duplicate(true)
	inst.claims = d.get("claims", {}).duplicate(true)
	inst.diplomacy = d.get("diplomacy", {}).duplicate(true)
	return inst

# ---------------------------------------------------------------------------
# Headless Selftest (Godot 4.8 safe: load() + untyped vars, no ClassName.new())
# ---------------------------------------------------------------------------
static func selftest() -> Array:
	var failures: Array = []
	var script_res = load("res://scripts/fed_sync_stages.gd")
	if script_res == null:
		failures.append("failed to load res://scripts/fed_sync_stages.gd")
		return failures

	var inst = script_res.new()
	inst.author_allowlist = ["test-author"]
	inst.default_actor_id = "test-author"
	# Supply events intentionally out of stage order (diplomacy before claims before roster)
	var batch = [
		inst.build_fed_event("diplomacy_war", {"faction_a": "thorn_compact", "faction_b": "ash_vigil"}, {"seq": 10, "ts": 100}),
		inst.build_fed_event("claim_add", {"faction_id": "ash_vigil", "cx": 0, "cz": 0, "is_home": true}, {"seq": 5, "ts": 50}),
		inst.build_fed_event("claim_add", {"faction_id": "ash_vigil", "cx": 1, "cz": 0}, {"seq": 6, "ts": 60}),
		inst.build_fed_event("claim_add", {"faction_id": "ash_vigil", "cx": 5, "cz": 5}, {"seq": 7, "ts": 70}),
		inst.build_fed_event("claim_add", {"faction_id": "thorn_compact", "cx": 0, "cz": 0}, {"seq": 99, "ts": 999}),
		inst.build_fed_event("claim_add", {"faction_id": "thorn_compact", "cx": 1, "cz": 0}, {"seq": 20, "ts": 200}),
		inst.build_fed_event("faction_create", {"faction_id": "ash_vigil", "name": "Ash Vigil", "mode": "argutara"}, {"seq": 1, "ts": 10}),
		inst.build_fed_event("faction_create", {"faction_id": "thorn_compact", "name": "Thorn Compact", "mode": "hybrid"}, {"seq": 2, "ts": 20}),
		inst.build_fed_event("member_join", {"faction_id": "ash_vigil", "npub": "npub1kael", "rank": "leader", "role": "warden"}, {"seq": 3, "ts": 30}),
		inst.build_fed_event("member_join", {"faction_id": "thorn_compact", "npub": "npub1kael", "rank": "recruit"}, {"seq": 4, "ts": 40}),
	]

	var out = inst.apply_stage_batch(batch)
	if not bool(out["integrity"]["ok"]):
		failures.append("integrity check failed: %s" % str(out["integrity"]["errors"]))
	if str(inst.claims["0,0"]["faction_id"]) != "ash_vigil":
		failures.append("home chunk protection failed")
	if str(inst.claims["1,0"]["faction_id"]) != "thorn_compact":
		failures.append("overclaim LWW winner mismatch")
	if not bool(inst.claims["5,5"]["is_enclave"]):
		failures.append("enclave detection failed")
	if str(inst.member_to_faction.get("npub1kael", "")) != "ash_vigil":
		failures.append("single-faction guard failed")
	if not inst.diplomacy.has("ash_vigil|thorn_compact"):
		failures.append("canonical diplomacy pair key missing")
	if str(inst.diplomacy["ash_vigil|thorn_compact"]["relation"]) != "war":
		failures.append("diplomacy relation mismatch")
	if int(inst.burned_coins) != 0:
		failures.append("burned_coins must remain 0")

	var d = inst.to_dict()
	var inst2 = script_res.from_dict(d)
	if int(inst2.claims.size()) != int(inst.claims.size()):
		failures.append("from_dict claims mismatch")

	return failures
