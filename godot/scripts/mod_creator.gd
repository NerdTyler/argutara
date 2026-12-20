class_name ModCreator
extends Control

## In-game mod creator wizard (Lane D, v0.23.17).
##
## A form-driven wizard over the SAME files a hand-written mod has —
## no wizard-only format (docs/MODDING_EASY.md invariant). Export
## writes user://mods/<id>/mod.toml (manifest, entry = "init.lua")
## + init.lua using the live sandboxed API in lua_mods.gd:
## argutus.register_block / register_item / register_recipe.
## Anything the wizard makes, the player can open, read, and edit.
##
## Honest cut: there is NO live mob/entity registration API yet
## (docs/MODDING_EASY.md entity spec is proposed, not shipped). The
## mob wizard therefore emits the mob definition as a readable Lua
## table plus a COMMENTED argutus.register_mob(...) call, so the
## exported mod loads clean today and the def is preserved verbatim
## for when the API lands. Preview says this out loud; nothing here
## claims a wizard mob spawns.
##
## This module owns draft state, validation, preview data, export
## text/writing, and the panel. main.gd owns opening it (Mods menu /
## /modcreate), mouse capture, and the hot-reload itself: connect
## hot_reload_requested(dir) to lua_mods.reload_user_mods() followed
## by apply_registry() + _apply_registry_to_game() (reload alone
## does not re-apply content to the game registry).
##
## Every interactive control is focus_mode = FOCUS_ALL and chained
## with focus neighbours, so keyboard (Tab/arrows via ui_*) and
## controller (d-pad/stick ui_* + ui_accept) can drive the whole
## wizard, per the both-controls rule. Opening grabs focus.

signal creator_toggled(open: bool)
signal export_finished(result: Dictionary)
signal hot_reload_requested(mod_dir: String)

const LuaMods := preload("res://scripts/lua_mods.gd")

const MODS_DIR := "user://mods"
const MANIFEST_FILE := "mod.toml"
const ENTRY_FILE := "init.lua"
const API_VERSION := 1
const SIDES := ["both", "server", "client"]
const MOB_BEHAVIORS := ["hostile", "passive", "neutral", "wander"]
const STEPS := ["identity", "block", "item", "recipe", "mob", "preview"]
const STEP_TITLES := {
	"identity": "1. Identity", "block": "2. Block", "item": "3. Item",
	"recipe": "4. Recipe", "mob": "5. Mob", "preview": "6. Preview + Export",
}
## Names the hot-reload path must run, in order, after export.
## main.gd: lua_mods.reload_user_mods() then the registry re-apply.
const HOT_RELOAD_HOOKS := ["reload_user_mods", "apply_registry",
	"_apply_registry_to_game"]
const RESERVED_IDS := ["argutus", "minecraft", "mods", "mod_creator"]
# Ranges mirror lua_mods.gd _register() so the wizard rejects the
# same nonsense the loader would, before writing any file.
const RANGES := {
	"hardness": [0.05, 999.0], "light_level": [0, 15],
	"max_stack": [1, 64], "food": [0, 20], "damage": [0, 50],
	"output_count": [1, 64], "drops_count": [0, 64],
	"health": [1, 1000], "speed": [0.1, 20.0], "mob_damage": [0, 50],
	"spawn_weight": [0, 100],
}

var draft: Dictionary = default_draft()
var existing_ids: Array = [] # installed mod ids (collision check)
var step := "identity"
var last_export: Dictionary = {}

var _panel: PanelContainer
var _form_box: VBoxContainer
var _status: Label
var _step_buttons: Dictionary = {}
var _fields: Dictionary = {} # field name -> Control, current step
var _focus_chain: Array = []

# ---------------------------------------------------------------------------
# Draft shape + pure helpers (static: testable without a scene tree)
# ---------------------------------------------------------------------------

static func default_draft() -> Dictionary:
	return {
		"id": "", "name": "", "version": "0.1.0", "description": "",
		"author": "", "side": "both",
		"blocks": [], "items": [], "recipes": [], "mobs": [],
	}

static func example_draft() -> Dictionary:
	var d := default_draft()
	d["id"] = "emberworks"
	d["name"] = "Emberworks"
	d["description"] = "Made with the in-game mod creator."
	d["blocks"] = [{"slug": "ember_brick", "name": "Ember Brick",
		"hardness": 2.5, "light_level": 9, "texture": "stone",
		"color": "#cc5522", "drops": "emberworks:ember_brick",
		"drops_count": 1}]
	d["items"] = [{"slug": "ember_shard", "name": "Ember Shard",
		"max_stack": 64, "food": 0, "damage": 0, "texture": "gem",
		"color": "#ff7733"}]
	d["recipes"] = [{"slug": "ember_brick_recipe",
		"output": "emberworks:ember_brick", "output_count": 4,
		"ingredients": ["emberworks:ember_shard",
			"emberworks:ember_shard"], "bench": true, "furnace": false}]
	d["mobs"] = [{"slug": "ember_imp", "name": "Ember Imp",
		"health": 12, "speed": 3.2, "damage": 2, "behavior": "hostile",
		"drops": "emberworks:ember_shard", "spawn_weight": 4}]
	return d

