class_name ProtocolV2
extends RefCounted

## Binary wire protocol v2 (Lane A, v0.23.0) — chunk/entity sync codec.
##
## v1 is JSON objects with a "type" over WebSocket text frames
## (main.gd handle_message / send_message). v2 keeps the same message
## meanings but packs the hot paths — chunk data, edit batches, entity
## snapshots — into binary WebSocket frames: varint fields, a block
## palette + run-length encoding for chunk voxels, fixed-point entity
## positions, and a CRC-32 trailer so corruption is detected, never
## silently applied.
##
## Frame layout (one WebSocket binary message = one frame):
##   [version: u8 = 2][type: u8][seq: varint][payload][crc32: u32 LE]
## CRC covers every byte before it. seq is a per-sender counter the
## host owns; deltas name the seq/tick they build on so a receiver
## that missed a frame can ask for a fresh snapshot instead of
## applying a delta to the wrong base.
##
## Types: 1 hello, 2 hello_ack, 3 chunk, 4 chunk_delta,
##        5 edit_batch, 6 entity_snapshot, 7 entity_delta,
##        8 ping, 9 pong, 10 error.
## Integers: unsigned LEB128 varint; signed via zigzag. Strings:
## varint byte length + UTF-8. Chunk voxels use main.gd's index
## order idx = (y * 16 + z) * 16 + x over a 16 x height x 16 column.
##
## Negotiation / fallback: both sides send hello {min_version,
## max_version, caps} as their first frame (v2 binary, or the same
## fields as a v1 JSON {"type":"hello",...} text frame — a v1-only
## peer just ignores/answers in JSON). negotiate() picks v2 only when
## both ranges include it; otherwise the session stays on v1 JSON and
## nothing breaks. decode_any() accepts either frame kind and returns
## one unified Dictionary, so main.gd needs a single receive path.
## to_v1_messages() expands a decoded v2 frame into the exact v1
## message shapes handle_message already consumes (edit / mob_state).
##
## Live path: one ProtocolV2 instance = one peer SESSION.
##   var session := ProtocolV2.new()          # per ws peer / client
##   for frame in session.start("host"):      # on socket open
##       ProtocolV2.send_frame(socket, frame) # hello text + binary
##   var got := session.receive(socket.get_packet())
##   for frame in got["reply_frames"]: ProtocolV2.send_frame(socket, frame)
##   for msg in got["messages"]: handle_message(peer, msg)  # v1 shapes
##   ProtocolV2.send_frame(socket, session.encode_out(message))
## encode_out() sends edit/mob_state/chunk frames binary once v2 is
## negotiated and everything else (auth, chat, player_state, ...) as
## the exact v1 JSON text, so main's send_message/send_to_server can
## route through it unconditionally. A peer that never says hello is
## assumed v1 after HELLO_TIMEOUT_MSEC (check_timeout in the poll
## loop); a v1-only peer simply ignores the binary hello frame.
## The codec functions stay pure/static; decoders never crash on
## hostile input — bounds, count caps, and CRC are checked and
## reported as {ok: false, error}.
## MIT, clean-room; no third-party code or assets.

const VERSION := 2
const MIN_VERSION := 1
const MAX_VERSION := 2

const TYPE_HELLO := 1
const TYPE_HELLO_ACK := 2
const TYPE_CHUNK := 3
const TYPE_CHUNK_DELTA := 4
const TYPE_EDIT_BATCH := 5
const TYPE_ENTITY_SNAPSHOT := 6
const TYPE_ENTITY_DELTA := 7
const TYPE_PING := 8
const TYPE_PONG := 9
const TYPE_ERROR := 10
const TYPE_CHUNK_REQUEST := 11

const CAP_CHUNK := 1
const CAP_DELTA := 2
const CAP_ENTITIES := 4
const CAP_ALL := CAP_CHUNK | CAP_DELTA | CAP_ENTITIES

const CHUNK_XZ := 16
const DEFAULT_HEIGHT := 64
const MAX_HEIGHT := 256
const MAX_PACKET_BYTES := 4 * 1024 * 1024
const MAX_PALETTE := 8192
const MAX_EDITS := 65536
const MAX_ENTITIES := 4096
const MAX_KINDS := 256
const MAX_STRING_BYTES := 4096

const TYPE_NAMES := {
	TYPE_HELLO: "hello", TYPE_HELLO_ACK: "hello_ack",
	TYPE_CHUNK: "chunk_data", TYPE_CHUNK_DELTA: "chunk_delta",
	TYPE_EDIT_BATCH: "edit_batch",
	TYPE_ENTITY_SNAPSHOT: "entity_snapshot",
	TYPE_ENTITY_DELTA: "entity_delta",
	TYPE_PING: "ping", TYPE_PONG: "pong", TYPE_ERROR: "error",
	TYPE_CHUNK_REQUEST: "chunk_request",
}

const HELLO_TIMEOUT_MSEC := 3000

static var _crc_table: Array = []

# Session state (instance only; static codec above/below is stateless).
var peer_name := ""
var negotiated_version := 0 # 0 unknown, 1 v1 JSON, 2 binary
var use_binary := false
var caps := 0
var seq_out := 0
var seq_in := -1 # last binary seq accepted from the peer
var hello_sent_msec := 0
var stats: Dictionary = {"binary_in": 0, "binary_out": 0, "text_in": 0,
	"text_out": 0, "bad_frames": 0, "seq_gaps": 0, "duplicates": 0,
	"entity_snapshots_out": 0, "entity_deltas_out": 0,
	"entity_deltas_in": 0, "entity_resyncs": 0}
# Live entity-delta state. Sender: last entity set actually put on
# the wire for THIS peer + its tick, so mob_state diffs against
# what the peer has (not against a global). Receiver: the applied
# entity store + tick; a delta whose base_tick != applied tick is
# refused and answered with an entity_resync request instead of
# being applied to the wrong base. Full snapshot every
# ENTITY_SNAPSHOT_EVERY sends (and on first send / resync) bounds
# drift even if a delta is lost silently.
const ENTITY_SNAPSHOT_EVERY := 25 # 5 s at the 0.2 s mob cadence
var _ent_sent: Dictionary = {} # id -> normalized entity
var _ent_sent_tick := -1
var _ent_sends_since_snapshot := 0
var _ent_force_snapshot := true
var _ent_store: Dictionary = {} # id -> normalized entity (applied)
var _ent_store_tick := -1

# ---------------------------------------------------------------------------
# Byte writer / reader
# ---------------------------------------------------------------------------

class Writer:
	var data := PackedByteArray()

	func u8(value: int) -> void:
		data.append(value & 0xff)

	func varint(value: int) -> void:
		# Unsigned LEB128. Callers pass non-negative values only.
		var v := value
		while true:
			var byte := v & 0x7f
			v = v >> 7
			if v == 0:
				data.append(byte)
				return
			data.append(byte | 0x80)

	func zigzag(value: int) -> void:
		varint((value << 1) ^ (value >> 63))

	func string(value: String) -> void:
		var bytes := value.to_utf8_buffer()
		varint(bytes.size())
		data.append_array(bytes)

	func raw(bytes: PackedByteArray) -> void:
		data.append_array(bytes)

class Reader:
	var data := PackedByteArray()
	var pos := 0
	var error := ""

	func _init(bytes: PackedByteArray, start: int = 0) -> void:
		data = bytes
		pos = start

	func remaining() -> int:
		return data.size() - pos

	func u8() -> int:
		if pos >= data.size():
			error = "unexpected end of packet"
			return 0
		var value := data[pos]
		pos += 1
		return value

	func varint() -> int:
		var result := 0
		var shift := 0
		for _i in 10:
			if pos >= data.size():
				error = "truncated varint"
				return 0
			var byte := data[pos]
			pos += 1
			if shift == 63 and (byte & 0x7e) != 0:
				error = "varint overflow"
				return 0
			result |= (byte & 0x7f) << shift
			if (byte & 0x80) == 0:
				return result
			shift += 7
			if shift > 63:
				error = "varint too long"
				return 0
		error = "varint too long"
		return 0

	func zigzag() -> int:
		var u := varint()
		return (u >> 1) ^ -(u & 1)

	func string() -> String:
		var length := varint()
		if error != "":
			return ""
		if length < 0 or length > MAX_STRING_BYTES \
				or length > remaining():
			error = "bad string length"
			return ""
		var text := data.slice(pos, pos + length).get_string_from_utf8()
		pos += length
		return text

# ---------------------------------------------------------------------------
# CRC-32 (IEEE, table-driven)
# ---------------------------------------------------------------------------

