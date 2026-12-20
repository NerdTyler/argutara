# Argutara stability pass (Lane A, v0.23.19 audit)

Scope: audit wiring of `godot/scripts/stability_systems.gd` into
`main.gd`; harden the module; add fuzz/salvage/redaction/perf/soak
selftest coverage. **No `main.gd`, version, or publish changes in
this lane** — exact wiring lines for Gord are in §4. Module docs:
`docs/STABILITY.md` (formats/policies; its "not yet wired" status
line is stale — see §1).

## 1. What is actually wired today (main.gd, v0.23.19)

| System | Wired? | Evidence |
|---|---|---|
| Preload + selftest | yes | `main.gd:33`, `main.gd:16071` (`Stability.selftest()` in `sys_selftest`) |
| Save validation on load | warn-only | `main.gd:11812` validates, pushes warning + crash log, then parses the **raw** file anyway |
| Sidecar verify on load | warn-only | `main.gd:11818`; mismatch = warning naming `.bak1`, load proceeds |
| Sidecar write on save | sync path only | `main.gd:11617` → `write_save_sidecar()` (`:11620`) after tmp→rename |
| Sidecar write on incremental autosave | **no** | `pump_save_job` renames at `main.gd:11675` with no sidecar/backup refresh |
| Backup | single slot | `main.gd:11635`: hourly copy of the **just-written** save to `save.txt.bak1` |
| Backup rotation / `should_backup` / `backup_name` | no | module-only; never called from main |
| Recovery plan / quarantine / repaired-text load | no | module-only; `recovery_plan` never called |
| Crash log | manual + validation | `main.gd:11640` `write_crash_log`, called from `/diagnostics` (`:8299`) and save validation |
| Crash rotation | no | module-only; seq hardcoded `1` (`:11643`) |
| Perf tracker | yes | fed in `prof_end_frame` (`:591`), reported by `/diagnostics` (`:8298`) |
| Multiplayer soak | no | module-only; no `--soak` CLI, no harness calls |

## 2. Gaps found (ranked)

1. **Incremental autosave leaves a stale sidecar.** Worlds over
   3000 edits autosave via `pump_save_job`; its rename
   (`main.gd:11675`) never refreshes `save.txt.sha256` or `.bak1`.
   Every later load reports a checksum mismatch (false alarm that
   trains players to ignore the real one), and the backup silently
   ages. One-line fix in §4.
2. **Validation is advisory.** A `corrupt`/`fatal` verdict or a
   checksum mismatch still loads the raw text through the line
   parser; `repaired_text`, `recovery_plan`, quarantine, and
   backup restore are never used. Salvage exists, unused.
3. **`.bak1` is a copy of the new save, not the previous one.**
   `write_save_sidecar` copies *after* the rename, hourly. If the
   new save is torn/corrupt, the only backup gets overwritten with
   the corrupt copy within the hour; there is no timestamped
   history (`backup_name`/`rotation_plan` unused) and no sidecar
   for the backup, so its integrity is unverifiable.
4. **Crash log dropped its reason.** Main passes
   `{reason, unix, mode, dimension}`; the formatter read
   `{error, time_iso, context}` — every live crash log said
   `error=unknown error`. Fixed module-side with aliases (§3), so
   existing wiring now records reason/time/mode/dimension.
5. **`last_actions` is always empty.** Declared `main.gd:426`,
   passed to the crash log, never appended anywhere.
6. **Perf section budgets keyed to names main never emits.**
   Defaults were `mesh/stream/save`; main marks
   `mesh_pump/stream_gen/save_job/autosave/...`, so section budget
   violations could never fire live. Fixed module-side (§3).
   Note: frame time is `delta*1000` (includes vsync idle), so the
   16.7 ms frame-p95 budget is borderline at a locked 60 fps —
   treat `verdict=fail` on frame p95 alone as "check sections".
