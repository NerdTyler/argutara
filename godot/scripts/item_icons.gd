class_name ItemIcons
extends RefCounted
## Original procedural sprites for non-block items (Tyler, 2026-12-18:
## "eggs don't look like eggs"). Before this, item_icon() mapped every
## non-block item to a representative BLOCK tile by name heuristic, so
## an egg rendered as planks, an apple as leaves, tools as log bark.
## These 16x16 pixel sprites (dark outline, transparent corners, drawn
## in code like the HUD hearts) are upscaled 2x to the 32px tile size
## and used everywhere an item shows: inventory, JEI panel, hotbar,
## chest/trade/craft slots (all via main.gd item_icon) and dropped
## items in the world (billboard quad via make_drop_node). Block items
## keep their real block texture. No third-party art.

const OUTLINE := Color8(32, 24, 20)

# Item ids mirror main.gd ITEM_* constants.
const EGG := 265
const ALL_IDS := [
	100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 351, 352,
	350, 400, 420, 421, 422, 423, 424, 425, 426, 427, 428, 429, 430, 401, 402, 403, 404, 405, 406, 407, 408, 409, 410,
	260, 262, 264, 265, 268, 269, 270, 271, 272, 274,
	300, 301, 302, 310, 365, 366,
]

static var _cache: Dictionary = {}

static func has_icon(item: int) -> bool:
	return not _spec(item).is_empty()

static func icon(item: int) -> Texture2D:
	if _cache.has(item):
		return _cache[item]
	var img := icon_image(item)
	if img == null:
		return null
	var tex := ImageTexture.create_from_image(img)
	_cache[item] = tex
	return tex

static func icon_image(item: int) -> Image:
	var spec := _spec(item)
	if spec.is_empty():
		return null
	var rows: Array = spec[0]
	var palette: Dictionary = spec[1]
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in rows.size():
		var row: String = rows[y]
		for x in mini(row.length(), 16):
			var ch := row[x]
			if palette.has(ch):
				var c: Color = palette[ch]
				# 2x nearest upscale to the 32px block-tile size.
				img.set_pixel(x * 2, y * 2, c)
				img.set_pixel(x * 2 + 1, y * 2, c)
				img.set_pixel(x * 2, y * 2 + 1, c)
				img.set_pixel(x * 2 + 1, y * 2 + 1, c)
	return img

# Dropped item in the world: flat billboarded sprite, alpha-scissored,
# unshaded so it reads in shade. Returns null for block items, which
# keep the mini-cube with real per-face block textures.
static func make_drop_node(item: int) -> MeshInstance3D:
	var tex := icon(item)
	if tex == null:
		return null
	var node := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(0.44, 0.44)
	node.mesh = quad
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	mat.alpha_scissor_threshold = 0.5
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	node.material_override = mat
	return node

static func selftest() -> Array:
	var failures: Array = []
	for item in ALL_IDS:
		var img := icon_image(item)
		if img == null:
			failures.append("item icon %d missing" % item)
			continue
		if img.get_width() != 32 or img.get_height() != 32:
			failures.append("item icon %d wrong size" % item)
		# Transparent corners: a sprite, never a full block tile.
		for corner in [Vector2i(0, 0), Vector2i(31, 0), Vector2i(0, 31), Vector2i(31, 31)]:
			if img.get_pixel(corner.x, corner.y).a > 0.0:
				failures.append("item icon %d opaque corner %s" % [item, corner])
		var opaque := 0
		for y in 32:
			for x in 32:
				if img.get_pixel(x, y).a > 0.0:
					opaque += 1
		if opaque < 80 or opaque > 800:
			failures.append("item icon %d opaque px %d out of range" % [item, opaque])
	# Egg specifically: oval (narrower at top than middle), cream shell,
	# brown speckles present.
	var egg := icon_image(EGG)
	if egg != null:
		var top_w := 0
		var mid_w := 0
		var speckles := 0
		for x in 32:
			if egg.get_pixel(x, 5).a > 0.0:
				top_w += 1
			if egg.get_pixel(x, 17).a > 0.0:
				mid_w += 1
		for y in 32:
			for x in 32:
				var c := egg.get_pixel(x, y)
				if c.a > 0.0 and c.r > 0.45 and c.r < 0.75 and c.g < 0.5 and c.b < 0.35:
					speckles += 1
		if top_w == 0 or top_w >= mid_w:
			failures.append("egg icon not oval: top %d mid %d" % [top_w, mid_w])
		if speckles < 8:
			failures.append("egg icon speckles missing: %d" % speckles)
		var center := egg.get_pixel(16, 17)
		if center.r < 0.8 or center.g < 0.7:
			failures.append("egg icon center not cream: %s" % center)
	if icon(7) != null: # planks block keeps its block tile
		failures.append("block item 7 wrongly has a sprite icon")
	if icon(1000 + EGG) != null or icon(1210) != null:
		failures.append("1000+ block encoding wrongly has a sprite icon")
	return failures

