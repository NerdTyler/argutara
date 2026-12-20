class_name Skins
extends RefCounted
## Minecraft-format player skins + capes for Argutara (original code;
## the 64x64 layout is the de-facto interchange format players bring
## their own PNGs in — no Mojang art ships here, the default skin and
## cape below are drawn procedurally in this file).
##
## Supported input:
##   * Modern skin 64x64 (base + overlay layers, classic 4px arms or
##     slim 3px arms, auto-detected with manual override).
##   * Legacy skin 64x32 (pre-1.8: head/hat/torso/right arm/right
##     leg) — converted to 64x64 by mirroring the right limbs into
##     the left-limb slots, face by face.
##   * HD multiples (128x128 skin, 128x64 cape, ...) — accepted and
##     downscaled nearest-neighbour to the canonical size.
##   * Cape 64x32 (cape box 10x16x1 at origin, elytra wing region at
##     x=22 carried as UV data only).
##
## Everything is static and stateless; main.gd owns the live skin.
## Coordinate conventions for avatar data: units are skin pixels,
## origin at the feet centre, +Y up, character faces -Z (Godot
## forward), +X is the character's RIGHT. 32px == full height.
##
## Integration sketch (main.gd):
##   var got := Skins.load_user_skin()          # or default_skin()
##   figure.texture = Skins.preview_texture(got.image, got.model, 4)
##   var avatar := Skins.build_avatar(got.image, cape_img, got.model)
##   # drag-drop: in on_files_dropped(), before the texture-pack path:
##   var drop := Skins.handle_dropped_files(files, true)
##   if drop.ok: refresh figure/avatar from drop.skin / drop.cape

const SKIN_W := 64
const SKIN_H := 64
const LEGACY_H := 32
const CAPE_W := 64
const CAPE_H := 32
const MODEL_CLASSIC := "classic"
const MODEL_SLIM := "slim"
const MODEL_AUTO := "auto"
const USER_SKIN_PATH := "user://skin.png"
const USER_CAPE_PATH := "user://cape.png"
const DEFAULT_HEIGHT_M := 1.8
const PX_PER_HEIGHT := 32.0 # legs 12 + torso 12 + head 8
const UV_EPS_PX := 0.02 # UV inset vs neighbour-face bleed under mips

# Part table: [name, layer, origin, w, d, h, inflate_px, centre_px,
# pivot_px]. Arm w/centre-x are adjusted for slim in parts().
# Face rects derive from origin+w/d/h via the standard box unwrap:
#   top    (u+d,     v,   w, d)    bottom (u+d+w,   v,   w, d)
#   right  (u,       v+d, d, h)    front  (u+d,     v+d, w, h)
#   left   (u+d+w,   v+d, d, h)    back   (u+2d+w,  v+d, w, h)
# "right"/"left" are the character's own sides.
const _PART_DEFS := [
	["head", "base", Vector2i(0, 0), 8, 8, 8, 0.0,
		Vector3(0, 28, 0), Vector3(0, 24, 0)],
	["head_overlay", "overlay", Vector2i(32, 0), 8, 8, 8, 0.5,
		Vector3(0, 28, 0), Vector3(0, 24, 0)],
	["torso", "base", Vector2i(16, 16), 8, 4, 12, 0.0,
		Vector3(0, 18, 0), Vector3(0, 12, 0)],
	["torso_overlay", "overlay", Vector2i(16, 32), 8, 4, 12, 0.25,
		Vector3(0, 18, 0), Vector3(0, 12, 0)],
	["arm_r", "base", Vector2i(40, 16), 4, 4, 12, 0.0,
		Vector3(6, 18, 0), Vector3(5, 22, 0)],
	["arm_r_overlay", "overlay", Vector2i(40, 32), 4, 4, 12, 0.25,
		Vector3(6, 18, 0), Vector3(5, 22, 0)],
	["arm_l", "base", Vector2i(32, 48), 4, 4, 12, 0.0,
		Vector3(-6, 18, 0), Vector3(-5, 22, 0)],
	["arm_l_overlay", "overlay", Vector2i(48, 48), 4, 4, 12, 0.25,
		Vector3(-6, 18, 0), Vector3(-5, 22, 0)],
	["leg_r", "base", Vector2i(0, 16), 4, 4, 12, 0.0,
		Vector3(2, 6, 0), Vector3(2, 12, 0)],
	["leg_r_overlay", "overlay", Vector2i(0, 32), 4, 4, 12, 0.25,
		Vector3(2, 6, 0), Vector3(2, 12, 0)],
	["leg_l", "base", Vector2i(16, 48), 4, 4, 12, 0.0,
		Vector3(-2, 6, 0), Vector3(-2, 12, 0)],
	["leg_l_overlay", "overlay", Vector2i(0, 48), 4, 4, 12, 0.25,
		Vector3(-2, 6, 0), Vector3(-2, 12, 0)],
]
const _FACE_ORDER := ["front", "back", "right", "left", "top", "bottom"]
const _FACE_NORMALS := {
	"front": Vector3(0, 0, -1), "back": Vector3(0, 0, 1),
	"right": Vector3(1, 0, 0), "left": Vector3(-1, 0, 0),
	"top": Vector3(0, 1, 0), "bottom": Vector3(0, -1, 0),
}

# ---------------------------------------------------------------------------
# Box UV mapping data
# ---------------------------------------------------------------------------

## All 12 avatar parts (6 base + 6 overlay) for a model
## ("classic"/"slim"; anything else = classic). Each entry:
## {name, layer, origin:Vector2i, box_px:Vector3 (w,h,d),
##  inflate_px:float, centre_px:Vector3, pivot_px:Vector3,
##  faces:{front/back/right/left/top/bottom: Rect2i in skin px},
##  uv:{same keys: Rect2 normalised 0..1}}
static func parts(model: String = MODEL_CLASSIC) -> Array:
	var slim := model == MODEL_SLIM
	var out: Array = []
	for def in _PART_DEFS:
		var w: int = def[3]
		var centre: Vector3 = def[7]
		if slim and String(def[0]).begins_with("arm_"):
			w = 3
			centre.x = 5.5 if centre.x > 0.0 else -5.5
		out.append(_part_dict(def[0], def[1], def[2], w, def[4],
			def[5], def[6], centre, def[8],
			Vector2(SKIN_W, SKIN_H)))
	return out

static func part_named(name: String,
		model: String = MODEL_CLASSIC) -> Dictionary:
	for p in parts(model):
		if p["name"] == name:
			return p
	return {}

## Cape box (10 wide, 16 tall, 1 deep) + elytra wing region, same
## dict shape as parts() entries, UVs normalised over 64x32. The
## visible outer face of a worn cape is "back" in skin terms (it
## faces away from the wearer, +Z); "front" is the inner face.
static func cape_part() -> Dictionary:
	var cape := _part_dict("cape", "base", Vector2i(0, 0), 10, 1, 16,
		0.0, Vector3(0, 15, 2.6), Vector3(0, 23, 2.6),
		Vector2(CAPE_W, CAPE_H))
	cape["elytra"] = _part_dict("elytra_wing", "base",
		Vector2i(22, 0), 10, 2, 20, 0.0, Vector3.ZERO, Vector3.ZERO,
		Vector2(CAPE_W, CAPE_H))
	return cape

