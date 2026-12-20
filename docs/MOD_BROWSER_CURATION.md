# Mod Browser & Curation (`mod-browser-curation`)

Round 8, Lane 8 — standalone, MIT-licensed, clean-room module for relay-sourced mod discovery, trust tiers, SHA-256 verification, weighted curation tallying, and search/filter/sort UI snapshots.

- **Script:** `godot/scripts/mod_browser_curation.gd` (`class_name ModBrowserCuration extends RefCounted`)
- **Branch:** `contrib/gemini/mod-browser-curation`
- **Director:** Defaults **OFF** (`DEFAULT_DIRECTOR_ENABLED := false`)
- **Safety guarantee:** **Never** silently auto-executes or auto-installs mods (`auto_install_allowed: false`, `auto_execute_allowed: false` on every record and snapshot).
- **Bosses:** None
- **Original dark-fantasy naming:** Zero third-party voxel/texture pack references

## Godot 4.8 `class_name` Trap Fix

Never shadow `ModBrowserCuration` with a preload constant of the same name. Rename preloads to `ModBrowserCurationMod`:

```gdscript
const ModBrowserCurationMod := preload("res://scripts/mod_browser_curation.gd")
```

Inside `static func selftest() -> Array`, load dynamically with untyped vars:

```gdscript
var _script = load("res://scripts/mod_browser_curation.gd")
var browser = _script.new()
```

## Listing Schema & Trust Tiers

Listing records store: `mod_id`, `name`, `author_npub`, `version`, `api_version`, `license`, `sha256`, `size_bytes`, `tags`, and `dependencies`.

Trust tiers (`TRUST_TIERS`):

| Tier | Reviewer Weight | Notes |
| --- | --- | --- |
| `verified_core` | `5` | Requires `author_npub` in `verified_core_npubs` |
| `community_reviewed` | `2` | Promoted when weighted endorsements ≥ `6` and weighted reports == `0` |
| `unsigned` | `1` | Default for valid license + valid SHA-256 format |
| `quarantined` | `0` | **Automatic** on license mismatch, invalid SHA-256, hash mismatch, or heavy reports (≥ `5` and exceeding endorsements) |

## Core APIs

| Method | Purpose |
| --- | --- |
| `register_listing(spec)` | Validates metadata, checks license allowlist & SHA-256 format, auto-quarantines on failure |
| `verify_artifact_hash(mod_id, actual_bytes_or_hex, is_prehashed)` | Verifies SHA-256 using `HashingContext.HASH_SHA256` (or pre-hashed hex); auto-quarantines on mismatch |
| `submit_curation_vote(mod_id, reviewer_npub, reviewer_tier, action, reason, ts)` | Records trust-weighted `endorse` / `report` votes (deduped per reviewer) |
| `get_listing(mod_id)` | Returns safe copy with `auto_install_allowed: false` |
| `build_ui_snapshot(query, filters, sort_by, focus_index)` | Search/filter/sort (`trust`, `name`, `endorsements`, `size_bytes`, `version`) with KBM + controller hints |
| `export_mod_listing_event(...)` / `import_mod_listing_event(envelope)` | Federation Nostr `kind: 30078` sync with LWW and idempotency dedupe |
| `to_dict()` / `from_dict(data)` | Save/load persistence round-trip |
| `selftest()` | Headless-safe self-test returning `Array` of error strings |

## Federation Wire Format

- `kind`: `30078`
- `tags`: `[["d", "argutara-mod-browser-curation"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem], ["actor-npub", actor_npub]]`
- `content` JSON: `{seq, instance, ts, type, prev, data}`
- Supported `type` values: `listing_upsert`, `curation_vote`
- Conflict resolution: Last-Write-Wins ordered by `seq > ts > node_id > id`
- Dedupe window: bounded FIFO at `MAX_APPLIED_IDS := 8192`

## Controls (KBM + Controller Parity)

| Action | KBM | Controller |
| --- | --- | --- |
| Search | `/` | `View` / `Share` |
| Navigate listings | `Arrow Keys` / `WASD` | `D-Pad` / `Left Stick` |
| Inspect details | `Enter` | `A` / `Cross` |
| Cycle sort mode | `S` | `Y` / `Triangle` |
| Endorse | `E` | `RB` / `R1` |
| Report | `R` | `LB` / `L1` |
| Close panel | `Esc` | `B` / `Circle` |

## Wiring Notes (No `main.gd` edits in this patch)

1. Instantiate `ModBrowserCurationMod.new(node_id, instance_id, core_npubs)` inside the mod manager service.
2. Route relay `kind: 30078` events tagged `["d", "argutara-mod-browser-curation"]` into `import_mod_listing_event()`.
3. Always call `verify_artifact_hash()` on downloaded bytes before allowing explicit user-confirmed enablement.
4. Feed `build_ui_snapshot(...)` directly into the mod browser UI panel.
5. Persist cached listings and votes via `to_dict()` / `from_dict()`.
