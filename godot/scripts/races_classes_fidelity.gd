# MIT License - Argutara races/classes fidelity validator.
# Tyler ruling: copy Argutus plugin rulings exactly (docs/PLUGIN_SCOPE.md §4/§10).
# The reconciliation matrix is therefore RESOLVED BY PLUGIN RULING: the locked
# rosters in races_classes.gd are the approved sets, locked_mode defaults ON,
# and only genuinely undecided items (legacy migration destinations and class
# passive/talent numbers) remain flagged. Tyler reconciled the race count:
# 10 base races, with vampire/werewolf in the single subrace slot.
#
# Preload guidance (Godot 4.8 class_name trap fix):
#   const RacesClassesFidelityMod = preload("res://scripts/races_classes_fidelity.gd")
# Never shadow `RacesClassesFidelity` with a preload constant.

class_name RacesClassesFidelity
extends RefCounted

const SCHEMA_VERSION := "2.0.0"
const LICENSE_TAG := "MIT"
const MODULE_LANE := "races-classes-plugin-ruling"

const STATUS_MATCHED := "MATCHED"
const STATUS_RESOLVED := "RESOLVED_BY_PLUGIN_RULING"
const STATUS_INVENTED_UNCONFIRMED := "INVENTED_UNCONFIRMED"
const STATUS_DIVERGENT := "DIVERGENT"
const STATUS_MISSING_SOURCE := "MISSING_SOURCE"
const STATUS_UNDECIDED := "UNDECIDED_FLAGGED"
const VALID_STATUSES := [
	STATUS_MATCHED, STATUS_RESOLVED, STATUS_INVENTED_UNCONFIRMED,
	STATUS_DIVERGENT, STATUS_MISSING_SOURCE, STATUS_UNDECIDED,
]

const DIRECTOR_DEFAULT_ENABLED := false
const BURN_BPS := 0
const DEFAULT_LOCKED_MODE := true

# Locked rosters (§4 named races; §10 twenty classes). Tyler reconciled the
# old 11 count: 10 base races plus vampire/werewolf as mutually exclusive
# options in one subrace slot. No 11th base race is approved or invented.
const APPROVED_RACES := ["human", "elf", "dwarf", "orc", "halfling", "tiefling",
	"merfolk", "demon", "aarakocra", "treant"]
const APPROVED_SUBRACES := ["none", "vampire", "werewolf"]
const MUTUAL_EXCLUSION_SUBRACES := ["vampire", "werewolf"]
const APPROVED_CLASSES := ["warrior", "paladin", "hunter", "rogue", "priest",
	"death_knight", "shaman", "mage", "warlock", "monk", "druid",
	"demon_hunter", "evoker", "barbarian", "sorcerer", "necromancer",
	"witch_doctor", "spiritborn", "crusader", "wizard"]
# Race/subrace signature actives only — classes have NO actives in v1 (§10).
const APPROVED_ABILITIES := ["rally", "entangle", "stoneform", "war_cry",
	"vanish", "inferno", "tidal_surge", "flame_leap", "dive_bomb", "bloom",
	"summon_thrall", "pack_howl"]
const APPROVED_STAT_KEYS := ["max_hp", "move_speed_mult", "xp_mult",
	"hunger_drain_mult", "melee_damage_mult", "bow_damage_mult",
	"fall_damage_mult", "fire_damage_mult", "freeze_damage_mult",
	"healing_potion_mult", "ore_double_drop_chance", "crop_double_drop_chance",
	"trident_damage_mult_ocean", "trident_damage_mult_freshwater",
	"dry_out_sec", "hunger_drain_mult_no_sunlight", "scale"]
# Legacy ids from the invented roster: migrated on load, never approved.
const LEGACY_RACE_ALIASES := {"halffolk": "halfling", "ashenborn": "human"}
const LEGACY_CLASS_ALIASES := {"warden": "warrior", "ranger": "hunter",
	"smith": "warrior", "arcanist": "mage", "skirmisher": "rogue",
	"envoy": "priest"}

var _director_enabled: bool = DIRECTOR_DEFAULT_ENABLED
var _default_locked_mode: bool = DEFAULT_LOCKED_MODE
var _custom_rulings: Dictionary = {}


