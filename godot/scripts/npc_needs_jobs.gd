# Argutara — Round 7, Lane 4: `npc-needs-jobs`
# MIT License (clean-room implementation). Original clean-room assets only.
# Base target: NerdTyler/argutara main @ f7bb93a (v0.23.18)
# Alignment: NerdTyler/argutus-npcs (48b6640) — "access, never power" reputation
# and §24.2 local barks (`bridge_excluded: true`).
#
# Godot 4.8 note: callers using preload() MUST rename the const to NpcNeedsJobsMod
# to avoid shadowing `class_name NpcNeedsJobs`.

class_name NpcNeedsJobs
extends RefCounted

const SCHEMA_VERSION: int = 1
const APP_NAME: String = "argutus-npcs"
const KIND_APP_DATA: int = 30078
const NPC_JOBS_D_TAG: String = "argutara-npc-jobs"
const NPC_JOBS_T_TAG: String = "argutus-fed"
const NPCS_PLUGIN_T_TAG: String = "argutus-npcs"

const MAX_APPLIED_IDS: int = 8192
const NEED_MIN: float = 0.0
const NEED_MAX: float = 100.0
const MINUTE_MIN: int = 0
const MINUTE_MAX: int = 1439
const DEFAULT_QUIT_MISSED_THRESHOLD: int = 3
const REPUTATION_POLICY: String = "access_never_power"

# Verified ArgutusSystems.TAX_RATES — zero burned money; tax > 0 requires valid treasury_id.
const TAX_RATES: Dictionary = {
	"fascist": 0.10,
	"monarchy": 0.05,
	"junta": 0.05,
	"theocracy": 0.05,
	"feudal": 0.05,
	"technocracy": 0.05,
	"republic": 0.05,
	"collective": 0.05,
	"oligarchy": 0.01,
	"anarchist": 0.00,
	"warband": 0.00,
	"wilderness": 0.00,
}

# Supported jobs and default daily work shifts (minute_of_day 0..1439).
const JOB_DEFS: Dictionary = {
	"farmer": {
		"title": "Duskgrain Farmer",
		"base_wage": 14,
		"work_windows": [{"start": 360, "end": 720}, {"start": 780, "end": 1080}],
		"rest_window": {"start": 1260, "end": 330},
		"access_tag": "granary_trade",
	},
	"miner": {
		"title": "Bogiron Miner",
		"base_wage": 18,
		"work_windows": [{"start": 420, "end": 720}, {"start": 780, "end": 1110}],
		"rest_window": {"start": 1320, "end": 390},
		"access_tag": "quarry_ledger",
	},
	"smith": {
		"title": "Hearthash Smith",
		"base_wage": 24,
		"work_windows": [{"start": 480, "end": 750}, {"start": 810, "end": 1140}],
		"rest_window": {"start": 1350, "end": 420},
		"access_tag": "forge_commissions",
	},
	"mason": {
		"title": "Grimwell Mason",
		"base_wage": 20,
		"work_windows": [{"start": 420, "end": 720}, {"start": 780, "end": 1080}],
		"rest_window": {"start": 1320, "end": 390},
		"access_tag": "masonry_blueprints",
	},
	"merchant": {
		"title": "Exchange Merchant",
		"base_wage": 22,
		"work_windows": [{"start": 510, "end": 780}, {"start": 840, "end": 1200}],
		"rest_window": {"start": 1380, "end": 450},
		"access_tag": "stall_permits",
	},
	"guard": {
		"title": "Watch Guard",
		"base_wage": 19,
		"work_windows": [{"start": 480, "end": 960}],
		"rest_window": {"start": 1380, "end": 420},
		"access_tag": "gate_passage",
	},
	"scribe": {
		"title": "Charter Scribe",
		"base_wage": 21,
		"work_windows": [{"start": 540, "end": 780}, {"start": 840, "end": 1140}],
		"rest_window": {"start": 1380, "end": 480},
		"access_tag": "archive_reading",
	},
	"apothecary": {
		"title": "Nightmoss Apothecary",
		"base_wage": 23,
		"work_windows": [{"start": 510, "end": 750}, {"start": 810, "end": 1140}],
		"rest_window": {"start": 1350, "end": 450},
		"access_tag": "herbarium_stock",
	},
}

# Dark fantasy §24.2 local barks — always marked bridge_excluded: true.
const LOCAL_BARKS: Dictionary = {
	"hungry": [
		"Stomach's hollow as an iron bell. Any duskgrain left at the stall?",
		"I'll mend the wall after I find a crust that isn't ash.",
	],
	"homeless": [
		"Cold mist off the bog last night. Need a dry roof before frost.",
		"Sleeping by the furnace grates wears a soul thin.",
	],
	"tired": [
		"Hands are shaking. I need a bench and a quiet hour.",
		"Long shift under the lantern smoke.",
	],
	"unsafe": [
		"Keep your blade close; the outer lane feels watched.",
		"Watch lanterns are out again near Ashwick Gate.",
	],
	"unpaid": [
		"No coin in the ledger again? I won't swing a hammer for promises.",
		"My tab is overdue. Settle the arrears or find another hand.",
	],
	"quit": [
		"Ledger's dry too many days. I'm hanging up my apron.",
		"Keep your unpaid charter. My tools leave with me.",
	],
	"working": [
		"Steady work keeps the hearth lit.",
		"Good timber, fair shift.",
	],
	"resting": [
		"Back on the roster come dawn.",
		"Quiet hours keep the hands true.",
	],
}

