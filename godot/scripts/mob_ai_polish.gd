# MIT License — Argutara clean-room contribution (Lane 5: mob-ai-polish)
# Pure-math AI polish specs & deterministic steering simulator.
# No 3D navmesh dependency; no bosses; no burned coins; Director default OFF.
#
# Godot 4.8 class_name trap fix:
#   External callers MUST alias preload with *Mod suffix:
#     const MobAiPolishMod = preload("res://scripts/mob_ai_polish.gd")
#   Inside selftest(), use load() + untyped vars (never MobAiPolish.new()).

class_name MobAiPolish
extends RefCounted

# ---------------------------------------------------------------------------
# Constants & Federation Contract
# ---------------------------------------------------------------------------
const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_DOMAIN := "argutara-mob-ai-polish"
const FED_TOPIC := "argutus-fed"
const MAX_APPLIED_IDS := 8192

const DIRECTOR_DEFAULT_ENABLED := false
const HAS_BOSS := false
const BURN_BPS := 0
const BURN_ON_CLAIM := false

# Symbolic terrain cell types
const TERRAIN_SOLID := "solid"
const TERRAIN_HAZARD := "hazard"
const TERRAIN_WATER := "water"
const TERRAIN_LEDGE := "ledge"
const TERRAIN_DOOR := "door"
const TERRAIN_CLIFF := "cliff"
const TERRAIN_OPEN := "open"

const VALID_TERRAINS := [
	TERRAIN_OPEN,
	TERRAIN_SOLID,
	TERRAIN_HAZARD,
	TERRAIN_WATER,
	TERRAIN_LEDGE,
	TERRAIN_DOOR,
	TERRAIN_CLIFF,
]

# AI state labels
const STATE_IDLE := "idle"
const STATE_PATROL := "patrol"
const STATE_CHASE := "chase"
const STATE_FLANK := "flank"
const STATE_FLEE := "flee"
const STATE_RETREAT_LIGHT := "retreat_light"
const STATE_LEASH_RETURN := "leash_return"
const STATE_HOLD_FALLBACK := "hold_fallback"

# Original dark-fantasy archetypes (strictly non-boss)
const ARCHETYPES := {
	"mire_hound": {
		"label": "Mire Hound",
		"is_boss": false,
		"is_hollow": false,
		"max_climb": 1,
		"max_fall": 2,
		"can_open_doors": false,
		"flee_hp_ratio": 0.20,
		"aggro_share_radius": 8.0,
		"alert_cooldown_sec": 6.0,
		"leash_radius": 24.0,
		"move_speed": 4.2,
		"pack_role": "flanker",
	},
	"ash_reaver": {
		"label": "Ash Reaver",
		"is_boss": false,
		"is_hollow": false,
		"max_climb": 1,
		"max_fall": 2,
		"can_open_doors": true,
		"flee_hp_ratio": 0.15,
		"aggro_share_radius": 10.0,
		"alert_cooldown_sec": 8.0,
		"leash_radius": 28.0,
		"move_speed": 3.6,
		"pack_role": "leader",
	},
	"briar_cutthroat": {
		"label": "Briar Cutthroat",
		"is_boss": false,
		"is_hollow": false,
		"max_climb": 1,
		"max_fall": 3,
		"can_open_doors": true,
		"flee_hp_ratio": 0.30,
		"aggro_share_radius": 7.0,
		"alert_cooldown_sec": 5.0,
		"leash_radius": 22.0,
		"move_speed": 4.0,
		"pack_role": "flanker",
	},
	"hollow_warden": {
		"label": "Hollow Warden",
		"is_boss": false,
		"is_hollow": true,
		"max_climb": 1,
		"max_fall": 2,
		"can_open_doors": false,
		"flee_hp_ratio": 0.12,
		"aggro_share_radius": 12.0,
		"alert_cooldown_sec": 7.0,
		"leash_radius": 26.0,
		"move_speed": 3.1,
		"light_retreat_threshold": 0.65,
		"torch_retreat_radius": 5.5,
		"pack_role": "leader",
	},
	"pale_acolyte": {
		"label": "Pale Acolyte",
		"is_boss": false,
		"is_hollow": true,
		"max_climb": 1,
		"max_fall": 1,
		"can_open_doors": true,
		"flee_hp_ratio": 0.35,
		"aggro_share_radius": 9.0,
		"alert_cooldown_sec": 6.5,
		"leash_radius": 20.0,
		"move_speed": 3.0,
		"light_retreat_threshold": 0.55,
		"torch_retreat_radius": 6.0,
		"pack_role": "follower",
	},
	"cinder_stalker": {
		"label": "Cinder Stalker",
		"is_boss": false,
		"is_hollow": false,
		"max_climb": 1,
		"max_fall": 2,
		"can_open_doors": false,
		"flee_hp_ratio": 0.25,
		"aggro_share_radius": 9.5,
		"alert_cooldown_sec": 5.5,
		"leash_radius": 25.0,
		"move_speed": 4.4,
		"pack_role": "flanker",
	},
}

# ---------------------------------------------------------------------------
# Instance State (Federation Sync-Serializable)
# ---------------------------------------------------------------------------
var node_id: String = "local-node"
var instance_id: String = "argutara-default"
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED
var last_seq: int = 0
var last_event_id: String = ""
var applied_ids: Array = []
var applied_id_set: Dictionary = {}
var lww_cursor: Dictionary = {} # key -> {seq, ts, node_id, id}
var custom_archetypes: Dictionary = {}
var policy_overrides: Dictionary = {}
var scenario_results: Dictionary = {}

# ---------------------------------------------------------------------------
# Grid Helpers & A* Pathfinding Solver (2D/3D Symbolic Terrain)
# ---------------------------------------------------------------------------
static func _cell_key(x: int, y: int) -> String:
	return "%d,%d" % [x, y]

static func _vec3i_key(v: Vector3i) -> String:
	return "%d,%d,%d" % [v.x, v.y, v.z]

