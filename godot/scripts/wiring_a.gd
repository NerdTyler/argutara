class_name WiringA
extends RefCounted
## Lane A live wiring (v0.23.42 base): connects five previously
## module-only systems into live gameplay. main.gd owns the world;
## this file owns the glue. Every main.gd touch is listed in
## docs/WIRING_A.md.
##
## 1. Citizen schedules -> ECS citizens seeded from SiteGen rosters
##    are registered in CitizenSchedules and driven to their
##    schedule anchor (home/work/market/tavern/plaza/shelter);
##    visible bodies are the existing reconcile_citizen_bodies
##    villager mobs, whose mob-BT wander is suppressed here so the
##    schedule position is what the player sees.
## 2. Flora content -> ContentPacks biome flora is stamped into
##    generated chunks (deterministic per seed/column, player
##    edits always win) using existing plant/tree blocks; the
##    look-at label names the species.
## 3. Localization es/zh -> bound menu/pause/HUD controls re-text
##    on language change (LocalizationTables + localization.gd +
##    the small EXTRA_UI table below for strings the tables lack).
## 4. Tutorial quests -> HUD objective tracker (top-left) fed by
##    TutorialQuests; real gameplay actions advance it; coin
##    rewards claim through claim_reward as an explicit starter
##    grant (no burned money: source is the named starter grant).
## 5. Biome ambience -> BiomeAmbience.resolve_mix drives actual
##    AudioStreamPlayers: bed + weather + tension loops (synth
##    loop beds from world_life.gd, mapped by cue) crossfaded via
##    step_mix, plus timed scatter one-shots synthesized here.
##
## Rulings honored: MIT/clean-room only, infinite map (all flora
## and citizen anchors are coordinate-derived, nothing stored per
## chunk), no fake LOD, Director stays OFF (never enabled here),
## tax/no-burn untouched, bosses deferred (none added).

const CitizenSched := preload("res://scripts/citizen_schedules.gd")
const ContentPacksMod := preload("res://scripts/content_packs.gd")
const LocTables := preload("res://scripts/localization_tables.gd")
const L10n := preload("res://scripts/localization.gd")
const WorldLifeMod := preload("res://scripts/world_life.gd")
const TutorialMod := preload("res://scripts/tutorial_quests.gd")
const BiomeAmbMod := preload("res://scripts/biome_ambience.gd")
const EcsMod := preload("res://scripts/ecs_rtsim.gd")

# Block ids mirrored from main.gd (stamp targets only; main stays
# the authority if these ever move).
const B_AIR := 0
const B_GRASS := 1
const B_DIRT := 2
const B_LOG := 4
const B_LEAVES := 5
const B_SAND := 6
const B_SNOW := 12
const B_MUD := 13
const B_ASHEN_CLAY := 14
const B_EMBER := 8
const B_ASHSTONE := 26
const B_GRAVESLATE := 28
const B_DARK_LOG := 16
const B_DARK_LEAVES := 17
const B_THORNBUSH := 18
const B_OAK_LOG := 29
const B_OAK_LEAVES := 30
const B_SNOW_LEAVES := 31
const B_CROP_BASE := 40 # + species*3 + stage; mature = +2
const B_LANTERN := 77
const B_CONDUIT := 85
const B_WATER := 95
const B_KELP := 98
const B_CORAL := 99
const ITEM_COIN := 310
const CHUNK := 16
const HEIGHT := 64
const SEA_LEVEL := 23

# SiteGen professions -> CitizenSchedules roles.
const ROLE_MAP := {
	"farmer": "farmer", "smith": "blacksmith", "miller": "farmer",
	"herbalist": "farmer", "hunter": "farmer", "priest": "priest",
	"merchant": "merchant", "guard": "guard", "miner": "farmer",
	"fisher": "farmer", "carpenter": "builder",
	"innkeeper": "merchant", "blacksmith": "blacksmith",
	"builder": "builder", "scribe": "scribe", "mayor": "mayor",
}

# Exact English UI text -> LocalizationTables key.
const UI_KEYS := {
	"Settings": "menu.settings",
	"Options": "menu.settings",
	"Language": "menu.language",
	"Controls": "menu.controls",
	"Audio": "menu.audio",
	"Video": "menu.video",
	"Accessibility": "menu.accessibility",
	"Back to Game": "menu.resume",
	"Save World": "menu.save",
	"Quit to Title": "menu.quit",
}

