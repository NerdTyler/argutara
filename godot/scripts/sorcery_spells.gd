class_name SorcerySpells
extends RefCounted

## Standalone data-driven Sorcery spell trees, reagents, corruption costs,
## cooldowns, and Federation (kind 30078) sync for Argutara.

const EVENT_KIND := 30078
const FED_DOMAIN := "argutara-sorcery-spells"
const FED_TOPIC := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192
const DIRECTOR_AUTO_RUN_DEFAULT := false

const DEFAULT_CAST_BINDING_KBM := "Q"
const DEFAULT_CAST_BINDING_PAD := "RB"

const CORRUPTION_MIN := 0.0
const CORRUPTION_MAX := 100.0

const SCHOOL_EMBER := "ember"
const SCHOOL_WARD := "ward"
const SCHOOL_VOID := "void"
const SCHOOL_MENDING := "mending"
const SCHOOLS := [SCHOOL_EMBER, SCHOOL_WARD, SCHOOL_VOID, SCHOOL_MENDING]

var node_id: String = DEFAULT_NODE_ID
var instance_id: String = "default"
var seq: int = 0
var last_event_id: String = ""

## spell_id -> Dictionary
var spells: Dictionary = {}
## actor_npub -> Array of unlocked spell_ids
var learned_spells: Dictionary = {}
## actor_npub -> Dictionary (spell_id -> ready_ts)
var cooldowns: Dictionary = {}
## Append-only cast log (for audit / telemetry)
var cast_log: Array = []

var applied_event_ids: Array = []
var applied_event_set: Dictionary = {}
var applied_idempotency_keys: Dictionary = {}
## entity_key -> {seq, ts, node_id, id}
var lww_cursor: Dictionary = {}

var _next_event_num: int = 1


func _init(p_node_id: String = DEFAULT_NODE_ID, p_instance_id: String = "default") -> void:
	node_id = p_node_id if not p_node_id.is_empty() else DEFAULT_NODE_ID
	instance_id = p_instance_id if not p_instance_id.is_empty() else "default"
	_init_default_spell_trees()


