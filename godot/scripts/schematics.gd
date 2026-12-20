class_name Schematics
extends RefCounted

## Schematic sharing (SYSTEMS lane): capture a voxel region, save it
## as portable JSON, paste it back (rotate/mirror), and publish/fetch
## it over the relay as a signed kind-30078 event — the same relay
## route and private-encryption scheme as world sync.
##
## Format "argutara-schematic" v1:
##   {app, kind:"schematic", version:1, id, name, author_npub,
##    size:[x,y,z], palette:[block_id,...],
##    blocks_rle:[[palette_index, run],...],  # x-fastest, then z, then y
##    created_unix}
## Palette + RLE keeps a house to a few KB of JSON. Block ids are
## Argutara ids; unknown ids (>254, e.g. from a modded build) are
## preserved in the file and skipped-with-a-report on paste, never
## silently turned into something else.
##
## Relay: d-tag "argutara-schematic:<id>", t-tag "argutara-schematic".
## Public = plaintext JSON; private = WorldSync AES scheme (owner key
## decrypts). Fetch by author npub + id, or browse the t-tag.

const Nostr := preload("res://scripts/nostr_identity.gd")
const WorldSync := preload("res://scripts/world_sync.gd")

const FORMAT_VERSION := 1
const MAX_DIM := 128
const MAX_VOLUME := 262144 # 64^3, same cap as builder tools
const MAX_KNOWN_BLOCK := 254
const DIR := "user://schematics"

# ---------------------------------------------------------------------------
# Capture / paste
# ---------------------------------------------------------------------------

static func capture(get_block: Callable, lo: Vector3i, hi: Vector3i,
		schem_name: String, author_npub: String = "") -> Dictionary:
	var size := hi - lo + Vector3i.ONE
	if size.x <= 0 or size.y <= 0 or size.z <= 0 \
			or size.x > MAX_DIM or size.y > MAX_DIM or size.z > MAX_DIM \
			or size.x * size.y * size.z > MAX_VOLUME:
		return {"error": "region %s outside schematic limits (max %d^3-ish)"
			% [str(size), MAX_DIM]}
	var palette: Array = []
	var palette_index: Dictionary = {}
	var rle: Array = []
	var last_idx := -1
	var run := 0
	for y in range(lo.y, hi.y + 1):
		for z in range(lo.z, hi.z + 1):
			for x in range(lo.x, hi.x + 1):
				var block := int(get_block.call(x, y, z))
				if not palette_index.has(block):
					palette_index[block] = palette.size()
					palette.append(block)
				var idx := int(palette_index[block])
				if idx == last_idx:
					run += 1
				else:
					if run > 0:
						rle.append([last_idx, run])
					last_idx = idx
					run = 1
	if run > 0:
		rle.append([last_idx, run])
	var schem := {
		"app": "argutara", "kind": "schematic",
		"version": FORMAT_VERSION,
		"name": schem_name, "author_npub": author_npub,
		"size": [size.x, size.y, size.z],
		"palette": palette, "blocks_rle": rle,
		"created_unix": int(Time.get_unix_time_from_system()),
	}
	schem["id"] = schematic_id(schem)
	return schem

static func schematic_id(schem: Dictionary) -> String:
	var slug := str(schem.get("name", "schematic")).to_lower()
	var clean := ""
	for ch in slug:
		clean += ch if (ch >= "a" and ch <= "z") \
			or (ch >= "0" and ch <= "9") else "-"
	while clean.contains("--"):
		clean = clean.replace("--", "-")
	clean = clean.strip_edges().trim_prefix("-").trim_suffix("-")
	if clean == "":
		clean = "schematic"
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(JSON.stringify([schem.get("size", []),
		schem.get("palette", []), schem.get("blocks_rle", [])]
		).to_utf8_buffer())
	return "%s-%s" % [clean, ctx.finish().hex_encode().substr(0, 8)]

## Decode to {Vector3i offset: block}. Empty dict + "error" key in
## validate() terms: callers check validate() first.
static func decode(schem: Dictionary) -> Dictionary:
	var size: Array = schem["size"]
	var sx := int(size[0]); var sy := int(size[1]); var sz := int(size[2])
	var palette: Array = schem["palette"]
	var cells: Dictionary = {}
	var i := 0
	for pair in schem["blocks_rle"]:
		var block := int(palette[int(pair[0])])
		for _n in int(pair[1]):
			var x := i % sx
			var z := (i / sx) % sz
			var y := i / (sx * sz)
			if block != 0:
				cells[Vector3i(x, y, z)] = block
			i += 1
	return cells

