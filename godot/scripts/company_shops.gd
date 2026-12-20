class_name CompanyShops
extends RefCounted
## Company shopfronts & listings (Lane 1: Argutus in-world depth):
## standalone, main.gd-free module on branch contrib/gemini/company-shops.
## Nothing here is wired into the live game yet; Gord integrates via the exact
## hooks documented in docs/COMPANY_SHOPS.md.
##
## Conventions matched to the repo (main @ f7bb93a / v0.23.18):
## - Coordinates: world-block Vector2i(x, z) matching SiteGen and ClaimProtection.
## - Government strings & tax rates: verbatim match to ArgutusSystems.TAX_RATES
##   and docs/DESIGN.md (wilderness untaxed; zero burned money).
## - Ledger entries: {"from": String, "to": String, "amount": int, "reason": String}
##   matching ArgutusSystems.ledger.
## - Director: auto-run default OFF (director_enabled := false).
## - Item IDs: stored as canonical String keys (e.g. "105" for ITEM_APPLE or
##   "argutus:apple") so JSON save/load round-trips stay lossless.
## - Selftest: static func selftest() -> Array returning failure strings ([] = pass).

const SAVE_VERSION := 1
const DIRECTOR_DEFAULT_ENABLED := false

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

## Shop records keyed by shop_id (String -> Dictionary).
var shops: Dictionary = {}

## Append-only transaction ledger matching ArgutusSystems.ledger format.
var ledger: Array = []

## Deterministic receipt counter.
var _next_receipt_id: int = 1

## Opt-in AI Director auto-run toggle. Default OFF.
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED


# ---------------------------------------------------------------------------
# Government tax rates & pure integer currency helpers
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
	return {
		"ok": true,
		"reason": "",
		"rate": rate,
		"tax": tax,
		"net": gross - tax,
	}


static func _dist_sq_xz(ax: int, az: int, bx: int, bz: int) -> int:
	var dx := ax - bx
	var dz := az - bz
	return dx * dx + dz * dz


static func _has_valid_treasury(
		factions: Dictionary,
		wallets: Dictionary,
		faction_id: String,
		tax_recipient_key: String) -> Dictionary:
	if not faction_id.is_empty() and factions.has(faction_id):
		var f: Dictionary = factions[faction_id]
		if f.has("treasury"):
			return {"ok": true, "mode": "faction", "key": faction_id}
	if not tax_recipient_key.is_empty() and wallets.has(tax_recipient_key):
		return {"ok": true, "mode": "wallet", "key": tax_recipient_key}
	return {"ok": false, "mode": "", "key": ""}


func _append_ledger(from_key: String, to_key: String, amount: int, reason: String) -> void:
	ledger.append({
		"from": from_key,
		"to": to_key,
		"amount": amount,
		"reason": reason,
	})


func _issue_receipt_id() -> String:
	var rid := "rcpt:%d" % _next_receipt_id
	_next_receipt_id += 1
	return rid


# ---------------------------------------------------------------------------
# Company shop CRUD
# ---------------------------------------------------------------------------

func create_shop(
		shop_id: String,
		company_id: String,
		owner_id: String,
		faction_id: String,
		government: String,
		pos: Vector2i,
		opts: Dictionary = {}) -> Dictionary:
	var sid := shop_id.strip_edges()
	var cid := company_id.strip_edges()
	var oid := owner_id.strip_edges()
	var fid := faction_id.strip_edges()
	var gov := government.strip_edges().to_lower()
	if sid.is_empty():
		return {"ok": false, "reason": "empty_shop_id"}
	if shops.has(sid):
		return {"ok": false, "reason": "duplicate_shop_id"}
	if cid.is_empty():
		return {"ok": false, "reason": "empty_company_id"}
	if oid.is_empty():
		return {"ok": false, "reason": "empty_owner_id"}
	var shop := {
		"id": sid,
		"company_id": cid,
		"owner_id": oid,
		"faction_id": fid,
		"government": gov,
		"pos": pos,
		"name": str(opts.get("name", "%s Shop" % cid)),
		"open": bool(opts.get("open", true)),
		"treasury_key": str(opts.get("treasury_key", "company:" + cid)),
		"tax_recipient_key": str(opts.get("tax_recipient_key", "")),
		"listings": {},
		"created_at": int(opts.get("created_at", 0)),
	}
	shops[sid] = shop
	return {"ok": true, "reason": "", "shop": shop.duplicate(true)}


