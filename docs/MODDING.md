# Modding Argutara

Modding-first, MIT, everything open source even the algorithm.

Tiers: (1) data packs — blocks/items/recipes/biomes as data, no code;
material-defined variants auto-generated (define material -> stairs/
slab/wall/fence/gate/door/trapdoor/button/plate). (2) sandboxed Lua
scripts (user://mods/<dir>/mod.toml + main.lua; no FS/network,
instruction quota). (3) native
Rust modules on the public mod API. First-party Argutus systems
(Factions, Companies, Market, NPCs, Races, Faith, Justice, Crown,
Tournaments, MMO, Sorcery) are built on the same API — if the API
can't build Factions and Companies, it isn't done.

World sharing carries required-mod manifest (id/version/where to get
it); missing mods warn + error placeholders preserve ids.
Party levels, texture packs, shader packs, translation packs
(user://lang/<code>.json), and worlds all share via relay kind-30078.
Examples: mods/example-mod/, mods/example-mods/ (grave-garden,
ember-tools). Jade-style info providers and Bukkit-shaped shim
(godot/scripts/bukkit_shim.gd) are mod API hooks.

## Lua content is applied, not just registered

`argutus.register_block/item/recipe` feed the real game registry
(lua_mods.gd `apply_registry`, wired in main.gd): blocks are
placeable with def hardness/light/texture/tint/drops, items are
holdable (food/damage), recipes are craftable. References are
namespaced (`mymod:thing`), vanilla is `argutus:<slug>`, raw numeric
ids also work. Chunk cells are one byte and vanilla owns nearly all
of it, so the first 12 mod blocks (id-sorted) get real byte slots;
further blocks are placeholders — byte 255 in the world plus their
namespaced id in the save sidecar — still placeable, breakable for
the right drop, and restored if slots free up. Saves record the
registry allocation (`# modalloc` lines) and reconcile on load, so
adding/removing mods renumbers safely instead of reinterpreting
saved bytes: removed content becomes named placeholders, never
silently turns into something else.