# "Access, never power" reputation tiers — unlock civic/trade access only, zero stat buffs.
const ACCESS_TIERS: Array = [
	{"min_rep": 0, "tier": "stranger", "access": ["public_square"]},
	{"min_rep": 25, "tier": "neighbor", "access": ["public_square", "basic_stalls", "notice_board"]},
	{"min_rep": 50, "tier": "trusted", "access": ["public_square", "basic_stalls", "notice_board", "guild_ledger", "archive_reading"]},
	{"min_rep": 80, "tier": "patron", "access": ["public_square", "basic_stalls", "notice_board", "guild_ledger", "archive_reading", "backroom_contracts", "priority_housing"]},
]

var node_id: String = "ironhearth-node-0"
var actor_npub: String = ""
var seq: int = 0
var director_enabled: bool = false # Director default OFF
var current_day: int = 1
var minute_of_day: int = 480 # 08:00
var quit_missed_threshold: int = DEFAULT_QUIT_MISSED_THRESHOLD
var default_regime: String = "republic"
var default_treasury_id: String = ""

var npcs: Dictionary = {} # npc_id -> Dictionary
var wage_ledger: Array = [] # audit entries for wages paid, accrued, missed, quit events
var treasury_balances: Dictionary = {} # treasury_id -> int (tax routed on wages)
var quit_history: Array = [] # records of unpaid-wage quits

var applied_ids: Array = [] # FIFO queue bounded by MAX_APPLIED_IDS
var applied_id_set: Dictionary = {}
var lww_state: Dictionary = {} # entity_key -> {seq, ts, node_id, id}


func _init(p_node_id: String = "ironhearth-node-0", p_actor_npub: String = "") -> void:
	node_id = p_node_id
	actor_npub = p_actor_npub
	director_enabled = false


static func get_tax_rate(regime: String) -> float:
	var key: String = regime.strip_edges().to_lower()
	if TAX_RATES.has(key):
		return float(TAX_RATES[key])
	return 0.0


static func compute_tax(gross_amount: int, regime: String) -> int:
	if gross_amount <= 0:
		return 0
	var rate: float = get_tax_rate(regime)
	if rate <= 0.0:
		return 0
	var raw: int = int(floor(float(gross_amount) * rate + 0.000001))
	return maxi(0, mini(raw, gross_amount))


# Strict LWW ordering: seq > ts > node_id > id.
static func compare_lww(a: Dictionary, b: Dictionary) -> int:
	var seq_a: int = int(a.get("seq", 0))
	var seq_b: int = int(b.get("seq", 0))
	if seq_a != seq_b:
		return 1 if seq_a > seq_b else -1

	var ts_a: int = int(a.get("ts", 0))
	var ts_b: int = int(b.get("ts", 0))
	if ts_a != ts_b:
		return 1 if ts_a > ts_b else -1

	var node_a: String = str(a.get("node_id", ""))
	var node_b: String = str(b.get("node_id", ""))
	if node_a != node_b:
		return 1 if node_a > node_b else -1

	var id_a: String = str(a.get("id", ""))
	var id_b: String = str(b.get("id", ""))
	if id_a != id_b:
		return 1 if id_a > id_b else -1

	return 0


static func _clamp_need(val: float) -> float:
	return clampf(val, NEED_MIN, NEED_MAX)


static func _clamp_minute(minute: int) -> int:
	var m: int = minute % 1440
	if m < 0:
		m += 1440
	return clampi(m, MINUTE_MIN, MINUTE_MAX)


static func _minute_in_window(minute: int, start_m: int, end_m: int) -> bool:
	if start_m <= end_m:
		return minute >= start_m and minute < end_m
	# Overnight wrap-around window (e.g., 1260..330)
	return minute >= start_m or minute < end_m


static func get_access_tier(reputation: float) -> Dictionary:
	var rep: float = clampf(reputation, 0.0, 100.0)
	var chosen: Dictionary = ACCESS_TIERS[0]
	for t in ACCESS_TIERS:
		if rep >= float(t.get("min_rep", 0)):
			chosen = t
	return {
		"policy": REPUTATION_POLICY,
		"reputation": rep,
		"tier": str(chosen.get("tier", "stranger")),
		"access": chosen.get("access", []).duplicate(),
		"power_bonus": 0, # Strictly zero combat/power bonus ("access, never power").
	}


func _remember_id(key: String) -> void:
	if key.is_empty() or applied_id_set.has(key):
		return
	applied_ids.append(key)
	applied_id_set[key] = true
	while applied_ids.size() > MAX_APPLIED_IDS:
		var evicted: String = str(applied_ids.pop_front())
		applied_id_set.erase(evicted)


