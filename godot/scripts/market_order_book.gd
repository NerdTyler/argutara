# Argutara — Round 7, Lane 3: `market-order-book`
# MIT License (clean-room implementation). Original clean-room assets only.
# Base target: NerdTyler/argutara main @ f7bb93a (v0.23.18)
# Federation alignment: NerdTyler/argutus-market (7bb917d) price-book schema verbatim.
#
# Godot 4.8 note: callers using preload() MUST rename the const to MarketOrderBookMod
# to avoid shadowing `class_name MarketOrderBook`.

class_name MarketOrderBook
extends RefCounted

const SCHEMA_VERSION: int = 1
const APP_NAME: String = "argutus-market"
const KIND_APP_DATA: int = 30078
const PRICE_BOOK_D_TAG: String = "price-book"
const PRICE_BOOK_T_TAG: String = "argutus-market"
const FED_T_TAG: String = "argutus-fed"
const ORDER_BOOK_D_TAG: String = "argutara-market-order-book"

const MAX_APPLIED_IDS: int = 8192
const MAX_HISTORY_BARS: int = 120
const DEFAULT_ORDER_TTL_SEC: int = 86400
const MIN_UNIT_PRICE: int = 1
const MIN_QTY: int = 1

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

# Dark fantasy original catalog defaults for empty price-book initialization.
const SAMPLE_CATALOG: Dictionary = {
	"duskgrain": {"price": 12, "stock": 140, "buy": 11, "sell": 13, "elasticity": 0.35},
	"bogiron_ingot": {"price": 45, "stock": 60, "buy": 42, "sell": 48, "elasticity": 0.50},
	"gloomsteel_blade": {"price": 210, "stock": 12, "buy": 195, "sell": 225, "elasticity": 0.72},
	"graveoak_timber": {"price": 18, "stock": 95, "buy": 16, "sell": 20, "elasticity": 0.40},
	"nightmoss_salve": {"price": 34, "stock": 44, "buy": 31, "sell": 37, "elasticity": 0.58},
	"hearthash_coal": {"price": 9, "stock": 220, "buy": 8, "sell": 10, "elasticity": 0.30},
	"pallor_salts": {"price": 28, "stock": 52, "buy": 26, "sell": 30, "elasticity": 0.48},
	"cinderbark_resin": {"price": 24, "stock": 68, "buy": 22, "sell": 26, "elasticity": 0.44},
}

var node_id: String = "ironhearth-node-0"
var actor_npub: String = ""
var seq: int = 0
var director_enabled: bool = false # Director default OFF
var market_day: int = 1
var market_state: String = "open"
var default_regime: String = "republic"
var default_treasury_id: String = ""

var next_order_num: int = 1
var next_trade_num: int = 1

var orders: Dictionary = {} # order_id -> Dictionary
var escrow_coins: Dictionary = {} # order_id -> int (buy orders)
var escrow_items: Dictionary = {} # order_id -> {item_id, qty} (sell orders)
var price_history: Dictionary = {} # item_id -> Array[Dictionary] (OHLC ring buffer)
var price_book_items: Dictionary = {} # item_id -> {price, stock, buy, sell, elasticity}
var trade_ledger: Array = []
var treasury_balances: Dictionary = {} # treasury_id -> int
var refunded_coins: Dictionary = {} # actor -> int (cumulative audit counter)
var refunded_items: Dictionary = {} # actor -> Dictionary(item_id -> qty)
var settled_coins: Dictionary = {} # actor -> int (seller net proceeds)
var settled_items: Dictionary = {} # actor -> Dictionary(item_id -> qty) (buyer received items)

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


static func is_known_regime(regime: String) -> bool:
	var key: String = regime.strip_edges().to_lower()
	return TAX_RATES.has(key)


static func compute_tax(gross_amount: int, regime: String) -> int:
	if gross_amount <= 0:
		return 0
	var rate: float = get_tax_rate(regime)
	if rate <= 0.0:
		return 0
	var raw: int = int(floor(float(gross_amount) * rate + 0.000001))
	return maxi(0, mini(raw, gross_amount))


# Strict LWW ordering: seq > ts > node_id > id.
# Returns > 0 if candidate `a` beats `b`, < 0 if `b` beats `a`, 0 if identical.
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


func _remember_id(key: String) -> void:
	if key.is_empty():
		return
	if applied_id_set.has(key):
		return
	applied_ids.append(key)
	applied_id_set[key] = true
	while applied_ids.size() > MAX_APPLIED_IDS:
		var evicted: String = str(applied_ids.pop_front())
		applied_id_set.erase(evicted)