# UI strings the tables do not carry yet (original UI text;
# es / zh-CN / zh-TW authored for this lane).
const EXTRA_UI := {
	"Singleplayer": {"es": "Un jugador", "zh-CN": "单人游戏",
		"zh-TW": "單人遊戲"},
	"Multiplayer": {"es": "Multijugador", "zh-CN": "多人游戏",
		"zh-TW": "多人遊戲"},
	"Relay Worlds": {"es": "Mundos relay", "zh-CN": "中继世界",
		"zh-TW": "中繼世界"},
	"Party Modes": {"es": "Modos de fiesta", "zh-CN": "派对模式",
		"zh-TW": "派對模式"},
	"Quit Game": {"es": "Salir del juego", "zh-CN": "退出游戏",
		"zh-TW": "離開遊戲"},
	"Game Menu": {"es": "Menú del juego", "zh-CN": "游戏菜单",
		"zh-TW": "遊戲選單"},
	"World Options": {"es": "Opciones del mundo",
		"zh-CN": "世界选项", "zh-TW": "世界選項"},
	"Save & Exit to Title": {"es": "Guardar y salir al título",
		"zh-CN": "保存并返回标题", "zh-TW": "儲存並返回標題"},
	"Exit World Without Saving": {
		"es": "Salir del mundo sin guardar",
		"zh-CN": "不保存退出世界", "zh-TW": "不儲存離開世界"},
	"Disconnect": {"es": "Desconectarse", "zh-CN": "断开连接",
		"zh-TW": "中斷連線"},
	"Advancements": {"es": "Progresos", "zh-CN": "进度",
		"zh-TW": "進度"},
	"Statistics": {"es": "Estadísticas", "zh-CN": "统计",
		"zh-TW": "統計"},
	"Back": {"es": "Atrás", "zh-CN": "返回", "zh-TW": "返回"},
	"Objective": {"es": "Objetivo", "zh-CN": "目标",
		"zh-TW": "目標"},
	"Tutorial complete": {"es": "Tutorial completado",
		"zh-CN": "教程完成", "zh-TW": "教學完成"},
	"Select World": {"es": "Seleccionar mundo",
		"zh-CN": "选择世界", "zh-TW": "選擇世界"},
	"Play Selected World": {"es": "Jugar el mundo seleccionado",
		"zh-CN": "游玩所选世界", "zh-TW": "遊玩所選世界"},
	"Create New World": {"es": "Crear mundo nuevo",
		"zh-CN": "创建新世界", "zh-TW": "建立新世界"},
	"Edit": {"es": "Editar", "zh-CN": "编辑", "zh-TW": "編輯"},
	"Delete": {"es": "Eliminar", "zh-CN": "删除",
		"zh-TW": "刪除"},
	"Cancel": {"es": "Cancelar", "zh-CN": "取消",
		"zh-TW": "取消"},
	"Chat": {"es": "Chat", "zh-CN": "聊天", "zh-TW": "聊天"},
	"Inventory": {"es": "Inventario", "zh-CN": "物品栏",
		"zh-TW": "物品欄"},
	"Crafting": {"es": "Fabricación", "zh-CN": "合成",
		"zh-TW": "合成"},
	"Chest": {"es": "Cofre", "zh-CN": "箱子", "zh-TW": "箱子"},
	"Hotbar": {"es": "Barra rápida", "zh-CN": "快捷栏",
		"zh-TW": "快捷欄"},
	"Search…": {"es": "Buscar…", "zh-CN": "搜索…",
		"zh-TW": "搜尋…"},
}

var host: Node = null
var schedules = CitizenSched.new()
var packs = ContentPacksMod.new()
var locale := "en"
var _bound: Array = [] # {node: Control, en: String}
var _bound_ids: Dictionary = {}
var objective_label: Label = null
var _citizen_by_ecs: Dictionary = {} # ecs_id -> citizen_id
var _citizen_key: Dictionary = {} # citizen_id -> activity|anchor
var _amb_scatter_players: Array = []
var _amb_players: Dictionary = {} # layer -> AudioStreamPlayer
var _amb_cues: Dictionary = {} # layer -> cue_id
var _amb_mix: Dictionary = {}
var _amb_scatter_left: Dictionary = {} # cue_id -> seconds
var _amb_caption_state: Array = []
var _scatter_cache: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _last_biome_key := ""


func setup(host_node: Node) -> void:
	host = host_node
	_rng.randomize()
	locale = str(host.get("language")) if host else "en"
	if host and host.is_inside_tree() \
			and str(host.get("mode")) != "server":
		objective_label = Label.new()
		objective_label.name = "TutorialObjective"
		objective_label.position = Vector2(16, 120)
		objective_label.custom_minimum_size = Vector2(340, 0)
		objective_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		objective_label.add_theme_font_size_override("font_size", 15)
		objective_label.add_theme_color_override("font_color",
			Color(1.0, 0.92, 0.7))
		objective_label.add_theme_color_override(
			"font_shadow_color", Color.BLACK)
		objective_label.add_theme_constant_override(
			"shadow_offset_x", 1)
		objective_label.add_theme_constant_override(
			"shadow_offset_y", 1)
		objective_label.visible = false
		host.add_child(objective_label)
	if host:
		bind_ui(host)
		apply_locale(locale)
		refresh_objective()


# ---------------------------------------------------------------------------
# 3. Localization: bind live controls, re-text on language change
# ---------------------------------------------------------------------------

static func ui_text(en_text: String, loc: String) -> String:
	if loc == "" or loc == "en":
		return en_text
	if UI_KEYS.has(en_text):
		var key := str(UI_KEYS[en_text])
		# zh-TW: tables carry Simplified zh only; EXTRA/L10n first.
		if loc != "zh-TW":
			var translated := LocTables.tr_key(key, loc)
			if translated != key:
				return translated
	if EXTRA_UI.has(en_text):
		var row: Dictionary = EXTRA_UI[en_text]
		if row.has(loc):
			return str(row[loc])
		if loc.begins_with("zh") and row.has("zh-CN"):
			return str(row["zh-CN"])
		if loc.begins_with("es") and row.has("es"):
			return str(row["es"])
	# Legacy small table (play/party/world/inventory/chat/save...).
	var legacy := {"Singleplayer": "play", "Party Modes": "party",
		"Chat": "chat", "Save World": "save", "Quit Game": "quit"}
	if legacy.has(en_text) and loc in L10n.LANGUAGES:
		return L10n.tr_key(loc, str(legacy[en_text]))
	return en_text


func bind_ui(root: Node) -> int:
	## Walk a control tree once per node; remember the English
	## text of every Button/Label/CheckBox we can translate.
	## Dynamic labels (counts, names) never match exactly, so
	## they are left alone.
	var added := 0
	var stack: Array = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for child in node.get_children():
			stack.append(child)
		if node == objective_label:
			continue
		if not (node is Button or node is Label \
				or node is CheckBox):
			continue
		var text := str(node.get("text"))
		if text == "" or _bound_ids.has(node.get_instance_id()):
			continue
		if not UI_KEYS.has(text) and not EXTRA_UI.has(text):
			continue
		_bound_ids[node.get_instance_id()] = true
		_bound.append({"node": node, "en": text})
		added += 1
	return added