static func _part_dict(name: String, layer: String, origin: Vector2i,
		w: int, d: int, h: int, inflate: float, centre: Vector3,
		pivot: Vector3, tex_size: Vector2) -> Dictionary:
	var faces := _face_rects(origin, w, d, h)
	var uv := {}
	for face in faces:
		var r: Rect2i = faces[face]
		uv[face] = Rect2(float(r.position.x) / tex_size.x,
			float(r.position.y) / tex_size.y,
			float(r.size.x) / tex_size.x,
			float(r.size.y) / tex_size.y)
	return {
		"name": name, "layer": layer, "origin": origin,
		"box_px": Vector3(w, h, d), "inflate_px": inflate,
		"centre_px": centre, "pivot_px": pivot,
		"faces": faces, "uv": uv,
	}

static func _face_rects(origin: Vector2i, w: int, d: int,
		h: int) -> Dictionary:
	var u := origin.x
	var v := origin.y
	return {
		"top": Rect2i(u + d, v, w, d),
		"bottom": Rect2i(u + d + w, v, w, d),
		"right": Rect2i(u, v + d, d, h),
		"front": Rect2i(u + d, v + d, w, h),
		"left": Rect2i(u + d + w, v + d, d, h),
		"back": Rect2i(u + 2 * d + w, v + d, w, h),
	}

# ---------------------------------------------------------------------------
# Validation / detection / normalisation
# ---------------------------------------------------------------------------

## {ok, errors:[String], warnings:[String], format:
## "modern"|"legacy"|"hd_modern"|"hd_legacy"|"invalid",
## width, height, model: detected "classic"|"slim"|""}
static func validate_skin(img: Image) -> Dictionary:
	var res := {"ok": false, "errors": [], "warnings": [],
		"format": "invalid", "width": 0, "height": 0, "model": ""}
	if img == null or img.is_empty():
		res["errors"].append("no image")
		return res
	var w := img.get_width()
	var h := img.get_height()
	res["width"] = w
	res["height"] = h
	if w < SKIN_W or w % SKIN_W != 0:
		res["errors"].append(
			"width %d is not 64 or a multiple of 64" % w)
		return res
	var scale := w / SKIN_W
	if h == SKIN_H * scale:
		res["format"] = "modern" if scale == 1 else "hd_modern"
	elif h == LEGACY_H * scale:
		res["format"] = "legacy" if scale == 1 else "hd_legacy"
	else:
		res["errors"].append(
			"height %d does not match 64x64 or legacy 64x32 (x%d)"
			% [h, scale])
		return res
	if scale > 1:
		res["warnings"].append(
			"HD skin x%d will be downscaled to 64px" % scale)
	var probe := _to_rgba(img)
	if scale > 1:
		probe.resize(SKIN_W, h / scale, Image.INTERPOLATE_NEAREST)
	if res["format"].ends_with("legacy"):
		res["model"] = MODEL_CLASSIC
		res["warnings"].append(
			"legacy 64x32: left limbs mirrored, no body overlay")
	else:
		res["model"] = detect_model(probe)
	# Base-layer transparency is rendered opaque by the format;
	# flag it so importers can tell the player their PNG changed.
	var model: String = res["model"]
	var clear := 0
	var total := 0
	for p in parts(model):
		if p["layer"] != "base":
			continue
		if res["format"].ends_with("legacy") and \
				(p["name"] == "arm_l" or p["name"] == "leg_l"):
			continue
		for face in p["faces"]:
			var r: Rect2i = p["faces"][face]
			if r.position.y + r.size.y > probe.get_height():
				continue
			for y in range(r.position.y, r.position.y + r.size.y):
				for x in range(r.position.x, r.position.x + r.size.x):
					total += 1
					if probe.get_pixel(x, y).a < 0.99:
						clear += 1
	if total > 0 and clear == total:
		res["errors"].append("base layer is fully transparent")
		return res
	if clear > 0:
		res["warnings"].append(
			"%d base-layer pixels are transparent; forced opaque"
			% clear)
	res["ok"] = true
	return res

static func validate_cape(img: Image) -> Dictionary:
	var res := {"ok": false, "errors": [], "warnings": [],
		"format": "invalid", "width": 0, "height": 0}
	if img == null or img.is_empty():
		res["errors"].append("no image")
		return res
	var w := img.get_width()
	var h := img.get_height()
	res["width"] = w
	res["height"] = h
	if w < CAPE_W or w % CAPE_W != 0 or h != CAPE_H * (w / CAPE_W):
		res["errors"].append(
			"cape must be 64x32 or a multiple, got %dx%d" % [w, h])
		return res
	res["format"] = "cape" if w == CAPE_W else "hd_cape"
	if w > CAPE_W:
		res["warnings"].append("HD cape will be downscaled to 64x32")
	var probe := _to_rgba(img)
	if w > CAPE_W:
		probe.resize(CAPE_W, CAPE_H, Image.INTERPOLATE_NEAREST)
	var outer: Rect2i = cape_part()["faces"]["back"]
	var opaque := 0
	for y in range(outer.position.y, outer.position.y + outer.size.y):
		for x in range(outer.position.x, outer.position.x + outer.size.x):
			if probe.get_pixel(x, y).a > 0.01:
				opaque += 1
	if opaque == 0:
		res["errors"].append("cape outer face is fully transparent")
		return res
	res["ok"] = true
	return res

## Classic vs slim from the pixels slim arms never use: the outer
## 2px columns of the arm side-row and the tail of the top row, on
## both arms and both sleeve overlays. All transparent => slim.
## Heuristic by necessity (the format stores no flag): a classic
## skin painted transparent exactly there reads as slim, which is
## why every entry point accepts an explicit model override.
static func detect_model(img: Image) -> String:
	if img == null or img.get_width() != SKIN_W \
			or img.get_height() != SKIN_H:
		return MODEL_CLASSIC
	var probe := _to_rgba(img)
	# [x0, y0, x1, y1) zones opaque only on classic arms.
	var zones := [
		[54, 20, 56, 32], [50, 16, 52, 20],   # arm_r + top row
		[54, 36, 56, 48], [50, 32, 52, 36],   # arm_r_overlay
		[46, 52, 48, 64], [42, 48, 44, 52],   # arm_l + top row
		[62, 52, 64, 64], [58, 48, 60, 52],   # arm_l_overlay
	]
	for z in zones:
		for y in range(z[1], z[3]):
			for x in range(z[0], z[2]):
				if probe.get_pixel(x, y).a > 0.01:
					return MODEL_CLASSIC
	return MODEL_SLIM

