class_name SchemesIntrigue
extends RefCounted
## Schemes (PLUGIN_SCOPE.md §11, R54–R60; Tyler ruling: copy the
## Argutus Schemes plugin design exactly).
##
## Espionage is EYES, schemes are HANDS. The four ruled schemes are
## Fabricate Claim, Sway/Turn, Undermine, Assassination, plus the
## HUNT counter-scheme. Sabotage is NOT a scheme; espionage / coup /
## embezzle / smear are likewise rejected as scheme kinds (legacy
## records are flagged, never silently mapped — see LEGACY_KIND_MAP).
##
## Rulings enforced here:
## - Fabricate Claim: claim project XOR scheme (R58); late exposure
##   destroys the claim and grants the victim an annexation-grade CB
##   (R55).
## - Sway/Turn: citizens covertly; player officers only via overt
##   bribe — offer shown, player decides, refusal spends the scheme
##   (R56).
## - Undermine: capped legitimacy drain, floor-enforced.
## - Assassination: citizens only, never players; confirm-at-ready
##   or pre-authorized; signed act (R59).
## - HUNT: suspicion-backed or blind standing counter-scheme (R60).
## - Handicap: NPC factions get the full menu vs NPC factions at
##   x0.7 cadence, cap 1 active; vs player factions HUNT only.
## - Director NEVER initiates a scheme for a player faction
##   (enforced in create_plot, not an inert flag).
## - Plots NEVER ride public kind-30078: federation export is
##   metadata-free and import refuses plot details. Plot state is
##   local-only (to_dict/from_dict save shape).
## - No burned money: bribes/blackmail/contract escrow name a valid
##   recipient wallet; cancelled contracts refund the poster.
## - Director auto-run default OFF. No map layer ever.
##
## Numbers PLUGIN_SCOPE does not give are flagged defaults in
## docs/SCHEMES_INTRIGUE.md.

const SAVE_VERSION := 2
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "schemes"

const PLOT_KINDS := ["fabricate_claim", "sway", "undermine", "assassination", "hunt"]
const KIND_ALIASES := {
	"fabricate-claim": "fabricate_claim",
	"fabricate claim": "fabricate_claim",
	"sway_turn": "sway",
	"sway/turn": "sway",
	"turn": "sway",
}
# Rejected legacy kinds. No ruled mapping exists for any of these, so
# none is mapped; sabotage explicitly is NOT a scheme (§11).
const LEGACY_KIND_MAP := {
	"sabotage": "",
	"espionage": "",
	"coup": "",
	"embezzle": "",
	"smear": "",
}

const NPC_CADENCE_MULTIPLIER := 0.7 # §11 handicap vs NPC factions
const NPC_ACTIVE_CAP := 1           # §11 handicap cap
# Flagged default: undermine drain cap when caller gives none.
const DEFAULT_UNDERMINE_DRAIN_CAP := 10

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"
const STATUS_REFUSED := "refused"
const STATUS_REDACTED := "redacted"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

var plots: Dictionary = {}      # plot_id -> scheme record (LOCAL ONLY)
var secrets: Dictionary = {}    # secret_id -> blackmail record (local only)
var contracts: Dictionary = {}  # contract_id -> escrow contract (local only)
var claims: Dictionary = {}     # claim_id -> fabricated claim record
var casus_belli: Array = []     # R55 annexation CBs granted on late exposure
var escrow_coins: Dictionary = {}
var ledger: Array = []

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}
var _next_id: int = 1


static func canonical_kind(raw: String) -> String:
	var k = raw.strip_edges().to_lower()
	if KIND_ALIASES.has(k):
		k = str(KIND_ALIASES[k])
	return k if PLOT_KINDS.has(k) else ""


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
		_applied_set.erase(str(_applied_order.pop_front()))


func _append_ledger(from_key: String, to_key: String, amount: int, reason: String) -> void:
	ledger.append({"from": from_key, "to": to_key, "amount": amount, "reason": reason})


func _mint_id(prefix: String) -> String:
	var out = "%s:%d" % [prefix, _next_id]
	_next_id += 1
	return out


# ---------------------------------------------------------------------------
# Schemes. opts keys (all optional unless a ruling needs them):
#   initiator_faction_id, initiator_is_npc_faction,
#   initiator_faction_is_player, initiated_by_director,
#   target_faction_id, target_is_player_faction,
#   target_kind ("citizen"/"player"/"faction"/...), target_is_citizen,
#   target_is_player, target_is_player_officer, covert,
#   has_active_claim_project (R58), claim_id,
#   legitimacy, legitimacy_floor, drain_cap (undermine),
#   bribe_amount (R56 sway vs player officer),
#   pre_authorized, signed_by (R59 assassination),
#   suspicion, target_plot_id (HUNT), day, secrecy, id.
# ---------------------------------------------------------------------------