# NOTE on id encoding: variant/dyed/stone-family BLOCKS travel as
# 1000 + block_id, while plain ids are base blocks or non-block items
# Seeds/produce/hoe/raw-gold/starglass moved out of the
# variant/dyed ranges 2026-12-19 (plants showed as concrete).
# Sprites key on the PLAIN id only.

static func _pal(light: Color, mid: Color, dark: Color, accent: Color) -> Dictionary:
	return {"X": OUTLINE, "H": light.lightened(0.35), "L": light,
		"M": mid, "D": dark, "S": accent}

static func _spec(item: int) -> Array:
	match item:
		265: # Egg: oval, cream, speckled.
			return [EGG_ROWS, {"X": OUTLINE, "H": Color8(255, 252, 240),
				"L": Color8(246, 232, 200), "M": Color8(226, 205, 164),
				"D": Color8(198, 172, 128), "S": Color8(166, 124, 78)}]
		105: # Apple
			return [APPLE_ROWS, {"X": OUTLINE, "H": Color8(255, 150, 140),
				"R": Color8(205, 32, 38), "D": Color8(140, 18, 28),
				"A": Color8(110, 72, 38), "G": Color8(74, 160, 62),
				"g": Color8(46, 112, 44)}]
		366: # Snowball
			return [COIN_ROWS, _pal(Color8(255, 255, 255), Color8(232, 240, 248),
				Color8(196, 212, 228), Color8(255, 255, 255))]
		365: # Sapling: sprout with two leaves.
			return [SAPLING_ROWS, {"X": OUTLINE, "H": Color8(150, 220, 110),
				"L": Color8(96, 180, 74), "M": Color8(62, 138, 52),
				"D": Color8(40, 100, 38), "A": Color8(120, 84, 48)}]
		100: # Stick
			return [STICK_ROWS, _pal(Color8(186, 142, 92), Color8(146, 104, 62),
				Color8(104, 72, 42), Color8(84, 56, 32))]
		101: # Wooden pickaxe
			return [PICK_ROWS, _tool_pal(Color8(196, 152, 96), Color8(160, 116, 66), Color8(118, 82, 46))]
		104: # Stone pickaxe
			return [PICK_ROWS, _tool_pal(Color8(168, 170, 176), Color8(128, 130, 138), Color8(88, 90, 100))]
		102: # Wooden axe
			return [AXE_ROWS, _tool_pal(Color8(196, 152, 96), Color8(160, 116, 66), Color8(118, 82, 46))]
		103: # Wooden sword
			return [SWORD_ROWS, _tool_pal(Color8(214, 176, 116), Color8(182, 140, 84), Color8(136, 100, 58))]
		350: # Wooden hoe
			return [HOE_ROWS, _tool_pal(Color8(196, 152, 96), Color8(160, 116, 66), Color8(118, 82, 46))]
		106: # Raw meat
			return [STEAK_ROWS, _meat_pal(Color8(214, 92, 96), Color8(178, 52, 60), Color8(128, 34, 44))]
		262: # Cooked meat
			return [STEAK_ROWS, _meat_pal(Color8(186, 118, 70), Color8(146, 84, 46), Color8(102, 56, 30))]
		268: # Raw pork
			return [STEAK_ROWS, _meat_pal(Color8(240, 156, 158), Color8(222, 112, 120), Color8(176, 76, 88))]
		269: # Raw mutton
			return [STEAK_ROWS, _meat_pal(Color8(196, 84, 92), Color8(156, 46, 58), Color8(110, 30, 42))]
		271: # Raw beef
			return [STEAK_ROWS, _meat_pal(Color8(202, 70, 66), Color8(162, 38, 42), Color8(112, 24, 34))]
		270: # Raw chicken: drumstick
			return [DRUMSTICK_ROWS, {"X": OUTLINE, "H": Color8(255, 214, 196),
				"L": Color8(244, 178, 158), "M": Color8(224, 140, 124),
				"D": Color8(186, 102, 92), "B": Color8(246, 240, 226)}]
		260: # Rye bread
			return [BREAD_ROWS, _pal(Color8(222, 170, 102), Color8(192, 132, 70),
				Color8(148, 96, 48), Color8(240, 206, 150))]
		264: # Berry pie
			return [PIE_ROWS, {"X": OUTLINE, "H": Color8(238, 190, 122),
				"L": Color8(214, 156, 88), "M": Color8(178, 120, 64),
				"D": Color8(132, 86, 44), "S": Color8(96, 44, 110)}]
		107: # Cinder coal
			return [CHUNK_ROWS, _pal(Color8(96, 96, 104), Color8(52, 52, 60),
				Color8(26, 26, 32), Color8(140, 140, 150))]
		108: # Raw verdigris copper
			return [CHUNK_ROWS, _pal(Color8(110, 196, 170), Color8(64, 150, 128),
				Color8(40, 104, 92), Color8(216, 140, 92))]
		109: # Raw graveiron
			return [CHUNK_ROWS, _pal(Color8(206, 186, 176), Color8(166, 144, 134),
				Color8(118, 100, 94), Color8(230, 214, 200))]
		351: # Raw sunblood gold
			return [CHUNK_ROWS, _pal(Color8(250, 214, 96), Color8(232, 176, 52),
				Color8(184, 128, 30), Color8(255, 240, 170))]
		352: # Starglass shard
			return [SHARD_ROWS, _pal(Color8(170, 236, 246), Color8(96, 196, 224),
				Color8(52, 132, 176), Color8(240, 255, 255))]
		272: # Feather
			return [FEATHER_ROWS, _pal(Color8(250, 248, 242), Color8(226, 222, 210),
				Color8(186, 180, 166), Color8(150, 142, 128))]
		274: # Bone
			return [BONE_ROWS, _pal(Color8(250, 246, 232), Color8(232, 224, 200),
				Color8(196, 184, 154), Color8(160, 148, 118))]
		300: # Verdigris copper ingot
			return [INGOT_ROWS, _pal(Color8(128, 208, 182), Color8(76, 162, 140),
				Color8(48, 116, 102), Color8(220, 150, 100))]
		301: # Graveiron ingot
			return [INGOT_ROWS, _pal(Color8(222, 226, 234), Color8(172, 178, 190),
				Color8(120, 126, 142), Color8(255, 255, 255))]
		302: # Sunblood gold ingot
			return [INGOT_ROWS, _pal(Color8(252, 220, 110), Color8(238, 186, 58),
				Color8(190, 136, 32), Color8(255, 246, 190))]
		310: # Coin
			return [COIN_ROWS, _pal(Color8(252, 224, 120), Color8(240, 192, 66),
				Color8(196, 144, 36), Color8(255, 248, 200))]
	if item >= 420 and item <= 430: # Produce, tinted per crop species.
		var ptints := [
			Color8(226, 190, 96), Color8(232, 128, 62), Color8(176, 132, 84),
			Color8(120, 190, 96), Color8(150, 84, 170), Color8(168, 196, 150),
			Color8(206, 176, 128), Color8(168, 196, 232), Color8(96, 64, 130),
			Color8(196, 84, 140), Color8(240, 110, 52),
		]
		var pt: Color = ptints[item - 420]
		return [APPLE_ROWS, {"X": OUTLINE, "H": pt.lightened(0.4), "L": pt,
			"M": pt.darkened(0.18), "D": pt.darkened(0.38),
			"S": Color8(84, 64, 40)}]
	if item >= 400 and item <= 410: # Seeds, tinted per crop species.
		var tints := [
			Color8(226, 190, 96), Color8(232, 128, 62), Color8(176, 132, 84),
			Color8(120, 190, 96), Color8(150, 84, 170), Color8(168, 196, 150),
			Color8(206, 176, 128), Color8(168, 196, 232), Color8(96, 64, 130),
			Color8(196, 84, 140), Color8(240, 110, 52),
		]
		var t: Color = tints[item - 400]
		return [SEEDS_ROWS, {"X": OUTLINE, "H": t.lightened(0.4), "L": t,
			"M": t.darkened(0.18), "D": t.darkened(0.38), "S": Color8(84, 64, 40)}]
	return []

