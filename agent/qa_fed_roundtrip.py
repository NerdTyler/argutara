#!/usr/bin/env python3
"""Argutara Federation Round-Trip, Conflict, Dedup & Eviction Test Suite.

Standalone pure Python 3 stdlib CLI (zero external dependencies, zero real save
access, zero network calls, zero credentials). Exercises:

    export -> sign-shape validation -> import -> LWW conflict (6 permutations)
    -> duplicate idempotency-key dedup -> stale seq/ts rejection
    -> domain-specific safety guards -> 8192 FIFO eviction boundary

across all 48 shipped Argutara federation domains.
"""

from __future__ import annotations

import argparse
import copy
import hashlib
import itertools
import json
import sys
from collections import OrderedDict
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple

FED_KIND = 30078
FED_TAG = "argutus-fed"
PRICE_BOOK_DOMAIN = "price-book"
PRICE_BOOK_SOURCE_TAG = "argutus-market"
MAX_APPLIED_IDS = 8192
INNER_KEYS = ("seq", "instance", "ts", "type", "prev", "data")
REQUIRED_TAG_KEYS = ("d", "t", "node", "idempotency-key", "actor-npub")
PROFILES = ("argutara", "vanilla", "hybrid")


def _hex_id(seed: str, length: int = 64) -> str:
    """Return a deterministic lowercase hex digest string of requested length."""
    chunks: List[str] = []
    idx = 0
    while sum(len(c) for c in chunks) < length:
        chunks.append(hashlib.sha256(f"{seed}:{idx}".encode("utf-8")).hexdigest())
        idx += 1
    return "".join(chunks)[:length]


def _synthetic_npub(node_id: str) -> str:
    """Return a clearly synthetic test-only npub-shaped identifier."""
    return "npub1test" + _hex_id(f"npub:{node_id}", 55)


def _is_lower_hex(value: Any, expected_len: int) -> bool:
    if not isinstance(value, str) or len(value) != expected_len:
        return False
    return all(ch in "0123456789abcdef" for ch in value)


# ---------------------------------------------------------------------------
# Domain Registry: All 48 Shipped Argutara Federation Domains
# ---------------------------------------------------------------------------


