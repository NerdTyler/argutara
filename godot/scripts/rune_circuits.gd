# Argutara — Runewire Circuits (Round 7, Lane 5)
# Clean-room, MIT-licensed logic simulation for Runewire gates, Push-plates,
# Sigil emitters, and deterministic tick-queued propagation.
# Zero edits to main.gd. Zero copyrighted voxel-game terminology.
class_name RuneCircuits
extends RefCounted

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_DOMAIN := "argutara-rune-circuits"
const FED_TAG := "argutus-fed"
const MAX_APPLIED_IDS := 8192

const MIN_SIGNAL := 0
const MAX_SIGNAL := 15
const MIN_REPEATER_DELAY := 1
const MAX_REPEATER_DELAY := 4
const MAX_PUSH_BLOCKS := 12
const MAX_EVENTS_PER_TICK := 512
const MAX_OSCILLATIONS_PER_WINDOW := 8
const OSCILLATION_WINDOW_TICKS := 12
const OSCILLATION_COOLDOWN_TICKS := 6
const DEFAULT_CLOCK_PERIOD := 4

const DIRECTOR_DEFAULT_ENABLED := false

const NODE_TYPES := [
	"lever",
	"pressure_sigil",
	"runewire",
	"inverter",
	"repeater_delay",
	"and_gate",
	"or_gate",
	"xor_gate",
	"latch",
	"pulse_clock",
	"push_plate",
	"sticky_push_plate",
	"rune_lamp",
]

const IMMOVABLE_TAGS := [
	"bedrock",
	"ward_stone",
	"anchor_pillar",
	"obsidian_slab",
]

const EVENT_TYPES := [
	"node_place",
	"node_remove",
	"link_add",
	"link_remove",
	"node_toggle",
	"node_config",
	"external_signal",
	"tick_advance",
]

var instance_id: String = "argutara-local"
var node_id: String = "node-local"
var actor_npub: String = ""
var current_tick: int = 0
var event_seq: int = 0
var prev_event_id: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

# Key: node_id (String) -> Dictionary
var nodes: Dictionary = {}
# Key: src_id (String) -> Array[String] (sorted unique target IDs)
var links_out: Dictionary = {}
# Key: dst_id (String) -> Array[String] (sorted unique source IDs)
var links_in: Dictionary = {}
# Deterministic tick queue: Array of {tick, order, node_id, signal, source_id}
var tick_queue: Array = []
var _queue_order: int = 0
# Oscillation history: node_id -> Array[int] (tick numbers when output flipped)
var _flip_history: Dictionary = {}
# Cooldown expiry tick: node_id -> int
var _locked_until: Dictionary = {}

# Federation LWW / idempotency tracking
var applied_ids: Dictionary = {}
var _applied_order: Array = []
var entity_lww: Dictionary = {} # key -> {seq, ts, node_id, id}

# Lightweight world-block mirror for pure-math push-plate checks:
# Key: "x,y,z" -> {block_id: String, movable: bool, tag: String}
var world_blocks: Dictionary = {}


func _init(p_instance_id: String = "argutara-local", p_node_id: String = "node-local", p_actor_npub: String = "") -> void:
	instance_id = p_instance_id
	node_id = p_node_id
	actor_npub = p_actor_npub


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

static func pos_key(pos: Vector3i) -> String:
	return "%d,%d,%d" % [pos.x, pos.y, pos.z]


static func parse_pos_key(key: String) -> Vector3i:
	var parts: PackedStringArray = key.split(",")
	if parts.size() != 3:
		return Vector3i.ZERO
	return Vector3i(int(parts[0]), int(parts[1]), int(parts[2]))


static func is_valid_node_type(node_type: String) -> bool:
	return NODE_TYPES.has(node_type)


static func clamp_signal(value: int) -> int:
	return clampi(value, MIN_SIGNAL, MAX_SIGNAL)


static func clamp_delay(ticks: int) -> int:
	return clampi(ticks, MIN_REPEATER_DELAY, MAX_REPEATER_DELAY)


func _next_order() -> int:
	_queue_order += 1
	return _queue_order


func _compare_queue_items(a: Dictionary, b: Dictionary) -> bool:
	if int(a.get("tick", 0)) != int(b.get("tick", 0)):
		return int(a.get("tick", 0)) < int(b.get("tick", 0))
	if int(a.get("order", 0)) != int(b.get("order", 0)):
		return int(a.get("order", 0)) < int(b.get("order", 0))
	return String(a.get("node_id", "")) < String(b.get("node_id", ""))


