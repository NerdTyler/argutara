# Texture packs

Three routes, one loader. Switch packs in the menu or with **T** in game.
Missing textures fall back to the built-in tile, so partial packs work.

## 1. Built-in pack (default)

Original 32× dark-fantasy textures painted in code
(`godot/scripts/texture_packs.gd`), in the spirit of **DokuCraft Dark** —
the pack on the Argutus Minecraft servers: muted, painterly, gritty,
dark outlines. No third-party art ships with the game.

## 2. Import a Minecraft resource pack

Drop a Minecraft resource pack `.zip` onto the game window — for example
your own **DokuCraft Dark** zip — or launch with:

```
ArgutusVoxel.exe -- --texturepack=C:\path\to\Dokucraft-Dark.zip
```

The zip is copied into the pack folder and applied. The loader reads
`assets/minecraft/textures/block/*.png` and maps Minecraft names to
Argutus textures (spruce preferred for the pine look):

| Argutus | Minecraft candidates |
|---|---|
| grass_top | grass_block_top |
| grass_side | grass_block_side |
| dirt | dirt |
| stone | stone |
| cobble | cobblestone |
| log_side | spruce_log, oak_log, dark_oak_log |
| log_top | spruce_log_top, oak_log_top, dark_oak_log_top |
| leaves | spruce_leaves, oak_leaves, dark_oak_leaves |
| sand | sand |
| planks | spruce_planks, oak_planks, dark_oak_planks |
| ember | magma_block, glowstone |
| workbench_top | crafting_table_top |
| workbench_side | crafting_table_side |
| furnace_side | furnace_front |
| furnace_top | furnace_top |

Grass and leaves get a biome tint applied, like Minecraft does — the raw
textures are grayscale. Verified with the servers' DokuCraft Dark
1.21.1 zip: 15/15 textures loaded.

You import packs you already have; the game never redistributes them.

## 3. Make your own pack

A folder or `.zip` in the pack folder containing:

```
mypack/
  pack.txt            (optional, first line = display name)
  textures/
    grass_top.png
    grass_side.png
    dirt.png
    stone.png
    cobble.png
    log_side.png
    log_top.png
    leaves.png
    sand.png
    planks.png
    ember.png
    workbench_top.png
    workbench_side.png
    furnace_side.png
    furnace_top.png
```

- 32×32 PNGs ideal; any size is scaled (nearest-neighbor).
- Alpha is honored (leaves can have see-through gaps).
- Only include the textures you changed — the rest fall back to built-in.
- A Minecraft-format pack (section 2 layout) also works as a user pack.

Pack folder location: shown in the menu when you switch packs
(`user://texturepacks/` — on Windows,
`%APPDATA%\Godot\app_userdata\Argutus Voxel\texturepacks\`).

See `texturepacks/example-pack/` in the repo for a starting point.
