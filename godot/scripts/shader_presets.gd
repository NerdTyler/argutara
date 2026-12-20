class_name ShaderPresets
extends RefCounted

## MIT-licensed clean-room shader preset manager for Argutara (Godot 4.8).
## Provides five dark-fantasy tiered rendering presets, a validated uniform
## catalog, strict per-tier performance budgets, hardware auto-selection,
## UI snapshots with KBM + controller parity, and Federation kind-30078 sync.
## Does not modify main.gd. Director remains OFF by default.

const DOMAIN: String = "shader-presets"
const DEFAULT_PRESET_ID: String = "balanced"
const FED_KIND: int = 30078
const FED_TAG_DOMAIN: String = "argutara-shader-presets"
const FED_TAG_TOPIC: String = "argutus-fed"
const MAX_APPLIED_IDS: int = 8192
const DIRECTOR_DEFAULT_ENABLED: bool = false

const PRESET_ORDER: Array[String] = [
	"minimal",
	"low",
	"balanced",
	"high",
	"cinematic_dark",
]

const UNIFORM_CATALOG: Dictionary = {
	"fog_density": {
		"type": "float",
		"min": 0.0,
		"max": 0.08,
		"default": 0.018,
		"category": "atmosphere",
		"cost_tier": "low",
		"description": "Exponential height fog density for twilight and mire biomes.",
	},
	"rim_light_strength": {
		"type": "float",
		"min": 0.0,
		"max": 1.5,
		"default": 0.45,
		"category": "lighting",
		"cost_tier": "low",
		"description": "Silhouette rim lighting for readable dark-fantasy shapes.",
	},
	"ember_glow_intensity": {
		"type": "float",
		"min": 0.0,
		"max": 2.0,
		"default": 0.65,
		"category": "emissive",
		"cost_tier": "low",
		"description": "Warm bounce multiplier for braziers, hearths, and forge embers.",
	},
	"shadow_cascades": {
		"type": "int",
		"min": 1,
		"max": 4,
		"default": 3,
		"category": "shadows",
		"cost_tier": "high",
		"description": "Directional shadow cascade count for distant spire and terrain depth.",
	},
	"water_caustic_strength": {
		"type": "float",
		"min": 0.0,
		"max": 1.0,
		"default": 0.35,
		"category": "water",
		"cost_tier": "medium",
		"description": "Animated refractive caustic shimmer on shallow stone beds.",
	},
	"vignette_strength": {
		"type": "float",
		"min": 0.0,
		"max": 0.6,
		"default": 0.22,
		"category": "post",
		"cost_tier": "minimal",
		"description": "Subtle corner darkening to frame lantern-lit interiors.",
	},
	"ssao_intensity": {
		"type": "float",
		"min": 0.0,
		"max": 1.2,
		"default": 0.30,
		"category": "post",
		"cost_tier": "high",
		"description": "Screen-space ambient occlusion weight for voxel crevices.",
	},
	"bloom_intensity": {
		"type": "float",
		"min": 0.0,
		"max": 0.9,
		"default": 0.18,
		"category": "post",
		"cost_tier": "medium",
		"description": "Soft highlight bloom tuned for torches and moonlight edges.",
	},
}