func _sort_unique(arr: Array) -> Array:
	var seen: Dictionary = {}
	var out: Array = []
	for item in arr:
		var s: String = String(item)
		if not seen.has(s):
			seen[s] = true
			out.append(s)
	out.sort()
	return out


func _enqueue_eval(target_id: String, deliver_tick: int, source_id: String = "", injected_signal: int = -1) -> void:
	if not nodes.has(target_id):
		return
	var clamped_tick: int = maxi(current_tick, deliver_tick)
	if String(nodes[target_id].get("type", "")) == "repeater_delay" and source_id != "config":
		clamped_tick = maxi(clamped_tick, current_tick + clamp_delay(int(nodes[target_id].get("delay_ticks", MIN_REPEATER_DELAY))))
	tick_queue.append({
		"tick": clamped_tick,
		"order": _next_order(),
		"node_id": target_id,
		"source_id": source_id,
		"signal": injected_signal,
	})


# ---------------------------------------------------------------------------
# Circuit Graph Construction
# ---------------------------------------------------------------------------

func place_node(id: String, node_type: String, pos: Vector3i = Vector3i.ZERO, config: Dictionary = {}) -> Dictionary:
	if id.is_empty():
		return {"ok": false, "error": "empty_node_id"}
	if not is_valid_node_type(node_type):
		return {"ok": false, "error": "invalid_node_type", "node_type": node_type}

	var facing: Vector3i = config.get("facing", Vector3i(1, 0, 0))
	if facing == Vector3i.ZERO:
		facing = Vector3i(1, 0, 0)

	var delay_ticks: int = clamp_delay(int(config.get("delay_ticks", MIN_REPEATER_DELAY)))
	var clock_period: int = maxi(2, int(config.get("clock_period", DEFAULT_CLOCK_PERIOD)))
	var initial_on: bool = bool(config.get("active", false))

	var rec: Dictionary = {
		"id": id,
		"type": node_type,
		"pos": [pos.x, pos.y, pos.z],
		"facing": [facing.x, facing.y, facing.z],
		"signal": MAX_SIGNAL if (initial_on and (node_type == "lever" or node_type == "pressure_sigil")) else 0,
		"external_signal": 0,
		"active": initial_on,
		"latched": bool(config.get("latched", false)),
		"delay_ticks": delay_ticks,
		"clock_period": clock_period,
		"extended": false,
		"attached_block": String(config.get("attached_block", "")),
		"lit": false,
		"oscillation_guard": false,
		"label": String(config.get("label", _default_label(node_type))),
	}

	nodes[id] = rec
	if not links_out.has(id):
		links_out[id] = []
	if not links_in.has(id):
		links_in[id] = []

	if node_type == "pulse_clock":
		_enqueue_eval(id, current_tick + clock_period, "clock_init")
	else:
		_enqueue_eval(id, current_tick, "place")

	return {"ok": true, "node": rec.duplicate(true)}


static func _default_label(node_type: String) -> String:
	match node_type:
		"lever": return "Sigil Lever"
		"pressure_sigil": return "Pressure Sigil"
		"runewire": return "Runewire"
		"inverter": return "Sigil Inverter"
		"repeater_delay": return "Ember-Coil Repeater"
		"and_gate": return "Conjunction Gate"
		"or_gate": return "Disjunction Gate"
		"xor_gate": return "Opposition Gate"
		"latch": return "Runelatch"
		"pulse_clock": return "Cadence Coil"
		"push_plate": return "Push-Plate"
		"sticky_push_plate": return "Sticky Push-Plate"
		"rune_lamp": return "Rune-Lamp"
		_: return "Runewire Node"


func remove_node(id: String) -> Dictionary:
	if not nodes.has(id):
		return {"ok": false, "error": "node_not_found"}

	var outs: Array = links_out.get(id, []).duplicate()
	for dst in outs:
		unlink_nodes(id, String(dst))

	var ins: Array = links_in.get(id, []).duplicate()
	for src in ins:
		unlink_nodes(String(src), id)

	nodes.erase(id)
	links_out.erase(id)
	links_in.erase(id)
	_flip_history.erase(id)
	_locked_until.erase(id)
	return {"ok": true, "removed": id}


func link_nodes(src_id: String, dst_id: String) -> Dictionary:
	if not nodes.has(src_id) or not nodes.has(dst_id):
		return {"ok": false, "error": "endpoint_not_found"}
	if src_id == dst_id:
		return {"ok": false, "error": "self_link_disallowed"}

	var outs: Array = links_out.get(src_id, [])
	outs.append(dst_id)
	links_out[src_id] = _sort_unique(outs)

	var ins: Array = links_in.get(dst_id, [])
	ins.append(src_id)
	links_in[dst_id] = _sort_unique(ins)

	_enqueue_eval(dst_id, current_tick, src_id)
	return {"ok": true, "src": src_id, "dst": dst_id}


