class_name Enchanting
extends RefCounted
## Original dark-fantasy Enchanting & Anvil Combining module for Argutara (Round 6, Lane 4).
##
## Clean-room MIT implementation. Zero third-party voxel franchise names or references.
## Hard Invariants:
## 1. Zero burned coins: every coin fee and uniform government tax MUST route to
##    a named non-empty treasury account. Missing treasury rejects coin spends.
## 2. Uniform tax by governance type (no arbitrary per-player/guild skew).
## 3. No bosses, no boss-drop reagents, no boss-gated enchant tiers.
## 4. Godot 4.8 headless trap fix: inside `selftest()`, use `load()` and
##    untyped local vars (never `Enchanting.new()`).

const DOMAIN := "enchanting"
const FED_KIND := 30078
const FED_TOPIC := "argutus-fed"
const MAX_APPLIED_IDS := 8192
const MAX_LEDGER_ENTRIES := 512

const VALID_SLOTS := ["weapon", "armor", "tool", "relic"]

## Canonical uniform tax rates by government type (docs/DESIGN.md /
## tax_rates_canonical.gd). Unknown/non-canonical (e.g. guild) = 0%.
const GOV_TAX_RATES := {
	"fascist": 0.10,
	"monarchy": 0.05, "junta": 0.05, "theocracy": 0.05, "feudal": 0.05,
	"technocracy": 0.05, "republic": 0.05, "collective": 0.05,
	"oligarchy": 0.01,
	"anarchist": 0.0, "warband": 0.0, "wilderness": 0.0,
}

