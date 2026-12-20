# Argutara stability systems (v0.23.17, Lane A)

Module: `godot/scripts/stability_systems.gd`
(`class_name StabilitySystems`, `extends RefCounted`).
Status: **module + selftest only — not yet wired into `main.gd`.**
Nothing here touches the filesystem, the clock, or the network.
Callers pass text / timestamps / samples in and execute the
returned plans themselves. Every function is deterministic, and
the rotation functions return keep/delete **plans** — this module
can never delete a player's save on its own. Deletion stays a
caller decision with a per-file list shown first (house rule).

Verified headless (Godot 4.8):

```
godot --headless --xr-mode off --path godot --script /tmp/stability_selftest.gd
# loads res://scripts/stability_systems.gd, prints STABILITY_SELFTEST_PASS
```

`StabilitySystems.selftest() -> Array` returns failure strings;
empty means pass. It covers the corruption zoo, sidecar tamper
cases, recovery choices, rotation retention, crash-log redaction,
perf percentiles/culprits/budgets, and soak validation/metrics.

## 1. Save validation + corruption recovery

`validate_save_text(text, opts={}) -> Dictionary`

Mirrors the real `save.txt` format from `main.gd`
(`_write_save_header` / `load_world`): header
`# argutus-voxel save v1 seed=<int>`, `# key ...` directives
(player, vitals, item, hotbar, offhand, chest, looted, sorcery,
research, corruption, machine, stability, grave, gamerule,
toolwear, chisel, modalloc, modblock, fluid), then edit lines
`<x> <y> <z> <block>`. Constants mirror main: `HEIGHT=64`,
`MAX_BLOCK=254`.

Returns:

| key | meaning |
|---|---|
| `ok` | no fatal/error issues (warnings allowed) |
| `verdict` | `ok` \| `recoverable` \| `corrupt` \| `empty` |
| `issues` | `[{line, code, severity, detail}]`, detail capped at 200 |
| `issue_counts` | code → exact count (uncapped) |
| `counts` | lines / blank / header / edits / unknown directives / dupes |
| `has_seed`, `seed`, `save_version` | from the header (`-1` if absent) |
| `repaired_text` | salvageable save (see policy below) |
| `dropped_lines`, `clamped_lines` | repair damage report |

Opts: `max_bytes` (256 MiB), `max_lines` (5M), `max_line_len`
(64 KiB), `height`, `max_block`.

Caught corruption classes, by issue code:

- **Truncated / torn write** — malformed final line with no
  trailing newline → `truncated_tail`; valid tail without newline
  → `missing_final_newline` warning.
- **Garbage** — non-directive non-edit lines, wrong field counts,
  bad base64 chisel bits, bad grave JSON → `garbage_line`;
  NUL byte or U+FFFD (what binary looks like after UTF-8 decode)
  anywhere → fatal `binary_garbage`; control chars per line.
- **NaN / Inf** — strict float parser rejects `nan`, `±inf`,
  `Infinity`, hex, underscores, and `1e999` (`not_finite`).
  GDScript's `float("nan")` parses happily; that is exactly how
  NaN player positions are born, so the loader must not use it
  on untrusted text.
- **Huge counts** — item/chest/grave counts over 1,000,000 →
  `huge_count`, clamped in repair; non-positive counts dropped.
- **Out of range** — edit `y` outside `0..HEIGHT-1`, `|x|/|z|`
  over 30,000,000, block id negative or over 65,535, item ids
  over 1,000,000, research/toolwear/gamerule bounds, player
  position bounds → `out_of_range`, line dropped.
- **Clampable** — vitals (hp/food 0..20, time 0..1), stability
  0..100, corruption 0..100, fluid level ≤15, pitch ±π/2, hotbar
  padded/truncated to 9 → `clamped`, kept with fixed value.
