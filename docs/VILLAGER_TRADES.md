# Villager Trades (`villager-trades`)

Profession economies, gossip-driven dynamic pricing, scheduled restocks, and atomic no-burn trade execution for Argutara (Round 5, Lane 6). Pure `RefCounted` GDScript data/logic module with zero filesystem or save-path I/O.

## Design Rulings

- **No burned money:** Every coin in a transaction transfers cleanly to the seller/buyer or the named treasury recipient (`conservation_delta == 0` invariant enforced on every trade).
- **Uniform government tax rates:**
  - `fascist`: `10%`
  - Most governed settlements (`monarchy`, `republic`, `theocracy`, `guild`, `feudal`, default governed): `5%`
  - `oligarchy`: `1%`
  - `anarchist`, `warband`, `wilderness`: `0%`
  - A non-empty `treasury_id` is **required** whenever `tax_rate > 0.0`.
- **Director auto-run:** `DIRECTOR_AUTO_RUN := false` (default OFF).
- **Clean-room dark fantasy naming:** Original items across 8 professions (`farmer`, `smith`, `mason`, `weaver`, `apothecary`, `scribe`, `cartographer`, `chandler`). MIT-compatible.

## Godot 4.8 `class_name` Trap Fix

Never shadow `class_name VillagerTrades` with a `preload` of the same name. Rename preloads with the `*Mod` suffix:

```gdscript
const VillagerTradesMod = preload("res://scripts/villager_trades.gd")

func make_trades() -> RefCounted:
	return VillagerTradesMod.new()
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/villager_trades.gd")` and untyped variables so headless execution never triggers a `class_name` resolution error.

## Module API

- `get_tax_rate(gov_type: String) -> float`
- `register_merchant(merchant_id, profession, settlement_id, gov_type, treasury_id, world_day=0, merchant_funds=250) -> Dictionary`
- `record_gossip(settlement_id, profession, item_id, delta, source_id="", world_day=0) -> Dictionary`
- `get_price_quote(merchant_id, offer_id, player_reputation=0) -> Dictionary`
  - Combines scarcity, demand pressure, clamped gossip impact (`-0.35..+0.45`), and clamped reputation (`-100..+100`), with final price multiplier clamped to `0.50..2.25`.
- `restock_merchant(merchant_id, world_day) -> Dictionary` / `restock_all(world_day) -> Dictionary`
- `execute_trade(merchant_id, offer_id, quantity, player_reputation, player_funds, world_day, actor_id, treasury_balance=0) -> Dictionary`
- `build_ui_snapshot(merchant_id, player_reputation=0, selected_index=0, input_mode="kbm") -> Dictionary`
  - Provides full KBM + controller action parity (`confirm`, `cancel`, `qty_inc`, `qty_dec`, `tab_prev`, `tab_next`, `inspect_gossip`).
- `export_trade_event(receipt, actor_npub, node_id="argutara", idempotency_key="", prev_id="", ts_unix=0) -> Dictionary`
- `import_trade_event(event) -> Dictionary`
- `to_dict() -> Dictionary` / `from_dict(data: Dictionary) -> void`
- `static func selftest() -> Array`

## Federation Sync

- Event kind: `30078`
- Tags: `[["d", "argutara-villager-trades"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem], ["actor-npub", actor_npub]]`
- Envelope: `{seq, instance, ts, type, prev, data}`
- Conflict resolution: Last-Write-Wins ordered by `seq > ts > node_id > id`
- Deduplication cap: `MAX_APPLIED_IDS := 8192`

## Wiring Points (for Integrator)

1. Preload as `VillagerTradesMod` in the settlement economy controller (do not touch `godot/scripts/main.gd` directly in this lane).
2. Advance `restock_all(world_day)` on each in-game day tick.
3. Feed regional rumor events into `record_gossip(...)`.
4. Render `build_ui_snapshot(...)` inside the trade modal supporting both KBM and controller focus.
5. Relay `export_trade_event(...)` / `import_trade_event(...)` through federation sync.
6. Run `VillagerTradesMod.selftest()` in headless QA; expect an empty `Array`.
