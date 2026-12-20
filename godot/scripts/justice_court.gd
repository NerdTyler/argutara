class_name JusticeCourt
extends RefCounted

# Argutara Justice & Court System (Lane 2)
# License: MIT (clean-room implementation for Argutara)
# Federation-serializable crime docket, escrow bounties, trials, and verdicts.
# Zero FileAccess / user:// I/O. Zero burned money. Director auto-run default OFF.

const NODE_ID_DEFAULT := "argutara"
const FED_KIND := 30078
const FED_D_TAG := "argutara-justice"
const FED_T_TAG := "argutus-fed"
const SCHEMA_VERSION := 1
const MAX_APPLIED_IDS := 8192
const DIRECTOR_AUTORUN_DEFAULT := false

const CRIME_TYPES := [
	"trespass",
	"theft",
	"grief",
	"assault",
	"tax_evasion",
	"smuggling",
]

const CASE_STATUSES := [
	"open",
	"trial",
	"guilty",
	"acquitted",
	"dismissed",
	"settled",
]

const VERDICT_TYPES := [
	"acquitted",
	"fine",
	"restitution",
	"banish",
]

const BOUNTY_STATUSES := [
	"open",
	"claimed",
	"cancelled",
]

const UNIFORM_TAX_RATES := {
	"fascist": 0.10,
	"monarchy": 0.05, "junta": 0.05, "theocracy": 0.05, "feudal": 0.05,
	"technocracy": 0.05, "republic": 0.05, "collective": 0.05,
	"oligarchy": 0.01,
	"anarchist": 0.0,
	"warband": 0.0,
	"wilderness": 0.0,
	"default": 0.0,
}

const INVALID_RECIPIENTS := [
	"",
	"burn",
	"burned",
	"null",
	"none",
	"void",
	"sink",
	"zero",
	"0x0",
]

var _node_id: String = NODE_ID_DEFAULT
var _instance_id: String = "default"
var _seq: int = 0
var _last_event_id: String = ""
var _director_autorun: bool = DIRECTOR_AUTORUN_DEFAULT

var _cases: Dictionary = {}
var _bounties: Dictionary = {}
var _trials: Dictionary = {}
var _ledger: Array = []
var _wallets: Dictionary = {}
var _treasuries: Dictionary = {}

var _applied_ids: Array = []
var _applied_id_set: Dictionary = {}
var _order_by_entity: Dictionary = {}
var _pending_events: Array = []

func _init(node_id: String = NODE_ID_DEFAULT, instance_id: String = "default") -> void:
	var clean_node = node_id.strip_edges()
	_node_id = clean_node if clean_node != "" else NODE_ID_DEFAULT
	var clean_inst = instance_id.strip_edges()
	_instance_id = clean_inst if clean_inst != "" else "default"

# ---------------------------------------------------------------------------
# Helpers & Policy Guards
# ---------------------------------------------------------------------------

func get_node_id() -> String:
	return _node_id

func get_fed_instance_id() -> String:
	return _instance_id

func get_director_autorun() -> bool:
	return _director_autorun

func set_director_autorun(enabled: bool) -> void:
	_director_autorun = enabled

func get_uniform_tax_rate(gov_type: String) -> float:
	var key = gov_type.strip_edges().to_lower()
	if UNIFORM_TAX_RATES.has(key):
		return float(UNIFORM_TAX_RATES[key])
	return float(UNIFORM_TAX_RATES["default"])

func compute_tax_owed(base_amount: int, gov_type: String) -> int:
	if base_amount <= 0:
		return 0
	return int(floor(float(base_amount) * get_uniform_tax_rate(gov_type)))

func set_wallet_balance(wallet_id: String, balance: int) -> void:
	var w = wallet_id.strip_edges()
	if w != "":
		_wallets[w] = max(0, balance)

func get_wallet_balance(wallet_id: String) -> int:
	return int(_wallets.get(wallet_id.strip_edges(), 0))

func has_wallet(wallet_id: String) -> bool:
	return _wallets.has(wallet_id.strip_edges())

func set_treasury_balance(faction_id: String, balance: int) -> void:
	var fid = faction_id.strip_edges()
	if fid != "":
		_treasuries[fid] = max(0, balance)

func get_treasury_balance(faction_id: String) -> int:
	return int(_treasuries.get(faction_id.strip_edges(), 0))

func get_ledger() -> Array:
	return _ledger.duplicate(true)

func get_applied_id_count() -> int:
	return _applied_ids.size()

func _now_ts(override_ts: int = -1) -> int:
	if override_ts >= 0:
		return override_ts
	return int(Time.get_unix_time_from_system())

func _next_seq() -> int:
	_seq += 1
	return _seq

func _is_valid_recipient(recipient: String) -> bool:
	var clean = recipient.strip_edges().to_lower()
	if clean == "":
		return false
	for bad in INVALID_RECIPIENTS:
		if clean == str(bad):
			return false
	return true

func _normalize_pos(raw_pos) -> Vector2i:
	if raw_pos is Vector2i:
		return raw_pos
	if raw_pos is Array and raw_pos.size() >= 2:
		return Vector2i(int(raw_pos[0]), int(raw_pos[1]))
	if raw_pos is Dictionary:
		var px = int(raw_pos.get("x", 0))
		var pz = int(raw_pos.get("z", raw_pos.get("y", 0)))
		return Vector2i(px, pz)
	return Vector2i.ZERO

func _pos_to_dict(pos: Vector2i) -> Dictionary:
	return {"x": pos.x, "z": pos.y}

func _make_id(prefix: String, scope: String, seq_num: int, ts: int) -> String:
	var raw = "%s|%s|%s|%d|%d" % [prefix, _node_id, scope, seq_num, ts]
	return "%s_%s_%d" % [prefix, raw.sha256_text().substr(0, 12), seq_num]

func _make_idempotency_key(prefix: String, scope: String, seq_num: int, actor_npub: String) -> String:
	var raw = "%s|%s|%s|%d|%s" % [prefix, _node_id, scope, seq_num, actor_npub]
	return "idem_%s" % raw.sha256_text().substr(0, 16)

func _record_applied_id(event_id: String) -> void:
	if event_id == "" or _applied_id_set.has(event_id):
		return
	_applied_ids.append(event_id)
	_applied_id_set[event_id] = true
	while _applied_ids.size() > MAX_APPLIED_IDS:
		var oldest = str(_applied_ids[0])
		_applied_ids.remove_at(0)
		_applied_id_set.erase(oldest)

func _is_newer_order(incoming: Dictionary, existing: Dictionary) -> bool:
	if existing.is_empty():
		return true
	var in_seq = int(incoming.get("seq", 0))
	var ex_seq = int(existing.get("seq", 0))
	if in_seq != ex_seq:
		return in_seq > ex_seq
	var in_ts = int(incoming.get("ts", 0))
	var ex_ts = int(existing.get("ts", 0))
	if in_ts != ex_ts:
		return in_ts > ex_ts
	var in_node = str(incoming.get("node_id", ""))
	var ex_node = str(existing.get("node_id", ""))
	if in_node != ex_node:
		return in_node > ex_node
	return str(incoming.get("id", "")) > str(existing.get("id", ""))

func _extract_tag(tags: Array, key: String) -> String:
	for entry in tags:
		if entry is Array and entry.size() >= 2 and str(entry[0]) == key:
			return str(entry[1])
	return ""

