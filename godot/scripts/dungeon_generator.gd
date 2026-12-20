class_name DungeonGenerator
extends RefCounted

## Deterministic seeded dungeon room-graph generator for Argutara.
## Pure data/logic module: zero filesystem or save-path I/O, no scene tree access.
## Design rulings:
## - Infinite map coordinates (signed chunk_x, chunk_z).
## - Explicitly no final-guardian encounters or arenas: has_boss is always false.
## - Director auto-run defaults to false.
## - Clean-room MIT-compatible original dark fantasy content.

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_TAG_D := "argutara-dungeon-generator"
const FED_TAG_T := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192
const DIRECTOR_AUTO_RUN := false

const MIN_ROOMS := 3
const MAX_ROOMS := 32
const MIN_DEPTH := 1
const MAX_DEPTH := 16
const MAX_LOOP_CHANCE := 0.75

const TRAP_TYPES := [
	"spike_plate",
	"ember_vent",
	"snare_wire",
	"blight_mist",
	"falling_slate",
]

const LOOT_TIERS := [
	"tier_1",
	"tier_2",
	"tier_3",
	"tier_4",
]

const ROOM_ROLES := [
	"entrance",
	"chamber",
	"corridor_hub",
	"ossuary",
	"crypt_hall",
	"sanctum",
	"reliquary_vault",
]

const BIOME_THEMES := [
	"ashfen_crypt",
	"sunken_cloister",
	"ironroot_warren",
	"gloomspire_vault",
	"saltmire_catacomb",
]

const THEME_ROOM_NAMES := {
	"ashfen_crypt": [
		"Cinder Threshold",
		"Ashen Nave",
		"Bone Archway",
		"Soot Gallery",
		"Charred Cistern",
		"Mourner Cell",
		"Pale Ossuary",
		"Reliquary of Ash",
	],
	"sunken_cloister": [
		"Drowned Gate",
		"Moss Cloister",
		"Flooded Refectory",
		"Silt Bellcourt",
		"Weeping Colonnade",
		"Tidebound Scriptorium",
		"Brine Chancel",
		"Sunken Reliquary",
	],
	"ironroot_warren": [
		"Rootmouth Entry",
		"Rustvein Crawl",
		"Ironbark Hollow",
		"Slag Junction",
		"Bramble Pit",
		"Forgotten Sluice",
		"Deep Kiln Hall",
		"Rootbound Vault",
	],
	"gloomspire_vault": [
		"Basalt Antechamber",
		"Dusk Vestibule",
		"Blackslate Stair",
		"Lanternless Span",
		"Obsidian Archive",
		"Hollow Belfry",
		"Nightglass Sanctum",
		"Gloomspire Reliquary",
	],
	"saltmire_catacomb": [
		"Brinewell Hatch",
		"Saltcrust Passage",
		"Mire Ossuary",
		"Crustbone Alcove",
		"Hollow Causeway",
		"Pale Reed Crypt",
		"Cairn Hall",
		"Saltmire Reliquary",
	],
}

const TRAP_SPECS := {
	"spike_plate": {
		"trap_type": "spike_plate",
		"display_name": "Iron Spike Plate",
		"damage_base": 8,
		"damage_per_depth": 2,
		"trigger_radius": 1.25,
		"disarm_dc_base": 11,
		"reset_ticks": 80,
		"status_effect": "bleed_minor",
		"telemetry_tag": "pressure_floor",
	},
	"ember_vent": {
		"trap_type": "ember_vent",
		"display_name": "Ember Grate Vent",
		"damage_base": 10,
		"damage_per_depth": 3,
		"trigger_radius": 1.75,
		"disarm_dc_base": 12,
		"reset_ticks": 120,
		"status_effect": "scorch_minor",
		"telemetry_tag": "thermal_vent",
	},
	"snare_wire": {
		"trap_type": "snare_wire",
		"display_name": "Tripwire Snare",
		"damage_base": 4,
		"damage_per_depth": 1,
		"trigger_radius": 1.0,
		"disarm_dc_base": 10,
		"reset_ticks": 60,
		"status_effect": "rooted_short",
		"telemetry_tag": "tension_wire",
	},
	"blight_mist": {
		"trap_type": "blight_mist",
		"display_name": "Blight Mist Nozzle",
		"damage_base": 6,
		"damage_per_depth": 2,
		"trigger_radius": 2.5,
		"disarm_dc_base": 14,
		"reset_ticks": 160,
		"status_effect": "blight_weak",
		"telemetry_tag": "vapor_nozzle",
	},
	"falling_slate": {
		"trap_type": "falling_slate",
		"display_name": "Counterweight Slate",
		"damage_base": 12,
		"damage_per_depth": 3,
		"trigger_radius": 1.5,
		"disarm_dc_base": 13,
		"reset_ticks": 200,
		"status_effect": "stagger_short",
		"telemetry_tag": "deadfall_slab",
	},
}

