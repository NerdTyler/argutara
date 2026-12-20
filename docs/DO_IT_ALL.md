# Argutara do-it-all gap audit (2026-12-19)

Audit of the requested system list against the code as found.
Scope: `godot/scripts/*.gd` (main.gd is the live authority; the Rust
core mirrors worldgen/structures and was spot-checked, not fully
audited). **No main.gd edits, no bosses** in this pass — boss work is
deferred to a later combat update (see `docs/QUEUE.md`). New code
from this pass is one standalone module,
`godot/scripts/polish_systems.gd`, **not yet wired into main.gd**;
everything it adds is therefore "module-level" until a wiring slice
lands. Nothing was committed or published.

Line numbers are as of this audit; main.gd was being edited by a
parallel lane during the audit (16,089 → 16,118 lines), so main.gd
line numbers may drift by tens of lines. Function names are the
stable reference.

## Status definitions

- **live** — wired into main.gd / chunk generation and reachable in
  normal play (not just a command or a selftest).
- **partial** — exists as a module, command, UI shell, stored-but-
  unconsumed setting, or a live system with a named missing piece.
- **missing** — no implementation found in `godot/scripts/`.

## Status table

### World: biomes / trees / rivers / oceans / structures

| System | Status | Evidence | Honest gap |
|---|---|---|---|
| Biomes | live | 6 biomes (pine/plains/desert/tundra/swamp/darkwood) `main.gd:1110` `BIOME_*`, `biome_at_local` `main.gd:1133`, per-biome height/stone/ore affinity `main.gd:1170,1250,1266`; underground biomes `world_content2.gd:225` wired to fog `main.gd:12944` | No ocean/jungle/savanna/mushroom surface biome; biome borders are noise blends only (no transition features) |
| Trees | live | `is_tree_column` biome densities `main.gd:1346`; trunk/canopy stamp, 3 log/leaf species + thornbush `main.gd:1564-1603` | One canopy shape per species; no giant/branching/fallen variants, no saplings-from-leaves loop verified |
| Rivers | partial | River polylines generated as region data `region_worldgen.gd:13,337` (`_facet_hydrology`), used for site scoring `region_worldgen.gd:521` | **Rivers are never carved into chunk blocks** — no river stamp in `generate_chunk_mirror`/`stamp_region_sites` (`main.gd:1456,1486`); map/scoring data only |
| Oceans / lakes | live | `SEA_LEVEL := 23` `main.gd:101`; hydrology fill, tundra ice, kelp/coral `main.gd:1543-1560` | Water is sea-level fill, not a biome: no deep-ocean floor features, currents, or beach generation beyond sand-at-shore |
| Structures | live | Villages + dungeons stamped per chunk `main.gd:5827,5904,5956`; faction villages/ruins/roads `site_gen.gd:146,452` via `stamp_region_sites` `main.gd:1456`; stronghold/mineshaft/monument/buried treasure `world_content2.gd:351,704` stamped `main.gd:1480` | Three overlapping structure systems (main villages, site_gen sites, world_content2 blueprints) with separate loot/claim rules — see below |

### Loot / gear / enchanting

| System | Status | Evidence | Honest gap |
|---|---|---|---|
| Dungeon loot | partial | Dungeon chest + spawner `main.gd:5904-5950`; `loot_chest` pays coins/starglass/iron/bread `main.gd:6540`; structure loot tables `world_content2.gd:351-393,469`; datapack loot tables `content_systems.gd:669` | `loot_chest` is one fixed roll for **every** chest (village, dungeon, treasure alike); blueprint `chests[].loot` from world_content2 is **not** consumed by main — stamped chests all pay the generic roll. No rarity tiers, no unique/named drops |
| Gear sets | missing | Armor slots are UI labels only: `slot_button(0, 0, armor_label, 40)` `main.gd:5362`; `armor_points` declared `main.gd:656`, read in damage formula, **never assigned** by worn gear; trims are cosmetic-only `world_content2.gd:1288,1338` | No armor items, no equipping, no set bonuses. `grep gear.?set\|set_bonus` = 0 hits. This is the biggest combat-adjacent hole (bosses deferred, but gear is not a boss) |
| Enchant depth | partial | 10 enchantments, options/anvil combine/rename, bench modules `content_systems.gd:336,354,383,412`; vanilla-shape table options `minecraft_rules.gd:578`; reachable via `/enchant` command `main.gd:8284` | Command/module level: no enchanting-table interaction in world, enchantments are not stored on inventory items (inventory is item→count), effects mostly unapplied (knockback level + featherfall are loose vars, `main.gd:4849,9432`) |

### Argutus NPCs: bodies / schedules / dialogue / claims / shops / stalls

