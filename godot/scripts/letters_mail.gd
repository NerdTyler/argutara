class_name LettersMail
extends RefCounted
## Standalone Argutara in-game letters & mail module (Round 4, Lane 2: letters-mail).
## License: MIT / clean-room only.
##
## Features:
## - Player-to-player and faction/official letters with wax seal tiers and threading.
## - Lossless escrow for enclosed coins and items (never burned or deleted).
## - Strict postage routing: named postal/faction treasury only, or 0 in wilderness.
## - Plugin ruling (Tyler, copy Argutus plugins exactly): mail is NIP-17
##   gift-wrapped, NEVER plaintext on a relay. Public kind:30078 export is
##   metadata-only (no subject/body/sender/recipient/enclosure amounts);
##   build_gift_wrap_shape() emits the kind 14/13/1059 shapes from
##   docs/LETTERS_NIP17_DESIGN.md for the host layer to encrypt/sign
##   (no cryptographic keys or signing inside this module).
## - Two-channel diplomacy law + R61-R66 (PLUGIN_SCOPE.md section 11): instant
##   diplomacy untouched/untaxed/ungated; hand-carried letter form earns
##   the bonus package; pouch/guaranteed delivery earns zero bonuses.
## - LWW conflict resolution (seq > ts > node_id > id) and bounded dedup cursor
##   (MAX_APPLIED_IDS := 8192).
## - Pure in-memory, JSON-safe persistence via to_dict() / from_dict().
## - Controller & KBM UI snapshot builder via build_mailbox_ui_snapshot().
## - Director auto-run defaults to false (manual/explicit tick only).

const KIND_MAIL_EVENT: int = 30078
const TAG_D: String = "argutara-mail"
const TAG_T: String = "argutus-fed"
const MAX_APPLIED_IDS: int = 8192

const VALID_NODE_IDS: Array = ["argutara", "vanilla", "hybrid"]
const VALID_RECIPIENT_TYPES: Array = ["player", "faction"]
const VALID_SEAL_TYPES: Array = ["none", "wax_common", "wax_faction", "wax_royal"]
const VALID_STATUSES: Array = ["queued", "delivered", "read", "claimed", "returned", "archived"]

const DEFAULT_POSTAGE_FEES: Dictionary = {
	"none": 1,
	"wax_common": 3,
	"wax_faction": 5,
	"wax_royal": 12,
}

const SEAL_DISPLAY_NAMES: Dictionary = {
	"none": "Unsealed Parchment",
	"wax_common": "Ashen Tallows Seal",
	"wax_faction": "Harrowpost Guild Seal",
	"wax_royal": "Ironcrown Signet Wax",
}

# Plugin mail expiry: 30 days (PLUGIN_SCOPE.md sections 3/11 R63; was 7).
const DEFAULT_EXPIRE_SECONDS: int = 2592000
const KIND_RUMOR: int = 14
const KIND_SEAL: int = 13
const KIND_GIFT_WRAP: int = 1059
const DECOY_CAP_PER_DISPATCH: int = 3
const VALID_CHANNELS: Array = ["instant", "letter", "pouch"]
const VALID_SEAL_STATES: Array = ["none", "intact", "broken", "forged"]
# R64: alliance ratification is a Tier 2 instrument.
const ALLIANCE_RATIFICATION_ACTS: Array = ["alliance_ratification", "ratify_alliance"]
const MAX_SUBJECT_LEN: int = 120
const MAX_BODY_LEN: int = 4000
const MAX_ENCLOSED_ITEMS: int = 12
const MAX_EVENT_LOG: int = 256

var node_id: String = "argutara"
var instance_id: String = "world-main"
var director_auto_run: bool = false

var _letters: Dictionary = {}
var _escrow: Dictionary = {}
var _treasury_ledger: Dictionary = {}
var _applied_ids: Array = []
var _applied_id_set: Dictionary = {}
var _lww_cursors: Dictionary = {}
var _event_log: Array = []
var _seq: int = 0
var _last_event_id: String = ""
var _next_letter_num: int = 1


func _init(p_node_id: String = "argutara", p_instance_id: String = "world-main") -> void:
	node_id = p_node_id if VALID_NODE_IDS.has(p_node_id) else "argutara"
	instance_id = p_instance_id if p_instance_id.strip_edges() != "" else "world-main"
	director_auto_run = false


# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

func _now_ts(override_ts: int = -1) -> int:
	if override_ts >= 0:
		return override_ts
	return int(Time.get_unix_time_from_system())


func _next_seq() -> int:
	_seq += 1
	return _seq


func _gen_letter_id(ts: int) -> String:
	var lid: String = "ltr_%s_%d_%d" % [node_id, ts, _next_letter_num]
	_next_letter_num += 1
	return lid


func _gen_idem_key(prefix: String, letter_id: String, seq_num: int) -> String:
	return "%s:%s:%s:%d" % [node_id, prefix, letter_id, seq_num]


func _is_applied(idem_key: String) -> bool:
	if idem_key == "":
		return false
	return _applied_id_set.has(idem_key)


func _record_applied_id(idem_key: String) -> void:
	if idem_key == "" or _applied_id_set.has(idem_key):
		return
	_applied_ids.append(idem_key)
	_applied_id_set[idem_key] = true
	while _applied_ids.size() > MAX_APPLIED_IDS:
		var evicted: String = str(_applied_ids[0])
		_applied_ids.remove_at(0)
		_applied_id_set.erase(evicted)


func _sanitize_items(raw_items: Array) -> Array:
	var cleaned: Array = []
	for entry in raw_items:
		if not (entry is Dictionary):
			continue
		if cleaned.size() >= MAX_ENCLOSED_ITEMS:
			break
		var item_id: String = str(entry.get("item_id", "")).strip_edges()
		var qty: int = int(entry.get("qty", 1))
		if item_id == "" or qty <= 0:
			continue
		var item_name: String = str(entry.get("name", item_id)).strip_edges()
		var meta: Dictionary = {}
		if entry.has("metadata") and entry["metadata"] is Dictionary:
			meta = entry["metadata"].duplicate(true)
		cleaned.append({
			"item_id": item_id,
			"name": item_name,
			"qty": qty,
			"metadata": meta,
		})
	return cleaned


func _compute_postage(seal_type: String, treasury_recipient: String, explicit_fee: int = -1) -> int:
	if treasury_recipient.strip_edges() == "":
		# Wilderness / unchartered dispatch: strictly 0 postage so nothing is burned.
		return 0
	if explicit_fee >= 0:
		return explicit_fee
	return int(DEFAULT_POSTAGE_FEES.get(seal_type, 1))


func _route_postage_to_treasury(treasury_recipient: String, fee: int) -> void:
	if fee <= 0:
		return
	var target: String = treasury_recipient.strip_edges()
	if target == "":
		# Safety invariant: never accept non-zero postage without a named treasury.
		return
	var current: int = int(_treasury_ledger.get(target, 0))
	_treasury_ledger[target] = current + fee


func _make_cursor(seq_num: int, ts: int, p_node_id: String, ev_id: String) -> Dictionary:
	return {
		"seq": seq_num,
		"ts": ts,
		"node_id": p_node_id,
		"id": ev_id,
	}


func _compare_lww(incoming: Dictionary, existing: Dictionary) -> int:
	# Returns > 0 if incoming wins, < 0 if existing wins, 0 if identical.
	# Precedence: seq > ts > node_id > id
	var in_seq: int = int(incoming.get("seq", 0))
	var ex_seq: int = int(existing.get("seq", 0))
	if in_seq != ex_seq:
		return 1 if in_seq > ex_seq else -1

	var in_ts: int = int(incoming.get("ts", 0))
	var ex_ts: int = int(existing.get("ts", 0))
	if in_ts != ex_ts:
		return 1 if in_ts > ex_ts else -1

	var in_node: String = str(incoming.get("node_id", ""))
	var ex_node: String = str(existing.get("node_id", ""))
	if in_node != ex_node:
		return 1 if in_node > ex_node else -1

	var in_id: String = str(incoming.get("id", ""))
	var ex_id: String = str(existing.get("id", ""))
	if in_id != ex_id:
		return 1 if in_id > ex_id else -1

	return 0


func _append_event_log(envelope: Dictionary) -> void:
	_event_log.append(envelope.duplicate(true))
	while _event_log.size() > MAX_EVENT_LOG:
		_event_log.remove_at(0)


func _public_metadata(letter: Dictionary) -> Dictionary:
	# The ONLY letter data allowed on a public kind:30078 event. No
	# subject/body, no sender/recipient, no enclosure amounts or items,
	# no act/channel/decoy/carrier detail (a public decoy flag would
	# defeat the decoy). Content travels NIP-17 gift-wrapped only.
	return {
		"metadata_only": true,
		"letter_id": str(letter.get("letter_id", "")),
		"status": str(letter.get("status", "queued")),
		"escrow_state": str(letter.get("escrow_state", "none")),
		"has_enclosures": str(letter.get("escrow_state", "none")) == "held",
		"recipient_type": str(letter.get("recipient_type", "player")),
		"created_ts": int(letter.get("created_ts", 0)),
		"updated_ts": int(letter.get("updated_ts", 0)),
		"expires_ts": int(letter.get("expires_ts", 0)),
		"delivered_ts": int(letter.get("delivered_ts", 0)),
		"return_reason": str(letter.get("return_reason", "")),
	}


