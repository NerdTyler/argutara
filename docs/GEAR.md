# Gear: armor pieces, sets, recipes, loot

Status: **module only, not wired into the live game** (Lane B,
2026-12-19, against v0.23.17). `godot/scripts/gear_systems.gd`
(`GearSystems`, `extends RefCounted`, all logic static + a thin
instance wrapper) is complete and selftested; `main.gd` was not
touched. Until the wiring below lands, the inventory armor column
is still four label-only buttons and `armor_points` is still never
assigned by worn gear — this doc is the wiring contract.

What the module provides:

- 24 armor pieces: 6 tiers × 4 slots (helmet / chestplate /
  leggings / boots), points, toughness, durability, rarity,
  enchantability, knockback resistance, display color.
- Equip validation + equip/unequip that never destroys the
  replaced piece, aggregate `totals()` (armor points capped at
  20, toughness, knockback, set-bonus modifiers).
- 2-piece and 4-piece set bonuses per tier.
- Wear (`max(1, damage/4)` per worn piece per hit), anvil-style
  unit repair (1 material = 25% durability), graveplate upgrade
  durability transfer.
- Recipes in both shapes `main.gd` already consumes (`RECIPES`
  list entries and `SHAPED_RECIPES` patterns).
- Structure-typed loot tables with rarity tiers and a
  deterministic roll.
- Tooltip lines, save-line encoding, serialize/deserialize.
- `selftest() -> Array` of failure strings (`[]` = pass), house
  convention. Verified standalone 2026-12-19: `GEAR SELFTEST PASS`
  (Godot 4.8 headless, scratch project; the module intentionally
  avoids referencing its own `class_name` so a stale global class
  cache cannot break compilation).

## Item IDs: 440–463, collision-checked

Inventory/save encoding is numeric, so pieces need numeric IDs
that collide with nothing. Occupied space at allocation time
(from `main.gd` `ITEM_*` constants, `register_variants()`, and
`lua_mods.gd`):

| Range | Owner |
|---|---|
| 0–99 | base blocks (`AIR`..`CORAL`) |
| 100–109 | early items (`ITEM_STICK`..`ITEM_RAW_IRON`) |
| 110–181 | variant blocks (`VARIANT_BASE` 110, 8 materials × 9 forms) |
| 182–245 | dyed blocks (`DYED_BASE` 182, 16 colors × 4 kinds) |
| 246–253 | stone family (`STONE_FAMILY_BASE`) |
| 254 / 255 | `SIGN_BLOCK` / `ERROR_BLOCK` |
| 260–274 | food and drops (`ITEM_BREAD`..`ITEM_BONE`) |
| 280–285 | essences (`ITEM_ESSENCE_BASE` + aspect) |
| 290–302 | sorcery + ingots (`ITEM_WAND`..`ITEM_GOLD_INGOT`) |
| 310 | `ITEM_COIN` |
| 320–325 | creature drops (`ITEM_SILK`..`ITEM_TROLL_HIDE`) |
| 330–333 | machine parts (`ITEM_GEAR`..`ITEM_SAMPLE_VIAL`) |
| 340–345 | boat / buckets / chisel / fish |
| 350–362 | tools (`ITEM_HOE`..`ITEM_ARROW`) |
| 400–410 | seeds (`SEED_BASE` + species) |
| 420–430 | produce (`PRODUCE_BASE` + species) |
| 500–999 | Lua mod items (`MOD_ITEM_BASE`..`MOD_ITEM_MAX`) |
| 1000–1255 | block item-forms (`1000 + block_id`) |
| 2000–2999 | Lua mod block items (`MOD_BLOCK_ITEM_BASE`..`MAX`) |

The only unclaimed vanilla space below the mod range is
**431–499**. Allocation:

- **440–463: armor** (this module). 431–439 stay free for
  seed/produce species growth past the current 11.
- **464–479: reserved for future gear** (trinkets, shields, …).
  Do not allocate these elsewhere.
- **480–499: unclaimed buffer** before mod items at 500.

The selftest encodes the occupied table (`OCCUPIED_RANGES`) and
fails if the gear/reserved/buffer ranges ever overlap it.

