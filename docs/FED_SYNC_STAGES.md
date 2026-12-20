# Federation Sync Stages (`fed-sync-stages`)

**Lane:** Parity Phase, Lane 6 (`contrib/gemini/fed-sync-stages`)  
**Module:** `godot/scripts/fed_sync_stages.gd` (`class_name FedSyncStages extends RefCounted`)  
**License:** MIT / clean-room  
**Base target:** `NerdTyler/argutara` `main` @ `f7bb93a` (`v0.23.18`) — zero edits to `godot/scripts/main.gd`.

## Overview

`FedSyncStages` defines a deterministic, three-stage federation sync contract for faction state across federated servers:

1. **Stage 1 — Roster:** Unitary faction membership across `argutara`, `vanilla`, and `hybrid` modes (`npub`-keyed members, rank, role, `faction_create`, `faction_mode`, `member_join`, `member_leave`, `member_promote`, and strict single-faction membership guard).
2. **Stage 2 — Claims:** Chunk-set ownership (`cx,cz`), `home` chunk protection (cannot be overclaimed or released while other claims exist), enclave allowance & tagging, upkeep status (`current`, `grace`, `delinquent`, `forfeitable`) with zero burned coins, and overclaim dispute resolution via LWW (`seq > ts > node_id > id`).
3. **Stage 3 — Diplomacy:** Canonical sorted pair keys (`faction_a|faction_b` where `a <= b`), relations (`neutral`, `truce`, `ally`, `vassal`, `war`), and validated war/peace/treaty transitions.

Design guardrails:
- Original dark-fantasy example factions (`ash_vigil`, `thorn_compact`).
- **No bosses:** `HAS_BOSS := false`.
- **No burned coins:** `BURN_BPS := 0`, `BURN_ON_CLAIM := false`, `burned_coins := 0`.
- **Director default OFF:** `DIRECTOR_DEFAULT_ENABLED := false`.

## Godot 4.8 `class_name` Trap Fix

When preloading this script alongside `class_name FedSyncStages`, always rename the preload constant with the `*Mod` suffix:

```gdscript
const FedSyncStagesMod = preload("res://scripts/fed_sync_stages.gd")
```

Inside `static func selftest() -> Array`, use `load("res://scripts/fed_sync_stages.gd")` with untyped variables rather than `FedSyncStages.new()`.

## Explicit Divergence & Open-Ruling Flags

Per strict parity discipline, every area that could not be verified directly against `NerdTyler/Argutus-factions` (`24fd1d2`) and `docs/FEDERATION.md`—or remains pending Tyler's ruling—is flagged explicitly in `DIVERGENCE_FLAGS` rather than guessed:

| Flag ID | Stage | Status | Detail |
| --- | --- | --- | --- |
| `diplomacy_auto_peace` | `diplomacy` | `open_tyler_ruling` | Auto-peace timers/transitions after inactivity are flagged pending Tyler's ruling; `AUTO_PEACE_DEFAULT_ENABLED := false`. |
| `argutus_factions_24fd1d2_unreadable` | `all` | `external_verification_required` | `NerdTyler/Argutus-factions` @ `24fd1d2` and `docs/FEDERATION.md` were unreachable from this offline sandbox; Gord must diff-check field names before merge. |
| `relay_schnorr_sig_external` | `all` | `relay_layer_responsibility` | Nostr Schnorr `sig` verification remains in Gord's relay layer. |
| `enclave_policy_configurable` | `claims` | `needs_parity_check` | `allow_enclaves` defaults to `true` with explicit `is_enclave` tagging; verify exact default against `24fd1d2`. |
| `upkeep_burn_disabled` | `claims` | `argutara_rule_enforced` | `BURN_BPS := 0` and `BURN_ON_CLAIM := false`; upkeep delinquency marks status `forfeitable` without burning coins. |

## Federation Wire Format

- `kind`: `30078`
- `tags`: `[["d", "argutara-fed-sync-stages"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", ...], ["actor-npub", ...]]`
- Envelope payload: `{seq, instance, ts, type, prev, data}`
- Conflict resolution: Last-Write-Wins (LWW) strictly ordered `seq > ts > node_id > id`
- Dedup cursor: bounded ring/set capped at `MAX_APPLIED_IDS := 8192`

## Public API Summary

| Method | Purpose |
| --- | --- |
| `apply_stage_batch(events)` | Partitions & replays events in order: Roster -> Claims -> Diplomacy |
| `apply_fed_event(event)` | Validates and applies a single `kind: 30078` event with LWW & dedup |
| `build_fed_event(type, data, meta)` | Packs a federation event envelope |
| `validate_integrity()` | Cross-stage referential integrity validator |
| `get_divergence_flags()` | Returns explicit list of open rulings & readability gaps |
| `to_dict()` / `from_dict(d)` | Full sync-serializable state round-trip |
| `selftest() -> Array` | Headless Godot 4.8-safe self-check |

## Wiring Points (Not Modified in This Patch)

No edits were made to `godot/scripts/main.gd`. When Gord wires this module:

1. Preload via `const FedSyncStagesMod = preload("res://scripts/fed_sync_stages.gd")`.
2. Call `FedSyncStagesMod.selftest()` inside `sys_selftest`.
3. Route incoming federation `kind: 30078` batches into `apply_stage_batch(events)` after relay Schnorr `sig` verification.
4. Expose `validate_integrity()` and `get_divergence_flags()` to QA/diagnostic commands.

## Honest Cuts & Verification Status

- `NerdTyler/Argutus-factions` @ `24fd1d2` and `docs/FEDERATION.md` (and `NerdTyler/argutara` @ `f7bb93a`) were unreachable from this offline sandbox; no field names or auto-peace timers were guessed silently.
- Godot 4.8 headless binary is not installed in this sandbox; validated via Python static checks only. Run `sys_selftest` locally in Godot 4.8 before merging.
- Nostr Schnorr `sig` signing/verification stays in Gord's relay layer.
