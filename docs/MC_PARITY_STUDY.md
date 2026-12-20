# Minecraft parity study — clean-room behavior only (2026-12-19)

Tyler's rulings governing this study:

- **Clean-room only.** Study Minecraft *behavior/mechanics* from public
  documentation and visible play. Never Minecraft code, assets, or
  decompilation — by us or by a tool on our behalf.
- **MIT-only.** Copy/adapt only MIT code, with attribution. Apache-2.0
  (and everything else) is study/clean-room reference only.
- This pass creates **only this file**: no code edits, no commit, no
  publish. It is a ranked gap list + queue feed, not a build report.

Method: equivalent clean-room study from public behavior docs (sources
at the end) plus this repo's own docs (`docs/PARITY.md`,
`docs/DO_IT_ALL.md`, `docs/QOL.md`, `docs/CLEANROOM.md`,
`docs/QUEUE.md`, `docs/ADOPTION_QUEUE.md`) checked against the code as
found at v0.23.17 (commit `781f77f`, plus parallel lanes in flight —
see §3). Honesty labels follow `DO_IT_ALL.md`: **live** (reachable in
normal play), **module** (exists, not wired), **missing**, **in-flight**
(a parallel lane is wiring it right now; do not double-build).

Two staleness warnings before anyone queues from the older docs:

- `docs/PARITY.md` is *platform* parity (Win/Linux/Web/Quest…), not
  Minecraft parity, and its matrix predates the Android/web builds in
  `web/version.json` (0.23.17). Don't read it as current.
- `docs/QOL.md` is frozen around v0.18.0. Several "not done" items have
  since shipped (inventory/chest sort, M-key map with markers + death
  marker, controller menu select, skins). §5 re-checks the ones that
  still matter instead of copying the list.

## 1. Craft Anything (storytold/craft-anything): can it run here?

**Verdict: the tool runs here; the Minecraft study Tyler wants cannot
be run through it today. Exact blockers below. Nothing was copied
into the game, and no target was inspected.**

What the tool is (upstream README, checked 2026-12-19): a pure-Rust,
early-alpha "clean-room engine" (320 tools, CLI + MCP + desktop app)
with two modes. **Clean room** (default): "nothing inside the original
is read, not its code, files or page source" — it works from what you
can see (pictures you add, screenshots, visible text/layout), and
tools that would look inside are refused. **Deep**: reads a program's
code/files with built-in decoders/disassembler/decompiler (plus Ghidra
if installed). **Deep mode is exactly what Tyler banned — it must
never be pointed at Minecraft.** Upstream also warns clean room is an
engine allowlist, *not* an OS sandbox: a coding agent it drives still
acts as you, with its own permissions. So even in clean-room mode the
agent side needs watching; the refusal list is not isolation.

License: dual **MIT OR Apache-2.0** (both license files ship in the
tarball). Under the MIT-only ruling we elect MIT for the tool itself,
and — more importantly — it stays an **external tool**: never vendored,
linked, or copied into Argutara. Any Apache-licensed parts/dependencies
inside it are study-only, which running the binary as a black box
respects. Its *output* for us would be behavior notes/checklists only.

Evidence it runs here (2026-12-19, this VM):

- A prebuilt copy already exists outside the game tree:
  `~/workspace/tools/craft-anything/0.7.0/…/bin/craft-anything-cli`.
  Tarball SHA-256 verified against its `SHA256SUMS.txt`
  (`841e9967…bdf5`, match).
- `--help`, `--version` (0.7.0), `--clean-room capabilities`
  (reports `analysis_mode: clean-room`), and `--clean-room doctor`
  all ran clean, exit 0, in an isolated throwaway `HOME`. Doctor:
  `healthy`, MCP self-test answered. No target was opened; no Deep
  mode; nothing written into the repo.
- Build-from-source would also be possible in principle: Rust 1.100.0
  is present at `~/.cargo/bin` (not on default `PATH`), above
  upstream's Rust ≥1.97 requirement. Not attempted — the prebuilt CLI
  already answers the question, and a source build buys nothing for a
  behavior study.

Exact blockers to using it for a Minecraft parity study:

