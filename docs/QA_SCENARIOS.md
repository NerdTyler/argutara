# Argutara QA Scenarios Runner

Standalone contributor patch **Lane 6 (`contrib/gemini/qa-scenarios`)**.  
`godot/scripts/main.gd` is intentionally untouched; this module is pure Python 3 stdlib with zero external dependencies and zero real save access.

## Module Overview

- **File:** `agent/qa_scenarios.py`
- **Dependencies:** Python 3.9+ standard library only (zero `pip` packages).
- **Isolation:** Uses in-memory simulation helpers (`InMemoryClaim`, `InMemoryEconomy`); never reads or writes `user://` or real save files.
- **Coverage (12 scenarios across 5 categories):**
  1. `core_loop`: spawn/gather/craft (`Embersteel`, drop=`G`, Director OFF), claim boundary place/break, grave-token death recovery with zero item decay.
  2. `economy_tax`: uniform tax by government type (fascist 10%, standard governments 5%, oligarchy 1%, anarchist/warband 0%), missing-treasury escrow routing (zero burned money), market stall lease expiry escrow recovery.
  3. `party_modes`: Spleef elimination/rematch reset, Parkour monotonic checkpoint splits, Tower Defense sale refund (zero burned coins, standard waves only).
  4. `mod_localization`: clean-room entity/material/rarity check (zero forbidden IP tokens), `en`/`es`/`zh` key and `{placeholder}` parity (parses `godot/scripts/localization_tables.gd` directly when present, otherwise runs the embedded contract fixture).
  5. `commands`: slash command contract checks for `/help`, `/claim`, `/shop`, `/market`, `/tax`, `/lang`, `/party`, asserting zero restricted spawn commands.

## CLI Invocations

```bash
# Hermetic selftest (Markdown report to stdout, exit 0 on pass)
python3 agent/qa_scenarios.py --selftest

# Structured JSON output
python3 agent/qa_scenarios.py --format json

# Filter to a single category
python3 agent/qa_scenarios.py --category economy_tax --format markdown

# Write both JSON and Markdown artifacts to a chosen directory
python3 agent/qa_scenarios.py --format both --out /tmp/argutara_qa

# Explicitly cross-check Lane 5's GDScript localization tables
python3 agent/qa_scenarios.py --selftest --localization-path godot/scripts/localization_tables.gd
```

## Integrating with `agent/qa_playthrough.py` (for Gord)

1. Import and invoke `run_suite()` directly from `agent/qa_playthrough.py` before launching headless Godot smoke tests:
   ```python
   from agent.qa_scenarios import run_suite

   pre_report = run_suite(gd_path=Path("godot/scripts/localization_tables.gd"))
   if not pre_report["ok"]:
       raise SystemExit(1)
   ```
2. Optionally pass `--format both --out <ci_artifact_dir>` in CI to archive `qa_report.json` and `qa_report.md`.
3. **Expected CI / gate output:** Exit code `0`, `Result: PASS (12/12 passed, 0 failed)`, and JSON field `"ok": true`. Any non-zero exit code indicates a failed contract check and blocks merge.