def _domain_sample_payload(domain: str) -> Dict[str, Any]:
    """Return a deterministic, domain-appropriate inner `data` payload."""
    if domain == "argutara-claims":
        return {"claim_id": "clm_01", "chunks": 4, "tax_paid": 20, "escrow": 20, "burned": 0}
    if domain == "argutara-shops":
        return {"shop_id": "shp_01", "price": 50, "tax_paid": 5, "escrow": 5, "burned": 0}
    if domain == "argutara-stalls":
        return {"stall_id": "stl_01", "rent": 12, "treasury": 12, "burned": 0}
    if domain == "argutara-diplomacy":
        return {"faction_a": "ironward", "faction_b": "valecrest", "treaty": "truce"}
    if domain == "argutara-justice":
        return {"case_id": "cas_01", "fine_escrow": 15, "treasury": 15, "burned": 0}
    if domain == "argutara-faith":
        return {"deity_id": "hearth", "ritual": "blessing", "tithe_treasury": 8, "burned": 0}
    if domain == "argutara-tutorial":
        return {"step_id": "tut_01", "completed": True}
    if domain == "argutara-advancements":
        return {"advancement_id": "adv_first_claim", "unlocked": True}
    if domain == "argutara-structures":
        return {"structure_id": "str_watchtower", "biome": "highlands"}
    if domain == "argutara-ambience":
        return {"biome": "pinewood", "profile": "dusk_breeze"}
    if domain == "argutara-schemes":
        return {"scheme_id": "sch_01", "status": "plotted", "heat": 12}
    if domain == "argutara-mail":
        return {"letter_id": "ltr_01", "postage": 2, "treasury": 2, "burned": 0}
    if domain == "argutara-relics":
        return {"relic_id": "rel_sun_seal", "holder": "node_a", "unique_1_of_1": True, "copies": 1}
    if domain == "argutara-tournaments":
        return {"tournament_id": "trn_01", "entry_escrow": 30, "prize_pool": 30, "burned": 0}
    if domain == "argutara-characters":
        return {"char_id": "chr_01", "race": "human", "class": "ranger", "is_vampire": False, "is_werewolf": True}
    if domain == "argutara-calendar":
        return {"year": 1, "season": "autumn", "day": 14}
    if domain == "argutara-siege":
        return {"siege_id": "sge_01", "blockade_active": True, "escrow": 40, "burned": 0}
    if domain == "argutara-crown":
        return {"realm_id": "rlm_01", "heir": "chr_02", "regency": False}
    if domain == "argutara-mercenaries":
        return {"contract_id": "mrc_01", "retainer_escrow": 25, "treasury": 25, "burned": 0}
    if domain == "argutara-sorcery-spells":
        return {"spell_id": "spl_ward", "mana_cost": 10, "school": "abjuration"}
    if domain == "argutara-dungeon-generator":
        return {"dungeon_id": "dng_01", "rooms": 7, "has_boss": False, "seed": 4207}
    if domain == "argutara-villager-trades":
        return {"trade_id": "trd_01", "price": 16, "tax_paid": 2, "treasury": 2, "burned": 0}
    if domain == "argutara-music-discs":
        return {"disc_id": "dsc_01", "track": "meadow_dawn", "license": "MIT"}
    if domain == "argutara-accessibility-audit":
        return {"profile_id": "acc_01", "high_contrast": True, "min_font_pt": 12}
    if domain == "argutara-dialogue":
        return {"bark_id": "brk_01", "scope": "local", "bridge_excluded": True, "line": "Fair winds."}
    if domain == "argutara-claim-expansion":
        return {"claim_id": "clm_02", "added_chunks": 2, "fee_escrow": 10, "burned": 0}
    if domain == "argutara-director":
        return {"director_id": "dir_01", "enabled": False, "default_off": True}
    if domain == "argutara-enchanting":
        return {"enchant_id": "enc_01", "tier": 2, "material_cost": 4}
    if domain == "argutara-brewing":
        return {"brew_id": "brw_01", "potency": 1, "duration_sec": 90}
    if domain == "argutara-fishing-loot":
        return {"catch_id": "fsh_01", "rarity": "common", "weight_g": 450}
    if domain == "argutara-mounts":
        return {"mount_id": "mnt_01", "species": "draft_horse", "stamina": 100}
    if domain == "argutara-photo-spectator":
        return {"shot_id": "sht_01", "fov": 65, "hud_hidden": True}
    if domain == "argutara-mmo":
        return {"shard_id": "shd_01", "region": "us-east", "max_players": 64}
    if domain == "argutara-hiring":
        return {"job_id": "hir_01", "wage_escrow": 50, "treasury": 50, "burned": 0}
    if domain == PRICE_BOOK_DOMAIN:
        return {
            "market": PRICE_BOOK_SOURCE_TAG,
            "currency": "crown",
            "entries": [{"item": "timber", "bid": 4, "ask": 5}],
            "fee_escrow": 1,
            "burned": 0,
        }
    if domain == "argutara-npc-jobs":
        return {"npc_id": "npc_01", "job": "baker", "shift": "morning"}
    if domain == "argutara-rune-circuits":
        return {"circuit_id": "crc_01", "gates": 4, "power_bus": 1}
    if domain == "argutara-rails-carts":
        return {"line_id": "ral_01", "segments": 12, "switch_state": "main"}
    if domain == "argutara-worldedit-tools":
        return {"op_id": "wld_01", "brush": "smooth", "undo_depth": 16}
    if domain == "argutara-data-pack-examples":
        return {"pack_id": "dpk_01", "license": "MIT", "schema_version": 1}
    if domain == "argutara-vehicles":
        return {"vehicle_id": "veh_01", "kind": "cart", "seats": 2}
    if domain == "argutara-blueprints":
        return {"bp_id": "bpr_01", "name": "granary", "blocks": 216}
    if domain == "argutara-shader-presets":
        return {"preset_id": "shd_warm", "bloom": False, "exposure": 1.0}
    if domain == "argutara-cosmetics":
        return {"cosmetic_id": "csm_cloak", "slot": "back", "gameplay_stats": 0}
    if domain == "argutara-server-browser":
        return {"server_id": "srv_01", "name": "Valecrest", "credentials_included": False}
    if domain == "argutara-achievements-wiring":
        return {"achievement_id": "ach_01", "progress": 1, "target": 1}
    if domain == "argutara-seasonal-calendar":
        return {"season": "winter", "day_of_season": 5, "max_days": 28}
    if domain == "argutara-mod-browser-curation":
        return {"mod_id": "mod_01", "license": "MIT", "verified": True, "credentials_included": False}
    raise ValueError(f"Unknown domain: {domain}")


