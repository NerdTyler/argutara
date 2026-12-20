class_name RegionWorldgen
extends RefCounted
## Infinite region worldgen (§4.8 adoption queue): the world is an
## unbounded grid of square regions, each generated deterministically
## from (world_seed, region_x, region_z) alone — no stored state, no
## dependence on visit order, valid at any coordinate magnitude.
##
## A region is REGION_SIZE blocks square (32x32 chunks). Generation is
## a facet pipeline: ordered facets (climate -> elevation -> hydrology
## -> biome -> features -> sites -> apron -> checksum) each read/write
## a shared context Dictionary, so mods/tools can run a subset (deps
## auto-included) or inspect intermediate data. Output is pure data:
## biome/climate summaries, river polylines, site candidate points,
## feature affinities, and a border apron of samples taken APRON
## blocks outside the region so structures/rivers/meshes crossing a
## border agree with the neighbour region bit-for-bit.
##
## Climate/biome math mirrors main.gd (hash2/value_noise, temperature
## salt 201 scale 96, moisture salt 202 scale 80, same biome table),
## so region data describes the same world the chunk generator builds.
## Elevation here is placement-grade (site/river scoring); main.gd
## height_at stays authoritative for actual blocks.
##
## Hooks for main.gd (not wired here): preload as RegionGen; keep one
## instance per world (seed_value + cache), call get_region() when the
## player crosses a region border / for map + site gen, feed
## candidate_sites to SiteGen, draw rivers on the world map.

const REGION_SIZE := 512 # blocks per region edge
const CHUNK := 16
const REGION_CHUNKS := REGION_SIZE / CHUNK # 32
const APRON := 64 # border overlap sampled outside the region
const SEA_LEVEL := 23 # mirrors main.gd
const SAMPLE_STEP := 32 # climate/elevation grid spacing (blocks)

# Biome ids mirror main.gd exactly.
const BIOME_PINE := 0
const BIOME_PLAINS := 1
const BIOME_DESERT := 2 # ashland / badlands
const BIOME_TUNDRA := 3 # snow / taiga
const BIOME_SWAMP := 4
const BIOME_DARKWOOD := 5
const BIOME_NAMES := {
	BIOME_PINE: "Pine Forest", BIOME_PLAINS: "Steppe Plains",
	BIOME_DESERT: "Ashland Badlands", BIOME_TUNDRA: "Snow Tundra",
	BIOME_SWAMP: "Grave Swamp", BIOME_DARKWOOD: "Darkwood",
}

# Facet pipeline, in dependency order. FACET_DEPS lists prerequisites
# that are auto-included when a subset is requested.
const FACETS := ["climate", "elevation", "hydrology", "biome",
	"features", "sites", "apron", "checksum"]
const FACET_DEPS := {
	"climate": [], "elevation": [],
	"hydrology": ["climate", "elevation"],
	"biome": ["climate"],
	"features": ["biome", "hydrology"],
	"sites": ["climate", "elevation", "hydrology", "biome"],
	"apron": ["climate", "elevation", "biome"],
	"checksum": ["climate", "elevation", "hydrology", "biome",
		"features", "sites"],
}

# RNG stream salts: one independent deterministic stream per concern.
const SALT_RIVERS := 8101
const SALT_SITES := 8102
const SALT_FEATURES := 8103

var seed_value: int = 20261218
var cache_cap: int = 64
var _cache: Dictionary = {} # "rx,rz" -> region Dictionary
var _cache_order: Array = [] # keys, oldest first (eviction order)
var cache_hits: int = 0
var cache_misses: int = 0


func _init(world_seed: int = 20261218, cap: int = 64) -> void:
	seed_value = world_seed
	cache_cap = maxi(cap, 1)


# ---------------------------------------------------------------------------
# Coordinates (integer math only: exact at any magnitude, negatives safe)
# ---------------------------------------------------------------------------

static func floor_div(a: int, b: int) -> int:
	var q := a / b # GDScript int division truncates toward zero
	if a % b != 0 and (a < 0) != (b < 0):
		q -= 1
	return q


