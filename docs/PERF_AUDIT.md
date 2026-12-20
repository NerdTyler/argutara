# Argutara performance audit (v0.23.5 hitch hunt)

Tyler report: still hitching on v0.23.4. Method: headless fixed-step
frame simulation (`-- --framesim=3600`, 20k edits, 24 mobs, sprinting
east through streaming), per-section profiler in `_process`
(`prof_mark`), F3 "Worst frame culprit", `user://hitch.log` appends
every >25 ms frame with top sections. Numbers below are VM headless
CPU measurements, not Tyler's Mac frame times; his retest is the
verdict.

## Measured frame times (bridge-enabled Linux path, 3600 frames)

| | avg | p50 | p95 | p99 | worst | >16.7ms | >25ms |
|---|---|---|---|---|---|---|---|
| Before | 3.72 ms | 0.85 | 6.73 | 131.55 | 271.20 | 89 | 72 |
| After fixes | 2.77 ms | 1.54 | 8.13 | 21.86 | 57.44 | 66 | 21 |

No-bridge mirror path (what macOS/Windows actually ran — see #1):
avg 16.64 ms, p95 129.82, worst 371.22, mesh pump avg 9.17 ms /
max 259.28, stream gen avg 5.63 / max 157.09 (1800 frames).

## Findings ranked by impact

1. **macOS/Windows had no Rust bridge at all.** Only the Linux
   `libargutus_gdext.so` existed; the `.gdextension` listed a `.dll`
   and `.dylib` that were never built. Mac/Windows silently ran the
   GDScript mesher/worldgen/light mirror — 14–17× slower meshing.
   This was the hitch. Fix: cross-build all three targets
   (cargo-zigbuild, opus feature-gated off for cross builds, voice
   falls back to ADPCM there), package DLL in the Windows zip and
   universal dylib in the mac app, verify in publish.
   Note: first 3-target parallel build OOM-killed on this VM;
   sequential `-j2` + codegen-units=8 is the working recipe.
2. **LOD horizon rebuilds** up to 213 ms in one frame, plus minimap
   full re-renders. Tyler then ruled: no fake background landscape.
   LOD is now off by default (dormant behind `/lod on`), fog closes
   at the render-distance edge, render distance is a persisted
   2–10 chunk slider with auto-tune. Minimap/world-map rendering is
   incremental (96×96, row-budgeted 800 µs/frame).
3. **Chunk streaming generation** up to 267 ms/frame. Capped to one
   chunk per stream call with a time deadline; deferred chunks keep
   generating even when the mesh queue empties.
4. **Autosave** up to 90 ms with large edit counts. Now incremental
   over 3,000 edits: header, 3,000-line edit slices, palette bundle
   in later slices, 1,500 µs/frame pump. Dirty-only.
5. **Mesh pump/GPU upload** up to 66 ms. Budgets tightened:
   2,000 µs frame budget, 1 dispatch + 1 upload + 1 sync per frame.
6. **Periodic system scans**: machine discovery scanned every edit
   every second; crop growth scanned 49×49×7 cells; `near_block`
   radius>6 scanned thousands of cells; blight ward check inside
   the spread loop; site cache cleared wholesale. All now walk
   nearby edit lists / hoisted / evict-oldest.
7. **Mob behavior trees** decided every mob every frame, each
   scanning other mobs (O(n²)); surface height looked up per frame.
   Decisions now 5 Hz staggered by mob-local clock with cached
   intent (movement still per-frame), surface cached/staggered,
   ECS hostile list precomputed once per tick.
8. **Music decode** blocked on track start (synchronous OGG load).
   Now threaded resource loading.
9. **GDScript mesher** (mirror path): per-corner lambda + dictionary
   `get_block` AO. Now precomputed 18×(H+2)×18 occlusion grid with
   index-delta AO; chiseled check skipped when none exist.
10. **Allocations**: mob spawn created ~15 materials each (shader
    compile hitches) — cached by color. HUD pooled (no per-call
    TextureRect churn). Item icons pre-rendered/cached (isometric
    block icons composed once per tile+tint). Edit index updated
    incrementally in `set_block` instead of full rebuild per edit.
11. **Save/load**: palette chunk store with dual-write + read-back
    verify + `.bak-v1`; fluid levels now persist (were lost);
    self-test no longer pollutes the real save (hermetic dirs).
12. **Network**: protocol v2 entity deltas live; no per-frame
    full-state sends found in the audit. Relay sync is edit-log
    based, off the frame path.

## Remaining known costs / next tier

- Threaded meshing is capability-gated on the Rust bridge; mirror
  path remains slower until native libs ship (fix #1).
- Greedy meshing deferred unless numbers demand it.
- VM numbers are noisy under parallel build load (threaded-mesh
  selftest budget can false-fail while zigbuild saturates CPU);
  rerun gates on an idle machine before publishing.
- Tyler's Mac: F3 shows worst-frame culprit; `user://hitch.log`
  has the per-hitch section breakdown if it still hitches.
