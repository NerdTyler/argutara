class_name StructurePack2
extends RefCounted

# Argutara Remaining Lane 6: structure-pack-2
# Dark-fantasy castle, ruin, and modular jigsaw dungeon-room template catalog,
# deterministic layout planner, validator, and federation placement sync.
# MIT License — clean-room original definitions.
# Design rulings: infinite map (no fake LOD), NO bosses or boss arenas
# (every template carries has_boss: false), Director auto-run default OFF.

const PACK_ID := "structure_pack_2"
const PACK_VERSION := 1
const FED_KIND := 30078
const FED_D_TAG := "argutara-structures"
const FED_TOPIC_TAG := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192
const DIRECTOR_AUTORUN_DEFAULT := false

const CARDINAL_DIRS := ["north", "east", "south", "west"]
const OPPOSITE_DIR := {
	"north": "south",
	"south": "north",
	"east": "west",
	"west": "east",
}
const DIR_OFFSETS := {
	"north": [0, -1],
	"east": [1, 0],
	"south": [0, 1],
	"west": [-1, 0],
}
const ALLOWED_GROUPS := ["castle", "ruin", "dungeon_room"]
const FORBIDDEN_NAME_TOKENS := ["boss", "throne_arena", "boss_arena", "raid_boss", "end_boss"]

var node_id: String = DEFAULT_NODE_ID
var instance_id: String = "sp2_default"
var _seq: int = 0
var _last_event_id: String = ""
var _director_autorun: bool = DIRECTOR_AUTORUN_DEFAULT
var _placements: Dictionary = {}
var _applied_ids: Dictionary = {}
var _applied_order: Array = []


