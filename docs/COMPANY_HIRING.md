# Company Hiring Integration Guide (`godot/scripts/company_hiring.gd`)

Standalone module for **Round 7, Lane 2** — NPC employee roster, hiring/firing, productivity weights, treasury payroll (strict no-burn + idempotency dedup), strikes, unpaid day-3 quit, and hard Director opt-in default OFF guard.

Branch: `contrib/gemini/company-hiring` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Plugin Alignment & Flagged Ambiguities
- Verified against `NerdTyler/Argutus-companies/SPEC.md` and `docs/PLUGIN_SCOPE.md`.
- Aligned rules: daily `04:00` draw order (**wages and upkeep first**), dry treasury starts strikes (§9), firing strikers applies rejoin cooldown, Builder runs at `28%` rate, unpaid day `3` triggers quit.
- **Flagged ambiguities:** `Argutus-companies` delegates NPC-specific caps and quit threshold to `ArgutusNPCs` and lists board cap, payday interval, strike duration, and rejoin cooldown as TBD config knobs. They are exposed cleanly as constants (`UNPAID_QUIT_DAYS := 3`, `REJOIN_COOLDOWN_DAYS := 7`, `ROLE_PRODUCTIVITY`).

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & instance (lines 30–37 — DO NOT shadow `class_name`!):**
   ```gdscript
   const CompanyHiringMod := preload("res://scripts/company_hiring.gd")
   var company_hiring := CompanyHiringMod.new()
   ```
2. **Daily payroll hook (04:00 sim beat, before loan service):**
   ```gdscript
   var res := company_hiring.pay_payroll(
   	company_id, "company:" + company_id, systems.wallet,
   	{"idempotency_key": idem_key})
   ```
3. **Relay sync (`kind: 30078`, `d=argutara-hiring`):** `export_hiring_event()` / `import_hiring_event()`.
4. **Save / load (`save_world` line 11521, `load_world` line 11747):** persist under `payload["company_hiring"]`.
5. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var hiring_script = load("res://scripts/company_hiring.gd")
   failures.append_array(hiring_script.selftest())
   ```
