class_name WorldLife
extends RefCounted
## World life (Lane C, 2026-12-19): standalone, main.gd-free module
## closing three do-it-all gaps (docs/DO_IT_ALL.md, docs/WORLD_LIFE.md):
##   1. River carving: region_worldgen hydrology polylines become
##      deterministic chunk-local block edits (channel, depth profile,
##      banks, bed, flow) that never overwrite player edits.
##   2. NPC dialogue: data-driven dialogue trees, barks, rumors and
##      per-NPC memory, plus ECS citizen body spawn/despawn/seed plan
##      data (pure dictionaries main.gd applies; no nodes built here
##      except the optional ambience rig in section 4).
##   3. Ambience audio: synthesized seamless loop streams + one-shots
##      for every polish_systems ambience channel, and a mixer plan /
##      rig driven by PolishSystems gains, events and captions.
##
## Nothing here is wired into the live game yet. main.gd preloads this
## as WorldLife, keeps ONE instance per world (river/region/profile
## caches + ambience rig state live on it), and applies the returned
## plans. Every pure function is headless-selftestable; selftest()
## returns a failures Array like the other lane modules.
##
## Determinism rules (all sections): no global RNG, no wall clock.
## Variation comes from hash2(seed, x, z, salt) / stable string hashes
## and explicit day/time arguments, so server, client, replay and
## chunk-border neighbours derive identical results.

const RegionGen := preload("res://scripts/region_worldgen.gd")
const Polish := preload("res://scripts/polish_systems.gd")

# Block ids mirror main.gd exactly (only the ones carving writes).
const B_AIR := 0
const B_GRASS := 1
const B_DIRT := 2
const B_SAND := 6
const B_SNOW := 12
const B_MUD := 13
const B_ASHEN_CLAY := 14
const B_GRAVEL := 15
const B_WATER := 95
const B_ICE := 97
const B_KELP := 98

const CHUNK := 16
const WORLD_HEIGHT := 64 # mirrors main.gd HEIGHT
const SEA_LEVEL := 23 # mirrors main.gd / region_worldgen

# Biome ids mirror main.gd / region_worldgen exactly.
const BIOME_PINE := 0
const BIOME_PLAINS := 1
const BIOME_DESERT := 2
const BIOME_TUNDRA := 3
const BIOME_SWAMP := 4
const BIOME_DARKWOOD := 5

const SALT_BED := 8301
const SALT_BANK := 8302
const SALT_KELP := 8303
const SALT_PERSONALITY := 8310
const SALT_RUMOR := 8320
const SALT_BARK := 8330


## Same hash family as region_worldgen.hash2 / main.gd hash2.
static func hash2(world_seed: int, x: int, z: int, salt: int) -> float:
	var h: int = world_seed ^ (x * 6364136223846793005) \
		^ (z * 1442695040888963407) ^ (salt * 2685821657736338717)
	h = h * 6364136223846793005
	h = h ^ ((h >> 29) & 34359738367)
	h = h * 1442695040888963407
	h = h ^ ((h >> 32) & 4294967295)
	return float(h & 16777215) / 16777216.0


## Stable 0..1 hash of a string key + salt (NPC keys, rumor ids).
## FNV-1a over UTF-8; identical on every machine/run.
static func hash_key(key: String, salt: int = 0) -> float:
	var h: int = -3750763034362895579 ^ (salt * 1099511628211)
	var bytes := key.to_utf8_buffer()
	for i in bytes.size():
		h = h ^ bytes[i]
		h = h * 1099511628211
	return float(h & 16777215) / 16777216.0


# ===========================================================================
# 1. Rivers: region polylines -> chunk-local carve plan
# ===========================================================================
# Input river dicts are region_worldgen hydrology output verbatim:
#   {id, source: Vector2i, mouth: Vector2i, points: [Vector2i world],
#    width: 2..4, flow: ~0.4..1.4, crosses_border: bool}
# Points sit ~16 blocks apart, source first, mouth last (downhill).
#
# Pipeline: prepare_river() densifies one polyline and grades a water
# level along it from main's height_fn (slope-limited, so the surface
# steps down like a stream instead of tunnelling through rises or
# floating over dips). river_chunk_plan() then resolves every column
# of one chunk against the prepared rivers and emits block edits.
# Both are pure functions of (seed, river, height_fn, chunk): the
# same column resolves identically from either neighbouring chunk,
# which is what makes borders seamless. Prepared profiles are cached
# on the instance (keyed seed|river id); call clear_caches() when the
# world seed changes.
#
# Player-edit protection is explicit, two layers deep:
#   * opts.protected (Dictionary with Vector3i keys, or Array of
#     Vector3i) / opts.protect_fn(Callable(pos) -> bool): matching
#     edits are dropped from the plan and counted in stats, so a
#     bridge over the river, a dam, or a house on the bank survives
#     even when the plan is applied to a live chunk.
#   * Wiring order: stamp into chunk data BEFORE main overlays its
#     edits dict (generate_chunk already does this for site stamps),
#     so edits win even if the caller forgets the protected set.
# Carving writes only generated terrain: channel air-clear, water,
# bed and bank reskin. It never writes above the terrain surface
# except clearing the channel column, and never below y=1.

const RIVER_SAMPLE_STEP := 4.0 # blocks between graded level samples
const RIVER_MAX_SLOPE := 1.0 / 6.0 # water level change per block
const RIVER_BANK_WIDTH := 1.6 # bank ring width beyond the channel
const RIVER_REGION_CACHE_CAP := 128
const RIVER_PROFILE_CACHE_CAP := 256

var _region_rivers: Dictionary = {} # "seed:rx,rz" -> [river dicts]
var _region_rivers_order: Array = []
var _prepared: Dictionary = {} # "seed|river_id" -> prepared dict
var _prepared_order: Array = []


func clear_caches() -> void:
	_region_rivers.clear()
	_region_rivers_order.clear()
	_prepared.clear()
	_prepared_order.clear()


## Rivers that can touch chunk (cx, cz), from cached hydrology facets
## of the surrounding regions. Real rivers run 4-11 polyline points
## (~48-160 blocks), so radius_regions=1 (3x3) covers them; the walk
## cap allows ~1536 blocks in theory, so pass 2 if a seed ever grows
## a monster river and accept the extra cached facet work (~3.5 ms
## per uncached region, measured; zero once cached).
func rivers_for_chunk(world_seed: int, cx: int, cz: int,
		radius_regions: int = 1) -> Array:
	var center := RegionGen.region_of(cx * CHUNK, cz * CHUNK)
	var chunk_rect := Rect2(cx * CHUNK - 8, cz * CHUNK - 8,
		CHUNK + 16, CHUNK + 16)
	var seen: Dictionary = {}
	var out: Array = []
	for rz in range(center.y - radius_regions,
			center.y + radius_regions + 1):
		for rx in range(center.x - radius_regions,
				center.x + radius_regions + 1):
			for river_v in _rivers_of_region(world_seed, rx, rz):
				var river: Dictionary = river_v
				var rid := str(river.get("id", ""))
				if rid == "" or seen.has(rid):
					continue
				seen[rid] = true
				if _river_bbox(river).intersects(chunk_rect):
					out.append(river)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a["id"]) < str(b["id"]))
	return out


func _rivers_of_region(world_seed: int, rx: int, rz: int) -> Array:
	var key := "%d:%d,%d" % [world_seed, rx, rz]
	if _region_rivers.has(key):
		return _region_rivers[key]
	var data := RegionGen.generate_region(world_seed, rx, rz,
		{"facets": ["hydrology"]})
	var rivers: Array = data.get("rivers", [])
	_region_rivers[key] = rivers
	_region_rivers_order.append(key)
	while _region_rivers_order.size() > RIVER_REGION_CACHE_CAP:
		_region_rivers.erase(_region_rivers_order.pop_front())
	return rivers


static func _river_bbox(river: Dictionary) -> Rect2:
	var points: Array = river.get("points", [])
	if points.is_empty():
		return Rect2()
	var lo: Vector2i = points[0]
	var hi: Vector2i = points[0]
	for p_v in points:
		var p: Vector2i = p_v
		lo.x = mini(lo.x, p.x)
		lo.y = mini(lo.y, p.y)
		hi.x = maxi(hi.x, p.x)
		hi.y = maxi(hi.y, p.y)
	var pad := 8.0
	return Rect2(lo.x - pad, lo.y - pad,
		hi.x - lo.x + pad * 2.0, hi.y - lo.y + pad * 2.0)


## Densify + grade one river. height_fn(x, z) -> int is main's
## height_at_local (authoritative terrain); region elevation_at is
## only placement-grade and must not set water levels.
## Returns {} for a degenerate polyline (<2 points).
static func prepare_river(river: Dictionary, height_fn: Callable,
		opts: Dictionary = {}) -> Dictionary:
	var points: Array = river.get("points", [])
	if points.size() < 2 or not height_fn.is_valid():
		return {}
	var sea := int(opts.get("sea_level", SEA_LEVEL))
	var height := int(opts.get("height", WORLD_HEIGHT))
	var cum: Array = [0.0] # arc length at each polyline point
	var total := 0.0
	for i in range(1, points.size()):
		var a: Vector2i = points[i - 1]
		var b: Vector2i = points[i]
		total += Vector2(b - a).length()
		cum.append(total)
	if total < 1.0:
		return {}
	# Graded water level samples every RIVER_SAMPLE_STEP blocks.
	var sample_count := int(total / RIVER_SAMPLE_STEP) + 1
	var levels: Array = []
	for s in range(sample_count + 1):
		var arc := minf(float(s) * RIVER_SAMPLE_STEP, total)
		var pos := _point_at_arc(points, cum, arc)
		var ground := int(height_fn.call(
			roundi(pos.x), roundi(pos.y)))
		# Water surface one block below the bank top, never below
		# sea level (mouth merges into ocean/lake fill) and never
		# near the world ceiling.
		levels.append(clampf(float(ground - 1),
			float(sea), float(height - 6)))
	# Slope-limit both directions (road grading): the surface may
	# step down/up at most RIVER_MAX_SLOPE, so a terrain rise the
	# region walk did not see becomes a shallow reach, not a tunnel,
	# and a dip becomes a stepped fall, not a floating sheet.
	var max_step := RIVER_MAX_SLOPE * RIVER_SAMPLE_STEP
	for _pass in 3:
		for i in range(1, levels.size()):
			levels[i] = clampf(float(levels[i]),
				float(levels[i - 1]) - max_step,
				float(levels[i - 1]) + max_step)
		for i in range(levels.size() - 2, -1, -1):
			levels[i] = clampf(float(levels[i]),
				float(levels[i + 1]) - max_step,
				float(levels[i + 1]) + max_step)
	# One light smoothing pass, then re-clamp the slope.
	var smoothed: Array = levels.duplicate()
	for i in range(1, levels.size() - 1):
		smoothed[i] = float(levels[i]) * 0.5 \
			+ (float(levels[i - 1]) + float(levels[i + 1])) * 0.25
	levels = smoothed
	for i in range(1, levels.size()):
		levels[i] = clampf(float(levels[i]),
			float(levels[i - 1]) - max_step,
			float(levels[i - 1]) + max_step)
	return {
		"id": str(river.get("id", "")),
		"points": points.duplicate(),
		"cum": cum, "total": total,
		"width": clampi(int(river.get("width", 2)), 1, 6),
		"flow": clampf(float(river.get("flow", 0.8)), 0.0, 2.0),
		"levels": levels,
		"bbox": _river_bbox(river),
	}


static func _point_at_arc(points: Array, cum: Array,
		arc: float) -> Vector2:
	for i in range(1, points.size()):
		if arc <= float(cum[i]) or i == points.size() - 1:
			var seg_len := maxf(float(cum[i]) - float(cum[i - 1]), 0.001)
			var t := clampf((arc - float(cum[i - 1])) / seg_len, 0.0, 1.0)
			var a: Vector2i = points[i - 1]
			var b: Vector2i = points[i]
			return Vector2(a).lerp(Vector2(b), t)
	return Vector2(points[points.size() - 1])


static func _level_at_arc(prepared: Dictionary, arc: float) -> float:
	var levels: Array = prepared["levels"]
	if levels.is_empty():
		return float(SEA_LEVEL)
	var f := clampf(arc / RIVER_SAMPLE_STEP, 0.0,
		float(levels.size() - 1))
	var i := int(f)
	var t := f - float(i)
	if i >= levels.size() - 1:
		return float(levels[levels.size() - 1])
	return lerpf(float(levels[i]), float(levels[i + 1]), t)


## Channel half-width (blocks) at an arc position: narrow spring at
## the source, widening toward the mouth, flow adds a little girth.
static func _half_width_at(prepared: Dictionary, arc: float) -> float:
	var total := float(prepared["total"])
	var base := float(prepared["width"]) * 0.5 \
		+ float(prepared["flow"]) * 0.15
	var source_taper := lerpf(0.55, 1.0,
		clampf(arc / 24.0, 0.0, 1.0))
	var mouth_flare := lerpf(1.0, 1.35,
		clampf((arc - (total - 48.0)) / 48.0, 0.0, 1.0))
	return clampf(base * source_taper * mouth_flare, 0.7, 3.2)


## Centre depth in water cells: width 2-3 streams run 2 deep,
## width 4+ rivers 3 deep. Edge columns shoal to 1 (see plan).
static func _center_depth(prepared: Dictionary) -> int:
	return 3 if int(prepared["width"]) >= 4 else 2


## Resolve one world column against prepared rivers. Returns {} when
## no river touches the column, else the winning candidate:
## {river_id, dist, half_width, arc, water_y, depth, zone:
##  "channel"|"bank", flow_dir: Vector2, flow_speed}
## Winner = most-inside channel (smallest dist - half_width);
## river_id lexical tie-break keeps overlaps deterministic.
static func river_column(x: int, z: int, prepared_rivers: Array,
		chunk_rect: Rect2 = Rect2()) -> Dictionary:
	var best: Dictionary = {}
	var best_score := 1.0e9
	var col := Vector2(x + 0.5, z + 0.5)
	for prep_v in prepared_rivers:
		var prep: Dictionary = prep_v
		if prep.is_empty():
			continue
		var points: Array = prep["points"]
		var cum: Array = prep["cum"]
		for i in range(1, points.size()):
			var a := Vector2(points[i - 1]) + Vector2(0.5, 0.5)
			var b := Vector2(points[i]) + Vector2(0.5, 0.5)
			# Segment bbox reject: only segments that can reach the
			# chunk (or the column) pay the distance math. This is
			# what keeps per-chunk cost flat at any river length.
			var reach := 3.2 + RIVER_BANK_WIDTH + 1.0
			var seg_rect := Rect2(
				minf(a.x, b.x) - reach, minf(a.y, b.y) - reach,
				absf(b.x - a.x) + reach * 2.0,
				absf(b.y - a.y) + reach * 2.0)
			if chunk_rect.size.x > 0.0:
				if not seg_rect.intersects(chunk_rect):
					continue
			elif not seg_rect.has_point(col):
				continue
			var ab := b - a
			var seg_len := maxf(ab.length(), 0.001)
			var t := clampf((col - a).dot(ab) / (seg_len * seg_len),
				0.0, 1.0)
			var nearest := a + ab * t
			var dist := col.distance_to(nearest)
			var arc := float(cum[i - 1]) + seg_len * t
			var half := _half_width_at(prep, arc)
			if dist > half + RIVER_BANK_WIDTH:
				continue
			var score := dist - half
			if score < best_score - 0.0001 or (absf(score - best_score) \
					<= 0.0001 and not best.is_empty() \
					and str(prep["id"]) < str(best["river_id"])):
				best_score = score
				var level := _level_at_arc(prep, arc)
				var slope := (_level_at_arc(prep, maxf(arc - 8.0, 0.0))
					- _level_at_arc(prep, arc + 8.0)) / 16.0
				var ratio := dist / maxf(half, 0.001)
				var depth := 1
				if ratio < 0.45:
					depth = _center_depth(prep)
				elif ratio < 0.8:
					depth = maxi(_center_depth(prep) - 1, 1)
				best = {
					"river_id": str(prep["id"]),
					"dist": dist, "half_width": half, "arc": arc,
					"water_y": int(floor(level)), "level": level,
					"depth": depth,
					"zone": "channel" if dist <= half else "bank",
					"flow_dir": ab / seg_len,
					"flow_speed": float(prep["flow"]) \
						* (0.55 + clampf(slope * 6.0, 0.0, 0.9)),
					"prepared": prep,
				}
	return best