func _build_envelope(letter: Dictionary, event_type: String, idem_key: String, _actor_npub: String, ts: int, seq_num: int) -> Dictionary:
	var prev_id: String = _last_event_id
	var payload: Dictionary = {
		"seq": seq_num,
		"instance": instance_id,
		"ts": ts,
		"type": event_type,
		"prev": prev_id,
		"data": _public_metadata(letter),
	}
	# No actor-npub tag: sender identity is inside the gift wrap only.
	var tags: Array = [
		["d", TAG_D],
		["t", TAG_T],
		["node", node_id],
		["idempotency-key", idem_key],
	]
	_last_event_id = idem_key
	var envelope: Dictionary = {
		"kind": KIND_MAIL_EVENT,
		"tags": tags,
		"content": JSON.stringify(payload),
		"payload": payload,
		"envelope_type": "metadata_only",
		"transport": "public_metadata_only",
		"body_included": false,
		"node_id": node_id,
		"idempotency_key": idem_key,
	}
	return envelope


func _find_tag_value(tags: Array, key: String) -> String:
	for t in tags:
		if t is Array and t.size() >= 2 and str(t[0]) == key:
			return str(t[1])
	return ""


func _has_tag_pair(tags: Array, key: String, val: String) -> bool:
	for t in tags:
		if t is Array and t.size() >= 2 and str(t[0]) == key and str(t[1]) == val:
			return true
	return false


func _sum_item_entries(items: Array) -> int:
	var total: int = 0
	for entry in items:
		if entry is Dictionary:
			total += int(entry.get("qty", 0))
	return total


# ---------------------------------------------------------------------------
# Core Mail APIs (with strict idempotency & lossless escrow)
# ---------------------------------------------------------------------------

func send_letter(params: Dictionary) -> Dictionary:
	var sender_npub: String = str(params.get("sender_npub", "")).strip_edges()
	var recipient_id: String = str(params.get("recipient_id", "")).strip_edges()
	var recipient_type: String = str(params.get("recipient_type", "player")).strip_edges()
	var seal_type: String = str(params.get("seal_type", "none")).strip_edges()
	var subject: String = str(params.get("subject", "")).strip_edges()
	var body: String = str(params.get("body", ""))
	var treasury_recipient: String = str(params.get("treasury_recipient", "")).strip_edges()
	var enclosed_coins: int = int(params.get("enclosed_coins", 0))
	var raw_items: Array = params.get("enclosed_items", []) if params.get("enclosed_items", []) is Array else []
	var enclosed_items: Array = _sanitize_items(raw_items)
	var explicit_fee: int = int(params.get("postage_fee", -1)) if params.has("postage_fee") else -1
	var ts: int = _now_ts(int(params.get("ts", -1)))
	var expires_in: int = int(params.get("expires_in", DEFAULT_EXPIRE_SECONDS))
	var actor_npub: String = str(params.get("actor_npub", sender_npub)).strip_edges()
	var idem_key: String = str(params.get("idempotency_key", "")).strip_edges()
	# Two-channel law: "instant" diplomacy, hand-carried "letter", or
	# guaranteed "pouch" (R61). Plain mail defaults to letter form.
	var channel: String = str(params.get("channel", "letter")).strip_edges().to_lower()
	if channel == "guaranteed" or channel == "guaranteed_pouch":
		channel = "pouch"
	var act_kind: String = str(params.get("act_kind", "")).strip_edges().to_lower()
	var tier: int = int(params.get("tier", 0))
	if ALLIANCE_RATIFICATION_ACTS.has(act_kind):
		tier = 2  # R64, whatever tier the caller claimed.
	var carrier_id: String = str(params.get("carrier_id", "")).strip_edges()
	var declarer_faction: String = str(params.get("declarer_faction", "")).strip_edges()
	var dispatch_id: String = str(params.get("dispatch_id", "")).strip_edges()
	var is_decoy: bool = bool(params.get("is_decoy", false))
	var seal_state: String = str(params.get("seal_state", "")).strip_edges().to_lower()
	if seal_state == "":
		seal_state = "none" if seal_type == "none" else "intact"

	if sender_npub == "":
		return {"ok": false, "error": "missing_sender_npub"}
	if recipient_id == "":
		return {"ok": false, "error": "missing_recipient_id"}
	if not VALID_RECIPIENT_TYPES.has(recipient_type):
		return {"ok": false, "error": "invalid_recipient_type"}
	if not VALID_SEAL_TYPES.has(seal_type):
		return {"ok": false, "error": "invalid_seal_type"}
	if not VALID_CHANNELS.has(channel):
		return {"ok": false, "error": "invalid_channel"}
	if not VALID_SEAL_STATES.has(seal_state):
		return {"ok": false, "error": "invalid_seal_state"}
	if tier < 0:
		return {"ok": false, "error": "negative_tier"}
	if enclosed_coins < 0:
		return {"ok": false, "error": "negative_enclosed_coins"}
	if explicit_fee < -1:
		return {"ok": false, "error": "negative_postage_fee"}
	if subject.length() > MAX_SUBJECT_LEN:
		subject = subject.substr(0, MAX_SUBJECT_LEN)
	if body.length() > MAX_BODY_LEN:
		body = body.substr(0, MAX_BODY_LEN)

	# Enforce idempotency before allocating new IDs or routing postage.
	if idem_key != "" and _is_applied(idem_key):
		for lid in _letters.keys():
			var existing: Dictionary = _letters[lid]
			if str(existing.get("idempotency_key", "")) == idem_key:
				return {
					"ok": true,
					"duplicate": true,
					"letter_id": str(lid),
					"letter": existing.duplicate(true),
				}
		return {"ok": true, "duplicate": true, "idempotency_key": idem_key}

	var seq_num: int = _next_seq()
	var letter_id: String = str(params.get("letter_id", "")).strip_edges()
	if letter_id == "":
		letter_id = _gen_letter_id(ts)
	if _letters.has(letter_id):
		return {"ok": false, "error": "letter_id_exists", "letter_id": letter_id}

	if idem_key == "":
		idem_key = _gen_idem_key("send", letter_id, seq_num)

	if dispatch_id == "":
		dispatch_id = "dsp_" + letter_id
	if is_decoy:
		# R65: decoy cap 3 per dispatch.
		var decoys: int = 0
		for existing_id in _letters.keys():
			var existing_letter: Dictionary = _letters[existing_id]
			if str(existing_letter.get("dispatch_id", "")) == dispatch_id and bool(existing_letter.get("is_decoy", false)):
				decoys += 1
		if decoys >= DECOY_CAP_PER_DISPATCH:
			return {"ok": false, "error": "decoy_cap_exceeded", "dispatch_id": dispatch_id, "decoy_cap": DECOY_CAP_PER_DISPATCH}

	var thread_id: String = str(params.get("thread_id", "")).strip_edges()
	var reply_to_id: String = str(params.get("reply_to_id", "")).strip_edges()
	if thread_id == "":
		thread_id = "thr_" + letter_id

	# Instant diplomacy is untouched/untaxed/ungated: postage forced 0.
	var postage_fee: int = 0 if channel == "instant" else _compute_postage(seal_type, treasury_recipient, explicit_fee)
	if treasury_recipient != "" and postage_fee > 0:
		_route_postage_to_treasury(treasury_recipient, postage_fee)

	var has_enclosures: bool = enclosed_coins > 0 or enclosed_items.size() > 0
	var escrow_state: String = "held" if has_enclosures else "none"

	# R63: an undelivered Tier 0 act expires at 30 days, whatever
	# shorter expiry the caller asked for. Other tiers / plain mail
	# keep the caller's expiry (default also 30 days, section 3).
	if act_kind != "" and tier == 0:
		expires_in = DEFAULT_EXPIRE_SECONDS

	# Bonus package: only the hand-carried letter form of a diplomacy
	# act earns it. Instant earns none (untouched), pouch/guaranteed
	# earns ZERO (R61), a decoy carries no real act. Bonus contents/
	# amounts are not decided in PLUGIN_SCOPE.md - eligibility only.
	var bonus_state: String = "none"
	var bonus_void_reason: String = ""
	if act_kind != "" and channel == "letter" and not is_decoy:
		bonus_state = "eligible"
	# R66 at dispatch: broken seal voids bonus, never the act;
	# forged seal voids the act in full (and the bonus with it).
	var act_void: bool = false
	if seal_state == "broken" and bonus_state == "eligible":
		bonus_state = "void"
		bonus_void_reason = "broken_seal"
	elif seal_state == "forged":
		act_void = act_kind != ""
		if bonus_state == "eligible":
			bonus_state = "void"
			bonus_void_reason = "forged_seal"
	var act_state: String = "none"
	if act_kind != "":
		if act_void:
			act_state = "void"
		elif channel == "instant":
			act_state = "effective"
		else:
			act_state = "pending"

	if has_enclosures:
		_escrow[letter_id] = {
			"letter_id": letter_id,
			"status": "held",
			"sender_npub": sender_npub,
			"recipient_id": recipient_id,
			"recipient_type": recipient_type,
			"coins": enclosed_coins,
			"items": enclosed_items.duplicate(true),
			"treasury_recipient": treasury_recipient,
			"postage_fee": postage_fee,
			"settled_to": "",
			"settled_at": 0,
			"reason": "",
		}

	var letter: Dictionary = {
		"letter_id": letter_id,
		"sender_npub": sender_npub,
		"recipient_id": recipient_id,
		"recipient_type": recipient_type,
		"subject": subject,
		"body": body,
		"thread_id": thread_id,
		"reply_to_id": reply_to_id,
		"seal_type": seal_type,
		"enclosed_coins": enclosed_coins,
		"enclosed_items": enclosed_items.duplicate(true),
		"treasury_recipient": treasury_recipient,
		"postage_fee": postage_fee,
		"status": "delivered" if channel == "instant" else "queued",
		"escrow_state": escrow_state,
		"channel": channel,
		"act_kind": act_kind,
		"tier": tier,
		"carrier_id": carrier_id,
		"declarer_faction": declarer_faction,
		"dispatch_id": dispatch_id,
		"is_decoy": is_decoy,
		"seal_state": seal_state,
		"bonus_eligible": bonus_state == "eligible",
		"bonus_state": bonus_state,
		"bonus_void_reason": bonus_void_reason,
		"act_state": act_state,
		"act_void": act_void,
		"created_ts": ts,
		"updated_ts": ts,
		"expires_ts": ts + max(0, expires_in),
		"delivered_ts": ts if channel == "instant" else 0,
		"read_ts": 0,
		"claimed_ts": 0,
		"returned_ts": 0,
		"archived_ts": 0,
		"return_reason": "",
		"node_id": node_id,
		"seq": seq_num,
		"actor_npub": actor_npub,
		"idempotency_key": idem_key,
	}

	_letters[letter_id] = letter
	_lww_cursors[letter_id] = _make_cursor(seq_num, ts, node_id, idem_key)
	_record_applied_id(idem_key)

	var envelope: Dictionary = _build_envelope(letter, "mail.sent", idem_key, actor_npub, ts, seq_num)
	_append_event_log(envelope)

	return {
		"ok": true,
		"duplicate": false,
		"letter_id": letter_id,
		"postage_fee": postage_fee,
		"treasury_recipient": treasury_recipient,
		"escrow_state": escrow_state,
		"letter": letter.duplicate(true),
		"event": envelope,
	}


