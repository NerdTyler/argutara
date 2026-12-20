class_name EcsRtsim
extends RefCounted
## ECS + RTSim (§4.10 adoption queue): a small entity-component store
## with a real-time-simulation tier system on top, so a world full of
## citizens costs almost nothing until the player is near them.
##
## Entities are integer ids; components are named Dictionaries; a
## per-component index makes query(["citizen", "position"]) cheap.
## Component conventions (all optional, plain data):
##   position {pos: Vector3}            health  {hp, max_hp}
##   citizen  {name, job, faction, village, morale, hunger, wealth,
##             wage, employer (entity id, -1 = none)} (legacy mirror)
##   needs    {hunger 0..100, energy 0..100, morale 0..100, food}
##   job      {role, name, home_pos, work_pos, state, queue: [task],
##             current: task, dest, dest_kind, progress, produced,
##             wage, employer, intent, speed, work_duration}
##   path     {waypoints: [Vector3], index, target, status}
##   ai       {role, intent, blackboard: Dictionary}
##   treasury {coins}                   contract {faction, pay_overdue_days}
##   rtsim    {tier, accum, last_tier}  (managed by this class)
##
## RTSim tiers, by distance to the nearest focus point (players):
##   NEAR    full simulation every tick (behavior tree, movement —
##           via the near_fn hook main.gd supplies), budget-capped.
##   FAR     cheap aggregate step every far_interval seconds of game
##           time: hunger/morale drift, wage transfer from the
##           employer's treasury (named purse, no burned/created
##           money), production counter. No scene nodes needed.
##   DORMANT one coarse step every dormant_interval; accumulated
##           time is capped so a long absence never spirals into a
##           catch-up storm on return.
## Tier changes use hysteresis (promote/demote radii differ) and fire
## on_promote / on_demote hooks so main.gd can materialize or retire
## the NPC's scene node while state lives on in the store.
## Tick budgets are hard caps with a round-robin cursor: deferred
## entities keep their accumulated time and run first next tick, so
## nothing starves and frame cost stays bounded at any population.
##
## Citizens are simulated, not just stored: needs drain/regen
## (hunger, energy, morale), jobs run a task queue with travel +
## work progress + production, and movement follows a budgeted
## path-request queue (path_fn injected by main.gd = A* over the
## voxel grid; straight-line fallback without it). Behavior-tree
## intents enter through set_intent() and become destinations/tasks;
## near_fn (main.gd) decides, this class executes — needs/jobs/path
## advance in every tier, full fidelity near, aggregate far/dormant
## (travel time + production, no per-frame steering). Wages move
## coin employer-treasury -> citizen or not at all.
##
## Hooks for main.gd: one EcsRtsim per world/server; spawn citizens
## from SiteGen rosters (ensure_citizen fills needs/job/path); each
## tick call tick(delta, [player positions], env) with env
## {hour, is_night, work_hours}; set near_fn to tick the behavior
## tree + set_intent for NEAR entities; on_promote/on_demote build
## or retire scene nodes. serialize() feeds the save / relay sync.

const TIER_NEAR := 0
const TIER_FAR := 1
const TIER_DORMANT := 2
const TIER_NAMES := {TIER_NEAR: "near", TIER_FAR: "far",
	TIER_DORMANT: "dormant"}

var near_radius: float = 96.0
var far_radius: float = 512.0 # one region: same/adjacent region = far
var hysteresis: float = 16.0
var far_interval: float = 5.0 # game-seconds between cheap steps
var dormant_interval: float = 60.0
var max_accum: float = 120.0 # catch-up cap, game-seconds
var max_full_per_tick: int = 128
var max_cheap_per_tick: int = 512

## Optional hooks: near_fn(id, components, delta),
## on_promote(id, components), on_demote(id, components).
var near_fn: Callable
var on_promote: Callable
var on_demote: Callable
## path_fn(from: Vector3, to: Vector3) -> Array of Vector3 waypoints
## (empty = no route). Budgeted through the path queue.
var path_fn: Callable
var max_paths_per_tick: int = 8
var env: Dictionary = {"hour": 12.0, "is_night": false,
	"work_hours": true}
var _path_queue: Array = [] # {id, target, priority, seq}
var _path_seq: int = 0

var _next_id: int = 1
var _entities: Dictionary = {} # id -> {components: {}, tags: []}
var _index: Dictionary = {} # component name -> {id: true}
var _cursor: int = 0 # round-robin start offset into sorted ids
var tick_count: int = 0
var last_events: Array = [] # tier changes from the latest tick


# ---------------------------------------------------------------------------
# Entity store
# ---------------------------------------------------------------------------

func spawn(components: Dictionary = {}, tags: Array = []) -> int:
	var id := _next_id
	_next_id += 1
	_entities[id] = {"components": {}, "tags": tags.duplicate()}
	for name_v in components.keys():
		set_component(id, str(name_v), components[name_v])
	if not has_component(id, "rtsim"):
		set_component(id, "rtsim", {"tier": TIER_DORMANT, "accum": 0.0})
	return id


func despawn(id: int) -> bool:
	if not _entities.has(id):
		return false
	for name_v in (_entities[id]["components"] as Dictionary).keys():
		var bucket: Dictionary = _index.get(str(name_v), {})
		bucket.erase(id)
	_entities.erase(id)
	_path_queue = _path_queue.filter(
		func(entry: Dictionary) -> bool: return int(entry["id"]) != id)
	return true


func exists(id: int) -> bool:
	return _entities.has(id)


func count() -> int:
	return _entities.size()


func has_component(id: int, component: String) -> bool:
	return _entities.has(id) \
		and (_entities[id]["components"] as Dictionary).has(component)


func get_component(id: int, component: String) -> Dictionary:
	if not has_component(id, component):
		return {}
	return _entities[id]["components"][component]


func components_of(id: int) -> Dictionary:
	if not _entities.has(id):
		return {}
	return _entities[id]["components"]


func set_component(id: int, component: String, data: Dictionary) -> void:
	if not _entities.has(id):
		return
	_entities[id]["components"][component] = data
	if not _index.has(component):
		_index[component] = {}
	_index[component][id] = true


