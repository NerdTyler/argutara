class_name PhotoSpectator
extends RefCounted

# Argutara Photo & Spectator Module (Round 6, Lane 8)
# MIT License — clean-room camera mode state machine, spline/linear camera paths,
# dark fantasy photo filter/exposure/DOF presets, replay marker recorder,
# KBM/controller/touch/VR parity hints, and federation-sync-serializable events.
#
# Preload convention (Godot 4.8 class_name trap fix):
#   const PhotoSpectatorMod := preload("res://scripts/photo_spectator.gd")
# Never shadow `class_name PhotoSpectator` with a `const PhotoSpectator := preload(...)`.
# Inside selftest(), load via `load("res://scripts/photo_spectator.gd")` with untyped vars.

const FED_KIND := 30078
const FED_DOMAIN_TAG := "argutara-photo-spectator"
const FED_TOPIC_TAG := "argutus-fed"
const SCHEMA_VERSION := 1
const MAX_APPLIED_IDS := 8192
const MAX_KEYFRAMES := 128
const MAX_MARKERS := 256
const DROP_KEY_ACTION := "G"

const FOV_MIN := 20.0
const FOV_MAX := 110.0
const FOV_DEFAULT := 70.0
const EXPOSURE_MIN := -3.0
const EXPOSURE_MAX := 3.0

const CAMERA_MODES := ["play", "photo_free", "spectator_follow", "path_preview"]
const INTERPOLATION_MODES := ["linear", "catmull_rom"]

const ALLOWED_TRANSITIONS := {
	"play": ["photo_free", "spectator_follow", "path_preview"],
	"photo_free": ["play", "path_preview", "spectator_follow"],
	"spectator_follow": ["play", "photo_free", "path_preview"],
	"path_preview": ["play", "photo_free", "spectator_follow"]
}

const FILTER_PRESETS := {
	"natural_hearth": {
		"id": "natural_hearth",
		"name": "Natural Hearth",
		"exposure_ev": 0.0,
		"contrast": 1.0,
		"saturation": 1.0,
		"tint": [1.0, 1.0, 1.0, 0.0],
		"vignette": 0.08,
		"grain": 0.0,
		"bloom": 0.12,
		"chromatic_aberration": 0.0,
		"dof_enabled": false,
		"dof_focus_dist": 12.0,
		"dof_aperture": 5.6
	},
	"ashen_chronicle": {
		"id": "ashen_chronicle",
		"name": "Ashen Chronicle",
		"exposure_ev": -0.25,
		"contrast": 1.18,
		"saturation": 0.58,
		"tint": [0.92, 0.90, 0.86, 0.14],
		"vignette": 0.34,
		"grain": 0.18,
		"bloom": 0.08,
		"chromatic_aberration": 0.02,
		"dof_enabled": true,
		"dof_focus_dist": 10.0,
		"dof_aperture": 2.8
	},
	"iron_dusk": {
		"id": "iron_dusk",
		"name": "Iron Dusk",
		"exposure_ev": -0.4,
		"contrast": 1.24,
		"saturation": 0.72,
		"tint": [0.78, 0.82, 0.94, 0.18],
		"vignette": 0.38,
		"grain": 0.10,
		"bloom": 0.16,
		"chromatic_aberration": 0.01,
		"dof_enabled": true,
		"dof_focus_dist": 14.0,
		"dof_aperture": 4.0
	},
	"moonlit_vellum": {
		"id": "moonlit_vellum",
		"name": "Moonlit Vellum",
		"exposure_ev": 0.15,
		"contrast": 1.08,
		"saturation": 0.45,
		"tint": [0.80, 0.88, 1.0, 0.22],
		"vignette": 0.26,
		"grain": 0.14,
		"bloom": 0.22,
		"chromatic_aberration": 0.0,
		"dof_enabled": true,
		"dof_focus_dist": 16.0,
		"dof_aperture": 3.5
	},
	"crimson_eclipse": {
		"id": "crimson_eclipse",
		"name": "Crimson Eclipse",
		"exposure_ev": -0.55,
		"contrast": 1.30,
		"saturation": 0.85,
		"tint": [0.96, 0.56, 0.52, 0.24],
		"vignette": 0.46,
		"grain": 0.20,
		"bloom": 0.28,
		"chromatic_aberration": 0.04,
		"dof_enabled": true,
		"dof_focus_dist": 9.0,
		"dof_aperture": 2.0
	},
	"gilded_sepia": {
		"id": "gilded_sepia",
		"name": "Gilded Sepia",
		"exposure_ev": 0.05,
		"contrast": 1.12,
		"saturation": 0.38,
		"tint": [0.98, 0.84, 0.62, 0.28],
		"vignette": 0.32,
		"grain": 0.22,
		"bloom": 0.14,
		"chromatic_aberration": 0.0,
		"dof_enabled": false,
		"dof_focus_dist": 12.0,
		"dof_aperture": 5.6
	},
	"frost_vigil": {
		"id": "frost_vigil",
		"name": "Frost Vigil",
		"exposure_ev": 0.3,
		"contrast": 1.06,
		"saturation": 0.65,
		"tint": [0.84, 0.94, 1.0, 0.20],
		"vignette": 0.20,
		"grain": 0.06,
		"bloom": 0.26,
		"chromatic_aberration": 0.01,
		"dof_enabled": true,
		"dof_focus_dist": 20.0,
		"dof_aperture": 4.5
	}
}