const PRESET_SPECS: Dictionary = {
	"minimal": {
		"id": "minimal",
		"label": "Ashveil Minimal",
		"description": "Featherweight dark-fantasy clarity for low-power and integrated GPUs.",
		"tier_rank": 0,
		"budget": {
			"target_fps": 60,
			"max_draw_calls": 400,
			"max_gpu_ms": 8.0,
			"shadow_res": 512,
			"allow_volumetrics": false,
		},
		"uniforms": {
			"fog_density": 0.008,
			"rim_light_strength": 0.20,
			"ember_glow_intensity": 0.25,
			"shadow_cascades": 1,
			"water_caustic_strength": 0.0,
			"vignette_strength": 0.08,
			"ssao_intensity": 0.0,
			"bloom_intensity": 0.0,
		},
	},
	"low": {
		"id": "low",
		"label": "Tallow Lantern",
		"description": "Crisp entry-level preset with gentle fog and warm lantern highlights.",
		"tier_rank": 1,
		"budget": {
			"target_fps": 60,
			"max_draw_calls": 800,
			"max_gpu_ms": 12.0,
			"shadow_res": 1024,
			"allow_volumetrics": false,
		},
		"uniforms": {
			"fog_density": 0.012,
			"rim_light_strength": 0.30,
			"ember_glow_intensity": 0.45,
			"shadow_cascades": 2,
			"water_caustic_strength": 0.12,
			"vignette_strength": 0.14,
			"ssao_intensity": 0.0,
			"bloom_intensity": 0.0,
		},
	},
	"balanced": {
		"id": "balanced",
		"label": "Ironhearth Balanced",
		"description": "Default Argutara visual balance of atmosphere, embers, and steady 60 FPS.",
		"tier_rank": 2,
		"budget": {
			"target_fps": 60,
			"max_draw_calls": 1500,
			"max_gpu_ms": 14.5,
			"shadow_res": 2048,
			"allow_volumetrics": false,
		},
		"uniforms": {
			"fog_density": 0.018,
			"rim_light_strength": 0.45,
			"ember_glow_intensity": 0.65,
			"shadow_cascades": 3,
			"water_caustic_strength": 0.35,
			"vignette_strength": 0.22,
			"ssao_intensity": 0.30,
			"bloom_intensity": 0.18,
		},
	},
	"high": {
		"id": "high",
		"label": "Duskspire High",
		"description": "Rich four-cascade shadows, water caustics, and measured volumetric mist.",
		"tier_rank": 3,
		"budget": {
			"target_fps": 60,
			"max_draw_calls": 2600,
			"max_gpu_ms": 15.5,
			"shadow_res": 4096,
			"allow_volumetrics": true,
		},
		"uniforms": {
			"fog_density": 0.028,
			"rim_light_strength": 0.68,
			"ember_glow_intensity": 0.95,
			"shadow_cascades": 4,
			"water_caustic_strength": 0.60,
			"vignette_strength": 0.30,
			"ssao_intensity": 0.65,
			"bloom_intensity": 0.35,
		},
	},
	"cinematic_dark": {
		"id": "cinematic_dark",
		"label": "Obsidian Vigil",
		"description": "Heavy gothic contrast, deep volumetric haze, and glowing hearths at 30 FPS.",
		"tier_rank": 4,
		"budget": {
			"target_fps": 30,
			"max_draw_calls": 4000,
			"max_gpu_ms": 28.0,
			"shadow_res": 4096,
			"allow_volumetrics": true,
		},
		"uniforms": {
			"fog_density": 0.048,
			"rim_light_strength": 0.95,
			"ember_glow_intensity": 1.35,
			"shadow_cascades": 4,
			"water_caustic_strength": 0.78,
			"vignette_strength": 0.44,
			"ssao_intensity": 0.92,
			"bloom_intensity": 0.52,
		},
	},
}

const INPUT_BINDINGS: Dictionary = {
	"open_panel": {"kbm": "F7", "controller": "View / Back + Y"},
	"next_preset": {"kbm": "PageUp / ]", "controller": "RB"},
	"prev_preset": {"kbm": "PageDown / [", "controller": "LB"},
	"adjust_uniform_up": {"kbm": "Right / +", "controller": "D-Pad Right"},
	"adjust_uniform_down": {"kbm": "Left / -", "controller": "D-Pad Left"},
	"auto_detect": {"kbm": "A", "controller": "X"},
	"reset_overrides": {"kbm": "R", "controller": "Y"},
	"confirm": {"kbm": "Enter / Space", "controller": "A / Cross"},
	"close_panel": {"kbm": "Escape", "controller": "B / Circle"},
}

var node_id: String = "node-local"
var instance_id: String = "argutara-local"
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED
var active_preset_id: String = DEFAULT_PRESET_ID
var uniform_overrides: Dictionary = {}
var last_actor_npub: String = ""
var last_reason: String = "default"
var _seq: int = 0
var _last_ts: int = 0
var _last_event_id: String = ""
var _last_lww: Dictionary = {"seq": 0, "ts": 0, "node_id": "", "id": ""}
var _applied_ids: Array[String] = []
var _applied_id_set: Dictionary = {}


func _init(p_node_id: String = "node-local", p_instance_id: String = "argutara-local") -> void:
	if not p_node_id.is_empty():
		node_id = p_node_id
	if not p_instance_id.is_empty():
		instance_id = p_instance_id
	director_enabled = DIRECTOR_DEFAULT_ENABLED
	active_preset_id = DEFAULT_PRESET_ID
	uniform_overrides = {}