- **Duplicates** — repeated edit position: last wins (same as
  main's `edits` Dictionary), deduped in repair, counted.
  Repeated singleton directives (`# player` twice): warning,
  loader's last-wins applies.
- **Forward compatibility** — unknown `# directive` lines are
  kept verbatim with a warning; block ids above `MAX_BLOCK`
  (≤65,535) are kept as unknown-block placeholders, matching
  main's removed-mod behavior. A header version newer than
  supported is fatal `unsupported_version` — never guess at a
  future format.
- **Size guards** — `too_large` / `too_many_lines` are fatal and
  checked before parsing, so a hostile or torn file can't OOM
  the loader.

Repair policy: valid lines verbatim, clampable fields clamped,
ambiguous lines (garbage coords, NaN position, bad JSON) dropped,
never invented. `repaired_text` always ends with a newline.

`recovery_plan(primary, candidates=[], opts={}) -> Dictionary`

`primary` and each candidate are validation dicts; candidates
also carry `name`, `mtime`, `checksum_ok` (omit = unknown).
`opts.primary_checksum_ok` likewise. Returns
`{action, source, requires_user_confirm, steps, alternatives}`
with action one of:

1. `use_primary` — verdict ok and checksum not failed.
2. `use_repaired` (no confirm) — recoverable with **zero**
   dropped lines (clamps/warnings only; repair loses nothing).
3. `restore_backup` (confirm) — primary would drop lines and a
   clean, checksum-ok backup exists. Newest clean backup beats
   a lossy repair.
4. `use_repaired` (confirm) — recoverable, no clean backup.
5. `restore_backup` (confirm) — primary corrupt, a recoverable
   backup exists (its repaired text is restored).
6. `start_fresh` (confirm) — nothing salvageable.

Every damaged-save path starts with the same step: copy the
damaged `save.txt` to `save.txt.corrupt-<timestamp>` —
**quarantine, never delete**. `alternatives` lists ranked
backups (`salvage_score`: edits dominate, checksum-verified
breaks ties up, checksum-failed demotes) so the UI can offer
the runner-up instead of deciding silently.

### Known loader discrepancy found while mirroring

`main.gd`'s grave loader splits with maxsplit 6
(`line.split(" ", false, 6)`), so when the grave owner field is
non-empty, `gp[6]` is `"<owner> {json}"` and `JSON.parse_string`
fails — grave items silently don't load. The writer emits
`# grave x y z xp owner {json}` (8 fields). The validator
accepts the writer's format (and the empty-owner collapse).
Fixing the loader split to maxsplit 7 is a one-line main.gd
change for the wiring lane.

## 2. Checksum sidecar

`save.txt.sha256`, written **after** `save.txt` is renamed into
place. Format (LF, trailing newline):

```
# argutara-checksum v1
algo=sha256
file=save.txt
bytes=12345
lines=678
sha256=<64 lowercase hex>
written_unix=1766000000
```

- `make_sidecar(save_text, file_name="save.txt", written_unix=0)`
- `parse_sidecar(text)` → fields + `issues` + `ok`
- `verify_sidecar(save_text, sidecar_text, expected_file)` →
  `{ok, code, detail, expected/actual sha256+bytes}` with code
  `ok | missing | malformed | name_mismatch | size_mismatch |
  hash_mismatch`.

A mismatch means **suspect**, not proven corrupt: a crash
between the save rename and the sidecar rename produces exactly
this. `recovery_plan` treats `checksum_ok=false` as a demotion,
not a death sentence. A missing sidecar is normal for saves
written before this lands.

## 3. Backup rotation (plan only)

Names: `<base>.bak-YYYYMMDD-HHMMSS` (UTC), `-2`, `-3`… for
same-second collisions. `backup_name(base, stamp_unix, seq)`,
`parse_backup_name(name)` (recognizes legacy `save.txt.bak-v1`).

`should_backup(last_backup_unix, now_unix, dirty, min_interval_s=3600)`
→ `{backup, reason}`. Clean world → no; clock moved backwards →
skip the cycle rather than stampede.

`rotation_plan(existing, now_unix, opts={}) -> {keep, delete, reasons}`
where `existing` is `[{name, mtime, size, checksum_ok?, pinned?}]`
(mtime falls back to the name stamp). Default GFS-lite policy:
keep newest 5, plus newest of each of the last 7 days, plus
newest of each of the last 4 weeks. Always kept: the newest
backup, the newest checksum-verified backup, pinned entries,
legacy `.bak-v1`, unrecognized files, and future-dated entries
(clock skew). Opts: `keep_newest`, `keep_daily`, `keep_weekly`,
`max_total_bytes` (0 = off; evicts oldest unprotected beyond
the caps, never the protected set). Every entry gets a reason
string for the approval UI.

## 4. Crash log

`format_crash_log(entry) -> String`. Entry fields (all optional
except `error`): `time_iso`, `version`, `os`, `gpu`, `world`,
`seed`, `pos`, `error`, `stack` (Array or String),
`last_actions` (oldest first; most recent 20 kept, numbered
`-20..-1` so `-1` is the last thing the player did), `context`
(Dictionary, keys sorted). Output: `# argutara-crash v1` header,
`key=value` block, `[context]`, `[last_actions]`, `[stack]`;
capped at 200 lines × 512 chars, control chars sanitized.

Redaction is built in, because crash logs get pasted into bug
reports: any `nsec1…` bech32 string anywhere becomes
`nsec1<redacted>`, and context keys naming nsec/secret/token/
password print `<redacted>`.

`parse_crash_log_header(text)` reads the key=value block back.
`crash_log_name(stamp_unix, seq)` → `crash-YYYYMMDD-HHMMSS.log`;
`parse_crash_log_name(name)`;
`crash_rotation_plan(existing, now_unix, opts={})` — keep newest
10, drop older than 30 days, cap 5 MiB total; newest,
unrecognized, and future-dated logs never deleted. Plan only.

## 5. Perf budget tracker

Instance state (ring of last 600 frames). Two feeding styles:

```gdscript
var perf := StabilitySystems.new()
# timed sections, mirroring prof_mark/prof_end_frame:
perf.begin_frame(Time.get_ticks_usec())
# ... work ...; perf.mark("mesh", Time.get_ticks_usec())
perf.end_frame(Time.get_ticks_usec())
# or direct:
perf.record_frame(frame_ms, {"mesh": 1.1, "mobs": 2.0})
```

Timestamps are caller-supplied, so the tracker is deterministic.
Unattributed time becomes `render/other`, same as today's F3
culprit line. NaN/negative samples are rejected and counted
(`invalid_samples`), never averaged in.

`stats()` → `{frames, avg_ms, p50_ms, p95_ms, p99_ms, worst_ms,
over_budget, hitches, sections, culprit_counts, worst_frame,
budget_violations, verdict}`. Percentiles are nearest-rank
(`percentile(sorted, q)` is also public). Per section:
avg/p95/p99/max/total/share %/budget/over-budget frame count
(absent-from-frame counts as 0). Default budgets from
`docs/PERF_AUDIT.md` pump caps: frame 16.7 ms, hitch 25 ms,
mesh 2.0, stream 4.0, save 1.5, mobs 3.0, lod_map 1.0,
network 1.0, lua 2.0, ecs_live 2.0, render/other 8.0.
`set_frame_budget` / `set_hitch_threshold` / `set_budget` /
`set_ring_cap` / `reset` adjust. Verdict `fail` when frame p95
beats the frame budget, p99 beats the hitch threshold, or any
section p95 beats its budget — each named in
`budget_violations`.

`hitch_culprit(sections, frame_ms)` → `{section, ms, share_pct}`:
largest section wins (alphabetical tie-break); if named
sections cover under half the frame, the honest culprit is
`render/other` (GPU/vsync/uninstrumented), not the biggest crumb.
`format_perf_report(stats)` renders the F3/log text block.

## 6. Multiplayer soak

Scenario: `{name, seed, duration_s, clients, tick_rate, actions}`
with actions `{at_s, client, kind, times?, every_s?, x?, y?, z?,
block?}`; kinds `join leave reconnect move edit chat inventory
combat save idle`.

- `validate_soak_scenario(scenario)` → `{ok, issues,
  expanded_actions, tick_budget_ms, ...}`. Checks duration
  60..86400 s, clients 1..64, tick_rate 1..60, action window,
  client indices, edit target/block ranges, join-state tracking
  (action before join and double join are errors; leave without
  join is a warning), and flood caps (≤100k expanded actions,
  ≤1000 actions/s across all clients). Warns when a soak never
  saves or (multi-client) never reconnects — those are the two
  paths a soak exists to cover.
- `expand_soak_scenario(scenario)` → `{timeline, truncated}`:
  `times`/`every_s` repeats flattened, sorted by
  `(at_s, client, kind)`, capped. A harness can execute the
  timeline blindly.
- `soak_metrics(samples, thresholds={})` — samples are
  `{t_s, clients, tick_ms, bytes_in, bytes_out, edits_applied,
  edits_rejected, disconnects, errors}` (counters are per-sample
  deltas). Returns duration, peak clients, tick avg/p95/p99/
  worst, byte/edit totals, edit accept rate, disconnects,
  errors, `failures`, `verdict` (`pass|fail|no_data`). Default
  thresholds: tick p95 ≤ 50 ms, p99 ≤ 100 ms, 0 disconnects,
  0 errors, edit accept rate ≥ 0.99.
- `format_soak_report(metrics)` renders the summary block.

## Wiring guide for main.gd (not done in this lane)

1. **Preload + selftest**: `const Stability := preload("res://scripts/stability_systems.gd")`;
   in `run_selftest()`, append `Stability.selftest()` failures
   like the other lanes.
2. **Load**: in `load_world()`, read `save.txt` as text first,
   `validate_save_text` it, `verify_sidecar` against
   `save.txt.sha256` if present, and only then run the existing
   line parser over `repaired_text` (or the restored backup per
   `recovery_plan`). On `requires_user_confirm`, show the plan
   steps; quarantine before any overwrite. Also fix the grave
   split (maxsplit 7) noted above.
3. **Save**: after the existing tmp→`save.txt` rename in
   `save_world()` / `pump_save_job()`, write
   `make_sidecar(text, "save.txt", int(Time.get_unix_time_from_system()))`
   via tmp+rename to `save.txt.sha256`. Before overwriting a
   save older than the backup interval, consult
   `should_backup`; copy to `backup_name(...)` (+ its sidecar)
   and apply `rotation_plan` to the world dir listing — showing
   the delete list, per house rule, before removing anything.
4. **Perf**: feed the existing `prof_frame` sections into a
   tracker in `prof_end_frame` (`record_frame(delta*1000,
   sections_ms)`), and add `format_perf_report` output to F3 /
   the framesim summary. Budgets already match the pump caps.
5. **Crash**: on fatal error paths (and a "copy diagnostics"
   button), `format_crash_log` with version/world/seed/pos/
   last actions; write under `user://crashes/` with
   `crash_log_name`, rotate with `crash_rotation_plan`.
6. **Soak**: a `--soak=<scenario.json>` CLI mode can
   `validate_soak_scenario` → `expand_soak_scenario` → drive
   bot clients → sample per second → `soak_metrics` +
   `format_soak_report`, exiting nonzero on `fail`.