Every piece also has a namespaced ID as its stable identity —
`argutus:leather_helmet`, `argutus:graveiron_chestplate`, … —
via `nsid_for(item)` / `id_for_nsid(nsid)`. Display names are
unique, so `vanilla_slug_ids()` will also resolve the same slugs
for mod recipes once names are merged (wiring step 2).

**ID stability:** saves store numeric IDs (`# item %d %d`), so
440–463 must never be renumbered or reused for non-armor, the
same rule the seed/produce and variant ranges already live under.

Piece IDs (helmet / chestplate / leggings / boots):

| Tier | IDs |
|---|---|
| Leather | 440 / 441 / 442 / 443 |
| Verdigris Copper | 444 / 445 / 446 / 447 |
| Graveiron | 448 / 449 / 450 / 451 |
| Sunblood Gold | 452 / 453 / 454 / 455 |
| Starglass | 456 / 457 / 458 / 459 |
| Graveplate | 460 / 461 / 462 / 463 |

## Tiers

Points / toughness / durability follow the genre-standard armor
table mapped onto Argutara materials. Durability = slot base
(helmet 11, chestplate 16, leggings 15, boots 13) × tier factor.
`armor_points` caps at 20, so the top two tiers differ in
toughness / knockback / set bonus, not raw points.

| Tier | Material | Points H/C/L/B (total) | Tough./piece | Durability H/C/L/B | Rarity | Enchant. |
|---|---|---|---|---|---|---|
| Leather | Leather (267) | 1/3/2/1 (7) | 0 | 55/80/75/65 | common | 15 |
| Verdigris Copper | Verdigris Copper Ingot (300) | 2/5/4/1 (12) | 0 | 132/192/180/156 | uncommon | 14 |
| Graveiron | Graveiron Ingot (301) | 2/6/5/2 (15) | 0 | 165/240/225/195 | uncommon | 9 |
| Sunblood Gold | Sunblood Gold Ingot (302) | 2/5/3/1 (11) | 0 | 77/112/105/91 | rare | 25 |
| Starglass | Starglass Shard (352) | 3/8/6/3 (20) | 2 | 363/528/495/429 | epic | 10 |
| Graveplate | upgrade: Starglass piece + 4× Cave Troll Hide (325) | 3/8/6/3 (20) | 3 (+0.10 knockback/piece) | 407/592/555/481 | legendary | 15 |

Sunblood gold is deliberately weak-but-enchantable (the classic
gold tradeoff); graveplate is the netherite-slot upgrade tier and
keeps the worn fraction of the starglass piece it was made from
(`upgraded_durability()` — wiring must use it, see step 5).

## Set bonuses

Highest reached threshold wins; 4-piece modifier dicts repeat the
2-piece effects. `*_mult` keys multiply across sets, `*_bonus` /
`knockback_resist` add. `totals()` returns the aggregated
`modifiers` dict plus `active_bonuses` labels for the UI.

| Set | 2 pieces | 4 pieces (adds) |
|---|---|---|
| Trail Leathers (leather) | `hunger_drain_mult` 0.90 | `move_speed_mult` 1.05, `fall_damage_mult` 0.85 |
| Tideworn Mail (verdigris) | `swim_speed_mult` 1.10 | `aether_regen_mult` 1.25, `lightning_damage_mult` 0.50 |
| Gravewarden (graveiron) | `knockback_resist` +0.10 | `armor_points_bonus` +2 (→17), `toughness_bonus` +1 |
| Sunblood Radiance (sunblood) | `xp_gain_mult` 1.15 | `hollowing_gain_mult` 0.75, `veil_stability_rate_bonus` +0.25 |
| Star Chart (starglass) | `veil_stability_rate_bonus` +0.50 | `hollowing_gain_mult` 0.50, `aether_cost_mult` 0.85 |
| Crownless Plate (graveplate) | `knockback_resist` +0.10 | `toughness_bonus` +2, `fire_damage_mult` 0.50 |

Modifier keys name existing `main.gd` systems (hunger, swim
factor, fall damage, hollowing, aether, veil stability, XP) so
each one has an obvious consumption site; none are consumed yet.

