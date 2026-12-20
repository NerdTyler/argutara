class_name Tournaments
extends RefCounted
## Arena tournaments, single-elimination brackets, and no-burn prize pool escrow
## (Round 4, Lane 4): standalone, main.gd-free module on branch contrib/gemini/tournaments.
##
## Conventions matched to NerdTyler/argutara (f7bb93a / v0.23.18):
## - Outer Nostr envelope: {id, pubkey, kind: 30078, created_at, tags, content, sig}
##   tags: [["d", "argutara-tournaments"], ["t", "argutus-fed"], ["node", node_id]]
## - Inner payload: {seq, instance, ts, type, prev, data} with idempotency-key & actor-npub.
## - Bounded dedup cursor: MAX_APPLIED_IDS := 8192 (FIFO eviction).
## - LWW conflict resolution: seq > ts > node_id > id.
## - No burned money: entry fees enter escrow, cancellations refund every entrant,
##   arena/host fees require a valid treasury_recipient, and integer division
##   remainders route deterministically to 1st place (or treasury_recipient).
## - NO bosses in any rule set or arena mode.
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO Tournaments.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "tournaments"
const FED_D_TAG := "argutara-tournaments"
const FED_TOPIC_TAG := "argutus-fed"

const LIFECYCLE_STATES := ["registration", "seeded", "in_progress", "completed", "cancelled"]

const RULE_SETS := {
	"duel_1v1": {
		"id": "duel_1v1",
		"label": "Ashfield Single Duel",
		"team_size": 1,
		"best_of": 3,
		"arena": "Ashfield Pit",
		"scoring": "elimination",
	},
	"skirmish_2v2": {
		"id": "skirmish_2v2",
		"label": "Ironward Twin Skirmish",
		"team_size": 2,
		"best_of": 3,
		"arena": "Ironward Court",
		"scoring": "elimination",
	},
	"joust": {
		"id": "joust",
		"label": "Redlance Tilt",
		"team_size": 1,
		"best_of": 3,
		"arena": "Redlance Lists",
		"scoring": "points",
	},
	"archery_trials": {
		"id": "archery_trials",
		"label": "Galebow Mark Trials",
		"team_size": 1,
		"best_of": 1,
		"arena": "Galebow Range",
		"scoring": "points",
	},
	"artisan_duel": {
		"id": "artisan_duel",
		"label": "Hearthforge Artisan Duel",
		"team_size": 1,
		"best_of": 1,
		"arena": "Hearthforge Hall",
		"scoring": "craft_score",
	},
}

const DEFAULT_PRIZE_SPLIT := [6000, 3000, 1000]
const BPS_DENOM := 10000
const MAX_ARENA_FEE_BPS := 2500

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"
const STATUS_NOT_FOUND := "not_found"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Tournaments keyed by tournament_id -> Dictionary.
var tournaments: Dictionary = {}

## Escrowed prize pools keyed by tournament_id -> int.
var escrow_pools: Dictionary = {}

## Append-only ledger matching ArgutusSystems.ledger shape: {from, to, amount, reason}.
var ledger: Array = []

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _seen_idem: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}
var _next_id: int = 1


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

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


static func _next_power_of_two(n: int) -> int:
	var p = 1
	while p < n:
		p *= 2
	return p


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
	ledger.append({
		"from": from_key,
		"to": to_key,
		"amount": amount,
		"reason": reason,
	})


func _mint_id(prefix: String) -> String:
	var out = "%s:%d" % [prefix, _next_id]
	_next_id += 1
	return out


func get_rule_set(rule_set_id: String) -> Dictionary:
	if RULE_SETS.has(rule_set_id):
		return RULE_SETS[rule_set_id].duplicate(true)
	return {}


func list_rule_sets() -> Array:
	var keys = RULE_SETS.keys()
	keys.sort()
	var out: Array = []
	for k in keys:
		out.append(RULE_SETS[k].duplicate(true))
	return out


func get_tournament(tournament_id: String) -> Dictionary:
	if tournaments.has(tournament_id):
		return tournaments[tournament_id].duplicate(true)
	return {}


func get_escrow_balance(tournament_id: String) -> int:
	return int(escrow_pools.get(tournament_id, 0))


# ---------------------------------------------------------------------------
# Tournament Lifecycle & No-Burn Escrow
# ---------------------------------------------------------------------------