const LOOT_TABLES := {
	"tier_1": [
		{"item_id": "tarnished_coin", "weight": 35, "min_qty": 4, "max_qty": 12, "unit_value": 1},
		{"item_id": "ashwood_torch", "weight": 20, "min_qty": 1, "max_qty": 3, "unit_value": 3},
		{"item_id": "vellum_scrap", "weight": 18, "min_qty": 1, "max_qty": 2, "unit_value": 4},
		{"item_id": "saltglass_shard", "weight": 15, "min_qty": 1, "max_qty": 3, "unit_value": 5},
		{"item_id": "barrow_iron_ingot", "weight": 12, "min_qty": 1, "max_qty": 2, "unit_value": 9},
	],
	"tier_2": [
		{"item_id": "tarnished_coin", "weight": 28, "min_qty": 10, "max_qty": 26, "unit_value": 1},
		{"item_id": "barrow_iron_ingot", "weight": 22, "min_qty": 2, "max_qty": 4, "unit_value": 9},
		{"item_id": "cinder_vial", "weight": 20, "min_qty": 1, "max_qty": 2, "unit_value": 14},
		{"item_id": "boglinen_wrap", "weight": 16, "min_qty": 1, "max_qty": 2, "unit_value": 12},
		{"item_id": "gloomsteel_sigil", "weight": 14, "min_qty": 1, "max_qty": 1, "unit_value": 24},
	],
	"tier_3": [
		{"item_id": "silver_obol", "weight": 26, "min_qty": 5, "max_qty": 14, "unit_value": 6},
		{"item_id": "gloomsteel_sigil", "weight": 24, "min_qty": 1, "max_qty": 2, "unit_value": 24},
		{"item_id": "blight_ward_tincture", "weight": 20, "min_qty": 1, "max_qty": 2, "unit_value": 28},
		{"item_id": "reliquary_seal", "weight": 18, "min_qty": 1, "max_qty": 1, "unit_value": 45},
		{"item_id": "blackstone_relic", "weight": 12, "min_qty": 1, "max_qty": 1, "unit_value": 60},
	],
	"tier_4": [
		{"item_id": "silver_obol", "weight": 22, "min_qty": 12, "max_qty": 30, "unit_value": 6},
		{"item_id": "reliquary_seal", "weight": 25, "min_qty": 1, "max_qty": 2, "unit_value": 45},
		{"item_id": "blackstone_relic", "weight": 24, "min_qty": 1, "max_qty": 2, "unit_value": 60},
		{"item_id": "pale_amber_chalice", "weight": 18, "min_qty": 1, "max_qty": 1, "unit_value": 95},
		{"item_id": "ashcrown_medallion", "weight": 11, "min_qty": 1, "max_qty": 1, "unit_value": 140},
	],
}

var _seq: int = 0
var _dungeons: Dictionary = {}
var _applied_ids: Dictionary = {}
var _applied_order: Array = []
var _event_meta: Dictionary = {}


func _init() -> void:
	_seq = 0
	_dungeons = {}
	_applied_ids = {}
	_applied_order = []
	_event_meta = {}


func _make_seed(world_seed: int, chunk_x: int, chunk_z: int, depth: int) -> int:
	var h: int = world_seed
	h = int((h * 1103515245 + 12345) & 0x7FFFFFFFFFFFFFFF)
	h = h ^ int((chunk_x * 73856093) & 0x7FFFFFFFFFFFFFFF)
	h = h ^ int((chunk_z * 19349663) & 0x7FFFFFFFFFFFFFFF)
	h = h ^ int((depth * 83492791) & 0x7FFFFFFFFFFFFFFF)
	if h == 0:
		h = 0x5A17C931
	return abs(h)


