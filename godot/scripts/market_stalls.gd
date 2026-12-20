class_name MarketStalls
extends RefCounted
## Bazaar & plaza market stalls (Lane 1: Argutus in-world depth):
## standalone, main.gd-free module on branch contrib/gemini/market-stalls.
## Distinct from CompanyShops: adds stall leases/rent, pure-math market hours,
## rotating featured deals, per-player daily caps, ownership transfer, and
## lossless escrow recovery on lease expiry or release.
##
## Conventions matched to the repo (main @ f7bb93a / v0.23.18):
## - Coordinates: world-block Vector2i(x, z) matching SiteGen, ClaimProtection, CompanyShops.
## - Government strings & tax rates: verbatim match to ArgutusSystems.TAX_RATES
##   and docs/DESIGN.md (wilderness untaxed; zero burned money).
## - Ledger entries: {"from": String, "to": String, "amount": int, "reason": String}.
## - Director: auto-run default OFF (director_enabled := false).
## - Item IDs: canonical String keys (e.g. "105" or "argutus:apple") for lossless JSON.
## - Selftest: static func selftest() -> Array returning failure strings ([] = pass).

const SAVE_VERSION := 1
const DIRECTOR_DEFAULT_ENABLED := false

const DEFAULT_OPEN_MINUTE := 360    # 06:00
const DEFAULT_CLOSE_MINUTE := 1200  # 20:00
const MINUTES_PER_DAY := 1440

## Uniform transaction tax rates (%) by government type.
## Mirrors godot/scripts/argutus_systems.gd TAX_RATES and docs/DESIGN.md verbatim.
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

## Stall records keyed by stall_id (String -> Dictionary).
var stalls: Dictionary = {}

## Claimable item escrow keyed by owner_id -> Dictionary(item_id -> int).
## Expired or released stall stock lands here so zero items are ever burned.
var escrow_items: Dictionary = {}

## Claimable coin escrow keyed by owner_id -> int (reserved for refunds/disputes).
var escrow_coins: Dictionary = {}

## Append-only transaction ledger matching ArgutusSystems.ledger format.
var ledger: Array = []

## Deterministic receipt counter.
var _next_receipt_id: int = 1

## Opt-in AI Director auto-run toggle. Default OFF.
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED


# ---------------------------------------------------------------------------
# Tax rates, market hours & pure helpers
# ---------------------------------------------------------------------------

static func tax_rate_for_government(government: String) -> int:
	var gov := government.strip_edges().to_lower()
	if gov.is_empty() or gov == "wilderness" or gov == "none":
		return 0
	return int(TAX_RATES.get(gov, 0))


static func compute_tax(gross: int, government: String) -> Dictionary:
	if gross < 0:
		return {"ok": false, "reason": "invalid_price", "rate": 0, "tax": 0, "net": 0}
	var rate := tax_rate_for_government(government)
	var tax := int((gross * rate) / 100)
	return {"ok": true, "reason": "", "rate": rate, "tax": tax, "net": gross - tax}


static func is_market_open(
		minute_of_day: int,
		open_minute: int = DEFAULT_OPEN_MINUTE,
		close_minute: int = DEFAULT_CLOSE_MINUTE) -> bool:
	var m := posmod(minute_of_day, MINUTES_PER_DAY)
	var o := posmod(open_minute, MINUTES_PER_DAY)
	var c := posmod(close_minute, MINUTES_PER_DAY)
	if o == c:
		return true # 24-hour market
	if o < c:
		return m >= o and m < c
	return m >= o or m < c # overnight / wrap-around bazaar


static func _dist_sq_xz(ax: int, az: int, bx: int, bz: int) -> int:
	var dx := ax - bx
	var dz := az - bz
	return dx * dx + dz * dz


static func _has_valid_treasury(
		factions: Dictionary,
		wallets: Dictionary,
		faction_id: String,
		recipient_key: String) -> Dictionary:
	if not faction_id.is_empty() and factions.has(faction_id):
		var f: Dictionary = factions[faction_id]
		if f.has("treasury"):
			return {"ok": true, "mode": "faction", "key": faction_id}
	if not recipient_key.is_empty() and wallets.has(recipient_key):
		return {"ok": true, "mode": "wallet", "key": recipient_key}
	return {"ok": false, "mode": "", "key": ""}


func _append_ledger(from_key: String, to_key: String, amount: int, reason: String) -> void:
	ledger.append({
		"from": from_key,
		"to": to_key,
		"amount": amount,
		"reason": reason,
	})


func _issue_receipt_id() -> String:
	var rid := "mst:%d" % _next_receipt_id
	_next_receipt_id += 1
	return rid


func _add_escrow_item(owner_id: String, item_id: String, qty: int) -> void:
	if owner_id.is_empty() or item_id.is_empty() or qty <= 0:
		return
	if not escrow_items.has(owner_id):
		escrow_items[owner_id] = {}
	var bag: Dictionary = escrow_items[owner_id]
	bag[item_id] = int(bag.get(item_id, 0)) + qty


