extends Node3D

## PlayerBody lane: the local player's own third-person body.
##
## Builds the avatar from a Minecraft-format skin via skins.gd
## (Skins.build_avatar — base + overlay layers, classic/slim, cape),
## then poses its pivots every frame: walk cycle, arm swing
## (mine/attack), crouch, swim, air/fall, cape billow, head look.
## Also owns camera-mode visibility (main.gd `perspective`:
## 0 first, 1 third back, 2 third front) and the wall-clearance
## helper that pulls the third-person camera in before it clips
## through blocks. See docs/PLAYER_BODY.md for wiring points.
##
## Conventions match main.gd / skins.gd: this node sits at the
## player's FEET (player_pos), faces -Z at yaw 0, rotation.y = yaw.
## Pitch sign matches main: pitch > 0 looks up, < 0 looks down.
## Limb rotation.x > 0 swings a hanging limb forward (-Z);
## torso/head rotation.x > 0 pitches back/up. Original code.

const Skins := preload("res://scripts/skins.gd")
const WerewolfModel := preload("res://scripts/werewolf_model.gd")

const MODE_FIRST := 0
const MODE_THIRD_BACK := 1
const MODE_THIRD_FRONT := 2

const CAMERA_DISTANCE := 4.0 # matches main.gd's existing offset
const CAMERA_MIN_DISTANCE := 0.35
const CAMERA_PAD := 0.18 # stop this far before the wall face
const CAMERA_SIDE_OFFSET := 0.14 # corner-probe rays, see below
const DEFAULT_HEIGHT_M := 1.8
const SWING_DURATION := 0.28

var camera_mode := MODE_FIRST
var avatar: Node3D = null
var wolf_avatar: Node3D = null # werewolf morph form (scale 2.0)
var claw_viewmodel_node: Node3D = null # first-person paws (camera child)
var werewolf_form := false # settled form (morph target)
var _morph_t := -1.0 # <0 settled, else 0..1 progress to target
var _morph_from_wolf := false
var _wolf_pivots: Dictionary = {}
var _wolf_pivot_base: Dictionary = {}
var _morph_particles: CPUParticles3D = null
var skin_model := ""
var height_m := DEFAULT_HEIGHT_M

var _pivots: Dictionary = {} # "head"/"torso"/"arm_r"/... -> Node3D
var _pivot_base: Dictionary = {} # name -> Vector3 rest position
var _cape_pivot: Node3D = null
var _hand_r: Node3D = null
var _hand_l: Node3D = null
var _skin_img: Image = null
var _cape_img: Image = null
var _model := Skins.MODEL_AUTO

var _time := 0.0
var _has_pose := false
var _body_yaw := 0.0
var _walk_phase := 0.0
var _walk_amp := 0.0
var _swim_phase := 0.0
var _crouch_blend := 0.0
var _swim_blend := 0.0
var _air_blend := 0.0
var _swing_t := -1.0 # <0 idle, else 0..1 progress
var _swing_dur := SWING_DURATION
var _last_state: Dictionary = {}

# ---------------------------------------------------------------------------
# Build / rebuild
# ---------------------------------------------------------------------------

## (Re)build the avatar from a skin image (any format skins.gd
## accepts: 64x64, legacy 64x32, HD multiples). An invalid skin
## falls back to the procedural default rather than leaving the
## player bodiless. Returns false only if even that fails.
func build(skin_img: Image, cape_img: Image = null,
		model: String = Skins.MODEL_AUTO,
		height: float = DEFAULT_HEIGHT_M) -> bool:
	var built := Skins.build_avatar(skin_img, cape_img, model, height)
	if built == null:
		built = Skins.build_avatar(Skins.default_skin(), cape_img,
			Skins.MODEL_CLASSIC, height)
		model = Skins.MODEL_CLASSIC
		skin_img = Skins.default_skin()
	if built == null:
		return false
	if avatar != null:
		remove_child(avatar)
		if avatar.is_inside_tree():
			avatar.queue_free()
		else:
			avatar.free()
	avatar = built
	avatar.name = "PlayerAvatar"
	add_child(avatar)
	_skin_img = skin_img
	_cape_img = cape_img
	_model = model
	height_m = height
	skin_model = str(avatar.get_meta("skin_model", model))
	_pivots.clear()
	_pivot_base.clear()
	for key in ["head", "torso", "arm_r", "arm_l", "leg_r", "leg_l"]:
		var node_name: String = {
			"head": "HeadPivot", "torso": "TorsoPivot",
			"arm_r": "ArmRPivot", "arm_l": "ArmLPivot",
			"leg_r": "LegRPivot", "leg_l": "LegLPivot",
		}[key]
		var pivot := avatar.get_node_or_null(node_name) as Node3D
		_pivots[key] = pivot
		if pivot != null:
			_pivot_base[key] = pivot.position
	_cape_pivot = avatar.get_node_or_null("CapePivot") as Node3D
	# Hand anchors for a future held-item mesh in third person.
	# Arm pivot is the shoulder; the hand bottom is ~10 skin px
	# below it (1.8 m / 32 px), centred ~1 px outboard.
	var m_per_px := height / Skins.PX_PER_HEIGHT
	_hand_r = _make_hand_anchor("arm_r", m_per_px)
	_hand_l = _make_hand_anchor("arm_l", -m_per_px)
	if wolf_avatar != null:
		_rebuild_wolf()
	if claw_viewmodel_node != null:
		_rebuild_claws()
	_apply_visibility()
	return true

