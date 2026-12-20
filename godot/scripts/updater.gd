extends Node
## Opt-in self-updater.
##
## Off by default. When the player enables "Keep game updated
## automatically" (or presses Check for Updates), the game fetches a
## small JSON manifest (cache-busted: a cached manifest was one way
## updates silently never appeared), compares versions, downloads the
## platform build ZIP to a file, verifies size + SHA-256 by streaming
## hash, and stages it under user://updates/. Applying the staged
## build replaces the install on next launch via a platform script,
## then relaunches.
##
## Root-cause fixes 2026-12-19 (Tyler: "auto-update isn't updating"):
## - Windows/Linux manifest builds were RAW binaries, but apply ran
##   ZIPReader on them: open failed, pending.txt stayed, every launch
##   silently retried and never updated. Manifest now points at
##   per-platform update ZIPs (windows exe; linux binary + Rust .so;
##   macOS .app bundle zip) — see scripts/publish.sh.
## - macOS extracted the new .app INTO Contents/MacOS of the old
##   bundle (nested app, old version kept running) and lost +x bits.
##   Swap now replaces the whole bundle with ditto, strips quarantine,
##   chmods the executable, relaunches via `open`.
## - Any apply failure deletes the pending marker and reports, instead
##   of looping silently forever. Stale/equal staged versions are
##   discarded, never downgrade-applied.
##
## Manifest format (docs/UPDATES.md):
## {
##   "version": "0.23.5",
##   "notes": "what changed",
##   "builds": {
##     "windows": {"url": "https://.../Argutara-windows.zip?v=0.23.5",
##                 "sha256": "...", "size": 123},
##     "linux":   {"url": "https://.../Argutara-linux.zip?v=0.23.5", ...},
##     "macos":   {"url": "https://.../Argutara.zip?v=0.23.5", ...}
##   }
## }

signal status_changed(message: String)

const VERSION := "0.23.64"
const MANIFEST_URL := "https://argutus.party/play/version.json"
const SETTINGS_PATH := "user://settings.txt"

var auto_update := false
var keep_rollback := true # setting: keep one previous version zip
var manifest_url := MANIFEST_URL
var updates_dir := "user://updates" # selftest overrides (hermetic)
var _http: HTTPRequest
var _pending: Dictionary = {}
var download_progress := -1.0 # 0..1 while downloading, -1 idle
var staged_version := ""

func progress_text() -> String:
	# Pause-menu update status (background download, no hitch:
	# HTTPRequest streams to disk on its own thread).
	if staged_version != "":
		return "Update v%s ready — restart to apply" % staged_version
	if download_progress >= 0.0:
		return "Downloading update… %d%%" % int(download_progress * 100.0)
	return ""

func _process(_delta: float) -> void:
	if _pending.has("download_url") and _http:
		var total := int(_pending.get("size", 0))
		var got := _http.get_downloaded_bytes()
		download_progress = clampf(float(got) / float(maxi(total, 1)), 0.0, 1.0) \
			if total > 0 else 0.0

func _ready() -> void:
	load_settings()
	cleanup_old_downloads() # boot = last update succeeded
	_http = HTTPRequest.new()
	_http.timeout = 120.0
	add_child(_http)
	_http.request_completed.connect(_on_request_completed)
	if auto_update:
		check_for_updates()

func _status(message: String) -> void:
	print("Argutara updater: " + message)
	status_changed.emit(message)

func load_settings() -> void:
	if FileAccess.file_exists(SETTINGS_PATH):
		for line in FileAccess.get_file_as_string(SETTINGS_PATH).split("\n"):
			if line.begins_with("auto_update="):
				auto_update = line.trim_prefix("auto_update=") == "true"
			elif line.begins_with("update_url="):
				manifest_url = line.trim_prefix("update_url=")
			elif line.begins_with("keep_rollback="):
				keep_rollback = line.trim_prefix("keep_rollback=") == "true"

func save_settings() -> void:
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if f:
		f.store_line("auto_update=" + ("true" if auto_update else "false"))
		f.store_line("update_url=" + manifest_url)
		f.store_line("keep_rollback=" + ("true" if keep_rollback else "false"))
		f.close()

func set_auto_update(enabled: bool) -> void:
	auto_update = enabled
	save_settings()
	if enabled:
		check_for_updates()

static func zip_version(filename: String) -> String:
	# argutara-0.23.10-macos.zip -> 0.23.10 ("" if not ours)
	if not filename.begins_with("argutara-") or not filename.ends_with(".zip"):
		return ""
	var parts := filename.trim_prefix("argutara-").trim_suffix(".zip").split("-")
	return parts[0] if parts.size() >= 2 else ""