Note: leather boots already have a standalone effect elsewhere —
`MinecraftRules.freeze_damage(frozen_ticks, leather_boots)`
(`minecraft_rules.gd:1061`). Wiring should pass
`slot_of(equipped.boots.item) == "boots" and tier == leather`.

## Recipes

`GearSystems.recipes()` returns 24 entries in `RECIPES` shape
(`{name, out: [id, 1], in: [[material, count]], bench: true}`);
`GearSystems.shaped_recipes()` returns the same 24 in
`SHAPED_RECIPES` shape with the classic armor patterns. Material
counts are classic: helmet 5, chestplate 8, leggings 7, boots 4
(24 per set), all at a workbench. Graveplate instead consumes
the starglass piece of the same slot + 4 troll hide (shaped:
piece center, hide corners).

## Loot by structure type

`roll_loot(structure_type, seed_value, loot_tier = 0)` is
deterministic per (structure, seed, loot tier) — a chest can be
regenerated instead of stored. Keys consume the structure
vocabularies that already exist: SiteGen villages and ruins
(`ruin_kind` watchtower/temple/fort/manor/barrow, `loot_tier`
1–5), `main.gd` dungeons, WorldContent2 stronghold / mineshaft /
monument / buried_treasure. `normalize_structure()` accepts
`"ruin:temple"`, `"Buried Treasure"`, case variants; unknown
types fall back to the generic `chest` table with `known: false`
in `loot_table()` so callers can log the miss. SiteGen's ruin
`loot_tier` (1–5) shifts weights toward stronger tiers
(selftested: tier-5 average tier rank ≥ tier-1).

Tier weights per structure (rolls, enchant chance, durability
fraction of the dropped piece):

| Structure | Rolls | Weights (leather/verdigris/graveiron/sunblood/starglass/graveplate) | Enchant | Durability |
|---|---|---|---|---|
| village | 1–2 | 60/30/10/–/–/– | 5% | 50–100% |
| watchtower | 1–2 | 30/40/25/5/–/– | 10% | 40–90% |
| manor | 1–2 | –/20/35/35/10/– | 20% | 40–95% |
| temple | 1–2 | –/–/30/40/25/5 | 35% | 35–90% |
| fort | 1–3 | –/–/55/20/20/5 | 20% | 35–90% |
| barrow | 1–2 | –/–/25/25/40/10 | 40% | 30–85% |
| ruin (generic) | 1–2 | –/35/40/20/5/– | 15% | 35–90% |
| dungeon | 1–2 | –/25/45/20/10/– | 20% | 40–95% |
| mineshaft | 1–2 | 20/45/30/5/–/– | 5% | 30–80% |
| stronghold | 1–3 | –/–/30/25/35/10 | 35% | 40–100% |
| monument | 1–2 | –/–/–/30/55/15 | 40% | 50–100% |
| buried_treasure | 1–2 | –/–/–/50/40/10 | 30% | 70–100% |
| chest (fallback) | 0–1 | 50/35/15/–/–/– | 5% | 40–100% |

Each drop: `{item, count: 1, nsid, name, tier, slot, rarity,
durability_left, max_durability, enchant_roll}`. `enchant_roll`
is only a boolean — main rolls the actual enchantment through
`content_systems.gd` (`enchant_kinds(item)` returns
`[slot, "armor"]`, matching its `applies` lists: warding/veilward
→ armor, deep_breath → helmet, featherfall → boots).

## Equipped state shape

The contract main should store:

```gdscript
equipped = {slot: {"item": id, "slot": slot, "defense": points,
                   "durability": left, "max_durability": max}}
```

`item/slot/defense/durability` are exactly the keys
`world_content2.gd apply_trim()` reads (`world_content2.gd:1338`,
slots at `:1314`), so armor trims work on these dicts unmodified.
All module functions are pure over this dict (`equip`, `unequip`,
`totals`, `apply_wear`, `validate_equipped`, …); the instance
wrapper (`gear.equip_item()`, `gear.armor_points()`,
`gear.take_hit()`) is a convenience if main prefers to hold one
`GearSystems` object.

## Exact main.gd wiring points

Line numbers are v0.23.17 `main.gd` at time of writing; anchor on
the quoted code, not just the number.

