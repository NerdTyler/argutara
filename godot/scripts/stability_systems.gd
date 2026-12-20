class_name StabilitySystems
extends RefCounted

# Stability lane (v0.23.17): save-corruption validation + recovery
# planning, checksum sidecars, backup rotation, crash-log formatting
# + rotation, a frame/perf budget tracker, and multiplayer soak
# scenario validation + metrics.
#
# PURE LOGIC ONLY. Nothing here touches the filesystem, the clock,
# the network, or main.gd state: callers pass text / timestamps /
# samples in and execute the returned plans themselves. That keeps
# every function deterministic and headless-selftestable, and it
# means this module can never delete a player's save on its own --
# rotation functions return keep/delete PLANS for the caller (and
# the player) to approve. See docs/STABILITY.md for formats,
# policies, and the main.gd wiring guide.
#
# Save-format facts mirrored from main.gd (keep in sync):
#   HEIGHT = 64, MAX_BLOCK = 254, ERROR_BLOCK = 255,
#   header "# argutus-voxel save v1 seed=<int>", "# key ..." lines,
#   then edit lines "<x> <y> <z> <block>".

const SAVE_VERSION := 1
const WORLD_HEIGHT := 64
const MAX_BLOCK := 254
const ERROR_BLOCK := 255
const HOTBAR_SLOTS := 9

# Sanity ceilings. Generous on purpose: these catch corruption and
# torn writes, not legitimate big worlds. All overridable via opts.
const MAX_COORD := 30000000 # |x|,|z| for edits/player (MC-style cap)
const MAX_SAVE_BYTES := 268435456 # 256 MiB of save text
const MAX_SAVE_LINES := 5000000
const MAX_LINE_LEN := 65536
const MAX_ITEM_ID := 1000000 # incl. dyed 1000+id and mod-alloc ids
const MAX_ITEM_COUNT := 1000000 # per stack-total line
const MAX_UNKNOWN_BLOCK := 65535 # >MAX_BLOCK kept as unknown placeholder
const MAX_ISSUES_REPORTED := 200 # detail cap; counts stay exact

const SIDECAR_VERSION := 1
const CRASH_LOG_VERSION := 1

const DEFAULT_FRAME_BUDGET_MS := 16.7
const DEFAULT_HITCH_MS := 25.0
const PERF_RING_CAP := 600

# ---------------------------------------------------------------------------
# Small shared helpers
# ---------------------------------------------------------------------------

static func _issue(line: int, code: String, severity: String,
		detail: String) -> Dictionary:
	return {"line": line, "code": code, "severity": severity,
		"detail": detail}

static func _is_digit(c: int) -> bool:
	return c >= 48 and c <= 57

# Strict integer: optional '-', digits only. Rejects "+5", "5.0",
# "0x10", "1_000", "", and anything past 18 digits (would overflow
# a 64-bit int when parsed). Returns {ok, value, code}.
static func parse_int_strict(s: String) -> Dictionary:
	if s.is_empty():
		return {"ok": false, "value": 0, "code": "empty"}
	var start := 0
	if s.unicode_at(0) == 45: # '-'
		if s.length() == 1:
			return {"ok": false, "value": 0, "code": "not_an_int"}
		start = 1
	if s.length() - start > 18:
		return {"ok": false, "value": 0, "code": "int_out_of_range"}
	for i in range(start, s.length()):
		if not _is_digit(s.unicode_at(i)):
			return {"ok": false, "value": 0, "code": "not_an_int"}
	return {"ok": true, "value": int(s), "code": ""}

# Strict float: -?digits(.digits)?([eE][+-]?digits)? or -?.digits...
# Rejects NaN/Inf/Infinity in any case (float("nan") happily parses
# in GDScript, which is exactly how NaN player positions are born),
# hex, underscores, and absurd exponents. Result must be finite.
static func parse_float_strict(s: String) -> Dictionary:
	if s.is_empty():
		return {"ok": false, "value": 0.0, "code": "empty"}
	var low := s.to_lower()
	if low in ["nan", "-nan", "+nan", "inf", "-inf", "+inf",
			"infinity", "-infinity", "+infinity"]:
		return {"ok": false, "value": 0.0, "code": "not_finite"}
	var i := 0
	var n := s.length()
	if s.unicode_at(0) == 45: # '-'
		i = 1
		if i >= n:
			return {"ok": false, "value": 0.0, "code": "not_a_float"}
	var int_digits := 0
	while i < n and _is_digit(s.unicode_at(i)):
		i += 1
		int_digits += 1
	var frac_digits := 0
	if i < n and s.unicode_at(i) == 46: # '.'
		i += 1
		while i < n and _is_digit(s.unicode_at(i)):
			i += 1
			frac_digits += 1
	if int_digits == 0 and frac_digits == 0:
		return {"ok": false, "value": 0.0, "code": "not_a_float"}
	if i < n and s.unicode_at(i) in [69, 101]: # 'E' / 'e'
		i += 1
		if i < n and s.unicode_at(i) in [43, 45]:
			i += 1
		var exp_digits := 0
		var exp_val := 0
		while i < n and _is_digit(s.unicode_at(i)):
			exp_val = exp_val * 10 + (s.unicode_at(i) - 48)
			i += 1
			exp_digits += 1
		if exp_digits == 0 or exp_val > 308:
			return {"ok": false, "value": 0.0, "code": "float_out_of_range"}
	if i != n:
		return {"ok": false, "value": 0.0, "code": "not_a_float"}
	var v := float(s)
	if is_nan(v) or is_inf(v):
		return {"ok": false, "value": 0.0, "code": "not_finite"}
	return {"ok": true, "value": v, "code": ""}

static func _is_token(s: String, max_len: int = 128) -> bool:
	# Namespaced ids / research / gamerule names: no whitespace,
	# no control chars, bounded length.
	if s.is_empty() or s.length() > max_len:
		return false
	for i in s.length():
		var c := s.unicode_at(i)
		if c <= 32 or c == 127:
			return false
	return true

static func _has_control_chars(s: String) -> bool:
	for i in s.length():
		var c := s.unicode_at(i)
		if (c < 32 and c != 9) or c == 127:
			return true
	return false