func _record_transfer(
	from_wallet: String,
	to_wallet: String,
	amount: int,
	reason: String,
	idempotency_key: String,
	case_id: String,
	bounty_id: String,
	ts: int,
	is_treasury_dest: bool = false,
	faction_id: String = ""
) -> Dictionary:
	if amount <= 0:
		return {"ok": false, "status": "invalid", "error": "amount_must_be_positive"}
	if not _is_valid_recipient(to_wallet):
		return {"ok": false, "status": "rejected_burn", "error": "missing_or_burn_recipient"}
	if not _is_valid_recipient(from_wallet):
		return {"ok": false, "status": "rejected_burn", "error": "missing_or_invalid_source"}
	if idempotency_key != "":
		for entry in _ledger:
			if str(entry.get("idempotency_key", "")) == idempotency_key:
				return {"ok": true, "status": "duplicate", "transfer": entry.duplicate(true)}
	if _wallets.has(from_wallet):
		var available = int(_wallets[from_wallet])
		if available < amount:
			return {"ok": false, "status": "invalid", "error": "insufficient_funds"}
		_wallets[from_wallet] = available - amount
	if is_treasury_dest and faction_id != "":
		var t_key = faction_id.strip_edges()
		_treasuries[t_key] = int(_treasuries.get(t_key, 0)) + amount
	elif _wallets.has(to_wallet):
		_wallets[to_wallet] = int(_wallets[to_wallet]) + amount
	var seq_num = _next_seq()
	var transfer_id = _make_id("tx", reason, seq_num, ts)
	var rec = {
		"id": transfer_id,
		"idempotency_key": idempotency_key,
		"from_wallet": from_wallet.strip_edges(),
		"to_wallet": to_wallet.strip_edges(),
		"amount": amount,
		"reason": reason,
		"case_id": case_id,
		"bounty_id": bounty_id,
		"faction_id": faction_id,
		"is_treasury_dest": is_treasury_dest,
		"ts": ts,
	}
	_ledger.append(rec)
	return {"ok": true, "status": "applied", "transfer": rec.duplicate(true)}

# ---------------------------------------------------------------------------
# Crime Docket CRUD
# ---------------------------------------------------------------------------

func file_crime(params: Dictionary) -> Dictionary:
	var crime_type = str(params.get("crime_type", "")).strip_edges().to_lower()
	if not CRIME_TYPES.has(crime_type):
		return {"ok": false, "status": "invalid", "error": "unknown_crime_type"}
	var accused_npub = str(params.get("accused_npub", "")).strip_edges()
	var accuser_npub = str(params.get("accuser_npub", "")).strip_edges()
	var faction_id = str(params.get("faction_id", "")).strip_edges()
	if accused_npub == "" or accuser_npub == "" or faction_id == "":
		return {"ok": false, "status": "invalid", "error": "missing_required_party_or_faction"}
	var ts = _now_ts(int(params.get("ts", -1)))
	var seq_num = _next_seq()
	var case_id = str(params.get("case_id", "")).strip_edges()
	if case_id == "":
		case_id = _make_id("case", crime_type + "_" + faction_id, seq_num, ts)
	if _cases.has(case_id):
		return {"ok": false, "status": "duplicate", "case_id": case_id}
	var pos = _normalize_pos(params.get("pos", Vector2i.ZERO))
	var evidence_raw = params.get("evidence_refs", [])
	var evidence_refs: Array = evidence_raw.duplicate(true) if evidence_raw is Array else []
	var actor_npub = str(params.get("actor_npub", accuser_npub)).strip_edges()
	var idem_key = str(params.get("idempotency_key", "")).strip_edges()
	if idem_key == "":
		idem_key = _make_idempotency_key("crime_file", case_id, seq_num, actor_npub)
	var record = {
		"case_id": case_id,
		"crime_type": crime_type,
		"accused_npub": accused_npub,
		"accuser_npub": accuser_npub,
		"faction_id": faction_id,
		"pos": pos,
		"evidence_refs": evidence_refs,
		"summary": str(params.get("summary", "")).strip_edges(),
		"status": "open",
		"verdict": "",
		"fine_amount": 0,
		"restitution_amount": 0,
		"recipient_wallet": "",
		"banish_zone": "",
		"banish_until_ts": 0,
		"review_notes": [],
		"created_ts": ts,
		"updated_ts": ts,
		"seq": seq_num,
		"node_id": _node_id,
		"actor_npub": actor_npub,
		"idempotency_key": idem_key,
	}
	_cases[case_id] = record
	_order_by_entity["case:" + case_id] = {"seq": seq_num, "ts": ts, "node_id": _node_id, "id": case_id}
	var ev = export_justice_event("crime_file", _serialize_case(record), actor_npub, idem_key, ts)
	_pending_events.append(ev)
	return {"ok": true, "status": "applied", "case_id": case_id, "case": record.duplicate(true), "event": ev}

func review_crime(
	case_id: String,
	reviewer_npub: String,
	notes: String = "",
	new_evidence: Array = [],
	ts: int = -1
) -> Dictionary:
	if not _cases.has(case_id):
		return {"ok": false, "status": "invalid", "error": "case_not_found"}
	var clean_reviewer = reviewer_npub.strip_edges()
	if clean_reviewer == "":
		return {"ok": false, "status": "invalid", "error": "missing_reviewer"}
	var rec: Dictionary = _cases[case_id]
	var cur_status = str(rec.get("status", "open"))
	if cur_status in ["guilty", "acquitted", "dismissed", "settled"]:
		return {"ok": false, "status": "invalid", "error": "case_finalized"}
	var use_ts = _now_ts(ts)
	var seq_num = _next_seq()
	var review_notes: Array = rec.get("review_notes", [])
	review_notes.append({
		"reviewer_npub": clean_reviewer,
		"notes": notes.strip_edges(),
		"ts": use_ts,
	})
	rec["review_notes"] = review_notes
	var ev_refs: Array = rec.get("evidence_refs", [])
	for item in new_evidence:
		ev_refs.append(item)
	rec["evidence_refs"] = ev_refs
	rec["updated_ts"] = use_ts
	rec["seq"] = seq_num
	_cases[case_id] = rec
	_order_by_entity["case:" + case_id] = {"seq": seq_num, "ts": use_ts, "node_id": _node_id, "id": case_id}
	var idem_key = _make_idempotency_key("crime_review", case_id, seq_num, clean_reviewer)
	var ev = export_justice_event("crime_review", _serialize_case(rec), clean_reviewer, idem_key, use_ts)
	_pending_events.append(ev)
	return {"ok": true, "status": "applied", "case_id": case_id, "case": rec.duplicate(true), "event": ev}

func dismiss_crime(case_id: String, actor_npub: String, reason: String = "", ts: int = -1) -> Dictionary:
	if not _cases.has(case_id):
		return {"ok": false, "status": "invalid", "error": "case_not_found"}
	var clean_actor = actor_npub.strip_edges()
	if clean_actor == "":
		return {"ok": false, "status": "invalid", "error": "missing_actor"}
	var rec: Dictionary = _cases[case_id]
	var cur_status = str(rec.get("status", "open"))
	if cur_status not in ["open", "trial"]:
		return {"ok": false, "status": "invalid", "error": "cannot_dismiss_status"}
	var use_ts = _now_ts(ts)
	var seq_num = _next_seq()
	rec["status"] = "dismissed"
	rec["dismiss_reason"] = reason.strip_edges()
	rec["updated_ts"] = use_ts
	rec["seq"] = seq_num
	_cases[case_id] = rec
	_order_by_entity["case:" + case_id] = {"seq": seq_num, "ts": use_ts, "node_id": _node_id, "id": case_id}
	var idem_key = _make_idempotency_key("crime_dismiss", case_id, seq_num, clean_actor)
	var ev = export_justice_event("crime_dismiss", _serialize_case(rec), clean_actor, idem_key, use_ts)
	_pending_events.append(ev)
	return {"ok": true, "status": "applied", "case_id": case_id, "case": rec.duplicate(true), "event": ev}

