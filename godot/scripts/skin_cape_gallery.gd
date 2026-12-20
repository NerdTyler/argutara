class_name SkinCapeGallery
extends RefCounted

## MIT-licensed clean-room skin and cape gallery for Argutara (Godot 4.8).
## Holds 12 original dark-fantasy cosmetic metadata/palette records (no binary
## textures), strict import validation (power-of-two/cap dimensions, max byte
## size, license allowlist, SHA-256 verification, executable payload rejection),
## per-actor_npub equip/preview/favorite state, UI snapshot with KBM + controller
## parity, and Federation kind-30078 sync. Does not modify main.gd.

const DOMAIN: String = "skin-cape-gallery"
const FED_KIND: int = 30078
const FED_TAG_DOMAIN: String = "argutara-skin-cape-gallery"
const FED_TAG_TOPIC: String = "argutus-fed"
const MAX_APPLIED_IDS: int = 8192
const DIRECTOR_DEFAULT_ENABLED: bool = false

const MIN_DIM: int = 16
const MAX_DIM: int = 512
const MAX_BYTE_SIZE: int = 262144
const ALLOWED_SLOTS: Array[String] = ["skin", "cape"]
const ALLOWED_LICENSES: Array[String] = ["MIT", "CC0", "CC-BY-4.0"]
const ALLOWED_EXTENSIONS: Array[String] = ["png", "webp", "json"]
const ALLOWED_MIME_TYPES: Array[String] = ["image/png", "image/webp", "application/json"]
const BLOCKED_EXTENSIONS: Array[String] = [
	"exe", "dll", "so", "dylib", "sh", "bash", "bat", "cmd", "ps1",
	"py", "gd", "gdc", "wasm", "apk", "jar", "msi", "bin", "elf",
]
const BLOCKED_MAGIC_HEX_PREFIXES: Array[String] = [
	"4d5a",       # MZ (PE/EXE)
	"7f454c46",   # ELF
	"2321",       # #! script shebang
	"cafebabe",   # Mach-O / Java class
	"0061736d",   # WebAssembly binary
	"504b0304",   # ZIP/APK/JAR archive
]

const INPUT_BINDINGS: Dictionary = {
	"open_gallery": {"kbm": "F8", "controller": "View / Back + X"},
	"next_item": {"kbm": "Right / D", "controller": "D-Pad Right"},
	"prev_item": {"kbm": "Left / A", "controller": "D-Pad Left"},
	"switch_slot": {"kbm": "Tab", "controller": "LB / RB"},
	"preview_item": {"kbm": "P", "controller": "Y"},
	"equip_item": {"kbm": "Enter / E", "controller": "A / Cross"},
	"toggle_favorite": {"kbm": "F", "controller": "X"},
	"rotate_preview": {"kbm": "Q / R", "controller": "Right Stick"},
	"close_gallery": {"kbm": "Escape", "controller": "B / Circle"},
}

