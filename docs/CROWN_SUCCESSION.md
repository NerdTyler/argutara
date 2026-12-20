# Crown & Succession Integration Guide (`godot/scripts/crown_succession.gd`)

Standalone module for **Round 5, Lane 2** — monarchy rules, 4 succession laws (`primogeniture`, `elective`, `seniority`, `merit`), regency fallback, coronation ceremony, abdication, and claimant disputes.

Branch: `contrib/gemini/crown-succession` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & instance (lines 30–37 — DO NOT shadow `class_name`!):**
   ```gdscript
   const CrownSuccessionMod := preload("res://scripts/crown_succession.gd")
   var crown_succession := CrownSuccessionMod.new()
   ```
2. **Coronation hook (no burned money):** `crown_succession.coronate(realm_id, npub, systems.factions, systems.wallet, {"fee": fee, "idempotency_key": idem})`.
3. **Relay sync (`kind: 30078`, `d=argutara-crown`):** `export_crown_event()` / `import_crown_event()`.
4. **Save / load (`save_world` line 11521, `load_world` line 11747):** persist under `payload["crown_succession"]`.
5. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var crown_script = load("res://scripts/crown_succession.gd")
   failures.append_array(crown_script.selftest())
   ```
