# Argutara — design rulings (Tyler, 2026-12-18)

Working name: **Argutara** (Tyler: "or maybe something else, idk" —
not final). Goal: **near 1:1 feature parity with Minecraft**, with a dark
fantasy spin on everything Minecraft-specific, and Tyler's Argutus
systems (factions/governments/tax, companies/NPCs, market, races, faith,
justice, crown, tournaments, MMO, sorcery) as first-party modules on the
public mod API. Modding-first, both-controls, Nostr login, texture pack
import, opt-in auto-update, Linux/Windows/macOS builds, code hosted in
Forgejo for now.

## Governing principle: standalone Argutus plugins

**Argutara is the standalone version of Tyler's Argutus plugins**
(Tyler, 2026-12-20). Every system with a plugin counterpart —
governments and uniform tax, factions/diplomacy/war, companies
and NPC citizens, market, races/classes (vampire/werewolf as the
subrace slot), faith, justice, crown/succession, tournaments,
MMO progression, sorcery, letters, schemes, blockades, village
founding and expansion — mirrors the plugin design in
`docs/PLUGIN_SCOPE.md`. Divergences are audited against that
standard: copy plugin rulings where they exist, flag what the
plugins don't decide, and record any deliberate difference as a
Tyler ruling rather than letting it drift in silently. The
reference-game parity work (menus, pacing, controls, survival
rules) sits underneath this: Minecraft-shaped play, Argutus
systems on top.

## Dark fantasy spin (Minecraft → Argutara)