func create_plot(leader_npub: String, kind: String, target_id: String, opts: Dictionary = {}) -> Dictionary:
	var leader = leader_npub.strip_edges()
	var raw_kind = kind.strip_edges().to_lower()
	var k = canonical_kind(kind)
	var tgt = target_id.strip_edges()
	if leader.is_empty() or tgt.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_leader_or_target"}
	if k.is_empty():
		# Sabotage is NOT a scheme; espionage is eyes, not hands (§11).
		return {"ok": false, "status": STATUS_REFUSED, "reason": "not_a_scheme", "rejected_kind": raw_kind}

	var initiator_faction = str(opts.get("initiator_faction_id", "")).strip_edges()
	var initiator_npc = bool(opts.get("initiator_is_npc_faction", false))
	var target_player_faction = bool(opts.get("target_is_player_faction", false))

	# Director NEVER initiates for a player faction (enforced).
	if bool(opts.get("initiated_by_director", false)):
		if bool(opts.get("initiator_faction_is_player", false)) or not initiator_npc:
			return {"ok": false, "status": STATUS_REFUSED, "reason": "director_never_initiates_for_player_faction"}
		if not director_enabled:
			return {"ok": false, "status": STATUS_REFUSED, "reason": "director_disabled"}

	# Handicap: NPC factions vs player factions get HUNT only (§11).
	if initiator_npc and target_player_faction and k != "hunt":
		return {"ok": false, "status": STATUS_REFUSED, "reason": "npc_vs_player_faction_hunt_only"}
	# Handicap cap: 1 active NPC-faction scheme vs NPC factions.
	if initiator_npc and not target_player_faction and not initiator_faction.is_empty():
		var active = 0
		for pid in plots.keys():
			var p: Dictionary = plots[pid]
			if str(p.get("initiator_faction_id", "")) == initiator_faction \
					and bool(p.get("initiator_is_npc_faction", false)) \
					and str(p.get("status", "")) in ["active", "ready", "awaiting_bribe_decision"]:
				active += 1
		if active >= NPC_ACTIVE_CAP:
			return {"ok": false, "status": STATUS_REFUSED, "reason": "npc_scheme_cap_reached", "cap": NPC_ACTIVE_CAP}

	var target_kind = str(opts.get("target_kind", "")).strip_edges().to_lower()
	var target_is_player = bool(opts.get("target_is_player", false)) or target_kind == "player"
	var target_is_citizen = bool(opts.get("target_is_citizen", false)) or target_kind == "citizen"
	var target_is_officer = bool(opts.get("target_is_player_officer", false))

	match k:
		"assassination":
			# Citizens only, never players (R59 family).
			if target_is_player or not target_is_citizen:
				return {"ok": false, "status": STATUS_REFUSED, "reason": "assassination_citizens_only_never_players"}
			if bool(opts.get("pre_authorized", false)) and str(opts.get("signed_by", "")).strip_edges().is_empty():
				return {"ok": false, "status": STATUS_INVALID, "reason": "pre_authorized_assassination_requires_signed_act"}
		"fabricate_claim":
			# Claim project XOR scheme (R58).
			if bool(opts.get("has_active_claim_project", false)):
				return {"ok": false, "status": STATUS_REFUSED, "reason": "claim_project_xor_scheme_r58"}
		"sway":
			if target_is_officer:
				# Player officers: overt bribe only, never covert (R56).
				if bool(opts.get("covert", false)):
					return {"ok": false, "status": STATUS_REFUSED, "reason": "sway_player_officer_overt_bribe_only_r56"}
				if int(opts.get("bribe_amount", 0)) <= 0:
					return {"ok": false, "status": STATUS_INVALID, "reason": "sway_player_officer_requires_bribe_offer"}
			elif target_is_player:
				return {"ok": false, "status": STATUS_REFUSED, "reason": "sway_citizens_covert_player_officers_overt_only"}

	var pid = str(opts.get("id", _mint_id("plot")))
	if plots.has(pid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "duplicate_plot_id"}
	var cadence = NPC_CADENCE_MULTIPLIER if (initiator_npc and not target_player_faction) else 1.0
	var plot = {
		"id": pid,
		"kind": k,
		"leader_npub": leader,
		"target_id": tgt,
		"target_kind": target_kind,
		"target_is_citizen": target_is_citizen,
		"target_is_player_officer": target_is_officer,
		"initiator_faction_id": initiator_faction,
		"initiator_is_npc_faction": initiator_npc,
		"target_faction_id": str(opts.get("target_faction_id", "")).strip_edges(),
		"target_is_player_faction": target_player_faction,
		"initiated_by_director": bool(opts.get("initiated_by_director", false)),
		"cadence_multiplier": cadence,
		"support_npubs": [leader],
		"progress": 0,
		"secrecy": clampi(int(opts.get("secrecy", 85)), 0, 100),
		"status": "awaiting_bribe_decision" if (k == "sway" and target_is_officer) else "active",
		"created_day": int(opts.get("day", 0)),
		# R58/R55 fabricate-claim bookkeeping.
		"claim_id": str(opts.get("claim_id", "")).strip_edges(),
		# Undermine legitimacy weather (floor-enforced at resolve).
		"legitimacy": int(opts.get("legitimacy", 0)),
		"legitimacy_floor": int(opts.get("legitimacy_floor", 0)),
		"drain_cap": int(opts.get("drain_cap", DEFAULT_UNDERMINE_DRAIN_CAP)),
		# R56 overt bribe.
		"bribe_amount": int(opts.get("bribe_amount", 0)),
		"bribe_offer_shown": k == "sway" and target_is_officer,
		# R59 assassination authorization.
		"pre_authorized": bool(opts.get("pre_authorized", false)),
		"signed_by": str(opts.get("signed_by", "")).strip_edges(),
		"confirmed": false,
		# R60 hunt basis.
		"suspicion": int(opts.get("suspicion", 0)),
		"hunt_basis": ("suspicion_backed" if int(opts.get("suspicion", 0)) > 0 else "blind_standing") if k == "hunt" else "",
		"target_plot_id": str(opts.get("target_plot_id", "")).strip_edges(),
	}
	plots[pid] = plot
	return {"ok": true, "status": STATUS_APPLIED, "reason": "", "plot": plot.duplicate(true)}


func invite_conspirator(plot_id: String, actor_npub: String, invitee_npub: String) -> Dictionary:
	if not plots.has(plot_id):
		return {"ok": false, "reason": "plot_not_found"}
	var p: Dictionary = plots[plot_id]
	if str(p["status"]) != "active":
		return {"ok": false, "reason": "plot_not_active"}
	if str(p["leader_npub"]) != actor_npub:
		return {"ok": false, "reason": "not_leader"}
	var inv = invitee_npub.strip_edges()
	if inv.is_empty():
		return {"ok": false, "reason": "empty_invitee"}
	var sup: Array = p["support_npubs"]
	if not sup.has(inv):
		sup.append(inv)
		p["secrecy"] = clampi(int(p["secrecy"]) - 5, 0, 100)
	return {"ok": true, "reason": "", "plot": p.duplicate(true)}


# Daily-cycle riding: caller advances once per beat; NPC-vs-NPC
# schemes ride at x0.7 cadence (§11 handicap).
func advance_plot(plot_id: String, amount: int, secrecy_delta: int = -5) -> Dictionary:
	if not plots.has(plot_id):
		return {"ok": false, "reason": "plot_not_found"}
	var p: Dictionary = plots[plot_id]
	if str(p["status"]) != "active":
		return {"ok": false, "reason": "plot_not_active"}
	var gain = int(round(float(maxi(0, amount)) * float(p.get("cadence_multiplier", 1.0))))
	p["progress"] = clampi(int(p["progress"]) + gain, 0, 100)
	p["secrecy"] = clampi(int(p["secrecy"]) + secrecy_delta, 0, 100)
	if int(p["secrecy"]) == 0:
		return expose_plot(plot_id)
	if int(p["progress"]) >= 100:
		p["status"] = "ready"
	return {"ok": true, "reason": "", "plot": p.duplicate(true)}


