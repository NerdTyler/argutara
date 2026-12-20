class_name MusicDiscs
extends RefCounted

const SCHEMA_VERSION := 1
const FED_KIND := 30078
const FED_DOMAIN := "argutara-music-discs"
const FED_TOPIC := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192

const PLAYBACK_STOPPED := "stopped"
const PLAYBACK_PLAYING := "playing"
const PLAYBACK_PAUSED := "paused"

const MIN_VOLUME := 0.0
const MAX_VOLUME := 1.0
const DEFAULT_VOLUME := 0.75

const VALID_RARITIES := ["common", "uncommon", "rare", "relic"]

var node_id: String = DEFAULT_NODE_ID
var instance_id: String = "default"
var actor_npub: String = ""
var seq: int = 0
var prev_event_id: String = ""
var director_auto_run: bool = false

var catalog: Dictionary = {}
var owned_discs: Dictionary = {}
var jukeboxes: Dictionary = {}
var applied_ids: Array = []
var applied_id_set: Dictionary = {}
var last_lww: Dictionary = {}


func _init(p_node_id: String = DEFAULT_NODE_ID, p_instance_id: String = "default", p_actor_npub: String = "") -> void:
	node_id = p_node_id if not p_node_id.is_empty() else DEFAULT_NODE_ID
	instance_id = p_instance_id if not p_instance_id.is_empty() else "default"
	actor_npub = p_actor_npub
	_init_default_catalog()


func _init_default_catalog() -> void:
	var entries = [
		{
			"disc_id": "disc_ashfall_vigil",
			"title": "Ashfall Vigil",
			"composer": "Seren Vale",
			"mood": "somber",
			"bpm": 72,
			"duration_sec": 196.0,
			"biome_affinity": "ashfall_plains",
			"rarity": "common",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_sunken_bells",
			"title": "Sunken Bells of Mireholm",
			"composer": "Tamsin Corvus",
			"mood": "eerie",
			"bpm": 66,
			"duration_sec": 214.0,
			"biome_affinity": "sunken_bog",
			"rarity": "uncommon",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_frostbound_oath",
			"title": "Frostbound Oath",
			"composer": "Halric Stone",
			"mood": "solemn",
			"bpm": 80,
			"duration_sec": 208.0,
			"biome_affinity": "frost_ridge",
			"rarity": "uncommon",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_blackstone_echo",
			"title": "Echoes Under Blackstone",
			"composer": "Mira Halden",
			"mood": "brooding",
			"bpm": 68,
			"duration_sec": 242.0,
			"biome_affinity": "blackstone_cavern",
			"rarity": "rare",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_embered_hearth",
			"title": "Embered Hearth",
			"composer": "Bramwell Reed",
			"mood": "warm",
			"bpm": 88,
			"duration_sec": 174.0,
			"biome_affinity": "timber_hamlet",
			"rarity": "common",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_lantern_procession",
			"title": "Lantern Procession",
			"composer": "Isolde Fen",
			"mood": "wistful",
			"bpm": 76,
			"duration_sec": 188.0,
			"biome_affinity": "lantern_market",
			"rarity": "common",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_silverwood_hymn",
			"title": "Silverwood Hymn",
			"composer": "Oren Ash",
			"mood": "tranquil",
			"bpm": 62,
			"duration_sec": 226.0,
			"biome_affinity": "silverwood_grove",
			"rarity": "uncommon",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_saltwind_lament",
			"title": "Saltwind Lament",
			"composer": "Celia Thorn",
			"mood": "melancholic",
			"bpm": 74,
			"duration_sec": 205.0,
			"biome_affinity": "basalt_coast",
			"rarity": "common",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_duskwood_hollow",
			"title": "Duskwood Hollow",
			"composer": "Kaelen Rook",
			"mood": "mysterious",
			"bpm": 84,
			"duration_sec": 198.0,
			"biome_affinity": "duskwood_forest",
			"rarity": "rare",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_gale_citadel",
			"title": "Gale Over the Viaduct",
			"composer": "Daria Moor",
			"mood": "stirring",
			"bpm": 104,
			"duration_sec": 190.0,
			"biome_affinity": "ancient_viaduct",
			"rarity": "rare",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_silent_reliquary",
			"title": "Silent Reliquary",
			"composer": "Vespera Crowe",
			"mood": "sacred",
			"bpm": 58,
			"duration_sec": 260.0,
			"biome_affinity": "old_ossuary",
			"rarity": "relic",
			"license": "MIT",
			"loop": true,
		},
		{
			"disc_id": "disc_cinder_star",
			"title": "Cinder Star Nocturne",
			"composer": "Gareth Low",
			"mood": "reflective",
			"bpm": 70,
			"duration_sec": 232.0,
			"biome_affinity": "high_plateau",
			"rarity": "relic",
			"license": "MIT",
			"loop": true,
		},
	]
	catalog.clear()
	for entry in entries:
		catalog[entry["disc_id"]] = entry.duplicate(true)