static func sha256_hex(data: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(data)
	return ctx.finish().hex_encode()

static func _fmt_unix_utc(unix: int) -> String:
	# "20261219-151305" in UTC, for backup/crash file names.
	var d := Time.get_datetime_dict_from_unix_time(unix)
	return "%04d%02d%02d-%02d%02d%02d" % [int(d["year"]),
		int(d["month"]), int(d["day"]), int(d["hour"]),
		int(d["minute"]), int(d["second"])]

static func _unix_from_stamp(stamp: String) -> int:
	# Inverse of _fmt_unix_utc; -1 when malformed.
	if stamp.length() != 15 or stamp[8] != "-":
		return -1
	var parts := [stamp.substr(0, 4), stamp.substr(4, 2),
		stamp.substr(6, 2), stamp.substr(9, 2), stamp.substr(11, 2),
		stamp.substr(13, 2)]
	for p in parts:
		if not parse_int_strict(p)["ok"]:
			return -1
	var dt := {"year": int(parts[0]), "month": int(parts[1]),
		"day": int(parts[2]), "hour": int(parts[3]),
		"minute": int(parts[4]), "second": int(parts[5])}
	if dt["month"] < 1 or dt["month"] > 12 or dt["day"] < 1 \
			or dt["day"] > 31 or dt["hour"] > 23 \
			or dt["minute"] > 59 or dt["second"] > 60:
		return -1
	return Time.get_unix_time_from_datetime_dict(dt)

# ---------------------------------------------------------------------------
# 1. Save text validation + corruption recovery
# ---------------------------------------------------------------------------
# validate_save_text(text, opts) -> Dictionary:
#   ok            bool   no fatal/error issues (warnings allowed)
#   verdict       String "ok" | "recoverable" | "corrupt" | "empty"
#   issues        Array  of {line, code, severity, detail}, capped
#                        at MAX_ISSUES_REPORTED entries
#   issue_counts  Dictionary code -> exact count (uncapped)
#   counts        Dictionary line/edit/header/blank/unknown/dupes
#   has_seed/seed, save_version (-1 when header missing/unparsed)
#   repaired_text String salvageable save: valid lines verbatim,
#                        clampable fields clamped, garbage dropped,
#                        duplicate edits deduped (last wins, as in
#                        main.gd's edits Dictionary), final newline
#   dropped_lines int    lines removed to build repaired_text
#   clamped_lines int    lines kept but with a value clamped
# opts: max_bytes, max_lines, max_line_len, height, max_block.
#
# Severity: fatal = do not load this text at all (too large, binary,
# newer save version); error = line dropped/clamped in repair;
# warning = kept as-is (unknown directive, duplicate edit, missing
# final newline, unknown-block placeholder).
# Verdict: ok = no fatal/error; recoverable = errors but a usable
# repaired_text exists (seed or player or at least one edit kept);
# corrupt = fatal, or nothing salvageable; empty = no content.

static func validate_save_text(text: String,
		opts: Dictionary = {}) -> Dictionary:
	var max_bytes := int(opts.get("max_bytes", MAX_SAVE_BYTES))
	var max_lines := int(opts.get("max_lines", MAX_SAVE_LINES))
	var max_line_len := int(opts.get("max_line_len", MAX_LINE_LEN))
	var height := int(opts.get("height", WORLD_HEIGHT))
	var max_block := int(opts.get("max_block", MAX_BLOCK))
	var issues: Array = []
	var issue_counts: Dictionary = {}
	var counts := {"lines": 0, "blank": 0, "header": 0, "edits": 0,
		"unknown_directives": 0, "duplicate_edits": 0,
		"duplicate_directives": 0}
	var result := {"ok": false, "verdict": "corrupt", "issues": issues,
		"issue_counts": issue_counts, "counts": counts,
		"has_seed": false, "seed": 0, "save_version": -1,
		"repaired_text": "", "dropped_lines": 0, "clamped_lines": 0}
	var add_issue := func(line: int, code: String, severity: String,
			detail: String) -> void:
		issue_counts[code] = int(issue_counts.get(code, 0)) + 1
		if issues.size() < MAX_ISSUES_REPORTED:
			issues.append(_issue(line, code, severity, detail))

	var byte_len := text.to_utf8_buffer().size()
	if byte_len > max_bytes:
		add_issue.call(0, "too_large", "fatal",
			"%d bytes exceeds cap %d" % [byte_len, max_bytes])
		return result
	if text.strip_edges().is_empty():
		add_issue.call(0, "empty_save", "fatal", "save text is empty")
		result["verdict"] = "empty"
		return result
	# Buffer check, not String.chr(0) in text: holding a NUL in a
	# GDScript String spams unicode warnings on every load. U+FFFD
	# means the caller's UTF-8 decode already replaced bad bytes.
	if text.to_utf8_buffer().has(0) or String.chr(0xFFFD) in text:
		add_issue.call(0, "binary_garbage", "fatal",
			"NUL/replacement char in save text (binary or torn write)")
		return result

	var has_final_newline := text.ends_with("\n")
	var raw_lines := text.split("\n")
	# A trailing newline yields one empty tail element; drop it so
	# line numbers match what an editor shows.
	if has_final_newline and raw_lines.size() > 0:
		raw_lines.remove_at(raw_lines.size() - 1)
	counts["lines"] = raw_lines.size()
	if raw_lines.size() > max_lines:
		add_issue.call(0, "too_many_lines", "fatal",
			"%d lines exceeds cap %d" % [raw_lines.size(), max_lines])
		return result
	if not has_final_newline:
		add_issue.call(raw_lines.size(), "missing_final_newline",
			"warning", "last line has no trailing newline")

	var kept: Array = [] # [line_no, text, edit_key or ""]
	var seen_singletons: Dictionary = {}
	var edit_at: Dictionary = {} # "x,y,z" -> index into kept
	var dropped := 0
	var clamped := 0
	var fatal := false

	for idx in raw_lines.size():
		var line_no := idx + 1
		var line := raw_lines[idx].trim_suffix("\r").strip_edges()
		if line.is_empty():
			counts["blank"] = int(counts["blank"]) + 1
			continue
		# JSON-tail directives (# claims, # grave) legitimately grow
		# past the line cap as worlds accumulate claims/graves; give
		# them a larger but still bounded allowance.
		var line_cap := max_line_len
		if line.begins_with("# claims ") or line.begins_with("# grave "):
			line_cap = maxi(max_line_len, 4194304)
		if line.length() > line_cap:
			add_issue.call(line_no, "line_too_long", "error",
				"%d chars exceeds cap %d" % [line.length(), line_cap])
			dropped += 1
			continue
		if _has_control_chars(line):
			add_issue.call(line_no, "binary_garbage", "error",
				"control characters in line")
			dropped += 1
			continue
		var is_last := idx == raw_lines.size() - 1
		var check: Dictionary
		if line.begins_with("#"):
			counts["header"] = int(counts["header"]) + 1
			check = _validate_directive(line, line_no, height,
				max_block, result, seen_singletons, counts, add_issue)
		else:
			check = _validate_edit_line(line, line_no, height,
				max_block, add_issue)
			if bool(check["keep"]):
				counts["edits"] = int(counts["edits"]) + 1
		if not bool(check["keep"]):
			# A malformed final line with no newline after it is
			# the classic torn/truncated write; name it as such.
			if is_last and not has_final_newline:
				add_issue.call(line_no, "truncated_tail", "error",
					"final line is incomplete (truncated write?)")
			dropped += 1
			if bool(check.get("fatal", false)):
				fatal = true
			continue
		if bool(check.get("clamped", false)):
			clamped += 1
		if bool(check.get("unknown", false)):
			counts["unknown_directives"] = \
				int(counts["unknown_directives"]) + 1
		var edit_key := str(check.get("edit_key", ""))
		if edit_key != "" and edit_at.has(edit_key):
			counts["duplicate_edits"] = \
				int(counts["duplicate_edits"]) + 1
			add_issue.call(line_no, "duplicate_edit", "warning",
				"edit at %s repeated; last wins" % edit_key)
			kept[int(edit_at[edit_key])] = null
		if edit_key != "":
			edit_at[edit_key] = kept.size()
		kept.append([line_no, str(check["text"]), edit_key])

	if int(result["save_version"]) == -1:
		add_issue.call(0, "missing_header", "warning",
			"no '# argutus-voxel save vN seed=' header (legacy save?)")
	if int(result["save_version"]) > SAVE_VERSION:
		add_issue.call(0, "unsupported_version", "fatal",
			"save v%d is newer than supported v%d" %
			[int(result["save_version"]), SAVE_VERSION])
		fatal = true

	var repaired := PackedStringArray()
	for entry in kept:
		if entry != null:
			repaired.append(str(entry[1]))
	result["repaired_text"] = "\n".join(repaired) + \
		("\n" if repaired.size() > 0 else "")
	result["dropped_lines"] = dropped
	result["clamped_lines"] = clamped
	var has_error := false
	for issue in issues:
		if str(issue["severity"]) in ["error", "fatal"]:
			has_error = true
			break
	# issue list is capped; a fatal/error beyond the cap still counts
	if not has_error:
		for code in issue_counts:
			if str(code) in ["too_large", "binary_garbage",
					"unsupported_version", "too_many_lines"]:
				has_error = true
				break
	var salvageable := bool(result["has_seed"]) \
		or seen_singletons.has("player") or int(counts["edits"]) > 0
	if fatal:
		result["verdict"] = "corrupt"
	elif not has_error and dropped == 0:
		result["verdict"] = "ok"
		result["ok"] = true
	elif salvageable and repaired.size() > 0:
		result["verdict"] = "recoverable"
	else:
		result["verdict"] = "corrupt"
	return result

# One "# ..." directive. Returns {keep, text, clamped?, unknown?,
# fatal?}. Mirrors main.gd load_world / _write_save_header exactly.
static func _validate_directive(line: String, line_no: int,
		height: int, max_block: int, result: Dictionary,
		seen_singletons: Dictionary, counts: Dictionary,
		add_issue: Callable) -> Dictionary:
	var drop := {"keep": false, "text": line}
	var keep := {"keep": true, "text": line}
	# Grave/claims lines carry a JSON tail with spaces; split shallow.
	if line.begins_with("# grave "):
		return _validate_grave(line, line_no, add_issue)
	if line.begins_with("# claims "):
		if seen_singletons.has("claims"):
			counts["duplicate_directives"] = \
				int(counts["duplicate_directives"]) + 1
			add_issue.call(line_no, "duplicate_directive",
				"warning", "# claims repeated; last wins in loader")
		seen_singletons["claims"] = true
		return _validate_claims(line, line_no, add_issue)
	var p := line.split(" ", false)
	if p.size() < 2:
		add_issue.call(line_no, "garbage_line", "error",
			"lone '#' line")
		return drop
	var key := p[1]
	match key:
		"argutus-voxel":
			# "# argutus-voxel save v1 seed=<int>"
			if p.size() != 5 or p[2] != "save" \
					or not p[3].begins_with("v") \
					or not p[4].begins_with("seed="):
				add_issue.call(line_no, "bad_header", "error",
					"malformed save header: %s" % line)
				return drop
			var ver := parse_int_strict(p[3].substr(1))
			var seed := parse_int_strict(p[4].substr(5))
			if not ver["ok"] or int(ver["value"]) < 1:
				add_issue.call(line_no, "bad_header", "error",
					"bad save version in header")
				return drop
			if not seed["ok"]:
				add_issue.call(line_no, "bad_seed", "error",
					"seed is not an integer: %s" % p[4].substr(5))
				return drop
			result["save_version"] = int(ver["value"])
			result["has_seed"] = true
			result["seed"] = int(seed["value"])
			return keep
		"player", "vitals", "hotbar", "offhand", "sorcery", "stability":
			if seen_singletons.has(key):
				counts["duplicate_directives"] = \
					int(counts["duplicate_directives"]) + 1
				add_issue.call(line_no, "duplicate_directive",
					"warning", "# %s repeated; last wins in loader" % key)
			seen_singletons[key] = true
			return _validate_singleton(key, p, line, line_no, add_issue)
		"item", "chest":
			return _validate_item_line(key, p, line, line_no, height,
				add_issue)
		"looted", "machine", "fluid", "chisel", "modblock":
			return _validate_cell_line(key, p, line, line_no, height,
				max_block, add_issue)
		"research":
			if p.size() != 4 or not _is_token(p[2]):
				add_issue.call(line_no, "garbage_line", "error",
					"malformed # research line")
				return drop
			var lvl := parse_int_strict(p[3])
			if not lvl["ok"] or int(lvl["value"]) < 0 \
					or int(lvl["value"]) > 10000:
				add_issue.call(line_no, "out_of_range", "error",
					"research level out of range: %s" % p[3])
				return drop
			return keep
		"corruption":
			if p.size() != 5:
				add_issue.call(line_no, "garbage_line", "error",
					"malformed # corruption line")
				return drop
			var cx := parse_int_strict(p[2])
			var cz := parse_int_strict(p[3])
			var amt := parse_float_strict(p[4])
			if not cx["ok"] or not cz["ok"] \
					or absi(int(cx["value"])) > MAX_COORD \
					or absi(int(cz["value"])) > MAX_COORD:
				add_issue.call(line_no, "out_of_range", "error",
					"corruption chunk coords out of range")
				return drop
			if not amt["ok"]:
				add_issue.call(line_no, "not_finite", "error",
					"corruption amount is not a finite number: %s" % p[4])
				return drop
			if float(amt["value"]) < 0.0 or float(amt["value"]) > 100.0:
				add_issue.call(line_no, "clamped", "error",
					"corruption amount clamped to 0..100")
				return {"keep": true, "clamped": true,
					"text": "# corruption %d %d %.2f" % [int(cx["value"]),
						int(cz["value"]),
						clampf(float(amt["value"]), 0.0, 100.0)]}
			return keep
		"gamerule":
			if p.size() != 4 or not _is_token(p[2]):
				add_issue.call(line_no, "garbage_line", "error",
					"malformed # gamerule line")
				return drop
			if p[3] in ["true", "false"]:
				return keep
			var gv := parse_int_strict(p[3])
			if not gv["ok"] or absi(int(gv["value"])) > 1000000:
				add_issue.call(line_no, "out_of_range", "error",
					"gamerule value out of range: %s" % p[3])
				return drop
			return keep
		"armor":
			# "# armor <slot> <item> <durability>" (gear_systems.gd
			# save_lines). Slot names are gear's business; token +
			# bounded numbers here.
			if p.size() != 5 or not _is_token(p[2]):
				add_issue.call(line_no, "garbage_line", "error",
					"malformed # armor line")
				return drop
			var aid := parse_int_strict(p[3])
			var adur := parse_int_strict(p[4])
			if not aid["ok"] or int(aid["value"]) < 0 \
					or int(aid["value"]) > MAX_ITEM_ID \
					or not adur["ok"] or int(adur["value"]) < 0 \
					or int(adur["value"]) > 1000000:
				add_issue.call(line_no, "out_of_range", "error",
					"armor item/durability out of range")
				return drop
			return keep
		"toolwear":
			if p.size() != 4:
				add_issue.call(line_no, "garbage_line", "error",
					"malformed # toolwear line")
				return drop
			var tid := parse_int_strict(p[2])
			var wear := parse_int_strict(p[3])
			if not tid["ok"] or int(tid["value"]) < 0 \
					or int(tid["value"]) > MAX_ITEM_ID \
					or not wear["ok"] or int(wear["value"]) < 0 \
					or int(wear["value"]) > 1000000:
				add_issue.call(line_no, "out_of_range", "error",
					"toolwear id/wear out of range")
				return drop
			return keep
		"modalloc":
			# "# modalloc block <nsid> <base> <item_id>" |
			# "# modalloc item <nsid> <item_id>"
			if p.size() >= 3 and p[2] == "block" and p.size() == 6 \
					and _is_token(p[3]):
				var base := parse_int_strict(p[4])
				var iid := parse_int_strict(p[5])
				if base["ok"] and iid["ok"] \
						and int(base["value"]) >= 0 \
						and int(base["value"]) <= MAX_UNKNOWN_BLOCK \
						and int(iid["value"]) >= 0 \
						and int(iid["value"]) <= MAX_ITEM_ID:
					return keep
			elif p.size() >= 3 and p[2] == "item" and p.size() == 5 \
					and _is_token(p[3]):
				var iid2 := parse_int_strict(p[4])
				if iid2["ok"] and int(iid2["value"]) >= 0 \
						and int(iid2["value"]) <= MAX_ITEM_ID:
					return keep
			add_issue.call(line_no, "garbage_line", "error",
				"malformed # modalloc line")
			return drop
		_:
			# Forward compatibility: a newer build's directive is
			# preserved verbatim, never silently eaten.
			add_issue.call(line_no, "unknown_directive", "warning",
				"unknown directive '# %s' kept verbatim" % key)
			return {"keep": true, "text": line, "unknown": true}

static func _validate_singleton(key: String, p: PackedStringArray,
		line: String, line_no: int, add_issue: Callable) -> Dictionary:
	var drop := {"keep": false, "text": line}
	match key:
		"player":
			if p.size() != 7:
				add_issue.call(line_no, "garbage_line", "error",
					"# player needs 5 numbers")
				return drop
			var vals: Array = []
			for i in range(2, 7):
				var f := parse_float_strict(p[i])
				if not f["ok"]:
					add_issue.call(line_no, "not_finite", "error",
						"# player field %d not finite: %s" % [i - 1, p[i]])
					return drop
				vals.append(float(f["value"]))
			if absf(vals[0]) > MAX_COORD or absf(vals[2]) > MAX_COORD \
					or vals[1] < -128.0 or vals[1] > 1024.0:
				add_issue.call(line_no, "out_of_range", "error",
					"# player position out of range")
				return drop
			# 1.5707, not PI/2: "%.4f" of PI/2 rounds to 1.5708,
			# which is outside the bound and re-triggers the clamp
			# on re-validation (salvage must be idempotent; fuzz).
			var pitch := clampf(vals[4], -1.5707, 1.5707)
			if pitch != vals[4]:
				add_issue.call(line_no, "clamped", "error",
					"# player pitch clamped to +/-PI/2")
				return {"keep": true, "clamped": true,
					"text": "# player %.3f %.3f %.3f %.4f %.4f" %
						[vals[0], vals[1], vals[2], vals[3], pitch]}
			return {"keep": true, "text": line}
		"vitals":
			if p.size() != 5:
				add_issue.call(line_no, "garbage_line", "error",
					"# vitals needs health hunger time")
				return drop
			var hp := parse_int_strict(p[2])
			var food := parse_int_strict(p[3])
			var tod := parse_float_strict(p[4])
			if not hp["ok"] or not food["ok"] or not tod["ok"]:
				add_issue.call(line_no, "not_finite", "error",
					"# vitals field not a finite number")
				return drop
			var chp := clampi(int(hp["value"]), 0, 20)
			var cfood := clampi(int(food["value"]), 0, 20)
			var ctod := clampf(float(tod["value"]), 0.0, 1.0)
			if chp != int(hp["value"]) or cfood != int(food["value"]) \
					or ctod != float(tod["value"]):
				add_issue.call(line_no, "clamped", "error",
					"# vitals clamped (hp/food 0..20, time 0..1)")
				return {"keep": true, "clamped": true,
					"text": "# vitals %d %d %.4f" % [chp, cfood, ctod]}
			return {"keep": true, "text": line}
		"hotbar":
			if p.size() != 3:
				add_issue.call(line_no, "garbage_line", "error",
					"malformed # hotbar line")
				return drop
			var slots := p[2].split(",", false)
			var ids: Array = []
			for s in slots:
				var id := parse_int_strict(s)
				if not id["ok"] or int(id["value"]) < 0 \
						or int(id["value"]) > MAX_ITEM_ID:
					add_issue.call(line_no, "out_of_range", "error",
						"# hotbar slot id out of range: %s" % s)
					return drop
				ids.append(int(id["value"]))
			if ids.size() != HOTBAR_SLOTS:
				add_issue.call(line_no, "clamped", "error",
					"# hotbar has %d slots, expected %d; padded/truncated"
					% [ids.size(), HOTBAR_SLOTS])
				while ids.size() < HOTBAR_SLOTS:
					ids.append(0)
				ids.resize(HOTBAR_SLOTS)
				var parts := PackedStringArray()
				for id in ids:
					parts.append(str(id))
				return {"keep": true, "clamped": true,
					"text": "# hotbar " + ",".join(parts)}
			return {"keep": true, "text": line}
		"offhand":
			if p.size() != 3:
				add_issue.call(line_no, "garbage_line", "error",
					"malformed # offhand line")
				return drop
			var oid := parse_int_strict(p[2])
			if not oid["ok"] or int(oid["value"]) < 0 \
					or int(oid["value"]) > MAX_ITEM_ID:
				add_issue.call(line_no, "out_of_range", "error",
					"# offhand id out of range: %s" % p[2])
				return drop
			return {"keep": true, "text": line}
		"sorcery":
			if p.size() != 5:
				add_issue.call(line_no, "garbage_line", "error",
					"# sorcery needs 3 numbers")
				return drop
			for i in range(2, 5):
				var f := parse_float_strict(p[i])
				if not f["ok"] or absf(float(f["value"])) > 1000000.0:
					add_issue.call(line_no, "not_finite", "error",
						"# sorcery field not finite/in range: %s" % p[i])
					return drop
			return {"keep": true, "text": line}
		"stability":
			if p.size() != 3:
				add_issue.call(line_no, "garbage_line", "error",
					"malformed # stability line")
				return drop
			var sv := parse_float_strict(p[2])
			if not sv["ok"]:
				add_issue.call(line_no, "not_finite", "error",
					"# stability not finite: %s" % p[2])
				return drop
			var csv := clampf(float(sv["value"]), 0.0, 100.0)
			if csv != float(sv["value"]):
				add_issue.call(line_no, "clamped", "error",
					"# stability clamped to 0..100")
				return {"keep": true, "clamped": true,
					"text": "# stability %.2f" % csv}
			return {"keep": true, "text": line}
	return drop

static func _validate_item_line(key: String, p: PackedStringArray,
		line: String, line_no: int, height: int,
		add_issue: Callable) -> Dictionary:
	var drop := {"keep": false, "text": line}
	var at := 2
	if key == "chest":
		if p.size() != 7:
			add_issue.call(line_no, "garbage_line", "error",
				"malformed # chest line")
			return drop
		var cell := _parse_cell(p, 2, height)
		if not cell["ok"]:
			add_issue.call(line_no, "out_of_range", "error",
				"# chest cell out of range")
			return drop
		at = 5
	elif p.size() != 4:
		add_issue.call(line_no, "garbage_line", "error",
			"malformed # item line")
		return drop
	var id := parse_int_strict(p[at])
	var count := parse_int_strict(p[at + 1])
	if not id["ok"] or int(id["value"]) <= 0 \
			or int(id["value"]) > MAX_ITEM_ID:
		add_issue.call(line_no, "out_of_range", "error",
			"item id out of range: %s" % p[at])
		return drop
	if not count["ok"] or int(count["value"]) <= 0:
		add_issue.call(line_no, "out_of_range", "error",
			"item count not positive: %s" % p[at + 1])
		return drop
	if int(count["value"]) > MAX_ITEM_COUNT:
		add_issue.call(line_no, "huge_count", "error",
			"item count %d clamped to %d" %
			[int(count["value"]), MAX_ITEM_COUNT])
		var fixed := p.duplicate()
		fixed[at + 1] = str(MAX_ITEM_COUNT)
		return {"keep": true, "clamped": true,
			"text": " ".join(fixed)}
	return {"keep": true, "text": line}

static func _parse_cell(p: PackedStringArray, at: int,
		height: int) -> Dictionary:
	var x := parse_int_strict(p[at])
	var y := parse_int_strict(p[at + 1])
	var z := parse_int_strict(p[at + 2])
	if not x["ok"] or not y["ok"] or not z["ok"]:
		return {"ok": false}
	if absi(int(x["value"])) > MAX_COORD \
			or absi(int(z["value"])) > MAX_COORD \
			or int(y["value"]) < 0 or int(y["value"]) >= height:
		return {"ok": false}
	return {"ok": true, "x": int(x["value"]), "y": int(y["value"]),
		"z": int(z["value"])}

static func _validate_cell_line(key: String, p: PackedStringArray,
		line: String, line_no: int, height: int, max_block: int,
		add_issue: Callable) -> Dictionary:
	var drop := {"keep": false, "text": line}
	var want: int = {"looted": 5, "machine": 8, "fluid": 6, "chisel": 7,
		"modblock": 6}[key]
	if p.size() != want:
		add_issue.call(line_no, "garbage_line", "error",
			"malformed # %s line" % key)
		return drop
	var cell := _parse_cell(p, 2, height)
	if not cell["ok"]:
		add_issue.call(line_no, "out_of_range", "error",
			"# %s cell out of range" % key)
		return drop
	match key:
		"looted":
			return {"keep": true, "text": line}
		"machine":
			var fuel := parse_float_strict(p[5])
			var wear := parse_float_strict(p[6])
			var broken := parse_int_strict(p[7])
			if not fuel["ok"] or not wear["ok"] or not broken["ok"] \
					or float(fuel["value"]) < 0.0 \
					or float(wear["value"]) < 0.0 \
					or float(fuel["value"]) > 1000000.0 \
					or float(wear["value"]) > 1000000.0 \
					or int(broken["value"]) not in [0, 1]:
				add_issue.call(line_no, "out_of_range", "error",
					"# machine fuel/wear/broken out of range")
				return drop
			return {"keep": true, "text": line}
		"fluid":
			var lvl := parse_int_strict(p[5])
			if not lvl["ok"] or int(lvl["value"]) <= 0:
				add_issue.call(line_no, "out_of_range", "error",
					"# fluid level not positive: %s" % p[5])
				return drop
			if int(lvl["value"]) > 15:
				add_issue.call(line_no, "clamped", "error",
					"# fluid level clamped to 15")
				return {"keep": true, "clamped": true,
					"text": "# fluid %d %d %d 15" %
						[cell["x"], cell["y"], cell["z"]]}
			return {"keep": true, "text": line}
		"chisel":
			var mat := parse_int_strict(p[5])
			if not mat["ok"] or int(mat["value"]) < 0 \
					or int(mat["value"]) > max_block:
				add_issue.call(line_no, "out_of_range", "error",
					"# chisel material out of range: %s" % p[5])
				return drop
			if not _is_base64(p[6]) or p[6].length() > 4096:
				add_issue.call(line_no, "garbage_line", "error",
					"# chisel bits are not valid base64")
				return drop
			return {"keep": true, "text": line}
		"modblock":
			if ":" in p[5]:
				if not _is_token(p[5]):
					add_issue.call(line_no, "garbage_line", "error",
						"# modblock id is not a token")
					return drop
				return {"keep": true, "text": line}
			var mid := parse_int_strict(p[5])
			if not mid["ok"] or int(mid["value"]) < 0 \
					or int(mid["value"]) > MAX_UNKNOWN_BLOCK:
				add_issue.call(line_no, "out_of_range", "error",
					"# modblock numeric id out of range: %s" % p[5])
				return drop
			return {"keep": true, "text": line}
	return drop

static func _is_base64(s: String) -> bool:
	if s.is_empty() or s.length() % 4 != 0:
		return false
	var pad := 0
	for i in s.length():
		var c := s.unicode_at(i)
		if c == 61: # '='
			pad += 1
			if pad > 2:
				return false
		elif pad > 0:
			return false
		elif not ((c >= 65 and c <= 90) or (c >= 97 and c <= 122)
				or _is_digit(c) or c == 43 or c == 47):
			return false
	return true


# JSON.parse_string push-errors on bad input; a corrupt save is
# expected input here, not a console error. Null on failure.
static func _parse_json_quiet(text: String) -> Variant:
	var json := JSON.new()
	if json.parse(text) != OK:
		return null
	return json.data

# "# claims {json}" (claim_protection.gd to_dict, v0.23.19): a
# versioned dict with a claims array. Structural check only --
# claim_protection.from_dict owns per-claim semantics; here we
# catch torn JSON / wrong shape so salvage drops just this line.
static func _validate_claims(line: String, line_no: int,
		add_issue: Callable) -> Dictionary:
	var drop := {"keep": false, "text": line}
	var parsed: Variant = _parse_json_quiet(line.substr(9))
	if not (parsed is Dictionary):
		add_issue.call(line_no, "garbage_line", "error",
			"# claims payload is not a JSON object (torn write?)")
		return drop
	var data: Dictionary = parsed
	var ver: Variant = data.get("version", 1)
	if not (ver is int or ver is float) or int(ver) < 1:
		add_issue.call(line_no, "garbage_line", "error",
			"# claims version missing/invalid")
		return drop
	var list_v: Variant = data.get("claims", [])
	if not (list_v is Array) or (list_v as Array).size() > 10000:
		add_issue.call(line_no, "out_of_range", "error",
			"# claims list missing or over 10000 entries")
		return drop
	for item_v in list_v:
		if not (item_v is Dictionary):
			add_issue.call(line_no, "garbage_line", "error",
				"# claims entry is not an object")
			return drop
	return {"keep": true, "text": line}

static func _validate_grave(line: String, line_no: int,
		add_issue: Callable) -> Dictionary:
	var drop := {"keep": false, "text": line}
	# "# grave x y z xp owner {json}" -- owner may be empty, which
	# collapses one field; accept both shapes. (main.gd's loader
	# splits with maxsplit 6 and so fails to parse the JSON when
	# owner is non-empty; this validator accepts the writer's
	# actual format -- see docs/STABILITY.md.)
	var p := line.split(" ", false, 7)
	if p.size() < 7:
		add_issue.call(line_no, "garbage_line", "error",
			"malformed # grave line")
		return drop
	for i in range(2, 5):
		var f := parse_float_strict(p[i])
		if not f["ok"] or absf(float(f["value"])) > MAX_COORD:
			add_issue.call(line_no, "not_finite", "error",
				"# grave position not finite/in range: %s" % p[i])
			return drop
	var xp := parse_int_strict(p[5])
	if not xp["ok"] or int(xp["value"]) < 0:
		add_issue.call(line_no, "out_of_range", "error",
			"# grave xp out of range: %s" % p[5])
		return drop
	var json_at := 7 if p.size() >= 8 else 6
	if not p[json_at].begins_with("{"):
		add_issue.call(line_no, "garbage_line", "error",
			"# grave items JSON missing")
		return drop
	var parsed: Variant = _parse_json_quiet(p[json_at])
	if not (parsed is Dictionary):
		add_issue.call(line_no, "garbage_line", "error",
			"# grave items are not a JSON object")
		return drop
	var clamped := false
	var items: Dictionary = {}
	for k in parsed:
		var id := parse_int_strict(str(k))
		var raw: Variant = parsed[k]
		if not id["ok"] or int(id["value"]) <= 0 \
				or int(id["value"]) > MAX_ITEM_ID \
				or not (raw is float or raw is int):
			add_issue.call(line_no, "out_of_range", "error",
				"# grave item entry dropped: %s" % str(k))
			clamped = true
			continue
		var count := int(raw)
		if count <= 0:
			clamped = true
			continue
		if count > MAX_ITEM_COUNT:
			add_issue.call(line_no, "huge_count", "error",
				"# grave item count clamped")
			count = MAX_ITEM_COUNT
			clamped = true
		items[str(int(id["value"]))] = count
	if clamped:
		var head := " ".join(p.slice(0, json_at))
		return {"keep": true, "clamped": true,
			"text": head + " " + JSON.stringify(items)}
	return {"keep": true, "text": line}

static func _validate_edit_line(line: String, line_no: int,
		height: int, max_block: int, add_issue: Callable) -> Dictionary:
	var drop := {"keep": false, "text": line}
	var p := line.split(" ", false)
	if p.size() != 4:
		add_issue.call(line_no, "garbage_line", "error",
			"edit line needs 'x y z block': %s" % line.substr(0, 64))
		return drop
	var cell := _parse_cell(p, 0, height)
	if not cell["ok"]:
		add_issue.call(line_no, "out_of_range", "error",
			"edit coords out of range: %s" % line.substr(0, 64))
		return drop
	var block := parse_int_strict(p[3])
	if not block["ok"] or int(block["value"]) < 0 \
			or int(block["value"]) > MAX_UNKNOWN_BLOCK:
		add_issue.call(line_no, "out_of_range", "error",
			"block id out of range: %s" % p[3])
		return drop
	if int(block["value"]) > max_block:
		# main.gd keeps these as unknown-block placeholders (mod
		# content from a removed mod); valid, but worth naming.
		add_issue.call(line_no, "unknown_block", "warning",
			"block id %d above MAX_BLOCK %d; placeholder on load" %
			[int(block["value"]), max_block])
	return {"keep": true, "text": line,
		"edit_key": "%d,%d,%d" % [cell["x"], cell["y"], cell["z"]]}

# Salvage score for comparing recovery candidates: edits dominate,
# then seed/player presence, minus damage. Higher is better.
static func salvage_score(validation: Dictionary) -> int:
	var counts: Dictionary = validation.get("counts", {})
	var score := int(counts.get("edits", 0)) * 10
	if bool(validation.get("has_seed", false)):
		score += 100
	score -= int(validation.get("dropped_lines", 0)) * 25
	score -= int(validation.get("clamped_lines", 0)) * 2
	match str(validation.get("verdict", "corrupt")):
		"ok":
			score += 10000
		"recoverable":
			score += 1000
		"empty", "corrupt":
			score -= 10000
	return score

# recovery_plan(primary, candidates, opts) -> Dictionary:
#   action   "use_primary" | "use_repaired" | "restore_backup" |
#            "start_fresh"
#   source   candidate name for restore_backup, else ""
#   requires_user_confirm bool (any path that loses data)
#   steps    Array[String] ordered, human-readable; quarantine --
#            never delete -- is always step one on a damaged save
#   alternatives Array of {action, source, score} runners-up
# primary/candidates: validation dicts; candidates also carry
# "name", "mtime" (unix), "checksum_ok" (true/false, omit=unknown).
# opts: primary_checksum_ok (omit=unknown).
static func recovery_plan(primary: Dictionary,
		candidates: Array = [], opts: Dictionary = {}) -> Dictionary:
	var verdict := str(primary.get("verdict", "corrupt"))
	var primary_sum: Variant = opts.get("primary_checksum_ok", null)
	var ranked: Array = []
	for c in candidates:
		if not (c is Dictionary):
			continue
		var entry: Dictionary = (c as Dictionary).duplicate()
		entry["score"] = salvage_score(entry)
		# A verified checksum breaks ties toward trust; a failed
		# one demotes below any same-verdict rival.
		if entry.get("checksum_ok", null) == true:
			entry["score"] = int(entry["score"]) + 500
		elif entry.get("checksum_ok", null) == false:
			entry["score"] = int(entry["score"]) - 500
		ranked.append(entry)
	ranked.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["score"]) != int(b["score"]):
			return int(a["score"]) > int(b["score"])
		if int(a.get("mtime", 0)) != int(b.get("mtime", 0)):
			return int(a.get("mtime", 0)) > int(b.get("mtime", 0))
		return str(a.get("name", "")) < str(b.get("name", "")))
	var best: Dictionary = ranked[0] if ranked.size() > 0 else {}
	var alternatives: Array = []
	for entry in ranked:
		alternatives.append({"action": "restore_backup",
			"source": str(entry.get("name", "")),
			"score": int(entry["score"]),
			"verdict": str(entry.get("verdict", "corrupt"))})

	if verdict == "ok" and primary_sum != false:
		return {"action": "use_primary", "source": "",
			"requires_user_confirm": false,
			"steps": ["Load save.txt as-is."],
			"alternatives": alternatives}
	var quarantine := "Copy the damaged save.txt to " \
		+ "save.txt.corrupt-<timestamp> (quarantine; never delete it)."
	if verdict == "recoverable" \
			and int(primary.get("dropped_lines", 0)) == 0 \
			and primary_sum != false:
		# Only clamps/warnings: repair loses nothing.
		return {"action": "use_repaired", "source": "",
			"requires_user_confirm": false,
			"steps": [quarantine,
				"Load the repaired text (%d clamped line(s))." %
					int(primary.get("clamped_lines", 0)),
				"Rewrite save.txt + checksum sidecar on next save."],
			"alternatives": alternatives}
	if not best.is_empty() \
			and str(best.get("verdict", "")) == "ok" \
			and best.get("checksum_ok", null) != false:
		# A clean backup beats a primary that would drop lines.
		return {"action": "restore_backup",
			"source": str(best.get("name", "")),
			"requires_user_confirm": true,
			"steps": [quarantine,
				"Restore %s over save.txt (newest clean backup)." %
					str(best.get("name", "")),
				"Verify its checksum sidecar after restore.",
				"Offer the repaired primary as an alternative; " \
					+ "it drops %d line(s)." %
					int(primary.get("dropped_lines", 0))],
			"alternatives": alternatives}
	if verdict == "recoverable":
		return {"action": "use_repaired", "source": "",
			"requires_user_confirm": true,
			"steps": [quarantine,
				"Load the repaired text; %d line(s) dropped, " %
					int(primary.get("dropped_lines", 0))
					+ "%d clamped." % int(primary.get("clamped_lines", 0)),
				"Rewrite save.txt + checksum sidecar on next save."],
			"alternatives": alternatives}
	if not best.is_empty() \
			and str(best.get("verdict", "")) == "recoverable":
		return {"action": "restore_backup",
			"source": str(best.get("name", "")),
			"requires_user_confirm": true,
			"steps": [quarantine,
				"Restore repaired text from %s." %
					str(best.get("name", "")),
				"Rewrite save.txt + checksum sidecar on next save."],
			"alternatives": alternatives}
	return {"action": "start_fresh", "source": "",
		"requires_user_confirm": true,
		"steps": [quarantine,
			"No salvageable save or backup; start a new world " \
				+ "only after the player confirms.",
			"Keep the quarantined file for manual recovery."],
		"alternatives": alternatives}

