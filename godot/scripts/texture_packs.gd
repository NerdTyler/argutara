extends RefCounted
## Texture pack system — three routes, one loader.
##
## 1. Built-in pack: original 32x dark-fantasy textures painted in code,
##    dark-fantasy style.
##    No third-party art ships with the game.
## 2. User packs: folder or .zip in user://texturepacks/ containing
##    textures/<name>.png (32x32 ideal, any size scaled), optional
##    pack.txt (first line = display name).
## 3. Imported resource packs: .zip/folder with
##    assets/minecraft/textures/block/*.png — mapped via MC_MAP below.
##    Players import packs they already have
##    zip); importing copies it into user://texturepacks/.
##
## Missing textures fall back to the built-in tile, so partial packs work.

const TILE := 32
const COLS := 8
const PACK_DIR := "user://texturepacks"

const TEXTURE_NAMES := [
	"grass_top", "grass_side", "dirt", "stone", "cobble", "log_side",
	"log_top", "leaves", "sand", "planks", "ember", "workbench_top",
	"workbench_side", "furnace_side", "furnace_top",
	# Slice 4 worldgen
	"snow", "snow_side", "mud", "ashen_clay", "gravel",
	"darkwood_log_side", "darkwood_log_top", "darkwood_leaves", "thornbush",
	"coal_ore", "copper_ore", "iron_ore", "gold_ore", "starglass_ore", "bedrock",
	"froststone", "ashstone", "mossstone", "graveslate", "oak_log_side", "oak_log_top", "oak_leaves", "snow_leaves",
	"wool", "water", "lava", "ice", "kelp", "coral", "generator", "conduit", "harvester", "miner", "processor", "genetics_lab", "turret", "conveyor", "scrubber", "steam_engine", "containment", "chest", "stone_bricks", "mossy_bricks", "glass", "lantern", "dark_planks", "path", "spawner", "bed", "bookshelf", "fence", "farmland", "blighted_soil", "ward_circle", "shrine", "infusion_altar", "consecrated", "crop_young", "crop_rye", "crop_rootveg", "crop_tuber", "crop_cabbage", "crop_berry", "crop_sage", "crop_mandrake", "crop_moonpetal", "crop_nightshade", "crop_gravebloom", "crop_emberroot",
	# Mid-growth (stage 1) plant sprites; stage 0 = crop_young sprout,
	# stage 2 = the mature crop_<species> tiles above.
	"crop_rye_mid", "crop_rootveg_mid", "crop_tuber_mid", "crop_cabbage_mid", "crop_berry_mid", "crop_sage_mid", "crop_mandrake_mid", "crop_moonpetal_mid", "crop_nightshade_mid", "crop_gravebloom_mid", "crop_emberroot_mid",
]

# Legacy block texture candidates per Argutus texture, first hit wins.
const MC_MAP := {
	"grass_top": ["grass_block_top"],
	"grass_side": ["grass_block_side"],
	"dirt": ["dirt"],
	"stone": ["stone"],
	"cobble": ["cobblestone"],
	"log_side": ["spruce_log", "oak_log", "dark_oak_log"],
	"log_top": ["spruce_log_top", "oak_log_top", "dark_oak_log_top"],
	"leaves": ["spruce_leaves", "oak_leaves", "dark_oak_leaves"],
	"sand": ["sand"],
	"planks": ["spruce_planks", "oak_planks", "dark_oak_planks"],
	"ember": ["magma_block", "glowstone"],
	"workbench_top": ["crafting_table_top"],
	"workbench_side": ["crafting_table_side"],
	"furnace_side": ["furnace_front"],
	"furnace_top": ["furnace_top"],
	"snow": ["snow"],
	"snow_side": ["grass_block_snow"],
	"mud": ["mud"],
	"ashen_clay": ["red_terracotta", "terracotta"],
	"gravel": ["gravel"],
	"darkwood_log_side": ["dark_oak_log"],
	"darkwood_log_top": ["dark_oak_log_top"],
	"darkwood_leaves": ["dark_oak_leaves"],
	"thornbush": ["cactus_side", "dead_bush"],
	"coal_ore": ["coal_ore", "deepslate_coal_ore"],
	"copper_ore": ["copper_ore", "deepslate_copper_ore"],
	"iron_ore": ["iron_ore", "deepslate_iron_ore"],
	"gold_ore": ["gold_ore", "deepslate_gold_ore"],
	"starglass_ore": ["diamond_ore", "amethyst_block"],
	"bedrock": ["bedrock"],
	"froststone": ["diorite", "calcite"],
	"ashstone": ["sandstone", "cut_sandstone"],
	"mossstone": ["mossy_cobblestone", "moss_block"],
	"graveslate": ["deepslate", "cobbled_deepslate"],
	"oak_log_side": ["oak_log"],
	"oak_log_top": ["oak_log_top"],
	"oak_leaves": ["oak_leaves"],
	"snow_leaves": ["spruce_leaves"],
			"wool": ["white_wool"],
	"water": ["water_still"],
	"lava": ["lava_still"],
	"ice": ["ice"],
	"kelp": ["kelp"],
	"coral": ["fire_coral_block"],
	"generator": ["blast_furnace_front"],
	"conduit": ["redstone_block"],
	"harvester": ["piston_top"],
	"miner": ["dispenser_front"],
	"processor": ["smoker_front"],
	"genetics_lab": ["brewing_stand"],
	"turret": ["dispenser_front_vertical"],
	"conveyor": ["rail"],
	"scrubber": ["beacon"],
	"steam_engine": ["furnace_front"],
	"containment": ["reinforced_deepslate"],
	"chest": ["chest"],
	"stone_bricks": ["stone_bricks"],
	"mossy_bricks": ["mossy_stone_bricks"],
	"glass": ["glass"],
	"lantern": ["lantern"],
	"dark_planks": ["dark_oak_planks"],
	"path": ["dirt_path_top"],
	"spawner": ["spawner"],
	"bed": ["red_bed_top"],
	"bookshelf": ["bookshelf"],
	"fence": ["oak_fence"],
	"farmland": ["farmland"],
	"blighted_soil": ["soul_soil"],
	"ward_circle": ["chiseled_stone_bricks"],
	"shrine": ["lodestone"],
	"infusion_altar": ["enchanting_table_top"],
	"consecrated": ["quartz_block_top"],
	"crop_young": ["wheat_stage1"],
	"crop_rye": ["wheat_stage7"],
	"crop_rootveg": ["carrots_stage3"],
	"crop_tuber": ["potatoes_stage3"],
	"crop_cabbage": ["beetroots_stage3"],
	"crop_berry": ["sweet_berry_bush_stage3"],
	"crop_sage": ["fern"],
	"crop_mandrake": ["brown_mushroom"],
	"crop_moonpetal": ["azure_bluet"],
	"crop_nightshade": ["wither_rose"],
	"crop_gravebloom": ["poppy"],
	"crop_emberroot": ["crimson_fungus"],
	"crop_rye_mid": ["wheat_stage3"],
	"crop_rootveg_mid": ["carrots_stage1"],
	"crop_tuber_mid": ["potatoes_stage1"],
	"crop_cabbage_mid": ["beetroots_stage1"],
	"crop_berry_mid": ["sweet_berry_bush_stage1"],
	"crop_sage_mid": ["fern"],
	"crop_mandrake_mid": ["brown_mushroom"],
	"crop_moonpetal_mid": ["azure_bluet"],
	"crop_nightshade_mid": ["wither_rose"],
	"crop_gravebloom_mid": ["poppy"],
	"crop_emberroot_mid": ["crimson_fungus"],
}