func _make_hand_anchor(arm_key: String, x_off: float) -> Node3D:
	var pivot := _pivots.get(arm_key) as Node3D
	if pivot == null:
		return null
	var anchor := Node3D.new()
	anchor.name = "HandAnchorR" if arm_key == "arm_r" else "HandAnchorL"
	anchor.position = Vector3(x_off, -10.0 * height_m / Skins.PX_PER_HEIGHT, 0.0)
	pivot.add_child(anchor)
	return anchor

## Build from the saved user skin/cape (user://skin.png, cape.png),
## falling back to the procedural default skin. This is the normal
## startup path; main.gd does not need to touch Image at all.
func refresh_from_user(use_default_cape: bool = false) -> bool:
	var skin: Dictionary = Skins.load_user_skin()
	var cape: Dictionary = Skins.load_user_cape(
		Skins.USER_CAPE_PATH, use_default_cape)
	return build(skin.get("image"), cape.get("image"),
		str(skin.get("model", Skins.MODEL_AUTO)), height_m)

## Rebuild after Skins.handle_dropped_files(): pass its result
## dictionary straight in. A cape-only drop keeps the current skin
## and vice versa. Returns false if the drop carried neither.
func build_from_drop(drop: Dictionary) -> bool:
	var skin: Dictionary = drop.get("skin", {})
	var cape: Dictionary = drop.get("cape", {})
	if skin.is_empty() and cape.is_empty():
		return false
	var img: Image = skin.get("image", _skin_img)
	var model := str(skin.get("model", _model))
	var cape_img: Image = cape.get("image", _cape_img)
	return build(img, cape_img, model, height_m)

func hand_anchor(side: String = "r") -> Node3D:
	return _hand_l if side == "l" else _hand_r

func pivot(name: String) -> Node3D:
	return _pivots.get(name) as Node3D

# ---------------------------------------------------------------------------
# Werewolf morph form
# ---------------------------------------------------------------------------

func _rebuild_wolf() -> void:
	if wolf_avatar != null:
		remove_child(wolf_avatar)
		wolf_avatar.free()
	wolf_avatar = WerewolfModel.build_from_skin(_skin_img)
	wolf_avatar.name = "WerewolfAvatar"
	add_child(wolf_avatar)
	_wolf_pivots.clear()
	_wolf_pivot_base.clear()
	for key in ["head", "torso", "arm_r", "arm_l", "leg_r", "leg_l"]:
		var pivot := WerewolfModel.pivot_of(wolf_avatar, key)
		_wolf_pivots[key] = pivot
		if pivot != null:
			_wolf_pivot_base[key] = pivot.position
	_apply_form_visibility()

## Transform to/from the werewolf form. Animated: hunch-shrink,
## fur-burst swap at MORPH_SWAP_AT, grow to scale 2.0 with
## overshoot (curves in werewolf_model.gd). Instant when
## animate=false (screenshot staging, spawn state).
func set_werewolf(on: bool, animate: bool = true) -> void:
	if wolf_avatar == null:
		_rebuild_wolf()
	if on == werewolf_form and _morph_t < 0.0:
		_apply_form_visibility()
		return
	_morph_from_wolf = werewolf_form
	werewolf_form = on
	if animate:
		_morph_t = 0.0
	else:
		_morph_t = -1.0
		_apply_form_visibility()

func is_werewolf() -> bool:
	return werewolf_form

## First-person claw viewmodel, skin-tinted like the full form.
## Ownership stays here so a skin change rebuilds it; main.gd
## parents it to the camera and poses it per frame.
func claw_viewmodel() -> Node3D:
	if claw_viewmodel_node == null:
		_rebuild_claws()
	return claw_viewmodel_node

