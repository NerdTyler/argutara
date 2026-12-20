class_name AutomationDepth
extends RefCounted
## Automation depth (clean-room behavior): item funnel pipelines,
## rising-edge ejectors, ward-pyramid aura, tide-ring aura.
## Signal/observer/comparator/push rules live in runewire_depth.gd.
## Director default OFF, no bosses, no coin burn.
## Selftest: load() + untyped vars (Godot 4.8 class_name trap).

const DIRECTOR_DEFAULT_ENABLED := false
const HAS_BOSS := false
const BURN_BPS := 0
const FUNNEL_COOLDOWN_TICKS := 8
const FUNNEL_SLOTS := 5

var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

## Funnel: moves 1 item per cooldown from above/source to target if
## target has room; locked by signal (powered = paused).
static func funnel_transfer(source_count: int, target_free: int, powered: bool, cooldown_left: int) -> Dictionary:
	if powered:
		return {"moved": 0, "cooldown": cooldown_left, "reason": "locked_by_signal"}
	if cooldown_left > 0:
		return {"moved": 0, "cooldown": cooldown_left - 1, "reason": "cooldown"}
	if source_count <= 0 or target_free <= 0:
		return {"moved": 0, "cooldown": 0, "reason": "empty_or_full"}
	return {"moved": 1, "cooldown": FUNNEL_COOLDOWN_TICKS, "reason": "ok"}

## Ejector: fires only on rising edge; dropper variant never activates
## the item (no projectile/placement), dispenser variant does.
static func ejector_edge(prev_powered: bool, powered: bool, activates_item: bool, inventory_count: int) -> Dictionary:
	var rising := powered and not prev_powered
	if not rising or inventory_count <= 0:
		return {"fired": false, "activated": false}
	return {"fired": true, "activated": activates_item}

## Ward pyramid: complete layers 1..4 scale aura radius/strength;
## incomplete layer grants nothing beyond last complete layer.
static func ward_pyramid(complete_layers: int) -> Dictionary:
	var layers := clampi(complete_layers, 0, 4)
	return {"layers": layers, "radius": 20 + 10 * layers if layers > 0 else 0,
		"secondary_effect": layers >= 4, "has_boss": false}

## Tide ring: frame blocks around core scale underwater aura radius;
## minimum frame required before any effect.
static func tide_ring(frame_blocks: int) -> Dictionary:
	if frame_blocks < 16:
		return {"active": false, "radius": 0}
	return {"active": true, "radius": mini(96, 32 + (frame_blocks - 16) * 2)}

## Container fullness signal 0..15 (comparator readout source).
static func fullness_signal(used_slots: int, total_slots: int, stack_fraction: float) -> int:
	if total_slots <= 0:
		return 0
	var frac := clampf((float(used_slots) + clampf(stack_fraction, 0.0, 1.0)) / float(total_slots), 0.0, 1.0)
	if frac <= 0.0:
		return 0
	return clampi(1 + int(frac * 14.0), 1, 15)

static func _expect(failures: Array, cond: bool, msg: String) -> void:
	if not cond:
		failures.append("automation_depth: " + msg)

static func selftest() -> Array:
	var failures: Array = []
	var a = load("res://scripts/automation_depth.gd").new()
	_expect(failures, not a.director_enabled, "director must default OFF")
	_expect(failures, int(funnel_transfer(5, 5, false, 0)["moved"]) == 1, "funnel moves one")
	_expect(failures, int(funnel_transfer(5, 5, true, 0)["moved"]) == 0, "funnel signal lock")
	_expect(failures, int(funnel_transfer(5, 0, false, 0)["moved"]) == 0, "funnel full target")
	_expect(failures, bool(ejector_edge(false, true, true, 3)["activated"]), "dispenser rising edge")
	_expect(failures, not bool(ejector_edge(true, true, true, 3)["fired"]), "no refire while held")
	_expect(failures, bool(ejector_edge(false, true, false, 3)["fired"]) and not bool(ejector_edge(false, true, false, 3)["activated"]), "dropper never activates")
	_expect(failures, int(ward_pyramid(4)["radius"]) == 60 and bool(ward_pyramid(4)["secondary_effect"]), "ward pyramid tier 4")
	_expect(failures, int(ward_pyramid(0)["radius"]) == 0, "ward pyramid none")
	_expect(failures, not bool(tide_ring(10)["active"]) and bool(tide_ring(16)["active"]), "tide ring minimum frame")
	_expect(failures, fullness_signal(0, 27, 0.0) == 0 and fullness_signal(27, 27, 1.0) == 15, "fullness 0..15")
	return failures