static func _tool_pal(light: Color, mid: Color, dark: Color) -> Dictionary:
	# Head/blade in light/mid/dark, handle in browns (A/a).
	return {"X": OUTLINE, "H": light.lightened(0.3), "L": light, "M": mid,
		"D": dark, "A": Color8(150, 108, 64), "a": Color8(106, 74, 42)}

static func _meat_pal(light: Color, mid: Color, dark: Color) -> Dictionary:
	return {"X": OUTLINE, "H": light.lightened(0.3), "L": light, "M": mid,
		"D": dark, "F": Color8(246, 226, 206)}

const EGG_ROWS := [
	"                ",
	"      XXXX      ",
	"    XXHHHHXX    ",
	"   XHHLLLLLLX   ",
	"   XHLLLLLLMX   ",
	"  XHLLLSLLLMMX  ",
	"  XLLLLLLLLMMX  ",
	"  XLLLSLLLLMMX  ",
	"  XLLLLLLLSMMX  ",
	"  XLLLLLLLLMMX  ",
	"  XSLLLLSLLMMX  ",
	"  XLLLLLLLLDMX  ",
	"   XLLLSLLDMX   ",
	"   XXLLLDDDXX   ",
	"     XXXXXX     ",
	"                ",
]

const APPLE_ROWS := [
	"                ",
	"        AA      ",
	"       AAXXXX   ",
	"      AXGGGGGX  ",
	"      A XGGggX  ",
	"    XXX XXXXX   ",
	"   XHHXXRRRXX   ",
	"  XHHRRRRRRRRX  ",
	"  XHRRRRRRRRDX  ",
	"  XRRRRRRRRDDX  ",
	"  XRRRRRRRRDDX  ",
	"  XRRRRRRRDDDX  ",
	"   XRRRRRRDDX   ",
	"   XXRRRRDDXX   ",
	"     XXXXXX     ",
	"                ",
]