## "Ember Works!" -> "ember_works"; "" if nothing usable remains.
static func slugify(text: String) -> String:
	var out := ""
	for i in text.length():
		var c := text.unicode_at(i)
		if c >= 65 and c <= 90:
			c += 32
		if (c >= 97 and c <= 122) or (c >= 48 and c <= 57):
			out += char(c)
		elif out != "" and not out.ends_with("_"):
			out += "_"
	return out.trim_suffix("_").substr(0, 32).trim_suffix("_")

static func _valid_slug(slug: String) -> bool:
	if slug.length() < 1 or slug.length() > 48:
		return false
	for i in slug.length():
		var c := slug.unicode_at(i)
		if not ((c >= 97 and c <= 122) or (c >= 48 and c <= 57)
				or c == 95 or c == 45):
			return false
	return true

static func _check_range(errors: Array, label: String,
		def: Dictionary, field: String, range_key := "") -> void:
	var key := range_key if range_key != "" else field
	if not def.has(field):
		return
	var v: Variant = def[field]
	if typeof(v) != TYPE_INT and typeof(v) != TYPE_FLOAT:
		errors.append("%s: %s must be a number" % [label, field])
		return
	var r: Array = RANGES[key]
	if float(v) < float(r[0]) or float(v) > float(r[1]):
		errors.append("%s: %s must be %s..%s, got %s"
			% [label, field, str(r[0]), str(r[1]), str(v)])

static func _ref_resolves(ref: String, own_ids: Dictionary) -> bool:
	## Own content, any argutus:<slug> vanilla id, or "none" (drops).
	if ref == "none" or ref == "":
		return true
	if own_ids.has(ref):
		return true
	var parts := ref.split(":")
	return parts.size() == 2 and parts[0] == "argutus" \
		and _valid_slug(parts[1])

## Every problem with a draft, human-readable; empty = exportable.
## Same checks the loader runs (manifest shape via LuaMods), plus
## wizard-level ones: id collisions, duplicate content ids, and
## recipe/drop references that resolve to nothing.
static func validate_draft(d: Dictionary,
		p_existing_ids: Array = []) -> Array:
	var errors: Array = []
	var mod_id := str(d.get("id", ""))
	var manifest := {
		"id": mod_id, "name": str(d.get("name", "")),
		"version": str(d.get("version", "0.1.0")),
		"api_version": API_VERSION, "side": str(d.get("side", "both")),
		"dependencies": [], "entry": ENTRY_FILE,
		"description": str(d.get("description", "")),
		"author": str(d.get("author", "")),
	}
	for e in LuaMods.validate_manifest(manifest):
		errors.append("manifest: " + str(e))
	if mod_id in RESERVED_IDS:
		errors.append("id '%s' is reserved" % mod_id)
	if mod_id in p_existing_ids:
		errors.append("a mod with id '%s' is already installed "
			% mod_id + "(pick another id, or export with overwrite)")
	var own_ids := {}
	for kind in ["blocks", "items", "recipes", "mobs"]:
		var seen := {}
		for def_v in d.get(kind, []):
			if typeof(def_v) != TYPE_DICTIONARY:
				errors.append("%s: entry is not a table" % kind)
				continue
			var def: Dictionary = def_v
			var slug := str(def.get("slug", ""))
			var label := "%s '%s'" % [kind.trim_suffix("s"), slug]
			if not _valid_slug(slug):
				errors.append("%s: slug must be [a-z0-9_-]{1,48}" % label)
				continue
			if seen.has(slug):
				errors.append("%s: duplicate slug" % label)
			seen[slug] = true
			# Blocks and items share one reference space (recipes and
			# drops point at either), so their ids must not collide.
			if kind in ["blocks", "items"]:
				var nsid := mod_id + ":" + slug
				if own_ids.has(nsid):
					errors.append("%s: id %s already used by another "
						% [label, nsid] + "block/item")
				own_ids[nsid] = kind
			if kind != "recipes" \
					and str(def.get("name", "")).strip_edges() == "":
				errors.append("%s: needs a display name" % label)
			match kind:
				"blocks":
					_check_range(errors, label, def, "hardness")
					_check_range(errors, label, def, "light_level")
					_check_range(errors, label, def, "drops_count")
				"items":
					_check_range(errors, label, def, "max_stack")
					_check_range(errors, label, def, "food")
					_check_range(errors, label, def, "damage")
				"recipes":
					_check_range(errors, label, def, "output_count")
					if str(def.get("output", "")) == "":
						errors.append("%s: needs an output" % label)
					var ings: Variant = def.get("ingredients", [])
					if typeof(ings) != TYPE_ARRAY or ings.is_empty():
						errors.append("%s: needs at least one ingredient"
							% label)
					elif ings.size() > 9:
						errors.append("%s: at most 9 ingredients (3x3)"
							% label)
				"mobs":
					_check_range(errors, label, def, "health")
					_check_range(errors, label, def, "speed")
					_check_range(errors, label, def, "damage",
						"mob_damage")
					_check_range(errors, label, def, "spawn_weight")
					if str(def.get("behavior", "passive")) \
							not in MOB_BEHAVIORS:
						errors.append("%s: behavior must be one of %s"
							% [label, str(MOB_BEHAVIORS)])
	# References resolve only once every own id is known.
	for def_v in d.get("blocks", []):
		var def: Dictionary = def_v
		var drops := str(def.get("drops", ""))
		if not _ref_resolves(drops, own_ids):
			errors.append("block '%s': drops '%s' resolves to nothing "
				% [str(def.get("slug", "")), drops]
				+ "(own id, argutus:<slug>, or none)")
	for def_v in d.get("recipes", []):
		var def: Dictionary = def_v
		var slug := str(def.get("slug", ""))
		if not _ref_resolves(str(def.get("output", "")), own_ids) \
				or str(def.get("output", "")) == "none":
			errors.append("recipe '%s': output '%s' resolves to nothing"
				% [slug, str(def.get("output", ""))])
		for ing in def.get("ingredients", []):
			if not _ref_resolves(str(ing), own_ids) \
					or str(ing) == "none":
				errors.append("recipe '%s': ingredient '%s' resolves "
					% [slug, str(ing)] + "to nothing")
	for def_v in d.get("mobs", []):
		var def: Dictionary = def_v
		if not _ref_resolves(str(def.get("drops", "")), own_ids):
			errors.append("mob '%s': drops '%s' resolves to nothing"
				% [str(def.get("slug", "")), str(def.get("drops", ""))])
	if (d.get("blocks", []) as Array).is_empty() \
			and (d.get("items", []) as Array).is_empty() \
			and (d.get("recipes", []) as Array).is_empty() \
			and (d.get("mobs", []) as Array).is_empty():
		errors.append("mod has no content yet — add a block, item, "
			+ "recipe, or mob")
	return errors