func claim_escrow_items(owner_id: String) -> Dictionary:
	if not escrow_items.has(owner_id):
		return {}
	var out: Dictionary = (escrow_items[owner_id] as Dictionary).duplicate(true)
	escrow_items.erase(owner_id)
	return out


func _return_all_stock_to_escrow(stall: Dictionary) -> Dictionary:
	var owner := str(stall.get("owner_id", ""))
	var moved: Dictionary = {}
	var offers: Dictionary = stall["offers"]
	for iid in offers.keys():
		var off: Dictionary = offers[iid]
		var st := int(off.get("stock", 0))
		if st > 0 and not owner.is_empty():
			_add_escrow_item(owner, str(iid), st)
			moved[str(iid)] = int(moved.get(str(iid), 0)) + st
		off["stock"] = 0
	return moved


# ---------------------------------------------------------------------------
# Stall CRUD, lease / rent, ownership transfer & expiry
# ---------------------------------------------------------------------------

func register_stall(
		stall_id: String,
		market_id: String,
		owner_id: String,
		faction_id: String,
		government: String,
		pos: Vector2i,
		opts: Dictionary = {}) -> Dictionary:
	var sid := stall_id.strip_edges()
	var mid := market_id.strip_edges()
	if sid.is_empty():
		return {"ok": false, "reason": "empty_stall_id"}
	if mid.is_empty():
		return {"ok": false, "reason": "empty_market_id"}
	if stalls.has(sid):
		return {"ok": false, "reason": "duplicate_stall_id"}
	var gov := government.strip_edges().to_lower()
	var owner := owner_id.strip_edges()
	var stall := {
		"id": sid,
		"market_id": mid,
		"owner_id": owner,
		"faction_id": faction_id.strip_edges(),
		"government": gov,
		"pos": pos,
		"name": str(opts.get("name", sid)),
		"open": bool(opts.get("open", not owner.is_empty())),
		"open_minute": int(opts.get("open_minute", DEFAULT_OPEN_MINUTE)),
		"close_minute": int(opts.get("close_minute", DEFAULT_CLOSE_MINUTE)),
		"lease_end_day": int(opts.get("lease_end_day", -1)),
		"rent_recipient_key": str(opts.get("rent_recipient_key", "")),
		"tax_recipient_key": str(opts.get("tax_recipient_key", "")),
		"owner_wallet_key": str(opts.get("owner_wallet_key", owner)),
		"featured_item_id": str(opts.get("featured_item_id", "")),
		"offers": {},
	}
	stalls[sid] = stall
	return {"ok": true, "reason": "", "stall": stall.duplicate(true)}


func get_stall(stall_id: String) -> Dictionary:
	if not stalls.has(stall_id):
		return {}
	return (stalls[stall_id] as Dictionary).duplicate(true)


func open_stall(stall_id: String, actor_id: String, opts: Dictionary = {}) -> Dictionary:
	if not stalls.has(stall_id):
		return {"ok": false, "reason": "stall_not_found"}
	var s: Dictionary = stalls[stall_id]
	if str(s["owner_id"]) != actor_id and not bool(opts.get("is_admin", false)):
		return {"ok": false, "reason": "not_owner"}
	if str(s["owner_id"]).is_empty():
		return {"ok": false, "reason": "stall_vacant"}
	s["open"] = true
	return {"ok": true, "reason": ""}


func close_stall(stall_id: String, actor_id: String, opts: Dictionary = {}) -> Dictionary:
	if not stalls.has(stall_id):
		return {"ok": false, "reason": "stall_not_found"}
	var s: Dictionary = stalls[stall_id]
	if str(s["owner_id"]) != actor_id and not bool(opts.get("is_admin", false)):
		return {"ok": false, "reason": "not_owner"}
	s["open"] = false
	return {"ok": true, "reason": ""}


## Leases a vacant stall to `tenant_id`. Rent > 0 strictly requires a valid
## faction treasury or rent_recipient_key wallet (no burned coins).
func rent_stall(
		stall_id: String,
		tenant_id: String,
		rent_amount: int,
		lease_end_day: int,
		wallets: Dictionary,
		factions: Dictionary = {},
		opts: Dictionary = {}) -> Dictionary:
	if not stalls.has(stall_id):
		return {"ok": false, "reason": "stall_not_found"}
	var s: Dictionary = stalls[stall_id]
	if not str(s["owner_id"]).is_empty():
		return {"ok": false, "reason": "stall_occupied"}
	var tid := tenant_id.strip_edges()
	if tid.is_empty():
		return {"ok": false, "reason": "empty_tenant"}
	if rent_amount < 0:
		return {"ok": false, "reason": "invalid_rent"}
	var recip := {"ok": true, "mode": "", "key": ""}
	if rent_amount > 0:
		if not wallets.has(tid):
			return {"ok": false, "reason": "missing_tenant_wallet"}
		var rkey := str(opts.get("rent_recipient_key", s.get("rent_recipient_key", "")))
		recip = _has_valid_treasury(factions, wallets, str(s["faction_id"]), rkey)
		if not bool(recip["ok"]):
			return {"ok": false, "reason": "missing_rent_recipient"}
		if int(wallets[tid]) < rent_amount:
			return {"ok": false, "reason": "insufficient_funds"}
		wallets[tid] = int(wallets[tid]) - rent_amount
		if str(recip["mode"]) == "faction":
			var f: Dictionary = factions[str(recip["key"])]
			f["treasury"] = int(f["treasury"]) + rent_amount
		else:
			wallets[str(recip["key"])] = int(wallets[str(recip["key"])]) + rent_amount
		var led_to := ("faction:" + str(recip["key"])) if str(recip["mode"]) == "faction" else str(recip["key"])
		_append_ledger(tid, led_to, rent_amount, "stall rent %s" % stall_id)
	s["owner_id"] = tid
	s["owner_wallet_key"] = str(opts.get("owner_wallet_key", tid))
	s["lease_end_day"] = lease_end_day
	s["open"] = true
	return {"ok": true, "reason": "", "stall_id": stall_id, "owner_id": tid, "lease_end_day": lease_end_day}