func remove_component(id: int, component: String) -> void:
	if not has_component(id, component):
		return
	_entities[id]["components"].erase(component)
	(_index.get(component, {}) as Dictionary).erase(id)


func add_tag(id: int, tag: String) -> void:
	if _entities.has(id) and not (_entities[id]["tags"] as Array).has(tag):
		_entities[id]["tags"].append(tag)


func has_tag(id: int, tag: String) -> bool:
	return _entities.has(id) \
		and (_entities[id]["tags"] as Array).has(tag)


## Ids having every required component (and none of `excluded`),
## sorted ascending. Index-backed: starts from the smallest bucket.
func query(required: Array, excluded: Array = []) -> Array:
	if required.is_empty():
		var all: Array = _entities.keys()
		all.sort()
		return all
	var smallest: Dictionary = {}
	var first := true
	for name_v in required:
		var bucket: Dictionary = _index.get(str(name_v), {})
		if first or bucket.size() < smallest.size():
			smallest = bucket
			first = false
	var out: Array = []
	for id_v in smallest.keys():
		var id: int = id_v
		var ok := true
		for name_v in required:
			if not has_component(id, str(name_v)):
				ok = false
				break
		if ok:
			for name_v in excluded:
				if has_component(id, str(name_v)):
					ok = false
					break
		if ok:
			out.append(id)
	out.sort()
	return out


func tier_of(id: int) -> int:
	return int(get_component(id, "rtsim").get("tier", TIER_DORMANT))


func tier_counts() -> Dictionary:
	var counts := {TIER_NEAR: 0, TIER_FAR: 0, TIER_DORMANT: 0}
	for id in query(["rtsim"]):
		counts[tier_of(id)] += 1
	return counts


# ---------------------------------------------------------------------------
# Tier classification
# ---------------------------------------------------------------------------

func classify(pos: Vector3, focuses: Array, current_tier: int) -> int:
	if focuses.is_empty():
		return TIER_DORMANT
	var nearest := 1.0e18
	for focus_v in focuses:
		var focus: Vector3 = focus_v
		nearest = minf(nearest, pos.distance_to(focus))
	# Hysteresis: leaving a tier needs extra distance, so an NPC
	# standing on the boundary does not flap promote/demote.
	var near_edge := near_radius \
		+ (hysteresis if current_tier == TIER_NEAR else 0.0)
	var far_edge := far_radius \
		+ (hysteresis if current_tier <= TIER_FAR else 0.0)
	if nearest <= near_edge:
		return TIER_NEAR
	if nearest <= far_edge:
		return TIER_FAR
	return TIER_DORMANT


# ---------------------------------------------------------------------------
# Simulation tick
# ---------------------------------------------------------------------------

## Advance the sim. `focuses` = player positions (Vector3 array).
## Returns stats: {near, far, dormant, full_run, cheap_run, deferred,
## promotions, demotions}. Budgets are hard caps.
func tick(delta: float, focuses: Array,
		p_env: Dictionary = {}) -> Dictionary:
	tick_count += 1
	last_events = []
	if not p_env.is_empty():
		env = p_env
	var stats := {"near": 0, "far": 0, "dormant": 0, "full_run": 0,
		"cheap_run": 0, "deferred": 0, "promotions": 0, "demotions": 0,
		"paths_run": process_path_queue(),
		"path_queue": _path_queue.size()}
	var ids := query(["position", "rtsim"])
	if ids.is_empty():
		return stats
	# Round-robin: start where last tick left off so budget deferrals
	# rotate fairly instead of always starving the highest ids.
	var start := _cursor % ids.size()
	var ordered: Array = []
	for i in ids.size():
		ordered.append(ids[(start + i) % ids.size()])
	var processed := 0
	for id_v in ordered:
		var id: int = id_v
		var comps := components_of(id)
		var rtsim: Dictionary = comps["rtsim"]
		var pos: Vector3 = comps["position"].get("pos", Vector3.ZERO)
		var old_tier := int(rtsim.get("tier", TIER_DORMANT))
		var tier := classify(pos, focuses, old_tier)
		if tier != old_tier:
			rtsim["tier"] = tier
			var event := {"id": id, "from": old_tier, "to": tier,
				"tick": tick_count}
			last_events.append(event)
			if tier < old_tier:
				stats["promotions"] += 1
				if on_promote.is_valid():
					on_promote.call(id, comps)
			else:
				stats["demotions"] += 1
				if on_demote.is_valid():
					on_demote.call(id, comps)
		stats[TIER_NAMES[tier]] += 1
		rtsim["accum"] = minf(float(rtsim.get("accum", 0.0)) + delta,
			max_accum)
		var ran := false
		match tier:
			TIER_NEAR:
				if int(stats["full_run"]) < max_full_per_tick:
					_full_step(id, comps, delta)
					rtsim["accum"] = 0.0
					stats["full_run"] += 1
					ran = true
			TIER_FAR:
				if float(rtsim["accum"]) >= far_interval:
					if int(stats["cheap_run"]) < max_cheap_per_tick:
						_cheap_step(id, comps, float(rtsim["accum"]))
						rtsim["accum"] = 0.0
						stats["cheap_run"] += 1
						ran = true
				else:
					ran = true # not due yet is not a deferral
			TIER_DORMANT:
				if float(rtsim["accum"]) >= dormant_interval:
					if int(stats["cheap_run"]) < max_cheap_per_tick:
						_cheap_step(id, comps, float(rtsim["accum"]))
						rtsim["accum"] = 0.0
						stats["cheap_run"] += 1
						ran = true
				else:
					ran = true
		if ran:
			processed += 1
		else:
			stats["deferred"] += 1
	# Next tick starts just past the last entity we actually ran, so
	# deferred entities (which kept their accum) go first.
	_cursor = start + processed
	return stats


func _full_step(id: int, comps: Dictionary, delta: float) -> void:
	# Near = full fidelity. main.gd's near_fn ticks the behavior
	# tree and records its decision via set_intent(); needs, jobs
	# and path movement execute here either way, so a citizen with
	# no tree still lives a schedule.
	if near_fn.is_valid():
		near_fn.call(id, comps, delta)
	_advance_citizen(id, comps, delta, true)


