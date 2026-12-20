class_name MinecraftRules
extends RefCounted
## Minecraft-parity pure rules for Argutara (Tyler order 2026-12-19).
##
## Everything here is static and side-effect free: main.gd (or a
## server) owns state and calls in for verdicts/numbers. Block and
## item ids mirror main.gd; new item ids 353-361 are defined here
## until main.gd registers their names/icons/recipes.
##
## Deliberate deviations from vanilla Minecraft (Tyler rulings):
##  * Hand-mineable parity: dirt/wood/leaves drop by hand;
##    axe/shovel/shears are speed only. Vanilla
##    drops all of those by hand; here the wrong tool still breaks
##    the block, just slowly and with no drop (the vanilla
##    "cannot harvest" 100-divisor path).
##  * Tool tiers: hand 0, wood 1, stone 2, iron 3. So "pick 1"
##    means any pickaxe, "pick 2" means stone pickaxe or better
##    (vanilla harvest levels + 1).
##  * Death XP goes to a grave and only a fraction comes back
##    (GRAVE_XP_FRACTION), instead of vanilla's level-based drop.

const TICKS_PER_SECOND := 20.0
const DAY_TICKS := 24000

# --- Block ids (mirror main.gd) -----------------------------------
const AIR := 0
const GRASS := 1
const DIRT := 2
const STONE := 3
const LOG := 4
const LEAVES := 5
const SAND := 6
const PLANKS := 7
const EMBER := 8
const COBBLE := 9
const WORKBENCH := 10
const FURNACE := 11
const SNOW := 12
const MUD := 13
const ASHEN_CLAY := 14
const GRAVEL := 15
const DARK_LOG := 16
const DARK_LEAVES := 17
const THORNBUSH := 18
const COAL_ORE := 19
const COPPER_ORE := 20
const IRON_ORE := 21
const GOLD_ORE := 22
const STARGLASS_ORE := 23
const BEDROCK := 24
const FROSTSTONE := 25
const ASHSTONE := 26
const MOSSSTONE := 27
const GRAVESLATE := 28
const OAK_LOG := 29
const OAK_LEAVES := 30
const SNOW_LEAVES := 31
const FARMLAND := 32
const BLIGHTED_SOIL := 33
const WARD_CIRCLE := 34
const SHRINE := 35
const INFUSION_ALTAR := 36
const CONSEC_GROUND := 37
const CROP_BASE := 40 # + species*3 + stage(0..2), 11 species -> 40..72
const CROP_END := 72
const CHEST := 73
const STONE_BRICKS := 74
const MOSSY_BRICKS := 75
const GLASS := 76
const LANTERN := 77
const DARK_PLANKS := 78
const PATH := 79
const BED := 81
const BOOKSHELF := 82
const FENCE := 83
const WATER := 95
const LAVA := 96
const ICE := 97
const KELP := 98

# --- Item ids ------------------------------------------------------
const ITEM_STICK := 100
const ITEM_WOOD_PICK := 101
const ITEM_WOOD_AXE := 102
const ITEM_WOOD_SWORD := 103
const ITEM_STONE_PICK := 104
const ITEM_APPLE := 105
const ITEM_RAW_MEAT := 106
const ITEM_COAL := 107
const ITEM_BREAD := 260
const ITEM_COOKED_MEAT := 262
const ITEM_EGG := 265
const ITEM_WOOL := 266
const ITEM_RAW_PORK := 268
const ITEM_RAW_MUTTON := 269
const ITEM_RAW_CHICKEN := 270
const ITEM_RAW_BEEF := 271
const ITEM_MILK := 273
const ITEM_BONE := 274
const ITEM_COPPER_INGOT := 300
const ITEM_IRON_INGOT := 301
const ITEM_GOLD_INGOT := 302
const ITEM_BUCKET := 341
const ITEM_WATER_BUCKET := 342
const ITEM_FISH := 343
const ITEM_LAVA_BUCKET := 344
const ITEM_HOE := 350 # wooden hoe
const ITEM_RAW_GOLD := 351
const ITEM_STARGLASS := 352
# New ids (this file is their definition until main.gd registers
# names/icons/recipes for them).
const ITEM_SHOVEL := 353 # wooden shovel
const ITEM_SHEARS := 354
const ITEM_IRON_PICK := 355
const ITEM_IRON_AXE := 356
const ITEM_STONE_AXE := 357
const ITEM_STONE_SWORD := 358
const ITEM_BOW := 359
const ITEM_SHIELD := 360
const ITEM_BONEMEAL := 361
const SEED_BASE := 400 # + species
const PRODUCE_BASE := 420 # + species (420 rye, 421 rootveg, ...)

# --- Tools ---------------------------------------------------------
## type/tier/speed/damage/durability mirror vanilla material tiers.
## speed = vanilla destroy-speed multiplier on effective blocks.
## durability -1 = not a durability item (consumable / hand).
const TOOLS := {
	ITEM_WOOD_PICK: {"name": "Wooden Pickaxe", "type": "pickaxe", "tier": 1,
		"speed": 2.0, "damage": 2.0, "attack_speed": 1.2, "durability": 59},
	ITEM_WOOD_AXE: {"name": "Wooden Axe", "type": "axe", "tier": 1,
		"speed": 2.0, "damage": 7.0, "attack_speed": 0.8, "durability": 59},
	ITEM_WOOD_SWORD: {"name": "Wooden Sword", "type": "sword", "tier": 1,
		"speed": 1.5, "damage": 4.0, "attack_speed": 1.6, "durability": 59},
	ITEM_STONE_PICK: {"name": "Stone Pickaxe", "type": "pickaxe", "tier": 2,
		"speed": 4.0, "damage": 3.0, "attack_speed": 1.2, "durability": 131},
	ITEM_HOE: {"name": "Wooden Hoe", "type": "hoe", "tier": 1,
		"speed": 2.0, "damage": 1.0, "attack_speed": 1.0, "durability": 59},
	ITEM_SHOVEL: {"name": "Wooden Shovel", "type": "shovel", "tier": 1,
		"speed": 2.0, "damage": 2.5, "attack_speed": 1.0, "durability": 59},
	ITEM_SHEARS: {"name": "Shears", "type": "shears", "tier": 1,
		"speed": 15.0, "damage": 1.0, "attack_speed": 1.0, "durability": 238},
	ITEM_IRON_PICK: {"name": "Iron Pickaxe", "type": "pickaxe", "tier": 3,
		"speed": 6.0, "damage": 4.0, "attack_speed": 1.2, "durability": 250},
	ITEM_IRON_AXE: {"name": "Iron Axe", "type": "axe", "tier": 3,
		"speed": 6.0, "damage": 9.0, "attack_speed": 0.9, "durability": 250},
	ITEM_STONE_AXE: {"name": "Stone Axe", "type": "axe", "tier": 2,
		"speed": 4.0, "damage": 9.0, "attack_speed": 0.8, "durability": 131},
	ITEM_STONE_SWORD: {"name": "Stone Sword", "type": "sword", "tier": 2,
		"speed": 1.5, "damage": 5.0, "attack_speed": 1.6, "durability": 131},
	ITEM_BOW: {"name": "Bow", "type": "bow", "tier": 0,
		"speed": 1.0, "damage": 1.0, "attack_speed": 1.0, "durability": 384},
	ITEM_SHIELD: {"name": "Shield", "type": "shield", "tier": 0,
		"speed": 1.0, "damage": 1.0, "attack_speed": 1.0, "durability": 336},
	ITEM_BONEMEAL: {"name": "Bonemeal", "type": "consumable", "tier": 0,
		"speed": 1.0, "damage": 1.0, "attack_speed": 1.0, "durability": -1},
}

static func tool_def(item: int) -> Dictionary:
	return TOOLS.get(item, {})

static func is_tool(item: int) -> bool:
	return TOOLS.has(item)

static func tool_type(item: int) -> String:
	return str(tool_def(item).get("type", ""))

static func tool_tier(item: int) -> int:
	return int(tool_def(item).get("tier", 0))

static func tool_speed(item: int) -> float:
	return float(tool_def(item).get("speed", 1.0))

static func tool_damage(item: int) -> float:
	return float(tool_def(item).get("damage", 1.0))

static func max_durability(item: int) -> int:
	return int(tool_def(item).get("durability", -1))

static func is_crop(block: int) -> bool:
	return block >= CROP_BASE and block <= CROP_END

static func crop_stage(block: int) -> int:
	return (block - CROP_BASE) % 3 if is_crop(block) else -1

const LEAF_BLOCKS := [LEAVES, DARK_LEAVES, OAK_LEAVES, SNOW_LEAVES]
const LOG_BLOCKS := [LOG, DARK_LOG, OAK_LOG]
const PLANK_BLOCKS := [PLANKS, DARK_PLANKS]

## What a block demands before it drops anything: [type, min_tier].
## ["", 0] = drops for anyone. ["unbreakable", 999] = never breaks
## in survival. Tyler rulings: dirt family needs a shovel, wood
## needs an axe, leaves need shears for the leaf itself.
static func required_tool(block: int) -> Array:
	if block in [BEDROCK, AIR, WATER, LAVA]:
		return ["unbreakable", 999]
	if is_crop(block):
		return ["", 0]
	# Pickaxe tier 2 (stone pick or better): the rich ores + ember.
	if block in [IRON_ORE, GOLD_ORE, STARGLASS_ORE, EMBER]:
		return ["pickaxe", 2]
	# Pickaxe tier 1 (any pickaxe): stone family + coal/copper.
	if block in [STONE, COBBLE, FURNACE, COAL_ORE, COPPER_ORE,
			FROSTSTONE, ASHSTONE, MOSSSTONE, GRAVESLATE,
			STONE_BRICKS, MOSSY_BRICKS, WARD_CIRCLE, SHRINE,
			INFUSION_ALTAR, LANTERN, ICE]:
		return ["pickaxe", 1]
	# Hand-mineable parity (Tyler correction, Minecraft-true):
	# dirt/sand/gravel/wood/leaves/plants/glass drop by hand.
	# Axe/shovel/shears are speed tools (preferred_tool), not gates.
	return ["", 0]

## Fastest tool type for a block (speed only, never a drop gate
## except pickaxe tiers in required_tool).
static func preferred_tool(block: int) -> String:
	var req := required_tool(block)
	if str(req[0]) not in ["", "unbreakable"]:
		return str(req[0])
	if block in LOG_BLOCKS or block in PLANK_BLOCKS or block in [
			WORKBENCH, CHEST, BOOKSHELF, FENCE, BED]:
		return "axe"
	if block in [GRASS, DIRT, SAND, GRAVEL, SNOW, MUD, ASHEN_CLAY,
			FARMLAND, BLIGHTED_SOIL, PATH, CONSEC_GROUND]:
		return "shovel"
	if block in LEAF_BLOCKS or block == THORNBUSH:
		return "shears"
	return ""

static func is_unbreakable(block: int) -> bool:
	return str(required_tool(block)[0]) == "unbreakable"

## True when breaking `block` with `item` (0 = bare hand) yields
## the drop. Wrong tool still breaks the block, just no drop.
static func can_harvest(item: int, block: int) -> bool:
	var req := required_tool(block)
	if str(req[0]) == "unbreakable":
		return false
	if str(req[0]) == "":
		return true
	return tool_type(item) == str(req[0]) and tool_tier(item) >= int(req[1])

## True when the tool's speed multiplier applies to this block.
## Vanilla: correct tool TYPE speeds the break even when the tier
## is too low for the drop (wood pick on iron ore is fast, no drop).
## Swords/shears are fast on leaves; hoes on leafy/soft plants.
static func is_effective(item: int, block: int) -> bool:
	var t := tool_type(item)
	if t == "":
		return false
	var req_type := preferred_tool(block)
	if t == req_type:
		return true
	if t in ["sword", "shears"] and block in LEAF_BLOCKS:
		return true
	if t == "hoe" and (block in LEAF_BLOCKS or is_crop(block)):
		return true
	return false

## Hardness table mirroring main.gd's current values, so callers
## without main's table still get consistent numbers. -1 = never.
static func block_hardness(block: int) -> float:
	if block == BEDROCK:
		return -1.0
	if block in LEAF_BLOCKS or block == THORNBUSH or is_crop(block):
		return 0.2
	if block in [GRASS, DIRT, SAND, SNOW, MUD, GRAVEL, FARMLAND,
			BLIGHTED_SOIL, CONSEC_GROUND, PATH]:
		return 0.5
	if block in LOG_BLOCKS or block in PLANK_BLOCKS or block in [
			WORKBENCH, CHEST, BOOKSHELF, FENCE, BED]:
		return 1.5
	if block in [STONE, COBBLE, FURNACE, ASHEN_CLAY, FROSTSTONE,
			ASHSTONE, MOSSSTONE, GRAVESLATE, STONE_BRICKS,
			MOSSY_BRICKS, WARD_CIRCLE, SHRINE, INFUSION_ALTAR]:
		return 2.5
	if block in [COAL_ORE, COPPER_ORE]:
		return 3.0
	if block in [IRON_ORE, GOLD_ORE]:
		return 3.5
	if block in [EMBER, STARGLASS_ORE]:
		return 4.0
	return 1.0