var instance_id: String = "local"
var node_id: String = "node-local"
var director_enabled: bool = false
var seq_counter: int = 0
var last_event_id: String = ""

var camera_mode: String = "play"
var follow_target_id: String = ""
var interpolation_mode: String = "catmull_rom"
var active_filter_id: String = "natural_hearth"
var filter_overrides: Dictionary = {}
var hud_hidden: bool = false

# Array of {id, t, position: [x, y, z], rotation: [pitch, yaw, roll], fov}
var keyframes: Array = []
# Array of {id, ts, label, category, actor_npub, camera_mode, position, rotation, fov}
var markers: Array = []
var active_marker_id: String = ""

# Applied federation event ids (FIFO-capped at MAX_APPLIED_IDS)
var applied_ids: Dictionary = {}
var applied_order: Array = []
# LWW cursor per marker stream key -> {seq, ts, node_id, id}
var lww_index: Dictionary = {}
var _id_counter: int = 0


func _init(p_instance_id: String = "local", p_node_id: String = "node-local") -> void:
	instance_id = p_instance_id
	node_id = p_node_id
	director_enabled = false


static func get_filter_ids() -> Array:
	var ids: Array = FILTER_PRESETS.keys()
	ids.sort()
	return ids


static func get_filter_preset(filter_id: String) -> Dictionary:
	if FILTER_PRESETS.has(filter_id):
		return FILTER_PRESETS[filter_id].duplicate(true)
	return {}


func _next_id(prefix: String) -> String:
	_id_counter += 1
	return "%s_%d_%d" % [prefix, seq_counter, _id_counter]


# Camera mode state machine
func set_camera_mode(next_mode: String, target_id: String = "") -> Dictionary:
	if not CAMERA_MODES.has(next_mode):
		return {"ok": false, "error": "invalid_mode", "mode": next_mode}
	if next_mode == camera_mode:
		if next_mode == "spectator_follow" and target_id != "":
			follow_target_id = target_id
		return {"ok": true, "mode": camera_mode, "unchanged": true, "follow_target_id": follow_target_id}
	var allowed: Array = ALLOWED_TRANSITIONS.get(camera_mode, [])
	if not allowed.has(next_mode):
		return {"ok": false, "error": "transition_denied", "from": camera_mode, "to": next_mode}
	if next_mode == "spectator_follow":
		if target_id == "" and follow_target_id == "":
			return {"ok": false, "error": "missing_follow_target"}
		if target_id != "":
			follow_target_id = target_id
	var prev_mode = camera_mode
	camera_mode = next_mode
	if next_mode == "play":
		hud_hidden = false
	return {
		"ok": true,
		"prev_mode": prev_mode,
		"mode": camera_mode,
		"follow_target_id": follow_target_id,
		"director_enabled": director_enabled
	}