func renew_lease(
		stall_id: String,
		actor_id: String,
		rent_amount: int,
		add_days: int,
		wallets: Dictionary,
		factions: Dictionary = {},
		opts: Dictionary = {}) -> Dictionary:
	if not stalls.has(stall_id):
		return {"ok": false, "reason": "stall_not_found"}
	var s: Dictionary = stalls[stall_id]
	if str(s["owner_id"]) != actor_id and not bool(opts.get("is_admin", false)):
		return {"ok": false, "reason": "not_owner"}
	if add_days <= 0:
		return {"ok": false, "reason": "invalid_days"}
	if rent_amount < 0:
		return {"ok": false, "reason": "invalid_rent"}
	var payer := str(s.get("owner_wallet_key", actor_id))
	if rent_amount > 0:
		if not wallets.has(payer):
			return {"ok": false, "reason": "missing_tenant_wallet"}
		var rkey := str(opts.get("rent_recipient_key", s.get("rent_recipient_key", "")))
		var recip := _has_valid_treasury(factions, wallets, str(s["faction_id"]), rkey)
		if not bool(recip["ok"]):
			return {"ok": false, "reason": "missing_rent_recipient"}
		if int(wallets[payer]) < rent_amount:
			return {"ok": false, "reason": "insufficient_funds"}
		wallets[payer] = int(wallets[payer]) - rent_amount
		if str(recip["mode"]) == "faction":
			var f: Dictionary = factions[str(recip["key"])]
			f["treasury"] = int(f["treasury"]) + rent_amount
		else:
			wallets[str(recip["key"])] = int(wallets[str(recip["key"])]) + rent_amount
		var led_to := ("faction:" + str(recip["key"])) if str(recip["mode"]) == "faction" else str(recip["key"])
		_append_ledger(payer, led_to, rent_amount, "stall renew %s (+%dd)" % [stall_id, add_days])
	var base_day := maxi(int(s.get("lease_end_day", 0)), int(opts.get("current_day", 0)))
	s["lease_end_day"] = base_day + add_days
	return {"ok": true, "reason": "", "lease_end_day": int(s["lease_end_day"])}


func release_stall(stall_id: String, actor_id: String, opts: Dictionary = {}) -> Dictionary:
	if not stalls.has(stall_id):
		return {"ok": false, "reason": "stall_not_found"}
	var s: Dictionary = stalls[stall_id]
	if str(s["owner_id"]) != actor_id and not bool(opts.get("is_admin", false)):
		return {"ok": false, "reason": "not_owner"}
	var moved := _return_all_stock_to_escrow(s)
	s["owner_id"] = ""
	s["owner_wallet_key"] = ""
	s["open"] = false
	s["lease_end_day"] = -1
	s["featured_item_id"] = ""
	return {"ok": true, "reason": "", "returned_items": moved}


func transfer_stall(
		stall_id: String,
		actor_id: String,
		new_owner_id: String,
		opts: Dictionary = {}) -> Dictionary:
	if not stalls.has(stall_id):
		return {"ok": false, "reason": "stall_not_found"}
	var s: Dictionary = stalls[stall_id]
	if str(s["owner_id"]) != actor_id and not bool(opts.get("is_admin", false)):
		return {"ok": false, "reason": "not_owner"}
	var nid := new_owner_id.strip_edges()
	if nid.is_empty():
		return {"ok": false, "reason": "empty_new_owner"}
	s["owner_id"] = nid
	s["owner_wallet_key"] = str(opts.get("owner_wallet_key", nid))
	return {"ok": true, "reason": "", "owner_id": nid}