func _add_actor_item(ledger: Dictionary, actor: String, item_id: String, qty: int) -> void:
	if qty <= 0:
		return
	if not ledger.has(actor):
		ledger[actor] = {}
	var bag: Dictionary = ledger[actor]
	bag[item_id] = int(bag.get(item_id, 0)) + qty
	ledger[actor] = bag


func _ensure_price_book_item(item_id: String, fallback_price: int = 10) -> void:
	if price_book_items.has(item_id):
		return
	if SAMPLE_CATALOG.has(item_id):
		price_book_items[item_id] = SAMPLE_CATALOG[item_id].duplicate(true)
		return
	var p: int = maxi(MIN_UNIT_PRICE, fallback_price)
	var b: int = maxi(MIN_UNIT_PRICE, int(floor(float(p) * 0.95)))
	var s: int = maxi(p, int(ceil(float(p) * 1.05)))
	price_book_items[item_id] = {
		"price": p,
		"stock": 0,
		"buy": b,
		"sell": s,
		"elasticity": 0.50,
	}


func seed_sample_catalog() -> void:
	for item_id in SAMPLE_CATALOG.keys():
		if not price_book_items.has(item_id):
			price_book_items[item_id] = SAMPLE_CATALOG[item_id].duplicate(true)


# Places a buy or sell limit order with full upfront escrow.
# Rejects cleanly if tax > 0 and no valid treasury_id is supplied (zero burned money).
func place_limit_order(params: Dictionary) -> Dictionary:
	var idem_key: String = str(params.get("idempotency_key", "")).strip_edges()
	if not idem_key.is_empty() and applied_id_set.has(idem_key):
		return {"ok": true, "deduped": true, "idempotency_key": idem_key}

	if market_state == "halted":
		return {"ok": false, "error": "market_halted"}

	var actor: String = str(params.get("actor", "")).strip_edges()
	if actor.is_empty():
		return {"ok": false, "error": "missing_actor"}

	var side: String = str(params.get("side", "")).strip_edges().to_lower()
	if side != "buy" and side != "sell":
		return {"ok": false, "error": "invalid_side"}

	var item_id: String = str(params.get("item_id", "")).strip_edges().to_lower()
	if item_id.is_empty():
		return {"ok": false, "error": "missing_item_id"}

	var unit_price: int = int(params.get("unit_price", 0))
	var qty: int = int(params.get("qty", 0))
	if unit_price < MIN_UNIT_PRICE:
		return {"ok": false, "error": "invalid_unit_price"}
	if qty < MIN_QTY:
		return {"ok": false, "error": "invalid_qty"}

	var regime: String = str(params.get("regime", default_regime)).strip_edges().to_lower()
	if not is_known_regime(regime):
		return {"ok": false, "error": "unknown_regime", "regime": regime}

	var tax_rate: float = get_tax_rate(regime)
	var treasury_id: String = str(params.get("treasury_id", default_treasury_id)).strip_edges()
	if tax_rate > 0.0 and treasury_id.is_empty():
		return {"ok": false, "error": "missing_treasury_recipient", "regime": regime}

	var now_ts: int = int(params.get("ts", 0))
	var ttl_sec: int = int(params.get("ttl_sec", DEFAULT_ORDER_TTL_SEC))
	var expires_at: int = int(params.get("expires_at", (now_ts + ttl_sec) if (now_ts > 0 and ttl_sec > 0) else 0))

	seq += 1
	var order_id: String = "ord_%s_%06d" % [node_id, next_order_num]
	next_order_num += 1

	var escrow_coin_amt: int = 0
	var escrow_item_qty: int = 0
	if side == "buy":
		escrow_coin_amt = unit_price * qty
		escrow_coins[order_id] = escrow_coin_amt
	else:
		escrow_item_qty = qty
		escrow_items[order_id] = {"item_id": item_id, "qty": escrow_item_qty}

	var order: Dictionary = {
		"order_id": order_id,
		"actor": actor,
		"actor_npub": str(params.get("actor_npub", actor_npub)),
		"side": side,
		"item_id": item_id,
		"unit_price": unit_price,
		"qty": qty,
		"remaining_qty": qty,
		"filled_qty": 0,
		"regime": regime,
		"tax_rate": tax_rate,
		"treasury_id": treasury_id,
		"status": "open",
		"created_ts": now_ts,
		"updated_ts": now_ts,
		"expires_at": expires_at,
		"seq": seq,
		"node_id": node_id,
		"idempotency_key": idem_key,
	}
	orders[order_id] = order
	_ensure_price_book_item(item_id, unit_price)
	if not idem_key.is_empty():
		_remember_id(idem_key)

	var fills: Array = []
	if bool(params.get("auto_match", true)):
		fills = match_item(item_id, now_ts, int(params.get("day", market_day)))

	_refresh_price_book_quotes(item_id)

	return {
		"ok": true,
		"order_id": order_id,
		"side": side,
		"item_id": item_id,
		"unit_price": unit_price,
		"qty": qty,
		"escrowed_coins": escrow_coin_amt,
		"escrowed_items": escrow_item_qty,
		"status": str(orders[order_id].get("status", "open")),
		"remaining_qty": int(orders[order_id].get("remaining_qty", qty)),
		"fills": fills,
	}