## Vanilla break formula. Damage per tick = speed / (hardness*30)
## when the tool can harvest, speed / (hardness*100) when it
## cannot; ticks = ceil(1 / damage-per-tick). Hardness < 0 or an
## unbreakable block never breaks (-1 ticks / INF seconds).
static func break_ticks(hardness: float, item: int, block: int) -> int:
	if hardness < 0.0 or is_unbreakable(block):
		return -1
	if hardness == 0.0:
		return 0
	var speed := tool_speed(item) if is_effective(item, block) else 1.0
	var divisor := 30.0 if can_harvest(item, block) else 100.0
	return int(ceil(hardness * divisor / speed))

static func break_seconds(hardness: float, item: int, block: int) -> float:
	var ticks := break_ticks(hardness, item, block)
	return INF if ticks < 0 else float(ticks) / TICKS_PER_SECOND

## Break time with vanilla situational modifiers. opts keys:
## efficiency (level), haste (level), mining_fatigue (level),
## underwater_no_aqua_affinity (bool), airborne (bool).
## Efficiency adds level^2+1 speed (only on effective tools);
## haste +20%/level; fatigue x0.3^min(level,4) approx vanilla;
## underwater/airborne each divide speed by 5.
static func break_seconds_modified(hardness: float, item: int,
		block: int, opts: Dictionary) -> float:
	if hardness < 0.0 or is_unbreakable(block):
		return INF
	if hardness == 0.0:
		return 0.0
	var speed := tool_speed(item) if is_effective(item, block) else 1.0
	var eff := int(opts.get("efficiency", 0))
	if eff > 0 and is_effective(item, block):
		speed += float(eff * eff + 1)
	speed *= 1.0 + 0.2 * float(int(opts.get("haste", 0)))
	var fatigue := int(opts.get("mining_fatigue", 0))
	if fatigue > 0:
		speed *= pow(0.3, float(mini(fatigue, 4)))
	if bool(opts.get("underwater_no_aqua_affinity", false)):
		speed /= 5.0
	if bool(opts.get("airborne", false)):
		speed /= 5.0
	var divisor := 30.0 if can_harvest(item, block) else 100.0
	return ceil(hardness * divisor / speed) / TICKS_PER_SECOND

# --- Durability ----------------------------------------------------
## Vanilla wear rules: mining with the right tool costs 1; a sword
## used on a block costs 2; pick/shovel/hoe used as a weapon cost
## 2; axe/sword hits cost 1; shears 1 per shear/block; bow 1 per
## shot; shield wear is damage-based (shield_damage_for_block).
static func durability_cost(item: int, use: String) -> int:
	var t := tool_type(item)
	if t == "" or max_durability(item) < 0:
		return 0
	match use:
		"mine":
			return 2 if t == "sword" else 1
		"hit":
			return 2 if t in ["pickaxe", "shovel", "hoe"] else 1
		"shear", "shoot", "till", "strip", "path":
			return 1
		_:
			return 1

## Apply wear. `damage` is accumulated wear so far (0 = pristine).
## Returns {damage, remaining, broken, applied}; a tool breaks
## when damage reaches its durability and is consumed.
static func damage_tool(item: int, damage: int, amount: int = 1) -> Dictionary:
	var maxd := max_durability(item)
	if maxd < 0:
		return {"damage": damage, "remaining": -1, "broken": false, "applied": 0}
	var applied := maxi(amount, 0)
	var new_damage := damage + applied
	return {
		"damage": new_damage,
		"remaining": maxi(maxd - new_damage, 0),
		"broken": new_damage >= maxd,
		"applied": applied,
	}

static func damage_tool_for_use(item: int, damage: int, use: String) -> Dictionary:
	return damage_tool(item, damage, durability_cost(item, use))

## Unbreaking: chance a wear point is skipped. Tools: level/(level+1).
static func unbreaking_skip_chance(level: int) -> float:
	return 0.0 if level <= 0 else float(level) / float(level + 1)

## Repair: combining two same items restores both durabilities
## plus a 5% bonus, capped at max (vanilla anvil/grid combine).
static func combined_durability(item: int, remaining_a: int, remaining_b: int) -> int:
	var maxd := max_durability(item)
	if maxd < 0:
		return -1
	var bonus := int(floor(float(maxd) * 0.05))
	return mini(remaining_a + remaining_b + bonus, maxd)

# --- Hunger, sprint, regen, starve ---------------------------------
const MAX_HUNGER := 20
const MAX_HEALTH := 20.0
const SPRINT_MIN_HUNGER := 7 # vanilla: sprint needs hunger > 6
const REGEN_MIN_HUNGER := 18
const EXHAUSTION_PER_POINT := 4.0 # 4 exhaustion = 1 saturation/hunger

## Vanilla exhaustion costs.
const EXHAUSTION_COSTS := {
	"sprint_per_meter": 0.1,
	"swim_per_meter": 0.01,
	"walk_per_meter": 0.0,
	"jump": 0.05,
	"sprint_jump": 0.2,
	"attack": 0.1,
	"take_damage": 0.1,
	"regen_per_hp": 6.0,
	"break_block": 0.005,
}

static func exhaustion_cost(action: String) -> float:
	return float(EXHAUSTION_COSTS.get(action, 0.0))

static func can_sprint(hunger: int) -> bool:
	return hunger >= SPRINT_MIN_HUNGER

static func can_eat(hunger: int, always_edible: bool = false) -> bool:
	return always_edible or hunger < MAX_HUNGER

## Food: [hunger points, saturation points] for items main.gd has.
## Saturation can never exceed current hunger after eating.
const FOODS := {
	ITEM_APPLE: [4, 2.4],
	ITEM_RAW_MEAT: [3, 1.8],
	ITEM_BREAD: [5, 6.0],
	ITEM_COOKED_MEAT: [8, 12.8],
	ITEM_EGG: [2, 1.2],
	ITEM_RAW_PORK: [3, 1.8],
	ITEM_RAW_MUTTON: [2, 1.2],
	ITEM_RAW_CHICKEN: [2, 1.2],
	ITEM_RAW_BEEF: [3, 1.8],
	ITEM_MILK: [0, 0.0], # milk is a cure, not food (see milk_cures)
	PRODUCE_BASE: [2, 1.2], # rye, eaten raw
	PRODUCE_BASE + 1: [4, 2.4], # root vegetables
	PRODUCE_BASE + 2: [1, 0.6], # tuber, raw
	PRODUCE_BASE + 3: [3, 1.8], # cabbage
	PRODUCE_BASE + 4: [2, 1.2], # grave berries
}

static func food_value(item: int) -> Array:
	return FOODS.get(item, [0, 0.0])

## Eat: returns new {hunger, saturation} (inputs clamped).
static func eat(hunger: int, saturation: float, item: int) -> Dictionary:
	var food := food_value(item)
	var new_hunger := mini(hunger + int(food[0]), MAX_HUNGER)
	var new_sat := minf(saturation + float(food[1]), float(new_hunger))
	return {"hunger": new_hunger, "saturation": new_sat}

## Apply exhaustion to {hunger, saturation, exhaustion}: every
## full 4.0 drains 1 saturation, or 1 hunger once saturation is 0.
## Pure: returns a new dictionary, input untouched.
static func apply_exhaustion(state: Dictionary, amount: float) -> Dictionary:
	var hunger := clampi(int(state.get("hunger", MAX_HUNGER)), 0, MAX_HUNGER)
	var saturation := clampf(float(state.get("saturation", 0.0)), 0.0, float(hunger))
	var exhaustion := float(state.get("exhaustion", 0.0)) + maxf(amount, 0.0)
	while exhaustion >= EXHAUSTION_PER_POINT:
		exhaustion -= EXHAUSTION_PER_POINT
		if saturation > 0.0:
			saturation = maxf(saturation - 1.0, 0.0)
		elif hunger > 0:
			hunger -= 1
	return {"hunger": hunger, "saturation": saturation, "exhaustion": exhaustion}

## Natural regen verdict for one heal step.
## Vanilla: hunger 20 + saturation > 0 = fast regen (heal up to
## 1 HP per 10 ticks, exhaustion = amount healed x 6 capped by
## saturation); hunger >= 18 = slow regen (1 HP / 80 ticks,
## 6 exhaustion). natural_regeneration gamerule gates both.
static func regen_rule(hunger: int, saturation: float, health: float,
		natural_regeneration: bool = true) -> Dictionary:
	if not natural_regeneration or health >= MAX_HEALTH:
		return {"can_regen": false, "interval_ticks": 0, "heal": 0.0, "exhaustion": 0.0}
	if hunger >= MAX_HUNGER and saturation > 0.0:
		var heal := minf(saturation, 6.0) / 6.0
		return {"can_regen": true, "interval_ticks": 10,
			"heal": heal, "exhaustion": heal * 6.0}
	if hunger >= REGEN_MIN_HUNGER:
		return {"can_regen": true, "interval_ticks": 80,
			"heal": 1.0, "exhaustion": 6.0}
	return {"can_regen": false, "interval_ticks": 0, "heal": 0.0, "exhaustion": 0.0}

## Starvation: at hunger 0, 1 damage per 80 ticks, floored by
## difficulty (peaceful never starves, easy stops at 10 HP,
## normal at 1 HP, hard can kill).
static func starve_rule(hunger: int, health: float, difficulty: String) -> Dictionary:
	var floor_hp := 0.0
	match difficulty:
		"peaceful":
			return {"can_starve": false, "interval_ticks": 0, "damage": 0.0, "floor_hp": MAX_HEALTH}
		"easy":
			floor_hp = 10.0
		"normal":
			floor_hp = 1.0
		"hard":
			floor_hp = 0.0
		_:
			floor_hp = 1.0
	var active := hunger <= 0 and health > floor_hp
	return {"can_starve": active, "interval_ticks": 80 if active else 0,
		"damage": 1.0 if active else 0.0, "floor_hp": floor_hp}

# --- Sleep and insomnia --------------------------------------------
## Vanilla: sleep allowed at night (tick 12542..23459 of 24000,
## tick 0 = 06:00) or during a thunderstorm; waking sets tick 0.
const SLEEP_START_TICK := 12542
const SLEEP_END_TICK := 23459
const PHANTOM_INSOMNIA_TICKS := 72000 # 3 in-game days without sleep

static func is_night_tick(day_tick: int) -> bool:
	var t := ((day_tick % DAY_TICKS) + DAY_TICKS) % DAY_TICKS
	return t >= SLEEP_START_TICK and t <= SLEEP_END_TICK

static func can_sleep(day_tick: int, thunderstorm: bool,
		monsters_nearby: bool, in_bed_dimension: bool = true) -> Dictionary:
	if not in_bed_dimension:
		return {"ok": false, "reason": "wrong_dimension"}
	if monsters_nearby:
		return {"ok": false, "reason": "monsters_nearby"}
	if not is_night_tick(day_tick) and not thunderstorm:
		return {"ok": false, "reason": "not_night"}
	return {"ok": true, "reason": ""}

## Fraction of players that must sleep to skip the night
## (playersSleepingPercentage gamerule, default 100).
static func sleepers_needed(player_count: int, percentage: int) -> int:
	if player_count <= 0:
		return 0
	return maxi(int(ceil(float(player_count) * float(clampi(percentage, 0, 100)) / 100.0)), 1)

## Phantom pressure: none before 3 sleepless days, then a rising
## per-night spawn chance, certain after ~6 days. doInsomnia
## gamerule gates it entirely.
static func phantom_spawn_chance(ticks_since_sleep: int,
		do_insomnia: bool = true) -> float:
	if not do_insomnia or ticks_since_sleep < PHANTOM_INSOMNIA_TICKS:
		return 0.0
	var over := float(ticks_since_sleep - PHANTOM_INSOMNIA_TICKS)
	return clampf(0.25 + over / float(PHANTOM_INSOMNIA_TICKS) * 0.75, 0.0, 1.0)

static func phantoms_to_spawn(ticks_since_sleep: int, roll: float) -> int:
	# Vanilla spawns 1-4 (more the longer you have been awake).
	if roll >= phantom_spawn_chance(ticks_since_sleep):
		return 0
	var days := float(ticks_since_sleep) / float(DAY_TICKS)
	return clampi(1 + int(days - 3.0), 1, 4)

# --- XP curve, orbs, enchanting ------------------------------------
## Vanilla total XP to reach a level from 0.
static func xp_for_level(level: int) -> int:
	if level <= 0:
		return 0
	if level <= 16:
		return level * level + 6 * level
	if level <= 31:
		return int(2.5 * level * level - 40.5 * level + 360.0)
	return int(4.5 * level * level - 162.5 * level + 2220.0)

## Vanilla XP from `level` to `level + 1`.
static func xp_to_next_level(level: int) -> int:
	if level <= 15:
		return 2 * level + 7
	if level <= 30:
		return 5 * level - 38
	return 9 * level - 158

## Split a total XP pool into [level, xp_into_level, xp_for_next].
static func level_from_xp(total_xp: int) -> Array:
	var level := 0
	while xp_for_level(level + 1) <= total_xp:
		level += 1
	return [level, total_xp - xp_for_level(level), xp_to_next_level(level)]

