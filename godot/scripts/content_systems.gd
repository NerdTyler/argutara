extends RefCounted

# Systems/content lane (Tyler rulings 2026-12-18): WorldEdit builder
# tools, logic circuits + rune-circuit parity, rails/minecarts,
# enchanting/anvil + machine bench parity, brewing, beds/spawn/day-skip,
# banners/shields/fireworks, difficulty modes, data packs,
# scoreboards/boss bars, biome ambience/weather/moon phases.
# Pure logic + state here; main.gd hooks commands/selftest only.
# Original names/mechanics; genre-standard behavior references only.

# ---------------------------------------------------------------------------
# 1. WorldEdit builder tools: selection wand, fill/hollow/walls,
#    copy/paste/rotate clipboard, undo/redo history.
#    World access via Callables: get_fn(x,y,z)->int, set_fn(x,y,z,block).
# ---------------------------------------------------------------------------
var we_pos1 := Vector3i.ZERO
var we_pos2 := Vector3i.ZERO
var we_has_pos1 := false
var we_has_pos2 := false
var we_clipboard: Dictionary = {} # Vector3i offset -> block
var we_clip_origin := Vector3i.ZERO
var we_undo: Array = [] # each: Array of [Vector3i, old_block, new_block]
var we_redo: Array = []
const WE_MAX_VOLUME := 262144 # 64^3 safety cap per operation
const WE_HISTORY_CAP := 32

func we_set_pos1(p: Vector3i) -> String:
	we_pos1 = p
	we_has_pos1 = true
	return "Pos1 set to %s" % str(p)

func we_set_pos2(p: Vector3i) -> String:
	we_pos2 = p
	we_has_pos2 = true
	return "Pos2 set to %s (%d blocks)" % [str(p), we_volume()]

func we_bounds() -> Array:
	var lo := Vector3i(mini(we_pos1.x, we_pos2.x), mini(we_pos1.y, we_pos2.y),
		mini(we_pos1.z, we_pos2.z))
	var hi := Vector3i(maxi(we_pos1.x, we_pos2.x), maxi(we_pos1.y, we_pos2.y),
		maxi(we_pos1.z, we_pos2.z))
	return [lo, hi]

func we_volume() -> int:
	if not (we_has_pos1 and we_has_pos2):
		return 0
	var b := we_bounds()
	var s: Vector3i = b[1] - b[0] + Vector3i.ONE
	return s.x * s.y * s.z

func _we_apply(changes: Array, set_fn: Callable) -> int:
	# changes: Array of [Vector3i, new_block]; records undo, clears redo.
	var record: Array = []
	for change in changes:
		var p: Vector3i = change[0]
		record.append([p, int(change[2]), int(change[1])])
		set_fn.call(p.x, p.y, p.z, int(change[1]))
	we_undo.append(record)
	if we_undo.size() > WE_HISTORY_CAP:
		we_undo.pop_front()
	we_redo.clear()
	return changes.size()

func we_fill(block: int, mode: String, get_fn: Callable, set_fn: Callable) -> String:
	# mode: fill | hollow | walls | outline
	if we_volume() == 0:
		return "Set pos1 and pos2 first"
	if we_volume() > WE_MAX_VOLUME:
		return "Selection too large (%d > %d)" % [we_volume(), WE_MAX_VOLUME]
	var b := we_bounds()
	var lo: Vector3i = b[0]
	var hi: Vector3i = b[1]
	var changes: Array = []
	for y in range(lo.y, hi.y + 1):
		for z in range(lo.z, hi.z + 1):
			for x in range(lo.x, hi.x + 1):
				var edge_x := x == lo.x or x == hi.x
				var edge_y := y == lo.y or y == hi.y
				var edge_z := z == lo.z or z == hi.z
				var shell := edge_x or edge_y or edge_z
				var target := block
				match mode:
					"hollow":
						if not shell:
							target = 0
					"walls":
						if not (edge_x or edge_z):
							continue
					"outline":
						if not shell:
							continue
				var old := int(get_fn.call(x, y, z))
				if old != target:
					changes.append([Vector3i(x, y, z), target, old])
	var n := _we_apply(changes, set_fn)
	return "%s: %d blocks changed (undo with /we undo)" % [mode, n]

func we_copy(get_fn: Callable) -> String:
	if we_volume() == 0:
		return "Set pos1 and pos2 first"
	if we_volume() > WE_MAX_VOLUME:
		return "Selection too large"
	var b := we_bounds()
	var lo: Vector3i = b[0]
	var hi: Vector3i = b[1]
	we_clipboard.clear()
	we_clip_origin = lo
	for y in range(lo.y, hi.y + 1):
		for z in range(lo.z, hi.z + 1):
			for x in range(lo.x, hi.x + 1):
				var block := int(get_fn.call(x, y, z))
				if block != 0:
					we_clipboard[Vector3i(x, y, z) - lo] = block
	return "Copied %d blocks" % we_clipboard.size()

func we_rotate_clipboard(turns: int) -> String:
	# Rotate clipboard around Y in 90-degree steps.
	for t in range(((turns % 4) + 4) % 4):
		var rotated: Dictionary = {}
		for offset in we_clipboard:
			var o: Vector3i = offset
			rotated[Vector3i(-o.z, o.y, o.x)] = we_clipboard[offset]
		we_clipboard = rotated
	return "Clipboard rotated (%d blocks)" % we_clipboard.size()

func we_paste(at: Vector3i, get_fn: Callable, set_fn: Callable,
		skip_air: bool = true) -> String:
	if we_clipboard.is_empty():
		return "Clipboard empty — /we copy first"
	var changes: Array = []
	for offset in we_clipboard:
		var p: Vector3i = at + offset
		var block := int(we_clipboard[offset])
		if skip_air and block == 0:
			continue
		var old := int(get_fn.call(p.x, p.y, p.z))
		if old != block:
			changes.append([p, block, old])
	var n := _we_apply(changes, set_fn)
	return "Pasted %d blocks" % n

func we_undo_op(set_fn: Callable) -> String:
	if we_undo.is_empty():
		return "Nothing to undo"
	var record: Array = we_undo.pop_back()
	for entry in record:
		var p: Vector3i = entry[0]
		set_fn.call(p.x, p.y, p.z, int(entry[1]))
	we_redo.append(record)
	return "Undid %d blocks" % record.size()