| System | Status | Evidence | Honest gap |
|---|---|---|---|
| NPC bodies | partial | Villager mobs spawn per village with profession/name/purse/home `main.gd:6039-6063`; humanoid body builder (torso/head/arms/legs/hat/nose) `main.gd:4096-4143`, `spawn_mob` `main.gd:4269` | Two citizen populations don't meet: ECS/RTSim citizens (`main.gd:12854-12937`) are **bodiless** — `ecs.on_promote/on_demote` hooks exist `ecs_rtsim.gd:75,281` but main never assigns them, so ECS citizens never materialize; only the 5 mob villagers per main-village have bodies. ECS citizens also seed **once**, for the starting region only (`ecs_citizens_seeded`, `main.gd:12860`) |
| Schedules | partial | Behavior trees: villager/guard/mercenary + mob trees `behavior_tree.gd:317,619`, ticked for mobs `main.gd:4376` and ECS citizens `main.gd:12893`; `citizen_schedule(hour)` `argutus_systems.gd:117`; ECS needs/jobs/path queues `ecs_rtsim.gd:365,404` | Schedule depth is intent-level (work/go_home/sleep/trade); mob villagers don't visibly go home/sleep in beds; work produces counters, not goods in chests |
| Dialogue | missing | Interacting with a villager prints one status line and opens inventory: `main.gd:6480` ("%s the %s — open inventory (E/X) to trade") | No dialogue trees, barks, rumors, quest offers, or per-NPC memory. `grep dialogue\|conversation` in scripts = UI dialogs only |
| Faction claims | partial | Village claim protection on block break `main.gd:10859` (nearest_village radius 21); site_gen `claim_radius` 40+population `site_gen.gd:180,243`; faction territory/contested regions `site_gen.gd:79,99` | Claim protection only covers main-villages, only block *breaking* (placing is unprotected), and ignores site_gen claim_radius; no player/faction land-claim tool, no claim UI/map overlay verified |
| Company shops | partial | Companies as state: `found_company`/`hire_citizen` `argutus_systems.gd:130,140`, `/company` command `main.gd:8399`; market price feed from relay `main.gd:10084` | No shopfront: companies have no building, stock, prices, or buy/sell interaction in world. Command + ledger only |
| Market stalls | partial | Stall *structure* in every village (counter, fence, chest) `main.gd:5882-5886`; trade offers by profession `main.gd:5988`; taxed trade execution, no burned money `main.gd:5996-6037` | The stall block/chest itself is not a shop — trading happens through the villager + inventory UI; stall stock/prices don't exist |

### Multiplayer: browser / friends / party / shared worlds

| System | Status | Evidence | Honest gap |
|---|---|---|---|
| Server browser | partial | Multiplayer page + saved-server list (add/edit/delete/join, double-click join) `main.gd:9187,9215,12138`; LAN UDP discovery broadcast/listen `main.gd:11004,11016`; direct-address join | No public/relay server *listing* (players/ping/MOTD are static "—" placeholders), Refresh only re-reads the local list; discovered LAN servers fill the address field but don't appear as list rows |
| Friends | partial | `/friend <npub>` + `/friends` list `main.gd:8118,8255`; `friends` array `main.gd:9419` | In-memory only (not persisted), no presence (chat line claims "presence via relay listing" — no such code), no join/invite from friends |
| Party (social group) | missing | — | No party/group invite, party chat, shared markers, or teleport-to-party. **Party Modes** (14 minigames, `party_modes.gd`, live in main `main.gd:6892`) are a different thing and are live |
| Shared worlds | partial | Relay world sync: publish seed+edit-log `sync_world_to_relay` `main.gd:9279`, load by owner+id `main.gd:9300`, hash-chained versions + private encryption `world_sync.gd:4-14`; visibility/permissions/allowlist fields on worlds | Sync is manual publish/load of a snapshot, not live shared editing (that path is host/client multiplayer); no relay world *browser* to discover other people's public worlds; allowlist/permissions not enforced on load |

### Feel: particles / hand swing / third person

| System | Status | Evidence | Honest gap |
|---|---|---|---|
| Particles | partial → module added | Ambient biome motes + rain/snow precipitation + splashes live `content_visuals.gd:231,294,336,371`, ticked `main.gd:13049`; firework particle *spec* `content_systems.gd:573` | No one-shot event bursts (block break, hit, death, xp…) existed. **Added** as specs + `CPUParticles3D` factory in `polish_systems.gd` §1 — not yet called from main |
| Hand swing | missing → module added | No viewmodel/hand node anywhere (`grep viewmodel\|hand_mesh` = 0); mob arm swing exists `main.gd:4311` but the player's hand does not | **Added** swing/bob/equip curves + swing state machine in `polish_systems.gd` §2; still needs a hand/held-item node in main to apply them to |
| Third person | partial | F5 cycles first/back/front `main.gd:12777`; camera offset math `main.gd:2918-2923` | Camera moves but **the player's own body is never drawn** (only peer avatars `make_avatar` `main.gd:10979`, and the inventory figure texture); no wall-collision clamp, so third person clips through terrain. Offset+clearance helper added in `polish_systems.gd` §2 |

### Ambience audio: cave / rain / thunder / birds

