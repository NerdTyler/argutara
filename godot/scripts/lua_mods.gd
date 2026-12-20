class_name LuaMods
extends RefCounted

## Sandboxed Lua-subset mod runtime (Lane A, v0.23.0).
##
## A clean-room tree-walking interpreter for a practical Lua subset,
## written in GDScript so mods run everywhere the client runs (web
## included) with no native dependency. Mods get NO filesystem, NO
## network, NO OS access: the only way out of the sandbox is the host
## API dictionary the caller passes in. Every run is bounded by an
## instruction quota, a call-depth cap, and source/string/table size
## caps, so a hostile or buggy mod errors out instead of hanging the
## game.
##
## Supported subset (Lua 5.x flavoured):
##   - nil / true / false, integer + float numbers, strings ('..',
##     "..", [[..]]), tables {1, 2, k = v, [expr] = v} (1-based)
##   - local / global variables, multiple assignment (local a, b = 1, 2)
##   - arithmetic + - * / // % ^, concat .., length #, comparisons
##     == ~= < <= > >=, logic and / or / not (short-circuit, Lua
##     truthiness: only nil and false are false)
##   - if / elseif / else, while, repeat / until, numeric for
##     (with step), generic for over pairs() / ipairs() / a table,
##     do / end, break, return
##   - functions: local function, function name(), anonymous
##     function() .. end, closures with upvalues, recursion
##   - builtins: print, tostring, tonumber, type, pairs, ipairs,
##     math.{floor,ceil,abs,sqrt,min,max,sin,cos,pi,random},
##     string.{len,sub,upper,lower,format,rep},
##     table.{insert,remove,concat}
## Deliberately NOT supported (documented subset, fails loudly):
##   metatables, coroutines, goto, varargs (...), multiple return
##   values, method-call colon syntax, bitwise operators, io / os /
##   require / loadstring / dofile (present as forbidden sentinels
##   that raise a clear sandbox error when touched).
##
## Host API: pass a Dictionary of Callables to load_mod()/run(). It is
## exposed to the mod as the global table `argutus`, e.g.
##   argutus.register_block({id = "mymod:ember", name = "Ember"})
##   argutus.register_item({...})   argutus.register_recipe({...})
##   argutus.on("block_break", function(ev) ... end)
##   argutus.log("hello")
## register_* / on() are always recorded into `registered` AND
## forwarded to the matching host Callable when one is supplied.
## The manager's apply_registry() then APPLIES them to the real game
## registry (placeable blocks, holdable items, craftable recipes,
## namespaced ids, save-safe placeholders — see the registry section
## below mod_commands()). Block defs: name, hardness, light_level,
## texture (atlas tile), color ({r,g,b} 0..1 or "#rrggbb"), drops
## (content id / "none"), drops_count. Item defs: name, max_stack,
## food, damage, texture, color. Recipe defs: output, output_count,
## ingredients (ids, {id=,count=} tables, or an id->count map),
## bench, furnace, name; references may be mod ids, "argutus:<slug>"
## vanilla ids, or raw numeric ids. Any other host Callable is exposed
## as argutus.<name> too. Lua tables convert to GDScript Dictionaries
## (array part keeps integer keys 1..n); host return values convert
## back (Dictionary/Array -> table, everything else passes through).
##
## One LuaMods instance = one mod VM (own globals, own quota budget
## per call). A second, separate instance acts as the mod MANAGER:
##   var lua := LuaMods.new()
##   var report := lua.load_user_mods(host_api)  # user://mods/*/mod.toml
##   if lua.fire_hook("block_break", {...})["cancelled"]: ...
##   lua.fire_tick(tick, delta)
##   lua.run_mod_command("ember", ["x"], {"peer": 1})
## The manager scans the user mods dir, honours enable/disable +
## load-order persistence (user://mods/mods_state.json), resolves
## dependencies (topological, version-checked, cycles/missing deps
## skipped with reasons), loads each enabled mod in its own VM, and
## dispatches hooks/commands with per-mod error isolation: a faulting
## mod never stops the others, and after MAX_CONSECUTIVE_FAULTS faults
## in a row it is quarantined (hooks skipped) until reload.
## Canonical hook events (argutus.on("block_break", fn), the sugar
## argutus.on_block_break(fn), or a global `function on_block_break(ev)`):
##   block_break / block_place  {x,y,z,block,old_block,peer,player}
##     cancellable: returning false cancels the edit + stops dispatch
##   tick                       {tick, delta} (small TICK_QUOTA)
##   player_join / player_leave {peer, npub, name}
##   player_chat                {peer, name, text} (cancellable)
## Commands: argutus.register_command("name", fn) or
##   argutus.register_command({name=..., description=..., usage=...}, fn)
##   fn(args_table, ctx_table) -> string reply | true | nil
## MIT, clean-room; no third-party code or assets.

const API_VERSION := 1
const DEFAULT_QUOTA := 200000 # instructions per load / hook call
const MAX_QUOTA := 5000000
const MAX_CALL_DEPTH := 64
const MAX_SOURCE_BYTES := 256 * 1024
const MAX_STRING_BYTES := 64 * 1024
const MAX_TABLE_ENTRIES := 10000
const MAX_PARSE_DEPTH := 200
const SIDES := ["server", "client", "both"]
const MODS_DIR := "user://mods"
const STATE_FILE := "user://mods/mods_state.json"
const MAX_MODS := 128
const MAX_MANIFEST_BYTES := 16 * 1024
const HOOK_QUOTA := 50000 # per hook dispatch (all callbacks of one mod)
const TICK_QUOTA := 20000 # tick hooks run every tick: keep them cheap
const COMMAND_QUOTA := 50000
const MAX_CONSECUTIVE_FAULTS := 5
const MAX_HOOKS_PER_EVENT := 16
const MAX_COMMANDS_PER_MOD := 32
const HOOK_EVENTS := ["block_break", "block_place", "tick",
	"player_join", "player_leave", "player_chat", "load", "unload"]
const CANCELLABLE_EVENTS := ["block_break", "block_place", "player_chat"]
const EVENT_ALIASES := {
	"on_block_break": "block_break", "on_block_place": "block_place",
	"on_tick": "tick", "on_player_join": "player_join",
	"on_player_leave": "player_leave", "on_player_chat": "player_chat",
	"chat": "player_chat", "join": "player_join", "leave": "player_leave",
	"break": "block_break", "place": "block_place",
}
const FORBIDDEN_GLOBALS := ["io", "os", "require", "loadstring",
	"load", "dofile", "loadfile", "getmetatable", "setmetatable",
	"rawget", "rawset", "rawequal", "debug", "package", "_G",
	"collectgarbage", "xpcall", "pcall", "error", "assert"]
const KEYWORDS := ["and", "break", "do", "else", "elseif", "end",
	"false", "for", "function", "if", "in", "local", "nil", "not",
	"or", "repeat", "return", "then", "true", "until", "while"]

const EXAMPLE_MANIFEST := {
	"id": "emberworks", "name": "Emberworks", "version": "1.0.0",
	"api_version": 1, "side": "both", "dependencies": [],
	"description": "Example Lua mod: one block, one item, one recipe, one hook.",
	"entry": "main.lua",
}

const EXAMPLE_SOURCE := """-- Emberworks: the reference Lua mod. Everything a mod can do,
-- in one file: register content, use functions/loops/tables, hook
-- an event. No filesystem, no network -- the argutus table is the
-- whole outside world.
local mod_id = "emberworks"

local function ember_power(level)
  local total = 0
  for i = 1, level do
    total = total + i * i
  end
  return total
end

argutus.register_block({
  id = mod_id .. ":ember_brick",
  name = "Ember Brick",
  hardness = 2.5,
  light_level = 9,
  drops = mod_id .. ":ember_brick",
})

argutus.register_item({
  id = mod_id .. ":ember_shard",
  name = "Ember Shard",
  max_stack = 64,
})

argutus.register_recipe({
  id = mod_id .. ":ember_brick_recipe",
  output = mod_id .. ":ember_brick",
  output_count = 4,
  ingredients = {mod_id .. ":ember_shard", mod_id .. ":ember_shard"},
  power = ember_power(3),
})

local breaks = 0
argutus.on("block_break", function(ev)
  breaks = breaks + 1
  if ev.block_id == mod_id .. ":ember_brick" then
    argutus.log("ember brick broken, total breaks=" .. breaks)
  end
  return true -- returning false would cancel the break
end)

argutus.log("emberworks loaded, power=" .. ember_power(3))
"""

var manifest: Dictionary = {}
var registered: Dictionary = {"blocks": [], "items": [],
	"recipes": [], "hooks": {}, "commands": []}
var mod_id := ""
var faults := 0 # consecutive hook/command faults (manager quarantine)
var total_faults := 0
var quarantined := false
var loaded_ok := false
# Manager state (only used on the manager instance, never on a mod VM):
var manager_mods: Array = [] # [{id, manifest, vm, dir, status, errors}]
var manager_report: Dictionary = {}
var _manager_host: Variant = {}
var _manager_base_dir := MODS_DIR
var _manager_state_path := STATE_FILE
var _manager_side := "both"
var _commands: Dictionary = {} # VM: name -> {meta, fn}; manager: name -> mod entry
var log_lines: Array[String] = []
var last_error := ""
var instructions_used := 0

var _globals: Dictionary = {}
var _host: Dictionary = {}
var _quota := DEFAULT_QUOTA
var _depth := 0
var _rng_state := 20261218
var _loaded := false

# ---------------------------------------------------------------------------
# Manifest validation / parsing
# ---------------------------------------------------------------------------

static func validate_manifest(m: Dictionary) -> Array[String]:
	## Returns a list of human-readable problems; empty = valid.
	var errors: Array[String] = []
	var id := str(m.get("id", ""))
	if not _valid_mod_id(id):
		errors.append("id must match [a-z][a-z0-9_]{1,31}, got '%s'" % id)
	var mod_name := str(m.get("name", ""))
	if mod_name.strip_edges() == "" or mod_name.length() > 64:
		errors.append("name must be 1..64 characters")
	if not _valid_version(str(m.get("version", ""))):
		errors.append("version must be x.y.z, got '%s'" % str(m.get("version", "")))
	var api: Variant = m.get("api_version", null)
	if typeof(api) != TYPE_INT and typeof(api) != TYPE_FLOAT:
		errors.append("api_version must be an integer")
	elif int(api) < 1 or int(api) > API_VERSION:
		errors.append("api_version %d not supported (this build: %d)"
			% [int(api), API_VERSION])
	var side := str(m.get("side", "both"))
	if not SIDES.has(side):
		errors.append("side must be one of %s, got '%s'" % [str(SIDES), side])
	for dep_field in ["dependencies", "optional_dependencies",
			"conflicts"]:
		var deps: Variant = m.get(dep_field, [])
		if typeof(deps) != TYPE_ARRAY:
			errors.append("%s must be an array" % dep_field)
		else:
			for dep in deps:
				if parse_dependency(str(dep)).is_empty():
					errors.append("bad %s entry '%s' (want id, "
						% [dep_field, str(dep)]
						+ "id@x.y.z, id@>=x.y.z, id@>x.y.z, id@<=x.y.z)")
	if m.has("priority") and typeof(m["priority"]) not in [TYPE_INT, TYPE_FLOAT]:
		errors.append("priority must be an integer (lower loads earlier)")
	if m.has("enabled") and typeof(m["enabled"]) != TYPE_BOOL:
		errors.append("enabled must be true or false")
	var entry := str(m.get("entry", "main.lua"))
	if not entry.ends_with(".lua") or entry.contains("..") \
			or entry.begins_with("/") or entry.contains("\\"):
		errors.append("entry must be a relative .lua path, got '%s'" % entry)
	for field in ["description", "author"]:
		if m.has(field) and str(m[field]).length() > 512:
			errors.append("%s too long (max 512)" % field)
	return errors

static func _valid_mod_id(id: String) -> bool:
	if id.length() < 2 or id.length() > 32:
		return false
	for i in id.length():
		var c := id.unicode_at(i)
		var lower := c >= 97 and c <= 122
		var digit := c >= 48 and c <= 57
		if i == 0:
			if not lower:
				return false
		elif not (lower or digit or c == 95):
			return false
	return true

static func _valid_version(v: String) -> bool:
	var parts := v.split(".")
	if parts.size() != 3:
		return false
	for part in parts:
		if part == "" or part.length() > 6:
			return false
		for i in part.length():
			var c := part.unicode_at(i)
			if c < 48 or c > 57:
				return false
	return true

static func parse_manifest_toml(text: String) -> Dictionary:
	## Minimal TOML subset matching mods/*/mod.toml: flat
	## key = "string" | integer | float | true/false | ["a", "b"].
	## Returns {} on a line it cannot parse (validate after).
	var out: Dictionary = {}
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		if line == "" or line.begins_with("#"):
			continue
		var eq := line.find("=")
		if eq < 0:
			return {}
		var key := line.substr(0, eq).strip_edges()
		var value := line.substr(eq + 1).strip_edges()
		# Strip a trailing comment outside quotes (simple subset).
		if value.begins_with("["):
			var items: Array = []
			var inner := value.trim_prefix("[").trim_suffix("]").strip_edges()
			if inner != "":
				for piece in inner.split(","):
					var item := piece.strip_edges()
					if item.length() >= 2 and item.begins_with("\"") \
							and item.ends_with("\""):
						items.append(item.substr(1, item.length() - 2))
					elif item != "":
						items.append(item)
			out[key] = items
		elif value.begins_with("\"") and value.ends_with("\"") \
				and value.length() >= 2:
			out[key] = value.substr(1, value.length() - 2)
		elif value == "true" or value == "false":
			out[key] = value == "true"
		elif value.is_valid_int():
			out[key] = int(value)
		elif value.is_valid_float():
			out[key] = float(value)
		else:
			return {}
	return out


static func normalize_event(event: String) -> String:
	var e := event.strip_edges().to_lower()
	return str(EVENT_ALIASES.get(e, e))

static func compare_versions(a: String, b: String) -> int:
	## -1 / 0 / 1 for dotted numeric versions ("1.2" == "1.2.0").
	var pa := a.split(".")
	var pb := b.split(".")
	for i in maxi(pa.size(), pb.size()):
		var va := int(pa[i]) if i < pa.size() and pa[i].is_valid_int() else 0
		var vb := int(pb[i]) if i < pb.size() and pb[i].is_valid_int() else 0
		if va != vb:
			return -1 if va < vb else 1
	return 0

static func parse_dependency(spec: String) -> Dictionary:
	## "id" | "id@1.2.0" (exact) | "id@>=1.2.0" / ">" / "<=" / "<".
	## Returns {id, op, version} or {} when malformed.
	var text := spec.strip_edges()
	var at := text.find("@")
	if at < 0:
		return {"id": text, "op": "", "version": ""} \
			if _valid_mod_id(text) else {}
	var dep_id := text.substr(0, at)
	var rest := text.substr(at + 1).strip_edges()
	var op := "=="
	for candidate in [">=", "<=", ">", "<", "=="]:
		if rest.begins_with(candidate):
			op = candidate
			rest = rest.substr(candidate.length()).strip_edges()
			break
	if not _valid_mod_id(dep_id) or not _valid_version(rest):
		return {}
	return {"id": dep_id, "op": op, "version": rest}

static func version_satisfies(version: String, spec: String) -> bool:
	var dep := parse_dependency(spec)
	if dep.is_empty():
		return false
	if str(dep["op"]) == "":
		return true
	var cmp := compare_versions(version, str(dep["version"]))
	match str(dep["op"]):
		"==": return cmp == 0
		">=": return cmp >= 0
		">": return cmp > 0
		"<=": return cmp <= 0
		"<": return cmp < 0
	return false

# ---------------------------------------------------------------------------
# User mods dir: scan, enable/disable persistence, load order
# ---------------------------------------------------------------------------
# Layout (same shape relay_mods installs): user://mods/<dir>/mod.toml
# plus the entry .lua named by the manifest (default main.lua).
# Persistence: user://mods/mods_state.json
#   {"version": 1, "enabled": {"<id>": false}, "order": ["<id>", ...]}
# "order" is a user tie-break only; dependencies always load first.