## Vanilla orb denominations; split greedily, largest first.
const XP_ORB_VALUES := [2477, 1237, 617, 307, 149, 73, 37, 17, 7, 3, 1]

static func split_xp_orbs(amount: int) -> Array:
	var orbs: Array = []
	var left := maxi(amount, 0)
	for value in XP_ORB_VALUES:
		while left >= value:
			orbs.append(value)
			left -= value
	return orbs

## Enchanting table options (vanilla shape): bookshelves cap at
## 15; the three options cost 1/2/3 lapis and that many levels,
## gated by the required level shown. rand_a in 1..8, rand_b in
## 0..bookshelves are the caller's rolls (kept pure/deterministic).
static func enchant_options(bookshelves: int, rand_a: int, rand_b: int) -> Array:
	var shelves := clampi(bookshelves, 0, 15)
	var base := clampi(rand_a, 1, 8) + shelves / 2 + clampi(rand_b, 0, shelves)
	var req := [
		maxi(base / 3, 1),
		base * 2 / 3 + 1,
		maxi(base, shelves * 2),
	]
	var options: Array = []
	for i in 3:
		options.append({"slot": i, "required_level": req[i],
			"level_cost": i + 1, "lapis_cost": i + 1})
	return options

static func can_enchant(player_level: int, option: Dictionary) -> bool:
	return player_level >= int(option.get("required_level", 0))

## Anvil prior-work penalty: 2^uses - 1 levels, "too expensive"
## at 40+ in survival.
static func anvil_prior_work_penalty(prior_uses: int) -> int:
	return int(pow(2.0, float(maxi(prior_uses, 0)))) - 1

static func anvil_too_expensive(total_cost: int, creative: bool = false) -> bool:
	return not creative and total_cost >= 40

## Vanilla death drop (kept for reference / non-grave modes):
## 7 XP per level, capped at 100.
static func vanilla_death_xp_drop(level: int) -> int:
	return mini(7 * maxi(level, 0), 100)

## Argutara grave rule: the grave holds the dead player's XP and
## returning it refunds only this fraction; the rest is the death
## tax. keepInventory bypasses graves entirely.
const GRAVE_XP_FRACTION := 0.5

static func grave_xp_stored(total_xp: int, keep_inventory: bool = false) -> int:
	return 0 if keep_inventory else maxi(total_xp, 0)

static func grave_xp_recovered(stored_xp: int) -> int:
	return int(floor(float(maxi(stored_xp, 0)) * GRAVE_XP_FRACTION))

static func grave_xp_lost(stored_xp: int) -> int:
	return maxi(stored_xp, 0) - grave_xp_recovered(stored_xp)

# --- Gravity blocks and support ------------------------------------
const GRAVITY_BLOCKS := [SAND, GRAVEL]
## Blocks that pop off when the block under them is removed
## (crops, thornbush, kelp; torches/ladders when they exist).
const NEEDS_SUPPORT := [THORNBUSH, KELP]

static func is_gravity_block(block: int) -> bool:
	return block in GRAVITY_BLOCKS

static func is_solid_support(block: int) -> bool:
	return block != AIR and block != WATER and block != LAVA \
		and not is_crop(block) and block not in LEAF_BLOCKS

## A gravity block falls when what is under it cannot hold it:
## air, fluid, or another non-support block. It lands on the
## first support block (or breaks into a drop on a non-full
## block like a torch/slab edge in vanilla; here: support only).
static func should_fall(block: int, below_block: int) -> bool:
	return is_gravity_block(block) and not is_solid_support(below_block)

static func needs_support(block: int) -> bool:
	return is_crop(block) or block in NEEDS_SUPPORT

static func pops_without_support(block: int, below_block: int) -> bool:
	if not needs_support(block):
		return false
	if is_crop(block):
		return below_block != FARMLAND
	return not is_solid_support(below_block)

## Falling-block entity motion (vanilla gravity 0.04/tick^2,
## drag 0.98). Returns [new_y_velocity].
static func falling_block_velocity(velocity_y: float) -> float:
	return (velocity_y - 0.04) * 0.98

# --- Fire spread ----------------------------------------------------
## Flammability: [encouragement, flammability] vanilla-style.
## Higher encouragement = catches more easily; higher
## flammability = burns away faster once lit.
const FLAMMABILITY := {
	PLANKS: [5, 20], DARK_PLANKS: [5, 20],
	LOG: [5, 5], DARK_LOG: [5, 5], OAK_LOG: [5, 5],
	LEAVES: [30, 60], DARK_LEAVES: [30, 60], OAK_LEAVES: [30, 60],
	SNOW_LEAVES: [30, 60],
	WORKBENCH: [5, 20], CHEST: [5, 20], BOOKSHELF: [30, 20],
	FENCE: [5, 20], BED: [5, 20], THORNBUSH: [60, 100],
	EMBER: [0, 0], # ember glows, does not burn away
}

static func is_flammable(block: int) -> bool:
	return int(FLAMMABILITY.get(block, [0, 0])[0]) > 0

## Chance per fire tick that fire spreads into this block.
## Rain/humidity halves it; doFireTick off = never.
static func fire_spread_chance(block: int, raining: bool = false,
		do_fire_tick: bool = true) -> float:
	if not do_fire_tick or not is_flammable(block):
		return 0.0
	var encouragement := float(FLAMMABILITY[block][0])
	var chance := clampf(encouragement / 300.0, 0.0, 1.0)
	return chance * 0.5 if raining else chance

## Chance a burning block is consumed (burns away) on a fire
## tick; leaves/thorn go fast, logs slow. Fire on a non-flammable
## floor dies out quickly instead.
static func fire_burn_away_chance(block: int, do_fire_tick: bool = true) -> float:
	if not do_fire_tick:
		return 0.0
	if not is_flammable(block):
		return 0.25
	return clampf(float(FLAMMABILITY[block][1]) / 400.0, 0.0, 1.0)

## Lava ignites flammables up to 2 blocks away horizontally and
## 1 above/below (vanilla random-tick ignition box).
static func lava_can_ignite(block: int, dx: int, dy: int, dz: int) -> bool:
	return is_flammable(block) and absi(dx) <= 2 and absi(dz) <= 2 \
		and dy >= -1 and dy <= 1

const FIRE_DAMAGE := 1.0 # per half-second in fire (vanilla)
const LAVA_DAMAGE := 4.0 # per half-second in lava (vanilla)
const BURN_SECONDS_AFTER_FIRE := 8.0

# --- Daylight burn, light spawning, caps, despawn ------------------
const UNDEAD_MOBS := ["zombie", "skeleton", "drowned", "husk",
	"stray", "phantom", "zombie_villager", "wither_skeleton"]
## Mobs that never despawn naturally once named/tamed/leashed;
## callers pass persistent=true for those.
const DESPAWN_INSTANT_DISTANCE := 128.0
const DESPAWN_RANDOM_DISTANCE := 32.0
const DESPAWN_RANDOM_CHANCE_PER_TICK := 1.0 / 800.0

static func burns_in_daylight(mob_type: String, is_day: bool,
		sky_exposed: bool, in_water: bool, has_helmet: bool,
		raining: bool = false) -> bool:
	return mob_type in UNDEAD_MOBS and is_day and sky_exposed \
		and not in_water and not has_helmet and not raining

## Hostile spawn light rule (modern vanilla): block light must
## be 0; sky light does not save you underground, daylight does.
static func can_hostile_spawn(block_light: int, sky_light: int,
		is_day: bool, solid_floor: bool) -> bool:
	if not solid_floor or block_light > 0:
		return false
	return not (is_day and sky_light >= 8)

## Passive animals: grass-like floor, decent light.
static func can_passive_spawn(block_light: int, floor_block: int) -> bool:
	return block_light >= 9 and floor_block in [GRASS, DIRT, SNOW, MUD]

## Vanilla mob caps per player (scaled by player count).
const MOB_CAPS := {
	"hostile": 70, "passive": 10, "ambient": 15,
	"water_creature": 5, "water_ambient": 20, "underground_water": 5,
}

static func mob_cap(category: String, player_count: int = 1) -> int:
	return int(MOB_CAPS.get(category, 0)) * maxi(player_count, 1)

static func spawn_allowed(category: String, current_count: int,
		player_count: int = 1, do_mob_spawning: bool = true) -> bool:
	return do_mob_spawning and current_count < mob_cap(category, player_count)

## Despawn verdict: "keep", "random" (roll against
## DESPAWN_RANDOM_CHANCE_PER_TICK), or "instant".
static func despawn_verdict(distance: float, persistent: bool = false) -> String:
	if persistent:
		return "keep"
	if distance > DESPAWN_INSTANT_DISTANCE:
		return "instant"
	if distance > DESPAWN_RANDOM_DISTANCE:
		return "random"
	return "keep"

# --- Item entities ---------------------------------------------------
const ITEM_DESPAWN_SECONDS := 300.0 # 5 minutes, vanilla
const ITEM_PICKUP_DELAY_SECONDS := 0.5
const ITEM_DROP_PICKUP_DELAY_SECONDS := 2.0 # player-thrown

static func item_despawned(age_seconds: float, in_lava: bool = false,
		in_fire: bool = false) -> bool:
	return in_lava or in_fire or age_seconds >= ITEM_DESPAWN_SECONDS

static func item_pickup_ready(age_seconds: float, player_dropped: bool = false) -> bool:
	var delay := ITEM_DROP_PICKUP_DELAY_SECONDS if player_dropped \
		else ITEM_PICKUP_DELAY_SECONDS
	return age_seconds >= delay

# --- Gamerules -------------------------------------------------------
const GAMERULE_DEFAULTS := {
	"announceAdvancements": true,
	"blockExplosionDropDecay": true,
	"commandBlockOutput": true,
	"disableRaids": false,
	"doDaylightCycle": true,
	"doEntityDrops": true,
	"doFireTick": true,
	"doInsomnia": true,
	"doLimitedCrafting": false,
	"doMobLoot": true,
	"doMobSpawning": true,
	"doPatrolSpawning": true,
	"doTileDrops": true,
	"doTraderSpawning": true,
	"doWardenSpawning": true,
	"doWeatherCycle": true,
	"drowningDamage": true,
	"fallDamage": true,
	"fireDamage": true,
	"forgiveDeadPlayers": true,
	"freezeDamage": true,
	"globalSoundEvents": true,
	"keepInventory": false,
	"lavaSourceConversion": false,
	"maxCommandChainLength": 65536,
	"maxEntityCramming": 24,
	"mobExplosionDropDecay": true,
	"mobGriefing": true,
	"naturalRegeneration": true,
	"playersSleepingPercentage": 100,
	"projectilesCanBreakBlocks": true,
	"randomTickSpeed": 3,
	"reducedDebugInfo": false,
	"sendCommandFeedback": true,
	"showDeathMessages": true,
	"snowAccumulationHeight": 1,
	"spectatorsGenerateChunks": true,
	"spawnRadius": 10,
	"tntExplosionDropDecay": false,
	"universalAnger": false,
	"waterSourceConversion": true,
}

static func gamerule_defaults() -> Dictionary:
	return GAMERULE_DEFAULTS.duplicate()

## Parse one "/gamerule name value" assignment. Returns
## {ok, name, value, error}; type is taken from the default, so
## bools accept true/false, ints must be whole numbers in range
## for the bounded rules.
static func parse_gamerule(name: String, raw_value: String) -> Dictionary:
	if not GAMERULE_DEFAULTS.has(name):
		return {"ok": false, "name": name, "value": null,
			"error": "unknown gamerule: " + name}
	var default_value = GAMERULE_DEFAULTS[name]
	var text := raw_value.strip_edges().to_lower()
	if default_value is bool:
		if text == "true":
			return {"ok": true, "name": name, "value": true, "error": ""}
		if text == "false":
			return {"ok": true, "name": name, "value": false, "error": ""}
		return {"ok": false, "name": name, "value": null,
			"error": name + " expects true/false, got: " + raw_value}
	if not text.is_valid_int():
		return {"ok": false, "name": name, "value": null,
			"error": name + " expects an integer, got: " + raw_value}
	var value := int(text)
	var bounds := {
		"playersSleepingPercentage": [0, 100],
		"snowAccumulationHeight": [0, 8],
		"randomTickSpeed": [0, 4096],
		"maxEntityCramming": [0, 1000],
		"spawnRadius": [0, 1000],
		"maxCommandChainLength": [0, 2147483647],
	}
	if bounds.has(name):
		var lo := int(bounds[name][0])
		var hi := int(bounds[name][1])
		if value < lo or value > hi:
			return {"ok": false, "name": name, "value": null,
				"error": "%s must be %d..%d, got %d" % [name, lo, hi, value]}
	elif value < 0:
		return {"ok": false, "name": name, "value": null,
			"error": name + " cannot be negative"}
	return {"ok": true, "name": name, "value": value, "error": ""}

## Apply to a rules dictionary (pure: returns {ok, rules, error},
## input untouched). Missing keys fall back to defaults on read.
static func apply_gamerule(rules: Dictionary, name: String,
		raw_value: String) -> Dictionary:
	var parsed := parse_gamerule(name, raw_value)
	if not bool(parsed["ok"]):
		return {"ok": false, "rules": rules.duplicate(), "error": parsed["error"]}
	var next := rules.duplicate()
	next[name] = parsed["value"]
	return {"ok": true, "rules": next, "error": ""}

