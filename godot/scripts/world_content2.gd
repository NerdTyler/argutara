extends RefCounted

# World content lane 2 (v0.23.0): seasons visual cycle, underground
# biomes, structure depth (stronghold/mineshaft/monument/buried
# treasure), command blocks + functions, custom dimension registry,
# relay music discs, armor trims/cosmetics.
#
# Pure data + logic + state; main.gd hooks commands/selftest/render
# only (see handle_command + the hook list in the lane report).
# Nothing here draws, stamps blocks into the live world, or plays
# audio: structures return blueprints ({Vector3i: block_id} + chests
# + spawners) for main to stamp through its own set_block/edits path,
# seasons return tints/params for main's environment/materials, discs
# return relay references for main/server_media to fetch by hash.
# Original names/mechanics; genre-standard behavior references only.
# Block/item ids mirror main.gd's tables (HEIGHT=64, SEA_LEVEL=23).

const WORLD_HEIGHT := 64
const SEA_LEVEL := 23

# Block ids used below (mirror main.gd; do not renumber here).
const B_AIR := 0
const B_GRASS := 1
const B_DIRT := 2
const B_STONE := 3
const B_LOG := 4
const B_LEAVES := 5
const B_SAND := 6
const B_PLANKS := 7
const B_EMBER := 8
const B_COBBLE := 9
const B_SNOW := 12
const B_MUD := 13
const B_GRAVEL := 15
const B_DARK_LOG := 16
const B_THORNBUSH := 18
const B_COAL_ORE := 19
const B_GOLD_ORE := 22
const B_STARGLASS_ORE := 23
const B_BEDROCK := 24
const B_FROSTSTONE := 25
const B_ASHSTONE := 26
const B_MOSSSTONE := 27
const B_GRAVESLATE := 28
const B_CHEST := 73
const B_STONE_BRICKS := 74
const B_MOSSY_BRICKS := 75
const B_GLASS := 76
const B_LANTERN := 77
const B_DARK_PLANKS := 78
const B_SPAWNER := 80
const B_BOOKSHELF := 82
const B_FENCE := 83
const B_WATER := 95
const B_KELP := 98
const B_CORAL := 99

# Item ids used in loot (mirror main.gd).
const I_STICK := 100
const I_APPLE := 105
const I_COAL := 107
const I_STARGLASS := 111
const I_BREAD := 260
const I_BONE := 274
const I_COPPER_INGOT := 300
const I_IRON_INGOT := 301
const I_GOLD_INGOT := 302
const I_COIN := 310
const I_BROOD_EYE := 321
const I_GEAR := 330
const I_CIRCUIT := 331

## Deterministic hash mirroring main.gd hash2's mixing, seed explicit
## so this module stays pure (main passes world_seed).
static func hash2(seed_value: int, x: int, z: int, salt: int) -> float:
	var h: int = seed_value ^ (x * 6364136223846793005) \
		^ (z * 1442695040888963407) ^ (salt * 2685821657736338717)
	h = h * 6364136223846793005
	h = h ^ ((h >> 29) & 34359738367)
	h = h * 1442695040888963407
	h = h ^ ((h >> 32) & 4294967295)
	return float(h & 16777215) / 16777216.0

static func value_noise(seed_value: int, x: int, z: int,
		scale: float, salt: int) -> float:
	var gx := float(x) / scale
	var gz := float(z) / scale
	var xi := floori(gx)
	var zi := floori(gz)
	var xf := gx - float(xi)
	var zf := gz - float(zi)
	var u := xf * xf * (3.0 - 2.0 * xf)
	var v := zf * zf * (3.0 - 2.0 * zf)
	var a := hash2(seed_value, xi, zi, salt)
	var b := hash2(seed_value, xi + 1, zi, salt)
	var c := hash2(seed_value, xi, zi + 1, salt)
	var d := hash2(seed_value, xi + 1, zi + 1, salt)
	return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v

# ---------------------------------------------------------------------------
# 1. Seasons visual cycle. Extras.season_for_day already rules the
# calendar: 7 days per season, Spring first. This layer turns a
# fractional day into render params (tints lerped across the season
# boundary so foliage/sky never pop) + gameplay scalars main may
# apply (crop growth, water freezing, precip kind). It does not
# touch materials itself.
# ---------------------------------------------------------------------------
const SEASON_DAYS := 7.0 # must stay in step with extras.gd
const SEASONS := ["Spring", "Summer", "Autumn", "Winter"]
const SEASON_VISUALS := {
	"Spring": {
		"foliage": Color(0.45, 0.85, 0.40), "grass": Color(0.50, 0.90, 0.45),
		"sky": Color(0.55, 0.75, 0.95), "fog": Color(0.70, 0.82, 0.85),
		"sun": Color(1.00, 0.97, 0.88), "daylight": 0.55,
		"temp_offset": 0.05, "particles": "petals",
		"crop_growth": 1.25, "freeze_water": false, "snow_cover": 0.0,
		"leaf_fall": 0.1, "precip": "rain",
	},
	"Summer": {
		"foliage": Color(0.25, 0.70, 0.28), "grass": Color(0.35, 0.78, 0.32),
		"sky": Color(0.40, 0.70, 1.00), "fog": Color(0.65, 0.78, 0.88),
		"sun": Color(1.00, 0.99, 0.92), "daylight": 0.65,
		"temp_offset": 0.20, "particles": "pollen",
		"crop_growth": 1.10, "freeze_water": false, "snow_cover": 0.0,
		"leaf_fall": 0.0, "precip": "rain",
	},
	"Autumn": {
		"foliage": Color(0.90, 0.50, 0.18), "grass": Color(0.72, 0.62, 0.30),
		"sky": Color(0.62, 0.68, 0.85), "fog": Color(0.78, 0.70, 0.60),
		"sun": Color(1.00, 0.85, 0.65), "daylight": 0.50,
		"temp_offset": -0.05, "particles": "falling_leaves",
		"crop_growth": 0.85, "freeze_water": false, "snow_cover": 0.0,
		"leaf_fall": 1.0, "precip": "rain",
	},
	"Winter": {
		"foliage": Color(0.55, 0.62, 0.60), "grass": Color(0.82, 0.86, 0.88),
		"sky": Color(0.70, 0.78, 0.90), "fog": Color(0.85, 0.88, 0.92),
		"sun": Color(0.92, 0.94, 1.00), "daylight": 0.38,
		"temp_offset": -0.25, "particles": "snow_motes",
		"crop_growth": 0.45, "freeze_water": true, "snow_cover": 1.0,
		"leaf_fall": 0.0, "precip": "snow",
	},
}
# Biomes that ignore or damp the cycle (keys match content_systems
# BIOME_AMBIENCE + main.content_biome_key()).
const SEASON_DAMPING := {
	"desert": 0.15, "snow": 0.35, "emberdeep": 0.0, "hollow": 0.0,
	"ocean": 0.6, "swamp": 0.8, "pine_forest": 1.0, "plains": 1.0,
}

static func season_index(day_float: float) -> int:
	var cycle := fposmod(day_float, SEASON_DAYS * 4.0)
	return int(cycle / SEASON_DAYS) % 4

## Full visual state for a fractional day. `blend` is 0..1 toward the
## next season across the last 20% of the season, so main can lerp
## material albedos / fog / sun color smoothly.
static func season_visual(day_float: float, biome_key: String = "plains") -> Dictionary:
	var cycle := fposmod(day_float, SEASON_DAYS * 4.0)
	var idx := int(cycle / SEASON_DAYS) % 4
	var progress := fposmod(cycle, SEASON_DAYS) / SEASON_DAYS
	var blend := clampf((progress - 0.8) / 0.2, 0.0, 1.0)
	var cur: Dictionary = SEASON_VISUALS[SEASONS[idx]]
	var nxt: Dictionary = SEASON_VISUALS[SEASONS[(idx + 1) % 4]]
	var damp := float(SEASON_DAMPING.get(biome_key, 1.0))
	var out := {
		"season": SEASONS[idx], "index": idx, "progress": progress,
		"next_season": SEASONS[(idx + 1) % 4], "blend": blend,
		"biome": biome_key, "damping": damp,
		"particles": str(cur["particles"]) if damp > 0.05 else "none",
		"precip": str(cur["precip"]),
		"freeze_water": bool(cur["freeze_water"]) and damp > 0.3,
	}
	for key in ["foliage", "grass", "sky", "fog", "sun"]:
		var mixed: Color = (cur[key] as Color).lerp(nxt[key], blend)
		# Damped biomes keep their own look: pull tints toward white
		# (no tint) so main can multiply unconditionally.
		out[key] = Color.WHITE.lerp(mixed, damp)
	for key in ["daylight", "temp_offset", "crop_growth",
			"snow_cover", "leaf_fall"]:
		var neutral := 1.0 if key == "crop_growth" else 0.0
		if key == "daylight":
			neutral = 0.5
		out[key] = lerpf(neutral,
			lerpf(float(cur[key]), float(nxt[key]), blend), damp)
	return out

## Precip kind after season + biome temperature: winter rain falls
## as snow in temperate biomes, summer snow only in the tundra.
static func season_precip(day_float: float, biome_key: String,
		base_weather: String) -> String:
	if base_weather != "rain" and base_weather != "storm":
		return base_weather
	var vis := season_visual(day_float, biome_key)
	if biome_key in ["emberdeep", "hollow"]:
		return "clear"
	if biome_key == "snow":
		return "snow"
	if str(vis["season"]) == "Winter" and float(vis["damping"]) > 0.3:
		return "snow"
	if str(vis["season"]) == "Summer":
		return base_weather
	return base_weather

## Sun elevation scale + sunrise/sunset shift (fraction of day) so
## winter days are visibly shorter. main multiplies its sun angle.
static func season_sun(day_float: float) -> Dictionary:
	var vis := season_visual(day_float)
	var daylight := float(vis["daylight"]) # fraction of day lit
	return {"daylight_fraction": daylight,
		"sunrise": 0.5 - daylight * 0.5, "sunset": 0.5 + daylight * 0.5,
		"elevation_scale": lerpf(0.55, 1.0,
			(daylight - 0.38) / 0.27)}