func create_tournament(
		title: String,
		rule_set_id: String,
		host_npub: String,
		opts: Dictionary = {}) -> Dictionary:
	var clean_title = title.strip_edges()
	var clean_rule = rule_set_id.strip_edges().to_lower()
	var clean_host = host_npub.strip_edges()
	if clean_title.is_empty() or clean_host.is_empty() or not RULE_SETS.has(clean_rule):
		return {"ok": false, "status": STATUS_INVALID, "error": "invalid_title_host_or_rule_set"}
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and _seen_idem.has(idem):
		var existing_id = str(_seen_idem[idem])
		return {"ok": true, "status": STATUS_DUPLICATE, "tournament_id": existing_id, "tournament": get_tournament(existing_id)}
	var entry_fee = int(opts.get("entry_fee", 0))
	if entry_fee < 0:
		return {"ok": false, "status": STATUS_INVALID, "error": "negative_entry_fee"}
	var max_entrants = int(opts.get("max_entrants", 16))
	if max_entrants < 2:
		return {"ok": false, "status": STATUS_INVALID, "error": "max_entrants_too_low"}
	var arena_fee_bps = int(opts.get("arena_fee_bps", 0))
	if arena_fee_bps < 0 or arena_fee_bps > MAX_ARENA_FEE_BPS:
		return {"ok": false, "status": STATUS_INVALID, "error": "invalid_arena_fee_bps"}
	var treasury = str(opts.get("treasury_recipient", "")).strip_edges()
	if arena_fee_bps > 0 and treasury.is_empty():
		return {"ok": false, "status": STATUS_REJECTED_BURN, "error": "missing_treasury_recipient"}
	var raw_split = opts.get("prize_split", DEFAULT_PRIZE_SPLIT)
	var prize_split: Array = []
	var split_sum = 0
	if typeof(raw_split) == TYPE_ARRAY and raw_split.size() > 0:
		for v in raw_split:
			var bv = int(v)
			if bv < 0:
				return {"ok": false, "status": STATUS_INVALID, "error": "negative_prize_split"}
			prize_split.append(bv)
			split_sum += bv
	else:
		prize_split = DEFAULT_PRIZE_SPLIT.duplicate()
		split_sum = BPS_DENOM
	if split_sum != BPS_DENOM:
		return {"ok": false, "status": STATUS_INVALID, "error": "prize_split_must_sum_to_10000"}
	var tid = str(opts.get("tournament_id", "")).strip_edges()
	if tid.is_empty():
		tid = _mint_id("tour")
	if tournaments.has(tid):
		return {"ok": false, "status": STATUS_DUPLICATE, "tournament_id": tid}
	var record = {
		"id": tid,
		"title": clean_title,
		"rule_set": clean_rule,
		"host_npub": clean_host,
		"state": "registration",
		"entry_fee": entry_fee,
		"max_entrants": max_entrants,
		"arena_fee_bps": arena_fee_bps,
		"treasury_recipient": treasury,
		"prize_split": prize_split,
		"entrants": [],
		"entrant_fees": {},
		"rounds": [],
		"bracket_size": 0,
		"placements": {},
		"semifinal_losers": [],
		"prizes_distributed": false,
		"payouts": {},
		"created_ts": int(opts.get("ts", 0)),
	}
	tournaments[tid] = record
	escrow_pools[tid] = 0
	if not idem.is_empty():
		_seen_idem[idem] = tid
	return {"ok": true, "status": STATUS_APPLIED, "tournament_id": tid, "tournament": record.duplicate(true)}


func register_entrant(
		tournament_id: String,
		entrant_id: String,
		wallet: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	if not tournaments.has(tournament_id):
		return {"ok": false, "status": STATUS_NOT_FOUND, "error": "tournament_not_found"}
	var clean_entrant = entrant_id.strip_edges()
	if clean_entrant.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "error": "empty_entrant_id"}
	var t: Dictionary = tournaments[tournament_id]
	if str(t["state"]) != "registration":
		return {"ok": false, "status": STATUS_INVALID, "error": "not_in_registration"}
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and _seen_idem.has(idem):
		return {"ok": true, "status": STATUS_DUPLICATE, "tournament_id": tournament_id, "entrant_id": clean_entrant}
	var entrants: Array = t["entrants"]
	if entrants.has(clean_entrant):
		return {"ok": true, "status": STATUS_DUPLICATE, "tournament_id": tournament_id, "entrant_id": clean_entrant}
	if entrants.size() >= int(t["max_entrants"]):
		return {"ok": false, "status": STATUS_INVALID, "error": "tournament_full"}
	var fee = int(t["entry_fee"])
	if fee > 0:
		var bal = int(wallet.get(clean_entrant, 0))
		if bal < fee:
			return {"ok": false, "status": STATUS_INVALID, "error": "insufficient_funds"}
		wallet[clean_entrant] = bal - fee
		escrow_pools[tournament_id] = int(escrow_pools.get(tournament_id, 0)) + fee
		_append_ledger(clean_entrant, "escrow:%s" % tournament_id, fee, "tournament_entry")
	entrants.append(clean_entrant)
	t["entrant_fees"][clean_entrant] = fee
	t["entrants"] = entrants
	if not idem.is_empty():
		_seen_idem[idem] = "%s:%s" % [tournament_id, clean_entrant]
	return {
		"ok": true,
		"status": STATUS_APPLIED,
		"tournament_id": tournament_id,
		"entrant_id": clean_entrant,
		"fee_escrowed": fee,
		"escrow_pool": int(escrow_pools.get(tournament_id, 0)),
	}


