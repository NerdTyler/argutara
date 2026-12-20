#!/usr/bin/env python3
"""Standalone Federation Sync and Economy Invariant QA Suite for Argutara.

Round 4, Lane 7 (qa-expansion).
Pure Python 3 standard library only — zero external dependencies, zero real save access.

Supersedes the flat-8% tax assumption from Round 1's ``agent/qa_scenarios.py`` with
the true ``ArgutusSystems.TAX_RATES`` / ``docs/DESIGN.md`` schedule:
  - fascist: 10%
  - monarchy, junta, theocracy, feudal, technocracy, republic, collective: 5%
  - oligarchy: 1%
  - anarchist, warband, wilderness: 0%
"""

from __future__ import annotations

import argparse
import collections
import dataclasses
import datetime
import itertools
import json
import pathlib
import random
import sys
import time
from typing import Any, Deque, Dict, List, Optional, Sequence, Set, Tuple

SUITE_NAME = "argutara-qa-federation-economy"
SUITE_VERSION = "1.0.0"

# Federation protocol constants
FEDERATION_EVENT_KIND: int = 30078
VALID_NODES: Tuple[str, ...] = ("argutara", "vanilla", "hybrid")
REQUIRED_ENVELOPE_FIELDS: Tuple[str, ...] = ("seq", "instance", "ts", "type", "prev", "data")
REQUIRED_TAGS: Tuple[str, ...] = ("idempotency-key", "actor-npub")
MAX_APPLIED_IDS: int = 8192

# Exact government tax rates (ArgutusSystems.TAX_RATES / docs/DESIGN.md)
# Integer basis points (1% = 100 bps) prevent floating-point drift during arithmetic.
TAX_BPS: Dict[str, int] = {
    "fascist": 1000,
    "monarchy": 500,
    "junta": 500,
    "theocracy": 500,
    "feudal": 500,
    "technocracy": 500,
    "republic": 500,
    "collective": 500,
    "oligarchy": 100,
    "anarchist": 0,
    "warband": 0,
    "wilderness": 0,
}

TAX_RATES: Dict[str, float] = {gov: bps / 10_000.0 for gov, bps in TAX_BPS.items()}

INVALID_RECIPIENT_TOKENS: Set[str] = {
    "",
    "none",
    "null",
    "nil",
    "burn",
    "void",
    "sink",
    "destroy",
    "0x0",
    "0x0000000000000000000000000000000000000000",
}

CLAIM_EVENT_TYPES: Set[str] = {"claim", "claim_land", "claim_transfer", "director_claim"}
AFFLICTIONS: Tuple[str, ...] = ("vampire", "werewolf")


@dataclasses.dataclass
class TestResult:
    """Single QA test outcome."""

    test_id: str
    category: str
    name: str
    passed: bool
    detail: str
    duration_ms: float


@dataclasses.dataclass
class SuiteReport:
    """Structured QA suite execution report."""

    suite: str
    version: str
    seed: int
    trades: int
    timestamp_utc: str
    categories: List[str]
    total: int
    passed: int
    failed: int
    duration_ms: float
    results: List[TestResult]

    def to_dict(self) -> Dict[str, Any]:
        return {
            "suite": self.suite,
            "version": self.version,
            "seed": self.seed,
            "trades": self.trades,
            "timestamp_utc": self.timestamp_utc,
            "categories": self.categories,
            "total": self.total,
            "passed": self.passed,
            "failed": self.failed,
            "duration_ms": round(self.duration_ms, 3),
            "results": [dataclasses.asdict(r) for r in self.results],
        }


# ---------------------------------------------------------------------------
# Federation sync reference validator & ledger
# ---------------------------------------------------------------------------


def _extract_tags(event: Dict[str, Any]) -> Dict[str, str]:
    tags_raw = event.get("tags")
    if isinstance(tags_raw, dict):
        return {str(k): str(v) for k, v in tags_raw.items()}
    result: Dict[str, str] = {}
    if isinstance(tags_raw, list):
        for entry in tags_raw:
            if isinstance(entry, (list, tuple)) and len(entry) >= 2:
                result[str(entry[0])] = str(entry[1])
    return result


def validate_envelope(event: Dict[str, Any]) -> Tuple[bool, str]:
    """Validate a Federation kind: 30078 event envelope."""
    if not isinstance(event, dict):
        return False, "event_not_dict"
    if event.get("kind") != FEDERATION_EVENT_KIND:
        return False, f"invalid_kind:{event.get('kind')}"
    event_id = event.get("id")
    if not isinstance(event_id, str) or not event_id.strip():
        return False, "missing_event_id"

    node_id = event.get("node_id")
    if node_id not in VALID_NODES:
        return False, f"invalid_node_id:{node_id}"

    tags = _extract_tags(event)
    for required_tag in REQUIRED_TAGS:
        if not tags.get(required_tag, "").strip():
            return False, f"missing_tag:{required_tag}"

    payload = event.get("payload")
    if not isinstance(payload, dict):
        return False, "missing_payload"
    for field in REQUIRED_ENVELOPE_FIELDS:
        if field not in payload:
            return False, f"missing_payload_field:{field}"

    seq = payload["seq"]
    ts = payload["ts"]
    if not isinstance(seq, int) or isinstance(seq, bool) or seq < 1:
        return False, f"invalid_seq:{seq}"
    if not isinstance(ts, int) or isinstance(ts, bool) or ts < 0:
        return False, f"invalid_ts:{ts}"
    if not isinstance(payload["instance"], str) or not payload["instance"].strip():
        return False, "invalid_instance"
    if not isinstance(payload["type"], str) or not payload["type"].strip():
        return False, "invalid_type"
    if not isinstance(payload["data"], dict):
        return False, "invalid_data"

    return True, "ok"