func _init_default_spell_trees() -> void:
	var catalog = [
		# Ember school (Emberdeep / Embersteel)
		{
			"spell_id": "ember_spark",
			"name": "Ember Spark",
			"school": SCHOOL_EMBER,
			"tier": 1,
			"prerequisites": [],
			"mana_cost": 12,
			"stamina_cost": 4,
			"cooldown_sec": 3,
			"blight_cost": 2.0,
			"hollowing_cost": 0.0,
			"reagents": [{"id": "ember_dust", "count": 1}],
			"summary": "Snaps a quick spark along Runewire focus lines to ignite dry tinder or foes."
		},
		{
			"spell_id": "ember_furnace_skin",
			"name": "Furnace Skin",
			"school": SCHOOL_EMBER,
			"tier": 2,
			"prerequisites": ["ember_spark"],
			"mana_cost": 20,
			"stamina_cost": 8,
			"cooldown_sec": 12,
			"blight_cost": 4.0,
			"hollowing_cost": 1.0,
			"reagents": [{"id": "ember_dust", "count": 2}, {"id": "slag_shard", "count": 1}],
			"summary": "Wraps armor plates in Embersteel heat that scorches nearby attackers."
		},
		{
			"spell_id": "ember_lance",
			"name": "Emberdeep Lance",
			"school": SCHOOL_EMBER,
			"tier": 3,
			"prerequisites": ["ember_furnace_skin"],
			"mana_cost": 32,
			"stamina_cost": 12,
			"cooldown_sec": 8,
			"blight_cost": 7.0,
			"hollowing_cost": 2.0,
			"reagents": [{"id": "embersteel_filings", "count": 1}, {"id": "ember_dust", "count": 2}],
			"summary": "Drives a narrow bolt of molten slag down a corridor or stone arch."
		},
		{
			"spell_id": "ember_cinder_storm",
			"name": "Cinder Storm",
			"school": SCHOOL_EMBER,
			"tier": 4,
			"prerequisites": ["ember_lance"],
			"mana_cost": 48,
			"stamina_cost": 18,
			"cooldown_sec": 20,
			"blight_cost": 12.0,
			"hollowing_cost": 4.0,
			"reagents": [{"id": "embersteel_filings", "count": 2}, {"id": "ash_core", "count": 1}],
			"summary": "Unleashes a swirling Emberdeep ash squall across a wide tactical zone."
		},
		# Ward school (Runewire / Grave-token)
		{
			"spell_id": "ward_runewire_seal",
			"name": "Runewire Seal",
			"school": SCHOOL_WARD,
			"tier": 1,
			"prerequisites": [],
			"mana_cost": 14,
			"stamina_cost": 5,
			"cooldown_sec": 6,
			"blight_cost": 0.0,
			"hollowing_cost": 1.0,
			"reagents": [{"id": "chalk_pinch", "count": 1}],
			"summary": "Etches a protective perimeter glyph that warns when crossed."
		},
		{
			"spell_id": "ward_iron_veil",
			"name": "Iron Veil",
			"school": SCHOOL_WARD,
			"tier": 2,
			"prerequisites": ["ward_runewire_seal"],
			"mana_cost": 22,
			"stamina_cost": 10,
			"cooldown_sec": 14,
			"blight_cost": 1.0,
			"hollowing_cost": 2.0,
			"reagents": [{"id": "chalk_pinch", "count": 2}, {"id": "embersteel_filings", "count": 1}],
			"summary": "Hardens a party member's guard stance against heavy strikes."
		},
		{
			"spell_id": "ward_sanctuary_bell",
			"name": "Sanctuary Bell",
			"school": SCHOOL_WARD,
			"tier": 3,
			"prerequisites": ["ward_iron_veil"],
			"mana_cost": 30,
			"stamina_cost": 12,
			"cooldown_sec": 18,
			"blight_cost": 0.0,
			"hollowing_cost": 4.0,
			"reagents": [{"id": "grave_token", "count": 1}, {"id": "silver_salt", "count": 2}],
			"summary": "Rings a grave-ward tone that dampens ambient Blight seepage."
		},
		{
			"spell_id": "ward_bastion_dome",
			"name": "Bastion Dome",
			"school": SCHOOL_WARD,
			"tier": 4,
			"prerequisites": ["ward_sanctuary_bell"],
			"mana_cost": 46,
			"stamina_cost": 16,
			"cooldown_sec": 28,
			"blight_cost": 2.0,
			"hollowing_cost": 7.0,
			"reagents": [{"id": "grave_token", "count": 2}, {"id": "voidglass_prism", "count": 1}],
			"summary": "Anchors a stationary Runewire dome that deflects incoming missiles."
		},
		# Void school (The Hollow / Voidglass)
		{
			"spell_id": "void_glass_step",
			"name": "Voidglass Step",
			"school": SCHOOL_VOID,
			"tier": 1,
			"prerequisites": [],
			"mana_cost": 16,
			"stamina_cost": 8,
			"cooldown_sec": 5,
			"blight_cost": 3.0,
			"hollowing_cost": 5.0,
			"reagents": [{"id": "voidglass_shard", "count": 1}],
			"summary": "Slips a short distance through The Hollow along a prism edge."
		},
		{
			"spell_id": "void_tether",
			"name": "Hollow Tether",
			"school": SCHOOL_VOID,
			"tier": 2,
			"prerequisites": ["void_glass_step"],
			"mana_cost": 24,
			"stamina_cost": 10,
			"cooldown_sec": 9,
			"blight_cost": 5.0,
			"hollowing_cost": 8.0,
			"reagents": [{"id": "voidglass_shard", "count": 2}, {"id": "grave_token", "count": 1}],
			"summary": "Hooks a distant target or loose crate with a taut band of Hollow silk."
		},
		{
			"spell_id": "void_lantern",
			"name": "Lantern of The Hollow",
			"school": SCHOOL_VOID,
			"tier": 3,
			"prerequisites": ["void_tether"],
			"mana_cost": 28,
			"stamina_cost": 10,
			"cooldown_sec": 16,
			"blight_cost": 8.0,
			"hollowing_cost": 12.0,
			"reagents": [{"id": "voidglass_prism", "count": 1}, {"id": "hollow_ink", "count": 1}],
			"summary": "Exposes hidden seams, buried Grave-tokens, and concealed trip-wires."
		},
		{
			"spell_id": "void_rift_cut",
			"name": "Rift Cut",
			"school": SCHOOL_VOID,
			"tier": 4,
			"prerequisites": ["void_lantern"],
			"mana_cost": 50,
			"stamina_cost": 20,
			"cooldown_sec": 26,
			"blight_cost": 14.0,
			"hollowing_cost": 18.0,
			"reagents": [{"id": "voidglass_prism", "count": 2}, {"id": "hollow_ink", "count": 2}],
			"summary": "Opens a brief shear line through Voidglass space between two marked points."
		},
		# Mending school (Recovery & Blight purging)
		{
			"spell_id": "mending_suture",
			"name": "Ash Suture",
			"school": SCHOOL_MENDING,
			"tier": 1,
			"prerequisites": [],
			"mana_cost": 14,
			"stamina_cost": 4,
			"cooldown_sec": 4,
			"blight_cost": 0.0,
			"hollowing_cost": 0.0,
			"reagents": [{"id": "ash_herb", "count": 1}],
			"summary": "Binds shallow cuts and stops bleeding with warm ash-thread."
		},
		{
			"spell_id": "mending_purify_draught",
			"name": "Purify Draught",
			"school": SCHOOL_MENDING,
			"tier": 2,
			"prerequisites": ["mending_suture"],
			"mana_cost": 22,
			"stamina_cost": 6,
			"cooldown_sec": 12,
			"blight_cost": 0.0,
			"hollowing_cost": 1.0,
			"reagents": [{"id": "ash_herb", "count": 2}, {"id": "silver_salt", "count": 1}],
			"summary": "Flushes minor Blight taint from wounds and restores clear breath."
		},
		{
			"spell_id": "mending_marrow_knit",
			"name": "Marrow Knit",
			"school": SCHOOL_MENDING,
			"tier": 3,
			"prerequisites": ["mending_purify_draught"],
			"mana_cost": 32,
			"stamina_cost": 10,
			"cooldown_sec": 16,
			"blight_cost": 1.0,
			"hollowing_cost": 2.0,
			"reagents": [{"id": "ash_herb", "count": 2}, {"id": "grave_token", "count": 1}],
			"summary": "Steadies cracked bone and restores endurance after long marches."
		},
		{
			"spell_id": "mending_ember_rite",
			"name": "Emberdeep Rite",
			"school": SCHOOL_MENDING,
			"tier": 4,
			"prerequisites": ["mending_marrow_knit"],
			"mana_cost": 44,
			"stamina_cost": 14,
			"cooldown_sec": 30,
			"blight_cost": 2.0,
			"hollowing_cost": 3.0,
			"reagents": [{"id": "ember_dust", "count": 2}, {"id": "silver_salt", "count": 2}, {"id": "grave_token", "count": 1}],
			"summary": "Radiates a steady Hearth-warmth pulse that mends nearby allies together."
		}
	]
	spells.clear()
	for entry in catalog:
		spells[entry["spell_id"]] = entry.duplicate(true)