static func crc32(bytes: PackedByteArray) -> int:
	if _crc_table.is_empty():
		for i in 256:
			var c := i
			for _bit in 8:
				c = (c >> 1) ^ (0xedb88320 if (c & 1) != 0 else 0)
			_crc_table.append(c)
	var crc := 0xffffffff
	for byte in bytes:
		crc = _crc_table[(crc ^ byte) & 0xff] ^ (crc >> 8)
	return (crc ^ 0xffffffff) & 0xffffffff

# ---------------------------------------------------------------------------
# Framing
# ---------------------------------------------------------------------------

static func _frame(type: int, seq: int, payload: PackedByteArray) -> PackedByteArray:
	var w := Writer.new()
	w.u8(VERSION)
	w.u8(type)
	w.varint(maxi(seq, 0))
	w.raw(payload)
	var crc := crc32(w.data)
	for i in 4:
		w.data.append((crc >> (8 * i)) & 0xff)
	return w.data

static func is_binary_packet(bytes: PackedByteArray) -> bool:
	## Cheap sniff: v2 frames start with the version byte; v1 JSON
	## text starts with '{'. Full validation happens in decode().
	return bytes.size() >= 7 and bytes[0] == VERSION \
		and TYPE_NAMES.has(bytes[1])

static func decode(bytes: PackedByteArray) -> Dictionary:
	## Decode one v2 frame. Returns {ok, protocol:2, type, seq, ...}
	## or {ok:false, error}. Never crashes on malformed input.
	if bytes.size() < 7:
		return {"ok": false, "error": "packet too short"}
	if bytes.size() > MAX_PACKET_BYTES:
		return {"ok": false, "error": "packet too large"}
	if bytes[0] != VERSION:
		return {"ok": false,
			"error": "unsupported protocol version %d" % bytes[0]}
	var type := bytes[1]
	if not TYPE_NAMES.has(type):
		return {"ok": false, "error": "unknown packet type %d" % type}
	var body := bytes.slice(0, bytes.size() - 4)
	var stored_crc := 0
	for i in 4:
		stored_crc |= bytes[bytes.size() - 4 + i] << (8 * i)
	if crc32(body) != stored_crc:
		return {"ok": false, "error": "crc mismatch"}
	var r := Reader.new(body, 2)
	var seq := r.varint()
	if r.error != "":
		return {"ok": false, "error": r.error}
	var out: Dictionary = {"ok": true, "protocol": 2,
		"type": TYPE_NAMES[type], "type_id": type, "seq": seq}
	match type:
		TYPE_HELLO, TYPE_HELLO_ACK:
			out["min_version"] = r.varint()
			out["max_version"] = r.varint()
			out["caps"] = r.varint()
			out["name"] = r.string()
			if type == TYPE_HELLO_ACK:
				out["chosen_version"] = r.varint()
		TYPE_CHUNK:
			_decode_chunk(r, out)
		TYPE_CHUNK_DELTA:
			out["cx"] = r.zigzag()
			out["cz"] = r.zigzag()
			out["base_seq"] = r.varint()
			out["edits"] = _decode_local_edits(r)
		TYPE_EDIT_BATCH:
			out["edits"] = _decode_world_edits(r)
		TYPE_ENTITY_SNAPSHOT:
			out["tick"] = r.varint()
			out["entities"] = _decode_entities(r)
		TYPE_ENTITY_DELTA:
			out["base_tick"] = r.varint()
			out["tick"] = r.varint()
			var removed_count := r.varint()
			if removed_count < 0 or removed_count > MAX_ENTITIES:
				r.error = "bad removed count"
			var removed: Array = []
			for _i in removed_count:
				removed.append(r.varint())
			out["removed"] = removed
			out["entities"] = _decode_entities(r)
		TYPE_CHUNK_REQUEST:
			out["cx"] = r.zigzag()
			out["cz"] = r.zigzag()
		TYPE_PING, TYPE_PONG:
			out["nonce"] = r.varint()
		TYPE_ERROR:
			out["code"] = r.varint()
			out["message"] = r.string()
	if r.error != "":
		return {"ok": false, "error": r.error}
	if r.remaining() != 0:
		return {"ok": false, "error": "trailing bytes in packet"}
	# v1-shaped convenience view for entity frames.
	if out.has("entities"):
		out["mobs"] = _entities_to_v1(out["entities"])
	return out

static func decode_any(bytes: PackedByteArray) -> Dictionary:
	## One receive path for both protocols: binary v2 frame, or v1
	## JSON text frame (returned as-is plus protocol:1).
	if bytes.is_empty():
		return {"ok": false, "error": "empty packet"}
	if is_binary_packet(bytes):
		return decode(bytes)
	var text := bytes.get_string_from_utf8().strip_edges()
	if not text.begins_with("{"):
		return {"ok": false, "error": "not a v2 frame or v1 JSON object"}
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "error": "not a v2 frame or v1 JSON object"}
	var out: Dictionary = parsed
	out["ok"] = true
	out["protocol"] = 1
	return out

static func to_v1_messages(decoded: Dictionary) -> Array:
	## Expand a decoded frame into v1 message Dictionaries that the
	## existing handle_message() already understands. Chunk frames
	## have no v1 equivalent (v1 syncs seed + edits) and expand to
	## nothing — the caller handles "chunk_data" itself.
	var out: Array = []
	match str(decoded.get("type", "")):
		"chunk_delta":
			for edit in chunk_delta_to_world_edits(decoded):
				out.append({"type": "edit", "x": edit["x"], "y": edit["y"],
					"z": edit["z"], "block": edit["block"]})
		"edit_batch":
			for edit in decoded.get("edits", []):
				out.append({"type": "edit", "x": edit["x"], "y": edit["y"],
					"z": edit["z"], "block": edit["block"]})
		"entity_snapshot":
			out.append({"type": "mob_state",
				"tick": int(decoded.get("tick", 0)),
				"mobs": decoded.get("mobs", [])})
		"entity_delta":
			# NOT a mob_state: a delta names only changed mobs, and
			# client_mob_state deletes every mob it does not see.
			# Sessions expand deltas against their applied store
			# into a full mob_state; stateless callers get the
			# explicit delta shape (changed + removed) instead.
			out.append({"type": "entity_delta",
				"base_tick": int(decoded.get("base_tick", 0)),
				"tick": int(decoded.get("tick", 0)),
				"mobs": decoded.get("mobs", []),
				"removed": decoded.get("removed", [])})
		"ping":
			out.append({"type": "ping", "nonce": decoded.get("nonce", 0)})
		"pong":
			out.append({"type": "pong", "nonce": decoded.get("nonce", 0)})
		"error":
			out.append({"type": "error", "code": decoded.get("code", 0),
				"message": decoded.get("message", "")})
	return out

static func v1_fallback_text(message: Dictionary) -> String:
	## The v1 wire form of a message, for peers that negotiated v1.
	return JSON.stringify(message)

# ---------------------------------------------------------------------------
# Negotiation
# ---------------------------------------------------------------------------

static func encode_hello(seq: int = 0, peer_name: String = "",
		caps: int = CAP_ALL) -> PackedByteArray:
	var w := Writer.new()
	w.varint(MIN_VERSION)
	w.varint(MAX_VERSION)
	w.varint(caps)
	w.string(peer_name)
	return _frame(TYPE_HELLO, seq, w.data)

static func encode_hello_ack(chosen_version: int, seq: int = 0,
		peer_name: String = "", caps: int = CAP_ALL) -> PackedByteArray:
	var w := Writer.new()
	w.varint(MIN_VERSION)
	w.varint(MAX_VERSION)
	w.varint(caps)
	w.string(peer_name)
	w.varint(chosen_version)
	return _frame(TYPE_HELLO_ACK, seq, w.data)

static func hello_v1_message(peer_name: String = "") -> Dictionary:
	## Same hello as a v1 JSON message, for the first frame to a peer
	## whose version is unknown yet.
	return {"type": "hello", "min_version": MIN_VERSION,
		"max_version": MAX_VERSION, "caps": CAP_ALL, "name": peer_name}

static func negotiate(remote: Dictionary) -> Dictionary:
	## remote: a decoded hello (either protocol). Returns
	## {version, use_binary, caps, reason}. v2 only when both sides
	## support it; anything else stays on v1 JSON.
	var remote_min := int(remote.get("min_version", 1))
	var remote_max := int(remote.get("max_version", 1))
	var caps := int(remote.get("caps", 0)) & CAP_ALL
	if remote_max >= VERSION and remote_min <= VERSION:
		return {"version": VERSION, "use_binary": true, "caps": caps,
			"reason": "both peers support v2"}
	if remote_max >= 1:
		return {"version": 1, "use_binary": false, "caps": 0,
			"reason": "peer max version %d; falling back to v1 JSON"
				% remote_max}
	return {"version": 0, "use_binary": false, "caps": 0,
		"reason": "no common protocol version"}

