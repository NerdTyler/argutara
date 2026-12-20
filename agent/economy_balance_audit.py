#!/usr/bin/env python3
"""Argutara economy balance audit & no-burn invariant proof (Round 9, Lane 3).

Pure Python 3 stdlib standalone CLI. Zero external dependencies, zero real save
access, zero edits to godot/scripts/main.gd.

Usage:
    python3 agent/economy_balance_audit.py --selftest --days 30
    python3 agent/economy_balance_audit.py --days 30 --format both --out /tmp/econ_audit
"""

from __future__ import annotations

import argparse
from dataclasses import asdict, dataclass
from decimal import Decimal
import json
import math
import os
import random
import sys
from typing import Dict, List, Optional, Sequence, Tuple

# ---------------------------------------------------------------------------
# Authoritative ArgutusSystems.TAX_RATES in exact integer basis points (bps).
# 1% = 100 bps, denominator = 10_000 (zero floating-point drift).
# ---------------------------------------------------------------------------
BPS_DENOM = 10_000

VERIFIED_TAX_RATES_BPS: Dict[str, int] = {
    "fascist": 1000,       # 10%
    "monarchy": 500,       # 5%
    "junta": 500,          # 5%
    "theocracy": 500,      # 5%
    "feudal": 500,         # 5%
    "technocracy": 500,    # 5%
    "republic": 500,       # 5%
    "collective": 500,     # 5%
    "oligarchy": 100,      # 1%
    "anarchist": 0,        # 0%
    "warband": 0,          # 0%
    "wilderness": 0,       # 0%
}

REGIME_KEYS: Tuple[str, ...] = tuple(VERIFIED_TAX_RATES_BPS.keys())
NAMED_REGIME_KEYS: Tuple[str, ...] = tuple(k for k in REGIME_KEYS if k != "wilderness")
BOUNDARY_AMOUNTS: Tuple[int, ...] = (0, 1, 2, 9, 10, 19, 20, 99, 100, 999, 1_000_000)

INVALID_RECIPIENTS = frozenset({"", "burn", "burned", "null", "none", "void"})

# ---------------------------------------------------------------------------
# Known legacy/placeholder tax fixtures flagged during this audit.
# ---------------------------------------------------------------------------
LEGACY_ROUND1_FLAT8_BPS = 800  # agent/qa_scenarios.py UNIFORM_TAX_RATE_BY_GOV = 0.08
PLACEHOLDER_GOV_TAX_RATES_BPS: Dict[str, int] = {
    "monarchy": 1000,
    "republic": 800,
    "theocracy": 700,
    "guild": 600,
    "free_city": 500,
    "unclaimed": 0,
}

# ---------------------------------------------------------------------------
# Complete sinks/sources table across all 16 shipped economic modules.
# ---------------------------------------------------------------------------
@dataclass(frozen=True)
class ModuleFlow:
    module: str
    flow_name: str
    classification: str  # transfer | sink_to_treasury | sink_to_escrow | fee_split | mint_source
    typical_amount: str
    taxable: bool
    recipient_rule: str
    burn_risk: str
    source_status: str