func _dungeon_id_for(world_seed: int, chunk_x: int, chunk_z: int, depth: int) -> String:
	return "dng_%d_%d_%d_d%d" % [world_seed, chunk_x, chunk_z, depth]


func select_loot_tier(depth: int, distance: int, is_vault: bool) -> String:
	var d: int = clampi(depth, MIN_DEPTH, MAX_DEPTH)
	var score: int = d + int(distance / 2)
	if is_vault:
		score += 2
	if score >= 8:
		return "tier_4"
	if score >= 5:
		return "tier_3"
	if score >= 3:
		return "tier_2"
	return "tier_1"


func build_trap_spec(trap_type: String, depth: int, room_index: int, trap_index: int) -> Dictionary:
	var safe_type: String = trap_type if TRAP_SPECS.has(trap_type) else "spike_plate"
	var base: Dictionary = TRAP_SPECS[safe_type]
	var d: int = clampi(depth, MIN_DEPTH, MAX_DEPTH)
	return {
		"trap_id": "r%d_t%d_%s" % [room_index, trap_index, safe_type],
		"trap_type": safe_type,
		"display_name": String(base["display_name"]),
		"damage": int(base["damage_base"]) + int(base["damage_per_depth"]) * (d - 1),
		"trigger_radius": float(base["trigger_radius"]),
		"disarm_dc": int(base["disarm_dc_base"]) + int((d - 1) / 2),
		"reset_ticks": int(base["reset_ticks"]),
		"status_effect": String(base["status_effect"]),
		"telemetry_tag": String(base["telemetry_tag"]),
		"armed": true,
	}


func roll_loot(rng: RandomNumberGenerator, tier_id: String, roll_count: int = 2) -> Array:
	var safe_tier: String = tier_id if LOOT_TABLES.has(tier_id) else "tier_1"
	var entries: Array = LOOT_TABLES[safe_tier]
	var total_weight: int = 0
	for entry in entries:
		total_weight += int(entry["weight"])
	var results: Array = []
	var count: int = maxi(1, roll_count)
	for _i in range(count):
		var pick: int = rng.randi_range(0, maxi(0, total_weight - 1))
		var running: int = 0
		var chosen: Dictionary = entries[0]
		for entry in entries:
			running += int(entry["weight"])
			if pick < running:
				chosen = entry
				break
		var qty: int = rng.randi_range(int(chosen["min_qty"]), int(chosen["max_qty"]))
		results.append({
			"tier": safe_tier,
			"item_id": String(chosen["item_id"]),
			"qty": qty,
			"unit_value": int(chosen["unit_value"]),
			"total_value": qty * int(chosen["unit_value"]),
		})
	return results


func _bfs_distances(room_count: int, edges: Array, start_index: int) -> Array:
	var adj: Array = []
	for _i in range(room_count):
		adj.append([])
	for edge in edges:
		var a: int = int(edge["from_idx"])
		var b: int = int(edge["to_idx"])
		if a >= 0 and a < room_count and b >= 0 and b < room_count and a != b:
			adj[a].append(b)
			adj[b].append(a)
	var dist: Array = []
	for _i in range(room_count):
		dist.append(-1)
	if start_index < 0 or start_index >= room_count:
		return dist
	var queue: Array = [start_index]
	dist[start_index] = 0
	var head: int = 0
	while head < queue.size():
		var cur: int = int(queue[head])
		head += 1
		var cur_d: int = int(dist[cur])
		for nxt in adj[cur]:
			var ni: int = int(nxt)
			if int(dist[ni]) == -1:
				dist[ni] = cur_d + 1
				queue.append(ni)
	return dist


func _edge_key(a: int, b: int) -> String:
	if a < b:
		return "%d:%d" % [a, b]
	return "%d:%d" % [b, a]


func _choose_room_name(theme_id: String, role: String, idx: int, rng: RandomNumberGenerator) -> String:
	var pool: Array = THEME_ROOM_NAMES.get(theme_id, THEME_ROOM_NAMES["ashfen_crypt"])
	if role == "entrance":
		return String(pool[0])
	if role == "reliquary_vault":
		return String(pool[pool.size() - 1])
	var pick_idx: int = 1 + (rng.randi_range(0, pool.size() - 3))
	return "%s %d" % [String(pool[pick_idx]), idx]


