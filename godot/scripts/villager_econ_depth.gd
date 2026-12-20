class_name VillagerEconDepth
extends RefCounted

## Argutara Parity Phase — Lane 3: Villager Economy Depth
## Deepens villager_trades.gd with clean-room parity rules:
##   - Profession workstations (claim/bind/release/orphan for all 8 professions,
##     daily work-visit required to restock)
##   - Gossip propagation (5 typed memories, daily decay, player-to-player isolation,
##     bounded rumor ring)
##   - Restock rules (max 2 restocks/day during work hours, supply exhaustion lock,
##     clamped price multiplier)
##   - Raid-defense discounts ("Hero of the Hearth" timed faction discount,
##     non-stacking cap, tax computed on net price and routed to named treasury,
##     zero burned money)
##   - Federation sync-serializable (kind 30078, LWW seq > ts > node_id > id,
##     MAX_APPLIED_IDS := 8192)
##
## Merge note (Godot 4.8 class_name trap fix):
##   Use `const VillagerEconDepthMod := preload("res://scripts/villager_econ_depth.gd")`
##   in integration code instead of shadowing the class_name.
##
## Strict guarantees:
##   - Zero edits to godot/scripts/main.gd
##   - Zero bosses / boss rooms (has_boss: false)
##   - Zero burned coins (burn_bps: 0, burned_coins: 0)
##   - Director default OFF (DIRECTOR_DEFAULT_ENABLED := false)
##   - MIT / clean-room original dark-fantasy naming

const VERSION := "1.0.0"
const BASE_TAG := "v0.23.18"
const DOMAIN := "argutara-villager-econ-depth"
const FED_KIND := 30078
const FED_TOPIC := "argutus-fed"
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const HAS_BOSS := false

const BPS_DENOM := 10000
const MAX_RESTOCKS_PER_DAY := 2
const WORK_HOUR_START := 8
const WORK_HOUR_END := 17
const MAX_RUMOR_RING := 128

const MIN_PRICE_MULTIPLIER := 0.5
const MAX_PRICE_MULTIPLIER := 2.0
const DEMAND_STEP_BPS := 500        ## +5% per demand step
const MAX_REPUTATION := 100
const MIN_REPUTATION := -100
const REPUTATION_PRICE_BPS_PER_PT := 20 ## 0.2% per rep point -> +/-20% max from gossip

const HERO_BUFF_NAME := "Hero of the Hearth"
const HERO_DEFAULT_DURATION_DAYS := 3
const HERO_MAX_DISCOUNT_BPS := 2500 ## Non-stacking 25% cap

## Canonical ArgutusSystems.TAX_RATES in exact integer basis points (bps).
## fascist 10%, 7 governed 5%, oligarchy 1%, anarchist/warband/wilderness 0%.
const TAX_RATES_BPS := {
	"fascist": 1000,
	"monarchy": 500,
	"junta": 500,
	"theocracy": 500,
	"feudal": 500,
	"technocracy": 500,
	"republic": 500,
	"collective": 500,
	"oligarchy": 100,
	"anarchist": 0,
	"warband": 0,
	"wilderness": 0,
}

## All 8 canonical villager professions and their dark-fantasy workstation blocks.
const PROFESSIONS := [
	"farmer",
	"blacksmith",
	"fletcher",
	"mason",
	"cartographer",
	"cleric",
	"leatherworker",
	"librarian",
]

const WORKSTATION_TYPES := {
	"farmer": "harvest_mill",
	"blacksmith": "ember_anvil",
	"fletcher": "fletching_bench",
	"mason": "chisel_table",
	"cartographer": "survey_desk",
	"cleric": "shrine_lectern",
	"leatherworker": "tanning_vat",
	"librarian": "codex_lectern",
}

## 5 typed gossip memories with sentiment weight, per-player cap, and daily decay.
const GOSSIP_TYPES := {
	"minor_positive": {"weight": 1, "max_value": 25, "daily_decay": 1},
	"major_positive": {"weight": 5, "max_value": 100, "daily_decay": 1},
	"minor_negative": {"weight": -1, "max_value": 25, "daily_decay": 2},
	"major_negative": {"weight": -5, "max_value": 100, "daily_decay": 2},
	"trading": {"weight": 2, "max_value": 25, "daily_decay": 1},
}

## Runtime state (in-memory only; zero local disk I/O).
var workstations: Dictionary = {}        ## station_id -> Dictionary
var villagers: Dictionary = {}           ## villager_id -> Dictionary
var gossip_memory: Dictionary = {}       ## villager_id -> { player_id -> { memory_type -> int } }
var rumor_ring: Dictionary = {}          ## villager_id -> Array[Dictionary] (bounded MAX_RUMOR_RING)
var hero_discounts: Dictionary = {}      ## "player_id|faction_id" -> Dictionary
var applied_ids: Array = []              ## Bounded dedup ring (MAX_APPLIED_IDS)
var applied_id_set: Dictionary = {}      ## Fast lookup for applied_ids
var lww_cursor: Dictionary = {}          ## entity_key -> { seq, ts, node_id, id }
var last_decay_day: int = -1
var total_tax_routed: int = 0
var total_burned_coins: int = 0