const BUILTIN_CATALOG: Array[Dictionary] = [
	{
		"id": "skin_ironhearth_warden",
		"name": "Ironhearth Warden Tunic",
		"slot": "skin",
		"category": "guild_tunic",
		"faction": "ironhearth_compact",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 64,
		"byte_size": 4096,
		"sha256": "f9e7ca47b1e86217c58d6233ca3be4cc590062f73dea132b570c54bf1b10d86d",
		"palette": ["#2b2d34", "#5c5f66", "#8c6239", "#c78d4e"],
		"trim_style": "riveted_leather",
		"emblem": "anvil_crescent",
		"source": "builtin",
	},
	{
		"id": "skin_ashveil_pilgrim",
		"name": "Ashveil Pilgrim Vestments",
		"slot": "skin",
		"category": "guild_tunic",
		"faction": "ashveil_order",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 64,
		"byte_size": 3840,
		"sha256": "ba7a44d27a858ca3524d887e7e732b78d06bab3a8676272f14cf5ecd83d74594",
		"palette": ["#36343a", "#67616b", "#9b958e", "#d6cfc2"],
		"trim_style": "woven_hem",
		"emblem": "cinder_lantern",
		"source": "builtin",
	},
	{
		"id": "skin_briarwatch_ranger",
		"name": "Briarwatch Ranger Jerkin",
		"slot": "skin",
		"category": "guild_tunic",
		"faction": "briarwatch_keepers",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 64,
		"byte_size": 4120,
		"sha256": "49fb1ecabac20f1c5d5131b2ff5012d08c1a4491b0c70739c561ac400381dd99",
		"palette": ["#253328", "#3e5240", "#6e5840", "#b89c6f"],
		"trim_style": "laced_suede",
		"emblem": "thorn_compass",
		"source": "builtin",
	},
	{
		"id": "skin_hollow_scribe",
		"name": "Hollow Archive Scribe Coat",
		"slot": "skin",
		"category": "guild_tunic",
		"faction": "hollow_archive",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 64,
		"byte_size": 4200,
		"sha256": "ec67069b8b0485ef27ce0028aaf50645aae72c8c5cb5c900cb538d97d2d6fe1a",
		"palette": ["#1f2633", "#364154", "#8a7a5c", "#d8c8a2"],
		"trim_style": "brass_piping",
		"emblem": "quill_sigil",
		"source": "builtin",
	},
	{
		"id": "skin_saltmarsh_corsair",
		"name": "Saltmarsh Corsair Greatcoat",
		"slot": "skin",
		"category": "guild_tunic",
		"faction": "saltmarsh_syndicate",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 64,
		"byte_size": 4380,
		"sha256": "9f5a1b8f65aa720bc68ec0f967d4bab7b5b6a985c11e017d419ccb071d9cdb97",
		"palette": ["#1b2e36", "#31535c", "#6f3c2d", "#c99b52"],
		"trim_style": "tarnished_buttons",
		"emblem": "tide_hook",
		"source": "builtin",
	},
	{
		"id": "skin_cinder_alchemist",
		"name": "Cinder-Vial Alchemist Apron",
		"slot": "skin",
		"category": "guild_tunic",
		"faction": "cinder_apothecary",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 64,
		"byte_size": 4050,
		"sha256": "bf12014741567c438da1ea9b08722dc6883490433503db9a717adf2d98bc349a",
		"palette": ["#2b1f1e", "#593530", "#9c5633", "#e09f4e"],
		"trim_style": "waxed_canvas",
		"emblem": "alembic_flame",
		"source": "builtin",
	},
	{
		"id": "cape_ember_shroud",
		"name": "Ember Shroud Cloak",
		"slot": "cape",
		"category": "dark_fantasy_cloak",
		"faction": "cinder_apothecary",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 32,
		"byte_size": 2048,
		"sha256": "95809499b3246801ddd403ac1e1aac6a4d64f6b3adb9d6844a0791d42ec77347",
		"palette": ["#231819", "#4f221d", "#9e3e24", "#e3823c"],
		"trim_style": "singed_edge",
		"emblem": "spark_chevron",
		"source": "builtin",
	},
	{
		"id": "cape_ironhearth_tabard",
		"name": "Ironhearth Bastion Tabard",
		"slot": "cape",
		"category": "faction_tabard",
		"faction": "ironhearth_compact",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 32,
		"byte_size": 2200,
		"sha256": "108a5c0a48e494f80eaacb1fbd8893aace680b00c0c5a75d618a43a7adb0191e",
		"palette": ["#25272d", "#4c5059", "#a36c33", "#d9a966"],
		"trim_style": "bordered_wool",
		"emblem": "bastion_tower",
		"source": "builtin",
	},
	{
		"id": "cape_nightreed_banner",
		"name": "Nightreed Watch Banner",
		"slot": "cape",
		"category": "heraldic_banner",
		"faction": "briarwatch_keepers",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 32,
		"byte_size": 2160,
		"sha256": "41b4a0885d0358da2bb0127608b213f35f536b1040f25857908b2705f6c69c91",
		"palette": ["#162121", "#2b423c", "#6f8064", "#c5ccb2"],
		"trim_style": "split_tail",
		"emblem": "triple_reed",
		"source": "builtin",
	},
	{
		"id": "cape_sable_mantle",
		"name": "Sable Vigil Mantle",
		"slot": "cape",
		"category": "dark_fantasy_cloak",
		"faction": "ashveil_order",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 32,
		"byte_size": 1984,
		"sha256": "92292d0d3ac7e9ca4eeea60971c05a6b29706811db489b376edc3facc1390554",
		"palette": ["#141417", "#27272e", "#565661", "#9b9ba8"],
		"trim_style": "heavy_fold",
		"emblem": "crescent_eye",
		"source": "builtin",
	},
	{
		"id": "cape_ochre_pennant",
		"name": "Ochre Guild Pennant Cape",
		"slot": "cape",
		"category": "heraldic_banner",
		"faction": "hollow_archive",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 32,
		"byte_size": 2112,
		"sha256": "426df9d01558bedde4be9d11c069936697ce0f3523a7cc62c8223ab3cfc45cd8",
		"palette": ["#2e2418", "#5f492a", "#9c793d", "#e3c578"],
		"trim_style": "tasseled_border",
		"emblem": "sun_key",
		"source": "builtin",
	},
	{
		"id": "cape_verdigris_tabard",
		"name": "Verdigris Order Tabard",
		"slot": "cape",
		"category": "faction_tabard",
		"faction": "saltmarsh_syndicate",
		"license": "MIT",
		"author": "Argutara Clean-Room Guild",
		"width": 64,
		"height": 32,
		"byte_size": 2176,
		"sha256": "ddf7a3d0f51ac7797a7dfc6d5112aaa8f7db7a4c53b1ff6592e493f5a9e4c9f1",
		"palette": ["#162726", "#2c5450", "#5d8c82", "#a9ccc1"],
		"trim_style": "salt_stitched",
		"emblem": "copper_anchor",
		"source": "builtin",
	},
]