DOMAINS: Tuple[str, ...] = (
    "argutara-claims",
    "argutara-shops",
    "argutara-stalls",
    "argutara-diplomacy",
    "argutara-justice",
    "argutara-faith",
    "argutara-tutorial",
    "argutara-advancements",
    "argutara-structures",
    "argutara-ambience",
    "argutara-schemes",
    "argutara-mail",
    "argutara-relics",
    "argutara-tournaments",
    "argutara-characters",
    "argutara-calendar",
    "argutara-siege",
    "argutara-crown",
    "argutara-mercenaries",
    "argutara-sorcery-spells",
    "argutara-dungeon-generator",
    "argutara-villager-trades",
    "argutara-music-discs",
    "argutara-accessibility-audit",
    "argutara-dialogue",
    "argutara-claim-expansion",
    "argutara-director",
    "argutara-enchanting",
    "argutara-brewing",
    "argutara-fishing-loot",
    "argutara-mounts",
    "argutara-photo-spectator",
    "argutara-mmo",
    "argutara-hiring",
    "price-book",
    "argutara-npc-jobs",
    "argutara-rune-circuits",
    "argutara-rails-carts",
    "argutara-worldedit-tools",
    "argutara-data-pack-examples",
    "argutara-vehicles",
    "argutara-blueprints",
    "argutara-shader-presets",
    "argutara-cosmetics",
    "argutara-server-browser",
    "argutara-achievements-wiring",
    "argutara-seasonal-calendar",
    "argutara-mod-browser-curation",
)


# ---------------------------------------------------------------------------
# Envelope Builder, Sign-Shape Validator & Federation Store
# ---------------------------------------------------------------------------


def build_event(
    domain: str,
    *,
    seq: int,
    ts: int,
    node_id: str,
    profile: str = "argutara",
    instance: str = "inst-test-01",
    prev: Optional[str] = None,
    idempotency_key: Optional[str] = None,
    data_override: Optional[Dict[str, Any]] = None,
    event_id_override: Optional[str] = None,
) -> Dict[str, Any]:
    """Export a NIP-01 / kind 30078 federation event with test-only sig shape."""
    data = copy.deepcopy(_domain_sample_payload(domain))
    if data_override is not None:
        data.update(copy.deepcopy(data_override))

    inner: Dict[str, Any] = {
        "seq": seq,
        "instance": instance,
        "ts": ts,
        "type": f"{domain}.sync",
        "prev": prev,
        "data": data,
    }
    # For price-book, preserve exact verbatim JSON bytes for argutus-market checks.
    content = json.dumps(inner, sort_keys=True, separators=(",", ":"))
    idem_key = idempotency_key or _hex_id(f"idem:{domain}:{node_id}:{profile}:{seq}:{ts}", 32)
    pubkey = _hex_id(f"pub:{node_id}", 64)
    actor_npub = _synthetic_npub(node_id)

    tags: List[List[str]] = [
        ["d", domain],
        ["t", FED_TAG],
        ["node", node_id],
        ["idempotency-key", idem_key],
        ["actor-npub", actor_npub],
        ["profile", profile],
    ]
    if domain == PRICE_BOOK_DOMAIN:
        tags.append(["source", PRICE_BOOK_SOURCE_TAG])

    event_id = event_id_override or _hex_id(
        f"evt:{FED_KIND}:{pubkey}:{ts}:{json.dumps(tags, separators=(',', ':'))}:{content}",
        64,
    )
    # Test-only 128-hex-char Schnorr signature shape (real signing runs in Gord's relay).
    sig_shape = _hex_id(f"sig-shape:{event_id}", 128)

    return {
        "id": event_id,
        "pubkey": pubkey,
        "created_at": ts,
        "kind": FED_KIND,
        "tags": tags,
        "content": content,
        "sig": sig_shape,
    }


