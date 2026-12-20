class_name RelayMods
extends Control

## Relay mod browser (SYSTEMS lane).
##
## Mods publish as signed kind-30078 listings on the relay
## (d = "argutara-mod:<id>", t = "argutara-mod"), the same route as
## worlds and schematics. A listing carries the mod's data-pack files
## inline (base64 + sha256 per file).
##
## Security boundary, deliberate: only the DATA tier installs from the
## relay — mod.toml + data/*.toml|json|txt|md, size-capped, hash-
## verified, path-traversal-proof. Code (GDScript/Lua/native) never
## installs from a listing; those tiers stay manual/local until the
## sandboxed runtimes land. Installing writes user://mods/<id>/;
## data packs apply on next world load (no live loader yet).
##
## UI: search + list (bundled/first-party merged with relay listings)
## + detail pane + Refresh / Install / Close. Transport lives in
## main.gd over the existing relay socket; this module owns the
## listing format, validation, install, and the panel.

signal refresh_requested
signal install_requested(listing: Dictionary)
signal browser_toggled(open: bool)

const Nostr := preload("res://scripts/nostr_identity.gd")

const LISTING_VERSION := 1
const MAX_TOTAL_BYTES := 512 * 1024
const MAX_FILE_BYTES := 256 * 1024
const MAX_FILES := 64
const ALLOWED_EXTENSIONS := ["toml", "json", "txt", "md"]
const MODS_DIR := "user://mods"

var listings: Array = [] # parsed relay listings
var bundled: Array = [] # [{id,name,version,source}] from main
var installed: Array = [] # scan_installed() result
var status_text := "Not fetched yet — Refresh queries the relay"

var _search: LineEdit
var _list_box: VBoxContainer
var _detail: Label
var _status: Label
var _selected: Dictionary = {}
var _panel: PanelContainer
var _dim: ColorRect

# ---------------------------------------------------------------------------
# Listing format
# ---------------------------------------------------------------------------

static func relay_d_tag(mod_id: String) -> String:
	return "argutara-mod:" + mod_id

static func browse_filter(limit: int = 50) -> Dictionary:
	return {"kinds": [30078], "#t": ["argutara-mod"], "limit": limit}