func register_spell(spell_data: Dictionary) -> Dictionary:
	var spell_id: String = str(spell_data.get("spell_id", "")).strip_edges()
	if spell_id.is_empty():
		return {"ok": false, "error": "missing_spell_id"}
	var school: String = str(spell_data.get("school", ""))
	if not SCHOOLS.has(school):
		return {"ok": false, "error": "invalid_school", "school": school}
	var prereqs: Array = spell_data.get("prerequisites", [])
	spells[spell_id] = {
		"spell_id": spell_id,
		"name": str(spell_data.get("name", spell_id)),
		"school": school,
		"tier": max(1, int(spell_data.get("tier", 1))),
		"prerequisites": prereqs.duplicate(true),
		"mana_cost": max(0, int(spell_data.get("mana_cost", 0))),
		"stamina_cost": max(0, int(spell_data.get("stamina_cost", 0))),
		"cooldown_sec": max(0, int(spell_data.get("cooldown_sec", 0))),
		"blight_cost": clampf(float(spell_data.get("blight_cost", 0.0)), CORRUPTION_MIN, CORRUPTION_MAX),
		"hollowing_cost": clampf(float(spell_data.get("hollowing_cost", 0.0)), CORRUPTION_MIN, CORRUPTION_MAX),
		"reagents": (spell_data.get("reagents", []) as Array).duplicate(true),
		"summary": str(spell_data.get("summary", ""))
	}
	return {"ok": true, "spell_id": spell_id}


func get_spell(spell_id: String) -> Dictionary:
	if not spells.has(spell_id):
		return {}
	return spells[spell_id].duplicate(true)


func list_spells(school_filter: String = "") -> Array:
	var out: Array = []
	var keys = spells.keys()
	keys.sort()
	for sid in keys:
		var s: Dictionary = spells[sid]
		if school_filter.is_empty() or str(s.get("school", "")) == school_filter:
			out.append(s.duplicate(true))
	return out


func validate_spell_tree_acyclic() -> Dictionary:
	# 0 = unvisited, 1 = visiting, 2 = done
	var state: Dictionary = {}
	for sid in spells.keys():
		state[sid] = 0

	var stack: Array = []
	for sid in spells.keys():
		if int(state[sid]) == 0:
			if _dfs_has_cycle(str(sid), state, stack):
				return {"ok": false, "acyclic": false, "cycle_path": stack}
	return {"ok": true, "acyclic": true, "spell_count": spells.size()}


