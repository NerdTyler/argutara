# Argutara — Track-Iron Rails & Way-Carts (`rails-carts`)

**Round 7, Lane 6** | Branch: `contrib/gemini/rails-carts` | License: MIT (Clean-room)

Pure-math track network and **Way-Cart** physics simulation for Argutara. Provides six **Track-Iron** rail types, four cart archetypes, deterministic acceleration/slope/drag/junction routing via `step_cart()`, **Sigil Detector Rail** signal emission compatible with `rune_circuits`, lossless pickup/inventory return, and Nostr-ready Federation sync (`kind: 30078`).

No edits are made to `godot/scripts/main.gd`. **Director** defaults to **OFF**. Zero boss encounters.

## Preload Naming (Godot 4.8 `class_name` Trap Fix)

Always alias preloads with the `*Mod` suffix to avoid shadowing `class_name RailsCarts`:

```gdscript
const RailsCartsMod = preload("res://scripts/rails_carts.gd")
```

Inside `static func selftest() -> Array`, instantiate via `var _script = load("res://scripts/rails_carts.gd")` and untyped variables (never `RailsCarts.new()`).

## Track Types

| Type ID | Display Label | Behavior |
|---|---|---|
| `standard_rail` | Track-Iron Rail | Baseline guided rail with linear drag (`BASE_DRAG = 0.45`). |
| `powered_rail` | Ember-Coil Rail | Accelerates carts (`9.5 / mass`) when `powered = true`; damps when unpowered. |
| `detector_rail` | Sigil Detector Rail | Emits strength `15` pulse when traversed (hooks into `RuneCircuitsMod`). |
| `switch_rail` | Junction Switch Rail | Routes cart heading to `dir` or `branch_dir` via `switch_active`. |
| `brake_rail` | Brake-Tie Rail | Decelerates carts smoothly by `brake_strength` (`14.0` default). |
| `slope_rail` | Incline Track-Iron | Applies gravity (`8.5 * slope_grade`) and adjusts vertical `y` position. |

## Cart Types

| Type ID | Display Label | Notes |
|---|---|---|
| `rider_cart` | Wayfarer Cart | Passenger cart (`mass = 1.0`). Ejects `rider_id` cleanly on pickup. |
| `cargo_cart` | Cargo Coffer Cart | Freight cart (`18` slots, `mass = 1.6`). Full inventory returned on pickup. |
| `furnace_cart` | Ember-Coil Cart | Self-propelled while `fuel > 0` (`5.2 / mass`, `1.0` fuel/s burn). |
| `hopper_cart` | Siphon Hopper Cart | Collection cart (`18` slots, `mass = 1.5`). Full inventory returned on pickup. |

## Core API

- `place_track(pos, track_type, config) -> Dictionary` / `remove_track(pos) -> Dictionary`
- `set_track_power(pos, powered) -> Dictionary` / `toggle_switch_rail(pos, active_override) -> Dictionary`
- `spawn_cart(cart_id, cart_type, pos, heading, config) -> Dictionary`
- `load_cart_item(cart_id, item_id, qty) -> Dictionary` / `add_fuel(cart_id, amount) -> Dictionary`
- `pickup_cart(cart_id) -> Dictionary` — lossless return of cart item, cargo items, remaining fuel, and rider.
- `step_cart(cart_id, dt, circuit_bridge = null) -> Dictionary` — deterministic pure-math step.
- `pop_emitted_signals() -> Array` — drains queued `detector_rail` pulses.
- `to_dict() -> Dictionary` / `from_dict(data) -> Dictionary`
- `export_rail_event(event_type, data, ts_override, idempotency_key) -> Dictionary`
- `import_rail_event(evt) -> Dictionary`
- `static func selftest() -> Array`

## Federation Wire Format

- `kind`: `30078`
- `tags`: `[["d", "argutara-rails-carts"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem], ["actor-npub", actor_npub]]`
- `content`: JSON object `{seq, instance, ts, type, prev, data}`
- Conflict resolution (LWW): `seq > ts > node_id > id`
- Dedupe window: `MAX_APPLIED_IDS := 8192`

## Wiring Points (for Integrator / Gord)

1. Preload as `const RailsCartsMod = preload("res://scripts/rails_carts.gd")` inside the world simulation controller (do not edit `main.gd` directly from this lane).
2. Call `step_cart(cart_id, delta, circuits_instance)` on the fixed physics tick (`safe_dt` clamped to `0.25s`).
3. Alternatively drain `pop_emitted_signals()` each tick and forward to `circuits.apply_external_signal(target_id, strength, "detector_rail")`.
4. Transfer returned `cart_item`, `returned_items`, and `returned_fuel` from `pickup_cart()` into player inventory.
5. Relay signed `kind: 30078` events via the Federation transport (Schnorr `sig` attached by the relay layer).
