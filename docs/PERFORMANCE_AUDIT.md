# Argutara performance audit (2026-12-20)

Scope: optimization/performance only. No code was changed for this audit;
this document is the only write. It complements `docs/PERF_AUDIT.md`
(v0.23.5 hitch hunt) and `docs/THREADED_MESHING.md` — several fixes from
those (threaded Rust meshing, budgeted pumps, incremental autosave,
5 Hz mob decisions, incremental minimap) are in place and are credited
below where they already solve a problem.

Method: static analysis of `godot/scripts/` (99 scripts, 100,639 lines;
`main.gd` alone is 17,644 lines / 725 KB) plus two headless runs on this
VM (1.5 shared CPU, other lanes active — absolute numbers are pessimistic
vs Tyler's PC/Mac; ratios and rankings are the signal):

- `-- --selftest`: **PASS, 95.2 s wall**. Bench lines:
  `mesh chunk=(1,0) verts=14352 gd_ms=178.701 rust_ms=2.993 speedup=59.71x`;
  `threaded-mesh chunks=81 frames=157 max_main_ms=11.567 avg_main_ms=1.429
  wall_ms=594.2 snapshot_avg_ms=0.274 cold_snapshot_ms=33.952
  sync_total_ms=578.3 sync_per_chunk_ms=7.140 inflight_cap=3`;
  `light chunk gdscript avg_ms=0.710`.
- `-- --framesim=1800` (20k edits, 24 mobs, sprint east, rain):
  **cpu_avg=5.23 ms, p50=2.37, p95=22.03, p99=37.02, worst=77.30,
  130/1800 frames >16.7 ms, 71 >25 ms**. Section totals over 1800 frames:
  content_visuals 3023 ms (1.68 ms/frame), stream_gen 1836 (1.02),
  ecs_live 1049 (0.58 amortized; 1.75 on frames where the 20 Hz tick
  fires), mesh_pump 840 (0.47), player_edit 756 (0.42), mobs 621 (0.35),
  misc_systems 535 (0.30). Per-section *maxima* (~30 ms almost
  everywhere) look like VM CPU contention, not code; averages are used
  for ranking.

## Ranked findings

### 1. No-bridge platforms still run the GDScript mirror — 60x meshing (CRITICAL on web/Android/Quest, chiseled chunks everywhere)

The Rust bridge exists only for linux/windows/macos x86_64+arm64-mac
(`godot/argutus_core.gdextension` lists `.so`/`.dll`/`.dylib` only).
Web, Android and Quest presets explicitly exclude it
(`godot/export_presets.cfg:190,230,478` `exclude_filter="*.gdextension"`,
`extensions_support=false`), so those builds mesh, generate terrain and
light entirely in GDScript: `build_chunk_arrays` falls to
`build_chunk_arrays_gd` (`main.gd:2316-2325`), `generate_chunk` to
`generate_chunk_mirror` (`main.gd:1619-1626`), light to the GD BFS
(`main.gd:1918+`). Measured today: one chunk mesh **178.7 ms GD vs
3.0 ms Rust**. With the sync fallback cap of 1 chunk/frame
(`MESH_SYNC_PER_FRAME`, `main.gd:2639`), a fresh 9x9 area on web takes
≥81 frames of ~180 ms slices — i.e. seconds of slideshow, and initial
load sync-drains the whole queue (`ensure_world`, `main.gd:10949-10950`;
`start_single` does 6/frame behind the loading bar, `main.gd:11075`).
Desktop is not immune: any chunk containing a chiseled cell is forced
onto the GD mesher (`main.gd:2320-2321`, `mesh_threadable` 2654-2659),
and `chunk_has_chiseled` (`main.gd:2327-2333`) is an O(all chiseled
cells, cap 512) linear scan called from `mesh_threadable` for every
queued chunk every frame, from harvest, and from `build_chunk_arrays`.
An older/stale bridge without `mesh_thread_safe`/`mesh_chunk_neighbors`
also degrades to sync Rust at 7.14 ms/chunk, 1/frame.
Fix direction: ship an arm64 Android/Quest gdextension (NDK cross-build;
threaded meshing then activates with no client change per
THREADED_MESHING.md); teach the Rust mesher chiseled cells (or mesh the
base chunk in Rust and only the chiseled cells in GD — they already get
separate nodes); index chiseled cells by chunk; for web, at minimum
raise the sync cap behind the loading screen and lower default radius.

### 2. Streaming throughput is capped far below movement speed (HIGH — pop-in)

Generation is 1 chunk per `stream_chunks()` call
(`gen_budget := 1`, `main.gd:2848`) and calls are throttled to every
0.1 s (`main.gd:14449-14455`): **max 10 chunks/s generated**, regardless
of CPU headroom. Crossing one chunk border at radius 4 needs a new
11-chunk column (1.1 s of generation); at radius 10, 23 chunks (2.3 s).
Sprint is 7 m/s (chunk every 2.3 s), flight/vehicles/boats are faster,
teleports and join (`client_world_state` clears all chunks,
`main.gd:11823-11836`) restart from zero at the same 10/s. Meshing adds
its own caps: 1 dispatch + 1 upload per frame, 2 ms budget
(`main.gd:2636-2639`, `pump_mesh_queue` 2776+), so even with idle worker
threads a 441-chunk radius-10 ring needs ≥441 frames (~7.4 s at 60 fps)
to appear. The 2.5 ms generation deadline is dead code as written —
`gen_budget < 2` is true before the first chunk, so the deadline only
ever *prevents* the one allowed chunk if the call itself started late.
Fix: budget by time, not count (generate until ~2-3 ms spent, several
chunks on fast machines), call `stream_chunks` every frame while the
missing list is non-empty, raise dispatch/upload caps when the queue is
deep (e.g. scale with queue depth), and keep a small chunk cache across
teleport/join instead of clearing.

### 3. Chunk generation still does heavy GDScript stamping on the main thread (HIGH)

Even with the Rust terrain core, every generated chunk runs
`stamp_structures` + `stamp_region_sites` on the main thread
(`main.gd:1629-1635`): 9 region site lookups, a river plan built with
two lambdas + a context dictionary, site stamping and
`WorldContent2.stamp_into_chunk` with another lambda
(`main.gd:1638-1673`). framesim `stream_gen` averaged 1.02 ms/frame
while sprinting — the second-largest section — and that is with the
10 chunks/s cap throttling it; uncapping generation (finding 2) makes
this the next wall. Related: `ensure_chunk_light` runs inside
`mesh_snapshot` (`main.gd:2695`), so a light-dirty chunk pays full
relight + GD border packing (`compute_light_for_data` packs 4x64x16
border cells in GD loops, `main.gd:1924-1945`) on the main thread before
dispatch — `cold_snapshot_ms=33.952` in today's bench vs 0.274 ms warm.
Fix: move stamping into Rust `generate_chunk` (it already owns terrain;
sites/rivers are deterministic), or cache per-region stamp lists and
apply with packed-array writes; compute light on the worker from the
snapshot (neighbors are already copied) instead of pre-dispatch.

### 4. content_visuals precipitation is the largest per-frame cost in rain (HIGH when raining)

framesim's top section: 1.68 ms/frame average. The cause is
`_update_precip` (`content_visuals.gd:421-483`): 500-900 drops as
individual Dictionaries, half integrated per frame (already an
optimization), each doing dictionary reads/writes plus **two**
`MultiMesh.set_instance_transform` calls (precip + zero-scale splash),
a surface-cache dictionary lookup per drop, and the whole surface cache
cleared every second (`content_visuals.gd:426-429`). On top, main builds
a fresh 9-key context Dictionary + `Callable` every frame to call it
(`main.gd:14403-14410`), and `refresh_hud` rebuilds boss/scoreboard
signature strings (keys + sort + join) every tick even when both are
empty (`content_visuals.gd:193-221`). Fix: store drops in packed arrays
(positions/speeds as `PackedVector3Array`/`PackedFloat32Array`), skip
the splash transform write when unchanged, use `GPUParticles3D` where
the renderer allows (compatibility renderer is the constraint — check
Quest), and early-out signature building when bars/slot are empty.

### 5. 20 Hz live-systems tick: ECS + citizen reconciliation dictionary churn (MEDIUM-HIGH)

`update_live_systems` (`main.gd:14171-14272`) runs every 0.05 s:
`ecs_hostiles = mobs.filter(lambda)` allocation, `ecs.tick`, then
`reconcile_citizen_bodies` (`main.gd:14274-14300`) which allocates a
citizens array of dictionaries via `ecs.query` + `components_of` per
citizen, and `WorldLife.reconcile_bodies` then does `ctx.duplicate()`
**per citizen** and three `sort_custom` passes
(`world_life.gd:1888-1934`); applying updates is O(citizens x mobs)
linear search (`main.gd:14288-14292`). The same tick also recomputes
underground biome + season visuals + `height_at_local` +
`content_biome_key()` (noise evaluations) and voice PTT state.
framesim: 0.58 ms/frame amortized, 1.75 ms on tick frames — a
metronome hitch every third frame at 60 fps. Fix: reconcile at 4 Hz
(bodies don't need 20 Hz), pass ctx by reference with a `has_body`
parameter instead of duplicating, keep an id->mob dictionary, cache
biome/season per chunk-crossing instead of per tick.

### 6. Module count: everything preloads, everything instantiates, everything serializes (MEDIUM-HIGH startup + save)

`main.gd` preloads **97 of the 99 scripts** (only `bukkit_shim.gd` and
itself excluded; preloads at `main.gd:30-97,429-453` and scattered
later, e.g. `MapUi` at 17416, `Schematics`/`RelayMods` at the end).
~62 module instances are created in member-variable initializers
(`main.gd:441-529`) before `_ready` even runs — including modules a
given session may never touch (party modes, dungeon generator,
accessibility audit, data-pack examples...). 42 scripts define `_init`.
Consequences: (a) startup parses/loads 100,639 lines / 3.8 MB of GDScript
before the menu (menu world-gen is deferred, good, but script load,
`build_hud`, atlas painting and `build_menu` are not); (b) 51 modules
serialize `JSON.stringify(x.to_dict())` into **every** save header
(`main.gd:12098-12148`), most of them untouched default state — measured
save header is 29,262 bytes for a 2,008-edit world, with
`sorcery_spells` alone 6,351 B, `achievements_wiring` 4,217 B,
`music_discs` 3,086 B (static catalogs re-serialized every autosave);
(c) ~13,125 lines (13% of all script) are selftest code shipped in the
export, and the full selftest takes **95 s** wall on this VM — that is
the publish-gate cost of the module count, and it grows with every
Gemini lane. Fix: lazy-instantiate modules on first use (or at least
the command/panel-only ones), skip `to_dict` for modules whose state
equals default (dirty flag), don't serialize static catalogs, and
consider splitting selftest into per-module suites that can run in
parallel / only for changed modules in CI. `load()` on demand instead
of `preload` for rarely-opened panels would cut menu startup.

### 7. Save/load: dual-write + unbudgeted header/sidecar, load reads every backup (MEDIUM)

Autosave is incremental for edit lines (3,000/frame slices, 1.5 ms pump,
`main.gd:12270+`) — good — but the header (51 JSON stringifies + all
chests/machines/chiseled/fluid lines, `main.gd:12070-12176`) is written
synchronously in the first frame of the job (`main.gd:12177-12192`), and
`write_save_sidecar` then re-reads the entire save file, SHA-256s it,
and copies backups (`main.gd:12217-12250`), all unbudgeted in one pump
slice. Every save dual-writes text edits **and** the palette bundle
(measured: 57,224 B text vs 13,175 B palette for 2,008 edits; text edit
lines average 13.9 B, so 20k edits ≈ 272 KB text, 100k ≈ 1.36 MB,
before header). Load is the mirror: reads the primary plus **every**
`save.txt.bak*` file fully, validates + checksums each
(`main.gd:12442-12483`), splits the whole text, then runs a
~50-branch `begins_with` chain per line with 51 `JSON.parse_string`
calls (`main.gd:12498+`). Fix: budget the header across frames or move
module JSON to a sidecar written only when dirty; make the palette
bundle authoritative once verified (stop dual-writing text edits);
validate backups lazily (only if primary fails); hash while writing
instead of re-reading.

### 8. Mob simulation is dictionary-per-entity with per-frame churn (MEDIUM)

Each mob is a Dictionary with ~25 keys (`spawn_mob`, `main.gd:4570+`);
`update_mobs` (322 lines, `main.gd:4758-5079`) does ~20 dictionary
get/set per mob per frame, calls `mob_def` twice per mob, allocates a
default `{}` for `mob.get("traits", {})` twice, and runs several
`collides_at`/`get_block` dictionary lookups per mob. Spawn-cap checks
use `mobs.filter(lambda)` (allocating arrays) on the 8 s timer.
Tamed/breeding scans are O(mobs) per mob. Caps keep ambient mobs small
(10 animals, 5-12 hostiles) but villagers/citizens/party/bosses stack
on top, and `update_hydrology` spawns a fish/squid with
`randf() < 0.2` **per frame** while the player is in water
(`main.gd:9377`) — ~12 spawn attempts/s at 60 fps, each building a
~15-part node tree (`make_mob_node`, 173 lines) — pure churn until the
48-block despawn reaps them. framesim mobs section: 0.35 ms/frame
average with 24 mobs. Fix: delta-scale the fish spawn (and cap aquatic
mobs), cache `def`/`traits` in locals once, replace filter-counts with
counters maintained on spawn/despawn, spatial-hash mobs if counts grow.

### 9. Network: good binary core, JSON hot edges, no interest management (MEDIUM)

Protocol v2 is genuinely efficient where it applies: palette+RLE chunk
frames, entity deltas against per-peer state, fixed-point positions
(`protocol_v2.gd:441+,631+`). The edges are not: `player_state` is JSON
at 20 Hz per peer (`main.gd:11945-11958`), rebroadcast by the host to
every other peer (`main.gd:11853-11855`) — O(n^2) JSON messages, each
re-encoded per recipient because `broadcast_message` loops
`send_message` -> `encode_out` -> `JSON.stringify` per peer
(`main.gd:11158-11172`); mob deltas are likewise re-diffed per peer
every 0.2 s. Join sends **all** edits as one JSON `world_state`
(`main.gd:10834-10837`; ~18 B/edit, so 20k edits ≈ 360 KB JSON, then
the client clears chunks and re-streams at 10 chunks/s, finding 2).
Voice frames are base64 inside JSON (`voice_audio.gd:279`, +33% plus
keys) at 50 frames/s, host-rebroadcast to all peers regardless of
distance (proximity is only applied at mix time). `poll_sockets`
drains unbounded packets per frame per peer (`main.gd:11405,11443`).
No interest management anywhere: every peer gets every mob/player.
Fix: binary player_state (v2 type), encode-once broadcast for identical
frames, chunked/binary world_state (edit_batch frames already exist),
distance-gate voice relay, per-frame packet budget. Fine for LAN
2-4 players today; this is the scaling ceiling.

### 10. Memory & rendering: meshes dominate, no greedy/LOD/occlusion (MEDIUM)

Chunk voxel+light is small and bounded: 32 KB/chunk, 121 loaded chunks
at radius 4 = 3.8 MiB, 529 at radius 10 = 16.5 MiB. Meshes are the
memory: the bench chunk has 14,352 verts (3,588 faces, no greedy
merging), ~0.7 MB of vertex/normal/color/uv/index arrays; 81-441 chunk
MeshInstances at that scale is tens of MB GPU+CPU and 81-441 draw calls
plus 4 directional shadow splits (`main.gd:1114-1116`, 160 m shadow
distance) re-rendering casters, one alpha-scissor material for all
chunks (`main.gd:1100-1105`), no occlusion culling and no mesh LODs in
`project.godot`. Threaded-mesh snapshots copy 292 KiB per job
(data+light+8 neighbors x2+atlas, `main.gd:2664-2701`); 8 in flight =
2.3 MiB plus results — acceptable, but the atlas (16 KB) is duplicated
per job for no reason. Unbounded growth over a long session:
`mesh_gen` is never erased (one entry per chunk ever visited, by
design), `edits`/`edits_by_chunk`, `corruption`, `spawned_villages`,
`iso_icon_cache` (cleared only on pack change). The texture atlas is a
non-issue: 95 tiles, 256x384, ~0.5 MB with mips, painted in code.
Fix: greedy meshing is the big lever (face count and memory both drop
several-fold on flat terrain) if radius 8-10 is a target; otherwise
cap shadow distance by render radius, share the atlas array in
snapshots (it's read-only), and add a `mesh_gen` epoch sweep.

### 11. Per-frame profiler/HUD overhead and misc dictionary churn (LOW)

The hitch profiler itself allocates every frame: `prof_frame = {}`
(`main.gd:14342`), ~20 `prof_mark` string-keyed dictionary updates,
`perf_tracker.record_frame` building a sections dictionary
(`main.gd:696-701`), `frame_ms_ring.pop_front()` O(240) shift
(`main.gd:14347`). `update_hud` builds a string cache key with a
`map(lambda)` over hotbar counts on every call (`main.gd:13857-13860`;
114 call sites, though not per-frame in normal play) and `jade_text`
raycasts + `nearest_village` per call. `content_biome_key()` /
`height_at()` noise evaluations repeat several times per frame across
content_visuals ctx, ambience and live systems. `stream_chunks` scans
(2r+3)^2 + (2r+1)^2 cells, allocates `chunks.keys()`, and
`sort_custom` with a lambda over the mesh queue on every 0.1 s call
(`main.gd:2835-2877`); `queue_mesh` does a linear `mesh_queue.has(key)`
(`main.gd:2598-2610`). All small individually; together they're the
kind of constant tax that shows up as p50 creep. Fix: fixed-size
profiler arrays indexed by section id, cache biome/height per frame,
only sort the mesh queue when it changed.

### 12. Build size: engine template dominates, Rust libs unstripped, music is the PCK (LOW-MEDIUM)

Linux zip 43.7 MiB = exe 86.7 MiB (42.5 compressed) + `.so` 4.4 MiB
(1.25 compressed). Windows zip 52.1 MiB, macOS tar 76 MiB, Android APK
66 MiB, Quest 43 MiB, web 31 MiB wasm + 15 MiB pck. The Godot template
is most of every download; the PCK is mostly audio (12 MB, of which
11 MB is 6 music tracks) plus 3.8 MB of script source (export mode 2,
compressed bytecode). Rust has no `[profile.release]` tuning
(`rust/Cargo.toml` is workspace-members only): `libargutus_gdext.so` is
**not stripped** (10,793 symbols), the Windows DLL is 14 MB and the
macOS universal dylib 32 MB in `godot/bin/`. Exports use
`export_filter="all_resources"` with no excludes on desktop presets.
Fix: `strip = true`, `lto = "thin"`, `codegen-units = 1` for the gdext
crate (expect the .so/DLL/dylib to shrink several-fold; verify threaded
meshing still passes selftest), consider a custom export template
without unused modules (OpenXR on desktop builds, etc.) if download
size matters, and note music is the only PCK item worth compressing
further (lower bitrate or fewer bundled tracks).

## Startup

Menu startup is architecturally right — world generation is deferred to
Singleplayer/world-select (`main.gd:1222-1226`) — but everything else
is front-loaded: 97 script preloads, ~62 module constructions, HUD
build (381 lines), atlas tile painting (95 tiles, per-pixel GD loops in
`texture_packs.gd:205-258`), menu build + 640x360 panorama painted with
per-pixel `set_pixel` loops (`main.gd:10982-11025`), Lua mod load,
identity load, updater check, and relay/market WebSocket fetches, all
before first input. Measured headless on this VM (timestamped stdout):
engine banner at 0.10 s, **"Rust core bridge active" (first `_ready`
print) at 5.14 s** — i.e. ~5.0 s of script preload/parse + module
construction before `_ready` body runs — texture pack/atlas done at
6.40 s, **menu ready at 6.87 s**. `--single` reached "world ready:
81 chunks meshed" at 9.89 s (bridge print 7.01 s that run; VM noise
±2 s, but the preload block is consistently the dominant term).
World start then sync-generates (2r+1)^2 chunks and sync-meshes them
6/frame behind the loading bar (`main.gd:11052-11089`) — at radius 4
that's 81 chunks; on the GD mirror (finding 1) that's the
multi-second freeze. Lazy-loading panel/command modules (finding 6)
is the startup fix; nothing else is close.

## What's already good (don't regress)

Threaded meshing with immutable snapshots and stale-drop; budgeted
mesh/save/minimap pumps with progress guarantees; incremental edit
index; 5 Hz staggered mob BT with cached intent; palette chunk store
(4.4x smaller than text edits); binary protocol v2 chunk/entity sync;
threaded music loading; pooled HUD icons; render-distance slider with
auto-tune; per-section hitch profiler + `hitch.log` (keep it, just make
it cheaper per finding 11).

## Suggested order of work

1. Arm64 bridge for Android/Quest + Rust chiseled meshing (finding 1) —
   removes the 60x cliff.
2. Time-budgeted streaming generation + queue-depth-scaled mesh caps
   (finding 2) — removes pop-in on desktop.
3. Packed-array precipitation + ECS reconcile at 4 Hz (findings 4-5) —
   biggest steady-state frame wins measured.
4. Lazy modules + dirty-only save serialization (finding 6) — startup
   and autosave.
5. Rust release profile strip/LTO (finding 12) — free download size.
6. Binary player_state/world_state + encode-once broadcast (finding 9)
   before any >4-player push.