static func _manhattan_3d(a: Vector3i, b: Vector3i) -> float:
	return float(abs(a.x - b.x) + abs(a.y - b.y) + abs(a.z - b.z))

static func _get_cell_spec(grid: Dictionary, x: int, z: int) -> Dictionary:
	var cells: Dictionary = grid.get("cells", {})
	var k := _cell_key(x, z)
	if cells.has(k):
		var c: Dictionary = cells[k]
		return {
			"terrain": str(c.get("terrain", TERRAIN_OPEN)),
			"height": int(c.get("height", 0)),
			"door_open": bool(c.get("door_open", false)),
			"hazard_cost": float(c.get("hazard_cost", 6.0)),
		}
	return {
		"terrain": TERRAIN_OPEN,
		"height": 0,
		"door_open": false,
		"hazard_cost": 6.0,
	}

static func _in_bounds(grid: Dictionary, x: int, z: int) -> bool:
	var w := int(grid.get("width", 1))
	var h := int(grid.get("depth", 1))
	return x >= 0 and x < w and z >= 0 and z < h

static func _compare_open(a: Dictionary, b: Dictionary) -> bool:
	# Deterministic ordering: lowest f, then lowest h, then x, z, y
	if abs(float(a["f"]) - float(b["f"])) > 0.0001:
		return float(a["f"]) < float(b["f"])
	if abs(float(a["h"]) - float(b["h"])) > 0.0001:
		return float(a["h"]) < float(b["h"])
	var va: Vector3i = a["pos"]
	var vb: Vector3i = b["pos"]
	if va.x != vb.x:
		return va.x < vb.x
	if va.z != vb.z:
		return va.z < vb.z
	return va.y < vb.y

static func solve_astar(grid: Dictionary, start: Vector3i, goal: Vector3i, opts: Dictionary = {}) -> Dictionary:
	var max_climb := int(opts.get("max_climb", 1))
	var max_fall := int(opts.get("max_fall", 2))
	var hazard_penalty := float(opts.get("hazard_penalty", 6.0))
	var water_cost := float(opts.get("water_cost", 2.5))
	var door_cost := float(opts.get("door_cost", 1.5))
	var can_open_doors := bool(opts.get("can_open_doors", false))
	var avoid_hazards_strict := bool(opts.get("avoid_hazards_strict", false))
	var max_iterations := int(opts.get("max_iterations", 1024))

	if not _in_bounds(grid, start.x, start.z) or not _in_bounds(grid, goal.x, goal.z):
		return {
			"status": "unreachable_fallback",
			"reachable": false,
			"path": [start],
			"cost": 0.0,
			"iterations": 0,
			"fallback_reason": "out_of_bounds",
			"hold_anchor": start,
			"crossed_hazards": 0,
			"opened_doors": 0,
		}

	var start_spec := _get_cell_spec(grid, start.x, start.z)
	var start_pos := Vector3i(start.x, int(start_spec["height"]), start.z)
	var goal_spec := _get_cell_spec(grid, goal.x, goal.z)
	var goal_pos := Vector3i(goal.x, int(goal_spec["height"]), goal.z)

	var goal_blocked := (
		str(goal_spec["terrain"]) == TERRAIN_SOLID
		or str(goal_spec["terrain"]) == TERRAIN_CLIFF
		or (str(goal_spec["terrain"]) == TERRAIN_DOOR and not can_open_doors and not bool(goal_spec["door_open"]))
	)

	var open_list: Array = []
	var came_from: Dictionary = {}
	var g_score: Dictionary = {}
	var closed: Dictionary = {}
	var hazard_hits: Dictionary = {}
	var door_hits: Dictionary = {}

	var start_key := _vec3i_key(start_pos)
	g_score[start_key] = 0.0
	hazard_hits[start_key] = 0
	door_hits[start_key] = 0
	var start_h := _manhattan_3d(start_pos, goal_pos)
	open_list.append({"pos": start_pos, "key": start_key, "g": 0.0, "h": start_h, "f": start_h})

	var best_pos: Vector3i = start_pos
	var best_key: String = start_key
	var best_h: float = start_h

	var dirs := [
		Vector2i(1, 0),
		Vector2i(-1, 0),
		Vector2i(0, 1),
		Vector2i(0, -1),
	]

	var iterations := 0
	while open_list.size() > 0 and iterations < max_iterations:
		iterations += 1
		# Pop deterministic minimum
		var best_idx := 0
		for i in range(1, open_list.size()):
			if _compare_open(open_list[i], open_list[best_idx]):
				best_idx = i
		var current: Dictionary = open_list[best_idx]
		open_list.remove_at(best_idx)

		var ckey: String = str(current["key"])
		if closed.has(ckey):
			continue
		closed[ckey] = true

		var cpos: Vector3i = current["pos"]
		var ch := _manhattan_3d(cpos, goal_pos)
		if ch < best_h:
			best_h = ch
			best_pos = cpos
			best_key = ckey

		if not goal_blocked and cpos.x == goal_pos.x and cpos.z == goal_pos.z:
			var full_path := _reconstruct_path(came_from, ckey, cpos)
			return {
				"status": "ok",
				"reachable": true,
				"path": full_path,
				"cost": float(g_score[ckey]),
				"iterations": iterations,
				"fallback_reason": "",
				"hold_anchor": cpos,
				"crossed_hazards": int(hazard_hits.get(ckey, 0)),
				"opened_doors": int(door_hits.get(ckey, 0)),
			}

		for d in dirs:
			var nx: int = cpos.x + int(d.x)
			var nz: int = cpos.z + int(d.y)
			if not _in_bounds(grid, nx, nz):
				continue

			var nspec := _get_cell_spec(grid, nx, nz)
			var terrain := str(nspec["terrain"])
			if terrain == TERRAIN_SOLID or terrain == TERRAIN_CLIFF:
				continue
			if terrain == TERRAIN_HAZARD and avoid_hazards_strict:
				continue
			if terrain == TERRAIN_DOOR and not can_open_doors and not bool(nspec["door_open"]):
				continue

			var ny := int(nspec["height"])
			var delta_y := ny - cpos.y
			if delta_y > max_climb:
				continue
			if delta_y < -max_fall:
				continue

			var step_cost := 1.0
			var h_inc := 0
			var d_inc := 0
			if delta_y > 0:
				step_cost += float(delta_y) * 0.5
			if terrain == TERRAIN_LEDGE and delta_y < 0:
				step_cost += float(abs(delta_y)) * 0.75
			if terrain == TERRAIN_WATER:
				step_cost += water_cost
			elif terrain == TERRAIN_HAZARD:
				step_cost += max(hazard_penalty, float(nspec.get("hazard_cost", hazard_penalty)))
				h_inc = 1
			elif terrain == TERRAIN_DOOR and not bool(nspec["door_open"]):
				step_cost += door_cost
				d_inc = 1

			var npos := Vector3i(nx, ny, nz)
			var nkey := _vec3i_key(npos)
			var tentative_g := float(g_score[ckey]) + step_cost

			if not g_score.has(nkey) or tentative_g < float(g_score[nkey]):
				came_from[nkey] = {"key": ckey, "pos": cpos}
				g_score[nkey] = tentative_g
				hazard_hits[nkey] = int(hazard_hits.get(ckey, 0)) + h_inc
				door_hits[nkey] = int(door_hits.get(ckey, 0)) + d_inc
				var nh := _manhattan_3d(npos, goal_pos)
				open_list.append({"pos": npos, "key": nkey, "g": tentative_g, "h": nh, "f": tentative_g + nh})

	var fallback_path := _reconstruct_path(came_from, best_key, best_pos)
	var reason := "goal_blocked" if goal_blocked else ("iteration_cap" if iterations >= max_iterations else "no_path")
	return {
		"status": "unreachable_fallback",
		"reachable": false,
		"path": fallback_path,
		"cost": float(g_score.get(best_key, 0.0)),
		"iterations": iterations,
		"fallback_reason": reason,
		"hold_anchor": best_pos,
		"crossed_hazards": int(hazard_hits.get(best_key, 0)),
		"opened_doors": int(door_hits.get(best_key, 0)),
	}