# Exposure. R55: LATE exposure of a fabricated claim (after the claim
# was granted) destroys the claim and grants the victim an
# annexation-grade CB. Early exposure just kills the scheme.
# "Late = post-completion" is flagged in docs/SCHEMES_INTRIGUE.md.
func expose_plot(plot_id: String) -> Dictionary:
	if not plots.has(plot_id):
		return {"ok": false, "reason": "plot_not_found"}
	var p: Dictionary = plots[plot_id]
	p["secrecy"] = 0
	var was_resolved = str(p.get("status", "")) == "resolved"
	p["status"] = "exposed"
	var out = {"ok": true, "reason": "", "plot_id": plot_id, "late_exposure": false}
	if str(p.get("kind", "")) == "fabricate_claim" and was_resolved:
		var claim_id = str(p.get("claim_id", ""))
		if claims.has(claim_id):
			claims[claim_id]["status"] = "destroyed"
		var cb = {
			"type": "annexation",
			"holder_faction_id": str(p.get("target_faction_id", "")),
			"against_faction_id": str(p.get("initiator_faction_id", "")),
			"claim_id": claim_id,
			"plot_id": plot_id,
			"rule": "R55",
		}
		casus_belli.append(cb)
		out["late_exposure"] = true
		out["claim_destroyed"] = claim_id
		out["casus_belli"] = cb.duplicate(true)
	return out


func cancel_plot(plot_id: String, actor_npub: String) -> Dictionary:
	if not plots.has(plot_id):
		return {"ok": false, "reason": "plot_not_found"}
	var p: Dictionary = plots[plot_id]
	if str(p["leader_npub"]) != actor_npub:
		return {"ok": false, "reason": "not_leader"}
	p["status"] = "cancelled"
	return {"ok": true, "reason": "", "plot_id": plot_id}


# R56: the overt bribe offer as shown to the player officer.
func get_bribe_offer(plot_id: String) -> Dictionary:
	if not plots.has(plot_id):
		return {"ok": false, "reason": "plot_not_found"}
	var p: Dictionary = plots[plot_id]
	if str(p.get("kind", "")) != "sway" or not bool(p.get("target_is_player_officer", false)):
		return {"ok": false, "reason": "no_bribe_offer"}
	return {
		"ok": true, "plot_id": plot_id, "overt": true,
		"from_npub": str(p.get("leader_npub", "")),
		"to_officer": str(p.get("target_id", "")),
		"bribe_amount": int(p.get("bribe_amount", 0)),
		"status": str(p.get("status", "")),
	}


# R56: player decides. Refusal spends the scheme. Acceptance pays the
# bribe leader -> officer (no burn; wallets required to move coins).
func decide_bribe(plot_id: String, accept: bool, wallets: Dictionary = {}) -> Dictionary:
	if not plots.has(plot_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "plot_not_found"}
	var p: Dictionary = plots[plot_id]
	if str(p.get("status", "")) != "awaiting_bribe_decision":
		return {"ok": false, "status": STATUS_INVALID, "reason": "no_pending_bribe_offer"}
	if not accept:
		p["status"] = "spent_refused"
		return {"ok": true, "status": STATUS_APPLIED, "accepted": false, "scheme_spent": true, "plot": p.duplicate(true)}
	var amount = int(p.get("bribe_amount", 0))
	var payer = str(p.get("leader_npub", ""))
	var recip = str(p.get("target_id", ""))
	if not wallets.is_empty():
		if not wallets.has(recip):
			return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_recipient_wallet"}
		if not wallets.has(payer) or int(wallets[payer]) < amount:
			return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_funds"}
		wallets[payer] = int(wallets[payer]) - amount
		wallets[recip] = int(wallets[recip]) + amount
		_append_ledger(payer, recip, amount, "sway bribe %s" % plot_id)
	p["status"] = "resolved"
	p["progress"] = 100
	return {"ok": true, "status": STATUS_APPLIED, "accepted": true, "bribe_paid": amount, "plot": p.duplicate(true)}


# R59: confirm-at-ready, signed act.
func confirm_assassination(plot_id: String, actor_npub: String, signed_by: String) -> Dictionary:
	if not plots.has(plot_id):
		return {"ok": false, "reason": "plot_not_found"}
	var p: Dictionary = plots[plot_id]
	if str(p.get("kind", "")) != "assassination":
		return {"ok": false, "reason": "not_assassination"}
	if str(p["leader_npub"]) != actor_npub:
		return {"ok": false, "reason": "not_leader"}
	if signed_by.strip_edges().is_empty():
		return {"ok": false, "reason": "signed_act_required_r59"}
	p["confirmed"] = true
	p["signed_by"] = signed_by.strip_edges()
	return {"ok": true, "reason": "", "plot": p.duplicate(true)}


func resolve_plot(plot_id: String, actor_npub: String) -> Dictionary:
	if not plots.has(plot_id):
		return {"ok": false, "reason": "plot_not_found"}
	var p: Dictionary = plots[plot_id]
	if str(p["leader_npub"]) != actor_npub:
		return {"ok": false, "reason": "not_leader"}
	if str(p["status"]) == "awaiting_bribe_decision":
		return {"ok": false, "reason": "awaiting_player_bribe_decision_r56"}
	if str(p["status"]) not in ["active", "ready"]:
		return {"ok": false, "reason": "plot_not_active"}
	if int(p["progress"]) < 100:
		return {"ok": false, "reason": "plot_incomplete"}
	var out = {"ok": true, "reason": ""}
	match str(p.get("kind", "")):
		"assassination":
			# Confirm-at-ready or pre-authorized, signed either way (R59).
			if not bool(p.get("pre_authorized", false)) and not bool(p.get("confirmed", false)):
				return {"ok": false, "reason": "awaiting_confirmation_r59"}
			if str(p.get("signed_by", "")).strip_edges().is_empty():
				return {"ok": false, "reason": "signed_act_required_r59"}
			out["signed_act"] = {"signed_by": str(p["signed_by"]), "target_id": str(p["target_id"]), "rule": "R59"}
		"fabricate_claim":
			var claim_id = str(p.get("claim_id", ""))
			if claim_id.is_empty():
				claim_id = _mint_id("claim")
				p["claim_id"] = claim_id
			claims[claim_id] = {
				"claim_id": claim_id, "status": "fabricated_active",
				"holder_faction_id": str(p.get("initiator_faction_id", "")),
				"target_id": str(p.get("target_id", "")),
				"target_faction_id": str(p.get("target_faction_id", "")),
				"plot_id": plot_id,
			}
			out["claim"] = claims[claim_id].duplicate(true)
		"undermine":
			# Capped legitimacy weather, floor-enforced.
			var drain = mini(int(p.get("drain_cap", DEFAULT_UNDERMINE_DRAIN_CAP)), maxi(0, int(p.get("legitimacy", 0)) - int(p.get("legitimacy_floor", 0))))
			out["legitimacy_before"] = int(p.get("legitimacy", 0))
			out["legitimacy_drain"] = drain
			out["legitimacy_after"] = int(p.get("legitimacy", 0)) - drain
			out["legitimacy_floor"] = int(p.get("legitimacy_floor", 0))
		"hunt":
			out["hunt_basis"] = str(p.get("hunt_basis", "blind_standing"))
			var target_plot = str(p.get("target_plot_id", ""))
			if not target_plot.is_empty() and plots.has(target_plot):
				out["exposure"] = expose_plot(target_plot)
	p["status"] = "resolved"
	out["plot"] = p.duplicate(true)
	return out