static func scan_mods(base_dir: String = MODS_DIR) -> Array:
	## Every mod directory found, sorted by directory name. Each entry:
	## {id, dir, path, manifest, valid, errors, entry_path, has_entry}.
	## Invalid entries are reported, never silently dropped.
	var out: Array = []
	DirAccess.make_dir_recursive_absolute(base_dir)
	var dir := DirAccess.open(base_dir)
	if dir == null:
		return out
	var subdirs := dir.get_directories()
	subdirs.sort()
	for sub in subdirs:
		if out.size() >= MAX_MODS:
			break
		var path := base_dir.path_join(sub)
		var manifest_path := path.path_join("mod.toml")
		if not FileAccess.file_exists(manifest_path):
			continue # not a mod dir (e.g. cache); not an error
		var entry: Dictionary = {"id": "", "dir": sub, "path": path,
			"manifest": {}, "valid": false, "errors": [],
			"entry_path": "", "has_entry": false}
		var text := FileAccess.get_file_as_string(manifest_path)
		if text.to_utf8_buffer().size() > MAX_MANIFEST_BYTES:
			entry["errors"] = ["mod.toml too large (max %d bytes)"
				% MAX_MANIFEST_BYTES]
			out.append(entry)
			continue
		var manifest := parse_manifest_toml(text)
		if manifest.is_empty():
			entry["errors"] = ["mod.toml could not be parsed"]
			out.append(entry)
			continue
		entry["manifest"] = manifest
		entry["id"] = str(manifest.get("id", ""))
		var errors := validate_manifest(manifest)
		var entry_rel := str(manifest.get("entry", "main.lua"))
		entry["entry_path"] = path.path_join(entry_rel)
		entry["has_entry"] = FileAccess.file_exists(entry["entry_path"])
		if not entry["has_entry"] and errors.is_empty():
			errors.append("entry file '%s' not found" % entry_rel)
		entry["errors"] = errors
		entry["valid"] = errors.is_empty()
		out.append(entry)
	return out

static func load_mod_state(state_path: String = STATE_FILE) -> Dictionary:
	## {enabled: {id: bool}, order: [id], error: String}. A missing
	## file is defaults (all enabled); a corrupt file is defaults +
	## error, and is left untouched until the user toggles something.
	var state: Dictionary = {"enabled": {}, "order": [], "error": ""}
	if not FileAccess.file_exists(state_path):
		return state
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(state_path))
	if typeof(parsed) != TYPE_DICTIONARY:
		state["error"] = "mods_state.json is corrupt; using defaults"
		return state
	if typeof(parsed.get("enabled")) == TYPE_DICTIONARY:
		for key in parsed["enabled"]:
			state["enabled"][str(key)] = bool(parsed["enabled"][key])
	if typeof(parsed.get("order")) == TYPE_ARRAY:
		for item in parsed["order"]:
			state["order"].append(str(item))
	return state

static func save_mod_state(state: Dictionary,
		state_path: String = STATE_FILE) -> bool:
	DirAccess.make_dir_recursive_absolute(state_path.get_base_dir())
	var file := FileAccess.open(state_path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify({"version": 1,
		"enabled": state.get("enabled", {}),
		"order": state.get("order", [])}, "\t"))
	file.close()
	return true

static func set_mod_enabled(mod_id: String, enabled: bool,
		state_path: String = STATE_FILE) -> bool:
	## Persist one enable/disable toggle. Takes effect on next
	## load_user_mods()/reload; a running mod is not yanked mid-game.
	var state := load_mod_state(state_path)
	state["enabled"][mod_id] = enabled
	return save_mod_state(state, state_path)

static func set_mod_order(order: Array,
		state_path: String = STATE_FILE) -> bool:
	var state := load_mod_state(state_path)
	state["order"] = order.duplicate()
	return save_mod_state(state, state_path)

static func is_mod_enabled(entry: Dictionary, state: Dictionary) -> bool:
	var id := str(entry.get("id", ""))
	if (state.get("enabled", {}) as Dictionary).has(id):
		return bool(state["enabled"][id])
	return bool((entry.get("manifest", {}) as Dictionary).get("enabled", true))

static func resolve_load_order(entries: Array, state: Dictionary = {},
		side: String = "both") -> Dictionary:
	## Pure load-order resolution over scan_mods() entries.
	## Returns {order: [entry...] dependencies-first, skipped:
	## [{id, reason}]}. Disabled / wrong-side / invalid / duplicate /
	## missing-dep / version-mismatch / conflict / cycle mods are
	## skipped with a reason; dependents of a skipped mod cascade.
	var skipped: Array = []
	var by_id: Dictionary = {}
	for entry in entries:
		var id := str(entry.get("id", ""))
		if not entry.get("valid", false):
			skipped.append({"id": id if id != "" else str(entry.get("dir", "?")),
				"reason": "; ".join(entry.get("errors", ["invalid"]))})
			continue
		if by_id.has(id):
			skipped.append({"id": id,
				"reason": "duplicate mod id (also in %s)"
					% str(by_id[id].get("dir", "?"))})
			continue
		var manifest: Dictionary = entry["manifest"]
		var mod_side := str(manifest.get("side", "both"))
		if side != "both" and mod_side != "both" and mod_side != side:
			skipped.append({"id": id, "reason": "side '%s' != '%s'"
				% [mod_side, side]})
			continue
		if not is_mod_enabled(entry, state):
			skipped.append({"id": id, "reason": "disabled"})
			continue
		by_id[id] = entry
	# Conflicts: the later (by tie-break) of a conflicting pair loses.
	var user_order: Array = state.get("order", [])
	var rank := func(entry: Dictionary) -> Array:
		var id := str(entry["id"])
		var user_idx := user_order.find(id)
		return [user_idx if user_idx >= 0 else 100000,
			int((entry["manifest"] as Dictionary).get("priority", 0)), id]
	var ids: Array = by_id.keys()
	ids.sort_custom(func(a: String, b: String) -> bool:
		return rank.call(by_id[a]) < rank.call(by_id[b]))
	for id in ids.duplicate():
		if not by_id.has(id):
			continue
		for spec in (by_id[id]["manifest"] as Dictionary).get("conflicts", []):
			var other := str(parse_dependency(str(spec)).get("id", ""))
			if other != id and by_id.has(other):
				# Whichever ranks later is skipped.
				var loser: String = other \
					if rank.call(by_id[id]) < rank.call(by_id[other]) else id
				skipped.append({"id": loser, "reason": "conflicts with %s"
					% (id if loser == other else other)})
				by_id.erase(loser)
				break
	# Dependency check with cascade, then Kahn topological sort.
	var changed := true
	while changed:
		changed = false
		for id in by_id.keys():
			for spec in (by_id[id]["manifest"] as Dictionary).get(
					"dependencies", []):
				var dep := parse_dependency(str(spec))
				var dep_id := str(dep.get("id", ""))
				var reason := ""
				if not by_id.has(dep_id):
					reason = "missing dependency '%s'" % dep_id
				elif not version_satisfies(
						str(by_id[dep_id]["manifest"].get("version", "")),
						str(spec)):
					reason = "dependency '%s' version %s does not satisfy %s" \
						% [dep_id,
							str(by_id[dep_id]["manifest"].get("version", "")),
							str(spec)]
				if reason != "":
					skipped.append({"id": id, "reason": reason})
					by_id.erase(id)
					changed = true
					break
	var order: Array = []
	var placed: Dictionary = {}
	var remaining: Array = by_id.keys()
	remaining.sort_custom(func(a: String, b: String) -> bool:
		return rank.call(by_id[a]) < rank.call(by_id[b]))
	while not remaining.is_empty():
		var progressed := false
		for id in remaining.duplicate():
			var ready := true
			var manifest: Dictionary = by_id[id]["manifest"]
			for field in ["dependencies", "optional_dependencies"]:
				for spec in manifest.get(field, []):
					var dep_id := str(parse_dependency(str(spec)).get("id", ""))
					if by_id.has(dep_id) and not placed.has(dep_id):
						ready = false
			if ready:
				order.append(by_id[id])
				placed[id] = true
				remaining.erase(id)
				progressed = true
		if not progressed:
			for id in remaining:
				skipped.append({"id": id,
					"reason": "dependency cycle involving %s"
						% ", ".join(remaining)})
			break
	return {"order": order, "skipped": skipped}

# ---------------------------------------------------------------------------
# Public runtime API
# ---------------------------------------------------------------------------

func load_mod(p_manifest: Dictionary, source: String,
		host_api: Dictionary = {}, quota: int = DEFAULT_QUOTA) -> Dictionary:
	## Validate manifest, then run the mod's entry source once in a
	## fresh sandbox. Returns {ok, errors:Array[String], registered}.
	## Registrations land in `registered` even if a later line errors,
	## but ok=false means the caller should discard the whole mod.
	var errors := validate_manifest(p_manifest)
	if not errors.is_empty():
		last_error = "; ".join(errors)
		return {"ok": false, "errors": errors, "registered": registered}
	manifest = p_manifest.duplicate(true)
	mod_id = str(manifest.get("id", ""))
	var result := run(source, host_api, quota)
	if not result["ok"]:
		errors.append(str(result["error"]))
		return {"ok": false, "errors": errors, "registered": registered}
	# Sugar: global on_block_break(ev) etc. register as hooks too.
	# (Defining both the global and argutus.on(...) fires both.)
	for event in HOOK_EVENTS:
		var fn_name: String = "on_" + str(event)
		if event != "load" and _globals.has(fn_name) \
				and typeof(_globals[fn_name]) == TYPE_DICTIONARY \
				and (_globals[fn_name] as Dictionary).has("__lua_fn"):
			_add_hook(event, _globals[fn_name], 0)
	# Optional lifecycle hook: a global on_load() the mod defined.
	if _globals.has("on_load"):
		var hook := _call_global("on_load", [], quota)
		if not hook["ok"]:
			errors.append("on_load: " + str(hook["error"]))
			return {"ok": false, "errors": errors, "registered": registered}
	_loaded = true
	loaded_ok = true
	return {"ok": true, "errors": errors, "registered": registered}

func run(source: String, host_api: Dictionary = {},
		quota: int = DEFAULT_QUOTA) -> Dictionary:
	## Run one chunk of Lua in this VM (fresh globals on first use).
	## Returns {ok, value, error, instructions}.
	if source.to_utf8_buffer().size() > MAX_SOURCE_BYTES:
		return {"ok": false, "value": null,
			"error": "source too large (max %d bytes)" % MAX_SOURCE_BYTES,
			"instructions": 0}
	_host = host_api
	_quota = clampi(quota, 1, MAX_QUOTA)
	_reset_budget()
	if _globals.is_empty():
		_install_globals()
	else:
		_install_host_table() # host may differ per call; refresh argutus
	var lexed := _lex(source)
	if not lexed["ok"]:
		last_error = str(lexed["error"])
		return {"ok": false, "value": null, "error": last_error,
			"instructions": instructions_used}
	var parser := {"tokens": lexed["tokens"], "pos": 0, "error": "",
		"depth": 0}
	var body := _parse_block(parser, [])
	if str(parser["error"]) != "":
		last_error = str(parser["error"])
		return {"ok": false, "value": null, "error": last_error,
			"instructions": instructions_used}
	var flow := _exec_block(body, [{}])
	if last_error != "":
		return {"ok": false, "value": null, "error": last_error,
			"instructions": instructions_used}
	return {"ok": true, "value": _lua_to_gd(flow.get("value")),
		"error": "", "instructions": instructions_used}

func call_hook(event: String, event_data: Dictionary = {},
		quota: int = HOOK_QUOTA) -> Dictionary:
	## Invoke every callback this mod registered for `event`.
	## Error isolation: one callback faulting does not stop the rest;
	## faults count toward quarantine. Returns {ok, results, errors,
	## cancelled, skipped}. cancelled = a callback returned false for
	## a cancellable event (dispatch within this mod stops there).
	var canonical := normalize_event(event)
	var results: Array = []
	var errors: Array[String] = []
	if quarantined:
		return {"ok": false, "results": results,
			"errors": ["mod '%s' quarantined after %d faults"
				% [mod_id, total_faults]],
			"cancelled": false, "skipped": true}
	var callbacks: Array = (registered["hooks"].get(canonical, []) as Array).duplicate()
	_quota = clampi(quota, 1, MAX_QUOTA)
	_reset_budget()
	var cancelled := false
	for cb in callbacks:
		var value: Variant = _call_value(cb, [_gd_to_lua(event_data)], 0)
		if last_error != "":
			errors.append(last_error)
			last_error = "" # isolate: keep dispatching other callbacks
			continue
		results.append(_lua_to_gd(value))
		if canonical in CANCELLABLE_EVENTS and value == false:
			cancelled = true
			break
	if errors.is_empty():
		faults = 0
	else:
		faults += 1
		total_faults += 1
		if faults >= MAX_CONSECUTIVE_FAULTS:
			quarantined = true
	return {"ok": errors.is_empty(), "results": results, "errors": errors,
		"cancelled": cancelled, "skipped": false}

func has_hook(event: String) -> bool:
	var canonical := normalize_event(event)
	return registered["hooks"].has(canonical) \
		and not (registered["hooks"][canonical] as Array).is_empty()

func _add_hook(event: String, fn: Variant, line: int) -> bool:
	var hooks: Dictionary = registered["hooks"]
	if not hooks.has(event):
		hooks[event] = []
	if (hooks[event] as Array).size() >= MAX_HOOKS_PER_EVENT:
		_fail("too many '%s' hooks (max %d)" % [event, MAX_HOOKS_PER_EVENT],
			line)
		return false
	(hooks[event] as Array).append(fn)
	return true

func has_command(command_name: String) -> bool:
	return _commands.has(command_name.to_lower())

func command_names() -> Array:
	var names: Array = _commands.keys()
	names.sort()
	return names

func call_command(command_name: String, args: Array = [],
		ctx: Dictionary = {}, quota: int = COMMAND_QUOTA) -> Dictionary:
	## Run one registered command: fn(args_table, ctx_table).
	## Returns {ok, handled, result, error}; result is the mod's
	## return value (string reply by convention), faults isolated.
	var key := command_name.to_lower()
	if not _commands.has(key):
		return {"ok": true, "handled": false, "result": null, "error": ""}
	if quarantined:
		return {"ok": false, "handled": true, "result": null,
			"error": "mod '%s' quarantined" % mod_id}
	_quota = clampi(quota, 1, MAX_QUOTA)
	_reset_budget()
	var value: Variant = _call_value(_commands[key]["fn"],
		[_gd_to_lua(args), _gd_to_lua(ctx)], 0)
	if last_error != "":
		var error := last_error
		last_error = ""
		faults += 1
		total_faults += 1
		if faults >= MAX_CONSECUTIVE_FAULTS:
			quarantined = true
		return {"ok": false, "handled": true, "result": null,
			"error": error}
	faults = 0
	return {"ok": true, "handled": true, "result": _lua_to_gd(value),
		"error": ""}

func unload() -> Dictionary:
	## Fire on_unload (isolated), then drop hooks/commands so nothing
	## dispatches into this VM again. Registrations stay readable.
	var result: Dictionary = {"ok": true, "error": ""}
	if _globals.has("on_unload") and not quarantined:
		result = _call_global("on_unload", [], HOOK_QUOTA)
	registered["hooks"] = {}
	registered["commands"] = []
	_commands = {}
	_loaded = false
	loaded_ok = false
	return result

# ---------------------------------------------------------------------------
# Manager (call on a dedicated LuaMods instance, not a mod VM)
# ---------------------------------------------------------------------------

func load_user_mods(host_api: Variant = {}, opts: Dictionary = {}) -> Dictionary:
	## Scan the user mods dir, resolve order/deps/enable-state, load
	## every enabled mod in its own VM. host_api: Dictionary shared by
	## all mods, or Callable(mod_id) -> Dictionary per mod.
	## opts: {base_dir, state_path, side ("server"|"client"|"both"),
	##        quota}. Returns (and stores) the report:
	## {loaded: [id...] in load order, skipped: [{id, reason}],
	##  failed: [{id, errors}], commands: {name: mod_id}, state_error}
	## One mod failing to load never blocks the others.
	unload_all()
	_manager_host = host_api
	_manager_base_dir = str(opts.get("base_dir", MODS_DIR))
	_manager_state_path = str(opts.get("state_path",
		_manager_base_dir.path_join("mods_state.json")))
	_manager_side = str(opts.get("side", "both"))
	var quota := int(opts.get("quota", DEFAULT_QUOTA))
	var state := load_mod_state(_manager_state_path)
	var resolved := resolve_load_order(scan_mods(_manager_base_dir),
		state, _manager_side)
	var report: Dictionary = {"loaded": [], "skipped": resolved["skipped"],
		"failed": [], "commands": {}, "state_error": state["error"]}
	manager_mods = []
	_commands = {}
	for entry in resolved["order"]:
		var id := str(entry["id"])
		var source := FileAccess.get_file_as_string(entry["entry_path"])
		var host: Dictionary = {}
		if host_api is Callable:
			var produced: Variant = (host_api as Callable).call(id)
			if typeof(produced) == TYPE_DICTIONARY:
				host = produced
		elif typeof(host_api) == TYPE_DICTIONARY:
			host = host_api
		var vm: RefCounted = get_script().new()
		var loaded: Dictionary = vm.load_mod(entry["manifest"], source,
			host, quota)
		var record: Dictionary = {"id": id, "manifest": entry["manifest"],
			"dir": entry["dir"], "path": entry["path"], "vm": vm,
			"status": "loaded" if loaded["ok"] else "failed",
			"errors": loaded["errors"]}
		manager_mods.append(record)
		if not loaded["ok"]:
			report["failed"].append({"id": id, "errors": loaded["errors"]})
			continue
		report["loaded"].append(id)
		# Command index: first mod in load order wins a name.
		for command_name in vm.command_names():
			if _commands.has(command_name):
				report["failed"].append({"id": id, "errors": [
					"command '/%s' already registered by '%s'; ignored"
					% [command_name, _commands[command_name]["id"]]]})
			else:
				_commands[command_name] = record
				report["commands"][command_name] = id
	manager_report = report
	return report

