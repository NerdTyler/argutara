# MIT License - Argutara (clean-room contribution)
# Round 8, Lane 8: mod-browser-curation
# Relay-sourced mod browser listings, trust tiers (verified_core,
# community_reviewed, unsigned, quarantined), SHA-256 artifact hash verification,
# reviewer-trust-weighted endorsement/report tallying, search/filter/sort UI
# snapshots (KBM + controller parity), and Nostr kind 30078 federation sync.
# Never silently auto-executes or auto-installs mods.
# Director hooks default OFF. Zero bosses. Original dark-fantasy names only.

class_name ModBrowserCuration
extends RefCounted

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_DOMAIN := "argutara-mod-browser-curation"
const FED_TAG := "argutus-fed"
const MAX_APPLIED_IDS := 8192
const DEFAULT_DIRECTOR_ENABLED := false

const TRUST_TIERS := ["verified_core", "community_reviewed", "unsigned", "quarantined"]
const TRUST_RANK := {
	"verified_core": 3,
	"community_reviewed": 2,
	"unsigned": 1,
	"quarantined": 0,
}
const REVIEWER_WEIGHTS := {
	"verified_core": 5,
	"community_reviewed": 2,
	"unsigned": 1,
	"quarantined": 0,
}

const PROMOTE_SCORE_THRESHOLD := 6
const QUARANTINE_REPORT_THRESHOLD := 5
const SORT_MODES := ["trust", "name", "endorsements", "size_bytes", "version"]

const ALLOWED_LICENSES := [
	"MIT",
	"Apache-2.0",
	"BSD-2-Clause",
	"BSD-3-Clause",
	"CC0-1.0",
	"CC-BY-4.0",
	"ISC",
	"Zlib",
	"Unlicense",
	"LGPL-3.0-only",
	"GPL-3.0-only",
]

var node_id: String = "local-node"
var instance_id: String = "argutara-default"
var director_enabled: bool = DEFAULT_DIRECTOR_ENABLED
var allowed_licenses: Array = []

# mod_id -> listing Dictionary
var listings: Dictionary = {}
# mod_id -> { reviewer_npub -> {tier, weight, action, reason, ts} }
var votes: Dictionary = {}
# Verified core author npubs that may publish verified_core listings.
var verified_core_npubs: Array = []

var applied_ids: Array = []
var applied_id_set: Dictionary = {}
var lww_state: Dictionary = {}
var last_seq: int = 0
var last_event_id: String = ""


func _init(p_node_id: String = "local-node", p_instance_id: String = "argutara-default", p_verified_npubs: Array = []) -> void:
	node_id = p_node_id if not p_node_id.is_empty() else "local-node"
	instance_id = p_instance_id if not p_instance_id.is_empty() else "argutara-default"
	director_enabled = DEFAULT_DIRECTOR_ENABLED
	allowed_licenses = ALLOWED_LICENSES.duplicate()
	verified_core_npubs = []
	for npub in p_verified_npubs:
		var s: String = str(npub).strip_edges()
		if not s.is_empty() and not verified_core_npubs.has(s):
			verified_core_npubs.append(s)


static func is_valid_sha256_hex(h: String) -> bool:
	var clean: String = h.strip_edges().to_lower()
	if clean.length() != 64:
		return false
	for i in range(clean.length()):
		var c: int = clean.unicode_at(i)
		var is_digit: bool = (c >= 48 and c <= 57)
		var is_hex_lower: bool = (c >= 97 and c <= 102)
		if not is_digit and not is_hex_lower:
			return false
	return true


static func compute_sha256_hex(payload) -> String:
	var ctx = HashingContext.new()
	var err: int = ctx.start(HashingContext.HASH_SHA256)
	if err != OK:
		return ""
	var bytes: PackedByteArray
	if payload is PackedByteArray:
		bytes = payload
	else:
		bytes = str(payload).to_utf8_buffer()
	ctx.update(bytes)
	var digest: PackedByteArray = ctx.finish()
	return digest.hex_encode().to_lower()


