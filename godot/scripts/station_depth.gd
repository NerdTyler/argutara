class_name StationDepth
extends RefCounted
## Crafting-station depth (clean-room behavior): whetstone disenchant,
## shape-cutter, map table, template forge, compost bin, hearth-fire
## cooking, banner loom. Original dark-fantasy names; no coin economy
## here (burn_bps 0), Director default OFF, no bosses.
## Selftest: load() + untyped vars (Godot 4.8 class_name trap).

const DIRECTOR_DEFAULT_ENABLED := false
const HAS_BOSS := false
const BURN_BPS := 0
const COMPOST_MAX_LEVEL := 7
const HEARTH_SLOTS := 4
const HEARTH_COOK_TICKS := 600

var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Whetstone: strip enchants, refund partial XP (floor half of invested),
## repair combine of two same items sums durability +5% bonus, capped.
static func whetstone_disenchant(enchant_xp_invested: int) -> Dictionary:
	if enchant_xp_invested < 0:
		return {"ok": false, "reason": "negative_xp"}
	return {"ok": true, "xp_refunded": enchant_xp_invested / 2, "enchants_removed": true, "burned_coins": 0}

static func whetstone_combine(dur_a: int, dur_b: int, max_dur: int) -> Dictionary:
	if max_dur <= 0 or dur_a < 0 or dur_b < 0:
		return {"ok": false, "reason": "invalid_durability"}
	var bonus := int(max_dur * 0.05)
	return {"ok": true, "durability": mini(max_dur, dur_a + dur_b + bonus)}

## Shape-cutter: exact 1:1 conversion, no remainder loss.
static func shape_cut(input_count: int, recipe_output_per_input: int) -> Dictionary:
	if input_count <= 0 or recipe_output_per_input <= 0:
		return {"ok": false, "reason": "invalid_count"}
	return {"ok": true, "output": input_count * recipe_output_per_input, "remainder": 0}

## Map table: scale doubles coverage per step (max 4 steps), lock freezes.
static func map_scale(current_step: int, locked: bool) -> Dictionary:
	if locked:
		return {"ok": false, "reason": "map_locked"}
	if current_step >= 4:
		return {"ok": false, "reason": "max_scale"}
	return {"ok": true, "step": current_step + 1, "coverage_blocks": 128 * (1 << (current_step + 1))}

## Template forge: upgrade requires template + base + material, template
## consumed only on success; trim is cosmetic, no stat change.
static func template_forge(has_template: bool, has_base: bool, has_material: bool) -> Dictionary:
	if not (has_template and has_base and has_material):
		return {"ok": false, "reason": "missing_ingredient", "template_consumed": false}
	return {"ok": true, "template_consumed": true, "burned_coins": 0}

## Compost bin: each organic input may raise level; at max, next
## interaction harvests one bone-meal equivalent and resets.
static func compost_add(level: int, chance_roll: float, success_chance: float) -> Dictionary:
	if level >= COMPOST_MAX_LEVEL:
		return {"ok": true, "level": 0, "harvested": 1}
	var raised := chance_roll < clampf(success_chance, 0.0, 1.0)
	return {"ok": true, "level": level + (1 if raised else 0), "harvested": 0}

## Hearth-fire: 4 slots cook in parallel, no fuel, signal smoke taller.
static func hearth_tick(slots: Array, ticks: int) -> Dictionary:
	var out: Array = []
	var done := 0
	for s in slots.slice(0, HEARTH_SLOTS):
		var p := int(s.get("progress", 0)) + ticks
		if p >= HEARTH_COOK_TICKS and str(s.get("item", "")) != "":
			done += 1
			out.append({"item": "", "progress": 0, "cooked": str(s.get("cooked_item", ""))})
		else:
			out.append({"item": str(s.get("item", "")), "progress": p, "cooked": ""})
	return {"slots": out, "cooked_count": done, "fuel_used": 0}

## Banner loom: pattern + dye applied, banner count unchanged.
static func loom_apply(banners: int, has_pattern: bool, has_dye: bool) -> Dictionary:
	if banners <= 0 or not has_dye:
		return {"ok": false, "reason": "missing_banner_or_dye"}
	return {"ok": true, "banners": banners, "pattern_applied": has_pattern}

static func _expect(failures: Array, cond: bool, msg: String) -> void:
	if not cond:
		failures.append("station_depth: " + msg)

static func selftest() -> Array:
	var failures: Array = []
	var s = load("res://scripts/station_depth.gd").new()
	_expect(failures, not s.director_enabled, "director must default OFF")
	_expect(failures, int(whetstone_disenchant(30)["xp_refunded"]) == 15, "whetstone half XP refund")
	_expect(failures, int(whetstone_combine(40, 40, 100)["durability"]) == 85, "whetstone combine bonus")
	_expect(failures, int(whetstone_combine(90, 90, 100)["durability"]) == 100, "whetstone combine cap")
	_expect(failures, int(shape_cut(3, 2)["output"]) == 6, "shape cutter 1:1")
	_expect(failures, int(map_scale(0, false)["coverage_blocks"]) == 256, "map scale doubles")
	_expect(failures, not bool(map_scale(4, false)["ok"]) and not bool(map_scale(0, true)["ok"]), "map scale caps/lock")
	_expect(failures, bool(template_forge(true, true, true)["ok"]) and not bool(template_forge(false, true, true)["template_consumed"]), "template forge gating")
	_expect(failures, int(compost_add(7, 0.0, 1.0)["harvested"]) == 1, "compost harvest at max")
	_expect(failures, int(compost_add(3, 0.1, 0.65)["level"]) == 4, "compost raise")
	var h = hearth_tick([{"item": "raw_meat", "cooked_item": "cooked_meat", "progress": 599}], 1)
	_expect(failures, int(h["cooked_count"]) == 1 and int(h["fuel_used"]) == 0, "hearth cooks fuel-free")
	_expect(failures, bool(loom_apply(1, true, true)["ok"]), "loom apply")
	return failures