## Pure day-clock tick: expires overdue leases and moves remaining stock
## into claimable escrow_items[owner_id] (zero lost or burned items).
func process_lease_expiries(current_day: int) -> Dictionary:
	var expired_ids: Array = []
	var returned_by_owner: Dictionary = {}
	var keys := stalls.keys()
	keys.sort()
	for sid in keys:
		var s: Dictionary = stalls[sid]
		var owner := str(s.get("owner_id", ""))
		var end_day := int(s.get("lease_end_day", -1))
		if owner.is_empty() or end_day < 0 or current_day <= end_day:
			continue
		var moved := _return_all_stock_to_escrow(s)
		if not moved.is_empty():
			returned_by_owner[owner] = moved
		s["owner_id"] = ""
		s["owner_wallet_key"] = ""
		s["open"] = false
		s["lease_end_day"] = -1
		s["featured_item_id"] = ""
		expired_ids.append(str(sid))
	return {"expired_ids": expired_ids, "returned_by_owner": returned_by_owner}


# ---------------------------------------------------------------------------
# Offers, daily caps & rotating featured deal
# ---------------------------------------------------------------------------

func set_offer(
		stall_id: String,
		actor_id: String,
		item_id: String,
		unit_price: int,
		stock: int,
		opts: Dictionary = {}) -> Dictionary:
	if not stalls.has(stall_id):
		return {"ok": false, "reason": "stall_not_found"}
	var s: Dictionary = stalls[stall_id]
	if str(s["owner_id"]) != actor_id and not bool(opts.get("is_admin", false)):
		return {"ok": false, "reason": "not_owner"}
	var iid := item_id.strip_edges()
	if iid.is_empty():
		return {"ok": false, "reason": "empty_item_id"}
	if unit_price < 0:
		return {"ok": false, "reason": "invalid_unit_price"}
	if stock < 0:
		return {"ok": false, "reason": "invalid_stock"}
	var side := str(opts.get("side", "sell")).strip_edges().to_lower()
	if side != "sell" and side != "buy":
		return {"ok": false, "reason": "invalid_side"}
	var per_player_limit := maxi(0, int(opts.get("per_player_limit", 0)))
	var discount_pct := clampi(int(opts.get("discount_pct", 0)), 0, 90)
	var offer := {
		"item_id": iid,
		"label": str(opts.get("label", iid)),
		"side": side,
		"unit_price": unit_price,
		"stock": stock,
		"per_player_limit": per_player_limit,
		"sold_today": int(opts.get("sold_today", 0)),
		"player_counts_today": {},
		"discount_pct": discount_pct,
	}
	(s["offers"] as Dictionary)[iid] = offer
	return {"ok": true, "reason": "", "offer": offer.duplicate(true)}


func remove_offer(
		stall_id: String,
		actor_id: String,
		item_id: String,
		opts: Dictionary = {}) -> Dictionary:
	if not stalls.has(stall_id):
		return {"ok": false, "reason": "stall_not_found"}
	var s: Dictionary = stalls[stall_id]
	if str(s["owner_id"]) != actor_id and not bool(opts.get("is_admin", false)):
		return {"ok": false, "reason": "not_owner"}
	var offers: Dictionary = s["offers"]
	if not offers.has(item_id):
		return {"ok": false, "reason": "offer_not_found"}
	var off: Dictionary = offers[item_id]
	var returned := 0
	if bool(opts.get("return_to_escrow", true)):
		returned = int(off.get("stock", 0))
		if returned > 0:
			_add_escrow_item(str(s["owner_id"]), item_id, returned)
	offers.erase(item_id)
	if str(s.get("featured_item_id", "")) == item_id:
		s["featured_item_id"] = ""
	return {"ok": true, "reason": "", "returned_stock": returned}


func reset_daily_caps() -> void:
	for sid in stalls.keys():
		var offers: Dictionary = (stalls[sid] as Dictionary)["offers"]
		for iid in offers.keys():
			var off: Dictionary = offers[iid]
			off["sold_today"] = 0
			off["player_counts_today"] = {}


func rotate_featured_deal(stall_id: String, day: int) -> String:
	if not stalls.has(stall_id):
		return ""
	var s: Dictionary = stalls[stall_id]
	var keys := (s["offers"] as Dictionary).keys()
	if keys.is_empty():
		s["featured_item_id"] = ""
		return ""
	keys.sort()
	var picked := str(keys[posmod(day, keys.size())])
	s["featured_item_id"] = picked
	return picked


# ---------------------------------------------------------------------------
# Atomic trade execution (market hours, daily caps, uniform tax, no-burn)
# ---------------------------------------------------------------------------

func effective_unit_price(stall: Dictionary, offer: Dictionary) -> int:
	var base := int(offer["unit_price"])
	if str(stall.get("featured_item_id", "")) == str(offer.get("item_id", "")):
		var disc := clampi(int(offer.get("discount_pct", 0)), 0, 90)
		if disc > 0:
			return maxi(0, int((base * (100 - disc)) / 100))
	return base