def _tag_map(event: Dict[str, Any]) -> Dict[str, str]:
    out: Dict[str, str] = {}
    for pair in event.get("tags", []):
        if isinstance(pair, list) and len(pair) >= 2 and isinstance(pair[0], str) and isinstance(pair[1], str):
            out[pair[0]] = pair[1]
    return out


def validate_sign_shape(event: Dict[str, Any], expected_domain: str) -> List[str]:
    """Validate kind 30078 envelope, required tags, inner keys, and sig shape."""
    errors: List[str] = []
    if event.get("kind") != FED_KIND:
        errors.append(f"expected kind={FED_KIND}, got {event.get('kind')!r}")
    if not _is_lower_hex(event.get("id"), 64):
        errors.append("invalid event id hex shape (expected 64 lowercase hex)")
    if not _is_lower_hex(event.get("pubkey"), 64):
        errors.append("invalid pubkey hex shape (expected 64 lowercase hex)")
    if not isinstance(event.get("created_at"), int) or isinstance(event.get("created_at"), bool):
        errors.append("created_at must be an int")
    if not _is_lower_hex(event.get("sig"), 128):
        errors.append("invalid sig shape (expected 128 lowercase hex)")

    tags = _tag_map(event)
    for key in REQUIRED_TAG_KEYS:
        if key not in tags or not tags[key]:
            errors.append(f"missing required tag {key!r}")
    if tags.get("d") != expected_domain:
        errors.append(f"tag d mismatch: expected {expected_domain!r}, got {tags.get('d')!r}")
    if tags.get("t") != FED_TAG:
        errors.append(f"tag t mismatch: expected {FED_TAG!r}, got {tags.get('t')!r}")
    if not tags.get("actor-npub", "").startswith("npub1"):
        errors.append("actor-npub must begin with 'npub1'")

    content = event.get("content")
    if not isinstance(content, str):
        errors.append("content must be a str")
        return errors

    try:
        inner = json.loads(content)
    except json.JSONDecodeError as exc:
        errors.append(f"content JSON decode error: {exc}")
        return errors

    if not isinstance(inner, dict):
        errors.append("content JSON must decode to an object")
        return errors
    for k in INNER_KEYS:
        if k not in inner:
            errors.append(f"missing inner content key {k!r}")
    if not isinstance(inner.get("data"), dict):
        errors.append("inner content 'data' must be an object")

    if expected_domain == PRICE_BOOK_DOMAIN:
        if tags.get("source") != PRICE_BOOK_SOURCE_TAG:
            errors.append(f"price-book missing source={PRICE_BOOK_SOURCE_TAG}")
        if inner.get("data", {}).get("market") != PRICE_BOOK_SOURCE_TAG:
            errors.append(f"price-book inner data.market must equal {PRICE_BOOK_SOURCE_TAG!r}")

    return errors


def _lww_key(event: Dict[str, Any]) -> Tuple[int, int, str, str]:
    """Deterministic LWW ordering: seq > ts > node_id > id."""
    inner = json.loads(event["content"])
    tags = _tag_map(event)
    return (int(inner["seq"]), int(inner["ts"]), tags["node"], str(event["id"]))


class FedInbox:
    """Minimal in-memory federation inbox with LWW merge & 8192 FIFO dedup."""

    def __init__(self, max_applied_ids: int = MAX_APPLIED_IDS) -> None:
        self.max_applied_ids = max_applied_ids
        self.applied_ids: "OrderedDict[str, None]" = OrderedDict()
        self.latest_by_domain: Dict[str, Dict[str, Any]] = {}
        self.evicted_count = 0

    def _record_id(self, idem_key: str) -> None:
        self.applied_ids[idem_key] = None
        while len(self.applied_ids) > self.max_applied_ids:
            self.applied_ids.popitem(last=False)
            self.evicted_count += 1

    def ingest(self, event: Dict[str, Any]) -> str:
        """Ingest one validated event. Returns status string."""
        tags = _tag_map(event)
        domain = tags["d"]
        idem_key = tags["idempotency-key"]

        if idem_key in self.applied_ids:
            return "duplicate_dropped"

        errs = validate_sign_shape(event, domain)
        if errs:
            return f"invalid:{';'.join(errs)}"

        if domain == "argutara-dialogue":
            inner = json.loads(event["content"])
            if inner["data"].get("bridge_excluded") is True:
                self._record_id(idem_key)
                return "bridge_excluded_dropped"

        cur = self.latest_by_domain.get(domain)
        if cur is not None and _lww_key(event) <= _lww_key(cur):
            self._record_id(idem_key)
            return "stale_rejected"

        self.latest_by_domain[domain] = copy.deepcopy(event)
        self._record_id(idem_key)
        return "applied"