var node_id: String = "node-local"
var instance_id: String = "argutara-local"
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED
var _custom_catalog: Dictionary = {}
var _actor_states: Dictionary = {}
var _seq: int = 0
var _last_ts: int = 0
var _last_event_id: String = ""
var _actor_lww: Dictionary = {}
var _applied_ids: Array[String] = []
var _applied_id_set: Dictionary = {}


func _init(p_node_id: String = "node-local", p_instance_id: String = "argutara-local") -> void:
	if not p_node_id.is_empty():
		node_id = p_node_id
	if not p_instance_id.is_empty():
		instance_id = p_instance_id
	director_enabled = DIRECTOR_DEFAULT_ENABLED


func get_catalog(slot_filter: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item in BUILTIN_CATALOG:
		if slot_filter.is_empty() or str(item.get("slot", "")) == slot_filter:
			out.append(item.duplicate(true))
	for cid in _custom_catalog.keys():
		var custom_item: Dictionary = _custom_catalog[cid]
		if slot_filter.is_empty() or str(custom_item.get("slot", "")) == slot_filter:
			out.append(custom_item.duplicate(true))
	return out


func get_cosmetic(cosmetic_id: String) -> Dictionary:
	for item in BUILTIN_CATALOG:
		if str(item.get("id", "")) == cosmetic_id:
			return item.duplicate(true)
	if _custom_catalog.has(cosmetic_id):
		return (_custom_catalog[cosmetic_id] as Dictionary).duplicate(true)
	return {}


func validate_import_payload(payload: Dictionary) -> Dictionary:
	var errors: Array[String] = []
	for req in ["id", "name", "slot", "width", "height", "byte_size", "license", "sha256"]:
		if not payload.has(req):
			errors.append("missing_field_" + req)

	var cid: String = str(payload.get("id", "")).strip_edges()
	if cid.is_empty() or cid.length() > 64:
		errors.append("invalid_id")

	var slot: String = str(payload.get("slot", ""))
	if not ALLOWED_SLOTS.has(slot):
		errors.append("invalid_slot")

	var lic: String = str(payload.get("license", ""))
	if not ALLOWED_LICENSES.has(lic):
		errors.append("disallowed_license")

	var w: int = int(payload.get("width", 0))
	var h: int = int(payload.get("height", 0))
	if w < MIN_DIM or w > MAX_DIM or not _is_power_of_two(w):
		errors.append("invalid_width")
	if h < MIN_DIM or h > MAX_DIM or not _is_power_of_two(h):
		errors.append("invalid_height")

	var byte_size: int = int(payload.get("byte_size", 0))
	if byte_size <= 0 or byte_size > MAX_BYTE_SIZE:
		errors.append("invalid_byte_size")

	var sha: String = str(payload.get("sha256", "")).to_lower()
	if not _is_valid_sha256(sha):
		errors.append("invalid_sha256")
	elif payload.has("expected_sha256"):
		var expected: String = str(payload["expected_sha256"]).to_lower()
		if sha != expected:
			errors.append("sha256_mismatch")

	var filename: String = str(payload.get("filename", "")).to_lower()
	var ext: String = str(payload.get("ext", "")).to_lower().trim_prefix(".")
	if ext.is_empty() and filename.contains("."):
		ext = filename.get_extension().to_lower()
	if not ext.is_empty():
		if BLOCKED_EXTENSIONS.has(ext) or not ALLOWED_EXTENSIONS.has(ext):
			errors.append("blocked_extension")

	var mime: String = str(payload.get("mime_type", "")).to_lower()
	if not mime.is_empty() and not ALLOWED_MIME_TYPES.has(mime):
		errors.append("blocked_mime_type")

	var magic_hex: String = str(payload.get("magic_bytes_hex", "")).to_lower().replace(" ", "")
	if not magic_hex.is_empty():
		for prefix in BLOCKED_MAGIC_HEX_PREFIXES:
			if magic_hex.begins_with(prefix):
				errors.append("blocked_executable_header")
				break

	if bool(payload.get("contains_executable", false)) or bool(payload.get("is_script", false)):
		errors.append("executable_flag_rejected")

	return {
		"ok": errors.is_empty(),
		"errors": errors,
	}


func import_custom_cosmetic(payload: Dictionary, actor_npub: String = "") -> Dictionary:
	var check: Dictionary = validate_import_payload(payload)
	if not check["ok"]:
		return check
	var cid: String = str(payload["id"]).strip_edges()
	var record: Dictionary = {
		"id": cid,
		"name": str(payload["name"]).strip_edges(),
		"slot": str(payload["slot"]),
		"category": str(payload.get("category", "community_custom")),
		"faction": str(payload.get("faction", "unaligned")),
		"license": str(payload["license"]),
		"author": str(payload.get("author", actor_npub if not actor_npub.is_empty() else "community")),
		"width": int(payload["width"]),
		"height": int(payload["height"]),
		"byte_size": int(payload["byte_size"]),
		"sha256": str(payload["sha256"]).to_lower(),
		"palette": payload.get("palette", []).duplicate() if typeof(payload.get("palette", [])) == TYPE_ARRAY else [],
		"trim_style": str(payload.get("trim_style", "standard")),
		"emblem": str(payload.get("emblem", "none")),
		"source": "imported",
	}
	_custom_catalog[cid] = record
	_bump_clock()
	return {"ok": true, "id": cid, "record": record.duplicate(true)}


func equip_cosmetic(actor_npub: String, cosmetic_id: String) -> Dictionary:
	if actor_npub.is_empty():
		return {"ok": false, "error": "missing_actor_npub"}
	var item: Dictionary = get_cosmetic(cosmetic_id)
	if item.is_empty():
		return {"ok": false, "error": "unknown_cosmetic"}
	var st: Dictionary = _ensure_actor_state(actor_npub)
	var slot: String = str(item["slot"])
	if slot == "skin":
		st["equipped_skin"] = cosmetic_id
	else:
		st["equipped_cape"] = cosmetic_id
	st["preview_id"] = ""
	st["updated_at"] = _bump_clock()
	return {"ok": true, "actor_npub": actor_npub, "slot": slot, "equipped_id": cosmetic_id}


func unequip_slot(actor_npub: String, slot: String) -> Dictionary:
	if actor_npub.is_empty():
		return {"ok": false, "error": "missing_actor_npub"}
	if not ALLOWED_SLOTS.has(slot):
		return {"ok": false, "error": "invalid_slot"}
	var st: Dictionary = _ensure_actor_state(actor_npub)
	if slot == "skin":
		st["equipped_skin"] = ""
	else:
		st["equipped_cape"] = ""
	st["updated_at"] = _bump_clock()
	return {"ok": true, "actor_npub": actor_npub, "slot": slot}


func set_preview(actor_npub: String, cosmetic_id: String) -> Dictionary:
	if actor_npub.is_empty():
		return {"ok": false, "error": "missing_actor_npub"}
	if get_cosmetic(cosmetic_id).is_empty():
		return {"ok": false, "error": "unknown_cosmetic"}
	var st: Dictionary = _ensure_actor_state(actor_npub)
	st["preview_id"] = cosmetic_id
	st["updated_at"] = _bump_clock()
	return {"ok": true, "actor_npub": actor_npub, "preview_id": cosmetic_id}


func clear_preview(actor_npub: String) -> void:
	if _actor_states.has(actor_npub):
		_actor_states[actor_npub]["preview_id"] = ""


func toggle_favorite(actor_npub: String, cosmetic_id: String) -> Dictionary:
	if actor_npub.is_empty():
		return {"ok": false, "error": "missing_actor_npub"}
	if get_cosmetic(cosmetic_id).is_empty():
		return {"ok": false, "error": "unknown_cosmetic"}
	var st: Dictionary = _ensure_actor_state(actor_npub)
	var favs: Array = st["favorites"]
	var added: bool = false
	if favs.has(cosmetic_id):
		favs.erase(cosmetic_id)
	else:
		favs.append(cosmetic_id)
		added = true
	st["updated_at"] = _bump_clock()
	return {"ok": true, "actor_npub": actor_npub, "cosmetic_id": cosmetic_id, "favorite": added}


func is_favorite(actor_npub: String, cosmetic_id: String) -> bool:
	if not _actor_states.has(actor_npub):
		return false
	return (_actor_states[actor_npub]["favorites"] as Array).has(cosmetic_id)


func get_actor_state(actor_npub: String) -> Dictionary:
	if not _actor_states.has(actor_npub):
		return {
			"equipped_skin": "",
			"equipped_cape": "",
			"preview_id": "",
			"favorites": [],
			"updated_at": 0,
		}
	return (_actor_states[actor_npub] as Dictionary).duplicate(true)


func get_ui_snapshot(actor_npub: String = "") -> Dictionary:
	var skins: Array[Dictionary] = get_catalog("skin")
	var capes: Array[Dictionary] = get_catalog("cape")
	return {
		"domain": DOMAIN,
		"director_enabled": director_enabled,
		"actor_npub": actor_npub,
		"actor_state": get_actor_state(actor_npub) if not actor_npub.is_empty() else {},
		"catalog_counts": {
			"skins": skins.size(),
			"capes": capes.size(),
			"builtin": BUILTIN_CATALOG.size(),
			"custom": _custom_catalog.size(),
		},
		"skins": skins,
		"capes": capes,
		"allowed_licenses": ALLOWED_LICENSES.duplicate(),
		"limits": {
			"min_dim": MIN_DIM,
			"max_dim": MAX_DIM,
			"max_byte_size": MAX_BYTE_SIZE,
		},
		"input_bindings": INPUT_BINDINGS.duplicate(true),
		"seq": _seq,
	}


func export_cosmetic_event(actor_npub: String, event_type: String = "cosmetic_state_sync") -> Dictionary:
	var prev_id: String = _last_event_id
	_bump_clock()
	var idemp_key: String = "%s:%s:%s:%d:%d" % [node_id, DOMAIN, actor_npub, _seq, _last_ts]
	var event_id: String = ("evt_%s_%s_%d_%d" % [DOMAIN, actor_npub, _seq, _last_ts]).sha256_text()
	_last_event_id = event_id
	var payload: Dictionary = {
		"seq": _seq,
		"instance": instance_id,
		"ts": _last_ts,
		"type": event_type,
		"prev": prev_id,
		"data": {
			"actor_npub": actor_npub,
			"state": get_actor_state(actor_npub),
			"director_enabled": director_enabled,
		},
	}
	var tags: Array = [
		["d", FED_TAG_DOMAIN],
		["t", FED_TAG_TOPIC],
		["node", node_id],
		["idempotency-key", idemp_key],
		["actor-npub", actor_npub],
	]
	_record_applied_id(idemp_key)
	_actor_lww[actor_npub] = {"seq": _seq, "ts": _last_ts, "node_id": node_id, "id": event_id}
	return {
		"id": event_id,
		"kind": FED_KIND,
		"pubkey": actor_npub,
		"created_at": _last_ts,
		"tags": tags,
		"content": JSON.stringify(payload),
	}


func import_cosmetic_event(event: Dictionary) -> Dictionary:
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
	if actor_npub.is_empty():
		return {"ok": false, "applied": false, "error": "missing_actor_npub"}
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
	var current_lww: Dictionary = _actor_lww.get(actor_npub, {"seq": 0, "ts": 0, "node_id": "", "id": ""})
	if not _is_lww_newer(candidate_lww, current_lww):
		_record_applied_id(idemp_key)
		return {"ok": true, "applied": false, "error": "stale_lww"}

	var data: Dictionary = env["data"]
	var raw_state: Variant = data.get("state", {})
	if typeof(raw_state) != TYPE_DICTIONARY:
		return {"ok": false, "applied": false, "error": "invalid_state"}
	var st_in: Dictionary = raw_state
	var skin_id: String = str(st_in.get("equipped_skin", ""))
	var cape_id: String = str(st_in.get("equipped_cape", ""))
	var preview_id: String = str(st_in.get("preview_id", ""))
	if not skin_id.is_empty() and get_cosmetic(skin_id).is_empty():
		skin_id = ""
	if not cape_id.is_empty() and get_cosmetic(cape_id).is_empty():
		cape_id = ""
	if not preview_id.is_empty() and get_cosmetic(preview_id).is_empty():
		preview_id = ""
	var favs_clean: Array = []
	var raw_favs: Variant = st_in.get("favorites", [])
	if typeof(raw_favs) == TYPE_ARRAY:
		for f in raw_favs:
			var fid: String = str(f)
			if not get_cosmetic(fid).is_empty() and not favs_clean.has(fid):
				favs_clean.append(fid)

	_actor_states[actor_npub] = {
		"equipped_skin": skin_id,
		"equipped_cape": cape_id,
		"preview_id": preview_id,
		"favorites": favs_clean,
		"updated_at": int(env["ts"]),
	}
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	_seq = max(_seq, int(env["seq"]))
	_last_ts = max(_last_ts, int(env["ts"]))
	_last_event_id = ev_id
	_actor_lww[actor_npub] = candidate_lww
	_record_applied_id(idemp_key)
	return {"ok": true, "applied": true, "actor_npub": actor_npub}


func to_dict() -> Dictionary:
	return {
		"domain": DOMAIN,
		"node_id": node_id,
		"instance_id": instance_id,
		"director_enabled": director_enabled,
		"custom_catalog": _custom_catalog.duplicate(true),
		"actor_states": _actor_states.duplicate(true),
		"actor_lww": _actor_lww.duplicate(true),
		"seq": _seq,
		"last_ts": _last_ts,
		"last_event_id": _last_event_id,
		"applied_ids": _applied_ids.duplicate(),
	}


func from_dict(data: Dictionary) -> void:
	if data.has("node_id"):
		node_id = str(data["node_id"])
	if data.has("instance_id"):
		instance_id = str(data["instance_id"])
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	_custom_catalog.clear()
	if data.has("custom_catalog") and typeof(data["custom_catalog"]) == TYPE_DICTIONARY:
		var raw_cat: Dictionary = data["custom_catalog"]
		for cid in raw_cat.keys():
			var rec: Variant = raw_cat[cid]
			if typeof(rec) == TYPE_DICTIONARY and validate_import_payload(rec)["ok"]:
				_custom_catalog[str(cid)] = (rec as Dictionary).duplicate(true)
	_actor_states = {}
	if data.has("actor_states") and typeof(data["actor_states"]) == TYPE_DICTIONARY:
		_actor_states = (data["actor_states"] as Dictionary).duplicate(true)
	_actor_lww = {}
	if data.has("actor_lww") and typeof(data["actor_lww"]) == TYPE_DICTIONARY:
		_actor_lww = (data["actor_lww"] as Dictionary).duplicate(true)
	_seq = int(data.get("seq", 0))
	_last_ts = int(data.get("last_ts", 0))
	_last_event_id = str(data.get("last_event_id", ""))
	_applied_ids.clear()
	_applied_id_set.clear()
	if data.has("applied_ids") and typeof(data["applied_ids"]) == TYPE_ARRAY:
		for raw_id in data["applied_ids"]:
			_record_applied_id(str(raw_id))


func _ensure_actor_state(actor_npub: String) -> Dictionary:
	if not _actor_states.has(actor_npub):
		_actor_states[actor_npub] = {
			"equipped_skin": "",
			"equipped_cape": "",
			"preview_id": "",
			"favorites": [],
			"updated_at": 0,
		}
	return _actor_states[actor_npub]


func _bump_clock() -> int:
	_seq += 1
	var now: int = int(Time.get_unix_time_from_system())
	if now <= _last_ts:
		_last_ts += 1
	else:
		_last_ts = now
	return _last_ts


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


func _is_power_of_two(n: int) -> bool:
	return n > 0 and (n & (n - 1)) == 0


func _is_valid_sha256(s: String) -> bool:
	if s.length() != 64:
		return false
	for i in range(64):
		var c: String = s.substr(i, 1)
		if not ((c >= "0" and c <= "9") or (c >= "a" and c <= "f")):
			return false
	return true


static func selftest() -> Array:
	var failures: Array = []
	var _script = load("res://scripts/skin_cape_gallery.gd")
	var inst = _script.new("node-alpha", "inst-1")

	if inst.director_enabled != false:
		failures.append("director_default_must_be_off")

	var catalog = inst.get_catalog()
	if catalog.size() < 10:
		failures.append("expected_at_least_10_catalog_records")

	var bad_exe = inst.validate_import_payload({
		"id": "bad_exe",
		"name": "Bad Payload",
		"slot": "cape",
		"width": 64,
		"height": 32,
		"byte_size": 1024,
		"license": "MIT",
		"sha256": "f9e7ca47b1e86217c58d6233ca3be4cc590062f73dea132b570c54bf1b10d86d",
		"filename": "trojan.exe",
		"magic_bytes_hex": "4d5a9000",
	})
	if bad_exe.get("ok", true):
		failures.append("expected_exe_rejection")

	var bad_lic = inst.validate_import_payload({
		"id": "bad_lic",
		"name": "Unlicensed Cloak",
		"slot": "cape",
		"width": 64,
		"height": 32,
		"byte_size": 2048,
		"license": "PROPRIETARY",
		"sha256": "f9e7ca47b1e86217c58d6233ca3be4cc590062f73dea132b570c54bf1b10d86d",
	})
	if bad_lic.get("ok", true):
		failures.append("expected_license_rejection")

	var bad_dim = inst.validate_import_payload({
		"id": "bad_dim",
		"name": "Odd Size",
		"slot": "skin",
		"width": 100,
		"height": 100,
		"byte_size": 2048,
		"license": "CC0",
		"sha256": "f9e7ca47b1e86217c58d6233ca3be4cc590062f73dea132b570c54bf1b10d86d",
	})
	if bad_dim.get("ok", true):
		failures.append("expected_non_pot_dim_rejection")

	var npub = "npub1argutara000tester"
	var eq = inst.equip_cosmetic(npub, "skin_ironhearth_warden")
	if not eq.get("ok", false):
		failures.append("expected_equip_ok")
	var fav = inst.toggle_favorite(npub, "cape_ember_shroud")
	if not fav.get("favorite", false):
		failures.append("expected_favorite_added")

	var ev = inst.export_cosmetic_event(npub, "cosmetic_state_sync")
	if int(ev.get("kind", -1)) != 30078:
		failures.append("expected_fed_kind_30078")

	var peer = _script.new("node-beta", "inst-1")
	var imp = peer.import_cosmetic_event(ev)
	if not imp.get("applied", false):
		failures.append("expected_fed_import_apply")
	var dup = peer.import_cosmetic_event(ev)
	if dup.get("applied", false):
		failures.append("expected_idempotency_dedup")

	var snap = inst.to_dict()
	var restored = _script.new()
	restored.from_dict(snap)
	if restored.get_actor_state(npub).get("equipped_skin", "") != "skin_ironhearth_warden":
		failures.append("expected_roundtrip_state_match")

	return failures
