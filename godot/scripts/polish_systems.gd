class_name PolishSystems
extends RefCounted
## Polish systems (do-it-all gap fill, 2026-12-19): standalone,
## main.gd-free module. Nothing here is wired into the live game yet;
## main.gd (or a future lane) preloads this, feeds it context, and
## applies the returned specs/poses/gains. Keeping it pure logic +
## node factories means every piece is headless-selftestable.
##
## Contents:
##   1. Particle burst specs + CPUParticles3D factory (block break,
##      hit, crit, death, xp, enchant, splash, ...). Ambient/weather
##      particles already live in content_visuals.gd; one-shot event
##      bursts did not exist anywhere.
##   2. First-person hand swing / bob / equip curves + third-person
##      camera offset with wall clearance. No viewmodel existed.
##   3. Ambience mixer logic: cave / rain / thunder / birds / wind /
##      water / night gains from biome+weather+depth+time, smoothed,
##      with thunder + bird-chirp event scheduling and captions.
##      (Biome ambience *names* existed in content_systems.gd; no
##      audio gain logic consumed them.)
##   4. Recipe/advancement toast queue: priority, dedupe, fade,
##      burst coalescing ("5 new recipes unlocked"), seen-set
##      serialize/restore. main.gd toast() is a single label that
##      overwrites itself.
##   5. Accessibility settings model: defaults, validation/clamping,
##      presets, and an apply-plan of derived scales (flash, bob,
##      particles, shake, captions). Several main.gd toggles
##      (subtitles, reduce_flashing, reduced_motion, text_scale)
##      are stored but never consumed; this is the consuming model.
##   6. Render-distance auto-tune controller: EMA fps, sustained-
##      threshold hysteresis, cooldown, warmup, manual lock. main.gd
##      has a cruder 4s instantaneous-fps version; this is the
##      drop-in replacement logic.
##   7. Tutorial step tracker (flags -> next hint). main.gd's
##      tutorial is one /tutorial chat line.
##
## Bosses are explicitly out of scope here (deferred to a later
## combat update; see docs/QUEUE.md).

# ---------------------------------------------------------------------------
# 1. Particle burst specs
# ---------------------------------------------------------------------------
# amount/lifetime/speed are base values at intensity 1.0, quality 3.
# gravity is Vector3; spread is degrees; size is box edge in metres.
const BURST_SPECS := {
	"block_break": {"amount": 26, "lifetime": 0.55, "speed_min": 1.2,
		"speed_max": 3.2, "gravity": Vector3(0, -9.0, 0), "spread": 55.0,
		"size": 0.055, "color": Color(0.62, 0.55, 0.48, 1.0),
		"damping": 1.2, "explosiveness": 0.92},
	"block_place": {"amount": 8, "lifetime": 0.35, "speed_min": 0.5,
		"speed_max": 1.4, "gravity": Vector3(0, -3.0, 0), "spread": 70.0,
		"size": 0.04, "color": Color(0.85, 0.82, 0.75, 0.8),
		"damping": 2.0, "explosiveness": 0.9},
	"hit": {"amount": 10, "lifetime": 0.4, "speed_min": 1.5,
		"speed_max": 3.6, "gravity": Vector3(0, -6.0, 0), "spread": 45.0,
		"size": 0.045, "color": Color(0.75, 0.22, 0.18, 1.0),
		"damping": 1.5, "explosiveness": 0.95},
	"crit": {"amount": 22, "lifetime": 0.6, "speed_min": 2.2,
		"speed_max": 5.0, "gravity": Vector3(0, -4.0, 0), "spread": 60.0,
		"size": 0.05, "color": Color(1.0, 0.82, 0.30, 1.0),
		"damping": 1.8, "explosiveness": 0.97},
	"death": {"amount": 42, "lifetime": 0.9, "speed_min": 1.0,
		"speed_max": 3.4, "gravity": Vector3(0, -2.5, 0), "spread": 80.0,
		"size": 0.07, "color": Color(0.55, 0.50, 0.62, 0.95),
		"damping": 1.4, "explosiveness": 0.9},
	"xp": {"amount": 14, "lifetime": 0.8, "speed_min": 0.6,
		"speed_max": 1.6, "gravity": Vector3(0, 1.6, 0), "spread": 50.0,
		"size": 0.04, "color": Color(0.45, 0.95, 0.45, 1.0),
		"damping": 0.8, "explosiveness": 0.85},
	"level_up": {"amount": 60, "lifetime": 1.4, "speed_min": 1.4,
		"speed_max": 3.8, "gravity": Vector3(0, 0.8, 0), "spread": 65.0,
		"size": 0.055, "color": Color(0.55, 1.0, 0.55, 1.0),
		"damping": 1.0, "explosiveness": 0.88},
	"enchant": {"amount": 36, "lifetime": 1.2, "speed_min": 0.4,
		"speed_max": 1.3, "gravity": Vector3(0, 0.55, 0), "spread": 75.0,
		"size": 0.04, "color": Color(0.70, 0.55, 1.0, 1.0),
		"damping": 0.6, "explosiveness": 0.8},
	"craft": {"amount": 12, "lifetime": 0.5, "speed_min": 0.5,
		"speed_max": 1.5, "gravity": Vector3(0, 0.7, 0), "spread": 60.0,
		"size": 0.04, "color": Color(0.95, 0.85, 0.55, 0.95),
		"damping": 1.2, "explosiveness": 0.9},
	"heal": {"amount": 18, "lifetime": 1.0, "speed_min": 0.3,
		"speed_max": 1.0, "gravity": Vector3(0, 0.9, 0), "spread": 55.0,
		"size": 0.045, "color": Color(0.55, 1.0, 0.70, 0.95),
		"damping": 0.7, "explosiveness": 0.82},
	"splash": {"amount": 30, "lifetime": 0.65, "speed_min": 1.8,
		"speed_max": 4.2, "gravity": Vector3(0, -11.0, 0), "spread": 38.0,
		"size": 0.045, "color": Color(0.65, 0.80, 1.0, 0.9),
		"damping": 0.4, "explosiveness": 0.94},
	"land": {"amount": 16, "lifetime": 0.5, "speed_min": 0.8,
		"speed_max": 2.2, "gravity": Vector3(0, -2.0, 0), "spread": 85.0,
		"size": 0.05, "color": Color(0.78, 0.72, 0.62, 0.75),
		"damping": 2.4, "explosiveness": 0.93},
	"explosion": {"amount": 90, "lifetime": 1.1, "speed_min": 3.0,
		"speed_max": 8.5, "gravity": Vector3(0, -3.5, 0), "spread": 90.0,
		"size": 0.09, "color": Color(1.0, 0.55, 0.22, 1.0),
		"damping": 1.6, "explosiveness": 0.98},
	"teleport": {"amount": 34, "lifetime": 0.9, "speed_min": 0.5,
		"speed_max": 1.8, "gravity": Vector3(0, 1.1, 0), "spread": 70.0,
		"size": 0.05, "color": Color(0.62, 0.42, 1.0, 1.0),
		"damping": 0.9, "explosiveness": 0.86},
	"eat": {"amount": 7, "lifetime": 0.45, "speed_min": 0.4,
		"speed_max": 1.1, "gravity": Vector3(0, -5.0, 0), "spread": 40.0,
		"size": 0.035, "color": Color(0.85, 0.65, 0.40, 1.0),
		"damping": 1.0, "explosiveness": 0.9},
}
# particle_quality: 0 off, 1 low, 2 medium, 3 high.
const PARTICLE_QUALITY_SCALE := [0.0, 0.35, 0.7, 1.0]