func get_catalog() -> Array:
	var keys = catalog.keys()
	keys.sort()
	var out: Array = []
	for key in keys:
		out.append(catalog[key].duplicate(true))
	return out


func get_disc(disc_id: String) -> Dictionary:
	if not catalog.has(disc_id):
		return {}
	return catalog[disc_id].duplicate(true)


func has_disc(disc_id: String) -> bool:
	return catalog.has(disc_id)


func register_disc(disc: Dictionary) -> Dictionary:
	var disc_id = String(disc.get("disc_id", "")).strip_edges()
	if disc_id.is_empty():
		return {"ok": false, "error": "missing_disc_id"}
	var license = String(disc.get("license", "")).strip_edges()
	if license != "MIT":
		return {"ok": false, "error": "license_must_be_mit"}
	var duration_sec = float(disc.get("duration_sec", 0.0))
	if duration_sec <= 0.0:
		return {"ok": false, "error": "invalid_duration"}
	var bpm = int(disc.get("bpm", 0))
	if bpm < 30 or bpm > 240:
		return {"ok": false, "error": "invalid_bpm"}
	var rarity = String(disc.get("rarity", "common"))
	if not VALID_RARITIES.has(rarity):
		return {"ok": false, "error": "invalid_rarity"}
	var record = {
		"disc_id": disc_id,
		"title": String(disc.get("title", disc_id)),
		"composer": String(disc.get("composer", "Unknown")),
		"mood": String(disc.get("mood", "ambient")),
		"bpm": bpm,
		"duration_sec": duration_sec,
		"biome_affinity": String(disc.get("biome_affinity", "any")),
		"rarity": rarity,
		"license": license,
		"loop": bool(disc.get("loop", true)),
	}
	catalog[disc_id] = record
	return {"ok": true, "disc": record.duplicate(true)}


func grant_disc(disc_id: String, count: int = 1) -> bool:
	if not catalog.has(disc_id) or count <= 0:
		return false
	owned_discs[disc_id] = int(owned_discs.get(disc_id, 0)) + count
	return true


func get_owned_count(disc_id: String) -> int:
	return int(owned_discs.get(disc_id, 0))


func total_disc_count(disc_id: String) -> int:
	var count = get_owned_count(disc_id)
	for jukebox_id in jukeboxes.keys():
		var jb: Dictionary = jukeboxes[jukebox_id]
		if String(jb.get("disc_id", "")) == disc_id:
			count += 1
	return count


func register_jukebox(jukebox_id: String, owner_npub: String = "") -> Dictionary:
	if jukebox_id.is_empty():
		return {"ok": false, "error": "missing_jukebox_id"}
	if not jukeboxes.has(jukebox_id):
		jukeboxes[jukebox_id] = {
			"jukebox_id": jukebox_id,
			"disc_id": "",
			"state": PLAYBACK_STOPPED,
			"position_sec": 0.0,
			"volume": DEFAULT_VOLUME,
			"loop": true,
			"owner_npub": owner_npub if not owner_npub.is_empty() else actor_npub,
			"updated_seq": 0,
			"updated_ts": 0,
			"updated_node_id": node_id,
			"updated_id": "",
		}
	return {"ok": true, "jukebox": jukeboxes[jukebox_id].duplicate(true)}


func get_jukebox(jukebox_id: String) -> Dictionary:
	if not jukeboxes.has(jukebox_id):
		return {}
	return jukeboxes[jukebox_id].duplicate(true)