func get_effective_costs(spell_id: String, current_blight: float, current_hollowing: float) -> Dictionary:
	if not spells.has(spell_id):
		return {"ok": false, "error": "unknown_spell"}
	var s: Dictionary = spells[spell_id]
	var blight_ratio: float = clampf(current_blight, CORRUPTION_MIN, CORRUPTION_MAX) / CORRUPTION_MAX
	var hollow_ratio: float = clampf(current_hollowing, CORRUPTION_MIN, CORRUPTION_MAX) / CORRUPTION_MAX

	# High Blight amplifies resource strain; high Hollowing steepens corruption feedback.
	var mana_mult: float = 1.0 + (blight_ratio * 0.25)
	var stamina_mult: float = 1.0 + (hollow_ratio * 0.20)
	var blight_scale: float = 1.0 + (blight_ratio * 0.50)
	var hollow_scale: float = 1.0 + (hollow_ratio * 0.50)

	return {
		"ok": true,
		"spell_id": spell_id,
		"mana_cost": int(ceil(float(s["mana_cost"]) * mana_mult)),
		"stamina_cost": int(ceil(float(s["stamina_cost"]) * stamina_mult)),
		"blight_cost": snappedf(float(s["blight_cost"]) * blight_scale, 0.01),
		"hollowing_cost": snappedf(float(s["hollowing_cost"]) * hollow_scale, 0.01),
		"reagents": (s["reagents"] as Array).duplicate(true),
		"cooldown_sec": int(s["cooldown_sec"])
	}


func learn_spell(actor_npub: String, spell_id: String, idempotency_key: String = "", ts: int = 0) -> Dictionary:
	if not idempotency_key.is_empty() and applied_idempotency_keys.has(idempotency_key):
		var cached: Dictionary = applied_idempotency_keys[idempotency_key].duplicate(true)
		cached["duplicate"] = true
		return cached

	if actor_npub.is_empty():
		return {"ok": false, "error": "missing_actor_npub"}
	if not spells.has(spell_id):
		return {"ok": false, "error": "unknown_spell", "spell_id": spell_id}

	var unlocked: Array = _ensure_actor_learned(actor_npub)
	if unlocked.has(spell_id):
		return {"ok": true, "already_learned": true, "spell_id": spell_id, "unlocked": unlocked.duplicate(true)}

	var prereqs: Array = spells[spell_id].get("prerequisites", [])
	var missing: Array = []
	for req_id in prereqs:
		if not unlocked.has(str(req_id)):
			missing.append(str(req_id))
	if not missing.is_empty():
		return {"ok": false, "error": "missing_prerequisites", "missing": missing}

	unlocked.append(spell_id)
	unlocked.sort()
	var result = {
		"ok": true,
		"duplicate": false,
		"already_learned": false,
		"actor_npub": actor_npub,
		"spell_id": spell_id,
		"ts": ts,
		"unlocked": unlocked.duplicate(true)
	}
	if not idempotency_key.is_empty():
		_store_idempotency(idempotency_key, result)
	return result


func has_spell(actor_npub: String, spell_id: String) -> bool:
	if not learned_spells.has(actor_npub):
		return false
	return (learned_spells[actor_npub] as Array).has(spell_id)


func get_unlocked_spells(actor_npub: String) -> Array:
	if not learned_spells.has(actor_npub):
		return []
	return (learned_spells[actor_npub] as Array).duplicate(true)


func is_on_cooldown(actor_npub: String, spell_id: String, now_ts: int) -> bool:
	return get_cooldown_remaining(actor_npub, spell_id, now_ts) > 0


func get_cooldown_remaining(actor_npub: String, spell_id: String, now_ts: int) -> int:
	if not cooldowns.has(actor_npub):
		return 0
	var actor_cds: Dictionary = cooldowns[actor_npub]
	if not actor_cds.has(spell_id):
		return 0
	return max(0, int(actor_cds[spell_id]) - now_ts)


func validate_cast(actor_npub: String, spell_id: String, actor_state: Dictionary, now_ts: int = 0) -> Dictionary:
	var reasons: Array = []
	if actor_npub.is_empty():
		reasons.append("missing_actor_npub")
	if not spells.has(spell_id):
		return {"ok": false, "reasons": ["unknown_spell"]}

	if not has_spell(actor_npub, spell_id):
		reasons.append("spell_not_learned")

	var cd_rem: int = get_cooldown_remaining(actor_npub, spell_id, now_ts)
	if cd_rem > 0:
		reasons.append("on_cooldown:%d" % cd_rem)

	var cur_mana: int = int(actor_state.get("mana", 0))
	var cur_stamina: int = int(actor_state.get("stamina", 0))
	var cur_blight: float = clampf(float(actor_state.get("blight", 0.0)), CORRUPTION_MIN, CORRUPTION_MAX)
	var cur_hollow: float = clampf(float(actor_state.get("hollowing", 0.0)), CORRUPTION_MIN, CORRUPTION_MAX)
	var inv: Dictionary = actor_state.get("reagents", {})

	var costs: Dictionary = get_effective_costs(spell_id, cur_blight, cur_hollow)
	if cur_mana < int(costs["mana_cost"]):
		reasons.append("insufficient_mana")
	if cur_stamina < int(costs["stamina_cost"]):
		reasons.append("insufficient_stamina")

	for reagent in costs["reagents"]:
		var r_id: String = str(reagent["id"])
		var r_need: int = int(reagent["count"])
		var r_have: int = int(inv.get(r_id, 0))
		if r_have < r_need:
			reasons.append("missing_reagent:%s" % r_id)

	var next_blight: float = cur_blight + float(costs["blight_cost"])
	var next_hollow: float = cur_hollow + float(costs["hollowing_cost"])
	if next_blight > CORRUPTION_MAX:
		reasons.append("blight_overflow")
	if next_hollow > CORRUPTION_MAX:
		reasons.append("hollowing_overflow")

	return {
		"ok": reasons.is_empty(),
		"reasons": reasons,
		"effective_costs": costs,
		"resulting_blight": clampf(next_blight, CORRUPTION_MIN, CORRUPTION_MAX),
		"resulting_hollowing": clampf(next_hollow, CORRUPTION_MIN, CORRUPTION_MAX)
	}