func set_interpolation_mode(mode: String) -> Dictionary:
	if not INTERPOLATION_MODES.has(mode):
		return {"ok": false, "error": "invalid_interpolation", "mode": mode}
	interpolation_mode = mode
	return {"ok": true, "interpolation": interpolation_mode}


func set_filter(filter_id: String, overrides: Dictionary = {}) -> Dictionary:
	if not FILTER_PRESETS.has(filter_id):
		return {"ok": false, "error": "unknown_filter", "filter_id": filter_id}
	active_filter_id = filter_id
	filter_overrides = {}
	if overrides.has("exposure_ev"):
		filter_overrides["exposure_ev"] = clampf(float(overrides["exposure_ev"]), EXPOSURE_MIN, EXPOSURE_MAX)
	if overrides.has("contrast"):
		filter_overrides["contrast"] = clampf(float(overrides["contrast"]), 0.5, 2.0)
	if overrides.has("saturation"):
		filter_overrides["saturation"] = clampf(float(overrides["saturation"]), 0.0, 2.0)
	if overrides.has("vignette"):
		filter_overrides["vignette"] = clampf(float(overrides["vignette"]), 0.0, 1.0)
	if overrides.has("grain"):
		filter_overrides["grain"] = clampf(float(overrides["grain"]), 0.0, 1.0)
	if overrides.has("dof_enabled"):
		filter_overrides["dof_enabled"] = bool(overrides["dof_enabled"])
	if overrides.has("dof_focus_dist"):
		filter_overrides["dof_focus_dist"] = clampf(float(overrides["dof_focus_dist"]), 0.5, 250.0)
	if overrides.has("dof_aperture"):
		filter_overrides["dof_aperture"] = clampf(float(overrides["dof_aperture"]), 1.2, 22.0)
	return {"ok": true, "filter": get_active_filter_spec()}


func get_active_filter_spec() -> Dictionary:
	var base: Dictionary = FILTER_PRESETS.get(active_filter_id, FILTER_PRESETS["natural_hearth"]).duplicate(true)
	for k in filter_overrides.keys():
		base[k] = filter_overrides[k]
	return base


# Keyframe path API (sorted by t ascending)
func _sort_keyframes() -> void:
	keyframes.sort_custom(func(a, b): return float(a["t"]) < float(b["t"]))


func _vec3_to_arr(v) -> Array:
	if v is Array and v.size() >= 3:
		return [float(v[0]), float(v[1]), float(v[2])]
	if v is Vector3:
		return [v.x, v.y, v.z]
	return [0.0, 0.0, 0.0]


func add_keyframe(t: float, position, rotation, fov: float = FOV_DEFAULT, custom_id: String = "") -> Dictionary:
	if keyframes.size() >= MAX_KEYFRAMES:
		return {"ok": false, "error": "max_keyframes_reached", "max": MAX_KEYFRAMES}
	var kf_id = custom_id if custom_id != "" else _next_id("kf")
	var kf = {
		"id": kf_id,
		"t": maxf(0.0, t),
		"position": _vec3_to_arr(position),
		"rotation": _vec3_to_arr(rotation),
		"fov": clampf(fov, FOV_MIN, FOV_MAX)
	}
	keyframes.append(kf)
	_sort_keyframes()
	return {"ok": true, "keyframe": kf.duplicate(true), "count": keyframes.size()}


func remove_keyframe(kf_id: String) -> Dictionary:
	for i in range(keyframes.size()):
		if str(keyframes[i].get("id", "")) == kf_id:
			var removed: Dictionary = keyframes[i].duplicate(true)
			keyframes.remove_at(i)
			return {"ok": true, "removed": removed, "count": keyframes.size()}
	return {"ok": false, "error": "keyframe_not_found", "id": kf_id}


func clear_keyframes() -> void:
	keyframes = []


func list_keyframes() -> Array:
	var out: Array = []
	for kf in keyframes:
		out.append(kf.duplicate(true))
	return out


func get_path_duration() -> float:
	if keyframes.size() < 2:
		return 0.0
	return float(keyframes[keyframes.size() - 1]["t"]) - float(keyframes[0]["t"])