# ---------------------------------------------------------------------------
# Blackmail hooks (local-only; no-burn demand payments)
# ---------------------------------------------------------------------------

func record_secret(holder_npub: String, subject_npub: String, severity: int, opts: Dictionary = {}) -> Dictionary:
	var holder = holder_npub.strip_edges()
	var subject = subject_npub.strip_edges()
	if holder.is_empty() or subject.is_empty():
		return {"ok": false, "reason": "missing_holder_or_subject"}
	var sid = str(opts.get("id", _mint_id("sec")))
	if secrets.has(sid):
		return {"ok": false, "reason": "duplicate_secret_id"}
	var sec = {
		"id": sid, "holder_npub": holder, "subject_npub": subject,
		"severity": clampi(severity, 1, 10),
		"tag": str(opts.get("tag", "misconduct")),
		"expires_day": int(opts.get("expires_day", -1)),
		"status": "held",
	}
	secrets[sid] = sec
	return {"ok": true, "reason": "", "secret": sec.duplicate(true)}


func demand_blackmail(secret_id: String, actor_npub: String, amount: int, wallets: Dictionary, opts: Dictionary = {}) -> Dictionary:
	if not secrets.has(secret_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "secret_not_found"}
	var s: Dictionary = secrets[secret_id]
	if str(s["status"]) != "held":
		return {"ok": false, "status": STATUS_INVALID, "reason": "secret_not_held"}
	if str(s["holder_npub"]) != actor_npub:
		return {"ok": false, "status": STATUS_INVALID, "reason": "not_holder"}
	if amount <= 0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_amount"}
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}
	var payer = str(s["subject_npub"])
	var recip = str(s["holder_npub"])
	if recip.is_empty() or not wallets.has(recip):
		return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_recipient_wallet"}
	if not wallets.has(payer):
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_subject_wallet"}
	if int(wallets[payer]) < amount:
		return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_funds"}
	wallets[payer] = int(wallets[payer]) - amount
	wallets[recip] = int(wallets[recip]) + amount
	if not idem.is_empty():
		_record_applied(idem)
	_append_ledger(payer, recip, amount, "blackmail %s" % secret_id)
	return {"ok": true, "status": STATUS_APPLIED, "amount": amount, "from": payer, "to": recip}


func expose_secret(secret_id: String, actor_npub: String) -> Dictionary:
	if not secrets.has(secret_id):
		return {"ok": false, "reason": "secret_not_found"}
	var s: Dictionary = secrets[secret_id]
	if str(s["holder_npub"]) != actor_npub:
		return {"ok": false, "reason": "not_holder"}
	s["status"] = "exposed"
	return {"ok": true, "reason": "", "secret_id": secret_id}


func expire_secrets(current_day: int) -> Array:
	var expired: Array = []
	for sid in secrets.keys():
		var s: Dictionary = secrets[sid]
		var exp = int(s.get("expires_day", -1))
		if str(s["status"]) == "held" and exp >= 0 and current_day > exp:
			s["status"] = "expired"
			expired.append(str(sid))
	return expired


# ---------------------------------------------------------------------------
# Escrow contracts (citizens only, never players; zero burned money)
# ---------------------------------------------------------------------------

func post_contract(poster_npub: String, target_id: String, bounty: int, wallets: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var poster = poster_npub.strip_edges()
	var tgt = target_id.strip_edges()
	if poster.is_empty() or tgt.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_poster_or_target"}
	var target_kind = str(opts.get("target_kind", "")).strip_edges().to_lower()
	if bool(opts.get("target_is_player", false)) or target_kind == "player":
		return {"ok": false, "status": STATUS_REFUSED, "reason": "assassination_citizens_only_never_players"}
	if target_kind != "citizen" and not bool(opts.get("target_is_citizen", false)):
		return {"ok": false, "status": STATUS_REFUSED, "reason": "assassination_citizens_only_never_players"}
	if bounty <= 0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_bounty"}
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}
	if not wallets.has(poster):
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_poster_wallet"}
	if int(wallets[poster]) < bounty:
		return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_funds"}
	var cid = str(opts.get("id", _mint_id("ctr")))
	if contracts.has(cid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "duplicate_contract_id"}
	wallets[poster] = int(wallets[poster]) - bounty
	escrow_coins[cid] = bounty
	var rec = {
		"id": cid, "poster_npub": poster, "target_id": tgt,
		"target_kind": "citizen", "assassin_npub": "",
		"bounty": bounty, "status": "open",
	}
	contracts[cid] = rec
	if not idem.is_empty():
		_record_applied(idem)
	_append_ledger(poster, "escrow:" + cid, bounty, "contract post %s" % cid)
	return {"ok": true, "status": STATUS_APPLIED, "contract": rec.duplicate(true)}


