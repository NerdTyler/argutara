# Runewire Depth Integration Guide (`godot/scripts/runewire_depth.gd`)

Standalone module for **Parity Phase, Lane 1** — clean-room Runewire signal timing queue, push-plates (`MAX_PUSH_BLOCKS := 12`, quasi-connectivity explicitly disabled), block-watch observers, and measure comparators.

Branch: `contrib/gemini/runewire-depth` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & instance (lines 30–37 — DO NOT shadow `class_name`!):**
   ```gdscript
   const RunewireDepthMod := preload("res://scripts/runewire_depth.gd")
   var runewire_depth := RunewireDepthMod.new()
   ```
2. **Tick hook (20 TPS game loop):** call `var fired := runewire_depth.advance_ticks(1)` and apply each `{target_id, strength}` to world blocks.
3. **Relay sync (`kind: 30078`, `d=argutara-runewire`):** `export_runewire_event()` / `import_runewire_event()`.
4. **Save / load (`save_world` line 11521, `load_world` line 11747):** persist under `payload["runewire_depth"]`.
5. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var rw_script = load("res://scripts/runewire_depth.gd")
   failures.append_array(rw_script.selftest())
   ```