func get_shop(shop_id: String) -> Dictionary:
	if not shops.has(shop_id):
		return {}
	return (shops[shop_id] as Dictionary).duplicate(true)


func close_shop(shop_id: String, actor_id: String, opts: Dictionary = {}) -> Dictionary:
	if not shops.has(shop_id):
		return {"ok": false, "reason": "shop_not_found"}
	var shop: Dictionary = shops[shop_id]
	var is_admin := bool(opts.get("is_admin", false))
	if str(shop["owner_id"]) != actor_id and not is_admin:
		return {"ok": false, "reason": "not_owner"}
	if bool(opts.get("remove", false)):
		shops.erase(shop_id)
		return {"ok": true, "reason": "", "shop_id": shop_id, "removed": true}
	shop["open"] = false
	return {"ok": true, "reason": "", "shop_id": shop_id, "removed": false}


# ---------------------------------------------------------------------------
# Listing management
# ---------------------------------------------------------------------------

func set_listing(
		shop_id: String,
		actor_id: String,
		item_id: String,
		unit_price: int,
		stock: int,
		opts: Dictionary = {}) -> Dictionary:
	if not shops.has(shop_id):
		return {"ok": false, "reason": "shop_not_found"}
	var shop: Dictionary = shops[shop_id]
	var is_admin := bool(opts.get("is_admin", false))
	if str(shop["owner_id"]) != actor_id and not is_admin:
		return {"ok": false, "reason": "not_owner"}
	var iid := item_id.strip_edges()
	if iid.is_empty():
		return {"ok": false, "reason": "empty_item_id"}
	if unit_price < 0:
		return {"ok": false, "reason": "invalid_unit_price"}
	if stock < 0:
		return {"ok": false, "reason": "invalid_stock"}
	var buy_price := int(opts.get("buy_price", -1))
	if buy_price < -1:
		return {"ok": false, "reason": "invalid_buy_price"}
	var max_stock := int(opts.get("max_stock", maxi(stock, 64)))
	if max_stock < 0:
		return {"ok": false, "reason": "invalid_max_stock"}
	if stock > max_stock:
		return {"ok": false, "reason": "stock_exceeds_max"}
	var listing := {
		"item_id": iid,
		"label": str(opts.get("label", iid)),
		"unit_price": unit_price,
		"buy_price": buy_price,
		"stock": stock,
		"max_stock": max_stock,
	}
	(shop["listings"] as Dictionary)[iid] = listing
	return {"ok": true, "reason": "", "listing": listing.duplicate(true)}


func remove_listing(
		shop_id: String,
		actor_id: String,
		item_id: String,
		opts: Dictionary = {}) -> Dictionary:
	if not shops.has(shop_id):
		return {"ok": false, "reason": "shop_not_found"}
	var shop: Dictionary = shops[shop_id]
	var is_admin := bool(opts.get("is_admin", false))
	if str(shop["owner_id"]) != actor_id and not is_admin:
		return {"ok": false, "reason": "not_owner"}
	var listings: Dictionary = shop["listings"]
	if not listings.has(item_id):
		return {"ok": false, "reason": "listing_not_found"}
	listings.erase(item_id)
	return {"ok": true, "reason": "", "item_id": item_id}


# ---------------------------------------------------------------------------
# Atomic buy & sell-to-shop transactions (no burned money)
# ---------------------------------------------------------------------------