func _is_license_allowed(lic: String) -> bool:
	var clean: String = lic.strip_edges()
	if clean.is_empty():
		return false
	return allowed_licenses.has(clean)


func _copy_listing(rec: Dictionary) -> Dictionary:
	return {
		"mod_id": str(rec.get("mod_id", "")),
		"name": str(rec.get("name", "")),
		"author_npub": str(rec.get("author_npub", "")),
		"version": str(rec.get("version", "")),
		"api_version": str(rec.get("api_version", "")),
		"license": str(rec.get("license", "")),
		"sha256": str(rec.get("sha256", "")),
		"size_bytes": int(rec.get("size_bytes", 0)),
		"tags": (rec.get("tags", []) as Array).duplicate(),
		"dependencies": (rec.get("dependencies", []) as Array).duplicate(),
		"trust_tier": str(rec.get("trust_tier", "unsigned")),
		"quarantine_reasons": (rec.get("quarantine_reasons", []) as Array).duplicate(),
		"hash_verified": bool(rec.get("hash_verified", false)),
		"weighted_endorsements": int(rec.get("weighted_endorsements", 0)),
		"weighted_reports": int(rec.get("weighted_reports", 0)),
		"endorsement_count": int(rec.get("endorsement_count", 0)),
		"report_count": int(rec.get("report_count", 0)),
		"auto_install_allowed": false,
		"auto_execute_allowed": false,
	}


func register_listing(spec: Dictionary) -> Dictionary:
	var mod_id: String = str(spec.get("mod_id", "")).strip_edges()
	var mod_name: String = str(spec.get("name", "")).strip_edges()
	var author_npub: String = str(spec.get("author_npub", "")).strip_edges()
	var version: String = str(spec.get("version", "")).strip_edges()
	var api_version: String = str(spec.get("api_version", "")).strip_edges()
	var lic: String = str(spec.get("license", "")).strip_edges()
	var sha256_hex: String = str(spec.get("sha256", "")).strip_edges().to_lower()
	var size_bytes: int = int(spec.get("size_bytes", -1))

	if mod_id.is_empty():
		return {"ok": false, "error": "missing_mod_id"}
	if mod_name.is_empty():
		return {"ok": false, "error": "missing_name"}
	if version.is_empty():
		return {"ok": false, "error": "missing_version"}
	if api_version.is_empty():
		return {"ok": false, "error": "missing_api_version"}
	if size_bytes < 0:
		return {"ok": false, "error": "invalid_size_bytes"}

	var raw_tags = spec.get("tags", [])
	var tags: Array = []
	if raw_tags is Array:
		for t in raw_tags:
			var ts: String = str(t).strip_edges().to_lower()
			if not ts.is_empty() and not tags.has(ts):
				tags.append(ts)

	var raw_deps = spec.get("dependencies", [])
	var deps: Array = []
	if raw_deps is Array:
		for d in raw_deps:
			var ds: String = str(d).strip_edges()
			if not ds.is_empty() and not deps.has(ds):
				deps.append(ds)

	var quarantine_reasons: Array = []
	if not _is_license_allowed(lic):
		quarantine_reasons.append("license_mismatch")
	if not is_valid_sha256_hex(sha256_hex):
		quarantine_reasons.append("invalid_sha256")

	var requested_tier: String = str(spec.get("trust_tier", "unsigned")).strip_edges()
	var tier: String = "unsigned"
	if not quarantine_reasons.is_empty():
		tier = "quarantined"
	elif verified_core_npubs.has(author_npub) and requested_tier == "verified_core":
		tier = "verified_core"
	elif requested_tier == "community_reviewed" and not author_npub.is_empty():
		tier = "community_reviewed"
	else:
		tier = "unsigned"

	var rec: Dictionary = {
		"mod_id": mod_id,
		"name": mod_name,
		"author_npub": author_npub,
		"version": version,
		"api_version": api_version,
		"license": lic,
		"sha256": sha256_hex,
		"size_bytes": size_bytes,
		"tags": tags,
		"dependencies": deps,
		"trust_tier": tier,
		"quarantine_reasons": quarantine_reasons,
		"hash_verified": false,
		"weighted_endorsements": 0,
		"weighted_reports": 0,
		"endorsement_count": 0,
		"report_count": 0,
		"auto_install_allowed": false,
		"auto_execute_allowed": false,
	}
	listings[mod_id] = rec
	if not votes.has(mod_id):
		votes[mod_id] = {}
	_recompute_curation(mod_id)
	return {"ok": true, "listing": _copy_listing(listings[mod_id])}