func unlink_nodes(src_id: String, dst_id: String) -> Dictionary:
	if links_out.has(src_id):
		var outs: Array = links_out[src_id]
		outs.erase(dst_id)
		links_out[src_id] = outs
	if links_in.has(dst_id):
		var ins: Array = links_in[dst_id]
		ins.erase(src_id)
		links_in[dst_id] = ins
	if nodes.has(dst_id):
		_enqueue_eval(dst_id, current_tick, src_id)
	return {"ok": true, "src": src_id, "dst": dst_id}


func set_repeater_delay(id: String, delay_ticks: int) -> Dictionary:
	if not nodes.has(id):
		return {"ok": false, "error": "node_not_found"}
	var node: Dictionary = nodes[id]
	if String(node.get("type", "")) != "repeater_delay":
		return {"ok": false, "error": "not_a_repeater"}
	node["delay_ticks"] = clamp_delay(delay_ticks)
	nodes[id] = node
	_enqueue_eval(id, current_tick, "config")
	return {"ok": true, "id": id, "delay_ticks": int(node["delay_ticks"])}


func toggle_lever(id: String) -> Dictionary:
	if not nodes.has(id):
		return {"ok": false, "error": "node_not_found"}
	var node: Dictionary = nodes[id]
	if String(node.get("type", "")) != "lever":
		return {"ok": false, "error": "not_a_lever"}
	var next_on: bool = not bool(node.get("active", false))
	node["active"] = next_on
	nodes[id] = node
	_enqueue_eval(id, current_tick, "toggle")
	return {"ok": true, "id": id, "active": next_on}


func trigger_pressure_sigil(id: String, pressed: bool) -> Dictionary:
	if not nodes.has(id):
		return {"ok": false, "error": "node_not_found"}
	var node: Dictionary = nodes[id]
	if String(node.get("type", "")) != "pressure_sigil":
		return {"ok": false, "error": "not_a_pressure_sigil"}
	node["active"] = pressed
	nodes[id] = node
	_enqueue_eval(id, current_tick, "pressure_sigil")
	return {"ok": true, "id": id, "active": pressed}


func apply_external_signal(id: String, strength: int, source_tag: String = "detector_rail") -> Dictionary:
	if not nodes.has(id):
		return {"ok": false, "error": "node_not_found"}
	var node: Dictionary = nodes[id]
	var sig: int = clamp_signal(strength)
	node["external_signal"] = sig
	nodes[id] = node
	_enqueue_eval(id, current_tick, source_tag, sig)
	return {"ok": true, "id": id, "external_signal": sig, "source": source_tag}


func get_node_signal(id: String) -> int:
	if not nodes.has(id):
		return 0
	return int(nodes[id].get("signal", 0))


# ---------------------------------------------------------------------------
# World Blocks & Push-Plate Mechanics (Max 12 Blocks)
# ---------------------------------------------------------------------------

func set_block(pos: Vector3i, block_id: String, movable: bool = true, tag: String = "") -> void:
	world_blocks[pos_key(pos)] = {
		"block_id": block_id,
		"movable": movable,
		"tag": tag,
	}


func get_block(pos: Vector3i) -> Dictionary:
	var key: String = pos_key(pos)
	if not world_blocks.has(key):
		return {}
	return world_blocks[key].duplicate(true)


func clear_block(pos: Vector3i) -> void:
	world_blocks.erase(pos_key(pos))


func check_push_limit(origin: Vector3i, direction: Vector3i, max_blocks: int = MAX_PUSH_BLOCKS) -> Dictionary:
	var limit: int = clampi(max_blocks, 1, MAX_PUSH_BLOCKS)
	var chain: Array = []
	var cursor: Vector3i = origin + direction

	while world_blocks.has(pos_key(cursor)):
		var b: Dictionary = world_blocks[pos_key(cursor)]
		var tag: String = String(b.get("tag", ""))
		if not bool(b.get("movable", true)) or IMMOVABLE_TAGS.has(tag):
			return {
				"ok": false,
				"reason": "immovable_block",
				"blocked_at": [cursor.x, cursor.y, cursor.z],
				"count": chain.size(),
			}
		chain.append(cursor)
		if chain.size() > limit:
			return {
				"ok": false,
				"reason": "push_limit_exceeded",
				"limit": limit,
				"count": chain.size(),
			}
		cursor += direction

	return {
		"ok": true,
		"count": chain.size(),
		"limit": limit,
		"positions": chain,
		"destination_air": [cursor.x, cursor.y, cursor.z],
	}


