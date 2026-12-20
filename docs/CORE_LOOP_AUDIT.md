# Argutara core-loop audit — dead ends (2026-12-19, v0.23.19)

Lane B audit of mine / craft / build / farm / fight / sleep / explore
against `godot/scripts/main.gd` (16,659 lines at audit; line numbers
below are that snapshot — function names are the stable reference),
`godot/scripts/minecraft_rules.gd`, and `agent/qa_playthrough.py`.
No `main.gd`, version, or publish changes in this lane. Bosses are
deferred (QUEUE.md) and were not audited or touched. MIT-only;
Minecraft behavior is clean-room study only.

Labels: **live** = reachable in normal play, **dead end** = item /
recipe / mob exists but cannot be obtained, used, or completed,
**module** = rules exist in `minecraft_rules.gd`, not wired.

What already works (verified in code, do not rebuild): punch log →
planks → sticks → workbench → wooden tools → cobble → stone pick →
iron/starglass ores (`RECIPES` main.gd:3214, `ore_at` :1323,
harvest tiers via `MinecraftRules.can_harvest` in `update_editing`
:3062); shaped 2×2/3×3 + recipe-book list crafting; chest storage;
armor/gear sets with equip + loot (gear_systems, wired v0.23.18);
villager trade with taxed, non-burned money (`execute_trade`);
grave death loot; infinite map, villages/dungeons/structures,
M-key map; night hostiles, cave mobs, bone-archer projectiles;
breeding incl. hybrids; machines + sorcery parallel paths.

## Ranked dead ends

| # | Verb | Dead end | Severity |
|---|---|---|---|
| 1 | farm | Mature crop drops produce only, no seed back; 10 of 11 species' seeds have no source at all | loop-breaking |
| 2 | sleep | Bed has no interaction; sleep is a `/sleep` command with a window that disagrees with night | loop-breaking |
| 3 | fight | Bow + arrows craftable, no firing path; stone sword / graveiron tools deal fist damage; no graveiron sword | loop-breaking |
| 4 | mine (agent) | Agent client ore drops are essence ids 280–286, not raw materials; agent has no eat/sleep/farm/interact/shoot verb | QA/agent-breaking |
| 5 | fight/explore | XP is never earned (`gain_xp` only from grave retrieval), so levels/enchanting have no currency | progression |
| 6 | craft/build | Chest/bed/bookshelf/fence/lantern are shaped-grid-only and JEI mislabels them "found in the world"; darkwood/oak logs dead in list crafting; dark planks, stone bricks, chisel have no recipe/source | progression |
| 7 | farm/fight | Empty-hand shearing/milking is infinite (no sheared/cooldown state, shears/bucket not required) | economy exploit |
| 8 | build | Variant fence/gate/trapdoor/button/plate, 63 of 64 dyed blocks, stone-family blocks: registered, no survival recipe | content unreachable |
| 9 | explore | Dimensions reachable only by `/dimension` command (no portal); ash_revenant never spawns; antler/brood-eye/bat-wing/pelt/storm+void essence have no use | content unreachable |
| 10 | mine/craft | Furnace is proximity-instant with no fuel for food/glass; raw fish inedible, generic raw meat uncookable; bread value disagrees main (6) vs rules (5) | parity/consistency |

## 1. Farm: the seed loop does not close

- `block_drop()` (main.gd:3686): mature crop → `[PRODUCE+species, 2]`,
  immature → `[SEED+species, 1]`. Planting consumes a seed
  (`try_farm_action` :6318), so a field yields produce and **zero
  seeds**; replanting requires new seeds from outside the farm.
- Wild plants always spawn mature (`generate_chunk_mirror` stamps
  `CROP_BASE+species*3+2`), so harvesting them also yields no seed.
- The only seed source in the game is the farmer trade
  (`trade_offers` :6149: rye seed 400 for 2 coin). **Seeds for the
  other 10 species (401–410) are unobtainable in survival**, which
  also gates their produce recipes (stew, roast, elixirs, foci)
  behind wild foraging at 1.5% of columns (`wild_plant_at`).
- Secondary: crops grow on grass/dirt/mud/consecrated ground, not
  just farmland; `grow_crops_near` (:6483) needs no light, water, or
  hydration; hoe tilling takes no durability. Bonemeal only works
  via the eat key (R / D-pad down, `eat_selected` :3758), not via
  place/use aiming at a crop.
- **Wiring point:** `block_drop()` crop branch →
  `MinecraftRules.crop_harvest_drops(block)` (new hook: mature =
  produce×2 + seed×1, immature = seed×1; spawn every entry).
  Optionally gate growth on `crop_growth_chance` /
  `farmland_moisture_tick` (already in rules, module-level).