func verify_artifact_hash(mod_id: String, actual_bytes_or_hex, is_prehashed: bool = false) -> Dictionary:
	if not listings.has(mod_id):
		return {"ok": false, "error": "mod_not_found"}
	var rec: Dictionary = listings[mod_id]
	var expected: String = str(rec.get("sha256", "")).strip_edges().to_lower()
	var actual: String = ""
	if is_prehashed:
		actual = str(actual_bytes_or_hex).strip_edges().to_lower()
	else:
		actual = compute_sha256_hex(actual_bytes_or_hex)

	if not is_valid_sha256_hex(expected) or not is_valid_sha256_hex(actual) or expected != actual:
		rec["hash_verified"] = false
		rec["trust_tier"] = "quarantined"
		var reasons: Array = rec.get("quarantine_reasons", [])
		if not reasons.has("hash_mismatch"):
			reasons.append("hash_mismatch")
		rec["quarantine_reasons"] = reasons
		listings[mod_id] = rec
		return {
			"ok": false,
			"verified": false,
			"error": "hash_mismatch",
			"expected_sha256": expected,
			"actual_sha256": actual,
			"trust_tier": "quarantined",
		}

	rec["hash_verified"] = true
	listings[mod_id] = rec
	return {
		"ok": true,
		"verified": true,
		"sha256": actual,
		"trust_tier": str(rec["trust_tier"]),
		"auto_execute_allowed": false,
	}


func _recompute_curation(mod_id: String) -> void:
	if not listings.has(mod_id):
		return
	var rec: Dictionary = listings[mod_id]
	var mod_votes: Dictionary = votes.get(mod_id, {})
	var w_endorse: int = 0
	var w_report: int = 0
	var c_endorse: int = 0
	var c_report: int = 0

	for reviewer in mod_votes.keys():
		var v: Dictionary = mod_votes[reviewer]
		var weight: int = int(v.get("weight", 0))
		var action: String = str(v.get("action", ""))
		if action == "endorse":
			w_endorse += weight
			c_endorse += 1
		elif action == "report":
			w_report += weight
			c_report += 1

	rec["weighted_endorsements"] = w_endorse
	rec["weighted_reports"] = w_report
	rec["endorsement_count"] = c_endorse
	rec["report_count"] = c_report

	var reasons: Array = rec.get("quarantine_reasons", [])
	var hard_quarantine: bool = reasons.has("license_mismatch") or reasons.has("invalid_sha256") or reasons.has("hash_mismatch")

	if hard_quarantine:
		rec["trust_tier"] = "quarantined"
	elif w_report >= QUARANTINE_REPORT_THRESHOLD and w_report > w_endorse:
		if not reasons.has("community_reports"):
			reasons.append("community_reports")
		rec["quarantine_reasons"] = reasons
		rec["trust_tier"] = "quarantined"
	elif str(rec.get("trust_tier", "")) != "verified_core" and str(rec.get("trust_tier", "")) != "quarantined":
		if w_endorse >= PROMOTE_SCORE_THRESHOLD and w_report == 0:
			rec["trust_tier"] = "community_reviewed"

	rec["auto_install_allowed"] = false
	rec["auto_execute_allowed"] = false
	listings[mod_id] = rec


