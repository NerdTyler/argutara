# Argutara — Track-Iron Rails & Way-Carts (Round 7, Lane 6)
# Clean-room, MIT-licensed track network and deterministic pure-math cart physics.
# Zero edits to main.gd. Zero copyrighted voxel-game terminology.
class_name RailsCarts
extends RefCounted

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_DOMAIN := "argutara-rails-carts"
const FED_TAG := "argutus-fed"
const MAX_APPLIED_IDS := 8192

const DIRECTOR_DEFAULT_ENABLED := false

const MAX_SPEED := 12.0          # blocks / second
const MIN_SPEED_EPS := 0.02      # snap-to-zero threshold
const BASE_DRAG := 0.45          # per-second linear drag on unpowered rail
const LOADED_DRAG_BONUS := 0.12  # extra drag when cargo/hopper carries items
const POWERED_ACCEL := 9.5       # blocks / s^2 when energized
const FURNACE_ACCEL := 5.2       # blocks / s^2 self-propulsion while fueled
const BRAKE_DECEL := 14.0        # blocks / s^2 on brake_rail
const GRAVITY_SLOPE := 8.5       # blocks / s^2 scaled by slope grade (-1..1)
const DEFAULT_FUEL_BURN_RATE := 1.0 # fuel units / second for furnace_cart
const DETECTOR_SIGNAL_STRENGTH := 15
const DEFAULT_MAX_CARGO_SLOTS := 18

const TRACK_TYPES := [
	"standard_rail",
	"powered_rail",
	"detector_rail",
	"switch_rail",
	"brake_rail",
	"slope_rail",
]

const CART_TYPES := [
	"rider_cart",
	"cargo_cart",
	"furnace_cart",
	"hopper_cart",
]

const EVENT_TYPES := [
	"track_place",
	"track_remove",
	"track_power",
	"switch_toggle",
	"cart_spawn",
	"cart_step",
	"cart_load",
	"cart_pickup",
]

var instance_id: String = "argutara-local"
var node_id: String = "node-local"
var actor_npub: String = ""
var event_seq: int = 0
var prev_event_id: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

# Key: "x,y,z" -> Dictionary (track spec)
var tracks: Dictionary = {}
# Key: cart_id (String) -> Dictionary (cart state)
var carts: Dictionary = {}
# Recent detector_rail signal pulses for RuneCircuits integration
var emitted_signals: Array = []

# Federation LWW / idempotency tracking
var applied_ids: Dictionary = {}
var _applied_order: Array = []
var entity_lww: Dictionary = {} # key -> {seq, ts, node_id, id}


func _init(p_instance_id: String = "argutara-local", p_node_id: String = "node-local", p_actor_npub: String = "") -> void:
	instance_id = p_instance_id
	node_id = p_node_id
	actor_npub = p_actor_npub


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

static func pos_key(pos: Vector3i) -> String:
	return "%d,%d,%d" % [pos.x, pos.y, pos.z]


static func is_valid_track_type(track_type: String) -> bool:
	return TRACK_TYPES.has(track_type)


static func is_valid_cart_type(cart_type: String) -> bool:
	return CART_TYPES.has(cart_type)


static func _default_track_label(track_type: String) -> String:
	match track_type:
		"standard_rail": return "Track-Iron Rail"
		"powered_rail": return "Ember-Coil Rail"
		"detector_rail": return "Sigil Detector Rail"
		"switch_rail": return "Junction Switch Rail"
		"brake_rail": return "Brake-Tie Rail"
		"slope_rail": return "Incline Track-Iron"
		_: return "Track-Iron Rail"


static func _default_cart_label(cart_type: String) -> String:
	match cart_type:
		"rider_cart": return "Wayfarer Cart"
		"cargo_cart": return "Cargo Coffer Cart"
		"furnace_cart": return "Ember-Coil Cart"
		"hopper_cart": return "Siphon Hopper Cart"
		_: return "Way-Cart"


static func _normalize_dir(v: Vector2) -> Vector2:
	if v.length_squared() <= 0.0001:
		return Vector2(1.0, 0.0)
	return v.normalized()


