class_name SiteGen
extends RefCounted
## Site generation in infinite regions, tied to factions (adoption
## queue): villages, ruins and the roads between them, deterministic
## per (world_seed, region) on top of RegionWorldgen candidate sites.
## Nothing is stored: any region's sites regenerate identically
## forever, at any coordinate, in any visit order.
##
## Factions own territory in 4x4-region super-regions, so borders are
## coherent instead of confetti: neighbouring regions usually share a
## faction, edge regions are flagged contested. Every village carries
## its faction's government and the uniform tax rate for it
## (ArgutusSystems.TAX_RATES — Tyler's table, no leader discretion).
## Roads connect a region's village to villages in neighbouring
## regions; a road is computed canonically from its sorted endpoints,
## so both endpoint regions (and any region it crosses) derive the
## identical polyline and id — callers dedupe by id.
##
## Output is pure data (positions are world-block Vector2i; y comes
## from main.gd height_at at build time):
##   village {id, kind, name, pos, region, biome, faction, government,
##     tax_rate, contested, population, claim_radius, treasury,
##     buildings: [{kind, offset, rotation, size}], citizens:
##     [{name, job, wealth, morale}], services: [..]}
##   ruin    {id, kind, ruin_kind, name, pos, region, biome, faction
##     (claimant, "" = unclaimed), contested, danger, loot_tier,
##     guardians, rooms, blighted}
##   road    {id, kind, from_id, to_id, points: [Vector2i], width,
##     surface, toll_faction, tax_rate}
##
## Hooks for main.gd (not wired here): preload as SiteGen; when a
## region enters range call sites_for_region(seed, rx, rz, region_data)
## (pass RegionWorldgen data to avoid regenerating), stamp buildings
## into chunks, spawn citizens into EcsRtsim, register faction/village
## with ArgutusSystems, protect claim_radius like Slice 7 villages.

const RegionGen := preload("res://scripts/region_worldgen.gd")
const Systems := preload("res://scripts/argutus_systems.gd")
const Expansion := preload("res://scripts/village_expansion.gd")

const SUPER_REGION := 4 # regions per faction territory edge
const SALT_FACTION := 8201
const SALT_VILLAGE := 8202
const SALT_RUIN := 8203
const SALT_NAMES := 8204

const GOVERNMENTS := ["fascist", "monarchy", "junta", "theocracy",
	"feudal", "technocracy", "republic", "collective", "oligarchy",
	"anarchist", "warband"]
const PROFESSIONS := ["farmer", "farmer", "farmer", "smith", "miller",
	"herbalist", "hunter", "priest", "merchant", "guard", "miner",
	"fisher", "carpenter", "innkeeper"]
const BUILDING_KINDS := ["house", "house", "house", "farm", "market",
	"shrine", "well", "smithy", "inn", "house", "farm", "storehouse"]

const NAME_ONSETS := ["Ash", "Grave", "Pine", "Hollow", "Ember", "Stone",
	"Raven", "Thorn", "Mist", "Iron", "Barrow", "Fen", "Crow", "Salt",
	"Winter", "Black", "Grey", "Moss", "Dusk", "Vigil"]
const NAME_ENDINGS := ["ford", "haven", "watch", "fall", "mere", "gate",
	"holm", "stead", "wick", "fell", "moor", "reach", "spire", "hollow"]
const GIVEN_NAMES := ["Aldric", "Berta", "Casper", "Dunstan", "Elowen",
	"Fenwick", "Greta", "Hob", "Isolde", "Jory", "Kettil", "Lysa",
	"Maren", "Nils", "Odile", "Perrin", "Rowan", "Sable", "Tomas",
	"Ulric", "Vesna", "Wystan", "Yara", "Zoltan"]
const FACTION_WORDS := ["Covenant", "Dominion", "Freehold", "Compact",
	"Marches", "Banner", "Throne", "Circle", "Wardens", "Assembly"]


# ---------------------------------------------------------------------------
# Factions
# ---------------------------------------------------------------------------

static func super_region_of(region: Vector2i) -> Vector2i:
	return Vector2i(RegionGen.floor_div(region.x, SUPER_REGION),
		RegionGen.floor_div(region.y, SUPER_REGION))