## Player buys `qty` of `item_id` from `shop_id`.
## Mutates `wallets`, `factions` (if faction treasury mode), shop listing stock,
## and `ledger` ONLY after every precondition passes (including valid tax recipient
## whenever tax > 0 so zero coins are ever burned).
func buy_from_shop(
		shop_id: String,
		buyer_id: String,
		item_id: String,
		qty: int,
		wallets: Dictionary,
		factions: Dictionary = {},
		opts: Dictionary = {}) -> Dictionary:
	if not shops.has(shop_id):
		return {"ok": false, "reason": "shop_not_found"}
	var shop: Dictionary = shops[shop_id]
	if not bool(shop.get("open", false)):
		return {"ok": false, "reason": "shop_closed"}
	if qty <= 0:
		return {"ok": false, "reason": "invalid_qty"}
	var listings: Dictionary = shop["listings"]
	if not listings.has(item_id):
		return {"ok": false, "reason": "listing_not_found"}
	var listing: Dictionary = listings[item_id]
	var stock := int(listing["stock"])
	if stock < qty:
		return {"ok": false, "reason": "insufficient_stock"}
	if buyer_id.is_empty() or not wallets.has(buyer_id):
		return {"ok": false, "reason": "missing_buyer"}
	var seller_key := str(opts.get("seller_key", shop["treasury_key"]))
	if seller_key.is_empty() or not wallets.has(seller_key):
		return {"ok": false, "reason": "missing_seller_treasury"}

	var gross := int(listing["unit_price"]) * qty
	var gov := str(shop["government"])
	var calc := compute_tax(gross, gov)
	if not bool(calc["ok"]):
		return {"ok": false, "reason": str(calc["reason"])}
	var rate := int(calc["rate"])
	var tax := int(calc["tax"])
	var net := int(calc["net"])

	var recip := {"ok": true, "mode": "", "key": ""}
	if tax > 0:
		var faction_id := str(shop["faction_id"])
		var recip_key := str(opts.get("tax_recipient_key", shop.get("tax_recipient_key", "")))
		recip = _has_valid_treasury(factions, wallets, faction_id, recip_key)
		if not bool(recip["ok"]):
			return {"ok": false, "reason": "missing_tax_recipient"}

	var buyer_bal := int(wallets[buyer_id])
	if buyer_bal < gross:
		return {"ok": false, "reason": "insufficient_funds"}

	# Commit atomically
	wallets[buyer_id] = buyer_bal - gross
	wallets[seller_key] = int(wallets[seller_key]) + net
	if tax > 0:
		if str(recip["mode"]) == "faction":
			var f: Dictionary = factions[str(recip["key"])]
			f["treasury"] = int(f["treasury"]) + tax
		else:
			wallets[str(recip["key"])] = int(wallets[str(recip["key"])]) + tax
	listing["stock"] = stock - qty

	var receipt := {
		"receipt_id": _issue_receipt_id(),
		"kind": "buy",
		"shop_id": shop_id,
		"company_id": str(shop["company_id"]),
		"faction_id": str(shop["faction_id"]),
		"government": gov,
		"item_id": item_id,
		"qty": qty,
		"buyer": buyer_id,
		"seller": seller_key,
		"gross": gross,
		"tax_rate": rate,
		"tax": tax,
		"net": net,
		"tax_recipient": str(recip["key"]) if tax > 0 else "",
		"tax_mode": str(recip["mode"]) if tax > 0 else "none",
	}
	_append_ledger(buyer_id, seller_key, net, "shop buy %s x%d (%s)" % [item_id, qty, receipt["receipt_id"]])
	if tax > 0:
		var led_to := ("faction:" + str(recip["key"])) if str(recip["mode"]) == "faction" else str(recip["key"])
		_append_ledger(buyer_id, led_to, tax, "tax %s %d%% (%s)" % [gov, rate, receipt["receipt_id"]])
	return {"ok": true, "reason": "", "receipt": receipt}


