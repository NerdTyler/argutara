# Player body (third-person own avatar) — Lane E

Status: **module only, not wired.** `godot/scripts/player_body.gd` is
new in v0.23.17 Lane E; `main.gd` was not touched. Everything below
under "Wiring" is the exact patch for the integrator. Selftest
passes headless (see bottom).

Today F5 cycles `perspective` (0 first / 1 third back / 2 third
front, main.gd `var perspective`) and `update_player()` offsets the
camera 4 m — but there is no body to look at. This module is that
body, built from the player's Minecraft-format skin.

## What it does

- **Avatar from skin texture** — reuses `skins.gd` wholesale:
  `Skins.build_avatar()` (base + overlay layers, classic 4 px /
  slim 3 px arms, legacy 64x32 conversion, HD downscale, cape).
  No new UV/mesh code. Invalid skin falls back to the procedural
  default skin instead of leaving the player bodiless.
- **Pose application** — `update_pose(delta, state)` drives the
  `Skins` pivots (Head/Torso/ArmR/ArmL/LegR/LegL/Cape):
  - walk cycle: leg swing amplitude follows horizontal speed,
    arms counter-swing, phase only advances while swinging so
    stopping eases to neutral; sprint widens, crouch shortens
  - arm swing: right-arm raise→chop→settle (0.28 s) + torso twist,
    retriggerable for mining; `trigger_swing()`
  - crouch: torso leans forward, head/arm pivots drop and shift
    forward (pivots are siblings, so offsets are manual), body
    sinks 0.15 m; blends in/out, no pop
  - swim: whole avatar goes prone (~-76°), freestyle arm windmill,
    flutter kick, head counter-tilts to keep gaze forward
  - air/fall: legs split, arms raise; flying is a half blend
  - head look: pitch + yaw relative to smoothed body yaw
  - cape billow with speed / fall / swim
  - idle breathing (small torso/arm sway)
- **Visibility by camera mode** — `set_camera_mode(perspective)`:
  hidden in first person (0), shown in third back (1) and third
  front (2). Pose still updates while hidden so toggling F5
  mid-stride doesn't pop.
- **Camera wall clearance** — `clear_camera_position(eye, offset,
  solid)` voxel-DDA (Amanatides & Woo) from eye to desired camera
  spot: centre ray + 4 side probes (±0.14 m, near-plane corners),
  stops 0.18 m before the first solid face, never closer than
  0.35 m. `place_camera()` combines offset + clearance + rotation
  and reproduces main's current math exactly (including the
  mode-2 `yaw + PI` flip), so unobstructed framing is unchanged.
- **Hand anchors** — `hand_anchor("r"/"l")` Node3D under each arm
  pivot at the hand, ready for a held-item mesh later.

Conventions match main/skins: node at the player's **feet**
(`player_pos`), faces -Z at yaw 0, `rotation.y = yaw`, pitch > 0
looks up. Limb `rotation.x > 0` swings a hanging limb forward;
torso/head `rotation.x > 0` pitches back/up.

## API

```gdscript
const PlayerBody := preload("res://scripts/player_body.gd")
var player_body = PlayerBody.new()

player_body.refresh_from_user()        # user://skin.png + cape.png,
                                       # default skin fallback
player_body.build(skin_img, cape_img, model, height_m)  # explicit
player_body.build_from_drop(drop)      # Skins.handle_dropped_files()
player_body.set_camera_mode(perspective) -> bool visible
player_body.trigger_swing()            # mine tick / attack
player_body.update_pose(delta, {
    "pos": player_pos, "yaw": yaw, "pitch": pitch,
    "velocity": velocity, "on_ground": on_ground,
    "crouching": sneaking, "swimming": in_water(),
    "sprinting": sprint, "flying": flying,
    "camera_mode": perspective,        # optional; applied if present
    "swing": false,                    # optional edge trigger
})
player_body.place_camera(camera, eye, yaw, pitch,
    Callable(self, "camera_solid"))    # position + rotation
player_body.pose_snapshot()            # QA / agent API dictionary
PlayerBody.selftest() -> Array         # [] = pass
PlayerBody.camera_offset(yaw, pitch, mode, distance)  # static
PlayerBody.clear_camera_position(eye, offset, solid)  # static
```

All `update_pose` state keys are optional except `pos`/`yaw` in
practice; unknown keys are ignored.

## Wiring points in main.gd (integrator patch)

Line numbers are v0.23.17 as inspected; anchor on function names
if parallel lanes shifted them.

1. **Preload + var** — next to `const Skins` (~line 32):
   ```gdscript
   const PlayerBody := preload("res://scripts/player_body.gd")
   var player_body = null
   ```