# ---------------------------------------------------------------------------
# Chunk codec (palette + RLE)
# ---------------------------------------------------------------------------

static func encode_chunk(cx: int, cz: int, data: PackedByteArray,
		light: PackedByteArray = PackedByteArray(),
		seq: int = 0) -> PackedByteArray:
	## data: 16 * height * 16 block ids (main.gd idx order); height
	## is inferred. light: same size packed light bytes, or empty.
	## Returns an empty array on invalid input.
	var column := CHUNK_XZ * CHUNK_XZ
	if data.is_empty() or data.size() % column != 0:
		return PackedByteArray()
	var height := data.size() / column
	if height < 1 or height > MAX_HEIGHT:
		return PackedByteArray()
	if not light.is_empty() and light.size() != data.size():
		return PackedByteArray()
	var palette: Array = []
	var palette_index: Dictionary = {}
	for block in data:
		if not palette_index.has(block):
			palette_index[block] = palette.size()
			palette.append(block)
	var w := Writer.new()
	w.zigzag(cx)
	w.zigzag(cz)
	w.varint(height)
	w.u8(1 if not light.is_empty() else 0)
	w.varint(palette.size())
	for block in palette:
		w.varint(int(block))
	_write_rle(w, data, palette_index)
	if not light.is_empty():
		_write_rle_raw(w, light)
	return _frame(TYPE_CHUNK, seq, w.data)

static func _write_rle(w: Writer, data: PackedByteArray,
		palette_index: Dictionary) -> void:
	var i := 0
	while i < data.size():
		var value := data[i]
		var run := 1
		while i + run < data.size() and data[i + run] == value:
			run += 1
		w.varint(run)
		w.varint(int(palette_index[value]))
		i += run

static func _write_rle_raw(w: Writer, data: PackedByteArray) -> void:
	var i := 0
	while i < data.size():
		var value := data[i]
		var run := 1
		while i + run < data.size() and data[i + run] == value:
			run += 1
		w.varint(run)
		w.u8(value)
		i += run

static func _decode_chunk(r: Reader, out: Dictionary) -> void:
	out["cx"] = r.zigzag()
	out["cz"] = r.zigzag()
	var height := r.varint()
	if height < 1 or height > MAX_HEIGHT:
		r.error = "bad chunk height"
		return
	out["height"] = height
	var flags := r.u8()
	var palette_count := r.varint()
	if palette_count < 1 or palette_count > MAX_PALETTE:
		r.error = "bad palette size"
		return
	var palette: Array = []
	for _i in palette_count:
		palette.append(r.varint())
	if r.error != "":
		return
	var total := CHUNK_XZ * CHUNK_XZ * height
	var data := PackedByteArray()
	data.resize(total)
	var filled := 0
	while filled < total:
		var run := r.varint()
		var index := r.varint()
		if r.error != "":
			return
		if run < 1 or filled + run > total or index >= palette_count:
			r.error = "bad chunk run"
			return
		var block := int(palette[index]) & 0xff
		for j in run:
			data[filled + j] = block
		filled += run
	out["data"] = data
	if (flags & 1) != 0:
		var light := PackedByteArray()
		light.resize(total)
		filled = 0
		while filled < total:
			var run := r.varint()
			var value := r.u8()
			if r.error != "":
				return
			if run < 1 or filled + run > total:
				r.error = "bad light run"
				return
			for j in run:
				light[filled + j] = value
			filled += run
		out["light"] = light
	else:
		out["light"] = PackedByteArray()

# ---------------------------------------------------------------------------
# Delta edits
# ---------------------------------------------------------------------------

static func encode_chunk_delta(cx: int, cz: int, base_seq: int,
		edits: Array, seq: int = 0) -> PackedByteArray:
	## edits: [{x, y, z, block}] in chunk-local coords (x,z 0..15).
	if edits.size() > MAX_EDITS:
		return PackedByteArray()
	var w := Writer.new()
	w.zigzag(cx)
	w.zigzag(cz)
	w.varint(maxi(base_seq, 0))
	w.varint(edits.size())
	for edit in edits:
		var x := clampi(int(edit.get("x", 0)), 0, 15)
		var y := clampi(int(edit.get("y", 0)), 0, MAX_HEIGHT - 1)
		var z := clampi(int(edit.get("z", 0)), 0, 15)
		w.varint((y << 8) | (z << 4) | x)
		w.varint(maxi(int(edit.get("block", 0)), 0))
	return _frame(TYPE_CHUNK_DELTA, seq, w.data)

static func _decode_local_edits(r: Reader) -> Array:
	var count := r.varint()
	if count < 0 or count > MAX_EDITS:
		r.error = "bad edit count"
		return []
	var edits: Array = []
	for _i in count:
		var packed := r.varint()
		var block := r.varint()
		if r.error != "":
			return []
		edits.append({"x": packed & 15, "z": (packed >> 4) & 15,
			"y": packed >> 8, "block": block})
	return edits

static func encode_edit_batch(edits: Array,
		seq: int = 0) -> PackedByteArray:
	## edits: [{x, y, z, block}] in world coords (v1 "edit" shape).
	if edits.size() > MAX_EDITS:
		return PackedByteArray()
	var w := Writer.new()
	w.varint(edits.size())
	for edit in edits:
		w.zigzag(int(edit.get("x", 0)))
		w.zigzag(int(edit.get("y", 0)))
		w.zigzag(int(edit.get("z", 0)))
		w.varint(maxi(int(edit.get("block", 0)), 0))
	return _frame(TYPE_EDIT_BATCH, seq, w.data)

static func _decode_world_edits(r: Reader) -> Array:
	var count := r.varint()
	if count < 0 or count > MAX_EDITS:
		r.error = "bad edit count"
		return []
	var edits: Array = []
	for _i in count:
		var edit := {"x": r.zigzag(), "y": r.zigzag(), "z": r.zigzag(),
			"block": r.varint()}
		if r.error != "":
			return []
		edits.append(edit)
	return edits

static func apply_chunk_delta(data: PackedByteArray,
		edits: Array) -> PackedByteArray:
	## Apply decoded chunk-local edits to a copy of chunk data.
	var out := data.duplicate()
	for edit in edits:
		var x := int(edit.get("x", 0))
		var y := int(edit.get("y", 0))
		var z := int(edit.get("z", 0))
		var index := (y * CHUNK_XZ + z) * CHUNK_XZ + x
		if x >= 0 and x < CHUNK_XZ and z >= 0 and z < CHUNK_XZ \
				and index >= 0 and index < out.size():
			out[index] = int(edit.get("block", 0)) & 0xff
	return out

# ---------------------------------------------------------------------------
# Entity snapshots / deltas
# ---------------------------------------------------------------------------
# Entity input shape (either): {id:int, type:String, pos:Vector3|[x,y,z],
# yaw:float, hp:int, flags:int} or the v1 mob array
# [id, type, [x, y, z], yaw, hp]. Positions travel as milli-unit
# fixed point (1mm resolution), yaw as milli-radians.

static func encode_entity_snapshot(tick: int, entities: Array,
		seq: int = 0) -> PackedByteArray:
	if entities.size() > MAX_ENTITIES:
		return PackedByteArray()
	var w := Writer.new()
	w.varint(maxi(tick, 0))
	_write_entities(w, entities)
	return _frame(TYPE_ENTITY_SNAPSHOT, seq, w.data)

static func encode_entity_delta(base_tick: int, tick: int,
		changed: Array, removed_ids: Array,
		seq: int = 0) -> PackedByteArray:
	if changed.size() > MAX_ENTITIES or removed_ids.size() > MAX_ENTITIES:
		return PackedByteArray()
	var w := Writer.new()
	w.varint(maxi(base_tick, 0))
	w.varint(maxi(tick, 0))
	w.varint(removed_ids.size())
	for id in removed_ids:
		w.varint(maxi(int(id), 0))
	_write_entities(w, changed)
	return _frame(TYPE_ENTITY_DELTA, seq, w.data)