7. **Validator drift vs the writer.** `# armor` (gear) and
   `# claims` (v0.23.19) were unknown directives: warning on every
   load, kept verbatim, never validated; a torn claims JSON would
   pass validation and fail silently in the loader. Also the
   64 KiB line cap would drop a legitimately large `# claims` /
   `# grave` JSON line from repaired text. Fixed module-side (§3).
8. **Grave loader split bug still live** (`main.gd:11875`,
   maxsplit 6): non-empty grave owner ⇒ JSON tail unparseable ⇒
   grave items silently don't load. Validator accepts the writer
   format; loader fix is one line (§4).
9. **Crash-log seq hardcoded 1**: two logs in the same second
   overwrite. No rotation call, so `user://crashes/` grows
   unbounded.
10. **Soak is validation-only**: no CLI/harness, and the validator
    itself missed edit-before-join and NaN `at_s` (fixed, §3).

## 3. Module changes in this lane (`stability_systems.gd` only)

- Validator: `# armor <slot> <item> <durability>` and
  `# claims {json}` (singleton, JSON-object shape, version +
  ≤10000-entry caps; torn JSON = error, line dropped in salvage).
  `# claims`/`# grave` lines get a 4 MiB line cap instead of
  64 KiB. Clean-save selftest fixture now includes both lines, so
  future writer drift fails the gate instead of warning forever.
- `verify_sidecar`: line-count field now checked
  (`size_mismatch`), not just bytes+hash.
- `redact_secrets`: case-insensitive `nsec1…`, `Bearer <value>`,
  and `key=value`/`key: value` for secret-naming keys
  (token/password/secret/api_key/apikey/authorization/credential/
  private_key/passwd) anywhere in free text. Context-key
  redaction uses the same key set (`api_key` etc. now covered;
  `author` is not).
- `format_crash_log`: accepts main's entry shape — `reason`→
  `error`, `unix`→ISO `time_iso`, `mode`/`dimension`→context.
- Perf default budgets: added live section names
  (`mesh_pump` 2.0, `stream_gen` 4.0, `save_job`/`autosave` 1.5);
  legacy aliases kept.
- Soak validator: edit-before-join is an error; NaN/Inf `at_s`
  is out-of-window (previously slipped every comparison).
- Selftest additions (all deterministic, hermetic):
  - Save-corruption fuzz: truncation every 7th byte of the clean
    fixture + 300 seeded single-char flips + 60 seeded line
    drop/dupe/shuffle cases. Invariants: known verdict, and any
    non-empty `repaired_text` re-validates `ok` (salvage output
    never needs a second salvage pass).
  - Salvage: torn `# claims` drops one line, edits survive;
    corrupt primary + recoverable backup ⇒ `restore_backup`;
    checksum-failed clean backup does **not** beat a lossy repair.
  - Bad sidecars: hex flip, truncated, future version, negative
    bytes, line-count lie, CRLF still verifies.
  - Crash redaction: token=/password:/api_key/Bearer/
    authorization=/uppercase NSEC1, plus the main.gd alias shape.
  - Perf: sustained 30 ms frames with live section names violate
    frame + section budgets and the report names them; calm
    frames pass.
  - Soak: edit-before-join + double-join + NaN time rejected with
    named codes; action flood rejected.

## 4. Exact main.gd wiring still needed (Gord)

In priority order. Line numbers are v0.23.19 `main.gd`.

1. **Sidecar+backup after incremental save** — in `pump_save_job`,
   after the rename at `:11675`, add:
   ```gdscript
   write_save_sidecar()
   ```
   (It already no-ops under selftest.) This closes gap 1.
2. **Grave split** — `:11875`: `line.split(" ", false, 6)` →
   `line.split(" ", false, 7)`, and read owner/JSON from the
   writer's fields (`gp[6]` owner, `gp[7]` JSON; empty-owner
   collapse shifts by one — mirror `_validate_grave`).
