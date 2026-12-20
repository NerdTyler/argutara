class_name WorldeditTools
extends RefCounted
## Pure-data world-editing toolkit for Argutara (Round 7, Lane 7).
##
## Provides bounded cuboid selections, radius-capped sculpting brushes,
## sparse block-diff operations (fill, replace, hollow, copy, paste),
## a bounded undo/redo stack storing inverse sparse diffs, a claim-protection
## authorization hook, and Federation sync-serializable events (kind 30078).
##
## Zero direct world mutation: callers supply read-only lookup callables or
## sparse snapshot Dictionaries and apply the returned diff Dictionaries
## inside their own authoritative chunk pipeline.

const DOMAIN := "argutara-worldedit-tools"
const FED_TAG := "argutus-fed"
const FED_KIND := 30078
const SCHEMA_VERSION := 1

const MAX_SELECTION_VOLUME := 65536
const MAX_SELECTION_AXIS_SPAN := 256
const MAX_BRUSH_RADIUS := 16
const MAX_UNDO_DEPTH := 64
const MAX_CLIPBOARD_BLOCKS := 65536
const MAX_APPLIED_IDS := 8192

const AIR_BLOCK := "air"
const VALID_BRUSHES := ["sphere", "cylinder", "cube", "smooth_mask", "scatter"]

var node_id: String = "local-node"
var instance_id: String = "inst-default"
var actor_npub: String = ""
var director_enabled: bool = false

var has_pos1: bool = false
var has_pos2: bool = false
var pos1: Vector3i = Vector3i.ZERO
var pos2: Vector3i = Vector3i.ZERO

var _seq: int = 0
var _last_event_id: String = ""
var _undo_stack: Array = []
var _redo_stack: Array = []
var _clipboard: Dictionary = {}
var _clipboard_origin: Vector3i = Vector3i.ZERO
var _clipboard_size: Vector3i = Vector3i.ZERO

var _claim_authorizer: Callable = Callable()
var _allowed_claims: Array = []
var _enforce_claims: bool = false

var _applied_ids: Dictionary = {}
var _applied_order: Array = []
var _last_lww_by_key: Dictionary = {}


func _init(p_node_id: String = "local-node", p_instance_id: String = "inst-default", p_actor_npub: String = "") -> void:
	node_id = p_node_id if not p_node_id.is_empty() else "local-node"
	instance_id = p_instance_id if not p_instance_id.is_empty() else "inst-default"
	actor_npub = p_actor_npub
	director_enabled = false


# ---------------------------------------------------------------------------
# Coordinate & Key Helpers
# ---------------------------------------------------------------------------

static func pos_key(p: Vector3i) -> String:
	return "%d,%d,%d" % [p.x, p.y, p.z]


static func parse_pos_key(key: String) -> Vector3i:
	var parts = key.split(",")
	if parts.size() != 3:
		return Vector3i.ZERO
	return Vector3i(int(parts[0]), int(parts[1]), int(parts[2]))


static func _vec_to_dict(v: Vector3i) -> Dictionary:
	return {"x": v.x, "y": v.y, "z": v.z}


static func _dict_to_vec(d: Dictionary) -> Vector3i:
	return Vector3i(int(d.get("x", 0)), int(d.get("y", 0)), int(d.get("z", 0)))


static func _bounds_from_pair(a: Vector3i, b: Vector3i) -> Dictionary:
	var mn = Vector3i(mini(a.x, b.x), mini(a.y, b.y), mini(a.z, b.z))
	var mx = Vector3i(maxi(a.x, b.x), maxi(a.y, b.y), maxi(a.z, b.z))
	return {"min": mn, "max": mx}


static func _deterministic_hash(x: int, y: int, z: int, seed_val: int) -> int:
	var h: int = (x * 73856093) ^ (y * 19349663) ^ (z * 83492791) ^ (seed_val * 2654435761)
	h = h & 0x7FFFFFFF
	h = ((h >> 16) ^ h) * 0x45d9f3b
	h = h & 0x7FFFFFFF
	h = ((h >> 16) ^ h)
	return h & 0x7FFFFFFF


func _next_seq(ts: int) -> int:
	_seq += 1
	return _seq


func _make_event_id(ts: int, seq_val: int, ev_type: String) -> String:
	var raw = "%s:%s:%s:%d:%d:%s" % [DOMAIN, node_id, instance_id, seq_val, ts, ev_type]
	return raw.sha256_text().substr(0, 24)


func _make_idempotency_key(ev_type: String, seq_val: int, ts: int) -> String:
	var raw = "%s|%s|%d|%d|%s" % [node_id, ev_type, seq_val, ts, actor_npub]
	return raw.sha256_text().substr(0, 32)


# ---------------------------------------------------------------------------
# Claim-Protection Authorization Hook
# ---------------------------------------------------------------------------

func set_claim_authorizer(callback: Callable, enforce: bool = true) -> void:
	_claim_authorizer = callback
	_enforce_claims = enforce


func clear_claim_authorizer() -> void:
	_claim_authorizer = Callable()
	_enforce_claims = false