static func _normalize_entity(entity: Variant) -> Dictionary:
	if typeof(entity) == TYPE_ARRAY:
		var arr: Array = entity
		return {"id": int(arr[0]) if arr.size() > 0 else 0,
			"type": str(arr[1]) if arr.size() > 1 else "",
			"pos": arr[2] if arr.size() > 2 else [0, 0, 0],
			"yaw": float(arr[3]) if arr.size() > 3 else 0.0,
			"hp": int(arr[4]) if arr.size() > 4 else 0, "flags": 0}
	var d: Dictionary = entity
	return {"id": int(d.get("id", 0)),
		"type": str(d.get("type", d.get("kind", ""))),
		"pos": d.get("pos", [0, 0, 0]),
		"yaw": float(d.get("yaw", 0.0)), "hp": int(d.get("hp", 0)),
		"flags": int(d.get("flags", 0))}

static func _entity_pos(entity: Dictionary) -> Vector3:
	var pos: Variant = entity.get("pos", [0, 0, 0])
	if pos is Vector3:
		return pos
	if typeof(pos) == TYPE_ARRAY and (pos as Array).size() >= 3:
		return Vector3(float(pos[0]), float(pos[1]), float(pos[2]))
	return Vector3.ZERO

static func _write_entities(w: Writer, entities: Array) -> void:
	var kinds: Array = []
	var kind_index: Dictionary = {}
	var normalized: Array = []
	for entity in entities:
		var e := _normalize_entity(entity)
		normalized.append(e)
		if not kind_index.has(e["type"]):
			kind_index[e["type"]] = kinds.size()
			kinds.append(e["type"])
	w.varint(kinds.size())
	for kind in kinds:
		w.string(str(kind))
	w.varint(normalized.size())
	for e in normalized:
		var pos := _entity_pos(e)
		w.varint(maxi(int(e["id"]), 0))
		w.varint(int(kind_index[e["type"]]))
		w.zigzag(int(round(pos.x * 1000.0)))
		w.zigzag(int(round(pos.y * 1000.0)))
		w.zigzag(int(round(pos.z * 1000.0)))
		w.zigzag(int(round(float(e["yaw"]) * 1000.0)))
		w.zigzag(int(e["hp"]))
		w.u8(int(e["flags"]))

static func _decode_entities(r: Reader) -> Array:
	var kind_count := r.varint()
	if kind_count < 0 or kind_count > MAX_KINDS:
		r.error = "bad entity kind count"
		return []
	var kinds: Array = []
	for _i in kind_count:
		kinds.append(r.string())
	if r.error != "":
		return []
	var count := r.varint()
	if count < 0 or count > MAX_ENTITIES:
		r.error = "bad entity count"
		return []
	var entities: Array = []
	for _i in count:
		var id := r.varint()
		var kind := r.varint()
		var pos := Vector3(r.zigzag() / 1000.0, r.zigzag() / 1000.0,
			r.zigzag() / 1000.0)
		var yaw := r.zigzag() / 1000.0
		var hp := r.zigzag()
		var flags := r.u8()
		if r.error != "":
			return []
		if kind < 0 or kind >= kinds.size():
			r.error = "bad entity kind index"
			return []
		entities.append({"id": id, "type": kinds[kind], "pos": pos,
			"yaw": yaw, "hp": hp, "flags": flags})
	return entities

static func _entities_to_v1(entities: Array) -> Array:
	## Exact v1 mob_state entry shape: [id, type, [x, y, z], yaw, hp].
	var out: Array = []
	for entity in entities:
		var pos: Vector3 = entity["pos"]
		out.append([entity["id"], entity["type"],
			[pos.x, pos.y, pos.z], entity["yaw"], entity["hp"]])
	return out

## id -> normalized entity {id,type,pos:Vector3,yaw,hp,flags}.
static func normalize_entities(entities: Array) -> Dictionary:
	var out: Dictionary = {}
	for entity in entities:
		var e := _normalize_entity(entity)
		e["pos"] = _entity_pos(e)
		out[int(e["id"])] = e
	return out

## Diff a previous id->entity store against the current entity
## list. Sub-centimetre / sub-5-mrad jitter is not "changed" (the
## wire itself is mm/mrad fixed point), so idle mobs cost nothing.
static func diff_entities(prev: Dictionary, entities: Array) -> Dictionary:
	var current := normalize_entities(entities)
	var changed: Array = []
	for id in current:
		var e: Dictionary = current[id]
		if not prev.has(id):
			changed.append(e)
			continue
		var old: Dictionary = prev[id]
		if str(old["type"]) != str(e["type"]) \
				or int(old["hp"]) != int(e["hp"]) \
				or int(old.get("flags", 0)) != int(e.get("flags", 0)) \
				or (old["pos"] as Vector3).distance_to(e["pos"]) > 0.01 \
				or absf(float(old["yaw"]) - float(e["yaw"])) > 0.01:
			changed.append(e)
	var removed: Array = []
	for id in prev:
		if not current.has(id):
			removed.append(int(id))
	removed.sort()
	return {"changed": changed, "removed": removed, "current": current}

## Apply a decoded snapshot/delta to a receiver store. Snapshot
## replaces; delta applies only on its exact base_tick, otherwise
## {need_snapshot: true} and the store is untouched — removals in
## a refused delta must never half-apply.
static func apply_entity_frame(store: Dictionary, store_tick: int,
		decoded: Dictionary) -> Dictionary:
	match str(decoded.get("type", "")):
		"entity_snapshot":
			var fresh := normalize_entities(decoded.get("entities", []))
			return {"ok": true, "store": fresh,
				"tick": int(decoded.get("tick", 0)),
				"changed": fresh.size(), "removed": []}
		"entity_delta":
			if int(decoded.get("base_tick", -1)) != store_tick:
				return {"ok": false, "need_snapshot": true,
					"store": store, "tick": store_tick,
					"error": "entity delta base_tick %d != applied %d" % [
						int(decoded.get("base_tick", -1)), store_tick]}
			var next := store.duplicate()
			var removed: Array = []
			for id in decoded.get("removed", []):
				if next.erase(int(id)):
					removed.append(int(id))
			var changed := normalize_entities(decoded.get("entities", []))
			for id in changed:
				next[id] = changed[id]
			return {"ok": true, "store": next,
				"tick": int(decoded.get("tick", store_tick)),
				"changed": changed.size(), "removed": removed}
	return {"ok": false, "need_snapshot": false, "store": store,
		"tick": store_tick, "error": "not an entity frame"}

## Full-store v1 mob_state (what client_mob_state consumes: every
## live mob, so its not-seen sweep is exactly the removal set).
static func store_to_mob_state(store: Dictionary, tick: int) -> Dictionary:
	var ids := store.keys()
	ids.sort()
	var entities: Array = []
	for id in ids:
		entities.append(store[id])
	return {"type": "mob_state", "tick": tick,
		"mobs": _entities_to_v1(entities)}

# ---------------------------------------------------------------------------
# Chunk request + apply helpers (main.gd chunk store shape)
# ---------------------------------------------------------------------------

static func encode_chunk_request(cx: int, cz: int,
		seq: int = 0) -> PackedByteArray:
	var w := Writer.new()
	w.zigzag(cx)
	w.zigzag(cz)
	return _frame(TYPE_CHUNK_REQUEST, seq, w.data)

static func chunk_delta_to_world_edits(decoded: Dictionary) -> Array:
	## Decoded chunk_delta -> world-coord edits [{x, y, z, block}].
	var out: Array = []
	var cx := int(decoded.get("cx", 0))
	var cz := int(decoded.get("cz", 0))
	for edit in decoded.get("edits", []):
		out.append({"x": cx * CHUNK_XZ + int(edit["x"]),
			"y": int(edit["y"]), "z": cz * CHUNK_XZ + int(edit["z"]),
			"block": int(edit["block"])})
	return out

static func apply_chunk_message(chunks: Dictionary,
		decoded: Dictionary) -> bool:
	## Store a decoded chunk_data frame into main.gd's chunk store
	## (Vector2i -> PackedByteArray). False on a malformed message.
	if str(decoded.get("type", "")) != "chunk_data":
		return false
	var data: PackedByteArray = decoded.get("data", PackedByteArray())
	if data.is_empty() or data.size() % (CHUNK_XZ * CHUNK_XZ) != 0:
		return false
	chunks[Vector2i(int(decoded["cx"]), int(decoded["cz"]))] = data.duplicate()
	return true

static func apply_chunk_delta_message(chunks: Dictionary,
		decoded: Dictionary) -> Array:
	## Apply a decoded chunk_delta to the chunk store if that chunk
	## is loaded; always returns the world-coord edits so the caller
	## can also fold them into its edits dictionary.
	var edits := chunk_delta_to_world_edits(decoded)
	var key := Vector2i(int(decoded.get("cx", 0)), int(decoded.get("cz", 0)))
	if chunks.has(key):
		chunks[key] = apply_chunk_delta(chunks[key], decoded.get("edits", []))
	return edits

