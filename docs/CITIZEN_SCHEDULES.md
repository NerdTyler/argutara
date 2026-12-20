# Citizen Schedules Integration Guide (`godot/scripts/citizen_schedules.gd`)

Standalone module for Lane 1 remainder ("Argutus in-world depth") — `docs/QUEUE.md` gap:
> *"ECS citizens materialize bodies via `on_promote`/`on_demote`; seed citizens per region as sites enter range"*

Branch: `contrib/gemini/citizen-schedules` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`** (integrator's file).

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)

### 1. Preload & instance (near lines 30–37, or beside `Systems` at lines 380–381)
```gdscript
const CitizenSchedules := preload("res://scripts/citizen_schedules.gd")
var citizen_schedules := CitizenSchedules.new()
```

### 2. Seed citizens from `SiteGen` villages (when sites enter range)
Each `SiteGen` village dict provides `id`, `pos: Vector2i`, `faction`, and `citizens` (`name`, `job`, etc.). Register them with `home`/`work`/`market`/`tavern`/`plaza`/`shelter` anchors derived from `village["pos"]`.

### 3. Tick hook (world clock `minute_of_day` `0..1439`)
```gdscript
var target := citizen_schedules.resolve_target(citizen_id, current_minute_of_day)
# Move materialized NPC body toward target["target_pos"] (Vector2i(x, z))
```
Call `citizen_schedules.set_alert_mode("storm" | "raid" | "emergency" | "")` during weather/raid events so non-guards take shelter while guards hold the plaza during raids.

### 4. `on_promote` / `on_demote` bridge (closes `0` hits in `main.gd`)
```gdscript
# When EcsRtsim promotes a citizen into simulation range:
var plan := citizen_schedules.on_promote(citizen_id, current_minute_of_day)
if bool(plan["ok"]):
	# Spawn/materialize NPC body at plan["target_pos"]

# When demoted out of range:
citizen_schedules.on_demote(citizen_id)
# Despawn NPC body, retain schedule state.
```

### 5. Save / load (`save_world` line 11521, `load_world` line 11747)
```gdscript
payload["citizen_schedules"] = citizen_schedules.to_dict()
# On load:
if payload.has("citizen_schedules"):
	citizen_schedules.from_dict(payload["citizen_schedules"])
```

### 6. UI snapshot (controller + KBM parity)
`citizen_schedules.build_citizen_ui_snapshot(citizen_id, current_minute_of_day)` returns `current_activity`, `target_pos`, `initial_focus_index`, `controls`, and ordered daily `rows`.

### 7. Register `selftest()` in `sys_selftest()` (lines 15993–16007)
Add directly after `ModCreator.selftest()` (line 16006):
```gdscript
	failures.append_array(CitizenSchedules.selftest())
```

## Design Rulings Checklist
- Infinite map (`Vector2i(x, z)` coordinates, no map bounds).
- Director auto-run default OFF (`director_enabled := false`).
- Zero bosses, MIT/clean-room only, `godot/scripts/main.gd` untouched.
