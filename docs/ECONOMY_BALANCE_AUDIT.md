# Argutara Economy Balance Audit (Round 9, Lane 3)

- **Base:** `main @ f7bb93a / v0.23.18`
- **Simulation:** `30` days, `1,943` transactions, seed `42`
- **No-burn invariant:** `burned_coins == 0` (`tick_failures == 0`)
- **Supply proof:** `157,720 == 148,000 + 9,720` (+`6.57%`)
- **Tax matrix:** `132/132` passed (`94/132` diverged from Round 1 flat-8% fixture)

## Complete Sinks / Sources Table (16 Shipped Modules)

| Module | Economic Flow | Class | Typical Amount | Taxable | Burn Risk |
| --- | --- | --- | --- | --- | --- |
| `claim_expansion` | claim cost, overclaim & daily upkeep / disputes | `sink_to_treasury` | 50 base / 100 overclaim; ~115/day at 35 chunks | no | LOW (escrow fallback on missing treasury) |
| `company_shops` | NPC/player shop sales & payroll | `fee_split` | variable item price + regime tax bps | yes | LOW (TAX_RATES uses int %, missing explicit wilderness key) |
| `market_stalls` | stall rent deposits & player trades | `fee_split` | lease deposit -> escrow; trade taxed by regime | yes | LOW (expired deposit refunds to owner wallet) |
| `market_order_book` | limit order fills & escrowed bids | `fee_split` | MIN_UNIT_PRICE=1; matched fills taxed by regime | yes | LOW (float TAX_RATES matches 12 keys numerically) |
| `villager_trades` | dynamic villager barter/coin trades | `fee_split` | base * mult [0.50..2.25] + regime tax | yes | LOW (key 'guild' instead of junta/technocracy/collective) |
| `faction_diplomacy` | tribute & war reparations | `transfer` | negotiated coin sum between treasuries | no | LOW (no coin destruction on cancel) |
| `justice_court` | fines, bounties & restitution | `sink_to_treasury` | offense-scaled fines; bounties held in escrow | no | NONE (explicit INVALID_RECIPIENTS guard) |
| `faith_rituals` | ritual tithes & temple offerings | `sink_to_treasury` | voluntary/prescribed offering coin | no | LOW (must route to escrow if no temple treasury) |
| `tournaments` | entry fees, arena fee & prize pools | `sink_to_escrow` | split 6000/3000/1000 bps; MAX_ARENA_FEE_BPS=2500 | yes | LOW (verify rounding dust returns to 1st place or treasury) |
| `mercenaries` | contract wages & recurring retainers | `transfer` | upfront retainer escrow + per-day wage | no | LOW (cancellation refunds unspent escrow) |
| `schemes_intrigue` | blackmail payouts & covert contracts | `transfer` | negotiated extortion/bounty escrow | no | LOW (exposed plot must return escrow, never void) |
| `letters_mail` | postage & wax seal fees | `sink_to_treasury` | none=1, wax_common=3, wax_faction=5, wax_royal=12 | no | LOW (low absolute magnitude, high frequency) |
| `blockades_siege` | siege indemnity & blockade tolls | `transfer` | negotiated indemnity / toll percentage | no | LOW (siege lift settles escrow cleanly) |
| `crown_succession` | coronation fees & succession settlement | `sink_to_treasury` | rare high-value event fee | no | LOW (must route to realm escrow during interregnum) |
| `vehicles` | repair fees & maintenance | `sink_to_treasury` | durability-scaled repair coin | no | LOW (route to escrow when repaired in wilderness) |
| `enchanting` | anvil repair & level-up fees | `sink_to_treasury` | 1 coin/pt repair; level_up = level * 12 | yes | HIGH CONFIG DRIFT (uses placeholder GOV_TAX_RATES!) |

## Break-Even Analysis (35-Chunk Faction @ 115 Coin/Day Upkeep)

