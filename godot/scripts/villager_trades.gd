class_name VillagerTrades
extends RefCounted

## Profession economies, gossip-driven dynamic pricing, scheduled restocks,
## and atomic no-burn trade execution for Argutara.
## Pure data/logic module: zero filesystem or save-path I/O, no scene tree access.
## Design rulings:
## - No burned money: every coin transfers cleanly to seller/buyer or named treasury.
## - Uniform government tax rates: fascist 10%, most 5%, oligarchy 1%,
##   anarchist/warband/wilderness 0%. Named treasury_id required when tax_rate > 0.
## - Director auto-run defaults to false.
## - Clean-room MIT-compatible original dark fantasy content.

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_TAG_D := "argutara-villager-trades"
const FED_TAG_T := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192
const DIRECTOR_AUTO_RUN := false

const PROFESSIONS := [
	"farmer",
	"smith",
	"mason",
	"weaver",
	"apothecary",
	"scribe",
	"cartographer",
	"chandler",
]

const GOVERNMENT_TAX_RATES := {
	"fascist": 0.10,
	"monarchy": 0.05,
	"republic": 0.05,
	"theocracy": 0.05,
	"junta": 0.05,
	"technocracy": 0.05,
	"collective": 0.05,
	"feudal": 0.05,
	"oligarchy": 0.01,
	"anarchist": 0.00,
	"warband": 0.00,
	"wilderness": 0.00,
}

# Unknown/non-canonical government = 0% (plugin scope, v0.23.33).
const DEFAULT_GOVERNED_TAX_RATE := 0.0

const PRICE_MULT_MIN := 0.50
const PRICE_MULT_MAX := 2.25
const REPUTATION_MIN := -100
const REPUTATION_MAX := 100
const GOSSIP_IMPACT_MIN := -0.35
const GOSSIP_IMPACT_MAX := 0.45
const DEMAND_PRESSURE_MIN := -0.25
const DEMAND_PRESSURE_MAX := 0.40

