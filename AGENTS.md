# AGENTS.md — Argutara

Instructions for AI agents working in this repo (Gemini, Gord's
subagents, any coding agent). This is the one file where process
language lives; human-facing docs (README, CONTRIBUTING, CHANGELOG)
stay plain. Humans: see `CONTRIBUTING.md` — the same rules apply,
written for people.

## Roles

- **Tyler** — owner. Design rulings are final. His playtest
  verdict outranks tests and code intent.
- **Gord** — maintainer, integrator, sole publisher. Reviews all
  contributor work, wires modules into `main.gd`, bumps versions,
  runs `scripts/publish.sh`.
- **Gemini / other agents** — normal contributors. Branch, build,
  test, report. Never publish, never merge to main, never bump
  the version. Credit is appreciated, not required; Gord may
  adapt contributed code freely rather than using it line for line.

## Read first

- `CONTRIBUTING.md` — the human version of these rules.
- `docs/QUEUE.md` — current queue and deferred work.
- `docs/DESIGN.md` — Tyler's design rulings.
- `docs/PLUGIN_SCOPE.md` — **Argutara is the standalone version
  of Tyler's Argutus plugins** (Tyler's principle, 2026-12-20).
  Every system that has a plugin counterpart mirrors the plugin
  design: governments/tax, factions, companies/NPCs, market,
  races/classes, faith, justice, crown, tournaments, MMO,
  sorcery, letters, schemes, blockades, village founding/growth.
  Audit divergences against that standard; where the plugin has
  already ruled, copy the ruling. Flag ambiguity; don't invent
  divergent mechanics. A deliberate difference from the plugins
  is a Tyler ruling to record, never a silent drift.
- `docs/FEDERATION.md` — Argutara is a third node beside Tyler's
  hybrid and vanilla Minecraft servers. Factions are unitary
  across all three, identity bridges via Nostr npub, market
  prices sync via signed price-book events, shared wallet is
  exactly-once. Design state to serialize and sync: stable IDs,
  signed-event-friendly records, no local-only assumptions.
- `docs/LICENSE_AUDIT.md`, `docs/MODULE_MAP.md` — what's MIT,
  and which modules are live in play vs state-only.

## Hard rules

1. **MIT-only code reuse**, with attribution. Everything else is
   clean-room study: observe behavior, write your own code.
   Reference games: behavior/layout only, never code, assets, or
   decompiled output. Craft Anything: `--clean-room` only, never
   `--deep`. No Minecraft/DokuCraft references in-game.
2. **No publishing.** Never run `scripts/publish.sh`, never push
   to the live site, never bump the version in
   `godot/scripts/updater.gd`.
3. **No deletions** without Tyler's all-clear. Duplicates need
   content-level verification and a per-file list first.
4. **No credentials** in code, commits, docs, or reports. No
   tailnet addresses, home IPs, or private hostnames in anything
   public. Never ask for or handle Tyler's nsec.
5. **Tyler's rulings:** infinite map; no fake LOD landscape (fog +
   render-distance slider, real chunks only); pacing/menus/
   controls follow the reference game except drop = G; controller
   + keyboard/mouse parity, touch/VR where applicable; dark
   fantasy, original assets; no creepers; grave death loot that
   never degenerates; bosses only in dungeon/arena/castle, in the
   combat update — don't build bosses before it; everything open
   source and free; Director auto-run default OFF.
6. **Economy:** no burned money — every charge names its
   recipient, failed credits refund the payer. Uniform tax by
   government type: fascist 10%; monarchy/junta/theocracy/feudal/
   technocracy/republic/collective 5%; oligarchy 1%;
   anarchist/warband 0%; unknown government 0%. Same across
   contract/market/exchange; NPCs pay like players. Companies are
   taxed where based and operating.

## How to work

- Branch `contrib/<agent>/<topic>` from `main`. One topic per
  branch, small commits, rebase before review. Never force-push
  or commit directly to `main`.
- Claim your files before starting and stay in them. Parallel
  work only works with separate files. `godot/scripts/main.gd`
  is the integrator's file: ship standalone modules plus a note
  in `docs/<TOPIC>.md` saying exactly where they hook in. If you
  must touch main.gd, keep the diff minimal and call it out.
- New modules: standalone, preloadable, `selftest()` returning an
  array of failure strings (`[]` = pass). Avoid the known traps:
  a preload const must not shadow the module's `class_name`, and
  selftests must instantiate via script load with untyped vars
  (the global class cache doesn't know new files headless).
- Don't reformat code you didn't change. Don't widen scope
  silently; if blocked, say exactly where and what you tried.

## Before asking for review

1. Headless selftest passes:
   `godot --headless --path godot -- --selftest`
   Hermetic — never touches a real save. New systems add their
   `selftest()` to it.
2. Visual/UI changes include a screenshot.
3. Performance changes include before/after numbers.
4. Core-loop changes run `agent/qa_playthrough.py`.
5. State plainly what is live in play vs module-only, what is
   untested, and what you cut. Never fake a feature, a test, a
   license, or a screenshot.

## Briefs and reports

Work comes from `docs/QUEUE.md` and Tyler's rulings. A brief
names the topic, the files you may touch, the goal in observable
terms, and the rulings that apply. Report back in kind: what
landed, test evidence, what's unfinished, and the exact hook-in
points for Gord. Then wait for review.

## Commits

Subject: `Argutara: <topic> — <what changed>`. Body: why, tests
run with results, what's unfinished. One logical change per
commit. No version bumps, publish artifacts, or generated
binaries in contributor commits.

## Layout

- `godot/` — Godot 4.8 client; `godot/scripts/main.gd` is the
  live authority, modules beside it.
- `rust/` — Rust core, dedicated server, gdext bridge.
- `agent/` — agent API client, QA playthrough, soak harness.
- `docs/` — design, queue, audits, QA gallery (`docs/qa/`).
- `scripts/publish.sh` — Gord only.