func insert_disc(jukebox_id: String, disc_id: String, ts: int = 0) -> Dictionary:
	if not catalog.has(disc_id):
		return {"ok": false, "error": "unknown_disc"}
	if get_owned_count(disc_id) <= 0:
		return {"ok": false, "error": "disc_not_owned"}
	if not jukeboxes.has(jukebox_id):
		register_jukebox(jukebox_id)
	var jb: Dictionary = jukeboxes[jukebox_id]
	var previous_disc = String(jb.get("disc_id", ""))
	if not previous_disc.is_empty():
		# Lossless swap: always return previous disc to inventory before inserting new one.
		owned_discs[previous_disc] = int(owned_discs.get(previous_disc, 0)) + 1
	owned_discs[disc_id] = int(owned_discs.get(disc_id, 0)) - 1
	if int(owned_discs[disc_id]) <= 0:
		owned_discs.erase(disc_id)
	var disc_meta: Dictionary = catalog[disc_id]
	seq += 1
	jb["disc_id"] = disc_id
	jb["state"] = PLAYBACK_STOPPED
	jb["position_sec"] = 0.0
	jb["loop"] = bool(disc_meta.get("loop", true))
	jb["updated_seq"] = seq
	jb["updated_ts"] = ts
	jb["updated_node_id"] = node_id
	jukeboxes[jukebox_id] = jb
	return {
		"ok": true,
		"jukebox_id": jukebox_id,
		"disc_id": disc_id,
		"returned_disc_id": previous_disc,
		"state": jb["state"],
	}


func eject_disc(jukebox_id: String, ts: int = 0) -> Dictionary:
	if not jukeboxes.has(jukebox_id):
		return {"ok": false, "error": "unknown_jukebox"}
	var jb: Dictionary = jukeboxes[jukebox_id]
	var disc_id = String(jb.get("disc_id", ""))
	if disc_id.is_empty():
		return {"ok": false, "error": "no_disc_inserted"}
	# Lossless ejection: disc is always returned to owned_discs, never deleted.
	owned_discs[disc_id] = int(owned_discs.get(disc_id, 0)) + 1
	seq += 1
	jb["disc_id"] = ""
	jb["state"] = PLAYBACK_STOPPED
	jb["position_sec"] = 0.0
	jb["updated_seq"] = seq
	jb["updated_ts"] = ts
	jb["updated_node_id"] = node_id
	jukeboxes[jukebox_id] = jb
	return {
		"ok": true,
		"jukebox_id": jukebox_id,
		"ejected_disc_id": disc_id,
		"owned_count": get_owned_count(disc_id),
		"state": PLAYBACK_STOPPED,
	}


func play(jukebox_id: String, ts: int = 0) -> Dictionary:
	if not jukeboxes.has(jukebox_id):
		return {"ok": false, "error": "unknown_jukebox"}
	var jb: Dictionary = jukeboxes[jukebox_id]
	var disc_id = String(jb.get("disc_id", ""))
	if disc_id.is_empty():
		return {"ok": false, "error": "no_disc_inserted"}
	seq += 1
	jb["state"] = PLAYBACK_PLAYING
	jb["updated_seq"] = seq
	jb["updated_ts"] = ts
	jb["updated_node_id"] = node_id
	jukeboxes[jukebox_id] = jb
	return {"ok": true, "jukebox_id": jukebox_id, "disc_id": disc_id, "state": PLAYBACK_PLAYING}


func pause(jukebox_id: String, ts: int = 0) -> Dictionary:
	if not jukeboxes.has(jukebox_id):
		return {"ok": false, "error": "unknown_jukebox"}
	var jb: Dictionary = jukeboxes[jukebox_id]
	if String(jb.get("state", PLAYBACK_STOPPED)) != PLAYBACK_PLAYING:
		return {"ok": false, "error": "not_playing"}
	seq += 1
	jb["state"] = PLAYBACK_PAUSED
	jb["updated_seq"] = seq
	jb["updated_ts"] = ts
	jb["updated_node_id"] = node_id
	jukeboxes[jukebox_id] = jb
	return {"ok": true, "jukebox_id": jukebox_id, "state": PLAYBACK_PAUSED, "position_sec": float(jb["position_sec"])}