## Any accepted skin -> canonical 64x64 RGBA8.
## {ok, image, model, format, errors, warnings}
static func normalize_skin(img: Image,
		model: String = MODEL_AUTO) -> Dictionary:
	var v := validate_skin(img)
	var res := {"ok": false, "image": null, "model": MODEL_CLASSIC,
		"format": v["format"], "errors": v["errors"],
		"warnings": v["warnings"]}
	if not v["ok"]:
		return res
	var work := _to_rgba(img)
	if work.get_width() != SKIN_W:
		work.resize(SKIN_W, work.get_height() * SKIN_W
			/ work.get_width(), Image.INTERPOLATE_NEAREST)
	if work.get_height() == LEGACY_H:
		work = convert_legacy(work)
	var chosen: String = v["model"]
	if model == MODEL_CLASSIC or model == MODEL_SLIM:
		chosen = model
	# Base layer is opaque in this format; overlay keeps its alpha.
	for p in parts(chosen):
		if p["layer"] != "base":
			continue
		for face in p["faces"]:
			var r: Rect2i = p["faces"][face]
			for y in range(r.position.y, r.position.y + r.size.y):
				for x in range(r.position.x, r.position.x + r.size.x):
					var c := work.get_pixel(x, y)
					if c.a < 1.0:
						c.a = 1.0
						work.set_pixel(x, y, c)
	res["ok"] = true
	res["image"] = work
	res["model"] = chosen
	return res

static func normalize_cape(img: Image) -> Dictionary:
	var v := validate_cape(img)
	var res := {"ok": false, "image": null, "format": v["format"],
		"errors": v["errors"], "warnings": v["warnings"]}
	if not v["ok"]:
		return res
	var work := _to_rgba(img)
	if work.get_width() != CAPE_W:
		work.resize(CAPE_W, CAPE_H, Image.INTERPOLATE_NEAREST)
	res["ok"] = true
	res["image"] = work
	return res

## Legacy 64x32 -> modern 64x64. Top half copies across; left leg
## and left arm are the right limbs mirrored face-by-face (each
## face flipped horizontally, right/left side faces swapped), the
## same conversion the format itself uses. Body/limb overlays stay
## transparent; the legacy hat becomes the head overlay.
static func convert_legacy(img: Image) -> Image:
	var src := _to_rgba(img)
	var out := Image.create(SKIN_W, SKIN_H, false, Image.FORMAT_RGBA8)
	out.blit_rect(src, Rect2i(0, 0, SKIN_W, LEGACY_H), Vector2i.ZERO)
	_mirror_box(src, Vector2i(0, 16), out, Vector2i(16, 48), 4, 4, 12)
	_mirror_box(src, Vector2i(40, 16), out, Vector2i(32, 48), 4, 4, 12)
	return out

static func _mirror_box(src: Image, s_origin: Vector2i, dst: Image,
		d_origin: Vector2i, w: int, d: int, h: int) -> void:
	var s := _face_rects(s_origin, w, d, h)
	var t := _face_rects(d_origin, w, d, h)
	var pairing := {"top": "top", "bottom": "bottom",
		"front": "front", "back": "back",
		"right": "left", "left": "right"}
	for face in pairing:
		var region := src.get_region(s[face])
		region.flip_x()
		dst.blit_rect(region, Rect2i(Vector2i.ZERO, region.get_size()),
			t[pairing[face]].position)

static func _to_rgba(img: Image) -> Image:
	var copy := img.duplicate()
	if copy.get_format() != Image.FORMAT_RGBA8:
		copy.convert(Image.FORMAT_RGBA8)
	return copy

# ---------------------------------------------------------------------------
# 2D preview (inventory figure / menus)
# ---------------------------------------------------------------------------

## Flat front (or back) render: head/torso/arms/legs base faces
## with overlay faces alpha-blended on top. Canvas is 16x32 classic
## / 14x32 slim at scale 1 (arm+torso+arm wide, 8+12+12 tall),
## transparent around the figure. Accepts any valid skin image
## (legacy/HD normalised internally); null on invalid input.
## Character's right side is on the viewer's left in front view.
static func preview_image(img: Image, model: String = MODEL_AUTO,
		scale: int = 1, view: String = "front") -> Image:
	var norm := normalize_skin(img, model)
	if not norm["ok"]:
		return null
	var skin: Image = norm["image"]
	var slim: bool = norm["model"] == MODEL_SLIM
	var arm_w := 3 if slim else 4
	var canvas := Image.create(arm_w * 2 + 8, 32, false,
		Image.FORMAT_RGBA8)
	var face := "back" if view == "back" else "front"
	# Viewer-left limb: right limbs from the front, left from behind.
	var near := "l" if view == "back" else "r"
	var far := "r" if view == "back" else "l"
	var layout := [
		["head", arm_w, 0], ["torso", arm_w, 8],
		["arm_" + near, 0, 8], ["arm_" + far, arm_w + 8, 8],
		["leg_" + near, arm_w, 20], ["leg_" + far, arm_w + 4, 20],
	]
	for layer in ["", "_overlay"]:
		for entry in layout:
			var p := part_named(entry[0] + layer, norm["model"])
			var r: Rect2i = p["faces"][face]
			canvas.blend_rect(skin, r, Vector2i(entry[1], entry[2]))
	if scale > 1:
		canvas.resize(canvas.get_width() * scale,
			canvas.get_height() * scale, Image.INTERPOLATE_NEAREST)
	return canvas

static func preview_texture(img: Image, model: String = MODEL_AUTO,
		scale: int = 4, view: String = "front") -> Texture2D:
	var preview := preview_image(img, model, scale, view)
	if preview == null:
		return null
	return ImageTexture.create_from_image(preview)

## 8x8 head front + hat overlay, for tab lists / nameplates.
static func head_icon(img: Image, scale: int = 4) -> Image:
	var norm := normalize_skin(img)
	if not norm["ok"]:
		return null
	var skin: Image = norm["image"]
	var icon := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	icon.blend_rect(skin, part_named("head")["faces"]["front"],
		Vector2i.ZERO)
	icon.blend_rect(skin,
		part_named("head_overlay")["faces"]["front"], Vector2i.ZERO)
	if scale > 1:
		icon.resize(8 * scale, 8 * scale, Image.INTERPOLATE_NEAREST)
	return icon

# ---------------------------------------------------------------------------
# Import (file picker / drag-drop) and persistence
# ---------------------------------------------------------------------------

static func load_png_image(path: String) -> Image:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(path)
	if img != null and not img.is_empty():
		return img
	# load_from_file can miss on some exported/web paths; decode the
	# bytes ourselves before giving up.
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return null
	img = Image.new()
	if img.load_png_from_buffer(bytes) != OK:
		return null
	return img