func _cheap_step(id: int, comps: Dictionary, elapsed: float) -> void:
	# Far/dormant aggregate step: same needs/jobs state machine,
	# travel as time instead of steering, plus wages. Deterministic
	# per (entity, tick) jitter — no global RNG, so server and
	# replay agree.
	_advance_citizen(id, comps, elapsed, false)
	var citizen: Dictionary = comps.get("citizen", {})
	var job: Dictionary = comps.get("job", {})
	if citizen.is_empty() and job.is_empty():
		return
	# Wages move coin employer-treasury -> citizen, or not at all.
	var wage := int(job.get("wage", citizen.get("wage", 0)))
	var employer := int(job.get("employer", citizen.get("employer", -1)))
	if wage > 0 and employer > 0 and has_component(employer, "treasury"):
		var treasury := get_component(employer, "treasury")
		var paid := mini(wage, int(treasury.get("coins", 0)))
		if paid > 0:
			treasury["coins"] = int(treasury["coins"]) - paid
			citizen["wealth"] = int(citizen.get("wealth", 0)) + paid
			job["wealth"] = int(citizen["wealth"])
			citizen["last_wage_paid"] = paid
		else:
			citizen["last_wage_paid"] = 0


# ---------------------------------------------------------------------------
# Citizens: needs, jobs, task queue, path queue, intent execution
# ---------------------------------------------------------------------------

func ensure_citizen(id: int, defaults: Dictionary = {}) -> void:
	## Fill needs/job/path components from citizen/defaults so every
	## citizen entity runs the same state machine. Idempotent.
	if not exists(id):
		return
	var citizen: Dictionary = get_component(id, "citizen")
	var pos: Vector3 = get_component(id, "position").get("pos",
		Vector3.ZERO)
	if not has_component(id, "needs"):
		set_component(id, "needs", {
			"hunger": float(defaults.get("hunger",
				citizen.get("hunger", 20.0))),
			"energy": float(defaults.get("energy", 80.0)),
			"morale": float(defaults.get("morale",
				citizen.get("morale", 50.0))),
			"food": int(defaults.get("food", 1)),
		})
	if not has_component(id, "job"):
		set_component(id, "job", {
			"role": str(defaults.get("role",
				citizen.get("job", "farmer"))),
			"name": str(defaults.get("name", citizen.get("name", ""))),
			"home_pos": defaults.get("home_pos", pos),
			"work_pos": defaults.get("work_pos", pos),
			"state": "idle", "queue": [], "current": {},
			"dest": pos, "dest_kind": "", "progress": 0.0,
			"produced": int(citizen.get("produced", 0)),
			"wage": int(defaults.get("wage", citizen.get("wage", 0))),
			"employer": int(defaults.get("employer",
				citizen.get("employer", -1))),
			"intent": "", "speed": float(defaults.get("speed", 1.4)),
			"work_duration": float(defaults.get("work_duration", 5.0)),
			"travel_left": 0.0, "timer": 0.0, "retry_left": 0.0,
		})
	if not has_component(id, "path"):
		set_component(id, "path", {"waypoints": [], "index": 0,
			"target": pos, "status": "idle"})


func assign_job(id: int, role: String, work_pos: Vector3,
		home_pos: Vector3, wage: int = 0, employer: int = -1) -> void:
	ensure_citizen(id)
	var job := get_component(id, "job")
	job["role"] = role
	job["work_pos"] = work_pos
	job["home_pos"] = home_pos
	job["wage"] = wage
	job["employer"] = employer
	if str(job.get("state", "")) in ["idle", "working"]:
		job["state"] = "idle" # re-plan toward the new post
		job["dest_kind"] = ""


func enqueue_task(id: int, task: Dictionary) -> bool:
	## task: {kind, target: Vector3, duration, priority (higher
	## first), produce}. Bounded queue; returns false when full.
	ensure_citizen(id)
	var job := get_component(id, "job")
	var queue: Array = job.get("queue", [])
	if queue.size() >= 16:
		return false
	var entry := {"kind": str(task.get("kind", "work")),
		"target": task.get("target", job.get("work_pos", Vector3.ZERO)),
		"duration": maxf(float(task.get("duration", 5.0)), 0.1),
		"priority": int(task.get("priority", 0)),
		"produce": int(task.get("produce", 1))}
	queue.append(entry)
	queue.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["priority"]) > int(b["priority"]))
	job["queue"] = queue
	return true


func request_path(id: int, target: Vector3, priority: int = 0) -> void:
	## Queue a path computation (budgeted in tick). Re-requesting
	## the same target replaces the pending entry, never duplicates.
	if not exists(id):
		return
	ensure_citizen(id)
	for entry in _path_queue:
		if int(entry["id"]) == id:
			entry["target"] = target
			entry["priority"] = maxi(int(entry["priority"]), priority)
			return
	_path_seq += 1
	_path_queue.append({"id": id, "target": target,
		"priority": priority, "seq": _path_seq})
	var path := get_component(id, "path")
	path["status"] = "queued"
	path["target"] = target


func process_path_queue(budget: int = -1) -> int:
	## Run up to `budget` queued path computations, highest
	## priority first, FIFO within a priority. Returns how many ran.
	var limit := max_paths_per_tick if budget < 0 else budget
	_path_queue.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["priority"]) != int(b["priority"]):
			return int(a["priority"]) > int(b["priority"])
		return int(a["seq"]) < int(b["seq"]))
	var ran := 0
	while ran < limit and not _path_queue.is_empty():
		var entry: Dictionary = _path_queue.pop_front()
		var id := int(entry["id"])
		if not exists(id):
			continue
		ensure_citizen(id)
		var from: Vector3 = get_component(id, "position").get("pos",
			Vector3.ZERO)
		var target: Vector3 = entry["target"]
		var waypoints: Array = []
		if path_fn.is_valid():
			var produced: Variant = path_fn.call(from, target)
			if produced is Array:
				waypoints = produced
		else:
			waypoints = [target] # no router injected: straight line
		var path := get_component(id, "path")
		path["waypoints"] = waypoints
		path["index"] = 0
		path["target"] = target
		path["status"] = "ready" if not waypoints.is_empty() else "failed"
		ran += 1
	return ran


func path_queue_size() -> int:
	return _path_queue.size()