static func _sha256_hex(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish().hex_encode()

## Build listing content from {relative_path: PackedByteArray} + meta
## {id,name,version,api_version,side,dependencies,description,license}.
static func build_listing(files: Dictionary, meta: Dictionary,
		author_npub: String) -> Dictionary:
	var file_list: Array = []
	var total := 0
	var paths := files.keys()
	paths.sort()
	for path in paths:
		var data: PackedByteArray = files[path]
		total += data.size()
		file_list.append({"path": path, "size": data.size(),
			"sha256": _sha256_hex(data),
			"content_b64": Marshalls.raw_to_base64(data)})
	var listing := {
		"app": "argutara", "kind": "mod-listing",
		"version": LISTING_VERSION,
		"id": str(meta.get("id", "")), "name": str(meta.get("name", "")),
		"mod_version": str(meta.get("version", "0.1.0")),
		"api_version": int(meta.get("api_version", 1)),
		"side": str(meta.get("side", "both")),
		"dependencies": meta.get("dependencies", []),
		"description": str(meta.get("description", "")),
		"license": str(meta.get("license", "")),
		"author_npub": author_npub,
		"files": file_list, "total_bytes": total,
		"created_unix": int(Time.get_unix_time_from_system()),
	}
	var err := validate_listing(listing)
	if err != "":
		return {"error": err}
	return listing

static func build_relay_event(listing: Dictionary,
		privkey_hex: String) -> Dictionary:
	return Nostr.sign_event(privkey_hex, 30078,
		[["d", relay_d_tag(str(listing["id"]))],
		 ["t", "argutara-mod"],
		 ["title", str(listing.get("name", "Mod"))]],
		JSON.stringify(listing),
		int(Time.get_unix_time_from_system()))

## Verify signature + decode. Returns listing or {error}.
static func parse_relay_event(event: Dictionary) -> Dictionary:
	if not Nostr.verify_event(event):
		return {"error": "bad signature"}
	var is_mod := false
	for tag in event.get("tags", []):
		if typeof(tag) == TYPE_ARRAY and tag.size() >= 2 \
				and tag[0] == "d" \
				and str(tag[1]).begins_with("argutara-mod:"):
			is_mod = true
	if not is_mod:
		return {"error": "not a mod listing event"}
	var content: Variant = JSON.parse_string(str(event.get("content", "")))
	if typeof(content) != TYPE_DICTIONARY:
		return {"error": "bad content"}
	var err := validate_listing(content)
	if err != "":
		return {"error": err}
	content["_event_id"] = str(event.get("id", ""))
	content["_author_pubkey"] = str(event.get("pubkey", ""))
	return content

static func is_safe_path(path: String) -> bool:
	if path == "" or path.begins_with("/") or path.contains("\\") \
			or path.contains(":"):
		return false
	for part in path.split("/"):
		if part == "" or part == "." or part == "..":
			return false
	var ext := path.get_extension().to_lower()
	return ext in ALLOWED_EXTENSIONS

## "" when installable, else reason. Checks identity, file count,
## sizes, path safety and extensions — hashes verified at install.
static func validate_listing(listing: Dictionary) -> String:
	if str(listing.get("kind", "")) != "mod-listing":
		return "not a mod listing"
	if int(listing.get("version", 0)) != LISTING_VERSION:
		return "unsupported listing version"
	var mod_id := str(listing.get("id", ""))
	if mod_id == "" or mod_id.length() > 64:
		return "bad mod id"
	for ch in mod_id:
		if not ((ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9")
				or ch in ["-", "_"]):
			return "mod id has unsafe characters: " + mod_id
	var files: Variant = listing.get("files", [])
	if typeof(files) != TYPE_ARRAY or files.is_empty() \
			or files.size() > MAX_FILES:
		return "bad file list"
	var total := 0
	var has_manifest := false
	for entry in files:
		if typeof(entry) != TYPE_DICTIONARY:
			return "bad file entry"
		var path := str(entry.get("path", ""))
		if not is_safe_path(path):
			return "unsafe or code file in listing: " + path
		if path == "mod.toml":
			has_manifest = true
		var size := int(entry.get("size", -1))
		if size < 0 or size > MAX_FILE_BYTES:
			return "file too large: " + path
		total += size
	if not has_manifest:
		return "listing has no mod.toml manifest"
	if total > MAX_TOTAL_BYTES:
		return "mod too large (%d bytes, cap %d)" % [total, MAX_TOTAL_BYTES]
	return ""

## Install a validated listing under base_dir/<id>/. Every file's
## sha256 is verified before anything is written.
static func install_listing(listing: Dictionary,
		base_dir: String = MODS_DIR) -> Dictionary:
	var err := validate_listing(listing)
	if err != "":
		return {"ok": false, "error": err}
	var decoded: Dictionary = {}
	for entry in listing["files"]:
		var data := Marshalls.base64_to_raw(str(entry["content_b64"]))
		if data.size() != int(entry["size"]) \
				or _sha256_hex(data) != str(entry["sha256"]):
			return {"ok": false,
				"error": "hash mismatch: " + str(entry["path"])}
		decoded[str(entry["path"])] = data
	var target_dir := "%s/%s" % [base_dir, listing["id"]]
	for path in decoded:
		var full: String = target_dir + "/" + str(path)
		DirAccess.make_dir_recursive_absolute(full.get_base_dir())
		var f := FileAccess.open(full, FileAccess.WRITE)
		if f == null:
			return {"ok": false, "error": "cannot write " + full}
		f.store_buffer(decoded[path])
	return {"ok": true, "path": target_dir,
		"files": decoded.size(), "error": ""}

## Package a local mod directory (user://mods/<id> shape) for publish.
static func package_local_mod(dir_path: String,
		author_npub: String) -> Dictionary:
	var manifest_path := dir_path + "/mod.toml"
	if not FileAccess.file_exists(manifest_path):
		return {"error": "no mod.toml in " + dir_path}
	var meta := parse_manifest(
		FileAccess.get_file_as_string(manifest_path))
	if str(meta.get("id", "")) == "":
		return {"error": "mod.toml has no id"}
	var files: Dictionary = {}
	_collect_files(dir_path, dir_path, files)
	return build_listing(files, meta, author_npub)

static func _collect_files(root: String, dir_path: String,
		files: Dictionary) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for file in dir.get_files():
		var full: String = dir_path + "/" + file
		var rel: String = full.trim_prefix(root + "/")
		if is_safe_path(rel):
			files[rel] = FileAccess.get_file_as_bytes(full)
	for sub in dir.get_directories():
		_collect_files(root, dir_path + "/" + sub, files)

## Minimal mod.toml reader (flat key = "value" / number / [list]).
static func parse_manifest(text: String) -> Dictionary:
	var meta: Dictionary = {}
	for line in text.split("\n"):
		var trimmed := line.strip_edges()
		if trimmed == "" or trimmed.begins_with("#") \
				or not trimmed.contains("="):
			continue
		var key := trimmed.get_slice("=", 0).strip_edges()
		var value := trimmed.get_slice("=", 1).strip_edges()
		if value.begins_with('"') and value.ends_with('"') \
				and value.length() >= 2:
			meta[key] = value.substr(1, value.length() - 2)
		elif value.is_valid_int():
			meta[key] = int(value)
		elif value.begins_with("["):
			var items: Array = []
			for part in value.trim_prefix("[").trim_suffix("]").split(","):
				var item := part.strip_edges().trim_prefix('"') \
					.trim_suffix('"')
				if item != "":
					items.append(item)
			meta[key] = items
	return meta

static func scan_installed(base_dir: String = MODS_DIR) -> Array:
	var out: Array = []
	DirAccess.make_dir_recursive_absolute(base_dir)
	var dir := DirAccess.open(base_dir)
	if dir == null:
		return out
	for sub in dir.get_directories():
		var manifest := "%s/%s/mod.toml" % [base_dir, sub]
		if FileAccess.file_exists(manifest):
			var meta := parse_manifest(
				FileAccess.get_file_as_string(manifest))
			meta["dir"] = sub
			out.append(meta)
	return out

static func version_newer(a: String, b: String) -> bool:
	# True when version a > b (dotted numeric compare).
	var pa := a.split(".")
	var pb := b.split(".")
	for i in maxi(pa.size(), pb.size()):
		var va := int(pa[i]) if i < pa.size() else 0
		var vb := int(pb[i]) if i < pb.size() else 0
		if va != vb:
			return va > vb
	return false

# ---------------------------------------------------------------------------
# Browser UI
# ---------------------------------------------------------------------------

func setup(p_bundled: Array) -> void:
	bundled = p_bundled
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false
	_dim = ColorRect.new()
	_dim.color = Color(0.02, 0.02, 0.05, 0.88)
	add_child(_dim)
	_panel = PanelContainer.new()
	add_child(_panel)
	var panel := _panel
	_layout_panel()
	get_viewport().size_changed.connect(_layout_panel)
	var vbox := VBoxContainer.new()
	panel.add_child(vbox)
	var title := Label.new()
	title.text = "Mod Browser — relay listings (data packs)"
	title.add_theme_font_size_override("font_size", 24)
	vbox.add_child(title)
	_status = Label.new()
	_status.text = status_text
	vbox.add_child(_status)
	var toolbar := HBoxContainer.new()
	vbox.add_child(toolbar)
	_search = LineEdit.new()
	_search.placeholder_text = "Search mods…"
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(func(_t: String) -> void: _refresh_list())
	toolbar.add_child(_search)
	var refresh_btn := Button.new()
	refresh_btn.text = "Refresh relay"
	refresh_btn.pressed.connect(func() -> void:
		set_status("Querying relay for mod listings…")
		refresh_requested.emit())
	toolbar.add_child(refresh_btn)
	var close_btn := Button.new()
	close_btn.text = "Close"
	close_btn.pressed.connect(func() -> void: set_open(false))
	toolbar.add_child(close_btn)
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(split)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(400, 0)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(scroll)
	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_list_box)
	var detail_box := VBoxContainer.new()
	detail_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.add_child(detail_box)
	_detail = Label.new()
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail.text = "Select a mod."
	_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail_box.add_child(_detail)
	var install_btn := Button.new()
	install_btn.text = "Install selected"
	install_btn.pressed.connect(func() -> void:
		if not _selected.is_empty() and _selected.has("files"):
			install_requested.emit(_selected))
	detail_box.add_child(install_btn)
	installed = scan_installed()
	_refresh_list()

func _layout_panel() -> void:
	if _panel == null:
		return
	# Absolute layout from the viewport: this Control hangs off a
	# Node3D, so anchor-relative sizing collapses to a 0-size parent.
	var vp := get_viewport_rect().size
	var w := minf(840.0, vp.x - 32.0)
	var h := minf(600.0, vp.y - 32.0)
	_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_panel.position = Vector2((vp.x - w) * 0.5, (vp.y - h) * 0.5)
	_panel.size = Vector2(w, h)
	if _dim:
		_dim.position = Vector2.ZERO
		_dim.size = vp

func set_open(open: bool) -> void:
	visible = open
	_layout_panel()
	if open:
		installed = scan_installed()
		_refresh_list()
	browser_toggled.emit(open)

func set_status(text: String) -> void:
	status_text = text
	if _status:
		_status.text = text

func add_listing(listing: Dictionary) -> void:
	# Replace same id+author (addressable event semantics).
	for i in listings.size():
		if listings[i]["id"] == listing["id"] \
				and listings[i].get("_author_pubkey", "") \
					== listing.get("_author_pubkey", ""):
			listings[i] = listing
			_refresh_list()
			return
	listings.append(listing)
	_refresh_list()

func _installed_version(mod_id: String) -> String:
	for meta in installed:
		if str(meta.get("id", "")) == mod_id:
			return str(meta.get("version", ""))
	return ""

func _refresh_list() -> void:
	if _list_box == null:
		return
	for child in _list_box.get_children():
		child.queue_free()
	var query := _search.text.to_lower() if _search else ""
	var rows: Array = []
	for entry in bundled:
		rows.append({"name": entry["name"], "id": entry["id"],
			"mod_version": entry["version"], "source": entry["source"],
			"description": "Ships with Argutara."})
	for listing in listings:
		var row: Dictionary = listing.duplicate()
		row["source"] = "relay"
		rows.append(row)
	for row in rows:
		var hay := ("%s %s %s" % [row["name"], row["id"],
			row.get("description", "")]).to_lower()
		if query != "" and not hay.contains(query):
			continue
		var have := _installed_version(str(row["id"]))
		var badge := ""
		if have != "":
			badge = " · installed v%s%s" % [have,
				" (update!)" if version_newer(
					str(row["mod_version"]), have) else ""]
		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.text = "%s v%s (%s)%s" % [row["name"], row["mod_version"],
			row["source"], badge]
		var captured: Dictionary = row
		btn.pressed.connect(func() -> void: _select(captured))
		_list_box.add_child(btn)

func _select(row: Dictionary) -> void:
	_selected = row
	var lines := [
		"%s  v%s" % [row["name"], row["mod_version"]],
		"id: %s · source: %s" % [row["id"], row.get("source", "?")],
	]
	if str(row.get("description", "")) != "":
		lines.append(str(row["description"]))
	if row.has("files"):
		lines.append("%d files · %d bytes · api v%d · side %s" % [
			row["files"].size(), int(row.get("total_bytes", 0)),
			int(row.get("api_version", 1)), str(row.get("side", "both"))])
		if str(row.get("license", "")) != "":
			lines.append("license: " + str(row["license"]))
		if str(row.get("author_npub", "")) != "":
			lines.append("author: " + str(row["author_npub"]).substr(0, 24) + "…")
		var have := _installed_version(str(row["id"]))
		lines.append("installed: %s" % (("v" + have) if have != ""
			else "no"))
	else:
		lines.append("Bundled with the game — nothing to install.")
	_detail.text = "\n".join(lines)

# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	var files := {
		"mod.toml": "id = \"testmod\"\nname = \"Test Mod\"\nversion = \"1.2.0\"\napi_version = 1\n".to_utf8_buffer(),
		"data/blocks.toml": "[ember]\nhardness = 2\n".to_utf8_buffer(),
	}
	var meta := {"id": "testmod", "name": "Test Mod", "version": "1.2.0",
		"api_version": 1, "description": "A test.", "license": "MIT"}
	var listing := build_listing(files, meta, "npub1test")
	if listing.has("error"):
		failures.append("mod listing build failed: %s" % listing["error"])
		return failures
	# Sign / parse roundtrip + tamper.
	var privkey := "0000000000000000000000000000000000000000000000000000000000000001"
	var event := build_relay_event(listing, privkey)
	var parsed := parse_relay_event(event)
	if parsed.has("error") or parsed["id"] != "testmod":
		failures.append("mod listing relay roundtrip failed")
	var tampered := event.duplicate(true)
	tampered["content"] = "{}"
	if not parse_relay_event(tampered).has("error"):
		failures.append("mod listing tamper accepted")
	# Install + scan.
	var base := "user://sys_test_mods"
	var result := install_listing(listing, base)
	if not result["ok"]:
		failures.append("mod install failed: %s" % result["error"])
	var scanned := scan_installed(base)
	if scanned.size() != 1 or str(scanned[0].get("id", "")) != "testmod" \
			or str(scanned[0].get("version", "")) != "1.2.0":
		failures.append("mod scan_installed wrong: %s" % str(scanned))
	# Package the installed copy back up (publish path).
	var repackaged := package_local_mod(base + "/testmod", "npub1test")
	if repackaged.has("error") \
			or repackaged["files"].size() != listing["files"].size():
		failures.append("mod package_local_mod failed")
	# Hash tamper rejected at install.
	var evil := listing.duplicate(true)
	evil["files"][1]["content_b64"] = Marshalls.raw_to_base64(
		"pwned".to_utf8_buffer())
	if install_listing(evil, base)["ok"]:
		failures.append("mod install accepted hash mismatch")
	# Code files and traversal rejected at validation.
	var code_listing := build_listing(
		{"mod.toml": files["mod.toml"],
			"evil.gd": "extends Node".to_utf8_buffer()}, meta, "npub1test")
	if not code_listing.has("error"):
		failures.append("mod listing accepted a code file")
	if is_safe_path("../escape.toml") or is_safe_path("/abs.toml") \
			or is_safe_path("data/../../x.toml") \
			or not is_safe_path("data/blocks.toml"):
		failures.append("mod path safety wrong")
	# Manifest parse + version compare.
	var parsed_meta := parse_manifest(
		"id = \"x\"\nversion = \"0.2.0\"\napi_version = 1\ndependencies = [\"a\", \"b\"]\n")
	if str(parsed_meta.get("id", "")) != "x" \
			or int(parsed_meta.get("api_version", 0)) != 1 \
			or parsed_meta.get("dependencies", []).size() != 2:
		failures.append("mod manifest parse wrong")
	if not version_newer("1.2.0", "1.1.9") or version_newer("1.0.0", "1.0.0") \
			or version_newer("0.9", "1.0"):
		failures.append("mod version compare wrong")
	# Cleanup test install.
	DirAccess.remove_absolute(base + "/testmod/data/blocks.toml")
	DirAccess.remove_absolute(base + "/testmod/mod.toml")
	return failures