static func gamerule(rules: Dictionary, name: String):
	return rules.get(name, GAMERULE_DEFAULTS.get(name))

# --- Villager gossip and workstations --------------------------------
## Gossip types: [reputation value per point, max points held].
## Vanilla values: curing is the big positive, killing a villager
## the big negative; trading/positive acts stack small.
const GOSSIP_TYPES := {
	"major_positive": [20, 5], # cured from zombie villager
	"minor_positive": [1, 25], # traded / helped
	"trading": [2, 25],
	"minor_negative": [-5, 25], # hit a villager
	"major_negative": [-25, 20], # killed a villager
}
const VILLAGER_WORK_START_TICK := 2000
const VILLAGER_WORK_END_TICK := 9000
const WORKSTATION_CLAIM_RADIUS := 48.0
const VILLAGER_RESTOCKS_PER_DAY := 2

## Add gossip points to a {type: points} dict (pure, capped).
static func add_gossip(gossip: Dictionary, gossip_type: String,
		points: int = 1) -> Dictionary:
	var next := gossip.duplicate()
	if not GOSSIP_TYPES.has(gossip_type):
		return next
	var cap := int(GOSSIP_TYPES[gossip_type][1])
	next[gossip_type] = clampi(int(next.get(gossip_type, 0)) + points, 0, cap)
	return next

## Daily decay: each gossip type loses points (major types decay
## slowest). Simplified vanilla: -1 point per type per day,
## major_negative only every other day (caller passes day parity).
static func decay_gossip(gossip: Dictionary, day_number: int) -> Dictionary:
	var next := {}
	for gossip_type in gossip:
		var points := int(gossip[gossip_type])
		if gossip_type == "major_negative" and day_number % 2 == 1:
			pass # holds today
		else:
			points -= 1
		if points > 0:
			next[gossip_type] = points
	return next

static func villager_reputation(gossip: Dictionary) -> int:
	var rep := 0
	for gossip_type in gossip:
		if GOSSIP_TYPES.has(gossip_type):
			rep += int(GOSSIP_TYPES[gossip_type][0]) * int(gossip[gossip_type])
	return rep

## Price adjustment from reputation: good rep discounts, bad rep
## surcharges; never below 1, never above double base price.
static func villager_price(base_price: int, reputation: int,
		demand: int = 0) -> int:
	var adjusted := float(base_price) - float(reputation) * 0.05 \
		+ float(base_price) * 0.02 * float(demand)
	return clampi(int(round(adjusted)), 1, maxi(base_price * 2, 1))

## Profession <-> workstation (vanilla names; main.gd maps these
## strings to blocks as they are added — workbench/furnace exist).
const PROFESSION_WORKSTATIONS := {
	"farmer": "composter",
	"librarian": "lectern",
	"cleric": "brewing_stand",
	"toolsmith": "smithing_table",
	"weaponsmith": "grindstone",
	"armorer": "blast_furnace",
	"butcher": "smoker",
	"cartographer": "cartography_table",
	"fisherman": "barrel",
	"fletcher": "fletching_table",
	"leatherworker": "cauldron",
	"mason": "stonecutter",
	"shepherd": "loom",
	"nitwit": "",
	"unemployed": "",
}

static func workstation_for_profession(profession: String) -> String:
	return str(PROFESSION_WORKSTATIONS.get(profession, ""))

static func profession_for_workstation(workstation: String) -> String:
	for profession in PROFESSION_WORKSTATIONS:
		if workstation != "" and PROFESSION_WORKSTATIONS[profession] == workstation:
			return profession
	return ""

## An unemployed villager claims an unclaimed workstation in
## range and takes its profession; employed villagers keep
## theirs while the workstation exists.
static func can_claim_workstation(profession: String, workstation: String,
		distance: float, claimed_by_other: bool) -> bool:
	if claimed_by_other or distance > WORKSTATION_CLAIM_RADIUS:
		return false
	if profession_for_workstation(workstation) == "":
		return false
	return profession in ["unemployed", ""] \
		or workstation_for_profession(profession) == workstation

static func villager_is_working(day_tick: int) -> bool:
	var t := ((day_tick % DAY_TICKS) + DAY_TICKS) % DAY_TICKS
	return t >= VILLAGER_WORK_START_TICK and t <= VILLAGER_WORK_END_TICK

## Trade levels unlock at these cumulative trade XP (vanilla).
const VILLAGER_LEVEL_XP := [0, 10, 70, 150, 250] # novice..master

static func villager_level(trade_xp: int) -> int:
	var level := 1
	for i in VILLAGER_LEVEL_XP.size():
		if trade_xp >= VILLAGER_LEVEL_XP[i]:
			level = i + 1
	return level

# --- Portals (1:8) ---------------------------------------------------
## Dimensions: realm (overworld), emberdeep (nether-like, 1:8),
## hollow (end-like, 1:1). Horizontal coords scale, Y carries
## over clamped to the destination build range.
const PORTAL_SCALE := 8.0
const PORTAL_LINK_RADIUS_OVERWORLD := 128.0
const PORTAL_LINK_RADIUS_NETHER := 16.0
const PORTAL_COOLDOWN_TICKS := 300 # entity portal cooldown, vanilla
const PLAYER_PORTAL_WAIT_TICKS := 80 # stand in portal 4s survival

static func portal_destination(pos: Vector3, from_dim: String,
		to_dim: String) -> Vector3:
	var scale := 1.0
	if from_dim == "realm" and to_dim == "emberdeep":
		scale = 1.0 / PORTAL_SCALE
	elif from_dim == "emberdeep" and to_dim == "realm":
		scale = PORTAL_SCALE
	return Vector3(pos.x * scale, clampf(pos.y, 1.0, 255.0), pos.z * scale)

## Radius searched for an existing portal to link to, in the
## destination dimension.
static func portal_link_radius(to_dim: String) -> float:
	return PORTAL_LINK_RADIUS_NETHER if to_dim == "emberdeep" \
		else PORTAL_LINK_RADIUS_OVERWORLD

static func portal_links(from_pos: Vector3, from_dim: String,
		to_dim: String, candidate_pos: Vector3) -> bool:
	var target := portal_destination(from_pos, from_dim, to_dim)
	var flat := Vector2(target.x - candidate_pos.x, target.z - candidate_pos.z)
	return flat.length() <= portal_link_radius(to_dim)

## Minimum obsidian frame: 4 wide x 5 tall outline = 10 blocks
## (corners optional), interior 2x3.
static func portal_frame_valid(width: int, height: int,
		frame_blocks: int) -> bool:
	return width >= 4 and width <= 23 and height >= 5 and height <= 23 \
		and frame_blocks >= 2 * (width - 2) + 2 * (height - 2)

# --- Lightning and snow layers ---------------------------------------
const LIGHTNING_DAMAGE := 5.0
const LIGHTNING_FIRE_RADIUS := 1 # may ignite blocks around strike
const LIGHTNING_ROD_RADIUS := 128.0
const SNOW_MAX_LAYERS := 8
const SNOW_LAYER_HEIGHT := 0.125 # 1/8 block per layer

## A strike ignites flammables in its footprint and charges
## creepers / turns villagers to witches in vanilla; here the
## verdicts a caller needs.
static func lightning_effects(mob_type: String) -> Dictionary:
	return {
		"damage": LIGHTNING_DAMAGE,
		"sets_fire": true,
		"charged": mob_type == "creeper",
		"transforms_to": "witch" if mob_type == "villager" else "",
		"skeleton_horseman": mob_type == "skeleton_horse_trap",
	}

static func lightning_rod_attracts(distance: float, sky_exposed: bool) -> bool:
	return sky_exposed and distance <= LIGHTNING_ROD_RADIUS

## Snow accumulation: layers build while snowing in a cold biome
## on a solid top face, capped by snowAccumulationHeight (1..8);
## they melt when block light is high and it is not snowing.
static func snow_layer_tick(layers: int, snowing: bool, cold_biome: bool,
		block_light: int, max_layers: int = 1) -> int:
	var cap := clampi(max_layers, 0, SNOW_MAX_LAYERS)
	if snowing and cold_biome and block_light < 10:
		return mini(layers + 1, cap)
	if block_light >= 12 and not snowing:
		return maxi(layers - 1, 0)
	return layers

static func snow_height(layers: int) -> float:
	return float(clampi(layers, 0, SNOW_MAX_LAYERS)) * SNOW_LAYER_HEIGHT

## Powder-snow style freeze: ticks in powder snow before freeze
## damage starts (vanilla 140 ticks), damage 1 per 2 seconds.
const FREEZE_TICKS_TO_DAMAGE := 140

static func freeze_damage(frozen_ticks: int, leather_boots: bool) -> float:
	if leather_boots or frozen_ticks < FREEZE_TICKS_TO_DAMAGE:
		return 0.0
	return 1.0

# --- Farmland hydration, trampling, bonemeal -------------------------
const FARMLAND_MAX_MOISTURE := 7
const HYDRATION_RADIUS := 4 # water within 4 blocks hydrates
const CROP_MAX_STAGE := 2 # Argutara crops: stages 0..2

## Moisture tick (random tick): water near -> fully hydrated;
## otherwise moisture drops 1, and dry farmland with no crop
## reverts to dirt.
static func farmland_moisture_tick(moisture: int, water_near: bool,
		has_crop: bool) -> Dictionary:
	if water_near:
		return {"moisture": FARMLAND_MAX_MOISTURE, "reverts_to_dirt": false}
	var next := maxi(moisture - 1, 0)
	return {"moisture": next,
		"reverts_to_dirt": next == 0 and moisture == 0 and not has_crop}

static func water_hydrates(dx: int, dy: int, dz: int) -> bool:
	return absi(dx) <= HYDRATION_RADIUS and absi(dz) <= HYDRATION_RADIUS \
		and dy >= 0 and dy <= 1

## Trample: falling onto farmland from >0.5 blocks can flatten
## it; chance grows with fall height and entity size. Vanilla
## is effectively certain for a real fall; gentle hops are safe.
static func trample_chance(fall_distance: float, entity_width: float = 0.6) -> float:
	if fall_distance <= 0.5:
		return 0.0
	return clampf(0.25 + fall_distance * 0.15 + entity_width * 0.2, 0.0, 1.0)

## Crop growth chance per random tick (vanilla points system,
## simplified): light >= 9 required; hydrated farmland and
## same-crop rows help; chance = 1 / (floor(25/points) + 1).
static func crop_growth_chance(block_light: int, moisture: int,
		same_crop_neighbors: int, diagonal_neighbors: int) -> float:
	if block_light < 9:
		return 0.0
	var points := 1.0
	points += 3.0 if moisture >= FARMLAND_MAX_MOISTURE else 1.0
	points += 0.25 * float(clampi(same_crop_neighbors, 0, 4))
	if diagonal_neighbors > 0:
		points *= 0.5 # crowded diagonals halve growth (vanilla)
	return 1.0 / (floor(25.0 / points) + 1.0)

## Hoe tilling: dirt/grass/path -> farmland with air above.
static func can_till(block: int, above_block: int) -> bool:
	return block in [DIRT, GRASS, PATH] and above_block == AIR

static func can_make_path(block: int, above_block: int) -> bool:
	return block in [DIRT, GRASS, FARMLAND] and above_block == AIR

## Bonemeal: advances a crop 2-5 growth steps in vanilla's
## 8-stage scale; on Argutara's 3-stage crops that is +1 stage
## usually, +2 (straight to mature) on a high roll. Saplings and
## grass spread are caller-side; this is the crop verdict.
static func bonemeal_crop_result(block: int, roll: float) -> Dictionary:
	if not is_crop(block) or crop_stage(block) >= CROP_MAX_STAGE:
		return {"ok": false, "new_block": block, "stages": 0}
	var stages := 2 if roll >= 0.75 else 1
	var new_stage := mini(crop_stage(block) + stages, CROP_MAX_STAGE)
	return {"ok": true, "new_block": block - crop_stage(block) + new_stage,
		"stages": new_stage - crop_stage(block)}

static func can_bonemeal(block: int) -> bool:
	return (is_crop(block) and crop_stage(block) < CROP_MAX_STAGE) \
		or block in [GRASS, DIRT, LEAVES, DARK_LEAVES, OAK_LEAVES]