## Original dark-fantasy enchantment catalog (16 enchants across 4 slots).
## All reagents are ordinary dark-fantasy craft/delve materials (no boss drops).
const CATALOG := {
	# --- WEAPON (5) ---
	"cinder_edge": {
		"id": "cinder_edge",
		"name": "Cinder Edge",
		"slot": "weapon",
		"max_level": 3,
		"conflicts": ["rime_bite", "void_siphon"],
		"base_mana": 18,
		"mana_per_level": 12,
		"base_renown": 10,
		"renown_per_level": 8,
		"base_coin_fee": 20,
		"coin_per_level": 15,
		"reagents": {"ember_dust": 2, "charred_vellum": 1},
		"description": "Scorches steel with lingering hearth-ash residue.",
	},
	"rime_bite": {
		"id": "rime_bite",
		"name": "Rime Bite",
		"slot": "weapon",
		"max_level": 3,
		"conflicts": ["cinder_edge"],
		"base_mana": 18,
		"mana_per_level": 12,
		"base_renown": 10,
		"renown_per_level": 8,
		"base_coin_fee": 20,
		"coin_per_level": 15,
		"reagents": {"pale_salt": 2, "tallow_sigil": 1},
		"description": "Leaves a grave-frost chill that slows swift foes.",
	},
	"oath_breaker": {
		"id": "oath_breaker",
		"name": "Oath Breaker",
		"slot": "weapon",
		"max_level": 5,
		"conflicts": ["mercy_bound"],
		"base_mana": 20,
		"mana_per_level": 10,
		"base_renown": 15,
		"renown_per_level": 10,
		"base_coin_fee": 25,
		"coin_per_level": 12,
		"reagents": {"iron_filings": 3, "cracked_seal": 1},
		"description": "Bites deeper into sworn ward-bearers and stone constructs.",
	},
	"void_siphon": {
		"id": "void_siphon",
		"name": "Void Siphon",
		"slot": "weapon",
		"max_level": 2,
		"conflicts": ["cinder_edge"],
		"base_mana": 28,
		"mana_per_level": 20,
		"base_renown": 25,
		"renown_per_level": 20,
		"base_coin_fee": 40,
		"coin_per_level": 30,
		"reagents": {"night_ink": 2, "hollow_bead": 1},
		"description": "Draws a faint measure of vigor from clean strikes.",
	},
	"mercy_bound": {
		"id": "mercy_bound",
		"name": "Mercy Bound",
		"slot": "weapon",
		"max_level": 1,
		"conflicts": ["oath_breaker"],
		"base_mana": 22,
		"mana_per_level": 0,
		"base_renown": 12,
		"renown_per_level": 0,
		"base_coin_fee": 15,
		"coin_per_level": 0,
		"reagents": {"linen_cord": 2, "amber_wax": 1},
		"description": "Turns lethal blows aside, leaving humanoids subdued for arrest.",
	},
	# --- ARMOR (4) ---
	"iron_vow": {
		"id": "iron_vow",
		"name": "Iron Vow",
		"slot": "armor",
		"max_level": 4,
		"conflicts": ["wraith_veil"],
		"base_mana": 16,
		"mana_per_level": 11,
		"base_renown": 8,
		"renown_per_level": 7,
		"base_coin_fee": 18,
		"coin_per_level": 12,
		"reagents": {"rivet_slag": 2, "oiled_hide": 1},
		"description": "Hardens woven mail and plate against blunt and steel strikes.",
	},
	"wraith_veil": {
		"id": "wraith_veil",
		"name": "Wraith Veil",
		"slot": "armor",
		"max_level": 3,
		"conflicts": ["iron_vow"],
		"base_mana": 22,
		"mana_per_level": 14,
		"base_renown": 18,
		"renown_per_level": 12,
		"base_coin_fee": 28,
		"coin_per_level": 18,
		"reagents": {"moth_silk": 2, "soot_phial": 1},
		"description": "Mutes footfalls and blurs the wearer's outline at dusk.",
	},
	"ember_ward": {
		"id": "ember_ward",
		"name": "Ember Ward",
		"slot": "armor",
		"max_level": 3,
		"conflicts": ["frost_mantle"],
		"base_mana": 16,
		"mana_per_level": 10,
		"base_renown": 10,
		"renown_per_level": 8,
		"base_coin_fee": 20,
		"coin_per_level": 12,
		"reagents": {"slaked_lime": 2, "ember_dust": 1},
		"description": "Turns away forge heat, scalding steam, and cinder sparks.",
	},
	"frost_mantle": {
		"id": "frost_mantle",
		"name": "Frost Mantle",
		"slot": "armor",
		"max_level": 3,
		"conflicts": ["ember_ward"],
		"base_mana": 16,
		"mana_per_level": 10,
		"base_renown": 10,
		"renown_per_level": 8,
		"base_coin_fee": 20,
		"coin_per_level": 12,
		"reagents": {"coarse_wool": 2, "pale_salt": 1},
		"description": "Buffers against bitter wind, sleet, and biting cold.",
	},
	# --- TOOL (4) ---
	"quarry_cadence": {
		"id": "quarry_cadence",
		"name": "Quarry Cadence",
		"slot": "tool",
		"max_level": 4,
		"conflicts": ["gentle_extract"],
		"base_mana": 14,
		"mana_per_level": 9,
		"base_renown": 5,
		"renown_per_level": 5,
		"base_coin_fee": 14,
		"coin_per_level": 10,
		"reagents": {"whet_sand": 2, "resin_drop": 1},
		"description": "Steadies swing rhythm to clear stone and timber faster.",
	},
	"gentle_extract": {
		"id": "gentle_extract",
		"name": "Gentle Extract",
		"slot": "tool",
		"max_level": 1,
		"conflicts": ["vein_harvest", "quarry_cadence"],
		"base_mana": 24,
		"mana_per_level": 0,
		"base_renown": 18,
		"renown_per_level": 0,
		"base_coin_fee": 35,
		"coin_per_level": 0,
		"reagents": {"felt_strip": 2, "amber_wax": 2},
		"description": "Lifts fragile slate, glasswork, and ore seams wholly intact.",
	},
	"vein_harvest": {
		"id": "vein_harvest",
		"name": "Vein Harvest",
		"slot": "tool",
		"max_level": 3,
		"conflicts": ["gentle_extract"],
		"base_mana": 20,
		"mana_per_level": 15,
		"base_renown": 14,
		"renown_per_level": 12,
		"base_coin_fee": 25,
		"coin_per_level": 18,
		"reagents": {"copper_dust": 2, "charred_vellum": 1},
		"description": "Coaxes extra usable shards from raw mineral veins.",
	},
	"tempered_spine": {
		"id": "tempered_spine",
		"name": "Tempered Spine",
		"slot": "tool",
		"max_level": 3,
		"conflicts": [],
		"base_mana": 15,
		"mana_per_level": 10,
		"base_renown": 6,
		"renown_per_level": 6,
		"base_coin_fee": 16,
		"coin_per_level": 10,
		"reagents": {"quench_oil": 2, "iron_filings": 1},
		"description": "Fortifies hafts and edges so tools resist brittle wear.",
	},
	# --- RELIC (3) ---
	"tithe_keeper": {
		"id": "tithe_keeper",
		"name": "Tithe Keeper",
		"slot": "relic",
		"max_level": 2,
		"conflicts": ["soul_debt"],
		"base_mana": 20,
		"mana_per_level": 15,
		"base_renown": 20,
		"renown_per_level": 15,
		"base_coin_fee": 30,
		"coin_per_level": 20,
		"reagents": {"silver_thread": 1, "amber_wax": 2},
		"description": "Preserves charm seals and softens renown loss upon collapse.",
	},
	"soul_debt": {
		"id": "soul_debt",
		"name": "Soul Debt",
		"slot": "relic",
		"max_level": 2,
		"conflicts": ["tithe_keeper"],
		"base_mana": 24,
		"mana_per_level": 16,
		"base_renown": 22,
		"renown_per_level": 14,
		"base_coin_fee": 32,
		"coin_per_level": 20,
		"reagents": {"night_ink": 2, "cracked_seal": 1},
		"description": "Accelerates mana recovery at the expense of faster charm wear.",
	},
	"lantern_watch": {
		"id": "lantern_watch",
		"name": "Lantern Watch",
		"slot": "relic",
		"max_level": 3,
		"conflicts": [],
		"base_mana": 12,
		"mana_per_level": 8,
		"base_renown": 4,
		"renown_per_level": 4,
		"base_coin_fee": 12,
		"coin_per_level": 8,
		"reagents": {"tallow_sigil": 2, "moth_silk": 1},
		"description": "Projects a calm pale watch-glow through crypts and deep shafts.",
	},
}