func _set_dest(id: int, job: Dictionary, kind: String,
		target: Vector3, priority: int = 0) -> void:
	var pos: Vector3 = get_component(id, "position").get("pos",
		Vector3.ZERO)
	if str(job.get("dest_kind", "")) == kind \
			and (job.get("dest", Vector3.ZERO) as Vector3) \
				.distance_to(target) < 0.5 \
			and str(job.get("state", "")) in ["travel", "working",
				"sleeping", "eating"]:
		return # already heading there / doing it: no queue spam
	job["dest"] = target
	job["dest_kind"] = kind
	job["state"] = "travel"
	job["progress"] = 0.0
	job["travel_left"] = pos.distance_to(target) \
		/ maxf(float(job.get("speed", 1.4)), 0.1)
	request_path(id, target, priority)


func set_intent(id: int, intent: String,
		intent_env: Dictionary = {}) -> void:
	## Behavior-tree decision -> job destination/task. Called every
	## tick by main.gd for NEAR citizens; identical repeats are
	## no-ops, so this never floods the task/path queues.
	if not exists(id) or intent == "":
		return
	ensure_citizen(id)
	var job := get_component(id, "job")
	var needs := get_component(id, "needs")
	var pos: Vector3 = get_component(id, "position").get("pos",
		Vector3.ZERO)
	job["intent"] = intent
	match intent:
		"work", "return_post", "patrol", "guard_camp":
			_set_dest(id, job, "work", job.get("work_pos", pos))
		"go_home":
			_set_dest(id, job, "home", job.get("home_pos", pos))
		"sleep":
			if pos.distance_to(job.get("home_pos", pos)) < 2.0:
				job["state"] = "sleeping"
				job["dest_kind"] = "home"
			else:
				_set_dest(id, job, "home", job.get("home_pos", pos))
		"eat":
			if str(job.get("state", "")) != "eating" \
					and int(needs.get("food", 0)) > 0:
				needs["food"] = int(needs["food"]) - 1
				needs["hunger"] = maxf(
					float(needs.get("hunger", 0.0)) - 45.0, 0.0)
				job["state"] = "eating"
				job["timer"] = 3.0
				job["dest_kind"] = ""
		"flee":
			var threat: Vector3 = intent_env.get("threat_pos",
				pos + Vector3(1, 0, 0))
			var away := pos - threat
			away.y = 0.0
			if away.length() < 0.01:
				away = Vector3(1, 0, 0)
			_set_dest(id, job, "flee",
				pos + away.normalized() * 12.0, 10)
		"engage", "respond_alarm", "follow_employer":
			var target: Vector3 = intent_env.get("target_pos",
				job.get("work_pos", pos))
			_set_dest(id, job, "combat", target, 5)
		"quit_contract", "defect":
			job["contract_active"] = false
			job["employer"] = -1
			job["state"] = "idle"
			job["dest_kind"] = ""
		"demand_pay":
			job["pay_demanded"] = true
		"trade", "idle", "call_backup":
			if str(job.get("state", "")) == "travel":
				job["state"] = "idle"
				job["dest_kind"] = ""


func _advance_citizen(id: int, comps: Dictionary, elapsed: float,
		near: bool) -> void:
	if not comps.has("citizen") and not comps.has("needs") \
			and not comps.has("job"):
		return # not a citizen entity (treasury, prop, ...)
	ensure_citizen(id)
	comps = components_of(id)
	var needs: Dictionary = comps["needs"]
	var job: Dictionary = comps["job"]
	var citizen: Dictionary = comps.get("citizen", {})
	var position: Dictionary = comps["position"]
	var pos: Vector3 = position.get("pos", Vector3.ZERO)
	var state := str(job.get("state", "idle"))

	# Wake for the work day unless exhausted; sleep is a need, not
	# a trap. (BT intent re-asserts sleep at night.)
	if state == "sleeping" and bool(env.get("work_hours", false)) \
			and float(needs.get("energy", 0.0)) > 40.0:
		state = "idle"
		job["state"] = state
		job["dest_kind"] = ""

	_needs_step(comps, elapsed, state == "sleeping", near)

	# Timed states.
	if state == "eating":
		job["timer"] = float(job.get("timer", 0.0)) - elapsed
		if float(job["timer"]) <= 0.0:
			job["state"] = "idle"
		return
	if state == "sleeping":
		return

	# Pick up queued work before schedule defaults.
	if (job.get("current", {}) as Dictionary).is_empty() \
			and not (job.get("queue", []) as Array).is_empty() \
			and state in ["idle", "working"]:
		var task: Dictionary = (job["queue"] as Array).pop_front()
		job["current"] = task
		_set_dest(id, job, "task", task["target"],
			int(task.get("priority", 0)))
		state = "travel"

	# Schedule default: idle citizens head to work in work hours,
	# home at night — even with no behavior tree attached.
	if state == "idle":
		if bool(env.get("is_night", false)):
			_set_dest(id, job, "home", job.get("home_pos", pos))
			state = "travel"
		elif bool(env.get("work_hours", true)):
			_set_dest(id, job, "work", job.get("work_pos", pos))
			state = "travel"

	if state == "travel":
		var dest: Vector3 = job.get("dest", pos)
		var arrived := false
		if near:
			arrived = _follow_path(id, comps, elapsed)
		else:
			job["travel_left"] = float(job.get("travel_left", 0.0)) \
				- elapsed
			if float(job["travel_left"]) <= 0.0 \
					or pos.distance_to(dest) < 0.6:
				position["pos"] = dest
				arrived = true
		if arrived:
			_on_arrive(id, comps)
			if str(job.get("state", "")) == "working":
				# Arrival step also counts as work time, so a
				# budget-deferred far citizen still produces on
				# the step it reaches its post.
				_work_step(id, comps, elapsed)
		return

	if state == "working":
		_work_step(id, comps, elapsed)