# 100% lossless cancel refund — zero burned coins or items.
func cancel_order(order_id: String, actor: String, now_ts: int = 0) -> Dictionary:
	if not orders.has(order_id):
		return {"ok": false, "error": "order_not_found"}

	var order: Dictionary = orders[order_id]
	if str(order.get("actor", "")) != actor:
		return {"ok": false, "error": "not_order_owner"}

	var status: String = str(order.get("status", ""))
	if status != "open" and status != "partial":
		return {"ok": false, "error": "order_not_cancellable", "status": status}

	return _release_order_escrow(order_id, "cancelled", now_ts)


# Expires stale open/partial orders with 100% lossless refund.
func expire_orders(now_ts: int) -> Dictionary:
	var expired_ids: Array = []
	var total_coins_refunded: int = 0
	var total_items_refunded: int = 0

	var keys: Array = orders.keys()
	keys.sort()
	for k in keys:
		var order: Dictionary = orders[k]
		var status: String = str(order.get("status", ""))
		if status != "open" and status != "partial":
			continue
		var exp_ts: int = int(order.get("expires_at", 0))
		if exp_ts > 0 and now_ts >= exp_ts:
			var res: Dictionary = _release_order_escrow(str(k), "expired", now_ts)
			if bool(res.get("ok", false)):
				expired_ids.append(str(k))
				total_coins_refunded += int(res.get("refunded_coins", 0))
				total_items_refunded += int(res.get("refunded_items", 0))

	return {
		"ok": true,
		"expired_count": expired_ids.size(),
		"expired_ids": expired_ids,
		"refunded_coins": total_coins_refunded,
		"refunded_items": total_items_refunded,
	}


func _release_order_escrow(order_id: String, new_status: String, now_ts: int) -> Dictionary:
	var order: Dictionary = orders[order_id]
	var actor: String = str(order.get("actor", ""))
	var item_id: String = str(order.get("item_id", ""))
	var coins_back: int = 0
	var items_back: int = 0

	if escrow_coins.has(order_id):
		coins_back = int(escrow_coins[order_id])
		escrow_coins.erase(order_id)
		if coins_back > 0:
			refunded_coins[actor] = int(refunded_coins.get(actor, 0)) + coins_back

	if escrow_items.has(order_id):
		var slot: Dictionary = escrow_items[order_id]
		items_back = int(slot.get("qty", 0))
		escrow_items.erase(order_id)
		if items_back > 0:
			_add_actor_item(refunded_items, actor, item_id, items_back)

	seq += 1
	order["status"] = new_status
	order["remaining_qty"] = 0
	order["updated_ts"] = now_ts
	order["seq"] = seq
	orders[order_id] = order
	_refresh_price_book_quotes(item_id)

	return {
		"ok": true,
		"order_id": order_id,
		"actor": actor,
		"item_id": item_id,
		"status": new_status,
		"refunded_coins": coins_back,
		"refunded_items": items_back,
	}