# --- Breeding and taming ---------------------------------------------
## Foods by species, in Argutara item ids (rye stands in for
## wheat, rootveg for carrot, tuber for potato, seeds are 400+).
const BREEDING_FOODS := {
	"cow": [PRODUCE_BASE], "sheep": [PRODUCE_BASE],
	"mooshroom": [PRODUCE_BASE],
	"pig": [PRODUCE_BASE + 1, PRODUCE_BASE + 2, PRODUCE_BASE + 3],
	"chicken": [SEED_BASE, SEED_BASE + 1, SEED_BASE + 2, SEED_BASE + 3],
	"rabbit": [PRODUCE_BASE + 3, PRODUCE_BASE + 5],
	"horse": [ITEM_APPLE, PRODUCE_BASE],
	"fox": [PRODUCE_BASE + 4],
	"bee": [PRODUCE_BASE + 7], # moonpetal as the flower stand-in
	"turtle": [KELP],
	"wolf": [ITEM_RAW_MEAT, ITEM_COOKED_MEAT, ITEM_RAW_PORK,
		ITEM_RAW_BEEF, ITEM_RAW_MUTTON, ITEM_RAW_CHICKEN],
	"cat": [ITEM_FISH],
	"ocelot": [ITEM_FISH],
}
const TAMING_FOODS := {
	"wolf": ITEM_BONE,
	"cat": ITEM_FISH,
	"ocelot": ITEM_FISH,
	"horse": ITEM_APPLE, # feeding speeds temper; riding tames
}
const LOVE_MODE_SECONDS := 30.0
const BREED_COOLDOWN_SECONDS := 300.0 # 5 minutes
const BABY_GROW_SECONDS := 1200.0 # 20 minutes
const BREED_XP_MIN := 1
const BREED_XP_MAX := 7

static func is_breeding_food(species: String, item: int) -> bool:
	return item in BREEDING_FOODS.get(species, [])

static func can_breed(species: String, item: int, is_baby: bool,
		cooldown_seconds_left: float) -> bool:
	return not is_baby and cooldown_seconds_left <= 0.0 \
		and is_breeding_food(species, item)

## Baby growth speed-up from feeding: each breeding food cuts
## remaining growth by 10% (vanilla).
static func baby_growth_after_feed(seconds_left: float) -> float:
	return maxf(seconds_left * 0.9, 0.0)

static func is_taming_food(species: String, item: int) -> bool:
	return int(TAMING_FOODS.get(species, -1)) == item

## Per-item tame chance: wolf/cat 1 in 3 (vanilla).
static func tame_chance(species: String, item: int) -> float:
	if not is_taming_food(species, item):
		return 0.0
	return 1.0 / 3.0 if species in ["wolf", "cat", "ocelot"] else 0.0

## Tamed wolf healing foods heal by their hunger value x2-ish;
## vanilla: meat heals a wolf 2 HP per hunger point roughly.
static func wolf_heal_amount(item: int) -> float:
	if item in BREEDING_FOODS["wolf"]:
		return float(food_value(item)[0]) * 1.0
	return 0.0

# --- Shield, knockback, crit, sweep ----------------------------------
const SHIELD_DISABLE_TICKS := 100 # axe hit disables shield 5s
const SHIELD_AXE_DISABLE_CHANCE := 0.25

## Shield blocking: only from the front hemisphere (angle between
## look direction and incoming direction <= 90 degrees), and not
## against piercing/sonic/void sources. Blocked damage is fully
## negated; shield wear = ceil(damage) when damage >= 3.
static func shield_block(damage: float, angle_degrees: float,
		source: String = "melee") -> Dictionary:
	var unblockable := source in ["piercing", "sonic", "void", "starve",
		"drown", "fall", "magic"]
	if unblockable or angle_degrees > 90.0:
		return {"blocked": false, "damage_taken": damage, "shield_wear": 0}
	return {"blocked": true, "damage_taken": 0.0,
		"shield_wear": int(ceil(damage)) if damage >= 3.0 else 0}

static func shield_damage_for_block(damage: float) -> int:
	return int(ceil(damage)) if damage >= 3.0 else 0

## Axe hits can disable a raised shield (vanilla 25% + 5% per
## Efficiency level on the axe, simplified to the base chance).
static func shield_disable_chance(attacker_item: int) -> float:
	return SHIELD_AXE_DISABLE_CHANCE if tool_type(attacker_item) == "axe" else 0.0

## Knockback: base 0.4 horizontal / 0.4 vertical, +0.5 horizontal
## per Knockback level, sprint-hit adds a level, resistance
## (0..1) scales it down. Direction is attacker facing (flat).
static func knockback_vector(facing: Vector3, knockback_level: int = 0,
		sprint_hit: bool = false, resistance: float = 0.0) -> Vector3:
	var flat := Vector3(facing.x, 0.0, facing.z)
	if flat.length() < 0.001:
		return Vector3.ZERO
	flat = flat.normalized()
	var strength := 0.4 + 0.5 * float(maxi(knockback_level, 0))
	if sprint_hit:
		strength += 0.5
	strength *= clampf(1.0 - resistance, 0.0, 1.0)
	return Vector3(flat.x * strength, 0.4 * clampf(1.0 - resistance, 0.0, 1.0),
		flat.z * strength)

## Attack cooldown charge: damage scales 0.2 + 0.8 * charge^2
## (vanilla), charge = elapsed / (20 / attack_speed) ticks.
static func attack_charge(elapsed_ticks: float, attack_speed: float) -> float:
	if attack_speed <= 0.0:
		return 1.0
	return clampf(elapsed_ticks / (TICKS_PER_SECOND / attack_speed), 0.0, 1.0)

static func charged_damage(base_damage: float, charge: float) -> float:
	var c := clampf(charge, 0.0, 1.0)
	return base_damage * (0.2 + 0.8 * c * c)

## Critical hit: falling, airborne, not sprinting/swimming/
## climbing, full-ish charge. x1.5 damage.
static func is_critical(fall_distance: float, on_ground: bool,
		sprinting: bool, in_water: bool, on_ladder: bool,
		charge: float) -> bool:
	return fall_distance > 0.0 and not on_ground and not sprinting \
		and not in_water and not on_ladder and charge > 0.9

static func crit_damage(base_damage: float) -> float:
	return base_damage * 1.5

## Sweep attack: sword, on ground, not sprinting, charge > 0.9.
## Sweep damage = 1 + sweeping_level fraction of base (vanilla:
## level 0 sweeps for 1, each level adds base/ (level+1)... the
## table below is the vanilla result for a plain sword).
static func can_sweep(item: int, on_ground: bool, sprinting: bool,
		charge: float) -> bool:
	return tool_type(item) == "sword" and on_ground and not sprinting \
		and charge > 0.9

static func sweep_damage(base_damage: float, sweeping_level: int) -> float:
	if sweeping_level <= 0:
		return 1.0
	return 1.0 + base_damage * float(sweeping_level) / float(sweeping_level + 1)

const SWEEP_RADIUS := 1.0 # blocks around the target (vanilla ~1)
const SWEEP_KNOCKBACK := 0.4

# --- Bow and arrows ---------------------------------------------------
const BOW_FULL_CHARGE_TICKS := 20.0
const ARROW_GRAVITY := 0.05 # blocks/tick^2
const ARROW_DRAG := 0.99
const ARROW_WATER_DRAG := 0.6
const ARROW_MAX_SPEED := 3.0 # blocks/tick at full draw

## Vanilla draw curve: power = (t^2 + 2t) / 3, t = ticks/20,
## capped at 1; below 0.1 power the arrow just drops.
static func bow_power(draw_ticks: float) -> float:
	var t := clampf(draw_ticks / BOW_FULL_CHARGE_TICKS, 0.0, 1.0)
	return clampf((t * t + 2.0 * t) / 3.0, 0.0, 1.0)

static func bow_can_fire(draw_ticks: float) -> bool:
	return bow_power(draw_ticks) >= 0.1

static func arrow_speed(power: float) -> float:
	return clampf(power, 0.0, 1.0) * ARROW_MAX_SPEED

## Arrow damage: ceil(speed * 2); a full-draw shot crits for a
## random bonus up to +50% (caller rolls crit_roll 0..1).
static func arrow_damage(speed: float, power: float,
		crit_roll: float = 0.0) -> float:
	var damage := ceilf(speed * 2.0)
	if power >= 1.0:
		damage += floorf(clampf(crit_roll, 0.0, 1.0) * damage * 0.5)
	return damage

## One tick of arrow flight. Returns [new_pos, new_velocity].
static func arrow_step(pos: Vector3, velocity: Vector3,
		in_water: bool = false) -> Array:
	var drag := ARROW_WATER_DRAG if in_water else ARROW_DRAG
	var next_vel := velocity * drag
	next_vel.y -= ARROW_GRAVITY
	return [pos + next_vel, next_vel]

## Power enchantment: +25% damage per level, +1 (vanilla
## 1 + 0.25*(level+1) multiplier).
static func power_enchant_multiplier(level: int) -> float:
	return 1.0 if level <= 0 else 1.0 + 0.25 * float(level + 1)

# --- Milk and cures ---------------------------------------------------
## Milk clears ALL status effects, good and bad (vanilla), and
## leaves an empty bucket. Honey only clears poison.
static func milk_cures(effects: Array) -> Dictionary:
	return {"remaining_effects": [], "cured": effects.duplicate(),
		"returns_item": ITEM_BUCKET}

static func honey_cures(effects: Array) -> Dictionary:
	var remaining: Array = []
	var cured: Array = []
	for effect in effects:
		if str(effect) == "poison":
			cured.append(effect)
		else:
			remaining.append(effect)
	return {"remaining_effects": remaining, "cured": cured,
		"returns_item": 0}

static func is_cure_item(item: int) -> bool:
	return item == ITEM_MILK

# --- Fuel -------------------------------------------------------------
## Burn time in ticks (vanilla). One smelt = 200 ticks, so a
## lava bucket (20000) smelts exactly 100 items.
const SMELT_TICKS := 200
const FUEL_TICKS := {
	ITEM_LAVA_BUCKET: 20000,
	ITEM_COAL: 1600,
	PLANKS: 300, DARK_PLANKS: 300,
	LOG: 300, DARK_LOG: 300, OAK_LOG: 300,
	WORKBENCH: 300, CHEST: 300, BOOKSHELF: 300, FENCE: 300,
	ITEM_STICK: 100,
	ITEM_WOOD_PICK: 200, ITEM_WOOD_AXE: 200, ITEM_WOOD_SWORD: 200,
	ITEM_HOE: 200, ITEM_SHOVEL: 200, ITEM_BOW: 300,
	LEAVES: 100, DARK_LEAVES: 100, OAK_LEAVES: 100, SNOW_LEAVES: 100,
	THORNBUSH: 100,
	ITEM_BONE: 0, # bonemeal is not fuel; bone is not either
}

static func fuel_ticks(item: int) -> int:
	return int(FUEL_TICKS.get(item, 0))

static func is_fuel(item: int) -> bool:
	return fuel_ticks(item) > 0

static func items_smelted_by(item: int) -> float:
	return float(fuel_ticks(item)) / float(SMELT_TICKS)

## Lava bucket as fuel leaves the empty bucket (vanilla).
static func fuel_returns_item(item: int) -> int:
	return ITEM_BUCKET if item == ITEM_LAVA_BUCKET else 0

# --- Beds and wrong dimensions ----------------------------------------
const BED_EXPLOSION_POWER := 5.0 # TNT is 4; beds hit harder

## Beds work (sleep + set spawn) only in the realm. In the
## emberdeep/hollow, using one explodes it. Respawn anchors are
## the inverse (emberdeep only) when they exist.
static func bed_usable(dimension: String) -> bool:
	return dimension == "realm"

static func bed_use_result(dimension: String) -> Dictionary:
	if bed_usable(dimension):
		return {"explodes": false, "power": 0.0, "sets_spawn": true,
			"starts_sleep": true}
	return {"explodes": true, "power": BED_EXPLOSION_POWER,
		"sets_spawn": false, "starts_sleep": false, "sets_fire": true}

static func respawn_anchor_usable(dimension: String) -> bool:
	return dimension == "emberdeep"

## Fall damage (vanilla): 1 per block beyond 3, softened by
## feather falling (12%/level) and landing in water/hay.
static func fall_damage(fall_distance: float, feather_falling: int = 0,
		in_water: bool = false, on_hay: bool = false) -> float:
	if in_water:
		return 0.0
	var damage := maxf(floor(fall_distance - 3.0), 0.0)
	if on_hay:
		damage *= 0.2
	damage *= clampf(1.0 - 0.12 * float(feather_falling), 0.0, 1.0)
	return floor(damage)

## Drowning: 300 ticks (15s) of air, then 2 damage per second.
const MAX_AIR_TICKS := 300

static func drowning_damage(air_ticks_left: int) -> float:
	return 2.0 if air_ticks_left <= 0 else 0.0

# --- Core-loop wiring hooks (audit 2026-12-19) -------------------------
## Pure verdicts/tables for the dead ends in docs/CORE_LOOP_AUDIT.md.
## Nothing here is live until main.gd calls it; each hook names its
## intended call site in the audit doc. Numbers already in this file
## (TOOLS, FOODS, fuel, bow) are reused, not re-invented. New ids
## marked PROPOSED are NOT registered in main.gd ITEM_NAMES/icons yet:
## Gord must register them before any recipe using them goes live.
const ITEM_STEW := 261
const ITEM_ROAST := 263
const ITEM_BERRY_PIE := 264
const ITEM_LEATHER := 267
const ITEM_FEATHER := 272
const ITEM_CHISEL := 345
const ITEM_ARROW := 362
const ITEM_COOKED_FISH_PROPOSED := 363 # unregistered; see above
const ITEM_IRON_SWORD_PROPOSED := 364 # unregistered; see above