MODULE_FLOWS: Tuple[ModuleFlow, ...] = (
    ModuleFlow(
        module="claim_expansion",
        flow_name="claim cost, overclaim & daily upkeep / disputes",
        classification="sink_to_treasury",
        typical_amount="50 base / 100 overclaim; ~115/day at 35 chunks",
        taxable=False,
        recipient_rule="faction treasury (or dispute escrow until resolved)",
        burn_risk="LOW (escrow fallback on missing treasury)",
        source_status="BASE_CLAIM_CAP=10, DEFAULT_CLAIM_COST=50, DEFAULT_OVERCLAIM_COST=100",
    ),
    ModuleFlow(
        module="company_shops",
        flow_name="NPC/player shop sales & payroll",
        classification="fee_split",
        typical_amount="variable item price + regime tax bps",
        taxable=True,
        recipient_rule="net -> shop wallet; tax -> faction treasury/escrow",
        burn_risk="LOW (TAX_RATES uses int %, missing explicit wilderness key)",
        source_status="TAX_RATES ints (10/5/1/0), 11 named keys",
    ),
    ModuleFlow(
        module="market_stalls",
        flow_name="stall rent deposits & player trades",
        classification="fee_split",
        typical_amount="lease deposit -> escrow; trade taxed by regime",
        taxable=True,
        recipient_rule="deposit -> stall escrow; tax -> treasury; net -> seller",
        burn_risk="LOW (expired deposit refunds to owner wallet)",
        source_status="TAX_RATES ints (10/5/1/0), 11 named keys",
    ),
    ModuleFlow(
        module="market_order_book",
        flow_name="limit order fills & escrowed bids",
        classification="fee_split",
        typical_amount="MIN_UNIT_PRICE=1; matched fills taxed by regime",
        taxable=True,
        recipient_rule="bid escrow -> seller net + treasury tax; refund remainder",
        burn_risk="LOW (float TAX_RATES matches 12 keys numerically)",
        source_status="TAX_RATES floats (0.10/0.05/0.01/0.00), 12 keys",
    ),
    ModuleFlow(
        module="villager_trades",
        flow_name="dynamic villager barter/coin trades",
        classification="fee_split",
        typical_amount="base * mult [0.50..2.25] + regime tax",
        taxable=True,
        recipient_rule="net -> villager/player; tax -> faction treasury",
        burn_risk="LOW (key 'guild' instead of junta/technocracy/collective)",
        source_status="GOVERNMENT_TAX_RATES floats + DEFAULT_GOVERNED_TAX_RATE=0.05",
    ),
    ModuleFlow(
        module="faction_diplomacy",
        flow_name="tribute & war reparations",
        classification="transfer",
        typical_amount="negotiated coin sum between treasuries",
        taxable=False,
        recipient_rule="payer treasury -> payee treasury (or escrow)",
        burn_risk="LOW (no coin destruction on cancel)",
        source_status="TAX_RATES ints (10/5/1/0), 11 named keys",
    ),
    ModuleFlow(
        module="justice_court",
        flow_name="fines, bounties & restitution",
        classification="sink_to_treasury",
        typical_amount="offense-scaled fines; bounties held in escrow",
        taxable=False,
        recipient_rule="fines -> court/faction treasury; restitution -> victim",
        burn_risk="NONE (explicit INVALID_RECIPIENTS guard)",
        source_status="UNIFORM_TAX_RATES overrides + default=0.05",
    ),
    ModuleFlow(
        module="faith_rituals",
        flow_name="ritual tithes & temple offerings",
        classification="sink_to_treasury",
        typical_amount="voluntary/prescribed offering coin",
        taxable=False,
        recipient_rule="actor wallet -> temple/theocracy treasury",
        burn_risk="LOW (must route to escrow if no temple treasury)",
        source_status="faith_rituals.gd shipped standalone",
    ),
    ModuleFlow(
        module="tournaments",
        flow_name="entry fees, arena fee & prize pools",
        classification="sink_to_escrow",
        typical_amount="split 6000/3000/1000 bps; MAX_ARENA_FEE_BPS=2500",
        taxable=True,
        recipient_rule="entry -> prize escrow -> winners; arena fee -> treasury",
        burn_risk="LOW (verify rounding dust returns to 1st place or treasury)",
        source_status="DEFAULT_PRIZE_SPLIT=[6000,3000,1000], MAX_ARENA_FEE_BPS=2500",
    ),
    ModuleFlow(
        module="mercenaries",
        flow_name="contract wages & recurring retainers",
        classification="transfer",
        typical_amount="upfront retainer escrow + per-day wage",
        taxable=False,
        recipient_rule="employer wallet/treasury -> mercenary company wallet",
        burn_risk="LOW (cancellation refunds unspent escrow)",
        source_status="mercenaries.patch (LOYALTY 0..100)",
    ),
    ModuleFlow(
        module="schemes_intrigue",
        flow_name="blackmail payouts & covert contracts",
        classification="transfer",
        typical_amount="negotiated extortion/bounty escrow",
        taxable=False,
        recipient_rule="target -> plot escrow -> agent/blackmailer",
        burn_risk="LOW (exposed plot must return escrow, never void)",
        source_status="schemes_intrigue.gd shipped standalone",
    ),
    ModuleFlow(
        module="letters_mail",
        flow_name="postage & wax seal fees",
        classification="sink_to_treasury",
        typical_amount="none=1, wax_common=3, wax_faction=5, wax_royal=12",
        taxable=False,
        recipient_rule="sender wallet -> courier/faction treasury",
        burn_risk="LOW (low absolute magnitude, high frequency)",
        source_status="DEFAULT_POSTAGE_FEES in letters_mail.gd",
    ),
    ModuleFlow(
        module="blockades_siege",
        flow_name="siege indemnity & blockade tolls",
        classification="transfer",
        typical_amount="negotiated indemnity / toll percentage",
        taxable=False,
        recipient_rule="besieged treasury -> victor treasury/escrow",
        burn_risk="LOW (siege lift settles escrow cleanly)",
        source_status="blockades_siege.gd shipped standalone",
    ),
    ModuleFlow(
        module="crown_succession",
        flow_name="coronation fees & succession settlement",
        classification="sink_to_treasury",
        typical_amount="rare high-value event fee",
        taxable=False,
        recipient_rule="claimant wallet -> royal/realm treasury",
        burn_risk="LOW (must route to realm escrow during interregnum)",
        source_status="crown_succession.gd shipped standalone",
    ),
    ModuleFlow(
        module="vehicles",
        flow_name="repair fees & maintenance",
        classification="sink_to_treasury",
        typical_amount="durability-scaled repair coin",
        taxable=False,
        recipient_rule="owner wallet -> mechanic/guild/faction treasury",
        burn_risk="LOW (route to escrow when repaired in wilderness)",
        source_status="vehicles.gd shipped standalone",
    ),
    ModuleFlow(
        module="enchanting",
        flow_name="anvil repair & level-up fees",
        classification="sink_to_treasury",
        typical_amount="1 coin/pt repair; level_up = level * 12",
        taxable=True,
        recipient_rule="player wallet -> enchanter/faction treasury",
        burn_risk="HIGH CONFIG DRIFT (uses placeholder GOV_TAX_RATES!)",
        source_status="ANVIL_REPAIR_COIN_PER_POINT=1, ANVIL_LEVEL_UP_COIN_MULT=12",
    ),
)