func we_redo_op(set_fn: Callable) -> String:
	if we_redo.is_empty():
		return "Nothing to redo"
	var record: Array = we_redo.pop_back()
	for entry in record:
		var p: Vector3i = entry[0]
		set_fn.call(p.x, p.y, p.z, int(entry[2]))
	we_undo.append(record)
	return "Redid %d blocks" % record.size()

# ---------------------------------------------------------------------------
# 2. Logic circuits (machine) + rune circuits (sorcery) at parity:
#    same simulation, different names/skins. Signal strength 0-15,
#    wire decay, repeater delay+refresh, NOT/AND/OR gates, lever/button/
#    pressure inputs, lamp/piston/door outputs.
# ---------------------------------------------------------------------------
const LOGIC_NAMES := {
	"machine": {"wire": "Signal Wire", "repeater": "Repeater",
		"not": "Inverter", "and": "AND Gate", "or": "OR Gate",
		"lever": "Lever", "lamp": "Signal Lamp", "piston": "Piston"},
	"rune": {"wire": "Rune Trace", "repeater": "Echo Rune",
		"not": "Negation Rune", "and": "Conjunction Rune",
		"or": "Disjunction Rune", "lever": "Rune Switch",
		"lamp": "Glow Rune", "piston": "Stone Hand"},
}
var logic_nodes: Dictionary = {} # Vector3i -> {kind, power, delay, state}
var logic_pending: Array = [] # [ticks_left, Vector3i, power]

func logic_place(p: Vector3i, kind: String, delay: int = 1) -> void:
	logic_nodes[p] = {"kind": kind, "power": 0, "delay": maxi(delay, 1),
		"state": false}

func logic_set_input(p: Vector3i, on: bool) -> void:
	if logic_nodes.has(p):
		logic_nodes[p]["state"] = on
		logic_nodes[p]["power"] = 15 if on else 0

func logic_power_at(p: Vector3i) -> int:
	return int(logic_nodes.get(p, {}).get("power", 0))

func _logic_neighbors(p: Vector3i) -> Array:
	return [p + Vector3i(1, 0, 0), p + Vector3i(-1, 0, 0),
		p + Vector3i(0, 0, 1), p + Vector3i(0, 0, -1),
		p + Vector3i(0, 1, 0), p + Vector3i(0, -1, 0)]

func logic_tick() -> void:
	# Delayed repeater outputs land first.
	var still_pending: Array = []
	for entry in logic_pending:
		entry[0] = int(entry[0]) - 1
		if int(entry[0]) <= 0:
			var p: Vector3i = entry[1]
			if logic_nodes.has(p):
				logic_nodes[p]["power"] = int(entry[2])
		else:
			still_pending.append(entry)
	logic_pending = still_pending
	# Relaxation passes: wire takes max neighbor - 1; gates compute;
	# repeaters schedule refreshed output after their delay.
	for pass_i in range(16):
		var changed := false
		for p in logic_nodes:
			var node: Dictionary = logic_nodes[p]
			var kind := str(node["kind"])
			var best := 0
			var powered_neighbors := 0
			for n in _logic_neighbors(p):
				# Outputs never drive the circuit (no feedback oscillation).
				if str(logic_nodes.get(n, {}).get("kind", "")) in ["lamp", "piston", "door"]:
					continue
				var np := logic_power_at(n)
				best = maxi(best, np)
				if np > 0:
					powered_neighbors += 1
			var want := int(node["power"])
			match kind:
				"wire":
					want = maxi(best - 1, 0)
				"lamp", "piston", "door":
					want = 15 if best > 0 else 0
				"not":
					want = 0 if best > 0 else 15
				"and":
					want = 15 if powered_neighbors >= 2 else 0
				"or":
					want = 15 if powered_neighbors >= 1 else 0
				"lever", "button", "pressure":
					want = 15 if bool(node["state"]) else 0
				"repeater":
					var scheduled := 15 if best > 0 else 0
					if scheduled != int(node["power"]):
						var exists := false
						for entry in logic_pending:
							if entry[1] == p:
								exists = true
						if not exists:
							logic_pending.append(
								[int(node["delay"]), p, scheduled])
					continue
			if want != int(node["power"]):
				node["power"] = want
				changed = true
		if not changed:
			break

func logic_output_on(p: Vector3i) -> bool:
	return logic_power_at(p) > 0

# ---------------------------------------------------------------------------
# 3. Rails + minecarts. Rail kinds: straight, curve, slope, powered,
#    detector, activator. Cart follows rail graph, powered rails boost,
#    unpowered powered-rails brake, slopes trade speed for height,
#    friction decays, leaving rails derails (cart stops, salvageable).
# ---------------------------------------------------------------------------
var rails: Dictionary = {} # Vector3i -> {kind, dir:Vector3i, powered:bool}
var carts: Array = [] # {pos:Vector3, vel:Vector3, rider:String, cargo:Dictionary, derailed:bool}

func rail_place(p: Vector3i, kind: String, dir: Vector3i,
		powered: bool = true) -> void:
	rails[p] = {"kind": kind, "dir": dir, "powered": powered}

func cart_spawn(p: Vector3) -> int:
	carts.append({"pos": p, "vel": Vector3.ZERO, "rider": "",
		"cargo": {}, "derailed": false})
	return carts.size() - 1

func cart_push(idx: int, impulse: Vector3) -> void:
	if idx >= 0 and idx < carts.size():
		carts[idx]["vel"] = carts[idx]["vel"] + impulse
		carts[idx]["derailed"] = false

func cart_step(idx: int, delta: float) -> Dictionary:
	if idx < 0 or idx >= carts.size():
		return {}
	var cart: Dictionary = carts[idx]
	var pos: Vector3 = cart["pos"]
	var vel: Vector3 = cart["vel"]
	var cell := Vector3i(floori(pos.x), floori(pos.y), floori(pos.z))
	if not rails.has(cell):
		# Try cell below (cart rides on top of rail block).
		cell = cell + Vector3i(0, -1, 0)
	if not rails.has(cell):
		cart["derailed"] = true
		vel = vel.move_toward(Vector3.ZERO, delta * 6.0)
		pos += vel * delta
		cart["pos"] = pos
		cart["vel"] = vel
		return cart
	cart["derailed"] = false
	var rail: Dictionary = rails[cell]
	var dir := Vector3(rail["dir"])
	# Project velocity onto rail direction (curves turn the cart).
	var along := vel.dot(dir)
	match str(rail["kind"]):
		"powered":
			if bool(rail["powered"]):
				along += delta * 8.0 * (1.0 if along >= 0.0 else -1.0)
				if absf(along) < 2.0:
					along = 2.0 * (1.0 if along >= 0.0 else -1.0)
			else:
				along = move_toward(along, 0.0, delta * 10.0) # brake
		"slope":
			along -= delta * 5.0 * float(rail["dir"].y if rail["dir"].y != 0 else 1)
		"detector":
			rail["powered"] = true # cart presence signals logic layer
	along = move_toward(along, 0.0, delta * 0.4) # rolling friction
	along = clampf(along, -12.0, 12.0)
	vel = dir * along
	pos += vel * delta
	pos.y = float(cell.y) + 1.0 # ride height
	cart["pos"] = pos
	cart["vel"] = vel
	return cart