func _work_step(id: int, comps: Dictionary, elapsed: float) -> void:
	var job: Dictionary = comps["job"]
	var citizen: Dictionary = comps.get("citizen", {})
	var pos: Vector3 = comps["position"].get("pos", Vector3.ZERO)
	job["progress"] = float(job.get("progress", 0.0)) + elapsed
	var current: Dictionary = job.get("current", {})
	var duration := float(current.get("duration",
		job.get("work_duration", 5.0))) \
		if not current.is_empty() \
		else float(job.get("work_duration", 5.0))
	while float(job["progress"]) >= duration:
		job["progress"] = float(job["progress"]) - duration
		var made := int(current.get("produce", 1)) \
			if not current.is_empty() else 1
		job["produced"] = int(job.get("produced", 0)) + made
		if not citizen.is_empty():
			citizen["produced"] = int(job["produced"])
		if not current.is_empty():
			job["current"] = {}
			job["state"] = "idle"
			job["dest_kind"] = ""
			break
	# End of the work day: head home (BT sleep intent agrees).
	if (job.get("current", {}) as Dictionary).is_empty() \
			and not bool(env.get("work_hours", true)):
		_set_dest(id, job, "home", job.get("home_pos", pos))


func _follow_path(id: int, comps: Dictionary, elapsed: float) -> bool:
	## Near-tier steering along computed waypoints. Returns arrived.
	var job: Dictionary = comps["job"]
	var position: Dictionary = comps["position"]
	var pos: Vector3 = position.get("pos", Vector3.ZERO)
	var dest: Vector3 = job.get("dest", pos)
	if pos.distance_to(dest) < 0.6:
		return true
	var path: Dictionary = comps.get("path", {})
	var status := str(path.get("status", "idle"))
	if status == "failed":
		job["retry_left"] = float(job.get("retry_left", 0.0)) - elapsed
		if float(job["retry_left"]) <= 0.0:
			job["retry_left"] = 2.0
			request_path(id, dest, 1)
		return false
	if status != "ready":
		return false # queued: budget will get to it, stand still
	var waypoints: Array = path.get("waypoints", [])
	var index := int(path.get("index", 0))
	var speed := maxf(float(job.get("speed", 1.4)), 0.1)
	var budget := speed * elapsed
	while budget > 0.0 and index < waypoints.size():
		var waypoint: Vector3 = waypoints[index]
		var to := waypoint - pos
		var dist := to.length()
		if dist < 0.35:
			index += 1
			continue
		var step := minf(budget, dist)
		pos += to / dist * step
		budget -= step
		if step >= dist:
			index += 1
	path["index"] = index
	position["pos"] = pos
	if index >= waypoints.size():
		# Path may end short of the dest (partial A*): close enough
		# counts, otherwise re-request from here.
		if pos.distance_to(dest) < 2.0:
			position["pos"] = dest
			return true
		path["status"] = "idle"
		request_path(id, dest, 1)
	return false


func _on_arrive(id: int, comps: Dictionary) -> void:
	var job: Dictionary = comps["job"]
	var needs: Dictionary = comps["needs"]
	match str(job.get("dest_kind", "")):
		"work", "task":
			job["state"] = "working"
			job["progress"] = 0.0
		"home":
			if bool(env.get("is_night", false)) \
					or str(job.get("intent", "")) == "sleep" \
					or float(needs.get("energy", 100.0)) < 25.0:
				job["state"] = "sleeping"
			else:
				job["state"] = "idle"
			job["dest_kind"] = ""
		_:
			job["state"] = "idle"
			job["dest_kind"] = ""


func _needs_step(comps: Dictionary, elapsed: float,
		sleeping: bool = false, near: bool = true) -> void:
	var needs: Dictionary = comps.get("needs", {})
	var citizen: Dictionary = comps.get("citizen", {})
	if needs.is_empty() and citizen.is_empty():
		return
	if needs.is_empty():
		# Legacy citizen-only entity: original hunger drift.
		var legacy := float(citizen.get("hunger", 0.0)) + elapsed / 6.0
		citizen["hunger"] = minf(legacy, 95.0)
		return
	# Hunger ~1 per 6 game-seconds. Far citizens cap at "very
	# hungry" (they eat off-screen); near ones can hit 100 and
	# their morale pays for it — nobody starves to death off-screen.
	var hunger_cap := 100.0 if near else 95.0
	needs["hunger"] = minf(
		float(needs.get("hunger", 0.0)) + elapsed / 6.0, hunger_cap)
	# Energy: a work day (16h of a 600s day = 400s) drains 100;
	# a night's sleep (200s) restores it.
	if sleeping:
		needs["energy"] = minf(
			float(needs.get("energy", 0.0)) + elapsed / 2.0, 100.0)
	else:
		needs["energy"] = maxf(
			float(needs.get("energy", 80.0)) - elapsed / 4.0, 0.0)
	# Morale drifts toward a needs-derived baseline.
	var baseline := clampf(50.0
		+ (float(needs["energy"]) - 50.0) * 0.2
		- maxf(float(needs["hunger"]) - 60.0, 0.0) * 0.5, 5.0, 95.0)
	var morale := float(needs.get("morale", 50.0))
	needs["morale"] = clampf(morale + (baseline - morale) \
		* minf(elapsed / 300.0, 1.0), 0.0, 100.0)
	# Mirror into the legacy citizen component other systems read.
	if not citizen.is_empty():
		citizen["hunger"] = float(needs["hunger"])
		citizen["morale"] = float(needs["morale"])



# ---------------------------------------------------------------------------
# Persistence (JSON-safe)
# ---------------------------------------------------------------------------

func serialize() -> Dictionary:
	var entities: Array = []
	var ids: Array = _entities.keys()
	ids.sort()
	for id_v in ids:
		var id: int = id_v
		var comps_out: Dictionary = {}
		for name_v in components_of(id).keys():
			comps_out[str(name_v)] = _json_safe(
				components_of(id)[name_v])
		entities.append({"id": id, "components": comps_out,
			"tags": (_entities[id]["tags"] as Array).duplicate()})
	return {"version": 1, "next_id": _next_id, "tick_count": tick_count,
		"entities": entities, "env": env.duplicate(),
		"path_seq": _path_seq,
		"path_queue": _json_safe(_path_queue)}