func get_crime(case_id: String) -> Dictionary:
	if not _cases.has(case_id):
		return {}
	return _cases[case_id].duplicate(true)

func list_crimes(filter_status: String = "", faction_id: String = "") -> Array:
	var out: Array = []
	var st = filter_status.strip_edges().to_lower()
	var fid = faction_id.strip_edges()
	for key in _cases.keys():
		var rec: Dictionary = _cases[key]
		if st != "" and str(rec.get("status", "")) != st:
			continue
		if fid != "" and str(rec.get("faction_id", "")) != fid:
			continue
		out.append(rec.duplicate(true))
	return out

# ---------------------------------------------------------------------------
# Bounties (Strict Escrow — Zero Burned Money)
# ---------------------------------------------------------------------------

func post_bounty(params: Dictionary) -> Dictionary:
	var poster_wallet = str(params.get("poster_wallet", "")).strip_edges()
	if not _is_valid_recipient(poster_wallet):
		return {"ok": false, "status": "rejected_burn", "error": "missing_or_invalid_poster_wallet"}
	var amount = int(params.get("amount", 0))
	if amount <= 0:
		return {"ok": false, "status": "invalid", "error": "amount_must_be_positive"}
	var target_npub = str(params.get("target_npub", "")).strip_edges()
	var faction_id = str(params.get("faction_id", "")).strip_edges()
	if target_npub == "" or faction_id == "":
		return {"ok": false, "status": "invalid", "error": "missing_target_or_faction"}
	var ts = _now_ts(int(params.get("ts", -1)))
	var seq_num = _next_seq()
	var bounty_id = str(params.get("bounty_id", "")).strip_edges()
	if bounty_id == "":
		bounty_id = _make_id("bounty", faction_id, seq_num, ts)
	if _bounties.has(bounty_id):
		return {"ok": false, "status": "duplicate", "bounty_id": bounty_id}
	var escrow_wallet = str(params.get("escrow_wallet", "escrow:" + bounty_id)).strip_edges()
	if not _is_valid_recipient(escrow_wallet):
		return {"ok": false, "status": "rejected_burn", "error": "missing_or_invalid_escrow_wallet"}
	var actor_npub = str(params.get("actor_npub", target_npub)).strip_edges()
	var idem_key = str(params.get("idempotency_key", "")).strip_edges()
	if idem_key == "":
		idem_key = _make_idempotency_key("bounty_post", bounty_id, seq_num, actor_npub)
	var case_id = str(params.get("case_id", "")).strip_edges()
	var tx = _record_transfer(poster_wallet, escrow_wallet, amount, "bounty_escrow", idem_key, case_id, bounty_id, ts)
	if not bool(tx.get("ok", false)):
		return tx
	var rec = {
		"bounty_id": bounty_id,
		"case_id": case_id,
		"target_npub": target_npub,
		"poster_wallet": poster_wallet,
		"escrow_wallet": escrow_wallet,
		"claimant_wallet": "",
		"faction_id": faction_id,
		"amount": amount,
		"status": "open",
		"reason": str(params.get("reason", "")).strip_edges(),
		"created_ts": ts,
		"updated_ts": ts,
		"seq": seq_num,
		"node_id": _node_id,
		"actor_npub": actor_npub,
		"idempotency_key": idem_key,
		"settlement_tx_id": "",
	}
	_bounties[bounty_id] = rec
	_order_by_entity["bounty:" + bounty_id] = {"seq": seq_num, "ts": ts, "node_id": _node_id, "id": bounty_id}
	var ev = export_justice_event("bounty_post", rec.duplicate(true), actor_npub, idem_key, ts)
	_pending_events.append(ev)
	return {"ok": true, "status": "applied", "bounty_id": bounty_id, "bounty": rec.duplicate(true), "transfer": tx.get("transfer", {}), "event": ev}

func claim_bounty(
	bounty_id: String,
	claimant_wallet: String,
	actor_npub: String,
	idempotency_key: String = "",
	ts: int = -1
) -> Dictionary:
	if not _bounties.has(bounty_id):
		return {"ok": false, "status": "invalid", "error": "bounty_not_found"}
	var clean_claimant = claimant_wallet.strip_edges()
	if not _is_valid_recipient(clean_claimant):
		return {"ok": false, "status": "rejected_burn", "error": "missing_or_burn_claimant_wallet"}
	var rec: Dictionary = _bounties[bounty_id]
	if str(rec.get("status", "")) != "open":
		return {"ok": false, "status": "duplicate" if str(rec.get("status", "")) == "claimed" else "invalid", "error": "bounty_not_open"}
	var use_ts = _now_ts(ts)
	var seq_num = _next_seq()
	var clean_actor = actor_npub.strip_edges()
	var idem_key = idempotency_key.strip_edges()
	if idem_key == "":
		idem_key = _make_idempotency_key("bounty_claim", bounty_id, seq_num, clean_actor)
	var tx = _record_transfer(
		str(rec.get("escrow_wallet", "")),
		clean_claimant,
		int(rec.get("amount", 0)),
		"bounty_payout",
		idem_key,
		str(rec.get("case_id", "")),
		bounty_id,
		use_ts
	)
	if not bool(tx.get("ok", false)):
		return tx
	rec["status"] = "claimed"
	rec["claimant_wallet"] = clean_claimant
	rec["settlement_tx_id"] = str(tx.get("transfer", {}).get("id", ""))
	rec["updated_ts"] = use_ts
	rec["seq"] = seq_num
	_bounties[bounty_id] = rec
	_order_by_entity["bounty:" + bounty_id] = {"seq": seq_num, "ts": use_ts, "node_id": _node_id, "id": bounty_id}
	var ev = export_justice_event("bounty_claim", rec.duplicate(true), clean_actor, idem_key, use_ts)
	_pending_events.append(ev)
	return {"ok": true, "status": "applied", "bounty_id": bounty_id, "bounty": rec.duplicate(true), "transfer": tx.get("transfer", {}), "event": ev}

func cancel_bounty(
	bounty_id: String,
	actor_npub: String,
	refund_wallet: String = "",
	idempotency_key: String = "",
	ts: int = -1
) -> Dictionary:
	if not _bounties.has(bounty_id):
		return {"ok": false, "status": "invalid", "error": "bounty_not_found"}
	var rec: Dictionary = _bounties[bounty_id]
	if str(rec.get("status", "")) != "open":
		return {"ok": false, "status": "invalid", "error": "bounty_not_open"}
	var target_wallet = refund_wallet.strip_edges()
	if target_wallet == "":
		target_wallet = str(rec.get("poster_wallet", "")).strip_edges()
	if not _is_valid_recipient(target_wallet):
		return {"ok": false, "status": "rejected_burn", "error": "missing_or_burn_refund_wallet"}
	var use_ts = _now_ts(ts)
	var seq_num = _next_seq()
	var clean_actor = actor_npub.strip_edges()
	var idem_key = idempotency_key.strip_edges()
	if idem_key == "":
		idem_key = _make_idempotency_key("bounty_cancel", bounty_id, seq_num, clean_actor)
	var tx = _record_transfer(
		str(rec.get("escrow_wallet", "")),
		target_wallet,
		int(rec.get("amount", 0)),
		"bounty_refund",
		idem_key,
		str(rec.get("case_id", "")),
		bounty_id,
		use_ts
	)
	if not bool(tx.get("ok", false)):
		return tx
	rec["status"] = "cancelled"
	rec["settlement_tx_id"] = str(tx.get("transfer", {}).get("id", ""))
	rec["updated_ts"] = use_ts
	rec["seq"] = seq_num
	_bounties[bounty_id] = rec
	_order_by_entity["bounty:" + bounty_id] = {"seq": seq_num, "ts": use_ts, "node_id": _node_id, "id": bounty_id}
	var ev = export_justice_event("bounty_cancel", rec.duplicate(true), clean_actor, idem_key, use_ts)
	_pending_events.append(ev)
	return {"ok": true, "status": "applied", "bounty_id": bounty_id, "bounty": rec.duplicate(true), "transfer": tx.get("transfer", {}), "event": ev}