# ---------------------------------------------------------------------------
# Single-Elimination Bracket Generation & Match Reporting
# ---------------------------------------------------------------------------

func seed_bracket(tournament_id: String, opts: Dictionary = {}) -> Dictionary:
	if not tournaments.has(tournament_id):
		return {"ok": false, "status": STATUS_NOT_FOUND, "error": "tournament_not_found"}
	var t: Dictionary = tournaments[tournament_id]
	if str(t["state"]) != "registration":
		return {"ok": false, "status": STATUS_INVALID, "error": "cannot_seed_state"}
	var raw_entrants: Array = t["entrants"].duplicate()
	if raw_entrants.size() < 2:
		return {"ok": false, "status": STATUS_INVALID, "error": "need_at_least_two_entrants"}
	var seeds: Dictionary = opts.get("seeds", {})
	var sortable: Array = []
	for e in raw_entrants:
		var eid = str(e)
		sortable.append({"id": eid, "seed": int(seeds.get(eid, 1000000))})
	sortable.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["seed"]) != int(b["seed"]):
			return int(a["seed"]) < int(b["seed"])
		return str(a["id"]) < str(b["id"])
	)
	var ordered: Array = []
	for item in sortable:
		ordered.append(str(item["id"]))
	var n = ordered.size()
	var bracket_size = _next_power_of_two(n)
	var num_byes = bracket_size - n
	var num_rounds = 0
	var tmp = bracket_size
	while tmp > 1:
		tmp /= 2
		num_rounds += 1
	var rounds: Array = []
	# Build empty rounds first
	for r in range(num_rounds):
		var match_count = bracket_size / int(pow(2.0, float(r + 1)))
		var round_matches: Array = []
		for slot in range(match_count):
			round_matches.append({
				"match_id": "%s:r%d:m%d" % [tournament_id, r + 1, slot + 1],
				"round": r + 1,
				"slot": slot,
				"entrant_a": "",
				"entrant_b": "",
				"is_bye": false,
				"winner_id": "",
				"loser_id": "",
				"score_a": 0,
				"score_b": 0,
				"reported_by": "",
				"status": "pending",
			})
		rounds.append(round_matches)
	# Assign Round 1 slots deterministically: top `num_byes` seeds get byes.
	var r1: Array = rounds[0]
	var r1_count = r1.size()
	var bye_cursor = 0
	for slot in range(r1_count):
		var m: Dictionary = r1[slot]
		if bye_cursor < num_byes and bye_cursor < ordered.size():
			m["entrant_a"] = str(ordered[bye_cursor])
			m["entrant_b"] = ""
			m["is_bye"] = true
			m["winner_id"] = str(ordered[bye_cursor])
			m["status"] = "bye"
			bye_cursor += 1
	var pair_cursor = num_byes
	for slot in range(r1_count):
		var m: Dictionary = r1[slot]
		if bool(m["is_bye"]):
			continue
		if pair_cursor < ordered.size():
			m["entrant_a"] = str(ordered[pair_cursor])
			pair_cursor += 1
		if pair_cursor < ordered.size():
			m["entrant_b"] = str(ordered[pair_cursor])
			pair_cursor += 1
	# Propagate round-1 byes immediately into round 2
	if rounds.size() > 1:
		var r2: Array = rounds[1]
		for slot in range(r1_count):
			var m: Dictionary = r1[slot]
			if bool(m["is_bye"]) and not str(m["winner_id"]).is_empty():
				var next_slot = slot / 2
				var next_m: Dictionary = r2[next_slot]
				if slot % 2 == 0:
					next_m["entrant_a"] = str(m["winner_id"])
				else:
					next_m["entrant_b"] = str(m["winner_id"])
	t["rounds"] = rounds
	t["bracket_size"] = bracket_size
	t["entrants"] = ordered
	t["state"] = "seeded"
	return {
		"ok": true,
		"status": STATUS_APPLIED,
		"tournament_id": tournament_id,
		"bracket_size": bracket_size,
		"byes": num_byes,
		"rounds": num_rounds,
	}


