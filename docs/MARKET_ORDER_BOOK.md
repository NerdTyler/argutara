# Argutara — `market-order-book` (Round 7, Lane 3)

Clean-room MIT GDScript module implementing an escrowed buy/sell limit order book, price-time priority matching engine, uniform regime tax routing to a named treasury (zero burned money), OHLC rolling price history ring buffer, and verbatim `NerdTyler/argutus-market` (`7bb917d`) `price-book` federation sync.

- **Branch:** `contrib/gemini/market-order-book`
- **Base target:** `NerdTyler/argutara` `main` @ `f7bb93a` (`v0.23.18`)
- **Files added:**
  - `godot/scripts/market_order_book.gd` (`class_name MarketOrderBook extends RefCounted`)
  - `docs/MARKET_ORDER_BOOK.md`
- **Files modified:** None (`godot/scripts/main.gd` untouched).

## Godot 4.8 `class_name` Preload Rule

To avoid shadowing `class_name MarketOrderBook` in Godot 4.8, preload with the `*Mod` suffix:

```gdscript
const MarketOrderBookMod = preload("res://scripts/market_order_book.gd")
var order_book = MarketOrderBookMod.new("ironhearth-node-0", actor_npub)
```

Inside `static func selftest() -> Array`, `var _script = load("res://scripts/market_order_book.gd")` and untyped variables are used (no `MarketOrderBook.new()`).

## Verified Argutus Conventions

### Uniform Tax Routing (`ArgutusSystems.TAX_RATES`)

| Regime | Rate | Treasury Requirement |
| --- | --- | --- |
| `fascist` | 10% | Required (`missing_treasury_recipient` on empty) |
| `monarchy`, `junta`, `theocracy`, `feudal`, `technocracy`, `republic`, `collective` | 5% | Required (`missing_treasury_recipient` on empty) |
| `oligarchy` | 1% | Required (`missing_treasury_recipient` on empty) |
| `anarchist`, `warband`, `wilderness` | 0% | Optional |

No coins are ever burned. During a fill:
- Buyer escrows `limit_price * qty` upfront.
- At match price `fill_price <= limit_price`:
  - `gross_coins = fill_price * fill_qty`
  - `tax_coins = floor(gross_coins * rate)` routed to `treasury_id`
  - `seller_net = gross_coins - tax_coins`
  - `buyer_price_refund = (limit_price - fill_price) * fill_qty` returned immediately to buyer
- On `cancel_order()` or `expire_orders()`, 100% of remaining escrowed coins or items are refunded.

### Verbatim `argutus-market` (`7bb917d`) Price-Book Event Shape

`export_price_book_event()` emits and `import_price_book_event()` validates:

- `kind`: `30078` (`KIND_APP_DATA`)
- `tags`: `[["d","price-book"],["t","argutus-market"]]`
- `content`: JSON object `{ "app": "argutus-market", "kind": "price-book", "day": <int>, "state": "<str>", "items": { "<item_id>": { "price": <int>, "stock": <int>, "buy": <int>, "sell": <int>, "elasticity": <float> } } }`
- `meta`: Argutara federation metadata (`node_id`, `seq`, `ts`, `id`, `idempotency-key`, `actor-npub`, `director_enabled: false`)

## Federation & Safety Invariants

- **Idempotency ring:** `MAX_APPLIED_IDS := 8192` FIFO deduplication set.
- **LWW conflict resolution:** strict `seq > ts > node_id > id` via `compare_lww(a, b)`.
- **Director default:** `director_enabled := false`.
- **Content constraints:** dark fantasy original catalog (`duskgrain`, `bogiron_ingot`, `gloomsteel_blade`, `graveoak_timber`, `nightmoss_salve`, `hearthash_coal`, `pallor_salts`, `cinderbark_resin`), zero bosses, clean-room original assets, MIT clean-room.

## Core API Summary

- `get_tax_rate(regime: String) -> float`
- `compute_tax(gross_amount: int, regime: String) -> int`
- `compare_lww(a: Dictionary, b: Dictionary) -> int`
- `place_limit_order(params: Dictionary) -> Dictionary`
- `cancel_order(order_id: String, actor: String, now_ts: int = 0) -> Dictionary`
- `expire_orders(now_ts: int) -> Dictionary`
- `match_item(item_id: String, now_ts: int = 0, day: int = -1) -> Array`
- `record_ohlc(item_id: String, day: int, price: int, volume: int) -> void`
- `get_price_history(item_id: String, limit: int = 30) -> Array`
- `get_rolling_stats(item_id: String, window_bars: int = 7) -> Dictionary`
- `get_order_book_snapshot(item_id: String, depth: int = 10) -> Dictionary`
- `export_price_book_event(day: int = -1, state_override: String = "", now_ts: int = 0) -> Dictionary`
- `import_price_book_event(ev: Dictionary) -> Dictionary`
- `build_ui_snapshot(focus_item: String = "") -> Dictionary`
- `to_dict() -> Dictionary` / `from_dict(d: Dictionary) -> void`
- `selftest() -> Array`

## Wiring Points (for integrator)

1. Instantiate `MarketOrderBookMod.new(node_id, actor_npub)` inside economy subsystem (do not edit `main.gd` directly in this patch).
2. Wire `settled_coins`, `settled_items`, `refunded_coins`, `refunded_items`, and `treasury_balances` delta callbacks to the live inventory/treasury ledger.
3. Call `expire_orders(now_ts)` on the daily/hourly world tick and publish `export_price_book_event()` over the Nostr relay layer (Schnorr signing lives in Gord's relay layer).
4. Feed `build_ui_snapshot(item_id)` to the shop/market UI panel.
