class_name ChiselingBlueprints
extends RefCounted
## Micro-voxel chiseling copy/paste blueprints & material accounting (Round 8, Lane 2):
## standalone, main.gd-free module on contrib/gemini/chiseling-blueprints.
##
## Features:
## - Bounded dimensions (MAX_DIM := 32 per axis).
## - Sparse palette + RLE-ready sub-voxel storage.
## - Lossless rotation (0 / 90 / 180 / 270 deg around Y) & X-axis mirror.
## - Exact material accounting (material_bill, check_inventory, shortfall report).
## - Zero burned/lost materials on cancel/undo (pure read-only checks).
## - Federation sync-serializable (kind 30078, d=argutara-blueprints, MAX_APPLIED_IDS := 8192).
## - Director auto-run default OFF (director_enabled := false).
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

const SAVE_VERSION := 1
const KIND_APP_DATA := 30078
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false
const DOMAIN := "blueprints"

const MAX_DIM := 32
const STATUS_APPLIED := "applied"
const STATUS_DUPLICATE := "duplicate"
const STATUS_STALE := "stale"
const STATUS_INVALID := "invalid"

var node_id: String = "argutara"
var node_pubkey: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Blueprints keyed by bp_id -> {id, name, author_npub, size: Vector3i, palette: Array[String], voxels: Array[[x,y,z,pal_idx]]}
var blueprints: Dictionary = {}

var _applied_order: Array = []
var _applied_set: Dictionary = {}
var _event_seq: int = 1
var _last_version: Dictionary = {}
var _next_id: int = 1


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

static func _compare_version(a: Dictionary, b: Dictionary) -> int:
	var seq_a = int(a.get("seq", -1))
	var seq_b = int(b.get("seq", -1))
	if seq_a != seq_b:
		return 1 if seq_a > seq_b else -1
	var ts_a = int(a.get("ts", -1))
	var ts_b = int(b.get("ts", -1))
	if ts_a != ts_b:
		return 1 if ts_a > ts_b else -1
	var node_a = str(a.get("node_id", ""))
	var node_b = str(b.get("node_id", ""))
	if node_a != node_b:
		return 1 if node_a > node_b else -1
	var id_a = str(a.get("id", ""))
	var id_b = str(b.get("id", ""))
	if id_a != id_b:
		return 1 if id_a > id_b else -1
	return 0


func has_applied(event_id: String) -> bool:
	return _applied_set.has(event_id)


func _record_applied(event_id: String) -> void:
	if event_id.is_empty() or _applied_set.has(event_id):
		return
	_applied_set[event_id] = true
	_applied_order.append(event_id)
	while _applied_order.size() > MAX_APPLIED_IDS:
		var oldest = str(_applied_order.pop_front())
		_applied_set.erase(oldest)


# ---------------------------------------------------------------------------
# Blueprint creation, validation, transform & material accounting
# ---------------------------------------------------------------------------

static func validate_blueprint(bp: Dictionary) -> Dictionary:
	var errors: Array = []
	var sz_v: Variant = bp.get("size", Vector3i.ZERO)
	if not (sz_v is Vector3i):
		errors.append("bad_size_type")
		return {"ok": false, "errors": errors}
	var sz: Vector3i = sz_v
	if sz.x <= 0 or sz.y <= 0 or sz.z <= 0 or sz.x > MAX_DIM or sz.y > MAX_DIM or sz.z > MAX_DIM:
		errors.append("size_out_of_bounds")
	var pal: Array = bp.get("palette", [])
	if pal.is_empty():
		errors.append("empty_palette")
	for v in bp.get("voxels", []):
		if not (v is Array) or (v as Array).size() != 4:
			errors.append("bad_voxel_entry")
			continue
		var va: Array = v
		var x = int(va[0])
		var y = int(va[1])
		var z = int(va[2])
		var p = int(va[3])
		if x < 0 or x >= sz.x or y < 0 or y >= sz.y or z < 0 or z >= sz.z:
			errors.append("voxel_out_of_bounds")
		if p < 0 or p >= pal.size():
			errors.append("bad_palette_index")
	return {"ok": errors.is_empty(), "errors": errors}


func save_blueprint(name: String, author_npub: String, size: Vector3i, palette: Array, voxels: Array, opts: Dictionary = {}) -> Dictionary:
	var bid = str(opts.get("id", "bp:%d" % _next_id))
	_next_id += 1
	var bp = {
		"id": bid,
		"name": name.strip_edges(),
		"author_npub": author_npub.strip_edges(),
		"size": size,
		"palette": palette.duplicate(),
		"voxels": voxels.duplicate(true),
	}
	var check = validate_blueprint(bp)
	if not bool(check["ok"]):
		return {"ok": false, "errors": check["errors"]}
	blueprints[bid] = bp
	return {"ok": true, "blueprint": bp.duplicate(true)}