func cart_speed(idx: int) -> float:
	if idx < 0 or idx >= carts.size():
		return 0.0
	return (carts[idx]["vel"] as Vector3).length()

# ---------------------------------------------------------------------------
# 4. Enchanting + anvil (sorcery) / upgrade bench (machines) at parity.
#    Original enchantment names. XP-level + starglass cost, bookshelf
#    power tiers, anvil repair/combine/rename, bench modules.
# ---------------------------------------------------------------------------
const ENCHANTMENTS := {
	"keen": {"name": "Keen", "max": 5, "applies": ["sword", "axe"]},
	"warding": {"name": "Warding", "max": 4, "applies": ["armor"]},
	"swift_pick": {"name": "Swift Pick", "max": 5, "applies": ["pickaxe"]},
	"fortune": {"name": "Fortune", "max": 3, "applies": ["pickaxe", "shovel"]},
	"silk_hands": {"name": "Silk Hands", "max": 1, "applies": ["pickaxe", "axe", "shovel"]},
	"unbreaking": {"name": "Unbreaking", "max": 3, "applies": ["tool", "armor", "weapon"]},
	"emberbrand": {"name": "Emberbrand", "max": 2, "applies": ["sword"]},
	"veilward": {"name": "Veilward", "max": 3, "applies": ["armor"]},
	"deep_breath": {"name": "Deep Breath", "max": 3, "applies": ["helmet"]},
	"featherfall": {"name": "Featherfall", "max": 4, "applies": ["boots"]},
}
const BENCH_MODULES := {
	"overclock": "Overclock Servo", "plating": "Riveted Plating",
	"servo_grip": "Servo Grip", "ore_scanner": "Ore Scanner",
	"coolant": "Coolant Loop", "gyroscope": "Gyroscope",
}

func enchant_options(item_kind: String, xp_levels: int,
		bookshelf_power: int, seed_value: int) -> Array:
	# Three tiered options like the genre standard; deterministic by seed.
	var options: Array = []
	var pool: Array = []
	for id in ENCHANTMENTS:
		var applies: Array = ENCHANTMENTS[id]["applies"]
		if item_kind in applies or "tool" in applies and item_kind in ["pickaxe", "axe", "shovel"]:
			pool.append(id)
	if pool.is_empty():
		return options
	for tier in range(3):
		var roll := absi(seed_value * 31 + tier * 2654435761) % pool.size()
		var id: String = pool[roll]
		var max_level := int(ENCHANTMENTS[id]["max"])
		var level := clampi(1 + tier + bookshelf_power / 8, 1, max_level)
		var cost: int = [1, 2, 3][tier] # starglass
		var xp_cost: int = [5, 15, 30][tier]
		options.append({"id": id, "name": ENCHANTMENTS[id]["name"],
			"level": level, "starglass": cost, "xp_levels": xp_cost,
			"affordable": xp_levels >= xp_cost})
	return options

func enchant_apply(item: Dictionary, option: Dictionary) -> Dictionary:
	var ench: Dictionary = item.get("enchantments", {})
	ench[str(option["id"])] = int(option["level"])
	item["enchantments"] = ench
	return item

func anvil_combine(a: Dictionary, b: Dictionary) -> Dictionary:
	# Combine two same-kind items: durability adds (+12% bonus), equal
	# enchantment levels merge up, higher wins. Returns {item, xp_cost}.
	var item := a.duplicate(true)
	var max_dur := int(item.get("max_durability", 100))
	var dur := int(a.get("durability", max_dur)) + int(b.get("durability", 0))
	dur += int(max_dur * 0.12)
	item["durability"] = mini(dur, max_dur)
	var ench: Dictionary = item.get("enchantments", {})
	var cost := 2
	for id in b.get("enchantments", {}):
		var bl := int(b["enchantments"][id])
		var al := int(ench.get(id, 0))
		var merged := al
		if bl > al:
			merged = bl
		elif bl == al and ENCHANTMENTS.has(id):
			merged = mini(al + 1, int(ENCHANTMENTS[id]["max"]))
		ench[id] = merged
		cost += merged
	item["enchantments"] = ench
	item["prior_work"] = int(a.get("prior_work", 0)) + 1
	cost += int(pow(2.0, float(item["prior_work"])) - 1.0)
	return {"item": item, "xp_cost": cost}

func anvil_rename(item: Dictionary, new_name: String) -> Dictionary:
	item["custom_name"] = new_name
	return {"item": item, "xp_cost": 1}

func bench_install(item: Dictionary, module_id: String) -> Dictionary:
	# Machine parity: modules instead of enchantments, same slot economy.
	if not BENCH_MODULES.has(module_id):
		return {"error": "unknown module"}
	var modules: Array = item.get("modules", [])
	if module_id in modules:
		return {"error": "already installed"}
	if modules.size() >= 3:
		return {"error": "module slots full (3)"}
	modules.append(module_id)
	item["modules"] = modules
	return {"item": item, "gear_cost": 2 + modules.size()}

