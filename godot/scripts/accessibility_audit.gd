class_name AccessibilityAudit
extends RefCounted

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_DOMAIN := "argutara-accessibility-audit"
const FED_TOPIC := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192

const MIN_FONT_SCALE := 0.8
const MAX_FONT_SCALE := 1.6
const DEFAULT_FONT_SCALE := 1.0
const MIN_BG_OPACITY := 0.0
const MAX_BG_OPACITY := 1.0
const DEFAULT_BG_OPACITY := 0.72
const MIN_SUBTITLE_DURATION := 0.5
const MAX_SUBTITLE_DURATION := 30.0
const DEFAULT_SUBTITLE_DURATION := 3.5

const VALID_CUE_CLASSES := ["speech", "ambient", "alert", "combat", "ui", "music"]
const VALID_PALETTES := ["default", "deuteranopia", "protanopia", "tritanopia", "high_contrast"]
const VALID_PRESETS := ["kbm_standard", "kbm_left_handed", "controller_standard", "controller_one_hand", "touch_minimal"]

var node_id: String = DEFAULT_NODE_ID
var instance_id: String = "default"
var actor_npub: String = ""
var seq: int = 0
var prev_event_id: String = ""
var director_auto_run: bool = false

var palettes: Dictionary = {}
var remap_presets: Dictionary = {}
var settings: Dictionary = {}
var active_subtitles: Array = []
var applied_ids: Array = []
var applied_id_set: Dictionary = {}
var last_lww: Dictionary = {}
var updated_ts: int = 0
var updated_node_id: String = DEFAULT_NODE_ID
var updated_id: String = ""


func _init(p_node_id: String = DEFAULT_NODE_ID, p_instance_id: String = "default", p_actor_npub: String = "") -> void:
	node_id = p_node_id if not p_node_id.is_empty() else DEFAULT_NODE_ID
	instance_id = p_instance_id if not p_instance_id.is_empty() else "default"
	actor_npub = p_actor_npub
	updated_node_id = node_id
	_init_palettes()
	_init_remap_presets()
	_init_default_settings()


func _init_palettes() -> void:
	palettes = {
		"default": {
			"bg": "#151821",
			"surface": "#222736",
			"text": "#F2F4F8",
			"muted": "#B6C0D2",
			"accent": "#5CA4EA",
			"positive": "#49B675",
			"warning": "#E8B931",
			"danger": "#E05A5A",
			"subtitle_bg": "#0F1218",
			"subtitle_text": "#FFFFFF",
		},
		"deuteranopia": {
			"bg": "#12161F",
			"surface": "#1F2636",
			"text": "#F4F6FA",
			"muted": "#B9C4D8",
			"accent": "#56B4E9",
			"positive": "#0072B2",
			"warning": "#E69F00",
			"danger": "#D55E00",
			"subtitle_bg": "#0D1017",
			"subtitle_text": "#FFFFFF",
		},
		"protanopia": {
			"bg": "#14161D",
			"surface": "#222733",
			"text": "#F5F6FA",
			"muted": "#BCC4D4",
			"accent": "#4DA3FF",
			"positive": "#009E73",
			"warning": "#F0E442",
			"danger": "#CC79A7",
			"subtitle_bg": "#0E1016",
			"subtitle_text": "#FFFFFF",
		},
		"tritanopia": {
			"bg": "#15161B",
			"surface": "#23262E",
			"text": "#F4F5F7",
			"muted": "#C2C6CE",
			"accent": "#FF6B6B",
			"positive": "#2EC4B6",
			"warning": "#FF9F1C",
			"danger": "#E63946",
			"subtitle_bg": "#0E1014",
			"subtitle_text": "#FFFFFF",
		},
		"high_contrast": {
			"bg": "#000000",
			"surface": "#141414",
			"text": "#FFFFFF",
			"muted": "#E5E5E5",
			"accent": "#00E5FF",
			"positive": "#00FF85",
			"warning": "#FFE600",
			"danger": "#FF4D4D",
			"subtitle_bg": "#000000",
			"subtitle_text": "#FFFFFF",
		},
	}