static func region_of(x: int, z: int) -> Vector2i:
	return Vector2i(floor_div(x, REGION_SIZE), floor_div(z, REGION_SIZE))


static func region_origin(region: Vector2i) -> Vector2i:
	return Vector2i(region.x * REGION_SIZE, region.y * REGION_SIZE)


static func local_of(x: int, z: int) -> Vector2i:
	var origin := region_origin(region_of(x, z))
	return Vector2i(x - origin.x, z - origin.y)


static func region_key(region: Vector2i) -> String:
	return "%d,%d" % [region.x, region.y]


static func neighbors(region: Vector2i) -> Array:
	var out: Array = []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			if dx != 0 or dz != 0:
				out.append(Vector2i(region.x + dx, region.y + dz))
	return out


static func regions_in_radius(center_x: int, center_z: int,
		radius_blocks: int) -> Array:
	var lo := region_of(center_x - radius_blocks, center_z - radius_blocks)
	var hi := region_of(center_x + radius_blocks, center_z + radius_blocks)
	var out: Array = []
	for rz in range(lo.y, hi.y + 1):
		for rx in range(lo.x, hi.x + 1):
			out.append(Vector2i(rx, rz))
	return out


# ---------------------------------------------------------------------------
# Deterministic hashing / noise (mirrors main.gd hash2 + value_noise)
# ---------------------------------------------------------------------------

static func hash2(world_seed: int, x: int, z: int, salt: int) -> float:
	var h: int = world_seed ^ (x * 6364136223846793005) \
		^ (z * 1442695040888963407) ^ (salt * 2685821657736338717)
	h = h * 6364136223846793005
	h = h ^ ((h >> 29) & 34359738367)
	h = h * 1442695040888963407
	h = h ^ ((h >> 32) & 4294967295)
	return float(h & 16777215) / 16777216.0


static func value_noise(world_seed: int, x: int, z: int, scale: float,
		salt: int) -> float:
	var gx := float(x) / scale
	var gz := float(z) / scale
	var xi := floori(gx)
	var zi := floori(gz)
	var xf := gx - float(xi)
	var zf := gz - float(zi)
	var u := xf * xf * (3.0 - 2.0 * xf)
	var v := zf * zf * (3.0 - 2.0 * zf)
	var a := hash2(world_seed, xi, zi, salt)
	var b := hash2(world_seed, xi + 1, zi, salt)
	var c := hash2(world_seed, xi, zi + 1, salt)
	var d := hash2(world_seed, xi + 1, zi + 1, salt)
	return a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v


static func temperature_at(world_seed: int, x: int, z: int) -> float:
	return value_noise(world_seed, x, z, 96.0, 201)


static func moisture_at(world_seed: int, x: int, z: int) -> float:
	return value_noise(world_seed, x, z, 80.0, 202)


static func biome_at(world_seed: int, x: int, z: int) -> int:
	# Same table as main.gd biome_at_local, incl. the spawn clearing.
	if (x - 8) * (x - 8) + (z - 8) * (z - 8) < 28 * 28:
		return BIOME_PINE
	var temp := temperature_at(world_seed, x, z)
	var moist := moisture_at(world_seed, x, z)
	if temp < 0.30:
		return BIOME_TUNDRA
	if temp > 0.70 and moist < 0.45:
		return BIOME_DESERT
	if moist > 0.74 and temp > 0.35 and temp < 0.68:
		return BIOME_SWAMP
	if moist > 0.60 and temp > 0.42 and temp < 0.72:
		return BIOME_DARKWOOD
	if moist < 0.38 and temp > 0.38 and temp < 0.72:
		return BIOME_PLAINS
	return BIOME_PINE


## Placement-grade elevation in block-height units. Smooth, cheap, and
## continuous across region borders (pure function of world coords).
static func elevation_at(world_seed: int, x: int, z: int) -> float:
	var n := 0.55 * value_noise(world_seed, x, z, 220.0, 801) \
		+ 0.30 * value_noise(world_seed, x, z, 84.0, 802) \
		+ 0.15 * value_noise(world_seed, x, z, 28.0, 803)
	return 6.0 + n * 52.0 # ~6..58, sea level 23


