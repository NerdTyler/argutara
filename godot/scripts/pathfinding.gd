class_name VoxelPathfinding
extends RefCounted

## Voxel A* pathfinding primitive (SYSTEMS lane).
##
## Pure logic: the world is only ever read through a Callable
## `get_block(x, y, z) -> int`, so this runs identically against the
## live chunk store, a schematic, or a synthetic selftest grid, and a
## future Rust-core port can mirror it cell for cell.
##
## A path node is a FEET cell: the cell an entity stands in. A feet
## cell is standable when feet + head cells are passable and the cell
## below is solid ground (or the feet cell is swimmable water).
## Moves: 4-neighbour + optional diagonals (no corner cutting),
## step up 1, drop up to `max_fall`. Lava is never enterable;
## thornbush / water / climbing steps cost extra so routes prefer
## clean ground. Search is budgeted (`max_nodes` expansions) and
## returns a partial path toward the goal instead of hanging a frame.

const AIR := 0
const THORNBUSH := 18
const CROP_BASE := 40 # crops 40..72 are walk-through
const CROP_END := 72
const WATER := 95
const LAVA := 96
const KELP := 98
const SIGN_BLOCK := 254

const DEFAULTS := {
	"max_nodes": 2048, # expansion budget; partial path past this
	"max_fall": 3, # largest safe drop in cells
	"diagonal": true,
	"swim": true, # water feet-cells are standable at extra cost
	"goal_tolerance": 1, # snap an unstandable goal to a nearby cell
	"height": 64, # world height; cells outside 0..height-1 rejected
}

# ---------------------------------------------------------------------------
# Block classification (mirrors main.gd collision walk-through rules)
# ---------------------------------------------------------------------------

static func is_passable(block: int) -> bool:
	return block == AIR or block == WATER or block == KELP \
		or block == THORNBUSH or block == SIGN_BLOCK \
		or (block >= CROP_BASE and block <= CROP_END)

static func is_ground(block: int) -> bool:
	# Solid footing: anything not passable and not a fluid.
	return not is_passable(block) and block != LAVA

static func enter_cost(block: int) -> float:
	# Extra cost for standing in this feet cell (0 = clean air).
	if block == WATER:
		return 2.0
	if block == THORNBUSH:
		return 3.0
	if block == KELP:
		return 1.0
	return 0.0

static func is_standable(get_block: Callable, cell: Vector3i,
		opts: Dictionary = {}) -> bool:
	var height := int(opts.get("height", DEFAULTS["height"]))
	if cell.y < 1 or cell.y + 1 >= height:
		return false
	var feet := int(get_block.call(cell.x, cell.y, cell.z))
	var head := int(get_block.call(cell.x, cell.y + 1, cell.z))
	if feet == LAVA or head == LAVA:
		return false
	if not is_passable(feet) or not is_passable(head):
		return false
	if bool(opts.get("swim", DEFAULTS["swim"])) and feet == WATER:
		return true
	return is_ground(int(get_block.call(cell.x, cell.y - 1, cell.z)))

## Nearest standable cell to `cell` within `radius` (shell search,
## prefers same height, then closest). Returns Vector3i(0,-999,0)
## when nothing standable is in range.
static func find_standable_near(get_block: Callable, cell: Vector3i,
		radius: int, opts: Dictionary = {}) -> Vector3i:
	if is_standable(get_block, cell, opts):
		return cell
	var best := Vector3i(0, -999, 0)
	var best_score := 1e9
	for dy in range(-radius, radius + 1):
		for dz in range(-radius, radius + 1):
			for dx in range(-radius, radius + 1):
				if dx == 0 and dy == 0 and dz == 0:
					continue
				var probe := cell + Vector3i(dx, dy, dz)
				if not is_standable(get_block, probe, opts):
					continue
				var score := Vector3(dx, dy * 2, dz).length()
				if score < best_score:
					best_score = score
					best = probe
	return best