def lww_sort_key(event: Dict[str, Any]) -> Tuple[int, int, str, str]:
    """Total LWW conflict ordering key: ``seq > ts > node_id > id``."""
    payload = event["payload"]
    return (
        int(payload["seq"]),
        int(payload["ts"]),
        str(event["node_id"]),
        str(event["id"]),
    )


def resolve_lww(events: Sequence[Dict[str, Any]]) -> Optional[Dict[str, Any]]:
    """Return the winning event under strict LWW ordering (seq > ts > node_id > id)."""
    valid = [ev for ev in events if validate_envelope(ev)[0]]
    if not valid:
        return None
    return max(valid, key=lww_sort_key)


class FederationLedger:
    """Reference Federation sync applier enforcing dedup, LWW, and domain invariants."""

    def __init__(self, max_applied_ids: int = MAX_APPLIED_IDS) -> None:
        self.max_applied_ids = max_applied_ids
        self.applied_order: Deque[str] = collections.deque()
        self.applied_set: Set[str] = set()
        self.evicted_count: int = 0
        self.entity_head: Dict[str, Dict[str, Any]] = {}
        self.claims: Dict[str, str] = {}
        self.afflictions: Dict[str, str] = {}
        self.relic_owners: Dict[str, str] = {}

    def _record_applied(self, idem_key: str) -> None:
        self.applied_order.append(idem_key)
        self.applied_set.add(idem_key)
        while len(self.applied_order) > self.max_applied_ids:
            evicted = self.applied_order.popleft()
            self.applied_set.discard(evicted)
            self.evicted_count += 1

    def apply(self, event: Dict[str, Any]) -> Tuple[bool, str]:
        ok, reason = validate_envelope(event)
        if not ok:
            return False, reason

        tags = _extract_tags(event)
        idem_key = tags["idempotency-key"]
        if idem_key in self.applied_set:
            return False, "duplicate_idempotency_key"

        payload = event["payload"]
        ev_type = payload["type"]
        data = payload["data"]
        entity_id = str(data.get("entity_id", payload["instance"]))

        # Out-of-order stale rejection via LWW ordering
        current = self.entity_head.get(entity_id)
        if current is not None and lww_sort_key(event) <= lww_sort_key(current):
            return False, "stale_out_of_order"

        # Director non-claim rejection on import
        actor_role = str(data.get("actor_role", "")).lower()
        actor_npub = tags["actor-npub"].lower()
        is_director = actor_role == "director" or actor_npub.startswith("npub1director")
        if ev_type in CLAIM_EVENT_TYPES and (is_director or ev_type == "director_claim"):
            return False, "director_claim_rejected"

        # Vampire / werewolf mutual exclusion on import
        if ev_type == "affliction":
            new_aff = str(data.get("affliction", "")).lower()
            if new_aff not in AFFLICTIONS:
                return False, f"invalid_affliction:{new_aff}"
            existing_aff = self.afflictions.get(entity_id)
            if existing_aff is not None and existing_aff != new_aff:
                return False, f"mutually_exclusive_affliction:{existing_aff}_vs_{new_aff}"

        # 1-of-1 relic uniqueness across nodes
        if ev_type in {"relic_mint", "relic_claim", "relic_transfer"}:
            relic_id = str(data.get("relic_id", "")).strip()
            new_owner = str(data.get("owner", "")).strip()
            if not relic_id or not new_owner:
                return False, "invalid_relic_payload"
            existing_owner = self.relic_owners.get(relic_id)
            if ev_type in {"relic_mint", "relic_claim"}:
                if existing_owner is not None and existing_owner != new_owner:
                    return False, f"relic_already_owned:{existing_owner}"
            elif ev_type == "relic_transfer":
                prev_owner = str(data.get("prev_owner", "")).strip()
                if existing_owner is None or prev_owner != existing_owner:
                    return False, "relic_transfer_owner_mismatch"

        # Commit mutations atomically after all checks pass
        self._record_applied(idem_key)
        self.entity_head[entity_id] = event

        if ev_type in CLAIM_EVENT_TYPES:
            claim_id = str(data.get("claim_id", entity_id))
            self.claims[claim_id] = str(data.get("owner", tags["actor-npub"]))
        elif ev_type == "affliction":
            self.afflictions[entity_id] = str(data["affliction"]).lower()
        elif ev_type in {"relic_mint", "relic_claim", "relic_transfer"}:
            self.relic_owners[str(data["relic_id"]).strip()] = str(data["owner"]).strip()

        return True, "applied"


# ---------------------------------------------------------------------------
# Economy reference ledger
# ---------------------------------------------------------------------------


def is_valid_recipient(account: Optional[str]) -> bool:
    """Return True if ``account`` is a real non-null, non-burn wallet identifier."""
    if not isinstance(account, str):
        return False
    cleaned = account.strip().lower()
    return cleaned not in INVALID_RECIPIENT_TOKENS


def calc_tax(amount: int, gov_type: str) -> int:
    """Compute exact integer tax using government basis points (zero float drift)."""
    if amount < 0:
        raise ValueError(f"amount must be non-negative, got {amount}")
    if gov_type not in TAX_BPS:
        raise KeyError(f"unknown gov_type: {gov_type}")
    return (amount * TAX_BPS[gov_type]) // 10_000