static func _reconstruct_path(came_from: Dictionary, end_key: String, end_pos: Vector3i) -> Array:
	var rev: Array = [end_pos]
	var cur_key := end_key
	var guard := 0
	while came_from.has(cur_key) and guard < 4096:
		guard += 1
		var entry: Dictionary = came_from[cur_key]
		rev.append(entry["pos"])
		cur_key = str(entry["key"])
	rev.reverse()
	return rev

# ---------------------------------------------------------------------------
# Group / Pack Behavior
# ---------------------------------------------------------------------------
static func compute_flanking_slots(target_pos: Vector3, count: int, radius: float, heading: float = 0.0) -> Array:
	var slots: Array = []
	if count <= 0:
		return slots
	var safe_radius = max(0.5, radius)
	var step := TAU / float(count)
	for i in range(count):
		var angle := heading + float(i) * step
		slots.append(Vector3(
			target_pos.x + cos(angle) * safe_radius,
			target_pos.y,
			target_pos.z + sin(angle) * safe_radius
		))
	return slots

static func compute_leader_follower_offset(leader_pos: Vector3, leader_heading: float, slot_index: int, spacing: float) -> Vector3:
	var safe_spacing = max(0.5, spacing)
	var row := int(slot_index / 2) + 1
	var side := -1.0 if (slot_index % 2) == 0 else 1.0
	var back_dir := Vector3(-cos(leader_heading), 0.0, -sin(leader_heading))
	var right_dir := Vector3(-sin(leader_heading), 0.0, cos(leader_heading))
	var lateral = safe_spacing * 0.75 * side * float(1 + int(row / 3))
	return leader_pos + back_dir * (safe_spacing * float(row)) + right_dir * lateral

static func evaluate_pack_alerts(units: Array, world_time: float, opts: Dictionary = {}) -> Dictionary:
	var default_radius := float(opts.get("aggro_share_radius", 8.0))
	var default_cooldown := float(opts.get("alert_cooldown_sec", 6.0))
	var alerted_ids: Array = []
	var skipped_cooldown: Array = []
	var pack_targets: Dictionary = {}

	# Sort indices deterministically by unit id
	var ordered: Array = units.duplicate(true)
	ordered.sort_custom(func(a, b): return str(a.get("id", "")) < str(b.get("id", "")))

	var sources: Array = []
	for u in ordered:
		if bool(u.get("aggro", false)) and u.has("target_pos"):
			var last_alert := float(u.get("last_alert_time", -9999.0))
			var cd := float(u.get("alert_cooldown_sec", default_cooldown))
			if (world_time - last_alert) >= cd:
				sources.append(u)
			else:
				skipped_cooldown.append(str(u.get("id", "")))

	for src in sources:
		var src_pack := str(src.get("pack_id", ""))
		if src_pack == "":
			continue
		var src_pos: Vector3 = src.get("pos", Vector3.ZERO)
		var share_r := float(src.get("aggro_share_radius", default_radius))
		var src_target: Vector3 = src.get("target_pos", Vector3.ZERO)
		var src_id := str(src.get("id", ""))

		for u in ordered:
			var uid := str(u.get("id", ""))
			if uid == src_id:
				continue
			if str(u.get("pack_id", "")) != src_pack:
				continue
			if bool(u.get("aggro", false)):
				continue
			var upos: Vector3 = u.get("pos", Vector3.ZERO)
			if src_pos.distance_to(upos) <= share_r:
				var u_last := float(u.get("last_alert_time", -9999.0))
				var u_cd := float(u.get("alert_cooldown_sec", default_cooldown))
				if (world_time - u_last) >= u_cd:
					alerted_ids.append(uid)
					pack_targets[uid] = src_target
				else:
					if not skipped_cooldown.has(uid):
						skipped_cooldown.append(uid)

	return {
		"alerted_ids": alerted_ids,
		"skipped_cooldown": skipped_cooldown,
		"pack_targets": pack_targets,
		"source_count": sources.size(),
	}

