# Worldedit Tools (`worldedit-tools`)

Pure-data world-editing toolkit for Argutara (Round 7, Lane 7). Produces sparse block-diff Dictionaries with zero direct world mutation, keeping memory bounded on infinite maps.

## License & Originality

MIT-licensed, clean-room implementation. Zero references to proprietary voxel titles or texture packs. No bosses; `director_enabled` defaults to `false`.

## Godot 4.8 `class_name` Preload Convention

Do **not** shadow `class_name WorldeditTools` with a matching `const` preload. Always alias the preload with the `*Mod` suffix:

```gdscript
const WorldeditToolsMod := preload("res://scripts/worldedit_tools.gd")
var tools := WorldeditToolsMod.new("node-alpha", "inst-main", actor_npub)
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/worldedit_tools.gd")` and untyped variables so headless execution never triggers the `class_name` trap.

## Safety Caps (Infinite Map Safe)

| Constant | Default | Purpose |
| --- | --- | --- |
| `MAX_SELECTION_VOLUME` | `65536` | Rejects cuboid ops exceeding 64k voxels |
| `MAX_SELECTION_AXIS_SPAN` | `256` | Caps X/Y/Z axis length per selection |
| `MAX_BRUSH_RADIUS` | `16` | Caps brush radius for all 5 brush types |
| `MAX_UNDO_DEPTH` | `64` | FIFO-bounds both undo and redo stacks |
| `MAX_CLIPBOARD_BLOCKS` | `65536` | Bounds non-air blocks held in clipboard |
| `MAX_APPLIED_IDS` | `8192` | Bounds Federation deduplication cache |

## API Overview

- **Selection:** `set_pos1(p)`, `set_pos2(p)`, `clear_selection()`, `has_selection()`, `selection_bounds()`, `selection_size()`, `volume()`, `expand(dir, amount)`, `contract(dir, amount)`
- **Claim Protection:** `set_claim_authorizer(callback, enforce = true)`, `set_allowed_claims(claims, enforce = true)`, `clear_claim_authorizer()`, `is_position_authorized(p)`, `is_region_authorized(mn, mx)`
- **Operations (pure sparse diffs):** `fill(world_state, block_id, ts)`, `replace(world_state, target_block, new_block, ts)`, `hollow(world_state, wall_block, interior_block, ts)`, `copy(world_state, origin, use_pos1_as_origin)`, `paste(world_state, target_origin, skip_air, ts)`
- **Brushes:** `apply_brush(world_state, brush_type, center, radius, block_id, options, ts)` supporting `"sphere"`, `"cylinder"`, `"cube"`, `"smooth_mask"`, and `"scatter"`
- **Undo / Redo:** `undo()`, `redo()`, `undo_depth()`, `redo_depth()`, `invert_diff(diffs)`, `apply_diff_to_snapshot(world_state, diffs)`
- **Federation:** `export_edit_event(op_name, diffs, ts)`, `import_edit_event(event)`
- **Persistence:** `to_dict()`, `from_dict(d)`
- **Selftest:** `WorldeditToolsMod.selftest() -> Array`

## Sparse Diff Format

Every editing operation returns `{ok, op, count, rejected, diff}` where `diff` maps `"x,y,z"` coordinate strings to:

```json
{
  "before": "air",
  "after": "ash_slate"
}
```

## Federation Wire Format

Events use Nostr-compatible `kind: 30078` with tags:

- `["d", "argutara-worldedit-tools"]`
- `["t", "argutus-fed"]`
- `["node", "<node_id>"]`
- `["idempotency-key", "<sha256-prefix>"]`
- `["actor-npub", "<npub>"]`

Content payload: `{seq, instance, ts, type, prev, data}`. Conflicts resolve via Last-Write-Wins ordered strictly by `seq > ts > node_id > id`. Duplicate event IDs are rejected against the bounded `MAX_APPLIED_IDS := 8192` set.

## Wiring Points (Not Modified Here)

1. **`godot/scripts/main.gd` (integrator-owned):** instantiate `WorldeditToolsMod`, bind a read-only voxel lookup wrapper when constructing `world_state` snapshots, and apply returned `diff` dictionaries inside the authoritative chunk writer.
2. **Claim Protection (`claim_protection.gd`):** pass a `Callable(pos: Vector3i, npub: String) -> bool` into `set_claim_authorizer()` so unauthorized edits are denied before diffs are returned.
3. **Federation Relay (`federation_sync.gd`):** sign outgoing `export_edit_event()` payloads with Schnorr `sig` in the relay layer and route incoming `d = "argutara-worldedit-tools"` events to `import_edit_event()`.