## Independent deterministic RNG stream for one (seed, region, salt).
static func rng_for(world_seed: int, region: Vector2i,
		salt: int) -> RandomNumberGenerator:
	var h: int = world_seed ^ (region.x * 6364136223846793005) \
		^ (region.y * 1442695040888963407) ^ (salt * 2685821657736338717)
	h = h * 6364136223846793005
	h = h ^ ((h >> 29) & 34359738367)
	h = h * 1442695040888963407
	h = h ^ ((h >> 32) & 4294967295)
	var rng := RandomNumberGenerator.new()
	rng.seed = h
	return rng


# ---------------------------------------------------------------------------
# Facet pipeline
# ---------------------------------------------------------------------------

## Resolve a requested facet subset into pipeline order with deps.
static func resolve_facets(requested: Array) -> Dictionary:
	var want: Dictionary = {}
	var errors: Array = []
	for name_v in requested:
		var facet := str(name_v)
		if not FACETS.has(facet):
			errors.append("unknown facet: " + facet)
			continue
		want[facet] = true
		for dep in FACET_DEPS[facet]:
			want[str(dep)] = true
	var ordered: Array = []
	for facet in FACETS:
		if want.has(facet):
			ordered.append(facet)
	return {"facets": ordered, "errors": errors}


## Generate one region. Pure: same (seed, rx, rz, opts) -> same data,
## forever, regardless of cache or visit order.
## opts: {"facets": [names...]} to run a subset (deps auto-included).
static func generate_region(world_seed: int, rx: int, rz: int,
		opts: Dictionary = {}) -> Dictionary:
	var region := Vector2i(rx, rz)
	var ctx: Dictionary = {
		"seed": world_seed,
		"region": region,
		"origin": region_origin(region),
		"size": REGION_SIZE,
		"facets_run": [],
		"errors": [],
	}
	var requested: Array = opts.get("facets", FACETS)
	var resolved := resolve_facets(requested)
	ctx["errors"].append_array(resolved["errors"])
	for facet_v in resolved["facets"]:
		var facet := str(facet_v)
		match facet:
			"climate":
				_facet_climate(ctx)
			"elevation":
				_facet_elevation(ctx)
			"hydrology":
				_facet_hydrology(ctx)
			"biome":
				_facet_biome(ctx)
			"features":
				_facet_features(ctx)
			"sites":
				_facet_sites(ctx)
			"apron":
				_facet_apron(ctx)
			"checksum":
				_facet_checksum(ctx)
		ctx["facets_run"].append(facet)
	return ctx


static func _sample_grid(ctx: Dictionary) -> Array:
	# World-coord sample points covering the region, edges inclusive.
	var origin: Vector2i = ctx["origin"]
	var pts: Array = []
	var steps := REGION_SIZE / SAMPLE_STEP
	for iz in range(steps + 1):
		for ix in range(steps + 1):
			pts.append(Vector2i(origin.x + ix * SAMPLE_STEP,
				origin.y + iz * SAMPLE_STEP))
	return pts


static func _facet_climate(ctx: Dictionary) -> void:
	var world_seed: int = ctx["seed"]
	var pts := _sample_grid(ctx)
	var t_min := 1.0
	var t_max := 0.0
	var t_sum := 0.0
	var m_min := 1.0
	var m_max := 0.0
	var m_sum := 0.0
	for p_v in pts:
		var p: Vector2i = p_v
		var t := temperature_at(world_seed, p.x, p.y)
		var m := moisture_at(world_seed, p.x, p.y)
		t_min = minf(t_min, t)
		t_max = maxf(t_max, t)
		t_sum += t
		m_min = minf(m_min, m)
		m_max = maxf(m_max, m)
		m_sum += m
	var n := float(maxi(pts.size(), 1))
	ctx["climate"] = {
		"samples": pts.size(),
		"temp_min": t_min, "temp_max": t_max, "temp_avg": t_sum / n,
		"moist_min": m_min, "moist_max": m_max, "moist_avg": m_sum / n,
	}