func deliver_letter(letter_id: String, actor_npub: String = "", idempotency_key: String = "", ts: int = -1) -> Dictionary:
	if not _letters.has(letter_id):
		return {"ok": false, "error": "letter_not_found"}
	if idempotency_key != "" and _is_applied(idempotency_key):
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "letter": _letters[letter_id].duplicate(true)}

	var letter: Dictionary = _letters[letter_id]
	var status: String = str(letter.get("status", ""))
	if status == "delivered":
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "letter": letter.duplicate(true)}
	if status != "queued":
		return {"ok": false, "error": "cannot_deliver_status_" + status}

	var now: int = _now_ts(ts)
	var seq_num: int = _next_seq()
	var actor: String = actor_npub.strip_edges() if actor_npub.strip_edges() != "" else node_id
	var idem: String = idempotency_key.strip_edges() if idempotency_key.strip_edges() != "" else _gen_idem_key("deliver", letter_id, seq_num)

	letter["status"] = "delivered"
	letter["delivered_ts"] = now
	# Hand-carried act takes effect on delivery unless void (R66
	# forged seal). Bonus stays eligible for the integrator to pay;
	# this module never mints bonus contents.
	if str(letter.get("act_kind", "")) != "" and not bool(letter.get("act_void", false)):
		letter["act_state"] = "effective"
	letter["updated_ts"] = now
	letter["seq"] = seq_num
	letter["actor_npub"] = actor
	letter["idempotency_key"] = idem

	_letters[letter_id] = letter
	_lww_cursors[letter_id] = _make_cursor(seq_num, now, node_id, idem)
	_record_applied_id(idem)

	var envelope: Dictionary = _build_envelope(letter, "mail.delivered", idem, actor, now, seq_num)
	_append_event_log(envelope)
	return {"ok": true, "duplicate": false, "letter_id": letter_id, "letter": letter.duplicate(true), "event": envelope}


func mark_read(letter_id: String, actor_npub: String = "", idempotency_key: String = "", ts: int = -1) -> Dictionary:
	if not _letters.has(letter_id):
		return {"ok": false, "error": "letter_not_found"}
	if idempotency_key != "" and _is_applied(idempotency_key):
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "letter": _letters[letter_id].duplicate(true)}

	var letter: Dictionary = _letters[letter_id]
	var status: String = str(letter.get("status", ""))
	if status == "read":
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "letter": letter.duplicate(true)}
	if status == "returned" or status == "archived":
		return {"ok": false, "error": "cannot_read_status_" + status}

	var now: int = _now_ts(ts)
	var seq_num: int = _next_seq()
	var actor: String = actor_npub.strip_edges() if actor_npub.strip_edges() != "" else str(letter.get("recipient_id", ""))
	var idem: String = idempotency_key.strip_edges() if idempotency_key.strip_edges() != "" else _gen_idem_key("read", letter_id, seq_num)

	if int(letter.get("delivered_ts", 0)) == 0:
		letter["delivered_ts"] = now
	# Preserve "claimed" status if enclosures were already claimed before reading.
	if status != "claimed":
		letter["status"] = "read"
	letter["read_ts"] = now
	letter["updated_ts"] = now
	letter["seq"] = seq_num
	letter["actor_npub"] = actor
	letter["idempotency_key"] = idem

	_letters[letter_id] = letter
	_lww_cursors[letter_id] = _make_cursor(seq_num, now, node_id, idem)
	_record_applied_id(idem)

	var envelope: Dictionary = _build_envelope(letter, "mail.read", idem, actor, now, seq_num)
	_append_event_log(envelope)
	return {"ok": true, "duplicate": false, "letter_id": letter_id, "letter": letter.duplicate(true), "event": envelope}


func reply_to_letter(original_letter_id: String, params: Dictionary) -> Dictionary:
	if not _letters.has(original_letter_id):
		return {"ok": false, "error": "original_letter_not_found"}

	var orig: Dictionary = _letters[original_letter_id]
	var reply_params: Dictionary = params.duplicate(true)
	reply_params["thread_id"] = str(orig.get("thread_id", "thr_" + original_letter_id))
	reply_params["reply_to_id"] = original_letter_id
	if not reply_params.has("recipient_id") or str(reply_params.get("recipient_id", "")).strip_edges() == "":
		reply_params["recipient_id"] = str(orig.get("sender_npub", ""))
	if not reply_params.has("recipient_type"):
		reply_params["recipient_type"] = "player"
	if not reply_params.has("subject") or str(reply_params.get("subject", "")).strip_edges() == "":
		var orig_subj: String = str(orig.get("subject", ""))
		reply_params["subject"] = orig_subj if orig_subj.begins_with("Re: ") else "Re: " + orig_subj
	return send_letter(reply_params)


func claim_enclosures(letter_id: String, claimer_id: String, idempotency_key: String = "", ts: int = -1, authorized_recipients: Array = []) -> Dictionary:
	if not _letters.has(letter_id):
		return {"ok": false, "error": "letter_not_found"}
	if idempotency_key != "" and _is_applied(idempotency_key):
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "claimed_coins": 0, "claimed_items": []}

	var letter: Dictionary = _letters[letter_id]
	var claimer: String = claimer_id.strip_edges()
	var recipient_id: String = str(letter.get("recipient_id", ""))
	var recipient_type: String = str(letter.get("recipient_type", "player"))

	var allowed: bool = (claimer == recipient_id)
	if not allowed and recipient_type == "faction" and authorized_recipients.has(claimer):
		allowed = true
	if not allowed:
		return {"ok": false, "error": "unauthorized_claimer"}

	var escrow_state: String = str(letter.get("escrow_state", "none"))
	if escrow_state == "claimed":
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "claimed_coins": 0, "claimed_items": []}
	if escrow_state == "returned":
		return {"ok": false, "error": "enclosures_already_returned"}
	if escrow_state != "held" or not _escrow.has(letter_id):
		return {"ok": false, "error": "no_held_enclosures"}

	var esc: Dictionary = _escrow[letter_id]
	if str(esc.get("status", "")) != "held":
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "claimed_coins": 0, "claimed_items": []}

	var now: int = _now_ts(ts)
	var seq_num: int = _next_seq()
	var idem: String = idempotency_key.strip_edges() if idempotency_key.strip_edges() != "" else _gen_idem_key("claim", letter_id, seq_num)

	var claimed_coins: int = int(esc.get("coins", 0))
	var claimed_items: Array = esc.get("items", []).duplicate(true)

	esc["status"] = "claimed"
	esc["settled_to"] = claimer
	esc["settled_at"] = now
	esc["reason"] = "claimed_by_recipient"
	_escrow[letter_id] = esc

	letter["status"] = "claimed"
	letter["escrow_state"] = "claimed"
	letter["claimed_ts"] = now
	if int(letter.get("delivered_ts", 0)) == 0:
		letter["delivered_ts"] = now
	letter["updated_ts"] = now
	letter["seq"] = seq_num
	letter["actor_npub"] = claimer
	letter["idempotency_key"] = idem

	_letters[letter_id] = letter
	_lww_cursors[letter_id] = _make_cursor(seq_num, now, node_id, idem)
	_record_applied_id(idem)

	var envelope: Dictionary = _build_envelope(letter, "mail.claimed", idem, claimer, now, seq_num)
	_append_event_log(envelope)

	return {
		"ok": true,
		"duplicate": false,
		"letter_id": letter_id,
		"claimed_by": claimer,
		"claimed_coins": claimed_coins,
		"claimed_items": claimed_items,
		"letter": letter.duplicate(true),
		"event": envelope,
	}