func get_preset_ids() -> Array[String]:
	var out: Array[String] = []
	for pid in PRESET_ORDER:
		out.append(pid)
	return out


func get_preset(tier_id: String) -> Dictionary:
	if not PRESET_SPECS.has(tier_id):
		return {}
	return (PRESET_SPECS[tier_id] as Dictionary).duplicate(true)


func get_budget(tier_id: String = "") -> Dictionary:
	var target: String = active_preset_id if tier_id.is_empty() else tier_id
	if not PRESET_SPECS.has(target):
		return {}
	var spec: Dictionary = PRESET_SPECS[target]
	return (spec["budget"] as Dictionary).duplicate(true)


func get_uniform_catalog() -> Dictionary:
	return UNIFORM_CATALOG.duplicate(true)


func get_effective_uniforms(tier_id: String = "") -> Dictionary:
	var target: String = active_preset_id if tier_id.is_empty() else tier_id
	if not PRESET_SPECS.has(target):
		target = DEFAULT_PRESET_ID
	var spec: Dictionary = PRESET_SPECS[target]
	var base: Dictionary = (spec["uniforms"] as Dictionary).duplicate(true)
	for key in uniform_overrides.keys():
		var k: String = str(key)
		if UNIFORM_CATALOG.has(k):
			var checked: Dictionary = validate_uniform(k, uniform_overrides[key])
			if checked.get("ok", false):
				base[k] = checked["clamped"]
	return base


func validate_uniform(uniform_name: String, value: Variant) -> Dictionary:
	if not UNIFORM_CATALOG.has(uniform_name):
		return {
			"ok": false,
			"name": uniform_name,
			"error": "unknown_uniform",
			"clamped": null,
			"was_clamped": false,
		}
	var spec: Dictionary = UNIFORM_CATALOG[uniform_name]
	var expected_type: String = str(spec["type"])
	if not (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT):
		return {
			"ok": false,
			"name": uniform_name,
			"error": "invalid_type",
			"clamped": spec["default"],
			"was_clamped": false,
		}
	if expected_type == "int":
		var iv: int = int(round(float(value)))
		var min_i: int = int(spec["min"])
		var max_i: int = int(spec["max"])
		var clamped_i: int = clampi(iv, min_i, max_i)
		return {
			"ok": true,
			"name": uniform_name,
			"error": "",
			"clamped": clamped_i,
			"was_clamped": clamped_i != int(value),
		}
	var fv: float = float(value)
	if is_nan(fv) or is_inf(fv):
		return {
			"ok": false,
			"name": uniform_name,
			"error": "non_finite",
			"clamped": spec["default"],
			"was_clamped": false,
		}
	var min_f: float = float(spec["min"])
	var max_f: float = float(spec["max"])
	var clamped_f: float = clampf(fv, min_f, max_f)
	return {
		"ok": true,
		"name": uniform_name,
		"error": "",
		"clamped": snappedf(clamped_f, 0.0001),
		"was_clamped": absf(clamped_f - fv) > 0.00001,
	}


func clamp_uniforms(overrides: Dictionary, tier_id: String = "") -> Dictionary:
	var target: String = active_preset_id if tier_id.is_empty() else tier_id
	if not PRESET_SPECS.has(target):
		target = DEFAULT_PRESET_ID
	var base: Dictionary = (PRESET_SPECS[target]["uniforms"] as Dictionary).duplicate(true)
	var rejected: Array[String] = []
	var clamped_keys: Array[String] = []
	for raw_key in overrides.keys():
		var k: String = str(raw_key)
		var res: Dictionary = validate_uniform(k, overrides[raw_key])
		if not res["ok"]:
			rejected.append(k)
			continue
		base[k] = res["clamped"]
		if res["was_clamped"]:
			clamped_keys.append(k)
	return {
		"uniforms": base,
		"clamped_keys": clamped_keys,
		"rejected_keys": rejected,
	}