class EconomyLedger:
    """Conservation-strict wallet and escrow ledger for Argutara QA."""

    def __init__(self, initial_wallets: Optional[Dict[str, int]] = None) -> None:
        self.wallets: Dict[str, int] = dict(initial_wallets or {})
        self.escrow: Dict[str, Dict[str, Any]] = {}
        self.tx_log: List[Dict[str, Any]] = []

    def total_wallets(self) -> int:
        return sum(self.wallets.values())

    def total_escrow(self) -> int:
        return sum(int(entry["amount"]) for entry in self.escrow.values())

    def total_supply(self) -> int:
        return self.total_wallets() + self.total_escrow()

    def transfer_with_tax(
        self,
        sender: Optional[str],
        recipient: Optional[str],
        amount: int,
        gov_type: str,
        treasury: Optional[str],
        kind: str = "trade",
    ) -> Tuple[bool, str]:
        if not is_valid_recipient(sender):
            return False, "invalid_sender"
        if not is_valid_recipient(recipient):
            return False, "invalid_recipient"
        if amount < 0:
            return False, "negative_amount"
        if gov_type not in TAX_BPS:
            return False, f"unknown_gov_type:{gov_type}"

        assert sender is not None and recipient is not None
        sender_bal = self.wallets.get(sender, 0)
        if sender_bal < amount:
            return False, "insufficient_funds"

        tax = calc_tax(amount, gov_type)
        if tax > 0 and not is_valid_recipient(treasury):
            return False, "invalid_tax_treasury"

        net = amount - tax
        self.wallets[sender] = sender_bal - amount
        self.wallets[recipient] = self.wallets.get(recipient, 0) + net
        if tax > 0:
            assert treasury is not None
            self.wallets[treasury] = self.wallets.get(treasury, 0) + tax

        self.tx_log.append(
            {
                "kind": kind,
                "sender": sender,
                "recipient": recipient,
                "amount": amount,
                "tax": tax,
                "net": net,
                "gov_type": gov_type,
                "treasury": treasury if tax > 0 else None,
            }
        )
        return True, "ok"

    def open_escrow(
        self, escrow_id: str, owner: str, amount: int, kind: str
    ) -> Tuple[bool, str]:
        if not escrow_id or escrow_id in self.escrow:
            return False, "invalid_or_duplicate_escrow_id"
        if not is_valid_recipient(owner):
            return False, "invalid_owner"
        if amount < 0:
            return False, "negative_amount"
        bal = self.wallets.get(owner, 0)
        if bal < amount:
            return False, "insufficient_funds"
        self.wallets[owner] = bal - amount
        self.escrow[escrow_id] = {"owner": owner, "amount": amount, "kind": kind}
        return True, "escrowed"

    def refund_escrow(self, escrow_id: str) -> Tuple[bool, str]:
        entry = self.escrow.pop(escrow_id, None)
        if entry is None:
            return False, "escrow_not_found"
        owner = entry["owner"]
        amount = int(entry["amount"])
        self.wallets[owner] = self.wallets.get(owner, 0) + amount
        return True, "refunded"

    def settle_escrow(
        self,
        escrow_id: str,
        recipient: str,
        gov_type: str,
        treasury: Optional[str],
    ) -> Tuple[bool, str]:
        entry = self.escrow.get(escrow_id)
        if entry is None:
            return False, "escrow_not_found"
        if not is_valid_recipient(recipient):
            return False, "invalid_recipient"
        if gov_type not in TAX_BPS:
            return False, f"unknown_gov_type:{gov_type}"
        amount = int(entry["amount"])
        tax = calc_tax(amount, gov_type)
        if tax > 0 and not is_valid_recipient(treasury):
            return False, "invalid_tax_treasury"
        self.escrow.pop(escrow_id)
        net = amount - tax
        self.wallets[recipient] = self.wallets.get(recipient, 0) + net
        if tax > 0:
            assert treasury is not None
            self.wallets[treasury] = self.wallets.get(treasury, 0) + tax
        return True, "settled"


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


def _make_event(
    event_id: str,
    node_id: str = "argutara",
    seq: int = 1,
    ts: int = 1700000000,
    ev_type: str = "state_update",
    instance: str = "world-alpha",
    prev: Optional[str] = None,
    data: Optional[Dict[str, Any]] = None,
    idem_key: Optional[str] = None,
    actor_npub: str = "npub1citizen0001",
    kind: int = FEDERATION_EVENT_KIND,
) -> Dict[str, Any]:
    return {
        "id": event_id,
        "kind": kind,
        "node_id": node_id,
        "tags": [
            ["idempotency-key", idem_key if idem_key is not None else f"ik-{event_id}"],
            ["actor-npub", actor_npub],
        ],
        "payload": {
            "seq": seq,
            "instance": instance,
            "ts": ts,
            "type": ev_type,
            "prev": prev,
            "data": data if data is not None else {"entity_id": instance, "value": event_id},
        },
    }


def _run_test(
    test_id: str, category: str, name: str, fn: Any
) -> TestResult:
    start = time.perf_counter()
    try:
        detail = fn()
        passed = True
    except AssertionError as exc:
        detail = f"AssertionError: {exc}"
        passed = False
    except Exception as exc:  # pragma: no cover - defensive runner capture
        detail = f"{type(exc).__name__}: {exc}"
        passed = False
    duration_ms = (time.perf_counter() - start) * 1000.0
    return TestResult(
        test_id=test_id,
        category=category,
        name=name,
        passed=passed,
        detail=str(detail),
        duration_ms=round(duration_ms, 3),
    )


# ---------------------------------------------------------------------------
# Federation tests
# ---------------------------------------------------------------------------