func cast_spell(actor_npub: String, spell_id: String, actor_state: Dictionary, idempotency_key: String = "", now_ts: int = 0) -> Dictionary:
	if not idempotency_key.is_empty() and applied_idempotency_keys.has(idempotency_key):
		var cached: Dictionary = applied_idempotency_keys[idempotency_key].duplicate(true)
		cached["duplicate"] = true
		return cached

	var check: Dictionary = validate_cast(actor_npub, spell_id, actor_state, now_ts)
	if not bool(check.get("ok", false)):
		return {
			"ok": false,
			"error": "cast_validation_failed",
			"reasons": check.get("reasons", []),
			"effective_costs": check.get("effective_costs", {})
		}

	var costs: Dictionary = check["effective_costs"]
	var updated_state: Dictionary = actor_state.duplicate(true)
	updated_state["mana"] = int(updated_state.get("mana", 0)) - int(costs["mana_cost"])
	updated_state["stamina"] = int(updated_state.get("stamina", 0)) - int(costs["stamina_cost"])
	updated_state["blight"] = snappedf(float(check["resulting_blight"]), 0.01)
	updated_state["hollowing"] = snappedf(float(check["resulting_hollowing"]), 0.01)

	var updated_reagents: Dictionary = (updated_state.get("reagents", {}) as Dictionary).duplicate(true)
	for reagent in costs["reagents"]:
		var r_id: String = str(reagent["id"])
		var r_need: int = int(reagent["count"])
		updated_reagents[r_id] = max(0, int(updated_reagents.get(r_id, 0)) - r_need)
	updated_state["reagents"] = updated_reagents

	if not cooldowns.has(actor_npub):
		cooldowns[actor_npub] = {}
	cooldowns[actor_npub][spell_id] = now_ts + int(costs["cooldown_sec"])

	var log_entry = {
		"actor_npub": actor_npub,
		"spell_id": spell_id,
		"ts": now_ts,
		"idempotency_key": idempotency_key,
		"costs": costs.duplicate(true)
	}
	cast_log.append(log_entry)

	var result = {
		"ok": true,
		"duplicate": false,
		"actor_npub": actor_npub,
		"spell_id": spell_id,
		"cooldown_until": int(cooldowns[actor_npub][spell_id]),
		"effective_costs": costs,
		"updated_state": updated_state
	}
	if not idempotency_key.is_empty():
		_store_idempotency(idempotency_key, result)
	return result


func get_ui_snapshot(actor_npub: String, now_ts: int = 0) -> Dictionary:
	var by_school: Dictionary = {}
	for sc in SCHOOLS:
		by_school[sc] = []

	var keys = spells.keys()
	keys.sort()
	for sid in keys:
		var s: Dictionary = spells[sid]
		var entry = s.duplicate(true)
		entry["unlocked"] = has_spell(actor_npub, str(sid))
		entry["cooldown_remaining"] = get_cooldown_remaining(actor_npub, str(sid), now_ts)
		by_school[str(s["school"])].append(entry)

	return {
		"domain": FED_DOMAIN,
		"director_auto_run": DIRECTOR_AUTO_RUN_DEFAULT,
		"actor_npub": actor_npub,
		"schools": by_school,
		"unlocked_count": get_unlocked_spells(actor_npub).size(),
		"total_spells": spells.size(),
		"bindings": {
			"kbm": {
				"cast": DEFAULT_CAST_BINDING_KBM,
				"cycle_school": "Tab",
				"next_spell": "E",
				"prev_spell": "R"
			},
			"controller": {
				"cast": DEFAULT_CAST_BINDING_PAD,
				"cycle_school": "Y",
				"next_spell": "D-Right",
				"prev_spell": "D-Left"
			}
		}
	}