func _rebuild_claws() -> void:
	if claw_viewmodel_node != null:
		if claw_viewmodel_node.get_parent() != null:
			claw_viewmodel_node.get_parent().remove_child(
				claw_viewmodel_node)
		claw_viewmodel_node.free()
	claw_viewmodel_node = WerewolfModel.build_claw_viewmodel_from_skin(
		_skin_img)
	claw_viewmodel_node.visible = false

## Walk sway for the claw viewmodel bob.
func walk_phase() -> float:
	return _walk_phase

func walk_amp() -> float:
	return _walk_amp

func morph_progress() -> float:
	return _morph_t

## Which body is on screen right now (mid-morph the swap point
## decides; direction-aware so reversing reads correctly).
func _showing_wolf() -> bool:
	if _morph_t < 0.0:
		return werewolf_form
	var p := _morph_t if werewolf_form else 1.0 - _morph_t
	return p >= WerewolfModel.MORPH_SWAP_AT

## Public form of _showing_wolf for the claw viewmodel gate.
func showing_wolf() -> bool:
	return _showing_wolf()

func _apply_form_visibility() -> void:
	var wolf := _showing_wolf()
	if avatar != null:
		avatar.visible = not wolf
	if wolf_avatar != null:
		wolf_avatar.visible = wolf
		if _morph_t < 0.0:
			wolf_avatar.scale = Vector3.ONE * WerewolfModel.FORM_SCALE
			wolf_avatar.rotation = Vector3.ZERO
			wolf_avatar.position = Vector3.ZERO
	if avatar != null and _morph_t < 0.0:
		avatar.scale = Vector3.ONE
	_apply_visibility()

func _burst() -> void:
	if _morph_particles == null:
		_morph_particles = CPUParticles3D.new()
		_morph_particles.amount = 110
		_morph_particles.lifetime = 0.85
		_morph_particles.one_shot = true
		_morph_particles.explosiveness = 0.92
		_morph_particles.direction = Vector3(0, 1, 0)
		_morph_particles.spread = 180.0
		_morph_particles.initial_velocity_min = 1.2
		_morph_particles.initial_velocity_max = 3.4
		_morph_particles.gravity = Vector3(0, -2.2, 0)
		_morph_particles.scale_amount_min = 0.02
		_morph_particles.scale_amount_max = 0.055
		_morph_particles.color = Color(0.30, 0.26, 0.24, 0.9)
		var quad := SphereMesh.new()
		quad.radius = 0.5
		quad.height = 1.0
		quad.radial_segments = 8
		quad.rings = 6
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.30, 0.26, 0.24)
		mat.roughness = 1.0
		quad.material = mat
		_morph_particles.mesh = quad
		_morph_particles.position = Vector3(0, 1.1, 0)
		add_child(_morph_particles)
	if is_inside_tree():
		_morph_particles.restart()

## Advance the morph one frame; returns extra hunch radians to
## add to the displayed root. Fires the fur burst at the swap.
func _advance_morph(dt: float) -> float:
	if _morph_t < 0.0:
		return 0.0
	var before := _showing_wolf()
	_morph_t += dt / WerewolfModel.MORPH_DURATION
	if _morph_t >= 1.0:
		_morph_t = -1.0
		_apply_form_visibility()
		return 0.0
	if _showing_wolf() != before:
		_burst()
	_apply_form_visibility()
	var p := _morph_t if werewolf_form else 1.0 - _morph_t
	if avatar != null and avatar.visible:
		var hs := WerewolfModel.morph_human_scale(p)
		avatar.scale = Vector3.ONE * hs
	if wolf_avatar != null and wolf_avatar.visible:
		var ws := WerewolfModel.morph_wolf_scale(p)
		wolf_avatar.scale = Vector3.ONE * ws
	return WerewolfModel.morph_hunch(p)

# ---------------------------------------------------------------------------
# Camera mode / visibility
# ---------------------------------------------------------------------------

static func body_visible_for_mode(mode: int) -> bool:
	return mode == MODE_THIRD_BACK or mode == MODE_THIRD_FRONT

## Set from main.gd's `perspective`. First person hides the whole
## body (no viewmodel arms here — that is a separate lane); both
## third-person modes show it. Returns the resulting visibility.
func set_camera_mode(mode: int) -> bool:
	camera_mode = mode
	_apply_visibility()
	return visible

func _apply_visibility() -> void:
	visible = (avatar != null or wolf_avatar != null) \
		and body_visible_for_mode(camera_mode)

# ---------------------------------------------------------------------------
# Swing trigger
# ---------------------------------------------------------------------------