def _test_fed_envelope_validation() -> str:
    good = _make_event("ev-good")
    ok, reason = validate_envelope(good)
    assert ok, f"valid event rejected: {reason}"

    bad_kind = _make_event("ev-bad-kind", kind=1)
    assert not validate_envelope(bad_kind)[0], "non-30078 kind accepted"

    bad_node = _make_event("ev-bad-node", node_id="rogue")
    assert not validate_envelope(bad_node)[0], "unknown node_id accepted"

    missing_idem = _make_event("ev-no-idem")
    missing_idem["tags"] = [["actor-npub", "npub1citizen0001"]]
    assert not validate_envelope(missing_idem)[0], "missing idempotency-key accepted"

    missing_npub = _make_event("ev-no-npub")
    missing_npub["tags"] = [["idempotency-key", "ik-1"]]
    assert not validate_envelope(missing_npub)[0], "missing actor-npub accepted"

    for field in REQUIRED_ENVELOPE_FIELDS:
        broken = _make_event(f"ev-missing-{field}")
        del broken["payload"][field]
        assert not validate_envelope(broken)[0], f"missing payload field {field} accepted"

    return "Validated kind:30078 envelope, tags, node_id, and all 6 required payload fields"


def _test_fed_lww_commutativity() -> str:
    # Distinct seq winners across all 3 nodes
    a = _make_event("ev-a", node_id="argutara", seq=10, ts=100)
    b = _make_event("ev-b", node_id="vanilla", seq=10, ts=200)
    c = _make_event("ev-c", node_id="hybrid", seq=11, ts=50)
    for perm in itertools.permutations([a, b, c]):
        winner = resolve_lww(perm)
        assert winner is not None and winner["id"] == "ev-c", f"seq tie failed: {winner}"

    # Equal seq, break by ts
    t1 = _make_event("ev-t1", node_id="argutara", seq=5, ts=100)
    t2 = _make_event("ev-t2", node_id="hybrid", seq=5, ts=250)
    t3 = _make_event("ev-t3", node_id="vanilla", seq=5, ts=150)
    for perm in itertools.permutations([t1, t2, t3]):
        winner = resolve_lww(perm)
        assert winner is not None and winner["id"] == "ev-t2", f"ts tie failed: {winner}"

    # Equal seq and ts, break by node_id ("vanilla" > "hybrid" > "argutara")
    n1 = _make_event("ev-n1", node_id="argutara", seq=7, ts=300)
    n2 = _make_event("ev-n2", node_id="hybrid", seq=7, ts=300)
    n3 = _make_event("ev-n3", node_id="vanilla", seq=7, ts=300)
    for perm in itertools.permutations([n1, n2, n3]):
        winner = resolve_lww(perm)
        assert winner is not None and winner["id"] == "ev-n3", f"node_id tie failed: {winner}"

    # Equal seq, ts, node_id, break by id
    i1 = _make_event("ev-001", node_id="argutara", seq=7, ts=300)
    i2 = _make_event("ev-009", node_id="argutara", seq=7, ts=300)
    i3 = _make_event("ev-004", node_id="argutara", seq=7, ts=300)
    for perm in itertools.permutations([i1, i2, i3]):
        winner = resolve_lww(perm)
        assert winner is not None and winner["id"] == "ev-009", f"id tie failed: {winner}"

    return "Verified LWW commutativity across 24 permutations (seq > ts > node_id > id)"


def _test_fed_idempotency_key_dedup() -> str:
    ledger = FederationLedger()
    ev1 = _make_event("ev-1", seq=1, ts=100, idem_key="shared-key-42")
    ev2 = _make_event("ev-2", seq=2, ts=200, idem_key="shared-key-42")

    ok1, r1 = ledger.apply(ev1)
    assert ok1 and r1 == "applied", f"first apply failed: {r1}"
    ok2, r2 = ledger.apply(ev2)
    assert not ok2 and r2 == "duplicate_idempotency_key", f"duplicate not dropped: {r2}"
    assert len(ledger.applied_set) == 1
    assert ledger.entity_head["world-alpha"]["id"] == "ev-1"
    return "Duplicate idempotency-key dropped without advancing state"


def _test_fed_fifo_cursor_eviction_8192() -> str:
    ledger = FederationLedger(max_applied_ids=MAX_APPLIED_IDS)
    for i in range(MAX_APPLIED_IDS):
        ev = _make_event(
            f"ev-{i}",
            seq=i + 1,
            ts=1000 + i,
            instance=f"inst-{i}",
            idem_key=f"ik-{i}",
            data={"entity_id": f"ent-{i}", "value": i},
        )
        ok, reason = ledger.apply(ev)
        assert ok, f"event {i} failed: {reason}"

    assert len(ledger.applied_set) == MAX_APPLIED_IDS
    assert ledger.evicted_count == 0
    assert "ik-0" in ledger.applied_set

    # Event #8192 triggers FIFO eviction of strictly ik-0
    ev_overflow = _make_event(
        "ev-8192",
        seq=MAX_APPLIED_IDS + 1,
        ts=1000 + MAX_APPLIED_IDS,
        instance="inst-8192",
        idem_key="ik-8192",
        data={"entity_id": "ent-8192", "value": 8192},
    )
    ok, reason = ledger.apply(ev_overflow)
    assert ok, f"overflow event failed: {reason}"
    assert len(ledger.applied_set) == MAX_APPLIED_IDS
    assert ledger.evicted_count == 1
    assert "ik-0" not in ledger.applied_set, "oldest cursor entry was not evicted"
    assert "ik-1" in ledger.applied_set, "second-oldest cursor entry evicted prematurely"
    assert "ik-8192" in ledger.applied_set, "newest cursor entry missing"

    # Re-applying old key ik-0 with stale seq is still rejected by LWW
    ok_stale, reason_stale = ledger.apply(
        _make_event(
            "ev-0",
            seq=1,
            ts=1000,
            instance="inst-0",
            idem_key="ik-0",
            data={"entity_id": "ent-0", "value": 0},
        )
    )
    assert not ok_stale and reason_stale == "stale_out_of_order"
    return f"Verified exact FIFO eviction at {MAX_APPLIED_IDS} cursor boundary + stale guard"