# ---------------------------------------------------------------------------
# Preview data + export text
# ---------------------------------------------------------------------------

static func preview_data(d: Dictionary,
		p_existing_ids: Array = []) -> Dictionary:
	var mod_id := str(d.get("id", ""))
	var ids: Array = []
	var lines: Array = []
	lines.append("%s  (%s)  v%s" % [str(d.get("name", "?")), mod_id,
		str(d.get("version", "0.1.0"))])
	for kind in ["blocks", "items", "recipes", "mobs"]:
		for def_v in d.get(kind, []):
			var def: Dictionary = def_v
			var nsid := mod_id + ":" + str(def.get("slug", ""))
			ids.append(nsid)
			lines.append("  %s  %s — %s" % [kind.trim_suffix("s"),
				nsid, str(def.get("name", def.get("output", "")))])
	var warnings: Array = []
	if not (d.get("mobs", []) as Array).is_empty():
		warnings.append("Mobs: no live register_mob API yet — mob defs "
			+ "export as preserved Lua tables with the registration "
			+ "call commented out. They will not spawn in this build.")
	if (d.get("blocks", []) as Array).size() > 12:
		warnings.append("More than 12 mod blocks: only the first 12 "
			+ "(id-sorted, across all mods) get real world slots; the "
			+ "rest are save-safe placeholders (docs/MODDING.md).")
	var errors := validate_draft(d, p_existing_ids)
	return {
		"errors": errors, "warnings": warnings, "ids": ids,
		"summary_lines": lines,
		"counts": {"blocks": (d.get("blocks", []) as Array).size(),
			"items": (d.get("items", []) as Array).size(),
			"recipes": (d.get("recipes", []) as Array).size(),
			"mobs": (d.get("mobs", []) as Array).size()},
		"exportable": errors.is_empty(),
		"files": export_files(d),
		"dir": MODS_DIR + "/" + mod_id,
	}

static func _toml_str(s: String) -> String:
	return "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"") \
		.replace("\n", " ") + "\""

static func _lua_str(s: String) -> String:
	return "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"") \
		.replace("\n", "\\n") + "\""

static func _lua_num(v: Variant) -> String:
	if typeof(v) == TYPE_INT:
		return str(v)
	var f := float(v)
	return str(int(f)) if f == floorf(f) else str(f)