func _init_remap_presets() -> void:
	remap_presets = {
		"kbm_standard": {
			"device": "kbm",
			"bindings": {
				"move_forward": "W",
				"move_back": "S",
				"move_left": "A",
				"move_right": "D",
				"jump": "Space",
				"sprint": "Shift",
				"interact": "E",
				"drop": "G",
				"cast": "Q",
				"inventory": "Tab",
				"pause": "Escape",
				"subtitle_toggle": "C",
			},
		},
		"kbm_left_handed": {
			"device": "kbm",
			"bindings": {
				"move_forward": "I",
				"move_back": "K",
				"move_left": "J",
				"move_right": "L",
				"jump": "Space",
				"sprint": "RightShift",
				"interact": "O",
				"drop": "P",
				"cast": "U",
				"inventory": "B",
				"pause": "Escape",
				"subtitle_toggle": "H",
			},
		},
		"controller_standard": {
			"device": "controller",
			"bindings": {
				"move_forward": "LS_Up",
				"move_back": "LS_Down",
				"move_left": "LS_Left",
				"move_right": "LS_Right",
				"jump": "A_Cross",
				"sprint": "L3",
				"interact": "X_Square",
				"drop": "DPad_Down",
				"cast": "LB_L1",
				"inventory": "Y_Triangle",
				"pause": "Start_Options",
				"subtitle_toggle": "DPad_Up",
			},
		},
		"controller_one_hand": {
			"device": "controller",
			"bindings": {
				"move_forward": "LS_Up",
				"move_back": "LS_Down",
				"move_left": "LS_Left",
				"move_right": "LS_Right",
				"jump": "LB_L1",
				"sprint": "L3",
				"interact": "LT_L2",
				"drop": "DPad_Down",
				"cast": "DPad_Right",
				"inventory": "DPad_Left",
				"pause": "Select_Share",
				"subtitle_toggle": "DPad_Up",
			},
		},
		"touch_minimal": {
			"device": "touch",
			"bindings": {
				"move_forward": "VirtualStick_Up",
				"move_back": "VirtualStick_Down",
				"move_left": "VirtualStick_Left",
				"move_right": "VirtualStick_Right",
				"jump": "Btn_Jump",
				"sprint": "AutoToggle_Sprint",
				"interact": "Btn_Interact",
				"drop": "Btn_Drop",
				"cast": "Btn_Cast",
				"inventory": "Btn_Bag",
				"pause": "Btn_Pause",
				"subtitle_toggle": "Btn_CC",
			},
		},
	}


func _init_default_settings() -> void:
	settings = {
		"palette": "default",
		"remap_preset": "kbm_standard",
		"subtitles_enabled": true,
		"directional_cues": true,
		"font_scale": DEFAULT_FONT_SCALE,
		"bg_opacity": DEFAULT_BG_OPACITY,
		"subtitle_duration_sec": DEFAULT_SUBTITLE_DURATION,
		"reduce_motion": false,
		"screen_shake_scale": 1.0,
		"director_auto_run": false,
	}


static func _hex_channel_to_linear(value_255: int) -> float:
	var c = clampf(float(value_255) / 255.0, 0.0, 1.0)
	if c <= 0.04045:
		return c / 12.92
	return pow((c + 0.055) / 1.055, 2.4)


static func relative_luminance(hex_color: String) -> float:
	var clean = hex_color.strip_edges().trim_prefix("#")
	if clean.length() == 3:
		clean = "%s%s%s%s%s%s" % [clean[0], clean[0], clean[1], clean[1], clean[2], clean[2]]
	if clean.length() != 6:
		return -1.0
	var r_str = clean.substr(0, 2)
	var g_str = clean.substr(2, 2)
	var b_str = clean.substr(4, 2)
	if not (r_str.is_valid_hex_number() and g_str.is_valid_hex_number() and b_str.is_valid_hex_number()):
		return -1.0
	var r = _hex_channel_to_linear(("0x" + r_str).hex_to_int())
	var g = _hex_channel_to_linear(("0x" + g_str).hex_to_int())
	var b = _hex_channel_to_linear(("0x" + b_str).hex_to_int())
	return 0.2126 * r + 0.7152 * g + 0.0722 * b


