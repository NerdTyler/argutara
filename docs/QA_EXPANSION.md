# QA Expansion Guide (`agent/qa_federation_economy.py`)

Round 4, Lane 7 (`qa-expansion`) adds a standalone, pure-Python 3 stdlib QA runner covering **Federation sync invariants**, **exact government tax rates**, **money conservation**, and **lossless escrow recovery** without touching `godot/scripts/main.gd`, existing files, or real player saves.

## Why This Supersedes Round 1's Flat-8% Fixture

Round 1's `agent/qa_scenarios.py` asserted a flat `8%` tax across 12 government types. That fixture no longer matches `ArgutusSystems.TAX_RATES` / `docs/DESIGN.md`. `agent/qa_federation_economy.py` enforces the exact integer basis-point schedule (`TAX_BPS` / `TAX_RATES`):

| Government / Zone | Round 1 `qa_scenarios.py` | True `ArgutusSystems.TAX_RATES` | `TAX_BPS` |
| --- | :---: | :---: | :---: |
| `fascist` | 8% (outdated) | **10%** | `1000` |
| `monarchy`, `junta`, `theocracy`, `feudal`, `technocracy`, `republic`, `collective` | 8% (outdated) | **5%** | `500` |
| `oligarchy` | 8% (outdated) | **1%** | `100` |
| `anarchist`, `warband`, `wilderness` | 8% (outdated) | **0%** | `0` |

> **Integrator note for Gord:** The table above lists 11 named government types plus untaxed `wilderness` (12 keys total). If `ArgutusSystems.TAX_RATES` on `main` defines an additional 12th named government type beyond those 11, add its key and integer basis-point value to `TAX_BPS` in `agent/qa_federation_economy.py` (and update `expected` in `_test_econ_tax_rates_exact`).

## CLI Usage

Zero external dependencies — runs on any Python 3.9+ interpreter:

```bash
# Quick CI self-test across all 17 checks (exit 0 on pass, 1 on fail)
python3 agent/qa_federation_economy.py --selftest

# Category filters
python3 agent/qa_federation_economy.py --category federation --format markdown
python3 agent/qa_federation_economy.py --category economy --format json
python3 agent/qa_federation_economy.py --category invariants --format both

# Write structured JSON + Markdown reports to a CI artifact directory
python3 agent/qa_federation_economy.py --category all --format both --out /tmp/qa-reports

# Override PRNG seed or randomized economy operation count
python3 agent/qa_federation_economy.py --category economy --seed 42 --trades 5000 --format json
```

### Exit Codes

- `0`: Every executed check passed.
- `1`: One or more checks failed (exact failure details appear in both stdout and generated reports).

## CI Gate Integration (Alongside `agent/qa_playthrough.py`)

Add this step directly after your existing `agent/qa_playthrough.py` step so both gameplay playthrough checks and Federation/economy invariants gate every PR:

```yaml
- name: Run Argutara QA Suite
  run: |
    python3 agent/qa_playthrough.py --selftest
    python3 agent/qa_federation_economy.py --selftest
    python3 agent/qa_federation_economy.py --category all --format both --out build/qa-reports

- name: Upload QA Reports
  if: always()
  uses: actions/upload-artifact@v4
  with:
    name: argutara-qa-reports
    path: build/qa-reports/
```

## Coverage Summary

### Federation Sync (`--category federation`, 8 checks)
1. `fed_envelope_validation` — validates `kind: 30078`, required tags (`idempotency-key`, `actor-npub`), valid `node_id` (`argutara` / `vanilla` / `hybrid`), and payload fields `{seq, instance, ts, type, prev, data}`.
2. `fed_lww_commutativity` — verifies strict LWW resolution (`seq > ts > node_id > id`) produces identical winners across all permutations of conflicting updates.
3. `fed_idempotency_key_dedup` — drops duplicate `idempotency-key` events without mutating state.
4. `fed_fifo_cursor_eviction_8192` — verifies `MAX_APPLIED_IDS = 8192` evicts strictly the oldest key on the 8,193rd event while preserving stale LWW rejection.
5. `fed_out_of_order_stale_rejection` — rejects lower `seq`, equal-`seq` lower `ts`, and equal-`seq`/`ts` lower `node_id`.
6. `fed_director_non_claim_rejection` — rejects Director-authored claim events on import while permitting citizen claims.
7. `fed_vampire_werewolf_mutual_exclusion` — rejects conflicting `vampire` / `werewolf` affliction imports bidirectionally.
8. `fed_relic_uniqueness_across_nodes` — enforces 1-of-1 relic ownership across `argutara`, `vanilla`, and `hybrid` with `prev_owner`-checked transfers.

### Economy Invariants (`--category economy`, 6 checks)
1. `econ_tax_rates_exact` — enforces exact `TAX_RATES` across all 11 government types + untaxed `wilderness`.
2. `econ_conservation_1000_random_ops` — asserts `sum(wallets_before) == sum(wallets_after)` (zero burned coins) across 1,000 deterministic randomized trades, tributes, bounties, tournaments, and letters.
3. `econ_reject_missing_null_burn_recipient` — rejects `None`, empty, `"null"`, `"burn"`, `"void"`, `"0x0"` recipients and tax treasuries whenever `tax > 0`.
4. `econ_escrow_expired_market_stall` — lossless 100% recovery on expired market stall escrow.
5. `econ_escrow_cancelled_bounty_and_tournament` — lossless 100% recovery on cancelled bounty and tournament escrows.
6. `econ_escrow_returned_mail` — lossless 100% recovery on returned mail escrow.

### Cross-Cutting Invariants (`--category invariants`, 3 checks)
1. `inv_zero_negative_balances` — overdraft and negative transfer guard.
2. `inv_tax_bps_no_float_drift` — verifies `net + tax == amount` across boundary values with integer basis points.
3. `inv_clean_stdlib_metadata` — confirms pure stdlib runner and clean executable test identifiers.

## Programmatic API

- `FederationLedger(max_applied_ids=8192).apply(event) -> (bool, str)`
- `validate_envelope(event) -> (bool, str)`
- `lww_sort_key(event) -> tuple[int, int, str, str]`
- `resolve_lww(events) -> dict | None`
- `EconomyLedger(initial_wallets).transfer_with_tax(...) -> (bool, str)`
- `EconomyLedger.open_escrow(...)`, `refund_escrow(...)`, `settle_escrow(...)`
- `calc_tax(amount, gov_type) -> int`
- `run_suite(category="all", seed=20261219, trades=1000) -> SuiteReport`
- `render_json(report) -> str`, `render_markdown(report) -> str`