# Pure math interpolation helpers
static func _lerp_angle_deg(a: float, b: float, u: float) -> float:
	var diff = fmod(b - a + 540.0, 360.0) - 180.0
	return a + diff * u


static func _catmull_rom_scalar(p0: float, p1: float, p2: float, p3: float, u: float) -> float:
	var u2 = u * u
	var u3 = u2 * u
	return 0.5 * (
		(2.0 * p1)
		+ (-p0 + p2) * u
		+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * u2
		+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * u3
	)


static func _catmull_rom_vec3(a: Array, b: Array, c: Array, d: Array, u: float) -> Array:
	return [
		_catmull_rom_scalar(float(a[0]), float(b[0]), float(c[0]), float(d[0]), u),
		_catmull_rom_scalar(float(a[1]), float(b[1]), float(c[1]), float(d[1]), u),
		_catmull_rom_scalar(float(a[2]), float(b[2]), float(c[2]), float(d[2]), u)
	]


static func _lerp_vec3(a: Array, b: Array, u: float) -> Array:
	return [
		float(a[0]) + (float(b[0]) - float(a[0])) * u,
		float(a[1]) + (float(b[1]) - float(a[1])) * u,
		float(a[2]) + (float(b[2]) - float(a[2])) * u
	]


func sample_camera_at(t: float, override_interp: String = "") -> Dictionary:
	var interp = override_interp if override_interp != "" else interpolation_mode
	if not INTERPOLATION_MODES.has(interp):
		interp = "linear"
	if keyframes.is_empty():
		return {
			"ok": false,
			"error": "no_keyframes",
			"position": [0.0, 0.0, 0.0],
			"rotation": [0.0, 0.0, 0.0],
			"fov": FOV_DEFAULT,
			"t": t,
			"interpolation": interp
		}
	if keyframes.size() == 1 or t <= float(keyframes[0]["t"]):
		var first: Dictionary = keyframes[0]
		return {
			"ok": true,
			"position": first["position"].duplicate(),
			"rotation": first["rotation"].duplicate(),
			"fov": float(first["fov"]),
			"t": float(first["t"]),
			"segment_index": 0,
			"interpolation": interp
		}
	var last_idx = keyframes.size() - 1
	if t >= float(keyframes[last_idx]["t"]):
		var last: Dictionary = keyframes[last_idx]
		return {
			"ok": true,
			"position": last["position"].duplicate(),
			"rotation": last["rotation"].duplicate(),
			"fov": float(last["fov"]),
			"t": float(last["t"]),
			"segment_index": maxi(0, last_idx - 1),
			"interpolation": interp
		}

	var seg = 0
	for i in range(last_idx):
		if t >= float(keyframes[i]["t"]) and t <= float(keyframes[i + 1]["t"]):
			seg = i
			break

	var k1: Dictionary = keyframes[seg]
	var k2: Dictionary = keyframes[seg + 1]
	var dt = maxf(0.00001, float(k2["t"]) - float(k1["t"]))
	var u = clampf((t - float(k1["t"])) / dt, 0.0, 1.0)

	var pos: Array
	var fov_val: float
	if interp == "catmull_rom" and keyframes.size() >= 3:
		var k0: Dictionary = keyframes[maxi(0, seg - 1)]
		var k3: Dictionary = keyframes[mini(last_idx, seg + 2)]
		pos = _catmull_rom_vec3(k0["position"], k1["position"], k2["position"], k3["position"], u)
		fov_val = _catmull_rom_scalar(float(k0["fov"]), float(k1["fov"]), float(k2["fov"]), float(k3["fov"]), u)
	else:
		pos = _lerp_vec3(k1["position"], k2["position"], u)
		fov_val = float(k1["fov"]) + (float(k2["fov"]) - float(k1["fov"])) * u

	# Shortest-arc angular interpolation for pitch/yaw/roll
	var r1: Array = k1["rotation"]
	var r2: Array = k2["rotation"]
	var rot = [
		_lerp_angle_deg(float(r1[0]), float(r2[0]), u),
		_lerp_angle_deg(float(r1[1]), float(r2[1]), u),
		_lerp_angle_deg(float(r1[2]), float(r2[2]), u)
	]

	return {
		"ok": true,
		"position": pos,
		"rotation": rot,
		"fov": clampf(fov_val, FOV_MIN, FOV_MAX),
		"t": t,
		"segment_index": seg,
		"interpolation": interp
	}


