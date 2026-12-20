# MIT License - Argutara Parity Phase, Lane 7 (letters-nip17-design)
# Clean-room pure shape and state contract for NIP-17 gift-wrap letters
# and exactly-once attachment escrow.
#
# CRITICAL: NO cryptographic private keys, Schnorr signing, or NIP-44
# encryption/decryption live in this module. All crypto belongs in the
# relay/Rust host layer.
#
# Preload guidance (Godot 4.8 class_name trap fix):
#   const LettersNip17DesignMod = preload("res://scripts/letters_nip17_design.gd")
# Never shadow `LettersNip17Design` with a preload constant.

class_name LettersNip17Design
extends RefCounted

const SCHEMA_VERSION := "1.0.0"
const LICENSE_TAG := "MIT"
const MODULE_LANE := "parity-phase-lane-7"

# Nostr event kinds
const KIND_RUMOR := 14
const KIND_SEAL := 13
const KIND_GIFT_WRAP := 1059
const KIND_LEGACY_LETTER := 30078

# Wire / federation alignment constants
const FED_TAG_DOMAIN := "argutara-letters"
const FED_TAG_TOPIC := "argutus-fed"
const MAX_APPLIED_IDS := 8192

# NIP-17 timestamp jitter window (48 hours = 172,800 seconds)
const GIFT_WRAP_JITTER_MAX_SECONDS := 172800
const GIFT_WRAP_FUTURE_SKEW_SECONDS := 300

# Policy & economy invariants
const DIRECTOR_DEFAULT_ENABLED := false
const BURN_BPS := 0
const BURN_ON_EXPIRY := false
const BURN_ON_FAILURE := false

# Explicit open review-phase ruling flags
const OPEN_RULING_LETTERS_PLAINTEXT := "OPEN_RULING_LETTERS_PLAINTEXT"
const DIVERGENCE_STATUS_OPEN := "OPEN_RULING"
const DIVERGENCE_STATUS_MISSING_SOURCE := "MISSING_SOURCE"

# Escrow lifecycle states
const STATE_LOCKED := "locked"
const STATE_CLAIMED := "claimed"
const STATE_RETURNED := "returned"
const ESCROW_STATES := [STATE_LOCKED, STATE_CLAIMED, STATE_RETURNED]

const HEX_CHARS := "0123456789abcdefABCDEF"
const HEX_KEY_LENGTH := 64

var _escrows: Dictionary = {}
var _applied_ids: Array = []
var _applied_id_set: Dictionary = {}
var _director_enabled: bool = DIRECTOR_DEFAULT_ENABLED


func get_module_metadata() -> Dictionary:
	return {
		"lane": MODULE_LANE,
		"schema_version": SCHEMA_VERSION,
		"license": LICENSE_TAG,
		"director_default_enabled": DIRECTOR_DEFAULT_ENABLED,
		"burn_bps": BURN_BPS,
		"burn_on_expiry": BURN_ON_EXPIRY,
		"burn_on_failure": BURN_ON_FAILURE,
		"max_applied_ids": MAX_APPLIED_IDS,
		"contains_private_keys": false,
		"contains_crypto_impl": false,
		"open_ruling_flags": [OPEN_RULING_LETTERS_PLAINTEXT],
		"divergences": list_divergences(),
	}


func list_divergences() -> Array:
	return [
		{
			"id": OPEN_RULING_LETTERS_PLAINTEXT,
			"status": DIVERGENCE_STATUS_OPEN,
			"round4_module": "godot/scripts/letters_mail.gd (commit 817014d)",
			"round4_behavior": "Plaintext letter payload wrapped in Federation kind: 30078 envelope with visible content.",
			"target_behavior": "NIP-17 3-layer envelope: unsigned kind: 14 rumor -> encrypted kind: 13 seal (empty tags) -> ephemeral kind: 1059 gift wrap (jittered created_at, p tag).",
			"migration_helper": "build_rumor_from_letter(letter)",
			"owner": "Tyler Berberian",
		},
		{
			"id": "MISSING_SOURCE_NIP17_JAVA",
			"status": DIVERGENCE_STATUS_MISSING_SOURCE,
			"source_ref": "NerdTyler/argutus-market/Nip17.java",
			"notes": "Source file was not readable in sandbox during Lane 7 authoring; envelope rules follow standard open NIP-17 spec and must be diffed against Nip17.java by Gord before merge.",
			"owner": "Gord / Tyler Berberian",
		},
		{
			"id": "MISSING_SOURCE_LETTERS_MAIL_GD",
			"status": DIVERGENCE_STATUS_MISSING_SOURCE,
			"source_ref": "godot/scripts/letters_mail.gd (817014d)",
			"notes": "Exact Round 4 field names were not mounted in sandbox; adapter supports canonical keys (from_pubkey/sender_pubkey, to_pubkey/recipient_pubkey, subject, body/content, created_at/ts, attachments, coins).",
			"owner": "Gord",
		},
	]


