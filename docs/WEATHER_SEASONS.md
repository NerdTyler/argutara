# Weather, Seasons & Calendar (`weather-seasons`) Integration Guide

Round 4, Lane 6 — standalone module at `godot/scripts/weather_seasons.gd` (`class_name WeatherSeasons extends RefCounted`).  
Designed for **Gord** to wire cleanly into `godot/scripts/main.gd`, `biome_ambience.gd`, and the federation relay without touching gameplay balance or adding boss spawns.

## Design Rulings Enforced

- **Original dark-fantasy naming** only; zero external franchise/texture-pack references.
- **Infinite map, global deterministic calendar** across `argutara`, `vanilla`, and `hybrid` nodes using pure integer hashing (`(world_seed, world_day, biome_id)`).
- **No bosses / no boss omen spawns.** Omens (`red_moon`, `ash_drift`, `pale_tide`, `hollow_whisper`) alter corruption pressure, visibility, light level, and scatter ambience only.
- **Director auto-run defaults OFF** (`DIRECTOR_AUTO_RUN_DEFAULT := false`).
- **Federation sync-serializable** over Nostr `kind: 30078` with tags `[["d", "argutara-calendar"], ["t", "argutus-fed"], ["node", node_id]]`, `idempotency-key`, `actor-npub`, LWW `seq > ts > node_id > id`, and `MAX_APPLIED_IDS := 8192`.
- **Zero I/O inside the module** (no `FileAccess`, no `user://` paths). Persistence is handled strictly via `to_dict()` / `from_dict()`.

## Godot 4.8 `class_name` Preload Rule

Never shadow `class_name WeatherSeasons` with an identically named `preload()` constant. Always use the renamed preload:

```gdscript
const WeatherSeasonsMod := preload("res://scripts/weather_seasons.gd")
```

Inside any headless `selftest()`, use `load()` and untyped variables (no `WeatherSeasons.new()`):

```gdscript
var _ws_script = load("res://scripts/weather_seasons.gd")
var _ws_results = _ws_script.selftest()
```

## Wiring Points in `godot/scripts/main.gd`

### 1. Member Instance (near top-level systems)

```gdscript
const WeatherSeasonsMod := preload("res://scripts/weather_seasons.gd")

var weather_seasons: RefCounted = null
```

Initialize alongside world seed creation:

```gdscript
weather_seasons = WeatherSeasonsMod.new(world_seed, 28, "argutara", instance_id)
```

### 2. `save_world` (line 11521)

Add the JSON-safe dictionary under `"weather_seasons"`:

```gdscript
if weather_seasons != null:
	save_data["weather_seasons"] = weather_seasons.to_dict()
```

### 3. `load_world` (line 11747)

Restore state safely when present:

```gdscript
if weather_seasons == null:
	weather_seasons = WeatherSeasonsMod.new(world_seed, 28, "argutara", instance_id)
if save_data.has("weather_seasons") and typeof(save_data["weather_seasons"]) == TYPE_DICTIONARY:
	weather_seasons.from_dict(save_data["weather_seasons"])
```

### 4. `sys_selftest` (after line 16006)

Register the headless selftest using `load()` + untyped vars:

```gdscript
var _ws_script = load("res://scripts/weather_seasons.gd")
if _ws_script != null:
	var _ws_checks = _ws_script.selftest()
	for _ws_c in _ws_checks:
		all_results.append(_ws_c)
```

## `biome_ambience.gd` Hook

Call `get_biome_ambience_payload(world_day, biome_id)` when refreshing chunk/zone ambience:

```gdscript
var payload: Dictionary = weather_seasons.get_biome_ambience_payload(current_day, biome_id)
# Keys: world_day, biome_id, season_id, weather_key, weather_label,
#       intensity, visibility_mult, scatter_ambience_intensity,
#       corruption_pressure_delta, light_level_delta, active_event_ids
```

`weather_key` is guaranteed to be one of the 5 `biome_ambience.gd` keys: `clear`, `rain`, `fog`, `storm`, `ashfall`.  
All 8 biomes are supported: `realm_plains`, `taiga`, `marsh`, `highland`, `coast`, `ashland`, `emberdeep`, `hollow`.

## Federation Relay Hook

When publishing a calendar or event-override change:

```gdscript
var env: Dictionary = weather_seasons.export_calendar_event(
	"calendar_state",
	{
		"world_seed": weather_seasons.world_seed,
		"days_per_season": weather_seasons.days_per_season,
		"current_world_day": weather_seasons.current_world_day,
		"director_auto_run": weather_seasons.director_auto_run,
	},
	"",
	local_npub
)
relay.publish_event(env)
```

When receiving a `kind: 30078` event with `["d", "argutara-calendar"]` and `["t", "argutus-fed"]`:

```gdscript
var res: Dictionary = weather_seasons.import_calendar_event(incoming_event)
if res.get("applied", false):
	_refresh_biome_ambience()
```

Supported event `type` values inside `content` JSON `{seq, instance, ts, type, prev, data}`:
- `calendar_state`
- `event_override`
- `event_clear`

LWW tie-breaker order: `seq > ts > node_id > id`. Duplicate `idempotency-key` values are skipped via the bounded FIFO cursor (`MAX_APPLIED_IDS := 8192`).

## Event Catalog Summary

| Category | ID | Season | Day | Duration | Effect |
| --- | --- | --- | --- | --- | --- |
| Festival | `first_hearth` | `thaw` | 1 | 2 | Market +10%, morale, corruption relief |
| Festival | `sunturn_fair` | `highsun` | 14 | 2 | Market +18%, clear weather, travel +6% |
| Festival | `lantern_wake` | `reaping` | 26 | 2 | Market +12%, visibility +8%, corruption relief |
| Festival | `ember_vigil` | `frost` | 15 | 2 | Market +8%, stamina drain -10%, morale |
| Harvest | `green_shoot_tithe` | `thaw` | 21 | 1 | Crop yield +22%, market +14% |
| Harvest | `highsun_sheaf` | `highsun` | 24 | 1 | Crop yield +28%, market +16% |
| Harvest | `great_reaping` | `reaping` | 12 | 3 | Crop yield +45%, market +25% |
| Harvest | `cinder_cellar_day` | `frost` | 6 | 1 | Crop yield +12%, market +20% |
| Omen | `red_moon` | `reaping` | 28 | 1 | Corruption +0.35, visibility -15%, ambience 1.4x |
| Omen | `ash_drift` | `highsun` | 9 | 1 | Forces `ashfall`, visibility -30%, corruption +0.15 |
| Omen | `pale_tide` | `thaw` | 13 | 1 | Forces `fog`, visibility -35%, corruption +0.12 |
| Omen | `hollow_whisper` | `frost` | 27 | 1 | Corruption +0.28, visibility -22%, ambience 1.55x |

## Controller / KBM UI Snapshot

Use `build_calendar_ui_snapshot(world_day, biome_id)` to populate the HUD or calendar panel with season progress, active weather, event badges, modifier chips, `focus_order`, and `controls` bindings (`kbm` + `gamepad`).