## {ok, image (normalised 64x64), model, format, errors, warnings,
## path} — image null when not ok.
static func import_skin_png(path: String,
		model: String = MODEL_AUTO) -> Dictionary:
	var img := load_png_image(path)
	if img == null:
		return {"ok": false, "image": null, "model": MODEL_CLASSIC,
			"format": "invalid", "path": path,
			"errors": ["could not read PNG: " + path], "warnings": []}
	var res := normalize_skin(img, model)
	res["path"] = path
	return res

static func import_cape_png(path: String) -> Dictionary:
	var img := load_png_image(path)
	if img == null:
		return {"ok": false, "image": null, "format": "invalid",
			"path": path,
			"errors": ["could not read PNG: " + path], "warnings": []}
	var res := normalize_cape(img)
	res["path"] = path
	return res

## "skin" | "cape" | "unknown" for a decoded image. Square-ish
## multiples of 64 are skins; 2:1 files are legacy skin or cape,
## split by filename hint, then by whether the legacy torso/leg
## fronts are painted (a cape leaves that area transparent).
static func classify_image(img: Image, filename: String = "") -> String:
	if img == null or img.is_empty():
		return "unknown"
	var w := img.get_width()
	var h := img.get_height()
	if w < SKIN_W or w % SKIN_W != 0:
		return "unknown"
	if h == SKIN_H * (w / SKIN_W):
		return "skin"
	if h != LEGACY_H * (w / SKIN_W):
		return "unknown"
	if filename.to_lower().contains("cape"):
		return "cape"
	var probe := _to_rgba(img)
	if w != SKIN_W:
		probe.resize(SKIN_W, LEGACY_H, Image.INTERPOLATE_NEAREST)
	var painted := 0
	var total := 0
	for r in [Rect2i(20, 20, 8, 12), Rect2i(4, 20, 4, 12),
			Rect2i(44, 20, 4, 12)]:
		for y in range(r.position.y, r.position.y + r.size.y):
			for x in range(r.position.x, r.position.x + r.size.x):
				total += 1
				if probe.get_pixel(x, y).a > 0.01:
					painted += 1
	return "skin" if painted > total / 4 else "cape"

## Drag-drop hook: pass Window.files_dropped's PackedStringArray.
## Imports the first skin PNG and first cape PNG found; with
## save=true also persists them to user://skin.png / cape.png.
## {ok (anything imported), skin:{...}|{}, cape:{...}|{},
##  ignored:[paths], messages:[String]}
## main.gd: call this before TexturePacks.import_pack() and only
## fall through to packs when ok is false.
static func handle_dropped_files(files: PackedStringArray,
		save: bool = false) -> Dictionary:
	var res := {"ok": false, "skin": {}, "cape": {},
		"ignored": [], "messages": []}
	for path in files:
		if not path.to_lower().ends_with(".png"):
			res["ignored"].append(path)
			continue
		var img := load_png_image(path)
		var kind := classify_image(img, path.get_file())
		if kind == "skin" and res["skin"].is_empty():
			var got := normalize_skin(img)
			got["path"] = path
			res["skin"] = got
			if got["ok"]:
				res["ok"] = true
				res["messages"].append("Skin imported (%s, %s)"
					% [got["format"], got["model"]])
				if save:
					save_user_skin(got["image"], got["model"])
			else:
				res["messages"].append("Skin rejected: "
					+ "; ".join(got["errors"]))
		elif kind == "cape" and res["cape"].is_empty():
			var got := normalize_cape(img)
			got["path"] = path
			res["cape"] = got
			if got["ok"]:
				res["ok"] = true
				res["messages"].append("Cape imported")
				if save:
					save_user_cape(got["image"])
			else:
				res["messages"].append("Cape rejected: "
					+ "; ".join(got["errors"]))
		else:
			res["ignored"].append(path)
	return res

## Persist normalised skin to user://skin.png (+ skin_model.txt
## sidecar so a forced classic/slim choice survives detection).
static func save_user_skin(img: Image, model: String = MODEL_AUTO,
		path: String = USER_SKIN_PATH) -> Dictionary:
	var norm := normalize_skin(img, model)
	if not norm["ok"]:
		return {"ok": false, "path": path, "model": MODEL_CLASSIC,
			"errors": norm["errors"]}
	var err: Error = norm["image"].save_png(path)
	if err != OK:
		return {"ok": false, "path": path, "model": norm["model"],
			"errors": ["save_png failed: %s" % error_string(err)]}
	var sidecar := FileAccess.open(_model_sidecar(path),
		FileAccess.WRITE)
	if sidecar != null:
		sidecar.store_string(norm["model"])
	return {"ok": true, "path": path, "model": norm["model"],
		"errors": []}

## {ok, image, model, source: "user"|"default", errors}. Falls
## back to the procedural default skin when no file is saved (or
## the saved file no longer validates), so callers always get a
## usable 64x64.
static func load_user_skin(path: String = USER_SKIN_PATH) -> Dictionary:
	if FileAccess.file_exists(path):
		var forced := MODEL_AUTO
		if FileAccess.file_exists(_model_sidecar(path)):
			var text := FileAccess.get_file_as_string(
				_model_sidecar(path)).strip_edges()
			if text == MODEL_CLASSIC or text == MODEL_SLIM:
				forced = text
		var got := import_skin_png(path, forced)
		if got["ok"]:
			got["source"] = "user"
			return got
	return {"ok": true, "image": default_skin(),
		"model": MODEL_CLASSIC, "format": "modern", "path": path,
		"source": "default", "errors": [], "warnings": []}

static func save_user_cape(img: Image,
		path: String = USER_CAPE_PATH) -> Dictionary:
	var norm := normalize_cape(img)
	if not norm["ok"]:
		return {"ok": false, "path": path, "errors": norm["errors"]}
	var err: Error = norm["image"].save_png(path)
	if err != OK:
		return {"ok": false, "path": path,
			"errors": ["save_png failed: %s" % error_string(err)]}
	return {"ok": true, "path": path, "errors": []}

## {ok, image, source: "user"|"default"|"none", errors}. No cape
## saved is a normal state: ok=false, image=null, unless
## use_default asks for the procedural cape instead.
static func load_user_cape(path: String = USER_CAPE_PATH,
		use_default: bool = false) -> Dictionary:
	if FileAccess.file_exists(path):
		var got := import_cape_png(path)
		if got["ok"]:
			got["source"] = "user"
			return got
	if use_default:
		return {"ok": true, "image": default_cape(),
			"format": "cape", "path": path, "source": "default",
			"errors": [], "warnings": []}
	return {"ok": false, "image": null, "format": "invalid",
		"path": path, "source": "none", "errors": [], "warnings": []}

static func _model_sidecar(skin_path: String) -> String:
	return skin_path.get_basename() + "_model.txt"

## PNG byte round-trip for network sync / mod API use.
static func image_to_png_bytes(img: Image) -> PackedByteArray:
	if img == null:
		return PackedByteArray()
	return img.save_png_to_buffer()

static func image_from_png_bytes(bytes: PackedByteArray) -> Image:
	if bytes.is_empty():
		return null
	var img := Image.new()
	if img.load_png_from_buffer(bytes) != OK:
		return null
	return img