func _recompute_morale(npc: Dictionary) -> float:
	var needs: Dictionary = npc.get("needs", {})
	var hunger: float = float(needs.get("hunger", 70.0))
	var housing: float = float(needs.get("housing", 70.0))
	var rest: float = float(needs.get("rest", 70.0))
	var safety: float = float(needs.get("safety", 70.0))
	var missed: int = int(npc.get("missed_pay_periods", 0))
	var arrears_penalty: float = minf(35.0, float(missed) * 10.0)
	var morale: float = _clamp_need((hunger * 0.30) + (housing * 0.25) + (rest * 0.20) + (safety * 0.25) - arrears_penalty)
	needs["morale"] = snapped(morale, 0.1)
	npc["needs"] = needs
	return float(needs["morale"])


func register_npc(params: Dictionary) -> Dictionary:
	var npc_id: String = str(params.get("npc_id", "")).strip_edges()
	if npc_id.is_empty():
		return {"ok": false, "error": "missing_npc_id"}

	var npc_name: String = str(params.get("name", npc_id)).strip_edges()
	var home_id: String = str(params.get("home_id", "")).strip_edges()
	var initial_housing: float = 85.0 if not home_id.is_empty() else 25.0
	var raw_needs: Dictionary = params.get("needs", {})

	var npc: Dictionary = {
		"npc_id": npc_id,
		"name": npc_name,
		"home_id": home_id,
		"job": "",
		"employer_id": "",
		"wage_per_day": 0,
		"wage_arrears": 0,
		"missed_pay_periods": 0,
		"total_wages_earned": 0,
		"personal_coins": maxi(0, int(params.get("personal_coins", 0))),
		"personal_items": params.get("personal_items", {}).duplicate(true),
		"reputation": clampf(float(params.get("reputation", 10.0)), 0.0, 100.0),
		"needs": {
			"hunger": _clamp_need(float(raw_needs.get("hunger", 80.0))),
			"housing": _clamp_need(float(raw_needs.get("housing", initial_housing))),
			"rest": _clamp_need(float(raw_needs.get("rest", 85.0))),
			"safety": _clamp_need(float(raw_needs.get("safety", 75.0))),
			"morale": 75.0,
		},
		"activity": "idle",
		"last_bark": {},
		"quit_count": 0,
		"seq": seq + 1,
	}
	seq += 1
	_recompute_morale(npc)
	npcs[npc_id] = npc

	var init_job: String = str(params.get("job", "")).strip_edges().to_lower()
	if not init_job.is_empty():
		var assign_res: Dictionary = assign_job(
			npc_id,
			init_job,
			str(params.get("employer_id", "ironhearth_guild")),
			int(params.get("wage_per_day", -1))
		)
		if not bool(assign_res.get("ok", false)):
			return assign_res

	return {"ok": true, "npc_id": npc_id, "name": npc_name}


func assign_job(npc_id: String, job_id: String, employer_id: String = "", wage_override: int = -1) -> Dictionary:
	if not npcs.has(npc_id):
		return {"ok": false, "error": "npc_not_found"}
	var job_key: String = job_id.strip_edges().to_lower()
	if not JOB_DEFS.has(job_key):
		return {"ok": false, "error": "unknown_job", "job": job_key}

	var def: Dictionary = JOB_DEFS[job_key]
	var npc: Dictionary = npcs[npc_id]
	var wage: int = int(def.get("base_wage", 15)) if wage_override < 0 else maxi(1, wage_override)
	seq += 1
	npc["job"] = job_key
	npc["employer_id"] = employer_id.strip_edges()
	npc["wage_per_day"] = wage
	npc["missed_pay_periods"] = 0
	npc["seq"] = seq
	npcs[npc_id] = npc
	return {
		"ok": true,
		"npc_id": npc_id,
		"job": job_key,
		"title": str(def.get("title", job_key)),
		"employer_id": npc["employer_id"],
		"wage_per_day": wage,
	}


func clear_job(npc_id: String, reason: String = "manual") -> Dictionary:
	if not npcs.has(npc_id):
		return {"ok": false, "error": "npc_not_found"}
	var npc: Dictionary = npcs[npc_id]
	var prev_job: String = str(npc.get("job", ""))
	seq += 1
	npc["job"] = ""
	npc["employer_id"] = ""
	npc["wage_per_day"] = 0
	npc["activity"] = "idle"
	npc["seq"] = seq
	npcs[npc_id] = npc
	return {"ok": true, "npc_id": npc_id, "previous_job": prev_job, "reason": reason}


func set_housing(npc_id: String, home_id: String, quality: float = 85.0) -> Dictionary:
	if not npcs.has(npc_id):
		return {"ok": false, "error": "npc_not_found"}
	var npc: Dictionary = npcs[npc_id]
	var needs: Dictionary = npc["needs"]
	npc["home_id"] = home_id.strip_edges()
	needs["housing"] = _clamp_need(quality if not home_id.strip_edges().is_empty() else 20.0)
	npc["needs"] = needs
	_recompute_morale(npc)
	seq += 1
	npc["seq"] = seq
	npcs[npc_id] = npc
	return {"ok": true, "npc_id": npc_id, "home_id": npc["home_id"], "housing": float(needs["housing"])}