# Strict price-time priority matching engine for one item.
# Resting maker price sets fill_price; buyer receives price-improvement refund immediately.
# Tax is routed to the named treasury_id; zero burned coins.
func match_item(item_id: String, now_ts: int = 0, day: int = -1) -> Array:
	var target_day: int = market_day if day < 0 else day
	var fills: Array = []

	while true:
		var bids: Array = _sorted_side_orders(item_id, "buy")
		var asks: Array = _sorted_side_orders(item_id, "sell")
		if bids.is_empty() or asks.is_empty():
			break

		var bid: Dictionary = bids[0]
		var ask: Dictionary = asks[0]
		var bid_price: int = int(bid.get("unit_price", 0))
		var ask_price: int = int(ask.get("unit_price", 0))
		if bid_price < ask_price:
			break

		var bid_id: String = str(bid.get("order_id", ""))
		var ask_id: String = str(ask.get("order_id", ""))
		var bid_rem: int = int(bid.get("remaining_qty", 0))
		var ask_rem: int = int(ask.get("remaining_qty", 0))
		var fill_qty: int = mini(bid_rem, ask_rem)
		if fill_qty <= 0:
			break

		# Maker sets fill price (earlier order; tie-break to ask price).
		var bid_ts: int = int(bid.get("created_ts", 0))
		var ask_ts: int = int(ask.get("created_ts", 0))
		var fill_price: int = ask_price
		if bid_ts < ask_ts:
			fill_price = bid_price
		elif ask_ts < bid_ts:
			fill_price = ask_price

		var regime: String = str(ask.get("regime", default_regime)).strip_edges().to_lower()
		var treasury_id: String = str(ask.get("treasury_id", "")).strip_edges()
		if treasury_id.is_empty():
			treasury_id = str(bid.get("treasury_id", default_treasury_id)).strip_edges()

		var tax_rate: float = get_tax_rate(regime)
		if tax_rate > 0.0 and treasury_id.is_empty():
			# Refuse to burn tax coins when no treasury recipient exists.
			break

		var gross_coins: int = fill_price * fill_qty
		var tax_coins: int = compute_tax(gross_coins, regime)
		var seller_net: int = gross_coins - tax_coins
		var buyer_escrow_used: int = bid_price * fill_qty
		var buyer_price_refund: int = buyer_escrow_used - gross_coins

		var cur_bid_escrow: int = int(escrow_coins.get(bid_id, 0))
		if cur_bid_escrow < buyer_escrow_used:
			break
		var cur_ask_slot: Dictionary = escrow_items.get(ask_id, {"item_id": item_id, "qty": 0})
		var cur_ask_escrow: int = int(cur_ask_slot.get("qty", 0))
		if cur_ask_escrow < fill_qty:
			break

		# Apply atomic settlement.
		var buyer: String = str(bid.get("actor", ""))
		var seller: String = str(ask.get("actor", ""))

		escrow_coins[bid_id] = cur_bid_escrow - buyer_escrow_used
		if int(escrow_coins[bid_id]) == 0:
			escrow_coins.erase(bid_id)

		cur_ask_slot["qty"] = cur_ask_escrow - fill_qty
		if int(cur_ask_slot["qty"]) == 0:
			escrow_items.erase(ask_id)
		else:
			escrow_items[ask_id] = cur_ask_slot

		_add_actor_item(settled_items, buyer, item_id, fill_qty)
		settled_coins[seller] = int(settled_coins.get(seller, 0)) + seller_net

		if buyer_price_refund > 0:
			refunded_coins[buyer] = int(refunded_coins.get(buyer, 0)) + buyer_price_refund

		if tax_coins > 0:
			treasury_balances[treasury_id] = int(treasury_balances.get(treasury_id, 0)) + tax_coins

		seq += 1
		bid["remaining_qty"] = bid_rem - fill_qty
		bid["filled_qty"] = int(bid.get("filled_qty", 0)) + fill_qty
		bid["status"] = "filled" if int(bid["remaining_qty"]) == 0 else "partial"
		bid["updated_ts"] = now_ts
		bid["seq"] = seq
		orders[bid_id] = bid

		ask["remaining_qty"] = ask_rem - fill_qty
		ask["filled_qty"] = int(ask.get("filled_qty", 0)) + fill_qty
		ask["status"] = "filled" if int(ask["remaining_qty"]) == 0 else "partial"
		ask["updated_ts"] = now_ts
		ask["seq"] = seq
		orders[ask_id] = ask

		var trade_id: String = "trd_%s_%06d" % [node_id, next_trade_num]
		next_trade_num += 1
		var trade: Dictionary = {
			"trade_id": trade_id,
			"item_id": item_id,
			"buy_order_id": bid_id,
			"sell_order_id": ask_id,
			"buyer": buyer,
			"seller": seller,
			"fill_price": fill_price,
			"fill_qty": fill_qty,
			"gross_coins": gross_coins,
			"tax_coins": tax_coins,
			"seller_net": seller_net,
			"buyer_price_refund": buyer_price_refund,
			"regime": regime,
			"treasury_id": treasury_id,
			"day": target_day,
			"ts": now_ts,
		}
		trade_ledger.append(trade)
		fills.append(trade)
		record_ohlc(item_id, target_day, fill_price, fill_qty)

	_refresh_price_book_quotes(item_id)
	return fills


func _sorted_side_orders(item_id: String, side: String) -> Array:
	var result: Array = []
	for k in orders.keys():
		var o: Dictionary = orders[k]
		if str(o.get("item_id", "")) != item_id:
			continue
		if str(o.get("side", "")) != side:
			continue
		var st: String = str(o.get("status", ""))
		if st != "open" and st != "partial":
			continue
		if int(o.get("remaining_qty", 0)) <= 0:
			continue
		result.append(o)

	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa: int = int(a.get("unit_price", 0))
		var pb: int = int(b.get("unit_price", 0))
		if pa != pb:
			return pa > pb if side == "buy" else pa < pb
		var ta: int = int(a.get("created_ts", 0))
		var tb: int = int(b.get("created_ts", 0))
		if ta != tb:
			return ta < tb
		return str(a.get("order_id", "")) < str(b.get("order_id", ""))
	)
	return result