static func contrast_ratio(hex_a: String, hex_b: String) -> float:
	var lum_a = relative_luminance(hex_a)
	var lum_b = relative_luminance(hex_b)
	if lum_a < 0.0 or lum_b < 0.0:
		return 0.0
	var lighter = maxf(lum_a, lum_b)
	var darker = minf(lum_a, lum_b)
	return (lighter + 0.05) / (darker + 0.05)


static func wcag_grade(ratio: float) -> String:
	if ratio >= 7.0:
		return "AAA"
	if ratio >= 4.5:
		return "AA"
	if ratio >= 3.0:
		return "AA_Large"
	return "Fail"


func get_palette(palette_id: String = "") -> Dictionary:
	var key = palette_id if not palette_id.is_empty() else String(settings.get("palette", "default"))
	if not palettes.has(key):
		return {}
	return palettes[key].duplicate(true)


func audit_palette(palette_id: String = "") -> Dictionary:
	var key = palette_id if not palette_id.is_empty() else String(settings.get("palette", "default"))
	if not palettes.has(key):
		return {"ok": false, "error": "unknown_palette"}
	var pal: Dictionary = palettes[key]
	var text_bg = contrast_ratio(String(pal["text"]), String(pal["bg"]))
	var text_surface = contrast_ratio(String(pal["text"]), String(pal["surface"]))
	var subtitle_pair = contrast_ratio(String(pal["subtitle_text"]), String(pal["subtitle_bg"]))
	var accent_bg = contrast_ratio(String(pal["accent"]), String(pal["bg"]))
	return {
		"ok": true,
		"palette_id": key,
		"ratios": {
			"text_on_bg": text_bg,
			"text_on_surface": text_surface,
			"subtitle_text_on_bg": subtitle_pair,
			"accent_on_bg": accent_bg,
		},
		"grades": {
			"text_on_bg": wcag_grade(text_bg),
			"text_on_surface": wcag_grade(text_surface),
			"subtitle_text_on_bg": wcag_grade(subtitle_pair),
			"accent_on_bg": wcag_grade(accent_bg),
		},
		"passes_aa": text_bg >= 4.5 and text_surface >= 4.5 and subtitle_pair >= 4.5,
	}


func get_remap_preset(preset_id: String = "") -> Dictionary:
	var key = preset_id if not preset_id.is_empty() else String(settings.get("remap_preset", "kbm_standard"))
	if not remap_presets.has(key):
		return {}
	return remap_presets[key].duplicate(true)


func make_subtitle_spec(
	text: String,
	speaker_tag: String = "System",
	cue_class: String = "speech",
	priority: int = 1,
	duration_sec: float = -1.0
) -> Dictionary:
	var clean_cue = cue_class if VALID_CUE_CLASSES.has(cue_class) else "speech"
	var use_duration = duration_sec if duration_sec > 0.0 else float(settings.get("subtitle_duration_sec", DEFAULT_SUBTITLE_DURATION))
	return {
		"text": text.strip_edges(),
		"speaker_tag": speaker_tag.strip_edges(),
		"cue_class": clean_cue,
		"priority": clampi(priority, 0, 5),
		"duration_sec": clampf(use_duration, MIN_SUBTITLE_DURATION, MAX_SUBTITLE_DURATION),
		"remaining_sec": clampf(use_duration, MIN_SUBTITLE_DURATION, MAX_SUBTITLE_DURATION),
		"bg_opacity": clampf(float(settings.get("bg_opacity", DEFAULT_BG_OPACITY)), MIN_BG_OPACITY, MAX_BG_OPACITY),
		"font_scale": clampf(float(settings.get("font_scale", DEFAULT_FONT_SCALE)), MIN_FONT_SCALE, MAX_FONT_SCALE),
	}


