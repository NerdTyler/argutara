# Clean-room study: open-source voxel projects → Argutara

Tyler ruling 2026-12-18: study Luanti/Minetest + VoxeLibre, Veloren,
Terasology, and godot_voxel; clean-room implement what's valuable; if
something works better than ours, replace ours with a clean-room
implementation of the better approach; **benchmark before replacing**;
everything as open source/free as possible, no proprietary deps.

Note spelling: the Luanti game is **VoxeLibre** (formerly MineClone2),
not "VoxelLibre".

This is a research/plan document. No game code was changed to produce it.

## 0. License hygiene rules (read first, applies to every item below)

Argutara is MIT. That sets the rules:

| Source license | Projects | Rule for us |
|---|---|---|
| MIT | godot_voxel, Godot | May adapt code **with attribution** (keep copyright + license notice in a THIRD_PARTY file). Still prefer clean-room reimplementation in Rust/GDScript where the original is C++ anyway. |
| Apache-2.0 | Terasology (code; artwork CC BY 4.0) | May adapt **with attribution + NOTICE preservation**; patent grant is a plus. Java→Rust/GDScript means it's a design reference in practice. |
| LGPL-2.1-or-later | Luanti engine (media CC BY-SA 3.0) | **Study-only.** Do not copy code, tables, or assets into our MIT tree. Implement the *idea* from our own spec. (Linking LGPL code would also drag relinking/source obligations into every build — not worth it.) |
| GPL-3.0(-or-later) | VoxeLibre, Veloren | **Study-only, strictly.** No copied code, data tables, textures, sounds, models, or text. Ideas/mechanics reimplemented from scratch with original names/assets. |
| MPL-2.0 | gdext (already a dep, §6) | File-level copyleft: using it unmodified is fine in an MIT game; if we ever patch gdext itself, those files' changes must be published. Don't vendor-modify it silently. |

Clean-room procedure for LGPL/GPL-derived work:

1. Write the spec from observed behavior/docs (this file is step 1).
2. Implement from the spec, not with the upstream source open beside you.
3. Original names, numbers tuned by our own tests, original assets.
4. Record provenance in the commit/PR: "clean-room from CLEANROOM.md §X,
   inspired by <project> behavior, no code copied."
5. Interop is different from copying: reading/writing another project's
   *file format* (e.g. Luanti `map.sqlite`, §5) from its published format
   documentation is fine; shipping their code to do it is not.