func accept_contract(contract_id: String, assassin_npub: String) -> Dictionary:
	if not contracts.has(contract_id):
		return {"ok": false, "reason": "contract_not_found"}
	var c: Dictionary = contracts[contract_id]
	if str(c["status"]) != "open":
		return {"ok": false, "reason": "contract_not_open"}
	var assn = assassin_npub.strip_edges()
	if assn.is_empty() or assn == str(c["poster_npub"]):
		return {"ok": false, "reason": "invalid_assassin"}
	c["assassin_npub"] = assn
	c["status"] = "accepted"
	return {"ok": true, "reason": "", "contract": c.duplicate(true)}


func complete_contract(contract_id: String, wallets: Dictionary, opts: Dictionary = {}) -> Dictionary:
	if not contracts.has(contract_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "contract_not_found"}
	var c: Dictionary = contracts[contract_id]
	if str(c["status"]) != "accepted":
		return {"ok": false, "status": STATUS_INVALID, "reason": "contract_not_accepted"}
	var idem = str(opts.get("idempotency_key", "")).strip_edges()
	if not idem.is_empty() and has_applied(idem):
		return {"ok": false, "status": STATUS_DUPLICATE, "reason": "duplicate_idempotency_key"}
	var recip = str(c["assassin_npub"])
	if recip.is_empty() or not wallets.has(recip):
		return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_assassin_wallet"}
	var held = int(escrow_coins.get(contract_id, 0))
	if held <= 0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "empty_escrow"}
	escrow_coins.erase(contract_id)
	wallets[recip] = int(wallets[recip]) + held
	c["status"] = "completed"
	if not idem.is_empty():
		_record_applied(idem)
	_append_ledger("escrow:" + contract_id, recip, held, "contract payout %s" % contract_id)
	return {"ok": true, "status": STATUS_APPLIED, "payout": held, "to": recip}


func cancel_contract(contract_id: String, actor_npub: String, wallets: Dictionary) -> Dictionary:
	if not contracts.has(contract_id):
		return {"ok": false, "status": STATUS_INVALID, "reason": "contract_not_found"}
	var c: Dictionary = contracts[contract_id]
	if str(c["poster_npub"]) != actor_npub:
		return {"ok": false, "status": STATUS_INVALID, "reason": "not_poster"}
	if str(c["status"]) != "open" and str(c["status"]) != "accepted":
		return {"ok": false, "status": STATUS_INVALID, "reason": "cannot_cancel"}
	var poster = str(c["poster_npub"])
	if not wallets.has(poster):
		return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "missing_poster_wallet"}
	var held = int(escrow_coins.get(contract_id, 0))
	escrow_coins.erase(contract_id)
	wallets[poster] = int(wallets[poster]) + held
	c["status"] = "cancelled"
	_append_ledger("escrow:" + contract_id, poster, held, "contract refund %s" % contract_id)
	return {"ok": true, "status": STATUS_APPLIED, "refunded": held, "to": poster}


# ---------------------------------------------------------------------------
# Federation: plots NEVER ride public kind-30078 (§11). Export is a
# metadata-free heartbeat; import refuses any plot/secret/contract
# details. Scheme state syncs local-only via to_dict/from_dict.
# ---------------------------------------------------------------------------

func export_scheme_event(opts: Dictionary = {}) -> Dictionary:
	var seq = int(opts.get("seq", _event_seq))
	if seq >= _event_seq:
		_event_seq = seq + 1
	var ts_ms = int(opts.get("ts", 0))
	var inst = str(opts.get("node_id", node_id))
	var actor = str(opts.get("actor_npub", node_pubkey))
	var prev_id = str(opts.get("prev", str(_last_version.get("id", ""))))
	var idem = str(opts.get("idempotency_key", "%s:%s:%d:%d" % [inst, DOMAIN, seq, ts_ms]))
	var inner = {
		"seq": seq, "instance": inst, "ts": ts_ms, "type": "SCHEMES_SYNC",
		"prev": prev_id,
		"data": {
			"domain": DOMAIN,
			"idempotency-key": idem,
			"actor-npub": actor,
			"redacted": true,
			"reason": "plots_never_public_kind_30078",
		},
	}
	var content_json = JSON.stringify(inner)
	var eid = ("%s\n%d\n%s\n%d\n%s\n%s" % [DOMAIN, seq, inst, ts_ms, prev_id, content_json]).sha256_text()
	return {
		"id": eid, "pubkey": actor, "kind": KIND_APP_DATA,
		"created_at": int(ts_ms / 1000) if ts_ms > 0 else 0,
		"tags": [["d", "argutara-" + DOMAIN], ["t", "argutus-fed"], ["node", inst]],
		"content": content_json,
		"sig": str(opts.get("sig", "")),
		"status": STATUS_REDACTED,
	}


func import_scheme_event(event: Dictionary) -> Dictionary:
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
	# Refuse public plot details outright — never ingest them.
	var payload_v: Variant = data.get("payload", {})
	if payload_v is Dictionary and not (payload_v as Dictionary).is_empty():
		var payload: Dictionary = payload_v
		for key in ["plots", "secrets", "contracts", "claims", "casus_belli"]:
			var v: Variant = payload.get(key, null)
			if (v is Dictionary and not (v as Dictionary).is_empty()) or (v is Array and not (v as Array).is_empty()):
				return {"ok": false, "status": STATUS_REFUSED, "event_id": eid, "reason": "plot_details_never_public_kind_30078"}
	var candidate = {
		"seq": int(inner.get("seq", 0)), "ts": int(inner.get("ts", 0)),
		"node_id": str(inner.get("instance", "")), "id": eid,
	}
	if not _last_version.is_empty() and _compare_version(candidate, _last_version) <= 0:
		_record_applied(eid)
		return {"ok": false, "status": STATUS_STALE, "event_id": eid}
	# Redacted heartbeat: records liveness only, touches no plot state.
	_last_version = candidate
	_record_applied(eid)
	return {"ok": true, "status": STATUS_APPLIED, "event_id": eid, "redacted": true}


# ---------------------------------------------------------------------------
# Controller / KBM UI snapshot (own schemes only; no map layer)
# ---------------------------------------------------------------------------

