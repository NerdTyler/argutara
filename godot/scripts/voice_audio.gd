extends RefCounted

# Proximity voice plumbing (v0.23.0 upgrade of main's stub state:
# voice_ptt / voice_muted / voice_blocked + parental voice_off).
#
# OPUS STATUS — bound on desktop, honest elsewhere. Lane B added
# the Rust `opus` crate (opusic-sys builds bundled libopus via
# cmake; no system headers needed) to argutus-gdext:
# opus_available/opus_encode/opus_decode_peer, 24 kbit/s VoIP,
# per-peer decoder state, PLC on empty payload. attach_bridge()
# probes it at runtime: desktop builds with the bridge speak
# codec 1 (Opus); web/Android/Quest have no gdext library and
# keep codec 2, IMA-ADPCM in pure GDScript (4:1, 20 ms frames),
# with codec 0 raw PCM16 as the lossless fallback. A peer sending
# opus to a bridgeless client gets an explicit error, never a
# silent mis-decode. No fake opus anywhere.
#
# Scope: packet format, codecs, capture gating (PTT / VAD / mute /
# deafen / per-peer block+volume / parental), proximity gain+pan,
# per-peer jitter buffer with PLC, rate limiting, wire envelope for
# main's existing WebSocket JSON transport. Mic capture and speaker
# playback nodes stay in main (setup_capture() below builds the
# AudioEffectCapture bus main can poll; Android needs the
# RECORD_AUDIO permission in the export preset — not set today).

# Compile-time: GDScript alone has no opus. Runtime truth is
# opus_available() after attach_bridge(core_bridge).
const OPUS_AVAILABLE := false
const OPUS_STATUS := "opus via Rust gdext bridge on desktop; " \
	+ "ADPCM codec 2 where no bridge exists (web/Android/Quest)."

const CODEC_PCM16 := 0
const CODEC_OPUS := 1 # via Rust bridge; see attach_bridge()
const CODEC_ADPCM := 2
const PACKET_MAGIC := [0x41, 0x56] # "AV"
const PACKET_VERSION := 1
const HEADER_BYTES := 18
const MAX_PACKET_BYTES := 1400 # stay under typical MTU, no frag
const FRAME_MS := 20
const SAMPLE_RATES := {0: 16000, 1: 24000, 2: 48000}
const RANGE_MODES := {"whisper": 8.0, "normal": 32.0, "shout": 64.0}
const MAX_PACKETS_PER_SEC := 60 # 50 fps voice + headroom
const MAX_BYTES_PER_SEC := 32768

# ---------------------------------------------------------------------------
# IMA-ADPCM codec (pure GDScript, standard step/index tables).
# State is per-stream: {predictor, index}; reset on stream start.
# ---------------------------------------------------------------------------
const ADPCM_STEP := [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21,
	23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97,
	107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337,
	371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060,
	1166, 1282, 1411, 1552, 1707, 1878, 2066, 2272, 2499, 2749,
	3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132,
	7845, 8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818,
	18500, 20350, 22385, 24623, 27086, 29794, 32767]
const ADPCM_INDEX := [-1, -1, -1, -1, 2, 4, 6, 8,
	-1, -1, -1, -1, 2, 4, 6, 8]

static func adpcm_new_state() -> Dictionary:
	return {"predictor": 0, "index": 0}

static func _adpcm_step(state: Dictionary, nibble: int) -> int:
	var step := int(ADPCM_STEP[int(state["index"])])
	var diff := step >> 3
	if nibble & 4:
		diff += step
	if nibble & 2:
		diff += step >> 1
	if nibble & 1:
		diff += step >> 2
	var predictor := int(state["predictor"]) \
		+ (-diff if nibble & 8 else diff)
	predictor = clampi(predictor, -32768, 32767)
	state["predictor"] = predictor
	state["index"] = clampi(int(state["index"]) + ADPCM_INDEX[nibble],
		0, ADPCM_STEP.size() - 1)
	return predictor

## samples: PackedFloat32Array mono -1..1. Returns packed nibbles
## (low nibble first), half the sample count in bytes.
static func adpcm_encode(samples: PackedFloat32Array,
		state: Dictionary) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize((samples.size() + 1) / 2)
	for i in range(samples.size()):
		var target := clampi(int(samples[i] * 32767.0), -32768, 32767)
		# Best-of-16 nibble search (encoder-side only; the wire
		# format stays standard IMA-ADPCM). Greedy choice lags badly
		# at stream start when the step size is still adapting.
		var nibble := 0
		var best_err := 1 << 30
		for candidate in range(16):
			var trial := state.duplicate()
			var predicted := _adpcm_step(trial, candidate)
			var err := absi(predicted - target)
			if err < best_err:
				best_err = err
				nibble = candidate
		_adpcm_step(state, nibble)
		if i % 2 == 0:
			out[i / 2] = nibble
		else:
			out[i / 2] = out[i / 2] | (nibble << 4)
	return out

static func adpcm_decode(data: PackedByteArray, sample_count: int,
		state: Dictionary) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(sample_count)
	for i in range(sample_count):
		var byte := data[i / 2] if i / 2 < data.size() else 0
		var nibble := (byte & 0x0F) if i % 2 == 0 else (byte >> 4)
		out[i] = float(_adpcm_step(state, nibble)) / 32767.0
	return out

## Frame payload: 3-byte header (predictor s16 + index u8) + nibbles.
## The predictor is primed to the frame's first sample, which kills
## the stream-start adaptation lag (raw ADPCM from predictor 0
## errors ~0.4 on a loud onset) and makes every 20 ms frame
## independently decodable after packet loss.
static func adpcm_encode_frame(samples: PackedFloat32Array,
		state: Dictionary) -> PackedByteArray:
	if not samples.is_empty():
		state["predictor"] = clampi(int(samples[0] * 32767.0),
			-32768, 32767)
		# Pick the step index from the frame's peak slope: starting
		# at index 0 (step 7) cannot track a loud onset for ~8
		# samples (error ~0.4); the header carries the choice to
		# the decoder, so each frame starts adapted.
		var max_delta := 0
		for i in range(1, samples.size()):
			max_delta = maxi(max_delta, absi(int(
				(samples[i] - samples[i - 1]) * 32767.0)))
		var index := 0
		while index < ADPCM_STEP.size() - 1 \
				and int(ADPCM_STEP[index]) * 3 < max_delta * 2:
			index += 1
		state["index"] = index
	var header := PackedByteArray()
	header.resize(3)
	header.encode_s16(0, int(state["predictor"]))
	header[2] = int(state["index"]) & 0xFF
	return header + adpcm_encode(samples, state)