func deserialize(data: Dictionary) -> bool:
	if int(data.get("version", 0)) != 1:
		return false
	_entities.clear()
	_index.clear()
	_path_queue = []
	_next_id = int(data.get("next_id", 1))
	tick_count = int(data.get("tick_count", 0))
	_path_seq = int(data.get("path_seq", 0))
	if data.get("env") is Dictionary:
		env = data["env"]
	for entry_v in _json_restore(data.get("path_queue", [])):
		if entry_v is Dictionary and entry_v.has("id"):
			_path_queue.append(entry_v)
	for entry_v in data.get("entities", []):
		var entry: Dictionary = entry_v
		var id := int(entry["id"])
		_entities[id] = {"components": {},
			"tags": (entry.get("tags", []) as Array).duplicate()}
		for name_v in (entry["components"] as Dictionary).keys():
			set_component(id, str(name_v),
				_json_restore(entry["components"][name_v]))
		_next_id = maxi(_next_id, id + 1)
	return true


static func _json_safe(value: Variant) -> Variant:
	if value is Vector3:
		return {"__v3": [value.x, value.y, value.z]}
	if value is Vector2i:
		return {"__v2i": [value.x, value.y]}
	if value is Vector2:
		return {"__v2": [value.x, value.y]}
	if value is Dictionary:
		var out: Dictionary = {}
		for key in value.keys():
			out[str(key)] = _json_safe(value[key])
		return out
	if value is Array:
		var out_arr: Array = []
		for item in value:
			out_arr.append(_json_safe(item))
		return out_arr
	return value


static func _json_restore(value: Variant) -> Variant:
	if value is Dictionary:
		if value.has("__v3"):
			var a: Array = value["__v3"]
			return Vector3(float(a[0]), float(a[1]), float(a[2]))
		if value.has("__v2i"):
			var b: Array = value["__v2i"]
			return Vector2i(int(b[0]), int(b[1]))
		if value.has("__v2"):
			var c: Array = value["__v2"]
			return Vector2(float(c[0]), float(c[1]))
		var out: Dictionary = {}
		for key in value.keys():
			out[key] = _json_restore(value[key])
		return out
	if value is Array:
		var out_arr: Array = []
		for item in value:
			out_arr.append(_json_restore(item))
		return out_arr
	return value


# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func _citizen_at(pos: Vector3, extra: Dictionary = {}) -> Dictionary:
	var citizen := {"name": "Test", "job": "farmer", "faction": "Argutus",
		"village": "test", "morale": 50.0, "hunger": 0.0, "wealth": 10,
		"wage": 0, "employer": -1}
	for key in extra.keys():
		citizen[key] = extra[key]
	return {"position": {"pos": pos}, "citizen": citizen,
		"health": {"hp": 20.0, "max_hp": 20.0}}