## Player sells `qty` of `item_id` back to `shop_id` (only when listing buy_price >= 0).
func sell_to_shop(
		shop_id: String,
		seller_id: String,
		item_id: String,
		qty: int,
		wallets: Dictionary,
		factions: Dictionary = {},
		opts: Dictionary = {}) -> Dictionary:
	if not shops.has(shop_id):
		return {"ok": false, "reason": "shop_not_found"}
	var shop: Dictionary = shops[shop_id]
	if not bool(shop.get("open", false)):
		return {"ok": false, "reason": "shop_closed"}
	if qty <= 0:
		return {"ok": false, "reason": "invalid_qty"}
	var listings: Dictionary = shop["listings"]
	if not listings.has(item_id):
		return {"ok": false, "reason": "listing_not_found"}
	var listing: Dictionary = listings[item_id]
	var buy_price := int(listing.get("buy_price", -1))
	if buy_price < 0:
		return {"ok": false, "reason": "buyback_disabled"}
	var stock := int(listing["stock"])
	var max_stock := int(listing["max_stock"])
	if stock + qty > max_stock:
		return {"ok": false, "reason": "stock_cap_reached"}
	if seller_id.is_empty() or not wallets.has(seller_id):
		return {"ok": false, "reason": "missing_seller"}
	var buyer_key := str(opts.get("buyer_key", shop["treasury_key"]))
	if buyer_key.is_empty() or not wallets.has(buyer_key):
		return {"ok": false, "reason": "missing_shop_treasury"}

	var gross := buy_price * qty
	var gov := str(shop["government"])
	var calc := compute_tax(gross, gov)
	if not bool(calc["ok"]):
		return {"ok": false, "reason": str(calc["reason"])}
	var rate := int(calc["rate"])
	var tax := int(calc["tax"])
	var net := int(calc["net"])

	var recip := {"ok": true, "mode": "", "key": ""}
	if tax > 0:
		var faction_id := str(shop["faction_id"])
		var recip_key := str(opts.get("tax_recipient_key", shop.get("tax_recipient_key", "")))
		recip = _has_valid_treasury(factions, wallets, faction_id, recip_key)
		if not bool(recip["ok"]):
			return {"ok": false, "reason": "missing_tax_recipient"}

	var shop_bal := int(wallets[buyer_key])
	if shop_bal < gross:
		return {"ok": false, "reason": "insufficient_shop_funds"}

	# Commit atomically
	wallets[buyer_key] = shop_bal - gross
	wallets[seller_id] = int(wallets[seller_id]) + net
	if tax > 0:
		if str(recip["mode"]) == "faction":
			var f: Dictionary = factions[str(recip["key"])]
			f["treasury"] = int(f["treasury"]) + tax
		else:
			wallets[str(recip["key"])] = int(wallets[str(recip["key"])]) + tax
	listing["stock"] = stock + qty

	var receipt := {
		"receipt_id": _issue_receipt_id(),
		"kind": "sell",
		"shop_id": shop_id,
		"company_id": str(shop["company_id"]),
		"faction_id": str(shop["faction_id"]),
		"government": gov,
		"item_id": item_id,
		"qty": qty,
		"buyer": buyer_key,
		"seller": seller_id,
		"gross": gross,
		"tax_rate": rate,
		"tax": tax,
		"net": net,
		"tax_recipient": str(recip["key"]) if tax > 0 else "",
		"tax_mode": str(recip["mode"]) if tax > 0 else "none",
	}
	_append_ledger(buyer_key, seller_id, net, "shop sell %s x%d (%s)" % [item_id, qty, receipt["receipt_id"]])
	if tax > 0:
		var led_to := ("faction:" + str(recip["key"])) if str(recip["mode"]) == "faction" else str(recip["key"])
		_append_ledger(buyer_key, led_to, tax, "tax %s %d%% (%s)" % [gov, rate, receipt["receipt_id"]])
	return {"ok": true, "reason": "", "receipt": receipt}


# ---------------------------------------------------------------------------
# Shop discovery & controller/KBM-friendly UI snapshot
# ---------------------------------------------------------------------------

func find_shops(filter: Dictionary = {}) -> Array:
	var has_pos := filter.has("center_xz") and filter.has("radius")
	var center: Vector2i = filter.get("center_xz", Vector2i.ZERO)
	var radius := int(filter.get("radius", 0))
	var r2 := radius * radius
	var want_faction := str(filter.get("faction_id", "")).strip_edges()
	var want_company := str(filter.get("company_id", "")).strip_edges()
	var want_item := str(filter.get("item_id", "")).strip_edges()
	var open_only := bool(filter.get("open_only", true))

	var out: Array = []
	for sid in shops.keys():
		var s: Dictionary = shops[sid]
		if open_only and not bool(s.get("open", false)):
			continue
		if not want_faction.is_empty() and str(s["faction_id"]) != want_faction:
			continue
		if not want_company.is_empty() and str(s["company_id"]) != want_company:
			continue
		if not want_item.is_empty() and not (s["listings"] as Dictionary).has(want_item):
			continue
		var pos: Vector2i = s["pos"]
		if has_pos and _dist_sq_xz(pos.x, pos.y, center.x, center.y) > r2:
			continue
		out.append(s.duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if has_pos:
			var pa: Vector2i = a["pos"]
			var pb: Vector2i = b["pos"]
			var da := _dist_sq_xz(pa.x, pa.y, center.x, center.y)
			var db := _dist_sq_xz(pb.x, pb.y, center.x, center.y)
			if da != db:
				return da < db
		return str(a["id"]) < str(b["id"])
	)
	return out


