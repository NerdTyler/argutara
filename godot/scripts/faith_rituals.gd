class_name FaithRituals
extends RefCounted

# Argutara — Faith (PLUGIN_SCOPE.md §6, Tyler ruling: copy the Argutus
# Faith plugin design exactly; do not invent divergent mechanics).
#
# Religion object (§6): name, founder, TWO tenets from TENETS,
# proselytizing vs insular stance, holy text name, plus the sorcery
# corruption stance (Forbid/Tolerate/Embrace). The old invented five
# "aspects" (ember/dawn/stone/vigil/grave) are NOT the religion model;
# legacy aspect data maps to tenets via LEGACY_ASPECT_TO_TENET and is
# flagged `migrated_from_aspect` on the record.
#
# Also §6: state-religion switching (30-day cooldown, Fascist 14,
# wartime ban), vampire cure rite + CURED-UNCONFIRMED 30-day
# confirmation + staged relapse (STIRRING -> THIRST -> SHADOW -> FULL,
# one stage / 7 days), transmission-blocking blessing (default 30d),
# werewolf cure parity, Vampire Church (refuses cures, bestows
# vampirism consent-only). Tithe routes to a named treasury, never
# burned. Numbers not given by PLUGIN_SCOPE are flagged defaults in
# docs/FAITH_RITUALS.md.
#
# Pure in-memory module (no direct disk I/O). Director auto-run OFF.

const EVENT_KIND := 30078
const FED_D_TAG := "argutara-faith"
const FED_T_TAG := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192
const SAVE_VERSION := 2

const MIN_CORRUPTION := 0.0
const MAX_CORRUPTION := 100.0

const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"
const STATUS_REJECTED_BURN := "rejected_burn"
const STATUS_REFUSED := "refused"

# §6 tenets — a religion holds exactly two, distinct.
const TENETS := [
	"Undeath", "Harvest", "War", "Wealth", "Knowledge",
	"Sea", "Sun", "Darkness", "Craft", "Death",
]
const STANCES := ["proselytizing", "insular"]
# §6 corruption stance: faith doctrine on sorcery.
const CORRUPTION_STANCES := ["Forbid", "Tolerate", "Embrace"]

# Legacy invented aspects -> tenet (migration only, flagged in docs).
const LEGACY_ASPECT_TO_TENET := {
	"ember": "Craft",
	"dawn": "Sun",
	"stone": "War",
	"vigil": "Death",
	"grave": "Death",
}
const ASPECTS := ["ember", "dawn", "stone", "vigil", "grave"] # legacy, read-only

# §6 state-religion switching numbers (PLUGIN_SCOPE).
const STATE_RELIGION_COOLDOWN_DAYS := 30
const STATE_RELIGION_COOLDOWN_DAYS_FASCIST := 14
# §6 cure/confirmation/relapse numbers (PLUGIN_SCOPE).
const CURE_CONFIRMATION_DAYS := 30
const RELAPSE_STAGE_DAYS := 7
const RELAPSE_STAGES := ["STIRRING", "THIRST", "SHADOW", "FULL"]
# Blessing blocks accidental transmission; scope says 25/30 days,
# Tyler brief fixes the default at 30.
const BLESSING_DEFAULT_DAYS := 30

const AFFLICTION_KINDS := ["vampire", "werewolf"]

const BURN_SINK_IDS := [
	"burn", "burned", "void", "null", "none",
	"sink", "destroy", "oblivion", "discard",
]

# Blessing/ritual catalogs predate the §6 alignment; their durations,
# cooldowns, deltas and tithe minimums are flagged DEFAULTS in
# docs/FAITH_RITUALS.md (plugins give no numbers for these). Their
# old "aspect" field is now the mapped tenet.
const BLESSING_CATALOG := {
	"hearth_warmth": {"id": "hearth_warmth", "name": "Hearth Warmth", "tenet": "Craft", "duration_sec": 300.0, "cooldown_sec": 60.0, "description": "Tempers the blood against the chill.", "effects": {"cold_resist": 0.35, "stamina_regen": 0.15}},
	"iron_resolve": {"id": "iron_resolve", "name": "Iron Resolve", "tenet": "War", "duration_sec": 240.0, "cooldown_sec": 90.0, "description": "Steadies stance beneath the shrine.", "effects": {"poise_bonus": 0.25, "guard_stability": 0.20}},
	"lantern_sight": {"id": "lantern_sight", "name": "Lantern Sight", "tenet": "Sun", "duration_sec": 360.0, "cooldown_sec": 45.0, "description": "Pierces creeping haze to reveal quiet paths.", "effects": {"light_radius": 0.30, "blight_spot": 0.25}},
	"grave_ward": {"id": "grave_ward", "name": "Grave Ward", "tenet": "Death", "duration_sec": 300.0, "cooldown_sec": 120.0, "description": "Binds an oath against encroaching Hollowing.", "effects": {"hollowing_resist": 0.40, "spirit_shield": 0.20}},
	"harvest_grace": {"id": "harvest_grace", "name": "Harvest Grace", "tenet": "Harvest", "duration_sec": 420.0, "cooldown_sec": 90.0, "description": "Favors careful hands tending grain.", "effects": {"yield_bonus": 0.20, "provision_efficiency": 0.15}},
	"ember_temper": {"id": "ember_temper", "name": "Ember Temper", "tenet": "Craft", "duration_sec": 270.0, "cooldown_sec": 75.0, "description": "Hardens edges and cools furnace glare.", "effects": {"embersteel_craft": 0.25, "heat_resist": 0.30}},
}

const RITUAL_CATALOG := {
	"cleansing_vigil": {"id": "cleansing_vigil", "name": "Cleansing Vigil", "tenet": "Death", "blight_delta": -25.0, "hollowing_delta": -5.0, "blessing_id": "lantern_sight", "devotion_gain": 12, "reagents": {"grave_token": 1}, "min_coin_tithe": 0, "description": "Quiet lantern rite that pushes back Blight."},
	"hollow_exorcism": {"id": "hollow_exorcism", "name": "Hollow Exorcism", "tenet": "Death", "blight_delta": -5.0, "hollowing_delta": -30.0, "blessing_id": "grave_ward", "devotion_gain": 18, "reagents": {"voidglass": 1}, "min_coin_tithe": 0, "description": "Severs the whisper of The Hollow."},
	"hearth_consecration": {"id": "hearth_consecration", "name": "Hearth Consecration", "tenet": "Craft", "blight_delta": -20.0, "hollowing_delta": -10.0, "blessing_id": "hearth_warmth", "devotion_gain": 15, "reagents": {"embersteel": 1}, "min_coin_tithe": 0, "description": "Anoints an offering to kindle safe warmth."},
	"dominion_oath": {"id": "dominion_oath", "name": "Dominion Oath", "tenet": "War", "blight_delta": -18.0, "hollowing_delta": -18.0, "blessing_id": "iron_resolve", "devotion_gain": 20, "reagents": {}, "min_coin_tithe": 25, "description": "Sworn tithe routed to the shrine treasury."},
	"emberdeep_tempering": {"id": "emberdeep_tempering", "name": "Emberdeep Tempering", "tenet": "Craft", "blight_delta": -10.0, "hollowing_delta": -15.0, "blessing_id": "ember_temper", "devotion_gain": 16, "reagents": {"embersteel": 1, "grave_token": 1}, "min_coin_tithe": 0, "description": "Tempers resolve with Embersteel and a Grave-token."},
	"dawn_tithe": {"id": "dawn_tithe", "name": "Dawn Tithe", "tenet": "Sun", "blight_delta": -12.0, "hollowing_delta": -8.0, "blessing_id": "harvest_grace", "devotion_gain": 10, "reagents": {}, "min_coin_tithe": 10, "description": "Coin offering sent straight to the shrine or faction treasury."},
}

var node_id: String = DEFAULT_NODE_ID
var instance_id: String = "local"
var director_auto_run: bool = false
var seq_counter: int = 0
var last_event_id: String = ""

var religions: Dictionary = {}        # religion_id -> §6 religion object
var state_religions: Dictionary = {}  # faction_id -> {religion_id, since_day, last_switch_day, government}
var afflictions: Dictionary = {}      # actor -> vampire/werewolf cure state
var shrines: Dictionary = {}
var active_blessings: Dictionary = {}
var blessing_cooldowns: Dictionary = {}
var actor_corruption: Dictionary = {}
var area_corruption: Dictionary = {}
var treasury_balances: Dictionary = {}
var treasury_ledger: Array = []