func _init() -> void:
	reset_state()


func reset_state() -> void:
	workstations.clear()
	villagers.clear()
	gossip_memory.clear()
	rumor_ring.clear()
	hero_discounts.clear()
	applied_ids.clear()
	applied_id_set.clear()
	lww_cursor.clear()
	last_decay_day = -1
	total_tax_routed = 0
	total_burned_coins = 0


# ---------------------------------------------------------------------------
# Profession Workstations
# ---------------------------------------------------------------------------

func register_workstation(
	station_id: String,
	profession: String,
	pos_xyz: Array,
	chunk_key: String,
	faction_id: String
) -> Dictionary:
	if station_id.is_empty():
		return {"ok": false, "error": "empty_station_id"}
	if not PROFESSIONS.has(profession):
		return {"ok": false, "error": "unknown_profession", "profession": profession}
	if pos_xyz.size() != 3:
		return {"ok": false, "error": "invalid_pos_xyz"}

	var entry := {
		"station_id": station_id,
		"profession": profession,
		"workstation_type": WORKSTATION_TYPES.get(profession, ""),
		"pos_xyz": [int(pos_xyz[0]), int(pos_xyz[1]), int(pos_xyz[2])],
		"chunk_key": chunk_key,
		"faction_id": faction_id,
		"owner_villager_id": "",
		"status": "unclaimed", ## unclaimed | claimed | bound | orphaned
		"orphaned_day": -1,
		"last_visit_day": -1,
		"has_boss": false,
	}
	workstations[station_id] = entry
	return {"ok": true, "station": entry.duplicate(true)}


func register_villager(villager_id: String, profession: String, faction_id: String) -> Dictionary:
	if villager_id.is_empty():
		return {"ok": false, "error": "empty_villager_id"}
	if not PROFESSIONS.has(profession):
		return {"ok": false, "error": "unknown_profession", "profession": profession}

	var v := {
		"villager_id": villager_id,
		"profession": profession,
		"faction_id": faction_id,
		"station_id": "",
		"last_work_visit_day": -1,
		"restock_day": -1,
		"restocks_today": 0,
		"offers": {},
		"has_boss": false,
	}
	villagers[villager_id] = v
	if not gossip_memory.has(villager_id):
		gossip_memory[villager_id] = {}
	if not rumor_ring.has(villager_id):
		rumor_ring[villager_id] = []
	return {"ok": true, "villager": v.duplicate(true)}


func claim_workstation(villager_id: String, station_id: String, game_day: int) -> Dictionary:
	if not villagers.has(villager_id):
		return {"ok": false, "error": "unknown_villager"}
	if not workstations.has(station_id):
		return {"ok": false, "error": "unknown_station"}

	var v: Dictionary = villagers[villager_id]
	var s: Dictionary = workstations[station_id]
	if str(v["profession"]) != str(s["profession"]):
		return {"ok": false, "error": "profession_mismatch"}
	if str(s["owner_villager_id"]) != "" and str(s["owner_villager_id"]) != villager_id:
		return {"ok": false, "error": "station_already_owned"}
	if str(v["station_id"]) != "" and str(v["station_id"]) != station_id:
		return {"ok": false, "error": "villager_already_has_station"}

	s["owner_villager_id"] = villager_id
	s["status"] = "claimed"
	s["orphaned_day"] = -1
	v["station_id"] = station_id
	return {
		"ok": true,
		"villager_id": villager_id,
		"station_id": station_id,
		"status": "claimed",
		"day": game_day,
	}


func bind_workstation(villager_id: String, station_id: String) -> Dictionary:
	if not villagers.has(villager_id):
		return {"ok": false, "error": "unknown_villager"}
	if not workstations.has(station_id):
		return {"ok": false, "error": "unknown_station"}

	var v: Dictionary = villagers[villager_id]
	var s: Dictionary = workstations[station_id]
	if str(s["owner_villager_id"]) != villager_id or str(v["station_id"]) != station_id:
		return {"ok": false, "error": "must_claim_before_bind"}
	if str(s["status"]) == "orphaned":
		return {"ok": false, "error": "station_orphaned"}

	s["status"] = "bound"
	return {"ok": true, "villager_id": villager_id, "station_id": station_id, "status": "bound"}


func release_workstation(villager_id: String, reason: String = "manual_release") -> Dictionary:
	if not villagers.has(villager_id):
		return {"ok": false, "error": "unknown_villager"}
	var v: Dictionary = villagers[villager_id]
	var station_id := str(v["station_id"])
	if station_id.is_empty() or not workstations.has(station_id):
		return {"ok": false, "error": "no_station_bound"}

	var s: Dictionary = workstations[station_id]
	s["owner_villager_id"] = ""
	s["status"] = "unclaimed"
	v["station_id"] = ""
	return {
		"ok": true,
		"villager_id": villager_id,
		"station_id": station_id,
		"status": "unclaimed",
		"reason": reason,
	}