## Builds a compact, ordered UI model suited for both controller D-pad/face
## buttons and KBM navigation (no mouse-only assumptions).
func build_shop_ui_snapshot(shop_id: String, buyer_balance: int = 0) -> Dictionary:
	if not shops.has(shop_id):
		return {"ok": false, "reason": "shop_not_found"}
	var s: Dictionary = shops[shop_id]
	var gov := str(s["government"])
	var rate := tax_rate_for_government(gov)
	var listings: Dictionary = s["listings"]
	var keys := listings.keys()
	keys.sort()
	var rows: Array = []
	var idx := 0
	for iid in keys:
		var l: Dictionary = listings[iid]
		var price := int(l["unit_price"])
		var buy_price := int(l["buy_price"])
		var stock := int(l["stock"])
		var max_stock := int(l["max_stock"])
		rows.append({
			"index": idx,
			"item_id": str(l["item_id"]),
			"label": str(l["label"]),
			"unit_price": price,
			"buy_price": buy_price,
			"stock": stock,
			"max_stock": max_stock,
			"tax_rate": rate,
			"can_buy": bool(s["open"]) and stock > 0 and buyer_balance >= price,
			"can_sell": bool(s["open"]) and buy_price >= 0 and stock < max_stock,
		})
		idx += 1
	return {
		"ok": true,
		"shop_id": str(s["id"]),
		"name": str(s["name"]),
		"company_id": str(s["company_id"]),
		"faction_id": str(s["faction_id"]),
		"government": gov,
		"tax_rate": rate,
		"open": bool(s["open"]),
		"pos": s["pos"],
		"initial_focus_index": 0 if not rows.is_empty() else -1,
		"controls": {
			"confirm": "buy",
			"alt": "sell",
			"back": "close",
		},
		"rows": rows,
	}


# ---------------------------------------------------------------------------
# Hermetic JSON-safe serialization (zero disk I/O)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var shop_list: Array = []
	var keys := shops.keys()
	keys.sort()
	for sid in keys:
		var s: Dictionary = shops[sid]
		var pos: Vector2i = s["pos"]
		var list_out: Array = []
		var lkeys := (s["listings"] as Dictionary).keys()
		lkeys.sort()
		for iid in lkeys:
			list_out.append(((s["listings"] as Dictionary)[iid] as Dictionary).duplicate(true))
		shop_list.append({
			"id": str(s["id"]),
			"company_id": str(s["company_id"]),
			"owner_id": str(s["owner_id"]),
			"faction_id": str(s["faction_id"]),
			"government": str(s["government"]),
			"pos": [pos.x, pos.y],
			"name": str(s["name"]),
			"open": bool(s["open"]),
			"treasury_key": str(s["treasury_key"]),
			"tax_recipient_key": str(s["tax_recipient_key"]),
			"created_at": int(s["created_at"]),
			"listings": list_out,
		})
	return {
		"version": SAVE_VERSION,
		"director_enabled": director_enabled,
		"next_receipt_id": _next_receipt_id,
		"shops": shop_list,
		"ledger": ledger.duplicate(true),
	}


