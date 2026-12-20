# Argutara handoff-readiness audit

Audit date: 2026-12-20. Scope: handoff readiness only — README /
CONTRIBUTING / AGENTS accuracy, module-map completeness, doc staleness
(PARITY / QOL / QUEUE / DO_IT_ALL), build/publish reproducibility,
TODO/FIXME honesty, license completeness, and test coverage.
Read-only audit; this file is the only change. No secrets or private
network addresses are reproduced here.

## Verdict

**Not handoff-ready for a new maintainer/publisher; close for a
contributor.** A Gemini-style contributor can work today: CONTRIBUTING
and AGENTS describe roles, lanes, and gates accurately, and the
selftest gate is real. But a successor *publisher* cannot reproduce a
release from the repo alone, and a successor *maintainer* cannot tell
from the docs what is live vs module-level vs stale. The code is far
ahead of its map: 99 GDScript modules / ~100,639 lines (main.gd alone
17,644) against a README frozen at v0.18.0 while the game is at
v0.23.41.

## Snapshot (evidence, 2026-12-20)

| Fact | Evidence |
|---|---|
| Version in code | `VERSION := "0.23.41"` in `godot/scripts/updater.gd:41`; HEAD `9a65658` "v0.23.41 … (Gemini round9)" |
| Version published | `web/version.json` still **0.23.40**; no v0.23.41 "publish artifacts" commit yet |
| Working tree | Dirty: `godot/export_presets.cfg` (macOS version bumped to 0.23.41, uncommitted), tracked `agent/__pycache__/*.pyc` modified, 1 untracked `.pyc`, 2 untracked `.gd.uid` files |
| Modules | 99 `godot/scripts/*.gd`; 102 `docs/*.md`; main.gd preloads 97 modules |
| Selftest | 89 modules define `selftest()` and all 89 are called from main.gd; 10 have none (below) |
| Rust | 3 crates (core/server/gdext), `Cargo.lock` committed, ~100 `#[test]` across 16 `.rs` files |
| QA scripts | `agent/qa_playthrough.py`, `qa_scenarios.py`, `qa_federation_economy.py`, `qa_fed_roundtrip.py`, plus `economy_balance_audit.py`, `soak_harness.py`, `argutara_agent.py` |
| CI | None (no `.github/`, no CI config tracked) |
| Remotes in this clone | One private Forgejo remote only; no public mirror configured here |

## Ranked gaps

### P0 — blocks handoff

1. **Publish is not reproducible from a fresh clone.**
   `scripts/publish.sh` exports and rsyncs, but it does not build the
   Rust bridge it ships: `godot/bin/libargutus_gdext.so` /
   `argutus_gdext.dll` / `libargutus_gdext.dylib` are gitignored
   (`.gitignore`: `godot/bin/*.so|*.dll|*.dylib`) and simply assumed
   present and current. The cross-build recipe (cargo-zigbuild, opus
   feature off for cross targets, sequential `-j2`) exists only as
   prose in `docs/PERF_AUDIT.md` finding #1 — no script, no pinned
   zig/cargo-zigbuild/rustc versions, no `rust-toolchain.toml`.
   A fresh publisher either fails late (publish aborts if the Windows
   DLL / mac dylib is missing from the export) or, worse, ships a
   stale bridge silently — the exact failure PERF_AUDIT #1 describes
   for macOS/Windows.
   *Fix:* `scripts/build_bridge.sh` (all three targets, pinned
   toolchain) called by publish.sh, or a hard freshness check
   (bridge mtime/hash vs `rust/` sources) that aborts before export.

2. **Publish target is undocumented local state, checked too late.**
   Publishing requires `ARGUTARA_PUBLISH_TARGET` /
   `ARGUTARA_PUBLISH_SSH_OPTS`, normally from gitignored
   `scripts/publish.local.env`. There is no `.example` file, and
   publish.sh only sources/checks it *after* selftest, all four
   exports, packaging, and manifest generation — a new publisher
   burns a full export cycle before learning the requirement.
   (Contents of the local env file were not reproduced in this audit.)
   *Fix:* commit `scripts/publish.local.env.example` (variable names
   and shape only), and fail fast at the top of publish.sh.