var applied_ids: Array = []
var applied_set: Dictionary = {}
var entity_clock: Dictionary = {}


func _init(p_node_id: String = DEFAULT_NODE_ID, p_instance_id: String = "local") -> void:
	node_id = p_node_id if not p_node_id.strip_edges().is_empty() else DEFAULT_NODE_ID
	instance_id = p_instance_id if not p_instance_id.strip_edges().is_empty() else "local"
	director_auto_run = false


static func is_valid_treasury_recipient(recipient: String) -> bool:
	var cleaned = recipient.strip_edges()
	if cleaned.is_empty():
		return false
	var lower = cleaned.to_lower()
	for sink in BURN_SINK_IDS:
		if lower == sink:
			return false
	if lower.begins_with("burn:") or lower.begins_with("void:") or lower.begins_with("null:"):
		return false
	return true


static func compare_lww(a: Dictionary, b: Dictionary) -> int:
	var a_seq = int(a.get("seq", 0))
	var b_seq = int(b.get("seq", 0))
	if a_seq != b_seq:
		return 1 if a_seq > b_seq else -1
	var a_ts = int(a.get("ts", 0))
	var b_ts = int(b.get("ts", 0))
	if a_ts != b_ts:
		return 1 if a_ts > b_ts else -1
	var a_node = str(a.get("node_id", ""))
	var b_node = str(b.get("node_id", ""))
	if a_node != b_node:
		return 1 if a_node > b_node else -1
	var a_id = str(a.get("id", ""))
	var b_id = str(b.get("id", ""))
	if a_id != b_id:
		return 1 if a_id > b_id else -1
	return 0


static func _clamp_meter(value: float) -> float:
	return clampf(value, MIN_CORRUPTION, MAX_CORRUPTION)


static func _make_stable_id(prefix: String, parts: Array) -> String:
	var raw = prefix + "|"
	for i in range(parts.size()):
		raw += str(parts[i])
		if i < parts.size() - 1:
			raw += "|"
	return prefix + "_" + raw.sha256_text().substr(0, 16)


# Canonical tenet name from any casing, or "" if not a §6 tenet.
static func canonical_tenet(raw: String) -> String:
	var cleaned = raw.strip_edges().to_lower()
	for tenet in TENETS:
		if str(tenet).to_lower() == cleaned:
			return str(tenet)
	return ""


# Tenet for a tenet name OR a legacy aspect name; "" if neither.
# Second element of the pair flags the legacy mapping.
static func tenet_or_legacy(raw: String) -> Array:
	var tenet = canonical_tenet(raw)
	if not tenet.is_empty():
		return [tenet, false]
	var lower = raw.strip_edges().to_lower()
	if LEGACY_ASPECT_TO_TENET.has(lower):
		return [str(LEGACY_ASPECT_TO_TENET[lower]), true]
	return ["", false]


static func canonical_corruption_stance(raw: String) -> String:
	var cleaned = raw.strip_edges().to_lower()
	for stance in CORRUPTION_STANCES:
		if str(stance).to_lower() == cleaned:
			return str(stance)
	return ""


func _record_applied_id(event_id: String) -> void:
	if applied_set.has(event_id):
		return
	applied_ids.append(event_id)
	applied_set[event_id] = true
	while applied_ids.size() > MAX_APPLIED_IDS:
		applied_set.erase(str(applied_ids.pop_front()))


func _is_lww_accepted(entity_key: String, candidate: Dictionary) -> bool:
	if not entity_clock.has(entity_key):
		return true
	return compare_lww(candidate, entity_clock[entity_key]) > 0


func _update_lww_clock(entity_key: String, candidate: Dictionary) -> void:
	entity_clock[entity_key] = {
		"seq": int(candidate.get("seq", 0)),
		"ts": int(candidate.get("ts", 0)),
		"node_id": str(candidate.get("node_id", "")),
		"id": str(candidate.get("id", "")),
	}


# --- §6 religion object ---

# opts: id, corruption_stance (default Tolerate — flagged default),
# founder_kind (player/prophet/seeded), founder_is_vampire /
# vampire_church (Vampire Church is vampire-FOUNDED per §6; an
# Undeath tenet alone does not make one), treasury_recipient.
func found_religion(
	religion_name: String,
	founder: String,
	tenet_a: String,
	tenet_b: String,
	stance: String,
	holy_text: String,
	opts: Dictionary = {}
) -> Dictionary:
	var rname = religion_name.strip_edges()
	var rfounder = founder.strip_edges()
	var ta = canonical_tenet(tenet_a)
	var tb = canonical_tenet(tenet_b)
	var rstance = stance.strip_edges().to_lower()
	var rtext = holy_text.strip_edges()
	if rname.is_empty() or rfounder.is_empty() or rtext.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_name_founder_or_holy_text"}
	if ta.is_empty() or tb.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "unknown_tenet"}
	if ta == tb:
		return {"ok": false, "status": STATUS_INVALID, "reason": "tenets_must_be_two_distinct"}
	if not STANCES.has(rstance):
		return {"ok": false, "status": STATUS_INVALID, "reason": "stance_must_be_proselytizing_or_insular"}
	var corruption = canonical_corruption_stance(str(opts.get("corruption_stance", "Tolerate")))
	if corruption.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "corruption_stance_must_be_forbid_tolerate_or_embrace"}
	var rid = str(opts.get("id", "")).strip_edges()
	if rid.is_empty():
		rid = _make_stable_id("religion", [rname, rfounder, ta, tb])
	if religions.has(rid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "duplicate_religion_id"}
	var recipient = str(opts.get("treasury_recipient", "")).strip_edges()
	if recipient.is_empty():
		recipient = "religion:" + rid
	if not is_valid_treasury_recipient(recipient):
		return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "invalid_treasury_recipient"}
	var vampire_church = bool(opts.get("vampire_church", false)) or bool(opts.get("founder_is_vampire", false))
	var record = {
		"religion_id": rid,
		"name": rname,
		"founder": rfounder,
		"founder_kind": str(opts.get("founder_kind", "player")).strip_edges().to_lower(),
		"tenets": [ta, tb],
		"stance": rstance,
		"holy_text": rtext,
		"corruption_stance": corruption,
		"vampire_church": vampire_church,
		"treasury_recipient": recipient,
		"founded_day": int(opts.get("day", 0)),
	}
	religions[rid] = record
	if not treasury_balances.has(recipient):
		treasury_balances[recipient] = 0
	return {"ok": true, "status": STATUS_APPLIED, "religion": inspect_religion(rid)}


func inspect_religion(religion_id: String) -> Dictionary:
	var rid = religion_id.strip_edges()
	if not religions.has(rid):
		return {}
	var rec: Dictionary = religions[rid].duplicate(true)
	rec["treasury_balance"] = int(treasury_balances.get(str(rec.get("treasury_recipient", "")), 0))
	return rec


func list_religions() -> Array:
	var keys = religions.keys()
	keys.sort()
	var out: Array = []
	for key in keys:
		out.append(inspect_religion(str(key)))
	return out


func set_corruption_stance(religion_id: String, stance: String) -> Dictionary:
	var rid = religion_id.strip_edges()
	if not religions.has(rid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "religion_not_found"}
	var corruption = canonical_corruption_stance(stance)
	if corruption.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "corruption_stance_must_be_forbid_tolerate_or_embrace"}
	var rec: Dictionary = religions[rid]
	rec["corruption_stance"] = corruption
	religions[rid] = rec
	return {"ok": true, "status": STATUS_APPLIED, "religion": inspect_religion(rid)}


func is_vampire_church(religion_id: String) -> bool:
	var rid = religion_id.strip_edges()
	return religions.has(rid) and bool(religions[rid].get("vampire_church", false))


# --- §6 state religion switching: 30d cooldown (Fascist 14), wartime ban ---

func get_state_religion(faction_id: String) -> Dictionary:
	var fid = faction_id.strip_edges()
	if not state_religions.has(fid):
		return {}
	return state_religions[fid].duplicate(true)