## The faction holding a region: deterministic from the super-region,
## so territory is coherent across region borders.
static func faction_for(world_seed: int, region: Vector2i) -> Dictionary:
	var super_region := super_region_of(region)
	var rng := RegionGen.rng_for(world_seed, super_region, SALT_FACTION)
	var name: String = NAME_ONSETS[rng.randi_range(0, NAME_ONSETS.size() - 1)] \
		+ " " + FACTION_WORDS[rng.randi_range(0, FACTION_WORDS.size() - 1)]
	var government: String = GOVERNMENTS[
		rng.randi_range(0, GOVERNMENTS.size() - 1)]
	var capital := Vector2i(
		super_region.x * SUPER_REGION + rng.randi_range(0, SUPER_REGION - 1),
		super_region.y * SUPER_REGION + rng.randi_range(0, SUPER_REGION - 1))
	return {
		"name": name,
		"government": government,
		"tax_rate": Systems.tax_rate(government),
		"super_region": super_region,
		"capital_region": capital,
		"hue": snappedf(rng.randf(), 0.001),
	}


static func is_contested(world_seed: int, region: Vector2i) -> bool:
	var mine := str(faction_for(world_seed, region)["name"])
	for neighbor in RegionGen.neighbors(region):
		if str(faction_for(world_seed, neighbor)["name"]) != mine:
			return true
	return false


# ---------------------------------------------------------------------------
# Villages / ruins
# ---------------------------------------------------------------------------

## Cheap village placement only (no buildings/roster): the single
## source of truth sites_for_region and road building both use, so a
## neighbour's village position always matches its full site.
## Returns {} when the region has no village.
static func village_placement(world_seed: int, rx: int, rz: int,
		region_data: Dictionary = {}) -> Dictionary:
	var data := region_data
	if data.is_empty():
		data = RegionGen.generate_region(world_seed, rx, rz,
			{"facets": ["sites"]})
	var candidates: Array = data.get("candidate_sites", [])
	if candidates.is_empty():
		return {}
	var best: Dictionary = candidates[0]
	var threshold := 0.42
	match int(best["biome"]):
		RegionGen.BIOME_DESERT, RegionGen.BIOME_TUNDRA:
			threshold = 0.55 # harsh lands settle rarely
		RegionGen.BIOME_SWAMP:
			threshold = 0.60
	if rx == 0 and rz == 0:
		# Starter village near spawn, clear of the spawn clearing.
		for cand_v in candidates:
			var cand: Dictionary = cand_v
			var pos: Vector2i = cand["pos"]
			if Vector2(pos - Vector2i(8, 8)).length() > 72.0:
				return {"pos": pos, "score": float(cand["score"]),
					"biome": int(cand["biome"]), "starter": true}
		return {}
	if float(best["score"]) < threshold:
		return {}
	return {"pos": best["pos"], "score": float(best["score"]),
		"biome": int(best["biome"]), "starter": false}


static func sites_for_region(world_seed: int, rx: int, rz: int,
		region_data: Dictionary = {}) -> Array:
	var region := Vector2i(rx, rz)
	var data := region_data
	if data.is_empty():
		# Only the facets placement/ruin read; full facet pipeline
		# (apron/checksum/features beyond danger) wasted frame time
		# on every new region during streaming.
		data = RegionGen.generate_region(world_seed, rx, rz,
			{"facets": ["sites", "features"]})
	var faction := faction_for(world_seed, region)
	var contested := is_contested(world_seed, region)
	var sites: Array = []
	var placement := village_placement(world_seed, rx, rz, data)
	var village_pos := Vector2i(0, 0)
	var has_village := not placement.is_empty()
	if has_village:
		village_pos = placement["pos"]
		sites.append(_make_village(world_seed, region, placement,
			faction, contested))
	var ruin := _maybe_ruin(world_seed, region, data, faction, contested,
		village_pos, has_village)
	if not ruin.is_empty():
		sites.append(ruin)
	return sites