# Luanti (Minetest) / VoxeLibre texture names per Argutus texture.
const LUANTI_MAP := {
	"grass_top": ["default_grass"], "grass_side": ["default_grass_side"],
	"dirt": ["default_dirt"], "stone": ["default_stone"],
	"cobble": ["default_cobble"], "log_side": ["default_tree"],
	"log_top": ["default_tree_top"], "leaves": ["default_leaves"],
	"sand": ["default_sand"], "planks": ["default_wood"],
	"ember": ["default_lava"], "gravel": ["default_gravel"],
	"snow": ["default_snow"], "ashen_clay": ["default_clay"],
	"glass": ["default_glass"], "bookshelf": ["default_bookshelf"],
	"fence": ["default_fence_wood"], "water": ["default_water"],
	"lava": ["default_lava"], "ice": ["default_ice"],
	"coal_ore": ["default_mineral_coal"], "iron_ore": ["default_mineral_iron"],
	"gold_ore": ["default_mineral_gold"], "copper_ore": ["default_mineral_copper"],
	"starglass_ore": ["default_mineral_diamond"], "bedrock": ["default_obsidian"],
	"stone_bricks": ["default_stone_brick"], "mossy_bricks": ["default_mossycobble"],
	"darkwood_log_side": ["default_jungletree"], "darkwood_leaves": ["default_jungleleaves"],
	"oak_log_side": ["default_aspen_tree"], "oak_leaves": ["default_aspen_leaves"],
	"wool": ["wool_white"], "chest": ["default_chest_front"],
	"workbench_side": ["default_wood"], "furnace_side": ["default_furnace_front"],
	"farmland": ["farming_soil"], "path": ["default_dirt"],
}

static func tile_uv_rect(texture_name: String) -> Rect2:
	var i := TEXTURE_NAMES.find(texture_name)
	if i < 0:
		i = 0
	var rows := ceili(float(TEXTURE_NAMES.size()) / COLS)
	var x := float(i % COLS) / COLS
	var y := float(i / COLS) / rows
	# Half-texel inset stops neighboring tiles bleeding at distance.
	var inset_x := 1.5 / (COLS * TILE)
	var inset_y := 1.5 / (rows * TILE)
	return Rect2(x + inset_x, y + inset_y, 1.0 / COLS - inset_x * 2.0, 1.0 / rows - inset_y * 2.0)

static func list_packs() -> Array:
	var packs: Array = [{"name": "Built-in (Dark Fantasy)", "path": ""}]
	DirAccess.make_dir_recursive_absolute(PACK_DIR)
	var dir := DirAccess.open(PACK_DIR)
	if dir:
		var entries: Array[String] = []
		for entry in dir.get_directories():
			entries.append(entry)
		for entry in dir.get_files():
			if entry.to_lower().ends_with(".zip"):
				entries.append(entry)
		entries.sort()
		for entry in entries:
			packs.append({"name": entry.trim_suffix(".zip"), "path": PACK_DIR + "/" + entry})
	return packs