func generate_dungeon(
	world_seed: int,
	chunk_x: int,
	chunk_z: int,
	depth: int = 1,
	room_count: int = 8,
	loop_chance: float = 0.25,
	theme_id: String = ""
) -> Dictionary:
	var safe_depth: int = clampi(depth, MIN_DEPTH, MAX_DEPTH)
	var safe_rooms: int = clampi(room_count, MIN_ROOMS, MAX_ROOMS)
	var safe_loop: float = clampf(loop_chance, 0.0, MAX_LOOP_CHANCE)
	var rng = RandomNumberGenerator.new()
	var seed_hash: int = _make_seed(world_seed, chunk_x, chunk_z, safe_depth)
	rng.seed = seed_hash

	var safe_theme: String = theme_id
	if not THEME_ROOM_NAMES.has(safe_theme):
		safe_theme = String(BIOME_THEMES[rng.randi_range(0, BIOME_THEMES.size() - 1)])

	var dungeon_id: String = _dungeon_id_for(world_seed, chunk_x, chunk_z, safe_depth)

	# 1. Build connected spanning tree with deterministic grid-offset layout.
	var coords: Array = []
	var used_coords: Dictionary = {}
	coords.append(Vector2i(0, 0))
	used_coords["0:0"] = true
	var dirs: Array = [
		Vector2i(1, 0),
		Vector2i(-1, 0),
		Vector2i(0, 1),
		Vector2i(0, -1),
	]

	var edges: Array = []
	var edge_keys: Dictionary = {}
	for i in range(1, safe_rooms):
		var parent_idx: int = rng.randi_range(0, i - 1)
		var parent_pos: Vector2i = coords[parent_idx]
		var placed: Vector2i = parent_pos + dirs[rng.randi_range(0, dirs.size() - 1)]
		var found: bool = false
		for attempt in range(8):
			var d_idx: int = (attempt + rng.randi_range(0, 3)) % dirs.size()
			var cand: Vector2i = parent_pos + dirs[d_idx]
			var ck: String = "%d:%d" % [cand.x, cand.y]
			if not used_coords.has(ck):
				placed = cand
				found = true
				break
		if not found:
			var step: int = 1
			while not found:
				for d_vec in dirs:
					var cand2: Vector2i = parent_pos + d_vec * step
					var ck2: String = "%d:%d" % [cand2.x, cand2.y]
					if not used_coords.has(ck2):
						placed = cand2
						found = true
						break
				step += 1
		used_coords["%d:%d" % [placed.x, placed.y]] = true
		coords.append(placed)
		var ek: String = _edge_key(parent_idx, i)
		edge_keys[ek] = true
		edges.append({
			"edge_id": "e_%d_%d" % [parent_idx, i],
			"from_idx": parent_idx,
			"to_idx": i,
			"from_room_id": "room_%d" % parent_idx,
			"to_room_id": "room_%d" % i,
			"corridor_type": "spanning",
			"locked": false,
		})

	# 2. Add optional loop corridors between nearby non-adjacent rooms.
	var loop_count: int = 0
	for a in range(safe_rooms):
		for b in range(a + 1, safe_rooms):
			var ek: String = _edge_key(a, b)
			if edge_keys.has(ek):
				continue
			var pa: Vector2i = coords[a]
			var pb: Vector2i = coords[b]
			var manhattan: int = abs(pa.x - pb.x) + abs(pa.y - pb.y)
			if manhattan <= 2 and rng.randf() < safe_loop:
				edge_keys[ek] = true
				loop_count += 1
				edges.append({
					"edge_id": "e_%d_%d" % [a, b],
					"from_idx": a,
					"to_idx": b,
					"from_room_id": "room_%d" % a,
					"to_room_id": "room_%d" % b,
					"corridor_type": "loop",
					"locked": false,
				})

	# 3. Compute shortest-path depth from entrance (room_0) and assign reliquary_vault.
	var dists: Array = _bfs_distances(safe_rooms, edges, 0)
	var vault_idx: int = safe_rooms - 1
	var max_dist: int = -1
	for i in range(1, safe_rooms):
		if int(dists[i]) > max_dist:
			max_dist = int(dists[i])
			vault_idx = i

	var intermediate_roles: Array = ["chamber", "corridor_hub", "ossuary", "crypt_hall", "sanctum"]
	var rooms: Array = []
	var total_traps: int = 0
	for i in range(safe_rooms):
		var role: String = "chamber"
		if i == 0:
			role = "entrance"
		elif i == vault_idx:
			role = "reliquary_vault"
		else:
			role = String(intermediate_roles[rng.randi_range(0, intermediate_roles.size() - 1)])

		var is_vault: bool = (role == "reliquary_vault")
		var d_from_entry: int = maxi(0, int(dists[i]))
		var loot_tier: String = select_loot_tier(safe_depth, d_from_entry, is_vault)
		var trap_list: Array = []
		if role != "entrance":
			var trap_rolls: int = 0
			if is_vault:
				trap_rolls = clampi(1 + int(safe_depth / 3), 1, 3)
			elif rng.randf() < (0.45 + 0.04 * float(safe_depth)):
				trap_rolls = 1
			for t_idx in range(trap_rolls):
				var t_type: String = String(TRAP_TYPES[rng.randi_range(0, TRAP_TYPES.size() - 1)])
				trap_list.append(build_trap_spec(t_type, safe_depth, i, t_idx))
				total_traps += 1

		var loot_roll_count: int = 1
		if is_vault:
			loot_roll_count = 3
		elif role == "sanctum" or role == "ossuary":
			loot_roll_count = 2
		var loot_items: Array = roll_loot(rng, loot_tier, loot_roll_count) if role != "entrance" else []
		var pos: Vector2i = coords[i]
		rooms.append({
			"room_id": "room_%d" % i,
			"room_index": i,
			"name": _choose_room_name(safe_theme, role, i, rng),
			"role": role,
			"grid_x": pos.x,
			"grid_z": pos.y,
			"distance_from_entrance": d_from_entry,
			"width_blocks": rng.randi_range(7, 13) if is_vault else rng.randi_range(5, 11),
			"length_blocks": rng.randi_range(7, 13) if is_vault else rng.randi_range(5, 11),
			"height_blocks": 5 if is_vault else rng.randi_range(4, 5),
			"traps": trap_list,
			"loot_tier": loot_tier,
			"loot_items": loot_items,
			"has_boss": false,
		})

	var graph: Dictionary = {
		"schema_version": SCHEMA_VERSION,
		"dungeon_id": dungeon_id,
		"world_seed": world_seed,
		"seed_hash": seed_hash,
		"chunk_x": chunk_x,
		"chunk_z": chunk_z,
		"depth": safe_depth,
		"theme_id": safe_theme,
		"room_count": rooms.size(),
		"edge_count": edges.size(),
		"loop_count": loop_count,
		"trap_count": total_traps,
		"entrance_room_id": "room_0",
		"reliquary_room_id": "room_%d" % vault_idx,
		"max_distance": max_dist,
		"has_boss": false,
		"director_auto_run": DIRECTOR_AUTO_RUN,
		"rooms": rooms,
		"edges": edges,
	}
	_dungeons[dungeon_id] = graph
	return graph


