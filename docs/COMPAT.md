# Compatibility — Minecraft, Luanti/VoxeLibre, Terasology, Veloren

Same pattern everywhere: import what formats allow, honest loss report,
never claim more than shipped. Original code; formats are interop, not
copied assets. Study notes + licenses: docs/CLEANROOM.md.

## Texture packs
- **Minecraft** resource packs: import (zip drop), block-name mapping,
  biome tint. (Slice 2)
- **Luanti / VoxeLibre** texture packs: import — `default_*.png` /
  `wool_*.png` / `farming_*.png` names mapped per-texture in
  `LUANTI_MAP` (godot/scripts/texture_packs.gd); partial packs fall
  back per-texture to built-in. Drop the pack zip/folder in like any pack.
- **Terasology** assets: `assets/textures/<name>.png` generic names are
  picked up by the same loader where names coincide; coverage is
  partial and reported by the loaded/total count on pack select.
- **Export**: `TexturePacks.export_luanti_pack(dir)` writes the
  built-in pack as a Luanti texture pack (`default_*.png` +
  `texture_pack.conf`). Loss: Argutus-only textures (sorcery/machine
  blocks) have no Luanti equivalent and are skipped.

## Worlds
- **Minecraft** Java worlds: import + export with loss reports
  (docs/MINECRAFT_EXPORT.md). Paper servers: world/player/config
  import, command compatibility, plugin porting reports
  (docs/SERVER_IMPORT.md) — plugins do not run unmodified.
- **Luanti** worlds: feasible, not yet shipped. `map.sqlite` MapBlocks
  (16^3, v29 zstd + name<->id mapping) make this a node-name mapping
  problem; `.mts` schematics are the planned proof-of-concept first.
  Loss would mirror Minecraft import: entities/metadata/node timers
  dropped or placeholdered with a report.
- **Terasology / Veloren** worlds: no importer; formats are
  engine-specific with no stable interchange spec. Texture/asset
  import only where names coincide.

## Mods
- Luanti Lua mods and Terasology modules do **not** run unmodified.
  Planned Luanti-shaped Lua API (see CLEANROOM adoption queue) covers
  simple register_*-style mods via a shim, labeled honestly per mod.
- Argutus mods: data packs + manifest today; Lua runtime queued.

## Identity
- Nostr npub is the account everywhere in Argutus; Minecraft accounts
  link via `/market linknpub` DM proof. Luanti/Terasology have no
  Nostr identity to bridge.