const ANVIL_REPAIR_COIN_PER_POINT := 1
const ANVIL_PRIOR_WORK_STEP := 8
const ANVIL_LEVEL_UP_COIN_MULT := 12

var node_id: String = "local"
var instance_id: String = "default"
var default_treasury_id: String = "enchanters_guild_treasury"

var _seq: int = 0
var _prev_event_id: String = ""
var _items: Dictionary = {}
var _treasuries: Dictionary = {}
var _ledger: Array = []
var _applied_ids: Array = []
var _applied_id_set: Dictionary = {}


func _init(p_node_id: String = "local", p_instance_id: String = "default") -> void:
	node_id = p_node_id if not p_node_id.strip_edges().is_empty() else "local"
	instance_id = p_instance_id if not p_instance_id.strip_edges().is_empty() else "default"


func get_uniform_tax_rate(gov_type: String) -> float:
	var key = gov_type.strip_edges().to_lower()
	if GOV_TAX_RATES.has(key):
		return float(GOV_TAX_RATES[key])
	return 0.0


func get_enchant_catalog(slot_filter: String = "") -> Array:
	var sf = slot_filter.strip_edges().to_lower()
	var keys = CATALOG.keys()
	keys.sort()
	var out: Array = []
	for k in keys:
		var def: Dictionary = CATALOG[k]
		if sf.is_empty() or str(def.get("slot", "")) == sf:
			out.append(def.duplicate(true))
	return out


func get_enchant_def(enchant_id: String) -> Dictionary:
	var eid = enchant_id.strip_edges().to_lower()
	if not CATALOG.has(eid):
		return {}
	return CATALOG[eid].duplicate(true)


func are_enchants_compatible(enchant_a: String, enchant_b: String) -> bool:
	var a = enchant_a.strip_edges().to_lower()
	var b = enchant_b.strip_edges().to_lower()
	if a == b:
		return true
	if not CATALOG.has(a) or not CATALOG.has(b):
		return false
	var conf_a: Array = CATALOG[a].get("conflicts", [])
	var conf_b: Array = CATALOG[b].get("conflicts", [])
	return (not conf_a.has(b)) and (not conf_b.has(a))


func can_apply_enchant(slot: String, existing_enchants: Dictionary, enchant_id: String, level: int) -> Dictionary:
	var norm_slot = slot.strip_edges().to_lower()
	var eid = enchant_id.strip_edges().to_lower()
	if not CATALOG.has(eid):
		return {"ok": false, "error": "unknown_enchant"}
	var def: Dictionary = CATALOG[eid]
	if str(def.get("slot", "")) != norm_slot:
		return {"ok": false, "error": "incompatible_slot"}
	var max_lvl = int(def.get("max_level", 1))
	if level < 1 or level > max_lvl:
		return {"ok": false, "error": "level_out_of_bounds"}

	for existing_id in existing_enchants.keys():
		var ex = str(existing_id).strip_edges().to_lower()
		if ex != eid and not are_enchants_compatible(ex, eid):
			return {"ok": false, "error": "mutual_exclusion_conflict", "conflict_with": ex}
	return {"ok": true}