func validate_preset(preset: Dictionary) -> Dictionary:
	var errors: Array[String] = []
	var pid: String = str(preset.get("id", ""))
	if pid.is_empty():
		errors.append("missing_id")
	if not preset.has("budget") or typeof(preset["budget"]) != TYPE_DICTIONARY:
		errors.append("missing_budget")
	else:
		var b: Dictionary = preset["budget"]
		for req in ["target_fps", "max_draw_calls", "max_gpu_ms", "shadow_res", "allow_volumetrics"]:
			if not b.has(req):
				errors.append("missing_budget_" + req)
		if b.has("target_fps") and int(b["target_fps"]) <= 0:
			errors.append("invalid_target_fps")
		if b.has("max_draw_calls") and int(b["max_draw_calls"]) <= 0:
			errors.append("invalid_max_draw_calls")
		if b.has("max_gpu_ms") and float(b["max_gpu_ms"]) <= 0.0:
			errors.append("invalid_max_gpu_ms")
		if b.has("shadow_res") and int(b["shadow_res"]) < 256:
			errors.append("invalid_shadow_res")
	if not preset.has("uniforms") or typeof(preset["uniforms"]) != TYPE_DICTIONARY:
		errors.append("missing_uniforms")
	else:
		var u: Dictionary = preset["uniforms"]
		for uk in UNIFORM_CATALOG.keys():
			if not u.has(uk):
				errors.append("missing_uniform_" + str(uk))
			else:
				var vr: Dictionary = validate_uniform(str(uk), u[uk])
				if not vr["ok"] or vr["was_clamped"]:
					errors.append("out_of_range_uniform_" + str(uk))
	return {
		"ok": errors.is_empty(),
		"errors": errors,
	}


func auto_select_preset(hw_budget: Dictionary) -> String:
	var gpu_ms: float = float(hw_budget.get("max_gpu_ms", hw_budget.get("gpu_ms", 16.6)))
	var max_draws: int = int(hw_budget.get("max_draw_calls", hw_budget.get("draw_calls", 1600)))
	var target_fps: int = int(hw_budget.get("target_fps", 60))
	var vram_mb: int = int(hw_budget.get("vram_mb", 2048))
	var is_mobile: bool = bool(hw_budget.get("is_mobile", false))
	var supports_volumetrics: bool = bool(hw_budget.get("supports_volumetrics", vram_mb >= 4096 and not is_mobile))
	var allow_cinematic: bool = bool(hw_budget.get("allow_cinematic", false))

	if is_mobile and (vram_mb < 2048 or max_draws < 600):
		return "minimal"

	var candidates: Array[String] = ["cinematic_dark", "high", "balanced", "low", "minimal"]
	for pid in candidates:
		if pid == "cinematic_dark" and (not allow_cinematic or target_fps > 30):
			continue
		var budget: Dictionary = PRESET_SPECS[pid]["budget"]
		if bool(budget["allow_volumetrics"]) and not supports_volumetrics:
			continue
		if is_mobile and (pid == "high" or pid == "cinematic_dark"):
			continue
		if int(budget["target_fps"]) < target_fps and pid != "cinematic_dark":
			continue
		if int(budget["max_draw_calls"]) > max_draws:
			continue
		if float(budget["max_gpu_ms"]) > gpu_ms:
			continue
		if pid == "high" and vram_mb < 4096:
			continue
		if pid == "balanced" and vram_mb < 2048:
			continue
		if pid == "low" and vram_mb < 1024:
			continue
		return pid
	return "minimal"


func check_budget_compliance(metrics: Dictionary, tier_id: String = "") -> Dictionary:
	var target: String = active_preset_id if tier_id.is_empty() else tier_id
	if not PRESET_SPECS.has(target):
		return {"ok": false, "error": "unknown_preset", "violations": ["unknown_preset"]}
	var b: Dictionary = PRESET_SPECS[target]["budget"]
	var violations: Array[String] = []
	if metrics.has("fps") and float(metrics["fps"]) < float(b["target_fps"]):
		violations.append("fps_below_target")
	if metrics.has("draw_calls") and int(metrics["draw_calls"]) > int(b["max_draw_calls"]):
		violations.append("draw_calls_over_budget")
	if metrics.has("gpu_ms") and float(metrics["gpu_ms"]) > float(b["max_gpu_ms"]):
		violations.append("gpu_ms_over_budget")
	if metrics.has("shadow_res") and int(metrics["shadow_res"]) > int(b["shadow_res"]):
		violations.append("shadow_res_over_budget")
	if metrics.has("volumetrics_active") and bool(metrics["volumetrics_active"]) and not bool(b["allow_volumetrics"]):
		violations.append("volumetrics_disallowed")
	return {
		"ok": violations.is_empty(),
		"preset_id": target,
		"violations": violations,
		"budget": b.duplicate(true),
	}


