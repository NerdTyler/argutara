class_name PartyParkour
extends RefCounted

## Standalone isolated party mode module: Checkpoint Parkour Race.
## Dark fantasy theme ("Spire Ascent"). Hermetic state machine with
## zero FileAccess / user:// I/O inside module or selftest().

const RUN_IDLE := "idle"
const RUN_ACTIVE := "active"
const RUN_FINISHED := "finished"

var course_id: String = "spire_ascent"
var course_name: String = "Spire Ascent"
var checkpoints: Array = []
var fall_y_threshold: float = -4.0
var auto_run_director: bool = false

var runners: Dictionary = {}
var best_splits: Dictionary = {}
var ghost_splits: Array = []
var completed_runs: Array = []


func _init(p_course_id: String = "spire_ascent", p_course_name: String = "Spire Ascent") -> void:
	course_id = p_course_id
	course_name = p_course_name
	checkpoints = _default_course_checkpoints()


static func _default_course_checkpoints() -> Array:
	return [
		{"index": 0, "name": "Gatehouse Start", "pos": Vector3(0.0, 2.0, 0.0)},
		{"index": 1, "name": "Ashen Arch", "pos": Vector3(0.0, 4.0, 14.0)},
		{"index": 2, "name": "Ironbark Bridge", "pos": Vector3(8.0, 6.5, 26.0)},
		{"index": 3, "name": "Rime Ledge", "pos": Vector3(14.0, 10.0, 38.0)},
		{"index": 4, "name": "Belfry Summit", "pos": Vector3(14.0, 14.0, 52.0)},
	]


func set_checkpoints(p_checkpoints: Array) -> bool:
	if p_checkpoints.size() < 2:
		return false
	checkpoints = p_checkpoints.duplicate(true)
	return true


func register_runner(player_id: String, display_name: String = "") -> bool:
	var pid := player_id.strip_edges()
	if pid.is_empty():
		return false
	if runners.has(pid):
		return false
	var label := display_name.strip_edges()
	if label.is_empty():
		label = pid
	runners[pid] = {
		"id": pid,
		"name": label,
		"state": RUN_IDLE,
		"elapsed": 0.0,
		"checkpoint_index": 0,
		"falls": 0,
		"splits": [],
		"split_deltas": [],
		"respawn_pos": checkpoints[0]["pos"],
	}
	return true


func start_run(player_id: String) -> bool:
	if not runners.has(player_id):
		return false
	var r: Dictionary = runners[player_id]
	r["state"] = RUN_ACTIVE
	r["elapsed"] = 0.0
	r["checkpoint_index"] = 0
	r["falls"] = 0
	r["splits"] = [0.0]
	r["split_deltas"] = [0.0]
	r["respawn_pos"] = checkpoints[0]["pos"]
	return true


func tick(delta: float) -> void:
	var dt := maxf(0.0, delta)
	for pid in runners.keys():
		var r: Dictionary = runners[pid]
		if str(r["state"]) == RUN_ACTIVE:
			r["elapsed"] = float(r["elapsed"]) + dt


func reach_checkpoint(player_id: String, checkpoint_idx: int) -> Dictionary:
	if not runners.has(player_id):
		return {"accepted": false, "reason": "unknown_runner"}
	var r: Dictionary = runners[player_id]
	if str(r["state"]) != RUN_ACTIVE:
		return {"accepted": false, "reason": "run_not_active"}
	var expected := int(r["checkpoint_index"]) + 1
	if checkpoint_idx != expected or checkpoint_idx >= checkpoints.size():
		return {"accepted": false, "reason": "out_of_order", "expected": expected}

	var split_time := snappedf(float(r["elapsed"]), 0.001)
	r["checkpoint_index"] = checkpoint_idx
	r["respawn_pos"] = checkpoints[checkpoint_idx]["pos"]
	r["splits"].append(split_time)

	var delta_val := 0.0
	if checkpoint_idx < ghost_splits.size():
		delta_val = snappedf(split_time - float(ghost_splits[checkpoint_idx]), 0.001)
	r["split_deltas"].append(delta_val)

	var finished := checkpoint_idx == checkpoints.size() - 1
	if finished:
		r["state"] = RUN_FINISHED
		_record_finish(player_id, str(r["name"]), split_time, int(r["falls"]), r["splits"].duplicate())

	return {
		"accepted": true,
		"checkpoint_index": checkpoint_idx,
		"split_time": split_time,
		"ghost_delta": delta_val,
		"finished": finished,
	}


func report_fall(player_id: String, current_y: float = -99.0) -> Dictionary:
	if not runners.has(player_id):
		return {"respawned": false}
	var r: Dictionary = runners[player_id]
	if str(r["state"]) != RUN_ACTIVE:
		return {"respawned": false}
	if current_y >= fall_y_threshold:
		return {"respawned": false}
	r["falls"] = int(r["falls"]) + 1
	var cp_idx := int(r["checkpoint_index"])
	var pos: Vector3 = checkpoints[cp_idx]["pos"]
	r["respawn_pos"] = pos
	return {
		"respawned": true,
		"checkpoint_index": cp_idx,
		"respawn_pos": pos,
		"falls": int(r["falls"]),
	}


func _record_finish(player_id: String, display_name: String, total_time: float, falls: int, splits: Array) -> void:
	var entry := {
		"player_id": player_id,
		"name": display_name,
		"time": total_time,
		"falls": falls,
		"splits": splits,
	}
	completed_runs.append(entry)

	if not best_splits.has(player_id) or total_time < float(best_splits[player_id]["time"]):
		best_splits[player_id] = entry.duplicate(true)

	if ghost_splits.is_empty() or total_time < float(ghost_splits[ghost_splits.size() - 1]):
		ghost_splits = splits.duplicate()