func export_sorcery_event(event_type: String, data: Dictionary, actor_npub: String = "", idempotency_key: String = "", ts: int = 0) -> Dictionary:
	seq += 1
	var prev_id: String = last_event_id
	var event_id: String = "ev_%s_%d_%d" % [node_id, seq, _next_event_num]
	_next_event_num += 1
	last_event_id = event_id
	var idem: String = idempotency_key if not idempotency_key.is_empty() else "idem_%s" % event_id

	var envelope = {
		"seq": seq,
		"instance": instance_id,
		"ts": ts,
		"type": event_type,
		"prev": prev_id,
		"data": data.duplicate(true)
	}
	var tags: Array = [
		["d", FED_DOMAIN],
		["t", FED_TOPIC],
		["node", node_id],
		["idempotency-key", idem],
		["actor-npub", actor_npub]
	]
	return {
		"id": event_id,
		"kind": EVENT_KIND,
		"created_at": ts,
		"tags": tags,
		"content": JSON.stringify(envelope)
	}


func import_sorcery_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != EVENT_KIND:
		return {"ok": false, "error": "invalid_event_kind"}

	var event_id: String = str(event.get("id", ""))
	if event_id.is_empty():
		return {"ok": false, "error": "missing_event_id"}
	if applied_event_set.has(event_id):
		return {"ok": true, "applied": false, "reason": "duplicate_event_id"}

	var tag_map = _parse_tags(event.get("tags", []))
	if str(tag_map.get("d", "")) != FED_DOMAIN:
		return {"ok": false, "error": "invalid_domain_tag"}
	if str(tag_map.get("t", "")) != FED_TOPIC:
		return {"ok": false, "error": "invalid_topic_tag"}
	var ev_node: String = str(tag_map.get("node", ""))
	if ev_node.is_empty():
		return {"ok": false, "error": "missing_node_tag"}
	var idem: String = str(tag_map.get("idempotency-key", ""))
	var actor_npub: String = str(tag_map.get("actor-npub", ""))

	var raw_content: Variant = event.get("content", "")
	var envelope: Dictionary = {}
	if typeof(raw_content) == TYPE_DICTIONARY:
		envelope = raw_content
	else:
		var parsed: Variant = JSON.parse_string(str(raw_content))
		if typeof(parsed) != TYPE_DICTIONARY:
			return {"ok": false, "error": "invalid_envelope_json"}
		envelope = parsed

	for req_key in ["seq", "instance", "ts", "type", "prev", "data"]:
		if not envelope.has(req_key):
			return {"ok": false, "error": "missing_envelope_field", "field": req_key}

	var ev_seq: int = int(envelope["seq"])
	var ev_ts: int = int(envelope["ts"])
	var ev_type: String = str(envelope["type"])
	var data: Dictionary = envelope["data"] if typeof(envelope["data"]) == TYPE_DICTIONARY else {}

	var entity_key: String = _entity_key_for_event(ev_type, actor_npub, data, event_id)
	var candidate = {"seq": ev_seq, "ts": ev_ts, "node_id": ev_node, "id": event_id}
	if lww_cursor.has(entity_key) and not _is_lww_newer(candidate, lww_cursor[entity_key]):
		_remember_event_id(event_id)
		return {"ok": true, "applied": false, "reason": "lww_older", "entity_key": entity_key}

	var apply_res: Dictionary = {"ok": true}
	if ev_type == "spell_learn":
		apply_res = learn_spell(actor_npub, str(data.get("spell_id", "")), idem, ev_ts)
	elif ev_type == "spell_register":
		apply_res = register_spell(data)
	elif ev_type == "cooldown_set":
		var sid: String = str(data.get("spell_id", ""))
		var until_ts: int = int(data.get("cooldown_until", 0))
		if not cooldowns.has(actor_npub):
			cooldowns[actor_npub] = {}
		cooldowns[actor_npub][sid] = until_ts
		apply_res = {"ok": true, "spell_id": sid, "cooldown_until": until_ts}
	elif ev_type == "spell_cast_log":
		cast_log.append({
			"actor_npub": actor_npub,
			"spell_id": str(data.get("spell_id", "")),
			"ts": ev_ts,
			"idempotency_key": idem,
			"costs": data.get("costs", {})
		})
		apply_res = {"ok": true}
	else:
		return {"ok": false, "error": "unknown_event_type", "type": ev_type}

	if not bool(apply_res.get("ok", false)):
		return {"ok": false, "error": "apply_failed", "detail": apply_res}

	lww_cursor[entity_key] = candidate
	_remember_event_id(event_id)
	if ev_seq > seq:
		seq = ev_seq
	last_event_id = event_id
	return {"ok": true, "applied": true, "entity_key": entity_key, "result": apply_res}