func select_preset(tier_id: String, actor_npub: String = "", reason: String = "manual") -> Dictionary:
	if not PRESET_SPECS.has(tier_id):
		return {"ok": false, "error": "unknown_preset", "preset_id": active_preset_id}
	active_preset_id = tier_id
	uniform_overrides.clear()
	last_reason = reason
	if not actor_npub.is_empty():
		last_actor_npub = actor_npub
	_bump_clock()
	return {
		"ok": true,
		"preset_id": active_preset_id,
		"budget": get_budget(active_preset_id),
		"uniforms": get_effective_uniforms(active_preset_id),
	}


func set_uniform_override(uniform_name: String, value: Variant, actor_npub: String = "") -> Dictionary:
	var res: Dictionary = validate_uniform(uniform_name, value)
	if not res["ok"]:
		return res
	uniform_overrides[uniform_name] = res["clamped"]
	last_reason = "override"
	if not actor_npub.is_empty():
		last_actor_npub = actor_npub
	_bump_clock()
	return res


func clear_uniform_overrides() -> void:
	uniform_overrides.clear()
	last_reason = "reset_overrides"
	_bump_clock()


func get_ui_snapshot() -> Dictionary:
	var presets_summary: Array[Dictionary] = []
	for pid in PRESET_ORDER:
		var spec: Dictionary = PRESET_SPECS[pid]
		presets_summary.append({
			"id": pid,
			"label": spec["label"],
			"description": spec["description"],
			"active": pid == active_preset_id,
			"budget": (spec["budget"] as Dictionary).duplicate(true),
		})
	return {
		"domain": DOMAIN,
		"director_enabled": director_enabled,
		"active_preset_id": active_preset_id,
		"active_label": PRESET_SPECS[active_preset_id]["label"],
		"active_budget": get_budget(active_preset_id),
		"effective_uniforms": get_effective_uniforms(active_preset_id),
		"uniform_overrides": uniform_overrides.duplicate(true),
		"uniform_catalog": UNIFORM_CATALOG.duplicate(true),
		"presets": presets_summary,
		"input_bindings": INPUT_BINDINGS.duplicate(true),
		"last_actor_npub": last_actor_npub,
		"last_reason": last_reason,
		"seq": _seq,
	}


func export_preset_event(actor_npub: String = "", event_type: String = "preset_selected") -> Dictionary:
	var npub: String = actor_npub if not actor_npub.is_empty() else last_actor_npub
	var prev_id: String = _last_event_id
	_bump_clock()
	var idempotency_key: String = "%s:%s:%d:%d" % [node_id, DOMAIN, _seq, _last_ts]
	var event_id: String = ("evt_%s_%d_%d" % [DOMAIN, _seq, _last_ts]).sha256_text()
	_last_event_id = event_id
	var payload: Dictionary = {
		"seq": _seq,
		"instance": instance_id,
		"ts": _last_ts,
		"type": event_type,
		"prev": prev_id,
		"data": {
			"preset_id": active_preset_id,
			"uniform_overrides": uniform_overrides.duplicate(true),
			"reason": last_reason,
			"actor_npub": npub,
			"director_enabled": director_enabled,
		},
	}
	var tags: Array = [
		["d", FED_TAG_DOMAIN],
		["t", FED_TAG_TOPIC],
		["node", node_id],
		["idempotency-key", idempotency_key],
	]
	if not npub.is_empty():
		tags.append(["actor-npub", npub])
	_record_applied_id(idempotency_key)
	_last_lww = {"seq": _seq, "ts": _last_ts, "node_id": node_id, "id": event_id}
	return {
		"id": event_id,
		"kind": FED_KIND,
		"pubkey": npub,
		"created_at": _last_ts,
		"tags": tags,
		"content": JSON.stringify(payload),
	}


