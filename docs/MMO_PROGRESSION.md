# MMO Progression Integration Guide (`godot/scripts/mmo_progression.gd`)

Standalone module for **Round 7, Lane 1** — levels, 9 skills (`mining`, `woodcutting`, `farming`, `smithing`, `combat`, `alchemy`, `fishing`, `diplomacy`, `sorcery`), XP curves, milestone perks, and lossless prestige reset.

Branch: `contrib/gemini/mmo-progression` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Plugin Alignment & Flagged Ambiguity
- **Flagged ambiguity:** No `Argutus-mmo` / `argutus-mmo` repository exists among NerdTyler's 16 public GitHub repositories. All curve constants (`XP_BASE := 100`, `XP_LINEAR_STEP := 50`, `MAX_LEVEL := 100`, `PRESTIGE_MIN_LEVEL := 50`, `PRESTIGE_BONUS_PCT_PER_RANK := 5`) and `MILESTONE_PERKS` are intentionally isolated at the top of `mmo_progression.gd` for easy tuning.
- Prestige reset **never** burns items, coins, or `relic_provenance`.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & instance (lines 30–37 — DO NOT shadow `class_name`!):**
   ```gdscript
   const MmoProgressionMod := preload("res://scripts/mmo_progression.gd")
   var mmo_progression := MmoProgressionMod.new()
   ```
2. **XP hooks:** call `mmo_progression.grant_xp(actor_npub, skill_id, base_xp, {"idempotency_key": idem})` on gather, craft, farm, trade, combat, and sorcery actions.
3. **Relay sync (`kind: 30078`, `d=argutara-mmo`):** `export_mmo_event()` / `import_mmo_event()`.
4. **Save / load (`save_world` line 11521, `load_world` line 11747):** persist under `payload["mmo_progression"]`.
5. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var mmo_script = load("res://scripts/mmo_progression.gd")
   failures.append_array(mmo_script.selftest())
   ```