static func _make_village(world_seed: int, region: Vector2i,
		placement: Dictionary, faction: Dictionary,
		contested: bool) -> Dictionary:
	var rng := RegionGen.rng_for(world_seed, region, SALT_VILLAGE)
	var score := float(placement["score"])
	var population := clampi(6 + int(score * 22.0)
		+ rng.randi_range(0, 4), 6, 32)
	var claim_radius := 40 + population # blocks
	# Buildings on a jittered ring/grid around the centre: unique
	# cells, all inside the claim, market/shrine/well near the middle.
	var building_count := clampi(4 + population / 2, 5, 16)
	var cells: Array = []
	for gz in range(-3, 4):
		for gx in range(-3, 4):
			if gx != 0 or gz != 0:
				cells.append(Vector2i(gx, gz))
	_shuffle(cells, rng)
	cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.length_squared() < b.length_squared())
	var buildings: Array = []
	# Building types follow the faction government's town-planner
	# priority (village_expansion.gd, mirroring the plugins):
	# theocracy raises temple early, warband barracks, oligarchy
	# market, anarchist no monument.
	var plan: Array = Expansion.build_plan(
		str(faction["government"]), building_count)
	for i in mini(building_count, cells.size()):
		var cell: Vector2i = cells[i]
		var kind: String = str(plan[i])
		buildings.append({
			"kind": kind,
			"offset": Vector2i(cell.x * 12 + rng.randi_range(-2, 2),
				cell.y * 12 + rng.randi_range(-2, 2)),
			"rotation": rng.randi_range(0, 3),
			"size": Vector2i(rng.randi_range(5, 8),
				rng.randi_range(5, 8)),
		})
	var name_rng := RegionGen.rng_for(world_seed, region, SALT_NAMES)
	var citizens: Array = []
	for i in population:
		citizens.append({
			"name": GIVEN_NAMES[name_rng.randi_range(
				0, GIVEN_NAMES.size() - 1)],
			"job": PROFESSIONS[name_rng.randi_range(
				0, PROFESSIONS.size() - 1)],
			"wealth": name_rng.randi_range(5, 120),
			"morale": name_rng.randi_range(35, 80),
		})
	var services: Array = ["trade", "rest"]
	for building_v in buildings:
		match str((building_v as Dictionary)["kind"]):
			"shrine":
				if not services.has("shrine"):
					services.append("shrine")
			"smithy":
				if not services.has("smith"):
					services.append("smith")
			"inn":
				if not services.has("inn"):
					services.append("inn")
	return {
		"id": "village:%d,%d" % [region.x, region.y],
		"kind": "village",
		"name": _place_name(name_rng),
		"pos": placement["pos"],
		"region": region,
		"biome": int(placement["biome"]),
		"biome_name": RegionGen.BIOME_NAMES[int(placement["biome"])],
		"faction": faction["name"],
		"government": faction["government"],
		"tax_rate": faction["tax_rate"],
		"contested": contested,
		"starter": bool(placement.get("starter", false)),
		"population": population,
		"claim_radius": claim_radius,
		"treasury": 200 + population * 25,
		"buildings": buildings,
		"citizens": citizens,
		"services": services,
		"style_name": str(Expansion.style_for(
			str(faction["government"]))["style_name"]),
		"palette": Expansion.style_for(
			str(faction["government"]))["palette"],
		"growth_stage": Expansion.STAGES[
			Expansion.stage_for_population(population)]["name"],
		"housing_capacity": Expansion.housing_capacity(buildings),
	}


static func _maybe_ruin(world_seed: int, region: Vector2i,
		data: Dictionary, faction: Dictionary, contested: bool,
		village_pos: Vector2i, has_village: bool) -> Dictionary:
	var rng := RegionGen.rng_for(world_seed, region, SALT_RUIN)
	if rng.randf() > 0.45:
		return {}
	# Ruins favour poor/harsh candidates away from any village.
	var candidates: Array = data.get("candidate_sites", [])
	var chosen: Dictionary = {}
	for i in range(candidates.size() - 1, -1, -1):
		var cand: Dictionary = candidates[i]
		var pos: Vector2i = cand["pos"]
		if has_village and Vector2(pos - village_pos).length() < 96.0:
			continue
		chosen = cand
		break
	if chosen.is_empty():
		return {}
	var danger := float((data.get("features", {}) as Dictionary).get(
		"danger", 0.5))
	var ruin_kinds := ["watchtower", "temple", "fort", "manor", "barrow"]
	var ruin_kind: String = ruin_kinds[rng.randi_range(0, ruin_kinds.size() - 1)]
	var claimed := rng.randf() < 0.5
	return {
		"id": "ruin:%d,%d" % [region.x, region.y],
		"kind": "ruin",
		"ruin_kind": ruin_kind,
		"name": "Ruined " + _place_name(rng),
		"pos": chosen["pos"],
		"region": region,
		"biome": int(chosen["biome"]),
		"biome_name": RegionGen.BIOME_NAMES[int(chosen["biome"])],
		"faction": faction["name"] if claimed else "",
		"government": faction["government"] if claimed else "",
		"tax_rate": faction["tax_rate"] if claimed else 0,
		"contested": contested or not claimed,
		"danger": snappedf(danger, 0.001),
		"loot_tier": clampi(1 + int(danger * 4.0), 1, 5),
		"guardians": rng.randi_range(2, 4 + int(danger * 6.0)),
		"rooms": rng.randi_range(3, 9),
		"blighted": rng.randf() < float(
			(data.get("features", {}) as Dictionary).get(
				"blight_susceptibility", 0.0)),
	}