static func _is_hex_64(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING:
		return false
	var s: String = value
	if s.length() != HEX_KEY_LENGTH:
		return false
	for i in range(s.length()):
		if HEX_CHARS.find(s[i]) == -1:
			return false
	return true


static func _extract_p_tags(tags: Variant) -> Array:
	var found: Array = []
	if typeof(tags) != TYPE_ARRAY:
		return found
	var arr: Array = tags
	for entry in arr:
		if typeof(entry) == TYPE_ARRAY:
			var t: Array = entry
			if t.size() >= 2 and str(t[0]) == "p":
				found.append(str(t[1]))
	return found


func validate_rumor_shape(rumor: Dictionary) -> Dictionary:
	var errors: Array = []
	var warnings: Array = []

	if int(rumor.get("kind", -1)) != KIND_RUMOR:
		errors.append("rumor kind must be 14 (KIND_RUMOR)")

	if rumor.has("sig") and str(rumor.get("sig", "")).length() > 0:
		errors.append("rumor MUST be unsigned (sig field must be absent or empty)")

	var pubkey: Variant = rumor.get("pubkey", "")
	if not _is_hex_64(pubkey):
		errors.append("rumor pubkey must be a 64-character hex string")

	var created_at: Variant = rumor.get("created_at", 0)
	if typeof(created_at) != TYPE_INT or int(created_at) <= 0:
		errors.append("rumor created_at must be a positive unix timestamp int")

	var tags: Variant = rumor.get("tags", null)
	if typeof(tags) != TYPE_ARRAY:
		errors.append("rumor tags must be an array")
	else:
		var p_tags: Array = _extract_p_tags(tags)
		if p_tags.size() == 0:
			errors.append("rumor must include at least one recipient p tag")
		else:
			for p in p_tags:
				if not _is_hex_64(p):
					errors.append("rumor p tag value must be a 64-character hex pubkey")

	if not rumor.has("content") or typeof(rumor.get("content")) != TYPE_STRING:
		errors.append("rumor content must be a string (plaintext inside encryption boundary)")

	if rumor.has("id") and str(rumor.get("id", "")).length() > 0:
		if not _is_hex_64(rumor.get("id")):
			warnings.append("rumor id is present but not a 64-character hex string")

	return {
		"ok": errors.size() == 0,
		"layer": "rumor",
		"kind": KIND_RUMOR,
		"errors": errors,
		"warnings": warnings,
	}


func validate_seal_shape(seal: Dictionary) -> Dictionary:
	var errors: Array = []
	var warnings: Array = []

	if int(seal.get("kind", -1)) != KIND_SEAL:
		errors.append("seal kind must be 13 (KIND_SEAL)")

	if not _is_hex_64(seal.get("pubkey", "")):
		errors.append("seal pubkey must be a 64-character hex string")

	var created_at: Variant = seal.get("created_at", 0)
	if typeof(created_at) != TYPE_INT or int(created_at) <= 0:
		errors.append("seal created_at must be a positive unix timestamp int")

	var tags: Variant = seal.get("tags", null)
	if typeof(tags) != TYPE_ARRAY:
		errors.append("seal tags must be an empty array")
	elif (tags as Array).size() != 0:
		errors.append("seal tags MUST be empty ([]) per NIP-17")

	var content: Variant = seal.get("content", "")
	if typeof(content) != TYPE_STRING or str(content).strip_edges().length() == 0:
		errors.append("seal content must be a non-empty opaque ciphertext string")

	if not seal.has("sig") or str(seal.get("sig", "")).length() == 0:
		warnings.append("seal sig placeholder absent; relay/host layer must attach real signature")

	return {
		"ok": errors.size() == 0,
		"layer": "seal",
		"kind": KIND_SEAL,
		"errors": errors,
		"warnings": warnings,
	}


func validate_gift_wrap_shape(wrap: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var errors: Array = []
	var warnings: Array = []

	if int(wrap.get("kind", -1)) != KIND_GIFT_WRAP:
		errors.append("gift wrap kind must be 1059 (KIND_GIFT_WRAP)")

	var ephemeral_pubkey: String = str(wrap.get("pubkey", ""))
	if not _is_hex_64(ephemeral_pubkey):
		errors.append("gift wrap pubkey must be a 64-character hex ephemeral pubkey")

	var sender_pubkey: String = str(opts.get("sender_pubkey", ""))
	if sender_pubkey.length() > 0 and ephemeral_pubkey.to_lower() == sender_pubkey.to_lower():
		errors.append("gift wrap ephemeral pubkey MUST differ from sender pubkey")

	var created_at: Variant = wrap.get("created_at", 0)
	if typeof(created_at) != TYPE_INT or int(created_at) <= 0:
		errors.append("gift wrap created_at must be a positive unix timestamp int")
	else:
		var now_ts: int = int(opts.get("now_ts", 0))
		if now_ts > 0:
			var ts_val: int = int(created_at)
			var min_ts: int = now_ts - GIFT_WRAP_JITTER_MAX_SECONDS
			var max_ts: int = now_ts + GIFT_WRAP_FUTURE_SKEW_SECONDS
			if ts_val < min_ts or ts_val > max_ts:
				errors.append("gift wrap created_at outside allowed NIP-17 jitter window")

	var tags: Variant = wrap.get("tags", null)
	if typeof(tags) != TYPE_ARRAY:
		errors.append("gift wrap tags must be an array")
	else:
		var p_tags: Array = _extract_p_tags(tags)
		if p_tags.size() == 0:
			errors.append("gift wrap must include at least one recipient p tag")
		else:
			for p in p_tags:
				if not _is_hex_64(p):
					errors.append("gift wrap p tag value must be a 64-character hex pubkey")

	var content: Variant = wrap.get("content", "")
	if typeof(content) != TYPE_STRING or str(content).strip_edges().length() == 0:
		errors.append("gift wrap content must be a non-empty opaque ciphertext string")

	if not wrap.has("sig") or str(wrap.get("sig", "")).length() == 0:
		warnings.append("gift wrap sig placeholder absent; relay/host layer must sign with ephemeral key")

	return {
		"ok": errors.size() == 0,
		"layer": "gift_wrap",
		"kind": KIND_GIFT_WRAP,
		"errors": errors,
		"warnings": warnings,
	}


func build_rumor_from_letter(letter: Dictionary) -> Dictionary:
	var sender_pk: String = str(letter.get("sender_pubkey", letter.get("from_pubkey", "")))
	var recipient_pk: String = str(letter.get("recipient_pubkey", letter.get("to_pubkey", "")))
	var created_at: int = int(letter.get("created_at", letter.get("ts", 0)))
	var subject: String = str(letter.get("subject", ""))
	var body: String = str(letter.get("body", letter.get("content", "")))
	var letter_id: String = str(letter.get("letter_id", letter.get("id", "")))
	var idempotency_key: String = str(letter.get("idempotency_key", letter_id))

	var tags: Array = []
	if recipient_pk.length() > 0:
		tags.append(["p", recipient_pk])
	if subject.length() > 0:
		tags.append(["subject", subject])
	if idempotency_key.length() > 0:
		tags.append(["idempotency-key", idempotency_key])

	var payload_obj := {
		"letter_id": letter_id,
		"subject": subject,
		"body": body,
		"attachments": letter.get("attachments", []),
		"coins": max(0, int(letter.get("coins", 0))),
		"burn_bps": BURN_BPS,
		"migrated_from_kind": int(letter.get("kind", KIND_LEGACY_LETTER)),
		"open_ruling_flag": OPEN_RULING_LETTERS_PLAINTEXT,
	}

	var rumor := {
		"kind": KIND_RUMOR,
		"pubkey": sender_pk,
		"created_at": created_at,
		"tags": tags,
		"content": JSON.stringify(payload_obj),
	}

	var validation: Dictionary = validate_rumor_shape(rumor)
	return {
		"ok": validation["ok"],
		"rumor": rumor,
		"validation": validation,
		"migration_note": "Plaintext kind:30078 adapted to unsigned kind:14 rumor shape; host layer must encrypt into kind:13 seal and kind:1059 gift wrap.",
		"open_ruling_flag": OPEN_RULING_LETTERS_PLAINTEXT,
	}


func _has_applied_id(key: String) -> bool:
	return _applied_id_set.has(key)


func _record_applied_id(key: String) -> void:
	if key.length() == 0 or _applied_id_set.has(key):
		return
	if _applied_ids.size() >= MAX_APPLIED_IDS:
		var oldest: String = str(_applied_ids.pop_front())
		_applied_id_set.erase(oldest)
	_applied_ids.append(key)
	_applied_id_set[key] = true


func create_escrow(
	escrow_id: String,
	sender_pubkey: String,
	recipient_pubkey: String,
	payload: Dictionary,
	expires_at: int,
	idempotency_key: String
) -> Dictionary:
	if escrow_id.strip_edges().length() == 0:
		return {"ok": false, "error": "escrow_id must be non-empty"}
	if idempotency_key.strip_edges().length() == 0:
		return {"ok": false, "error": "idempotency_key must be non-empty"}
	if not _is_hex_64(sender_pubkey) or not _is_hex_64(recipient_pubkey):
		return {"ok": false, "error": "sender_pubkey and recipient_pubkey must be 64-char hex"}

	if _has_applied_id(idempotency_key):
		if _escrows.has(escrow_id):
			return {
				"ok": true,
				"deduped": true,
				"escrow": (_escrows[escrow_id] as Dictionary).duplicate(true),
			}
		return {"ok": true, "deduped": true, "error": "idempotency_key already applied"}

	if _escrows.has(escrow_id):
		return {"ok": false, "error": "escrow_id already exists"}

	var coins: int = max(0, int(payload.get("coins", 0)))
	var items: Array = []
	if typeof(payload.get("items", [])) == TYPE_ARRAY:
		items = (payload.get("items", []) as Array).duplicate(true)

	var record := {
		"escrow_id": escrow_id,
		"sender_pubkey": sender_pubkey,
		"recipient_pubkey": recipient_pubkey,
		"state": STATE_LOCKED,
		"coins": coins,
		"items": items,
		"burned_coins": 0,
		"burned_items": 0,
		"burn_bps": BURN_BPS,
		"expires_at": expires_at,
		"create_key": idempotency_key,
		"resolve_key": "",
		"resolved_at": 0,
		"resolution_reason": "",
	}

	_escrows[escrow_id] = record
	_record_applied_id(idempotency_key)
	return {
		"ok": true,
		"deduped": false,
		"escrow": record.duplicate(true),
	}


func transition_escrow(
	escrow_id: String,
	target_state: String,
	idempotency_key: String,
	now_ts: int = 0
) -> Dictionary:
	if not _escrows.has(escrow_id):
		return {"ok": false, "error": "escrow not found"}
	if idempotency_key.strip_edges().length() == 0:
		return {"ok": false, "error": "idempotency_key must be non-empty"}

	var record: Dictionary = _escrows[escrow_id]
	if _has_applied_id(idempotency_key):
		return {
			"ok": true,
			"deduped": true,
			"state": str(record["state"]),
			"burned_coins": 0,
			"burned_items": 0,
			"escrow": record.duplicate(true),
		}

	if str(record["state"]) != STATE_LOCKED:
		return {
			"ok": false,
			"error": "escrow already finalized in state: " + str(record["state"]),
			"state": str(record["state"]),
		}

	var effective_target: String = target_state
	var reason: String = "manual_" + target_state
	var expires_at: int = int(record.get("expires_at", 0))
	if expires_at > 0 and now_ts >= expires_at and target_state == STATE_CLAIMED:
		# Expired escrows MUST return cleanly to sender — zero burned coins/items.
		effective_target = STATE_RETURNED
		reason = "expired_auto_return_no_burn"

	if effective_target != STATE_CLAIMED and effective_target != STATE_RETURNED:
		return {"ok": false, "error": "invalid target_state: " + effective_target}

	record["state"] = effective_target
	record["resolve_key"] = idempotency_key
	record["resolved_at"] = now_ts
	record["resolution_reason"] = reason
	record["burned_coins"] = 0
	record["burned_items"] = 0
	record["burn_bps"] = BURN_BPS
	_escrows[escrow_id] = record
	_record_applied_id(idempotency_key)

	return {
		"ok": true,
		"deduped": false,
		"state": effective_target,
		"reason": reason,
		"burned_coins": 0,
		"burned_items": 0,
		"escrow": record.duplicate(true),
	}


func get_escrow(escrow_id: String) -> Dictionary:
	if not _escrows.has(escrow_id):
		return {}
	return (_escrows[escrow_id] as Dictionary).duplicate(true)


func to_dict() -> Dictionary:
	var escrows_copy: Dictionary = {}
	for k in _escrows.keys():
		escrows_copy[k] = (_escrows[k] as Dictionary).duplicate(true)
	return {
		"schema_version": SCHEMA_VERSION,
		"director_enabled": _director_enabled,
		"escrows": escrows_copy,
		"applied_ids": _applied_ids.duplicate(true),
		"open_ruling_flags": [OPEN_RULING_LETTERS_PLAINTEXT],
	}


static func from_dict(data: Dictionary):
	var script_res = load("res://scripts/letters_nip17_design.gd")
	var inst = script_res.new()
	inst._director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	var raw_escrows: Variant = data.get("escrows", {})
	if typeof(raw_escrows) == TYPE_DICTIONARY:
		var ed: Dictionary = raw_escrows
		for k in ed.keys():
			if typeof(ed[k]) == TYPE_DICTIONARY:
				inst._escrows[str(k)] = (ed[k] as Dictionary).duplicate(true)
	var raw_ids: Variant = data.get("applied_ids", [])
	if typeof(raw_ids) == TYPE_ARRAY:
		for rid in (raw_ids as Array):
			inst._record_applied_id(str(rid))
	return inst


static func selftest() -> Array:
	var results: Array = []
	var script_res = load("res://scripts/letters_nip17_design.gd")
	var inst = script_res.new()

	var sender_pk: String = "a".repeat(64)
	var recip_pk: String = "b".repeat(64)
	var ephem_pk: String = "c".repeat(64)
	var now_ts: int = 1766200000

	# 1. Valid rumor built from legacy kind:30078 letter
	var legacy := {
		"kind": KIND_LEGACY_LETTER,
		"letter_id": "ltr-001",
		"from_pubkey": sender_pk,
		"to_pubkey": recip_pk,
		"created_at": now_ts - 60,
		"subject": "Parcel",
		"body": "Meet at the south dock.",
		"coins": 50,
		"attachments": [{"item": "wheat_bundle", "qty": 3}],
		"idempotency_key": "idem-ltr-001",
	}
	var mig = inst.build_rumor_from_letter(legacy)
	results.append({
		"name": "migration_builds_valid_rumor",
		"ok": bool(mig.get("ok", false)) and int(mig["rumor"]["kind"]) == KIND_RUMOR,
	})

	# 2. Signed rumor must fail validation
	var bad_rumor: Dictionary = (mig["rumor"] as Dictionary).duplicate(true)
	bad_rumor["sig"] = "d".repeat(128)
	var bad_rumor_res = inst.validate_rumor_shape(bad_rumor)
	results.append({
		"name": "signed_rumor_rejected",
		"ok": not bool(bad_rumor_res.get("ok", true)),
	})

	# 3. Seal validation (empty tags required)
	var seal := {
		"kind": KIND_SEAL,
		"pubkey": sender_pk,
		"created_at": now_ts - 3600,
		"tags": [],
		"content": "nip44_ciphertext_placeholder",
		"sig": "placeholder_sig_relay_layer",
	}
	var seal_res = inst.validate_seal_shape(seal)
	results.append({
		"name": "valid_seal_accepted",
		"ok": bool(seal_res.get("ok", false)),
	})

	# 4. Gift wrap validation (ephemeral pubkey + jittered created_at)
	var wrap := {
		"kind": KIND_GIFT_WRAP,
		"pubkey": ephem_pk,
		"created_at": now_ts - 7200,
		"tags": [["p", recip_pk]],
		"content": "nip44_wrapped_seal_placeholder",
		"sig": "placeholder_ephem_sig_relay_layer",
	}
	var wrap_res = inst.validate_gift_wrap_shape(wrap, {
		"sender_pubkey": sender_pk,
		"now_ts": now_ts,
	})
	results.append({
		"name": "valid_gift_wrap_accepted",
		"ok": bool(wrap_res.get("ok", false)),
	})

	# 5. Gift wrap reusing sender pubkey must fail
	var bad_wrap: Dictionary = wrap.duplicate(true)
	bad_wrap["pubkey"] = sender_pk
	var bad_wrap_res = inst.validate_gift_wrap_shape(bad_wrap, {
		"sender_pubkey": sender_pk,
		"now_ts": now_ts,
	})
	results.append({
		"name": "gift_wrap_sender_key_reuse_rejected",
		"ok": not bool(bad_wrap_res.get("ok", true)),
	})

	# 6. Escrow exactly-once + expiry auto-return with zero burn
	var esc_create = inst.create_escrow(
		"esc-001",
		sender_pk,
		recip_pk,
		{"coins": 100, "items": [{"item": "iron_ingot", "qty": 2}]},
		now_ts + 1000,
		"idem-create-001"
	)
	var esc_claim = inst.transition_escrow("esc-001", STATE_CLAIMED, "idem-claim-001", now_ts + 10)
	var esc_dup = inst.transition_escrow("esc-001", STATE_RETURNED, "idem-claim-001", now_ts + 20)
	var esc_double = inst.transition_escrow("esc-001", STATE_RETURNED, "idem-ret-002", now_ts + 30)
	results.append({
		"name": "escrow_exactly_once_claim",
		"ok": bool(esc_create.get("ok", false))
			and str(esc_claim.get("state", "")) == STATE_CLAIMED
			and bool(esc_dup.get("deduped", false))
			and not bool(esc_double.get("ok", true))
			and int(esc_claim.get("burned_coins", -1)) == 0,
	})

	# 7. Expired claim auto-returns without burning
	var esc_exp_create = inst.create_escrow(
		"esc-002", sender_pk, recip_pk, {"coins": 40, "items": []}, now_ts + 50, "idem-create-002"
	)
	var esc_exp = inst.transition_escrow("esc-002", STATE_CLAIMED, "idem-claim-002", now_ts + 60)
	results.append({
		"name": "expired_escrow_returns_zero_burn",
		"ok": bool(esc_exp_create.get("ok", false))
			and str(esc_exp.get("state", "")) == STATE_RETURNED
			and int(esc_exp.get("burned_coins", -1)) == 0
			and int(esc_exp.get("burned_items", -1)) == 0,
	})

	# 8. Serialization roundtrip
	var snap: Dictionary = inst.to_dict()
	var restored = script_res.from_dict(snap)
	results.append({
		"name": "roundtrip_serialization",
		"ok": str(restored.get_escrow("esc-001").get("state", "")) == STATE_CLAIMED,
	})

	# 9. Divergence flags present & Director default OFF
	var meta: Dictionary = inst.get_module_metadata()
	results.append({
		"name": "metadata_flags_and_director_off",
		"ok": (not bool(meta.get("director_default_enabled", true)))
			and (meta.get("open_ruling_flags", []) as Array).has(OPEN_RULING_LETTERS_PLAINTEXT)
			and (not bool(meta.get("contains_private_keys", true))),
	})

	var failures: Array = []
	for r in results:
		if not bool(r.get("pass", r.get("ok", false))):
			failures.append("letters_nip17_design: " + str(r.get("name", "?")) + " " + str(r.get("detail", "")))
	return failures