func apply_locale(loc: String) -> int:
	locale = loc if loc != "" else "en"
	var changed := 0
	for entry in _bound:
		var node: Node = entry["node"]
		if node == null or not is_instance_valid(node):
			continue
		var want := ui_text(str(entry["en"]), locale)
		if str(node.get("text")) != want:
			node.set("text", want)
			changed += 1
	refresh_objective()
	return changed


# ---------------------------------------------------------------------------
# 1. Citizen schedules -> ECS destinations -> visible bodies
# ---------------------------------------------------------------------------

static func schedule_role(job: String) -> String:
	return str(ROLE_MAP.get(job.strip_edges().to_lower(), "farmer"))


func register_citizen(ecs_id: int, citizen: Dictionary, job: String,
		center: Vector2i, home_xz: Vector2i, work_xz: Vector2i,
		site: Dictionary) -> Dictionary:
	var cid := "ecs:%d" % ecs_id
	var anchors := {
		"home": home_xz,
		"work": work_xz,
		"market": center + Vector2i(6, -4),
		"tavern": center + Vector2i(-6, 4),
		"plaza": center,
		"shelter": home_xz,
	}
	var res: Dictionary = schedules.register_citizen(cid,
		str(citizen.get("name", "Citizen")), schedule_role(job),
		str(site.get("faction", "")), anchors,
		{"village_id": str(site.get("id", ""))})
	if bool(res.get("ok", false)):
		_citizen_by_ecs[ecs_id] = cid
		schedules.on_promote(cid, 720)
	return res


func citizen_intent(ecs_id: int, bt_intent: String) -> String:
	## Behavior tree keeps urgent intents (flee/eat/combat);
	## routine movement belongs to the schedule, so the tree's
	## work/idle/go_home/sleep decisions do not fight it.
	if not _citizen_by_ecs.has(ecs_id):
		return bt_intent
	if bt_intent in ["flee", "eat", "engage", "respond_alarm",
			"call_backup"]:
		return bt_intent
	return "" # set_intent("") is a no-op in ecs_rtsim


func citizen_tick(minute_of_day: int) -> int:
	## Drive every registered citizen to its schedule anchor.
	## Called from update_live_systems BEFORE ecs.tick, so the
	## ECS path/movement step executes the destination this tick
	## and reconcile_citizen_bodies puts the body there.
	if host == null:
		return 0
	var ecs = host.get("ecs")
	if ecs == null:
		return 0
	return drive_citizens(ecs, minute_of_day,
		Callable(host, "height_at_local"))


func drive_citizens(ecs, minute_of_day: int,
		height_fn: Callable) -> int:
	var driven := 0
	for ecs_id in _citizen_by_ecs.keys():
		var id := int(ecs_id)
		if not ecs.exists(id):
			continue
		var cid := str(_citizen_by_ecs[ecs_id])
		var target: Dictionary = schedules.resolve_target(cid,
			minute_of_day)
		if not bool(target.get("ok", false)):
			continue
		var activity := str(target["activity"])
		var anchor_xz: Vector2i = target["target_pos"]
		var dest := Vector3(anchor_xz.x + 0.5,
			float(height_fn.call(anchor_xz.x, anchor_xz.y)) + 1.0,
			anchor_xz.y + 0.5)
		var job: Dictionary = ecs.get_component(id, "job")
		var pos: Vector3 = ecs.get_component(id, "position") \
			.get("pos", Vector3.ZERO)
		var key := activity + "|" + str(target["anchor_key"])
		var changed := str(_citizen_key.get(cid, "")) != key
		var state := str(job.get("state", "idle"))
		# Urgent BT states finish first; schedule re-asserts after.
		if state == "eating" or str(job.get("dest_kind", "")) \
				in ["flee", "combat"]:
			continue
		var at_dest := pos.distance_to(dest) < 1.2
		if not changed and state in ["travel", "working",
				"sleeping"] and (at_dest or state == "travel"):
			driven += 1
			continue
		_citizen_key[cid] = key
		job["sched_activity"] = activity
		job["sched_anchor"] = str(target["anchor_key"])
		job["dest"] = dest
		job["progress"] = 0.0
		job["travel_left"] = pos.distance_to(dest) \
			/ maxf(float(job.get("speed", 1.4)), 0.1)
		if activity == CitizenSched.ACT_SLEEP:
			job["dest_kind"] = "home"
			job["current"] = {}
			job["intent"] = "sleep"
			job["state"] = "sleeping" if at_dest else "travel"
		else:
			# dest_kind "task" + a long current task: arrival
			# parks in "working" at the anchor and the ECS
			# work-hours default cannot send them home early.
			job["dest_kind"] = "task"
			job["current"] = {"kind": activity, "target": dest,
				"duration": 86400.0, "produce": 0}
			job["intent"] = activity
			job["state"] = "working" if at_dest else "travel"
		if not at_dest:
			ecs.request_path(id, dest, 1)
		driven += 1
	return driven


func citizen_body_tick(mob: Dictionary, delta: float) -> bool:
	## Visible-body guard for update_mobs: a schedule citizen's
	## mob node follows the ECS position (set by reconcile), with
	## facing/walk animation from actual movement. Returns true
	## when the mob is a citizen body and mob-BT wander must skip.
	var ecs_id := int(mob.get("ecs_id", -1))
	if ecs_id < 0 or not _citizen_by_ecs.has(ecs_id):
		return false
	var pos: Vector3 = mob["pos"]
	var last: Vector3 = mob.get("sched_last_pos", pos)
	var vel := (pos - last) / maxf(delta, 0.001)
	mob["sched_last_pos"] = pos
	mob["vel"] = vel
	var node: Node3D = mob["node"]
	var visual_y := float(mob.get("visual_y", pos.y))
	visual_y = lerpf(visual_y, pos.y, clampf(delta * 10.0, 0.0, 1.0))
	mob["visual_y"] = visual_y
	node.position = Vector3(pos.x, visual_y, pos.z)
	var flat := Vector3(vel.x, 0.0, vel.z)
	if flat.length() > 0.05:
		mob["yaw"] = atan2(flat.x, flat.z) + PI
	node.rotation.y = float(mob.get("yaw", 0.0))
	if host and host.has_method("animate_mob"):
		host.call("animate_mob", mob, delta, flat.length())
	return true