## Melee damage for every craftable tool, from the TOOLS table.
## main.gd attack_damage() today covers only wood sword/axe,
## stone/wood pick and hoe, so stone sword and both graveiron
## tools hit for fist damage (1). Wire: replace that match with
## this call (mod-item override stays in main).
static func attack_damage_for(item: int) -> int:
	if not is_tool(item):
		return 1
	return maxi(1, int(round(tool_damage(item))))

## Which planks a log species yields. Darkwood has its own plank
## block (78) but no recipe today; steppe oak has no plank block,
## so it yields pine planks (current shaped-grid behavior).
static func log_plank_output(log_block: int) -> int:
	match log_block:
		LOG, OAK_LOG:
			return PLANKS
		DARK_LOG:
			return DARK_PLANKS
		_:
			return 0

## Ingredient equivalence for list crafting, mirroring the shaped
## grid's wood-variant rule (match_shaped in main.gd). List recipes
## today accept only LOG/PLANKS, so darkwood/oak logs are dead
## weight in the recipe book.
static func ingredient_matches(want: int, got: int) -> bool:
	if want == got:
		return true
	if want in LOG_BLOCKS and got in LOG_BLOCKS:
		return true
	if want in PLANK_BLOCKS and got in PLANK_BLOCKS:
		return true
	return false

## List-mode recipes that close shaped-only / missing core items.
## Same Dictionary shape as main.gd RECIPES; Gord appends these
## (dedupe by "name") or folds them into RECIPES directly.
## Entries with "requires_registration" use a PROPOSED id and must
## not go live until main registers that id's name/icon.
static func core_loop_recipes() -> Array:
	return [
		{"name": "Darkwood Planks x4", "out": [DARK_PLANKS, 4],
			"in": [[DARK_LOG, 1]], "bench": false},
		{"name": "Chest", "out": [CHEST, 1],
			"in": [[PLANKS, 8]], "bench": true},
		{"name": "Bed", "out": [BED, 1],
			"in": [[ITEM_WOOL, 3], [PLANKS, 3]], "bench": true},
		{"name": "Bookshelf", "out": [BOOKSHELF, 1],
			"in": [[PLANKS, 6], [PRODUCE_BASE, 2],
				[PRODUCE_BASE + 4, 1]], "bench": true},
		{"name": "Fence x3", "out": [FENCE, 3],
			"in": [[PLANKS, 4], [ITEM_STICK, 2]], "bench": true},
		{"name": "Lantern", "out": [LANTERN, 1],
			"in": [[ITEM_IRON_INGOT, 2], [EMBER, 1]], "bench": true},
		{"name": "Stone Bricks x4", "out": [STONE_BRICKS, 4],
			"in": [[STONE, 4]], "bench": true},
		{"name": "Chisel", "out": [ITEM_CHISEL, 1],
			"in": [[ITEM_IRON_INGOT, 1], [ITEM_STICK, 1]],
			"bench": true},
		{"name": "Cooked Fish", "out": [ITEM_COOKED_FISH_PROPOSED, 1],
			"in": [[ITEM_FISH, 1]], "bench": false, "furnace": true,
			"requires_registration": true},
		{"name": "Graveiron Sword",
			"out": [ITEM_IRON_SWORD_PROPOSED, 1],
			"in": [[ITEM_IRON_INGOT, 2], [ITEM_STICK, 1]],
			"bench": true, "requires_registration": true},
	]

## Full harvest yield for a crop block: list of [item, count].
## Mature crops return seed + produce so a planted field can
## replant itself; today main.gd block_drop() returns produce
## only, so every seed is one-shot and farming cannot sustain.
## Wire: block_drop() crop branch returns this list (spawn each),
## or block_drop grows a multi-drop sibling.
static func crop_harvest_drops(block: int) -> Array:
	if not is_crop(block):
		return []
	var species := (block - CROP_BASE) / 3
	if crop_stage(block) >= CROP_MAX_STAGE:
		return [[PRODUCE_BASE + species, 2], [SEED_BASE + species, 1]]
	return [[SEED_BASE + species, 1]]

## Sleep verdict in main.gd's time_of_day units (0=midnight,
## 0.25=sunrise, 0.5=noon, 0.75=sunset; is_night() is tod<0.23 or
## tod>0.77). The /sleep command window (0.55..0.95) disagrees
## with is_night(): it allows afternoon sleep and refuses the
## post-midnight hours. Wire: bed interact + /sleep both call
## this; on ok, set time_of_day=wake_tod, spawn, days_since_sleep=0.
static func sleep_verdict(time_of_day: float, dimension: String,
		monsters_nearby: bool, thunderstorm: bool = false) -> Dictionary:
	var bed := bed_use_result(dimension)
	if bool(bed["explodes"]):
		return {"ok": false, "reason": "wrong_dimension",
			"explodes": true, "power": float(bed["power"]),
			"wake_tod": time_of_day, "sets_spawn": false}
	if monsters_nearby:
		return {"ok": false, "reason": "monsters_nearby",
			"explodes": false, "power": 0.0,
			"wake_tod": time_of_day, "sets_spawn": false}
	var tod := fposmod(time_of_day, 1.0)
	var night := tod < 0.23 or tod > 0.77
	if not night and not thunderstorm:
		return {"ok": false, "reason": "not_night",
			"explodes": false, "power": 0.0,
			"wake_tod": time_of_day, "sets_spawn": false}
	return {"ok": true, "reason": "", "explodes": false, "power": 0.0,
		"wake_tod": 0.28, "sets_spawn": true}

## One bow shot verdict. main.gd has bow/arrow recipes but no
## firing path at all; fire_projectile() exists for skeletons.
## Wire: held bow + place/use hold-release (both controls) calls
## this, consumes one arrow, fire_projectile(pos, dir*speed, dmg).
static func bow_shot(draw_seconds: float, arrows: int) -> Dictionary:
	var draw_ticks := maxf(draw_seconds, 0.0) * TICKS_PER_SECOND
	if arrows <= 0:
		return {"ok": false, "reason": "no_arrows", "power": 0.0,
			"speed": 0.0, "damage": 0, "consume_arrow": 0}
	if not bow_can_fire(draw_ticks):
		return {"ok": false, "reason": "draw_too_short",
			"power": bow_power(draw_ticks), "speed": 0.0,
			"damage": 0, "consume_arrow": 0}
	var power := bow_power(draw_ticks)
	var speed := arrow_speed(power) # blocks/tick
	return {"ok": true, "reason": "", "power": power,
		"speed": speed * TICKS_PER_SECOND, # blocks/second for main
		"damage": int(arrow_damage(speed, power, 0.0)),
		"consume_arrow": 1}

## Which item takes shield wear. Today damage_player() calls
## damage_held_tool(1) even when the shield is in the offhand, so
## blocking wears (and can break) the held tool instead.
static func shield_wear_item(held_item: int, offhand_item: int) -> int:
	if held_item == ITEM_SHIELD or offhand_item == ITEM_SHIELD:
		return ITEM_SHIELD
	return 0

## Deterministic block drops mirroring main.gd block_drop(), for
## the agent client's table (agent/argutara_agent.py DROPS maps
## ores to essence ids 280/283/284/285/286 today — wrong items).
## Chance drops (leaves->apple) are omitted: agent must not
## guarantee them. Counts >1 are in agent_drop_counts().
static func agent_drop_table() -> Dictionary:
	return {
		GRASS: DIRT, SNOW: DIRT, STONE: COBBLE,
		COAL_ORE: ITEM_COAL, COPPER_ORE: 108, # raw copper
		IRON_ORE: 109, # raw graveiron
		GOLD_ORE: ITEM_RAW_GOLD, STARGLASS_ORE: ITEM_STARGLASS,
	}

static func agent_drop_counts() -> Dictionary:
	return {COAL_ORE: 2, COPPER_ORE: 2, STARGLASS_ORE: 2}

## Proposed XP awards (Argutara design values, NOT verified
## Minecraft numbers; Tyler/Gord to lock). Today gain_xp() is
## only called by grave retrieval, so XP level can never rise
## in normal play and enchanting has no earnable currency.
static func xp_for_action(action: String) -> int:
	match action:
		"mine_coal":
			return 1
		"mine_ore":
			return 2
		"kill_hostile":
			return 5
		"kill_passive":
			return 2
		"breed":
			return 3
		"harvest_mature_crop":
			return 1
		"smelt":
			return 1
		"trade":
			return 2
		_:
			return 0

## Repeatable animal yields need a state gate: today empty-hand
## interact shears/milks with no sheared/cooldown state, so wool
## and milk are infinite per animal. Caller owns the state dict
## ({sheared: bool, milk_cooldown: float}); this is the verdict.
static func animal_yield_verdict(mob_type: String, item: int,
		state: Dictionary) -> Dictionary:
	if mob_type == "sheep" and item == ITEM_SHEARS:
		if bool(state.get("sheared", false)):
			return {"ok": false, "reason": "already_sheared",
				"item": 0, "count": 0}
		return {"ok": true, "reason": "", "item": ITEM_WOOL, "count": 2}
	if mob_type == "cow" and item == ITEM_BUCKET:
		if float(state.get("milk_cooldown", 0.0)) > 0.0:
			return {"ok": false, "reason": "milk_cooldown",
				"item": 0, "count": 0}
		return {"ok": true, "reason": "", "item": ITEM_MILK, "count": 1}
	return {"ok": false, "reason": "no_yield", "item": 0, "count": 0}

# --- Selftest ----------------------------------------------------------
static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)