2. **Create in `_ready()`** — after `camera` is created
   (~line 989 `camera = Camera3D.new()` … `add_child(camera)`):
   ```gdscript
   player_body = PlayerBody.new()
   add_child(player_body)
   player_body.refresh_from_user()
   player_body.set_camera_mode(perspective)
   ```
   (Builds from the saved skin even before a world starts; hidden
   in first person / menu by default mode 0. On dedicated-server
   mode, also `player_body.set_camera_mode(0)` — `update_player`
   never runs there to hide it.)
3. **Per-frame pose + camera** — replace the tail of
   `update_player()` (~lines 2935–2941, the `var eye := …` block):
   ```gdscript
   var eye := player_pos + Vector3(0.0, eye_height, 0.0)
   player_body.update_pose(delta, {
       "pos": player_pos, "yaw": yaw, "pitch": pitch,
       "velocity": velocity, "on_ground": on_ground,
       "crouching": sneaking, "swimming": in_water(),
       "sprinting": sprint, "flying": flying,
       "camera_mode": perspective})
   player_body.place_camera(camera, eye, yaw, pitch,
       Callable(self, "camera_solid"))
   ```
   `sprint` is already a local in `update_player`. This deletes
   the manual perspective-offset math (now `camera_offset()`).
   Note `update_player` is skipped while paused — body freezes
   with the world, correct.
4. **Solid test for clearance** — add near `collides()` (~2751).
   Mirrors `collides_at`'s pass-through list; glass/leaves stay
   solid for the camera (Minecraft behaviour):
   ```gdscript
   func camera_solid(cell: Vector3i) -> bool:
       var block := get_block(cell.x, cell.y, cell.z)
       return block not in [AIR, WATER, LAVA, KELP, THORNBUSH] \
           and crop_species_of(block) < 0
   ```
   Caveat: `get_block` returns AIR for unloaded chunks, so the
   camera can clip at the streaming edge until chunks land.
5. **Swing trigger** — in `update_editing()`, right after
   `breaking`/`placing` are computed (~line 3015), before the
   attack branch (which returns early):
   ```gdscript
   if breaking and not player_body.is_swinging():
       player_body.trigger_swing()
   ```
   Covers mining and `attack_mob` both. (Casting/placing swing
   is a judgement call — not included.)
6. **Skin drop refresh** — in `on_files_dropped()` (~2729),
   inside the `drop.ok` branch next to `player_figure_tex = null`:
   ```gdscript
   player_body.build_from_drop(drop)
   ```
7. **Selftest** — in `sys_selftest()` after `Skins.selftest()`:
   ```gdscript
   failures.append_array(PlayerBody.selftest())
   ```
8. **F5 handler** (~12877) needs no change: `camera_mode` rides
   in the per-frame pose state. Add
   `player_body.set_camera_mode(perspective)` there only if
   instant visibility before the next `update_player` matters.

Remote players still use the placeholder box in `make_avatar()`;
a `PlayerBody` per peer would work later (only pos/yaw/sneak are
synced today — velocity would be derived), but that is out of
Lane E scope.

## Known gaps / judgement calls

- First person hides the whole body, so **no player shadow in
  first person** (Minecraft casts one). Fix later via visual
  layers: body meshes on layer 2, FP camera `cull_mask` without
  layer 2, light still sees it. Not done — one mechanism only.
- No held item / armor rendering on the body yet; hand anchors
  are placed for the held item.
- Crouch/swim offsets are hand-tuned constants, not IK; feet may
  slide slightly. Tyler's playtest is the verdict.
- Camera closer than ~0.53 m to a wall behind the player can
  still clip (min distance 0.35 + pad 0.18); body occludes first.

## `--shot` staging: dimensions QA screenshot patch

Inspected `stage_screenshot()` + the screenshot branch of
`_process()`. Current state:

- `--shot=<name>` (`cli_shot`, parsed ~line 896) supports: `inv`,
  `table`, `edge`, `sky`, `night`, `inventory`, `pause`, `mining`,
  `ground`, biome names (`pine/plains/desert/tundra/swamp/
  darkwood`), `farm`, `plants`, `mobs`, `village`, `dungeon`,
  `machines`, `party`, `coast`, `variants`, `lighting`, `content`,
  `cave`, plus post-stream `lod`, `map`, `mods`, `animals`,
  `chisel`, `stability`, `crack`. Menu shots: `multiplayer`,
  `worlds`, `options`, `identity`, `party`.
- **`emberdeep` / `hollow` are not handled** — they fall through
  every branch and produce the default realm aerial shot
  (`height_at(8,8)+14`, yaw 0.6, pitch -0.55). No dimension QA
  screenshot exists today.