# Switching away from an existing state religion is banned in wartime
# and gated by the cooldown since the last switch. First adoption is
# not a switch (interpretation flagged in docs/FAITH_RITUALS.md).
func set_state_religion(
	faction_id: String,
	religion_id: String,
	government: String,
	day: int,
	at_war: bool = false
) -> Dictionary:
	var fid = faction_id.strip_edges()
	var rid = religion_id.strip_edges()
	var gov = government.strip_edges().to_lower()
	if fid.is_empty() or not religions.has(rid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_faction_or_unknown_religion"}
	var current: Dictionary = state_religions.get(fid, {})
	var current_rid = str(current.get("religion_id", ""))
	if current_rid == rid:
		return {"ok": true, "status": STATUS_APPLIED, "state_religion": get_state_religion(fid), "unchanged": true}
	if not current_rid.is_empty():
		if at_war:
			return {"ok": false, "status": STATUS_REFUSED, "reason": "wartime_switching_ban"}
		var cooldown = STATE_RELIGION_COOLDOWN_DAYS_FASCIST if gov == "fascist" else STATE_RELIGION_COOLDOWN_DAYS
		var last_switch = int(current.get("last_switch_day", -1000000))
		var ready_day = last_switch + cooldown
		if day < ready_day:
			return {
				"ok": false, "status": STATUS_REFUSED, "reason": "state_religion_cooldown",
				"cooldown_days": cooldown, "ready_day": ready_day,
				"days_remaining": ready_day - day,
			}
	var record = {
		"faction_id": fid,
		"religion_id": rid,
		"government": gov,
		"since_day": day,
		"last_switch_day": day,
		"previous_religion_id": current_rid,
	}
	state_religions[fid] = record
	return {"ok": true, "status": STATUS_APPLIED, "state_religion": record.duplicate(true)}


# --- §6 vampire/werewolf cure, confirmation, relapse, blessing ---

func set_affliction(actor: String, kind: String, day: int = 0) -> Dictionary:
	var a = actor.strip_edges()
	var k = kind.strip_edges().to_lower()
	if a.is_empty() or not AFFLICTION_KINDS.has(k):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_actor_or_affliction_kind"}
	var rec = {
		"actor": a, "kind": k, "state": "afflicted",
		"afflicted_day": day, "cure_day": -1, "confirm_deadline_day": -1,
		"relapse_stage": "", "blessing_until_day": -1, "cured_by_religion_id": "",
	}
	afflictions[a] = rec
	return {"ok": true, "status": STATUS_APPLIED, "affliction": rec.duplicate(true)}


func get_affliction(actor: String) -> Dictionary:
	var a = actor.strip_edges()
	if not afflictions.has(a):
		return {}
	return afflictions[a].duplicate(true)


# Cure rite. A Vampire Church refuses cures (§6). Every cure lands in
# CURED-UNCONFIRMED with a 30-day confirmation deadline. Werewolf
# parity: identical rite/state machine.
func perform_cure_rite(actor: String, religion_id: String, day: int) -> Dictionary:
	var a = actor.strip_edges()
	var rid = religion_id.strip_edges()
	if not afflictions.has(a):
		return {"ok": false, "status": STATUS_INVALID, "reason": "not_afflicted"}
	if not religions.has(rid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "religion_not_found"}
	if is_vampire_church(rid):
		return {"ok": false, "status": STATUS_REFUSED, "reason": "vampire_church_refuses_cures"}
	var rec: Dictionary = afflictions[a]
	if str(rec.get("state", "")) == "cured_unconfirmed":
		return {"ok": false, "status": STATUS_INVALID, "reason": "already_cured_unconfirmed"}
	if str(rec.get("state", "")) == "confirmed_cured":
		return {"ok": false, "status": STATUS_INVALID, "reason": "already_confirmed_cured"}
	rec["state"] = "cured_unconfirmed"
	rec["cure_day"] = day
	rec["confirm_deadline_day"] = day + CURE_CONFIRMATION_DAYS
	rec["relapse_stage"] = ""
	rec["cured_by_religion_id"] = rid
	afflictions[a] = rec
	return {"ok": true, "status": STATUS_APPLIED, "affliction": rec.duplicate(true)}


# Confirmation (pilgrimage close-out per §6) inside the 30-day window.
func confirm_cure(actor: String, day: int) -> Dictionary:
	var a = actor.strip_edges()
	if not afflictions.has(a):
		return {"ok": false, "status": STATUS_INVALID, "reason": "not_afflicted"}
	var rec: Dictionary = afflictions[a]
	if str(rec.get("state", "")) != "cured_unconfirmed":
		return {"ok": false, "status": STATUS_INVALID, "reason": "not_cured_unconfirmed"}
	if day > int(rec.get("confirm_deadline_day", -1)):
		return {"ok": false, "status": STATUS_REFUSED, "reason": "confirmation_deadline_passed"}
	rec["state"] = "confirmed_cured"
	rec["confirmed_day"] = day
	afflictions[a] = rec
	return {"ok": true, "status": STATUS_APPLIED, "affliction": rec.duplicate(true)}


# Advance cure clocks to `day`. Unconfirmed past the deadline relapses
# one stage per 7 days: STIRRING (deadline+1) -> THIRST -> SHADOW ->
# FULL (fully afflicted again).
func tick_afflictions(day: int) -> Dictionary:
	var changed: Array = []
	for a in afflictions.keys():
		var rec: Dictionary = afflictions[a]
		var state = str(rec.get("state", ""))
		if state != "cured_unconfirmed" and state != "relapsing":
			continue
		var deadline = int(rec.get("confirm_deadline_day", -1))
		if day <= deadline:
			continue
		var stage_idx = mini((day - deadline - 1) / RELAPSE_STAGE_DAYS, RELAPSE_STAGES.size() - 1)
		var stage = str(RELAPSE_STAGES[stage_idx])
		var new_state = "afflicted" if stage == "FULL" else "relapsing"
		if new_state != state or stage != str(rec.get("relapse_stage", "")):
			rec["state"] = new_state
			rec["relapse_stage"] = stage
			afflictions[a] = rec
			changed.append({"actor": str(a), "kind": str(rec.get("kind", "")), "state": new_state, "relapse_stage": stage})
	return {"changed": changed}


# Blessing rite: blocks accidental transmission for its duration
# (default 30 days). A Vampire Church's slot is a ward/Mantle under
# vampire law (§6) — recorded, same transmission block.
func apply_transmission_blessing(actor: String, religion_id: String, day: int, duration_days: int = BLESSING_DEFAULT_DAYS) -> Dictionary:
	var a = actor.strip_edges()
	var rid = religion_id.strip_edges()
	if not afflictions.has(a):
		return {"ok": false, "status": STATUS_INVALID, "reason": "not_afflicted"}
	if not religions.has(rid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "religion_not_found"}
	if duration_days <= 0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_blessing_duration"}
	var rec: Dictionary = afflictions[a]
	rec["blessing_until_day"] = day + duration_days
	rec["blessing_kind"] = "mantle" if is_vampire_church(rid) else "blessing"
	rec["blessed_by_religion_id"] = rid
	afflictions[a] = rec
	return {"ok": true, "status": STATUS_APPLIED, "affliction": rec.duplicate(true)}


func can_transmit_accidentally(actor: String, day: int) -> bool:
	var rec = get_affliction(actor)
	if rec.is_empty() or str(rec.get("state", "")) != "afflicted":
		return false
	return day > int(rec.get("blessing_until_day", -1))


func attempt_accidental_transmission(source: String, target: String, day: int) -> Dictionary:
	var src = get_affliction(source)
	if src.is_empty() or str(src.get("state", "")) != "afflicted":
		return {"ok": false, "status": STATUS_INVALID, "reason": "source_not_afflicted"}
	if not can_transmit_accidentally(source, day):
		return {"ok": false, "status": STATUS_REFUSED, "reason": "blessing_blocks_accidental_transmission"}
	return set_affliction(target, str(src.get("kind", "vampire")), day)


# Vampire Church mirror rite: bestows vampirism, consent end-to-end.
func bestow_vampirism(religion_id: String, target: String, consent: bool, day: int) -> Dictionary:
	var rid = religion_id.strip_edges()
	if not religions.has(rid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "religion_not_found"}
	if not is_vampire_church(rid):
		return {"ok": false, "status": STATUS_REFUSED, "reason": "only_vampire_church_bestows"}
	if not consent:
		return {"ok": false, "status": STATUS_REFUSED, "reason": "consent_required"}
	return set_affliction(target, "vampire", day)


# --- Shrine registry (tenet-dedicated; legacy aspect maps, flagged) ---

func register_shrine(
	shrine_id: String,
	shrine_name: String,
	faction_id: String,
	pos: Vector2i,
	aspect: String,
	treasury_recipient: String = "",
	devotion_points: int = 0,
	metadata: Dictionary = {}
) -> Dictionary:
	var sid = shrine_id.strip_edges()
	var sname = shrine_name.strip_edges()
	var fid = faction_id.strip_edges()
	if sid.is_empty() or sname.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_shrine_id_or_name"}
	var mapped = tenet_or_legacy(aspect)
	if str(mapped[0]).is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "unknown_tenet"}
	var recipient = treasury_recipient.strip_edges()
	if recipient.is_empty():
		recipient = ("faction:" + fid) if not fid.is_empty() else ("shrine:" + sid)
	if not is_valid_treasury_recipient(recipient):
		return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "invalid_treasury_recipient"}
	var record = {
		"shrine_id": sid,
		"name": sname,
		"faction_id": fid,
		"pos_x": int(pos.x),
		"pos_z": int(pos.y),
		"tenet": str(mapped[0]),
		"aspect": str(mapped[0]).to_lower(), # legacy field, now tenet-derived
		"migrated_from_aspect": bool(mapped[1]),
		"religion_id": str(metadata.get("religion_id", "")).strip_edges(),
		"treasury_recipient": recipient,
		"devotion_points": max(0, int(devotion_points)),
		"metadata": metadata.duplicate(true),
	}
	shrines[sid] = record
	if not treasury_balances.has(recipient):
		treasury_balances[recipient] = 0
	return {"ok": true, "status": STATUS_APPLIED, "shrine": inspect_shrine(sid)}


