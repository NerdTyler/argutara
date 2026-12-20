# Biome Ambience Integration Guide (`godot/scripts/biome_ambience.gd`)

Standalone module for **Remaining Lane 7** — per-biome ambience tables and pure-math mix resolver across all 8 Argutara biomes (`realm_plains`, `taiga`, `marsh`, `highland`, `coast`, `ashland`, `emberdeep`, `hollow`).

Branch: `contrib/gemini/biome-ambience` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`** (integrator's file).

## Exact Wiring Points for Gord (`godot/scripts/main.gd` @ `f7bb93a`)

### 1. Preload & instance (near lines 30–37 — DO NOT shadow `class_name`!)
```gdscript
const BiomeAmbienceMod := preload("res://scripts/biome_ambience.gd")
var biome_ambience := BiomeAmbienceMod.new()
var current_amb_mix: Dictionary = {}
```

### 2. Ambience tick hook (beside `world_life.ambience_rig_update` at line 13449 & `polish_systems.gd` mixer)
```gdscript
var target_mix := biome_ambience.resolve_mix(
	biome_name, current_minute_of_day, current_weather,
	corruption_level, is_underground)
current_amb_mix = BiomeAmbienceMod.step_mix(current_amb_mix, target_mix, delta, 2.5)
# Feed bed_cue_id, weather_cue_id, tension_cue_id, gain_db, lowpass_hz, reverb_room,
# and scatter pool into the AudioStreamPlayer / synth rig.
```

### 3. Relay sync hook (`kind: 30078`, `d=argutara-ambience`)
```gdscript
var ev := biome_ambience.export_ambience_event({"ts": now_ms})
# On incoming Schnorr-verified relay event:
var ires := biome_ambience.import_ambience_event(remote_ev)
```

### 4. Save / load (`save_world` line 11521, `load_world` line 11747)
```gdscript
payload["biome_ambience"] = biome_ambience.to_dict()
# On load:
if payload.has("biome_ambience"):
	biome_ambience.from_dict(payload["biome_ambience"])
```

### 5. Register `selftest()` in `sys_selftest()` (lines 15993–16007)
Add directly after `ModCreator.selftest()` (line 16006):
```gdscript
	var biome_amb_script = load("res://scripts/biome_ambience.gd")
	failures.append_array(biome_amb_script.selftest())
```

## Design & Federation Rulings Checklist
- All 8 biomes match `content_packs.gd` with original dark-fantasy cue IDs.
- Zero copied assets/sounds, zero combat-music cues, Director auto-run default OFF.
- Pure math (`resolve_mix()` / `step_mix()`) — zero `AudioServer` or `FileAccess` dependencies.
- Godot 4.8 `class_name` trap avoided (`BiomeAmbienceMod` preload + `load()` in `selftest()`).
- `godot/scripts/main.gd` untouched.