func reload_user_mods() -> Dictionary:
	return load_user_mods(_manager_host, {"base_dir": _manager_base_dir,
		"state_path": _manager_state_path, "side": _manager_side})

func unload_all() -> void:
	for record in manager_mods:
		if record.get("vm") != null and record["status"] == "loaded":
			record["vm"].unload()
	manager_mods = []
	_commands = {}

func list_mods() -> Array:
	## UI-ready rows for every scanned mod (loaded or not), with the
	## persisted enable flag. Re-scans; does not load anything.
	var state := load_mod_state(_manager_state_path)
	var status_by_id: Dictionary = {}
	for record in manager_mods:
		status_by_id[record["id"]] = record["status"]
	var rows: Array = []
	for entry in scan_mods(_manager_base_dir):
		var manifest: Dictionary = entry.get("manifest", {})
		rows.append({"id": entry["id"], "dir": entry["dir"],
			"name": str(manifest.get("name", entry["dir"])),
			"version": str(manifest.get("version", "")),
			"description": str(manifest.get("description", "")),
			"side": str(manifest.get("side", "both")),
			"valid": entry["valid"], "errors": entry["errors"],
			"enabled": is_mod_enabled(entry, state),
			"status": str(status_by_id.get(entry["id"], "not loaded"))})
	return rows

func manager_set_enabled(mod_id: String, enabled: bool) -> bool:
	## Persist the toggle (applies on reload_user_mods()).
	return set_mod_enabled(mod_id, enabled, _manager_state_path)

func fire_hook(event: String, event_data: Dictionary = {},
		quota: int = HOOK_QUOTA) -> Dictionary:
	## Dispatch an event to every loaded mod in load order, isolated
	## per mod. Returns {cancelled, results: {mod_id: [..]},
	## errors: {mod_id: [..]}, dispatched: int}. A cancellable event
	## cancelled by one mod stops dispatch to later mods.
	var canonical := normalize_event(event)
	var data := event_data.duplicate()
	data["event"] = canonical
	var out: Dictionary = {"cancelled": false, "results": {},
		"errors": {}, "dispatched": 0}
	for record in manager_mods:
		if record["status"] != "loaded":
			continue
		var vm: RefCounted = record["vm"]
		if not vm.has_hook(canonical):
			continue
		out["dispatched"] = int(out["dispatched"]) + 1
		var result: Dictionary = vm.call_hook(canonical, data, quota)
		if not (result["results"] as Array).is_empty():
			out["results"][record["id"]] = result["results"]
		if not (result["errors"] as Array).is_empty():
			out["errors"][record["id"]] = result["errors"]
		if result["cancelled"]:
			out["cancelled"] = true
			break
	return out

func fire_tick(tick: int, delta: float) -> Dictionary:
	## on_tick dispatch with the small tick quota. Call at most once
	## per game tick (20 TPS); mods that need less check ev.tick % n.
	return fire_hook("tick", {"tick": tick, "delta": delta}, TICK_QUOTA)

func run_mod_command(command_name: String, args: Array = [],
		ctx: Dictionary = {}) -> Dictionary:
	## Dispatch /name to the mod that registered it.
	## {ok, handled, result, error, mod_id}.
	var key := command_name.to_lower().trim_prefix("/")
	if not _commands.has(key):
		return {"ok": true, "handled": false, "result": null,
			"error": "", "mod_id": ""}
	var record: Dictionary = _commands[key]
	var result: Dictionary = record["vm"].call_command(key, args, ctx)
	result["mod_id"] = record["id"]
	return result

func mod_commands() -> Array:
	## [{name, description, usage, mod_id}] for /help listings.
	var out: Array = []
	for record in manager_mods:
		if record["status"] != "loaded":
			continue
		for meta in record["vm"].registered["commands"]:
			if _commands.get(str(meta["name"]), {}).get("id", "") \
					== record["id"]:
				out.append(meta)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["name"]) < str(b["name"]))
	return out

# ---------------------------------------------------------------------------
# Applied content registry: register_block/item/recipe -> real game ids
# ---------------------------------------------------------------------------
## Registration alone used to be inert data. apply_registry() turns
## every loaded mod's registrations into entries the game can place,
## hold, drop and craft:
##
##   blocks  Chunk cells are one byte and vanilla owns almost all of
##           it (variants/dyed/stone-family/sign/error fill
##           110..255). The only byte values vanilla never places are
##           MOD_BLOCK_SLOTS, so the first blocks (namespaced-id
##           sorted, deterministic for a given mod set) get a real
##           slot; the rest become PLACEHOLDERS: byte 255 in the
##           chunk + their namespaced id in the save's sidecar
##           (`# modblock x y z nsid`), so identity survives save /
##           mod removal / mod return and breaking one drops the
##           right item. Placeholders render with the error texture;
##           slotted blocks get def.texture (or a deterministic
##           palette tile) tinted by def.color (or a hashed tint).
##   items   Numeric ids 500..999 (vanilla items end at 430, block
##           items live at 1000+). Block items (the inventory form of
##           a mod block, slotted or placeholder) get 2000..2999 so
##           every mod block is a distinct stack.
##   recipes Resolved to the game's {name,out,in,bench,furnace}
##           shape. Ingredients/output may be a mod namespaced id,
##           "argutus:<slug>" for vanilla (slug = display name,
##           lowercased, spaces -> _), a bare vanilla slug, or a raw
##           numeric id. Ingredient forms: {"mod:x", "mod:x"},
##           {{id="mod:x", count=2}}, or {["mod:x"]=2}.
##
## Save safety: allocation is sorted-by-id, so adding/removing a mod
## can renumber later entries. The save therefore records the
## allocation (`# modalloc ...` lines, allocation_lines()) and
## reconcile_allocations() remaps saved edits/inventory/hotbar from
## the saved numbering to the current one on load: renumbered
## content follows, removed blocks become 255 placeholders with
## their id kept, removed items stay in the inventory as named
## placeholders, and returning content is restored in place.

const MOD_BLOCK_SLOTS := [38, 39, 100, 101, 102, 103, 104, 105, 106,
	107, 108, 109] # byte ids vanilla never places (100..109 are item
	# ids in inventory space; chunk space is separate, and mod block
	# items are 2000+ so the two never collide in a stack)
const MOD_PLACEHOLDER_BLOCK := 255
const MOD_ITEM_BASE := 500 # vanilla items end at 430 (produce); 400..430 seeds/produce
const MOD_ITEM_MAX := 999
const MOD_BLOCK_ITEM_BASE := 2000
const MOD_BLOCK_ITEM_MAX := 2999
const MOD_TILE_PALETTE := ["ember", "graveslate", "mossstone",
	"froststone", "ashstone", "stone_bricks", "dark_planks",
	"lantern", "cobble", "bookshelf", "shrine", "spawner"]

var registry: Dictionary = {"blocks": {}, "items": {}, "recipes": [],
	"errors": [], "applied": false}


static func _fnv(text: String) -> int:
	var h := 2166136261
	for i in text.length():
		h = ((h ^ text.unicode_at(i)) * 16777619) & 0xffffffff
	return h


static func _lua_array(value: Variant) -> Array:
	## Lua tables arrive as Dictionaries with 1..n integer keys;
	## GDScript callers may pass real Arrays. Normalize both.
	if value is Array:
		return value
	if value is Dictionary:
		var keys: Array = []
		for key in (value as Dictionary).keys():
			if key is int or (key is float and float(key) == floorf(float(key))):
				keys.append(int(key))
		keys.sort()
		var out: Array = []
		for key in keys:
			out.append(value[key])
		return out
	return []


static func _def_tint(def: Dictionary, nsid: String) -> Array:
	var raw: Variant = def.get("color", null)
	if raw is String and (raw as String).length() == 7 \
			and (raw as String).begins_with("#"):
		var hex := (raw as String).substr(1)
		if hex.is_valid_hex_number():
			var v := hex.hex_to_int()
			return [float((v >> 16) & 255) / 255.0,
				float((v >> 8) & 255) / 255.0, float(v & 255) / 255.0]
	var parts := _lua_array(raw)
	if parts.size() >= 3:
		return [clampf(float(parts[0]), 0.0, 1.0),
			clampf(float(parts[1]), 0.0, 1.0),
			clampf(float(parts[2]), 0.0, 1.0)]
	if raw is Dictionary and (raw as Dictionary).has("r"):
		return [clampf(float(raw.get("r", 1.0)), 0.0, 1.0),
			clampf(float(raw.get("g", 1.0)), 0.0, 1.0),
			clampf(float(raw.get("b", 1.0)), 0.0, 1.0)]
	var tint := Color.from_hsv(float(_fnv(nsid) % 360) / 360.0, 0.38, 1.0)
	return [tint.r, tint.g, tint.b]


static func _def_texture(def: Dictionary, nsid: String) -> String:
	var tex := str(def.get("texture", "")).strip_edges().to_lower()
	if tex != "" and tex.length() <= 48:
		var ok := true
		for i in tex.length():
			var c := tex.unicode_at(i)
			if not ((c >= 97 and c <= 122) or (c >= 48 and c <= 57)
					or c == 95):
				ok = false
				break
		if ok:
			return tex
	return MOD_TILE_PALETTE[_fnv(nsid) % MOD_TILE_PALETTE.size()]


static func resolve_ref(ref: Variant, blocks: Dictionary,
		items: Dictionary, vanilla_ids: Dictionary) -> int:
	## Any content reference -> inventory-space numeric id, or -1.
	if ref is int or (ref is float and float(ref) == floorf(float(ref))):
		var numeric := int(ref)
		if (numeric >= 1 and numeric <= MOD_ITEM_MAX) \
				or (numeric >= 1000 and numeric <= MOD_BLOCK_ITEM_MAX):
			return numeric
		return -1
	var text := str(ref).strip_edges()
	if blocks.has(text):
		return int(blocks[text]["item_id"])
	if items.has(text):
		return int(items[text]["item_id"])
	if vanilla_ids.has(text):
		return int(vanilla_ids[text])
	if text.begins_with("argutus:") \
			and vanilla_ids.has(text.substr(8)):
		return int(vanilla_ids[text.substr(8)])
	return -1


static func build_registry(block_defs: Array, item_defs: Array,
		recipe_defs: Array, vanilla_ids: Dictionary = {}) -> Dictionary:
	## Pure allocation: defs (each optionally tagged "_mod") ->
	## {blocks, items, recipes, errors, applied}. Deterministic:
	## ids sorted, first registration of an id wins.
	var errors: Array = []
	var blocks: Dictionary = {}
	var items: Dictionary = {}
	var recipes: Array = []

	var block_by_id: Dictionary = {}
	for def_v in block_defs:
		var def: Dictionary = def_v
		var nsid := str(def.get("id", ""))
		if block_by_id.has(nsid):
			errors.append("duplicate block '%s' ignored" % nsid)
		else:
			block_by_id[nsid] = def
	var block_ids: Array = block_by_id.keys()
	block_ids.sort()
	for i in block_ids.size():
		var nsid: String = block_ids[i]
		var def: Dictionary = block_by_id[nsid]
		if MOD_BLOCK_ITEM_BASE + i > MOD_BLOCK_ITEM_MAX:
			errors.append("block '%s' over registry cap, skipped" % nsid)
			continue
		var slotted := i < MOD_BLOCK_SLOTS.size()
		blocks[nsid] = {
			"id": nsid, "name": str(def.get("name", nsid)),
			"mod_id": str(def.get("_mod", nsid.split(":")[0])),
			"slot": MOD_BLOCK_SLOTS[i] if slotted else MOD_PLACEHOLDER_BLOCK,
			"placeholder": not slotted,
			"item_id": MOD_BLOCK_ITEM_BASE + i,
			"hardness": clampf(float(def.get("hardness", 1.0)), 0.05, 999.0),
			"light_level": clampi(int(def.get("light_level", 0)), 0, 15),
			"texture": _def_texture(def, nsid),
			"tint": _def_tint(def, nsid),
			"drops_ref": def.get("drops", nsid),
			"drops_count": clampi(int(def.get("drops_count", 1)), 0, 64),
		}

	var item_by_id: Dictionary = {}
	for def_v in item_defs:
		var def: Dictionary = def_v
		var nsid := str(def.get("id", ""))
		if item_by_id.has(nsid) or blocks.has(nsid):
			errors.append("duplicate item '%s' ignored" % nsid)
		else:
			item_by_id[nsid] = def
	var item_ids: Array = item_by_id.keys()
	item_ids.sort()
	for i in item_ids.size():
		var nsid: String = item_ids[i]
		var def: Dictionary = item_by_id[nsid]
		if MOD_ITEM_BASE + i > MOD_ITEM_MAX:
			errors.append("item '%s' over registry cap, skipped" % nsid)
			continue
		items[nsid] = {
			"id": nsid, "name": str(def.get("name", nsid)),
			"mod_id": str(def.get("_mod", nsid.split(":")[0])),
			"item_id": MOD_ITEM_BASE + i,
			"max_stack": clampi(int(def.get("max_stack", 64)), 1, 64),
			"food": clampi(int(def.get("food", 0)), 0, 20),
			"damage": clampi(int(def.get("damage", 0)), 0, 50),
			"texture": _def_texture(def, nsid),
			"tint": _def_tint(def, nsid),
		}

	# Drops resolve after both tables exist (a block may drop an
	# item registered after it, or another mod's content).
	for nsid in blocks.keys():
		var entry: Dictionary = blocks[nsid]
		var drops_ref: Variant = entry["drops_ref"]
		if str(drops_ref) == "" or str(drops_ref) == "none" \
				or int(entry["drops_count"]) <= 0:
			entry["drops_item_id"] = -1
		else:
			var resolved := resolve_ref(drops_ref, blocks, items,
				vanilla_ids)
			if resolved < 0:
				errors.append("block '%s' drops unknown '%s'; drops itself"
					% [nsid, str(drops_ref)])
				resolved = int(entry["item_id"])
			entry["drops_item_id"] = resolved
		entry.erase("drops_ref")

	var recipe_ids: Dictionary = {}
	for def_v in recipe_defs:
		var def: Dictionary = def_v
		var nsid := str(def.get("id", ""))
		if recipe_ids.has(nsid):
			errors.append("duplicate recipe '%s' ignored" % nsid)
			continue
		recipe_ids[nsid] = true
		var out_ref: Variant = def.get("output",
			def.get("out", def.get("result", "")))
		var out_id := resolve_ref(out_ref, blocks, items, vanilla_ids)
		if out_id < 0:
			errors.append("recipe '%s' output '%s' unknown, skipped"
				% [nsid, str(out_ref)])
			continue
		var out_count := clampi(int(def.get("output_count",
			def.get("count", 1))), 1, 64)
		var wanted: Dictionary = {} # item_id -> count
		var bad := ""
		var raw_in: Variant = def.get("ingredients",
			def.get("in", def.get("inputs", [])))
		if raw_in is Dictionary and not _lua_array(raw_in).size() \
				and not (raw_in as Dictionary).is_empty():
			for key in (raw_in as Dictionary).keys(): # {["mod:x"]=2}
				var rid := resolve_ref(key, blocks, items, vanilla_ids)
				if rid < 0:
					bad = str(key)
					break
				wanted[rid] = int(wanted.get(rid, 0)) \
					+ clampi(int(raw_in[key]), 1, 64)
		else:
			for entry_v in _lua_array(raw_in):
				var ref: Variant = entry_v
				var count := 1
				if entry_v is Dictionary:
					ref = entry_v.get("id",
						entry_v.get("item", entry_v.get("ref", "")))
					count = clampi(int(entry_v.get("count", 1)), 1, 64)
				var rid := resolve_ref(ref, blocks, items, vanilla_ids)
				if rid < 0:
					bad = str(ref)
					break
				wanted[rid] = int(wanted.get(rid, 0)) + count
		if bad != "" or wanted.is_empty():
			errors.append("recipe '%s' ingredient '%s' unknown, skipped"
				% [nsid, bad if bad != "" else "(none)"])
			continue
		var inputs: Array = []
		var input_ids: Array = wanted.keys()
		input_ids.sort()
		for rid in input_ids:
			inputs.append([rid, wanted[rid]])
		var out_name := str(def.get("name", ""))
		if out_name == "":
			out_name = str(blocks.get(str(out_ref), {}).get("name",
				items.get(str(out_ref), {}).get("name", nsid)))
			if out_count > 1:
				out_name += " x%d" % out_count
		recipes.append({"name": out_name, "out": [out_id, out_count],
			"in": inputs, "bench": bool(def.get("bench", false)),
			"furnace": bool(def.get("furnace", false)),
			"mod_id": str(def.get("_mod", nsid.split(":")[0])),
			"mod_recipe": nsid})

	return {"blocks": blocks, "items": items, "recipes": recipes,
		"errors": errors, "applied": true}