func from_dict(data: Dictionary) -> Dictionary:
	var ver := int(data.get("version", -1))
	if ver != SAVE_VERSION:
		return {"ok": false, "loaded": 0, "skipped": 0, "errors": ["unsupported_version:%d" % ver]}
	shops.clear()
	ledger.clear()
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	_next_receipt_id = maxi(1, int(data.get("next_receipt_id", 1)))
	var errors: Array = []
	var loaded := 0
	var skipped := 0
	var shop_list_v: Variant = data.get("shops", [])
	if not (shop_list_v is Array):
		return {"ok": false, "loaded": 0, "skipped": 0, "errors": ["invalid_shops_list"]}
	for item_v in shop_list_v:
		if not (item_v is Dictionary):
			skipped += 1
			errors.append("non_dict_shop")
			continue
		var item: Dictionary = item_v
		var pos_v: Variant = item.get("pos", [])
		if not (pos_v is Array) or (pos_v as Array).size() != 2:
			skipped += 1
			errors.append("invalid_pos")
			continue
		var pa: Array = pos_v
		var res := create_shop(
			str(item.get("id", "")),
			str(item.get("company_id", "")),
			str(item.get("owner_id", "")),
			str(item.get("faction_id", "")),
			str(item.get("government", "")),
			Vector2i(int(pa[0]), int(pa[1])),
			{
				"name": str(item.get("name", "")),
				"open": bool(item.get("open", true)),
				"treasury_key": str(item.get("treasury_key", "")),
				"tax_recipient_key": str(item.get("tax_recipient_key", "")),
				"created_at": int(item.get("created_at", 0)),
			})
		if not bool(res.get("ok", false)):
			skipped += 1
			errors.append(str(res.get("reason", "create_failed")))
			continue
		var sid := str(item.get("id", ""))
		var owner := str(item.get("owner_id", ""))
		var listings_v: Variant = item.get("listings", [])
		if listings_v is Array:
			for lv in listings_v:
				if lv is Dictionary:
					var ld: Dictionary = lv
					set_listing(sid, owner, str(ld.get("item_id", "")),
						int(ld.get("unit_price", 0)), int(ld.get("stock", 0)), {
							"label": str(ld.get("label", "")),
							"buy_price": int(ld.get("buy_price", -1)),
							"max_stock": int(ld.get("max_stock", 64)),
						})
		loaded += 1
	var led_v: Variant = data.get("ledger", [])
	if led_v is Array:
		ledger = (led_v as Array).duplicate(true)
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
		"": 0,
		"wilderness": 0,
		"none": 0,
		"MONARCHY": 5,
		"unknown_gov": 0,
	}
	for gov in expected_rates.keys():
		var got = tax_rate_for_government(str(gov))
		_expect(failures, got == int(expected_rates[gov]),
			"tax_rate(%s) expected %d got %d" % [gov, int(expected_rates[gov]), got])

	# 2. Director default OFF
	var cs = load("res://scripts/company_shops.gd").new()
	_expect(failures, not cs.director_enabled, "director_enabled must default OFF")

	# 3. Shop CRUD & validation
	var r1 = cs.create_shop("shop:ironworks", "Ironworks", "alice", "Argutus", "monarchy", Vector2i(20, 30), {
		"name": "Ironworks Stall",
		"created_at": 100,
	})
	_expect(failures, bool(r1["ok"]), "create_shop should succeed")
	_expect(failures, not bool(cs.create_shop("shop:ironworks", "Ironworks", "alice", "Argutus", "monarchy", Vector2i(20, 30))["ok"]),
		"duplicate shop_id must be rejected")
	_expect(failures, not bool(cs.create_shop("", "Ironworks", "alice", "Argutus", "monarchy", Vector2i(0, 0))["ok"]),
		"empty shop_id must be rejected")

	# 4. Listing management & validation
	_expect(failures, bool(cs.set_listing("shop:ironworks", "alice", "105", 20, 10, {
		"label": "Apple",
		"buy_price": 10,
		"max_stock": 20,
	})["ok"]), "owner set_listing should succeed")
	_expect(failures, not bool(cs.set_listing("shop:ironworks", "bob", "105", 5, 10)["ok"]),
		"non-owner set_listing must be rejected")
	_expect(failures, not bool(cs.set_listing("shop:ironworks", "alice", "107", -1, 5)["ok"]),
		"negative price must be rejected")
	_expect(failures, not bool(cs.set_listing("shop:ironworks", "alice", "107", 5, 30, {"max_stock": 20})["ok"]),
		"stock > max_stock must be rejected")

	# 5. Atomic buy + no-burn treasury guard
	var wallets = {"buyer": 200, "company:Ironworks": 50}
	var empty_factions = {}
	var bad_tax = cs.buy_from_shop("shop:ironworks", "buyer", "105", 2, wallets, empty_factions)
	_expect(failures, not bool(bad_tax["ok"]) and str(bad_tax["reason"]) == "missing_tax_recipient",
		"tax > 0 with missing faction treasury must fail (no burned money)")
	_expect(failures, int(wallets["buyer"]) == 200 and int(wallets["company:Ironworks"]) == 50,
		"failed buy must not mutate wallets")

	var factions = {"Argutus": {"government": "monarchy", "treasury": 1000}}
	var ok_buy = cs.buy_from_shop("shop:ironworks", "buyer", "105", 5, wallets, factions)
	_expect(failures, bool(ok_buy["ok"]), "valid buy should succeed")
	_expect(failures, int(ok_buy["receipt"]["gross"]) == 100 and int(ok_buy["receipt"]["tax"]) == 5 and int(ok_buy["receipt"]["net"]) == 95,
		"monarchy 5% tax receipt mismatch on gross 100")
	_expect(failures, int(wallets["buyer"]) + int(wallets["company:Ironworks"]) + int(factions["Argutus"]["treasury"]) == 1250,
		"total coins must be conserved on buy (no burned money)")
	_expect(failures, int(cs.get_shop("shop:ironworks")["listings"]["105"]["stock"]) == 5,
		"stock should decrement from 10 to 5")

	# Insufficient stock / funds
	_expect(failures, str(cs.buy_from_shop("shop:ironworks", "buyer", "105", 99, wallets, factions)["reason"]) == "insufficient_stock",
		"oversized buy should fail with insufficient_stock")
	wallets["poor"] = 1
	_expect(failures, str(cs.buy_from_shop("shop:ironworks", "poor", "105", 1, wallets, factions)["reason"]) == "insufficient_funds",
		"poor buyer should fail with insufficient_funds")

	# 6. Sell-to-shop (buy-back) with money conservation
	var ok_sell = cs.sell_to_shop("shop:ironworks", "buyer", "105", 2, wallets, factions)
	_expect(failures, bool(ok_sell["ok"]), "valid sell_to_shop should succeed")
	_expect(failures, int(ok_sell["receipt"]["gross"]) == 20 and int(ok_sell["receipt"]["tax"]) == 1 and int(ok_sell["receipt"]["net"]) == 19,
		"sell_to_shop 5% tax receipt mismatch on gross 20")
	_expect(failures, int(wallets["buyer"]) + int(wallets["company:Ironworks"]) + int(factions["Argutus"]["treasury"]) + int(wallets["poor"]) == 1251,
		"total coins must be conserved on sell (no burned money)")
	_expect(failures, int(cs.get_shop("shop:ironworks")["listings"]["105"]["stock"]) == 7,
		"stock should increment from 5 to 7")

	# Wilderness 0% tax shop works without any faction treasury
	cs.create_shop("shop:camp", "Nomads", "carol", "", "wilderness", Vector2i(500, 500))
	cs.set_listing("shop:camp", "carol", "100", 10, 5)
	wallets["company:Nomads"] = 0
	var wild_buy = cs.buy_from_shop("shop:camp", "buyer", "100", 1, wallets, {})
	_expect(failures, bool(wild_buy["ok"]) and int(wild_buy["receipt"]["tax"]) == 0,
		"wilderness shop must be untaxed and succeed without treasury")

	# 7. Discovery & controller/KBM UI snapshot
	var near = cs.find_shops({"center_xz": Vector2i(22, 30), "radius": 10, "item_id": "105"})
	_expect(failures, near.size() == 1 and str(near[0]["id"]) == "shop:ironworks",
		"find_shops spatial/item filter mismatch")
	var snap = cs.build_shop_ui_snapshot("shop:ironworks", 50)
	_expect(failures, bool(snap["ok"]) and int(snap["initial_focus_index"]) == 0 and (snap["rows"] as Array).size() == 1,
		"build_shop_ui_snapshot shape mismatch")
	_expect(failures, bool(snap["rows"][0]["can_buy"]) and bool(snap["rows"][0]["can_sell"]),
		"snapshot row flags should allow buy and sell")

	# 8. Hermetic JSON round-trip
	var saved = cs.to_dict()
	var parsed: Variant = JSON.parse_string(JSON.stringify(saved))
	_expect(failures, parsed is Dictionary, "JSON round-trip must parse as Dictionary")
	if parsed is Dictionary:
		var cs2 = load("res://scripts/company_shops.gd").new()
		var lres = cs2.from_dict(parsed)
		_expect(failures, bool(lres["ok"]) and int(lres["loaded"]) == 2 and int(lres["skipped"]) == 0,
			"from_dict should restore both shops cleanly")
		_expect(failures, cs2.ledger.size() == cs.ledger.size(), "ledger count preserved across round-trip")
		_expect(failures, int(cs2.get_shop("shop:ironworks")["listings"]["105"]["stock"]) == 7,
			"listing stock preserved across round-trip")

	# 9. Close shop blocks trades
	_expect(failures, not bool(cs.close_shop("shop:ironworks", "bob")["ok"]), "non-owner cannot close shop")
	_expect(failures, bool(cs.close_shop("shop:ironworks", "alice")["ok"]), "owner closes shop")
	_expect(failures, str(cs.buy_from_shop("shop:ironworks", "buyer", "105", 1, wallets, factions)["reason"]) == "shop_closed",
		"closed shop must reject buys")

	return failures