func adjust_needs(npc_id: String, deltas: Dictionary) -> Dictionary:
	if not npcs.has(npc_id):
		return {"ok": false, "error": "npc_not_found"}
	var npc: Dictionary = npcs[npc_id]
	var needs: Dictionary = npc["needs"]
	for k in ["hunger", "housing", "rest", "safety"]:
		if deltas.has(k):
			needs[k] = _clamp_need(float(needs.get(k, 50.0)) + float(deltas[k]))
	npc["needs"] = needs
	var morale: float = _recompute_morale(npc)
	seq += 1
	npc["seq"] = seq
	npcs[npc_id] = npc
	return {"ok": true, "npc_id": npc_id, "needs": needs.duplicate(true), "morale": morale}


# Evaluates scheduled activity for `minute_of_day` (0..1439).
func get_scheduled_activity(npc_id: String, minute: int = -1) -> String:
	if not npcs.has(npc_id):
		return "unknown"
	var m: int = minute_of_day if minute < 0 else _clamp_minute(minute)
	var npc: Dictionary = npcs[npc_id]
	var job_key: String = str(npc.get("job", ""))
	if job_key.is_empty() or not JOB_DEFS.has(job_key):
		# Unemployed NPC still eats/sleeps on civic rhythm.
		if _minute_in_window(m, 1320, 390):
			return "resting"
		if _minute_in_window(m, 720, 780):
			return "meal_break"
		return "idle"

	var def: Dictionary = JOB_DEFS[job_key]
	var rest_win: Dictionary = def.get("rest_window", {"start": 1320, "end": 390})
	if _minute_in_window(m, int(rest_win["start"]), int(rest_win["end"])):
		return "resting"
	for w in def.get("work_windows", []):
		if _minute_in_window(m, int(w["start"]), int(w["end"])):
			return "working"
	return "meal_break"


# Advances simulation by `delta_minutes`, updating schedule activity, needs, and §24.2 local bark.
func step_minutes(delta_minutes: int, safety_level: float = -1.0) -> Dictionary:
	var step_m: int = maxi(1, delta_minutes)
	var hours: float = float(step_m) / 60.0
	var total_m: int = minute_of_day + step_m
	var day_rollovers: int = total_m / 1440
	current_day += day_rollovers
	minute_of_day = _clamp_minute(total_m)

	var updated: int = 0
	for npc_id in npcs.keys():
		var npc: Dictionary = npcs[npc_id]
		var act: String = get_scheduled_activity(str(npc_id), minute_of_day)
		npc["activity"] = act
		var needs: Dictionary = npc["needs"]
		var hunger_decay: float = 2.8 * hours
		if act == "working":
			hunger_decay = 3.8 * hours
			needs["rest"] = _clamp_need(float(needs["rest"]) - 4.2 * hours)
		elif act == "resting":
			var shelter_bonus: float = 1.0 if not str(npc.get("home_id", "")).is_empty() else 0.55
			needs["rest"] = _clamp_need(float(needs["rest"]) + 10.5 * hours * shelter_bonus)
			hunger_decay = 1.4 * hours
		elif act == "meal_break":
			needs["hunger"] = _clamp_need(float(needs["hunger"]) + 14.0 * hours)
			needs["rest"] = _clamp_need(float(needs["rest"]) + 3.0 * hours)
			hunger_decay = 0.0

		needs["hunger"] = _clamp_need(float(needs["hunger"]) - hunger_decay)
		if str(npc.get("home_id", "")).is_empty():
			needs["housing"] = _clamp_need(float(needs["housing"]) - 1.5 * hours)
		if safety_level >= 0.0:
			var target_s: float = clampf(safety_level, 0.0, 100.0)
			needs["safety"] = _clamp_need(lerpf(float(needs["safety"]), target_s, minf(1.0, 0.35 * hours)))

		npc["needs"] = needs
		_recompute_morale(npc)
		npc["last_bark"] = build_local_bark(str(npc_id))
		npcs[npc_id] = npc
		updated += 1

	return {
		"ok": true,
		"day": current_day,
		"minute_of_day": minute_of_day,
		"day_rollovers": day_rollovers,
		"updated_npcs": updated,
	}


