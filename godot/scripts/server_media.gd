extends RefCounted

# Server-sent media by hash (v0.23.0): a server offers a manifest of
# media entries (images/audio/video/models/textures/skins/capes/
# discs); the client downloads only after explicit consent, verifies
# sha256 + size + magic bytes, and caches content-addressed under
# user://server_media/<sha256>.<ext>. Code is rejected at every
# layer: manifest validation (extension/mime/kind allowlists, no
# archives), URL rules (https only, no credentials), and byte
# sniffing (a PNG must start with PNG magic, etc.) so a mislabelled
# script can never land in the cache. Nothing here executes, loads
# as a scene/script, or auto-downloads: main owns transport (HTTP /
# relay / blossom fetch) and the consent prompt; this module owns
# the manifest format, verification, cache, and download planning.
#
# Relay route mirrors relay_mods.gd: signed kind-30078 listing,
# d = "argutara-media:<server_id>", t = "argutara-media". The
# manifest itself carries hashes, not bytes, so it stays small.

const Nostr := preload("res://scripts/nostr_identity.gd")

const MANIFEST_VERSION := 1
const MAX_ENTRIES := 256
const MAX_TOTAL_BYTES := 256 * 1024 * 1024
const CACHE_CAP_BYTES := 256 * 1024 * 1024
const DEFAULT_CACHE_DIR := "user://server_media"

# kind -> {mimes, extensions, max_bytes}
const MEDIA_KINDS := {
	"image": {"mimes": ["image/png", "image/jpeg", "image/webp"],
		"extensions": ["png", "jpg", "jpeg", "webp"],
		"max_bytes": 16 * 1024 * 1024},
	"texture": {"mimes": ["image/png"],
		"extensions": ["png"], "max_bytes": 16 * 1024 * 1024},
	"skin": {"mimes": ["image/png"], "extensions": ["png"],
		"max_bytes": 2 * 1024 * 1024},
	"cape": {"mimes": ["image/png"], "extensions": ["png"],
		"max_bytes": 2 * 1024 * 1024},
	"audio": {"mimes": ["audio/ogg", "audio/mpeg", "audio/wav",
			"audio/x-wav"],
		"extensions": ["ogg", "mp3", "wav"],
		"max_bytes": 32 * 1024 * 1024},
	"disc": {"mimes": ["audio/ogg", "audio/mpeg"],
		"extensions": ["ogg", "mp3"], "max_bytes": 32 * 1024 * 1024},
	"video": {"mimes": ["video/ogg", "video/webm", "video/mp4"],
		"extensions": ["ogv", "webm", "mp4"],
		"max_bytes": 128 * 1024 * 1024},
	"model": {"mimes": ["model/gltf-binary", "model/gltf+json"],
		"extensions": ["glb", "gltf"],
		"max_bytes": 32 * 1024 * 1024},
}
# Extensions that are code/archives/executables: rejected even if a
# future kind allowlist slips. Archives are out entirely — a zip is
# a code-delivery vehicle, not media.
const REJECT_EXTENSIONS := ["gd", "gdscript", "gdextension", "dll",
	"so", "dylib", "exe", "com", "bat", "cmd", "sh", "bash", "ps1",
	"js", "mjs", "ts", "lua", "py", "rb", "wasm", "pck", "zip",
	"tar", "gz", "xz", "7z", "rar", "jar", "apk", "tscn", "tres",
	"res", "import", "cfg", "toml", "json", "html", "htm", "svg"]
# Note: svg is rejected on purpose (scriptable XML), json only as
# glTF payload sniffed below, never as a standalone entry kind.

var cache_dir := DEFAULT_CACHE_DIR
var trusted_servers: Dictionary = {} # server_id -> true (consent)
var _index: Dictionary = {} # sha256 -> {ext, size, kind, last_used}
var _index_loaded := false
# Persistent per-server trust, hash-bound: consent is recorded for
# one exact manifest (its canonical hash + entry hash set), never
# for "this server, whatever it sends next". A changed manifest
# re-prompts; a declined manifest stays declined until it changes.
# trust_path is injectable for selftest; production lives beside
# the cache so clearing media also clears trust.
var trust_path := "" # "" = cache_dir + "/trust.json"
var _trust: Dictionary = {} # server_id -> record (see record_consent)
var _trust_loaded := false