static func _place_name(rng: RandomNumberGenerator) -> String:
	return NAME_ONSETS[rng.randi_range(0, NAME_ONSETS.size() - 1)] \
		+ NAME_ENDINGS[rng.randi_range(0, NAME_ENDINGS.size() - 1)]


static func _shuffle(items: Array, rng: RandomNumberGenerator) -> void:
	for i in range(items.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp: Variant = items[i]
		items[i] = items[j]
		items[j] = tmp


# ---------------------------------------------------------------------------
# Roads
# ---------------------------------------------------------------------------

## Roads from this region's village to villages in neighbouring
## regions. Both endpoint regions derive the same road dict (same id,
## same points); dedupe by id when merging regions.
static func roads_for_region(world_seed: int, rx: int, rz: int) -> Array:
	var region := Vector2i(rx, rz)
	var mine := village_placement(world_seed, rx, rz)
	if mine.is_empty():
		return []
	var roads: Array = []
	for neighbor in RegionGen.neighbors(region):
		var theirs := village_placement(world_seed, neighbor.x, neighbor.y)
		if theirs.is_empty():
			continue
		roads.append(make_road(world_seed,
			"village:%d,%d" % [region.x, region.y], mine["pos"],
			"village:%d,%d" % [neighbor.x, neighbor.y], theirs["pos"]))
	roads.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["id"]) < str(b["id"]))
	return roads


## Canonical road between two villages: endpoint order normalized, so
## make_road(seed, A, pa, B, pb) == make_road(seed, B, pb, A, pa).
static func make_road(world_seed: int, id_a: String, pos_a: Vector2i,
		id_b: String, pos_b: Vector2i) -> Dictionary:
	var from_id := id_a
	var to_id := id_b
	var from_pos := pos_a
	var to_pos := pos_b
	if id_b < id_a:
		from_id = id_b
		to_id = id_a
		from_pos = pos_b
		to_pos = pos_a
	var rng := _pair_rng(world_seed, from_pos, to_pos)
	var mid := (from_pos + to_pos) / 2
	var span := Vector2(to_pos - from_pos)
	var perpendicular := Vector2(-span.y, span.x).normalized()
	var bend := perpendicular * rng.randf_range(-0.18, 0.18) * span.length()
	var control := Vector2(mid) + bend
	var points: Array = []
	var segments := 12
	for i in range(segments + 1):
		var t := float(i) / float(segments)
		var p := Vector2(from_pos) * (1.0 - t) * (1.0 - t) \
			+ control * 2.0 * (1.0 - t) * t \
			+ Vector2(to_pos) * t * t
		points.append(Vector2i(roundi(p.x), roundi(p.y)))
	var mid_region := RegionGen.region_of(mid.x, mid.y)
	var toll := faction_for(world_seed, mid_region)
	var mid_biome := RegionGen.biome_at(world_seed, mid.x, mid.y)
	return {
		"id": "road:%s|%s" % [from_id, to_id],
		"kind": "road",
		"from_id": from_id,
		"to_id": to_id,
		"points": points,
		"width": 3,
		"surface": "gravel" if mid_biome == RegionGen.BIOME_SWAMP \
			else "dirt_path",
		"toll_faction": toll["name"],
		"tax_rate": toll["tax_rate"],
		"length": int(span.length()),
	}


