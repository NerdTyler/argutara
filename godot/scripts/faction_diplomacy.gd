class_name FactionDiplomacy
extends RefCounted
## Federation-serializable faction diplomacy (Remaining Lane 1):
## alliances, truces, vassalages, wars, peace treaties, and no-burn tribute/reparations.
## Standalone, main.gd-free module on branch contrib/gemini/faction-diplomacy.
##
## Conventions matched to NerdTyler/argutara (f7bb93a), argutus-market (7bb917d),
## and Argutus-factions (24fd1d2):
## - Canonical sorted faction pair key: "<a>::<b>" (immutable IDs).
## - Outer Nostr envelope: {id, pubkey, kind: 30078, created_at, tags, content, sig}
##   tags: [["d", "argutara-diplomacy"], ["t", "argutus-fed"], ["node", node_id]]
## - Inner payload: {seq, instance, ts, type, prev, data} with idempotency-key & actor-npub.
## - Bounded dedup cursor: MAX_APPLIED_IDS := 8192 (FIFO eviction).
## - LWW conflict resolution: seq > ts > node_id > id.
## - No burned money: tribute/reparation strictly rejects missing treasury recipients.
## - Director auto-run default OFF (director_enabled := false).
## - Tyler ruling (docs/PLUGIN_SCOPE.md §1): R67 — war-lapse auto-peace is
##   ABOLISHED. expire_treaties() NEVER ends a war; war persists until an
##   explicit make_peace()/set_relation(). Government diplomacy rules are
##   enforced when governments are supplied via opts (backward-compatible
##   defaults: unknown government = no government restriction, so legacy
##   callers keep working — the integrator should pass governments).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "diplomacy"

const REL_NEUTRAL := "neutral"
const REL_TRUCE := "truce"
const REL_ALLY := "ally"
const REL_VASSAL := "vassal"
const REL_WAR := "war"
const VALID_RELATIONS := [REL_NEUTRAL, REL_TRUCE, REL_ALLY, REL_VASSAL, REL_WAR]

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"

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

# Government diplomacy limits (§1, locked). Truce caps in days; -1 = no cap.
const GOV_ALIASES := {
	"fascist_regime": "fascist", "merchant_oligarchy": "oligarchy",
	"anarchist_free_association": "anarchist", "free_association": "anarchist",
	"military_dictatorship": "junta", "dictatorship": "junta",
	"feudal_pact": "feudal",
}
const TRUCE_MAX_DAYS := {"warband": 3, "anarchist": 1}
const DEFAULT_TRUCE_DAYS := 3
const FASCIST_ALLY_BANS := ["republic", "collective", "anarchist"]
const ETHNOSTATE_SHARE := 0.9

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Canonical pair_key ("<a>::<b>") -> {a, b, relation, overlord, expires_day, since_day}
var relations: Dictionary = {}

## Pending treaty proposals keyed by proposal_id -> Dictionary.
var proposals: Dictionary = {}

## Append-only ledger matching ArgutusSystems.ledger shape: {from, to, amount, reason}.
var ledger: Array = []

## Bounded FIFO applied-ID cursor (SyncCursor.java parity, max 8192).
var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}
var _next_proposal_id: int = 1


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

static func pair_key(faction_a: String, faction_b: String) -> String:
	var a = faction_a.strip_edges()
	var b = faction_b.strip_edges()
	return (a + "::" + b) if a <= b else (b + "::" + a)


static func tax_rate_for_government(government: String) -> int:
	var gov = government.strip_edges().to_lower()
	if gov.is_empty() or gov == "wilderness" or gov == "none":
		return 0
	return int(TAX_RATES.get(gov, 0))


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


func _append_ledger(from_key: String, to_key: String, amount: int, reason: String) -> void:
	ledger.append({"from": from_key, "to": to_key, "amount": amount, "reason": reason})


# ---------------------------------------------------------------------------
# Relation state machine & treaty lifecycle
# ---------------------------------------------------------------------------