func push_subtitle(spec: Dictionary) -> Dictionary:
	var text = String(spec.get("text", "")).strip_edges()
	if text.is_empty():
		return {"ok": false, "error": "empty_subtitle"}
	var normalized = make_subtitle_spec(
		text,
		String(spec.get("speaker_tag", "System")),
		String(spec.get("cue_class", "speech")),
		int(spec.get("priority", 1)),
		float(spec.get("duration_sec", -1.0))
	)
	active_subtitles.append(normalized)
	return {"ok": true, "subtitle": normalized.duplicate(true)}


func tick_subtitles(delta_sec: float) -> Array:
	if delta_sec <= 0.0:
		return active_subtitles.duplicate(true)
	var remaining: Array = []
	for entry in active_subtitles:
		var item: Dictionary = entry
		var left = float(item.get("remaining_sec", 0.0)) - delta_sec
		if left > 0.0:
			item["remaining_sec"] = left
			remaining.append(item)
	active_subtitles = remaining
	return active_subtitles.duplicate(true)


func validate_settings(candidate: Dictionary) -> Dictionary:
	var issues: Array = []
	var pal_id = String(candidate.get("palette", settings.get("palette", "default")))
	if not VALID_PALETTES.has(pal_id):
		issues.append("invalid_palette:%s" % pal_id)
	var preset_id = String(candidate.get("remap_preset", settings.get("remap_preset", "kbm_standard")))
	if not VALID_PRESETS.has(preset_id):
		issues.append("invalid_remap_preset:%s" % preset_id)
	var fscale = float(candidate.get("font_scale", settings.get("font_scale", DEFAULT_FONT_SCALE)))
	if fscale < MIN_FONT_SCALE or fscale > MAX_FONT_SCALE:
		issues.append("font_scale_out_of_range")
	var bg_op = float(candidate.get("bg_opacity", settings.get("bg_opacity", DEFAULT_BG_OPACITY)))
	if bg_op < MIN_BG_OPACITY or bg_op > MAX_BG_OPACITY:
		issues.append("bg_opacity_out_of_range")
	var dur = float(candidate.get("subtitle_duration_sec", settings.get("subtitle_duration_sec", DEFAULT_SUBTITLE_DURATION)))
	if dur < MIN_SUBTITLE_DURATION or dur > MAX_SUBTITLE_DURATION:
		issues.append("subtitle_duration_out_of_range")
	var shake = float(candidate.get("screen_shake_scale", settings.get("screen_shake_scale", 1.0)))
	if shake < 0.0 or shake > 1.0:
		issues.append("screen_shake_scale_out_of_range")
	var pal_audit = audit_palette(pal_id) if VALID_PALETTES.has(pal_id) else {"passes_aa": false}
	if not bool(pal_audit.get("passes_aa", false)):
		issues.append("palette_contrast_below_aa")
	return {
		"ok": issues.is_empty(),
		"issues": issues,
		"palette_audit": pal_audit,
	}


func apply_settings(candidate: Dictionary, ts: int = 0) -> Dictionary:
	var check = validate_settings(candidate)
	if not bool(check.get("ok", false)):
		return check
	settings["palette"] = String(candidate.get("palette", settings["palette"]))
	settings["remap_preset"] = String(candidate.get("remap_preset", settings["remap_preset"]))
	settings["subtitles_enabled"] = bool(candidate.get("subtitles_enabled", settings["subtitles_enabled"]))
	settings["directional_cues"] = bool(candidate.get("directional_cues", settings["directional_cues"]))
	settings["font_scale"] = float(candidate.get("font_scale", settings["font_scale"]))
	settings["bg_opacity"] = float(candidate.get("bg_opacity", settings["bg_opacity"]))
	settings["subtitle_duration_sec"] = float(candidate.get("subtitle_duration_sec", settings["subtitle_duration_sec"]))
	settings["reduce_motion"] = bool(candidate.get("reduce_motion", settings["reduce_motion"]))
	settings["screen_shake_scale"] = float(candidate.get("screen_shake_scale", settings["screen_shake_scale"]))
	settings["director_auto_run"] = bool(candidate.get("director_auto_run", settings["director_auto_run"]))
	director_auto_run = bool(settings["director_auto_run"])
	seq += 1
	updated_ts = ts
	updated_node_id = node_id
	return {"ok": true, "settings": settings.duplicate(true)}