func calculate_table_cost(
	enchant_id: String,
	target_level: int,
	gov_type: String = "unclaimed",
	treasury_id: String = "",
	coin_fee_override: int = -1,
	tax_treasury_id: String = ""
) -> Dictionary:
	var eid = enchant_id.strip_edges().to_lower()
	if not CATALOG.has(eid):
		return {"ok": false, "error": "unknown_enchant"}
	var def: Dictionary = CATALOG[eid]
	var max_lvl = int(def.get("max_level", 1))
	if target_level < 1 or target_level > max_lvl:
		return {"ok": false, "error": "level_out_of_bounds"}

	var lvl_idx = target_level - 1
	var mana_cost = int(def["base_mana"]) + int(def["mana_per_level"]) * lvl_idx
	var renown_req = int(def["base_renown"]) + int(def["renown_per_level"]) * lvl_idx
	var base_coin = int(def["base_coin_fee"]) + int(def["coin_per_level"]) * lvl_idx
	if coin_fee_override >= 0:
		base_coin = coin_fee_override

	var reagents: Dictionary = {}
	var base_reagents: Dictionary = def.get("reagents", {})
	for rkey in base_reagents.keys():
		reagents[str(rkey)] = int(base_reagents[rkey]) * target_level

	var tax_rate = get_uniform_tax_rate(gov_type)
	var tax_amount = int(round(float(base_coin) * tax_rate))
	var total_coin = base_coin + tax_amount
	var dest_treasury = treasury_id.strip_edges()
	if dest_treasury.is_empty():
		dest_treasury = default_treasury_id
	var tax_dest = tax_treasury_id.strip_edges()
	if tax_dest.is_empty():
		tax_dest = dest_treasury

	# Hard no-burn invariant: if coins are owed, destination treasury must be non-empty.
	if total_coin > 0 and dest_treasury.is_empty():
		return {"ok": false, "error": "missing_treasury_no_burn"}

	return {
		"ok": true,
		"enchant_id": eid,
		"target_level": target_level,
		"reagents": reagents,
		"mana_cost": mana_cost,
		"renown_req": renown_req,
		"base_coin_fee": base_coin,
		"tax_rate": tax_rate,
		"tax_amount": tax_amount,
		"total_coin_fee": total_coin,
		"treasury_id": dest_treasury,
		"tax_treasury_id": tax_dest,
		"burned_coins": 0,
	}


func apply_table_enchant(
	item: Dictionary,
	enchant_id: String,
	target_level: int,
	payment: Dictionary,
	gov_type: String = "unclaimed",
	actor_npub: String = "",
	ts: int = 0
) -> Dictionary:
	var slot = str(item.get("slot", "")).strip_edges().to_lower()
	var existing: Dictionary = item.get("enchants", {}).duplicate(true)
	var check = can_apply_enchant(slot, existing, enchant_id, target_level)
	if not bool(check.get("ok", false)):
		return check

	var treasury_id = str(payment.get("treasury_id", "")).strip_edges()
	var tax_treasury_id = str(payment.get("tax_treasury_id", treasury_id)).strip_edges()
	var fee_override = int(payment.get("coin_fee_override", -1))
	var cost = calculate_table_cost(enchant_id, target_level, gov_type, treasury_id, fee_override, tax_treasury_id)
	if not bool(cost.get("ok", false)):
		return cost

	if int(payment.get("mana", 0)) < int(cost["mana_cost"]):
		return {"ok": false, "error": "insufficient_mana"}
	if int(payment.get("renown", 0)) < int(cost["renown_req"]):
		return {"ok": false, "error": "insufficient_renown"}

	var inv_reagents: Dictionary = payment.get("reagents", {})
	var req_reagents: Dictionary = cost["reagents"]
	for rk in req_reagents.keys():
		if int(inv_reagents.get(rk, 0)) < int(req_reagents[rk]):
			return {"ok": false, "error": "insufficient_reagents", "missing": str(rk)}

	var total_coin = int(cost["total_coin_fee"])
	if int(payment.get("coins", 0)) < total_coin:
		return {"ok": false, "error": "insufficient_coins"}

	# Route coins strictly to named treasuries (zero burned coins).
	_route_coins(
		str(payment.get("payer_account", actor_npub)),
		str(cost["treasury_id"]),
		int(cost["base_coin_fee"]),
		str(cost["tax_treasury_id"]),
		int(cost["tax_amount"]),
		"table_enchant:%s" % enchant_id,
		ts
	)

	var updated = item.duplicate(true)
	existing[enchant_id.strip_edges().to_lower()] = target_level
	updated["enchants"] = existing
	updated["updated_ts"] = ts
	var iid = str(updated.get("item_id", ""))
	if not iid.is_empty():
		_items[iid] = updated.duplicate(true)

	return {
		"ok": true,
		"item": updated,
		"cost": cost,
		"burned_coins": 0,
	}