## Copy an external .zip pack into the pack folder. Returns its path or "".
static func import_pack(source_path: String) -> String:
	DirAccess.make_dir_recursive_absolute(PACK_DIR)
	var file_name := source_path.get_file()
	if not file_name.to_lower().ends_with(".zip"):
		return ""
	var dest := PACK_DIR + "/" + file_name
	var bytes := FileAccess.get_file_as_bytes(source_path)
	if bytes.is_empty():
		return ""
	var f := FileAccess.open(dest, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_buffer(bytes)
	f.close()
	return dest

## Build the atlas image for a pack path ("" = built-in).
## Returns {image, loaded: int, total: int}.
static func build_atlas(pack_path: String) -> Dictionary:
	var rows := ceili(float(TEXTURE_NAMES.size()) / COLS)
	var atlas := Image.create(COLS * TILE, rows * TILE, false, Image.FORMAT_RGBA8)
	for i in TEXTURE_NAMES.size():
		paint_tile(atlas, i, TEXTURE_NAMES[i])
	var loaded := 0
	if pack_path != "":
		var files := read_pack_files(pack_path)
		for i in TEXTURE_NAMES.size():
			var found := find_texture(files, TEXTURE_NAMES[i])
			var img: Image = found.get("image")
			if img != null:
				if found.get("from_mc", false):
					apply_biome_tint(img, TEXTURE_NAMES[i])
				if img.get_width() != TILE or img.get_height() != TILE:
					img.resize(TILE, TILE, Image.INTERPOLATE_NEAREST)
				atlas.blit_rect(img, Rect2i(0, 0, TILE, TILE),
					Vector2i((i % COLS) * TILE, (i / COLS) * TILE))
				loaded += 1
	# Force opaque alpha except cutout tiles (leaves/plants/glass).
	var cutout := ["leaves", "darkwood_leaves", "oak_leaves", "snow_leaves",
		"thornbush", "kelp", "glass", "crop_young", "crop_rye", "crop_rootveg",
		"crop_tuber", "crop_cabbage", "crop_berry", "crop_sage", "crop_mandrake",
		"crop_moonpetal", "crop_nightshade", "crop_gravebloom", "crop_emberroot",
		"crop_rye_mid", "crop_rootveg_mid", "crop_tuber_mid", "crop_cabbage_mid",
		"crop_berry_mid", "crop_sage_mid", "crop_mandrake_mid", "crop_moonpetal_mid",
		"crop_nightshade_mid", "crop_gravebloom_mid", "crop_emberroot_mid"]
	for i in TEXTURE_NAMES.size():
		if TEXTURE_NAMES[i] in ["leaves", "darkwood_leaves", "oak_leaves", "snow_leaves"]:
			# Leaf cutout, but sparse: imported packs punch too many
			# holes. Keep ~1 in 8 texels see-through, rest opaque.
			var lox := (i % COLS) * TILE
			var loy := (i / COLS) * TILE
			for y in TILE:
				for x in TILE:
					var c := atlas.get_pixel(lox + x, loy + y)
					if c.a < 0.5 and ((x * 31 + y * 17) % 8) != 0:
						c.a = 1.0
						if c.r + c.g + c.b < 0.05:
							c = Color(0.10, 0.22, 0.08, 1.0)
						atlas.set_pixel(lox + x, loy + y, c)
			continue
		if TEXTURE_NAMES[i] in cutout:
			continue
		var ox := (i % COLS) * TILE
		var oy := (i / COLS) * TILE
		for y in TILE:
			for x in TILE:
				var c := atlas.get_pixel(ox + x, oy + y)
				if c.a < 1.0:
					c.a = 1.0
					atlas.set_pixel(ox + x, oy + y, c)
	atlas.generate_mipmaps()
	return {"image": atlas, "loaded": loaded, "total": TEXTURE_NAMES.size()}

## Map of lowercase suffix paths -> PNG bytes, for zip or folder packs.
## Only candidate texture files are read — a full legacy pack zip is
## tens of MB with thousands of PNGs we will never use.
static func wanted_basenames() -> Dictionary:
	var wanted: Dictionary = {}
	for texture_name in TEXTURE_NAMES:
		wanted[texture_name + ".png"] = true
		for mc_name in MC_MAP.get(texture_name, []):
			wanted[mc_name + ".png"] = true
		for lt_name in LUANTI_MAP.get(texture_name, []):
			wanted[lt_name + ".png"] = true
	return wanted

static func read_pack_files(pack_path: String) -> Dictionary:
	var files: Dictionary = {}
	var wanted := wanted_basenames()
	if pack_path.to_lower().ends_with(".zip"):
		var reader := ZIPReader.new()
		if reader.open(pack_path) == OK:
			for entry in reader.get_files():
				if wanted.has(entry.get_file().to_lower()):
					files[entry.to_lower()] = reader.read_file(entry)
			reader.close()
	else:
		collect_folder(pack_path, pack_path, files, wanted)
	return files

static func collect_folder(root: String, current: String, files: Dictionary, wanted: Dictionary) -> void:
	var dir := DirAccess.open(current)
	if dir == null:
		return
	for entry in dir.get_files():
		if wanted.has(entry.to_lower()):
			var full := current + "/" + entry
			files[full.trim_prefix(root + "/").to_lower()] = FileAccess.get_file_as_bytes(full)
	for entry in dir.get_directories():
		collect_folder(root, current + "/" + entry, files, wanted)

static func find_texture(files: Dictionary, texture_name: String) -> Dictionary:
	var candidates: Array = [
		["textures/" + texture_name + ".png", false],
		[texture_name + ".png", false],
	]
	for mc_name in MC_MAP.get(texture_name, []):
		candidates.append(["assets/minecraft/textures/block/" + mc_name + ".png", true])
	for lt_name in LUANTI_MAP.get(texture_name, []):
		candidates.append([lt_name + ".png", false])
	# Terasology: assets/textures/<name>.png (generic names already tried).
	for candidate in candidates:
		for path in files:
			if path == candidate[0] or path.ends_with("/" + candidate[0]):
				var img := Image.new()
				if img.load_png_from_buffer(files[path]) == OK:
					img.convert(Image.FORMAT_RGBA8)
					return {"image": img, "from_mc": candidate[1]}
	return {}

## Legacy packs tint grass/leaves by biome colormap; the raw textures are
## grayscale. Apply a muted dark-fantasy green so imported packs look
## instead of snowy.
static func apply_biome_tint(img: Image, texture_name: String) -> void:
	if texture_name not in ["grass_top", "grass_side", "leaves"]:
		return
	var tint := Color(0.34, 0.50, 0.25)
	for y in img.get_height():
		for x in img.get_width():
			var px := img.get_pixel(x, y)
			if px.a < 0.05:
				continue
			if texture_name == "grass_side":
				# Only the grass lip is grayscale; dirt below stays brown.
				var grey := absf(px.r - px.g) < 0.08 and absf(px.g - px.b) < 0.08
				if y > img.get_height() / 3 or not grey:
					continue
			img.set_pixel(x, y, Color(px.r * tint.r * 1.25, px.g * tint.g * 1.25, px.b * tint.b * 1.25, px.a))

# ---------------------------------------------------------------------------
# Built-in painter: original dark-fantasy 32x tiles, dark-fantasy spirit —
# muted painterly blotches, dark outlines, gritty detail. No copied art.
# ---------------------------------------------------------------------------

static func n(x: int, y: int, salt: int) -> float:
	var h: int = (x * 374761393) ^ (y * 668265263) ^ (salt * 974634211)
	h = (h ^ (h >> 13)) * 1274126177
	return float(h & 16777215) / 16777216.0

static func blotch(x: int, y: int, salt: int) -> float:
	# Painterly large-scale variation + fine grain.
	return 0.55 * n(x / 4, y / 4, salt) + 0.30 * n(x / 2, y / 2, salt + 7) + 0.15 * n(x, y, salt + 13)

static func ramp(dark: Color, base: Color, light: Color, t: float) -> Color:
	if t < 0.5:
		return dark.lerp(base, t * 2.0)
	return base.lerp(light, (t - 0.5) * 2.0)

static func edge_dark(x: int, y: int) -> float:
	# Subtle dark border, dark definition between blocks.
	if x == 0 or y == 0 or x == TILE - 1 or y == TILE - 1:
		return 0.78
	return 1.0

static func paint_tile(atlas: Image, index: int, texture_name: String) -> void:
	var ox := (index % COLS) * TILE
	var oy := (index / COLS) * TILE
	for y in TILE:
		for x in TILE:
			atlas.set_pixel(ox + x, oy + y, paint_pixel(texture_name, x, y))

static func paint_pixel(texture_name: String, x: int, y: int) -> Color:
	if texture_name.begins_with("crop_"):
		return paint_plant_pixel(texture_name, x, y)
	var c: Color
	match texture_name:
		"grass_top":
			c = ramp(Color(0.05, 0.11, 0.04), Color(0.11, 0.22, 0.08), Color(0.20, 0.34, 0.12), blotch(x, y, 1))
			if n(x, y, 21) > 0.93:
				c = Color(0.28, 0.42, 0.15) # blade highlight
			elif n(x, y, 22) > 0.96:
				c = Color(0.16, 0.12, 0.06) # bare earth fleck
		"grass_side":
			c = paint_pixel("dirt", x, y)
			var lip := 6 + int(n(x / 2, 0, 31) * 5.0)
			if y < lip:
				c = ramp(Color(0.05, 0.11, 0.04), Color(0.10, 0.20, 0.07), Color(0.18, 0.30, 0.11), blotch(x, y, 3))
		"dirt":
			c = ramp(Color(0.13, 0.08, 0.04), Color(0.24, 0.16, 0.09), Color(0.36, 0.26, 0.15), blotch(x, y, 5))
			if n(x / 3, y / 3, 41) > 0.88:
				c = Color(0.30, 0.29, 0.28) # pebble
		"stone":
			c = ramp(Color(0.10, 0.11, 0.13), Color(0.20, 0.21, 0.24), Color(0.32, 0.33, 0.37), blotch(x, y, 9))
			if n(x, y, 51) > 0.965 or (y % 11 == 0 and n(x, y, 52) > 0.6):
				c = Color(0.07, 0.07, 0.09) # crack / strata
		"cobble":
			var cell_x := x / 8
			var cell_y := y / 8
			var local_x := x % 8
			var local_y := y % 8
			if local_x == 0 or local_y == 0:
				c = Color(0.06, 0.06, 0.07) # mortar
			else:
				var shade := 0.75 + 0.45 * n(cell_x, cell_y, 61)
				c = ramp(Color(0.12, 0.13, 0.15), Color(0.23, 0.24, 0.27), Color(0.36, 0.37, 0.40), blotch(x, y, 11)) * shade
		"log_side":
			var streak := n(x / 2, 0, 71)
			c = ramp(Color(0.08, 0.05, 0.02), Color(0.17, 0.11, 0.05), Color(0.28, 0.19, 0.09),
				0.65 * streak + 0.35 * blotch(x, y, 13))
			if x % 8 == 0:
				c *= 0.55 # deep bark groove
		"log_top":
			var d := maxi(absi(x - 16), absi(y - 16))
			c = Color(0.42, 0.31, 0.17) if d % 4 < 2 else Color(0.28, 0.19, 0.09)
			c *= 0.85 + 0.3 * blotch(x, y, 15)
			if d >= 15:
				c = Color(0.13, 0.08, 0.04) # bark rim
		"leaves":
			if n(x / 2, y / 2, 81) > 0.90:
				return Color(0, 0, 0, 0) # see-through gaps
			c = ramp(Color(0.03, 0.07, 0.03), Color(0.07, 0.15, 0.06), Color(0.14, 0.26, 0.10), blotch(x, y, 17))
			if n(x, y, 82) > 0.94:
				c = Color(0.20, 0.34, 0.13)
		"sand":
			c = ramp(Color(0.32, 0.27, 0.16), Color(0.47, 0.40, 0.25), Color(0.60, 0.52, 0.34), blotch(x, y, 19))
			if (y + int(n(x / 4, 0, 91) * 3.0)) % 7 == 0:
				c *= 0.85 # ripple shadow
		"planks":
			c = ramp(Color(0.20, 0.13, 0.06), Color(0.34, 0.23, 0.11), Color(0.47, 0.33, 0.17), blotch(x, y, 23))
			if y % 8 == 7:
				c = Color(0.10, 0.06, 0.03) # board gap
			elif n(x, y / 8, 95) > 0.97:
				c *= 0.7 # knot
		"ember":
			c = ramp(Color(0.05, 0.04, 0.04), Color(0.12, 0.09, 0.08), Color(0.20, 0.14, 0.11), blotch(x, y, 27))
			var crack := n(x / 3, y / 3, 101)
			if crack > 0.82:
				c = Color(0.95, 0.42, 0.08) # molten crack
			elif crack > 0.76:
				c = Color(0.55, 0.18, 0.04)
		"workbench_top":
			c = paint_pixel("planks", x, y)
			if x % 10 == 0 or y % 10 == 0:
				c *= 0.55 # crafting grid scoring
		"workbench_side":
			c = paint_pixel("planks", x, y)
			if y > 22:
				c *= 0.6 # shadowed base
			if x >= 6 and x <= 25 and y >= 8 and y <= 13:
				c = Color(0.16, 0.15, 0.16) # tool rack silhouette
		"furnace_side":
			c = paint_pixel("cobble", x, y)
			if x >= 9 and x <= 22 and y >= 12 and y <= 24:
				c = Color(0.03, 0.02, 0.02) # fire mouth
				if y >= 20 and n(x, y, 111) > 0.55:
					c = Color(0.85, 0.35, 0.06) # coals
		"furnace_top":
			c = paint_pixel("stone", x, y)
			if x >= 12 and x <= 19 and y >= 12 and y <= 19:
				c = Color(0.05, 0.05, 0.06) # chimney hole
		"snow":
			c = ramp(Color(0.62, 0.68, 0.78), Color(0.80, 0.85, 0.92), Color(0.95, 0.97, 1.0), blotch(x, y, 121))
		"snow_side":
			c = paint_pixel("dirt", x, y)
			if y < 9 + int(n(x / 2, 0, 122) * 4.0):
				c = paint_pixel("snow", x, y)
		"mud":
			c = ramp(Color(0.07, 0.06, 0.05), Color(0.14, 0.12, 0.09), Color(0.22, 0.19, 0.14), blotch(x, y, 123))
			if n(x / 3, y / 3, 124) > 0.86:
				c = Color(0.10, 0.16, 0.13) # stagnant sheen
		"ashen_clay":
			c = ramp(Color(0.24, 0.11, 0.06), Color(0.40, 0.20, 0.11), Color(0.55, 0.31, 0.18), blotch(x, y, 125))
			if y % 8 < 2:
				c *= 0.8 # badlands strata
		"gravel":
			var cell := n(x / 5, y / 5, 126)
			c = ramp(Color(0.14, 0.13, 0.13), Color(0.28, 0.26, 0.25), Color(0.42, 0.39, 0.36), cell)
			if n(x, y, 127) > 0.93:
				c = Color(0.08, 0.08, 0.09)
		"darkwood_log_side":
			var streak2 := n(x / 2, 0, 128)
			c = ramp(Color(0.04, 0.03, 0.03), Color(0.10, 0.07, 0.06), Color(0.18, 0.13, 0.10),
				0.65 * streak2 + 0.35 * blotch(x, y, 129))
			if x % 7 == 0:
				c *= 0.5
		"darkwood_log_top":
			var d2 := maxi(absi(x - 16), absi(y - 16))
			c = Color(0.30, 0.22, 0.15) if d2 % 4 < 2 else Color(0.18, 0.12, 0.08)
			c *= 0.85 + 0.3 * blotch(x, y, 130)
			if d2 >= 15:
				c = Color(0.07, 0.05, 0.04)
		"darkwood_leaves":
			if n(x / 2, y / 2, 131) > 0.92:
				return Color(0, 0, 0, 0)
			c = ramp(Color(0.02, 0.05, 0.04), Color(0.05, 0.11, 0.08), Color(0.10, 0.19, 0.13), blotch(x, y, 132))
			if n(x, y, 133) > 0.95:
				c = Color(0.16, 0.10, 0.22) # violet gloom fleck
		"thornbush":
			if n(x / 2, y / 2, 134) > 0.55:
				return Color(0, 0, 0, 0)
			c = ramp(Color(0.08, 0.14, 0.05), Color(0.16, 0.26, 0.09), Color(0.28, 0.40, 0.15), blotch(x, y, 135))
			if n(x, y, 136) > 0.90:
				c = Color(0.75, 0.72, 0.60) # thorn tip
		"coal_ore", "copper_ore", "iron_ore", "gold_ore", "starglass_ore":
			c = paint_pixel("stone", x, y)
			var ore_colors := {
				"coal_ore": Color(0.05, 0.05, 0.06),
				"copper_ore": Color(0.55, 0.30, 0.16),
				"iron_ore": Color(0.62, 0.48, 0.36),
				"gold_ore": Color(0.92, 0.72, 0.18),
				"starglass_ore": Color(0.55, 0.85, 0.95),
			}
			if n(x / 3, y / 3, 140 + texture_name.length()) > 0.78:
				c = ore_colors[texture_name] * (0.8 + 0.4 * n(x, y, 141))
		"bedrock":
			c = ramp(Color(0.03, 0.03, 0.04), Color(0.10, 0.10, 0.12), Color(0.22, 0.22, 0.26), blotch(x, y, 142))
			if n(x / 4, y / 4, 143) > 0.8:
				c *= 0.45
		"froststone":
			c = ramp(Color(0.42, 0.48, 0.55), Color(0.60, 0.66, 0.72), Color(0.78, 0.83, 0.88), blotch(x, y, 144))
		"ashstone":
			c = ramp(Color(0.38, 0.30, 0.18), Color(0.55, 0.45, 0.28), Color(0.68, 0.58, 0.38), blotch(x, y, 145))
			if y % 10 == 0:
				c *= 0.75
		"mossstone":
			c = paint_pixel("stone", x, y)
			if blotch(x, y, 146) > 0.55:
				c = ramp(Color(0.05, 0.12, 0.05), Color(0.11, 0.22, 0.09), Color(0.19, 0.32, 0.13), blotch(x, y, 147))
		"graveslate":
			c = ramp(Color(0.05, 0.05, 0.08), Color(0.11, 0.11, 0.15), Color(0.19, 0.19, 0.24), blotch(x, y, 148))
			if y % 6 == 0:
				c *= 0.7
		"oak_log_side":
			var streak3 := n(x / 2, 0, 149)
			c = ramp(Color(0.16, 0.11, 0.05), Color(0.28, 0.20, 0.10), Color(0.40, 0.30, 0.16),
				0.65 * streak3 + 0.35 * blotch(x, y, 150))
			if x % 9 == 0:
				c *= 0.6
		"oak_log_top":
			var d3 := maxi(absi(x - 16), absi(y - 16))
			c = Color(0.52, 0.40, 0.22) if d3 % 4 < 2 else Color(0.36, 0.26, 0.13)
			c *= 0.85 + 0.3 * blotch(x, y, 151)
			if d3 >= 15:
				c = Color(0.22, 0.15, 0.07)
		"oak_leaves":
			if n(x / 2, y / 2, 152) > 0.90:
				return Color(0, 0, 0, 0)
			c = ramp(Color(0.06, 0.14, 0.04), Color(0.13, 0.26, 0.08), Color(0.22, 0.38, 0.13), blotch(x, y, 153))
		"snow_leaves":
			c = paint_pixel("leaves", x, y)
			if c.a > 0.0 and n(x / 2, y / 2, 154) > 0.45:
				c = c.lerp(Color(0.85, 0.90, 0.96), 0.65)
		"farmland":
			c = ramp(Color(0.10, 0.06, 0.03), Color(0.20, 0.13, 0.07), Color(0.30, 0.20, 0.11), blotch(x, y, 160))
			if x % 8 < 3:
				c *= 0.65 # furrows
		"blighted_soil":
			c = ramp(Color(0.05, 0.04, 0.08), Color(0.11, 0.08, 0.16), Color(0.20, 0.13, 0.28), blotch(x, y, 161))
			if n(x, y, 162) > 0.92:
				c = Color(0.45, 0.20, 0.65) # blight vein
		"ward_circle":
			c = paint_pixel("stone", x, y)
			var dc := Vector2(x - 16, y - 16).length()
			if absf(dc - 12.0) < 1.6 or absf(dc - 7.0) < 1.2:
				c = Color(0.85, 0.75, 0.45) # inscribed ring
		"shrine":
			c = paint_pixel("cobble", x, y)
			if x >= 12 and x <= 19 and y >= 6 and y <= 20:
				c = Color(0.90, 0.78, 0.45) # gilded niche
		"infusion_altar":
			c = paint_pixel("graveslate", x, y)
			var da := Vector2(x - 16, y - 16).length()
			if absf(da - 10.0) < 1.8:
				c = Color(0.55, 0.85, 0.95) # aether ring
			elif da < 4.0:
				c = Color(0.20, 0.10, 0.30)
		"consecrated":
			c = ramp(Color(0.55, 0.52, 0.42), Color(0.72, 0.69, 0.57), Color(0.88, 0.85, 0.72), blotch(x, y, 163))
			if x == 16 or y == 16:
				c = Color(0.85, 0.72, 0.40)
		"chest":
			c = paint_pixel("planks", x, y)
			if y < 6 or y > 26:
				c *= 0.6
			if x >= 14 and x <= 17 and y >= 12 and y <= 19:
				c = Color(0.85, 0.72, 0.35) # latch
		"stone_bricks", "mossy_bricks":
			c = paint_pixel("stone", x, y)
			if y % 8 == 0 or (x + (y / 8) * 8) % 16 == 0:
				c *= 0.45 # mortar
			if texture_name == "mossy_bricks" and blotch(x, y, 170) > 0.55:
				c = ramp(Color(0.06, 0.14, 0.06), Color(0.13, 0.26, 0.11), Color(0.22, 0.38, 0.17), blotch(x, y, 171))
		"glass":
			if x == 0 or y == 0 or x == TILE - 1 or y == TILE - 1:
				c = Color(0.75, 0.85, 0.90)
			elif (x - y) % 14 == 0:
				c = Color(0.85, 0.92, 0.97, 0.55)
			else:
				return Color(0.70, 0.82, 0.88, 0.18)
		"lantern":
			c = Color(0.16, 0.14, 0.12)
			if x >= 10 and x <= 21 and y >= 8 and y <= 24:
				c = Color(0.98, 0.72, 0.25) * (0.8 + 0.35 * n(x, y, 172))
		"dark_planks":
			c = paint_pixel("planks", x, y) * 0.55
		"path":
			c = ramp(Color(0.28, 0.22, 0.13), Color(0.42, 0.34, 0.20), Color(0.55, 0.46, 0.29), blotch(x, y, 173))
		"spawner":
			c = Color(0.08, 0.08, 0.10)
			if x % 6 == 0 or y % 6 == 0:
				c = Color(0.30, 0.32, 0.38) # cage bars
			elif n(x, y, 174) > 0.85:
				c = Color(0.85, 0.40, 0.10) # ember heart
		"bed":
			c = Color(0.55, 0.16, 0.16) * (0.8 + 0.4 * blotch(x, y, 175))
			if y < 9:
				c = Color(0.88, 0.85, 0.78) # pillow
		"bookshelf":
			c = paint_pixel("planks", x, y)
			if y % 11 >= 2 and y % 11 <= 8:
				var book_colors := [Color(0.6,0.2,0.2), Color(0.2,0.3,0.6), Color(0.2,0.5,0.25), Color(0.7,0.55,0.2)]
				c = book_colors[int(n(x / 3, y / 11, 176) * 4.0) % 4]
		"fence":
			if (x >= 4 and x <= 9) or (x >= 22 and x <= 27) or y == 10 or y == 22:
				c = paint_pixel("planks", x, y)
			else:
				return Color(0, 0, 0, 0)
		"wool":
			c = ramp(Color(0.75, 0.75, 0.78), Color(0.88, 0.88, 0.90), Color(0.96, 0.96, 0.97), blotch(x, y, 192))
		"water", "lava", "ice", "kelp", "coral":
			var fluid_colors := {"water": Color(0.10, 0.25, 0.55), "lava": Color(0.95, 0.40, 0.05),
				"ice": Color(0.75, 0.88, 0.98), "kelp": Color(0.15, 0.45, 0.25),
				"coral": Color(0.85, 0.35, 0.45)}
			c = fluid_colors[texture_name] * (0.75 + 0.5 * blotch(x, y, 190))
			if texture_name == "water" and (x + y * 2) % 9 == 0:
				c *= 1.35
			if texture_name == "lava" and blotch(x, y, 191) > 0.75:
				c = Color(1.0, 0.85, 0.25)
		"generator", "steam_engine", "conduit", "harvester", "miner", "processor", "genetics_lab", "turret", "conveyor", "scrubber", "containment":
			c = ramp(Color(0.12, 0.13, 0.16), Color(0.24, 0.26, 0.30), Color(0.38, 0.40, 0.45), blotch(x, y, 180))
			if x % 8 == 0 or y % 8 == 0:
				c *= 0.55 # riveted plates
			var accent := {
				"generator": Color(0.98, 0.55, 0.12), "steam_engine": Color(0.75, 0.80, 0.85),
				"conduit": Color(0.90, 0.25, 0.20), "harvester": Color(0.35, 0.70, 0.30),
				"miner": Color(0.95, 0.75, 0.25), "processor": Color(0.55, 0.75, 0.90),
				"genetics_lab": Color(0.45, 0.90, 0.65), "turret": Color(0.90, 0.30, 0.25),
				"conveyor": Color(0.25, 0.25, 0.28), "scrubber": Color(0.85, 0.90, 0.95),
				"containment": Color(0.55, 0.40, 0.85),
			}
			var dc2 := Vector2(x - 16, y - 16).length()
			if dc2 < 6.0:
				c = accent[texture_name] * (0.8 + 0.4 * n(x, y, 181))
			elif texture_name == "conveyor" and y % 6 < 2:
				c = accent[texture_name]
		_:
			c = Color(0.8, 0.1, 0.8) if (x / 8 + y / 8) % 2 == 0 else Color(0.05, 0.05, 0.05)
	return c * edge_dark(x, y)


## Export built-in pack in Luanti texture-pack layout (default_*.png +
## texture_pack.conf). Returns files written. Loss: Argutus-only
## textures with no Luanti equivalent are skipped (see docs/COMPAT.md).
static func export_luanti_pack(dest_dir: String) -> int:
	DirAccess.make_dir_recursive_absolute(dest_dir)
	var atlas_result := build_atlas("")
	var atlas: Image = atlas_result["image"]
	var written := 0
	for texture_name in LUANTI_MAP:
		var i := TEXTURE_NAMES.find(texture_name)
		if i < 0:
			continue
		var tile := atlas.get_region(Rect2i((i % COLS) * TILE, (i / COLS) * TILE, TILE, TILE))
		for lt_name in LUANTI_MAP[texture_name]:
			if tile.save_png(dest_dir + "/" + lt_name + ".png") == OK:
				written += 1
	var conf := FileAccess.open(dest_dir + "/texture_pack.conf", FileAccess.WRITE)
	if conf:
		conf.store_string("name = Argutara (exported)\ndescription = Dark fantasy pack exported from Argutara (MIT)\n")
	return written

# ---------------------------------------------------------------------------
# Plant sprites (Tyler ruling: plants look like their names).
# Original procedural alpha-cutout silhouettes, one per species, drawn as
# crossed quads by the mesher. Stage 0 = crop_young sprout (shared),
# stage 1 = crop_<species>_mid, stage 2 = crop_<species> mature.
# Grain = golden heads on stalks; root veg = orange shoulders peeking at
# the soil under feathery tops; tubers = leafy mound; grave berries =
# red clusters on a dark bush; sage = silvery opposite herb leaves;
# cabbage = pale rosette head; moonpetal/gravebloom = species flowers;
# mandrake/nightshade/emberroot = eerie sorcery plants (twisted stems,
# glow-tint rims/cracks). Coordinates: 32x32 tile, y=0 top, soil at y=31.
# ---------------------------------------------------------------------------

static func p_seg(x: int, y: int, x1: float, y1: float, x2: float, y2: float, w: float) -> bool:
	var p := Vector2(x, y)
	var a := Vector2(x1, y1)
	var ab := Vector2(x2, y2) - a
	var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return p.distance_to(a + ab * t) <= w

static func p_ell(x: int, y: int, cx: float, cy: float, rx: float, ry: float, rot_deg: float = 0.0) -> bool:
	var d := Vector2(x - cx, y - cy).rotated(deg_to_rad(-rot_deg))
	return (d.x * d.x) / (rx * rx) + (d.y * d.y) / (ry * ry) <= 1.0

## Pointed leaf/petal: length 2*rx along rot_deg, widest at the centre.
static func p_leaf(x: int, y: int, cx: float, cy: float, rx: float, ry: float, rot_deg: float) -> bool:
	var d := Vector2(x - cx, y - cy).rotated(deg_to_rad(-rot_deg))
	var u := absf(d.x) / rx
	if u > 1.0:
		return false
	return absf(d.y) <= ry * pow(1.0 - u, 0.55)

static func p_dot(x: int, y: int, cx: float, cy: float, r: float) -> bool:
	return Vector2(x - cx, y - cy).length() <= r

static func paint_plant_pixel(texture_name: String, x: int, y: int) -> Color:
	var key := texture_name.trim_prefix("crop_")
	var mid := key.ends_with("_mid")
	if mid:
		key = key.trim_suffix("_mid")
	var c := Color(0, 0, 0, 0)
	match key:
		"young": c = plant_young(x, y)
		"rye": c = plant_rye(mid, x, y)
		"rootveg": c = plant_rootveg(mid, x, y)
		"tuber": c = plant_tuber(mid, x, y)
		"cabbage": c = plant_cabbage(mid, x, y)
		"berry": c = plant_berry(mid, x, y)
		"sage": c = plant_sage(mid, x, y)
		"mandrake": c = plant_mandrake(mid, x, y)
		"moonpetal": c = plant_moonpetal(mid, x, y)
		"nightshade": c = plant_nightshade(mid, x, y)
		"gravebloom": c = plant_gravebloom(mid, x, y)
		"emberroot": c = plant_emberroot(mid, x, y)
	if c.a <= 0.0:
		return Color(0, 0, 0, 0)
	# Painterly grain + darker at the soil line, tips catch the light.
	var f := (0.88 + 0.24 * n(x, y, 301)) * (0.84 + 0.16 * float(31 - y) / 31.0)
	return Color(minf(c.r * f, 1.0), minf(c.g * f, 1.0), minf(c.b * f, 1.0), 1.0)

static func plant_young(x: int, y: int) -> Color:
	for cx in [8.0, 16.0, 24.0]:
		if p_leaf(x, y, cx - 2.6, 14.0, 3.4, 2.0, -55.0) or p_leaf(x, y, cx + 2.6, 14.0, 3.4, 2.0, 55.0):
			return Color(0.38, 0.78, 0.28)
		if p_dot(x, y, cx, 15.8, 1.3):
			return Color(0.55, 0.90, 0.38)
		if p_seg(x, y, cx, 31.0, cx, 16.5, 0.85):
			return Color(0.30, 0.62, 0.24)
	return Color(0, 0, 0, 0)

static func plant_rye(mid: bool, x: int, y: int) -> Color:
	# Golden grain heads (chevron-striped ears + awns) on tall stalks.
	var stalks := [[5.0, 4.0, 9.0], [10.5, 10.0, 6.5], [16.0, 16.0, 5.0],
		[21.5, 22.0, 6.5], [27.0, 28.0, 9.0]] # base x, head x, head centre y
	for s in stalks:
		var hx: float = s[1]
		var hy: float = s[2] + (3.0 if mid else 0.0)
		if not mid:
			for awn in [-3.5, 0.0, 3.5]:
				if p_seg(x, y, hx, hy - 4.0, hx + awn, hy - 8.5, 0.42):
					return Color(0.92, 0.80, 0.48)
		if p_ell(x, y, hx, hy, 1.9 if mid else 2.4, 3.4 if mid else 5.2, (hx - 16.0) * 0.7):
			if mid:
				return Color(0.62, 0.72, 0.34) if (y + int(absf(x - hx))) % 3 != 0 else Color(0.48, 0.60, 0.26)
			# Chevron grain rows, darker toward the rachis.
			if absf(x - hx) < 0.8:
				return Color(0.78, 0.58, 0.20)
			return Color(0.98, 0.78, 0.32) if (y + int(absf(x - hx) * 1.6)) % 3 != 0 else Color(0.85, 0.62, 0.22)
	for s in stalks:
		if p_seg(x, y, s[0], 31.0, s[1], s[2] + 4.0, 0.85):
			if mid:
				return Color(0.36, 0.64, 0.26)
			return Color(0.72, 0.62, 0.30) if y < 17 else Color(0.48, 0.60, 0.28)
	# Long flag leaves arcing off the stalks.
	if p_leaf(x, y, 7.0, 21.0, 7.0, 1.5, -32.0) or p_leaf(x, y, 25.0, 21.0, 7.0, 1.5, 32.0) \
			or p_leaf(x, y, 12.0, 25.0, 6.0, 1.4, 24.0) or p_leaf(x, y, 20.0, 25.0, 6.0, 1.4, -24.0):
		return Color(0.42, 0.68, 0.28) if mid else Color(0.55, 0.66, 0.30)
	return Color(0, 0, 0, 0)

static func plant_rootveg(mid: bool, x: int, y: int) -> Color:
	# Carrot-like: feathery tops, orange shoulders peeking at the soil.
	for cx in [8.0, 16.0, 24.0]:
		var top_y := 12.0 if mid else 6.0
		for fan in [[-6.5, 5.0], [-3.2, 1.5], [0.0, 0.0], [3.2, 1.5], [6.5, 5.0]]:
			if p_seg(x, y, cx, 25.0, cx + fan[0], top_y + fan[1], 0.75):
				return Color(0.30, 0.68, 0.26)
		for lf in [[-4.5, 9.0, -42.0], [4.5, 9.0, 42.0], [-3.0, 5.5, -30.0], [3.0, 5.5, 30.0]]:
			if p_leaf(x, y, cx + lf[0], top_y + lf[1], 2.7, 1.05, lf[2]):
				return Color(0.38, 0.76, 0.30)
	for cx in [8.0, 16.0, 24.0]:
		if p_ell(x, y, cx, 24.6, 2.1, 1.6):
			return Color(0.34, 0.70, 0.28) # green crown
		if p_ell(x, y, cx, 30.1, 1.9 if mid else 2.9, 1.8 if mid else 2.8):
			if y < 27.2 and not mid:
				return Color(1.0, 0.62, 0.22) # lit shoulder rim
			return Color(0.96, 0.50, 0.14) if y % 3 != 0 else Color(0.80, 0.38, 0.10)
	return Color(0, 0, 0, 0)

static func plant_tuber(mid: bool, x: int, y: int) -> Color:
	# Leafy potato-like mound: compound leaflets, tiny flowers, tubers
	# peeking at the base when mature.
	if not mid:
		for fx in [11.5, 20.5]:
			if p_dot(x, y, fx, 8.5, 0.85):
				return Color(0.98, 0.80, 0.25)
			if p_dot(x, y, fx, 8.5, 1.9):
				return Color(0.92, 0.93, 0.88)
	var clusters := [[7.0, 19.0], [12.0, 12.5], [20.0, 12.5], [25.0, 19.0],
		[10.0, 25.0], [22.0, 25.0], [16.0, 18.0]]
	if mid:
		clusters = [[9.0, 21.0], [16.0, 15.0], [23.0, 21.0], [13.0, 26.0], [19.0, 26.0]]
	for cl in clusters:
		for lf in [[-3.0, 0.8, -34.0], [0.0, -1.6, 0.0], [3.0, 0.8, 34.0]]:
			if p_leaf(x, y, cl[0] + lf[0], cl[1] + lf[1], 3.3, 2.1, lf[2]):
				var tone := n(int(cl[0]), int(cl[1]), 311)
				return Color(0.20, 0.52, 0.20).lerp(Color(0.34, 0.68, 0.26), tone)
	for cl in clusters:
		if p_seg(x, y, 16.0, 31.0, cl[0], cl[1] + 1.5, 0.8):
			return Color(0.28, 0.52, 0.22)
	if not mid:
		for tx in [5.5, 26.5]:
			if p_ell(x, y, tx, 30.0, 3.1, 2.1):
				return Color(0.78, 0.62, 0.40) if n(x, y, 313) > 0.25 else Color(0.64, 0.48, 0.30)
	return Color(0, 0, 0, 0)

static func plant_cabbage(mid: bool, x: int, y: int) -> Color:
	# Pale round head in a rosette of broad outer leaves.
	var head_r := 4.6 if mid else 7.6
	var head_cy := 22.0 if mid else 19.0
	var d := Vector2(x - 16, y - head_cy).length()
	if d <= head_r:
		if Vector2(x - 13, y - (head_cy - 3.5)).length() < head_r * 0.55:
			return Color(0.72, 0.88, 0.52) # lit crown
		return Color(0.58, 0.80, 0.42) if int(d) % 3 != 0 else Color(0.44, 0.68, 0.34)
	if p_leaf(x, y, 7.5, 25.0, 7.5, 3.6, -18.0) or p_leaf(x, y, 24.5, 25.0, 7.5, 3.6, 18.0) \
			or p_leaf(x, y, 16.0, 28.5, 8.5, 3.2, 0.0) \
			or p_leaf(x, y, 9.0, 19.0, 5.5, 2.8, -48.0) or p_leaf(x, y, 23.0, 19.0, 5.5, 2.8, 48.0):
		return Color(0.30, 0.62, 0.30) if (x + y) % 5 != 0 else Color(0.40, 0.72, 0.38)
	return Color(0, 0, 0, 0)

static func plant_berry(mid: bool, x: int, y: int) -> Color:
	# Red berry clusters on a dense dark bush.
	var clusters := [[8.0, 18.0], [14.0, 12.5], [21.0, 14.5], [25.0, 22.0], [11.0, 25.5], [18.5, 21.0]]
	if mid:
		clusters = [[11.0, 20.0], [20.0, 18.0], [16.0, 25.0]]
	for cl in clusters:
		for off in [[0.0, 0.0], [1.9, 0.9], [-1.8, 1.1], [0.6, 2.2]]:
			var bx: float = cl[0] + off[0]
			var by: float = cl[1] + off[1]
			if p_dot(x, y, bx - 0.6, by - 0.6, 0.65):
				return Color(1.0, 0.72, 0.66)
			if p_dot(x, y, bx, by, 1.38):
				if mid:
					return Color(0.85, 0.55, 0.48) if n(int(bx), int(by), 317) > 0.4 else Color(0.55, 0.66, 0.34)
				return Color(0.88, 0.16, 0.20)
	var blobs := [[9.0, 20.0, 7.0, 6.0], [16.0, 15.5, 8.0, 7.0], [23.0, 20.0, 7.0, 6.0],
		[12.0, 25.5, 7.0, 5.0], [20.0, 25.5, 7.0, 5.0], [16.0, 22.5, 8.0, 6.0]]
	if mid:
		blobs = [[11.0, 23.0, 6.0, 5.0], [21.0, 23.0, 6.0, 5.0], [16.0, 19.0, 6.5, 5.5], [16.0, 26.5, 7.0, 4.5]]
	for b in blobs:
		if p_ell(x, y, b[0], b[1], b[2], b[3]):
			if n(x / 2, y / 2, 319) > 0.80:
				return Color(0.30, 0.50, 0.26) # leaf fleck
			return Color(0.16, 0.34, 0.20) if n(x, y, 320) > 0.35 else Color(0.22, 0.28, 0.24)
	return Color(0, 0, 0, 0)

static func plant_sage(mid: bool, x: int, y: int) -> Color:
	# Herb: silvery opposite leaf pairs on upright stems, lavender spikes.
	for cx in [9.0, 16.0, 23.0]:
		if not mid:
			for sy in [4.5, 6.5, 8.5, 10.5]:
				var sx: float = cx + (1.3 if int(sy) % 4 == 0 else -1.3)
				if p_dot(x, y, sx, sy, 1.35):
					return Color(0.62, 0.52, 0.88)
		var leaf_rx := 3.7 if mid else 4.6
		for ly in [13.0, 18.0, 23.0, 27.5]:
			var yy: float = ly + (1.6 if cx == 16.0 else 0.0)
			if p_leaf(x, y, cx - 3.4, yy, leaf_rx, 1.75, -38.0) \
					or p_leaf(x, y, cx + 3.4, yy, leaf_rx, 1.75, 38.0):
				if absf(y - yy + absf(x - cx) * 0.45) < 0.8:
					return Color(0.72, 0.82, 0.66) # pale midrib
				return Color(0.52, 0.66, 0.52) if not mid else Color(0.44, 0.66, 0.42)
	for cx in [9.0, 16.0, 23.0]:
		if p_seg(x, y, cx, 31.0, cx, 4.0 if not mid else 11.0, 0.85):
			return Color(0.45, 0.58, 0.44)
	return Color(0, 0, 0, 0)

static func plant_mandrake(mid: bool, x: int, y: int) -> Color:
	# Sorcery: wrinkled dark leaves, pale forked root figure, glow rim.
	if not mid:
		if p_dot(x, y, 14.9, 21.8, 0.6) or p_dot(x, y, 17.1, 21.8, 0.6):
			return Color(0.10, 0.08, 0.10) # eyes
		if p_dot(x, y, 16.0, 21.6, 2.9) or p_ell(x, y, 16.0, 26.8, 2.6, 4.0) \
				or p_seg(x, y, 14.0, 24.5, 10.0, 27.5, 1.05) \
				or p_seg(x, y, 18.0, 24.5, 22.0, 27.5, 1.05) \
				or p_seg(x, y, 15.0, 29.5, 12.8, 31.5, 1.0) \
				or p_seg(x, y, 17.0, 29.5, 19.2, 31.5, 1.0):
			return Color(0.82, 0.68, 0.48) if n(x, y, 323) > 0.3 else Color(0.68, 0.54, 0.36)
		if p_ell(x, y, 16.0, 25.5, 4.6, 6.8):
			return Color(0.62, 0.92, 0.78) # eerie glow rim behind the root
	elif p_ell(x, y, 16.0, 29.0, 2.1, 2.6):
		return Color(0.78, 0.64, 0.44)
	var shrink := 0.78 if mid else 1.0
	if p_leaf(x, y, 8.0, 16.0, 8.0 * shrink, 3.4, -36.0) \
			or p_leaf(x, y, 24.0, 16.0, 8.0 * shrink, 3.4, 36.0) \
			or p_leaf(x, y, 10.0, 23.5, 6.5 * shrink, 3.0, -16.0) \
			or p_leaf(x, y, 22.0, 23.5, 6.5 * shrink, 3.0, 16.0) \
			or p_leaf(x, y, 16.0, 11.5, 7.0 * shrink, 3.1, -90.0):
		return Color(0.24, 0.42, 0.30) if (x + y) % 4 != 0 else Color(0.32, 0.30, 0.40)
	return Color(0, 0, 0, 0)

static func plant_moonpetal(mid: bool, x: int, y: int) -> Color:
	# Flower: white-blue crescent petals, gold heart, pale glow sparkle.
	var blooms := [[8.0, 11.0], [16.0, 7.5], [24.0, 11.0]]
	for b in blooms:
		if mid:
			if p_ell(x, y, b[0], b[1] + 2.0, 2.0, 3.6):
				return Color(0.78, 0.86, 0.98) if y < b[1] + 3.5 else Color(0.42, 0.62, 0.44)
			continue
		if p_dot(x, y, b[0], b[1], 1.6):
			return Color(0.98, 0.82, 0.38)
		for ang in [-90.0, -30.0, 30.0, 90.0, 150.0, 210.0]:
			var dir := Vector2.RIGHT.rotated(deg_to_rad(ang))
			var pc := Vector2(b[0], b[1]) + dir * 3.4
			if p_leaf(x, y, pc.x, pc.y, 3.4, 1.65, ang):
				var d := Vector2(x - b[0], y - b[1]).length()
				return Color(0.94, 0.96, 1.0) if d < 5.2 else Color(0.66, 0.78, 0.98)
		var ring := Vector2(x - b[0], y - b[1]).length()
		if ring > 6.5 and ring < 7.2 and n(x, y, 327) > 0.72:
			return Color(0.72, 0.85, 1.0) # glow halo flecks
	for b in blooms:
		if p_seg(x, y, b[0], 31.0, b[0], b[1] + 3.0, 0.8):
			return Color(0.52, 0.68, 0.52)
	if p_leaf(x, y, 7.0, 25.0, 5.5, 2.0, -26.0) or p_leaf(x, y, 25.0, 25.0, 5.5, 2.0, 26.0) \
			or p_leaf(x, y, 16.0, 27.5, 6.0, 2.0, 0.0):
		return Color(0.50, 0.68, 0.54) # silvery leaves
	return Color(0, 0, 0, 0)

static func plant_nightshade(mid: bool, x: int, y: int) -> Color:
	# Sorcery: twisted dark stems, violet bells, glossy black berries.
	if not mid:
		for bp in [[13.5, 23.5], [20.0, 24.5], [17.5, 17.0]]:
			if p_dot(x, y, bp[0] - 0.7, bp[1] - 0.7, 0.6):
				return Color(0.92, 0.90, 1.0)
			if p_dot(x, y, bp[0], bp[1], 2.3):
				return Color(0.22, 0.14, 0.34)
		for bp in [[9.5, 14.5], [22.5, 12.5]]:
			if p_ell(x, y, bp[0], bp[1] + 2.6, 3.0, 1.5):
				return Color(0.66, 0.44, 0.96) # bell skirt, glow violet
			if p_ell(x, y, bp[0], bp[1], 2.4, 3.1):
				return Color(0.48, 0.30, 0.78)
			if p_dot(x, y, bp[0], bp[1] + 3.4, 0.8):
				return Color(0.95, 0.88, 0.60)
	elif p_ell(x, y, 10.0, 15.0, 1.8, 2.6) or p_ell(x, y, 22.0, 13.0, 1.8, 2.6):
		return Color(0.44, 0.32, 0.66)
	if p_leaf(x, y, 8.5, 20.0, 6.0, 2.5, -30.0) or p_leaf(x, y, 23.5, 18.0, 6.0, 2.5, 30.0) \
			or p_leaf(x, y, 10.5, 11.0, 5.0, 2.2, -48.0) or p_leaf(x, y, 21.5, 9.5, 5.0, 2.2, 48.0) \
			or p_leaf(x, y, 16.0, 27.0, 6.5, 2.6, 0.0):
		return Color(0.22, 0.38, 0.28) if (x - y) % 5 != 0 else Color(0.34, 0.28, 0.44)
	# Twisted stem: zigzag, never straight.
	var pts := [[16.0, 31.0], [13.0, 25.0], [18.0, 20.0], [14.0, 14.0], [17.0, 8.0]]
	for i in pts.size() - 1:
		if p_seg(x, y, pts[i][0], pts[i][1], pts[i + 1][0], pts[i + 1][1], 1.1):
			return Color(0.30, 0.20, 0.34)
	return Color(0, 0, 0, 0)

static func plant_gravebloom(mid: bool, x: int, y: int) -> Color:
	# Flower: big blood-red bloom, near-black heart, grey-green leaves.
	if mid:
		if p_ell(x, y, 16.0, 12.5, 3.1, 4.4):
			return Color(0.78, 0.22, 0.24) if y < 13.5 else Color(0.42, 0.54, 0.40)
	else:
		if p_dot(x, y, 16.0, 9.5, 2.6):
			return Color(0.98, 0.78, 0.30) if int(Vector2(x - 16, y - 9.5).length() * 2.0) % 2 == 0 \
				and Vector2(x - 16, y - 9.5).length() > 1.7 else Color(0.14, 0.08, 0.16)
		if p_leaf(x, y, 10.5, 6.5, 5.2, 3.4, -32.0) or p_leaf(x, y, 21.5, 6.5, 5.2, 3.4, 32.0) \
				or p_leaf(x, y, 11.5, 12.5, 5.0, 3.2, 26.0) or p_leaf(x, y, 20.5, 12.5, 5.0, 3.2, -26.0):
			var d := Vector2(x - 16, y - 9.5).length()
			if d > 7.6:
				return Color(1.0, 0.42, 0.38) # glow-tint petal rim
			return Color(0.84, 0.18, 0.22) if d > 4.2 else Color(0.58, 0.12, 0.20)
	if p_leaf(x, y, 8.5, 26.0, 6.5, 3.0, -20.0) or p_leaf(x, y, 23.5, 26.0, 6.5, 3.0, 20.0) \
			or p_leaf(x, y, 16.0, 28.5, 7.0, 2.8, 0.0):
		return Color(0.42, 0.56, 0.44) if (x + y) % 4 != 0 else Color(0.34, 0.46, 0.38)
	if p_seg(x, y, 16.0, 31.0, 14.0, 24.0, 1.15) or p_seg(x, y, 14.0, 24.0, 17.0, 17.0, 1.15) \
			or p_seg(x, y, 17.0, 17.0, 16.0, 12.0, 1.15):
		return Color(0.40, 0.52, 0.40)
	return Color(0, 0, 0, 0)

static func plant_emberroot(mid: bool, x: int, y: int) -> Color:
	# Sorcery: charred twisted root, glowing cracks, flame bloom.
	if not mid:
		if p_leaf(x, y, 16.0, 7.5, 5.6, 2.2, -90.0):
			return Color(1.0, 0.82, 0.30) if p_leaf(x, y, 16.0, 8.5, 3.8, 1.3, -90.0) \
				else Color(0.98, 0.48, 0.12)
		if p_leaf(x, y, 11.5, 10.0, 4.2, 1.8, -55.0) or p_leaf(x, y, 20.5, 10.0, 4.2, 1.8, 55.0):
			return Color(0.95, 0.42, 0.10)
		if y < 6 and x > 7 and x < 25 and n(x, y, 331) > 0.95:
			return Color(1.0, 0.70, 0.25) # rising sparks
	elif p_ell(x, y, 16.0, 11.0, 2.0, 3.0):
		return Color(0.92, 0.44, 0.14) if y < 11.5 else Color(0.30, 0.20, 0.16)
	# Glowing cracks along the charred root.
	var cracks := [[16.0, 30.0, 14.5, 22.0], [14.5, 22.0, 16.8, 14.5],
		[15.0, 24.0, 9.0, 19.0], [15.8, 21.0, 23.0, 18.0]]
	for cr in cracks:
		if p_seg(x, y, cr[0], cr[1], cr[2], cr[3], 0.55 if not mid else 0.42):
			return Color(1.0, 0.55, 0.14) if not mid else Color(0.85, 0.36, 0.12)
	var roots := [[16.0, 31.0, 14.0, 22.0], [14.0, 22.0, 17.0, 13.0],
		[14.6, 24.0, 8.0, 18.0], [15.4, 21.0, 24.0, 17.0],
		[16.0, 31.0, 10.0, 30.0], [16.0, 31.0, 22.0, 30.0]]
	for rt in roots:
		if p_seg(x, y, rt[0], rt[1], rt[2], rt[3], 1.9):
			return Color(0.16, 0.12, 0.11) if n(x, y, 333) > 0.3 else Color(0.26, 0.20, 0.17)
	if p_leaf(x, y, 8.0, 25.0, 5.5, 2.2, -24.0) or p_leaf(x, y, 24.0, 25.0, 5.5, 2.2, 24.0):
		return Color(0.44, 0.46, 0.42) # ash-grey leaves
	return Color(0, 0, 0, 0)

## Headless checks: every plant tile paints a real silhouette, species
## differ from each other, mid differs from mature, and each signature
## colour (golden grain, orange root, red berries, glow hues) is present.
static func plant_selftest() -> Array:
	var failures: Array = []
	var species := ["rye", "rootveg", "tuber", "cabbage", "berry", "sage",
		"mandrake", "moonpetal", "nightshade", "gravebloom", "emberroot"]
	var signature := {
		"rye": func(c: Color) -> bool: return c.r > 0.75 and c.g > 0.5 and c.b < 0.35,
		"rootveg": func(c: Color) -> bool: return c.r > 0.8 and c.g > 0.3 and c.g < 0.62 and c.b < 0.25,
		"berry": func(c: Color) -> bool: return c.r > 0.7 and c.g < 0.3 and c.b < 0.3,
		"moonpetal": func(c: Color) -> bool: return c.r > 0.8 and c.g > 0.8 and c.b > 0.85,
		"gravebloom": func(c: Color) -> bool: return c.r > 0.65 and c.g < 0.35 and c.b < 0.35,
		"emberroot": func(c: Color) -> bool: return c.r > 0.8 and c.g > 0.35 and c.b < 0.3,
		"nightshade": func(c: Color) -> bool: return c.b > 0.55 and c.b > c.r + 0.15,
	}
	var hashes := {}
	for tile in ["crop_young"] + species.map(func(s: String) -> String: return "crop_" + s) \
			+ species.map(func(s: String) -> String: return "crop_" + s + "_mid"):
		if tile not in TEXTURE_NAMES:
			failures.append("plant tile missing from atlas: " + tile)
			continue
		var opaque := 0
		var hash_v := 0
		var sig_hits := 0
		var key: String = tile.trim_prefix("crop_").trim_suffix("_mid")
		for y in TILE:
			for x in TILE:
				var c := paint_plant_pixel(tile, x, y)
				if c.a > 0.5:
					opaque += 1
					hash_v = (hash_v * 31 + x * 7 + y * 13 + int(c.r * 255.0)) & 0x7fffffff
					if signature.has(key) and not tile.ends_with("_mid") \
							and signature[key].call(c):
						sig_hits += 1
		if opaque < 90 or opaque > 800:
			failures.append("plant tile %s silhouette %d px" % [tile, opaque])
		if hashes.has(hash_v):
			failures.append("plant tile %s duplicates %s" % [tile, hashes[hash_v]])
		hashes[hash_v] = tile
		if signature.has(key) and not tile.ends_with("_mid") and sig_hits < 12:
			failures.append("plant %s signature colour only %d px" % [key, sig_hits])
	return failures