func get_module_metadata() -> Dictionary:
	var matrix: Array = get_reconciliation_matrix()
	var counts := {}
	for st in VALID_STATUSES:
		counts[st] = 0
	for row in matrix:
		var st: String = str(row.get("status", STATUS_MISSING_SOURCE))
		if counts.has(st):
			counts[st] = int(counts[st]) + 1
	return {
		"lane": MODULE_LANE,
		"schema_version": SCHEMA_VERSION,
		"license": LICENSE_TAG,
		"director_default_enabled": DIRECTOR_DEFAULT_ENABLED,
		"burn_bps": BURN_BPS,
		"open_ruling_flags": ["LEGACY_MIGRATION_DESTINATIONS",
			"CLASS_PASSIVE_TALENT_NUMBERS"],
		"status_counts": counts,
		"total_entries": matrix.size(),
		"divergences_count": list_divergences().size(),
		"default_locked_mode": _default_locked_mode,
		"approved_races": APPROVED_RACES.duplicate(),
		"approved_classes": APPROVED_CLASSES.duplicate(),
		"approved_subraces": APPROVED_SUBRACES.duplicate(),
	}


func _row(id: String, category: String, element: String, status: String, notes: String) -> Dictionary:
	return {"id": id, "category": category, "round4_element": element,
		"locked_source_ref": "docs/PLUGIN_SCOPE.md §4/§10 (Tyler: copy plugin rulings exactly)",
		"status": status,
		"divergence_flag": "" if status in [STATUS_MATCHED, STATUS_RESOLVED] else id.to_upper(),
		"ruling_options": ["resolved_by_plugin_ruling"] if status == STATUS_RESOLVED else ["tyler_ruling_needed"],
		"notes": notes}


func get_reconciliation_matrix() -> Array:
	var rows: Array = [
		_row("race_roster_locked", "race", "10 named races", STATUS_RESOLVED,
			"human/elf/dwarf/orc/halfling/tiefling/merfolk/demon/aarakocra/treant per §4 perk/drawback pairs, HP 12-26."),
		_row("race_count_discrepancy", "race", "10 base races + subrace slot", STATUS_RESOLVED,
			"Tyler reconciled the old 11 count: human/elf/dwarf/orc/halfling/tiefling/merfolk/demon/aarakocra/treant are the base races; vampire and werewolf are mutually exclusive subraces, not base races. No 11th base race exists or is invented."),
		_row("race_halffolk", "race", "halffolk", STATUS_RESOLVED,
			"Renamed to locked halfling; legacy saves alias halffolk->halfling on load."),
		_row("race_ashenborn", "race", "ashenborn", STATUS_RESOLVED,
			"Invented race removed. Legacy saves alias ashenborn->human (destination FLAGGED: plugins do not decide migration)."),
		_row("races_added", "race", "tiefling/merfolk/demon/aarakocra/treant", STATUS_RESOLVED,
			"Missing locked races added with §4 stats and signature actives."),
		_row("race_permanent", "race_rule", "set_race free/instant", STATUS_RESOLVED,
			"Race pick permanent; set_race only initial pick or admin flag (§4). Informed pick pros/cons exposed."),
		_row("signature_actives", "ability", "no race actives", STATUS_RESOLVED,
			"One signature active per race + subrace actives, cooldown-only, no mana (§4)."),
		_row("subrace_vampire", "subrace", "vampire", STATUS_RESOLVED,
			"Single subrace slot overlay; night package, lifesteal 20%, sunlight DoT, blood feeding, Summon Thrall cd 90 (§4)."),
		_row("subrace_werewolf", "subrace", "werewolf", STATUS_RESOLVED,
			"Same slot, mutually exclusive with vampire; morph scale 2.0, Pack Howl cd 90, full-moon forced form (§4)."),
		_row("subrace_mutual_exclusion", "subrace_rule", "vampire <-> werewolf", STATUS_RESOLVED,
			"Enforced locally, on load, and on federation import."),
		_row("class_roster_locked", "class", "20 WoW+Diablo classes", STATUS_RESOLVED,
			"Warrior..Wizard union per §10; not race-bound."),
		_row("class_list_round4", "class", "warden/ranger/smith/arcanist/skirmisher/envoy", STATUS_RESOLVED,
			"Invented 6 removed; legacy saves alias to closest locked class (destinations FLAGGED for Tyler)."),
		_row("class_actives_removed", "ability", "class actives with mana/stamina", STATUS_RESOLVED,
			"NO class actives in v1, no mana/energy (§10). get_class_abilities returns []."),
		_row("class_switch_fee", "class_rule", "set_class free/instant", STATUS_RESOLVED,
			"First pick free and binding; switch flat 500 to a named recipient, no burn (§10)."),
		_row("stat_scale", "stat_modifier", "HP-100/D&D attributes", STATUS_RESOLVED,
			"Replaced with §4 HP 12-26 perk/drawback numbers; no invented subrace/class stat deltas."),
		_row("class_passive_numbers", "stat_modifier", "class passives/talents", STATUS_UNDECIDED,
			"Plugins give no passive/talent numbers; placeholders only, no talent trees invented. Tyler/plugin numbers needed."),
		_row("legacy_migration_destinations", "migration", "ashenborn + invented classes", STATUS_UNDECIDED,
			"ashenborn->human and warden/ranger/smith/arcanist/skirmisher/envoy aliases are integrator choices, not plugin rulings."),
		_row("federation_sync_boundary", "interop", "character sheet federation sync", STATUS_RESOLVED,
			"Unitary character record (race/subrace/class) syncs kind 30078; no balances in payload."),
	]
	for i in range(rows.size()):
		var r: Dictionary = rows[i]
		var rid: String = str(r["id"])
		if _custom_rulings.has(rid):
			r["applied_ruling"] = str(_custom_rulings[rid])
			rows[i] = r
	return rows