func dedicate_shrine(
	shrine_id: String,
	faction_id: String,
	treasury_recipient: String,
	new_aspect: String = ""
) -> Dictionary:
	var sid = shrine_id.strip_edges()
	if not shrines.has(sid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "shrine_not_found"}
	var recipient = treasury_recipient.strip_edges()
	if not is_valid_treasury_recipient(recipient):
		return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "invalid_treasury_recipient"}
	var rec: Dictionary = shrines[sid]
	if not new_aspect.strip_edges().is_empty():
		var mapped = tenet_or_legacy(new_aspect)
		if str(mapped[0]).is_empty():
			return {"ok": false, "status": STATUS_INVALID, "reason": "unknown_tenet"}
		rec["tenet"] = str(mapped[0])
		rec["aspect"] = str(mapped[0]).to_lower()
		rec["migrated_from_aspect"] = bool(mapped[1])
	rec["faction_id"] = faction_id.strip_edges()
	rec["treasury_recipient"] = recipient
	shrines[sid] = rec
	if not treasury_balances.has(recipient):
		treasury_balances[recipient] = 0
	return {"ok": true, "status": STATUS_APPLIED, "shrine": inspect_shrine(sid)}


func inspect_shrine(shrine_id: String) -> Dictionary:
	var sid = shrine_id.strip_edges()
	if not shrines.has(sid):
		return {}
	var rec: Dictionary = shrines[sid].duplicate(true)
	rec["pos"] = Vector2i(int(rec.get("pos_x", 0)), int(rec.get("pos_z", 0)))
	rec["devotion_tier"] = _devotion_tier(int(rec.get("devotion_points", 0)))
	rec["treasury_balance"] = int(treasury_balances.get(str(rec.get("treasury_recipient", "")), 0))
	return rec


func list_shrines(faction_id: String = "", aspect: String = "") -> Array:
	var fid = faction_id.strip_edges()
	var want_tenet = ""
	if not aspect.strip_edges().is_empty():
		want_tenet = str(tenet_or_legacy(aspect)[0])
	var keys = shrines.keys()
	keys.sort()
	var out: Array = []
	for key in keys:
		var rec: Dictionary = shrines[key]
		if not fid.is_empty() and str(rec.get("faction_id", "")) != fid:
			continue
		if not want_tenet.is_empty() and str(rec.get("tenet", "")) != want_tenet:
			continue
		out.append(inspect_shrine(str(key)))
	return out


static func _devotion_tier(points: int) -> String:
	if points >= 200:
		return "sanctified"
	if points >= 100:
		return "revered"
	if points >= 40:
		return "tended"
	if points >= 10:
		return "lit"
	return "unlit"


# --- Blessings catalog & timed buffs ---

func get_blessing_catalog() -> Dictionary:
	return BLESSING_CATALOG.duplicate(true)


func get_ritual_catalog() -> Dictionary:
	return RITUAL_CATALOG.duplicate(true)


func apply_blessing(actor_npub: String, blessing_id: String, source_shrine_id: String = "", ts: int = 0) -> Dictionary:
	var actor = actor_npub.strip_edges()
	var bid = blessing_id.strip_edges()
	if actor.is_empty() or not BLESSING_CATALOG.has(bid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_actor_or_blessing"}
	var cd_map: Dictionary = blessing_cooldowns.get(actor, {})
	var cd_left = float(cd_map.get(bid, 0.0))
	if cd_left > 0.0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "blessing_on_cooldown", "cooldown_remaining_sec": cd_left}
	var spec: Dictionary = BLESSING_CATALOG[bid]
	var actor_map: Dictionary = active_blessings.get(actor, {})
	var entry = {
		"blessing_id": bid,
		"name": str(spec.get("name", bid)),
		"tenet": str(spec.get("tenet", "")),
		"aspect": str(spec.get("tenet", "")).to_lower(),
		"source_shrine_id": source_shrine_id.strip_edges(),
		"remaining_sec": float(spec.get("duration_sec", 0.0)),
		"duration_sec": float(spec.get("duration_sec", 0.0)),
		"applied_ts": ts,
		"effects": spec.get("effects", {}).duplicate(true),
	}
	actor_map[bid] = entry
	active_blessings[actor] = actor_map
	cd_map[bid] = float(spec.get("cooldown_sec", 0.0))
	blessing_cooldowns[actor] = cd_map
	return {"ok": true, "status": STATUS_APPLIED, "blessing": entry.duplicate(true)}


func tick_blessings(delta_sec: float) -> Dictionary:
	var dt = max(0.0, delta_sec)
	var expired: Array = []
	var active_count = 0
	for actor in active_blessings.keys():
		var actor_map: Dictionary = active_blessings[actor]
		for bid in actor_map.keys():
			var entry: Dictionary = actor_map[bid]
			var rem: float = float(entry.get("remaining_sec", 0.0)) - dt
			if rem <= 0.0:
				actor_map.erase(bid)
				expired.append({"actor_npub": str(actor), "blessing_id": str(bid)})
			else:
				entry["remaining_sec"] = rem
				actor_map[bid] = entry
				active_count += 1
		if actor_map.is_empty():
			active_blessings.erase(actor)
		else:
			active_blessings[actor] = actor_map
	for actor in blessing_cooldowns.keys():
		var cd_map: Dictionary = blessing_cooldowns[actor]
		for bid in cd_map.keys():
			var rem_cd: float = float(cd_map[bid]) - dt
			if rem_cd <= 0.0:
				cd_map.erase(bid)
			else:
				cd_map[bid] = rem_cd
		if cd_map.is_empty():
			blessing_cooldowns.erase(actor)
		else:
			blessing_cooldowns[actor] = cd_map
	return {"expired": expired, "active_count": active_count}


func expire_blessing(actor_npub: String, blessing_id: String) -> bool:
	var actor = actor_npub.strip_edges()
	var bid = blessing_id.strip_edges()
	if not active_blessings.has(actor):
		return false
	var actor_map: Dictionary = active_blessings[actor]
	if not actor_map.has(bid):
		return false
	actor_map.erase(bid)
	if actor_map.is_empty():
		active_blessings.erase(actor)
	else:
		active_blessings[actor] = actor_map
	return true


func get_actor_blessings(actor_npub: String) -> Dictionary:
	var actor = actor_npub.strip_edges()
	if not active_blessings.has(actor):
		return {}
	return active_blessings[actor].duplicate(true)


# --- Corruption meters & cleansing rituals (tithe never burned) ---