static func _pair_rng(world_seed: int, a: Vector2i,
		b: Vector2i) -> RandomNumberGenerator:
	var h: int = world_seed ^ (a.x * 6364136223846793005) \
		^ (a.y * 1442695040888963407) ^ (b.x * 2862933555777941757) \
		^ (b.y * 2685821657736338717) ^ (8205 * 40503)
	h = h * 6364136223846793005
	h = h ^ ((h >> 32) & 4294967295)
	var rng := RandomNumberGenerator.new()
	rng.seed = h
	return rng


## Stable checksum over a site/road set (determinism + sync checks).
static func sites_checksum(sites: Array, roads: Array = []) -> int:
	var parts: Array = []
	for site_v in sites:
		var site: Dictionary = site_v
		parts.append("%s %s %s pop=%d" % [str(site["id"]),
			str(site["name"]), str(site["pos"]),
			int(site.get("population", 0))])
	for road_v in roads:
		var road: Dictionary = road_v
		parts.append("%s pts=%d" % [str(road["id"]),
			(road["points"] as Array).size()])
	parts.sort()
	var text := "\n".join(parts)
	var h: int = -3750763034362895579
	for i in text.length():
		h = h ^ text.unicode_at(i)
		h = h * 1099511628211
	return h


# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Building stamping into chunk data (Lane B live wiring).
# main.stamp_region_sites gathers sites from neighbour regions and
# calls this per chunk; height_fn(x, z) -> surface y anchors each
# building (same anchor main used inline before). Deterministic:
# same sites + heights = same blocks on every client. Player edits
# overlay afterwards in main, so stamps never overwrite builds.
# Block ids mirror main.gd / world_content2.gd.
# ---------------------------------------------------------------------------
const B_AIR := 0
const B_LOG := 4
const B_PLANKS := 7
const B_COBBLE := 9
const B_CHEST := 73
const B_STONE_BRICKS := 74
const B_MOSSY_BRICKS := 75
const B_GLASS := 76
const B_LANTERN := 77
const B_DARK_PLANKS := 78
const B_BED := 81
const B_BOOKSHELF := 82
const B_FENCE := 83

static func _stamp_cell(data: PackedByteArray, cx: int, cz: int,
		wx: int, y: int, wz: int, block: int, height: int) -> int:
	var lx := wx - cx * 16
	var lz := wz - cz * 16
	if lx < 0 or lx >= 16 or lz < 0 or lz >= 16 \
			or y < 1 or y >= height:
		return 0
	data[(y * 16 + lz) * 16 + lx] = block
	return 1