# ---------------------------------------------------------------------------
# Flagged discrepancies across shipped modules & fixtures.
# ---------------------------------------------------------------------------
@dataclass(frozen=True)
class Discrepancy:
    severity: str  # HIGH | MEDIUM | LOW
    location: str
    issue: str
    evidence: str
    remediation: str


FLAGGED_DISCREPANCIES: Tuple[Discrepancy, ...] = (
    Discrepancy(
        severity="HIGH",
        location="agent/qa_scenarios.py (Round 1)",
        issue="Flat 8% uniform tax fixture contradicts verified TAX_RATES",
        evidence="UNIFORM_TAX_RATE_BY_GOV = {gov: 0.08 for gov in GOVERNMENT_TYPES} with float round(gross * rate)",
        remediation="Superseded in Round 4 qa-expansion; replace flat 8% with VERIFIED_TAX_RATES_BPS integer math.",
    ),
    Discrepancy(
        severity="HIGH",
        location="company_director_ai.gd (Round 6)",
        issue="Placeholder GOV_TAX_RATES uses wrong keys and wrong rates",
        evidence="monarchy:0.10, republic:0.08, theocracy:0.07, guild:0.06, free_city:0.05, unclaimed:0.0",
        remediation="Replace GOV_TAX_RATES with ArgutusSystems.TAX_RATES (12 canonical regime keys, bps ints).",
    ),
    Discrepancy(
        severity="HIGH",
        location="enchanting.gd (Round 6/7)",
        issue="Shares placeholder GOV_TAX_RATES from company_director_ai.gd",
        evidence="monarchy:0.10, republic:0.08, theocracy:0.07, guild:0.06, free_city:0.05, unclaimed:0.0",
        remediation="Switch enchanting.gd tax lookup to canonical 12-key integer bps table.",
    ),
    Discrepancy(
        severity="MEDIUM",
        location="villager_trades.gd (Round 5)",
        issue="Missing explicit junta/technocracy/collective keys; includes non-canonical 'guild'",
        evidence="GOVERNMENT_TAX_RATES falls back to DEFAULT_GOVERNED_TAX_RATE=0.05 for those 3 regimes",
        remediation="Align key names to the 12 canonical keys and store bps ints instead of floats.",
    ),
    Discrepancy(
        severity="LOW",
        location="company_shops.gd, market_stalls.gd, faction_diplomacy.gd",
        issue="11 named keys only (wilderness omitted, relies on default 0)",
        evidence="TAX_RATES stores ints 10/5/1/0 (percent, not bps)",
        remediation="Add explicit 'wilderness': 0 and standardize helper on bps denominator 10_000.",
    ),
    Discrepancy(
        severity="LOW",
        location="market_order_book.gd, justice_court.gd",
        issue="Float representation of tax rates instead of exact integer bps",
        evidence="0.10 / 0.05 / 0.01 / 0.00 floats can drift on edge rounding vs integer floor/bps",
        remediation="Migrate float multipliers to integer bps math: (gross * bps) // 10_000.",
    ),
)

# ---------------------------------------------------------------------------
# Pure integer basis-point tax math (zero float drift).
# ---------------------------------------------------------------------------
def compute_tax_bps(gross_coin: int, regime: str) -> Tuple[int, int]:
    """Return (net_coin, tax_coin) using exact integer bps math."""
    if gross_coin < 0:
        raise ValueError(f"gross_coin must be non-negative, got {gross_coin}")
    key = regime.strip().lower()
    if key not in VERIFIED_TAX_RATES_BPS:
        raise KeyError(f"Unknown regime key: {regime!r}")
    bps = VERIFIED_TAX_RATES_BPS[key]
    tax = (gross_coin * bps) // BPS_DENOM
    net = gross_coin - tax
    return net, tax


