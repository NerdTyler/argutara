class_name NostrIdentity
extends RefCounted
## Nostr identity crypto in pure GDScript (Godot 4.8, no addons).
##
## Provides bech32 npub encode/decode, secp256k1 x-only public key
## derivation, BIP340 Schnorr sign/verify, and Nostr event id/sign/verify.
##
## Big integers are 16 x 16-bit limbs (little-endian, PackedInt64Array),
## so every intermediate product fits comfortably in GDScript's signed
## 64-bit ints. Modular multiplication uses the fold identity
## 2^256 == (2^256 - m) (mod m), which is fast for both the field
## prime p (2^256 - p is 33 bits) and the curve order n (~129 bits).
##
## SECURITY NOTE: this is a correctness-first implementation, NOT
## constant-time. Do not use it where timing side channels matter.
## Private keys passed here are the caller's responsibility to guard.

const _P_HEX := "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F"
const _N_HEX := "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141"
const _KP_HEX := "1000003D1" # 2^256 - p = 2^32 + 977
const _KN_HEX := "14551231950B75FC4402DA1732FC9BEBF" # 2^256 - n
const _GX_HEX := "79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798"
const _GY_HEX := "483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8"
const _BECH32_CHARSET := "qpzry9x8gf2tvdw0s3jn54khce6mua7l"

static var _const_cache: Dictionary = {}

# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## 32-byte private key hex -> 32-byte x-only public key hex ("" if invalid).
static func pubkey_from_privkey(privkey_hex: String) -> String:
	var d := _scalar_from_hex(privkey_hex)
	if d.is_empty():
		return ""
	var point := _to_affine(_scalar_mul(d, _const("gx"), _const("gy")))
	if point.is_empty():
		return ""
	return _big_to_hex(point[0])

## 64-char pubkey hex -> npub1... ("" if invalid).
static func npub_from_pubkey_hex(pubkey_hex: String) -> String:
	var bytes := _hex_to_bytes(pubkey_hex)
	if bytes.size() != 32:
		return ""
	return _bech32_encode("npub", bytes)

## npub1... -> 64-char pubkey hex ("" if invalid / bad checksum).
static func pubkey_hex_from_npub(npub: String) -> String:
	var decoded := _bech32_decode(npub)
	if decoded.is_empty() or decoded[0] != "npub":
		return ""
	var bytes: PackedByteArray = decoded[1]
	if bytes.size() != 32:
		return ""
	return bytes.hex_encode()

## nsec1... -> 64-char privkey hex ("" if invalid / bad checksum).
## Callers must treat the result as a secret: sign locally, never send it.
static func privkey_hex_from_nsec(nsec: String) -> String:
	var decoded := _bech32_decode(nsec.strip_edges())
	if decoded.is_empty() or decoded[0] != "nsec":
		return ""
	var bytes: PackedByteArray = decoded[1]
	if bytes.size() != 32:
		return ""
	return bytes.hex_encode()

## 64-char privkey hex -> nsec1... ("" if invalid).
static func nsec_from_privkey_hex(privkey_hex: String) -> String:
	var bytes := _hex_to_bytes(privkey_hex)
	if bytes.size() != 32:
		return ""
	return _bech32_encode("nsec", bytes)

## BIP340 Schnorr sign. aux_rand must be 32 bytes (pass random bytes in
## production; fixed bytes give deterministic signatures for tests).
## Returns 128-char signature hex, "" on invalid input.
static func schnorr_sign(privkey_hex: String, message: PackedByteArray, aux_rand: PackedByteArray) -> String:
	if aux_rand.size() != 32:
		return ""
	var d0 := _scalar_from_hex(privkey_hex)
	if d0.is_empty():
		return ""
	var point := _to_affine(_scalar_mul(d0, _const("gx"), _const("gy")))
	if point.is_empty():
		return ""
	var d := d0
	if _is_odd(point[1]):
		d = _scalar_neg(d)
	var px: PackedInt64Array = point[0]
	# t = bytes(d) XOR hash_aux(aux_rand)
	var aux_hash := _tagged_hash("BIP0340/aux", aux_rand)
	var d_bytes := _big_to_bytes(d)
	var t := PackedByteArray()
	t.resize(32)
	for i in 32:
		t[i] = d_bytes[i] ^ aux_hash[i]
	var nonce_input := t + _big_to_bytes(px) + message
	var k := _scalar_reduce(_big_from_bytes(_tagged_hash("BIP0340/nonce", nonce_input)))
	if _big_is_zero(k):
		return ""
	var r_point := _to_affine(_scalar_mul(k, _const("gx"), _const("gy")))
	if r_point.is_empty():
		return ""
	if _is_odd(r_point[1]):
		k = _scalar_neg(k)
	var e := _scalar_reduce(_big_from_bytes(
		_tagged_hash("BIP0340/challenge", _big_to_bytes(r_point[0]) + _big_to_bytes(px) + message)))
	var s := _add_mod(k, _mul_mod(e, d, _const("n"), _const("kn")), _const("n"))
	return (_big_to_bytes(r_point[0]) + _big_to_bytes(s)).hex_encode()