## Paste at `origin` (min corner). opts: rotate_y (0-3 quarter turns),
## mirror_x (bool), include_air (bool, default false: only non-air
## cells are written, so pasting a house doesn't erase terrain around
## it), allow_unknown (bool: place >254 ids anyway).
## Returns {placed, skipped_unknown, size: Vector3i after transform}.
static func paste(schem: Dictionary, set_block: Callable,
		origin: Vector3i, opts: Dictionary = {}) -> Dictionary:
	var err := validate(schem)
	if err != "":
		return {"placed": 0, "skipped_unknown": 0, "error": err}
	var size: Array = schem["size"]
	var sx := int(size[0]); var sz := int(size[2])
	var rotate := int(opts.get("rotate_y", 0)) % 4
	var mirror := bool(opts.get("mirror_x", false))
	var include_air := bool(opts.get("include_air", false))
	var allow_unknown := bool(opts.get("allow_unknown", false))
	var cells := decode(schem)
	if include_air:
		for y in int(size[1]):
			for z in sz:
				for x in sx:
					if not cells.has(Vector3i(x, y, z)):
						cells[Vector3i(x, y, z)] = 0
	var placed := 0
	var skipped := 0
	for offset: Vector3i in cells:
		var block := int(cells[offset])
		if block > MAX_KNOWN_BLOCK and not allow_unknown:
			skipped += 1
			continue
		var p := _transform(offset, sx, sz, rotate, mirror)
		set_block.call(origin.x + p.x, origin.y + p.y, origin.z + p.z, block)
		placed += 1
	var out_size := Vector3i(sx, int(size[1]), sz) if rotate % 2 == 0 \
		else Vector3i(sz, int(size[1]), sx)
	return {"placed": placed, "skipped_unknown": skipped,
		"size": out_size, "error": ""}

static func _transform(p: Vector3i, sx: int, sz: int, rotate: int,
		mirror: bool) -> Vector3i:
	var x := sx - 1 - p.x if mirror else p.x
	var z := p.z
	match rotate:
		1:
			return Vector3i(sz - 1 - z, p.y, x)
		2:
			return Vector3i(sx - 1 - x, p.y, sz - 1 - z)
		3:
			return Vector3i(z, p.y, sx - 1 - x)
	return Vector3i(x, p.y, z)

# ---------------------------------------------------------------------------
# Validation + files
# ---------------------------------------------------------------------------

## "" when valid, else a human-readable reason. Never trust a file or
## a relay event: sizes, palette and RLE totals are all checked
## before anything touches the world.
static func validate(schem: Dictionary) -> String:
	if str(schem.get("kind", "")) != "schematic":
		return "not a schematic (kind != schematic)"
	if int(schem.get("version", 0)) != FORMAT_VERSION:
		return "unsupported schematic version %s" % str(schem.get("version"))
	var size: Variant = schem.get("size", [])
	if typeof(size) != TYPE_ARRAY or size.size() != 3:
		return "bad size"
	var sx := int(size[0]); var sy := int(size[1]); var sz := int(size[2])
	if sx <= 0 or sy <= 0 or sz <= 0 or sx > MAX_DIM or sy > MAX_DIM \
			or sz > MAX_DIM or sx * sy * sz > MAX_VOLUME:
		return "size %s outside limits" % str(size)
	var palette: Variant = schem.get("palette", [])
	if typeof(palette) != TYPE_ARRAY or palette.is_empty() \
			or palette.size() > 4096:
		return "bad palette"
	for block in palette:
		if int(block) < 0 or int(block) > 65535:
			return "palette block id out of range: %s" % str(block)
	var rle: Variant = schem.get("blocks_rle", [])
	if typeof(rle) != TYPE_ARRAY or rle.is_empty():
		return "bad blocks_rle"
	var total := 0
	for pair in rle:
		if typeof(pair) != TYPE_ARRAY or pair.size() != 2:
			return "bad rle pair"
		if int(pair[0]) < 0 or int(pair[0]) >= palette.size():
			return "rle palette index out of range"
		if int(pair[1]) <= 0:
			return "rle run must be positive"
		total += int(pair[1])
	if total != sx * sy * sz:
		return "rle total %d != volume %d" % [total, sx * sy * sz]
	return ""

static func _safe_slug(raw: String) -> String:
	var out := ""
	for ch in raw.to_lower():
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "-" or ch == "_":
			out += ch
	if out.is_empty():
		out = "schematic"
	return out.substr(0, 64)

