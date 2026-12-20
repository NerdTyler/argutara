# Easy modding: creator wizard, templates, tutorials, publish

Design doc. **Live today** is marked as such; everything else is a spec,
not a claim. The rule from docs/MODDING.md holds throughout: modding-first,
MIT, everything open source even the algorithm, and first-party Argutus
systems are built on the same public API — if the API can't build
Factions and Companies, it isn't done. Easy modding must not become a
second, weaker API: the wizard emits exactly the files a hand-written mod
has (`user://mods/<id>/mod.toml` + `main.lua` + `data/`), so anything the
wizard makes, you can open, read, and edit. No wizard-only format.

## What is live today (build on this, don't re-spec it)

- **Data tier**: `mod.toml` + `data/*.toml|json|txt|md`. The only tier
  that installs from relay listings (kind-30078, `d=argutara-mod:<id>`,
  hash-verified, 512 KiB total / 256 KiB per file / 64 files —
  `godot/scripts/relay_mods.gd`). Material-defined variants
  (stairs/slab/wall/fence/...) are the data-tier design in MODDING.md.
- **Lua tier**: sandboxed Lua subset (`godot/scripts/lua_mods.gd`, no
  filesystem/network, instruction quota, fault quarantine).
  `argutus.register_block/item/recipe` feed the real registry — blocks
  placeable (hardness/light/texture/tint/drops), items holdable
  (food/damage), recipes craftable; hooks `block_break`, `block_place`,
  `tick`, `player_join`, `player_leave`, `player_chat`, `load`, `unload`
  (break/place/chat cancellable); `argutus.register_command`, `argutus.log`.
  First 12 mod blocks get byte slots, rest are save-safe placeholders.
- **Converter**: `tools/mod_converter.py` (docs/MOD_CONVERTER.md) turns a
  Forge/Fabric jar's data tier into the above + a porting brief.
- **Relay mod browser**: search/list/detail/install for data-tier listings.

Not live: entity/model registration, custom GUI, particles, mod sounds,
worldgen hooks, persistent mod storage, relay install of code. Specs below.

## In-game creator wizard (design)

Entry: Mods screen -> "Create mod". One flow, five steps, every step
skippable back to a live preview; the wizard writes real files on Finish
(and "Open folder" / "Edit main.lua" are always one click away).

1. **Identity** — name (id auto-derived, editable, validated against
   `[a-z][a-z0-9_]{1,31}` + not colliding with installed mods), version
   `0.1.0`, description, side (both/server/client). Emits `mod.toml` +
   `mod.json`.
2. **Template** — pick one (below) or Blank. Template choice only seeds
   files; it is not recorded as a lock-in.