func get_bounty(bounty_id: String) -> Dictionary:
	if not _bounties.has(bounty_id):
		return {}
	return _bounties[bounty_id].duplicate(true)

func list_bounties(filter_status: String = "", faction_id: String = "") -> Array:
	var out: Array = []
	var st = filter_status.strip_edges().to_lower()
	var fid = faction_id.strip_edges()
	for key in _bounties.keys():
		var rec: Dictionary = _bounties[key]
		if st != "" and str(rec.get("status", "")) != st:
			continue
		if fid != "" and str(rec.get("faction_id", "")) != fid:
			continue
		out.append(rec.duplicate(true))
	return out

# ---------------------------------------------------------------------------
# Trials & Verdicts
# ---------------------------------------------------------------------------

func convene_trial(
	case_id: String,
	judge_npub: String,
	council_npubs: Array = [],
	ts: int = -1,
	actor_npub: String = ""
) -> Dictionary:
	if not _cases.has(case_id):
		return {"ok": false, "status": "invalid", "error": "case_not_found"}
	var clean_judge = judge_npub.strip_edges()
	if clean_judge == "":
		return {"ok": false, "status": "invalid", "error": "missing_judge"}
	var case_rec: Dictionary = _cases[case_id]
	if str(case_rec.get("status", "")) != "open":
		return {"ok": false, "status": "invalid", "error": "case_not_open"}
	var panel: Array = [clean_judge]
	var clean_council: Array = []
	for member in council_npubs:
		var m = str(member).strip_edges()
		if m != "" and not panel.has(m):
			panel.append(m)
			clean_council.append(m)
	var use_ts = _now_ts(ts)
	var seq_num = _next_seq()
	var use_actor = actor_npub.strip_edges()
	if use_actor == "":
		use_actor = clean_judge
	var trial_rec = {
		"case_id": case_id,
		"judge_npub": clean_judge,
		"council_npubs": clean_council,
		"panel_npubs": panel,
		"votes": {},
		"verdict": "",
		"status": "trial",
		"convened_ts": use_ts,
		"verdict_ts": 0,
		"seq": seq_num,
		"node_id": _node_id,
	}
	_trials[case_id] = trial_rec
	case_rec["status"] = "trial"
	case_rec["updated_ts"] = use_ts
	case_rec["seq"] = seq_num
	_cases[case_id] = case_rec
	_order_by_entity["trial:" + case_id] = {"seq": seq_num, "ts": use_ts, "node_id": _node_id, "id": case_id}
	var idem_key = _make_idempotency_key("trial_convene", case_id, seq_num, use_actor)
	var ev = export_justice_event("trial_convene", trial_rec.duplicate(true), use_actor, idem_key, use_ts)
	_pending_events.append(ev)
	return {"ok": true, "status": "applied", "case_id": case_id, "trial": trial_rec.duplicate(true), "event": ev}

func cast_vote(
	case_id: String,
	voter_npub: String,
	vote: String,
	rationale: String = "",
	ts: int = -1
) -> Dictionary:
	if not _trials.has(case_id):
		return {"ok": false, "status": "invalid", "error": "trial_not_found"}
	var trial_rec: Dictionary = _trials[case_id]
	if str(trial_rec.get("status", "")) != "trial":
		return {"ok": false, "status": "invalid", "error": "trial_not_active"}
	var clean_voter = voter_npub.strip_edges()
	var panel: Array = trial_rec.get("panel_npubs", [])
	if not panel.has(clean_voter):
		return {"ok": false, "status": "invalid", "error": "voter_not_on_panel"}
	var clean_vote = vote.strip_edges().to_lower()
	if not VERDICT_TYPES.has(clean_vote):
		return {"ok": false, "status": "invalid", "error": "invalid_vote"}
	var use_ts = _now_ts(ts)
	var seq_num = _next_seq()
	var votes: Dictionary = trial_rec.get("votes", {})
	votes[clean_voter] = {
		"vote": clean_vote,
		"rationale": rationale.strip_edges(),
		"ts": use_ts,
	}
	trial_rec["votes"] = votes
	trial_rec["seq"] = seq_num
	_trials[case_id] = trial_rec
	_order_by_entity["trial:" + case_id] = {"seq": seq_num, "ts": use_ts, "node_id": _node_id, "id": case_id}
	var idem_key = _make_idempotency_key("trial_vote", case_id + "_" + clean_voter, seq_num, clean_voter)
	var ev = export_justice_event("trial_vote", {
		"case_id": case_id,
		"voter_npub": clean_voter,
		"vote": clean_vote,
		"rationale": rationale.strip_edges(),
		"ts": use_ts,
	}, clean_voter, idem_key, use_ts)
	_pending_events.append(ev)
	return {"ok": true, "status": "applied", "case_id": case_id, "tally": tally_votes(case_id), "event": ev}

func tally_votes(case_id: String) -> Dictionary:
	var tally = {
		"acquitted": 0,
		"fine": 0,
		"restitution": 0,
		"banish": 0,
		"total": 0,
	}
	if not _trials.has(case_id):
		return tally
	var votes: Dictionary = _trials[case_id].get("votes", {})
	for voter in votes.keys():
		var v = str(votes[voter].get("vote", ""))
		if tally.has(v):
			tally[v] = int(tally[v]) + 1
			tally["total"] = int(tally["total"]) + 1
	return tally

