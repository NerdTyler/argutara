# Threaded meshing — safety proof + frame-budget bench (Lane C)

Replaces the old ruling in docs/QUEST.md ("NOT adopted — Rust
meshing 14-17x + 3 ms/frame budget already holds frame; worker
threads would need immutable chunk snapshots + stale-result
dropping"). Both named prerequisites are now implemented and
selftest-proven, so threaded meshing is **on by default**;
`--no-threaded-mesh` forces the old main-thread path.

## Design

`pump_mesh_queue()` runs once per frame on the main thread inside
the same 3 ms budget the old budgeted mesher used:

1. **Harvest** completed WorkerThreadPool jobs: upload at most 4
   ArrayMeshes (ArrayMesh creation + node assignment stay on the
   main thread — Godot scene/rendering objects are not
   thread-safe), drop stale results (below).
2. **Dispatch** at most 4 new jobs, at most
   `clampi(cores-1, 2, 8)` in flight, nearest-first (the existing
   stream sort). Snapshot cost is on the main thread and counted
   in the budget.
3. **Fallback** chunks that cannot thread (below) sync-build on
   the main thread, old cap of 2/frame, same deadline.

First unit of work always runs even past the deadline (progress
guarantee); every later unit checks the clock first.

## Why it is race-free

- **Immutable snapshot.** A job owns deep copies taken on the main
  thread: chunk bytes + light (32 KB), the 8 neighbor chunks'
  bytes + light concatenated (256 KB), atlas rects (16 KB).
  Snapshot is memcpy-only; border-shell assembly moved into Rust
  (`mesh_chunk_neighbors`) after bench showed GDScript shell
  packing cost 2-8 ms/chunk on the frame. Workers never touch
  `chunks`, `chiseled`, nodes, or any live game state. Selftest
  proves it: editing the live chunk after snapshotting changes
  neither the snapshot bytes (hash-checked) nor the mesh built
  from them (vertex-exact vs pre-edit mesh).
- **Exclusive bridge per job.** Workers call `mesh_chunk` on a
  pooled `ArgutusCore` instance checked out to that one job
  (created on the main thread, returned on harvest). The shared
  `core_bridge` is **never** used off-thread: it owns the
  scheduler `RefCell`, which is `!Sync` in Rust — concurrent calls
  on it would be a data race even though `mesh_chunk` itself is a
  pure function of its packed-array inputs.
- **Bridge must be built thread-capable (proven the hard way).**
  The first selftest run panicked in gdext's single-threaded
  binding ("attempted to access binding from different thread
  than main thread; this is UB - use the experimental-threads
  feature") and the worker task never completed. Fix:
  `experimental-threads` feature on the godot crate in
  argutus-gdext, plus a `mesh_thread_safe()` capability method.
  The client threads only when the bridge reports it; older
  bridge binaries (Windows/macOS until rebuilt, any stale .so)
  fall back to main-thread meshing instead of crashing.
  Android/Quest have no bridge binary at all yet (no arm64
  gdextension build; needs NDK cross-compile) — they keep the
  budgeted GDScript mesher until that ships, then threaded
  meshing activates with no client change.
- **One shared mutable, single writer.** The job Dictionary:
  worker writes `job["result"]` once; main reads it only after
  `WorkerThreadPool.is_task_completed()` (task completion is the
  happens-before edge). No locks, no atomics, no polling of
  half-written state.
- **Stale results dropped, never applied.** Every edit bumps the
  chunk's generation (`mark_light_dirty`, the single entry point
  `set_block` already calls for the chunk + border neighbors);
  chunk unload bumps it too; every world reset site
  (`chunks.clear()`, 6 of them) bumps a global `mesh_epoch`.
  Harvest re-checks epoch + generation + chunk-exists +
  not-chiseled before uploading; a stale job is dropped and the
  chunk requeued (same-epoch only — a reset world queues its own
  chunks). Generation counters are never erased, so an unloaded
  then regenerated chunk cannot alias an old job's generation.
  Selftest race: dispatch → edit before harvest → result dropped,
  applied-count unchanged, chunk requeued, final mesh
  vertex-count equals the synchronous build of the edited chunk.
- **Dedupe.** Queueing a chunk already meshing its current
  generation is a no-op; queueing a newer generation waits behind
  the in-flight job instead of dispatching a second job for the
  same chunk (one job per chunk, ever).
- **Exit.** `NOTIFICATION_EXIT_TREE` waits for all in-flight jobs
  so worker Callables never outlive the node.
- **Parity.** Threaded results are byte-identical to the
  synchronous Rust mesher (selftest compares all 5 packed arrays
  exactly on multiple chunks) — same code path, different thread.

## Fallback (pre-existing budgeted main-thread path)

Used when any of: `--no-threaded-mesh`; no Rust bridge (the
GDScript mesher reads live state — `chunks`, `chiseled`,
`block_face_uvs` — and is not thread-safe, so it never leaves the
main thread); chiseled chunk (mirror-only meshing); web export
(single-thread build); dedicated server (no rendering need);
WorkerThreadPool refusing a task; bridge rejecting a snapshot.
Selftest exercises flag-off, no-bridge, and chiseled routes and
asserts the chunk still meshes synchronously.

Known main-thread costs that remain (not hidden by this change):
snapshot memcpy + border packing, light computation when a chunk
is light-dirty at snapshot time (`ensure_chunk_light` — measured
separately as cold_snapshot in the bench), ArrayMesh upload, and
chunk generation/streaming (already budgeted 4/frame). Initial
world load still sync-drains the mesh queue behind the loading
screen, by design.

## Bench (selftest, `ENGINE BENCH threaded-mesh` line)

Full 9x9 render radius = 81 chunks remeshed through the pump
with simulated frame pacing; light pre-warmed (steady state).
The selftest asserts max main-thread slice < 16.7 ms (one 60 fps
frame) and that all 81 results apply with none stale. Numbers
from the Lane C run are recorded in the commit message / report;
reproduce with `-- --selftest` and read the ENGINE BENCH lines.
Measured on this VM (4 cores reported, 1.5 CPU shared quota,
other lanes running — absolute numbers are pessimistic vs
Tyler's PC or a Quest), two consecutive SELFTEST PASS runs:

    chunks=81 frames=62-66 max_main_ms=5.5-5.9 avg_main_ms=3.0-3.3
    wall_ms=251-292 snapshot_avg_ms=0.19-0.39 cold_snapshot_ms=2.6
    sync_total_ms=237-251 sync_per_chunk_ms=2.9-3.1 inflight_cap=3

Snapshot went 7.85 ms -> 2.04 ms (direct neighbor indexing in
mesh_borders, which also cut synchronous Rust meshing
9.5 -> 2.9 ms/chunk, GDScript 156 ms, ~54x) -> 0.19 ms
(memcpy-only snapshot, shell assembly in Rust). The pump's
average main-thread slice sits at the 3 ms budget; max is one
unavoidable first unit (upload) plus contention. The old path
needed at least ceil(81/2) = 41 frames at its 2-chunks/frame cap
with mesh computation itself inside the frame and a 237-251 ms
unbudgeted hitch if drained at once; threaded drain is
dispatch/upload-cap bound, not mesh-CPU bound, and no frame
pays mesh computation at all.