static func sha256_hex(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish().hex_encode()

static func relay_d_tag(server_id: String) -> String:
	return "argutara-media:" + server_id

static func browse_filter(limit: int = 50) -> Dictionary:
	return {"kinds": [30078], "#t": ["argutara-media"], "limit": limit}

# ---------------------------------------------------------------------------
# Manifest build / validate
# ---------------------------------------------------------------------------

## entries: [{id, kind, name, sha256, size, mime, url, license,
## author}] — build_manifest stamps app/kind/version and validates.
static func build_manifest(server_id: String, server_name: String,
		entries: Array) -> Dictionary:
	var manifest := {"app": "argutara", "kind": "server-media",
		"version": MANIFEST_VERSION, "server_id": server_id,
		"server_name": server_name, "entries": entries,
		"created_unix": int(Time.get_unix_time_from_system())}
	var err := validate_manifest(manifest)
	if err != "":
		return {"error": err}
	return manifest

static func _extension_of(name_or_url: String) -> String:
	var path := name_or_url.split("?")[0].split("#")[0]
	var base := path.get_file()
	var dot := base.rfind(".")
	return base.substr(dot + 1).to_lower() if dot >= 0 else ""

static func validate_entry(entry: Dictionary) -> String:
	var id := str(entry.get("id", ""))
	if id == "" or id.length() > 64 or "/" in id or "\\" in id \
			or ".." in id:
		return "bad entry id: " + id
	var kind := str(entry.get("kind", ""))
	if not MEDIA_KINDS.has(kind):
		return "unknown media kind: " + kind
	var spec: Dictionary = MEDIA_KINDS[kind]
	var name := str(entry.get("name", ""))
	if name == "" or "/" in name or "\\" in name or ".." in name \
			or name.begins_with("."):
		return "bad entry name (no paths): " + name
	var ext := _extension_of(name)
	if ext in REJECT_EXTENSIONS:
		return "rejected code/archive extension: ." + ext
	if ext not in spec["extensions"]:
		return "extension .%s not allowed for kind %s" % [ext, kind]
	var mime := str(entry.get("mime", "")).to_lower()
	if mime not in spec["mimes"]:
		return "mime %s not allowed for kind %s" % [mime, kind]
	var digest := str(entry.get("sha256", "")).to_lower()
	if digest.length() != 64 or not digest.is_valid_hex_number(false):
		return "entry sha256 must be 64 hex chars"
	var size := int(entry.get("size", 0))
	if size <= 0 or size > int(spec["max_bytes"]):
		return "entry size %d out of range for kind %s" % [size, kind]
	var url := str(entry.get("url", ""))
	if url != "":
		var lower := url.to_lower()
		if not lower.begins_with("https://"):
			return "media url must be https (no http/file/data)"
		var authority := lower.substr(8).split("/")[0]
		if "@" in authority or authority == "":
			return "media url may not carry credentials"
		var url_ext := _extension_of(url)
		if url_ext in REJECT_EXTENSIONS:
			return "media url points at code/archive: ." + url_ext
		# Content-addressed URLs (blossom-style .../<sha256>) have no
		# extension; if one is present it must agree with the name.
		if url_ext != "" and url_ext != ext \
				and not (ext == "jpg" and url_ext == "jpeg") \
				and not (ext == "jpeg" and url_ext == "jpg"):
			return "url extension disagrees with entry name"
	return ""

static func validate_manifest(manifest: Dictionary) -> String:
	if str(manifest.get("app", "")) != "argutara" \
			or str(manifest.get("kind", "")) != "server-media":
		return "not a server-media manifest"
	if int(manifest.get("version", 0)) != MANIFEST_VERSION:
		return "unsupported manifest version"
	var server_id := str(manifest.get("server_id", ""))
	if server_id == "" or server_id.length() > 128 \
			or "/" in server_id or ".." in server_id:
		return "bad server_id"
	var entries: Variant = manifest.get("entries", null)
	if typeof(entries) != TYPE_ARRAY:
		return "manifest entries must be an array"
	if entries.size() > MAX_ENTRIES:
		return "too many entries (%d > %d)" % [entries.size(), MAX_ENTRIES]
	var seen_ids: Dictionary = {}
	var seen_hashes: Dictionary = {}
	var total := 0
	for entry in entries:
		if typeof(entry) != TYPE_DICTIONARY:
			return "manifest entry is not an object"
		var err := validate_entry(entry)
		if err != "":
			return err
		var id := str(entry["id"])
		if seen_ids.has(id):
			return "duplicate entry id: " + id
		seen_ids[id] = true
		var digest := str(entry["sha256"]).to_lower()
		if seen_hashes.has(digest) \
				and str(seen_hashes[digest]) != str(entry["kind"]):
			return "same hash claimed as two kinds"
		seen_hashes[digest] = entry["kind"]
		total += int(entry["size"])
		if total > MAX_TOTAL_BYTES:
			return "manifest total exceeds %d bytes" % MAX_TOTAL_BYTES
	return ""

# ---------------------------------------------------------------------------
# Byte verification: hash + size + magic sniff. This is the layer
# that stops a renamed script: bytes must look like the declared
# media type, not just hash-match a lying manifest.
# ---------------------------------------------------------------------------
static func sniff_kind(data: PackedByteArray) -> String:
	if data.size() >= 8 and data.slice(0, 8) == PackedByteArray(
			[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]):
		return "png"
	if data.size() >= 3 and data[0] == 0xFF and data[1] == 0xD8 \
			and data[2] == 0xFF:
		return "jpeg"
	if data.size() >= 12 and data.slice(0, 4).get_string_from_ascii() == "RIFF" \
			and data.slice(8, 12).get_string_from_ascii() == "WEBP":
		return "webp"
	if data.size() >= 12 and data.slice(0, 4).get_string_from_ascii() == "RIFF" \
			and data.slice(8, 12).get_string_from_ascii() == "WAVE":
		return "wav"
	if data.size() >= 4 and data.slice(0, 4).get_string_from_ascii() == "OggS":
		return "ogg" # audio or video; kind check narrows it
	if data.size() >= 3 and data.slice(0, 3).get_string_from_ascii() == "ID3":
		return "mp3"
	if data.size() >= 2 and data[0] == 0xFF and (data[1] & 0xE0) == 0xE0:
		return "mp3" # MPEG frame sync
	if data.size() >= 4 and data[0] == 0x1A and data[1] == 0x45 \
			and data[2] == 0xDF and data[3] == 0xA3:
		return "webm" # EBML
	if data.size() >= 8 and data.slice(4, 8).get_string_from_ascii() == "ftyp":
		return "mp4"
	if data.size() >= 4 and data.slice(0, 4).get_string_from_ascii() == "glTF":
		return "glb"
	if data.size() >= 1 and data[0] == 0x7B: # '{' — maybe glTF JSON
		var text := data.slice(0, mini(data.size(), 4096)) \
			.get_string_from_utf8()
		if "\"asset\"" in text and "\"version\"" in text:
			return "gltf"
		return "json"
	return "unknown"

static func verify_bytes(entry: Dictionary, data: PackedByteArray) -> String:
	var err := validate_entry(entry)
	if err != "":
		return err
	if data.size() != int(entry["size"]):
		return "size mismatch: got %d, manifest says %d" % [
			data.size(), int(entry["size"])]
	if sha256_hex(data) != str(entry["sha256"]).to_lower():
		return "sha256 mismatch — bytes do not match manifest hash"
	var sniffed := sniff_kind(data)
	var ext := _extension_of(str(entry["name"]))
	var expected := ext
	if ext == "jpg":
		expected = "jpeg"
	if ext == "ogv":
		expected = "ogg"
	if sniffed != expected:
		return "magic bytes say '%s', entry claims '.%s' — rejected" % [
			sniffed, ext]
	return ""

# ---------------------------------------------------------------------------
# Consent + download planning. A server can offer; only the player
# accepts. plan() never fetches — main shows prompt_summary(), and
# only on accept calls trust_server() + fetches plan["to_fetch"]
# through its transport, handing bytes back to accept_download().
# ---------------------------------------------------------------------------
func prompt_summary(manifest: Dictionary) -> String:
	var err := validate_manifest(manifest)
	if err != "":
		return "Invalid media manifest: " + err
	var plan := plan_downloads(manifest)
	return "%s wants to send %d media file(s) (%.1f MB new, %d already cached). Media only — no code. Accept?" % [
		str(manifest.get("server_name", manifest["server_id"])),
		plan["to_fetch"].size(),
		float(plan["fetch_bytes"]) / 1048576.0,
		plan["cached"].size()]

## Pure dialog content (selftestable without a scene tree): what
## the player is being asked, in plain terms — who, what kinds,
## how much is new vs cached, the exact manifest hash consent
## binds to, and what changed since the last accepted manifest.
func consent_dialog_model(manifest: Dictionary) -> Dictionary:
	var err := validate_manifest(manifest)
	if err != "":
		return {"error": err}
	var plan := plan_downloads(manifest)
	var decision := consent_decision(manifest)
	var kinds: Dictionary = {}
	for entry in manifest["entries"]:
		kinds[str(entry["kind"])] = int(kinds.get(entry["kind"], 0)) + 1
	var kind_parts: Array[String] = []
	var kind_names := kinds.keys()
	kind_names.sort()
	for kind in kind_names:
		kind_parts.append("%d %s" % [int(kinds[kind]), kind])
	var server_name := str(manifest.get("server_name",
		manifest["server_id"]))
	var lines: Array[String] = []
	lines.append("%s (%s) wants to send media to your game." % [
		server_name, str(manifest["server_id"])])
	if str(decision["state"]) == "changed":
		lines.append("This server's media changed since you last "
			+ "accepted: %d file(s) added, %d removed. Consent "
			+ "does not carry over — please review again." % [
			decision["added"].size(), decision["removed"].size()])
	lines.append("Files: %s" % ", ".join(kind_parts))
	lines.append("Download: %.1f MB new, %d file(s) already cached." % [
		float(plan["fetch_bytes"]) / 1048576.0,
		plan["cached"].size()])
	var shown := 0
	for entry in plan["to_fetch"]:
		if shown >= 8:
			lines.append("…and %d more" % (plan["to_fetch"].size() - shown))
			break
		lines.append("• %s (%s, %.0f KB)" % [str(entry["name"]),
			str(entry["kind"]), float(entry["size"]) / 1024.0])
		shown += 1
	lines.append("Media only — images/audio/video/models, verified "
		+ "by hash. No code, scripts, or archives can be sent.")
	lines.append("Manifest: %s…" % str(decision["manifest_hash"]).substr(0, 16))
	if str(manifest.get("publisher_pubkey", "")) != "":
		lines.append("Publisher: %s…" % str(
			manifest["publisher_pubkey"]).substr(0, 16))
	return {"title": "Server media request",
		"body": "\n".join(lines),
		"accept_label": "Download media",
		"decline_label": "Decline",
		"state": decision["state"],
		"needs_prompt": decision["needs_prompt"],
		"manifest_hash": decision["manifest_hash"],
		"fetch_bytes": plan["fetch_bytes"],
		"to_fetch": plan["to_fetch"], "cached": plan["cached"]}

## Build the actual consent dialog. Caller adds it to the tree and
## popup_centered()s it; on_decision(accepted: bool,
## manifest_hash: String) fires exactly once. The dialog records
## nothing itself — caller runs record_consent(manifest, accepted)
## then fetches plan entries through its transport. Declining (or
## closing) is a real recorded answer, not a silent dismissal.
func build_consent_dialog(manifest: Dictionary,
		on_decision: Callable) -> ConfirmationDialog:
	var model := consent_dialog_model(manifest)
	var dialog := ConfirmationDialog.new()
	dialog.title = str(model.get("title", "Server media request"))
	dialog.dialog_text = str(model.get("body",
		"Invalid media manifest: " + str(model.get("error", ""))))
	dialog.ok_button_text = str(model.get("accept_label", "Download"))
	dialog.cancel_button_text = str(model.get("decline_label", "Decline"))
	dialog.min_size = Vector2i(520, 0)
	var decided := {"done": false}
	var digest := str(model.get("manifest_hash", ""))
	dialog.confirmed.connect(func() -> void:
		if not decided["done"]:
			decided["done"] = true
			on_decision.call(true, digest))
	dialog.canceled.connect(func() -> void:
		if not decided["done"]:
			decided["done"] = true
			on_decision.call(false, digest))
	# Free after either answer so callers cannot leak dialogs.
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	return dialog

func trust_server(server_id: String) -> void:
	# Legacy in-memory consent (no manifest at hand). Prefer
	# record_consent(manifest, true): it persists and hash-binds.
	trusted_servers[server_id] = true

func untrust_server(server_id: String) -> void:
	trusted_servers.erase(server_id)
	_load_trust()
	if _trust.has(server_id):
		_trust.erase(server_id)
		_save_trust()

func is_trusted(server_id: String) -> bool:
	return bool(trusted_servers.get(server_id, false))

# ---------------------------------------------------------------------------
# Persistent, hash-bound consent.
# ---------------------------------------------------------------------------

## Canonical manifest identity: server + sorted entry tuples.
## Entry order, created_unix and server_name do not affect it; any
## added/removed/changed file (id/kind/name/hash/size/mime) does.
static func manifest_hash(manifest: Dictionary) -> String:
	var lines: Array[String] = []
	for entry in manifest.get("entries", []):
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		lines.append("|".join([str(entry.get("id", "")),
			str(entry.get("kind", "")), str(entry.get("name", "")),
			str(entry.get("sha256", "")).to_lower(),
			str(int(entry.get("size", 0))),
			str(entry.get("mime", "")).to_lower()]))
	lines.sort()
	var canonical := "argutara-media-v1\n%s\n%s" % [
		str(manifest.get("server_id", "")), "\n".join(lines)]
	return sha256_hex(canonical.to_utf8_buffer())

static func entry_hashes(manifest: Dictionary) -> Array:
	var hashes: Array = []
	for entry in manifest.get("entries", []):
		if typeof(entry) == TYPE_DICTIONARY:
			hashes.append(str(entry.get("sha256", "")).to_lower())
	hashes.sort()
	return hashes

func _trust_file() -> String:
	return trust_path if trust_path != "" else cache_dir + "/trust.json"

func _load_trust() -> void:
	if _trust_loaded:
		return
	_trust_loaded = true
	if FileAccess.file_exists(_trust_file()):
		var parsed: Variant = JSON.parse_string(
			FileAccess.get_file_as_string(_trust_file()))
		if typeof(parsed) == TYPE_DICTIONARY \
				and int(parsed.get("version", 0)) == 1 \
				and typeof(parsed.get("servers", null)) == TYPE_DICTIONARY:
			_trust = parsed["servers"]
			for server_id in _trust:
				if str(_trust[server_id].get("state", "")) == "accepted":
					trusted_servers[server_id] = true

func _save_trust() -> void:
	_ensure_cache_dir()
	var dir := _trust_file().get_base_dir()
	if dir != "":
		DirAccess.make_dir_recursive_absolute(
			ProjectSettings.globalize_path(dir))
	# Write-then-rename: a crash never leaves a torn trust file
	# that could be misread as consent.
	var tmp := _trust_file() + ".part"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"version": 1, "servers": _trust}))
	f.close()
	DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp),
		ProjectSettings.globalize_path(_trust_file()))