func set_actor_corruption(actor_npub: String, blight: float, hollowing: float) -> Dictionary:
	var actor = actor_npub.strip_edges()
	if actor.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_actor"}
	var entry = {"blight": _clamp_meter(blight), "hollowing": _clamp_meter(hollowing)}
	actor_corruption[actor] = entry
	return {"ok": true, "status": STATUS_APPLIED, "corruption": entry.duplicate(true)}


func get_actor_corruption(actor_npub: String) -> Dictionary:
	var actor = actor_npub.strip_edges()
	if not actor_corruption.has(actor):
		return {"blight": 0.0, "hollowing": 0.0}
	return actor_corruption[actor].duplicate(true)


func set_area_corruption(area_key: String, blight: float, hollowing: float) -> Dictionary:
	var key = area_key.strip_edges()
	if key.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_area_key"}
	var entry = {"blight": _clamp_meter(blight), "hollowing": _clamp_meter(hollowing)}
	area_corruption[key] = entry
	return {"ok": true, "status": STATUS_APPLIED, "corruption": entry.duplicate(true)}


func get_area_corruption(area_key: String) -> Dictionary:
	var key = area_key.strip_edges()
	if not area_corruption.has(key):
		return {"blight": 0.0, "hollowing": 0.0}
	return area_corruption[key].duplicate(true)


func perform_ritual(
	actor_npub: String,
	shrine_id: String,
	ritual_id: String,
	payment: Dictionary = {},
	target_area: String = "",
	ts: int = 0
) -> Dictionary:
	var actor = actor_npub.strip_edges()
	var sid = shrine_id.strip_edges()
	var rid = ritual_id.strip_edges()
	if actor.is_empty() or not shrines.has(sid) or not RITUAL_CATALOG.has(rid):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_actor_shrine_or_ritual"}
	var shrine: Dictionary = shrines[sid]
	var spec: Dictionary = RITUAL_CATALOG[rid]
	var coin_tithe = int(payment.get("coin_tithe", 0))
	var min_tithe = int(spec.get("min_coin_tithe", 0))
	if coin_tithe < 0:
		return {"ok": false, "status": STATUS_INVALID, "reason": "negative_coin_tithe"}
	var recipient = str(payment.get("treasury_recipient", shrine.get("treasury_recipient", ""))).strip_edges()
	if coin_tithe > 0 or payment.has("treasury_recipient"):
		if not is_valid_treasury_recipient(recipient):
			return {"ok": false, "status": STATUS_REJECTED_BURN, "reason": "coin_tithe_requires_valid_treasury_recipient"}
	var required_reagents: Dictionary = spec.get("reagents", {})
	var provided_reagents: Dictionary = payment.get("reagents", {})
	var has_all_reagents = true
	for rkey in required_reagents.keys():
		if int(provided_reagents.get(rkey, 0)) < int(required_reagents[rkey]):
			has_all_reagents = false
			break
	if not has_all_reagents and coin_tithe < min_tithe:
		return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_reagents_or_tithe"}
	if required_reagents.is_empty() and coin_tithe < min_tithe:
		return {"ok": false, "status": STATUS_INVALID, "reason": "insufficient_coin_tithe"}
	if coin_tithe > 0:
		treasury_balances[recipient] = int(treasury_balances.get(recipient, 0)) + coin_tithe
		treasury_ledger.append({
			"actor_npub": actor, "shrine_id": sid, "ritual_id": rid,
			"recipient": recipient, "amount": coin_tithe, "ts": ts,
		})
	var blight_delta = float(spec.get("blight_delta", 0.0))
	var hollow_delta = float(spec.get("hollowing_delta", 0.0))
	var cur_actor = get_actor_corruption(actor)
	var new_actor = {
		"blight": _clamp_meter(float(cur_actor.get("blight", 0.0)) + blight_delta),
		"hollowing": _clamp_meter(float(cur_actor.get("hollowing", 0.0)) + hollow_delta),
	}
	actor_corruption[actor] = new_actor
	var new_area = {}
	var area_key = target_area.strip_edges()
	if not area_key.is_empty():
		var cur_area = get_area_corruption(area_key)
		new_area = {
			"blight": _clamp_meter(float(cur_area.get("blight", 0.0)) + blight_delta),
			"hollowing": _clamp_meter(float(cur_area.get("hollowing", 0.0)) + hollow_delta),
		}
		area_corruption[area_key] = new_area
	var devotion_gain = int(spec.get("devotion_gain", 0))
	shrine["devotion_points"] = int(shrine.get("devotion_points", 0)) + devotion_gain
	shrines[sid] = shrine
	var blessing_id = str(spec.get("blessing_id", ""))
	var blessing_result = {}
	if not blessing_id.is_empty():
		blessing_result = apply_blessing(actor, blessing_id, sid, ts)
	return {
		"ok": true, "status": STATUS_APPLIED, "shrine_id": sid, "ritual_id": rid,
		"coin_tithe": coin_tithe,
		"treasury_recipient": recipient if coin_tithe > 0 else "",
		"devotion_points": int(shrine["devotion_points"]),
		"devotion_tier": _devotion_tier(int(shrine["devotion_points"])),
		"actor_corruption": new_actor, "area_corruption": new_area,
		"blessing": blessing_result,
	}


# --- Federation export / import (faith registry is cross-server, §6) ---

func export_faith_event(
	event_type: String,
	data: Dictionary,
	actor_npub: String = "",
	idempotency_key: String = "",
	ts: int = 0
) -> Dictionary:
	seq_counter += 1
	var ev_ts = ts if ts > 0 else int(Time.get_unix_time_from_system())
	var actor = actor_npub.strip_edges()
	var idem = idempotency_key.strip_edges()
	if idem.is_empty():
		idem = _make_stable_id("idem", [node_id, instance_id, seq_counter, event_type, ev_ts])
	var ev_id = _make_stable_id("faith", [node_id, instance_id, seq_counter, event_type, idem])
	var payload = {
		"seq": seq_counter, "instance": instance_id, "ts": ev_ts,
		"type": event_type, "prev": last_event_id, "data": data.duplicate(true),
		"idempotency-key": idem, "actor-npub": actor,
	}
	var event = {
		"id": ev_id, "kind": EVENT_KIND, "pubkey": actor, "created_at": ev_ts,
		"tags": [
			["d", FED_D_TAG], ["t", FED_T_TAG], ["node", node_id],
			["idempotency-key", idem], ["actor-npub", actor],
		],
		"content": payload,
	}
	last_event_id = ev_id
	_record_applied_id(ev_id)
	return event


func _has_required_tags(tags: Array) -> bool:
	var has_d = false
	var has_t = false
	for tag in tags:
		if tag is Array and tag.size() >= 2:
			if str(tag[0]) == "d" and str(tag[1]) == FED_D_TAG:
				has_d = true
			elif str(tag[0]) == "t" and str(tag[1]) == FED_T_TAG:
				has_t = true
	return has_d and has_t


func _extract_tag(tags: Array, key: String) -> String:
	for tag in tags:
		if tag is Array and tag.size() >= 2 and str(tag[0]) == key:
			return str(tag[1])
	return ""