func trade_at_stall(
		stall_id: String,
		actor_id: String,
		item_id: String,
		qty: int,
		wallets: Dictionary,
		factions: Dictionary = {},
		opts: Dictionary = {}) -> Dictionary:
	if not stalls.has(stall_id):
		return {"ok": false, "reason": "stall_not_found"}
	var s: Dictionary = stalls[stall_id]
	if not bool(s.get("open", false)) or str(s["owner_id"]).is_empty():
		return {"ok": false, "reason": "stall_closed"}
	if not bool(opts.get("ignore_hours", false)) and opts.has("minute_of_day"):
		if not is_market_open(int(opts["minute_of_day"]), int(s["open_minute"]), int(s["close_minute"])):
			return {"ok": false, "reason": "market_closed_hours"}
	if qty <= 0:
		return {"ok": false, "reason": "invalid_qty"}
	var offers: Dictionary = s["offers"]
	if not offers.has(item_id):
		return {"ok": false, "reason": "offer_not_found"}
	var off: Dictionary = offers[item_id]
	var side := str(off["side"])
	var stock := int(off["stock"])
	if side == "sell" and stock < qty:
		return {"ok": false, "reason": "insufficient_stock"}
	var limit := int(off.get("per_player_limit", 0))
	var pcounts: Dictionary = off["player_counts_today"]
	var already := int(pcounts.get(actor_id, 0))
	if limit > 0 and already + qty > limit:
		return {"ok": false, "reason": "daily_limit_exceeded"}

	var owner_wallet := str(s.get("owner_wallet_key", s["owner_id"]))
	if actor_id.is_empty() or not wallets.has(actor_id):
		return {"ok": false, "reason": "missing_actor_wallet"}
	if owner_wallet.is_empty() or not wallets.has(owner_wallet):
		return {"ok": false, "reason": "missing_owner_wallet"}

	var unit := effective_unit_price(s, off)
	var gross := unit * qty
	var gov := str(s["government"])
	var calc := compute_tax(gross, gov)
	if not bool(calc["ok"]):
		return {"ok": false, "reason": str(calc["reason"])}
	var rate := int(calc["rate"])
	var tax := int(calc["tax"])
	var net := int(calc["net"])

	var recip := {"ok": true, "mode": "", "key": ""}
	if tax > 0:
		var tkey := str(opts.get("tax_recipient_key", s.get("tax_recipient_key", "")))
		recip = _has_valid_treasury(factions, wallets, str(s["faction_id"]), tkey)
		if not bool(recip["ok"]):
			return {"ok": false, "reason": "missing_tax_recipient"}

	var payer := actor_id if side == "sell" else owner_wallet
	var payee := owner_wallet if side == "sell" else actor_id
	if int(wallets[payer]) < gross:
		return {"ok": false, "reason": "insufficient_funds"}

	# Commit atomically
	wallets[payer] = int(wallets[payer]) - gross
	wallets[payee] = int(wallets[payee]) + net
	if tax > 0:
		if str(recip["mode"]) == "faction":
			var f: Dictionary = factions[str(recip["key"])]
			f["treasury"] = int(f["treasury"]) + tax
		else:
			wallets[str(recip["key"])] = int(wallets[str(recip["key"])]) + tax
	off["stock"] = (stock - qty) if side == "sell" else (stock + qty)
	off["sold_today"] = int(off["sold_today"]) + qty
	pcounts[actor_id] = already + qty

	var receipt := {
		"receipt_id": _issue_receipt_id(),
		"stall_id": stall_id,
		"market_id": str(s["market_id"]),
		"side": side,
		"item_id": item_id,
		"qty": qty,
		"payer": payer,
		"payee": payee,
		"unit_price": unit,
		"gross": gross,
		"tax_rate": rate,
		"tax": tax,
		"net": net,
		"government": gov,
		"tax_recipient": str(recip["key"]) if tax > 0 else "",
		"tax_mode": str(recip["mode"]) if tax > 0 else "none",
	}
	_append_ledger(payer, payee, net, "stall %s %s x%d (%s)" % [side, item_id, qty, receipt["receipt_id"]])
	if tax > 0:
		var led_to := ("faction:" + str(recip["key"])) if str(recip["mode"]) == "faction" else str(recip["key"])
		_append_ledger(payer, led_to, tax, "tax %s %d%% (%s)" % [gov, rate, receipt["receipt_id"]])
	return {"ok": true, "reason": "", "receipt": receipt}


# ---------------------------------------------------------------------------
# Discovery & controller/KBM UI snapshot
# ---------------------------------------------------------------------------

func list_open_stalls_near(center_xz: Vector2i, radius: int, opts: Dictionary = {}) -> Array:
	var r2 := maxi(0, radius) * maxi(0, radius)
	var check_hours := opts.has("minute_of_day")
	var minute := int(opts.get("minute_of_day", 720))
	var want_market := str(opts.get("market_id", "")).strip_edges()
	var want_item := str(opts.get("item_id", "")).strip_edges()
	var out: Array = []
	for sid in stalls.keys():
		var s: Dictionary = stalls[sid]
		if not bool(s.get("open", false)) or str(s["owner_id"]).is_empty():
			continue
		if check_hours and not is_market_open(minute, int(s["open_minute"]), int(s["close_minute"])):
			continue
		if not want_market.is_empty() and str(s["market_id"]) != want_market:
			continue
		if not want_item.is_empty() and not (s["offers"] as Dictionary).has(want_item):
			continue
		var pos: Vector2i = s["pos"]
		if _dist_sq_xz(pos.x, pos.y, center_xz.x, center_xz.y) > r2:
			continue
		out.append(s.duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa: Vector2i = a["pos"]
		var pb: Vector2i = b["pos"]
		var da := _dist_sq_xz(pa.x, pa.y, center_xz.x, center_xz.y)
		var db := _dist_sq_xz(pb.x, pb.y, center_xz.x, center_xz.y)
		if da != db:
			return da < db
		return str(a["id"]) < str(b["id"])
	)
	return out