# ---------------------------------------------------------------------------
# A*
# ---------------------------------------------------------------------------

static func _heuristic(a: Vector3i, b: Vector3i) -> float:
	# Octile distance in xz + height difference; admissible for our costs.
	var dx := absi(a.x - b.x)
	var dz := absi(a.z - b.z)
	var diag := mini(dx, dz)
	var straight := maxi(dx, dz) - diag
	return float(straight) + float(diag) * 1.41421 + float(absi(a.y - b.y)) * 0.5

static func _neighbours(get_block: Callable, cell: Vector3i,
		opts: Dictionary) -> Array:
	# Returns [[Vector3i, cost], ...] standable moves out of `cell`.
	var out: Array = []
	var max_fall := int(opts.get("max_fall", DEFAULTS["max_fall"]))
	var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	if bool(opts.get("diagonal", DEFAULTS["diagonal"])):
		dirs.append_array([Vector2i(1, 1), Vector2i(1, -1),
			Vector2i(-1, 1), Vector2i(-1, -1)])
	for d: Vector2i in dirs:
		var diag := d.x != 0 and d.y != 0
		var base_cost := 1.41421 if diag else 1.0
		# Try same level, step up 1, then drops. First standable wins:
		# a higher landing shadows lower ones in the same column.
		for dy in range(1, -max_fall - 1, -1):
			var next := Vector3i(cell.x + d.x, cell.y + dy, cell.z + d.y)
			if not is_standable(get_block, next, opts):
				continue
			if diag:
				# No corner cutting: both orthogonal feet cells at the
				# higher of the two heights must be passable.
				var side_y := maxi(cell.y, next.y)
				var side_a := int(get_block.call(cell.x + d.x, side_y, cell.z))
				var side_b := int(get_block.call(cell.x, side_y, cell.z + d.y))
				if not is_passable(side_a) or not is_passable(side_b):
					break
			var cost := base_cost
			if dy == 1:
				cost += 0.6 # step up
			elif dy < -1:
				cost += float(-dy - 1) * 1.5 # fall risk
			cost += enter_cost(int(get_block.call(next.x, next.y, next.z)))
			out.append([next, cost])
			break
	return out

## Find a path of feet cells from `start` to `goal` (both inclusive).
## Result: {ok, path: Array[Vector3i], cost, expanded, partial, reason}
## `partial` = budget ran out; path leads to the closest node reached.
static func find_path(get_block: Callable, start: Vector3i,
		goal: Vector3i, opts: Dictionary = {}) -> Dictionary:
	var max_nodes := int(opts.get("max_nodes", DEFAULTS["max_nodes"]))
	var tolerance := int(opts.get("goal_tolerance", DEFAULTS["goal_tolerance"]))
	var real_start := find_standable_near(get_block, start, 2, opts)
	if real_start.y == -999:
		return {"ok": false, "path": [], "cost": 0.0, "expanded": 0,
			"partial": false, "reason": "start not standable"}
	var real_goal := find_standable_near(get_block, goal, tolerance, opts)
	if real_goal.y == -999:
		return {"ok": false, "path": [], "cost": 0.0, "expanded": 0,
			"partial": false, "reason": "goal not standable"}
	if real_start == real_goal:
		return {"ok": true, "path": [real_start], "cost": 0.0,
			"expanded": 0, "partial": false, "reason": ""}

	var g_score: Dictionary = {real_start: 0.0}
	var came_from: Dictionary = {}
	var closed: Dictionary = {}
	# Binary heap of [f_score, cell]; GDScript has no priority queue.
	var heap: Array = [[_heuristic(real_start, real_goal), real_start]]
	var expanded := 0
	var best_node := real_start
	var best_h := _heuristic(real_start, real_goal)
	var reached := false

	while not heap.is_empty():
		var current: Vector3i = _heap_pop(heap)[1]
		if closed.has(current):
			continue
		closed[current] = true
		expanded += 1
		if current == real_goal:
			reached = true
			best_node = current
			break
		var h := _heuristic(current, real_goal)
		if h < best_h:
			best_h = h
			best_node = current
		if expanded >= max_nodes:
			break
		for entry in _neighbours(get_block, current, opts):
			var next: Vector3i = entry[0]
			if closed.has(next):
				continue
			var tentative := float(g_score[current]) + float(entry[1])
			if tentative < float(g_score.get(next, 1e18)):
				g_score[next] = tentative
				came_from[next] = current
				_heap_push(heap, [tentative + _heuristic(next, real_goal), next])

	if not reached and best_node == real_start:
		return {"ok": false, "path": [], "cost": 0.0,
			"expanded": expanded, "partial": false,
			"reason": "no route"}
	var path: Array[Vector3i] = []
	var node := best_node
	while true:
		path.push_front(node)
		if node == real_start:
			break
		node = came_from[node]
	return {"ok": reached, "path": path,
		"cost": float(g_score.get(best_node, 0.0)),
		"expanded": expanded, "partial": not reached,
		"reason": "" if reached else "budget exhausted, partial path"}

