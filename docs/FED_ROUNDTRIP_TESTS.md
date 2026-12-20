# Federation Round-Trip Test Suite (`fed-roundtrip-tests`)

Standalone pure Python 3 stdlib verification suite for Argutara's `kind: 30078` federation wire contract. It runs offline with zero external dependencies, zero real save access, zero network calls, and zero credentials.

## What It Checks

For every shipped federation domain (**48 domains**):

1. **Export & sign-shape validation**: `kind: 30078`, NIP-01 lowercase hex `id` (64), `pubkey` (64), integer `created_at`, test-only `sig` shape (128 hex chars), required tags (`d`, `t=argutus-fed`, `node`, `idempotency-key`, `actor-npub`), and inner content keys `{seq, instance, ts, type, prev, data}`.
2. **Import round-trip**: verifies exact payload preservation (including verbatim `content` check for `d=price-book` with `source=argutus-market` and `data.market=argutus-market`).
3. **Duplicate `idempotency-key` dedup**: confirms re-ingesting the same key returns `duplicate_dropped`.
4. **Stale `seq`/`ts` rejection**: confirms older events do not overwrite newer state.
5. **6-permutation LWW commutativity**: checks all `3! = 6` arrival orders across `argutara`, `vanilla`, and `hybrid` profiles converge on the same winner under `seq > ts > node_id > id`.
6. **Domain-specific safety guards**:
   - No-burn tax/escrow (`burned == 0`) on economy, claim, justice, faith, mail, tournament, siege, mercenary, villager-trade, claim-expansion, and hiring domains.
   - Director default OFF (`enabled: false`, `default_off: true`) on `argutara-director`.
   - Vampire/werewolf mutual exclusion on `argutara-characters`.
   - 1-of-1 relic uniqueness on `argutara-relics`.
   - `has_boss: false` on `argutara-dungeon-generator`.
   - `bridge_excluded: true` local bark drop on `argutara-dialogue`.
   - Cosmetic-only zero gameplay stats on `argutara-cosmetics`.
   - Zero credentials flags on `argutara-server-browser` and `argutara-mod-browser-curation`.
   - Bounded seasonal day window on `argutara-seasonal-calendar`.
7. **`8192` FIFO eviction boundary**: fills `OrderedDict` to `MAX_APPLIED_IDS = 8192`, confirms #0 is deduplicated prior to overflow, inserts #8193, verifies #0 is evicted while #1 and #8192 remain deduplicated, and confirms re-ingesting #0 is accepted as unseen.

## CLI Usage

```bash
# Quick selftest (CI gate)
python3 agent/qa_fed_roundtrip.py --selftest

# Single domain report in JSON
python3 agent/qa_fed_roundtrip.py --domain argutara-claims --format json

# Full markdown + JSON reports written to disk
python3 agent/qa_fed_roundtrip.py --domain all --format both --out /tmp/fed-reports
```

## CI Hook (beside `agent/qa_playthrough.py`)

Add a step immediately after `agent/qa_playthrough.py` in CI:

```yaml
- name: Federation round-trip tests
  run: python3 agent/qa_fed_roundtrip.py --selftest
```

## Domain Coverage (48)

`argutara-claims`, `argutara-shops`, `argutara-stalls`, `argutara-diplomacy`, `argutara-justice`, `argutara-faith`, `argutara-tutorial`, `argutara-advancements`, `argutara-structures`, `argutara-ambience`, `argutara-schemes`, `argutara-mail`, `argutara-relics`, `argutara-tournaments`, `argutara-characters`, `argutara-calendar`, `argutara-siege`, `argutara-crown`, `argutara-mercenaries`, `argutara-sorcery-spells`, `argutara-dungeon-generator`, `argutara-villager-trades`, `argutara-music-discs`, `argutara-accessibility-audit`, `argutara-dialogue`, `argutara-claim-expansion`, `argutara-director`, `argutara-enchanting`, `argutara-brewing`, `argutara-fishing-loot`, `argutara-mounts`, `argutara-photo-spectator`, `argutara-mmo`, `argutara-hiring`, `price-book`, `argutara-npc-jobs`, `argutara-rune-circuits`, `argutara-rails-carts`, `argutara-worldedit-tools`, `argutara-data-pack-examples`, `argutara-vehicles`, `argutara-blueprints`, `argutara-shader-presets`, `argutara-cosmetics`, `argutara-server-browser`, `argutara-achievements-wiring`, `argutara-seasonal-calendar`, `argutara-mod-browser-curation`.

## Scope Notes / Honest Cuts

- Schnorr cryptographic signing (`sig`) is **shape-validated only** (128 lowercase hex chars); real signing and relay verification run in Gord's relay layer.
- Because this suite runs offline in pure Python stdlib without Godot 4.8 headless, it validates the federation wire contract and reference merge semantics rather than invoking GDScript `selftest()` directly.