func start_tournament(tournament_id: String) -> Dictionary:
	if not tournaments.has(tournament_id):
		return {"ok": false, "status": STATUS_NOT_FOUND, "error": "tournament_not_found"}
	var t: Dictionary = tournaments[tournament_id]
	if str(t["state"]) != "seeded":
		return {"ok": false, "status": STATUS_INVALID, "error": "must_be_seeded_to_start"}
	t["state"] = "in_progress"
	return {"ok": true, "status": STATUS_APPLIED, "tournament_id": tournament_id, "state": "in_progress"}


func report_match(
		tournament_id: String,
		match_id: String,
		winner_id: String,
		reporter_npub: String,
		opts: Dictionary = {}) -> Dictionary:
	if not tournaments.has(tournament_id):
		return {"ok": false, "status": STATUS_NOT_FOUND, "error": "tournament_not_found"}
	var t: Dictionary = tournaments[tournament_id]
	if str(t["state"]) != "in_progress":
		return {"ok": false, "status": STATUS_INVALID, "error": "tournament_not_in_progress"}
	var clean_winner = winner_id.strip_edges()
	var clean_reporter = reporter_npub.strip_edges()
	if clean_winner.is_empty() or clean_reporter.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "error": "missing_winner_or_reporter"}
	var rounds: Array = t["rounds"]
	var found_r = -1
	var found_slot = -1
	for r in range(rounds.size()):
		var rm: Array = rounds[r]
		for s in range(rm.size()):
			if str(rm[s]["match_id"]) == match_id:
				found_r = r
				found_slot = s
				break
		if found_r >= 0:
			break
	if found_r < 0:
		return {"ok": false, "status": STATUS_NOT_FOUND, "error": "match_not_found"}
	var m: Dictionary = rounds[found_r][found_slot]
	if bool(m["is_bye"]):
		return {"ok": false, "status": STATUS_INVALID, "error": "cannot_report_bye_match"}
	if str(m["status"]) == "completed":
		return {"ok": false, "status": STATUS_DUPLICATE, "error": "match_already_completed"}
	var ea = str(m["entrant_a"])
	var eb = str(m["entrant_b"])
	if ea.is_empty() or eb.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "error": "match_entrants_incomplete"}
	if clean_winner != ea and clean_winner != eb:
		return {"ok": false, "status": STATUS_INVALID, "error": "winner_not_in_match"}
	var loser = eb if clean_winner == ea else ea
	m["winner_id"] = clean_winner
	m["loser_id"] = loser
	m["score_a"] = int(opts.get("score_a", 0))
	m["score_b"] = int(opts.get("score_b", 0))
	m["reported_by"] = clean_reporter
	m["status"] = "completed"
	# Track semifinal losers deterministically for 3rd place
	if rounds.size() >= 2 and found_r == rounds.size() - 2:
		var semis: Array = t["semifinal_losers"]
		if not semis.has(loser):
			semis.append(loser)
		semis.sort()
		t["semifinal_losers"] = semis
	# Advance winner to next round or complete tournament on Final
	if found_r + 1 < rounds.size():
		var next_slot = found_slot / 2
		var next_m: Dictionary = rounds[found_r + 1][next_slot]
		if found_slot % 2 == 0:
			next_m["entrant_a"] = clean_winner
		else:
			next_m["entrant_b"] = clean_winner
	else:
		var placements: Dictionary = {"first": clean_winner, "second": loser}
		var semis: Array = t["semifinal_losers"]
		if semis.size() > 0:
			placements["third"] = str(semis[0])
		t["placements"] = placements
		t["state"] = "completed"
	return {
		"ok": true,
		"status": STATUS_APPLIED,
		"tournament_id": tournament_id,
		"match_id": match_id,
		"winner_id": clean_winner,
		"loser_id": loser,
		"state": str(t["state"]),
		"placements": t["placements"].duplicate(true),
	}


# ---------------------------------------------------------------------------
# Cancel Refunds & Exact No-Burn Prize Distribution
# ---------------------------------------------------------------------------