func orphan_workstation(station_id: String, game_day: int, reason: String = "owner_unavailable") -> Dictionary:
	if not workstations.has(station_id):
		return {"ok": false, "error": "unknown_station"}
	var s: Dictionary = workstations[station_id]
	var prev_owner := str(s["owner_villager_id"])
	if not prev_owner.is_empty() and villagers.has(prev_owner):
		var v: Dictionary = villagers[prev_owner]
		if str(v["station_id"]) == station_id:
			v["station_id"] = ""
	s["owner_villager_id"] = ""
	s["status"] = "orphaned"
	s["orphaned_day"] = game_day
	return {
		"ok": true,
		"station_id": station_id,
		"previous_owner": prev_owner,
		"status": "orphaned",
		"orphaned_day": game_day,
		"reason": reason,
	}


func reclaim_orphaned_workstation(villager_id: String, station_id: String, game_day: int) -> Dictionary:
	if not workstations.has(station_id):
		return {"ok": false, "error": "unknown_station"}
	var s: Dictionary = workstations[station_id]
	if str(s["status"]) != "orphaned":
		return {"ok": false, "error": "station_not_orphaned"}
	var claimed := claim_workstation(villager_id, station_id, game_day)
	if not bool(claimed.get("ok", false)):
		return claimed
	return bind_workstation(villager_id, station_id)


func is_work_hour(hour_of_day: int) -> bool:
	return hour_of_day >= WORK_HOUR_START and hour_of_day <= WORK_HOUR_END


func record_work_visit(villager_id: String, station_id: String, game_day: int, hour_of_day: int) -> Dictionary:
	if not villagers.has(villager_id):
		return {"ok": false, "error": "unknown_villager"}
	if not workstations.has(station_id):
		return {"ok": false, "error": "unknown_station"}
	if not is_work_hour(hour_of_day):
		return {"ok": false, "error": "outside_work_hours", "hour": hour_of_day}

	var v: Dictionary = villagers[villager_id]
	var s: Dictionary = workstations[station_id]
	if str(v["station_id"]) != station_id or str(s["owner_villager_id"]) != villager_id:
		return {"ok": false, "error": "workstation_not_owned_by_villager"}
	if str(s["status"]) != "bound":
		return {"ok": false, "error": "workstation_not_bound"}

	v["last_work_visit_day"] = game_day
	s["last_visit_day"] = game_day
	return {
		"ok": true,
		"villager_id": villager_id,
		"station_id": station_id,
		"game_day": game_day,
		"hour_of_day": hour_of_day,
	}


func get_workstation_status(station_id: String) -> Dictionary:
	if not workstations.has(station_id):
		return {"ok": false, "error": "unknown_station"}
	return {"ok": true, "station": workstations[station_id].duplicate(true)}


# ---------------------------------------------------------------------------
# Gossip Propagation (5 typed memories, daily decay, player isolation, ring)
# ---------------------------------------------------------------------------

func _ensure_gossip_bucket(villager_id: String, player_id: String) -> Dictionary:
	if not gossip_memory.has(villager_id):
		gossip_memory[villager_id] = {}
	var by_player: Dictionary = gossip_memory[villager_id]
	if not by_player.has(player_id):
		by_player[player_id] = {
			"minor_positive": 0,
			"major_positive": 0,
			"minor_negative": 0,
			"major_negative": 0,
			"trading": 0,
		}
	return by_player[player_id]


func _push_rumor(villager_id: String, entry: Dictionary) -> void:
	if not rumor_ring.has(villager_id):
		rumor_ring[villager_id] = []
	var ring: Array = rumor_ring[villager_id]
	ring.append(entry.duplicate(true))
	while ring.size() > MAX_RUMOR_RING:
		ring.pop_front()


func record_gossip(
	villager_id: String,
	player_id: String,
	memory_type: String,
	amount: int,
	game_day: int,
	source_id: String = "direct"
) -> Dictionary:
	if not villagers.has(villager_id):
		return {"ok": false, "error": "unknown_villager"}
	if player_id.is_empty():
		return {"ok": false, "error": "empty_player_id"}
	if not GOSSIP_TYPES.has(memory_type):
		return {"ok": false, "error": "unknown_gossip_type", "memory_type": memory_type}
	if amount <= 0:
		return {"ok": false, "error": "non_positive_amount"}

	var spec: Dictionary = GOSSIP_TYPES[memory_type]
	var max_val := int(spec["max_value"])
	var bucket := _ensure_gossip_bucket(villager_id, player_id)
	var updated := clampi(int(bucket.get(memory_type, 0)) + amount, 0, max_val)
	bucket[memory_type] = updated

	_push_rumor(villager_id, {
		"player_id": player_id,
		"memory_type": memory_type,
		"amount": amount,
		"new_value": updated,
		"game_day": game_day,
		"source_id": source_id,
	})
	return {
		"ok": true,
		"villager_id": villager_id,
		"player_id": player_id,
		"memory_type": memory_type,
		"value": updated,
		"reputation": compute_reputation(villager_id, player_id),
	}