func stop(jukebox_id: String, ts: int = 0) -> Dictionary:
	if not jukeboxes.has(jukebox_id):
		return {"ok": false, "error": "unknown_jukebox"}
	var jb: Dictionary = jukeboxes[jukebox_id]
	seq += 1
	jb["state"] = PLAYBACK_STOPPED
	jb["position_sec"] = 0.0
	jb["updated_seq"] = seq
	jb["updated_ts"] = ts
	jb["updated_node_id"] = node_id
	jukeboxes[jukebox_id] = jb
	return {"ok": true, "jukebox_id": jukebox_id, "state": PLAYBACK_STOPPED, "position_sec": 0.0}


func set_volume(jukebox_id: String, volume: float, ts: int = 0) -> Dictionary:
	if not jukeboxes.has(jukebox_id):
		return {"ok": false, "error": "unknown_jukebox"}
	var clamped = clampf(volume, MIN_VOLUME, MAX_VOLUME)
	var jb: Dictionary = jukeboxes[jukebox_id]
	seq += 1
	jb["volume"] = clamped
	jb["updated_seq"] = seq
	jb["updated_ts"] = ts
	jb["updated_node_id"] = node_id
	jukeboxes[jukebox_id] = jb
	return {"ok": true, "jukebox_id": jukebox_id, "volume": clamped}


func tick_playback(delta_sec: float, jukebox_id: String = "") -> Array:
	if delta_sec <= 0.0:
		return []
	var targets: Array = []
	if jukebox_id.is_empty():
		targets = jukeboxes.keys()
	elif jukeboxes.has(jukebox_id):
		targets = [jukebox_id]
	var updates: Array = []
	for target_id in targets:
		var jb: Dictionary = jukeboxes[target_id]
		if String(jb.get("state", PLAYBACK_STOPPED)) != PLAYBACK_PLAYING:
			continue
		var disc_id = String(jb.get("disc_id", ""))
		if disc_id.is_empty() or not catalog.has(disc_id):
			jb["state"] = PLAYBACK_STOPPED
			jb["position_sec"] = 0.0
			jukeboxes[target_id] = jb
			continue
		var duration = float(catalog[disc_id].get("duration_sec", 0.0))
		if duration <= 0.0:
			continue
		var next_pos = float(jb.get("position_sec", 0.0)) + delta_sec
		var looped = false
		var completed = false
		if next_pos >= duration:
			if bool(jb.get("loop", true)):
				next_pos = fmod(next_pos, duration)
				looped = true
			else:
				next_pos = duration
				jb["state"] = PLAYBACK_STOPPED
				completed = true
		jb["position_sec"] = next_pos
		jukeboxes[target_id] = jb
		updates.append({
			"jukebox_id": target_id,
			"disc_id": disc_id,
			"state": jb["state"],
			"position_sec": next_pos,
			"duration_sec": duration,
			"looped": looped,
			"completed": completed,
		})
	return updates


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