## BIP340 Schnorr verify against a 32-byte x-only pubkey hex.
static func schnorr_verify(pubkey_hex: String, message: PackedByteArray, signature_hex: String) -> bool:
	var px := _big_from_hex(pubkey_hex)
	var sig := _hex_to_bytes(signature_hex)
	if px.is_empty() or sig.size() != 64 or _big_cmp(px, _const("p")) >= 0:
		return false
	var r := _big_from_bytes(sig.slice(0, 32))
	var s := _big_from_bytes(sig.slice(32, 64))
	if _big_cmp(r, _const("p")) >= 0 or _big_cmp(s, _const("n")) >= 0:
		return false
	var lifted := _lift_x(px)
	if lifted.is_empty():
		return false
	var e := _scalar_reduce(_big_from_bytes(
		_tagged_hash("BIP0340/challenge", sig.slice(0, 32) + _big_to_bytes(px) + message)))
	# R = s*G - e*P
	var sg := _scalar_mul(s, _const("gx"), _const("gy"))
	var neg_py := _sub_mod(_big_zero(), lifted[1], _const("p"))
	var ep := _scalar_mul(e, lifted[0], neg_py)
	var r_point := _to_affine(_jacobian_add(sg, ep))
	if r_point.is_empty():
		return false
	return not _is_odd(r_point[1]) and _big_cmp(r_point[0], r) == 0

## Nostr event id: sha256 of the NIP-01 serialized event.
static func event_id(pubkey_hex: String, created_at: int, kind: int, tags: Array, content: String) -> String:
	var serialized := _serialize_event(pubkey_hex.to_lower(), created_at, kind, tags, content)
	return _sha256(serialized.to_utf8_buffer()).hex_encode()

## Build and sign a Nostr event. created_at <= 0 means "now".
## Returns the full event Dictionary, or {} on invalid key.
static func sign_event(privkey_hex: String, kind: int, tags: Array, content: String, created_at: int) -> Dictionary:
	var pubkey := pubkey_from_privkey(privkey_hex)
	if pubkey == "":
		return {}
	if created_at <= 0:
		created_at = int(Time.get_unix_time_from_system())
	var id := event_id(pubkey, created_at, kind, tags, content)
	var aux := Crypto.new().generate_random_bytes(32)
	var sig := schnorr_sign(privkey_hex, _hex_to_bytes(id), aux)
	if sig == "":
		return {}
	return {
		"id": id,
		"pubkey": pubkey,
		"created_at": created_at,
		"kind": kind,
		"tags": tags,
		"content": content,
		"sig": sig,
	}

## Verify an event's id and signature.
static func verify_event(event: Dictionary) -> bool:
	for key in ["id", "pubkey", "created_at", "kind", "tags", "content", "sig"]:
		if not event.has(key):
			return false
	var expected_id := event_id(
		str(event["pubkey"]), int(event["created_at"]), int(event["kind"]),
		event["tags"], str(event["content"]))
	if expected_id != str(event["id"]).to_lower():
		return false
	return schnorr_verify(str(event["pubkey"]), _hex_to_bytes(expected_id), str(event["sig"]))

# ---------------------------------------------------------------------------
# Hashing / serialization helpers
# ---------------------------------------------------------------------------

static func _sha256(data: PackedByteArray) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish()

static func _tagged_hash(tag: String, data: PackedByteArray) -> PackedByteArray:
	var tag_hash := _sha256(tag.to_utf8_buffer())
	return _sha256(tag_hash + tag_hash + data)