# ---------------------------------------------------------------------------
# 5. Brewing: elixir stand (sorcery) / chem rig (machines) at parity.
#    Base -> awkward -> effect chain, modifiers (extend/amplify/splash/
#    lingering), brew time + fuel, effect application table.
# ---------------------------------------------------------------------------
const BREW_RECIPES := {
	# ingredient -> [from, to]
	"ember_wart": ["water", "awkward"],
	"glimmer_dust": ["awkward", "swiftness"],
	"grave_sugar": ["awkward", "swiftness"],
	"iron_shaving": ["awkward", "strength"],
	"pale_mushroom": ["awkward", "regeneration"],
	"night_petal": ["awkward", "night_vision"],
	"frost_salt": ["awkward", "fire_resistance"],
	"hollow_eye": ["awkward", "weakness"],
	"veil_pearl": ["awkward", "veil_sight"],
	"sunblood_drop": ["awkward", "healing"],
}
const BREW_MODIFIERS := {
	"redstone_dust": "extended", "glowstone_dust": "amplified",
	"ember_powder": "splash", "dragon_breath": "lingering",
}
const POTION_EFFECTS := {
	"swiftness": {"stat": "speed", "amount": 0.2, "seconds": 180},
	"strength": {"stat": "damage", "amount": 3.0, "seconds": 180},
	"regeneration": {"stat": "regen", "amount": 0.5, "seconds": 45},
	"night_vision": {"stat": "night_vision", "amount": 1.0, "seconds": 180},
	"fire_resistance": {"stat": "fire_resistance", "amount": 1.0, "seconds": 180},
	"weakness": {"stat": "damage", "amount": -4.0, "seconds": 90},
	"veil_sight": {"stat": "veil_stability_rate", "amount": 0.5, "seconds": 240},
	"healing": {"stat": "health", "amount": 4.0, "seconds": 0},
}
const BREW_SECONDS := 20.0

func brew_step(current: String, ingredient: String) -> Dictionary:
	if BREW_RECIPES.has(ingredient):
		var recipe: Array = BREW_RECIPES[ingredient]
		if str(recipe[0]) == current:
			return {"result": str(recipe[1]), "seconds": BREW_SECONDS}
		return {"error": "%s needs %s base, not %s" % [ingredient, recipe[0], current]}
	if BREW_MODIFIERS.has(ingredient):
		if current in ["water", "awkward"]:
			return {"error": "modifier needs a finished elixir"}
		return {"result": current + ":" + str(BREW_MODIFIERS[ingredient]),
			"seconds": BREW_SECONDS}
	return {"error": "unknown ingredient: " + ingredient}

func potion_effect(potion: String) -> Dictionary:
	var parts := potion.split(":")
	var base := parts[0]
	if not POTION_EFFECTS.has(base):
		return {}
	var effect: Dictionary = (POTION_EFFECTS[base] as Dictionary).duplicate()
	effect["delivery"] = "drink"
	if parts.size() >= 2:
		match parts[1]:
			"extended":
				effect["seconds"] = int(effect["seconds"]) * 2
			"amplified":
				effect["amount"] = float(effect["amount"]) * 2.0
				effect["seconds"] = int(effect["seconds"]) / 2
			"splash":
				effect["delivery"] = "splash"
			"lingering":
				effect["delivery"] = "lingering_cloud"
	return effect

# ---------------------------------------------------------------------------
# 6. Beds / spawn setting / day-skip voting.
# ---------------------------------------------------------------------------
var spawn_point := Vector3(8.5, 44.0, 8.5)
var sleep_votes: Dictionary = {} # player_id -> bool
var sleep_vote_fraction := 0.5

func bed_use(player_id: String, bed_pos: Vector3, time_of_day: float,
		hostiles_nearby: bool) -> Dictionary:
	# time_of_day: 0=midnight 0.25=sunrise 0.5=noon 0.75=sunset.
	spawn_point = bed_pos + Vector3(0.5, 1.0, 0.5)
	var is_night := time_of_day > 0.78 or time_of_day < 0.22
	if not is_night:
		return {"spawn_set": true, "slept": false,
			"message": "Spawn point set. You can only sleep at night."}
	if hostiles_nearby:
		return {"spawn_set": true, "slept": false,
			"message": "Spawn point set. Hostiles nearby — cannot sleep."}
	sleep_votes[player_id] = true
	return {"spawn_set": true, "slept": true,
		"message": "Sleeping… (%d vote(s))" % sleep_votes.size()}

func sleep_should_skip(online_players: int) -> bool:
	if online_players <= 0:
		return false
	var needed := maxi(1, int(ceil(online_players * sleep_vote_fraction)))
	return sleep_votes.size() >= needed

func sleep_skip() -> Dictionary:
	sleep_votes.clear()
	return {"time_of_day": 0.27, "advance_day": true,
		"message": "Dawn breaks. The night is skipped."}

func respawn_point(bed_intact: bool) -> Vector3:
	return spawn_point if bed_intact else Vector3(8.5, 44.0, 8.5)

# ---------------------------------------------------------------------------
# 7. Banners / shields / fireworks.
# ---------------------------------------------------------------------------
const BANNER_COLORS := ["white", "orange", "magenta", "light_blue",
	"yellow", "lime", "pink", "gray", "light_gray", "cyan", "purple",
	"blue", "brown", "green", "red", "black"]
const BANNER_PATTERNS := ["base", "stripe_top", "stripe_bottom",
	"stripe_left", "stripe_right", "cross", "diagonal", "border",
	"circle", "pine", "crown", "skull", "creeper_face", "flower",
	"bricks", "gradient"]
const BANNER_MAX_LAYERS := 6

func banner_make(base_color: String) -> Dictionary:
	return {"base": base_color if base_color in BANNER_COLORS else "white",
		"layers": []}

func banner_add_layer(banner: Dictionary, pattern: String,
		color: String) -> Dictionary:
	if pattern not in BANNER_PATTERNS:
		return {"error": "unknown pattern: " + pattern}
	if color not in BANNER_COLORS:
		return {"error": "unknown color: " + color}
	var layers: Array = banner["layers"]
	if layers.size() >= BANNER_MAX_LAYERS:
		return {"error": "banner full (%d layers)" % BANNER_MAX_LAYERS}
	layers.append({"pattern": pattern, "color": color})
	banner["layers"] = layers
	return {"banner": banner}

func banner_describe(banner: Dictionary) -> String:
	var parts: Array = [str(banner["base"]) + " banner"]
	for layer in banner["layers"]:
		parts.append("%s %s" % [layer["color"], layer["pattern"]])
	return ", ".join(parts)

func shield_apply_banner(shield: Dictionary, banner: Dictionary) -> Dictionary:
	shield["banner"] = banner.duplicate(true)
	return shield

func firework_make(stars: Array, flight_duration: int) -> Dictionary:
	# stars: [{color, shape, trail, twinkle}]; duration 1-3 gunpowder.
	var duration := clampi(flight_duration, 1, 3)
	return {"stars": stars, "flight_duration": duration,
		"fuse_seconds": 0.5 + duration * 0.5,
		"apex_height": 12.0 + duration * 10.0,
		"particle_count": 40 * maxi(stars.size(), 1)}