## Query for gameplay/ambience: is (x, z) in or beside a river, how
## deep, which way does it flow. Accepts prepared rivers.
static func river_at(x: int, z: int, prepared_rivers: Array) -> Dictionary:
	var col := river_column(x, z, prepared_rivers)
	if col.is_empty():
		return {"in_river": false, "near_river": false, "dist": -1.0}
	col.erase("prepared")
	col["in_river"] = str(col["zone"]) == "channel"
	col["near_river"] = true
	return col


static func _is_protected(pos: Vector3i, opts: Dictionary) -> bool:
	var protect_fn: Callable = opts.get("protect_fn", Callable())
	if protect_fn.is_valid() and bool(protect_fn.call(pos)):
		return true
	var protected: Variant = opts.get("protected", {})
	if protected is Dictionary:
		return (protected as Dictionary).has(pos)
	if protected is Array:
		return (protected as Array).has(pos)
	return false


static func _bed_block(world_seed: int, x: int, z: int,
		biome: int) -> int:
	var h := hash2(world_seed, x, z, SALT_BED)
	match biome:
		BIOME_SWAMP:
			return B_MUD if h < 0.7 else B_GRAVEL
		BIOME_DESERT:
			return B_SAND if h < 0.75 else B_GRAVEL
		BIOME_TUNDRA:
			return B_GRAVEL if h < 0.8 else B_SAND
		_:
			return B_GRAVEL if h < 0.55 else B_SAND


static func _bank_block(world_seed: int, x: int, z: int,
		biome: int, inner: bool) -> int:
	var h := hash2(world_seed, x, z, SALT_BANK)
	if inner:
		match biome:
			BIOME_SWAMP:
				return B_MUD
			BIOME_DESERT:
				return B_SAND
			BIOME_TUNDRA:
				return B_SNOW if h < 0.4 else B_GRAVEL
			_:
				return B_SAND if h < 0.7 else B_GRAVEL
	match biome:
		BIOME_SWAMP:
			return B_MUD if h < 0.6 else B_DIRT
		BIOME_DESERT:
			return B_SAND if h < 0.6 else B_ASHEN_CLAY
		BIOME_TUNDRA:
			return B_SNOW if h < 0.6 else B_DIRT
		_:
			return B_DIRT if h < 0.55 else B_GRAVEL


## The carve plan for one chunk. Pure: same inputs, same edits,
## sorted by (x, z, y), deduplicated per cell.
##   prepared_rivers: from prepare_river()/prepared_for()
##   height_fn(x, z) -> int   main height_at_local
##   opts: seed, biome_fn(x, z) -> int (optional; bank/bed material,
##     ice, kelp), protected / protect_fn (player edits),
##     dimension ("realm" only; other dimensions return empty),
##     sea_level, height, allow_kelp (default true)
## Returns {chunk, edits: [{pos, local, block, kind, river_id,
##   water_y, depth, flow_dir, flow_speed}], stats: {water, bed,
##   bank, clear, kelp, ice, protected_skipped, columns}}
## kind: water|ice|kelp|bed|bank|clear (clear = AIR above channel).
static func river_chunk_plan(cx: int, cz: int,
		prepared_rivers: Array, height_fn: Callable,
		opts: Dictionary = {}) -> Dictionary:
	var stats := {"water": 0, "bed": 0, "bank": 0, "clear": 0,
		"kelp": 0, "ice": 0, "protected_skipped": 0, "columns": 0}
	var result := {"chunk": Vector2i(cx, cz), "edits": [],
		"stats": stats}
	if str(opts.get("dimension", "realm")) != "realm" \
			or prepared_rivers.is_empty() or not height_fn.is_valid():
		return result
	var world_seed := int(opts.get("seed", 20261218))
	var sea := int(opts.get("sea_level", SEA_LEVEL))
	var height := int(opts.get("height", WORLD_HEIGHT))
	var biome_fn: Callable = opts.get("biome_fn", Callable())
	var allow_kelp := bool(opts.get("allow_kelp", true))
	var chunk_rect := Rect2(cx * CHUNK, cz * CHUNK, CHUNK, CHUNK)
	# Cheap whole-chunk reject + filter before any column work, so
	# far rivers in the prepared list cost nothing per chunk.
	var near_prepared: Array = []
	for prep_v in prepared_rivers:
		if not (prep_v as Dictionary).is_empty() \
				and (prep_v["bbox"] as Rect2).intersects(chunk_rect):
			near_prepared.append(prep_v)
	if near_prepared.is_empty():
		return result
	var edits: Array = []
	for lz in CHUNK:
		for lx in CHUNK:
			var wx := cx * CHUNK + lx
			var wz := cz * CHUNK + lz
			var col := river_column(wx, wz, near_prepared, chunk_rect)
			if col.is_empty():
				continue
			var ground := int(height_fn.call(wx, wz))
			var water_y := int(col["water_y"])
			# Mouth merge: already ocean/lake fill, leave it alone.
			if ground < sea and water_y <= sea:
				continue
			var biome := int(biome_fn.call(wx, wz)) \
				if biome_fn.is_valid() else BIOME_PINE
			stats["columns"] += 1
			var column_edits: Array = []
			if str(col["zone"]) == "channel":
				var depth := int(col["depth"])
				var bed_y := water_y - depth
				# Bed (never bedrock layer).
				if bed_y >= 1:
					column_edits.append([bed_y,
						_bed_block(world_seed, wx, wz, biome), "bed"])
				# Water column bed_y+1 .. water_y.
				for y in range(maxi(bed_y + 1, 1), water_y + 1):
					var block := B_WATER
					var kind := "water"
					if y == water_y and biome == BIOME_TUNDRA:
						block = B_ICE
						kind = "ice"
					elif allow_kelp and y == bed_y + 1 and depth >= 2 \
							and biome not in [BIOME_TUNDRA, BIOME_DESERT] \
							and hash2(world_seed, wx, wz, SALT_KELP) < 0.06:
						block = B_KELP
						kind = "kelp"
					column_edits.append([y, block, kind])
				# Clear generated terrain/trees above the surface so
				# the channel is open. Protected cells (bridges,
				# player builds) are filtered below and survive.
				for y in range(water_y + 1,
						mini(ground, height - 1) + 1):
					column_edits.append([y, B_AIR, "clear"])
			else:
				# Bank ring: reskin gentle banks, beach-fill shallow
				# ones up to water level, leave cliffs alone.
				var inner := float(col["dist"]) \
					<= float(col["half_width"]) + 0.8
				if ground > water_y + 2:
					continue # cliff bank: terrain already reads fine
				if ground < water_y:
					if water_y - ground > 3:
						continue # deep shore: ocean edge, not a bank
					for y in range(ground + 1, water_y + 1):
						column_edits.append([y,
							_bank_block(world_seed, wx, wz, biome, true),
							"bank"])
				else:
					column_edits.append([ground,
						_bank_block(world_seed, wx, wz, biome, inner),
						"bank"])
			for entry_v in column_edits:
				var entry: Array = entry_v
				var pos := Vector3i(wx, int(entry[0]), wz)
				if pos.y < 1 or pos.y >= height:
					continue
				if _is_protected(pos, opts):
					stats["protected_skipped"] += 1
					continue
				stats[str(entry[2])] = int(stats.get(str(entry[2]), 0)) + 1
				edits.append({
					"pos": pos,
					"local": Vector3i(lx, pos.y, lz),
					"block": int(entry[1]),
					"kind": str(entry[2]),
					"river_id": str(col["river_id"]),
					"water_y": water_y,
					"depth": int(col["depth"]),
					"flow_dir": col["flow_dir"],
					"flow_speed": float(col["flow_speed"]),
				})
	edits.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var pa: Vector3i = a["pos"]
		var pb: Vector3i = b["pos"]
		if pa.x != pb.x:
			return pa.x < pb.x
		if pa.z != pb.z:
			return pa.z < pb.z
		return pa.y < pb.y)
	result["edits"] = edits
	return result