## 2. Sleep: bed is furniture, `/sleep` window is wrong

- `interact_action()` (:6657) handles machines, workbench, chest,
  altar, shrine, golem cores, essence — **not BED**. A crafted or
  village bed does nothing when used. Bed is also shaped-grid-only
  (see #6), so many players never craft one.
- Sleep exists only as `/sleep` in `run_command` (:8263), window
  `time_of_day` 0.55–0.95. But `is_night()` is tod < 0.23 or
  > 0.77 (0 = midnight, 0.75 = sunset): `/sleep` works in the
  afternoon and **refuses after midnight**. No monsters-nearby
  check, spawn is set wherever you stand, bed not required.
  A second `"sleep"` entry in the content-command list (:8593)
  is unreachable duplicate routing.
- `days_since_sleep` is only ever reset to 0, never incremented;
  phantom/insomnia rules are module-only.
- **Wiring point:** bed branch in `interact_action()` and the
  `/sleep` case both call new `MinecraftRules.sleep_verdict(tod,
  dimension, monsters_nearby, thunderstorm)`; on `ok` set
  `time_of_day = wake_tod` (0.28), `spawn_point`, reset
  `days_since_sleep`. Wrong-dimension bed explosion verdict is
  included (`explodes`/`power`).

## 3. Fight: bow cannot fire, upgraded weapons hit like a fist

- Bow (359) and Arrow (362) have recipes; **no code path fires
  them** (`ITEM_BOW`/`ITEM_ARROW` appear only in constants, names,
  recipes). `fire_projectile()` exists but only skeletons/turrets
  call it, and `update_projectiles()` only damages the player —
  a player arrow needs a mob-hit branch.
- `attack_damage()` (:3744) covers wood sword 4, wood axe 7,
  stone pick 3, wood pick 2, hoe 1, everything else 1. So **stone
  sword, stone axe, graveiron pick/axe, shovel, shears all deal
  fist damage**. There is no graveiron sword item at all, despite
  graveiron pick/axe existing.
- Shield blocks in `damage_player()` (:3904) but: wear is applied
  via `damage_held_tool(1)`, so an offhand shield wears/breaks the
  *held* tool; blocking requires mouse RMB specifically (no
  controller parity — LT is the place trigger); it negates every
  cause from every direction, including fall/starvation/drowning
  if RMB is held. Rules for frontal-only blocking exist
  (`shield_block`, module).
- No attack charge/cooldown/sweep wiring (`edit_timer = 0.45` flat);
  crit is wired (falling ×1.5 in `apply_mob_damage` :4975).
- **Wiring points:** `attack_damage()` → new
  `MinecraftRules.attack_damage_for(item)` (TOOLS table: stone
  sword 5, graveiron pick 4, axes 9). Bow hold/release in
  `update_editing()` → new `MinecraftRules.bow_shot(draw_seconds,
  arrows)` then `fire_projectile(pos, dir*speed, damage)` +
  arrow consumption + projectile-vs-mob check. Shield wear →
  new `MinecraftRules.shield_wear_item(held, offhand)` and gate
  on `shield_block(damage, angle, cause)`. Graveiron sword /
  cooked fish recipes are in `core_loop_recipes()` flagged
  `requires_registration` (proposed ids 364/363 — Gord registers
  name/icon first; do not ship the recipe before the id).

## 4. Agent/QA surface: ore drops are essences, verbs missing

- `agent/argutara_agent.py` `DROPS = {19:280, 20:283, 21:284,
  22:285, 23:286}` — those are **essence ids**. An agent mining
  coal/copper/iron/gold/starglass ore receives Ember/Storm/Void/
  Order essence / id 286 (nothing), never coal/raw ore, so agent
  progression past stone tools is impossible and smelting can
  never be QA'd. Counts are also always 1 (coal/copper/starglass
  drop 2 in game). `Bot.mine()` ignores harvest tiers entirely.
- Agent recipes stop at furnace; no chest/bed/hoe. `Bot` has no
  eat, sleep, interact, farm, or shoot method, so farm/sleep/
  food legs of the loop have zero agent QA coverage.
- Old QA masked this: it normalized darkwood/oak logs into pine
  logs in inventory, counted "attack sent" as combat success,
  and counted missing water as a failure despite its own
  "not fatal" note.