func set_allowed_claims(claims: Array, enforce: bool = true) -> void:
	_allowed_claims = []
	for c in claims:
		if c is Dictionary and c.has("min") and c.has("max"):
			var mn = _dict_to_vec(c["min"]) if c["min"] is Dictionary else Vector3i(c["min"])
			var mx = _dict_to_vec(c["max"]) if c["max"] is Dictionary else Vector3i(c["max"])
			_allowed_claims.append({"min": mn, "max": mx, "claim_id": str(c.get("claim_id", ""))})
	_enforce_claims = enforce


func is_position_authorized(p: Vector3i) -> bool:
	if not _enforce_claims:
		return true
	if _claim_authorizer.is_valid():
		return bool(_claim_authorizer.call(p, actor_npub))
	for claim in _allowed_claims:
		var mn: Vector3i = claim["min"]
		var mx: Vector3i = claim["max"]
		if p.x >= mn.x and p.x <= mx.x and p.y >= mn.y and p.y <= mx.y and p.z >= mn.z and p.z <= mx.z:
			return true
	return false


func is_region_authorized(mn: Vector3i, mx: Vector3i) -> bool:
	if not _enforce_claims:
		return true
	# Fast corner check plus claim coverage when no external callback is wired
	if not _claim_authorizer.is_valid():
		for claim in _allowed_claims:
			var cmn: Vector3i = claim["min"]
			var cmx: Vector3i = claim["max"]
			if mn.x >= cmn.x and mx.x <= cmx.x and mn.y >= cmn.y and mx.y <= cmx.y and mn.z >= cmn.z and mx.z <= cmx.z:
				return true
		return false
	for x in range(mn.x, mx.x + 1):
		for y in range(mn.y, mx.y + 1):
			for z in range(mn.z, mx.z + 1):
				if not is_position_authorized(Vector3i(x, y, z)):
					return false
	return true


# ---------------------------------------------------------------------------
# Cuboid Selection Model
# ---------------------------------------------------------------------------

func set_pos1(p: Vector3i) -> Dictionary:
	pos1 = p
	has_pos1 = true
	return {"ok": true, "pos1": _vec_to_dict(pos1), "volume": volume()}


func set_pos2(p: Vector3i) -> Dictionary:
	pos2 = p
	has_pos2 = true
	return {"ok": true, "pos2": _vec_to_dict(pos2), "volume": volume()}


func clear_selection() -> void:
	has_pos1 = false
	has_pos2 = false
	pos1 = Vector3i.ZERO
	pos2 = Vector3i.ZERO


func has_selection() -> bool:
	return has_pos1 and has_pos2


func selection_bounds() -> Dictionary:
	if not has_selection():
		return {"ok": false, "error": "incomplete_selection"}
	var b = _bounds_from_pair(pos1, pos2)
	b["ok"] = true
	return b


func selection_size() -> Vector3i:
	if not has_selection():
		return Vector3i.ZERO
	var b = _bounds_from_pair(pos1, pos2)
	var mn: Vector3i = b["min"]
	var mx: Vector3i = b["max"]
	return Vector3i(mx.x - mn.x + 1, mx.y - mn.y + 1, mx.z - mn.z + 1)


func volume() -> int:
	if not has_selection():
		return 0
	var sz = selection_size()
	return sz.x * sz.y * sz.z


func _validate_selection_cap() -> Dictionary:
	if not has_selection():
		return {"ok": false, "error": "incomplete_selection"}
	var sz = selection_size()
	if sz.x > MAX_SELECTION_AXIS_SPAN or sz.y > MAX_SELECTION_AXIS_SPAN or sz.z > MAX_SELECTION_AXIS_SPAN:
		return {"ok": false, "error": "axis_span_exceeded", "max_span": MAX_SELECTION_AXIS_SPAN}
	var vol = sz.x * sz.y * sz.z
	if vol > MAX_SELECTION_VOLUME:
		return {"ok": false, "error": "volume_cap_exceeded", "volume": vol, "max_volume": MAX_SELECTION_VOLUME}
	return {"ok": true, "volume": vol}


func expand(dir: Vector3i, amount: int) -> Dictionary:
	if not has_selection():
		return {"ok": false, "error": "incomplete_selection"}
	if amount < 0:
		return {"ok": false, "error": "negative_amount"}
	var b = _bounds_from_pair(pos1, pos2)
	var mn: Vector3i = b["min"]
	var mx: Vector3i = b["max"]
	if dir.x > 0:
		mx.x += amount
	elif dir.x < 0:
		mn.x -= amount
	if dir.y > 0:
		mx.y += amount
	elif dir.y < 0:
		mn.y -= amount
	if dir.z > 0:
		mx.z += amount
	elif dir.z < 0:
		mn.z -= amount
	var sz = Vector3i(mx.x - mn.x + 1, mx.y - mn.y + 1, mx.z - mn.z + 1)
	if sz.x > MAX_SELECTION_AXIS_SPAN or sz.y > MAX_SELECTION_AXIS_SPAN or sz.z > MAX_SELECTION_AXIS_SPAN:
		return {"ok": false, "error": "axis_span_exceeded", "max_span": MAX_SELECTION_AXIS_SPAN}
	if sz.x * sz.y * sz.z > MAX_SELECTION_VOLUME:
		return {"ok": false, "error": "volume_cap_exceeded", "max_volume": MAX_SELECTION_VOLUME}
	pos1 = mn
	pos2 = mx
	return {"ok": true, "min": _vec_to_dict(mn), "max": _vec_to_dict(mx), "volume": sz.x * sz.y * sz.z}