static func transform_blueprint(bp: Dictionary, rot_deg: int = 0, mirror_x: bool = false) -> Dictionary:
	var steps = posmod(int(rot_deg / 90), 4)
	var sz: Vector3i = bp["size"]
	var nx = sz.x
	var ny = sz.y
	var nz = sz.z
	var out_voxels: Array = []
	for v in bp["voxels"]:
		var x = int(v[0])
		var y = int(v[1])
		var z = int(v[2])
		var p = int(v[3])
		if mirror_x:
			x = (sz.x - 1) - x
		var cur_x = sz.x
		var cur_z = sz.z
		for _s in range(steps):
			var tx = (cur_z - 1) - z
			var tz = x
			x = tx
			z = tz
			var tmp = cur_x
			cur_x = cur_z
			cur_z = tmp
		out_voxels.append([x, y, z, p])
		nx = cur_x
		nz = cur_z
	var out = bp.duplicate(true)
	out["size"] = Vector3i(nx, ny, nz)
	out["voxels"] = out_voxels
	return out


static func material_bill(bp: Dictionary) -> Dictionary:
	var pal: Array = bp.get("palette", [])
	var counts = {}
	for v in bp.get("voxels", []):
		var p = int(v[3])
		if p >= 0 and p < pal.size():
			var mat = str(pal[p])
			counts[mat] = int(counts.get(mat, 0)) + 1
	return counts


static func check_inventory(bp: Dictionary, inventory: Dictionary) -> Dictionary:
	var bill = material_bill(bp)
	var shortfall = {}
	for mat in bill.keys():
		var need = int(bill[mat])
		var have = int(inventory.get(mat, 0))
		if have < need:
			shortfall[mat] = need - have
	return {"ok": shortfall.is_empty(), "bill": bill, "shortfall": shortfall}


# ---------------------------------------------------------------------------
# Federation export / import (kind 30078, LWW conflict resolution)
# ---------------------------------------------------------------------------

func export_blueprint_event(opts: Dictionary = {}) -> Dictionary:
	var seq = int(opts.get("seq", _event_seq))
	if seq >= _event_seq:
		_event_seq = seq + 1
	var ts_ms = int(opts.get("ts", 0))
	var inst = str(opts.get("node_id", node_id))
	var actor = str(opts.get("actor_npub", node_pubkey))
	var prev_id = str(opts.get("prev", str(_last_version.get("id", ""))))
	var idem = str(opts.get("idempotency_key", "%s:%s:%d:%d" % [inst, DOMAIN, seq, ts_ms]))
	var inner = {
		"seq": seq,
		"instance": inst,
		"ts": ts_ms,
		"type": "BLUEPRINTS_SYNC",
		"prev": prev_id,
		"data": {
			"domain": DOMAIN,
			"idempotency-key": idem,
			"actor-npub": actor,
			"payload": to_dict(),
		},
	}
	var content_json = JSON.stringify(inner)
	var eid = ("%s\n%d\n%s\n%d\n%s\n%s" % [DOMAIN, seq, inst, ts_ms, prev_id, content_json]).sha256_text()
	return {
		"id": eid,
		"pubkey": actor,
		"kind": KIND_APP_DATA,
		"created_at": int(ts_ms / 1000) if ts_ms > 0 else 0,
		"tags": [["d", "argutara-" + DOMAIN], ["t", "argutus-fed"], ["node", inst]],
		"content": content_json,
		"sig": str(opts.get("sig", "")),
	}