const PROFESSION_CATALOG := {
	"farmer": [
		{"item_id": "blackwheat_loaf", "display_name": "Blackwheat Loaf", "base_price": 6, "side": "sell", "base_stock": 14, "max_stock": 24, "restock_days": 1},
		{"item_id": "saltroot_bundle", "display_name": "Saltroot Bundle", "base_price": 4, "side": "sell", "base_stock": 18, "max_stock": 30, "restock_days": 1},
		{"item_id": "hearth_turnip", "display_name": "Hearth Turnip", "base_price": 3, "side": "buy", "base_stock": 12, "max_stock": 24, "restock_days": 2},
		{"item_id": "tall_oat_sack", "display_name": "Tall Oat Sack", "base_price": 11, "side": "sell", "base_stock": 6, "max_stock": 12, "restock_days": 2},
	],
	"smith": [
		{"item_id": "barrow_iron_ingot", "display_name": "Barrow Iron Ingot", "base_price": 14, "side": "sell", "base_stock": 10, "max_stock": 18, "restock_days": 2},
		{"item_id": "riveted_pickaxe", "display_name": "Riveted Pickaxe", "base_price": 32, "side": "sell", "base_stock": 4, "max_stock": 8, "restock_days": 3},
		{"item_id": "cinder_tongs", "display_name": "Cinder Tongs", "base_price": 18, "side": "sell", "base_stock": 5, "max_stock": 10, "restock_days": 2},
		{"item_id": "gloomsteel_nails", "display_name": "Gloomsteel Nails", "base_price": 8, "side": "buy", "base_stock": 14, "max_stock": 26, "restock_days": 2},
	],
	"mason": [
		{"item_id": "slate_ashlar", "display_name": "Slate Ashlar", "base_price": 9, "side": "sell", "base_stock": 16, "max_stock": 28, "restock_days": 2},
		{"item_id": "lime_mortar_cask", "display_name": "Lime Mortar Cask", "base_price": 15, "side": "sell", "base_stock": 8, "max_stock": 16, "restock_days": 2},
		{"item_id": "quarry_chisel", "display_name": "Quarry Chisel", "base_price": 22, "side": "sell", "base_stock": 4, "max_stock": 8, "restock_days": 3},
		{"item_id": "basalt_flagstone", "display_name": "Basalt Flagstone", "base_price": 12, "side": "buy", "base_stock": 10, "max_stock": 20, "restock_days": 2},
	],
	"weaver": [
		{"item_id": "boglinen_bolt", "display_name": "Boglinen Bolt", "base_price": 12, "side": "sell", "base_stock": 10, "max_stock": 18, "restock_days": 2},
		{"item_id": "ashwool_cloak", "display_name": "Ashwool Cloak", "base_price": 28, "side": "sell", "base_stock": 4, "max_stock": 8, "restock_days": 3},
		{"item_id": "dyed_hemp_cord", "display_name": "Dyed Hemp Cord", "base_price": 7, "side": "sell", "base_stock": 14, "max_stock": 24, "restock_days": 1},
		{"item_id": "funeral_shroud", "display_name": "Funeral Shroud", "base_price": 19, "side": "buy", "base_stock": 5, "max_stock": 10, "restock_days": 3},
	],
	"apothecary": [
		{"item_id": "cinder_vial", "display_name": "Cinder Vial", "base_price": 16, "side": "sell", "base_stock": 8, "max_stock": 14, "restock_days": 2},
		{"item_id": "marsh_poultice", "display_name": "Marsh Poultice", "base_price": 11, "side": "sell", "base_stock": 10, "max_stock": 18, "restock_days": 1},
		{"item_id": "blight_ward_tincture", "display_name": "Blight Ward Tincture", "base_price": 30, "side": "sell", "base_stock": 4, "max_stock": 8, "restock_days": 3},
		{"item_id": "nightmoss_salve", "display_name": "Nightmoss Salve", "base_price": 14, "side": "buy", "base_stock": 6, "max_stock": 14, "restock_days": 2},
	],
	"scribe": [
		{"item_id": "vellum_scrap", "display_name": "Vellum Scrap", "base_price": 8, "side": "sell", "base_stock": 12, "max_stock": 22, "restock_days": 2},
		{"item_id": "iron_gall_ink", "display_name": "Iron Gall Ink", "base_price": 14, "side": "sell", "base_stock": 8, "max_stock": 16, "restock_days": 2},
		{"item_id": "wax_seal_disc", "display_name": "Wax Seal Disc", "base_price": 6, "side": "sell", "base_stock": 16, "max_stock": 28, "restock_days": 1},
		{"item_id": "ledger_folio", "display_name": "Ledger Folio", "base_price": 24, "side": "buy", "base_stock": 4, "max_stock": 10, "restock_days": 3},
	],
	"cartographer": [
		{"item_id": "survey_compass", "display_name": "Survey Compass", "base_price": 38, "side": "sell", "base_stock": 3, "max_stock": 6, "restock_days": 4},
		{"item_id": "charcoal_map_roll", "display_name": "Charcoal Map Roll", "base_price": 15, "side": "sell", "base_stock": 8, "max_stock": 14, "restock_days": 2},
		{"item_id": "brass_caliper", "display_name": "Brass Caliper", "base_price": 26, "side": "sell", "base_stock": 4, "max_stock": 8, "restock_days": 3},
		{"item_id": "waypoint_marker", "display_name": "Waypoint Marker", "base_price": 9, "side": "buy", "base_stock": 12, "max_stock": 22, "restock_days": 2},
	],
	"chandler": [
		{"item_id": "tallow_taper", "display_name": "Tallow Taper", "base_price": 4, "side": "sell", "base_stock": 20, "max_stock": 36, "restock_days": 1},
		{"item_id": "resin_torch", "display_name": "Resin Torch", "base_price": 7, "side": "sell", "base_stock": 14, "max_stock": 24, "restock_days": 1},
		{"item_id": "beeswax_pillar", "display_name": "Beeswax Pillar", "base_price": 16, "side": "sell", "base_stock": 6, "max_stock": 12, "restock_days": 2},
		{"item_id": "lantern_oil_flask", "display_name": "Lantern Oil Flask", "base_price": 12, "side": "buy", "base_stock": 10, "max_stock": 18, "restock_days": 2},
	],
}