func issue_verdict(case_id: String, verdict: String, params: Dictionary = {}) -> Dictionary:
	if not _cases.has(case_id) or not _trials.has(case_id):
		return {"ok": false, "status": "invalid", "error": "case_or_trial_not_found"}
	var clean_verdict = verdict.strip_edges().to_lower()
	if not VERDICT_TYPES.has(clean_verdict):
		return {"ok": false, "status": "invalid", "error": "invalid_verdict"}
	var case_rec: Dictionary = _cases[case_id]
	var trial_rec: Dictionary = _trials[case_id]
	if str(trial_rec.get("status", "")) != "trial":
		return {"ok": false, "status": "invalid", "error": "trial_already_decided"}
	var use_ts = _now_ts(int(params.get("ts", -1)))
	var actor_npub = str(params.get("actor_npub", trial_rec.get("judge_npub", ""))).strip_edges()
	var seq_num = _next_seq()
	var idem_key = str(params.get("idempotency_key", "")).strip_edges()
	if idem_key == "":
		idem_key = _make_idempotency_key("verdict_issue", case_id, seq_num, actor_npub)
	var transfer_res: Dictionary = {}
	var next_status = "guilty"
	var fine_amount = 0
	var restitution_amount = 0
	var recipient_wallet = ""
	var banish_zone = ""
	var banish_until_ts = 0

	if clean_verdict == "acquitted":
		next_status = "acquitted"
	elif clean_verdict == "fine":
		fine_amount = int(params.get("fine_amount", 0))
		var payer_wallet = str(params.get("payer_wallet", case_rec.get("accused_npub", ""))).strip_edges()
		recipient_wallet = str(params.get("treasury_wallet", "")).strip_edges()
		var faction_id = str(case_rec.get("faction_id", ""))
		if not _is_valid_recipient(recipient_wallet):
			return {"ok": false, "status": "rejected_burn", "error": "missing_or_burn_treasury_wallet"}
		transfer_res = _record_transfer(payer_wallet, recipient_wallet, fine_amount, "court_fine", idem_key, case_id, "", use_ts, true, faction_id)
		if not bool(transfer_res.get("ok", false)):
			return transfer_res
		next_status = "settled" if bool(params.get("mark_settled", false)) else "guilty"
	elif clean_verdict == "restitution":
		restitution_amount = int(params.get("restitution_amount", 0))
		var r_payer = str(params.get("payer_wallet", case_rec.get("accused_npub", ""))).strip_edges()
		recipient_wallet = str(params.get("victim_wallet", "")).strip_edges()
		if not _is_valid_recipient(recipient_wallet):
			return {"ok": false, "status": "rejected_burn", "error": "missing_or_burn_victim_wallet"}
		transfer_res = _record_transfer(r_payer, recipient_wallet, restitution_amount, "court_restitution", idem_key, case_id, "", use_ts)
		if not bool(transfer_res.get("ok", false)):
			return transfer_res
		next_status = "settled"
	elif clean_verdict == "banish":
		banish_zone = str(params.get("banish_zone", case_rec.get("faction_id", ""))).strip_edges()
		banish_until_ts = int(params.get("banish_until_ts", 0))
		next_status = "guilty"

	case_rec["status"] = next_status
	case_rec["verdict"] = clean_verdict
	case_rec["fine_amount"] = fine_amount
	case_rec["restitution_amount"] = restitution_amount
	case_rec["recipient_wallet"] = recipient_wallet
	case_rec["banish_zone"] = banish_zone
	case_rec["banish_until_ts"] = banish_until_ts
	case_rec["updated_ts"] = use_ts
	case_rec["seq"] = seq_num
	_cases[case_id] = case_rec

	trial_rec["verdict"] = clean_verdict
	trial_rec["status"] = next_status
	trial_rec["verdict_ts"] = use_ts
	trial_rec["seq"] = seq_num
	_trials[case_id] = trial_rec

	_order_by_entity["case:" + case_id] = {"seq": seq_num, "ts": use_ts, "node_id": _node_id, "id": case_id}
	_order_by_entity["trial:" + case_id] = {"seq": seq_num, "ts": use_ts, "node_id": _node_id, "id": case_id}

	var ev_data = {
		"case_id": case_id,
		"verdict": clean_verdict,
		"status": next_status,
		"fine_amount": fine_amount,
		"restitution_amount": restitution_amount,
		"recipient_wallet": recipient_wallet,
		"payer_wallet": str(params.get("payer_wallet", case_rec.get("accused_npub", ""))).strip_edges(),
		"banish_zone": banish_zone,
		"banish_until_ts": banish_until_ts,
		"faction_id": str(case_rec.get("faction_id", "")),
	}
	var ev = export_justice_event("verdict_issue", ev_data, actor_npub, idem_key, use_ts)
	_pending_events.append(ev)
	return {
		"ok": true,
		"status": "applied",
		"case_id": case_id,
		"verdict": clean_verdict,
		"case": case_rec.duplicate(true),
		"trial": trial_rec.duplicate(true),
		"transfer": transfer_res.get("transfer", {}),
		"event": ev,
	}

func settle_case(case_id: String, actor_npub: String, ts: int = -1) -> Dictionary:
	if not _cases.has(case_id):
		return {"ok": false, "status": "invalid", "error": "case_not_found"}
	var rec: Dictionary = _cases[case_id]
	if str(rec.get("status", "")) != "guilty":
		return {"ok": false, "status": "invalid", "error": "case_not_guilty"}
	var use_ts = _now_ts(ts)
	var seq_num = _next_seq()
	rec["status"] = "settled"
	rec["updated_ts"] = use_ts
	rec["seq"] = seq_num
	_cases[case_id] = rec
	if _trials.has(case_id):
		var tr: Dictionary = _trials[case_id]
		tr["status"] = "settled"
		tr["seq"] = seq_num
		_trials[case_id] = tr
	return {"ok": true, "status": "applied", "case_id": case_id, "case": rec.duplicate(true)}

func get_trial(case_id: String) -> Dictionary:
	if not _trials.has(case_id):
		return {}
	return _trials[case_id].duplicate(true)

# ---------------------------------------------------------------------------
# Federation Export / Import (kind 30078, LWW seq > ts > node_id > id)
# ---------------------------------------------------------------------------

func export_justice_event(
	event_type: String,
	data: Dictionary,
	actor_npub: String,
	idempotency_key: String = "",
	ts: int = -1
) -> Dictionary:
	var use_ts = _now_ts(ts)
	var seq_num = _seq if _seq > 0 else _next_seq()
	var clean_actor = actor_npub.strip_edges()
	var idem_key = idempotency_key.strip_edges()
	if idem_key == "":
		idem_key = _make_idempotency_key(event_type, _instance_id, seq_num, clean_actor)
	var payload = {
		"seq": seq_num,
		"instance": _instance_id,
		"ts": use_ts,
		"type": event_type,
		"prev": _last_event_id,
		"data": data.duplicate(true),
	}
	var content = JSON.stringify(payload)
	var hash_input = "%d|%s|%d|%s|%s" % [FED_KIND, clean_actor, use_ts, idem_key, content]
	var event_id = hash_input.sha256_text()
	_last_event_id = event_id
	_record_applied_id(event_id)
	return {
		"id": event_id,
		"kind": FED_KIND,
		"pubkey": clean_actor,
		"created_at": use_ts,
		"tags": [
			["d", FED_D_TAG],
			["t", FED_T_TAG],
			["node", _node_id],
			["idempotency-key", idem_key],
			["actor-npub", clean_actor],
		],
		"content": content,
		"payload": payload,
		"sig": "",
	}

func drain_pending_events() -> Array:
	var out = _pending_events.duplicate(true)
	_pending_events.clear()
	return out