func actuate_push_plate(id: String, powered: bool) -> Dictionary:
	if not nodes.has(id):
		return {"ok": false, "error": "node_not_found"}
	var node: Dictionary = nodes[id]
	var ntype: String = String(node.get("type", ""))
	if ntype != "push_plate" and ntype != "sticky_push_plate":
		return {"ok": false, "error": "not_a_push_plate"}

	var was_extended: bool = bool(node.get("extended", false))
	var pos_arr: Array = node.get("pos", [0, 0, 0])
	var fac_arr: Array = node.get("facing", [1, 0, 0])
	var origin: Vector3i = Vector3i(int(pos_arr[0]), int(pos_arr[1]), int(pos_arr[2]))
	var direction: Vector3i = Vector3i(int(fac_arr[0]), int(fac_arr[1]), int(fac_arr[2]))

	if powered and not was_extended:
		var check: Dictionary = check_push_limit(origin, direction, MAX_PUSH_BLOCKS)
		if not bool(check.get("ok", false)):
			return {"ok": false, "action": "extend_blocked", "detail": check}
		var positions: Array = check.get("positions", [])
		for i in range(positions.size() - 1, -1, -1):
			var p: Vector3i = positions[i]
			var k_src: String = pos_key(p)
			var k_dst: String = pos_key(p + direction)
			world_blocks[k_dst] = world_blocks[k_src]
			world_blocks.erase(k_src)
		node["extended"] = true
		if ntype == "sticky_push_plate" and positions.size() > 0:
			var front_moved: Vector3i = origin + direction * 2
			node["attached_block"] = pos_key(front_moved)
		nodes[id] = node
		return {"ok": true, "action": "extended", "moved": positions.size()}

	if not powered and was_extended:
		var pulled: bool = false
		if ntype == "sticky_push_plate":
			var pull_src: Vector3i = origin + direction * 2
			var pull_dst: Vector3i = origin + direction
			var src_key: String = pos_key(pull_src)
			var dst_key: String = pos_key(pull_dst)
			if world_blocks.has(src_key) and not world_blocks.has(dst_key):
				var b: Dictionary = world_blocks[src_key]
				var tag: String = String(b.get("tag", ""))
				if bool(b.get("movable", true)) and not IMMOVABLE_TAGS.has(tag):
					world_blocks[dst_key] = b
					world_blocks.erase(src_key)
					pulled = true
		node["extended"] = false
		node["attached_block"] = ""
		nodes[id] = node
		return {"ok": true, "action": "retracted", "pulled": pulled}

	return {"ok": true, "action": "unchanged", "extended": was_extended}


# ---------------------------------------------------------------------------
# Deterministic Tick-Queued Evaluation & Oscillation Guard
# ---------------------------------------------------------------------------

func _gather_inputs(id: String) -> Array:
	var result: Array = []
	var ins: Array = links_in.get(id, [])
	for src in ins:
		var src_id: String = String(src)
		if nodes.has(src_id):
			result.append(int(nodes[src_id].get("signal", 0)))
	return result


