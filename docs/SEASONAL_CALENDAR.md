# Seasonal Calendar (`seasonal-calendar`)

Round 8, Lane 7 — standalone, MIT-licensed, clean-room module complementing Round 4's `weather_seasons.gd`. It **does not** roll or duplicate weather; it owns the multi-year recurring schedule of festivals, harvest days, markets, remembrances, and omens tied to `SEASONS` (`thaw`, `highsun`, `reaping`, `frost`) and `day_of_season`.

- **Script:** `godot/scripts/seasonal_calendar.gd` (`class_name SeasonalCalendar extends RefCounted`)
- **Branch:** `contrib/gemini/seasonal-calendar`
- **Director:** Defaults **OFF** (`DEFAULT_DIRECTOR_ENABLED := false`)
- **Bosses:** None (omens are atmospheric/curfew/ration advisories only)
- **Original dark-fantasy naming:** Zero third-party voxel/texture pack references

## Godot 4.8 `class_name` Trap Fix

Never shadow `SeasonalCalendar` with a preload constant of the same name. Rename preloads to `SeasonalCalendarMod`:

```gdscript
const SeasonalCalendarMod := preload("res://scripts/seasonal_calendar.gd")
```

Inside `static func selftest() -> Array`, load dynamically with untyped vars:

```gdscript
var _script = load("res://scripts/seasonal_calendar.gd")
var cal = _script.new()
```

## Core APIs

| Method | Purpose |
| --- | --- |
| `calendar_date_for_day(world_day)` | Maps `world_day` to `{year, season, season_index, day_of_season, day_of_year}` |
| `world_day_for_date(year, season, day_of_season)` | Inverse mapping back to integer `world_day` |
| `events_on_day(world_day)` | Returns active recurring + custom events on a day (handles year-wrap durations) |
| `upcoming_events(world_day, horizon_days)` | Sorted countdown list with `days_until`, `occurrence_day`, `occurrence_year`, `is_active` |
| `detect_conflicts(season, day_of_season, year, duration_days, exclude_id)` | Detects overlapping active events (year-aware for one-offs, universal for annuals) |
| `schedule_custom_event(spec, allow_conflict)` | Adds a host/federation custom event with validation and optional conflict rejection |
| `cancel_custom_event(event_id)` / `set_builtin_enabled(event_id, enabled)` | Removes custom events or toggles built-in annual events |
| `poll_reminders(world_day, lead_days)` | Emits deduplicated `upcoming` / `day_of` announcement hook records |
| `build_ui_snapshot(world_day, view_mode, horizon_days, focus_index)` | Returns `agenda` or `grid` view payload with KBM + controller control hints |
| `export_calendar_schedule_event(...)` / `import_calendar_schedule_event(envelope)` | Federation Nostr `kind: 30078` sync with LWW and idempotency dedupe |
| `to_dict()` / `from_dict(data)` | Save/load persistence round-trip |
| `selftest()` | Headless-safe self-test returning `Array` of error strings |

## Federation Wire Format

- `kind`: `30078`
- `tags`: `[["d", "argutara-seasonal-calendar"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem], ["actor-npub", actor_npub]]`
- `content` JSON: `{seq, instance, ts, type, prev, data}`
- Supported `type` values: `custom_schedule`, `custom_cancel`, `builtin_toggle`
- Conflict resolution: Last-Write-Wins ordered by `seq > ts > node_id > id`
- Dedupe window: bounded FIFO at `MAX_APPLIED_IDS := 8192`

## Controls (KBM + Controller Parity)

| Action | KBM | Controller |
| --- | --- | --- |
| Toggle `agenda` / `grid` | `Tab` | `Y` / `Triangle` |
| Navigate entries/days | `Arrow Keys` / `WASD` | `D-Pad` / `Left Stick` |
| Select / inspect | `Enter` | `A` / `Cross` |
| Schedule custom event | `N` | `X` / `Square` |
| Close panel | `Esc` | `B` / `Circle` |

## Wiring Notes (No `main.gd` edits in this patch)

1. Instantiate once alongside `WeatherSeasons` passing the same `days_per_season` (default `28`).
2. Feed the current `world_day` into `poll_reminders(world_day, lead_days)` on day rollover to trigger HUD/bell announcements.
3. Pass `build_ui_snapshot(...)` directly into the calendar panel UI.
4. Route `kind: 30078` events tagged `["d", "argutara-seasonal-calendar"]` into `import_calendar_schedule_event()`.
5. Persist via `to_dict()` / `from_dict()` inside the world save payload.
