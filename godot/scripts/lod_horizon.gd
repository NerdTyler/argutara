class_name LodHorizon
extends Node3D

## Distant-terrain LOD horizon (SYSTEMS lane).
##
## Real chunks mesh out to RADIUS (4 chunks = 64 blocks) and then the
## world just stops at the fog. This node draws simplified terrain
## rings beyond that, sampled straight from the deterministic height
## function — the map is infinite, so the horizon is too; nothing is
## stored, generated chunks are never touched, and player edits are
## (honestly) not reflected at LOD distance.
##
## Three rings, doubling cell size as distance doubles:
##   48..128 blocks @ 4-block cells, 128..256 @ 8, 256..512 @ 16.
## The inner ring starts UNDER the real chunks and sits 0.3 below the
## true surface, so the seam hides beneath meshed terrain instead of
## z-fighting or gapping. Vertex colours come from biome + height
## (water / shore sand / rock / snow line), matching the map palette.
##
## Rebuilds are budgeted: recentring queues rings and one ring builds
## per update() call, so crossing the world never hitches a frame on
## ~13k height samples at once.

# Tyler ruling 2026-12-19: background landscape must look blocky /
# made of actual chunks — stepped voxel columns (flat top + flat
# side faces to lower neighbours), never smooth sloped ribbons.
const RINGS := [
	{"inner": 48.0, "outer": 128.0, "step": 4},
	{"inner": 128.0, "outer": 256.0, "step": 8},
	{"inner": 256.0, "outer": 512.0, "step": 16},
]
const BUILD_BUDGET_US := 700 # per update() call; rings build by rows
const RECENTER_DIST := 32.0 # rebuild after moving this far (blocks)
const SURFACE_DROP := 0.3 # sit below real terrain at the seam

# Biome ids mirror main.gd (BIOME_*). Palette shared with the map UI.
const BIOME_COLORS := {
	0: Color(0.16, 0.32, 0.18), # pine forest
	1: Color(0.45, 0.52, 0.24), # steppe plains
	2: Color(0.62, 0.48, 0.30), # ashland badlands
	3: Color(0.78, 0.82, 0.85), # snow tundra
	4: Color(0.20, 0.30, 0.22), # grave swamp
	5: Color(0.10, 0.20, 0.14), # darkwood
}
const WATER_COLOR := Color(0.10, 0.22, 0.42)
const SAND_COLOR := Color(0.72, 0.64, 0.42)
const ROCK_COLOR := Color(0.42, 0.40, 0.42)
const SNOW_COLOR := Color(0.90, 0.92, 0.95)

var height_fn: Callable # (x, z) -> int surface block y
var biome_fn: Callable # (x, z) -> int biome id
var sea_level := 23
var enabled := true

var _ring_nodes: Array[MeshInstance3D] = []
var _material: StandardMaterial3D
var _center := Vector2.INF # snapped build centre (world xz)
var _queue: Array[int] = [] # ring indices waiting to build
var _job: Dictionary = {} # in-progress incremental ring build
# Job arrays live in members, NOT the job Dictionary: PackedArrays
# fetched from a Dictionary copy-on-write on every append (the dict
# keeps a reference), making emission O(n^2) — measured 31ms rows.
var _job_heights := PackedInt32Array()
var _job_colors := PackedColorArray()
var _job_verts := PackedVector3Array()
var _job_normals := PackedVector3Array()
var _job_vcolors := PackedColorArray()
var quad_count := 0
var last_build_ms := 0.0
var builds := 0

func setup(p_height_fn: Callable, p_biome_fn: Callable,
		p_sea_level: int) -> void:
	height_fn = p_height_fn
	biome_fn = p_biome_fn
	sea_level = p_sea_level
	_material = StandardMaterial3D.new()
	_material.vertex_color_use_as_albedo = true
	_material.roughness = 1.0
	# Distant terrain should not pop with shadow-map range.
	_material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	# Ambience fog (density ~0.004) would erase the horizon past
	# ~250 blocks; rings carry baked aerial-perspective fade instead
	# (see _build_ring), so the horizon reads at any weather.
	_material.disable_fog = true
	for i in RINGS.size():
		var node := MeshInstance3D.new()
		node.name = "LodRing%d" % i
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
		_ring_nodes.append(node)