3. **Load through recovery** — replace the warn-only block at
   `:11810-11820` with: validate + verify as now; collect backup
   candidates (`.bak1` + any `save.txt.bak-*`, each validated,
   with `name`/`mtime`/`checksum_ok`); `var plan :=
   Stability.recovery_plan(validation, candidates,
   {"primary_checksum_ok": verified_ok})`; on `use_primary` parse
   raw; on `use_repaired` parse `validation["repaired_text"]`
   (feed the existing line parser from a string split instead of
   the file); on `restore_backup`/`start_fresh` show
   `plan["steps"]` for confirm, quarantine-copy the damaged save
   to `save.txt.corrupt-<stamp>` first, never delete. Until the
   confirm UI exists, minimum viable: parse `repaired_text`
   whenever verdict is `recoverable`, and refuse raw parse on
   `corrupt` (fresh world + crash log) instead of loading garbage.
4. **Real backups** — in `write_save_sidecar` (`:11620`), replace
   the single `.bak1` copy with: before overwriting an existing
   save (i.e. in `save_world`/`pump_save_job` pre-rename, or keep
   post-rename but copy the *previous* file aside first), consult
   `Stability.should_backup(last_backup_unix, now, true)`; copy to
   `Stability.backup_name("save.txt", now, seq)` plus its
   `.sha256` sidecar; then `Stability.rotation_plan(listing, now)`
   and show the delete list before removing anything (house rule:
   no silent deletions). Keep `.bak1` writing during transition
   if the load warning still names it.
5. **`last_actions`** — append in the chat-command handler and
   major action paths, capped: `last_actions.append(...);
   if last_actions.size() > 20: last_actions.pop_front()`.
   Also pass `os`/`gpu`/`world` in `write_crash_log` (`:11646`):
   `OS.get_name()`, `RenderingServer.get_video_adapter_name()`,
   current world id.
6. **Crash seq + rotation** — in `write_crash_log`, pick the
   first free seq for the stamp instead of hardcoded `1`
   (`:11643`); after writing, list `user://crashes/`, run
   `Stability.crash_rotation_plan(...)`, show/apply per house
   deletion rule.
7. **Soak CLI** — `--soak=<scenario.json>`: parse JSON,
   `validate_soak_scenario` (exit nonzero on `!ok`),
   `expand_soak_scenario`, drive bot clients against a local
   server, sample per second, print `format_soak_report(
   soak_metrics(samples))`, exit nonzero on `fail`. Harness
   itself is a separate lane; validation/metrics are ready.

## 5. Gates

- Module selftest (headless, hermetic):
  `godot --headless --xr-mode off --path godot --script
  /tmp/stability_selftest.gd` → `STABILITY_GATE_DONE failures=0`.
  The fuzz block initially caught 2/422 invariant violations
  (pitch clamp `%.4f` of PI/2 = 1.5708 re-triggered itself);
  fixed by clamping to ±1.5707.
- Full gate: `XDG_DATA_HOME=$PWD/build/.selftest-data godot
  --headless --path godot -- --selftest` →
  `SELFTEST PASS (81 chunks, 2135 edits)`, exit 0. (An earlier
  run failed on a parse error in this lane's redaction code —
  Variant-inferred variable under warnings-as-errors — fixed;
  no other lane's failures remained.)

## 6. Honest cuts

- Recovery/quarantine/backup-rotation/crash-rotation/soak remain
  **module-level** until §4 lands; this lane did not touch
  `main.gd`, so live behavior changes are only: crash logs now
  record their reason, `/diagnostics` perf verdicts can fire on
  real sections, and load validation no longer warns on
  `# armor`/`# claims`.
- Fuzz is mutation-of-fixture, not grammar-aware; it proves
  invariants (no crash, salvage idempotence), not that every
  corruption class is classified ideally.
- Redaction is pattern-based: a secret with no recognizable key
  or prefix (bare hex token in prose) still passes. Home paths /
  IPs are not redacted (player's call what a bug report shows).
- Perf budgets for the new section names reuse the old pump caps;
  they are starting points for Tyler's playtest, not measured
  truths. Frame-p95-vs-delta caveat in gap 6 stands.