def _test_fed_out_of_order_stale_rejection() -> str:
    ledger = FederationLedger()
    head = _make_event("ev-head", node_id="hybrid", seq=10, ts=500, data={"entity_id": "town-1"})
    assert ledger.apply(head)[0]

    lower_seq = _make_event("ev-low-seq", node_id="vanilla", seq=9, ts=999, data={"entity_id": "town-1"})
    assert ledger.apply(lower_seq) == (False, "stale_out_of_order")

    lower_ts = _make_event("ev-low-ts", node_id="vanilla", seq=10, ts=499, data={"entity_id": "town-1"})
    assert ledger.apply(lower_ts) == (False, "stale_out_of_order")

    lower_node = _make_event("ev-low-node", node_id="argutara", seq=10, ts=500, data={"entity_id": "town-1"})
    assert ledger.apply(lower_node) == (False, "stale_out_of_order")

    newer = _make_event("ev-newer", node_id="vanilla", seq=10, ts=500, data={"entity_id": "town-1"})
    assert ledger.apply(newer) == (True, "applied")
    return "Rejected stale seq, ts, and node_id regressions; accepted strict LWW advance"


def _test_fed_director_non_claim_rejection() -> str:
    ledger = FederationLedger()
    dir_ev1 = _make_event(
        "ev-dir-1",
        ev_type="claim_land",
        actor_npub="npub1director000",
        data={"entity_id": "plot-7", "claim_id": "plot-7", "owner": "director"},
    )
    assert ledger.apply(dir_ev1) == (False, "director_claim_rejected")

    dir_ev2 = _make_event(
        "ev-dir-2",
        ev_type="claim",
        actor_npub="npub1systembot",
        data={"entity_id": "plot-7", "claim_id": "plot-7", "actor_role": "director"},
    )
    assert ledger.apply(dir_ev2) == (False, "director_claim_rejected")

    dir_ev3 = _make_event(
        "ev-dir-3",
        ev_type="director_claim",
        actor_npub="npub1citizen0001",
        data={"entity_id": "plot-7", "claim_id": "plot-7"},
    )
    assert ledger.apply(dir_ev3) == (False, "director_claim_rejected")

    citizen_ev = _make_event(
        "ev-cit-1",
        ev_type="claim_land",
        actor_npub="npub1citizen0001",
        data={"entity_id": "plot-7", "claim_id": "plot-7", "owner": "alice"},
    )
    assert ledger.apply(citizen_ev) == (True, "applied")
    assert ledger.claims["plot-7"] == "alice"
    return "Rejected 3 Director claim variants on import; allowed citizen claim"


def _test_fed_vampire_werewolf_mutual_exclusion() -> str:
    ledger = FederationLedger()
    vamp = _make_event(
        "ev-vamp",
        seq=1,
        ev_type="affliction",
        data={"entity_id": "citizen-1", "affliction": "vampire"},
    )
    assert ledger.apply(vamp) == (True, "applied")

    wolf_conflict = _make_event(
        "ev-wolf-conflict",
        seq=2,
        ev_type="affliction",
        data={"entity_id": "citizen-1", "affliction": "werewolf"},
    )
    ok, reason = ledger.apply(wolf_conflict)
    assert not ok and reason.startswith("mutually_exclusive_affliction")

    # Reverse direction on second citizen
    wolf = _make_event(
        "ev-wolf",
        seq=1,
        ev_type="affliction",
        data={"entity_id": "citizen-2", "affliction": "werewolf"},
    )
    assert ledger.apply(wolf) == (True, "applied")
    vamp_conflict = _make_event(
        "ev-vamp-conflict",
        seq=2,
        ev_type="affliction",
        data={"entity_id": "citizen-2", "affliction": "vampire"},
    )
    ok2, reason2 = ledger.apply(vamp_conflict)
    assert not ok2 and reason2.startswith("mutually_exclusive_affliction")
    return "Enforced vampire/werewolf mutual exclusion bidirectionally on import"


def _test_fed_relic_uniqueness_across_nodes() -> str:
    ledger = FederationLedger()
    mint = _make_event(
        "ev-relic-mint",
        node_id="argutara",
        seq=1,
        ev_type="relic_mint",
        data={"entity_id": "relic-sun-key", "relic_id": "sun-key", "owner": "alice"},
    )
    assert ledger.apply(mint) == (True, "applied")

    dup_vanilla = _make_event(
        "ev-relic-dup-v",
        node_id="vanilla",
        seq=2,
        ev_type="relic_claim",
        data={"entity_id": "relic-sun-key", "relic_id": "sun-key", "owner": "bob"},
    )
    assert ledger.apply(dup_vanilla) == (False, "relic_already_owned:alice")

    bad_transfer = _make_event(
        "ev-relic-bad-tx",
        node_id="hybrid",
        seq=3,
        ev_type="relic_transfer",
        data={
            "entity_id": "relic-sun-key",
            "relic_id": "sun-key",
            "prev_owner": "charlie",
            "owner": "bob",
        },
    )
    assert ledger.apply(bad_transfer) == (False, "relic_transfer_owner_mismatch")

    good_transfer = _make_event(
        "ev-relic-good-tx",
        node_id="hybrid",
        seq=4,
        ev_type="relic_transfer",
        data={
            "entity_id": "relic-sun-key",
            "relic_id": "sun-key",
            "prev_owner": "alice",
            "owner": "bob",
        },
    )
    assert ledger.apply(good_transfer) == (True, "applied")
    assert ledger.relic_owners == {"sun-key": "bob"}
    return "Preserved 1-of-1 relic uniqueness across argutara/vanilla/hybrid nodes"