func contract(dir: Vector3i, amount: int) -> Dictionary:
	if not has_selection():
		return {"ok": false, "error": "incomplete_selection"}
	if amount < 0:
		return {"ok": false, "error": "negative_amount"}
	var b = _bounds_from_pair(pos1, pos2)
	var mn: Vector3i = b["min"]
	var mx: Vector3i = b["max"]
	if dir.x > 0:
		mn.x = mini(mn.x + amount, mx.x)
	elif dir.x < 0:
		mx.x = maxi(mx.x - amount, mn.x)
	if dir.y > 0:
		mn.y = mini(mn.y + amount, mx.y)
	elif dir.y < 0:
		mx.y = maxi(mx.y - amount, mn.y)
	if dir.z > 0:
		mn.z = mini(mn.z + amount, mx.z)
	elif dir.z < 0:
		mx.z = maxi(mx.z - amount, mn.z)
	pos1 = mn
	pos2 = mx
	return {"ok": true, "min": _vec_to_dict(mn), "max": _vec_to_dict(mx), "volume": volume()}


# ---------------------------------------------------------------------------
# Block Lookup Adapter (Pure Read-Only)
# ---------------------------------------------------------------------------

static func _read_block(world_state: Dictionary, p: Vector3i) -> String:
	var k = pos_key(p)
	if world_state.has(k):
		return str(world_state[k])
	return AIR_BLOCK


static func _record_diff(diffs: Dictionary, p: Vector3i, before_block: String, after_block: String) -> void:
	if before_block == after_block:
		return
	var k = pos_key(p)
	diffs[k] = {"before": before_block, "after": after_block}


static func invert_diff(diffs: Dictionary) -> Dictionary:
	var inv: Dictionary = {}
	for k in diffs.keys():
		var entry: Dictionary = diffs[k]
		inv[k] = {
			"before": str(entry.get("after", AIR_BLOCK)),
			"after": str(entry.get("before", AIR_BLOCK)),
		}
	return inv


static func apply_diff_to_snapshot(world_state: Dictionary, diffs: Dictionary) -> Dictionary:
	var out = world_state.duplicate(true)
	for k in diffs.keys():
		var after_block = str(diffs[k].get("after", AIR_BLOCK))
		if after_block == AIR_BLOCK:
			out.erase(k)
		else:
			out[k] = after_block
	return out


# ---------------------------------------------------------------------------
# Bounded Undo / Redo Stack
# ---------------------------------------------------------------------------

func _push_undo(op_name: String, diffs: Dictionary, ts: int = 0) -> void:
	if diffs.is_empty():
		return
	var entry = {
		"op": op_name,
		"ts": ts,
		"count": diffs.size(),
		"forward": diffs.duplicate(true),
		"inverse": invert_diff(diffs),
	}
	_undo_stack.append(entry)
	while _undo_stack.size() > MAX_UNDO_DEPTH:
		_undo_stack.pop_front()
	_redo_stack.clear()


func undo_depth() -> int:
	return _undo_stack.size()


func redo_depth() -> int:
	return _redo_stack.size()


func undo() -> Dictionary:
	if _undo_stack.is_empty():
		return {"ok": false, "error": "undo_empty"}
	var entry: Dictionary = _undo_stack.pop_back()
	_redo_stack.append(entry)
	while _redo_stack.size() > MAX_UNDO_DEPTH:
		_redo_stack.pop_front()
	var inv: Dictionary = entry["inverse"]
	return {
		"ok": true,
		"op": str(entry["op"]),
		"count": inv.size(),
		"diff": inv.duplicate(true),
	}


func redo() -> Dictionary:
	if _redo_stack.is_empty():
		return {"ok": false, "error": "redo_empty"}
	var entry: Dictionary = _redo_stack.pop_back()
	_undo_stack.append(entry)
	while _undo_stack.size() > MAX_UNDO_DEPTH:
		_undo_stack.pop_front()
	var fwd: Dictionary = entry["forward"]
	return {
		"ok": true,
		"op": str(entry["op"]),
		"count": fwd.size(),
		"diff": fwd.duplicate(true),
	}


# ---------------------------------------------------------------------------
# Pure Sparse-Diff Cuboid Operations
# ---------------------------------------------------------------------------