# ---------------------------------------------------------------------------
# Flee & Morale Rules
# ---------------------------------------------------------------------------
static func evaluate_morale(unit: Dictionary, env: Dictionary = {}) -> Dictionary:
	var arch_id := str(unit.get("archetype", "mire_hound"))
	var arch: Dictionary = ARCHETYPES.get(arch_id, ARCHETYPES["mire_hound"])

	var hp := float(unit.get("hp", 10.0))
	var max_hp = max(1.0, float(unit.get("max_hp", 10.0)))
	var hp_ratio = hp / max_hp
	var flee_threshold := float(unit.get("flee_hp_ratio", arch.get("flee_hp_ratio", 0.20)))

	var pos: Vector3 = unit.get("pos", Vector3.ZERO)
	var spawn_anchor: Vector3 = unit.get("spawn_anchor", pos)
	var leash_radius := float(unit.get("leash_radius", arch.get("leash_radius", 24.0)))
	var dist_from_anchor := pos.distance_to(spawn_anchor)

	# 1. Leash reset — strictly NO healing exploit
	if dist_from_anchor > leash_radius:
		return {
			"state": STATE_LEASH_RETURN,
			"reason": "leash_exceeded",
			"goal_pos": spawn_anchor,
			"hp_after": hp,
			"no_heal_on_leash": true,
			"regen_suppressed": true,
			"dist_from_anchor": dist_from_anchor,
		}

	# 2. HP threshold flee
	if hp_ratio <= flee_threshold:
		var threat_pos: Vector3 = unit.get("target_pos", env.get("threat_pos", spawn_anchor))
		var away := (pos - threat_pos)
		if away.length() < 0.001:
			away = Vector3(1.0, 0.0, 0.0)
		away = away.normalized()
		return {
			"state": STATE_FLEE,
			"reason": "hp_below_threshold",
			"goal_pos": pos + away * 10.0,
			"hp_after": hp,
			"no_heal_on_leash": true,
			"regen_suppressed": false,
			"hp_ratio": hp_ratio,
		}

	# 3. Daylight / hearth-torch retreat for Hollow/undead archetypes
	var is_hollow := bool(unit.get("is_hollow", arch.get("is_hollow", false)))
	if is_hollow:
		var light_level := float(env.get("daylight", 0.0))
		var light_thresh := float(unit.get("light_retreat_threshold", arch.get("light_retreat_threshold", 0.65)))
		if light_level >= light_thresh:
			var shade_pos: Vector3 = env.get("nearest_shade_pos", spawn_anchor)
			return {
				"state": STATE_RETREAT_LIGHT,
				"reason": "daylight_retreat",
				"goal_pos": shade_pos,
				"hp_after": hp,
				"no_heal_on_leash": true,
				"regen_suppressed": false,
				"light_level": light_level,
			}

		var torches: Array = env.get("hearth_torches", [])
		var torch_radius := float(unit.get("torch_retreat_radius", arch.get("torch_retreat_radius", 5.5)))
		for t in torches:
			var tpos: Vector3 = t if t is Vector3 else Vector3.ZERO
			if pos.distance_to(tpos) <= torch_radius:
				var retreat_dir := (pos - tpos)
				if retreat_dir.length() < 0.001:
					retreat_dir = Vector3(-1.0, 0.0, 0.0)
				retreat_dir = retreat_dir.normalized()
				return {
					"state": STATE_RETREAT_LIGHT,
					"reason": "hearth_torch_retreat",
					"goal_pos": pos + retreat_dir * (torch_radius + 3.0),
					"hp_after": hp,
					"no_heal_on_leash": true,
					"regen_suppressed": false,
					"torch_distance": pos.distance_to(tpos),
				}

	return {
		"state": STATE_CHASE if bool(unit.get("aggro", false)) else STATE_IDLE,
		"reason": "morale_steady",
		"goal_pos": unit.get("target_pos", spawn_anchor),
		"hp_after": hp,
		"no_heal_on_leash": true,
		"regen_suppressed": false,
		"hp_ratio": hp_ratio,
	}