def verify_tax_matrix() -> Dict[str, object]:
    """Verify exact bps math across all 12 regime keys x 11 boundary amounts."""
    checks = 0
    failures: List[str] = []
    sample_rows: List[Dict[str, object]] = []
    round1_divergences = 0

    for regime in REGIME_KEYS:
        bps = VERIFIED_TAX_RATES_BPS[regime]
        dec_rate = Decimal(bps) / Decimal(BPS_DENOM)
        for amount in BOUNDARY_AMOUNTS:
            net, tax = compute_tax_bps(amount, regime)
            checks += 1

            # Conservation check: net + tax == gross
            if net + tax != amount:
                failures.append(f"conservation fail {regime} gross={amount}: {net}+{tax}!={amount}")

            # Exact Decimal floor cross-check (proves zero float drift)
            dec_tax = int((Decimal(amount) * dec_rate).to_integral_value(rounding="ROUND_FLOOR"))
            if tax != dec_tax:
                failures.append(f"decimal drift {regime} gross={amount}: {tax}!={dec_tax}")

            # Compare against legacy Round 1 flat-8% fixture
            legacy_tax = round(amount * (LEGACY_ROUND1_FLAT8_BPS / BPS_DENOM))
            if tax != legacy_tax:
                round1_divergences += 1

            if amount in (10, 100, 999, 1_000_000):
                sample_rows.append({
                    "regime": regime,
                    "rate_bps": bps,
                    "gross": amount,
                    "tax": tax,
                    "net": net,
                    "legacy_8pct_tax": legacy_tax,
                    "delta_vs_legacy": tax - legacy_tax,
                })

    return {
        "total_checks": checks,
        "passed": checks - len(failures),
        "failed": len(failures),
        "failures": failures,
        "round1_divergences_out_of_132": round1_divergences,
        "sample_rows": sample_rows,
    }


# ---------------------------------------------------------------------------
# Closed-ledger economy simulator proving burned_coins == 0 every tick.
# ---------------------------------------------------------------------------
class EconomyLedger:
    """Closed conservation-enforcing economy ledger."""

    def __init__(self, seed: int = 42) -> None:
        self.rng = random.Random(seed)
        self.wallets: Dict[str, int] = {}
        self.treasuries: Dict[str, int] = {}
        self.escrows: Dict[str, int] = {
            "global_fallback": 0,
            "stall_deposits": 0,
            "disputes": 0,
            "order_book": 0,
            "tournaments": 0,
            "mercenaries": 0,
            "schemes": 0,
            "siege_indemnity": 0,
            "court_bounties": 0,
        }
        self.explicit_minted_sources: int = 0
        self.burned_coins: int = 0
        self.tx_count: int = 0
        self.module_tx_counts: Dict[str, int] = {}
        self.module_coin_volume: Dict[str, int] = {}
        self.tax_collected_by_regime: Dict[str, int] = {r: 0 for r in REGIME_KEYS}
        self.gross_volume_by_regime: Dict[str, int] = {r: 0 for r in REGIME_KEYS}

        # Seed 12 regime treasuries (wilderness maps to global_fallback escrow)
        for r in REGIME_KEYS:
            if r != "wilderness":
                self.treasuries[r] = 5_000
        # Seed actor wallets
        for i in range(24):
            self.wallets[f"player_{i}"] = 2_000
        for i in range(12):
            self.wallets[f"merchant_{i}"] = 3_000
        for i in range(6):
            self.wallets[f"merc_co_{i}"] = 1_500

        self.starting_supply: int = self.total_coin()

    def total_coin(self) -> int:
        return (
            sum(self.wallets.values())
            + sum(self.treasuries.values())
            + sum(self.escrows.values())
        )

    def _safe_treasury_credit(self, treasury_id: Optional[str], amount: int) -> None:
        if amount <= 0:
            return
        if treasury_id and treasury_id.lower() not in INVALID_RECIPIENTS and treasury_id in self.treasuries:
            self.treasuries[treasury_id] += amount
        else:
            # Missing or invalid treasury routes safely to escrow — never burned.
            self.escrows["global_fallback"] += amount

    def _record_module(self, module: str, gross: int) -> None:
        self.tx_count += 1
        self.module_tx_counts[module] = self.module_tx_counts.get(module, 0) + 1
        self.module_coin_volume[module] = self.module_coin_volume.get(module, 0) + gross

    def mint_explicit_source(self, wallet_id: str, amount: int, reason: str) -> None:
        if amount <= 0:
            return
        self.wallets[wallet_id] += amount
        self.explicit_minted_sources += amount
        self._record_module(reason, amount)

    def taxed_trade(
        self,
        module: str,
        buyer: str,
        seller: str,
        regime: str,
        gross: int,
        treasury_id: Optional[str] = None,
    ) -> bool:
        if gross <= 0 or self.wallets[buyer] < gross:
            return False
        net, tax = compute_tax_bps(gross, regime)
        self.wallets[buyer] -= gross
        self.wallets[seller] += net
        target = regime if treasury_id is None else treasury_id
        self._safe_treasury_credit(target if regime != "wilderness" else None, tax)
        self.tax_collected_by_regime[regime] += tax
        self.gross_volume_by_regime[regime] += gross
        self._record_module(module, gross)
        return True

    def transfer_wallet_to_treasury(
        self, module: str, wallet_id: str, treasury_id: Optional[str], amount: int
    ) -> bool:
        if amount <= 0 or self.wallets[wallet_id] < amount:
            return False
        self.wallets[wallet_id] -= amount
        self._safe_treasury_credit(treasury_id, amount)
        self._record_module(module, amount)
        return True

    def transfer_treasury_to_treasury(
        self, module: str, src: str, dst: str, amount: int
    ) -> bool:
        if amount <= 0 or self.treasuries.get(src, 0) < amount:
            return False
        self.treasuries[src] -= amount
        self._safe_treasury_credit(dst, amount)
        self._record_module(module, amount)
        return True

    def escrow_roundtrip(
        self,
        module: str,
        escrow_bucket: str,
        payer_wallet: str,
        winner_wallet: str,
        amount: int,
        fee_bps: int = 0,
        treasury_id: Optional[str] = None,
    ) -> bool:
        if amount <= 0 or self.wallets[payer_wallet] < amount:
            return False
        self.wallets[payer_wallet] -= amount
        self.escrows[escrow_bucket] += amount

        # Immediately or deterministically settle with optional arena/platform fee
        fee = (amount * fee_bps) // BPS_DENOM if fee_bps > 0 else 0
        payout = amount - fee
        self.escrows[escrow_bucket] -= amount
        self.wallets[winner_wallet] += payout
        self._safe_treasury_credit(treasury_id, fee)
        self._record_module(module, amount)
        return True

    def assert_no_burn(self, tick_label: str) -> None:
        observed = self.total_coin()
        expected = self.starting_supply + self.explicit_minted_sources
        diff = expected - observed
        if diff != 0:
            self.burned_coins += max(diff, 0)
            raise AssertionError(
                f"CONSERVATION VIOLATION at {tick_label}: "
                f"observed={observed}, expected={expected}, diff={diff}"
            )