func calculate_repair_cost(
	item: Dictionary,
	repair_amount: int,
	gov_type: String = "unclaimed",
	treasury_id: String = "",
	tax_treasury_id: String = ""
) -> Dictionary:
	var amt = int(max(0, repair_amount))
	var prior_work = int(max(0, int(item.get("prior_work", 0))))
	var ench_count = int(item.get("enchants", {}).size())
	var base_coin = amt * ANVIL_REPAIR_COIN_PER_POINT + prior_work * ANVIL_PRIOR_WORK_STEP + ench_count * 4
	var tax_rate = get_uniform_tax_rate(gov_type)
	var tax_amount = int(round(float(base_coin) * tax_rate))
	var total_coin = base_coin + tax_amount
	var dest = treasury_id.strip_edges()
	if dest.is_empty():
		dest = default_treasury_id
	var tax_dest = tax_treasury_id.strip_edges()
	if tax_dest.is_empty():
		tax_dest = dest
	if total_coin > 0 and dest.is_empty():
		return {"ok": false, "error": "missing_treasury_no_burn"}

	return {
		"ok": true,
		"repair_amount": amt,
		"prior_work": prior_work,
		"base_coin_fee": base_coin,
		"tax_rate": tax_rate,
		"tax_amount": tax_amount,
		"total_coin_fee": total_coin,
		"treasury_id": dest,
		"tax_treasury_id": tax_dest,
		"burned_coins": 0,
	}


func combine_anvil(
	left_item: Dictionary,
	right_item: Dictionary,
	gov_type: String = "unclaimed",
	treasury_id: String = "",
	actor_npub: String = "",
	ts: int = 0,
	tax_treasury_id: String = ""
) -> Dictionary:
	var left_slot = str(left_item.get("slot", "")).strip_edges().to_lower()
	var right_slot = str(right_item.get("slot", "")).strip_edges().to_lower()
	var is_tome = bool(right_item.get("is_tome", false))
	if not VALID_SLOTS.has(left_slot):
		return {"ok": false, "error": "invalid_left_slot"}
	if (not is_tome) and left_slot != right_slot:
		return {"ok": false, "error": "slot_mismatch"}

	var merged_enchants: Dictionary = left_item.get("enchants", {}).duplicate(true)
	var right_enchants: Dictionary = right_item.get("enchants", {})
	var rejected: Array = []
	var upgraded: Array = []
	var added: Array = []
	var work_fee = 0

	var rkeys = right_enchants.keys()
	rkeys.sort()
	for rk in rkeys:
		var eid = str(rk).strip_edges().to_lower()
		var r_lvl = int(right_enchants[rk])
		if not CATALOG.has(eid):
			rejected.append({"enchant_id": eid, "reason": "unknown_enchant"})
			continue
		var def: Dictionary = CATALOG[eid]
		if str(def.get("slot", "")) != left_slot:
			rejected.append({"enchant_id": eid, "reason": "incompatible_slot"})
			continue
		var max_lvl = int(def.get("max_level", 1))

		if merged_enchants.has(eid):
			var l_lvl = int(merged_enchants[eid])
			var new_lvl = max(l_lvl, r_lvl)
			if l_lvl == r_lvl and l_lvl < max_lvl:
				new_lvl = l_lvl + 1
				upgraded.append({"enchant_id": eid, "from": l_lvl, "to": new_lvl})
				work_fee += ANVIL_LEVEL_UP_COIN_MULT * new_lvl
			else:
				work_fee += 4 * new_lvl
			merged_enchants[eid] = min(max_lvl, new_lvl)
		else:
			var compat_ok = true
			var conflict_with = ""
			for lk in merged_enchants.keys():
				if not are_enchants_compatible(str(lk), eid):
					compat_ok = false
					conflict_with = str(lk)
					break
			if not compat_ok:
				rejected.append({"enchant_id": eid, "reason": "mutual_exclusion_conflict", "conflict_with": conflict_with})
			else:
				var clamped_lvl = int(clamp(r_lvl, 1, max_lvl))
				merged_enchants[eid] = clamped_lvl
				added.append({"enchant_id": eid, "level": clamped_lvl})
				work_fee += ANVIL_LEVEL_UP_COIN_MULT * clamped_lvl

	# Durability repair (12% synergy bonus when combining matching gear).
	var max_dur = int(max(1, int(left_item.get("max_durability", 100))))
	var left_dur = int(clamp(int(left_item.get("durability", max_dur)), 0, max_dur))
	var right_dur = 0 if is_tome else int(max(0, int(right_item.get("durability", 0))))
	var bonus_dur = 0 if is_tome else int(round(float(max_dur) * 0.12))
	var new_dur = int(min(max_dur, left_dur + right_dur + bonus_dur))
	var repaired_pts = int(max(0, new_dur - left_dur))

	var repair_info = calculate_repair_cost(left_item, repaired_pts, gov_type, treasury_id, tax_treasury_id)
	if not bool(repair_info.get("ok", false)):
		return repair_info

	var base_coin = work_fee + int(repair_info["base_coin_fee"])
	var tax_rate = get_uniform_tax_rate(gov_type)
	var tax_amount = int(round(float(base_coin) * tax_rate))
	var total_coin = base_coin + tax_amount
	var dest_treasury = str(repair_info["treasury_id"])
	var dest_tax = str(repair_info["tax_treasury_id"])

	if total_coin > 0 and dest_treasury.is_empty():
		return {"ok": false, "error": "missing_treasury_no_burn"}

	_route_coins(actor_npub, dest_treasury, base_coin, dest_tax, tax_amount, "anvil_combine", ts)

	var result_item = left_item.duplicate(true)
	result_item["enchants"] = merged_enchants
	result_item["durability"] = new_dur
	result_item["prior_work"] = int(max(int(left_item.get("prior_work", 0)), int(right_item.get("prior_work", 0)))) + 1
	result_item["updated_ts"] = ts
	var iid = str(result_item.get("item_id", ""))
	if not iid.is_empty():
		_items[iid] = result_item.duplicate(true)

	return {
		"ok": true,
		"item": result_item,
		"upgraded": upgraded,
		"added": added,
		"rejected": rejected,
		"repaired_points": repaired_pts,
		"base_coin_fee": base_coin,
		"tax_rate": tax_rate,
		"tax_amount": tax_amount,
		"total_coin_fee": total_coin,
		"treasury_id": dest_treasury,
		"tax_treasury_id": dest_tax,
		"burned_coins": 0,
	}