var _seq: int = 0
var _merchants: Dictionary = {}
var _gossip: Dictionary = {}
var _trade_ledger: Array = []
var _applied_ids: Dictionary = {}
var _applied_order: Array = []
var _event_meta: Dictionary = {}


func _init() -> void:
	_seq = 0
	_merchants = {}
	_gossip = {}
	_trade_ledger = []
	_applied_ids = {}
	_applied_order = []
	_event_meta = {}


func get_tax_rate(gov_type: String) -> float:
	var key: String = gov_type.strip_edges().to_lower()
	if GOVERNMENT_TAX_RATES.has(key):
		return float(GOVERNMENT_TAX_RATES[key])
	return DEFAULT_GOVERNED_TAX_RATE


func _gossip_key(settlement_id: String, profession: String, item_id: String) -> String:
	return "%s|%s|%s" % [settlement_id, profession, item_id]


func register_merchant(
	merchant_id: String,
	profession: String,
	settlement_id: String,
	gov_type: String,
	treasury_id: String,
	world_day: int = 0,
	merchant_funds: int = 250
) -> Dictionary:
	var safe_id: String = merchant_id.strip_edges()
	var safe_prof: String = profession.strip_edges().to_lower()
	if safe_id == "":
		return {"ok": false, "error": "empty_merchant_id"}
	if not PROFESSION_CATALOG.has(safe_prof):
		return {"ok": false, "error": "invalid_profession"}
	var tax_rate: float = get_tax_rate(gov_type)
	var safe_treasury: String = treasury_id.strip_edges()
	if tax_rate > 0.0 and safe_treasury == "":
		return {"ok": false, "error": "missing_treasury_recipient"}

	var offers: Array = []
	var catalog: Array = PROFESSION_CATALOG[safe_prof]
	for i in range(catalog.size()):
		var entry: Dictionary = catalog[i]
		offers.append({
			"offer_id": "%s_%d_%s" % [safe_id, i, String(entry["item_id"])],
			"item_id": String(entry["item_id"]),
			"display_name": String(entry["display_name"]),
			"base_price": int(entry["base_price"]),
			"side": String(entry["side"]),
			"base_stock": int(entry["base_stock"]),
			"max_stock": int(entry["max_stock"]),
			"stock": int(entry["base_stock"]),
			"restock_days": int(entry["restock_days"]),
			"last_restock_day": world_day,
			"demand_pressure": 0.0,
		})

	var merchant: Dictionary = {
		"merchant_id": safe_id,
		"profession": safe_prof,
		"settlement_id": settlement_id.strip_edges(),
		"gov_type": gov_type.strip_edges().to_lower(),
		"tax_rate": tax_rate,
		"treasury_id": safe_treasury,
		"funds": maxi(0, merchant_funds),
		"last_world_day": world_day,
		"offers": offers,
	}
	_merchants[safe_id] = merchant
	return {"ok": true, "merchant_id": safe_id, "tax_rate": tax_rate, "offer_count": offers.size()}


func record_gossip(
	settlement_id: String,
	profession: String,
	item_id: String,
	delta: float,
	source_id: String = "",
	world_day: int = 0
) -> Dictionary:
	var key: String = _gossip_key(settlement_id.strip_edges(), profession.strip_edges().to_lower(), item_id.strip_edges())
	var current: float = float(_gossip.get(key, {}).get("impact", 0.0))
	var updated: float = clampf(current + delta, GOSSIP_IMPACT_MIN, GOSSIP_IMPACT_MAX)
	_gossip[key] = {
		"impact": updated,
		"source_id": source_id,
		"world_day": world_day,
	}
	return {"ok": true, "key": key, "impact": updated}


func _find_offer_index(merchant: Dictionary, offer_id: String) -> int:
	var offers: Array = merchant.get("offers", [])
	for i in range(offers.size()):
		if String(offers[i].get("offer_id", "")) == offer_id:
			return i
	return -1