## mod.toml manifest text. entry = "init.lua" is what makes the
## loader run init.lua instead of its main.lua default.
static func manifest_text(d: Dictionary) -> String:
	var lines: Array = [
		"# %s — made with the in-game mod creator." % str(d.get("name", "")),
		"# Edit freely; this is a normal Argutara mod folder.",
		"id = " + _toml_str(str(d.get("id", ""))),
		"name = " + _toml_str(str(d.get("name", ""))),
		"version = " + _toml_str(str(d.get("version", "0.1.0"))),
		"api_version = %d" % API_VERSION,
		"side = " + _toml_str(str(d.get("side", "both"))),
		"entry = " + _toml_str(ENTRY_FILE),
		"dependencies = []",
	]
	if str(d.get("description", "")) != "":
		lines.append("description = "
			+ _toml_str(str(d.get("description", ""))))
	if str(d.get("author", "")) != "":
		lines.append("author = " + _toml_str(str(d.get("author", ""))))
	return "\n".join(lines) + "\n"

static func init_lua_text(d: Dictionary) -> String:
	var mod_id := str(d.get("id", ""))
	var out: Array = [
		"-- %s (%s) v%s" % [str(d.get("name", "")), mod_id,
			str(d.get("version", "0.1.0"))],
		"-- Generated by the in-game mod creator; edit freely, then",
		"-- hot-reload with /modreload. Sandboxed Lua subset: no",
		"-- filesystem/network; the argutus table is the whole API.",
		"local mod_id = " + _lua_str(mod_id),
		"",
	]
	for def_v in d.get("blocks", []):
		var def: Dictionary = def_v
		out.append("argutus.register_block({")
		out.append("  id = mod_id .. \":%s\"," % str(def.get("slug", "")))
		out.append("  name = %s," % _lua_str(str(def.get("name", ""))))
		out.append("  hardness = %s," % _lua_num(def.get("hardness", 1.5)))
		out.append("  light_level = %s,"
			% _lua_num(def.get("light_level", 0)))
		if str(def.get("texture", "")) != "":
			out.append("  texture = %s,"
				% _lua_str(str(def.get("texture", ""))))
		if str(def.get("color", "")) != "":
			out.append("  color = %s,"
				% _lua_str(str(def.get("color", ""))))
		if str(def.get("drops", "")) != "":
			out.append("  drops = %s,"
				% _lua_str(str(def.get("drops", ""))))
			out.append("  drops_count = %s,"
				% _lua_num(def.get("drops_count", 1)))
		out.append("})")
		out.append("")
	for def_v in d.get("items", []):
		var def: Dictionary = def_v
		out.append("argutus.register_item({")
		out.append("  id = mod_id .. \":%s\"," % str(def.get("slug", "")))
		out.append("  name = %s," % _lua_str(str(def.get("name", ""))))
		out.append("  max_stack = %s," % _lua_num(def.get("max_stack", 64)))
		if int(def.get("food", 0)) > 0:
			out.append("  food = %s," % _lua_num(def.get("food", 0)))
		if int(def.get("damage", 0)) > 0:
			out.append("  damage = %s," % _lua_num(def.get("damage", 0)))
		if str(def.get("texture", "")) != "":
			out.append("  texture = %s,"
				% _lua_str(str(def.get("texture", ""))))
		if str(def.get("color", "")) != "":
			out.append("  color = %s,"
				% _lua_str(str(def.get("color", ""))))
		out.append("})")
		out.append("")
	for def_v in d.get("recipes", []):
		var def: Dictionary = def_v
		var ings: Array = []
		for ing in def.get("ingredients", []):
			ings.append(_lua_str(str(ing)))
		out.append("argutus.register_recipe({")
		out.append("  id = mod_id .. \":%s\"," % str(def.get("slug", "")))
		out.append("  output = %s," % _lua_str(str(def.get("output", ""))))
		out.append("  output_count = %s,"
			% _lua_num(def.get("output_count", 1)))
		out.append("  ingredients = {%s}," % ", ".join(ings))
		out.append("  bench = %s," % ("true" if def.get("bench", true)
			else "false"))
		out.append("  furnace = %s," % ("true" if def.get("furnace", false)
			else "false"))
		out.append("})")
		out.append("")
	if not (d.get("mobs", []) as Array).is_empty():
		out.append("-- Mobs: no live register_mob API yet (see")
		out.append("-- docs/MODDING_EASY.md). Definitions are preserved")
		out.append("-- below; uncomment the registration when it ships.")
		for def_v in d.get("mobs", []):
			var def: Dictionary = def_v
			var var_name := "mob_" + str(def.get("slug", "mob")) \
				.replace("-", "_")
			out.append("local %s = {" % var_name)
			out.append("  id = mod_id .. \":%s\","
				% str(def.get("slug", "")))
			out.append("  name = %s," % _lua_str(str(def.get("name", ""))))
			out.append("  health = %s," % _lua_num(def.get("health", 10)))
			out.append("  speed = %s," % _lua_num(def.get("speed", 2.0)))
			out.append("  damage = %s," % _lua_num(def.get("damage", 0)))
			out.append("  behavior = %s,"
				% _lua_str(str(def.get("behavior", "passive"))))
			if str(def.get("drops", "")) != "":
				out.append("  drops = %s,"
					% _lua_str(str(def.get("drops", ""))))
			out.append("  spawn_weight = %s,"
				% _lua_num(def.get("spawn_weight", 0)))
			out.append("}")
			out.append("-- argutus.register_mob(%s)" % var_name)
			out.append("argutus.log(%s .. \" defined (mob API pending)\")"
				% (var_name + ".id"))
			out.append("")
	out.append("argutus.log(mod_id .. \" loaded\")")
	return "\n".join(out) + "\n"