- **Wiring points (Gord's files, not this lane):**
  `argutara_agent.py` `DROPS` ← `MinecraftRules.agent_drop_table()`
  + `agent_drop_counts()` (new hooks); add chest/bed/hoe recipes;
  add eat/interact/sleep verbs when the protocol grows them.
  This lane extended `qa_playthrough.py` instead (below).

## 5. XP: a level that can never rise

- `gain_xp()` (:4018) is called only by grave retrieval
  (`check_grave_retrieval`). Mining, kills, breeding, harvest,
  smelting, and trading award nothing, so `xp_level` stays 0 in
  normal play (selftest staging sets it to 7 by hand) and
  enchanting/anvil rules have no earnable input.
- **Wiring point:** award at `apply_mob_damage` death branch,
  `block_drop` ore branch in `update_editing`, `breed_pair`,
  mature-crop harvest, furnace craft in `craft()`, and
  `execute_trade` — values from new `MinecraftRules.xp_for_action()`.
  Those values are **Argutara design proposals, not verified
  Minecraft numbers**; Tyler/Gord lock them before wiring.

## 6. Craft/build: shaped-only staples, dead log species

- Chest, Bed, Bookshelf, Fence, Lantern exist only in
  `SHAPED_RECIPES`; the recipe book (`refresh_craft_panel` :5484)
  lists only `RECIPES`, and `jei_recipe_text()` (:5803) therefore
  tells players these are "Found in the world / drops / trade."
  Storage and sleep — core verbs — are hidden behind memorizing
  a grid shape the game never shows.
- List recipes accept only `LOG`/`PLANKS`; shaped grid accepts
  log/plank variants (`match_shaped` :3354). Darkwood/oak logs
  are dead weight in list mode, and **Darkwood Planks (78) have
  no recipe at all** (darkwood log shaped-crafts into pine planks).
- Stone Bricks (74) — used by dungeons/arenas — have no recipe;
  Dirt Path (79) has neither recipe nor shovel action; **Chisel
  (345) is fully implemented** (`chisel_apply` via
  `update_editing`) **with no recipe, drop, or trade source**.
- **Wiring point:** append `MinecraftRules.core_loop_recipes()`
  (new hook; same dict shape as `RECIPES`, dedupe by name) in
  `_ready` beside the existing `RECIPES.append_array(Gear.recipes())`,
  and make `can_craft()`/`craft()` ingredient checks use new
  `ingredient_matches(want, got)` so list mode matches shaped
  mode on wood variants. JEI should also read `SHAPED_RECIPES`.

## 7. Infinite wool and milk

- `interact_action()`: empty-hand sheep → +2 wool, empty-hand cow
  → +1 milk, every press, no sheared state, no cooldown, shears
  and bucket not required. One sheep = infinite beds/wool; one
  cow = infinite milk (which also clears Hollowing in
  `eat_selected`). Shears' only other use is leaf speed.
- **Wiring point:** gate both branches on new
  `MinecraftRules.animal_yield_verdict(mob_type, item, state)`
  (sheep needs shears + unsheared; cow needs bucket + cooldown);
  main owns the per-mob state and regrowth/cooldown timers.
  Note this changes empty-hand behavior players may rely on —
  Tyler's call if empty-hand yield should stay as a deliberate
  deviation, but the infinite repeat needs a gate either way.

## 8. Registered but unobtainable building content

- `register_variants()` (:3463) creates 8 materials × 9 forms but
  recipes only for stairs/slab/wall/door. **Fence, fence gate,
  trapdoor, button, pressure plate variants (40 blocks) have no
  survival recipe**, though door/gate/trapdoor open-state logic
  (`toggle_block_state`, `block_top_height`) is live.
- Dyed wool/carpet/glass/concrete: 64 blocks, one recipe
  (White Wool from wool). Stone family (polished/chiseled/
  cracked/mossy ×2): 8 blocks, no recipes. These are creative/
  pick-block only today.
- **Wiring point:** extend the `register_variants()` recipe loop
  (fence x3 / gate / trapdoor x2 / button / plate per material)
  and add dye/stone-family recipes or explicitly mark them
  creative-only in JEI so they don't read as survival content.

## 9. Explore: command-only dimensions, orphan drops/mobs

- Emberdeep/Hollow are reachable only via `/dimension`,
  `/emberdeep`, `/hollow` chat commands (`travel_dimension`
  :1472); no portal frame/block interaction exists, and travel
  always lands at (8.5, height+3, 8.5) regardless of entry point.
  Bed wrong-dimension behavior (#2) therefore can't occur in
  normal play either.
- `ash_revenant` is defined in `MOB_DEFS` but in no spawn table
  (night/cave/water/dimension tables in `update_mobs` :4567,
  `travel_dimension`, water spawner). Ember wraith spawns only
  on dimension entry; pale wyrm only on Hollow entry (boss —
  deferred, not touched).
- Drops with no sink: Antler (323, also never dropped — deer
  drops beef 271), Brood Eye (321), Grave Bat Wing (324, also
  squid drop), Beast Pelt (322). Storm Essence (283) has no
  source (no crop/item studies to storm) and no recipe; Void
  Essence (284) studies from nightshade but no recipe uses it.
  Foci exist for ember/grave/verdant only.
- Villages are ≥80 blocks from spawn and dungeons ≥64
  (`village_anchor`/`dungeon_anchor`), first-night shelter/food
  therefore depends on wild crops/animals only — pacing note,
  not a bug; Tyler's call.

## 10. Furnace/food consistency

- Furnace recipes are proximity checks in `can_craft()` — instant,
  no fuel consumed for food/glass (ingots consume coal as an
  ingredient), no furnace UI/slots. Known parity gap (MC_PARITY
  Q4), listed here because it makes coal's only sink ingots.
- Raw Fish (343) has `food_value` 0 and no cooked form: fishing
  (`/fish`, fish mob drop) yields an inedible item. Generic Raw
  Meat (106, boar drop, wolf feed) has no furnace recipe — only
  Hunter Stew. Egg is edible raw (2). Milk is a cure, not food,
  in rules but food 3 + cure in main.
- Bread: main `food_value` 6, `MinecraftRules.FOODS` 5 (+6.0 sat).
  Wiring `eat()` as-is would silently nerf bread; pick one
  canonical value first. Hunger itself is timer-based
  (`update_vitals` :5078: 45 s/point, Shift drains faster — note
  Shift is sneak, so sneaking starves you 2.5× faster than
  walking); saturation/exhaustion rules are module-only.
- **Wiring point:** cooked-fish recipe in `core_loop_recipes()`
  (registration-gated, #3); add Raw Meat → Cooked Meat furnace
  recipe; decide bread 5 vs 6 before wiring `eat()`.

## Sam-flagged numbers: repo-only verification

Per lane rules, Sam's Craft Anything numbers
(`docs/CRAFT_ANYTHING_SAM_STUDY.md`) were checked **only against
public docs/code already in this repo**. "Consistent" means the
repo already encodes the same number independently; it is not
external verification. Anything Sam-only stays **unverified** and
must not be locked from this audit.

| Sam claim | Repo check | Verdict |
|---|---|---|
| Exhaustion threshold 4.0; sprint 0.1/m, hit 0.1, jump 0.05, sprint-jump 0.2 | `EXHAUSTION_PER_POINT 4.0`, `EXHAUSTION_COSTS` identical (minecraft_rules) | consistent in repo; cost table still Sam-flagged **unverified** externally |
| Break time hardness×1.5/speed, wrong tool ×5; speeds wood 2 stone 4 iron 6 | `break_ticks` formula + TOOLS speeds 2/4/6; selftest values pass | consistent; diamond 8 / netherite 9 **unverified** (no such tiers here) |
| Durability wood 59 stone 131 iron 250 | TOOLS table identical | consistent; gold 32, diamond 781, netherite 2031 **unverified** — no repo source, do not lock |
| Furnace 10 s, blast/smoker 5 s; coal 8, lava bucket 100, planks 1.5 items | `SMELT_TICKS 200`, fuel ticks 1600/20000/300 → same ratios | consistent; blaze rod 10 **unverified** (no such item) |
| Breeding cooldown 5 min, love 30 s, baby 20 min | `BREED_COOLDOWN_SECONDS 300`, `LOVE_MODE_SECONDS 30`, `BABY_GROW_SECONDS 1200` (main uses 60 s/90 s instead — deviation, Tyler's call) | consistent in rules, not live |
| Phantom after 3 sleepless days | `PHANTOM_INSOMNIA_TICKS 72000` | consistent in rules, not live; spawn-chance curve **unverified** |
| Mob caps 70/10/5/15, despawn 32/128 | `MOB_CAPS`, `DESPAWN_*_DISTANCE` identical | consistent in rules; live caps are 8 hostile / 10 animals (main) |
| XP curve three-piece quadratic | `xp_for_level` selftest 7→91, 16→352, 30→1395 | consistent |
| Sword damage wood 4 stone 5 iron 6 | TOOLS wood 4 stone 5; no iron sword exists (#3) | partly consistent; iron 6 used only as proposal |
| Crit ×1.5 falling; shield blocks frontal, axe disables 5 s | `crit_damage`, `SHIELD_DISABLE_TICKS 100` — but rules make axe-disable a 25% chance, Sam states it flat | crit consistent; shield-disable chance **unverified/conflicting** |
| Attack charge ~0.625 s, ~2× cap | Rules: charge from attack_speed, damage ×0.2–1.0 (`charged_damage`) | **conflicting + Sam-flagged unverified; do not lock either from Sam** |
| Day 20 min (ours 10), light-0 hostile spawns, stack 64/16/1, brewing 20 s | MC_PARITY_STUDY already records these; day length is an open Tyler decision | already queued; stack-size table **unverified** in repo |

## What this lane changed

- `godot/scripts/minecraft_rules.gd`: core-loop hooks section —
  `attack_damage_for`, `log_plank_output`, `ingredient_matches`,
  `core_loop_recipes`, `crop_harvest_drops`, `sleep_verdict`,
  `bow_shot`, `shield_wear_item`, `agent_drop_table` /
  `agent_drop_counts`, `xp_for_action` (proposal values),
  `animal_yield_verdict` — each with `selftest()` coverage.
  **Module-level only; nothing is live until Gord wires main.gd**
  at the points named above.
- `agent/qa_playthrough.py`: `--offline-audit` mode (agent drop
  table vs expected, recipe chain logs→pickaxe, chest/bed/hoe
  recipe presence, eat/sleep/interact/farm/shoot verb presence);
  live run gains workbench place + wooden-pickaxe-at-bench chain,
  24-block explore check, combat *damage-applied* verification
  (hp drop or mob gone), and honest `skipped` reporting
  (farm/sleep/eat have no agent verb; variant-log normalization
  is now flagged instead of silent; missing water/mob is a skip,
  not a fake pass/fail).
- This file.

## Evidence

- `python3 -m py_compile agent/qa_playthrough.py` — OK.
- `python3 agent/qa_playthrough.py --offline-audit` — exit 1,
  2 pass / 9 fail, exactly the known dead ends: ore-drop
  mismatches `{19:(280,107), 20:(283,108), 21:(284,109),
  22:(285,351), 23:(286,352), 12:(12,2)}`, missing chest/bed/hoe
  agent recipes, missing eat/sleep/interact/farm/shoot verbs.
  Recipe chain logs→wooden pickaxe passes. This mode is expected
  to fail until #4 is fixed; do not add it to the release gate
  before then.
- Headless selftest (Godot 4.8 binary in `~/workspace/tools/`):
  `godot --headless --path godot -- --selftest` → **SELFTEST PASS
  (81 chunks, 2135 edits)**, exit 0, including the new
  `MinecraftRules.selftest()` hook checks (called from
  `run_selftest`). One pre-existing JSON parse error line from
  content_systems datapack selftest; PASS regardless, not ours.
- Live `qa_playthrough.py` against a dedicated server was **not**
  run in this lane (no server started); new live checks are
  syntax-checked and logic-reviewed only. Gord: run the standing
  loop (`docs/qa/REPORT.md`) before merging.

## Honest cuts

- Code audit + offline QA only; no live playthrough, no screenshot
  gate (no visual change), no benchmark (no perf change).
- Rust core/server mirrors spot-checked only (agent protocol
  surface); worldgen parity between GDScript mirror and Rust was
  not re-audited. Multiplayer authority for the new hooks
  (sleep/bow/farm verdicts on host/server) is Gord's wiring call.
- Proposed ids 363/364 and `xp_for_action` values are proposals
  for Tyler/Gord, not rulings. Animal-yield gating changes
  empty-hand behavior (#7) — flagged for Tyler.
- Bosses, redstone-equivalent, block-entity furnaces, per-stack
  item identity: already ranked in MC_PARITY_STUDY/QUEUE, not
  re-audited here.

## Wiring checklist for Gord (dependency order)

1. `block_drop` crop branch → `crop_harvest_drops` (#1, smallest
   diff, closes farm loop; add farmer seed trades for all species
   or accept wild-seed scarcity until then).
2. `attack_damage` → `attack_damage_for`; register 363/364 +
   append `core_loop_recipes()`; `ingredient_matches` in
   `can_craft`/`craft` (#3, #6).
3. Bed interact + `/sleep` → `sleep_verdict` (#2).
4. Bow hold/release + projectile-vs-mob; shield wear/angle/cause
   gating + controller block input (#3).
5. Agent `DROPS`/recipes/verbs; then `--offline-audit` joins the
   release gate (#4).
6. XP awards via `xp_for_action` after Tyler locks values (#5).
7. Animal-yield state gate (#7, Tyler call on empty-hand).
8. Variant/dyed/stone-family recipes or creative-only labels (#8);
   portal + ash_revenant spawn table + orphan-drop sinks (#9).