func fill(world_state: Dictionary, block_id: String, ts: int = 0) -> Dictionary:
	var chk = _validate_selection_cap()
	if not chk["ok"]:
		return chk
	var b = _bounds_from_pair(pos1, pos2)
	var mn: Vector3i = b["min"]
	var mx: Vector3i = b["max"]
	var diffs: Dictionary = {}
	var rejected = 0
	for x in range(mn.x, mx.x + 1):
		for y in range(mn.y, mx.y + 1):
			for z in range(mn.z, mx.z + 1):
				var p = Vector3i(x, y, z)
				if not is_position_authorized(p):
					rejected += 1
					continue
				_record_diff(diffs, p, _read_block(world_state, p), block_id)
	if rejected > 0 and diffs.is_empty():
		return {"ok": false, "error": "claim_unauthorized", "rejected": rejected}
	_push_undo("fill", diffs, ts)
	return {"ok": true, "op": "fill", "count": diffs.size(), "rejected": rejected, "diff": diffs}


func replace(world_state: Dictionary, target_block: String, new_block: String, ts: int = 0) -> Dictionary:
	var chk = _validate_selection_cap()
	if not chk["ok"]:
		return chk
	var b = _bounds_from_pair(pos1, pos2)
	var mn: Vector3i = b["min"]
	var mx: Vector3i = b["max"]
	var diffs: Dictionary = {}
	var rejected = 0
	for x in range(mn.x, mx.x + 1):
		for y in range(mn.y, mx.y + 1):
			for z in range(mn.z, mx.z + 1):
				var p = Vector3i(x, y, z)
				var cur = _read_block(world_state, p)
				if cur != target_block:
					continue
				if not is_position_authorized(p):
					rejected += 1
					continue
				_record_diff(diffs, p, cur, new_block)
	if rejected > 0 and diffs.is_empty():
		return {"ok": false, "error": "claim_unauthorized", "rejected": rejected}
	_push_undo("replace", diffs, ts)
	return {"ok": true, "op": "replace", "count": diffs.size(), "rejected": rejected, "diff": diffs}


func hollow(world_state: Dictionary, wall_block: String, interior_block: String = AIR_BLOCK, ts: int = 0) -> Dictionary:
	var chk = _validate_selection_cap()
	if not chk["ok"]:
		return chk
	var b = _bounds_from_pair(pos1, pos2)
	var mn: Vector3i = b["min"]
	var mx: Vector3i = b["max"]
	var diffs: Dictionary = {}
	var rejected = 0
	for x in range(mn.x, mx.x + 1):
		for y in range(mn.y, mx.y + 1):
			for z in range(mn.z, mx.z + 1):
				var p = Vector3i(x, y, z)
				if not is_position_authorized(p):
					rejected += 1
					continue
				var is_shell = (x == mn.x or x == mx.x or y == mn.y or y == mx.y or z == mn.z or z == mx.z)
				var target = wall_block if is_shell else interior_block
				_record_diff(diffs, p, _read_block(world_state, p), target)
	if rejected > 0 and diffs.is_empty():
		return {"ok": false, "error": "claim_unauthorized", "rejected": rejected}
	_push_undo("hollow", diffs, ts)
	return {"ok": true, "op": "hollow", "count": diffs.size(), "rejected": rejected, "diff": diffs}


func copy(world_state: Dictionary, origin: Vector3i = Vector3i.ZERO, use_pos1_as_origin: bool = true) -> Dictionary:
	var chk = _validate_selection_cap()
	if not chk["ok"]:
		return chk
	var b = _bounds_from_pair(pos1, pos2)
	var mn: Vector3i = b["min"]
	var mx: Vector3i = b["max"]
	var ref_origin = mn if use_pos1_as_origin else origin
	var clip: Dictionary = {}
	for x in range(mn.x, mx.x + 1):
		for y in range(mn.y, mx.y + 1):
			for z in range(mn.z, mx.z + 1):
				var p = Vector3i(x, y, z)
				var blk = _read_block(world_state, p)
				if blk != AIR_BLOCK:
					clip[pos_key(p - ref_origin)] = blk
	if clip.size() > MAX_CLIPBOARD_BLOCKS:
		return {"ok": false, "error": "clipboard_cap_exceeded", "max_blocks": MAX_CLIPBOARD_BLOCKS}
	_clipboard = clip
	_clipboard_origin = ref_origin
	_clipboard_size = Vector3i(mx.x - mn.x + 1, mx.y - mn.y + 1, mx.z - mn.z + 1)
	return {
		"ok": true,
		"op": "copy",
		"count": clip.size(),
		"origin": _vec_to_dict(ref_origin),
		"size": _vec_to_dict(_clipboard_size),
	}


func paste(world_state: Dictionary, target_origin: Vector3i, skip_air: bool = true, ts: int = 0) -> Dictionary:
	if _clipboard.is_empty():
		return {"ok": false, "error": "clipboard_empty"}
	var diffs: Dictionary = {}
	var rejected = 0
	for rel_key in _clipboard.keys():
		var rel = parse_pos_key(str(rel_key))
		var dst = target_origin + rel
		var blk = str(_clipboard[rel_key])
		if skip_air and blk == AIR_BLOCK:
			continue
		if not is_position_authorized(dst):
			rejected += 1
			continue
		_record_diff(diffs, dst, _read_block(world_state, dst), blk)
	if rejected > 0 and diffs.is_empty():
		return {"ok": false, "error": "claim_unauthorized", "rejected": rejected}
	_push_undo("paste", diffs, ts)
	return {"ok": true, "op": "paste", "count": diffs.size(), "rejected": rejected, "diff": diffs}