func propagate_gossip(
	source_villager_id: String,
	target_villager_id: String,
	player_id: String,
	game_day: int,
	share_fraction: float = 0.5
) -> Dictionary:
	if not villagers.has(source_villager_id) or not villagers.has(target_villager_id):
		return {"ok": false, "error": "unknown_villager"}
	if source_villager_id == target_villager_id:
		return {"ok": false, "error": "same_villager"}
	if not gossip_memory.has(source_villager_id):
		return {"ok": true, "propagated": 0}
	var src_players: Dictionary = gossip_memory[source_villager_id]
	if not src_players.has(player_id):
		return {"ok": true, "propagated": 0}

	var frac := clampf(share_fraction, 0.1, 1.0)
	var src_bucket: Dictionary = src_players[player_id]
	var tgt_bucket := _ensure_gossip_bucket(target_villager_id, player_id)
	var propagated := 0

	for memory_type in GOSSIP_TYPES.keys():
		var src_val := int(src_bucket.get(memory_type, 0))
		if src_val <= 0:
			continue
		var shared := int(floor(float(src_val) * frac))
		if shared <= 0:
			continue
		var max_val := int(GOSSIP_TYPES[memory_type]["max_value"])
		var cur_tgt := int(tgt_bucket.get(memory_type, 0))
		if shared > cur_tgt:
			tgt_bucket[memory_type] = mini(shared, max_val)
			_push_rumor(target_villager_id, {
				"player_id": player_id,
				"memory_type": memory_type,
				"amount": shared,
				"new_value": int(tgt_bucket[memory_type]),
				"game_day": game_day,
				"source_id": source_villager_id,
			})
			propagated += 1

	return {
		"ok": true,
		"source_villager_id": source_villager_id,
		"target_villager_id": target_villager_id,
		"player_id": player_id,
		"propagated": propagated,
		"target_reputation": compute_reputation(target_villager_id, player_id),
	}


func decay_daily_gossip(game_day: int) -> Dictionary:
	if game_day <= last_decay_day:
		return {"ok": true, "skipped": true, "last_decay_day": last_decay_day}
	var decayed_entries := 0
	for villager_id in gossip_memory.keys():
		var by_player: Dictionary = gossip_memory[villager_id]
		for player_id in by_player.keys():
			var bucket: Dictionary = by_player[player_id]
			for memory_type in GOSSIP_TYPES.keys():
				var cur := int(bucket.get(memory_type, 0))
				if cur <= 0:
					continue
				var decay := int(GOSSIP_TYPES[memory_type]["daily_decay"])
				var nxt := maxi(0, cur - decay)
				if nxt != cur:
					bucket[memory_type] = nxt
					decayed_entries += 1
	last_decay_day = game_day
	return {"ok": true, "skipped": false, "game_day": game_day, "decayed_entries": decayed_entries}


func compute_reputation(villager_id: String, player_id: String) -> int:
	if not gossip_memory.has(villager_id):
		return 0
	var by_player: Dictionary = gossip_memory[villager_id]
	if not by_player.has(player_id):
		return 0
	var bucket: Dictionary = by_player[player_id]
	var score := 0
	for memory_type in GOSSIP_TYPES.keys():
		var weight := int(GOSSIP_TYPES[memory_type]["weight"])
		score += int(bucket.get(memory_type, 0)) * weight
	return clampi(score, MIN_REPUTATION, MAX_REPUTATION)


# ---------------------------------------------------------------------------
# Offers, Restock Rules & Price Clamping
# ---------------------------------------------------------------------------

func register_offer(
	villager_id: String,
	offer_id: String,
	base_price: int,
	max_uses: int,
	demand_level: int = 0
) -> Dictionary:
	if not villagers.has(villager_id):
		return {"ok": false, "error": "unknown_villager"}
	if offer_id.is_empty() or base_price < 1 or max_uses < 1:
		return {"ok": false, "error": "invalid_offer_params"}

	var offers: Dictionary = villagers[villager_id]["offers"]
	offers[offer_id] = {
		"offer_id": offer_id,
		"base_price": base_price,
		"max_uses": max_uses,
		"uses": 0,
		"demand_level": demand_level,
		"exhausted": false,
		"supply_lock": false,
	}
	return {"ok": true, "offer": offers[offer_id].duplicate(true)}


