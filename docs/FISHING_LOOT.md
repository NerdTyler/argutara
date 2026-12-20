# Fishing Loot (`godot/scripts/fishing_loot.gd`)

Round 6, Lane 6 — Standalone clean-room MIT module for biome-scoped fishing catch tables and treasure roll rules in Argutara.  
Base reference: `NerdTyler/argutara` `main` @ `f7bb93a` (`v0.23.18`). No edits to `godot/scripts/main.gd`.

## Godot 4.8 `class_name` Trap Fix

Alias the preload so it never shadows `class_name FishingLoot`:

```gdscript
const FishingLootMod = preload("res://scripts/fishing_loot.gd")
var fishing = FishingLootMod.new("node-local", "world-main")
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/fishing_loot.gd")` with untyped local variables instead of `FishingLoot.new()`.

## Design Guardrails

- Director default: **OFF** (`director_enabled = false`).
- **No boss drops**, **no burned currency**, zero external franchise references.
- Treasure flavor stays grounded in Argutara dark-fantasy salvage (`grave_token`, `embersteel_shard`, `voidglass_sliver`, `relic_shard`, `sunken_signet`, `cairn_key_fragment`).

## Biome Catch Tables (All 8 Biomes)

Every biome defines entries for all four categories (`fish`, `junk`, `reagent`, `treasure`):
- `realm_plains`
- `taiga`
- `marsh`
- `highland`
- `coast`
- `ashland`
- `emberdeep`
- `hollow`

Reagent pools tie directly back to `Brewing` ingredients (e.g., `bloodwort_leaf`, `pine_pitch`, `bog_charcoal`, `silver_kelp`, `cinder_salt`, `moth_scale`).

## Category Weights & Modifiers

Base weights: `fish: 58.0`, `junk: 20.0`, `reagent: 15.0`, `treasure: 7.0`.

Weather modifiers:
- `clear`: baseline
- `rain`: higher `fish` (`1.25x`) and `reagent` (`1.15x`)
- `fog`: higher `reagent` (`1.35x`) and `treasure` (`1.20x`)
- `storm`: highest `treasure` (`1.45x`), more `junk` (`1.25x`)
- `ashfall`: highest `reagent` (`1.40x`), elevated `treasure` (`1.30x`), lower `fish` (`0.75x`)

Time-of-day modifiers:
- `dawn`: `fish 1.20x`, `reagent 1.15x`
- `day`: `junk 1.05x`, `reagent 0.90x`
- `dusk`: `fish 1.18x`, `reagent 1.20x`, `treasure 1.15x`
- `night`: `reagent 1.35x`, `treasure 1.35x`

Luck & pity rules:
- `luck_bonus` is clamped to `[0.0, 1.5]` and gently shifts weight away from `junk` toward `reagent`/`treasure`.
- `pity_counter` adds `+5%` per non-treasure cast (capped at `+75%`) and resets on a `treasure` pull.

## Deterministic Rolling

`roll_catch(biome, weather, time_of_day, seed_val, luck_bonus, record_stats)` initializes a local `RandomNumberGenerator` with `seed_val`, guaranteeing identical outputs across peers and replay tests for the same inputs.

## UI Snapshot (KBM + Controller Parity)

`build_ui_snapshot(biome, weather, time_of_day, focus_id)` returns effective category weights, pity counter, recent catches, and paired `action_prompts` (`LMB / E` + `A / Cross`, `Space` + `RT / R2`, `J` + `Y / Triangle`, `Esc` + `B / Circle`).

## Federation Wire Format

- `kind`: `30078`
- `tags`: `[["d", "argutara-fishing-loot"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", key], ["actor-npub", npub]]`
- `content`: `{seq, instance, ts, type, prev, data}`
- LWW order: `seq > ts > node_id > id`
- Deduplication cap: `MAX_APPLIED_IDS := 8192`
- Methods: `export_fishing_event()`, `import_fishing_event()`, `to_dict()`, `from_dict()`

## Wiring Points (Optional Future Integration)

1. Call `roll_catch()` from the fishing bobber reel-in handler with current biome, weather, time of day, and deterministic cast seed.
2. Pipe caught `reagent` items directly into the player inventory for `BrewingMod`.
3. Render `build_ui_snapshot()` inside the catch log panel with full KBM/gamepad prompt parity.
4. Relay `export_fishing_event()` payloads through Gord's Schnorr-signed Nostr relay layer.