# Open items only: resolved/matched rows are not divergences.
func list_divergences() -> Array:
	var out: Array = []
	for row in get_reconciliation_matrix():
		if str(row.get("status", "")) not in [STATUS_MATCHED, STATUS_RESOLVED]:
			out.append(row)
	return out


func record_ruling(entry_id: String, ruling: String) -> Dictionary:
	if entry_id.strip_edges().length() == 0:
		return {"ok": false, "error": "entry_id must be non-empty"}
	var valid_ruling: bool = ruling in ["keep", "revise", "remove", "verify_source",
		"resolved_by_plugin_ruling", "tyler_ruling_needed"]
	if not valid_ruling:
		return {"ok": false, "error": "invalid ruling: " + ruling}
	var found: bool = false
	for row in get_reconciliation_matrix():
		if str(row.get("id", "")) == entry_id:
			found = true
			break
	if not found:
		return {"ok": false, "error": "unknown matrix entry_id: " + entry_id}
	_custom_rulings[entry_id] = ruling
	return {"ok": true, "entry_id": entry_id, "ruling": ruling}


# Locked by default; approved sets default to the locked rosters. lock_config
# may override any approved_* list or set locked_mode false (compatibility:
# unapproved entries warn instead of erroring; mutex always errors).
func validate_locked_roster(sheet: Dictionary, lock_config: Dictionary = {}) -> Dictionary:
	var locked_mode: bool = bool(lock_config.get("locked_mode", _default_locked_mode))
	var errors: Array = []
	var warnings: Array = []
	var unapproved: Array = []

	var approved_races: Array = _to_string_array(lock_config.get("approved_races", APPROVED_RACES))
	var approved_subraces: Array = _to_string_array(lock_config.get("approved_subraces", APPROVED_SUBRACES))
	var approved_classes: Array = _to_string_array(lock_config.get("approved_classes", APPROVED_CLASSES))
	var approved_abilities: Array = _to_string_array(lock_config.get("approved_abilities", APPROVED_ABILITIES))
	var approved_stats: Array = _to_string_array(lock_config.get("approved_stat_keys", APPROVED_STAT_KEYS))

	var subraces: Array = _to_string_array(sheet.get("subraces", []))
	for key in ["subrace", "subrace_id"]:
		var single_sr: String = str(sheet.get(key, "")).strip_edges().to_lower()
		if single_sr.length() > 0 and not subraces.has(single_sr):
			subraces.append(single_sr)
	if subraces.has("vampire") and subraces.has("werewolf"):
		errors.append("subrace conflict: vampire and werewolf are mutually exclusive")

	var race: String = str(sheet.get("race", sheet.get("race_id", ""))).strip_edges().to_lower()
	if race.length() == 0:
		errors.append("sheet race must be non-empty")
	elif LEGACY_RACE_ALIASES.has(race):
		warnings.append("legacy race " + race + " migrates to " + str(LEGACY_RACE_ALIASES[race]))
		unapproved.append({"category": "race", "value": race, "migrates_to": LEGACY_RACE_ALIASES[race]})
		if locked_mode and race == "ashenborn":
			errors.append("removed invented race: ashenborn (legacy alias to human on load only)")
	elif not approved_races.has(race):
		unapproved.append({"category": "race", "value": race})
		if locked_mode:
			errors.append("unapproved race: " + race)
		else:
			warnings.append("unapproved race: " + race + " (compatibility mode)")

	for sr in subraces:
		if not approved_subraces.has(sr):
			unapproved.append({"category": "subrace", "value": sr})
			if locked_mode:
				errors.append("unapproved subrace: " + sr)
			else:
				warnings.append("unapproved subrace: " + sr + " (compatibility mode)")

	var char_class: String = str(sheet.get("class", sheet.get("char_class",
		sheet.get("class_id", "")))).strip_edges().to_lower().replace(" ", "_")
	if char_class.length() > 0:
		if LEGACY_CLASS_ALIASES.has(char_class):
			warnings.append("legacy class " + char_class + " migrates to " + str(LEGACY_CLASS_ALIASES[char_class]))
			unapproved.append({"category": "class", "value": char_class,
				"migrates_to": LEGACY_CLASS_ALIASES[char_class]})
			if locked_mode:
				errors.append("removed invented class: " + char_class)
		elif not approved_classes.has(char_class):
			unapproved.append({"category": "class", "value": char_class})
			if locked_mode:
				errors.append("unapproved class: " + char_class)
			else:
				warnings.append("unapproved class: " + char_class + " (compatibility mode)")

	for ab in _to_string_array(sheet.get("abilities", [])):
		if not approved_abilities.has(ab):
			unapproved.append({"category": "ability", "value": ab})
			if locked_mode:
				errors.append("unapproved ability: " + ab)
			else:
				warnings.append("unapproved ability: " + ab + " (compatibility mode)")

	var raw_stats: Variant = sheet.get("stat_modifiers", sheet.get("stats", {}))
	if typeof(raw_stats) == TYPE_DICTIONARY:
		for key in (raw_stats as Dictionary).keys():
			var ks: String = str(key).strip_edges().to_lower()
			if ks in ["max_mana", "max_stamina", "mana", "energy"]:
				unapproved.append({"category": "stat_modifier", "value": ks})
				if locked_mode:
					errors.append("mana/energy stat not in locked design: " + ks)
				else:
					warnings.append("mana/energy stat not in locked design: " + ks)
			elif not approved_stats.has(ks):
				unapproved.append({"category": "stat_modifier", "value": ks})
				if locked_mode:
					errors.append("unapproved stat modifier: " + ks)
				else:
					warnings.append("unapproved stat modifier: " + ks + " (compatibility mode)")

	return {
		"ok": errors.size() == 0,
		"locked_mode": locked_mode,
		"errors": errors,
		"warnings": warnings,
		"unapproved": unapproved,
		"open_ruling_flags": get_module_metadata()["open_ruling_flags"],
	}