func _refresh_price_book_quotes(item_id: String) -> void:
	_ensure_price_book_item(item_id, 10)
	var entry: Dictionary = price_book_items[item_id]
	var bids: Array = _sorted_side_orders(item_id, "buy")
	var asks: Array = _sorted_side_orders(item_id, "sell")

	var stock: int = 0
	for a in asks:
		stock += int(a.get("remaining_qty", 0))
	entry["stock"] = stock

	if not bids.is_empty():
		entry["buy"] = int(bids[0].get("unit_price", entry.get("buy", 1)))
	if not asks.is_empty():
		entry["sell"] = int(asks[0].get("unit_price", entry.get("sell", 1)))

	var hist: Array = price_history.get(item_id, [])
	if not hist.is_empty():
		var last_bar: Dictionary = hist[hist.size() - 1]
		entry["price"] = int(last_bar.get("close", entry.get("price", 1)))
	elif not bids.is_empty() and not asks.is_empty():
		entry["price"] = int(round((float(bids[0].get("unit_price", 1)) + float(asks[0].get("unit_price", 1))) * 0.5))

	price_book_items[item_id] = entry


# OHLC rolling price history ring buffer bounded by MAX_HISTORY_BARS.
func record_ohlc(item_id: String, day: int, price: int, volume: int) -> void:
	if not price_history.has(item_id):
		price_history[item_id] = []
	var bars: Array = price_history[item_id]
	var safe_price: int = maxi(MIN_UNIT_PRICE, price)
	var safe_vol: int = maxi(0, volume)

	if not bars.is_empty() and int(bars[bars.size() - 1].get("day", -1)) == day:
		var bar: Dictionary = bars[bars.size() - 1]
		bar["high"] = maxi(int(bar.get("high", safe_price)), safe_price)
		bar["low"] = mini(int(bar.get("low", safe_price)), safe_price)
		bar["close"] = safe_price
		bar["volume"] = int(bar.get("volume", 0)) + safe_vol
		bar["trades"] = int(bar.get("trades", 0)) + 1
		bars[bars.size() - 1] = bar
	else:
		bars.append({
			"day": day,
			"open": safe_price,
			"high": safe_price,
			"low": safe_price,
			"close": safe_price,
			"volume": safe_vol,
			"trades": 1,
		})
		while bars.size() > MAX_HISTORY_BARS:
			bars.pop_front()

	price_history[item_id] = bars


func get_price_history(item_id: String, limit: int = 30) -> Array:
	var bars: Array = price_history.get(item_id, [])
	if bars.is_empty():
		return []
	var start: int = maxi(0, bars.size() - maxi(1, limit))
	var out: Array = []
	for i in range(start, bars.size()):
		out.append(bars[i].duplicate(true))
	return out


func get_rolling_stats(item_id: String, window_bars: int = 7) -> Dictionary:
	var bars: Array = get_price_history(item_id, window_bars)
	if bars.is_empty():
		return {"item_id": item_id, "bar_count": 0, "vwap": 0.0, "sma": 0.0, "high": 0, "low": 0, "volume": 0}

	var high_v: int = int(bars[0].get("high", 0))
	var low_v: int = int(bars[0].get("low", 0))
	var close_sum: float = 0.0
	var pv_sum: float = 0.0
	var vol_sum: int = 0

	for b in bars:
		var h: int = int(b.get("high", 0))
		var l: int = int(b.get("low", 0))
		var c: int = int(b.get("close", 0))
		var v: int = int(b.get("volume", 0))
		high_v = maxi(high_v, h)
		low_v = mini(low_v, l)
		close_sum += float(c)
		pv_sum += float(c * v)
		vol_sum += v

	var sma: float = close_sum / float(bars.size())
	var vwap: float = (pv_sum / float(vol_sum)) if vol_sum > 0 else sma
	return {
		"item_id": item_id,
		"bar_count": bars.size(),
		"vwap": snapped(vwap, 0.01),
		"sma": snapped(sma, 0.01),
		"high": high_v,
		"low": low_v,
		"volume": vol_sum,
	}


func get_order_book_snapshot(item_id: String, depth: int = 10) -> Dictionary:
	var bids: Array = _aggregate_levels(_sorted_side_orders(item_id, "buy"), depth)
	var asks: Array = _aggregate_levels(_sorted_side_orders(item_id, "sell"), depth)
	var best_bid: int = int(bids[0].get("price", 0)) if not bids.is_empty() else 0
	var best_ask: int = int(asks[0].get("price", 0)) if not asks.is_empty() else 0
	var spread: int = (best_ask - best_bid) if (best_bid > 0 and best_ask > 0) else 0
	var pb: Dictionary = price_book_items.get(item_id, {})
	return {
		"item_id": item_id,
		"bids": bids,
		"asks": asks,
		"best_bid": best_bid,
		"best_ask": best_ask,
		"spread": spread,
		"last_price": int(pb.get("price", 0)),
	}