func get_price_quote(merchant_id: String, offer_id: String, player_reputation: int = 0) -> Dictionary:
	if not _merchants.has(merchant_id):
		return {"ok": false, "error": "unknown_merchant"}
	var merchant: Dictionary = _merchants[merchant_id]
	var idx: int = _find_offer_index(merchant, offer_id)
	if idx < 0:
		return {"ok": false, "error": "unknown_offer"}
	var offer: Dictionary = merchant["offers"][idx]
	var base_price: int = int(offer["base_price"])
	var max_stock: int = maxi(1, int(offer["max_stock"]))
	var stock: int = int(offer["stock"])
	var scarcity_ratio: float = clampf(1.0 - (float(stock) / float(max_stock)), 0.0, 1.0)
	var supply_delta: float = (scarcity_ratio - 0.35) * 0.30
	var demand_delta: float = clampf(float(offer.get("demand_pressure", 0.0)), DEMAND_PRESSURE_MIN, DEMAND_PRESSURE_MAX)
	var gk: String = _gossip_key(String(merchant["settlement_id"]), String(merchant["profession"]), String(offer["item_id"]))
	var gossip_delta: float = clampf(float(_gossip.get(gk, {}).get("impact", 0.0)), GOSSIP_IMPACT_MIN, GOSSIP_IMPACT_MAX)

	var clamped_rep: int = clampi(player_reputation, REPUTATION_MIN, REPUTATION_MAX)
	var side: String = String(offer["side"])
	var rep_delta: float = 0.0
	if side == "sell":
		rep_delta = -0.15 * (float(clamped_rep) / 100.0)
	else:
		rep_delta = 0.15 * (float(clamped_rep) / 100.0)

	var mult: float = clampf(1.0 + supply_delta + demand_delta + gossip_delta + rep_delta, PRICE_MULT_MIN, PRICE_MULT_MAX)
	var unit_price: int = maxi(1, int(round(float(base_price) * mult)))
	return {
		"ok": true,
		"merchant_id": merchant_id,
		"offer_id": offer_id,
		"item_id": String(offer["item_id"]),
		"side": side,
		"base_price": base_price,
		"unit_price": unit_price,
		"multiplier": mult,
		"supply_delta": supply_delta,
		"demand_delta": demand_delta,
		"gossip_delta": gossip_delta,
		"reputation_delta": rep_delta,
		"tax_rate": float(merchant["tax_rate"]),
		"treasury_id": String(merchant["treasury_id"]),
		"stock": stock,
	}


func restock_merchant(merchant_id: String, world_day: int) -> Dictionary:
	if not _merchants.has(merchant_id):
		return {"ok": false, "error": "unknown_merchant"}
	var merchant: Dictionary = _merchants[merchant_id]
	var restocked_count: int = 0
	var offers: Array = merchant["offers"]
	for i in range(offers.size()):
		var offer: Dictionary = offers[i]
		var last_day: int = int(offer["last_restock_day"])
		var interval: int = maxi(1, int(offer["restock_days"]))
		if world_day >= last_day + interval:
			offer["stock"] = int(offer["base_stock"])
			offer["last_restock_day"] = world_day
			offer["demand_pressure"] = float(offer["demand_pressure"]) * 0.5
			var gk: String = _gossip_key(String(merchant["settlement_id"]), String(merchant["profession"]), String(offer["item_id"]))
			if _gossip.has(gk):
				var entry: Dictionary = _gossip[gk]
				entry["impact"] = float(entry["impact"]) * 0.75
				entry["world_day"] = world_day
				_gossip[gk] = entry
			offers[i] = offer
			restocked_count += 1
	merchant["last_world_day"] = maxi(int(merchant["last_world_day"]), world_day)
	merchant["offers"] = offers
	_merchants[merchant_id] = merchant
	return {"ok": true, "merchant_id": merchant_id, "world_day": world_day, "restocked_count": restocked_count}


func restock_all(world_day: int) -> Dictionary:
	var total_restocked: int = 0
	for mid in _merchants.keys():
		var res: Dictionary = restock_merchant(String(mid), world_day)
		if bool(res.get("ok", false)):
			total_restocked += int(res.get("restocked_count", 0))
	return {"ok": true, "world_day": world_day, "total_restocked": total_restocked}