func get_ui_snapshot(item: Dictionary = {}, gov_type: String = "unclaimed") -> Dictionary:
	var slot = str(item.get("slot", "")).strip_edges().to_lower()
	var existing: Dictionary = item.get("enchants", {})
	var compatible: Array = []
	var incompatible: Array = []

	var keys = CATALOG.keys()
	keys.sort()
	for k in keys:
		var def: Dictionary = CATALOG[k]
		if slot.is_empty() or str(def.get("slot", "")) == slot:
			var check = can_apply_enchant(str(def.get("slot", "")), existing, str(k), 1)
			var entry = {
				"id": str(k),
				"name": str(def["name"]),
				"slot": str(def["slot"]),
				"max_level": int(def["max_level"]),
				"conflicts": def.get("conflicts", []).duplicate(),
			}
			if bool(check.get("ok", false)) or slot.is_empty():
				compatible.append(entry)
			else:
				entry["reason"] = str(check.get("error", ""))
				incompatible.append(entry)

	return {
		"domain": DOMAIN,
		"catalog_count": CATALOG.size(),
		"gov_type": gov_type,
		"uniform_tax_rate": get_uniform_tax_rate(gov_type),
		"invariants": {
			"no_burn_coins": true,
			"uniform_tax_by_gov": true,
			"no_bosses": true,
		},
		"compatible_options": compatible,
		"incompatible_options": incompatible,
		"focus_order": ["slot_filter", "enchant_list", "level_picker", "treasury_display", "confirm_action", "anvil_tab"],
		"controls": {
			"kbm": {
				"confirm": "Enter",
				"cancel": "Escape",
				"cycle_tab": "Tab",
				"prev_item": "Up",
				"next_item": "Down",
				"adjust_level": "Left / Right",
			},
			"controller": {
				"confirm": "A / Cross",
				"cancel": "B / Circle",
				"cycle_tab": "LB / RB",
				"prev_item": "D-Pad Up",
				"next_item": "D-Pad Down",
				"adjust_level": "D-Pad Left / Right",
			},
		},
		"ledger_count": _ledger.size(),
	}


func export_enchant_event(event_type: String, data: Dictionary, actor_npub: String = "", idempotency_key: String = "", ts: int = 0) -> Dictionary:
	_seq += 1
	var idem = idempotency_key.strip_edges()
	if idem.is_empty():
		idem = "%s:%s:%d:%d" % [node_id, event_type, _seq, ts]
	var ev_id = "ev_%s_%d_%d" % [node_id, _seq, ts]
	var payload = {
		"seq": _seq,
		"instance": instance_id,
		"ts": ts,
		"type": event_type,
		"prev": _prev_event_id,
		"data": data.duplicate(true),
	}
	var tags = [
		["d", "argutara-" + DOMAIN],
		["t", FED_TOPIC],
		["node", node_id],
		["idempotency-key", idem],
		["actor-npub", actor_npub],
	]
	_prev_event_id = ev_id
	return {
		"id": ev_id,
		"kind": FED_KIND,
		"created_at": ts,
		"tags": tags,
		"content": JSON.stringify(payload),
		"node_id": node_id,
		"idempotency_key": idem,
		"actor_npub": actor_npub,
	}