const STICK_ROWS := [
	"                ",
	"                ",
	"           XXX  ",
	"          XLLLX ",
	"         XLLLMX ",
	"        XLLLMX  ",
	"       XLLSMX   ",
	"      XLLLMX    ",
	"     XLLLMX     ",
	"    XLLLMX      ",
	"   XLLLMX       ",
	"  XLLLMX        ",
	"  XLLMX         ",
	"  XXXX          ",
	"                ",
	"                ",
]

const PICK_ROWS := [
	"                ",
	"     XXXXXX     ",
	"   XXHHHHHHXX   ",
	"  XHHMMMMMMDDX  ",
	" XHMMX XAAX DDX ",
	" XMMX   XAAXDDX ",
	" XX      XAAX   ",
	"          XAAX  ",
	"         XAAaX  ",
	"        XAAaX   ",
	"       XAAaX    ",
	"      XAAaX     ",
	"     XAAaX      ",
	"    XAAaX       ",
	"    XXXX        ",
	"                ",
]

const AXE_ROWS := [
	"                ",
	"       XXXXXX   ",
	"      XHHMMMMX  ",
	"     XHMMMMMMDX ",
	"     XMMMMMMMDX ",
	"    XAAXMMMMDX  ",
	"   XAAaXMMDX    ",
	"  XAAaX XDX     ",
	" XAAaX          ",
	" XAAaX          ",
	"XAAaX           ",
	"XAAaX           ",
	" XAAaX          ",
	"  XXXX          ",
	"                ",
	"                ",
]