# ---------------------------------------------------------------------------
# 3D avatar
# ---------------------------------------------------------------------------

static func make_texture(img: Image) -> Texture2D:
	if img == null:
		return null
	var copy := _to_rgba(img)
	copy.generate_mipmaps()
	return ImageTexture.create_from_image(copy)

static func skin_material(tex: Texture2D,
		overlay: bool = false) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	mat.roughness = 1.0
	mat.metallic = 0.0
	if overlay:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		mat.alpha_scissor_threshold = 0.5
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat

## Ready-to-place avatar: Node3D at the feet, facing -Z, height_m
## tall. Children are pivots main.gd can animate directly:
##   HeadPivot(Head, HeadOverlay)      TorsoPivot(Torso, TorsoOverlay)
##   ArmRPivot(ArmR, ArmROverlay)      ArmLPivot(ArmL, ArmLOverlay)
##   LegRPivot(LegR, LegROverlay)      LegLPivot(LegL, LegLOverlay)
##   CapePivot(Cape)                   [only when cape_img given]
## Arm pivots sit at the shoulders (y=22px), legs at the hips,
## head at the neck; rotation.x swings limbs forward/back.
## CapePivot is pre-tilted so the cape hangs off the back; animate
## its rotation.x (more negative = billows further back).
## Meta: skin_model, height_m. Returns null on an invalid skin.
static func build_avatar(img: Image, cape_img: Image = null,
		model: String = MODEL_AUTO,
		height_m: float = DEFAULT_HEIGHT_M) -> Node3D:
	var norm := normalize_skin(img, model)
	if not norm["ok"]:
		return null
	var skin: Image = norm["image"]
	var chosen: String = norm["model"]
	var tex := make_texture(skin)
	var base_mat := skin_material(tex, false)
	var over_mat := skin_material(tex, true)
	var m_per_px := height_m / PX_PER_HEIGHT
	var root := Node3D.new()
	root.name = "Avatar"
	root.set_meta("skin_model", chosen)
	root.set_meta("height_m", height_m)
	var pivots := {
		"head": "HeadPivot", "torso": "TorsoPivot",
		"arm_r": "ArmRPivot", "arm_l": "ArmLPivot",
		"leg_r": "LegRPivot", "leg_l": "LegLPivot",
	}
	var node_names := {
		"head": "Head", "head_overlay": "HeadOverlay",
		"torso": "Torso", "torso_overlay": "TorsoOverlay",
		"arm_r": "ArmR", "arm_r_overlay": "ArmROverlay",
		"arm_l": "ArmL", "arm_l_overlay": "ArmLOverlay",
		"leg_r": "LegR", "leg_r_overlay": "LegROverlay",
		"leg_l": "LegL", "leg_l_overlay": "LegLOverlay",
	}
	var pivot_nodes := {}
	for p in parts(chosen):
		var base_name: String = p["name"].trim_suffix("_overlay")
		if not pivot_nodes.has(base_name):
			var pivot := Node3D.new()
			pivot.name = pivots[base_name]
			pivot.position = p["pivot_px"] * m_per_px
			root.add_child(pivot)
			pivot_nodes[base_name] = pivot
		var size_px: Vector3 = p["box_px"] \
			+ Vector3.ONE * float(p["inflate_px"]) * 2.0
		var mesh_node := MeshInstance3D.new()
		mesh_node.name = node_names[p["name"]]
		mesh_node.mesh = _box_mesh(size_px * m_per_px, p["faces"],
			Vector2(SKIN_W, SKIN_H))
		mesh_node.position = (p["centre_px"] - p["pivot_px"]) \
			* m_per_px
		mesh_node.material_override = over_mat \
			if p["layer"] == "overlay" else base_mat
		pivot_nodes[base_name].add_child(mesh_node)
	if cape_img != null:
		var cape_norm := normalize_cape(cape_img)
		if cape_norm["ok"]:
			var cp := cape_part()
			var cape_pivot := Node3D.new()
			cape_pivot.name = "CapePivot"
			cape_pivot.position = cp["pivot_px"] * m_per_px
			cape_pivot.rotation.x = -0.10
			var cape_node := MeshInstance3D.new()
			cape_node.name = "Cape"
			cape_node.mesh = _box_mesh(cp["box_px"] * m_per_px,
				cp["faces"], Vector2(CAPE_W, CAPE_H))
			cape_node.position = (cp["centre_px"] - cp["pivot_px"]) \
				* m_per_px
			cape_node.material_override = skin_material(
				make_texture(cape_norm["image"]), true)
			cape_pivot.add_child(cape_node)
			root.add_child(cape_pivot)
	return root

## One box, 6 faces x 2 triangles, UVs from the skin unwrap.
## Corners are TL/TR/BR/BL as seen from outside each face, wound
## (TL,BR,TR)+(TL,BL,BR) so normals point outward (selftest-proven).
static func _box_mesh(size_m: Vector3, faces: Dictionary,
		tex_size: Vector2) -> ArrayMesh:
	var half := size_m * 0.5
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	for face in _FACE_ORDER:
		var r: Rect2i = faces[face]
		var u0 := (float(r.position.x) + UV_EPS_PX) / tex_size.x
		var v0 := (float(r.position.y) + UV_EPS_PX) / tex_size.y
		var u1 := (float(r.position.x + r.size.x) - UV_EPS_PX) \
			/ tex_size.x
		var v1 := (float(r.position.y + r.size.y) - UV_EPS_PX) \
			/ tex_size.y
		var corners := _face_corners(face, half)
		var corner_uvs := [Vector2(u0, v0), Vector2(u1, v0),
			Vector2(u1, v1), Vector2(u0, v1)]
		for idx in [0, 2, 1, 0, 3, 2]: # TL,BR,TR, TL,BL,BR
			verts.append(corners[idx])
			normals.append(_FACE_NORMALS[face])
			uvs.append(corner_uvs[idx])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

static func _face_corners(face: String, h: Vector3) -> Array:
	match face:
		"front": # -Z; texture left = character's right (+X)
			return [Vector3(h.x, h.y, -h.z), Vector3(-h.x, h.y, -h.z),
				Vector3(-h.x, -h.y, -h.z), Vector3(h.x, -h.y, -h.z)]
		"back": # +Z
			return [Vector3(-h.x, h.y, h.z), Vector3(h.x, h.y, h.z),
				Vector3(h.x, -h.y, h.z), Vector3(-h.x, -h.y, h.z)]
		"right": # +X; texture right edge joins the front face
			return [Vector3(h.x, h.y, h.z), Vector3(h.x, h.y, -h.z),
				Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z)]
		"left": # -X; texture left edge joins the front face
			return [Vector3(-h.x, h.y, -h.z), Vector3(-h.x, h.y, h.z),
				Vector3(-h.x, -h.y, h.z), Vector3(-h.x, -h.y, -h.z)]
		"top": # +Y; texture bottom edge joins the front face
			return [Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z),
				Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z)]
		_: # bottom -Y; texture top edge toward the front
			return [Vector3(h.x, -h.y, -h.z),
				Vector3(-h.x, -h.y, -h.z),
				Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z)]

