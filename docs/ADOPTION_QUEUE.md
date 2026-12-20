# Argutara adoption queue (Tyler rulings 2026-12-18)

Benchmark-gated slices, publish per slice. Engine status honest as of
2026-12-18 evening (post-v0.22.9, unpublished): 86 core tests pass,
headless selftest PASS with engine scenarios.

## Engine (clean-room)
- [x] §4.1 Light propagation — Rust via gdext live since v0.22.6
  (0.91 ms/chunk), GDScript mirror fallback for no-bridge builds.
  Cave screenshot approval still Tyler's to give.
- [x] §4.2 Rust meshing/AO — gdext swap LIVE (bridge builds; GDScript
  mesher remains fallback + chiseled-chunk path). Head-to-head gate
  in selftest, end-to-end incl. border packing + bridge conversion,
  dense chunk (15,144 verts), median of 5x10: GDScript 300–525 ms vs
  Rust 21–32 ms = 14.3–16.6x across three runs on a loaded VM
  (load ~10, absolutes inflated; ratio is the gate, ≥3x passed).
  Vertex/normal/UV/index parity exact, color diff 0.00000 via
  `legacy_client_light` (GDScript light curve); smooth/warm light
  model stays in core behind a future screenshot-approved flip.
- [x] §4.4 Palette chunk store — save migration wired: edits persist
  as ARGCHK palette chunks in `chunks.argchk` beside `save.txt`
  (namespaced IDs, air edits marked, unknown legacy numbers
  preserved). Existing text saves migrate on first bridge load
  (bundle written + read-back verified, `save.txt.bak-v1` kept).
  Dual-write transition: text edit lines remain for no-bridge
  builds; bundle preferred on load when fresh + decodable, corrupt
  or stale bundle falls back to text and re-migrates. Removing the
  text lines is gated on bridge availability on all platforms.
- [x] §4.5 Scheduled ticks — Rust scheduler via gdext at 20 TPS,
  GDScript mirror with identical semantics (selftest runs both).
  Fluid lane replaces the scan-all-edits flow timer (enqueue on
  edit/neighbor change, nearest-first, 512/tick budget); farm (80t)
  and blight (200t) beats are repeating node timers. Random-tick
  lane exposed in core/bridge, no consumer yet.
- [x] §4.6 Lua mods — sandboxed Lua-subset interpreter
  (lua_mods.gd, quota/no FS-network, hooks, example mod; relay
  installs stay data-tier). register_block/item/recipe APPLIED to
  the real registry: placeable/craftable, namespaced, 12 byte
  slots + save-safe 255 placeholders with sidecar identity,
  allocation recorded in saves and reconciled on load.
- [x] §4.7 Protocol v2 — binary chunk/entity codec + negotiation,
  v1 JSON fallback (protocol_v2.gd).
- [x] §4.8 Infinite region worldgen — deterministic tiled regions,
  facet pipeline (region_worldgen.gd); §4.9 LOD horizon live;
  §4.10 ECS/RTSim (ecs_rtsim.gd: needs/jobs/task+path queues wired
  to SiteGen citizens, BT intents executed as destinations) +
  behavior-tree NPCs (behavior_tree.gd: villager/guard/mercenary
  citizens + hostile/passive/neutral/villager mob trees driving
  main.gd mobs) + faction site gen (site_gen.gd);
  §4.11 pathfinding, §4.12 relay mod browser live earlier.
- [ ] §4.3 Greedy meshing (only if numbers demand).

## Content systems (in progress, content_systems.gd)
WorldEdit wand/fill/copy/rotate/undo · logic + rune circuits parity ·
rails/minecarts · enchanting/anvil + machine bench · brewing ·
beds/spawn/day-skip vote · banners/shields/fireworks ·
hardcore/UHC/peaceful · data packs JSON · scoreboards/boss bars ·
biome ambience/weather/moon phases.

## Queued next
- [x] Server-sent media by hash (server_media.gd), seasons visual,
  underground biomes, structure depth, command blocks/functions,
  mod custom dimensions, relay music discs, armor trims
  (world_content2.gd) — logic+selftest; in-world visual wiring
  continues per slice.
- [x] Android APK — SDK installed manually, debug-signed sideload
  APK in publish pipeline. Quest APK: Gradle plugin repo blocked
  by egress proxy auth (honest blocker; preset + android_source
  ready).
- [x] Voice audio — packet/jitter/PTT + session/mixer
  (voice_audio.gd); opus bound via Rust `opus` crate in
  argutus-gdext (desktop; ADPCM fallback web/Android/Quest).
  Lane B: media consent dialog + persistent hash-bound trust,
  protocol v2 entity delta live incl. removals (Godot + Rust
  server), structure/site stamping into chunks.
- Schematic sharing relay trade, shader preset tier polish,
  replay/photo polish, map/compass/clock, name tags/leads/saddles,
  villager trade depth, spectator camera paths.

## Deepening batch v0.23.4 (2026-12-18 late)
- [x] Lua register_* applied to registry: placeable/craftable, 12 slotted
  mod blocks (byte cap) + namespaced placeholders beyond, save-safe
  allocation reconcile.
- [x] ECS needs/jobs/path queue; BT mob trees (hostile/passive/neutral/
  villager) executing intents.
- [x] Media consent dialog + persistent hash-bound per-server trust.
- [x] Voice session/mixer + Rust opus binding live (desktop bridge;
  ADPCM web/Android/Quest). Mic hardware test pending Tyler.
- [x] Entity delta live incl. removals/resync (client + Rust server).
- [x] Structure stamping into chunks (stronghold/mineshaft/monument/
  treasure + sites), player edits overlay after.
- [x] Threaded meshing proven: max main-thread 5.1ms, snapshot 0.24ms,
  stale-drop/requeue, capability-gated fallback. docs/THREADED_MESHING.md
- [x] Quest manual APK route (no Gradle): 44.3MB structurally verified,
  not headset-tested. docs/QUEST.md
- [x] Selftest hermetic + fluid levels persist (real save pollution bug).