| Regime | Rate (bps / %) | Gross Trade Needed / Day | Sim Avg Tax / Day | Note |
| --- | --- | --- | --- | --- |
| `fascist` | 1000 bps (10%) | 1,150 | 14.67 | 1,150 coin/day gross trade required |
| `monarchy` | 500 bps (5%) | 2,300 | 7.20 | 2,300 coin/day gross trade required |
| `junta` | 500 bps (5%) | 2,300 | 7.53 | 2,300 coin/day gross trade required |
| `theocracy` | 500 bps (5%) | 2,300 | 5.83 | 2,300 coin/day gross trade required |
| `feudal` | 500 bps (5%) | 2,300 | 7.03 | 2,300 coin/day gross trade required |
| `technocracy` | 500 bps (5%) | 2,300 | 6.83 | 2,300 coin/day gross trade required |
| `republic` | 500 bps (5%) | 2,300 | 5.23 | 2,300 coin/day gross trade required |
| `collective` | 500 bps (5%) | 2,300 | 6.47 | 2,300 coin/day gross trade required |
| `oligarchy` | 100 bps (1%) | 11,500 | 1.33 | 11,500 coin/day gross trade required |
| `anarchist` | 0 bps (0%) | N/A | 0.00 | Cannot break even via trade tax (0%); needs non-tax revenue or raids. |
| `warband` | 0 bps (0%) | N/A | 0.00 | Cannot break even via trade tax (0%); needs non-tax revenue or raids. |
| `wilderness` | 0 bps (0%) | N/A | 0.00 | Cannot break even via trade tax (0%); needs non-tax revenue or raids. |

## Flagged Discrepancies

| Severity | Location | Issue | Remediation |
| --- | --- | --- | --- |
| **HIGH** | `agent/qa_scenarios.py (Round 1)` | Flat 8% uniform tax fixture contradicts verified TAX_RATES | Superseded in Round 4 qa-expansion; replace flat 8% with VERIFIED_TAX_RATES_BPS integer math. |
| **HIGH** | `company_director_ai.gd (Round 6)` | Placeholder GOV_TAX_RATES uses wrong keys and wrong rates | Replace GOV_TAX_RATES with ArgutusSystems.TAX_RATES (12 canonical regime keys, bps ints). |
| **HIGH** | `enchanting.gd (Round 6/7)` | Shares placeholder GOV_TAX_RATES from company_director_ai.gd | Switch enchanting.gd tax lookup to canonical 12-key integer bps table. |
| **MEDIUM** | `villager_trades.gd (Round 5)` | Missing explicit junta/technocracy/collective keys; includes non-canonical 'guild' | Align key names to the 12 canonical keys and store bps ints instead of floats. |
| **LOW** | `company_shops.gd, market_stalls.gd, faction_diplomacy.gd` | 11 named keys only (wilderness omitted, relies on default 0) | Add explicit 'wilderness': 0 and standardize helper on bps denominator 10_000. |
| **LOW** | `market_order_book.gd, justice_court.gd` | Float representation of tax rates instead of exact integer bps | Migrate float multipliers to integer bps math: (gross * bps) // 10_000. |

## Balance Diagnostics

- MODERATE GROWTH: explicit faucets added +6.57% money supply.
- TREASURY SHARE HEALTHY: treasuries + fallback escrow hold 37.79% of supply.
- UPKEEP PRESSURE (35-chunk @ 115/day): 12/12 regimes ran below trade-tax break-even in sample run (fascist, monarchy, junta, theocracy, feudal...).

## Recommended Tuning Knobs

| Knob | Current | Recommended | Reason |
| --- | --- | --- | --- |
| `ArgutusSystems.TAX_RATES` | 10% / 5% / 1% / 0% (12 canonical keys) | Store as exact integer bps (1000 / 500 / 100 / 0) | Eliminates float drift and removes placeholder GOV_TAX_RATES copies. |
| `claim_expansion upkeep (35 chunks)` | 115 coin/day (~3.29/chunk) | Scale non-linearly above 25 chunks (e.g. 2.5–4.0/chunk) | Prevents oligarchy (1% needs 11,500/day trade) from starving on upkeep. |
| `tournaments MAX_ARENA_FEE_BPS` | 2500 bps (25%) | 1000–1500 bps default arena cut | Keeps prize pools attractive without pulling excess coin into treasuries. |
| `enchanting ANVIL_LEVEL_UP_COIN_MULT` | 12 coin/level | 12–20 coin/level (tier-scaled) | Effective mid-to-late-game wallet sink once GOV_TAX_RATES is fixed. |
| `world_faucet_salvage daily mint` | 40–120 coin/event | Cap faucet minting to 80–120% of active player repair/postage spend | Prevents runaway supply inflation over multi-month servers. |