# ---------------------------------------------------------------------------
# 2. Flora content -> worldgen placement
# ---------------------------------------------------------------------------

static func flora_biome_key(biome: int, height: int,
		dimension: String) -> String:
	## main.gd biome ints: 0 pine, 1 plains, 2 desert(ashland),
	## 3 tundra, 4 swamp, 5 darkwood. Coast/highland are derived
	## from height so all eight content biomes occur on the
	## infinite map; emberdeep/hollow are dimensions.
	if dimension in ["emberdeep", "hollow"]:
		return dimension
	if height >= 44:
		return "highland"
	if height <= SEA_LEVEL + 1 and biome in [0, 1]:
		return "coast"
	match biome:
		1:
			return "realm_plains"
		2:
			return "ashland"
		3:
			return "taiga"
		4:
			return "marsh"
		5:
			return "hollow"
		_:
			return "taiga"


static func hash01(seed_value: int, x: int, z: int,
		salt: int) -> float:
	var h: int = seed_value ^ (x * 6364136223846793005) \
		^ (z * 1442695040888963407) ^ (salt * 2685821657736338717)
	h = h * 6364136223846793005
	h = h ^ ((h >> 29) & 34359738367)
	h = h * 1442695040888963407
	h = h ^ ((h >> 32) & 4294967295)
	return float(h & 1048575) / 1048576.0


func flora_entry_at(seed_value: int, x: int, z: int,
		biome_key: String) -> Dictionary:
	## Deterministic species for a column, or {} for no flora.
	## Rarity-weighted pick from ContentPacks, then a rarity
	## density gate (trees sparser than herbs).
	if absi(x - 8) <= 7 and absi(z - 8) <= 7:
		return {} # spawn clearing, same rule as trees
	var entries: Array = packs.flora_for_biome(biome_key)
	if entries.is_empty():
		return {}
	var weights := {"common": 70.0, "uncommon": 22.0,
		"rare": 7.0, "relic": 1.0}
	var total := 0.0
	for e in entries:
		total += float(weights.get(str(e.get("rarity", "common")),
			10.0))
	var pick := hash01(seed_value, x, z, 9101) * total
	var chosen: Dictionary = entries[0]
	for e in entries:
		pick -= float(weights.get(str(e.get("rarity", "common")),
			10.0))
		if pick <= 0.0:
			chosen = e
			break
	var density: float = float({"common": 0.030, "uncommon": 0.018,
		"rare": 0.008, "relic": 0.003}.get(
		str(chosen.get("rarity", "common")), 0.01))
	if str(chosen.get("kind", "")) == "tree":
		density *= 0.25
	if hash01(seed_value, x, z, 9102) >= float(density):
		return {}
	var out: Dictionary = chosen.duplicate(true)
	out["biome"] = biome_key
	return out


static func flora_block_for(entry: Dictionary,
		dimension: String = "realm") -> int:
	## Existing visible plant blocks per flora kind. Species
	## identity stays deterministic from the column (jade label),
	## the block is the growth form.
	match str(entry.get("kind", "")):
		"shrub":
			return B_THORNBUSH
		"aquatic":
			return B_KELP
		"fungus":
			return B_CORAL
		"moss":
			# Transform-stable per dimension (mirror/bridge parity).
			if dimension == "hollow":
				return B_GRAVESLATE
			if dimension == "emberdeep":
				return B_EMBER
			return B_DARK_LEAVES
		"tree":
			return B_LOG
		_:
			# grass/herb/flower/fern/reed: mature crop form,
			# species-of-block varies by flora id hash.
			var species := absi(str(entry.get("id", "")).hash()) % 11
			return B_CROP_BASE + species * 3 + 2