Benchmark gate (Tyler's rule): no replacement lands on vibes. Every
adoption item in §4 names the benchmark that must beat the incumbent
(or the new capability test that must pass) before it replaces anything.

---

## 1. Per-project inventory

### 1.1 Luanti (formerly Minetest) — the modding-platform benchmark

- **License:** engine LGPL-2.1-or-later, shipped media CC BY-SA 3.0.
  Renamed Minetest→Luanti Oct 2024 (5.10). C++ engine (Irrlicht-MT fork)
  + Lua (5.1/LuaJIT) for games/mods.
  Sources: https://en.wikipedia.org/wiki/Minetest ,
  https://libregamewiki.org/Luanti
- **What it is:** an *engine/platform*, not a game. Since 5.8 it ships
  without a default game; you install a game (VoxeLibre, Mineclonia,
  NodeCore, Minetest Game…) plus mods/texture packs from ContentDB
  (3,000+ packages) in-client.
- **Features worth noting:**
  - Worlds ~62,000³ nodes (coords ≈ ±31,000 per axis), 16³ MapBlocks.
  - 8 built-in mapgens (v7, valleys, carpathian, flat, fractal, …) +
    Lua mapgen hooks, biomes, ores, decorations, schematics.
  - Server-side mods: join a heavily modded server, client downloads
    media automatically (SHA-1-cached; optional HTTP `remote_media`),
    zero client installs. This is the killer feature.
  - Lua API: `core.register_node/item/tool/craft/entity/abm/biome/ore/
    decoration`, callbacks, node/player/mod metadata, inventories,
    formspecs (declarative GUI strings), VoxelManip bulk access,
    node timers, privileges, chat commands, settings, CSM (limited
    client-side mods).
  - Built-in liquid flow, lighting (sun + block light), day/night,
    dynamic shadows (5.6+), particles, sounds, entity physics.
  - Storage: SQLite by default (map/player/auth/mod storage),
    LevelDB/Postgres options. Headless server, one UDP port (30000).
  - Platforms: Windows/macOS/Linux/BSD/Android, cross-play.
- **Weaknesses to learn from:** single-threaded mod environment (one
  core saturates before player count does); formspec GUI is dated;
  entity/mob frameworks are all mod-side and historically janky;
  client-side modding is limited; no real LOD (view range = loaded
  MapBlocks, fog hides the edge).

### 1.2 VoxeLibre (formerly MineClone2) — Minecraft-parity proof on Luanti

- **License:** GPL-3.0-or-later (per package metadata). A *game* (mod
  collection) on Luanti, beta, playable but not feature-complete;
  backwards compatibility not fully guaranteed.
  Sources: https://central.sonatype.com/artifact/ch.zizka.luanti.games.Wuzzy/mineclone2 ,
  https://folly.io/articles/minecraft-vs-luanti
- **Features:** survival loop — hunger, mining, farming, enchanting,
  brewing-ish magic, minecarts/rails (advanced cart physics),
  redstone-like circuits (partial, behavior differs from Minecraft),
  28 overworld + 5 Nether biomes, the Nether (any-shape portals),
  most mobs/animals, villages, stairs/slabs/doors/fences/walls,
  stained glass, shulker/ender chests, hoppers, crafting guide,
  original music/tools (hammers, spears), creative mode.
- **Lesson for us:** parity is achievable in a scripting layer over a
  voxel engine, but the seams show exactly where the engine lacks a
  primitive (redstone timing, mob AI, cart physics). Argutara's
  equivalent risk: systems faked in GDScript `main.gd` instead of
  primitives in the Rust core. Also: beta-forever + save-compat
  caveats are what happens without a versioned save/migration policy
  from day one (we have one planned — keep it).

### 1.3 Veloren — the Rust/ECS/worldsim benchmark

- **License:** GPL-3.0 (project states GPL v3.0; some listings say
  GPL-3.0-or-later — treat as GPL, study-only either way).
  Sources: https://github.com/veloren/veloren ,
  https://www.thewebisfree.com/listing/veloren/
- **What it is:** multiplayer voxel action-RPG in Rust (custom wgpu
  renderer "Voxygen"), Cube World/BotW/Dwarf Fortress/Minecraft
  inspired. Not block-building-first; terrain is mostly not
  player-edited the way ours is.
- **Features worth noting:**
  - ECS from day one; players and NPCs share physics/controller/skill
    systems (NPCs can't teleport/phase — same rules).
  - **Chonks:** voxel storage as columns split into vertical sub-chunks
    with an index marking homogeneous vs heterogeneous groups —
    compression + cache coherence + fast random access.
  - **Pre-generated world:** whole map simulated at low resolution up
    front (erosion, rivers that always flow downhill, sites, paths),
    detail filled in near players; doubles as free LOD/horizon data.
  - **RTSim:** real-time simulation layer; every NPC has a low-res
    dual that keeps living (migration, factions, economy, quests)
    when unloaded — tens of thousands of NPCs.
  - Greedy meshing everywhere (terrain, figures, sprites), LOD terrain
    + horizon-map shadows, baked voxel lighting + point lights +
    shadow maps, compressed vertices, SIMD math.
  - Networking: ~30 TPS server, channel split (ping/chunk/gamestate),
    deflate/LZ4-compressed chunks, official auth server (TLS, salted
    hashes) + LAN hosting, Airshipper launcher/updater.
  - Content: classes/weapons/combat (dodge/block/charge), dungeons,
    bosses, towns/NPC dialogue/hired companions, airship routes,
    crafting, mounts, gliding/climbing/swimming, plugin system
    (newer), i18n via Weblate.
- **Weaknesses:** GPL (study-only for us); huge scope, alpha feel in
  places; not modding-first in the Luanti sense; world pre-gen makes
  "infinite seed-deterministic terrain" a different product shape.

### 1.4 Terasology — the modular-engine / Apache-2.0 benchmark

- **License:** Apache-2.0 code, CC BY 4.0 artwork. Java (JDK 17),
  multi-repo Gradle workspace: engine repo + each module its own repo.
  Sources: https://www.thewebisfree.com/listing/terasology/ ,
  https://hysenlabs.com/projects/movingblocks-terasology
- **What it is:** modular voxel engine/platform; engine is deliberately
  minimal (no inventory/health/combat baked in) — gameplay arrives as
  modules (survival, crafting/trading, CTF, tower defense…).
- **Features worth noting:**
  - **Gestalt module system:** modules declare dependencies (with
    version ranges), engine resolves/loads a module set per world,
    servers can auto-download modules to clients.
  - **ECS + event system:** components are data, systems are logic,
    events connect them; systems annotated client/server/shared;
    prefabs define entities; component persistence drives save +
    network serialization from one definition.
  - Worldgen as a **facet pipeline**: providers compute facets
    (height, humidity, …), rasterizers turn facets into blocks,
    dependency-ordered — very composable.
  - Networking: client/server, protobuf messages, chunk stores,
    entity replication, certificate auth.
  - Chunk mesh workers off the main thread; render graph.
- **Weaknesses:** Java/Gradle multi-repo friction is real (their own
  docs warn about it); project pace/stability uneven; module sandboxing
  was a long-standing roadmap item (modules = full code trust).

### 1.5 godot_voxel (Zylann's Voxel Tools) — the Godot-native benchmark

- **License:** MIT. C++ module/GDExtension for Godot 4.
  Sources: https://bestgithubrepositories.com/Zylann/godot_voxel ,
  https://git.engineer-game.org/Engineer/godot_voxel/src/branch/blocky_fluids/doc/source/blocky_terrain.md
- **Features:**
  - Chunked voxel terrain, paged in/out (infinite), streamed from
    generators/data sources you can write.
  - **Blocky mesher** (`VoxelMesherBlocky`): per-model small meshes
    combined per chunk, occluded-face culling, **no greedy meshing**,
    baked vertex AO via vertex color, texture-atlas friendly,
    up to 65,536 models with 16-bit type channel, per-model collision
    AABBs, second material for transparency.
  - **Smooth mesher:** Transvoxel (marching-cubes variant) over SDF
    channels (8/16-bit fixed-point), `VoxelLodTerrain` dynamic LOD
    with crack-free stitching — for smooth terrain, not blocky.
  - Storage: 8/16-bit channels for arbitrary per-voxel data.
  - Physics: Godot physics integration or fast Minecraft-like AABB
    collision (`VoxelBoxMover`); instancing system for foliage/rocks.
  - WIP/branches: multiplayer sync, blocky LOD, GDExtension builds.
- **Lesson for us:** even the flagship Godot voxel module does
  face-culled (not greedy) blocky meshing and gets away with it —
  because it's C++, chunked, atlas-based, and AO is baked cheaply.
  Our equivalent gap is not "no greedy meshing," it's "meshing in
  GDScript + no AO + no atlas discipline." Also its smooth/Transvoxel
  path is a *different game feel* — not adoptable for blocky Argutus
  Craft except possibly for distant LOD silhouettes (see §4.9).

---

## 2. Implementation notes (how they did it / fixed it)

### 2.1 Meshing: culled vs greedy, AO

- **Face-culled** (Luanti, godot_voxel blocky, Minecraft, us today):
  emit a quad only where a solid face borders air/transparent.
  Removes the vast majority of geometry vs naive cubes; per-face
  texture/light/AO stays trivial. Cost: flat 16×16 floor = 256 quads.
- **Greedy** (Veloren everywhere): per axis/slice, build a mask of
  visible faces keyed by (type, texture, light, AO, flags), expand
  maximal rectangles, emit one quad each. Typical terrain: 5–10×
  fewer quads than culled; flat areas ~200×. Costs: merge key must
  include *everything* that varies per face (light level, AO corners,
  biome tint, water-submerged flag — Veloren's mesher explicitly
  refuses to merge across that), UVs must tile via atlas tricks or
  repeat-wrapping, T-junctions appear, and meshing CPU per chunk is
  higher (classic greedy ~2–4 ms vs culled ~0.5 ms in published
  benchmarks; binary greedy variants get to ~50–200 µs/64³ chunk).
  Sources: https://github.com/lostbeard/aubscraft/blob/HEAD/Research/voxel-lod-mesh-optimization.md ,
  https://docs.veloren.net/src/veloren_voxygen/mesh/greedy.rs.html
- **AO:** cheap vertex AO (godot_voxel, Minecraft-style): for each
  face vertex, look at side1/side2/corner neighbors; darkness =
  f(occluders), with the diagonal-flip fix when anisotropy would
  crease. Baked into vertex color at mesh time; free at render.
  Greedy + AO = AO pattern joins the merge key (fewer merges).
- **Fixes that mattered historically:** mesh on worker threads, never
  main thread (Terasology chunk workers, Veloren figure meshing moved
  off main thread); cache meshes, rebuild only dirty chunks + border
  neighbors; one material/atlas per chunk surface to keep draw calls
  ~1–3 per chunk; compressed vertex formats (Veloren ~8-byte verts)
  once vertex count is the bottleneck.

### 2.2 Lighting: flood-fill propagation

The proven model (Luanti, Minecraft, Terasology): two 4-bit channels
per voxel — **sky light** and **block light**, 0–15.

- Sky light: columns open to sky = 15 straight down until opaque;
  then BFS flood-fill sideways/down with −1 per step (attenuation
  per material: leaves/water absorb more).
- Block light: emitters (torch/lantern/lava) seed BFS at their level,
  −1 per step through transparent, blocked by opaque.
- **Removal is the hard part:** two-queue algorithm — unlight queue
  clears light that depended on the removed source, relight queue
  re-floods from surviving sources. Luanti's `voxalgo` exposes exactly
  this shape: `spread_light` / `unspread_light` / sunlight propagation
  with per-MapBlock `lighting_complete` flags so border lighting is
  finished when neighbors load. Source:
  https://doxy.minetest.net/namespacevoxalgo.html
- **Batching fix (Terasology):** don't relight per block change;
  collect changes, relight affected region once per tick. Tree
  growth / explosions / worldgen otherwise relight the same cells
  hundreds of times.
- Day/night = scale sky channel by time-of-day in shader/vertex
  color; block light unaffected. Smooth lighting = average the 4
  voxel light values around each vertex (like AO, joins merge key).
- Storage: pack both channels in one byte/voxel, persisted with chunk
  (Luanti stores param1 = light), so load doesn't relight the world.

### 2.3 Worldgen

- **Luanti:** engine mapgens (noise-stack terrain, caves, dungeons)
  + registered biomes/ores/decorations placed by engine; Lua
  `on_generated` + VoxelManip for custom passes. Fast bulk arrays,
  not per-node calls — the API explicitly warns `set_node` loops are
  the slow path. Source: https://api.luanti.org/lua-voxel-manipulator/
- **Terasology:** facet pipeline (providers → facets → rasterizers),
  dependency-ordered; worldgen modules compose instead of forking.
- **Veloren:** simulate first (erosion/rivers/sites at low res over
  the whole finite map), detail on approach. Buys global coherence
  (downhill rivers, roads between sites, horizon LOD) at the cost of
  finite world + up-front generation time. Source:
  https://news.lavx.hu/article/veloren-s-unconventional-technical-choices-set-the-open-source-voxel-rpg-apart
- Common fixes: generate chunk + border apron so trees/structures
  crossing borders don't clip; deterministic per-chunk RNG seeded
  from (world seed, chunk pos, feature salt) so regeneration is
  idempotent; decoration/ore placement as data tables, not code.

### 2.4 Fluids

- **Luanti:** source vs flowing node variants; engine liquid transform
  queue (bounded — flow ABM stops adding work past a queue cap, an
  anti-lag valve worth copying); level in param2; viscosity/flow
  speed per liquid; lava+water interactions in game code (ABMs).
  Source: https://rubenwardy.com/minetest_modding_book/en/map/timers.html
- **Minecraft-shaped model** (VoxeLibre approximates): level 0–7,
  flow down first, then spread toward nearest drop within 4–5
  blocks, update on neighbor change + scheduled tick, source
  creation from 2+ adjacent sources (water), lava slower + stone/
  obsidian interactions.
- **Veloren:** fluid as a block property coexisting with sprites
  (representation overhaul in 0.8), buoyancy from entity density vs
  fluid density — physics-first, not cellular flow.
- Performance rule everywhere: fluids update from a **scheduled
  queue with a per-tick budget**, never full-world scans; settled
  water costs zero.

### 2.5 Entities

- **ECS** (Veloren, Terasology): components = data, systems = logic,
  events for cross-system talk. Wins: NPC/player parity, replication
  = "sync these components," persistence from component definitions,
  mod systems slot in. Costs: taxonomy pain (Veloren had to invent
  entity-type distinctions; mount-cycle bugs), debugging indirection.
- **Luanti:** engine "active objects" + Lua entity defs; mob behavior
  is mod frameworks (mobs_redo etc.) — flexible, historically the
  jankiest part of the platform. Lesson: entity *primitives*
  (physics, pathfinding hooks, replication) belong in the engine/core,
  behavior in mods.
- **RTSim pattern (Veloren):** dual representation — full entity near
  players, cheap abstract agent far away, promote/demote on range.
  Directly relevant to Argutus citizens/companies/Director: our NPCs
  must keep working (wages, jobs, taxes) unloaded. Source:
  https://docs.veloren.net/veloren_rtsim/index.html

### 2.6 Mod API

- **Luanti Lua API** is the gold standard for *reach*: register_*
  everything, groups (`group:wood`) instead of hard names in recipes,
  metadata stores (node/player/mod), formspecs, privileges, settings,
  VoxelManip, schematics (.mts: node names + param2 + probability),
  ABMs vs node timers (ABM = scan active blocks, good for common
  nodes like grass; timer = per-node scheduled, good for furnaces —
  prefer timers, ABMs are the CPU trap). Security: sandboxed Lua,
  never trust formspec input, re-check privs server-side.
  Sources: https://api.luanti.org/definition-tables/ ,
  https://docs.luanti.org/for-creators/schematic/
- **Terasology modules:** dependency resolution + version ranges,
  per-world module sets, server→client module sync, ECS systems as
  the extension point, prefabs. Lesson: manifest + resolver +
  versioning discipline, even if our runtime is Lua/data packs.
- **Veloren plugins:** newer, narrower; not the model to copy.
- **godot_voxel:** not a mod API; a terrain library. Its "library of
  models + type channel" is the shape our block registry should feel
  like from the client side.

### 2.7 Networking

- **Luanti:** custom UDP protocol, reliable-ordered channels +
  unreliable, split packets; server sends MapBlocks, media by hash
  (HTTP remote-media offload), mods run server-side only. One UDP
  port. Source: https://docs.luanti.org/for-engine-devs/network-protocol/
- **Veloren:** channel split by traffic class (ping/chunk/gamestate),
  compressed chunks, 30 TPS, interest management by view distance.
- **Terasology:** protobuf, chunk stores + block-change messages,
  entity create/update/remove replication, module sync handshake.
- Universal fixes: delta/compressed chunk payloads (palette + RLE/
  deflate — Veloren switched terrain chunks to deflate on the wire),
  snapshot interpolation for entities, server authority + client
  prediction only where it pays (movement), protocol versioning with
  graceful mismatch errors naming the mod/version at fault.

### 2.8 Performance fixes each project actually made (pattern list)

1. Meshing/entity work off main thread; dirty-chunk queues with
   per-frame budgets (all four).
2. Greedy meshing + compressed vertices + SIMD (Veloren, after LOD +
   shadows tanked perf — they optimized the cheap graphics options
   to actually skip work).
3. Zstd map compression (Luanti 5.5), SQLite tuning, media hash
   caching + HTTP offload (Luanti).
4. Batched lighting recalculation (Terasology); `lighting_complete`
   border flags (Luanti).
5. ABM→node-timer migration guidance; liquid queue caps (Luanti).
6. Homogeneous-group compression in voxel storage (Veloren chonks;
   palette sections are our equivalent).
7. LOD + horizon maps so view distance stops meaning "more full
   chunks" (Veloren; godot_voxel Transvoxel LOD for smooth terrain).
8. Persistence overhaul: stop storing JSON blobs in DB (Veloren);
   versioned binary chunk format (Luanti serialization v29: zstd,
   name↔id mapping in-block).

---

## 3. Gap list vs Argutara today

Current state (README v0.18.0, docs/DESIGN.md, docs/ARCHITECTURE.md,
`godot/scripts/main.gd`): Godot 4.8 client + Rust core + gdext bridge;
16-wide chunks, HEIGHT=64, RADIUS=4 (81 chunks meshed), face-culled
vertex-colored meshes, seed-deterministic terrain (wire carries edits
+ player state only), JSON/WebSocket protocol (Godot host + Rust
dedicated server speaking it), Nostr kind-22242 auth, texture-pack +
Minecraft pack import, huge feature surface (survival, biomes/caves,
farming/breeding/sorcery+Blight, machines, party modes, villages,
dimensions, MC import/export, relay world sync…).

Gaps, ranked by how much they'll hurt:

1. **No light propagation.** Day/night is global; no sky/block light
   channels, no torch-lit caves, no darkness mechanic, mob spawn
   rules can't key off light level. Every reference project has this;
   it's foundational (farming growth, Blight, sorcery, stealth,
   dungeon feel all want it). `main.gd` has LANTERN/EMBER blocks with
   nothing to emit into.
2. **Meshing in GDScript, monolith client.** `main.gd` is ~8,200 lines
   holding blocks/items/world/meshing/UI/net. ARCHITECTURE.md already
   says meshing data belongs in Rust; today the GDScript mirror does
   the work and gdext exposes only small helpers. No AO, variant
   shapes (stairs/slabs) render as cubes (README admits this),
   no texture atlas discipline stated, RADIUS=4 is small because
   meshing cost is paid in GDScript on the main thread.
3. **Numeric block IDs with a u8 ceiling.** `MAX_BLOCK := 254`,
   255 = missing-mod placeholder; items share the numeric space.
   ARCHITECTURE.md's namespaced-ID + per-world palette design is not
   what the client runs. Mods will collide/exhaust this immediately.
   Luanti (content IDs + name mapping in save) and Terasology
   (URIs) both solved this; godot_voxel uses 16-bit types.
4. **Fluids are "simple flow," partial.** README slice 10: oceans/
   swimming/boats/buckets done; full flow levels, rivers, waterfalls
   are roadmap. No scheduled-tick fluid queue with budget yet.
5. **JSON/WebSocket protocol, edits-only sync.** Works because terrain
   is seed-deterministic — breaks the moment a mod changes worldgen,
   a world is imported, or server/client versions skew. No chunk
   payload format, no compression, no entity replication schema, no
   interest management, TCP head-of-line blocking for entity state.
   (WebSocket is still right for web/PWA builds — see §4.7.)
6. **Lua mod runtime is roadmap, not real.** Data packs + example mods
   exist; sandboxed Lua with quotas (ARCHITECTURE tier 2) doesn't.
   No ABM/timer equivalent, no VoxelManip-equivalent bulk API, no
   formspec-equivalent declarative GUI for mods, no mod asset sync
   to joining clients (manifest warning exists; delivery doesn't).
7. **No LOD / horizon.** View distance = full chunks. Veloren and
   godot_voxel both show LOD is how you get vistas; we get fog at
   4 chunks. Also no occlusion/frustum discipline beyond Godot's.
8. **Entities are ad-hoc, not ECS/component-based; no RTSim dual.**
   Citizens/companies/Director need unloaded simulation (wages, quit
   at unpaid day 3, taxes) — today that's presumably ticked only
   where loaded or faked. No component schema driving save+net.
9. **Worldgen is local-only.** No global pass → rivers/waterfalls,
   roads between villages, faction territory shapes have no coherent
   source. (Veloren's pre-gen is one answer; a cheaper facet/region
   layer is another — §4.8.)
10. **Save format:** edit-log + seed (great for relay sync) but no
    palette-compressed chunk store, no light persistence, no node
    metadata/timer persistence story, height 64 vs Luanti ±31k /
    MC 384. Tall-world + underground depth is capped by design
    constants, not data.
11. **No pathfinding primitive** for NPCs/mobs (Luanti's lesson:
    behavior in mods, primitives in core). Goblins/villagers/wolves
    need grid A* with door/ladder/swim costs in Rust.
12. **Anti-cheat/authority asymmetry:** server validates edits, but
    inventory/vitals authority is split between GDScript host and
    Rust server implementations of the same protocol — two
    implementations to keep honest (ARCHITECTURE risk, already noted).

What we have that they don't (keep, don't trade away): Nostr identity
+ relay world sync with permission tiers, Argutus systems depth
(factions/tax/no-burned-money, companies, sorcery+machines parity,
Blight), both-controls + touch + VR parity ruling, Minecraft
import/export + texture-pack import, party modes, MIT-everything.
None of the four reference projects beats us on those axes; adoption
below is about engine primitives, not product shape.

---

## 4. Prioritized adoption queue (with benchmark plan)

Order = dependency + pain. Each item: clean-room source of the idea,
what we build, and the gate.

### 4.1 Light propagation (sky + block, 4-bit ×2) — DO FIRST

- **Idea from:** Luanti/Minecraft/Terasology model (§2.2), spec'd here,
  implemented in Rust core (`argutus-core`), mirrored to client via
  chunk payload/gdext. Two-queue unlight/relight, per-material
  attenuation, batched per-tick relight, `lighting_complete` border
  flags, packed byte/voxel persisted in chunk store.
- **Benchmark/gate:** correctness suite (torch in cave = exact
  Manhattan falloff; remove torch = back to dark; sky column under
  overhang; border crossing) + perf: full 16×64×16 chunk relight
  < 1 ms, single-block edit relight < 0.1 ms p95, 81-chunk initial
  light < 100 ms total on Tyler's PC class hardware. Visual: cave
  screenshot Tyler approves. No incumbent to beat — capability gate.

### 4.2 Rust meshing + vertex AO + atlas (replace GDScript meshing)

- **Idea from:** godot_voxel blocky mesher shape (MIT, may adapt with
  attribution, but Rust reimplementation is cleaner) + Luanti
  dirty-chunk discipline. Face-culled first, AO baked in vertex
  color, light channels baked per-vertex (smooth lighting), one
  atlas/material per surface class (opaque/cutout/transparent),
  true stair/slab/door geometry from block-shape definitions,
  meshing on worker threads with per-frame upload budget.
- **Benchmark/gate:** same seed/viewpoint, GDScript mesher vs Rust:
  ms/chunk, quads/chunk, draw calls, frame time at RADIUS 4/6/8.
  Replace only if ≥3× faster meshing and frame time no worse;
  screenshot parity (plus AO improvement) approved by Tyler.

### 4.3 Greedy meshing — only if 4.2 numbers demand it

- **Idea from:** Veloren (study-only; algorithm is textbook Lysenko).
  Merge key = (block, face texture, light, AO pattern, tint, flags).
- **Benchmark/gate:** prototype behind a flag on 4.2's harness.
  Adopt only if quad count drops ≥40% on real terrain *and* mesh
  CPU stays within 2× culled *and* no visible UV/AO artifacts.
  godot_voxel/Luanti prove culled is viable; greedy must earn it.

### 4.4 Namespaced IDs + palette chunk store (kill the u8 ceiling)

- **Idea from:** Luanti name↔id mapping persisted per MapBlock;
  Terasology URIs; our own ARCHITECTURE.md (already designed!).
  Registry: `argutus:stone`, `modid:name`; per-world u16 palette;
  chunk = palette + bit-packed indices + light byte + metadata map;
  zstd or deflate compression; versioned format + migration.
- **Benchmark/gate:** save/load roundtrip property tests (incl.
  unknown-mod blocks preserved as placeholders with original IDs —
  already our ruling), world file size vs current edit-log on a
  built-up world, chunk load < 0.5 ms. Migration path for existing
  saves/worlds tested before default-on.

### 4.5 Scheduled-tick system: fluids + node timers + ABM-lite

- **Idea from:** Luanti node timers (preferred) + capped liquid queue;
  Minecraft fluid levels. One Rust scheduler: per-position timers,
  fluid update queue with per-tick budget + priority by distance,
  random-tick (ABM-lite) only for registered common blocks with
  interval/chance and a hard CPU budget. Fluids: level 0–7, down-
  first spread, source rules, lava slower, interactions as data.
- **Benchmark/gate:** dam-break test (10k fluid cells settling):
  tick time p95, time-to-settle, zero cost when settled; crop/
  furnace/machine timers survive save/load and chunk unload
  (catch-up semantics defined + tested).

### 4.6 Lua mod runtime (the Luanti lesson, our sandbox)

- **Idea from:** Luanti API surface (register_*, groups, metadata,
  VoxelManip bulk, formspec-like declarative GUI, privileges) +
  Terasology manifest/dependency/version discipline. Runtime choice:
  embed Lua via a permissively-licensed Rust binding (evaluate
  `mlua` — MIT — vs Luau; benchmark startup + call overhead; no
  proprietary deps either way). Server-authoritative, instruction
  quotas, no FS/network, asset sync to clients by hash (Luanti
  media model) over existing transport/relay.
- **Benchmark/gate:** example mod from MODDING.md rebuilt in Lua
  (block+item+recipe+timer+GUI) through public API only; a hostile
  mod test (infinite loop, memory bomb, priv escalation via GUI
  fields) must be contained; per-tick mod CPU budget enforced.
  API versioning + migration-note policy in force before first
  third-party mod.

### 4.7 Protocol v2: binary chunk/entity sync, keep WebSocket where needed

- **Idea from:** Veloren channel split + compressed chunks;
  Terasology message schema; Luanti media-by-hash. Keep JSON/WS as
  the web/PWA + debug transport; add binary framing (palette chunk
  payloads from 4.4, entity component deltas, interest management)
  for native. Seed-determinism becomes an optimization (skip sending
  unedited chunks), not a correctness requirement — modded/imported
  worlds sync correctly.
- **Benchmark/gate:** join-time + bytes for fresh player at RADIUS 6
  (unedited vs heavily edited vs imported world), entity update
  bandwidth at 50 mobs, latency under 2% packet loss (native UDP
  option evaluated here — only adopt if numbers beat WS clearly;
  Luanti proves UDP, web build forbids it, so dual transport is
  the likely answer).

### 4.8 Region/facet worldgen layer (cheap Veloren/Terasology hybrid)

- **Idea from:** Terasology facets + Veloren global coherence, without
  finite pre-gen: deterministic low-res region fields (elevation,
  moisture, river paths carved by flow accumulation on the region
  grid, village/road/faction sites) computed from seed on demand and
  cached; chunk gen samples facets. Rivers flow downhill because the
  region grid says so.
- **Benchmark/gate:** river continuity test across 100 chunks (no
  uphill segments), chunk gen time regression < 20%, screenshot
  comparison Tyler approves. Existing worlds keep old gen (version
  pinned per world).

### 4.9 LOD horizon (distant terrain without full chunks)

- **Idea from:** Veloren LOD + horizon maps; godot_voxel Transvoxel
  only as a silhouette option (blocky game: heightmap-column LOD
  mesh with biome colors is more honest). LOD rings beyond RADIUS,
  generated from region facets (4.8) + edit overlay where known.
- **Benchmark/gate:** frame time + memory at effective view 32/64
  chunks vs today; pop-in judged by Tyler on the gaming PC/Deck.
  Adopt only if Deck holds target FPS.

### 4.10 ECS-lite entities + RTSim dual for citizens

- **Idea from:** Veloren/Terasology ECS + RTSim. Not a framework
  import: component structs in Rust core (position, health, job,
  purse, faction…), systems as functions, replication/persistence
  derived from component list; far/unloaded citizens demote to
  abstract agents (job/wage/tax/migration tick at low rate),
  promote near players. NPC/player same movement/collision rules.
- **Benchmark/gate:** 1,000 citizens simulated unloaded < 1 ms/tick
  amortized; wage/tax ledger identical whether loaded or abstract
  (no burned money, no double-pay on promote/demote) — property
  test, not eyeball.

### 4.11 Pathfinding primitive in core

- Grid A* (Rust) with movement costs (door, ladder, swim, jump,
  faction-claim avoidance), path caching, per-tick budget, exposed
  to Lua mods. Gate: villager/goblin scenarios in selftest; CPU
  budget under raid conditions (50 pathers).

### 4.12 ContentDB-equivalent via relay (later, cheap because Nostr)

- Luanti's in-client browser is proven; our version publishes
  mods/texture packs/worlds as signed relay events with hash-pinned
  payloads (already the world-sync pattern). Gate: install a mod
  from relay into a fresh client, join a server requiring it,
  hashes verify. No new infrastructure, no proprietary store.

Explicitly **not adopting**: Transvoxel smooth terrain as primary
(wrong game feel), Luanti formspec syntax (dated; declarative GUI
yes, that grammar no), Terasology multi-repo/Gradle shape, Veloren
finite pre-generated world as the only mode, any GPL/LGPL code or
assets, Irrlicht/Java stacks.

### Benchmark harness (build once, reuse for every gate above)

- Fixed seeds + fixed camera paths; headless Rust benches
  (`cargo bench`-style, criterion is MIT/Apache if wanted) for
  meshing/lighting/fluids/chunk load; Godot selftest scene emitting
  frame-time/quad/draw-call JSON; network test with byte counters.
- Numbers recorded in the PR/commit that flips each replacement,
  per Tyler's benchmark-before-replacing rule. Hardware targets:
  gaming PC (high), Steam Deck (floor), web build (sanity).

---

## 5. Luanti world/mod import feasibility

**World import: feasible, medium effort, high value** (huge existing
world/mod ecosystem; same spirit as our Minecraft import).

- **Format:** world dir with `map.sqlite` (SQLite, single `blocks`
  table, pos = hashed MapBlock coords, blob = serialized 16³ block),
  plus `world.mt` (game id, enabled mods, backend), player/auth/mod
  storage DBs. Block serialization is documented: big-endian,
  version byte (22–29), flags, `lighting_complete`, and since v29
  zstd compression + in-block name↔id mapping + timestamp; node data
  = content id (u16) + param1 (light) + param2 (orientation/level),
  then node metadata, timers, static objects. Older versions:
  zlib, no name mapping (ids resolved against the game's registry —
  import then needs that game's node list). Source:
  https://sys4.fr/gitea/luanti-org/luanti/src/commit/0bfd9bc09ea5aec9aa2b597e13efad2384c3ecf7/doc/world_format.md
- **Importer shape (clean-room, from format docs):** Rust tool reads
  SQLite (rusqlite is MIT; or shell out to sqlite3), decodes blocks,
  maps node names → Argutus blocks via a data-driven mapping table
  (`default:stone`→`argutus:stone`, `mcl_core:stone`→…, unknown →
  missing-mod placeholder preserving original name, per our ruling),
  param2 → orientation/fluid level where meaningful, metadata →
  chest/sign contents where shapes match, else preserved raw in
  placeholder metadata. Coordinate note: Luanti Y-up like us; world
  height ±31k vs our 64 → import a Y-slice (default around spawn/
  surface) with a loss/conversion report, same honesty standard as
  MC import. Lighting can be imported (param1) or relit (4.1).
- **Effort/risk:** decoder + mapping table + report ≈ one slice.
  Biggest risk is mapping-table breadth (VoxeLibre has hundreds of
  nodes), not the format. Ship with Minetest Game + VoxeLibre common
  blocks mapped, rest placeholders, report counts.
- **Schematics (.mts):** trivial by comparison (names + param2 +
  probability) — import as structure data packs. Do this first as
  the proof.
- **Lua mod porting reality:** mods will **not** run unmodified.
  Luanti mods assume `core.*` API, formspecs, ABMs, entity defs,
  inventory model, privilege system. A compatibility shim (like our
  Bukkit-shaped shim) can cover simple register_node/craft/abm mods
  once our Lua runtime (4.6) exists, but anything using formspecs,
  VoxelManip, or entity physics needs hand-porting. Honest label:
  "porting aid for simple mods," never "runs Luanti mods." Also
  license: ported mod code keeps its own license (often MIT/LGPL/
  GPL per-mod) — the *porter* must respect it; our shim itself is
  original MIT code. Texture packs: Luanti packs are loose PNGs
  named by node — mappable through the same name table, user-supplied
  only, never redistributed (same rule as MC packs).

---

## 6. Dependency license audit (Argutara stack)

Audited from `rust/Cargo.toml`, crate manifests, `rust/Cargo.lock`,
`godot/project.godot`, README. **Nothing proprietary found.** Flags
are about attribution/completeness, not freedom.

| Component | License | Verdict |
|---|---|---|
| Godot 4.8 engine | MIT (+ bundled third-party libs: FreeType, ENet, mbedTLS Apache-2.0, etc.) | Free. Must include Godot license text in distributed builds (credits screen / THIRD_PARTY file). Source: https://docs.godotengine.org/en/latest/about/complying_with_licenses.html |
| gdext (`godot` crate 0.4.5 + godot-core/macros/ffi/bindings/cell/codegen, gdextension-api) | **MPL-2.0** | Free, file-level copyleft. Fine unmodified in MIT game; publish changes if we patch gdext files; include MPL notice. Source: https://raw.githubusercontent.com/adalinesimonian/gdext/master/ReadMe.md |
| argutus-core / argutus-server | MIT (declared) | Ours. |
| argutus-gdext | **no `license` field in Cargo.toml** | Flag: add `license = "MIT"` for consistency (metadata only, no code change implied here). |
| serde / serde_core / serde_derive / serde_json 1.0.x | MIT OR Apache-2.0 | Free. Source: https://froglet.dev/licenses/Rust-WebAssembly-crates.txt |
| k256 0.13.4 (+ ecdsa, elliptic-curve, ff, group, signature, digest, sha2, hmac, rfc6979, sec1, spki, der, pkcs8, const-oid, base16ct, base64ct, crypto-bigint, crypto-common, block-buffer, generic-array, typenum, subtle, zeroize, cpufeatures, cfg-if, once_cell, rand_core, getrandom, wasi, libc) | MIT OR Apache-2.0 (RustCrypto family pattern; k256 verified) | Free. Source: https://licenses.dev/cargo/k256/0.11.6 |
| glam, heck, nanoserde(+derive), proc-macro2, quote, syn, venial, regex(+automata/syntax), aho-corasick, memchr, itoa, version_check | MIT OR Apache-2.0 (standard for these crates) | Free; verify mechanically (below) rather than by memory. |
| unicode-ident | MIT OR Apache-2.0, with Unicode data terms | Free; attribution via generated notices. |
| zmij 1.0.23 (transitive via serde_json 1.0.157) | **not verified in this pass** | Flag: unfamiliar crate in lockfile — verify license + provenance before next release; pin/justify or replace. |
| Fonts | none bundled found (no font files in tree; Godot default font is OFL-licensed upstream) | Free; if we add a display font, OFL/CC0 only, license file beside it. |
| Textures/art | built-in pack original (README); MC/Luanti packs user-supplied, never redistributed | Clean. Keep it that way; screenshots/docs are ours. |
| Web/PWA shell, icons | ours | Clean. |
| Build/export templates, Android SDK, OpenXR runtime | Godot templates MIT; Android SDK/Quest tooling has its own terms at build time only | No proprietary runtime dep in shipped game; sideload APK route already avoids Play Store. |

Missing hygiene (do before public release, cheap):

1. `THIRD_PARTY_LICENSES` file generated from Cargo.lock
   (`cargo-about` or `cargo-license`, both permissive) + Godot
   license text + MPL-2.0 notice for gdext; ship in every build and
   show in credits.
2. CI check: `cargo deny check licenses` with allowlist
   (MIT, Apache-2.0, BSD, ISC, Zlib, Unicode, OFL, MPL-2.0) so a
   future GPL/LGPL/proprietary crate fails the build loudly.
3. Verify `zmij` (above) and re-audit on every lockfile change.
4. Same audit for any future Lua runtime, SQLite, zstd, pathfinding,
   or ECS crate before adoption (§4) — permissive or it doesn't land.

---

## 7. Sources

- Luanti license/features: https://en.wikipedia.org/wiki/Minetest ·
  https://libregamewiki.org/Luanti ·
  https://docs.luanti.org/for-engine-devs/network-protocol/ ·
  https://api.luanti.org/definition-tables/ ·
  https://api.luanti.org/lua-voxel-manipulator/ ·
  https://doxy.minetest.net/namespacevoxalgo.html ·
  https://rubenwardy.com/minetest_modding_book/en/map/timers.html ·
  https://docs.luanti.org/for-creators/schematic/ ·
  https://sys4.fr/gitea/luanti-org/luanti/src/commit/0bfd9bc09ea5aec9aa2b597e13efad2384c3ecf7/doc/world_format.md
- VoxeLibre: https://central.sonatype.com/artifact/ch.zizka.luanti.games.Wuzzy/mineclone2 ·
  https://folly.io/articles/minecraft-vs-luanti
- Veloren: https://github.com/veloren/veloren ·
  https://www.thewebisfree.com/listing/veloren/ ·
  https://news.lavx.hu/article/veloren-s-unconventional-technical-choices-set-the-open-source-voxel-rpg-apart ·
  https://docs.veloren.net/veloren_rtsim/index.html ·
  https://docs.veloren.net/src/veloren_voxygen/mesh/greedy.rs.html
- Terasology: https://www.thewebisfree.com/listing/terasology/ ·
  https://hysenlabs.com/projects/movingblocks-terasology ·
  https://forum.terasology.org/threads/architecture-vision.690/
- godot_voxel: https://bestgithubrepositories.com/Zylann/godot_voxel ·
  https://git.engineer-game.org/Engineer/godot_voxel/src/branch/blocky_fluids/doc/source/blocky_terrain.md
- Meshing benchmarks: https://github.com/lostbeard/aubscraft/blob/HEAD/Research/voxel-lod-mesh-optimization.md
- Godot/gdext/crates: https://docs.godotengine.org/en/latest/about/complying_with_licenses.html ·
  https://raw.githubusercontent.com/adalinesimonian/gdext/master/ReadMe.md ·
  https://froglet.dev/licenses/Rust-WebAssembly-crates.txt ·
  https://licenses.dev/cargo/k256/0.11.6

Local: README.md, docs/DESIGN.md, docs/ARCHITECTURE.md, docs/MODDING.md,
godot/scripts/main.gd, godot/project.godot, rust/Cargo.toml,
rust/Cargo.lock, rust/crates/*/Cargo.toml (read 2026-12-18).

## Vintage Story (proprietary — behavior reference only)

No code, assets, names, or lore copied; mechanics studied as behavior.
Systems noted: temporal stability + rifts, knapping/clay-forming/
smithing minigame crafting, prospecting/geology, seasons + food
spoilage/preservation, primitive progression (stone→bronze→iron→
steel), chiseling sub-voxel detail, handbook guide, seraph lore arc.

Adoption for Argutara:
- **Veil Stability** (implemented v0.22): original name/mechanics —
  drains underground/near rifts/in Blight, restores at daylight
  surface, low-stability distortion + hostile spawns + Hollowing
  interaction, ward/scrubber mitigation at sorcery/machine parity.
- **Chiseling** (implemented v0.22): 16³ sub-voxels, material
  preserved, cap 512 blocks, net-synced, saved.
- Queued: knapping-style shaped crafting minigame, prospecting pick
  (density readings), food spoilage + preservation (cellar/smoke),
  handbook (in-game guide pages), seasons already partial.


## Hard constraint: infinite map (Tyler, 2026-12-18)

NO finite map. Worldgen adoption keeps infinite chunk streaming;
Veloren's finite-map model is rejected — its region simulation may
only be adapted as infinite tiled regions. Tyler approved the
clean-room adoption queue (lighting, Rust meshing/AO, palette store,
scheduled ticks, Lua mods, protocol v2, facet worldgen infinite,
LOD, ECS-lite, pathfinding, relay ContentDB) with benchmark gates,
to proceed after the playtest fix batch publishes.


## Mineclonia + NodeCore (study-only)

- **Mineclonia** (Luanti game, GPL — study only): Minecraft-parity
  lessons — parity is a checklist discipline (mobs, redstone-like
  mesecons, enchanting, dimensions), API limits show where engine
  features (lighting, entities) matter more than content. Adoption:
  parity checklist method for docs/PARITY.md; no code/assets.
- **NodeCore** (Luanti game): minimalist in-world interaction — no
  inventory-GUI crafting, crafting by placing/punching in world,
  lens/tool discovery, progression through observation. Lessons for
  Argutus tutorial/primitive progression: teach by doing in-world
  (knapping, clay forming, first fire), discovery prompts over text
  walls, tools as keys to new interactions. Adoption candidates
  (benchmark-gated): in-world primitive crafting stations, discovery
  handbook entries unlocked by first encounter.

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