func import_faith_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != EVENT_KIND:
		return {"ok": false, "status": STATUS_INVALID, "reason": "wrong_event_kind"}
	var ev_id = str(event.get("id", "")).strip_edges()
	if ev_id.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_event_id"}
	if applied_set.has(ev_id):
		return {"ok": false, "status": STATUS_DUPLICATE, "event_id": ev_id, "reason": "already_applied"}
	var tags_variant = event.get("tags", [])
	if not (tags_variant is Array) or not _has_required_tags(tags_variant):
		return {"ok": false, "status": STATUS_INVALID, "event_id": ev_id, "reason": "missing_fed_tags"}
	var tags: Array = tags_variant
	var ev_node = _extract_tag(tags, "node")
	if ev_node.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "event_id": ev_id, "reason": "missing_node_tag"}
	var content_variant = event.get("content", {})
	if not (content_variant is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "event_id": ev_id, "reason": "invalid_content_shape"}
	var content: Dictionary = content_variant
	var ev_type = str(content.get("type", "")).strip_edges()
	var ev_seq = int(content.get("seq", -1))
	var ev_ts = int(content.get("ts", event.get("created_at", 0)))
	var data_variant = content.get("data", {})
	if ev_type.is_empty() or ev_seq < 0 or not (data_variant is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "event_id": ev_id, "reason": "invalid_payload_fields"}
	var data: Dictionary = data_variant
	var actor = str(content.get("actor-npub", _extract_tag(tags, "actor-npub"))).strip_edges()
	var entity_key = _event_entity_key(ev_type, data, actor)
	var clock_candidate = {"seq": ev_seq, "ts": ev_ts, "node_id": ev_node, "id": ev_id}
	if not entity_key.is_empty() and not _is_lww_accepted(entity_key, clock_candidate):
		return {"ok": false, "status": STATUS_STALE, "event_id": ev_id, "type": ev_type, "reason": "lww_lost"}
	var res = {"ok": false, "status": STATUS_INVALID, "reason": "unknown_event_type"}
	match ev_type:
		"religion_found":
			var tenets: Array = data.get("tenets", [])
			res = found_religion(
				str(data.get("name", "")), str(data.get("founder", "")),
				str(tenets[0]) if tenets.size() > 0 else "",
				str(tenets[1]) if tenets.size() > 1 else "",
				str(data.get("stance", "")), str(data.get("holy_text", "")),
				{
					"id": str(data.get("religion_id", "")),
					"corruption_stance": str(data.get("corruption_stance", "Tolerate")),
					"founder_kind": str(data.get("founder_kind", "player")),
					"vampire_church": bool(data.get("vampire_church", false)),
					"treasury_recipient": str(data.get("treasury_recipient", "")),
					"day": int(data.get("founded_day", 0)),
				})
		"state_religion_set":
			res = set_state_religion(
				str(data.get("faction_id", "")), str(data.get("religion_id", "")),
				str(data.get("government", "")), int(data.get("day", 0)),
				bool(data.get("at_war", false)))
		"shrine_register":
			res = register_shrine(
				str(data.get("shrine_id", "")), str(data.get("name", "")),
				str(data.get("faction_id", "")),
				Vector2i(int(data.get("pos_x", 0)), int(data.get("pos_z", 0))),
				str(data.get("tenet", data.get("aspect", ""))),
				str(data.get("treasury_recipient", "")),
				int(data.get("devotion_points", 0)),
				data.get("metadata", {}))
		"shrine_dedicate":
			res = dedicate_shrine(
				str(data.get("shrine_id", "")), str(data.get("faction_id", "")),
				str(data.get("treasury_recipient", "")),
				str(data.get("tenet", data.get("aspect", ""))))
		"blessing_apply":
			res = apply_blessing(
				actor if not actor.is_empty() else str(data.get("actor_npub", "")),
				str(data.get("blessing_id", "")),
				str(data.get("source_shrine_id", "")), ev_ts)
		"ritual_perform":
			res = perform_ritual(
				actor if not actor.is_empty() else str(data.get("actor_npub", "")),
				str(data.get("shrine_id", "")), str(data.get("ritual_id", "")),
				data.get("payment", {}), str(data.get("target_area", "")), ev_ts)
		"corruption_update":
			var target_area = str(data.get("target_area", "")).strip_edges()
			if not target_area.is_empty():
				res = set_area_corruption(target_area, float(data.get("blight", 0.0)), float(data.get("hollowing", 0.0)))
			else:
				res = set_actor_corruption(
					actor if not actor.is_empty() else str(data.get("actor_npub", "")),
					float(data.get("blight", 0.0)), float(data.get("hollowing", 0.0)))
	if bool(res.get("ok", false)):
		_record_applied_id(ev_id)
		if not entity_key.is_empty():
			_update_lww_clock(entity_key, clock_candidate)
		if ev_seq > seq_counter:
			seq_counter = ev_seq
		last_event_id = ev_id
	res["event_id"] = ev_id
	res["type"] = ev_type
	return res


static func _event_entity_key(ev_type: String, data: Dictionary, actor: String) -> String:
	match ev_type:
		"religion_found":
			return "religion:" + str(data.get("religion_id", "")).strip_edges()
		"state_religion_set":
			return "state_religion:" + str(data.get("faction_id", "")).strip_edges()
		"shrine_register", "shrine_dedicate":
			return "shrine:" + str(data.get("shrine_id", "")).strip_edges()
		"blessing_apply":
			var a: String = actor if not actor.is_empty() else str(data.get("actor_npub", "")).strip_edges()
			return "blessing:" + a + ":" + str(data.get("blessing_id", "")).strip_edges()
		"corruption_update":
			var area = str(data.get("target_area", "")).strip_edges()
			if not area.is_empty():
				return "corruption_area:" + area
			var act: String = actor if not actor.is_empty() else str(data.get("actor_npub", "")).strip_edges()
			return "corruption_actor:" + act
		"ritual_perform":
			return "ritual:" + str(data.get("shrine_id", "")).strip_edges()
	return ""


# --- Controller / KBM UI snapshot ---

func build_shrine_ui_snapshot(shrine_id: String, actor_npub: String = "", input_mode: String = "kbm") -> Dictionary:
	var mode = input_mode.strip_edges().to_lower()
	if mode != "controller":
		mode = "kbm"
	var shrine = inspect_shrine(shrine_id)
	if shrine.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "shrine_not_found"}
	var prompts = {
		"interact": "E" if mode == "kbm" else "A",
		"perform_ritual": "F" if mode == "kbm" else "X",
		"cycle_ritual": "Tab" if mode == "kbm" else "LB/RB",
		"close": "Esc" if mode == "kbm" else "B",
	}
	var rituals: Array = []
	var rkeys = RITUAL_CATALOG.keys()
	rkeys.sort()
	for rkey in rkeys:
		var spec: Dictionary = RITUAL_CATALOG[rkey]
		rituals.append({
			"id": str(spec.get("id", "")), "name": str(spec.get("name", "")),
			"tenet": str(spec.get("tenet", "")),
			"blight_delta": float(spec.get("blight_delta", 0.0)),
			"hollowing_delta": float(spec.get("hollowing_delta", 0.0)),
			"blessing_id": str(spec.get("blessing_id", "")),
			"reagents": spec.get("reagents", {}).duplicate(true),
			"min_coin_tithe": int(spec.get("min_coin_tithe", 0)),
			"treasury_recipient": str(shrine.get("treasury_recipient", "")),
		})
	var religion_id = str(shrine.get("religion_id", ""))
	return {
		"ok": true, "input_mode": mode, "prompts": prompts,
		"shrine": {
			"shrine_id": str(shrine.get("shrine_id", "")),
			"name": str(shrine.get("name", "")),
			"faction_id": str(shrine.get("faction_id", "")),
			"tenet": str(shrine.get("tenet", "")),
			"religion_id": religion_id,
			"devotion_points": int(shrine.get("devotion_points", 0)),
			"devotion_tier": str(shrine.get("devotion_tier", "unlit")),
			"treasury_recipient": str(shrine.get("treasury_recipient", "")),
			"treasury_balance": int(shrine.get("treasury_balance", 0)),
		},
		"religion": inspect_religion(religion_id) if not religion_id.is_empty() else {},
		"actor_corruption": get_actor_corruption(actor_npub) if not actor_npub.is_empty() else {"blight": 0.0, "hollowing": 0.0},
		"actor_affliction": get_affliction(actor_npub) if not actor_npub.is_empty() else {},
		"active_blessings": get_actor_blessings(actor_npub) if not actor_npub.is_empty() else {},
		"rituals": rituals,
		"director_auto_run": director_auto_run,
	}


# --- JSON-safe persistence (no direct disk I/O); v1 aspect saves migrate ---

func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"instance_id": instance_id,
		"director_auto_run": director_auto_run,
		"seq_counter": seq_counter,
		"last_event_id": last_event_id,
		"religions": religions.duplicate(true),
		"state_religions": state_religions.duplicate(true),
		"afflictions": afflictions.duplicate(true),
		"shrines": shrines.duplicate(true),
		"active_blessings": active_blessings.duplicate(true),
		"blessing_cooldowns": blessing_cooldowns.duplicate(true),
		"actor_corruption": actor_corruption.duplicate(true),
		"area_corruption": area_corruption.duplicate(true),
		"treasury_balances": treasury_balances.duplicate(true),
		"treasury_ledger": treasury_ledger.duplicate(true),
		"applied_ids": applied_ids.duplicate(true),
		"entity_clock": entity_clock.duplicate(true),
	}