# ---------------------------------------------------------------------------
# Deterministic Steering Simulator
# ---------------------------------------------------------------------------
func step_ai(state: Dictionary, dt: float, env: Dictionary = {}) -> Dictionary:
	var safe_dt = max(0.0, min(dt, 1.0))
	var next := state.duplicate(true)
	var world_time = float(next.get("world_time", 0.0)) + safe_dt
	next["world_time"] = world_time

	var units: Array = next.get("units", [])
	units.sort_custom(func(a, b): return str(a.get("id", "")) < str(b.get("id", "")))

	var alert_report := evaluate_pack_alerts(units, world_time, env)
	var alerted_ids: Array = alert_report["alerted_ids"]
	var pack_targets: Dictionary = alert_report["pack_targets"]

	# Track leader positions for follower spacing
	var leader_map: Dictionary = {}
	for u in units:
		var arch_id := str(u.get("archetype", "mire_hound"))
		var arch: Dictionary = ARCHETYPES.get(arch_id, ARCHETYPES["mire_hound"])
		var role := str(u.get("pack_role", arch.get("pack_role", "flanker")))
		if role == "leader":
			var pid := str(u.get("pack_id", ""))
			if pid != "" and not leader_map.has(pid):
				leader_map[pid] = {
					"pos": u.get("pos", Vector3.ZERO),
					"heading": float(u.get("heading", 0.0)),
				}

	var updated_units: Array = []
	var follower_counter: Dictionary = {}

	for u in units:
		var nu: Dictionary = u.duplicate(true)
		var uid := str(nu.get("id", ""))
		var arch_id := str(nu.get("archetype", "mire_hound"))
		var arch: Dictionary = ARCHETYPES.get(arch_id, ARCHETYPES["mire_hound"])
		var speed := float(nu.get("move_speed", arch.get("move_speed", 3.5)))
		var pos: Vector3 = nu.get("pos", Vector3.ZERO)

		# Apply pack alert share
		if alerted_ids.has(uid):
			nu["aggro"] = true
			nu["target_pos"] = pack_targets[uid]
			nu["last_alert_time"] = world_time

		var morale := evaluate_morale(nu, env)
		var ai_state := str(morale["state"])
		var goal_pos: Vector3 = morale["goal_pos"]

		# Preserve exact HP on leash reset (never heal exploit)
		nu["hp"] = float(morale["hp_after"])
		nu["regen_suppressed"] = bool(morale["regen_suppressed"])

		if ai_state == STATE_CHASE:
			var pid := str(nu.get("pack_id", ""))
			var role := str(nu.get("pack_role", arch.get("pack_role", "flanker")))
			if role == "flanker" and nu.has("flank_slot_index") and nu.has("flank_count"):
				var slots := compute_flanking_slots(
					goal_pos,
					int(nu.get("flank_count", 3)),
					float(nu.get("flank_radius", 2.5)),
					float(nu.get("heading", 0.0))
				)
				var sidx = int(nu.get("flank_slot_index", 0)) % max(1, slots.size())
				goal_pos = slots[sidx]
				ai_state = STATE_FLANK
			elif role == "follower" and pid != "" and leader_map.has(pid):
				var fidx := int(follower_counter.get(pid, 0))
				follower_counter[pid] = fidx + 1
				var linfo: Dictionary = leader_map[pid]
				goal_pos = compute_leader_follower_offset(
					linfo["pos"],
					float(linfo["heading"]),
					fidx,
					float(nu.get("follow_spacing", 2.2))
				)

		# Optional grid path check if env supplies symbolic grid
		if env.has("grid") and ai_state in [STATE_CHASE, STATE_FLANK, STATE_LEASH_RETURN, STATE_RETREAT_LIGHT]:
			var s3 := Vector3i(int(round(pos.x)), int(round(pos.y)), int(round(pos.z)))
			var g3 := Vector3i(int(round(goal_pos.x)), int(round(goal_pos.y)), int(round(goal_pos.z)))
			var res := solve_astar(env["grid"], s3, g3, {
				"max_climb": int(arch.get("max_climb", 1)),
				"max_fall": int(arch.get("max_fall", 2)),
				"can_open_doors": bool(arch.get("can_open_doors", false)),
			})
			if not bool(res["reachable"]):
				ai_state = STATE_HOLD_FALLBACK
				var hold_v: Vector3i = res["hold_anchor"]
				goal_pos = Vector3(float(hold_v.x), float(hold_v.y), float(hold_v.z))
			elif res["path"].size() > 1:
				var wp: Vector3i = res["path"][1]
				goal_pos = Vector3(float(wp.x), float(wp.y), float(wp.z))

		var to_goal := goal_pos - pos
		var dist := to_goal.length()
		if dist > 0.001 and safe_dt > 0.0:
			var step = min(dist, speed * safe_dt)
			var dir := to_goal / dist
			nu["pos"] = pos + dir * step
			nu["heading"] = atan2(dir.z, dir.x)
		nu["state"] = ai_state
		nu["morale_reason"] = str(morale["reason"])
		updated_units.append(nu)

	next["units"] = updated_units
	next["last_alert_report"] = alert_report
	next["director_enabled"] = director_enabled
	next["has_boss"] = HAS_BOSS
	next["burned_coins"] = 0
	return next