# ---------------------------------------------------------------------------
# Procedural defaults (original art, drawn in code)
# ---------------------------------------------------------------------------

## Default Argutara traveller: pine-green tunic + open jacket
## overlay, dark trousers, boots, brown hair with hat-layer fringe.
static func default_skin() -> Image:
	var img := Image.create(SKIN_W, SKIN_H, false, Image.FORMAT_RGBA8)
	var skin := Color8(196, 144, 104)
	var skin_dark := Color8(168, 118, 82)
	var hair := Color8(74, 48, 30)
	var hair_dark := Color8(56, 36, 22)
	var tunic := Color8(46, 84, 58)
	var tunic_dark := Color8(34, 64, 44)
	var trim := Color8(196, 164, 92)
	var pants := Color8(52, 50, 66)
	var boots := Color8(48, 34, 24)
	var belt := Color8(70, 48, 28)
	for p in parts(MODEL_CLASSIC):
		var base := skin
		match p["name"]:
			"torso", "arm_r", "arm_l":
				base = tunic
			"leg_r", "leg_l":
				base = pants
			"head_overlay", "torso_overlay", "arm_r_overlay", \
					"arm_l_overlay", "leg_r_overlay", "leg_l_overlay":
				continue # painted selectively below
		for face in p["faces"]:
			_fill(img, p["faces"][face], base)
	# Head: hair cap on top/back/sides, fringe row on the front.
	var head: Dictionary = part_named("head")["faces"]
	_fill(img, head["top"], hair)
	_fill(img, _sub(head["back"], 0, 0, 8, 6), hair)
	for side in ["right", "left"]:
		_fill(img, _sub(head[side], 0, 0, 8, 5), hair)
		_fill(img, _sub(head[side], 0, 5, 8, 1), hair_dark)
	_fill(img, _sub(head["front"], 0, 0, 8, 2), hair)
	_fill(img, _sub(head["front"], 0, 2, 1, 3), hair)
	_fill(img, _sub(head["front"], 7, 2, 1, 3), hair)
	_fill(img, _sub(head["bottom"], 0, 0, 8, 8), skin_dark)
	# Face: brows, eyes (white + iris), nose shading, mouth.
	var f: Rect2i = head["front"]
	_fill(img, _sub(f, 1, 3, 2, 1), hair_dark)
	_fill(img, _sub(f, 5, 3, 2, 1), hair_dark)
	_fill(img, _sub(f, 1, 4, 1, 1), Color8(240, 240, 235))
	_fill(img, _sub(f, 2, 4, 1, 1), Color8(52, 84, 120))
	_fill(img, _sub(f, 5, 4, 1, 1), Color8(52, 84, 120))
	_fill(img, _sub(f, 6, 4, 1, 1), Color8(240, 240, 235))
	_fill(img, _sub(f, 3, 5, 2, 1), skin_dark)
	_fill(img, _sub(f, 3, 6, 2, 1), Color8(140, 84, 70))
	# Hat overlay: hair volume with a jagged lower edge.
	var hat: Dictionary = part_named("head_overlay")["faces"]
	_fill(img, hat["top"], hair)
	_fill(img, _sub(hat["back"], 0, 0, 8, 7), hair)
	for side in ["right", "left"]:
		_fill(img, _sub(hat[side], 0, 0, 8, 4), hair)
	_fill(img, _sub(hat["front"], 0, 0, 8, 2), hair)
	_fill(img, _sub(hat["front"], 1, 2, 6, 1), hair_dark)
	# Torso front: collar V, trim stripe, belt + buckle.
	var tf: Rect2i = part_named("torso")["faces"]["front"]
	_fill(img, _sub(tf, 3, 0, 2, 1), skin)
	_fill(img, _sub(tf, 3, 1, 2, 1), tunic_dark)
	_fill(img, _sub(tf, 0, 9, 8, 1), trim)
	_fill(img, _sub(tf, 0, 10, 8, 2), belt)
	_fill(img, _sub(tf, 3, 10, 2, 2), trim)
	var tb: Rect2i = part_named("torso")["faces"]["back"]
	_fill(img, _sub(tb, 0, 9, 8, 1), trim)
	_fill(img, _sub(tb, 0, 10, 8, 2), belt)
	# Jacket overlay: open at the front, hem + cuffs trimmed.
	var jacket: Dictionary = part_named("torso_overlay")["faces"]
	for face in ["back", "right", "left", "top"]:
		_fill(img, jacket[face], tunic_dark)
	_fill(img, _sub(jacket["front"], 0, 0, 2, 12), tunic_dark)
	_fill(img, _sub(jacket["front"], 6, 0, 2, 12), tunic_dark)
	_fill(img, _sub(jacket["front"], 0, 11, 8, 1), tunic_dark)
	_fill(img, _sub(jacket["back"], 0, 11, 8, 1), trim)
	# Arms: sleeves to the elbow, bare forearms/hands, cuff overlay.
	for arm in ["arm_r", "arm_l"]:
		for face in part_named(arm)["faces"]:
			var r: Rect2i = part_named(arm)["faces"][face]
			if face == "bottom":
				_fill(img, r, skin_dark)
			elif face != "top":
				_fill(img, _sub(r, 0, 6, r.size.x, 6), skin)
		for face in part_named(arm + "_overlay")["faces"]:
			var r: Rect2i = part_named(arm + "_overlay")["faces"][face]
			if face != "top" and face != "bottom":
				_fill(img, _sub(r, 0, 5, r.size.x, 2), tunic_dark)
				_fill(img, _sub(r, 0, 7, r.size.x, 1), trim)
	# Legs: trousers into boots; overlay adds a boot cuff.
	for leg in ["leg_r", "leg_l"]:
		for face in part_named(leg)["faces"]:
			var r: Rect2i = part_named(leg)["faces"][face]
			if face == "bottom":
				_fill(img, r, boots)
			elif face != "top":
				_fill(img, _sub(r, 0, 9, r.size.x, 3), boots)
		for face in part_named(leg + "_overlay")["faces"]:
			var r: Rect2i = part_named(leg + "_overlay")["faces"][face]
			if face != "top" and face != "bottom":
				_fill(img, _sub(r, 0, 8, r.size.x, 1), belt)
	return img

