# Enchanting & Anvil Combining (`enchanting`)

**Branch:** `contrib/gemini/enchanting`  
**Script:** `godot/scripts/enchanting.gd` (`class_name Enchanting extends RefCounted`)  
**Base anchor:** `main` @ `f7bb93a` (`v0.23.18`) — standalone patch, zero edits to `godot/scripts/main.gd`.

## Design & Invariants

- **Clean-room dark-fantasy naming:** 16 original enchantments across `weapon`, `armor`, `tool`, and `relic` slots. Zero third-party voxel franchise references.
- **No burned coins:** Every enchanting table coin fee, anvil fee, and uniform governance tax routes directly to a named non-empty treasury account (`treasury_id` / `tax_treasury_id`). Records `burned_coins: 0`.
- **Uniform tax by governance type:** Shares the flat governance schedule (`monarchy`, `republic`, `theocracy`, `guild`, `free_city`, `unclaimed`).
- **No bosses:** Zero boss drops, boss-gated levels, or boss triggers.

## Enchantment Catalog (16 Enchants)

| Slot | ID | Name | Max | Conflicts |
|---|---|---|---|---|
| Weapon | `cinder_edge` | Cinder Edge | III | `rime_bite`, `void_siphon` |
| Weapon | `rime_bite` | Rime Bite | III | `cinder_edge` |
| Weapon | `oath_breaker` | Oath Breaker | V | `mercy_bound` |
| Weapon | `void_siphon` | Void Siphon | II | `cinder_edge` |
| Weapon | `mercy_bound` | Mercy Bound | I | `oath_breaker` |
| Armor | `iron_vow` | Iron Vow | IV | `wraith_veil` |
| Armor | `wraith_veil` | Wraith Veil | III | `iron_vow` |
| Armor | `ember_ward` | Ember Ward | III | `frost_mantle` |
| Armor | `frost_mantle` | Frost Mantle | III | `ember_ward` |
| Tool | `quarry_cadence` | Quarry Cadence | IV | `gentle_extract` |
| Tool | `gentle_extract` | Gentle Extract | I | `vein_harvest`, `quarry_cadence` |
| Tool | `vein_harvest` | Vein Harvest | III | `gentle_extract` |
| Tool | `tempered_spine` | Tempered Spine | III | — |
| Relic | `tithe_keeper` | Tithe Keeper | II | `soul_debt` |
| Relic | `soul_debt` | Soul Debt | II | `tithe_keeper` |
| Relic | `lantern_watch` | Lantern Watch | III | — |

## Costs & Anvil Combining Rules

- **Enchanting table (`calculate_table_cost` / `apply_table_enchant`):** Charges scaled reagents + mana + renown threshold + optional coin fee (`coin_fee_override`) + uniform gov tax routed to named treasury.
- **Repair cost (`calculate_repair_cost`):** Scales linearly by repaired durability points, `prior_work` penalty (`8` coins/step), and existing enchant count (`4` coins/enchant), plus uniform gov tax.
- **Anvil combine (`combine_anvil`):**
  - Requires matching slots (or `right_item.is_tome == true`).
  - Upgrades identical same-level enchants (`lvl + 1`, capped at `max_level`).
  - Retains the higher level when levels differ.
  - Combines compatible enchants; records incompatible mutual-exclusion conflicts in `rejected[]` without crashing or burning coins.
  - Restores combined durability plus a `12%` matching-gear synergy bonus, capped at `max_durability`.

## Federation Wire Format

- `kind: 30078`
- Tags: `[["d", "argutara-enchanting"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", key], ["actor-npub", npub]]`
- Content JSON: `{seq, instance, ts, type, prev, data}`
- Dedup cap: `MAX_APPLIED_IDS := 8192`
- Conflict resolution: Last-Write-Wins ordered by `seq > ts > node_id > id`

## Godot 4.8 Integration Wiring (Do NOT Shadow `class_name`)

```gdscript
const EnchantingMod = preload("res://scripts/enchanting.gd")
var enc = EnchantingMod.new("local_node", "world_1")
```

Wire points (kept out of `godot/scripts/main.gd` in this patch):
- Crafting/Table UI: bind `enc.get_ui_snapshot(item, gov_type)` (includes KBM + controller parity).
- Anvil UI: call `enc.combine_anvil(left, right, gov_type, treasury_id, actor_npub, ts)`.
- Relay hook: publish `enc.export_enchant_event(...)` after Schnorr signing in Gord's relay layer; ingest via `enc.import_enchant_event(ev)`.
- Persistence hook: save/restore via `to_dict()` / `from_dict()`.

## Verification

- Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/enchanting.gd")` and untyped variables (no `Enchanting.new()`).
- Pending local check: Godot 4.8 headless `sys_selftest` (Godot binary is not installed in this sandbox).