func execute_trade(
	merchant_id: String,
	offer_id: String,
	quantity: int,
	player_reputation: int,
	player_funds: int,
	world_day: int,
	actor_id: String,
	treasury_balance: int = 0
) -> Dictionary:
	if quantity <= 0:
		return {"ok": false, "error": "invalid_quantity"}
	if not _merchants.has(merchant_id):
		return {"ok": false, "error": "unknown_merchant"}
	var merchant: Dictionary = _merchants[merchant_id]
	var tax_rate: float = float(merchant["tax_rate"])
	var treasury_id: String = String(merchant["treasury_id"])
	if tax_rate > 0.0 and treasury_id == "":
		return {"ok": false, "error": "missing_treasury_recipient"}

	var idx: int = _find_offer_index(merchant, offer_id)
	if idx < 0:
		return {"ok": false, "error": "unknown_offer"}
	var offer: Dictionary = merchant["offers"][idx]
	var side: String = String(offer["side"])
	var stock: int = int(offer["stock"])
	if side == "sell" and stock < quantity:
		return {"ok": false, "error": "insufficient_stock", "available": stock}
	if side == "buy" and (stock + quantity) > int(offer["max_stock"]):
		return {"ok": false, "error": "merchant_stock_full", "capacity_left": int(offer["max_stock"]) - stock}

	var quote: Dictionary = get_price_quote(merchant_id, offer_id, player_reputation)
	var unit_price: int = int(quote["unit_price"])
	var subtotal: int = unit_price * quantity
	var tax_amount: int = int(floor(float(subtotal) * tax_rate + 0.5))
	var net_amount: int = subtotal - tax_amount

	var merchant_funds: int = int(merchant["funds"])
	var new_player_funds: int = player_funds
	var new_merchant_funds: int = merchant_funds
	var new_treasury_balance: int = treasury_balance
	var conservation_delta: int = 0

	if side == "sell":
		if player_funds < subtotal:
			return {"ok": false, "error": "insufficient_player_funds", "required": subtotal}
		new_player_funds = player_funds - subtotal
		new_merchant_funds = merchant_funds + net_amount
		new_treasury_balance = treasury_balance + tax_amount
		offer["stock"] = stock - quantity
		offer["demand_pressure"] = clampf(float(offer["demand_pressure"]) + 0.04 * float(quantity), DEMAND_PRESSURE_MIN, DEMAND_PRESSURE_MAX)
		conservation_delta = (new_player_funds + new_merchant_funds + new_treasury_balance) - (player_funds + merchant_funds + treasury_balance)
	else:
		if merchant_funds < subtotal:
			return {"ok": false, "error": "insufficient_merchant_funds", "required": subtotal}
		new_merchant_funds = merchant_funds - subtotal
		new_player_funds = player_funds + net_amount
		new_treasury_balance = treasury_balance + tax_amount
		offer["stock"] = stock + quantity
		offer["demand_pressure"] = clampf(float(offer["demand_pressure"]) - 0.03 * float(quantity), DEMAND_PRESSURE_MIN, DEMAND_PRESSURE_MAX)
		conservation_delta = (new_player_funds + new_merchant_funds + new_treasury_balance) - (player_funds + merchant_funds + treasury_balance)

	if conservation_delta != 0:
		return {"ok": false, "error": "conservation_invariant_failed"}

	merchant["funds"] = new_merchant_funds
	merchant["offers"][idx] = offer
	_merchants[merchant_id] = merchant

	_seq += 1
	var receipt: Dictionary = {
		"ok": true,
		"trade_id": "trd_%s_%d" % [merchant_id, _seq],
		"seq": _seq,
		"merchant_id": merchant_id,
		"profession": String(merchant["profession"]),
		"settlement_id": String(merchant["settlement_id"]),
		"gov_type": String(merchant["gov_type"]),
		"offer_id": offer_id,
		"item_id": String(offer["item_id"]),
		"side": side,
		"quantity": quantity,
		"unit_price": unit_price,
		"subtotal": subtotal,
		"tax_rate": tax_rate,
		"tax_amount": tax_amount,
		"net_amount": net_amount,
		"treasury_id": treasury_id,
		"actor_id": actor_id,
		"world_day": world_day,
		"player_funds_after": new_player_funds,
		"merchant_funds_after": new_merchant_funds,
		"treasury_balance_after": new_treasury_balance,
		"conservation_delta": conservation_delta,
	}
	_trade_ledger.append(receipt.duplicate(true))
	return receipt