# §24.2 local bark — ALWAYS sets bridge_excluded: true.
func build_local_bark(npc_id: String, forced_mood: String = "") -> Dictionary:
	if not npcs.has(npc_id):
		return {"ok": false, "error": "npc_not_found", "bridge_excluded": true}
	var npc: Dictionary = npcs[npc_id]
	var needs: Dictionary = npc.get("needs", {})
	var mood: String = forced_mood
	if mood.is_empty():
		if int(npc.get("missed_pay_periods", 0)) >= quit_missed_threshold and str(npc.get("job", "")).is_empty():
			mood = "quit"
		elif int(npc.get("missed_pay_periods", 0)) > 0:
			mood = "unpaid"
		elif float(needs.get("hunger", 100.0)) < 35.0:
			mood = "hungry"
		elif float(needs.get("housing", 100.0)) < 35.0:
			mood = "homeless"
		elif float(needs.get("safety", 100.0)) < 35.0:
			mood = "unsafe"
		elif float(needs.get("rest", 100.0)) < 30.0:
			mood = "tired"
		elif str(npc.get("activity", "")) == "resting":
			mood = "resting"
		else:
			mood = "working"

	var pool: Array = LOCAL_BARKS.get(mood, LOCAL_BARKS["working"])
	var idx: int = abs((current_day + npc_id.hash())) % pool.size()
	return {
		"npc_id": npc_id,
		"mood": mood,
		"text": str(pool[idx]),
		"bridge_excluded": true, # §24.2 local-only invariant
	}


# Processes one wage payroll tick for an NPC.
# - On paid tick: routes tax to named treasury_id (rejects cleanly if tax > 0 and treasury_id empty!).
#   Clears missed_pay_periods and pays net wage into npc.personal_coins.
# - On unpaid tick: increments wage_arrears & missed_pay_periods.
#   If missed_pay_periods >= quit_missed_threshold, cleanly drops the job WITHOUT burning any
#   personal_coins or personal_items!
func process_wage_payout(params: Dictionary) -> Dictionary:
	var idem_key: String = str(params.get("idempotency_key", "")).strip_edges()
	if not idem_key.is_empty() and applied_id_set.has(idem_key):
		return {"ok": true, "deduped": true, "idempotency_key": idem_key}

	var npc_id: String = str(params.get("npc_id", "")).strip_edges()
	if not npcs.has(npc_id):
		return {"ok": false, "error": "npc_not_found"}

	var npc: Dictionary = npcs[npc_id]
	var job_key: String = str(npc.get("job", ""))
	if job_key.is_empty():
		return {"ok": false, "error": "npc_unemployed"}

	var wage_due: int = int(params.get("amount_due", int(npc.get("wage_per_day", 0))))
	if wage_due < 0:
		return {"ok": false, "error": "invalid_amount_due"}
	var amount_paid: int = maxi(0, int(params.get("amount_paid", 0)))
	var regime: String = str(params.get("regime", default_regime)).strip_edges().to_lower()
	var treasury_id: String = str(params.get("treasury_id", default_treasury_id)).strip_edges()
	var tax_rate: float = get_tax_rate(regime)
	var day: int = int(params.get("day", current_day))

	if amount_paid > 0 and tax_rate > 0.0 and treasury_id.is_empty():
		return {"ok": false, "error": "missing_treasury_recipient", "regime": regime}

	var tax_coins: int = 0
	var net_coins: int = 0
	var shortfall: int = 0
	var quit_triggered: bool = false

	if amount_paid > 0:
		tax_coins = compute_tax(amount_paid, regime)
		net_coins = amount_paid - tax_coins
		npc["personal_coins"] = int(npc.get("personal_coins", 0)) + net_coins
		npc["total_wages_earned"] = int(npc.get("total_wages_earned", 0)) + net_coins
		if tax_coins > 0:
			treasury_balances[treasury_id] = int(treasury_balances.get(treasury_id, 0)) + tax_coins

	# Apply payment toward arrears first, then current period due.
	var prev_arrears: int = int(npc.get("wage_arrears", 0))
	var total_owed: int = prev_arrears + wage_due
	var new_arrears: int = maxi(0, total_owed - amount_paid)
	shortfall = maxi(0, wage_due - amount_paid)
	npc["wage_arrears"] = new_arrears

	if amount_paid >= wage_due:
		npc["missed_pay_periods"] = 0
	else:
		npc["missed_pay_periods"] = int(npc.get("missed_pay_periods", 0)) + 1

	var entry: Dictionary = {
		"day": day,
		"npc_id": npc_id,
		"job": job_key,
		"employer_id": str(npc.get("employer_id", "")),
		"wage_due": wage_due,
		"amount_paid": amount_paid,
		"tax_coins": tax_coins,
		"net_coins": net_coins,
		"treasury_id": treasury_id,
		"regime": regime,
		"arrears_after": new_arrears,
		"missed_pay_periods": int(npc["missed_pay_periods"]),
		"quit": false,
	}

	# Clean quit on unpaid wages — preserves ALL personal_coins and personal_items intact.
	if int(npc["missed_pay_periods"]) >= quit_missed_threshold:
		quit_triggered = true
		var coins_preserved: int = int(npc.get("personal_coins", 0))
		var items_preserved: Dictionary = npc.get("personal_items", {}).duplicate(true)
		var prev_employer: String = str(npc.get("employer_id", ""))
		npc["job"] = ""
		npc["employer_id"] = ""
		npc["wage_per_day"] = 0
		npc["activity"] = "idle"
		npc["quit_count"] = int(npc.get("quit_count", 0)) + 1
		npc["last_bark"] = build_local_bark(npc_id, "quit")
		entry["quit"] = true
		quit_history.append({
			"day": day,
			"npc_id": npc_id,
			"previous_job": job_key,
			"previous_employer": prev_employer,
			"arrears_owed": new_arrears,
			"missed_pay_periods": int(npc["missed_pay_periods"]),
			"personal_coins_preserved": coins_preserved,
			"personal_items_preserved": items_preserved,
		})
	else:
		npc["last_bark"] = build_local_bark(npc_id)

	seq += 1
	npc["seq"] = seq
	_recompute_morale(npc)
	npcs[npc_id] = npc
	wage_ledger.append(entry)
	if not idem_key.is_empty():
		_remember_id(idem_key)

	return {
		"ok": true,
		"npc_id": npc_id,
		"amount_paid": amount_paid,
		"tax_coins": tax_coins,
		"net_coins": net_coins,
		"shortfall": shortfall,
		"arrears_after": new_arrears,
		"missed_pay_periods": int(npc["missed_pay_periods"]),
		"quit": quit_triggered,
		"personal_coins": int(npc.get("personal_coins", 0)),
		"bark": npc["last_bark"],
	}


