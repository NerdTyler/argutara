# Mob AI Polish (`mob-ai-polish`)

**Lane:** Parity Phase, Lane 5 (`contrib/gemini/mob-ai-polish`)  
**Module:** `godot/scripts/mob_ai_polish.gd` (`class_name MobAiPolish extends RefCounted`)  
**License:** MIT / clean-room  
**Base target:** `NerdTyler/argutara` `main` @ `f7bb93a` (`v0.23.18`) — zero edits to `godot/scripts/main.gd`.

## Overview

`MobAiPolish` provides pure-math AI polish specifications and a deterministic steering simulator with no 3D navmesh dependency. It is safe for headless verification, replay testing, and federation policy syncing.

Design guardrails:
- Original dark-fantasy archetypes (`mire_hound`, `ash_reaver`, `briar_cutthroat`, `hollow_warden`, `pale_acolyte`, `cinder_stalker`).
- **No bosses:** `HAS_BOSS := false`; every archetype and federation override enforces `is_boss: false`.
- **No burned coins:** `BURN_BPS := 0`, `BURN_ON_CLAIM := false`.
- **Director default OFF:** `DIRECTOR_DEFAULT_ENABLED := false`.

## Godot 4.8 `class_name` Trap Fix

When preloading this script alongside `class_name MobAiPolish`, always rename the preload constant with the `*Mod` suffix:

```gdscript
const MobAiPolishMod = preload("res://scripts/mob_ai_polish.gd")
```

Inside `static func selftest() -> Array`, use `load("res://scripts/mob_ai_polish.gd")` with untyped variables rather than `MobAiPolish.new()` so headless parsing does not trip on class shadowing.

## Pathfinding Test Cases (Symbolic 2D/3D Grid A*)

`solve_astar(grid, start, goal, opts)` operates on symbolic terrain cells (`open`, `solid`, `hazard`, `water`, `ledge`, `door`, `cliff`) with deterministic tie-breaking (`f`, `h`, `x`, `z`, `y`):

- **Climb height `1`:** Vertical step up is allowed only when `delta_y <= max_climb` (default `1`).
- **Fall-avoidance limit:** Drops exceeding `max_fall` (default `2`) are rejected.
- **Hazard penalty:** Hazard tiles add `hazard_penalty` (default `6.0`, or cell `hazard_cost`) so units detour around spikes/ember vents when a safer path exists; strict avoidance can be toggled via `avoid_hazards_strict`.
- **Water cost:** Traversable with additional cost (`water_cost`, default `2.5`).
- **Door-openable flag:** Closed `door` tiles block movement unless `can_open_doors` is `true` (adds `door_cost`, default `1.5`).
- **Unreachable fallback:** Returns `status: "unreachable_fallback"`, `reachable: false`, `fallback_reason` (`goal_blocked`, `out_of_bounds`, `iteration_cap`, or `no_path`), partial path, and `hold_anchor`.

## Group & Pack Behavior

- **Aggro-share radius:** `evaluate_pack_alerts()` propagates aggro only to units sharing the same `pack_id` within `aggro_share_radius`.
- **Pack alert cooldown:** Per-unit `alert_cooldown_sec` prevents alert spam storms.
- **Flanking slot offsets:** `compute_flanking_slots(target_pos, count, radius, heading)` distributes flankers evenly around the target ring.
- **Leader-follower spacing:** `compute_leader_follower_offset(leader_pos, heading, slot_index, spacing)` assigns staggered rear columns behind the pack leader.

## Flee & Morale Rules

`evaluate_morale(unit, env)` evaluates in priority order:

1. **Leash reset (no healing exploit):** Exceeding `leash_radius` from `spawn_anchor` transitions to `leash_return` with `hp_after == hp`, `no_heal_on_leash: true`, and `regen_suppressed: true`.
2. **HP threshold flee:** Dropping to or below `flee_hp_ratio` triggers `flee` away from the active threat.
3. **Daylight / hearth-torch retreat:** Hollow/undead archetypes (`hollow_warden`, `pale_acolyte`) trigger `retreat_light` when `env.daylight >= light_retreat_threshold` or when within `torch_retreat_radius` of any `env.hearth_torches` position.

## Federation Wire Format

- `kind`: `30078`
- `tags`: `[["d", "argutara-mob-ai-polish"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", ...], ["actor-npub", ...]]`
- Envelope payload: `{seq, instance, ts, type, prev, data}`
- Conflict resolution: Last-Write-Wins (LWW) ordered strictly by `seq > ts > node_id > id`
- Dedup cursor: bounded ring/set capped at `MAX_APPLIED_IDS := 8192`
- Supported event types: `policy_override`, `archetype_tune` (clamped `is_boss = false`), `director_flag`.

## Public API Summary

| Method | Purpose |
| --- | --- |
| `solve_astar(grid, start, goal, opts)` | Deterministic A* path solver with fallback |
| `compute_flanking_slots(target_pos, count, radius, heading)` | Ring slot offsets for flankers |
| `compute_leader_follower_offset(leader_pos, heading, slot_index, spacing)` | Staggered formation offset |
| `evaluate_pack_alerts(units, world_time, opts)` | Aggro-share & cooldown propagation |
| `evaluate_morale(unit, env)` | Leash, HP flee, daylight/hearth-torch retreat |
| `step_ai(state, dt, env)` | Deterministic steering simulator tick |
| `get_default_scenarios()` | Built-in 11-scenario spec catalog |
| `validate_scenarios(scenarios)` | Runs built-in or custom verification suite |
| `build_fed_event(type, data, meta)` / `apply_fed_event(event)` | Federation event packing & LWW apply |
| `to_dict()` / `from_dict(d)` | Full sync-serializable snapshot round-trip |
| `selftest() -> Array` | Headless Godot 4.8-safe self-check |

## Wiring Points (Not Modified in This Patch)

No edits were made to `godot/scripts/main.gd`. When Gord wires this module:

1. Preload via `const MobAiPolishMod = preload("res://scripts/mob_ai_polish.gd")`.
2. Call `MobAiPolishMod.selftest()` inside `sys_selftest`.
3. Optionally route mob steering ticks from your combat/world simulation loop to `step_ai(state, dt, env)` using symbolic terrain slices sampled around active packs.
4. Forward federation `kind: 30078` events tagged `["d", "argutara-mob-ai-polish"]` into `apply_fed_event(event)`.

## Honest Cuts & Verification Status

- Pure-math symbolic grid only: no Godot 3D `NavigationRegion3D` / navmesh baking and no live physics raycasts.
- Godot 4.8 headless binary is not installed in this sandbox; validated via Python static checks only. Run `sys_selftest` locally in Godot 4.8 before merging.
- Schnorr `sig` verification remains in Gord's relay layer (this module handles envelope validation, `idempotency-key` dedup, and LWW ordering).
- `NerdTyler/argutara` live source at `f7bb93a` was unreachable from this offline sandbox; patch targets only new standalone files (`godot/scripts/mob_ai_polish.gd` and `docs/MOB_AI_POLISH.md`).