func submit_curation_vote(mod_id: String, reviewer_npub: String, reviewer_tier: String, action: String, reason: String = "", ts: int = -1) -> Dictionary:
	if not listings.has(mod_id):
		return {"ok": false, "error": "mod_not_found"}
	var npub: String = reviewer_npub.strip_edges()
	if npub.is_empty():
		return {"ok": false, "error": "missing_reviewer_npub"}
	if not TRUST_TIERS.has(reviewer_tier):
		return {"ok": false, "error": "invalid_reviewer_tier"}
	if action != "endorse" and action != "report":
		return {"ok": false, "error": "invalid_action"}

	var eff_tier: String = reviewer_tier
	if eff_tier == "verified_core" and not verified_core_npubs.has(npub):
		eff_tier = "unsigned"

	var weight: int = int(REVIEWER_WEIGHTS.get(eff_tier, 0))
	var vote_ts: int = ts if ts >= 0 else int(Time.get_unix_time_from_system())
	if not votes.has(mod_id):
		votes[mod_id] = {}
	votes[mod_id][npub] = {
		"reviewer_npub": npub,
		"tier": eff_tier,
		"weight": weight,
		"action": action,
		"reason": reason.strip_edges(),
		"ts": vote_ts,
	}
	_recompute_curation(mod_id)
	return {
		"ok": true,
		"mod_id": mod_id,
		"effective_tier": eff_tier,
		"weight": weight,
		"listing": _copy_listing(listings[mod_id]),
	}


func get_listing(mod_id: String) -> Dictionary:
	if not listings.has(mod_id):
		return {}
	return _copy_listing(listings[mod_id])