# ---------------------------------------------------------------------------
# 2. Underground biomes. Deterministic from (seed, x, y, z): depth
# band first, then temperature/moisture noise at cave scale. Returns
# "" above the underground cutoff or in dimensions without caves, so
# main can fall back to its surface biome key. Each entry carries
# render params (fog/particles/sound keys content_visuals can map),
# decoration block ids, ore/mob bonuses, and a Veil Stability drain
# modifier (main owns the stability system; this only advises).
# ---------------------------------------------------------------------------
const UNDERGROUND_CUTOFF_Y := 30 # surface sits ~20..40; caves below
const UNDERGROUND_BIOMES := {
	"verdant_grotto": {
		"name": "Verdant Grotto", "y_min": 8, "y_max": 30,
		"temp": [0.45, 0.75], "moist": [0.60, 1.01],
		"fog": Color(0.14, 0.30, 0.18), "particles": "spores",
		"sound": "dripping_leaves", "floor": B_MOSSSTONE,
		"wall": B_MOSSY_BRICKS, "accent": B_THORNBUSH,
		"feature_density": 0.35, "veil_drain": 0.7,
		"ores": {B_COAL_ORE: 1.2}, "mobs": ["bat", "slime"],
	},
	"dripstone_hollow": {
		"name": "Dripstone Hollow", "y_min": 4, "y_max": 28,
		"temp": [0.35, 0.65], "moist": [0.30, 0.60],
		"fog": Color(0.22, 0.20, 0.18), "particles": "dust",
		"sound": "dripping_stone", "floor": B_GRAVEL,
		"wall": B_COBBLE, "accent": B_LANTERN,
		"feature_density": 0.25, "veil_drain": 1.0,
		"ores": {B_COAL_ORE: 1.3, B_GOLD_ORE: 1.1},
		"mobs": ["bat", "skeleton"],
	},
	"ember_vein": {
		"name": "Ember Vein", "y_min": 2, "y_max": 18,
		"temp": [0.72, 1.01], "moist": [0.0, 0.45],
		"fog": Color(0.32, 0.12, 0.05), "particles": "embers",
		"sound": "deep_rumble", "floor": B_ASHSTONE,
		"wall": B_EMBER, "accent": B_LANTERN,
		"feature_density": 0.20, "veil_drain": 1.4,
		"ores": {B_GOLD_ORE: 1.8, B_STARGLASS_ORE: 1.3},
		"mobs": ["ember_imp", "skeleton"],
	},
	"frost_crypt": {
		"name": "Frost Crypt", "y_min": 4, "y_max": 24,
		"temp": [0.0, 0.30], "moist": [0.25, 0.70],
		"fog": Color(0.35, 0.45, 0.58), "particles": "snow_motes",
		"sound": "hush", "floor": B_FROSTSTONE,
		"wall": B_STONE_BRICKS, "accent": B_GLASS,
		"feature_density": 0.18, "veil_drain": 1.1,
		"ores": {B_STARGLASS_ORE: 1.5}, "mobs": ["skeleton", "wraith"],
	},
	"hushdeep": {
		"name": "The Hushdeep", "y_min": 2, "y_max": 14,
		"temp": [0.30, 0.55], "moist": [0.0, 0.30],
		"fog": Color(0.03, 0.05, 0.08), "particles": "void_motes",
		"sound": "silence", "floor": B_GRAVESLATE,
		"wall": B_GRAVESLATE, "accent": B_STARGLASS_ORE,
		"feature_density": 0.10, "veil_drain": 2.2,
		"ores": {B_STARGLASS_ORE: 2.0}, "mobs": ["wraith"],
	},
	"fungal_deep": {
		"name": "Fungal Deep", "y_min": 6, "y_max": 26,
		"temp": [0.55, 0.80], "moist": [0.75, 1.01],
		"fog": Color(0.24, 0.16, 0.30), "particles": "spores",
		"sound": "frogs", "floor": B_MUD,
		"wall": B_MOSSSTONE, "accent": B_THORNBUSH,
		"feature_density": 0.40, "veil_drain": 0.9,
		"ores": {B_COAL_ORE: 1.1}, "mobs": ["slime", "bat"],
	},
}

static func underground_biome_at(seed_value: int, x: int, y: int,
		z: int, dimension: String = "realm") -> String:
	if y > UNDERGROUND_CUTOFF_Y or y < 1:
		return ""
	if dimension == "hollow":
		return "hushdeep" if y <= 14 else ""
	if dimension == "emberdeep":
		return "ember_vein"
	var temp := value_noise(seed_value, x, z, 72.0, 701)
	var moist := value_noise(seed_value, x, z, 64.0, 702)
	# Deepest band skews to the hushdeep regardless of surface noise.
	if y <= 10 and hash2(seed_value, x / 32, z / 32, 703) < 0.45:
		return "hushdeep"
	var best := ""
	var best_score := -1.0
	for key in UNDERGROUND_BIOMES:
		var spec: Dictionary = UNDERGROUND_BIOMES[key]
		if y < int(spec["y_min"]) or y > int(spec["y_max"]):
			continue
		var trange: Array = spec["temp"]
		var mrange: Array = spec["moist"]
		if temp < float(trange[0]) or temp > float(trange[1]):
			continue
		if moist < float(mrange[0]) or moist > float(mrange[1]):
			continue
		# Prefer the biome whose band center is closest to this depth.
		var center := (float(spec["y_min"]) + float(spec["y_max"])) * 0.5
		var score := 1.0 - absf(float(y) - center) / 32.0
		if score > best_score:
			best_score = score
			best = key
	if best != "":
		return best
	return "dripstone_hollow" # caves always read as somewhere

static func underground_ambience(biome_key: String) -> Dictionary:
	if UNDERGROUND_BIOMES.has(biome_key):
		var spec: Dictionary = UNDERGROUND_BIOMES[biome_key]
		return {"fog": spec["fog"], "particles": spec["particles"],
			"sound": spec["sound"], "temp": 0.3,
			"veil_drain": spec["veil_drain"], "name": spec["name"]}
	return {"fog": Color(0.10, 0.10, 0.12), "particles": "dust",
		"sound": "dripping_stone", "temp": 0.3, "veil_drain": 1.0,
		"name": "Caves"}

## Decoration pass hint for chunk gen: deterministic per-column
## feature (accent block) placement inside a cave biome.
static func underground_feature(seed_value: int, x: int, y: int,
		z: int, biome_key: String) -> int:
	if not UNDERGROUND_BIOMES.has(biome_key):
		return B_AIR
	var spec: Dictionary = UNDERGROUND_BIOMES[biome_key]
	if hash2(seed_value, x * 3 + y, z * 3 - y, 710) \
			< float(spec["feature_density"]) * 0.08:
		return int(spec["accent"])
	return B_AIR

# ---------------------------------------------------------------------------
# 3. Structure depth. Placement is region-grid deterministic (one
# candidate per region, jittered, rarity-gated) so /locate and chunk
# gen agree without storing state. generate_structure() returns a
# blueprint main stamps: blocks {Vector3i: id} (AIR entries carve),
# chests [{pos, loot:[{item,count}]}], spawners [{pos, mob}],
# rooms [{kind, center, size}], entrance Vector3i. Sizes are capped
# (MAX_STRUCTURE_BLOCKS) so a stamp never stalls a frame.
# ---------------------------------------------------------------------------
const MAX_STRUCTURE_BLOCKS := 8192
const STRUCTURES := {
	"stronghold": {
		"name": "Sunken Stronghold", "region_chunks": 48,
		"rarity": 0.55, "y_band": [6, 20], "dimension": "realm",
		"min_dist_spawn": 384, "wall": B_STONE_BRICKS,
		"accent": B_MOSSY_BRICKS, "floor": B_COBBLE,
		"rooms": ["library", "prison", "altar", "store", "portal_hall"],
		"mobs": ["skeleton", "wraith"],
		"loot": [[I_STARGLASS, 1, 4, 0.9], [I_IRON_INGOT, 2, 6, 0.8],
			[I_BONE, 2, 8, 0.7], [I_COIN, 4, 16, 0.85],
			[I_BROOD_EYE, 1, 1, 0.35], [I_APPLE, 1, 3, 0.5]],
	},
	"mineshaft": {
		"name": "Abandoned Mineshaft", "region_chunks": 12,
		"rarity": 0.45, "y_band": [10, 34], "dimension": "realm",
		"min_dist_spawn": 96, "wall": B_PLANKS,
		"accent": B_FENCE, "floor": B_GRAVEL,
		"rooms": ["junction", "store", "shaft_head"],
		"mobs": ["bat", "skeleton", "spider"],
		"loot": [[I_COAL, 3, 10, 0.9], [I_IRON_INGOT, 1, 4, 0.7],
			[I_COPPER_INGOT, 2, 6, 0.75], [I_STICK, 2, 6, 0.6],
			[I_BREAD, 1, 2, 0.5], [I_GEAR, 1, 2, 0.3]],
	},
	"monument": {
		"name": "Drowned Monument", "region_chunks": 40,
		"rarity": 0.40, "y_band": [8, 18], "dimension": "realm",
		"min_dist_spawn": 320, "wall": B_STONE_BRICKS,
		"accent": B_CORAL, "floor": B_GRAVEL,
		"rooms": ["atrium", "vault", "shrine"],
		"mobs": ["drowned", "wraith"],
		"loot": [[I_GOLD_INGOT, 2, 6, 0.85], [I_STARGLASS, 2, 5, 0.8],
			[I_COIN, 8, 24, 0.9], [I_CIRCUIT, 1, 2, 0.4]],
	},
	"buried_treasure": {
		"name": "Buried Treasure", "region_chunks": 16,
		"rarity": 0.35, "y_band": [18, 24], "dimension": "realm",
		"min_dist_spawn": 128, "wall": B_SAND,
		"accent": B_PLANKS, "floor": B_SAND,
		"rooms": ["cache"],
		"mobs": [],
		"loot": [[I_GOLD_INGOT, 3, 8, 0.95], [I_COIN, 10, 30, 0.95],
			[I_STARGLASS, 1, 3, 0.6], [I_APPLE, 1, 2, 0.4]],
	},
}
const STRUCTURE_SALTS := {"stronghold": 801, "mineshaft": 802,
	"monument": 803, "buried_treasure": 804}