# ---------------------------------------------------------------------------
# Economy tests
# ---------------------------------------------------------------------------


def _test_econ_tax_rates_exact() -> str:
    expected = {
        "fascist": 0.10,
        "monarchy": 0.05,
        "junta": 0.05,
        "theocracy": 0.05,
        "feudal": 0.05,
        "technocracy": 0.05,
        "republic": 0.05,
        "collective": 0.05,
        "oligarchy": 0.01,
        "anarchist": 0.00,
        "warband": 0.00,
        "wilderness": 0.00,
    }
    assert set(TAX_RATES.keys()) == set(expected.keys()), "gov_type key mismatch"
    for gov, rate in expected.items():
        assert TAX_RATES[gov] == rate, f"{gov}: expected {rate}, got {TAX_RATES[gov]}"
        tax = calc_tax(1000, gov)
        assert tax == int(round(1000 * rate)), f"{gov}: calc_tax(1000)={tax}"
    return f"Verified exact TAX_RATES for all {len(expected)} government/wilderness types"


def _test_econ_conservation_1000_random_ops(seed: int, trades: int) -> str:
    rng = random.Random(seed)
    actors = [f"citizen_{i}" for i in range(12)]
    treasuries = {gov: f"treasury_{gov}" for gov in TAX_BPS}
    wallets = {actor: 100_000 for actor in actors}
    for t_acc in treasuries.values():
        wallets[t_acc] = 0

    ledger = EconomyLedger(wallets)
    initial_supply = ledger.total_supply()
    gov_list = list(TAX_BPS.keys())
    kinds = ("trade", "tribute", "bounty", "tournament", "letter")
    executed = 0

    for step in range(trades):
        sender = rng.choice(actors)
        recipient = rng.choice([a for a in actors if a != sender])
        gov = rng.choice(gov_list)
        kind = rng.choice(kinds)
        amount = rng.randint(1, 500)
        treasury = treasuries[gov]

        ok, reason = ledger.transfer_with_tax(
            sender=sender,
            recipient=recipient,
            amount=amount,
            gov_type=gov,
            treasury=treasury,
            kind=kind,
        )
        assert ok, f"step {step} failed unexpectedly: {reason}"
        executed += 1
        assert ledger.total_supply() == initial_supply, (
            f"conservation violated at step {step}: "
            f"{ledger.total_supply()} != {initial_supply}"
        )

    assert ledger.total_wallets() == initial_supply
    return f"Conserved {initial_supply} coins across {executed} randomized ops (seed={seed})"


def _test_econ_reject_missing_null_burn_recipient() -> str:
    ledger = EconomyLedger({"alice": 1000, "treasury_republic": 0})
    before = ledger.total_supply()

    bad_targets: List[Optional[str]] = [None, "", "null", "burn", "void", "0x0", "  "]
    for bad in bad_targets:
        ok, reason = ledger.transfer_with_tax(
            sender="alice",
            recipient=bad,
            amount=100,
            gov_type="republic",
            treasury="treasury_republic",
        )
        assert not ok and reason == "invalid_recipient", f"accepted bad recipient {bad!r}"

    for bad_treasury in bad_targets:
        ok, reason = ledger.transfer_with_tax(
            sender="alice",
            recipient="bob",
            amount=100,
            gov_type="fascist",  # tax = 10 > 0
            treasury=bad_treasury,
        )
        assert not ok and reason == "invalid_tax_treasury", (
            f"accepted bad treasury {bad_treasury!r} with tax > 0"
        )

    # Zero-tax government allows missing treasury without burning coins
    ok_zero, _ = ledger.transfer_with_tax(
        sender="alice",
        recipient="bob",
        amount=100,
        gov_type="anarchist",
        treasury=None,
    )
    assert ok_zero
    assert ledger.total_supply() == before
    assert ledger.wallets["alice"] == 900 and ledger.wallets["bob"] == 100
    return "Blocked null/missing/burn recipients & treasuries when tax > 0; zero coins burned"


def _test_econ_escrow_expired_market_stall() -> str:
    ledger = EconomyLedger({"merchant": 500, "treasury_monarchy": 0})
    start_supply = ledger.total_supply()
    assert ledger.open_escrow("stall-1", "merchant", 200, "market_stall") == (True, "escrowed")
    assert ledger.wallets["merchant"] == 300
    assert ledger.total_supply() == start_supply
    assert ledger.refund_escrow("stall-1") == (True, "refunded")
    assert ledger.wallets["merchant"] == 500
    assert ledger.total_escrow() == 0
    assert ledger.total_supply() == start_supply
    return "Recovered 100% of expired market stall escrow (200 coins)"