| System | Status | Evidence | Honest gap |
|---|---|---|---|
| Biome ambience (visual) | live | Fog color/density + motes per biome `content_visuals.gd:500-537`; underground biome fog `main.gd:12944`; storm lightning flash `content_visuals.gd:527` | — |
| Ambience audio | missing → module added | Biome table names a sound (`"sound": "birds"`, `content_systems.gd:743-758`) but nothing plays it; animal/combat/block/music audio all exist (`main.gd:3772,9779,9943,9836`), ambience loops do not. `grep thunder\|birdsong\|rain_loop` = no audio code | **Added** mixer logic (cave/rain/thunder/birds/wind/water/night/rumble gains, thunder+chirp events, captions) in `polish_systems.gd` §3; still needs synth loop streams + players in main |

### Render distance / auto-tune

| System | Status | Evidence | Honest gap |
|---|---|---|---|
| Render distance | live | Slider 2–10 chunks, persisted, fog closes at chunk edge `main.gd:11812,15825` (`apply_render_distance`); chunk streaming radius `main.gd:2652` | — |
| Auto-tune | partial → module added | Inline version: every 4s, instantaneous fps <45 step down / >90 step up, radius 2–8 `main.gd:15867-15876`; benchmark shader preset `main.gd:9987` | Instantaneous fps = one hitch shrinks the world; no hysteresis/cooldown/warmup/manual-lock. **Added** EMA + sustained-threshold controller in `polish_systems.gd` §6 as drop-in logic |

### Accessibility

| System | Status | Evidence | Honest gap |
|---|---|---|---|
| Colorblind modes | live (approx.) | 3 modes via environment adjustment `apply_accessibility` `main.gd:11729`, options page `main.gd:11890` | Saturation/hue approximation, not a real color-vision transform |
| Subtitles / reduce flashing | partial → module added | Toggles exist + persist `main.gd:11673,11900` | **Stored but never consumed**: no caption is ever shown, lightning flash (`content_visuals.gd:527`) ignores reduce_flashing. Caption + flash-scale logic added in `polish_systems.gd` §3/§5 |
| Reduced motion / text scale | partial → module added | Vars declared `main.gd:9413-9414` | Never read anywhere. Model + presets + apply-plan added in `polish_systems.gd` §5 |
| UI scale / chat scale / FOV / sensitivity / invert Y / toggle sprint+sneak | live | UI scale `main.gd:794,7507`; chat scale, FOV 60–110, sensitivity, invert Y in options `main.gd:11808-11846`; sprint/sneak toggles `main.gd:2820-2828` | No auto-jump, hold-to-attack, high-contrast HUD, or remappable keys found |

### Tutorial / recipe toasts

| System | Status | Evidence | Honest gap |
|---|---|---|---|
| Tutorial | partial → module added | `/tutorial` prints one chat line `main.gd:8157`; achievements/advancements exist `extras.gd:9`, `unlock_achievement` `main.gd:9500` | No guided objectives, no first-spawn onboarding, no contextual hints. Step tracker (flags → next hint) added in `polish_systems.gd` §7 |
| Recipe toasts | partial → module added | "Recipe unlocked" toast on craft-panel refresh `main.gd:5495-5497`; `toast()` sets one label's text `main.gd:7944-7946` | Single label: toasts overwrite each other, no queue/fade/dedupe, unlock check only runs when the craft panel refreshes (not when you pick up an ingredient). Queue with priority/dedupe/coalescing/seen-set added in `polish_systems.gd` §4 |

### Bosses (deferred — not audited, not touched)

A boss primitive already exists (`crownless_king`, `main.gd:6119`,
spawned by `/boss` `main.gd:8296`, boss-bar UI in
`content_systems.gd:684`). Per instructions this pass adds **no**
boss work; the combat update owns it. See `docs/QUEUE.md`.

## What this pass added (new files only)

- `godot/scripts/polish_systems.gd` — standalone module (no main.gd
  wiring): particle burst specs + emitter factory, hand swing/bob/
  equip curves + third-person offset, ambience mixer logic with
  thunder/chirp events and captions, toast queue with recipe
  coalescing, accessibility settings model/presets/apply-plan,
  auto-tune controller, tutorial step tracker, `selftest()`
  returning failure strings (`[]` = pass, matching
  region_worldgen/site_gen convention).
- `docs/DO_IT_ALL.md` — this audit.
- `docs/QUEUE.md` — deferred/queued work, boss deferral first.

## Biggest honest gaps (ranked)

1. **No armor/gear at all** — slots are labels, `armor_points` never
   set, no set bonuses. Combat depth is capped until this lands.
2. **ECS citizens are bodiless and seed once** — the Argutus NPC
   simulation runs invisibly; visible villagers are a separate,
   simpler population.
3. **No dialogue** — NPC interaction is one status line + trade UI.
4. **Rivers don't exist in the world** — region data only.
5. **Ambience audio + hand viewmodel + own-body third person** —
   logic now in polish_systems.gd, still needs main.gd wiring
   (synth loops, hand node, player body node).
6. **Friends/party/shared-world discovery** — friends don't persist,
   no social party, no relay world/server browser listings.
7. **Loot is one generic chest roll** — structure loot tables exist
   but aren't consumed; no rarity/uniques.
8. **Enchanting is command-level** — no table interaction, no
   per-item enchant storage.