static func normalize_government(government: String) -> String:
	var g = government.strip_edges().to_lower().replace(" ", "_").replace("-", "_")
	return str(GOV_ALIASES.get(g, g))


# Majority share of demon+tiefling in a composition dict {race: share 0..1}.
# "Majority-Demon/Tiefling" (§1) is read as combined share > 50% (flagged in
# docs/FACTION_DIPLOMACY.md — plugins do not disambiguate combined vs either).
static func _demon_tiefling_share(composition: Dictionary) -> float:
	return float(composition.get("demon", 0.0)) + float(composition.get("tiefling", 0.0))


# Ethnostate race for a side: explicit opts value, else a >=90% composition race.
static func _ethnostate_race(opts: Dictionary, side: String) -> String:
	var explicit = str(opts.get("ethnostate_race_" + side, "")).strip_edges().to_lower()
	if not explicit.is_empty():
		return explicit
	var comp = opts.get("composition_" + side, {})
	if comp is Dictionary:
		for race in comp.keys():
			if float(comp[race]) >= ETHNOSTATE_SHARE:
				return str(race).strip_edges().to_lower()
	return ""


# Government rules for a proposed relation (§1). opts keys (all optional):
# government_a/government_b (or gov_a/gov_b), composition_a/composition_b
# {race: share}, ethnostate_race_a/b, cursed_theocracy_a/b (bool),
# declarer (faction id, for war). Returns {"ok": bool, "reason": String}.
func validate_government_rules(faction_a: String, faction_b: String, rel: String,
		day: int, expires_day: int, opts: Dictionary = {}) -> Dictionary:
	var gov_a = normalize_government(str(opts.get("government_a", opts.get("gov_a", ""))))
	var gov_b = normalize_government(str(opts.get("government_b", opts.get("gov_b", ""))))
	var govs = [gov_a, gov_b]
	if rel == REL_WAR:
		# Anarchist: cannot declare formal war. With a named declarer only the
		# declarer's government gates; without one, either side blocks.
		var declarer = str(opts.get("declarer", "")).strip_edges()
		if declarer == faction_a and gov_a == "anarchist":
			return {"ok": false, "reason": "anarchist_no_formal_war"}
		if declarer == faction_b and gov_b == "anarchist":
			return {"ok": false, "reason": "anarchist_no_formal_war"}
		if declarer.is_empty() and "anarchist" in govs:
			return {"ok": false, "reason": "anarchist_no_formal_war"}
		return {"ok": true, "reason": ""}
	if rel == REL_TRUCE:
		for gov in govs:
			if TRUCE_MAX_DAYS.has(gov):
				if expires_day < 0:
					return {"ok": false, "reason": "truce_must_expire_" + gov}
				if expires_day - day > int(TRUCE_MAX_DAYS[gov]):
					return {"ok": false, "reason": "truce_exceeds_" + gov + "_limit"}
		return {"ok": true, "reason": ""}
	if rel == REL_ALLY or rel == REL_VASSAL:
		# Warband: truces only, no alliances. Anarchist: no binding alliances.
		if "warband" in govs:
			return {"ok": false, "reason": "warband_no_alliances"}
		if "anarchist" in govs:
			return {"ok": false, "reason": "anarchist_no_binding_alliances"}
		if rel == REL_ALLY:
			# Fascist cannot ally Republic/Collective/Anarchist (either direction).
			if (gov_a == "fascist" and gov_b in FASCIST_ALLY_BANS) or \
					(gov_b == "fascist" and gov_a in FASCIST_ALLY_BANS):
				return {"ok": false, "reason": "fascist_alliance_ban"}
			# Theocracy cannot ally majority-Demon/Tiefling. Cursed Theocracy
			# (§1) flips the lock: never a normal Theocracy, Demon/Tiefling ok.
			for side in ["a", "b"]:
				var gov = gov_a if side == "a" else gov_b
				var other_gov = gov_b if side == "a" else gov_a
				var other = "b" if side == "a" else "a"
				if gov != "theocracy":
					continue
				if bool(opts.get("cursed_theocracy_" + side, false)):
					if other_gov == "theocracy" and not bool(opts.get("cursed_theocracy_" + other, false)):
						return {"ok": false, "reason": "cursed_theocracy_alliance_lock"}
					continue
				var comp = opts.get("composition_" + other, {})
				if comp is Dictionary and _demon_tiefling_share(comp) > 0.5:
					return {"ok": false, "reason": "theocracy_demon_tiefling_alliance_ban"}
			# Kinship lock: ethnostates of different races cannot ally.
			var eth_a = _ethnostate_race(opts, "a")
			var eth_b = _ethnostate_race(opts, "b")
			if not eth_a.is_empty() and not eth_b.is_empty() and eth_a != eth_b:
				return {"ok": false, "reason": "kinship_lock_ethnostate"}
		return {"ok": true, "reason": ""}
	return {"ok": true, "reason": ""}