## What the player already decided about THIS manifest:
## {state: trusted|changed|declined|unasked|invalid, manifest_hash,
##  needs_prompt, added, removed, record}. "changed" = previously
## accepted a different manifest from this server: re-prompt, and
## accept_download refuses until the new hash is accepted.
func consent_decision(manifest: Dictionary) -> Dictionary:
	var err := validate_manifest(manifest)
	if err != "":
		return {"state": "invalid", "error": err,
			"needs_prompt": false, "manifest_hash": ""}
	_load_trust()
	var server_id := str(manifest["server_id"])
	var digest := manifest_hash(manifest)
	var record: Dictionary = _trust.get(server_id, {})
	var out := {"manifest_hash": digest, "record": record,
		"added": [], "removed": []}
	if record.is_empty():
		out["state"] = "unasked"
		out["needs_prompt"] = true
		return out
	var old_hashes: Array = record.get("hashes", [])
	var new_hashes := entry_hashes(manifest)
	for h in new_hashes:
		if h not in old_hashes:
			out["added"].append(h)
	for h in old_hashes:
		if h not in new_hashes:
			out["removed"].append(h)
	if str(record.get("manifest_hash", "")) == digest:
		out["state"] = "trusted" \
			if str(record.get("state", "")) == "accepted" else "declined"
		out["needs_prompt"] = false
	elif str(record.get("state", "")) == "accepted":
		out["state"] = "changed"
		out["needs_prompt"] = true
	else:
		# Declined an older manifest; a new offer may be asked once.
		out["state"] = "unasked"
		out["needs_prompt"] = true
	return out