func import_enchant_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}

	var ev_id = str(event.get("id", "")).strip_edges()
	var tags: Array = event.get("tags", [])
	var has_domain = false
	var has_fed = false
	var ev_node = str(event.get("node_id", "")).strip_edges()
	var idem = str(event.get("idempotency_key", "")).strip_edges()

	for t in tags:
		if typeof(t) == TYPE_ARRAY and t.size() >= 2:
			var k = str(t[0])
			var v = str(t[1])
			if k == "d" and v == "argutara-" + DOMAIN:
				has_domain = true
			elif k == "t" and v == FED_TOPIC:
				has_fed = true
			elif k == "node" and ev_node.is_empty():
				ev_node = v
			elif k == "idempotency-key" and idem.is_empty():
				idem = v

	if not has_domain or not has_fed:
		return {"ok": false, "error": "missing_required_tags"}

	var dedup_key = idem if not idem.is_empty() else ev_id
	if not dedup_key.is_empty() and _applied_id_set.has(dedup_key):
		return {"ok": true, "applied": false, "reason": "duplicate_idempotency_key"}

	var raw_content = event.get("content", "")
	var payload: Dictionary = {}
	if typeof(raw_content) == TYPE_STRING:
		var parsed = JSON.parse_string(raw_content)
		if typeof(parsed) != TYPE_DICTIONARY:
			return {"ok": false, "error": "invalid_content_json"}
		payload = parsed
	elif typeof(raw_content) == TYPE_DICTIONARY:
		payload = raw_content
	else:
		return {"ok": false, "error": "invalid_content_type"}

	var ev_seq = int(payload.get("seq", 0))
	var ev_ts = int(payload.get("ts", event.get("created_at", 0)))
	var ev_type = str(payload.get("type", "")).strip_edges()
	var data: Dictionary = payload.get("data", {}) if typeof(payload.get("data", {})) == TYPE_DICTIONARY else {}

	var applied = false
	match ev_type:
		"item_enchant_sync":
			var iid = str(data.get("item_id", "")).strip_edges()
			if iid.is_empty():
				return {"ok": false, "error": "missing_item_id"}
			var should_apply = true
			if _items.has(iid):
				var cur: Dictionary = _items[iid]
				should_apply = _is_newer_lww(ev_seq, ev_ts, ev_node, ev_id, int(cur.get("updated_seq", 0)), int(cur.get("updated_ts", 0)), str(cur.get("updated_node", "")), str(cur.get("updated_id", "")))
			if should_apply:
				var synced = data.duplicate(true)
				synced["updated_seq"] = ev_seq
				synced["updated_ts"] = ev_ts
				synced["updated_node"] = ev_node
				synced["updated_id"] = ev_id
				_items[iid] = synced
				applied = true
		"treasury_credit_sync":
			var tid = str(data.get("treasury_id", "")).strip_edges()
			var amt = int(data.get("amount", 0))
			if tid.is_empty() or amt < 0:
				return {"ok": false, "error": "invalid_treasury_credit_no_burn"}
			_treasuries[tid] = int(_treasuries.get(tid, 0)) + amt
			applied = true
		_:
			return {"ok": false, "error": "unknown_event_type"}

	if not dedup_key.is_empty():
		_record_applied_id(dedup_key)
	return {"ok": true, "applied": applied, "event_type": ev_type}


func _route_coins(
	payer: String,
	treasury_id: String,
	base_coin: int,
	tax_treasury_id: String,
	tax_amount: int,
	reason: String,
	ts: int
) -> void:
	if base_coin > 0 and not treasury_id.is_empty():
		_treasuries[treasury_id] = int(_treasuries.get(treasury_id, 0)) + base_coin
	if tax_amount > 0 and not tax_treasury_id.is_empty():
		_treasuries[tax_treasury_id] = int(_treasuries.get(tax_treasury_id, 0)) + tax_amount
	_ledger.append({
		"from": payer,
		"to_treasury": treasury_id,
		"amount": base_coin,
		"tax_treasury": tax_treasury_id,
		"tax_amount": tax_amount,
		"burned_coins": 0,
		"reason": reason,
		"ts": ts,
	})
	while _ledger.size() > MAX_LEDGER_ENTRIES:
		_ledger.pop_front()


func _is_newer_lww(seq_a: int, ts_a: int, node_a: String, id_a: String, seq_b: int, ts_b: int, node_b: String, id_b: String) -> bool:
	if seq_a != seq_b:
		return seq_a > seq_b
	if ts_a != ts_b:
		return ts_a > ts_b
	if node_a != node_b:
		return node_a > node_b
	return id_a > id_b


func _record_applied_id(key: String) -> void:
	if _applied_id_set.has(key):
		return
	_applied_ids.append(key)
	_applied_id_set[key] = true
	while _applied_ids.size() > MAX_APPLIED_IDS:
		var old_key = str(_applied_ids.pop_front())
		_applied_id_set.erase(old_key)


func to_dict() -> Dictionary:
	return {
		"domain": DOMAIN,
		"node_id": node_id,
		"instance_id": instance_id,
		"default_treasury_id": default_treasury_id,
		"seq": _seq,
		"prev_event_id": _prev_event_id,
		"items": _items.duplicate(true),
		"treasuries": _treasuries.duplicate(true),
		"ledger": _ledger.duplicate(true),
		"applied_ids": _applied_ids.duplicate(),
	}