# ---------------------------------------------------------------------------
# Session: negotiation state machine + live encode/receive
# ---------------------------------------------------------------------------
# A frame is {kind: "binary", data: PackedByteArray} or
# {kind: "text", data: String}. send_frame() puts either on a socket.

static func binary_frame(data: PackedByteArray) -> Dictionary:
	return {"kind": "binary", "data": data}

static func text_frame(message: Dictionary) -> Dictionary:
	return {"kind": "text", "data": JSON.stringify(message)}

static func send_frame(socket: WebSocketPeer, frame: Dictionary) -> Error:
	if socket == null or socket.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return ERR_UNAVAILABLE
	if str(frame.get("kind", "")) == "multi":
		var last := OK
		for sub in frame.get("frames", []):
			last = send_frame(socket, sub)
		return last
	if str(frame.get("kind", "")) == "none":
		return ERR_UNAVAILABLE
	if str(frame.get("kind", "")) == "binary":
		return socket.send(frame["data"], WebSocketPeer.WRITE_MODE_BINARY)
	return socket.send_text(str(frame.get("data", "")))

func start(local_name: String = "") -> Array:
	## Call when the socket opens. Returns the hello frames to send:
	## v1 JSON hello (every peer understands/ignores it) + binary
	## hello (v2 peers answer hello_ack; v1 peers drop it as garbage
	## JSON). Negotiation completes in receive().
	peer_name = local_name
	hello_sent_msec = Time.get_ticks_msec()
	seq_out += 1
	stats["text_out"] = int(stats["text_out"]) + 1
	stats["binary_out"] = int(stats["binary_out"]) + 1
	return [text_frame(hello_v1_message(local_name)),
		binary_frame(encode_hello(seq_out, local_name))]

func check_timeout(now_msec: int = -1) -> bool:
	## No hello within the window => silent legacy peer, stay on v1.
	## Returns true exactly when this call settled the session on v1.
	if negotiated_version != 0 or hello_sent_msec == 0:
		return false
	var now := Time.get_ticks_msec() if now_msec < 0 else now_msec
	if now - hello_sent_msec < HELLO_TIMEOUT_MSEC:
		return false
	negotiated_version = 1
	use_binary = false
	caps = 0
	return true

func _settle(remote: Dictionary) -> Dictionary:
	var agreed := negotiate(remote)
	negotiated_version = int(agreed["version"])
	use_binary = bool(agreed["use_binary"])
	caps = int(agreed["caps"])
	return agreed

func _next_seq() -> int:
	seq_out += 1
	return seq_out

func request_entity_snapshot() -> void:
	## Next entity send to this peer is a full snapshot (new peer,
	## peer asked to resync, or caller knows state diverged).
	_ent_force_snapshot = true

func encode_entities_out(entities: Array, tick: int = -1) -> Dictionary:
	## Live entity sync for this peer: first send, every
	## ENTITY_SNAPSHOT_EVERY sends, and after a resync request go
	## out as snapshots; everything between is a delta (changed +
	## removed ids) against what this peer was last sent. v1 peers
	## keep getting the exact full mob_state JSON.
	if tick <= _ent_sent_tick:
		tick = _ent_sent_tick + 1
	if not use_binary or caps & CAP_ENTITIES == 0:
		_ent_sent = normalize_entities(entities)
		_ent_sent_tick = tick
		stats["text_out"] = int(stats["text_out"]) + 1
		return text_frame(store_to_mob_state(_ent_sent, tick))
	var diff := diff_entities(_ent_sent, entities)
	var snapshot: bool = _ent_force_snapshot or _ent_sent_tick < 0 \
		or _ent_sends_since_snapshot >= ENTITY_SNAPSHOT_EVERY \
		or (entities.size() >= 8
			and diff["changed"].size() + diff["removed"].size()
				>= entities.size())
	var data: PackedByteArray
	if snapshot:
		data = encode_entity_snapshot(tick, entities, _next_seq())
		_ent_sends_since_snapshot = 0
		stats["entity_snapshots_out"] = \
			int(stats["entity_snapshots_out"]) + 1
	else:
		data = encode_entity_delta(_ent_sent_tick, tick,
			diff["changed"], diff["removed"], _next_seq())
		_ent_sends_since_snapshot += 1
		stats["entity_deltas_out"] = int(stats["entity_deltas_out"]) + 1
	_ent_force_snapshot = false
	_ent_sent = diff["current"]
	_ent_sent_tick = tick
	stats["binary_out"] = int(stats["binary_out"]) + 1
	return binary_frame(data)

func encode_out(message: Dictionary) -> Dictionary:
	## The one send path: binary frame for v2-capable hot messages
	## once negotiated, exact v1 JSON text otherwise (including
	## before negotiation completes and for auth/chat/player_state).
	## mob_state routes through the per-peer entity delta diff.
	if str(message.get("type", "")) in ["mob_state", "entity_snapshot"]:
		return encode_entities_out(
			message.get("mobs", message.get("entities", [])),
			int(message.get("tick", -1)))
	if use_binary and _cap_allows(str(message.get("type", ""))):
		var data := encode_message(message, _next_seq())
		if not data.is_empty():
			stats["binary_out"] = int(stats["binary_out"]) + 1
			return binary_frame(data)
	stats["text_out"] = int(stats["text_out"]) + 1
	return text_frame(message)

func _cap_allows(message_type: String) -> bool:
	match message_type:
		"chunk_data", "chunk_request":
			return caps & CAP_CHUNK != 0
		"chunk_delta":
			return caps & CAP_DELTA != 0
		"mob_state", "entity_snapshot", "entity_delta":
			return caps & CAP_ENTITIES != 0
		"edit", "edit_batch":
			return caps & CAP_DELTA != 0
	return true # hello/ping/pong/error need no cap

func encode_chunk_out(cx: int, cz: int, data: PackedByteArray,
		light: PackedByteArray = PackedByteArray()) -> Dictionary:
	## Chunk frame for this peer, or {kind: "none", error} on v1
	## (v1 has no chunk message; seed + world_state edits cover it).
	if not use_binary or caps & CAP_CHUNK == 0:
		return {"kind": "none",
			"error": "peer has no binary chunk capability"}
	var frame := encode_chunk(cx, cz, data, light, _next_seq())
	if frame.is_empty():
		return {"kind": "none", "error": "invalid chunk data"}
	stats["binary_out"] = int(stats["binary_out"]) + 1
	return binary_frame(frame)

func encode_edits_out(edits: Array) -> Dictionary:
	return encode_out({"type": "edit_batch", "edits": edits}) \
		if use_binary else _edits_text_fallback(edits)

func _edits_text_fallback(edits: Array) -> Dictionary:
	# v1 has no batch: caller sends one "edit" per entry. Represent
	# the batch as a text frame of the first edit only would lose
	# data, so return kind "multi" with one frame per edit.
	var frames: Array = []
	for edit in edits:
		frames.append(text_frame({"type": "edit", "x": edit["x"],
			"y": edit["y"], "z": edit["z"], "block": edit["block"]}))
	stats["text_out"] = int(stats["text_out"]) + frames.size()
	return {"kind": "multi", "frames": frames}