1. **No builder/inspector agent backend.** Doctor: "No AI backend is
   set up." Upstream's supported-first builder is Claude Code
   (`claude` is not installed here); the Codex adapter exists but
   upstream says it "hasn't been verified on a real install yet"
   (`codex` is present on this VM, but unverified + unauthenticated
   for this purpose). The Study→Build→Check loop needs a signed-in
   coding agent; we don't have one wired to it.
2. **No visible Minecraft target to study.** Clean-room mode studies
   what can be seen: screenshots/pictures you supply, or a live
   window. This VM has no display (`DISPLAY`/`WAYLAND_DISPLAY` unset,
   so the desktop app can't run either), no Minecraft client, and no
   supplied screenshot/video set. Pointing it at game files instead
   would be Deep-mode territory — banned.
3. **Alpha + version skew.** Installed 0.7.0 (Dec 8 build) vs upstream
   main still moving (23 releases by Dec 19); upstream itself says
   behavior checks for apps/games are "partly there." Even unblocked,
   its game-behavior comparison would be a checklist aid, not proof.

What would unblock it (Tyler's call, not assumed): supply a
screenshot/video pack of Minecraft behavior to compare against
(clean-room input), and/or sign in a supported agent backend. Until
then, §2–§6 are the equivalent study done by hand from public docs —
which, for mechanics, is honestly the better source anyway: the wiki
documents exact numbers (tick rates, signal strengths, trade XP)
that screenshots can't show.

## 2. Already at/near parity — do not rebuild

Verified in code/docs; queue only the named remainder.

- **Harvest rules** (v0.23.13): hand-mineable dirt/wood/leaves drop by
  hand; axe/shovel/shears are speed-only; pickaxe tiers gate
  stone/ores; wrong tool breaks slow with no drop. Tyler's deliberate
  deviation, documented in `minecraft_rules.gd`.
- **Rules library**: `godot/scripts/minecraft_rules.gd` holds 132
  static pure-rule functions (durability, hunger/saturation math,
  sleep, XP curve, enchant/anvil costs, gravity blocks, fire spread,
  spawn/despawn, gamerules, villager gossip/pricing, portals,
  farming/breeding/taming, shield/crit/sweep/bow, fuel, fall/drowning)
  with a selftest. **Only ~13 are wired into `main.gd`** (harvest,
  break time, max durability, gravity, item despawn, gamerule
  defaults, bonemeal, grave XP, XP curve). The rest is §4's main
  theme: *the numbers exist; the wiring doesn't.*
- **Light propagation**: packed sky/block nibbles, Rust via gdext with
  GDScript mirror (ADOPTION_QUEUE §4.1, live).
- **Scheduled ticks**: 20 TPS scheduler, node/fluid/random lanes,
  budgeted fluid queue (§4.5, live). Random-tick lane exposed, **no
  consumer yet** — crops/leaves/grass spread don't ride it.
- **Fluids**: level-based flow on scheduled ticks; water+lava →
  graveslate/cobble/stone interactions exist in main.
- **Crafting**: shaped 2×2/3×3 *and* Bedrock-style searchable list,
  shift-click craft-all, recipe-unlock toasts (QOL.md, done).
- **Survival frame**: health/hunger/eating, fall damage, death →
  non-degenerating grave + death marker (Tyler ruling), difficulty
  Peaceful/Easy/Normal/Hard changeable mid-world, peaceful despawn,
  damage/armor formula documented in `docs/DAMAGE.md`.
- **World frame**: infinite map, real chunks + fog at render-distance
  edge (no fake LOD — settled), 6 biomes + underground biomes, caves,
  villages/dungeons/stronghold/mineshaft/monument structures, M-key
  map with custom markers, skins/cape, controller + KBM parity.

## 3. In flight right now — coordinate, don't duplicate

Parallel lanes were editing during this study (uncommitted):
`gear_systems.gd` + `docs/GEAR.md` (24 armor pieces, sets, loot —
module complete, main wiring in progress), `player_body.gd`,
`world_life.gd`, `stability_systems.gd`, `mod_creator.gd`,
`docs/LICENSE_AUDIT.md`. DO_IT_ALL.md's #1 gap ("no armor at all") is
therefore **closing**, and this study ranks only its remainder
(per-item metadata, §4.1). Re-check `git status` before queueing
anything in §4 that touches armor, player body/third person, or
world-life mobs.

## 4. Ranked parity gaps

Ranked by player-loop impact × dependency (what unblocks what), not by
how famous the Minecraft feature is. "MC behavior" is public-docs
behavior in our own words; numbers are facts, not copied text/assets.
Original names/skins stay Argutara's (dark-fantasy, no Mojang
branding) in every item.

### P0 — foundations other systems stand on

1. **Per-stack item identity (metadata).** MC: every stack carries
   its own durability, enchantments, custom name, etc.; two identical
   swords can differ. Argutara: `inventory` is `item_id -> count`;
   tool wear is per item *type* (`tool_wear`), so all stone pickaxes
   share one durability pool, and enchantments have nowhere to live
   (DO_IT_ALL: enchanting is command-level for this reason). Gear
   lane adds worn-piece durability, but the general stack model is
   the blocker for enchanting, anvil, grindstone, shield/bow wear,
   named items, and honest loot. **Queue first; half of P1 waits on
   it.**
2. **Block states + true variant geometry.** MC: stairs/slabs/
   doors/fences/walls/trapdoors have orientation/half/open states,
   placement rules, and matching collision. Argutara: variant blocks
   still render as cubes (QOL.md honest limit); no orientation state
   to place against. Building parity — the core verb — is capped
   here, and redstone components (repeaters facing, pistons) need
   facing state too.
3. **Redstone-equivalent, in-world.** MC behavior: signal 0–15,
   dust loses 1/block, repeaters refresh to 15 with 1–4 redstone-tick
   (2 game ticks each) delay + diode + locking, comparators
   compare/subtract and read container fullness, observers pulse on
   block change, strong vs weak powering, pistons push ≤12 blocks,
   hoppers move items on a tick cooldown, dispensers/droppers fire
   on rising edge. Argutara: a logic-circuit sim exists
   (`content_systems.gd`: wire decay, repeater delay, NOT/AND/OR,
   lever/button/pressure, lamp/piston/door outputs, machine+rune
   skins) but is **only exercised by selftest** — not placeable,
   no comparator/observer/hopper/dispenser, piston doesn't move
   blocks, no strong/weak distinction, update order is relaxation
   passes, not scheduled-tick order. This is the single biggest
   *systems* gap vs Minecraft. Tyler decision needed: Java
   quasi-connectivity (pistons powered from above) — recommend
   **skip it** (Bedrock doesn't have it; it's a bug-turned-feature
   that makes circuits harder to reason about), but it's his call.

### P1 — the survival loop's missing middle

4. **Block entities with real state.** MC: furnace/smoker/blast
   furnace burn fuel over time with input/fuel/output slots;
   brewing stand, enchanting table (bookshelf-powered options),
   anvil (prior-work penalty), grindstone, smithing, stonecutter,
   loom, composter, campfire each do their one job. Argutara:
   furnace recipes are proximity crafting ("Needs furnace" check,
   instant); enchanting/anvil exist as module math + `/enchant`
   command; the rest are names/hits, not interactions. Depends on
   #1 (item metadata) for enchant/anvil/grindstone.
5. **Enchanting + brewing + status effects, wired.** Rules for
   enchant options/anvil costs/cure items exist unwired; effects
   need timers, HUD, milk/honey cures, potion items. MC loop:
   XP + lapis + bookshelves → enchanted gear → harder content.
   Argutara has XP and gear (in flight) but no sink that makes XP
   matter beyond levels.
6. **Combat wiring.** Rules exist unwired for attack charge, crits
   (falling), sweep, shield block/disable, knockback, bow draw/
   arrow physics. No hurt-cooldown/i-frames found in main. Armor
   wiring is in flight (§3); mob knockback both ways was already
   ordered Dec 19. Until charge/crit/shield land, combat is
   click-until-dead regardless of gear.
7. **Mob spawning/AI rules wiring.** Rules exist unwired for
   light-level hostile spawns, passive spawn conditions, mob caps
   per category, despawn distance, daylight burning. Roster is 34
   original mobs; behavior trees + pathfinding exist. Missing MC
   *behaviors* (original skins fine): exploding mob exists?
   (creeper hits in modules — verify live), teleporting thief,
   ranged + melee mix is partly there (bone archer), raids/patrols
   (hits only), golem defense tied to village reputation, baby
   variants + breeding cooldowns in Jade.
8. **Villager economy.** MC behavior: profession from claimed
   workstation, lock on first trade, 5 levels (0/10/70/150/250
   trade XP) unlocking offers, stock limits + twice-daily restock
   at workstation, demand pricing, gossip/reputation discounts,
   cure discount, Hero-of-the-Village. Argutara: trade offers by
   profession + taxed execution live; gossip/pricing/level/
   workstation rules all unwired; no dialogue (DO_IT_ALL #3);
   ECS citizens bodiless + seed-once (DO_IT_ALL #2). Argutus NPC
   depth is our differentiator — this is where parity *and*
   identity both win.

### P2 — world depth

9. **Worldgen remainders.** Rivers generated as region data, never
   carved into chunks (DO_IT_ALL #4). No ocean/jungle/savanna/
   mushroom surface biomes; one canopy shape per tree species;
   sapling-from-leaves loop unverified. Structure loot is one
   generic chest roll; blueprint loot tables unconsumed, no rarity
   (gear lane adds structure loot tables — wire them). World height
   is 64 total vs MC's deep underground; ore/deepslate-style depth
   layering is a Tyler decision (deeper world = bigger save/perf
   bill), as is day length (ours 10 min, MC 20 min/24,000 ticks —
   currently a deliberate-feeling deviation; confirm or change).
10. **Survival wiring remainders.** Hunger exists; saturation/
    exhaustion/regen/starve rules unwired (no saturation in main
    outside color settings). Sleep rules (night/thunderstorm,
    sleeper percentage, phantom pressure) unwired — verify what
    beds do today. Fire-spread rules unwired. Drowning/fall rules
    unwired (fall damage itself live). Random-tick consumers
    (crop growth stages, leaf decay, grass spread, ice/snow) —
    scheduler lane exists, consumers don't.
11. **Transport.** Rails/minecarts exist as module + spawn command;
    verify placeable rails, powered rails, cart physics, boat
    rowing/passengers, horse taming/saddle (saddle: no hits),
    leads/name tags (no hits). MC parity here is a whole playstyle
    (rail networks); ours is a demo.
12. **Dimensions/portals.** Emberdeep/Hollow exist; portal
    destination/linking/frame rules unwired, bed/respawn-anchor
    wrong-dimension behavior unwired. Coordinate scaling between
    dimensions (MC 8:1) is a design decision, not a copy target.

### P3 — meta/QoL parity (re-checked against QOL.md)

13. **Commands/gamerules/datapacks.** Gamerule defaults wired;
    parse/apply rules unwired — verify `/gamerule` actually changes
    behavior (keepInventory, doDaylightCycle, randomTickSpeed,
    mobGriefing…). Advancements exist as achievements; tree/UI
    depth unverified. Recipe book = list crafting already; JEI-style
    "what is this for / what drops it" still missing.
14. **Inventory QoL:** drag-distribute, quick-stack to nearby
    chests, portable storage (shulker-equivalent), trash slot,
    offhand swap (F specified, unverified), pick-block (MMB
    specified, unverified).
15. **Info QoL:** light-level overlay, chunk-border overlay,
    compass/clock, structure finder maps, damage indicators,
    status-effect timers (waits on #5), armor HUD (waits on §3).
16. **Settings/accessibility:** full remapping, zoom key, dynamic
    lights, subtitles actually consumed (polish_systems module
    ready, QUEUE.md), chat history/tab-complete. Several already
    queued in `docs/QUEUE.md` — don't double-queue.

Multiplayer parity (server browser listings, persistent friends,
social party, relay world discovery) stays as ranked in
DO_IT_ALL.md/QUEUE.md; it's Argutus-shaped, not Minecraft-shaped,
so it isn't re-ranked here.

## 5. Queue feed (copy-ready, dependency order)

Each item: slice-sized, with its acceptance test. Agent-QA/selftest
evidence required per house rule — "coded" ≠ wired ≠ published.

- [ ] **Q1 Item stacks:** per-stack metadata (durability, enchants,
  name) + save migration; two same-type tools wear independently.
  Test: selftest + save/reload screenshot of two differently-worn
  pickaxes. (Unblocks Q4/Q5.)
- [ ] **Q2 Block states:** facing/half/open state + placement +
  collision for stairs, slabs, doors, trapdoors, fences, walls,
  gates. Test: build a corner stair + double door, screenshot,
  controller + KBM placement.
- [ ] **Q3 Logic in-world:** placeable wire/repeater/lever/button/
  pressure/lamp/door from existing sim; scheduled-tick update
  order; strong/weak powering. Then comparator, observer, hopper,
  dispenser/dropper, piston pushing ≤12. Test: clock, T-flip-flop,
  item sorter screenshots + selftest timing (repeater delays in
  game ticks). Tyler ruling first: quasi-connectivity yes/no.
- [ ] **Q4 Block entities:** furnace family (fuel/time/slots),
  enchanting table + bookshelves, anvil, grindstone, smithing,
  stonecutter, loom, composter, campfire, brewing stand.
  Test: smelt while away, enchant with 15 shelves, anvil rename.
- [ ] **Q5 Effects:** status-effect timers + HUD, potions, milk/
  honey cures wired to existing rules.
- [ ] **Q6 Combat wiring:** attack charge, crit, sweep, shield,
  knockback, bow/arrow from existing rules; hurt cooldown.
  Test: agent-QA fight script + damage numbers vs DAMAGE.md.
- [ ] **Q7 Spawn rules wiring:** light/caps/despawn/daylight-burn
  from existing rules; raid/patrol events; golem-village link.
- [ ] **Q8 Villager economy wiring:** workstation claim/lock,
  levels/restock, demand + gossip pricing; dialogue barks minimum;
  ECS citizens materialize (QUEUE.md already carries the last two —
  merge, don't duplicate).
- [ ] **Q9 Rivers carved** + biome set (ocean/jungle/savanna/
  mushroom) + tree variants/saplings; structure loot tables
  consumed with rarity. Tyler rulings: world height, day length.
- [ ] **Q10 Survival wiring:** saturation/exhaustion/regen/starve,
  sleep + phantoms, fire spread, random-tick consumers.
- [ ] **Q11 Transport:** placeable rails/powered rails/carts, boat,
  mount + saddle, lead, name tag.
- [ ] **Q12 Portals:** frame/link/destination wiring, bed/anchor
  dimension rules.
- [ ] **Q13 Gamerules real** + JEI-style uses/drops lookup.
- [ ] **Q14 QoL bundle:** drag-distribute, quick-stack, portable
  storage, offhand/pick-block verify, light overlay, zoom,
  dynamic lights, remapping, chat history/tab-complete.

## 6. Decisions for Tyler

1. Craft Anything: supply clean-room inputs (screenshots/video) +
   agent backend, or drop it — hand study from public docs covers
   mechanics better. Deep mode stays banned either way.
2. Quasi-connectivity: in or out? (Recommend out.)
3. Behavior baseline: Java mechanics (assumed here) with Bedrock
   list-crafting already adopted — confirm.
4. Day length 10 vs 20 min; world height 64 vs deeper.
5. Villager trades: classic tables vs MC's opt-in rebalance
   experiment (classic assumed; ours are original anyway).
6. CLEANROOM.md §0 still permits Apache adaptation; LICENSE_AUDIT.md
   flags it against the MIT-only ruling. This study followed
   MIT-only; the doc rewrite is queued there, not done here.

## Sources (behavior facts only; no text/assets copied)

- Craft Anything repo/README (modes, license, requirements, alpha
  status): https://github.com/storytold/craft-anything
- Tick / scheduled & random ticks / day length:
  https://Minecraft.wiki/w/Ticks
- Redstone signal/repeater/comparator/observer/quasi-connectivity:
  https://minespecs.com/blog/redstone-basics/
- Villager professions/levels/restock/gossip:
  https://www.minepedia.app/villagers/
- Repo evidence: `docs/PARITY.md`, `docs/DO_IT_ALL.md`, `docs/QOL.md`,
  `docs/CLEANROOM.md`, `docs/QUEUE.md`, `docs/ADOPTION_QUEUE.md`,
  `docs/DAMAGE.md`, `godot/scripts/minecraft_rules.gd`,
  `godot/scripts/content_systems.gd`, `godot/scripts/main.gd`
  (grep-level checks, 2026-12-19, v0.23.17 + in-flight lanes).