3. **No Godot toolchain pinning or acquisition path.**
   Godot 4.8 is named in README/CONTRIBUTING and
   `godot/project.godot` (`config/features` 4.8), and publish.sh
   defaults to a machine-local path
   (`$HOME/workspace/tools/godot-4.8/…`, overridable via `$GODOT`,
   undocumented). Nothing says where to get Godot 4.8, which exact
   build, how export templates are installed, or that templates must
   match. CONTRIBUTING's gate just says `godot --headless …`,
   assuming a correct `godot` on PATH. The gdext bridge additionally
   targets `api-4-3` / `compatibility_minimum = "4.3"`, which a new
   maintainer will read as a version mismatch without explanation.
   Android builds assume a hand-installed SDK at a machine-local path
   (publish.sh warns and skips the APK if absent — silently shipping
   a manifest without Android); Quest uses a separate manual script
   (`scripts/quest_manual_apk.py`) that publish.sh never calls and
   CONTRIBUTING never mentions.
   *Fix:* a `docs/BUILD.md`: exact Godot build + template install,
   Rust/zig/Android SDK versions and paths, env vars, and the
   api-4-3 rationale.

4. **"Wired" does not mean live, and there is no module map to say so.**
   20 module docs still carry the status line "module-level complete;
   NOT wired into `godot/scripts/main.gd`" (e.g. `docs/CIVIC_PANELS.md`,
   `NPC_DIALOGUE.md`, `VEHICLES.md`, `FEDERATION_SYNC.md`). In main.gd
   those modules are typically preloaded, instantiated, save/load
   round-tripped, and selftested — but their UI/action wiring points
   (the docs list them explicitly; for civic_panels: `build_ui()`,
   `add_child`, signal connect, snapshot binding) are not done.
   Commit subjects say "wired"/"save/load, selftests wired", which a
   successor will reasonably read as "players can use this". There is
   no `docs/MODULES.md` index classifying each of the 99 modules as
   live / state-only / selftest-only / orphaned.
   *Fix:* generate a module map (script, doc, selftest?, wiring
   level, save/load?) and update each module doc's status line when
   Gord integrates it; reserve "wired/live" for player-reachable.

### P1 — misleads a successor

5. **README is two eras stale.** Status block says v0.18.0
   (2026-12-18), slices 0–16; nothing covers v0.19–v0.23.41 (the
   entire Gemini round 1–9 module wave, claim protection, stability/
   core-loop/UX passes). Specific falsehoods today: title
   "Argutara (working name) (working title)"; Windows build at
   `build/windows/ArgutusVoxel.exe` (now `Argutara.exe`); landing
   page "NOT deployed" (live, manifest at 0.23.40); "Android/Quest
   APK pending Android SDK" (Android APK ships in the manifest);
   "voice opus stream pending" (opus is in the desktop bridge);
   "cargo 21+5" (now ~100 Rust tests); bosses listed as shipped
   while `docs/QUEUE.md` defers boss work to a combat update.
   README also never links CONTRIBUTING/AGENTS and has no
   build/run-from-source section.
   *Fix:* rewrite the status block per release (or generate it),
   add build/run + contributing links, drop slice-by-slice history
   below a "history" heading.

6. **PARITY.md, QOL.md, QUEUE.md, DO_IT_ALL.md are stale in the
   pessimistic direction** — they claim things don't exist that now
   do, which is safer than the reverse but still sends a successor
   to rebuild finished work:
   - `docs/PARITY.md` (2026-12-18): Web "no Web export preset, game
     not exported", Android "no preset, no APK", Quest/SteamVR "no
     VR code", multiple worlds / voice / server browser /
     achievements "design only". All contradicted by
     `godot/export_presets.cfg` (Windows/Linux/macOS/Web/Android/
     Meta Quest presets), the shipped manifest, and modules
     `server_browser.gd`, `achievements_wiring.gd`, `voice_audio.gd`.
   - `docs/QOL.md`: header "through v0.18.0" with two v0.22.3 items
     spliced in; minimap/waypoints, friends, server browser,
     achievements, photo mode, tutorial still unchecked despite
     `map_ui.gd`, `server_browser.gd`, `photo_spectator.gd`,
     `tutorial_quests.gd` existing. (Whether each is player-live is
     gap #4 — QOL should say which.)
   - `docs/QUEUE.md`: "polish_systems.gd landed standalone (not
     wired, not committed)" — it is committed and preloaded/
     selftested (still not UI-wired, so the queue items partly
     stand, but the premise is wrong). Queued gaps (armor/gear,
     NPC dialogue, company shops, enchanting) now have modules
     (`gear_systems.gd`, `npc_dialogue.gd`, `company_shops.gd`,
     `enchanting.gd`); the queue doesn't distinguish "module exists"
     from "gap closed".
   - `docs/DO_IT_ALL.md` (2026-12-19): a dated audit, fine as
     history, but QUEUE points to it as current detail; its ranked
     gaps (no armor, no dialogue, rivers uncarved) are partly
     superseded and its main.gd line numbers have drifted ~1,500
     lines.
   *Fix:* date-stamp and supersede, or refresh each in the release
   that closes an item — QOL.md's own rule ("check it here in the
   same commit") is not being followed.