## {relative_path: text} — the whole exported mod folder.
static func export_files(d: Dictionary) -> Dictionary:
	return {MANIFEST_FILE: manifest_text(d), ENTRY_FILE: init_lua_text(d)}

## Validate, then write <base_dir>/<id>/{mod.toml,init.lua}.
## Refuses to overwrite an existing mod folder unless overwrite is
## set (wizard invariant: never clobber hand-edited files silently).
## Returns {ok, dir, files:[paths], errors:[...]}.
static func write_export(d: Dictionary, base_dir: String = MODS_DIR,
		overwrite := false, p_existing_ids: Array = []) -> Dictionary:
	var errors := validate_draft(d, [] if overwrite else p_existing_ids)
	var dir := base_dir.path_join(str(d.get("id", "")))
	if not errors.is_empty():
		return {"ok": false, "dir": dir, "files": [], "errors": errors}
	if DirAccess.dir_exists_absolute(dir) and not overwrite \
			and FileAccess.file_exists(dir.path_join(MANIFEST_FILE)):
		return {"ok": false, "dir": dir, "files": [], "errors": [
			"%s already exists — export with overwrite to replace it"
			% dir]}
	DirAccess.make_dir_recursive_absolute(dir)
	var written: Array = []
	var files := export_files(d)
	for rel in files.keys():
		var path := dir.path_join(str(rel))
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			return {"ok": false, "dir": dir, "files": written,
				"errors": ["could not write " + path]}
		f.store_string(str(files[rel]))
		f.close()
		written.append(path)
	return {"ok": true, "dir": dir, "files": written, "errors": []}

# ---------------------------------------------------------------------------
# Panel (Control builder)
# ---------------------------------------------------------------------------

func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	if _panel == null:
		visible = false
		_build_panel()

func setup(p_existing_ids: Array = []) -> void:
	existing_ids = p_existing_ids.duplicate()

func set_open(open: bool) -> void:
	if _panel == null: # opened before _ready (wiring order-proof)
		set_anchors_preset(Control.PRESET_FULL_RECT)
		_build_panel()
	visible = open
	if open:
		_show_step(step)
		_grab_first_focus()
	creator_toggled.emit(open)

func is_open() -> bool:
	return visible

func _build_panel() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	_panel = PanelContainer.new()
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.custom_minimum_size = Vector2(640, 520)
	add_child(_panel)
	var root := VBoxContainer.new()
	_panel.add_child(root)
	var title := Label.new()
	title.text = "Create Mod"
	title.add_theme_font_size_override("font_size", 24)
	root.add_child(title)
	var steps_row := HBoxContainer.new()
	root.add_child(steps_row)
	for s in STEPS:
		var b := _make_button(str(STEP_TITLES[s]))
		var target: String = s
		b.pressed.connect(func() -> void: _show_step(target))
		_step_buttons[s] = b
		steps_row.add_child(b)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)
	_form_box = VBoxContainer.new()
	_form_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_form_box)
	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_status)
	var footer := HBoxContainer.new()
	root.add_child(footer)
	var back := _make_button("Back")
	back.pressed.connect(func() -> void: _step_by(-1))
	footer.add_child(back)
	var next := _make_button("Next")
	next.pressed.connect(func() -> void: _step_by(1))
	footer.add_child(next)
	var export_btn := _make_button("Export")
	export_btn.pressed.connect(func() -> void: _do_export(false))
	footer.add_child(export_btn)
	var reload_btn := _make_button("Export + Hot Reload")
	reload_btn.pressed.connect(func() -> void: _do_export(true))
	footer.add_child(reload_btn)
	var close_btn := _make_button("Close")
	close_btn.pressed.connect(func() -> void: set_open(false))
	footer.add_child(close_btn)

func _make_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	return b

func _add_label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_form_box.add_child(l)
	return l

func _add_field(field: String, label: String, value: String,
		placeholder := "") -> LineEdit:
	_add_label(label)
	var e := LineEdit.new()
	e.text = value
	e.placeholder_text = placeholder
	e.focus_mode = Control.FOCUS_ALL
	_form_box.add_child(e)
	_fields[field] = e
	_focus_chain.append(e)
	return e