# Exports federation sync event (`kind: 30078`) with LWW + idempotency-key + actor-npub.
# Note: §24.2 local barks are excluded from the bridged content payload.
func export_npc_jobs_event(now_ts: int = 0) -> Dictionary:
	seq += 1
	var exported_npcs: Dictionary = {}
	var npc_keys: Array = npcs.keys()
	npc_keys.sort()
	for k in npc_keys:
		var src: Dictionary = npcs[k]
		exported_npcs[str(k)] = {
			"npc_id": str(src.get("npc_id", k)),
			"name": str(src.get("name", k)),
			"home_id": str(src.get("home_id", "")),
			"job": str(src.get("job", "")),
			"employer_id": str(src.get("employer_id", "")),
			"wage_per_day": int(src.get("wage_per_day", 0)),
			"wage_arrears": int(src.get("wage_arrears", 0)),
			"missed_pay_periods": int(src.get("missed_pay_periods", 0)),
			"personal_coins": int(src.get("personal_coins", 0)),
			"personal_items": src.get("personal_items", {}).duplicate(true),
			"reputation": float(src.get("reputation", 0.0)),
			"needs": src.get("needs", {}).duplicate(true),
			"activity": str(src.get("activity", "idle")),
			"quit_count": int(src.get("quit_count", 0)),
		}

	var idem_key: String = "%s:npc-jobs:%d:%d" % [node_id, current_day, seq]
	var ev_id: String = "ev_%s_npcs_%d_%d" % [node_id, current_day, seq]
	var payload: Dictionary = {
		"app": APP_NAME,
		"kind": "npc-needs-jobs",
		"schema_version": SCHEMA_VERSION,
		"day": current_day,
		"minute_of_day": minute_of_day,
		"reputation_policy": REPUTATION_POLICY,
		"director_enabled": director_enabled,
		"quit_missed_threshold": quit_missed_threshold,
		"barks_bridged": false, # §24.2 enforcement
		"npcs": exported_npcs,
	}
	return {
		"id": ev_id,
		"kind": KIND_APP_DATA,
		"pubkey": actor_npub,
		"created_at": now_ts,
		"tags": [
			["d", NPC_JOBS_D_TAG],
			["t", NPC_JOBS_T_TAG],
			["t", NPCS_PLUGIN_T_TAG],
			["node", node_id],
		],
		"content": JSON.stringify(payload),
		"meta": {
			"node_id": node_id,
			"seq": seq,
			"ts": now_ts,
			"id": ev_id,
			"idempotency-key": idem_key,
			"actor-npub": actor_npub,
			"director_enabled": director_enabled,
		},
	}