# ---------------------------------------------------------------------------
# 2. Checksum sidecar (save.txt.sha256)
# ---------------------------------------------------------------------------
# Format (one key=value per line, LF, trailing newline):
#   # argutara-checksum v1
#   algo=sha256
#   file=save.txt
#   bytes=12345
#   lines=678
#   sha256=<64 lowercase hex>
#   written_unix=1766000000
# The sidecar is written AFTER save.txt is renamed into place, so a
# mismatch means "suspect" (torn write or crash between the two
# renames), not proof of corruption -- recovery_plan treats it that
# way. written_unix is caller-supplied to stay deterministic.

static func make_sidecar(save_text: String, file_name: String = "save.txt",
		written_unix: int = 0) -> String:
	var bytes := save_text.to_utf8_buffer()
	var lines := 0
	if not save_text.is_empty():
		lines = save_text.count("\n")
		if not save_text.ends_with("\n"):
			lines += 1
	return "# argutara-checksum v%d\nalgo=sha256\nfile=%s\nbytes=%d\nlines=%d\nsha256=%s\nwritten_unix=%d\n" % [
		SIDECAR_VERSION, file_name, bytes.size(), lines,
		sha256_hex(bytes), written_unix]

static func parse_sidecar(text: String) -> Dictionary:
	var out := {"ok": false, "issues": [], "algo": "", "file": "",
		"bytes": -1, "lines": -1, "sha256": "", "written_unix": 0,
		"version": -1}
	var issues: Array = out["issues"]
	if text.strip_edges().is_empty():
		issues.append("sidecar is empty")
		return out
	for raw in text.split("\n"):
		var line := raw.trim_suffix("\r").strip_edges()
		if line.is_empty():
			continue
		if line.begins_with("#"):
			var p := line.split(" ", false)
			if p.size() == 3 and p[1] == "argutara-checksum" \
					and p[2].begins_with("v"):
				var ver := parse_int_strict(p[2].substr(1))
				if ver["ok"]:
					out["version"] = int(ver["value"])
			continue
		var eq := line.find("=")
		if eq <= 0:
			issues.append("malformed sidecar line: %s" % line)
			continue
		var key := line.substr(0, eq)
		var value := line.substr(eq + 1)
		match key:
			"algo":
				out["algo"] = value
			"file":
				out["file"] = value
			"sha256":
				out["sha256"] = value.to_lower()
			"bytes", "lines", "written_unix":
				var num := parse_int_strict(value)
				if num["ok"]:
					out[key] = int(num["value"])
				else:
					issues.append("sidecar %s is not an integer" % key)
			_:
				issues.append("unknown sidecar key: %s" % key)
	if int(out["version"]) != SIDECAR_VERSION:
		issues.append("unsupported sidecar version: %d" %
			int(out["version"]))
	if str(out["algo"]) != "sha256":
		issues.append("unsupported algo: %s" % str(out["algo"]))
	if str(out["sha256"]).length() != 64 \
			or not _is_hex(str(out["sha256"])):
		issues.append("sha256 is not 64 hex chars")
	if int(out["bytes"]) < 0:
		issues.append("bytes missing/invalid")
	out["ok"] = issues.is_empty()
	return out

static func _is_hex(s: String) -> bool:
	for i in s.length():
		var c := s.unicode_at(i)
		if not (_is_digit(c) or (c >= 97 and c <= 102)
				or (c >= 65 and c <= 70)):
			return false
	return not s.is_empty()

# verify_sidecar(save_text, sidecar_text, expected_file="save.txt")
# -> {ok, code, detail, expected_sha256, actual_sha256, ...}
# code: ok | missing | malformed | name_mismatch | size_mismatch |
#       hash_mismatch
static func verify_sidecar(save_text: String, sidecar_text: String,
		expected_file: String = "save.txt") -> Dictionary:
	var actual := sha256_hex(save_text.to_utf8_buffer())
	var out := {"ok": false, "code": "malformed", "detail": "",
		"expected_sha256": "", "actual_sha256": actual,
		"expected_bytes": -1,
		"actual_bytes": save_text.to_utf8_buffer().size()}
	if sidecar_text.strip_edges().is_empty():
		out["code"] = "missing"
		out["detail"] = "no checksum sidecar (pre-sidecar save?)"
		return out
	var parsed := parse_sidecar(sidecar_text)
	out["expected_sha256"] = str(parsed["sha256"])
	out["expected_bytes"] = int(parsed["bytes"])
	if not bool(parsed["ok"]):
		out["detail"] = "; ".join(parsed["issues"])
		return out
	if expected_file != "" and str(parsed["file"]) != expected_file:
		out["code"] = "name_mismatch"
		out["detail"] = "sidecar is for %s, not %s" % \
			[str(parsed["file"]), expected_file]
		return out
	if int(parsed["bytes"]) != int(out["actual_bytes"]):
		out["code"] = "size_mismatch"
		out["detail"] = "sidecar says %d bytes, save has %d" % \
			[int(parsed["bytes"]), int(out["actual_bytes"])]
		return out
	var actual_lines := save_text.count("\n") \
		+ (0 if save_text.is_empty() or save_text.ends_with("\n") else 1)
	if int(parsed["lines"]) >= 0 and int(parsed["lines"]) != actual_lines:
		out["code"] = "size_mismatch"
		out["detail"] = "sidecar says %d lines, save has %d" % \
			[int(parsed["lines"]), actual_lines]
		return out
	if str(parsed["sha256"]) != actual:
		out["code"] = "hash_mismatch"
		out["detail"] = "sha256 mismatch (torn write or edited save)"
		return out
	out["ok"] = true
	out["code"] = "ok"
	out["detail"] = "checksum verified"
	return out

# ---------------------------------------------------------------------------
# 3. Backup naming + rotation policy (plan only; never deletes)
# ---------------------------------------------------------------------------
# Names: "<base>.bak-YYYYMMDD-HHMMSS" (UTC), with "-2", "-3"... for
# same-second collisions. The legacy "save.txt.bak-v1" migration
# backup and any unrecognized file are NEVER rotation candidates.
# Default policy (GFS-lite): keep the newest 5, plus the newest of
# each of the last 7 days, plus the newest of each of the last 4
# weeks. The newest backup and the newest checksum-verified backup
# are always kept; pinned entries are always kept; future-dated
# entries (clock skew) are kept. Optional max_total_bytes evicts
# oldest unprotected backups beyond the caps.

static func backup_name(base: String = "save.txt",
		stamp_unix: int = 0, seq: int = 1) -> String:
	var name := "%s.bak-%s" % [base, _fmt_unix_utc(stamp_unix)]
	if seq > 1:
		name += "-%d" % seq
	return name

static func parse_backup_name(name: String) -> Dictionary:
	# -> {ok, base, stamp_unix, seq, legacy}
	var out := {"ok": false, "base": "", "stamp_unix": -1, "seq": 1,
		"legacy": false}
	var file := name.get_file()
	var at := file.find(".bak-")
	if at <= 0:
		return out
	out["base"] = file.substr(0, at)
	var rest := file.substr(at + 5)
	if rest == "v1":
		out["legacy"] = true
		return out
	var seq := 1
	if rest.length() > 15:
		# "-<seq>" suffix after the 15-char stamp
		if rest[15] != "-":
			return out
		var parsed_seq := parse_int_strict(rest.substr(16))
		if not parsed_seq["ok"] or int(parsed_seq["value"]) < 2:
			return out
		seq = int(parsed_seq["value"])
		rest = rest.substr(0, 15)
	var stamp := _unix_from_stamp(rest)
	if stamp < 0:
		return out
	out["ok"] = true
	out["stamp_unix"] = stamp
	out["seq"] = seq
	return out

static func should_backup(last_backup_unix: int, now_unix: int,
		dirty: bool, min_interval_s: int = 3600) -> Dictionary:
	if not dirty:
		return {"backup": false, "reason": "world unchanged"}
	if last_backup_unix <= 0:
		return {"backup": true, "reason": "no backup yet"}
	if now_unix < last_backup_unix:
		return {"backup": false,
			"reason": "clock moved backwards; skip this cycle"}
	if now_unix - last_backup_unix >= min_interval_s:
		return {"backup": true, "reason": "interval elapsed"}
	return {"backup": false, "reason": "backed up %ds ago (< %ds)" %
		[now_unix - last_backup_unix, min_interval_s]}