## Record the player's answer for this exact manifest and persist
## it. Returns the stored record (or {error}).
func record_consent(manifest: Dictionary, accepted: bool) -> Dictionary:
	var err := validate_manifest(manifest)
	if err != "":
		return {"error": err}
	_load_trust()
	var server_id := str(manifest["server_id"])
	var total := 0
	for entry in manifest["entries"]:
		total += int(entry["size"])
	var record := {
		"state": "accepted" if accepted else "declined",
		"manifest_hash": manifest_hash(manifest),
		"hashes": entry_hashes(manifest),
		"entry_count": manifest["entries"].size(),
		"total_bytes": total,
		"server_name": str(manifest.get("server_name", server_id)),
		"publisher_pubkey": str(manifest.get("publisher_pubkey", "")),
		"updated_unix": int(Time.get_unix_time_from_system()),
	}
	_trust[server_id] = record
	if accepted:
		trusted_servers[server_id] = true
	else:
		trusted_servers.erase(server_id)
	_save_trust()
	return record

func trust_record(server_id: String) -> Dictionary:
	_load_trust()
	return _trust.get(server_id, {})

## True only when consent covers this exact manifest (persistent
## hash-bound record, or legacy in-memory trust with no record).
func consent_covers(manifest: Dictionary) -> bool:
	var decision := consent_decision(manifest)
	if str(decision["state"]) == "trusted":
		return true
	if str(decision["state"]) == "unasked" \
			and is_trusted(str(manifest.get("server_id", ""))):
		return true # legacy trust_server() path, no record yet
	return false