| Minecraft | Argutara |
|---|---|
| Overworld | The Realm (dark fantasy surface) |
| Nether | **The Emberdeep** — volcanic under-realm, emberstone, ash wastes, fortress-ruins of a fallen empire |
| The End | **The Hollow** — shattered void-isles, the Pale Wyrm, void sorcery |
| Creeper | **None. No creepers** (Tyler's ruling) |
| Zombie | Husk / risen dead (grave-bound, burn/dissolve at dawn) |
| Skeleton | Bone archer / grave warden |
| Spider | Cave spider, broodmother in deep caves |
| Enderman | Hollow-walker (rare, night, sorcery-touched) |
| Villager | Villagers with professions, tied into factions (below) |
| Iron golem | Village warden construct (faction-built) |
| Blaze/ghast | Ember wraith / ash revenant (Emberdeep) |
| Ender dragon | The Pale Wyrm (Hollow) |
| Wither | The Crownless King (summoned boss) |
| Enchanting | Sorcery (below) — plant reagents, not XP books |
| Brewing/potions | Alchemy from farmed/gathered plants |
| Redstone | **Runewire / sigil circuits** (same logic role, dark fantasy skin) |
| Beacon | Shrine of dominion (faction territory buff) |
| Elytra | Wyrmwing mantle |
| Totem | Grave-token |
| Netherite | Embersteel / voidglass tiers |

## World generation

- **Biomes** like Minecraft: pine forest, darkwood, plains/steppe,
  swamp/marsh, desert/ashland, snow/taiga, mountains, ocean/lakes,
  mushroom hollow, Emberdeep biomes, Hollow isles. Biome drives
  terrain, trees, plants, animals, mob tables, village style.
- **Biomes drive variety, not just surface color (Tyler, 2026-12-18):**
  each biome has distinct materials (stone/wood variants, ore
  affinities), mob variations (desert/snow/swamp variants of base mobs
  with different stats/drops), and distinct plants/crops/reagents.
  Biome-exclusive materials feed the market/faction economy — regions
  specialize and trade.
- **Natural caves** that generate randomly and can be stumbled upon:
  cave systems (worm tunnels + caverns), entrances at surface,
  underground lakes, ore veins, cave plants/fungi, underground mob
  tables. **Chasms/ravines** like Minecraft, plus sinkholes and
  cliff faces.
- **Dungeons: semi-rare, discoverable.** Ruined keeps, barrows,
  sunken temples, goblin warrens, sorcerer towers — seeded structures
  with loot, spawners/traps, mini-bosses. Rare enough that finding one
  matters; not so rare nobody sees them.
- Ores by depth, structures, stronghold-equivalent (Hollow gate),
  Emberdeep fortresses, ocean monuments → drowned temples.

## Mobs and animals

- **No creepers.**
- Hostiles: skeletons (bone archers), zombies/husks, spiders,
  **goblins** (warrens, raiding parties, steal crops), wolves (wild
  packs, tameable), bears (territorial), plus fantasy beasts per
  biome: marsh lurkers, ash hounds, grave bats, cave trolls,
  wyverns (mountains/Hollow), unicorns (rare, sorcery), boars, deer,
  foxes, owls, frogs, fish, etc.
- **Day/night behavior:** undead and night beasts disappear/burn/
  retreat at dawn; some live **underground** permanently (cave
  spiders, goblins, trolls, deep fungi beasts) and only surface at
  night or never.
- Passive farm animals: pigs, sheep, chickens, cows, goats, horses,
  rabbits, bees — with **breeds** (color/size/trait variants per biome).

## Farming, plants, food (expanded)

- **Expanded plant types for farming and sorcery:** wheat, barley,
  oats, potatoes, carrots, onions, garlic, cabbage, pumpkins,
  berries, grapes, apples, herbs (sage, thyme), mushrooms, plus
  sorcery plants: nightshade, mandrake, wolfsbane, emberroot,
  gravebloom, moonpetal, bloodfern, star thistle, hollow reed.
  Each with seeds, growth stages, soil/light/water needs, biome
  affinity.
- **Expanded foods:** breads, stews, roasts, pies, cheese, butter,
  eggs, honey, preserves, ale/mead, cooked meats per animal, feast
  dishes with buffs. Cooking at furnace/campfire/cauldron.
- Farming loop: till, irrigate, fertilize (bone meal/manure),
  seasons/weather effects later.

## Sorcery

- A real system, not a reskin of enchanting: **plant reagents** are
  the core resource — grow/gather sorcery plants, brew elixirs,
  inscribe sigils, cast spells (fire, frost, grave, storm, nature,
  void schools), summon, ward, transmute.
- Sorcery ties into breeding (below), enchanting-equivalent gear
  imbuing, shrine/territory magic, and the Hollow/Emberdeep.
- Faith system interacts: shrines, blessings, holy vs grave magic.

## Animal breeding and cross-breeding

- Standard breeding per species with feed items, baby growth, traits
  inherited (breed color, size, yield, temperament).
- **Cross-breeding different breeds — and, with sorcery, different
  species:** pig × sheep, chicken hybrids, etc. Cross-species
  requires special plants/magic: a sorcery elixir (e.g. mandrake +
  moonpetal brew) fed to both parents, or breeding inside a warded
  circle/shrine. Offspring are hybrid beasts with mixed traits and
  their own names (e.g. woolly pig → "sheepig" yields wool + pork;
  chicken × rabbit → feathered hopper, eggs + luck). Hybrids may be
  sterile or breed true depending on the magic used — deeper sorcery
  stabilizes a new breed line.
- Genetics-lite: trait inheritance with mutation chance, boosted by
  sorcery plants in feed.

## Villages and factions

- Villages generate per biome with profession buildings (smith, mill,
  chapel/shrine, market, barracks, farm).
- **Villages are linked into the faction system:** each village belongs
  to (or can be claimed by) a faction/government; villagers are NPC
  citizens with jobs, taxes flow to the ruling faction's treasury
  (uniform tax by government type, no burned money), companies can
  hire villagers, markets trade with village stock, justice/crown
  systems apply. Raids (goblins, rival factions) target villages;
  wardens defend them.
- Player-founded towns can become villages; NPC Director auto-run
  opt-in, default OFF (standing rule).

## Machines: electricity and automation (Tyler's ruling, 2026-12-18)

Machines are a **full parallel path to sorcery: parity of outcome,
different ways/methods.** People who don't want magic get the same
capability ceiling through engineering. Neither path strictly dominates;
costs and risks differ — sorcery pays in reagents, curses, and
faith/faction consequences; machines pay in fuel, maintenance, noise,
and breakdown.

| Capability | Sorcery path | Machine path |
|---|---|---|
| Power source | Reagent plants, shrines, wards | Ember-engine / steam / waterwheel generators, conduits |
| Cross-species breeding | Breeding elixir (mandrake + moonpetal) | Genetics lab (containment + splicing rig) |
| Monster breeding | Cursed elixir + ritual: curse, faith/faction fallout | Genetics lab containment splicing: escape/breakdown risk, no curse |
| Stabilize hybrid line | Stabilizing elixir (starglass) | Genetics lab sequencing (power + samples) |
| Farming | Growth blessings, reagent crops | Automated harvester/planter |
| Mining/processing | Transmutation, imbued tools | Auto-miner drill, powered processor/smelter |
| Defense | Wards, shrine of dominion | Defense turrets |
| Transport | Wyrmwing mantle, summoning | Conveyors, carts/rails, lifts |
| Gear enhancement | Imbuing/sigils | Machined upgrades, powered tools |
| Failure mode | Curse, hostile offspring, faith loss | Fuel starvation, wear, breakdown, noise draws monsters |

## World corruption (Tyler's ruling, 2026-12-18)

Sustained/heavy sorcery — especially cursed paths like monster
breeding — **corrupts the land around it gradually unless mitigation
is done.** Corruption is tracked per chunk/area, persisted, and
server-authoritative, with visible stages: corrupted blocks and biome
spread, warped plants and mobs, blighted soil that won't farm clean.
Unmitigated corruption eventually spawns worse things and attracts
monsters. Corrupting claimed land carries faction/faith consequences.

Mitigation exists on BOTH paths (parity ruling): sorcery-side
cleansing/warding rituals and consecrated ground; machine-side
scrubbers/containment/shielding that eat power. Engineers can clean a
sorcerer's mess and vice versa.

Tyler: "try to copy thaumcraft where appropriate" — mechanics/design
patterns modeled on Thaumcraft, with original names, art, text, and
code (no copied assets or verbatim content):
- Aspect/essence research: studying items/plants yields research in
  essence aspects (Ember, Grave, Verdant, Storm, Void, Order),
  unlocking sorcery tiers.
- Aether-charge economy: wands/foci hold charge drawn from reagents
  and the environment; careless/inefficient casting leaks Blight.
- Blight spread across land + personal Hollowing from forbidden work.
- Infusion crafting at an altar: powerful results, instability risk.
- Golem automation as the sorcery-side automation path (harvest,
  defense), parity with machines.
- Forbidden/eldritch branch: cursed breeding, grave/void spells —
  stronger, corrupting.

Reference feel (Tyler: "like thaumcraft") — magical pollution from
careless casting, spreading blight, warped creatures, and a personal
cost for forbidden work — implemented with original mechanics and
names (no Thaumcraft IP): the world component is **the Blight**
(per-chunk, spreading, visible stages); the personal component is
**Hollowing** on the caster (grows with cursed/forbidden sorcery,
effects on the caster, cleansed by ritual or machine
decontamination).

## Plugin scope (Tyler's Argutus Minecraft plugins)

Full extraction with source citations: `docs/PLUGIN_SCOPE.md` (factions/
governments/tax, companies/NPCs/Director, market/mail, races, sorcery,
faith, justice, crown, tournaments, MMO classes, artifacts/letters/
schemes/blockades). Locked numbers port verbatim; design-default
numbers flagged when implemented. Roadmap beyond near-term slices is
recorded there, not dropped.

Reconciliations:
- **Sorcery**: plugin Warp/Taint corruption (Tyler-approved 2026-12-05)
  and Craft plant reagents coexist — reagents are foci/cleansing
  inputs; the Blight/Hollowing are the corruption ledgers; Emberdeep/
  Hollow are the deep source draws (~2x/~3x corruption).
- **Villagers**: plugin law says vanilla Minecraft villagers are NOT
  converted into citizens. Craft has no vanilla villagers; its native
  villagers ARE citizens from birth, with purses/wages/food/housing
  fields — deliberate difference, recorded.
- **Tax**: uniform transaction tax by government (fascist 10%;
  monarchy/junta/theocracy/feudal/technocracy/republic/collective 5%;
  oligarchy 1%; anarchist/warband 0%), location-based on purchases,
  wilderness untaxed, no burned money. Weekly levy on shared wallet
  is an open federation question.
- Cross-cutting: Interface Law (controller+KBM parity per surface),
  Director opt-in default OFF and never claims land, NPC caps
  (3/10/10/20/10/80/8, Tyler CEO uncapped), wages paid from treasury,
  quit at unpaid day 3, open competition (no player supremacy rails).

## Party modes (Tyler's ruling, 2026-12-18)

ALL of: Spleef, PvP/PvE arenas, Hunger Games, Bedwars, Parkour,
Skywars, Build Battle, Tower Defense, Dungeon Rush (co-op PvE), King
of the Hill, Capture the Banner, Murder Mystery, Hide and Seek (block
disguise), and races. Shared config: combatant count, NPC/player mix
with NPC fill, NPC skill level, size/rounds/loot knobs, both-controls,
solo-vs-NPC offline, server-authoritative multiplayer, prize-pool
economy (entry fees -> prize pool, house cut named, no burned money).
Levels: multiple original dark-gothic arenas/courses per mode
(cathedral spleef, graveyard bedwars, crypt parkour...), procedurally
generated from authored templates; online layouts are inspiration
only, never copied. Level editor/export in data-pack format
(modding-first) so players make/share their own.

## Worlds, relay sync, permissions, mods (Tyler, 2026-12-18)

- **Multiple worlds per player**: home-screen world list (create with
  name/seed/mode survival-or-creative/visibility, select, rename,
  last-played order, delete only with explicit confirmation naming
  the world). Per-world saves `user://worlds/<id>/`; existing single
  save migrates in as first world.
- **Relay world sync**: world = seed + signed edit log + metadata as
  signed kind-30078 app-data (`d=argutus-craft-world:<id>`) on
  relay.argutus.party + configurable relays; paginated, hash-chained
  version counter, tamper/staleness detectable. Public = plaintext,
  anyone loads/forks by npub. Private = encrypted to owner's key
  (documented honestly, never claim stronger crypto than shipped).
  Local-only = no sync. Default Private; public->private warns old
  public copies may persist. Relay whitelist never widened.
- **Permission tiers**: Private / Public-copy (fork only) /
  Public-edit (collaborators, optional npub allowlist) / owner-only.
  Server-authoritative attribution log (npub, time, pos, old->new),
  last-writer-wins per block with full history, owner review/revert
  by player or time range, revoke access. Forks credit the original.
- **Mods in world sharing**: sync carries required-mod manifest (id,
  version, where to get it). Missing mods -> clear warning + install
  links + load-anyway option. Unknown modded blocks/items/entities
  render as obvious error placeholders, locations reported
  (list/count/teleport), original ids preserved in save — never
  silently converted or deleted.

## Web + website (Tyler, 2026-12-18)

Browser version (Godot Web export, single-threaded preferred to avoid
COOP/COEP) for people who don't want to download. argutus.party/play
is the game's home: dark gothic landing page, Play in Browser,
Windows/Linux/macOS downloads, version + changelog, texture-pack/mod
info, Nostr login on the page handing identity to the web build.
Deploy route reported before any live change — Argutus Social must
not break.

## Parity checklist (build order by slice)

Done: voxel world, chunk streaming, break/place, inventory, crafting,
tools, drops, health/hunger, day/night, basic mobs, multiplayer
(LAN/host/join/dedicated Rust server), Nostr login, texture packs,
auto-update, gdext bridge.

Next, in dependency order:
1. Worldgen II: biomes, caves, chasms, ores, taller world.
2. Farming I: crops/plants/foods, cooking, animal breeding + breeds.
3. Sorcery I: reagent plants, elixirs, first spells, cross-breeding.
4. Mobs I: skeletons/zombies/spiders/goblins/wolves/bears, day/night
   and underground tables, biome spawns.
5. Structures: dungeons (semi-rare), villages + faction link.
6. Argutus systems I: factions/claims/governments/tax, market.
7. Dimensions: Emberdeep, then the Hollow; bosses.
8. Machines: generators/conduits, automated farming/mining/processing,
   genetics lab, turrets, machine transport (parallel to sorcery).
9. Party modes: shared framework + all modes + gothic levels + editor.
10. Worlds/relay sync/permissions/mod manifests; web build + site.
11. Mobile + extras (Tyler, 2026-12-18): Android direct APK sideload
    (no Play Store), iOS via installable PWA web build, full touch
    controls as third scheme, performance scaling; controller/keyboard
    remapping + accessibility (colorblind palettes, text scaling,
    reduced motion); proximity voice chat tied to npub (push-to-talk,
    mute/block, never record); photo/replay mode; achievements tree;
    seasons + weather (farming/corruption effects); fishing/boats/
    mounts; relay-published server browser. VR for Meta Quest:
    OpenXR rig, motion-controller parity, comfort options, Quest
    sideload APK, GPU performance presets (hardware test = Tyler's
    headset; see docs/VR.md when built).
12. Parity tail: runewire, transport (boats/carts/horses), weather,
   seasons, achievements, maps, books, music discs, etc.

Order is Tyler's to change; each slice ships playable and verified.

## Tyler rulings 2026-12-18 (build-all queue, recorded)

- Party levels original gothic templates; editor/export data packs.
- Everything MIT open source, free forever, no premium/ads.
- Browser version; argutus.party/play landing page (deploy only
  after route reported + Tyler confirms; Social must not break).
- Relay world sync kind-30078, public/private/local per world
  (default private), multiple worlds, fork/edit permission tiers
  with attribution log + rollback, required-mod manifest + error
  placeholders preserving ids.
- Minecraft world export AND import (Anvil/NBT, loss/conversion
  reports, roundtrip), Minecraft server import (Paper: world/data/
  commands carry, plugins need porting via Bukkit-shaped shim —
  never claim unmodified plugin execution).
- Mobile Android APK sideload + iOS PWA, touch controls, remapping/
  accessibility, proximity voice, photo mode, achievements, seasons/
  weather, fishing/boats/mounts, server browser via relay.
- VR Quest APK + SteamVR OpenXR, motion-controller parity, comfort.
- Platform parity 1:1 features, QoL/input/perf adaptations only;
  same version everywhere (docs/PARITY.md). Each app self-updates
  opt-in per platform (docs/UPDATES.md).
- Jade-style look-at overlay; Iris/OptiFine-equivalent graphics
  (original code, LGPL/proprietary source never copied) + Minecraft
  shader-pack converter with honest per-pack report (docs/SHADERS.md).
- QoL sweep (docs/QOL.md checklist, honest done/not-done).
- Minecraft-style UI layout, dark gothic tint, original art.
- Extras: skins/capes/emotes npub, spectator, templates, relay
  browsers, friends/presence, banner designer, procedural music,
  gyro/haptics, benchmark auto-tune, tutorial world.
- Vehicles machine+sorcery parity; multiblock build-your-own ships/
  airships; roster airships/planes/helicopters/boats/ships/
  submarines/cars/trucks/tanks/APCs both types; passengers never
  flung (deck-relative movement); component damage consequences
  (sink/fall/lift loss/flood/disable), salvage wrecks.
- Controls match Minecraft/Thaumcraft/Argutus; G = drop (Tyler),
  Q free (cast default). Crafting both list + shaped grid (Bedrock).
- Block variants pulled forward; hydrology oceans/lakes/rivers.


## Hard constraint: infinite map (Tyler, 2026-12-18)

NO finite map. Worldgen adoption keeps infinite chunk streaming;
Veloren's finite-map model is rejected — its region simulation may
only be adapted as infinite tiled regions. Tyler approved the
clean-room adoption queue (lighting, Rust meshing/AO, palette store,
scheduled ticks, Lua mods, protocol v2, facet worldgen infinite,
LOD, ECS-lite, pathfinding, relay ContentDB) with benchmark gates,
to proceed after the playtest fix batch publishes.

## Gameplay pacing ruling (Tyler, 2026-12-18)

Gameplay like Minecraft, NOT Vintage Story. VS contributions are
limited to temporal stability (Veil Stability) + chiseling. Do NOT
adopt VS slow primitive progression, knapping/clay-forming/smithing
minigames, or harsh spoilage/seasons as core loop. Core loop =
Minecraft pacing, Minecraft-style GUI crafting.

NodeCore: NOT adopted as a system (study notes rejected for core
loop). Selective exception: in-world interaction as a complement for
specific systems — physical ritual circles, anvil/workshop
interactions, machine assembly in-world — alongside GUI crafting,
never replacing it.