static func burst_kinds() -> Array:
	var kinds := BURST_SPECS.keys()
	kinds.sort()
	return kinds

## Resolved burst spec: intensity scales amount+speed, quality scales
## amount only. color_override with alpha > 0 replaces the base color
## (e.g. block_break tinted by the broken block's material color).
## Unknown kind -> {} (caller no-ops; never crash on a typo'd kind).
static func burst_spec(kind: String, intensity: float = 1.0,
		quality: int = 3,
		color_override: Color = Color(0, 0, 0, 0)) -> Dictionary:
	if not BURST_SPECS.has(kind):
		return {}
	var base: Dictionary = BURST_SPECS[kind]
	var q := clampi(quality, 0, 3)
	var inten := clampf(intensity, 0.25, 3.0)
	var amount := int(round(float(base["amount"]) * inten
		* float(PARTICLE_QUALITY_SCALE[q])))
	var spec := base.duplicate()
	spec["kind"] = kind
	spec["amount"] = amount
	spec["speed_min"] = float(base["speed_min"]) * sqrt(inten)
	spec["speed_max"] = float(base["speed_max"]) * sqrt(inten)
	spec["quality"] = q
	spec["intensity"] = inten
	if color_override.a > 0.0:
		spec["color"] = color_override
	return spec

## Build a configured one-shot CPUParticles3D (not added to the tree).
## Returns null when quality is off / amount resolves to 0, so callers
## can `var n := PolishSystems.make_burst(...); if n: add_child(n)`.
static func make_burst(kind: String, intensity: float = 1.0,
		quality: int = 3,
		color_override: Color = Color(0, 0, 0, 0)) -> CPUParticles3D:
	var spec := burst_spec(kind, intensity, quality, color_override)
	if spec.is_empty() or int(spec["amount"]) <= 0:
		return null
	var particles := CPUParticles3D.new()
	particles.amount = int(spec["amount"])
	particles.lifetime = float(spec["lifetime"])
	particles.one_shot = true
	particles.explosiveness = float(spec["explosiveness"])
	particles.randomness = 0.65
	particles.local_coords = false
	particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	particles.emission_sphere_radius = 0.28
	particles.direction = Vector3(0, 1, 0)
	particles.spread = float(spec["spread"])
	particles.gravity = spec["gravity"]
	particles.initial_velocity_min = float(spec["speed_min"])
	particles.initial_velocity_max = float(spec["speed_max"])
	particles.damping_min = float(spec["damping"]) * 0.6
	particles.damping_max = float(spec["damping"]) * 1.4
	particles.scale_amount_min = 0.7
	particles.scale_amount_max = 1.35
	var mesh := BoxMesh.new()
	var size := float(spec["size"])
	mesh.size = Vector3(size, size, size)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = spec["color"]
	mesh.material = mat
	particles.mesh = mesh
	particles.emitting = false
	return particles

## Convenience: add + position + fire + auto-free on finish.
static func emit_burst(parent: Node3D, kind: String, pos: Vector3,
		intensity: float = 1.0, quality: int = 3,
		color_override: Color = Color(0, 0, 0, 0)) -> CPUParticles3D:
	if parent == null:
		return null
	var particles := make_burst(kind, intensity, quality, color_override)
	if particles == null:
		return null
	parent.add_child(particles)
	particles.global_position = pos
	particles.finished.connect(particles.queue_free)
	particles.emitting = true
	return particles

# ---------------------------------------------------------------------------
# 2. Hand swing / bob / equip curves + third-person offset
# ---------------------------------------------------------------------------
# Rest pose is camera-space: +x right, +y up, -z forward. The caller
# parents a hand/held-item node to the camera and applies
# position = rest + offset, rotation = rotation (radians, XYZ).
const HAND_REST := Vector3(0.45, -0.42, -0.65)
const SWING_KINDS := {
	# duration s, rotation amplitude, forward reach (m)
	"mine": {"duration": 0.32, "amp": 1.0, "reach": 0.22},
	"attack": {"duration": 0.28, "amp": 1.25, "reach": 0.30},
	"place": {"duration": 0.24, "amp": 0.55, "reach": 0.16},
	"eat": {"duration": 0.55, "amp": 0.45, "reach": -0.18},
	"cast": {"duration": 0.45, "amp": 0.8, "reach": 0.12},
	"block": {"duration": 0.30, "amp": 0.35, "reach": 0.05},
}

static func swing_duration(kind: String) -> float:
	return float(SWING_KINDS.get(kind, SWING_KINDS["mine"])["duration"])

## Pose at normalized swing time t (0..1). Shape: short windup
## (pull back/up), fast strike arc, slower recover. The arc is a
## skewed sine so the strike lands early (~40%) and recovery reads
## as weight, not a metronome. reduced_motion damps amplitude.
static func swing_pose(t: float, kind: String = "mine",
		strength: float = 1.0, reduced_motion: bool = false) -> Dictionary:
	var spec: Dictionary = SWING_KINDS.get(kind, SWING_KINDS["mine"])
	var amp := float(spec["amp"]) * clampf(strength, 0.0, 2.0)
	if reduced_motion:
		amp *= 0.45
	var reach := float(spec["reach"])
	var tt := clampf(t, 0.0, 1.0)
	# Windup: peaks at t=0.18, gone by t=0.4.
	var windup := sin(clampf(tt / 0.4, 0.0, 1.0) * PI) \
		* (1.0 - clampf((tt - 0.18) / 0.22, 0.0, 1.0)) if tt < 0.4 else 0.0
	# Strike arc: skewed so max extension is at t ~= 0.42.
	var arc := pow(sin(pow(tt, 0.72) * PI), 1.25) if tt > 0.0 else 0.0
	var offset := Vector3(
		-0.20 * arc * amp + 0.05 * windup * amp,
		-0.14 * arc * amp + 0.10 * windup * amp,
		-reach * arc + 0.07 * windup)
	var rotation := Vector3(
		(-1.20 * arc + 0.32 * windup) * amp,
		-0.55 * arc * amp,
		0.38 * arc * amp)
	var phase := "windup" if tt < 0.25 else ("strike" if tt < 0.6 else "recover")
	if tt >= 1.0:
		phase = "done"
	return {"offset": offset, "rotation": rotation, "arc": arc,
		"windup": windup, "phase": phase, "t": tt, "kind": kind}

