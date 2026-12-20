# Dungeon Generator (`dungeon-generator`)

Deterministic, seeded dungeon room-graph generator for Argutara (Round 5, Lane 5). Pure `RefCounted` GDScript data/logic module with zero filesystem or save-path I/O.

## Design Rulings

- **No final-guardian encounters or arenas:** Every dungeon graph root and every room explicitly carries `has_boss: false`. Progression terminates in a `reliquary_vault`.
- **Infinite map support:** Seeds hash `(world_seed, chunk_x, chunk_z, depth)` using signed integer coordinates.
- **Director auto-run:** `DIRECTOR_AUTO_RUN := false` (default OFF).
- **Clean-room dark fantasy naming:** Original themes (`ashfen_crypt`, `sunken_cloister`, `ironroot_warren`, `gloomspire_vault`, `saltmire_catacomb`) and original loot IDs. MIT-compatible.

## Godot 4.8 `class_name` Trap Fix

Never shadow `class_name DungeonGenerator` with a `preload` of the same name. Rename preloads with the `*Mod` suffix:

```gdscript
const DungeonGeneratorMod = preload("res://scripts/dungeon_generator.gd")

func make_dungeon(world_seed: int, cx: int, cz: int) -> Dictionary:
	var gen := DungeonGeneratorMod.new()
	return gen.generate_dungeon(world_seed, cx, cz, 2, 9, 0.3)
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/dungeon_generator.gd")` and untyped variables so headless execution never triggers a `class_name` resolution error.

## Module API

- `generate_dungeon(world_seed, chunk_x, chunk_z, depth=1, room_count=8, loop_chance=0.25, theme_id="") -> Dictionary`
  - Builds a connected spanning tree (`room_0` = `entrance`, farthest BFS room = `reliquary_vault`) plus optional loop corridors (Manhattan distance `<= 2`).
- `build_trap_spec(trap_type, depth, room_index, trap_index) -> Dictionary`
  - Supported traps: `spike_plate`, `ember_vent`, `snare_wire`, `blight_mist`, `falling_slate`.
- `select_loot_tier(depth, distance, is_vault) -> String`
  - Depth- and distance-scaled tier selection: `tier_1` .. `tier_4`.
- `roll_loot(rng, tier_id, roll_count=2) -> Array`
- `validate_graph(graph) -> Dictionary`
  - Verifies unique IDs, single entrance, single `reliquary_vault`, valid traps/tiers, no self-loops/duplicates, full BFS connectivity, and `has_boss == false` on the root and every room.
- `build_ui_snapshot(graph, discovered_room_ids=[], player_room_id="") -> Dictionary`
  - Returns normalized minimap bounds, fog-of-war nodes/links, and KBM/controller binding hints.
- `export_dungeon_event(graph, actor_npub, node_id="argutara", idempotency_key="", prev_id="", ts_unix=0) -> Dictionary`
- `import_dungeon_event(event) -> Dictionary`
- `to_dict() -> Dictionary` / `from_dict(data: Dictionary) -> void`
- `static func selftest() -> Array`

## Federation Sync

- Event kind: `30078`
- Tags: `[["d", "argutara-dungeon-generator"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem], ["actor-npub", actor_npub]]`
- Envelope: `{seq, instance, ts, type, prev, data}`
- Conflict resolution: Last-Write-Wins ordered by `seq > ts > node_id > id`
- Deduplication cap: `MAX_APPLIED_IDS := 8192`

## Wiring Points (for Integrator)

1. Preload as `DungeonGeneratorMod` in the world/chunk streaming controller (do not touch `godot/scripts/main.gd` directly in this lane).
2. Call `generate_dungeon(world_seed, chunk_x, chunk_z, depth)` when a dungeon entrance marker spawns on a chunk.
3. Pass `build_ui_snapshot(...)` into the minimap HUD panel.
4. Route `export_dungeon_event(...)` / `import_dungeon_event(...)` through the federation sync relay.
5. Run `DungeonGeneratorMod.selftest()` in headless QA; expect an empty `Array`.