func export_disc_event(
	jukebox_id: String,
	event_type: String = "jukebox_state",
	ts: int = 0,
	idempotency_key: String = "",
	event_id: String = ""
) -> Dictionary:
	if not jukeboxes.has(jukebox_id):
		return {}
	var jb: Dictionary = jukeboxes[jukebox_id]
	var use_seq = int(jb.get("updated_seq", seq))
	if use_seq <= 0:
		seq += 1
		use_seq = seq
		jb["updated_seq"] = use_seq
		jukeboxes[jukebox_id] = jb
	var use_ts = ts if ts > 0 else int(jb.get("updated_ts", 0))
	var idem = idempotency_key if not idempotency_key.is_empty() else "%s:%s:%d" % [node_id, jukebox_id, use_seq]
	var eid = event_id if not event_id.is_empty() else "ev_%s_%d_%d" % [jukebox_id, use_seq, use_ts]
	var disc_id = String(jb.get("disc_id", ""))
	var payload = {
		"seq": use_seq,
		"instance": instance_id,
		"ts": use_ts,
		"type": event_type,
		"prev": prev_event_id,
		"data": {
			"jukebox_id": jukebox_id,
			"disc_id": disc_id,
			"disc_meta": get_disc(disc_id) if not disc_id.is_empty() else {},
			"state": String(jb.get("state", PLAYBACK_STOPPED)),
			"position_sec": float(jb.get("position_sec", 0.0)),
			"volume": float(jb.get("volume", DEFAULT_VOLUME)),
			"loop": bool(jb.get("loop", true)),
			"owner_npub": String(jb.get("owner_npub", actor_npub)),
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
	jb["updated_id"] = eid
	jukeboxes[jukebox_id] = jb
	return event


func import_disc_event(event: Dictionary) -> Dictionary:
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
	var jukebox_id = String(data.get("jukebox_id", "")).strip_edges()
	if jukebox_id.is_empty():
		return {"ok": false, "error": "missing_jukebox_id"}
	var cand_seq = int(content.get("seq", 0))
	var cand_ts = int(content.get("ts", 0))
	if not _is_lww_newer(jukebox_id, cand_seq, cand_ts, remote_node, eid):
		_record_applied_id(dedup_key)
		return {"ok": true, "applied": false, "reason": "stale_lww"}
	var disc_meta: Variant = data.get("disc_meta", {})
	if disc_meta is Dictionary and not disc_meta.is_empty():
		var meta_id = String(disc_meta.get("disc_id", ""))
		if not meta_id.is_empty() and not catalog.has(meta_id):
			register_disc(disc_meta)
	var disc_id = String(data.get("disc_id", ""))
	if not disc_id.is_empty() and not catalog.has(disc_id):
		return {"ok": false, "error": "unknown_disc"}
	var state = String(data.get("state", PLAYBACK_STOPPED))
	if state != PLAYBACK_STOPPED and state != PLAYBACK_PLAYING and state != PLAYBACK_PAUSED:
		state = PLAYBACK_STOPPED
	jukeboxes[jukebox_id] = {
		"jukebox_id": jukebox_id,
		"disc_id": disc_id,
		"state": state,
		"position_sec": maxf(0.0, float(data.get("position_sec", 0.0))),
		"volume": clampf(float(data.get("volume", DEFAULT_VOLUME)), MIN_VOLUME, MAX_VOLUME),
		"loop": bool(data.get("loop", true)),
		"owner_npub": String(data.get("owner_npub", String(event.get("actor-npub", "")))),
		"updated_seq": cand_seq,
		"updated_ts": cand_ts,
		"updated_node_id": remote_node,
		"updated_id": eid,
	}
	last_lww[jukebox_id] = {
		"seq": cand_seq,
		"ts": cand_ts,
		"node_id": remote_node,
		"id": eid,
	}
	if cand_seq > seq:
		seq = cand_seq
	_record_applied_id(dedup_key)
	return {"ok": true, "applied": true, "jukebox_id": jukebox_id, "disc_id": disc_id, "state": state}


func get_ui_snapshot(jukebox_id: String = "") -> Dictionary:
	var jb = get_jukebox(jukebox_id) if not jukebox_id.is_empty() else {}
	var active_disc = {}
	var progress_ratio = 0.0
	if not jb.is_empty():
		var disc_id = String(jb.get("disc_id", ""))
		if not disc_id.is_empty() and catalog.has(disc_id):
			active_disc = get_disc(disc_id)
			var dur = float(active_disc.get("duration_sec", 0.0))
			if dur > 0.0:
				progress_ratio = clampf(float(jb.get("position_sec", 0.0)) / dur, 0.0, 1.0)
	return {
		"schema_version": SCHEMA_VERSION,
		"node_id": node_id,
		"instance_id": instance_id,
		"catalog_count": catalog.size(),
		"owned_discs": owned_discs.duplicate(true),
		"jukebox": jb,
		"active_disc": active_disc,
		"progress_ratio": progress_ratio,
		"director_auto_run": director_auto_run,
		"controls": {
			"drop_key": "G",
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
		"catalog": catalog.duplicate(true),
		"owned_discs": owned_discs.duplicate(true),
		"jukeboxes": jukeboxes.duplicate(true),
		"applied_ids": applied_ids.duplicate(),
		"last_lww": last_lww.duplicate(true),
	}


func from_dict(data: Dictionary) -> void:
	node_id = String(data.get("node_id", DEFAULT_NODE_ID))
	instance_id = String(data.get("instance_id", "default"))
	actor_npub = String(data.get("actor_npub", ""))
	seq = int(data.get("seq", 0))
	prev_event_id = String(data.get("prev_event_id", ""))
	director_auto_run = bool(data.get("director_auto_run", false))
	var saved_catalog: Variant = data.get("catalog", {})
	if saved_catalog is Dictionary and not saved_catalog.is_empty():
		catalog = saved_catalog.duplicate(true)
	else:
		_init_default_catalog()
	var saved_owned: Variant = data.get("owned_discs", {})
	owned_discs = saved_owned.duplicate(true) if saved_owned is Dictionary else {}
	var saved_jukeboxes: Variant = data.get("jukeboxes", {})
	jukeboxes = saved_jukeboxes.duplicate(true) if saved_jukeboxes is Dictionary else {}
	applied_ids = []
	applied_id_set = {}
	var saved_applied: Variant = data.get("applied_ids", [])
	if saved_applied is Array:
		for item in saved_applied:
			_record_applied_id(String(item))
	var saved_lww: Variant = data.get("last_lww", {})
	last_lww = saved_lww.duplicate(true) if saved_lww is Dictionary else {}


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/music_discs.gd")
	var mgr = _script.new("argutara", "inst_test", "npub1tester")
	var cat = mgr.get_catalog()
	if cat.size() != 12:
		errors.append("expected 12 default discs, got %d" % cat.size())
	if mgr.director_auto_run != false:
		errors.append("director_auto_run must default to false")
	if not mgr.grant_disc("disc_ashfall_vigil", 1):
		errors.append("grant_disc failed for disc_ashfall_vigil")
	if not mgr.grant_disc("disc_embered_hearth", 1):
		errors.append("grant_disc failed for disc_embered_hearth")
	mgr.register_jukebox("jb_hearth")
	var ins1 = mgr.insert_disc("jb_hearth", "disc_ashfall_vigil", 100)
	if not bool(ins1.get("ok", false)):
		errors.append("insert_disc failed")
	if mgr.get_owned_count("disc_ashfall_vigil") != 0:
		errors.append("expected 0 owned after insert")
	if mgr.total_disc_count("disc_ashfall_vigil") != 1:
		errors.append("expected total 1 disc after insert")
	var play_res = mgr.play("jb_hearth", 101)
	if not bool(play_res.get("ok", false)):
		errors.append("play failed")
	var tick_res = mgr.tick_playback(20.0, "jb_hearth")
	if tick_res.size() != 1 or float(tick_res[0].get("position_sec", 0.0)) < 19.9:
		errors.append("tick_playback did not advance position")
	var pause_res = mgr.pause("jb_hearth", 102)
	if not bool(pause_res.get("ok", false)):
		errors.append("pause failed")
	var vol_res = mgr.set_volume("jb_hearth", 1.5, 103)
	if float(vol_res.get("volume", 0.0)) != 1.0:
		errors.append("set_volume did not clamp to 1.0")
	var ins2 = mgr.insert_disc("jb_hearth", "disc_embered_hearth", 104)
	if String(ins2.get("returned_disc_id", "")) != "disc_ashfall_vigil":
		errors.append("swap did not losslessly return previous disc")
	if mgr.get_owned_count("disc_ashfall_vigil") != 1:
		errors.append("previous disc missing from inventory after swap")
	var ev = mgr.export_disc_event("jb_hearth", "jukebox_state", 105, "idem_1", "ev_1")
	if int(ev.get("kind", 0)) != 30078:
		errors.append("exported event kind must be 30078")
	var remote = _script.new("hybrid", "inst_remote", "npub1remote")
	var imp1 = remote.import_disc_event(ev)
	if not bool(imp1.get("applied", false)):
		errors.append("remote import_disc_event failed")
	var imp_dup = remote.import_disc_event(ev)
	if bool(imp_dup.get("applied", true)):
		errors.append("duplicate event should not re-apply")
	var ej = mgr.eject_disc("jb_hearth", 106)
	if not bool(ej.get("ok", false)) or mgr.get_owned_count("disc_embered_hearth") != 1:
		errors.append("eject_disc did not losslessly return disc")
	var snap = mgr.get_ui_snapshot("jb_hearth")
	if int(snap.get("catalog_count", 0)) != 12:
		errors.append("ui snapshot missing catalog_count")
	var restored = _script.new()
	restored.from_dict(mgr.to_dict())
	if restored.get_owned_count("disc_ashfall_vigil") != 1 or restored.get_owned_count("disc_embered_hearth") != 1:
		errors.append("roundtrip to_dict/from_dict lost discs")
	return errors
