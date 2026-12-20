# Structure Pack 2 (`structure-pack-2`)

**Lane:** Remaining Lane 6 (`contrib/gemini/structure-pack-2`, base `main` @ `f7bb93a` / `v0.23.18`)  
**Module:** `godot/scripts/structure_pack_2.gd` (`class_name StructurePack2 extends RefCounted`)  
**License:** MIT (clean-room original definitions)

## Design Rulings

- **Infinite map:** Deterministic chunk-seeded placement with `min_spacing` checks and no world-size caps or fake LOD.
- **No bosses / no boss arenas:** Every template declares `has_boss: false`, and `validate_template()` rejects any template with `has_boss != false` or forbidden boss/arena tokens. Boss encounters are deferred to a later combat update.
- **Director auto-run default OFF:** `DIRECTOR_AUTORUN_DEFAULT := false`.
- **Original dark-fantasy naming:** Zero third-party voxel game names, assets, or palette references.
- **Pure in-memory serialization:** Zero `FileAccess` or `user://` I/O inside `structure_pack_2.gd`.

## Godot 4.8 `class_name` Trap Fix (Mandatory)

Do **not** shadow `class_name StructurePack2` with a same-named `preload` constant. Always alias the preload as `StructurePack2Mod`, and use untyped `load()` inside selftest paths:

```gdscript
const StructurePack2Mod := preload("res://scripts/structure_pack_2.gd")
```

For headless selftest invocation:

```gdscript
var _sp2_script = load("res://scripts/structure_pack_2.gd")
var _sp2_failures = _sp2_script.selftest()
```

## Template Catalog (13 Templates)

### Castles (4)
| Template ID | Name | `size_xyz` | `claim_radius` | `min_spacing` | `loot_table_id` | `has_boss` |
| --- | --- | --- | ---: | ---: | --- | --- |
| `border_keep` | Border Keep | `[25, 18, 25]` | 28 | 192 | `castle_frontier_cache` | `false` |
| `watch_bastion` | Watch Bastion | `[17, 24, 17]` | 20 | 144 | `castle_watch_armory` | `false` |
| `gatehouse_fort` | Gatehouse Fort | `[29, 16, 15]` | 24 | 176 | `castle_toll_vault` | `false` |
| `citadel_courtyard` | Citadel Courtyard | `[35, 20, 35]` | 36 | 256 | `castle_courtyard_stores` | `false` |

### Ruins (4)
| Template ID | Name | `size_xyz` | `claim_radius` | `min_spacing` | `loot_table_id` | `has_boss` |
| --- | --- | --- | ---: | ---: | --- | --- |
| `sunken_cloister` | Sunken Cloister | `[23, 12, 23]` | 20 | 128 | `ruin_cloister_relics` | `false` |
| `broken_aqueduct` | Broken Aqueduct | `[31, 14, 9]` | 18 | 136 | `ruin_mason_satchel` | `false` |
| `ashen_belltower` | Ashen Belltower | `[13, 26, 13]` | 16 | 120 | `ruin_belltower_coffer` | `false` |
| `collapsed_library` | Collapsed Library | `[25, 13, 19]` | 22 | 140 | `ruin_archive_scrolls` | `false` |

### Modular Dungeon Rooms (5)
| Template ID | Name | `size_xyz` | Connectors (unrotated) | `loot_table_id` | `has_boss` |
| --- | --- | --- | --- | --- | --- |
| `crypt_hall` | Crypt Hall | `[15, 7, 15]` | N/S: `stone_arch`, `corridor`; E/W: `iron_gate`, `corridor` | `dungeon_crypt_cache` | `false` |
| `pillared_vault` | Pillared Vault | `[17, 9, 17]` | N/S: `stone_arch`, `wide_arch`; E/W: `stone_arch` | `dungeon_vault_chest` | `false` |
| `ossuary_corridor` | Ossuary Corridor | `[7, 5, 13]` | N/S: `corridor`, `stone_arch` | `dungeon_ossuary_urns` | `false` |
| `ember_furnace_room` | Ember Furnace Room | `[15, 8, 13]` | N: `iron_gate`, `corridor`; E: `iron_gate`, `slag_duct`; S: `stone_arch` | `dungeon_furnace_scrap` | `false` |
| `reliquary_alcove` | Reliquary Alcove | `[11, 7, 11]` | S: `stone_arch`, `corridor`, `iron_gate` | `dungeon_reliquary_offerings` | `false` |