# rotation_plan(existing, now_unix, opts) -> {keep, delete, reasons}
# existing: Array of {name, mtime, size, checksum_ok?, pinned?}.
# mtime falls back to the stamp encoded in the name. opts:
# keep_newest=5, keep_daily=7, keep_weekly=4, max_total_bytes=0(off).
static func rotation_plan(existing: Array, now_unix: int,
		opts: Dictionary = {}) -> Dictionary:
	var keep_newest := maxi(1, int(opts.get("keep_newest", 5)))
	var keep_daily := maxi(0, int(opts.get("keep_daily", 7)))
	var keep_weekly := maxi(0, int(opts.get("keep_weekly", 4)))
	var max_total := int(opts.get("max_total_bytes", 0))
	var reasons: Dictionary = {}
	var entries: Array = []
	for raw in existing:
		if not (raw is Dictionary):
			continue
		var e: Dictionary = (raw as Dictionary).duplicate()
		var parsed := parse_backup_name(str(e.get("name", "")))
		e["_parsed"] = parsed
		if int(e.get("mtime", 0)) <= 0 and bool(parsed["ok"]):
			e["mtime"] = int(parsed["stamp_unix"])
		entries.append(e)
	# Newest first; name tie-break keeps it deterministic.
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.get("mtime", 0)) != int(b.get("mtime", 0)):
			return int(a.get("mtime", 0)) > int(b.get("mtime", 0))
		return str(a.get("name", "")) < str(b.get("name", "")))
	var keep: Dictionary = {} # name -> reason
	var candidates: Array = []
	for e in entries:
		var name := str(e.get("name", ""))
		var parsed: Dictionary = e["_parsed"]
		if bool(e.get("pinned", false)):
			keep[name] = "pinned"
		elif bool(parsed["legacy"]):
			keep[name] = "legacy migration backup; never rotated"
		elif not bool(parsed["ok"]):
			keep[name] = "unrecognized name; not a rotation candidate"
		elif int(e.get("mtime", 0)) > now_unix:
			keep[name] = "future-dated (clock skew); kept"
		else:
			candidates.append(e)
	if candidates.size() > 0:
		keep[str(candidates[0]["name"])] = "newest backup; always kept"
		for e in candidates:
			if e.get("checksum_ok", null) == true:
				if not keep.has(str(e["name"])):
					keep[str(e["name"])] = \
						"newest checksum-verified backup; always kept"
				break
	for i in mini(keep_newest, candidates.size()):
		var name := str(candidates[i]["name"])
		if not keep.has(name):
			keep[name] = "within newest %d" % keep_newest
	# Daily/weekly representatives: first (newest) entry per bucket
	# inside the window, walking newest -> oldest.
	var day_seen: Dictionary = {}
	var week_seen: Dictionary = {}
	for e in candidates:
		var age_days := int((now_unix - int(e.get("mtime", 0))) / 86400)
		var name := str(e["name"])
		if age_days < keep_daily and not day_seen.has(age_days):
			day_seen[age_days] = true
			if not keep.has(name):
				keep[name] = "daily representative (day -%d)" % age_days
		var age_weeks := int(age_days / 7)
		if age_weeks < keep_weekly and not week_seen.has(age_weeks):
			week_seen[age_weeks] = true
			if not keep.has(name):
				keep[name] = "weekly representative (week -%d)" % age_weeks
	var delete_names: Array = []
	for e in candidates:
		var name := str(e["name"])
		if not keep.has(name):
			delete_names.append(name)
			reasons[name] = "outside retention policy"
	# Size cap: evict oldest kept-but-unprotected until under cap.
	# Protected = newest, newest verified, pinned/legacy/unrecognized.
	if max_total > 0:
		var protected: Dictionary = {}
		for name in keep:
			if str(keep[name]).contains("always kept") \
					or str(keep[name]) in ["pinned"] \
					or str(keep[name]).begins_with("legacy") \
					or str(keep[name]).begins_with("unrecognized") \
					or str(keep[name]).begins_with("future"):
				protected[name] = true
		var total := 0
		for e in entries:
			if not delete_names.has(str(e.get("name", ""))):
				total += int(e.get("size", 0))
		var oldest_first := candidates.duplicate()
		oldest_first.reverse()
		for e in oldest_first:
			if total <= max_total:
				break
			var name := str(e["name"])
			if delete_names.has(name) or protected.has(name):
				continue
			delete_names.append(name)
			keep.erase(name)
			reasons[name] = "evicted by size cap (%d bytes)" % max_total
			total -= int(e.get("size", 0))
	var keep_names: Array = []
	for e in entries:
		var name := str(e.get("name", ""))
		if keep.has(name):
			keep_names.append(name)
			reasons[name] = str(keep[name])
	keep_names.sort()
	delete_names.sort()
	return {"keep": keep_names, "delete": delete_names,
		"reasons": reasons}

# ---------------------------------------------------------------------------
# 4. Crash log formatting + rotation
# ---------------------------------------------------------------------------
# Entry fields (all optional except error): time_iso, version, os,
# gpu, world, seed, pos, error, stack (Array[String] or String),
# last_actions (Array[String], oldest first), context (Dictionary).
# Secrets are redacted: context keys naming nsec/secret/token/
# password, and any nsec1... bech32 string anywhere in the text.
# Output is capped and control-char sanitized so a crash log is
# always safe to paste into a bug report.

const CRASH_MAX_LINES := 200
const CRASH_MAX_LINE_LEN := 512

const _SECRET_KEYS := ["nsec", "secret", "token", "password",
	"passwd", "api_key", "apikey", "authorization", "credential",
	"private_key"]

static func _is_secret_key(key: String) -> bool:
	var lk := key.to_lower()
	for needle in _SECRET_KEYS:
		if needle in lk:
			return true
	return false

# Redacts, anywhere in free text: nsec1... bech32 (any case),
# "Bearer <value>", and key=value / key: value pairs whose key
# names a secret (token/password/api_key/...). Crash logs get
# pasted into bug reports; err on the side of eating a value.
static func redact_secrets(text: String) -> String:
	var out := text
	var lower := out.to_lower()
	var at := lower.find("nsec1")
	while at >= 0:
		var end := at + 5
		while end < out.length():
			var c := out.unicode_at(end)
			if (c >= 97 and c <= 122) or (c >= 65 and c <= 90) \
					or _is_digit(c):
				end += 1
			else:
				break
		out = out.substr(0, at) + "nsec1<redacted>" + out.substr(end)
		lower = out.to_lower()
		at = lower.find("nsec1", at + 15)
	# Bearer tokens (HTTP auth headers leak into error strings).
	lower = out.to_lower()
	at = lower.find("bearer ")
	while at >= 0:
		var start := at + 7
		var end := start
		while end < out.length():
			var c := out.unicode_at(end)
			if c == 32 or c == 9 or c == 34 or c == 39 or c == 44 \
					or c == 59 or c == 41 or c == 93:
				break
			end += 1
		if end > start:
			out = out.substr(0, start) + "<redacted>" + out.substr(end)
			lower = out.to_lower()
		at = lower.find("bearer ", at + 7)
	# key=value / key: value with a secret-naming key.
	for needle_v in _SECRET_KEYS:
		var needle: String = needle_v
		lower = out.to_lower()
		at = lower.find(needle)
		while at >= 0:
			var p: int = at + needle.length()
			# Allow key suffixes like token_id / api_key_v2.
			while p < out.length():
				var c := out.unicode_at(p)
				if (c >= 97 and c <= 122) or (c >= 65 and c <= 90) \
						or _is_digit(c) or c == 95 or c == 45:
					p += 1
				else:
					break
			while p < out.length() and out[p] == " ":
				p += 1
			if p < out.length() and (out[p] == "=" or out[p] == ":"):
				p += 1
				while p < out.length() and out[p] == " ":
					p += 1
				var end := p
				while end < out.length():
					var c2 := out.unicode_at(end)
					if c2 == 32 or c2 == 9 or c2 == 34 or c2 == 39 \
							or c2 == 44 or c2 == 59 or c2 == 41 \
							or c2 == 93 or c2 == 125:
						break
					end += 1
				if end > p and out.substr(p, end - p) != "<redacted>":
					out = out.substr(0, p) + "<redacted>" \
						+ out.substr(end)
			lower = out.to_lower()
			at = lower.find(needle, at + needle.length())
	return out

static func _crash_line(s: String) -> String:
	var clean := ""
	for i in s.length():
		var c := s.unicode_at(i)
		clean += s[i] if c >= 32 and c != 127 else " "
	clean = redact_secrets(clean.strip_edges())
	if clean.length() > CRASH_MAX_LINE_LEN:
		clean = clean.substr(0, CRASH_MAX_LINE_LEN - 3) + "..."
	return clean

static func format_crash_log(entry_in: Dictionary) -> String:
	# Aliases for main.gd's write_crash_log entry shape (v0.23.19):
	# reason->error, unix->time_iso, mode/dimension->context. Without
	# these the live crash log recorded "unknown error" and dropped
	# the reason entirely.
	var entry := entry_in.duplicate()
	if not entry.has("error") and entry.has("reason"):
		entry["error"] = entry["reason"]
	if not entry.has("time_iso") and int(entry.get("unix", 0)) > 0:
		var d := Time.get_datetime_dict_from_unix_time(
			int(entry["unix"]))
		entry["time_iso"] = "%04d-%02d-%02dT%02d:%02d:%02dZ" % [
			int(d["year"]), int(d["month"]), int(d["day"]),
			int(d["hour"]), int(d["minute"]), int(d["second"])]
	var context: Dictionary = (entry.get("context", {}) as Dictionary) \
		.duplicate()
	for extra in ["mode", "dimension"]:
		if entry.has(extra) and not context.has(extra):
			context[extra] = entry[extra]
	var lines := PackedStringArray()
	lines.append("# argutara-crash v%d" % CRASH_LOG_VERSION)
	var fields := ["time_iso", "version", "os", "gpu", "world",
		"seed", "pos"]
	for field in fields:
		if entry.has(field) and str(entry[field]) != "":
			lines.append("%s=%s" % [field, _crash_line(str(entry[field]))])
	lines.append("error=%s" % _crash_line(str(entry.get("error",
		"unknown error"))))
	if not context.is_empty():
		lines.append("[context]")
		var keys: Array = context.keys()
		keys.sort_custom(func(a: Variant, b: Variant) -> bool:
			return str(a) < str(b))
		for k in keys:
			var value := "<redacted>" if _is_secret_key(str(k)) \
				else _crash_line(str(context[k]))
			lines.append("%s=%s" % [_crash_line(str(k)), value])
	var actions: Array = entry.get("last_actions", [])
	if not actions.is_empty():
		lines.append("[last_actions]")
		# Most recent 20, oldest first, numbered from the end so
		# "-1" is always the last thing the player did.
		var tail: Array = actions.slice(maxi(0, actions.size() - 20))
		for i in tail.size():
			lines.append("%d %s" % [i - tail.size(),
				_crash_line(str(tail[i]))])
	var stack: Variant = entry.get("stack", [])
	var stack_lines: Array = []
	if stack is Array:
		stack_lines = stack
	elif stack is String and str(stack) != "":
		stack_lines = str(stack).split("\n")
	if not stack_lines.is_empty():
		lines.append("[stack]")
		for s in stack_lines:
			lines.append(_crash_line(str(s)))
	if lines.size() > CRASH_MAX_LINES:
		var head := lines.slice(0, CRASH_MAX_LINES - 1)
		head.append("... truncated (%d more lines)" %
			(lines.size() - CRASH_MAX_LINES + 1))
		lines = head
	return "\n".join(lines) + "\n"

static func parse_crash_log_header(text: String) -> Dictionary:
	# Reads the key=value block before the first [section].
	var out: Dictionary = {}
	for raw in text.split("\n"):
		var line := raw.trim_suffix("\r").strip_edges()
		if line.begins_with("["):
			break
		if line.begins_with("#") or line.is_empty():
			continue
		var eq := line.find("=")
		if eq > 0:
			out[line.substr(0, eq)] = line.substr(eq + 1)
	return out

static func crash_log_name(stamp_unix: int = 0, seq: int = 1) -> String:
	var name := "crash-%s.log" % _fmt_unix_utc(stamp_unix)
	if seq > 1:
		name = "crash-%s-%d.log" % [_fmt_unix_utc(stamp_unix), seq]
	return name

static func parse_crash_log_name(name: String) -> Dictionary:
	var out := {"ok": false, "stamp_unix": -1, "seq": 1}
	var file := name.get_file()
	if not file.begins_with("crash-") or not file.ends_with(".log"):
		return out
	var rest := file.substr(6, file.length() - 10)
	var seq := 1
	if rest.length() > 15:
		if rest[15] != "-":
			return out
		var parsed_seq := parse_int_strict(rest.substr(16))
		if not parsed_seq["ok"] or int(parsed_seq["value"]) < 2:
			return out
		seq = int(parsed_seq["value"])
		rest = rest.substr(0, 15)
	var stamp := _unix_from_stamp(rest)
	if stamp < 0:
		return out
	out["ok"] = true
	out["stamp_unix"] = stamp
	out["seq"] = seq
	return out

# crash_rotation_plan(existing, now_unix, opts) -> {keep, delete,
# reasons}. Default: keep newest 10, drop older than 30 days,
# cap total at 5 MiB. Newest always kept; unrecognized files and
# future-dated logs are never deleted. Plan only.
static func crash_rotation_plan(existing: Array, now_unix: int,
		opts: Dictionary = {}) -> Dictionary:
	var keep_newest := maxi(1, int(opts.get("keep_newest", 10)))
	var max_age_s := int(opts.get("max_age_days", 30)) * 86400
	var max_total := int(opts.get("max_total_bytes", 5242880))
	var entries: Array = []
	for raw in existing:
		if not (raw is Dictionary):
			continue
		var e: Dictionary = (raw as Dictionary).duplicate()
		var parsed := parse_crash_log_name(str(e.get("name", "")))
		e["_parsed"] = parsed
		if int(e.get("mtime", 0)) <= 0 and bool(parsed["ok"]):
			e["mtime"] = int(parsed["stamp_unix"])
		entries.append(e)
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.get("mtime", 0)) != int(b.get("mtime", 0)):
			return int(a.get("mtime", 0)) > int(b.get("mtime", 0))
		return str(a.get("name", "")) < str(b.get("name", "")))
	var reasons: Dictionary = {}
	var delete_names: Array = []
	var recognized_at := 0
	var total := 0
	for e in entries:
		total += int(e.get("size", 0))
	# Walk oldest -> newest for age/size eviction decisions, but
	# rank (newest-N) is computed in newest-first order above.
	var rank: Dictionary = {}
	for e in entries:
		if bool(e["_parsed"]["ok"]):
			rank[str(e["name"])] = recognized_at
			recognized_at += 1
	var oldest_first := entries.duplicate()
	oldest_first.reverse()
	for e in oldest_first:
		var name := str(e.get("name", ""))
		if not bool(e["_parsed"]["ok"]):
			reasons[name] = "unrecognized name; never deleted"
			continue
		if int(rank[name]) == 0:
			reasons[name] = "newest crash log; always kept"
			continue
		if int(e.get("mtime", 0)) > now_unix:
			reasons[name] = "future-dated (clock skew); kept"
			continue
		var too_old := now_unix - int(e.get("mtime", 0)) > max_age_s
		var beyond_newest := int(rank[name]) >= keep_newest
		var over_size := max_total > 0 and total > max_total
		if too_old or beyond_newest or over_size:
			delete_names.append(name)
			total -= int(e.get("size", 0))
			reasons[name] = "older than %d days" % (max_age_s / 86400) \
				if too_old else ("beyond newest %d" % keep_newest
					if beyond_newest else "evicted by size cap")
		else:
			reasons[name] = "within retention policy"
	var keep_names: Array = []
	for e in entries:
		var name := str(e.get("name", ""))
		if not delete_names.has(name):
			keep_names.append(name)
	keep_names.sort()
	delete_names.sort()
	return {"keep": keep_names, "delete": delete_names,
		"reasons": reasons}

# ---------------------------------------------------------------------------
# 5. Perf budget tracker (frame sections, p95/p99, hitch culprit)
# ---------------------------------------------------------------------------
# Instance state: a ring of recent frames, each {frame_ms, sections}.
# Two feeding styles, mirroring main.gd's prof_mark/prof_end_frame:
#   tracker.begin_frame(now_usec); tracker.mark("mesh", now_usec);
#   ... tracker.end_frame(now_usec)          # timed sections
#   tracker.record_frame(16.2, {"mesh": 1.1, "mobs": 2.0})  # direct
# Timestamps are caller-supplied (Time.get_ticks_usec() in main) so
# the tracker itself is deterministic. Unattributed time becomes
# the "render/other" section, same as the F3 culprit line today.
# Default budgets come from docs/PERF_AUDIT.md pump caps.

var _frame_budget_ms := DEFAULT_FRAME_BUDGET_MS
var _hitch_ms := DEFAULT_HITCH_MS
var _ring_cap := PERF_RING_CAP
# Keys must match main.gd's prof_mark section names or section
# budget violations can never fire live (pre-pass defaults used
# mesh/stream/save, which main never emits). Legacy aliases kept
# for module-level callers/tests.
var _budgets: Dictionary = {"mesh": 2.0, "stream": 4.0, "save": 1.5,
	"mesh_pump": 2.0, "stream_gen": 4.0, "save_job": 1.5,
	"autosave": 1.5, "mobs": 3.0, "lod_map": 1.0, "network": 1.0,
	"lua": 2.0, "ecs_live": 2.0, "render/other": 8.0}
var _frames: Array = [] # {frame_ms: float, sections: Dictionary}
var _invalid_samples := 0
var _frame_start_usec := -1
var _last_mark_usec := -1
var _open_sections: Dictionary = {}

func set_frame_budget(ms: float) -> void:
	if ms > 0.0 and not is_nan(ms) and not is_inf(ms):
		_frame_budget_ms = ms

func set_hitch_threshold(ms: float) -> void:
	if ms > 0.0 and not is_nan(ms) and not is_inf(ms):
		_hitch_ms = ms

func set_budget(section: String, ms: float) -> void:
	if section != "" and ms >= 0.0 and not is_nan(ms) and not is_inf(ms):
		_budgets[section] = ms

func set_ring_cap(cap: int) -> void:
	_ring_cap = maxi(1, cap)
	while _frames.size() > _ring_cap:
		_frames.pop_front()

func reset() -> void:
	_frames.clear()
	_invalid_samples = 0
	_frame_start_usec = -1
	_last_mark_usec = -1
	_open_sections.clear()

func begin_frame(now_usec: int) -> void:
	_frame_start_usec = now_usec
	_last_mark_usec = now_usec
	_open_sections.clear()