func set_enabled(on: bool) -> void:
	enabled = on
	visible = on
	if on:
		_center = Vector2.INF # force rebuild on next update

## Call every frame with the player position. Cheap when centred;
## builds at most one queued ring per call.
func update(player_pos: Vector3) -> void:
	if not enabled or height_fn.is_null():
		return
	var snapped := Vector2(
		floorf(player_pos.x / 16.0) * 16.0,
		floorf(player_pos.z / 16.0) * 16.0)
	if _center == Vector2.INF \
			or snapped.distance_to(_center) >= RECENTER_DIST:
		_center = snapped
		_queue.clear()
		for i in RINGS.size():
			_queue.append(i)
	_pump_build()

## Build every ring immediately (screenshot staging, /lod rebuild).
func rebuild_now(player_pos: Vector3) -> void:
	_center = Vector2(floorf(player_pos.x / 16.0) * 16.0,
		floorf(player_pos.z / 16.0) * 16.0)
	_queue.clear()
	_job = {}
	for i in RINGS.size():
		_build_ring(i)

func stats() -> Dictionary:
	return {"rings": _ring_nodes.size(), "quads": quad_count,
		"builds": builds, "last_build_ms": last_build_ms,
		"center": _center, "queued": _queue.size(),
		"outer": RINGS[RINGS.size() - 1]["outer"]}

static func surface_color(biome: int, h: int, sea: int) -> Color:
	if h < sea:
		# Deep water darker; shallows read through the shore colour.
		return WATER_COLOR.lerp(SAND_COLOR,
			clampf(1.0 - float(sea - h) / 6.0, 0.0, 0.45))
	if h <= sea + 1:
		return SAND_COLOR
	if h >= 50:
		return SNOW_COLOR
	if h >= 44:
		return ROCK_COLOR
	var base: Color = BIOME_COLORS.get(biome, BIOME_COLORS[0])
	# Gentle height shading so relief reads at distance.
	var shade := clampf(0.85 + float(h - sea) * 0.012, 0.85, 1.15)
	return Color(base.r * shade, base.g * shade, base.b * shade)

func _surface_y(h: int) -> float:
	return maxf(float(h + 1), float(sea_level + 1)) - SURFACE_DROP

func _pump_build() -> void:
	# Incremental: sample + emit rows inside a strict time budget so
	# recentring never hitches a frame (was: whole ring, 200ms+).
	var deadline := Time.get_ticks_usec() + BUILD_BUDGET_US
	while Time.get_ticks_usec() < deadline:
		if _job.is_empty():
			if _queue.is_empty():
				return
			_job = _begin_ring(_queue.pop_front())
		if _step_ring(_job):
			_finish_ring(_job)
			_job = {}

func _begin_ring(index: int) -> Dictionary:
	var ring: Dictionary = RINGS[index]
	var outer := float(ring["outer"])
	var step := int(ring["step"])
	var cells := int(outer * 2.0) / step
	_job_heights = PackedInt32Array()
	_job_heights.resize(cells * cells)
	_job_colors = PackedColorArray()
	_job_colors.resize(cells * cells)
	_job_verts = PackedVector3Array()
	_job_normals = PackedVector3Array()
	_job_vcolors = PackedColorArray()
	return {"index": index, "inner": float(ring["inner"]), "outer": outer,
		"step": step, "cells": cells, "row": 0, "col": 0, "phase": 0,
		"quads": 0, "started": Time.get_ticks_usec()}

func _cell_in(job: Dictionary, cx: int, cz: int) -> bool:
	var step := int(job["step"])
	var outer := float(job["outer"])
	var center_x := -outer + (float(cx) + 0.5) * step
	var center_z := -outer + (float(cz) + 0.5) * step
	var dist := maxf(absf(center_x), absf(center_z))
	return dist >= float(job["inner"]) and dist < outer