static func save_file(schem: Dictionary, path: String = "") -> String:
	var err := validate(schem)
	if err != "":
		return err
	DirAccess.make_dir_recursive_absolute(DIR)
	var target := path if path != "" else "%s/%s.json" % [DIR, _safe_slug(str(schem.get("id", "schematic")))]
	var f := FileAccess.open(target, FileAccess.WRITE)
	if f == null:
		return "cannot write " + target
	f.store_string(JSON.stringify(schem, "\t"))
	return ""

static func load_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"error": "no such schematic file: " + path}
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"error": "schematic file is not JSON: " + path}
	var err := validate(parsed)
	if err != "":
		return {"error": err}
	if not parsed.has("id"):
		parsed["id"] = schematic_id(parsed)
	return parsed

static func list_files() -> Array:
	DirAccess.make_dir_recursive_absolute(DIR)
	var out: Array = []
	var dir := DirAccess.open(DIR)
	if dir:
		for file in dir.get_files():
			if file.ends_with(".json"):
				out.append(file.trim_suffix(".json"))
	out.sort()
	return out

static func find_file(query: String) -> String:
	# Exact id, else first id/name containing the query.
	var files := list_files()
	for id in files:
		if id == query:
			return "%s/%s.json" % [DIR, id]
	for id in files:
		if id.contains(query.to_lower()):
			return "%s/%s.json" % [DIR, id]
	return ""

# ---------------------------------------------------------------------------
# Builder-tool clipboard interop (content_systems we_clipboard:
# {Vector3i offset: block})
# ---------------------------------------------------------------------------

static func from_clipboard(clipboard: Dictionary, schem_name: String,
		author_npub: String = "") -> Dictionary:
	if clipboard.is_empty():
		return {"error": "clipboard empty"}
	var lo := Vector3i(1 << 30, 1 << 30, 1 << 30)
	var hi := Vector3i(-(1 << 30), -(1 << 30), -(1 << 30))
	for offset: Vector3i in clipboard:
		lo = Vector3i(mini(lo.x, offset.x), mini(lo.y, offset.y),
			mini(lo.z, offset.z))
		hi = Vector3i(maxi(hi.x, offset.x), maxi(hi.y, offset.y),
			maxi(hi.z, offset.z))
	return capture(
		func(x: int, y: int, z: int) -> int:
			return int(clipboard.get(Vector3i(x, y, z), 0)),
		lo, hi, schem_name, author_npub)

static func to_clipboard(schem: Dictionary) -> Dictionary:
	return decode(schem) if validate(schem) == "" else {}

# ---------------------------------------------------------------------------
# Relay publish / fetch (kind 30078, same route as world sync)
# ---------------------------------------------------------------------------

static func relay_d_tag(schem_id: String) -> String:
	return "argutara-schematic:" + schem_id

static func build_relay_event(schem: Dictionary, privkey_hex: String,
		visibility: String = "public") -> Dictionary:
	var payload := JSON.stringify(schem)
	if visibility == "private":
		payload = JSON.stringify({"encrypted": "aes-256-cbc-v1",
			"data": WorldSync.encrypt_private(payload, privkey_hex)})
	return Nostr.sign_event(privkey_hex, 30078,
		[["d", relay_d_tag(str(schem["id"]))],
		 ["t", "argutara-schematic"],
		 ["title", str(schem.get("name", "Schematic"))],
		 ["visibility", visibility]],
		payload, int(Time.get_unix_time_from_system()))

## Verify + decode a relay event. Returns the schematic or {error}.
static func parse_relay_event(event: Dictionary,
		privkey_hex: String = "") -> Dictionary:
	if not Nostr.verify_event(event):
		return {"error": "bad signature"}
	var is_schem := false
	for tag in event.get("tags", []):
		if typeof(tag) == TYPE_ARRAY and tag.size() >= 2 \
				and tag[0] == "d" \
				and str(tag[1]).begins_with("argutara-schematic:"):
			is_schem = true
	if not is_schem:
		return {"error": "not a schematic event"}
	var content: Variant = JSON.parse_string(str(event.get("content", "")))
	if typeof(content) != TYPE_DICTIONARY:
		return {"error": "bad content"}
	if content.has("encrypted"):
		if privkey_hex == "":
			return {"error": "private schematic: owner key required"}
		var plain := WorldSync.decrypt_private(
			str(content["data"]), privkey_hex)
		var inner: Variant = JSON.parse_string(plain)
		if typeof(inner) != TYPE_DICTIONARY:
			return {"error": "decrypt failed"}
		content = inner
	var err := validate(content)
	if err != "":
		return {"error": err}
	return content