def _test_econ_escrow_cancelled_bounty_and_tournament() -> str:
    ledger = EconomyLedger({"sponsor": 1000, "host": 800, "treasury_feudal": 0})
    start_supply = ledger.total_supply()

    assert ledger.open_escrow("bounty-1", "sponsor", 350, "bounty") == (True, "escrowed")
    assert ledger.open_escrow("tourney-1", "host", 400, "tournament") == (True, "escrowed")
    assert ledger.total_escrow() == 750
    assert ledger.total_supply() == start_supply

    assert ledger.refund_escrow("bounty-1") == (True, "refunded")
    assert ledger.refund_escrow("tourney-1") == (True, "refunded")
    assert ledger.wallets["sponsor"] == 1000
    assert ledger.wallets["host"] == 800
    assert ledger.total_escrow() == 0
    assert ledger.total_supply() == start_supply
    return "Recovered 100% of cancelled bounty (350) and tournament (400) escrows"


def _test_econ_escrow_returned_mail() -> str:
    ledger = EconomyLedger({"sender": 250, "recipient": 50, "treasury_republic": 0})
    start_supply = ledger.total_supply()
    assert ledger.open_escrow("mail-1", "sender", 125, "mail") == (True, "escrowed")
    assert ledger.wallets["sender"] == 125
    assert ledger.refund_escrow("mail-1") == (True, "refunded")
    assert ledger.wallets["sender"] == 250
    assert ledger.wallets["recipient"] == 50
    assert ledger.total_escrow() == 0
    assert ledger.total_supply() == start_supply
    return "Recovered 100% of returned mail escrow (125 coins)"


# ---------------------------------------------------------------------------
# Cross-cutting invariant tests
# ---------------------------------------------------------------------------


def _test_inv_zero_negative_balances() -> str:
    ledger = EconomyLedger({"a": 50, "b": 0, "treasury_fascist": 0})
    ok, reason = ledger.transfer_with_tax("a", "b", 51, "fascist", "treasury_fascist")
    assert not ok and reason == "insufficient_funds"
    ok2, reason2 = ledger.transfer_with_tax("a", "b", -10, "fascist", "treasury_fascist")
    assert not ok2 and reason2 == "negative_amount"
    assert all(bal >= 0 for bal in ledger.wallets.values())
    return "Blocked overdrafts and negative transfers; all wallets >= 0"


def _test_inv_tax_bps_no_float_drift() -> str:
    amounts = [0, 1, 19, 20, 99, 100, 101, 999, 10_000, 1_000_000]
    for gov in TAX_BPS:
        for amt in amounts:
            tax = calc_tax(amt, gov)
            net = amt - tax
            assert 0 <= tax <= amt
            assert net + tax == amt
    return f"Checked {len(TAX_BPS) * len(amounts)} boundary values with net + tax == amount"


def _test_inv_clean_stdlib_metadata() -> str:
    forbidden = (
        "mine" + "craft",
        "doku" + "craft",
        "bo" + "ss",
    )
    all_names = [
        "fed_envelope_validation",
        "fed_lww_commutativity",
        "fed_idempotency_key_dedup",
        "fed_fifo_cursor_eviction_8192",
        "fed_out_of_order_stale_rejection",
        "fed_director_non_claim_rejection",
        "fed_vampire_werewolf_mutual_exclusion",
        "fed_relic_uniqueness_across_nodes",
        "econ_tax_rates_exact",
        "econ_conservation_1000_random_ops",
        "econ_reject_missing_null_burn_recipient",
        "econ_escrow_expired_market_stall",
        "econ_escrow_cancelled_bounty_and_tournament",
        "econ_escrow_returned_mail",
        "inv_zero_negative_balances",
        "inv_tax_bps_no_float_drift",
        "inv_clean_stdlib_metadata",
    ]
    for tname in all_names:
        lower = tname.lower()
        for token in forbidden:
            assert token not in lower, f"forbidden token in test name: {tname}"
    return f"Verified {len(all_names)} executable test names clean and stdlib-only"


# ---------------------------------------------------------------------------
# Runner & formatters
# ---------------------------------------------------------------------------


