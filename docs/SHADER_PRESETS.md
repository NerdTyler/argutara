# Shader Presets (`shader-presets`)

MIT-licensed, clean-room tiered rendering preset system for Argutara (`godot/scripts/shader_presets.gd`, `class_name ShaderPresets extends RefCounted`).

- Does **not** modify `godot/scripts/main.gd`.
- **Director default:** OFF (`DIRECTOR_DEFAULT_ENABLED := false`).
- **Godot 4.8 `class_name` trap rule:** When preloading from another script, alias the preload constant as `ShaderPresetsMod` so it never shadows `class_name ShaderPresets`.

```gdscript
const ShaderPresetsMod = preload("res://scripts/shader_presets.gd")
```

## Presets & Performance Budgets

| Preset ID | Display Name | Target FPS | Max Draw Calls | Max GPU (ms) | Shadow Res | Volumetrics |
|---|---|---:|---:|---:|---:|:---:|
| `minimal` | Ashveil Minimal | 60 | 400 | 8.0 | 512 | No |
| `low` | Tallow Lantern | 60 | 800 | 12.0 | 1024 | No |
| `balanced` | Ironhearth Balanced (default) | 60 | 1500 | 14.5 | 2048 | No |
| `high` | Duskspire High | 60 | 2600 | 15.5 | 4096 | Yes |
| `cinematic_dark` | Obsidian Vigil | 30 | 4000 | 28.0 | 4096 | Yes |

## Uniform Catalog

| Uniform | Type | Range | Default (`balanced`) | Cost Tier |
|---|---|---:|---:|---|
| `fog_density` | `float` | `0.0 – 0.08` | `0.018` | `low` |
| `rim_light_strength` | `float` | `0.0 – 1.5` | `0.45` | `low` |
| `ember_glow_intensity` | `float` | `0.0 – 2.0` | `0.65` | `low` |
| `shadow_cascades` | `int` | `1 – 4` | `3` | `high` |
| `water_caustic_strength` | `float` | `0.0 – 1.0` | `0.35` | `medium` |
| `vignette_strength` | `float` | `0.0 – 0.6` | `0.22` | `minimal` |
| `ssao_intensity` | `float` | `0.0 – 1.2` | `0.30` | `high` |
| `bloom_intensity` | `float` | `0.0 – 0.9` | `0.18` | `medium` |

## Input Parity (KBM + Controller)

| Action | Keyboard / Mouse | Controller |
|---|---|---|
| Open settings panel | `F7` | `View / Back + Y` |
| Next / Previous preset | `PageUp / ]` / `PageDown / [` | `RB` / `LB` |
| Adjust selected uniform | `Right / +` / `Left / -` | `D-Pad Right` / `D-Pad Left` |
| Auto-detect preset | `A` | `X` |
| Reset uniform overrides | `R` | `Y` |
| Confirm / Close | `Enter / Space` / `Escape` | `A / Cross` / `B / Circle` |

## Federation Sync Contract

- **Event kind:** `30078`
- **Tags:** `[["d", "argutara-shader-presets"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", key], ["actor-npub", npub]]`
- **Content envelope:** `{seq, instance, ts, type, prev, data}`
- **Conflict resolution:** Last-Writer-Wins (`seq > ts > node_id > id`)
- **Deduplication cap:** `MAX_APPLIED_IDS := 8192`
- **Signing:** Schnorr `sig` signing is performed by the relay integration layer (not bundled here).

## Wiring Points (for integrator)

1. Instantiate once in the graphics settings controller via `ShaderPresetsMod.new(node_id, instance_id)`.
2. Call `auto_select_preset(hw_budget)` on first boot when no saved config exists.
3. Pass `get_effective_uniforms()` to the active environment/world shader material pipeline.
4. Bind `get_ui_snapshot()` to the settings overlay and forward `export_preset_event()` / `import_preset_event()` through the Federation relay bus.
5. Persist with `to_dict()` / `from_dict()` inside user settings JSON.

## Headless Self-Test

`ShaderPresets.selftest() -> Array` loads the script dynamically via `load("res://scripts/shader_presets.gd")` using untyped local variables to avoid the Godot 4.8 headless `class_name` trap. Returns an empty `Array` on success.