func _record_applied_id(event_id: String) -> void:
	if event_id.is_empty() or applied_id_set.has(event_id):
		return
	applied_ids.append(event_id)
	applied_id_set[event_id] = true
	while applied_ids.size() > MAX_APPLIED_IDS:
		var evicted: String = String(applied_ids.pop_front())
		applied_id_set.erase(evicted)


func _is_lww_newer(record_key: String, cand_seq: int, cand_ts: int, cand_node: String, cand_id: String) -> bool:
	if not last_lww.has(record_key):
		return true
	var cur: Dictionary = last_lww[record_key]
	var cur_seq = int(cur.get("seq", -1))
	if cand_seq != cur_seq:
		return cand_seq > cur_seq
	var cur_ts = int(cur.get("ts", -1))
	if cand_ts != cur_ts:
		return cand_ts > cur_ts
	var cur_node = String(cur.get("node_id", ""))
	if cand_node != cur_node:
		return cand_node > cur_node
	var cur_id = String(cur.get("id", ""))
	return cand_id > cur_id


func _extract_node_from_tags(tags: Array) -> String:
	for tag in tags:
		if tag is Array and tag.size() >= 2 and String(tag[0]) == "node":
			return String(tag[1])
	return ""


func _has_tag_pair(tags: Array, key: String, value: String) -> bool:
	for tag in tags:
		if tag is Array and tag.size() >= 2 and String(tag[0]) == key and String(tag[1]) == value:
			return true
	return false


func export_accessibility_event(
	event_type: String = "accessibility_profile",
	ts: int = 0,
	idempotency_key: String = "",
	event_id: String = ""
) -> Dictionary:
	var use_seq = seq if seq > 0 else 1
	if seq <= 0:
		seq = use_seq
	var use_ts = ts if ts > 0 else updated_ts
	var idem = idempotency_key if not idempotency_key.is_empty() else "%s:a11y:%d" % [node_id, use_seq]
	var eid = event_id if not event_id.is_empty() else "ev_a11y_%d_%d" % [use_seq, use_ts]
	var payload = {
		"seq": use_seq,
		"instance": instance_id,
		"ts": use_ts,
		"type": event_type,
		"prev": prev_event_id,
		"data": {
			"settings": settings.duplicate(true),
			"palette_audit": audit_palette(),
		},
	}
	var event = {
		"id": eid,
		"kind": FED_KIND,
		"created_at": use_ts,
		"tags": [
			["d", FED_DOMAIN],
			["t", FED_TOPIC],
			["node", node_id],
		],
		"idempotency-key": idem,
		"actor-npub": actor_npub,
		"content": payload,
	}
	prev_event_id = eid
	updated_id = eid
	return event