7. **CONTRIBUTING/AGENTS describe the intended pipeline, not the
   actual one.** Roles are accurate (Tyler owner, Gord sole
   publisher/integrator, Gemini normal contributor, MIT-only,
   clean-room, lane discipline, honest cuts) and match practice.
   But: branch workflow `contrib/gemini/<topic>` + review-before-
   merge has zero merge commits in history and no `contrib/gemini/*`
   branches in this clone — Gemini rounds land as single squashed
   version commits on main authored by Gord/Tyler with a
   `Co-authored-by: Gemini Contributor` trailer (placeholder
   `example.invalid` address). Gates (screenshot, benchmark, agent
   QA per change) have no CI enforcement and no per-round evidence
   trail in-repo. A successor following CONTRIBUTING literally
   would work differently from how the project actually runs.
   *Fix:* document the real pipeline (brief → lane modules + doc →
   Gord integrates into main.gd, versions, publishes; co-author
   trailer convention) alongside the aspirational branch flow, or
   start using branches.

8. **License inventory is incomplete for shipped binaries.**
   `LICENSE` (MIT, Tyler Berberian) is clean. `THIRD_PARTY_LICENSES.md`
   is excellent for what it covers — all 62 shipped `.ogg` files
   (56 animal CC0 + 6 music CC0/PD) have per-file provenance — plus
   opus/libopus and synthesized sounds. It omits: Godot engine and
   export-template components (FreeType/ENet/mbed TLS attribution
   Godot's compliance doc requires), gdext (MPL-2.0), every Rust
   crate in `Cargo.lock` (~70 packages; dual MIT/Apache elections
   unrecorded), `subtle` (BSD-3, server), Android/Quest libraries,
   engine fonts (OFL). `docs/LICENSE_AUDIT.md` (2026-12-19) already
   establishes all of this, including that a literal MIT-only
   shipped binary is impossible on this stack and Tyler has a
   pending decision (literal vs named-exception list) — but neither
   CONTRIBUTING's "MIT only" rule nor THIRD_PARTY_LICENSES.md
   reflects that decision state, and `docs/CLEANROOM.md` still
   contradicts the MIT-only ruling per the audit. Also
   `rust/crates/argutus-gdext/Cargo.toml` lacks `license = "MIT"`.
   *Fix:* record Tyler's §9 decision, generate crate notices
   (cargo-about or equivalent) into THIRD_PARTY_LICENSES.md, add
   Godot/template notices, fix CLEANROOM, add the missing license
   field. Until then, do not hand this repo to anyone as
   "MIT-only, fully attributed".

9. **Version/state skew at handoff moment.** Code 0.23.41 vs
   published manifest 0.23.40 vs Android/Quest preset
   `version/name="0.23.3"` (publish.sh rewrites only
   `application/version`, so Android version name has been frozen
   since 0.23.3); export_presets.cfg dirty with the 0.23.41 bump;
   2 modules missing tracked `.uid` files; a tracked `.pyc` is
   modified and `.gitignore` covers only `scripts/__pycache__/`, not
   `agent/__pycache__/`. publish.sh also writes `"previous": {}` into
   every manifest, wiping the rollback entry `docs/UPDATES.md`
   promises (`previous.android`), and verifies the live macOS zip
   hash but not Windows/Linux/Android/web.
   *Fix:* finish or explicitly park the 0.23.41 publish; make
   publish.sh bump Android `version/name` too, preserve `previous`,
   verify all artifacts; gitignore `__pycache__/` globally and
   untrack the `.pyc`.

### P2 — friction

10. **Module-doc coverage is broad but unindexed.** 61 of 99 scripts
    have an exact-name doc (`docs/<SCRIPT>.md`); 38 do not:
    argutus_systems, behavior_tree, bukkit_shim, combat_sounds,
    content_systems, content_visuals, controller_nav, ecs_rtsim,
    extras, gear_systems, inventory_mouse, item_icons, item_pickup,
    legacy_format, localization_tables, lod_horizon, lua_mods, main,
    map_ui, minecraft_rules, nostr_identity, party_parkour,
    party_spleef, party_tower_defense, pathfinding, polish_systems,
    protocol_v2, region_worldgen, relay_mods, schematics,
    server_media, site_gen, skins, stability_systems, updater,
    voice_audio, world_content2, world_sync. Most are covered inside
    other docs (GEAR.md, STABILITY.md, UPDATES.md, …), but three are
    never mentioned by name in any doc/README/CONTRIBUTING/AGENTS:
    **controller_nav, item_pickup, legacy_format**. Conversely 41
    docs have no same-name script (audits, design, parity studies) —
    fine, but with 102 docs and no index, discovery is grep-only.
    `bukkit_shim.gd` is the one module main.gd never preloads
    (documented in SERVER_IMPORT/MODDING; orphaned or intentional —
    say which).
    *Fix:* the module map in gap #4 doubles as the index.

11. **Test coverage is strong at unit level, unenforced at release
    level.** Strengths: 89/99 modules selftest and every one is
    wired into the main gate; selftest is hermetic
    (`user://selftest/`, asserts it never touches a real save);
    ~100 Rust tests; QA scripts are stdlib-only Python. Gaps:
    10 modules have no `selftest()` — argutus_systems, bukkit_shim,
    extras, legacy_format, localization, main, nostr_identity,
    party_modes, texture_packs, world_sync (some are covered
    indirectly, e.g. texture_packs via `plant_selftest()`, but that
    mapping is nowhere written down). publish.sh runs only the Godot
    selftest — not `cargo test`, not any `agent/qa_*.py`.
    CONTRIBUTING's gate names only `qa_playthrough.py`;
    `qa_scenarios.py`, `qa_federation_economy.py`,
    `qa_fed_roundtrip.py`, `economy_balance_audit.py`, and
    `soak_harness.py` are not in the gate list (the last two aren't
    referenced from any doc). Most qa_* scripts are pure-Python
    reimplementations of game constants/logic — they test the mirror,
    not the game; only qa_playthrough/soak drive a live server.
    `docs/qa/REPORT.md` last run is v0.23.18.
    *Fix:* one `scripts/gate.sh` (selftest + cargo test + qa_*
    selftests) that publish.sh calls; document mirror-vs-live for
    each QA script.

12. **TODO/FIXME honesty: clean code, debt lives in docs.** Zero
    FIXME/XXX/HACK in code (XXX hits are pixel-art strings in
    item_icons.gd); TODO appears only in `tools/` output strings
    (mod-converter `-- TODO tune`, server-import wiring notes) and
    one doc. Stubs are honestly labeled where they exist
    (bukkit_shim register_stub "never fake success", voice_audio
    "honest opus stub", mod_converter_depth TIER_STUB notes). The
    real honesty debt is not marked TODO at all: it is the
    module-level-vs-live gap (#4) and stale status docs (#5, #6).
    A successor grepping TODO will conclude the codebase is finished;
    it is not, and the docs that say so are the stale ones.
    *Fix:* keep the stub honesty; add the wiring-level map so the
    debt is greppable in one place.

## What is already handoff-good

- Roles and hard rules (CONTRIBUTING/AGENTS): Tyler final word, Gord
  sole publisher, Gemini normal contributor, MIT-only + clean-room,
  lane discipline, no deletions without all-clear, honest cuts.
  These match observed practice.
- Selftest discipline: house pattern (`selftest()` → failure array)
  followed by 89 modules, all gated, hermetic.
- publish.sh's internal verification (export size floors, mac bundle
  fix-verify, bridge presence checks, live mac hash compare) — hard
  lessons from real truncated-export failures, well commented.
- Audio provenance in THIRD_PARTY_LICENSES.md; LICENSE_AUDIT.md is a
  thorough, honest license analysis awaiting a decision.
- Cargo.lock committed; QA/agent tooling stdlib-only; deterministic
  seeded design makes agent QA possible at all.

## Recommended handoff order

1. Finish/park 0.23.41 publish; clean tree (gap #9).
2. `docs/BUILD.md` + `publish.local.env.example` + fail-fast +
   bridge build/freshness (gaps #1–#3). Test on a fresh clone.
3. `docs/MODULES.md` wiring-level map; refresh module doc status
   lines (gaps #4, #10).
4. README status rewrite; refresh or supersede PARITY/QOL/QUEUE/
   DO_IT_ALL (gaps #5, #6).
5. Record license decision; generate notices (gap #8).
6. `scripts/gate.sh` in publish; document real Gemini pipeline
   (gaps #7, #11).
