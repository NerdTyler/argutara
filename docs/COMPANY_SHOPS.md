# Company Shops Integration Guide (`godot/scripts/company_shops.gd`)

Standalone module for Lane 1 ("Argutus in-world depth") — `docs/QUEUE.md` gap:

> *"Company shopfronts + market-stall stock/prices"*

Branch: `contrib/gemini/company-shops` (base: `main` @ `f7bb93a`, `v0.23.18`). Status: **module-level complete; NOT wired into `godot/scripts/main.gd`** (integrator's file).

## Exact Wiring Points for Gord (`godot/scripts/main.gd`)

Line numbers reference `main` @ `f7bb93a` (16,585 lines).

### 1. Preload & instance (near lines 30–37, or beside `Systems` at line 380–381)

```gdscript
const CompanyShops := preload("res://scripts/company_shops.gd")
var company_shops := CompanyShops.new()
```

### 2. Shop creation hook (optional `ClaimProtection` check)

When a player/company founds a shopfront (e.g., `/shop create` or placing a shop stall):

```gdscript
var pos := Vector2i(int(player_pos.x), int(player_pos.z))
# Optional claim check if ClaimProtection is wired:
# if not claim_protection.can_place(actor_id, pos.x, int(player_pos.y), pos.y, {"sites": sites}):
#     return
var res := company_shops.create_shop(
	shop_id, company_id, actor_id, faction_id, gov, pos, {"name": shop_name})
```

Ensure `systems.wallet` has an entry for `"company:" + company_id` (matching `ArgutusSystems.found_company` convention) before enabling trades.

### 3. Purchase & sell-to-shop hooks

Reuse `systems.wallet` and `systems.factions` directly:

```gdscript
# Buy from shop
var res := company_shops.buy_from_shop(
	shop_id, buyer_id, str(item_id), qty, systems.wallet, systems.factions)
if bool(res["ok"]):
	# Grant qty of item_id to buyer inventory; optionally mirror receipt to systems.ledger
	pass

# Sell back to shop (when listing buy_price >= 0)
var sres := company_shops.sell_to_shop(
	shop_id, seller_id, str(item_id), qty, systems.wallet, systems.factions)
```

**No-burn guarantee:** unlike `ArgutusSystems.taxed_purchase`, `buy_from_shop` and `sell_to_shop` reject any `tax > 0` transaction when neither `factions[faction_id]["treasury"]` nor a valid `tax_recipient_key` wallet exists. Zero coins are ever silently dropped.

### 4. Item ID convention

`main.gd` stores item IDs as integers (`ITEM_STICK := 100`, `ITEM_APPLE := 105`, etc.) and mod slugs as `"argutus:<slug>"`. `CompanyShops` stores `item_id` as a canonical `String` (e.g., `"105"` or `"argutus:apple"`) so JSON save/load stays lossless. Pass `str(item_id)` and `ITEM_NAMES.get(item_id, "")` as `label`.

### 5. Save / load (`save_world` line 11521, `load_world` line 11747)

`ArgutusSystems` currently has no save/load wiring in `main.gd`. When adding persistence:

```gdscript
# Save:
payload["company_shops"] = company_shops.to_dict()
# Load:
if payload.has("company_shops"):
	company_shops.from_dict(payload["company_shops"])
```

### 6. UI snapshot (controller + KBM parity)

```gdscript
var snap := company_shops.build_shop_ui_snapshot(shop_id, int(systems.wallet.get(actor_id, 0)))
```

`snap["rows"]` is stably sorted with `index`, `item_id`, `label`, `unit_price`, `buy_price`, `stock`, `max_stock`, `tax_rate`, `can_buy`, and `can_sell`. `initial_focus_index` supports explicit initial focus (`UI-11`), and `controls` maps confirm → buy, alt → sell, back → close.

### 7. Register `selftest()` in `sys_selftest()` (lines 15993–16007)

Add directly after `ModCreator.selftest()` (line 16006):

```gdscript
	failures.append_array(CompanyShops.selftest())
```

## Design Rulings Checklist

* Uniform tax by government type (`fascist` 10%; `monarchy`/`junta`/`theocracy`/`feudal`/`technocracy`/`republic`/`collective` 5%; `oligarchy` 1%; `anarchist`/`warband`/wilderness 0%).
* No burned money (strict treasury recipient guard).
* Director auto-run default OFF (`director_enabled := false`).
* Infinite map (`Vector2i(x, z)` coordinates, no map bounds).
* MIT / clean-room only; no Minecraft/DokuCraft references; no boss work.
* `godot/scripts/main.gd` untouched.