## Start (or restart) the right-arm swing. Call on mine ticks and
## attacks; repeat calls while mining keep the chop going.
func trigger_swing(duration: float = SWING_DURATION) -> void:
	_swing_dur = maxf(duration, 0.05)
	_swing_t = 0.0

func is_swinging() -> bool:
	return _swing_t >= 0.0

func swing_progress() -> float:
	return clampf(_swing_t, 0.0, 1.0) if _swing_t >= 0.0 else -1.0

# ---------------------------------------------------------------------------
# Pose application
# ---------------------------------------------------------------------------

## Pose the body for one frame. `state` keys (all optional except
## pos/yaw in practice):
##   pos: Vector3 feet position      yaw/pitch: look angles
##   velocity: Vector3               on_ground: bool (default true)
##   crouching/swimming/sprinting/flying: bool
##   camera_mode: int (applied if present)
##   swing: bool — true on the frame a swing starts
## Safe to call while hidden: blends stay warm so toggling to
## third person mid-stride does not pop.
func update_pose(delta: float, state: Dictionary) -> void:
	if avatar == null and wolf_avatar == null:
		return
	_last_state = state.duplicate()
	if state.has("camera_mode"):
		set_camera_mode(int(state["camera_mode"]))
	if bool(state.get("swing", false)):
		trigger_swing()
	var dt := maxf(delta, 0.0)
	_time += dt
	var pos: Vector3 = state.get("pos", position)
	var yaw := float(state.get("yaw", _body_yaw))
	var pitch := clampf(float(state.get("pitch", 0.0)), -1.55, 1.55)
	var vel: Vector3 = state.get("velocity", Vector3.ZERO)
	var speed := float(state.get("speed",
		Vector2(vel.x, vel.z).length()))
	var on_ground := bool(state.get("on_ground", true))
	var crouching := bool(state.get("crouching", false))
	var swimming := bool(state.get("swimming", false))
	var sprinting := bool(state.get("sprinting", false))
	var flying := bool(state.get("flying", false))

	position = pos
	if not _has_pose or dt <= 0.0:
		_body_yaw = yaw
		_has_pose = true
	else:
		_body_yaw = lerp_angle(_body_yaw, yaw,
			1.0 - exp(-18.0 * dt))
	rotation = Vector3(0.0, _body_yaw, 0.0)

	_crouch_blend = _blend_toward(_crouch_blend,
		1.0 if crouching and not swimming else 0.0, 12.0, dt)
	_swim_blend = _blend_toward(_swim_blend,
		1.0 if swimming else 0.0, 6.0, dt)
	_air_blend = _blend_toward(_air_blend,
		0.0 if on_ground or swimming else (0.5 if flying else 1.0),
		8.0, dt)

	# Walk cycle: amplitude follows speed, phase only advances
	# while the limbs are actually swinging, so stopping eases
	# back to neutral instead of freezing mid-stride.
	var amp_target := 0.0
	if on_ground and not swimming:
		amp_target = clampf(speed / 5.5, 0.0, 1.15) * 0.80
		if sprinting:
			amp_target *= 1.2
		if crouching:
			amp_target *= 0.6
	_walk_amp = _blend_toward(_walk_amp, amp_target, 10.0, dt)
	if _walk_amp > 0.01:
		_walk_phase += dt * (1.5 + speed * 1.65) \
			* clampf(_walk_amp / 0.8, 0.0, 1.3)
	_swim_phase += dt * (2.2 + speed * 1.4) * _swim_blend

	if _swing_t >= 0.0:
		_swing_t += dt / _swing_dur
		if _swing_t >= 1.0:
			_swing_t = -1.0
	var swing_p := swing_progress()
	var swing_lift := sin(clampf(swing_p, 0.0, 1.0) * PI) \
		if swing_p >= 0.0 else 0.0

	var s := sin(_walk_phase)
	var amp := _walk_amp * (1.0 - _swim_blend)
	var breathe := sin(_time * 1.6) * 0.015
	var crouch := _crouch_blend
	var swim := _swim_blend
	var air := _air_blend

	# Morph animation + whole-avatar offsets: crouch sinks, swim
	# goes prone about the feet and shifts back so the body
	# centres on player_pos. Offsets land on the displayed root
	# (human avatar or werewolf form).
	var morph_hunch := _advance_morph(dt)
	var shown: Node3D = wolf_avatar if _showing_wolf() else avatar
	if shown == null:
		shown = avatar if avatar != null else wolf_avatar
	if shown != null:
		shown.rotation.x = -1.32 * swim + morph_hunch
		shown.position = Vector3(0.0,
			-0.15 * crouch + 0.55 * swim,
			0.45 * swim)

	# Torso: crouch/sprint lean forward (negative x), swing twist.
	_set_pivot("torso",
		Vector3(-0.42 * crouch - 0.12 * (1.0 if sprinting else 0.0)
			* clampf(speed / 8.0, 0.0, 1.0) + breathe,
			0.30 * swing_lift, 0.0),
		Vector3(0.0, -0.06 * crouch, -0.04 * crouch))
	# Head: look pitch/yaw relative to the body, counter-tilts so
	# the gaze stays level while crouched or prone.
	var head_yaw := clampf(wrapf(yaw - _body_yaw, -PI, PI), -1.0, 1.0)
	_set_pivot("head",
		Vector3(clampf(pitch, -1.35, 1.35) + 0.28 * crouch
			+ 1.05 * swim, head_yaw, 0.0),
		Vector3(0.0, -0.30 * crouch, -0.16 * crouch))

	# Legs: walk swing, air split, swim flutter kick.
	var leg_r_x := s * amp + 0.35 * air
	var leg_l_x := -s * amp - 0.25 * air
	if swim > 0.0:
		leg_r_x = lerpf(leg_r_x, sin(_swim_phase * 2.0) * 0.35, swim)
		leg_l_x = lerpf(leg_l_x, -sin(_swim_phase * 2.0) * 0.35, swim)
	_set_pivot("leg_r", Vector3(leg_r_x, 0.0, 0.02), Vector3.ZERO)
	_set_pivot("leg_l", Vector3(leg_l_x, 0.0, -0.02), Vector3.ZERO)

	# Arms: counter-swing to the legs, idle splay + breathing,
	# air raise, swim freestyle windmill, right-arm chop on swing.
	var arm_r_x := -s * amp * 0.8 + 0.28 * crouch + 0.15 * air
	var arm_l_x := s * amp * 0.8 + 0.28 * crouch + 0.15 * air
	var arm_r_z := 0.06 + breathe + 0.65 * air
	var arm_l_z := -0.06 - breathe - 0.65 * air
	if swim > 0.0:
		arm_r_x = lerp_angle(arm_r_x, _swim_phase, swim)
		arm_l_x = lerp_angle(arm_l_x, _swim_phase + PI, swim)
		arm_r_z = lerpf(arm_r_z, 0.15, swim)
		arm_l_z = lerpf(arm_l_z, -0.15, swim)
	if swing_p >= 0.0:
		arm_r_x = _swing_curve(swing_p)
		arm_r_z += 0.30 * swing_lift
	_set_pivot("arm_r", Vector3(arm_r_x, 0.0, arm_r_z),
		Vector3(0.0, -0.24 * crouch, -0.14 * crouch))
	_set_pivot("arm_l", Vector3(arm_l_x, 0.0, arm_l_z),
		Vector3(0.0, -0.24 * crouch, -0.14 * crouch))

	if _cape_pivot != null:
		# Skins pre-tilts the cape -0.10; billow further back
		# (more negative) with speed, lift while falling.
		_cape_pivot.rotation.x = -0.10 \
			- clampf(speed, 0.0, 8.0) * 0.045 \
			+ clampf(vel.y, -12.0, 4.0) * 0.02 \
			- 0.55 * swim