1. **Preload** — beside the other module preloads
   (`main.gd:30-31`, `MinecraftRules` / `Polish`):
   ```gdscript
   const Gear := preload("res://scripts/gear_systems.gd")
   var gear = Gear.new() # or keep a plain equipped Dictionary
   ```
2. **Item names** — after `ITEM_NAMES` is defined (`main.gd:186`)
   and before anything reads it (e.g. in `_ready` next to
   `register_variants()`):
   ```gdscript
   for item in Gear.item_names():
       ITEM_NAMES[item] = Gear.item_names()[item]
   ```
   Without this, pieces show as bare numbers and
   `vanilla_slug_ids()` has no `argutus:<tier>_<slot>` slugs.
3. **Recipes** — append to `RECIPES` (`main.gd:3150`) and
   `SHAPED_RECIPES` (`main.gd:3217`):
   ```gdscript
   RECIPES.append_array(Gear.recipes())
   # SHAPED_RECIPES is const: either make it a var and append
   # Gear.shaped_recipes(), or iterate both lists in match_shaped.
   ```
   Recipe-book/JEI text (`jei_recipe_text`, `main.gd:5664`) then
   picks armor up automatically via `ITEM_NAMES` + `RECIPES`;
   append `Gear.tooltip_text(item)` there for stats.
4. **Armor points (the core hook)** — `armor_points` /
   `armor_toughness` are declared at `main.gd:663-664` and read
   only by `scaled_mob_damage()` (`main.gd:3813-3822`) through
   `damage_after_armor()` (`main.gd:3804`). Refresh them whenever
   equipment changes (equip, unequip, break, load):
   ```gdscript
   func refresh_armor_stats() -> void:
       var t := Gear.totals(gear.equipped)
       armor_points = float(t["armor_points"])   # capped 20
       armor_toughness = float(t["toughness"])
   ```
   No change to the damage formula itself — it already
   implements the capped-at-80% reduction, and
   `Gear.reduction_fraction()` mirrors it for HUD display.
5. **Damage / wear** — in `damage_player()` (`main.gd:3824`),
   after `scaled_mob_damage()` returns a nonzero amount and the
   shield-block early return (`main.gd:3838-3843`) has not fired,
   wear the armor once per hit:
   ```gdscript
   var wear := gear.take_hit(float(amount))
   for broken_item in wear["broken"]:
       toast("%s broke!" % ITEM_NAMES.get(broken_item, "Armor"))
   if not (wear["broken"] as Array).is_empty():
       refresh_armor_stats()
   ```
   Only mob-cause damage reaches this point with armor applied
   (`scaled_mob_damage` passes fall/fire/lava/drowning/starvation
   through unscaled) — that matches the genre rule that armor
   does not wear from those causes. Knockback resistance from
   `totals()["knockback_resist"]` applies where player knockback
   is applied (`main.gd:3845`, `knockback_impulse` call): scale
   the impulse by `1.0 - resist`. Set-bonus `fire_damage_mult`
   would need a cause check before the lava/fire
   `damage_player` calls (`main.gd:8867`, `:8878`) if wanted.
6. **Inventory UI labels** — `refresh_craft_panel()`
   (`main.gd:5360`) builds the armor column at
   `main.gd:5384-5385`:
   ```gdscript
   for armor_label in ["Helmet", "Chestplate", "Leggings", "Boots"]:
       armor_box.add_child(slot_button(0, 0, armor_label, 40))
   ```
   Replace with one button per `Gear.SLOTS` entry showing the
   worn piece (`slot_button(state.item, 1, tooltip, 40)` with
   `Gear.tooltip_text(item, durability_left)`, or
   `slot_button(0, 0, Gear.SLOT_LABELS[slot], 40)` when empty),
   plus a totals line under the column, e.g.
   `"Armor %d · Toughness %d"` from `Gear.totals()`, and active
   set-bonus labels. Click handling: clicking a worn slot
   unequips (`Gear.unequip` → `gain_item` the removed piece);
   clicking an armor piece in the inventory equips it
   (`Gear.equip` → `lose_item` the piece, `gain_item` any
   `replaced` piece). `gain_item`/`lose_item` are at
   `main.gd:3473` / `:3483`. Note `inventory_mouse.gd` containers
   are only `inv/hotbar/chest/craft` — armor slots are **not**
   mouse containers, so equip is click-to-swap through the
   buttons above, not drag-into-slot, unless that module grows
   an `"armor"` container with slot validation
   (`Gear.can_equip(item, slot)` is the validator for that).