func firework_explode(firework: Dictionary, at: Vector3) -> Dictionary:
	# Deterministic particle spec; renderer spawns actual particles.
	var bursts: Array = []
	for star in firework["stars"]:
		bursts.append({"pos": at, "color": str(star.get("color", "white")),
			"shape": str(star.get("shape", "ball")),
			"trail": bool(star.get("trail", false)),
			"twinkle": bool(star.get("twinkle", false)),
			"particles": 40})
	return {"bursts": bursts, "damage_radius": 0.0} # celebratory, harmless

# ---------------------------------------------------------------------------
# 8. Difficulty modes: peaceful / easy / normal / hard / hardcore / UHC.
# ---------------------------------------------------------------------------
const DIFFICULTIES := {
	"peaceful": {"mob_damage": 0.0, "hunger": false, "regen": true,
		"hostiles_spawn": false, "hardcore": false, "uhc": false},
	"easy": {"mob_damage": 0.5, "hunger": true, "regen": true,
		"hostiles_spawn": true, "hardcore": false, "uhc": false},
	"normal": {"mob_damage": 1.0, "hunger": true, "regen": true,
		"hostiles_spawn": true, "hardcore": false, "uhc": false},
	"hard": {"mob_damage": 1.5, "hunger": true, "regen": true,
		"hostiles_spawn": true, "hardcore": false, "uhc": false},
	"hardcore": {"mob_damage": 1.5, "hunger": true, "regen": true,
		"hostiles_spawn": true, "hardcore": true, "uhc": false},
	"uhc": {"mob_damage": 1.0, "hunger": true, "regen": false,
		"hostiles_spawn": true, "hardcore": false, "uhc": true},
}
var difficulty := "normal"

func difficulty_set(name: String) -> Dictionary:
	if not DIFFICULTIES.has(name):
		return {"error": "unknown difficulty: " + name}
	difficulty = name
	return {"difficulty": name, "rules": DIFFICULTIES[name]}

func difficulty_rules() -> Dictionary:
	return DIFFICULTIES[difficulty]

func mob_damage_scaled(base_damage: float) -> float:
	return base_damage * float(difficulty_rules()["mob_damage"])

func on_player_death() -> Dictionary:
	var rules := difficulty_rules()
	if bool(rules["hardcore"]):
		return {"respawn": false, "spectate_only": true,
			"message": "Hardcore: this world is now spectate-only."}
	return {"respawn": true, "spectate_only": false,
		"message": "You died. Respawn at your bed."}

# ---------------------------------------------------------------------------
# 9. Data packs: JSON tweaks — loot tables, recipes, advancements.
#    Packs merge over defaults in load order; invalid packs rejected
#    with a report, never partially applied.
# ---------------------------------------------------------------------------
var datapack_loot: Dictionary = {}
var datapack_recipes: Dictionary = {}
var datapack_advancements: Dictionary = {}
var datapack_loaded: Array = []

func datapack_load(json_text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(json_text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"error": "pack is not a JSON object"}
	var pack: Dictionary = parsed
	var meta: Dictionary = pack.get("pack", {})
	if str(meta.get("name", "")) == "":
		return {"error": "pack.name missing"}
	for section in ["loot", "recipes", "advancements"]:
		if pack.has(section) and typeof(pack[section]) != TYPE_DICTIONARY:
			return {"error": "section %s must be an object" % section}
	# Validate fully before applying anything.
	for table_id in pack.get("loot", {}):
		var entries: Variant = pack["loot"][table_id]
		if typeof(entries) != TYPE_ARRAY:
			return {"error": "loot %s must be an array" % table_id}
		for entry in entries:
			if typeof(entry) != TYPE_DICTIONARY or not entry.has("item"):
				return {"error": "loot %s entry missing item" % table_id}
	for recipe_id in pack.get("recipes", {}):
		var recipe: Variant = pack["recipes"][recipe_id]
		if typeof(recipe) != TYPE_DICTIONARY or not recipe.has("result"):
			return {"error": "recipe %s missing result" % recipe_id}
	for table_id in pack.get("loot", {}):
		datapack_loot[table_id] = pack["loot"][table_id]
	for recipe_id in pack.get("recipes", {}):
		datapack_recipes[recipe_id] = pack["recipes"][recipe_id]
	for adv_id in pack.get("advancements", {}):
		datapack_advancements[adv_id] = pack["advancements"][adv_id]
	datapack_loaded.append(str(meta["name"]))
	return {"loaded": str(meta["name"]),
		"loot": datapack_loot.size(), "recipes": datapack_recipes.size(),
		"advancements": datapack_advancements.size()}

func loot_roll(table_id: String, seed_value: int) -> Array:
	var entries: Array = datapack_loot.get(table_id, [])
	var drops: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for entry in entries:
		var chance := float(entry.get("chance", 1.0))
		if rng.randf() <= chance:
			var lo := int(entry.get("min", 1))
			var hi := int(entry.get("max", lo))
			drops.append({"item": str(entry["item"]),
				"count": rng.randi_range(lo, maxi(hi, lo))})
	return drops

# ---------------------------------------------------------------------------
# 10. Scoreboards + boss bars (server/minigame UI primitives).
# ---------------------------------------------------------------------------
var score_objectives: Dictionary = {} # name -> {display, scores:{player:int}}
var score_display_slot := "" # objective shown in sidebar
var boss_bars: Dictionary = {} # id -> {title, progress, color, segments, players:[]}
const BOSS_BAR_COLORS := ["pink", "blue", "red", "green", "yellow",
	"purple", "white"]

func scoreboard_add_objective(name: String, display: String = "") -> Dictionary:
	if score_objectives.has(name):
		return {"error": "objective exists: " + name}
	score_objectives[name] = {"display": display if display != "" else name,
		"scores": {}}
	return {"objective": name}

func scoreboard_set(objective: String, player: String, value: int) -> Dictionary:
	if not score_objectives.has(objective):
		return {"error": "no objective: " + objective}
	score_objectives[objective]["scores"][player] = value
	return {"objective": objective, "player": player, "value": value}

func scoreboard_add(objective: String, player: String, delta: int) -> Dictionary:
	var current := scoreboard_get(objective, player)
	return scoreboard_set(objective, player, current + delta)

func scoreboard_get(objective: String, player: String) -> int:
	if not score_objectives.has(objective):
		return 0
	return int(score_objectives[objective]["scores"].get(player, 0))

func scoreboard_sidebar(objective: String) -> Array:
	# Sorted descending, top 15 — sidebar render data.
	if not score_objectives.has(objective):
		return []
	var rows: Array = []
	for player in score_objectives[objective]["scores"]:
		rows.append([player, int(score_objectives[objective]["scores"][player])])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return a[1] > b[1])
	return rows.slice(0, 15)

