# Tax Rate Fixes & Economy Audit Report (`contrib/gemini/tax-rate-fixes`)

Review-Phase Lane 1 patch (base: `main` @ `f7bb93a`, `v0.23.18`). **No new game systems** — strictly centralizes the canonical 12-key integer bps tax table in `godot/scripts/tax_rates_canonical.gd` and documents exact drop-in fixes for every defect caught in the Round 9 economy balance audit.

## Single Source of Truth (`godot/scripts/tax_rates_canonical.gd`)

```gdscript
const TaxRatesCanonicalMod := preload("res://scripts/tax_rates_canonical.gd")
# Selftest registration in sys_selftest() (after main.gd line 16006):
var tax_canon_script = load("res://scripts/tax_rates_canonical.gd")
failures.append_array(tax_canon_script.selftest())
```

Canonical integer basis points (`tax = (gross * bps) / 10000`, zero float drift):

* `fascist`: `1000` bps (`10%`)
* `monarchy`, `junta`, `theocracy`, `feudal`, `technocracy`, `republic`, `collective`: `500` bps (`5%`)
* `oligarchy`: `100` bps (`1%`)
* `anarchist`, `warband`, `wilderness`: `0` bps (`0%`)

---

## Audited Defects & Exact Drop-In Fix Diffs

### HIGH — Round 1 `agent/qa_scenarios.py` (flat 8% → canonical 12-key table)

* **Root cause:** Hardcoded flat `0.08` transaction tax instead of looking up the government type from `ArgutusSystems.TAX_RATES` (`docs/DESIGN.md`).
* **Drop-in fix diff:**

```diff
-TAX_RATE = 0.08
+TAX_BPS = {
+    "fascist": 1000,
+    "monarchy": 500, "junta": 500, "theocracy": 500, "feudal": 500,
+    "technocracy": 500, "republic": 500, "collective": 500,
+    "oligarchy": 100,
+    "anarchist": 0, "warband": 0, "wilderness": 0,
+}
+def calc_tax(gross: int, gov: str) -> int:
+    return (gross * TAX_BPS.get(gov.strip().lower(), 0)  # unknown = 0% (plugin scope, v0.23.33)) // 10000
```

### HIGH — Round 6 `godot/scripts/company_director_ai.gd` (placeholder `GOV_TAX_RATES` → canonical)

* **Root cause:** Used a placeholder `GOV_TAX_RATES` dict that diverges from `ArgutusSystems.TAX_RATES`.
* **Drop-in fix diff:**

```diff
-const GOV_TAX_RATES := { ... } # placeholder table
+const TaxRatesCanonicalMod := preload("res://scripts/tax_rates_canonical.gd")
+# Replace lookup with: TaxRatesCanonicalMod.calc_tax(gross, gov)
```

### HIGH — Round 6 `godot/scripts/enchanting.gd` (duplicate placeholder `GOV_TAX_RATES` → canonical)

* **Root cause:** Duplicated placeholder `GOV_TAX_RATES` table instead of sharing the canonical bps helper.
* **Drop-in fix diff:**

```diff
-const GOV_TAX_RATES := { ... } # duplicate placeholder table
+const TaxRatesCanonicalMod := preload("res://scripts/tax_rates_canonical.gd")
+# Replace lookup with: TaxRatesCanonicalMod.calc_tax(gross, gov)
```

### MEDIUM — Round 7 `godot/scripts/villager_trades.gd` (missing keys + non-canonical `guild`)

* **Root cause:** Omitted explicit `junta`, `technocracy`, and `collective` entries and included non-canonical `"guild"`.
* **Drop-in fix diff:**

```diff
-	"guild": 5, # non-canonical — remove or map explicitly before tax lookup
+	"junta": 5,
+	"technocracy": 5,
+	"collective": 5,
+	"wilderness": 0,
```

*(Delegate final decision on whether `"guild"` maps to its parent faction's government or `wilderness` to Gord/Tyler.)*

### LOW — `company_shops.gd`, `market_stalls.gd`, `faction_diplomacy.gd` (explicit `wilderness: 0`)

* **Root cause:** Handled `"wilderness"` in `tax_rate_for_government()`, but omitted `"wilderness": 0` from the `TAX_RATES` dictionary literal itself.
* **Drop-in fix diff (each file):**

```diff
 	"anarchist": 0,
 	"warband": 0,
+	"wilderness": 0,
 }
```

### LOW — `market_order_book.gd` & `justice_court.gd` (adopt integer bps helper)

* **Root cause:** Inline percentage division risks drift when refactored or ported across languages/nodes.
* **Drop-in fix diff:** Replace inline `(amount * rate) / 100` with `TaxRatesCanonicalMod.calc_tax(amount, gov)` (`(gross * bps) / 10000`).

---

## HOLD — Awaiting Tyler Playtest Ruling (NOT Modified Here)

Per review-phase instructions, **zero speculative changes** were made for these four open plugin-fidelity rulings:

1. **`letters` plaintext:** HOLD — awaiting Tyler playtest ruling.
2. **`races/classes` invented vs locked:** HOLD — awaiting Tyler playtest ruling.
3. **`diplomacy` auto-peace:** HOLD — awaiting Tyler playtest ruling.
4. **`federation` balances public:** HOLD — awaiting Tyler playtest ruling.

## Integration note (v0.23.46)

Applied by Gord: canonical module landed with unknown/non-canonical government = 0 bps (Gemini draft returned 500 — corrected); placeholder tables in company_director_ai/enchanting replaced with canonical; villager_trades junta/technocracy/collective added, guild removed, default 0; explicit wilderness: 0 in all int-percent tables; main.gd tax_rate_percent unknown fallback 5 -> 0. Guild is non-canonical => 0%.