func _add_spin(field: String, label: String, value: float,
		min_v: float, max_v: float, step_v := 1.0) -> SpinBox:
	_add_label(label)
	var s := SpinBox.new()
	s.min_value = min_v
	s.max_value = max_v
	s.step = step_v
	s.value = value
	s.focus_mode = Control.FOCUS_ALL
	_form_box.add_child(s)
	_fields[field] = s
	_focus_chain.append(s)
	return s

func _add_option(field: String, label: String, options: Array,
		selected: String) -> OptionButton:
	_add_label(label)
	var o := OptionButton.new()
	for opt in options:
		o.add_item(str(opt))
	o.selected = maxi(0, options.find(selected))
	o.focus_mode = Control.FOCUS_ALL
	_form_box.add_child(o)
	_fields[field] = o
	_focus_chain.append(o)
	return o

func _add_check(field: String, label: String, value: bool) -> CheckBox:
	var c := CheckBox.new()
	c.text = label
	c.button_pressed = value
	c.focus_mode = Control.FOCUS_ALL
	_form_box.add_child(c)
	_fields[field] = c
	_focus_chain.append(c)
	return c

func _field_text(field: String) -> String:
	var c: Control = _fields.get(field)
	return (c as LineEdit).text.strip_edges() if c is LineEdit else ""

func _field_num(field: String) -> float:
	var c: Control = _fields.get(field)
	return (c as SpinBox).value if c is SpinBox else 0.0

func _field_option(field: String) -> String:
	var c: Control = _fields.get(field)
	return (c as OptionButton).get_item_text(
		(c as OptionButton).selected) if c is OptionButton else ""

func _field_check(field: String) -> bool:
	var c: Control = _fields.get(field)
	return (c as CheckBox).button_pressed if c is CheckBox else false

func _step_by(delta: int) -> void:
	var idx := clampi(STEPS.find(step) + delta, 0, STEPS.size() - 1)
	_show_step(STEPS[idx])

## Collect identity fields before leaving that step; content steps
## only mutate the draft through their explicit Add button.
func _collect_identity() -> void:
	if step != "identity" or _fields.is_empty():
		return
	draft["name"] = _field_text("name")
	var typed_id := _field_text("id")
	draft["id"] = typed_id if typed_id != "" \
		else slugify(str(draft["name"]))
	draft["version"] = _field_text("version")
	draft["description"] = _field_text("description")
	draft["author"] = _field_text("author")
	draft["side"] = _field_option("side")