func cancel_tournament(
		tournament_id: String,
		wallet: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	if not tournaments.has(tournament_id):
		return {"ok": false, "status": STATUS_NOT_FOUND, "error": "tournament_not_found"}
	var t: Dictionary = tournaments[tournament_id]
	var cur_state = str(t["state"])
	if cur_state == "cancelled":
		return {"ok": true, "status": STATUS_DUPLICATE, "tournament_id": tournament_id, "refunded": 0}
	if cur_state == "completed":
		return {"ok": false, "status": STATUS_INVALID, "error": "cannot_cancel_completed"}
	var fees: Dictionary = t["entrant_fees"]
	var total_refunded = 0
	var refund_count = 0
	var entrant_keys = fees.keys()
	entrant_keys.sort()
	for eid in entrant_keys:
		var amt = int(fees[eid])
		if amt > 0:
			wallet[eid] = int(wallet.get(eid, 0)) + amt
			_append_ledger("escrow:%s" % tournament_id, str(eid), amt, "tournament_refund")
			total_refunded += amt
			refund_count += 1
	escrow_pools[tournament_id] = 0
	t["state"] = "cancelled"
	t["cancel_reason"] = str(opts.get("reason", "host_cancelled"))
	return {
		"ok": true,
		"status": STATUS_APPLIED,
		"tournament_id": tournament_id,
		"state": "cancelled",
		"refunded": total_refunded,
		"refund_count": refund_count,
		"burned": 0,
	}


func distribute_prizes(
		tournament_id: String,
		wallet: Dictionary,
		opts: Dictionary = {}) -> Dictionary:
	if not tournaments.has(tournament_id):
		return {"ok": false, "status": STATUS_NOT_FOUND, "error": "tournament_not_found"}
	var t: Dictionary = tournaments[tournament_id]
	if str(t["state"]) != "completed":
		return {"ok": false, "status": STATUS_INVALID, "error": "tournament_not_completed"}
	if bool(t["prizes_distributed"]):
		return {"ok": true, "status": STATUS_DUPLICATE, "tournament_id": tournament_id, "payouts": t["payouts"].duplicate(true)}
	var pool = int(escrow_pools.get(tournament_id, 0))
	var arena_fee_bps = int(t["arena_fee_bps"])
	var treasury = str(opts.get("treasury_recipient", t.get("treasury_recipient", ""))).strip_edges()
	var remainder_to = str(opts.get("remainder_to", "first")).strip_edges().to_lower()
	if arena_fee_bps > 0 and treasury.is_empty():
		return {"ok": false, "status": STATUS_REJECTED_BURN, "error": "missing_treasury_recipient"}
	if remainder_to == "treasury" and treasury.is_empty():
		return {"ok": false, "status": STATUS_REJECTED_BURN, "error": "missing_treasury_for_remainder"}
	var arena_cut = 0
	if arena_fee_bps > 0 and pool > 0:
		arena_cut = int((pool * arena_fee_bps) / BPS_DENOM)
	var net_pool = pool - arena_cut
	var placements: Dictionary = t["placements"]
	var place_order: Array = []
	for key in ["first", "second", "third"]:
		if placements.has(key) and not str(placements[key]).is_empty():
			place_order.append({"rank": key, "entrant_id": str(placements[key])})
	if place_order.is_empty() and net_pool > 0:
		if not treasury.is_empty():
			wallet[treasury] = int(wallet.get(treasury, 0)) + pool
			_append_ledger("escrow:%s" % tournament_id, treasury, pool, "tournament_fallback_treasury")
			escrow_pools[tournament_id] = 0
			t["prizes_distributed"] = true
			t["payouts"] = {treasury: pool}
			return {"ok": true, "status": STATUS_APPLIED, "tournament_id": tournament_id, "payouts": {treasury: pool}, "arena_cut": pool, "remainder": 0, "burned": 0}
		return {"ok": false, "status": STATUS_REJECTED_BURN, "error": "no_valid_recipient"}
	var split: Array = t["prize_split"]
	var active_weights: Array = []
	var weight_sum = 0
	for i in range(place_order.size()):
		var w = int(split[i]) if i < split.size() else 0
		active_weights.append(w)
		weight_sum += w
	if weight_sum <= 0:
		active_weights[0] = BPS_DENOM
		weight_sum = BPS_DENOM
	var payouts: Dictionary = {}
	var paid_sum = 0
	for i in range(place_order.size()):
		var share = int((net_pool * int(active_weights[i])) / weight_sum)
		var eid = str(place_order[i]["entrant_id"])
		payouts[eid] = int(payouts.get(eid, 0)) + share
		paid_sum += share
	var remainder = net_pool - paid_sum
	if remainder > 0:
		if remainder_to == "treasury" and not treasury.is_empty():
			arena_cut += remainder
		else:
			var first_id = str(place_order[0]["entrant_id"])
			payouts[first_id] = int(payouts.get(first_id, 0)) + remainder
	if arena_cut > 0:
		wallet[treasury] = int(wallet.get(treasury, 0)) + arena_cut
		_append_ledger("escrow:%s" % tournament_id, treasury, arena_cut, "tournament_arena_fee")
	var payout_keys = payouts.keys()
	payout_keys.sort()
	for eid in payout_keys:
		var amt = int(payouts[eid])
		if amt > 0:
			wallet[eid] = int(wallet.get(eid, 0)) + amt
			_append_ledger("escrow:%s" % tournament_id, str(eid), amt, "tournament_prize")
	escrow_pools[tournament_id] = 0
	t["prizes_distributed"] = true
	t["payouts"] = payouts.duplicate(true)
	t["arena_cut_paid"] = arena_cut
	t["remainder_routed_to"] = remainder_to if remainder > 0 else ""
	t["remainder_amount"] = remainder
	return {
		"ok": true,
		"status": STATUS_APPLIED,
		"tournament_id": tournament_id,
		"pool": pool,
		"arena_cut": arena_cut,
		"remainder": remainder,
		"payouts": payouts,
		"burned": 0,
	}


# ---------------------------------------------------------------------------
# Controller / KBM UI Snapshot
# ---------------------------------------------------------------------------

func build_bracket_ui_snapshot(tournament_id: String) -> Dictionary:
	if not tournaments.has(tournament_id):
		return {"ok": false, "status": STATUS_NOT_FOUND, "error": "tournament_not_found"}
	var t: Dictionary = tournaments[tournament_id]
	var rule_info: Dictionary = RULE_SETS.get(str(t["rule_set"]), {})
	var ui_rounds: Array = []
	var focus_order: Array = []
	var rounds: Array = t["rounds"]
	for r in range(rounds.size()):
		var nodes: Array = []
		for m in rounds[r]:
			var mid = str(m["match_id"])
			var focusable = not bool(m["is_bye"])
			if focusable:
				focus_order.append(mid)
			nodes.append({
				"match_id": mid,
				"slot": int(m["slot"]),
				"entrant_a": str(m["entrant_a"]),
				"entrant_b": str(m["entrant_b"]),
				"winner_id": str(m["winner_id"]),
				"score_a": int(m["score_a"]),
				"score_b": int(m["score_b"]),
				"status": str(m["status"]),
				"is_bye": bool(m["is_bye"]),
				"focusable": focusable,
			})
		ui_rounds.append({"round": r + 1, "matches": nodes})
	return {
		"ok": true,
		"tournament_id": tournament_id,
		"title": str(t["title"]),
		"rule_set": str(t["rule_set"]),
		"rule_label": str(rule_info.get("label", t["rule_set"])),
		"arena": str(rule_info.get("arena", "")),
		"state": str(t["state"]),
		"escrow_pool": int(escrow_pools.get(tournament_id, 0)),
		"entrant_count": t["entrants"].size(),
		"max_entrants": int(t["max_entrants"]),
		"rounds": ui_rounds,
		"focus_order": focus_order,
		"placements": t["placements"].duplicate(true),
		"payouts": t["payouts"].duplicate(true),
		"controls": {
			"kbm_hint": "Arrows/WASD move bracket focus | Enter confirm | Esc close",
			"gamepad_hint": "D-Pad/L-Stick move focus | A confirm | B close",
		},
	}


# ---------------------------------------------------------------------------
# Federation Export / Import (kind: 30078, LWW, dedup cursor)
# ---------------------------------------------------------------------------

func export_tournament_event(opts: Dictionary = {}) -> Dictionary:
	var ts = int(opts.get("ts", 0))
	var ev_type = str(opts.get("type", "tournament_snapshot"))
	var prev_id = str(opts.get("prev", ""))
	var actor = str(opts.get("actor_npub", node_pubkey))
	var idem = str(opts.get("idempotency_key", "%s:%s:%d" % [node_id, DOMAIN, _event_seq]))
	var seq = int(opts.get("seq", _event_seq))
	if seq >= _event_seq:
		_event_seq = seq + 1
	var payload = {
		"seq": seq,
		"instance": DOMAIN,
		"ts": ts,
		"type": ev_type,
		"prev": prev_id,
		"idempotency-key": idem,
		"actor-npub": actor,
		"data": to_dict(),
	}
	var content = JSON.stringify(payload)
	var ev_id = str(opts.get("id", "ev:%s:%d:%d" % [node_id, seq, ts]))
	return {
		"id": ev_id,
		"pubkey": actor,
		"kind": KIND_APP_DATA,
		"created_at": int(ts / 1000) if ts > 100000000000 else ts,
		"tags": [
			["d", FED_D_TAG],
			["t", FED_TOPIC_TAG],
			["node", node_id],
		],
		"content": content,
		"sig": str(opts.get("sig", "")),
	}


func import_tournament_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != KIND_APP_DATA:
		return {"ok": false, "status": STATUS_INVALID, "error": "wrong_kind"}
	var ev_id = str(event.get("id", "")).strip_edges()
	if ev_id.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "error": "missing_event_id"}
	if _applied_set.has(ev_id):
		return {"ok": true, "status": STATUS_DUPLICATE, "id": ev_id}
	var tags = event.get("tags", [])
	var has_d = false
	var remote_node = ""
	if typeof(tags) == TYPE_ARRAY:
		for t in tags:
			if typeof(t) == TYPE_ARRAY and t.size() >= 2:
				if str(t[0]) == "d" and str(t[1]) == FED_D_TAG:
					has_d = true
				elif str(t[0]) == "node":
					remote_node = str(t[1])
	if not has_d:
		return {"ok": false, "status": STATUS_INVALID, "error": "missing_d_tag"}
	var raw_content = str(event.get("content", ""))
	var parsed = JSON.parse_string(raw_content)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "status": STATUS_INVALID, "error": "invalid_json_content"}
	var ver = {
		"seq": int(parsed.get("seq", -1)),
		"ts": int(parsed.get("ts", -1)),
		"node_id": remote_node,
		"id": ev_id,
	}
	if _last_version.size() > 0 and _compare_version(ver, _last_version) <= 0:
		_record_applied(ev_id)
		return {"ok": false, "status": STATUS_STALE, "id": ev_id}
	var data = parsed.get("data", {})
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "status": STATUS_INVALID, "error": "missing_data"}
	var prev_applied = _applied_order.duplicate()
	var prev_set = _applied_set.duplicate()
	from_dict(data)
	_applied_order = prev_applied
	_applied_set = prev_set
	_record_applied(ev_id)
	_last_version = ver
	if int(ver["seq"]) >= _event_seq:
		_event_seq = int(ver["seq"]) + 1
	return {"ok": true, "status": STATUS_APPLIED, "id": ev_id, "seq": int(ver["seq"])}