# Returns true when the ring is fully emitted. Processes a slice of
# one row per call (24 cells); caller loops against the time budget,
# so no single call can blow the frame on height sampling.
func _step_ring(job: Dictionary) -> bool:
	var cells := int(job["cells"])
	var step := int(job["step"])
	var outer := float(job["outer"])
	var row := int(job["row"])
	var col0 := int(job["col"])
	var col1 := mini(col0 + 12, cells)
	if int(job["phase"]) == 0:
		for cx in range(col0, col1):
			var wx := int(_center.x - outer) + cx * step + step / 2
			var wz := int(_center.y - outer) + row * step + step / 2
			var h := int(height_fn.call(wx, wz))
			_job_heights[row * cells + cx] = h
			_job_colors[row * cells + cx] = surface_color(
				int(biome_fn.call(wx, wz)), h, sea_level)
	else:
		for cx in range(col0, col1):
			_emit_cell(job, cx, row)
	if col1 >= cells:
		job["col"] = 0
		job["row"] = row + 1
		if row + 1 >= cells:
			if int(job["phase"]) == 0:
				job["phase"] = 1
				job["row"] = 0
				return false
			return true
	else:
		job["col"] = col1
	return false

func _emit_cell(job: Dictionary, cx: int, row: int) -> void:
	var cells := int(job["cells"])
	var step := int(job["step"])
	var outer := float(job["outer"])
	if not _cell_in(job, cx, row):
		return
	var h := _job_heights[row * cells + cx]
	var top_y := _surface_y(h)
	var x0 := _center.x - outer + float(cx * step)
	var z0 := _center.y - outer + float(row * step)
	var x1 := x0 + step
	var z1 := z0 + step
	var dist := maxf(absf((x0 + x1) * 0.5 - _center.x),
		absf((z0 + z1) * 0.5 - _center.y))
	var fade := clampf((dist - 64.0) / 448.0, 0.0, 1.0) * 0.45
	var top_color: Color = _job_colors[row * cells + cx].lerp(
		Color(0.45, 0.55, 0.68), fade)
	_emit_quad(job, Vector3(x0, top_y, z0), Vector3(x0, top_y, z1),
		Vector3(x1, top_y, z1), Vector3(x1, top_y, z0),
		Vector3.UP, top_color)
	if h < sea_level:
		return # water surface: no sides under water
	var side_base := SAND_COLOR if h <= sea_level + 1 else \
		(ROCK_COLOR if h >= 44 else Color(0.36, 0.27, 0.19))
	side_base = side_base.lerp(Color(0.45, 0.55, 0.68), fade)
	for nb in [[1, 0, 0.72], [-1, 0, 0.72], [0, 1, 0.86], [0, -1, 0.86]]:
		var nx := cx + int(nb[0])
		var nz := row + int(nb[1])
		if nx < 0 or nz < 0 or nx >= cells or nz >= cells:
			continue
		if not _cell_in(job, nx, nz):
			continue
		var n_top := _surface_y(_job_heights[nz * cells + nx])
		if n_top >= top_y - 0.01:
			continue
		var sc := side_base * float(nb[2])
		if nb[0] == 1:
			_emit_quad(job, Vector3(x1, n_top, z1), Vector3(x1, n_top, z0),
				Vector3(x1, top_y, z0), Vector3(x1, top_y, z1),
				Vector3.RIGHT, sc)
		elif nb[0] == -1:
			_emit_quad(job, Vector3(x0, n_top, z0), Vector3(x0, n_top, z1),
				Vector3(x0, top_y, z1), Vector3(x0, top_y, z0),
				Vector3.LEFT, sc)
		elif nb[1] == 1:
			_emit_quad(job, Vector3(x0, n_top, z1), Vector3(x1, n_top, z1),
				Vector3(x1, top_y, z1), Vector3(x0, top_y, z1),
				Vector3.BACK, sc)
		else:
			_emit_quad(job, Vector3(x1, n_top, z0), Vector3(x0, n_top, z0),
				Vector3(x0, top_y, z0), Vector3(x1, top_y, z0),
				Vector3.FORWARD, sc)