func cleanup_old_downloads() -> int:
	# Tyler ruling: remove past downloads/old installs to save
	# space. Keep current version + optionally one rollback (the
	# newest older zip); delete staged zips/backups/extracted
	# leftovers after a successful update (i.e. on boot).
	var removed := 0
	for base in [updates_dir, "user://versions"]:
		var dir := DirAccess.open(base)
		if dir == null:
			continue
		var older: Array = []
		for entry in dir.get_files():
			var ver := zip_version(entry)
			if ver != "" and ver != VERSION:
				older.append([ver, base + "/" + entry])
			elif entry.ends_with(".old") or entry.ends_with(".bak") \
					or entry in ["apply.sh", "apply.bat"]:
				if DirAccess.remove_absolute(base + "/" + entry) == OK:
					removed += 1
		older.sort_custom(func(a: Array, b: Array) -> bool:
			return version_newer(str(a[0]), str(b[0])))
		for i in older.size():
			if keep_rollback and i == 0:
				continue # one rollback kept
			if DirAccess.remove_absolute(str(older[i][1])) == OK:
				removed += 1
		# Extracted staging tree is dead weight once booted.
		var extracted: String = base + "/extracted"
		if DirAccess.dir_exists_absolute(extracted):
			removed += remove_tree(extracted)
	if removed > 0:
		_status("Cleaned %d old download file(s)" % removed)
	return removed

static func remove_tree(path: String) -> int:
	var removed := 0
	var dir := DirAccess.open(path)
	if dir == null:
		return 0
	for entry in dir.get_files():
		if DirAccess.remove_absolute(path + "/" + entry) == OK:
			removed += 1
	for entry in dir.get_directories():
		removed += remove_tree(path + "/" + entry)
	DirAccess.remove_absolute(path)
	return removed

func platform_key() -> String:
	match OS.get_name():
		"Windows":
			return "windows"
		"macOS":
			return "macos"
		_:
			return "linux"

static func version_newer(candidate: String, current: String) -> bool:
	var a := candidate.split(".")
	var b := current.split(".")
	for i in maxi(a.size(), b.size()):
		var av := int(a[i]) if i < a.size() else 0
		var bv := int(b[i]) if i < b.size() else 0
		if av != bv:
			return av > bv
	return false

static func cache_bust(url: String) -> String:
	var sep := "&" if "?" in url else "?"
	return url + sep + "t=" + str(int(Time.get_unix_time_from_system()))

# /Applications/Argutara.app/Contents/MacOS/Argutara -> bundle path,
# or "" when not running from an .app bundle.
static func bundle_path_from_exe(exe: String) -> String:
	var marker := ".app/Contents/MacOS/"
	var at := exe.find(marker)
	if at < 0:
		return ""
	return exe.substr(0, at + 4)

func check_for_updates() -> void:
	_status("Checking for updates (current v%s)…" % VERSION)
	var err := _http.request(cache_bust(manifest_url),
		["Cache-Control: no-cache", "Pragma: no-cache"])
	if err != OK:
		_status("Update check failed to start (error %d)" % err)

func _on_request_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if _pending.has("download_url"):
		_finish_download(result, code)
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_status("Update check: no manifest reachable yet (HTTP %d). Updates host at %s — manual download: https://argutus.party/play/" % [code, manifest_url])
		return
	var manifest = JSON.parse_string(body.get_string_from_utf8())
	if not manifest is Dictionary or not manifest.has("version"):
		_status("Update check: manifest was not valid")
		return
	var latest: String = manifest["version"]
	if not version_newer(latest, VERSION):
		_status("Up to date (v%s)" % VERSION)
		return
	var build: Dictionary = manifest.get("builds", {}).get(platform_key(), {})
	if build.is_empty() or not build.has("url"):
		_status("v%s exists but has no %s build — manual download: https://argutus.party/play/" % [latest, platform_key()])
		return
	DirAccess.make_dir_recursive_absolute(updates_dir)
	var staged := "%s/argutara-%s-%s.zip" % [updates_dir, latest, platform_key()]
	_pending = {
		"download_url": build["url"],
		"sha256": build.get("sha256", ""),
		"size": int(build.get("size", 0)),
		"version": latest,
		"staged": staged,
	}
	download_progress = 0.0
	_status("Downloading v%s in background…" % latest)
	# Download straight to the staged file: no 70-120MB body in RAM.
	_http.download_file = ProjectSettings.globalize_path(staged)
	var err := _http.request(cache_bust(build["url"]),
		["Cache-Control: no-cache"])
	if err != OK:
		_pending = {}
		_http.download_file = ""
		_status("Update download failed to start (error %d)" % err)