func import_preset_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "applied": false, "error": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	var domain_ok: bool = false
	var topic_ok: bool = false
	var ev_node: String = ""
	var idemp_key: String = ""
	var actor_npub: String = str(event.get("pubkey", ""))
	for raw_tag in tags:
		if typeof(raw_tag) != TYPE_ARRAY:
			continue
		var t: Array = raw_tag
		if t.size() < 2:
			continue
		var tk: String = str(t[0])
		var tv: String = str(t[1])
		if tk == "d" and tv == FED_TAG_DOMAIN:
			domain_ok = true
		elif tk == "t" and tv == FED_TAG_TOPIC:
			topic_ok = true
		elif tk == "node":
			ev_node = tv
		elif tk == "idempotency-key":
			idemp_key = tv
		elif tk == "actor-npub":
			actor_npub = tv
	if not domain_ok or not topic_ok:
		return {"ok": false, "applied": false, "error": "missing_required_tags"}
	if ev_node.is_empty():
		return {"ok": false, "applied": false, "error": "missing_node_tag"}
	if idemp_key.is_empty():
		return {"ok": false, "applied": false, "error": "missing_idempotency_key"}
	if _applied_id_set.has(idemp_key):
		return {"ok": true, "applied": false, "error": "duplicate_idempotency_key"}

	var parsed: Variant = event.get("content", {})
	if typeof(parsed) == TYPE_STRING:
		parsed = JSON.parse_string(str(parsed))
	if typeof(parsed) != TYPE_DICTIONARY:
		return {"ok": false, "applied": false, "error": "invalid_content_json"}
	var env: Dictionary = parsed
	for req in ["seq", "instance", "ts", "type", "prev", "data"]:
		if not env.has(req):
			return {"ok": false, "applied": false, "error": "missing_envelope_" + req}
	if typeof(env["data"]) != TYPE_DICTIONARY:
		return {"ok": false, "applied": false, "error": "invalid_data_field"}
	var ev_id: String = str(event.get("id", idemp_key))
	var candidate_lww: Dictionary = {
		"seq": int(env["seq"]),
		"ts": int(env["ts"]),
		"node_id": ev_node,
		"id": ev_id,
	}
	if not _is_lww_newer(candidate_lww, _last_lww):
		_record_applied_id(idemp_key)
		return {"ok": true, "applied": false, "error": "stale_lww"}

	var data: Dictionary = env["data"]
	var pid: String = str(data.get("preset_id", ""))
	if not PRESET_SPECS.has(pid):
		return {"ok": false, "applied": false, "error": "unknown_preset"}

	active_preset_id = pid
	uniform_overrides.clear()
	var raw_overrides: Variant = data.get("uniform_overrides", {})
	if typeof(raw_overrides) == TYPE_DICTIONARY:
		for rk in (raw_overrides as Dictionary).keys():
			var vr: Dictionary = validate_uniform(str(rk), raw_overrides[rk])
			if vr["ok"]:
				uniform_overrides[str(rk)] = vr["clamped"]
	last_reason = str(data.get("reason", "fed_sync"))
	last_actor_npub = str(data.get("actor_npub", actor_npub))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	_seq = max(_seq, int(env["seq"]))
	_last_ts = max(_last_ts, int(env["ts"]))
	_last_event_id = ev_id
	_last_lww = candidate_lww
	_record_applied_id(idemp_key)
	return {"ok": true, "applied": true, "preset_id": active_preset_id}


func to_dict() -> Dictionary:
	return {
		"domain": DOMAIN,
		"node_id": node_id,
		"instance_id": instance_id,
		"director_enabled": director_enabled,
		"active_preset_id": active_preset_id,
		"uniform_overrides": uniform_overrides.duplicate(true),
		"last_actor_npub": last_actor_npub,
		"last_reason": last_reason,
		"seq": _seq,
		"last_ts": _last_ts,
		"last_event_id": _last_event_id,
		"last_lww": _last_lww.duplicate(true),
		"applied_ids": _applied_ids.duplicate(),
	}