func bossbar_create(id: String, title: String, color: String = "purple",
		segments: int = 0) -> Dictionary:
	boss_bars[id] = {"title": title, "progress": 1.0,
		"color": color if color in BOSS_BAR_COLORS else "purple",
		"segments": segments, "players": []}
	return boss_bars[id]

func bossbar_set(id: String, progress: float) -> Dictionary:
	if not boss_bars.has(id):
		return {"error": "no boss bar: " + id}
	boss_bars[id]["progress"] = clampf(progress, 0.0, 1.0)
	return boss_bars[id]

func bossbar_from_health(id: String, health: float, max_health: float) -> Dictionary:
	return bossbar_set(id, health / maxf(max_health, 1.0))

# ---------------------------------------------------------------------------
# 11. Biome ambience / weather depth / moon phases / tides.
# ---------------------------------------------------------------------------
const BIOME_AMBIENCE := {
	"pine_forest": {"fog": Color(0.16, 0.22, 0.20), "particles": "pollen",
		"sound": "wind_pines", "temp": 0.4},
	"plains": {"fog": Color(0.55, 0.65, 0.75), "particles": "none",
		"sound": "birds", "temp": 0.8},
	"desert": {"fog": Color(0.85, 0.75, 0.55), "particles": "dust",
		"sound": "dry_wind", "temp": 1.6},
	"snow": {"fog": Color(0.80, 0.85, 0.92), "particles": "snow_motes",
		"sound": "hush", "temp": -0.4},
	"swamp": {"fog": Color(0.25, 0.32, 0.22), "particles": "spores",
		"sound": "frogs", "temp": 0.7},
	"emberdeep": {"fog": Color(0.30, 0.10, 0.06), "particles": "embers",
		"sound": "deep_rumble", "temp": 2.0},
	"hollow": {"fog": Color(0.08, 0.08, 0.14), "particles": "void_motes",
		"sound": "silence", "temp": 0.1},
	"ocean": {"fog": Color(0.30, 0.45, 0.60), "particles": "spray",
		"sound": "waves", "temp": 0.6},
}
const MOON_PHASES := ["full", "waning_gibbous", "last_quarter",
	"waning_crescent", "new", "waxing_crescent", "first_quarter",
	"waxing_gibbous"]
var weather_state := "clear" # clear | rain | storm | snow
var weather_ticks_left := 0

func ambience_for(biome: String) -> Dictionary:
	return BIOME_AMBIENCE.get(biome, BIOME_AMBIENCE["plains"])

func weather_roll(day: int, seed_value: int, biome: String) -> String:
	var roll := absi(day * 2654435761 + seed_value * 97) % 100
	var temp := float(ambience_for(biome)["temp"])
	if roll < 55:
		return "clear"
	if roll < 85:
		return "snow" if temp < 0.2 else "rain"
	return "snow" if temp < 0.2 else "storm"

func weather_tick(day: int, seed_value: int, biome: String) -> Dictionary:
	if weather_ticks_left > 0:
		weather_ticks_left -= 1
	else:
		weather_state = weather_roll(day, seed_value, biome)
		weather_ticks_left = 600 # ~10 min at 1 tick/s checks
	return {"weather": weather_state,
		"lightning": weather_state == "storm",
		"snow_accumulates": weather_state == "snow",
		"fire_spread": weather_state == "clear",
		"crop_watered": weather_state in ["rain", "storm"]}

func moon_phase(day: int) -> String:
	return MOON_PHASES[((day % 8) + 8) % 8]

func moon_power(day: int) -> Dictionary:
	# Vampire/werewolf cycles tie to the moon (Tyler design).
	var phase := moon_phase(day)
	var fullness := 1.0 - absf(float(MOON_PHASES.find(phase))) / 4.0
	if phase == "new":
		fullness = 0.0
	return {"phase": phase, "fullness": clampf(fullness, 0.0, 1.0),
		"werewolf_strong": phase == "full",
		"vampire_strong": phase in ["new", "waning_crescent", "waxing_crescent"],
		"hostile_spawn_bonus": 0.25 * clampf(fullness, 0.0, 1.0)}

func tide_height(time_of_day: float, day: int) -> float:
	# Two tides a day; spring tides near full/new moon.
	var spring := 1.0 + 0.5 * float(moon_power(day)["fullness"])
	return sin(time_of_day * TAU * 2.0) * 0.4 * spring