func mark(section: String, now_usec: int) -> void:
	if _frame_start_usec < 0 or section == "":
		return
	var delta := maxi(0, now_usec - _last_mark_usec)
	_open_sections[section] = int(_open_sections.get(section, 0)) + delta
	_last_mark_usec = now_usec

func end_frame(now_usec: int, frame_ms: float = -1.0) -> Dictionary:
	if _frame_start_usec < 0:
		return {}
	var sections: Dictionary = {}
	for section in _open_sections:
		sections[section] = float(_open_sections[section]) / 1000.0
	var total := frame_ms
	if total < 0.0 or is_nan(total) or is_inf(total):
		total = float(maxi(0, now_usec - _frame_start_usec)) / 1000.0
	_frame_start_usec = -1
	_open_sections.clear()
	return record_frame(total, sections)

func record_frame(frame_ms: float, sections: Dictionary = {}) -> Dictionary:
	if is_nan(frame_ms) or is_inf(frame_ms) or frame_ms < 0.0:
		_invalid_samples += 1
		return {}
	var clean: Dictionary = {}
	var attributed := 0.0
	for section in sections:
		var v: Variant = sections[section]
		if not (v is float or v is int):
			_invalid_samples += 1
			continue
		var ms := clampf(float(v), 0.0, 10000.0)
		if is_nan(ms):
			_invalid_samples += 1
			continue
		clean[str(section)] = float(clean.get(str(section), 0.0)) + ms
		attributed += ms
	var clamped_frame := clampf(frame_ms, 0.0, 10000.0)
	if attributed < clamped_frame:
		clean["render/other"] = float(clean.get("render/other", 0.0)) \
			+ (clamped_frame - attributed)
	var frame := {"frame_ms": clamped_frame, "sections": clean,
		"culprit": hitch_culprit(clean, clamped_frame)}
	_frames.append(frame)
	while _frames.size() > _ring_cap:
		_frames.pop_front()
	return frame

# Largest section wins; ties break alphabetically. If the named
# sections cover under half the frame, the honest answer is
# "render/other" (GPU/vsync/uninstrumented), not the biggest crumb.
static func hitch_culprit(sections: Dictionary,
		frame_ms: float) -> Dictionary:
	var best_name := "render/other"
	var best_ms := -1.0
	var attributed := 0.0
	var names: Array = sections.keys()
	names.sort_custom(func(a: Variant, b: Variant) -> bool:
		return str(a) < str(b))
	for section in names:
		var ms := float(sections[section])
		attributed += ms
		if ms > best_ms:
			best_ms = ms
			best_name = str(section)
	if frame_ms > 0.0 and attributed < frame_ms * 0.5:
		return {"section": "render/other",
			"ms": frame_ms - attributed,
			"share_pct": (frame_ms - attributed) / frame_ms * 100.0}
	return {"section": best_name, "ms": maxf(best_ms, 0.0),
		"share_pct": (maxf(best_ms, 0.0) / frame_ms * 100.0)
			if frame_ms > 0.0 else 0.0}

# Nearest-rank percentile on an ascending-sorted array. q in 0..1.
static func percentile(sorted_values: Array, q: float) -> float:
	if sorted_values.is_empty():
		return 0.0
	var rank := int(ceil(clampf(q, 0.0, 1.0) * sorted_values.size()))
	return float(sorted_values[clampi(rank - 1, 0,
		sorted_values.size() - 1)])

func stats() -> Dictionary:
	var out := {"frames": _frames.size(),
		"invalid_samples": _invalid_samples,
		"frame_budget_ms": _frame_budget_ms, "hitch_ms": _hitch_ms,
		"avg_ms": 0.0, "p50_ms": 0.0, "p95_ms": 0.0, "p99_ms": 0.0,
		"worst_ms": 0.0, "over_budget": 0, "hitches": 0,
		"sections": {}, "culprit_counts": {}, "worst_frame": {},
		"budget_violations": [], "verdict": "no_data"}
	if _frames.is_empty():
		return out
	var frame_times: Array = []
	var section_values: Dictionary = {} # name -> Array[float]
	var culprit_counts: Dictionary = {}
	var total := 0.0
	var worst_at := 0
	for i in _frames.size():
		var frame: Dictionary = _frames[i]
		var ms := float(frame["frame_ms"])
		frame_times.append(ms)
		total += ms
		if ms > _frame_budget_ms:
			out["over_budget"] = int(out["over_budget"]) + 1
		if ms > _hitch_ms:
			out["hitches"] = int(out["hitches"]) + 1
			var culprit := str(frame["culprit"]["section"])
			culprit_counts[culprit] = \
				int(culprit_counts.get(culprit, 0)) + 1
		if ms > float(_frames[worst_at]["frame_ms"]):
			worst_at = i
		for section in frame["sections"]:
			if not section_values.has(section):
				section_values[section] = []
			(section_values[section] as Array).append(
				float(frame["sections"][section]))
	frame_times.sort()
	out["avg_ms"] = total / _frames.size()
	out["p50_ms"] = percentile(frame_times, 0.50)
	out["p95_ms"] = percentile(frame_times, 0.95)
	out["p99_ms"] = percentile(frame_times, 0.99)
	out["worst_ms"] = float(frame_times[frame_times.size() - 1])
	out["culprit_counts"] = culprit_counts
	var worst: Dictionary = _frames[worst_at]
	out["worst_frame"] = {"index": worst_at,
		"frame_ms": float(worst["frame_ms"]),
		"culprit": str(worst["culprit"]["section"]),
		"culprit_ms": float(worst["culprit"]["ms"]),
		"sections": (worst["sections"] as Dictionary).duplicate()}
	var violations: Array = []
	if float(out["p95_ms"]) > _frame_budget_ms:
		violations.append("frame p95 %.2fms over budget %.2fms" %
			[float(out["p95_ms"]), _frame_budget_ms])
	if float(out["p99_ms"]) > _hitch_ms:
		violations.append("frame p99 %.2fms over hitch threshold %.2fms" %
			[float(out["p99_ms"]), _hitch_ms])
	var section_stats: Dictionary = {}
	var section_names: Array = section_values.keys()
	section_names.sort_custom(func(a: Variant, b: Variant) -> bool:
		return str(a) < str(b))
	for section in section_names:
		var values: Array = section_values[section]
		# Sections absent from a frame count as 0 for that frame.
		while values.size() < _frames.size():
			values.append(0.0)
		values.sort()
		var s_total := 0.0
		var over := 0
		var budget := float(_budgets.get(section, -1.0))
		for v in values:
			s_total += float(v)
			if budget >= 0.0 and float(v) > budget:
				over += 1
		section_stats[section] = {
			"avg_ms": s_total / _frames.size(),
			"p95_ms": percentile(values, 0.95),
			"p99_ms": percentile(values, 0.99),
			"max_ms": float(values[values.size() - 1]),
			"total_ms": s_total,
			"share_pct": (s_total / total * 100.0) if total > 0.0 else 0.0,
			"budget_ms": budget, "over_budget_frames": over}
		if budget >= 0.0 \
				and float(section_stats[section]["p95_ms"]) > budget:
			violations.append("section %s p95 %.2fms over budget %.2fms" %
				[section, float(section_stats[section]["p95_ms"]), budget])
	out["sections"] = section_stats
	out["budget_violations"] = violations
	out["verdict"] = "fail" if violations.size() > 0 else "ok"
	return out

static func format_perf_report(s: Dictionary) -> String:
	if int(s.get("frames", 0)) == 0:
		return "perf: no frames recorded"
	var lines := PackedStringArray()
	lines.append("perf frames=%d avg=%.2fms p50=%.2f p95=%.2f p99=%.2f worst=%.2f over_budget=%d hitches=%d verdict=%s" % [
		int(s["frames"]), float(s["avg_ms"]), float(s["p50_ms"]),
		float(s["p95_ms"]), float(s["p99_ms"]), float(s["worst_ms"]),
		int(s["over_budget"]), int(s["hitches"]), str(s["verdict"])])
	var sections: Dictionary = s["sections"]
	var names: Array = sections.keys()
	names.sort_custom(func(a: Variant, b: Variant) -> bool:
		return float(sections[a]["total_ms"]) \
			> float(sections[b]["total_ms"]))
	for section in names:
		var st: Dictionary = sections[section]
		lines.append("  %-12s avg=%.2f p95=%.2f p99=%.2f max=%.2f share=%.1f%% budget=%s over=%d" % [
			section, float(st["avg_ms"]), float(st["p95_ms"]),
			float(st["p99_ms"]), float(st["max_ms"]),
			float(st["share_pct"]),
			("%.2f" % float(st["budget_ms"]))
				if float(st["budget_ms"]) >= 0.0 else "none",
			int(st["over_budget_frames"])])
	var worst: Dictionary = s.get("worst_frame", {})
	if not worst.is_empty():
		lines.append("  worst frame #%d %.2fms culprit=%s (%.2fms)" % [
			int(worst["index"]), float(worst["frame_ms"]),
			str(worst["culprit"]), float(worst["culprit_ms"])])
	for v in s.get("budget_violations", []):
		lines.append("  VIOLATION: " + str(v))
	return "\n".join(lines)

# ---------------------------------------------------------------------------
# 6. Multiplayer soak: scenario validation + metrics
# ---------------------------------------------------------------------------
# Scenario: {name, seed, duration_s, clients, tick_rate,
#   actions: [{at_s, client, kind, count?, every_s?, times?,
#              x?, y?, z?, block?}]}
# kinds: join leave reconnect move edit chat inventory combat save
#        idle. Validation is structural + flood caps + join-state
# tracking; expand_soak_scenario flattens repeats into a sorted,
# capped timeline a harness can execute blindly.

const SOAK_KINDS := ["join", "leave", "reconnect", "move", "edit",
	"chat", "inventory", "combat", "save", "idle"]
const SOAK_MAX_ACTIONS := 100000
const SOAK_MAX_RATE := 1000.0 # expanded actions per second, all clients

static func validate_soak_scenario(scenario: Dictionary) -> Dictionary:
	var issues: Array = []
	var add := func(code: String, severity: String,
			detail: String) -> void:
		issues.append({"code": code, "severity": severity,
			"detail": detail})
	var duration := float(scenario.get("duration_s", 0.0))
	var clients := int(scenario.get("clients", 0))
	var tick_rate := int(scenario.get("tick_rate", 20))
	if str(scenario.get("name", "")).strip_edges().is_empty():
		add.call("missing_name", "warning", "scenario has no name")
	if is_nan(duration) or is_inf(duration) \
			or duration < 60.0 or duration > 86400.0:
		add.call("bad_duration", "error",
			"duration_s must be 60..86400, got %s" % str(duration))
	if clients < 1 or clients > 64:
		add.call("bad_clients", "error",
			"clients must be 1..64, got %d" % clients)
	if tick_rate < 1 or tick_rate > 60:
		add.call("bad_tick_rate", "error",
			"tick_rate must be 1..60, got %d" % tick_rate)
	var actions: Array = scenario.get("actions", [])
	if actions.is_empty():
		add.call("no_actions", "error", "scenario has no actions")
	var expanded := expand_soak_scenario(scenario)
	if bool(expanded["truncated"]):
		add.call("too_many_actions", "error",
			"expanded actions exceed cap %d" % SOAK_MAX_ACTIONS)
	if duration > 0.0 and expanded["timeline"].size() / duration \
			> SOAK_MAX_RATE:
		add.call("action_flood", "error",
			"%.1f actions/s exceeds cap %.1f" %
			[expanded["timeline"].size() / duration, SOAK_MAX_RATE])
	var joined: Dictionary = {}
	var saw_save := false
	var saw_reconnect := false
	var prev_at := -1.0
	for a in expanded["timeline"]:
		var at := float(a["at_s"])
		var client := int(a["client"])
		var kind := str(a["kind"])
		if at < prev_at:
			add.call("unsorted", "warning",
				"actions not sorted by at_s (harness sorts anyway)")
			prev_at = at
		else:
			prev_at = at
		if is_nan(at) or is_inf(at) or at < 0.0 or at > duration:
			add.call("action_out_of_window", "error",
				"%s at %ss outside 0..%.1fs" % [kind, str(at), duration])
		if client < 0 or client >= maxi(clients, 1):
			add.call("bad_client", "error",
				"client %d outside 0..%d" % [client, clients - 1])
			continue
		if kind not in SOAK_KINDS:
			add.call("bad_kind", "error", "unknown action kind: %s" % kind)
			continue
		match kind:
			"join", "reconnect":
				if bool(joined.get(client, false)):
					add.call("double_join", "error",
						"client %d %s while already joined" %
						[client, kind])
				joined[client] = true
				if kind == "reconnect":
					saw_reconnect = true
			"leave":
				if not bool(joined.get(client, false)):
					add.call("leave_without_join", "warning",
						"client %d leaves without joining" % client)
				joined[client] = false
			"save":
				saw_save = true
			"edit":
				if not bool(joined.get(client, false)):
					add.call("action_before_join", "error",
						"client %d edits before joining" % client)
				var y := int(a.get("y", 32))
				var block := int(a.get("block", 1))
				if y < 0 or y >= WORLD_HEIGHT or block < 0 \
						or block > MAX_BLOCK \
						or absi(int(a.get("x", 0))) > MAX_COORD \
						or absi(int(a.get("z", 0))) > MAX_COORD:
					add.call("bad_edit", "error",
						"edit target/block out of range")
			_:
				if not bool(joined.get(client, false)):
					add.call("action_before_join", "error",
						"client %d does %s before joining" %
						[client, kind])
	if not saw_save:
		add.call("no_save", "warning",
			"soak never saves; add a save action to cover persistence")
	if not saw_reconnect and clients > 1:
		add.call("no_reconnect", "warning",
			"soak never reconnects; add one to cover resync")
	var ok := true
	for issue in issues:
		if str(issue["severity"]) == "error":
			ok = false
			break
	return {"ok": ok, "issues": issues,
		"expanded_actions": expanded["timeline"].size(),
		"duration_s": duration, "clients": clients,
		"tick_rate": tick_rate,
		"tick_budget_ms": 1000.0 / maxi(tick_rate, 1)}

# Flatten {times, every_s} repeats; sort by (at_s, client, kind);
# cap at SOAK_MAX_ACTIONS with a truncated flag. Deterministic.
static func expand_soak_scenario(scenario: Dictionary) -> Dictionary:
	var timeline: Array = []
	var truncated := false
	for raw in scenario.get("actions", []):
		if not (raw is Dictionary):
			continue
		var a: Dictionary = raw
		var times := clampi(int(a.get("times", 1)), 1, SOAK_MAX_ACTIONS)
		var every := float(a.get("every_s", 0.0))
		if is_nan(every) or is_inf(every) or every < 0.0:
			every = 0.0
		for i in times:
			if timeline.size() >= SOAK_MAX_ACTIONS:
				truncated = true
				break
			var entry := a.duplicate()
			entry["at_s"] = float(a.get("at_s", 0.0)) + every * i
			entry.erase("times")
			entry.erase("every_s")
			timeline.append(entry)
		if truncated:
			break
	timeline.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if float(a["at_s"]) != float(b["at_s"]):
			return float(a["at_s"]) < float(b["at_s"])
		if int(a.get("client", 0)) != int(b.get("client", 0)):
			return int(a.get("client", 0)) < int(b.get("client", 0))
		return str(a.get("kind", "")) < str(b.get("kind", "")))
	return {"timeline": timeline, "truncated": truncated}

# soak_metrics(samples, thresholds) -> aggregate + pass/fail.
# Sample: {t_s, clients, tick_ms, bytes_in, bytes_out,
#   edits_applied, edits_rejected, disconnects, errors}
# (counters are per-sample deltas). Thresholds (all optional):
#   max_tick_p95_ms=50, max_tick_p99_ms=100, max_disconnects=0,
#   max_errors=0, min_edit_accept_rate=0.99
static func soak_metrics(samples: Array,
		thresholds: Dictionary = {}) -> Dictionary:
	var out := {"samples": samples.size(), "duration_s": 0.0,
		"peak_clients": 0, "tick_avg_ms": 0.0, "tick_p95_ms": 0.0,
		"tick_p99_ms": 0.0, "tick_worst_ms": 0.0,
		"bytes_in": 0, "bytes_out": 0, "edits_applied": 0,
		"edits_rejected": 0, "edit_accept_rate": 1.0,
		"disconnects": 0, "errors": 0, "invalid_samples": 0,
		"failures": [], "verdict": "no_data"}
	if samples.is_empty():
		return out
	var ticks: Array = []
	var first_t := INF
	var last_t := -INF
	for raw in samples:
		if not (raw is Dictionary):
			out["invalid_samples"] = int(out["invalid_samples"]) + 1
			continue
		var s: Dictionary = raw
		var tick := float(s.get("tick_ms", -1.0))
		if is_nan(tick) or is_inf(tick) or tick < 0.0:
			out["invalid_samples"] = int(out["invalid_samples"]) + 1
			continue
		ticks.append(clampf(tick, 0.0, 10000.0))
		var t := float(s.get("t_s", 0.0))
		if not is_nan(t) and not is_inf(t):
			first_t = minf(first_t, t)
			last_t = maxf(last_t, t)
		out["peak_clients"] = maxi(int(out["peak_clients"]),
			int(s.get("clients", 0)))
		for counter in ["bytes_in", "bytes_out", "edits_applied",
				"edits_rejected", "disconnects", "errors"]:
			out[counter] = int(out[counter]) \
				+ maxi(0, int(s.get(counter, 0)))
	if ticks.is_empty():
		return out
	if last_t >= first_t and first_t != INF:
		out["duration_s"] = last_t - first_t
	ticks.sort()
	var total := 0.0
	for v in ticks:
		total += float(v)
	out["tick_avg_ms"] = total / ticks.size()
	out["tick_p95_ms"] = percentile(ticks, 0.95)
	out["tick_p99_ms"] = percentile(ticks, 0.99)
	out["tick_worst_ms"] = float(ticks[ticks.size() - 1])
	var edits_total := int(out["edits_applied"]) \
		+ int(out["edits_rejected"])
	if edits_total > 0:
		out["edit_accept_rate"] = float(out["edits_applied"]) / edits_total
	var failures: Array = []
	if float(out["tick_p95_ms"]) \
			> float(thresholds.get("max_tick_p95_ms", 50.0)):
		failures.append("tick p95 %.2fms over %.2fms" %
			[float(out["tick_p95_ms"]),
				float(thresholds.get("max_tick_p95_ms", 50.0))])
	if float(out["tick_p99_ms"]) \
			> float(thresholds.get("max_tick_p99_ms", 100.0)):
		failures.append("tick p99 %.2fms over %.2fms" %
			[float(out["tick_p99_ms"]),
				float(thresholds.get("max_tick_p99_ms", 100.0))])
	if int(out["disconnects"]) \
			> int(thresholds.get("max_disconnects", 0)):
		failures.append("%d disconnects over allowance %d" %
			[int(out["disconnects"]),
				int(thresholds.get("max_disconnects", 0))])
	if int(out["errors"]) > int(thresholds.get("max_errors", 0)):
		failures.append("%d errors over allowance %d" %
			[int(out["errors"]), int(thresholds.get("max_errors", 0))])
	if float(out["edit_accept_rate"]) \
			< float(thresholds.get("min_edit_accept_rate", 0.99)):
		failures.append("edit accept rate %.4f under %.4f" %
			[float(out["edit_accept_rate"]),
				float(thresholds.get("min_edit_accept_rate", 0.99))])
	out["failures"] = failures
	out["verdict"] = "fail" if failures.size() > 0 else "pass"
	return out