## Candidate origin for a region, or Vector3i(0,-999,0) if the
## region rolled empty / too close to spawn (8,8). Monument and
## treasure additionally need main's water/coast check at stamp
## time (this module has no terrain access): see "needs" in the
## blueprint and validate with structure_site_ok().
static func structure_at_region(kind: String, seed_value: int,
		rx: int, rz: int) -> Vector3i:
	if not STRUCTURES.has(kind):
		return Vector3i(0, -999, 0)
	var spec: Dictionary = STRUCTURES[kind]
	var salt := int(STRUCTURE_SALTS[kind])
	if hash2(seed_value, rx, rz, salt) > float(spec["rarity"]):
		return Vector3i(0, -999, 0)
	var region := int(spec["region_chunks"]) * 16
	var jx := int(hash2(seed_value, rx, rz, salt + 1) * float(region - 32)) + 16
	var jz := int(hash2(seed_value, rx, rz, salt + 2) * float(region - 32)) + 16
	var band: Array = spec["y_band"]
	var y := int(band[0]) + int(hash2(seed_value, rx, rz, salt + 3)
		* float(int(band[1]) - int(band[0]) + 1))
	var origin := Vector3i(rx * region + jx, y, rz * region + jz)
	var dx := origin.x - 8
	var dz := origin.z - 8
	if dx * dx + dz * dz < int(spec["min_dist_spawn"]) \
			* int(spec["min_dist_spawn"]):
		return Vector3i(0, -999, 0)
	return origin

## Nearest candidate of a kind to (x,z), searching expanding region
## rings. Returns {kind, origin, distance} or {} within max_regions.
static func structure_locate(kind: String, seed_value: int, x: int,
		z: int, max_regions: int = 6) -> Dictionary:
	if not STRUCTURES.has(kind):
		return {}
	var region := int(STRUCTURES[kind]["region_chunks"]) * 16
	var crx := floori(float(x) / float(region))
	var crz := floori(float(z) / float(region))
	var best := {}
	var best_d := INF
	for ring in range(max_regions + 1):
		for rz in range(crz - ring, crz + ring + 1):
			for rx in range(crx - ring, crx + ring + 1):
				if maxi(absi(rx - crx), absi(rz - crz)) != ring:
					continue
				var origin := structure_at_region(kind, seed_value, rx, rz)
				if origin.y == -999:
					continue
				var d := Vector2(origin.x - x, origin.z - z).length()
				if d < best_d:
					best_d = d
					best = {"kind": kind, "origin": origin,
						"distance": d,
						"name": STRUCTURES[kind]["name"]}
		if not best.is_empty() and ring >= 1:
			break # one extra ring so a nearer neighbour can win
	return best

## Site gate main runs with real terrain: monument wants deep water
## above its roof, treasure wants sand/coast near sea level.
static func structure_site_ok(kind: String, surface_y: int,
		surface_block: int) -> bool:
	match kind:
		"monument":
			return surface_y < SEA_LEVEL - 4
		"buried_treasure":
			return surface_block == B_SAND \
				and surface_y >= SEA_LEVEL - 2 \
				and surface_y <= SEA_LEVEL + 3
		"stronghold", "mineshaft":
			return surface_y > SEA_LEVEL - 6
	return false

static func _roll_loot(spec: Dictionary, rng: RandomNumberGenerator,
		rolls: int) -> Array:
	var loot: Array = []
	var table: Array = spec["loot"]
	for _i in rolls:
		for entry in table:
			if rng.randf() <= float(entry[3]):
				loot.append({"item": int(entry[0]),
					"count": rng.randi_range(int(entry[1]), int(entry[2]))})
	return loot

static func _box(blocks: Dictionary, lo: Vector3i, size: Vector3i,
		wall: int, floor_block: int) -> void:
	# Hollow room: shell of wall, floor_block floor, AIR interior.
	for y in range(size.y):
		for z in range(size.z):
			for x in range(size.x):
				var p := lo + Vector3i(x, y, z)
				var shell := x == 0 or z == 0 or y == 0 or y == size.y - 1 \
					or x == size.x - 1 or z == size.z - 1
				if not shell:
					blocks[p] = B_AIR
				elif y == 0:
					blocks[p] = floor_block
				else:
					blocks[p] = wall

static func _corridor(blocks: Dictionary, a: Vector3i, b: Vector3i,
		wall: int, floor_block: int) -> void:
	# L-shaped 3-wide, 3-tall corridor between room centers (same y).
	var steps := absi(b.x - a.x) + absi(b.z - a.z)
	var pos := a
	for _i in range(steps + 1):
		for dy in range(-1, 3):
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					var p := pos + Vector3i(dx, dy, dz)
					var shell := dy == -1 or dy == 2 \
						or absi(dx) == 1 or absi(dz) == 1
					if blocks.get(p, -1) == B_AIR and shell:
						continue # never wall off a room interior
					blocks[p] = floor_block if dy == -1 \
						else (wall if shell else B_AIR)
		if pos.x != b.x:
			pos.x += signi(b.x - pos.x)
		elif pos.z != b.z:
			pos.z += signi(b.z - pos.z)

## Blueprint for one structure instance. Deterministic in
## (kind, seed, origin): re-stamping the same site is idempotent
## apart from player edits main chooses to preserve.
static func generate_structure(kind: String, seed_value: int,
		origin: Vector3i) -> Dictionary:
	if not STRUCTURES.has(kind):
		return {"error": "unknown structure: " + kind}
	var spec: Dictionary = STRUCTURES[kind]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([kind, seed_value, origin.x, origin.y, origin.z])
	var blocks: Dictionary = {}
	var chests: Array = []
	var spawners: Array = []
	var rooms: Array = []
	var wall := int(spec["wall"])
	var accent := int(spec["accent"])
	var floor_block := int(spec["floor"])
	match kind:
		"buried_treasure":
			_box(blocks, origin + Vector3i(-1, -1, -1),
				Vector3i(3, 3, 3), B_SAND, B_SAND)
			blocks[origin] = B_CHEST
			blocks[origin + Vector3i(0, 1, 0)] = B_SAND
			chests.append({"pos": origin,
				"loot": _roll_loot(spec, rng, 2)})
			rooms.append({"kind": "cache", "center": origin,
				"size": Vector3i(1, 1, 1)})
		"mineshaft":
			# Cross of timbered tunnels + a junction room.
			_box(blocks, origin - Vector3i(3, 0, 3),
				Vector3i(7, 5, 7), B_STONE, floor_block)
			rooms.append({"kind": "junction",
				"center": origin + Vector3i(0, 1, 0),
				"size": Vector3i(7, 5, 7)})
			var dirs := [Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
				Vector3i(0, 0, 1), Vector3i(0, 0, -1)]
			for dir in dirs:
				var length := rng.randi_range(14, 26)
				var end: Vector3i = origin + Vector3i(0, 1, 0) + dir * length
				_corridor(blocks, origin + Vector3i(0, 1, 0), end,
					B_STONE, floor_block)
				# Timber supports every 4 blocks + occasional chest.
				for t in range(4, length, 4):
					var p: Vector3i = origin + Vector3i(0, 1, 0) + dir * t
					var side := Vector3i(dir.z, 0, dir.x)
					blocks[p + side + Vector3i(0, -1, 0)] = B_LOG
					blocks[p - side + Vector3i(0, -1, 0)] = B_LOG
					blocks[p + side + Vector3i(0, 1, 0)] = B_PLANKS
					blocks[p - side + Vector3i(0, 1, 0)] = B_PLANKS
					blocks[p + Vector3i(0, 1, 0)] = B_PLANKS
				if rng.randf() < 0.6:
					var chest_pos: Vector3i = end + Vector3i(0, -1, 0)
					blocks[chest_pos] = B_CHEST
					chests.append({"pos": chest_pos,
						"loot": _roll_loot(spec, rng, 1)})
				if rng.randf() < 0.4:
					spawners.append({"pos": end,
						"mob": spec["mobs"][rng.randi_range(
							0, spec["mobs"].size() - 1)]})
					blocks[end] = B_SPAWNER
		"stronghold", "monument":
			var room_kinds: Array = spec["rooms"]
			var centers: Array = []
			var count := room_kinds.size()
			for i in range(count):
				var angle := TAU * float(i) / float(count)
				var radius := 0 if i == 0 else rng.randi_range(14, 20)
				var center := origin + Vector3i(
					int(round(cos(angle) * radius)), 0,
					int(round(sin(angle) * radius)))
				var size := Vector3i(rng.randi_range(7, 11),
					rng.randi_range(5, 7), rng.randi_range(7, 11))
				_box(blocks, center - Vector3i(size.x / 2, 0, size.z / 2),
					size, wall, floor_block)
				centers.append(center + Vector3i(0, 1, 0))
				rooms.append({"kind": room_kinds[i],
					"center": center + Vector3i(0, 1, 0), "size": size})
				# Room dressing by kind.
				var floor_y := center.y + 1
				match str(room_kinds[i]):
					"library":
						for t in range(-2, 3):
							blocks[Vector3i(center.x + t, floor_y,
								center.z - size.z / 2 + 1)] = B_BOOKSHELF
					"prison":
						for t in range(-2, 3):
							blocks[Vector3i(center.x + t, floor_y,
								center.z)] = B_FENCE
					"altar", "shrine", "portal_hall":
						blocks[Vector3i(center.x, floor_y,
							center.z)] = accent
						blocks[Vector3i(center.x, floor_y + 1,
							center.z)] = B_LANTERN
					"vault":
						blocks[Vector3i(center.x, floor_y,
							center.z)] = B_EMBER
					"atrium":
						for t in range(-2, 3, 2):
							blocks[Vector3i(center.x + t, floor_y,
								center.z + t)] = B_KELP \
								if kind == "monument" else accent
				if i > 0:
					_corridor(blocks, centers[0], centers[i],
						wall, floor_block)
				if rng.randf() < 0.8:
					var chest_pos := Vector3i(center.x + size.x / 2 - 2,
						floor_y, center.z)
					blocks[chest_pos] = B_CHEST
					chests.append({"pos": chest_pos,
						"loot": _roll_loot(spec, rng,
							2 if room_kinds[i] in ["vault", "altar"] else 1)})
				if rng.randf() < 0.55 and not spec["mobs"].is_empty():
					var sp := Vector3i(center.x - size.x / 2 + 2,
						floor_y, center.z)
					blocks[sp] = B_SPAWNER
					spawners.append({"pos": sp,
						"mob": spec["mobs"][rng.randi_range(
							0, spec["mobs"].size() - 1)]})
			if kind == "monument":
				# Flood the shell: water fills AIR above floor level
				# in outer rooms; main's swim/breath rules take over.
				for p in blocks.keys():
					var bp: Vector3i = p
					if blocks[p] == B_AIR and bp.y > origin.y + 1:
						blocks[p] = B_WATER
	# Re-stamp chests/spawners last: corridors carved after a room
	# was dressed must not erase its loot/spawner blocks.
	for chest in chests:
		blocks[chest["pos"]] = B_CHEST
	for spawner in spawners:
		blocks[spawner["pos"]] = B_SPAWNER
	if blocks.size() > MAX_STRUCTURE_BLOCKS:
		return {"error": "structure too large: %d" % blocks.size()}
	return {"kind": kind, "name": spec["name"], "origin": origin,
		"blocks": blocks, "chests": chests, "spawners": spawners,
		"rooms": rooms, "entrance": origin + Vector3i(0, 1, 0),
		"needs": "deep_water" if kind == "monument" else
			("coast_sand" if kind == "buried_treasure" else "underground")}