# ---------------------------------------------------------------------------
# JSON-Safe Serialization
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"tournaments": tournaments.duplicate(true),
		"escrow_pools": escrow_pools.duplicate(true),
		"ledger": ledger.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
		"last_version": _last_version.duplicate(true),
		"next_id": _next_id,
	}


func from_dict(data: Dictionary) -> void:
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	var raw_t = data.get("tournaments", {})
	tournaments = raw_t.duplicate(true) if typeof(raw_t) == TYPE_DICTIONARY else {}
	var raw_e = data.get("escrow_pools", {})
	escrow_pools = raw_e.duplicate(true) if typeof(raw_e) == TYPE_DICTIONARY else {}
	var raw_l = data.get("ledger", [])
	ledger = raw_l.duplicate(true) if typeof(raw_l) == TYPE_ARRAY else []
	_applied_order = []
	_applied_set = {}
	var raw_a = data.get("applied_order", [])
	if typeof(raw_a) == TYPE_ARRAY:
		for eid in raw_a:
			_record_applied(str(eid))
	_event_seq = int(data.get("event_seq", 1))
	var raw_v = data.get("last_version", {})
	_last_version = raw_v.duplicate(true) if typeof(raw_v) == TYPE_DICTIONARY else {}
	_next_id = int(data.get("next_id", 1))


