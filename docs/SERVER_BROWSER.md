# Server Browser (`server-browser`)

Clean-room MIT module providing relay-sourced server and party finder listings, presence heartbeat expiry, multi-filter and sort queries, KBM + controller UI snapshots, and Nostr-compatible federation sync envelopes for Argutara (`v0.23.18` / `f7bb93a`).

- **Script:** `godot/scripts/server_browser.gd` (`class_name ServerBrowser extends RefCounted`)
- **Branch:** `contrib/gemini/server-browser`
- **Director default:** OFF (`director_enabled := false`)
- **Boss references:** None
- **Core rule:** Does **not** edit `godot/scripts/main.gd`.

## Godot 4.8 `class_name` Trap Fix

Never shadow `class_name ServerBrowser` with a `preload` constant of the same name. Always alias the preload as `ServerBrowserMod`:

```gdscript
const ServerBrowserMod = preload("res://scripts/server_browser.gd")
var browser = ServerBrowserMod.new("node-id", "instance-id", "npub1...")
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/server_browser.gd")` and untyped locals to stay safe in headless Godot 4.8 runs.

## Listing Schemas

### Server Record

| Field | Type | Notes |
| --- | --- | --- |
| `server_id` | `String` | Sanitized lowercase key |
| `name` | `String` | Display name (dark fantasy original realms, e.g., *Oakhaven Keep*, *Vaelor Reach*, *Ashenmire Ward*) |
| `node_type` | `String` | `"argutara"`, `"vanilla"`, or `"hybrid"` |
| `region` | `String` | Normalized region slug (`na-east`, `eu-central`, etc.) |
| `version` | `String` | Game version string (default `0.23.18`) |
| `mode` | `String` | `survival`, `realm`, `chronicle`, `skirmish`, `sanctuary`, `coop` |
| `player_count` / `player_cap` / `open_slots` | `int` | Clamped to `[0, cap]` |
| `tags` | `Array` | Up to 12 deduplicated lowercase tags |
| `ping_ms` | `int` | `>= 0` or `-1` when unmeasured |
| `federated` | `bool` | Defaults to `node_type != "vanilla"` |
| `last_seen_ts` | `int` | Unix timestamp used by `prune_stale()` |

### Party Finder Record

Supports `party_id`, `host_id`, `title`, `server_id`, `mode`, `region`, `max_size` (`2..16`), `members`, `open_slots`, `pending_requests`, `invited_ids`, `tags`, `federated`, `status` (`open` / `full` / `closed`), and `last_seen_ts`.

## Core API

- **Servers & Presence:** `upsert_server(raw, now_ts)`, `record_heartbeat(server_id, now_ts, player_count, ping_ms)`, `remove_server(server_id)`, `get_server(server_id)`, `prune_stale(now_ts, ttl_sec)`
- **Queries:** `query_servers(filters, sort_by)` supporting `federated_only`, `node_type`, `mode`, `region`, `open_slots_only`, `min_open_slots`, `max_ping_ms`, `tag`/`tags`, and `query`; sorts by `ping`, `players`, `open_slots`, `recent`, or `name` (plus `sort_desc`)
- **Party Finder:** `upsert_party(raw, now_ts)`, `get_party(party_id)`, `query_parties(filters)`, `request_join_party(party_id, player_id, note, now_ts)`, `invite_to_party(party_id, host_id, target_id, now_ts)`, `accept_party_member(party_id, actor_id, player_id, now_ts)`, `leave_party(party_id, player_id, now_ts)`, `close_party(party_id, actor_id, now_ts)`
- **UI Snapshot (KBM + Controller Parity):** `build_ui_snapshot(filters, input_mode, sort_by, focus_index, active_tab)` returns mirrored 11-action binding maps for both `"kbm"` and `"controller"`.
- **Federation Sync:** `export_listing_event(event_type, payload, now_ts, idempotency_key)` / `import_listing_event(event)`
- **Persistence & Test:** `to_dict()` / `from_dict(data)` and `static func selftest() -> Array`

## Federation Wire Format

- **Kind:** `30078`
- **Tags:** `[["d", "argutara-server-browser"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem], ["actor-npub", actor_npub]]`
- **Envelope:** `{seq, instance, ts, type, prev, data}`
- **Dedup & Conflict Resolution:** `MAX_APPLIED_IDS := 8192`, LWW precedence `seq > ts > node_id > id`

## Integration Points (For Integrator / Gord)

1. Preload via `const ServerBrowserMod = preload("res://scripts/server_browser.gd")` in the multiplayer UI panel controller or relay client bridge.
2. Forward incoming `kind: 30078` events tagged `d: "argutara-server-browser"` to `import_listing_event(event)`.
3. Schedule `prune_stale()` on a periodic UI/network timer (default TTL `180s`).
4. Pass active player input device (`"kbm"` or `"controller"`) into `build_ui_snapshot()` to keep prompt glyphs and focus navigation in parity.
5. Schnorr `sig` verification/signing remains in the relay layer.