# Truce length cap implied by the governments in opts (-1 = uncapped).
func truce_cap_days(opts: Dictionary = {}) -> int:
	var cap = -1
	for key in ["government_a", "government_b", "gov_a", "gov_b"]:
		var gov = normalize_government(str(opts.get(key, "")))
		if TRUCE_MAX_DAYS.has(gov):
			cap = int(TRUCE_MAX_DAYS[gov]) if cap < 0 else mini(cap, int(TRUCE_MAX_DAYS[gov]))
	return cap


func get_relation(faction_a: String, faction_b: String) -> Dictionary:
	var a = faction_a.strip_edges()
	var b = faction_b.strip_edges()
	if a.is_empty() or b.is_empty() or a == b:
		return {"a": a, "b": b, "relation": REL_NEUTRAL, "overlord": "", "expires_day": -1, "since_day": 0}
	var key = pair_key(a, b)
	if relations.has(key):
		return (relations[key] as Dictionary).duplicate(true)
	var lo = a if a <= b else b
	var hi = b if a <= b else a
	return {"a": lo, "b": hi, "relation": REL_NEUTRAL, "overlord": "", "expires_day": -1, "since_day": 0}


func set_relation(
		faction_a: String,
		faction_b: String,
		new_rel: String,
		day: int = 0,
		opts: Dictionary = {}) -> Dictionary:
	var a = faction_a.strip_edges()
	var b = faction_b.strip_edges()
	var rel = new_rel.strip_edges().to_lower()
	if a.is_empty() or b.is_empty() or a == b:
		return {"ok": false, "reason": "invalid_factions"}
	if not VALID_RELATIONS.has(rel):
		return {"ok": false, "reason": "invalid_relation"}
	var expires_day = int(opts.get("expires_day", -1))
	if rel == REL_WAR:
		expires_day = -1  # R67: war has no lapse; only explicit peace ends it.
	var gov_check = validate_government_rules(a, b, rel, day, expires_day, opts)
	if not bool(gov_check.get("ok", false)):
		return {"ok": false, "reason": str(gov_check.get("reason", "government_rule"))}
	var lo = a if a <= b else b
	var hi = b if a <= b else a
	var key = lo + "::" + hi
	var overlord = ""
	if rel == REL_VASSAL:
		overlord = str(opts.get("overlord", a)).strip_edges()
		if overlord != a and overlord != b:
			return {"ok": false, "reason": "invalid_overlord"}
	var rec = {
		"a": lo,
		"b": hi,
		"relation": rel,
		"overlord": overlord,
		"expires_day": expires_day,
		"since_day": day,
	}
	relations[key] = rec
	return {"ok": true, "reason": "", "key": key, "record": rec.duplicate(true)}


func declare_war(attacker: String, defender: String, day: int = 0, opts: Dictionary = {}) -> Dictionary:
	var o = opts.duplicate(true)
	o["expires_day"] = -1
	if not o.has("declarer"):
		o["declarer"] = attacker.strip_edges()
	return set_relation(attacker, defender, REL_WAR, day, o)