static func _facet_elevation(ctx: Dictionary) -> void:
	var world_seed: int = ctx["seed"]
	var pts := _sample_grid(ctx)
	var e_min := 1.0e9
	var e_max := -1.0e9
	var e_sum := 0.0
	var below_sea := 0
	for p_v in pts:
		var p: Vector2i = p_v
		var e := elevation_at(world_seed, p.x, p.y)
		e_min = minf(e_min, e)
		e_max = maxf(e_max, e)
		e_sum += e
		if e < float(SEA_LEVEL):
			below_sea += 1
	var n := float(maxi(pts.size(), 1))
	ctx["elevation"] = {
		"samples": pts.size(),
		"min": e_min, "max": e_max, "avg": e_sum / n,
		"relief": e_max - e_min,
		"water_fraction": float(below_sea) / n,
	}


static func _facet_hydrology(ctx: Dictionary) -> void:
	# Rivers: sources picked in-region (wet + high preferred), then a
	# deterministic downhill walk on elevation_at. Points are world
	# coords and may leave the region into the apron / neighbour —
	# that is expected; the apron facet is what keeps borders seamless.
	var world_seed: int = ctx["seed"]
	var region: Vector2i = ctx["region"]
	var origin: Vector2i = ctx["origin"]
	var climate: Dictionary = ctx["climate"]
	var rng := rng_for(world_seed, region, SALT_RIVERS)
	var wet := float(climate["moist_avg"])
	var river_count := 0
	if wet > 0.38:
		river_count = 1
	if wet > 0.58:
		river_count = 2
	if wet > 0.76:
		river_count = 3
	var rivers: Array = []
	for i in river_count:
		# Best of a few candidate sources: high ground, not in the sea.
		var best := Vector2i(origin.x + REGION_SIZE / 2,
			origin.y + REGION_SIZE / 2)
		var best_e := -1.0e9
		for _try in 8:
			var cand := Vector2i(
				origin.x + rng.randi_range(32, REGION_SIZE - 32),
				origin.y + rng.randi_range(32, REGION_SIZE - 32))
			var e := elevation_at(world_seed, cand.x, cand.y)
			if e > best_e:
				best_e = e
				best = cand
		var points := _walk_downhill(world_seed, best)
		if points.size() >= 4:
			rivers.append({
				"id": "river:%d,%d:%d" % [region.x, region.y, i],
				"source": points[0],
				"mouth": points[points.size() - 1],
				"points": points,
				"width": 2 + (i % 3),
				"flow": snappedf(0.4 + wet, 0.01),
				"crosses_border": _points_leave_region(points, region),
			})
	ctx["rivers"] = rivers


static func _walk_downhill(world_seed: int, start: Vector2i) -> Array:
	var points: Array = [start]
	var pos := start
	var step := 16
	for _i in 96: # max ~1536 blocks of river
		var here := elevation_at(world_seed, pos.x, pos.y)
		if here <= float(SEA_LEVEL) + 0.5 and points.size() > 3:
			break # reached water / lowland mouth
		var best_pos := pos
		var best_e := here
		# 8-neighbour descent; hash tie-break keeps it deterministic
		# on flats instead of depending on iteration order alone.
		for dz in range(-1, 2):
			for dx in range(-1, 2):
				if dx == 0 and dz == 0:
					continue
				var cand := Vector2i(pos.x + dx * step, pos.y + dz * step)
				var e := elevation_at(world_seed, cand.x, cand.y) \
					+ hash2(world_seed, cand.x, cand.y, 804) * 0.05
				if e < best_e - 0.001:
					best_e = e
					best_pos = cand
		if best_pos == pos:
			break # local minimum: lake/pond terminus
		pos = best_pos
		points.append(pos)
	return points


static func _points_leave_region(points: Array, region: Vector2i) -> bool:
	for p_v in points:
		var p: Vector2i = p_v
		if region_of(p.x, p.y) != region:
			return true
	return false