func plan_downloads(manifest: Dictionary) -> Dictionary:
	var err := validate_manifest(manifest)
	if err != "":
		return {"error": err, "to_fetch": [], "cached": [],
			"rejected": [], "fetch_bytes": 0}
	var to_fetch: Array = []
	var cached: Array = []
	var fetch_bytes := 0
	for entry in manifest["entries"]:
		if has_cached(str(entry["sha256"])):
			cached.append(entry)
		else:
			to_fetch.append(entry)
			fetch_bytes += int(entry["size"])
	var decision := consent_decision(manifest)
	return {"server_id": manifest["server_id"],
		"trusted": consent_covers(manifest),
		"consent_state": decision["state"],
		"manifest_hash": decision["manifest_hash"],
		"needs_prompt": decision["needs_prompt"],
		"to_fetch": to_fetch, "cached": cached, "rejected": [],
		"fetch_bytes": fetch_bytes}

## Hand fetched bytes back here. Consent is enforced and
## hash-bound: bytes for a manifest the player has not accepted
## (including a changed manifest from a previously trusted
## server) are refused even if main fetched them early, and the
## entry itself must be part of that accepted manifest.
func accept_download(manifest: Dictionary, entry: Dictionary,
		data: PackedByteArray) -> Dictionary:
	if not consent_covers(manifest):
		return {"error": "media not consented for this manifest ("
			+ str(consent_decision(manifest)["state"]) + ")"}
	if str(entry.get("sha256", "")).to_lower() \
			not in entry_hashes(manifest):
		return {"error": "entry is not part of the consented manifest"}
	var err := verify_bytes(entry, data)
	if err != "":
		return {"error": err}
	return store_bytes(entry, data)