func return_to_sender(letter_id: String, reason: String = "returned", actor_npub: String = "", idempotency_key: String = "", ts: int = -1) -> Dictionary:
	if not _letters.has(letter_id):
		return {"ok": false, "error": "letter_not_found"}
	if idempotency_key != "" and _is_applied(idempotency_key):
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "returned_coins": 0, "returned_items": []}

	var letter: Dictionary = _letters[letter_id]
	var status: String = str(letter.get("status", ""))
	if status == "returned":
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "returned_coins": 0, "returned_items": []}
	if status == "claimed":
		return {"ok": false, "error": "cannot_return_claimed_letter"}
	if status == "archived":
		return {"ok": false, "error": "cannot_return_archived_letter"}

	var now: int = _now_ts(ts)
	var seq_num: int = _next_seq()
	var sender: String = str(letter.get("sender_npub", ""))
	var actor: String = actor_npub.strip_edges() if actor_npub.strip_edges() != "" else node_id
	var idem: String = idempotency_key.strip_edges() if idempotency_key.strip_edges() != "" else _gen_idem_key("return", letter_id, seq_num)
	var clean_reason: String = reason.strip_edges() if reason.strip_edges() != "" else "returned"

	var returned_coins: int = 0
	var returned_items: Array = []

	if _escrow.has(letter_id):
		var esc: Dictionary = _escrow[letter_id]
		if str(esc.get("status", "")) == "held":
			# Lossless escrow recovery: return 100% of enclosed coins & items to sender.
			returned_coins = int(esc.get("coins", 0))
			returned_items = esc.get("items", []).duplicate(true)
			esc["status"] = "returned"
			esc["settled_to"] = sender
			esc["settled_at"] = now
			esc["reason"] = clean_reason
			_escrow[letter_id] = esc
			letter["escrow_state"] = "returned"

	if not _escrow.has(letter_id) and str(letter.get("escrow_state", "none")) == "held":
		# Metadata-only shell: nothing held locally to return.
		letter["escrow_state"] = "returned"
	letter["status"] = "returned"
	letter["return_reason"] = clean_reason
	letter["returned_ts"] = now
	letter["updated_ts"] = now
	letter["seq"] = seq_num
	letter["actor_npub"] = actor
	letter["idempotency_key"] = idem

	_letters[letter_id] = letter
	_lww_cursors[letter_id] = _make_cursor(seq_num, now, node_id, idem)
	_record_applied_id(idem)

	var envelope: Dictionary = _build_envelope(letter, "mail.returned", idem, actor, now, seq_num)
	_append_event_log(envelope)

	return {
		"ok": true,
		"duplicate": false,
		"letter_id": letter_id,
		"returned_to": sender,
		"reason": clean_reason,
		"returned_coins": returned_coins,
		"returned_items": returned_items,
		"letter": letter.duplicate(true),
		"event": envelope,
	}


func process_expired_letters(now_ts: int = -1) -> Array:
	# Explicit tick only — director_auto_run defaults to false.
	var now: int = _now_ts(now_ts)
	var results: Array = []
	var ids: Array = _letters.keys()
	ids.sort()
	for lid in ids:
		var letter: Dictionary = _letters[lid]
		var status: String = str(letter.get("status", ""))
		if str(letter.get("act_kind", "")) != "":
			# R63 is undelivered expiry: a delivered act is effective
			# and does not expire back. Plain unclaimed mail below
			# still expires at 30 days (section 3).
			if status != "queued":
				continue
		elif status != "queued" and status != "delivered":
			continue
		var expires_ts: int = int(letter.get("expires_ts", 0))
		if expires_ts > 0 and now >= expires_ts:
			results.append(return_to_sender(str(lid), "expired", node_id, "", now))
	return results


func archive_letter(letter_id: String, actor_npub: String = "", idempotency_key: String = "", ts: int = -1) -> Dictionary:
	if not _letters.has(letter_id):
		return {"ok": false, "error": "letter_not_found"}
	if idempotency_key != "" and _is_applied(idempotency_key):
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "letter": _letters[letter_id].duplicate(true)}

	var letter: Dictionary = _letters[letter_id]
	var status: String = str(letter.get("status", ""))
	if status == "archived":
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "letter": letter.duplicate(true)}
	if str(letter.get("escrow_state", "none")) == "held":
		# Prevent hiding unrecovered coins/items inside the archive.
		return {"ok": false, "error": "escrow_still_held"}

	var now: int = _now_ts(ts)
	var seq_num: int = _next_seq()
	var actor: String = actor_npub.strip_edges() if actor_npub.strip_edges() != "" else str(letter.get("recipient_id", ""))
	var idem: String = idempotency_key.strip_edges() if idempotency_key.strip_edges() != "" else _gen_idem_key("archive", letter_id, seq_num)

	letter["status"] = "archived"
	letter["archived_ts"] = now
	letter["updated_ts"] = now
	letter["seq"] = seq_num
	letter["actor_npub"] = actor
	letter["idempotency_key"] = idem

	_letters[letter_id] = letter
	_lww_cursors[letter_id] = _make_cursor(seq_num, now, node_id, idem)
	_record_applied_id(idem)

	var envelope: Dictionary = _build_envelope(letter, "mail.archived", idem, actor, now, seq_num)
	_append_event_log(envelope)
	return {"ok": true, "duplicate": false, "letter_id": letter_id, "letter": letter.duplicate(true), "event": envelope}


# ---------------------------------------------------------------------------
# Diplomacy letter law reports (R62/R66)
# ---------------------------------------------------------------------------

func _touch_letter(letter: Dictionary, event_type: String, actor: String, ts: int) -> Dictionary:
	var seq_num: int = _next_seq()
	var idem: String = _gen_idem_key(event_type, str(letter.get("letter_id", "")), seq_num)
	letter["updated_ts"] = ts
	letter["seq"] = seq_num
	letter["actor_npub"] = actor
	letter["idempotency_key"] = idem
	_letters[str(letter.get("letter_id", ""))] = letter
	_lww_cursors[str(letter.get("letter_id", ""))] = _make_cursor(seq_num, ts, node_id, idem)
	_record_applied_id(idem)
	var envelope: Dictionary = _build_envelope(letter, event_type, idem, actor, ts, seq_num)
	_append_event_log(envelope)
	return envelope


func report_seal(letter_id: String, new_seal_state: String, actor_npub: String = "", ts: int = -1) -> Dictionary:
	# R66: broken seal voids the bonus, never the act; forged seal
	# voids the act in full. Seal state only escalates.
	if not _letters.has(letter_id):
		return {"ok": false, "error": "letter_not_found"}
	var state: String = new_seal_state.strip_edges().to_lower()
	if state != "broken" and state != "forged":
		return {"ok": false, "error": "invalid_seal_state"}
	var letter: Dictionary = _letters[letter_id]
	var current: String = str(letter.get("seal_state", "intact"))
	if current == "forged" or (current == "broken" and state == "broken"):
		return {"ok": true, "duplicate": true, "letter_id": letter_id, "letter": letter.duplicate(true)}
	letter["seal_state"] = state
	if state == "broken":
		if str(letter.get("bonus_state", "none")) == "eligible":
			letter["bonus_state"] = "void"
			letter["bonus_eligible"] = false
			letter["bonus_void_reason"] = "broken_seal"
		# Act untouched.
	else:  # forged
		if str(letter.get("act_kind", "")) != "":
			letter["act_void"] = true
			letter["act_state"] = "void"
		if str(letter.get("bonus_state", "none")) == "eligible":
			letter["bonus_state"] = "void"
			letter["bonus_eligible"] = false
			letter["bonus_void_reason"] = "forged_seal"
	var envelope: Dictionary = _touch_letter(letter, "mail.seal_" + state, actor_npub.strip_edges() if actor_npub.strip_edges() != "" else node_id, _now_ts(ts))
	return {"ok": true, "duplicate": false, "letter_id": letter_id, "letter": letter.duplicate(true), "event": envelope}


func report_hostile_act(letter_id: String, actor_faction: String, actor_id: String = "", ts: int = -1) -> Dictionary:
	# R62: the carrier's private brawl does not void the bonus; only
	# hostile acts by the declarer faction do.
	if not _letters.has(letter_id):
		return {"ok": false, "error": "letter_not_found"}
	var letter: Dictionary = _letters[letter_id]
	var declarer: String = str(letter.get("declarer_faction", "")).strip_edges()
	var hostile_faction: String = actor_faction.strip_edges()
	var voided: bool = false
	if declarer != "" and hostile_faction == declarer and str(letter.get("bonus_state", "none")) == "eligible":
		letter["bonus_state"] = "void"
		letter["bonus_eligible"] = false
		letter["bonus_void_reason"] = "declarer_hostile_act"
		voided = true
		_touch_letter(letter, "mail.bonus_voided", actor_id.strip_edges() if actor_id.strip_edges() != "" else node_id, _now_ts(ts))
	return {
		"ok": true,
		"letter_id": letter_id,
		"bonus_voided": voided,
		"bonus_state": str(letter.get("bonus_state", "none")),
		"letter": letter.duplicate(true),
	}


func report_carrier_incident(letter_id: String, carrier_faction: String, carrier_id: String = "", ts: int = -1) -> Dictionary:
	# Named for the R62 case; same rule as report_hostile_act.
	return report_hostile_act(letter_id, carrier_faction, carrier_id, ts)


func build_gift_wrap_shape(letter_id: String, opts: Dictionary = {}) -> Dictionary:
	# NIP-17 shapes per docs/LETTERS_NIP17_DESIGN.md. The rumor holds
	# plaintext INSIDE the encryption boundary only: the host layer
	# must NIP-44 encrypt rumor -> kind 13 seal -> kind 1059 gift wrap
	# with an ephemeral key before anything reaches a relay. Nothing
	# returned here is publishable as-is.
	if not _letters.has(letter_id):
		return {"ok": false, "error": "letter_not_found"}
	var letter: Dictionary = _letters[letter_id]
	var sender_pk: String = str(opts.get("sender_pubkey", letter.get("sender_npub", ""))).strip_edges()
	var recipient_pk: String = str(opts.get("recipient_pubkey", letter.get("recipient_id", ""))).strip_edges()
	var created_at: int = int(opts.get("ts", letter.get("created_ts", 0)))
	if created_at <= 0:
		created_at = _now_ts()
	var rumor_tags: Array = []
	if recipient_pk != "":
		rumor_tags.append(["p", recipient_pk])
	if str(letter.get("subject", "")) != "":
		rumor_tags.append(["subject", str(letter.get("subject", ""))])
	rumor_tags.append(["idempotency-key", str(letter.get("idempotency_key", letter_id))])
	var rumor_content: Dictionary = {
		"letter_id": letter_id,
		"subject": str(letter.get("subject", "")),
		"body": str(letter.get("body", "")),
		"enclosed_coins": int(letter.get("enclosed_coins", 0)),
		"enclosed_items": (letter.get("enclosed_items", []) as Array).duplicate(true),
		"channel": str(letter.get("channel", "letter")),
		"act_kind": str(letter.get("act_kind", "")),
		"tier": int(letter.get("tier", 0)),
		"seal_type": str(letter.get("seal_type", "none")),
		"expires_ts": int(letter.get("expires_ts", 0)),
		"burn_bps": 0,
	}
	var warnings: Array = []
	if sender_pk.length() != 64 or recipient_pk.length() != 64:
		warnings.append("sender/recipient must be 64-char hex pubkeys before host sealing")
	return {
		"ok": true,
		"requires_host_crypto": true,
		"publishable": false,
		"warnings": warnings,
		"rumor": {
			"kind": KIND_RUMOR,
			"pubkey": sender_pk,
			"created_at": created_at,
			"tags": rumor_tags,
			"content": JSON.stringify(rumor_content),
			# Unsigned on purpose (no "sig" key): repudiable if leaked.
		},
		"seal_template": {
			"kind": KIND_SEAL,
			"pubkey": sender_pk,
			"created_at": created_at,
			"tags": [],
			"content": "<host-nip44-ciphertext-of-rumor>",
		},
		"gift_wrap_template": {
			"kind": KIND_GIFT_WRAP,
			"pubkey": str(opts.get("ephemeral_pubkey", "")).strip_edges(),
			"created_at": created_at,
			"tags": [["p", recipient_pk]] if recipient_pk != "" else [],
			"content": "<host-nip44-ciphertext-of-seal>",
		},
	}