static func _build_catalog() -> Dictionary:
	return {
		# --- Castles (4) ---
		"border_keep": {
			"id": "border_keep",
			"name": "Border Keep",
			"group": "castle",
			"size_xyz": [25, 18, 25],
			"biomes": ["iron_peaks", "ashfields", "frost_steppe", "blackwood"],
			"connectors": {
				"south": ["gate_road", "courtyard_path"],
			},
			"palette": {
				"wall": "ashlar_basalt",
				"trim": "weathered_slate",
				"floor": "flagged_stone",
				"roof": "ironwood_shingle",
				"light": "iron_brazier",
				"accent": "tattered_banner",
			},
			"loot_table_id": "castle_frontier_cache",
			"claim_radius": 28,
			"min_spacing": 192,
			"weight": 4,
			"has_boss": false,
			"tags": ["fortified", "landmark", "surface"],
		},
		"watch_bastion": {
			"id": "watch_bastion",
			"name": "Watch Bastion",
			"group": "castle",
			"size_xyz": [17, 24, 17],
			"biomes": ["iron_peaks", "frost_steppe", "pale_coast", "ashfields"],
			"connectors": {
				"south": ["gate_road", "trail_entry"],
			},
			"palette": {
				"wall": "quarried_granite",
				"trim": "dark_iron_band",
				"floor": "mortared_flagstone",
				"roof": "pitched_slate",
				"light": "signal_brazier",
				"accent": "timber_hoarding",
			},
			"loot_table_id": "castle_watch_armory",
			"claim_radius": 20,
			"min_spacing": 144,
			"weight": 6,
			"has_boss": false,
			"tags": ["tower", "landmark", "surface"],
		},
		"gatehouse_fort": {
			"id": "gatehouse_fort",
			"name": "Gatehouse Fort",
			"group": "castle",
			"size_xyz": [29, 16, 15],
			"biomes": ["ashfields", "blackwood", "sunless_vale", "iron_peaks"],
			"connectors": {
				"north": ["gate_road"],
				"south": ["gate_road"],
			},
			"palette": {
				"wall": "dressed_basalt",
				"trim": "chiseled_gneiss",
				"floor": "cobble_causeway",
				"roof": "battlement_slab",
				"light": "wall_sconce",
				"accent": "portcullis_grate",
			},
			"loot_table_id": "castle_toll_vault",
			"claim_radius": 24,
			"min_spacing": 176,
			"weight": 5,
			"has_boss": false,
			"tags": ["fortified", "roadside", "surface"],
		},
		"citadel_courtyard": {
			"id": "citadel_courtyard",
			"name": "Citadel Courtyard",
			"group": "castle",
			"size_xyz": [35, 20, 35],
			"biomes": ["ashfields", "iron_peaks", "obsidian_waste"],
			"connectors": {
				"south": ["gate_road", "courtyard_path"],
				"north": ["courtyard_path"],
			},
			"palette": {
				"wall": "black_basalt_brick",
				"trim": "carved_obsidian",
				"floor": "court_paver",
				"roof": "slate_parapet",
				"light": "bronze_cresset",
				"accent": "dry_well_curb",
			},
			"loot_table_id": "castle_courtyard_stores",
			"claim_radius": 36,
			"min_spacing": 256,
			"weight": 2,
			"has_boss": false,
			"tags": ["fortified", "courtyard", "landmark", "surface"],
		},
		# --- Ruins (4) ---
		"sunken_cloister": {
			"id": "sunken_cloister",
			"name": "Sunken Cloister",
			"group": "ruin",
			"size_xyz": [23, 12, 23],
			"biomes": ["blighted_fen", "pale_coast", "sunless_vale"],
			"connectors": {
				"north": ["trail_entry", "courtyard_path"],
				"south": ["trail_entry", "courtyard_path"],
			},
			"palette": {
				"wall": "moss_damp_limestone",
				"trim": "cracked_archstone",
				"floor": "silt_flagstone",
				"roof": "broken_timber_beam",
				"light": "pale_lantern",
				"accent": "bog_reeds",
			},
			"loot_table_id": "ruin_cloister_relics",
			"claim_radius": 20,
			"min_spacing": 128,
			"weight": 6,
			"has_boss": false,
			"tags": ["ruin", "monastic", "surface"],
		},
		"broken_aqueduct": {
			"id": "broken_aqueduct",
			"name": "Broken Aqueduct",
			"group": "ruin",
			"size_xyz": [31, 14, 9],
			"biomes": ["ashfields", "sunless_vale", "cindermire", "pale_coast"],
			"connectors": {
				"east": ["aqueduct_span"],
				"west": ["aqueduct_span"],
			},
			"palette": {
				"wall": "weathered_sandstone",
				"trim": "key_voussoir",
				"floor": "channel_trough",
				"roof": "crumbled_coping",
				"light": "ember_bowl",
				"accent": "dry_mortar_rubble",
			},
			"loot_table_id": "ruin_mason_satchel",
			"claim_radius": 18,
			"min_spacing": 136,
			"weight": 7,
			"has_boss": false,
			"tags": ["ruin", "span", "surface"],
		},
		"ashen_belltower": {
			"id": "ashen_belltower",
			"name": "Ashen Belltower",
			"group": "ruin",
			"size_xyz": [13, 26, 13],
			"biomes": ["ashfields", "cindermire", "obsidian_waste", "blackwood"],
			"connectors": {
				"south": ["trail_entry"],
			},
			"palette": {
				"wall": "charred_ashlar",
				"trim": "soot_cornice",
				"floor": "ash_dusted_slate",
				"roof": "open_belfry_frame",
				"light": "ash_brazier",
				"accent": "cracked_bronze_bell",
			},
			"loot_table_id": "ruin_belltower_coffer",
			"claim_radius": 16,
			"min_spacing": 120,
			"weight": 5,
			"has_boss": false,
			"tags": ["ruin", "spire", "surface"],
		},
		"collapsed_library": {
			"id": "collapsed_library",
			"name": "Collapsed Library",
			"group": "ruin",
			"size_xyz": [25, 13, 19],
			"biomes": ["sunless_vale", "blackwood", "frost_steppe", "ashfields"],
			"connectors": {
				"south": ["trail_entry", "courtyard_path"],
				"east": ["courtyard_path"],
			},
			"palette": {
				"wall": "split_shale",
				"trim": "carved_pilaster",
				"floor": "fallen_slate_tile",
				"roof": "caved_vault_rib",
				"light": "tallow_candelabra",
				"accent": "charred_bookcase",
			},
			"loot_table_id": "ruin_archive_scrolls",
			"claim_radius": 22,
			"min_spacing": 140,
			"weight": 4,
			"has_boss": false,
			"tags": ["ruin", "archive", "surface"],
		},
		# --- Dungeon Rooms (5, modular jigsaw connectors) ---
		"crypt_hall": {
			"id": "crypt_hall",
			"name": "Crypt Hall",
			"group": "dungeon_room",
			"size_xyz": [15, 7, 15],
			"biomes": ["ashfields", "blighted_fen", "blackwood", "sunless_vale", "iron_peaks"],
			"connectors": {
				"north": ["stone_arch", "corridor"],
				"south": ["stone_arch", "corridor"],
				"east": ["iron_gate", "corridor"],
				"west": ["iron_gate", "corridor"],
			},
			"palette": {
				"wall": "sepulcher_stone",
				"trim": "beveled_crypt_rib",
				"floor": "worn_tomb_slab",
				"roof": "groin_vault_slate",
				"light": "wall_torch_iron",
				"accent": "sealed_sarcophagus",
			},
			"loot_table_id": "dungeon_crypt_cache",
			"claim_radius": 10,
			"min_spacing": 0,
			"weight": 6,
			"has_boss": false,
			"tags": ["modular", "underground", "junction"],
		},
		"pillared_vault": {
			"id": "pillared_vault",
			"name": "Pillared Vault",
			"group": "dungeon_room",
			"size_xyz": [17, 9, 17],
			"biomes": ["iron_peaks", "obsidian_waste", "ashfields", "frost_steppe"],
			"connectors": {
				"north": ["stone_arch", "wide_arch"],
				"south": ["stone_arch", "wide_arch"],
				"east": ["stone_arch"],
				"west": ["stone_arch"],
			},
			"palette": {
				"wall": "deep_slate_block",
				"trim": "fluted_column",
				"floor": "inlaid_basalt_tile",
				"roof": "coffered_vault",
				"light": "hanging_cresset",
				"accent": "rusted_chain_hoist",
			},
			"loot_table_id": "dungeon_vault_chest",
			"claim_radius": 12,
			"min_spacing": 0,
			"weight": 5,
			"has_boss": false,
			"tags": ["modular", "underground", "hall"],
		},
		"ossuary_corridor": {
			"id": "ossuary_corridor",
			"name": "Ossuary Corridor",
			"group": "dungeon_room",
			"size_xyz": [7, 5, 13],
			"biomes": ["ashfields", "blighted_fen", "cindermire", "sunless_vale", "blackwood"],
			"connectors": {
				"north": ["corridor", "stone_arch"],
				"south": ["corridor", "stone_arch"],
			},
			"palette": {
				"wall": "niche_mortar_wall",
				"trim": "ossuary_cornice",
				"floor": "narrow_flagstone",
				"roof": "low_barrel_vault",
				"light": "recessed_tallow",
				"accent": "bone_lattice",
			},
			"loot_table_id": "dungeon_ossuary_urns",
			"claim_radius": 6,
			"min_spacing": 0,
			"weight": 8,
			"has_boss": false,
			"tags": ["modular", "underground", "connector"],
		},
		"ember_furnace_room": {
			"id": "ember_furnace_room",
			"name": "Ember Furnace Room",
			"group": "dungeon_room",
			"size_xyz": [15, 8, 13],
			"biomes": ["cindermire", "obsidian_waste", "iron_peaks", "ashfields"],
			"connectors": {
				"north": ["iron_gate", "corridor"],
				"east": ["iron_gate", "slag_duct"],
				"south": ["stone_arch"],
			},
			"palette": {
				"wall": "kiln_brick_dark",
				"trim": "riveted_iron_plate",
				"floor": "slag_cobble",
				"roof": "soot_arch",
				"light": "coal_grate_glow",
				"accent": "quench_trough",
			},
			"loot_table_id": "dungeon_furnace_scrap",
			"claim_radius": 10,
			"min_spacing": 0,
			"weight": 4,
			"has_boss": false,
			"tags": ["modular", "underground", "industrial"],
		},
		"reliquary_alcove": {
			"id": "reliquary_alcove",
			"name": "Reliquary Alcove",
			"group": "dungeon_room",
			"size_xyz": [11, 7, 11],
			"biomes": ["sunless_vale", "frost_steppe", "blighted_fen", "ashfields", "iron_peaks"],
			"connectors": {
				"south": ["stone_arch", "corridor", "iron_gate"],
			},
			"palette": {
				"wall": "pale_tuff_masonry",
				"trim": "etched_plinth",
				"floor": "mosaic_stone",
				"roof": "domed_cap",
				"light": "votive_candle_cluster",
				"accent": "sealed_reliquary_pedestal",
			},
			"loot_table_id": "dungeon_reliquary_offerings",
			"claim_radius": 8,
			"min_spacing": 0,
			"weight": 3,
			"has_boss": false,
			"tags": ["modular", "underground", "dead_end", "treasure"],
		},
	}