func stamp_flora(data: PackedByteArray, cx: int, cz: int,
		ctx: Dictionary) -> int:
	## Stamp flora into one generated chunk. ctx: {seed,
	## dimension, biome_fn(x,z)->int, height_fn(x,z)->int,
	## edits: Dictionary}. Only AIR (or WATER for aquatic) cells
	## above suitable ground are written, and any cell the
	## player edited is skipped, so builds/removals always win.
	var seed_value := int(ctx.get("seed", 0))
	var dimension := str(ctx.get("dimension", "realm"))
	var biome_fn: Callable = ctx["biome_fn"]
	var height_fn: Callable = ctx["height_fn"]
	var edits: Dictionary = ctx.get("edits", {})
	var placed := 0
	for lz in CHUNK:
		for lx in CHUNK:
			var wx := cx * CHUNK + lx
			var wz := cz * CHUNK + lz
			var height := int(height_fn.call(wx, wz))
			var biome_key := flora_biome_key(
				int(biome_fn.call(wx, wz)), height, dimension)
			var entry := flora_entry_at(seed_value, wx, wz,
				biome_key)
			if entry.is_empty():
				continue
			# Surface = highest suitable ground block in column.
			var ground_y := -1
			for y in range(HEIGHT - 2, 0, -1):
				var b := data[(y * CHUNK + lz) * CHUNK + lx]
				if b in [B_GRASS, B_DIRT, B_SAND, B_SNOW, B_MUD,
						B_ASHEN_CLAY, B_ASHSTONE, B_GRAVESLATE]:
					ground_y = y
					break
				if b != B_AIR and b != B_WATER and b != B_KELP:
					break # structure/canopy/etc: not a flora bed
			if ground_y < 0 or ground_y + 1 >= HEIGHT:
				continue
			var kind := str(entry.get("kind", ""))
			var plant_y := ground_y + 1
			var above := data[(plant_y * CHUNK + lz) * CHUNK + lx]
			if kind == "aquatic":
				if above != B_WATER or dimension == "hollow":
					continue
			elif above != B_AIR:
				continue
			if edits.has(Vector3i(wx, plant_y, wz)):
				continue
			if kind == "tree":
				if plant_y + 2 >= HEIGHT:
					continue
				var clear := true
				for dy in 3:
					if data[((plant_y + dy) * CHUNK + lz) \
							* CHUNK + lx] != B_AIR \
							or edits.has(Vector3i(wx,
								plant_y + dy, wz)):
						clear = false
				if not clear:
					continue
				var log_block := B_LOG
				var leaf_block := B_LEAVES
				# Dimension blocks are transform-stable, so the
				# mirror (stamp, then transform) and bridge
				# (transform, then stamp) paths agree byte-wise.
				if dimension == "emberdeep":
					log_block = B_GRAVESLATE
					leaf_block = B_EMBER
				elif dimension == "hollow":
					log_block = B_DARK_LOG
					leaf_block = B_GRAVESLATE
				elif biome_key in ["marsh", "hollow", "emberdeep"]:
					log_block = B_DARK_LOG
					leaf_block = B_DARK_LEAVES
				elif biome_key == "realm_plains" \
						or biome_key == "coast":
					log_block = B_OAK_LOG
					leaf_block = B_OAK_LEAVES
				elif biome_key == "taiga":
					leaf_block = B_SNOW_LEAVES
				data[(plant_y * CHUNK + lz) * CHUNK + lx] = log_block
				data[((plant_y + 1) * CHUNK + lz) * CHUNK + lx] \
					= log_block
				data[((plant_y + 2) * CHUNK + lz) * CHUNK + lx] \
					= leaf_block
				placed += 1
			else:
				data[(plant_y * CHUNK + lz) * CHUNK + lx] \
					= flora_block_for(entry, dimension)
				placed += 1
	return placed


func flora_label_at(seed_value: int, x: int, z: int, biome: int,
		height: int, dimension: String, block: int) -> String:
	## Look-at species line, only on a plant-form block in a
	## column where worldgen would place that species.
	var entry := flora_entry_at(seed_value, x, z,
		flora_biome_key(biome, height, dimension))
	if entry.is_empty():
		return ""
	if block != flora_block_for(entry, dimension):
		return ""
	return "Flora: %s (%s, %s)" % [str(entry.get("name", "?")),
		str(entry.get("rarity", "common")),
		str(entry.get("reagent", ""))]


# ---------------------------------------------------------------------------
# 4. Tutorial quests -> HUD objective tracker
# ---------------------------------------------------------------------------

static func apply_tutorial_action(quests, actor: String,
		action: String, amount: int = 1) -> Dictionary:
	## Record + auto-claim. Coins come from the explicit starter
	## grant named in claim_reward opts (no burned money, no
	## silent mint: source is reported as "starter_grant").
	var res: Dictionary = quests.record_action(actor, action,
		amount)
	var coins := 0
	var completed: Array = res.get("completed", [])
	for qid in completed:
		var claim: Dictionary = quests.claim_reward(actor,
			str(qid), {actor: 0}, {"starter_grant": true})
		if bool(claim.get("ok", false)):
			coins += int(claim.get("coins", 0))
	return {"advanced": res.get("advanced", []),
		"completed": completed, "coins": coins}


func tutorial_actor() -> String:
	if host and host.has_method("claim_actor_id"):
		return str(host.call("claim_actor_id"))
	return "player"


func tutorial_action(action: String, amount: int = 1) -> Dictionary:
	if host == null:
		return {}
	var quests = host.get("tutorial_quests")
	if quests == null:
		return {}
	var actor := tutorial_actor()
	var res := apply_tutorial_action(quests, actor, action, amount)
	for qid in res.get("completed", []):
		var quest: Dictionary = TutorialMod.quest_by_id(str(qid))
		var msg := "%s: %s (+%d coin)" % [
			ui_text("Tutorial complete", locale),
			str(quest.get("title", qid)), int(res.get("coins", 0))]
		if host.has_method("toast"):
			host.call("toast", msg)
		if host.has_method("add_chat"):
			host.call("add_chat", msg)
	if int(res.get("coins", 0)) > 0 and host.has_method("gain_item"):
		host.call("gain_item", ITEM_COIN, int(res["coins"]))
		host.set("save_dirty", true)
	refresh_objective()
	return res


func tutorial_place(block: int) -> void:
	tutorial_action("place_block")
	if block == B_LANTERN:
		tutorial_action("light_hearth")
	if block == B_CONDUIT:
		tutorial_action("place_runewire")


func tutorial_command(parts: PackedStringArray) -> String:
	if host == null:
		return ""
	var quests = host.get("tutorial_quests")
	var actor := tutorial_actor()
	var sub := parts[1].to_lower() if parts.size() >= 2 else ""
	if sub == "skip":
		quests.skip_tutorial(actor)
		refresh_objective()
		return "Tutorial skipped. /tutorial reset to restart it."
	if sub == "reset":
		quests.reset_tutorial(actor)
		refresh_objective()
		return "Tutorial reset."
	var text := objective_text()
	return text if text != "" else \
		"Tutorial complete. /tutorial reset to run it again."


func objective_text() -> String:
	if host == null:
		return ""
	var quests = host.get("tutorial_quests")
	if quests == null:
		return ""
	var snap: Dictionary = quests.build_quest_ui_snapshot(
		tutorial_actor())
	if bool(snap.get("skipped", false)) \
			or str(snap.get("current_quest_id", "")) == "":
		return ""
	for row in snap.get("rows", []):
		if bool(row.get("is_current", false)):
			var hint := str(row.get("hint_pad", "")) \
				if not Input.get_connected_joypads().is_empty() \
				else str(row.get("hint_kbm", ""))
			return "%s %d/%d: %s (%d/%d)\n%s\n%s" % [
				ui_text("Objective", locale),
				int(row.get("index", 0)) + 1,
				int(snap.get("total_count", 12)),
				str(row.get("title", "")),
				int(row.get("progress", 0)),
				int(row.get("target", 1)),
				str(row.get("summary", "")), hint]
	return ""