3. **Content editors** (the heart; each is a form over one register_*):
   - *Block*: name, hardness slider, light level, texture picker (atlas
     tiles + tint color wheel), drops picker (own content / vanilla slug /
     none), drops count. Preview: isometric icon + placed cube, exactly
     as the inventory/world will render it (world sprite = icon rule).
   - *Item*: name, max stack, food value, damage, texture/tint.
   - *Recipe*: 3x3 grid picker (click cell -> content picker with search),
     output + count, bench/furnace toggles. Live validation: every ref
     resolves, no duplicate ids — same checks as
     `mod_converter.py validate`, run in-engine.
   - *Hook* (advanced, collapsed by default): event dropdown + canned
     behaviours ("log on break", "cancel break unless...", "greet on
     join", "chat command that replies") that emit readable Lua the user
     can then edit. No block-programming layer to maintain.
4. **Test** — "Test in sandbox world": loads the mod into a throwaway
   world (selftest-style hermetic save), gives the player their content,
   checklist auto-ticked as they place/break/craft. Faults surface as the
   quarantine message, in plain language, with the Lua line number.
5. **Publish** — see relay flow below; or Export folder/zip for manual
   sharing (the only route for Lua code today).

Wizard invariants: emits human-readable files with comments; never
overwrites a hand-edited file without showing a diff; re-opening an
existing mod in the wizard round-trips content it understands and leaves
unknown Lua untouched (marked "custom code — preserved").

## Templates (design; each = seed files + a 5-minute guided edit)

| template | teaches | seeds |
|---|---|---|
| `hello-block` | register_block, drops, texture/tint | 1 glowing block |
| `snack-pack` | register_item food, recipe | 1 food + shapeless recipe |
| `tool-set` | item damage, bench recipes, material variants | pick/axe/sword from one material |
| `guardian` | hooks + cancellation | block that refuses to break + log |
| `greeter` | player_join, register_command | join greeting + `/hello` command |
| `data-only` | relay-publishable tier | mod.toml + data/ only, no Lua |
| `converted` | converter output | AGENT_PORTING.md checklist as quests |

## Tutorials outline (design; in-game + docs/, same text)

1. Your first block (wizard -> files -> place/break/drop). 2. Recipes and
the bench. 3. Food, tools, damage. 4. Hooks: break/place/chat, cancelling
events. 5. Commands. 6. Data-only mods and relay publishing. 7. Porting a
Minecraft mod with the converter (honest tiers, AGENT_PORTING.md).
8. Multiplayer: required-mod manifests, placeholders, what peers without
your mod see. 9. Lua subset limits (no io/os/metatables/varargs) and the
quota — write cheap tick hooks. 10. (When live) Entities and models.

Each tutorial: goal, 10-minute build, "what the files look like", break-it
exercise, checklist. Screenshots from the real client, per house rule
that playtest visuals outrank self-tests.

## Relay publish (live constraints + design)

Live: signed kind-30078 listing, `d=argutara-mod:<id>`, `t=argutara-mod`,
files inline base64 + sha256, **data tier only** — code never installs
from a listing. Wizard Publish therefore: (a) validates (same checks as
`mod_converter.py validate` + relay caps), (b) if the mod has `main.lua`,
says so plainly and offers data-only publish (content definitions as
data) or manual export — never silently strips code, (c) signs with the
player's own key on-device (nsec never leaves it, never pasted into a
website), (d) shows the listing exactly as peers will see it before
sending. Updates are new listings under the same `d` tag; version in the
manifest is what the browser compares. Required-mod manifests in shared
worlds carry id/version/where-to-get-it, so a world can point at the
listing. Design (not live): sandboxed-Lua relay tier — install `main.lua`
from a listing only with hash pinning, quota, and an explicit per-mod
trust prompt, since the sandbox is the security boundary.

## Entity / model API spec (proposed — NOT live)

Goal: the smallest API that lets a mod add a creature and a shaped block,
in the same register_* style, without opening renderer internals.

```lua
argutus.register_entity({
  id = "mymod:ember_imp", name = "Ember Imp",
  health = 12, speed = 3.2, damage = 2,          -- numbers, clamped
  model = "mymod:ember_imp",                      -- register_model id
  drops = { {id = "mymod:ember_shard", count = 1, chance = 0.5} },
  behavior = "hostile",  -- hostile|passive|neutral|wander (behavior trees)
  spawn = { biomes = {"argutus:ashen"}, weight = 4, group = {1, 3} },
})
argutus.on("entity_death", function(ev) ... end)  -- ev: id, kind, pos, killer
argutus.on("entity_hurt", function(ev) ... end)   -- cancellable

argutus.register_model({
  id = "mymod:ember_imp",
  boxes = {  -- axis-aligned boxes in 1/16 units, texture + tint per box
    {from = {4, 0, 4}, to = {12, 12, 12}, texture = "ember", color = "#cc5522"},
    {from = {5, 12, 5}, to = {11, 18, 11}, texture = "ember"},
  },
  -- block models: same boxes, collision = "full"|"boxes"|"none"
})
```

Rules: data-only definitions (no per-frame Lua; behaviour is a named
behavior-tree preset + event hooks, tick quota untouched); server owns
entity state like existing mobs (protocol mob_state), clients render from
the model def; ids namespaced and save-safe like blocks (removed mod ->
named placeholder entity, never a silent swap); spawn tables are data so
the data tier can ship them; model boxes capped (count + volume) so a
hostile listing can't tank meshing. Open questions before building:
animation (named poses vs keyframes), hitbox vs model boxes, whether
block models may exceed one cell, and texture source (atlas tiles only
until a licensed-art route exists). Until this ships, converter reports
and tutorials must keep saying "no entity/model API yet".