# ---------------------------------------------------------------------------
# 3b. Structure stamping into chunk data (Lane B live wiring).
# main.generate_chunk calls stamp_into_chunk() after terrain +
# region sites and before player edits overlay, so stamps never
# overwrite builds. Deterministic in (seed, chunk): every client
# and the Rust-mirror path derive identical structures, and
# re-generating a chunk re-stamps identically. Blueprints are
# cached (a structure spans many chunks; regenerating its ~8k
# blocks per chunk would hitch) and candidates are AABB-rejected
# before any blueprint work. surface_fn(x, z) -> Vector2i(
# surface_y, surface_block) lets main enforce structure_site_ok
# with real terrain; without it, monument/treasure are skipped
# (their gates need water/sand knowledge this module lacks).
# ---------------------------------------------------------------------------
const STRUCTURE_RADIUS := {"stronghold": 28, "monument": 28,
	"mineshaft": 30, "buried_treasure": 3}
static var _blueprint_cache: Dictionary = {}

static func _blueprint_cached(kind: String, seed_value: int,
		origin: Vector3i) -> Dictionary:
	var key := "%s|%d|%d,%d,%d" % [kind, seed_value,
		origin.x, origin.y, origin.z]
	if not _blueprint_cache.has(key):
		if _blueprint_cache.size() >= 12:
			_blueprint_cache.clear()
		_blueprint_cache[key] = generate_structure(kind, seed_value, origin)
	return _blueprint_cache[key]

## Write one blueprint's blocks that fall inside chunk (cx, cz).
## y is clamped to 1..height-1: structures never eat bedrock.
static func stamp_blueprint_into_chunk(data: PackedByteArray,
		cx: int, cz: int, blueprint: Dictionary,
		height: int = WORLD_HEIGHT) -> int:
	var stamped := 0
	var blocks: Dictionary = blueprint.get("blocks", {})
	for pos_v in blocks:
		var pos: Vector3i = pos_v
		var lx := pos.x - cx * 16
		var lz := pos.z - cz * 16
		if lx < 0 or lx >= 16 or lz < 0 or lz >= 16 \
				or pos.y < 1 or pos.y >= height:
			continue
		data[(pos.y * 16 + lz) * 16 + lx] = int(blocks[pos_v])
		stamped += 1
	return stamped

## Stamp every structure overlapping this chunk. Returns
## {stamped, structures: [{kind, origin, blocks}], skipped}.
static func stamp_into_chunk(data: PackedByteArray, cx: int,
		cz: int, seed_value: int,
		surface_fn: Callable = Callable(),
		height: int = WORLD_HEIGHT) -> Dictionary:
	var report := {"stamped": 0, "structures": [], "skipped": []}
	if data.size() < height * 16 * 16:
		report["skipped"].append("chunk data too small")
		return report
	for kind in STRUCTURES:
		var radius := int(STRUCTURE_RADIUS.get(kind, 28))
		var region_blocks := int(STRUCTURES[kind]["region_chunks"]) * 16
		var rx0 := floori(float(cx * 16 - radius) / float(region_blocks))
		var rx1 := floori(float(cx * 16 + 15 + radius)
			/ float(region_blocks))
		var rz0 := floori(float(cz * 16 - radius) / float(region_blocks))
		var rz1 := floori(float(cz * 16 + 15 + radius)
			/ float(region_blocks))
		for rx in range(rx0, rx1 + 1):
			for rz in range(rz0, rz1 + 1):
				var origin := structure_at_region(kind, seed_value, rx, rz)
				if origin.y == -999:
					continue
				if origin.x + radius < cx * 16 \
						or origin.x - radius > cx * 16 + 15 \
						or origin.z + radius < cz * 16 \
						or origin.z - radius > cz * 16 + 15:
					continue
				if surface_fn.is_valid():
					var surf: Vector2i = surface_fn.call(origin.x, origin.z)
					if not structure_site_ok(kind, surf.x, surf.y):
						report["skipped"].append(
							"%s site gate" % kind)
						continue
				elif kind in ["monument", "buried_treasure"]:
					report["skipped"].append(
						"%s needs surface check" % kind)
					continue
				var blueprint := _blueprint_cached(kind, seed_value, origin)
				if blueprint.has("error"):
					report["skipped"].append(str(blueprint["error"]))
					continue
				var n := stamp_blueprint_into_chunk(
					data, cx, cz, blueprint, height)
				if n > 0:
					report["stamped"] = int(report["stamped"]) + n
					report["structures"].append({"kind": kind,
						"origin": origin, "blocks": n})
	return report

# ---------------------------------------------------------------------------
# 4. Command blocks + functions. Data only: execution goes through a
# Callable main supplies (its own command dispatcher), so this layer
# can never reach shell/files/network. Function text is validated
# against a verb allowlist at load; macro substitution is sanitized
# (no newlines, no leading slash injection). Loop safety: per-tick
# execution cap, function depth cap, scheduled queue cap.
# ---------------------------------------------------------------------------
const CMD_MODES := ["impulse", "chain", "repeat"]
const CMD_MAX_EXEC_PER_TICK := 64
const FUNCTION_MAX_DEPTH := 8
const FUNCTION_MAX_LINES := 256
const FUNCTION_MAX_SCHEDULED := 128
# Verbs a function/command block may invoke. Deliberately the world
# verbs main already exposes in chat; anything else is rejected at
# parse time, not at run time.
const FUNCTION_ALLOWED_VERBS := ["say", "tell", "tp", "give", "setblock",
	"fill", "summon", "kill", "effect", "time", "weather", "gamemode",
	"scoreboard", "bossbar", "function", "schedule", "season",
	"dimension", "disc", "trim", "locate", "xp", "heal", "spawnpoint"]

var command_blocks: Dictionary = {} # Vector3i -> block state dict
var functions: Dictionary = {} # name -> {lines: Array[String], source}
var _scheduled: Array = [] # {name, due_tick, args}
var _tick_count := 0

static func make_command_block(command: String, mode: String = "impulse",
		facing: Vector3i = Vector3i(1, 0, 0)) -> Dictionary:
	return {"command": command, "mode": mode if mode in CMD_MODES else "impulse",
		"facing": facing, "conditional": false, "needs_power": true,
		"delay_ticks": 0, "repeat_every": 20, "last_output": "",
		"success_count": 0, "last_run_tick": -1, "powered_prev": false}

func command_block_place(pos: Vector3i, command: String,
		mode: String = "impulse",
		facing: Vector3i = Vector3i(1, 0, 0)) -> Dictionary:
	var err := validate_command_line(command)
	if err != "":
		return {"error": err}
	command_blocks[pos] = make_command_block(command, mode, facing)
	return {"ok": true, "pos": pos}

static func validate_command_line(line: String) -> String:
	var text := line.strip_edges().trim_prefix("/")
	if text == "":
		return "empty command"
	if "\n" in text or "\r" in text:
		return "command may not contain newlines"
	var verb := text.split(" ")[0].to_lower()
	if verb not in FUNCTION_ALLOWED_VERBS:
		return "verb not allowed in functions/command blocks: " + verb
	return ""

## Parse .mcfunction-style text: one command per line, '#' comments,
## blank lines skipped. Returns {lines} or {error, line_no}.
static func parse_function(text: String) -> Dictionary:
	var lines: Array = []
	var raw := text.split("\n")
	if raw.size() > FUNCTION_MAX_LINES * 2:
		return {"error": "function too long"}
	for i in range(raw.size()):
		var line := raw[i].strip_edges()
		if line == "" or line.begins_with("#"):
			continue
		var err := validate_command_line(line)
		if err != "":
			return {"error": err, "line_no": i + 1}
		lines.append(line.trim_prefix("/"))
		if lines.size() > FUNCTION_MAX_LINES:
			return {"error": "function exceeds %d lines" % FUNCTION_MAX_LINES}
	return {"lines": lines}

func function_register(name: String, text: String,
		source: String = "datapack") -> Dictionary:
	if not _valid_id(name):
		return {"error": "bad function name: " + name}
	var parsed := parse_function(text)
	if parsed.has("error"):
		return parsed
	functions[name] = {"lines": parsed["lines"], "source": source}
	return {"ok": true, "name": name, "lines": parsed["lines"].size()}

static func _sanitize_macro(value: String) -> String:
	# Macro values are data, never new commands.
	return value.replace("\n", " ").replace("\r", " ") \
		.replace(";", " ").strip_edges().substr(0, 64)

## Run a function through exec_fn(line) -> {ok, output} (or String).
## Nested `function <name>` lines recurse with a depth cap; the
## caller (main) never sees them. Returns {ran, failed, outputs}.
func function_run(name: String, exec_fn: Callable,
		args: Dictionary = {}, depth: int = 0) -> Dictionary:
	if depth > FUNCTION_MAX_DEPTH:
		return {"error": "function depth cap", "ran": 0, "failed": 1}
	if not functions.has(name):
		return {"error": "no such function: " + name, "ran": 0, "failed": 1}
	var ran := 0
	var failed := 0
	var outputs: Array = []
	for raw_line in functions[name]["lines"]:
		var line := str(raw_line)
		for key in args:
			line = line.replace("$" + str(key),
				_sanitize_macro(str(args[key])))
		if line.begins_with("function "):
			var sub := function_run(line.split(" ")[1], exec_fn,
				args, depth + 1)
			ran += int(sub.get("ran", 0))
			failed += int(sub.get("failed", 0))
			outputs.append_array(sub.get("outputs", []))
			continue
		if line.begins_with("schedule "):
			var parts := line.split(" ")
			if parts.size() >= 3:
				var sched := function_schedule(parts[1],
					int(parts[2]), args)
				outputs.append(str(sched.get("error", "scheduled")))
			continue
		var result: Variant = exec_fn.call(line)
		ran += 1
		if typeof(result) == TYPE_DICTIONARY:
			if not bool(result.get("ok", true)):
				failed += 1
			outputs.append(str(result.get("output", "")))
		else:
			outputs.append(str(result))
	return {"ran": ran, "failed": failed, "outputs": outputs}