static func adpcm_decode_frame(payload: PackedByteArray,
		sample_count: int, state: Dictionary) -> PackedFloat32Array:
	if payload.size() < 3:
		var silence := PackedFloat32Array()
		silence.resize(sample_count)
		return silence
	state["predictor"] = payload.decode_s16(0)
	state["index"] = clampi(payload[2], 0, ADPCM_STEP.size() - 1)
	return adpcm_decode(payload.slice(3), sample_count, state)

static func pcm16_encode(samples: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(samples.size() * 2)
	for i in range(samples.size()):
		out.encode_s16(i * 2,
			clampi(int(samples[i] * 32767.0), -32768, 32767))
	return out

static func pcm16_decode(data: PackedByteArray) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(data.size() / 2)
	for i in range(out.size()):
		out[i] = float(data.decode_s16(i * 2)) / 32767.0
	return out

## The honest opus stub: explicit error, never silent PCM relabelled.
static func encode_opus(_samples: PackedFloat32Array,
		_sample_rate: int) -> Dictionary:
	return {"error": "opus " + OPUS_STATUS}

static func decode_opus(_data: PackedByteArray) -> Dictionary:
	return {"error": "opus " + OPUS_STATUS}

# ---------------------------------------------------------------------------
# Packet format (all little-endian):
#  0  magic "AV"        2  version u8       3  codec u8
#  4  flags u8          5  range_mode u8    6  seq u16
#  8  timestamp_ms u32 12  sender_tag u32 (hash of npub, routing only)
# 16  sample_rate_code u8   17  frame_samples_code u8 (samples/10)
# 18  payload...       last 2: FNV-1a checksum u16 over all prior
# flags: bit0 PTT-held, bit1 VAD speech, bit2 stream_start (reset
# decoder state), bit3 muted-heartbeat (no audio, presence only)
# ---------------------------------------------------------------------------
const FLAG_PTT := 1
const FLAG_VAD := 2
const FLAG_STREAM_START := 4
const FLAG_HEARTBEAT := 8

static func sender_tag(npub: String) -> int:
	var h := 2166136261
	for byte in npub.to_utf8_buffer():
		h = ((h ^ byte) * 16777619) & 0xFFFFFFFF
	return h

static func _checksum(data: PackedByteArray, length: int) -> int:
	var h := 2166136261
	for i in range(length):
		h = ((h ^ data[i]) * 16777619) & 0xFFFFFFFF
	return h & 0xFFFF

static func encode_packet(codec: int, payload: PackedByteArray,
		seq: int, timestamp_ms: int, tag: int, sample_rate: int,
		frame_samples: int, flags: int, range_mode: String) -> Dictionary:
	if codec not in [CODEC_PCM16, CODEC_OPUS, CODEC_ADPCM]:
		return {"error": "unknown codec: %d" % codec}
	var rate_code := -1
	for code in SAMPLE_RATES:
		if SAMPLE_RATES[code] == sample_rate:
			rate_code = code
	if rate_code < 0:
		return {"error": "unsupported sample rate: %d" % sample_rate}
	if frame_samples <= 0 or frame_samples > 2550 \
			or frame_samples % 10 != 0:
		return {"error": "frame_samples must be 10..2550 step 10"}
	if HEADER_BYTES + payload.size() + 2 > MAX_PACKET_BYTES:
		return {"error": "packet too large (%d bytes)" % payload.size()}
	var range_code := 1
	match range_mode:
		"whisper": range_code = 0
		"normal": range_code = 1
		"shout": range_code = 2
		_: return {"error": "unknown range mode: " + range_mode}
	var packet := PackedByteArray()
	packet.resize(HEADER_BYTES + payload.size() + 2)
	packet[0] = PACKET_MAGIC[0]
	packet[1] = PACKET_MAGIC[1]
	packet[2] = PACKET_VERSION
	packet[3] = codec
	packet[4] = flags & 0xFF
	packet[5] = range_code
	packet.encode_u16(6, seq & 0xFFFF)
	packet.encode_u32(8, timestamp_ms & 0xFFFFFFFF)
	packet.encode_u32(12, tag & 0xFFFFFFFF)
	packet[16] = rate_code
	packet[17] = frame_samples / 10
	for i in range(payload.size()):
		packet[HEADER_BYTES + i] = payload[i]
	packet.encode_u16(packet.size() - 2,
		_checksum(packet, packet.size() - 2))
	return {"ok": true, "packet": packet}

static func decode_packet(packet: PackedByteArray) -> Dictionary:
	if packet.size() < HEADER_BYTES + 2 \
			or packet.size() > MAX_PACKET_BYTES:
		return {"error": "packet size out of range"}
	if packet[0] != PACKET_MAGIC[0] or packet[1] != PACKET_MAGIC[1]:
		return {"error": "bad magic — not a voice packet"}
	if packet[2] != PACKET_VERSION:
		return {"error": "unsupported packet version: %d" % packet[2]}
	if packet.decode_u16(packet.size() - 2) \
			!= _checksum(packet, packet.size() - 2):
		return {"error": "checksum mismatch — corrupt packet"}
	var codec := packet[3]
	if codec not in [CODEC_PCM16, CODEC_OPUS, CODEC_ADPCM]:
		return {"error": "unknown codec: %d" % codec}
	if not SAMPLE_RATES.has(packet[16]):
		return {"error": "bad sample rate code"}
	var range_mode: String = ["whisper", "normal", "shout"][packet[5]] \
		if packet[5] <= 2 else ""
	if range_mode == "":
		return {"error": "bad range mode code"}
	return {"ok": true, "codec": codec, "flags": packet[4],
		"range_mode": range_mode, "seq": packet.decode_u16(6),
		"timestamp_ms": packet.decode_u32(8),
		"sender_tag": packet.decode_u32(12),
		"sample_rate": SAMPLE_RATES[packet[16]],
		"frame_samples": packet[17] * 10,
		"payload": packet.slice(HEADER_BYTES, packet.size() - 2)}

## Wire envelope for main's JSON-over-WebSocket transport. Binary
## transport can send the packet raw; this is the compatible path.
static func wire_message(packet: PackedByteArray) -> Dictionary:
	return {"type": "voice", "v": PACKET_VERSION,
		"data": Marshalls.raw_to_base64(packet)}

static func parse_wire_message(message: Dictionary) -> Dictionary:
	if str(message.get("type", "")) != "voice":
		return {"error": "not a voice message"}
	var packet := Marshalls.base64_to_raw(str(message.get("data", "")))
	if packet.is_empty():
		return {"error": "empty voice payload"}
	return decode_packet(packet)

# ---------------------------------------------------------------------------
# Capture gating + proximity. State mirrors main's existing vars so
# main can adopt this object without changing its command surface:
# /voice ptt|mute|block <npub> maps 1:1 onto the setters below.
# ---------------------------------------------------------------------------
var ptt_enabled := false # false = open mic w/ VAD; true = hold to talk
var ptt_held := false
var mic_muted := false
var deafened := false
var parental_voice_off := false
var range_mode := "normal"
var blocked: Dictionary = {} # npub -> true
var peer_muted: Dictionary = {} # npub -> true
var peer_volume: Dictionary = {} # npub -> 0..2
var vad_threshold := 0.02 # RMS
var _vad_hangover := 0
var _seq := 0
var _encode_state := adpcm_new_state()
var _stream_started := false

func set_ptt(enabled: bool) -> void:
	ptt_enabled = enabled
	if not enabled:
		ptt_held = false

func set_ptt_held(held: bool) -> void:
	ptt_held = held

func set_muted(muted: bool) -> void:
	mic_muted = muted

func block_peer(npub: String) -> void:
	blocked[npub] = true
	_jitter.erase(npub)

func unblock_peer(npub: String) -> void:
	blocked.erase(npub)

func set_peer_volume(npub: String, volume: float) -> void:
	peer_volume[npub] = clampf(volume, 0.0, 2.0)

static func frame_rms(samples: PackedFloat32Array) -> float:
	if samples.is_empty():
		return 0.0
	var sum := 0.0
	for s in samples:
		sum += s * s
	return sqrt(sum / float(samples.size()))

## Gate one captured frame. Returns {send, reason, vad}: the caller
## encodes only when send is true. Mute/parental are hard stops;
## PTT mode needs the key held; open-mic needs VAD + hangover so
## word tails are not clipped.
func gate_frame(samples: PackedFloat32Array) -> Dictionary:
	if parental_voice_off:
		return {"send": false, "reason": "parental_voice_off", "vad": false}
	if mic_muted:
		return {"send": false, "reason": "muted", "vad": false}
	if deafened:
		return {"send": false, "reason": "deafened", "vad": false}
	var rms := frame_rms(samples)
	var speech := rms >= vad_threshold
	if speech:
		_vad_hangover = 10 # 200 ms at 20 ms frames
	elif _vad_hangover > 0:
		_vad_hangover -= 1
	if ptt_enabled:
		if not ptt_held:
			_stream_started = false
			return {"send": false, "reason": "ptt_released", "vad": speech}
		return {"send": true, "reason": "ptt", "vad": speech}
	if speech or _vad_hangover > 0:
		return {"send": true, "reason": "vad", "vad": speech}
	_stream_started = false
	return {"send": false, "reason": "silence", "vad": false}

## Attach the Rust core bridge (main's core_bridge) if it carries
## the opus binding. Returns true when opus is live. Safe with
## null / older bridge binaries (no opus methods): stays ADPCM.
var _bridge: RefCounted = null
func attach_bridge(bridge: RefCounted) -> bool:
	_bridge = bridge if bridge != null \
		and bridge.has_method("opus_encode") \
		and bridge.has_method("opus_decode_peer") else null
	return opus_available()

func opus_available() -> bool:
	return _bridge != null and bool(_bridge.opus_available())

func preferred_codec() -> int:
	return CODEC_OPUS if opus_available() else CODEC_ADPCM

## Encode one gated frame into a packet. codec -1 = preferred
## (opus with bridge, ADPCM without); an explicit opus request
## without a bridge is an explicit error, and an opus encode
## failure falls back to ADPCM for that frame rather than
## dropping speech. Stream-start resets codec state both ends.
func encode_frame(samples: PackedFloat32Array, sample_rate: int,
		own_npub: String, timestamp_ms: int,
		codec: int = -1) -> Dictionary:
	if codec == -1:
		codec = preferred_codec()
	if codec == CODEC_OPUS and not opus_available():
		return encode_opus(samples, sample_rate)
	var flags := 0
	if ptt_enabled and ptt_held:
		flags |= FLAG_PTT
	if frame_rms(samples) >= vad_threshold:
		flags |= FLAG_VAD
	if not _stream_started:
		_encode_state = adpcm_new_state()
		if opus_available() and _bridge.has_method("opus_reset_encoder"):
			_bridge.opus_reset_encoder()
		flags |= FLAG_STREAM_START
		_stream_started = true
	var payload: PackedByteArray
	if codec == CODEC_OPUS:
		payload = _bridge.opus_encode(samples, sample_rate)
		if payload.is_empty():
			codec = CODEC_ADPCM # bridge hiccup: speech still goes out
			payload = adpcm_encode_frame(samples, _encode_state)
	elif codec == CODEC_ADPCM:
		payload = adpcm_encode_frame(samples, _encode_state)
	else:
		payload = pcm16_encode(samples)
	_seq = (_seq + 1) & 0xFFFF
	return encode_packet(codec, payload, _seq, timestamp_ms,
		sender_tag(own_npub), sample_rate, samples.size(), flags,
		range_mode)

## Proximity mix for one peer: distance attenuation to the range
## mode's radius, stereo pan from relative bearing, per-peer
## volume, block/mute/deafen/parental as hard zeros. Occlusion is
## main's raycast result (0 clear .. 1 fully blocked) as a scalar.
func proximity_mix(peer_npub: String, listener_pos: Vector3,
		listener_yaw: float, peer_pos: Vector3,
		peer_range_mode: String = "normal",
		occlusion: float = 0.0) -> Dictionary:
	var silent := {"gain": 0.0, "pan": 0.0, "audible": false,
		"distance": listener_pos.distance_to(peer_pos)}
	if parental_voice_off or deafened or blocked.has(peer_npub) \
			or peer_muted.get(peer_npub, false):
		silent["reason"] = "blocked_or_muted"
		return silent
	var radius := float(RANGE_MODES.get(peer_range_mode, 32.0))
	var dist := listener_pos.distance_to(peer_pos)
	if dist >= radius:
		silent["reason"] = "out_of_range"
		return silent
	# Smooth rolloff: full gain inside 2 m, cosine to zero at radius.
	var t := clampf((dist - 2.0) / maxf(radius - 2.0, 0.01), 0.0, 1.0)
	var gain := 0.5 + 0.5 * cos(t * PI)
	gain *= 1.0 - clampf(occlusion, 0.0, 1.0) * 0.8
	gain *= float(peer_volume.get(peer_npub, 1.0))
	var to_peer := peer_pos - listener_pos
	to_peer.y = 0.0
	# main.gd movement convention: forward=(-sin,-cos), right=(cos,-sin)
	var right := Vector3(cos(listener_yaw), 0.0, -sin(listener_yaw))
	var pan := clampf(to_peer.normalized().dot(right), -1.0, 1.0) \
		* clampf(dist / 4.0, 0.0, 1.0) # no hard pan at point blank
	return {"gain": gain, "pan": pan, "audible": gain > 0.001,
		"distance": dist, "reason": "ok"}

# ---------------------------------------------------------------------------
# Per-peer jitter buffer. Holds decoded-ready packets by seq,
# releases in order at a target depth, conceals loss with faded
# repeat (PLC), drops late/duplicate/flood. Seq is u16; comparison
# uses signed wrap distance so 65535 -> 0 is in-order.
# ---------------------------------------------------------------------------
const JITTER_TARGET_FRAMES := 3 # 60 ms
const JITTER_MAX_FRAMES := 12
var _jitter: Dictionary = {} # npub -> peer state
var _rate: Dictionary = {} # npub -> {window_start_ms, packets, bytes}

static func _seq_delta(a: int, b: int) -> int:
	# Signed distance a-b in u16 wrap space.
	return ((a - b + 32768) & 0xFFFF) - 32768

func _peer_state(npub: String) -> Dictionary:
	if not _jitter.has(npub):
		_jitter[peer_key(npub)] = {"buffer": {}, "next_seq": -1,
			"decode_state": adpcm_new_state(), "last_frame":
			PackedFloat32Array(), "stats": {"received": 0, "lost": 0,
			"late": 0, "duplicates": 0, "underruns": 0, "plc": 0}}
	return _jitter[peer_key(npub)]

static func peer_key(npub: String) -> String:
	return npub

## Ingest one decoded packet dict (from decode_packet). Enforces
## block list + per-peer rate limit before it touches the buffer.
func jitter_push(peer_npub: String, packet: Dictionary,
		now_ms: int) -> Dictionary:
	if blocked.has(peer_npub) or parental_voice_off:
		return {"error": "blocked"}
	if packet.has("error"):
		return packet
	if int(packet["codec"]) == CODEC_OPUS and not opus_available():
		return decode_opus(packet["payload"]) # no bridge: honest error
	# Rate limit: fixed 1 s window per peer.
	var rate: Dictionary = _rate.get(peer_npub,
		{"window_start_ms": now_ms, "packets": 0, "bytes": 0})
	if now_ms - int(rate["window_start_ms"]) >= 1000:
		rate = {"window_start_ms": now_ms, "packets": 0, "bytes": 0}
	rate["packets"] = int(rate["packets"]) + 1
	rate["bytes"] = int(rate["bytes"]) \
		+ HEADER_BYTES + (packet["payload"] as PackedByteArray).size()
	_rate[peer_npub] = rate
	if int(rate["packets"]) > MAX_PACKETS_PER_SEC \
			or int(rate["bytes"]) > MAX_BYTES_PER_SEC:
		return {"error": "rate_limited"}
	var state := _peer_state(peer_npub)
	var seq := int(packet["seq"])
	if int(packet["flags"]) & FLAG_STREAM_START:
		state["buffer"] = {}
		state["next_seq"] = seq
		state["decode_state"] = adpcm_new_state()
	if int(state["next_seq"]) == -1:
		state["next_seq"] = seq
	var delta := _seq_delta(seq, int(state["next_seq"]))
	if delta < 0:
		state["stats"]["late"] = int(state["stats"]["late"]) + 1
		return {"error": "late"}
	if state["buffer"].has(seq):
		state["stats"]["duplicates"] = int(state["stats"]["duplicates"]) + 1
		return {"error": "duplicate"}
	if delta > JITTER_MAX_FRAMES * 2:
		# Sender jumped (reconnect/new stream without flag): resync
		# rather than conceal a huge gap.
		state["buffer"] = {}
		state["next_seq"] = seq
		state["decode_state"] = adpcm_new_state()
	state["buffer"][seq] = packet
	state["stats"]["received"] = int(state["stats"]["received"]) + 1
	return {"ok": true, "buffered": state["buffer"].size()}

## Pop the next frame to play for a peer. Returns {samples, kind}
## kind = audio | plc | silence. Caller ticks this every FRAME_MS
## per audible peer and mixes with proximity_mix gain/pan.
func jitter_pop(peer_npub: String, frame_samples: int = 320) -> Dictionary:
	var state := _peer_state(peer_npub)
	var buffer: Dictionary = state["buffer"]
	var next_seq := int(state["next_seq"])
	if next_seq == -1 or (buffer.is_empty()
			and (state["last_frame"] as PackedFloat32Array).is_empty()):
		state["stats"]["underruns"] = int(state["stats"]["underruns"]) + 1
		var silence := PackedFloat32Array()
		silence.resize(frame_samples)
		return {"samples": silence, "kind": "silence"}
	if buffer.has(next_seq):
		var packet: Dictionary = buffer[next_seq]
		buffer.erase(next_seq)
		state["next_seq"] = (next_seq + 1) & 0xFFFF
		var samples: PackedFloat32Array
		if int(packet["codec"]) == CODEC_OPUS and opus_available():
			samples = _bridge.opus_decode_peer(sender_tag(peer_npub),
				packet["payload"], int(packet["sample_rate"]),
				int(packet["frame_samples"]))
			if samples.is_empty(): # corrupt frame: conceal, don't click
				samples = PackedFloat32Array()
				samples.resize(int(packet["frame_samples"]))
		elif int(packet["codec"]) == CODEC_ADPCM:
			samples = adpcm_decode_frame(packet["payload"],
				int(packet["frame_samples"]), state["decode_state"])
		else:
			samples = pcm16_decode(packet["payload"])
		state["last_frame"] = samples
		return {"samples": samples, "kind": "audio",
			"seq": next_seq, "range_mode": packet["range_mode"]}
	# Missing seq but later packets buffered: conceal one frame and
	# advance; if nothing buffered at all, underrun silence (do not
	# advance — sender may just be between phrases).
	if not buffer.is_empty():
		state["next_seq"] = (next_seq + 1) & 0xFFFF
		state["stats"]["lost"] = int(state["stats"]["lost"]) + 1
		state["stats"]["plc"] = int(state["stats"]["plc"]) + 1
		var last: PackedFloat32Array = state["last_frame"]
		var plc := PackedFloat32Array()
		plc.resize(frame_samples)
		for i in range(mini(frame_samples, last.size())):
			plc[i] = last[i] * 0.7 # faded repeat, no click
		state["last_frame"] = plc
		return {"samples": plc, "kind": "plc", "seq": next_seq}
	state["stats"]["underruns"] = int(state["stats"]["underruns"]) + 1
	var silence2 := PackedFloat32Array()
	silence2.resize(frame_samples)
	return {"samples": silence2, "kind": "silence"}

func jitter_stats(peer_npub: String) -> Dictionary:
	if not _jitter.has(peer_npub):
		return {"received": 0, "lost": 0, "late": 0, "duplicates": 0,
			"underruns": 0, "plc": 0, "buffered": 0}
	var state: Dictionary = _jitter[peer_npub]
	var stats: Dictionary = state["stats"].duplicate()
	stats["buffered"] = state["buffer"].size()
	return stats

func jitter_target_ms() -> int:
	return JITTER_TARGET_FRAMES * FRAME_MS

# ---------------------------------------------------------------------------
# Voice session + mixer: the live loop main ticks. Peers register
# with position/range (player_state already carries both); inbound
# wire messages land in jitter buffers; mix_frame() pops one
# 20 ms frame per audible peer, applies proximity gain + equal-
# power pan, soft-clips, and reports who is speaking for HUD
# indicators. Outbound: push_capture() gates + encodes one mic
# frame into a wire message ({} = gated out, send nothing).
# ---------------------------------------------------------------------------
var peers: Dictionary = {} # npub -> {pos, range_mode, last_seen_ms, speaking_until_ms}
var master_volume := 1.0
const PEER_TIMEOUT_MS := 15000

func update_peer(npub: String, pos: Vector3,
		peer_range_mode: String = "normal", now_ms: int = 0) -> void:
	var peer: Dictionary = peers.get(npub, {})
	peer["pos"] = pos
	peer["range_mode"] = peer_range_mode
	if now_ms > 0:
		peer["last_seen_ms"] = now_ms
	peers[npub] = peer

func remove_peer(npub: String) -> void:
	peers.erase(npub)
	_jitter.erase(npub)
	_rate.erase(npub)

func prune_peers(now_ms: int) -> Array:
	var gone: Array = []
	for npub in peers.keys():
		var seen := int(peers[npub].get("last_seen_ms", 0))
		if seen > 0 and now_ms - seen > PEER_TIMEOUT_MS:
			gone.append(npub)
	for npub in gone:
		remove_peer(npub)
	return gone

func speaking_peers(now_ms: int) -> Array:
	var out: Array = []
	for npub in peers:
		if int(peers[npub].get("speaking_until_ms", 0)) > now_ms:
			out.append(npub)
	out.sort()
	return out

## One captured mic frame in, wire message out (or {} when gated:
## muted / PTT released / silence / parental). Main sends the
## returned dict through its existing JSON transport.
func push_capture(samples: PackedFloat32Array, sample_rate: int,
		own_npub: String, now_ms: int) -> Dictionary:
	var gate := gate_frame(samples)
	if not bool(gate["send"]):
		return {}
	var made := encode_frame(samples, sample_rate, own_npub, now_ms)
	if made.has("error"):
		return {}
	return wire_message(made["packet"])

## One inbound wire message: register/refresh the peer, buffer
## the packet. Returns jitter_push result ({ok} / {error}).
func receive_voice(message: Dictionary, peer_npub: String,
		peer_pos: Vector3, now_ms: int,
		peer_range_mode: String = "normal") -> Dictionary:
	var packet := parse_wire_message(message)
	if packet.has("error"):
		return packet
	update_peer(peer_npub, peer_pos, peer_range_mode, now_ms)
	var result := jitter_push(peer_npub, packet, now_ms)
	if result.has("ok") and int(packet["flags"]) & FLAG_VAD:
		peers[peer_npub]["speaking_until_ms"] = now_ms + 300
	return result

## Mix one 20 ms stereo frame for the listener. Peers with no
## buffered audio contribute silence (jitter_pop PLC/underrun),
## inaudible peers are skipped without consuming their buffer
## beyond one pop so a peer walking into range is not seconds
## behind. Soft clip keeps stacked shouters from hard-clipping.
func mix_frame(listener_pos: Vector3, listener_yaw: float,
		frame_samples: int = 320, now_ms: int = 0) -> Dictionary:
	var stereo := PackedVector2Array()
	stereo.resize(frame_samples)
	var active := 0
	for npub in peers.keys():
		var peer: Dictionary = peers[npub]
		var mix := proximity_mix(npub, listener_pos, listener_yaw,
			peer.get("pos", listener_pos),
			str(peer.get("range_mode", "normal")))
		var popped := jitter_pop(npub, frame_samples)
		if not bool(mix["audible"]) \
				or str(popped["kind"]) == "silence":
			continue
		active += 1
		var gain := float(mix["gain"]) * master_volume
		# Equal-power pan: pan -1..1 -> L/R gains on a quarter arc.
		var angle := (float(mix["pan"]) + 1.0) * PI / 4.0
		var gain_l := gain * cos(angle) * sqrt(2.0)
		var gain_r := gain * sin(angle) * sqrt(2.0)
		var samples: PackedFloat32Array = popped["samples"]
		for i in range(mini(frame_samples, samples.size())):
			stereo[i] += Vector2(samples[i] * gain_l,
				samples[i] * gain_r)
	for i in range(frame_samples):
		stereo[i] = Vector2(tanh(stereo[i].x), tanh(stereo[i].y))
	return {"stereo": stereo, "active": active,
		"speaking": speaking_peers(now_ms)}

## Playback node main adds to the tree: generator stream the
## mixer feeds every 20 ms. 16 kHz matches the capture rate;
## opus peers at other rates still decode to frame_samples at
## their rate — main should capture/send at one rate (16 kHz).
static func make_playback(parent: Node,
		sample_rate: int = 16000) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = sample_rate
	generator.buffer_length = 0.25
	player.stream = generator
	player.name = "VoicePlayback"
	parent.add_child(player)
	player.play()
	return player

static func feed_playback(player: AudioStreamPlayer,
		stereo: PackedVector2Array) -> bool:
	if player == null or not player.playing:
		return false
	var playback := player.get_stream_playback() \
		as AudioStreamGeneratorPlayback
	if playback == null \
			or playback.get_frames_available() < stereo.size():
		return false
	return playback.push_buffer(stereo)

## Capture node main adds to the tree (mic -> VoiceCapture bus).
## Caller polls the returned capture effect each frame and hands
## mono frames to push_capture(). Permission prompts are the
## platform's (RECORD_AUDIO / getUserMedia gesture).
static func make_capture(parent: Node) -> Dictionary:
	var bus := setup_capture_bus()
	var player := AudioStreamPlayer.new()
	player.stream = AudioStreamMicrophone.new()
	player.bus = str(bus["bus"])
	player.name = "VoiceCapturePlayer"
	parent.add_child(player)
	player.play()
	bus["player"] = player
	return bus

# ---------------------------------------------------------------------------
# Capture capability probe / bus setup for main. Does not open the
# mic itself: main adds an AudioStreamPlayer with
# AudioStreamMicrophone on the returned bus and polls the capture
# effect. Honest about platform permission requirements.
# ---------------------------------------------------------------------------
static func capture_capability() -> Dictionary:
	return {"opus": OPUS_AVAILABLE, "opus_status": OPUS_STATUS,
		"codec": "adpcm", "frame_ms": FRAME_MS,
		"sample_rates": SAMPLE_RATES.values(),
		"android_permission": "RECORD_AUDIO (export preset must add it)",
		"web": "getUserMedia via Godot mic stream; user gesture required",
		"quest": "RECORD_AUDIO + OpenXR audio; same ADPCM path"}

static func setup_capture_bus(bus_name: String = "VoiceCapture") -> Dictionary:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx == -1:
		AudioServer.add_bus()
		idx = AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_mute(idx, true) # capture only, no monitor
	var capture: AudioEffectCapture = null
	for i in range(AudioServer.get_bus_effect_count(idx)):
		if AudioServer.get_bus_effect(idx, i) is AudioEffectCapture:
			capture = AudioServer.get_bus_effect(idx, i)
	if capture == null:
		capture = AudioEffectCapture.new()
		AudioServer.add_bus_effect(idx, capture)
	return {"ok": true, "bus": bus_name, "bus_index": idx,
		"capture": capture,
		"note": "main: AudioStreamPlayer(stream=AudioStreamMicrophone, "
			+ "bus=VoiceCapture).play(); poll capture.get_buffer()"}

# ---------------------------------------------------------------------------
# Selftest: codec quality, packet round-trip, gating, proximity,
# jitter reorder/loss/PLC/wrap, rate limit, honest opus error.
# ---------------------------------------------------------------------------
static func _tone(samples: int, freq: float, rate: int,
		amp: float = 0.5) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(samples)
	for i in range(samples):
		out[i] = sin(TAU * freq * float(i) / float(rate)) * amp
	return out

static func selftest() -> Array:
	var failures: Array = []
	# ADPCM round-trip: 16 kHz 20 ms frame, error bounded, 4:1 size.
	var frame := _tone(320, 440.0, 16000)
	var enc_state := adpcm_new_state()
	var encoded := adpcm_encode(frame, enc_state)
	if encoded.size() != 160:
		failures.append("adpcm size wrong: %d" % encoded.size())
	var framed := adpcm_encode_frame(frame, adpcm_new_state())
	var decoded := adpcm_decode_frame(framed, 320, adpcm_new_state())
	var max_err := 0.0
	for i in range(320):
		max_err = maxf(max_err, absf(decoded[i] - frame[i]))
	if max_err > 0.15:
		failures.append("adpcm error too high: %.3f" % max_err)
	# Stream continuity: second frame decodes in step.
	var frame2 := _tone(320, 440.0, 16000)
	var enc2 := adpcm_encode(frame2, enc_state)
	var dec_state := adpcm_new_state()
	adpcm_decode(encoded, 320, dec_state)
	var decoded2 := adpcm_decode(enc2, 320, dec_state)
	if frame_rms(decoded2) < 0.1:
		failures.append("adpcm stream continuity lost")
	# PCM16 exact-ish round-trip.
	var pcm := pcm16_decode(pcm16_encode(frame))
	if absf(pcm[100] - frame[100]) > 0.001:
		failures.append("pcm16 round-trip wrong")
	# Opus honesty: no bridge -> explicit error on encode_frame,
	# but packet framing itself carries codec 1 payloads fine.
	if OPUS_AVAILABLE or not encode_opus(frame, 48000).has("error"):
		failures.append("opus stub not honest")
	var opus_framed := encode_packet(CODEC_OPUS,
		PackedByteArray([1, 2]), 1, 0, 7, 48000, 960, 0, "normal")
	if opus_framed.has("error") or int(decode_packet(
			opus_framed["packet"])["codec"]) != CODEC_OPUS:
		failures.append("opus packet framing broken")
	# Packet round-trip + corruption + wire envelope.
	var va: Variant = load("res://scripts/voice_audio.gd").new()
	var made: Dictionary = va.encode_frame(frame, 16000, "npub1test", 12345)
	if made.has("error"):
		failures.append("encode_frame failed: " + str(made))
		return failures
	var packet: PackedByteArray = made["packet"]
	var parsed := decode_packet(packet)
	if parsed.has("error") or int(parsed["codec"]) != CODEC_ADPCM \
			or int(parsed["frame_samples"]) != 320 \
			or int(parsed["sample_rate"]) != 16000 \
			or int(parsed["sender_tag"]) != sender_tag("npub1test"):
		failures.append("packet round-trip wrong: " + str(parsed))
	var corrupt := packet.duplicate()
	corrupt[20] = corrupt[20] ^ 0xFF
	if not decode_packet(corrupt).has("error"):
		failures.append("corrupt packet accepted")
	if not decode_packet(PackedByteArray([1, 2, 3])).has("error"):
		failures.append("garbage packet accepted")
	var wire := parse_wire_message(wire_message(packet))
	if wire.has("error") or int(wire["seq"]) != int(parsed["seq"]):
		failures.append("wire envelope round-trip wrong")
	# Gating: mute/parental hard stop, PTT, VAD silence.
	va.set_muted(true)
	if bool(va.gate_frame(frame)["send"]):
		failures.append("muted frame sent")
	va.set_muted(false)
	va.parental_voice_off = true
	if bool(va.gate_frame(frame)["send"]):
		failures.append("parental-off frame sent")
	va.parental_voice_off = false
	va.set_ptt(true)
	if bool(va.gate_frame(frame)["send"]):
		failures.append("ptt frame sent without key held")
	va.set_ptt_held(true)
	if not bool(va.gate_frame(frame)["send"]):
		failures.append("ptt held frame not sent")
	va.set_ptt(false)
	var silence := PackedFloat32Array()
	silence.resize(320)
	va._vad_hangover = 0
	if bool(va.gate_frame(silence)["send"]):
		failures.append("silence sent in open-mic mode")
	# Proximity: monotonic falloff, range gate, block, pan sign.
	var near: Dictionary = va.proximity_mix("npub1peer",
		Vector3.ZERO, 0.0, Vector3(0, 0, -3))
	var far: Dictionary = va.proximity_mix("npub1peer",
		Vector3.ZERO, 0.0, Vector3(0, 0, -20))
	var out: Dictionary = va.proximity_mix("npub1peer",
		Vector3.ZERO, 0.0, Vector3(0, 0, -40))
	if not (float(near["gain"]) > float(far["gain"])
			and float(far["gain"]) > 0.0 and not bool(out["audible"])):
		failures.append("proximity falloff wrong")
	var right: Dictionary = va.proximity_mix("npub1peer",
		Vector3.ZERO, 0.0, Vector3(10, 0, 0))
	var left: Dictionary = va.proximity_mix("npub1peer",
		Vector3.ZERO, 0.0, Vector3(-10, 0, 0))
	if float(right["pan"]) <= 0.0 or float(left["pan"]) >= 0.0:
		failures.append("proximity pan sign wrong: %s %s" % [right, left])
	va.block_peer("npub1peer")
	if bool(va.proximity_mix("npub1peer", Vector3.ZERO, 0.0,
			Vector3(0, 0, -3))["audible"]):
		failures.append("blocked peer audible")
	va.unblock_peer("npub1peer")
	# Jitter: reorder, loss+PLC, duplicate, late, seq wrap.
	var vb: Variant = load("res://scripts/voice_audio.gd").new()
	var mk := func(seq: int) -> Dictionary:
		var p := encode_packet(CODEC_ADPCM,
			adpcm_encode(frame, adpcm_new_state()), seq, seq * 20,
			sender_tag("npub1peer"), 16000, 320,
			FLAG_STREAM_START if seq == 10 else 0, "normal")
		return decode_packet(p["packet"])
	vb.jitter_push("npub1peer", mk.call(10), 0)
	vb.jitter_push("npub1peer", mk.call(12), 20) # 11 missing, 12 early
	vb.jitter_push("npub1peer", mk.call(11), 40) # reorder fills gap
	if str(vb.jitter_pop("npub1peer")["kind"]) != "audio" \
			or str(vb.jitter_pop("npub1peer")["kind"]) != "audio" \
			or str(vb.jitter_pop("npub1peer")["kind"]) != "audio":
		failures.append("jitter reorder playback wrong")
	vb.jitter_push("npub1peer", mk.call(14), 60) # 13 lost
	if str(vb.jitter_pop("npub1peer")["kind"]) != "plc":
		failures.append("jitter loss not concealed with PLC")
	if str(vb.jitter_pop("npub1peer")["kind"]) != "audio":
		failures.append("jitter did not resume after PLC")
	if not vb.jitter_push("npub1peer", mk.call(14), 80).has("error"):
		failures.append("late/duplicate packet accepted")
	var stats: Dictionary = vb.jitter_stats("npub1peer")
	if int(stats["lost"]) != 1 or int(stats["received"]) != 4:
		failures.append("jitter stats wrong: " + str(stats))
	# Seq wrap 65535 -> 0 stays in order.
	var vc: Variant = load("res://scripts/voice_audio.gd").new()
	var mkw := func(seq: int) -> Dictionary:
		var p := encode_packet(CODEC_ADPCM,
			adpcm_encode(frame, adpcm_new_state()), seq, 0,
			sender_tag("npub1peer"), 16000, 320,
			FLAG_STREAM_START if seq == 65535 else 0, "normal")
		return decode_packet(p["packet"])
	vc.jitter_push("npub1peer", mkw.call(65535), 0)
	vc.jitter_push("npub1peer", mkw.call(0), 20)
	vc.jitter_push("npub1peer", mkw.call(1), 40)
	if str(vc.jitter_pop("npub1peer")["kind"]) != "audio" \
			or str(vc.jitter_pop("npub1peer")["kind"]) != "audio" \
			or str(vc.jitter_pop("npub1peer")["kind"]) != "audio":
		failures.append("jitter seq wrap wrong")
	# Rate limit: flood in one window gets cut.
	var vd: Variant = load("res://scripts/voice_audio.gd").new()
	var limited := false
	for i in range(MAX_PACKETS_PER_SEC + 5):
		var r: Dictionary = vd.jitter_push("npub1flood", mk.call(100 + i), 0)
		if str(r.get("error", "")) == "rate_limited":
			limited = true
	if not limited:
		failures.append("voice flood not rate limited")
	# Blocked peer packets never enter the buffer.
	vd.block_peer("npub1flood")
	if not vd.jitter_push("npub1flood", mk.call(500), 2000).has("error"):
		failures.append("blocked peer packet buffered")
	# --- Session + mixer + opus bridge routing ---
	# Fake bridge with PCM payloads proves codec routing; the real
	# opus codec is proven by the Rust gdext test (cargo test).
	var fake := _FakeOpusBridge.new()
	var sender: Variant = load("res://scripts/voice_audio.gd").new()
	if sender.opus_available() \
			or not sender.encode_frame(frame, 16000, "npub1me", 0,
				CODEC_OPUS).has("error"):
		failures.append("opus encode without bridge not refused")
	if not sender.attach_bridge(fake) or not sender.opus_available() \
			or sender.preferred_codec() != CODEC_OPUS:
		failures.append("opus bridge attach failed")
	sender.set_ptt(true)
	sender.set_ptt_held(true)
	var opus_wire: Dictionary = sender.push_capture(frame, 16000,
		"npub1me", 1000)
	if opus_wire.is_empty() or int(parse_wire_message(opus_wire)["codec"]) \
			!= CODEC_OPUS:
		failures.append("push_capture did not emit opus wire message")
	sender.set_muted(true)
	if not sender.push_capture(frame, 16000, "npub1me", 1020).is_empty():
		failures.append("muted push_capture emitted audio")
	sender.set_muted(false)
	# Receiver with bridge: opus lands, mixes with pan by position.
	var receiver: Variant = load("res://scripts/voice_audio.gd").new()
	receiver.attach_bridge(_FakeOpusBridge.new())
	var got: Dictionary = receiver.receive_voice(opus_wire, "npub1right",
		Vector3(6, 0, 0), 1000)
	if got.has("error"):
		failures.append("receive_voice opus failed: " + str(got))
	var mixed: Dictionary = receiver.mix_frame(Vector3.ZERO, 0.0,
		320, 1000)
	var stereo: PackedVector2Array = mixed["stereo"]
	var energy_l := 0.0
	var energy_r := 0.0
	for v in stereo:
		energy_l += v.x * v.x
		energy_r += v.y * v.y
	if int(mixed["active"]) != 1 or energy_r <= energy_l \
			or energy_r <= 0.0:
		failures.append("mixer pan/energy wrong: L=%.3f R=%.3f %s" % [
			energy_l, energy_r, str(mixed["active"])])
	if "npub1right" not in mixed["speaking"]:
		failures.append("speaking peer not reported")
	# Bridgeless receiver refuses opus explicitly.
	var deaf: Variant = load("res://scripts/voice_audio.gd").new()
	if not deaf.receive_voice(opus_wire, "npub1right",
			Vector3(6, 0, 0), 1000).has("error"):
		failures.append("bridgeless receiver accepted opus")
	# Out-of-range peer mixes silent; stale peers prune.
	receiver.update_peer("npub1far", Vector3(0, 0, -100), "normal", 1000)
	var mixed2: Dictionary = receiver.mix_frame(Vector3.ZERO, 0.0,
		320, 1000)
	if int(mixed2["active"]) != 0:
		failures.append("far/silent peers counted active")
	if receiver.prune_peers(1000 + PEER_TIMEOUT_MS + 1).size() != 2 \
			or not receiver.peers.is_empty():
		failures.append("peer prune wrong")
	return failures

## Selftest-only bridge double: PCM16 payloads, same method shape
## as ArgutusCore's opus binding.
class _FakeOpusBridge:
	extends RefCounted
	func opus_available() -> bool:
		return true
	func opus_reset_encoder() -> void:
		pass
	func opus_encode(samples: PackedFloat32Array,
			_sample_rate: int) -> PackedByteArray:
		var out := PackedByteArray()
		out.resize(samples.size() * 2)
		for i in range(samples.size()):
			out.encode_s16(i * 2,
				clampi(int(samples[i] * 32767.0), -32768, 32767))
		return out
	func opus_decode_peer(_peer: int, data: PackedByteArray,
			_sample_rate: int,
			frame_samples: int) -> PackedFloat32Array:
		var out := PackedFloat32Array()
		out.resize(frame_samples)
		for i in range(mini(frame_samples, data.size() / 2)):
			out[i] = float(data.decode_s16(i * 2)) / 32767.0
		return out