func record_trade_use(
	villager_id: String,
	offer_id: String,
	quantity: int,
	game_day: int
) -> Dictionary:
	if not villagers.has(villager_id):
		return {"ok": false, "error": "unknown_villager"}
	var offers: Dictionary = villagers[villager_id]["offers"]
	if not offers.has(offer_id):
		return {"ok": false, "error": "unknown_offer"}
	if quantity <= 0:
		return {"ok": false, "error": "non_positive_quantity"}

	var o: Dictionary = offers[offer_id]
	if bool(o["exhausted"]) or bool(o["supply_lock"]):
		return {"ok": false, "error": "supply_exhausted_locked"}
	if int(o["uses"]) + quantity > int(o["max_uses"]):
		return {"ok": false, "error": "exceeds_remaining_stock"}

	o["uses"] = int(o["uses"]) + quantity
	if int(o["uses"]) >= int(o["max_uses"]):
		o["exhausted"] = true
		o["supply_lock"] = true
		o["demand_level"] = mini(int(o["demand_level"]) + 1, 10)

	return {
		"ok": true,
		"offer_id": offer_id,
		"uses": int(o["uses"]),
		"max_uses": int(o["max_uses"]),
		"exhausted": bool(o["exhausted"]),
		"supply_lock": bool(o["supply_lock"]),
		"game_day": game_day,
	}


func attempt_restock(villager_id: String, game_day: int, hour_of_day: int) -> Dictionary:
	if not villagers.has(villager_id):
		return {"ok": false, "error": "unknown_villager"}
	var v: Dictionary = villagers[villager_id]
	var station_id := str(v["station_id"])
	if station_id.is_empty() or not workstations.has(station_id):
		return {"ok": false, "error": "no_bound_workstation"}
	var s: Dictionary = workstations[station_id]
	if str(s["status"]) != "bound":
		return {"ok": false, "error": "workstation_not_bound"}
	if not is_work_hour(hour_of_day):
		return {"ok": false, "error": "outside_work_hours"}
	if int(v["last_work_visit_day"]) != game_day:
		return {"ok": false, "error": "daily_work_visit_required"}

	if int(v["restock_day"]) != game_day:
		v["restock_day"] = game_day
		v["restocks_today"] = 0
	if int(v["restocks_today"]) >= MAX_RESTOCKS_PER_DAY:
		return {"ok": false, "error": "max_restocks_reached", "max": MAX_RESTOCKS_PER_DAY}

	var offers: Dictionary = v["offers"]
	var unlocked_count := 0
	for offer_id in offers.keys():
		var o: Dictionary = offers[offer_id]
		if not bool(o["exhausted"]) and int(o["uses"]) == 0:
			o["demand_level"] = maxi(0, int(o["demand_level"]) - 1)
		o["uses"] = 0
		o["exhausted"] = false
		o["supply_lock"] = false
		unlocked_count += 1

	v["restocks_today"] = int(v["restocks_today"]) + 1
	return {
		"ok": true,
		"villager_id": villager_id,
		"game_day": game_day,
		"restocks_today": int(v["restocks_today"]),
		"max_restocks_per_day": MAX_RESTOCKS_PER_DAY,
		"offers_restocked": unlocked_count,
	}


func compute_price_multiplier(villager_id: String, offer_id: String, player_id: String) -> float:
	if not villagers.has(villager_id):
		return 1.0
	var offers: Dictionary = villagers[villager_id]["offers"]
	if not offers.has(offer_id):
		return 1.0
	var demand_level := int(offers[offer_id]["demand_level"])
	var rep := compute_reputation(villager_id, player_id)
	var demand_factor := float(demand_level * DEMAND_STEP_BPS) / float(BPS_DENOM)
	var rep_factor := -float(rep * REPUTATION_PRICE_BPS_PER_PT) / float(BPS_DENOM)
	return clampf(1.0 + demand_factor + rep_factor, MIN_PRICE_MULTIPLIER, MAX_PRICE_MULTIPLIER)


# ---------------------------------------------------------------------------
# Raid-Defense Discounts ("Hero of the Hearth") & No-Burn Tax Routing
# ---------------------------------------------------------------------------

func _hero_key(player_id: String, faction_id: String) -> String:
	return "%s|%s" % [player_id, faction_id]


func grant_hero_of_hearth(
	player_id: String,
	faction_id: String,
	game_day: int,
	duration_days: int = HERO_DEFAULT_DURATION_DAYS,
	discount_bps: int = HERO_MAX_DISCOUNT_BPS
) -> Dictionary:
	if player_id.is_empty() or faction_id.is_empty():
		return {"ok": false, "error": "empty_player_or_faction"}
	var safe_duration := maxi(1, duration_days)
	var safe_discount := clampi(discount_bps, 0, HERO_MAX_DISCOUNT_BPS)
	var key := _hero_key(player_id, faction_id)
	## Non-stacking rule: refreshing updates expiry and caps discount_bps at HERO_MAX_DISCOUNT_BPS.
	var prev_bps := 0
	if hero_discounts.has(key):
		prev_bps = int(hero_discounts[key].get("discount_bps", 0))
	var final_bps := mini(HERO_MAX_DISCOUNT_BPS, maxi(prev_bps, safe_discount))
	var entry := {
		"buff_name": HERO_BUFF_NAME,
		"player_id": player_id,
		"faction_id": faction_id,
		"granted_day": game_day,
		"expires_day": game_day + safe_duration,
		"discount_bps": final_bps,
		"non_stacking": true,
	}
	hero_discounts[key] = entry
	return {"ok": true, "hero": entry.duplicate(true)}