static func _heap_push(heap: Array, item: Array) -> void:
	heap.append(item)
	var i := heap.size() - 1
	while i > 0:
		var parent := (i - 1) / 2
		if float(heap[parent][0]) <= float(heap[i][0]):
			break
		var tmp: Variant = heap[parent]
		heap[parent] = heap[i]
		heap[i] = tmp
		i = parent

static func _heap_pop(heap: Array) -> Array:
	var top: Array = heap[0]
	var last: Array = heap.pop_back()
	if not heap.is_empty():
		heap[0] = last
		var i := 0
		while true:
			var left := i * 2 + 1
			var right := left + 1
			var smallest := i
			if left < heap.size() and float(heap[left][0]) < float(heap[smallest][0]):
				smallest = left
			if right < heap.size() and float(heap[right][0]) < float(heap[smallest][0]):
				smallest = right
			if smallest == i:
				break
			var tmp: Variant = heap[smallest]
			heap[smallest] = heap[i]
			heap[i] = tmp
			i = smallest
	return top

## String-pulling: drop waypoints reachable in a straight standable
## line, so followers move naturally instead of cell-hopping.
static func smooth_path(get_block: Callable, path: Array,
		opts: Dictionary = {}) -> Array[Vector3i]:
	if path.size() <= 2:
		var copy: Array[Vector3i] = []
		for cell in path:
			copy.append(cell)
		return copy
	var out: Array[Vector3i] = [path[0]]
	var anchor := 0
	for i in range(2, path.size()):
		if not _line_standable(get_block, path[anchor], path[i], opts):
			out.append(path[i - 1])
			anchor = i - 1
	out.append(path[path.size() - 1])
	return out

static func _line_standable(get_block: Callable, a: Vector3i,
		b: Vector3i, opts: Dictionary) -> bool:
	if absi(a.y - b.y) > 1:
		return false
	var from := Vector3(a) + Vector3(0.5, 0.0, 0.5)
	var to := Vector3(b) + Vector3(0.5, 0.0, 0.5)
	var steps := maxi(1, int(from.distance_to(to) * 2.0))
	for i in range(1, steps):
		var p := from.lerp(to, float(i) / float(steps))
		var cell := Vector3i(floori(p.x), roundi(p.y), floori(p.z))
		if not is_standable(get_block, cell, opts) \
				and not is_standable(get_block, cell + Vector3i.UP, opts) \
				and not is_standable(get_block, cell + Vector3i.DOWN, opts):
			return false
	return true

# ---------------------------------------------------------------------------
# Follower: steering state for one entity walking a path.
# ---------------------------------------------------------------------------