const SWORD_ROWS := [
	"             XX ",
	"            XHHX",
	"           XHHMX",
	"          XHMMX ",
	"         XHMMX  ",
	"        XHMMX   ",
	"       XHMMX    ",
	"      XHMMX     ",
	"  X  XHMMX      ",
	"   XXXMMX       ",
	"  XAAAXXX       ",
	" XAAaX          ",
	"XAAaX           ",
	" XXXX           ",
	"                ",
	"                ",
]

const HOE_ROWS := [
	"                ",
	"      XXXXXXX   ",
	"     XHHMMMMDX  ",
	"     XMMX  XDX  ",
	"    XAAX   XX   ",
	"   XAAaX        ",
	"  XAAaX         ",
	" XAAaX          ",
	" XAAaX          ",
	"XAAaX           ",
	"XAAaX           ",
	" XAAaX          ",
	" XAAaX          ",
	"  XXXX          ",
	"                ",
	"                ",
]

const STEAK_ROWS := [
	"                ",
	"                ",
	"                ",
	"    XXXXXXXX    ",
	"  XXLLLLLLLLXX  ",
	" XHLMMMFFMMMDX  ",
	" XLMMFFFFMMMMDX ",
	" XMMFFMMMMFMMDX ",
	" XMMMMMMFFMMDDX ",
	" XLMMMMMMMMMDDX ",
	"  XDDDDDDDDDDX  ",
	"  XXDDDDDDDDXX  ",
	"    XXXXXXXX    ",
	"                ",
	"                ",
	"                ",
]

const DRUMSTICK_ROWS := [
	"                ",
	"        XXXXX   ",
	"      XXHHHHHXX ",
	"     XHHLLLLLMDX",
	"    XHLLLLLLMMDX",
	"    XLLLLLLMMDX ",
	"    XLLLLMMMDX  ",
	"     XLLMMMDX   ",
	"      XXMDX     ",
	"     XBBX       ",
	"    XBBX        ",
	"   XBBX         ",
	"  XXBBXX        ",
	" XBBXXBBX       ",
	" XBX  XBX       ",
	"  XX  XX        ",
]

const BREAD_ROWS := [
	"                ",
	"                ",
	"                ",
	"     XXXXXX     ",
	"   XXHHHHHHXX   ",
	"  XHHLLLLLLMMX  ",
	" XHLLSLLSLLMMDX ",
	" XLLLLLLLLLMMDX ",
	" XLLLSLLSLLMMDX ",
	" XMMMMMMMMMMDDX ",
	"  XMMMMMMMMDDX  ",
	"  XXDDDDDDDDXX  ",
	"    XXXXXXXX    ",
	"                ",
	"                ",
	"                ",
]

const PIE_ROWS := [
	"                ",
	"                ",
	"                ",
	"    XXXXXXXX    ",
	"  XXHHHHHHHHXX  ",
	" XHHLSLLSLLSMMX ",
	" XLLSLLSLLSLMMDX",
	" XLLLLLLLLLLMMDX",
	"  XMMMMMMMMMMDX ",
	"  XDDDDDDDDDDDX ",
	"   XXDDDDDDDXX  ",
	"     XXXXXXX    ",
	"                ",
	"                ",
	"                ",
	"                ",
]

const CHUNK_ROWS := [
	"                ",
	"                ",
	"                ",
	"      XXXX      ",
	"    XXHHHHXX    ",
	"   XHHLLLLMMX   ",
	"  XXLLLSLLMMXX  ",
	" XHLLSLLLLMMMDX ",
	" XLLLLLSSMMMMDX ",
	" XLLLSLLMMMMDDX ",
	"  XMMMMMMMMDDX  ",
	"  XXDDDDDDDDXX  ",
	"    XXXXXXXX    ",
	"                ",
	"                ",
	"                ",
]