func build_ui_snapshot(
	merchant_id: String,
	player_reputation: int = 0,
	selected_index: int = 0,
	input_mode: String = "kbm"
) -> Dictionary:
	if not _merchants.has(merchant_id):
		return {"ok": false, "error": "unknown_merchant"}
	var merchant: Dictionary = _merchants[merchant_id]
	var rows: Array = []
	var offers: Array = merchant["offers"]
	var safe_sel: int = clampi(selected_index, 0, maxi(0, offers.size() - 1))
	for i in range(offers.size()):
		var offer: Dictionary = offers[i]
		var q: Dictionary = get_price_quote(merchant_id, String(offer["offer_id"]), player_reputation)
		rows.append({
			"offer_id": String(offer["offer_id"]),
			"item_id": String(offer["item_id"]),
			"display_name": String(offer["display_name"]),
			"side": String(offer["side"]),
			"stock": int(offer["stock"]),
			"max_stock": int(offer["max_stock"]),
			"unit_price": int(q["unit_price"]),
			"multiplier": float(q["multiplier"]),
			"selected": (i == safe_sel),
		})

	return {
		"ok": true,
		"merchant_id": merchant_id,
		"profession": String(merchant["profession"]),
		"settlement_id": String(merchant["settlement_id"]),
		"gov_type": String(merchant["gov_type"]),
		"tax_rate": float(merchant["tax_rate"]),
		"treasury_id": String(merchant["treasury_id"]),
		"merchant_funds": int(merchant["funds"]),
		"input_mode": input_mode if input_mode == "controller" else "kbm",
		"selected_index": safe_sel,
		"offers": rows,
		"actions": [
			{"id": "confirm", "label": "Trade", "kbm": "Enter", "controller": "A"},
			{"id": "cancel", "label": "Close", "kbm": "Esc", "controller": "B"},
			{"id": "qty_inc", "label": "+Qty", "kbm": "D / Right", "controller": "D-Pad Right"},
			{"id": "qty_dec", "label": "-Qty", "kbm": "- / Left", "controller": "D-Pad Left"},
			{"id": "tab_prev", "label": "Prev Offer", "kbm": "W / Up", "controller": "D-Pad Up"},
			{"id": "tab_next", "label": "Next Offer", "kbm": "S / Down", "controller": "D-Pad Down"},
			{"id": "inspect_gossip", "label": "Market Rumors", "kbm": "G", "controller": "Y"},
		],
	}


func _is_newer_lww(incoming: Dictionary, existing: Dictionary) -> bool:
	var in_seq: int = int(incoming.get("seq", 0))
	var ex_seq: int = int(existing.get("seq", 0))
	if in_seq != ex_seq:
		return in_seq > ex_seq
	var in_ts: int = int(incoming.get("ts", 0))
	var ex_ts: int = int(existing.get("ts", 0))
	if in_ts != ex_ts:
		return in_ts > ex_ts
	var in_node: String = String(incoming.get("node_id", ""))
	var ex_node: String = String(existing.get("node_id", ""))
	if in_node != ex_node:
		return in_node > ex_node
	return String(incoming.get("id", "")) > String(existing.get("id", ""))