func build_stall_ui_snapshot(
		stall_id: String,
		actor_id: String,
		buyer_balance: int = 0,
		minute_of_day: int = 720) -> Dictionary:
	if not stalls.has(stall_id):
		return {"ok": false, "reason": "stall_not_found"}
	var s: Dictionary = stalls[stall_id]
	var gov := str(s["government"])
	var rate := tax_rate_for_government(gov)
	var hours_open := is_market_open(minute_of_day, int(s["open_minute"]), int(s["close_minute"]))
	var is_open_now := bool(s["open"]) and not str(s["owner_id"]).is_empty() and hours_open
	var offers: Dictionary = s["offers"]
	var keys := offers.keys()
	keys.sort()
	var rows: Array = []
	var idx := 0
	for iid in keys:
		var off: Dictionary = offers[iid]
		var price := effective_unit_price(s, off)
		var limit := int(off.get("per_player_limit", 0))
		var used := int((off["player_counts_today"] as Dictionary).get(actor_id, 0))
		var remaining_cap := (limit - used) if limit > 0 else -1
		var featured := str(s.get("featured_item_id", "")) == str(iid)
		var side := str(off["side"])
		var stock := int(off["stock"])
		var can_trade := is_open_now and (limit == 0 or remaining_cap > 0)
		if side == "sell":
			can_trade = can_trade and stock > 0 and buyer_balance >= price
		rows.append({
			"index": idx,
			"item_id": str(off["item_id"]),
			"label": str(off["label"]),
			"side": side,
			"unit_price": price,
			"base_price": int(off["unit_price"]),
			"featured": featured,
			"stock": stock,
			"sold_today": int(off["sold_today"]),
			"remaining_daily_limit": remaining_cap,
			"tax_rate": rate,
			"can_trade": can_trade,
		})
		idx += 1
	return {
		"ok": true,
		"stall_id": str(s["id"]),
		"market_id": str(s["market_id"]),
		"name": str(s["name"]),
		"owner_id": str(s["owner_id"]),
		"faction_id": str(s["faction_id"]),
		"government": gov,
		"tax_rate": rate,
		"is_open_now": is_open_now,
		"market_hours": {"open_minute": int(s["open_minute"]), "close_minute": int(s["close_minute"])},
		"lease_end_day": int(s["lease_end_day"]),
		"featured_item_id": str(s["featured_item_id"]),
		"initial_focus_index": 0 if not rows.is_empty() else -1,
		"controls": {"confirm": "trade", "alt": "inspect", "back": "close"},
		"rows": rows,
	}


# ---------------------------------------------------------------------------
# Hermetic JSON-safe serialization (zero disk I/O)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var list: Array = []
	var keys := stalls.keys()
	keys.sort()
	for sid in keys:
		var s: Dictionary = stalls[sid]
		var pos: Vector2i = s["pos"]
		var offers_out: Array = []
		var okeys := (s["offers"] as Dictionary).keys()
		okeys.sort()
		for iid in okeys:
			offers_out.append(((s["offers"] as Dictionary)[iid] as Dictionary).duplicate(true))
		list.append({
			"id": str(s["id"]),
			"market_id": str(s["market_id"]),
			"owner_id": str(s["owner_id"]),
			"faction_id": str(s["faction_id"]),
			"government": str(s["government"]),
			"pos": [pos.x, pos.y],
			"name": str(s["name"]),
			"open": bool(s["open"]),
			"open_minute": int(s["open_minute"]),
			"close_minute": int(s["close_minute"]),
			"lease_end_day": int(s["lease_end_day"]),
			"rent_recipient_key": str(s["rent_recipient_key"]),
			"tax_recipient_key": str(s["tax_recipient_key"]),
			"owner_wallet_key": str(s["owner_wallet_key"]),
			"featured_item_id": str(s["featured_item_id"]),
			"offers": offers_out,
		})
	return {
		"version": SAVE_VERSION,
		"director_enabled": director_enabled,
		"next_receipt_id": _next_receipt_id,
		"stalls": list,
		"escrow_items": escrow_items.duplicate(true),
		"escrow_coins": escrow_coins.duplicate(true),
		"ledger": ledger.duplicate(true),
	}