func function_schedule(name: String, delay_ticks: int,
		args: Dictionary = {}) -> Dictionary:
	if not functions.has(name):
		return {"error": "no such function: " + name}
	if _scheduled.size() >= FUNCTION_MAX_SCHEDULED:
		return {"error": "schedule queue full"}
	_scheduled.append({"name": name,
		"due_tick": _tick_count + maxi(delay_ticks, 0), "args": args})
	return {"ok": true, "due_tick": _tick_count + maxi(delay_ticks, 0)}

## One logic tick: due scheduled functions, then command blocks.
## powered_fn(pos) -> bool reads main's logic/redstone state;
## exec_fn(line, pos) -> {ok, output}. Chain blocks fire when the
## block behind them (pos - facing) ran this tick; conditional
## chain blocks also need that predecessor to have succeeded.
## Impulse = rising edge only; repeat = every repeat_every ticks
## while powered (or always when needs_power is false).
func tick_commands(powered_fn: Callable, exec_fn: Callable) -> Dictionary:
	_tick_count += 1
	var executed := 0
	var outputs: Array = []
	var still: Array = []
	for entry in _scheduled:
		if int(entry["due_tick"]) <= _tick_count \
				and executed < CMD_MAX_EXEC_PER_TICK:
			var r := function_run(str(entry["name"]),
				func(line: String) -> Variant:
					return exec_fn.call(line, Vector3i.ZERO),
				entry["args"])
			executed += int(r.get("ran", 0))
			outputs.append_array(r.get("outputs", []))
		else:
			still.append(entry)
	_scheduled = still
	var ran_ok: Dictionary = {} # Vector3i -> bool success, this tick
	# Repeat/impulse first, then chain passes until no progress.
	var queue: Array = command_blocks.keys()
	var passes := 0
	while passes < 8 and executed < CMD_MAX_EXEC_PER_TICK:
		passes += 1
		var progressed := false
		for pos in queue:
			if executed >= CMD_MAX_EXEC_PER_TICK:
				break
			var cb: Dictionary = command_blocks[pos]
			if int(cb["last_run_tick"]) == _tick_count:
				continue
			var powered := bool(powered_fn.call(pos)) \
				or not bool(cb["needs_power"])
			var fire := false
			match str(cb["mode"]):
				"impulse":
					fire = powered and not bool(cb["powered_prev"])
				"repeat":
					fire = powered and (_tick_count
						- int(cb["last_run_tick"])
						>= int(cb["repeat_every"]))
				"chain":
					var behind: Vector3i = pos - cb["facing"]
					fire = ran_ok.has(behind) and powered \
						and (not bool(cb["conditional"])
							or bool(ran_ok[behind]))
			if not fire:
				continue
			var result: Variant = exec_fn.call(str(cb["command"]), pos)
			executed += 1
			progressed = true
			var ok := true
			var output := ""
			if typeof(result) == TYPE_DICTIONARY:
				ok = bool(result.get("ok", true))
				output = str(result.get("output", ""))
			else:
				output = str(result)
			cb["last_output"] = output
			cb["last_run_tick"] = _tick_count
			if ok:
				cb["success_count"] = int(cb["success_count"]) + 1
			ran_ok[pos] = ok
			outputs.append(output)
		if not progressed:
			break
	for pos in command_blocks:
		var cb2: Dictionary = command_blocks[pos]
		cb2["powered_prev"] = bool(powered_fn.call(pos)) \
			or not bool(cb2["needs_power"])
	return {"tick": _tick_count, "executed": executed, "outputs": outputs}

# ---------------------------------------------------------------------------
# 5. Custom dimensions registry. Builtins mirror main's three
# dimensions; mods/datapacks register more as DATA (validated dict,
# no code). main owns travel/edits storage per dimension id — this
# registry only answers "does it exist, how does it generate/look,
# can you travel there, how do coordinates scale".
# ---------------------------------------------------------------------------
const DIMENSION_GENERATORS := ["overworld", "ember", "hollow",
	"flat", "void", "noise"]
var dimensions: Dictionary = {}

func _init() -> void:
	for builtin in [
		{"id": "realm", "name": "The Realm", "generator": "overworld",
			"sky": Color(0.45, 0.65, 0.90), "fog": Color(0.65, 0.75, 0.85),
			"gravity": 1.0, "time_rate": 1.0, "fixed_time": -1.0,
			"coord_scale": 1.0, "portal_block": 0, "respawn": true,
			"ambient": "birds", "builtin": true},
		{"id": "emberdeep", "name": "The Emberdeep", "generator": "ember",
			"sky": Color(0.25, 0.08, 0.05), "fog": Color(0.30, 0.10, 0.06),
			"gravity": 1.0, "time_rate": 0.0, "fixed_time": 0.75,
			"coord_scale": 0.125, "portal_block": B_EMBER,
			"respawn": false, "ambient": "deep_rumble", "builtin": true},
		{"id": "hollow", "name": "The Hollow", "generator": "hollow",
			"sky": Color(0.05, 0.05, 0.10), "fog": Color(0.08, 0.08, 0.14),
			"gravity": 0.7, "time_rate": 0.0, "fixed_time": 0.0,
			"coord_scale": 1.0, "portal_block": B_GRAVESLATE,
			"respawn": false, "ambient": "silence", "builtin": true},
	]:
		dimensions[builtin["id"]] = builtin

static func _valid_id(id: String) -> bool:
	if id.length() < 2 or id.length() > 48:
		return false
	for ch in id:
		if not (ch >= "a" and ch <= "z" or ch >= "0" and ch <= "9"
				or ch in "_-.:"):
			return false
	return true

## Register a mod dimension from data. Rejects anything code-shaped
## (unknown keys are dropped, script-ish keys are an error), clamps
## numeric ranges, requires a known generator kind.
func dimension_register(def: Dictionary) -> Dictionary:
	for key in def:
		if str(key).to_lower() in ["script", "code", "gdscript",
				"function", "exec", "path", "url"]:
			return {"error": "dimension def may not carry code: " + str(key)}
	var id := str(def.get("id", "")).to_lower()
	if not _valid_id(id):
		return {"error": "bad dimension id: " + id}
	if dimensions.has(id) and bool(dimensions[id].get("builtin", false)):
		return {"error": "cannot redefine builtin dimension: " + id}
	var generator := str(def.get("generator", "noise"))
	if generator not in DIMENSION_GENERATORS:
		return {"error": "unknown generator: " + generator}
	var clean := {
		"id": id, "name": str(def.get("name", id)).substr(0, 48),
		"generator": generator,
		"sky": _color_from(def.get("sky"), Color(0.4, 0.5, 0.7)),
		"fog": _color_from(def.get("fog"), Color(0.5, 0.55, 0.6)),
		"gravity": clampf(float(def.get("gravity", 1.0)), 0.1, 3.0),
		"time_rate": clampf(float(def.get("time_rate", 1.0)), 0.0, 4.0),
		"fixed_time": clampf(float(def.get("fixed_time", -1.0)), -1.0, 1.0),
		"coord_scale": clampf(float(def.get("coord_scale", 1.0)),
			0.01, 16.0),
		"portal_block": clampi(int(def.get("portal_block", 0)), 0, 254),
		"respawn": bool(def.get("respawn", false)),
		"ambient": str(def.get("ambient", "wind_pines")).substr(0, 32),
		"noise": {
			"base_height": clampf(float(
				def.get("noise", {}).get("base_height", 28.0)
				if typeof(def.get("noise")) == TYPE_DICTIONARY else 28.0),
				4.0, 56.0),
			"amplitude": clampf(float(
				def.get("noise", {}).get("amplitude", 10.0)
				if typeof(def.get("noise")) == TYPE_DICTIONARY else 10.0),
				0.0, 30.0),
			"sea_level": clampi(int(
				def.get("noise", {}).get("sea_level", SEA_LEVEL)
				if typeof(def.get("noise")) == TYPE_DICTIONARY
				else SEA_LEVEL), 0, WORLD_HEIGHT - 1),
			"surface_block": clampi(int(
				def.get("noise", {}).get("surface_block", B_GRASS)
				if typeof(def.get("noise")) == TYPE_DICTIONARY
				else B_GRASS), 1, 254),
		},
		"builtin": false,
		"source": str(def.get("source", "mod")).substr(0, 64),
	}
	dimensions[id] = clean
	return {"ok": true, "dimension": clean}

static func _color_from(value: Variant, fallback: Color) -> Color:
	if typeof(value) == TYPE_COLOR:
		return value
	if typeof(value) == TYPE_ARRAY and value.size() >= 3:
		return Color(clampf(float(value[0]), 0.0, 1.0),
			clampf(float(value[1]), 0.0, 1.0),
			clampf(float(value[2]), 0.0, 1.0))
	if typeof(value) == TYPE_STRING and str(value).begins_with("#"):
		return Color.html(str(value)) if Color.html_is_valid(str(value)) \
			else fallback
	return fallback

func dimension_get(id: String) -> Dictionary:
	return dimensions.get(id, {})

func dimension_list() -> Array:
	var ids := dimensions.keys()
	ids.sort()
	return ids

## Portal travel math: destination coordinates scale by the ratio of
## coord_scales (emberdeep 1:8 like the genre standard).
func dimension_portal_target(from_id: String, to_id: String,
		pos: Vector3) -> Dictionary:
	if not dimensions.has(from_id) or not dimensions.has(to_id):
		return {"error": "unknown dimension"}
	if from_id == to_id:
		return {"error": "already there"}
	var ratio := float(dimensions[to_id]["coord_scale"]) \
		/ float(dimensions[from_id]["coord_scale"])
	return {"dimension": to_id,
		"pos": Vector3(pos.x * ratio, pos.y, pos.z * ratio),
		"ratio": ratio}