static func format_soak_report(m: Dictionary) -> String:
	if str(m.get("verdict", "no_data")) == "no_data":
		return "soak: no samples"
	var lines := PackedStringArray()
	lines.append("soak samples=%d duration=%.0fs peak_clients=%d tick avg=%.2fms p95=%.2f p99=%.2f worst=%.2f verdict=%s" % [
		int(m["samples"]), float(m["duration_s"]),
		int(m["peak_clients"]), float(m["tick_avg_ms"]),
		float(m["tick_p95_ms"]), float(m["tick_p99_ms"]),
		float(m["tick_worst_ms"]), str(m["verdict"])])
	lines.append("  bytes in=%d out=%d edits applied=%d rejected=%d accept=%.4f disconnects=%d errors=%d" % [
		int(m["bytes_in"]), int(m["bytes_out"]),
		int(m["edits_applied"]), int(m["edits_rejected"]),
		float(m["edit_accept_rate"]), int(m["disconnects"]),
		int(m["errors"])])
	for f in m.get("failures", []):
		lines.append("  FAILURE: " + str(f))
	return "\n".join(lines)

# ---------------------------------------------------------------------------
# 7. Recovery UI text + name/rotation usage helpers
# ---------------------------------------------------------------------------
# Pure presentation/plumbing for the plans above, so main.gd only
# has to render buttons and execute the chosen action:
#   var ui := Stability.recovery_ui_text(plan, primary_validation)
#   if ui["show_dialog"]: show title/body/buttons; on press,
#       execute button["action"] / button["source"] ("cancel" = abort)
#   var write := Stability.crash_log_write_plan(dir_listing, stamp, now)
#       -> collision-free crash file name + rotation proposal
# Nothing here deletes, writes, or decides silently: destructive
# choices are flagged, the safe button is the default for them,
# and rotation text lists every proposed removal per file.

# One-line, control-char-free, secret-redacted, length-capped text
# safe to drop into a dialog label (file names are untrusted input).
static func _ui_clean(s: String, max_len: int = 240) -> String:
	var out := ""
	for i in s.length():
		var c := s.unicode_at(i)
		out += s[i] if c >= 32 and c != 127 else " "
	out = redact_secrets(out.strip_edges())
	while "  " in out:
		out = out.replace("  ", " ")
	if out.length() > max_len:
		out = out.substr(0, maxi(0, max_len - 3)) + "..."
	return out

static func _ui_button(id: String, label: String, action: String,
		source: String, primary: bool, destructive: bool,
		requires_confirm: bool, detail: String = "") -> Dictionary:
	return {"id": id, "label": _ui_clean(label, 120), "action": action,
		"source": source, "primary": primary,
		"destructive": destructive,
		"requires_confirm": requires_confirm,
		"detail": _ui_clean(detail)}

static func _recovery_action_label(action: String,
		source: String) -> String:
	match action:
		"use_primary":
			return "Load world"
		"use_repaired":
			return "Load repaired save"
		"restore_backup":
			return "Restore backup %s" % source if source != "" \
				else "Restore backup"
		"start_fresh":
			return "Start a new world"
		"cancel":
			return "Cancel — don't load this world"
	return action

# recovery_ui_text(plan, primary={}, opts={}) -> Dictionary:
#   show_dialog   bool; false = proceed without asking (healthy
#                 save, or clamp-only repair that loses nothing)
#   title, body   player-facing text; body carries the plan steps
#                 and the quarantine-never-delete assurance
#   buttons       [{id, label, detail, action, source, primary,
#                 destructive, requires_confirm}]; recommended
#                 first, then ranked alternatives (deduped,
#                 opts.max_alternatives, default 3), then cancel
#   default_button_id / cancel_button_id
#                 Enter/Escape targets; the default is Cancel
#                 whenever the recommended action is destructive
#                 (start_fresh) or the plan is unrecognized
#   severity      "ok" | "info" | "warning" | "danger"
#   action, source, requires_user_confirm  echoed from the plan
#   alternative_count / alternatives_total / alternatives_hidden
# plan is a recovery_plan() result; primary (optional) is the
# primary validation dict, used only for damage counts in the
# body. opts: max_alternatives, force_dialog. A malformed or
# unknown-action plan yields a safe dialog whose only button is
# Cancel — never a guessed destructive action.
static func recovery_ui_text(plan: Dictionary,
		primary: Dictionary = {},
		opts: Dictionary = {}) -> Dictionary:
	var action := str(plan.get("action", ""))
	var source := _ui_clean(str(plan.get("source", "")), 160)
	var known := action in ["use_primary", "use_repaired",
		"restore_backup", "start_fresh"]
	var requires_confirm := bool(plan.get("requires_user_confirm",
		action != "use_primary")) or not known
	var show_dialog := known and action != "use_primary" \
		and not (action == "use_repaired" and not requires_confirm)
	if bool(opts.get("force_dialog", false)):
		show_dialog = true
	if not known:
		show_dialog = true
	var severity := "warning"
	var title := "This save could not be read"
	var intro := "The save file is damaged and no safe recovery " \
		+ "option was found. Nothing has been changed."
	match action:
		"use_primary":
			severity = "ok"
			title = "Save looks healthy"
			intro = "This world save passed validation and can " \
				+ "load as-is."
		"use_repaired":
			if requires_confirm:
				title = "This save is damaged"
				intro = "Part of this save could not be read. " \
					+ "The readable part can still be loaded, " \
					+ "but some progress may be missing."
			else:
				severity = "info"
				title = "Save repaired"
				intro = "Minor damage in this save was repaired " \
					+ "without dropping anything."
		"restore_backup":
			title = "Restore from backup?"
			intro = ("This save is damaged. The backup %s can " \
				+ "be restored instead; progress made after " \
				+ "that backup will not be in the world.") % source
		"start_fresh":
			severity = "danger"
			title = "No usable save found"
			intro = "This save is damaged and no usable backup " \
				+ "was found. Starting a new world is the only " \
				+ "recovery option."
	var lines := PackedStringArray()
	lines.append(intro)
	var dropped := int(primary.get("dropped_lines", 0))
	var clamped := int(primary.get("clamped_lines", 0))
	if dropped > 0 or clamped > 0:
		var damage: Array = []
		if dropped > 0:
			damage.append("%d unreadable line(s) would be dropped"
				% dropped)
		if clamped > 0:
			damage.append("%d line(s) were adjusted to valid values"
				% clamped)
		lines.append("Damage found: " + "; ".join(damage) + ".")
	var steps_v: Variant = plan.get("steps", [])
	if steps_v is Array and not (steps_v as Array).is_empty():
		lines.append("")
		lines.append("What will happen:")
		var shown := 0
		for step_v in steps_v:
			if shown >= 8:
				lines.append("  ...")
				break
			shown += 1
			lines.append("  %d. %s" % [shown,
				_ui_clean(str(step_v))])
	if known and action != "use_primary":
		lines.append("")
		lines.append("Your damaged save will be copied aside " \
			+ "(quarantined), not deleted, so it stays available " \
			+ "for manual recovery.")
	var buttons: Array = []
	var alternatives_total := 0
	var alternatives_hidden := 0
	if known:
		buttons.append(_ui_button("recommended",
			_recovery_action_label(action, source), action, source,
			true, action == "start_fresh", requires_confirm))
		var max_alts := clampi(int(opts.get("max_alternatives", 3)),
			0, 8)
		var seen := {action + "|" + source: true}
		var alts_v: Variant = plan.get("alternatives", [])
		if alts_v is Array:
			for alt_v in alts_v:
				if not (alt_v is Dictionary):
					continue
				var alt: Dictionary = alt_v
				var alt_action := str(alt.get("action", ""))
				var alt_source := _ui_clean(
					str(alt.get("source", "")), 160)
				if alt_action not in ["use_primary", "use_repaired",
						"restore_backup", "start_fresh"]:
					continue
				var key := alt_action + "|" + alt_source
				if seen.has(key):
					continue
				seen[key] = true
				alternatives_total += 1
				if buttons.size() - 1 >= max_alts:
					alternatives_hidden += 1
					continue
				var detail := "Alternative"
				if alt.has("verdict"):
					detail += " — backup verdict: %s" % \
						_ui_clean(str(alt["verdict"]), 40)
				if alt.has("score"):
					detail += " (score %d)" % int(alt["score"])
				buttons.append(_ui_button(
					"alternative_%d" % (buttons.size()),
					_recovery_action_label(alt_action, alt_source),
					alt_action, alt_source, false,
					alt_action == "start_fresh", true, detail))
	if show_dialog:
		buttons.append(_ui_button("cancel",
			_recovery_action_label("cancel", ""), "cancel", "",
			false, false, false))
	var default_id := "recommended" if known \
		and action != "start_fresh" else "cancel"
	if not show_dialog:
		default_id = "recommended"
	return {"show_dialog": show_dialog, "title": title,
		"body": "\n".join(lines), "buttons": buttons,
		"default_button_id": default_id,
		"cancel_button_id": "cancel" if show_dialog else "",
		"severity": severity, "action": action, "source": source,
		"requires_user_confirm": requires_confirm,
		"alternative_count": alternatives_total - alternatives_hidden,
		"alternatives_total": alternatives_total,
		"alternatives_hidden": alternatives_hidden}

# Plain-text rendering of recovery_ui_text() for logs, CLI, and
# accessibility surfaces that cannot show real buttons.
static func format_recovery_ui_text(ui: Dictionary) -> String:
	var lines := PackedStringArray()
	lines.append(_ui_clean(str(ui.get("title", "Save recovery"))))
	lines.append("")
	lines.append(str(ui.get("body", "")))
	var buttons_v: Variant = ui.get("buttons", [])
	if buttons_v is Array and not (buttons_v as Array).is_empty():
		lines.append("")
		lines.append("Buttons:")
		for b_v in buttons_v:
			if not (b_v is Dictionary):
				continue
			var b: Dictionary = b_v
			var tags: Array = []
			if str(b.get("id", "")) == \
					str(ui.get("default_button_id", "")):
				tags.append("default")
			if bool(b.get("destructive", false)):
				tags.append("destructive")
			if bool(b.get("requires_confirm", false)):
				tags.append("needs confirm")
			var line := "- [%s] %s" % [str(b.get("id", "")),
				str(b.get("label", ""))]
			if not tags.is_empty():
				line += " (" + ", ".join(tags) + ")"
			if str(b.get("detail", "")) != "":
				line += " — " + str(b["detail"])
			lines.append(line)
	return "\n".join(lines)

# Existing-file entries arrive as bare names or {name, ...} dicts
# (the rotation_plan listing shape); accept both everywhere below.
static func _entry_name(entry: Variant) -> String:
	if entry is Dictionary:
		return str((entry as Dictionary).get("name", ""))
	return str(entry)

static func _pick_free_seq(used: Dictionary) -> Dictionary:
	var seq := 1
	var max_used := 0
	for s in used:
		max_used = maxi(max_used, int(s))
	while used.has(seq):
		seq += 1
	return {"seq": seq, "collisions": used.size(),
		"reused_gap": seq <= max_used}

# next_crash_log_name(existing, stamp_unix) -> {name, seq,
# stamp_unix, collisions, reused_gap}. Picks the smallest unused
# seq for that second (filling gaps), so two crashes in the same
# second never overwrite each other — main.gd's current
# crash_log_name(stamp, 1) always overwrites. Other stamps and
# unrecognized names are ignored; paths are reduced to file names.
static func next_crash_log_name(existing: Array,
		stamp_unix: int) -> Dictionary:
	var used: Dictionary = {}
	for entry in existing:
		var parsed := parse_crash_log_name(_entry_name(entry))
		if bool(parsed["ok"]) \
				and int(parsed["stamp_unix"]) == stamp_unix:
			used[int(parsed["seq"])] = true
	var pick := _pick_free_seq(used)
	pick["name"] = crash_log_name(stamp_unix, int(pick["seq"]))
	pick["stamp_unix"] = stamp_unix
	return pick

# next_backup_name(existing, base, stamp_unix): same collision
# rule for "<base>.bak-<stamp>[-seq]" backup names.
static func next_backup_name(existing: Array,
		base: String = "save.txt", stamp_unix: int = 0) -> Dictionary:
	var used: Dictionary = {}
	for entry in existing:
		var parsed := parse_backup_name(_entry_name(entry))
		if bool(parsed["ok"]) and str(parsed["base"]) == base \
				and int(parsed["stamp_unix"]) == stamp_unix:
			used[int(parsed["seq"])] = true
	var pick := _pick_free_seq(used)
	pick["name"] = backup_name(base, stamp_unix, int(pick["seq"]))
	pick["base"] = base
	pick["stamp_unix"] = stamp_unix
	return pick

static func _fmt_bytes(n: int) -> String:
	if n < 1024:
		return "%d B" % n
	if n < 1048576:
		return "%.1f KiB" % (float(n) / 1024.0)
	if n < 1073741824:
		return "%.1f MiB" % (float(n) / 1048576.0)
	return "%.1f GiB" % (float(n) / 1073741824.0)

static func _entry_sizes(existing: Array) -> Dictionary:
	var sizes: Dictionary = {}
	for entry in existing:
		if entry is Dictionary and (entry as Dictionary).has("size"):
			sizes[_entry_name(entry)] = maxi(0,
				int((entry as Dictionary)["size"]))
	return sizes

# rotation_usage_summary(plan, existing=[]) -> counts/bytes for a
# rotation_plan() or crash_rotation_plan() result, joined with
# the listing it was computed from. Byte totals only count
# entries whose size is known (unknown_size_count says how many
# were not). requires_user_confirm is true whenever the plan
# proposes removing anything: the summary is for the approval
# dialog, it never authorizes the removal by itself.
static func rotation_usage_summary(plan: Dictionary,
		existing: Array = []) -> Dictionary:
	var keep: Array = plan.get("keep", []) \
		if plan.get("keep", []) is Array else []
	var delete: Array = plan.get("delete", []) \
		if plan.get("delete", []) is Array else []
	var reasons: Dictionary = plan.get("reasons", {}) \
		if plan.get("reasons", {}) is Dictionary else {}
	var sizes := _entry_sizes(existing)
	var keep_bytes := 0
	var delete_bytes := 0
	var unknown := 0
	for name_v in keep:
		if sizes.has(str(name_v)):
			keep_bytes += int(sizes[str(name_v)])
		else:
			unknown += 1
	for name_v in delete:
		if sizes.has(str(name_v)):
			delete_bytes += int(sizes[str(name_v)])
		else:
			unknown += 1
	var delete_reasons: Dictionary = {}
	for name_v in delete:
		delete_reasons[str(name_v)] = str(reasons.get(str(name_v),
			"outside retention policy"))
	var summary := "Keep %d file(s) (%s); rotation proposes " \
		% [keep.size(), _fmt_bytes(keep_bytes)]
	if delete.is_empty():
		summary += "removing nothing."
	else:
		summary += "removing %d file(s) (%s). Nothing is removed " \
			% [delete.size(), _fmt_bytes(delete_bytes)] \
			+ "until you confirm the per-file list."
	return {"keep_count": keep.size(), "delete_count": delete.size(),
		"keep_bytes": keep_bytes, "delete_bytes": delete_bytes,
		"total_bytes": keep_bytes + delete_bytes,
		"unknown_size_count": unknown,
		"requires_user_confirm": not delete.is_empty(),
		"delete_reasons": delete_reasons, "summary_text": summary}

# Per-file keep/removal listing for the approval UI or a log:
# every proposed removal is named with its reason (house rule:
# no bulk deletion without a per-file list shown first).
static func format_rotation_plan_text(plan: Dictionary,
		existing: Array = [], title: String = "Rotation plan") -> String:
	var summary := rotation_usage_summary(plan, existing)
	var sizes := _entry_sizes(existing)
	var reasons: Dictionary = plan.get("reasons", {}) \
		if plan.get("reasons", {}) is Dictionary else {}
	var lines := PackedStringArray()
	lines.append(_ui_clean(title, 120))
	lines.append(str(summary["summary_text"]))
	for part in [["Keep:", plan.get("keep", [])],
			["Proposed removal (confirm per file; " \
				+ "nothing deleted yet):", plan.get("delete", [])]]:
		lines.append("")
		lines.append(str(part[0]))
		var names: Array = part[1] if part[1] is Array else []
		if names.is_empty():
			lines.append("- (none)")
		for name_v in names:
			var name := str(name_v)
			var line := "- " + _ui_clean(name, 160)
			if sizes.has(name):
				line += " (%s)" % _fmt_bytes(int(sizes[name]))
			if reasons.has(name):
				line += " — " + _ui_clean(str(reasons[name]))
			lines.append(line)
	return "\n".join(lines)

