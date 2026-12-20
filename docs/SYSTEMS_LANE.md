# SYSTEMS lane: pathfinding, LOD horizon, maps, schematics, relay mods

Five modules under `godot/scripts/`, thin hooks in `main.gd`
(`sys_setup` / `sys_tick` / `sys_selftest` + command cases). Every
module carries a `selftest()` that runs in the headless suite
(`-- --selftest`) and standalone. Infinite map throughout: nothing
here stores terrain, everything samples the deterministic
height/biome functions or the live chunk store.

## Pathfinding — `pathfinding.gd`

Voxel A* over feet-cells (feet + head passable, solid ground below,
or swimmable water). Diagonals with corner-cut prevention, step-up 1,
drops to `max_fall` (3), lava never enterable, thornbush/water/step
costs, expansion budget with partial-path return, goal tolerance
snapping, string-pulling smoothing, and a `Follower` steering state
with repath throttling. World access is a `get_block` Callable, so it
runs against chunks, schematics, or synthetic grids.

Consumers: hostile chase + tamed follow steering in `update_mobs`
(direct steering fallback at close range / no route). Probe:
`/path <x> <y> <z>`.

## LOD horizon — `lod_horizon.gd`

Simplified terrain rings past the meshed chunks: 48–128 blocks @
4-block cells, 128–256 @ 8, 256–512 @ 16, vertex-coloured by
biome/height/water (palette shared with the map). Inner ring tucks
under real chunks; rebuilds queue one ring per frame after moving
32+ blocks. Camera far raised to 900, fog density eased to 0.0022.
`/lod [on|off|rebuild]`, screenshot: `--shot=lod`
(`docs/lod-horizon.png`).

Honest cut: player edits and structures are not reflected at LOD
distance (height function only).

## Minimap / world map / waypoints — `map_ui.gd`

Minimap top-right (north-up, player arrow, edge-clamped waypoint
diamonds, coords), re-rendered after moving 8+ blocks. World map on
**N** or `/map`: drag pan, wheel zoom, click drops a waypoint, side
list teleports/deletes. Waypoints persist to `user://waypoints.json`;
`/waypoint [name]`, `/waypoint list|tp <name|#>|del <name|#>`.
Teleport is singleplayer/host only. Screenshot: `--shot=map`.

Honest cuts: map terrain is height-function only (edits not shown);
waypoints are global, not per-world yet; no controller binding for
the world map yet (keyboard/mouse + commands).

## Schematics — `schematics.gd`

Capture/paste voxel regions with rotate (quarter turns) and mirror,
palette + RLE JSON (`argutara-schematic` v1, max 128/dim, 64³
volume). Unknown block ids (>254) survive in the file and are
skipped-with-a-report on paste. Builder-tool clipboard interop
(`from_clipboard` / `to_clipboard`).

Commands: `/schem export <name> [radius]` (uses builder selection
when set), `/schem import <name> [rotate]`, `/schem list`,
`/schem publish <name> [private]`, `/schem fetch <npub> <id>`.
Files live in `user://schematics/<id>.json`. Relay form: kind-30078,
`d=argutara-schematic:<id>`, `t=argutara-schematic`; private uses the
world-sync AES scheme. Paste writes non-air cells only unless
`include_air` is set in code.

## Relay mod browser — `relay_mods.gd`

`/modbrowser` (or `/mods browse`) opens the panel: search, bundled +
relay listings merged, detail pane, install. Listings are signed
kind-30078 events (`d=argutara-mod:<id>`, `t=argutara-mod`) fetched
over the existing relay socket; `/mods installed`,
`/mods publish <id>` packages `user://mods/<id>`.

Security boundary: only the data tier installs from the relay —
`mod.toml` + `data/*.toml|json|txt|md`, ≤512 KB total, per-file
sha256 verified before writing, path traversal rejected, code files
rejected. Installs land in `user://mods/<id>/` and apply on next
world load (no live data-pack loader yet). Screenshot: `--shot=mods`.