func _show_step(target: String) -> void:
	_collect_identity()
	step = target
	_fields = {}
	_focus_chain = []
	for child in _form_box.get_children():
		child.queue_free()
	for s in STEPS:
		(_step_buttons[s] as Button).disabled = s == step
		_focus_chain.append(_step_buttons[s])
	match step:
		"identity":
			_add_field("name", "Mod name", str(draft["name"]),
				"Emberworks")
			_add_field("id", "Mod id (blank = derive from name)",
				str(draft["id"]), "emberworks")
			_add_field("version", "Version (x.y.z)",
				str(draft["version"]))
			_add_field("description", "Description",
				str(draft["description"]))
			_add_field("author", "Author", str(draft["author"]))
			_add_option("side", "Side", SIDES, str(draft["side"]))
		"block":
			_content_list("blocks")
			_add_field("slug", "Block slug", "", "ember_brick")
			_add_field("name", "Display name", "", "Ember Brick")
			_add_spin("hardness", "Hardness", 1.5, 0.05, 999.0, 0.1)
			_add_spin("light_level", "Light level (0-15)", 0, 0, 15)
			_add_field("texture", "Texture (atlas tile)", "stone")
			_add_field("color", "Tint color (#rrggbb)", "#cc5522")
			_add_field("drops", "Drops (id, argutus:<slug>, or none)",
				"none")
			_add_spin("drops_count", "Drops count", 1, 0, 64)
			_add_add_button("Add block", func() -> Dictionary:
				return {"slug": _field_text("slug"),
					"name": _field_text("name"),
					"hardness": _field_num("hardness"),
					"light_level": int(_field_num("light_level")),
					"texture": _field_text("texture"),
					"color": _field_text("color"),
					"drops": _field_text("drops"),
					"drops_count": int(_field_num("drops_count"))},
				"blocks")
		"item":
			_content_list("items")
			_add_field("slug", "Item slug", "", "ember_shard")
			_add_field("name", "Display name", "", "Ember Shard")
			_add_spin("max_stack", "Max stack (1-64)", 64, 1, 64)
			_add_spin("food", "Food value (0 = not food)", 0, 0, 20)
			_add_spin("damage", "Damage (0 = not a weapon)", 0, 0, 50)
			_add_field("texture", "Texture (atlas tile)", "gem")
			_add_field("color", "Tint color (#rrggbb)", "#ff7733")
			_add_add_button("Add item", func() -> Dictionary:
				return {"slug": _field_text("slug"),
					"name": _field_text("name"),
					"max_stack": int(_field_num("max_stack")),
					"food": int(_field_num("food")),
					"damage": int(_field_num("damage")),
					"texture": _field_text("texture"),
					"color": _field_text("color")},
				"items")
		"recipe":
			_content_list("recipes")
			_add_label("References: your own ids (%s:<slug>) or "
				% str(draft["id"]) + "argutus:<slug> vanilla ids.")
			_add_field("slug", "Recipe slug", "", "ember_brick_recipe")
			_add_field("output", "Output id", "",
				"%s:ember_brick" % str(draft["id"]))
			_add_spin("output_count", "Output count", 1, 1, 64)
			_add_field("ingredients",
				"Ingredients (comma-separated ids, up to 9)", "",
				"%s:ember_shard, %s:ember_shard"
				% [str(draft["id"]), str(draft["id"])])
			_add_check("bench", "Crafting bench", true)
			_add_check("furnace", "Furnace", false)
			_add_add_button("Add recipe", func() -> Dictionary:
				var ings: Array = []
				for piece in _field_text("ingredients").split(","):
					var p := piece.strip_edges()
					if p != "":
						ings.append(p)
				return {"slug": _field_text("slug"),
					"output": _field_text("output"),
					"output_count": int(_field_num("output_count")),
					"ingredients": ings,
					"bench": _field_check("bench"),
					"furnace": _field_check("furnace")},
				"recipes")
		"mob":
			_content_list("mobs")
			_add_label("Note: no live register_mob API yet — mob "
				+ "definitions export preserved in init.lua with the "
				+ "registration commented out; they do not spawn yet.")
			_add_field("slug", "Mob slug", "", "ember_imp")
			_add_field("name", "Display name", "", "Ember Imp")
			_add_spin("health", "Health", 12, 1, 1000)
			_add_spin("speed", "Speed", 3.2, 0.1, 20.0, 0.1)
			_add_spin("damage", "Damage", 2, 0, 50)
			_add_option("behavior", "Behavior", MOB_BEHAVIORS, "hostile")
			_add_field("drops", "Drops (id or none)", "none")
			_add_spin("spawn_weight", "Spawn weight", 4, 0, 100)
			_add_add_button("Add mob", func() -> Dictionary:
				return {"slug": _field_text("slug"),
					"name": _field_text("name"),
					"health": int(_field_num("health")),
					"speed": _field_num("speed"),
					"damage": int(_field_num("damage")),
					"behavior": _field_option("behavior"),
					"drops": _field_text("drops"),
					"spawn_weight": int(_field_num("spawn_weight"))},
				"mobs")
		"preview":
			var preview := preview_data(draft, existing_ids)
			for line in preview["summary_lines"]:
				_add_label(str(line))
			for w in preview["warnings"]:
				_add_label("Warning: " + str(w))
			_add_label("Exports to %s (%s + %s)"
				% [str(preview["dir"]), MANIFEST_FILE, ENTRY_FILE])
			var code := Label.new()
			code.text = str(preview["files"][ENTRY_FILE])
			code.autowrap_mode = TextServer.AUTOWRAP_OFF
			_form_box.add_child(code)
	_refresh_status()
	_chain_focus()

func _content_list(kind: String) -> void:
	var entries: Array = draft.get(kind, [])
	if entries.is_empty():
		_add_label("No %s yet." % kind)
		return
	for def_v in entries:
		var def: Dictionary = def_v
		_add_label("• %s:%s — %s" % [str(draft["id"]),
			str(def.get("slug", "")), str(def.get("name", ""))])

func _add_add_button(text: String, make_def: Callable,
		kind: String) -> void:
	var b := _make_button(text)
	b.pressed.connect(func() -> void:
		var def: Dictionary = make_def.call()
		if str(def.get("slug", "")) == "":
			def["slug"] = slugify(str(def.get("name", "")))
		(draft[kind] as Array).append(def)
		_show_step(step))
	_form_box.add_child(b)
	_focus_chain.append(b)

func _refresh_status() -> void:
	var errors := validate_draft(draft, existing_ids)
	_status.text = "Ready to export." if errors.is_empty() \
		else "Not exportable yet:\n- " + "\n- ".join(errors)

## Chain every focusable control top-to-bottom so controller d-pad /
## keyboard arrows walk the wizard in reading order, wrapping at
## the ends. Step buttons come first, then the form, then footer.
func _chain_focus() -> void:
	var chain: Array = []
	for c in _focus_chain:
		if not is_instance_valid(c) or not c is Control:
			continue
		if (c as Control).focus_mode != Control.FOCUS_ALL:
			continue
		if c is Button and (c as Button).disabled:
			continue
		chain.append(c)
	for i in chain.size():
		var c: Control = chain[i]
		var prev: Control = chain[(i - 1 + chain.size()) % chain.size()]
		var next: Control = chain[(i + 1) % chain.size()]
		c.focus_neighbor_top = c.get_path_to(prev)
		c.focus_neighbor_bottom = c.get_path_to(next)
		c.focus_previous = c.get_path_to(prev)
		c.focus_next = c.get_path_to(next)

