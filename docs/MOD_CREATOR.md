# In-game mod creator wizard

`godot/scripts/mod_creator.gd` (`class_name ModCreator`, extends
`Control`). A form wizard that emits exactly the files a hand-written
mod has — no wizard-only format (the docs/MODDING_EASY.md invariant).
Anything it makes, the player can open, read, and edit.

Status: **module complete + selftested; not yet wired into main.gd**
(Lane D scope). Wiring is below and is a main-lane change.

## The flow

Six steps, step buttons + Back/Next, live validation status under the
form at all times:

1. **Identity** — name, id (blank = slugified from name, editable),
   version `x.y.z`, description, author, side (both/server/client).
2. **Block** — slug, display name, hardness, light level, texture
   (atlas tile), tint color, drops (own id / `argutus:<slug>` /
   `none`), drops count. "Add block" appends; repeat for more.
3. **Item** — slug, name, max stack, food, damage, texture, tint.
4. **Recipe** — slug, output id + count, comma-separated ingredient
   ids (up to 9), bench/furnace toggles.
5. **Mob** — slug, name, health, speed, damage, behavior
   (hostile/passive/neutral/wander), drops, spawn weight.
6. **Preview + Export** — content list, warnings, export path, and
   the full `init.lua` text before anything is written.

Footer: Back / Next / **Export** / **Export + Hot Reload** / Close.

Every interactive control is `focus_mode = FOCUS_ALL`, chained with
focus neighbours in reading order (step buttons → form → footer,
wrapping), and opening grabs focus — keyboard Tab/arrows and
controller d-pad/stick + accept both drive the whole wizard
(both-controls rule).

## Export format

Writes `user://mods/<id>/`:

- `mod.toml` — the manifest the real loader reads
  (`lua_mods.gd scan_mods`/`validate_manifest`), with
  `entry = "init.lua"` so the loader runs `init.lua` instead of its
  `main.lua` default.
- `init.lua` — readable, commented, sandboxed-subset Lua using the
  live API: `argutus.register_block/item/recipe` + `argutus.log`.
  Blocks are placeable, items holdable, recipes craftable, exactly
  as a hand-written mod (docs/MODDING.md registry rules apply: first
  12 mod blocks id-sorted get world slots, rest are save-safe
  placeholders — preview warns past 12 blocks in one mod).

**Mob honesty:** there is no live `register_mob`/`register_entity`
API yet (the entity spec in docs/MODDING_EASY.md is proposed, not
shipped). The mob wizard therefore exports each mob as a preserved
Lua table with the registration call commented out
(`-- argutus.register_mob(mob_<slug>)`) plus a log line, so the mod
loads clean today and the definition survives verbatim for when the
API lands. Preview states this; wizard mobs do **not** spawn in this
build.

Export refuses to overwrite an existing mod folder unless the caller
passes `overwrite = true` (never clobber hand-edited files silently),
and refuses invalid drafts before writing anything.

## Validation (`validate_draft`)

Same checks the loader runs, plus wizard-level ones, all reported as
human-readable lines in the status area:

- manifest shape via `LuaMods.validate_manifest` (id
  `[a-z][a-z0-9_]{1,31}`, version `x.y.z`, side, entry, lengths);
- reserved ids (`argutus`, `minecraft`, …) and collisions with
  installed mod ids passed to `setup()`;
- slug shape `[a-z0-9_-]{1,48}`, duplicate slugs per kind, and
  block/item id collisions (they share one reference space);
- numeric ranges mirroring `lua_mods.gd _register()` (hardness,
  light 0–15, max_stack 1–64, food, damage, counts) plus mob ranges
  and the behavior enum;
- every drops/output/ingredient reference resolves to own content,
  an `argutus:<slug>` vanilla id, or `none` (drops only);
- a contentless mod is not exportable.

## API for main.gd

```gdscript
const ModCreator := preload("res://scripts/mod_creator.gd")
var mod_creator: ModCreator

# once, at startup / first open:
mod_creator = ModCreator.new()
add_child(mod_creator)
mod_creator.setup(installed_mod_ids)  # for collision checks
mod_creator.creator_toggled.connect(func(open): ...)   # mouse capture
mod_creator.export_finished.connect(func(result): ...) # chat feedback
mod_creator.hot_reload_requested.connect(func(dir): _hot_reload_mods())

# open from the Mods menu ("Create mod" button) and/or command:
mod_creator.set_open(true)
```

Pure statics, usable without the panel (agents/tests):
`default_draft()`, `example_draft()`, `slugify(name)`,
`validate_draft(draft, existing_ids) -> Array` (errors),
`preview_data(draft, existing_ids) -> {errors, warnings, ids,
summary_lines, counts, exportable, files, dir}`,
`manifest_text(draft)`, `init_lua_text(draft)`,
`export_files(draft) -> {"mod.toml": text, "init.lua": text}`,
`write_export(draft, base_dir, overwrite, existing_ids) ->
{ok, dir, files, errors}`.

## Hot reload hook names

`ModCreator.HOT_RELOAD_HOOKS = ["reload_user_mods",
"apply_registry", "_apply_registry_to_game"]` — the order main must
run on `hot_reload_requested`:

```gdscript
func _hot_reload_mods() -> void:
	var report: Dictionary = lua_mods.reload_user_mods()
	var applied: Dictionary = lua_mods.apply_registry(vanilla_slug_ids())
	_apply_registry_to_game(lua_mods.registry)
	add_chat("Mods hot-reloaded: %s" % str(report))
```

Note: the existing `/modreload` and `/modcreate` handlers in main.gd
call only `reload_user_mods()` — without the registry re-apply, newly
registered blocks/items/recipes do not reach the game until next
launch. Wiring should route all three through the sequence above.
(Also, `/modcreate`'s template Lua calls bare `register_block(...)`,
which is not in the sandbox API — it should be
`argutus.register_block({id = ..., ...})`, or simply open this
wizard instead.)

## Main wiring checklist (not done in Lane D)

1. Preload + instantiate + `setup()` with installed ids
   (`lua_mods.list_mods()` ids); connect the three signals; mouse
   capture follows `creator_toggled` like the relay mod browser.
2. "Create mod" button on the Mods screen → `set_open(true)`;
   `/modcreate [id]` opens the wizard (prefill id if given) instead
   of writing the template directly; Esc/pause closes it before
   opening the pause menu (same precedence as `relay_mods`).
3. `hot_reload_requested` → the three-hook sequence above; reuse it
   for `/modreload`.
4. Selftest: add `for f in ModCreator.selftest(): failures.append(
   "mod creator: " + f)` beside the `LuaMods.selftest()` loop in
   `run_selftest()`.
5. Screenshot staging (`--shot mods`-style) + Tyler playtest:
   create a block/item/recipe, export + hot reload, place/break/
   craft it in-world, controller-only pass through every step.

## Selftest

`ModCreator.selftest() -> Array` (empty = pass): slugify; example
draft validates and previews (including the mob-not-live warning);
exported `mod.toml` parses + validates through the real loader;
exported `init.lua` runs in the real sandbox and registers
1 block / 1 item / 1 recipe with the mob call commented; each
validation failure class is rejected (bad id, installed-id and
block/item collisions, unresolved ingredient, out-of-range light,
contentless mod, unknown mob behavior); `write_export` writes both
files under a hermetic dir and refuses overwrite without the flag.
Verified headless 2026-12-19 (Godot 4.8): selftest failures `[]`,
plus a GUI smoke walking all six steps asserting non-empty focus
chains of `FOCUS_ALL` controls. In-world place/break/craft after
hot reload is **not** proven until main wiring + playtest.