static func get_templates() -> Dictionary:
	return _build_catalog().duplicate(true)


static func get_template(template_id: String) -> Dictionary:
	var catalog: Dictionary = _build_catalog()
	if catalog.has(template_id):
		return catalog[template_id].duplicate(true)
	return {}


static func list_template_ids(group: String = "") -> Array:
	var catalog: Dictionary = _build_catalog()
	var ids: Array = []
	for tid in catalog.keys():
		var tpl: Dictionary = catalog[tid]
		if group == "" or str(tpl.get("group", "")) == group:
			ids.append(str(tid))
	ids.sort()
	return ids


static func templates_for_biome(biome_id: String, group: String = "") -> Array:
	var catalog: Dictionary = _build_catalog()
	var matches: Array = []
	for tid in list_template_ids(group):
		var tpl: Dictionary = catalog[tid]
		var biomes: Array = tpl.get("biomes", [])
		if biome_id == "" or biomes.has(biome_id):
			matches.append(tpl.duplicate(true))
	return matches


static func rotate_connectors(dir_input, quarter_turns: int):
	var turns: int = ((quarter_turns % 4) + 4) % 4
	if dir_input is Array:
		var out_arr: Array = []
		for d in dir_input:
			var ds: String = str(d)
			var idx: int = CARDINAL_DIRS.find(ds)
			if idx == -1:
				out_arr.append(ds)
			else:
				out_arr.append(CARDINAL_DIRS[(idx + turns) % 4])
		return out_arr
	if dir_input is Dictionary:
		var out_dict: Dictionary = {}
		for k in dir_input.keys():
			var ks: String = str(k)
			var idx: int = CARDINAL_DIRS.find(ks)
			var new_k: String = ks
			if idx != -1:
				new_k = CARDINAL_DIRS[(idx + turns) % 4]
			var val = dir_input[k]
			if val is Array:
				out_dict[new_k] = val.duplicate(true)
			else:
				out_dict[new_k] = val
		return out_dict
	return dir_input