# Replay marker recorder
func _sort_markers() -> void:
	markers.sort_custom(func(a, b): return float(a["ts"]) < float(b["ts"]))


func add_marker(ts: float, label: String, actor_npub: String = "", category: String = "moment", camera_snap: Dictionary = {}, custom_id: String = "") -> Dictionary:
	var trimmed = label.strip_edges()
	if trimmed == "":
		return {"ok": false, "error": "empty_label"}
	if markers.size() >= MAX_MARKERS:
		return {"ok": false, "error": "max_markers_reached", "max": MAX_MARKERS}
	var m_id = custom_id if custom_id != "" else _next_id("mrk")
	var rec = {
		"id": m_id,
		"ts": maxf(0.0, ts),
		"label": trimmed.substr(0, 64),
		"category": category.strip_edges() if category.strip_edges() != "" else "moment",
		"actor_npub": actor_npub,
		"camera_mode": str(camera_snap.get("camera_mode", camera_mode)),
		"position": _vec3_to_arr(camera_snap.get("position", [0.0, 0.0, 0.0])),
		"rotation": _vec3_to_arr(camera_snap.get("rotation", [0.0, 0.0, 0.0])),
		"fov": clampf(float(camera_snap.get("fov", FOV_DEFAULT)), FOV_MIN, FOV_MAX)
	}
	markers.append(rec)
	_sort_markers()
	active_marker_id = m_id
	return {"ok": true, "marker": rec.duplicate(true), "count": markers.size()}


func remove_marker(marker_id: String) -> Dictionary:
	for i in range(markers.size()):
		if str(markers[i].get("id", "")) == marker_id:
			var removed: Dictionary = markers[i].duplicate(true)
			markers.remove_at(i)
			if active_marker_id == marker_id:
				active_marker_id = ""
			return {"ok": true, "removed": removed, "count": markers.size()}
	return {"ok": false, "error": "marker_not_found", "id": marker_id}


func list_markers(category_filter: String = "") -> Array:
	var out: Array = []
	for m in markers:
		if category_filter == "" or str(m.get("category", "")) == category_filter:
			out.append(m.duplicate(true))
	return out


func seek_marker(marker_id: String) -> Dictionary:
	for m in markers:
		if str(m.get("id", "")) == marker_id:
			active_marker_id = marker_id
			return {"ok": true, "marker": m.duplicate(true), "seek_ts": float(m["ts"])}
	return {"ok": false, "error": "marker_not_found", "id": marker_id}


func get_controls_hints() -> Dictionary:
	return {
		"drop_key_preserved": DROP_KEY_ACTION,
		"director_default_off": true,
		"kbm": {
			"toggle_photo_mode": "P",
			"toggle_spectator": "O",
			"move_free_cam": "WASD",
			"elevate_descend": "E / Q",
			"add_keyframe": "K",
			"preview_path": "Enter",
			"add_marker": "M",
			"toggle_hud": "F1",
			"cycle_filter": "Tab",
			"drop_item_play": DROP_KEY_ACTION
		},
		"controller": {
			"toggle_photo_mode": "Share / View + LB",
			"toggle_spectator": "Share / View + RB",
			"move_free_cam": "Left Stick / Right Stick",
			"elevate_descend": "RT / LT",
			"add_keyframe": "North (Y/Triangle)",
			"preview_path": "Start / Menu",
			"add_marker": "D-Pad Down",
			"toggle_hud": "R3",
			"cycle_filter": "D-Pad Right",
			"drop_item_play": "B/Circle (Hold) / G-parity"
		},
		"touch": {
			"toggle_photo_mode": "Camera Icon",
			"move_free_cam": "Dual Virtual Pads",
			"add_keyframe": "Keyframe Pin",
			"add_marker": "Bookmark Pin",
			"toggle_hud": "Eye Icon"
		},
		"vr": {
			"toggle_photo_mode": "Left Y Hold",
			"move_free_cam": "Smooth Locomotion",
			"add_marker": "Right Grip Double-Tap",
			"drop_item_play": "Right B (G)"
		}
	}