## Stamp all buildings/ruins from `sites` overlapping chunk
## (cx, cz). Returns blocks written in this chunk.
static func stamp_sites_into_chunk(data: PackedByteArray,
		cx: int, cz: int, sites: Array, height_fn: Callable,
		height: int = 64) -> int:
	var stamped := 0
	for site in sites:
		var center: Vector2i = site.get("pos", Vector2i.ZERO)
		# Government building style (village_expansion.gd): palette
		# and heights differ per faction government.
		var style: Dictionary = Expansion.style_for(
			str(site.get("government", "anarchist")))
		var palette: Dictionary = site.get("palette", style["palette"])
		var wall_block := int(palette.get("wall", B_PLANKS))
		var roof_block := int(palette.get("roof", B_DARK_PLANKS))
		var trim_block := int(palette.get("trim", B_LOG))
		var floor_block := int(palette.get("floor", B_PLANKS))
		var wall_h := int(style.get("wall_height", 3))
		var roof_h := int(style.get("roof_height", 1))
		var buildings: Array = site.get("buildings", [])
		var ruin := buildings.is_empty()
		if ruin: # ruin: one broken hall
			buildings = [{"kind": "ruin", "offset": Vector2i(-4, -4),
				"size": Vector2i(9, 9)}]
		for building in buildings:
			var off: Vector2i = building.get("offset", Vector2i.ZERO)
			var size: Vector2i = building.get("size", Vector2i(5, 5))
			var kind := str(building.get("kind", "house"))
			var bx := center.x + off.x
			var bz := center.y + off.y
			# Whole-building reject before per-cell work.
			if bx + size.x <= cx * 16 or bx > cx * 16 + 15 \
					or bz + size.y <= cz * 16 or bz > cz * 16 + 15:
				continue
			var ground := int(height_fn.call(
				bx + size.x / 2, bz + size.y / 2))
			for dx in size.x:
				for dz in size.y:
					var wx := bx + dx
					var wz := bz + dz
					var wall := dx == 0 or dz == 0 \
						or dx == size.x - 1 or dz == size.y - 1
					var corner := (dx == 0 or dx == size.x - 1) \
						and (dz == 0 or dz == size.y - 1)
					var door := dz == 0 and dx == size.x / 2
					# Foundation + floor: no floating on slopes.
					stamped += _stamp_cell(data, cx, cz, wx,
						ground - 1, wz, B_COBBLE, height)
					stamped += _stamp_cell(data, cx, cz, wx,
						ground, wz,
						B_MOSSY_BRICKS if ruin else floor_block, height)
					if ruin:
						# Broken walls: height by position hash,
						# mossy/stone mix, no roof, rubble inside.
						var h := 1 + int(hash2(wx, wz, 9101) * 3.0)
						if wall:
							for dy in range(1, h + 1):
								stamped += _stamp_cell(data, cx, cz,
									wx, ground + dy, wz,
									B_MOSSY_BRICKS
										if hash2(wx, wz, 9102) < 0.5
										else B_STONE_BRICKS, height)
						elif hash2(wx, wz, 9103) < 0.12:
							stamped += _stamp_cell(data, cx, cz, wx,
								ground + 1, wz, B_COBBLE, height)
						continue
					for dy in range(1, wall_h + roof_h + 1):
						var block := B_AIR
						if dy > wall_h:
							# Roof: full slab, then inset ridge course
							# for tall-roofed styles.
							if dy == wall_h + 1 or (dx > 0 and dz > 0
									and dx < size.x - 1
									and dz < size.y - 1):
								block = roof_block
						elif wall:
							if door and dy <= 2:
								block = B_AIR # doorway
							elif dy == 2 and not corner \
									and (dx + dz) % 2 == 0:
								block = B_GLASS # windows
							elif corner:
								block = trim_block
							else:
								block = wall_block
						stamped += _stamp_cell(data, cx, cz, wx,
							ground + dy, wz, block, height)
					# Furnishing by building kind (deterministic
					# corner/edge cells, interior only).
					if not wall and size.x >= 5 and size.y >= 5:
						var furn := B_AIR
						if dx == 1 and dz == 1:
							furn = B_LANTERN
						elif dx == size.x - 2 and dz == 1:
							match kind:
								"market", "smithy", "storehouse", \
										"farm", "mill", "guild_hall":
									furn = B_CHEST
								"temple", "library", "shrine", "cathedral", "healer":
									furn = B_BOOKSHELF
								"house", "inn", "barracks", "keep", "apartments":
									furn = B_BED
								_:
									furn = B_CHEST
						elif kind == "farm" and dz == size.y - 2 \
								and dx % 2 == 1:
							furn = B_FENCE
						if furn != B_AIR:
							stamped += _stamp_cell(data, cx, cz, wx,
								ground + 1, wz, furn, height)
	return stamped

## Small deterministic hash for ruin variation (mirrors the
## value-noise hash family used across worldgen).
static func hash2(x: int, z: int, salt: int) -> float:
	var h := (x * 374761393 + z * 668265263 + salt * 2246822519) \
		& 0xFFFFFFFF
	h = (h ^ (h >> 13)) * 1274126177 & 0xFFFFFFFF
	return float(h & 0xFFFFFF) / float(0x1000000)

