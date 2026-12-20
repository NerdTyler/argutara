# Argutara — `npc-needs-jobs` (Round 7, Lane 4)

Clean-room MIT GDScript module implementing NPC needs (`hunger`, `housing`, `rest`, `safety`, `morale` in `0..100`), job assignments (`farmer`, `miner`, `smith`, `mason`, `merchant`, `guard`, `scribe`, `apothecary`), `minute_of_day` (`0..1439`) work schedule integration, wage ledger & arrears tracking, clean unpaid-wage quitting (preserving all personal coins and items), and federation event sync (`kind: 30078`).

- **Branch:** `contrib/gemini/npc-needs-jobs`
- **Base target:** `NerdTyler/argutara` `main` @ `f7bb93a` (`v0.23.18`)
- **Files added:**
  - `godot/scripts/npc_needs_jobs.gd` (`class_name NpcNeedsJobs extends RefCounted`)
  - `docs/NPC_NEEDS_JOBS.md`
- **Files modified:** None (`godot/scripts/main.gd` untouched).

## Godot 4.8 `class_name` Preload Rule

To avoid shadowing `class_name NpcNeedsJobs` in Godot 4.8, preload with the `*Mod` suffix:

```gdscript
const NpcNeedsJobsMod = preload("res://scripts/npc_needs_jobs.gd")
var npc_sim = NpcNeedsJobsMod.new("ironhearth-node-0", actor_npub)
```

Inside `static func selftest() -> Array`, `var _script = load("res://scripts/npc_needs_jobs.gd")` and untyped variables are used (no `NpcNeedsJobs.new()`).

## Verified `argutus-npcs` (`48b6640`) & Argutus Conventions

- **Reputation policy (`"access, never power"`):** `get_access_tier(reputation)` unlocks civic/trade access (`public_square`, `basic_stalls`, `notice_board`, `guild_ledger`, `archive_reading`, `backroom_contracts`, `priority_housing`) and explicitly enforces `power_bonus: 0`.
- **§24.2 local barks:** `build_local_bark()` always emits `bridge_excluded: true`. `export_npc_jobs_event()` sets `barks_bridged: false` and omits bark text; `import_npc_jobs_event()` clears `last_bark` on import.
- **Wage tax routing (`ArgutusSystems.TAX_RATES`):** `fascist` 10%, `monarchy`/`junta`/`theocracy`/`feudal`/`technocracy`/`republic`/`collective` 5%, `oligarchy` 1%, `anarchist`/`warband`/`wilderness` 0%. Paid wages with `tax_rate > 0` reject cleanly (`missing_treasury_recipient`) if no `treasury_id` is supplied.
- **Unpaid-wage quits:** After `quit_missed_threshold` consecutive missed pay periods (default `3`), the NPC drops their job (`job = ""`, `employer_id = ""`, `wage_per_day = 0`), records the quit in `quit_history`, keeps full `wage_arrears` outstanding, and preserves 100% of `personal_coins` and `personal_items`.

## Federation & Safety Invariants

- **Event kind:** `KIND_APP_DATA = 30078`, tags `[["d","argutara-npc-jobs"],["t","argutus-fed"],["t","argutus-npcs"],["node", node_id]]`.
- **Idempotency ring:** `MAX_APPLIED_IDS := 8192` FIFO deduplication set.
- **LWW conflict resolution:** strict `seq > ts > node_id > id` via `compare_lww(a, b)`.
- **Director default:** `director_enabled := false`.
- **Content constraints:** dark fantasy original names, zero bosses, clean-room original assets, MIT clean-room.

## Core API Summary

- `register_npc(params: Dictionary) -> Dictionary`
- `assign_job(npc_id: String, job_id: String, employer_id: String = "", wage_override: int = -1) -> Dictionary`
- `clear_job(npc_id: String, reason: String = "manual") -> Dictionary`
- `set_housing(npc_id: String, home_id: String, quality: float = 85.0) -> Dictionary`
- `adjust_needs(npc_id: String, deltas: Dictionary) -> Dictionary`
- `get_scheduled_activity(npc_id: String, minute: int = -1) -> String`
- `step_minutes(delta_minutes: int, safety_level: float = -1.0) -> Dictionary`
- `build_local_bark(npc_id: String, forced_mood: String = "") -> Dictionary`
- `process_wage_payout(params: Dictionary) -> Dictionary`
- `get_access_tier(reputation: float) -> Dictionary`
- `export_npc_jobs_event(now_ts: int = 0) -> Dictionary`
- `import_npc_jobs_event(ev: Dictionary) -> Dictionary`
- `build_ui_snapshot() -> Dictionary`
- `to_dict() -> Dictionary` / `from_dict(d: Dictionary) -> void`
- `selftest() -> Array`

## Wiring Points (for integrator)

1. Instantiate `NpcNeedsJobsMod.new(node_id, actor_npub)` in the NPC/settlement simulation layer (do not edit `main.gd` directly in this patch).
2. Feed world clock ticks into `step_minutes(delta_minutes, safety_level)` so `minute_of_day` stays synchronized with `citizen-schedules`.
3. Trigger `process_wage_payout(...)` at end-of-day payroll with employer coin payouts and the local regime/treasury ID.
4. Keep `build_local_bark()` strictly local (never publish over Nostr/relay bridge).
5. Publish `export_npc_jobs_event()` over the Nostr relay layer (Schnorr signing lives in Gord's relay layer).