func refresh_objective() -> void:
	if objective_label == null or not is_instance_valid(
			objective_label):
		return
	var show := host != null and bool(host.get("started")) \
		and str(host.get("mode")) not in ["menu", "server"]
	var pause_panel = host.get("pause_panel") if host else null
	if pause_panel is Control and pause_panel.visible:
		show = false
	var text := objective_text() if show else ""
	objective_label.text = text
	objective_label.visible = show and text != ""


# ---------------------------------------------------------------------------
# 5. Biome ambience -> audio playback
# ---------------------------------------------------------------------------

static func ambience_weather(weather: String,
		dimension: String) -> String:
	match weather.strip_edges().to_lower():
		"rain":
			return "rain"
		"storm":
			return "storm"
		"snow", "fog":
			return "fog"
		"ashfall":
			return "ashfall"
		_:
			return "ashfall" if dimension == "emberdeep" \
				else "clear"


static func cue_channel(cue_id: String) -> String:
	## BiomeAmbience cue -> world_life synth loop bed channel.
	var cue := cue_id.to_lower()
	if "rain" in cue:
		return "rain"
	if "storm" in cue or "thunder" in cue:
		return "thunder"
	if "surf" in cue or "wave" in cue or "tide" in cue \
			or "swell" in cue or "water" in cue or "kelp" in cue:
		return "water"
	if "cricket" in cue or "night" in cue or "hush" in cue \
			or "frog" in cue or "mire" in cue or "owl" in cue:
		return "night"
	if "hum" in cue or "rumble" in cue or "drone" in cue \
			or "echo" in cue or "tension" in cue \
			or "ember" in cue:
		return "rumble"
	if "cave" in cue or "underground" in cue:
		return "cave"
	if "grass" in cue or "lark" in cue or "clover" in cue \
			or "bird" in cue or "dawn" in cue:
		return "birds"
	return "wind"


func ambience_tick(delta: float, ctx: Dictionary) -> Dictionary:
	## ctx: {biome_key, minute, weather, dimension, corruption,
	## underground, volume (0..1), subtitles}. Returns the same
	## caption shape main.gd used from the old rig.
	var volume := clampf(float(ctx.get("volume", 0.8)), 0.0, 1.0)
	if host == null or volume <= 0.0 \
			or str(host.get("mode")) == "server":
		ambience_stop()
		return {"captions": [], "captions_changed":
			not _amb_caption_state.is_empty(), "mix": {}}
	var amb = host.get("biome_ambience")
	if amb == null:
		amb = BiomeAmbMod.new()
	var dimension := str(ctx.get("dimension", "realm"))
	var target: Dictionary = amb.resolve_mix(
		str(ctx.get("biome_key", "realm_plains")),
		int(ctx.get("minute", 720)),
		ambience_weather(str(ctx.get("weather", "clear")),
			dimension),
		float(ctx.get("corruption", 0.0)),
		bool(ctx.get("underground", false)))
	_amb_mix = BiomeAmbMod.step_mix(_amb_mix, target, delta, 2.5)
	var gain := float(_amb_mix.get("gain_db", -16.0)) \
		+ linear_to_db(maxf(volume, 0.0001))
	var pitch := clampf(float(_amb_mix.get("lowpass_hz", 12000.0))
		/ 12000.0, 0.55, 1.15)
	_play_layer("bed", str(target.get("bed_cue_id", "")), gain,
		pitch)
	_play_layer("weather", str(target.get("weather_cue_id", "")),
		gain - 3.0, pitch)
	_play_layer("tension", str(target.get("tension_cue_id", "")),
		float(_amb_mix.get("tension_db", -60.0)) \
		+ linear_to_db(maxf(volume, 0.0001)), 0.5)
	_scatter_tick(delta, target.get("scatter", []), gain)
	var captions: Array = []
	if bool(ctx.get("subtitles", true)):
		captions.append("[ambience: %s · %s]" % [
			str(target.get("biome_id", "")),
			str(target.get("bed_cue_id", "")).trim_prefix("amb:")])
	var changed := captions != _amb_caption_state
	_amb_caption_state = captions.duplicate()
	return {"captions": captions, "captions_changed": changed,
		"mix": target}


func _play_layer(layer: String, cue_id: String, gain_db: float,
		pitch: float) -> void:
	if cue_id == "" or gain_db <= -59.0:
		var existing: AudioStreamPlayer = _amb_players.get(layer)
		if existing and is_instance_valid(existing) \
				and existing.playing:
			existing.stop()
		_amb_cues[layer] = ""
		return
	var player: AudioStreamPlayer = _amb_players.get(layer)
	if player == null or not is_instance_valid(player):
		player = AudioStreamPlayer.new()
		player.name = "WiringAmbience_" + layer
		host.add_child(player)
		_amb_players[layer] = player
	if str(_amb_cues.get(layer, "")) != cue_id:
		_amb_cues[layer] = cue_id
		player.stream = WorldLifeMod.loop_stream(
			cue_channel(cue_id))
		if player.playing:
			player.stop()
	player.volume_db = gain_db
	player.pitch_scale = pitch
	if not player.playing and host.is_inside_tree():
		player.play()