func to_dict() -> Dictionary:
	return {
		"node_id": node_id,
		"instance_id": instance_id,
		"seq": seq,
		"last_event_id": last_event_id,
		"spells": spells.duplicate(true),
		"learned_spells": learned_spells.duplicate(true),
		"cooldowns": cooldowns.duplicate(true),
		"cast_log": cast_log.duplicate(true),
		"applied_event_ids": applied_event_ids.duplicate(true),
		"applied_idempotency_keys": applied_idempotency_keys.duplicate(true),
		"lww_cursor": lww_cursor.duplicate(true),
		"_next_event_num": _next_event_num
	}


func from_dict(data: Dictionary) -> void:
	node_id = str(data.get("node_id", DEFAULT_NODE_ID))
	instance_id = str(data.get("instance_id", "default"))
	seq = int(data.get("seq", 0))
	last_event_id = str(data.get("last_event_id", ""))
	if data.has("spells"):
		spells = (data["spells"] as Dictionary).duplicate(true)
	learned_spells = (data.get("learned_spells", {}) as Dictionary).duplicate(true)
	cooldowns = (data.get("cooldowns", {}) as Dictionary).duplicate(true)
	cast_log = (data.get("cast_log", []) as Array).duplicate(true)
	applied_event_ids = (data.get("applied_event_ids", []) as Array).duplicate(true)
	applied_event_set.clear()
	for eid in applied_event_ids:
		applied_event_set[str(eid)] = true
	applied_idempotency_keys = (data.get("applied_idempotency_keys", {}) as Dictionary).duplicate(true)
	lww_cursor = (data.get("lww_cursor", {}) as Dictionary).duplicate(true)
	_next_event_num = int(data.get("_next_event_num", 1))


func _ensure_actor_learned(actor_npub: String) -> Array:
	if not learned_spells.has(actor_npub):
		learned_spells[actor_npub] = []
	return learned_spells[actor_npub]


func _dfs_has_cycle(sid: String, state: Dictionary, stack: Array) -> bool:
	state[sid] = 1
	stack.append(sid)
	var prereqs: Array = spells[sid].get("prerequisites", [])
	for req_id in prereqs:
		var r = str(req_id)
		if not spells.has(r):
			continue
		var r_state = int(state.get(r, 0))
		if r_state == 1:
			stack.append(r)
			return true
		if r_state == 0 and _dfs_has_cycle(r, state, stack):
			return true
	stack.pop_back()
	state[sid] = 2
	return false


func _remember_event_id(event_id: String) -> void:
	if applied_event_set.has(event_id):
		return
	applied_event_ids.append(event_id)
	applied_event_set[event_id] = true
	while applied_event_ids.size() > MAX_APPLIED_IDS:
		var evicted: String = str(applied_event_ids.pop_front())
		applied_event_set.erase(evicted)


func _store_idempotency(key: String, result: Dictionary) -> void:
	applied_idempotency_keys[key] = result.duplicate(true)
	if applied_idempotency_keys.size() > MAX_APPLIED_IDS:
		var oldest = str(applied_idempotency_keys.keys()[0])
		applied_idempotency_keys.erase(oldest)