func validate_graph(graph: Dictionary) -> Dictionary:
	var errors: Array = []
	if graph.is_empty():
		return {"valid": false, "errors": ["empty_graph"], "connected_count": 0, "room_count": 0}
	if bool(graph.get("has_boss", true)) != false:
		errors.append("graph_has_boss_must_be_false")

	var rooms: Array = graph.get("rooms", [])
	var edges: Array = graph.get("edges", [])
	if rooms.size() < MIN_ROOMS:
		errors.append("too_few_rooms")

	var id_to_idx: Dictionary = {}
	var entrance_count: int = 0
	var vault_count: int = 0
	for i in range(rooms.size()):
		var room: Dictionary = rooms[i]
		var rid: String = String(room.get("room_id", ""))
		if rid == "":
			errors.append("missing_room_id_at_%d" % i)
		elif id_to_idx.has(rid):
			errors.append("duplicate_room_id_%s" % rid)
		else:
			id_to_idx[rid] = i
		if not room.has("has_boss") or bool(room["has_boss"]) != false:
			errors.append("room_has_boss_must_be_false_%s" % rid)
		var role: String = String(room.get("role", ""))
		if role == "entrance":
			entrance_count += 1
		elif role == "reliquary_vault":
			vault_count += 1
		var tier: String = String(room.get("loot_tier", ""))
		if not LOOT_TABLES.has(tier):
			errors.append("invalid_loot_tier_%s" % tier)
		var traps: Array = room.get("traps", [])
		for trap in traps:
			var t_type: String = String(trap.get("trap_type", ""))
			if not TRAP_SPECS.has(t_type):
				errors.append("invalid_trap_type_%s" % t_type)

	if entrance_count != 1:
		errors.append("expected_exactly_one_entrance")
	if vault_count != 1:
		errors.append("expected_exactly_one_reliquary_vault")

	var seen_edges: Dictionary = {}
	for edge in edges:
		var a: int = int(edge.get("from_idx", -1))
		var b: int = int(edge.get("to_idx", -1))
		if a < 0 or a >= rooms.size() or b < 0 or b >= rooms.size():
			errors.append("edge_out_of_bounds")
		elif a == b:
			errors.append("self_loop_edge")
		else:
			var ek: String = _edge_key(a, b)
			if seen_edges.has(ek):
				errors.append("duplicate_edge_%s" % ek)
			seen_edges[ek] = true

	var connected_count: int = 0
	if rooms.size() > 0:
		var dists: Array = _bfs_distances(rooms.size(), edges, 0)
		for d_val in dists:
			if int(d_val) >= 0:
				connected_count += 1
		if connected_count != rooms.size():
			errors.append("graph_disconnected_%d_of_%d" % [connected_count, rooms.size()])

	return {
		"valid": errors.is_empty(),
		"errors": errors,
		"connected_count": connected_count,
		"room_count": rooms.size(),
		"edge_count": edges.size(),
		"has_boss": false,
	}