# ---------------------------------------------------------------------------
# Content-addressed cache. Files are named by hash only; the entry
# name never touches the filesystem, so traversal is impossible by
# construction. Index tracks size/kind/last_used for LRU eviction.
# ---------------------------------------------------------------------------
func cache_path(sha256: String, ext: String) -> String:
	return cache_dir + "/" + sha256.to_lower() + "." + ext.to_lower()

func _ensure_cache_dir() -> void:
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(cache_dir))

func _load_index() -> void:
	if _index_loaded:
		return
	_index_loaded = true
	var path := cache_dir + "/index.json"
	if FileAccess.file_exists(path):
		var parsed: Variant = JSON.parse_string(
			FileAccess.get_file_as_string(path))
		if typeof(parsed) == TYPE_DICTIONARY:
			_index = parsed

func _save_index() -> void:
	_ensure_cache_dir()
	var f := FileAccess.open(cache_dir + "/index.json", FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(_index))
		f.close()

func has_cached(sha256: String) -> bool:
	_load_index()
	var digest := sha256.to_lower()
	if not _index.has(digest):
		return false
	return FileAccess.file_exists(
		cache_path(digest, str(_index[digest]["ext"])))

## Store verified bytes. Writes to a temp name then renames so a
## crash never leaves a half file under a trusted hash name.
func store_bytes(entry: Dictionary, data: PackedByteArray) -> Dictionary:
	var err := verify_bytes(entry, data)
	if err != "":
		return {"error": err}
	_load_index()
	_ensure_cache_dir()
	var digest := str(entry["sha256"]).to_lower()
	var ext := _extension_of(str(entry["name"]))
	var final_path := cache_path(digest, ext)
	if not FileAccess.file_exists(final_path):
		var tmp_path := final_path + ".part"
		var f := FileAccess.open(tmp_path, FileAccess.WRITE)
		if f == null:
			return {"error": "cannot write cache file"}
		f.store_buffer(data)
		f.close()
		var rename_err := DirAccess.rename_absolute(
			ProjectSettings.globalize_path(tmp_path),
			ProjectSettings.globalize_path(final_path))
		if rename_err != OK:
			return {"error": "cache rename failed: %d" % rename_err}
	_index[digest] = {"ext": ext, "size": data.size(),
		"kind": str(entry["kind"]), "id": str(entry["id"]),
		"last_used": int(Time.get_unix_time_from_system())}
	_save_index()
	evict_to_cap()
	return {"ok": true, "path": final_path, "sha256": digest}

## Read cached bytes back, re-verifying the hash so on-disk
## tampering/corruption is caught before main decodes anything.
func read_cached(sha256: String) -> Dictionary:
	_load_index()
	var digest := sha256.to_lower()
	if not has_cached(digest):
		return {"error": "not cached"}
	var path := cache_path(digest, str(_index[digest]["ext"]))
	var data := FileAccess.get_file_as_bytes(path)
	if sha256_hex(data) != digest:
		# Poisoned/corrupt cache entry: drop it, never serve it.
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		_index.erase(digest)
		_save_index()
		return {"error": "cached file failed hash check — evicted"}
	_index[digest]["last_used"] = int(Time.get_unix_time_from_system())
	_save_index()
	return {"ok": true, "data": data, "path": path,
		"kind": _index[digest]["kind"], "ext": _index[digest]["ext"]}

func cache_stats() -> Dictionary:
	_load_index()
	var total := 0
	for digest in _index:
		total += int(_index[digest]["size"])
	return {"files": _index.size(), "bytes": total,
		"cap_bytes": CACHE_CAP_BYTES}

## LRU eviction down to the cap. Returns evicted hashes.
func evict_to_cap(cap_bytes: int = CACHE_CAP_BYTES) -> Array:
	_load_index()
	var evicted: Array = []
	var total := int(cache_stats()["bytes"])
	if total <= cap_bytes:
		return evicted
	var digests := _index.keys()
	digests.sort_custom(func(a: String, b: String) -> bool:
		return int(_index[a]["last_used"]) < int(_index[b]["last_used"]))
	for digest in digests:
		if total <= cap_bytes:
			break
		var path := cache_path(digest, str(_index[digest]["ext"]))
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		total -= int(_index[digest]["size"])
		_index.erase(digest)
		evicted.append(digest)
	_save_index()
	return evicted

## Resolve a disc/media reference (world_content2 disc_refs shape)
## against the cache: hit -> local path, miss -> fetch instruction.
func resolve_ref(sha256: String, url: String, kind: String = "disc") -> Dictionary:
	if has_cached(sha256):
		var read := read_cached(sha256)
		if read.has("ok"):
			return {"state": "cached", "path": read["path"]}
	return {"state": "fetch", "sha256": sha256.to_lower(),
		"url": url, "kind": kind}