func _set_pivot(name: String, rot: Vector3, pos_off: Vector3) -> void:
	var wolf := _showing_wolf()
	var pivots: Dictionary = _wolf_pivots if wolf else _pivots
	var bases: Dictionary = _wolf_pivot_base if wolf else _pivot_base
	var node := pivots.get(name) as Node3D
	if node == null:
		return
	node.rotation = rot
	# Wolf proportions: pose offsets are human-scale; the root
	# already carries scale 2.0, so halve offsets to match.
	node.position = (bases.get(name, node.position) as Vector3) \
		+ (pos_off * 0.5 if wolf else pos_off)

static func _blend_toward(current: float, target: float,
		rate: float, dt: float) -> float:
	if dt <= 0.0:
		return current
	return lerpf(current, target, 1.0 - exp(-rate * dt))

## Right-arm chop: raise forward overhead, chop down, settle.
static func _swing_curve(p: float) -> float:
	if p < 0.25:
		return lerpf(0.0, 1.9, smoothstep(0.0, 0.25, p))
	if p < 0.55:
		return lerpf(1.9, 0.2, smoothstep(0.25, 0.55, p))
	return lerpf(0.2, 0.0, smoothstep(0.55, 1.0, p))

## Snapshot for QA / agent API: mode, blends, key rotations.
func pose_snapshot() -> Dictionary:
	var out := {
		"camera_mode": camera_mode, "visible": visible,
		"skin_model": skin_model, "body_yaw": _body_yaw,
		"walk_phase": _walk_phase, "walk_amp": _walk_amp,
		"crouch_blend": _crouch_blend, "swim_blend": _swim_blend,
		"air_blend": _air_blend, "swing": swing_progress(), "werewolf": werewolf_form,
		"showing_wolf": _showing_wolf(), "morph": _morph_t,
		"position": position,
	}
	for key in _pivots:
		var node := _pivots[key] as Node3D
		if node != null:
			out[key + "_rot"] = node.rotation
	return out