## Height for noise/flat/void generators (main's transform_dimension
## handles the three builtins; custom noise dims ask here).
func dimension_height(id: String, seed_value: int, x: int, z: int) -> int:
	var def := dimension_get(id)
	if def.is_empty():
		return SEA_LEVEL
	match str(def["generator"]):
		"flat":
			return int(def["noise"]["base_height"]) \
				if def.has("noise") else 28
		"void":
			return 0
		"noise":
			var noise: Dictionary = def["noise"]
			var n := value_noise(seed_value, x, z, 28.0, 901)
			return clampi(int(float(noise["base_height"])
				+ (n - 0.5) * 2.0 * float(noise["amplitude"])),
				1, WORLD_HEIGHT - 2)
	return SEA_LEVEL # builtin generators are main's terrain code

func dimensions_serialize() -> Dictionary:
	var out: Dictionary = {}
	for id in dimensions:
		if bool(dimensions[id].get("builtin", false)):
			continue
		var def: Dictionary = dimensions[id].duplicate(true)
		def["sky"] = [def["sky"].r, def["sky"].g, def["sky"].b]
		def["fog"] = [def["fog"].r, def["fog"].g, def["fog"].b]
		out[id] = def
	return out

func dimensions_deserialize(data: Dictionary) -> Dictionary:
	var loaded := 0
	var errors: Array = []
	for id in data:
		var def: Dictionary = data[id].duplicate(true)
		def["id"] = id
		var result := dimension_register(def)
		if result.has("error"):
			errors.append(str(id) + ": " + str(result["error"]))
		else:
			loaded += 1
	return {"loaded": loaded, "errors": errors}

# ---------------------------------------------------------------------------
# 6. Music discs with relay references. A disc is a catalog entry +
# a content reference (sha256 + relay d-tag / blossom-style URL);
# the audio bytes move through server_media's hash-verified cache,
# never inline in a listing. sha256/url start empty for bundled
# discs (main ships or fetches them); a disc with no verified bytes
# reports "unavailable" honestly instead of pretending to play.
# ---------------------------------------------------------------------------
const DISC_ITEM_BASE := 350 # PROPOSED item ids 350..; main confirms
const DISCS := [
	{"id": "pine_hymn", "title": "Pine Hymn", "artist": "Argutus Choir",
		"duration_s": 142, "mood": "calm"},
	{"id": "ember_march", "title": "Ember March", "artist": "Foundry Band",
		"duration_s": 118, "mood": "dark"},
	{"id": "grave_waltz", "title": "Grave Waltz", "artist": "Widow's Trio",
		"duration_s": 164, "mood": "dark"},
	{"id": "tide_lullaby", "title": "Tide Lullaby", "artist": "Harbor Singers",
		"duration_s": 131, "mood": "calm"},
	{"id": "starforge", "title": "Starforge", "artist": "Foundry Band",
		"duration_s": 97, "mood": "dark"},
	{"id": "first_snow", "title": "First Snow", "artist": "Argutus Choir",
		"duration_s": 153, "mood": "calm"},
	{"id": "brood_nest", "title": "Brood Nest", "artist": "Widow's Trio",
		"duration_s": 88, "mood": "dark"},
	{"id": "harvest_home", "title": "Harvest Home", "artist": "Harbor Singers",
		"duration_s": 126, "mood": "calm"},
]
var disc_refs: Dictionary = {} # disc id -> {sha256, url, npub, size}
var jukeboxes: Dictionary = {} # Vector3i -> {disc, playing, elapsed}

static func disc_catalog() -> Array:
	var out: Array = []
	for i in range(DISCS.size()):
		var disc: Dictionary = DISCS[i].duplicate()
		disc["item_id"] = DISC_ITEM_BASE + i
		disc["relay_d_tag"] = "argutara-disc:" + str(disc["id"])
		disc["comparator"] = i + 1 # logic output strength per disc
		out.append(disc)
	return out

static func disc_by_item(item_id: int) -> Dictionary:
	var idx := item_id - DISC_ITEM_BASE
	if idx < 0 or idx >= DISCS.size():
		return {}
	return disc_catalog()[idx]

## Attach/validate a relay reference for a disc. Audio only: the
## extension/mime gate lives in server_media; here we pin the hash
## format and refuse executable-looking URLs outright.
func disc_set_ref(disc_id: String, sha256_hex: String, url: String,
		author_npub: String = "", size: int = 0) -> Dictionary:
	var known := false
	for disc in DISCS:
		if disc["id"] == disc_id:
			known = true
	if not known:
		return {"error": "unknown disc: " + disc_id}
	if sha256_hex.length() != 64 or not sha256_hex.is_valid_hex_number(false):
		return {"error": "disc ref needs a sha256 hex digest"}
	var lower := url.to_lower()
	if url != "" and not lower.begins_with("https://"):
		return {"error": "disc url must be https"}
	for bad in [".gd", ".exe", ".dll", ".so", ".sh", ".zip", ".pck"]:
		if lower.split("?")[0].ends_with(bad):
			return {"error": "disc url points at code/archive: " + bad}
	disc_refs[disc_id] = {"sha256": sha256_hex.to_lower(), "url": url,
		"npub": author_npub, "size": size,
		"relay_d_tag": "argutara-disc:" + disc_id}
	return {"ok": true, "ref": disc_refs[disc_id]}

## Relay listing content for publishing a disc ref (kind 30078,
## same route as relay_mods). Signing stays with main/nostr.
func disc_listing(disc_id: String) -> Dictionary:
	if not disc_refs.has(disc_id):
		return {"error": "no ref set for disc: " + disc_id}
	var meta := {}
	for disc in disc_catalog():
		if disc["id"] == disc_id:
			meta = disc
	return {"app": "argutara", "kind": "music-disc", "version": 1,
		"id": disc_id, "title": meta.get("title", disc_id),
		"artist": meta.get("artist", ""), "duration_s": meta.get("duration_s", 0),
		"sha256": disc_refs[disc_id]["sha256"],
		"url": disc_refs[disc_id]["url"],
		"size": disc_refs[disc_id]["size"],
		"mime": "audio/ogg"}

func disc_parse_listing(content: Dictionary) -> Dictionary:
	if str(content.get("app", "")) != "argutara" \
			or str(content.get("kind", "")) != "music-disc":
		return {"error": "not a disc listing"}
	return disc_set_ref(str(content.get("id", "")),
		str(content.get("sha256", "")), str(content.get("url", "")),
		"", int(content.get("size", 0)))

## Jukebox state machine. `available_fn(disc_id) -> bool` tells us
## whether verified bytes are cached; without them insert succeeds
## but playback reports unavailable (no fake audio).
func jukebox_insert(pos: Vector3i, item_id: int,
		available_fn: Callable) -> Dictionary:
	var disc := disc_by_item(item_id)
	if disc.is_empty():
		return {"error": "not a music disc"}
	if jukeboxes.has(pos) and str(jukeboxes[pos].get("disc", "")) != "":
		return {"error": "jukebox occupied — eject first"}
	var available := bool(available_fn.call(str(disc["id"])))
	jukeboxes[pos] = {"disc": disc["id"], "playing": available,
		"elapsed": 0.0, "available": available}
	return {"ok": true, "disc": disc, "playing": available,
		"message": "Now playing: %s — %s" % [disc["title"], disc["artist"]]
			if available else
			"%s needs its audio fetched (relay ref) before it can play"
				% disc["title"]}

func jukebox_eject(pos: Vector3i) -> Dictionary:
	if not jukeboxes.has(pos) or str(jukeboxes[pos].get("disc", "")) == "":
		return {"error": "jukebox empty"}
	var disc_id := str(jukeboxes[pos]["disc"])
	jukeboxes.erase(pos)
	for disc in disc_catalog():
		if disc["id"] == disc_id:
			return {"ok": true, "item_id": disc["item_id"], "disc": disc}
	return {"ok": true, "item_id": 0}

func jukebox_tick(delta: float) -> Array:
	# Returns positions whose track finished this tick.
	var finished: Array = []
	for pos in jukeboxes:
		var box: Dictionary = jukeboxes[pos]
		if not bool(box["playing"]):
			continue
		box["elapsed"] = float(box["elapsed"]) + delta
		for disc in DISCS:
			if disc["id"] == box["disc"] \
					and float(box["elapsed"]) >= float(disc["duration_s"]):
				box["playing"] = false
				finished.append(pos)
	return finished

func jukebox_comparator(pos: Vector3i) -> int:
	if not jukeboxes.has(pos):
		return 0
	for disc in disc_catalog():
		if disc["id"] == jukeboxes[pos].get("disc", ""):
			return int(disc["comparator"])
	return 0

# ---------------------------------------------------------------------------
# 7. Armor trims + cosmetics. Purely cosmetic by construction:
# apply_trim returns a copy of the armor dict with a "trim" tag and
# asserts stats are untouched (selftest pins this). Cosmetics are
# profile-level equips (cape pattern, trail, title) with slot
# validation; render hints are colors/keys for main's avatar draw.
# ---------------------------------------------------------------------------
const TRIM_PATTERNS := {
	"pine": "Pine Bough", "fang": "Fang", "tide": "Tide Line",
	"ember": "Ember Seam", "grave": "Grave Script", "star": "Star Chart",
	"thorn": "Thorn Vine", "crown": "Crown Band", "wave": "Wave Crest",
	"root": "Root Knot",
}
const TRIM_MATERIALS := {
	"copper": {"name": "Verdigris Copper", "color": Color(0.35, 0.75, 0.65),
		"item": I_COPPER_INGOT},
	"iron": {"name": "Graveiron", "color": Color(0.75, 0.78, 0.82),
		"item": I_IRON_INGOT},
	"gold": {"name": "Sunblood Gold", "color": Color(0.95, 0.75, 0.25),
		"item": I_GOLD_INGOT},
	"starglass": {"name": "Starglass", "color": Color(0.65, 0.85, 1.00),
		"item": I_STARGLASS},
	"ember": {"name": "Ember", "color": Color(1.00, 0.45, 0.15),
		"item": I_COAL},
	"bone": {"name": "Bone", "color": Color(0.92, 0.90, 0.82),
		"item": I_BONE},
}
const ARMOR_SLOTS := ["helmet", "chestplate", "leggings", "boots"]
const COSMETICS := {
	"cape_pine": {"slot": "cape", "name": "Pine Cape",
		"color": Color(0.16, 0.35, 0.22), "pattern": "pine"},
	"cape_ember": {"slot": "cape", "name": "Ember Cape",
		"color": Color(0.45, 0.10, 0.15), "pattern": "ember"},
	"cape_star": {"slot": "cape", "name": "Star Cape",
		"color": Color(0.10, 0.12, 0.30), "pattern": "star"},
	"trail_embers": {"slot": "trail", "name": "Ember Trail",
		"particles": "embers"},
	"trail_petals": {"slot": "trail", "name": "Petal Trail",
		"particles": "petals"},
	"trail_void": {"slot": "trail", "name": "Void Trail",
		"particles": "void_motes"},
	"hat_antler": {"slot": "hat", "name": "Antler Circlet",
		"color": Color(0.55, 0.45, 0.35)},
	"hat_lantern": {"slot": "hat", "name": "Lantern Helm",
		"color": Color(0.95, 0.80, 0.40)},
}
var cosmetics_equipped: Dictionary = {} # slot -> cosmetic id