# Federation sync-serializable replay markers event (kind: 30078, LWW seq > ts > node_id > id)
func _record_applied_id(event_id: String) -> void:
	if applied_ids.has(event_id):
		return
	applied_ids[event_id] = true
	applied_order.append(event_id)
	while applied_order.size() > MAX_APPLIED_IDS:
		var oldest: String = str(applied_order.pop_front())
		applied_ids.erase(oldest)


func _compare_lww(a: Dictionary, b: Dictionary) -> int:
	var a_seq = int(a.get("seq", 0))
	var b_seq = int(b.get("seq", 0))
	if a_seq != b_seq:
		return 1 if a_seq > b_seq else -1
	var a_ts = float(a.get("ts", 0.0))
	var b_ts = float(b.get("ts", 0.0))
	if a_ts != b_ts:
		return 1 if a_ts > b_ts else -1
	var a_node = str(a.get("node_id", ""))
	var b_node = str(b.get("node_id", ""))
	if a_node != b_node:
		return 1 if a_node > b_node else -1
	var a_id = str(a.get("id", ""))
	var b_id = str(b.get("id", ""))
	if a_id != b_id:
		return 1 if a_id > b_id else -1
	return 0


func export_replay_markers_event(actor_npub: String, stream_id: String = "default", now_ts: float = 0.0) -> Dictionary:
	seq_counter += 1
	var prev_id = last_event_id
	var event_id = "ev_ps_%s_%d" % [node_id, seq_counter]
	var idempotency_key = "%s:%s:%s:%d" % [FED_DOMAIN_TAG, node_id, stream_id, seq_counter]
	last_event_id = event_id
	var payload = {
		"seq": seq_counter,
		"instance": instance_id,
		"ts": now_ts,
		"type": "replay_markers.sync",
		"prev": prev_id,
		"data": {
			"stream_id": stream_id,
			"markers": list_markers(),
			"active_filter_id": active_filter_id,
			"interpolation_mode": interpolation_mode
		}
	}
	var event = {
		"id": event_id,
		"kind": FED_KIND,
		"tags": [
			["d", FED_DOMAIN_TAG],
			["t", FED_TOPIC_TAG],
			["node", node_id],
			["idempotency-key", idempotency_key],
			["actor-npub", actor_npub]
		],
		"content": JSON.stringify(payload),
		"payload": payload,
		"idempotency-key": idempotency_key,
		"actor-npub": actor_npub
	}
	_record_applied_id(event_id)
	lww_index[stream_id] = {
		"seq": seq_counter,
		"ts": now_ts,
		"node_id": node_id,
		"id": event_id
	}
	return event


func _extract_tag(tags: Array, key: String) -> String:
	for entry in tags:
		if entry is Array and entry.size() >= 2 and str(entry[0]) == key:
			return str(entry[1])
	return ""