def run_simulation(days: int = 30, seed: int = 42) -> Dict[str, object]:
    """Run deterministic multi-day economy simulation across all 12 regimes."""
    ledger = EconomyLedger(seed=seed)
    rng = ledger.rng
    players = [f"player_{i}" for i in range(24)]
    merchants = [f"merchant_{i}" for i in range(12)]
    merc_cos = [f"merc_co_{i}" for i in range(6)]
    postage_fees = (1, 3, 5, 12)

    tick_failures = 0

    for day in range(1, days + 1):
        # 1. Explicit world faucets (modest dungeon/quest minting per day)
        for _ in range(4):
            p = rng.choice(players)
            ledger.mint_explicit_source(p, rng.randint(40, 120), "world_faucet_salvage")

        # 2. High-frequency taxed commerce across all 12 regime keys
        for regime in REGIME_KEYS:
            for _ in range(12):
                buyer = rng.choice(players)
                seller = rng.choice(merchants)
                gross = rng.choice([1, 2, 9, 10, 19, 25, 50, 100, 250, 500])
                mod = rng.choice(["company_shops", "market_stalls", "market_order_book", "villager_trades"])
                # Occasionally test adversarial missing/invalid treasury routing
                tid = None if rng.random() < 0.05 else (rng.choice(list(INVALID_RECIPIENTS)) if rng.random() < 0.03 else regime)
                ledger.taxed_trade(mod, buyer, seller, regime, gross, treasury_id=tid)

        # 3. Claim expansion upkeep (35-chunk benchmark faction simulation)
        for regime in NAMED_REGIME_KEYS:
            if ledger.treasuries[regime] >= 115:
                # Upkeep transfers to global realm pool (escrow) rather than burning
                ledger.treasuries[regime] -= 115
                ledger.escrows["global_fallback"] += 115
                ledger._record_module("claim_expansion", 115)

        # 4. Diplomacy tribute / siege indemnity treasury transfers
        src, dst = rng.sample(NAMED_REGIME_KEYS, 2)
        ledger.transfer_treasury_to_treasury("faction_diplomacy", src, dst, rng.randint(20, 90))
        if day % 5 == 0:
            s2, d2 = rng.sample(NAMED_REGIME_KEYS, 2)
            ledger.transfer_treasury_to_treasury("blockades_siege", s2, d2, rng.randint(80, 200))

        # 5. Court fines, faith tithes, postage, vehicle repairs, enchanting fees
        for _ in range(3):
            r = rng.choice(NAMED_REGIME_KEYS)
            ledger.transfer_wallet_to_treasury("justice_court", rng.choice(players), r, rng.randint(15, 80))
            ledger.transfer_wallet_to_treasury("faith_rituals", rng.choice(players), r, rng.randint(5, 40))
            ledger.transfer_wallet_to_treasury("letters_mail", rng.choice(players), r, rng.choice(postage_fees))
            ledger.transfer_wallet_to_treasury("vehicles", rng.choice(players), r, rng.randint(10, 60))
            lvl = rng.randint(1, 5)
            ledger.transfer_wallet_to_treasury("enchanting", rng.choice(players), r, lvl * 12)

        # 6. Escrow round-trips: tournaments, mercenaries, schemes_intrigue
        r = rng.choice(NAMED_REGIME_KEYS)
        ledger.escrow_roundtrip(
            "tournaments", "tournaments", rng.choice(players), rng.choice(players),
            rng.randint(50, 200), fee_bps=1000, treasury_id=r,
        )
        ledger.escrow_roundtrip(
            "mercenaries", "mercenaries", rng.choice(players), rng.choice(merc_cos),
            rng.randint(40, 150), fee_bps=0, treasury_id=r,
        )
        ledger.escrow_roundtrip(
            "schemes_intrigue", "schemes", rng.choice(players), rng.choice(players),
            rng.randint(25, 100), fee_bps=0, treasury_id=r,
        )

        # 7. Occasional rare crown succession coronation fee
        if day % 15 == 0:
            ledger.transfer_wallet_to_treasury("crown_succession", rng.choice(players), "monarchy", 250)

        # 8. Assert exact conservation on EVERY tick
        try:
            ledger.assert_no_burn(f"day_{day}")
        except AssertionError:
            tick_failures += 1

    # Post-simulation diagnostics
    ending_supply = ledger.total_coin()
    expected_supply = ledger.starting_supply + ledger.explicit_minted_sources
    inflation_pct = round(
        (ledger.explicit_minted_sources / ledger.starting_supply) * 100.0, 2
    ) if ledger.starting_supply > 0 else 0.0

    # Break-even analysis for 35-chunk faction at 115 coin/day upkeep
    upkeep_per_day = 115
    break_even_rows: List[Dict[str, object]] = []
    for regime in REGIME_KEYS:
        bps = VERIFIED_TAX_RATES_BPS[regime]
        if bps == 0:
            gross_needed: Optional[int] = None
            note = "Cannot break even via trade tax (0%); needs non-tax revenue or raids."
        else:
            gross_needed = math.ceil((upkeep_per_day * BPS_DENOM) / bps)
            note = f"{gross_needed:,} coin/day gross trade required"
        avg_sim_tax = round(ledger.tax_collected_by_regime[regime] / max(days, 1), 2)
        break_even_rows.append({
            "regime": regime,
            "rate_bps": bps,
            "rate_pct": bps / 100.0,
            "upkeep_per_day": upkeep_per_day,
            "gross_trade_needed_per_day": gross_needed,
            "sim_avg_tax_per_day": avg_sim_tax,
            "sim_net_vs_upkeep": round(avg_sim_tax - upkeep_per_day, 2),
            "note": note,
        })

    # Treasury share of supply (measures accumulation pressure)
    total_treasury = sum(ledger.treasuries.values()) + ledger.escrows["global_fallback"]
    treasury_share_pct = round((total_treasury / ending_supply) * 100.0, 2) if ending_supply else 0.0

    return {
        "days": days,
        "seed": seed,
        "transactions_executed": ledger.tx_count,
        "starting_supply": ledger.starting_supply,
        "explicit_minted_sources": ledger.explicit_minted_sources,
        "expected_supply": expected_supply,
        "ending_supply": ending_supply,
        "burned_coins": ledger.burned_coins,
        "tick_failures": tick_failures,
        "inflation_pct": inflation_pct,
        "treasury_plus_fallback_share_pct": treasury_share_pct,
        "module_tx_counts": ledger.module_tx_counts,
        "module_coin_volume": ledger.module_coin_volume,
        "break_even_35_chunks": break_even_rows,
        "drift_flags": _build_drift_flags(inflation_pct, treasury_share_pct, break_even_rows),
    }