func _emit_quad(job: Dictionary, a: Vector3, b: Vector3, c: Vector3,
		d: Vector3, normal: Vector3, color: Color) -> void:
	for v in [a, b, c, a, c, d]:
		_job_verts.append(v)
		_job_normals.append(normal)
		_job_vcolors.append(color)
	job["quads"] = int(job["quads"]) + 1

func _finish_ring(job: Dictionary) -> void:
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _job_verts
	arrays[Mesh.ARRAY_NORMAL] = _job_normals
	arrays[Mesh.ARRAY_COLOR] = _job_vcolors
	var mesh := ArrayMesh.new()
	if int(job["quads"]) > 0:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, _material)
	_ring_nodes[int(job["index"])].mesh = mesh
	quad_count = 0
	for node in _ring_nodes:
		if node.mesh and node.mesh.get_surface_count() > 0:
			quad_count += node.mesh.surface_get_array_len(0) / 6
	builds += 1
	last_build_ms = float(Time.get_ticks_usec() - int(job["started"])) / 1000.0

func _build_ring(index: int) -> void:
	# Immediate full build (screenshot staging / selftest only).
	var job := _begin_ring(index)
	while not _step_ring(job):
		pass
	_finish_ring(job)

# ---------------------------------------------------------------------------
# Selftest (synthetic heightfield; no live world needed)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	# Palette rules.
	if surface_color(0, 10, 23) == surface_color(0, 30, 23):
		failures.append("lod water/land colours identical")
	if surface_color(2, 55, 23) != SNOW_COLOR:
		failures.append("lod snow line wrong")
	if surface_color(2, 46, 23) != ROCK_COLOR:
		failures.append("lod rock band wrong")
	# Build all rings over a synthetic hill field with a lake.
	# load() not the class_name: self-reference fails before the
	# global class cache knows this script (fresh checkout / CI).
	var lod = load("res://scripts/lod_horizon.gd").new()
	lod.setup(
		func(x: int, z: int) -> int:
			return 18 + int(14.0 * (0.5 + 0.5 * sin(x * 0.01) * cos(z * 0.013))),
		func(_x: int, _z: int) -> int: return 0,
		23)
	lod.rebuild_now(Vector3(8.5, 30, 8.5))
	var s: Dictionary = lod.stats()
	if int(s["rings"]) != 3 or int(s["quads"]) < 5000:
		failures.append("lod rings/quads wrong: %s" % str(s))
	if int(s["queued"]) != 0:
		failures.append("lod queue not drained after rebuild_now")
	# Recentring builds incrementally inside the time budget: one
	# update() must not finish all rings, but repeated calls drain.
	lod.update(Vector3(8.5 + 64.0, 30, 8.5))
	if lod.stats()["queued"] == 0 and lod._job.is_empty():
		failures.append("lod recenter built everything in one call")
	for i in 2000:
		lod.update(Vector3(8.5 + 64.0, 30, 8.5))
		if lod.stats()["queued"] == 0 and lod._job.is_empty():
			break
	if lod.stats()["queued"] != 0 or not lod._job.is_empty():
		failures.append("lod queue never drained")
	# Blocky check: every emitted vertex normal is axis-aligned and
	# top faces are flat (no sloped ribbon triangles).
	for node in lod._ring_nodes:
		if node.mesh == null or node.mesh.get_surface_count() == 0:
			continue
		var arrs: Array = node.mesh.surface_get_arrays(0)
		var ns: PackedVector3Array = arrs[Mesh.ARRAY_NORMAL]
		for n in ns:
			if absf(n.x) + absf(n.y) + absf(n.z) > 1.01:
				failures.append("lod non-axis-aligned normal (smooth ribbon)")
				break
	# Small move does not requeue.
	lod.update(Vector3(8.5 + 72.0, 30, 8.5))
	if lod.stats()["queued"] != 0:
		failures.append("lod requeued on small move")
	lod.free()
	return failures