func build_ui_snapshot(
	graph: Dictionary,
	discovered_room_ids: Array = [],
	player_room_id: String = ""
) -> Dictionary:
	var discovered: Dictionary = {}
	for rid in discovered_room_ids:
		discovered[String(rid)] = true
	if player_room_id != "":
		discovered[player_room_id] = true
	var entry_id: String = String(graph.get("entrance_room_id", "room_0"))
	discovered[entry_id] = true

	var min_x: int = 0
	var max_x: int = 0
	var min_z: int = 0
	var max_z: int = 0
	var rooms: Array = graph.get("rooms", [])
	for i in range(rooms.size()):
		var rx: int = int(rooms[i]["grid_x"])
		var rz: int = int(rooms[i]["grid_z"])
		if i == 0:
			min_x = rx
			max_x = rx
			min_z = rz
			max_z = rz
		else:
			min_x = mini(min_x, rx)
			max_x = maxi(max_x, rx)
			min_z = mini(min_z, rz)
			max_z = maxi(max_z, rz)

	var nodes: Array = []
	for room in rooms:
		var rid: String = String(room["room_id"])
		var is_vis: bool = discovered.has(rid)
		nodes.append({
			"room_id": rid,
			"label": String(room["name"]) if is_vis else "Unexplored",
			"role": String(room["role"]) if is_vis else "hidden",
			"grid_x": int(room["grid_x"]),
			"grid_z": int(room["grid_z"]),
			"discovered": is_vis,
			"is_player": (rid == player_room_id),
			"trap_count": room["traps"].size() if is_vis else 0,
			"loot_tier": String(room["loot_tier"]) if is_vis else "unknown",
			"has_boss": false,
		})

	var links: Array = []
	for edge in graph.get("edges", []):
		var fr: String = String(edge["from_room_id"])
		var tr: String = String(edge["to_room_id"])
		if discovered.has(fr) or discovered.has(tr):
			links.append({
				"edge_id": String(edge["edge_id"]),
				"from_room_id": fr,
				"to_room_id": tr,
				"corridor_type": String(edge["corridor_type"]),
			})

	return {
		"dungeon_id": String(graph.get("dungeon_id", "")),
		"theme_id": String(graph.get("theme_id", "")),
		"depth": int(graph.get("depth", 1)),
		"has_boss": false,
		"bounds": {"min_x": min_x, "max_x": max_x, "min_z": min_z, "max_z": max_z},
		"nodes": nodes,
		"links": links,
		"controls": {
			"kbm": {"toggle_map": "M", "zoom_in": "=", "zoom_out": "-", "close": "Esc"},
			"controller": {"toggle_map": "Select", "zoom_in": "RB", "zoom_out": "LB", "close": "B"},
		},
	}