static func selftest() -> Array:
	var failures: Array = []

	# Store CRUD + index-backed query.
	# load() not the class_name: self-reference fails before the
	# global class cache knows this script (fresh checkout / CI).
	var SelfScript = load("res://scripts/ecs_rtsim.gd")
	var ecs = SelfScript.new()
	var a: int = ecs.spawn(_citizen_at(Vector3.ZERO), ["npc"])
	var b: int = ecs.spawn({"position": {"pos": Vector3(10, 0, 0)},
		"treasury": {"coins": 100}})
	var c: int = ecs.spawn(_citizen_at(Vector3(20, 0, 0)))
	if ecs.count() != 3 or a == b or b == c:
		failures.append("spawn ids/count")
	if ecs.query(["citizen"]) != [a, c]:
		failures.append("query citizen")
	if ecs.query(["citizen"], ["health"]) != []:
		failures.append("query excluded")
	if not ecs.has_tag(a, "npc"):
		failures.append("tags")
	ecs.remove_component(c, "citizen")
	if ecs.query(["citizen"]) != [a]:
		failures.append("query after remove_component")
	ecs.despawn(a)
	if ecs.exists(a) or ecs.query(["position"]) != [b, c]:
		failures.append("despawn cleans index")

	# Tier classification + hysteresis.
	var sim = SelfScript.new()
	if sim.classify(Vector3(50, 0, 0), [Vector3.ZERO],
			TIER_DORMANT) != TIER_NEAR:
		failures.append("classify near")
	if sim.classify(Vector3(300, 0, 0), [Vector3.ZERO],
			TIER_DORMANT) != TIER_FAR:
		failures.append("classify far")
	if sim.classify(Vector3(5000, 0, 0), [Vector3.ZERO],
			TIER_DORMANT) != TIER_DORMANT:
		failures.append("classify dormant")
	if sim.classify(Vector3.ZERO, [], TIER_NEAR) != TIER_DORMANT:
		failures.append("classify no focuses")
	# Just past near_radius: a NEAR entity stays (hysteresis), a FAR
	# one does not promote.
	var edge := Vector3(sim.near_radius + sim.hysteresis - 1.0, 0, 0)
	if sim.classify(edge, [Vector3.ZERO], TIER_NEAR) != TIER_NEAR:
		failures.append("hysteresis holds near")
	if sim.classify(edge, [Vector3.ZERO], TIER_FAR) != TIER_FAR:
		failures.append("hysteresis blocks promotion")

	# Promotion/demotion events + hooks.
	var world = SelfScript.new()
	var promoted: Array = []
	var demoted: Array = []
	world.on_promote = func(id: int, _comps: Dictionary) -> void:
		promoted.append(id)
	world.on_demote = func(id: int, _comps: Dictionary) -> void:
		demoted.append(id)
	var villager: int = world.spawn(_citizen_at(Vector3(10, 0, 0)))
	world.tick(0.05, [Vector3.ZERO])
	if world.tier_of(villager) != TIER_NEAR or promoted != [villager]:
		failures.append("promotion fires hook")
	world.get_component(villager, "position")["pos"] = Vector3(9000, 0, 0)
	world.tick(0.05, [Vector3.ZERO])
	if world.tier_of(villager) != TIER_DORMANT or demoted != [villager]:
		failures.append("demotion fires hook")
	if world.last_events.size() != 1:
		failures.append("tier change events recorded")

	# Near runs full every tick; far only on its interval.
	var rates = SelfScript.new()
	var near_id: int = rates.spawn(_citizen_at(Vector3(5, 0, 0)))
	var far_id: int = rates.spawn(_citizen_at(Vector3(300, 0, 0)))
	var stats: Dictionary = {}
	for _i in 20: # 1 game-second at 20 TPS
		stats = rates.tick(0.05, [Vector3.ZERO])
	if int(stats["full_run"]) != 1 or int(stats["near"]) != 1 \
			or int(stats["far"]) != 1:
		failures.append("tier counts in stats")
	if float(rates.get_component(far_id, "citizen")["hunger"]) != 0.0:
		failures.append("far citizen not stepped before interval")
	for _i in 100: # +5s: far step comes due
		rates.tick(0.05, [Vector3.ZERO])
	if float(rates.get_component(far_id, "citizen")["hunger"]) <= 0.0:
		failures.append("far citizen cheap-stepped on interval")
	if float(rates.get_component(near_id, "citizen")["hunger"]) <= 0.0:
		failures.append("near citizen needs advance")

	# Budgets are hard caps, and deferral rotates (no starvation):
	# 10 far entities, 3 cheap steps/tick, all run within 4 due ticks.
	var budgeted = SelfScript.new()
	budgeted.max_cheap_per_tick = 3
	var far_ids: Array = []
	for i in 10:
		far_ids.append(budgeted.spawn(
			_citizen_at(Vector3(200 + i, 0, 0))))
	var max_cheap_seen := 0
	for _round in 6:
		var s: Dictionary = budgeted.tick(budgeted.far_interval, [Vector3.ZERO])
		max_cheap_seen = maxi(max_cheap_seen, int(s["cheap_run"]))
	if max_cheap_seen > 3:
		failures.append("cheap budget cap")
	var all_ran := true
	for id in far_ids:
		if int(budgeted.get_component(id, "citizen").get(
				"produced", 0)) <= 0:
			all_ran = false
	if not all_ran:
		failures.append("budget deferral starves nobody")

	# Full-step budget cap with many near entities.
	var crowded = SelfScript.new()
	crowded.max_full_per_tick = 5
	for i in 12:
		crowded.spawn(_citizen_at(Vector3(i, 0, 0)))
	var crowd_stats: Dictionary = crowded.tick(0.05, [Vector3.ZERO])
	if int(crowd_stats["full_run"]) != 5 \
			or int(crowd_stats["deferred"]) != 7:
		failures.append("full budget cap + deferred count")

	# Wage conservation: coin moves treasury -> citizen, none minted;
	# an empty treasury pays nothing.
	var econ = SelfScript.new()
	var employer: int = econ.spawn({"position": {"pos": Vector3(300, 0, 0)},
		"treasury": {"coins": 25}})
	var worker: int = econ.spawn(_citizen_at(Vector3(310, 0, 0),
		{"wage": 10, "employer": employer, "wealth": 0}))
	econ.tick(econ.far_interval, [Vector3.ZERO])
	econ.tick(econ.far_interval, [Vector3.ZERO])
	econ.tick(econ.far_interval, [Vector3.ZERO])
	var treasury_coins := int(
		econ.get_component(employer, "treasury")["coins"])
	var worker_wealth := int(
		econ.get_component(worker, "citizen")["wealth"])
	if treasury_coins + worker_wealth != 25:
		failures.append("wage conservation (no burned/minted money)")
	if worker_wealth != 25:
		failures.append("wages paid until treasury empty")

	# Dormant catch-up cap: a huge delta is one coarse step, and
	# accum never exceeds the cap.
	var dormant = SelfScript.new()
	var sleeper: int = dormant.spawn(_citizen_at(Vector3(99999, 0, 0)))
	dormant.tick(100000.0, [Vector3.ZERO])
	if float(dormant.get_component(sleeper, "citizen")["hunger"]) > 95.0:
		failures.append("dormant hunger capped")
	if float(dormant.get_component(sleeper, "rtsim")["accum"]) \
			> dormant.max_accum:
		failures.append("accum capped")

	# Serialize round-trip through actual JSON.
	var saved: Dictionary = econ.serialize()
	var text := JSON.stringify(saved)
	var restored = SelfScript.new()
	if not restored.deserialize(JSON.parse_string(text)):
		failures.append("deserialize accepts own save")
	if restored.count() != econ.count():
		failures.append("serialize entity count")
	var restored_pos: Variant = restored.get_component(
		worker, "position").get("pos")
	if not (restored_pos is Vector3) \
			or (restored_pos as Vector3) != Vector3(310, 0, 0):
		failures.append("serialize Vector3 roundtrip")
	if int(restored.get_component(worker, "citizen")["wealth"]) \
			!= worker_wealth:
		failures.append("serialize citizen roundtrip")
	if restored.deserialize({"version": 99}):
		failures.append("deserialize rejects unknown version")

	# Citizens simulated: needs + job travel/work/production (near).
	var town = SelfScript.new()
	var farmer: int = town.spawn(_citizen_at(Vector3.ZERO))
	town.ensure_citizen(farmer, {"food": 2})
	town.assign_job(farmer, "farmer", Vector3(14, 0, 0), Vector3.ZERO)
	var work_env := {"hour": 10.0, "is_night": false,
		"work_hours": true}
	for _i in 80: # 40 game-seconds: path, walk 14, work, produce
		town.tick(0.5, [Vector3.ZERO], work_env)
	var farmer_job: Dictionary = town.get_component(farmer, "job")
	var farmer_needs: Dictionary = town.get_component(farmer, "needs")
	var farmer_pos: Vector3 = town.get_component(farmer,
		"position")["pos"]
	if farmer_pos.distance_to(Vector3(14, 0, 0)) > 0.6 \
			or str(farmer_job.get("state", "")) != "working" \
			or int(farmer_job.get("produced", 0)) < 1:
		failures.append("citizen travel/work/produce wrong: pos=%s job=%s"
			% [str(farmer_pos), str(farmer_job)])
	if float(farmer_needs["hunger"]) <= 0.0 \
			or float(farmer_needs["energy"]) >= 80.0:
		failures.append("citizen needs do not drain: %s"
			% str(farmer_needs))
	if float(town.get_component(farmer, "citizen")["hunger"]) \
			!= float(farmer_needs["hunger"]):
		failures.append("citizen needs not mirrored to legacy component")

	# Intent execution: eat consumes food, sleep regenerates, flee
	# puts distance between citizen and threat. Repeats don't spam.
	var hungry: int = town.spawn(_citizen_at(Vector3(2, 0, 0)))
	town.ensure_citizen(hungry, {"hunger": 80.0, "food": 1})
	town.set_intent(hungry, "eat")
	town.set_intent(hungry, "eat")
	if float(town.get_component(hungry, "needs")["hunger"]) != 35.0 \
			or int(town.get_component(hungry, "needs")["food"]) != 0:
		failures.append("eat intent wrong: %s"
			% str(town.get_component(hungry, "needs")))
	var sleeper2: int = town.spawn(_citizen_at(Vector3(4, 0, 0)))
	town.ensure_citizen(sleeper2, {"energy": 20.0})
	town.assign_job(sleeper2, "farmer", Vector3(20, 0, 0),
		Vector3(4, 0, 0))
	town.set_intent(sleeper2, "sleep")
	town.tick(10.0, [Vector3.ZERO],
		{"hour": 23.0, "is_night": true, "work_hours": false})
	if float(town.get_component(sleeper2, "needs")["energy"]) != 25.0 \
			or str(town.get_component(sleeper2, "job")["state"]) \
				!= "sleeping":
		failures.append("sleep intent/regen wrong: %s / %s" % [
			str(town.get_component(sleeper2, "needs")),
			str(town.get_component(sleeper2, "job"))])
	var runner: int = town.spawn(_citizen_at(Vector3(6, 0, 0)))
	town.ensure_citizen(runner)
	town.assign_job(runner, "farmer", Vector3(18, 0, 0),
		Vector3(18, 0, 0))
	town.set_intent(runner, "flee", {"threat_pos": Vector3.ZERO})
	var queue_before: int = town.path_queue_size()
	town.set_intent(runner, "flee", {"threat_pos": Vector3.ZERO})
	if town.path_queue_size() != queue_before:
		failures.append("repeated intent spams path queue")
	for _i in 40:
		town.tick(0.5, [Vector3.ZERO], work_env)
	if (town.get_component(runner, "position")["pos"] as Vector3) \
			.distance_to(Vector3.ZERO) < 12.0:
		failures.append("flee intent did not move citizen away")

	# Task queue: priority order + completion produces.
	var tasks = SelfScript.new()
	var hand: int = tasks.spawn(_citizen_at(Vector3.ZERO))
	tasks.ensure_citizen(hand)
	tasks.enqueue_task(hand, {"kind": "low", "target": Vector3.ZERO,
		"duration": 1.0, "priority": 1, "produce": 1})
	tasks.enqueue_task(hand, {"kind": "high", "target": Vector3.ZERO,
		"duration": 1.0, "priority": 9, "produce": 3})
	if str(tasks.get_component(hand, "job")["queue"][0]["kind"]) \
			!= "high":
		failures.append("task queue priority order wrong")
	for _i in 12:
		tasks.tick(0.5, [Vector3.ZERO], work_env)
	if int(tasks.get_component(hand, "job").get("produced", 0)) < 4:
		failures.append("queued tasks did not complete/produce: %s"
			% str(tasks.get_component(hand, "job")))

	# Path queue: budget cap, priority first, injected router, failure.
	var routed = SelfScript.new()
	routed.max_paths_per_tick = 2
	var router_calls: Array = []
	routed.path_fn = func(from: Vector3, to: Vector3) -> Array:
		router_calls.append(to)
		return [(from + to) * 0.5, to]
	var walkers: Array = []
	for i in 5:
		var walker: int = routed.spawn(_citizen_at(Vector3(i, 0, 0)))
		routed.ensure_citizen(walker)
		routed.request_path(walker, Vector3(50 + i, 0, 0), i)
		walkers.append(walker)
	if routed.process_path_queue() != 2 \
			or routed.path_queue_size() != 3 \
			or str(routed.get_component(walkers[4], "path")["status"]) \
				!= "ready" \
			or str(routed.get_component(walkers[0], "path")["status"]) \
				!= "queued" \
			or router_calls.size() != 2 \
			or (router_calls[0] as Vector3).x != 54.0:
		failures.append("path queue budget/priority wrong: calls=%s"
			% str(router_calls))
	routed.path_fn = func(_from: Vector3, _to: Vector3) -> Array:
		return []
	routed.request_path(walkers[0], Vector3(99, 0, 0), 99)
	routed.process_path_queue(1)
	if str(routed.get_component(walkers[0], "path")["status"]) \
			!= "failed":
		failures.append("failed route not recorded on path component")

	# Far aggregate: travel time + production + job wages, no steering.
	var far_town = SelfScript.new()
	var boss: int = far_town.spawn(
		{"position": {"pos": Vector3(300, 0, 0)},
			"treasury": {"coins": 30}})
	var far_hand: int = far_town.spawn(_citizen_at(Vector3(300, 0, 0)))
	far_town.ensure_citizen(far_hand)
	far_town.assign_job(far_hand, "miner", Vector3(314, 0, 0),
		Vector3(300, 0, 0), 10, boss)
	for _i in 4:
		far_town.tick(far_town.far_interval, [Vector3.ZERO], work_env)
	var far_job: Dictionary = far_town.get_component(far_hand, "job")
	if (far_town.get_component(far_hand, "position")["pos"] as Vector3) \
				!= Vector3(314, 0, 0) \
			or int(far_job.get("produced", 0)) < 1:
		failures.append("far citizen travel/produce wrong: %s" % str(far_job))
	var far_treasury := int(
		far_town.get_component(boss, "treasury")["coins"])
	var far_wealth := int(
		far_town.get_component(far_hand, "citizen").get("wealth", 0))
	if far_treasury + far_wealth != 40: # 30 treasury + 10 starting
		failures.append("far job wage conservation wrong: %d + %d"
			% [far_treasury, far_wealth])

	# Path queue survives serialize/deserialize.
	routed.request_path(walkers[1], Vector3(77, 0, 0), 3)
	var routed_saved: Dictionary = routed.serialize()
	var routed_back = SelfScript.new()
	if not routed_back.deserialize(
			JSON.parse_string(JSON.stringify(routed_saved))) \
			or routed_back.path_queue_size() != routed.path_queue_size():
		failures.append("path queue serialize roundtrip wrong")


	return failures