static func _to_string_array(value: Variant) -> Array:
	var out: Array = []
	if typeof(value) != TYPE_ARRAY:
		return out
	for item in (value as Array):
		var s: String = str(item).strip_edges().to_lower()
		if s.length() > 0:
			out.append(s)
	return out


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"director_enabled": _director_enabled,
		"default_locked_mode": _default_locked_mode,
		"custom_rulings": _custom_rulings.duplicate(true),
		"open_ruling_flags": get_module_metadata()["open_ruling_flags"],
	}


static func from_dict(data: Dictionary):
	var script_res = load("res://scripts/races_classes_fidelity.gd")
	var inst = script_res.new()
	inst._director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	inst._default_locked_mode = bool(data.get("default_locked_mode", DEFAULT_LOCKED_MODE))
	var raw_rulings: Variant = data.get("custom_rulings", {})
	if typeof(raw_rulings) == TYPE_DICTIONARY:
		inst._custom_rulings = (raw_rulings as Dictionary).duplicate(true)
	return inst


static func selftest() -> Array:
	var results: Array = []
	var script_res = load("res://scripts/races_classes_fidelity.gd")
	var inst = script_res.new()
	var matrix: Array = inst.get_reconciliation_matrix()
	var meta: Dictionary = inst.get_module_metadata()
	var counts: Dictionary = meta.get("status_counts", {})

	results.append({"name": "matrix_resolved_by_plugin_ruling",
		"ok": matrix.size() >= 15 and int(counts.get(STATUS_RESOLVED, 0)) >= 12
			and int(counts.get(STATUS_DIVERGENT, -1)) == 0
			and int(counts.get(STATUS_MISSING_SOURCE, -1)) == 0})
	results.append({"name": "locked_mode_default_true",
		"ok": bool(meta.get("default_locked_mode", false))})
	results.append({"name": "approved_rosters_locked",
		"ok": (meta["approved_races"] as Array).size() == 10
			and (meta["approved_classes"] as Array).size() == 20
			and (meta["approved_races"] as Array).has("halfling")
			and not (meta["approved_races"] as Array).has("ashenborn")})

	# Default (locked) validation accepts a locked sheet, rejects invented ids.
	var clean = inst.validate_locked_roster({"race": "treant", "subraces": ["vampire"],
		"class": "druid", "abilities": ["bloom"], "stat_modifiers": {"max_hp": 22}})
	results.append({"name": "locked_default_accepts_locked_sheet",
		"ok": bool(clean.get("ok", false)) and bool(clean.get("locked_mode", false))})
	var invented = inst.validate_locked_roster({"race": "ashenborn", "subraces": [],
		"class": "warden", "abilities": ["cinder_bolt"],
		"stat_modifiers": {"max_mana": 90}})
	results.append({"name": "locked_default_rejects_invented",
		"ok": not bool(invented.get("ok", true)) and (invented.get("errors", []) as Array).size() >= 4})
	var legacy = inst.validate_locked_roster({"race": "halffolk", "class": "hunter"})
	results.append({"name": "legacy_halffolk_warns_migration",
		"ok": bool(legacy.get("ok", false)) and (legacy.get("warnings", []) as Array).size() > 0})
	var compat = inst.validate_locked_roster({"race": "ashenborn", "class": "warden"},
		{"locked_mode": false})
	results.append({"name": "compat_mode_warns_not_blocks",
		"ok": bool(compat.get("ok", false))})

	var conflict = inst.validate_locked_roster({"race": "human",
		"subraces": ["vampire", "werewolf"], "class": "warrior"})
	var conflict_compat = inst.validate_locked_roster({"race": "human",
		"subraces": ["vampire", "werewolf"], "class": "warrior"}, {"locked_mode": false})
	results.append({"name": "vampire_werewolf_mutex_enforced",
		"ok": not bool(conflict.get("ok", true)) and not bool(conflict_compat.get("ok", true))})

	# Only undecided items remain as divergences.
	var div_ids: Array = []
	for d in inst.list_divergences():
		div_ids.append(str(d.get("id", "")))
	results.append({"name": "only_undecided_flagged",
		"ok": not div_ids.has("race_count_discrepancy")
			and div_ids.has("class_passive_numbers")
			and not div_ids.has("race_roster_locked")})

	var r_res = inst.record_ruling("race_count_discrepancy", "resolved_by_plugin_ruling")
	var restored = script_res.from_dict(inst.to_dict())
	var ruling_ok: bool = false
	for row in restored.get_reconciliation_matrix():
		if str(row.get("id", "")) == "race_count_discrepancy" \
				and str(row.get("applied_ruling", "")) == "resolved_by_plugin_ruling":
			ruling_ok = true
	results.append({"name": "ruling_and_roundtrip_serialization",
		"ok": bool(r_res.get("ok", false)) and ruling_ok
			and bool(restored.get_module_metadata().get("default_locked_mode", false))})
	results.append({"name": "director_off_zero_burn",
		"ok": not bool(meta.get("director_default_enabled", true))
			and int(meta.get("burn_bps", -1)) == 0})

	var failures: Array = []
	for r in results:
		if not bool(r.get("ok", false)):
			failures.append("races_classes_fidelity: " + str(r.get("name", "?")))
	return failures