# ---------------------------------------------------------------------------
# Headless Selftest (Godot 4.8 safe: load() + untyped vars only)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	var _script = load("res://scripts/tournaments.gd")
	var tm = _script.new()

	# 1. Default director OFF & rule sets have no bosses
	if tm.director_enabled != false:
		failures.append("tournaments: director_enabled must default to false")
	var rules = tm.list_rule_sets()
	if rules.size() != 5:
		failures.append("tournaments: expected 5 rule sets")
	for r in rules:
		var rid = str(r.get("id", "")).to_lower()
		if rid.find("boss") >= 0:
			failures.append("tournaments: forbidden boss rule set found: " + rid)

	# 2. Reject burn if arena_fee_bps > 0 without treasury_recipient
	var bad_burn = tm.create_tournament("Bad Cup", "duel_1v1", "npub1host", {"entry_fee": 10, "arena_fee_bps": 500})
	if bad_burn.get("ok", true) or str(bad_burn.get("status", "")) != "rejected_burn":
		failures.append("tournaments: missing treasury_recipient must fail with rejected_burn")

	# 3. Create 5-entrant non-power-of-two bracket & verify zero-burn exact payouts
	var wallet = {"p1": 100, "p2": 100, "p3": 100, "p4": 100, "p5": 100, "guild_treasury": 0}
	var initial_total = 500
	var cres = tm.create_tournament("Ashfield Autumn Cup", "duel_1v1", "npub1host", {
		"tournament_id": "t_autumn",
		"entry_fee": 21,
		"arena_fee_bps": 500,
		"treasury_recipient": "guild_treasury",
		"prize_split": [6000, 3000, 1000],
		"idempotency_key": "create_autumn_1",
	})
	if not cres.get("ok", false):
		failures.append("tournaments: create_tournament failed")
	for pid in ["p1", "p2", "p3", "p4", "p5"]:
		var rres = tm.register_entrant("t_autumn", pid, wallet, {"idempotency_key": "reg_" + pid})
		if not rres.get("ok", false):
			failures.append("tournaments: register failed for " + pid)
	var dup_reg = tm.register_entrant("t_autumn", "p1", wallet)
	if str(dup_reg.get("status", "")) != "duplicate":
		failures.append("tournaments: duplicate registration must return duplicate")
	if tm.get_escrow_balance("t_autumn") != 105:
		failures.append("tournaments: escrow pool mismatch expected 105")

	var sres = tm.seed_bracket("t_autumn")
	if not sres.get("ok", false) or int(sres.get("bracket_size", 0)) != 8 or int(sres.get("byes", 0)) != 3:
		failures.append("tournaments: 5-entrant bracket must be size 8 with 3 byes")
	var start_res = tm.start_tournament("t_autumn")
	if not start_res.get("ok", false):
		failures.append("tournaments: start_tournament failed")

	# Play out every non-bye match deterministically
	var tour = tm.get_tournament("t_autumn")
	var rounds = tour.get("rounds", [])
	for r_idx in range(rounds.size()):
		tour = tm.get_tournament("t_autumn")
		var rm = tour["rounds"][r_idx]
		for m in rm:
			if bool(m["is_bye"]):
				continue
			var bad_win = tm.report_match("t_autumn", str(m["match_id"]), "stranger", "npub1ref")
			if bad_win.get("ok", true):
				failures.append("tournaments: invalid winner must be rejected")
			var wres = tm.report_match("t_autumn", str(m["match_id"]), str(m["entrant_a"]), "npub1ref", {"score_a": 2, "score_b": 1})
			if not wres.get("ok", false):
				failures.append("tournaments: report_match failed for " + str(m["match_id"]))

	var dist = tm.distribute_prizes("t_autumn", wallet)
	if not dist.get("ok", false) or tm.get_escrow_balance("t_autumn") != 0:
		failures.append("tournaments: distribute_prizes failed or escrow not zeroed")
	var final_total = 0
	for k in wallet.keys():
		final_total += int(wallet[k])
	if final_total != initial_total:
		failures.append("tournaments: coin conservation violated (burn detected)")

	# 4. Cancellation refunds every entrant cleanly
	var w2 = {"a": 50, "b": 50}
	tm.create_tournament("Cancelled Tilt", "joust", "npub1host", {"tournament_id": "t_cancel", "entry_fee": 30})
	tm.register_entrant("t_cancel", "a", w2)
	tm.register_entrant("t_cancel", "b", w2)
	var cancel_res = tm.cancel_tournament("t_cancel", w2)
	if not cancel_res.get("ok", false) or int(w2["a"]) != 50 or int(w2["b"]) != 50 or tm.get_escrow_balance("t_cancel") != 0:
		failures.append("tournaments: cancel_tournament refund check failed")

	# 5. UI snapshot & Federation sync round-trip
	var snap = tm.build_bracket_ui_snapshot("t_autumn")
	if not snap.get("ok", false) or snap.get("focus_order", []).size() == 0:
		failures.append("tournaments: UI snapshot missing focus_order")
	var ev = tm.export_tournament_event({"ts": 1000, "seq": 10})
	var tm_remote = _script.new()
	var imp1 = tm_remote.import_tournament_event(ev)
	if not imp1.get("ok", false) or str(imp1.get("status", "")) != "applied":
		failures.append("tournaments: federation import failed")
	var imp_dup = tm_remote.import_tournament_event(ev)
	if str(imp_dup.get("status", "")) != "duplicate":
		failures.append("tournaments: federation duplicate not caught")
	var stale_ev = tm.export_tournament_event({"ts": 500, "seq": 5, "id": "ev:stale:5"})
	var imp_stale = tm_remote.import_tournament_event(stale_ev)
	if str(imp_stale.get("status", "")) != "stale":
		failures.append("tournaments: federation stale event not rejected")

	# 6. JSON round-trip
	var restored = _script.new()
	restored.from_dict(JSON.parse_string(JSON.stringify(tm.to_dict())))
	if not restored.tournaments.has("t_autumn"):
		failures.append("tournaments: JSON round-trip lost t_autumn")

	return failures