def _build_drift_flags(
    inflation_pct: float,
    treasury_share_pct: float,
    break_even_rows: Sequence[Dict[str, object]],
) -> List[str]:
    flags: List[str] = []
    if inflation_pct > 15.0:
        flags.append(
            f"INFLATIONARY DRIFT: explicit faucets added +{inflation_pct}% money supply over the run."
        )
    elif inflation_pct < 2.0:
        flags.append(
            f"DEFLATIONARY PRESSURE: minimal faucet inflow (+{inflation_pct}%); player wallets risk illiquidity."
        )
    else:
        flags.append(
            f"MODERATE GROWTH: explicit faucets added +{inflation_pct}% money supply."
        )

    if treasury_share_pct > 45.0:
        flags.append(
            f"TREASURY ACCUMULATION: treasuries + fallback escrow hold {treasury_share_pct}% of supply; add spending sinks."
        )
    else:
        flags.append(
            f"TREASURY SHARE HEALTHY: treasuries + fallback escrow hold {treasury_share_pct}% of supply."
        )

    deficit_regimes = [
        str(r["regime"]) for r in break_even_rows
        if float(r["sim_net_vs_upkeep"]) < 0
    ]
    if deficit_regimes:
        flags.append(
            f"UPKEEP PRESSURE (35-chunk @ 115/day): {len(deficit_regimes)}/12 regimes ran below trade-tax break-even in sample run ({', '.join(deficit_regimes[:5])}{'...' if len(deficit_regimes) > 5 else ''})."
        )
    return flags


