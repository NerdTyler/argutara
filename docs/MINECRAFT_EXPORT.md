# Minecraft export/import

Original code, format interoperability only, no Mojang assets.

Export: Minecraft Java world folder (level.dat gzipped NBT + Anvil
region .mca, palette sections, DataVersion 3465). Before export the
game shows a world-specific loss report (sorcery/corruption,
factions/claims, modded blocks, custom mobs/NPCs, machines, economy,
Nostr identity/permissions, lossy biome/variant/dyed mappings,
inventory) and the user confirms. One-way copy; original untouched.

Import: reads Java world folder palette sections (modern format;
older formats reported unsupported), maps blocks, unknown/modded ->
error placeholders (block 255) with location report and original
names preserved in a sidecar for re-export restore. Creates a new
Argutus world, never overwrites. Conversion report lists mapped /
placeholdered / dropped (entities, redstone, block entities).

Mapping: see TO_MC table in godot/scripts/minecraft_format.gd
(grass/dirt/stone/logs/planks/ores/village blocks/machines->nearest/
water/lava/ice/kelp/coral; crops->wheat, variants->material cube,
dyed->white wool — all lossy and reported).