func import_blueprint_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != KIND_APP_DATA:
		return {"ok": false, "status": STATUS_INVALID, "reason": "wrong_kind"}
	var eid = str(event.get("id", "")).strip_edges()
	if eid.is_empty():
		return {"ok": false, "status": STATUS_INVALID, "reason": "missing_id"}
	if has_applied(eid):
		return {"ok": false, "status": STATUS_DUPLICATE, "event_id": eid}
	var parsed: Variant = JSON.parse_string(str(event.get("content", "")))
	if not (parsed is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_content_json"}
	var inner: Dictionary = parsed
	var data: Dictionary = inner.get("data", {})
	if str(data.get("domain", "")) != DOMAIN:
		return {"ok": false, "status": STATUS_INVALID, "reason": "wrong_domain"}
	var payload_v: Variant = data.get("payload", {})
	if not (payload_v is Dictionary):
		return {"ok": false, "status": STATUS_INVALID, "reason": "invalid_payload"}

	var candidate = {
		"seq": int(inner.get("seq", 0)),
		"ts": int(inner.get("ts", 0)),
		"node_id": str(inner.get("instance", "")),
		"id": eid,
	}
	if not _last_version.is_empty() and _compare_version(candidate, _last_version) <= 0:
		_record_applied(eid)
		return {"ok": false, "status": STATUS_STALE, "event_id": eid}
	var res = from_dict(payload_v)
	if not bool(res.get("ok", false)):
		return {"ok": false, "status": STATUS_INVALID, "reason": str(res.get("reason", "restore_failed"))}
	_last_version = candidate
	_record_applied(eid)
	return {"ok": true, "status": STATUS_APPLIED, "event_id": eid}


func to_dict() -> Dictionary:
	var bp_out = {}
	for bid in blueprints.keys():
		var b: Dictionary = blueprints[bid]
		var sz: Vector3i = b["size"]
		var bc = b.duplicate(true)
		bc["size"] = [sz.x, sz.y, sz.z]
		bp_out[str(bid)] = bc
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"node_pubkey": node_pubkey,
		"director_enabled": director_enabled,
		"blueprints": bp_out,
		"applied_order": _applied_order.duplicate(),
		"event_seq": _event_seq,
		"next_id": _next_id,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", "argutara"))
	node_pubkey = str(data.get("node_pubkey", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	blueprints.clear()
	var bp_in: Dictionary = data.get("blueprints", {})
	for bid in bp_in.keys():
		var bc: Dictionary = (bp_in[bid] as Dictionary).duplicate(true)
		var sa: Array = bc["size"]
		bc["size"] = Vector3i(int(sa[0]), int(sa[1]), int(sa[2]))
		blueprints[str(bid)] = bc
	_applied_order.clear()
	_applied_set.clear()
	for eid in data.get("applied_order", []):
		_record_applied(str(eid))
	_event_seq = maxi(1, int(data.get("event_seq", 1)))
	_next_id = maxi(1, int(data.get("next_id", 1)))
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------------------
# Selftest — uses load() + untyped vars (NO ClassName.new() trap in 4.8!)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures = []
	var _script = load("res://scripts/chiseling_blueprints.gd")
	var cb = _script.new()
	cb.node_id = "argutara"
	_expect(failures, not cb.director_enabled, "director_enabled must default false")

	# 1. Save & validate blueprint
	var saved_bp = cb.save_blueprint("Arch", "npub1mason", Vector3i(4, 3, 2), ["stone", "iron"], [
		[0, 0, 0, 0], [3, 0, 0, 0], [0, 2, 1, 1],
	])
	_expect(failures, bool(saved_bp["ok"]), "save_blueprint failed")
	var bp = saved_bp["blueprint"]

	# 2. Rotation (90 deg x4 == identity) & mirror
	var rot = transform_blueprint(bp, 90, false)
	_expect(failures, rot["size"] == Vector3i(2, 3, 4), "90 deg rotation swaps x/z")
	var back = transform_blueprint(bp, 360, false)
	_expect(failures, back["size"] == Vector3i(4, 3, 2), "360 deg rotation preserves size")
	var mir = transform_blueprint(bp, 0, true)
	_expect(failures, int(mir["voxels"][0][0]) == 3, "mirror_x flips x=0 to x=3")

	# 3. Material accounting & shortfall report
	var bill = material_bill(bp)
	_expect(failures, int(bill["stone"]) == 2 and int(bill["iron"]) == 1, "material_bill mismatch")
	var chk_bad = check_inventory(bp, {"stone": 1, "iron": 1})
	_expect(failures, not bool(chk_bad["ok"]) and int(chk_bad["shortfall"]["stone"]) == 1, "shortfall mismatch")
	var chk_ok = check_inventory(bp, {"stone": 5, "iron": 2})
	_expect(failures, bool(chk_ok["ok"]), "sufficient inventory should pass")

	# 4. Federation export/import & JSON round-trip
	var ev = cb.export_blueprint_event({"seq": 2, "ts": 1000, "node_id": "argutara"})
	var cb2 = _script.new()
	_expect(failures, str(cb2.import_blueprint_event(ev)["status"]) == STATUS_APPLIED, "import failed")
	_expect(failures, str(cb2.import_blueprint_event(ev)["status"]) == STATUS_DUPLICATE, "duplicate must drop")
	var parsed = JSON.parse_string(JSON.stringify(cb2.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