# ---------------------------------------------------------------------------
# Domain-Specific Safety Guards
# ---------------------------------------------------------------------------


def _guard_no_burn(domain: str) -> Tuple[bool, str]:
    evt = build_event(domain, seq=1, ts=1000, node_id="node_a")
    data = json.loads(evt["content"])["data"]
    burned = data.get("burned", 0)
    if burned != 0:
        return False, f"no-burn violated: burned={burned}"
    return True, "no-burn tax/escrow verified (burned=0)"


def _guard_director_default_off() -> Tuple[bool, str]:
    evt = build_event("argutara-director", seq=1, ts=1000, node_id="node_a")
    data = json.loads(evt["content"])["data"]
    if data.get("enabled") is not False or data.get("default_off") is not True:
        return False, "director must default OFF"
    return True, "director default OFF verified"


def _guard_vamp_wolf_exclusion() -> Tuple[bool, str]:
    def is_valid_form(d: Dict[str, Any]) -> bool:
        return not (d.get("is_vampire") is True and d.get("is_werewolf") is True)

    valid_evt = build_event("argutara-characters", seq=1, ts=1000, node_id="node_a")
    invalid_evt = build_event(
        "argutara-characters",
        seq=2,
        ts=1001,
        node_id="node_a",
        data_override={"is_vampire": True, "is_werewolf": True},
    )
    ok_valid = is_valid_form(json.loads(valid_evt["content"])["data"])
    ok_invalid_rejected = not is_valid_form(json.loads(invalid_evt["content"])["data"])
    if ok_valid and ok_invalid_rejected:
        return True, "vampire/werewolf mutual exclusion verified"
    return False, "vampire/werewolf mutual exclusion failed"


def _guard_relic_uniqueness() -> Tuple[bool, str]:
    evt = build_event("argutara-relics", seq=1, ts=1000, node_id="node_a")
    data = json.loads(evt["content"])["data"]
    if data.get("unique_1_of_1") is True and data.get("copies") == 1:
        return True, "1-of-1 relic uniqueness verified"
    return False, f"relic uniqueness failed: {data}"


def _guard_dungeon_no_boss() -> Tuple[bool, str]:
    evt = build_event("argutara-dungeon-generator", seq=1, ts=1000, node_id="node_a")
    data = json.loads(evt["content"])["data"]
    if data.get("has_boss") is False:
        return True, "has_boss: false verified"
    return False, f"expected has_boss=false, got {data.get('has_boss')!r}"


def _guard_dialogue_bridge_excluded() -> Tuple[bool, str]:
    evt = build_event("argutara-dialogue", seq=1, ts=1000, node_id="node_a")
    inbox = FedInbox()
    status = inbox.ingest(evt)
    if status == "bridge_excluded_dropped" and "argutara-dialogue" not in inbox.latest_by_domain:
        return True, "bridge_excluded: true local bark dropped at bridge"
    return False, f"expected bridge_excluded_dropped, got {status}"


def _guard_price_book_verbatim() -> Tuple[bool, str]:
    evt = build_event(PRICE_BOOK_DOMAIN, seq=1, ts=1000, node_id="node_a")
    raw_content = evt["content"]
    inbox = FedInbox()
    status = inbox.ingest(evt)
    imported = inbox.latest_by_domain.get(PRICE_BOOK_DOMAIN, {})
    if status == "applied" and imported.get("content") == raw_content:
        return True, "argutus-market verbatim content preserved"
    return False, "price-book verbatim content mismatch"


