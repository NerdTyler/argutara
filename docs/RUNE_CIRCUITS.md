# Argutara — Runewire Circuits (`rune-circuits`)

**Round 7, Lane 5** | Branch: `contrib/gemini/rune-circuits` | License: MIT (Clean-room)

Pure-data, deterministic **Runewire** logic simulation for Argutara. Introduces signal strength (`0..15`), tick-queued propagation with configurable **Ember-coil** repeater delay (`1..4` ticks), **Push-plate** / **Sticky Push-plate** actuation (max `12` movable blocks), cycle/oscillation protection, and Nostr-ready Federation sync (`kind: 30078`).

No edits are made to `godot/scripts/main.gd`. **Director** defaults to **OFF**. Zero boss encounters.

## Preload Naming (Godot 4.8 `class_name` Trap Fix)

Always alias preloads with the `*Mod` suffix to avoid shadowing `class_name RuneCircuits`:

```gdscript
const RuneCircuitsMod = preload("res://scripts/rune_circuits.gd")
```

Inside `static func selftest() -> Array`, instantiate via `var _script = load("res://scripts/rune_circuits.gd")` and untyped variables (never `RuneCircuits.new()`).

## Node Types

| Type ID | Display Label | Behavior |
|---|---|---|
| `lever` | Sigil Lever | Toggleable emitter (`0` or `15`). |
| `pressure_sigil` | Pressure Sigil | Contact-triggered emitter (`0` or `15`). |
| `runewire` | Runewire | Conducts signal with `-1` attenuation per hop (`0..15`). |
| `inverter` | Sigil Inverter | Outputs `15` when all inputs are `0`, else `0`. |
| `repeater_delay` | Ember-Coil Repeater | Regenerates `15` after configurable `1..4` tick delay. |
| `and_gate` | Conjunction Gate | Outputs `15` only when all connected inputs are `> 0`. |
| `or_gate` | Disjunction Gate | Outputs `15` when any input is `> 0`. |
| `xor_gate` | Opposition Gate | Outputs `15` on odd number of active inputs. |
| `latch` | Runelatch | Dual-input SR latch (first input sets, second resets). |
| `pulse_clock` | Cadence Coil | Periodic emitter alternating `15` / `0` on `clock_period`. |
| `push_plate` | Push-Plate | Extends up to `12` movable blocks along `facing`. |
| `sticky_push_plate` | Sticky Push-Plate | Extends up to `12` blocks; retracts front block on depower. |
| `rune_lamp` | Rune-Lamp | Illuminates (`lit = true`) when input signal `> 0`. |

## Key Limits & Guards

- Signal range: `MIN_SIGNAL = 0`, `MAX_SIGNAL = 15`.
- Repeater delay: `MIN_REPEATER_DELAY = 1`, `MAX_REPEATER_DELAY = 4` ticks.
- Push limit: `MAX_PUSH_BLOCKS = 12` blocks. Immovable tags (`bedrock`, `ward_stone`, `anchor_pillar`, `obsidian_slab`) halt actuation safely.
- Oscillation guard: `MAX_OSCILLATIONS_PER_WINDOW = 8` flips within `12` ticks triggers a `6`-tick cooldown (`oscillation_guard = true`).
- Tick budget: `MAX_EVENTS_PER_TICK = 512` queued evaluations per tick.

## Core API

- `place_node(id, node_type, pos, config) -> Dictionary`
- `remove_node(id) -> Dictionary`
- `link_nodes(src_id, dst_id) -> Dictionary` / `unlink_nodes(src_id, dst_id) -> Dictionary`
- `set_repeater_delay(id, delay_ticks) -> Dictionary`
- `toggle_lever(id) -> Dictionary` / `trigger_pressure_sigil(id, pressed) -> Dictionary`
- `apply_external_signal(id, strength, source_tag) -> Dictionary` — integration hook for `rails_carts` (`detector_rail`).
- `check_push_limit(origin, direction, max_blocks) -> Dictionary`
- `actuate_push_plate(id, powered) -> Dictionary`
- `step_tick(ticks) -> Dictionary` / `flush_queue(max_ticks) -> Dictionary`
- `to_dict() -> Dictionary` / `from_dict(data) -> Dictionary`
- `export_circuit_event(event_type, data, ts_override, idempotency_key) -> Dictionary`
- `import_circuit_event(evt) -> Dictionary`
- `static func selftest() -> Array`

## Federation Wire Format

- `kind`: `30078`
- `tags`: `[["d", "argutara-rune-circuits"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem], ["actor-npub", actor_npub]]`
- `content`: JSON object `{seq, instance, ts, type, prev, data}`
- Conflict resolution (LWW): `seq > ts > node_id > id`
- Dedupe window: `MAX_APPLIED_IDS := 8192`

## Wiring Points (for Integrator / Gord)

1. Preload as `const RuneCircuitsMod = preload("res://scripts/rune_circuits.gd")` inside the world simulation controller (do not edit `main.gd` directly from this lane).
2. Advance `step_tick(1)` on the fixed simulation tick rate (e.g. 10–20 Hz logical ticks).
3. Bind `detector_rail` signal emissions from `RailsCartsMod` to `circuits.apply_external_signal(target_id, strength, "detector_rail")`.
4. Relay signed `kind: 30078` events via the Federation transport (Schnorr `sig` attached by the relay layer).
