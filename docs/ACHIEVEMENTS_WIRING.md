# Achievements Wiring (`achievements-wiring`)

Clean-room MIT event-to-criterion dispatch layer complementing `advancement_tree.gd`. Maps gameplay events to achievement criterion updates, maintains an idempotent reward grant ledger (zero burned coins, required source/grant tags), manages a prioritized toast queue with KBM + controller parity, and emits Nostr-compatible federation sync envelopes for Argutara (`v0.23.18` / `f7bb93a`).

- **Script:** `godot/scripts/achievements_wiring.gd` (`class_name AchievementsWiring extends RefCounted`)
- **Branch:** `contrib/gemini/achievements-wiring`
- **Director default:** OFF (`director_enabled := false`)
- **Boss references:** None (explicitly rejected at registration and dispatch time)
- **Core rule:** Does **not** edit `godot/scripts/main.gd`.

## Godot 4.8 `class_name` Trap Fix

Never shadow `class_name AchievementsWiring` with a `preload` constant of the same name. Always alias the preload as `AchievementsWiringMod`:

```gdscript
const AchievementsWiringMod = preload("res://scripts/achievements_wiring.gd")
var wiring = AchievementsWiringMod.new("node-id", "instance-id", "npub1...")
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/achievements_wiring.gd")` and untyped locals for headless Godot 4.8 safety.

## Supported Gameplay Events

`block_mined`, `item_crafted`, `claim_created`, `trade_completed`, `treaty_signed`, `shrine_cleansed`, `relic_recovered`, `tournament_won`, `quest_completed`, `ruin_explored`, `banner_raised`, `ritual_performed`.

## Default Declarative Bindings

| Event | Achievement | Target | Category | Reward |
| --- | --- | --- | --- | --- |
| `block_mined` | Quarry Hand | 25 | `craft` | 15 coins (`Stonebearer`) |
| `item_crafted` | Hearthwright | 10 | `craft` | 25 coins (`Artisan`) |
| `claim_created` | First Boundary | 1 | `realm` | 20 coins (`Freeholder`) |
| `trade_completed` | Market Charter | 5 | `trade` | 30 coins (`Factor`) |
| `treaty_signed` | Ink and Wax | 1 | `diplomacy` | 35 coins (`Envoy`) |
| `shrine_cleansed` | Ash Banisher | 3 | `faith` | 40 coins (`Warden of Lanterns`) |
| `relic_recovered` | Keeper of Shards | 2 | `lore` | 50 coins (`Archivist`) |
| `tournament_won` | Champion of the Lists | 1 | `valor` | 60 coins (`Tourney Victor`) |
| `quest_completed` | Chronicle Fulfilled | 3 | `quests` | 30 coins (`Oathkeeper`) |

## Core API

- **Bindings & Dispatch:** `register_binding(raw)`, `list_bindings(event_name)`, `dispatch_event(event_name, payload, now_ts, event_id)`, `get_player_progress(player_id)`
- **Idempotent Reward Ledger:** `grant_reward(grant_id, player_id, achievement_id, source_tag, grant_tag, coins, reward_title, items, now_ts)`, `get_reward_ledger()` (requires non-empty `source_tag` & `grant_tag`, enforces `burned_coins == 0`, rejects negative coins)
- **Toast Queue:** `get_toast_queue(include_dismissed)`, `peek_next_toast()`, `dismiss_toast(toast_id, input_mode, reason)` with `title`, `category`, `icon_id`, `duration_sec`, `priority`, `kbm_dismiss`, and `controller_dismiss`
- **UI Snapshot:** `build_ui_snapshot(player_id, input_mode, active_category, focus_index)` (mirrored 8-action KBM + controller bindings)
- **Federation Sync:** `export_achievement_event(event_type, payload, now_ts, idempotency_key)` / `import_achievement_event(event)`
- **Persistence & Test:** `to_dict()` / `from_dict(data)` and `static func selftest() -> Array`

## Federation Wire Format

- **Kind:** `30078`
- **Tags:** `[["d", "argutara-achievements-wiring"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem], ["actor-npub", actor_npub]]`
- **Envelope:** `{seq, instance, ts, type, prev, data}`
- **Dedup & Conflict Resolution:** `MAX_APPLIED_IDS := 8192`, LWW precedence `seq > ts > node_id > id`

## Integration Points (For Integrator / Gord)

1. Preload via `const AchievementsWiringMod = preload("res://scripts/achievements_wiring.gd")` alongside `advancement_tree.gd`.
2. Emit `dispatch_event()` from existing gameplay event hooks without modifying `main.gd`.
3. Drain `get_reward_ledger()` into the economy wallet strictly checking `grant_id` idempotency and non-empty `source_tag` / `grant_tag`.
4. Render `peek_next_toast()` in the HUD toast bar and call `dismiss_toast(toast_id, input_mode)` on timer expiry or user dismiss.
5. Forward incoming `kind: 30078` events tagged `d: "argutara-achievements-wiring"` to `import_achievement_event(event)`.
