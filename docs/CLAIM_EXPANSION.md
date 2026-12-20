# Claim Expansion Integration Guide (`godot/scripts/claim_expansion.gd`)

Standalone module for **Round 6, Lane 2** — faction claim caps, progressive daily upkeep, grace-period decay, border disputes, and wartime overclaim rules matching `NerdTyler/Argutus-factions` (`24fd1d2`) & `docs/PLUGIN_SCOPE.md`.

Branch: `contrib/gemini/claim-expansion` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Plugin Alignment & Flagged Ambiguities
- **Claim cap:** `10 base + 5/member` (`monarchy` `+20%`, `republic` `+10` flat, `warband` half, `anarchist` `+3/member`, `feudal` `+15/lord`).
- **Progressive upkeep:** `1–20: 2/day`, `21–40: 5/day`, `41+: 10/day` (`35` chunks = `115/day`), with government modifiers.
- **Grace decay:** `24h` (`12h` for `anarchist`) before oldest non-home claim drops; zero silent wipes.
- **Enclaves allowed:** contiguity gate removed in plugin `1.6.3` (`2026-11-28`).
- **Flagged ambiguities (kept configurable):**
  1. `SPEC.md` states flat claim cost `50` (home chunk free), whereas `CROSS-SERVER-DESIGN.md` also cites cost tiers `25 / 40 / 50`. Default is `50`, overridable via `opts["claim_cost"]`.
  2. `feudal` `-15%` in own fief and `junta` `-20%` at war depend on context; pass `opts["in_own_fief"]` / `opts["at_war"]`.
  3. **No burned money:** `add_claim()`, `tick_upkeep()`, and `resolve_dispute()` require a valid recipient treasury key (`STATUS_REJECTED_BURN` if missing).

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & instance (lines 30–37 — DO NOT shadow `class_name`!):**
   ```gdscript
   const ClaimExpansionMod := preload("res://scripts/claim_expansion.gd")
   var claim_expansion := ClaimExpansionMod.new()
   ```
2. **Upkeep tick:** run `claim_expansion.tick_upkeep(fid, now_ts, systems.factions, "realm:upkeep")` on the daily sim beat (04:00 America/Detroit).
3. **Relay sync (`kind: 30078`, `d=argutara-claim-expansion`):** `export_claim_expansion_event()` / `import_claim_expansion_event()`.
4. **Save / load (`save_world` line 11521, `load_world` line 11747):** persist under `payload["claim_expansion"]`.
5. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var claim_exp_script = load("res://scripts/claim_expansion.gd")
   failures.append_array(claim_exp_script.selftest())
   ```