# ---------------------------------------------------------------------------
# Built-in Validation Scenarios
# ---------------------------------------------------------------------------
static func get_default_scenarios() -> Array:
	var scenarios: Array = []

	# 1. Climb height 1 passable
	scenarios.append({
		"id": "pf_climb_1_ok",
		"kind": "pathfinding",
		"grid": {
			"width": 4, "depth": 3,
			"cells": {
				"1,1": {"terrain": TERRAIN_OPEN, "height": 1},
				"2,1": {"terrain": TERRAIN_OPEN, "height": 2},
			},
		},
		"start": Vector3i(0, 0, 1),
		"goal": Vector3i(2, 2, 1),
		"opts": {"max_climb": 1, "max_fall": 2},
		"expect_reachable": true,
	})

	# 2. Cliff / climb height 2 blocked
	scenarios.append({
		"id": "pf_cliff_height_blocked",
		"kind": "pathfinding",
		"grid": {
			"width": 3, "depth": 3,
			"cells": {
				"1,0": {"terrain": TERRAIN_CLIFF, "height": 3},
				"1,1": {"terrain": TERRAIN_OPEN, "height": 2},
				"1,2": {"terrain": TERRAIN_CLIFF, "height": 3},
			},
		},
		"start": Vector3i(0, 0, 1),
		"goal": Vector3i(2, 0, 1),
		"opts": {"max_climb": 1, "max_fall": 2},
		"expect_reachable": false,
		"expect_status": "unreachable_fallback",
	})

	# 3. Hazard penalty triggers safe detour
	scenarios.append({
		"id": "pf_hazard_detour",
		"kind": "pathfinding",
		"grid": {
			"width": 3, "depth": 3,
			"cells": {
				"1,1": {"terrain": TERRAIN_HAZARD, "height": 0, "hazard_cost": 12.0},
			},
		},
		"start": Vector3i(0, 0, 1),
		"goal": Vector3i(2, 0, 1),
		"opts": {"hazard_penalty": 12.0},
		"expect_reachable": true,
		"expect_crossed_hazards": 0,
	})

	# 4. Door openable vs locked
	scenarios.append({
		"id": "pf_door_locked_blocked",
		"kind": "pathfinding",
		"grid": {
			"width": 3, "depth": 3,
			"cells": {
				"1,0": {"terrain": TERRAIN_SOLID, "height": 0},
				"1,1": {"terrain": TERRAIN_DOOR, "height": 0, "door_open": false},
				"1,2": {"terrain": TERRAIN_SOLID, "height": 0},
			},
		},
		"start": Vector3i(0, 0, 1),
		"goal": Vector3i(2, 0, 1),
		"opts": {"can_open_doors": false},
		"expect_reachable": false,
	})
	scenarios.append({
		"id": "pf_door_openable_pass",
		"kind": "pathfinding",
		"grid": {
			"width": 3, "depth": 3,
			"cells": {
				"1,0": {"terrain": TERRAIN_SOLID, "height": 0},
				"1,1": {"terrain": TERRAIN_DOOR, "height": 0, "door_open": false},
				"1,2": {"terrain": TERRAIN_SOLID, "height": 0},
			},
		},
		"start": Vector3i(0, 0, 1),
		"goal": Vector3i(2, 0, 1),
		"opts": {"can_open_doors": true},
		"expect_reachable": true,
		"expect_opened_doors": 1,
	})

	# 5. Fall-avoidance ledge limit
	scenarios.append({
		"id": "pf_fall_avoidance_limit",
		"kind": "pathfinding",
		"grid": {
			"width": 3, "depth": 1,
			"cells": {
				"0,0": {"terrain": TERRAIN_LEDGE, "height": 4},
				"1,0": {"terrain": TERRAIN_OPEN, "height": 0},
				"2,0": {"terrain": TERRAIN_OPEN, "height": 0},
			},
		},
		"start": Vector3i(0, 4, 0),
		"goal": Vector3i(2, 0, 0),
		"opts": {"max_climb": 1, "max_fall": 2},
		"expect_reachable": false,
	})

	# 6. Water traversal allowed with higher cost
	scenarios.append({
		"id": "pf_water_traversal",
		"kind": "pathfinding",
		"grid": {
			"width": 3, "depth": 1,
			"cells": {
				"1,0": {"terrain": TERRAIN_WATER, "height": 0},
			},
		},
		"start": Vector3i(0, 0, 0),
		"goal": Vector3i(2, 0, 0),
		"opts": {"water_cost": 2.5},
		"expect_reachable": true,
	})

	# 7. Pack alert share + cooldown
	scenarios.append({
		"id": "pack_aggro_share",
		"kind": "pack",
		"world_time": 10.0,
		"units": [
			{"id": "u_alpha", "pack_id": "mire_1", "pos": Vector3(0, 0, 0), "aggro": true, "target_pos": Vector3(5, 0, 0), "last_alert_time": 0.0, "aggro_share_radius": 8.0},
			{"id": "u_beta", "pack_id": "mire_1", "pos": Vector3(4, 0, 0), "aggro": false, "last_alert_time": 0.0},
			{"id": "u_far", "pack_id": "mire_1", "pos": Vector3(20, 0, 0), "aggro": false, "last_alert_time": 0.0},
			{"id": "u_cd", "pack_id": "mire_1", "pos": Vector3(2, 0, 0), "aggro": false, "last_alert_time": 8.0, "alert_cooldown_sec": 6.0},
		],
		"expect_alerted": ["u_beta"],
	})

	# 8. HP flee morale rule
	scenarios.append({
		"id": "morale_hp_flee",
		"kind": "morale",
		"unit": {"id": "u_flee", "archetype": "briar_cutthroat", "hp": 2.0, "max_hp": 10.0, "pos": Vector3(4, 0, 0), "target_pos": Vector3(0, 0, 0), "spawn_anchor": Vector3(4, 0, 0)},
		"env": {},
		"expect_state": STATE_FLEE,
	})

	# 9. Hollow daylight retreat
	scenarios.append({
		"id": "morale_hollow_daylight",
		"kind": "morale",
		"unit": {"id": "u_hollow", "archetype": "hollow_warden", "hp": 10.0, "max_hp": 10.0, "pos": Vector3(1, 0, 0), "spawn_anchor": Vector3(0, 0, 0)},
		"env": {"daylight": 0.85, "nearest_shade_pos": Vector3(-6, 0, 0)},
		"expect_state": STATE_RETREAT_LIGHT,
		"expect_reason": "daylight_retreat",
	})

	# 10. Hollow hearth-torch retreat
	scenarios.append({
		"id": "morale_hollow_torch",
		"kind": "morale",
		"unit": {"id": "u_acolyte", "archetype": "pale_acolyte", "hp": 8.0, "max_hp": 10.0, "pos": Vector3(2, 0, 0), "spawn_anchor": Vector3(0, 0, 0)},
		"env": {"daylight": 0.1, "hearth_torches": [Vector3(0, 0, 0)]},
		"expect_state": STATE_RETREAT_LIGHT,
		"expect_reason": "hearth_torch_retreat",
	})

	# 11. Leash reset without healing exploit
	scenarios.append({
		"id": "morale_leash_no_heal",
		"kind": "morale",
		"unit": {"id": "u_leash", "archetype": "ash_reaver", "hp": 3.5, "max_hp": 20.0, "pos": Vector3(40, 0, 0), "spawn_anchor": Vector3(0, 0, 0), "leash_radius": 28.0},
		"env": {},
		"expect_state": STATE_LEASH_RETURN,
		"expect_hp_after": 3.5,
		"expect_no_heal": true,
	})

	return scenarios