func from_dict(data: Dictionary) -> void:
	if data.has("node_id"):
		node_id = str(data["node_id"])
	if data.has("instance_id"):
		instance_id = str(data["instance_id"])
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	var pid: String = str(data.get("active_preset_id", DEFAULT_PRESET_ID))
	active_preset_id = pid if PRESET_SPECS.has(pid) else DEFAULT_PRESET_ID
	uniform_overrides.clear()
	if data.has("uniform_overrides") and typeof(data["uniform_overrides"]) == TYPE_DICTIONARY:
		var raw_ov: Dictionary = data["uniform_overrides"]
		for k in raw_ov.keys():
			var vr: Dictionary = validate_uniform(str(k), raw_ov[k])
			if vr["ok"]:
				uniform_overrides[str(k)] = vr["clamped"]
	last_actor_npub = str(data.get("last_actor_npub", ""))
	last_reason = str(data.get("last_reason", "loaded"))
	_seq = int(data.get("seq", 0))
	_last_ts = int(data.get("last_ts", 0))
	_last_event_id = str(data.get("last_event_id", ""))
	if data.has("last_lww") and typeof(data["last_lww"]) == TYPE_DICTIONARY:
		_last_lww = (data["last_lww"] as Dictionary).duplicate(true)
	_applied_ids.clear()
	_applied_id_set.clear()
	if data.has("applied_ids") and typeof(data["applied_ids"]) == TYPE_ARRAY:
		for raw_id in data["applied_ids"]:
			_record_applied_id(str(raw_id))


func _bump_clock() -> void:
	_seq += 1
	var now: int = int(Time.get_unix_time_from_system())
	if now <= _last_ts:
		_last_ts += 1
	else:
		_last_ts = now


func _record_applied_id(idemp_key: String) -> void:
	if _applied_id_set.has(idemp_key):
		return
	_applied_ids.append(idemp_key)
	_applied_id_set[idemp_key] = true
	while _applied_ids.size() > MAX_APPLIED_IDS:
		var oldest: String = _applied_ids.pop_front()
		_applied_id_set.erase(oldest)


func _is_lww_newer(a: Dictionary, b: Dictionary) -> bool:
	var a_seq: int = int(a.get("seq", 0))
	var b_seq: int = int(b.get("seq", 0))
	if a_seq != b_seq:
		return a_seq > b_seq
	var a_ts: int = int(a.get("ts", 0))
	var b_ts: int = int(b.get("ts", 0))
	if a_ts != b_ts:
		return a_ts > b_ts
	var a_node: String = str(a.get("node_id", ""))
	var b_node: String = str(b.get("node_id", ""))
	if a_node != b_node:
		return a_node > b_node
	return str(a.get("id", "")) > str(b.get("id", ""))


static func selftest() -> Array:
	var failures: Array = []
	var _script = load("res://scripts/shader_presets.gd")
	var inst = _script.new("node-alpha", "inst-1")

	if inst.director_enabled != false:
		failures.append("director_default_must_be_off")

	var ids = inst.get_preset_ids()
	if ids.size() != 5:
		failures.append("expected_5_presets")

	for pid in ids:
		var spec = inst.get_preset(pid)
		var v = inst.validate_preset(spec)
		if not v.get("ok", false):
			failures.append("invalid_preset_" + str(pid))

	var auto_min = inst.auto_select_preset({"max_gpu_ms": 9.0, "max_draw_calls": 450, "vram_mb": 1024, "is_mobile": true})
	if auto_min != "minimal":
		failures.append("expected_minimal_auto_select")

	var auto_bal = inst.auto_select_preset({"max_gpu_ms": 15.0, "max_draw_calls": 1800, "vram_mb": 3072, "target_fps": 60})
	if auto_bal != "balanced":
		failures.append("expected_balanced_auto_select")

	var ov = inst.set_uniform_override("fog_density", 99.0, "npub1tester")
	if not ov.get("ok", false) or not ov.get("was_clamped", false):
		failures.append("expected_fog_clamp")

	var bad_ov = inst.set_uniform_override("nonexistent", 1.0)
	if bad_ov.get("ok", false):
		failures.append("expected_unknown_uniform_reject")

	var ev = inst.export_preset_event("npub1tester", "preset_selected")
	if int(ev.get("kind", -1)) != 30078:
		failures.append("expected_fed_kind_30078")

	var peer = _script.new("node-beta", "inst-1")
	var imp = peer.import_preset_event(ev)
	if not imp.get("applied", false):
		failures.append("expected_fed_import_apply")

	var dup = peer.import_preset_event(ev)
	if dup.get("applied", false):
		failures.append("expected_idempotency_dedup")

	var snap = inst.to_dict()
	var restored = _script.new()
	restored.from_dict(snap)
	if restored.active_preset_id != inst.active_preset_id:
		failures.append("expected_roundtrip_preset_match")

	var ui = inst.get_ui_snapshot()
	if not ui.has("input_bindings"):
		failures.append("expected_ui_input_bindings")

	return failures