static func fetch_filter(author_pubkey_hex: String,
		schem_id: String) -> Dictionary:
	return {"kinds": [30078], "authors": [author_pubkey_hex],
		"#d": [relay_d_tag(schem_id)], "limit": 1}

static func browse_filter(limit: int = 20) -> Dictionary:
	return {"kinds": [30078], "#t": ["argutara-schematic"],
		"limit": limit}

# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	# A tiny hut: stone floor 5x5, plank walls, log corner post.
	var grid: Dictionary = {}
	for x in 5:
		for z in 5:
			grid[Vector3i(x, 0, z)] = 9 # cobble floor
	for x in 5:
		grid[Vector3i(x, 1, 0)] = 7 # planks
		grid[Vector3i(x, 1, 4)] = 7
	grid[Vector3i(0, 1, 0)] = 4 # log corner (rotation probe)
	grid[Vector3i(2, 1, 2)] = 999 # unknown modded block
	var get_fn := func(x: int, y: int, z: int) -> int:
		return int(grid.get(Vector3i(x, y, z), 0))
	var schem := capture(get_fn, Vector3i.ZERO, Vector3i(4, 2, 4),
		"Test Hut", "npub1test")
	if schem.has("error") or validate(schem) != "":
		failures.append("schematic capture/validate failed: %s" % str(schem))
		return failures
	if not str(schem["id"]).begins_with("test-hut-"):
		failures.append("schematic id slug wrong: %s" % schem["id"])
	# File roundtrip.
	var path := "user://sys_test_schematic.json"
	if save_file(schem, path) != "":
		failures.append("schematic save failed")
	var loaded := load_file(path)
	if loaded.has("error") or loaded["id"] != schem["id"] \
			or decode(loaded).size() != decode(schem).size():
		failures.append("schematic file roundtrip failed")
	# Paste plain: unknown block skipped + reported, hut intact.
	var out_grid: Dictionary = {}
	var set_fn := func(x: int, y: int, z: int, block: int) -> void:
		out_grid[Vector3i(x, y, z)] = block
	var result := paste(loaded, set_fn, Vector3i(10, 20, 10))
	if result["error"] != "" or int(result["skipped_unknown"]) != 1 \
			or int(out_grid.get(Vector3i(10, 21, 10), 0)) != 4 \
			or int(out_grid.get(Vector3i(14, 20, 14), 0)) != 9:
		failures.append("schematic paste wrong: %s" % str(result))
	# Rotate 90°: log corner (0,1,0) in 5x5 -> (4,1,0).
	out_grid.clear()
	result = paste(loaded, set_fn, Vector3i.ZERO, {"rotate_y": 1})
	if int(out_grid.get(Vector3i(4, 1, 0), 0)) != 4:
		failures.append("schematic rotate wrong, log at %s"
			% str(out_grid.find_key(4)))
	# Mirror X: log corner -> (4,1,0) as well, floor still 5 wide.
	out_grid.clear()
	paste(loaded, set_fn, Vector3i.ZERO, {"mirror_x": true})
	if int(out_grid.get(Vector3i(4, 1, 0), 0)) != 4:
		failures.append("schematic mirror wrong")
	# Clipboard interop.
	var clip := to_clipboard(schem)
	var schem2 := from_clipboard(clip, "Test Hut")
	if schem2.has("error") or decode(schem2).size() != clip.size():
		failures.append("schematic clipboard interop failed")
	# Validation rejects tampered RLE and oversize.
	var bad := schem.duplicate(true)
	bad["blocks_rle"] = [[0, 3]]
	if validate(bad) == "":
		failures.append("schematic validation accepted bad RLE")
	bad = schem.duplicate(true)
	bad["size"] = [999, 1, 1]
	if validate(bad) == "":
		failures.append("schematic validation accepted oversize")
	# Relay event: sign, verify, tamper, private roundtrip.
	var privkey := "0000000000000000000000000000000000000000000000000000000000000001"
	var event := build_relay_event(schem, privkey)
	var parsed := parse_relay_event(event)
	if parsed.has("error") or parsed["id"] != schem["id"]:
		failures.append("schematic relay event roundtrip failed: %s"
			% str(parsed.get("error", "")))
	var tampered := event.duplicate(true)
	tampered["content"] = "{}"
	if not parse_relay_event(tampered).has("error"):
		failures.append("schematic relay tamper accepted")
	var private_event := build_relay_event(schem, privkey, "private")
	if not parse_relay_event(private_event).has("error"):
		failures.append("private schematic readable without key")
	if parse_relay_event(private_event, privkey).get("id", "") != schem["id"]:
		failures.append("private schematic decrypt failed")
	DirAccess.remove_absolute(path)
	return failures