## Idle/walk bob. speed is horizontal m/s; returns camera-space
## offset + roll. Zero when airborne or standing still.
static func bob_pose(time_s: float, speed: float, grounded: bool,
		reduced_motion: bool = false) -> Dictionary:
	var amount := clampf(speed / 5.0, 0.0, 1.0) if grounded else 0.0
	if reduced_motion:
		amount *= 0.3
	var freq := 7.0 + speed * 0.55
	return {
		"offset": Vector3(sin(time_s * freq * 0.5) * 0.018 * amount,
			-absf(sin(time_s * freq * 0.5)) * 0.028 * amount, 0.0),
		"roll": sin(time_s * freq * 0.5) * 0.012 * amount,
		"amount": amount,
	}

## Equip raise: t 0..1, hand rises from below with a slight overshoot.
static func equip_pose(t: float, reduced_motion: bool = false) -> Dictionary:
	var tt := clampf(t, 0.0, 1.0)
	var eased := 1.0 - pow(1.0 - tt, 3.0)
	var dip := (1.0 - eased) * (0.16 if reduced_motion else 0.34)
	var overshoot := sin(tt * PI) * 0.02 * (0.4 if reduced_motion else 1.0)
	return {"offset": Vector3(0.0, -dip + overshoot, 0.0),
		"rotation": Vector3(-0.5 * (1.0 - eased), 0.0, 0.0), "t": tt}

## Third-person camera offset from the eye, matching main.gd's
## perspective 1 (back) / 2 (front) directions, with the distance
## clamped by caller-supplied wall clearance (raycast result) so the
## camera stops at walls instead of clipping through them.
## perspective: 0 first (zero offset), 1 back, 2 front.
static func third_person_offset(yaw: float, pitch: float,
		perspective: int, distance: float = 4.0,
		clearance: float = -1.0) -> Dictionary:
	if perspective == 0:
		return {"offset": Vector3.ZERO, "distance": 0.0, "yaw_flip": false}
	var dist := maxf(distance, 0.0)
	if clearance >= 0.0:
		dist = minf(dist, maxf(clearance - 0.25, 0.0))
	var dir: Vector3
	if perspective == 1:
		dir = Vector3(sin(yaw) * cos(pitch), -sin(pitch) + 0.3,
			cos(yaw) * cos(pitch))
	else:
		dir = Vector3(-sin(yaw) * cos(pitch), sin(pitch) + 0.3,
			-cos(yaw) * cos(pitch))
	if dir.length() > 0.001:
		dir = dir.normalized()
	return {"offset": dir * dist, "distance": dist,
		"yaw_flip": perspective == 2}

# Instance swing state (one per local player hand).
var _swing_kind := "mine"
var _swing_t := 1.0 # >=1 means idle
var _swing_strength := 1.0

## Start (or restart) a swing. Continuous mining re-triggers: a
## same-kind retrigger is ignored until the strike has landed
## (t >= 0.55) so holding mine doesn't freeze the hand at windup.
func trigger_swing(kind: String = "mine", strength: float = 1.0) -> bool:
	if _swing_t < 0.55 and kind == _swing_kind:
		return false
	_swing_kind = kind if SWING_KINDS.has(kind) else "mine"
	_swing_strength = strength
	_swing_t = 0.0
	return true

func swing_active() -> bool:
	return _swing_t < 1.0

## Advance and return the current pose (rest pose when idle).
func update_swing(delta: float, reduced_motion: bool = false) -> Dictionary:
	if _swing_t >= 1.0:
		return {"offset": Vector3.ZERO, "rotation": Vector3.ZERO,
			"arc": 0.0, "windup": 0.0, "phase": "idle", "t": 1.0,
			"kind": _swing_kind, "active": false}
	_swing_t = minf(_swing_t + maxf(delta, 0.0)
		/ swing_duration(_swing_kind), 1.0)
	var pose := swing_pose(_swing_t, _swing_kind, _swing_strength,
		reduced_motion)
	pose["active"] = _swing_t < 1.0
	return pose

# ---------------------------------------------------------------------------
# 3. Ambience mixer logic
# ---------------------------------------------------------------------------
# Channels are loop gains 0..1 for the caller to apply to looped
# AudioStreamPlayers (synth loops are the caller's lane; this is the
# mixing brain). Thunder and bird chirps are one-shot events.
const AMBIENCE_CHANNELS := ["birds", "rain", "thunder", "cave",
	"wind", "water", "night", "rumble"]
const AMBIENCE_CAPTIONS := {
	"birds": "[birds chirping]", "rain": "[rain pattering]",
	"thunder": "[thunder rumbles]", "cave": "[cave drips echo]",
	"wind": "[wind howls]", "water": "[water laps nearby]",
	"night": "[night insects]", "rumble": "[deep rumble]",
}
const BIRD_BIOMES := {"pine_forest": 0.8, "plains": 1.0,
	"darkwood": 0.55, "swamp": 0.65, "snow": 0.15, "desert": 0.1,
	"ocean": 0.35, "emberdeep": 0.0, "hollow": 0.0}

var _amb_gains: Dictionary = {} # channel -> smoothed gain
var _amb_rng := RandomNumberGenerator.new()
var _thunder_timer := 5.0
var _chirp_timer := 3.0

func _init() -> void:
	_amb_rng.seed = 20261219
	for channel in AMBIENCE_CHANNELS:
		_amb_gains[channel] = 0.0

func ambience_seed(seed_value: int) -> void:
	_amb_rng.seed = seed_value

## Daylight factor from main.gd time_of_day (0 midnight, 0.25
## sunrise, 0.5 noon, 0.75 sunset). Smooth dawn/dusk shoulders.
static func day_factor(time_of_day: float) -> float:
	var tod := fmod(time_of_day, 1.0)
	if tod < 0.0:
		tod += 1.0
	if tod <= 0.20 or tod >= 0.80:
		return 0.0
	if tod < 0.32:
		return smoothstep(0.20, 0.32, tod)
	if tod > 0.68:
		return 1.0 - smoothstep(0.68, 0.80, tod)
	return 1.0