func import_justice_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "status": "invalid", "error": "invalid_kind"}
	var tags_raw = event.get("tags", [])
	if not (tags_raw is Array):
		return {"ok": false, "status": "invalid", "error": "missing_tags"}
	var tags: Array = tags_raw
	if _extract_tag(tags, "d") != FED_D_TAG:
		return {"ok": false, "status": "invalid", "error": "invalid_d_tag"}
	if _extract_tag(tags, "t") != FED_T_TAG:
		return {"ok": false, "status": "invalid", "error": "invalid_t_tag"}
	var remote_node = _extract_tag(tags, "node")
	var idem_key = _extract_tag(tags, "idempotency-key")
	var actor_npub = _extract_tag(tags, "actor-npub")
	if remote_node == "" or idem_key == "" or actor_npub == "":
		return {"ok": false, "status": "invalid", "error": "missing_required_tag"}
	var event_id = str(event.get("id", "")).strip_edges()
	if event_id == "":
		return {"ok": false, "status": "invalid", "error": "missing_event_id"}
	if _applied_id_set.has(event_id):
		return {"ok": false, "status": "duplicate", "id": event_id}

	var payload: Dictionary = {}
	if event.has("payload") and event["payload"] is Dictionary:
		payload = event["payload"]
	elif event.has("content"):
		var parsed = JSON.parse_string(str(event["content"]))
		if parsed is Dictionary:
			payload = parsed
	if payload.is_empty() or not payload.has("seq") or not payload.has("type") or not payload.has("data"):
		return {"ok": false, "status": "invalid", "error": "invalid_payload"}
	var ev_type = str(payload.get("type", ""))
	var ev_seq = int(payload.get("seq", 0))
	var ev_ts = int(payload.get("ts", event.get("created_at", 0)))
	var ev_data_raw = payload.get("data", {})
	if not (ev_data_raw is Dictionary):
		return {"ok": false, "status": "invalid", "error": "invalid_data"}
	var ev_data: Dictionary = ev_data_raw

	var entity_key = ""
	if ev_type in ["crime_file", "crime_review", "crime_dismiss"]:
		entity_key = "case:" + str(ev_data.get("case_id", ""))
	elif ev_type in ["bounty_post", "bounty_claim", "bounty_cancel"]:
		entity_key = "bounty:" + str(ev_data.get("bounty_id", ""))
	elif ev_type in ["trial_convene", "trial_vote"]:
		entity_key = "trial:" + str(ev_data.get("case_id", ""))
	elif ev_type == "verdict_issue":
		entity_key = "case:" + str(ev_data.get("case_id", ""))
	else:
		return {"ok": false, "status": "invalid", "error": "unknown_event_type"}

	if entity_key.ends_with(":"):
		return {"ok": false, "status": "invalid", "error": "missing_entity_id"}

	# No-burn validation before mutating state or recording dedup id.
	if ev_type == "bounty_post":
		if not _is_valid_recipient(str(ev_data.get("poster_wallet", ""))) or not _is_valid_recipient(str(ev_data.get("escrow_wallet", ""))):
			return {"ok": false, "status": "rejected_burn", "error": "invalid_bounty_wallets"}
	elif ev_type == "bounty_claim":
		if not _is_valid_recipient(str(ev_data.get("claimant_wallet", ""))):
			return {"ok": false, "status": "rejected_burn", "error": "invalid_claimant_wallet"}
	elif ev_type == "bounty_cancel":
		if not _is_valid_recipient(str(ev_data.get("poster_wallet", ""))):
			return {"ok": false, "status": "rejected_burn", "error": "invalid_refund_wallet"}
	elif ev_type == "verdict_issue":
		var vd = str(ev_data.get("verdict", ""))
		if vd in ["fine", "restitution"] and not _is_valid_recipient(str(ev_data.get("recipient_wallet", ""))):
			return {"ok": false, "status": "rejected_burn", "error": "missing_or_burn_verdict_recipient"}

	var incoming_order = {"seq": ev_seq, "ts": ev_ts, "node_id": remote_node, "id": event_id}
	var existing_order: Dictionary = _order_by_entity.get(entity_key, {})
	if not _is_newer_order(incoming_order, existing_order):
		_record_applied_id(event_id)
		return {"ok": false, "status": "stale", "id": event_id, "entity_key": entity_key}

	# Apply state mutation.
	if ev_type in ["crime_file", "crime_review", "crime_dismiss"]:
		var cid = str(ev_data.get("case_id", ""))
		var restored = _deserialize_case(ev_data)
		restored["seq"] = ev_seq
		restored["node_id"] = remote_node
		_cases[cid] = restored
	elif ev_type in ["bounty_post", "bounty_claim", "bounty_cancel"]:
		var bid = str(ev_data.get("bounty_id", ""))
		var bcopy = ev_data.duplicate(true)
		bcopy["seq"] = ev_seq
		bcopy["node_id"] = remote_node
		_bounties[bid] = bcopy
	elif ev_type == "trial_convene":
		var tcid = str(ev_data.get("case_id", ""))
		var tcopy = ev_data.duplicate(true)
		tcopy["seq"] = ev_seq
		tcopy["node_id"] = remote_node
		_trials[tcid] = tcopy
		if _cases.has(tcid):
			var c_ref: Dictionary = _cases[tcid]
			c_ref["status"] = "trial"
			_cases[tcid] = c_ref
	elif ev_type == "trial_vote":
		var vcid = str(ev_data.get("case_id", ""))
		if _trials.has(vcid):
			var tr_ref: Dictionary = _trials[vcid]
			var vmap: Dictionary = tr_ref.get("votes", {})
			vmap[str(ev_data.get("voter_npub", actor_npub))] = {
				"vote": str(ev_data.get("vote", "")),
				"rationale": str(ev_data.get("rationale", "")),
				"ts": ev_ts,
			}
			tr_ref["votes"] = vmap
			tr_ref["seq"] = ev_seq
			_trials[vcid] = tr_ref
	elif ev_type == "verdict_issue":
		var vc_id = str(ev_data.get("case_id", ""))
		var v_name = str(ev_data.get("verdict", ""))
		var v_status = str(ev_data.get("status", "guilty"))
		var v_recip = str(ev_data.get("recipient_wallet", ""))
		if v_name == "fine":
			var f_amt = int(ev_data.get("fine_amount", 0))
			if f_amt > 0:
				_record_transfer(str(ev_data.get("payer_wallet", "")), v_recip, f_amt, "court_fine", idem_key, vc_id, "", ev_ts, true, str(ev_data.get("faction_id", "")))
		elif v_name == "restitution":
			var r_amt = int(ev_data.get("restitution_amount", 0))
			if r_amt > 0:
				_record_transfer(str(ev_data.get("payer_wallet", "")), v_recip, r_amt, "court_restitution", idem_key, vc_id, "", ev_ts)
		if _cases.has(vc_id):
			var cr: Dictionary = _cases[vc_id]
			cr["status"] = v_status
			cr["verdict"] = v_name
			cr["fine_amount"] = int(ev_data.get("fine_amount", 0))
			cr["restitution_amount"] = int(ev_data.get("restitution_amount", 0))
			cr["recipient_wallet"] = v_recip
			cr["banish_zone"] = str(ev_data.get("banish_zone", ""))
			cr["banish_until_ts"] = int(ev_data.get("banish_until_ts", 0))
			cr["seq"] = ev_seq
			cr["node_id"] = remote_node
			_cases[vc_id] = cr
		if _trials.has(vc_id):
			var tr2: Dictionary = _trials[vc_id]
			tr2["verdict"] = v_name
			tr2["status"] = v_status
			tr2["verdict_ts"] = ev_ts
			tr2["seq"] = ev_seq
			_trials[vc_id] = tr2

	_order_by_entity[entity_key] = incoming_order
	if ev_seq > _seq:
		_seq = ev_seq
	_record_applied_id(event_id)
	return {"ok": true, "status": "applied", "id": event_id, "entity_key": entity_key, "type": ev_type}

# ---------------------------------------------------------------------------
# Controller / KBM UI Snapshot
# ---------------------------------------------------------------------------