# ---------------------------------------------------------------------------
# Relay listing (kind 30078). Signing key stays with main; verify on
# parse so a manifest is always attributable to its publisher.
# ---------------------------------------------------------------------------
static func build_relay_event(manifest: Dictionary,
		privkey_hex: String) -> Dictionary:
	return Nostr.sign_event(privkey_hex, 30078,
		[["d", relay_d_tag(str(manifest["server_id"]))],
		 ["t", "argutara-media"],
		 ["title", str(manifest.get("server_name", "Server media"))]],
		JSON.stringify(manifest),
		int(Time.get_unix_time_from_system()))

static func parse_relay_event(event: Dictionary) -> Dictionary:
	if not Nostr.verify_event(event):
		return {"error": "bad signature"}
	var is_media := false
	for tag in event.get("tags", []):
		if typeof(tag) == TYPE_ARRAY and tag.size() >= 2 \
				and tag[0] == "d" \
				and str(tag[1]).begins_with("argutara-media:"):
			is_media = true
	if not is_media:
		return {"error": "not a media manifest event"}
	var content: Variant = JSON.parse_string(str(event.get("content", "")))
	if typeof(content) != TYPE_DICTIONARY:
		return {"error": "manifest content is not JSON object"}
	var err := validate_manifest(content)
	if err != "":
		return {"error": err}
	content["publisher_pubkey"] = str(event.get("pubkey", ""))
	return content

# ---------------------------------------------------------------------------
# Selftest. Uses a throwaway cache dir and cleans up after itself.
# ---------------------------------------------------------------------------
static func _png_bytes(payload_size: int = 64) -> PackedByteArray:
	var data := PackedByteArray([0x89, 0x50, 0x4E, 0x47,
		0x0D, 0x0A, 0x1A, 0x0A])
	data.resize(8 + payload_size)
	return data