func build_scheme_ui_snapshot(actor_npub: String) -> Dictionary:
	var rows: Array = []
	var idx = 0
	var pkeys = plots.keys()
	pkeys.sort()
	for pid in pkeys:
		var p: Dictionary = plots[pid]
		if str(p["leader_npub"]) == actor_npub or (p["support_npubs"] as Array).has(actor_npub):
			rows.append({
				"index": idx, "entry_kind": "plot", "id": str(p["id"]),
				"label": "%s -> %s" % [str(p["kind"]), str(p["target_id"])],
				"status": str(p["status"]), "progress": int(p["progress"]),
				"secrecy": int(p["secrecy"]),
			})
			idx += 1
	var ckeys = contracts.keys()
	ckeys.sort()
	for cid in ckeys:
		var c: Dictionary = contracts[cid]
		if str(c["poster_npub"]) == actor_npub or str(c["assassin_npub"]) == actor_npub or str(c["status"]) == "open":
			rows.append({
				"index": idx, "entry_kind": "contract", "id": str(c["id"]),
				"label": "Contract -> %s (%d c)" % [str(c["target_id"]), int(c["bounty"])],
				"status": str(c["status"]), "bounty": int(c["bounty"]),
			})
			idx += 1
	return {
		"ok": true, "actor_npub": actor_npub, "node_id": node_id,
		"initial_focus_index": 0 if not rows.is_empty() else -1,
		"controls": {"confirm": "inspect", "alt": "action", "back": "close"},
		"rows": rows,
	}


# ---------------------------------------------------------------------------
# Local persistence. v1 plots with rejected kinds are kept but flagged
# status="rejected_legacy_kind" (no deletions, no silent mapping).
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"plots": plots.duplicate(true),
		"secrets": secrets.duplicate(true),
		"contracts": contracts.duplicate(true),
		"claims": claims.duplicate(true),
		"casus_belli": casus_belli.duplicate(true),
		"escrow_coins": escrow_coins.duplicate(true),
		"ledger": ledger.duplicate(true),
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
		"next_id": _next_id,
	}


func from_dict(data: Dictionary) -> Dictionary:
	var version = int(data.get("version", -1))
	if version != SAVE_VERSION and version != 1:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	if data.get("plots", {}) is Dictionary:
		plots = (data.get("plots", {}) as Dictionary).duplicate(true)
		for pid in plots.keys():
			var p: Dictionary = plots[pid]
			var canon = canonical_kind(str(p.get("kind", "")))
			if canon.is_empty():
				p["legacy_kind"] = str(p.get("kind", ""))
				p["status"] = "rejected_legacy_kind"
				plots[pid] = p
			elif canon != str(p.get("kind", "")):
				p["kind"] = canon
				plots[pid] = p
	if data.get("secrets", {}) is Dictionary:
		secrets = (data.get("secrets", {}) as Dictionary).duplicate(true)
	if data.get("contracts", {}) is Dictionary:
		contracts = (data.get("contracts", {}) as Dictionary).duplicate(true)
	if data.get("claims", {}) is Dictionary:
		claims = (data.get("claims", {}) as Dictionary).duplicate(true)
	if data.get("casus_belli", []) is Array:
		casus_belli = (data.get("casus_belli", []) as Array).duplicate(true)
	if data.get("escrow_coins", {}) is Dictionary:
		escrow_coins = (data.get("escrow_coins", {}) as Dictionary).duplicate(true)
	if data.get("ledger", []) is Array:
		ledger = (data.get("ledger", []) as Array).duplicate(true)
	_applied_order.clear()
	_applied_set.clear()
	var ord_v: Variant = data.get("applied_order", [])
	if ord_v is Array:
		for eid in ord_v:
			_record_applied(str(eid))
	_event_seq = maxi(1, int(data.get("event_seq", 1)))
	_next_id = maxi(1, int(data.get("next_id", 1)))
	return {"ok": true, "reason": ""}