func _is_newer_lww(incoming: Dictionary, existing: Dictionary) -> bool:
	var in_seq: int = int(incoming.get("seq", 0))
	var ex_seq: int = int(existing.get("seq", 0))
	if in_seq != ex_seq:
		return in_seq > ex_seq
	var in_ts: int = int(incoming.get("ts", 0))
	var ex_ts: int = int(existing.get("ts", 0))
	if in_ts != ex_ts:
		return in_ts > ex_ts
	var in_node: String = String(incoming.get("node_id", ""))
	var ex_node: String = String(existing.get("node_id", ""))
	if in_node != ex_node:
		return in_node > ex_node
	return String(incoming.get("id", "")) > String(existing.get("id", ""))


func _record_applied_id(event_id: String) -> void:
	if _applied_ids.has(event_id):
		return
	_applied_ids[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = String(_applied_order.pop_front())
		_applied_ids.erase(oldest)


func export_dungeon_event(
	graph: Dictionary,
	actor_npub: String,
	node_id: String = DEFAULT_NODE_ID,
	idempotency_key: String = "",
	prev_id: String = "",
	ts_unix: int = 0
) -> Dictionary:
	_seq += 1
	var did: String = String(graph.get("dungeon_id", "dng_unknown"))
	var use_ts: int = ts_unix if ts_unix > 0 else int(Time.get_unix_time_from_system())
	var idem: String = idempotency_key if idempotency_key != "" else "%s:%d:%s" % [did, _seq, node_id]
	var payload_data: Dictionary = graph.duplicate(true)
	payload_data["has_boss"] = false
	var envelope: Dictionary = {
		"seq": _seq,
		"instance": did,
		"ts": use_ts,
		"type": "dungeon_graph",
		"prev": prev_id,
		"data": payload_data,
	}
	return {
		"id": idem,
		"kind": FED_KIND,
		"created_at": use_ts,
		"tags": [
			["d", FED_TAG_D],
			["t", FED_TAG_T],
			["node", node_id],
			["idempotency-key", idem],
			["actor-npub", actor_npub],
		],
		"content": JSON.stringify(envelope),
		"envelope": envelope,
	}


func _extract_tag(tags: Array, key: String) -> String:
	for tag in tags:
		if tag is Array and tag.size() >= 2 and String(tag[0]) == key:
			return String(tag[1])
	return ""


func import_dungeon_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"applied": false, "reason": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	if _extract_tag(tags, "d") != FED_TAG_D:
		return {"applied": false, "reason": "invalid_domain_tag"}
	if _extract_tag(tags, "t") != FED_TAG_T:
		return {"applied": false, "reason": "missing_fed_tag"}
	var node_id: String = _extract_tag(tags, "node")
	var idem_key: String = _extract_tag(tags, "idempotency-key")
	var actor_npub: String = _extract_tag(tags, "actor-npub")
	var event_id: String = idem_key if idem_key != "" else String(event.get("id", ""))
	if event_id == "":
		return {"applied": false, "reason": "missing_event_id"}
	if _applied_ids.has(event_id):
		return {"applied": false, "reason": "duplicate_id", "event_id": event_id}

	var envelope: Dictionary = {}
	if event.has("envelope") and event["envelope"] is Dictionary:
		envelope = event["envelope"]
	elif event.has("content"):
		var parsed = JSON.parse_string(String(event["content"]))
		if parsed is Dictionary:
			envelope = parsed
	if envelope.is_empty():
		return {"applied": false, "reason": "invalid_envelope"}

	var data: Dictionary = envelope.get("data", {})
	var validation: Dictionary = validate_graph(data)
	if not bool(validation.get("valid", false)):
		return {"applied": false, "reason": "invalid_graph", "errors": validation.get("errors", [])}

	var did: String = String(data.get("dungeon_id", ""))
	var candidate_meta: Dictionary = {
		"seq": int(envelope.get("seq", 0)),
		"ts": int(envelope.get("ts", 0)),
		"node_id": node_id,
		"id": event_id,
		"actor_npub": actor_npub,
	}
	if _event_meta.has(did):
		var existing_meta: Dictionary = _event_meta[did]
		if not _is_newer_lww(candidate_meta, existing_meta):
			_record_applied_id(event_id)
			return {"applied": false, "reason": "lww_stale", "dungeon_id": did}

	_record_applied_id(event_id)
	_dungeons[did] = data.duplicate(true)
	_event_meta[did] = candidate_meta
	if int(candidate_meta["seq"]) > _seq:
		_seq = int(candidate_meta["seq"])
	return {"applied": true, "dungeon_id": did, "seq": int(candidate_meta["seq"])}


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"seq": _seq,
		"director_auto_run": DIRECTOR_AUTO_RUN,
		"has_boss": false,
		"dungeons": _dungeons.duplicate(true),
		"event_meta": _event_meta.duplicate(true),
		"applied_order": _applied_order.duplicate(),
	}