func _scatter_tick(delta: float, scatter: Array,
		gain_db: float) -> void:
	for spec_v in scatter:
		var spec: Dictionary = spec_v
		var cue := str(spec.get("cue_id", ""))
		if cue == "":
			continue
		var left := float(_amb_scatter_left.get(cue, -1.0))
		if left < 0.0:
			left = _rng.randf_range(
				float(spec.get("interval_min_sec", 8.0)),
				float(spec.get("interval_max_sec", 20.0)))
		left -= delta
		if left <= 0.0:
			left = _rng.randf_range(
				float(spec.get("interval_min_sec", 8.0)),
				float(spec.get("interval_max_sec", 20.0)))
			_play_scatter(cue, gain_db - 10.0 + _rng.randf_range(
				-float(spec.get("volume_jitter_db", 3.0)),
				float(spec.get("volume_jitter_db", 3.0))),
				1.0 + _rng.randf_range(
					-float(spec.get("pitch_jitter", 0.08)),
					float(spec.get("pitch_jitter", 0.08))))
		_amb_scatter_left[cue] = left


func _play_scatter(cue_id: String, gain_db: float,
		pitch: float) -> void:
	if host == null or not host.is_inside_tree():
		return
	var player := AudioStreamPlayer.new()
	player.name = "WiringScatter"
	_amb_scatter_players.append(player)
	player.stream = scatter_stream(cue_id)
	player.volume_db = gain_db
	player.pitch_scale = pitch
	host.add_child(player)
	player.finished.connect(player.queue_free)
	player.play()


func scatter_stream(cue_id: String) -> AudioStreamWAV:
	## Original synthesized one-shot per cue (cached): a short
	## filtered-noise burst with a resonant partial, pitched by
	## cue hash so lark/owl/bubble/chime read differently.
	if _scatter_cache.has(cue_id):
		return _scatter_cache[cue_id]
	var rate := 22050
	var dur := 0.4
	var frames := int(rate * dur)
	var data := PackedByteArray()
	data.resize(frames * 2)
	var rng := RandomNumberGenerator.new()
	rng.seed = absi(cue_id.hash())
	var base_f := 350.0 + float(absi(cue_id.hash()) % 1800)
	var lp := 0.0
	for i in frames:
		var t := float(i) / rate
		lp += 0.35 * (rng.randf_range(-1.0, 1.0) - lp)
		var env := sin(PI * t / dur) * exp(-t * 6.0)
		var sample := (lp * 0.7 + sin(TAU * base_f * t
			+ sin(TAU * 9.0 * t) * 1.5) * 0.45) * env
		data.encode_s16(i * 2,
			clampi(int(sample * 15000.0), -32767, 32767))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.data = data
	_scatter_cache[cue_id] = stream
	return stream


func ambience_stop() -> void:
	for scatter_player in _amb_scatter_players:
		if is_instance_valid(scatter_player):
			scatter_player.stop()
			scatter_player.queue_free()
	_amb_scatter_players.clear()
	for layer in _amb_players.keys():
		var player: AudioStreamPlayer = _amb_players[layer]
		if player and is_instance_valid(player) and player.playing:
			player.stop()
	_amb_cues.clear()
	_amb_caption_state = []


# ---------------------------------------------------------------------------
# Per-tick glue (locale sync, objective, biome discovery)
# ---------------------------------------------------------------------------

func tick(_delta: float, ctx: Dictionary) -> void:
	if host == null:
		return
	var want_locale := str(host.get("language"))
	if want_locale != "" and want_locale != locale:
		bind_ui(host)
		apply_locale(want_locale)
	var biome_key := str(ctx.get("biome_key", ""))
	if biome_key != "":
		if _last_biome_key != "" and biome_key != _last_biome_key:
			tutorial_action("discover_biome")
		_last_biome_key = biome_key
	refresh_objective()


# ---------------------------------------------------------------------------
# Selftest (hermetic; no host, no disk)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool,
		message: String) -> void:
	if not condition:
		failures.append("wiring_a: " + message)