func _parse_tags(tags_raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if typeof(tags_raw) != TYPE_ARRAY:
		return out
	for pair in tags_raw:
		if typeof(pair) == TYPE_ARRAY and pair.size() >= 2:
			out[str(pair[0])] = str(pair[1])
	return out


func _entity_key_for_event(ev_type: String, actor_npub: String, data: Dictionary, fallback_id: String) -> String:
	if data.has("spell_id") and not actor_npub.is_empty():
		return "%s:%s:%s" % [ev_type, actor_npub, str(data["spell_id"])]
	if data.has("spell_id"):
		return "spell:" + str(data["spell_id"])
	return ev_type + ":" + fallback_id


func _is_lww_newer(candidate: Dictionary, current: Dictionary) -> bool:
	var c_seq = int(candidate.get("seq", 0))
	var cur_seq = int(current.get("seq", 0))
	if c_seq != cur_seq:
		return c_seq > cur_seq
	var c_ts = int(candidate.get("ts", 0))
	var cur_ts = int(current.get("ts", 0))
	if c_ts != cur_ts:
		return c_ts > cur_ts
	var c_node = str(candidate.get("node_id", ""))
	var cur_node = str(current.get("node_id", ""))
	if c_node != cur_node:
		return c_node > cur_node
	return str(candidate.get("id", "")) > str(current.get("id", ""))


static func selftest() -> Array:
	var errors: Array = []
	var _script = load("res://scripts/sorcery_spells.gd")
	var s = _script.new("argutara", "test_inst")

	if int(s.EVENT_KIND) != 30078:
		errors.append("EVENT_KIND must be 30078")
	if int(s.MAX_APPLIED_IDS) != 8192:
		errors.append("MAX_APPLIED_IDS must be 8192")
	if bool(s.DIRECTOR_AUTO_RUN_DEFAULT) != false:
		errors.append("DIRECTOR_AUTO_RUN_DEFAULT must be false")
	if str(s.DEFAULT_CAST_BINDING_KBM) != "Q":
		errors.append("KBM cast default must be Q")

	var all_spells: Array = s.list_spells()
	if all_spells.size() < 16:
		errors.append("Expected at least 16 spells across 4 schools")
	var acyclic_check: Dictionary = s.validate_spell_tree_acyclic()
	if not bool(acyclic_check.get("acyclic", false)):
		errors.append("Default spell tree contains a cycle")

	# Prerequisite enforcement.
	var bad_learn: Dictionary = s.learn_spell("npub1mage", "ember_furnace_skin", "idem_bad_1", 10)
	if bool(bad_learn.get("ok", true)):
		errors.append("Should reject learning tier 2 before prerequisite")

	var ok_learn: Dictionary = s.learn_spell("npub1mage", "ember_spark", "idem_l_1", 11)
	if not bool(ok_learn.get("ok", false)):
		errors.append("Should learn root spell ember_spark")

	# Corruption scaling check.
	var low_cost: Dictionary = s.get_effective_costs("ember_spark", 0.0, 0.0)
	var high_cost: Dictionary = s.get_effective_costs("ember_spark", 80.0, 50.0)
	if int(high_cost["mana_cost"]) <= int(low_cost["mana_cost"]):
		errors.append("High blight should scale mana cost upward")
	if float(high_cost["blight_cost"]) <= float(low_cost["blight_cost"]):
		errors.append("High blight should scale blight_cost upward")

	# Cast validation and execution + reagent deduction + cooldown.
	var state = {
		"mana": 50,
		"stamina": 20,
		"blight": 10.0,
		"hollowing": 5.0,
		"reagents": {"ember_dust": 2}
	}
	var cast_res: Dictionary = s.cast_spell("npub1mage", "ember_spark", state, "idem_c_1", 100)
	if not bool(cast_res.get("ok", false)):
		errors.append("Valid cast failed")
	if not s.is_on_cooldown("npub1mage", "ember_spark", 101):
		errors.append("Spell should be on cooldown immediately after cast")
	if s.is_on_cooldown("npub1mage", "ember_spark", 110):
		errors.append("Spell cooldown should have expired by ts=110")

	var cast_dup: Dictionary = s.cast_spell("npub1mage", "ember_spark", state, "idem_c_1", 101)
	if not bool(cast_dup.get("duplicate", false)):
		errors.append("Duplicate cast idempotency key not detected")

	# Reject missing reagent cleanly.
	var empty_state = {"mana": 50, "stamina": 20, "blight": 0.0, "hollowing": 0.0, "reagents": {}}
	var fail_cast: Dictionary = s.validate_cast("npub1mage", "ember_spark", empty_state, 200)
	if bool(fail_cast.get("ok", true)):
		errors.append("Cast without reagents should fail validation")

	# UI snapshot binding check.
	var snap: Dictionary = s.get_ui_snapshot("npub1mage", 101)
	if str(snap["bindings"]["kbm"]["cast"]) != "Q":
		errors.append("UI snapshot KBM cast binding must be Q")
	if not snap["bindings"].has("controller"):
		errors.append("UI snapshot missing controller parity")

	# Federation export / import + LWW test.
	var peer = _script.new("vanilla", "test_inst")
	var ev: Dictionary = s.export_sorcery_event("spell_learn", {"spell_id": "ember_spark"}, "npub1mage", "idem_fed_1", 300)
	var imp: Dictionary = peer.import_sorcery_event(ev)
	if not bool(imp.get("ok", false)) or not bool(imp.get("applied", false)):
		errors.append("Federation spell_learn import failed")
	if not peer.has_spell("npub1mage", "ember_spark"):
		errors.append("Peer did not learn synced spell")

	var older_ev: Dictionary = {
		"id": "ev_old_s1",
		"kind": 30078,
		"created_at": 100,
		"tags": [["d", "argutara-sorcery-spells"], ["t", "argutus-fed"], ["node", "hybrid"], ["idempotency-key", "idem_old_s"], ["actor-npub", "npub1mage"]],
		"content": JSON.stringify({"seq": 0, "instance": "test_inst", "ts": 100, "type": "spell_learn", "prev": "", "data": {"spell_id": "ember_spark"}})
	}
	var imp_old: Dictionary = peer.import_sorcery_event(older_ev)
	if bool(imp_old.get("applied", true)):
		errors.append("LWW should reject older sorcery event")

	# Persistence roundtrip.
	var saved: Dictionary = s.to_dict()
	var restored = _script.new()
	restored.from_dict(saved)
	if not restored.has_spell("npub1mage", "ember_spark"):
		errors.append("from_dict restore mismatch")

	return errors