func _record_applied_id(event_id: String) -> void:
	if _applied_ids.has(event_id):
		return
	_applied_ids[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = String(_applied_order.pop_front())
		_applied_ids.erase(oldest)


func _extract_tag(tags: Array, key: String) -> String:
	for tag in tags:
		if tag is Array and tag.size() >= 2 and String(tag[0]) == key:
			return String(tag[1])
	return ""


func export_trade_event(
	receipt: Dictionary,
	actor_npub: String,
	node_id: String = DEFAULT_NODE_ID,
	idempotency_key: String = "",
	prev_id: String = "",
	ts_unix: int = 0
) -> Dictionary:
	var seq_val: int = int(receipt.get("seq", 0))
	if seq_val <= 0:
		_seq += 1
		seq_val = _seq
	var tid: String = String(receipt.get("trade_id", "trd_unknown_%d" % seq_val))
	var use_ts: int = ts_unix if ts_unix > 0 else int(Time.get_unix_time_from_system())
	var idem: String = idempotency_key if idempotency_key != "" else "%s:%d:%s" % [tid, seq_val, node_id]
	var envelope: Dictionary = {
		"seq": seq_val,
		"instance": String(receipt.get("merchant_id", tid)),
		"ts": use_ts,
		"type": "villager_trade",
		"prev": prev_id,
		"data": receipt.duplicate(true),
	}
	return {
		"id": idem,
		"kind": FED_KIND,
		"created_at": use_ts,
		"tags": [
			["d", FED_TAG_D],
			["t", FED_TAG_T],
			["node", node_id],
			["idempotency-key", idem],
			["actor-npub", actor_npub],
		],
		"content": JSON.stringify(envelope),
		"envelope": envelope,
	}


func import_trade_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"applied": false, "reason": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	if _extract_tag(tags, "d") != FED_TAG_D:
		return {"applied": false, "reason": "invalid_domain_tag"}
	if _extract_tag(tags, "t") != FED_TAG_T:
		return {"applied": false, "reason": "missing_fed_tag"}
	var node_id: String = _extract_tag(tags, "node")
	var idem_key: String = _extract_tag(tags, "idempotency-key")
	var actor_npub: String = _extract_tag(tags, "actor-npub")
	var event_id: String = idem_key if idem_key != "" else String(event.get("id", ""))
	if event_id == "":
		return {"applied": false, "reason": "missing_event_id"}
	if _applied_ids.has(event_id):
		return {"applied": false, "reason": "duplicate_id", "event_id": event_id}

	var envelope: Dictionary = {}
	if event.has("envelope") and event["envelope"] is Dictionary:
		envelope = event["envelope"]
	elif event.has("content"):
		var parsed = JSON.parse_string(String(event["content"]))
		if parsed is Dictionary:
			envelope = parsed
	if envelope.is_empty():
		return {"applied": false, "reason": "invalid_envelope"}

	var data: Dictionary = envelope.get("data", {})
	var tid: String = String(data.get("trade_id", ""))
	if tid == "":
		return {"applied": false, "reason": "missing_trade_id"}
	if float(data.get("tax_rate", 0.0)) > 0.0 and String(data.get("treasury_id", "")) == "":
		return {"applied": false, "reason": "missing_treasury_recipient"}
	if int(data.get("conservation_delta", -1)) != 0:
		return {"applied": false, "reason": "conservation_violation"}

	var candidate_meta: Dictionary = {
		"seq": int(envelope.get("seq", 0)),
		"ts": int(envelope.get("ts", 0)),
		"node_id": node_id,
		"id": event_id,
		"actor_npub": actor_npub,
	}
	if _event_meta.has(tid):
		var existing_meta: Dictionary = _event_meta[tid]
		if not _is_newer_lww(candidate_meta, existing_meta):
			_record_applied_id(event_id)
			return {"applied": false, "reason": "lww_stale", "trade_id": tid}

	_record_applied_id(event_id)
	_event_meta[tid] = candidate_meta
	_trade_ledger.append(data.duplicate(true))
	if int(candidate_meta["seq"]) > _seq:
		_seq = int(candidate_meta["seq"])
	return {"applied": true, "trade_id": tid, "seq": int(candidate_meta["seq"])}


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"seq": _seq,
		"director_auto_run": DIRECTOR_AUTO_RUN,
		"merchants": _merchants.duplicate(true),
		"gossip": _gossip.duplicate(true),
		"trade_ledger": _trade_ledger.duplicate(true),
		"event_meta": _event_meta.duplicate(true),
		"applied_order": _applied_order.duplicate(),
	}