# Explicit peace — the ONLY way a war ends (R67). truce_days: -1 (default) =
# government-capped default truce (warband 3d, anarchist 1d, else 3d);
# 0 = straight to neutral; >0 = explicit truce length, rejected if it exceeds
# a government cap. opts carries government_a/b etc. (see validate rules).
func make_peace(faction_a: String, faction_b: String, day: int = 0, truce_days: int = -1, opts: Dictionary = {}) -> Dictionary:
	var days = truce_days
	if days < 0:
		var cap = truce_cap_days(opts)
		days = DEFAULT_TRUCE_DAYS if cap < 0 else mini(DEFAULT_TRUCE_DAYS, cap)
	var exp = (day + days) if days > 0 else -1
	var rel = REL_TRUCE if days > 0 else REL_NEUTRAL
	var o = opts.duplicate(true)
	o["expires_day"] = exp
	return set_relation(faction_a, faction_b, rel, day, o)


func propose_treaty(
		from_faction: String,
		to_faction: String,
		treaty_type: String,
		day: int = 0,
		duration_days: int = -1,
		opts: Dictionary = {}) -> Dictionary:
	var a = from_faction.strip_edges()
	var b = to_faction.strip_edges()
	var rel = treaty_type.strip_edges().to_lower()
	if a.is_empty() or b.is_empty() or a == b:
		return {"ok": false, "reason": "invalid_factions"}
	if not VALID_RELATIONS.has(rel):
		return {"ok": false, "reason": "invalid_relation"}
	# duration_days -1 (default): truce = government-capped default, war =
	# no expiry (R67), ally/vassal = indefinite. Explicit >0 is validated.
	var expires_day = -1
	if duration_days > 0:
		expires_day = day + duration_days
	elif rel == REL_TRUCE:
		var cap = truce_cap_days(opts)
		expires_day = day + (DEFAULT_TRUCE_DAYS if cap < 0 else mini(DEFAULT_TRUCE_DAYS, cap))
	if rel == REL_WAR:
		expires_day = -1
	var gov_check = validate_government_rules(a, b, rel, day, expires_day, opts)
	if not bool(gov_check.get("ok", false)):
		return {"ok": false, "reason": str(gov_check.get("reason", "government_rule"))}
	var pid = str(opts.get("id", "treaty:%d" % _next_proposal_id))
	_next_proposal_id += 1
	var prop = {
		"id": pid,
		"from_faction": a,
		"to_faction": b,
		"relation": rel,
		"overlord": str(opts.get("overlord", a if rel == REL_VASSAL else "")),
		"proposed_day": day,
		"expires_day": expires_day,
		"status": "pending",
		"gov_opts": opts.duplicate(true),
	}
	proposals[pid] = prop
	return {"ok": true, "reason": "", "proposal": prop.duplicate(true)}


func accept_treaty(proposal_id: String, actor_faction: String, day: int = 0, opts: Dictionary = {}) -> Dictionary:
	if not proposals.has(proposal_id):
		return {"ok": false, "reason": "proposal_not_found"}
	var p: Dictionary = proposals[proposal_id]
	if str(p["status"]) != "pending":
		return {"ok": false, "reason": "proposal_not_pending"}
	if str(p["to_faction"]) != actor_faction:
		return {"ok": false, "reason": "not_recipient"}
	var o: Dictionary = (p.get("gov_opts", {}) as Dictionary).duplicate(true) if p.get("gov_opts", {}) is Dictionary else {}
	for k in opts.keys():
		o[k] = opts[k]
	o["overlord"] = str(p["overlord"])
	o["expires_day"] = int(p["expires_day"])
	var res = set_relation(str(p["from_faction"]), str(p["to_faction"]), str(p["relation"]), day, o)
	if bool(res.get("ok", false)):
		p["status"] = "accepted"
	return res


