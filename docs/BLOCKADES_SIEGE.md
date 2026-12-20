# Blockades & Siege Integration Guide (`godot/scripts/blockades_siege.gd`)

Standalone module for **Round 5, Lane 1** — faction warfare logistics, supply routes, blockade severance, attrition, and no-burn surrender terms.

Branch: `contrib/gemini/blockades-siege` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & instance (lines 30–37 — DO NOT shadow `class_name`!):**
   ```gdscript
   const BlockadesSiegeMod := preload("res://scripts/blockades_siege.gd")
   var blockades := BlockadesSiegeMod.new()
   ```
2. **Day rollover:** call `blockades.tick_siege(siege_id, 1)` on active sieges; check `blockades.is_route_severed(route_id)` for supply convoys.
3. **Surrender hook:** `blockades.accept_surrender(siege_id, indemnity, systems.factions, systems.wallet, {"idempotency_key": idem})`.
4. **Relay sync (`kind: 30078`, `d=argutara-siege`):** `export_siege_event()` / `import_siege_event()`.
5. **Save / load (`save_world` line 11521, `load_world` line 11747):** persist under `payload["blockades_siege"]`.
6. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var blockades_script = load("res://scripts/blockades_siege.gd")
   failures.append_array(blockades_script.selftest())
   ```