func validate_scenarios(scenarios: Array = []) -> Dictionary:
	var list: Array = scenarios if scenarios.size() > 0 else get_default_scenarios()
	var passed := 0
	var failed := 0
	var details: Array = []

	for sc in list:
		var sid := str(sc.get("id", "unknown"))
		var kind := str(sc.get("kind", "pathfinding"))
		var ok := true
		var msg := "ok"

		if kind == "pathfinding":
			var res := solve_astar(sc["grid"], sc["start"], sc["goal"], sc.get("opts", {}))
			if sc.has("expect_reachable") and bool(res["reachable"]) != bool(sc["expect_reachable"]):
				ok = false
				msg = "reachable mismatch: got %s expected %s" % [str(res["reachable"]), str(sc["expect_reachable"])]
			if ok and sc.has("expect_status") and str(res["status"]) != str(sc["expect_status"]):
				ok = false
				msg = "status mismatch: got %s expected %s" % [str(res["status"]), str(sc["expect_status"])]
			if ok and sc.has("expect_crossed_hazards") and int(res["crossed_hazards"]) != int(sc["expect_crossed_hazards"]):
				ok = false
				msg = "hazard count mismatch: got %d" % int(res["crossed_hazards"])
			if ok and sc.has("expect_opened_doors") and int(res["opened_doors"]) != int(sc["expect_opened_doors"]):
				ok = false
				msg = "door count mismatch: got %d" % int(res["opened_doors"])
		elif kind == "pack":
			var res_p := evaluate_pack_alerts(sc["units"], float(sc.get("world_time", 0.0)), sc.get("opts", {}))
			if sc.has("expect_alerted") and res_p["alerted_ids"] != sc["expect_alerted"]:
				ok = false
				msg = "alerted mismatch: got %s expected %s" % [str(res_p["alerted_ids"]), str(sc["expect_alerted"])]
		elif kind == "morale":
			var res_m := evaluate_morale(sc["unit"], sc.get("env", {}))
			if sc.has("expect_state") and str(res_m["state"]) != str(sc["expect_state"]):
				ok = false
				msg = "state mismatch: got %s expected %s" % [str(res_m["state"]), str(sc["expect_state"])]
			if ok and sc.has("expect_reason") and str(res_m["reason"]) != str(sc["expect_reason"]):
				ok = false
				msg = "reason mismatch: got %s expected %s" % [str(res_m["reason"]), str(sc["expect_reason"])]
			if ok and sc.has("expect_hp_after") and abs(float(res_m["hp_after"]) - float(sc["expect_hp_after"])) > 0.0001:
				ok = false
				msg = "hp_after mismatch (heal exploit?): got %f" % float(res_m["hp_after"])
			if ok and sc.has("expect_no_heal") and bool(res_m["no_heal_on_leash"]) != bool(sc["expect_no_heal"]):
				ok = false
				msg = "no_heal_on_leash flag mismatch"
		else:
			ok = false
			msg = "unknown scenario kind: %s" % kind

		if ok:
			passed += 1
		else:
			failed += 1
		details.append({"id": sid, "ok": ok, "message": msg})
		scenario_results[sid] = {"ok": ok, "message": msg}

	return {
		"total": list.size(),
		"passed": passed,
		"failed": failed,
		"all_passed": failed == 0,
		"details": details,
	}

# ---------------------------------------------------------------------------
# Federation Sync Event Envelope (kind 30078, LWW seq > ts > node_id > id)
# ---------------------------------------------------------------------------
static func compare_lww(a: Dictionary, b: Dictionary) -> int:
	# Returns 1 if a wins over b, -1 if b wins, 0 if identical
	var seq_a := int(a.get("seq", 0))
	var seq_b := int(b.get("seq", 0))
	if seq_a != seq_b:
		return 1 if seq_a > seq_b else -1
	var ts_a := int(a.get("ts", 0))
	var ts_b := int(b.get("ts", 0))
	if ts_a != ts_b:
		return 1 if ts_a > ts_b else -1
	var node_a := str(a.get("node_id", ""))
	var node_b := str(b.get("node_id", ""))
	if node_a != node_b:
		return 1 if node_a > node_b else -1
	var id_a := str(a.get("id", ""))
	var id_b := str(b.get("id", ""))
	if id_a != id_b:
		return 1 if id_a > id_b else -1
	return 0

func _record_applied_id(idem_key: String) -> void:
	if idem_key == "" or applied_id_set.has(idem_key):
		return
	applied_ids.append(idem_key)
	applied_id_set[idem_key] = true
	while applied_ids.size() > MAX_APPLIED_IDS:
		var evicted := str(applied_ids.pop_front())
		applied_id_set.erase(evicted)

func build_fed_event(event_type: String, data: Dictionary, meta: Dictionary = {}) -> Dictionary:
	last_seq += 1
	var seq := int(meta.get("seq", last_seq))
	var ts := int(meta.get("ts", 0))
	var actor_npub := str(meta.get("actor-npub", meta.get("actor_npub", "")))
	var ev_id := str(meta.get("id", "%s:%d:%d" % [node_id, seq, ts]))
	var idem_key := str(meta.get("idempotency-key", meta.get("idempotency_key", "%s:%s:%d" % [FED_DOMAIN, node_id, seq])))

	var payload := {
		"seq": seq,
		"instance": str(meta.get("instance", instance_id)),
		"ts": ts,
		"type": event_type,
		"prev": str(meta.get("prev", last_event_id)),
		"data": data.duplicate(true),
	}
	last_event_id = ev_id
	return {
		"id": ev_id,
		"kind": FED_KIND,
		"tags": [
			["d", FED_DOMAIN],
			["t", FED_TOPIC],
			["node", node_id],
			["idempotency-key", idem_key],
			["actor-npub", actor_npub],
		],
		"node_id": node_id,
		"idempotency-key": idem_key,
		"actor-npub": actor_npub,
		"content": JSON.stringify(payload),
		"payload": payload,
	}