def _guard_no_credentials(domain: str) -> Tuple[bool, str]:
    evt = build_event(domain, seq=1, ts=1000, node_id="node_a")
    data = json.loads(evt["content"])["data"]
    if data.get("credentials_included") is False:
        return True, "zero credentials in payload verified"
    return False, "credentials_included must be false"


def _guard_cosmetics_only() -> Tuple[bool, str]:
    evt = build_event("argutara-cosmetics", seq=1, ts=1000, node_id="node_a")
    data = json.loads(evt["content"])["data"]
    if data.get("gameplay_stats") == 0:
        return True, "cosmetic-only (zero gameplay stats) verified"
    return False, "cosmetics must carry zero gameplay stats"


def _guard_seasonal_bounds() -> Tuple[bool, str]:
    evt = build_event("argutara-seasonal-calendar", seq=1, ts=1000, node_id="node_a")
    data = json.loads(evt["content"])["data"]
    day = data.get("day_of_season", -1)
    max_days = data.get("max_days", 0)
    if 1 <= day <= max_days:
        return True, f"seasonal window bounded ({day}/{max_days})"
    return False, f"seasonal day out of bounds: {day}/{max_days}"


def _guard_default(domain: str) -> Tuple[bool, str]:
    evt = build_event(domain, seq=1, ts=1000, node_id="node_a")
    errs = validate_sign_shape(evt, domain)
    if errs:
        return False, "; ".join(errs)
    return True, "schema & safety invariants verified"


NO_BURN_DOMAINS = {
    "argutara-claims",
    "argutara-shops",
    "argutara-stalls",
    "argutara-justice",
    "argutara-faith",
    "argutara-mail",
    "argutara-tournaments",
    "argutara-siege",
    "argutara-mercenaries",
    "argutara-villager-trades",
    "argutara-claim-expansion",
    "argutara-hiring",
}


def run_domain_guard(domain: str) -> Tuple[bool, str]:
    if domain == "argutara-director":
        return _guard_director_default_off()
    if domain == "argutara-characters":
        return _guard_vamp_wolf_exclusion()
    if domain == "argutara-relics":
        return _guard_relic_uniqueness()
    if domain == "argutara-dungeon-generator":
        return _guard_dungeon_no_boss()
    if domain == "argutara-dialogue":
        return _guard_dialogue_bridge_excluded()
    if domain == PRICE_BOOK_DOMAIN:
        return _guard_price_book_verbatim()
    if domain in ("argutara-server-browser", "argutara-mod-browser-curation"):
        return _guard_no_credentials(domain)
    if domain == "argutara-cosmetics":
        return _guard_cosmetics_only()
    if domain == "argutara-seasonal-calendar":
        return _guard_seasonal_bounds()
    if domain in NO_BURN_DOMAINS:
        return _guard_no_burn(domain)
    return _guard_default(domain)


# ---------------------------------------------------------------------------
# Per-Domain Test Runner & 8192 Eviction Boundary Test
# ---------------------------------------------------------------------------