## Instantaneous target gains for a context. Pure/static so it can be
## unit-checked without instance state. ctx keys (all optional):
## biome, weather (clear|rain|storm|snow), cave_depth (surface_y -
## player_y; >3 means underground), dimension, time_of_day,
## near_water 0..1, altitude (player_y), master 0..1,
## ambience_volume 0..1.
static func ambience_targets(ctx: Dictionary) -> Dictionary:
	var biome := str(ctx.get("biome", "plains"))
	var weather := str(ctx.get("weather", "clear"))
	var dimension := str(ctx.get("dimension", "realm"))
	var cave_depth := float(ctx.get("cave_depth", 0.0))
	var tod := float(ctx.get("time_of_day", 0.5))
	var near_water := clampf(float(ctx.get("near_water", 0.0)), 0.0, 1.0)
	var altitude := float(ctx.get("altitude", 30.0))
	var master := clampf(float(ctx.get("master", 1.0)), 0.0, 1.0) \
		* clampf(float(ctx.get("ambience_volume", 1.0)), 0.0, 1.0)
	var underground := clampf((cave_depth - 3.0) / 13.0, 0.0, 1.0)
	if dimension in ["emberdeep", "hollow"]:
		underground = maxf(underground, 0.85)
	var surface := 1.0 - underground
	var day := day_factor(tod)
	var targets := {}
	# Birds: daytime, fair weather, biome-weighted, surface only.
	var bird_base := float(BIRD_BIOMES.get(biome, 0.4))
	var weather_mute := 0.15 if weather in ["rain", "storm"] else 1.0
	targets["birds"] = 0.55 * bird_base * day * weather_mute * surface
	# Rain: muffled underground (you hear it through rock, faintly).
	var rain_base := 0.0
	if weather == "rain":
		rain_base = 0.65
	elif weather == "storm":
		rain_base = 0.85
	targets["rain"] = rain_base * (surface + underground * 0.22)
	# Thunder loop bed is only a low storm rumble; strikes are events.
	targets["thunder"] = (0.16 if weather == "storm" else 0.0) \
		* (surface + underground * 0.4)
	# Cave: drips/echo ramp with depth; other realms count as deep.
	targets["cave"] = 0.70 * underground
	# Wind: open/high/exposed biomes + storm/snow, suppressed below.
	var wind_base := 0.18
	if biome in ["desert", "snow", "plains"]:
		wind_base = 0.34
	if altitude > 44.0:
		wind_base += clampf((altitude - 44.0) / 20.0, 0.0, 0.3)
	if weather == "storm":
		wind_base += 0.38
	elif weather == "snow":
		wind_base += 0.22
	targets["wind"] = clampf(wind_base, 0.0, 0.9) * surface
	# Water: shoreline/ocean proximity, masked a little by rain.
	targets["water"] = clampf(near_water * 0.6
		+ (0.35 if biome == "ocean" else 0.0), 0.0, 0.75) \
		* surface * (0.7 if weather in ["rain", "storm"] else 1.0)
	# Night insects: warm biomes after dark, surface only.
	var night_base := 0.4 if biome in ["swamp", "darkwood", "plains"] else 0.15
	targets["night"] = night_base * (1.0 - day) * weather_mute * surface
	# Deep rumble: very deep caves and the ember realm.
	var rumble := clampf((cave_depth - 24.0) / 18.0, 0.0, 0.4)
	if dimension == "emberdeep":
		rumble = maxf(rumble, 0.5)
	targets["rumble"] = rumble
	for channel in targets:
		targets[channel] = clampf(float(targets[channel]) * master, 0.0, 1.0)
	return targets

## Advance the mixer. Returns {gains, targets, events, captions}.
## Gains attack faster than they release so entering a cave or a
## storm front is felt promptly but leaving fades gently. Events:
## {kind:"thunder", distance_m, gain, flash, caption} during storms
## (flash is 0..1 for the caller to scale by reduce_flashing), and
## {kind:"chirp", gain, caption} while birds are audible.
func update_ambience(delta: float, ctx: Dictionary) -> Dictionary:
	var step := clampf(delta, 0.0, 1.0)
	var targets := ambience_targets(ctx)
	for channel in AMBIENCE_CHANNELS:
		var current := float(_amb_gains.get(channel, 0.0))
		var target := float(targets.get(channel, 0.0))
		var rate := 1.8 if target > current else 0.7
		var blend := 1.0 - exp(-rate * step)
		_amb_gains[channel] = lerpf(current, target, blend)
	var events: Array = []
	var weather := str(ctx.get("weather", "clear"))
	if weather == "storm":
		_thunder_timer -= step
		if _thunder_timer <= 0.0:
			_thunder_timer = _amb_rng.randf_range(7.0, 18.0)
			var distance_m := _amb_rng.randf_range(80.0, 1400.0)
			# Near strikes crack loud + bright; far ones just rumble.
			var closeness := clampf(1.0 - distance_m / 1500.0, 0.0, 1.0)
			events.append({"kind": "thunder", "distance_m": distance_m,
				"gain": 0.25 + 0.75 * closeness * closeness,
				"flash": closeness,
				"delay_s": distance_m / 343.0,
				"caption": AMBIENCE_CAPTIONS["thunder"]})
	else:
		_thunder_timer = minf(_thunder_timer, 5.0)
	if float(_amb_gains.get("birds", 0.0)) > 0.18:
		_chirp_timer -= step
		if _chirp_timer <= 0.0:
			_chirp_timer = _amb_rng.randf_range(4.0, 11.0)
			events.append({"kind": "chirp",
				"gain": float(_amb_gains["birds"]),
				"caption": AMBIENCE_CAPTIONS["birds"]})
	return {"gains": _amb_gains.duplicate(), "targets": targets,
		"events": events,
		"captions": active_captions(_amb_gains,
			bool(ctx.get("subtitles", true)))}

## Caption lines for channels loud enough to notice. Empty when
## subtitles are off — this is the consumer main.gd's toggle lacks.
static func active_captions(gains: Dictionary,
		subtitles: bool = true) -> Array:
	var captions: Array = []
	if not subtitles:
		return captions
	for channel in AMBIENCE_CHANNELS:
		if float(gains.get(channel, 0.0)) >= 0.22:
			captions.append(AMBIENCE_CAPTIONS[channel])
	return captions

static func caption_for(kind: String) -> String:
	return str(AMBIENCE_CAPTIONS.get(kind, ""))

# ---------------------------------------------------------------------------
# 4. Toast queue (recipe unlocks, advancements, tutorial hints)
# ---------------------------------------------------------------------------
const TOAST_DEFAULT_DURATION := 3.2
const TOAST_FADE_IN := 0.18
const TOAST_FADE_OUT := 0.45
# Pending recipe toasts beyond this coalesce into one summary toast.
const TOAST_RECIPE_COALESCE_AFTER := 2

var _toast_queue: Array = [] # pending toast dicts, priority-sorted
var _toast_current: Dictionary = {}
var _toast_clock := 0.0
var _seen_recipes: Dictionary = {} # recipe name -> true

## Enqueue a generic toast. opts: priority (higher first; >=90
## preempts a lower-priority current toast), duration, icon,
## dedupe_key (a pending/current toast with the same key blocks
## duplicates). Returns true if queued.
func enqueue_toast(kind: String, text: String,
		opts: Dictionary = {}) -> bool:
	var dedupe := str(opts.get("dedupe_key", ""))
	if dedupe != "":
		if str(_toast_current.get("dedupe_key", "")) == dedupe:
			return false
		for pending in _toast_queue:
			if str(pending.get("dedupe_key", "")) == dedupe:
				return false
	var toast := {
		"kind": kind, "text": text,
		"priority": int(opts.get("priority", 10)),
		"duration": maxf(float(opts.get("duration",
			TOAST_DEFAULT_DURATION)), 0.5),
		"icon": str(opts.get("icon", "")),
		"dedupe_key": dedupe, "elapsed": 0.0, "count": 1,
	}
	if int(toast["priority"]) >= 90 and not _toast_current.is_empty() \
			and int(_toast_current.get("priority", 10)) < 90:
		_toast_queue.push_front(_toast_current)
		_toast_current = toast
		return true
	# Insert behind equal-or-higher priority (stable FIFO per tier).
	var insert_at := _toast_queue.size()
	for i in _toast_queue.size():
		if int(_toast_queue[i]["priority"]) < int(toast["priority"]):
			insert_at = i
			break
	_toast_queue.insert(insert_at, toast)
	return true