func from_dict(state: Dictionary) -> void:
	node_id = str(state.get("node_id", DEFAULT_NODE_ID))
	instance_id = str(state.get("instance_id", "local"))
	director_auto_run = bool(state.get("director_auto_run", false))
	seq_counter = int(state.get("seq_counter", 0))
	last_event_id = str(state.get("last_event_id", ""))
	religions = state.get("religions", {}).duplicate(true)
	state_religions = state.get("state_religions", {}).duplicate(true)
	afflictions = state.get("afflictions", {}).duplicate(true)
	shrines = state.get("shrines", {}).duplicate(true)
	# v1 migration: shrine "aspect" (invented five) -> tenet, flagged.
	for sid in shrines.keys():
		var rec: Dictionary = shrines[sid]
		if str(rec.get("tenet", "")).is_empty():
			var mapped = tenet_or_legacy(str(rec.get("aspect", "")))
			rec["tenet"] = str(mapped[0])
			rec["migrated_from_aspect"] = bool(mapped[1])
			shrines[sid] = rec
	active_blessings = state.get("active_blessings", {}).duplicate(true)
	blessing_cooldowns = state.get("blessing_cooldowns", {}).duplicate(true)
	actor_corruption = state.get("actor_corruption", {}).duplicate(true)
	area_corruption = state.get("area_corruption", {}).duplicate(true)
	treasury_balances = state.get("treasury_balances", {}).duplicate(true)
	treasury_ledger = state.get("treasury_ledger", []).duplicate(true)
	entity_clock = state.get("entity_clock", {}).duplicate(true)
	applied_ids = []
	applied_set = {}
	var raw_ids: Array = state.get("applied_ids", [])
	for item in raw_ids:
		_record_applied_id(str(item))


# --- Headless selftest (load() + untyped vars per Godot 4.8 trap) ---