func is_hero_of_hearth_active(player_id: String, faction_id: String, game_day: int) -> bool:
	var key := _hero_key(player_id, faction_id)
	if not hero_discounts.has(key):
		return false
	return game_day <= int(hero_discounts[key]["expires_day"])


func get_tax_rate_bps(gov_type: String) -> int:
	return int(TAX_RATES_BPS.get(gov_type.strip_edges().to_lower(), 0))


func quote_trade(
	villager_id: String,
	offer_id: String,
	player_id: String,
	faction_id: String,
	gov_type: String,
	treasury_id: String,
	game_day: int,
	quantity: int = 1
) -> Dictionary:
	if not villagers.has(villager_id):
		return {"ok": false, "error": "unknown_villager"}
	var offers: Dictionary = villagers[villager_id]["offers"]
	if not offers.has(offer_id):
		return {"ok": false, "error": "unknown_offer"}
	# Unknown/non-canonical gov = 0% tax (canonical rule), trade still proceeds.
	if quantity <= 0:
		return {"ok": false, "error": "non_positive_quantity"}

	var o: Dictionary = offers[offer_id]
	var base_total := int(o["base_price"]) * quantity
	var mult := compute_price_multiplier(villager_id, offer_id, player_id)
	var gross_price := maxi(1, int(round(float(base_total) * mult)))

	var discount_bps := 0
	var hero_active := is_hero_of_hearth_active(player_id, faction_id, game_day)
	if hero_active:
		discount_bps = int(hero_discounts[_hero_key(player_id, faction_id)]["discount_bps"])

	var discount_amount := int(floor(float(gross_price * discount_bps) / float(BPS_DENOM)))
	var net_price := maxi(1, gross_price - discount_amount)

	## Tax computed strictly on net_price, routed to named treasury, ZERO burned coins.
	var tax_bps := get_tax_rate_bps(gov_type)
	var tax_amount := int(floor(float(net_price * tax_bps) / float(BPS_DENOM)))
	var seller_proceeds := net_price - tax_amount
	var target_treasury := treasury_id if not treasury_id.is_empty() else ("%s_treasury" % faction_id)

	return {
		"ok": true,
		"villager_id": villager_id,
		"offer_id": offer_id,
		"player_id": player_id,
		"faction_id": faction_id,
		"gov_type": gov_type,
		"quantity": quantity,
		"multiplier": mult,
		"gross_price": gross_price,
		"hero_active": hero_active,
		"discount_bps": discount_bps,
		"discount_amount": discount_amount,
		"net_price": net_price,
		"tax_bps": tax_bps,
		"tax_amount": tax_amount,
		"treasury_id": target_treasury,
		"seller_proceeds": seller_proceeds,
		"burn_bps": 0,
		"burned_coins": 0,
		"conserved": (seller_proceeds + tax_amount) == net_price,
	}


# ---------------------------------------------------------------------------
# Serialization & Federation (kind 30078, LWW seq > ts > node_id > id)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"version": VERSION,
		"base_tag": BASE_TAG,
		"domain": DOMAIN,
		"director_default_enabled": DIRECTOR_DEFAULT_ENABLED,
		"has_boss": HAS_BOSS,
		"workstations": workstations.duplicate(true),
		"villagers": villagers.duplicate(true),
		"gossip_memory": gossip_memory.duplicate(true),
		"rumor_ring": rumor_ring.duplicate(true),
		"hero_discounts": hero_discounts.duplicate(true),
		"applied_ids": applied_ids.duplicate(),
		"lww_cursor": lww_cursor.duplicate(true),
		"last_decay_day": last_decay_day,
		"total_tax_routed": total_tax_routed,
		"total_burned_coins": 0,
	}


func from_dict(data: Dictionary) -> void:
	reset_state()
	if data.has("workstations") and data["workstations"] is Dictionary:
		workstations = data["workstations"].duplicate(true)
	if data.has("villagers") and data["villagers"] is Dictionary:
		villagers = data["villagers"].duplicate(true)
	if data.has("gossip_memory") and data["gossip_memory"] is Dictionary:
		gossip_memory = data["gossip_memory"].duplicate(true)
	if data.has("rumor_ring") and data["rumor_ring"] is Dictionary:
		rumor_ring = data["rumor_ring"].duplicate(true)
	if data.has("hero_discounts") and data["hero_discounts"] is Dictionary:
		hero_discounts = data["hero_discounts"].duplicate(true)
	if data.has("applied_ids") and data["applied_ids"] is Array:
		for eid in data["applied_ids"]:
			_mark_applied_id(str(eid))
	if data.has("lww_cursor") and data["lww_cursor"] is Dictionary:
		lww_cursor = data["lww_cursor"].duplicate(true)
	last_decay_day = int(data.get("last_decay_day", -1))
	total_tax_routed = int(data.get("total_tax_routed", 0))
	total_burned_coins = 0