func decline_treaty(proposal_id: String, actor_faction: String) -> Dictionary:
	if not proposals.has(proposal_id):
		return {"ok": false, "reason": "proposal_not_found"}
	var p: Dictionary = proposals[proposal_id]
	if str(p["to_faction"]) != actor_faction:
		return {"ok": false, "reason": "not_recipient"}
	p["status"] = "declined"
	return {"ok": true, "reason": "", "proposal_id": proposal_id}


# R67: expiry NEVER ends a war (auto-peace abolished). War records keep their
# relation forever until explicit peace; a legacy war expiry is cleared, not
# acted on. Truces/alliances/vassalages still lapse to neutral on schedule.
func expire_treaties(current_day: int) -> Array:
	var expired: Array = []
	for key in relations.keys():
		var rec: Dictionary = relations[key]
		var exp = int(rec.get("expires_day", -1))
		if str(rec["relation"]) == REL_WAR:
			if exp >= 0:
				rec["expires_day"] = -1
			continue
		if exp >= 0 and current_day > exp and str(rec["relation"]) != REL_NEUTRAL:
			rec["relation"] = REL_NEUTRAL
			rec["overlord"] = ""
			rec["expires_day"] = -1
			expired.append(str(key))
	for pid in proposals.keys():
		var p: Dictionary = proposals[pid]
		var pexp = int(p.get("expires_day", -1))
		if str(p["status"]) == "pending" and pexp >= 0 and current_day > pexp:
			p["status"] = "expired"
	return expired


# ---------------------------------------------------------------------------
# Tribute & reparation transfers (strict no-burn + idempotency dedup)
# ---------------------------------------------------------------------------

func _transfer_treasury(
		kind: String,
		from_faction: String,
		to_faction: String,
		amount: int,
		factions: Dictionary,
		wallets: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	if amount <= 0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_amount"}
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}

	var from_id = from_faction.strip_edges()
	var to_id = to_faction.strip_edges()
	if to_id.is_empty():
		return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_recipient"}

	var src_mode = ""
	if factions.has(from_id) and (factions[from_id] as Dictionary).has("treasury"):
		src_mode = "faction"
	elif wallets.has(from_id):
		src_mode = "wallet"
	else:
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_payer_treasury"}

	var dst_mode = ""
	if factions.has(to_id) and (factions[to_id] as Dictionary).has("treasury"):
		dst_mode = "faction"
	elif wallets.has(to_id):
		dst_mode = "wallet"
	else:
		return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_recipient_treasury"}

	var src_bal = int(factions[from_id]["treasury"]) if src_mode == "faction" else int(wallets[from_id])
	if src_bal < amount:
		return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_funds"}

	if src_mode == "faction":
		factions[from_id]["treasury"] = src_bal - amount
	else:
		wallets[from_id] = src_bal - amount

	if dst_mode == "faction":
		factions[to_id]["treasury"] = int(factions[to_id]["treasury"]) + amount
	else:
		wallets[to_id] = int(wallets[to_id]) + amount

	if not idem.is_empty():
		_record_applied(idem)

	var from_label = ("faction:" + from_id) if src_mode == "faction" else from_id
	var to_label = ("faction:" + to_id) if dst_mode == "faction" else to_id
	var reason = "%s %s->%s" % [kind, from_id, to_id]
	if not idem.is_empty():
		reason += " (%s)" % idem
	_append_ledger(from_label, to_label, amount, reason)
	return {"ok": true, "status": STATUS_APPLIED, "kind": kind, "amount": amount, "from": from_label, "to": to_label}


func pay_tribute(
		from_faction: String,
		to_faction: String,
		amount: int,
		factions: Dictionary,
		wallets: Dictionary = {},
		opts: Dictionary = {}) -> Dictionary:
	return _transfer_treasury("tribute", from_faction, to_faction, amount, factions, wallets, opts)


func pay_reparation(
		from_faction: String,
		to_faction: String,
		amount: int,
		factions: Dictionary,
		wallets: Dictionary = {},
		opts: Dictionary = {}) -> Dictionary:
	return _transfer_treasury("reparation", from_faction, to_faction, amount, factions, wallets, opts)


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_diplomacy_event(opts: Dictionary = {}) -> Dictionary:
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
		"type": "DIPLOMACY_SYNC",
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