static func selftest() -> Array:
	var failures: Array = []
	var sm: Variant = load("res://scripts/server_media.gd").new()
	sm.cache_dir = "user://server_media_selftest"
	sm.trust_path = "user://server_media_selftest/trust.json"
	var png := _png_bytes()
	var entry := {"id": "banner", "kind": "image", "name": "banner.png",
		"sha256": sha256_hex(png), "size": png.size(),
		"mime": "image/png",
		"url": "https://blossom.example/" + sha256_hex(png),
		"license": "MIT", "author": "test"}
	var manifest := build_manifest("srv-test", "Test Server", [entry])
	if manifest.has("error"):
		failures.append("manifest build failed: " + str(manifest))
		return failures
	# Code rejection at manifest layer.
	for bad_name in ["evil.gd", "evil.zip", "evil.svg", "../x.png",
			"dir/x.png", "x.exe"]:
		var bad := entry.duplicate()
		bad["name"] = bad_name
		if validate_entry(bad) == "":
			failures.append("accepted bad entry name: " + bad_name)
	var bad_mime := entry.duplicate()
	bad_mime["mime"] = "text/javascript"
	if validate_entry(bad_mime) == "":
		failures.append("accepted script mime")
	var bad_url := entry.duplicate()
	bad_url["url"] = "http://example.com/banner.png"
	if validate_entry(bad_url) == "":
		failures.append("accepted http url")
	bad_url["url"] = "https://user:pass@example.com/banner.png"
	if validate_entry(bad_url) == "":
		failures.append("accepted credentialed url")
	# Byte layer: hash, size, and magic must all agree.
	if verify_bytes(entry, png) != "":
		failures.append("valid png rejected")
	var script := "extends Node\nfunc _ready(): pass".to_utf8_buffer()
	script.resize(png.size())
	if verify_bytes(entry, script) == "":
		failures.append("script bytes accepted as png")
	# Even with a manifest that honestly hashes the script bytes,
	# magic sniffing rejects it under a .png name.
	var lying := entry.duplicate()
	lying["sha256"] = sha256_hex(script)
	lying["size"] = script.size()
	if verify_bytes(lying, script) == "":
		failures.append("magic sniffing accepted script as png")
	var tampered := png.duplicate()
	tampered[20] = 0xFF
	if verify_bytes(entry, tampered) == "":
		failures.append("tampered bytes accepted")
	# Consent gate + plan + accept + cache round-trip.
	var plan: Dictionary = sm.plan_downloads(manifest)
	if plan["to_fetch"].size() != 1 or bool(plan["trusted"]):
		failures.append("plan wrong before trust")
	if not sm.accept_download(manifest, entry, png).has("error"):
		failures.append("untrusted server media accepted")
	sm.trust_server("srv-test")
	var accepted: Dictionary = sm.accept_download(manifest, entry, png)
	if accepted.has("error"):
		failures.append("trusted accept failed: " + str(accepted))
	var plan2: Dictionary = sm.plan_downloads(manifest)
	if plan2["cached"].size() != 1 or plan2["to_fetch"].size() != 0:
		failures.append("plan wrong after caching")
	var read: Dictionary = sm.read_cached(entry["sha256"])
	if read.has("error") or read["data"] != png:
		failures.append("cache read round-trip wrong")
	# Corrupt the cached file on disk: read must evict, not serve.
	var f := FileAccess.open(accepted["path"], FileAccess.WRITE)
	f.store_buffer(_png_bytes(128))
	f.close()
	if not sm.read_cached(entry["sha256"]).has("error") \
			or sm.has_cached(entry["sha256"]):
		failures.append("corrupt cache entry served or kept")
	# Eviction respects cap (re-store, then evict to zero).
	sm.store_bytes(entry, png)
	if sm.evict_to_cap(0).is_empty() or sm.has_cached(entry["sha256"]):
		failures.append("eviction failed")
	# Relay listing needs a real signature; unsigned parse must fail.
	var unsigned := {"kind": 30078, "pubkey": "00".repeat(32),
		"created_at": 1, "tags": [["d", "argutara-media:srv-test"]],
		"content": JSON.stringify(manifest), "id": "00".repeat(32),
		"sig": "00".repeat(64)}
	if not parse_relay_event(unsigned).has("error"):
		failures.append("unsigned relay manifest accepted")
	# Persistent hash-bound consent: accept, reload in a fresh
	# instance, same manifest trusted; changed manifest re-prompts
	# and its bytes are refused until re-accepted; decline sticks.
	var sm2: Variant = load("res://scripts/server_media.gd").new()
	sm2.cache_dir = sm.cache_dir
	sm2.trust_path = sm.trust_path
	if str(sm2.consent_decision(manifest)["state"]) != "unasked":
		failures.append("fresh consent state not unasked")
	var model: Dictionary = sm2.consent_dialog_model(manifest)
	if not bool(model.get("needs_prompt", false)) \
			or "banner.png" not in str(model.get("body", "")) \
			or "No code" not in str(model.get("body", "")):
		failures.append("consent dialog model wrong: " + str(model))
	var answers: Array = []
	var dialog: ConfirmationDialog = sm2.build_consent_dialog(
		manifest, func(accepted: bool, digest: String) -> void:
			answers.append([accepted, digest]))
	if dialog.ok_button_text != "Download media" \
			or dialog.cancel_button_text != "Decline":
		failures.append("consent dialog buttons wrong")
	dialog.canceled.emit()
	if answers.size() != 1 or bool(answers[0][0]) \
			or str(answers[0][1]) != manifest_hash(manifest):
		failures.append("consent dialog decline callback wrong")
	sm2.record_consent(manifest, true)
	var sm3: Variant = load("res://scripts/server_media.gd").new()
	sm3.cache_dir = sm.cache_dir
	sm3.trust_path = sm.trust_path
	if str(sm3.consent_decision(manifest)["state"]) != "trusted" \
			or not sm3.consent_covers(manifest):
		failures.append("persisted consent did not reload as trusted")
	# Reordered entries / new timestamp: same hash, still trusted.
	var reordered := manifest.duplicate()
	reordered["created_unix"] = 1
	if manifest_hash(reordered) != manifest_hash(manifest):
		failures.append("manifest hash not canonical")
	# Changed manifest: extra entry breaks the binding.
	var png2 := _png_bytes(96)
	var entry2 := entry.duplicate()
	entry2["id"] = "extra"
	entry2["name"] = "extra.png"
	entry2["sha256"] = sha256_hex(png2)
	entry2["size"] = png2.size()
	var changed := build_manifest("srv-test", "Test Server",
		[entry, entry2])
	var changed_decision: Dictionary = sm3.consent_decision(changed)
	if str(changed_decision["state"]) != "changed" \
			or not bool(changed_decision["needs_prompt"]) \
			or changed_decision["added"].size() != 1:
		failures.append("changed manifest not flagged: "
			+ str(changed_decision))
	if not sm3.accept_download(changed, entry2, png2).has("error"):
		failures.append("changed-manifest bytes accepted without "
			+ "re-consent")
	# Entry outside the consented manifest is refused even trusted.
	if not sm3.accept_download(manifest, entry2, png2).has("error"):
		failures.append("non-manifest entry accepted")
	sm3.record_consent(changed, false)
	var sm4: Variant = load("res://scripts/server_media.gd").new()
	sm4.cache_dir = sm.cache_dir
	sm4.trust_path = sm.trust_path
	if str(sm4.consent_decision(changed)["state"]) != "declined" \
			or sm4.consent_covers(changed):
		failures.append("declined consent did not persist")
	sm4.untrust_server("srv-test")
	if not sm4.trust_record("srv-test").is_empty():
		failures.append("untrust did not clear record")
	# Cleanup throwaway cache.
	DirAccess.remove_absolute(ProjectSettings.globalize_path(
		sm.cache_dir + "/index.json"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(
		sm.trust_path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(sm.cache_dir))
	return failures