func get_leaderboard(limit: int = 10) -> Array:
	var entries: Array = []
	for pid in best_splits.keys():
		entries.append(best_splits[pid].duplicate(true))
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ta := float(a["time"])
		var tb := float(b["time"])
		if not is_equal_approx(ta, tb):
			return ta < tb
		var fa := int(a["falls"])
		var fb := int(b["falls"])
		if fa != fb:
			return fa < fb
		return str(a["player_id"]) < str(b["player_id"])
	)
	if limit > 0 and entries.size() > limit:
		return entries.slice(0, limit)
	return entries


func get_ghost_deltas(player_id: String) -> Array:
	if not runners.has(player_id):
		return []
	return runners[player_id]["split_deltas"].duplicate()


func get_ui_snapshot(focus_player_id: String = "") -> Dictionary:
	var focus: Dictionary = {}
	if not focus_player_id.is_empty() and runners.has(focus_player_id):
		var r: Dictionary = runners[focus_player_id]
		focus = {
			"player_id": focus_player_id,
			"state": str(r["state"]),
			"elapsed": snappedf(float(r["elapsed"]), 0.01),
			"checkpoint_index": int(r["checkpoint_index"]),
			"checkpoint_total": checkpoints.size(),
			"falls": int(r["falls"]),
			"split_deltas": r["split_deltas"].duplicate(),
		}
	return {
		"mode": "party_parkour",
		"title": course_name,
		"course_id": course_id,
		"checkpoint_count": checkpoints.size(),
		"ghost_splits": ghost_splits.duplicate(),
		"leaderboard": get_leaderboard(5),
		"focus_runner": focus,
		"input_hints": {
			"kbm": {
				"jump": "Space",
				"sprint": "Shift",
				"drop_item": "G",
				"reset_to_checkpoint": "R",
			},
			"controller": {
				"jump": "A",
				"sprint": "LS",
				"drop_item": "DPad Down",
				"reset_to_checkpoint": "Y",
			},
		},
	}


func to_dict() -> Dictionary:
	return {
		"course_id": course_id,
		"course_name": course_name,
		"fall_y_threshold": fall_y_threshold,
		"auto_run_director": auto_run_director,
		"ghost_splits": ghost_splits.duplicate(),
		"best_splits": best_splits.duplicate(true),
		"completed_runs": completed_runs.duplicate(true),
		"runners": runners.duplicate(true),
	}


func from_dict(data: Dictionary) -> void:
	if data.is_empty():
		return
	course_id = str(data.get("course_id", "spire_ascent"))
	course_name = str(data.get("course_name", "Spire Ascent"))
	fall_y_threshold = float(data.get("fall_y_threshold", -4.0))
	auto_run_director = bool(data.get("auto_run_director", false))
	var gs: Variant = data.get("ghost_splits", [])
	if typeof(gs) == TYPE_ARRAY:
		ghost_splits = gs.duplicate()
	var bs: Variant = data.get("best_splits", {})
	if typeof(bs) == TYPE_DICTIONARY:
		best_splits = bs.duplicate(true)
	var cr: Variant = data.get("completed_runs", [])
	if typeof(cr) == TYPE_ARRAY:
		completed_runs = cr.duplicate(true)
	var rn: Variant = data.get("runners", {})
	if typeof(rn) == TYPE_DICTIONARY:
		runners = rn.duplicate(true)


static func selftest() -> Array:
	var failures: Array = []
	var course = load("res://scripts/party_parkour.gd").new()
	course.register_runner("b_runner", "Bram")
	course.register_runner("a_runner", "Alrik")
	course.start_run("b_runner")
	course.start_run("a_runner")

	var bad_cp = course.reach_checkpoint("b_runner", 2)
	if bool(bad_cp.get("accepted", true)):
		failures.append("out-of-order checkpoint should be rejected")

	course.tick(5.0)
	course.reach_checkpoint("b_runner", 1)
	course.reach_checkpoint("a_runner", 1)
	var fall_res = course.report_fall("b_runner", -10.0)
	if not bool(fall_res.get("respawned", false)) or int(fall_res.get("checkpoint_index", 0)) != 1:
		failures.append("fall respawn did not return runner to checkpoint 1")

	for cp in [2, 3, 4]:
		course.tick(4.0)
		course.reach_checkpoint("b_runner", cp)
		course.reach_checkpoint("a_runner", cp)

	var lb = course.get_leaderboard(10)
	if lb.size() != 2:
		failures.append("leaderboard expected 2 entries")
	elif str(lb[0]["player_id"]) != "a_runner":
		failures.append("deterministic tie-break failed: fewer falls should rank first")

	# Ghost delta check on a slower second run
	course.start_run("b_runner")
	course.tick(6.0)
	var cp1_retry = course.reach_checkpoint("b_runner", 1)
	if float(cp1_retry.get("ghost_delta", 0.0)) <= 0.0:
		failures.append("ghost delta should be positive when slower than ghost split")

	var snap = course.get_ui_snapshot("b_runner")
	if not snap.has("leaderboard") or not snap.has("input_hints"):
		failures.append("parkour ui snapshot missing required fields")

	var saved = course.to_dict()
	var restored = load("res://scripts/party_parkour.gd").new()
	restored.from_dict(saved)
	if restored.get_leaderboard(5).size() != 2:
		failures.append("from_dict failed to restore leaderboard")
	if restored.auto_run_director:
		failures.append("auto_run_director must default to false")

	return failures