static func connectors_compatible(tags_a: Array, tags_b: Array) -> bool:
	for t in tags_a:
		if tags_b.has(t):
			return true
	return false


static func can_attach_room(tpl_a: Dictionary, rot_a: int, dir_from_a: String, tpl_b: Dictionary, rot_b: int) -> bool:
	if not OPPOSITE_DIR.has(dir_from_a):
		return false
	var conn_a: Dictionary = rotate_connectors(tpl_a.get("connectors", {}), rot_a)
	var conn_b: Dictionary = rotate_connectors(tpl_b.get("connectors", {}), rot_b)
	var opp_dir: String = str(OPPOSITE_DIR[dir_from_a])
	if not conn_a.has(dir_from_a) or not conn_b.has(opp_dir):
		return false
	return connectors_compatible(conn_a[dir_from_a], conn_b[opp_dir])


static func validate_template(tpl: Dictionary) -> Array:
	var errors: Array = []
	var tid: String = str(tpl.get("id", ""))
	if tid.is_empty():
		errors.append("missing id")
	var tname: String = str(tpl.get("name", ""))
	if tname.is_empty():
		errors.append("%s: missing name" % tid)

	var combined_lower: String = (tid + " " + tname).to_lower()
	for tok in FORBIDDEN_NAME_TOKENS:
		if combined_lower.find(tok) != -1:
			errors.append("%s: forbidden boss token '%s'" % [tid, tok])

	if not tpl.has("has_boss"):
		errors.append("%s: missing explicit has_boss field" % tid)
	elif typeof(tpl["has_boss"]) != TYPE_BOOL or tpl["has_boss"] != false:
		errors.append("%s: has_boss must be explicitly false" % tid)

	var grp: String = str(tpl.get("group", ""))
	if not ALLOWED_GROUPS.has(grp):
		errors.append("%s: invalid group '%s'" % [tid, grp])

	var size_xyz = tpl.get("size_xyz", [])
	if not (size_xyz is Array) or size_xyz.size() != 3:
		errors.append("%s: size_xyz must be a 3-element array" % tid)
	else:
		for i in range(3):
			if int(size_xyz[i]) <= 0:
				errors.append("%s: size_xyz[%d] must be > 0" % [tid, i])

	var biomes = tpl.get("biomes", [])
	if not (biomes is Array) or biomes.is_empty():
		errors.append("%s: biomes must be non-empty array" % tid)

	var connectors = tpl.get("connectors", {})
	if not (connectors is Dictionary) or connectors.is_empty():
		errors.append("%s: connectors must be non-empty dictionary" % tid)
	else:
		for d in connectors.keys():
			if not CARDINAL_DIRS.has(str(d)):
				errors.append("%s: invalid connector direction '%s'" % [tid, str(d)])
			var tags = connectors[d]
			if not (tags is Array) or tags.is_empty():
				errors.append("%s: connector '%s' must have non-empty tag array" % [tid, str(d)])

	var palette = tpl.get("palette", {})
	if not (palette is Dictionary) or palette.is_empty():
		errors.append("%s: palette must be non-empty dictionary" % tid)

	if str(tpl.get("loot_table_id", "")).is_empty():
		errors.append("%s: missing loot_table_id" % tid)
	if int(tpl.get("claim_radius", -1)) < 0:
		errors.append("%s: claim_radius must be >= 0" % tid)
	if int(tpl.get("min_spacing", -1)) < 0:
		errors.append("%s: min_spacing must be >= 0" % tid)

	return errors


static func validate_pack(catalog: Dictionary = {}) -> Dictionary:
	var target: Dictionary = catalog
	if target.is_empty():
		target = _build_catalog()
	var errors: Array = []
	var boss_free: bool = true
	for tid in target.keys():
		var tpl = target[tid]
		if not (tpl is Dictionary):
			errors.append("%s: template is not a Dictionary" % str(tid))
			continue
		var t_errs: Array = validate_template(tpl)
		for e in t_errs:
			errors.append(e)
			if str(e).find("boss") != -1:
				boss_free = false
	return {
		"ok": errors.is_empty(),
		"template_count": target.size(),
		"errors": errors,
		"boss_free": boss_free,
	}


static func _cell_key(gx: int, gz: int) -> String:
	return "%d,%d" % [gx, gz]