## armor: {item, slot, defense, durability, ...} as main tracks it.
## Cost: 1 material ingot + 1 template (template item id is main's
## to assign; cost reported, consumption is main's inventory call).
static func apply_trim(armor: Dictionary, pattern: String,
		material: String) -> Dictionary:
	if pattern not in TRIM_PATTERNS:
		return {"error": "unknown trim pattern: " + pattern}
	if material not in TRIM_MATERIALS:
		return {"error": "unknown trim material: " + material}
	if str(armor.get("slot", "")) not in ARMOR_SLOTS:
		return {"error": "trims only apply to armor pieces"}
	var out := armor.duplicate(true)
	out["trim"] = {"pattern": pattern, "material": material,
		"color": TRIM_MATERIALS[material]["color"]}
	return {"ok": true, "armor": out,
		"cost": [{"item": TRIM_MATERIALS[material]["item"], "count": 1}],
		"describe": trim_describe(out)}

static func trim_describe(armor: Dictionary) -> String:
	if not armor.has("trim"):
		return "No trim"
	var trim: Dictionary = armor["trim"]
	return "%s trim in %s" % [TRIM_PATTERNS.get(trim["pattern"], "?"),
		TRIM_MATERIALS.get(trim["material"], {}).get("name", "?")]

static func trim_render_hint(armor: Dictionary) -> Dictionary:
	if not armor.has("trim"):
		return {"trimmed": false}
	var trim: Dictionary = armor["trim"]
	return {"trimmed": true, "pattern": trim["pattern"],
		"color": trim["color"], "slot": armor.get("slot", "")}

func cosmetic_equip(cosmetic_id: String) -> Dictionary:
	if not COSMETICS.has(cosmetic_id):
		return {"error": "unknown cosmetic: " + cosmetic_id}
	var slot := str(COSMETICS[cosmetic_id]["slot"])
	cosmetics_equipped[slot] = cosmetic_id
	return {"ok": true, "slot": slot, "cosmetic": COSMETICS[cosmetic_id]}

func cosmetic_unequip(slot: String) -> Dictionary:
	cosmetics_equipped.erase(slot)
	return {"ok": true, "slot": slot}

func cosmetics_serialize() -> Dictionary:
	return cosmetics_equipped.duplicate()

func cosmetics_deserialize(data: Dictionary) -> void:
	cosmetics_equipped.clear()
	for slot in data:
		if COSMETICS.has(str(data[slot])) \
				and str(COSMETICS[str(data[slot])]["slot"]) == str(slot):
			cosmetics_equipped[slot] = str(data[slot])

# ---------------------------------------------------------------------------
# Command dispatch. main passes itself; every main access is guarded
# so this also runs against a bare stub in selftest.
# ---------------------------------------------------------------------------
func handle_command(cmd: String, parts: PackedStringArray,
		main: Variant) -> String:
	var arg := func(i: int, fallback: String = "") -> String:
		return parts[i] if parts.size() > i else fallback
	var day := 1.0
	var seed_value := 20261218
	var player := Vector3(8.5, 40.0, 8.5)
	if main != null:
		if "day_count" in main:
			day = float(main.day_count)
		if "world_seed" in main:
			seed_value = int(main.world_seed)
		if "player_pos" in main:
			player = main.player_pos
	match cmd:
		"season":
			var biome: String = arg.call(1, "plains")
			var vis := season_visual(day, biome)
			return "%s (day %.0f, %.0f%% through) · foliage %s · precip %s · crops x%.2f" % [
				vis["season"], day, float(vis["progress"]) * 100.0,
				str(vis["foliage"]), vis["precip"],
				float(vis["crop_growth"])]
		"underground":
			var key := underground_biome_at(seed_value, int(player.x),
				int(player.y), int(player.z))
			if key == "":
				return "Surface biome (dig below y=%d for cave biomes)" \
					% UNDERGROUND_CUTOFF_Y
			var amb := underground_ambience(key)
			return "%s · %s · veil drain x%.1f" % [amb["name"],
				amb["sound"], float(amb["veil_drain"])]
		"locate":
			var kind: String = arg.call(1, "stronghold")
			var found := structure_locate(kind, seed_value,
				int(player.x), int(player.z))
			if found.is_empty():
				return "No %s found nearby" % kind
			return "%s at %s (%.0fm)" % [found["name"],
				str(found["origin"]), float(found["distance"])]
		"dimension":
			var sub: String = arg.call(1, "list")
			if sub == "list":
				return "Dimensions: " + ", ".join(dimension_list())
			var def := dimension_get(sub)
			if def.is_empty():
				return "Unknown dimension: " + sub \
					+ " (have: " + ", ".join(dimension_list()) + ")"
			return "%s · generator %s · gravity %.1f · scale %.3f" % [
				def["name"], def["generator"], float(def["gravity"]),
				float(def["coord_scale"])]
		"disc":
			var lines: Array = []
			for disc in disc_catalog():
				var state := "ref set" if disc_refs.has(disc["id"]) \
					else "no relay ref yet"
				lines.append("%s — %s (%s)" % [disc["title"],
					disc["artist"], state])
			return "Music discs: " + " | ".join(lines)
		"trim":
			return "Trim patterns: " + ", ".join(TRIM_PATTERNS.keys()) \
				+ " · materials: " + ", ".join(TRIM_MATERIALS.keys())
		"cosmetic":
			var sub2: String = arg.call(1, "list")
			if sub2 == "list":
				return "Cosmetics: " + ", ".join(COSMETICS.keys()) \
					+ " · equipped: " + str(cosmetics_equipped)
			var result := cosmetic_equip(sub2)
			return str(result.get("error",
				"Equipped " + str(result["cosmetic"]["name"])))
		"function":
			var sub3: String = arg.call(1, "list")
			if sub3 == "list":
				return "Functions: " + (", ".join(functions.keys())
					if not functions.is_empty() else "none loaded")
			return "Run functions via command blocks or /function run <name> (main exec hook)"
	return "Unknown world-content command: /" + cmd