static func selftest() -> Array:
	var failures: Array = []
	var _script = load("res://scripts/faith_rituals.gd")
	if _script == null:
		failures.append("faith_rituals: failed to load script")
		return failures
	var sys = _script.new("argutara", "selftest-inst")
	if sys.director_auto_run != false:
		failures.append("faith_rituals: director_auto_run must default to false")

	# §6 religion object: exactly two distinct tenets, stance, holy text.
	var bad_tenet = sys.found_religion("Ember Cult", "npub1a", "ember", "Sun", "proselytizing", "Book of Embers")
	if bool(bad_tenet.get("ok", false)):
		failures.append("faith_rituals: legacy aspect must not be a tenet")
	var dup_tenet = sys.found_religion("Sun Cult", "npub1a", "Sun", "sun", "insular", "Book of Dawn")
	if bool(dup_tenet.get("ok", false)):
		failures.append("faith_rituals: duplicate tenets must reject")
	var dawn = sys.found_religion("Church of the Dawn", "npub1founder", "Sun", "Harvest", "proselytizing", "Book of Dawn", {"id": "rel_dawn", "corruption_stance": "Forbid"})
	if not bool(dawn.get("ok", false)):
		failures.append("faith_rituals: founding two-tenet religion failed")
	if sys.inspect_religion("rel_dawn").get("tenets", []) != ["Sun", "Harvest"]:
		failures.append("faith_rituals: religion tenets mismatch")
	if str(sys.inspect_religion("rel_dawn").get("corruption_stance", "")) != "Forbid":
		failures.append("faith_rituals: corruption stance mismatch")
	if bool(sys.set_corruption_stance("rel_dawn", "Embrace").get("ok", false)) != true:
		failures.append("faith_rituals: set_corruption_stance failed")
	if bool(sys.set_corruption_stance("rel_dawn", "Whatever").get("ok", false)):
		failures.append("faith_rituals: bogus corruption stance must reject")
	sys.set_corruption_stance("rel_dawn", "Forbid")
	var night = sys.found_religion("Night Court", "npub1vamp", "Undeath", "Darkness", "insular", "Book of Night", {"id": "rel_night", "founder_is_vampire": true, "corruption_stance": "Embrace"})
	if not bool(night.get("ok", false)) or not sys.is_vampire_church("rel_night"):
		failures.append("faith_rituals: vampire-founded faith must be a Vampire Church")
	var undeath_only = sys.found_religion("Grave Readers", "npub1mortal", "Undeath", "Knowledge", "insular", "Book of Graves", {"id": "rel_grave"})
	if not bool(undeath_only.get("ok", false)) or sys.is_vampire_church("rel_grave"):
		failures.append("faith_rituals: Undeath tenet alone must not make a Vampire Church")

	# §6 state religion: 30d cooldown, Fascist 14, wartime ban.
	if not bool(sys.set_state_religion("faction_iron", "rel_dawn", "monarchy", 100).get("ok", false)):
		failures.append("faith_rituals: first state religion adoption failed")
	var early = sys.set_state_religion("faction_iron", "rel_night", "monarchy", 129)
	if bool(early.get("ok", false)) or str(early.get("reason", "")) != "state_religion_cooldown":
		failures.append("faith_rituals: 30-day state religion cooldown not enforced")
	if not bool(sys.set_state_religion("faction_iron", "rel_night", "monarchy", 130).get("ok", false)):
		failures.append("faith_rituals: switch at day 30 must succeed")
	var war_switch = sys.set_state_religion("faction_iron", "rel_dawn", "monarchy", 500, true)
	if bool(war_switch.get("ok", false)) or str(war_switch.get("reason", "")) != "wartime_switching_ban":
		failures.append("faith_rituals: wartime switching ban not enforced")
	sys.set_state_religion("faction_fasc", "rel_dawn", "fascist", 100)
	if bool(sys.set_state_religion("faction_fasc", "rel_night", "fascist", 113).get("ok", false)):
		failures.append("faith_rituals: Fascist 14-day cooldown not enforced")
	if not bool(sys.set_state_religion("faction_fasc", "rel_night", "fascist", 114).get("ok", false)):
		failures.append("faith_rituals: Fascist switch at day 14 must succeed")

	# §6 cure: Vampire Church refuses; cure -> CURED-UNCONFIRMED 30d.
	sys.set_affliction("npub1vamp2", "vampire", 10)
	var refused_cure = sys.perform_cure_rite("npub1vamp2", "rel_night", 20)
	if bool(refused_cure.get("ok", false)) or str(refused_cure.get("reason", "")) != "vampire_church_refuses_cures":
		failures.append("faith_rituals: Vampire Church must refuse cures")
	var cure = sys.perform_cure_rite("npub1vamp2", "rel_dawn", 20)
	if not bool(cure.get("ok", false)) or str(cure["affliction"].get("state", "")) != "cured_unconfirmed":
		failures.append("faith_rituals: cure must land CURED-UNCONFIRMED")
	if int(cure["affliction"].get("confirm_deadline_day", -1)) != 50:
		failures.append("faith_rituals: confirmation deadline must be cure+30d")
	if not bool(sys.confirm_cure("npub1vamp2", 50).get("ok", false)):
		failures.append("faith_rituals: confirmation on deadline day must succeed")

	# Relapse stages one per 7 days past the deadline; werewolf parity.
	sys.set_affliction("npub1wolf", "werewolf", 10)
	sys.perform_cure_rite("npub1wolf", "rel_dawn", 20) # deadline 50
	sys.tick_afflictions(51)
	if str(sys.get_affliction("npub1wolf").get("relapse_stage", "")) != "STIRRING":
		failures.append("faith_rituals: relapse day deadline+1 must be STIRRING")
	sys.tick_afflictions(58)
	if str(sys.get_affliction("npub1wolf").get("relapse_stage", "")) != "THIRST":
		failures.append("faith_rituals: relapse +7d must be THIRST")
	sys.tick_afflictions(65)
	if str(sys.get_affliction("npub1wolf").get("relapse_stage", "")) != "SHADOW":
		failures.append("faith_rituals: relapse +14d must be SHADOW")
	if bool(sys.confirm_cure("npub1wolf", 65).get("ok", false)):
		failures.append("faith_rituals: late confirmation must reject")
	sys.tick_afflictions(72)
	var wolf = sys.get_affliction("npub1wolf")
	if str(wolf.get("relapse_stage", "")) != "FULL" or str(wolf.get("state", "")) != "afflicted":
		failures.append("faith_rituals: relapse +21d must be FULL/afflicted (werewolf parity)")

	# Blessing blocks accidental transmission (default 30d); bestowal consent-only.
	sys.set_affliction("npub1carrier", "vampire", 10)
	sys.apply_transmission_blessing("npub1carrier", "rel_dawn", 100)
	if sys.can_transmit_accidentally("npub1carrier", 130):
		failures.append("faith_rituals: blessing must block transmission through day+30")
	if not sys.can_transmit_accidentally("npub1carrier", 131):
		failures.append("faith_rituals: blessing must lapse after 30 days")
	var blocked = sys.attempt_accidental_transmission("npub1carrier", "npub1victim", 110)
	if bool(blocked.get("ok", false)) or not sys.get_affliction("npub1victim").is_empty():
		failures.append("faith_rituals: blessed carrier must not transmit accidentally")
	if bool(sys.bestow_vampirism("rel_night", "npub1victim", false, 110).get("ok", false)):
		failures.append("faith_rituals: bestowal without consent must reject")
	if bool(sys.bestow_vampirism("rel_dawn", "npub1victim", true, 110).get("ok", false)):
		failures.append("faith_rituals: non-Vampire-Church must not bestow")
	if not bool(sys.bestow_vampirism("rel_night", "npub1victim", true, 110).get("ok", false)):
		failures.append("faith_rituals: consented Vampire Church bestowal failed")

	# Shrines: legacy aspect maps to tenet, flagged; burn recipient rejected.
	var burn_shrine = sys.register_shrine("sh_bad", "Bad Shrine", "f_iron", Vector2i(0, 0), "War", "burn")
	if burn_shrine.get("status", "") != "rejected_burn":
		failures.append("faith_rituals: register_shrine should reject burn recipient")
	var reg = sys.register_shrine("sh_dominion", "Shrine of Dominion", "faction_iron_vigil", Vector2i(12, -8), "stone", "faction_iron_vigil", 5, {"religion_id": "rel_dawn"})
	if not bool(reg.get("ok", false)):
		failures.append("faith_rituals: failed to register shrine with legacy aspect")
	if str(sys.inspect_shrine("sh_dominion").get("tenet", "")) != "War" or not bool(sys.inspect_shrine("sh_dominion").get("migrated_from_aspect", false)):
		failures.append("faith_rituals: legacy stone aspect must map to War tenet, flagged")

	# Tithe no-burn routing (kept).
	sys.set_actor_corruption("npub1pilgrim", 60.0, 50.0)
	sys.set_area_corruption("emberdeep_0_0", 40.0, 35.0)
	var burn_ritual = sys.perform_ritual("npub1pilgrim", "sh_dominion", "dominion_oath", {"coin_tithe": 25, "treasury_recipient": "void"}, "emberdeep_0_0", 1000)
	if burn_ritual.get("status", "") != "rejected_burn":
		failures.append("faith_rituals: perform_ritual must reject burn/void treasury")
	var ritual_ok = sys.perform_ritual("npub1pilgrim", "sh_dominion", "dominion_oath", {"coin_tithe": 25}, "emberdeep_0_0", 1001)
	if not bool(ritual_ok.get("ok", false)):
		failures.append("faith_rituals: valid dominion_oath failed")
	if int(sys.treasury_balances.get("faction_iron_vigil", 0)) != 25:
		failures.append("faith_rituals: coin tithe did not route to faction treasury")
	if float(sys.get_actor_corruption("npub1pilgrim").get("blight", -1.0)) != 42.0:
		failures.append("faith_rituals: actor blight reduction mismatch")
	var dup_bless = sys.apply_blessing("npub1pilgrim", "iron_resolve", "sh_dominion", 1002)
	if bool(dup_bless.get("ok", false)):
		failures.append("faith_rituals: blessing cooldown not enforced")
	if int(sys.tick_blessings(241.0).get("active_count", -1)) != 0:
		failures.append("faith_rituals: blessing did not expire after duration")

	# Federation: religion_found + shrine_register, duplicate, stale, burn.
	var peer = _script.new("hybrid", "peer-inst")
	var ev_rel = sys.export_faith_event("religion_found", {
		"religion_id": "rel_sea", "name": "Tide Covenant", "founder": "npub1sailor",
		"tenets": ["Sea", "Wealth"], "stance": "proselytizing",
		"holy_text": "Book of Tides", "corruption_stance": "Tolerate",
	}, "npub1sailor", "idem-rel-sea-1", 2000)
	if peer.import_faith_event(ev_rel).get("status", "") != "applied":
		failures.append("faith_rituals: peer failed to apply religion_found event")
	if peer.import_faith_event(ev_rel).get("status", "") != "duplicate":
		failures.append("faith_rituals: peer failed to detect duplicate event")
	var ev_reg = sys.export_faith_event("shrine_register", {
		"shrine_id": "sh_ember", "name": "Emberdeep Altar", "faction_id": "faction_hearth",
		"pos_x": 4, "pos_z": 9, "aspect": "ember",
		"treasury_recipient": "faction_hearth", "devotion_points": 10,
	}, "npub1keeper", "idem-sh-ember-1", 2001)
	if peer.import_faith_event(ev_reg).get("status", "") != "applied":
		failures.append("faith_rituals: peer failed to apply shrine_register event")
	if str(peer.inspect_shrine("sh_ember").get("tenet", "")) != "Craft":
		failures.append("faith_rituals: imported legacy ember aspect must map to Craft")
	var stale_ev = {
		"id": "faith_stale_0001", "kind": 30078, "pubkey": "npub1keeper", "created_at": 1999,
		"tags": [["d", "argutara-faith"], ["t", "argutus-fed"], ["node", "vanilla"]],
		"content": {"seq": 0, "instance": "stale-inst", "ts": 1999, "type": "shrine_dedicate", "prev": "",
			"data": {"shrine_id": "sh_ember", "faction_id": "faction_other", "treasury_recipient": "faction_other"},
			"idempotency-key": "idem-stale-1", "actor-npub": "npub1keeper"},
	}
	if peer.import_faith_event(stale_ev).get("status", "") != "stale":
		failures.append("faith_rituals: peer failed to reject stale LWW event")
	if peer.import_faith_event({"id": "bad_1", "kind": 1, "tags": [], "content": {}}).get("status", "") != "invalid":
		failures.append("faith_rituals: peer failed to reject invalid kind")
	var burn_ev = sys.export_faith_event("shrine_dedicate", {
		"shrine_id": "sh_ember", "faction_id": "faction_hearth", "treasury_recipient": "burn",
	}, "npub1keeper", "idem-burn-1", 2005)
	if peer.import_faith_event(burn_ev).get("status", "") != "rejected_burn":
		failures.append("faith_rituals: peer failed to reject burn dedication event")

	# UI snapshot + round-trip + v1 migration.
	var snap_pad = sys.build_shrine_ui_snapshot("sh_dominion", "npub1pilgrim", "controller")
	if snap_pad.get("prompts", {}).get("perform_ritual", "") != "X":
		failures.append("faith_rituals: controller prompt mapping mismatch")
	var saved = sys.to_dict()
	var restored = _script.new("argutara", "restored")
	restored.from_dict(saved)
	if restored.list_shrines().size() != sys.list_shrines().size():
		failures.append("faith_rituals: to_dict/from_dict shrine count mismatch")
	if restored.list_religions().size() != sys.list_religions().size():
		failures.append("faith_rituals: to_dict/from_dict religion count mismatch")
	if int(restored.treasury_balances.get("faction_iron_vigil", 0)) != 25:
		failures.append("faith_rituals: to_dict/from_dict treasury balance mismatch")
	var legacy = _script.new("argutara", "legacy")
	legacy.from_dict({"version": 1, "shrines": {"sh_old": {"shrine_id": "sh_old", "name": "Old", "faction_id": "f", "pos_x": 0, "pos_z": 0, "aspect": "grave", "treasury_recipient": "faction:f", "devotion_points": 0, "metadata": {}}}})
	if str(legacy.inspect_shrine("sh_old").get("tenet", "")) != "Death" or not bool(legacy.inspect_shrine("sh_old").get("migrated_from_aspect", false)):
		failures.append("faith_rituals: v1 aspect save must migrate grave->Death, flagged")

	return failures