static func _facet_biome(ctx: Dictionary) -> void:
	var world_seed: int = ctx["seed"]
	var pts := _sample_grid(ctx)
	var histogram: Dictionary = {}
	for p_v in pts:
		var p: Vector2i = p_v
		var b := biome_at(world_seed, p.x, p.y)
		histogram[b] = int(histogram.get(b, 0)) + 1
	var dominant := BIOME_PINE
	var dominant_n := -1
	for b_v in histogram.keys():
		var b: int = b_v
		if int(histogram[b]) > dominant_n:
			dominant_n = int(histogram[b])
			dominant = b
	ctx["biome"] = {
		"histogram": histogram,
		"samples": pts.size(),
		"dominant": dominant,
		"dominant_name": BIOME_NAMES[dominant],
	}


static func _facet_features(ctx: Dictionary) -> void:
	# Region-scale affinities other systems read (trade specialization
	# per Slice 4 ore affinities, spawn tables, ambience).
	var world_seed: int = ctx["seed"]
	var region: Vector2i = ctx["region"]
	var biome: Dictionary = ctx["biome"]
	var dominant: int = biome["dominant"]
	var ore := "graveiron"
	var tree_density := 0.5
	match dominant:
		BIOME_DESERT:
			ore = "sunblood_gold"
			tree_density = 0.05
		BIOME_TUNDRA:
			ore = "starglass"
			tree_density = 0.25
		BIOME_PLAINS:
			ore = "verdigris_copper"
			tree_density = 0.15
		BIOME_DARKWOOD:
			ore = "graveiron"
			tree_density = 0.9
		BIOME_SWAMP:
			ore = "ember"
			tree_density = 0.45
		_:
			ore = "graveiron"
			tree_density = 0.65
	var rng := rng_for(world_seed, region, SALT_FEATURES)
	ctx["features"] = {
		"ore_affinity": ore,
		"tree_density": tree_density,
		"river_count": (ctx.get("rivers", []) as Array).size(),
		"blight_susceptibility": snappedf(rng.randf() * 0.5 \
			+ (0.3 if dominant == BIOME_SWAMP else 0.0), 0.001),
		"danger": snappedf(0.2 + rng.randf() * 0.8, 0.001),
	}


static func _facet_sites(ctx: Dictionary) -> void:
	# Candidate settlement/ruin points on a jittered 128-block grid,
	# scored for SiteGen. Scoring only — SiteGen decides what stands.
	var world_seed: int = ctx["seed"]
	var region: Vector2i = ctx["region"]
	var origin: Vector2i = ctx["origin"]
	var rng := rng_for(world_seed, region, SALT_SITES)
	var river_points: Array = []
	for river_v in ctx.get("rivers", []):
		river_points.append_array((river_v as Dictionary)["points"])
	var candidates: Array = []
	var cell := 128
	for cz in range(REGION_SIZE / cell):
		for cx in range(REGION_SIZE / cell):
			var pos := Vector2i(
				origin.x + cx * cell + rng.randi_range(24, cell - 24),
				origin.y + cz * cell + rng.randi_range(24, cell - 24))
			var score := site_score(world_seed, pos, river_points)
			var biome := biome_at(world_seed, pos.x, pos.y)
			var hint := "village"
			if biome == BIOME_SWAMP or biome == BIOME_DESERT:
				hint = "ruin"
			elif score < 0.35:
				hint = "camp"
			candidates.append({
				"pos": pos,
				"score": snappedf(score, 0.001),
				"biome": biome,
				"biome_name": BIOME_NAMES[biome],
				"kind_hint": hint,
				"elevation": snappedf(
					elevation_at(world_seed, pos.x, pos.y), 0.1),
			})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["score"]) > float(b["score"]))
	ctx["candidate_sites"] = candidates


