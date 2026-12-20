# Data Pack Examples (`data-pack-examples`)

Four complete, valid, MIT-licensed sample data packs demonstrating Argutara's public modding API (Round 7, Lane 8), embedded as pure JSON-safe Dictionaries so zero disk I/O is required during `selftest()`.

## License & Originality

MIT-licensed, clean-room implementation. Zero references to proprietary voxel titles or texture packs. Strictly boss-free (`has_boss: false` enforced by the validator); `director_enabled` defaults to `false`.

## Godot 4.8 `class_name` Preload Convention

Do **not** shadow `class_name DataPackExamples` with a matching `const` preload. Always alias the preload with the `*Mod` suffix:

```gdscript
const DataPackExamplesMod := preload("res://scripts/data_pack_examples.gd")
var packs := DataPackExamplesMod.new("node-alpha", "inst-main", actor_npub)
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/data_pack_examples.gd")` and untyped variables so headless execution never triggers the `class_name` trap.

## Embedded Sample Packs

1. **`sample:ashland_flora`** — Custom dark-fantasy plants (`sample:cinder_briar`, `sample:pale_asphodel`), alchemical reagents (`sample:soot_petal`, `sample:asphodel_dew`), and harvest drop tables.
2. **`sample:embersteel_smithing`** — Custom furnace smelting recipe (`sample:smelt_embersteel_ingot`), anvil crafting patterns, and balanced embersteel tool stats (`sample:embersteel_pick`, `sample:embersteel_cleaver`).
3. **`sample:frontier_ruin_loot`** — Structure template metadata (`sample:watchtower_hollow`, `has_boss: false`) and weighted chest loot table (`sample:loot_watchtower_chest`, `has_boss_drop: false`).
4. **`sample:hearth_festival_pack`** — Seasonal festival event (`sample:lantern_vigil`, `director_required: false`, `has_boss: false`), NPC dialogue barks (`sample:bark_lantern_keeper`), and ambience cue override (`sample:cue_hearth_vigil`).

## Manifest Validator Rules

`DataPackExamplesMod.validate_pack(pack)` verifies:
- Required keys: `id`, `name`, `version`, `license`, `api_version`, `author`, `has_boss`, `content`
- Namespaced `id` (`<namespace>:<slug>`)
- Semantic `version` (`X.Y.Z`)
- Strict `license == "MIT"` (rejects GPL/proprietary/missing licenses)
- Supported `api_version == "0.23"`
- Rejects `has_boss: true` at pack level and `has_boss` / `has_boss_drop` at entry level
- Rejects unknown content categories or empty/zero-weight loot tables

## API Overview

- **Samples:** `sample_ashland_flora()`, `sample_embersteel_smithing()`, `sample_frontier_ruin_loot()`, `sample_hearth_festival_pack()`, `get_all_sample_packs()`
- **Validation:** `validate_pack(pack)`
- **Loader / Merger:** `load_pack(pack)`, `merge_packs(packs)`, `get_merged_registry()`, `get_conflicts()`, `loaded_pack_ids()`
- **Federation:** `export_pack_event(pack, ts, ev_type)`, `import_pack_event(event)`
- **Persistence:** `to_dict()`, `from_dict(d)`
- **Selftest:** `DataPackExamplesMod.selftest() -> Array`

## Federation Wire Format

Events use Nostr-compatible `kind: 30078` with tags:

- `["d", "argutara-data-pack-examples"]`
- `["t", "argutus-fed"]`
- `["node", "<node_id>"]`
- `["idempotency-key", "<sha256-prefix>"]`
- `["actor-npub", "<npub>"]`

Content payload: `{seq, instance, ts, type, prev, data}`. Conflicts resolve via Last-Write-Wins ordered strictly by `seq > ts > node_id > id`. Duplicate event IDs are rejected against the bounded `MAX_APPLIED_IDS := 8192` set.

## Wiring Points (Not Modified Here)

1. **`godot/scripts/main.gd` (integrator-owned):** instantiate `DataPackExamplesMod` and call `merge_packs(DataPackExamplesMod.get_all_sample_packs())` to seed dev/demo registries.
2. **Content Pack Loader (`content_packs.gd`):** feed external JSON manifests from disk through `validate_pack()` before registration.
3. **Federation Relay (`federation_sync.gd`):** sign outgoing `export_pack_event()` payloads with Schnorr `sig` in the relay layer and route incoming `d = "argutara-data-pack-examples"` events to `import_pack_event()`.