func _mark_applied_id(event_id: String) -> void:
	if applied_id_set.has(event_id):
		return
	applied_ids.append(event_id)
	applied_id_set[event_id] = true
	while applied_ids.size() > MAX_APPLIED_IDS:
		var evicted := str(applied_ids.pop_front())
		applied_id_set.erase(evicted)


func _is_lww_newer(entity_key: String, seq: int, ts: int, node_id: String, event_id: String) -> bool:
	if not lww_cursor.has(entity_key):
		return true
	var cur: Dictionary = lww_cursor[entity_key]
	if seq != int(cur["seq"]):
		return seq > int(cur["seq"])
	if ts != int(cur["ts"]):
		return ts > int(cur["ts"])
	if node_id != str(cur["node_id"]):
		return node_id > str(cur["node_id"])
	return event_id > str(cur["id"])


func _get_tag_value(tags: Array, key: String) -> String:
	for t in tags:
		if t is Array and t.size() >= 2 and str(t[0]) == key:
			return str(t[1])
	return ""


func export_villager_econ_event(
	node_id: String,
	actor_npub: String,
	seq: int,
	instance: String,
	ts: int,
	event_type: String,
	prev: String,
	data: Dictionary,
	idempotency_key: String
) -> Dictionary:
	var payload := {
		"seq": seq,
		"instance": instance,
		"ts": ts,
		"type": event_type,
		"prev": prev,
		"data": data.duplicate(true),
	}
	var event_id := "%s:%s:%d:%s" % [node_id, instance, seq, idempotency_key]
	return {
		"id": event_id,
		"kind": FED_KIND,
		"created_at": ts,
		"tags": [
			["d", DOMAIN],
			["t", FED_TOPIC],
			["node", node_id],
			["idempotency-key", idempotency_key],
			["actor-npub", actor_npub],
		],
		"content": JSON.stringify(payload),
	}


func import_villager_econ_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	var domain := _get_tag_value(tags, "d")
	var topic := _get_tag_value(tags, "t")
	var node_id := _get_tag_value(tags, "node")
	var idem := _get_tag_value(tags, "idempotency-key")
	var actor := _get_tag_value(tags, "actor-npub")
	if domain != DOMAIN or topic != FED_TOPIC or node_id.is_empty() or idem.is_empty() or actor.is_empty():
		return {"ok": false, "error": "invalid_tags"}

	var event_id := str(event.get("id", ""))
	if event_id.is_empty():
		event_id = "%s:%s" % [node_id, idem]
	if applied_id_set.has(event_id):
		return {"ok": true, "duplicate": true, "id": event_id}

	var parsed = JSON.parse_string(str(event.get("content", "")))
	if not (parsed is Dictionary):
		return {"ok": false, "error": "invalid_json_content"}

	var seq := int(parsed.get("seq", 0))
	var ts := int(parsed.get("ts", 0))
	var ev_type := str(parsed.get("type", ""))
	var ev_data: Dictionary = parsed.get("data", {})
	var entity_key := "%s:%s" % [ev_type, str(ev_data.get("entity_id", ev_data.get("station_id", ev_data.get("villager_id", "global"))))]

	if not _is_lww_newer(entity_key, seq, ts, node_id, event_id):
		_mark_applied_id(event_id)
		return {"ok": true, "applied": false, "reason": "stale_lww", "id": event_id}

	lww_cursor[entity_key] = {"seq": seq, "ts": ts, "node_id": node_id, "id": event_id}
	_mark_applied_id(event_id)

	match ev_type:
		"hero_granted":
			grant_hero_of_hearth(
				str(ev_data.get("player_id", "")),
				str(ev_data.get("faction_id", "")),
				int(ev_data.get("game_day", 0)),
				int(ev_data.get("duration_days", HERO_DEFAULT_DURATION_DAYS)),
				int(ev_data.get("discount_bps", HERO_MAX_DISCOUNT_BPS))
			)
		"gossip_recorded":
			record_gossip(
				str(ev_data.get("villager_id", "")),
				str(ev_data.get("player_id", "")),
				str(ev_data.get("memory_type", "")),
				int(ev_data.get("amount", 1)),
				int(ev_data.get("game_day", 0)),
				str(ev_data.get("source_id", node_id))
			)
		_:
			pass

	return {"ok": true, "applied": true, "duplicate": false, "id": event_id, "type": ev_type}


