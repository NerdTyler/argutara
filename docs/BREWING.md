# Brewing (`godot/scripts/brewing.gd`)

Round 6, Lane 5 — Standalone clean-room MIT module for dark-fantasy potion and draught brewing in Argutara.  
Base reference: `NerdTyler/argutara` `main` @ `f7bb93a` (`v0.23.18`). No edits to `godot/scripts/main.gd`.

## Godot 4.8 `class_name` Trap Fix

When preloading from callers or integration glue, alias the preload so it does not shadow `class_name Brewing`:

```gdscript
const BrewingMod = preload("res://scripts/brewing.gd")
var brewing = BrewingMod.new("node-local", "world-main")
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/brewing.gd")` with untyped local variables instead of `Brewing.new()`.

## Design Guardrails

- Director default: **OFF** (`director_enabled = false`).
- **No bosses**, **no burned currency**, zero external franchise references.
- Clean-room dark fantasy naming tied to Argutara's 8 biomes (`realm_plains`, `taiga`, `marsh`, `highland`, `coast`, `ashland`, `emberdeep`, `hollow`).

## Recipe Catalog (14 Original Recipes)

| ID | Category | Base | Biome Origin | Effect ID | Duration (s) | Stack Rule |
|---|---|---|---|---|---:|---|
| `bloodwort_salve` | healing | `spring_water` | `realm_plains` | `mending` | 18.0 | `REFRESH` |
| `stamina_cordial` | stamina | `spring_water` | `realm_plains` | `second_wind` | 45.0 | `EXTEND_DURATION` |
| `hearth_tallow` | warmth | `spring_water` | `taiga` | `inner_hearth` | 90.0 | `REFRESH` |
| `aegis_tincture` | ward | `hollow_dew` | `highland` | `runic_ward` | 60.0 | `HIGHER_WINS` |
| `blight_purge` | cleanse | `brine_distillate` | `marsh` | `purge_blight` | 6.0 | `REFRESH` |
| `lantern_sight` | perception | `hollow_dew` | `hollow` | `dim_sight` | 120.0 | `EXTEND_DURATION` |
| `iron_skin_decoction` | defense | `spring_water` | `highland` | `iron_skin` | 50.0 | `STACK_INTENSITY` (max 3) |
| `quicksilver_haste` | haste | `brine_distillate` | `coast` | `swift_step` | 35.0 | `HIGHER_WINS` |
| `ash_breath_elixir` | resistance | `ember_tea` | `ashland` | `ash_lungs` | 75.0 | `REFRESH` |
| `grave_calm_draught` | morale | `hollow_dew` | `hollow` | `grave_calm` | 80.0 | `STACK_INTENSITY` (max 2) |
| `marsh_reed_antidote` | cleanse | `brine_distillate` | `marsh` | `venom_ward` | 40.0 | `EXTEND_DURATION` |
| `hollow_veil_phial` | stealth | `hollow_dew` | `hollow` | `hushed_tread` | 40.0 | `HIGHER_WINS` |
| `ember_marrow_tonic` | resistance | `ember_tea` | `emberdeep` | `ember_ward` | 65.0 | `REFRESH` |
| `tide_salt_restorative` | recovery | `brine_distillate` | `coast` | `deep_breath` | 70.0 | `EXTEND_DURATION` |

## State Machine & Modifiers

States: `IDLE -> HEATING -> INFUSING -> MODIFYING -> READY` (or `SPOILED` if `heat_level` leaves `[0.05, 0.95]`).

Modifiers:
- `none`: `1.0x` duration, `1.0x` potency, `draught`
- `amber_resin`: `1.5x` duration boost, `draught`
- `cinder_salt`: `1.5x` potency boost, `0.75x` duration trade-off, `draught`
- `mist_ampoule`: `0.75x` duration, `splash` form (`3.5m` radius)
- `grave_censer`: `0.9x` duration, `0.85x` potency, `phial_mist` form (`4.5m` radius)

## Active Effect Stacking Rules

- `REFRESH`: refreshes remaining time to `max(current, new)` and updates potency.
- `STACK_INTENSITY`: increments stack count up to `max_stacks` and scales potency.
- `EXTEND_DURATION`: adds duration capped at `2.0x` base duration.
- `HIGHER_WINS`: replaces only when the incoming potency is greater than or equal to the active potency.

## UI Snapshot (KBM + Controller Parity)

`build_ui_snapshot(actor_id, focus_id)` returns cauldron state, active effects, modifier IDs, and paired `action_prompts` with both `kbm` and `pad` bindings (`Click / E` + `A / Cross`, `M` + `X / Square`, `F` + `Y / Triangle`, `Esc` + `B / Circle`).

## Federation Wire Format

- `kind`: `30078`
- `tags`: `[["d", "argutara-brewing"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", key], ["actor-npub", npub]]`
- `content`: `{seq, instance, ts, type, prev, data}`
- LWW order: `seq > ts > node_id > id`
- Deduplication cap: `MAX_APPLIED_IDS := 8192`
- Methods: `export_brewing_event()`, `import_brewing_event()`, `to_dict()`, `from_dict()`

## Wiring Points (Optional Future Integration)

1. Attach a `BrewingMod` instance to the world simulation controller to tick active effects and cauldrons on fixed delta.
2. Bind cauldron interaction nodes to `start_base()`, `add_reagent_recipe()`, `apply_modifier()`, and `collect_brew()`.
3. Feed `build_ui_snapshot()` to the HUD/cauldron panel for KBM + gamepad parity.
4. Relay `export_brewing_event()` payloads through Gord's Schnorr-signed Nostr relay layer.