func apply_registry(vanilla_ids: Dictionary = {}) -> Dictionary:
	## Manager: fold every loaded mod's registrations into `registry`.
	## Returns {blocks, items, recipes, placeholders, errors} counts.
	var block_defs: Array = []
	var item_defs: Array = []
	var recipe_defs: Array = []
	for record in manager_mods:
		if record["status"] != "loaded":
			continue
		var reg: Dictionary = record["vm"].registered
		for kind in ["blocks", "items", "recipes"]:
			for def_v in reg[kind]:
				var def: Dictionary = (def_v as Dictionary).duplicate()
				def["_mod"] = record["id"]
				match kind:
					"blocks": block_defs.append(def)
					"items": item_defs.append(def)
					"recipes": recipe_defs.append(def)
	registry = build_registry(block_defs, item_defs, recipe_defs,
		vanilla_ids)
	var placeholders := 0
	for nsid in registry["blocks"].keys():
		if bool(registry["blocks"][nsid]["placeholder"]):
			placeholders += 1
	return {"blocks": (registry["blocks"] as Dictionary).size(),
		"items": (registry["items"] as Dictionary).size(),
		"recipes": (registry["recipes"] as Array).size(),
		"placeholders": placeholders, "errors": registry["errors"]}


func block_for_slot(slot: int) -> Dictionary:
	for nsid in registry["blocks"].keys():
		var entry: Dictionary = registry["blocks"][nsid]
		if int(entry["slot"]) == slot and not bool(entry["placeholder"]):
			return entry
	return {}


func block_for_item(item_id: int) -> Dictionary:
	for nsid in registry["blocks"].keys():
		var entry: Dictionary = registry["blocks"][nsid]
		if int(entry["item_id"]) == item_id:
			return entry
	return {}


func item_for_id(item_id: int) -> Dictionary:
	for nsid in registry["items"].keys():
		var entry: Dictionary = registry["items"][nsid]
		if int(entry["item_id"]) == item_id:
			return entry
	return {}


func place_info(item_id: int) -> Dictionary:
	## Inventory item -> {block: byte to write, nsid} or {} if the
	## item is not a mod block. Placeholder blocks write byte 255;
	## the caller records nsid in the position sidecar.
	var entry := block_for_item(item_id)
	if entry.is_empty():
		return {}
	return {"block": int(entry["slot"]), "nsid": str(entry["id"]),
		"placeholder": bool(entry["placeholder"])}


static func allocation_of(reg: Dictionary) -> Dictionary:
	var blocks: Dictionary = {}
	for nsid in reg.get("blocks", {}).keys():
		var entry: Dictionary = reg["blocks"][nsid]
		blocks[nsid] = [int(entry["slot"]), int(entry["item_id"])]
	var items: Dictionary = {}
	for nsid in reg.get("items", {}).keys():
		items[nsid] = int(reg["items"][nsid]["item_id"])
	return {"blocks": blocks, "items": items}


static func allocation_lines(reg: Dictionary) -> Array:
	## Save-file lines recording the numbering edits/inventory use.
	var alloc := allocation_of(reg)
	var lines: Array = []
	var block_ids: Array = alloc["blocks"].keys()
	block_ids.sort()
	for nsid in block_ids:
		lines.append("# modalloc block %s %d %d" % [nsid,
			int(alloc["blocks"][nsid][0]), int(alloc["blocks"][nsid][1])])
	var item_ids: Array = alloc["items"].keys()
	item_ids.sort()
	for nsid in item_ids:
		lines.append("# modalloc item %s %d" % [nsid,
			int(alloc["items"][nsid])])
	return lines


static func reconcile_allocations(saved: Dictionary, reg: Dictionary,
		edits: Dictionary, unknown: Dictionary,
		inventory: Dictionary, hotbar: Array) -> Dictionary:
	## Remap a loaded save from its recorded allocation to the
	## current registry. Pure: inputs are copied, never mutated.
	## unknown: Vector3i -> nsid String (placeholder sidecar) or a
	## legacy int. Returns {edits, unknown, inventory, hotbar,
	## missing_blocks, missing_items} (missing = in the save, not in
	## the current mod set; their identity is preserved, not lost).
	var current := allocation_of(reg)
	var saved_blocks: Dictionary = saved.get("blocks", {})
	var saved_items: Dictionary = saved.get("items", {})
	var missing_blocks: Array = []
	var missing_items: Array = []
	var slot_to_nsid: Dictionary = {}
	var item_remap: Dictionary = {}
	for nsid in saved_blocks.keys():
		var slot := int(saved_blocks[nsid][0])
		if slot != MOD_PLACEHOLDER_BLOCK:
			slot_to_nsid[slot] = nsid
		if current["blocks"].has(nsid):
			var old_item := int(saved_blocks[nsid][1])
			var new_item := int(current["blocks"][nsid][1])
			if old_item != new_item:
				item_remap[old_item] = new_item
		else:
			missing_blocks.append(nsid)
	for nsid in saved_items.keys():
		if current["items"].has(nsid):
			var old_item := int(saved_items[nsid])
			var new_item := int(current["items"][nsid])
			if old_item != new_item:
				item_remap[old_item] = new_item
		else:
			missing_items.append(nsid)

	var out_unknown: Dictionary = unknown.duplicate()
	var out_edits: Dictionary = {}
	for pos in edits.keys():
		var block := int(edits[pos])
		if slot_to_nsid.has(block):
			var nsid: String = slot_to_nsid[block]
			if current["blocks"].has(nsid) \
					and int(current["blocks"][nsid][0]) \
						!= MOD_PLACEHOLDER_BLOCK:
				out_edits[pos] = int(current["blocks"][nsid][0])
				out_unknown.erase(pos)
			else: # removed, or now over the slot cap: placeholder
				out_edits[pos] = MOD_PLACEHOLDER_BLOCK
				out_unknown[pos] = nsid
		elif block == MOD_PLACEHOLDER_BLOCK \
				and out_unknown.get(pos) is String:
			var nsid2: String = out_unknown[pos]
			if current["blocks"].has(nsid2) \
					and int(current["blocks"][nsid2][0]) \
						!= MOD_PLACEHOLDER_BLOCK:
				out_edits[pos] = int(current["blocks"][nsid2][0])
				out_unknown.erase(pos) # mod returned: restored
			else:
				out_edits[pos] = block # identity stays in sidecar
		else:
			out_edits[pos] = block
	# Sidecar entries whose edit vanished (broken while placeholder
	# handling was absent) must not resurrect anything.
	for pos in out_unknown.keys():
		if out_unknown[pos] is String \
				and int(out_edits.get(pos, -1)) != MOD_PLACEHOLDER_BLOCK:
			out_unknown.erase(pos)

	var out_inventory: Dictionary = {}
	for item_id in inventory.keys():
		var mapped := int(item_remap.get(int(item_id), int(item_id)))
		out_inventory[mapped] = int(out_inventory.get(mapped, 0)) \
			+ int(inventory[item_id])
	var out_hotbar: Array = []
	for item_id in hotbar:
		out_hotbar.append(int(item_remap.get(int(item_id), int(item_id))))
	return {"edits": out_edits, "unknown": out_unknown,
		"inventory": out_inventory, "hotbar": out_hotbar,
		"missing_blocks": missing_blocks, "missing_items": missing_items}

func _call_global(fn_name: String, args: Array, quota: int) -> Dictionary:
	_quota = clampi(quota, 1, MAX_QUOTA)
	_reset_budget()
	var value: Variant = _call_value(_globals.get(fn_name), args, 0)
	if last_error != "":
		return {"ok": false, "value": null, "error": last_error}
	return {"ok": true, "value": _lua_to_gd(value), "error": ""}

func _reset_budget() -> void:
	instructions_used = 0
	last_error = ""
	_depth = 0

func _tick(line: int) -> bool:
	instructions_used += 1
	if instructions_used > _quota:
		_fail("instruction quota exceeded (%d)" % _quota, line)
		return false
	return true

func _fail(message: String, line: int) -> void:
	if last_error == "":
		last_error = ("line %d: %s" % [line, message]) if line > 0 else message

# ---------------------------------------------------------------------------
# Globals / builtins / host table
# ---------------------------------------------------------------------------

func _install_globals() -> void:
	_globals = {}
	for name in ["print", "tostring", "tonumber", "type", "pairs",
			"ipairs"]:
		_globals[name] = {"__builtin": name}
	_globals["math"] = _builtin_table("math",
		["floor", "ceil", "abs", "sqrt", "min", "max", "sin", "cos",
		"random"])
	(_globals["math"] as Dictionary)["pi"] = PI
	_globals["string"] = _builtin_table("string",
		["len", "sub", "upper", "lower", "format", "rep"])
	_globals["table"] = _builtin_table("table",
		["insert", "remove", "concat"])
	_globals["_VERSION"] = "Argutara Lua subset (api %d)" % API_VERSION
	for name in FORBIDDEN_GLOBALS:
		_globals[name] = {"__forbidden": name}
	_install_host_table()

func _builtin_table(lib: String, names: Array) -> Dictionary:
	var table: Dictionary = {}
	for name in names:
		table[name] = {"__builtin": lib + "." + str(name)}
	return table

func _install_host_table() -> void:
	var api: Dictionary = {}
	for name in ["register_block", "register_item", "register_recipe",
			"register_command", "on", "log"]:
		api[name] = {"__builtin": "argutus." + name}
	for event in HOOK_EVENTS:
		api["on_" + event] = {"__builtin": "argutus.on_" + event}
	api["mod_id"] = mod_id
	api["api_version"] = API_VERSION
	for key in _host:
		if not api.has(key):
			api[key] = {"__host_fn": _host[key]}
	_globals["argutus"] = api

func _host_log(text: String) -> void:
	log_lines.append(text)
	if log_lines.size() > 256:
		log_lines.pop_front()
	var cb: Variant = _host.get("log")
	if cb is Callable and (cb as Callable).is_valid():
		(cb as Callable).call(text)

func _register(kind: String, def: Variant, line: int) -> Variant:
	## kind: "blocks" | "items" | "recipes". Validates the def, records
	## it, forwards to the host Callable if present. Returns true, or
	## nil + sandbox error on a bad def (fail loudly, never guess).
	if typeof(def) != TYPE_DICTIONARY:
		_fail("register_%s expects a table" % kind.trim_suffix("s"), line)
		return null
	var gd: Dictionary = _lua_to_gd(def)
	var id := str(gd.get("id", ""))
	var parts := id.split(":")
	# Name part is [a-z0-9_-]: ids are written into save sidecars,
	# so spaces/colons in an id would corrupt the save format.
	var name_ok := parts.size() == 2 and parts[1].length() >= 1 \
		and parts[1].length() <= 48
	if name_ok:
		for i in parts[1].length():
			var c := parts[1].unicode_at(i)
			if not ((c >= 97 and c <= 122) or (c >= 48 and c <= 57)
					or c == 95 or c == 45):
				name_ok = false
				break
	if parts.size() != 2 or not _valid_mod_id(parts[0]) or not name_ok:
		_fail("bad content id '%s' (want namespace:name, name [a-z0-9_-])"
			% id, line)
		return null
	var expected_ns := str(manifest.get("id", ""))
	if expected_ns != "" and parts[0] != expected_ns:
		_fail("content id '%s' outside mod namespace '%s'"
			% [id, expected_ns], line)
		return null
	if kind != "recipes" and str(gd.get("name", "")).strip_edges() == "":
		_fail("'%s' needs a display name" % id, line)
		return null
	for existing in registered[kind]:
		if str(existing.get("id", "")) == id:
			_fail("duplicate registration '%s'" % id, line)
			return null
	# Numeric fields the applied registry consumes: reject nonsense
	# at load instead of silently clamping a typo into the game.
	var ranges := {"hardness": [0.05, 999.0], "light_level": [0, 15],
		"max_stack": [1, 64], "food": [0, 20], "damage": [0, 50],
		"output_count": [1, 64], "drops_count": [0, 64]}
	for field in ranges.keys():
		if gd.has(field):
			if not _is_number(gd[field]) \
					or float(gd[field]) < float(ranges[field][0]) \
					or float(gd[field]) > float(ranges[field][1]):
				_fail("'%s' field %s=%s out of range %s..%s" % [id,
					field, str(gd[field]), str(ranges[field][0]),
					str(ranges[field][1])], line)
				return null
	registered[kind].append(gd)
	var host_key := "register_" + kind.trim_suffix("s")
	var cb: Variant = _host.get(host_key)
	if cb is Callable and (cb as Callable).is_valid():
		return _gd_to_lua((cb as Callable).call(gd))
	return true