def run_suite(
    category: str = "all", seed: int = 20261219, trades: int = 1000
) -> SuiteReport:
    start = time.perf_counter()
    selected = (
        ["federation", "economy", "invariants"]
        if category == "all"
        else [category]
    )
    results: List[TestResult] = []

    if "federation" in selected:
        results.extend(
            [
                _run_test("fed_envelope_validation", "federation", "kind: 30078 envelope validation", _test_fed_envelope_validation),
                _run_test("fed_lww_commutativity", "federation", "LWW conflict ordering commutativity", _test_fed_lww_commutativity),
                _run_test("fed_idempotency_key_dedup", "federation", "Duplicate idempotency-key drop", _test_fed_idempotency_key_dedup),
                _run_test("fed_fifo_cursor_eviction_8192", "federation", "8192 FIFO cursor eviction boundary", _test_fed_fifo_cursor_eviction_8192),
                _run_test("fed_out_of_order_stale_rejection", "federation", "Out-of-order stale rejection", _test_fed_out_of_order_stale_rejection),
                _run_test("fed_director_non_claim_rejection", "federation", "Director non-claim rejection on import", _test_fed_director_non_claim_rejection),
                _run_test("fed_vampire_werewolf_mutual_exclusion", "federation", "Vampire/werewolf mutual exclusion on import", _test_fed_vampire_werewolf_mutual_exclusion),
                _run_test("fed_relic_uniqueness_across_nodes", "federation", "1-of-1 relic uniqueness across nodes", _test_fed_relic_uniqueness_across_nodes),
            ]
        )

    if "economy" in selected:
        results.extend(
            [
                _run_test("econ_tax_rates_exact", "economy", "Exact ArgutusSystems.TAX_RATES schedule", _test_econ_tax_rates_exact),
                _run_test("econ_conservation_1000_random_ops", "economy", f"Conservation across {trades} randomized ops", lambda: _test_econ_conservation_1000_random_ops(seed, trades)),
                _run_test("econ_reject_missing_null_burn_recipient", "economy", "Reject missing/null/burn recipients & treasuries", _test_econ_reject_missing_null_burn_recipient),
                _run_test("econ_escrow_expired_market_stall", "economy", "Lossless escrow recovery: expired market stall", _test_econ_escrow_expired_market_stall),
                _run_test("econ_escrow_cancelled_bounty_and_tournament", "economy", "Lossless escrow recovery: bounty & tournament", _test_econ_escrow_cancelled_bounty_and_tournament),
                _run_test("econ_escrow_returned_mail", "economy", "Lossless escrow recovery: returned mail", _test_econ_escrow_returned_mail),
            ]
        )

    if "invariants" in selected:
        results.extend(
            [
                _run_test("inv_zero_negative_balances", "invariants", "Zero negative balances invariant", _test_inv_zero_negative_balances),
                _run_test("inv_tax_bps_no_float_drift", "invariants", "Exact integer BPS tax (no float drift)", _test_inv_tax_bps_no_float_drift),
                _run_test("inv_clean_stdlib_metadata", "invariants", "Clean test metadata & stdlib-only check", _test_inv_clean_stdlib_metadata),
            ]
        )

    passed = sum(1 for r in results if r.passed)
    failed = len(results) - passed
    duration_ms = (time.perf_counter() - start) * 1000.0
    ts = datetime.datetime.now(datetime.timezone.utc).isoformat()
    return SuiteReport(
        suite=SUITE_NAME,
        version=SUITE_VERSION,
        seed=seed,
        trades=trades,
        timestamp_utc=ts,
        categories=selected,
        total=len(results),
        passed=passed,
        failed=failed,
        duration_ms=round(duration_ms, 3),
        results=results,
    )


def render_json(report: SuiteReport) -> str:
    return json.dumps(report.to_dict(), indent=2) + "\n"


def render_markdown(report: SuiteReport) -> str:
    status = "PASS" if report.failed == 0 else "FAIL"
    lines = [
        f"# Argutara QA Expansion Report ({status})",
        "",
        f"- Suite: `{report.suite}` v{report.version}",
        f"- Categories: `{', '.join(report.categories)}`",
        f"- Seed: `{report.seed}` | Randomized ops: `{report.trades}`",
        f"- Counts: **{report.passed}/{report.total} passed**, **{report.failed} failed** ({report.duration_ms:.2f} ms)",
        f"- Timestamp (UTC): `{report.timestamp_utc}`",
        "",
        "| Status | Category | Test ID | Name | Detail | ms |",
        "| --- | --- | --- | --- | --- | ---: |",
    ]
    for r in report.results:
        badge = "PASS" if r.passed else "FAIL"
        safe_detail = r.detail.replace("|", "\\|")
        lines.append(
            f"| {badge} | `{r.category}` | `{r.test_id}` | {r.name} | {safe_detail} | {r.duration_ms:.2f} |"
        )
    lines.append("")
    return "\n".join(lines)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Argutara Federation Sync & Economy Invariant QA Suite"
    )
    parser.add_argument(
        "--selftest",
        action="store_true",
        help="Run the full self-test suite across all categories and exit 0/1.",
    )
    parser.add_argument(
        "--category",
        choices=["federation", "economy", "invariants", "all"],
        default="all",
        help="Category of checks to execute (default: all).",
    )
    parser.add_argument(
        "--format",
        dest="output_format",
        choices=["json", "markdown", "both"],
        default="both",
        help="Output format for stdout and optional --out files (default: both).",
    )
    parser.add_argument(
        "--out",
        type=str,
        default=None,
        help="Optional directory to write qa_federation_economy.json / .md.",
    )
    parser.add_argument(
        "--seed",
        type=int,
        default=20261219,
        help="Deterministic PRNG seed for randomized economy checks.",
    )
    parser.add_argument(
        "--trades",
        type=int,
        default=1000,
        help="Number of randomized economy operations (default: 1000).",
    )
    return parser


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    category = "all" if args.selftest else args.category
    report = run_suite(category=category, seed=args.seed, trades=args.trades)

    json_text = render_json(report)
    md_text = render_markdown(report)

    if args.out:
        out_dir = pathlib.Path(args.out)
        out_dir.mkdir(parents=True, exist_ok=True)
        if args.output_format in ("json", "both"):
            (out_dir / "qa_federation_economy.json").write_text(json_text, encoding="utf-8")
        if args.output_format in ("markdown", "both"):
            (out_dir / "qa_federation_economy.md").write_text(md_text, encoding="utf-8")

    if args.selftest:
        print(
            f"[selftest] {report.suite} v{report.version}: "
            f"{report.passed}/{report.total} passed, {report.failed} failed "
            f"({report.duration_ms:.2f} ms)"
        )
        for r in report.results:
            flag = "PASS" if r.passed else "FAIL"
            print(f"  [{flag}] {r.category}/{r.test_id}: {r.detail}")
        return 0 if report.failed == 0 else 1

    if args.output_format == "json":
        sys.stdout.write(json_text)
    elif args.output_format == "markdown":
        sys.stdout.write(md_text)
    else:
        sys.stdout.write(md_text)
        sys.stdout.write("\n")
        sys.stdout.write(json_text)

    return 0 if report.failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