static func _vec3_from_arr(arr: Array, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	if arr.size() < 3:
		return fallback
	return Vector3(float(arr[0]), float(arr[1]), float(arr[2]))


static func _vec2_from_arr(arr: Array, fallback: Vector2 = Vector2(1.0, 0.0)) -> Vector2:
	if arr.size() < 2:
		return fallback
	return Vector2(float(arr[0]), float(arr[1]))


# ---------------------------------------------------------------------------
# Track Network Management
# ---------------------------------------------------------------------------

func place_track(pos: Vector3i, track_type: String, config: Dictionary = {}) -> Dictionary:
	if not is_valid_track_type(track_type):
		return {"ok": false, "error": "invalid_track_type", "track_type": track_type}

	var dir_a_arr: Array = config.get("dir", [1.0, 0.0])
	var dir_b_arr: Array = config.get("branch_dir", [0.0, 1.0])
	var dir_a: Vector2 = _normalize_dir(_vec2_from_arr(dir_a_arr, Vector2(1.0, 0.0)))
	var dir_b: Vector2 = _normalize_dir(_vec2_from_arr(dir_b_arr, Vector2(0.0, 1.0)))

	var rec: Dictionary = {
		"pos": [pos.x, pos.y, pos.z],
		"type": track_type,
		"label": String(config.get("label", _default_track_label(track_type))),
		"powered": bool(config.get("powered", false)),
		"switch_active": bool(config.get("switch_active", false)),
		"dir": [dir_a.x, dir_a.y],
		"branch_dir": [dir_b.x, dir_b.y],
		"slope_grade": clampf(float(config.get("slope_grade", 0.0)), -1.0, 1.0),
		"signal_target_id": String(config.get("signal_target_id", "")),
		"brake_strength": clampf(float(config.get("brake_strength", BRAKE_DECEL)), 1.0, 40.0),
		"last_signal": 0,
	}
	tracks[pos_key(pos)] = rec
	return {"ok": true, "track": rec.duplicate(true)}


func remove_track(pos: Vector3i) -> Dictionary:
	var key: String = pos_key(pos)
	if not tracks.has(key):
		return {"ok": false, "error": "track_not_found"}
	tracks.erase(key)
	return {"ok": true, "removed": key}


func get_track(pos: Vector3i) -> Dictionary:
	var key: String = pos_key(pos)
	if not tracks.has(key):
		return {}
	return tracks[key].duplicate(true)


func set_track_power(pos: Vector3i, powered: bool) -> Dictionary:
	var key: String = pos_key(pos)
	if not tracks.has(key):
		return {"ok": false, "error": "track_not_found"}
	var t: Dictionary = tracks[key]
	t["powered"] = powered
	tracks[key] = t
	return {"ok": true, "pos": [pos.x, pos.y, pos.z], "powered": powered}


func toggle_switch_rail(pos: Vector3i, active_override: int = -1) -> Dictionary:
	var key: String = pos_key(pos)
	if not tracks.has(key):
		return {"ok": false, "error": "track_not_found"}
	var t: Dictionary = tracks[key]
	if String(t.get("type", "")) != "switch_rail":
		return {"ok": false, "error": "not_a_switch_rail"}
	var next_val: bool = (not bool(t.get("switch_active", false))) if active_override < 0 else (active_override > 0)
	t["switch_active"] = next_val
	tracks[key] = t
	return {"ok": true, "pos": [pos.x, pos.y, pos.z], "switch_active": next_val}


# ---------------------------------------------------------------------------
# Cart Lifecycle & Lossless Pickup
# ---------------------------------------------------------------------------

func spawn_cart(cart_id: String, cart_type: String, pos: Vector3, heading: Vector2 = Vector2(1.0, 0.0), config: Dictionary = {}) -> Dictionary:
	if cart_id.is_empty():
		return {"ok": false, "error": "empty_cart_id"}
	if not is_valid_cart_type(cart_type):
		return {"ok": false, "error": "invalid_cart_type", "cart_type": cart_type}

	var dir: Vector2 = _normalize_dir(heading)
	var rec: Dictionary = {
		"id": cart_id,
		"type": cart_type,
		"label": String(config.get("label", _default_cart_label(cart_type))),
		"pos": [pos.x, pos.y, pos.z],
		"heading": [dir.x, dir.y],
		"velocity": clampf(float(config.get("velocity", 0.0)), -MAX_SPEED, MAX_SPEED),
		"mass": maxf(0.5, float(config.get("mass", _default_mass(cart_type)))),
		"rider_id": String(config.get("rider_id", "")),
		"inventory": Array(config.get("inventory", [])).duplicate(true),
		"max_slots": int(config.get("max_slots", DEFAULT_MAX_CARGO_SLOTS if (cart_type == "cargo_cart" or cart_type == "hopper_cart") else 0)),
		"fuel": maxf(0.0, float(config.get("fuel", 0.0))),
		"on_track": true,
		"last_track_pos": "",
		"active_detector_signal": 0,
	}
	carts[cart_id] = rec
	return {"ok": true, "cart": rec.duplicate(true)}


static func _default_mass(cart_type: String) -> float:
	match cart_type:
		"rider_cart": return 1.0
		"cargo_cart": return 1.6
		"furnace_cart": return 1.8
		"hopper_cart": return 1.5
		_: return 1.0


func load_cart_item(cart_id: String, item_id: String, qty: int) -> Dictionary:
	if not carts.has(cart_id):
		return {"ok": false, "error": "cart_not_found"}
	if item_id.is_empty() or qty <= 0:
		return {"ok": false, "error": "invalid_item"}
	var c: Dictionary = carts[cart_id]
	var ctype: String = String(c.get("type", ""))
	if ctype != "cargo_cart" and ctype != "hopper_cart":
		return {"ok": false, "error": "cart_has_no_cargo"}

	var inv: Array = c.get("inventory", [])
	var max_slots: int = int(c.get("max_slots", DEFAULT_MAX_CARGO_SLOTS))
	var merged: bool = false
	for i in range(inv.size()):
		var entry: Dictionary = inv[i]
		if String(entry.get("item_id", "")) == item_id:
			entry["qty"] = int(entry.get("qty", 0)) + qty
			inv[i] = entry
			merged = true
			break
	if not merged:
		if inv.size() >= max_slots:
			return {"ok": false, "error": "cargo_full", "max_slots": max_slots}
		inv.append({"item_id": item_id, "qty": qty})
	c["inventory"] = inv
	carts[cart_id] = c
	return {"ok": true, "cart_id": cart_id, "inventory_count": inv.size()}


func add_fuel(cart_id: String, amount: float) -> Dictionary:
	if not carts.has(cart_id):
		return {"ok": false, "error": "cart_not_found"}
	if amount <= 0.0:
		return {"ok": false, "error": "invalid_fuel_amount"}
	var c: Dictionary = carts[cart_id]
	if String(c.get("type", "")) != "furnace_cart":
		return {"ok": false, "error": "not_a_furnace_cart"}
	c["fuel"] = float(c.get("fuel", 0.0)) + amount
	carts[cart_id] = c
	return {"ok": true, "cart_id": cart_id, "fuel": float(c["fuel"])}


func pickup_cart(cart_id: String) -> Dictionary:
	if not carts.has(cart_id):
		return {"ok": false, "error": "cart_not_found"}
	var c: Dictionary = carts[cart_id]
	var returned_items: Array = Array(c.get("inventory", [])).duplicate(true)
	var returned_fuel: float = float(c.get("fuel", 0.0))
	var rider_id: String = String(c.get("rider_id", ""))
	var cart_type: String = String(c.get("type", "rider_cart"))

	carts.erase(cart_id)
	return {
		"ok": true,
		"cart_id": cart_id,
		"cart_item": {"item_id": "item_" + cart_type, "qty": 1},
		"returned_items": returned_items,
		"returned_fuel": returned_fuel,
		"rider_ejected": not rider_id.is_empty(),
		"rider_id": rider_id,
		"lossless": true,
	}


# ---------------------------------------------------------------------------
# Deterministic Pure-Math Cart Physics Step
# ---------------------------------------------------------------------------

func pop_emitted_signals() -> Array:
	var out: Array = emitted_signals.duplicate(true)
	emitted_signals.clear()
	return out


func step_cart(cart_id: String, dt: float, circuit_bridge = null) -> Dictionary:
	if not carts.has(cart_id):
		return {"ok": false, "error": "cart_not_found"}
	var safe_dt: float = clampf(dt, 0.0, 0.25)
	if safe_dt <= 0.0:
		return {"ok": true, "cart_id": cart_id, "dt": 0.0, "moved": 0.0}

	var c: Dictionary = carts[cart_id]
	var pos: Vector3 = _vec3_from_arr(c.get("pos", [0.0, 0.0, 0.0]))
	var heading: Vector2 = _normalize_dir(_vec2_from_arr(c.get("heading", [1.0, 0.0])))
	var vel: float = float(c.get("velocity", 0.0))
	var mass: float = maxf(0.5, float(c.get("mass", 1.0)))
	var ctype: String = String(c.get("type", "rider_cart"))
	var inv: Array = c.get("inventory", [])
	var fuel: float = float(c.get("fuel", 0.0))

	var cell: Vector3i = Vector3i(roundi(pos.x), roundi(pos.y), roundi(pos.z))
	var key: String = pos_key(cell)
	var on_track: bool = tracks.has(key)
	var track_type: String = ""
	var emitted_sig: int = 0
	var signal_target: String = ""
	var accel: float = 0.0
	var slope_grade: float = 0.0
	var routed_branch: bool = false

	if on_track:
		var t: Dictionary = tracks[key]
		track_type = String(t.get("type", "standard_rail"))
		slope_grade = float(t.get("slope_grade", 0.0))

		# Junction switch routing
		if track_type == "switch_rail":
			var target_dir: Vector2 = _normalize_dir(_vec2_from_arr(
				t.get("branch_dir", [0.0, 1.0]) if bool(t.get("switch_active", false)) else t.get("dir", [1.0, 0.0])
			))
			heading = target_dir
			routed_branch = bool(t.get("switch_active", false))

		# Slope gravity (positive grade = uphill along heading slows; negative accelerates)
		if track_type == "slope_rail" or absf(slope_grade) > 0.0001:
			accel -= GRAVITY_SLOPE * slope_grade

		# Powered ember-coil rail acceleration
		if track_type == "powered_rail":
			if bool(t.get("powered", false)):
				var push_sign: float = 1.0 if vel >= 0.0 else -1.0
				accel += (POWERED_ACCEL / mass) * push_sign
			else:
				# Unpowered ember-coil rail acts as strong damper
				accel -= vel * 3.5

		# Brake-tie rail deceleration
		if track_type == "brake_rail":
			var b_str: float = float(t.get("brake_strength", BRAKE_DECEL))
			if absf(vel) <= b_str * safe_dt:
				vel = 0.0
			else:
				accel -= b_str * (1.0 if vel > 0.0 else -1.0)

		# Detector rail signal emission (integrates cleanly with RuneCircuits)
		if track_type == "detector_rail":
			emitted_sig = DETECTOR_SIGNAL_STRENGTH
			t["last_signal"] = emitted_sig
			tracks[key] = t
			signal_target = String(t.get("signal_target_id", ""))
			var sig_evt: Dictionary = {
				"cart_id": cart_id,
				"track_pos": [cell.x, cell.y, cell.z],
				"target_id": signal_target,
				"strength": emitted_sig,
				"source": "detector_rail",
			}
			emitted_signals.append(sig_evt)
			if circuit_bridge != null and not signal_target.is_empty() and circuit_bridge.has_method("apply_external_signal"):
				circuit_bridge.apply_external_signal(signal_target, emitted_sig, "detector_rail")
	else:
		# Off-track friction halts the cart quickly
		accel -= vel * 6.0

	# Furnace cart ember-coil self-propulsion
	if ctype == "furnace_cart" and fuel > 0.0:
		var burn: float = minf(fuel, DEFAULT_FUEL_BURN_RATE * safe_dt)
		fuel -= burn
		accel += (FURNACE_ACCEL / mass)

	# Linear drag proportional to load
	var drag_coeff: float = BASE_DRAG + (LOADED_DRAG_BONUS if not inv.is_empty() else 0.0)
	var next_vel: float = vel + accel * safe_dt
	next_vel *= maxf(0.0, 1.0 - drag_coeff * safe_dt)
	next_vel = clampf(next_vel, -MAX_SPEED, MAX_SPEED)
	if absf(next_vel) < MIN_SPEED_EPS and absf(accel) < 0.05:
		next_vel = 0.0

	var disp: float = next_vel * safe_dt
	var new_pos: Vector3 = Vector3(
		pos.x + heading.x * disp,
		pos.y + (slope_grade * absf(disp) if on_track else 0.0),
		pos.z + heading.y * disp
	)

	c["pos"] = [new_pos.x, new_pos.y, new_pos.z]
	c["heading"] = [heading.x, heading.y]
	c["velocity"] = next_vel
	c["fuel"] = fuel
	c["on_track"] = on_track
	c["last_track_pos"] = key if on_track else ""
	c["active_detector_signal"] = emitted_sig
	carts[cart_id] = c

	return {
		"ok": true,
		"cart_id": cart_id,
		"pos": [new_pos.x, new_pos.y, new_pos.z],
		"velocity": next_vel,
		"heading": [heading.x, heading.y],
		"on_track": on_track,
		"track_type": track_type,
		"routed_branch": routed_branch,
		"emitted_signal": emitted_sig,
		"signal_target_id": signal_target,
		"fuel": fuel,
		"moved": absf(disp),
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
		"event_seq": event_seq,
		"prev_event_id": prev_event_id,
		"director_enabled": director_enabled,
		"tracks": tracks.duplicate(true),
		"carts": carts.duplicate(true),
		"emitted_signals": emitted_signals.duplicate(true),
		"entity_lww": entity_lww.duplicate(true),
		"applied_ids_count": applied_ids.size(),
	}


func from_dict(data: Dictionary) -> Dictionary:
	if data.is_empty():
		return {"ok": false, "error": "empty_payload"}
	instance_id = String(data.get("instance_id", instance_id))
	node_id = String(data.get("node_id", node_id))
	actor_npub = String(data.get("actor_npub", actor_npub))
	event_seq = int(data.get("event_seq", 0))
	prev_event_id = String(data.get("prev_event_id", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	tracks = Dictionary(data.get("tracks", {})).duplicate(true)
	carts = Dictionary(data.get("carts", {})).duplicate(true)
	emitted_signals = Array(data.get("emitted_signals", [])).duplicate(true)
	entity_lww = Dictionary(data.get("entity_lww", {})).duplicate(true)
	return {"ok": true, "tracks": tracks.size(), "carts": carts.size()}


# ---------------------------------------------------------------------------
# Federation Sync Envelope (kind: 30078, LWW seq > ts > node_id > id)
# ---------------------------------------------------------------------------

static func compare_lww(a: Dictionary, b: Dictionary) -> int:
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


func export_rail_event(event_type: String, data: Dictionary, ts_override: int = -1, idempotency_key: String = "") -> Dictionary:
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


func import_rail_event(evt: Dictionary) -> Dictionary:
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

	var entity_key: String = String(data.get("cart_id", data.get("id", str(data.get("pos", "global")))))
	if entity_lww.has(entity_key):
		var cur_lww: Dictionary = entity_lww[entity_key]
		if compare_lww(candidate_lww, cur_lww) <= 0:
			_track_applied_id(eid)
			if not idem.is_empty():
				_track_applied_id("idem:" + idem)
			return {"ok": true, "stale": true, "id": eid}

	var res: Dictionary = {"ok": true}
	match event_type:
		"track_place":
			var p: Array = data.get("pos", [0, 0, 0])
			res = place_track(Vector3i(int(p[0]), int(p[1]), int(p[2])), String(data.get("type", "standard_rail")), Dictionary(data.get("config", {})))
		"track_remove":
			var p: Array = data.get("pos", [0, 0, 0])
			res = remove_track(Vector3i(int(p[0]), int(p[1]), int(p[2])))
		"track_power":
			var p: Array = data.get("pos", [0, 0, 0])
			res = set_track_power(Vector3i(int(p[0]), int(p[1]), int(p[2])), bool(data.get("powered", false)))
		"switch_toggle":
			var p: Array = data.get("pos", [0, 0, 0])
			res = toggle_switch_rail(Vector3i(int(p[0]), int(p[1]), int(p[2])), int(data.get("active", -1)))
		"cart_spawn":
			var p: Array = data.get("pos", [0.0, 0.0, 0.0])
			var h: Array = data.get("heading", [1.0, 0.0])
			res = spawn_cart(String(data.get("cart_id", "")), String(data.get("type", "rider_cart")), Vector3(float(p[0]), float(p[1]), float(p[2])), Vector2(float(h[0]), float(h[1])), Dictionary(data.get("config", {})))
		"cart_step":
			res = step_cart(String(data.get("cart_id", "")), float(data.get("dt", 0.05)))
		"cart_load":
			res = load_cart_item(String(data.get("cart_id", "")), String(data.get("item_id", "")), int(data.get("qty", 1)))
		"cart_pickup":
			res = pickup_cart(String(data.get("cart_id", "")))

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
	var _script = load("res://scripts/rails_carts.gd")
	var sim = _script.new("test-inst", "test-node-r", "npub1rail")

	# 1. Powered rail acceleration & brake rail deceleration
	sim.place_track(Vector3i(0, 0, 0), "powered_rail", {"powered": true})
	sim.place_track(Vector3i(1, 0, 0), "brake_rail", {"brake_strength": 16.0})
	sim.spawn_cart("c1", "rider_cart", Vector3(0.0, 0.0, 0.0), Vector2(1.0, 0.0))
	var s1: Dictionary = sim.step_cart("c1", 0.1)
	var v_after_boost: float = float(s1.get("velocity", 0.0))
	sim.carts["c1"]["pos"] = [1.0, 0.0, 0.0]
	var s2: Dictionary = sim.step_cart("c1", 0.1)
	var v_after_brake: float = float(s2.get("velocity", 99.0))
	results.append({
		"name": "powered_and_brake_physics",
		"ok": (v_after_boost > 0.5 and v_after_brake < v_after_boost),
	})

	# 2. Detector rail signal emission & switch routing
	sim.place_track(Vector3i(2, 0, 0), "detector_rail", {"signal_target_id": "lamp_det"})
	sim.place_track(Vector3i(3, 0, 0), "switch_rail", {"switch_active": true, "dir": [1.0, 0.0], "branch_dir": [0.0, 1.0]})
	sim.spawn_cart("c2", "cargo_cart", Vector3(2.0, 0.0, 0.0), Vector2(1.0, 0.0), {"velocity": 4.0})
	var sd: Dictionary = sim.step_cart("c2", 0.05)
	sim.carts["c2"]["pos"] = [3.0, 0.0, 0.0]
	var sw: Dictionary = sim.step_cart("c2", 0.05)
	results.append({
		"name": "detector_emission_and_switch_route",
		"ok": (int(sd.get("emitted_signal", 0)) == 15 and bool(sw.get("routed_branch", false))),
	})

	# 3. Lossless cargo cart pickup
	sim.load_cart_item("c2", "iron_ingot", 12)
	var pk: Dictionary = sim.pickup_cart("c2")
	var ret_items: Array = pk.get("returned_items", [])
	results.append({
		"name": "lossless_cart_pickup",
		"ok": (bool(pk.get("lossless", false)) and ret_items.size() == 1 and int(ret_items[0].get("qty", 0)) == 12),
	})

	# 4. Federation export / import / dedupe
	var evt: Dictionary = sim.export_rail_event("track_place", {"pos": [8, 0, 0], "type": "slope_rail", "config": {"slope_grade": 0.5}}, 1700000010)
	var peer = _script.new("test-inst", "test-node-r2", "npub1peer")
	var i1: Dictionary = peer.import_rail_event(evt)
	var i2: Dictionary = peer.import_rail_event(evt)
	results.append({
		"name": "federation_export_import_dedupe",
		"ok": (int(evt.get("kind", 0)) == 30078 and bool(i1.get("ok", false)) and bool(i2.get("deduped", false))),
	})

	# 5. Serialization round-trip
	var snap: Dictionary = sim.to_dict()
	var restored = _script.new()
	var r_ok: Dictionary = restored.from_dict(snap)
	results.append({
		"name": "serialization_roundtrip",
		"ok": (bool(r_ok.get("ok", false)) and restored.tracks.size() == sim.tracks.size()),
	})

	var failures: Array = []
	for r in results:
		if r is Dictionary and not bool(r.get("pass", r.get("ok", false))):
			failures.append("rails_carts: " + str(r.get("name", "?")))
		elif r is String:
			failures.append(r)
	return failures
