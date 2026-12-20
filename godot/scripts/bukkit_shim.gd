class_name BukkitShim
extends Node

# Bukkit-API-shaped shim -- the porting target for legacy plugins.
#
# HONEST SCOPE, READ FIRST:
# Bukkit/Paper plugins are Java bytecode for a JVM server. They do NOT
# run in Argutara (Godot + Rust), unmodified or otherwise, and this
# file does not change that. What this shim gives a porter is the same
# *shape* of surface a small Bukkit plugin uses -- lifecycle hooks,
# cancellable block/player events, a scheduler, dot-path config, and a
# command registry -- as original GDScript on the Argutus mod API, so
# porting is translation instead of redesign wherever the API allows.
# tools/server_import.py classifies every Bukkit class a jar references
# as supported / partial / unsupported against exactly this surface;
# docs/SERVER_IMPORT.md is the human-readable version. Keep all three
# in sync.
#
# Tyler's own Argutus plugins (factions/governments/tax, companies/NPCs,
# market, races, faith, justice, crown, tournaments, MMO, sorcery) are
# first-party Argutus modules already -- they do not go through this
# shim. This is for third-party legacy plugins a server owner brings
# with them.
#
# WIRING STATUS: this class is standalone. main.gd does not instantiate
# it yet (deliberately -- wiring is its own slice). To wire it, the host
# adds a BukkitShim (or subclass) as a child node, calls emit_* at the
# points where blocks break/place and players join/chat/die, and offers
# unknown /commands to dispatch_command() before answering "unknown".
# Until then, ported plugin logic can be unit-exercised against this
# class directly, but it does not affect the live game.
#
# Player/sender shape (plain Dictionary, no rich Java object):
#   {
#     "id": int,              # Argutus peer id (1 = host/local)
#     "name": String,         # display name
#     "npub": String,         # Nostr identity; "" if unauthenticated
#     "op": bool,
#     "permissions": Array,   # of String, e.g. ["myplugin.admin"]
#     "position": Vector3,
#   }
# Event shape: Dictionary with at least {"cancelled": false, ...};
# handlers set event["cancelled"] = true to veto. GDScript signals do
# not return values, but Dictionaries are shared by reference, so the
# emitter reads the flag back after emit -- the Bukkit Cancellable
# pattern, translated.

# --- Events (Bukkit analogue in the comment) ------------------------------
signal block_break(event: Dictionary)    # BlockBreakEvent
signal block_place(event: Dictionary)    # BlockPlaceEvent
signal player_join(event: Dictionary)    # PlayerJoinEvent
signal player_quit(event: Dictionary)    # PlayerQuitEvent
signal player_chat(event: Dictionary)    # AsyncPlayerChatEvent (host-thread here)
signal player_death(event: Dictionary)   # PlayerDeathEvent
signal player_respawn(event: Dictionary) # PlayerRespawnEvent

# API surface this shim covers, mirroring tools/server_import.py
# API_CLASSIFICATION. "supported" = direct analogue below; "partial" =
# smaller Dictionary-shaped analogue; anything else org/bukkit/**,
# io/papermc/**, CraftBukkit/NMS, packet or proxy APIs = unsupported.
const SUPPORTED_APIS := [
	"org/bukkit/event/block/BlockBreakEvent",
	"org/bukkit/event/block/BlockPlaceEvent",
	"org/bukkit/event/player/PlayerJoinEvent",
	"org/bukkit/event/player/PlayerQuitEvent",
	"org/bukkit/event/player/AsyncPlayerChatEvent",
	"org/bukkit/event/player/PlayerChatEvent",
	"org/bukkit/event/entity/PlayerDeathEvent",
	"org/bukkit/event/player/PlayerRespawnEvent",
	"org/bukkit/command/CommandExecutor",
	"org/bukkit/command/CommandSender",
	"org/bukkit/command/Command",
	"org/bukkit/plugin/java/JavaPlugin (lifecycle shape)",
	"org/bukkit/scheduler/BukkitScheduler",
	"org/bukkit/scheduler/BukkitRunnable",
	"org/bukkit/scheduler/BukkitTask",
	"org/bukkit/configuration/file/FileConfiguration",
	"org/bukkit/configuration/ConfigurationSection",
]
const PARTIAL_APIS := [
	"org/bukkit/event/Listener + EventHandler (signal connect; no priorities)",
	"org/bukkit/entity/Player, Entity (Dictionary shape)",
	"org/bukkit/World, Location, block/Block (name/Vector3/id shape)",
	"org/bukkit/Material, inventory/ItemStack (id mapping needed)",
	"org/bukkit/ChatColor (plain-text chat)",
	"org/bukkit/Bukkit, Server (this instance is the facade)",
	"org/bukkit/permissions/* (strings on the player Dictionary)",
	"org/bukkit/GameMode (survival/creative), Difficulty (none yet)",
	"org/bukkit/OfflinePlayer (npub-keyed; legacy UUIDs carry no authority)",
]

