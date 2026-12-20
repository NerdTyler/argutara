# Chiseling Blueprints Integration Guide (`godot/scripts/chiseling_blueprints.gd`)

Standalone module for **Round 8, Lane 2** — micro-voxel copy/paste blueprint records, rotation/mirror transforms, exact material accounting, and federation sharing.

Branch: `contrib/gemini/chiseling-blueprints` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & instance (lines 30–37 — DO NOT shadow `class_name`!):**
   ```gdscript
   const ChiselingBlueprintsMod := preload("res://scripts/chiseling_blueprints.gd")
   var chiseling_blueprints := ChiselingBlueprintsMod.new()
   ```
2. **Paste check (zero burned materials on cancel):** call `ChiselingBlueprintsMod.check_inventory(bp, inventory)` before consuming blocks.
3. **Relay sync (`kind: 30078`, `d=argutara-blueprints`):** `export_blueprint_event()` / `import_blueprint_event()`.
4. **Save / load (`save_world` line 11521, `load_world` line 11747):** persist under `payload["chiseling_blueprints"]`.
5. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var bp_script = load("res://scripts/chiseling_blueprints.gd")
   failures.append_array(bp_script.selftest())
   ```