# ---------------------------------------------------------------------------
# Queries, Filtering & UI Snapshot
# ---------------------------------------------------------------------------

func get_letter(letter_id: String) -> Dictionary:
	if not _letters.has(letter_id):
		return {}
	return _letters[letter_id].duplicate(true)


func get_escrow(letter_id: String) -> Dictionary:
	if not _escrow.has(letter_id):
		return {}
	return _escrow[letter_id].duplicate(true)


func get_treasury_balance(treasury_id: String) -> int:
	return int(_treasury_ledger.get(treasury_id.strip_edges(), 0))


func _sort_letters_desc(a: Dictionary, b: Dictionary) -> bool:
	var ta: int = int(a.get("updated_ts", 0))
	var tb: int = int(b.get("updated_ts", 0))
	if ta != tb:
		return ta > tb
	return str(a.get("letter_id", "")) > str(b.get("letter_id", ""))


func get_inbox(recipient_id: String, recipient_type: String = "", include_archived: bool = false) -> Array:
	var target_id: String = recipient_id.strip_edges()
	var target_type: String = recipient_type.strip_edges()
	var out: Array = []
	for lid in _letters.keys():
		var letter: Dictionary = _letters[lid]
		if str(letter.get("recipient_id", "")) != target_id:
			continue
		if target_type != "" and str(letter.get("recipient_type", "")) != target_type:
			continue
		var st: String = str(letter.get("status", ""))
		if not include_archived and st == "archived":
			continue
		if st == "returned":
			continue
		out.append(letter.duplicate(true))
	out.sort_custom(Callable(self, "_sort_letters_desc"))
	return out


func get_sent(sender_npub: String, include_archived: bool = false) -> Array:
	var target_sender: String = sender_npub.strip_edges()
	var out: Array = []
	for lid in _letters.keys():
		var letter: Dictionary = _letters[lid]
		if str(letter.get("sender_npub", "")) != target_sender:
			continue
		if not include_archived and str(letter.get("status", "")) == "archived":
			continue
		out.append(letter.duplicate(true))
	out.sort_custom(Callable(self, "_sort_letters_desc"))
	return out


func get_thread(thread_id: String) -> Array:
	var tid: String = thread_id.strip_edges()
	var out: Array = []
	for lid in _letters.keys():
		var letter: Dictionary = _letters[lid]
		if str(letter.get("thread_id", "")) == tid:
			out.append(letter.duplicate(true))
	out.sort_custom(Callable(self, "_sort_letters_asc"))
	return out


func _sort_letters_asc(a: Dictionary, b: Dictionary) -> bool:
	var ta: int = int(a.get("created_ts", 0))
	var tb: int = int(b.get("created_ts", 0))
	if ta != tb:
		return ta < tb
	return str(a.get("letter_id", "")) < str(b.get("letter_id", ""))


func get_unread_count(recipient_id: String, recipient_type: String = "") -> int:
	var inbox: Array = get_inbox(recipient_id, recipient_type, false)
	var count: int = 0
	for letter in inbox:
		var st: String = str(letter.get("status", ""))
		if st == "queued" or st == "delivered":
			count += 1
	return count


func audit_escrow_conservation() -> Dictionary:
	var held_coins: int = 0
	var claimed_coins: int = 0
	var returned_coins: int = 0
	var held_items: int = 0
	var claimed_items: int = 0
	var returned_items: int = 0

	for lid in _escrow.keys():
		var esc: Dictionary = _escrow[lid]
		var st: String = str(esc.get("status", ""))
		var c: int = int(esc.get("coins", 0))
		var ic: int = _sum_item_entries(esc.get("items", []))
		if st == "held":
			held_coins += c
			held_items += ic
		elif st == "claimed":
			claimed_coins += c
			claimed_items += ic
		elif st == "returned":
			returned_coins += c
			returned_items += ic

	var postage_total: int = 0
	for tid in _treasury_ledger.keys():
		postage_total += int(_treasury_ledger[tid])

	return {
		"held_coins": held_coins,
		"claimed_coins": claimed_coins,
		"returned_coins": returned_coins,
		"postage_treasury_coins": postage_total,
		"burned_coins": 0,
		"held_item_qty": held_items,
		"claimed_item_qty": claimed_items,
		"returned_item_qty": returned_items,
	}


func build_mailbox_ui_snapshot(viewer_id: String, recipient_type: String = "player", tab: String = "inbox", selected_letter_id: String = "") -> Dictionary:
	var active_tab: String = tab if ["inbox", "sent", "archive"].has(tab) else "inbox"
	var items: Array = []

	if active_tab == "inbox":
		items = get_inbox(viewer_id, recipient_type, false)
	elif active_tab == "sent":
		items = get_sent(viewer_id, false)
	else:
		for lid in _letters.keys():
			var l: Dictionary = _letters[lid]
			if str(l.get("status", "")) != "archived":
				continue
			if str(l.get("recipient_id", "")) == viewer_id or str(l.get("sender_npub", "")) == viewer_id:
				items.append(l.duplicate(true))
		items.sort_custom(Callable(self, "_sort_letters_desc"))

	var rows: Array = []
	var selected: Dictionary = {}
	for l in items:
		var lid: String = str(l.get("letter_id", ""))
		var seal: String = str(l.get("seal_type", "none"))
		var row: Dictionary = {
			"letter_id": lid,
			"subject": str(l.get("subject", "")),
			"sender_npub": str(l.get("sender_npub", "")),
			"recipient_id": str(l.get("recipient_id", "")),
			"status": str(l.get("status", "")),
			"seal_type": seal,
			"seal_label": str(SEAL_DISPLAY_NAMES.get(seal, "Unsealed Parchment")),
			"unread": str(l.get("status", "")) in ["queued", "delivered"],
			"has_enclosures": str(l.get("escrow_state", "none")) == "held",
			"enclosed_coins": int(l.get("enclosed_coins", 0)),
			"enclosed_item_count": (l.get("enclosed_items", []) as Array).size(),
			"escrow_state": str(l.get("escrow_state", "none")),
			"thread_id": str(l.get("thread_id", "")),
			"channel": str(l.get("channel", "letter")),
			"act_kind": str(l.get("act_kind", "")),
			"tier": int(l.get("tier", 0)),
			"seal_state": str(l.get("seal_state", "intact")),
			"bonus_state": str(l.get("bonus_state", "none")),
			"act_state": str(l.get("act_state", "none")),
		}
		rows.append(row)
		if selected_letter_id != "" and lid == selected_letter_id:
			selected = l.duplicate(true)

	if selected.is_empty() and items.size() > 0:
		selected = items[0].duplicate(true)

	var can_claim: bool = false
	var can_return: bool = false
	var can_archive: bool = false
	if not selected.is_empty():
		var sel_status: String = str(selected.get("status", ""))
		var sel_escrow: String = str(selected.get("escrow_state", "none"))
		can_claim = (sel_escrow == "held" and str(selected.get("recipient_id", "")) == viewer_id)
		can_return = (sel_status in ["queued", "delivered", "read"])
		can_archive = (sel_status != "archived" and sel_escrow != "held")

	return {
		"viewer_id": viewer_id,
		"recipient_type": recipient_type,
		"active_tab": active_tab,
		"tabs": [
			{"id": "inbox", "label": "Inbox", "count": get_inbox(viewer_id, recipient_type, false).size()},
			{"id": "sent", "label": "Sent", "count": get_sent(viewer_id, false).size()},
			{"id": "archive", "label": "Archive"},
		],
		"unread_count": get_unread_count(viewer_id, recipient_type),
		"items": rows,
		"selected_letter": selected,
		"actions_enabled": {
			"compose": true,
			"reply": not selected.is_empty(),
			"claim": can_claim,
			"return_to_sender": can_return,
			"archive": can_archive,
		},
		"input_hints": {
			"kbm": {
				"open_close": "Tab / Esc",
				"switch_tab": "Q / E",
				"navigate": "Up / Down",
				"read": "Enter",
				"reply": "R",
				"claim": "C",
				"return": "X",
				"archive": "A",
			},
			"controller": {
				"open_close": "Back / B",
				"switch_tab": "LB / RB",
				"navigate": "D-Pad Up/Down",
				"read": "A",
				"reply": "Y",
				"claim": "X",
				"return": "LT",
				"archive": "RT",
			},
		},
		"escrow_audit": audit_escrow_conservation(),
		"treasury_totals": _treasury_ledger.duplicate(true),
		"director_auto_run": director_auto_run,
	}


