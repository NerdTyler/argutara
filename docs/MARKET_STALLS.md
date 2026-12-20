# Market Stalls Integration Guide (`godot/scripts/market_stalls.gd`)

Standalone module for Lane 1 ("Argutus in-world depth") — `docs/QUEUE.md` gap:

> *"Company shopfronts + market-stall stock/prices"*

Branch: `contrib/gemini/market-stalls` (base: `main` @ `f7bb93a`, `v0.23.18`). Status: **module-level complete; NOT wired into `godot/scripts/main.gd`** (integrator's file).

## How `MarketStalls` differs from `CompanyShops`

* `CompanyShops`: permanent company-owned storefronts with buy/sell-back listings.
* `MarketStalls`: bazaar/plaza stalls with **rent/lease terms**, **pure-math market hours** (including wrap-around night markets), **rotating featured deals**, **per-player daily trade caps**, **ownership transfer**, and **lossless escrow recovery** (expired/released stock moves to `escrow_items[owner_id]` — zero items or coins burned).

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)

### 1. Preload & instance (near lines 30–37, or beside `Systems` at lines 380–381)

```gdscript
const MarketStalls := preload("res://scripts/market_stalls.gd")
var market_stalls := MarketStalls.new()
```

### 2. World-clock hook (market hours, daily cap reset & lease expiry)

On day rollover:

```gdscript
market_stalls.reset_daily_caps()
var exp := market_stalls.process_lease_expiries(current_day)
# Notify owners listed in exp["returned_by_owner"] that stock is in escrow.
```

Optionally call `market_stalls.rotate_featured_deal(stall_id, current_day)` each morning.

### 3. Stall rent / trade hooks

```gdscript
# Lease a vacant stall (rent > 0 rejected if no valid treasury/recipient exists):
var rres := market_stalls.rent_stall(
	stall_id, player_id, rent_amount, current_day + lease_days,
	systems.wallet, systems.factions)

# Trade at stall during market hours:
var tres := market_stalls.trade_at_stall(
	stall_id, player_id, str(item_id), qty,
	systems.wallet, systems.factions,
	{"minute_of_day": current_minute_of_day})
```

Optionally gate stall placement/registration with `claim_protection.can_place(...)`.

### 4. Escrow claim command

When a player claims expired/released stall stock:

```gdscript
var items := market_stalls.claim_escrow_items(player_id)
# Grant each item_id -> qty back to player inventory.
```

### 5. Save / load (`save_world` line 11521, `load_world` line 11747)

```gdscript
payload["market_stalls"] = market_stalls.to_dict()
# On load:
if payload.has("market_stalls"):
	market_stalls.from_dict(payload["market_stalls"])
```

### 6. UI snapshot (controller + KBM parity)

```gdscript
var snap := market_stalls.build_stall_ui_snapshot(
	stall_id, player_id, int(systems.wallet.get(player_id, 0)), current_minute_of_day)
```

Returns `is_open_now`, `market_hours`, `featured_item_id`, `initial_focus_index`, `controls`, and sorted `rows` with `remaining_daily_limit` and `can_trade`.

### 7. Register `selftest()` in `sys_selftest()` (lines 15993–16007)

Add directly after `ModCreator.selftest()` (line 16006):

```gdscript
	failures.append_array(MarketStalls.selftest())
```

## Design Rulings Checklist

* Uniform tax by government type (`fascist` 10%; `monarchy`/`junta`/`theocracy`/`feudal`/`technocracy`/`republic`/`collective` 5%; `oligarchy` 1%; `anarchist`/`warband`/wilderness 0%).
* No burned money (strict treasury recipient guard on both rent and trades).
* No lost items (escrow recovery on lease expiry, release, or offer removal).
* Director auto-run default OFF (`director_enabled := false`).
* Infinite map (`Vector2i(x, z)` coordinates).
* MIT / clean-room only; no Minecraft/DokuCraft references; no boss work.
* `godot/scripts/main.gd` untouched.