func import_npc_jobs_event(ev: Dictionary) -> Dictionary:
	if int(ev.get("kind", -1)) != KIND_APP_DATA:
		return {"ok": false, "error": "invalid_kind"}

	var has_d: bool = false
	var has_t: bool = false
	var tags: Array = ev.get("tags", [])
	for tag in tags:
		if tag is Array and tag.size() >= 2:
			if str(tag[0]) == "d" and str(tag[1]) == NPC_JOBS_D_TAG:
				has_d = true
			if str(tag[0]) == "t" and str(tag[1]) == NPC_JOBS_T_TAG:
				has_t = true
	if not has_d or not has_t:
		return {"ok": false, "error": "missing_required_tags"}

	var meta: Dictionary = ev.get("meta", {})
	var idem_key: String = str(meta.get("idempotency-key", ev.get("id", ""))).strip_edges()
	if not idem_key.is_empty() and applied_id_set.has(idem_key):
		return {"ok": true, "deduped": true, "idempotency_key": idem_key}

	var raw_content = ev.get("content", "")
	var payload: Dictionary = {}
	if raw_content is Dictionary:
		payload = raw_content
	elif raw_content is String:
		var parsed = JSON.parse_string(raw_content)
		if parsed is Dictionary:
			payload = parsed
		else:
			return {"ok": false, "error": "invalid_content_json"}
	else:
		return {"ok": false, "error": "invalid_content_type"}

	if not payload.has("npcs") or not (payload["npcs"] is Dictionary):
		return {"ok": false, "error": "missing_npcs_map"}

	var cand_lww: Dictionary = {
		"seq": int(meta.get("seq", 0)),
		"ts": int(meta.get("ts", ev.get("created_at", 0))),
		"node_id": str(meta.get("node_id", ev.get("pubkey", ""))),
		"id": str(meta.get("id", ev.get("id", ""))),
	}
	var lww_key: String = "npc-needs-jobs"
	if lww_state.has(lww_key):
		if compare_lww(cand_lww, lww_state[lww_key]) <= 0:
			if not idem_key.is_empty():
				_remember_id(idem_key)
			return {"ok": true, "stale_ignored": true, "reason": "lww_lost"}

	current_day = int(payload.get("day", current_day))
	minute_of_day = _clamp_minute(int(payload.get("minute_of_day", minute_of_day)))
	var npcs_in: Dictionary = payload["npcs"]
	var imported: int = 0
	for k in npcs_in.keys():
		var src = npcs_in[k]
		if not (src is Dictionary):
			continue
		var npc_obj: Dictionary = src.duplicate(true)
		npc_obj["last_bark"] = {} # §24.2: never import remote barks
		_recompute_morale(npc_obj)
		npcs[str(k)] = npc_obj
		imported += 1

	lww_state[lww_key] = cand_lww
	if not idem_key.is_empty():
		_remember_id(idem_key)

	return {"ok": true, "imported_npcs": imported, "day": current_day, "minute_of_day": minute_of_day}


func build_ui_snapshot() -> Dictionary:
	var employed: int = 0
	var in_arrears: int = 0
	var total_arrears: int = 0
	var avg_morale: float = 0.0
	var roster: Array = []

	var keys: Array = npcs.keys()
	keys.sort()
	for k in keys:
		var n: Dictionary = npcs[k]
		var job_str: String = str(n.get("job", ""))
		if not job_str.is_empty():
			employed += 1
		var arr: int = int(n.get("wage_arrears", 0))
		if arr > 0:
			in_arrears += 1
			total_arrears += arr
		var needs: Dictionary = n.get("needs", {})
		avg_morale += float(needs.get("morale", 0.0))
		roster.append({
			"npc_id": str(n.get("npc_id", k)),
			"name": str(n.get("name", k)),
			"job": job_str,
			"activity": str(n.get("activity", "idle")),
			"morale": float(needs.get("morale", 0.0)),
			"wage_arrears": arr,
			"missed_pay_periods": int(n.get("missed_pay_periods", 0)),
			"access_tier": str(get_access_tier(float(n.get("reputation", 0.0)))["tier"]),
		})

	if not keys.is_empty():
		avg_morale = snapped(avg_morale / float(keys.size()), 0.1)

	return {
		"title": "Ironhearth Roster & Wages",
		"day": current_day,
		"minute_of_day": minute_of_day,
		"director_enabled": director_enabled,
		"reputation_policy": REPUTATION_POLICY,
		"npc_count": keys.size(),
		"employed_count": employed,
		"in_arrears_count": in_arrears,
		"total_arrears": total_arrears,
		"quit_count": quit_history.size(),
		"avg_morale": avg_morale,
		"roster": roster,
	}


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"node_id": node_id,
		"actor_npub": actor_npub,
		"seq": seq,
		"director_enabled": director_enabled,
		"current_day": current_day,
		"minute_of_day": minute_of_day,
		"quit_missed_threshold": quit_missed_threshold,
		"default_regime": default_regime,
		"default_treasury_id": default_treasury_id,
		"npcs": npcs.duplicate(true),
		"wage_ledger": wage_ledger.duplicate(true),
		"treasury_balances": treasury_balances.duplicate(true),
		"quit_history": quit_history.duplicate(true),
		"applied_ids": applied_ids.duplicate(true),
		"lww_state": lww_state.duplicate(true),
	}


func from_dict(d: Dictionary) -> void:
	node_id = str(d.get("node_id", "ironhearth-node-0"))
	actor_npub = str(d.get("actor_npub", ""))
	seq = int(d.get("seq", 0))
	director_enabled = bool(d.get("director_enabled", false))
	current_day = int(d.get("current_day", 1))
	minute_of_day = _clamp_minute(int(d.get("minute_of_day", 480)))
	quit_missed_threshold = maxi(1, int(d.get("quit_missed_threshold", DEFAULT_QUIT_MISSED_THRESHOLD)))
	default_regime = str(d.get("default_regime", "republic"))
	default_treasury_id = str(d.get("default_treasury_id", ""))
	npcs = d.get("npcs", {}).duplicate(true)
	wage_ledger = d.get("wage_ledger", []).duplicate(true)
	treasury_balances = d.get("treasury_balances", {}).duplicate(true)
	quit_history = d.get("quit_history", []).duplicate(true)
	applied_ids = d.get("applied_ids", []).duplicate(true)
	applied_id_set = {}
	for k in applied_ids:
		applied_id_set[str(k)] = true
	lww_state = d.get("lww_state", {}).duplicate(true)