func _aggregate_levels(sorted_orders: Array, depth: int) -> Array:
	var levels: Array = []
	var index_by_price: Dictionary = {}
	for o in sorted_orders:
		var p: int = int(o.get("unit_price", 0))
		var q: int = int(o.get("remaining_qty", 0))
		if index_by_price.has(p):
			var idx: int = int(index_by_price[p])
			levels[idx]["qty"] = int(levels[idx]["qty"]) + q
			levels[idx]["orders"] = int(levels[idx]["orders"]) + 1
		elif levels.size() < depth:
			index_by_price[p] = levels.size()
			levels.append({"price": p, "qty": q, "orders": 1})
	return levels


# Exact NerdTyler/argutus-market (7bb917d) price-book event export:
#   kind: 30078
#   tags: [["d","price-book"],["t","argutus-market"]]
#   content: {app, kind, day, state, items.{price, stock, buy, sell, elasticity}}
func export_price_book_event(day: int = -1, state_override: String = "", now_ts: int = 0) -> Dictionary:
	seq += 1
	var export_day: int = market_day if day < 0 else day
	var export_state: String = market_state if state_override.is_empty() else state_override
	var items_out: Dictionary = {}
	var item_keys: Array = price_book_items.keys()
	item_keys.sort()
	for k in item_keys:
		var src: Dictionary = price_book_items[k]
		items_out[str(k)] = {
			"price": int(src.get("price", MIN_UNIT_PRICE)),
			"stock": int(src.get("stock", 0)),
			"buy": int(src.get("buy", MIN_UNIT_PRICE)),
			"sell": int(src.get("sell", MIN_UNIT_PRICE)),
			"elasticity": float(src.get("elasticity", 0.50)),
		}

	var payload: Dictionary = {
		"app": APP_NAME,
		"kind": PRICE_BOOK_D_TAG,
		"day": export_day,
		"state": export_state,
		"items": items_out,
	}
	var idem_key: String = "%s:price-book:%d:%d" % [node_id, export_day, seq]
	var ev_id: String = "ev_%s_%d_%d" % [node_id, export_day, seq]
	return {
		"id": ev_id,
		"kind": KIND_APP_DATA,
		"pubkey": actor_npub,
		"created_at": now_ts,
		"tags": [
			["d", PRICE_BOOK_D_TAG],
			["t", PRICE_BOOK_T_TAG],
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


# Imports a NerdTyler/argutus-market (7bb917d) price-book event verbatim with LWW & dedup.
func import_price_book_event(ev: Dictionary) -> Dictionary:
	if int(ev.get("kind", -1)) != KIND_APP_DATA:
		return {"ok": false, "error": "invalid_kind"}

	var has_d: bool = false
	var has_t: bool = false
	var tags: Array = ev.get("tags", [])
	for tag in tags:
		if tag is Array and tag.size() >= 2:
			if str(tag[0]) == "d" and str(tag[1]) == PRICE_BOOK_D_TAG:
				has_d = true
			if str(tag[0]) == "t" and str(tag[1]) == PRICE_BOOK_T_TAG:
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

	if not payload.has("app") or not payload.has("kind") or not payload.has("day") or not payload.has("state") or not payload.has("items"):
		return {"ok": false, "error": "missing_price_book_fields"}
	if not (payload["items"] is Dictionary):
		return {"ok": false, "error": "invalid_items_map"}

	var cand_lww: Dictionary = {
		"seq": int(meta.get("seq", payload.get("day", 0))),
		"ts": int(meta.get("ts", ev.get("created_at", 0))),
		"node_id": str(meta.get("node_id", ev.get("pubkey", ""))),
		"id": str(meta.get("id", ev.get("id", ""))),
	}
	var lww_key: String = "price-book"
	if lww_state.has(lww_key):
		if compare_lww(cand_lww, lww_state[lww_key]) <= 0:
			if not idem_key.is_empty():
				_remember_id(idem_key)
			return {"ok": true, "stale_ignored": true, "reason": "lww_lost"}

	market_day = int(payload["day"])
	market_state = str(payload["state"])
	var imported_count: int = 0
	var items_in: Dictionary = payload["items"]
	for item_id in items_in.keys():
		var entry = items_in[item_id]
		if not (entry is Dictionary):
			continue
		price_book_items[str(item_id)] = {
			"price": maxi(MIN_UNIT_PRICE, int(entry.get("price", MIN_UNIT_PRICE))),
			"stock": maxi(0, int(entry.get("stock", 0))),
			"buy": maxi(MIN_UNIT_PRICE, int(entry.get("buy", MIN_UNIT_PRICE))),
			"sell": maxi(MIN_UNIT_PRICE, int(entry.get("sell", MIN_UNIT_PRICE))),
			"elasticity": clampf(float(entry.get("elasticity", 0.50)), 0.0, 10.0),
		}
		imported_count += 1

	lww_state[lww_key] = cand_lww
	if not idem_key.is_empty():
		_remember_id(idem_key)

	return {
		"ok": true,
		"imported_items": imported_count,
		"day": market_day,
		"state": market_state,
	}


func get_total_escrowed_coins() -> int:
	var total: int = 0
	for k in escrow_coins.keys():
		total += int(escrow_coins[k])
	return total


func get_total_treasury_coins() -> int:
	var total: int = 0
	for k in treasury_balances.keys():
		total += int(treasury_balances[k])
	return total


func build_ui_snapshot(focus_item: String = "") -> Dictionary:
	var active_orders: int = 0
	for k in orders.keys():
		var st: String = str(orders[k].get("status", ""))
		if st == "open" or st == "partial":
			active_orders += 1

	var item_key: String = focus_item
	if item_key.is_empty() and not price_book_items.is_empty():
		var keys: Array = price_book_items.keys()
		keys.sort()
		item_key = str(keys[0])

	var book_view: Dictionary = get_order_book_snapshot(item_key, 8) if not item_key.is_empty() else {}
	var stats_view: Dictionary = get_rolling_stats(item_key, 7) if not item_key.is_empty() else {}

	return {
		"title": "Ironhearth Exchange Ledger",
		"market_day": market_day,
		"market_state": market_state,
		"director_enabled": director_enabled,
		"active_orders": active_orders,
		"total_trades": trade_ledger.size(),
		"escrowed_coins": get_total_escrowed_coins(),
		"treasury_coins": get_total_treasury_coins(),
		"tracked_items": price_book_items.size(),
		"focus_item": item_key,
		"order_book": book_view,
		"rolling_7d": stats_view,
	}


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"node_id": node_id,
		"actor_npub": actor_npub,
		"seq": seq,
		"director_enabled": director_enabled,
		"market_day": market_day,
		"market_state": market_state,
		"default_regime": default_regime,
		"default_treasury_id": default_treasury_id,
		"next_order_num": next_order_num,
		"next_trade_num": next_trade_num,
		"orders": orders.duplicate(true),
		"escrow_coins": escrow_coins.duplicate(true),
		"escrow_items": escrow_items.duplicate(true),
		"price_history": price_history.duplicate(true),
		"price_book_items": price_book_items.duplicate(true),
		"trade_ledger": trade_ledger.duplicate(true),
		"treasury_balances": treasury_balances.duplicate(true),
		"refunded_coins": refunded_coins.duplicate(true),
		"refunded_items": refunded_items.duplicate(true),
		"settled_coins": settled_coins.duplicate(true),
		"settled_items": settled_items.duplicate(true),
		"applied_ids": applied_ids.duplicate(true),
		"lww_state": lww_state.duplicate(true),
	}


func from_dict(d: Dictionary) -> void:
	node_id = str(d.get("node_id", "ironhearth-node-0"))
	actor_npub = str(d.get("actor_npub", ""))
	seq = int(d.get("seq", 0))
	director_enabled = bool(d.get("director_enabled", false))
	market_day = int(d.get("market_day", 1))
	market_state = str(d.get("market_state", "open"))
	default_regime = str(d.get("default_regime", "republic"))
	default_treasury_id = str(d.get("default_treasury_id", ""))
	next_order_num = int(d.get("next_order_num", 1))
	next_trade_num = int(d.get("next_trade_num", 1))
	orders = d.get("orders", {}).duplicate(true)
	escrow_coins = d.get("escrow_coins", {}).duplicate(true)
	escrow_items = d.get("escrow_items", {}).duplicate(true)
	price_history = d.get("price_history", {}).duplicate(true)
	price_book_items = d.get("price_book_items", {}).duplicate(true)
	trade_ledger = d.get("trade_ledger", []).duplicate(true)
	treasury_balances = d.get("treasury_balances", {}).duplicate(true)
	refunded_coins = d.get("refunded_coins", {}).duplicate(true)
	refunded_items = d.get("refunded_items", {}).duplicate(true)
	settled_coins = d.get("settled_coins", {}).duplicate(true)
	settled_items = d.get("settled_items", {}).duplicate(true)
	applied_ids = d.get("applied_ids", []).duplicate(true)
	applied_id_set = {}
	for k in applied_ids:
		applied_id_set[str(k)] = true
	lww_state = d.get("lww_state", {}).duplicate(true)


# Godot 4.8 headless-safe selftest: uses load() and untyped vars (no ClassName.new()).
static func selftest() -> Array:
	var results = []
	var _script = load("res://scripts/market_order_book.gd")
	var book = _script.new("ironhearth-test", "npub1ironhearth")

	# 1. Director default OFF & constants
	results.append({"name": "director_default_off", "pass": book.director_enabled == false})
	results.append({"name": "max_applied_ids_8192", "pass": book.MAX_APPLIED_IDS == 8192})

	# 2. Tax rate table & no-treasury rejection
	var no_treasury = book.place_limit_order({
		"actor": "bram_ashwick",
		"side": "buy",
		"item_id": "bogiron_ingot",
		"unit_price": 50,
		"qty": 2,
		"regime": "republic",
		"treasury_id": "",
		"ts": 100,
	})
	results.append({"name": "reject_tax_without_treasury", "pass": (not no_treasury["ok"]) and no_treasury["error"] == "missing_treasury_recipient"})

	# 3. Price-time priority match + zero burned coins conservation
	var s1 = book.place_limit_order({
		"actor": "maren_hollow",
		"side": "sell",
		"item_id": "bogiron_ingot",
		"unit_price": 40,
		"qty": 5,
		"regime": "fascist",
		"treasury_id": "ironhearth_crown",
		"ts": 100,
	})
	var b1 = book.place_limit_order({
		"actor": "bram_ashwick",
		"side": "buy",
		"item_id": "bogiron_ingot",
		"unit_price": 50,
		"qty": 3,
		"regime": "fascist",
		"treasury_id": "ironhearth_crown",
		"ts": 110,
	})
	var gross = 40 * 3
	var expected_tax = 12 # 10% of 120
	var expected_net = 108
	var expected_refund = (50 - 40) * 3
	var coins_in = 50 * 3
	var coins_out = int(book.settled_coins.get("maren_hollow", 0)) + int(book.treasury_balances.get("ironhearth_crown", 0)) + int(book.refunded_coins.get("bram_ashwick", 0))
	results.append({"name": "price_time_match_zero_burn", "pass": s1["ok"] and b1["ok"] and coins_in == coins_out and int(book.treasury_balances.get("ironhearth_crown", 0)) == expected_tax and int(book.settled_coins.get("maren_hollow", 0)) == expected_net and int(book.refunded_coins.get("bram_ashwick", 0)) == expected_refund and gross == 120})

	# 4. 100% lossless cancel refund (sell order remaining qty=2)
	var cancel_res = book.cancel_order(s1["order_id"], "maren_hollow", 120)
	results.append({"name": "lossless_cancel_refund", "pass": cancel_res["ok"] and cancel_res["refunded_items"] == 2})

	# 5. Expire order lossless buy coin refund
	var b_exp = book.place_limit_order({
		"actor": "sera_vane",
		"side": "buy",
		"item_id": "duskgrain",
		"unit_price": 15,
		"qty": 4,
		"regime": "anarchist",
		"ts": 200,
		"ttl_sec": 60,
	})
	var exp_res = book.expire_orders(300)
	results.append({"name": "lossless_expire_refund", "pass": b_exp["ok"] and exp_res["expired_count"] == 1 and exp_res["refunded_coins"] == 60})

	# 6. Federation price-book roundtrip verbatim (kind 30078, tags, content shape)
	book.seed_sample_catalog()
	var ev = book.export_price_book_event(7, "open", 500)
	var book2 = _script.new("cindervale-peer", "npub1cindervale")
	var imp = book2.import_price_book_event(ev)
	var imp_dup = book2.import_price_book_event(ev)
	results.append({"name": "price_book_sync_roundtrip", "pass": ev["kind"] == 30078 and imp["ok"] and imp["day"] == 7 and bool(imp_dup.get("deduped", false))})

	# 7. Serialization roundtrip
	var snap = book.to_dict()
	var book3 = _script.new()
	book3.from_dict(snap)
	results.append({"name": "dict_roundtrip", "pass": book3.trade_ledger.size() == book.trade_ledger.size() and book3.director_enabled == false})

	# 8. UI snapshot & OHLC stats
	var ui = book.build_ui_snapshot("bogiron_ingot")
	results.append({"name": "ui_snapshot_present", "pass": ui["total_trades"] == 1 and ui["rolling_7d"]["bar_count"] == 1})

	var failures: Array = []
	for r in results:
		if r is Dictionary and not bool(r.get("pass", r.get("ok", false))):
			failures.append("market_order_book: " + str(r.get("name", "?")))
		elif r is String:
			failures.append(r)
	return failures