func import_accessibility_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}
	var tags: Variant = event.get("tags", [])
	if not (tags is Array):
		return {"ok": false, "error": "invalid_tags"}
	if not _has_tag_pair(tags, "d", FED_DOMAIN) or not _has_tag_pair(tags, "t", FED_TOPIC):
		return {"ok": false, "error": "missing_required_tags"}
	var remote_node = _extract_node_from_tags(tags)
	if remote_node.is_empty():
		return {"ok": false, "error": "missing_node_tag"}
	var idem = String(event.get("idempotency-key", "")).strip_edges()
	var eid = String(event.get("id", "")).strip_edges()
	var dedup_key = idem if not idem.is_empty() else eid
	if dedup_key.is_empty():
		return {"ok": false, "error": "missing_idempotency_key"}
	if applied_id_set.has(dedup_key):
		return {"ok": true, "applied": false, "reason": "duplicate"}
	var content: Variant = event.get("content", {})
	if not (content is Dictionary):
		return {"ok": false, "error": "invalid_content"}
	var data: Variant = content.get("data", {})
	if not (data is Dictionary):
		return {"ok": false, "error": "invalid_data"}
	var cand_settings: Variant = data.get("settings", {})
	if not (cand_settings is Dictionary):
		return {"ok": false, "error": "invalid_settings"}
	var cand_seq = int(content.get("seq", 0))
	var cand_ts = int(content.get("ts", 0))
	var record_key = "profile:%s" % String(event.get("actor-npub", "global"))
	if not _is_lww_newer(record_key, cand_seq, cand_ts, remote_node, eid):
		_record_applied_id(dedup_key)
		return {"ok": true, "applied": false, "reason": "stale_lww"}
	var check = validate_settings(cand_settings)
	if not bool(check.get("ok", false)):
		return {"ok": false, "error": "invalid_settings_values", "issues": check.get("issues", [])}
	settings = cand_settings.duplicate(true)
	director_auto_run = bool(settings.get("director_auto_run", false))
	updated_ts = cand_ts
	updated_node_id = remote_node
	updated_id = eid
	if cand_seq > seq:
		seq = cand_seq
	last_lww[record_key] = {
		"seq": cand_seq,
		"ts": cand_ts,
		"node_id": remote_node,
		"id": eid,
	}
	_record_applied_id(dedup_key)
	return {"ok": true, "applied": true, "palette": settings["palette"], "remap_preset": settings["remap_preset"]}


func get_ui_snapshot() -> Dictionary:
	var preset = get_remap_preset()
	return {
		"schema_version": SCHEMA_VERSION,
		"node_id": node_id,
		"instance_id": instance_id,
		"settings": settings.duplicate(true),
		"palette": get_palette(),
		"palette_audit": audit_palette(),
		"available_palettes": VALID_PALETTES.duplicate(),
		"available_presets": VALID_PRESETS.duplicate(),
		"active_preset": preset,
		"active_subtitles": active_subtitles.duplicate(true),
		"director_auto_run": director_auto_run,
		"controls": {
			"drop_key": "G",
			"cast_key": "Q",
			"kbm_supported": true,
			"controller_supported": true,
			"touch_supported": true,
			"vr_supported": true,
		},
	}


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"node_id": node_id,
		"instance_id": instance_id,
		"actor_npub": actor_npub,
		"seq": seq,
		"prev_event_id": prev_event_id,
		"director_auto_run": director_auto_run,
		"settings": settings.duplicate(true),
		"active_subtitles": active_subtitles.duplicate(true),
		"applied_ids": applied_ids.duplicate(),
		"last_lww": last_lww.duplicate(true),
		"updated_ts": updated_ts,
		"updated_node_id": updated_node_id,
		"updated_id": updated_id,
	}