# Godot 4.8 headless-safe selftest: uses load() and untyped vars (no ClassName.new()).
static func selftest() -> Array:
	var results = []
	var _script = load("res://scripts/npc_needs_jobs.gd")
	var sim = _script.new("ironhearth-test", "npub1ironhearth")

	# 1. Director default OFF & constants
	results.append({"name": "director_default_off", "pass": sim.director_enabled == false})
	results.append({"name": "max_applied_ids_8192", "pass": sim.MAX_APPLIED_IDS == 8192})

	# 2. Register NPC with job, personal coins/items, and check schedule
	var reg = sim.register_npc({
		"npc_id": "npc_bram",
		"name": "Bram Ashwick",
		"home_id": "cottage_ash_1",
		"job": "smith",
		"employer_id": "hearthash_guild",
		"personal_coins": 42,
		"personal_items": {"bogiron_hammer": 1},
		"reputation": 55.0,
	})
	var work_act = sim.get_scheduled_activity("npc_bram", 540) # 09:00
	var rest_act = sim.get_scheduled_activity("npc_bram", 60) # 01:00
	results.append({"name": "job_and_schedule_integration", "pass": reg["ok"] and work_act == "working" and rest_act == "resting"})

	# 3. "Access, never power" reputation check
	var tier = _script.get_access_tier(55.0)
	results.append({"name": "access_never_power", "pass": tier["tier"] == "trusted" and int(tier["power_bonus"]) == 0})

	# 4. Paid wage rejects missing treasury when tax > 0
	var bad_pay = sim.process_wage_payout({"npc_id": "npc_bram", "amount_due": 24, "amount_paid": 24, "regime": "republic", "treasury_id": ""})
	results.append({"name": "reject_wage_tax_without_treasury", "pass": (not bad_pay["ok"]) and bad_pay["error"] == "missing_treasury_recipient"})

	# 5. Paid wage routes tax cleanly to treasury
	var good_pay = sim.process_wage_payout({"npc_id": "npc_bram", "amount_due": 20, "amount_paid": 20, "regime": "monarchy", "treasury_id": "ironhearth_crown"})
	results.append({"name": "wage_tax_routed", "pass": good_pay["ok"] and good_pay["tax_coins"] == 1 and good_pay["net_coins"] == 19 and int(sim.treasury_balances.get("ironhearth_crown", 0)) == 1})

	# 6. Unpaid wages trigger clean quit after threshold WITHOUT burning personal items/coins
	var coins_before = int(sim.npcs["npc_bram"]["personal_coins"])
	var m1 = sim.process_wage_payout({"npc_id": "npc_bram", "amount_due": 20, "amount_paid": 0, "day": 2})
	var m2 = sim.process_wage_payout({"npc_id": "npc_bram", "amount_due": 20, "amount_paid": 0, "day": 3})
	var m3 = sim.process_wage_payout({"npc_id": "npc_bram", "amount_due": 20, "amount_paid": 0, "day": 4})
	var npc_after = sim.npcs["npc_bram"]
	results.append({"name": "unpaid_wage_quit_preserves_items", "pass": (not m1["quit"]) and (not m2["quit"]) and m3["quit"] and str(npc_after["job"]) == "" and int(npc_after["personal_coins"]) == coins_before and int(npc_after["personal_items"].get("bogiron_hammer", 0)) == 1 and int(npc_after["wage_arrears"]) == 60})

	# 7. §24.2 local bark has bridge_excluded: true
	var bark = sim.build_local_bark("npc_bram")
	results.append({"name": "local_bark_bridge_excluded", "pass": bool(bark.get("bridge_excluded", false)) == true})

	# 8. Export/import npc-jobs federation event roundtrip + dedup
	var ev = sim.export_npc_jobs_event(900)
	var peer = _script.new("cindervale-peer", "npub1cindervale")
	var imp = peer.import_npc_jobs_event(ev)
	var imp_dup = peer.import_npc_jobs_event(ev)
	results.append({"name": "npc_jobs_event_roundtrip", "pass": ev["kind"] == 30078 and imp["ok"] and imp["imported_npcs"] == 1 and bool(imp_dup.get("deduped", false))})

	# 9. Serialization roundtrip
	var snap = sim.to_dict()
	var sim2 = _script.new()
	sim2.from_dict(snap)
	results.append({"name": "dict_roundtrip", "pass": sim2.quit_history.size() == 1 and sim2.director_enabled == false})

	var failures: Array = []
	for r in results:
		if r is Dictionary and not bool(r.get("pass", r.get("ok", false))):
			failures.append("npc_needs_jobs: " + str(r.get("name", "?")))
		elif r is String:
			failures.append(r)
	return failures