# ---------------------------------------------------------------------------
# Federation Sync (kind: 30078, relay-shaped, no crypto keys/signing)
# ---------------------------------------------------------------------------

func export_mail_event(letter_id: String, event_type: String = "mail.upsert", idempotency_key: String = "", actor_npub: String = "", ts: int = -1) -> Dictionary:
	if not _letters.has(letter_id):
		return {"ok": false, "error": "letter_not_found"}

	var letter: Dictionary = _letters[letter_id]
	var now: int = _now_ts(ts)
	var seq_num: int = int(letter.get("seq", 0))
	var actor: String = actor_npub.strip_edges() if actor_npub.strip_edges() != "" else str(letter.get("actor_npub", letter.get("sender_npub", "")))
	var idem: String = idempotency_key.strip_edges() if idempotency_key.strip_edges() != "" else str(letter.get("idempotency_key", _gen_idem_key("export", letter_id, seq_num)))

	var envelope: Dictionary = _build_envelope(letter, event_type, idem, actor, now, seq_num)
	return {"ok": true, "event": envelope}


func import_mail_event(event: Dictionary, transport: String = "") -> Dictionary:
	# transport "public" = arrived on a public relay: plaintext letter
	# content there is refused outright (mail is gift-wrapped only).
	# Default "" = private/unwrapped by the host (wiring_c gate), the
	# only path that may carry full letter data into this module.
	if int(event.get("kind", -1)) != KIND_MAIL_EVENT:
		return {"ok": false, "error": "invalid_kind"}

	var tags: Array = event.get("tags", []) if event.get("tags", []) is Array else []
	if not _has_tag_pair(tags, "d", TAG_D):
		return {"ok": false, "error": "missing_d_tag"}
	if not _has_tag_pair(tags, "t", TAG_T):
		return {"ok": false, "error": "missing_t_tag"}

	var src_node: String = _find_tag_value(tags, "node")
	var idem_key: String = _find_tag_value(tags, "idempotency-key")
	var actor_npub: String = _find_tag_value(tags, "actor-npub")
	if src_node == "" or idem_key == "":
		return {"ok": false, "error": "missing_required_tags"}

	var payload: Dictionary = {}
	if event.has("payload") and event["payload"] is Dictionary:
		payload = event["payload"]
	elif event.has("content") and event["content"] is String:
		var parsed = JSON.parse_string(str(event["content"]))
		if parsed is Dictionary:
			payload = parsed
	if payload.is_empty():
		return {"ok": false, "error": "invalid_payload"}

	var data: Dictionary = payload.get("data", {}) if payload.get("data", {}) is Dictionary else {}
	var metadata_only: bool = bool(data.get("metadata_only", false))
	if transport == "public" and not metadata_only and (data.has("body") or data.has("subject")):
		return {"ok": false, "error": "plaintext_mail_public_refused"}
	# Dedup after the plaintext refusal: a replayed idempotency key
	# must not launder plaintext public mail into a duplicate-ok.
	if _is_applied(idem_key):
		return {"ok": true, "applied": false, "duplicate": true, "idempotency_key": idem_key}
	var letter_id: String = str(data.get("letter_id", "")).strip_edges()
	if letter_id == "":
		return {"ok": false, "error": "missing_letter_id"}

	var status: String = str(data.get("status", "queued"))
	if not VALID_STATUSES.has(status):
		return {"ok": false, "error": "invalid_status"}

	var incoming_seq: int = int(payload.get("seq", data.get("seq", 0)))
	var incoming_ts: int = int(payload.get("ts", data.get("updated_ts", 0)))
	var incoming_cursor: Dictionary = _make_cursor(incoming_seq, incoming_ts, src_node, idem_key)

	if _lww_cursors.has(letter_id):
		var cmp: int = _compare_lww(incoming_cursor, _lww_cursors[letter_id])
		if cmp <= 0:
			_record_applied_id(idem_key)
			return {
				"ok": true,
				"applied": false,
				"stale": true,
				"letter_id": letter_id,
				"idempotency_key": idem_key,
			}

	var imported_letter: Dictionary
	if metadata_only:
		# Status sync only: never overwrite local content/escrow with
		# a metadata shell; a new letter is a shell until the gift
		# wrap delivers the real content privately.
		if _letters.has(letter_id):
			imported_letter = (_letters[letter_id] as Dictionary).duplicate(true)
		else:
			imported_letter = {
				"letter_id": letter_id,
				"sender_npub": "",
				"recipient_id": "",
				"recipient_type": str(data.get("recipient_type", "player")),
				"subject": "",
				"body": "",
				"thread_id": "thr_" + letter_id,
				"reply_to_id": "",
				"seal_type": "none",
				"enclosed_coins": 0,
				"enclosed_items": [],
				"treasury_recipient": "",
				"postage_fee": 0,
				"channel": "letter",
				"act_kind": "",
				"tier": 0,
				"carrier_id": "",
				"declarer_faction": "",
				"dispatch_id": "",
				"is_decoy": false,
				"seal_state": "none",
				"bonus_eligible": false,
				"bonus_state": "none",
				"bonus_void_reason": "",
				"act_state": "none",
				"act_void": false,
				"created_ts": int(data.get("created_ts", incoming_ts)),
				"read_ts": 0,
				"claimed_ts": 0,
				"returned_ts": 0,
				"archived_ts": 0,
			}
		imported_letter["status"] = status
		imported_letter["escrow_state"] = str(data.get("escrow_state", imported_letter.get("escrow_state", "none")))
		imported_letter["expires_ts"] = int(data.get("expires_ts", imported_letter.get("expires_ts", 0)))
		imported_letter["delivered_ts"] = int(data.get("delivered_ts", imported_letter.get("delivered_ts", 0)))
		imported_letter["return_reason"] = str(data.get("return_reason", imported_letter.get("return_reason", "")))
		imported_letter["updated_ts"] = incoming_ts
	else:
		imported_letter = data.duplicate(true)
	imported_letter["node_id"] = src_node
	imported_letter["seq"] = incoming_seq
	imported_letter["actor_npub"] = actor_npub
	imported_letter["idempotency_key"] = idem_key

	# Synchronize escrow mirror losslessly from incoming state.
	var enc_coins: int = int(imported_letter.get("enclosed_coins", 0))
	var enc_items: Array = _sanitize_items(imported_letter.get("enclosed_items", []) if imported_letter.get("enclosed_items", []) is Array else [])
	imported_letter["enclosed_items"] = enc_items
	var esc_state: String = str(imported_letter.get("escrow_state", "none"))
	var has_enclosures: bool = enc_coins > 0 or enc_items.size() > 0

	if has_enclosures and not metadata_only:
		if not _escrow.has(letter_id):
			_escrow[letter_id] = {
				"letter_id": letter_id,
				"status": esc_state if esc_state != "none" else "held",
				"sender_npub": str(imported_letter.get("sender_npub", "")),
				"recipient_id": str(imported_letter.get("recipient_id", "")),
				"recipient_type": str(imported_letter.get("recipient_type", "player")),
				"coins": enc_coins,
				"items": enc_items.duplicate(true),
				"treasury_recipient": str(imported_letter.get("treasury_recipient", "")),
				"postage_fee": int(imported_letter.get("postage_fee", 0)),
				"settled_to": "",
				"settled_at": 0,
				"reason": str(imported_letter.get("return_reason", "")),
			}
		elif _escrow.has(letter_id):
			var esc: Dictionary = _escrow[letter_id]
			if esc_state in ["held", "claimed", "returned"]:
				esc["status"] = esc_state
			if esc_state == "claimed":
				esc["settled_to"] = str(imported_letter.get("recipient_id", ""))
				esc["settled_at"] = int(imported_letter.get("claimed_ts", incoming_ts))
			elif esc_state == "returned":
				esc["settled_to"] = str(imported_letter.get("sender_npub", ""))
				esc["settled_at"] = int(imported_letter.get("returned_ts", incoming_ts))
				esc["reason"] = str(imported_letter.get("return_reason", "returned"))
			_escrow[letter_id] = esc

	if incoming_seq > _seq:
		_seq = incoming_seq
	_letters[letter_id] = imported_letter
	_lww_cursors[letter_id] = incoming_cursor
	_last_event_id = idem_key
	_record_applied_id(idem_key)
	_append_event_log(event)

	return {
		"ok": true,
		"applied": true,
		"duplicate": false,
		"letter_id": letter_id,
		"idempotency_key": idem_key,
	}


# ---------------------------------------------------------------------------
# JSON-Safe Serialization (pure in-memory, zero disk I/O)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"version": 1,
		"node_id": node_id,
		"instance_id": instance_id,
		"director_auto_run": director_auto_run,
		"seq": _seq,
		"last_event_id": _last_event_id,
		"next_letter_num": _next_letter_num,
		"letters": _letters.duplicate(true),
		"escrow": _escrow.duplicate(true),
		"treasury_ledger": _treasury_ledger.duplicate(true),
		"applied_ids": _applied_ids.duplicate(true),
		"lww_cursors": _lww_cursors.duplicate(true),
		"event_log": _event_log.duplicate(true),
	}