func apply_fed_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"applied": false, "reason": "invalid_kind"}

	var idem_key := str(event.get("idempotency-key", ""))
	if idem_key != "" and applied_id_set.has(idem_key):
		return {"applied": false, "reason": "duplicate_idempotency_key"}

	var payload: Dictionary = event.get("payload", {})
	if payload.is_empty() and event.has("content"):
		var parsed = JSON.parse_string(str(event["content"]))
		if parsed is Dictionary:
			payload = parsed
	if payload.is_empty():
		return {"applied": false, "reason": "empty_payload"}

	var ev_type := str(payload.get("type", ""))
	var data: Dictionary = payload.get("data", {})
	var ev_meta := {
		"seq": int(payload.get("seq", 0)),
		"ts": int(payload.get("ts", 0)),
		"node_id": str(event.get("node_id", "")),
		"id": str(event.get("id", idem_key)),
	}

	var lww_key := "%s:%s" % [ev_type, str(data.get("key", data.get("id", "default")))]
	if lww_cursor.has(lww_key):
		if compare_lww(ev_meta, lww_cursor[lww_key]) <= 0:
			_record_applied_id(idem_key)
			return {"applied": false, "reason": "lww_stale"}

	if ev_type == "policy_override":
		var pkey := str(data.get("key", ""))
		if pkey != "":
			policy_overrides[pkey] = data.get("value")
	elif ev_type == "archetype_tune":
		var aid := str(data.get("id", ""))
		if aid != "":
			# Never allow boss injection through federation override
			var tuned := data.duplicate(true)
			tuned["is_boss"] = false
			custom_archetypes[aid] = tuned
	elif ev_type == "director_flag":
		# Director stays default OFF unless explicitly toggled
		director_enabled = bool(data.get("enabled", DIRECTOR_DEFAULT_ENABLED))
	else:
		return {"applied": false, "reason": "unknown_event_type"}

	lww_cursor[lww_key] = ev_meta
	last_seq = max(last_seq, int(ev_meta["seq"]))
	last_event_id = str(ev_meta["id"])
	_record_applied_id(idem_key)
	return {"applied": true, "reason": "ok", "type": ev_type}

# ---------------------------------------------------------------------------
# Serialization
# ---------------------------------------------------------------------------
func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"fed_kind": FED_KIND,
		"fed_domain": FED_DOMAIN,
		"fed_topic": FED_TOPIC,
		"max_applied_ids": MAX_APPLIED_IDS,
		"director_enabled": director_enabled,
		"has_boss": HAS_BOSS,
		"burn_bps": BURN_BPS,
		"burn_on_claim": BURN_ON_CLAIM,
		"node_id": node_id,
		"instance_id": instance_id,
		"last_seq": last_seq,
		"last_event_id": last_event_id,
		"applied_ids": applied_ids.duplicate(),
		"lww_cursor": lww_cursor.duplicate(true),
		"custom_archetypes": custom_archetypes.duplicate(true),
		"policy_overrides": policy_overrides.duplicate(true),
		"scenario_results": scenario_results.duplicate(true),
	}

static func from_dict(d: Dictionary) -> MobAiPolish:
	var inst := MobAiPolish.new()
	inst.node_id = str(d.get("node_id", "local-node"))
	inst.instance_id = str(d.get("instance_id", "argutara-default"))
	inst.director_enabled = bool(d.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	inst.last_seq = int(d.get("last_seq", 0))
	inst.last_event_id = str(d.get("last_event_id", ""))
	inst.applied_ids = []
	inst.applied_id_set = {}
	for k in d.get("applied_ids", []):
		inst._record_applied_id(str(k))
	inst.lww_cursor = d.get("lww_cursor", {}).duplicate(true)
	inst.custom_archetypes = d.get("custom_archetypes", {}).duplicate(true)
	inst.policy_overrides = d.get("policy_overrides", {}).duplicate(true)
	inst.scenario_results = d.get("scenario_results", {}).duplicate(true)
	return inst

# ---------------------------------------------------------------------------
# Headless Selftest (Godot 4.8 safe: load() + untyped vars, no ClassName.new())
# ---------------------------------------------------------------------------
static func selftest() -> Array:
	var failures: Array = []
	var script_res = load("res://scripts/mob_ai_polish.gd")
	if script_res == null:
		failures.append("failed to load res://scripts/mob_ai_polish.gd")
		return failures

	var inst = script_res.new()
	var val = inst.validate_scenarios()
	if not bool(val["all_passed"]):
		failures.append("validate_scenarios failed: %s" % str(val["details"]))

	# Verify flanking slot count & deterministic radius
	var slots = inst.compute_flanking_slots(Vector3(0, 0, 0), 4, 3.0, 0.0)
	if slots.size() != 4:
		failures.append("flanking slots expected 4, got %d" % slots.size())

	# Verify step_ai preserves HP on leash reset
	var sim_in = {
		"world_time": 10.0,
		"units": [
			{
				"id": "hound_1",
				"archetype": "mire_hound",
				"pack_id": "p1",
				"hp": 3.0,
				"max_hp": 12.0,
				"pos": Vector3(30, 0, 0),
				"spawn_anchor": Vector3(0, 0, 0),
				"leash_radius": 20.0,
			}
		],
	}
	var sim_out = inst.step_ai(sim_in, 0.25, {})
	if abs(float(sim_out["units"][0]["hp"]) - 3.0) > 0.0001:
		failures.append("step_ai leash reset altered HP")
	if str(sim_out["units"][0]["state"]) != "leash_return":
		failures.append("step_ai expected leash_return state")

	# Verify federation event round-trip & LWW dedup
	var ev1 = inst.build_fed_event("policy_override", {"key": "hazard_penalty", "value": 9.0}, {"ts": 100, "actor-npub": "npub1test"})
	var r1 = inst.apply_fed_event(ev1)
	if not bool(r1["applied"]):
		failures.append("ev1 should apply")
	var r1_dup = inst.apply_fed_event(ev1)
	if bool(r1_dup["applied"]):
		failures.append("duplicate ev1 should be rejected")

	# Serialization round-trip
	var d = inst.to_dict()
	var inst2 = script_res.from_dict(d)
	if int(inst2.last_seq) != int(inst.last_seq):
		failures.append("from_dict last_seq mismatch")
	if bool(inst2.director_enabled) != false:
		failures.append("director_enabled must default false")

	return failures
