class_name PartySpleef
extends RefCounted

## Standalone isolated party mode module: Crumbling-Floor Spleef.
## Dark fantasy theme ("Ashfall Pit"). Hermetic state machine with
## zero FileAccess / user:// I/O inside module or selftest().

const PHASE_LOBBY := "lobby"
const PHASE_COUNTDOWN := "countdown"
const PHASE_ACTIVE := "active"
const PHASE_FINISHED := "finished"

const CELL_INTACT := 0
const CELL_CRACKING := 1
const CELL_BROKEN := 2

const STATUS_ALIVE := "alive"
const STATUS_ELIMINATED := "eliminated"
const STATUS_SPECTATOR := "spectator"

var phase: String = PHASE_LOBBY
var grid_width: int = 8
var grid_depth: int = 8
var layer_count: int = 2
var crumble_delay: float = 0.65
var countdown_duration: float = 3.0
var round_duration: float = 120.0
var sudden_decay_at: float = 90.0
var sudden_decay_interval: float = 2.0

var round_index: int = 0
var countdown_remaining: float = 0.0
var elapsed_time: float = 0.0
var _decay_accum: float = 0.0
var _rng_cursor: int = 0

var cells: Dictionary = {}
var players: Dictionary = {}
var elimination_order: Array = []
var winner_id: String = ""
var auto_run_director: bool = false


func _init(p_width: int = 8, p_depth: int = 8, p_layers: int = 2) -> void:
	grid_width = maxi(3, p_width)
	grid_depth = maxi(3, p_depth)
	layer_count = maxi(1, p_layers)
	_rebuild_arena()


func _cell_key(layer: int, x: int, z: int) -> String:
	return "%d:%d:%d" % [layer, x, z]


func _rebuild_arena() -> void:
	cells.clear()
	for l in range(layer_count):
		for x in range(grid_width):
			for z in range(grid_depth):
				cells[_cell_key(l, x, z)] = {
					"layer": l,
					"x": x,
					"z": z,
					"state": CELL_INTACT,
					"timer": 0.0,
				}


func add_player(player_id: String, display_name: String = "") -> bool:
	var pid := player_id.strip_edges()
	if pid.is_empty():
		return false
	if players.has(pid):
		return false
	var label := display_name.strip_edges()
	if label.is_empty():
		label = pid
	var role := STATUS_ALIVE if phase == PHASE_LOBBY else STATUS_SPECTATOR
	players[pid] = {
		"id": pid,
		"name": label,
		"status": role,
		"eliminated_at": -1.0,
		"spectate_target": "",
		"blocks_broken": 0,
	}
	return true


func remove_player(player_id: String) -> bool:
	if not players.has(player_id):
		return false
	players.erase(player_id)
	if winner_id == player_id:
		winner_id = ""
	if phase == PHASE_ACTIVE:
		_check_victory()
	return true


func start_round() -> bool:
	if players.size() < 2:
		return false
	round_index += 1
	_rebuild_arena()
	elimination_order.clear()
	winner_id = ""
	elapsed_time = 0.0
	_decay_accum = 0.0
	countdown_remaining = countdown_duration
	phase = PHASE_COUNTDOWN
	for pid in players.keys():
		players[pid]["status"] = STATUS_ALIVE
		players[pid]["eliminated_at"] = -1.0
		players[pid]["spectate_target"] = ""
		players[pid]["blocks_broken"] = 0
	return true


func rematch_reset() -> bool:
	_rebuild_arena()
	elimination_order.clear()
	winner_id = ""
	elapsed_time = 0.0
	_decay_accum = 0.0
	countdown_remaining = 0.0
	phase = PHASE_LOBBY
	for pid in players.keys():
		players[pid]["status"] = STATUS_ALIVE
		players[pid]["eliminated_at"] = -1.0
		players[pid]["spectate_target"] = ""
		players[pid]["blocks_broken"] = 0
	return true


func trigger_cell(layer: int, x: int, z: int, breaker_id: String = "") -> bool:
	if phase != PHASE_ACTIVE:
		return false
	var key := _cell_key(layer, x, z)
	if not cells.has(key):
		return false
	var cell: Dictionary = cells[key]
	if int(cell["state"]) != CELL_INTACT:
		return false
	cell["state"] = CELL_CRACKING
	cell["timer"] = crumble_delay
	if not breaker_id.is_empty() and players.has(breaker_id):
		players[breaker_id]["blocks_broken"] = int(players[breaker_id]["blocks_broken"]) + 1
	return true