const SHARD_ROWS := [
	"                ",
	"       XX       ",
	"      XHHX      ",
	"      XHLX      ",
	"     XHLLMX     ",
	"     XLLMMX     ",
	"    XHLLMMMX    ",
	"    XLLMMMMX    ",
	"   XHLLMMMMDX   ",
	"   XLLMMMMDDX   ",
	"  XLLMMMMDDDDX  ",
	"  XMMMMDDDDDX   ",
	"   XMMDDDDX     ",
	"    XXXXXX      ",
	"                ",
	"                ",
]

const FEATHER_ROWS := [
	"             XX ",
	"           XXHHX",
	"          XHHLLX",
	"         XHLLLMX",
	"        XHLLLMX ",
	"       XHLLLMX  ",
	"      XLLLMMX   ",
	"     XLLLMMX    ",
	"    XLLMMMX     ",
	"   XLLMMMX      ",
	"  XLLMMX        ",
	"  XLMMX         ",
	" XSMX           ",
	" XSX            ",
	" XX             ",
	"                ",
]

const BONE_ROWS := [
	"                ",
	"         XXX XXX",
	"        XHHLXLLX",
	"        XLLXXXMX",
	"       XLLMX    ",
	"      XLLMX     ",
	"     XLLMX      ",
	"    XLLMX       ",
	"   XLLMX        ",
	"  XLLMX         ",
	" XXX XXX        ",
	"XHHLXLLX        ",
	"XLLXXXMX        ",
	" XXX XXX        ",
	"                ",
	"                ",
]

const INGOT_ROWS := [
	"                ",
	"                ",
	"                ",
	"                ",
	"     XXXXXX     ",
	"    XHHHHHHX    ",
	"   XHLLLLLLMX   ",
	"  XLLLLLLLLMMX  ",
	" XMMMMMMMMMMMMX ",
	" XMMMMMMMMMMDDX ",
	" XDDDDDDDDDDDDX ",
	"  XXXXXXXXXXXX  ",
	"                ",
	"                ",
	"                ",
	"                ",
]

const COIN_ROWS := [
	"                ",
	"                ",
	"     XXXXXX     ",
	"   XXHHHHHHXX   ",
	"  XHHLLLLLLMMX  ",
	"  XHLXXXXXXLMX  ",
	"  XLXMMMMMMXMX  ",
	"  XLXMMSSMMXMX  ",
	"  XLXMSSSSMXMX  ",
	"  XLXMSSSSMXMX  ",
	"  XLXMMSSMMXMX  ",
	"  XDLXXXXXXDMX  ",
	"   XXDDDDDDXX   ",
	"     XXXXXX     ",
	"                ",
	"                ",
]

const SEEDS_ROWS := [
	"                ",
	"  XX       XX   ",
	" XHHX     XHHX  ",
	" XLLX     XLLX  ",
	" XLMX     XLMX  ",
	"  XX       XX   ",
	"       XX       ",
	"      XHHX      ",
	"  XX  XLLX  XX  ",
	" XHHX XLMX XHHX ",
	" XLLX  XX  XLLX ",
	" XLMX      XLMX ",
	"  XX        XX  ",
	"                ",
	"                ",
	"                ",
]

const SAPLING_ROWS := [
	"                ",
	"   XXX    XXX   ",
	"  XHHHLX XHHHLX ",
	" XHLLLLMXLLLLMX ",
	" XLLLMMMXLMMMDX ",
	"  XLLMMMXMMMDX  ",
	"   XXXAXAXXX    ",
	"      XAX       ",
	"      XAX       ",
	"     XAAAX      ",
	"    XAAAAAX     ",
	"   XAAXXXAAX    ",
	"  XAAX   XAAX   ",
	"  XXX     XXX   ",
	"                ",
	"                ",
]
