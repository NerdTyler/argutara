extends RefCounted

## WerewolfModel: Tyler's custom werewolf transformation model.
##
## Original dark-fantasy bipedal wolf, built procedurally from
## smooth primitives only (capsules / spheres / tapered cylinders
## — no boxes, no blocky proportions): digitigrade legs, hunched
## heavy chest, mane ruff, long clawed arms, muzzled head with
## ears / fangs / amber eyes, segmented tail. Per the Argutus
## plugin ruling the morph form is scale 2.0, so the model is
## built at human height (~1.9 m) and the root carries
## FORM_SCALE — about 3.8 m standing, hunched lower in pose.
##
## Skin-compatible: build_from_skin() samples the player's
## 64x64 skin (hair, torso, face) and tints fur / mane / belly
## from it, so the beast still reads as the same character.
## NPCs use build() with a seed for coat variation.
##
## Pivots are named head/torso/arm_r/arm_l/leg_r/leg_l/tail so
## player_body.gd pose code and main.gd animate_mob() can drive
## it like any other body. Hunch is baked into mesh offsets
## inside the pivots (pivot rest rotations stay neutral, pose
## code overwrites them). Faces -Z, feet at y=0, like skins.gd.
## Original code and design; no third-party assets.

const FORM_SCALE := 2.0 # plugin ruling: wolf morph scale 2.0
const BASE_HEIGHT_M := 1.9
const MORPH_DURATION := 1.6 # seconds, human -> wolf (and back)
const MORPH_SWAP_AT := 0.45 # progress where bodies swap

const DEFAULT_FUR := Color(0.34, 0.30, 0.28)
const DEFAULT_MANE := Color(0.19, 0.16, 0.15)
const DEFAULT_BELLY := Color(0.64, 0.58, 0.50)
const EYE_COLOR := Color(1.0, 0.62, 0.12)
const CLAW_COLOR := Color(0.85, 0.82, 0.74)
const NOSE_COLOR := Color(0.08, 0.06, 0.07)

static var _fur_tex: ImageTexture = null
static var _mat_cache: Dictionary = {}

# ---------------------------------------------------------------------------
# Palette
# ---------------------------------------------------------------------------

## Coat colours from a player skin: hair -> fur, darker hair ->
## mane, torso/face -> belly. Falls back to the default coat
## for a missing/invalid skin. Returns {fur, mane, belly, eyes}.
static func palette_from_skin(skin: Image) -> Dictionary:
	var pal := {"fur": DEFAULT_FUR, "mane": DEFAULT_MANE,
		"belly": DEFAULT_BELLY, "eyes": EYE_COLOR}
	if skin == null or skin.get_width() < 64 or skin.get_height() < 32:
		return pal
	var img := skin
	if img.is_compressed():
		img = img.duplicate()
		img.decompress()
	var scale_px := maxi(1, img.get_width() / 64)
	# MC skin layout: hair = head top (8,0,8x8) + overlay top
	# (40,0,8x8); torso front (20,20,8x12); face (8,8,8x8).
	var hair := _avg_region(img, 8, 0, 8, 8, scale_px)
	var hair_overlay := _avg_region(img, 40, 0, 8, 8, scale_px)
	if hair_overlay.a > 0.05:
		hair = hair.lerp(hair_overlay, 0.5)
	var torso := _avg_region(img, 20, 20, 8, 12, scale_px)
	var face := _avg_region(img, 8, 8, 8, 8, scale_px)
	if hair.a > 0.05:
		# Pull hair colour toward charcoal-brown so bright skins
		# still read as a dark-fantasy beast, keeping the hue.
		pal["fur"] = Color(hair.r, hair.g, hair.b).lerp(
			Color(0.24, 0.21, 0.19), 0.5)
		pal["mane"] = (pal["fur"] as Color).darkened(0.45)
	if torso.a > 0.05:
		pal["belly"] = Color(torso.r, torso.g, torso.b).lerp(
			DEFAULT_BELLY, 0.6).lightened(0.08)
	elif face.a > 0.05:
		pal["belly"] = Color(face.r, face.g, face.b).lerp(
			DEFAULT_BELLY, 0.65)
	return pal