- Capture is at `frame_count == 45` in `_process()`; the
  screenshot branch pins the camera to the eye every frame
  (`camera.position = player_pos + eye_height`,
  `rotation = (pitch, yaw, 0)`) — first person always, so a
  third-person/body shot also needs that branch patched.
- `stage_screenshot()` streams + drains the mesh queue once,
  mid-function (after the `cave` branch); branches after that
  point (`lod`/`map`/…) rely on `_process` streaming during the
  45 frames. A dimension branch must sit **before** that drain:
  `travel_dimension()` clears all chunk nodes, and the drain is
  what rebuilds them synchronously for the shot.

Exact patch — in `stage_screenshot()`, immediately before
`var biome_by_name := {` (~line 13312):

```gdscript
if cli_shot in ["emberdeep", "hollow"]:
    travel_dimension(cli_shot) # clears chunks, streams, boss
    var spot := Vector2i(8, 8)
    if cli_shot == "hollow":
        # Hollow terrain only exists where the isle mask holds
        # (transform_dimension: value_noise(x, z, 48, 1201) > 0.42);
        # spawn column can be void, so search outward for land.
        for radius in range(0, 256, 8):
            var found := false
            for step_i in 24:
                var a := TAU * float(step_i) / 24.0
                var probe := Vector2i(8 + int(cos(a) * radius),
                    8 + int(sin(a) * radius))
                if value_noise(probe.x, probe.y, 48.0, 1201) > 0.5:
                    spot = probe
                    found = true
                    break
            if found:
                break
    player_pos = Vector3(spot.x + 0.5,
        float(height_at(spot.x, spot.y)) + 12.0, spot.y + 0.5)
    yaw = 0.6
    pitch = -0.5
    time_of_day = 0.5
    weather = "clear"
    if content_visuals:
        content_visuals.weather_override = "clear"
    for m in mobs: # boss spawned by travel; keep the shot still
        m["frozen"] = true
    print("screenshot staging: %s at %s" % [cli_shot, spot])
```

Notes on that patch:

- The biome `elif` chain after it won't match `emberdeep`/
  `hollow`, and the mid-function `stream_chunks()` + mesh drain
  then builds the dimension's chunks — no other changes needed
  for a first-person dimension shot.
- Emberdeep needs no spot search: heights are the realm heights,
  blocks recolour (ashstone/ember/lava) in `transform_dimension`.
- Ambience (fog tint, ember/void particles) already keys off
  `content_biome_key()` returning the dimension name, and
  `content_visuals.tick()` runs in screenshot mode — it will
  show. Sky/sun still run the realm day cycle (`update_day_night`
  has no dimension case): noon staging keeps blocks readable,
  but the shot does **not** prove dimension sky. That is a
  separate gap if Tyler wants nether/end skies.
- `travel_dimension()` also swaps `edits` to the dimension's
  saved edits and posts a chat line; in-memory only for the
  shot run (quit at frame 45, before autosave), same as the
  existing farm/lighting staging edits.
- Update the `cli_shot` comment (~line 811) to list
  `emberdeep / hollow`.

For a **third-person body** QA shot (`--shot=body`), additionally:

- Stage branch (anywhere before the drain):
  `place_at_safe_spawn()`, `perspective = 1`, `yaw = 0.6`,
  `pitch = -0.15`.
- Patch the `_process()` screenshot branch (~line 13161) to
  respect perspective instead of pinning first person:
  ```gdscript
  elif screenshot_path != "" and camera:
      var eye := player_pos + Vector3(0.0, eye_height, 0.0)
      player_body.update_pose(1.0 / 60.0, {
          "pos": player_pos, "yaw": yaw, "pitch": pitch,
          "velocity": Vector3(0, 0, -5.5), "on_ground": true,
          "camera_mode": perspective})
      player_body.place_camera(camera, eye, yaw, pitch,
          Callable(self, "camera_solid"))
      # …existing update_editing/update_vitals lines stay
  ```
  Fixed 1/60 delta makes the walk pose at frame 45 deterministic.

## Verification

```
godot --headless --path godot --script <runner calling
    load("res://scripts/player_body.gd").selftest()>
→ PLAYER_BODY_SELFTEST failures=0 []
```

Selftest covers: default-skin + cape build, all six pivots + hand
anchors, visibility in all three modes, walk amp ramp +
counter-swing + idle settle, swing raise + finish, crouch head
drop + torso lean, swim prone, camera offset sides, wall
clearance (axis, diagonal, negative direction, open, invalid
callable), invalid-skin fallback. Not covered: in-world look —
that needs the wiring above plus Tyler's eyes.