# ---------------------------------------------------------------------------
# Third-person camera placement + wall clearance
# ---------------------------------------------------------------------------

## Desired camera offset from the eye, exactly as main.gd computes
## it today (mode 1 behind, mode 2 in front, mode 0 zero).
static func camera_offset(yaw: float, pitch: float, mode: int,
		distance: float = CAMERA_DISTANCE) -> Vector3:
	match mode:
		MODE_THIRD_BACK:
			return Vector3(sin(yaw) * cos(pitch),
				-sin(pitch) + 0.3, cos(yaw) * cos(pitch)) * distance
		MODE_THIRD_FRONT:
			return Vector3(-sin(yaw) * cos(pitch),
				sin(pitch) + 0.3, -cos(yaw) * cos(pitch)) * distance
		_:
			return Vector3.ZERO

## Pull a desired camera position in toward the eye until it
## clears solid voxels. `solid` is func(cell: Vector3i) -> bool.
## Casts the centre ray plus four side probes (near-plane corners)
## and stops CAMERA_PAD before the first wall face, never closer
## than CAMERA_MIN_DISTANCE. Invalid Callable = no clearance
## (returns eye + offset unchanged).
static func clear_camera_position(eye: Vector3, offset: Vector3,
		solid: Callable, pad: float = CAMERA_PAD,
		min_distance: float = CAMERA_MIN_DISTANCE) -> Vector3:
	var dist := offset.length()
	if dist <= 0.001 or not solid.is_valid():
		return eye + offset
	var dir := offset / dist
	var side := dir.cross(Vector3.UP)
	if side.length() < 0.01:
		side = dir.cross(Vector3.RIGHT)
	side = side.normalized()
	var up := side.cross(dir).normalized()
	var hit := -1.0
	for probe in [Vector3.ZERO, side * CAMERA_SIDE_OFFSET,
			-side * CAMERA_SIDE_OFFSET, up * CAMERA_SIDE_OFFSET,
			-up * CAMERA_SIDE_OFFSET]:
		var t := _ray_hit_t(eye + probe, dir, dist, solid)
		if t >= 0.0 and (hit < 0.0 or t < hit):
			hit = t
	if hit < 0.0:
		return eye + offset
	var allowed := clampf(hit - pad, minf(min_distance, dist), dist)
	return eye + dir * allowed

## Voxel DDA (Amanatides & Woo). Returns the distance along the
## ray where it first enters a solid cell, 0 if the origin cell
## is solid, -1 if nothing is hit within max_t.
static func _ray_hit_t(origin: Vector3, dir: Vector3,
		max_t: float, solid: Callable) -> float:
	var cell := Vector3i(floori(origin.x), floori(origin.y),
		floori(origin.z))
	if bool(solid.call(cell)):
		return 0.0
	var step := Vector3i(
		1 if dir.x > 0.0 else -1,
		1 if dir.y > 0.0 else -1,
		1 if dir.z > 0.0 else -1)
	var t_delta := Vector3(
		absf(1.0 / dir.x) if dir.x != 0.0 else 1e9,
		absf(1.0 / dir.y) if dir.y != 0.0 else 1e9,
		absf(1.0 / dir.z) if dir.z != 0.0 else 1e9)
	var frac := origin - Vector3(cell)
	var t_max := Vector3(
		((1.0 - frac.x) if step.x > 0 else frac.x) * t_delta.x,
		((1.0 - frac.y) if step.y > 0.0 else frac.y) * t_delta.y,
		((1.0 - frac.z) if step.z > 0 else frac.z) * t_delta.z)
	var t := 0.0
	for i in 64:
		if t_max.x < t_max.y and t_max.x < t_max.z:
			cell.x += step.x
			t = t_max.x
			t_max.x += t_delta.x
		elif t_max.y < t_max.z:
			cell.y += step.y
			t = t_max.y
			t_max.y += t_delta.y
		else:
			cell.z += step.z
			t = t_max.z
			t_max.z += t_delta.z
		if t > max_t:
			return -1.0
		if bool(solid.call(cell)):
			return t
	return -1.0