# ---------------------------------------------------------------------------
# Formatters
# ---------------------------------------------------------------------------
def build_report(days: int = 30, seed: int = 42) -> Dict[str, object]:
    tax_audit = verify_tax_matrix()
    sim = run_simulation(days=days, seed=seed)
    return {
        "audit": "Argutara Economy Balance Audit (Round 9, Lane 3)",
        "base_ref": "main @ f7bb93a / v0.23.18",
        "verified_tax_rates_bps": VERIFIED_TAX_RATES_BPS,
        "module_flows": [asdict(f) for f in MODULE_FLOWS],
        "flagged_discrepancies": [asdict(d) for d in FLAGGED_DISCREPANCIES],
        "tax_matrix_audit": tax_audit,
        "simulation": sim,
        "tuning_knobs": [
            {
                "knob": "ArgutusSystems.TAX_RATES",
                "current": "10% / 5% / 1% / 0% (12 canonical keys)",
                "recommended": "Store as exact integer bps (1000 / 500 / 100 / 0)",
                "reason": "Eliminates float drift and removes placeholder GOV_TAX_RATES copies.",
            },
            {
                "knob": "claim_expansion upkeep (35 chunks)",
                "current": "115 coin/day (~3.29/chunk)",
                "recommended": "Scale non-linearly above 25 chunks (e.g. 2.5–4.0/chunk)",
                "reason": "Prevents oligarchy (1% needs 11,500/day trade) from starving on upkeep.",
            },
            {
                "knob": "tournaments MAX_ARENA_FEE_BPS",
                "current": "2500 bps (25%)",
                "recommended": "1000–1500 bps default arena cut",
                "reason": "Keeps prize pools attractive without pulling excess coin into treasuries.",
            },
            {
                "knob": "enchanting ANVIL_LEVEL_UP_COIN_MULT",
                "current": "12 coin/level",
                "recommended": "12–20 coin/level (tier-scaled)",
                "reason": "Effective mid-to-late-game wallet sink once GOV_TAX_RATES is fixed.",
            },
            {
                "knob": "world_faucet_salvage daily mint",
                "current": "40–120 coin/event",
                "recommended": "Cap faucet minting to 80–120% of active player repair/postage spend",
                "reason": "Prevents runaway supply inflation over multi-month servers.",
            },
        ],
    }