static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures = []
	var _script = load("res://scripts/schemes_intrigue.gd")
	var si = _script.new()
	si.node_id = "argutara"
	_expect(failures, not si.director_enabled, "director_enabled must default false")

	# Rejected kinds: sabotage is NOT a scheme; espionage is eyes.
	for bad in ["sabotage", "espionage", "coup", "embezzle", "smear"]:
		var r = si.create_plot("npub1alice", bad, "faction:Iron")
		_expect(failures, not bool(r["ok"]) and str(r.get("reason", "")) == "not_a_scheme",
			"schemes: %s must be rejected as not_a_scheme" % bad)

	# Director never initiates for a player faction (enforced).
	var dir_player = si.create_plot("director", "undermine", "faction:Iron",
		{"initiated_by_director": true, "initiator_faction_is_player": true, "initiator_faction_id": "f_player"})
	_expect(failures, not bool(dir_player["ok"]) and str(dir_player.get("reason", "")) == "director_never_initiates_for_player_faction",
		"schemes: director must never initiate for player faction")
	var dir_off = si.create_plot("director", "undermine", "faction:Iron",
		{"initiated_by_director": true, "initiator_is_npc_faction": true, "initiator_faction_id": "f_npc"})
	_expect(failures, not bool(dir_off["ok"]) and str(dir_off.get("reason", "")) == "director_disabled",
		"schemes: director initiation while OFF must reject")

	# Handicap: NPC vs player faction = HUNT only; NPC vs NPC cap 1, x0.7.
	var npc_vs_player = si.create_plot("npub1npc", "undermine", "faction:Player",
		{"initiator_is_npc_faction": true, "initiator_faction_id": "f_npc", "target_is_player_faction": true})
	_expect(failures, not bool(npc_vs_player["ok"]), "schemes: NPC vs player faction non-HUNT must reject")
	var npc_hunt = si.create_plot("npub1npc", "hunt", "faction:Player",
		{"initiator_is_npc_faction": true, "initiator_faction_id": "f_npc", "target_is_player_faction": true, "suspicion": 3})
	_expect(failures, bool(npc_hunt["ok"]) and str(npc_hunt["plot"].get("hunt_basis", "")) == "suspicion_backed",
		"schemes: NPC HUNT vs player faction must be allowed, suspicion-backed")
	var npc1 = si.create_plot("npub1npc", "undermine", "faction:Rival",
		{"initiator_is_npc_faction": true, "initiator_faction_id": "f_npc2", "legitimacy": 50, "legitimacy_floor": 20, "drain_cap": 10})
	_expect(failures, bool(npc1["ok"]), "schemes: NPC vs NPC scheme failed")
	var npc2 = si.create_plot("npub1npc", "sway", "citizen:1",
		{"initiator_is_npc_faction": true, "initiator_faction_id": "f_npc2", "target_kind": "citizen"})
	_expect(failures, not bool(npc2["ok"]) and str(npc2.get("reason", "")) == "npc_scheme_cap_reached",
		"schemes: NPC cap 1 active must reject second scheme")
	var npc_pid = str(npc1["plot"]["id"])
	si.advance_plot(npc_pid, 100, 0)
	_expect(failures, int(si.plots[npc_pid]["progress"]) == 70, "schemes: NPC cadence x0.7 must scale progress")
	si.advance_plot(npc_pid, 100, 0)
	var und = si.resolve_plot(npc_pid, "npub1npc")
	_expect(failures, bool(und["ok"]) and int(und.get("legitimacy_after", -1)) == 40,
		"schemes: undermine capped drain mismatch")
	# Floor: drain never crosses legitimacy_floor.
	var floor_plot = si.create_plot("npub1alice", "undermine", "faction:Weak",
		{"legitimacy": 25, "legitimacy_floor": 20, "drain_cap": 10})
	var floor_pid = str(floor_plot["plot"]["id"])
	si.advance_plot(floor_pid, 100, 0)
	var floor_res = si.resolve_plot(floor_pid, "npub1alice")
	_expect(failures, int(floor_res.get("legitimacy_after", -1)) == 20,
		"schemes: undermine must respect legitimacy floor")

	# Fabricate Claim XOR (R58) + late exposure destroys claim + CB (R55).
	var xor = si.create_plot("npub1alice", "fabricate_claim", "claim:Border",
		{"has_active_claim_project": true})
	_expect(failures, not bool(xor["ok"]) and str(xor.get("reason", "")) == "claim_project_xor_scheme_r58",
		"schemes: fabricate claim XOR project must reject")
	var fab = si.create_plot("npub1alice", "fabricate_claim", "claim:Border",
		{"initiator_faction_id": "f_alice", "target_faction_id": "f_victim", "claim_id": "claim:border"})
	var fab_pid = str(fab["plot"]["id"])
	si.advance_plot(fab_pid, 100, 0)
	var fab_res = si.resolve_plot(fab_pid, "npub1alice")
	_expect(failures, bool(fab_res["ok"]) and str(si.claims["claim:border"]["status"]) == "fabricated_active",
		"schemes: fabricate claim must grant fabricated claim")
	var late = si.expose_plot(fab_pid)
	_expect(failures, bool(late.get("late_exposure", false)) and str(si.claims["claim:border"]["status"]) == "destroyed",
		"schemes: late exposure must destroy fabricated claim (R55)")
	_expect(failures, si.casus_belli.size() == 1 and str(si.casus_belli[0].get("type", "")) == "annexation"
		and str(si.casus_belli[0].get("holder_faction_id", "")) == "f_victim",
		"schemes: late exposure must grant victim annexation CB (R55)")

	# Sway: citizen covert ok; player officer overt bribe, refusal spends (R56).
	var covert_citizen = si.create_plot("npub1alice", "sway", "citizen:9", {"target_kind": "citizen", "covert": true})
	_expect(failures, bool(covert_citizen["ok"]), "schemes: covert sway of citizen must be allowed")
	var covert_officer = si.create_plot("npub1alice", "sway", "npub1officer",
		{"target_is_player_officer": true, "covert": true, "bribe_amount": 50})
	_expect(failures, not bool(covert_officer["ok"]), "schemes: covert sway of player officer must reject (R56)")
	var wallets = {"npub1alice": 50, "npub1bob": 100, "npub1carol": 200, "npub1officer": 10}
	var bribe = si.create_plot("npub1alice", "sway", "npub1officer",
		{"target_is_player_officer": true, "bribe_amount": 30})
	_expect(failures, bool(bribe["ok"]) and str(bribe["plot"]["status"]) == "awaiting_bribe_decision",
		"schemes: officer sway must await player bribe decision")
	var bribe_pid = str(bribe["plot"]["id"])
	var offer = si.get_bribe_offer(bribe_pid)
	_expect(failures, bool(offer.get("overt", false)) and int(offer.get("bribe_amount", 0)) == 30,
		"schemes: bribe offer must be shown overtly (R56)")
	var refused = si.decide_bribe(bribe_pid, false, wallets)
	_expect(failures, bool(refused.get("scheme_spent", false)) and str(si.plots[bribe_pid]["status"]) == "spent_refused"
		and int(wallets["npub1alice"]) == 50,
		"schemes: bribe refusal must spend scheme, no coins move (R56)")
	var bribe2 = si.create_plot("npub1alice", "sway", "npub1officer",
		{"target_is_player_officer": true, "bribe_amount": 30})
	var accepted = si.decide_bribe(str(bribe2["plot"]["id"]), true, wallets)
	_expect(failures, bool(accepted.get("accepted", false)) and int(wallets["npub1alice"]) == 20
		and int(wallets["npub1officer"]) == 40,
		"schemes: accepted bribe must pay officer, no burn (R56)")
	wallets["npub1alice"] = 50 # restore for blackmail/contract math below

	# Assassination: citizens only, confirm-at-ready or pre-authorized, signed (R59).
	var vs_player = si.create_plot("npub1alice", "assassination", "npub1bob", {"target_kind": "player"})
	_expect(failures, not bool(vs_player["ok"]), "schemes: assassination of player must reject")
	var unsigned_pre = si.create_plot("npub1alice", "assassination", "citizen:1",
		{"target_kind": "citizen", "pre_authorized": true})
	_expect(failures, not bool(unsigned_pre["ok"]), "schemes: pre-authorized assassination needs signed act (R59)")
	var assassin = si.create_plot("npub1alice", "assassination", "citizen:1", {"target_kind": "citizen"})
	var a_pid = str(assassin["plot"]["id"])
	si.advance_plot(a_pid, 100, 0)
	_expect(failures, not bool(si.resolve_plot(a_pid, "npub1alice")["ok"]),
		"schemes: unconfirmed assassination must not resolve (R59)")
	si.confirm_assassination(a_pid, "npub1alice", "npub1alice")
	var a_res = si.resolve_plot(a_pid, "npub1alice")
	_expect(failures, bool(a_res["ok"]) and str(a_res.get("signed_act", {}).get("signed_by", "")) == "npub1alice",
		"schemes: confirmed signed assassination must resolve (R59)")
	var pre = si.create_plot("npub1alice", "assassination", "citizen:2",
		{"target_kind": "citizen", "pre_authorized": true, "signed_by": "npub1alice"})
	var pre_pid = str(pre["plot"]["id"])
	si.advance_plot(pre_pid, 100, 0)
	_expect(failures, bool(si.resolve_plot(pre_pid, "npub1alice")["ok"]),
		"schemes: pre-authorized signed assassination must resolve (R59)")

	# HUNT blind standing exposes target scheme.
	var blind = si.create_plot("npub1bob", "hunt", "faction:Alice",
		{"target_plot_id": str(covert_citizen["plot"]["id"])})
	_expect(failures, str(blind["plot"].get("hunt_basis", "")) == "blind_standing",
		"schemes: hunt without suspicion is blind standing (R60)")
	var blind_pid = str(blind["plot"]["id"])
	si.advance_plot(blind_pid, 100, 0)
	si.resolve_plot(blind_pid, "npub1bob")
	_expect(failures, str(si.plots[str(covert_citizen["plot"]["id"])]["status"]) == "exposed",
		"schemes: resolved hunt must expose target scheme")

	# Blackmail no-burn (kept).
	var sec = si.record_secret("npub1alice", "npub1bob", 7, {"expires_day": 10})
	var sid = str(sec["secret"]["id"])
	_expect(failures, str(si.demand_blackmail(sid, "npub1alice", 20, {"npub1bob": 100})["status"]) == STATUS_REJECTED_BURN,
		"schemes: missing holder wallet must reject (no burn)")
	var ok_bm = si.demand_blackmail(sid, "npub1alice", 20, wallets, {"idempotency_key": "bm:1"})
	_expect(failures, bool(ok_bm["ok"]) and int(wallets["npub1alice"]) == 70 and int(wallets["npub1bob"]) == 80,
		"schemes: blackmail payment math mismatch")
	_expect(failures, str(si.demand_blackmail(sid, "npub1alice", 20, wallets, {"idempotency_key": "bm:1"})["status"]) == STATUS_DUPLICATE,
		"schemes: duplicate blackmail key must drop")

	# Contracts: citizens only, escrow refund/payout, coins conserved.
	var bad_contract = si.post_contract("npub1carol", "npub1bob", 80, wallets, {"target_kind": "player"})
	_expect(failures, not bool(bad_contract["ok"]), "schemes: contract on player must reject")
	var c1 = si.post_contract("npub1carol", "citizen:captain", 80, wallets,
		{"target_kind": "citizen", "idempotency_key": "ctr:1"})
	var cid1 = str(c1["contract"]["id"])
	_expect(failures, int(wallets["npub1carol"]) == 120 and int(si.escrow_coins[cid1]) == 80, "schemes: escrow hold mismatch")
	var ref = si.cancel_contract(cid1, "npub1carol", wallets)
	_expect(failures, bool(ref["ok"]) and int(wallets["npub1carol"]) == 200 and not si.escrow_coins.has(cid1),
		"schemes: cancel must refund escrow cleanly")
	var c2 = si.post_contract("npub1carol", "citizen:spy", 60, wallets, {"target_kind": "citizen"})
	var cid2 = str(c2["contract"]["id"])
	si.accept_contract(cid2, "npub1alice")
	var pay = si.complete_contract(cid2, wallets, {"idempotency_key": "pay:2"})
	_expect(failures, bool(pay["ok"]) and int(wallets["npub1alice"]) == 130 and not si.escrow_coins.has(cid2),
		"schemes: complete contract must pay assassin cleanly")
	_expect(failures, int(wallets["npub1alice"]) + int(wallets["npub1bob"]) + int(wallets["npub1carol"]) + int(wallets["npub1officer"]) == 390,
		"schemes: total coins must be conserved (no burned money)")

	# Federation: export is metadata-free; import refuses plot details.
	var ev = si.export_scheme_event({"seq": 3, "ts": 1000, "node_id": "argutara"})
	_expect(failures, not str(ev["content"]).contains("fabricate_claim") and not str(ev["content"]).contains("citizen:1"),
		"schemes: public export must contain no plot details")
	var si2 = _script.new()
	si2.node_id = "hybrid"
	_expect(failures, str(si2.import_scheme_event(ev)["status"]) == STATUS_APPLIED, "schemes: redacted import failed")
	_expect(failures, si2.plots.is_empty(), "schemes: redacted import must not create plots")
	_expect(failures, str(si2.import_scheme_event(ev)["status"]) == STATUS_DUPLICATE, "schemes: duplicate event must drop")
	var ev_old = si.export_scheme_event({"seq": 1, "ts": 500, "node_id": "vanilla"})
	_expect(failures, str(si2.import_scheme_event(ev_old)["status"]) == STATUS_STALE, "schemes: stale event must reject")
	var leaky = {
		"id": "leak1", "kind": 30078, "pubkey": "npub1x", "created_at": 2,
		"tags": [["d", "argutara-schemes"], ["t", "argutus-fed"], ["node", "vanilla"]],
		"content": JSON.stringify({"seq": 99, "instance": "vanilla", "ts": 2000, "type": "SCHEMES_SYNC", "prev": "",
			"data": {"domain": "schemes", "payload": {"plots": {"p1": {"kind": "assassination"}}}}}),
		"sig": "",
	}
	_expect(failures, str(si2.import_scheme_event(leaky)["reason"]) == "plot_details_never_public_kind_30078",
		"schemes: import must refuse public plot details")

	# UI snapshot, JSON round-trip, v1 legacy-kind flagging.
	var snap = si.build_scheme_ui_snapshot("npub1alice")
	_expect(failures, bool(snap["ok"]) and (snap["rows"] as Array).size() >= 1, "schemes: UI snapshot empty")
	var parsed = JSON.parse_string(JSON.stringify(si.to_dict()))
	_expect(failures, parsed is Dictionary, "schemes: to_dict JSON round-trip failed")
	var legacy = _script.new()
	legacy.from_dict({"version": 1, "plots": {"p_old": {"id": "p_old", "kind": "sabotage", "leader_npub": "npub1a", "target_id": "f", "support_npubs": [], "progress": 0, "secrecy": 50, "status": "active"}}})
	_expect(failures, str(legacy.plots["p_old"].get("status", "")) == "rejected_legacy_kind"
		and str(legacy.plots["p_old"].get("legacy_kind", "")) == "sabotage",
		"schemes: v1 sabotage plot must be flagged rejected_legacy_kind, not mapped/deleted")

	return failures
