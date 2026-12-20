# Shop & Stall Panels Integration Guide (`godot/scripts/shop_stall_panels.gd`)

Standalone module for **Round 2, Lane 1** — graphical Godot 4 panels consuming `CompanyShops.build_shop_ui_snapshot()` and `MarketStalls.build_stall_ui_snapshot()` with controller + KBM parity and federation-ready intents matched verbatim to `NerdTyler/argutus-market` (`main` @ `7bb917d`) and `NerdTyler/Argutus-factions` (`main` @ `24fd1d2`).

Branch: `contrib/gemini/shop-stall-panels` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`** (integrator's file).

## Exact Federation Alignment
- **Price-book sync (`kind 30078`, `d=price-book`, `t=argutus-market`):** `ShopStallPanels.parse_price_book_payload(content_json)` parses `NerdTyler/argutus-market` `PriceFeed.java` JSON (`app`, `kind`, `day`, `state`, `items.{price, stock, buy, sell, elasticity}`).
- **Hash-chained receipt intents (`MarketEvent.java`):** `action_requested(intent)` emits `intent["market_event"]` with `seq`, `instance` (`"argutara"`, sibling to `"vanilla"` and `"hybrid"`), `ts`, `type` (`TRADE_BUY` / `TRADE_SELL`), `prev`, and flat `data` containing `tax`, `tax-faction`, `tax-faction-name`, `tax-percent` (`SPEC.md` §M24/§M26), `actor-npub`, and `idempotency-key`.
- **No burned money:** `build_intent()` refuses any `tax > 0` action if `treasury_recipient` is empty.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)

### 1. Preload, instantiate & mount on a CanvasLayer
```gdscript
const ShopStallPanels := preload("res://scripts/shop_stall_panels.gd")
var shop_panel := ShopStallPanels.new()
shop_panel.node_id = "argutara"
shop_panel.actor_npub = nostr_identity.npub
shop_panel.build_ui()
hud_layer.add_child(shop_panel)
shop_panel.visible = false
shop_panel.action_requested.connect(sys_on_shop_action_requested)
```

### 2. Bind `CompanyShops` / `MarketStalls` snapshots
```gdscript
shop_panel.bind_snapshot(company_shops.build_shop_ui_snapshot(shop_id, balance))
# or nested drill-in pushing onto back-stack (UI-10):
shop_panel.bind_snapshot(market_stalls.build_stall_ui_snapshot(stall_id, actor_id, balance, minute_of_day), true)
```

### 3. Handle `action_requested(intent)` via exactly-once wallet & federation bridge
Route `intent["idempotency_key"]` through your dedup cursor (mirroring `SyncCursor.java`, max 8,192 applied IDs), verify `expected_unit_price` and `expected_tax_rate`, execute `company_shops.buy_from_shop` / `market_stalls.trade_at_stall`, and publish `intent["market_event"]` to private operator relays only (`kind 30078`).

### 4. Register `selftest()` in `sys_selftest()` (`main.gd` lines 15993–16007)
```gdscript
	failures.append_array(ShopStallPanels.selftest())
```
Note: `ShopStallPanels.selftest()` is 100% pure/hermetic and does **not** require adding nodes to the live `SceneTree`.