func from_dict(data: Dictionary) -> void:
	node_id = str(data.get("node_id", "local"))
	instance_id = str(data.get("instance_id", "default"))
	default_treasury_id = str(data.get("default_treasury_id", "enchanters_guild_treasury"))
	_seq = int(data.get("seq", 0))
	_prev_event_id = str(data.get("prev_event_id", ""))
	_items = data.get("items", {}).duplicate(true)
	_treasuries = data.get("treasuries", {}).duplicate(true)
	_ledger = data.get("ledger", []).duplicate(true)
	_applied_ids = []
	_applied_id_set = {}
	var saved_ids: Array = data.get("applied_ids", [])
	for sid in saved_ids:
		_record_applied_id(str(sid))


static func selftest() -> Array:
	var results: Array = []
	var _script = load("res://scripts/enchanting.gd")
	var enc = _script.new("node_alpha", "test_inst")

	# 1. Catalog has 16 original enchants across all 4 slots.
	var cat = enc.get_enchant_catalog()
	results.append({
		"name": "catalog_size_and_slots",
		"pass": cat.size() == 16 and enc.get_enchant_catalog("weapon").size() == 5 and enc.get_enchant_catalog("relic").size() == 3,
	})

	# 2. Mutual exclusion conflicts enforced.
	var conflict_ok = (not enc.are_enchants_compatible("cinder_edge", "rime_bite")) and enc.are_enchants_compatible("cinder_edge", "oath_breaker")
	results.append({
		"name": "mutual_exclusion_rules",
		"pass": conflict_ok,
	})

	# 3. Table cost routes coins to named treasury with zero burned coins.
	# "guild" is non-canonical => 0% tax (unknown rule); treasury recipient still required/checked.
	var cost = enc.calculate_table_cost("cinder_edge", 2, "guild", "guild_forge_treasury")
	var cost_taxed = enc.calculate_table_cost("cinder_edge", 2, "republic", "guild_forge_treasury")
	results.append({
		"name": "table_cost_zero_burn",
		"pass": bool(cost.get("ok", false)) and int(cost.get("burned_coins", -1)) == 0 and int(cost.get("tax_amount", -1)) == 0 and bool(cost_taxed.get("ok", false)) and int(cost_taxed.get("tax_amount", 0)) > 0 and int(cost_taxed.get("burned_coins", -1)) == 0,
	})

	# 4. Anvil combine upgrades matching level, adds compatible, rejects incompatible.
	var left = {"item_id": "blade_1", "slot": "weapon", "durability": 60, "max_durability": 100, "prior_work": 0, "enchants": {"cinder_edge": 1, "oath_breaker": 2}}
	var right = {"item_id": "blade_2", "slot": "weapon", "durability": 30, "max_durability": 100, "prior_work": 0, "enchants": {"cinder_edge": 1, "rime_bite": 1}}
	var comb = enc.combine_anvil(left, right, "republic", "city_anvil_treasury", "npub1smith", 2000)
	var out_ench = comb.get("item", {}).get("enchants", {})
	results.append({
		"name": "anvil_combine_and_conflict_reject",
		"pass": bool(comb.get("ok", false)) and int(out_ench.get("cinder_edge", 0)) == 2 and comb.get("rejected", []).size() == 1 and int(comb.get("burned_coins", -1)) == 0,
	})

	# 5. Federation export/import + idempotency dedup.
	var ev = enc.export_enchant_event("item_enchant_sync", comb.get("item", {}), "npub1smith", "enc_idem_001", 2010)
	var peer = _script.new("node_beta", "test_inst")
	var i1 = peer.import_enchant_event(ev)
	var i2 = peer.import_enchant_event(ev)
	results.append({
		"name": "federation_sync_and_dedup",
		"pass": int(ev.get("kind", 0)) == 30078 and bool(i1.get("applied", false)) and (not bool(i2.get("applied", true))),
	})

	# 6. UI snapshot parity + round-trip dict.
	var snap = enc.get_ui_snapshot(comb.get("item", {}), "republic")
	var saved = enc.to_dict()
	var restored = _script.new("node_restore", "test_inst")
	restored.from_dict(saved)
	results.append({
		"name": "ui_parity_and_round_trip",
		"pass": snap.get("controls", {}).has("kbm") and snap.get("controls", {}).has("controller") and restored.to_dict().get("treasuries", {}).size() >= 1,
	})

	var failures: Array = []
	for r in results:
		if not bool(r.get("pass", r.get("ok", false))):
			failures.append("enchanting: " + str(r.get("name", "?")))
	return failures