# ---------------------------------------------------------------------------
# Command dispatch. main.gd passes itself; world access stays there.
# ---------------------------------------------------------------------------
func handle_command(cmd: String, parts: PackedStringArray, main: Variant) -> String:
	var arg := func(i: int, fallback: String = "") -> String:
		return parts[i] if parts.size() > i else fallback
	match cmd:
		"we":
			var sub: String = arg.call(1, "help")
			var feet := Vector3i(main.player_pos.floor())
			var get_fn := func(x: int, y: int, z: int) -> int:
				return main.get_block(x, y, z)
			var set_fn := func(x: int, y: int, z: int, b: int) -> void:
				main.set_block(x, y, z, b)
			match sub:
				"pos1": return we_set_pos1(feet)
				"pos2": return we_set_pos2(feet)
				"fill", "hollow", "walls", "outline":
					return we_fill(int(arg.call(2, "3")), sub, get_fn, set_fn)
				"copy": return we_copy(get_fn)
				"paste": return we_paste(feet, get_fn, set_fn)
				"rotate": return we_rotate_clipboard(int(arg.call(2, "1")))
				"undo": return we_undo_op(set_fn)
				"redo": return we_redo_op(set_fn)
				_: return "/we pos1|pos2|fill|hollow|walls|outline <block>|copy|paste|rotate|undo|redo"
		"logic", "rune":
			var kind: String = arg.call(1, "wire")
			var names: Dictionary = LOGIC_NAMES["rune" if cmd == "rune" else "machine"]
			if kind == "tick":
				logic_tick()
				return "Circuit ticked (%d nodes)" % logic_nodes.size()
			if kind in names:
				var feet := Vector3i(main.player_pos.floor())
				logic_place(feet, kind)
				return "Placed %s at %s" % [names[kind], str(feet)]
			return "Kinds: " + ", ".join(names.keys()) + ", tick"
		"rail":
			var feet := Vector3i(main.player_pos.floor())
			rail_place(feet, arg.call(1, "straight"), Vector3i(1, 0, 0))
			return "Rail placed (%s) — /cart to spawn" % arg.call(1, "straight")
		"cart":
			var idx := cart_spawn(main.player_pos + Vector3(0, 1, 0))
			cart_push(idx, Vector3(4, 0, 0))
			return "Minecart spawned (#%d)" % idx
		"enchant":
			var options := enchant_options(arg.call(1, "sword"),
				int(main.xp_level), int(arg.call(2, "0")), int(main.world_seed))
			if options.is_empty():
				return "Nothing to enchant for that item kind"
			var lines: Array = []
			for o in options:
				lines.append("%s %d — %d levels + %d starglass" % [
					o["name"], o["level"], o["xp_levels"], o["starglass"]])
			return "Enchanting: " + " | ".join(lines)
		"brew":
			var result := brew_step(arg.call(1, "water"), arg.call(2, "ember_wart"))
			return ("Brewed: " + str(result["result"])) if result.has("result") \
				else str(result.get("error", "brew failed"))
		"sleep":
			var result := bed_use("local", main.player_pos,
				float(main.time_of_day), false)
			if bool(result["slept"]) and sleep_should_skip(1):
				main.time_of_day = float(sleep_skip()["time_of_day"])
				main.day_count += 1
				return "Dawn breaks. Spawn point set."
			return str(result["message"])
		"banner":
			var banner := banner_make(arg.call(1, "red"))
			if parts.size() >= 4:
				var added := banner_add_layer(banner, parts[2], parts[3])
				if added.has("error"):
					return str(added["error"])
			return "Banner: " + banner_describe(banner)
		"firework":
			var fw := firework_make([{"color": arg.call(1, "red"),
				"shape": "ball", "trail": true, "twinkle": false}],
				int(arg.call(2, "1")))
			return "Firework: apex %.0fm, %d particles" % [
				fw["apex_height"], fw["particle_count"]]
		"difficulty":
			if parts.size() >= 2:
				var result := difficulty_set(parts[1].to_lower())
				return ("Difficulty: " + difficulty) if not result.has("error") \
					else str(result["error"])
			return "Difficulty: %s (%s)" % [difficulty,
				", ".join(DIFFICULTIES.keys())]
		"datapack":
			return "Data packs loaded: %s (loot %d, recipes %d)" % [
				", ".join(datapack_loaded) if not datapack_loaded.is_empty() else "none",
				datapack_loot.size(), datapack_recipes.size()]
		"scoreboard":
			var sub: String = arg.call(1, "list")
			match sub:
				"add":
					var r := scoreboard_add_objective(arg.call(2, "score"))
					return str(r.get("error", "Objective added: " + arg.call(2, "score")))
				"set":
					scoreboard_set(arg.call(2, "score"), arg.call(3, "local"),
						int(arg.call(4, "0")))
					return "Score set"
				"show":
					score_display_slot = arg.call(2, "score")
					return "Sidebar: " + score_display_slot
				_:
					return "Objectives: " + ", ".join(score_objectives.keys())
		"bossbar":
			var bar := bossbar_create(arg.call(1, "boss"),
				arg.call(2, "Boss"), arg.call(3, "purple"))
			return "Boss bar '%s' (%s) at %d%%" % [bar["title"],
				bar["color"], int(float(bar["progress"]) * 100.0)]
		"ambience":
			var biome: String = arg.call(1, "pine_forest")
			var amb := ambience_for(biome)
			var moon := moon_power(int(main.day_count))
			return "%s: %s, %s · weather %s · moon %s" % [biome,
				amb["particles"], amb["sound"],
				weather_roll(int(main.day_count), int(main.world_seed), biome),
				moon["phase"]]
	return "Unknown content command: /" + cmd