## Apply a plan into chunk data (PackedByteArray, main idx layout
## (y*16+z)*16+x). Re-checks protection so a stale plan can never
## overwrite a player edit that landed after planning. Returns
## {applied, protected_skipped}.
static func stamp_river_plan(data: PackedByteArray, cx: int, cz: int,
		plan: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var height := int(opts.get("height", WORLD_HEIGHT))
	var applied := 0
	var skipped := 0
	for edit_v in plan.get("edits", []):
		var edit: Dictionary = edit_v
		var pos: Vector3i = edit["pos"]
		var lx := pos.x - cx * CHUNK
		var lz := pos.z - cz * CHUNK
		if lx < 0 or lx >= CHUNK or lz < 0 or lz >= CHUNK \
				or pos.y < 1 or pos.y >= height:
			continue
		if _is_protected(pos, opts):
			skipped += 1
			continue
		data[(pos.y * CHUNK + lz) * CHUNK + lx] = int(edit["block"])
		applied += 1
	return {"applied": applied, "protected_skipped": skipped}


## Cached prepare_river (instance). Height is a pure function of
## (seed, x, z) in main, so seed|river_id is a safe cache key.
func prepared_for(world_seed: int, river: Dictionary,
		height_fn: Callable, opts: Dictionary = {}) -> Dictionary:
	var key := "%d|%s|%d|%d" % [world_seed,
		str(river.get("id", "")), int(opts.get("sea_level", SEA_LEVEL)),
		int(opts.get("height", WORLD_HEIGHT))]
	if _prepared.has(key):
		return _prepared[key]
	var prep := prepare_river(river, height_fn, opts)
	if prep.is_empty():
		return prep
	_prepared[key] = prep
	_prepared_order.append(key)
	while _prepared_order.size() > RIVER_PROFILE_CACHE_CAP:
		_prepared.erase(_prepared_order.pop_front())
	return prep


## One-call chunk carve for main's generate_chunk/stamp path:
## rivers_for_chunk + cached profiles + plan. opts as in
## river_chunk_plan, plus radius_regions.
func chunk_river_plan(world_seed: int, cx: int, cz: int,
		height_fn: Callable, opts: Dictionary = {}) -> Dictionary:
	var plan_opts := opts.duplicate()
	plan_opts["seed"] = world_seed
	var prepared: Array = []
	for river_v in rivers_for_chunk(world_seed, cx, cz,
			int(opts.get("radius_regions", 1))):
		var prep := prepared_for(world_seed, river_v, height_fn, plan_opts)
		if not prep.is_empty():
			prepared.append(prep)
	return river_chunk_plan(cx, cz, prepared, height_fn, plan_opts)


const RIVER_NAME_A := ["Ash", "Grave", "Pine", "Hollow", "Ember",
	"Stone", "Raven", "Mist", "Barrow", "Fen", "Crow", "Salt",
	"Winter", "Black", "Grey", "Moss", "Dusk", "Vigil", "Cold",
	"Slow"]
const RIVER_NAME_B := ["water", "run", "beck", "flow", "mere",
	"ford", "wash", "thread", "song", "fall"]


## Deterministic river name for dialogue/rumors/map labels.
static func river_name(world_seed: int, river_id: String) -> String:
	var a: String = RIVER_NAME_A[int(hash_key(river_id, world_seed)
		* RIVER_NAME_A.size()) % RIVER_NAME_A.size()]
	var b: String = RIVER_NAME_B[int(hash_key(river_id, world_seed ^ 0x5eed)
		* RIVER_NAME_B.size()) % RIVER_NAME_B.size()]
	return "the " + a + b


# ===========================================================================
# 2. NPC dialogue: trees, barks, rumors, per-NPC memory
# ===========================================================================
# An NPC's social state is one plain-data component main stores in
# EcsRtsim as "dialogue" (JSON-safe, survives body despawn + save):
#   {npc_key, name, job, village, faction, tree: "citizen",
#    personality: {warmth, gossip, greed, piety, courage} 0..1,
#    memory: {affinity -100..100, met_count, last_met_day, flags {},
#      known_rumors: [rumor dicts], topics: [], trades, gifts,
#      offenses, last_bark_at}}
# Dialogue itself is a pure state machine over dictionaries:
# start_dialogue() -> session {node_id, text, choices, memory,
# effects, ended}; choose_dialogue(session, choice_id, ctx) advances.
# Effects are INTENTS main executes (open_trade, quest_hint, ...);
# this module never moves coin or items, so no burned money here.
# ctx carries live facts main knows: {day, hour, weather, season,
# player_name, player_gold, hollowing, rumor (dict), needs, job_state,
# threat_near, village, faction, government, tax_rate, river_name}.

const AFFINITY_HOSTILE := -40
const AFFINITY_FRIEND := 40
const MEMORY_RUMOR_CAP := 12
const MEMORY_TOPIC_CAP := 24

const JOB_TITLES := {
	"farmer": "farmer", "smith": "smith", "miller": "miller",
	"herbalist": "herbalist", "hunter": "hunter", "priest": "priest",
	"merchant": "merchant", "guard": "guard", "miner": "miner",
	"fisher": "fisher", "carpenter": "carpenter",
	"innkeeper": "innkeeper", "villager": "villager",
}


## Stable identity for one roster citizen. Site id + roster index is
## stable across region regeneration; name is a readability suffix.
static func npc_key(site_id: String, index: int, name: String) -> String:
	return "%s:%d:%s" % [site_id, index, name.to_lower()]


## Deterministic personality from identity alone: the same citizen
## is the same person on every client and after every reload.
static func personality_for(key: String, job: String) -> Dictionary:
	var p := {
		"warmth": hash_key(key, SALT_PERSONALITY + 1),
		"gossip": hash_key(key, SALT_PERSONALITY + 2),
		"greed": hash_key(key, SALT_PERSONALITY + 3),
		"piety": hash_key(key, SALT_PERSONALITY + 4),
		"courage": hash_key(key, SALT_PERSONALITY + 5),
	}
	# Profession leans, bounded so identity still shows through.
	match job:
		"merchant":
			p["greed"] = clampf(float(p["greed"]) + 0.25, 0.0, 1.0)
			p["gossip"] = clampf(float(p["gossip"]) + 0.15, 0.0, 1.0)
		"priest":
			p["piety"] = clampf(float(p["piety"]) + 0.35, 0.0, 1.0)
			p["warmth"] = clampf(float(p["warmth"]) + 0.1, 0.0, 1.0)
		"guard":
			p["courage"] = clampf(float(p["courage"]) + 0.3, 0.0, 1.0)
			p["gossip"] = clampf(float(p["gossip"]) - 0.1, 0.0, 1.0)
		"innkeeper":
			p["gossip"] = clampf(float(p["gossip"]) + 0.3, 0.0, 1.0)
			p["warmth"] = clampf(float(p["warmth"]) + 0.15, 0.0, 1.0)
		"herbalist", "hunter", "fisher":
			p["gossip"] = clampf(float(p["gossip"]) - 0.15, 0.0, 1.0)
	return p


static func new_memory() -> Dictionary:
	return {"affinity": 0, "met_count": 0, "last_met_day": -1.0,
		"flags": {}, "known_rumors": [], "topics": [],
		"trades": 0, "gifts": 0, "offenses": 0, "last_bark_at": -1.0e9}


## Build the ECS "dialogue" component for one citizen. npc fields:
## {npc_key, name, job, village, faction}. Existing memory (from a
## save) is preserved when passed in npc.memory.
static func dialogue_component(npc: Dictionary) -> Dictionary:
	var key := str(npc.get("npc_key", ""))
	var job := str(npc.get("job", "villager"))
	var memory: Dictionary = npc.get("memory", {})
	if memory.is_empty():
		memory = new_memory()
	else:
		var merged := new_memory()
		for k in memory.keys():
			merged[k] = memory[k]
		memory = merged
	return {
		"npc_key": key,
		"name": str(npc.get("name", "Villager")),
		"job": job,
		"village": str(npc.get("village", "")),
		"faction": str(npc.get("faction", "")),
		"tree": str(npc.get("tree", "citizen")),
		"personality": npc.get("personality",
			personality_for(key, job)),
		"memory": memory,
	}


static func affinity_tier(affinity: int) -> String:
	if affinity <= AFFINITY_HOSTILE:
		return "hostile"
	if affinity < -10:
		return "cold"
	if affinity < 15:
		return "neutral"
	if affinity < AFFINITY_FRIEND:
		return "warm"
	return "friend"


## Record a social event into memory (returns the mutated copy).
## Events: met, trade, gift, help, insult, theft, attack,
## witnessed_crime, quest_done, rumor_shared. Affinity is clamped;
## flags/topics persist, raw affinity decays via decay_memory().
static func record_event(memory_in: Dictionary, event: String,
		day: float = 0.0, detail: String = "") -> Dictionary:
	var memory := memory_in.duplicate(true)
	var delta := 0
	match event:
		"met":
			memory["met_count"] = int(memory.get("met_count", 0)) + 1
			memory["last_met_day"] = day
		"trade":
			memory["trades"] = int(memory.get("trades", 0)) + 1
			delta = 2
		"gift":
			memory["gifts"] = int(memory.get("gifts", 0)) + 1
			delta = 6
		"help":
			delta = 8
		"quest_done":
			delta = 12
		"rumor_shared":
			delta = 1
		"insult":
			memory["offenses"] = int(memory.get("offenses", 0)) + 1
			delta = -6
		"theft":
			memory["offenses"] = int(memory.get("offenses", 0)) + 1
			delta = -18
		"witnessed_crime":
			memory["offenses"] = int(memory.get("offenses", 0)) + 1
			delta = -12
		"attack":
			memory["offenses"] = int(memory.get("offenses", 0)) + 1
			delta = -35
		_:
			pass
	if delta != 0:
		memory["affinity"] = clampi(
			int(memory.get("affinity", 0)) + delta, -100, 100)
	if detail != "":
		var flags: Dictionary = memory.get("flags", {})
		flags[detail] = true
		memory["flags"] = flags
	return memory


## Affinity drifts toward 0 over absent days (grudges and fondness
## both cool); flags, counts and known rumors never decay. Hostile
## memory cools slower: people remember harm longer than kindness.
static func decay_memory(memory_in: Dictionary,
		days_absent: float) -> Dictionary:
	var memory := memory_in.duplicate(true)
	if days_absent <= 0.0:
		return memory
	var affinity := int(memory.get("affinity", 0))
	var rate := 0.6 if affinity < 0 else 1.2 # points per day
	var cooled := int(round(float(absi(affinity))
		- rate * days_absent))
	cooled = maxi(cooled, 0)
	memory["affinity"] = -cooled if affinity < 0 else cooled
	# Expired rumors are forgotten.
	var today := float(memory.get("last_met_day", 0.0)) + days_absent
	var kept: Array = []
	for rumor_v in memory.get("known_rumors", []):
		if float((rumor_v as Dictionary).get("expires_day", 1.0e9)) \
				>= today:
			kept.append(rumor_v)
	memory["known_rumors"] = kept
	return memory


# --- Dialogue trees (data) -------------------------------------------------
# Node: {text, choices: [{id, label, next, when: {conditions},
#   effects: [{kind, ...}]}]}. next "" ends the conversation.
# "job_topic" is an alias resolved to job_<job> when that node
# exists, else job_default. Conditions (all must hold):
#   min_affinity, max_affinity, met_before (bool), job_in [..],
#   weather_in [..], time_in [day|night|dawn|dusk], flag, not_flag,
#   has_rumor (bool), gold_min, hollowing_max, hunger_max, energy_min
# Effects: affinity {delta}, set_flag {flag}, learn_rumor,
#   open_trade, quest_hint {topic}, end. Main executes; affinity and
#   flags are also applied to session memory here so the tree can
#   branch on them within one conversation.

const DIALOGUE_TREES := {
	"citizen": {
		"greet_stranger": {
			"text": "Hail. I'm {name}, {job} of {village}. We don't get many travellers who aren't tax men or trouble. Which are you?",
			"choices": [
				{"id": "ask_work", "label": "Tell me about your work.",
					"next": "job_topic"},
				{"id": "ask_village", "label": "Tell me about {village}.",
					"next": "village_topic"},
				{"id": "ask_rumor", "label": "Heard anything worth knowing?",
					"next": "rumor_topic", "when": {"has_rumor": true}},
				{"id": "trade", "label": "Let's trade.",
					"next": "trade_topic",
					"when": {"hollowing_max": 60.0}},
				{"id": "bye", "label": "Just passing through.",
					"next": "farewell"},
			],
		},
		"greet_met": {
			"text": "{name} again — well, you again. {village} still stands, and so do I. What brings you back?",
			"choices": [
				{"id": "ask_work", "label": "How's the work?",
					"next": "job_topic"},
				{"id": "ask_village", "label": "How fares {village}?",
					"next": "village_topic"},
				{"id": "ask_rumor", "label": "Any news?",
					"next": "rumor_topic", "when": {"has_rumor": true}},
				{"id": "trade", "label": "Let's trade.",
					"next": "trade_topic",
					"when": {"hollowing_max": 60.0}},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"greet_friend": {
			"text": "There's a face I trust. Come, sit a moment — {village} owes you more than it says aloud.",
			"choices": [
				{"id": "ask_work", "label": "How's the work, truly?",
					"next": "job_topic"},
				{"id": "ask_village", "label": "How fares {village}?",
					"next": "village_topic"},
				{"id": "ask_rumor", "label": "Any news I should hear first?",
					"next": "rumor_topic", "when": {"has_rumor": true}},
				{"id": "trade", "label": "Let's trade — friend's rates.",
					"next": "trade_topic",
					"when": {"hollowing_max": 60.0}},
				{"id": "bye", "label": "Farewell, friend.",
					"next": "farewell_friend"},
			],
		},
		"greet_hostile": {
			"text": "You. {village} remembers what you did, even if you'd rather it didn't. Say your piece and go.",
			"choices": [
				{"id": "apologize", "label": "I came to make amends.",
					"next": "amends_topic",
					"when": {"not_flag": "amends_offered"}},
				{"id": "ask_rumor", "label": "I only want news.",
					"next": "rumor_cold", "when": {"has_rumor": true}},
				{"id": "bye", "label": "I'll go.", "next": "farewell_cold"},
			],
		},
		"job_default": {
			"text": "Work is work. The {faction} takes its tax, the season takes its share, and what's left keeps {village} fed. I do my part.",
			"choices": [
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"job_farmer": {
			"text": "Rye's in, roots are stubborn, and the blight watches the low fields like it owns them. A good rain and a quiet night is all I ask.",
			"choices": [
				{"id": "help_fields", "label": "Any work for a spare pair of hands?",
					"next": "quest_topic",
					"effects": [{"kind": "quest_hint", "topic": "harvest"}]},
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"job_smith": {
			"text": "Graveiron doesn't lie. Heat it, hammer it, it tells you what it is. People could learn. Mind the quench bucket, it bites.",
			"choices": [
				{"id": "help_forge", "label": "Need ore or coal fetched?",
					"next": "quest_topic",
					"effects": [{"kind": "quest_hint", "topic": "ore"}]},
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"job_priest": {
			"text": "The shrine candle stays lit. Whatever you carry — and I can see you carry something — set it down a while. The dead are patient; the living should learn.",
			"choices": [
				{"id": "blessing", "label": "A blessing, then.",
					"next": "blessing_topic",
					"effects": [{"kind": "set_flag", "flag": "blessed"},
						{"kind": "affinity", "delta": 2}]},
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"job_merchant": {
			"text": "Coin talks, friend, and mine says the roads are hungry this season. Buy low from me, sell high to me — either way {village} eats.",
			"choices": [
				{"id": "trade", "label": "Show me your wares.",
					"next": "trade_topic",
					"when": {"hollowing_max": 60.0}},
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"job_guard": {
			"text": "Walls are only as honest as the watch. I walk the claim line, I count the torches, and I sleep light. Trouble usually announces itself — husks don't knock.",
			"choices": [
				{"id": "help_watch", "label": "Need another blade on the line?",
					"next": "quest_topic",
					"effects": [{"kind": "quest_hint", "topic": "patrol"}]},
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"job_herbalist": {
			"text": "Sage for the cough, moonpetal for the dreams, nightshade for — well. We don't talk about nightshade. The swamp gives, if you ask properly and wear boots.",
			"choices": [
				{"id": "help_gather", "label": "Need reagents gathered?",
					"next": "quest_topic",
					"effects": [{"kind": "quest_hint", "topic": "reagents"}]},
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"job_miner": {
			"text": "Down deep the stone changes its mind about being stone. We dig where the graveiron sings and we don't dig where it whispers. That's the whole catechism.",
			"choices": [
				{"id": "help_mine", "label": "Need a hand underground?",
					"next": "quest_topic",
					"effects": [{"kind": "quest_hint", "topic": "delve"}]},
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"job_fisher": {
			"text": "The river provides, when it feels like it. Fish at dawn, mend nets at noon, tell lies about both by dark. Mind the current after rain — {river_name} has teeth then.",
			"choices": [
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"job_innkeeper": {
			"text": "Bed, broth, and everybody's business — that's the house trade. Travellers talk. I listen. Some of what I hear is even true.",
			"choices": [
				{"id": "ask_rumor", "label": "What have travellers said?",
					"next": "rumor_topic", "when": {"has_rumor": true}},
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"village_topic": {
			"text": "{village} answers to the {faction} — {government} rule, {tax_rate}% tax, no arguing with either. We keep the shrine lit, the well clean, and the gate barred after dark. It's enough. Most days it's enough.",
			"choices": [
				{"id": "ask_rumor", "label": "Any news?",
					"next": "rumor_topic", "when": {"has_rumor": true}},
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"rumor_topic": {
			"text": "{rumor}",
			"choices": [
				{"id": "thank_rumor", "label": "Good to know. Thank you.",
					"next": "hub",
					"effects": [{"kind": "learn_rumor"},
						{"kind": "affinity", "delta": 1}]},
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"rumor_cold": {
			"text": "Fine. {rumor} Now go, before the watch wonders why we're talking.",
			"choices": [
				{"id": "bye", "label": "Going.",
					"next": "farewell_cold",
					"effects": [{"kind": "learn_rumor"}]},
			],
		},
		"trade_topic": {
			"text": "Coin on the counter, goods in hand, tax to the {faction} — that's the law and I keep it. Let's see what you've got.",
			"choices": [
				{"id": "open_trade", "label": "Open trade.",
					"next": "hub",
					"effects": [{"kind": "open_trade"}]},
				{"id": "back", "label": "Not now.", "next": "hub"},
			],
		},
		"quest_topic": {
			"text": "Aye, there's work, if your word holds. Ask at the market board — or don't. {village} has buried better promises than yours. No offence.",
			"choices": [
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"blessing_topic": {
			"text": "Then walk lit, and come back whole. That's the whole blessing. The rest is footwork.",
			"choices": [
				{"id": "back", "label": "What else?", "next": "hub"},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"amends_topic": {
			"text": "Amends. Words are cheap here; deeds aren't. Pay what's owed, guard what's threatened, and maybe {village} thaws. Maybe.",
			"choices": [
				{"id": "offer_amends", "label": "I'll make it right.",
					"next": "farewell_cold",
					"effects": [{"kind": "set_flag",
						"flag": "amends_offered"},
						{"kind": "quest_hint", "topic": "amends"}]},
				{"id": "bye", "label": "Another time.",
					"next": "farewell_cold"},
			],
		},
		"hub": {
			"text": "What else, then?",
			"choices": [
				{"id": "ask_work", "label": "About your work.",
					"next": "job_topic"},
				{"id": "ask_village", "label": "About {village}.",
					"next": "village_topic"},
				{"id": "ask_rumor", "label": "Any news?",
					"next": "rumor_topic", "when": {"has_rumor": true}},
				{"id": "trade", "label": "Let's trade.",
					"next": "trade_topic",
					"when": {"hollowing_max": 60.0}},
				{"id": "bye", "label": "Farewell.", "next": "farewell"},
			],
		},
		"farewell": {
			"text": "Walk lit. Mind the dark between torches.",
			"choices": [],
		},
		"farewell_friend": {
			"text": "Come back whole, you hear? {village} keeps a candle for you now.",
			"choices": [],
		},
		"farewell_cold": {
			"text": "Go on, then.",
			"choices": [],
		},
	},
}


static func dialogue_tree(tree_id: String) -> Dictionary:
	return DIALOGUE_TREES.get(tree_id, DIALOGUE_TREES["citizen"])


## Structural validation: every next resolves (incl. job_topic
## alias), choice ids unique per node, greetings exist, every node
## reachable from some greeting, terminal nodes have no choices.
static func validate_dialogue_trees() -> Array:
	var failures: Array = []
	for tree_id in DIALOGUE_TREES.keys():
		var tree: Dictionary = DIALOGUE_TREES[tree_id]
		for greet in ["greet_stranger", "greet_met", "greet_friend",
				"greet_hostile"]:
			if not tree.has(greet):
				failures.append("dialogue %s missing %s" % [tree_id, greet])
		var reachable: Dictionary = {}
		var queue: Array = ["greet_stranger", "greet_met",
			"greet_friend", "greet_hostile"]
		while not queue.is_empty():
			var node_id: String = queue.pop_front()
			if reachable.has(node_id) or not tree.has(node_id):
				continue
			reachable[node_id] = true
			for choice_v in (tree[node_id] as Dictionary).get("choices", []):
				var nxt := str((choice_v as Dictionary).get("next", ""))
				if nxt == "job_topic":
					for job in JOB_TITLES.keys():
						if tree.has("job_" + job):
							queue.append("job_" + job)
					queue.append("job_default")
				elif nxt != "":
					queue.append(nxt)
		for node_id in tree.keys():
			var node: Dictionary = tree[node_id]
			if str(node.get("text", "")) == "":
				failures.append("dialogue %s/%s empty text"
					% [tree_id, node_id])
			if not reachable.has(node_id):
				failures.append("dialogue %s/%s unreachable"
					% [tree_id, node_id])
			var seen_ids: Dictionary = {}
			for choice_v in node.get("choices", []):
				var choice: Dictionary = choice_v
				var cid := str(choice.get("id", ""))
				if cid == "" or seen_ids.has(cid):
					failures.append("dialogue %s/%s bad choice id %s"
						% [tree_id, node_id, cid])
				seen_ids[cid] = true
				var nxt := str(choice.get("next", ""))
				if nxt != "" and nxt != "job_topic" and not tree.has(nxt):
					failures.append("dialogue %s/%s -> missing %s"
						% [tree_id, node_id, nxt])
	return failures


static func _time_band(hour: float) -> String:
	if hour < 5.0 or hour >= 20.0:
		return "night"
	if hour < 8.0:
		return "dawn"
	if hour >= 17.0:
		return "dusk"
	return "day"


static func _conditions_met(when: Dictionary, npc: Dictionary,
		memory: Dictionary, ctx: Dictionary) -> bool:
	var affinity := int(memory.get("affinity", 0))
	if when.has("min_affinity") and affinity < int(when["min_affinity"]):
		return false
	if when.has("max_affinity") and affinity > int(when["max_affinity"]):
		return false
	if when.has("met_before") and bool(when["met_before"]) \
			!= (int(memory.get("met_count", 0)) > 0):
		return false
	if when.has("job_in") and str(npc.get("job", "")) \
			not in (when["job_in"] as Array):
		return false
	if when.has("weather_in") and str(ctx.get("weather", "clear")) \
			not in (when["weather_in"] as Array):
		return false
	if when.has("time_in") and _time_band(float(ctx.get("hour", 12.0))) \
			not in (when["time_in"] as Array):
		return false
	var flags: Dictionary = memory.get("flags", {})
	if when.has("flag") and not bool(flags.get(str(when["flag"]), false)):
		return false
	if when.has("not_flag") and bool(flags.get(str(when["not_flag"]), false)):
		return false
	if when.has("has_rumor"):
		var has := not (ctx.get("rumor", {}) as Dictionary).is_empty() \
			or not (memory.get("known_rumors", []) as Array).is_empty()
		if bool(when["has_rumor"]) != has:
			return false
	if when.has("gold_min") and int(ctx.get("player_gold", 0)) \
			< int(when["gold_min"]):
		return false
	if when.has("hollowing_max") and float(ctx.get("hollowing", 0.0)) \
			> float(when["hollowing_max"]):
		return false
	var needs: Dictionary = ctx.get("needs", {})
	if when.has("hunger_max") and float(needs.get("hunger", 0.0)) \
			> float(when["hunger_max"]):
		return false
	if when.has("energy_min") and float(needs.get("energy", 100.0)) \
			< float(when["energy_min"]):
		return false
	return true


static func _fill_text(text: String, npc: Dictionary,
		ctx: Dictionary) -> String:
	var rumor: Dictionary = ctx.get("rumor", {})
	var values := {
		"name": str(npc.get("name", "Villager")),
		"job": str(JOB_TITLES.get(str(npc.get("job", "villager")),
			str(npc.get("job", "villager")))),
		"village": str(ctx.get("village",
			npc.get("village", "the village"))),
		"faction": str(ctx.get("faction",
			npc.get("faction", "the faction"))),
		"government": str(ctx.get("government", "council")),
		"tax_rate": str(int(ctx.get("tax_rate", 5))),
		"player": str(ctx.get("player_name", "traveller")),
		"river_name": str(ctx.get("river_name", "the river")),
		"rumor": str(rumor.get("text",
			"Nothing worth the breath, today.")),
	}
	var out := text
	for key in values.keys():
		out = out.replace("{" + key + "}", str(values[key]))
	return out


static func _resolve_node(tree: Dictionary, node_id: String,
		npc: Dictionary) -> String:
	if node_id == "job_topic":
		var job_node := "job_" + str(npc.get("job", "villager"))
		return job_node if tree.has(job_node) else "job_default"
	return node_id


static func _present_node(tree: Dictionary, node_id: String,
		npc: Dictionary, memory: Dictionary,
		ctx: Dictionary) -> Dictionary:
	var node: Dictionary = tree.get(node_id, {})
	var choices: Array = []
	for choice_v in node.get("choices", []):
		var choice: Dictionary = choice_v
		if _conditions_met(choice.get("when", {}), npc, memory, ctx):
			choices.append({
				"id": str(choice.get("id", "")),
				"label": _fill_text(str(choice.get("label", "")), npc, ctx),
				"next": str(choice.get("next", "")),
			})
	return {
		"node_id": node_id,
		"text": _fill_text(str(node.get("text", "")), npc, ctx),
		"choices": choices,
		"ended": choices.is_empty(),
	}


## Open a conversation. npc = dialogue component (or npc fields);
## memory is taken from npc.memory unless overridden. Records the
## meeting. Session: {npc, node_id, text, choices, memory, effects,
## history, ended}. Main renders text/choices; on end (or each
## choice) writes session.memory back to the ECS component.
static func start_dialogue(npc_in: Dictionary, ctx: Dictionary,
		memory_in: Dictionary = {}) -> Dictionary:
	var npc := dialogue_component(npc_in)
	var memory: Dictionary = memory_in.duplicate(true) \
		if not memory_in.is_empty() else (npc["memory"] as Dictionary).duplicate(true)
	var day := float(ctx.get("day", 0.0))
	var last_met := float(memory.get("last_met_day", -1.0))
	if last_met >= 0.0 and day > last_met:
		memory = decay_memory(memory, day - last_met)
	var affinity := int(memory.get("affinity", 0))
	var greet := "greet_stranger"
	if affinity <= AFFINITY_HOSTILE:
		greet = "greet_hostile"
	elif affinity >= AFFINITY_FRIEND:
		greet = "greet_friend"
	elif int(memory.get("met_count", 0)) > 0:
		greet = "greet_met"
	memory = record_event(memory, "met", day)
	var tree := dialogue_tree(str(npc.get("tree", "citizen")))
	var presented := _present_node(tree, greet, npc, memory, ctx)
	return {
		"npc": npc, "node_id": greet,
		"text": presented["text"], "choices": presented["choices"],
		"memory": memory, "effects": [], "history": [greet],
		"ended": bool(presented["ended"]),
	}


## Advance a session by choice id. Unknown/filtered choice returns
## the session unchanged with error set. Effects from the chosen
## edge are returned in new_effects and accumulated in
## session.effects; affinity/set_flag/learn_rumor are applied to
## session memory immediately, the rest are main's to execute.
static func choose_dialogue(session_in: Dictionary, choice_id: String,
		ctx: Dictionary) -> Dictionary:
	var session := session_in.duplicate(true)
	session["new_effects"] = []
	session["error"] = ""
	if bool(session.get("ended", false)):
		session["error"] = "dialogue already ended"
		return session
	var npc: Dictionary = session["npc"]
	var memory: Dictionary = session["memory"]
	var tree := dialogue_tree(str(npc.get("tree", "citizen")))
	var node: Dictionary = tree.get(str(session["node_id"]), {})
	var chosen: Dictionary = {}
	for choice_v in node.get("choices", []):
		var choice: Dictionary = choice_v
		if str(choice.get("id", "")) == choice_id \
				and _conditions_met(choice.get("when", {}),
					npc, memory, ctx):
			chosen = choice
			break
	if chosen.is_empty():
		session["error"] = "unknown or unavailable choice: " + choice_id
		return session
	var new_effects: Array = []
	for effect_v in chosen.get("effects", []):
		var effect: Dictionary = (effect_v as Dictionary).duplicate(true)
		new_effects.append(effect)
		match str(effect.get("kind", "")):
			"affinity":
				memory["affinity"] = clampi(int(memory.get("affinity", 0))
					+ int(effect.get("delta", 0)), -100, 100)
			"set_flag":
				var flags: Dictionary = memory.get("flags", {})
				flags[str(effect.get("flag", ""))] = true
				memory["flags"] = flags
			"learn_rumor":
				var rumor: Dictionary = ctx.get("rumor", {})
				if not rumor.is_empty():
					memory = learn_rumor(memory, rumor,
						float(ctx.get("day", 0.0)))
	var topics: Array = memory.get("topics", [])
	if not topics.has(choice_id):
		topics.append(choice_id)
		while topics.size() > MEMORY_TOPIC_CAP:
			topics.pop_front()
		memory["topics"] = topics
	session["memory"] = memory
	session["new_effects"] = new_effects
	var all_effects: Array = session.get("effects", [])
	all_effects.append_array(new_effects)
	session["effects"] = all_effects
	var next_id := _resolve_node(tree, str(chosen.get("next", "")), npc)
	if next_id == "" or not tree.has(next_id):
		session["node_id"] = ""
		session["text"] = ""
		session["choices"] = []
		session["ended"] = true
		return session
	var presented := _present_node(tree, next_id, npc, memory, ctx)
	session["node_id"] = next_id
	session["text"] = presented["text"]
	session["choices"] = presented["choices"]
	session["ended"] = bool(presented["ended"])
	var history: Array = session.get("history", [])
	history.append(next_id)
	session["history"] = history
	return session


## Trade talk + pricing guidance. Main's execute_trade stays
## authoritative for coin/tax; this only says whether they will deal
## and what affinity does to the ask. Refusals mirror main's
## hollowing rule and add a hostile-memory refusal.
static func trade_terms(npc: Dictionary, memory: Dictionary,
		ctx: Dictionary) -> Dictionary:
	var personality: Dictionary = npc.get("personality",
		personality_for(str(npc.get("npc_key", "")),
			str(npc.get("job", "villager"))))
	var affinity := int(memory.get("affinity", 0))
	if float(ctx.get("hollowing", 0.0)) > 60.0:
		return {"refuses": true, "price_mult": 1.0,
			"line": "%s recoils from your Hollowing and refuses to trade."
				% str(npc.get("name", "The villager"))}
	if affinity <= AFFINITY_HOSTILE:
		return {"refuses": true, "price_mult": 1.0,
			"line": "\"Not with you. Not after what you did.\""}
	var mult := 1.0 - clampf(float(affinity), -40.0, 80.0) * 0.0015 \
		+ (float(personality.get("greed", 0.5)) - 0.5) * 0.08
	mult = clampf(mult, 0.85, 1.15)
	var line := "\"Coin on the counter, goods in hand.\""
	if affinity >= AFFINITY_FRIEND:
		line = "\"For you? Friend's rates, and don't tell the tax man.\""
	elif affinity < -10:
		line = "\"Prices are prices. Take it or walk.\""
	return {"refuses": false, "price_mult": snappedf(mult, 0.001),
		"line": line}


# --- Rumors ------------------------------------------------------------------
# Rumors are generated from world FACTS main passes in (site/faction/
# region data), never invented places: absent facts simply produce
# fewer rumors. Each: {id, kind, text, truth 0..1, subject,
# day_created, expires_day}. NPCs know a deterministic subset
# (gossip + job), learn by talking, and spread by gossip_exchange.

static func make_rumors(facts: Dictionary, day: float) -> Array:
	var rumors: Array = []
	var village := str(facts.get("village", ""))
	var faction := str(facts.get("faction", ""))
	var add := func(kind: String, subject: String, text: String,
			truth: float, life_days: float) -> void:
		rumors.append({
			"id": "rumor:%s:%s" % [kind, subject.to_lower()
				.replace(" ", "_")],
			"kind": kind, "subject": subject, "text": text,
			"truth": clampf(truth, 0.0, 1.0),
			"day_created": day, "expires_day": day + life_days,
		})
	if bool(facts.get("contested", false)) and village != "":
		add.call("contested", village,
			"They say %s sits on a contested border now. Two banners, one tax ledger — somebody's soldiers will settle it." % village,
			0.85, 30.0)
	if str(facts.get("ruin_name", "")) != "":
		var blighted := bool(facts.get("blighted", false))
		add.call("ruin", str(facts["ruin_name"]),
			"%s isn't empty, whatever the maps say. %s" % [
				str(facts["ruin_name"]),
				"Blight's got into the stones; even the crows keep off."
					if blighted else
					"Something still guards the old loot, and it doesn't sleep."],
			0.75 if blighted else 0.6, 45.0)
	if str(facts.get("ore_affinity", "")) != "" and village != "":
		add.call("ore", village,
			"Miners near %s swear the deep stone runs rich with %s this season. Rich enough to risk the dark, anyway." % [
				village, str(facts["ore_affinity"]).replace("_", " ")],
			0.65, 20.0)
	if float(facts.get("danger", 0.0)) > 0.75 and village != "":
		add.call("danger", village,
			"Don't walk the %s road after dark. Husks have been bold lately, and the watch is stretched thin." % village,
			0.8, 10.0)
	if float(facts.get("blight_susceptibility", 0.0)) > 0.55 \
			and village != "":
		add.call("blight", village,
			"The low fields by %s smell sweet and wrong. If the blight takes hold there, bread gets dear by winter." % village,
			0.55, 25.0)
	if str(facts.get("river_name", "")) != "":
		add.call("river", str(facts["river_name"]),
			"Fisherfolk say %s runs clear and full this year. Fish at dawn, and mind the current after rain." % str(facts["river_name"]),
			0.7, 15.0)
	if faction != "" and str(facts.get("government", "")) != "":
		add.call("faction", faction,
			"The %s rules %s-style and taxes %d%%, uniform, no exceptions. Say what you like — at least the ledger's honest." % [
				faction, str(facts["government"]),
				int(facts.get("tax_rate", 5))],
			0.95, 60.0)
	match str(facts.get("weather", "clear")):
		"storm":
			add.call("weather", "storm",
				"Storm's settling in proper. Bar the shutters and keep off the ridge — lightning there has opinions.",
				0.9, 2.0)
		"rain":
			add.call("weather", "rain",
				"Rain's good for the rye and bad for the road. Carts will bog before the week is out.",
				0.8, 3.0)
		"snow":
			add.call("weather", "snow",
				"Snow's coming down the pass early. Stock the storehouse now or beg by midwinter.",
				0.8, 5.0)
	if village != "":
		add.call("village", village,
			"%s keeps its shrine lit and its well clean. Small mercies, but they add up to a place worth defending." % village,
			0.9, 30.0)
	return rumors


## Which of these rumors this NPC knows, deterministically.
## Merchants/innkeepers/priests/guards hear more; gossip scales it.
static func rumors_for_npc(npc: Dictionary, rumors: Array,
		day: float) -> Array:
	var personality: Dictionary = npc.get("personality",
		personality_for(str(npc.get("npc_key", "")),
			str(npc.get("job", "villager"))))
	var know_chance := 0.25 + float(personality.get("gossip", 0.5)) * 0.55
	match str(npc.get("job", "")):
		"merchant", "innkeeper":
			know_chance += 0.2
		"priest", "guard":
			know_chance += 0.1
		"hunter", "herbalist", "fisher":
			know_chance -= 0.1
	var known: Array = []
	for rumor_v in rumors:
		var rumor: Dictionary = rumor_v
		if float(rumor.get("expires_day", 0.0)) < day:
			continue
		if hash_key(str(npc.get("npc_key", "")) + "|" \
				+ str(rumor.get("id", "")), SALT_RUMOR) < know_chance:
			known.append(rumor)
	return known


static func learn_rumor(memory_in: Dictionary, rumor: Dictionary,
		_day: float) -> Dictionary:
	var memory := memory_in.duplicate(true)
	if rumor.is_empty():
		return memory
	var known: Array = memory.get("known_rumors", [])
	for existing_v in known:
		if str((existing_v as Dictionary).get("id", "")) \
				== str(rumor.get("id", "")):
			return memory
	known.append(rumor.duplicate(true))
	while known.size() > MEMORY_RUMOR_CAP:
		known.pop_front()
	memory["known_rumors"] = known
	return memory


## The rumor this NPC would tell today: unexpired, rotates by day,
## stable within the day. {} when they know nothing fresh.
static func rumor_to_tell(npc: Dictionary, memory: Dictionary,
		day: float) -> Dictionary:
	var fresh: Array = []
	for rumor_v in memory.get("known_rumors", []):
		if float((rumor_v as Dictionary).get("expires_day", 0.0)) >= day:
			fresh.append(rumor_v)
	if fresh.is_empty():
		return {}
	var pick := int(hash_key(str(npc.get("npc_key", "")),
		SALT_RUMOR + int(day)) * fresh.size()) % fresh.size()
	return fresh[pick]


## Two citizens talk: each may learn one rumor from the other.
## Returns {a: memory, b: memory, a_learned: id, b_learned: id}.
## Deterministic per (keys, day); call once per gossip beat, not
## per frame.
static func gossip_exchange(npc_a: Dictionary, memory_a: Dictionary,
		npc_b: Dictionary, memory_b: Dictionary,
		day: float) -> Dictionary:
	var out_a := memory_a.duplicate(true)
	var out_b := memory_b.duplicate(true)
	var learned := {"a_learned": "", "b_learned": ""}
	var pairs := [[npc_a, out_b, "a"], [npc_b, out_a, "b"]]
	# a learns from b's memory, b learns from a's (pre-exchange).
	var sources := [memory_b, memory_a]
	for i in 2:
		var learner: Dictionary = pairs[i][0]
		var source: Dictionary = sources[i]
		var candidates: Array = []
		var mine: Dictionary = {}
		var my_memory: Dictionary = out_a if i == 0 else out_b
		for r_v in my_memory.get("known_rumors", []):
			mine[str((r_v as Dictionary).get("id", ""))] = true
		for r_v in source.get("known_rumors", []):
			var r: Dictionary = r_v
			if not mine.has(str(r.get("id", ""))) \
					and float(r.get("expires_day", 0.0)) >= day:
				candidates.append(r)
		if candidates.is_empty():
			continue
		var personality: Dictionary = learner.get("personality",
			personality_for(str(learner.get("npc_key", "")),
				str(learner.get("job", "villager"))))
		if hash_key(str(learner.get("npc_key", "")) + "|gossip",
				SALT_RUMOR + int(day)) \
				> 0.3 + float(personality.get("gossip", 0.5)) * 0.6:
			continue
		var pick: Dictionary = candidates[int(hash_key(
			str(learner.get("npc_key", "")), SALT_RUMOR + 7 + int(day))
			* candidates.size()) % candidates.size()]
		if i == 0:
			out_a = learn_rumor(out_a, pick, day)
			learned["a_learned"] = str(pick.get("id", ""))
		else:
			out_b = learn_rumor(out_b, pick, day)
			learned["b_learned"] = str(pick.get("id", ""))
	return {"a": out_a, "b": out_b,
		"a_learned": learned["a_learned"],
		"b_learned": learned["b_learned"]}


# --- Barks -------------------------------------------------------------------
# Short unprompted lines when the player is near. Priority:
# threat > storm/rain > needs (hungry/tired) > night > affinity >
# job work > idle. Selection is deterministic per (npc, kind,
# 6-hour bucket) so a citizen doesn't shuffle lines every frame.

const BARK_LINES := {
	"threat": [
		"Ware! Something's coming — get behind the torches!",
		"Blades out! That's no traveller!",
	],
	"storm": [
		"Storm's got teeth today. Mind the ridge.",
		"Bar the shutters, that's my whole plan.",
	],
	"rain": [
		"Rain again. Rye loves it, boots don't.",
		"Wet work today. Everything's wet work today.",
	],
	"hungry": [
		"Stomach's louder than the shrine bell.",
		"Bread first, philosophy after. Always.",
	],
	"tired": [
		"Long day. Longer night coming, I can feel it.",
		"If I sit down now, I'm done till dawn.",
	],
	"night": [
		"Dark's no place for wandering. Stay near light.",
		"Husks walk when the torches gutter. Mind yourself.",
	],
	"hostile": [
		"Keep walking.",
		"We've nothing to say to you here.",
	],
	"friend": [
		"Good to see you whole!",
		"There's our traveller. Kettle's on, near enough.",
	],
	"greeting": [
		"Hail, traveller.",
		"Mind the mud. And the tax man.",
		"Walk lit.",
	],
	"work_farmer": [
		"Rye won't cut itself. Shame, that.",
		"Blight watch on the low field again.",
	],
	"work_smith": [
		"Mind the quench bucket. It bites.",
		"Graveiron's singing today. Good heat.",
	],
	"work_priest": [
		"Candle's lit. It stays lit.",
		"Set your burdens down a while.",
	],
	"work_merchant": [
		"Coin talks! Mine's chatty today.",
		"Roads are hungry, prices are honest.",
	],
	"work_guard": [
		"Claim line's quiet. I like quiet.",
		"Torches counted. Twice.",
	],
	"work_default": [
		"Work, tax, sleep. The trinity.",
		"Another day above the graveslate.",
	],
	"idle": [
		"Hm.",
		"Season's turning, mark me.",
		"Well. Back to it.",
	],
}

const BARK_COOLDOWNS := {
	"threat": 20.0, "storm": 90.0, "rain": 90.0, "hungry": 120.0,
	"tired": 120.0, "night": 90.0, "hostile": 45.0, "friend": 60.0,
	"greeting": 60.0, "idle": 75.0,
}


static func bark_kind(npc: Dictionary, memory: Dictionary,
		ctx: Dictionary) -> String:
	if bool(ctx.get("threat_near", false)):
		return "threat"
	var weather := str(ctx.get("weather", "clear"))
	if weather == "storm":
		return "storm"
	if weather == "rain":
		return "rain"
	var needs: Dictionary = ctx.get("needs", {})
	if float(needs.get("hunger", 0.0)) >= 75.0:
		return "hungry"
	if float(needs.get("energy", 100.0)) <= 20.0:
		return "tired"
	var affinity := int(memory.get("affinity", 0))
	if affinity <= AFFINITY_HOSTILE:
		return "hostile"
	if _time_band(float(ctx.get("hour", 12.0))) == "night":
		return "night"
	if affinity >= AFFINITY_FRIEND:
		return "friend"
	if str(ctx.get("job_state", "")) in ["working", "travel"]:
		var job_kind := "work_" + str(npc.get("job", "default"))
		return job_kind if BARK_LINES.has(job_kind) else "work_default"
	if int(memory.get("met_count", 0)) == 0:
		return "greeting"
	return "idle"


## One bark: {kind, text, cooldown_s}. Deterministic per bucket.
static func bark(npc: Dictionary, memory: Dictionary,
		ctx: Dictionary) -> Dictionary:
	var kind := bark_kind(npc, memory, ctx)
	var lines: Array = BARK_LINES.get(kind, BARK_LINES["idle"])
	var bucket := int(float(ctx.get("day", 0.0)) * 4.0)
	var pick := int(hash_key(str(npc.get("npc_key", "")) + "|" + kind,
		SALT_BARK + bucket) * lines.size()) % lines.size()
	return {"kind": kind, "text": str(lines[pick]),
		"cooldown_s": float(BARK_COOLDOWNS.get(kind, 60.0))}


## Gate for main's bark ticker: near enough, cooldown elapsed.
## now_s is game seconds (any monotonic clock main keeps).
static func should_bark(memory: Dictionary, dist: float,
		now_s: float, kind: String = "idle") -> bool:
	if dist > 14.0:
		return false
	var cooldown := float(BARK_COOLDOWNS.get(kind, 60.0))
	return now_s - float(memory.get("last_bark_at", -1.0e9)) >= cooldown


# ===========================================================================
# 3. ECS citizen bodies: spawn / despawn / seed plan data
# ===========================================================================
# EcsRtsim citizens are bodiless until main materializes them. This
# section is the plan layer between the ECS store and main's mob
# system: pure dictionaries describing which bodies should exist,
# where, wearing what, saying what nameplate. Main applies them:
#   spawn  -> mob = spawn_mob(plan.mob_type, plan.pos); copy
#             name/profession/purse/home; mob.ecs_id = plan.ecs_id;
#             mob.npc_key = plan.npc_key; node.scale *= plan.scale
#   update -> mob.pos = plan.pos; mob.yaw = plan.yaw;
#             mob.bt_intent/anim from plan.anim_state
#   despawn-> node.queue_free(); erase mob. ECS state (needs, job,
#             dialogue memory) is untouched and keeps simulating.
# Bodies exist only for NEAR citizens (EcsRtsim tier 0) inside a
# hysteresis band, capped, nearest first — the same discipline as
# the RTSim tiers, one level up. A citizen in dialogue/trade is
# protected from despawn so conversation never loses its body.

const BODY_SPAWN_RADIUS := 80.0 # inside ECS near_radius 96
const BODY_DESPAWN_RADIUS := 112.0 # hysteresis beyond spawn
const BODY_MAX_DEFAULT := 24
const BODY_NAMEPLATE_DIST := 24.0

const JOB_ROBE_COLORS := {
	"farmer": Color(0.42, 0.36, 0.20), "smith": Color(0.30, 0.28, 0.30),
	"miller": Color(0.55, 0.50, 0.42), "herbalist": Color(0.25, 0.42, 0.28),
	"hunter": Color(0.32, 0.38, 0.24), "priest": Color(0.45, 0.42, 0.52),
	"merchant": Color(0.50, 0.32, 0.20), "guard": Color(0.34, 0.36, 0.44),
	"miner": Color(0.38, 0.32, 0.28), "fisher": Color(0.26, 0.40, 0.46),
	"carpenter": Color(0.48, 0.36, 0.24),
	"innkeeper": Color(0.52, 0.38, 0.30),
	"villager": Color(0.36, 0.26, 0.16),
}


static func _citizen_fields(comps: Dictionary) -> Dictionary:
	var citizen: Dictionary = comps.get("citizen", {})
	var dialogue: Dictionary = comps.get("dialogue", {})
	var job: Dictionary = comps.get("job", {})
	var role := str(job.get("role",
		citizen.get("job", dialogue.get("job", "villager"))))
	var name := str(citizen.get("name",
		dialogue.get("name", job.get("name", "Villager"))))
	return {
		"name": name, "job": role,
		"npc_key": str(dialogue.get("npc_key", "")),
		"village": str(dialogue.get("village",
			citizen.get("village", ""))),
		"faction": str(dialogue.get("faction",
			citizen.get("faction", ""))),
		"wealth": int(citizen.get("wealth", 50)),
		"home_pos": job.get("home_pos",
			comps.get("position", {}).get("pos", Vector3.ZERO)),
		"work_pos": job.get("work_pos", Vector3.ZERO),
		"job_state": str(job.get("state", "idle")),
		"intent": str(job.get("intent", "")),
		"dest": job.get("dest", Vector3.ZERO),
	}


## Appearance/identity plan for one citizen body. Deterministic:
## same components -> same robe tint, scale and nameplate on every
## client. faction_hue (0..1, from SiteGen faction) tints the robe
## toward the faction colour without erasing the profession read.
static func body_appearance(comps: Dictionary,
		faction_hue: float = -1.0) -> Dictionary:
	var fields := _citizen_fields(comps)
	var robe: Color = JOB_ROBE_COLORS.get(str(fields["job"]),
		JOB_ROBE_COLORS["villager"])
	if faction_hue >= 0.0:
		robe = robe.lerp(Color.from_hsv(faction_hue, 0.55, 0.55), 0.35)
	var key := str(fields["npc_key"])
	if key == "":
		key = str(fields["name"]) + "|" + str(fields["job"])
	var scale := 0.95 + hash_key(key, SALT_PERSONALITY + 9) * 0.1
	return {
		"mob_type": "villager",
		"name": fields["name"], "profession": fields["job"],
		"npc_key": fields["npc_key"],
		"robe_color": robe, "scale": snappedf(scale, 0.001),
		"nameplate": "%s the %s" % [fields["name"], fields["job"]],
		"nameplate_dist": BODY_NAMEPLATE_DIST,
	}


static func _anim_state(fields: Dictionary) -> String:
	match str(fields["job_state"]):
		"travel":
			return "flee" if str(fields["intent"]) == "flee" else "walk"
		"working":
			return "work"
		"sleeping":
			return "sleep"
		"eating":
			return "eat"
		_:
			return "idle"


## Plan for one citizen. action: "spawn" | "despawn" | "none".
## ctx: {player_pos, has_body, protected_ids: [ecs ids in dialogue],
##   spawn_radius, despawn_radius, dimension, faction_hue}
## Tier comes from comps.rtsim.tier (0 near / 1 far / 2 dormant);
## bodies follow NEAR + radius, whichever is stricter.
static func body_plan(ecs_id: int, comps: Dictionary,
		ctx: Dictionary) -> Dictionary:
	var fields := _citizen_fields(comps)
	var pos: Vector3 = comps.get("position", {}).get("pos", Vector3.ZERO)
	var player_pos: Vector3 = ctx.get("player_pos", Vector3.ZERO)
	var dist := pos.distance_to(player_pos)
	var has_body := bool(ctx.get("has_body", false))
	var health: Dictionary = comps.get("health", {})
	var dead := not health.is_empty() \
		and float(health.get("hp", 20.0)) <= 0.0
	var tier := int(comps.get("rtsim", {}).get("tier", 2))
	var protected_ids: Array = ctx.get("protected_ids", [])
	var base := {
		"ecs_id": ecs_id, "pos": pos, "dist": snappedf(dist, 0.01),
		"name": fields["name"], "profession": fields["job"],
		"npc_key": fields["npc_key"], "tier": tier,
		"anim_state": _anim_state(fields),
		"job_state": fields["job_state"], "intent": fields["intent"],
	}
	if dead:
		base["action"] = "despawn" if has_body else "none"
		base["reason"] = "dead"
		return base
	if str(ctx.get("dimension", "realm")) != "realm":
		base["action"] = "despawn" if has_body else "none"
		base["reason"] = "dimension"
		return base
	var spawn_radius := float(ctx.get("spawn_radius", BODY_SPAWN_RADIUS))
	var despawn_radius := float(ctx.get("despawn_radius",
		BODY_DESPAWN_RADIUS))
	if has_body:
		if protected_ids.has(ecs_id):
			base["action"] = "keep"
			base["reason"] = "protected"
		elif tier != 0 or dist > despawn_radius:
			base["action"] = "despawn"
			base["reason"] = "tier" if tier != 0 else "distance"
		else:
			base["action"] = "keep"
			base["reason"] = "near"
	else:
		if tier == 0 and dist <= spawn_radius:
			base["action"] = "spawn"
			base["reason"] = "near"
		else:
			base["action"] = "none"
			base["reason"] = "tier" if tier != 0 else "distance"
	if str(base["action"]) in ["spawn", "keep"]:
		var appearance := body_appearance(comps,
			float(ctx.get("faction_hue", -1.0)))
		for k in appearance.keys():
			base[k] = appearance[k]
		base["purse"] = int(fields["wealth"])
		base["home"] = fields["home_pos"]
		# Face travel destination; idle bodies keep last yaw (main
		# only applies yaw when moving, plan yaw is advisory).
		var dest: Vector3 = fields["dest"]
		var to_dest := dest - pos
		base["yaw"] = atan2(-to_dest.x, -to_dest.z) \
			if to_dest.length() > 0.5 else 0.0
		base["moving"] = str(fields["job_state"]) == "travel"
	return base


## Reconcile the whole citizen population against existing bodies.
## citizens: [{id, comps}] snapshot (main builds from ecs.query).
## existing_bodies: {ecs_id: mob_id} currently materialized.
## ctx as body_plan, plus max_bodies.
## Returns {spawn: [plans nearest-first], despawn: [plans],
##   update: [keep plans], deferred: [ecs ids over the cap]}.
## Deterministic order: distance, then ecs id.
static func reconcile_bodies(citizens: Array,
		existing_bodies: Dictionary, ctx: Dictionary) -> Dictionary:
	var max_bodies := int(ctx.get("max_bodies", BODY_MAX_DEFAULT))
	var spawn_candidates: Array = []
	var despawn: Array = []
	var update: Array = []
	var kept := 0
	for entry_v in citizens:
		var entry: Dictionary = entry_v
		var ecs_id := int(entry.get("id", -1))
		if ecs_id < 0:
			continue
		var plan_ctx := ctx.duplicate()
		plan_ctx["has_body"] = existing_bodies.has(ecs_id)
		var plan := body_plan(ecs_id, entry.get("comps", {}), plan_ctx)
		match str(plan["action"]):
			"spawn":
				spawn_candidates.append(plan)
			"despawn":
				despawn.append(plan)
			"keep":
				update.append(plan)
				kept += 1
	# Bodies whose citizen vanished from the snapshot (despawned
	# entity, region unload) retire too.
	var seen: Dictionary = {}
	for entry_v in citizens:
		seen[int((entry_v as Dictionary).get("id", -1))] = true
	for ecs_id_v in existing_bodies.keys():
		if not seen.has(int(ecs_id_v)):
			despawn.append({"ecs_id": int(ecs_id_v),
				"action": "despawn", "reason": "entity_gone",
				"dist": 0.0})
	var by_dist := func(a: Dictionary, b: Dictionary) -> bool:
		if absf(float(a["dist"]) - float(b["dist"])) > 0.001:
			return float(a["dist"]) < float(b["dist"])
		return int(a["ecs_id"]) < int(b["ecs_id"])
	spawn_candidates.sort_custom(by_dist)
	despawn.sort_custom(by_dist)
	update.sort_custom(by_dist)
	var room := maxi(max_bodies - kept, 0)
	var spawn: Array = spawn_candidates.slice(0, room)
	var deferred: Array = []
	for plan_v in spawn_candidates.slice(room):
		deferred.append(int((plan_v as Dictionary)["ecs_id"]))
	return {"spawn": spawn, "despawn": despawn, "update": update,
		"deferred": deferred}


## Adapters matching EcsRtsim on_promote/on_demote(id, comps): main
## assigns hooks that call these and apply the returned plan.
## Promote only materializes on reaching NEAR (tier 0); demote from
## NEAR retires the body. Far<->dormant transitions are body-neutral.
static func promote_plan(ecs_id: int, comps: Dictionary,
		ctx: Dictionary) -> Dictionary:
	var plan_ctx := ctx.duplicate()
	plan_ctx["has_body"] = false
	return body_plan(ecs_id, comps, plan_ctx)


static func demote_plan(ecs_id: int, comps: Dictionary,
		ctx: Dictionary) -> Dictionary:
	var plan_ctx := ctx.duplicate()
	plan_ctx["has_body"] = true
	return body_plan(ecs_id, comps, plan_ctx)


## Seed plan for one site's roster (fixes seed-once: call per region
## as sites enter range; dedupe by npc_key against existing_keys).
## site: SiteGen village dict. height_fn(x, z) -> int anchors homes.
## Returns [{npc_key, components, tags, role, home_pos, work_pos}]
## ready for ecs.spawn(components, tags) + ensure_citizen +
## assign_job(role, work_pos, home_pos) + BehaviorTree.tree_for_role.
## Home/work offsets mirror main's current seeding ring so citizens
## travel between distinct posts.
static func seed_plan_for_site(site: Dictionary,
		existing_keys: Dictionary, height_fn: Callable) -> Array:
	var plans: Array = []
	if str(site.get("kind", "")) != "village":
		return plans
	var center: Vector2i = site.get("pos", Vector2i.ZERO)
	var site_id := str(site.get("id", "village:?,?"))
	var roster: Array = site.get("citizens", [])
	for i in roster.size():
		var citizen: Dictionary = roster[i]
		var name := str(citizen.get("name", "Villager"))
		var role := str(citizen.get("job", "farmer"))
		var key := npc_key(site_id, i, name)
		if existing_keys.has(key):
			continue
		var home_xz := center + Vector2i((i % 5 - 2) * 4,
			(i / 5 - 1) * 4)
		var work_xz := center + Vector2i(
			8 if role in ["farmer", "herbalist", "fisher"] else -8,
			6 if role in ["smith", "miner", "carpenter"] else -6)
		var home_pos := Vector3(home_xz.x + 0.5,
			float(int(height_fn.call(home_xz.x, home_xz.y))) + 1.0,
			home_xz.y + 0.5)
		var work_pos := Vector3(work_xz.x + 0.5,
			float(int(height_fn.call(work_xz.x, work_xz.y))) + 1.0,
			work_xz.y + 0.5)
		var npc := {
			"npc_key": key, "name": name, "job": role,
			"village": str(site.get("name", "")),
			"faction": str(site.get("faction", "")),
		}
		plans.append({
			"npc_key": key, "role": role,
			"home_pos": home_pos, "work_pos": work_pos,
			"tags": ["citizen"],
			"components": {
				"position": {"pos": home_pos},
				"rtsim": {"tier": 2, "accum": 0.0},
				"citizen": {
					"name": name, "job": role,
					"faction": str(site.get("faction", "")),
					"village": str(site.get("name", "")),
					"morale": float(citizen.get("morale", 50)),
					"hunger": 20.0,
					"wealth": int(citizen.get("wealth", 0)),
					"wage": 0, "employer": -1,
				},
				"health": {"hp": 20.0, "max_hp": 20.0},
				"dialogue": dialogue_component(npc),
			},
		})
	return plans


# ===========================================================================
# 4. Ambience audio: synth loops + polish mixer wiring
# ===========================================================================
# PolishSystems owns the mixing brain (gains, thunder/chirp events,
# captions); this section owns the sound itself. Every ambience
# channel gets a synthesized seamless loop bed — including birds
# (distant chorus bed under the chirp one-shots) and thunder (low
# storm rumble bed under strike one-shots) — plus chirp and
# thunder_strike one-shots for polish events. Original synth, no
# samples, MIT like combat_sounds.gd. Streams are generated lazily
# on first audible use and cached; all eight loops together are
# ~3 MB of 16-bit PCM, but a surface player only ever pays for the
# channels they actually hear.
#
# Loop seam method: generate duration+fade, then equal-slope
# crossfade the tail spill into the head, remove DC, peak-normalize
# to the spec. LFOs use integer cycles over the loop so swells are
# periodic before the crossfade even runs.

const AMBIENCE_RATE := 22050
const AMBIENCE_FADE_S := 0.6
const AMBIENCE_PLAY_THRESHOLD := 0.01 # effective gain to start a loop

const LOOP_SPECS := {
	"birds": {"duration_s": 12.0, "trim_db": -7.0, "peak": 0.55,
		"synth": "sparse FM chirp motifs over faint leaf noise"},
	"rain": {"duration_s": 6.0, "trim_db": -4.0, "peak": 0.65,
		"synth": "high-passed noise wash + random patter clicks"},
	"thunder": {"duration_s": 10.0, "trim_db": -9.0, "peak": 0.7,
		"synth": "very low-passed noise, slow storm swells (bed)"},
	"cave": {"duration_s": 12.0, "trim_db": -7.0, "peak": 0.6,
		"synth": "sparse sine drips with echo over low air bed"},
	"wind": {"duration_s": 8.0, "trim_db": -8.0, "peak": 0.65,
		"synth": "low-passed noise, gust LFO on cutoff + level"},
	"water": {"duration_s": 7.0, "trim_db": -7.0, "peak": 0.6,
		"synth": "band-passed noise babble + occasional plinks"},
	"night": {"duration_s": 9.0, "trim_db": -10.0, "peak": 0.5,
		"synth": "two detuned cricket pulse trains + faint air"},
	"rumble": {"duration_s": 8.0, "trim_db": -7.0, "peak": 0.7,
		"synth": "38/57 Hz sines (integer cycles) + low noise"},
}

const ONESHOT_SPECS := {
	"chirp": {"duration_s": 0.7, "trim_db": -6.0, "peak": 0.6,
		"synth": "2-4 note FM bird motif"},
	"thunder_strike": {"duration_s": 3.2, "trim_db": -2.0,
		"peak": 0.85,
		"synth": "near: crack + boom; far: slow low roll"},
}

static var _stream_cache: Dictionary = {}


static func loop_kinds() -> Array:
	return Polish.AMBIENCE_CHANNELS.duplicate()


static func ambience_spec(kind: String) -> Dictionary:
	if LOOP_SPECS.has(kind):
		var spec: Dictionary = (LOOP_SPECS[kind] as Dictionary).duplicate()
		spec["kind"] = kind
		spec["loop"] = true
		spec["caption"] = Polish.caption_for(kind)
		spec["mix_rate"] = AMBIENCE_RATE
		return spec
	if ONESHOT_SPECS.has(kind):
		var spec2: Dictionary = (ONESHOT_SPECS[kind] as Dictionary).duplicate()
		spec2["kind"] = kind
		spec2["loop"] = false
		spec2["caption"] = Polish.caption_for(
			"birds" if kind == "chirp" else "thunder")
		spec2["mix_rate"] = AMBIENCE_RATE
		return spec2
	return {}


static func _amb_rng(kind: String, variant: String = "") -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(hash_key(kind + "|" + variant, 8340) * 2147483647.0)
	return rng


## Add a decaying sine sweep (drip ping / plink / chirp note).
static func _add_tone(samples: PackedFloat32Array, rate: int,
		start_s: float, freq0: float, freq1: float, dur_s: float,
		amp: float) -> void:
	var start := int(start_s * rate)
	var frames := int(dur_s * rate)
	var phase := 0.0
	for i in frames:
		var idx := start + i
		if idx < 0 or idx >= samples.size():
			continue
		var p := float(i) / maxf(float(frames), 1.0)
		var freq := lerpf(freq0, freq1, p)
		phase += TAU * freq / rate
		var env := sin(PI * clampf(p * 1.15, 0.0, 1.0)) \
			* exp(-p * 2.2)
		samples[idx] += sin(phase) * amp * env


static func _add_chirp_motif(samples: PackedFloat32Array, rate: int,
		start_s: float, rng: RandomNumberGenerator,
		amp: float) -> void:
	var notes := rng.randi_range(2, 4)
	var t := start_s
	var base := rng.randf_range(2400.0, 3600.0)
	for _n in notes:
		var f0 := base * rng.randf_range(0.9, 1.25)
		var f1 := f0 * rng.randf_range(0.75, 1.35)
		_add_tone(samples, rate, t, f0, f1,
			rng.randf_range(0.07, 0.14), amp)
		t += rng.randf_range(0.1, 0.18)


## Raw (pre-seam) loop samples, duration + fade long.
static func _synth_loop_raw(kind: String,
		frames: int) -> PackedFloat32Array:
	var rate := AMBIENCE_RATE
	var fade := int(AMBIENCE_FADE_S * rate)
	var samples := PackedFloat32Array()
	samples.resize(frames + fade)
	var rng := _amb_rng(kind)
	var dur := float(frames) / rate
	var lp := 0.0
	var lp2 := 0.0
	match kind:
		"rain":
			var click := 0.0
			for i in samples.size():
				var t := float(i) / rate
				var white := rng.randf_range(-1.0, 1.0)
				lp += 0.08 * (white - lp)
				if rng.randf() < 0.004:
					click = rng.randf_range(0.4, 1.0)
				click *= 0.82
				var swell := 0.85 + 0.15 * sin(TAU * 2.0 * t / dur)
				samples[i] = ((white - lp) * 0.42 + click * 0.25) * swell
		"wind":
			for i in samples.size():
				var t := float(i) / rate
				var gust := 0.5 + 0.5 * sin(TAU * 3.0 * t / dur - 1.2)
				var alpha := lerpf(0.015, 0.09, gust)
				lp += alpha * (rng.randf_range(-1.0, 1.0) - lp)
				samples[i] = lp * (0.55 + 0.75 * gust) * 2.4
		"water":
			for i in samples.size():
				var t := float(i) / rate
				var white := rng.randf_range(-1.0, 1.0)
				lp += 0.22 * (white - lp)
				lp2 += 0.03 * (white - lp2)
				var babble := 0.75 + 0.25 * sin(TAU * 7.0 * t / dur) \
					* sin(TAU * 3.0 * t / dur + 0.7)
				samples[i] = (lp - lp2) * 1.5 * babble
			for _k in 7:
				_add_tone(samples, rate,
					rng.randf_range(0.3, dur - 0.3),
					rng.randf_range(700.0, 1200.0), 420.0, 0.16, 0.10)
		"cave":
			for i in samples.size():
				lp += 0.012 * (rng.randf_range(-1.0, 1.0) - lp)
				samples[i] = lp * 1.1
			var drips := 8
			for _d in drips:
				var at := rng.randf_range(0.4, dur - 0.6)
				var freq := rng.randf_range(850.0, 1600.0)
				_add_tone(samples, rate, at, freq, freq * 0.55,
					0.28, 0.5)
				_add_tone(samples, rate, at + 0.19, freq,
					freq * 0.55, 0.28, 0.18) # echo
				_add_tone(samples, rate, at + 0.41, freq,
					freq * 0.55, 0.28, 0.07) # second echo
		"birds":
			for i in samples.size():
				var white := rng.randf_range(-1.0, 1.0)
				lp += 0.05 * (white - lp)
				samples[i] = (white - lp) * 0.045 # leaf air
			for _m in 9:
				_add_chirp_motif(samples, rate,
					rng.randf_range(0.3, dur - 0.8), rng, 0.30)
		"night":
			var phase_a := 0.0
			var phase_b := 0.0
			for i in samples.size():
				var t := float(i) / rate
				phase_a += TAU * 4300.0 / rate
				phase_b += TAU * 5100.0 / rate
				# Pulse trains: bursts gated at integer-cycle rates.
				var gate_a := pow(maxf(sin(TAU * 13.0 * t / dur * 9.0), 0.0), 6.0)
				var gate_b := pow(maxf(sin(TAU * 11.0 * t / dur * 9.0 + 2.0), 0.0), 6.0)
				lp += 0.02 * (rng.randf_range(-1.0, 1.0) - lp)
				samples[i] = sin(phase_a) * gate_a * 0.20 \
					+ sin(phase_b) * gate_b * 0.13 + lp * 0.25
		"thunder":
			for i in samples.size():
				var t := float(i) / rate
				lp += 0.008 * (rng.randf_range(-1.0, 1.0) - lp)
				var swell := 0.55 + 0.45 * sin(TAU * 2.0 * t / dur + 0.5) \
					* sin(TAU * 1.0 * t / dur)
				samples[i] = lp * 3.2 * clampf(swell, 0.15, 1.0)
		"rumble":
			for i in samples.size():
				var t := float(i) / rate
				lp += 0.01 * (rng.randf_range(-1.0, 1.0) - lp)
				samples[i] = sin(TAU * 38.0 * t) * 0.32 \
					+ sin(TAU * 57.0 * t) * 0.18 + lp * 1.6
		_:
			for i in samples.size():
				samples[i] = sin(TAU * 220.0 * float(i) / rate) * 0.2
	return samples


## Crossfade tail into head, remove DC, normalize, pack 16-bit WAV
## with forward loop points over the full duration.
static func _finish_loop(raw: PackedFloat32Array, frames: int,
		peak_target: float) -> AudioStreamWAV:
	var fade := mini(int(AMBIENCE_FADE_S * AMBIENCE_RATE),
		raw.size() - frames)
	var out := PackedFloat32Array()
	out.resize(frames)
	for i in frames:
		out[i] = raw[i]
	for i in fade:
		var w := float(i) / float(maxi(fade, 1))
		out[i] = raw[frames + i] * (1.0 - w) + raw[i] * w
	var mean := 0.0
	for v in out:
		mean += v
	mean /= maxf(float(frames), 1.0)
	var peak := 0.001
	for i in frames:
		out[i] -= mean
		peak = maxf(peak, absf(out[i]))
	var gain := peak_target / peak
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		data.encode_s16(i * 2,
			clampi(int(out[i] * gain * 32767.0), -32767, 32767))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = AMBIENCE_RATE
	stream.data = data
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = frames
	return stream


## Seamless loop stream for one polish ambience channel. Cached;
## unknown kinds return null.
static func loop_stream(kind: String) -> AudioStreamWAV:
	if not LOOP_SPECS.has(kind):
		return null
	var key := "loop:" + kind
	if _stream_cache.has(key):
		return _stream_cache[key]
	var spec: Dictionary = LOOP_SPECS[kind]
	var frames := int(float(spec["duration_s"]) * AMBIENCE_RATE)
	var stream := _finish_loop(_synth_loop_raw(kind, frames), frames,
		float(spec["peak"]))
	_stream_cache[key] = stream
	return stream


## One-shot stream: "chirp", or "thunder_strike" with variant
## "near" (crack + boom) / "far" (slow roll). Cached per variant.
static func oneshot_stream(kind: String,
		variant: String = "") -> AudioStreamWAV:
	if not ONESHOT_SPECS.has(kind):
		return null
	var key := "oneshot:" + kind + ":" + variant
	if _stream_cache.has(key):
		return _stream_cache[key]
	var rate := AMBIENCE_RATE
	var spec: Dictionary = ONESHOT_SPECS[kind]
	var dur := float(spec["duration_s"])
	if kind == "thunder_strike" and variant == "far":
		dur = 3.8
	var frames := int(dur * rate)
	var samples := PackedFloat32Array()
	samples.resize(frames)
	var rng := _amb_rng(kind, variant)
	if kind == "chirp":
		_add_chirp_motif(samples, rate, 0.05, rng, 0.65)
	else: # thunder_strike
		var lp := 0.0
		var lp_fast := 0.0
		for i in frames:
			var t := float(i) / rate
			var p := float(i) / float(frames)
			var white := rng.randf_range(-1.0, 1.0)
			lp += 0.006 * (white - lp)
			lp_fast += 0.25 * (white - lp_fast)
			if variant == "far":
				var env := sin(PI * clampf(p * 1.1, 0.0, 1.0))
				samples[i] = lp * 4.2 * env
			else:
				var crack := (white - lp_fast) * exp(-t * 22.0) * 0.9
				var boom_env := minf(t * 9.0, 1.0) * exp(-t * 1.15)
				samples[i] = crack + lp * 4.6 * boom_env
	var peak := 0.001
	for v in samples:
		peak = maxf(peak, absf(v))
	var gain := float(spec["peak"]) / peak
	var data := PackedByteArray()
	data.resize(frames * 2)
	for i in frames:
		data.encode_s16(i * 2,
			clampi(int(samples[i] * gain * 32767.0), -32767, 32767))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.data = data
	_stream_cache[key] = stream
	return stream


## Build the polish ambience context from main's live facts.
## cave_depth = surface_y - player_y (polish convention).
static func make_ambience_ctx(biome_key: String, weather: String,
		dimension: String, time_of_day: float, player_y: float,
		surface_y: float, near_water: float,
		opts: Dictionary = {}) -> Dictionary:
	return {
		"biome": biome_key, "weather": weather,
		"dimension": dimension, "time_of_day": time_of_day,
		"cave_depth": surface_y - player_y,
		"altitude": player_y,
		"near_water": clampf(near_water, 0.0, 1.0),
		"master": clampf(float(opts.get("master", 1.0)), 0.0, 1.0),
		"ambience_volume": clampf(
			float(opts.get("ambience_volume", 0.8)), 0.0, 1.0),
		"subtitles": bool(opts.get("subtitles", true)),
		"flash_scale": clampf(float(opts.get("flash_scale", 1.0)),
			0.0, 1.0),
		"volume_scale": clampf(float(opts.get("volume_scale", 1.0)),
			0.0, 1.0),
		"muted": bool(opts.get("muted", false)),
	}


## near_water 0..1 from a river_at() query (ocean/shore scanning
## stays main-side; take the max of both).
static func near_water_from_query(query: Dictionary) -> float:
	if bool(query.get("in_river", false)):
		return 1.0
	if bool(query.get("near_river", false)):
		return 0.7
	var dist := float(query.get("dist", -1.0))
	if dist < 0.0:
		return 0.0
	return clampf(1.0 - dist / 24.0, 0.0, 1.0)


## Pure mixer plan from polish gains + events. ctx: subtitles,
## flash_scale (accessibility), volume_scale (main sfx slider),
## muted, water_pitch. Returns {players: [{channel, action
## play|stop, gain, volume_db, pitch, caption}], oneshots:
## [{kind, variant, delay_s, volume_db, flash, caption}],
## captions: [lines]}. Gains already include master/ambience
## volume (polish ambience_targets); volume_scale is extra.
static func ambience_mix_plan(gains: Dictionary, events: Array,
		ctx: Dictionary = {}) -> Dictionary:
	var muted := bool(ctx.get("muted", false))
	var volume_scale := 0.0 if muted else clampf(
		float(ctx.get("volume_scale", 1.0)), 0.0, 1.0)
	var players: Array = []
	for channel_v in Polish.AMBIENCE_CHANNELS:
		var channel := str(channel_v)
		var gain := clampf(float(gains.get(channel, 0.0)), 0.0, 1.0)
		var effective := gain * volume_scale
		var spec: Dictionary = LOOP_SPECS[channel]
		players.append({
			"channel": channel,
			"action": "play" if effective >= AMBIENCE_PLAY_THRESHOLD
				else "stop",
			"gain": gain, "effective_gain": effective,
			"volume_db": linear_to_db(maxf(effective, 0.0001))
				+ float(spec["trim_db"]),
			"pitch": clampf(float(ctx.get("water_pitch", 1.0)), 0.7, 1.4)
				if channel == "water" else 1.0,
			"caption": Polish.caption_for(channel),
		})
	var oneshots: Array = []
	var flash_scale := clampf(float(ctx.get("flash_scale", 1.0)),
		0.0, 1.0)
	for event_v in events:
		var event: Dictionary = event_v
		match str(event.get("kind", "")):
			"thunder":
				var distance_m := float(event.get("distance_m", 800.0))
				var gain := clampf(float(event.get("gain", 0.5)),
					0.0, 1.0) * volume_scale
				oneshots.append({
					"kind": "thunder_strike",
					"variant": "near" if distance_m < 350.0 else "far",
					"delay_s": float(event.get("delay_s", 0.0)),
					"volume_db": linear_to_db(maxf(gain, 0.0001))
						+ float(ONESHOT_SPECS["thunder_strike"]["trim_db"]),
					"flash": clampf(float(event.get("flash", 0.0)),
						0.0, 1.0) * flash_scale,
					"caption": str(event.get("caption",
						Polish.caption_for("thunder"))),
				})
			"chirp":
				var gain2 := clampf(float(event.get("gain", 0.4)),
					0.0, 1.0) * volume_scale
				oneshots.append({
					"kind": "chirp", "variant": "",
					"delay_s": 0.0,
					"volume_db": linear_to_db(maxf(gain2, 0.0001))
						+ float(ONESHOT_SPECS["chirp"]["trim_db"]),
					"flash": 0.0,
					"caption": str(event.get("caption",
						Polish.caption_for("birds"))),
				})
	var captions: Array = []
	if volume_scale > 0.0:
		captions = Polish.active_captions(gains,
			bool(ctx.get("subtitles", true)))
	return {"players": players, "oneshots": oneshots,
		"captions": captions}


# --- Ambience rig (instance): polish mixer + loop players -----------
# Optional convenience so main wiring is ~5 lines. Players are
# non-positional AudioStreamPlayers parented to main; loop streams
# generate lazily the first time a channel is audible. One-shots
# are fire-and-forget players (delayed thunder via SceneTreeTimer),
# capped so a storm never stacks unbounded nodes.

var _polish = null # PolishSystems instance, created in _init
var _amb_players: Dictionary = {} # channel -> AudioStreamPlayer
var _amb_oneshots: Array = [] # live one-shot players
var _caption_state: Array = []


func _init() -> void:
	_polish = Polish.new()


func ambience_seed(seed_value: int) -> void:
	_polish.ambience_seed(seed_value)


## Advance mixer + apply plan. ctx from make_ambience_ctx (plus
## polish keys). parent may be null (headless/server): plan is
## still computed and returned, nothing is played.
## Returns {gains, targets, events, captions, captions_changed,
## plan, flash} — flash is the strongest thunder flash this tick,
## already scaled, for main's sky/lightning.
func ambience_rig_update(delta: float, ctx: Dictionary,
		parent: Node = null) -> Dictionary:
	var mixed: Dictionary = _polish.update_ambience(delta, ctx)
	var plan := ambience_mix_plan(mixed["gains"], mixed["events"], ctx)
	var flash := 0.0
	for shot_v in plan["oneshots"]:
		flash = maxf(flash, float((shot_v as Dictionary)["flash"]))
	var captions: Array = plan["captions"]
	var captions_changed := captions != _caption_state
	_caption_state = captions.duplicate()
	if parent != null and parent.is_inside_tree():
		_apply_mix_plan(plan, parent)
	return {
		"gains": mixed["gains"], "targets": mixed["targets"],
		"events": mixed["events"], "captions": captions,
		"captions_changed": captions_changed,
		"plan": plan, "flash": flash,
	}


func _apply_mix_plan(plan: Dictionary, parent: Node) -> void:
	for entry_v in plan["players"]:
		var entry: Dictionary = entry_v
		var channel := str(entry["channel"])
		if str(entry["action"]) == "play":
			var player: AudioStreamPlayer = _amb_players.get(channel)
			if player == null or not is_instance_valid(player):
				player = AudioStreamPlayer.new()
				player.name = "Ambience_" + channel
				player.stream = loop_stream(channel)
				parent.add_child(player)
				_amb_players[channel] = player
			player.volume_db = float(entry["volume_db"])
			player.pitch_scale = float(entry["pitch"])
			if not player.playing:
				player.play()
		else:
			var existing: AudioStreamPlayer = _amb_players.get(channel)
			if existing != null and is_instance_valid(existing) \
					and existing.playing:
				existing.stop()
	# Prune finished one-shots, cap concurrency.
	_amb_oneshots = _amb_oneshots.filter(
		func(p: Variant) -> bool:
			return p != null and is_instance_valid(p))
	for shot_v in plan["oneshots"]:
		if _amb_oneshots.size() >= 4:
			break
		var shot: Dictionary = shot_v
		if float(shot["volume_db"]) < -60.0:
			continue # muted: flash/caption already in the plan
		var player := AudioStreamPlayer.new()
		player.name = "AmbienceOneShot_" + str(shot["kind"])
		player.stream = oneshot_stream(str(shot["kind"]),
			str(shot["variant"]))
		player.volume_db = float(shot["volume_db"])
		parent.add_child(player)
		_amb_oneshots.append(player)
		player.finished.connect(player.queue_free)
		var delay := float(shot["delay_s"])
		if delay <= 0.05:
			player.play()
		else:
			var timer := parent.get_tree().create_timer(delay)
			timer.timeout.connect(func() -> void:
				if is_instance_valid(player):
					player.play())


func ambience_rig_stop() -> void:
	for channel in _amb_players.keys():
		var player: AudioStreamPlayer = _amb_players[channel]
		if player != null and is_instance_valid(player) \
				and player.playing:
			player.stop()
	_caption_state = []


# ===========================================================================
# Selftest
# ===========================================================================

static func selftest() -> Array:
	var failures: Array = []
	var seed_value := 20261218
	# load() not the class_name: self-reference fails before the
	# global class cache knows this script (fresh checkout / CI).
	var SelfScript = load("res://scripts/world_life.gd")

	# --- Rivers: synthetic straight river on flat ground ---
	var flat_height := func(_x: int, _z: int) -> int: return 30
	var river := {
		"id": "river:test:0", "width": 4, "flow": 1.0,
		"points": [Vector2i(0, 32), Vector2i(32, 32),
			Vector2i(64, 36), Vector2i(96, 32)],
		"source": Vector2i(0, 32), "mouth": Vector2i(96, 32),
		"crosses_border": true,
	}
	var prep := prepare_river(river, flat_height)
	if prep.is_empty() or float(prep["total"]) < 90.0:
		failures.append("river prepare failed")
	var plan := river_chunk_plan(3, 2, [prep], flat_height,
		{"seed": seed_value})
	var plan_again := river_chunk_plan(3, 2, [prep], flat_height,
		{"seed": seed_value})
	if str(plan["edits"]) != str(plan_again["edits"]):
		failures.append("river plan not deterministic")
	var stats: Dictionary = plan["stats"]
	if int(stats["water"]) == 0 or int(stats["bed"]) == 0 \
			or int(stats["bank"]) == 0 or int(stats["clear"]) == 0:
		failures.append("river plan missing water/bed/bank/clear: "
			+ str(stats))
	# Edits chunk-local, sorted, deduplicated, sane y.
	var seen_cells: Dictionary = {}
	var last_key := ""
	for edit_v in plan["edits"]:
		var edit: Dictionary = edit_v
		var pos: Vector3i = edit["pos"]
		var local: Vector3i = edit["local"]
		if pos.x < 48 or pos.x > 63 or pos.z < 32 or pos.z > 47 \
				or local.x != pos.x - 48 or local.z != pos.z - 32:
			failures.append("river edit outside chunk/local wrong")
			break
		if pos.y < 1 or pos.y >= WORLD_HEIGHT:
			failures.append("river edit y out of range")
			break
		var cell_key := "%04d,%04d,%04d" % [pos.x, pos.z, pos.y]
		if seen_cells.has(cell_key):
			failures.append("river plan duplicate cell")
			break
		if cell_key < last_key:
			failures.append("river plan not sorted")
			break
		seen_cells[cell_key] = true
		last_key = cell_key
	# Depth profile: centre deeper than edge; flow points downstream.
	var centre := river_column(48, 34, [prep])
	var edge := river_column(48, 36, [prep])
	if str(centre.get("zone", "")) != "channel" \
			or int(centre.get("depth", 0)) != 3:
		failures.append("river centre depth wrong: " + str(centre))
	if int(edge.get("depth", 99)) >= int(centre.get("depth", 0)):
		failures.append("river edge must shoal")
	if (centre["flow_dir"] as Vector2).x < 0.9 \
			or float(centre["flow_speed"]) <= 0.0:
		failures.append("river flow direction/speed wrong")
	if int(centre["water_y"]) != 29:
		failures.append("river water level must sit below bank top")
	# Border continuity: columns either side of x=64 agree.
	var west := river_column(63, 36, [prep])
	var east := river_column(64, 36, [prep])
	if west.is_empty() or east.is_empty() \
			or absi(int(west["water_y"]) - int(east["water_y"])) > 1:
		failures.append("river border discontinuity")
	# Player edits are never overwritten: bridge + dam cells survive.
	var protected := {Vector3i(48, 30, 34): 7, Vector3i(48, 29, 34): 7}
	var guarded := river_chunk_plan(3, 2, [prep], flat_height,
		{"seed": seed_value, "protected": protected})
	if int(guarded["stats"]["protected_skipped"]) < 2:
		failures.append("river plan must skip protected cells")
	for edit_v in guarded["edits"]:
		if protected.has((edit_v as Dictionary)["pos"]):
			failures.append("river plan overwrites player edit")
			break
	# Stamp applies the plan and re-checks protection.
	var data := PackedByteArray()
	data.resize(WORLD_HEIGHT * CHUNK * CHUNK)
	for i in data.size():
		data[i] = 3 # stone
	var stamped := stamp_river_plan(data, 3, 2, plan,
		{"protected": protected})
	if int(stamped["applied"]) == 0 \
			or int(stamped["protected_skipped"]) < 1:
		failures.append("river stamp applied/protected wrong")
	if data[(30 * CHUNK + 2) * CHUNK + 0] != 3:
		failures.append("river stamp overwrote protected bridge cell")
	if data[(28 * CHUNK + 2) * CHUNK + 0] != B_WATER:
		failures.append("river stamp water missing at centre")
	# Mouth merge + dimension gate.
	var slope_height := func(x: int, _z: int) -> int:
		return maxi(30 - x / 4, 4)
	var slope_prep := prepare_river(river, slope_height)
	var mouth_plan := river_chunk_plan(5, 2, [slope_prep],
		slope_height, {"seed": seed_value})
	if not (mouth_plan["edits"] as Array).is_empty():
		failures.append("river mouth must merge into sea, not carve")
	var dim_plan := river_chunk_plan(3, 2, [prep], flat_height,
		{"seed": seed_value, "dimension": "emberdeep"})
	if not (dim_plan["edits"] as Array).is_empty():
		failures.append("river must not carve outside realm")
	# Real region river through the cached instance path.
	var life = SelfScript.new()
	var near_rivers: Array = life.rivers_for_chunk(seed_value, 8, 4)
	if near_rivers.is_empty():
		failures.append("region river lookup found nothing at spawn region")
	var real_plan: Dictionary = life.chunk_river_plan(seed_value, 8, 4,
		flat_height, {})
	if int(real_plan["stats"]["water"]) == 0:
		failures.append("real region river produced no water")
	var real_again: Dictionary = life.chunk_river_plan(seed_value, 8, 4,
		flat_height, {})
	if str(real_plan["edits"]) != str(real_again["edits"]):
		failures.append("cached river plan not deterministic")
	if river_name(seed_value, "river:0,0:0") \
			!= river_name(seed_value, "river:0,0:0") \
			or not river_name(seed_value, "river:0,0:0").begins_with("the "):
		failures.append("river name not deterministic")
	var query := river_at(48, 34, [prep])
	if not bool(query["in_river"]) \
			or bool(river_at(48, 200, [prep])["in_river"]):
		failures.append("river_at query wrong")

	# --- Dialogue trees / memory / rumors / barks ---
	for failure in validate_dialogue_trees():
		failures.append(str(failure))
	var facts := {
		"village": "Ashford", "faction": "Ash Covenant",
		"government": "monarchy", "tax_rate": 5, "contested": true,
		"ruin_name": "Ruined Barrowgate", "blighted": true,
		"ore_affinity": "graveiron", "danger": 0.9,
		"blight_susceptibility": 0.7,
		"river_name": river_name(seed_value, "river:0,0:0"),
		"weather": "storm",
	}
	var rumors := make_rumors(facts, 10.0)
	if rumors.size() < 6:
		failures.append("rumor generation too thin: %d" % rumors.size())
	var rumor_ids: Dictionary = {}
	for rumor_v in rumors:
		var rumor: Dictionary = rumor_v
		if rumor_ids.has(str(rumor["id"])) \
				or float(rumor["expires_day"]) <= 10.0 \
				or str(rumor["text"]) == "":
			failures.append("rumor malformed/duplicate")
			break
		rumor_ids[str(rumor["id"])] = true
	var npc := dialogue_component({
		"npc_key": npc_key("village:0,0", 0, "Maren"),
		"name": "Maren", "job": "farmer",
		"village": "Ashford", "faction": "Ash Covenant",
	})
	if personality_for(str(npc["npc_key"]), "farmer") \
			!= personality_for(str(npc["npc_key"]), "farmer"):
		failures.append("personality not deterministic")
	var ctx := {
		"day": 10.0, "hour": 10.0, "weather": "clear",
		"village": "Ashford", "faction": "Ash Covenant",
		"government": "monarchy", "tax_rate": 5,
		"river_name": facts["river_name"], "rumor": rumors[0],
		"player_gold": 50, "hollowing": 0.0,
	}
	var session := start_dialogue(npc, ctx)
	if str(session["node_id"]) != "greet_stranger" \
			or int(session["memory"]["met_count"]) != 1:
		failures.append("dialogue greeting/met wrong")
	var choice_ids: Array = []
	for c_v in session["choices"]:
		choice_ids.append(str((c_v as Dictionary)["id"]))
	if not choice_ids.has("ask_work") or not choice_ids.has("trade") \
			or not choice_ids.has("ask_rumor"):
		failures.append("dialogue greeting choices missing")
	session = choose_dialogue(session, "ask_work", ctx)
	if str(session["node_id"]) != "job_farmer":
		failures.append("dialogue job alias resolution wrong")
	session = choose_dialogue(session, "help_fields", ctx)
	var saw_quest := false
	for e_v in session["new_effects"]:
		if str((e_v as Dictionary).get("kind", "")) == "quest_hint":
			saw_quest = true
	if not saw_quest or str(session["node_id"]) != "quest_topic":
		failures.append("dialogue quest effect wrong")
	session = choose_dialogue(session, "back", ctx)
	session = choose_dialogue(session, "ask_rumor", ctx)
	if str(session["text"]) != str(rumors[0]["text"]):
		failures.append("dialogue rumor text not presented")
	session = choose_dialogue(session, "thank_rumor", ctx)
	if (session["memory"]["known_rumors"] as Array).size() != 1:
		failures.append("dialogue learn_rumor not applied to memory")
	session = choose_dialogue(session, "bogus_choice", ctx)
	if str(session["error"]) == "":
		failures.append("dialogue unknown choice must error")
	session = choose_dialogue(session, "bye", ctx)
	if not bool(session["ended"]):
		failures.append("dialogue farewell must end")
	# Affinity branches + condition filtering.
	var hostile_memory := new_memory()
	hostile_memory["affinity"] = -60
	hostile_memory["met_count"] = 3
	var hostile := start_dialogue(npc, ctx, hostile_memory)
	if str(hostile["node_id"]) != "greet_hostile":
		failures.append("hostile greeting wrong")
	for c_v in hostile["choices"]:
		if str((c_v as Dictionary)["id"]) == "trade":
			failures.append("hostile NPC must not offer trade")
	hostile = choose_dialogue(hostile, "apologize", ctx)
	hostile = choose_dialogue(hostile, "offer_amends", ctx)
	if not bool(hostile["memory"]["flags"].get("amends_offered", false)):
		failures.append("amends flag not recorded")
	var hostile2 := start_dialogue(npc, ctx, hostile["memory"])
	for c_v in hostile2["choices"]:
		if str((c_v as Dictionary)["id"]) == "apologize":
			failures.append("amends must be offered once (not_flag)")
	var friend_memory := new_memory()
	friend_memory["affinity"] = 50
	friend_memory["met_count"] = 5
	if str(start_dialogue(npc, ctx, friend_memory)["node_id"]) \
			!= "greet_friend":
		failures.append("friend greeting wrong")
	var hollow_ctx := ctx.duplicate()
	hollow_ctx["hollowing"] = 70.0
	for c_v in start_dialogue(npc, hollow_ctx)["choices"]:
		if str((c_v as Dictionary)["id"]) == "trade":
			failures.append("hollowing must hide trade choice")
	# Trade terms mirror main refusal + affinity pricing.
	if not bool(trade_terms(npc, new_memory(), hollow_ctx)["refuses"]):
		failures.append("trade must refuse hollowing")
	if not bool(trade_terms(npc, hostile_memory, ctx)["refuses"]):
		failures.append("trade must refuse hostile memory")
	var warm_memory := new_memory()
	warm_memory["affinity"] = 80
	if float(trade_terms(npc, warm_memory, ctx)["price_mult"]) >= 1.0:
		failures.append("friend affinity must discount trade")
	# Memory events + decay.
	var mem := record_event(new_memory(), "gift", 1.0)
	mem = record_event(mem, "attack", 2.0)
	if int(mem["affinity"]) != -29 or int(mem["offenses"]) != 1:
		failures.append("memory event affinity wrong")
	var decayed := decay_memory(warm_memory, 10.0)
	# Affinity 80 cools at 1.2/day: 80 - 12 = 68.
	if int(decayed["affinity"]) != 68:
		failures.append("memory decay wrong: %d"
			% int(decayed["affinity"]))
	var cold := new_memory()
	cold["affinity"] = -50
	if int(decay_memory(cold, 10.0)["affinity"]) != -44:
		failures.append("hostile memory must cool slower")
	# Rumor knowledge / learning / telling / gossip.
	var known_a := rumors_for_npc(npc, rumors, 10.0)
	if str(known_a) != str(rumors_for_npc(npc, rumors, 10.0)):
		failures.append("rumors_for_npc not deterministic")
	var learn_mem := learn_rumor(new_memory(), rumors[0], 10.0)
	learn_mem = learn_rumor(learn_mem, rumors[0], 10.0)
	if (learn_mem["known_rumors"] as Array).size() != 1:
		failures.append("learn_rumor must dedupe")
	if rumor_to_tell(npc, learn_mem, 10.0).is_empty() \
			or not rumor_to_tell(npc, learn_mem, 10000.0).is_empty():
		failures.append("rumor_to_tell expiry wrong")
	var gossip_npc := dialogue_component({
		"npc_key": "village:0,0:1:tomas", "name": "Tomas",
		"job": "innkeeper", "village": "Ashford",
		"faction": "Ash Covenant",
	})
	var spread := false
	for day_i in 60:
		var exchange := gossip_exchange(gossip_npc, new_memory(),
			npc, learn_mem, 10.0 + float(day_i))
		if str(exchange["a_learned"]) != "":
			spread = true
			break
	if not spread:
		failures.append("gossip never spreads a rumor")
	# Barks: priority + determinism + cooldown gate.
	if str(bark(npc, new_memory(),
			{"threat_near": true, "weather": "rain"})["kind"]) != "threat":
		failures.append("bark threat priority wrong")
	if str(bark(npc, new_memory(), {"weather": "rain"})["kind"]) != "rain":
		failures.append("bark rain wrong")
	if str(bark(npc, new_memory(),
			{"needs": {"hunger": 90.0}})["kind"]) != "hungry":
		failures.append("bark hunger wrong")
	var bark_ctx := {"day": 3.0, "hour": 10.0, "job_state": "working"}
	if str(bark(npc, new_memory(), bark_ctx)) \
			!= str(bark(npc, new_memory(), bark_ctx)):
		failures.append("bark not deterministic in bucket")
	var bark_mem := new_memory()
	bark_mem["last_bark_at"] = 100.0
	if should_bark(bark_mem, 5.0, 110.0, "idle") \
			or not should_bark(bark_mem, 5.0, 200.0, "idle") \
			or should_bark(bark_mem, 30.0, 200.0, "idle"):
		failures.append("bark cooldown/distance gate wrong")

	# --- ECS citizen body plans ---
	var citizen_comps := {
		"position": {"pos": Vector3(4, 31, 0)},
		"rtsim": {"tier": 0, "accum": 0.0},
		"citizen": {"name": "Maren", "job": "farmer",
			"village": "Ashford", "faction": "Ash Covenant",
			"wealth": 73, "morale": 55.0},
		"health": {"hp": 20.0, "max_hp": 20.0},
		"job": {"role": "farmer", "state": "travel",
			"intent": "work", "home_pos": Vector3(0, 31, 0),
			"work_pos": Vector3(8, 31, 6), "dest": Vector3(8, 31, 6)},
		"dialogue": npc,
	}
	var body_ctx := {"player_pos": Vector3(0, 31, 0),
		"faction_hue": 0.1}
	var spawn_plan := body_plan(7, citizen_comps, body_ctx)
	if str(spawn_plan["action"]) != "spawn" \
			or str(spawn_plan["nameplate"]) != "Maren the farmer" \
			or int(spawn_plan["purse"]) != 73 \
			or str(spawn_plan["anim_state"]) != "walk":
		failures.append("body spawn plan wrong: " + str(spawn_plan))
	if body_appearance(citizen_comps, 0.1) \
			!= body_appearance(citizen_comps, 0.1):
		failures.append("body appearance not deterministic")
	var far_comps := citizen_comps.duplicate(true)
	far_comps["rtsim"] = {"tier": 1, "accum": 0.0}
	var far_ctx := body_ctx.duplicate()
	far_ctx["has_body"] = true
	if str(body_plan(7, far_comps, far_ctx)["action"]) != "despawn":
		failures.append("far citizen body must despawn")
	far_ctx["protected_ids"] = [7]
	if str(body_plan(7, far_comps, far_ctx)["action"]) != "keep":
		failures.append("dialogue-protected body must keep")
	var dead_comps := citizen_comps.duplicate(true)
	dead_comps["health"] = {"hp": 0.0, "max_hp": 20.0}
	if str(body_plan(7, dead_comps, far_ctx)["reason"]) != "dead":
		failures.append("dead citizen body must despawn")
	if str(promote_plan(7, citizen_comps, body_ctx)["action"]) != "spawn" \
			or str(demote_plan(7, far_comps, body_ctx)["action"]) \
				!= "despawn":
		failures.append("promote/demote plan adapters wrong")
	# Reconcile: cap nearest-first, retire vanished entities.
	var citizens: Array = []
	for i in 3:
		var comps_i := citizen_comps.duplicate(true)
		comps_i["position"] = {"pos": Vector3(4 + i * 10, 31, 0)}
		citizens.append({"id": 10 + i, "comps": comps_i})
	var reconcile_ctx := body_ctx.duplicate()
	reconcile_ctx["max_bodies"] = 2
	var reconciled := reconcile_bodies(citizens, {99: 1234},
		reconcile_ctx)
	if (reconciled["spawn"] as Array).size() != 2 \
			or int(reconciled["spawn"][0]["ecs_id"]) != 10 \
			or (reconciled["deferred"] as Array) != [12]:
		failures.append("reconcile cap/order wrong: " + str(reconciled))
	var saw_gone := false
	for p_v in reconciled["despawn"]:
		if str((p_v as Dictionary).get("reason", "")) == "entity_gone":
			saw_gone = true
	if not saw_gone:
		failures.append("reconcile must retire vanished entity body")
	# Seed plan: stable keys, dedupe, dialogue component included.
	var site := {
		"id": "village:0,0", "kind": "village", "name": "Ashford",
		"pos": Vector2i(100, 100), "faction": "Ash Covenant",
		"citizens": [
			{"name": "Maren", "job": "farmer", "wealth": 40,
				"morale": 55},
			{"name": "Tomas", "job": "innkeeper", "wealth": 90,
				"morale": 60},
			{"name": "Ilsa", "job": "smith", "wealth": 65,
				"morale": 50},
		],
	}
	var seed_plans := seed_plan_for_site(site, {}, flat_height)
	if seed_plans.size() != 3:
		failures.append("seed plan roster size wrong")
	else:
		var first: Dictionary = seed_plans[0]
		if str(first["npc_key"]) != "village:0,0:0:maren" \
				or not (first["components"] as Dictionary).has("dialogue") \
				or (first["home_pos"] as Vector3) \
					== (first["work_pos"] as Vector3):
			failures.append("seed plan components wrong")
		var existing: Dictionary = {}
		for p_v in seed_plans:
			existing[str((p_v as Dictionary)["npc_key"])] = true
		if not seed_plan_for_site(site, existing, flat_height).is_empty():
			failures.append("seed plan must dedupe by npc_key")

	# --- Ambience synth + mixer ---
	if loop_kinds().size() != Polish.AMBIENCE_CHANNELS.size():
		failures.append("loop kinds must cover polish channels")
	for kind_v in loop_kinds():
		var kind := str(kind_v)
		var spec := ambience_spec(kind)
		if spec.is_empty() or not bool(spec["loop"]) \
				or str(spec["caption"]) != Polish.caption_for(kind):
			failures.append("ambience spec wrong: " + kind)
		var stream := loop_stream(kind)
		var frames := int(float(spec["duration_s"]) * AMBIENCE_RATE)
		if stream == null or stream.loop_mode \
				!= AudioStreamWAV.LOOP_FORWARD \
				or stream.loop_end != frames \
				or stream.data.size() != frames * 2:
			failures.append("loop stream shape wrong: " + kind)
			continue
		# Strided peak/DC check: full decode of every loop sample
		# dominated selftest time; every 4th sample still catches
		# silence, DC offset and over-peak generation.
		var peak := 0
		var mean := 0.0
		var checked := 0
		for i in range(0, stream.data.size(), 8):
			var v := stream.data.decode_s16(i)
			peak = maxi(peak, absi(v))
			mean += float(v)
			checked += 1
		mean /= float(maxi(checked, 1))
		if peak < 3000:
			failures.append("loop stream near-silent: " + kind)
		if peak > int(float(spec["peak"]) * 32767.0) + 2:
			failures.append("loop stream over peak spec: " + kind)
		if absf(mean) > 400.0:
			failures.append("loop stream DC offset: " + kind)
	if not ambience_spec("no_such_channel").is_empty() \
			or loop_stream("no_such_channel") != null:
		failures.append("unknown ambience kind must resolve empty")
	if str(_synth_loop_raw("rain", 2205)) \
			!= str(_synth_loop_raw("rain", 2205)):
		failures.append("ambience synth not deterministic")
	for shot in [["chirp", ""], ["thunder_strike", "near"],
			["thunder_strike", "far"]]:
		var stream2 := oneshot_stream(str(shot[0]), str(shot[1]))
		if stream2 == null or stream2.data.size() < 4000:
			failures.append("oneshot stream wrong: " + str(shot))
			continue
		var peak2 := 0
		for i in range(0, stream2.data.size(), 20):
			peak2 = maxi(peak2, absi(stream2.data.decode_s16(i)))
		if peak2 < 3000:
			failures.append("oneshot near-silent: " + str(shot))
	# Mixer plan from polish gains/events/captions.
	var gains := {"birds": 0.0, "rain": 0.8, "thunder": 0.16,
		"cave": 0.5, "wind": 0.3, "water": 0.0, "night": 0.0,
		"rumble": 0.0}
	var events := [
		{"kind": "thunder", "distance_m": 100.0, "gain": 0.9,
			"flash": 0.8, "delay_s": 0.3,
			"caption": Polish.caption_for("thunder")},
		{"kind": "chirp", "gain": 0.4,
			"caption": Polish.caption_for("birds")},
	]
	var mix := ambience_mix_plan(gains, events,
		{"subtitles": true, "flash_scale": 0.5})
	var rain_entry: Dictionary = {}
	var birds_entry: Dictionary = {}
	for p_v in mix["players"]:
		if str((p_v as Dictionary)["channel"]) == "rain":
			rain_entry = p_v
		if str((p_v as Dictionary)["channel"]) == "birds":
			birds_entry = p_v
	if str(rain_entry.get("action", "")) != "play" \
			or absf(float(rain_entry.get("volume_db", 0.0))
				- (linear_to_db(0.8) - 4.0)) > 0.01:
		failures.append("mix plan rain gain/dB wrong")
	if str(birds_entry.get("action", "")) != "stop":
		failures.append("mix plan silent channel must stop")
	if not (mix["captions"] as Array).has(Polish.caption_for("rain")):
		failures.append("mix plan captions must use polish captions")
	if (mix["oneshots"] as Array).size() != 2 \
			or str(mix["oneshots"][0]["variant"]) != "near" \
			or absf(float(mix["oneshots"][0]["flash"]) - 0.4) > 0.001 \
			or absf(float(mix["oneshots"][0]["delay_s"]) - 0.3) > 0.001:
		failures.append("mix plan thunder oneshot wrong")
	var no_subs := ambience_mix_plan(gains, events,
		{"subtitles": false})
	if not (no_subs["captions"] as Array).is_empty():
		failures.append("mix plan must respect subtitles off")
	var muted := ambience_mix_plan(gains, events, {"muted": true})
	for p_v in muted["players"]:
		if str((p_v as Dictionary)["action"]) != "stop":
			failures.append("muted mix plan must stop every loop")
			break
	# Context helper + near-water + headless rig through polish.
	var amb_ctx := make_ambience_ctx("plains", "storm", "realm", 0.5,
		12.0, 32.0, near_water_from_query(query),
		{"ambience_volume": 0.8, "subtitles": true})
	if float(amb_ctx["cave_depth"]) != 20.0 \
			or float(amb_ctx["near_water"]) != 1.0:
		failures.append("ambience ctx helper wrong")
	var rig_result: Dictionary = {}
	for _i in 30:
		rig_result = life.ambience_rig_update(0.1, amb_ctx, null)
	if (rig_result["gains"] as Dictionary).size() \
			!= Polish.AMBIENCE_CHANNELS.size() \
			or float(rig_result["gains"]["rain"]) < 0.1 \
			or float(rig_result["gains"]["cave"]) < 0.3:
		failures.append("ambience rig gains wrong: "
			+ str(rig_result.get("gains", {})))
	if not rig_result.has("captions_changed") \
			or not rig_result.has("flash"):
		failures.append("ambience rig result shape wrong")

	return failures