func from_dict(data: Dictionary) -> bool:
	if data.is_empty():
		return false
	var loaded_node: String = str(data.get("node_id", node_id))
	node_id = loaded_node if VALID_NODE_IDS.has(loaded_node) else "argutara"
	instance_id = str(data.get("instance_id", instance_id))
	director_auto_run = bool(data.get("director_auto_run", false))
	_seq = int(data.get("seq", 0))
	_last_event_id = str(data.get("last_event_id", ""))
	_next_letter_num = max(1, int(data.get("next_letter_num", 1)))

	_letters = data.get("letters", {}).duplicate(true) if data.get("letters", {}) is Dictionary else {}
	_escrow = data.get("escrow", {}).duplicate(true) if data.get("escrow", {}) is Dictionary else {}
	_treasury_ledger = data.get("treasury_ledger", {}).duplicate(true) if data.get("treasury_ledger", {}) is Dictionary else {}
	_lww_cursors = data.get("lww_cursors", {}).duplicate(true) if data.get("lww_cursors", {}) is Dictionary else {}
	_event_log = data.get("event_log", []).duplicate(true) if data.get("event_log", []) is Array else []

	for lid in _letters.keys():
		var l: Dictionary = _letters[lid]
		if not l.has("channel"):
			l["channel"] = "letter"
			l["act_kind"] = ""
			l["tier"] = 0
			l["carrier_id"] = ""
			l["declarer_faction"] = ""
			l["dispatch_id"] = ""
			l["is_decoy"] = false
			l["seal_state"] = "none" if str(l.get("seal_type", "none")) == "none" else "intact"
			l["bonus_eligible"] = false
			l["bonus_state"] = "none"
			l["bonus_void_reason"] = ""
			l["act_state"] = "none"
			l["act_void"] = false
			_letters[lid] = l

	_applied_ids = []
	_applied_id_set = {}
	var raw_ids: Array = data.get("applied_ids", []) if data.get("applied_ids", []) is Array else []
	for aid in raw_ids:
		_record_applied_id(str(aid))

	return true