## Integration Hooks (for Gord)

This patch does **not** edit `godot/scripts/main.gd`. Wire these points during integration:

### 1. `site_gen.gd`
Use `StructurePack2Mod.plan_landmark_placement(world_seed, chunk_x, chunk_z, biome_id, group, existing_placements)` during surface landmark evaluation, and `StructurePack2Mod.plan_dungeon_layout(dungeon_seed, room_count, biome_id)` when expanding an underground dungeon entry into modular rooms.

### 2. `world_content2.gd`
Register loot table keys listed above (`castle_*`, `ruin_*`, `dungeon_*`) against `content_packs.gd` item pools and map palette tokens (`ashlar_basalt`, `moss_damp_limestone`, `sepulcher_stone`, etc.) to Argutara voxel block IDs.

### 3. `main.gd` — `save_world` (line 11521)
```gdscript
data["structure_pack_2"] = structure_pack_2.to_dict()
```

### 4. `main.gd` — `load_world` (line 11747)
```gdscript
if data.has("structure_pack_2"):
	var _sp2_script = load("res://scripts/structure_pack_2.gd")
	structure_pack_2 = _sp2_script.from_dict(data["structure_pack_2"])
```

### 5. `main.gd` — `sys_selftest` (after line 16006)
```gdscript
var _sp2_script = load("res://scripts/structure_pack_2.gd")
var _sp2_errs = _sp2_script.selftest()
for _err in _sp2_errs:
	failures.append("structure_pack_2: %s" % str(_err))
```

### 6. Federation Relay Hook
- **Event kind:** `30078`
- **Tags:** `[["d", "argutara-structures"], ["t", "argutus-fed"], ["node", node_id]]`
- **Envelope:** `{seq, instance, ts, type, prev, data}` plus `event_id`
- **Event types:** `structure_placed`, `structure_discovered`
- **Dedup cursor:** `MAX_APPLIED_IDS := 8192` (FIFO eviction)
- **Conflict resolution:** LWW ordered by `seq > ts > node_id > event_id`
- **Node IDs:** defaults to `"argutara"` (compatible with `"vanilla"` and `"hybrid"` peers)

Route incoming `kind: 30078` events matching `d == "argutara-structures"` and `t == "argutus-fed"` into:

```gdscript
var res = structure_pack_2.import_federation_event(evt)
```

Export outbound placement/discovery records with:

```gdscript
var outbound = structure_pack_2.export_federation_events()
```

## Public API Summary

- Static catalog & query: `get_templates()`, `get_template(template_id)`, `list_template_ids(group)`, `templates_for_biome(biome_id, group)`
- Connector & rotation helpers: `rotate_connectors(dir_input, quarter_turns)`, `connectors_compatible(tags_a, tags_b)`, `can_attach_room(tpl_a, rot_a, dir_from_a, tpl_b, rot_b)`
- Validation: `validate_template(tpl)`, `validate_pack(catalog)`
- Deterministic planners: `plan_dungeon_layout(seed_val, room_count, biome_id)`, `plan_landmark_placement(seed_val, chunk_x, chunk_z, biome_id, group, existing_placements)`
- Registry & sync: `register_placement(...)`, `get_placement(id)`, `list_placements()`, `build_fed_event(...)`, `export_federation_events()`, `import_federation_event(evt)`, `import_federation_batch(events)`
- Persistence: `to_dict()`, `from_dict(d)`
- Self-test: `selftest() -> Array` (returns `[]` when all checks pass)
