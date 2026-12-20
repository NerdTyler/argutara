# Argutara Photo & Spectator (`godot/scripts/photo_spectator.gd`)

Round 6, Lane 8 standalone module. Adds a camera mode state machine, linear and Catmull-Rom spline camera path keyframes, dark-fantasy photo filter/exposure/DOF presets, replay marker recording/seeking, KBM/controller/touch/VR parity hints, and federation-sync-serializable replay marker events.

## Preload Convention (Godot 4.8 `class_name` Trap Fix)

Never shadow `class_name PhotoSpectator` with a `const PhotoSpectator := preload(...)`. Always alias the preload with the `*Mod` suffix:

```gdscript
const PhotoSpectatorMod := preload("res://scripts/photo_spectator.gd")
var cam_sys = PhotoSpectatorMod.new("realm-01", "node-west")
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/photo_spectator.gd")` and untyped variables (no `PhotoSpectator.new()`).

## Camera Mode State Machine

Modes: `play`, `photo_free`, `spectator_follow`, `path_preview`.

- Director mode defaults OFF (`director_enabled := false`).
- `spectator_follow` requires a non-empty `target_id` (or an existing `follow_target_id`).
- Returning to `play` restores `hud_hidden = false`.

## Camera Path Keyframes

- `add_keyframe(t, position, rotation, fov, custom_id)` (capped at `MAX_KEYFRAMES := 128`, sorted ascending by `t`).
- `remove_keyframe(kf_id)` / `clear_keyframes()` / `list_keyframes()` / `get_path_duration()`.
- `sample_camera_at(t, override_interp)` is pure math returning `{ok, position, rotation, fov, t, segment_index, interpolation}`. Supports `linear` and `catmull_rom` interpolation with shortest-arc degree angle interpolation and FOV clamped to `20.0..110.0`.

## Filter, Exposure & DOF Presets

| Preset ID | Name | Exposure (EV) | Contrast | Saturation | DOF |
| --- | --- | --- | --- | --- | --- |
| `natural_hearth` | Natural Hearth | `0.0` | `1.00` | `1.00` | Off |
| `ashen_chronicle` | Ashen Chronicle | `-0.25` | `1.18` | `0.58` | On (`f/2.8`) |
| `iron_dusk` | Iron Dusk | `-0.40` | `1.24` | `0.72` | On (`f/4.0`) |
| `moonlit_vellum` | Moonlit Vellum | `+0.15` | `1.08` | `0.45` | On (`f/3.5`) |
| `crimson_eclipse` | Crimson Eclipse | `-0.55` | `1.30` | `0.85` | On (`f/2.0`) |
| `gilded_sepia` | Gilded Sepia | `+0.05` | `1.12` | `0.38` | Off |
| `frost_vigil` | Frost Vigil | `+0.30` | `1.06` | `0.65` | On (`f/4.5`) |

## Replay Markers

- `add_marker(ts, label, actor_npub, category, camera_snap, custom_id)` (capped at `MAX_MARKERS := 256`, sorted by `ts`).
- `list_markers(category_filter)` / `seek_marker(marker_id)` / `remove_marker(marker_id)`.

## Controls Parity & Defaults

- Drop key in `play` mode: `G` (preserved, never hijacked).
- KBM: `P` photo mode, `O` spectator, `WASD` move, `E`/`Q` elevate/descend, `K` add keyframe, `Enter` preview path, `M` add marker, `F1` toggle HUD, `Tab` cycle filter, `G` drop item.
- Controller: `Share/View + LB` photo, `Share/View + RB` spectator, sticks move/look, `RT`/`LT` elevate/descend, `Y`/`Triangle` add keyframe, `Start`/`Menu` preview path, D-Pad Down add marker, `R3` toggle HUD, D-Pad Right cycle filter.
- Touch & VR parity notes are exposed via `get_controls_hints()`.

## Federation Sync Format

- Event kind: `30078`
- Tags: `[["d", "argutara-photo-spectator"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", ...], ["actor-npub", ...]]`
- Payload: `{seq, instance, ts, type, prev, data: {stream_id, markers, active_filter_id, interpolation_mode}}`
- Deduplication cap: `MAX_APPLIED_IDS := 8192`
- Conflict resolution: Last-Write-Wins ordered strictly by `seq > ts > node_id > id`

## Recommended Wiring Points (For Integrator Only — `main.gd` Untouched)

1. Instantiate `PhotoSpectatorMod.new(instance_id, node_id)` on camera rig initialization.
2. Apply `sample_camera_at(playback_t)` to the active `Camera3D` transform and FOV during `path_preview`.
3. Map `get_active_filter_spec()` into the `WorldEnvironment` / `CameraAttributesPractical` post-process stack.
4. Wire `export_replay_markers_event(...)` and `import_replay_markers_event(...)` to the relay `kind: 30078` `argutara-photo-spectator` handler.
5. Persist `to_dict()` / `from_dict()` in local session or replay metadata files.