static func _avg_region(img: Image, x: int, y: int, w: int,
		h: int, s: int) -> Color:
	var sum := Vector4.ZERO
	var n := 0
	for py in range(y * s, mini((y + h) * s, img.get_height())):
		for px in range(x * s, mini((x + w) * s, img.get_width())):
			var c := img.get_pixel(px, py)
			if c.a > 0.1:
				sum += Vector4(c.r, c.g, c.b, c.a)
				n += 1
	if n == 0:
		return Color(0, 0, 0, 0)
	sum /= float(n)
	return Color(sum.x, sum.y, sum.z, sum.w)

## NPC coat variation from a seed: greys, browns, near-black.
static func palette_for_seed(seed_value: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value * 2654435761 + 97
	var coats := [
		Color(0.23, 0.20, 0.19), Color(0.32, 0.26, 0.20),
		Color(0.16, 0.15, 0.17), Color(0.38, 0.34, 0.30),
		Color(0.27, 0.21, 0.16), Color(0.20, 0.22, 0.26),
	]
	var fur: Color = coats[abs(seed_value) % coats.size()]
	fur = fur.lerp(Color.WHITE, rng.randf_range(0.0, 0.08))
	return {"fur": fur, "mane": fur.darkened(0.45),
		"belly": fur.lightened(0.55), "eyes": EYE_COLOR}

# ---------------------------------------------------------------------------
# Materials / primitives
# ---------------------------------------------------------------------------

## Procedural fur streak texture (shared): vertical strands with
## value noise, multiplied over the coat colour.
static func fur_texture() -> ImageTexture:
	if _fur_tex != null:
		return _fur_tex
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261220
	var strand := PackedFloat32Array()
	strand.resize(size)
	for x in size:
		strand[x] = rng.randf_range(0.80, 1.0)
	for y in size:
		for x in size:
			var flow := strand[(x + int(sin(float(y) * 0.11) * 2.0)
				+ size) % size]
			var v := flow * rng.randf_range(0.82, 1.05)
			v *= 0.92 + 0.08 * sin(float(y) * 0.7 + float(x) * 0.05)
			img.set_pixel(x, y, Color(v, v, v))
	_fur_tex = ImageTexture.create_from_image(img)
	return _fur_tex

static func _mat(color: Color, fur: bool = true,
		emission: float = 0.0) -> StandardMaterial3D:
	var key := "%s|%s|%.2f" % [color.to_html(), str(fur), emission]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.95
	if fur:
		mat.albedo_texture = fur_texture()
		mat.uv1_scale = Vector3(1.0, 1.0, 1.0)
	if emission > 0.0:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = emission
	_mat_cache[key] = mat
	return mat

static func _mesh(parent: Node3D, mesh: Mesh, pos: Vector3,
		mat: Material, rot: Vector3 = Vector3.ZERO,
		scl: Vector3 = Vector3.ONE, part_name: String = "") -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	mi.scale = scl
	mi.material_override = mat
	if part_name != "":
		mi.name = part_name
	parent.add_child(mi)
	return mi

static func _sphere(parent: Node3D, radius: float, pos: Vector3,
		mat: Material, scl: Vector3 = Vector3.ONE,
		part_name: String = "") -> MeshInstance3D:
	var m := SphereMesh.new()
	m.radius = radius
	m.height = radius * 2.0
	m.radial_segments = 24
	m.rings = 16
	return _mesh(parent, m, pos, mat, Vector3.ZERO, scl, part_name)

## Capsule hanging down -Y from its parent pivot (limb segment):
## top of the capsule sits at the joint.
static func _limb(parent: Node3D, radius: float, length: float,
		mat: Material, part_name: String = "") -> MeshInstance3D:
	var m := CapsuleMesh.new()
	m.radius = radius
	m.height = length + radius * 2.0
	m.radial_segments = 20
	m.rings = 8
	return _mesh(parent, m, Vector3(0, -length * 0.5, 0), mat,
		Vector3.ZERO, Vector3.ONE, part_name)

static func _capsule(parent: Node3D, radius: float, length: float,
		pos: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO,
		scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var m := CapsuleMesh.new()
	m.radius = radius
	m.height = length + radius * 2.0
	m.radial_segments = 20
	m.rings = 8
	return _mesh(parent, m, pos, mat, rot, scl)

## Cone pointing +Y (tip up), base at pos.y - height/2.
static func _cone(parent: Node3D, radius: float, height: float,
		pos: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO,
		scl: Vector3 = Vector3.ONE) -> MeshInstance3D:
	var m := CylinderMesh.new()
	m.top_radius = 0.001
	m.bottom_radius = radius
	m.height = height
	m.radial_segments = 16
	return _mesh(parent, m, pos, mat, rot, scl)

static func _pivot(parent: Node3D, part_name: String,
		pos: Vector3) -> Node3D:
	var p := Node3D.new()
	p.name = part_name
	p.position = pos
	parent.add_child(p)
	return p

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

static func build_from_skin(skin: Image) -> Node3D:
	return build(palette_from_skin(skin))

static func build_for_npc(seed_value: int) -> Node3D:
	return build(palette_for_seed(seed_value))

## The beast. Root scale is FORM_SCALE (2.0); meta carries
## form_scale / height_m / palette for callers and QA.
static func build(palette: Dictionary) -> Node3D:
	var fur: Color = palette.get("fur", DEFAULT_FUR)
	var mane_c: Color = palette.get("mane", DEFAULT_MANE)
	var belly_c: Color = palette.get("belly", DEFAULT_BELLY)
	var fur_mat := _mat(fur)
	var mane_mat := _mat(mane_c)
	var belly_mat := _mat(belly_c)
	var dark_mat := _mat(fur.darkened(0.3))
	var claw_mat := _mat(CLAW_COLOR, false)
	var nose_mat := _mat(NOSE_COLOR, false)
	var eye_mat := _mat(palette.get("eyes", EYE_COLOR), false, 2.2)
	var tongue_mat := _mat(Color(0.42, 0.16, 0.18), false)

	var root := Node3D.new()
	root.name = "WerewolfForm"
	root.scale = Vector3.ONE * FORM_SCALE
	root.set_meta("form_scale", FORM_SCALE)
	root.set_meta("height_m", BASE_HEIGHT_M * FORM_SCALE)
	root.set_meta("palette", palette)

	# --- Legs: digitigrade. Hip -> thigh forward, shin back,
	# long paw forward, toes + claws. ---
	for side in [-1.0, 1.0]:
		var leg := _pivot(root, "leg_l" if side < 0 else "leg_r",
			Vector3(0.16 * side, 0.96, 0.03))
		_sphere(leg, 0.17, Vector3(0, -0.04, 0), fur_mat,
			Vector3(0.9, 1.15, 1.1)) # haunch
		var thigh := _pivot(leg, "thigh", Vector3.ZERO)
		thigh.rotation.x = -0.55 # knee forward
		_limb(thigh, 0.135, 0.40, fur_mat)
		var shin := _pivot(thigh, "shin", Vector3(0, -0.42, 0))
		shin.rotation.x = 0.95 # hock back
		_limb(shin, 0.085, 0.38, dark_mat)
		var paw := _pivot(shin, "paw", Vector3(0, -0.42, 0))
		paw.rotation.x = -0.40 # foot flat-ish, toes forward
		_capsule(paw, 0.075, 0.20, Vector3(0, -0.03, -0.10),
			dark_mat, Vector3(PI * 0.5, 0, 0), Vector3(1.15, 1, 1))
		for toe in 4:
			var tx := (float(toe) - 1.5) * 0.055
			_capsule(paw, 0.028, 0.07, Vector3(tx, -0.055, -0.24),
				dark_mat, Vector3(PI * 0.5, 0, 0))
			_cone(paw, 0.016, 0.07, Vector3(tx, -0.06, -0.31),
				claw_mat, Vector3(-PI * 0.55, 0, 0))

	# --- Torso: pelvis, tapered abdomen, heavy chest, hunched
	# forward (offsets baked in; pivot stays neutral). ---
	var torso := _pivot(root, "torso", Vector3(0, 0.98, 0.02))
	_sphere(torso, 0.21, Vector3(0, 0.02, 0.03), fur_mat,
		Vector3(1.0, 0.95, 0.95)) # pelvis
	_capsule(torso, 0.17, 0.26, Vector3(0, 0.22, -0.03), fur_mat,
		Vector3(0.35, 0, 0), Vector3(1.05, 1, 0.9)) # abdomen
	_sphere(torso, 0.26, Vector3(0, 0.44, -0.09), fur_mat,
		Vector3(1.18, 1.05, 1.0)) # chest / shoulders mass
	_sphere(torso, 0.19, Vector3(0, 0.38, -0.21), belly_mat,
		Vector3(0.80, 1.30, 0.55)) # pale chest bib
	for side in [-1.0, 1.0]:
		_sphere(torso, 0.13, Vector3(0.30 * side, 0.52, -0.06),
			fur_mat, Vector3(1, 1.1, 1)) # deltoid
	# Mane ruff: ring of flattened fur spikes around neck/shoulders.
	for i in 14:
		var a := TAU * float(i) / 14.0
		var ring_pos := Vector3(sin(a) * 0.30, 0.58 + cos(a) * 0.10,
			-0.06 + cos(a) * 0.22)
		if ring_pos.z < -0.24 and absf(ring_pos.x) < 0.16:
			continue # keep the throat bib visible
		_cone(torso, 0.075, 0.30, ring_pos, mane_mat,
			Vector3(cos(a) * 0.9 + 0.5, 0, -sin(a) * 0.9),
			Vector3(1, 1, 0.55))
	# Spine ridge spikes down the back.
	for i in 5:
		var t := float(i) / 4.0
		_cone(torso, 0.06 - t * 0.02, 0.22 - t * 0.08,
			Vector3(0, lerpf(0.62, 0.10, t), lerpf(0.10, 0.20, t)),
			mane_mat, Vector3(0.85, 0, 0), Vector3(0.55, 1, 1))

	# --- Arms: long, knuckle-dragging. Shoulder -> upper ->
	# forearm -> clawed hand. ---
	for side in [-1.0, 1.0]:
		var arm := _pivot(torso, "arm_l" if side < 0 else "arm_r",
			Vector3(0.34 * side, 0.52, -0.05))
		_limb(arm, 0.105, 0.36, fur_mat)
		var fore := _pivot(arm, "forearm", Vector3(0, -0.40, 0))
		fore.rotation.x = -0.28 # hands drift forward
		_limb(fore, 0.085, 0.34, dark_mat)
		# Forearm fur fringe.
		for i in 3:
			_cone(fore, 0.045, 0.18,
				Vector3(0, -0.10 - float(i) * 0.13, 0.075),
				mane_mat, Vector3(2.6, 0, 0), Vector3(0.6, 1, 1))
		var hand := _pivot(fore, "hand", Vector3(0, -0.40, 0))
		_sphere(hand, 0.085, Vector3(0, -0.03, -0.01), dark_mat,
			Vector3(1.1, 1.25, 1.0))
		for finger in 4:
			var fx := (float(finger) - 1.5) * 0.045
			var len_f := 0.13 - absf(float(finger) - 1.5) * 0.018
			_capsule(hand, 0.022, len_f,
				Vector3(fx, -0.13, -0.03), dark_mat,
				Vector3(-0.35, 0, fx * 1.2))
			_cone(hand, 0.013, 0.085,
				Vector3(fx * 1.15, -0.22, -0.06), claw_mat,
				Vector3(PI - 0.5, 0, fx * 1.2))
		# Thumb claw, inboard.
		_cone(hand, 0.013, 0.07,
			Vector3(-0.085 * side, -0.12, -0.05), claw_mat,
			Vector3(PI - 0.4, 0, 0.7 * side))

	# --- Head: skull, muzzle, jaw, ears, fangs, amber eyes. ---
	var head := _pivot(torso, "head", Vector3(0, 0.66, -0.14))
	_sphere(head, 0.19, Vector3(0, 0.07, 0.02), fur_mat,
		Vector3(0.92, 0.95, 1.05)) # skull
	for side in [-1.0, 1.0]:
		_sphere(head, 0.09, Vector3(0.11 * side, -0.01, -0.05),
			fur_mat, Vector3(0.8, 1.0, 1.1)) # cheek ruff
		_cone(head, 0.07, 0.24, Vector3(0.17 * side, -0.10, 0.03),
			mane_mat, Vector3(2.9, 0, 0.45 * side),
			Vector3(0.55, 1, 1)) # cheek spike
		# Ear: tall cone, slight outward tilt, pale inner.
		_cone(head, 0.065, 0.24, Vector3(0.095 * side, 0.27, 0.03),
			fur_mat, Vector3(-0.12, 0, -0.18 * side),
			Vector3(1, 1, 0.55))
		_cone(head, 0.038, 0.16, Vector3(0.095 * side, 0.25, -0.005),
			belly_mat, Vector3(-0.12, 0, -0.18 * side),
			Vector3(1, 1, 0.4))
		# Brow ridge + glowing eye.
		_sphere(head, 0.055, Vector3(0.075 * side, 0.13, -0.115),
			mane_mat, Vector3(1.2, 0.55, 0.8))
		_sphere(head, 0.026, Vector3(0.072 * side, 0.105, -0.145),
			eye_mat, Vector3.ONE, "eye_l" if side < 0 else "eye_r")
	# Muzzle: tapered cylinder forward, nose, jaw slightly open.
	var muzzle := CylinderMesh.new()
	muzzle.top_radius = 0.062
	muzzle.bottom_radius = 0.115
	muzzle.height = 0.36
	muzzle.radial_segments = 20
	_mesh(head, muzzle, Vector3(0, 0.015, -0.25), fur_mat,
		Vector3(-PI * 0.5, 0, 0), Vector3(1.0, 1.0, 0.88))
	_sphere(head, 0.055, Vector3(0, 0.045, -0.435), nose_mat,
		Vector3(1.15, 0.8, 0.8)) # nose
	_capsule(head, 0.055, 0.20, Vector3(0, -0.085, -0.20),
		belly_mat, Vector3(PI * 0.5 - 0.18, 0, 0),
		Vector3(0.95, 1, 0.8)) # jaw
	_sphere(head, 0.045, Vector3(0, -0.075, -0.27), tongue_mat,
		Vector3(0.8, 0.35, 1.6)) # tongue
	# Fangs: two big uppers, smaller lowers, tooth rows.
	for side in [-1.0, 1.0]:
		_cone(head, 0.018, 0.11, Vector3(0.055 * side, -0.075, -0.33),
			claw_mat, Vector3(PI, 0, 0))
		_cone(head, 0.013, 0.07, Vector3(0.048 * side, -0.055, -0.30),
			claw_mat, Vector3.ZERO)
		for i in 3:
			_cone(head, 0.009, 0.04,
				Vector3(0.06 * side, -0.06, -0.20 - float(i) * 0.045),
				claw_mat, Vector3(PI, 0, 0))

	# --- Tail: segmented, curving down and back, bushy tip. ---
	var tail := _pivot(root, "tail", Vector3(0, 1.04, 0.20))
	var seg_parent: Node3D = tail
	var seg_rot := [0.9, 0.35, 0.1, -0.25]
	var seg_r := [0.075, 0.085, 0.09, 0.07]
	for i in 4:
		var seg := _pivot(seg_parent, "tail_seg_%d" % i,
			Vector3(0, -0.20, 0) if i > 0 else Vector3.ZERO)
		seg.rotation.x = seg_rot[i]
		_limb(seg, seg_r[i], 0.20, mane_mat if i >= 2 else fur_mat)
		seg_parent = seg
	_cone(seg_parent, 0.07, 0.26, Vector3(0, -0.30, 0), mane_mat,
		Vector3(PI, 0, 0), Vector3(1, 1, 0.7))

	return root

# ---------------------------------------------------------------------------
# First-person claw viewmodel
# ---------------------------------------------------------------------------

## Both clawed forearms for first person, built in camera space:
## camera looks down -Z, +X is right, +Y is up. The paws sit in
## the lower corners with claws reaching into frame; the right
## paw carries the mine/attack swing (pose_claw_viewmodel).
## Same smooth primitives and skin-tinted coat as the full form.
static func build_claw_viewmodel(palette: Dictionary) -> Node3D:
	var fur: Color = palette.get("fur", DEFAULT_FUR)
	var mane_c: Color = palette.get("mane", DEFAULT_MANE)
	# Viewmodel light: slight emission so the paws read against a
	# dark night instead of collapsing into black silhouettes.
	var fur_mat := _mat(fur.lightened(0.22), true, 0.20)
	var mane_mat := _mat(mane_c.lightened(0.18), true, 0.16)
	var dark_mat := _mat(fur.darkened(0.12).lightened(0.10), true, 0.16)
	var claw_mat := _mat(CLAW_COLOR, false, 0.22)
	var root := Node3D.new()
	root.name = "WerewolfClawViewmodel"
	root.set_meta("palette", palette)
	var claw_count := 0
	for side in [-1.0, 1.0]:
		var arm := _pivot(root, "claw_l" if side < 0 else "claw_r",
			Vector3(0.56 * side, -0.56, -0.62))
		# Forearm sweeping in from the lower corner toward centre.
		_capsule(arm, 0.070, 0.40, Vector3(-0.10 * side, 0.03, -0.14),
			fur_mat, Vector3(1.12, 0, 0.38 * side))
		_capsule(arm, 0.056, 0.30, Vector3(-0.17 * side, 0.09, -0.30),
			dark_mat, Vector3(1.25, 0, 0.30 * side))
		# Fur fringe along the outer forearm.
		for i in 3:
			_cone(arm, 0.042, 0.17,
				Vector3(0.02 * side - 0.05 * side * float(i),
					-0.02 + float(i) * 0.05, -0.08 - float(i) * 0.11),
				mane_mat, Vector3(2.55, 0, -0.35 * side),
				Vector3(0.6, 1, 1))
		# Paw: knuckle mass, four fingers, thumb, pale claws.
		var hand := _pivot(arm, "hand",
			Vector3(-0.23 * side, 0.14, -0.43))
		_sphere(hand, 0.082, Vector3.ZERO, dark_mat,
			Vector3(1.15, 0.95, 1.25))
		for finger in 4:
			var fx := (float(finger) - 1.5) * 0.047
			var len_f := 0.13 - absf(float(finger) - 1.5) * 0.016
			_capsule(hand, 0.021, len_f,
				Vector3(fx, -0.015, -0.10), dark_mat,
				Vector3(PI * 0.5 - 0.22, 0, fx * 1.4))
			_cone(hand, 0.013, 0.095,
				Vector3(fx * 1.18, -0.045, -0.20), claw_mat,
				Vector3(-PI * 0.5 - 0.28, 0, fx * 1.4))
			claw_count += 1
		_cone(hand, 0.013, 0.075,
			Vector3(-0.085 * side, -0.01, -0.09), claw_mat,
			Vector3(-PI * 0.5 - 0.15, 0, -0.65 * side))
		claw_count += 1
	root.set_meta("claw_count", claw_count)
	return root

static func build_claw_viewmodel_from_skin(skin: Image) -> Node3D:
	return build_claw_viewmodel(palette_from_skin(skin))

## Pose the viewmodel for one frame. swing_p < 0 idle, else
## 0..1 mine/attack progress (right paw chops across frame);
## bob_phase/bob_amp carry the walk sway; time drives idle
## breathing. Deterministic from the rest pose, no state.
static func pose_claw_viewmodel(root: Node3D, swing_p: float,
		bob_phase: float, bob_amp: float, time: float) -> void:
	if root == null:
		return
	var bob := sin(bob_phase) * 0.018 * clampf(bob_amp, 0.0, 1.0)
	var breathe := sin(time * 1.6) * 0.006
	var left := pivot_of(root, "claw_l")
	if left:
		left.position = Vector3(-0.56, -0.56 - bob + breathe, -0.62)
		left.rotation = Vector3(0.04 * sin(time * 0.9), 0.05, -0.03)
	var right := pivot_of(root, "claw_r")
	if right:
		var lift := 0.0
		var chop := 0.0
		if swing_p >= 0.0:
			var p := clampf(swing_p, 0.0, 1.0)
			lift = sin(p * PI)
			chop = smoothstep(0.18, 0.55, p) \
				* (1.0 - smoothstep(0.72, 1.0, p))
		right.position = Vector3(0.56 - 0.20 * chop,
			-0.56 + bob + breathe + 0.17 * lift - 0.10 * chop,
			-0.62 - 0.13 * chop)
		right.rotation = Vector3(-0.55 * lift + 0.35 * chop,
			-0.30 * chop, 0.28 * lift - 0.18 * chop)

# ---------------------------------------------------------------------------
# Pose (NPC driving; player uses player_body.gd pose code)
# ---------------------------------------------------------------------------

static func pivot_of(root: Node3D, part_name: String) -> Node3D:
	if root == null:
		return null
	return root.find_child(part_name, true, false) as Node3D

## Walk/idle pose: counter-swinging limbs, tail sway, head bob,
## breathing chest. amp 0..1 (0 idle).
static func pose(root: Node3D, phase: float, amp: float,
		time: float = 0.0) -> void:
	if root == null:
		return
	var s := sin(phase)
	var leg_r := pivot_of(root, "leg_r")
	var leg_l := pivot_of(root, "leg_l")
	var arm_r := pivot_of(root, "arm_r")
	var arm_l := pivot_of(root, "arm_l")
	var head := pivot_of(root, "head")
	var tail := pivot_of(root, "tail")
	var torso := pivot_of(root, "torso")
	if leg_r: leg_r.rotation.x = s * 0.55 * amp
	if leg_l: leg_l.rotation.x = -s * 0.55 * amp
	if arm_r: arm_r.rotation.x = -s * 0.45 * amp
	if arm_l: arm_l.rotation.x = s * 0.45 * amp
	if head:
		head.rotation.x = sin(time * 0.9) * 0.05 - 0.08 * amp
		head.rotation.y = sin(time * 0.37) * 0.12 * (1.0 - amp)
	if tail: tail.rotation.y = sin(time * 1.4 + phase * 0.5) * 0.3
	if torso:
		torso.rotation.x = -0.06 * amp + sin(time * 1.6) * 0.012

# ---------------------------------------------------------------------------
# Transformation curves (shared by player swap animation + QA)
# ---------------------------------------------------------------------------

## Wolf root scale during morph progress p (0 human, 1 wolf):
## appears at swap point smaller, grows to FORM_SCALE with a
## slight overshoot, settles at exactly 2.0.
static func morph_wolf_scale(p: float) -> float:
	if p < MORPH_SWAP_AT:
		return 0.0
	var t := (p - MORPH_SWAP_AT) / (1.0 - MORPH_SWAP_AT)
	var eased := 1.0 - pow(1.0 - t, 3.0)
	var overshoot := sin(t * PI) * 0.12 * (1.0 - t)
	return lerpf(1.25, FORM_SCALE, eased) + overshoot

## Human root scale during morph: hunch-shrink before the swap,
## regrow after it on the way back (same curve reversed).
static func morph_human_scale(p: float) -> float:
	if p >= MORPH_SWAP_AT:
		return 0.0
	var t := p / MORPH_SWAP_AT
	return lerpf(1.0, 0.90, t * t)

## Extra forward hunch (radians) through the morph: peaks at
## the swap, zero at both ends.
static func morph_hunch(p: float) -> float:
	return -0.55 * sin(clampf(p, 0.0, 1.0) * PI)

# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	var script = load("res://scripts/werewolf_model.gd")
	var wolf: Node3D = script.build(script.palette_for_seed(7))
	if wolf == null:
		return ["werewolf: build returned null"]
	if absf(wolf.scale.x - FORM_SCALE) > 0.001:
		failures.append("werewolf: root scale %.3f != 2.0" % wolf.scale.x)
	if absf(float(wolf.get_meta("height_m", 0.0)) - 3.8) > 0.01:
		failures.append("werewolf: height meta wrong")
	for part in ["head", "torso", "arm_r", "arm_l", "leg_r",
			"leg_l", "tail", "eye_r", "eye_l"]:
		if script.pivot_of(wolf, part) == null:
			failures.append("werewolf: missing part " + part)
	# Smooth forms only: no boxes anywhere, real mesh count.
	var meshes := 0
	var boxes := 0
	var stack: Array = [wolf]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			meshes += 1
			if (n as MeshInstance3D).mesh is BoxMesh:
				boxes += 1
		stack.append_array(n.get_children())
	if meshes < 60:
		failures.append("werewolf: only %d meshes" % meshes)
	if boxes > 0:
		failures.append("werewolf: %d box meshes (must be smooth)" % boxes)
	# Pose moves limbs in counter-phase.
	script.pose(wolf, PI * 0.5, 1.0, 1.0)
	var lr: Node3D = script.pivot_of(wolf, "leg_r")
	var ll: Node3D = script.pivot_of(wolf, "leg_l")
	if lr.rotation.x <= 0.2 or ll.rotation.x >= -0.2:
		failures.append("werewolf: pose legs not counter-swinging")
	script.pose(wolf, 0.0, 0.0, 0.0)
	if absf(lr.rotation.x) > 0.001:
		failures.append("werewolf: idle pose not neutral")
	wolf.free()
	# Skin compatibility: red hair -> reddish fur, distinct from
	# the default coat; invalid skin -> default palette.
	var skin := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	skin.fill(Color(0.8, 0.6, 0.45, 1))
	for y in 8:
		for x in range(8, 16):
			skin.set_pixel(x, y, Color(0.75, 0.15, 0.08, 1))
	var pal: Dictionary = script.palette_from_skin(skin)
	var fur: Color = pal["fur"]
	if fur.r <= fur.b + 0.08:
		failures.append("werewolf: skin hair tint lost: %s" % fur)
	var pal_default: Dictionary = script.palette_from_skin(null)
	if pal_default["fur"] != DEFAULT_FUR:
		failures.append("werewolf: null skin not default palette")
	var wolf2: Node3D = script.build_from_skin(skin)
	if wolf2 == null or script.pivot_of(wolf2, "head") == null:
		failures.append("werewolf: build_from_skin failed")
	else:
		wolf2.free()
	# NPC seed variation is deterministic and varied.
	var a: Dictionary = script.palette_for_seed(3)
	var b: Dictionary = script.palette_for_seed(3)
	var c: Dictionary = script.palette_for_seed(4)
	if a["fur"] != b["fur"]:
		failures.append("werewolf: seed palette not deterministic")
	if a["fur"] == c["fur"]:
		failures.append("werewolf: seed palette not varied")
	# Morph curves: endpoints exact, swap point consistent.
	if script.morph_wolf_scale(0.0) != 0.0 \
			or absf(script.morph_wolf_scale(1.0) - FORM_SCALE) > 0.001:
		failures.append("werewolf: morph wolf scale endpoints wrong")
	if absf(script.morph_human_scale(0.0) - 1.0) > 0.001 \
			or script.morph_human_scale(1.0) != 0.0:
		failures.append("werewolf: morph human scale endpoints wrong")
	if absf(script.morph_hunch(0.0)) > 0.001 \
			or absf(script.morph_hunch(1.0)) > 0.001 \
			or script.morph_hunch(0.5) > -0.4:
		failures.append("werewolf: morph hunch curve wrong")
	# First-person claw viewmodel: both paws, ten claws, smooth
	# only, skin-tinted, right paw chops on swing.
	var claws: Node3D = script.build_claw_viewmodel_from_skin(skin)
	if claws == null or script.pivot_of(claws, "claw_r") == null \
			or script.pivot_of(claws, "claw_l") == null:
		failures.append("werewolf: claw viewmodel missing a paw")
	else:
		if int(claws.get_meta("claw_count", 0)) != 10:
			failures.append("werewolf: claw viewmodel claw count wrong")
		var claw_meshes := 0
		var claw_boxes := 0
		var claw_stack: Array = [claws]
		while not claw_stack.is_empty():
			var cn: Node = claw_stack.pop_back()
			if cn is MeshInstance3D:
				claw_meshes += 1
				if (cn as MeshInstance3D).mesh is BoxMesh:
					claw_boxes += 1
			claw_stack.append_array(cn.get_children())
		if claw_meshes < 24 or claw_boxes > 0:
			failures.append("werewolf: claw viewmodel meshes %d boxes %d"
				% [claw_meshes, claw_boxes])
		script.pose_claw_viewmodel(claws, -1.0, 0.0, 0.0, 0.0)
		var rest_r: Vector3 = script.pivot_of(claws, "claw_r").position
		script.pose_claw_viewmodel(claws, 0.45, 0.0, 0.0, 0.0)
		var swing_r: Vector3 = script.pivot_of(claws, "claw_r").position
		if swing_r.x >= rest_r.x - 0.08 or swing_r.z >= rest_r.z - 0.04:
			failures.append("werewolf: claw swing does not chop")
		claws.free()
	return failures