# ---------------------------------------------------------------------------
# Selftest: pure-logic verification of every system above.
# ---------------------------------------------------------------------------
static func selftest() -> Array:
	var failures: Array = []
	var c: RefCounted = (load("res://scripts/content_systems.gd") as GDScript).new()
	# WorldEdit on a dict-backed world.
	var world: Dictionary = {}
	var get_fn := func(x: int, y: int, z: int) -> int:
		return int(world.get(Vector3i(x, y, z), 0))
	var set_fn := func(x: int, y: int, z: int, b: int) -> void:
		world[Vector3i(x, y, z)] = b
	c.we_set_pos1(Vector3i(0, 10, 0))
	c.we_set_pos2(Vector3i(2, 12, 2))
	c.we_fill(3, "hollow", get_fn, set_fn)
	if int(world.get(Vector3i(1, 11, 1), 0)) != 0:
		failures.append("we hollow center not air")
	if int(world.get(Vector3i(0, 10, 0), -1)) != 3:
		failures.append("we hollow shell missing")
	c.we_copy(get_fn)
	c.we_rotate_clipboard(1)
	c.we_paste(Vector3i(10, 10, 10), get_fn, set_fn)
	if world.size() < 20:
		failures.append("we copy/rotate/paste lost blocks")
	c.we_undo_op(set_fn)
	c.we_redo_op(set_fn)
	# Logic: lever -> wire x3 -> lamp; NOT gate; repeater delay.
	c.logic_place(Vector3i(0, 0, 0), "lever")
	c.logic_place(Vector3i(1, 0, 0), "wire")
	c.logic_place(Vector3i(2, 0, 0), "wire")
	c.logic_place(Vector3i(3, 0, 0), "lamp")
	c.logic_set_input(Vector3i(0, 0, 0), true)
	c.logic_tick()
	if not c.logic_output_on(Vector3i(3, 0, 0)):
		failures.append("logic lever->lamp failed")
	if c.logic_power_at(Vector3i(1, 0, 0)) != 14:
		failures.append("logic wire decay wrong")
	c.logic_place(Vector3i(5, 0, 0), "not")
	c.logic_place(Vector3i(6, 0, 0), "lamp")
	c.logic_tick()
	if not c.logic_output_on(Vector3i(6, 0, 0)):
		failures.append("logic NOT gate failed")
	c.logic_place(Vector3i(10, 0, 0), "lever")
	c.logic_place(Vector3i(11, 0, 0), "repeater", 2)
	c.logic_place(Vector3i(12, 0, 0), "lamp")
	c.logic_set_input(Vector3i(10, 0, 0), true)
	c.logic_tick()
	if c.logic_output_on(Vector3i(12, 0, 0)):
		failures.append("logic repeater fired instantly")
	c.logic_tick()
	c.logic_tick()
	c.logic_tick()
	if not c.logic_output_on(Vector3i(12, 0, 0)):
		failures.append("logic repeater never fired")
	# Rails: powered rail accelerates, brake stops, derail detected.
	for x in range(0, 20):
		c.rail_place(Vector3i(x, 10, 0), "powered", Vector3i(1, 0, 0), true)
	var cart_idx: int = c.cart_spawn(Vector3(0.5, 11.0, 0.5))
	c.cart_push(cart_idx, Vector3(1, 0, 0))
	for i in range(20):
		c.cart_step(cart_idx, 0.1)
	if c.cart_speed(cart_idx) < 3.0:
		failures.append("powered rail did not accelerate cart")
	if (c.carts[cart_idx]["pos"] as Vector3).x < 3.0:
		failures.append("cart did not travel")
	var loose: int = c.cart_spawn(Vector3(100.5, 11.0, 100.5))
	c.cart_step(loose, 0.1)
	if not bool(c.carts[loose]["derailed"]):
		failures.append("derail not detected")
	# Enchanting/anvil/bench.
	var options: Array = c.enchant_options("sword", 30, 15, 42)
	if options.size() != 3:
		failures.append("enchant options != 3")
	var combined: Dictionary = c.anvil_combine(
		{"durability": 40, "max_durability": 100,
			"enchantments": {"keen": 2}},
		{"durability": 40, "max_durability": 100,
			"enchantments": {"keen": 2, "emberbrand": 1}})
	if int(combined["item"]["enchantments"]["keen"]) != 3:
		failures.append("anvil merge-up failed")
	if int(combined["item"]["durability"]) != 92:
		failures.append("anvil durability bonus wrong")
	var bench_item := {}
	for module_id in ["overclock", "plating", "coolant"]:
		bench_item = c.bench_install(bench_item, module_id).get("item", {})
	if not c.bench_install(bench_item, "gyroscope").has("error"):
		failures.append("bench slot cap not enforced")
	# Brewing chain + modifiers.
	var step1: Dictionary = c.brew_step("water", "ember_wart")
	var step2: Dictionary = c.brew_step(str(step1.get("result", "")), "glimmer_dust")
	if str(step2.get("result", "")) != "swiftness":
		failures.append("brew chain failed")
	if not c.brew_step("water", "glimmer_dust").has("error"):
		failures.append("brew wrong-base not rejected")
	var splash: Dictionary = c.brew_step("swiftness", "ember_powder")
	if str(c.potion_effect(str(splash["result"])).get("delivery", "")) != "splash":
		failures.append("brew splash modifier failed")
	# Beds/sleep vote.
	var bed: Dictionary = c.bed_use("p1", Vector3(5, 20, 5), 0.9, false)
	if not bool(bed["slept"]) or not c.sleep_should_skip(2):
		failures.append("sleep vote failed")
	if bool(c.bed_use("p1", Vector3.ZERO, 0.5, false)["slept"]):
		failures.append("slept during day")
	if bool(c.bed_use("p1", Vector3.ZERO, 0.9, true)["slept"]):
		failures.append("slept with hostiles nearby")
	# Banners/fireworks.
	var banner: Dictionary = c.banner_make("red")
	for i in range(BANNER_MAX_LAYERS):
		banner = c.banner_add_layer(banner, "pine", "black")["banner"]
	if not c.banner_add_layer(banner, "cross", "white").has("error"):
		failures.append("banner layer cap not enforced")
	var fw: Dictionary = c.firework_make([{"color": "red", "shape": "star"}], 2)
	if float(fw["apex_height"]) <= 12.0:
		failures.append("firework flight wrong")
	# Difficulty.
	c.difficulty_set("hardcore")
	if bool(c.on_player_death()["respawn"]):
		failures.append("hardcore respawn allowed")
	c.difficulty_set("peaceful")
	if c.mob_damage_scaled(10.0) != 0.0:
		failures.append("peaceful mob damage not zero")
	c.difficulty_set("normal")
	# Data packs: valid loads, invalid rejected atomically.
	var ok: Dictionary = c.datapack_load(JSON.stringify({"pack": {"name": "test-pack"},
		"loot": {"chest": [{"item": "argutus:starglass", "chance": 1.0,
			"min": 1, "max": 3}]},
		"recipes": {"lamp": {"result": "argutus:lamp"}}}))
	if ok.has("error") or c.loot_roll("chest", 7).is_empty():
		failures.append("datapack load/loot failed")
	if not c.datapack_load("{\"pack\":{}}").has("error"):
		failures.append("datapack invalid not rejected")
	if not c.datapack_load("not json").has("error"):
		failures.append("datapack garbage not rejected")
	# Scoreboards/boss bars.
	c.scoreboard_add_objective("kills", "Kills")
	c.scoreboard_add("kills", "tyler", 3)
	c.scoreboard_add("kills", "sam", 5)
	var sidebar: Array = c.scoreboard_sidebar("kills")
	if sidebar.is_empty() or str(sidebar[0][0]) != "sam":
		failures.append("scoreboard sort wrong")
	c.bossbar_create("wyrm", "Pale Wyrm", "purple", 10)
	c.bossbar_from_health("wyrm", 50.0, 200.0)
	if absf(float(c.boss_bars["wyrm"]["progress"]) - 0.25) > 0.001:
		failures.append("bossbar progress wrong")
	# Ambience/weather/moon.
	if c.weather_roll(3, 42, "snow") not in ["clear", "snow"]:
		failures.append("snow biome weather wrong")
	if c.moon_phase(0) != "full" or not bool(c.moon_power(0)["werewolf_strong"]):
		failures.append("moon phase wrong")
	if not bool(c.moon_power(4)["vampire_strong"]):
		failures.append("new moon vampire bonus missing")
	if absf(c.tide_height(0.125, 0)) < 0.1:
		failures.append("tide flat")
	return failures