## Default cape: deep pine field, brass border, pine emblem.
static func default_cape() -> Image:
	var img := Image.create(CAPE_W, CAPE_H, false, Image.FORMAT_RGBA8)
	var field := Color8(30, 58, 42)
	var inner := Color8(22, 42, 32)
	var brass := Color8(196, 164, 92)
	var faces: Dictionary = cape_part()["faces"]
	for face in faces:
		_fill(img, faces[face], inner if face == "front" else field)
	var outer: Rect2i = faces["back"]
	_fill(img, _sub(outer, 0, 0, 10, 1), brass)
	_fill(img, _sub(outer, 0, 15, 10, 1), brass)
	_fill(img, _sub(outer, 0, 0, 1, 16), brass)
	_fill(img, _sub(outer, 9, 0, 1, 16), brass)
	# Pine: widening tiers + trunk, centred on the outer face.
	var tiers := [[4, 3, 2], [3, 5, 4], [2, 7, 6], [2, 9, 6]]
	for t in tiers:
		_fill(img, _sub(outer, t[0], t[1], t[2], 2),
			Color8(74, 140, 92))
	_fill(img, _sub(outer, 4, 11, 2, 3), Color8(90, 62, 38))
	return img

static func _fill(img: Image, rect: Rect2i, color: Color) -> void:
	img.fill_rect(rect, color)

static func _sub(rect: Rect2i, x: int, y: int, w: int,
		h: int) -> Rect2i:
	return Rect2i(rect.position.x + x, rect.position.y + y, w, h)