static func _json_escape(s: String) -> String:
	var out := "\""
	for i in s.length():
		var code := s.unicode_at(i)
		match code:
			34: out += "\\\""
			92: out += "\\\\"
			8: out += "\\b"
			9: out += "\\t"
			10: out += "\\n"
			12: out += "\\f"
			13: out += "\\r"
			_:
				if code < 0x20:
					out += "\\u%04x" % code
				else:
					out += s[i]
	return out + "\""

static func _serialize_event(pubkey_hex: String, created_at: int, kind: int, tags: Array, content: String) -> String:
	var tag_parts: Array[String] = []
	for tag in tags:
		var items: Array[String] = []
		if tag is Array:
			for item in tag:
				items.append(_json_escape(str(item)))
		tag_parts.append("[" + ",".join(items) + "]")
	return "[0,%s,%d,%d,[%s],%s]" % [
		_json_escape(pubkey_hex), created_at, kind,
		",".join(tag_parts), _json_escape(content),
	]

# ---------------------------------------------------------------------------
# Bech32 (BIP-173)
# ---------------------------------------------------------------------------

static func _bech32_polymod(values: Array) -> int:
	var generators := [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
	var chk := 1
	for value in values:
		var top := chk >> 25
		chk = ((chk & 0x1ffffff) << 5) ^ int(value)
		for i in 5:
			if (top >> i) & 1:
				chk ^= generators[i]
	return chk

static func _bech32_hrp_expand(hrp: String) -> Array:
	var out: Array = []
	for i in hrp.length():
		out.append(hrp.unicode_at(i) >> 5)
	out.append(0)
	for i in hrp.length():
		out.append(hrp.unicode_at(i) & 31)
	return out

static func _convert_bits(data: PackedByteArray, from_bits: int, to_bits: int, pad: bool) -> Array:
	var acc := 0
	var bits := 0
	var out: Array = []
	var maxv := (1 << to_bits) - 1
	for byte in data:
		acc = (acc << from_bits) | byte
		bits += from_bits
		while bits >= to_bits:
			bits -= to_bits
			out.append((acc >> bits) & maxv)
	if pad:
		if bits > 0:
			out.append((acc << (to_bits - bits)) & maxv)
	elif bits >= from_bits or ((acc << (to_bits - bits)) & maxv) != 0:
		return []
	return out

static func _bech32_encode(hrp: String, data: PackedByteArray) -> String:
	var values := _convert_bits(data, 8, 5, true)
	var checksum_input := _bech32_hrp_expand(hrp) + values + [0, 0, 0, 0, 0, 0]
	var polymod := _bech32_polymod(checksum_input) ^ 1
	var out := hrp + "1"
	for value in values:
		out += _BECH32_CHARSET[int(value)]
	for i in 6:
		out += _BECH32_CHARSET[(polymod >> (5 * (5 - i))) & 31]
	return out

## Returns [hrp, PackedByteArray] or [] on any validation failure.
static func _bech32_decode(s: String) -> Array:
	if s.length() < 8 or s.length() > 90:
		return []
	var lower := s.to_lower()
	if s != lower and s != s.to_upper():
		return []
	s = lower
	var pos := s.rfind("1")
	if pos < 1 or pos + 7 > s.length():
		return []
	var hrp := s.substr(0, pos)
	var values: Array = []
	for i in range(pos + 1, s.length()):
		var v := _BECH32_CHARSET.find(s[i])
		if v < 0:
			return []
		values.append(v)
	if _bech32_polymod(_bech32_hrp_expand(hrp) + values) != 1:
		return []
	var data_values := values.slice(0, values.size() - 6)
	var bytes := PackedByteArray()
	for v in data_values:
		bytes.append(int(v))
	var converted := _convert_bits(bytes, 5, 8, false)
	if converted.is_empty():
		return []
	var out := PackedByteArray()
	for v in converted:
		out.append(int(v))
	return [hrp, out]

# ---------------------------------------------------------------------------
# Big integers: 16 x 16-bit limbs, little-endian
# ---------------------------------------------------------------------------

static func _const(name: String) -> PackedInt64Array:
	if not _const_cache.has(name):
		match name:
			"p": _const_cache[name] = _big_from_hex(_P_HEX)
			"n": _const_cache[name] = _big_from_hex(_N_HEX)
			"kp": _const_cache[name] = _big_from_hex(_KP_HEX)
			"kn": _const_cache[name] = _big_from_hex(_KN_HEX)
			"gx": _const_cache[name] = _big_from_hex(_GX_HEX)
			"gy": _const_cache[name] = _big_from_hex(_GY_HEX)
	return _const_cache[name]

static func _big_zero() -> PackedInt64Array:
	var a := PackedInt64Array()
	a.resize(16)
	return a

static func _big_from_hex(hex: String) -> PackedInt64Array:
	var bytes := _hex_to_bytes(hex)
	if bytes.is_empty() or bytes.size() > 32:
		return PackedInt64Array()
	return _big_from_bytes(bytes)

static func _big_from_bytes(bytes: PackedByteArray) -> PackedInt64Array:
	var a := _big_zero()
	var n := mini(bytes.size(), 32)
	for i in n:
		var byte := bytes[bytes.size() - 1 - i]
		a[i / 2] |= int(byte) << (8 * (i % 2))
	return a

static func _big_to_bytes(a: PackedInt64Array) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(32)
	for i in 32:
		bytes[31 - i] = int((a[i / 2] >> (8 * (i % 2))) & 0xFF)
	return bytes

static func _big_to_hex(a: PackedInt64Array) -> String:
	return _big_to_bytes(a).hex_encode()

static func _hex_to_bytes(hex: String) -> PackedByteArray:
	hex = hex.strip_edges().to_lower()
	if hex.length() % 2 != 0:
		hex = "0" + hex
	var out := PackedByteArray()
	out.resize(hex.length() / 2)
	for i in out.size():
		var hi := _hex_digit(hex.unicode_at(i * 2))
		var lo := _hex_digit(hex.unicode_at(i * 2 + 1))
		if hi < 0 or lo < 0:
			return PackedByteArray()
		out[i] = hi * 16 + lo
	return out

static func _hex_digit(code: int) -> int:
	if code >= 48 and code <= 57:
		return code - 48
	if code >= 97 and code <= 102:
		return code - 87
	return -1

static func _big_is_zero(a: PackedInt64Array) -> bool:
	for limb in a:
		if limb != 0:
			return false
	return true

static func _is_odd(a: PackedInt64Array) -> bool:
	return a[0] & 1 == 1

static func _big_cmp(a: PackedInt64Array, b: PackedInt64Array) -> int:
	for i in range(15, -1, -1):
		if a[i] != b[i]:
			return 1 if a[i] > b[i] else -1
	return 0

static func _big_bit(a: PackedInt64Array, bit: int) -> int:
	return int((a[bit / 16] >> (bit % 16)) & 1)

## a + b (mod m), assuming a, b < m.
static func _add_mod(a: PackedInt64Array, b: PackedInt64Array, m: PackedInt64Array) -> PackedInt64Array:
	var out := _big_zero()
	var carry := 0
	for i in 16:
		var sum := a[i] + b[i] + carry
		out[i] = sum & 0xFFFF
		carry = sum >> 16
	if carry > 0 or _big_cmp(out, m) >= 0:
		out = _sub_raw(out, m)
	return out

## a - b (mod m), assuming a, b < m.
static func _sub_mod(a: PackedInt64Array, b: PackedInt64Array, m: PackedInt64Array) -> PackedInt64Array:
	if _big_cmp(a, b) >= 0:
		return _sub_raw(a, b)
	return _sub_raw(_add_raw(a, m), b)

static func _add_raw(a: PackedInt64Array, b: PackedInt64Array) -> PackedInt64Array:
	var out := _big_zero()
	var carry := 0
	for i in 16:
		var sum := a[i] + b[i] + carry
		out[i] = sum & 0xFFFF
		carry = sum >> 16
	return out

## a - b, assuming a >= b (or a + 2^256 >= b with wrap semantics used
## only where the caller guarantees the mathematical result fits).
static func _sub_raw(a: PackedInt64Array, b: PackedInt64Array) -> PackedInt64Array:
	var out := _big_zero()
	var borrow := 0
	for i in 16:
		var diff := a[i] - b[i] - borrow
		if diff < 0:
			diff += 65536
			borrow = 1
		else:
			borrow = 0
		out[i] = diff
	return out

## a * b (mod m) where k = 2^256 - m. Fold: high * 2^256 == high * k.
static func _mul_mod(a: PackedInt64Array, b: PackedInt64Array, m: PackedInt64Array, k: PackedInt64Array) -> PackedInt64Array:
	var acc := PackedInt64Array()
	acc.resize(32)
	for i in 16:
		if a[i] == 0:
			continue
		for j in 16:
			acc[i + j] += a[i] * b[j]
	_carry_normalize(acc)
	while true:
		var has_high := false
		for i in range(16, 32):
			if acc[i] != 0:
				has_high = true
				break
		if not has_high:
			break
		var next := PackedInt64Array()
		next.resize(32)
		for i in 16:
			next[i] = acc[i]
		for i in 16:
			var high := acc[16 + i]
			if high == 0:
				continue
			for j in 16:
				if k[j] != 0:
					next[i + j] += high * k[j]
		_carry_normalize(next)
		acc = next
	var out := _big_zero()
	for i in 16:
		out[i] = acc[i]
	if _big_cmp(out, m) >= 0:
		out = _sub_raw(out, m)
	return out

static func _carry_normalize(acc: PackedInt64Array) -> void:
	for i in acc.size() - 1:
		var carry := acc[i] >> 16
		if carry != 0:
			acc[i] &= 0xFFFF
			acc[i + 1] += carry
	acc[acc.size() - 1] &= 0xFFFF

static func _pow_mod(base: PackedInt64Array, exponent: PackedInt64Array, m: PackedInt64Array, k: PackedInt64Array) -> PackedInt64Array:
	var result := _big_zero()
	result[0] = 1
	for bit in range(255, -1, -1):
		result = _mul_mod(result, result, m, k)
		if _big_bit(exponent, bit) == 1:
			result = _mul_mod(result, base, m, k)
	return result

# Field arithmetic (mod p) and scalar arithmetic (mod n) shorthands.
static func _fadd(a: PackedInt64Array, b: PackedInt64Array) -> PackedInt64Array:
	return _add_mod(a, b, _const("p"))

static func _fsub(a: PackedInt64Array, b: PackedInt64Array) -> PackedInt64Array:
	return _sub_mod(a, b, _const("p"))

static func _fmul(a: PackedInt64Array, b: PackedInt64Array) -> PackedInt64Array:
	return _mul_mod(a, b, _const("p"), _const("kp"))

static func _fmul_small(a: PackedInt64Array, small: int) -> PackedInt64Array:
	var b := _big_zero()
	b[0] = small
	return _fmul(a, b)

static func _finv(a: PackedInt64Array) -> PackedInt64Array:
	var exp := _sub_raw(_const("p"), _big_from_hex("2"))
	return _pow_mod(a, exp, _const("p"), _const("kp"))

static func _scalar_from_hex(hex: String) -> PackedInt64Array:
	var bytes := _hex_to_bytes(hex)
	if bytes.size() != 32:
		return PackedInt64Array()
	var d := _big_from_bytes(bytes)
	if _big_is_zero(d) or _big_cmp(d, _const("n")) >= 0:
		return PackedInt64Array()
	return d

static func _scalar_reduce(a: PackedInt64Array) -> PackedInt64Array:
	if _big_cmp(a, _const("n")) >= 0:
		return _sub_raw(a, _const("n"))
	return a

static func _scalar_neg(a: PackedInt64Array) -> PackedInt64Array:
	if _big_is_zero(a):
		return a
	return _sub_raw(_const("n"), a)

# ---------------------------------------------------------------------------
# secp256k1 point arithmetic (Jacobian coordinates, a = 0)
# Point = [x, y, z, is_infinity]
# ---------------------------------------------------------------------------

static func _point_infinity() -> Array:
	return [_big_zero(), _big_zero(), _big_zero(), true]

static func _jacobian_double(point: Array) -> Array:
	if point[3] or _big_is_zero(point[1]):
		return _point_infinity()
	var x: PackedInt64Array = point[0]
	var y: PackedInt64Array = point[1]
	var z: PackedInt64Array = point[2]
	var a := _fmul(x, x)
	var b := _fmul(y, y)
	var c := _fmul(b, b)
	var d := _fmul_small(_fsub(_fsub(_fmul(_fadd(x, b), _fadd(x, b)), a), c), 2)
	var e := _fmul_small(a, 3)
	var f := _fmul(e, e)
	var x3 := _fsub(f, _fmul_small(d, 2))
	var y3 := _fsub(_fmul(e, _fsub(d, x3)), _fmul_small(c, 8))
	var z3 := _fmul_small(_fmul(y, z), 2)
	return [x3, y3, z3, false]

## Jacobian point + affine point (mixed addition).
static func _jacobian_add_mixed(point: Array, ax: PackedInt64Array, ay: PackedInt64Array) -> Array:
	if point[3]:
		return [ax, ay, _big_from_hex("1"), false]
	var x1: PackedInt64Array = point[0]
	var y1: PackedInt64Array = point[1]
	var z1: PackedInt64Array = point[2]
	var z1z1 := _fmul(z1, z1)
	var u2 := _fmul(ax, z1z1)
	var s2 := _fmul(ay, _fmul(z1, z1z1))
	var h := _fsub(u2, x1)
	if _big_is_zero(h):
		if _big_cmp(s2, y1) == 0:
			return _jacobian_double([ax, ay, _big_from_hex("1"), false])
		return _point_infinity()
	var hh := _fmul(h, h)
	var i := _fmul_small(hh, 4)
	var j := _fmul(h, i)
	var r := _fmul_small(_fsub(s2, y1), 2)
	var v := _fmul(x1, i)
	var x3 := _fsub(_fsub(_fmul(r, r), j), _fmul_small(v, 2))
	var y3 := _fsub(_fmul(r, _fsub(v, x3)), _fmul_small(_fmul(y1, j), 2))
	var z3 := _fsub(_fsub(_fmul(_fadd(z1, h), _fadd(z1, h)), z1z1), hh) # = 2*Z1*H
	return [x3, y3, z3, false]

## Jacobian + Jacobian (for verification's s*G - e*P).
static func _jacobian_add(p1: Array, p2: Array) -> Array:
	if p1[3]:
		return p2
	if p2[3]:
		return p1
	var z1z1 := _fmul(p1[2], p1[2])
	var z2z2 := _fmul(p2[2], p2[2])
	var u1 := _fmul(p1[0], z2z2)
	var u2 := _fmul(p2[0], z1z1)
	var s1 := _fmul(p1[1], _fmul(p2[2], z2z2))
	var s2 := _fmul(p2[1], _fmul(p1[2], z1z1))
	if _big_cmp(u1, u2) == 0:
		if _big_cmp(s1, s2) != 0:
			return _point_infinity()
		return _jacobian_double(p1)
	var h := _fsub(u2, u1)
	var i := _fmul(_fmul_small(h, 2), _fmul_small(h, 2))
	var j := _fmul(h, i)
	var r := _fmul_small(_fsub(s2, s1), 2)
	var v := _fmul(u1, i)
	var x3 := _fsub(_fsub(_fmul(r, r), j), _fmul_small(v, 2))
	var y3 := _fsub(_fmul(r, _fsub(v, x3)), _fmul_small(_fmul(s1, j), 2))
	var z3 := _fmul(_fsub(_fsub(_fmul(_fadd(p1[2], p2[2]), _fadd(p1[2], p2[2])), z1z1), z2z2), h)
	return [x3, y3, z3, false]

static func _scalar_mul(scalar: PackedInt64Array, ax: PackedInt64Array, ay: PackedInt64Array) -> Array:
	var result := _point_infinity()
	for bit in range(255, -1, -1):
		result = _jacobian_double(result)
		if _big_bit(scalar, bit) == 1:
			result = _jacobian_add_mixed(result, ax, ay)
	return result

## Jacobian -> [x, y] affine, or [] for infinity.
static func _to_affine(point: Array) -> Array:
	if point[3] or _big_is_zero(point[2]):
		return []
	var z_inv := _finv(point[2])
	var z_inv2 := _fmul(z_inv, z_inv)
	var z_inv3 := _fmul(z_inv2, z_inv)
	return [_fmul(point[0], z_inv2), _fmul(point[1], z_inv3)]

## x-only pubkey -> even-y affine point [x, y], or [] if x is not on curve.
static func _lift_x(x: PackedInt64Array) -> Array:
	var y2 := _fadd(_fmul(_fmul(x, x), x), _big_from_hex("7"))
	# y = y2^((p+1)/4)
	var exp := _big_from_hex("3FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFBFFFFF0C")
	var y := _pow_mod(y2, exp, _const("p"), _const("kp"))
	if _big_cmp(_fmul(y, y), y2) != 0:
		return []
	if _is_odd(y):
		y = _sub_mod(_big_zero(), y, _const("p"))
	return [x, y]