static func plan_dungeon_layout(seed_val: int, room_count: int = 6, biome_id: String = "ashfields") -> Dictionary:
	var target_count: int = maxi(1, room_count)
	var pool: Array = templates_for_biome(biome_id, "dungeon_room")
	if pool.is_empty():
		pool = templates_for_biome("", "dungeon_room")

	var rng = RandomNumberGenerator.new()
	rng.seed = seed_val

	var start_tpl: Dictionary = pool[0]
	for t in pool:
		if str(t.get("id", "")) == "crypt_hall":
			start_tpl = t
			break

	var occupied: Dictionary = {}
	var rooms: Array = []
	var edges: Array = []
	var frontier: Array = []

	var root_rot: int = 0
	var root_room: Dictionary = {
		"room_index": 0,
		"template_id": str(start_tpl["id"]),
		"grid_x": 0,
		"grid_z": 0,
		"rotation_quarter_turns": root_rot,
		"connectors": rotate_connectors(start_tpl["connectors"], root_rot),
		"size_xyz": start_tpl["size_xyz"].duplicate(true),
		"loot_table_id": str(start_tpl["loot_table_id"]),
		"has_boss": false,
	}
	occupied[_cell_key(0, 0)] = 0
	rooms.append(root_room)

	for d in root_room["connectors"].keys():
		frontier.append({
			"from_index": 0,
			"from_x": 0,
			"from_z": 0,
			"dir": str(d),
			"tags": root_room["connectors"][d].duplicate(true),
		})

	var safety_iters: int = target_count * 16
	var iters: int = 0
	while rooms.size() < target_count and not frontier.is_empty() and iters < safety_iters:
		iters += 1
		var pick_idx: int = rng.randi_range(0, frontier.size() - 1)
		var slot: Dictionary = frontier[pick_idx]
		frontier.remove_at(pick_idx)

		var out_dir: String = str(slot["dir"])
		var off: Array = DIR_OFFSETS[out_dir]
		var nx: int = int(slot["from_x"]) + int(off[0])
		var nz: int = int(slot["from_z"]) + int(off[1])
		var nkey: String = _cell_key(nx, nz)
		if occupied.has(nkey):
			continue

		var candidates: Array = []
		var total_weight: int = 0
		var need_dir: String = str(OPPOSITE_DIR[out_dir])
		var from_tags: Array = slot["tags"]
		for tpl in pool:
			for rot in range(4):
				var rconn: Dictionary = rotate_connectors(tpl["connectors"], rot)
				if rconn.has(need_dir) and connectors_compatible(from_tags, rconn[need_dir]):
					var w: int = maxi(1, int(tpl.get("weight", 1)))
					candidates.append({"tpl": tpl, "rot": rot, "rconn": rconn, "weight": w})
					total_weight += w

		if candidates.is_empty():
			continue

		var roll: int = rng.randi_range(0, total_weight - 1)
		var chosen: Dictionary = candidates[0]
		var acc: int = 0
		for c in candidates:
			acc += int(c["weight"])
			if roll < acc:
				chosen = c
				break

		var c_tpl: Dictionary = chosen["tpl"]
		var c_rot: int = int(chosen["rot"])
		var c_conn: Dictionary = chosen["rconn"]
		var new_idx: int = rooms.size()
		var room_rec: Dictionary = {
			"room_index": new_idx,
			"template_id": str(c_tpl["id"]),
			"grid_x": nx,
			"grid_z": nz,
			"rotation_quarter_turns": c_rot,
			"connectors": c_conn,
			"size_xyz": c_tpl["size_xyz"].duplicate(true),
			"loot_table_id": str(c_tpl["loot_table_id"]),
			"has_boss": false,
		}
		occupied[nkey] = new_idx
		rooms.append(room_rec)

		var shared_tag: String = ""
		for t in from_tags:
			if c_conn[need_dir].has(t):
				shared_tag = str(t)
				break
		edges.append({
			"from_index": int(slot["from_index"]),
			"to_index": new_idx,
			"dir": out_dir,
			"socket_tag": shared_tag,
		})

		for d in c_conn.keys():
			var ds: String = str(d)
			var doff: Array = DIR_OFFSETS[ds]
			var fx: int = nx + int(doff[0])
			var fz: int = nz + int(doff[1])
			if not occupied.has(_cell_key(fx, fz)):
				frontier.append({
					"from_index": new_idx,
					"from_x": nx,
					"from_z": nz,
					"dir": ds,
					"tags": c_conn[ds].duplicate(true),
				})

	return {
		"seed": seed_val,
		"biome_id": biome_id,
		"requested_rooms": target_count,
		"placed_count": rooms.size(),
		"rooms": rooms,
		"edges": edges,
		"has_boss": false,
	}