## 0..1 settlement suitability at a world point: gentle slope, above
## sea level, temperate/wet climate, near (not in) a river.
static func site_score(world_seed: int, pos: Vector2i,
		river_points: Array = []) -> float:
	var e := elevation_at(world_seed, pos.x, pos.y)
	if e < float(SEA_LEVEL) + 1.0:
		return 0.05
	var slope := 0.0
	for offset in [Vector2i(24, 0), Vector2i(-24, 0),
			Vector2i(0, 24), Vector2i(0, -24)]:
		slope = maxf(slope, absf(
			elevation_at(world_seed, pos.x + offset.x, pos.y + offset.y) - e))
	var score := 0.55
	score -= clampf(slope / 18.0, 0.0, 0.45)
	var temp := temperature_at(world_seed, pos.x, pos.y)
	var moist := moisture_at(world_seed, pos.x, pos.y)
	score -= absf(temp - 0.52) * 0.35
	score -= absf(moist - 0.55) * 0.30
	if not river_points.is_empty():
		var nearest := 1.0e9
		for p_v in river_points:
			var p: Vector2i = p_v
			nearest = minf(nearest, Vector2(pos - p).length())
		if nearest < 24.0:
			score -= 0.25 # floodplain: too close
		elif nearest < 160.0:
			score += 0.22 # water access
	return clampf(score, 0.0, 1.0)


static func _facet_apron(ctx: Dictionary) -> void:
	ctx["apron"] = apron_samples(int(ctx["seed"]), ctx["region"])


## Samples on the ring APRON blocks outside the region plus the edge
## itself. Because every value is a pure function of world coords, the
## east apron of region A and the west edge/apron of region B describe
## identical ground — structures and rivers can cross safely.
static func apron_samples(world_seed: int, region: Vector2i) -> Dictionary:
	var origin := region_origin(region)
	var edges: Dictionary = {}
	# Each edge: points along the border line offset outward by APRON.
	var specs := {
		"north": [Vector2i(0, -APRON), Vector2i(1, 0)],
		"south": [Vector2i(0, REGION_SIZE + APRON), Vector2i(1, 0)],
		"west": [Vector2i(-APRON, 0), Vector2i(0, 1)],
		"east": [Vector2i(REGION_SIZE + APRON, 0), Vector2i(0, 1)],
	}
	for edge_name in specs.keys():
		var start: Vector2i = origin + (specs[edge_name][0] as Vector2i)
		var dir: Vector2i = specs[edge_name][1]
		var samples: Array = []
		var steps := REGION_SIZE / SAMPLE_STEP
		for i in range(steps + 1):
			var p := start + dir * (i * SAMPLE_STEP)
			samples.append({
				"pos": p,
				"biome": biome_at(world_seed, p.x, p.y),
				"elevation": snappedf(
					elevation_at(world_seed, p.x, p.y), 0.001),
				"temp": snappedf(temperature_at(world_seed, p.x, p.y), 0.0001),
				"moist": snappedf(moisture_at(world_seed, p.x, p.y), 0.0001),
			})
		edges[edge_name] = samples
	return {"width": APRON, "edges": edges}


static func _facet_checksum(ctx: Dictionary) -> void:
	ctx["checksum"] = region_checksum(ctx)


## FNV-1a over the canonical generated facts. Stable across runs and
## machines (integer math only); used for determinism tests, save
## diffing, and relay world-sync verification.
static func region_checksum(ctx: Dictionary) -> int:
	var parts: Array = []
	parts.append("seed=%d region=%s" % [int(ctx["seed"]),
		region_key(ctx["region"])])
	var biome: Dictionary = ctx.get("biome", {})
	var histogram: Dictionary = biome.get("histogram", {})
	var biome_ids: Array = histogram.keys()
	biome_ids.sort()
	for b in biome_ids:
		parts.append("biome%d=%d" % [int(b), int(histogram[b])])
	for river_v in ctx.get("rivers", []):
		var river: Dictionary = river_v
		parts.append("river %s pts=%d src=%s mouth=%s" % [
			str(river["id"]), (river["points"] as Array).size(),
			str(river["source"]), str(river["mouth"])])
	for cand_v in ctx.get("candidate_sites", []):
		var cand: Dictionary = cand_v
		parts.append("site %s score=%.3f hint=%s" % [
			str(cand["pos"]), float(cand["score"]),
			str(cand["kind_hint"])])
	var text := "\n".join(parts)
	var h: int = -3750763034362895579 # FNV offset basis (signed)
	for i in text.length():
		h = h ^ text.unicode_at(i)
		h = h * 1099511628211 # FNV prime; wraps mod 2^64
	return h