func from_dict(data: Dictionary) -> void:
	node_id = String(data.get("node_id", DEFAULT_NODE_ID))
	instance_id = String(data.get("instance_id", "default"))
	actor_npub = String(data.get("actor_npub", ""))
	seq = int(data.get("seq", 0))
	prev_event_id = String(data.get("prev_event_id", ""))
	director_auto_run = bool(data.get("director_auto_run", false))
	var saved_settings: Variant = data.get("settings", {})
	if saved_settings is Dictionary and not saved_settings.is_empty():
		settings = saved_settings.duplicate(true)
	else:
		_init_default_settings()
	var saved_subs: Variant = data.get("active_subtitles", [])
	active_subtitles = saved_subs.duplicate(true) if saved_subs is Array else []
	applied_ids = []
	applied_id_set = {}
	var saved_applied: Variant = data.get("applied_ids", [])
	if saved_applied is Array:
		for item in saved_applied:
			_record_applied_id(String(item))
	var saved_lww: Variant = data.get("last_lww", {})
	last_lww = saved_lww.duplicate(true) if saved_lww is Dictionary else {}
	updated_ts = int(data.get("updated_ts", 0))
	updated_node_id = String(data.get("updated_node_id", node_id))
	updated_id = String(data.get("updated_id", ""))


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/accessibility_audit.gd")
	var mgr = _script.new("argutara", "inst_test", "npub1tester")
	if mgr.director_auto_run != false:
		errors.append("director_auto_run must default to false")
	var ratio_bw = _script.contrast_ratio("#FFFFFF", "#000000")
	if ratio_bw < 20.9:
		errors.append("contrast_ratio #FFFFFF/#000000 expected ~21.0, got %.2f" % ratio_bw)
	for pal_id in ["default", "deuteranopia", "protanopia", "tritanopia", "high_contrast"]:
		var audit = mgr.audit_palette(pal_id)
		if not bool(audit.get("passes_aa", false)):
			errors.append("palette %s failed WCAG AA audit" % pal_id)
	var kbm = mgr.get_remap_preset("kbm_standard")
	var bindings = kbm.get("bindings", {})
	if String(bindings.get("drop", "")) != "G" or String(bindings.get("cast", "")) != "Q":
		errors.append("kbm_standard must bind drop=G and cast=Q")
	for preset_id in ["kbm_standard", "kbm_left_handed", "controller_standard", "controller_one_hand", "touch_minimal"]:
		if mgr.get_remap_preset(preset_id).is_empty():
			errors.append("missing remap preset: %s" % preset_id)
	var bad_check = mgr.validate_settings({"font_scale": 2.5, "bg_opacity": -0.2})
	if bool(bad_check.get("ok", true)):
		errors.append("validate_settings should reject out-of-range values")
	var apply_res = mgr.apply_settings({
		"palette": "deuteranopia",
		"remap_preset": "controller_standard",
		"font_scale": 1.25,
		"bg_opacity": 0.85,
		"subtitle_duration_sec": 4.0,
		"reduce_motion": true,
		"screen_shake_scale": 0.25,
		"director_auto_run": false,
	}, 200)
	if not bool(apply_res.get("ok", false)):
		errors.append("apply_settings rejected valid settings")
	var sub = mgr.make_subtitle_spec("Lantern bell rings", "Watchman", "alert", 3, 2.0)
	var push_res = mgr.push_subtitle(sub)
	if not bool(push_res.get("ok", false)):
		errors.append("push_subtitle failed")
	var after_tick = mgr.tick_subtitles(2.5)
	if after_tick.size() != 0:
		errors.append("subtitle should expire after duration")
	var ev = mgr.export_accessibility_event("accessibility_profile", 201, "idem_a11y_1", "ev_a11y_1")
	if int(ev.get("kind", 0)) != 30078:
		errors.append("exported event kind must be 30078")
	var remote = _script.new("hybrid", "inst_remote", "npub1remote")
	var imp1 = remote.import_accessibility_event(ev)
	if not bool(imp1.get("applied", false)):
		errors.append("remote import_accessibility_event failed")
	var imp_dup = remote.import_accessibility_event(ev)
	if bool(imp_dup.get("applied", true)):
		errors.append("duplicate accessibility event should not re-apply")
	var snap = mgr.get_ui_snapshot()
	if String(snap.get("settings", {}).get("palette", "")) != "deuteranopia":
		errors.append("ui snapshot missing updated palette")
	var restored = _script.new()
	restored.from_dict(mgr.to_dict())
	if String(restored.settings.get("remap_preset", "")) != "controller_standard":
		errors.append("roundtrip to_dict/from_dict lost remap_preset")
	return errors
