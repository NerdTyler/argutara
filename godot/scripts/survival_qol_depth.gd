class_name SurvivalQolDepth
extends RefCounted
## Survival/QoL depth (clean-room behavior): saturation/exhaustion
## regen rules, portable + per-player vault storage limits, inventory
## drag/quick-stack math, fishing odds, spawn/despawn bands.
## Death loot stays Argutara's non-degenerating grave (Tyler ruling),
## NOT a 5-minute despawn. Director OFF, no bosses, no coin burn.
## Selftest: load() + untyped vars (Godot 4.8 class_name trap).

const DIRECTOR_DEFAULT_ENABLED := false
const HAS_BOSS := false
const BURN_BPS := 0
const MAX_HUNGER := 20
const PORTABLE_SLOTS := 27
const VAULT_SLOTS := 27
const SPAWN_MIN_DIST := 24
const DESPAWN_SOFT_DIST := 32
const DESPAWN_HARD_DIST := 128

var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Exhaustion: every 4.0 exhaustion drains 1 saturation, then hunger.
static func apply_exhaustion(hunger: int, saturation: float, exhaustion: float) -> Dictionary:
	var h := hunger
	var s := saturation
	var e := exhaustion
	while e >= 4.0:
		e -= 4.0
		if s > 0.0:
			s = maxf(0.0, s - 1.0)
		else:
			h = maxi(0, h - 1)
	return {"hunger": h, "saturation": s, "exhaustion": e}

## Natural regen: hunger >= 18 heals slowly; full hunger+saturation
## heals fast; hunger 0 starves (floor by difficulty handled by caller).
static func regen_mode(hunger: int, saturation: float) -> String:
	if hunger <= 0:
		return "starving"
	if hunger >= 20 and saturation > 0.0:
		return "fast_regen"
	if hunger >= 18:
		return "slow_regen"
	return "none"

static func can_sprint(hunger: int) -> bool:
	return hunger > 6

## Portable storage: 27 slots, never nestable inside itself.
static func portable_store(item_is_portable: bool, used_slots: int) -> Dictionary:
	if item_is_portable:
		return {"ok": false, "reason": "nesting_banned"}
	if used_slots >= PORTABLE_SLOTS:
		return {"ok": false, "reason": "full"}
	return {"ok": true, "used_slots": used_slots + 1}

## Drag-distribute: split stack evenly across N slots, remainder first.
static func drag_distribute(stack: int, slots: int) -> Array:
	if slots <= 0 or stack <= 0:
		return []
	var base := stack / slots
	var rem := stack % slots
	var out: Array = []
	for i in slots:
		out.append(base + (1 if i < rem else 0))
	return out

## Fishing: base 85/10/5 fish/junk/treasure; treasure only in open
## water; luck raises treasure share.
static func fishing_table(open_water: bool, luck_level: int) -> Dictionary:
	var treasure := 0.05 + 0.021 * clampi(luck_level, 0, 3) if open_water else 0.0
	var junk := 0.10
	return {"fish": 1.0 - junk - treasure, "junk": junk, "treasure": treasure}

## Hostile spawn/despawn bands (behavioral): light 0, 24..128 spawn,
## soft despawn >32, instant >128. No exploding-grief mob exists.
static func spawn_band(light: int, dist: float) -> String:
	if dist > DESPAWN_HARD_DIST:
		return "instant_despawn"
	if dist > DESPAWN_SOFT_DIST:
		return "soft_despawn"
	if light == 0 and dist >= SPAWN_MIN_DIST:
		return "spawn_ok"
	return "no_spawn"

static func _expect(failures: Array, cond: bool, msg: String) -> void:
	if not cond:
		failures.append("survival_qol_depth: " + msg)

static func selftest() -> Array:
	var failures: Array = []
	var q = load("res://scripts/survival_qol_depth.gd").new()
	_expect(failures, not q.director_enabled, "director must default OFF")
	var ex = apply_exhaustion(20, 5.0, 9.0)
	_expect(failures, int(ex["hunger"]) == 20 and absf(float(ex["saturation"]) - 3.0) < 0.001, "exhaustion drains saturation first")
	_expect(failures, regen_mode(20, 1.0) == "fast_regen" and regen_mode(18, 0.0) == "slow_regen" and regen_mode(0, 0.0) == "starving", "regen modes")
	_expect(failures, can_sprint(7) and not can_sprint(6), "sprint hunger gate")
	_expect(failures, not bool(portable_store(true, 0)["ok"]), "portable nesting banned")
	_expect(failures, drag_distribute(10, 3) == [4, 3, 3], "drag distribute remainder first")
	var ft = fishing_table(true, 3)
	_expect(failures, absf(float(ft["treasure"]) - 0.113) < 0.002, "fishing treasure luck III ~11.3%")
	_expect(failures, float(fishing_table(false, 3)["treasure"]) == 0.0, "no treasure without open water")
	_expect(failures, spawn_band(0, 30.0) == "spawn_ok" and spawn_band(0, 200.0) == "instant_despawn" and spawn_band(5, 30.0) == "no_spawn", "spawn bands")
	return failures