func import_diplomacy_event(event: Dictionary) -> Dictionary:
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
	var payload: Dictionary = payload_v
	# No-burn validation on embedded ledger transfers
	var led_v: Variant = payload.get("ledger", [])
	if led_v is Array:
		for le in led_v:
			if le is Dictionary:
				var led: Dictionary = le
				if int(led.get("amount", 0)) > 0 and str(led.get("to", "")).strip_edges().is_empty():
					return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_recipient"}

	var candidate = {
		"seq": int(inner.get("seq", 0)),
		"ts": int(inner.get("ts", 0)),
		"node_id": str(inner.get("instance", "")),
		"id": eid,
	}
	if not _last_version.is_empty() and _compare_version(candidate, _last_version) <= 0:
		_record_applied(eid)
		return {"ok": false, "status": STATUS_STALE, "event_id": eid}
	var res = from_dict(payload)
	if not bool(res.get("ok", false)):
		return {"ok": false, "status": STATUS_INVALID, "reason": str(res.get("reason", "restore_failed"))}
	_last_version = candidate
	_record_applied(eid)
	return {"ok": true, "status": STATUS_APPLIED, "event_id": eid}


# ---------------------------------------------------------------------------
# Controller / KBM UI snapshot
# ---------------------------------------------------------------------------