# ---------------------------------------------------------------------------
# Headless Self-Test (Godot 4.8 class_name trap fix: load() + untyped vars)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	var _script = load("res://scripts/letters_mail.gd")
	if _script == null:
		failures.append("letters_mail: failed to load script")
		return failures

	var mail = _script.new("argutara", "selftest-world")
	if mail.director_auto_run != false:
		failures.append("letters_mail: director_auto_run must default to false")

	# 1. Wilderness send enforces 0 postage (zero burned coins).
	var wild_res: Dictionary = mail.send_letter({
		"sender_npub": "npub1alice",
		"recipient_id": "npub1bob",
		"recipient_type": "player",
		"subject": "Road Watch",
		"body": "Three lanterns seen beyond the ash fen.",
		"seal_type": "wax_common",
		"treasury_recipient": "",
		"enclosed_coins": 25,
		"enclosed_items": [{"item_id": "iron_signet", "name": "Iron Signet", "qty": 1}],
		"idempotency_key": "idem_wild_1",
		"ts": 1000,
	})
	if not bool(wild_res.get("ok", false)):
		failures.append("letters_mail: wild send failed")
	if int(wild_res.get("postage_fee", -1)) != 0:
		failures.append("letters_mail: wilderness postage must be 0")
	var wild_id: String = str(wild_res.get("letter_id", ""))

	# 2. Duplicate send is idempotent (does not double escrow).
	var dup_res: Dictionary = mail.send_letter({
		"sender_npub": "npub1alice",
		"recipient_id": "npub1bob",
		"subject": "Road Watch",
		"idempotency_key": "idem_wild_1",
		"ts": 1001,
	})
	if not bool(dup_res.get("duplicate", false)):
		failures.append("letters_mail: duplicate send not deduplicated")

	# 3. Deliver, unread count, read, and reply threading.
	var del_res: Dictionary = mail.deliver_letter(wild_id, "courier_1", "idem_del_1", 1010)
	if not bool(del_res.get("ok", false)):
		failures.append("letters_mail: deliver failed")
	if int(mail.get_unread_count("npub1bob", "player")) != 1:
		failures.append("letters_mail: unread count should be 1")

	var snap: Dictionary = mail.build_mailbox_ui_snapshot("npub1bob", "player", "inbox", wild_id)
	if int(snap.get("unread_count", 0)) != 1:
		failures.append("letters_mail: snapshot unread mismatch")
	if not (snap.get("input_hints", {}) as Dictionary).has("controller"):
		failures.append("letters_mail: snapshot missing controller hints")

	# 4. Cannot archive while escrow is held.
	var bad_arch: Dictionary = mail.archive_letter(wild_id, "npub1bob", "idem_arch_bad", 1015)
	if bool(bad_arch.get("ok", true)):
		failures.append("letters_mail: archiving with held escrow should fail")

	# 5. Claim enclosures once (idempotent on replay).
	var claim1: Dictionary = mail.claim_enclosures(wild_id, "npub1bob", "idem_claim_1", 1020)
	if int(claim1.get("claimed_coins", 0)) != 25:
		failures.append("letters_mail: expected 25 claimed coins")
	var claim2: Dictionary = mail.claim_enclosures(wild_id, "npub1bob", "idem_claim_2", 1021)
	if not bool(claim2.get("duplicate", false)) or int(claim2.get("claimed_coins", 0)) != 0:
		failures.append("letters_mail: second claim must be idempotent with 0 coins")

	# 6. Mark read + archive after claim succeeds.
	var read_res: Dictionary = mail.mark_read(wild_id, "npub1bob", "idem_read_1", 1025)
	if not bool(read_res.get("ok", false)):
		failures.append("letters_mail: mark_read failed")
	var arch_res: Dictionary = mail.archive_letter(wild_id, "npub1bob", "idem_arch_1", 1030)
	if not bool(arch_res.get("ok", false)):
		failures.append("letters_mail: archive after claim failed")

	# 7. Faction letter with postage routed strictly to named treasury + lossless return on expire.
	var fac_res: Dictionary = mail.send_letter({
		"sender_npub": "npub1alice",
		"recipient_id": "guild_harrowpost",
		"recipient_type": "faction",
		"subject": "Bridge Toll Charter",
		"body": "Enclosed toll bond for the east span.",
		"seal_type": "wax_faction",
		"treasury_recipient": "treasury_harrowpost",
		"enclosed_coins": 50,
		"enclosed_items": [{"item_id": "vellum_bond", "name": "Vellum Bond", "qty": 2}],
		"expires_in": 100,
		"ts": 2000,
	})
	var fac_id: String = str(fac_res.get("letter_id", ""))
	if int(mail.get_treasury_balance("treasury_harrowpost")) != 5:
		failures.append("letters_mail: postage did not route to named treasury")

	var exp_results: Array = mail.process_expired_letters(2150)
	if exp_results.size() != 1 or int(exp_results[0].get("returned_coins", 0)) != 50:
		failures.append("letters_mail: expired return must refund all 50 coins")

	# 8. Conservation invariant: 0 burned coins.
	var audit: Dictionary = mail.audit_escrow_conservation()
	if int(audit.get("burned_coins", -1)) != 0:
		failures.append("letters_mail: burned_coins must always be 0")
	if int(audit.get("claimed_coins", 0)) != 25 or int(audit.get("returned_coins", 0)) != 50:
		failures.append("letters_mail: escrow conservation totals mismatch")

	# 9. Federation export/import + LWW tie-break.
	var exported: Dictionary = mail.export_mail_event(wild_id, "mail.sync", "idem_exp_wild_1", "npub1alice", 3000)
	if not bool(exported.get("ok", false)):
		failures.append("letters_mail: export_mail_event failed")
	var peer = _script.new("hybrid", "peer-world")
	var imp_res: Dictionary = peer.import_mail_event(exported.get("event", {}))
	if not bool(imp_res.get("ok", false)) or not bool(imp_res.get("applied", false)):
		failures.append("letters_mail: peer import_mail_event failed")
	var imp_dup: Dictionary = peer.import_mail_event(exported.get("event", {}))
	if not bool(imp_dup.get("duplicate", false)):
		failures.append("letters_mail: peer duplicate import not deduplicated")

	# 10. Save/load round-trip.
	var saved: Dictionary = mail.to_dict()
	var restored = _script.new("argutara", "selftest-restored")
	if not restored.from_dict(saved):
		failures.append("letters_mail: from_dict failed")
	if int(restored.get_treasury_balance("treasury_harrowpost")) != 5:
		failures.append("letters_mail: treasury balance lost on round-trip")

	# 11. Plugin rulings: 30-day expiry, metadata-only public export.
	var dip = _script.new("argutara", "diplomacy-world")
	var plain: Dictionary = dip.send_letter({
		"sender_npub": "npub1alice", "recipient_id": "npub1bob",
		"subject": "Secret Subject XYZ", "body": "secret body XYZ",
		"enclosed_coins": 777, "ts": 10000,
	})
	var plain_id: String = str(plain.get("letter_id", ""))
	var plain_letter: Dictionary = dip.get_letter(plain_id)
	if int(plain_letter.get("expires_ts", 0)) - 10000 != 2592000:
		failures.append("letters_mail: default expiry must be 30 days")
	var pub_exp: Dictionary = dip.export_mail_event(plain_id, "mail.sync", "idem_pub_1", "npub1alice", 10010)
	var pub_content: String = str((pub_exp.get("event", {}) as Dictionary).get("content", ""))
	for leak in ["Secret Subject XYZ", "secret body XYZ", "npub1alice", "npub1bob", "enclosed_coins", "777"]:
		if pub_content.contains(leak):
			failures.append("letters_mail: public export leaked " + leak)
	if str((pub_exp.get("event", {}) as Dictionary).get("envelope_type", "")) != "metadata_only":
		failures.append("letters_mail: public export must be metadata_only")
	# Send-time event is metadata-only too.
	if str((plain.get("event", {}) as Dictionary).get("content", "")).contains("secret body XYZ"):
		failures.append("letters_mail: send event leaked body")
	# Metadata import makes a shell, never content or escrow.
	var dip_peer = _script.new("hybrid", "diplomacy-peer")
	var meta_imp: Dictionary = dip_peer.import_mail_event(pub_exp.get("event", {}), "public")
	if not bool(meta_imp.get("applied", false)):
		failures.append("letters_mail: metadata import not applied")
	var shell: Dictionary = dip_peer.get_letter(plain_id)
	if str(shell.get("body", "x")) != "" or int(shell.get("enclosed_coins", -1)) != 0:
		failures.append("letters_mail: metadata shell must carry no body/coins")
	if not dip_peer.get_escrow(plain_id).is_empty():
		failures.append("letters_mail: metadata import must not create escrow")
	# Plaintext full data on public transport is refused.
	var forged_pub: Dictionary = (pub_exp.get("event", {}) as Dictionary).duplicate(true)
	var forged_payload: Dictionary = (forged_pub.get("payload", {}) as Dictionary).duplicate(true)
	var forged_data: Dictionary = (forged_payload.get("data", {}) as Dictionary).duplicate(true)
	forged_data.erase("metadata_only")
	forged_data["body"] = "plaintext on relay"
	forged_data["subject"] = "leak"
	forged_payload["data"] = forged_data
	forged_pub["payload"] = forged_payload
	forged_pub["content"] = JSON.stringify(forged_payload)
	var refused: Dictionary = dip_peer.import_mail_event(forged_pub, "public")
	if bool(refused.get("ok", true)) or str(refused.get("error", "")) != "plaintext_mail_public_refused":
		failures.append("letters_mail: plaintext public import must be refused")

	# 12. Gift-wrap shape: unsigned kind 14 rumor, empty-tag kind 13
	# seal template, kind 1059 wrap template, not publishable.
	var wrap: Dictionary = dip.build_gift_wrap_shape(plain_id, {
		"sender_pubkey": "a".repeat(64), "recipient_pubkey": "b".repeat(64),
		"ephemeral_pubkey": "c".repeat(64), "ts": 10020,
	})
	var rumor: Dictionary = wrap.get("rumor", {})
	if int(rumor.get("kind", 0)) != 14 or rumor.has("sig"):
		failures.append("letters_mail: rumor must be unsigned kind 14")
	if int((wrap.get("seal_template", {}) as Dictionary).get("kind", 0)) != 13:
		failures.append("letters_mail: seal template must be kind 13")
	if ((wrap.get("seal_template", {}) as Dictionary).get("tags", [1]) as Array).size() != 0:
		failures.append("letters_mail: seal tags must be empty")
	if int((wrap.get("gift_wrap_template", {}) as Dictionary).get("kind", 0)) != 1059:
		failures.append("letters_mail: gift wrap template must be kind 1059")
	if bool(wrap.get("publishable", true)) or not bool(wrap.get("requires_host_crypto", false)):
		failures.append("letters_mail: gift-wrap shape must require host crypto")

	# 13. Two-channel law: instant untaxed/no bonus/act effective;
	# letter earns bonus; pouch earns zero (R61).
	var inst: Dictionary = dip.send_letter({
		"sender_npub": "npub1alice", "recipient_id": "faction_rival",
		"recipient_type": "faction", "channel": "instant",
		"act_kind": "war_declaration", "seal_type": "wax_royal",
		"treasury_recipient": "treasury_harrowpost", "ts": 11000,
	})
	var inst_letter: Dictionary = dip.get_letter(str(inst.get("letter_id", "")))
	if int(inst.get("postage_fee", -1)) != 0:
		failures.append("letters_mail: instant diplomacy must be untaxed")
	if str(inst_letter.get("bonus_state", "")) != "none" or str(inst_letter.get("act_state", "")) != "effective":
		failures.append("letters_mail: instant act effective with no bonus")
	var carried: Dictionary = dip.send_letter({
		"sender_npub": "npub1alice", "recipient_id": "faction_rival",
		"recipient_type": "faction", "channel": "letter",
		"act_kind": "war_declaration", "seal_type": "wax_faction",
		"carrier_id": "courier_9", "declarer_faction": "faction_home",
		"expires_in": 100, "ts": 11100,
	})
	var carried_id: String = str(carried.get("letter_id", ""))
	var carried_letter: Dictionary = dip.get_letter(carried_id)
	if str(carried_letter.get("bonus_state", "")) != "eligible" or not bool(carried_letter.get("bonus_eligible", false)):
		failures.append("letters_mail: hand-carried letter must earn bonus eligibility")
	if int(carried_letter.get("expires_ts", 0)) - 11100 != 2592000:
		failures.append("letters_mail: R63 Tier 0 act expiry must be 30 days")
	var pouch: Dictionary = dip.send_letter({
		"sender_npub": "npub1alice", "recipient_id": "faction_rival",
		"recipient_type": "faction", "channel": "pouch",
		"act_kind": "war_declaration", "seal_type": "wax_faction", "ts": 11200,
	})
	if str(dip.get_letter(str(pouch.get("letter_id", ""))).get("bonus_state", "")) != "none":
		failures.append("letters_mail: R61 pouch must earn zero bonuses")

	# 14. R62: carrier private brawl keeps bonus; declarer-faction
	# hostile act voids it.
	var brawl: Dictionary = dip.report_carrier_incident(carried_id, "faction_rival", "courier_9", 11300)
	if bool(brawl.get("bonus_voided", true)) or str(brawl.get("bonus_state", "")) != "eligible":
		failures.append("letters_mail: R62 carrier brawl must not void bonus")
	var hostile: Dictionary = dip.report_hostile_act(carried_id, "faction_home", "soldier_1", 11400)
	if not bool(hostile.get("bonus_voided", false)) or str(hostile.get("bonus_state", "")) != "void":
		failures.append("letters_mail: R62 declarer hostile act must void bonus")

	# 15. R66: broken seal voids bonus never act; forged voids act.
	var broken_res: Dictionary = dip.send_letter({
		"sender_npub": "npub1alice", "recipient_id": "faction_rival",
		"recipient_type": "faction", "channel": "letter",
		"act_kind": "truce_offer", "seal_type": "wax_faction", "ts": 12000,
	})
	var broken_id: String = str(broken_res.get("letter_id", ""))
	dip.report_seal(broken_id, "broken", "courier_9", 12100)
	var broken_letter: Dictionary = dip.get_letter(broken_id)
	if str(broken_letter.get("bonus_state", "")) != "void" or bool(broken_letter.get("act_void", true)):
		failures.append("letters_mail: R66 broken seal voids bonus, never act")
	dip.deliver_letter(broken_id, "courier_9", "", 12200)
	if str(dip.get_letter(broken_id).get("act_state", "")) != "effective":
		failures.append("letters_mail: R66 broken-seal act still takes effect")
	var forged_res: Dictionary = dip.send_letter({
		"sender_npub": "npub1alice", "recipient_id": "faction_rival",
		"recipient_type": "faction", "channel": "letter",
		"act_kind": "truce_offer", "seal_type": "wax_faction", "ts": 12300,
	})
	var forged_id: String = str(forged_res.get("letter_id", ""))
	dip.report_seal(forged_id, "forged", "inspector", 12400)
	dip.deliver_letter(forged_id, "courier_9", "", 12500)
	var forged_letter: Dictionary = dip.get_letter(forged_id)
	if not bool(forged_letter.get("act_void", false)) or str(forged_letter.get("act_state", "")) != "void":
		failures.append("letters_mail: R66 forged seal must void act in full")

	# 16. R64 alliance ratification is Tier 2; R65 decoy cap 3/dispatch.
	var alliance: Dictionary = dip.send_letter({
		"sender_npub": "npub1alice", "recipient_id": "faction_ally",
		"recipient_type": "faction", "channel": "letter",
		"act_kind": "alliance_ratification", "tier": 0,
		"seal_type": "wax_royal", "ts": 13000,
	})
	if int(dip.get_letter(str(alliance.get("letter_id", ""))).get("tier", -1)) != 2:
		failures.append("letters_mail: R64 alliance ratification must be Tier 2")
	for i in range(3):
		var decoy: Dictionary = dip.send_letter({
			"sender_npub": "npub1alice", "recipient_id": "faction_rival",
			"recipient_type": "faction", "channel": "letter",
			"act_kind": "war_declaration", "is_decoy": true,
			"dispatch_id": "dsp_r65", "ts": 13100 + i,
		})
		if not bool(decoy.get("ok", false)):
			failures.append("letters_mail: R65 decoy %d within cap refused" % i)
		if str(dip.get_letter(str(decoy.get("letter_id", ""))).get("bonus_state", "")) != "none":
			failures.append("letters_mail: decoy must earn no bonus")
	var decoy4: Dictionary = dip.send_letter({
		"sender_npub": "npub1alice", "recipient_id": "faction_rival",
		"recipient_type": "faction", "channel": "letter",
		"act_kind": "war_declaration", "is_decoy": true,
		"dispatch_id": "dsp_r65", "ts": 13200,
	})
	if bool(decoy4.get("ok", true)) or str(decoy4.get("error", "")) != "decoy_cap_exceeded":
		failures.append("letters_mail: R65 fourth decoy must be refused")

	# 17. R63: delivered act does not expire back; undelivered Tier 0
	# act expires (returns) at 30 days.
	var exp_dip = _script.new("argutara", "expiry-world")
	var undelivered: Dictionary = exp_dip.send_letter({
		"sender_npub": "npub1alice", "recipient_id": "faction_rival",
		"recipient_type": "faction", "channel": "letter",
		"act_kind": "war_declaration", "ts": 20000,
	})
	var undelivered_id: String = str(undelivered.get("letter_id", ""))
	if exp_dip.process_expired_letters(20000 + 2591999).size() != 0:
		failures.append("letters_mail: Tier 0 act expired before 30 days")
	var expired_acts: Array = exp_dip.process_expired_letters(20000 + 2592000)
	if expired_acts.size() != 1 or str(exp_dip.get_letter(undelivered_id).get("status", "")) != "returned":
		failures.append("letters_mail: R63 undelivered Tier 0 act must expire at 30 days")

	return failures
