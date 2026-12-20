# Argutara Parity Phase — Lane 4: Dimension Content (Emberdeep & The Hollow)

**Module:** `godot/scripts/dimension_content.gd` (`class_name DimensionContent extends RefCounted`)  
**Branch:** `contrib/gemini/dimension-content`  
**Base:** `main @ f7bb93a` (`v0.23.18`)  
**Status:** Standalone module; **zero edits to `godot/scripts/main.gd`**.

## Godot 4.8 `class_name` Trap Fix

When integrating into callers or test harnesses, never shadow the class name with the preload constant:

```gdscript
const DimensionContentMod := preload("res://scripts/dimension_content.gd")
```

Inside `static func selftest() -> Array`, this module uses `load("res://scripts/dimension_content.gd")` with untyped variables (no `DimensionContent.new()`).

## Scope & Clean-Room Original Dark-Fantasy Content

**Strict no-boss rule:** Every structure, mob, and loot table explicitly declares `"has_boss": false`. There are zero boss rooms and zero bosses.

### 1. Structures (4 Emberdeep + 4 The Hollow)

- **Emberdeep:** `obsidian_causeway`, `slag_foundry`, `cinder_bridge_tower`, `ash_reliquary`
- **The Hollow:** `pale_archway`, `veil_cistern`, `echo_belltower`, `hollow_library`
- Fields on every structure: `id`, `name`, `dimension`, `size_xyz`, `palette`, `connectors`, `loot_table_id`, `claim_radius`, `min_spacing`, `biome_tags`, `has_boss: false`.

### 2. Non-Boss Mobs (4 Emberdeep + 4 The Hollow)

- **Emberdeep:** `cinder_husk`, `ash_hound`, `slag_crawler`, `ember_acolyte`
- **The Hollow:** `hollow_walker`, `veil_moth`, `bone_archer`, `pale_sentry`
- Fields on every mob: `id`, `name`, `dimension`, `hp`, `attack`, `defense`, `speed`, `biome_tags`, `behavior_archetype`, `loot_table_id`, `drops`, `has_boss: false`.

### 3. Deterministic Seeded Loot Tables

- Four rarity tiers: `common`, `uncommon`, `rare`, `relic`.
- Original flavor items: `embersteel_shard`, `embersteel_ingot`, `slag_prism`, `cinder_lens`, `ash_talisman`, `voidglass_shard`, `voidglass_pane`, `grave_token`, `pale_parchment`, `echo_tuning_fork`, `veil_thread`, `hollow_codex_leaf`, and more.
- `roll_loot(table_id, seed_val, roll_count)` uses a pure integer LCG so identical seeds produce identical loot across clients with zero global RNG mutation.
- Zero burned coins (`burn_bps: 0`, `burned_coins: 0`).

### 4. Canonical `ArgutusSystems.TAX_RATES`

Preserved in integer basis points (`fascist` 1000, 7 governed 500, `oligarchy` 100, `anarchist`/`warband`/`wilderness` 0).

### 5. Federation Wire Format (`kind: 30078`)

- Tags: `[["d", "argutara-dimension-content"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", ...], ["actor-npub", ...]]`
- Content JSON: `{seq, instance, ts, type, prev, data}`
- Deduplication: bounded ring `MAX_APPLIED_IDS := 8192`.
- Conflict resolution: Last-Write-Wins `seq > ts > node_id > id`.

## Recommended Wiring Points (for Gord / Integrator)

- **World / dimension generator**: Query `get_structures_for_dimension("emberdeep" | "the_hollow")` and respect `claim_radius` / `min_spacing` / `connectors`.
- **Mob spawner**: Pull stats, biome tags, and `behavior_archetype` from `DimensionContentMod.MOBS`.
- **Chest / drop generation**: Call `roll_loot(loot_table_id, world_chunk_seed, roll_count)`.
- **Federation relay**: Route `kind: 30078` events with `d = "argutara-dimension-content"` to `import_dimension_event()`.
- **Director**: Remains `DIRECTOR_DEFAULT_ENABLED := false`.

## Honest Cuts / Pending Local Checks

- No Godot 4.8 binary is installed in the sandbox VM, so live headless `selftest()` execution is pending on a Godot 4.8 host.
- Actual voxel block placement geometry and 3D mesh/rig assets for the 8 mobs are deferred to the rendering/asset pipeline.
- Schnorr `sig` verification/signing belongs in Gord's relay layer.
- Integration into `godot/scripts/main.gd` is intentionally omitted per strict contributor rules.