# ---------------------------------------------------------------------------
# Selftest: pure-logic verification of every system above.
# ---------------------------------------------------------------------------
static func selftest() -> Array:
	var failures: Array = []
	var wc: Variant = load("res://scripts/world_content2.gd").new()
	# Seasons: calendar agrees with extras.gd (7d/season, Spring first).
	if season_visual(0.0)["season"] != "Spring" \
			or season_visual(7.0)["season"] != "Summer" \
			or season_visual(14.0)["season"] != "Autumn" \
			or season_visual(21.0)["season"] != "Winter" \
			or season_visual(28.0)["season"] != "Spring":
		failures.append("season calendar wrong")
	var winter := season_visual(24.0)
	if not bool(winter["freeze_water"]) \
			or float(winter["crop_growth"]) >= 1.0 \
			or float(winter["snow_cover"]) < 0.9:
		failures.append("winter visual params wrong")
	if season_precip(24.0, "plains", "rain") != "snow" \
			or season_precip(10.0, "plains", "rain") != "rain" \
			or season_precip(10.0, "hollow", "rain") != "clear":
		failures.append("season precip wrong")
	# Boundary blend is continuous: tint just before/after day 7 close.
	var before: Color = season_visual(6.99)["foliage"]
	var after: Color = season_visual(7.01)["foliage"]
	if absf(before.r - after.r) > 0.05 or absf(before.g - after.g) > 0.05:
		failures.append("season tint pops at boundary")
	# Damped biomes get near-neutral tint.
	var desert: Color = season_visual(17.0, "desert")["foliage"]
	if absf(desert.r - 1.0) > 0.2:
		failures.append("desert season damping too strong")
	if float(season_sun(24.0)["daylight_fraction"]) \
			>= float(season_sun(10.0)["daylight_fraction"]):
		failures.append("winter day should be shorter than summer")
	# Underground biomes: cutoff, determinism, dimension gates.
	if underground_biome_at(42, 100, 40, 100) != "":
		failures.append("underground biome above cutoff")
	var cave := underground_biome_at(42, 500, 12, 500)
	if cave == "" or cave != underground_biome_at(42, 500, 12, 500):
		failures.append("underground biome empty/nondeterministic")
	if underground_biome_at(42, 0, 8, 0, "hollow") != "hushdeep" \
			or underground_biome_at(42, 0, 20, 0, "emberdeep") != "ember_vein":
		failures.append("dimension cave biome gate wrong")
	for key in UNDERGROUND_BIOMES:
		var amb := underground_ambience(key)
		if str(amb["name"]) == "" or float(amb["veil_drain"]) <= 0.0:
			failures.append("underground ambience incomplete: " + key)
	# Structures: placement determinism, locate, blueprints bounded.
	var found := structure_locate("stronghold", 20261218, 8, 8)
	if found.is_empty():
		failures.append("stronghold locate found nothing")
	else:
		var again := structure_locate("stronghold", 20261218, 8, 8)
		if again["origin"] != found["origin"]:
			failures.append("structure locate nondeterministic")
		if Vector2(found["origin"].x - 8, found["origin"].z - 8).length() < 384.0:
			failures.append("stronghold too close to spawn")
	for kind in STRUCTURES:
		var origin := Vector3i(1000, 12, 1000)
		if kind == "buried_treasure":
			origin.y = 21
		var bp := generate_structure(kind, 777, origin)
		if bp.has("error"):
			failures.append("structure gen failed " + kind + ": "
				+ str(bp["error"]))
			continue
		if bp["blocks"].is_empty() \
				or bp["blocks"].size() > MAX_STRUCTURE_BLOCKS:
			failures.append("structure blueprint size wrong: " + kind)
		if bp["chests"].is_empty():
			failures.append("structure has no loot chest: " + kind)
		for chest in bp["chests"]:
			if int(bp["blocks"].get(chest["pos"], -1)) != B_CHEST:
				failures.append("chest not stamped in blueprint: " + kind)
			if chest["loot"].is_empty():
				failures.append("chest loot empty: " + kind)
		var bp2 := generate_structure(kind, 777, origin)
		if bp2["blocks"].size() != bp["blocks"].size() \
				or bp2["chests"].size() != bp["chests"].size():
			failures.append("structure gen nondeterministic: " + kind)
	if not structure_site_ok("monument", SEA_LEVEL - 8, B_SAND) \
			or structure_site_ok("monument", SEA_LEVEL + 5, B_GRASS) \
			or not structure_site_ok("buried_treasure", SEA_LEVEL + 1, B_SAND) \
			or structure_site_ok("buried_treasure", SEA_LEVEL + 1, B_GRASS):
		failures.append("structure site gate wrong")
	# Stamping into chunks: locate a stronghold, stamp its origin
	# chunk + a neighbour, blocks land in-bounds, bedrock survives,
	# re-stamp is byte-identical, far chunk stamps nothing.
	var stamp_found := structure_locate("stronghold", 20261218, 8, 8)
	if not stamp_found.is_empty():
		var origin: Vector3i = stamp_found["origin"]
		var ocx := floori(float(origin.x) / 16.0)
		var ocz := floori(float(origin.z) / 16.0)
		var surface := func(_x: int, _z: int) -> Vector2i:
			return Vector2i(30, B_GRASS)
		var total_stamped := 0
		var saw_chest := false
		for dcx in range(-2, 3):
			for dcz in range(-2, 3):
				var chunk := PackedByteArray()
				chunk.resize(WORLD_HEIGHT * 256)
				for i in range(256):
					chunk[i] = B_BEDROCK
				var rep := stamp_into_chunk(chunk, ocx + dcx,
					ocz + dcz, 20261218, surface)
				total_stamped += int(rep["stamped"])
				for i in range(256):
					if chunk[i] != B_BEDROCK:
						failures.append("stamp ate bedrock")
						break
				if B_CHEST in chunk:
					saw_chest = true
				var again := PackedByteArray()
				again.resize(WORLD_HEIGHT * 256)
				for i in range(256):
					again[i] = B_BEDROCK
				stamp_into_chunk(again, ocx + dcx, ocz + dcz,
					20261218, surface)
				if again != chunk:
					failures.append("structure stamp nondeterministic")
		if total_stamped < 500:
			failures.append("stronghold stamp too small: %d"
				% total_stamped)
		if not saw_chest:
			failures.append("stamped stronghold has no chest block")
		var far := PackedByteArray()
		far.resize(WORLD_HEIGHT * 256)
		var far_rep := stamp_into_chunk(far, ocx + 400, ocz + 400,
			20261218, surface)
		# Far chunk may legitimately hold another structure; only
		# assert the report shape + no crash there.
		if not far_rep.has("stamped"):
			failures.append("far stamp report malformed")
		# Site gate: deep-water surface rejects a stronghold.
		var gated := PackedByteArray()
		gated.resize(WORLD_HEIGHT * 256)
		var gated_rep := stamp_into_chunk(gated, ocx, ocz, 20261218,
			func(_x: int, _z: int) -> Vector2i:
				return Vector2i(4, B_SAND))
		for entry in gated_rep["structures"]:
			if str(entry["kind"]) == "stronghold":
				failures.append("site gate let stronghold stamp")
	# Command blocks/functions: validation, chain, conditional, caps.
	if validate_command_line("say hi") != "" \
			or validate_command_line("rm -rf /") == "" \
			or validate_command_line("say a\nsay b") == "":
		failures.append("command validation wrong")
	var parsed := parse_function("# comment\nsay one\n\ntp @s 1 2 3\n")
	if parsed.has("error") or parsed["lines"].size() != 2:
		failures.append("function parse wrong")
	if not parse_function("os_execute rm").has("error"):
		failures.append("function accepted disallowed verb")
	var ran_lines: Array = []
	var exec_fn := func(line: String, _pos: Vector3i = Vector3i.ZERO) -> Dictionary:
		ran_lines.append(line)
		return {"ok": not line.contains("fail"), "output": line}
	wc.function_register("test:inner", "say inner $who")
	wc.function_register("test:outer",
		"say outer\nfunction test:inner\nschedule test:inner 2")
	var fr: Dictionary = wc.function_run("test:outer",
		func(line: String) -> Dictionary:
			return exec_fn.call(line), {"who": "tyler\nsay hacked"})
	if int(fr["ran"]) != 2 or ran_lines.size() != 2 \
			or str(ran_lines[1]).contains("\n"):
		failures.append("function run/macro sanitize wrong: " + str(ran_lines))
	wc.function_register("test:loop", "function test:loop")
	var loop_r: Dictionary = wc.function_run("test:loop",
		func(line: String) -> Dictionary: return exec_fn.call(line))
	if int(loop_r.get("failed", 0)) < 1:
		failures.append("function recursion not capped")
	# Chain: impulse at x=0 -> chain x=1 -> conditional chain x=2.
	wc.command_block_place(Vector3i(0, 30, 0), "say first", "impulse")
	wc.command_block_place(Vector3i(1, 30, 0), "say second", "chain")
	wc.command_block_place(Vector3i(2, 30, 0), "say third", "chain")
	wc.command_blocks[Vector3i(2, 30, 0)]["conditional"] = true
	ran_lines.clear()
	var powered := func(_pos: Vector3i) -> bool: return true
	var tick_r: Dictionary = wc.tick_commands(powered, exec_fn)
	if int(tick_r["executed"]) < 3 or ran_lines.size() < 3 \
			or str(ran_lines[0]) != "say first" \
			or str(ran_lines[2]) != "say third":
		failures.append("command chain order wrong: " + str(ran_lines))
	# Impulse does not refire while held powered.
	ran_lines.clear()
	wc.tick_commands(powered, exec_fn)
	if ran_lines.has("say first"):
		failures.append("impulse refired without rising edge")
	# Dimensions: builtins, register, reject code, portal scale.
	if wc.dimension_list().size() != 3:
		failures.append("builtin dimensions missing")
	var reg: Dictionary = wc.dimension_register({"id": "mod:skylands",
		"name": "Skylands", "generator": "noise", "gravity": 0.5,
		"sky": "#88aaff", "noise": {"base_height": 40, "amplitude": 6}})
	if reg.has("error"):
		failures.append("dimension register failed: " + str(reg))
	elif wc.dimension_height("mod:skylands", 1, 10, 10) < 30:
		failures.append("custom dimension height wrong")
	if not wc.dimension_register({"id": "evil", "script": "x"}).has("error") \
			or not wc.dimension_register(
				{"id": "realm", "generator": "flat"}).has("error") \
			or not wc.dimension_register(
				{"id": "bad gen", "generator": "nope"}).has("error"):
		failures.append("dimension register accepted bad def")
	var portal: Dictionary = wc.dimension_portal_target(
		"realm", "emberdeep", Vector3(800, 30, -400))
	if portal.has("error") or absf(portal["pos"].x - 100.0) > 0.01:
		failures.append("portal coord scale wrong: " + str(portal))
	var round_trip: Dictionary = wc.dimensions_serialize()
	var wc2: Variant = load("res://scripts/world_content2.gd").new()
	var load_r: Dictionary = wc2.dimensions_deserialize(round_trip)
	if int(load_r["loaded"]) != 1 or wc2.dimension_get("mod:skylands").is_empty():
		failures.append("dimension serialize round-trip wrong")
	# Discs: catalog, ref validation, jukebox honesty.
	if disc_catalog().size() != DISCS.size() \
			or disc_by_item(DISC_ITEM_BASE)["id"] != "pine_hymn" \
			or not disc_by_item(9999).is_empty():
		failures.append("disc catalog wrong")
	var fake_hash := "a".repeat(64)
	if wc.disc_set_ref("pine_hymn", "notahash", "").has("error") == false \
			or not wc.disc_set_ref("pine_hymn", fake_hash,
				"https://example.com/x.exe").has("error") \
			or not wc.disc_set_ref("nope", fake_hash, "").has("error"):
		failures.append("disc ref validation too lax")
	if wc.disc_set_ref("pine_hymn", fake_hash,
			"https://blossom.example/" + fake_hash).has("error"):
		failures.append("disc ref rejected valid https ref")
	var listing: Dictionary = wc.disc_listing("pine_hymn")
	var wc3: Variant = load("res://scripts/world_content2.gd").new()
	if wc3.disc_parse_listing(listing).has("error"):
		failures.append("disc listing round-trip wrong")
	var no_audio := func(_id: String) -> bool: return false
	var insert: Dictionary = wc.jukebox_insert(
		Vector3i(5, 30, 5), DISC_ITEM_BASE, no_audio)
	if insert.has("error") or bool(insert["playing"]):
		failures.append("jukebox claimed playback without audio bytes")
	if wc.jukebox_comparator(Vector3i(5, 30, 5)) != 1:
		failures.append("jukebox comparator wrong")
	var eject: Dictionary = wc.jukebox_eject(Vector3i(5, 30, 5))
	if int(eject.get("item_id", 0)) != DISC_ITEM_BASE:
		failures.append("jukebox eject lost the disc")
	# Trims/cosmetics: cosmetic-only guarantee.
	var armor := {"item": 500, "slot": "chestplate", "defense": 8,
		"durability": 240}
	var trimmed := apply_trim(armor, "pine", "gold")
	if trimmed.has("error") \
			or int(trimmed["armor"]["defense"]) != 8 \
			or int(trimmed["armor"]["durability"]) != 240 \
			or armor.has("trim"):
		failures.append("trim mutated stats or original")
	if not apply_trim(armor, "nope", "gold").has("error") \
			or not apply_trim({"slot": "hand"}, "pine", "gold").has("error"):
		failures.append("trim validation too lax")
	if wc.cosmetic_equip("cape_pine").has("error") \
			or not wc.cosmetic_equip("nope").has("error"):
		failures.append("cosmetic equip wrong")
	wc.cosmetic_equip("cape_ember") # same slot replaces
	if str(wc.cosmetics_equipped.get("cape", "")) != "cape_ember":
		failures.append("cosmetic slot replace wrong")
	# Command surface against a null main (guarded access).
	if not str(wc.handle_command("season", PackedStringArray(["season"]),
			null)).contains("Spring"):
		failures.append("season command wrong")
	if not str(wc.handle_command("dimension",
			PackedStringArray(["dimension", "list"]), null)) \
			.contains("emberdeep"):
		failures.append("dimension command wrong")
	return failures