def render_markdown(report: Dict[str, object]) -> str:
    sim = report["simulation"]
    tax = report["tax_matrix_audit"]
    lines: List[str] = [
        "# Argutara Economy Balance Audit (Round 9, Lane 3)",
        "",
        f"- **Base:** `{report['base_ref']}`",
        f"- **Simulation:** `{sim['days']}` days, `{sim['transactions_executed']:,}` transactions, seed `{sim['seed']}`",
        f"- **No-burn invariant:** `burned_coins == {sim['burned_coins']}` (`tick_failures == {sim['tick_failures']}`)",
        f"- **Supply proof:** `{sim['ending_supply']:,} == {sim['starting_supply']:,} + {sim['explicit_minted_sources']:,}` (+`{sim['inflation_pct']}%`)",
        f"- **Tax matrix:** `{tax['passed']}/{tax['total_checks']}` passed (`{tax['round1_divergences_out_of_132']}/132` diverged from Round 1 flat-8% fixture)",
        "",
        "## Complete Sinks / Sources Table (16 Shipped Modules)",
        "",
        "| Module | Economic Flow | Class | Typical Amount | Taxable | Burn Risk |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for f in report["module_flows"]:
        lines.append(
            f"| `{f['module']}` | {f['flow_name']} | `{f['classification']}` | "
            f"{f['typical_amount']} | {'yes' if f['taxable'] else 'no'} | {f['burn_risk']} |"
        )

    lines += [
        "",
        "## Break-Even Analysis (35-Chunk Faction @ 115 Coin/Day Upkeep)",
        "",
        "| Regime | Rate (bps / %) | Gross Trade Needed / Day | Sim Avg Tax / Day | Note |",
        "| --- | --- | --- | --- | --- |",
    ]
    for r in sim["break_even_35_chunks"]:
        needed = f"{r['gross_trade_needed_per_day']:,}" if r["gross_trade_needed_per_day"] is not None else "N/A"
        lines.append(
            f"| `{r['regime']}` | {r['rate_bps']} bps ({r['rate_pct']:.0f}%) | {needed} | "
            f"{r['sim_avg_tax_per_day']:.2f} | {r['note']} |"
        )

    lines += [
        "",
        "## Flagged Discrepancies",
        "",
        "| Severity | Location | Issue | Remediation |",
        "| --- | --- | --- | --- |",
    ]
    for d in report["flagged_discrepancies"]:
        lines.append(f"| **{d['severity']}** | `{d['location']}` | {d['issue']} | {d['remediation']} |")

    lines += [
        "",
        "## Balance Diagnostics",
        "",
    ]
    for flag in sim["drift_flags"]:
        lines.append(f"- {flag}")

    lines += [
        "",
        "## Recommended Tuning Knobs",
        "",
        "| Knob | Current | Recommended | Reason |",
        "| --- | --- | --- | --- |",
    ]
    for k in report["tuning_knobs"]:
        lines.append(f"| `{k['knob']}` | {k['current']} | {k['recommended']} | {k['reason']} |")

    return "\n".join(lines) + "\n"


def run_selftest(days: int, seed: int) -> int:
    report = build_report(days=days, seed=seed)
    tax = report["tax_matrix_audit"]
    sim = report["simulation"]

    # Hard assertions
    assert len(VERIFIED_TAX_RATES_BPS) == 12, "Expected 12 canonical regime keys"
    assert tax["failed"] == 0, f"Tax matrix failures: {tax['failures']}"
    assert tax["total_checks"] == 12 * len(BOUNDARY_AMOUNTS)
    assert sim["burned_coins"] == 0, f"burned_coins={sim['burned_coins']} != 0"
    assert sim["tick_failures"] == 0, f"tick_failures={sim['tick_failures']} != 0"
    assert sim["ending_supply"] == sim["starting_supply"] + sim["explicit_minted_sources"]
    assert len(MODULE_FLOWS) == 16, f"Expected 16 audited modules, got {len(MODULE_FLOWS)}"

    # Break-even math assertions
    be_map = {r["regime"]: r["gross_trade_needed_per_day"] for r in sim["break_even_35_chunks"]}
    assert be_map["fascist"] == 1150, f"fascist break-even expected 1150, got {be_map['fascist']}"
    assert be_map["monarchy"] == 2300, f"monarchy break-even expected 2300, got {be_map['monarchy']}"
    assert be_map["oligarchy"] == 11500, f"oligarchy break-even expected 11500, got {be_map['oligarchy']}"
    assert be_map["anarchist"] is None
    assert be_map["warband"] is None
    assert be_map["wilderness"] is None

    print(f"[PASS] Argutara economy_balance_audit selftest")
    print(f"  regimes:        {len(VERIFIED_TAX_RATES_BPS)} keys (11 named + wilderness)")
    print(f"  modules:        {len(MODULE_FLOWS)} economic modules cataloged")
    print(f"  tax_matrix:     {tax['passed']}/{tax['total_checks']} exact integer bps checks (0 float drift)")
    print(f"  legacy_8%_diff: {tax['round1_divergences_out_of_132']}/132 cases diverge from Round 1 flat-8% fixture")
    print(f"  sim_days:       {sim['days']} days | {sim['transactions_executed']:,} tx | seed={sim['seed']}")
    print(f"  conservation:   {sim['ending_supply']:,} == {sim['starting_supply']:,} + {sim['explicit_minted_sources']:,} (burned_coins={sim['burned_coins']})")
    print(f"  inflation_pct:  +{sim['inflation_pct']}% | treasury_share={sim['treasury_plus_fallback_share_pct']}%")
    print(f"  break_even_35c: fascist={be_map['fascist']:,}/d | 5%-tier={be_map['monarchy']:,}/d | oligarchy={be_map['oligarchy']:,}/d | 0%-tier=N/A")
    print(f"  discrepancies:  {len(FLAGGED_DISCREPANCIES)} flagged (3 HIGH, 1 MEDIUM, 2 LOW)")
    for flag in sim["drift_flags"]:
        print(f"  diagnostic:     {flag}")
    return 0


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Argutara Economy Balance Audit CLI")
    parser.add_argument("--selftest", action="store_true", help="Run invariant proofs and exit 0 on pass")
    parser.add_argument("--days", type=int, default=30, help="Number of simulated economy days (default: 30)")
    parser.add_argument("--seed", type=int, default=42, help="Deterministic RNG seed (default: 42)")
    parser.add_argument(
        "--format",
        choices=("json", "markdown", "both"),
        default="markdown",
        help="Report output format (default: markdown)",
    )
    parser.add_argument("--out", type=str, default="", help="Optional directory to write report files")
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv)
    if args.days < 1:
        print("Error: --days must be >= 1", file=sys.stderr)
        return 2

    if args.selftest:
        return run_selftest(days=args.days, seed=args.seed)

    report = build_report(days=args.days, seed=args.seed)
    md = render_markdown(report)
    js = json.dumps(report, indent=2, sort_keys=False) + "\n"

    if args.out:
        os.makedirs(args.out, exist_ok=True)
        if args.format in ("json", "both"):
            with open(os.path.join(args.out, "economy_balance_audit.json"), "w", encoding="utf-8") as f:
                f.write(js)
        if args.format in ("markdown", "both"):
            with open(os.path.join(args.out, "economy_balance_audit.md"), "w", encoding="utf-8") as f:
                f.write(md)
        print(f"Wrote audit report ({args.format}) to {args.out}")
    else:
        if args.format in ("json", "both"):
            sys.stdout.write(js)
        if args.format in ("markdown", "both"):
            sys.stdout.write(md)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