static func plan_landmark_placement(seed_val: int, chunk_x: int, chunk_z: int, biome_id: String, group: String = "", existing_placements: Array = []) -> Dictionary:
	# Infinite-map deterministic placement: no world bounds, no fake LOD.
	var pool: Array = templates_for_biome(biome_id, group)
	if pool.is_empty():
		return {}

	var rng = RandomNumberGenerator.new()
	var mixed: int = seed_val ^ (chunk_x * 73856093) ^ (chunk_z * 19349663)
	rng.seed = mixed

	var total_weight: int = 0
	for tpl in pool:
		total_weight += maxi(1, int(tpl.get("weight", 1)))
	var roll: int = rng.randi_range(0, total_weight - 1)
	var chosen: Dictionary = pool[0]
	var acc: int = 0
	for tpl in pool:
		acc += maxi(1, int(tpl.get("weight", 1)))
		if roll < acc:
			chosen = tpl
			break

	var world_x: int = chunk_x * 16 + rng.randi_range(0, 15)
	var world_z: int = chunk_z * 16 + rng.randi_range(0, 15)
	var min_sp: int = int(chosen.get("min_spacing", 0))
	var min_sp_sq: int = min_sp * min_sp

	for ex in existing_placements:
		if not (ex is Dictionary):
			continue
		var dx: int = world_x - int(ex.get("world_x", 0))
		var dz: int = world_z - int(ex.get("world_z", 0))
		if dx * dx + dz * dz < min_sp_sq:
			return {}

	var rot: int = rng.randi_range(0, 3)
	var pid: String = "sp2_%s_%d_%d" % [str(chosen["id"]), chunk_x, chunk_z]
	return {
		"placement_id": pid,
		"template_id": str(chosen["id"]),
		"group": str(chosen["group"]),
		"biome_id": biome_id,
		"chunk_x": chunk_x,
		"chunk_z": chunk_z,
		"world_x": world_x,
		"world_z": world_z,
		"rotation_quarter_turns": rot,
		"claim_radius": int(chosen["claim_radius"]),
		"loot_table_id": str(chosen["loot_table_id"]),
		"has_boss": false,
		"discovered": false,
	}