## One-call camera placement for main.gd: position (with wall
## clearance in third person) + rotation, matching main's current
## math including the mode-2 yaw flip. Returns the position set.
func place_camera(camera: Camera3D, eye: Vector3, yaw: float,
		pitch: float, solid: Callable = Callable(),
		distance: float = CAMERA_DISTANCE) -> Vector3:
	var offset := camera_offset(yaw, pitch, camera_mode, distance)
	var pos := clear_camera_position(eye, offset, solid)
	camera.position = pos
	camera.rotation = Vector3(pitch,
		yaw + (PI if camera_mode == MODE_THIRD_FRONT else 0.0), 0.0)
	return pos

# ---------------------------------------------------------------------------
# Selftest (headless; default skin + synthetic wall only)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	# load() not a class_name: self-reference fails before the
	# global class cache knows this script (fresh checkout / CI).
	var body = load("res://scripts/player_body.gd").new()
	if not body.build(Skins.default_skin(), Skins.default_cape()):
		failures.append("player_body: default build failed")
		body.free()
		return failures
	for key in ["head", "torso", "arm_r", "arm_l", "leg_r", "leg_l"]:
		if body.pivot(key) == null:
			failures.append("player_body: missing pivot " + key)
	if body.hand_anchor("r") == null or body.hand_anchor("l") == null:
		failures.append("player_body: missing hand anchor")
	# Visibility by camera mode.
	body.set_camera_mode(MODE_FIRST)
	if body.visible:
		failures.append("player_body: visible in first person")
	body.set_camera_mode(MODE_THIRD_BACK)
	if not body.visible:
		failures.append("player_body: hidden in third back")
	body.set_camera_mode(MODE_THIRD_FRONT)
	if not body.visible:
		failures.append("player_body: hidden in third front")
	body.set_camera_mode(MODE_THIRD_BACK)
	# Walk: legs counter-swing after the amplitude ramps up.
	var walk_state := {"pos": Vector3(8.5, 30.0, 8.5), "yaw": 0.0,
		"pitch": 0.0, "velocity": Vector3(0, 0, -5.5),
		"on_ground": true}
	for i in 40:
		body.update_pose(1.0 / 60.0, walk_state)
	var snap: Dictionary = body.pose_snapshot()
	if float(snap["walk_amp"]) < 0.5:
		failures.append("player_body: walk amp did not ramp: %s"
			% snap["walk_amp"])
	var leg_r: Vector3 = snap["leg_r_rot"]
	var leg_l: Vector3 = snap["leg_l_rot"]
	if leg_r.x * leg_l.x > 0.0 and absf(leg_r.x) > 0.05:
		failures.append("player_body: legs not counter-swinging")
	if body.position != Vector3(8.5, 30.0, 8.5):
		failures.append("player_body: feet position not applied")
	# Idle settles back to neutral.
	var idle_state := walk_state.duplicate()
	idle_state["velocity"] = Vector3.ZERO
	for i in 90:
		body.update_pose(1.0 / 60.0, idle_state)
	if absf(body.pivot("leg_r").rotation.x) > 0.05:
		failures.append("player_body: leg did not settle at idle")
	# Swing: arm raises high mid-chop, then finishes.
	body.trigger_swing()
	body.update_pose(0.07, idle_state) # p = 0.25, top of raise
	if body.pivot("arm_r").rotation.x < 1.2:
		failures.append("player_body: swing arm not raised: %.2f"
			% body.pivot("arm_r").rotation.x)
	for i in 30:
		body.update_pose(1.0 / 60.0, idle_state)
	if body.is_swinging():
		failures.append("player_body: swing never finished")
	# Crouch: head pivot drops, torso leans forward.
	var head_y: float = body.pivot("head").position.y
	var crouch_state := idle_state.duplicate()
	crouch_state["crouching"] = true
	for i in 40:
		body.update_pose(1.0 / 60.0, crouch_state)
	if body.pivot("head").position.y > head_y - 0.15:
		failures.append("player_body: crouch did not lower head")
	if body.pivot("torso").rotation.x > -0.25:
		failures.append("player_body: crouch torso not leaning")
	# Swim: avatar goes prone.
	var swim_state := idle_state.duplicate()
	swim_state["swimming"] = true
	swim_state["on_ground"] = false
	swim_state["velocity"] = Vector3(0, 0, -3.0)
	for i in 60:
		body.update_pose(1.0 / 60.0, swim_state)
	if body.avatar.rotation.x > -1.0:
		failures.append("player_body: swim not prone: %.2f"
			% body.avatar.rotation.x)
	# Werewolf morph: animated swap human -> wolf at scale 2.0,
	# pose drives wolf pivots, morph back restores the human.
	var stand_state := idle_state.duplicate()
	stand_state["swimming"] = false
	stand_state["on_ground"] = true
	stand_state["velocity"] = Vector3.ZERO
	body.set_werewolf(true, false)
	if not body.is_werewolf() or body.avatar.visible \
			or not body.wolf_avatar.visible:
		failures.append("player_body: instant wolf form wrong")
	if absf(body.wolf_avatar.scale.x - 2.0) > 0.001:
		failures.append("player_body: wolf scale != 2.0")
	body.set_werewolf(false, false)
	if body.avatar.visible == false or body.wolf_avatar.visible:
		failures.append("player_body: instant human form wrong")
	body.set_werewolf(true, true)
	var saw_burst_swap := false
	for i in 140:
		body.update_pose(1.0 / 60.0, stand_state)
		if body.wolf_avatar.visible:
			saw_burst_swap = true
	if body.morph_progress() >= 0.0:
		failures.append("player_body: morph never finished")
	if not saw_burst_swap or not body.wolf_avatar.visible:
		failures.append("player_body: morph never showed wolf")
	if absf(body.wolf_avatar.scale.x - 2.0) > 0.001:
		failures.append("player_body: morph end scale != 2.0: %.3f"
			% body.wolf_avatar.scale.x)
	# Walk pose reaches wolf leg pivots.
	for i in 40:
		body.update_pose(1.0 / 60.0, walk_state)
	var wolf_leg = body._wolf_pivots.get("leg_r")
	if wolf_leg == null or absf(wolf_leg.rotation.x) < 0.05:
		failures.append("player_body: wolf legs not posed")
	body.set_werewolf(false, true)
	for i in 140:
		body.update_pose(1.0 / 60.0, stand_state)
	if body.is_werewolf() or not body.avatar.visible \
			or body.wolf_avatar.visible:
		failures.append("player_body: morph back failed")
	if absf(body.avatar.scale.x - 1.0) > 0.001:
		failures.append("player_body: human scale not restored")
	body.free()
	# Camera offsets: back/front oppose, first is zero.
	var back := camera_offset(0.0, 0.0, MODE_THIRD_BACK)
	var front := camera_offset(0.0, 0.0, MODE_THIRD_FRONT)
	if back.z <= 0.0 or front.z >= 0.0:
		failures.append("player_body: camera offset sides wrong")
	if camera_offset(1.0, 0.5, MODE_FIRST) != Vector3.ZERO:
		failures.append("player_body: first-person offset nonzero")
	# Wall clearance: wall plane at x >= 4, eye at x=0.5.
	var wall := func(cell: Vector3i) -> bool: return cell.x >= 4
	var eye := Vector3(0.5, 1.5, 0.5)
	var cleared := clear_camera_position(eye, Vector3(4, 0, 0), wall)
	if cleared.x >= 4.0 or cleared.x < 3.4:
		failures.append("player_body: clearance x wrong: %.2f"
			% cleared.x)
	var open := clear_camera_position(eye, Vector3(4, 0, 0),
		func(_cell: Vector3i) -> bool: return false)
	if open != eye + Vector3(4, 0, 0):
		failures.append("player_body: open clearance moved camera")
	var no_fn := clear_camera_position(eye, Vector3(4, 0, 0),
		Callable())
	if no_fn != eye + Vector3(4, 0, 0):
		failures.append("player_body: invalid callable moved camera")
	# Diagonal + negative-direction rays still stop at the wall.
	var diag := clear_camera_position(eye, Vector3(4, 2, 0), wall)
	if diag.x >= 4.0:
		failures.append("player_body: diagonal clearance clipped")
	var neg_wall := func(cell: Vector3i) -> bool: return cell.z <= -4
	var neg := clear_camera_position(eye, Vector3(0, 0, -4), neg_wall)
	if neg.z <= -3.0 or neg.z > -2.4:
		failures.append("player_body: negative clearance z wrong: %.2f"
			% neg.z)
	# Invalid skin still yields a body (default fallback).
	var body2 = load("res://scripts/player_body.gd").new()
	if not body2.build(Image.create(8, 8, false, Image.FORMAT_RGBA8)):
		failures.append("player_body: invalid skin gave no body")
	body2.free()
	return failures