var plugin_name: String = "UnnamedPlugin" # set by subclass / register
var enabled: bool = false

var _config: Dictionary = {}
var _config_path: String = ""
var _commands: Dictionary = {} # name -> {callable, usage, description, permission, stub_of}
var _tasks: Dictionary = {}    # id -> {timer: SceneTreeTimer, repeating: bool, cancelled: bool}
var _next_task_id: int = 1


# --- Lifecycle (JavaPlugin.onEnable/onDisable analogue) -------------------
# Subclass and override on_enable()/on_disable(), or connect logic in
# _ready() and call enable() once the host is up.

func on_enable() -> void:
	pass

func on_disable() -> void:
	pass

func enable() -> void:
	if enabled:
		return
	enabled = true
	on_enable()

func disable() -> void:
	if not enabled:
		return
	enabled = false
	for task_id in _tasks.keys():
		cancel_task(task_id)
	on_disable()


# --- Event emitters (called by the host, listened to by ported code) ------
# Each returns true if the action may proceed, false if a handler
# cancelled it. Event fields beyond "cancelled" are documented per call.

func emit_block_break(player: Dictionary, pos: Vector3i, block_id: int) -> bool:
	var event := {"cancelled": false, "player": player, "pos": pos, "block_id": block_id}
	block_break.emit(event)
	return not bool(event["cancelled"])

func emit_block_place(player: Dictionary, pos: Vector3i, block_id: int) -> bool:
	var event := {"cancelled": false, "player": player, "pos": pos, "block_id": block_id}
	block_place.emit(event)
	return not bool(event["cancelled"])

func emit_player_join(player: Dictionary) -> Dictionary:
	var event := {"cancelled": false, "player": player,
		"join_message": "%s joined" % str(player.get("name", "Player"))}
	player_join.emit(event)
	return event

func emit_player_quit(player: Dictionary) -> Dictionary:
	var event := {"cancelled": false, "player": player,
		"quit_message": "%s left" % str(player.get("name", "Player"))}
	player_quit.emit(event)
	return event

# Returns the (possibly rewritten) message, or "" if cancelled.
func emit_player_chat(player: Dictionary, message: String) -> String:
	var event := {"cancelled": false, "player": player, "message": message}
	player_chat.emit(event)
	if bool(event["cancelled"]):
		return ""
	return str(event["message"])

func emit_player_death(player: Dictionary, cause: String = "") -> Dictionary:
	var event := {"cancelled": false, "player": player, "cause": cause,
		"death_message": "%s died" % str(player.get("name", "Player")),
		"keep_inventory": false}
	player_death.emit(event)
	return event

func emit_player_respawn(player: Dictionary, respawn_pos: Vector3) -> Dictionary:
	var event := {"cancelled": false, "player": player, "respawn_pos": respawn_pos}
	player_respawn.emit(event)
	return event


# --- Scheduler (BukkitScheduler analogue) ---------------------------------
# Bukkit counts in ticks (20/second); Argutus timers are seconds.
# schedule_delayed() keeps the tick-shaped call a porter expects.

func call_later(delay_seconds: float, callable: Callable) -> int:
	var task_id := _next_task_id
	_next_task_id += 1
	_tasks[task_id] = {"repeating": false, "cancelled": false}
	if is_inside_tree():
		var timer := get_tree().create_timer(maxf(delay_seconds, 0.0))
		_tasks[task_id]["timer"] = timer
		timer.timeout.connect(_run_task.bind(task_id, callable, 0.0))
	else:
		# Not in the tree yet: run on the next frame after entering it.
		# Documented fallback, not silent magic -- add the shim as a
		# child node before scheduling if timing matters.
		ready.connect(func() -> void: call_later(delay_seconds, callable), CONNECT_ONE_SHOT)
	return task_id

func schedule_delayed(ticks: int, callable: Callable) -> int:
	return call_later(float(ticks) / 20.0, callable)

func call_repeating(interval_seconds: float, callable: Callable) -> int:
	var task_id := _next_task_id
	_next_task_id += 1
	_tasks[task_id] = {"repeating": true, "cancelled": false}
	_arm_repeating(task_id, maxf(interval_seconds, 0.05), callable)
	return task_id

func schedule_repeating(period_ticks: int, callable: Callable) -> int:
	return call_repeating(float(period_ticks) / 20.0, callable)

func cancel_task(task_id: int) -> void:
	if _tasks.has(task_id):
		_tasks[task_id]["cancelled"] = true
		_tasks.erase(task_id)

func _arm_repeating(task_id: int, interval: float, callable: Callable) -> void:
	if not is_inside_tree():
		ready.connect(func() -> void: _arm_repeating(task_id, interval, callable), CONNECT_ONE_SHOT)
		return
	var timer := get_tree().create_timer(interval)
	if _tasks.has(task_id):
		_tasks[task_id]["timer"] = timer
	timer.timeout.connect(_run_task.bind(task_id, callable, interval))