class Follower:
	var path: Array[Vector3i] = []
	var index := 0
	var target_cell := Vector3i(0, -999, 0)
	var repath_timer := 0.0

	func set_path(new_path: Array, goal: Vector3i) -> void:
		path.clear()
		for cell in new_path:
			path.append(cell)
		index = 1 if path.size() > 1 else 0
		target_cell = goal
		repath_timer = 1.5

	func clear() -> void:
		path.clear()
		index = 0
		target_cell = Vector3i(0, -999, 0)

	func finished() -> bool:
		return path.is_empty() or index >= path.size()

	## True when the goal moved far, the timer ran out, or we have no
	## path — caller should run find_path again (budgeted, not per frame).
	func needs_repath(goal: Vector3i, delta: float) -> bool:
		repath_timer -= delta
		if target_cell.y != -999 \
				and target_cell.distance_squared_to(goal) > 16:
			return true
		# Finished paths also wait out the timer, so a mob whose route
		# ends short does not re-run A* every frame.
		return repath_timer <= 0.0

	## Horizontal unit direction toward the current waypoint, advancing
	## past reached waypoints. Vector3.ZERO when finished.
	func direction(pos: Vector3) -> Vector3:
		while index < path.size():
			var wp := Vector3(path[index]) + Vector3(0.5, 0.0, 0.5)
			var to := wp - pos
			to.y = 0.0
			if to.length() < 0.55:
				index += 1
				continue
			return to.normalized()
		return Vector3.ZERO

# ---------------------------------------------------------------------------
# Selftest (synthetic grids; no live world needed)
# ---------------------------------------------------------------------------

static func _grid(solid: Dictionary) -> Callable:
	return func(x: int, y: int, z: int) -> int:
		return int(solid.get(Vector3i(x, y, z), 0))

static func _floor(solid: Dictionary, x0: int, x1: int, z0: int, z1: int,
		y: int = 10) -> void:
	for x in range(x0, x1 + 1):
		for z in range(z0, z1 + 1):
			solid[Vector3i(x, y, z)] = 3 # stone