# crash_log_write_plan(existing, stamp_unix, now_unix, opts={})
# -> {name, seq, stamp_unix, rotation, rotation_summary,
# requires_user_confirm}. The glue main.gd's write_crash_log
# needs: a collision-free name for this second, plus the
# crash_rotation_plan() proposal computed as if the new log
# (opts.new_size bytes, default 0) were already in the listing.
# The caller writes the file, shows rotation_summary /
# format_rotation_plan_text, and only removes files the player
# confirms. opts also passes keep_newest / max_age_days /
# max_total_bytes through to crash_rotation_plan.
static func crash_log_write_plan(existing: Array, stamp_unix: int,
		now_unix: int, opts: Dictionary = {}) -> Dictionary:
	var pick := next_crash_log_name(existing, stamp_unix)
	var listing: Array = []
	for entry in existing:
		if entry is Dictionary:
			listing.append((entry as Dictionary).duplicate())
		else:
			listing.append({"name": str(entry)})
	listing.append({"name": str(pick["name"]), "mtime": stamp_unix,
		"size": maxi(0, int(opts.get("new_size", 0)))})
	var rotation := crash_rotation_plan(listing, now_unix, opts)
	var summary := rotation_usage_summary(rotation, listing)
	return {"name": str(pick["name"]), "seq": int(pick["seq"]),
		"stamp_unix": stamp_unix, "rotation": rotation,
		"rotation_summary": summary,
		"requires_user_confirm":
			bool(summary["requires_user_confirm"])}