# ---------------------------------------------------------------------------
# Selftest (headless; synthetic skins only, temp files cleaned up)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	# --- parts / UV data -------------------------------------------
	var classic := parts(MODEL_CLASSIC)
	var slim_parts := parts(MODEL_SLIM)
	if classic.size() != 12 or slim_parts.size() != 12:
		failures.append("skins: expected 12 parts, got %d/%d"
			% [classic.size(), slim_parts.size()])
	for p in classic + slim_parts:
		for face in p["faces"]:
			var r: Rect2i = p["faces"][face]
			if r.position.x < 0 or r.position.y < 0 \
					or r.position.x + r.size.x > SKIN_W \
					or r.position.y + r.size.y > SKIN_H:
				failures.append("skins: %s %s rect %s out of bounds"
					% [p["name"], face, r])
	var exact := {
		"head": Rect2i(8, 8, 8, 8),
		"head_overlay": Rect2i(40, 8, 8, 8),
		"torso": Rect2i(20, 20, 8, 12),
		"torso_overlay": Rect2i(20, 36, 8, 12),
		"arm_r": Rect2i(44, 20, 4, 12),
		"arm_l": Rect2i(36, 52, 4, 12),
		"leg_r": Rect2i(4, 20, 4, 12),
		"leg_l": Rect2i(20, 52, 4, 12),
	}
	for name in exact:
		if part_named(name)["faces"]["front"] != exact[name]:
			failures.append("skins: %s front rect %s != %s"
				% [name, part_named(name)["faces"]["front"],
				exact[name]])
	if part_named("arm_r", MODEL_SLIM)["faces"]["front"] \
			!= Rect2i(44, 20, 3, 12):
		failures.append("skins: slim arm_r front rect wrong")
	var cp := cape_part()
	if cp["faces"]["front"] != Rect2i(1, 1, 10, 16) \
			or cp["faces"]["back"] != Rect2i(12, 1, 10, 16):
		failures.append("skins: cape face rects wrong: %s"
			% [cp["faces"]])
	# --- synthetic classic skin ------------------------------------
	var synth := _synthetic_classic()
	var v := validate_skin(synth)
	if not v["ok"] or v["format"] != "modern" \
			or v["model"] != MODEL_CLASSIC:
		failures.append("skins: synthetic classic invalid: %s" % [v])
	var preview := preview_image(synth)
	if preview == null or preview.get_size() != Vector2i(16, 32):
		failures.append("skins: classic preview size wrong")
	else:
		# Overlay (50% red) blended over head base colour.
		var head_px := preview.get_pixel(8, 4)
		if head_px.a < 0.99 or head_px.r < 0.6:
			failures.append("skins: preview overlay blend wrong: %s"
				% head_px)
		if not _near(preview.get_pixel(1, 10), Color8(200, 40, 40)):
			failures.append("skins: preview arm_r not viewer-left")
		if not _near(preview.get_pixel(14, 10), Color8(40, 40, 200)):
			failures.append("skins: preview arm_l not viewer-right")
		if not _near(preview.get_pixel(8, 12), Color8(40, 200, 40)):
			failures.append("skins: preview torso wrong")
		if not _near(preview.get_pixel(5, 25), Color8(200, 200, 40)):
			failures.append("skins: preview leg_r wrong")
		if not _near(preview.get_pixel(10, 25), Color8(40, 200, 200)):
			failures.append("skins: preview leg_l wrong")
		if preview.get_pixel(0, 0).a > 0.0:
			failures.append("skins: preview corner not transparent")
	var back := preview_image(synth, MODEL_AUTO, 1, "back")
	if back == null or not _near(back.get_pixel(1, 10),
			Color8(40, 40, 200)):
		failures.append("skins: back preview arm_l not viewer-left")
	# --- slim detection + override ---------------------------------
	var slim_img := _synthetic_classic()
	for z in [Rect2i(54, 20, 2, 12), Rect2i(50, 16, 2, 4),
			Rect2i(54, 36, 2, 12), Rect2i(50, 32, 2, 4),
			Rect2i(46, 52, 2, 12), Rect2i(42, 48, 2, 4),
			Rect2i(62, 52, 2, 12), Rect2i(58, 48, 2, 4)]:
		slim_img.fill_rect(z, Color(0, 0, 0, 0))
	if detect_model(slim_img) != MODEL_SLIM:
		failures.append("skins: slim skin not detected")
	var slim_preview := preview_image(slim_img)
	if slim_preview == null \
			or slim_preview.get_size() != Vector2i(14, 32):
		failures.append("skins: slim preview size wrong")
	if normalize_skin(slim_img, MODEL_CLASSIC)["model"] \
			!= MODEL_CLASSIC:
		failures.append("skins: model override ignored")
	# --- legacy conversion -----------------------------------------
	var legacy := Image.create(SKIN_W, LEGACY_H, false,
		Image.FORMAT_RGBA8)
	for name in ["head", "head_overlay", "torso", "arm_r", "leg_r"]:
		for face in part_named(name)["faces"]:
			legacy.fill_rect(part_named(name)["faces"][face],
				Color8(120, 120, 120))
	var leg_r_front: Rect2i = part_named("leg_r")["faces"]["front"]
	legacy.set_pixel(leg_r_front.position.x, leg_r_front.position.y,
		Color8(255, 255, 255))
	legacy.set_pixel(leg_r_front.position.x + 3,
		leg_r_front.position.y + 11, Color8(0, 0, 0))
	var lv := validate_skin(legacy)
	if not lv["ok"] or lv["format"] != "legacy":
		failures.append("skins: legacy skin invalid: %s" % [lv])
	var converted := convert_legacy(legacy)
	var leg_l_front: Rect2i = part_named("leg_l")["faces"]["front"]
	if converted.get_size() != Vector2i(64, 64) \
			or not _near(converted.get_pixel(
				leg_l_front.position.x + 3, leg_l_front.position.y),
				Color8(255, 255, 255)) \
			or not _near(converted.get_pixel(leg_l_front.position.x,
				leg_l_front.position.y + 11), Color8(0, 0, 0)):
		failures.append("skins: legacy left leg not mirrored")
	if converted.get_pixel(24, 40).a > 0.0:
		failures.append("skins: legacy torso overlay not empty")
	# --- validation rejects + HD + alpha forcing -------------------
	if validate_skin(null)["ok"] \
			or validate_skin(Image.create(32, 32, false,
				Image.FORMAT_RGBA8))["ok"] \
			or validate_skin(Image.create(64, 48, false,
				Image.FORMAT_RGBA8))["ok"]:
		failures.append("skins: invalid sizes accepted")
	if validate_cape(synth)["ok"] \
			or not validate_cape(default_cape())["ok"]:
		failures.append("skins: cape validation wrong")
	var hd := _synthetic_classic()
	hd.resize(128, 128, Image.INTERPOLATE_NEAREST)
	var hd_norm := normalize_skin(hd)
	if not hd_norm["ok"] or hd_norm["image"].get_size() \
			!= Vector2i(64, 64):
		failures.append("skins: HD skin not normalised")
	var holey := _synthetic_classic()
	holey.set_pixel(24, 26, Color(1, 0, 0, 0))
	var holey_norm := normalize_skin(holey)
	if not holey_norm["ok"] \
			or holey_norm["image"].get_pixel(24, 26).a < 0.99 \
			or holey_norm["warnings"].is_empty():
		failures.append("skins: base alpha not forced/warned")
	# --- defaults ----------------------------------------------------
	var def := default_skin()
	var dv := validate_skin(def)
	if not dv["ok"] or dv["model"] != MODEL_CLASSIC:
		failures.append("skins: default skin invalid: %s" % [dv])
	var def_preview := preview_image(def, MODEL_AUTO, 4)
	if def_preview == null \
			or def_preview.get_size() != Vector2i(64, 128) \
			or def_preview.get_pixel(32, 60).a < 0.99:
		failures.append("skins: default preview wrong")
	var icon := head_icon(def, 4)
	if icon == null or icon.get_size() != Vector2i(32, 32):
		failures.append("skins: head icon wrong")
	# --- avatar build ------------------------------------------------
	var avatar := build_avatar(synth, default_cape())
	if avatar == null:
		failures.append("skins: avatar build failed")
	else:
		for path in ["HeadPivot/Head", "HeadPivot/HeadOverlay",
				"TorsoPivot/Torso", "ArmRPivot/ArmR",
				"ArmLPivot/ArmL", "LegRPivot/LegR",
				"LegLPivot/LegL", "CapePivot/Cape"]:
			if avatar.get_node_or_null(path) == null:
				failures.append("skins: avatar missing " + path)
		var head_mesh: MeshInstance3D = avatar.get_node(
			"HeadPivot/Head")
		var arrays := head_mesh.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		if verts.size() != 36:
			failures.append("skins: head mesh %d verts != 36"
				% verts.size())
		else:
			for i in _FACE_ORDER.size():
				var want: Vector3 = _FACE_NORMALS[_FACE_ORDER[i]]
				if normals[i * 6].dot(want) < 0.99:
					failures.append(
						"skins: %s face normal not outward"
						% _FACE_ORDER[i])
				# Winding must agree with the stored normal.
				var e1 := verts[i * 6 + 1] - verts[i * 6]
				var e2 := verts[i * 6 + 2] - verts[i * 6]
				if e1.cross(e2).dot(want) <= 0.0:
					failures.append(
						"skins: %s face wound inward"
						% _FACE_ORDER[i])
		var arm_pivot: Node3D = avatar.get_node("ArmRPivot")
		if absf(arm_pivot.position.y - 22.0 / 32.0 * 1.8) > 0.001:
			failures.append("skins: arm pivot height wrong")
		avatar.free()
	var slim_avatar := build_avatar(slim_img)
	if slim_avatar == null \
			or slim_avatar.get_meta("skin_model") != MODEL_SLIM:
		failures.append("skins: slim avatar model wrong")
	else:
		slim_avatar.free()
	if build_avatar(Image.create(32, 32, false,
			Image.FORMAT_RGBA8)) != null:
		failures.append("skins: avatar built from invalid skin")
	# --- save/load/import round-trip (temp paths) ------------------
	var skin_path := "user://skins_selftest_skin.png"
	var cape_path := "user://skins_selftest_cape.png"
	var saved := save_user_skin(synth, MODEL_SLIM, skin_path)
	var loaded := load_user_skin(skin_path)
	if not saved["ok"] or not loaded["ok"] \
			or loaded["source"] != "user" \
			or loaded["model"] != MODEL_SLIM \
			or loaded["image"].get_size() != Vector2i(64, 64):
		failures.append("skins: save/load skin round-trip failed")
	if not save_user_cape(default_cape(), cape_path)["ok"] \
			or not load_user_cape(cape_path)["ok"]:
		failures.append("skins: save/load cape round-trip failed")
	var dropped := handle_dropped_files(
		PackedStringArray([skin_path, cape_path, "user://nope.zip"]))
	if not dropped["ok"] or dropped["skin"].is_empty() \
			or dropped["cape"].is_empty() \
			or dropped["ignored"].size() != 1:
		failures.append("skins: dropped-files handling wrong: %s"
			% [dropped["messages"]])
	var bytes := image_to_png_bytes(synth)
	var round := image_from_png_bytes(bytes)
	if round == null or round.get_size() != Vector2i(64, 64) \
			or classify_image(round, "x.png") != "skin" \
			or classify_image(default_cape(), "x.png") != "cape" \
			or classify_image(legacy, "x.png") != "skin":
		failures.append("skins: PNG bytes/classify round-trip failed")
	for p in [skin_path, cape_path, _model_sidecar(skin_path)]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	if load_user_skin(skin_path)["source"] != "default":
		failures.append("skins: missing user skin not defaulted")
	return failures

static func _synthetic_classic() -> Image:
	var img := Image.create(SKIN_W, SKIN_H, false, Image.FORMAT_RGBA8)
	var colors := {
		"head": Color8(220, 180, 140), "torso": Color8(40, 200, 40),
		"arm_r": Color8(200, 40, 40), "arm_l": Color8(40, 40, 200),
		"leg_r": Color8(200, 200, 40), "leg_l": Color8(40, 200, 200),
	}
	for name in colors:
		for face in part_named(name)["faces"]:
			img.fill_rect(part_named(name)["faces"][face], colors[name])
	img.fill_rect(part_named("head_overlay")["faces"]["front"],
		Color(1, 0, 0, 0.5))
	return img

static func _near(a: Color, b: Color) -> bool:
	return absf(a.r - b.r) < 0.02 and absf(a.g - b.g) < 0.02 \
		and absf(a.b - b.b) < 0.02 and a.a > 0.99