func eliminate_player(player_id: String) -> bool:
	if phase != PHASE_ACTIVE:
		return false
	if not players.has(player_id):
		return false
	var p: Dictionary = players[player_id]
	if str(p["status"]) != STATUS_ALIVE:
		return false
	p["status"] = STATUS_SPECTATOR
	p["eliminated_at"] = elapsed_time
	elimination_order.append(player_id)
	p["spectate_target"] = _first_alive_player()
	_check_victory()
	return true


func cycle_spectate_target(spectator_id: String, step: int = 1) -> String:
	if not players.has(spectator_id):
		return ""
	var p: Dictionary = players[spectator_id]
	if str(p["status"]) != STATUS_SPECTATOR:
		return ""
	var alive := alive_player_ids()
	if alive.is_empty():
		p["spectate_target"] = ""
		return ""
	var cur := str(p.get("spectate_target", ""))
	var idx := alive.find(cur)
	if idx == -1:
		p["spectate_target"] = alive[0]
	else:
		var next_idx := (idx + step) % alive.size()
		if next_idx < 0:
			next_idx += alive.size()
		p["spectate_target"] = alive[next_idx]
	return str(p["spectate_target"])


func tick(delta: float) -> void:
	var dt := maxf(0.0, delta)
	if phase == PHASE_COUNTDOWN:
		countdown_remaining -= dt
		if countdown_remaining <= 0.0:
			countdown_remaining = 0.0
			phase = PHASE_ACTIVE
		return
	if phase != PHASE_ACTIVE:
		return

	elapsed_time += dt
	for key in cells.keys():
		var cell: Dictionary = cells[key]
		if int(cell["state"]) == CELL_CRACKING:
			cell["timer"] = float(cell["timer"]) - dt
			if float(cell["timer"]) <= 0.0:
				cell["state"] = CELL_BROKEN
				cell["timer"] = 0.0

	if elapsed_time >= sudden_decay_at:
		_decay_accum += dt
		if _decay_accum >= sudden_decay_interval:
			_decay_accum -= sudden_decay_interval
			_decay_next_intact_cell()

	if elapsed_time >= round_duration:
		_finish_by_timeout()


func _decay_next_intact_cell() -> void:
	var keys := cells.keys()
	keys.sort()
	if keys.is_empty():
		return
	var total := keys.size()
	for offset in range(total):
		var idx := (_rng_cursor + offset) % total
		var key: String = keys[idx]
		var cell: Dictionary = cells[key]
		if int(cell["state"]) == CELL_INTACT:
			cell["state"] = CELL_CRACKING
			cell["timer"] = crumble_delay
			_rng_cursor = (idx + 1) % total
			return


func _finish_by_timeout() -> void:
	phase = PHASE_FINISHED
	var alive := alive_player_ids()
	if alive.size() == 1:
		winner_id = alive[0]
	elif alive.size() > 1:
		alive.sort_custom(func(a: String, b: String) -> bool:
			var ba := int(players[a]["blocks_broken"])
			var bb := int(players[b]["blocks_broken"])
			if ba != bb:
				return ba > bb
			return a < b
		)
		winner_id = alive[0]
	else:
		winner_id = elimination_order.back() if not elimination_order.is_empty() else ""


func _check_victory() -> void:
	var alive := alive_player_ids()
	if alive.size() <= 1:
		phase = PHASE_FINISHED
		winner_id = alive[0] if alive.size() == 1 else ""


func _first_alive_player() -> String:
	var alive := alive_player_ids()
	return alive[0] if not alive.is_empty() else ""


func alive_player_ids() -> Array:
	var out: Array = []
	for pid in players.keys():
		if str(players[pid]["status"]) == STATUS_ALIVE:
			out.append(pid)
	out.sort()
	return out


func count_cells_by_state() -> Dictionary:
	var counts := {
		"intact": 0,
		"cracking": 0,
		"broken": 0,
	}
	for key in cells.keys():
		var st := int(cells[key]["state"])
		if st == CELL_INTACT:
			counts["intact"] += 1
		elif st == CELL_CRACKING:
			counts["cracking"] += 1
		else:
			counts["broken"] += 1
	return counts