static func _valid_event_name(event: String) -> bool:
	# Canonical events, or a namespaced custom event "mymod:something".
	if event in HOOK_EVENTS:
		return true
	var parts := event.split(":")
	if parts.size() != 2 or not _valid_mod_id(parts[0]):
		return false
	if parts[1].is_empty() or parts[1].length() > 48:
		return false
	for i in parts[1].length():
		var c := parts[1].unicode_at(i)
		if not ((c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95):
			return false
	return true

func _register_command(def: Variant, fn: Variant, line: int) -> Variant:
	## register_command("name", fn) or
	## register_command({name, description, usage}, fn).
	var meta: Dictionary = {}
	if typeof(def) == TYPE_STRING:
		meta = {"name": str(def).to_lower()}
	elif typeof(def) == TYPE_DICTIONARY:
		meta = _lua_to_gd(def)
		meta["name"] = str(meta.get("name", "")).to_lower()
	else:
		_fail("register_command(name|{name=...}, function) expected", line)
		return null
	if typeof(fn) != TYPE_DICTIONARY \
			or not (fn as Dictionary).has("__lua_fn"):
		_fail("register_command needs a function", line)
		return null
	var command_name := str(meta["name"]).trim_prefix("/")
	if command_name.length() < 2 or command_name.length() > 32 \
			or not _valid_mod_id(command_name):
		_fail("bad command name '%s' ([a-z][a-z0-9_]{1,31})"
			% command_name, line)
		return null
	if _commands.has(command_name):
		_fail("duplicate command '/%s'" % command_name, line)
		return null
	if _commands.size() >= MAX_COMMANDS_PER_MOD:
		_fail("too many commands (max %d)" % MAX_COMMANDS_PER_MOD, line)
		return null
	meta["name"] = command_name
	meta["description"] = str(meta.get("description", "")).substr(0, 200)
	meta["usage"] = str(meta.get("usage", "/" + command_name)).substr(0, 200)
	meta["mod_id"] = mod_id
	_commands[command_name] = {"meta": meta, "fn": fn}
	registered["commands"].append(meta)
	var cb: Variant = _host.get("register_command")
	if cb is Callable and (cb as Callable).is_valid():
		(cb as Callable).call(meta)
	return true

# ---------------------------------------------------------------------------
# Value conversion between Lua tables and GDScript values
# ---------------------------------------------------------------------------

func _lua_to_gd(value: Variant) -> Variant:
	if typeof(value) == TYPE_DICTIONARY:
		var d: Dictionary = value
		if d.has("__lua_fn") or d.has("__builtin") or d.has("__host_fn") \
				or d.has("__forbidden"):
			return null # functions never leak to the host as data
		var out: Dictionary = {}
		for key in d:
			out[key] = _lua_to_gd(d[key])
		return out
	if typeof(value) == TYPE_ARRAY:
		var out: Array = []
		for item in value:
			out.append(_lua_to_gd(item))
		return out
	return value

func _gd_to_lua(value: Variant) -> Variant:
	if typeof(value) == TYPE_DICTIONARY:
		var out: Dictionary = {}
		for key in value:
			out[key] = _gd_to_lua(value[key])
		return out
	if typeof(value) == TYPE_ARRAY:
		var out: Dictionary = {}
		var arr: Array = value
		for i in arr.size():
			out[i + 1] = _gd_to_lua(arr[i])
		return out
	if value is Callable:
		return {"__host_fn": value}
	return value

static func _truthy(value: Variant) -> bool:
	# Lua truthiness: only nil and false are false (0 and "" are true).
	if value == null:
		return false
	return not (typeof(value) == TYPE_BOOL and value == false)

static func _is_number(value: Variant) -> bool:
	return typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT

static func _type_name(value: Variant) -> String:
	match typeof(value):
		TYPE_NIL:
			return "nil"
		TYPE_BOOL:
			return "boolean"
		TYPE_INT, TYPE_FLOAT:
			return "number"
		TYPE_STRING:
			return "string"
		TYPE_DICTIONARY:
			var d: Dictionary = value
			if d.has("__lua_fn") or d.has("__builtin") or d.has("__host_fn"):
				return "function"
			return "table"
	return "userdata"

static func _lua_tostring(value: Variant) -> String:
	match typeof(value):
		TYPE_NIL:
			return "nil"
		TYPE_BOOL:
			return "true" if value else "false"
		TYPE_INT:
			return str(value)
		TYPE_FLOAT:
			var f := float(value)
			if f == floor(f) and absf(f) < 1.0e15:
				return str(int(f))
			return str(f)
		TYPE_STRING:
			return value
		TYPE_DICTIONARY:
			return _type_name(value) + ": <sandboxed>"
	return str(value)

# ---------------------------------------------------------------------------
# Lexer
# ---------------------------------------------------------------------------

func _lex(src: String) -> Dictionary:
	var tokens: Array = []
	var i := 0
	var line := 1
	var n := src.length()
	while i < n:
		var c := src.unicode_at(i)
		if c == 10:
			line += 1
			i += 1
			continue
		if c == 32 or c == 9 or c == 13:
			i += 1
			continue
		# Comments: -- line, --[[ block ]]
		if c == 45 and i + 1 < n and src.unicode_at(i + 1) == 45:
			if i + 3 < n and src.substr(i + 2, 2) == "[[":
				var close := src.find("]]", i + 4)
				if close < 0:
					return {"ok": false,
						"error": "line %d: unterminated block comment" % line}
				line += src.substr(i, close + 2 - i).count("\n")
				i = close + 2
			else:
				while i < n and src.unicode_at(i) != 10:
					i += 1
			continue
		# Long string [[...]]
		if c == 91 and i + 1 < n and src.unicode_at(i + 1) == 91:
			var close := src.find("]]", i + 2)
			if close < 0:
				return {"ok": false,
					"error": "line %d: unterminated long string" % line}
			var text := src.substr(i + 2, close - i - 2)
			if text.begins_with("\n"):
				text = text.substr(1)
			line += text.count("\n")
			tokens.append({"t": "str", "v": text, "line": line})
			i = close + 2
			continue
		# Quoted string
		if c == 34 or c == 39:
			var quote := c
			var start_line := line
			i += 1
			var text := ""
			var closed := false
			while i < n:
				var ch := src.unicode_at(i)
				if ch == quote:
					closed = true
					i += 1
					break
				if ch == 10:
					break
				if ch == 92 and i + 1 < n: # backslash escape
					var esc := src.unicode_at(i + 1)
					match esc:
						110: text += "\n"
						116: text += "\t"
						114: text += "\r"
						92: text += "\\"
						34: text += "\""
						39: text += "'"
						_: text += String.chr(esc)
					i += 2
					continue
				text += String.chr(ch)
				i += 1
			if not closed:
				return {"ok": false,
					"error": "line %d: unterminated string" % start_line}
			if text.to_utf8_buffer().size() > MAX_STRING_BYTES:
				return {"ok": false,
					"error": "line %d: string too large" % start_line}
			tokens.append({"t": "str", "v": text, "line": start_line})
			continue
		# Number (also .5 form; .. concat handled below first)
		var next_c := src.unicode_at(i + 1) if i + 1 < n else 0
		if (c >= 48 and c <= 57) or (c == 46 and next_c >= 48 and next_c <= 57):
			var start := i
			if c == 48 and i + 1 < n and (src.unicode_at(i + 1) == 120
					or src.unicode_at(i + 1) == 88):
				i += 2
				while i < n and _is_hex(src.unicode_at(i)):
					i += 1
				tokens.append({"t": "num",
					"v": src.substr(start, i - start).hex_to_int(),
					"line": line})
				continue
			var seen_dot := false
			while i < n:
				var ch := src.unicode_at(i)
				if ch >= 48 and ch <= 57:
					i += 1
				elif ch == 46 and not seen_dot \
						and not (i + 1 < n and src.unicode_at(i + 1) == 46):
					seen_dot = true
					i += 1
				elif ch == 101 or ch == 69: # e / E exponent
					i += 1
					if i < n and (src.unicode_at(i) == 43
							or src.unicode_at(i) == 45):
						i += 1
					while i < n and src.unicode_at(i) >= 48 \
							and src.unicode_at(i) <= 57:
						i += 1
					break
				else:
					break
			var text := src.substr(start, i - start)
			var value: Variant = float(text) if (seen_dot
				or text.contains("e") or text.contains("E")) else int(text)
			tokens.append({"t": "num", "v": value, "line": line})
			continue
		# Name / keyword
		if (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95:
			var start := i
			while i < n:
				var ch := src.unicode_at(i)
				if (ch >= 65 and ch <= 90) or (ch >= 97 and ch <= 122) \
						or (ch >= 48 and ch <= 57) or ch == 95:
					i += 1
				else:
					break
			var word := src.substr(start, i - start)
			tokens.append({"t": "kw" if KEYWORDS.has(word) else "name",
				"v": word, "line": line})
			continue
		# Operators, longest first
		var three := src.substr(i, 3) if i + 2 < n else ""
		var two := src.substr(i, 2) if i + 1 < n else ""
		if three == "...":
			tokens.append({"t": "op", "v": "...", "line": line})
			i += 3
			continue
		if two in ["==", "~=", "<=", ">=", "..", "//"]:
			tokens.append({"t": "op", "v": two, "line": line})
			i += 2
			continue
		var single := String.chr(c)
		if single in ["+", "-", "*", "/", "%", "^", "#", "<", ">", "=",
				"(", ")", "{", "}", "[", "]", ";", ":", ",", "."]:
			tokens.append({"t": "op", "v": single, "line": line})
			i += 1
			continue
		return {"ok": false,
			"error": "line %d: unexpected character '%s'" % [line, single]}
	tokens.append({"t": "eof", "v": "", "line": line})
	return {"ok": true, "tokens": tokens, "error": ""}

static func _is_hex(c: int) -> bool:
	return (c >= 48 and c <= 57) or (c >= 65 and c <= 70) \
		or (c >= 97 and c <= 102)

# ---------------------------------------------------------------------------
# Parser (recursive descent; AST nodes are Dictionaries with "k" kind)
# ---------------------------------------------------------------------------

func _peek(p: Dictionary) -> Dictionary:
	return p["tokens"][mini(int(p["pos"]), (p["tokens"] as Array).size() - 1)]

func _advance(p: Dictionary) -> Dictionary:
	var tok := _peek(p)
	p["pos"] = int(p["pos"]) + 1
	return tok

func _parse_error(p: Dictionary, message: String) -> void:
	if str(p["error"]) == "":
		p["error"] = "line %d: %s" % [int(_peek(p)["line"]), message]

func _is_kw(p: Dictionary, word: String) -> bool:
	var tok := _peek(p)
	return tok["t"] == "kw" and tok["v"] == word

func _is_op(p: Dictionary, op: String) -> bool:
	var tok := _peek(p)
	return tok["t"] == "op" and tok["v"] == op

func _expect_kw(p: Dictionary, word: String) -> bool:
	if _is_kw(p, word):
		_advance(p)
		return true
	_parse_error(p, "expected '%s', got '%s'" % [word, str(_peek(p)["v"])])
	return false

func _expect_op(p: Dictionary, op: String) -> bool:
	if _is_op(p, op):
		_advance(p)
		return true
	_parse_error(p, "expected '%s', got '%s'" % [op, str(_peek(p)["v"])])
	return false

func _parse_block(p: Dictionary, terminators: Array) -> Array:
	var stmts: Array = []
	while str(p["error"]) == "":
		var tok := _peek(p)
		if tok["t"] == "eof":
			break
		if tok["t"] == "kw" and terminators.has(tok["v"]):
			break
		if _is_op(p, ";"):
			_advance(p)
			continue
		var stmt := _parse_stmt(p)
		if str(p["error"]) != "":
			break
		if not stmt.is_empty():
			stmts.append(stmt)
		if stmt.get("k") == "return":
			break
	return stmts

func _parse_stmt(p: Dictionary) -> Dictionary:
	var tok := _peek(p)
	var line := int(tok["line"])
	if tok["t"] == "kw":
		match str(tok["v"]):
			"local":
				_advance(p)
				if _is_kw(p, "function"):
					_advance(p)
					var name_tok := _advance(p)
					if name_tok["t"] != "name":
						_parse_error(p, "expected function name")
						return {}
					return {"k": "localfunc", "name": name_tok["v"],
						"func": _parse_func_body(p), "line": line}
				var names: Array = []
				while true:
					var name_tok := _advance(p)
					if name_tok["t"] != "name":
						_parse_error(p, "expected variable name")
						return {}
					names.append(name_tok["v"])
					if _is_op(p, ","):
						_advance(p)
					else:
						break
				var exprs: Array = []
				if _is_op(p, "="):
					_advance(p)
					exprs = _parse_expr_list(p)
				return {"k": "local", "names": names, "exprs": exprs,
					"line": line}
			"function":
				_advance(p)
				# function name() / function t.f() (no colon methods)
				var target: Dictionary = {}
				var name_tok := _advance(p)
				if name_tok["t"] != "name":
					_parse_error(p, "expected function name")
					return {}
				target = {"k": "name", "v": name_tok["v"], "line": line}
				while _is_op(p, "."):
					_advance(p)
					var field := _advance(p)
					if field["t"] != "name":
						_parse_error(p, "expected field name after '.'")
						return {}
					target = {"k": "index", "obj": target,
						"key": {"k": "lit", "v": field["v"], "line": line},
						"line": line}
				if _is_op(p, ":"):
					_parse_error(p, "colon method syntax not in subset")
					return {}
				return {"k": "assign", "targets": [target],
					"exprs": [_parse_func_body(p)], "line": line}
			"if":
				_advance(p)
				var arms: Array = []
				var cond := _parse_expr(p, 0)
				_expect_kw(p, "then")
				arms.append({"cond": cond,
					"body": _parse_block(p, ["elseif", "else", "end"])})
				while _is_kw(p, "elseif"):
					_advance(p)
					var arm_cond := _parse_expr(p, 0)
					_expect_kw(p, "then")
					arms.append({"cond": arm_cond,
						"body": _parse_block(p, ["elseif", "else", "end"])})
				var else_body: Array = []
				if _is_kw(p, "else"):
					_advance(p)
					else_body = _parse_block(p, ["end"])
				_expect_kw(p, "end")
				return {"k": "if", "arms": arms, "else_body": else_body,
					"line": line}
			"while":
				_advance(p)
				var cond := _parse_expr(p, 0)
				_expect_kw(p, "do")
				var body := _parse_block(p, ["end"])
				_expect_kw(p, "end")
				return {"k": "while", "cond": cond, "body": body,
					"line": line}
			"repeat":
				_advance(p)
				var body := _parse_block(p, ["until"])
				_expect_kw(p, "until")
				var cond := _parse_expr(p, 0)
				return {"k": "repeat", "body": body, "cond": cond,
					"line": line}
			"for":
				_advance(p)
				var first := _advance(p)
				if first["t"] != "name":
					_parse_error(p, "expected loop variable")
					return {}
				if _is_op(p, "="): # numeric for
					_advance(p)
					var start := _parse_expr(p, 0)
					_expect_op(p, ",")
					var stop := _parse_expr(p, 0)
					var step: Dictionary = {}
					if _is_op(p, ","):
						_advance(p)
						step = _parse_expr(p, 0)
					_expect_kw(p, "do")
					var body := _parse_block(p, ["end"])
					_expect_kw(p, "end")
					return {"k": "fornum", "name": first["v"],
						"start": start, "stop": stop, "step": step,
						"body": body, "line": line}
				var names: Array = [first["v"]]
				while _is_op(p, ","):
					_advance(p)
					var extra := _advance(p)
					if extra["t"] != "name":
						_parse_error(p, "expected loop variable")
						return {}
					names.append(extra["v"])
				_expect_kw(p, "in")
				var exprs := _parse_expr_list(p)
				_expect_kw(p, "do")
				var body := _parse_block(p, ["end"])
				_expect_kw(p, "end")
				return {"k": "forgen", "names": names, "exprs": exprs,
					"body": body, "line": line}
			"do":
				_advance(p)
				var body := _parse_block(p, ["end"])
				_expect_kw(p, "end")
				return {"k": "do", "body": body, "line": line}
			"return":
				_advance(p)
				var exprs: Array = []
				var next_tok := _peek(p)
				if not (next_tok["t"] == "eof"
						or (next_tok["t"] == "kw"
							and next_tok["v"] in ["end", "else", "elseif",
								"until"])
						or _is_op(p, ";")):
					exprs = _parse_expr_list(p)
				return {"k": "return", "exprs": exprs, "line": line}
			"break":
				_advance(p)
				return {"k": "break", "line": line}
	# Expression statement: call, or assignment to name/index targets.
	var first_expr := _parse_suffixed(p)
	if str(p["error"]) != "":
		return {}
	if _is_op(p, "=") or _is_op(p, ","):
		var targets: Array = [first_expr]
		while _is_op(p, ","):
			_advance(p)
			targets.append(_parse_suffixed(p))
		_expect_op(p, "=")
		var exprs := _parse_expr_list(p)
		for target in targets:
			if target.get("k") not in ["name", "index"]:
				_parse_error(p, "invalid assignment target")
				return {}
		return {"k": "assign", "targets": targets, "exprs": exprs,
			"line": line}
	if first_expr.get("k") == "call":
		return {"k": "callstmt", "call": first_expr, "line": line}
	_parse_error(p, "expected a call or assignment")
	return {}

func _parse_expr_list(p: Dictionary) -> Array:
	var exprs: Array = [_parse_expr(p, 0)]
	while _is_op(p, ","):
		_advance(p)
		exprs.append(_parse_expr(p, 0))
	return exprs

func _bin_prec(tok: Dictionary) -> Array:
	## [left_prec, right_prec, op] or [] when not a binary operator.
	if tok["t"] == "kw":
		if tok["v"] == "or":
			return [1, 1, "or"]
		if tok["v"] == "and":
			return [2, 2, "and"]
		return []
	if tok["t"] != "op":
		return []
	match str(tok["v"]):
		"<", ">", "<=", ">=", "~=", "==":
			return [3, 3, tok["v"]]
		"..":
			return [5, 4, ".."] # right-associative
		"+", "-":
			return [6, 6, tok["v"]]
		"*", "/", "//", "%":
			return [7, 7, tok["v"]]
		"^":
			return [10, 9, "^"] # right-associative
	return []

func _parse_expr(p: Dictionary, min_prec: int) -> Dictionary:
	p["depth"] = int(p["depth"]) + 1
	if int(p["depth"]) > MAX_PARSE_DEPTH:
		_parse_error(p, "expression nested too deeply")
		return {"k": "lit", "v": null, "line": 0}
	var left: Dictionary
	var tok := _peek(p)
	if (tok["t"] == "op" and tok["v"] in ["-", "#"]) \
			or (tok["t"] == "kw" and tok["v"] == "not"):
		_advance(p)
		left = {"k": "un", "op": tok["v"],
			"e": _parse_expr(p, 8), "line": int(tok["line"])}
	else:
		left = _parse_suffixed(p)
	while str(p["error"]) == "":
		var prec := _bin_prec(_peek(p))
		if prec.is_empty() or int(prec[0]) <= min_prec:
			break
		var op_tok := _advance(p)
		var right := _parse_expr(p, int(prec[1]))
		left = {"k": "bin", "op": prec[2], "l": left, "r": right,
			"line": int(op_tok["line"])}
	p["depth"] = int(p["depth"]) - 1
	return left

func _parse_suffixed(p: Dictionary) -> Dictionary:
	var tok := _peek(p)
	var line := int(tok["line"])
	var expr: Dictionary
	if tok["t"] == "num" or tok["t"] == "str":
		_advance(p)
		expr = {"k": "lit", "v": tok["v"], "line": line}
	elif tok["t"] == "name":
		_advance(p)
		expr = {"k": "name", "v": tok["v"], "line": line}
	elif tok["t"] == "kw" and tok["v"] in ["nil", "true", "false"]:
		_advance(p)
		expr = {"k": "lit",
			"v": null if tok["v"] == "nil" else tok["v"] == "true",
			"line": line}
	elif tok["t"] == "kw" and tok["v"] == "function":
		_advance(p)
		expr = _parse_func_body(p)
	elif _is_op(p, "("):
		_advance(p)
		expr = _parse_expr(p, 0)
		_expect_op(p, ")")
	elif _is_op(p, "{"):
		expr = _parse_table(p)
	elif _is_op(p, "..."):
		_parse_error(p, "varargs (...) not in subset")
		return {"k": "lit", "v": null, "line": line}
	else:
		_parse_error(p, "unexpected '%s'" % str(tok["v"]))
		return {"k": "lit", "v": null, "line": line}
	# Suffixes: .field, [expr], (args)
	while str(p["error"]) == "":
		if _is_op(p, "."):
			_advance(p)
			var field := _advance(p)
			if field["t"] != "name":
				_parse_error(p, "expected field name after '.'")
				break
			expr = {"k": "index", "obj": expr,
				"key": {"k": "lit", "v": field["v"], "line": line},
				"line": line}
		elif _is_op(p, "["):
			_advance(p)
			var key := _parse_expr(p, 0)
			_expect_op(p, "]")
			expr = {"k": "index", "obj": expr, "key": key, "line": line}
		elif _is_op(p, "("):
			_advance(p)
			var args: Array = []
			if not _is_op(p, ")"):
				args = _parse_expr_list(p)
			_expect_op(p, ")")
			expr = {"k": "call", "fn": expr, "args": args, "line": line}
		elif _is_op(p, ":"):
			_parse_error(p, "colon method syntax not in subset")
			break
		else:
			break
	return expr

func _parse_table(p: Dictionary) -> Dictionary:
	var line := int(_peek(p)["line"])
	_expect_op(p, "{")
	var items: Array = []
	while not _is_op(p, "}") and str(p["error"]) == "":
		if _peek(p)["t"] == "name" \
				and int(p["pos"]) + 1 < (p["tokens"] as Array).size() \
				and p["tokens"][int(p["pos"]) + 1]["t"] == "op" \
				and p["tokens"][int(p["pos"]) + 1]["v"] == "=":
			var key_name := str(_advance(p)["v"])
			_advance(p) # =
			items.append({"key": {"k": "lit", "v": key_name, "line": line},
				"val": _parse_expr(p, 0)})
		elif _is_op(p, "["):
			_advance(p)
			var key := _parse_expr(p, 0)
			_expect_op(p, "]")
			_expect_op(p, "=")
			items.append({"key": key, "val": _parse_expr(p, 0)})
		else:
			items.append({"key": {}, "val": _parse_expr(p, 0)})
		if _is_op(p, ",") or _is_op(p, ";"):
			_advance(p)
		else:
			break
	_expect_op(p, "}")
	return {"k": "table", "items": items, "line": line}

func _parse_func_body(p: Dictionary) -> Dictionary:
	var line := int(_peek(p)["line"])
	_expect_op(p, "(")
	var params: Array = []
	if not _is_op(p, ")"):
		while true:
			var param := _advance(p)
			if param["t"] != "name":
				_parse_error(p, "expected parameter name")
				break
			params.append(param["v"])
			if _is_op(p, ","):
				_advance(p)
			else:
				break
	_expect_op(p, ")")
	var body := _parse_block(p, ["end"])
	_expect_kw(p, "end")
	return {"k": "func", "params": params, "body": body, "line": line}

# ---------------------------------------------------------------------------
# Interpreter
# ---------------------------------------------------------------------------

func _exec_block(stmts: Array, scopes: Array) -> Dictionary:
	## Returns flow: {type: "normal"|"return"|"break", value}.
	for stmt in stmts:
		if last_error != "":
			return {"type": "normal", "value": null}
		var flow := _exec_stmt(stmt, scopes)
		if flow["type"] != "normal":
			return flow
	return {"type": "normal", "value": null}

func _child_scopes(scopes: Array) -> Array:
	var out := scopes.duplicate()
	out.append({})
	return out

func _exec_stmt(stmt: Dictionary, scopes: Array) -> Dictionary:
	var line := int(stmt.get("line", 0))
	if not _tick(line):
		return {"type": "normal", "value": null}
	match str(stmt["k"]):
		"local":
			var values := _eval_list(stmt["exprs"], scopes)
			var scope: Dictionary = scopes[scopes.size() - 1]
			var names: Array = stmt["names"]
			for i in names.size():
				scope[names[i]] = values[i] if i < values.size() else null
		"localfunc":
			var scope: Dictionary = scopes[scopes.size() - 1]
			# Bind first so the closure can recurse on its own name.
			scope[stmt["name"]] = null
			scope[stmt["name"]] = _make_function(stmt["func"], scopes)
		"assign":
			var values := _eval_list(stmt["exprs"], scopes)
			var targets: Array = stmt["targets"]
			for i in targets.size():
				_assign_target(targets[i],
					values[i] if i < values.size() else null, scopes, line)
		"callstmt":
			_eval(stmt["call"], scopes)
		"if":
			var took_arm := false
			for arm in stmt["arms"]:
				if _truthy(_eval(arm["cond"], scopes)):
					took_arm = true
					return _exec_block(arm["body"], _child_scopes(scopes))
				if last_error != "":
					break
			if not took_arm and last_error == "" \
					and not (stmt["else_body"] as Array).is_empty():
				return _exec_block(stmt["else_body"], _child_scopes(scopes))
		"while":
			while last_error == "" and _truthy(_eval(stmt["cond"], scopes)):
				if not _tick(line):
					break
				var flow := _exec_block(stmt["body"], _child_scopes(scopes))
				if flow["type"] == "return":
					return flow
				if flow["type"] == "break":
					break
		"repeat":
			while last_error == "":
				if not _tick(line):
					break
				var inner := _child_scopes(scopes)
				var flow := _exec_block(stmt["body"], inner)
				if flow["type"] == "return":
					return flow
				if flow["type"] == "break":
					break
				# until sees the body's locals (Lua semantics).
				if _truthy(_eval(stmt["cond"], inner)):
					break
		"fornum":
			var start: Variant = _eval(stmt["start"], scopes)
			var stop: Variant = _eval(stmt["stop"], scopes)
			var step: Variant = 1
			if not (stmt["step"] as Dictionary).is_empty():
				step = _eval(stmt["step"], scopes)
			if not (_is_number(start) and _is_number(stop)
					and _is_number(step)):
				_fail("numeric for needs numbers", line)
				return {"type": "normal", "value": null}
			if float(step) == 0.0:
				_fail("numeric for step is zero", line)
				return {"type": "normal", "value": null}
			var value := float(start)
			var keep_int := typeof(start) == TYPE_INT \
				and typeof(step) == TYPE_INT
			while last_error == "" and ((float(step) > 0.0
					and value <= float(stop))
					or (float(step) < 0.0 and value >= float(stop))):
				if not _tick(line):
					break
				var inner := _child_scopes(scopes)
				(inner[inner.size() - 1] as Dictionary)[stmt["name"]] = \
					int(value) if keep_int else value
				var flow := _exec_block(stmt["body"], inner)
				if flow["type"] == "return":
					return flow
				if flow["type"] == "break":
					break
				value += float(step)
		"forgen":
			var flow := _exec_forgen(stmt, scopes, line)
			if flow["type"] != "normal":
				return flow
		"do":
			return _exec_block(stmt["body"], _child_scopes(scopes))
		"return":
			var values := _eval_list(stmt["exprs"], scopes)
			return {"type": "return",
				"value": values[0] if not values.is_empty() else null}
		"break":
			return {"type": "break", "value": null}
	return {"type": "normal", "value": null}

func _exec_forgen(stmt: Dictionary, scopes: Array,
		line: int) -> Dictionary:
	# exprs is pairs(t) / ipairs(t) / a bare table.
	var exprs: Array = stmt["exprs"]
	var mode := "pairs"
	var table_value: Variant = null
	if exprs.size() == 1 and exprs[0].get("k") == "call" \
			and exprs[0]["fn"].get("k") == "name" \
			and exprs[0]["fn"]["v"] in ["pairs", "ipairs"]:
		mode = str(exprs[0]["fn"]["v"])
		var args: Array = exprs[0]["args"]
		table_value = _eval(args[0], scopes) if not args.is_empty() else null
	elif exprs.size() == 1:
		table_value = _eval(exprs[0], scopes)
	else:
		_fail("generic for takes pairs(t), ipairs(t), or a table", line)
		return {"type": "normal", "value": null}
	if typeof(table_value) != TYPE_DICTIONARY \
			or (table_value as Dictionary).has("__forbidden"):
		_fail("generic for needs a table", line)
		return {"type": "normal", "value": null}
	var table: Dictionary = table_value
	var keys: Array = []
	if mode == "ipairs":
		var i := 1
		while table.has(i):
			keys.append(i)
			i += 1
	else:
		keys = table.keys()
		keys.sort_custom(func(a: Variant, b: Variant) -> bool:
			if _is_number(a) and _is_number(b):
				return float(a) < float(b)
			if _is_number(a):
				return true
			if _is_number(b):
				return false
			return str(a) < str(b))
	var names: Array = stmt["names"]
	for key in keys:
		if last_error != "" or not _tick(line):
			break
		if not table.has(key):
			continue # deleted mid-iteration; skip like Lua allows
		var inner := _child_scopes(scopes)
		var scope: Dictionary = inner[inner.size() - 1]
		scope[names[0]] = key
		if names.size() > 1:
			scope[names[1]] = table[key]
		var flow := _exec_block(stmt["body"], inner)
		if flow["type"] == "return":
			return flow
		if flow["type"] == "break":
			break
	return {"type": "normal", "value": null}

func _eval_list(exprs: Array, scopes: Array) -> Array:
	var values: Array = []
	for expr in exprs:
		values.append(_eval(expr, scopes))
		if last_error != "":
			break
	return values

func _lookup(name: String, scopes: Array) -> Variant:
	for i in range(scopes.size() - 1, -1, -1):
		if (scopes[i] as Dictionary).has(name):
			return scopes[i][name]
	return _globals.get(name)

func _assign_target(target: Dictionary, value: Variant,
		scopes: Array, line: int) -> void:
	if target["k"] == "name":
		var name := str(target["v"])
		for i in range(scopes.size() - 1, -1, -1):
			if (scopes[i] as Dictionary).has(name):
				scopes[i][name] = value
				return
		_globals[name] = value
		return
	# index target
	var obj: Variant = _eval(target["obj"], scopes)
	var key: Variant = _eval(target["key"], scopes)
	if typeof(obj) != TYPE_DICTIONARY:
		_fail("attempt to index a %s value" % _type_name(obj), line)
		return
	var table: Dictionary = obj
	if table.has("__forbidden"):
		_fail("'%s' is not available in the sandbox"
			% str(table["__forbidden"]), line)
		return
	if key == null:
		_fail("table index is nil", line)
		return
	if value == null:
		table.erase(key)
	else:
		if not table.has(key) and table.size() >= MAX_TABLE_ENTRIES:
			_fail("table too large (max %d entries)" % MAX_TABLE_ENTRIES,
				line)
			return
		table[key] = value

func _make_function(node: Dictionary, scopes: Array) -> Dictionary:
	return {"__lua_fn": true, "params": node["params"],
		"body": node["body"], "scopes": scopes.duplicate()}

func _eval(node: Dictionary, scopes: Array) -> Variant:
	if last_error != "":
		return null
	var line := int(node.get("line", 0))
	if not _tick(line):
		return null
	match str(node["k"]):
		"lit":
			return node["v"]
		"name":
			return _lookup(str(node["v"]), scopes)
		"func":
			return _make_function(node, scopes)
		"table":
			var table: Dictionary = {}
			var next_index := 1
			for item in node["items"]:
				var value: Variant = _eval(item["val"], scopes)
				if last_error != "":
					return null
				var key: Variant
				if (item["key"] as Dictionary).is_empty():
					key = next_index
					next_index += 1
				else:
					key = _eval(item["key"], scopes)
				if key == null:
					_fail("table index is nil", line)
					return null
				if value != null:
					table[key] = value
				if table.size() > MAX_TABLE_ENTRIES:
					_fail("table too large", line)
					return null
			return table
		"index":
			var obj: Variant = _eval(node["obj"], scopes)
			var key: Variant = _eval(node["key"], scopes)
			return _index_value(obj, key, line)
		"call":
			var fn: Variant = _eval(node["fn"], scopes)
			var args := _eval_list(node["args"], scopes)
			if last_error != "":
				return null
			return _call_value(fn, args, line)
		"un":
			var value: Variant = _eval(node["e"], scopes)
			match str(node["op"]):
				"not":
					return not _truthy(value)
				"-":
					var num: Variant = _to_number(value)
					if num == null:
						_fail("attempt to negate a %s value"
							% _type_name(value), line)
						return null
					return -num
				"#":
					if typeof(value) == TYPE_STRING:
						return (value as String).length()
					if typeof(value) == TYPE_DICTIONARY:
						return _table_length(value)
					_fail("attempt to get length of a %s value"
						% _type_name(value), line)
					return null
		"bin":
			return _eval_bin(node, scopes, line)
	return null

func _index_value(obj: Variant, key: Variant, line: int) -> Variant:
	if typeof(obj) == TYPE_DICTIONARY:
		var table: Dictionary = obj
		if table.has("__forbidden"):
			_fail("'%s' is not available in the sandbox"
				% str(table["__forbidden"]), line)
			return null
		return table.get(key)
	if typeof(obj) == TYPE_STRING:
		# ("text").upper style access to the string library.
		var lib: Dictionary = _globals.get("string", {})
		return lib.get(key)
	_fail("attempt to index a %s value" % _type_name(obj), line)
	return null

static func _table_length(table: Dictionary) -> int:
	var n := 0
	while table.has(n + 1):
		n += 1
	return n

func _to_number(value: Variant) -> Variant:
	## Number, or numeric string coerced (Lua), else null.
	if _is_number(value):
		return value
	if typeof(value) == TYPE_STRING:
		var text := (value as String).strip_edges()
		if text.is_valid_int():
			return int(text)
		if text.is_valid_float():
			return float(text)
	return null

func _eval_bin(node: Dictionary, scopes: Array, line: int) -> Variant:
	var op := str(node["op"])
	# Short-circuit logic returns operand values, Lua-style.
	if op == "and":
		var left: Variant = _eval(node["l"], scopes)
		return _eval(node["r"], scopes) if _truthy(left) else left
	if op == "or":
		var left: Variant = _eval(node["l"], scopes)
		return left if _truthy(left) else _eval(node["r"], scopes)
	var left: Variant = _eval(node["l"], scopes)
	var right: Variant = _eval(node["r"], scopes)
	if last_error != "":
		return null
	match op:
		"==":
			return _lua_equals(left, right)
		"~=":
			return not _lua_equals(left, right)
		"<", ">", "<=", ">=":
			if _is_number(left) and _is_number(right):
				match op:
					"<": return float(left) < float(right)
					">": return float(left) > float(right)
					"<=": return float(left) <= float(right)
					">=": return float(left) >= float(right)
			if typeof(left) == TYPE_STRING \
					and typeof(right) == TYPE_STRING:
				match op:
					"<": return left < right
					">": return left > right
					"<=": return left <= right
					">=": return left >= right
			_fail("attempt to compare %s with %s"
				% [_type_name(left), _type_name(right)], line)
			return null
		"..":
			if not (_is_number(left) or typeof(left) == TYPE_STRING) \
					or not (_is_number(right)
						or typeof(right) == TYPE_STRING):
				_fail("attempt to concatenate a %s value"
					% _type_name(left if not _is_number(left)
						and typeof(left) != TYPE_STRING else right), line)
				return null
			var joined := _lua_tostring(left) + _lua_tostring(right)
			if joined.to_utf8_buffer().size() > MAX_STRING_BYTES:
				_fail("string too large", line)
				return null
			return joined
	# Arithmetic.
	var a: Variant = _to_number(left)
	var b: Variant = _to_number(right)
	if a == null or b == null:
		_fail("attempt to do arithmetic on a %s value"
			% _type_name(left if a == null else right), line)
		return null
	var both_int := typeof(a) == TYPE_INT and typeof(b) == TYPE_INT
	match op:
		"+":
			return int(a) + int(b) if both_int else float(a) + float(b)
		"-":
			return int(a) - int(b) if both_int else float(a) - float(b)
		"*":
			return int(a) * int(b) if both_int else float(a) * float(b)
		"/":
			if float(b) == 0.0:
				_fail("division by zero", line)
				return null
			return float(a) / float(b)
		"//":
			if float(b) == 0.0:
				_fail("division by zero", line)
				return null
			var q: float = floor(float(a) / float(b))
			return int(q) if both_int else q
		"%":
			if float(b) == 0.0:
				_fail("modulo by zero", line)
				return null
			# Lua modulo: result takes the divisor's sign.
			var r := fmod(float(a), float(b))
			if r != 0.0 and ((r < 0.0) != (float(b) < 0.0)):
				r += float(b)
			return int(r) if both_int else r
		"^":
			return pow(float(a), float(b))
	_fail("unknown operator '%s'" % op, line)
	return null

static func _lua_equals(a: Variant, b: Variant) -> bool:
	if _is_number(a) and _is_number(b):
		return float(a) == float(b)
	if typeof(a) != typeof(b):
		return false
	if typeof(a) == TYPE_DICTIONARY:
		return is_same(a, b) # tables compare by identity in Lua
	return a == b

func _call_value(fn: Variant, args: Array, line: int) -> Variant:
	if typeof(fn) != TYPE_DICTIONARY:
		_fail("attempt to call a %s value" % _type_name(fn), line)
		return null
	var table: Dictionary = fn
	if table.has("__forbidden"):
		_fail("'%s' is not available in the sandbox"
			% str(table["__forbidden"]), line)
		return null
	if _depth >= MAX_CALL_DEPTH:
		_fail("call depth exceeded (max %d)" % MAX_CALL_DEPTH, line)
		return null
	_depth += 1
	var result: Variant = null
	if table.has("__lua_fn"):
		var scopes: Array = (table["scopes"] as Array).duplicate()
		var frame: Dictionary = {}
		var params: Array = table["params"]
		for i in params.size():
			frame[params[i]] = args[i] if i < args.size() else null
		scopes.append(frame)
		var flow := _exec_block(table["body"], scopes)
		result = flow.get("value")
	elif table.has("__builtin"):
		result = _call_builtin(str(table["__builtin"]), args, line)
	elif table.has("__host_fn"):
		var cb: Callable = table["__host_fn"]
		if cb.is_valid():
			var gd_args: Array = []
			for arg in args:
				gd_args.append(_lua_to_gd(arg))
			result = _gd_to_lua(cb.callv(gd_args))
		else:
			_fail("host function unavailable", line)
	else:
		_fail("attempt to call a table value", line)
	_depth -= 1
	return result

# ---------------------------------------------------------------------------
# Builtins
# ---------------------------------------------------------------------------

func _call_builtin(name: String, args: Array, line: int) -> Variant:
	var a0: Variant = args[0] if args.size() > 0 else null
	if name.begins_with("argutus.on_"):
		# argutus.on_block_break(fn) sugar for argutus.on("block_break", fn)
		var event := normalize_event(name.trim_prefix("argutus."))
		if typeof(a0) != TYPE_DICTIONARY \
				or not (a0 as Dictionary).has("__lua_fn"):
			_fail("%s(function) expected" % name, line)
			return null
		return true if _add_hook(event, a0, line) else null
	var a1: Variant = args[1] if args.size() > 1 else null
	var a2: Variant = args[2] if args.size() > 2 else null
	match name:
		"print":
			var parts: Array[String] = []
			for arg in args:
				parts.append(_lua_tostring(arg))
			_host_log("\t".join(parts))
			return null
		"tostring":
			return _lua_tostring(a0)
		"tonumber":
			return _to_number(a0)
		"type":
			return _type_name(a0)
		"pairs", "ipairs":
			# Only meaningful as a generic-for header (handled in the
			# parser/executor); calling it as a value is a subset limit.
			_fail("%s() is only supported in a for loop" % name, line)
			return null
		"argutus.log":
			_host_log(_lua_tostring(a0))
			return null
		"argutus.register_block":
			return _register("blocks", a0, line)
		"argutus.register_item":
			return _register("items", a0, line)
		"argutus.register_recipe":
			return _register("recipes", a0, line)
		"argutus.on":
			if typeof(a0) != TYPE_STRING or typeof(a1) != TYPE_DICTIONARY \
					or not (a1 as Dictionary).has("__lua_fn"):
				_fail("argutus.on(event, function) expected", line)
				return null
			var event := normalize_event(str(a0))
			if not _valid_event_name(event):
				_fail("bad hook event '%s'" % str(a0), line)
				return null
			if not _add_hook(event, a1, line):
				return null
			var cb: Variant = _host.get("on")
			if cb is Callable and (cb as Callable).is_valid():
				(cb as Callable).call(event)
			return true
		"argutus.register_command":
			return _register_command(a0, a1, line)
		"math.floor":
			return int(floor(float(_need_number(a0, name, line))))
		"math.ceil":
			return int(ceil(float(_need_number(a0, name, line))))
		"math.abs":
			var v: Variant = _need_number(a0, name, line)
			return absi(int(v)) if typeof(v) == TYPE_INT else absf(float(v))
		"math.sqrt":
			return sqrt(float(_need_number(a0, name, line)))
		"math.sin":
			return sin(float(_need_number(a0, name, line)))
		"math.cos":
			return cos(float(_need_number(a0, name, line)))
		"math.min", "math.max":
			if args.is_empty():
				_fail(name + " needs arguments", line)
				return null
			var best: Variant = _need_number(args[0], name, line)
			for arg in args:
				var v: Variant = _need_number(arg, name, line)
				if name == "math.min" and float(v) < float(best):
					best = v
				if name == "math.max" and float(v) > float(best):
					best = v
			return best
		"math.random":
			# Deterministic per-VM LCG: mods must not be a covert
			# entropy/timing channel, and replays stay reproducible.
			_rng_state = int((_rng_state * 1103515245 + 12345)
				& 0x7fffffff)
			var unit := float(_rng_state) / 2147483648.0
			if a0 == null:
				return unit
			if a1 == null:
				return 1 + int(unit * float(int(a0)))
			return int(a0) + int(unit * float(int(a1) - int(a0) + 1))
		"string.len":
			return _need_string(a0, name, line).length()
		"string.upper":
			return _need_string(a0, name, line).to_upper()
		"string.lower":
			return _need_string(a0, name, line).to_lower()
		"string.sub":
			var text := _need_string(a0, name, line)
			var from := int(a1) if a1 != null else 1
			var to := int(a2) if a2 != null else -1
			if from < 0:
				from = text.length() + from + 1
			if to < 0:
				to = text.length() + to + 1
			from = clampi(from, 1, text.length() + 1)
			to = clampi(to, 0, text.length())
			if to < from:
				return ""
			return text.substr(from - 1, to - from + 1)
		"string.rep":
			var text := _need_string(a0, name, line)
			var count := clampi(int(a1) if a1 != null else 0, 0, 10000)
			if text.length() * count > MAX_STRING_BYTES:
				_fail("string too large", line)
				return null
			return text.repeat(count)
		"string.format":
			return _string_format(_need_string(a0, name, line),
				args.slice(1), line)
		"table.insert":
			if typeof(a0) != TYPE_DICTIONARY:
				_fail("table.insert needs a table", line)
				return null
			var table: Dictionary = a0
			if a2 == null:
				table[_table_length(table) + 1] = a1
			else:
				var pos := int(a1)
				for i in range(_table_length(table), pos - 1, -1):
					table[i + 1] = table.get(i)
				table[pos] = a2
			return null
		"table.remove":
			if typeof(a0) != TYPE_DICTIONARY:
				_fail("table.remove needs a table", line)
				return null
			var table: Dictionary = a0
			var pos := int(a1) if a1 != null else _table_length(table)
			var removed: Variant = table.get(pos)
			for i in range(pos, _table_length(table)):
				table[i] = table.get(i + 1)
			table.erase(_table_length(table))
			return removed
		"table.concat":
			if typeof(a0) != TYPE_DICTIONARY:
				_fail("table.concat needs a table", line)
				return null
			var table: Dictionary = a0
			var sep := str(a1) if a1 != null else ""
			var parts: Array[String] = []
			for i in range(1, _table_length(table) + 1):
				parts.append(_lua_tostring(table.get(i)))
			return sep.join(parts)
	_fail("unknown builtin '%s'" % name, line)
	return null

func _need_number(value: Variant, name: String, line: int) -> Variant:
	var num: Variant = _to_number(value)
	if num == null:
		_fail("%s needs a number" % name, line)
		return 0
	return num

func _need_string(value: Variant, name: String, line: int) -> String:
	if typeof(value) == TYPE_STRING:
		return value
	if _is_number(value):
		return _lua_tostring(value)
	_fail("%s needs a string" % name, line)
	return ""

func _string_format(fmt: String, args: Array, line: int) -> String:
	## %d %i %f %s %% with optional width/precision (%.2f, %5d).
	var out := ""
	var arg_index := 0
	var i := 0
	while i < fmt.length():
		if fmt.unicode_at(i) != 37: # %
			out += fmt[i]
			i += 1
			continue
		var j := i + 1
		if j < fmt.length() and fmt.unicode_at(j) == 37:
			out += "%"
			i = j + 1
			continue
		var spec := "%"
		while j < fmt.length() and String.chr(fmt.unicode_at(j)) \
				in ["-", "+", " ", "#", "0", ".", "1", "2", "3", "4",
					"5", "6", "7", "8", "9"]:
			spec += fmt[j]
			j += 1
		if j >= fmt.length():
			_fail("bad format string", line)
			return ""
		var conv := fmt[j]
		spec += conv
		var value: Variant = args[arg_index] \
			if arg_index < args.size() else null
		arg_index += 1
		match conv:
			"d", "i":
				out += spec % int(_need_number(value, "format", line))
			"f":
				out += spec % float(_need_number(value, "format", line))
			"s":
				out += _lua_tostring(value)
			_:
				_fail("unsupported format %%%s" % conv, line)
				return ""
		i = j + 1
	return out

# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func selftest() -> Array[String]:
	var failures: Array[String] = []
	# load() not the class_name: self-reference fails before the
	# global class cache knows this script (fresh checkout / CI).
	var script: GDScript = load("res://scripts/lua_mods.gd")
	var check := func(label: String, source: String,
			expected: Variant) -> void:
		var vm: RefCounted = script.new()
		var result: Dictionary = vm.run("return " + source)
		if not result["ok"]:
			failures.append("lua %s errored: %s" % [label, result["error"]])
		elif not _lua_equals(result["value"], expected):
			failures.append("lua %s = %s, want %s"
				% [label, str(result["value"]), str(expected)])
	check.call("precedence", "1 + 2 * 3", 7)
	check.call("parens", "(1 + 2) * 3", 9)
	check.call("float-div", "7 / 2", 3.5)
	check.call("floor-div", "-7 // 2", -4)
	check.call("lua-mod", "-7 % 3", 2)
	check.call("pow-right-assoc", "2 ^ 3 ^ 2", 512.0)
	check.call("concat", "'em' .. 'ber' .. 9", "ember9")
	check.call("concat-right-assoc", "1 .. 2 .. 3", "123")
	check.call("logic-values", "nil or 'fallback'", "fallback")
	check.call("logic-and", "5 and 6", 6)
	check.call("not-nil", "not nil", true)
	check.call("zero-truthy", "0 and 'yes'", "yes")
	check.call("compare", "3 <= 3 and 'a' < 'b'", true)
	check.call("not-equal", "1 ~= 2", true)
	check.call("string-coerce", "'10' + 5", 15)
	check.call("length", "#'ember' + #{10, 20, 30}", 8)
	check.call("math", "math.floor(3.7) + math.max(1, 9, 4)", 12)
	check.call("string-lib", "string.upper('ab') .. string.sub('ember', 2, 4)",
		"ABmbe")
	check.call("format", "string.format('%s=%d', 'hp', 7)", "hp=7")
	check.call("type", "type({}) .. '/' .. type(print)", "table/function")

	var program := func(label: String, source: String,
			expected: Variant) -> void:
		var vm: RefCounted = script.new()
		var result: Dictionary = vm.run(source)
		if not result["ok"]:
			failures.append("lua %s errored: %s" % [label, result["error"]])
		elif not _lua_equals(result["value"], expected):
			failures.append("lua %s = %s, want %s"
				% [label, str(result["value"]), str(expected)])
	program.call("if-elseif", """
		local x = 2
		if x == 1 then return 'one'
		elseif x == 2 then return 'two'
		else return 'many' end
	""", "two")
	program.call("numeric-for", """
		local total = 0
		for i = 10, 1, -3 do total = total + i end
		return total
	""", 22)
	program.call("while-break", """
		local i = 0
		while true do
			i = i + 1
			if i >= 5 then break end
		end
		return i
	""", 5)
	program.call("repeat", """
		local i = 0
		repeat i = i + 1 until i == 3
		return i
	""", 3)
	program.call("closure-counter", """
		local function counter()
			local n = 0
			return function() n = n + 1 return n end
		end
		local c = counter()
		c() c()
		return c()
	""", 3)
	program.call("recursion-fib", """
		local function fib(n)
			if n < 2 then return n end
			return fib(n - 1) + fib(n - 2)
		end
		return fib(15)
	""", 610)
	program.call("tables-pairs", """
		local t = {a = 1, b = 2, [10] = 3}
		local total = 0
		for k, v in pairs(t) do total = total + v end
		return total
	""", 6)
	program.call("ipairs", """
		local t = {'x', 'y', 'z'}
		local out = ''
		for i, v in ipairs(t) do out = out .. i .. v end
		return out
	""", "1x2y3z")
	program.call("table-identity", """
		local t = {1}
		local u = {1}
		return t == t and t ~= u
	""", true)
	program.call("multi-assign", """
		local a, b = 1, 2
		a, b = b, a
		return a * 10 + b
	""", 21)
	program.call("comments", "-- hi\n--[[ block ]]\nreturn 4 -- tail", 4)

	# Sandbox: forbidden globals and quota must fail, not hang.
	for label_source in [["io", "return io.open('x')"],
			["os", "os.execute('x')"],
			["require", "require('x')"],
			["loadstring", "loadstring('return 1')()"],
			["syntax", "local = 3"],
			["div-zero", "return 1 / 0"],
			["call-nil", "nosuchfn()"],
			["index-nil", "local t = nil return t.x"]]:
		var vm: RefCounted = script.new()
		var result: Dictionary = vm.run(str(label_source[1]))
		if result["ok"]:
			failures.append("lua sandbox %s did not fail"
				% str(label_source[0]))
	var quota_vm: RefCounted = script.new()
	var quota_result: Dictionary = quota_vm.run(
		"while true do end", {}, 5000)
	if quota_result["ok"] \
			or not str(quota_result["error"]).contains("quota"):
		failures.append("lua quota did not abort infinite loop: %s"
			% str(quota_result))
	var depth_vm: RefCounted = script.new()
	var depth_result: Dictionary = depth_vm.run(
		"local function f() return f() end return f()")
	if depth_result["ok"]:
		failures.append("lua call depth did not abort recursion")

	# Manifest validation + TOML shape from mods/example-mod.
	if not validate_manifest(EXAMPLE_MANIFEST).is_empty():
		failures.append("lua example manifest invalid")
	var bad := EXAMPLE_MANIFEST.duplicate()
	bad["id"] = "Bad Id!"
	bad["api_version"] = 99
	bad["side"] = "everywhere"
	if validate_manifest(bad).size() < 3:
		failures.append("lua bad manifest not rejected")
	var parsed := parse_manifest_toml(
		"id = \"examplemod\"\nname = \"Example Mod\"\n"
		+ "version = \"0.1.0\"\napi_version = 1\nside = \"both\"\n"
		+ "dependencies = []\n")
	if str(parsed.get("id", "")) != "examplemod" \
			or int(parsed.get("api_version", 0)) != 1 \
			or not validate_manifest(parsed).is_empty():
		failures.append("lua manifest TOML parse wrong: %s" % str(parsed))

	# Example mod end to end: registration + hook + host forwarding.
	var forwarded: Array = []
	var host := {
		"register_block": func(def: Dictionary) -> bool:
			forwarded.append(str(def.get("id", "")))
			return true,
	}
	var mod_vm: RefCounted = script.new()
	var loaded: Dictionary = mod_vm.load_mod(
		EXAMPLE_MANIFEST.duplicate(), EXAMPLE_SOURCE, host)
	if not loaded["ok"]:
		failures.append("lua example mod failed: %s" % str(loaded["errors"]))
	else:
		var reg: Dictionary = loaded["registered"]
		if (reg["blocks"] as Array).size() != 1 \
				or (reg["items"] as Array).size() != 1 \
				or (reg["recipes"] as Array).size() != 1:
			failures.append("lua example registrations wrong: %s" % str(reg))
		elif int(reg["recipes"][0].get("power", 0)) != 14:
			failures.append("lua example recipe power wrong")
		if forwarded != ["emberworks:ember_brick"]:
			failures.append("lua host forwarding wrong: %s" % str(forwarded))
		if not mod_vm.has_hook("block_break"):
			failures.append("lua example hook missing")
		var hook: Dictionary = mod_vm.call_hook("block_break",
			{"block": "emberworks:ember_brick", "x": 1, "y": 2, "z": 3})
		if not hook["ok"] or hook["results"] != [true]:
			failures.append("lua hook call wrong: %s" % str(hook))
	# Namespace enforcement: a mod cannot register into argutus: core.
	var rogue: RefCounted = script.new()
	var rogue_result: Dictionary = rogue.load_mod(
		EXAMPLE_MANIFEST.duplicate(),
		"argutus.register_block({id = 'argutus:stone', name = 'Fake'})")
	if rogue_result["ok"]:
		failures.append("lua namespace escape not rejected")

	# --- Manager: scan / deps / enable persistence / hooks / commands ---
	if compare_versions("1.2.0", "1.10.0") != -1 \
			or compare_versions("2.0", "2.0.0") != 0 \
			or not version_satisfies("1.2.0", "basemod@>=1.0.0") \
			or version_satisfies("1.2.0", "basemod@>1.2.0") \
			or not version_satisfies("1.2.0", "basemod") \
			or not parse_dependency("Bad Id@x").is_empty():
		failures.append("lua version/dependency helpers wrong")
	var fake := func(id: String, deps: Array, conflicts: Array = []) -> Dictionary:
		return {"id": id, "dir": id, "valid": true, "errors": [],
			"manifest": {"id": id, "name": id, "version": "1.0.0",
				"api_version": 1, "side": "both",
				"dependencies": deps, "conflicts": conflicts}}
	var cycle := resolve_load_order(
		[fake.call("cyca", ["cycb"]), fake.call("cycb", ["cyca"]),
			fake.call("solo", [])], {})
	if (cycle["order"] as Array).size() != 1 \
			or (cycle["skipped"] as Array).size() != 2:
		failures.append("lua dependency cycle not isolated: %s" % str(cycle))
	var conflict := resolve_load_order(
		[fake.call("moda", [], ["modb"]), fake.call("modb", [])], {})
	if (conflict["order"] as Array).size() != 1 \
			or (conflict["skipped"] as Array).size() != 1:
		failures.append("lua conflict resolution wrong: %s" % str(conflict))

	var base := "user://lua_lane_a_selftest"
	var write_mod := func(dir_name: String, manifest: String,
			source: String) -> void:
		DirAccess.make_dir_recursive_absolute(base + "/" + dir_name)
		var mf := FileAccess.open(base + "/" + dir_name + "/mod.toml",
			FileAccess.WRITE)
		mf.store_string(manifest)
		mf.close()
		var sf := FileAccess.open(base + "/" + dir_name + "/main.lua",
			FileAccess.WRITE)
		sf.store_string(source)
		sf.close()
	write_mod.call("basemod",
		"id = \"basemod\"\nname = \"Base\"\nversion = \"1.2.0\"\n"
		+ "api_version = 1\nside = \"both\"\ndependencies = []\n",
		"""
		local ticks = 0
		argutus.on_block_break(function(ev) return true end)
		argutus.on("tick", function(ev) ticks = ticks + 1 return ticks end)
		function on_player_join(ev) return "joined:" .. ev.name end
		argutus.register_command({name = "greet",
			description = "Greet", usage = "/greet <who>"},
			function(args, ctx) return "hello " .. args[1] end)
		""")
	write_mod.call("depmod",
		"id = \"depmod\"\nname = \"Dep\"\nversion = \"0.1.0\"\n"
		+ "api_version = 1\nside = \"both\"\n"
		+ "dependencies = [\"basemod@>=1.0.0\"]\n",
		"""
		argutus.on("on_block_break", function(ev)
			if ev.block == 13 then return false end
			return true
		end)
		argutus.on_player_chat(function(ev)
			return ev.text ~= "bad"
		end)
		""")
	write_mod.call("brokenmod",
		"id = \"brokenmod\"\nname = \"Broken\"\nversion = \"0.1.0\"\n"
		+ "api_version = 1\nside = \"both\"\ndependencies = []\n",
		"""
		argutus.on("player_leave", function(ev) nosuchfn() end)
		argutus.on("player_leave", function(ev) return "alive" end)
		""")
	write_mod.call("offmod",
		"id = \"offmod\"\nname = \"Off\"\nversion = \"0.1.0\"\n"
		+ "api_version = 1\nside = \"both\"\ndependencies = []\n",
		"argutus.on_tick(function(ev) return 1 end)")
	write_mod.call("needy",
		"id = \"needy\"\nname = \"Needy\"\nversion = \"0.1.0\"\n"
		+ "api_version = 1\nside = \"both\"\n"
		+ "dependencies = [\"missingmod\"]\n",
		"argutus.log('never')")
	set_mod_enabled("offmod", false, base + "/mods_state.json")

	var manager: RefCounted = script.new()
	var report: Dictionary = manager.load_user_mods({}, {"base_dir": base})
	var loaded_ids: Array = report["loaded"]
	if loaded_ids.find("basemod") < 0 or loaded_ids.find("depmod") < 0 \
			or loaded_ids.find("basemod") > loaded_ids.find("depmod") \
			or loaded_ids.has("offmod") or loaded_ids.has("needy"):
		failures.append("lua manager load order/set wrong: %s" % str(report))
	var skipped_ids: Array = []
	for row in report["skipped"]:
		skipped_ids.append(row["id"])
	if not skipped_ids.has("offmod") or not skipped_ids.has("needy"):
		failures.append("lua manager skipped reasons missing: %s"
			% str(report["skipped"]))
	if manager.fire_hook("block_break", {"x": 0, "y": 1, "z": 0,
			"block": 1, "peer": 2})["cancelled"]:
		failures.append("lua block_break wrongly cancelled")
	if not manager.fire_hook("block_break", {"x": 0, "y": 1, "z": 0,
			"block": 13, "peer": 2})["cancelled"]:
		failures.append("lua block_break cancel (return false) ignored")
	if not manager.fire_hook("player_chat",
			{"peer": 2, "name": "x", "text": "bad"})["cancelled"] \
			or manager.fire_hook("player_chat",
			{"peer": 2, "name": "x", "text": "hi"})["cancelled"]:
		failures.append("lua player_chat cancel wrong")
	var tick_result: Dictionary = manager.fire_tick(100, 0.05)
	if int(tick_result["dispatched"]) != 1 \
			or not (tick_result["results"] as Dictionary).has("basemod"):
		failures.append("lua on_tick dispatch wrong: %s" % str(tick_result))
	var join_result: Dictionary = manager.fire_hook("player_join",
		{"peer": 2, "npub": "npub1x", "name": "Tyler"})
	if str(join_result["results"].get("basemod", [""])[0]) != "joined:Tyler":
		failures.append("lua on_player_join global hook wrong: %s"
			% str(join_result))
	var cmd: Dictionary = manager.run_mod_command("greet", ["world"],
		{"peer": 2})
	if not cmd["handled"] or cmd["result"] != "hello world" \
			or cmd["mod_id"] != "basemod":
		failures.append("lua register_command dispatch wrong: %s" % str(cmd))
	if manager.run_mod_command("nosuchcmd")["handled"]:
		failures.append("lua unknown command claimed handled")
	if (manager.mod_commands() as Array).size() != 1:
		failures.append("lua mod_commands listing wrong")
	# Error isolation: brokenmod's first leave hook faults, second runs.
	var leave: Dictionary = manager.fire_hook("player_leave",
		{"peer": 2, "name": "x"})
	if not (leave["errors"] as Dictionary).has("brokenmod") \
			or str(leave["results"].get("brokenmod", [""])[0]) != "alive":
		failures.append("lua hook error isolation wrong: %s" % str(leave))
	# Quarantine after repeated faults.
	for _i in MAX_CONSECUTIVE_FAULTS:
		manager.fire_hook("player_leave", {"peer": 2, "name": "x"})
	var after: Dictionary = manager.fire_hook("player_leave",
		{"peer": 2, "name": "x"})
	if (after["results"] as Dictionary).has("brokenmod"):
		failures.append("lua quarantined mod still dispatched")
	# Enable/disable persistence round-trip through reload.
	manager.manager_set_enabled("depmod", false)
	var report2: Dictionary = manager.reload_user_mods()
	if (report2["loaded"] as Array).has("depmod"):
		failures.append("lua disabled mod loaded after reload")
	manager.manager_set_enabled("depmod", true)
	var report3: Dictionary = manager.reload_user_mods()
	if not (report3["loaded"] as Array).has("depmod"):
		failures.append("lua re-enabled mod not loaded after reload")
	var rows: Array = manager.list_mods()
	var off_row: Dictionary = {}
	for row in rows:
		if row["id"] == "offmod":
			off_row = row
	if rows.size() != 5 or off_row.get("enabled", true):
		failures.append("lua list_mods wrong: %s" % str(rows))
	manager.unload_all()
	# --- Applied registry: blocks/items/recipes get real game ids ---
	var vanilla := {"stone": 3, "planks": 7, "stick": 100}
	var reg_blocks: Array = []
	for i in 14: # 12 byte slots + 2 placeholders
		reg_blocks.append({"id": "testmod:block_%02d" % i,
			"name": "Block %d" % i, "hardness": 2.0,
			"light_level": 5, "_mod": "testmod"})
	reg_blocks[0]["drops"] = "testmod:shard"
	reg_blocks[1]["texture"] = "ember"
	reg_blocks[1]["color"] = "#ff8000"
	var built: Dictionary = build_registry(reg_blocks,
		[{"id": "testmod:shard", "name": "Shard", "food": 3,
			"_mod": "testmod"}],
		[{"id": "testmod:brick_recipe", "output": "testmod:block_00",
			"output_count": 4,
			"ingredients": {1: "testmod:shard", 2: "testmod:shard"},
			"_mod": "testmod"},
		{"id": "testmod:plank_recipe", "output": "testmod:shard",
			"ingredients": {"argutus:planks": 2, "argutus:stick": 1},
			"bench": true, "_mod": "testmod"},
		{"id": "testmod:bad_recipe", "output": "testmod:shard",
			"ingredients": {1: "testmod:nosuch"}, "_mod": "testmod"}],
		vanilla)
	var built_blocks: Dictionary = built["blocks"]
	if built_blocks.size() != 14 \
			or int(built_blocks["testmod:block_00"]["slot"]) != 38 \
			or not bool(built_blocks["testmod:block_13"]["placeholder"]) \
			or int(built_blocks["testmod:block_13"]["slot"]) != 255:
		failures.append("lua registry slot/placeholder allocation wrong: %s"
			% str(built_blocks.get("testmod:block_13", {})))
	var seen_items: Dictionary = {}
	for nsid in built_blocks.keys():
		seen_items[int(built_blocks[nsid]["item_id"])] = nsid
	if seen_items.size() != 14:
		failures.append("lua registry block item ids not distinct")
	if int(built["items"]["testmod:shard"]["item_id"]) != MOD_ITEM_BASE \
			or int(built_blocks["testmod:block_00"]["drops_item_id"]) \
				!= MOD_ITEM_BASE:
		failures.append("lua registry item/drop resolution wrong")
	if str(built_blocks["testmod:block_01"]["texture"]) != "ember" \
			or absf(float(built_blocks["testmod:block_01"]["tint"][0])
				- 1.0) > 0.01:
		failures.append("lua registry texture/tint def ignored")
	var built_recipes: Array = built["recipes"]
	if built_recipes.size() != 2 \
			or built_recipes[0]["out"] != [MOD_BLOCK_ITEM_BASE, 4] \
			or built_recipes[0]["in"] != [[MOD_ITEM_BASE, 2]] \
			or built_recipes[1]["in"] != [[7, 2], [100, 1]] \
			or not bool(built_recipes[1]["bench"]):
		failures.append("lua registry recipes wrong: %s"
			% str(built_recipes))
	if (built["errors"] as Array).size() != 1:
		failures.append("lua registry unknown ingredient not isolated: %s"
			% str(built["errors"]))
	# Deterministic: same defs, same allocation, any input order.
	var shuffled: Array = reg_blocks.duplicate()
	shuffled.reverse()
	var rebuilt: Dictionary = build_registry(shuffled, [], [], vanilla)
	if allocation_of(rebuilt)["blocks"] != allocation_of(built)["blocks"]:
		failures.append("lua registry allocation not deterministic")
	# Manager lookups + place_info (placeholder writes 255 + nsid).
	var reg_manager: RefCounted = script.new()
	reg_manager.registry = built
	var place: Dictionary = reg_manager.place_info(
		int(built_blocks["testmod:block_13"]["item_id"]))
	if int(place.get("block", -1)) != 255 \
			or str(place.get("nsid", "")) != "testmod:block_13" \
			or reg_manager.block_for_slot(38).get("id", "") \
				!= "testmod:block_00" \
			or not reg_manager.place_info(MOD_ITEM_BASE).is_empty():
		failures.append("lua registry place_info/lookups wrong: %s"
			% str(place))
	# Save reconciliation: renumber, removal -> placeholder, return.
	var saved_alloc := {"blocks": {
			"testmod:block_00": [39, 2001], # renumbered since save
			"gonemod:old_block": [100, 2005], # mod removed
			"testmod:block_13": [255, 2013]}, # was placeholder
		"items": {"testmod:shard": 401, "gonemod:old_item": 402}}
	var reconciled: Dictionary = reconcile_allocations(saved_alloc,
		built,
		{Vector3i(0, 1, 0): 39, Vector3i(1, 1, 0): 100,
			Vector3i(2, 1, 0): 255, Vector3i(3, 1, 0): 3},
		{Vector3i(2, 1, 0): "testmod:block_13"},
		{2001: 2, 401: 3, 402: 1}, [2001, 401, 0])
	if int(reconciled["edits"][Vector3i(0, 1, 0)]) != 38 \
			or int(reconciled["edits"][Vector3i(1, 1, 0)]) != 255 \
			or str(reconciled["unknown"].get(Vector3i(1, 1, 0), "")) \
				!= "gonemod:old_block" \
			or int(reconciled["edits"][Vector3i(3, 1, 0)]) != 3:
		failures.append("lua reconcile edits wrong: %s"
			% str(reconciled["edits"]))
	if int(reconciled["inventory"].get(MOD_BLOCK_ITEM_BASE, 0)) != 2 \
			or int(reconciled["inventory"].get(MOD_ITEM_BASE, 0)) != 3 \
			or int(reconciled["inventory"].get(402, 0)) != 1 \
			or reconciled["hotbar"] != [MOD_BLOCK_ITEM_BASE,
				MOD_ITEM_BASE, 0]:
		failures.append("lua reconcile inventory/hotbar wrong: %s"
			% str(reconciled["inventory"]))
	if not (reconciled["missing_blocks"] as Array).has("gonemod:old_block") \
			or not (reconciled["missing_items"] as Array) \
				.has("gonemod:old_item"):
		failures.append("lua reconcile missing content not reported")
	# Placeholder whose mod returns with a free slot is restored:
	# same save, registry where block_13 now fits in the slots.
	var small: Dictionary = build_registry(
		[{"id": "testmod:block_13", "name": "B13"}], [], [], vanilla)
	var restored: Dictionary = reconcile_allocations(saved_alloc, small,
		{Vector3i(2, 1, 0): 255},
		{Vector3i(2, 1, 0): "testmod:block_13"}, {}, [])
	if int(restored["edits"][Vector3i(2, 1, 0)]) != 38 \
			or restored["unknown"].has(Vector3i(2, 1, 0)):
		failures.append("lua reconcile placeholder restore wrong: %s"
			% str(restored))
	if allocation_lines(built).size() != 15:
		failures.append("lua allocation_lines count wrong")
	# Bad ids / out-of-range fields fail the mod load loudly.
	var bad_id_vm: RefCounted = script.new()
	if bad_id_vm.load_mod(EXAMPLE_MANIFEST.duplicate(),
			"argutus.register_block({id = 'emberworks:has space',"
			+ " name = 'X'})")["ok"]:
		failures.append("lua space in content id not rejected")
	var bad_field_vm: RefCounted = script.new()
	if bad_field_vm.load_mod(EXAMPLE_MANIFEST.duplicate(),
			"argutus.register_block({id = 'emberworks:x', name = 'X',"
			+ " light_level = 99})")["ok"]:
		failures.append("lua out-of-range light_level not rejected")

	# Cleanup temp mods tree.
	for dir_name in ["basemod", "depmod", "brokenmod", "offmod", "needy"]:
		DirAccess.remove_absolute(base + "/" + dir_name + "/main.lua")
		DirAccess.remove_absolute(base + "/" + dir_name + "/mod.toml")
		DirAccess.remove_absolute(base + "/" + dir_name)
	DirAccess.remove_absolute(base + "/mods_state.json")
	DirAccess.remove_absolute(base)
	return failures