func receive(bytes: PackedByteArray) -> Dictionary:
	## The one receive path. Returns {ok, error, messages,
	## reply_frames, negotiated, version, seq_gap, duplicate}.
	## messages are v1-shaped Dictionaries for handle_message
	## (edit / mob_state / chunk_data / chunk_request / chat / ...);
	## hello/hello_ack are consumed here, ping is answered here.
	var out: Dictionary = {"ok": true, "error": "", "messages": [],
		"reply_frames": [], "negotiated": false,
		"version": negotiated_version, "seq_gap": false,
		"duplicate": false}
	var decoded := decode_any(bytes)
	if not decoded.get("ok", false):
		stats["bad_frames"] = int(stats["bad_frames"]) + 1
		out["ok"] = false
		out["error"] = str(decoded.get("error", "bad frame"))
		return out
	var message_type := str(decoded.get("type", ""))
	if int(decoded.get("protocol", 1)) == 2:
		stats["binary_in"] = int(stats["binary_in"]) + 1
		var seq := int(decoded.get("seq", 0))
		if message_type not in ["hello", "hello_ack"]:
			if seq_in >= 0 and seq <= seq_in:
				stats["duplicates"] = int(stats["duplicates"]) + 1
				out["duplicate"] = true
				return out # replay/reorder: drop, never re-apply
			if seq_in >= 0 and seq > seq_in + 1:
				stats["seq_gaps"] = int(stats["seq_gaps"]) + 1
				out["seq_gap"] = true # caller may request resync
			seq_in = seq
	else:
		stats["text_in"] = int(stats["text_in"]) + 1
	match message_type:
		"hello":
			var agreed := _settle(decoded)
			out["negotiated"] = true
			out["version"] = negotiated_version
			if use_binary:
				stats["binary_out"] = int(stats["binary_out"]) + 1
				out["reply_frames"].append(binary_frame(encode_hello_ack(
					VERSION, _next_seq(), peer_name)))
			else:
				stats["text_out"] = int(stats["text_out"]) + 1
				out["reply_frames"].append(text_frame(
					{"type": "hello_ack", "min_version": MIN_VERSION,
						"max_version": MAX_VERSION, "caps": CAP_ALL,
						"chosen_version": 1, "name": peer_name}))
			out["reason"] = agreed["reason"]
		"hello_ack":
			var chosen := int(decoded.get("chosen_version", 1))
			if chosen >= VERSION and int(decoded.get("max_version", 1)) >= VERSION:
				negotiated_version = VERSION
				use_binary = true
				caps = int(decoded.get("caps", CAP_ALL)) & CAP_ALL
			else:
				negotiated_version = 1
				use_binary = false
				caps = 0
			out["negotiated"] = true
			out["version"] = negotiated_version
		"entity_resync":
			# Peer refused a delta (wrong base): next entity send
			# to them is a full snapshot. Consumed here, not
			# passed to handle_message.
			request_entity_snapshot()
			stats["entity_resyncs"] = int(stats["entity_resyncs"]) + 1
		"ping":
			var pong := {"type": "pong", "nonce": decoded.get("nonce", 0)}
			out["reply_frames"].append(encode_out(pong))
		"chunk_data", "chunk_request":
			out["messages"].append(decoded)
		"edit_batch", "chunk_delta":
			out["messages"].append_array(to_v1_messages(decoded))
			out["raw"] = decoded
		"entity_snapshot", "entity_delta":
			# Apply against the session store (removals included),
			# then hand main a FULL mob_state — never the partial
			# delta, whose not-seen sweep would delete live mobs.
			var applied := apply_entity_frame(
				_ent_store, _ent_store_tick, decoded)
			if bool(applied.get("ok", false)):
				_ent_store = applied["store"]
				_ent_store_tick = int(applied["tick"])
				if message_type == "entity_delta":
					stats["entity_deltas_in"] = \
						int(stats["entity_deltas_in"]) + 1
				out["messages"].append(store_to_mob_state(
					_ent_store, _ent_store_tick))
				out["entity_removed"] = applied["removed"]
			else:
				# Wrong base (missed frame / reconnect): refuse,
				# keep the old store, ask the sender for a fresh
				# snapshot. JSON text: v1 peers ignore it, v2
				# senders consume it in receive() below.
				stats["entity_resyncs"] = \
					int(stats["entity_resyncs"]) + 1
				out["entity_need_snapshot"] = true
				out["reply_frames"].append(text_frame(
					{"type": "entity_resync",
						"tick": _ent_store_tick}))
			out["raw"] = decoded
		_:
			# v1 JSON passthrough (auth, chat, player_state, ...),
			# minus codec bookkeeping keys.
			var message: Dictionary = decoded.duplicate()
			message.erase("ok")
			message.erase("protocol")
			if message_type == "mob_state":
				# Keep the applied store in step even on the v1
				# path, so a later v2 delta has a truthful base.
				_ent_store = normalize_entities(message.get("mobs", []))
				_ent_store_tick = int(message.get("tick", _ent_store_tick))
			out["messages"].append(message)
	return out

# ---------------------------------------------------------------------------
# Ping / pong / error + message dispatch
# ---------------------------------------------------------------------------

static func encode_ping(nonce: int, seq: int = 0) -> PackedByteArray:
	var w := Writer.new()
	w.varint(maxi(nonce, 0))
	return _frame(TYPE_PING, seq, w.data)

static func encode_pong(nonce: int, seq: int = 0) -> PackedByteArray:
	var w := Writer.new()
	w.varint(maxi(nonce, 0))
	return _frame(TYPE_PONG, seq, w.data)

static func encode_error(code: int, message: String,
		seq: int = 0) -> PackedByteArray:
	var w := Writer.new()
	w.varint(maxi(code, 0))
	w.string(message.substr(0, MAX_STRING_BYTES))
	return _frame(TYPE_ERROR, seq, w.data)

static func encode_message(message: Dictionary,
		seq: int = 0) -> PackedByteArray:
	## Encode a unified message Dictionary (decode() output shape, or
	## a v1 "edit" / "mob_state") as a v2 frame. Empty array when the
	## type has no v2 form — caller falls back to v1 JSON text.
	match str(message.get("type", "")):
		"hello":
			return encode_hello(seq, str(message.get("name", "")),
				int(message.get("caps", CAP_ALL)))
		"hello_ack":
			return encode_hello_ack(
				int(message.get("chosen_version", VERSION)), seq,
				str(message.get("name", "")),
				int(message.get("caps", CAP_ALL)))
		"chunk_data":
			return encode_chunk(int(message.get("cx", 0)),
				int(message.get("cz", 0)),
				message.get("data", PackedByteArray()),
				message.get("light", PackedByteArray()), seq)
		"chunk_request":
			return encode_chunk_request(int(message.get("cx", 0)),
				int(message.get("cz", 0)), seq)
		"chunk_delta":
			return encode_chunk_delta(int(message.get("cx", 0)),
				int(message.get("cz", 0)),
				int(message.get("base_seq", 0)),
				message.get("edits", []), seq)
		"edit":
			return encode_edit_batch([{"x": message.get("x", 0),
				"y": message.get("y", 0), "z": message.get("z", 0),
				"block": message.get("block", 0)}], seq)
		"edit_batch":
			return encode_edit_batch(message.get("edits", []), seq)
		"mob_state":
			return encode_entity_snapshot(int(message.get("tick", 0)),
				message.get("mobs", []), seq)
		"entity_snapshot":
			return encode_entity_snapshot(int(message.get("tick", 0)),
				message.get("entities", []), seq)
		"entity_delta":
			return encode_entity_delta(
				int(message.get("base_tick", 0)),
				int(message.get("tick", 0)),
				message.get("entities", []),
				message.get("removed", []), seq)
		"ping":
			return encode_ping(int(message.get("nonce", 0)), seq)
		"pong":
			return encode_pong(int(message.get("nonce", 0)), seq)
		"error":
			return encode_error(int(message.get("code", 0)),
				str(message.get("message", "")), seq)
	return PackedByteArray()

# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func selftest() -> Array[String]:
	var failures: Array[String] = []
	var expect := func(label: String, condition: bool) -> void:
		if not condition:
			failures.append("protocol_v2 " + label)

	# CRC-32 known vector.
	expect.call("crc32 vector",
		crc32("123456789".to_utf8_buffer()) == 0xcbf43926)

	# Varint / zigzag edges through a ping + edit roundtrip.
	var ping := decode(encode_ping(4294967295, 300))
	expect.call("ping roundtrip", ping.get("ok", false)
		and int(ping["nonce"]) == 4294967295 and int(ping["seq"]) == 300)
	var edits := [
		{"x": -100000, "y": 63, "z": 100000, "block": 246},
		{"x": 0, "y": 0, "z": 0, "block": 0},
		{"x": 127, "y": 128, "z": -129, "block": 65535},
	]
	var batch := decode(encode_edit_batch(edits, 7))
	expect.call("edit batch roundtrip", batch.get("ok", false)
		and batch["edits"] == edits)

	# Chunk palette + RLE roundtrip on a deterministic terrain-ish fill.
	var height := DEFAULT_HEIGHT
	var data := PackedByteArray()
	data.resize(CHUNK_XZ * CHUNK_XZ * height)
	var light := PackedByteArray()
	light.resize(data.size())
	for y in height:
		for z in CHUNK_XZ:
			for x in CHUNK_XZ:
				var index := (y * CHUNK_XZ + z) * CHUNK_XZ + x
				data[index] = 3 if y < 20 else (1 if y == 20 else 0)
				if (x + z + y) % 97 == 0:
					data[index] = 8
				light[index] = (15 << 4) | (y % 16)
	var chunk_packet := encode_chunk(-3, 12, data, light, 42)
	var chunk := decode(chunk_packet)
	expect.call("chunk roundtrip", chunk.get("ok", false)
		and int(chunk["cx"]) == -3 and int(chunk["cz"]) == 12
		and int(chunk["height"]) == height
		and chunk["data"] == data and chunk["light"] == light)
	expect.call("chunk compresses", chunk_packet.size() < data.size() / 4)
	var uniform := PackedByteArray()
	uniform.resize(data.size())
	var uniform_packet := encode_chunk(0, 0, uniform)
	expect.call("uniform chunk tiny", uniform_packet.size() < 64
		and decode(uniform_packet)["data"] == uniform)
	expect.call("bad chunk rejected",
		encode_chunk(0, 0, PackedByteArray([1, 2, 3])).is_empty())

	# Chunk delta + apply.
	var local_edits := [{"x": 1, "y": 21, "z": 2, "block": 9},
		{"x": 15, "y": 63, "z": 15, "block": 74}]
	var delta := decode(encode_chunk_delta(-3, 12, 42, local_edits, 43))
	expect.call("chunk delta roundtrip", delta.get("ok", false)
		and int(delta["base_seq"]) == 42
		and delta["edits"] == local_edits)
	var applied := apply_chunk_delta(data, delta["edits"])
	expect.call("chunk delta apply",
		applied[(21 * CHUNK_XZ + 2) * CHUNK_XZ + 1] == 9
		and applied[(63 * CHUNK_XZ + 15) * CHUNK_XZ + 15] == 74
		and applied != data)

	# Entity snapshot (dict + v1 array input) and delta.
	var entities := [
		{"id": 1, "type": "boar", "pos": Vector3(10.5, 21.0, -3.25),
			"yaw": 1.5, "hp": 12, "flags": 1},
		[2, "husk", [0.0, 20.0, 0.0], -0.25, 20],
	]
	var snapshot := decode(encode_entity_snapshot(900, entities, 5))
	var snap_ok: bool = snapshot.get("ok", false) \
		and int(snapshot["tick"]) == 900 \
		and (snapshot["entities"] as Array).size() == 2
	if snap_ok:
		var first: Dictionary = snapshot["entities"][0]
		snap_ok = int(first["id"]) == 1 and first["type"] == "boar" \
			and (first["pos"] as Vector3).distance_to(
				Vector3(10.5, 21.0, -3.25)) < 0.001 \
			and absf(float(first["yaw"]) - 1.5) < 0.001 \
			and int(first["hp"]) == 12 and int(first["flags"]) == 1
		var mobs: Array = snapshot["mobs"]
		snap_ok = snap_ok and mobs.size() == 2 \
			and int(mobs[1][0]) == 2 and mobs[1][1] == "husk" \
			and int(mobs[1][4]) == 20
	expect.call("entity snapshot roundtrip", snap_ok)
	var entity_delta := decode(encode_entity_delta(900, 901,
		[entities[0]], [2], 6))
	expect.call("entity delta roundtrip",
		entity_delta.get("ok", false)
		and int(entity_delta["base_tick"]) == 900
		and entity_delta["removed"] == [2]
		and (entity_delta["entities"] as Array).size() == 1)

	# Negotiation: v2 when both support it, v1 fallback otherwise.
	var hello := decode(encode_hello(0, "peer-a"))
	expect.call("hello roundtrip", hello.get("ok", false)
		and int(hello["max_version"]) == VERSION
		and hello["name"] == "peer-a")
	var agreed := negotiate(hello)
	expect.call("negotiate v2", agreed["use_binary"]
		and int(agreed["version"]) == 2)
	var legacy := negotiate({"type": "hello", "min_version": 1,
		"max_version": 1, "caps": 0})
	expect.call("negotiate v1 fallback", not legacy["use_binary"]
		and int(legacy["version"]) == 1)
	var silent := negotiate({})
	expect.call("negotiate silent peer is v1",
		int(silent["version"]) == 1 and not silent["use_binary"])
	var ack := decode(encode_hello_ack(2, 1, "host"))
	expect.call("hello ack roundtrip", ack.get("ok", false)
		and int(ack["chosen_version"]) == 2)

	# decode_any: v1 JSON passthrough + v2 binary, one path.
	var v1 := decode_any(JSON.stringify(
		{"type": "edit", "x": 1, "y": 2, "z": 3, "block": 4}
		).to_utf8_buffer())
	expect.call("decode_any v1", v1.get("ok", false)
		and int(v1["protocol"]) == 1 and int(v1["block"]) == 4)
	var v2 := decode_any(encode_edit_batch(edits))
	expect.call("decode_any v2", v2.get("ok", false)
		and int(v2["protocol"]) == 2)
	expect.call("decode_any garbage",
		not decode_any("not json".to_utf8_buffer()).get("ok", true))

	# to_v1_messages expands to shapes handle_message consumes.
	var expanded := to_v1_messages(batch)
	expect.call("to_v1 edit expansion", expanded.size() == edits.size()
		and expanded[0]["type"] == "edit"
		and int(expanded[0]["block"]) == 246)
	var mob_messages := to_v1_messages(snapshot)
	expect.call("to_v1 mob_state", mob_messages.size() == 1
		and mob_messages[0]["type"] == "mob_state"
		and (mob_messages[0]["mobs"] as Array).size() == 2)
	expect.call("to_v1 chunk has no v1 form",
		to_v1_messages(chunk).is_empty())
	expect.call("v1 fallback text",
		JSON.parse_string(v1_fallback_text(
			{"type": "edit", "x": 1}))["x"] == 1)

	# encode_message dispatch, incl. v1 shapes in.
	var via_message := decode(encode_message(
		{"type": "edit", "x": 5, "y": 6, "z": 7, "block": 8}))
	expect.call("encode_message edit", via_message.get("ok", false)
		and via_message["edits"] == [{"x": 5, "y": 6, "z": 7, "block": 8}])
	expect.call("encode_message unknown type",
		encode_message({"type": "world_state"}).is_empty())

	# Corruption / truncation / hostile input: error, never crash.
	var corrupt := encode_ping(1234)
	corrupt[3] = corrupt[3] ^ 0xff
	expect.call("crc catches corruption",
		not decode(corrupt).get("ok", true))
	var truncated := chunk_packet.slice(0, chunk_packet.size() / 2)
	expect.call("truncated rejected",
		not decode(truncated).get("ok", true))
	expect.call("empty rejected", not decode(PackedByteArray()).get("ok", true))
	var wrong_version := encode_ping(1)
	wrong_version[0] = 99
	expect.call("wrong version rejected",
		not decode(wrong_version).get("ok", true))
	expect.call("is_binary_packet sniff",
		is_binary_packet(encode_ping(1))
		and not is_binary_packet("{\"type\":\"edit\"}".to_utf8_buffer()))

	# Interop vector: the Rust server test asserts these exact bytes.
	expect.call("interop ping vector",
		encode_ping(1234, 1).hex_encode() == "020801d2099cf946b2")
	var request := decode(encode_chunk_request(-2, 5, 9))
	expect.call("chunk request roundtrip", request.get("ok", false)
		and request["type"] == "chunk_request"
		and int(request["cx"]) == -2 and int(request["cz"]) == 5)
	var delta_v1 := to_v1_messages(delta)
	expect.call("to_v1 chunk_delta expansion", delta_v1.size() == 2
		and int(delta_v1[0]["x"]) == -3 * 16 + 1
		and int(delta_v1[0]["z"]) == 12 * 16 + 2)

	# --- Live session: handshake, binary hot path, text fallback ---
	var script: GDScript = load("res://scripts/protocol_v2.gd")
	var frame_bytes := func(frame: Dictionary) -> PackedByteArray:
		return frame["data"] if frame["kind"] == "binary" \
			else str(frame["data"]).to_utf8_buffer()
	var a: RefCounted = script.new()
	var b: RefCounted = script.new()
	# Before negotiation everything is v1 text.
	expect.call("session pre-negotiation is text",
		a.encode_out({"type": "edit", "x": 1, "y": 2, "z": 3,
			"block": 4})["kind"] == "text")
	for frame in a.start("a"):
		for reply in b.receive(frame_bytes.call(frame))["reply_frames"]:
			a.receive(frame_bytes.call(reply))
	for frame in b.start("b"):
		for reply in a.receive(frame_bytes.call(frame))["reply_frames"]:
			b.receive(frame_bytes.call(reply))
	expect.call("session handshake settles v2",
		a.use_binary and b.use_binary
		and a.negotiated_version == 2 and b.negotiated_version == 2)
	var edit_frame: Dictionary = a.encode_out(
		{"type": "edit", "x": 10, "y": 20, "z": 30, "block": 8})
	expect.call("session edit goes binary", edit_frame["kind"] == "binary")
	var got_edit: Dictionary = b.receive(edit_frame["data"])
	expect.call("session edit arrives as v1 edit",
		got_edit["messages"].size() == 1
		and got_edit["messages"][0]["type"] == "edit"
		and int(got_edit["messages"][0]["block"]) == 8)
	var dup: Dictionary = b.receive(edit_frame["data"])
	expect.call("session duplicate seq dropped",
		dup["duplicate"] and dup["messages"].is_empty())
	a.encode_out({"type": "edit", "x": 9, "y": 9, "z": 9,
		"block": 1}) # lost in transit: consumes a seq b never sees
	var gap: Dictionary = b.receive(a.encode_out(
		{"type": "edit", "x": 0, "y": 1, "z": 0, "block": 1})["data"])
	expect.call("session seq gap flagged, still delivered",
		gap["seq_gap"] and gap["messages"].size() == 1)
	var mob_frame: Dictionary = a.encode_out({"type": "mob_state",
		"tick": 7, "mobs": [[1, "boar", [1.0, 2.0, 3.0], 0.5, 10]]})
	var got_mob: Dictionary = b.receive(mob_frame["data"])
	expect.call("session mob_state binary roundtrip",
		mob_frame["kind"] == "binary"
		and got_mob["messages"][0]["type"] == "mob_state"
		and got_mob["messages"][0]["mobs"][0][1] == "boar")
	# Live entity delta: second send diffs (spawn 2+3), third
	# removes 2 and moves 1; receiver expands to FULL mob_state
	# each time so unchanged mob 3 survives the not-seen sweep.
	var delta_frame: Dictionary = a.encode_out({"type": "mob_state",
		"tick": 8, "mobs": [[1, "boar", [1.0, 2.0, 3.0], 0.5, 10],
			[2, "sheep", [4.0, 2.0, 3.0], 0.0, 8],
			[3, "cow", [7.0, 2.0, 3.0], 0.0, 12]]})
	expect.call("entity second send is delta",
		decode(delta_frame["data"])["type"] == "entity_delta"
		and decode(delta_frame["data"])["entities"].size() == 2)
	var got_delta: Dictionary = b.receive(delta_frame["data"])
	expect.call("entity delta expands to full mob_state",
		got_delta["messages"][0]["mobs"].size() == 3)
	var remove_frame: Dictionary = a.encode_out({"type": "mob_state",
		"tick": 9, "mobs": [[1, "boar", [2.0, 2.0, 3.0], 0.5, 9],
			[3, "cow", [7.0, 2.0, 3.0], 0.0, 12]]})
	var remove_decoded := decode(remove_frame["data"])
	expect.call("entity removal rides delta",
		remove_decoded["type"] == "entity_delta"
		and remove_decoded["removed"] == [2]
		and remove_decoded["entities"].size() == 1)
	var got_remove: Dictionary = b.receive(remove_frame["data"])
	var remaining_ids: Array = []
	for entry in got_remove["messages"][0]["mobs"]:
		remaining_ids.append(int(entry[0]))
	expect.call("entity removal applied, unchanged kept",
		remaining_ids == [1, 3]
		and got_remove.get("entity_removed", []) == [2])
	# Idle resend: empty delta, still advances tick cleanly.
	var idle_frame: Dictionary = a.encode_out({"type": "mob_state",
		"tick": 10, "mobs": [[1, "boar", [2.0, 2.0, 3.0], 0.5, 9],
			[3, "cow", [7.0, 2.0, 3.0], 0.0, 12]]})
	expect.call("idle entity delta is empty",
		decode(idle_frame["data"])["entities"].is_empty()
		and decode(idle_frame["data"])["removed"].is_empty())
	b.receive(idle_frame["data"])
	# Wrong-base delta refused + resync requested; sender then
	# snapshots. Simulate loss by hand-crafting base_tick 999.
	a.seq_out += 1 # orphan rides a's next seq, as a lost-base frame would
	var orphan := encode_entity_delta(999, 1000,
		[[9, "wolf", [0.0, 2.0, 0.0], 0.0, 14]], [1], a.seq_out)
	var got_orphan: Dictionary = b.receive(orphan)
	expect.call("wrong-base delta refused with resync request",
		got_orphan["messages"].is_empty()
		and bool(got_orphan.get("entity_need_snapshot", false))
		and got_orphan["reply_frames"].size() == 1)
	a.receive(frame_bytes.call(got_orphan["reply_frames"][0]))
	var resync_frame: Dictionary = a.encode_out({"type": "mob_state",
		"tick": 11, "mobs": [[1, "boar", [2.0, 2.0, 3.0], 0.5, 9],
			[3, "cow", [7.0, 2.0, 3.0], 0.0, 12]]})
	expect.call("resync request forces snapshot",
		decode(resync_frame["data"])["type"] == "entity_snapshot")
	var got_resync: Dictionary = b.receive(resync_frame["data"])
	expect.call("snapshot after resync applies (wolf never landed)",
		got_resync["messages"][0]["mobs"].size() == 2)
	expect.call("entity delta stats counted",
		int(a.stats["entity_deltas_out"]) >= 3
		and int(b.stats["entity_deltas_in"]) >= 3
		and int(b.stats["entity_resyncs"]) >= 1)
	# Stateless to_v1 delta is explicit, never a partial mob_state.
	var stateless := to_v1_messages(remove_decoded)
	expect.call("to_v1 delta explicit with removals",
		stateless[0]["type"] == "entity_delta"
		and stateless[0]["removed"] == [2])
	var auth_frame: Dictionary = a.encode_out(
		{"type": "auth_response", "event": {"kind": 22242}, "name": "x"})
	expect.call("session auth stays v1 text",
		auth_frame["kind"] == "text"
		and JSON.parse_string(auth_frame["data"])["type"] == "auth_response")
	var chunk_frame: Dictionary = a.encode_chunk_out(-3, 12, data, light)
	var got_chunk: Dictionary = b.receive(chunk_frame["data"])
	var store: Dictionary = {}
	expect.call("session chunk frame + apply",
		chunk_frame["kind"] == "binary"
		and got_chunk["messages"][0]["type"] == "chunk_data"
		and apply_chunk_message(store, got_chunk["messages"][0])
		and store[Vector2i(-3, 12)] == data)
	var req_frame: Dictionary = b.encode_out(
		{"type": "chunk_request", "cx": 4, "cz": -1})
	var got_req: Dictionary = a.receive(req_frame["data"])
	expect.call("session chunk_request binary",
		req_frame["kind"] == "binary"
		and got_req["messages"][0]["type"] == "chunk_request"
		and int(got_req["messages"][0]["cx"]) == 4)
	var ping_got: Dictionary = b.receive(encode_ping(77, b.seq_in + 1))
	expect.call("session ping auto-pong",
		ping_got["reply_frames"].size() == 1
		and decode(ping_got["reply_frames"][0]["data"])["type"] == "pong"
		and int(decode(ping_got["reply_frames"][0]["data"])["nonce"]) == 77)
	var bad_got: Dictionary = b.receive("garbage".to_utf8_buffer())
	expect.call("session bad frame isolated",
		not bad_got["ok"] and bad_got["messages"].is_empty())

	# v1-only peer: JSON hello with max 1 settles text, edits as JSON.
	var legacy_peer: RefCounted = script.new()
	legacy_peer.start("legacy-host")
	var legacy_got: Dictionary = legacy_peer.receive(JSON.stringify(
		{"type": "hello", "min_version": 1, "max_version": 1, "caps": 0}
		).to_utf8_buffer())
	expect.call("session v1 peer fallback",
		legacy_peer.negotiated_version == 1 and not legacy_peer.use_binary
		and legacy_got["reply_frames"][0]["kind"] == "text")
	expect.call("session v1 edit is JSON text",
		legacy_peer.encode_out({"type": "edit", "x": 1, "y": 2, "z": 3,
			"block": 4})["kind"] == "text")
	var multi: Dictionary = legacy_peer.encode_edits_out(edits)
	expect.call("session v1 edit batch expands to multi text",
		multi["kind"] == "multi" and multi["frames"].size() == edits.size())
	expect.call("session v1 chunk has no frame",
		legacy_peer.encode_chunk_out(0, 0, data)["kind"] == "none")
	# Silent peer: timeout settles v1 exactly once.
	var silent_peer: RefCounted = script.new()
	silent_peer.start("silent")
	expect.call("session hello timeout",
		not silent_peer.check_timeout(silent_peer.hello_sent_msec + 100)
		and silent_peer.check_timeout(
			silent_peer.hello_sent_msec + HELLO_TIMEOUT_MSEC)
		and silent_peer.negotiated_version == 1
		and not silent_peer.check_timeout(
			silent_peer.hello_sent_msec + HELLO_TIMEOUT_MSEC + 1000))
	return failures