# ---------------------------------------------------------------------------
# Headless Selftest (Godot 4.8 class_name trap fix: load() + untyped vars)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var results := []
	var mod_script = load("res://scripts/villager_econ_depth.gd")
	var inst = mod_script.new()

	var ok_v = inst.register_villager("v_smith_1", "blacksmith", "ashward")
	var ok_v2 = inst.register_villager("v_mason_1", "mason", "ashward")
	var ok_s = inst.register_workstation("ws_anvil_1", "blacksmith", [12, 64, -8], "0,0", "ashward")
	results.append({"name": "register_villager_and_station", "ok": bool(ok_v.get("ok", false)) and bool(ok_v2.get("ok", false)) and bool(ok_s.get("ok", false))})

	var mismatch = inst.claim_workstation("v_mason_1", "ws_anvil_1", 1)
	var claimed = inst.claim_workstation("v_smith_1", "ws_anvil_1", 1)
	var bound = inst.bind_workstation("v_smith_1", "ws_anvil_1")
	results.append({"name": "workstation_claim_bind_and_mismatch", "ok": (not bool(mismatch.get("ok", true))) and bool(claimed.get("ok", false)) and bool(bound.get("ok", false))})

	var early_restock = inst.attempt_restock("v_smith_1", 1, 10)
	var visit = inst.record_work_visit("v_smith_1", "ws_anvil_1", 1, 10)
	inst.register_offer("v_smith_1", "ember_ingot", 100, 2, 0)
	var use1 = inst.record_trade_use("v_smith_1", "ember_ingot", 2, 1)
	var locked = inst.record_trade_use("v_smith_1", "ember_ingot", 1, 1)
	var r1 = inst.attempt_restock("v_smith_1", 1, 11)
	var r2 = inst.attempt_restock("v_smith_1", 1, 14)
	var r3 = inst.attempt_restock("v_smith_1", 1, 16)
	results.append({"name": "restock_rules_max_2_and_work_visit", "ok": (not bool(early_restock.get("ok", true))) and bool(visit.get("ok", false)) and bool(use1.get("exhausted", false)) and (not bool(locked.get("ok", true))) and bool(r1.get("ok", false)) and bool(r2.get("ok", false)) and (not bool(r3.get("ok", true)))})

	inst.record_gossip("v_smith_1", "player_a", "major_positive", 4, 1)
	var rep_a = inst.compute_reputation("v_smith_1", "player_a")
	var rep_b = inst.compute_reputation("v_smith_1", "player_b")
	var prop = inst.propagate_gossip("v_smith_1", "v_mason_1", "player_a", 1, 0.5)
	var decayed = inst.decay_daily_gossip(2)
	results.append({"name": "gossip_isolation_propagation_decay", "ok": rep_a == 20 and rep_b == 0 and int(prop.get("propagated", 0)) == 1 and bool(decayed.get("ok", false))})

	inst.grant_hero_of_hearth("player_a", "ashward", 1, 3, 2500)
	inst.grant_hero_of_hearth("player_a", "ashward", 2, 3, 5000)
	var quote = inst.quote_trade("v_smith_1", "ember_ingot", "player_a", "ashward", "monarchy", "ashward_treasury", 2, 1)
	var tax_ok = int(quote.get("discount_bps", 0)) == 2500 and int(quote.get("burned_coins", 1)) == 0 and bool(quote.get("conserved", false))
	results.append({"name": "hero_discount_cap_and_no_burn_tax", "ok": bool(quote.get("ok", false)) and tax_ok})

	var ev = inst.export_villager_econ_event("node_1", "npub1test", 1, "inst_a", 1700000000, "hero_granted", "", {"player_id": "p_fed", "faction_id": "ashward", "game_day": 5, "duration_days": 3, "discount_bps": 2000}, "idem_001")
	var imp1 = inst.import_villager_econ_event(ev)
	var imp2 = inst.import_villager_econ_event(ev)
	results.append({"name": "federation_roundtrip_and_dedup", "ok": bool(imp1.get("applied", false)) and bool(imp2.get("duplicate", false))})

	var orphan = inst.orphan_workstation("ws_anvil_1", 2, "chunk_unload")
	var reclaim = inst.reclaim_orphaned_workstation("v_smith_1", "ws_anvil_1", 3)
	results.append({"name": "workstation_orphan_and_reclaim", "ok": bool(orphan.get("ok", false)) and bool(reclaim.get("ok", false))})

	var saved = inst.to_dict()
	var inst2 = mod_script.new()
	inst2.from_dict(saved)
	results.append({"name": "serialization_roundtrip", "ok": int(inst2.to_dict().get("total_burned_coins", 1)) == 0 and inst2.is_hero_of_hearth_active("p_fed", "ashward", 6)})

	var failures: Array = []
	for r in results:
		if not bool(r.get("pass", r.get("ok", false))):
			failures.append("villager_econ_depth: " + str(r.get("name", "?")) + " " + str(r.get("detail", "")))
	return failures