func _compute_node_output(node: Dictionary, inputs: Array, tick: int) -> int:
	var ntype: String = String(node.get("type", ""))
	var ext_sig: int = int(node.get("external_signal", 0))

	match ntype:
		"lever", "pressure_sigil":
			return MAX_SIGNAL if bool(node.get("active", false)) else ext_sig

		"runewire":
			var best: int = ext_sig
			for v in inputs:
				var attenuated: int = int(v) - 1
				if attenuated > best:
					best = attenuated
			return clamp_signal(best)

		"inverter":
			var any_on: bool = ext_sig > 0
			for v in inputs:
				if int(v) > 0:
					any_on = true
					break
			return 0 if any_on else MAX_SIGNAL

		"repeater_delay":
			var any_on: bool = ext_sig > 0
			for v in inputs:
				if int(v) > 0:
					any_on = true
					break
			return MAX_SIGNAL if any_on else 0

		"and_gate":
			if inputs.is_empty():
				return MAX_SIGNAL if ext_sig > 0 else 0
			var all_on: bool = true
			for v in inputs:
				if int(v) <= 0:
					all_on = false
					break
			return MAX_SIGNAL if all_on else 0

		"or_gate":
			var any_on: bool = ext_sig > 0
			for v in inputs:
				if int(v) > 0:
					any_on = true
					break
			return MAX_SIGNAL if any_on else 0

		"xor_gate":
			var on_count: int = 1 if ext_sig > 0 else 0
			for v in inputs:
				if int(v) > 0:
					on_count += 1
			return MAX_SIGNAL if (on_count % 2 == 1) else 0

		"latch":
			# Dual-input runelatch: first input sets, second resets (or external_signal > 0 sets).
			var latched: bool = bool(node.get("latched", false))
			var set_on: bool = ext_sig > 0
			var rst_on: bool = false
			if inputs.size() >= 1 and int(inputs[0]) > 0:
				set_on = true
			if inputs.size() >= 2 and int(inputs[1]) > 0:
				rst_on = true
			if set_on and not rst_on:
				latched = true
			elif rst_on and not set_on:
				latched = false
			node["latched"] = latched
			return MAX_SIGNAL if latched else 0

		"pulse_clock":
			var period: int = maxi(2, int(node.get("clock_period", DEFAULT_CLOCK_PERIOD)))
			var half: int = maxi(1, int(period / 2))
			return MAX_SIGNAL if ((tick % period) < half) else 0

		"push_plate", "sticky_push_plate", "rune_lamp":
			var best: int = ext_sig
			for v in inputs:
				if int(v) > best:
					best = int(v)
			return clamp_signal(best)

	return 0


func _record_flip_and_check_guard(id: String, tick: int) -> bool:
	var hist: Array = _flip_history.get(id, [])
	var pruned: Array = []
	for t in hist:
		if tick - int(t) <= OSCILLATION_WINDOW_TICKS:
			pruned.append(int(t))
	pruned.append(tick)
	_flip_history[id] = pruned
	if pruned.size() >= MAX_OSCILLATIONS_PER_WINDOW:
		_locked_until[id] = tick + OSCILLATION_COOLDOWN_TICKS
		if nodes.has(id):
			nodes[id]["oscillation_guard"] = true
		return true
	return false


func step_tick(ticks: int = 1) -> Dictionary:
	var steps: int = maxi(1, ticks)
	var processed_total: int = 0
	var flips_total: int = 0
	var guards_triggered: Array = []
	var push_actions: Array = []

	for _s in range(steps):
		current_tick += 1

		# Schedule active cadence coils deterministically.
		for nid in nodes.keys():
			var n: Dictionary = nodes[nid]
			if String(n.get("type", "")) == "pulse_clock":
				var period: int = maxi(2, int(n.get("clock_period", DEFAULT_CLOCK_PERIOD)))
				var half: int = maxi(1, int(period / 2))
				var phase: int = current_tick % period
				if phase == 0 or phase == half:
					_enqueue_eval(String(nid), current_tick, "clock_edge")

		var budget: int = MAX_EVENTS_PER_TICK
		while budget > 0 and not tick_queue.is_empty():
			tick_queue.sort_custom(Callable(self, "_compare_queue_items"))
			var item: Dictionary = tick_queue[0]
			if int(item.get("tick", 0)) > current_tick:
				break
			tick_queue.pop_front()
			budget -= 1
			processed_total += 1

			var target_id: String = String(item.get("node_id", ""))
			if not nodes.has(target_id):
				continue

			# Check oscillation cooldown guard.
			if _locked_until.has(target_id):
				if current_tick < int(_locked_until[target_id]):
					continue
				_locked_until.erase(target_id)
				nodes[target_id]["oscillation_guard"] = false

			var node: Dictionary = nodes[target_id]
			var ntype: String = String(node.get("type", ""))
			var old_sig: int = int(node.get("signal", 0))
			var inputs: Array = _gather_inputs(target_id)
			var new_sig: int = _compute_node_output(node, inputs, current_tick)

			if new_sig != old_sig:
				node["signal"] = new_sig
				if ntype == "rune_lamp":
					node["lit"] = new_sig > 0
				nodes[target_id] = node
				flips_total += 1

				if ntype == "push_plate" or ntype == "sticky_push_plate":
					var p_res: Dictionary = actuate_push_plate(target_id, new_sig > 0)
					p_res["node_id"] = target_id
					push_actions.append(p_res)

				var tripped: bool = _record_flip_and_check_guard(target_id, current_tick)
				if tripped:
					guards_triggered.append(target_id)
					continue

				var outs: Array = links_out.get(target_id, [])
				for dst in outs:
					var dst_id: String = String(dst)
					if not nodes.has(dst_id):
						continue
					var dst_node: Dictionary = nodes[dst_id]
					_enqueue_eval(dst_id, current_tick, target_id)
			else:
				nodes[target_id] = node

	return {
		"ok": true,
		"tick": current_tick,
		"processed": processed_total,
		"flips": flips_total,
		"guards_triggered": guards_triggered,
		"push_actions": push_actions,
		"queue_remaining": tick_queue.size(),
	}