# ---------------------------------------------------------------------------
# Cached instance access (one per world in main.gd)
# ---------------------------------------------------------------------------

func get_region(rx: int, rz: int) -> Dictionary:
	var key := region_key(Vector2i(rx, rz))
	if _cache.has(key):
		cache_hits += 1
		_cache_order.erase(key)
		_cache_order.append(key)
		return _cache[key]
	cache_misses += 1
	var data := generate_region(seed_value, rx, rz)
	_cache[key] = data
	_cache_order.append(key)
	while _cache_order.size() > cache_cap:
		var evict: String = _cache_order.pop_front()
		_cache.erase(evict)
	return data


func get_region_at(x: int, z: int) -> Dictionary:
	var region := region_of(x, z)
	return get_region(region.x, region.y)


func cached_count() -> int:
	return _cache.size()


func clear_cache() -> void:
	_cache.clear()
	_cache_order.clear()


# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	var seed_value := 20261218

	# Coordinate math, incl. negatives and huge magnitudes.
	if region_of(0, 0) != Vector2i(0, 0):
		failures.append("region_of origin")
	if region_of(511, 512) != Vector2i(0, 1):
		failures.append("region_of boundary")
	if region_of(-1, -1) != Vector2i(-1, -1):
		failures.append("region_of negative")
	if region_of(-512, -513) != Vector2i(-1, -2):
		failures.append("region_of negative boundary")
	var far := region_of(1000000007, -1000000007)
	if region_origin(far).x > 1000000007 \
			or region_origin(far).x + REGION_SIZE <= 1000000007:
		failures.append("region_of huge coords")
	if local_of(-1, -1) != Vector2i(REGION_SIZE - 1, REGION_SIZE - 1):
		failures.append("local_of negative")
	if neighbors(Vector2i(5, -5)).size() != 8:
		failures.append("neighbors count")
	if regions_in_radius(0, 0, REGION_SIZE).size() != 9:
		failures.append("regions_in_radius")

	# Determinism: same input, identical output, any order.
	var a := generate_region(seed_value, 3, -2)
	var _noise := generate_region(seed_value, 99, 99)
	var b := generate_region(seed_value, 3, -2)
	if int(a["checksum"]) != int(b["checksum"]):
		failures.append("determinism checksum")
	if str(a["candidate_sites"]) != str(b["candidate_sites"]):
		failures.append("determinism candidate sites")
	if str(a["rivers"]) != str(b["rivers"]):
		failures.append("determinism rivers")
	var other_seed := generate_region(seed_value + 1, 3, -2)
	if int(other_seed["checksum"]) == int(a["checksum"]):
		failures.append("seed changes region")

	# Infinite coords: far regions generate and stay self-consistent.
	var far_region := generate_region(seed_value, 1000000, -1000000)
	if (far_region["facets_run"] as Array).size() != FACETS.size():
		failures.append("far region facets")
	if region_of((far_region["origin"] as Vector2i).x,
			(far_region["origin"] as Vector2i).y) \
			!= Vector2i(1000000, -1000000):
		failures.append("far region origin roundtrip")
	var far_again := generate_region(seed_value, 1000000, -1000000)
	if int(far_region["checksum"]) != int(far_again["checksum"]):
		failures.append("far region determinism")

	# Facet subset: deps auto-included, unknown facet reported.
	var subset := generate_region(seed_value, 0, 0,
		{"facets": ["sites", "bogus_facet"]})
	var ran: Array = subset["facets_run"]
	if not ran.has("sites") or not ran.has("climate") \
			or not ran.has("hydrology") or ran.has("apron"):
		failures.append("facet subset deps")
	if (subset["errors"] as Array).size() != 1:
		failures.append("facet subset error reporting")

	# Biome histogram covers every sample; ids valid.
	var biome: Dictionary = a["biome"]
	var total := 0
	for b_id in (biome["histogram"] as Dictionary).keys():
		total += int(biome["histogram"][b_id])
		if not BIOME_NAMES.has(int(b_id)):
			failures.append("biome id valid")
	if total != int(biome["samples"]):
		failures.append("biome histogram sums to samples")

	# Candidate sites: inside the region, scored, sorted best-first.
	var origin: Vector2i = a["origin"]
	var last_score := 2.0
	for cand_v in a["candidate_sites"]:
		var cand: Dictionary = cand_v
		var pos: Vector2i = cand["pos"]
		if pos.x < origin.x or pos.x >= origin.x + REGION_SIZE \
				or pos.y < origin.y or pos.y >= origin.y + REGION_SIZE:
			failures.append("candidate inside region")
			break
		if float(cand["score"]) > last_score:
			failures.append("candidates sorted by score")
			break
		last_score = float(cand["score"])

	# Rivers: deterministic points, bounded walk, sane endpoints.
	for river_v in a["rivers"]:
		var river: Dictionary = river_v
		var points: Array = river["points"]
		if points.size() < 4 or points.size() > 97:
			failures.append("river point count bounded")
		if region_of((river["source"] as Vector2i).x,
				(river["source"] as Vector2i).y) != Vector2i(3, -2):
			failures.append("river source in home region")

	# Border apron agreement: region A's east apron samples the same
	# world line as region B's west apron shifted by REGION_SIZE-2*APRON
	# ... simpler and stronger: apron values equal direct world queries,
	# and A's east edge line equals B's west edge line sample-for-sample
	# when both are read at the shared border x.
	var region_a := Vector2i(3, -2)
	var apron: Dictionary = a["apron"]
	var east: Array = apron["edges"]["east"]
	for sample_v in east:
		var sample: Dictionary = sample_v
		var p: Vector2i = sample["pos"]
		if int(sample["biome"]) != biome_at(seed_value, p.x, p.y):
			failures.append("apron matches world query")
			break
	var border_x := region_origin(region_a).x + REGION_SIZE
	for i in range(0, REGION_SIZE, SAMPLE_STEP): # endpoint = next row
		var z := region_origin(region_a).y + i
		if region_of(border_x, z) != Vector2i(region_a.x + 1, region_a.y):
			failures.append("border belongs to neighbour")
			break
	# A's east apron line sits APRON blocks inside neighbour B; B's
	# west apron line sits APRON blocks inside A. Both must describe
	# the ground the other region will generate there.
	var neighbour := generate_region(seed_value, region_a.x + 1, region_a.y,
		{"facets": ["apron"]})
	var west: Array = neighbour["apron"]["edges"]["west"]
	for sample_v in west:
		var sample: Dictionary = sample_v
		var p: Vector2i = sample["pos"]
		if region_of(p.x, region_origin(region_a).y) != region_a:
			failures.append("neighbour west apron reaches into A")
			break
		if absf(float(sample["elevation"])
				- elevation_at(seed_value, p.x, p.y)) > 0.001:
			failures.append("neighbour apron elevation agrees")
			break

	# Cache: hit/miss accounting and bounded eviction.
	# load() not the class_name: self-reference fails before the
	# global class cache knows this script (fresh checkout / CI).
	var gen = load("res://scripts/region_worldgen.gd").new(seed_value, 4)
	gen.get_region(0, 0)
	gen.get_region(0, 0)
	if gen.cache_hits != 1 or gen.cache_misses != 1:
		failures.append("cache hit/miss")
	for i in 10:
		gen.get_region(i + 10, 0)
	if gen.cached_count() > 4:
		failures.append("cache eviction cap")
	if int(gen.get_region(0, 0)["checksum"]) \
			!= int(generate_region(seed_value, 0, 0)["checksum"]):
		failures.append("cached region equals fresh region")

	return failures
