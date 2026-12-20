# Vehicles Integration Guide (`godot/scripts/vehicles.gd`)

Standalone module for **Round 8, Lane 1** — multiblock vehicle specs (`skiff_boat`, `longship`, `cargo_wagon`, `ash_cart`, `ember_airship`, `ironclad_barge`), crew roles, hull damage, lossless cargo recovery, and no-burn repair costing.

Branch: `contrib/gemini/vehicles` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & instance (lines 30–37 — DO NOT shadow `class_name`!):**
   ```gdscript
   const VehiclesMod := preload("res://scripts/vehicles.gd")
   var vehicles := VehiclesMod.new()
   ```
2. **Damage / recovery / repair hooks:** call `apply_damage()`, `recover_cargo_to_escrow()` (lossless — zero deleted cargo), and `repair_vehicle()` with `systems.wallet`.
3. **Relay sync (`kind: 30078`, `d=argutara-vehicles`):** `export_vehicle_event()` / `import_vehicle_event()`.
4. **Save / load (`save_world` line 11521, `load_world` line 11747):** persist under `payload["vehicles"]`.
5. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var vehicles_script = load("res://scripts/vehicles.gd")
   failures.append_array(vehicles_script.selftest())
   ```