func _run_task(task_id: int, callable: Callable, repeat_interval: float) -> void:
	if not _tasks.has(task_id) or bool(_tasks[task_id].get("cancelled", false)):
		return
	if callable.is_valid():
		callable.call()
	if repeat_interval > 0.0 and _tasks.has(task_id) \
			and not bool(_tasks[task_id].get("cancelled", false)):
		_arm_repeating(task_id, repeat_interval, callable)
	elif repeat_interval <= 0.0:
		_tasks.erase(task_id)


# --- Config (FileConfiguration analogue) ----------------------------------
# Dot-path get/set over a nested Dictionary, JSON-backed on disk.
# Bukkit YAML configs do not load as-is; a porter translates keys once
# (the importer reports the plugin data folder's presence for this).

func config_load(path: String) -> bool:
	_config_path = path
	if not FileAccess.file_exists(path):
		_config = {}
		return false
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		_config = parsed
		return true
	_config = {}
	return false

func config_save(path: String = "") -> bool:
	var target := path if path != "" else _config_path
	if target == "":
		return false
	var file := FileAccess.open(target, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(_config, "\t"))
	file.close()
	return true

func get_config(path: String, default_value: Variant = null) -> Variant:
	var node: Variant = _config
	for part in path.split("."):
		if node is Dictionary and (node as Dictionary).has(part):
			node = (node as Dictionary)[part]
		else:
			return default_value
	return node

func set_config(path: String, value: Variant) -> void:
	var parts := path.split(".")
	var node: Dictionary = _config
	for i in range(parts.size() - 1):
		if not (node.get(parts[i]) is Dictionary):
			node[parts[i]] = {}
		node = node[parts[i]]
	node[parts[parts.size() - 1]] = value

func has_config(path: String) -> bool:
	return get_config(path, null) != null


# --- Permissions (Permissible analogue, deliberately small) ---------------

static func has_permission(sender: Dictionary, permission: String) -> bool:
	if permission == "":
		return true
	if bool(sender.get("op", false)):
		return true
	var perms: Array = sender.get("permissions", [])
	return perms.has(permission) or perms.has("*")


# --- Command registry (CommandExecutor analogue + honest stubs) -----------
# A ported command registers a Callable(sender: Dictionary,
# args: PackedStringArray) -> String; the returned string is shown to
# the sender ("" = say nothing). A command from an unported legacy
# plugin registers as a STUB: dispatching it answers clearly that it is
# not ported and does nothing. Stubs never fake success, and unknown
# commands stay unknown -- the difference is the point.

func register_command(command_name: String, callable: Callable,
		usage: String = "", description: String = "", permission: String = "") -> void:
	_commands[command_name.to_lower()] = {
		"callable": callable, "usage": usage, "description": description,
		"permission": permission, "stub_of": "",
	}

func register_stub(command_name: String, source_plugin: String) -> void:
	# A real registration always wins over a stub, whenever it arrives.
	if _commands.has(command_name.to_lower()) \
			and str(_commands[command_name.to_lower()].get("stub_of", "")) == "":
		return
	_commands[command_name.to_lower()] = {
		"callable": Callable(), "usage": "", "description": "",
		"permission": "", "stub_of": source_plugin,
	}

func is_stub(command_name: String) -> bool:
	var entry: Dictionary = _commands.get(command_name.to_lower(), {})
	return not entry.is_empty() and str(entry.get("stub_of", "")) != ""

func registered_commands() -> Array:
	return _commands.keys()

# Returns {"handled": bool, "ok": bool, "message": String}.
# handled=false means "not ours" -- the host falls through to its own
# unknown-command answer. Stubs are handled=true, ok=false.
func dispatch_command(sender: Dictionary, text: String) -> Dictionary:
	var trimmed := text.strip_edges().trim_prefix("/")
	if trimmed == "":
		return {"handled": false, "ok": false, "message": ""}
	var parts := trimmed.split(" ", false)
	var command_name := parts[0].to_lower()
	var args := parts.slice(1)
	if not _commands.has(command_name):
		return {"handled": false, "ok": false, "message": ""}
	var entry: Dictionary = _commands[command_name]
	var stub_of := str(entry.get("stub_of", ""))
	if stub_of != "":
		return {"handled": true, "ok": false, "message":
			"/%s is from legacy plugin %s, not ported to Argutus yet -- stub, does nothing."
			% [command_name, stub_of]}
	if not has_permission(sender, str(entry.get("permission", ""))):
		return {"handled": true, "ok": false, "message":
			"You do not have permission to use /%s." % command_name}
	var callable: Callable = entry.get("callable", Callable())
	if not callable.is_valid():
		return {"handled": true, "ok": false, "message":
			"/%s is registered but has no handler -- this is a bug in the port." % command_name}
	var reply: Variant = callable.call(sender, args)
	return {"handled": true, "ok": true, "message": str(reply) if reply != null else ""}