func build_diplomacy_ui_snapshot(faction_id: String) -> Dictionary:
	var fid = faction_id.strip_edges()
	var rows: Array = []
	var keys = relations.keys()
	keys.sort()
	var idx = 0
	for k in keys:
		var r: Dictionary = relations[k]
		if str(r["a"]) != fid and str(r["b"]) != fid:
			continue
		var other = str(r["b"]) if str(r["a"]) == fid else str(r["a"])
		rows.append({
			"index": idx,
			"pair_key": str(k),
			"other_faction": other,
			"relation": str(r["relation"]),
			"overlord": str(r["overlord"]),
			"expires_day": int(r["expires_day"]),
		})
		idx += 1
	return {
		"ok": true,
		"faction_id": fid,
		"node_id": node_id,
		"initial_focus_index": 0 if not rows.is_empty() else -1,
		"controls": {"confirm": "inspect_treaty", "alt": "propose", "back": "close"},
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
		"relations": relations.duplicate(true),
		"proposals": proposals.duplicate(true),
		"ledger": ledger.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
		"next_proposal_id": _next_proposal_id,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	if data.get("relations", {}) is Dictionary:
		relations = (data["relations"] as Dictionary).duplicate(true)
		for key in relations.keys():
			var rec = relations[key]
			if rec is Dictionary and str(rec.get("relation", "")) == REL_WAR:
				rec["expires_day"] = -1  # R67: legacy war lapse removed on load
	if data.get("proposals", {}) is Dictionary:
		proposals = (data["proposals"] as Dictionary).duplicate(true)
	if data.get("ledger", []) is Array:
		ledger = (data["ledger"] as Array).duplicate(true)
	_applied_order.clear()
	_applied_set.clear()
	var ord_v: Variant = data.get("applied_order", [])
	if ord_v is Array:
		for eid in ord_v:
			_record_applied(str(eid))
	_event_seq = maxi(1, int(data.get("event_seq", 1)))
	_next_proposal_id = maxi(1, int(data.get("next_proposal_id", 1)))
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------------------
# Selftest — uses load() + untyped vars (NO ClassName.new() trap in 4.8!)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures = []
	var _script = load("res://scripts/faction_diplomacy.gd")
	var fd = _script.new()
	fd.node_id = "argutara"

	_expect(failures, not fd.director_enabled, "director_enabled must default false")
	_expect(failures, pair_key("Iron", "Argutus") == "Argutus::Iron", "pair_key must be canonically sorted")

	# 1. Treaty proposal -> accept -> expiry
	var pr = fd.propose_treaty("Argutus", "Iron", REL_ALLY, 1, 10)
	_expect(failures, bool(pr["ok"]), "propose_treaty failed")
	var pid = str(pr["proposal"]["id"])
	_expect(failures, not bool(fd.accept_treaty(pid, "Argutus", 2)["ok"]), "proposer cannot accept own treaty")
	_expect(failures, bool(fd.accept_treaty(pid, "Iron", 2)["ok"]), "recipient accept failed")
	_expect(failures, str(fd.get_relation("Argutus", "Iron")["relation"]) == REL_ALLY, "relation should be ally")

	# 2. War & peace
	fd.declare_war("Argutus", "Iron", 5)
	_expect(failures, str(fd.get_relation("Iron", "Argutus")["relation"]) == REL_WAR, "relation should be war")
	fd.make_peace("Argutus", "Iron", 6, 5)
	_expect(failures, str(fd.get_relation("Argutus", "Iron")["relation"]) == REL_TRUCE, "peace should create truce")
	var exp = fd.expire_treaties(12)
	_expect(failures, exp.has("Argutus::Iron"), "truce should expire on day 12")
	_expect(failures, str(fd.get_relation("Argutus", "Iron")["relation"]) == REL_NEUTRAL, "expired truce returns neutral")

	# 2b. R67: war NEVER auto-peaces on expiry; only explicit peace ends it.
	fd.declare_war("Argutus", "Iron", 20)
	var war_exp = fd.expire_treaties(10000)
	_expect(failures, not war_exp.has("Argutus::Iron"), "R67: expire_treaties must not end a war")
	_expect(failures, str(fd.get_relation("Argutus", "Iron")["relation"]) == REL_WAR,
		"R67: war persists until explicit peace")
	# Legacy war record with an expiry (pre-R67 save) also survives expiry.
	fd.relations["Argutus::Iron"]["expires_day"] = 21
	fd.expire_treaties(10000)
	_expect(failures, str(fd.get_relation("Argutus", "Iron")["relation"]) == REL_WAR,
		"R67: legacy war expiry must not auto-peace")
	_expect(failures, int(fd.get_relation("Argutus", "Iron")["expires_day"]) == -1,
		"R67: legacy war expiry cleared")
	var peace = fd.make_peace("Argutus", "Iron", 30, -1, {"government_a": "warband", "government_b": "monarchy"})
	_expect(failures, bool(peace["ok"]) and int(fd.get_relation("Argutus", "Iron")["expires_day"]) == 33,
		"default truce capped at warband 3 days")

	# 2c. Government diplomacy rules (§1).
	var wb_ally = fd.set_relation("Argutus", "Iron", REL_ALLY, 40,
		{"government_a": "warband", "government_b": "monarchy"})
	_expect(failures, not bool(wb_ally["ok"]), "warband cannot ally (truces only)")
	var wb_truce = fd.set_relation("Argutus", "Iron", REL_TRUCE, 40,
		{"government_a": "warband", "government_b": "monarchy", "expires_day": 44})
	_expect(failures, not bool(wb_truce["ok"]), "warband truce max 3 days")
	var an_war = fd.declare_war("Free", "Iron", 40,
		{"government_a": "anarchist", "government_b": "monarchy"})
	_expect(failures, not bool(an_war["ok"]), "anarchist cannot declare formal war")
	var an_ally = fd.set_relation("Free", "Iron", REL_ALLY, 40,
		{"government_a": "anarchist", "government_b": "monarchy"})
	_expect(failures, not bool(an_ally["ok"]), "anarchist no binding alliances")
	var an_truce = fd.make_peace("Free", "Iron", 40, -1,
		{"government_a": "anarchist", "government_b": "monarchy"})
	_expect(failures, bool(an_truce["ok"]) and int(fd.get_relation("Free", "Iron")["expires_day"]) == 41,
		"anarchist handshake truce max 1 day")
	var fa_ally = fd.set_relation("Regime", "Republic", REL_ALLY, 40,
		{"government_a": "fascist", "government_b": "republic"})
	_expect(failures, not bool(fa_ally["ok"]), "fascist cannot ally republic")
	var th_ally = fd.set_relation("Temple", "Horde", REL_ALLY, 40,
		{"government_a": "theocracy", "government_b": "monarchy",
		 "composition_b": {"demon": 0.4, "tiefling": 0.3, "human": 0.3}})
	_expect(failures, not bool(th_ally["ok"]), "theocracy cannot ally majority demon/tiefling")
	var kin = fd.set_relation("Elfland", "Dwarfland", REL_ALLY, 40,
		{"government_a": "monarchy", "government_b": "monarchy",
		 "composition_a": {"elf": 0.95}, "composition_b": {"dwarf": 0.92}})
	_expect(failures, not bool(kin["ok"]), "kinship lock: different-race ethnostates cannot ally")
	var kin_ok = fd.set_relation("Elfland", "Elfport", REL_ALLY, 40,
		{"government_a": "monarchy", "government_b": "republic",
		 "composition_a": {"elf": 0.95}, "composition_b": {"elf": 0.91}})
	_expect(failures, bool(kin_ok["ok"]), "same-race ethnostates may ally")
	# Backward compat: no governments supplied = legacy behavior still applies.
	_expect(failures, bool(fd.set_relation("Argutus", "Iron", REL_ALLY, 41)["ok"]),
		"legacy caller without governments still works")

	# 3. Tribute & reparation no-burn + idempotency
	var factions = {
		"Argutus": {"government": "monarchy", "treasury": 500},
		"Iron": {"government": "feudal", "treasury": 200},
	}
	var bad_burn = fd.pay_tribute("Iron", "", 50, factions)
	_expect(failures, str(bad_burn["status"]) == STATUS_REJECTED_BURN, "empty recipient must reject (no burn)")
	var bad_ghost = fd.pay_reparation("Iron", "Ghost", 50, factions)
	_expect(failures, str(bad_ghost["status"]) == STATUS_REJECTED_BURN, "missing recipient treasury must reject")
	var ok_trib = fd.pay_tribute("Iron", "Argutus", 40, factions, {}, {"idempotency_key": "trib:1"})
	_expect(failures, bool(ok_trib["ok"]) and int(factions["Iron"]["treasury"]) == 160 and int(factions["Argutus"]["treasury"]) == 540,
		"tribute transfer math mismatch")
	var dup_trib = fd.pay_tribute("Iron", "Argutus", 40, factions, {}, {"idempotency_key": "trib:1"})
	_expect(failures, str(dup_trib["status"]) == STATUS_DUPLICATE, "duplicate idempotency key must drop")

	# 4. Federation export/import & LWW conflict rules
	fd.set_relation("Argutus", "Iron", REL_VASSAL, 20, {"overlord": "Argutus"})
	var ev = fd.export_diplomacy_event({"seq": 5, "ts": 1000, "node_id": "argutara"})
	var fd2 = _script.new()
	fd2.node_id = "hybrid"
	_expect(failures, str(fd2.import_diplomacy_event(ev)["status"]) == STATUS_APPLIED, "import diplomacy event failed")
	_expect(failures, str(fd2.import_diplomacy_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate event must drop")
	var ev_old = fd.export_diplomacy_event({"seq": 2, "ts": 500, "node_id": "vanilla"})
	_expect(failures, str(fd2.import_diplomacy_event(ev_old)["status"]) == STATUS_STALE, "stale event must reject")
	_expect(failures, str(fd2.get_relation("Argutus", "Iron")["overlord"]) == "Argutus", "overlord preserved on import")

	# 5. UI snapshot & JSON round-trip
	var snap = fd2.build_diplomacy_ui_snapshot("Argutus")
	_expect(failures, bool(snap["ok"]) and (snap["rows"] as Array).size() == 1, "UI snapshot row count mismatch")
	var parsed = JSON.parse_string(JSON.stringify(fd2.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