## Recipe unlock toast with seen-set dedupe + burst coalescing.
## Returns false if the recipe was already seen (no toast, ever —
## persist the seen set via serialize_seen_recipes()).
func enqueue_recipe(recipe_name: String, icon: String = "") -> bool:
	if recipe_name == "" or _seen_recipes.has(recipe_name):
		return false
	_seen_recipes[recipe_name] = true
	# Find a pending coalesced summary and just bump its count.
	for pending in _toast_queue:
		if str(pending.get("kind", "")) == "recipe_summary":
			pending["count"] = int(pending["count"]) + 1
			pending["text"] = "%d new recipes unlocked" % int(pending["count"])
			return true
	var pending_recipes := 0
	for pending in _toast_queue:
		if str(pending.get("kind", "")) == "recipe":
			pending_recipes += 1
	if pending_recipes >= TOAST_RECIPE_COALESCE_AFTER:
		# Collapse the pending singles + this one into a summary.
		var kept: Array = []
		for pending in _toast_queue:
			if str(pending.get("kind", "")) != "recipe":
				kept.append(pending)
		_toast_queue = kept
		var total := pending_recipes + 1
		enqueue_toast("recipe_summary",
			"%d new recipes unlocked" % total,
			{"priority": 20, "icon": icon})
		# enqueue_toast made count=1; fix it to the collapsed total.
		for pending in _toast_queue:
			if str(pending.get("kind", "")) == "recipe_summary":
				pending["count"] = total
		return true
	return enqueue_toast("recipe", "Recipe unlocked: " + recipe_name,
		{"priority": 20, "icon": icon,
			"dedupe_key": "recipe:" + recipe_name})

func recipe_seen(recipe_name: String) -> bool:
	return _seen_recipes.has(recipe_name)

func serialize_seen_recipes() -> Array:
	var names := _seen_recipes.keys()
	names.sort()
	return names

func restore_seen_recipes(names: Array) -> void:
	_seen_recipes.clear()
	for name_value in names:
		_seen_recipes[str(name_value)] = true

func toast_pending_count() -> int:
	return _toast_queue.size()

## Advance the queue. Returns {current, alpha, queued, finished}.
## current is {} when nothing is showing. alpha is the fade curve
## the HUD applies to the toast panel.
func tick_toasts(delta: float) -> Dictionary:
	var step := clampf(delta, 0.0, 1.0)
	_toast_clock += step
	var finished: Array = []
	if not _toast_current.is_empty():
		_toast_current["elapsed"] = float(_toast_current["elapsed"]) + step
		if float(_toast_current["elapsed"]) \
				>= float(_toast_current["duration"]):
			finished.append(_toast_current)
			_toast_current = {}
	if _toast_current.is_empty() and not _toast_queue.is_empty():
		_toast_current = _toast_queue.pop_front()
		_toast_current["elapsed"] = 0.0
	var alpha := 0.0
	if not _toast_current.is_empty():
		var elapsed := float(_toast_current["elapsed"])
		var duration := float(_toast_current["duration"])
		alpha = clampf(elapsed / TOAST_FADE_IN, 0.0, 1.0)
		alpha = minf(alpha,
			clampf((duration - elapsed) / TOAST_FADE_OUT, 0.0, 1.0))
	return {"current": _toast_current.duplicate(), "alpha": alpha,
		"queued": _toast_queue.size(), "finished": finished}

# ---------------------------------------------------------------------------
# 5. Accessibility settings model
# ---------------------------------------------------------------------------
const COLORBLIND_NAMES := ["Off", "Deuteranopia", "Protanopia",
	"Tritanopia"]
const ACCESSIBILITY_DEFAULTS := {
	"colorblind_mode": 0, # 0 off, 1 deutan, 2 protan, 3 tritan
	"subtitles": true,
	"reduce_flashing": false,
	"reduced_motion": false,
	"screen_shake": 1.0, # 0..1 scale
	"particle_quality": 3, # 0 off .. 3 high
	"fov": 75.0, # 60..110
	"ui_scale": 1.0, # 0.5..2
	"text_scale": 1.0, # 0.75..1.75
	"chat_scale": 1.0, # 0.6..1.8
	"mouse_sensitivity": 1.0, # 0.2..3
	"invert_y": false,
	"toggle_sprint": false,
	"toggle_sneak": false,
	"auto_jump": false,
	"auto_swing": false, # hold to keep mining/attacking
	"high_contrast_hud": false,
	"hud_opacity": 1.0, # 0.3..1
	"master_volume": 1.0,
	"music_volume": 0.5,
	"sfx_volume": 0.8,
	"ambience_volume": 0.8,
}
const _ACCESSIBILITY_RANGES := {
	"screen_shake": [0.0, 1.0], "fov": [60.0, 110.0],
	"ui_scale": [0.5, 2.0], "text_scale": [0.75, 1.75],
	"chat_scale": [0.6, 1.8], "mouse_sensitivity": [0.2, 3.0],
	"hud_opacity": [0.3, 1.0], "master_volume": [0.0, 1.0],
	"music_volume": [0.0, 1.0], "sfx_volume": [0.0, 1.0],
	"ambience_volume": [0.0, 1.0],
}

## Clean an arbitrary settings dict (options file, mod, preset):
## unknown keys dropped, missing keys defaulted, numbers clamped,
## bools/ints coerced. Always returns a complete settings dict.
static func validate_accessibility(input: Dictionary) -> Dictionary:
	var out := ACCESSIBILITY_DEFAULTS.duplicate()
	for key in ACCESSIBILITY_DEFAULTS:
		if not input.has(key):
			continue
		var fallback: Variant = ACCESSIBILITY_DEFAULTS[key]
		var value: Variant = input[key]
		if fallback is bool:
			out[key] = bool(value)
		elif key in ["colorblind_mode", "particle_quality"]:
			out[key] = clampi(int(value), 0, 3)
		elif _ACCESSIBILITY_RANGES.has(key):
			var range_pair: Array = _ACCESSIBILITY_RANGES[key]
			out[key] = clampf(float(value), float(range_pair[0]),
				float(range_pair[1]))
	return out

static func accessibility_preset(name: String) -> Dictionary:
	var merged := ACCESSIBILITY_DEFAULTS.duplicate()
	match name:
		"low_vision":
			merged.merge({"ui_scale": 1.4, "text_scale": 1.35,
				"chat_scale": 1.4, "high_contrast_hud": true,
				"hud_opacity": 1.0, "fov": 70.0}, true)
		"motion_sensitive":
			merged.merge({"reduced_motion": true,
				"reduce_flashing": true, "screen_shake": 0.0,
				"particle_quality": 1, "fov": 70.0}, true)
		"hearing":
			merged.merge({"subtitles": true, "music_volume": 0.25,
				"ambience_volume": 0.5}, true)
		"performance":
			merged.merge({"particle_quality": 1, "screen_shake": 0.5},
				true)
		_: # "default" and anything unknown
			pass
	return validate_accessibility(merged)