func import_replay_markers_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", 0)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	if _extract_tag(tags, "d") != FED_DOMAIN_TAG:
		return {"ok": false, "error": "invalid_domain_tag"}
	if _extract_tag(tags, "t") != FED_TOPIC_TAG:
		return {"ok": false, "error": "invalid_topic_tag"}
	var ev_node = _extract_tag(tags, "node")
	var ev_id = str(event.get("id", ""))
	if ev_id == "":
		return {"ok": false, "error": "missing_event_id"}
	if applied_ids.has(ev_id):
		return {"ok": true, "applied": false, "reason": "duplicate_id"}
	var idem = _extract_tag(tags, "idempotency-key")
	if idem == "":
		idem = str(event.get("idempotency-key", ""))
	if idem == "":
		return {"ok": false, "error": "missing_idempotency_key"}

	var payload: Dictionary = {}
	if event.has("payload") and event["payload"] is Dictionary:
		payload = event["payload"]
	elif event.has("content") and event["content"] is String:
		var parsed = JSON.parse_string(str(event["content"]))
		if parsed is Dictionary:
			payload = parsed
	if payload.is_empty():
		return {"ok": false, "error": "invalid_payload"}

	var data: Dictionary = payload.get("data", {})
	var stream_id = str(data.get("stream_id", "default"))
	var incoming_cursor = {
		"seq": int(payload.get("seq", 0)),
		"ts": float(payload.get("ts", 0.0)),
		"node_id": ev_node,
		"id": ev_id
	}
	if lww_index.has(stream_id):
		var cmp = _compare_lww(incoming_cursor, lww_index[stream_id])
		if cmp <= 0:
			_record_applied_id(ev_id)
			return {"ok": true, "applied": false, "reason": "lww_stale"}

	var raw_markers: Array = data.get("markers", [])
	markers = []
	for rm in raw_markers:
		if rm is Dictionary and str(rm.get("id", "")) != "":
			markers.append(rm.duplicate(true))
			if markers.size() >= MAX_MARKERS:
				break
	_sort_markers()
	var fid = str(data.get("active_filter_id", active_filter_id))
	if FILTER_PRESETS.has(fid):
		active_filter_id = fid
	var imode = str(data.get("interpolation_mode", interpolation_mode))
	if INTERPOLATION_MODES.has(imode):
		interpolation_mode = imode
	lww_index[stream_id] = incoming_cursor
	_record_applied_id(ev_id)
	return {"ok": true, "applied": true, "stream_id": stream_id, "marker_count": markers.size()}


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"instance_id": instance_id,
		"node_id": node_id,
		"director_enabled": director_enabled,
		"seq_counter": seq_counter,
		"last_event_id": last_event_id,
		"_id_counter": _id_counter,
		"camera_mode": camera_mode,
		"follow_target_id": follow_target_id,
		"interpolation_mode": interpolation_mode,
		"active_filter_id": active_filter_id,
		"filter_overrides": filter_overrides.duplicate(true),
		"hud_hidden": hud_hidden,
		"keyframes": list_keyframes(),
		"markers": list_markers(),
		"active_marker_id": active_marker_id,
		"applied_order": applied_order.duplicate(),
		"lww_index": lww_index.duplicate(true)
	}


func from_dict(data: Dictionary) -> void:
	instance_id = str(data.get("instance_id", "local"))
	node_id = str(data.get("node_id", "node-local"))
	director_enabled = bool(data.get("director_enabled", false))
	seq_counter = int(data.get("seq_counter", 0))
	last_event_id = str(data.get("last_event_id", ""))
	_id_counter = int(data.get("_id_counter", 0))
	var cm = str(data.get("camera_mode", "play"))
	camera_mode = cm if CAMERA_MODES.has(cm) else "play"
	follow_target_id = str(data.get("follow_target_id", ""))
	var im = str(data.get("interpolation_mode", "catmull_rom"))
	interpolation_mode = im if INTERPOLATION_MODES.has(im) else "catmull_rom"
	var fid = str(data.get("active_filter_id", "natural_hearth"))
	active_filter_id = fid if FILTER_PRESETS.has(fid) else "natural_hearth"
	filter_overrides = data.get("filter_overrides", {}).duplicate(true)
	hud_hidden = bool(data.get("hud_hidden", false))
	keyframes = data.get("keyframes", []).duplicate(true)
	_sort_keyframes()
	markers = data.get("markers", []).duplicate(true)
	_sort_markers()
	active_marker_id = str(data.get("active_marker_id", ""))
	applied_order = data.get("applied_order", []).duplicate()
	applied_ids = {}
	for eid in applied_order:
		applied_ids[str(eid)] = true
	lww_index = data.get("lww_index", {}).duplicate(true)