# ---------------------------------------------------------------------------
# Radius-Capped Sculpting Brushes
# ---------------------------------------------------------------------------

func apply_brush(
	world_state: Dictionary,
	brush_type: String,
	center: Vector3i,
	radius: int,
	block_id: String,
	options: Dictionary = {},
	ts: int = 0
) -> Dictionary:
	if not (brush_type in VALID_BRUSHES):
		return {"ok": false, "error": "invalid_brush", "brush": brush_type}
	if radius < 0 or radius > MAX_BRUSH_RADIUS:
		return {"ok": false, "error": "radius_out_of_bounds", "radius": radius, "max_radius": MAX_BRUSH_RADIUS}

	var height: int = clampi(int(options.get("height", radius * 2 + 1)), 1, MAX_BRUSH_RADIUS * 2 + 1)
	var density: float = clampf(float(options.get("density", 0.35)), 0.0, 1.0)
	var seed_val: int = int(options.get("seed", 1337))
	var neighbor_threshold: int = clampi(int(options.get("neighbor_threshold", 4)), 1, 6)

	var diffs: Dictionary = {}
	var rejected = 0
	var r_sq = radius * radius

	match brush_type:
		"sphere":
			for dx in range(-radius, radius + 1):
				for dy in range(-radius, radius + 1):
					for dz in range(-radius, radius + 1):
						if dx * dx + dy * dy + dz * dz <= r_sq:
							var p = center + Vector3i(dx, dy, dz)
							if not is_position_authorized(p):
								rejected += 1
								continue
							_record_diff(diffs, p, _read_block(world_state, p), block_id)
		"cylinder":
			var half_h = height / 2
			for dx in range(-radius, radius + 1):
				for dz in range(-radius, radius + 1):
					if dx * dx + dz * dz <= r_sq:
						for dy in range(-half_h, height - half_h):
							var p = center + Vector3i(dx, dy, dz)
							if not is_position_authorized(p):
								rejected += 1
								continue
							_record_diff(diffs, p, _read_block(world_state, p), block_id)
		"cube":
			for dx in range(-radius, radius + 1):
				for dy in range(-radius, radius + 1):
					for dz in range(-radius, radius + 1):
						var p = center + Vector3i(dx, dy, dz)
						if not is_position_authorized(p):
							rejected += 1
							continue
						_record_diff(diffs, p, _read_block(world_state, p), block_id)
		"smooth_mask":
			var offsets = [
				Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
				Vector3i(0, 1, 0), Vector3i(0, -1, 0),
				Vector3i(0, 0, 1), Vector3i(0, 0, -1),
			]
			for dx in range(-radius, radius + 1):
				for dy in range(-radius, radius + 1):
					for dz in range(-radius, radius + 1):
						if dx * dx + dy * dy + dz * dz > r_sq:
							continue
						var p = center + Vector3i(dx, dy, dz)
						if not is_position_authorized(p):
							rejected += 1
							continue
						var cur = _read_block(world_state, p)
						var solid_neighbors = 0
						var counts: Dictionary = {}
						for off in offsets:
							var nb = _read_block(world_state, p + off)
							if nb != AIR_BLOCK:
								solid_neighbors += 1
								counts[nb] = int(counts.get(nb, 0)) + 1
						if cur == AIR_BLOCK and solid_neighbors >= neighbor_threshold:
							var majority_blk = block_id
							var best_count = -1
							for bk in counts.keys():
								if int(counts[bk]) > best_count:
									best_count = int(counts[bk])
									majority_blk = str(bk)
							_record_diff(diffs, p, cur, majority_blk)
						elif cur != AIR_BLOCK and solid_neighbors <= (6 - neighbor_threshold):
							_record_diff(diffs, p, cur, AIR_BLOCK)
		"scatter":
			var threshold_int = int(density * 1000.0)
			for dx in range(-radius, radius + 1):
				for dy in range(-radius, radius + 1):
					for dz in range(-radius, radius + 1):
						if dx * dx + dy * dy + dz * dz > r_sq:
							continue
						var p = center + Vector3i(dx, dy, dz)
						var roll = _deterministic_hash(p.x, p.y, p.z, seed_val) % 1000
						if roll < threshold_int:
							if not is_position_authorized(p):
								rejected += 1
								continue
							_record_diff(diffs, p, _read_block(world_state, p), block_id)

	if rejected > 0 and diffs.is_empty():
		return {"ok": false, "error": "claim_unauthorized", "rejected": rejected}
	_push_undo("brush:" + brush_type, diffs, ts)
	return {
		"ok": true,
		"op": "brush:" + brush_type,
		"radius": radius,
		"count": diffs.size(),
		"rejected": rejected,
		"diff": diffs,
	}