## Derived values the game actually consumes. This is the contract
## that makes the toggles real: e.g. lightning flash, hand bob and
## particle counts all read their scale from here.
static func accessibility_apply_plan(input: Dictionary) -> Dictionary:
	var s := validate_accessibility(input)
	var reduced := bool(s["reduced_motion"])
	return {
		"settings": s,
		"colorblind_name": COLORBLIND_NAMES[int(s["colorblind_mode"])],
		"captions_enabled": bool(s["subtitles"]),
		"flash_scale": 0.12 if bool(s["reduce_flashing"]) else 1.0,
		"bob_scale": 0.3 if reduced else 1.0,
		"swing_scale": 0.45 if reduced else 1.0,
		"shake_scale": float(s["screen_shake"]) * (0.25 if reduced else 1.0),
		"particle_quality": int(s["particle_quality"]),
		"particle_amount_scale": float(PARTICLE_QUALITY_SCALE[
			int(s["particle_quality"])]),
		"fov": float(s["fov"]),
		"ui_scale": float(s["ui_scale"]),
		"text_scale": float(s["text_scale"]),
		"chat_scale": float(s["chat_scale"]),
		"mouse_sensitivity": float(s["mouse_sensitivity"]),
		"invert_y": bool(s["invert_y"]),
		"toggle_sprint": bool(s["toggle_sprint"]),
		"toggle_sneak": bool(s["toggle_sneak"]),
		"auto_jump": bool(s["auto_jump"]),
		"auto_swing": bool(s["auto_swing"]),
		"high_contrast_hud": bool(s["high_contrast_hud"]),
		"hud_opacity": float(s["hud_opacity"]),
		"volumes": {
			"master": float(s["master_volume"]),
			"music": float(s["master_volume"]) * float(s["music_volume"]),
			"sfx": float(s["master_volume"]) * float(s["sfx_volume"]),
			"ambience": float(s["master_volume"])
				* float(s["ambience_volume"]),
		},
	}

# ---------------------------------------------------------------------------
# 6. Render-distance auto-tune controller
# ---------------------------------------------------------------------------
# Improvements over main.gd's inline version (instantaneous fps every
# 4s, thresholds 45/90, radius 2..8): EMA smoothing so one hitch
# doesn't shrink the world, sustained-time requirements (down fast,
# up slow), a cooldown after every change, a warmup grace period,
# and a manual lock. Radius bounds stay main.gd's: hard 2..10,
# auto-grow capped at 8 unless the caller raises max_auto_radius.
const AUTOTUNE_DOWN_FPS := 45.0
const AUTOTUNE_UP_FPS := 90.0
const AUTOTUNE_DOWN_SECONDS := 2.5
const AUTOTUNE_UP_SECONDS := 10.0
const AUTOTUNE_COOLDOWN := 8.0
const AUTOTUNE_WARMUP := 3.0

var _tune_ema_fps := -1.0
var _tune_low_time := 0.0
var _tune_high_time := 0.0
var _tune_cooldown := 0.0
var _tune_age := 0.0

func autotune_reset() -> void:
	_tune_ema_fps = -1.0
	_tune_low_time = 0.0
	_tune_high_time = 0.0
	_tune_cooldown = 0.0
	_tune_age = 0.0

func autotune_ema_fps() -> float:
	return _tune_ema_fps

## Feed one frame/sample. opts: enabled (default true), loading
## (menu/world-load: samples ignored), manual_lock (player pinned
## the slider), min_radius, max_radius, max_auto_radius.
## Returns {radius, changed, reason, ema_fps}.
func update_autotune(delta: float, fps: float, radius: int,
		opts: Dictionary = {}) -> Dictionary:
	var min_radius := int(opts.get("min_radius", 2))
	var max_radius := int(opts.get("max_radius", 10))
	var max_auto := int(opts.get("max_auto_radius", 8))
	var current := clampi(radius, min_radius, max_radius)
	var result := {"radius": current, "changed": false,
		"reason": "hold", "ema_fps": _tune_ema_fps}
	if not bool(opts.get("enabled", true)) \
			or bool(opts.get("manual_lock", false)):
		_tune_low_time = 0.0
		_tune_high_time = 0.0
		result["reason"] = "disabled"
		return result
	if bool(opts.get("loading", false)) or fps <= 0.0 or delta <= 0.0:
		result["reason"] = "loading"
		return result
	var step := clampf(delta, 0.0, 1.0)
	var sample := clampf(fps, 5.0, 240.0)
	if _tune_ema_fps < 0.0:
		_tune_ema_fps = sample
	else:
		var alpha := 1.0 - exp(-step / 1.5)
		_tune_ema_fps = lerpf(_tune_ema_fps, sample, alpha)
	result["ema_fps"] = _tune_ema_fps
	_tune_age += step
	_tune_cooldown = maxf(_tune_cooldown - step, 0.0)
	if _tune_age < AUTOTUNE_WARMUP:
		result["reason"] = "warmup"
		return result
	if _tune_cooldown > 0.0:
		# Timers don't accumulate during cooldown: the next step must
		# re-earn its sustained window, so steps can't chain.
		_tune_low_time = 0.0
		_tune_high_time = 0.0
		result["reason"] = "cooldown"
		return result
	if _tune_ema_fps < AUTOTUNE_DOWN_FPS:
		_tune_low_time += step
		_tune_high_time = 0.0
	elif _tune_ema_fps > AUTOTUNE_UP_FPS:
		_tune_high_time += step
		_tune_low_time = 0.0
	else:
		_tune_low_time = 0.0
		_tune_high_time = 0.0
	if _tune_low_time >= AUTOTUNE_DOWN_SECONDS and current > min_radius:
		result["radius"] = current - 1
		result["changed"] = true
		result["reason"] = "fps_low"
	elif _tune_high_time >= AUTOTUNE_UP_SECONDS \
			and current < mini(max_radius, max_auto):
		result["radius"] = current + 1
		result["changed"] = true
		result["reason"] = "fps_high"
	if bool(result["changed"]):
		_tune_cooldown = AUTOTUNE_COOLDOWN
		_tune_low_time = 0.0
		_tune_high_time = 0.0
	return result

## Suggested quality tier for a sustained fps level, so auto-tune can
## shed particles/shader cost before it sheds view distance.
static func quality_tier_for_fps(ema_fps: float) -> Dictionary:
	if ema_fps < 0.0:
		return {"tier": "unknown", "particle_quality": 3,
			"shader_preset": 0}
	if ema_fps < 30.0:
		return {"tier": "performance", "particle_quality": 1,
			"shader_preset": 2}
	if ema_fps < 50.0:
		return {"tier": "balanced", "particle_quality": 2,
			"shader_preset": 0}
	return {"tier": "quality", "particle_quality": 3,
		"shader_preset": 1}