func from_dict(data: Dictionary) -> Dictionary:
	var ver := int(data.get("version", -1))
	if ver != SAVE_VERSION:
		return {"ok": false, "loaded": 0, "skipped": 0, "errors": ["unsupported_version:%d" % ver]}
	stalls.clear()
	escrow_items.clear()
	escrow_coins.clear()
	ledger.clear()
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	_next_receipt_id = maxi(1, int(data.get("next_receipt_id", 1)))
	var list_v: Variant = data.get("stalls", [])
	if not (list_v is Array):
		return {"ok": false, "loaded": 0, "skipped": 0, "errors": ["invalid_stalls_list"]}
	var errors: Array = []
	var loaded := 0
	var skipped := 0
	for item_v in list_v:
		if not (item_v is Dictionary):
			skipped += 1
			errors.append("non_dict_stall")
			continue
		var item: Dictionary = item_v
		var pos_v: Variant = item.get("pos", [])
		if not (pos_v is Array) or (pos_v as Array).size() != 2:
			skipped += 1
			errors.append("invalid_pos")
			continue
		var pa: Array = pos_v
		var res := register_stall(
			str(item.get("id", "")),
			str(item.get("market_id", "")),
			str(item.get("owner_id", "")),
			str(item.get("faction_id", "")),
			str(item.get("government", "")),
			Vector2i(int(pa[0]), int(pa[1])),
			{
				"name": str(item.get("name", "")),
				"open": bool(item.get("open", false)),
				"open_minute": int(item.get("open_minute", DEFAULT_OPEN_MINUTE)),
				"close_minute": int(item.get("close_minute", DEFAULT_CLOSE_MINUTE)),
				"lease_end_day": int(item.get("lease_end_day", -1)),
				"rent_recipient_key": str(item.get("rent_recipient_key", "")),
				"tax_recipient_key": str(item.get("tax_recipient_key", "")),
				"owner_wallet_key": str(item.get("owner_wallet_key", "")),
				"featured_item_id": str(item.get("featured_item_id", "")),
			})
		if not bool(res.get("ok", false)):
			skipped += 1
			errors.append(str(res.get("reason", "register_failed")))
			continue
		var sid := str(item.get("id", ""))
		var owner := str(item.get("owner_id", ""))
		var offers_v: Variant = item.get("offers", [])
		if offers_v is Array:
			for ov in offers_v:
				if ov is Dictionary:
					var od: Dictionary = ov
					set_offer(sid, owner, str(od.get("item_id", "")),
						int(od.get("unit_price", 0)), int(od.get("stock", 0)), {
							"label": str(od.get("label", "")),
							"side": str(od.get("side", "sell")),
							"per_player_limit": int(od.get("per_player_limit", 0)),
							"sold_today": int(od.get("sold_today", 0)),
							"discount_pct": int(od.get("discount_pct", 0)),
							"is_admin": true,
						})
					var pcv: Variant = od.get("player_counts_today", {})
					if pcv is Dictionary and (stalls[sid]["offers"] as Dictionary).has(str(od.get("item_id", ""))):
						stalls[sid]["offers"][str(od.get("item_id", ""))]["player_counts_today"] = (pcv as Dictionary).duplicate(true)
		loaded += 1
	if data.get("escrow_items", {}) is Dictionary:
		escrow_items = (data["escrow_items"] as Dictionary).duplicate(true)
	if data.get("escrow_coins", {}) is Dictionary:
		escrow_coins = (data["escrow_coins"] as Dictionary).duplicate(true)
	if data.get("ledger", []) is Array:
		ledger = (data["ledger"] as Array).duplicate(true)
	return {"ok": true, "loaded": loaded, "skipped": skipped, "errors": errors}


