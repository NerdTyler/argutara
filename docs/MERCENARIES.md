# Mercenaries (`contrib/gemini/mercenaries`)

Standalone module implementing mercenary company registries, faction contracts, strict no-burn wage payroll from faction treasuries, loyalty meters with mutiny handling, lossless escrow refunds, UI snapshots, and Federation (`kind: 30078`) sync.

## Loading in Godot 4.8 (avoiding `class_name` shadowing)

Always alias preloads with the `*Mod` suffix so they do not shadow `class_name Mercenaries`:

```gdscript
const MercenariesMod = preload("res://scripts/mercenaries.gd")

var mercs := MercenariesMod.new("argutara", "world_1")
mercs.seed_default_companies("npub1system", 1)
mercs.set_faction_treasury("emberdeep_guild", 1000)
```

Inside headless `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/mercenaries.gd")` with untyped vars (no `Mercenaries.new()`).

## Design Rules & Invariants

- **Strict no-burn money flow:** All Grave-token flows are zero-sum transfers recorded in `ledger`:
  - Contract creation locks `escrow_retainer` strictly `faction:<id>` -> `escrow:<contract_id>`, or rejects cleanly if the treasury lacks funds.
  - `pay_wages()` transfers `daily_wage * billable_days` strictly `faction:<id>` -> `company:<id>`, or rejects cleanly with `insufficient_treasury` and applies a loyalty penalty.
  - `cancel_contract()` and normal completion refund 100% of `escrow_remaining` strictly `escrow:<contract_id>` -> `faction:<id>`.
  - Mutiny triggered by missed pay settles remaining escrow cleanly `escrow:<contract_id>` -> `company:<id>` as breach compensation.
  - Audit via `get_total_value_conservation()`, which always reports `burned_amount == 0`.
- **Director auto-run default OFF:** `DIRECTOR_AUTO_RUN_DEFAULT := false`.
- **Contract roles:** `guard`, `escort`, `garrison`, `skirmish`.
- **Loyalty meter:** `0..100` (starts at `70`, `+4` on timely pay, `-20` on missed pay, `-5` on cancel; mutinies at `<= 20`).
- **Original dark fantasy roster:** *Ironwatch Company* (Emberdeep, Embersteel), *Hollow Road Wardens* (The Hollow, Runewire), *Grave-token Bastion* (Emberdeep), and *Voidglass Outriders* (The Hollow).

## Federation Sync (`kind: 30078`)

- Tags: `[["d", "argutara-mercenaries"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem], ["actor-npub", npub]]`
- Envelope JSON content: `{seq, instance, ts, type, prev, data}`
- LWW conflict resolution: `seq > ts > node_id > id`
- Dedup cache cap: `MAX_APPLIED_IDS := 8192`
- Supported event types: `company_register`, `treasury_set`, `contract_create`, `wage_pay`, `contract_cancel`, `loyalty_adjust`.

## Key API

| Method | Purpose |
| --- | --- |
| `seed_default_companies(actor_npub, ts)` | Populates the 4 baseline companies |
| `register_company(company_data, actor_npub, ts)` | Adds or updates a mercenary company |
| `set_faction_treasury(faction_id, balance)` | Sets a faction treasury balance |
| `create_contract(params, actor_npub, idempotency_key, ts)` | Creates contract with lossless escrow lock |
| `pay_wages(contract_id, days, actor_npub, idempotency_key, ts)` | Pays wages from treasury to company wallet (idempotent, no-burn) |
| `record_missed_pay(contract_id, actor_npub, ts)` | Drops loyalty and checks mutiny threshold |
| `cancel_contract(contract_id, actor_npub, idempotency_key, ts)` | Cancels active contract with 100% escrow refund |
| `adjust_loyalty(contract_id, delta, reason, ts)` | Clamps loyalty `0..100` and checks mutiny threshold |
| `get_total_value_conservation()` | Verifies zero-sum totals across treasuries, wallets, and escrows |
| `get_ui_snapshot(faction_id)` | Returns UI-ready state with KBM + controller action hints |
| `export_mercenary_event(...)` / `import_mercenary_event(event)` | Federation `kind: 30078` sync |
| `to_dict()` / `from_dict(data)` | Save/load dictionary serialization |
| `selftest()` | Headless self-test returning `Array` of error strings |

## Wiring Points (for Integrator)

- Connect faction treasury ledger hooks to `set_faction_treasury()` / `get_faction_treasury()`.
- Trigger daily payroll tick explicitly by player/officer command (keep `DIRECTOR_AUTO_RUN_DEFAULT` off).
- Route Federation relay events tagged `["d", "argutara-mercenaries"]` into `import_mercenary_event()`.
- Bind the faction contract panel to `get_ui_snapshot(faction_id)`.
- Do not modify `godot/scripts/main.gd` inside this lane.