static func file_sha256(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	while not f.eof_reached():
		var chunk := f.get_buffer(1024 * 1024)
		if chunk.is_empty():
			break
		hash.update(chunk)
	f.close()
	return hash.finish().hex_encode()

func _finish_download(result: int, code: int) -> void:
	var pending := _pending
	_pending = {}
	_http.download_file = ""
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_status("Update download failed (HTTP %d) — manual download: https://argutus.party/play/" % code)
		return
	var staged: String = pending["staged"]
	if int(pending.get("size", 0)) > 0:
		var f := FileAccess.open(staged, FileAccess.READ)
		var got := f.get_length() if f else 0
		if f:
			f.close()
		if got != int(pending["size"]):
			DirAccess.remove_absolute(staged)
			_status("Update rejected: size mismatch (%d != %d)" % [got, int(pending["size"])])
			return
	if pending.get("sha256", "") != "" \
			and file_sha256(staged) != pending["sha256"]:
		DirAccess.remove_absolute(staged)
		_status("Update rejected: SHA-256 mismatch")
		return
	var marker := FileAccess.open(updates_dir + "/pending.txt", FileAccess.WRITE)
	if marker == null:
		_status("Update could not be staged")
		return
	marker.store_line(pending["version"])
	marker.store_line(staged)
	marker.close()
	download_progress = -1.0
	staged_version = str(pending["version"])
	_status("Update v%s ready — restart when you're done playing to apply it" % pending["version"])

# Swap script text per platform. Pure function: selftest asserts the
# macOS bundle replacement, quarantine strip, and relaunch lines.
static func swap_script_text(platform: String, extract_dir: String,
		install_dir: String, exe: String) -> String:
	match platform:
		"windows":
			return "\r\n".join([
				"@echo off",
				"timeout /t 2 /nobreak >nul",
				"xcopy /E /Y \"%s\\*\" \"%s\\\"" % [
					extract_dir.replace("/", "\\"),
					install_dir.replace("/", "\\")],
				"start \"\" \"%s\"" % exe.replace("/", "\\"),
			]) + "\r\n"
		"macos":
			var bundle := bundle_path_from_exe(exe)
			if bundle != "":
				var app_name := bundle.get_file()
				# Robust swap: log everything, stage beside the old
				# bundle, verify, swap, relaunch; ANY failure rolls
				# back to the old bundle and shows a dialog with the
				# manual-download fallback. Never silent, never
				# deletes the backup before the new app opens.
				return "\n".join([
					"#!/bin/sh",
					"LOG=\"$HOME/Library/Logs/Argutara-update.log\"",
					"mkdir -p \"$HOME/Library/Logs\"",
					"exec >>\"$LOG\" 2>&1",
					"echo \"=== Argutara update $(date) bundle=%s extract=%s\""
						% [bundle, extract_dir],
					"fail() { echo \"FAILED: $1\"; "
						+ "if [ -d \"%s.old\" ] && [ ! -d \"%s\" ]; then mv \"%s.old\" \"%s\"; fi; "
						% [bundle, bundle, bundle, bundle]
						+ "osascript -e \"display dialog \\\"Argutara update failed: $1. "
						+ "Your old version was kept. Manual download: "
						+ "https://argutus.party/play/ (log: ~/Library/Logs/Argutara-update.log)\\\" "
						+ "buttons {\\\"OK\\\"} default button 1\" 2>/dev/null; "
						+ "open \"%s\" 2>/dev/null; exit 1; }" % bundle,
					"sleep 2",
					"[ -d \"%s/%s\" ] || fail \"extracted app missing\"" % [extract_dir, app_name],
					"[ -w \"$(dirname \"%s\")\" ] || fail \"install folder not writable (move Argutara to Applications)\"" % bundle,
					"rm -rf \"%s.new\" \"%s.old\"" % [bundle, bundle],
					"ditto \"%s/%s\" \"%s.new\" || fail \"ditto copy failed\"" % [extract_dir, app_name, bundle],
					"xattr -dr com.apple.quarantine \"%s.new\" 2>/dev/null" % bundle,
					"chmod +x \"%s.new/Contents/MacOS/\"*" % bundle,
					"[ -x \"%s.new/Contents/MacOS/%s\" ] || fail \"new executable missing/not executable\"" % [bundle, app_name.trim_suffix(".app")],
					"mv \"%s\" \"%s.old\" || fail \"could not move old bundle\"" % [bundle, bundle],
					"mv \"%s.new\" \"%s\" || fail \"could not install new bundle\"" % [bundle, bundle],
					"open -n \"%s\" || fail \"new bundle would not open\"" % bundle,
					"sleep 3",
					"rm -rf \"%s.old\"" % bundle,
					"echo \"update OK\"",
				]) + "\n"
			return "\n".join([
				"#!/bin/sh",
				"sleep 2",
				"cp -R \"%s/.\" \"%s/\"" % [extract_dir, install_dir],
				"chmod +x \"%s\"" % exe,
				"\"%s\" &" % exe,
			]) + "\n"
		_:
			return "\n".join([
				"#!/bin/sh",
				"sleep 2",
				"cp -R \"%s/.\" \"%s/\"" % [extract_dir, install_dir],
				"chmod +x \"%s\"" % exe,
				"chmod +x \"%s/libargutus_gdext.so\" 2>/dev/null" % install_dir,
				"\"%s\" &" % exe,
			]) + "\n"

## Called at startup: if a verified update is staged, extract it and
## hand off to a platform script that swaps files after this process
## exits, then relaunches. Returns true if applying (caller quits).
## dry_run: build the plan (extract + script text) without executing
## or deleting the marker — selftest simulated update.
func apply_pending_update(dry_run: bool = false) -> bool:
	var marker_path := updates_dir + "/pending.txt"
	if not FileAccess.file_exists(marker_path):
		return false
	var lines := FileAccess.get_file_as_string(marker_path).split("\n")
	if lines.size() < 2:
		if not dry_run:
			DirAccess.remove_absolute(marker_path)
		return false
	var staged_version := lines[0].strip_edges()
	var staged_zip: String = lines[1].strip_edges()
	if not version_newer(staged_version, VERSION):
		# Already applied or stale: discard, never loop/downgrade.
		_status("Discarding staged v%s (running v%s)" % [staged_version, VERSION])
		if not dry_run:
			DirAccess.remove_absolute(marker_path)
			DirAccess.remove_absolute(staged_zip)
		return false
	var extract_dir := ProjectSettings.globalize_path(updates_dir + "/extracted")
	DirAccess.make_dir_recursive_absolute(extract_dir)
	var reader := ZIPReader.new()
	if reader.open(staged_zip) != OK:
		_status("Staged update v%s is not a readable zip — discarding; manual download: https://argutus.party/play/" % staged_version)
		if not dry_run:
			DirAccess.remove_absolute(marker_path)
			DirAccess.remove_absolute(staged_zip)
		return false
	for entry in reader.get_files():
		if entry.ends_with("/"):
			continue
		var dest := extract_dir + "/" + entry
		DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		var out := FileAccess.open(dest, FileAccess.WRITE)
		if out:
			out.store_buffer(reader.read_file(entry))
			out.close()
	reader.close()
	var exe := OS.get_executable_path()
	if "AppTranslocation" in exe:
		_status("Update cannot apply from a translocated app — move Argutara to Applications, reopen it, then restart. Manual download: https://argutus.party/play/")
		return false
	var install_dir := exe.get_base_dir()
	var platform := platform_key()
	var script_text := swap_script_text(platform, extract_dir, install_dir, exe)
	if dry_run:
		_status("Simulated update v%s: extracted to %s, %s swap script ready" % [
			staged_version, extract_dir, platform])
		return true
	DirAccess.remove_absolute(marker_path)
	if platform == "windows":
		var script := ProjectSettings.globalize_path(updates_dir + "/apply.bat")
		var f := FileAccess.open(script, FileAccess.WRITE)
		f.store_string(script_text)
		f.close()
		if OS.create_process("cmd.exe", ["/c", script]) <= 0:
			_status("Update failed to launch the swap script — manual download: https://argutus.party/play/")
			return false
	else:
		var script := ProjectSettings.globalize_path(updates_dir + "/apply.sh")
		var f := FileAccess.open(script, FileAccess.WRITE)
		f.store_string(script_text)
		f.close()
		OS.execute("chmod", ["+x", script])
		if OS.create_process("/bin/sh", [script]) <= 0:
			_status("Update failed to launch the swap script — manual download: https://argutus.party/play/")
			return false
	_status("Applying update v%s — restarting…" % staged_version)
	return true

# Simulated-update selftest: stage a fake newer zip + marker in a
# hermetic dir, dry-run apply, assert extraction + script contents.
static func selftest() -> Array:
	var failures: Array = []
	if not version_newer("0.23.5", "0.23.4") or version_newer("0.23.4", "0.23.4") \
			or version_newer("0.23.3", "0.23.4") or not version_newer("1.0.0", "0.99.9"):
		failures.append("updater version compare wrong")
	if not cache_bust("https://x/version.json").begins_with("https://x/version.json?t=") \
			or not cache_bust("https://x/a.zip?v=1").contains("&t="):
		failures.append("updater cache bust wrong")
	if bundle_path_from_exe("/Applications/Argutara.app/Contents/MacOS/Argutara") \
			!= "/Applications/Argutara.app":
		failures.append("updater mac bundle path wrong")
	var mac_script := swap_script_text("macos", "/tmp/ex",
		"/Applications/Argutara.app/Contents/MacOS",
		"/Applications/Argutara.app/Contents/MacOS/Argutara")
	for needle in ["ditto \"/tmp/ex/Argutara.app\" \"/Applications/Argutara.app.new\"",
			"xattr -dr com.apple.quarantine", "chmod +x",
			"open -n \"/Applications/Argutara.app\"",
			"Argutara-update.log", "display dialog", "Manual download",
			"mv \"/Applications/Argutara.app.old\" \"/Applications/Argutara.app\""]:
		if needle not in mac_script:
			failures.append("updater mac swap script missing: " + needle)
	if "xcopy" not in swap_script_text("windows", "C:/ex", "C:/game", "C:/game/Argutara.exe"):
		failures.append("updater windows swap script wrong")
	if "libargutus_gdext.so" not in swap_script_text("linux", "/tmp/ex", "/opt/game", "/opt/game/Argutara.x86_64"):
		failures.append("updater linux swap script wrong")
	# End-to-end simulated staging.
	var dir := "user://selftest/updates"
	DirAccess.make_dir_recursive_absolute(dir)
	var zip_path := dir + "/argutara-99.0.0-test.zip"
	var packer := ZIPPacker.new()
	if packer.open(zip_path) != OK:
		failures.append("updater selftest zip create failed")
		return failures
	packer.start_file("Argutara.app/Contents/MacOS/Argutara")
	packer.write_file("fake-exe".to_utf8_buffer())
	packer.close_file()
	packer.start_file("Argutara.x86_64")
	packer.write_file("fake-linux".to_utf8_buffer())
	packer.close_file()
	packer.close()
	if file_sha256(zip_path) == "":
		failures.append("updater file hash empty")
	var marker := FileAccess.open(dir + "/pending.txt", FileAccess.WRITE)
	marker.store_line("99.0.0")
	marker.store_line(zip_path)
	marker.close()
	var probe = load("res://scripts/updater.gd").new()
	probe.updates_dir = dir
	if not probe.apply_pending_update(true):
		failures.append("updater simulated apply failed")
	elif not FileAccess.file_exists(dir + "/extracted/Argutara.app/Contents/MacOS/Argutara"):
		failures.append("updater simulated extract missing app exe")
	# Stale staged version must discard, not apply.
	var marker2 := FileAccess.open(dir + "/pending.txt", FileAccess.WRITE)
	marker2.store_line(VERSION)
	marker2.store_line(zip_path)
	marker2.close()
	if probe.apply_pending_update(true):
		failures.append("updater applied stale/equal version")
	# Cleanup: old zips removed, current + one rollback kept.
	DirAccess.remove_absolute(zip_path) # 99.0.0 staging zip
	for ver in ["0.1.0", "0.2.0", VERSION]:
		var zf := FileAccess.open(
			dir + "/argutara-%s-test.zip" % ver, FileAccess.WRITE)
		zf.store_string("x")
		zf.close()
	probe.keep_rollback = true
	probe.cleanup_old_downloads()
	if FileAccess.file_exists(dir + "/argutara-0.1.0-test.zip"):
		failures.append("updater cleanup kept ancient zip")
	if not FileAccess.file_exists(dir + "/argutara-0.2.0-test.zip"):
		failures.append("updater cleanup deleted rollback zip")
	if not FileAccess.file_exists(dir + "/argutara-%s-test.zip" % VERSION):
		failures.append("updater cleanup deleted current zip")
	probe.keep_rollback = false
	probe.cleanup_old_downloads()
	if FileAccess.file_exists(dir + "/argutara-0.2.0-test.zip"):
		failures.append("updater cleanup kept rollback when off")
	probe.free()
	return failures