func build_docket_ui_snapshot(selected_case_id: String = "", selected_bounty_id: String = "") -> Dictionary:
	var open_cases = 0
	var trial_cases = 0
	var closed_cases = 0
	var case_rows: Array = []
	for key in _cases.keys():
		var c: Dictionary = _cases[key]
		var st = str(c.get("status", "open"))
		if st == "open":
			open_cases += 1
		elif st == "trial":
			trial_cases += 1
		else:
			closed_cases += 1
		case_rows.append({
			"case_id": str(c.get("case_id", "")),
			"crime_type": str(c.get("crime_type", "")),
			"accused_npub": str(c.get("accused_npub", "")),
			"faction_id": str(c.get("faction_id", "")),
			"pos": _pos_to_dict(_normalize_pos(c.get("pos", Vector2i.ZERO))),
			"status": st,
			"verdict": str(c.get("verdict", "")),
		})
	var open_bounties = 0
	var bounty_rows: Array = []
	for bkey in _bounties.keys():
		var b: Dictionary = _bounties[bkey]
		var bst = str(b.get("status", "open"))
		if bst == "open":
			open_bounties += 1
		bounty_rows.append({
			"bounty_id": str(b.get("bounty_id", "")),
			"target_npub": str(b.get("target_npub", "")),
			"faction_id": str(b.get("faction_id", "")),
			"amount": int(b.get("amount", 0)),
			"status": bst,
		})
	var sel_case: Dictionary = get_crime(selected_case_id) if selected_case_id != "" else {}
	var sel_bounty: Dictionary = get_bounty(selected_bounty_id) if selected_bounty_id != "" else {}
	var sel_case_status = str(sel_case.get("status", ""))
	return {
		"schema_version": SCHEMA_VERSION,
		"node_id": _node_id,
		"director_autorun": _director_autorun,
		"tabs": ["cases", "bounties", "trials", "ledger"],
		"focus_order": ["tab_bar", "filter_bar", "docket_list", "detail_panel", "action_bar"],
		"bindings": {
			"confirm": {"kbm": "Enter", "pad": "A"},
			"back": {"kbm": "Escape", "pad": "B"},
			"next_tab": {"kbm": "Tab", "pad": "RB"},
			"prev_tab": {"kbm": "Shift+Tab", "pad": "LB"},
		},
		"counts": {
			"cases_total": _cases.size(),
			"cases_open": open_cases,
			"cases_trial": trial_cases,
			"cases_closed": closed_cases,
			"bounties_total": _bounties.size(),
			"bounties_open": open_bounties,
			"ledger_entries": _ledger.size(),
		},
		"cases": case_rows,
		"bounties": bounty_rows,
		"selected_case": _serialize_case(sel_case) if not sel_case.is_empty() else {},
		"selected_bounty": sel_bounty,
		"actions": {
			"can_review": sel_case_status in ["open", "trial"],
			"can_dismiss": sel_case_status in ["open", "trial"],
			"can_convene_trial": sel_case_status == "open",
			"can_issue_verdict": sel_case_status == "trial",
			"can_claim_bounty": str(sel_bounty.get("status", "")) == "open",
			"can_cancel_bounty": str(sel_bounty.get("status", "")) == "open",
		},
	}

# ---------------------------------------------------------------------------
# JSON-Safe Serialization (Zero FileAccess / user:// I/O)
# ---------------------------------------------------------------------------

func _serialize_case(rec: Dictionary) -> Dictionary:
	var out = rec.duplicate(true)
	if out.has("pos"):
		out["pos"] = _pos_to_dict(_normalize_pos(out["pos"]))
	return out

func _deserialize_case(raw: Dictionary) -> Dictionary:
	var out = raw.duplicate(true)
	out["pos"] = _normalize_pos(out.get("pos", Vector2i.ZERO))
	return out

func to_dict() -> Dictionary:
	var ser_cases: Dictionary = {}
	for k in _cases.keys():
		ser_cases[k] = _serialize_case(_cases[k])
	return {
		"schema_version": SCHEMA_VERSION,
		"node_id": _node_id,
		"instance_id": _instance_id,
		"seq": _seq,
		"last_event_id": _last_event_id,
		"director_autorun": _director_autorun,
		"cases": ser_cases,
		"bounties": _bounties.duplicate(true),
		"trials": _trials.duplicate(true),
		"ledger": _ledger.duplicate(true),
		"wallets": _wallets.duplicate(true),
		"treasuries": _treasuries.duplicate(true),
		"applied_ids": _applied_ids.duplicate(true),
		"order_by_entity": _order_by_entity.duplicate(true),
	}

func from_dict(data: Dictionary) -> bool:
	if not (data is Dictionary) or data.is_empty():
		return false
	_node_id = str(data.get("node_id", NODE_ID_DEFAULT))
	_instance_id = str(data.get("instance_id", "default"))
	_seq = int(data.get("seq", 0))
	_last_event_id = str(data.get("last_event_id", ""))
	_director_autorun = bool(data.get("director_autorun", DIRECTOR_AUTORUN_DEFAULT))

	_cases.clear()
	var raw_cases = data.get("cases", {})
	if raw_cases is Dictionary:
		for k in raw_cases.keys():
			if raw_cases[k] is Dictionary:
				_cases[str(k)] = _deserialize_case(raw_cases[k])

	_bounties = data.get("bounties", {}).duplicate(true) if data.get("bounties", {}) is Dictionary else {}
	_trials = data.get("trials", {}).duplicate(true) if data.get("trials", {}) is Dictionary else {}
	_ledger = data.get("ledger", []).duplicate(true) if data.get("ledger", []) is Array else []
	_wallets = data.get("wallets", {}).duplicate(true) if data.get("wallets", {}) is Dictionary else {}
	_treasuries = data.get("treasuries", {}).duplicate(true) if data.get("treasuries", {}) is Dictionary else {}
	_order_by_entity = data.get("order_by_entity", {}).duplicate(true) if data.get("order_by_entity", {}) is Dictionary else {}

	_applied_ids.clear()
	_applied_id_set.clear()
	var raw_ids = data.get("applied_ids", [])
	if raw_ids is Array:
		for item in raw_ids:
			_record_applied_id(str(item))
	return true