static func selftest() -> Array:
	var f: Array = []

	# Tool definitions: every id the brief names exists, sane fields.
	for item in [ITEM_WOOD_PICK, ITEM_WOOD_AXE, ITEM_WOOD_SWORD,
			ITEM_STONE_PICK, ITEM_HOE, ITEM_SHOVEL, ITEM_SHEARS,
			ITEM_IRON_PICK, ITEM_IRON_AXE, ITEM_STONE_AXE,
			ITEM_STONE_SWORD, ITEM_BOW, ITEM_SHIELD, ITEM_BONEMEAL]:
		_expect(f, is_tool(item), "missing tool def %d" % item)
		_expect(f, tool_type(item) != "", "tool %d has no type" % item)
	_expect(f, tool_tier(ITEM_WOOD_PICK) == 1, "wood pick tier")
	_expect(f, tool_tier(ITEM_STONE_PICK) == 2, "stone pick tier")
	_expect(f, tool_tier(ITEM_IRON_PICK) == 3, "iron pick tier")
	_expect(f, max_durability(ITEM_WOOD_PICK) == 59, "wood durability")
	_expect(f, max_durability(ITEM_STONE_PICK) == 131, "stone durability")
	_expect(f, max_durability(ITEM_IRON_PICK) == 250, "iron durability")
	_expect(f, max_durability(ITEM_SHEARS) == 238, "shears durability")
	_expect(f, max_durability(ITEM_BOW) == 384, "bow durability")
	_expect(f, max_durability(ITEM_SHIELD) == 336, "shield durability")
	_expect(f, max_durability(ITEM_BONEMEAL) == -1, "bonemeal consumable")

	# Required-tool matrix.
	var matrix := [
		[STONE, "pickaxe", 1], [COBBLE, "pickaxe", 1],
		[FURNACE, "pickaxe", 1], [COAL_ORE, "pickaxe", 1],
		[COPPER_ORE, "pickaxe", 1], [IRON_ORE, "pickaxe", 2],
		[GOLD_ORE, "pickaxe", 2], [STARGLASS_ORE, "pickaxe", 2],
		[EMBER, "pickaxe", 2], [LOG, "", 0], [DARK_LOG, "", 0],
		[OAK_LOG, "", 0], [PLANKS, "", 0], [DARK_PLANKS, "", 0],
		[DIRT, "", 0], [GRASS, "", 0], [SAND, "", 0],
		[GRAVEL, "", 0], [SNOW, "", 0], [MUD, "", 0],
		[LEAVES, "", 0], [OAK_LEAVES, "", 0],
		[CROP_BASE, "", 0], [CROP_BASE + 2, "", 0],
		[BEDROCK, "unbreakable", 999],
	]
	for row in matrix:
		var req := required_tool(int(row[0]))
		_expect(f, str(req[0]) == str(row[1]) and int(req[1]) == int(row[2]),
			"required_tool(%d) = %s, want [%s, %d]" % [row[0], str(req), row[1], row[2]])

	# can_harvest: tier gates and Tyler's stricter drops.
	_expect(f, can_harvest(ITEM_WOOD_PICK, STONE), "wood pick harvests stone")
	_expect(f, can_harvest(ITEM_WOOD_PICK, COAL_ORE), "wood pick harvests coal")
	_expect(f, not can_harvest(ITEM_WOOD_PICK, IRON_ORE), "wood pick no iron drop")
	_expect(f, can_harvest(ITEM_STONE_PICK, IRON_ORE), "stone pick harvests iron")
	_expect(f, can_harvest(ITEM_IRON_PICK, STARGLASS_ORE), "iron pick starglass")
	_expect(f, can_harvest(0, DIRT), "hand harvests dirt (MC parity)")
	_expect(f, can_harvest(ITEM_SHOVEL, DIRT), "shovel harvests dirt")
	_expect(f, can_harvest(0, LOG), "hand harvests log (MC parity)")
	_expect(f, can_harvest(ITEM_WOOD_AXE, LOG), "axe harvests log")
	_expect(f, can_harvest(ITEM_STONE_AXE, PLANKS), "stone axe planks")
	_expect(f, can_harvest(0, LEAVES), "hand harvests leaves (MC parity)")
	_expect(f, can_harvest(ITEM_SHEARS, LEAVES), "shears harvest leaves")
	_expect(f, can_harvest(0, CROP_BASE + 2), "crops by hand")
	_expect(f, not can_harvest(ITEM_IRON_PICK, BEDROCK), "bedrock never")

	# Break formula (vanilla hardness values where they differ).
	_expect(f, break_ticks(1.5, ITEM_WOOD_PICK, STONE) == 23,
		"stone/wood pick ticks %d" % break_ticks(1.5, ITEM_WOOD_PICK, STONE))
	_expect(f, break_ticks(1.5, 0, STONE) == 150, "stone by hand ticks")
	_expect(f, break_ticks(3.5, ITEM_WOOD_PICK, IRON_ORE) == 175,
		"iron ore wood pick slow-no-drop ticks")
	_expect(f, break_ticks(3.5, ITEM_STONE_PICK, IRON_ORE) == 27,
		"iron ore stone pick ticks")
	_expect(f, break_ticks(0.5, 0, DIRT) == 15, "dirt by hand ticks")
	_expect(f, break_ticks(0.5, ITEM_SHOVEL, DIRT) == 8, "dirt shovel ticks")
	_expect(f, break_ticks(1.5, ITEM_WOOD_AXE, LOG) == 23, "log axe ticks")
	_expect(f, break_ticks(0.2, ITEM_SHEARS, LEAVES) == 1, "leaves shears ticks")
	_expect(f, is_inf(break_seconds(-1.0, ITEM_IRON_PICK, BEDROCK)),
		"bedrock break time infinite")
	_expect(f, break_seconds(0.0, 0, CROP_BASE) == 0.0, "zero hardness instant")
	_expect(f, break_seconds_modified(1.5, ITEM_IRON_PICK, STONE,
		{"efficiency": 5}) < break_seconds(1.5, ITEM_IRON_PICK, STONE),
		"efficiency speeds mining")
	_expect(f, break_seconds_modified(1.5, ITEM_IRON_PICK, STONE,
		{"airborne": true}) > break_seconds(1.5, ITEM_IRON_PICK, STONE),
		"airborne slows mining")

	# Durability wear rules.
	_expect(f, durability_cost(ITEM_WOOD_SWORD, "mine") == 2, "sword mine cost")
	_expect(f, durability_cost(ITEM_WOOD_PICK, "hit") == 2, "pick hit cost")
	_expect(f, durability_cost(ITEM_WOOD_AXE, "hit") == 1, "axe hit cost")
	_expect(f, durability_cost(ITEM_BOW, "shoot") == 1, "bow shot cost")
	var worn := damage_tool(ITEM_WOOD_PICK, 58, 1)
	# damage == durability means broken; 58+1=59 hits it exactly.
	_expect(f, bool(worn["broken"]) and int(worn["remaining"]) == 0,
		"pick breaks at full wear: " + str(worn))
	var nearly := damage_tool(ITEM_WOOD_PICK, 57, 1)
	_expect(f, not bool(nearly["broken"]) and int(nearly["remaining"]) == 1,
		"pick one wear from breaking")
	var fresh := damage_tool(ITEM_IRON_PICK, 0, 1)
	_expect(f, int(fresh["remaining"]) == 249, "iron pick remaining")
	_expect(f, unbreaking_skip_chance(3) == 0.75, "unbreaking III chance")
	_expect(f, combined_durability(ITEM_WOOD_PICK, 10, 10) == 22,
		"combine bonus durability")

	# Hunger / sprint / regen / starve.
	_expect(f, not can_sprint(6) and can_sprint(7), "sprint hunger gate")
	var ate := eat(10, 0.0, ITEM_BREAD)
	_expect(f, int(ate["hunger"]) == 15 and float(ate["saturation"]) == 6.0,
		"bread eat result " + str(ate))
	var drained := apply_exhaustion(
		{"hunger": 20, "saturation": 5.0, "exhaustion": 0.0}, 12.0)
	_expect(f, int(drained["hunger"]) == 20
		and float(drained["saturation"]) == 2.0, "exhaustion drains saturation")
	var starved := apply_exhaustion(
		{"hunger": 3, "saturation": 0.0, "exhaustion": 0.0}, 8.0)
	_expect(f, int(starved["hunger"]) == 1, "exhaustion drains hunger")
	_expect(f, bool(regen_rule(20, 5.0, 10.0)["can_regen"])
		and int(regen_rule(20, 5.0, 10.0)["interval_ticks"]) == 10,
		"fast regen")
	_expect(f, int(regen_rule(18, 0.0, 10.0)["interval_ticks"]) == 80,
		"slow regen")
	_expect(f, not bool(regen_rule(17, 0.0, 10.0)["can_regen"]), "no regen at 17")
	_expect(f, not bool(regen_rule(20, 5.0, 10.0, false)["can_regen"]),
		"gamerule gates regen")
	_expect(f, float(starve_rule(0, 5.0, "easy")["floor_hp"]) == 10.0
		and not bool(starve_rule(0, 5.0, "easy")["can_starve"]), "easy starve floor")
	_expect(f, bool(starve_rule(0, 5.0, "hard")["can_starve"]), "hard starves")
	_expect(f, not bool(starve_rule(0, 5.0, "peaceful")["can_starve"]),
		"peaceful never starves")

	# Sleep / insomnia.
	_expect(f, is_night_tick(13000) and not is_night_tick(1000), "night ticks")
	_expect(f, bool(can_sleep(13000, false, false)["ok"]), "can sleep at night")
	_expect(f, not bool(can_sleep(1000, false, false)["ok"]), "no day sleep")
	_expect(f, bool(can_sleep(1000, true, false)["ok"]), "thunderstorm sleep")
	_expect(f, str(can_sleep(13000, false, true)["reason"]) == "monsters_nearby",
		"monsters block sleep")
	_expect(f, sleepers_needed(4, 50) == 2, "sleepers needed")
	_expect(f, phantom_spawn_chance(71999) == 0.0, "no phantoms before 3 days")
	_expect(f, phantom_spawn_chance(72000) > 0.0, "phantoms after 3 days")
	_expect(f, phantom_spawn_chance(200000, false) == 0.0, "doInsomnia off")

	# XP curve / orbs / enchanting / grave.
	_expect(f, xp_for_level(7) == 91, "xp level 7")
	_expect(f, xp_for_level(16) == 352, "xp level 16")
	_expect(f, xp_for_level(30) == 1395, "xp level 30")
	_expect(f, xp_to_next_level(15) == 37, "xp to next at 15")
	_expect(f, xp_to_next_level(30) == 112, "xp to next at 30")
	var lvl := level_from_xp(91)
	_expect(f, int(lvl[0]) == 7 and int(lvl[1]) == 0, "level from xp")
	var orbs := split_xp_orbs(100)
	var orb_sum := 0
	for orb in orbs:
		orb_sum += int(orb)
	_expect(f, orb_sum == 100 and int(orbs[0]) == 73, "orb split " + str(orbs))
	var opts := enchant_options(15, 8, 15)
	_expect(f, int(opts[2]["required_level"]) == 30, "enchant top option 30")
	_expect(f, int(opts[0]["lapis_cost"]) == 1
		and int(opts[2]["lapis_cost"]) == 3, "enchant lapis costs")
	_expect(f, can_enchant(30, opts[2]) and not can_enchant(29, opts[2]),
		"enchant level gate")
	_expect(f, anvil_prior_work_penalty(3) == 7, "anvil penalty")
	_expect(f, vanilla_death_xp_drop(30) == 100, "vanilla death xp cap")
	_expect(f, grave_xp_recovered(1000) == 500, "grave xp half back")
	_expect(f, grave_xp_lost(1000) == 500, "grave xp half lost")
	_expect(f, grave_xp_stored(1000, true) == 0, "keepInventory no grave")

	# Gravity / support / fire.
	_expect(f, should_fall(SAND, AIR) and should_fall(GRAVEL, WATER),
		"gravity blocks fall")
	_expect(f, not should_fall(SAND, STONE), "sand rests on stone")
	_expect(f, not should_fall(DIRT, AIR), "dirt does not fall")
	_expect(f, pops_without_support(CROP_BASE, DIRT), "crop needs farmland")
	_expect(f, not pops_without_support(CROP_BASE, FARMLAND), "crop on farmland")
	_expect(f, is_flammable(PLANKS) and not is_flammable(STONE), "flammability")
	_expect(f, fire_spread_chance(LEAVES) > fire_spread_chance(LOG),
		"leaves catch faster than logs")
	_expect(f, fire_spread_chance(PLANKS, false, false) == 0.0,
		"doFireTick off stops spread")
	_expect(f, lava_can_ignite(PLANKS, 2, 1, -2)
		and not lava_can_ignite(PLANKS, 3, 0, 0), "lava ignition box")

	# Daylight burn / spawn light / caps / despawn / items.
	_expect(f, burns_in_daylight("zombie", true, true, false, false),
		"zombie burns at noon")
	_expect(f, not burns_in_daylight("zombie", true, true, false, true),
		"helmet saves zombie")
	_expect(f, not burns_in_daylight("creeper", true, true, false, false),
		"creeper does not burn")
	_expect(f, can_hostile_spawn(0, 0, false, true), "hostile spawns dark")
	_expect(f, not can_hostile_spawn(1, 0, false, true), "light blocks hostile")
	_expect(f, not can_hostile_spawn(0, 15, true, true), "daylight blocks hostile")
	_expect(f, mob_cap("hostile", 2) == 140, "hostile cap scales")
	_expect(f, spawn_allowed("passive", 9) and not spawn_allowed("passive", 10),
		"passive cap gate")
	_expect(f, despawn_verdict(200.0) == "instant", "far despawn instant")
	_expect(f, despawn_verdict(64.0) == "random", "mid despawn random")
	_expect(f, despawn_verdict(10.0) == "keep", "near mob kept")
	_expect(f, despawn_verdict(200.0, true) == "keep", "named mob kept")
	_expect(f, item_despawned(300.0) and not item_despawned(299.0),
		"item despawn 300s")
	_expect(f, item_despawned(1.0, true), "lava eats items instantly")

	# Gamerules.
	var defaults := gamerule_defaults()
	_expect(f, bool(defaults["doDaylightCycle"])
		and not bool(defaults["keepInventory"])
		and int(defaults["randomTickSpeed"]) == 3, "gamerule defaults")
	_expect(f, bool(parse_gamerule("keepInventory", "true")["ok"]),
		"parse bool gamerule")
	_expect(f, not bool(parse_gamerule("keepInventory", "yes")["ok"]),
		"reject non-bool gamerule value")
	_expect(f, int(parse_gamerule("randomTickSpeed", "10")["value"]) == 10,
		"parse int gamerule")
	_expect(f, not bool(parse_gamerule("playersSleepingPercentage", "101")["ok"]),
		"bounded gamerule range")
	_expect(f, not bool(parse_gamerule("noSuchRule", "true")["ok"]),
		"unknown gamerule rejected")
	var applied := apply_gamerule(defaults, "keepInventory", "true")
	_expect(f, bool(applied["ok"])
		and bool(gamerule(applied["rules"], "keepInventory"))
		and not bool(defaults["keepInventory"]), "apply gamerule is pure")

	# Villager gossip / workstations.
	var gossip := add_gossip({}, "major_positive", 2)
	_expect(f, villager_reputation(gossip) == 40, "cure gossip reputation")
	_expect(f, villager_price(10, 40) == 8, "good rep discount")
	_expect(f, villager_price(10, -100) == 15, "bad rep surcharge")
	_expect(f, villager_price(1, 1000) == 1, "price floor 1")
	var decayed := decay_gossip({"trading": 2}, 0)
	_expect(f, int(decayed.get("trading", 0)) == 1, "gossip decays")
	_expect(f, workstation_for_profession("farmer") == "composter",
		"farmer workstation")
	_expect(f, profession_for_workstation("lectern") == "librarian",
		"lectern profession")
	_expect(f, can_claim_workstation("unemployed", "composter", 10.0, false),
		"unemployed claims workstation")
	_expect(f, not can_claim_workstation("farmer", "lectern", 10.0, false),
		"farmer cannot take lectern")
	_expect(f, villager_level(70) == 3, "villager trade level")

	# Portal 1:8.
	var dest := portal_destination(Vector3(800, 70, -400), "realm", "emberdeep")
	_expect(f, dest == Vector3(100, 70, -50), "portal 1:8 destination " + str(dest))
	var back := portal_destination(dest, "emberdeep", "realm")
	_expect(f, back == Vector3(800, 70, -400), "portal round trip")
	_expect(f, portal_link_radius("emberdeep") == 16.0
		and portal_link_radius("realm") == 128.0, "portal link radii")
	_expect(f, portal_frame_valid(4, 5, 10), "minimum portal frame")
	_expect(f, not portal_frame_valid(3, 5, 10), "too-narrow portal frame")

	# Lightning / snow.
	_expect(f, bool(lightning_effects("creeper")["charged"]), "charged creeper")
	_expect(f, str(lightning_effects("villager")["transforms_to"]) == "witch",
		"villager to witch")
	_expect(f, snow_layer_tick(0, true, true, 0, 8) == 1, "snow accumulates")
	_expect(f, snow_layer_tick(8, true, true, 0, 8) == 8, "snow layer cap")
	_expect(f, snow_layer_tick(3, false, true, 15, 8) == 2, "snow melts in light")
	_expect(f, snow_height(8) == 1.0, "8 snow layers = full block")

	# Farmland / bonemeal.
	var moist := farmland_moisture_tick(0, true, false)
	_expect(f, int(moist["moisture"]) == 7, "hydrated farmland")
	var dry := farmland_moisture_tick(0, false, false)
	_expect(f, bool(dry["reverts_to_dirt"]), "dry empty farmland reverts")
	_expect(f, water_hydrates(4, 1, -4) and not water_hydrates(5, 0, 0),
		"hydration radius")
	_expect(f, trample_chance(0.4) == 0.0 and trample_chance(3.0) > 0.5,
		"trample chance")
	_expect(f, crop_growth_chance(8, 7, 0, 0) == 0.0, "crops need light")
	_expect(f, crop_growth_chance(15, 7, 0, 0)
		> crop_growth_chance(15, 0, 0, 0), "hydrated crops grow faster")
	_expect(f, can_till(GRASS, AIR) and not can_till(STONE, AIR), "tilling")
	var bone := bonemeal_crop_result(CROP_BASE, 0.9)
	_expect(f, bool(bone["ok"]) and int(bone["new_block"]) == CROP_BASE + 2,
		"bonemeal high roll matures crop")
	_expect(f, not bool(bonemeal_crop_result(CROP_BASE + 2, 0.9)["ok"]),
		"bonemeal wasted on mature crop")

	# Breeding / taming.
	_expect(f, is_breeding_food("cow", PRODUCE_BASE), "cow eats rye")
	_expect(f, is_breeding_food("chicken", SEED_BASE), "chicken eats seeds")
	_expect(f, can_breed("pig", PRODUCE_BASE + 1, false, 0.0), "pig breeds")
	_expect(f, not can_breed("pig", PRODUCE_BASE + 1, true, 0.0),
		"babies do not breed")
	_expect(f, is_taming_food("wolf", ITEM_BONE), "wolf tames on bone")
	_expect(f, absf(tame_chance("wolf", ITEM_BONE) - 1.0 / 3.0) < 0.001,
		"wolf tame chance")
	_expect(f, tame_chance("wolf", ITEM_APPLE) == 0.0, "apple does not tame wolf")

	# Shield / knockback / crit / sweep.
	var blocked := shield_block(10.0, 30.0)
	_expect(f, bool(blocked["blocked"])
		and float(blocked["damage_taken"]) == 0.0
		and int(blocked["shield_wear"]) == 10, "shield blocks frontal hit")
	_expect(f, not bool(shield_block(10.0, 180.0)["blocked"]),
		"shield does not block backstab")
	_expect(f, not bool(shield_block(10.0, 0.0, "piercing")["blocked"]),
		"piercing ignores shield")
	_expect(f, shield_damage_for_block(2.0) == 0, "small hits spare shield")
	_expect(f, shield_disable_chance(ITEM_WOOD_AXE) == 0.25, "axe disables shield")
	var kb := knockback_vector(Vector3(1, 0, 0), 0, false, 0.0)
	_expect(f, absf(kb.x - 0.4) < 0.001 and absf(kb.y - 0.4) < 0.001,
		"base knockback " + str(kb))
	_expect(f, knockback_vector(Vector3(1, 0, 0), 2).x > kb.x,
		"knockback enchant adds push")
	_expect(f, knockback_vector(Vector3(1, 0, 0), 0, false, 1.0) == Vector3.ZERO,
		"full resistance negates knockback")
	_expect(f, is_critical(1.0, false, false, false, false, 1.0), "falling crit")
	_expect(f, not is_critical(1.0, false, true, false, false, 1.0),
		"no sprint crit")
	_expect(f, crit_damage(4.0) == 6.0, "crit x1.5")
	_expect(f, can_sweep(ITEM_WOOD_SWORD, true, false, 1.0), "sword sweep")
	_expect(f, not can_sweep(ITEM_WOOD_AXE, true, false, 1.0), "axe no sweep")
	_expect(f, sweep_damage(4.0, 0) == 1.0, "plain sweep damage")
	_expect(f, charged_damage(10.0, 1.0) == 10.0
		and charged_damage(10.0, 0.0) == 2.0, "attack charge scaling")

	# Bow / arrows.
	_expect(f, bow_power(20.0) == 1.0, "full draw power")
	_expect(f, absf(bow_power(10.0) - 0.4167) < 0.001, "half draw power")
	_expect(f, not bow_can_fire(1.0) and bow_can_fire(20.0), "bow fire gate")
	_expect(f, arrow_damage(3.0, 1.0, 0.0) == 6.0, "full draw arrow damage")
	_expect(f, arrow_damage(3.0, 1.0, 1.0) == 9.0, "arrow crit bonus")
	var step := arrow_step(Vector3.ZERO, Vector3(3, 0, 0))
	var vel: Vector3 = step[1]
	_expect(f, vel.y < 0.0 and vel.x < 3.0, "arrow gravity and drag")
	_expect(f, power_enchant_multiplier(5) == 2.5, "power V multiplier")

	# Milk / fuel / beds / falling.
	var cured := milk_cures(["poison", "speed"])
	_expect(f, (cured["remaining_effects"] as Array).is_empty()
		and int(cured["returns_item"]) == ITEM_BUCKET, "milk clears everything")
	var honey := honey_cures(["poison", "speed"])
	_expect(f, (honey["remaining_effects"] as Array) == ["speed"],
		"honey only clears poison")
	_expect(f, fuel_ticks(ITEM_LAVA_BUCKET) == 20000, "lava fuel ticks")
	_expect(f, items_smelted_by(ITEM_LAVA_BUCKET) == 100.0,
		"lava bucket smelts 100")
	_expect(f, fuel_ticks(ITEM_COAL) == 1600, "coal fuel ticks")
	_expect(f, fuel_returns_item(ITEM_LAVA_BUCKET) == ITEM_BUCKET,
		"lava fuel returns bucket")
	_expect(f, bed_usable("realm") and not bed_usable("emberdeep"),
		"bed dimension rule")
	_expect(f, bool(bed_use_result("hollow")["explodes"])
		and float(bed_use_result("hollow")["power"]) == 5.0,
		"bed explodes in wrong dimension")
	_expect(f, fall_damage(3.0) == 0.0 and fall_damage(10.0) == 7.0,
		"fall damage curve")
	_expect(f, fall_damage(20.0, 0, true) == 0.0, "water breaks falls")

	# Core-loop hooks (audit 2026-12-19): every craftable tool
	# out-damages or matches the fist per the TOOLS table; the
	# previously fist-damage tools are the regression cases.
	_expect(f, attack_damage_for(ITEM_STONE_SWORD) == 5,
		"stone sword damage")
	_expect(f, attack_damage_for(ITEM_IRON_PICK) == 4,
		"graveiron pick damage")
	_expect(f, attack_damage_for(ITEM_IRON_AXE) == 9,
		"graveiron axe damage")
	_expect(f, attack_damage_for(ITEM_STONE_AXE) == 9,
		"stone axe damage")
	_expect(f, attack_damage_for(ITEM_WOOD_SWORD) == 4
		and attack_damage_for(0) == 1
		and attack_damage_for(ITEM_BOW) == 1, "fist/bow melee damage")
	_expect(f, log_plank_output(LOG) == PLANKS
		and log_plank_output(OAK_LOG) == PLANKS
		and log_plank_output(DARK_LOG) == DARK_PLANKS
		and log_plank_output(STONE) == 0, "log plank outputs")
	_expect(f, ingredient_matches(LOG, DARK_LOG)
		and ingredient_matches(PLANKS, DARK_PLANKS)
		and not ingredient_matches(LOG, PLANKS)
		and not ingredient_matches(STONE, COBBLE),
		"wood ingredient equivalence")
	var core_recipes := core_loop_recipes()
	var core_names := {}
	for recipe in core_recipes:
		core_names[str(recipe["name"])] = recipe
		_expect(f, int(recipe["out"][1]) > 0
			and not (recipe["in"] as Array).is_empty(),
			"core recipe shape " + str(recipe["name"]))
	for needed in ["Darkwood Planks x4", "Chest", "Bed", "Bookshelf",
			"Fence x3", "Lantern", "Stone Bricks x4", "Chisel"]:
		_expect(f, core_names.has(needed)
			and not bool(core_names[needed].get(
				"requires_registration", false)),
			"core recipe live-ready " + needed)
	_expect(f, bool(core_names["Cooked Fish"].get(
		"requires_registration", false))
		and bool(core_names["Graveiron Sword"].get(
			"requires_registration", false)),
		"proposed-id recipes gated on registration")
	# Farming must replant itself: mature yield includes the seed.
	for species in 11:
		var mature := crop_harvest_drops(CROP_BASE + species * 3 + 2)
		_expect(f, mature.size() == 2
			and int(mature[0][0]) == PRODUCE_BASE + species
			and int(mature[1][0]) == SEED_BASE + species
			and int(mature[1][1]) >= 1,
			"mature crop replants species %d" % species)
	_expect(f, crop_harvest_drops(CROP_BASE) == [[SEED_BASE, 1]],
		"immature crop returns seed")
	_expect(f, crop_harvest_drops(STONE).is_empty(),
		"non-crop has no harvest drops")
	# Sleep window agrees with main is_night(), incl. post-midnight.
	_expect(f, bool(sleep_verdict(0.85, "realm", false)["ok"]),
		"sleep evening")
	_expect(f, bool(sleep_verdict(0.05, "realm", false)["ok"]),
		"sleep post-midnight")
	_expect(f, not bool(sleep_verdict(0.60, "realm", false)["ok"]),
		"no afternoon sleep")
	_expect(f, not bool(sleep_verdict(0.50, "realm", false)["ok"])
		and bool(sleep_verdict(0.50, "realm", false, true)["ok"]),
		"thunderstorm day sleep")
	_expect(f, str(sleep_verdict(0.85, "realm", true)["reason"])
		== "monsters_nearby", "monsters block bed sleep")
	_expect(f, bool(sleep_verdict(0.85, "emberdeep", false)["explodes"]),
		"bed explodes in emberdeep")
	# Bow: full draw fires, tap and empty quiver do not.
	var shot := bow_shot(1.0, 3)
	_expect(f, bool(shot["ok"]) and float(shot["power"]) == 1.0
		and int(shot["consume_arrow"]) == 1
		and int(shot["damage"]) >= 6, "full-draw bow shot " + str(shot))
	_expect(f, not bool(bow_shot(1.0, 0)["ok"]), "bow needs arrows")
	_expect(f, not bool(bow_shot(0.01, 3)["ok"]), "bow tap does not fire")
	_expect(f, shield_wear_item(ITEM_WOOD_SWORD, ITEM_SHIELD)
		== ITEM_SHIELD and shield_wear_item(ITEM_SHIELD, 0) == ITEM_SHIELD
		and shield_wear_item(ITEM_WOOD_SWORD, 0) == 0,
		"shield wear targets shield, not held tool")
	# Agent drop table: ores drop raw materials, never essences.
	var agent_drops := agent_drop_table()
	_expect(f, int(agent_drops[COAL_ORE]) == ITEM_COAL
		and int(agent_drops[IRON_ORE]) == 109
		and int(agent_drops[GOLD_ORE]) == ITEM_RAW_GOLD
		and int(agent_drops[STARGLASS_ORE]) == ITEM_STARGLASS,
		"agent ore drops are raw materials")
	for drop_item in agent_drops.values():
		_expect(f, int(drop_item) < 280 or int(drop_item) > 286,
			"agent drop is not an essence %d" % int(drop_item))
	_expect(f, int(agent_drop_counts()[COAL_ORE]) == 2,
		"agent coal drop count")
	_expect(f, xp_for_action("kill_hostile") > 0
		and xp_for_action("mine_ore") > 0
		and xp_for_action("no_such_action") == 0, "xp award table")
	_expect(f, bool(animal_yield_verdict("sheep", ITEM_SHEARS, {})["ok"])
		and not bool(animal_yield_verdict("sheep", ITEM_SHEARS,
			{"sheared": true})["ok"])
		and not bool(animal_yield_verdict("sheep", 0, {})["ok"]),
		"shearing needs shears and unsheared sheep")
	_expect(f, bool(animal_yield_verdict("cow", ITEM_BUCKET, {})["ok"])
		and not bool(animal_yield_verdict("cow", ITEM_BUCKET,
			{"milk_cooldown": 10.0})["ok"]),
		"milking needs bucket and cooldown")

	return f