7. **Persistence** — save: in `_write_save_header()`
   (`main.gd:11266`), beside `# offhand` / `# toolwear`:
   ```gdscript
   for line in Gear.save_lines(gear.equipped):
       f.store_line(line) # "# armor helmet 448 165"
   ```
   Load: in `load_world()` (`main.gd:11511`) add a
   `# armor ` branch using `Gear.parse_save_line(line)` (it
   validates slot/item/durability and returns `{}` on garbage),
   then `refresh_armor_stats()` after load. Old saves have no
   `# armor` lines and load bare — no migration needed.
8. **Death / grave** — `place_grave()` (`main.gd:3871`) moves
   inventory + offhand into the grave; worn armor must join it
   (Tyler's grave rule: loot never degenerates, owner retrieves):
   add each `gear.equipped` piece to `items`, clear
   `gear.equipped`, `refresh_armor_stats()`. Durability of
   grave-stored pieces is lost under the current
   `items: {id: count}` grave shape — same limitation as
   `tool_wear` (`main.gd:3583`) today; accept or extend the
   grave dict.
9. **Loot** — `loot_chest(cell)` (`main.gd:6562`) currently
   grants fixed coin/starglass/iron/bread and has **no structure
   type**. To consume gear loot, the caller must derive the type
   (nearest SiteGen site `kind`/`ruin_kind` + `loot_tier`,
   dungeon anchor proximity, WorldContent2 structure kind) and
   pass it in; then:
   ```gdscript
   for drop in Gear.roll_loot(structure_type,
           hash2(cell.x, cell.z, 999 + cell.y) * 1000000, loot_tier):
       gain_item(int(drop["item"]), 1)
   ```
   Deterministic seeding keeps re-opened chests consistent with
   the existing `looted_chests` guard. Dropped-piece durability
   (`drop["durability_left"]`) needs the unequipped-durability
   decision in step 10.
10. **Selftest** — in `sys_selftest()` (`main.gd:15657`), beside
    `Polish.selftest()` (`main.gd:15664`):
    ```gdscript
    failures.append_array(Gear.selftest())
    ```

## Known gaps / decisions for the wiring lane

- **Unequipped durability.** Inventory is `{item_id: count}` with
  one shared `tool_wear` entry per item id, so two helmets at
  different wear cannot be represented. Options: (a) accept
  full-durability on equip (simplest, slightly generous),
  (b) `armor_wear: {item_id: left}` mirroring `tool_wear`
  (one wear value shared by all copies — the existing tool
  compromise), (c) per-stack state (bigger inventory change).
  The module supports any of them: `equip(equipped, item,
  durability_left)` takes the value from wherever main stores it.
- **Stack size.** `inventory_mouse.gd` stacks everything to 64;
  armor should stack to 1. Needs a per-item stack-limit hook
  there (or in `gain_item`) — not in this module's lane.
- **Icons.** `item_icon()` (`main.gd:7239`) has no armor sprites
  in `item_icons.gd`, so pieces fall back to a name-heuristic
  block tile (`planks` for most). Procedural sprites keyed
  440–463 (tier `color` is in each piece def) are an
  `item_icons.gd` lane item; world-drop billboards follow.
- **Worn rendering.** Nothing draws armor on the player figure
  (inventory preview or third person); set-bonus labels and the
  totals line are the minimum viable UI.
- **HUD armor icons.** No armor row in `update_hud()` yet
  (`docs/QOL.md` already lists "Armor HUD" as open);
  `Gear.reduction_fraction()` + `totals()` feed it.
- **Enchantments/trims** are compatible by construction (state
  dict shape, `enchant_kinds()`) but applying them to worn
  pieces, and persisting enchantments, is wiring-lane work.
- **Multiplayer.** Equipped state is local-player only here;
  remote-player armor sync (protocol) is out of scope.
