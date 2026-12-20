# Enchant & Brew Live-Wiring Guide (`godot/scripts/enchant_brew_wiring.gd`)

Standalone adapter spec for **Parity Phase, Lane 2** — enchant table, anvil, and brewing cauldron interaction contracts, XP/cost math, lossless cancel refunds, and controller + KBM `focus_order`.

Branch: `contrib/gemini/enchant-brew-wiring` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`**.

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)
1. **Preload & instance (lines 30–37 — DO NOT shadow `class_name`!):**
   ```gdscript
   const EnchantBrewWiringMod := preload("res://scripts/enchant_brew_wiring.gd")
   var enchant_brew := EnchantBrewWiringMod.new()
   ```
2. **Enchant Table:** preview with `EnchantBrewWiringMod.enchant_preview(shelves, seed_val)` and commit with `enchant_brew.apply_enchant_tx(...)` (no-burn fee guard).
3. **Anvil:** quote with `EnchantBrewWiringMod.anvil_quote(prior_a, prior_b, base_cost, is_repair)` (enforces `ANVIL_MAX_COST := 39`).
4. **Brewing Cauldron:** tick `step_cauldron(state, delta_ticks)`; on cancel call `cancel_cauldron(state)` to refund the ingredient cleanly.
5. **Selftest (`sys_selftest`, after line 16006):**
   ```gdscript
   var eb_script = load("res://scripts/enchant_brew_wiring.gd")
   failures.append_array(eb_script.selftest())
   ```