func get_ui_snapshot() -> Dictionary:
	var cell_counts := count_cells_by_state()
	var time_left := maxf(0.0, round_duration - elapsed_time)
	return {
		"mode": "party_spleef",
		"title": "Ashfall Pit",
		"phase": phase,
		"round_index": round_index,
		"countdown_remaining": snappedf(countdown_remaining, 0.1),
		"elapsed_time": snappedf(elapsed_time, 0.1),
		"time_remaining": snappedf(time_left, 0.1),
		"sudden_decay_active": elapsed_time >= sudden_decay_at,
		"alive_count": alive_player_ids().size(),
		"total_players": players.size(),
		"winner_id": winner_id,
		"cells": cell_counts,
		"elimination_order": elimination_order.duplicate(),
		"input_hints": {
			"kbm": {
				"break_tile": "LMB",
				"jump": "Space",
				"drop_item": "G",
				"spectate_next": "Right Click / E",
				"rematch": "R",
			},
			"controller": {
				"break_tile": "RT",
				"jump": "A",
				"drop_item": "DPad Down",
				"spectate_next": "RB",
				"rematch": "Start",
			},
		},
	}


func to_dict() -> Dictionary:
	return {
		"phase": phase,
		"grid_width": grid_width,
		"grid_depth": grid_depth,
		"layer_count": layer_count,
		"crumble_delay": crumble_delay,
		"round_index": round_index,
		"countdown_remaining": countdown_remaining,
		"elapsed_time": elapsed_time,
		"winner_id": winner_id,
		"elimination_order": elimination_order.duplicate(),
		"auto_run_director": auto_run_director,
		"players": players.duplicate(true),
		"cells": cells.duplicate(true),
	}


func from_dict(data: Dictionary) -> void:
	if data.is_empty():
		return
	phase = str(data.get("phase", PHASE_LOBBY))
	grid_width = int(data.get("grid_width", 8))
	grid_depth = int(data.get("grid_depth", 8))
	layer_count = int(data.get("layer_count", 2))
	crumble_delay = float(data.get("crumble_delay", 0.65))
	round_index = int(data.get("round_index", 0))
	countdown_remaining = float(data.get("countdown_remaining", 0.0))
	elapsed_time = float(data.get("elapsed_time", 0.0))
	winner_id = str(data.get("winner_id", ""))
	auto_run_director = bool(data.get("auto_run_director", false))
	var eo: Variant = data.get("elimination_order", [])
	if typeof(eo) == TYPE_ARRAY:
		elimination_order = eo.duplicate()
	var pl: Variant = data.get("players", {})
	if typeof(pl) == TYPE_DICTIONARY:
		players = pl.duplicate(true)
	var cl: Variant = data.get("cells", {})
	if typeof(cl) == TYPE_DICTIONARY:
		cells = cl.duplicate(true)


static func selftest() -> Array:
	var failures: Array = []
	var game = load("res://scripts/party_spleef.gd").new(4, 4, 2)
	game.countdown_duration = 1.0
	game.crumble_delay = 0.5
	game.add_player("p1", "Warden")
	game.add_player("p2", "Ashblade")
	game.add_player("p3", "Hollow")

	if not game.start_round():
		failures.append("start_round failed with 3 players")
	game.tick(1.0)
	if game.phase != PHASE_ACTIVE:
		failures.append("phase did not transition to active after countdown")

	if not game.trigger_cell(0, 1, 1, "p1"):
		failures.append("trigger_cell failed on intact cell")
	game.tick(0.6)
	var counts = game.count_cells_by_state()
	if int(counts.get("broken", 0)) != 1:
		failures.append("cell did not break after crumble_delay")

	if not game.eliminate_player("p3"):
		failures.append("eliminate_player failed for p3")
	if str(game.players["p3"]["status"]) != STATUS_SPECTATOR:
		failures.append("eliminated player did not transition to spectator")
	var target = game.cycle_spectate_target("p3", 1)
	if target.is_empty():
		failures.append("spectator target cycling returned empty")

	game.eliminate_player("p2")
	if game.phase != PHASE_FINISHED or game.winner_id != "p1":
		failures.append("victory check failed when one player remained")

	var snap = game.get_ui_snapshot()
	if not snap.has("input_hints") or not snap["input_hints"].has("controller"):
		failures.append("ui snapshot missing controller input hints")

	var saved = game.to_dict()
	var restored = load("res://scripts/party_spleef.gd").new()
	restored.from_dict(saved)
	if restored.winner_id != "p1" or restored.phase != PHASE_FINISHED:
		failures.append("from_dict failed to restore finished state")

	game.rematch_reset()
	if game.phase != PHASE_LOBBY or not game.winner_id.is_empty():
		failures.append("rematch_reset did not clear match state")
	if int(game.count_cells_by_state().get("broken", 1)) != 0:
		failures.append("rematch_reset did not restore broken cells")
	if game.auto_run_director:
		failures.append("auto_run_director must default to false")

	return failures
