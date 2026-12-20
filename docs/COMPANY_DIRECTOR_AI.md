# Company Director AI (`company-director-ai`)

**Branch:** `contrib/gemini/company-director-ai`  
**Script:** `godot/scripts/company_director_ai.gd` (`class_name CompanyDirectorAi extends RefCounted`)  
**Base anchor:** `main` @ `f7bb93a` (`v0.23.18`) — standalone patch, zero edits to `godot/scripts/main.gd`.

## Offline Plugin-Alignment & Ambiguity Notice

Round 6 requires Company Director AI to mirror Tyler Berberian's existing **Argutus Companies** plugin (`docs/PLUGIN_SCOPE.md` and `docs/DESIGN.md`) without inventing divergent mechanics.

In this offline sandbox environment, `docs/PLUGIN_SCOPE.md`, `docs/DESIGN.md`, and the Argutus Companies plugin source were **unreadable offline** (outbound git/curl disabled and raw GitHub fetches blocked). Rather than guessing plugin internals, this module isolates every tunable parameter as an explicitly flagged conservative default so Gord and Tyler can confirm or adjust them during integration:

1. **Proposal vs. Auto-Run Authority:** Default assumes **proposal queue for human approval** (`auto_run = false`) even after a company opts in. Confirm whether Argutus Companies expects explicit per-rule auto-run toggles.
2. **Tax Schedule (`GOV_TAX_RATES`):** Placeholder uniform rates (`monarchy: 0.10`, `republic: 0.08`, `theocracy: 0.07`, `guild: 0.06`, `free_city: 0.05`, `unclaimed: 0.0`). Verify exact values and treasury destination rules against `docs/DESIGN.md`.
3. **Payroll Cadence & Reserve Multiplier:** Defaults to `240` ticks and `2.0x` payroll reserve before re-opening paused stalls. Confirm tick scale and insolvency handling with Argutus Companies.
4. **Restock & Price Bound Thresholds:** Defaults to restock at `<= 25%` stock up to `80%`, price step `±5%` clamped to `0.70x–1.40x` of `base_price`. Verify safe price floors/caps against the market plugin.
5. **Treasury/Account Identifiers:** Expects explicit `supplier_treasury_id`, `payroll_treasury_id`, and `tax_treasury_id` strings; actions missing a destination account are skipped rather than burning coins.

## Hard Invariants

- **Opt-In Default OFF:** Both `global_enabled` and every registered company's `enabled` and `auto_run` initialize to `false`. While disabled, `evaluate_company()` performs zero actions, creates zero proposals, claims zero land, and spends zero coins.
- **Never-Claim-Land:** Action types `claim_land`, `expand_claim`, `annex_chunk`, `buy_plot`, `claim_chunk`, `seize_land`, and `claim_territory` are unconditionally rejected in `submit_proposal()`, `approve_proposal()`, and `import_director_event()`.
- **No-Burn-Money:** Any spend (`amount > 0`) requires a non-empty `payee_id`; any tax (`tax_amount > 0`) requires a non-empty `tax_treasury_id`. Every approved transaction credits named accounts directly and records `burned_coins: 0`.
- **Uniform Tax by Gov Type:** `get_uniform_tax_rate(gov_type)` applies one flat rate per governance type.
- **No Bosses:** No boss triggers, tiers, or rewards exist anywhere in this module.

## Decision Tables (Opted-In Only)

| Rule | Trigger | Action | Guardrail |
|---|---|---|---|
| `rule_restock_low_stock` | `stock / max_stock <= 0.25` | `restock_low_inventory` to `80%` | Skips if missing `supplier_treasury_id`, missing `tax_treasury_id`, or insufficient balance |
| `rule_bounded_price_adjust` | `<= 20%` (up) or `>= 85%` (down) | `adjust_price` by `±5%` | Clamped to `[0.70, 1.40] * base_price` |
| `rule_schedule_payroll` | `current_tick - last_payroll_tick >= interval` | `schedule_payroll` + gov tax | Skips if missing treasury; flags shortfall if underfunded |
| `rule_pause_empty_or_shortfall` | Stall open & (`total_stock == 0` or payroll shortfall) | `pause_stall` | Zero spend |
| `rule_open_stocked_healthy` | Stall paused & stocked & healthy reserve | `open_stall` | Zero spend |

## Federation Wire Format

- `kind: 30078`
- Tags: `[["d", "argutara-company-director-ai"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", key], ["actor-npub", npub]]`
- Content JSON: `{seq, instance, ts, type, prev, data}`
- Dedup cap: `MAX_APPLIED_IDS := 8192`
- Conflict resolution: Last-Write-Wins ordered by `seq > ts > node_id > id`

## Godot 4.8 Integration Wiring (Do NOT Shadow `class_name`)

```gdscript
const CompanyDirectorAiMod = preload("res://scripts/company_director_ai.gd")
var director = CompanyDirectorAiMod.new("local_node", "world_1")
```

Wire points (kept out of `godot/scripts/main.gd` in this patch):
- Tick hook: call `director.evaluate_company(company_id, current_tick, unix_ts)` only on active worlds.
- UI hook: bind `director.get_ui_snapshot(company_id)` to the Company panel (KBM + controller bindings included).
- Relay hook: publish `director.export_director_event(...)` after Schnorr signing in Gord's relay layer, and ingest peers via `director.import_director_event(ev)`.
- Persistence hook: save/restore via `to_dict()` / `from_dict()`.

## Verification

- Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/company_director_ai.gd")` and untyped variables (no `CompanyDirectorAi.new()`).
- Pending local check: Godot 4.8 headless `sys_selftest` (Godot binary is not installed in this sandbox).