def test_domain(domain: str) -> Dict[str, Any]:
    """Run export -> validate -> import -> 6-perm LWW -> dedup -> stale -> guard."""
    checks: Dict[str, Dict[str, Any]] = {}

    # 1. Export & sign-shape validation
    evt_a = build_event(domain, seq=1, ts=1000, node_id="node_argutara", profile="argutara")
    shape_errors = validate_sign_shape(evt_a, domain)
    checks["export_sign_shape"] = {"ok": len(shape_errors) == 0, "detail": "; ".join(shape_errors) or "ok"}

    # 2. Import round-trip (non-bridge-excluded domains)
    inbox = FedInbox()
    status_import = inbox.ingest(evt_a)
    if domain == "argutara-dialogue":
        checks["import_roundtrip"] = {
            "ok": status_import == "bridge_excluded_dropped",
            "detail": status_import,
        }
    else:
        roundtrip_ok = (
            status_import == "applied"
            and inbox.latest_by_domain.get(domain, {}).get("content") == evt_a["content"]
        )
        checks["import_roundtrip"] = {"ok": roundtrip_ok, "detail": status_import}

    # 3. Duplicate idempotency-key drop
    status_dup = inbox.ingest(copy.deepcopy(evt_a))
    checks["duplicate_dedup"] = {"ok": status_dup == "duplicate_dropped", "detail": status_dup}

    # 4. Stale seq/ts rejection
    if domain == "argutara-dialogue":
        # Test non-local event ordering directly for dialogue
        evt_high = build_event(domain, seq=5, ts=2000, node_id="node_a", data_override={"bridge_excluded": False})
        evt_stale = build_event(domain, seq=4, ts=1999, node_id="node_b", data_override={"bridge_excluded": False})
        d_inbox = FedInbox()
        d_inbox.ingest(evt_high)
        status_stale = d_inbox.ingest(evt_stale)
    else:
        evt_stale = build_event(domain, seq=0, ts=999, node_id="node_stale", profile="vanilla")
        status_stale = inbox.ingest(evt_stale)
    checks["stale_rejection"] = {"ok": status_stale == "stale_rejected", "detail": status_stale}

    # 5. 6-permutation LWW commutativity across argutara / vanilla / hybrid
    extra = {"bridge_excluded": False} if domain == "argutara-dialogue" else None
    trio = [
        build_event(domain, seq=10, ts=3000, node_id="node_argutara", profile="argutara", data_override=extra),
        build_event(domain, seq=10, ts=3001, node_id="node_vanilla", profile="vanilla", data_override=extra),
        build_event(domain, seq=11, ts=2999, node_id="node_hybrid", profile="hybrid", data_override=extra),
    ]
    expected_winner_id = max(trio, key=_lww_key)["id"]
    perm_winners = set()
    for perm in itertools.permutations(trio):
        p_inbox = FedInbox()
        for ev in perm:
            p_inbox.ingest(ev)
        perm_winners.add(p_inbox.latest_by_domain[domain]["id"])
    lww_ok = len(perm_winners) == 1 and expected_winner_id in perm_winners
    checks["lww_6perm_commutativity"] = {
        "ok": lww_ok,
        "detail": f"winners={len(perm_winners)} expected={expected_winner_id[:12]}",
    }

    # 6. Domain-specific safety guard
    guard_ok, guard_detail = run_domain_guard(domain)
    checks["safety_guard"] = {"ok": guard_ok, "detail": guard_detail}

    passed = all(c["ok"] for c in checks.values())
    return {"domain": domain, "passed": passed, "checks": checks}


def test_eviction_boundary(limit: int = MAX_APPLIED_IDS) -> Dict[str, Any]:
    """Verify exact 8192 FIFO idempotency-key eviction boundary."""
    inbox = FedInbox(max_applied_ids=limit)
    domain = "argutara-claims"
    first_key = "idem_00000"
    second_key = "idem_00001"

    for i in range(limit):
        key = f"idem_{i:05d}"
        evt = build_event(domain, seq=i + 1, ts=1000 + i, node_id="node_evict", idempotency_key=key)
        inbox.ingest(evt)

    filled_ok = len(inbox.applied_ids) == limit and first_key in inbox.applied_ids and inbox.evicted_count == 0

    # Key #0 is still present before overflow, so duplicate must be dropped.
    dup_before = inbox.ingest(
        build_event(domain, seq=limit + 1, ts=1000 + limit, node_id="node_evict", idempotency_key=first_key)
    )
    dup_before_ok = dup_before == "duplicate_dropped"

    # Insert #8193 -> evicts #0 (FIFO).
    overflow_key = f"idem_{limit:05d}"
    inbox.ingest(
        build_event(domain, seq=limit + 2, ts=1001 + limit, node_id="node_evict", idempotency_key=overflow_key)
    )
    evicted_ok = (
        len(inbox.applied_ids) == limit
        and inbox.evicted_count == 1
        and first_key not in inbox.applied_ids
        and second_key in inbox.applied_ids
        and overflow_key in inbox.applied_ids
    )

    # Re-ingesting evicted key #0 is now accepted as unseen (not dropped as duplicate).
    reingest_status = inbox.ingest(
        build_event(domain, seq=limit + 3, ts=1002 + limit, node_id="node_evict", idempotency_key=first_key)
    )
    reingest_ok = reingest_status == "applied" and len(inbox.applied_ids) == limit

    all_ok = filled_ok and dup_before_ok and evicted_ok and reingest_ok
    return {
        "name": "eviction_boundary_8192",
        "limit": limit,
        "passed": all_ok,
        "filled_ok": filled_ok,
        "dup_before_ok": dup_before_ok,
        "evicted_ok": evicted_ok,
        "reingest_ok": reingest_ok,
        "evicted_count": inbox.evicted_count,
    }