# ---------------------------------------------------------------------------
# 7. Tutorial step tracker
# ---------------------------------------------------------------------------
# flags is a Dictionary of accomplished facts the caller maintains
# (has_log, crafted_planks, ...). Steps are ordered; the first
# unmet step is the current objective.
const TUTORIAL_STEPS := [
	{"id": "punch_tree", "flag": "has_log",
		"hint": "Punch a pine trunk to gather logs"},
	{"id": "craft_planks", "flag": "crafted_planks",
		"hint": "Craft planks from logs (E for inventory)"},
	{"id": "workbench", "flag": "placed_workbench",
		"hint": "Craft and place a workbench"},
	{"id": "first_tool", "flag": "crafted_tool",
		"hint": "Craft a wooden pickaxe at the workbench"},
	{"id": "mine_stone", "flag": "mined_stone",
		"hint": "Mine stone for cobblestone and coal"},
	{"id": "furnace", "flag": "placed_furnace",
		"hint": "Build a furnace and smelt your first ingot"},
	{"id": "shelter", "flag": "placed_bed",
		"hint": "Make a bed before night falls"},
	{"id": "farm", "flag": "planted_crop",
		"hint": "Plant crops so hunger stops being a timer"},
	{"id": "trade", "flag": "traded_villager",
		"hint": "Find a village and trade with its people"},
	{"id": "delve", "flag": "looted_dungeon",
		"hint": "Delve a dungeon ruin and loot its chest"},
]

static func tutorial_next(flags: Dictionary) -> Dictionary:
	for step in TUTORIAL_STEPS:
		if not bool(flags.get(str(step["flag"]), false)):
			return step.duplicate()
	return {}

static func tutorial_progress(flags: Dictionary) -> Dictionary:
	var done := 0
	for step in TUTORIAL_STEPS:
		if bool(flags.get(str(step["flag"]), false)):
			done += 1
	return {"done": done, "total": TUTORIAL_STEPS.size(),
		"percent": int(round(100.0 * float(done)
			/ float(TUTORIAL_STEPS.size()))),
		"next": tutorial_next(flags)}