func from_dict(data: Dictionary) -> void:
	_seq = int(data.get("seq", 0))
	_dungeons = data.get("dungeons", {}).duplicate(true)
	_event_meta = data.get("event_meta", {}).duplicate(true)
	_applied_order = []
	_applied_ids = {}
	var order: Array = data.get("applied_order", [])
	for raw_id in order:
		var eid: String = String(raw_id)
		if eid != "" and not _applied_ids.has(eid):
			_applied_ids[eid] = true
			_applied_order.append(eid)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = String(_applied_order.pop_front())
		_applied_ids.erase(oldest)


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/dungeon_generator.gd")
	if _script == null:
		errors.append("failed_to_load_dungeon_generator_script")
		return errors

	var gen = _script.new()
	var g1 = gen.generate_dungeon(4242, 3, -7, 2, 9, 0.35, "ashfen_crypt")
	var g2 = gen.generate_dungeon(4242, 3, -7, 2, 9, 0.35, "ashfen_crypt")
	if String(g1.get("dungeon_id", "")) != String(g2.get("dungeon_id", "")):
		errors.append("non_deterministic_dungeon_id")
	if g1.get("rooms", []).size() != 9:
		errors.append("unexpected_room_count")
	if bool(g1.get("has_boss", true)) != false:
		errors.append("root_has_boss_not_false")
	for room in g1.get("rooms", []):
		if not room.has("has_boss") or bool(room["has_boss"]) != false:
			errors.append("room_has_boss_not_false")

	var v_res = gen.validate_graph(g1)
	if not bool(v_res.get("valid", false)):
		errors.append("graph_validation_failed")
	if int(v_res.get("connected_count", 0)) != 9:
		errors.append("graph_not_fully_connected")

	if gen.select_loot_tier(1, 0, false) != "tier_1":
		errors.append("loot_tier_1_mismatch")
	if gen.select_loot_tier(6, 4, true) != "tier_4":
		errors.append("loot_tier_4_mismatch")

	var snap = gen.build_ui_snapshot(g1, ["room_0", "room_1"], "room_0")
	if bool(snap.get("has_boss", true)) != false:
		errors.append("snapshot_has_boss_not_false")
	if snap.get("nodes", []).size() != 9:
		errors.append("snapshot_node_count_mismatch")

	var ev = gen.export_dungeon_event(g1, "npub1selftest", "argutara", "idem-dng-1", "", 1700000000)
	if int(ev.get("kind", 0)) != 30078:
		errors.append("federation_kind_mismatch")

	var gen_rx = _script.new()
	var imp1 = gen_rx.import_dungeon_event(ev)
	if not bool(imp1.get("applied", false)):
		errors.append("import_first_event_failed")
	var imp_dup = gen_rx.import_dungeon_event(ev)
	if bool(imp_dup.get("applied", true)):
		errors.append("duplicate_event_not_rejected")

	var saved = gen_rx.to_dict()
	var gen_restored = _script.new()
	gen_restored.from_dict(saved)
	var imp_after = gen_restored.import_dungeon_event(ev)
	if bool(imp_after.get("applied", true)):
		errors.append("restored_dedup_failed")

	return errors