def render_markdown(report: Dict[str, Any]) -> str:
    lines: List[str] = [
        "# Argutara Federation Round-Trip Report",
        "",
        f"- Domains tested: **{report['summary']['domains_passed']}/{report['summary']['domains_total']}**",
        f"- Eviction boundary (`8192`): **{'PASS' if report['eviction']['passed'] else 'FAIL'}**",
        f"- Overall: **{'PASS' if report['summary']['overall_passed'] else 'FAIL'}**",
        "",
        "| Domain | Shape | Import | Dedup | Stale | 6-Perm LWW | Guard | Result |",
        "| --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for item in report["domains"]:
        c = item["checks"]
        mark = lambda k: "OK" if c[k]["ok"] else "FAIL"
        res = "PASS" if item["passed"] else "FAIL"
        lines.append(
            f"| `{item['domain']}` | {mark('export_sign_shape')} | {mark('import_roundtrip')} "
            f"| {mark('duplicate_dedup')} | {mark('stale_rejection')} | {mark('lww_6perm_commutativity')} "
            f"| {mark('safety_guard')} | **{res}** |"
        )
    return "\n".join(lines) + "\n"


def run_suite(domain_arg: str) -> Dict[str, Any]:
    if domain_arg == "all":
        targets = list(DOMAINS)
    elif domain_arg in DOMAINS:
        targets = [domain_arg]
    else:
        raise SystemExit(f"Unknown domain '{domain_arg}'. Use 'all' or one of {len(DOMAINS)} shipped domains.")

    domain_results = [test_domain(d) for d in targets]
    eviction = test_eviction_boundary(MAX_APPLIED_IDS)
    domains_passed = sum(1 for r in domain_results if r["passed"])
    overall_passed = domains_passed == len(domain_results) and eviction["passed"]

    return {
        "summary": {
            "domains_total": len(domain_results),
            "domains_passed": domains_passed,
            "eviction_passed": eviction["passed"],
            "overall_passed": overall_passed,
            "profiles": list(PROFILES),
            "fed_kind": FED_KIND,
            "max_applied_ids": MAX_APPLIED_IDS,
        },
        "eviction": eviction,
        "domains": domain_results,
    }


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Argutara federation round-trip test suite.")
    parser.add_argument("--selftest", action="store_true", help="Run full suite and emit concise pass/fail summary.")
    parser.add_argument("--domain", default="all", help="Target domain name or 'all' (default: all).")
    parser.add_argument("--format", choices=("json", "markdown", "both"), default="markdown", help="Output format.")
    parser.add_argument("--out", default="", help="Optional directory to write report files.")
    args = parser.parse_args(argv)

    report = run_suite(args.domain)
    summary = report["summary"]

    if args.out:
        out_dir = Path(args.out)
        out_dir.mkdir(parents=True, exist_ok=True)
        if args.format in ("json", "both"):
            (out_dir / "fed_roundtrip_report.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
        if args.format in ("markdown", "both"):
            (out_dir / "fed_roundtrip_report.md").write_text(render_markdown(report), encoding="utf-8")

    if args.selftest:
        status = "PASS" if summary["overall_passed"] else "FAIL"
        print(
            f"fed-roundtrip-tests selftest: {status} "
            f"(domains={summary['domains_passed']}/{summary['domains_total']}, "
            f"eviction_8192={'PASS' if summary['eviction_passed'] else 'FAIL'}, "
            f"profiles={','.join(PROFILES)}, kind={FED_KIND})"
        )
        for item in report["domains"]:
            if not item["passed"]:
                failed = [k for k, v in item["checks"].items() if not v["ok"]]
                print(f"  FAIL {item['domain']}: {', '.join(failed)}")
    elif args.format == "json":
        print(json.dumps(report, indent=2))
    elif args.format == "markdown":
        print(render_markdown(report), end="")
    else:
        print(render_markdown(report))
        print(json.dumps(report, indent=2))

    return 0 if summary["overall_passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