func build_ui_snapshot(query: String = "", filters: Dictionary = {}, sort_by: String = "trust", focus_index: int = 0) -> Dictionary:
	var q: String = query.strip_edges().to_lower()
	var f_tier: String = str(filters.get("trust_tier", "")).strip_edges()
	var f_tag: String = str(filters.get("tag", "")).strip_edges().to_lower()
	var f_lic: String = str(filters.get("license", "")).strip_edges()
	var f_api: String = str(filters.get("api_version", "")).strip_edges()
	var include_quarantined: bool = bool(filters.get("include_quarantined", false))
	var sort_mode: String = sort_by if SORT_MODES.has(sort_by) else "trust"

	var items: Array = []
	for mod_id in listings.keys():
		var rec: Dictionary = listings[mod_id]
		var tier: String = str(rec["trust_tier"])
		if tier == "quarantined" and not include_quarantined and f_tier != "quarantined":
			continue
		if not f_tier.is_empty() and tier != f_tier:
			continue
		if not f_tag.is_empty() and not (rec["tags"] as Array).has(f_tag):
			continue
		if not f_lic.is_empty() and str(rec["license"]) != f_lic:
			continue
		if not f_api.is_empty() and str(rec["api_version"]) != f_api:
			continue
		if not q.is_empty():
			var hay: String = (str(rec["mod_id"]) + " " + str(rec["name"]) + " " + " ".join(rec["tags"])).to_lower()
			if not hay.contains(q):
				continue
		items.append(_copy_listing(rec))

	items.sort_custom(func(a, b):
		if sort_mode == "trust":
			var ra: int = int(TRUST_RANK.get(str(a["trust_tier"]), 0))
			var rb: int = int(TRUST_RANK.get(str(b["trust_tier"]), 0))
			if ra != rb:
				return ra > rb
			var ea: int = int(a["weighted_endorsements"])
			var eb: int = int(b["weighted_endorsements"])
			if ea != eb:
				return ea > eb
			return str(a["name"]).to_lower() < str(b["name"]).to_lower()
		elif sort_mode == "endorsements":
			var ea2: int = int(a["weighted_endorsements"])
			var eb2: int = int(b["weighted_endorsements"])
			if ea2 != eb2:
				return ea2 > eb2
			return str(a["name"]).to_lower() < str(b["name"]).to_lower()
		elif sort_mode == "size_bytes":
			if int(a["size_bytes"]) != int(b["size_bytes"]):
				return int(a["size_bytes"]) < int(b["size_bytes"])
			return str(a["name"]).to_lower() < str(b["name"]).to_lower()
		elif sort_mode == "version":
			if str(a["version"]) != str(b["version"]):
				return str(a["version"]) > str(b["version"])
			return str(a["name"]).to_lower() < str(b["name"]).to_lower()
		return str(a["name"]).to_lower() < str(b["name"]).to_lower()
	)

	var safe_focus: int = 0
	if not items.is_empty():
		safe_focus = clamp(focus_index, 0, items.size() - 1)

	var quarantined_count: int = 0
	for k in listings.keys():
		if str((listings[k] as Dictionary).get("trust_tier", "")) == "quarantined":
			quarantined_count += 1

	return {
		"schema_version": SCHEMA_VERSION,
		"director_enabled": director_enabled,
		"auto_install_allowed": false,
		"auto_execute_allowed": false,
		"query": query,
		"filters": filters.duplicate(true),
		"sort_by": sort_mode,
		"focus_index": safe_focus,
		"total_listings": listings.size(),
		"quarantined_count": quarantined_count,
		"items": items,
		"controls": {
			"kbm": {
				"search": "/",
				"move": "Arrow Keys / WASD",
				"inspect": "Enter",
				"cycle_sort": "S",
				"endorse": "E",
				"report": "R",
				"close": "Esc",
			},
			"controller": {
				"search": "View / Share",
				"move": "D-Pad / Left Stick",
				"inspect": "A / Cross",
				"cycle_sort": "Y / Triangle",
				"endorse": "RB / R1",
				"report": "LB / L1",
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


func export_mod_listing_event(event_type: String, data: Dictionary, actor_npub: String = "", idempotency_key: String = "", ts: int = -1) -> Dictionary:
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


func import_mod_listing_event(envelope: Dictionary) -> Dictionary:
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
	var actor_npub: String = _extract_tag(tags, "actor-npub")
	var target_key: String = "%s:%s:%s" % [ev_type, str(data.get("mod_id", "global")), actor_npub]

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
	if ev_type == "listing_upsert":
		apply_res = register_listing(data)
	elif ev_type == "curation_vote":
		apply_res = submit_curation_vote(
			str(data.get("mod_id", "")),
			actor_npub if not actor_npub.is_empty() else str(data.get("reviewer_npub", "")),
			str(data.get("reviewer_tier", "unsigned")),
			str(data.get("action", "")),
			str(data.get("reason", "")),
			int(payload["ts"])
		)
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
		"node_id": node_id,
		"instance_id": instance_id,
		"director_enabled": director_enabled,
		"allowed_licenses": allowed_licenses.duplicate(),
		"verified_core_npubs": verified_core_npubs.duplicate(),
		"listings": listings.duplicate(true),
		"votes": votes.duplicate(true),
		"applied_ids": applied_ids.duplicate(),
		"lww_state": lww_state.duplicate(true),
		"last_seq": last_seq,
		"last_event_id": last_event_id,
	}


func from_dict(data: Dictionary) -> void:
	node_id = str(data.get("node_id", "local-node"))
	instance_id = str(data.get("instance_id", "argutara-default"))
	director_enabled = bool(data.get("director_enabled", DEFAULT_DIRECTOR_ENABLED))
	allowed_licenses = (data.get("allowed_licenses", ALLOWED_LICENSES) as Array).duplicate()
	verified_core_npubs = (data.get("verified_core_npubs", []) as Array).duplicate()
	listings = (data.get("listings", {}) as Dictionary).duplicate(true)
	votes = (data.get("votes", {}) as Dictionary).duplicate(true)
	applied_ids = (data.get("applied_ids", []) as Array).duplicate()
	applied_id_set.clear()
	for aid in applied_ids:
		applied_id_set[str(aid)] = true
	lww_state = (data.get("lww_state", {}) as Dictionary).duplicate(true)
	last_seq = int(data.get("last_seq", 0))
	last_event_id = str(data.get("last_event_id", ""))


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/mod_browser_curation.gd")
	var browser = _script.new("node-alpha", "inst-test", ["npub1core"])

	if browser.director_enabled != false:
		errors.append("director_enabled must default to false")

	var good_hash = _script.compute_sha256_hex("hearth-lantern-pack-v1")
	var reg_ok = browser.register_listing({
		"mod_id": "hearth_lanterns",
		"name": "Hearth Lanterns",
		"author_npub": "npub1maker",
		"version": "1.2.0",
		"api_version": "0.23",
		"license": "MIT",
		"sha256": good_hash,
		"size_bytes": 4096,
		"tags": ["lighting", "decor"],
		"dependencies": [],
	})
	if not bool(reg_ok.get("ok", false)) or str(reg_ok["listing"]["trust_tier"]) != "unsigned":
		errors.append("valid unsigned registration failed")

	var bad_lic = browser.register_listing({
		"mod_id": "proprietary_curio",
		"name": "Proprietary Curio",
		"author_npub": "npub1other",
		"version": "0.9.0",
		"api_version": "0.23",
		"license": "AllRightsReserved",
		"sha256": good_hash,
		"size_bytes": 1024,
		"tags": ["decor"],
		"dependencies": [],
	})
	if str(bad_lic["listing"]["trust_tier"]) != "quarantined":
		errors.append("license mismatch did not auto-quarantine")

	var hash_ok = browser.verify_artifact_hash("hearth_lanterns", "hearth-lantern-pack-v1", false)
	if not bool(hash_ok.get("verified", false)):
		errors.append("sha256 hash verify failed on valid bytes")

	var hash_bad = browser.verify_artifact_hash("hearth_lanterns", "tampered-bytes", false)
	if bool(hash_bad.get("verified", true)) or str(hash_bad.get("trust_tier", "")) != "quarantined":
		errors.append("hash failure did not auto-quarantine")

	var clean_hash = _script.compute_sha256_hex("ironwood-furniture-v1")
	browser.register_listing({
		"mod_id": "ironwood_furniture",
		"name": "Ironwood Furniture",
		"author_npub": "npub1carpenter",
		"version": "1.0.0",
		"api_version": "0.23",
		"license": "Apache-2.0",
		"sha256": clean_hash,
		"size_bytes": 8192,
		"tags": ["furniture"],
		"dependencies": [],
	})
	browser.submit_curation_vote("ironwood_furniture", "npub1core", "verified_core", "endorse", "Clean build", 1700000010)
	browser.submit_curation_vote("ironwood_furniture", "npub1peer", "unsigned", "endorse", "Works well", 1700000011)
	var promoted = browser.get_listing("ironwood_furniture")
	if str(promoted.get("trust_tier", "")) != "community_reviewed":
		errors.append("weighted endorsement did not promote to community_reviewed")
	if bool(promoted.get("auto_install_allowed", true)) or bool(promoted.get("auto_execute_allowed", true)):
		errors.append("auto_install/auto_execute must always remain false")

	var snap = browser.build_ui_snapshot("ironwood", {"tag": "furniture"}, "trust", 0)
	if (snap["items"] as Array).size() != 1:
		errors.append("ui snapshot filter failed")

	var env = browser.export_mod_listing_event("listing_upsert", {
		"mod_id": "vellum_maps",
		"name": "Vellum Maps",
		"author_npub": "npub1core",
		"version": "2.0.0",
		"api_version": "0.23",
		"license": "MIT",
		"sha256": _script.compute_sha256_hex("vellum-maps-v2"),
		"size_bytes": 16384,
		"tags": ["ui", "maps"],
		"dependencies": [],
		"trust_tier": "verified_core",
	}, "npub1core", "idem-vellum-2", 1700000200)

	var peer = _script.new("node-beta", "inst-test", ["npub1core"])
	var imp1 = peer.import_mod_listing_event(env)
	var imp2 = peer.import_mod_listing_event(env)
	if str(imp1.get("status", "")) != "applied" or str(imp2.get("status", "")) != "duplicate":
		errors.append("federation import/dedupe failed")

	var saved = peer.to_dict()
	var restored = _script.new()
	restored.from_dict(saved)
	if restored.get_listing("vellum_maps").is_empty():
		errors.append("persistence roundtrip failed")

	return errors