# ---------------------------------------------------------------------------
# Headless Selftest (Godot 4.8 trap-safe: load() + untyped vars)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/justice_court.gd")
	if _script == null:
		errors.append("failed to load res://scripts/justice_court.gd")
		return errors
	var jc = _script.new("argutara", "selftest")
	if jc.get_director_autorun() != false:
		errors.append("director_autorun default must be false")

	# Uniform tax check.
	if abs(jc.get_uniform_tax_rate("fascist") - 0.10) > 0.0001:
		errors.append("fascist tax rate mismatch")
	if abs(jc.get_uniform_tax_rate("oligarchy") - 0.01) > 0.0001:
		errors.append("oligarchy tax rate mismatch")
	if abs(jc.get_uniform_tax_rate("wilderness") - 0.0) > 0.0001:
		errors.append("wilderness tax rate mismatch")
	if abs(jc.get_uniform_tax_rate("republic") - 0.05) > 0.0001:
		errors.append("default tax rate mismatch")

	# Wallet setup.
	jc.set_wallet_balance("wallet_accused", 500)
	jc.set_wallet_balance("wallet_victim", 100)
	jc.set_wallet_balance("wallet_poster", 300)
	jc.set_wallet_balance("wallet_hunter", 50)
	jc.set_treasury_balance("faction_alpha", 200)

	# 1. Crime docket CRUD.
	var filed = jc.file_crime({
		"crime_type": "theft",
		"accused_npub": "npub1accused",
		"accuser_npub": "npub1victim",
		"faction_id": "faction_alpha",
		"pos": Vector2i(12, -8),
		"evidence_refs": ["log:chest_1"],
		"summary": "Took iron ingots",
		"ts": 1000,
	})
	if not bool(filed.get("ok", false)):
		errors.append("file_crime failed")
	var cid = str(filed.get("case_id", ""))
	var reviewed = jc.review_crime(cid, "npub1guard", "Confirmed witness log", ["log:guard_2"], 1010)
	if not bool(reviewed.get("ok", false)):
		errors.append("review_crime failed")
	var bad_crime = jc.file_crime({
		"crime_type": "invalid_type",
		"accused_npub": "npub1x",
		"accuser_npub": "npub1y",
		"faction_id": "faction_alpha",
	})
	if bool(bad_crime.get("ok", false)):
		errors.append("invalid crime_type should fail")

	# Dismiss flow on a second case.
	var filed2 = jc.file_crime({
		"crime_type": "trespass",
		"accused_npub": "npub1wanderer",
		"accuser_npub": "npub1farmer",
		"faction_id": "faction_alpha",
		"pos": Vector2i(4, 9),
		"ts": 1015,
	})
	var cid2 = str(filed2.get("case_id", ""))
	var dis = jc.dismiss_crime(cid2, "npub1judge", "insufficient_evidence", 1020)
	if str(dis.get("case", {}).get("status", "")) != "dismissed":
		errors.append("dismiss_crime did not set dismissed status")

	# 2. Bounties with strict escrow (no burned money).
	var b_burn = jc.post_bounty({
		"poster_wallet": "burn",
		"target_npub": "npub1accused",
		"faction_id": "faction_alpha",
		"amount": 50,
	})
	if str(b_burn.get("status", "")) != "rejected_burn":
		errors.append("burn poster_wallet should return rejected_burn")
	var b1 = jc.post_bounty({
		"poster_wallet": "wallet_poster",
		"target_npub": "npub1accused",
		"faction_id": "faction_alpha",
		"case_id": cid,
		"amount": 100,
		"ts": 1030,
	})
	if not bool(b1.get("ok", false)) or jc.get_wallet_balance("wallet_poster") != 200:
		errors.append("post_bounty escrow debit failed")
	var bid1 = str(b1.get("bounty_id", ""))
	var c_burn = jc.claim_bounty(bid1, "void", "npub1hunter", "", 1040)
	if str(c_burn.get("status", "")) != "rejected_burn":
		errors.append("claim_bounty with void wallet should return rejected_burn")
	var c_ok = jc.claim_bounty(bid1, "wallet_hunter", "npub1hunter", "idem_claim_1", 1045)
	if not bool(c_ok.get("ok", false)) or jc.get_wallet_balance("wallet_hunter") != 150:
		errors.append("claim_bounty payout failed")
	var c_dup = jc.claim_bounty(bid1, "wallet_hunter", "npub1hunter", "idem_claim_1", 1046)
	if bool(c_dup.get("ok", false)):
		errors.append("double claim_bounty must be rejected")

	# Cancel & refund bounty.
	var b2 = jc.post_bounty({
		"poster_wallet": "wallet_poster",
		"target_npub": "npub1other",
		"faction_id": "faction_alpha",
		"amount": 60,
		"ts": 1050,
	})
	var bid2 = str(b2.get("bounty_id", ""))
	var cancel_ok = jc.cancel_bounty(bid2, "npub1poster", "", "", 1055)
	if not bool(cancel_ok.get("ok", false)) or jc.get_wallet_balance("wallet_poster") != 200:
		errors.append("cancel_bounty refund failed")

	# 3. Trial, votes & verdict routing.
	var tr = jc.convene_trial(cid, "npub1judge", ["npub1c1", "npub1c2"], 1060)
	if not bool(tr.get("ok", false)):
		errors.append("convene_trial failed")
	var v1 = jc.cast_vote(cid, "npub1judge", "restitution", "return stolen value", 1065)
	var v2 = jc.cast_vote(cid, "npub1c1", "restitution", "agree", 1066)
	if not bool(v1.get("ok", false)) or not bool(v2.get("ok", false)):
		errors.append("cast_vote failed")
	var v_burn = jc.issue_verdict(cid, "restitution", {
		"payer_wallet": "wallet_accused",
		"victim_wallet": "",
		"restitution_amount": 80,
		"ts": 1070,
	})
	if str(v_burn.get("status", "")) != "rejected_burn":
		errors.append("restitution with missing victim wallet must return rejected_burn")
	var v_ok = jc.issue_verdict(cid, "restitution", {
		"payer_wallet": "wallet_accused",
		"victim_wallet": "wallet_victim",
		"restitution_amount": 80,
		"ts": 1075,
	})
	if not bool(v_ok.get("ok", false)) or jc.get_wallet_balance("wallet_victim") != 180 or jc.get_wallet_balance("wallet_accused") != 420:
		errors.append("restitution routing failed")

	# Fine verdict routed to faction treasury.
	var filed3 = jc.file_crime({
		"crime_type": "tax_evasion",
		"accused_npub": "npub1accused",
		"accuser_npub": "npub1clerk",
		"faction_id": "faction_alpha",
		"pos": Vector2i(0, 0),
		"ts": 1080,
	})
	var cid3 = str(filed3.get("case_id", ""))
	jc.convene_trial(cid3, "npub1judge", [], 1085)
	var f_ok = jc.issue_verdict(cid3, "fine", {
		"payer_wallet": "wallet_accused",
		"treasury_wallet": "treasury:faction_alpha",
		"fine_amount": 50,
		"ts": 1090,
	})
	if not bool(f_ok.get("ok", false)) or jc.get_treasury_balance("faction_alpha") != 250:
		errors.append("fine routing to faction treasury failed")

	# 4. Federation export/import: applied, duplicate, stale, invalid, rejected_burn.
	var peer = _script.new("hybrid", "selftest")
	var pending = jc.drain_pending_events()
	if pending.is_empty():
		errors.append("drain_pending_events returned empty")
	var ev0: Dictionary = pending[0]
	var imp_ok = peer.import_justice_event(ev0)
	if str(imp_ok.get("status", "")) != "applied":
		errors.append("peer import expected applied, got " + str(imp_ok.get("status", "")))
	var imp_dup = peer.import_justice_event(ev0)
	if str(imp_dup.get("status", "")) != "duplicate":
		errors.append("peer re-import expected duplicate")
	var imp_bad = peer.import_justice_event({"kind": 1, "tags": []})
	if str(imp_bad.get("status", "")) != "invalid":
		errors.append("bad kind expected invalid")

	# Stale event test (lower seq).
	var stale_ev = {
		"id": "stale_ev_id_1",
		"kind": 30078,
		"pubkey": "npub1old",
		"created_at": 500,
		"tags": [
			["d", "argutara-justice"],
			["t", "argutus-fed"],
			["node", "vanilla"],
			["idempotency-key", "idem_stale"],
			["actor-npub", "npub1old"],
		],
		"payload": {
			"seq": 1,
			"instance": "selftest",
			"ts": 500,
			"type": "crime_file",
			"prev": "",
			"data": {
				"case_id": cid,
				"crime_type": "theft",
				"accused_npub": "npub1accused",
				"accuser_npub": "npub1victim",
				"faction_id": "faction_alpha",
				"pos": {"x": 0, "z": 0},
				"status": "open",
			},
		},
	}
	var imp_stale = peer.import_justice_event(stale_ev)
	if str(imp_stale.get("status", "")) != "stale":
		errors.append("older event expected stale, got " + str(imp_stale.get("status", "")))

	# Rejected burn event test.
	var burn_ev = {
		"id": "burn_ev_id_1",
		"kind": 30078,
		"pubkey": "npub1bad",
		"created_at": 2000,
		"tags": [
			["d", "argutara-justice"],
			["t", "argutus-fed"],
			["node", "vanilla"],
			["idempotency-key", "idem_burn"],
			["actor-npub", "npub1bad"],
		],
		"payload": {
			"seq": 999,
			"instance": "selftest",
			"ts": 2000,
			"type": "bounty_claim",
			"prev": "",
			"data": {
				"bounty_id": bid1,
				"claimant_wallet": "burn",
				"status": "claimed",
			},
		},
	}
	var imp_burn = peer.import_justice_event(burn_ev)
	if str(imp_burn.get("status", "")) != "rejected_burn":
		errors.append("burn event expected rejected_burn, got " + str(imp_burn.get("status", "")))

	# 5. UI snapshot & JSON-safe roundtrip.
	var snap = jc.build_docket_ui_snapshot(cid, bid1)
	if not snap.has("tabs") or not snap.has("bindings") or not snap.has("actions"):
		errors.append("build_docket_ui_snapshot missing required keys")
	var json_str = JSON.stringify(jc.to_dict())
	var parsed = JSON.parse_string(json_str)
	if not (parsed is Dictionary):
		errors.append("to_dict JSON roundtrip parse failed")
	else:
		var restored = _script.new()
		if not restored.from_dict(parsed):
			errors.append("from_dict failed")
		elif restored.get_crime(cid).is_empty():
			errors.append("from_dict lost crime record")

	return errors
