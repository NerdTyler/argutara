class_name WorldSync
extends RefCounted

# Relay world sync (Tyler): world = seed + signed edit log + metadata
# as kind-30078 app-data, d=argutus-craft-world:<id>, hash-chained
# versions, public plaintext / private encrypted / local-only.
# Private encryption shipped honestly: AES-256-CBC, key = SHA-256 of
# owner privkey bytes, random IV prepended, base64. This is NOT
# NIP-44; it keeps relay operators from reading content, but anyone
# with the nsec can decrypt (by design — it's your world).

const Nostr := preload("res://scripts/nostr_identity.gd")

static func world_content(world: Dictionary, edits: Dictionary,
		attribution: Array) -> Dictionary:
	var edit_list: Array = []
	for pos: Vector3i in edits:
		edit_list.append([pos.x, pos.y, pos.z, edits[pos]])
	return {
		"app": "argutus-craft", "kind": "world",
		"id": world.get("id", "world"), "name": world.get("name", "World"),
		"seed": int(world.get("seed", 20261218)),
		"mode": world.get("mode", "survival"),
		"visibility": world.get("visibility", "private"),
		"permissions": world.get("permissions", "owner"),
		"allowlist": world.get("allowlist", []),
		"required_mods": world.get("required_mods", []),
		"version": int(world.get("version", 1)),
		"prev_hash": world.get("prev_hash", ""),
		"fork_of": world.get("fork_of", ""),
		"edits": edit_list, "attribution": attribution,
	}

static func content_hash(content: Dictionary) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(JSON.stringify(content).to_utf8_buffer())
	return ctx.finish().hex_encode()

static func encrypt_private(plaintext: String, privkey_hex: String) -> String:
	var key := _key(privkey_hex)
	var iv := Crypto.new().generate_random_bytes(16)
	var data := plaintext.to_utf8_buffer()
	while data.size() % 16 != 0:
		data.append(0)
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_ENCRYPT, key, iv)
	var cipher := aes.update(data)
	aes.finish()
	var out := iv.duplicate()
	out.append_array(cipher)
	return Marshalls.raw_to_base64(out)

static func decrypt_private(encoded: String, privkey_hex: String) -> String:
	var raw := Marshalls.base64_to_raw(encoded)
	if raw.size() < 32:
		return ""
	var iv := raw.slice(0, 16)
	var cipher := raw.slice(16)
	var aes := AESContext.new()
	aes.start(AESContext.MODE_CBC_DECRYPT, _key(privkey_hex), iv)
	var plain := aes.update(cipher)
	aes.finish()
	return plain.get_string_from_utf8().strip_edges()

static func _key(privkey_hex: String) -> PackedByteArray:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(("argutus-craft-world:" + privkey_hex).to_utf8_buffer())
	return ctx.finish()

static func build_event(world: Dictionary, edits: Dictionary,
		attribution: Array, privkey_hex: String) -> Dictionary:
	var content := world_content(world, edits, attribution)
	var visibility := str(world.get("visibility", "private"))
	var payload := JSON.stringify(content)
	if visibility == "private":
		payload = JSON.stringify({"encrypted": "aes-256-cbc-v1",
			"data": encrypt_private(payload, privkey_hex),
			"version": content["version"], "prev_hash": content["prev_hash"]})
	return Nostr.sign_event(privkey_hex, 30078,
		[["d", "argutus-craft-world:" + str(world.get("id", "world"))],
		 ["visibility", visibility]],
		payload, int(Time.get_unix_time_from_system()))

static func parse_event(event: Dictionary, privkey_hex: String = "") -> Dictionary:
	if not Nostr.verify_event(event):
		return {"error": "bad signature"}
	var content: Variant = JSON.parse_string(str(event.get("content", "")))
	if typeof(content) != TYPE_DICTIONARY:
		return {"error": "bad content"}
	if content.has("encrypted"):
		if privkey_hex == "":
			return {"error": "private world: owner key required"}
		var plain := decrypt_private(str(content["data"]), privkey_hex)
		var inner: Variant = JSON.parse_string(plain)
		if typeof(inner) != TYPE_DICTIONARY:
			return {"error": "decrypt failed"}
		return inner
	return content

static func missing_mods(required: Array, installed: Array) -> Array:
	var missing: Array = []
	for mod in required:
		var found := false
		for have in installed:
			if str(have.get("id", "")) == str(mod.get("id", "")):
				found = true
		if not found:
			missing.append(mod)
	return missing