static func selftest() -> Array:
	var checks: Array = []
	var _script = load("res://scripts/photo_spectator.gd")
	var ps = _script.new("test-inst", "node-a")
	checks.append({"name": "director_default_off", "ok": not ps.director_enabled})

	# Mode state machine
	var m_bad = ps.set_camera_mode("spectator_follow", "")
	var m_ok = ps.set_camera_mode("photo_free")
	var m_fol = ps.set_camera_mode("spectator_follow", "npub1target")
	var m_play = ps.set_camera_mode("play")
	checks.append({
		"name": "camera_mode_state_machine",
		"ok": (not bool(m_bad.get("ok", true))) and bool(m_ok.get("ok", false)) and bool(m_fol.get("ok", false)) and bool(m_play.get("ok", false))
	})

	# Keyframes + linear and spline sampling
	var k1 = ps.add_keyframe(0.0, [0.0, 2.0, 0.0], [0.0, 0.0, 0.0], 70.0, "kf1")
	var k2 = ps.add_keyframe(2.0, [10.0, 4.0, 0.0], [0.0, 90.0, 0.0], 50.0, "kf2")
	var k3 = ps.add_keyframe(4.0, [20.0, 2.0, 10.0], [0.0, 180.0, 0.0], 65.0, "kf3")
	var s_lin = ps.sample_camera_at(1.0, "linear")
	var s_spl = ps.sample_camera_at(1.0, "catmull_rom")
	var lin_pos = s_lin.get("position", [0.0, 0.0, 0.0])
	checks.append({
		"name": "keyframe_sampling_pure_math",
		"ok": bool(k1.get("ok", false)) and bool(k2.get("ok", false)) and bool(k3.get("ok", false)) and absf(float(lin_pos[0]) - 5.0) < 0.01 and absf(float(s_lin.get("fov", 0.0)) - 60.0) < 0.01 and bool(s_spl.get("ok", false))
	})

	var rm_kf = ps.remove_keyframe("kf2")
	checks.append({"name": "remove_keyframe", "ok": bool(rm_kf.get("ok", false)) and ps.list_keyframes().size() == 2})

	# Filter presets & clamped overrides
	var f_set = ps.set_filter("ashen_chronicle", {"exposure_ev": 9.0, "vignette": 0.5})
	var f_spec = f_set.get("filter", {})
	checks.append({
		"name": "filter_preset_and_clamp",
		"ok": bool(f_set.get("ok", false)) and float(f_spec.get("exposure_ev", 0.0)) == 3.0 and ps.get_filter_ids().size() >= 6
	})

	# Replay markers
	var mk1 = ps.add_marker(12.5, "Gatehouse Torchlight", "npub1cam", "vista", {"position": [1, 2, 3], "rotation": [0, 45, 0], "fov": 55.0}, "mrk1")
	var mk2 = ps.add_marker(4.0, "Courtyard Dawn", "npub1cam", "opening", {}, "mrk2")
	var listed = ps.list_markers()
	var sought = ps.seek_marker("mrk1")
	checks.append({
		"name": "replay_markers_sort_and_seek",
		"ok": bool(mk1.get("ok", false)) and bool(mk2.get("ok", false)) and listed.size() == 2 and str(listed[0].get("id", "")) == "mrk2" and absf(float(sought.get("seek_ts", 0.0)) - 12.5) < 0.01
	})

	# Federation export/import + dedupe
	var ev = ps.export_replay_markers_event("npub1cam", "session-1", 50.0)
	var ps2 = _script.new("test-inst", "node-b")
	var imp1 = ps2.import_replay_markers_event(ev)
	var imp_dup = ps2.import_replay_markers_event(ev)
	checks.append({
		"name": "fed_replay_markers_dedupe",
		"ok": int(ev.get("kind", 0)) == 30078 and bool(imp1.get("applied", false)) and (not bool(imp_dup.get("applied", true)))
	})

	# Round-trip serialization + controls parity
	var snap = ps.to_dict()
	var ps3 = _script.new("test-inst", "node-c")
	ps3.from_dict(snap)
	var hints = ps3.get_controls_hints()
	checks.append({
		"name": "serialization_and_controls_parity",
		"ok": ps3.list_markers().size() == 2 and str(hints.get("drop_key_preserved", "")) == "G"
	})

	var failures: Array = []
	for r in checks:
		if r is Dictionary and not bool(r.get("pass", r.get("ok", false))):
			failures.append("photo_spectator: " + str(r.get("name", "?")))
		elif r is String:
			failures.append(r)
	return failures