# ---------------------------------------------------------------------------
# Selftest (matches gear_systems.gd / site_gen.gd convention)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures: Array = []

	# 1. Exact government tax rates
	var expected_rates = {
		"fascist": 10, "monarchy": 5, "junta": 5, "theocracy": 5,
		"feudal": 5, "technocracy": 5, "republic": 5, "collective": 5,
		"oligarchy": 1, "anarchist": 0, "warband": 0,
		"": 0, "wilderness": 0, "none": 0, "unknown_gov": 0,
	}
	for gov in expected_rates.keys():
		_expect(failures, tax_rate_for_government(str(gov)) == int(expected_rates[gov]),
			"tax_rate(%s) mismatch" % gov)

	# 2. Market hours (normal & wrap-around)
	_expect(failures, is_market_open(360, 360, 1200), "open boundary should be open")
	_expect(failures, not is_market_open(1200, 360, 1200), "close boundary should be closed")
	_expect(failures, not is_market_open(200, 360, 1200), "before open should be closed")
	_expect(failures, is_market_open(1300, 1080, 240) and is_market_open(100, 1080, 240), "wrap-around night market")
	_expect(failures, not is_market_open(600, 1080, 240), "wrap-around daytime closed")

	# 3. Director default OFF & stall registration
	var ms = load("res://scripts/market_stalls.gd").new()
	_expect(failures, not ms.director_enabled, "director_enabled must default OFF")
	var reg = ms.register_stall("stall:1", "market:plaza", "", "Argutus", "monarchy", Vector2i(12, 16), {
		"name": "East Plaza Stall",
	})
	_expect(failures, bool(reg["ok"]), "register_stall should succeed")

	# 4. Rent/lease no-burn guard
	var wallets = {"alice": 100, "bob": 200}
	var no_treasury = ms.rent_stall("stall:1", "alice", 30, 10, wallets, {})
	_expect(failures, not bool(no_treasury["ok"]) and str(no_treasury["reason"]) == "missing_rent_recipient",
		"rent > 0 without valid treasury must fail (no burned money)")
	_expect(failures, int(wallets["alice"]) == 100, "failed rent must not deduct wallet")

	var factions = {"Argutus": {"government": "monarchy", "treasury": 500}}
	var rented = ms.rent_stall("stall:1", "alice", 30, 10, wallets, factions)
	_expect(failures, bool(rented["ok"]), "valid rent should succeed")
	_expect(failures, int(wallets["alice"]) == 70 and int(factions["Argutus"]["treasury"]) == 530,
		"rent must transfer cleanly to treasury")

	# 5. Offers, featured deal, daily caps, market hours, and atomic trade
	_expect(failures, bool(ms.set_offer("stall:1", "alice", "105", 20, 10, {
		"label": "Apple",
		"side": "sell",
		"per_player_limit": 3,
		"discount_pct": 10,
	})["ok"]), "owner set_offer should succeed")
	_expect(failures, ms.rotate_featured_deal("stall:1", 0) == "105", "featured deal rotation mismatch")

	# Closed hours rejected
	var closed_hr = ms.trade_at_stall("stall:1", "bob", "105", 2, wallets, factions, {"minute_of_day": 100})
	_expect(failures, str(closed_hr["reason"]) == "market_closed_hours", "trade outside hours must fail")

	# Valid trade during hours (discounted 20 -> 18, qty 2 => gross 36, 5% tax => 1, net 35)
	var ok_tr = ms.trade_at_stall("stall:1", "bob", "105", 2, wallets, factions, {"minute_of_day": 720})
	_expect(failures, bool(ok_tr["ok"]), "valid trade should succeed")
	_expect(failures, int(ok_tr["receipt"]["gross"]) == 36 and int(ok_tr["receipt"]["tax"]) == 1 and int(ok_tr["receipt"]["net"]) == 35,
		"featured discount + 5% tax receipt mismatch")
	_expect(failures, int(wallets["alice"]) + int(wallets["bob"]) + int(factions["Argutus"]["treasury"]) == 800,
		"total coins must be conserved (no burned money)")

	# Daily per-player cap enforced
	var cap_hit = ms.trade_at_stall("stall:1", "bob", "105", 2, wallets, factions, {"minute_of_day": 720})
	_expect(failures, str(cap_hit["reason"]) == "daily_limit_exceeded", "daily cap must block 4th item")

	# 6. Discovery & UI snapshot
	var near = ms.list_open_stalls_near(Vector2i(10, 16), 10, {"minute_of_day": 720, "item_id": "105"})
	_expect(failures, near.size() == 1, "list_open_stalls_near should return stall:1")
	var snap = ms.build_stall_ui_snapshot("stall:1", "bob", 100, 720)
	_expect(failures, bool(snap["ok"]) and bool(snap["is_open_now"]) and int(snap["initial_focus_index"]) == 0,
		"UI snapshot open/focus mismatch")
	_expect(failures, int(snap["rows"][0]["remaining_daily_limit"]) == 1 and bool(snap["rows"][0]["featured"]),
		"UI snapshot daily limit / featured flag mismatch")

	# 7. Hermetic JSON round-trip
	var saved = ms.to_dict()
	var parsed: Variant = JSON.parse_string(JSON.stringify(saved))
	_expect(failures, parsed is Dictionary, "JSON round-trip must parse as Dictionary")
	if parsed is Dictionary:
		var ms2 = load("res://scripts/market_stalls.gd").new()
		var lr = ms2.from_dict(parsed)
		_expect(failures, bool(lr["ok"]) and int(lr["loaded"]) == 1, "from_dict should restore stall:1")
		_expect(failures, ms2.ledger.size() == ms.ledger.size(), "ledger preserved on round-trip")

	# 8. Lease expiry returns remaining stock to escrow (zero lost items)
	var exp = ms.process_lease_expiries(11)
	_expect(failures, (exp["expired_ids"] as Array).has("stall:1"), "stall:1 should expire after day 10")
	_expect(failures, str(ms.get_stall("stall:1")["owner_id"]).is_empty(), "expired stall should be vacant")
	var claimed = ms.claim_escrow_items("alice")
	_expect(failures, int(claimed.get("105", 0)) == 8, "escrow must return all 8 unsold apples to alice")

	# 9. Wilderness 0% tax works with no treasury
	ms.register_stall("stall:wild", "camp", "carol", "", "wilderness", Vector2i(300, 300))
	ms.set_offer("stall:wild", "carol", "100", 5, 5, {"side": "sell"})
	wallets["carol"] = 0
	var wb = ms.trade_at_stall("stall:wild", "bob", "100", 1, wallets, {}, {"ignore_hours": true})
	_expect(failures, bool(wb["ok"]) and int(wb["receipt"]["tax"]) == 0, "wilderness stall must be untaxed")

	return failures