# ---------------------------------------------------------------------------
# Selftest: returns an Array of failure strings ([] == pass), the
# convention region_worldgen/site_gen/ecs_rtsim already use.
# ---------------------------------------------------------------------------
static func selftest() -> Array:
	var failures: Array = []
	# --- Particles ---
	for kind in burst_kinds():
		var spec := burst_spec(kind)
		if spec.is_empty() or int(spec["amount"]) <= 0:
			failures.append("burst spec empty: " + str(kind))
		if float(spec["speed_max"]) < float(spec["speed_min"]):
			failures.append("burst speed inverted: " + str(kind))
	if not burst_spec("no_such_kind").is_empty():
		failures.append("unknown burst kind must resolve empty")
	if int(burst_spec("block_break", 1.0, 0)["amount"]) != 0:
		failures.append("particle quality 0 must mean zero amount")
	if int(burst_spec("block_break", 1.0, 1)["amount"]) \
			>= int(burst_spec("block_break", 1.0, 3)["amount"]):
		failures.append("low particle quality must reduce amount")
	if int(burst_spec("explosion", 2.0, 3)["amount"]) \
			<= int(burst_spec("explosion", 1.0, 3)["amount"]):
		failures.append("intensity must scale burst amount")
	var tinted := burst_spec("block_break", 1.0, 3, Color(1, 0, 0, 1))
	if (tinted["color"] as Color) != Color(1, 0, 0, 1):
		failures.append("color override ignored")
	var node := make_burst("crit", 1.0, 3)
	if node == null or not node.one_shot or node.amount <= 0:
		failures.append("make_burst must build a one-shot emitter")
	if node != null:
		node.free()
	if make_burst("crit", 1.0, 0) != null:
		failures.append("make_burst at quality 0 must return null")
	# --- Swing / bob / camera ---
	var rest := swing_pose(0.0, "mine")
	var strike := swing_pose(0.42, "mine")
	var done := swing_pose(1.0, "mine")
	if float(strike["arc"]) < 0.85:
		failures.append("swing arc must peak near t=0.42")
	if float(rest["arc"]) != 0.0 or float(done["arc"]) > 0.01:
		failures.append("swing must start/end at rest")
	if (strike["offset"] as Vector3).z >= 0.0:
		failures.append("strike must reach forward (-z)")
	if absf(float(swing_pose(0.42, "mine", 1.0, true)["rotation"].x)) \
			>= absf(float(strike["rotation"].x)):
		failures.append("reduced motion must damp the swing")
	if swing_pose(0.1, "mine")["phase"] != "windup" \
			or swing_pose(0.9, "mine")["phase"] != "recover":
		failures.append("swing phases mislabelled")
	var inst = PolishSystems.new()
	if not inst.trigger_swing("attack"):
		failures.append("first swing trigger must start")
	if inst.trigger_swing("attack"):
		failures.append("same-kind retrigger before strike must wait")
	var pose: Dictionary = {}
	for _i in 30:
		pose = inst.update_swing(0.05)
	if inst.swing_active() or str(pose["phase"]) != "idle":
		failures.append("swing must settle back to idle")
	if float(bob_pose(1.0, 0.0, true)["amount"]) != 0.0:
		failures.append("standing still must not bob")
	if float(bob_pose(1.0, 5.0, false)["amount"]) != 0.0:
		failures.append("airborne must not bob")
	var back := third_person_offset(0.6, -0.25, 1, 4.0)
	if absf(float(back["distance"]) - 4.0) > 0.01:
		failures.append("third-person back distance wrong")
	var walled := third_person_offset(0.6, -0.25, 1, 4.0, 1.25)
	if float(walled["distance"]) > 1.01:
		failures.append("third-person must clamp to wall clearance")
	if float(third_person_offset(0.6, -0.25, 0)["distance"]) != 0.0:
		failures.append("first person must have zero offset")
	# --- Ambience mixer ---
	if day_factor(0.5) < 0.99 or day_factor(0.0) > 0.01:
		failures.append("day_factor noon/midnight wrong")
	var noon := ambience_targets({"biome": "plains", "weather": "clear",
		"time_of_day": 0.5})
	if float(noon["birds"]) < 0.4 or float(noon["rain"]) != 0.0:
		failures.append("clear noon plains must have birds, no rain")
	var storm := ambience_targets({"biome": "plains",
		"weather": "storm", "time_of_day": 0.5})
	if float(storm["rain"]) < 0.8 or float(storm["birds"]) > 0.1:
		failures.append("storm must bring rain and mute birds")
	var cave := ambience_targets({"biome": "plains", "weather": "storm",
		"time_of_day": 0.5, "cave_depth": 20.0})
	if float(cave["cave"]) < 0.6 or float(cave["birds"]) > 0.02 \
			or float(cave["rain"]) >= float(storm["rain"]):
		failures.append("deep cave must swap surface ambience for cave")
	var night := ambience_targets({"biome": "swamp", "weather": "clear",
		"time_of_day": 0.0})
	if float(night["night"]) < 0.3 or float(night["birds"]) != 0.0:
		failures.append("swamp midnight must be insects, not birds")
	var mixer = PolishSystems.new()
	mixer.ambience_seed(42)
	var saw_thunder := false
	var last: Dictionary = {}
	for _i in 240: # 24 simulated seconds of storm at 10 Hz
		last = mixer.update_ambience(0.1, {"biome": "plains",
			"weather": "storm", "time_of_day": 0.5})
		for event in last["events"]:
			if str(event["kind"]) == "thunder":
				saw_thunder = true
				if float(event["delay_s"]) < 0.0 \
						or float(event["flash"]) > 1.0:
					failures.append("thunder event fields out of range")
	if not saw_thunder:
		failures.append("storm must schedule thunder events")
	if float(last["gains"]["rain"]) < 0.7:
		failures.append("rain gain must converge toward target")
	if active_captions({"rain": 0.8}, false).size() != 0:
		failures.append("captions must respect subtitles off")
	if active_captions({"rain": 0.8}, true).size() != 1:
		failures.append("loud channel must produce a caption")
	# --- Toast queue ---
	var toasts = PolishSystems.new()
	if not toasts.enqueue_recipe("Planks"):
		failures.append("first recipe toast must queue")
	if toasts.enqueue_recipe("Planks"):
		failures.append("seen recipe must not toast again")
	for recipe_name in ["Workbench", "Wooden Pickaxe", "Furnace",
			"Chest"]:
		toasts.enqueue_recipe(recipe_name)
	# 5 recipes before any tick: singles coalesce to one summary.
	if toasts.toast_pending_count() != 1:
		failures.append("recipe burst must coalesce to one toast")
	var shown: Dictionary = toasts.tick_toasts(0.05)
	if str(shown["current"].get("text", "")) \
			!= "5 new recipes unlocked":
		failures.append("coalesced toast text wrong: "
			+ str(shown["current"].get("text", "")))
	var saved: Array = toasts.serialize_seen_recipes()
	var restored = PolishSystems.new()
	restored.restore_seen_recipes(saved)
	if restored.enqueue_recipe("Planks"):
		failures.append("restored seen set must suppress old recipes")
	var priority = PolishSystems.new()
	priority.enqueue_toast("info", "low", {"priority": 5})
	priority.tick_toasts(0.05)
	priority.enqueue_toast("alert", "urgent", {"priority": 95})
	var urgent: Dictionary = priority.tick_toasts(0.05)
	if str(urgent["current"].get("text", "")) != "urgent":
		failures.append("high-priority toast must preempt")
	var faded: Dictionary = {}
	for _i in 40: # 4s: urgent toast (3.2s) must finish and clear
		faded = priority.tick_toasts(0.1)
		if str(faded["current"].get("text", "")) == "low":
			break # preempted toast resumed after urgent finished
	if str(faded["current"].get("text", "")) != "low":
		failures.append("preempted toast must resume after urgent")
	# --- Accessibility model ---
	var cleaned := validate_accessibility({"fov": 500.0,
		"colorblind_mode": 9, "subtitles": false, "bogus_key": 1,
		"ui_scale": 0.01})
	if float(cleaned["fov"]) != 110.0 \
			or int(cleaned["colorblind_mode"]) != 3 \
			or bool(cleaned["subtitles"]) \
			or cleaned.has("bogus_key") \
			or float(cleaned["ui_scale"]) != 0.5:
		failures.append("accessibility validation/clamping wrong")
	if cleaned.size() != ACCESSIBILITY_DEFAULTS.size():
		failures.append("validated settings must be complete")
	var motion := accessibility_apply_plan(
		accessibility_preset("motion_sensitive"))
	if float(motion["flash_scale"]) > 0.2 \
			or float(motion["shake_scale"]) != 0.0 \
			or float(motion["bob_scale"]) >= 1.0:
		failures.append("motion-sensitive preset must damp flash/shake/bob")
	var hearing := accessibility_apply_plan(
		accessibility_preset("hearing"))
	if not bool(hearing["captions_enabled"]):
		failures.append("hearing preset must enable captions")
	var plan := accessibility_apply_plan({"master_volume": 0.5,
		"sfx_volume": 0.8, "particle_quality": 0})
	if absf(float(plan["volumes"]["sfx"]) - 0.4) > 0.001 \
			or float(plan["particle_amount_scale"]) != 0.0:
		failures.append("apply plan volume/particle derivation wrong")
	# --- Auto-tune controller ---
	var tune = PolishSystems.new()
	var radius := 6
	var changed_at := -1
	for i in 100: # 10s at 10 Hz of sustained 30 fps
		var r: Dictionary = tune.update_autotune(0.1, 30.0, radius)
		if bool(r["changed"]):
			radius = int(r["radius"])
			changed_at = i
			break
	if radius != 5 or changed_at < 0:
		failures.append("sustained low fps must step radius down")
	# Cooldown: immediate further samples must not step again.
	var again: Dictionary = tune.update_autotune(0.1, 30.0, radius)
	if bool(again["changed"]):
		failures.append("auto-tune cooldown must prevent flapping")
	var locked = PolishSystems.new()
	var locked_changed := false
	for _i in 200:
		if bool(locked.update_autotune(0.1, 20.0, 6,
				{"manual_lock": true})["changed"]):
			locked_changed = true
	if locked_changed:
		failures.append("manual lock must pin render distance")
	var grow = PolishSystems.new()
	var grow_radius := 4
	for _i in 300: # 30s of sustained 144 fps
		var r2: Dictionary = grow.update_autotune(0.1, 144.0,
			grow_radius)
		if bool(r2["changed"]):
			grow_radius = int(r2["radius"])
	if grow_radius <= 4:
		failures.append("sustained high fps must grow radius")
	if grow_radius > 8:
		failures.append("auto-grow must cap at max_auto_radius 8")
	var floor_tune = PolishSystems.new()
	var floor_radius := 2
	for _i in 200:
		var r3: Dictionary = floor_tune.update_autotune(0.1, 15.0,
			floor_radius)
		if bool(r3["changed"]):
			floor_radius = int(r3["radius"])
	if floor_radius != 2:
		failures.append("auto-tune must respect the radius floor")
	if str(quality_tier_for_fps(20.0)["tier"]) != "performance" \
			or str(quality_tier_for_fps(120.0)["tier"]) != "quality":
		failures.append("quality tier thresholds wrong")
	# --- Tutorial tracker ---
	var fresh := tutorial_progress({})
	if int(fresh["done"]) != 0 \
			or str(fresh["next"]["id"]) != "punch_tree":
		failures.append("fresh tutorial must start at punch_tree")
	var mid := tutorial_progress({"has_log": true,
		"crafted_planks": true, "placed_workbench": true})
	if int(mid["done"]) != 3 or str(mid["next"]["id"]) != "first_tool":
		failures.append("tutorial progress/next step wrong")
	var all_flags := {}
	for step in TUTORIAL_STEPS:
		all_flags[str(step["flag"])] = true
	if not tutorial_next(all_flags).is_empty() \
			or int(tutorial_progress(all_flags)["percent"]) != 100:
		failures.append("completed tutorial must have no next step")
	return failures