static func selftest() -> Array:
	var failures: Array = []
	for expansion_failure in Expansion.selftest():
		failures.append("village expansion: " + str(expansion_failure))
	var seed_value := 20261218

	# Determinism, incl. far/infinite coordinates.
	var a := sites_for_region(seed_value, 2, -1)
	var b := sites_for_region(seed_value, 2, -1)
	if sites_checksum(a) != sites_checksum(b) or str(a) != str(b):
		failures.append("sites deterministic")
	var far_a := sites_for_region(seed_value, 1000000, -1000000)
	var far_b := sites_for_region(seed_value, 1000000, -1000000)
	if sites_checksum(far_a) != sites_checksum(far_b):
		failures.append("far region sites deterministic")

	# Starter village guaranteed in the spawn region, off the clearing.
	var spawn_sites := sites_for_region(seed_value, 0, 0)
	var starter: Dictionary = {}
	for site_v in spawn_sites:
		if str((site_v as Dictionary)["kind"]) == "village":
			starter = site_v
	if starter.is_empty() or not bool(starter.get("starter", false)):
		failures.append("starter village in spawn region")
	elif Vector2((starter["pos"] as Vector2i) - Vector2i(8, 8)).length() \
			<= 72.0:
		failures.append("starter village clear of spawn")

	# Faction coherence: same super-region, same faction; government
	# and tax always from Tyler's table.
	var f1 := faction_for(seed_value, Vector2i(0, 0))
	var f2 := faction_for(seed_value, Vector2i(3, 3))
	if str(f1["name"]) != str(f2["name"]):
		failures.append("faction coherent within super-region")
	if not GOVERNMENTS.has(str(f1["government"])):
		failures.append("government from the eleven")
	if int(f1["tax_rate"]) != Systems.tax_rate(str(f1["government"])):
		failures.append("tax rate matches ArgutusSystems table")

	# Village structure over a sample of regions: buildings inside
	# the claim, no overlapping cells, roster == population, ids
	# unique, density sane (villages exist but not everywhere).
	var village_count := 0
	var ruin_count := 0
	var region_count := 0
	var seen_ids: Dictionary = {}
	var sites_cache: Dictionary = {}
	for rz in range(-2, 3):
		for rx in range(-2, 3):
			region_count += 1
			var region_sites := sites_for_region(seed_value, rx, rz)
			sites_cache["%d,%d" % [rx, rz]] = region_sites
			for site_v in region_sites:
				var site: Dictionary = site_v
				if seen_ids.has(str(site["id"])):
					failures.append("site ids unique")
				seen_ids[str(site["id"])] = true
				if RegionGen.region_of((site["pos"] as Vector2i).x,
						(site["pos"] as Vector2i).y) != Vector2i(rx, rz):
					failures.append("site pos inside home region")
				if str(site["kind"]) == "village":
					village_count += 1
					if (site["citizens"] as Array).size() \
							!= int(site["population"]):
						failures.append("roster matches population")
					var offsets: Dictionary = {}
					for building_v in site["buildings"]:
						var building: Dictionary = building_v
						var offset: Vector2i = building["offset"]
						if Vector2(offset).length() \
								> float(site["claim_radius"]):
							failures.append("building inside claim")
						var cell := "%d,%d" % [roundi(offset.x / 12.0),
							roundi(offset.y / 12.0)]
						if offsets.has(cell):
							failures.append("buildings do not overlap")
						offsets[cell] = true
					if int(site["tax_rate"]) != Systems.tax_rate(
							str(site["government"])):
						failures.append("village tax uniform by government")
					if str(site.get("style_name", "")) != str(
							Expansion.style_for(
								str(site["government"]))["style_name"]):
						failures.append("village style matches government")
					if int(site.get("housing_capacity", 0)) <= 0:
						failures.append("village has housing capacity")
				elif str(site["kind"]) == "ruin":
					ruin_count += 1
					if int(site["loot_tier"]) < 1 \
							or int(site["loot_tier"]) > 5 \
							or int(site["guardians"]) < 1:
						failures.append("ruin fields sane")
	if village_count == 0:
		failures.append("villages exist in sample")
	if village_count >= region_count:
		failures.append("villages not in every region (density)")
	if ruin_count == 0:
		failures.append("ruins exist in sample")

	# Road canonicality: A->B equals B->A, endpoints exact.
	var road_ab := make_road(seed_value, "village:0,0", Vector2i(100, 100),
		"village:1,0", Vector2i(700, 180))
	var road_ba := make_road(seed_value, "village:1,0", Vector2i(700, 180),
		"village:0,0", Vector2i(100, 100))
	if str(road_ab) != str(road_ba):
		failures.append("road canonical both directions")
	var road_points: Array = road_ab["points"]
	if road_points[0] != Vector2i(100, 100) \
			or road_points[road_points.size() - 1] != Vector2i(700, 180):
		failures.append("road endpoints exact")

	# Road symmetry across regions: a road listed from one endpoint
	# region appears identically from the other. (Find a connected
	# pair in the sample; absence is itself a failure to report.)
	var found_pair := false
	var roads_cache: Dictionary = {}
	for rz in range(-1, 2):
		for rx in range(-1, 2):
			var region_roads := roads_for_region(seed_value, rx, rz)
			roads_cache["%d,%d" % [rx, rz]] = region_roads
			for road_v in region_roads:
				var road: Dictionary = road_v
				var other_id := str(road["to_id"]) \
					if str(road["from_id"]) == "village:%d,%d" % [rx, rz] \
					else str(road["from_id"])
				var parts := other_id.trim_prefix("village:").split(",")
				var other_key := "%s,%s" % [parts[0], parts[1]]
				if not roads_cache.has(other_key):
					roads_cache[other_key] = roads_for_region(
						seed_value, int(parts[0]), int(parts[1]))
				var other_roads: Array = roads_cache[other_key]
				var mirrored := false
				for other_v in other_roads:
					if str((other_v as Dictionary)["id"]) \
							== str(road["id"]) \
							and str(other_v) == str(road):
						mirrored = true
				if not mirrored:
					failures.append("road mirrored from other region")
				found_pair = true
	if not found_pair:
		failures.append("sample contains at least one road")

	# Placement consistency: cheap placement == full village pos.
	for rz in range(-1, 2):
		for rx in range(-1, 2):
			var placement := village_placement(seed_value, rx, rz)
			var full: Dictionary = {}
			for site_v in sites_cache["%d,%d" % [rx, rz]]:
				if str((site_v as Dictionary)["kind"]) == "village":
					full = site_v
			if placement.is_empty() != full.is_empty():
				failures.append("placement/full village agreement")
			elif not placement.is_empty() \
					and placement["pos"] != full["pos"]:
				failures.append("placement pos matches village pos")

	# Building stamping: synthetic village + ruin across a chunk
	# border — door gap, roof, furnishing, determinism, bedrock.
	var flat := func(_x: int, _z: int) -> int: return 24
	var test_sites := [
		{"kind": "village", "pos": Vector2i(16, 16), "buildings": [
			{"kind": "house", "offset": Vector2i(-3, -3),
				"size": Vector2i(7, 7)},
			{"kind": "market", "offset": Vector2i(6, -3),
				"size": Vector2i(7, 7)}]},
		{"kind": "ruin", "pos": Vector2i(48, 16), "buildings": []},
	]
	var total := 0
	var saw_bed := false
	var saw_chest := false
	var saw_glass := false
	for tcx in range(0, 5):
		for tcz in range(0, 2):
			var chunk := PackedByteArray()
			chunk.resize(64 * 256)
			for i in range(256):
				chunk[i] = 24 # bedrock
			total += stamp_sites_into_chunk(chunk, tcx, tcz, test_sites, flat)
			if B_BED in chunk:
				saw_bed = true
			if B_CHEST in chunk:
				saw_chest = true
			if B_GLASS in chunk:
				saw_glass = true
			for i in range(256):
				if chunk[i] != 24:
					failures.append("site stamp ate bedrock")
					break
			var again := PackedByteArray()
			again.resize(64 * 256)
			for i in range(256):
				again[i] = 24
			stamp_sites_into_chunk(again, tcx, tcz, test_sites, flat)
			if again != chunk:
				failures.append("site stamp nondeterministic")
	if total < 400 or not saw_bed or not saw_chest or not saw_glass:
		failures.append("site stamp incomplete: total=%d bed=%s "
			% [total, saw_bed] + "chest=%s glass=%s" % [saw_chest, saw_glass])
	# Doorway: house center-south wall cell is air at ground+1.
	var door_chunk := PackedByteArray()
	door_chunk.resize(64 * 256)
	stamp_sites_into_chunk(door_chunk, 1, 0, test_sites, flat)
	# House bx=13,bz=13,size 7: door at wx=16,wz=13 -> chunk (1,0)
	# local (0,13), y=25.
	if door_chunk[(25 * 16 + 13) * 16 + 0] != B_AIR:
		failures.append("site stamp doorway blocked")
	# Far chunk: no sites overlap, nothing stamped.
	var far_chunk := PackedByteArray()
	far_chunk.resize(64 * 256)
	if stamp_sites_into_chunk(far_chunk, 100, 100, test_sites, flat) != 0:
		failures.append("site stamp leaked into far chunk")

	return failures
