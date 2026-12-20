# Argutara Mounts (`godot/scripts/mounts.gd`)

Round 6, Lane 7 standalone module. Adds dark-fantasy mount species, a trust-based taming state machine, lossless saddle/barding gear slots, biome- and encumbrance-aware stat resolution, `actor_npub` ownership/stable registry, UI snapshot data, and Nostr-style federation event serialization.

## Preload Convention (Godot 4.8 `class_name` Trap Fix)

Never shadow `class_name Mounts` with a `const Mounts := preload(...)`. Always alias the preload with the `*Mod` suffix:

```gdscript
const MountsMod := preload("res://scripts/mounts.gd")
var mounts_sys = MountsMod.new("realm-01", "node-west")
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/mounts.gd")` and untyped variables (no `Mounts.new()`).

## Species Catalog

| Species ID | Name | Biome | Temper | Preferred Feed | Base Speed / Sprint | Jump / Swim |
| --- | --- | --- | --- | --- | --- | --- |
| `warhorse` | Ironshod Warhorse | `ashen_plains` | `steadfast` | `oats_bundle` | 9.2 / 13.4 | 2.4 / 3.2 |
| `steppe_courser` | Steppe Courser | `amber_steppe` | `skittish` | `honeyed_millet` | 11.4 / 16.8 | 2.8 / 3.8 |
| `marsh_strider` | Marsh Strider | `mire_fen` | `stoic` | `reed_tubers` | 7.6 / 10.6 | 2.1 / 7.4 |
| `ashland_stag` | Ashland Stag | `cinder_wood` | `proud` | `ember_lichen` | 10.5 / 15.2 | 3.9 / 4.2 |
| `crag_ram` | Crag Ram | `basalt_peaks` | `stubborn` | `frost_thistle` | 7.9 / 11.5 | 3.6 / 2.8 |
| `hollow_hound` | Hollow Hound | `gloom_hollows` | `feral` | `charred_marrow` | 10.9 / 16.0 | 3.3 / 4.9 |

No bosses are included.

## Taming State Machine

States: `wild` -> `wary` -> `calming` -> `bonding` -> `tamed` (plus `spooked` cooldown).

- `feed_mount(mount_id, feed_item_id, actor_npub, now_ts)`: increases trust `0..100` (preferred feed = `1.6x`, secondary = `1.25x`, other = `0.6x`) and restores stamina.
- `calm_mount(mount_id, actor_npub, skill_bonus, now_ts)`: clears `spooked` state and adds trust.
- `attempt_mount_tame(mount_id, actor_npub, now_ts)`:
  - At `trust >= tame_threshold`: tames immediately, assigns `owner_npub`, registers in stable (if space remains), and mounts.
  - At `trust >= 65`: partial bonding bonus (`+12`) without spooking.
  - Below `65`: spooks for `SPOOK_COOLDOWN_SEC` (`12.0s`) and lowers trust by `8`.

## Lossless Gear Slots

Slots: `saddle`, `barding`, `bridle`, `saddlebag`.

- `equip_gear(...)` validates ownership and slot match, then returns any displaced item in `displaced_item` so callers always return it to player inventory (never burned or overwritten).
- `unequip_gear(...)` returns the removed item in `returned_item` (or `null` if already empty).

## Controls Parity & Defaults

- Drop key: `G` (never remapped).
- Director mode: default `false` (`director_enabled := false`).
- KBM: `E` mount/dismount, `H` summon, `Shift` sprint, `Space` jump, `G` drop.
- Controller: West (`X`/`Square`) mount/dismount, D-Pad Up summon, `L3` sprint, South (`A`/`Cross`) jump, Hold `B`/`Circle` drop (`G` parity).
- Touch & VR labels are returned in `build_ui_snapshot(actor_npub, biome_id).controls`.

## Federation Sync Format

- Event kind: `30078`
- Tags: `[["d", "argutara-mounts"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", ...], ["actor-npub", ...]]`
- Payload: `{seq, instance, ts, type, prev, data: {mount}}`
- Deduplication cap: `MAX_APPLIED_IDS := 8192`
- Conflict resolution: Last-Write-Wins ordered strictly by `seq > ts > node_id > id`

## Recommended Wiring Points (For Integrator Only — `main.gd` Untouched)

1. Instantiate `MountsMod.new(instance_id, node_id)` during realm boot.
2. Call `resolve_stats(mount_id, current_biome_id)` when ticking mounted movement.
3. Wire `export_mount_event(...)` to the relay publisher and `import_mount_event(...)` to the `kind: 30078` `argutara-mounts` handler.
4. Persist `to_dict()` / `from_dict()` inside realm save snapshots.
5. Pass `build_ui_snapshot(actor_npub, biome_id)` into the stable/mount HUD panel.