static func selftest() -> Array:
	var failures: Array = []

	# 1. Open floor: straight-ish route, cost near octile distance.
	var solid: Dictionary = {}
	_floor(solid, -2, 20, -2, 20)
	var get_block := _grid(solid)
	var r := find_path(get_block, Vector3i(0, 11, 0), Vector3i(10, 11, 10))
	if not r["ok"] or r["path"].is_empty() \
			or r["path"][0] != Vector3i(0, 11, 0) \
			or r["path"][r["path"].size() - 1] != Vector3i(10, 11, 10):
		failures.append("pathfinding open floor failed: %s" % str(r))
	elif float(r["cost"]) > 15.5:
		failures.append("pathfinding open floor cost too high: %f" % r["cost"])
	# Smoothing collapses an open-floor diagonal to endpoints.
	var smoothed := smooth_path(get_block, r["path"])
	if smoothed.size() > 3:
		failures.append("pathfinding smoothing kept %d points" % smoothed.size())

	# 2. Wall with a one-cell gap: route must thread the gap.
	solid.clear()
	_floor(solid, -2, 20, -2, 20)
	for z in range(-2, 21):
		if z != 5:
			solid[Vector3i(5, 11, z)] = 3
			solid[Vector3i(5, 12, z)] = 3
	r = find_path(get_block, Vector3i(0, 11, 0), Vector3i(10, 11, 0))
	var threaded := false
	for cell: Vector3i in r["path"]:
		if cell.x == 5 and cell.z == 5:
			threaded = true
	if not r["ok"] or not threaded:
		failures.append("pathfinding did not thread wall gap")

	# 3. Sealed goal: honest no-route, not a hang or a fake path.
	for z in range(-2, 21):
		solid[Vector3i(5, 11, z)] = 3
		solid[Vector3i(5, 12, z)] = 3
	r = find_path(get_block, Vector3i(0, 11, 0), Vector3i(10, 11, 0),
		{"max_nodes": 400})
	if r["ok"]:
		failures.append("pathfinding claimed route through sealed wall")

	# 4. Step up 1 works; a 2-high ledge does not (no climbing).
	solid.clear()
	_floor(solid, -2, 20, -2, 20)
	_floor(solid, 6, 20, -2, 20, 11) # raised plateau, feet at y=12
	r = find_path(get_block, Vector3i(0, 11, 0), Vector3i(10, 12, 0))
	if not r["ok"]:
		failures.append("pathfinding step-up failed")
	_floor(solid, 6, 20, -2, 20, 12) # now 2 high
	r = find_path(get_block, Vector3i(0, 11, 0), Vector3i(10, 13, 0),
		{"max_nodes": 400})
	if r["ok"]:
		failures.append("pathfinding climbed a 2-high ledge")

	# 5. Drop of 3 allowed, drop of 5 refused at default max_fall.
	solid.clear()
	_floor(solid, -2, 5, -2, 20, 13)
	_floor(solid, 6, 20, -2, 20, 10)
	r = find_path(get_block, Vector3i(0, 14, 0), Vector3i(10, 11, 0))
	if not r["ok"]:
		failures.append("pathfinding 3-drop failed")
	solid.clear()
	_floor(solid, -2, 5, -2, 20, 15)
	_floor(solid, 6, 20, -2, 20, 10)
	r = find_path(get_block, Vector3i(0, 16, 0), Vector3i(10, 11, 0),
		{"max_nodes": 400})
	if r["ok"]:
		failures.append("pathfinding took a 5-drop")

	# 6. Lava moat: never routed through; thornbush crossed only if forced.
	solid.clear()
	_floor(solid, -2, 20, -2, 20)
	for z in range(-2, 21):
		solid[Vector3i(5, 11, z)] = LAVA
	r = find_path(get_block, Vector3i(0, 11, 0), Vector3i(10, 11, 0),
		{"max_nodes": 600})
	if r["ok"]:
		failures.append("pathfinding crossed lava")
	for z in range(-2, 21):
		solid[Vector3i(5, 11, z)] = THORNBUSH
	r = find_path(get_block, Vector3i(0, 11, 0), Vector3i(10, 11, 0))
	if not r["ok"]:
		failures.append("pathfinding refused forced thornbush crossing")

	# 7. Budget: tiny budget on a long route yields a partial path.
	solid.clear()
	_floor(solid, -2, 60, -2, 20)
	r = find_path(get_block, Vector3i(0, 11, 0), Vector3i(50, 11, 0),
		{"max_nodes": 8})
	if r["ok"] or not r["partial"] or r["path"].is_empty():
		failures.append("pathfinding budget partial wrong: %s" % str(r))

	# 8. Follower advances and finishes; repath triggers on goal move.
	var follower := Follower.new()
	follower.set_path([Vector3i(0, 11, 0), Vector3i(2, 11, 0),
		Vector3i(4, 11, 0)], Vector3i(4, 11, 0))
	var dir := follower.direction(Vector3(0.5, 11, 0.5))
	if dir.x < 0.9:
		failures.append("pathfinding follower direction wrong: %s" % str(dir))
	follower.direction(Vector3(2.5, 11, 0.5))
	follower.direction(Vector3(4.5, 11, 0.5))
	if not follower.finished():
		failures.append("pathfinding follower never finished")
	if not follower.needs_repath(Vector3i(40, 11, 0), 0.0):
		failures.append("pathfinding follower missed repath trigger")

	# 9. Unstandable start/goal reported, goal tolerance snaps.
	solid.clear()
	_floor(solid, -2, 20, -2, 20)
	r = find_path(get_block, Vector3i(0, 30, 0), Vector3i(10, 11, 0))
	if r["ok"] or r["reason"] == "":
		failures.append("pathfinding floating start not reported")
	solid[Vector3i(10, 11, 0)] = 3 # goal cell occupied, tolerance 1
	solid[Vector3i(10, 12, 0)] = 3
	r = find_path(get_block, Vector3i(0, 11, 0), Vector3i(10, 11, 0))
	if not r["ok"]:
		failures.append("pathfinding goal tolerance snap failed")

	return failures