func _mark_applied(event_id: String) -> void:
	if event_id.is_empty() or _applied_ids.has(event_id):
		return
	_applied_ids[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = str(_applied_order.pop_front())
		_applied_ids.erase(oldest)


func build_fed_event(event_type: String, data: Dictionary, ts: int = -1, override_event_id: String = "") -> Dictionary:
	_seq += 1
	var event_ts: int = ts
	if event_ts < 0:
		event_ts = int(Time.get_unix_time_from_system())
	var eid: String = override_event_id
	if eid.is_empty():
		eid = "%s:%s:%d:%d" % [node_id, instance_id, _seq, event_ts]
	var evt: Dictionary = {
		"kind": FED_KIND,
		"tags": [
			["d", FED_D_TAG],
			["t", FED_TOPIC_TAG],
			["node", node_id],
		],
		"event_id": eid,
		"seq": _seq,
		"instance": instance_id,
		"ts": event_ts,
		"type": event_type,
		"prev": _last_event_id,
		"data": data.duplicate(true),
	}
	_last_event_id = eid
	_mark_applied(eid)
	return evt


func register_placement(placement: Dictionary, ts: int = -1, override_event_id: String = "") -> Dictionary:
	var pid: String = str(placement.get("placement_id", ""))
	if pid.is_empty():
		return {"ok": false, "error": "missing placement_id"}
	var tid: String = str(placement.get("template_id", ""))
	if get_template(tid).is_empty():
		return {"ok": false, "error": "unknown template_id: %s" % tid}

	var rec: Dictionary = placement.duplicate(true)
	rec["has_boss"] = false
	var evt: Dictionary = build_fed_event("structure_placed", rec, ts, override_event_id)
	rec["_fed_seq"] = int(evt["seq"])
	rec["_fed_ts"] = int(evt["ts"])
	rec["_fed_node"] = node_id
	rec["_fed_event_id"] = str(evt["event_id"])
	_placements[pid] = rec
	return {"ok": true, "placement": rec.duplicate(true), "event": evt}


func get_placement(placement_id: String) -> Dictionary:
	if _placements.has(placement_id):
		return _placements[placement_id].duplicate(true)
	return {}


func list_placements() -> Array:
	var out: Array = []
	var keys: Array = _placements.keys()
	keys.sort()
	for k in keys:
		out.append(_placements[k].duplicate(true))
	return out


func _extract_node_tag(tags: Array) -> String:
	for entry in tags:
		if entry is Array and entry.size() >= 2 and str(entry[0]) == "node":
			return str(entry[1])
	return ""


func _has_valid_fed_tags(tags: Array) -> bool:
	var has_d: bool = false
	var has_t: bool = false
	for entry in tags:
		if entry is Array and entry.size() >= 2:
			if str(entry[0]) == "d" and str(entry[1]) == FED_D_TAG:
				has_d = true
			elif str(entry[0]) == "t" and str(entry[1]) == FED_TOPIC_TAG:
				has_t = true
	return has_d and has_t


func _lww_wins(new_seq: int, new_ts: int, new_node: String, new_id: String, cur: Dictionary) -> bool:
	var cur_seq: int = int(cur.get("_fed_seq", -1))
	if new_seq != cur_seq:
		return new_seq > cur_seq
	var cur_ts: int = int(cur.get("_fed_ts", -1))
	if new_ts != cur_ts:
		return new_ts > cur_ts
	var cur_node: String = str(cur.get("_fed_node", ""))
	if new_node != cur_node:
		return new_node > cur_node
	var cur_id: String = str(cur.get("_fed_event_id", ""))
	return new_id > cur_id


func import_federation_event(evt: Dictionary) -> Dictionary:
	if int(evt.get("kind", -1)) != FED_KIND:
		return {"ok": false, "status": "bad_kind"}
	var tags = evt.get("tags", [])
	if not (tags is Array) or not _has_valid_fed_tags(tags):
		return {"ok": false, "status": "bad_tags"}

	var eid: String = str(evt.get("event_id", ""))
	if eid.is_empty():
		return {"ok": false, "status": "missing_event_id"}
	if _applied_ids.has(eid):
		return {"ok": true, "status": "duplicate"}

	var ev_type: String = str(evt.get("type", ""))
	var data = evt.get("data", {})
	if not (data is Dictionary):
		return {"ok": false, "status": "bad_data"}

	var ev_seq: int = int(evt.get("seq", 0))
	var ev_ts: int = int(evt.get("ts", 0))
	var ev_node: String = _extract_node_tag(tags)
	if ev_seq > _seq:
		_seq = ev_seq

	if ev_type == "structure_placed" or ev_type == "structure_discovered":
		var pid: String = str(data.get("placement_id", ""))
		var tid: String = str(data.get("template_id", ""))
		if pid.is_empty() or get_template(tid).is_empty():
			return {"ok": false, "status": "invalid_placement"}
		if data.get("has_boss", false) != false:
			return {"ok": false, "status": "boss_rejected"}

		if _placements.has(pid):
			if not _lww_wins(ev_seq, ev_ts, ev_node, eid, _placements[pid]):
				_mark_applied(eid)
				return {"ok": true, "status": "stale_ignored"}

		var rec: Dictionary = data.duplicate(true)
		rec["has_boss"] = false
		if ev_type == "structure_discovered":
			rec["discovered"] = true
		rec["_fed_seq"] = ev_seq
		rec["_fed_ts"] = ev_ts
		rec["_fed_node"] = ev_node
		rec["_fed_event_id"] = eid
		_placements[pid] = rec
		_mark_applied(eid)
		_last_event_id = eid
		return {"ok": true, "status": "applied", "placement_id": pid}

	_mark_applied(eid)
	return {"ok": true, "status": "ignored_type"}


func export_federation_events() -> Array:
	var events: Array = []
	var prev_id: String = ""
	var keys: Array = _placements.keys()
	keys.sort()
	for k in keys:
		var rec: Dictionary = _placements[k]
		var clean_data: Dictionary = {}
		for dk in rec.keys():
			if not str(dk).begins_with("_fed_"):
				var v = rec[dk]
				clean_data[dk] = v.duplicate(true) if (v is Dictionary or v is Array) else v
		var eid: String = str(rec.get("_fed_event_id", "%s:%s:%d" % [node_id, str(k), int(rec.get("_fed_seq", 0))]))
		events.append({
			"kind": FED_KIND,
			"tags": [
				["d", FED_D_TAG],
				["t", FED_TOPIC_TAG],
				["node", str(rec.get("_fed_node", node_id))],
			],
			"event_id": eid,
			"seq": int(rec.get("_fed_seq", 0)),
			"instance": instance_id,
			"ts": int(rec.get("_fed_ts", 0)),
			"type": "structure_discovered" if bool(rec.get("discovered", false)) else "structure_placed",
			"prev": prev_id,
			"data": clean_data,
		})
		prev_id = eid
	return events


func import_federation_batch(events: Array) -> Dictionary:
	var applied: int = 0
	var duplicates: int = 0
	var stale: int = 0
	var errors: int = 0
	for evt in events:
		if not (evt is Dictionary):
			errors += 1
			continue
		var res: Dictionary = import_federation_event(evt)
		if not bool(res.get("ok", false)):
			errors += 1
		else:
			var st: String = str(res.get("status", ""))
			if st == "applied":
				applied += 1
			elif st == "duplicate":
				duplicates += 1
			elif st == "stale_ignored":
				stale += 1
	return {
		"applied": applied,
		"duplicates": duplicates,
		"stale": stale,
		"errors": errors,
	}


func to_dict() -> Dictionary:
	return {
		"pack_id": PACK_ID,
		"pack_version": PACK_VERSION,
		"node_id": node_id,
		"instance_id": instance_id,
		"seq": _seq,
		"last_event_id": _last_event_id,
		"director_autorun": _director_autorun,
		"placements": _placements.duplicate(true),
		"applied_order": _applied_order.duplicate(true),
	}


static func from_dict(d: Dictionary):
	var _script = load("res://scripts/structure_pack_2.gd")
	var inst = _script.new()
	inst.node_id = str(d.get("node_id", DEFAULT_NODE_ID))
	inst.instance_id = str(d.get("instance_id", "sp2_default"))
	inst._seq = int(d.get("seq", 0))
	inst._last_event_id = str(d.get("last_event_id", ""))
	inst._director_autorun = bool(d.get("director_autorun", DIRECTOR_AUTORUN_DEFAULT))
	var pl = d.get("placements", {})
	if pl is Dictionary:
		inst._placements = pl.duplicate(true)
	var ord = d.get("applied_order", [])
	if ord is Array:
		inst._applied_order = []
		inst._applied_ids = {}
		for eid in ord:
			inst._mark_applied(str(eid))
	return inst


static func selftest() -> Array:
	# Mandatory Godot 4.8 headless fix: load() + untyped vars, never ClassName.new().
	var failures: Array = []
	var _script = load("res://scripts/structure_pack_2.gd")
	if _script == null:
		failures.append("failed to load res://scripts/structure_pack_2.gd")
		return failures

	var pack = _script.new()
	if pack._director_autorun != false:
		failures.append("director_autorun must default to false")

	# 1. Validate full template catalog (12+ templates, all has_boss: false)
	var vres = _script.validate_pack()
	if not bool(vres.get("ok", false)):
		failures.append("validate_pack failed: %s" % str(vres.get("errors", [])))
	if int(vres.get("template_count", 0)) < 12:
		failures.append("expected >= 12 templates, got %d" % int(vres.get("template_count", 0)))
	if not bool(vres.get("boss_free", false)):
		failures.append("catalog must be boss-free")

	# 2. Validator must reject has_boss: true
	var bad_tpl = _script.get_template("border_keep")
	bad_tpl["has_boss"] = true
	var bad_errs = _script.validate_template(bad_tpl)
	if bad_errs.is_empty():
		failures.append("validator failed to reject has_boss: true")

	# 3. Group counts
	if _script.list_template_ids("castle").size() < 4:
		failures.append("expected >= 4 castle templates")
	if _script.list_template_ids("ruin").size() < 4:
		failures.append("expected >= 4 ruin templates")
	if _script.list_template_ids("dungeon_room").size() < 5:
		failures.append("expected >= 5 dungeon_room templates")

	# 4. Biome filtering
	var ash_rooms = _script.templates_for_biome("ashfields", "dungeon_room")
	if ash_rooms.size() < 3:
		failures.append("expected >= 3 dungeon_room templates for ashfields")

	# 5. Rotation helper (Array and Dictionary forms)
	var rot_arr = _script.rotate_connectors(["north", "east"], 1)
	if rot_arr != ["east", "south"]:
		failures.append("rotate_connectors array mismatch: %s" % str(rot_arr))
	var rot_dict = _script.rotate_connectors({"north": ["stone_arch"]}, 2)
	if not rot_dict.has("south"):
		failures.append("rotate_connectors dict mismatch: %s" % str(rot_dict))

	# 6. Deterministic dungeon layout planning
	var plan_a = _script.plan_dungeon_layout(4242, 6, "ashfields")
	var plan_b = _script.plan_dungeon_layout(4242, 6, "ashfields")
	if int(plan_a.get("placed_count", 0)) < 4:
		failures.append("plan_dungeon_layout placed too few rooms: %d" % int(plan_a.get("placed_count", 0)))
	if str(plan_a) != str(plan_b):
		failures.append("plan_dungeon_layout is not deterministic")

	# 7. Landmark placement & min_spacing enforcement
	var lm1 = _script.plan_landmark_placement(99, 0, 0, "ashfields", "castle", [])
	if lm1.is_empty():
		failures.append("expected initial landmark placement")
	var lm_blocked = _script.plan_landmark_placement(99, 0, 0, "ashfields", "castle", [lm1])
	if not lm_blocked.is_empty():
		failures.append("expected overlapping landmark to be blocked by min_spacing")

	# 8. Serialization round-trip + Federation export/import + dedup
	var reg = pack.register_placement(lm1, 1700000001, "evt_sp2_test_1")
	if not bool(reg.get("ok", false)):
		failures.append("register_placement failed: %s" % str(reg))

	var saved = pack.to_dict()
	var restored = _script.from_dict(saved)
	var exported = restored.export_federation_events()
	if exported.size() != 1:
		failures.append("expected 1 exported fed event, got %d" % exported.size())

	var peer = _script.new()
	peer.node_id = "vanilla"
	var bres = peer.import_federation_batch(exported)
	if int(bres.get("applied", 0)) != 1:
		failures.append("expected peer to apply 1 event")
	var bres_dup = peer.import_federation_batch(exported)
	if int(bres_dup.get("duplicates", 0)) != 1:
		failures.append("expected peer dedup cursor to catch duplicate")

	return failures