static func selftest() -> Array:
	var failures: Array = []
	var wiring = load("res://scripts/wiring_a.gd").new()

	# Localization actually switches, both directions.
	_expect(failures, ui_text("Settings", "es") == "Ajustes",
		"es Settings")
	_expect(failures, ui_text("Settings", "zh-CN") == "设置",
		"zh Settings")
	_expect(failures, ui_text("Singleplayer", "es") == "Un jugador",
		"es Singleplayer")
	_expect(failures, ui_text("Singleplayer", "zh-TW") == "單人遊戲",
		"zh-TW Singleplayer")
	_expect(failures, ui_text("Settings", "en") == "Settings",
		"en Settings")
	var root := VBoxContainer.new()
	var btn := Button.new()
	btn.text = "Settings"
	root.add_child(btn)
	wiring.bind_ui(root)
	wiring.apply_locale("es")
	_expect(failures, btn.text == "Ajustes", "bound button es")
	wiring.apply_locale("zh-CN")
	_expect(failures, btn.text == "设置", "bound button zh")
	wiring.apply_locale("en")
	_expect(failures, btn.text == "Settings", "bound button back en")
	root.free()

	# Flora: every content biome reachable, deterministic,
	# placed into chunk data, edits respected.
	var keys := {}
	for biome in 6:
		for height in [20, 30, 50]:
			keys[flora_biome_key(biome, height, "realm")] = true
	keys[flora_biome_key(0, 30, "emberdeep")] = true
	keys[flora_biome_key(0, 30, "hollow")] = true
	for want in ["realm_plains", "taiga", "marsh", "highland",
			"coast", "ashland", "emberdeep", "hollow"]:
		_expect(failures, keys.has(want), "biome key " + want)
	var found := 0
	for x in range(16, 240):
		for z in range(16, 240, 3):
			if not wiring.flora_entry_at(1234, x, z,
					"realm_plains").is_empty():
				found += 1
	_expect(failures, found > 20, "flora density too low")
	var a: Dictionary = wiring.flora_entry_at(99, 40, 40, "marsh")
	var b: Dictionary = wiring.flora_entry_at(99, 40, 40, "marsh")
	_expect(failures, a == b, "flora not deterministic")
	var data := PackedByteArray()
	data.resize(HEIGHT * CHUNK * CHUNK)
	for lz in CHUNK:
		for lx in CHUNK:
			data[(30 * CHUNK + lz) * CHUNK + lx] = B_GRASS
	var ctx := {"seed": 7, "dimension": "realm",
		"biome_fn": func(_x: int, _z: int) -> int: return 1,
		"height_fn": func(_x: int, _z: int) -> int: return 30,
		"edits": {}}
	var placed_total := 0
	for cx in range(1, 9):
		var chunk_data := data.duplicate()
		placed_total += wiring.stamp_flora(chunk_data, cx, 1, ctx)
	_expect(failures, placed_total > 0, "stamp_flora placed none")
	# An edited plant cell is never overwritten.
	var edited := data.duplicate()
	var edits := {}
	for lz in CHUNK:
		for lx in CHUNK:
			edits[Vector3i(16 + lx, 31, 16 + lz)] = B_AIR
	ctx["edits"] = edits
	_expect(failures, wiring.stamp_flora(edited, 1, 1, ctx) == 0,
		"stamp_flora overwrote edits")

	# Citizens: schedule drives ECS destination + body movement.
	_expect(failures, schedule_role("smith") == "blacksmith",
		"role map smith")
	_expect(failures, schedule_role("innkeeper") == "merchant",
		"role map innkeeper")
	var ecs = EcsMod.new()
	var home := Vector3(0.5, 31.0, 0.5)
	var id: int = ecs.spawn({
		"position": {"pos": home},
		"rtsim": {"tier": 2, "accum": 0.0},
		"citizen": {"name": "Test", "job": "farmer",
			"morale": 50.0, "hunger": 20.0, "wealth": 10,
			"wage": 0, "employer": -1},
		"health": {"hp": 20.0, "max_hp": 20.0}}, ["citizen"])
	ecs.ensure_citizen(id, {"food": 2, "morale": 50.0})
	ecs.assign_job(id, "farmer", Vector3(8.5, 31, -6.5), home)
	wiring.register_citizen(id, {"name": "Test"}, "farmer",
		Vector2i(0, 0), Vector2i(0, 0), Vector2i(8, -6),
		{"faction": "Test", "id": "village:test"})
	var height_fn := func(_x: int, _z: int) -> int: return 30
	# 12:30 farmer -> market anchor (6,-4).
	wiring.drive_citizens(ecs, 750, height_fn)
	var job: Dictionary = ecs.get_component(id, "job")
	_expect(failures, str(job.get("sched_activity", "")) == "market",
		"citizen market activity")
	_expect(failures, (job.get("dest", Vector3.ZERO) as Vector3)
		.distance_to(Vector3(6.5, 31, -3.5)) < 0.01,
		"citizen market dest")
	_expect(failures, wiring.citizen_intent(id, "idle") == "",
		"schedule suppresses BT idle")
	_expect(failures, wiring.citizen_intent(id, "flee") == "flee",
		"BT flee still wins")
	var before: Vector3 = ecs.get_component(id, "position")["pos"]
	for i in 40:
		ecs.tick(0.25, [before],
			{"hour": 12.5, "is_night": false, "work_hours": true})
	var after: Vector3 = ecs.get_component(id, "position")["pos"]
	_expect(failures, after.distance_to(Vector3(6.5, 31, -3.5))
		< before.distance_to(Vector3(6.5, 31, -3.5)) - 2.0,
		"citizen body did not move toward market")
	# Midnight farmer -> sleep at home.
	wiring.drive_citizens(ecs, 0, height_fn)
	job = ecs.get_component(id, "job")
	_expect(failures, str(job.get("sched_activity", "")) == "sleep",
		"citizen sleep activity")
	_expect(failures, str(job.get("dest_kind", "")) == "home",
		"citizen sleep dest_kind")

	# Tutorial: actions advance, coins claim once, no double-pay.
	var quests = TutorialMod.new()
	var r1 := apply_tutorial_action(quests, "npub:test",
		"drop_item")
	_expect(failures, r1["completed"].size() == 1
		and int(r1["coins"]) == 5, "tutorial drop reward")
	var r2 := apply_tutorial_action(quests, "npub:test",
		"gather_material", 6)
	_expect(failures, r2["completed"].size() == 1
		and int(r2["coins"]) == 10, "tutorial gather reward")
	var snap: Dictionary = quests.build_quest_ui_snapshot(
		"npub:test")
	_expect(failures, str(snap.get("current_quest_id", ""))
		== "tq:03_craft_bench", "tutorial tracker current quest")

	# Ambience: cue mapping + scatter synth + weather mapping.
	_expect(failures, cue_channel("amb:coast_day_waves") == "water",
		"cue coast")
	_expect(failures, cue_channel("amb:plains_dusk_crickets")
		== "night", "cue crickets")
	_expect(failures, cue_channel("amb:weather_rain") == "rain",
		"cue rain")
	_expect(failures, cue_channel("amb:hollow_void_drone")
		== "rumble", "cue hollow")
	_expect(failures, ambience_weather("snow", "realm") == "fog",
		"weather snow")
	_expect(failures, ambience_weather("clear", "emberdeep")
		== "ashfall", "weather emberdeep")
	var stream: AudioStreamWAV = wiring.scatter_stream("sct:lark_call")
	_expect(failures, stream != null and stream.data.size() > 1000,
		"scatter stream")
	var amb = BiomeAmbMod.new()
	var mix: Dictionary = amb.resolve_mix("marsh", 1140, "rain",
		10.0, false)
	_expect(failures, str(mix.get("bed_cue_id", "")) != "",
		"ambience mix bed")
	_expect(failures, cue_channel(str(mix["bed_cue_id"])) != "",
		"ambience bed channel")
	return failures