# ---------------------------------------------------------------------------
# Selftest: pure-logic verification of every system above.
# Returns an Array of failure strings; empty means pass.
# ---------------------------------------------------------------------------
static func selftest() -> Array:
	var failures: Array = []
	var check := func(cond: bool, label: String) -> void:
		if not cond:
			failures.append(label)

	# --- strict parsers ---
	check.call(parse_int_strict("-42")["value"] == -42, "int parse")
	check.call(not parse_int_strict("4.2")["ok"], "int rejects float")
	check.call(not parse_int_strict("9999999999999999999")["ok"],
		"int rejects overflow digits")
	check.call(not parse_float_strict("nan")["ok"], "float rejects nan")
	check.call(not parse_float_strict("-Infinity")["ok"],
		"float rejects infinity")
	check.call(not parse_float_strict("1e999")["ok"],
		"float rejects huge exponent")
	check.call(absf(float(parse_float_strict("-1.5e2")["value"])
		+ 150.0) < 0.001, "float parses exponent")

	# --- save validation: clean save ---
	var good := "# argutus-voxel save v1 seed=12345\n" \
		+ "# player 1.500 40.000 -2.500 0.5000 0.1000\n" \
		+ "# vitals 20 18 0.2500\n" \
		+ "# item 5 64\n# hotbar 5,0,0,0,0,0,0,0,0\n" \
		+ "# offhand 0\n# stability 87.50\n" \
		+ "# chest 1 30 1 5 12\n# grave 1.00 40.00 1.00 30 owner1 {\"5\": 3}\n" \
		+ "# armor chest 700 120\n" \
		+ "# claims {\"version\": 1, \"claims\": [{\"id\": \"c1\", \"owner_id\": \"owner1\", \"pos\": [0, 0], \"radius\": 16}]}\n" \
		+ "# chisel 2 30 2 5 AAAA\n# modalloc item example:gem 900\n" \
		+ "0 30 0 5\n1 30 0 300\n"
	var v := validate_save_text(good)
	check.call(bool(v["ok"]) and str(v["verdict"]) == "ok",
		"clean save validates ok: %s" % str(v["issues"]))
	check.call(int(v["seed"]) == 12345 and int(v["counts"]["edits"]) == 2,
		"clean save seed/edit counts")
	check.call(str(v["repaired_text"]) == good,
		"clean save repaired text is verbatim")

	# --- corruption zoo ---
	var empty_v := validate_save_text("  \n\n")
	check.call(str(empty_v["verdict"]) == "empty", "empty save verdict")
	var binary_v := validate_save_text(good + String.chr(0xFFFD) + "garbage\n")
	check.call(str(binary_v["verdict"]) == "corrupt"
		and int(binary_v["issue_counts"].get("binary_garbage", 0)) > 0,
		"binary/replacement char is corrupt")
	var trunc_v := validate_save_text(good + "12 30")
	check.call(str(trunc_v["verdict"]) == "recoverable"
		and int(trunc_v["issue_counts"].get("truncated_tail", 0)) == 1
		and int(trunc_v["dropped_lines"]) == 1,
		"truncated tail dropped, recoverable")
	var nan_v := validate_save_text(
		"# argutus-voxel save v1 seed=1\n# player nan 40 0 0 0\n0 30 0 5\n")
	check.call(int(nan_v["issue_counts"].get("not_finite", 0)) == 1
		and not ("nan" in str(nan_v["repaired_text"])),
		"NaN player position dropped")
	var huge_v := validate_save_text(
		"# argutus-voxel save v1 seed=1\n# item 5 999999999\n0 30 0 5\n")
	check.call(int(huge_v["clamped_lines"]) == 1
		and "# item 5 1000000" in str(huge_v["repaired_text"]),
		"huge item count clamped")
	var range_v := validate_save_text(
		"# argutus-voxel save v1 seed=1\n# vitals 99 -3 7.5\n"
		+ "# stability 250\n0 64 0 5\n99999999 30 0 5\n0 30 0 999999\n"
		+ "garbage line here\n1 30 1 5\n")
	check.call(int(range_v["dropped_lines"]) == 4
		and "# vitals 20 0 1.0000" in str(range_v["repaired_text"])
		and "# stability 100.00" in str(range_v["repaired_text"])
		and "1 30 1 5" in str(range_v["repaired_text"]),
		"out-of-range dropped, vitals/stability clamped: %s"
		% str(range_v["issues"]))
	var dupe_v := validate_save_text(
		"# argutus-voxel save v1 seed=1\n0 30 0 5\n0 30 0 9\n")
	check.call(int(dupe_v["counts"]["duplicate_edits"]) == 1
		and str(dupe_v["repaired_text"]).count("0 30 0") == 1
		and "0 30 0 9" in str(dupe_v["repaired_text"]),
		"duplicate edit deduped, last wins")
	var future_v := validate_save_text(
		"# argutus-voxel save v99 seed=1\n0 30 0 5\n")
	check.call(str(future_v["verdict"]) == "corrupt"
		and int(future_v["issue_counts"].get(
			"unsupported_version", 0)) == 1,
		"newer save version is corrupt/unsupported")
	var large_v := validate_save_text(good, {"max_bytes": 10})
	check.call(str(large_v["verdict"]) == "corrupt"
		and int(large_v["issue_counts"].get("too_large", 0)) == 1,
		"oversize save rejected before parsing")
	var unknown_v := validate_save_text(good + "# futurething 1 2 3\n")
	check.call(bool(unknown_v["ok"])
		and "# futurething 1 2 3" in str(unknown_v["repaired_text"]),
		"unknown directive kept verbatim (forward compat)")

	# --- checksum sidecar ---
	var sidecar := make_sidecar(good, "save.txt", 1766000000)
	var verify := verify_sidecar(good, sidecar)
	check.call(bool(verify["ok"]) and str(verify["code"]) == "ok",
		"sidecar roundtrip verifies")
	check.call(str(verify_sidecar(good + "2 30 0 5\n",
		sidecar)["code"]) == "size_mismatch",
		"sidecar catches appended edit")
	var tampered := good.replace("seed=12345", "seed=12346")
	check.call(str(verify_sidecar(tampered, sidecar)["code"])
		== "hash_mismatch", "sidecar catches same-size tamper")
	check.call(str(verify_sidecar(good, "")["code"]) == "missing",
		"missing sidecar named")
	check.call(str(verify_sidecar(good, sidecar,
		"other.txt")["code"]) == "name_mismatch",
		"sidecar name mismatch named")
	check.call(not parse_sidecar("algo=md5\n")["ok"],
		"malformed sidecar rejected")

	# --- recovery planning ---
	var plan_ok := recovery_plan(v)
	check.call(str(plan_ok["action"]) == "use_primary"
		and not bool(plan_ok["requires_user_confirm"]),
		"clean primary loads directly")
	var clamp_only := validate_save_text(
		"# argutus-voxel save v1 seed=1\n# vitals 99 18 0.5\n0 30 0 5\n")
	var plan_clamp := recovery_plan(clamp_only)
	check.call(str(plan_clamp["action"]) == "use_repaired"
		and not bool(plan_clamp["requires_user_confirm"]),
		"clamp-only damage repairs without confirm")
	var clean_backup := validate_save_text(good)
	clean_backup["name"] = "save.txt.bak-20261219-120000"
	clean_backup["mtime"] = 1766000000
	clean_backup["checksum_ok"] = true
	var plan_restore := recovery_plan(trunc_v, [clean_backup])
	check.call(str(plan_restore["action"]) == "restore_backup"
		and bool(plan_restore["requires_user_confirm"])
		and "quarantine" in str(plan_restore["steps"][0]),
		"dropped lines + clean backup restores, quarantines first")
	var plan_fresh := recovery_plan(binary_v)
	check.call(str(plan_fresh["action"]) == "start_fresh"
		and bool(plan_fresh["requires_user_confirm"]),
		"corrupt with no backup needs confirm to start fresh")
	var suspect := recovery_plan(v, [clean_backup],
		{"primary_checksum_ok": false})
	check.call(str(suspect["action"]) != "use_primary",
		"checksum mismatch demotes an otherwise-clean primary")

	# --- backup naming + rotation ---
	var stamp := 1766000000
	var bname := backup_name("save.txt", stamp)
	var bparsed := parse_backup_name(bname)
	check.call(bool(bparsed["ok"])
		and int(bparsed["stamp_unix"]) == stamp
		and str(bparsed["base"]) == "save.txt",
		"backup name roundtrips: %s" % bname)
	check.call(bool(parse_backup_name("save.txt.bak-v1")["legacy"]),
		"legacy .bak-v1 recognized")
	check.call(not parse_backup_name("save.txt.bak-nope")["ok"],
		"garbage backup name rejected")
	check.call(bool(should_backup(0, stamp, true)["backup"]),
		"first backup due")
	check.call(not bool(should_backup(stamp, stamp + 60, true)["backup"]),
		"recent backup not redone")
	check.call(not bool(should_backup(0, stamp, false)["backup"]),
		"clean world needs no backup")
	var existing: Array = [
		{"name": "save.txt.bak-v1", "mtime": stamp - 86400 * 90,
			"size": 100},
		{"name": "notes.txt", "mtime": stamp - 86400 * 90, "size": 10},
		{"name": backup_name("save.txt", stamp - 86400 * 60),
			"mtime": stamp - 86400 * 60, "size": 100, "pinned": true},
	]
	for d in range(0, 40):
		existing.append({"name": backup_name("save.txt",
			stamp - d * 86400), "mtime": stamp - d * 86400,
			"size": 100, "checksum_ok": d == 3})
	var rotation := rotation_plan(existing, stamp)
	var keep: Array = rotation["keep"]
	var delete: Array = rotation["delete"]
	check.call(keep.has(backup_name("save.txt", stamp)),
		"rotation keeps newest")
	check.call(keep.has("save.txt.bak-v1") and keep.has("notes.txt"),
		"rotation never touches legacy/unrecognized")
	check.call(delete.size() > 0
		and not delete.has(backup_name("save.txt", stamp - 86400 * 60)),
		"rotation deletes old, keeps pinned")
	check.call(keep.size() + delete.size() == existing.size(),
		"rotation accounts for every entry")
	var capped := rotation_plan(existing, stamp,
		{"max_total_bytes": 800})
	check.call(capped["keep"].has(backup_name("save.txt", stamp))
		and capped["delete"].size() > delete.size(),
		"size cap evicts more but protects newest")

	# --- crash log ---
	var crash := format_crash_log({
		"time_iso": "2026-12-19T15:13:05", "version": "0.23.17",
		"os": "macOS", "world": "world-1", "seed": 12345,
		"error": "mesh pump exploded for nsec1qqqqqqqqqqqqqqqqqq",
		"context": {"chunks": 42, "relay_token": "sekrit",
			"edits": 20000},
		"last_actions": ["joined", "placed block", "opened chest"],
		"stack": ["main.gd:123 _process", "main.gd:456 pump"]})
	check.call("nsec1<redacted>" in crash and "sekrit" not in crash
		and "relay_token=<redacted>" in crash,
		"crash log redacts secrets")
	check.call("-1 opened chest" in crash and "[stack]" in crash,
		"crash log has actions + stack")
	var header := parse_crash_log_header(crash)
	check.call(str(header.get("version", "")) == "0.23.17"
		and str(header.get("world", "")) == "world-1",
		"crash header parses back")
	var cname := crash_log_name(stamp)
	check.call(bool(parse_crash_log_name(cname)["ok"])
		and int(parse_crash_log_name(cname)["stamp_unix"]) == stamp,
		"crash log name roundtrips")
	var crash_existing: Array = [{"name": "keepme.txt",
		"mtime": stamp - 86400 * 90, "size": 10}]
	for d in range(0, 15):
		crash_existing.append({"name": crash_log_name(stamp - d * 86400),
			"mtime": stamp - d * 86400, "size": 100})
	var crash_rotation := crash_rotation_plan(crash_existing, stamp)
	check.call(crash_rotation["keep"].has(cname)
		and crash_rotation["keep"].has("keepme.txt")
		and crash_rotation["delete"].size() == 5,
		"crash rotation keeps newest 10 + unrecognized: %s"
		% str(crash_rotation))

	# --- perf tracker ---
	var tracker: RefCounted = (load(
		"res://scripts/stability_systems.gd") as GDScript).new()
	for i in 100:
		tracker.record_frame(10.0, {"mesh": 1.0, "mobs": 2.0})
	tracker.record_frame(40.0, {"mesh": 30.0, "mobs": 2.0})
	tracker.record_frame(NAN, {})
	var perf: Dictionary = tracker.stats()
	check.call(int(perf["frames"]) == 101
		and int(perf["invalid_samples"]) == 1,
		"perf ring counts frames, rejects NaN")
	check.call(absf(float(perf["p95_ms"]) - 10.0) < 0.001
		and absf(float(perf["worst_ms"]) - 40.0) < 0.001
		and int(perf["hitches"]) == 1,
		"perf p95/worst/hitch counts")
	check.call(str(perf["worst_frame"]["culprit"]) == "mesh"
		and int(perf["culprit_counts"].get("mesh", 0)) == 1,
		"hitch culprit is the fat section")
	check.call(absf(float(perf["sections"]["mesh"]["max_ms"]) - 30.0)
		< 0.001, "section max tracked")
	check.call("culprit=mesh" in format_perf_report(perf),
		"perf report names culprit")
	var culprit := hitch_culprit({"mesh": 1.0}, 40.0)
	check.call(str(culprit["section"]) == "render/other",
		"unattributed frame blames render/other")
	check.call(absf(percentile([1.0, 2.0, 3.0, 4.0], 0.95) - 4.0) < 0.001
		and absf(percentile([1.0, 2.0, 3.0, 4.0], 0.50) - 2.0) < 0.001,
		"nearest-rank percentiles")
	var timed: RefCounted = (load(
		"res://scripts/stability_systems.gd") as GDScript).new()
	timed.set_budget("mesh", 0.5)
	timed.begin_frame(1000000)
	timed.mark("mesh", 1002000)
	timed.mark("mobs", 1003000)
	var timed_frame: Dictionary = timed.end_frame(1004000)
	check.call(absf(float(timed_frame["frame_ms"]) - 4.0) < 0.001
		and absf(float(timed_frame["sections"]["mesh"]) - 2.0) < 0.001
		and absf(float(timed_frame["sections"]["render/other"]) - 1.0)
			< 0.001,
		"mark/end_frame section timing + remainder")
	check.call(str(timed.stats()["verdict"]) == "fail",
		"section budget violation fails verdict")

	# --- multiplayer soak ---
	var scenario := {"name": "village-8p", "seed": 7,
		"duration_s": 3600, "clients": 8, "tick_rate": 20,
		"actions": [
			{"at_s": 0, "client": 0, "kind": "join"},
			{"at_s": 1, "client": 1, "kind": "join"},
			{"at_s": 5, "client": 0, "kind": "edit", "x": 1,
				"y": 30, "z": 1, "block": 5, "times": 100,
				"every_s": 10},
			{"at_s": 6, "client": 1, "kind": "move", "times": 50,
				"every_s": 20},
			{"at_s": 1800, "client": 1, "kind": "leave"},
			{"at_s": 1860, "client": 1, "kind": "reconnect"},
			{"at_s": 3500, "client": 0, "kind": "save"},
		]}
	var soak_v := validate_soak_scenario(scenario)
	check.call(bool(soak_v["ok"])
		and int(soak_v["expanded_actions"]) == 155,
		"soak scenario validates + expands: %s" % str(soak_v["issues"]))
	var timeline: Array = expand_soak_scenario(scenario)["timeline"]
	var sorted_ok := true
	for i in range(1, timeline.size()):
		if float(timeline[i]["at_s"]) < float(timeline[i - 1]["at_s"]):
			sorted_ok = false
	check.call(sorted_ok, "soak timeline sorted")
	var bad_soak := validate_soak_scenario({"name": "bad",
		"duration_s": 10, "clients": 0, "tick_rate": 20,
		"actions": [{"at_s": 0, "client": 0, "kind": "edit",
			"y": 999, "block": 9999}]})
	check.call(not bool(bad_soak["ok"]),
		"bad soak scenario rejected")
	var samples: Array = []
	for i in 100:
		samples.append({"t_s": i * 36, "clients": 8,
			"tick_ms": 10.0, "bytes_in": 1000, "bytes_out": 2000,
			"edits_applied": 10, "edits_rejected": 0,
			"disconnects": 0, "errors": 0})
	var metrics := soak_metrics(samples)
	check.call(str(metrics["verdict"]) == "pass"
		and int(metrics["peak_clients"]) == 8
		and absf(float(metrics["tick_p95_ms"]) - 10.0) < 0.001
		and absf(float(metrics["edit_accept_rate"]) - 1.0) < 0.001,
		"soak metrics pass on healthy samples")
	samples.append({"t_s": 3600, "clients": 7, "tick_ms": 900.0,
		"edits_applied": 0, "edits_rejected": 50,
		"disconnects": 1, "errors": 3})
	var bad_metrics := soak_metrics(samples)
	check.call(str(bad_metrics["verdict"]) == "fail"
		and bad_metrics["failures"].size() >= 3
		and "FAILURE" in format_soak_report(bad_metrics),
		"soak metrics fail loudly: %s" % str(bad_metrics["failures"]))

	# --- stability pass: save-corruption fuzz (deterministic) ---
	# Invariants for ANY mutation: verdict is a known value, and
	# repaired_text (when non-empty) re-validates clean -- salvage
	# output must never need a second salvage pass.
	# Array counters: GDScript lambdas capture ints by value.
	var fuzz := [0, 0] # [cases, invariant violations]
	var fuzz_check := func(mutated: String) -> void:
		fuzz[0] += 1
		var mv := validate_save_text(mutated)
		if str(mv["verdict"]) not in ["ok", "recoverable",
				"corrupt", "empty"]:
			fuzz[1] += 1
			return
		var repaired := str(mv["repaired_text"])
		if repaired != "":
			var rv := validate_save_text(repaired)
			if not bool(rv["ok"]):
				fuzz[1] += 1
	# Truncation at every 7th byte (torn writes).
	for cut in range(0, good.length(), 7):
		fuzz_check.call(good.substr(0, cut))
	# Seeded single-char flips (bitflip-ish corruption).
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261219
	var flip_chars := "0123456789abcdefxyz#=.,- \n\t"
	for i in 300:
		var pos := rng.randi_range(0, good.length() - 1)
		var ch := flip_chars[rng.randi_range(0, flip_chars.length() - 1)]
		fuzz_check.call(good.substr(0, pos) + ch
			+ good.substr(pos + 1))
	# Seeded line drops / duplications / shuffles of tail lines.
	var good_lines := good.split("\n")
	for i in 60:
		var lines := good_lines.duplicate()
		match i % 3:
			0:
				lines.remove_at(rng.randi_range(0, lines.size() - 1))
			1:
				lines.insert(rng.randi_range(0, lines.size() - 1),
					lines[rng.randi_range(0, lines.size() - 1)])
			2:
				var a := rng.randi_range(0, lines.size() - 1)
				var b := rng.randi_range(0, lines.size() - 1)
				var tmp: String = lines[a]
				lines[a] = lines[b]
				lines[b] = tmp
		fuzz_check.call("\n".join(lines))
	check.call(int(fuzz[1]) == 0 and int(fuzz[0]) > 400,
		"save fuzz: %d cases, %d invariant violations"
		% [int(fuzz[0]), int(fuzz[1])])
	# Salvage keeps the world when one directive is torn.
	var torn_claims := validate_save_text(good.replace(
		"\"radius\": 16", "\"radius\": "))
	check.call(str(torn_claims["verdict"]) == "recoverable"
		and int(torn_claims["dropped_lines"]) == 1
		and "0 30 0 5" in str(torn_claims["repaired_text"])
		and "# claims" not in str(torn_claims["repaired_text"]),
		"torn # claims dropped, edits salvaged")
	var bad_armor := validate_save_text(
		"# argutus-voxel save v1 seed=1\n# armor chest 99999999 5\n"
		+ "0 30 0 5\n")
	check.call(int(bad_armor["dropped_lines"]) == 1,
		"out-of-range # armor dropped")

	# --- stability pass: bad sidecars ---
	var hex_at := sidecar.find("sha256=") + 7
	var flipped_hex := sidecar.substr(0, hex_at) \
		+ ("0" if sidecar[hex_at] != "0" else "1") \
		+ sidecar.substr(hex_at + 1)
	check.call(str(verify_sidecar(good, flipped_hex)["code"])
		== "hash_mismatch", "sidecar hex flip caught")
	check.call(str(verify_sidecar(good,
		sidecar.substr(0, sidecar.length() / 2))["code"])
		== "malformed", "truncated sidecar malformed")
	check.call(str(verify_sidecar(good, sidecar.replace(
		"argutara-checksum v1", "argutara-checksum v2"))["code"])
		== "malformed", "future sidecar version malformed")
	check.call(str(verify_sidecar(good, sidecar.replace(
		"bytes=", "bytes=-"))["code"]) == "malformed",
		"negative sidecar bytes malformed")
	check.call(str(verify_sidecar(good, sidecar.replace(
		"lines=", "lines=9"))["code"]) == "size_mismatch",
		"sidecar line-count lie caught")
	check.call(bool(verify_sidecar(good,
		sidecar.replace("\n", "\r\n"))["ok"]),
		"CRLF sidecar still verifies")

	# --- stability pass: salvage choices ---
	var recoverable_backup := validate_save_text(good + "12 30")
	recoverable_backup["name"] = "save.txt.bak-20261219-110000"
	recoverable_backup["mtime"] = stamp - 3600
	var plan_salvage := recovery_plan(binary_v, [recoverable_backup])
	check.call(str(plan_salvage["action"]) == "restore_backup"
		and str(plan_salvage["source"])
			== "save.txt.bak-20261219-110000",
		"corrupt primary salvages recoverable backup")
	var failed_sum_backup := validate_save_text(good)
	failed_sum_backup["name"] = "save.txt.bak-20261219-100000"
	failed_sum_backup["mtime"] = stamp - 7200
	failed_sum_backup["checksum_ok"] = false
	var plan_distrust := recovery_plan(trunc_v, [failed_sum_backup])
	check.call(str(plan_distrust["action"]) == "use_repaired",
		"checksum-failed backup does not beat lossy repair")

	# --- stability pass: crash-log redaction + main.gd aliases ---
	var crash2 := format_crash_log({
		"version": "0.23.19", "reason": "save validation: token=abc123",
		"unix": stamp, "seed": 7, "pos": "(1, 2, 3)",
		"mode": "single", "dimension": "overworld",
		"context": {"api_key": "sekrit2", "note": "password: hunter2",
			"author": "tyler"},
		"last_actions": ["chat: Bearer abc.def.ghi",
			"key NSEC1QQQQQQQQQQQQQQQQQQ pasted"],
		"stack": ["auth failed authorization=zzz"]})
	check.call("error=save validation: token=<redacted>" in crash2
		and "unknown error" not in crash2,
		"crash reason alias recorded + redacted: %s" % crash2)
	check.call("time_iso=20" in crash2 and "mode=single" in crash2
		and "dimension=overworld" in crash2,
		"crash unix/mode/dimension aliases recorded")
	check.call("sekrit2" not in crash2 and "hunter2" not in crash2
		and "abc.def.ghi" not in crash2 and "zzz" not in crash2
		and "NSEC1Q" not in crash2 and "author=tyler" in crash2,
		"crash redaction: api_key/password/bearer/auth/nsec-case")

	# --- stability pass: perf budget violations (live names) ---
	var live_perf: RefCounted = (load(
		"res://scripts/stability_systems.gd") as GDScript).new()
	for i in 100:
		live_perf.record_frame(30.0,
			{"mesh_pump": 9.0, "stream_gen": 6.0, "mobs": 2.0})
	var live_stats: Dictionary = live_perf.stats()
	check.call(str(live_stats["verdict"]) == "fail"
		and live_stats["budget_violations"].size() >= 3,
		"sustained 30ms frames violate frame+section budgets: %s"
		% str(live_stats["budget_violations"]))
	check.call("VIOLATION" in format_perf_report(live_stats)
		and "mesh_pump" in format_perf_report(live_stats),
		"perf report names live section violations")
	var calm_perf: RefCounted = (load(
		"res://scripts/stability_systems.gd") as GDScript).new()
	for i in 100:
		calm_perf.record_frame(10.0, {"mesh_pump": 1.0, "mobs": 2.0})
	check.call(str(calm_perf.stats()["verdict"]) == "ok",
		"within-budget frames pass perf verdict")

	# --- stability pass: soak validation edges ---
	var edit_first := validate_soak_scenario({"name": "x",
		"duration_s": 600, "clients": 2, "tick_rate": 20,
		"actions": [
			{"at_s": 0, "client": 0, "kind": "edit", "x": 0,
				"y": 30, "z": 0, "block": 5},
			{"at_s": 1, "client": 0, "kind": "join"},
			{"at_s": 2, "client": 0, "kind": "join"},
			{"at_s": NAN, "client": 1, "kind": "join"},
			{"at_s": 500, "client": 0, "kind": "save"}]})
	var soak_codes: Array = []
	for issue in edit_first["issues"]:
		soak_codes.append(str(issue["code"]))
	check.call(not bool(edit_first["ok"])
		and "action_before_join" in soak_codes
		and "double_join" in soak_codes
		and "action_out_of_window" in soak_codes,
		"soak catches edit-before-join/double-join/NaN time: %s"
		% str(soak_codes))
	var flood := validate_soak_scenario({"name": "flood",
		"duration_s": 60, "clients": 1, "tick_rate": 20,
		"actions": [
			{"at_s": 0, "client": 0, "kind": "join"},
			{"at_s": 1, "client": 0, "kind": "chat",
				"times": 100000, "every_s": 0.001},
			{"at_s": 59, "client": 0, "kind": "save"}]})
	check.call(not bool(flood["ok"]),
		"soak flood scenario rejected")

	# --- recovery UI text (pure, from recovery_plan output) ---
	var ui_ok := recovery_ui_text(plan_ok, v)
	check.call(not bool(ui_ok["show_dialog"])
		and str(ui_ok["severity"]) == "ok"
		and ui_ok["buttons"].size() == 1
		and str(ui_ok["default_button_id"]) == "recommended"
		and str(ui_ok["title"]) != "" and str(ui_ok["body"]) != "",
		"healthy save needs no recovery dialog")
	check.call(str(ui_ok["title"]) in format_recovery_ui_text(ui_ok)
		and "Load world" in format_recovery_ui_text(ui_ok),
		"recovery UI text renders title + buttons")
	var ui_clamp := recovery_ui_text(plan_clamp, clamp_only)
	check.call(not bool(ui_clamp["show_dialog"])
		and "adjusted to valid values" in str(ui_clamp["body"]),
		"clamp-only repair is informational, no dialog")
	check.call(bool(recovery_ui_text(plan_clamp, clamp_only,
		{"force_dialog": true})["show_dialog"]),
		"force_dialog shows even a no-confirm repair")
	var ui_restore := recovery_ui_text(plan_restore, trunc_v)
	var restore_buttons: Array = ui_restore["buttons"]
	var source_buttons := 0
	var has_cancel := false
	for b in restore_buttons:
		if str(b["source"]) == "save.txt.bak-20261219-120000":
			source_buttons += 1
		if str(b["id"]) == "cancel":
			has_cancel = true
	check.call(bool(ui_restore["show_dialog"])
		and bool(ui_restore["requires_user_confirm"])
		and str(ui_restore["default_button_id"]) == "recommended"
		and has_cancel and source_buttons == 1
		and "save.txt.bak-20261219-120000" in str(ui_restore["body"])
		and "not deleted" in str(ui_restore["body"])
		and "unreadable line(s) would be dropped"
			in str(ui_restore["body"]),
		"restore dialog: confirm, cancel, deduped source, "
		+ "quarantine assurance: %s" % str(ui_restore["body"]))
	var ui_fresh := recovery_ui_text(plan_fresh, binary_v)
	check.call(bool(ui_fresh["buttons"][0]["destructive"])
		and str(ui_fresh["severity"]) == "danger"
		and str(ui_fresh["default_button_id"]) == "cancel"
		and "not deleted" in str(ui_fresh["body"]),
		"start-fresh is destructive with Cancel as default")
	var ui_unknown := recovery_ui_text({"action": "explode",
		"steps": ["do the thing"]})
	check.call(bool(ui_unknown["show_dialog"])
		and ui_unknown["buttons"].size() == 1
		and str(ui_unknown["buttons"][0]["action"]) == "cancel"
		and str(ui_unknown["default_button_id"]) == "cancel"
		and bool(ui_unknown["requires_user_confirm"]),
		"unknown plan action yields cancel-only safe dialog")
	var many_alts := recovery_ui_text({"action": "restore_backup",
		"source": "a.bak", "requires_user_confirm": true,
		"steps": ["quarantine"],
		"alternatives": [
			{"action": "restore_backup", "source": "a.bak",
				"score": 9, "verdict": "ok"},
			{"action": "restore_backup", "source": "b.bak",
				"score": 8, "verdict": "ok"},
			{"action": "restore_backup", "source": "c.bak",
				"score": 7, "verdict": "recoverable"},
			{"action": "restore_backup", "source": "d.bak",
				"score": 6, "verdict": "recoverable"},
			{"action": "nonsense", "source": "e.bak"}]},
		{}, {"max_alternatives": 2})
	check.call(int(many_alts["alternative_count"]) == 2
		and int(many_alts["alternatives_total"]) == 3
		and int(many_alts["alternatives_hidden"]) == 1
		and many_alts["buttons"].size() == 4,
		"alternatives deduped, filtered, capped: %s"
		% str(many_alts["buttons"]))
	var ui_evil := recovery_ui_text({"action": "restore_backup",
		"source": "evil\nname nsec1qqqqqqqqqqqqqqqqqq",
		"requires_user_confirm": true, "steps": ["line1\nline2"]})
	check.call("\n" not in str(ui_evil["buttons"][0]["label"])
		and "nsec1q" not in str(ui_evil["body"])
		and "nsec1<redacted>" in str(ui_evil["body"]),
		"recovery UI sanitizes names and redacts secrets")

	# --- crash/backup seq picker + rotation usage helpers ---
	var pick0 := next_crash_log_name([], stamp)
	check.call(int(pick0["seq"]) == 1
		and str(pick0["name"]) == cname
		and int(pick0["collisions"]) == 0,
		"first crash log this second takes seq 1")
	var pick2 := next_crash_log_name([cname], stamp)
	check.call(int(pick2["seq"]) == 2
		and str(pick2["name"]) == crash_log_name(stamp, 2),
		"same-second crash does not overwrite seq 1")
	var pick_gap := next_crash_log_name([cname,
		crash_log_name(stamp, 3), "keepme.txt",
		{"name": crash_log_name(stamp - 86400)}], stamp)
	check.call(int(pick_gap["seq"]) == 2
		and bool(pick_gap["reused_gap"])
		and int(pick_gap["collisions"]) == 2,
		"seq picker fills gaps, ignores other stamps/junk")
	var pick_bak := next_backup_name([backup_name("save.txt", stamp),
		backup_name("save.txt", stamp, 2),
		backup_name("other.txt", stamp)], "save.txt", stamp)
	check.call(int(pick_bak["seq"]) == 3
		and str(pick_bak["name"])
			== backup_name("save.txt", stamp, 3),
		"backup seq picker skips taken seqs for that base only")
	var rot_summary := rotation_usage_summary(rotation, existing)
	check.call(int(rot_summary["keep_count"]) == keep.size()
		and int(rot_summary["delete_count"]) == delete.size()
		and int(rot_summary["delete_bytes"]) == delete.size() * 100
		and int(rot_summary["unknown_size_count"]) == 0
		and bool(rot_summary["requires_user_confirm"])
		and "Nothing is removed" in str(rot_summary["summary_text"]),
		"rotation summary counts/bytes/confirm: %s"
		% str(rot_summary["summary_text"]))
	var rot_text := format_rotation_plan_text(rotation, existing,
		"Backup rotation")
	var lists_every_delete := "Proposed removal" in rot_text
	for name_v in delete:
		lists_every_delete = lists_every_delete \
			and str(name_v) in rot_text
	check.call(lists_every_delete,
		"rotation text names every proposed removal per file")
	var empty_summary := rotation_usage_summary(
		{"keep": ["x"], "delete": [], "reasons": {}})
	check.call(not bool(empty_summary["requires_user_confirm"])
		and int(empty_summary["unknown_size_count"]) == 1
		and "removing nothing" in str(empty_summary["summary_text"]),
		"empty rotation needs no confirm; unknown sizes counted")
	var write_plan := crash_log_write_plan(crash_existing, stamp,
		stamp, {"new_size": 100})
	check.call(str(write_plan["name"]) == crash_log_name(stamp, 2)
		and write_plan["rotation"]["keep"].has(
			str(write_plan["name"]))
		and int(write_plan["rotation_summary"]["delete_count"])
			== write_plan["rotation"]["delete"].size()
		and bool(write_plan["requires_user_confirm"]),
		"crash write plan: free name kept, rotation proposed")
	var write_fresh := crash_log_write_plan([], stamp, stamp)
	check.call(int(write_fresh["seq"]) == 1
		and not bool(write_fresh["requires_user_confirm"])
		and write_fresh["rotation"]["delete"].is_empty(),
		"first crash log proposes no rotation removal")

	return failures