func _grab_first_focus() -> void:
	for c in _focus_chain:
		if is_instance_valid(c) and c is Control \
				and not (c is Button and (c as Button).disabled):
			(c as Control).grab_focus.call_deferred()
			return

func _do_export(hot_reload: bool) -> void:
	_collect_identity()
	last_export = write_export(draft, MODS_DIR, false, existing_ids)
	export_finished.emit(last_export)
	if bool(last_export.get("ok", false)):
		_status.text = "Exported to %s" % str(last_export["dir"])
		if hot_reload:
			hot_reload_requested.emit(str(last_export["dir"]))
	else:
		_status.text = "Export failed:\n- " \
			+ "\n- ".join(last_export.get("errors", []))

# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	var check := func(cond: bool, label: String) -> void:
		if not cond:
			failures.append(label)
	check.call(slugify("Ember Works!") == "ember_works", "slugify basic")
	check.call(slugify("  9 Lives  ") == "9_lives", "slugify digits")
	check.call(slugify("!!!") == "", "slugify empty")

	var good := example_draft()
	check.call(validate_draft(good).is_empty(),
		"example draft validates: " + str(validate_draft(good)))
	check.call(not validate_draft(good, ["emberworks"]).is_empty(),
		"installed-id collision rejected")
	var preview := preview_data(good)
	check.call(bool(preview["exportable"]), "preview exportable")
	check.call((preview["warnings"] as Array).size() == 1,
		"mob-not-live warning present")
	check.call((preview["ids"] as Array).size() == 4, "preview ids")

	# Export text round-trips through the real loader: manifest
	# parses + validates, init.lua runs in the sandbox and registers
	# block/item/recipe (mob stays a preserved table, by design).
	var files := export_files(good)
	var manifest := LuaMods.parse_manifest_toml(
		str(files[MANIFEST_FILE]))
	check.call(str(manifest.get("entry", "")) == ENTRY_FILE,
		"manifest entry is init.lua")
	check.call(LuaMods.validate_manifest(manifest).is_empty(),
		"manifest validates: "
		+ str(LuaMods.validate_manifest(manifest)))
	var vm = LuaMods.new()
	var loaded: Dictionary = vm.load_mod(manifest,
		str(files[ENTRY_FILE]))
	check.call(bool(loaded.get("ok", false)),
		"init.lua loads in sandbox: " + str(loaded.get("errors", [])))
	var reg: Dictionary = loaded.get("registered", {})
	check.call((reg.get("blocks", []) as Array).size() == 1,
		"block registered")
	check.call((reg.get("items", []) as Array).size() == 1,
		"item registered")
	check.call((reg.get("recipes", []) as Array).size() == 1,
		"recipe registered")
	check.call(str(files[ENTRY_FILE]).contains(
		"-- argutus.register_mob(mob_ember_imp)"),
		"mob registration commented, def preserved")

	# Validation catches the failure classes, not just the happy path.
	var bad := example_draft()
	bad["id"] = "Bad Id"
	check.call(not validate_draft(bad).is_empty(), "bad id rejected")
	bad = example_draft()
	(bad["items"] as Array).append({"slug": "ember_brick",
		"name": "Clash", "max_stack": 64})
	check.call(not validate_draft(bad).is_empty(),
		"block/item id collision rejected")
	bad = example_draft()
	(bad["recipes"] as Array)[0]["ingredients"] = ["emberworks:nope"]
	check.call(not validate_draft(bad).is_empty(),
		"unresolved ingredient rejected")
	bad = example_draft()
	(bad["blocks"] as Array)[0]["light_level"] = 99
	check.call(not validate_draft(bad).is_empty(),
		"out-of-range light_level rejected")
	bad = default_draft()
	bad["id"] = "empty_mod"
	bad["name"] = "Empty"
	check.call(not validate_draft(bad).is_empty(),
		"contentless mod rejected")
	bad = example_draft()
	(bad["mobs"] as Array)[0]["behavior"] = "friendly"
	check.call(not validate_draft(bad).is_empty(),
		"unknown mob behavior rejected")

	# Write path: real files under a hermetic dir, no silent clobber.
	var base := "user://mod_creator_selftest"
	var result := write_export(good, base, true)
	check.call(bool(result.get("ok", false)),
		"write_export ok: " + str(result.get("errors", [])))
	check.call(FileAccess.file_exists(
		base.path_join("emberworks").path_join(MANIFEST_FILE)),
		"mod.toml written")
	check.call(FileAccess.file_exists(
		base.path_join("emberworks").path_join(ENTRY_FILE)),
		"init.lua written")
	var again := write_export(good, base, false)
	check.call(not bool(again.get("ok", true)),
		"overwrite refused without flag")
	return failures