# ---------------------------------------------------------------------------
# Federation Sync-Serializable Events (kind 30078, LWW)
# ---------------------------------------------------------------------------

func _is_applied(event_id: String) -> bool:
	return _applied_ids.has(event_id)


func _mark_applied(event_id: String) -> void:
	if _applied_ids.has(event_id):
		return
	_applied_ids[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = str(_applied_order.pop_front())
		_applied_ids.erase(oldest)


static func _lww_wins(incoming: Dictionary, existing: Dictionary) -> bool:
	var in_seq = int(incoming.get("seq", 0))
	var ex_seq = int(existing.get("seq", 0))
	if in_seq != ex_seq:
		return in_seq > ex_seq
	var in_ts = int(incoming.get("ts", 0))
	var ex_ts = int(existing.get("ts", 0))
	if in_ts != ex_ts:
		return in_ts > ex_ts
	var in_node = str(incoming.get("node_id", ""))
	var ex_node = str(existing.get("node_id", ""))
	if in_node != ex_node:
		return in_node > ex_node
	return str(incoming.get("id", "")) > str(existing.get("id", ""))


static func _extract_node_tag(tags: Array) -> String:
	for t in tags:
		if t is Array and t.size() >= 2 and str(t[0]) == "node":
			return str(t[1])
	return ""


func export_edit_event(op_name: String, diffs: Dictionary, ts: int = 0) -> Dictionary:
	var seq_val = _next_seq(ts)
	var prev_id = _last_event_id
	var ev_id = _make_event_id(ts, seq_val, op_name)
	var idem_key = _make_idempotency_key(op_name, seq_val, ts)
	_last_event_id = ev_id
	_mark_applied(ev_id)

	var content = {
		"seq": seq_val,
		"instance": instance_id,
		"ts": ts,
		"type": op_name,
		"prev": prev_id,
		"data": {
			"schema_version": SCHEMA_VERSION,
			"diff_count": diffs.size(),
			"diff": diffs.duplicate(true),
		},
	}

	return {
		"id": ev_id,
		"kind": FED_KIND,
		"created_at": ts,
		"tags": [
			["d", DOMAIN],
			["t", FED_TAG],
			["node", node_id],
			["idempotency-key", idem_key],
			["actor-npub", actor_npub],
		],
		"content": content,
	}


func import_edit_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	var has_domain = false
	var has_fed = false
	var ev_node = _extract_node_tag(tags)
	var ev_actor = ""
	var ev_idem = ""
	for t in tags:
		if t is Array and t.size() >= 2:
			var k = str(t[0])
			var v = str(t[1])
			if k == "d" and v == DOMAIN:
				has_domain = true
			elif k == "t" and v == FED_TAG:
				has_fed = true
			elif k == "actor-npub":
				ev_actor = v
			elif k == "idempotency-key":
				ev_idem = v
	if not has_domain or not has_fed or ev_node.is_empty():
		return {"ok": false, "error": "invalid_tags"}

	var ev_id = str(event.get("id", ""))
	if ev_id.is_empty():
		return {"ok": false, "error": "missing_event_id"}
	if _is_applied(ev_id):
		return {"ok": true, "applied": false, "reason": "duplicate_id", "id": ev_id}

	var content = event.get("content", {})
	if typeof(content) == TYPE_STRING:
		var parsed = JSON.parse_string(content)
		if parsed is Dictionary:
			content = parsed
		else:
			return {"ok": false, "error": "invalid_content_json"}
	if not (content is Dictionary):
		return {"ok": false, "error": "invalid_content"}

	var ev_seq = int(content.get("seq", 0))
	var ev_ts = int(content.get("ts", int(event.get("created_at", 0))))
	var ev_type = str(content.get("type", "edit"))
	var data: Dictionary = content.get("data", {})
	var raw_diff: Dictionary = data.get("diff", {})

	var incoming_meta = {
		"seq": ev_seq,
		"ts": ev_ts,
		"node_id": ev_node,
		"id": ev_id,
		"actor_npub": ev_actor,
		"idempotency_key": ev_idem,
	}

	var accepted_diffs: Dictionary = {}
	var rejected_auth = 0
	var rejected_lww = 0

	for pos_k in raw_diff.keys():
		var p = parse_pos_key(str(pos_k))
		if not is_position_authorized(p):
			rejected_auth += 1
			continue
		if _last_lww_by_key.has(pos_k):
			if not _lww_wins(incoming_meta, _last_lww_by_key[pos_k]):
				rejected_lww += 1
				continue
		var entry: Dictionary = raw_diff[pos_k]
		accepted_diffs[pos_k] = {
			"before": str(entry.get("before", AIR_BLOCK)),
			"after": str(entry.get("after", AIR_BLOCK)),
		}
		_last_lww_by_key[pos_k] = incoming_meta

	_mark_applied(ev_id)
	if not accepted_diffs.is_empty():
		_push_undo("remote:" + ev_type, accepted_diffs, ev_ts)
	if ev_seq > _seq:
		_seq = ev_seq
	_last_event_id = ev_id

	return {
		"ok": true,
		"applied": true,
		"id": ev_id,
		"accepted_count": accepted_diffs.size(),
		"rejected_auth": rejected_auth,
		"rejected_lww": rejected_lww,
		"diff": accepted_diffs,
	}


# ---------------------------------------------------------------------------
# Serialization
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var claims_out: Array = []
	for c in _allowed_claims:
		claims_out.append({
			"min": _vec_to_dict(c["min"]),
			"max": _vec_to_dict(c["max"]),
			"claim_id": str(c.get("claim_id", "")),
		})
	return {
		"schema_version": SCHEMA_VERSION,
		"domain": DOMAIN,
		"node_id": node_id,
		"instance_id": instance_id,
		"actor_npub": actor_npub,
		"director_enabled": director_enabled,
		"has_pos1": has_pos1,
		"has_pos2": has_pos2,
		"pos1": _vec_to_dict(pos1),
		"pos2": _vec_to_dict(pos2),
		"seq": _seq,
		"last_event_id": _last_event_id,
		"undo_stack": _undo_stack.duplicate(true),
		"redo_stack": _redo_stack.duplicate(true),
		"clipboard": _clipboard.duplicate(true),
		"clipboard_origin": _vec_to_dict(_clipboard_origin),
		"clipboard_size": _vec_to_dict(_clipboard_size),
		"allowed_claims": claims_out,
		"enforce_claims": _enforce_claims,
		"applied_order": _applied_order.duplicate(),
		"last_lww_by_key": _last_lww_by_key.duplicate(true),
	}


func from_dict(d: Dictionary) -> void:
	node_id = str(d.get("node_id", "local-node"))
	instance_id = str(d.get("instance_id", "inst-default"))
	actor_npub = str(d.get("actor_npub", ""))
	director_enabled = bool(d.get("director_enabled", false))
	has_pos1 = bool(d.get("has_pos1", false))
	has_pos2 = bool(d.get("has_pos2", false))
	pos1 = _dict_to_vec(d.get("pos1", {}))
	pos2 = _dict_to_vec(d.get("pos2", {}))
	_seq = int(d.get("seq", 0))
	_last_event_id = str(d.get("last_event_id", ""))
	_undo_stack = d.get("undo_stack", []).duplicate(true)
	while _undo_stack.size() > MAX_UNDO_DEPTH:
		_undo_stack.pop_front()
	_redo_stack = d.get("redo_stack", []).duplicate(true)
	while _redo_stack.size() > MAX_UNDO_DEPTH:
		_redo_stack.pop_front()
	_clipboard = d.get("clipboard", {}).duplicate(true)
	_clipboard_origin = _dict_to_vec(d.get("clipboard_origin", {}))
	_clipboard_size = _dict_to_vec(d.get("clipboard_size", {}))
	set_allowed_claims(d.get("allowed_claims", []), bool(d.get("enforce_claims", false)))
	_applied_order = []
	_applied_ids = {}
	for eid in d.get("applied_order", []):
		_mark_applied(str(eid))
	_last_lww_by_key = d.get("last_lww_by_key", {}).duplicate(true)


# ---------------------------------------------------------------------------
# Headless Selftest (Godot 4.8 class_name-safe)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var results: Array = []
	var _script = load("res://scripts/worldedit_tools.gd")
	var wt = _script.new("node-alpha", "inst-test", "npub1testalpha")

	# 1. Selection model, volume, expand, contract, and safety cap
	wt.set_pos1(Vector3i(0, 0, 0))
	wt.set_pos2(Vector3i(2, 2, 2))
	results.append({"name": "selection_volume_27", "ok": wt.volume() == 27})
	var exp_res = wt.expand(Vector3i(1, 0, 0), 1)
	results.append({"name": "selection_expand", "ok": exp_res["ok"] and wt.volume() == 36})
	var con_res = wt.contract(Vector3i(-1, 0, 0), 1)
	results.append({"name": "selection_contract", "ok": con_res["ok"] and wt.volume() == 27})
	var cap_res = wt.expand(Vector3i(1, 0, 0), 500)
	results.append({"name": "selection_cap_rejected", "ok": not cap_res["ok"]})

	# 2. Pure sparse-diff fill, replace, hollow, copy, paste
	var world: Dictionary = {}
	var fill_res = wt.fill(world, "ash_slate", 100)
	results.append({"name": "fill_27_diffs", "ok": fill_res["ok"] and fill_res["count"] == 27})
	world = _script.apply_diff_to_snapshot(world, fill_res["diff"])

	var rep_res = wt.replace(world, "ash_slate", "ember_basalt", 101)
	results.append({"name": "replace_27_diffs", "ok": rep_res["ok"] and rep_res["count"] == 27})
	world = _script.apply_diff_to_snapshot(world, rep_res["diff"])

	var hol_res = wt.hollow(world, "void_marble", "air", 102)
	results.append({"name": "hollow_shell_plus_core", "ok": hol_res["ok"] and hol_res["count"] == 27})
	world = _script.apply_diff_to_snapshot(world, hol_res["diff"])
	results.append({"name": "hollow_core_is_air", "ok": not world.has("1,1,1")})

	var cpy_res = wt.copy(world, Vector3i.ZERO, true)
	results.append({"name": "copy_26_shell_blocks", "ok": cpy_res["ok"] and cpy_res["count"] == 26})
	var pst_res = wt.paste(world, Vector3i(10, 0, 0), true, 103)
	results.append({"name": "paste_26_blocks", "ok": pst_res["ok"] and pst_res["count"] == 26})

	# 3. Brushes and radius cap
	var sph_res = wt.apply_brush(world, "sphere", Vector3i(20, 5, 20), 2, "cinder_glass", {}, 104)
	results.append({"name": "brush_sphere", "ok": sph_res["ok"] and sph_res["count"] > 0})
	var cyl_res = wt.apply_brush(world, "cylinder", Vector3i(30, 5, 30), 2, "thorn_oak", {"height": 3}, 105)
	results.append({"name": "brush_cylinder", "ok": cyl_res["ok"] and cyl_res["count"] > 0})
	var cub_res = wt.apply_brush(world, "cube", Vector3i(40, 5, 40), 1, "hearth_clay", {}, 106)
	results.append({"name": "brush_cube_27", "ok": cub_res["ok"] and cub_res["count"] == 27})
	var sm_world = _script.apply_diff_to_snapshot({}, cub_res["diff"])
	var sm_res = wt.apply_brush(sm_world, "smooth_mask", Vector3i(40, 5, 40), 2, "hearth_clay", {"neighbor_threshold": 4}, 107)
	results.append({"name": "brush_smooth_mask", "ok": sm_res["ok"]})
	var sc_res = wt.apply_brush({}, "scatter", Vector3i(50, 5, 50), 2, "pale_limestone", {"density": 0.5, "seed": 42}, 108)
	results.append({"name": "brush_scatter", "ok": sc_res["ok"] and sc_res["count"] > 0})
	var bad_rad = wt.apply_brush({}, "sphere", Vector3i.ZERO, 99, "ash_slate", {}, 109)
	results.append({"name": "brush_radius_cap_rejected", "ok": not bad_rad["ok"]})

	# 4. Bounded undo / redo stack
	var u_res = wt.undo()
	results.append({"name": "undo_lossless", "ok": u_res["ok"] and u_res["count"] == sc_res["count"]})
	var r_res = wt.redo()
	results.append({"name": "redo_lossless", "ok": r_res["ok"] and r_res["count"] == sc_res["count"]})
	for i in range(MAX_UNDO_DEPTH + 10):
		wt.set_pos1(Vector3i(i, 0, 0))
		wt.set_pos2(Vector3i(i, 0, 0))
		wt.fill({}, "ash_slate", 200 + i)
	results.append({"name": "undo_depth_bounded", "ok": wt.undo_depth() == MAX_UNDO_DEPTH})

	# 5. Claim-protection authorization hook
	wt.set_allowed_claims([{"min": {"x": 0, "y": 0, "z": 0}, "max": {"x": 2, "y": 2, "z": 2}}], true)
	wt.set_pos1(Vector3i(50, 0, 50))
	wt.set_pos2(Vector3i(51, 0, 51))
	var denied = wt.fill({}, "ash_slate", 400)
	results.append({"name": "claim_blocks_outside_edit", "ok": not denied["ok"] and denied["error"] == "claim_unauthorized"})
	wt.set_pos1(Vector3i(0, 0, 0))
	wt.set_pos2(Vector3i(1, 0, 1))
	var allowed = wt.fill({}, "ash_slate", 401)
	results.append({"name": "claim_allows_inside_edit", "ok": allowed["ok"] and allowed["count"] == 4})
	wt.clear_claim_authorizer()

	# 6. Federation export / import & LWW dedup
	var ev = wt.export_edit_event("fill", allowed["diff"], 500)
	var peer = _script.new("node-beta", "inst-test", "npub1testbeta")
	var imp1 = peer.import_edit_event(ev)
	var imp2 = peer.import_edit_event(ev)
	results.append({"name": "fed_event_kind_30078", "ok": int(ev["kind"]) == 30078})
	results.append({"name": "fed_import_ok", "ok": imp1["ok"] and imp1["applied"] and imp1["accepted_count"] == 4})
	results.append({"name": "fed_dedup_ok", "ok": imp2["ok"] and not imp2["applied"]})

	# 7. Serialization roundtrip
	var snap = wt.to_dict()
	var restored = _script.new()
	restored.from_dict(snap)
	results.append({"name": "roundtrip_node_id", "ok": restored.node_id == wt.node_id})
	results.append({"name": "director_default_off", "ok": not restored.director_enabled})

	var failures: Array = []
	for r in results:
		if r is Dictionary and not bool(r.get("pass", r.get("ok", false))):
			failures.append("worldedit_tools: " + str(r.get("name", "?")))
		elif r is String:
			failures.append(r)
	return failures