func flush_queue(max_ticks: int = 16) -> Dictionary:
	var limit: int = maxi(1, max_ticks)
	var total_processed: int = 0
	var total_flips: int = 0
	var last_res: Dictionary = {}
	for _i in range(limit):
		if tick_queue.is_empty():
			break
		last_res = step_tick(1)
		total_processed += int(last_res.get("processed", 0))
		total_flips += int(last_res.get("flips", 0))
	return {
		"ok": true,
		"tick": current_tick,
		"processed": total_processed,
		"flips": total_flips,
		"queue_remaining": tick_queue.size(),
	}


# ---------------------------------------------------------------------------
# Serialization (to_dict / from_dict)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"instance_id": instance_id,
		"node_id": node_id,
		"actor_npub": actor_npub,
		"current_tick": current_tick,
		"event_seq": event_seq,
		"prev_event_id": prev_event_id,
		"director_enabled": director_enabled,
		"nodes": nodes.duplicate(true),
		"links_out": links_out.duplicate(true),
		"links_in": links_in.duplicate(true),
		"tick_queue": tick_queue.duplicate(true),
		"world_blocks": world_blocks.duplicate(true),
		"entity_lww": entity_lww.duplicate(true),
		"applied_ids_count": applied_ids.size(),
	}


func from_dict(data: Dictionary) -> Dictionary:
	if data.is_empty():
		return {"ok": false, "error": "empty_payload"}
	instance_id = String(data.get("instance_id", instance_id))
	node_id = String(data.get("node_id", node_id))
	actor_npub = String(data.get("actor_npub", actor_npub))
	current_tick = int(data.get("current_tick", 0))
	event_seq = int(data.get("event_seq", 0))
	prev_event_id = String(data.get("prev_event_id", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	nodes = Dictionary(data.get("nodes", {})).duplicate(true)
	links_out = Dictionary(data.get("links_out", {})).duplicate(true)
	links_in = Dictionary(data.get("links_in", {})).duplicate(true)
	tick_queue = Array(data.get("tick_queue", [])).duplicate(true)
	world_blocks = Dictionary(data.get("world_blocks", {})).duplicate(true)
	entity_lww = Dictionary(data.get("entity_lww", {})).duplicate(true)
	return {"ok": true, "nodes": nodes.size(), "tick": current_tick}


# ---------------------------------------------------------------------------
# Federation Sync Envelope (kind: 30078, LWW seq > ts > node_id > id)
# ---------------------------------------------------------------------------

static func compare_lww(a: Dictionary, b: Dictionary) -> int:
	# Returns 1 if a wins over b, -1 if b wins, 0 if identical.
	var seq_a: int = int(a.get("seq", 0))
	var seq_b: int = int(b.get("seq", 0))
	if seq_a != seq_b:
		return 1 if seq_a > seq_b else -1

	var ts_a: int = int(a.get("ts", 0))
	var ts_b: int = int(b.get("ts", 0))
	if ts_a != ts_b:
		return 1 if ts_a > ts_b else -1

	var node_a: String = String(a.get("node_id", ""))
	var node_b: String = String(b.get("node_id", ""))
	if node_a != node_b:
		return 1 if node_a > node_b else -1

	var id_a: String = String(a.get("id", ""))
	var id_b: String = String(b.get("id", ""))
	if id_a != id_b:
		return 1 if id_a > id_b else -1
	return 0


func _track_applied_id(eid: String) -> void:
	if eid.is_empty() or applied_ids.has(eid):
		return
	applied_ids[eid] = true
	_applied_order.append(eid)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = String(_applied_order.pop_front())
		applied_ids.erase(oldest)


func _get_tag_value(tags: Array, key: String) -> String:
	for t in tags:
		if t is Array and t.size() >= 2 and String(t[0]) == key:
			return String(t[1])
	return ""


func export_circuit_event(event_type: String, data: Dictionary, ts_override: int = -1, idempotency_key: String = "") -> Dictionary:
	if not EVENT_TYPES.has(event_type):
		return {"ok": false, "error": "invalid_event_type"}
	event_seq += 1
	var ts: int = ts_override if ts_override >= 0 else int(Time.get_unix_time_from_system())
	var idem: String = idempotency_key if not idempotency_key.is_empty() else ("%s:%s:%d" % [instance_id, node_id, event_seq])
	var eid: String = "%s-%s-%d-%d" % [FED_DOMAIN, node_id, event_seq, ts]

	var content_obj: Dictionary = {
		"seq": event_seq,
		"instance": instance_id,
		"ts": ts,
		"type": event_type,
		"prev": prev_event_id,
		"data": data.duplicate(true),
	}

	var evt: Dictionary = {
		"id": eid,
		"kind": FED_KIND,
		"created_at": ts,
		"tags": [
			["d", FED_DOMAIN],
			["t", FED_TAG],
			["node", node_id],
			["idempotency-key", idem],
			["actor-npub", actor_npub],
		],
		"content": JSON.stringify(content_obj),
	}
	prev_event_id = eid
	return evt


func import_circuit_event(evt: Dictionary) -> Dictionary:
	if int(evt.get("kind", -1)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags: Array = evt.get("tags", [])
	if _get_tag_value(tags, "d") != FED_DOMAIN:
		return {"ok": false, "error": "invalid_domain"}
	if _get_tag_value(tags, "t") != FED_TAG:
		return {"ok": false, "error": "invalid_fed_tag"}

	var src_node: String = _get_tag_value(tags, "node")
	var idem: String = _get_tag_value(tags, "idempotency-key")
	var eid: String = String(evt.get("id", idem))
	if eid.is_empty():
		return {"ok": false, "error": "missing_event_id"}
	if applied_ids.has(eid) or (not idem.is_empty() and applied_ids.has("idem:" + idem)):
		return {"ok": true, "deduped": true, "id": eid}

	var raw_content = evt.get("content", "")
	var payload: Dictionary = {}
	if raw_content is Dictionary:
		payload = raw_content
	elif raw_content is String:
		var parsed = JSON.parse_string(raw_content)
		if parsed is Dictionary:
			payload = parsed
	if payload.is_empty():
		return {"ok": false, "error": "invalid_content"}

	var event_type: String = String(payload.get("type", ""))
	if not EVENT_TYPES.has(event_type):
		return {"ok": false, "error": "invalid_event_type"}
	var data: Dictionary = Dictionary(payload.get("data", {}))
	var candidate_lww: Dictionary = {
		"seq": int(payload.get("seq", 0)),
		"ts": int(payload.get("ts", evt.get("created_at", 0))),
		"node_id": src_node,
		"id": eid,
	}

	var entity_key: String = String(data.get("id", data.get("src", "global") + ":" + data.get("dst", "")))
	if entity_lww.has(entity_key):
		var cur_lww: Dictionary = entity_lww[entity_key]
		if compare_lww(candidate_lww, cur_lww) <= 0:
			_track_applied_id(eid)
			if not idem.is_empty():
				_track_applied_id("idem:" + idem)
			return {"ok": true, "stale": true, "id": eid}

	var res: Dictionary = {"ok": true}
	match event_type:
		"node_place":
			var p: Array = data.get("pos", [0, 0, 0])
			res = place_node(String(data.get("id", "")), String(data.get("type", "")), Vector3i(int(p[0]), int(p[1]), int(p[2])), Dictionary(data.get("config", {})))
		"node_remove":
			res = remove_node(String(data.get("id", "")))
		"link_add":
			res = link_nodes(String(data.get("src", "")), String(data.get("dst", "")))
		"link_remove":
			res = unlink_nodes(String(data.get("src", "")), String(data.get("dst", "")))
		"node_toggle":
			res = toggle_lever(String(data.get("id", "")))
		"node_config":
			res = set_repeater_delay(String(data.get("id", "")), int(data.get("delay_ticks", MIN_REPEATER_DELAY)))
		"external_signal":
			res = apply_external_signal(String(data.get("id", "")), int(data.get("strength", 0)), String(data.get("source", "detector_rail")))
		"tick_advance":
			res = step_tick(int(data.get("ticks", 1)))

	if bool(res.get("ok", false)):
		entity_lww[entity_key] = candidate_lww
		_track_applied_id(eid)
		if not idem.is_empty():
			_track_applied_id("idem:" + idem)
		if int(payload.get("seq", 0)) > event_seq:
			event_seq = int(payload.get("seq", 0))
		prev_event_id = eid

	return res


# ---------------------------------------------------------------------------
# Headless Selftest (Godot 4.8 class_name-safe: load() + untyped vars)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var results: Array = []
	var _script = load("res://scripts/rune_circuits.gd")
	var sim = _script.new("test-inst", "test-node-a", "npub1test")

	# 1. Logic chain: lever -> runewire -> repeater(delay 2) -> rune_lamp
	sim.place_node("lev1", "lever", Vector3i(0, 0, 0))
	sim.place_node("wire1", "runewire", Vector3i(1, 0, 0))
	sim.place_node("rep1", "repeater_delay", Vector3i(2, 0, 0), {"delay_ticks": 2})
	sim.place_node("lamp1", "rune_lamp", Vector3i(3, 0, 0))
	sim.link_nodes("lev1", "wire1")
	sim.link_nodes("wire1", "rep1")
	sim.link_nodes("rep1", "lamp1")
	sim.toggle_lever("lev1")
	sim.step_tick(1)
	var wire_sig: int = sim.get_node_signal("wire1")
	var lamp_before: int = sim.get_node_signal("lamp1")
	sim.step_tick(3)
	var lamp_after: int = sim.get_node_signal("lamp1")
	results.append({
		"name": "lever_wire_repeater_lamp",
		"ok": (wire_sig == 14 and lamp_before == 0 and lamp_after == 15),
	})

	# 2. Gate checks: AND, OR, XOR, Inverter
	var gsim = _script.new("test-gates", "node-g")
	gsim.place_node("a", "lever")
	gsim.place_node("b", "lever")
	gsim.place_node("inv", "inverter")
	gsim.place_node("andg", "and_gate")
	gsim.place_node("org", "or_gate")
	gsim.place_node("xorg", "xor_gate")
	gsim.link_nodes("a", "inv")
	gsim.link_nodes("a", "andg")
	gsim.link_nodes("b", "andg")
	gsim.link_nodes("a", "org")
	gsim.link_nodes("b", "org")
	gsim.link_nodes("a", "xorg")
	gsim.link_nodes("b", "xorg")
	gsim.toggle_lever("a")
	gsim.flush_queue(6)
	var gates_one_on: bool = (
		gsim.get_node_signal("inv") == 0 and
		gsim.get_node_signal("andg") == 0 and
		gsim.get_node_signal("org") == 15 and
		gsim.get_node_signal("xorg") == 15
	)
	gsim.toggle_lever("b")
	gsim.flush_queue(6)
	var gates_both_on: bool = (
		gsim.get_node_signal("andg") == 15 and
		gsim.get_node_signal("xorg") == 0
	)
	results.append({"name": "logic_gates_truth_table", "ok": gates_one_on and gates_both_on})

	# 3. Push-plate 12-block limit check
	var psim = _script.new("test-push", "node-p")
	psim.place_node("pp1", "push_plate", Vector3i(0, 0, 0), {"facing": Vector3i(1, 0, 0)})
	for i in range(1, 14):
		psim.set_block(Vector3i(i, 0, 0), "stone_brick", true)
	var blocked: Dictionary = psim.actuate_push_plate("pp1", true)
	psim.clear_block(Vector3i(13, 0, 0))
	var pushed: Dictionary = psim.actuate_push_plate("pp1", true)
	results.append({
		"name": "push_plate_limit_12",
		"ok": (not bool(blocked.get("ok", true)) and bool(pushed.get("ok", false)) and int(pushed.get("moved", 0)) == 12),
	})

	# 4. Federation event round-trip & dedupe
	var evt: Dictionary = sim.export_circuit_event("node_place", {"id": "sigil_x", "type": "pressure_sigil", "pos": [5, 0, 5]}, 1700000001)
	var peer = _script.new("test-inst", "test-node-b", "npub1peer")
	var imp1: Dictionary = peer.import_circuit_event(evt)
	var imp2: Dictionary = peer.import_circuit_event(evt)
	results.append({
		"name": "federation_export_import_dedupe",
		"ok": (int(evt.get("kind", 0)) == 30078 and bool(imp1.get("ok", false)) and bool(imp2.get("deduped", false))),
	})

	# 5. Serialization round-trip
	var snap: Dictionary = sim.to_dict()
	var restored = _script.new()
	var r_ok: Dictionary = restored.from_dict(snap)
	results.append({
		"name": "serialization_roundtrip",
		"ok": (bool(r_ok.get("ok", false)) and restored.get_node_signal("lamp1") == 15),
	})

	var failures: Array = []
	for r in results:
		if r is Dictionary and not bool(r.get("pass", r.get("ok", false))):
			failures.append("rune_circuits: " + str(r.get("name", "?")))
		elif r is String:
			failures.append(r)
	return failures