func from_dict(data: Dictionary) -> void:
	_seq = int(data.get("seq", 0))
	_merchants = data.get("merchants", {}).duplicate(true)
	_gossip = data.get("gossip", {}).duplicate(true)
	_trade_ledger = data.get("trade_ledger", []).duplicate(true)
	_event_meta = data.get("event_meta", {}).duplicate(true)
	_applied_order = []
	_applied_ids = {}
	var order: Array = data.get("applied_order", [])
	for raw_id in order:
		var eid: String = String(raw_id)
		if eid != "" and not _applied_ids.has(eid):
			_applied_ids[eid] = true
			_applied_order.append(eid)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = String(_applied_order.pop_front())
		_applied_ids.erase(oldest)


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/villager_trades.gd")
	if _script == null:
		errors.append("failed_to_load_villager_trades_script")
		return errors

	var vt = _script.new()
	if absf(float(vt.get_tax_rate("fascist")) - 0.10) > 0.0001:
		errors.append("fascist_tax_rate_mismatch")
	if absf(float(vt.get_tax_rate("republic")) - 0.05) > 0.0001:
		errors.append("republic_tax_rate_mismatch")
	if absf(float(vt.get_tax_rate("oligarchy")) - 0.01) > 0.0001:
		errors.append("oligarchy_tax_rate_mismatch")
	if absf(float(vt.get_tax_rate("anarchist"))) > 0.0001:
		errors.append("anarchist_tax_rate_mismatch")
	if absf(float(vt.get_tax_rate("warband"))) > 0.0001:
		errors.append("warband_tax_rate_mismatch")
	if absf(float(vt.get_tax_rate("wilderness"))) > 0.0001:
		errors.append("wilderness_tax_rate_mismatch")
	if absf(float(vt.get_tax_rate("junta")) - 0.05) > 0.0001 or absf(float(vt.get_tax_rate("technocracy")) - 0.05) > 0.0001 or absf(float(vt.get_tax_rate("collective")) - 0.05) > 0.0001:
		errors.append("standard_gov_tax_rate_mismatch")
	if absf(float(vt.get_tax_rate("guild"))) > 0.0001 or absf(float(vt.get_tax_rate("unknown_gov"))) > 0.0001:
		errors.append("unknown_gov_tax_must_be_zero")

	var bad_reg = vt.register_merchant("m_bad", "smith", "ash_hold", "republic", "", 0, 100)
	if bool(bad_reg.get("ok", true)):
		errors.append("missing_treasury_should_fail")

	var ok_reg = vt.register_merchant("m_smith", "smith", "ash_hold", "fascist", "treasury_ash_hold", 0, 200)
	if not bool(ok_reg.get("ok", false)):
		errors.append("valid_merchant_register_failed")

	var ok_free = vt.register_merchant("m_free", "farmer", "wilds", "wilderness", "", 0, 150)
	if not bool(ok_free.get("ok", false)):
		errors.append("wilderness_merchant_should_allow_empty_treasury")

	var gossip_res = vt.record_gossip("ash_hold", "smith", "barrow_iron_ingot", 0.25, "rumor_siege", 1)
	if not bool(gossip_res.get("ok", false)):
		errors.append("gossip_record_failed")

	var offer_id: String = "m_smith_0_barrow_iron_ingot"
	var receipt = vt.execute_trade("m_smith", offer_id, 2, 10, 500, 1, "player_1", 1000)
	if not bool(receipt.get("ok", false)):
		errors.append("trade_execution_failed")
	if int(receipt.get("conservation_delta", -1)) != 0:
		errors.append("trade_burned_or_minted_coins")

	var restock = vt.restock_merchant("m_smith", 4)
	if int(restock.get("restocked_count", 0)) < 1:
		errors.append("restock_did_not_trigger")

	var snap = vt.build_ui_snapshot("m_smith", 10, 0, "controller")
	if not bool(snap.get("ok", false)):
		errors.append("ui_snapshot_failed")
	if snap.get("actions", []).size() < 5:
		errors.append("ui_snapshot_missing_actions")

	var ev = vt.export_trade_event(receipt, "npub1selftest", "argutara", "idem-trd-1", "", 1700000100)
	if int(ev.get("kind", 0)) != 30078:
		errors.append("federation_kind_mismatch")

	var vt_rx = _script.new()
	var imp1 = vt_rx.import_trade_event(ev)
	if not bool(imp1.get("applied", false)):
		errors.append("import_first_trade_failed")
	var imp_dup = vt_rx.import_trade_event(ev)
	if bool(imp_dup.get("applied", true)):
		errors.append("duplicate_trade_not_rejected")

	var saved = vt_rx.to_dict()
	var vt_restored = _script.new()
	vt_restored.from_dict(saved)
	var imp_after = vt_restored.import_trade_event(ev)
	if bool(imp_after.get("applied", true)):
		errors.append("restored_trade_dedup_failed")

	return errors
