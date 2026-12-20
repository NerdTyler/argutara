class_name GearSystems
extends RefCounted
## Armor / gear sets (Lane B, 2026-12-19): standalone, main.gd-free
## module. Nothing here is wired into the live game yet; main.gd (or
## a future lane) preloads this, merges item_names() into ITEM_NAMES,
## appends recipes()/shaped_recipes(), owns the equipped dict, and
## feeds totals() into armor_points / armor_toughness. Exact wiring
## points are listed in docs/GEAR.md.
##
## Why this exists: the inventory armor column is four label-only
## buttons (main.gd refresh_craft_panel) and armor_points /
## armor_toughness are declared and read by the damage formula but
## never assigned by worn gear. Armor trims (world_content2.gd) and
## armor enchantments (content_systems.gd) already assume pieces
## shaped {item, slot, defense, durability}; this module is the
## missing piece registry + equip/totals/wear/loot logic.
##
## Item id allocation (collision-checked against main.gd ITEM_*
## constants, register_variants, and lua_mods.gd):
##   0..99     base blocks            260..362  food/essence/tools
##   100..109  early items            400..410  seeds (SEED_BASE)
##   110..181  variant blocks         420..430  produce (PRODUCE_BASE)
##   182..245  dyed blocks            500..999  Lua mod items
##   246..253  stone family           1000+     block item-forms
##   254 sign, 255 error block        2000..2999 Lua mod block items
## The only unclaimed vanilla space below the mod range is
## 431..499. Gear claims 440..463 (6 tiers x 4 slots), leaving
## 431..439 for seed/produce species growth and reserving
## 464..479 for future gear (trinkets, shields, ...) with
## 480..499 as an unclaimed buffer before MOD_ITEM_BASE = 500.
## Every piece also has a namespaced id ("argutus:graveiron_helmet")
## as the stable identity; the numeric id is the inventory/save
## encoding main.gd already speaks. Do not renumber: saves store
## numeric ids (see docs/GEAR.md "ID stability").

# ---------------------------------------------------------------------------
# Id space
# ---------------------------------------------------------------------------
const ID_BASE := 440
const ID_END := 463 # inclusive; 6 tiers x 4 slots
const RESERVED_BASE := 464 # future gear, do not allocate elsewhere
const RESERVED_END := 479
const BUFFER_BASE := 480 # unclaimed buffer before mod items
const BUFFER_END := 499
const MOD_ITEM_BASE := 500 # mirror of lua_mods.gd MOD_ITEM_BASE
const NAMESPACE := "argutus"

## Occupied numeric ranges at allocation time, for the selftest
## collision proof. [lo, hi, label], inclusive.
const OCCUPIED_RANGES := [
	[0, 99, "base blocks (main.gd AIR..CORAL)"],
	[100, 109, "early items (ITEM_STICK..ITEM_RAW_IRON)"],
	[110, 181, "variant blocks (VARIANT_BASE, 8 materials x 9 forms)"],
	[182, 245, "dyed blocks (DYED_BASE, 16 colors x 4 kinds)"],
	[246, 253, "stone family (STONE_FAMILY_BASE)"],
	[254, 255, "SIGN_BLOCK / ERROR_BLOCK"],
	[260, 274, "food and drops (ITEM_BREAD..ITEM_BONE)"],
	[280, 285, "essences (ITEM_ESSENCE_BASE + aspect)"],
	[290, 302, "sorcery + ingots (ITEM_WAND..ITEM_GOLD_INGOT)"],
	[310, 310, "ITEM_COIN"],
	[320, 325, "creature drops (ITEM_SILK..ITEM_TROLL_HIDE)"],
	[330, 333, "machine parts (ITEM_GEAR..ITEM_SAMPLE_VIAL)"],
	[340, 345, "boat/buckets/chisel/fish"],
	[350, 362, "tools (ITEM_HOE..ITEM_ARROW)"],
	[400, 410, "seeds (SEED_BASE + species)"],
	[420, 430, "produce (PRODUCE_BASE + species)"],
	[500, 999, "Lua mod items (lua_mods MOD_ITEM_BASE..MAX)"],
	[1000, 1255, "block item-forms (1000 + block id)"],
	[2000, 2999, "Lua mod block items (MOD_BLOCK_ITEM_BASE..MAX)"],
]

# ---------------------------------------------------------------------------
# Slots. Order matches the inventory armor column top-to-bottom and
# world_content2.gd ARMOR_SLOTS.
# ---------------------------------------------------------------------------
const SLOTS := ["helmet", "chestplate", "leggings", "boots"]
const SLOT_LABELS := {
	"helmet": "Helmet", "chestplate": "Chestplate",
	"leggings": "Leggings", "boots": "Boots",
}
## Classic material counts per piece (helmet 5, chestplate 8,
## leggings 7, boots 4 = 24 per full set).
const SLOT_MATERIAL_COUNT := {
	"helmet": 5, "chestplate": 8, "leggings": 7, "boots": 4,
}
## Durability base per slot; piece durability = base x tier factor
## (the genre-standard table, so numbers stay familiar).
const SLOT_DURABILITY_BASE := {
	"helmet": 11, "chestplate": 16, "leggings": 15, "boots": 13,
}
## Shaped crafting patterns per slot; "M" = tier material, 0 = empty.
const SLOT_PATTERNS := {
	"helmet": [["M", "M", "M"], ["M", 0, "M"]],
	"chestplate": [["M", 0, "M"], ["M", "M", "M"], ["M", "M", "M"]],
	"leggings": [["M", "M", "M"], ["M", 0, "M"], ["M", 0, "M"]],
	"boots": [["M", 0, "M"], ["M", 0, "M"]],
}

# Material item ids mirrored from main.gd (recipes/loot reference
# these; main stays the owner of the constants).
const MAT_LEATHER := 267 # ITEM_LEATHER
const MAT_COPPER_INGOT := 300 # ITEM_COPPER_INGOT (Verdigris Copper)
const MAT_IRON_INGOT := 301 # ITEM_IRON_INGOT (Graveiron)
const MAT_GOLD_INGOT := 302 # ITEM_GOLD_INGOT (Sunblood Gold)
const MAT_STARGLASS := 352 # ITEM_STARGLASS (Starglass Shard)
const MAT_TROLL_HIDE := 325 # ITEM_TROLL_HIDE

# ---------------------------------------------------------------------------
# Rarity. Tier rarity drives loot color/labels; structure tables
# weight tiers directly (see STRUCTURE_LOOT).
# ---------------------------------------------------------------------------
const RARITIES := {
	"common": {"label": "Common", "rank": 0,
		"color": Color(0.85, 0.85, 0.85)},
	"uncommon": {"label": "Uncommon", "rank": 1,
		"color": Color(0.45, 0.85, 0.45)},
	"rare": {"label": "Rare", "rank": 2,
		"color": Color(0.40, 0.65, 1.00)},
	"epic": {"label": "Epic", "rank": 3,
		"color": Color(0.72, 0.45, 1.00)},
	"legendary": {"label": "Legendary", "rank": 4,
		"color": Color(1.00, 0.72, 0.25)},
}

# ---------------------------------------------------------------------------
# Tiers, weakest to strongest. Points/toughness/durability follow
# the genre-standard armor table mapped onto Argutara materials:
# leather, verdigris copper (chainmail slot), graveiron (iron),
# sunblood gold (gold: weak but enchantable), starglass (diamond),
# graveplate (netherite slot: starglass upgraded with troll hide).
# armor_points in main.gd caps at 20, so the top two tiers differ
# in toughness / knockback / set bonus, not raw points.
#
# set_bonus modifiers (consumed by main when wired; see GEAR.md):
#   *_mult keys multiply, *_bonus / knockback_resist add.
#   armor_points_bonus / toughness_bonus feed the damage formula;
#   the rest name existing main.gd systems (hunger, swim_factor,
#   fall damage, hollowing, aether, veil stability, XP, fire).
# ---------------------------------------------------------------------------
const TIERS := [
	{
		"id": "leather", "name": "Leather", "rarity": "common",
		"material": MAT_LEATHER, "material_name": "Leather",
		"points": {"helmet": 1, "chestplate": 3,
			"leggings": 2, "boots": 1},
		"toughness_per_piece": 0.0, "durability_factor": 5,
		"enchantability": 15, "knockback_resist_per_piece": 0.0,
		"color": Color(0.55, 0.38, 0.22),
		"set_name": "Trail Leathers",
		"set_bonus": {
			2: {"label": "Trail Rations",
				"modifiers": {"hunger_drain_mult": 0.90}},
			4: {"label": "Trail Leathers",
				"modifiers": {"hunger_drain_mult": 0.90,
					"move_speed_mult": 1.05,
					"fall_damage_mult": 0.85}},
		},
	},
	{
		"id": "verdigris", "name": "Verdigris Copper",
		"rarity": "uncommon",
		"material": MAT_COPPER_INGOT,
		"material_name": "Verdigris Copper Ingot",
		"points": {"helmet": 2, "chestplate": 5,
			"leggings": 4, "boots": 1},
		"toughness_per_piece": 0.0, "durability_factor": 12,
		"enchantability": 14, "knockback_resist_per_piece": 0.0,
		"color": Color(0.35, 0.75, 0.65),
		"set_name": "Tideworn Mail",
		"set_bonus": {
			2: {"label": "Tideworn",
				"modifiers": {"swim_speed_mult": 1.10}},
			4: {"label": "Tideworn Mail",
				"modifiers": {"swim_speed_mult": 1.10,
					"aether_regen_mult": 1.25,
					"lightning_damage_mult": 0.50}},
		},
	},
	{
		"id": "graveiron", "name": "Graveiron", "rarity": "uncommon",
		"material": MAT_IRON_INGOT,
		"material_name": "Graveiron Ingot",
		"points": {"helmet": 2, "chestplate": 6,
			"leggings": 5, "boots": 2},
		"toughness_per_piece": 0.0, "durability_factor": 15,
		"enchantability": 9, "knockback_resist_per_piece": 0.0,
		"color": Color(0.75, 0.78, 0.82),
		"set_name": "Gravewarden",
		"set_bonus": {
			2: {"label": "Gravewarden Stance",
				"modifiers": {"knockback_resist": 0.10}},
			4: {"label": "Gravewarden",
				"modifiers": {"knockback_resist": 0.10,
					"armor_points_bonus": 2.0,
					"toughness_bonus": 1.0}},
		},
	},
	{
		"id": "sunblood", "name": "Sunblood Gold", "rarity": "rare",
		"material": MAT_GOLD_INGOT,
		"material_name": "Sunblood Gold Ingot",
		"points": {"helmet": 2, "chestplate": 5,
			"leggings": 3, "boots": 1},
		"toughness_per_piece": 0.0, "durability_factor": 7,
		"enchantability": 25, "knockback_resist_per_piece": 0.0,
		"color": Color(0.95, 0.75, 0.25),
		"set_name": "Sunblood Radiance",
		"set_bonus": {
			2: {"label": "Sunblood Gleam",
				"modifiers": {"xp_gain_mult": 1.15}},
			4: {"label": "Sunblood Radiance",
				"modifiers": {"xp_gain_mult": 1.15,
					"hollowing_gain_mult": 0.75,
					"veil_stability_rate_bonus": 0.25}},
		},
	},
	{
		"id": "starglass", "name": "Starglass", "rarity": "epic",
		"material": MAT_STARGLASS,
		"material_name": "Starglass Shard",
		"points": {"helmet": 3, "chestplate": 8,
			"leggings": 6, "boots": 3},
		"toughness_per_piece": 2.0, "durability_factor": 33,
		"enchantability": 10, "knockback_resist_per_piece": 0.0,
		"color": Color(0.65, 0.85, 1.00),
		"set_name": "Star Chart",
		"set_bonus": {
			2: {"label": "Star Chart",
				"modifiers": {"veil_stability_rate_bonus": 0.50}},
			4: {"label": "Star Chart Complete",
				"modifiers": {"veil_stability_rate_bonus": 0.50,
					"hollowing_gain_mult": 0.50,
					"aether_cost_mult": 0.85}},
		},
	},
	{
		"id": "graveplate", "name": "Graveplate",
		"rarity": "legendary",
		# Upgrade tier: crafted from the starglass piece of the same
		# slot + troll hide, not from a raw material count. The
		# "material" is the repair material.
		"material": MAT_TROLL_HIDE,
		"material_name": "Cave Troll Hide",
		"upgrade_from": "starglass", "upgrade_cost": 4,
		"points": {"helmet": 3, "chestplate": 8,
			"leggings": 6, "boots": 3},
		"toughness_per_piece": 3.0, "durability_factor": 37,
		"enchantability": 15, "knockback_resist_per_piece": 0.10,
		"color": Color(0.32, 0.30, 0.38),
		"set_name": "Crownless Plate",
		"set_bonus": {
			2: {"label": "Crownless Weight",
				"modifiers": {"knockback_resist": 0.10}},
			4: {"label": "Crownless Plate",
				"modifiers": {"knockback_resist": 0.10,
					"toughness_bonus": 2.0,
					"fire_damage_mult": 0.50}},
		},
	},
]

const ARMOR_POINTS_CAP := 20.0 # main.gd armor_points is 0..20
const KNOCKBACK_RESIST_CAP := 0.60

static var _pieces_cache: Dictionary = {}

## Every armor piece keyed by numeric item id:
## {item, nsid, name, tier, tier_name, slot, points, toughness,
##  max_durability, rarity, enchantability, knockback_resist,
##  material, color}. Built once; treat as read-only (defs are
## duplicated on the way out of def_for()).
static func pieces() -> Dictionary:
	if not _pieces_cache.is_empty():
		return _pieces_cache
	var out: Dictionary = {}
	for tier_i in TIERS.size():
		var tier: Dictionary = TIERS[tier_i]
		for slot_i in SLOTS.size():
			var slot: String = SLOTS[slot_i]
			var item := ID_BASE + tier_i * SLOTS.size() + slot_i
			out[item] = {
				"item": item,
				"nsid": "%s:%s_%s" % [NAMESPACE, tier["id"], slot],
				"name": "%s %s" % [tier["name"], SLOT_LABELS[slot]],
				"tier": tier["id"], "tier_name": tier["name"],
				"tier_rank": tier_i,
				"slot": slot,
				"points": int(tier["points"][slot]),
				"toughness": float(tier["toughness_per_piece"]),
				"max_durability": int(SLOT_DURABILITY_BASE[slot])
					* int(tier["durability_factor"]),
				"rarity": tier["rarity"],
				"enchantability": int(tier["enchantability"]),
				"knockback_resist":
					float(tier["knockback_resist_per_piece"]),
				"material": int(tier["material"]),
				"color": tier["color"],
			}
	_pieces_cache = out
	return out

static func is_gear(item: int) -> bool:
	return item >= ID_BASE and item <= ID_END

static func def_for(item: int) -> Dictionary:
	var def: Dictionary = pieces().get(item, {})
	return def.duplicate()

static func nsid_for(item: int) -> String:
	return str(pieces().get(item, {}).get("nsid", ""))

static func id_for_nsid(nsid: String) -> int:
	for item in pieces():
		if str(pieces()[item]["nsid"]) == nsid:
			return int(item)
	return 0

static func slot_of(item: int) -> String:
	return str(pieces().get(item, {}).get("slot", ""))

static func tier_of(item: int) -> String:
	return str(pieces().get(item, {}).get("tier", ""))

static func rarity_of(item: int) -> String:
	return str(pieces().get(item, {}).get("rarity", ""))

static func tier_def(tier_id: String) -> Dictionary:
	for tier in TIERS:
		if str(tier["id"]) == tier_id:
			return (tier as Dictionary).duplicate(true)
	return {}

static func piece_id(tier_id: String, slot: String) -> int:
	for item in pieces():
		var def: Dictionary = pieces()[item]
		if str(def["tier"]) == tier_id and str(def["slot"]) == slot:
			return int(item)
	return 0

## {item_id: display name} for merging into main.gd ITEM_NAMES.
## Display names are unique, so vanilla_slug_ids() also yields
## argutus:leather_helmet style slugs for mod recipes.
static func item_names() -> Dictionary:
	var out: Dictionary = {}
	for item in pieces():
		out[int(item)] = str(pieces()[item]["name"])
	return out

## Enchantment "applies" kinds for content_systems.gd ENCHANTMENTS
## (warding/veilward apply to "armor", deep_breath to "helmet",
## featherfall to "boots"). [] for non-gear.
static func enchant_kinds(item: int) -> Array:
	if not is_gear(item):
		return []
	return [slot_of(item), "armor"]

# ---------------------------------------------------------------------------
# Equipped state. Canonical shape (what main should store/save):
#   equipped = {slot: {"item": id, "slot": slot, "defense": points,
#                      "durability": left, "max_durability": max}}
# The item/slot/defense/durability keys are exactly what
# world_content2.gd apply_trim() reads, so trims work on these
# dicts unmodified. All functions here are pure over that dict;
# the instance wrapper at the bottom is a convenience for main.
# ---------------------------------------------------------------------------

static func make_state(item: int, durability_left: int = -1) -> Dictionary:
	var def := def_for(item)
	if def.is_empty():
		return {}
	var max_dur := int(def["max_durability"])
	var left := max_dur if durability_left < 0 \
		else clampi(durability_left, 0, max_dur)
	return {"item": item, "slot": str(def["slot"]),
		"defense": int(def["points"]),
		"durability": left, "max_durability": max_dur}

## Equip validation. slot "" means "the piece's own slot".
## Returns {ok: bool, error: String, slot: String}.
static func can_equip(item: int, slot: String = "",
		durability_left: int = -1) -> Dictionary:
	var def := def_for(item)
	if def.is_empty():
		return {"ok": false, "slot": slot,
			"error": "item %d is not armor" % item}
	var want := slot if slot != "" else str(def["slot"])
	if want not in SLOTS:
		return {"ok": false, "slot": want,
			"error": "unknown armor slot: " + want}
	if want != str(def["slot"]):
		return {"ok": false, "slot": want,
			"error": "%s goes in the %s slot, not %s" % [
				def["name"], def["slot"], want]}
	if durability_left == 0:
		return {"ok": false, "slot": want,
			"error": "%s is broken" % def["name"]}
	return {"ok": true, "error": "", "slot": want}

## Equip into a copy of equipped; the replaced piece (if any) is
## returned so main can put it back in inventory — equipping never
## destroys an item. {ok, error, equipped, replaced}
static func equip(equipped: Dictionary, item: int,
		durability_left: int = -1) -> Dictionary:
	var check := can_equip(item, "", durability_left)
	if not bool(check["ok"]):
		return {"ok": false, "error": check["error"],
			"equipped": equipped.duplicate(true), "replaced": {}}
	var out := equipped.duplicate(true)
	var slot := str(check["slot"])
	var replaced: Dictionary = out.get(slot, {})
	out[slot] = make_state(item, durability_left)
	return {"ok": true, "error": "", "equipped": out,
		"replaced": replaced}

static func unequip(equipped: Dictionary, slot: String) -> Dictionary:
	var out := equipped.duplicate(true)
	var removed: Dictionary = out.get(slot, {})
	out.erase(slot)
	return {"ok": not removed.is_empty(),
		"error": "" if not removed.is_empty()
			else "nothing worn in the %s slot" % slot,
		"equipped": out, "removed": removed}

## Structural validation of an equipped dict (save/load, network).
## Returns an Array of problem strings; [] means valid.
static func validate_equipped(equipped: Dictionary) -> Array:
	var problems: Array = []
	for slot in equipped:
		if str(slot) not in SLOTS:
			problems.append("unknown armor slot: " + str(slot))
			continue
		var state: Dictionary = equipped[slot]
		var item := int(state.get("item", 0))
		var def := def_for(item)
		if def.is_empty():
			problems.append("%s holds non-armor item %d" % [slot, item])
			continue
		if str(def["slot"]) != str(slot):
			problems.append("%s holds %s (a %s piece)" % [
				slot, def["name"], def["slot"]])
		var left := int(state.get("durability",
			int(def["max_durability"])))
		if left < 0 or left > int(def["max_durability"]):
			problems.append("%s durability %d out of range 0..%d" % [
				def["name"], left, int(def["max_durability"])])
	return problems

## Aggregate worn-gear stats for the damage formula + set bonuses.
## Broken pieces (durability 0) and invalid entries contribute
## nothing. Returns {armor_points (capped 20), armor_points_raw,
## toughness, knockback_resist (capped), modifiers, set_counts,
## active_bonuses: [{tier, pieces, label}], worn: [item ids]}.
static func totals(equipped: Dictionary) -> Dictionary:
	var points := 0.0
	var toughness := 0.0
	var knockback := 0.0
	var set_counts: Dictionary = {}
	var worn: Array = []
	for slot in SLOTS:
		var state: Dictionary = equipped.get(slot, {})
		if state.is_empty():
			continue
		var def := def_for(int(state.get("item", 0)))
		if def.is_empty() or str(def["slot"]) != slot:
			continue
		if int(state.get("durability", 1)) <= 0:
			continue # broken piece protects nothing
		points += float(def["points"])
		toughness += float(def["toughness"])
		knockback += float(def["knockback_resist"])
		set_counts[def["tier"]] = int(set_counts.get(def["tier"], 0)) + 1
		worn.append(int(def["item"]))
	var modifiers: Dictionary = {}
	var active: Array = []
	for tier in TIERS:
		var count := int(set_counts.get(tier["id"], 0))
		if count < 2:
			continue
		# Highest reached threshold wins (4-piece replaces 2-piece;
		# the 4-piece modifier dicts repeat the 2-piece effects).
		var threshold := 4 if count >= 4 else 2
		var bonus: Dictionary = tier["set_bonus"][threshold]
		active.append({"tier": tier["id"], "pieces": count,
			"threshold": threshold, "label": bonus["label"]})
		for key in bonus["modifiers"]:
			var value := float(bonus["modifiers"][key])
			if str(key).ends_with("_mult"):
				modifiers[key] = float(modifiers.get(key, 1.0)) * value
			else:
				modifiers[key] = float(modifiers.get(key, 0.0)) + value
	points += float(modifiers.get("armor_points_bonus", 0.0))
	toughness += float(modifiers.get("toughness_bonus", 0.0))
	knockback += float(modifiers.get("knockback_resist", 0.0))
	return {
		"armor_points": minf(points, ARMOR_POINTS_CAP),
		"armor_points_raw": points,
		"toughness": toughness,
		"knockback_resist": minf(knockback, KNOCKBACK_RESIST_CAP),
		"modifiers": modifiers,
		"set_counts": set_counts,
		"active_bonuses": active,
		"worn": worn,
	}

## Damage reduction fraction 0..0.8, mirroring main.gd
## damage_after_armor() exactly (that function stays authoritative;
## this is for HUD/tooltip display and cross-checks in selftest).
static func reduction_fraction(amount: float, armor: float,
		toughness: float) -> float:
	if amount <= 0.0:
		return 0.0
	return minf(20.0, maxf(armor / 5.0,
		armor - amount / (2.0 + toughness / 4.0))) / 25.0

# ---------------------------------------------------------------------------
# Wear and repair
# ---------------------------------------------------------------------------

## Durability each worn piece loses from one hit of `amount`
## (pre-armor) damage: 1 per full 4 damage, minimum 1 — the
## genre-standard armor wear rule. 0 damage wears nothing.
static func wear_for_damage(amount: float) -> int:
	if amount <= 0.0:
		return 0
	return maxi(1, int(amount) / 4)

## Apply one hit's wear to a copy of equipped. Pieces reaching 0
## are removed and reported in broken[] so main can toast / drop
## nothing (broken armor is consumed, like broken tools).
## {equipped, broken: [item ids], wear_per_piece}
static func apply_wear(equipped: Dictionary,
		amount: float) -> Dictionary:
	var wear := wear_for_damage(amount)
	var out := equipped.duplicate(true)
	var broken: Array = []
	if wear <= 0:
		return {"equipped": out, "broken": broken,
			"wear_per_piece": 0}
	for slot in SLOTS:
		var state: Dictionary = out.get(slot, {})
		if state.is_empty():
			continue
		var def := def_for(int(state.get("item", 0)))
		if def.is_empty():
			continue
		var left := int(state.get("durability",
			int(def["max_durability"]))) - wear
		if left <= 0:
			broken.append(int(def["item"]))
			out.erase(slot)
		else:
			state["durability"] = left
			out[slot] = state
	return {"equipped": out, "broken": broken,
		"wear_per_piece": wear}

## Anvil-style unit repair: one repair material restores 25% of
## max durability. Returns {ok, error, state, restored} or an
## error dict when already full / not armor.
static func repair_with_material(state: Dictionary) -> Dictionary:
	var def := def_for(int(state.get("item", 0)))
	if def.is_empty():
		return {"ok": false, "error": "not armor", "state": state}
	var max_dur := int(def["max_durability"])
	var left := int(state.get("durability", max_dur))
	if left >= max_dur:
		return {"ok": false, "error": "already at full durability",
			"state": state.duplicate(true)}
	var restored := mini(max_dur - left,
		maxi(1, int(ceil(float(max_dur) * 0.25))))
	var out := state.duplicate(true)
	out["durability"] = left + restored
	return {"ok": true, "error": "", "state": out,
		"restored": restored,
		"cost": [{"item": int(def["material"]), "count": 1}]}

## Durability carried across the graveplate upgrade: the upgraded
## piece keeps the worn fraction of the starglass piece it was
## made from (never gains free durability, never breaks outright).
static func upgraded_durability(old_state: Dictionary,
		new_item: int) -> int:
	var new_def := def_for(new_item)
	if new_def.is_empty():
		return -1
	var old_def := def_for(int(old_state.get("item", 0)))
	if old_def.is_empty():
		return int(new_def["max_durability"])
	var fraction := float(old_state.get("durability",
		int(old_def["max_durability"]))) \
		/ float(maxi(1, int(old_def["max_durability"])))
	return clampi(int(round(fraction
		* float(new_def["max_durability"]))), 1,
		int(new_def["max_durability"]))

# ---------------------------------------------------------------------------
# Recipes, in the exact shapes main.gd already consumes:
#   recipes()        -> RECIPES entries {name, out, in, bench}
#   shaped_recipes() -> SHAPED_RECIPES entries {name, out, bench,
#                       pattern} with classic armor shapes
# Graveplate is an upgrade recipe (starglass piece + 4 troll hide);
# its shaped pattern puts the piece in the center, hide corners.
# ---------------------------------------------------------------------------
static func recipes() -> Array:
	var out: Array = []
	for tier in TIERS:
		for slot in SLOTS:
			var item := piece_id(str(tier["id"]), slot)
			var ingredients: Array
			if tier.has("upgrade_from"):
				ingredients = [
					[piece_id(str(tier["upgrade_from"]), slot), 1],
					[int(tier["material"]),
						int(tier["upgrade_cost"])],
				]
			else:
				ingredients = [[int(tier["material"]),
					int(SLOT_MATERIAL_COUNT[slot])]]
			out.append({"name": str(pieces()[item]["name"]),
				"out": [item, 1], "in": ingredients,
				"bench": true})
	return out

static func shaped_recipes() -> Array:
	var out: Array = []
	for tier in TIERS:
		for slot in SLOTS:
			var item := piece_id(str(tier["id"]), slot)
			var pattern: Array = []
			if tier.has("upgrade_from"):
				var base := piece_id(str(tier["upgrade_from"]), slot)
				var hide := int(tier["material"])
				pattern = [[hide, 0, hide], [0, base, 0],
					[hide, 0, hide]]
			else:
				for row in SLOT_PATTERNS[slot]:
					var cells: Array = []
					for cell in row:
						cells.append(int(tier["material"])
							if str(cell) == "M" else 0)
					pattern.append(cells)
			out.append({"name": str(pieces()[item]["name"]),
				"out": [item, 1], "bench": true,
				"pattern": pattern})
	return out

# ---------------------------------------------------------------------------
# Loot: rarity tiers by structure type. Keys consume the structure
# vocabularies that already exist: SiteGen villages and ruins
# (ruin_kind watchtower/temple/fort/manor/barrow, loot_tier 1..5),
# main.gd dungeons, and WorldContent2 stronghold / mineshaft /
# monument / buried_treasure. Unknown types fall back to the
# generic chest table with known=false so callers can log it.
# ---------------------------------------------------------------------------
const STRUCTURE_LOOT := {
	"village": {"rolls": [1, 2], "enchant_chance": 0.05,
		"durability_fraction": [0.50, 1.00],
		"tier_weights": {"leather": 60, "verdigris": 30,
			"graveiron": 10}},
	"watchtower": {"rolls": [1, 2], "enchant_chance": 0.10,
		"durability_fraction": [0.40, 0.90],
		"tier_weights": {"leather": 30, "verdigris": 40,
			"graveiron": 25, "sunblood": 5}},
	"manor": {"rolls": [1, 2], "enchant_chance": 0.20,
		"durability_fraction": [0.40, 0.95],
		"tier_weights": {"verdigris": 20, "graveiron": 35,
			"sunblood": 35, "starglass": 10}},
	"temple": {"rolls": [1, 2], "enchant_chance": 0.35,
		"durability_fraction": [0.35, 0.90],
		"tier_weights": {"graveiron": 30, "sunblood": 40,
			"starglass": 25, "graveplate": 5}},
	"fort": {"rolls": [1, 3], "enchant_chance": 0.20,
		"durability_fraction": [0.35, 0.90],
		"tier_weights": {"graveiron": 55, "sunblood": 20,
			"starglass": 20, "graveplate": 5}},
	"barrow": {"rolls": [1, 2], "enchant_chance": 0.40,
		"durability_fraction": [0.30, 0.85],
		"tier_weights": {"graveiron": 25, "sunblood": 25,
			"starglass": 40, "graveplate": 10}},
	"ruin": {"rolls": [1, 2], "enchant_chance": 0.15,
		"durability_fraction": [0.35, 0.90],
		"tier_weights": {"verdigris": 35, "graveiron": 40,
			"sunblood": 20, "starglass": 5}},
	"dungeon": {"rolls": [1, 2], "enchant_chance": 0.20,
		"durability_fraction": [0.40, 0.95],
		"tier_weights": {"verdigris": 25, "graveiron": 45,
			"sunblood": 20, "starglass": 10}},
	"mineshaft": {"rolls": [1, 2], "enchant_chance": 0.05,
		"durability_fraction": [0.30, 0.80],
		"tier_weights": {"leather": 20, "verdigris": 45,
			"graveiron": 30, "sunblood": 5}},
	"stronghold": {"rolls": [1, 3], "enchant_chance": 0.35,
		"durability_fraction": [0.40, 1.00],
		"tier_weights": {"graveiron": 30, "sunblood": 25,
			"starglass": 35, "graveplate": 10}},
	"monument": {"rolls": [1, 2], "enchant_chance": 0.40,
		"durability_fraction": [0.50, 1.00],
		"tier_weights": {"sunblood": 30, "starglass": 55,
			"graveplate": 15}},
	"buried_treasure": {"rolls": [1, 2], "enchant_chance": 0.30,
		"durability_fraction": [0.70, 1.00],
		"tier_weights": {"sunblood": 50, "starglass": 40,
			"graveplate": 10}},
	"chest": {"rolls": [0, 1], "enchant_chance": 0.05,
		"durability_fraction": [0.40, 1.00],
		"tier_weights": {"leather": 50, "verdigris": 35,
			"graveiron": 15}},
}

## Normalize a structure identifier from any of the existing
## vocabularies: "ruin:temple", "temple", "buried treasure",
## "Village" all resolve. Returns the STRUCTURE_LOOT key or "".
static func normalize_structure(structure_type: String) -> String:
	var key := structure_type.strip_edges().to_lower() \
		.replace(" ", "_").replace("-", "_")
	if ":" in key:
		key = key.split(":")[-1]
	if key == "treasure":
		key = "buried_treasure"
	return key if STRUCTURE_LOOT.has(key) else ""

static func loot_table(structure_type: String) -> Dictionary:
	var key := normalize_structure(structure_type)
	var table: Dictionary = STRUCTURE_LOOT[key if key != "" else "chest"]
	var out := table.duplicate(true)
	out["structure"] = key if key != "" else "chest"
	out["known"] = key != ""
	return out

## Deterministic loot roll: same (structure_type, seed_value,
## loot_tier) always yields the same pieces, so a chest can be
## regenerated instead of stored. loot_tier is SiteGen's ruin
## loot_tier 1..5 (0/omitted = neutral); higher tiers shift weight
## toward stronger armor. Each entry: {item, count, nsid, name,
## tier, slot, rarity, durability_left, max_durability,
## enchant_roll (bool: main rolls the actual enchantment)}.
static func roll_loot(structure_type: String, seed_value: int,
		loot_tier: int = 0) -> Array:
	var table := loot_table(structure_type)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(hash(str(table["structure"]))) \
		^ (seed_value * 2654435761) ^ (loot_tier * 97)
	var rolls: Array = table["rolls"]
	var count := rng.randi_range(int(rolls[0]), int(rolls[1]))
	# Weighted tier pool, loot_tier shifting toward higher ranks.
	var pool: Array = [] # [tier_id, weight]
	var total_weight := 0.0
	for tier_i in TIERS.size():
		var tier_id := str(TIERS[tier_i]["id"])
		var weight := float(table["tier_weights"].get(tier_id, 0))
		if weight <= 0.0:
			continue
		if loot_tier >= 1:
			weight *= pow(1.30, float(tier_i)
				* float(clampi(loot_tier, 1, 5) - 3) / 2.0)
		pool.append([tier_id, weight])
		total_weight += weight
	var frac: Array = table["durability_fraction"]
	var out: Array = []
	for i in count:
		var pick := rng.randf() * total_weight
		var tier_id := str(pool[-1][0])
		for entry in pool:
			pick -= float(entry[1])
			if pick <= 0.0:
				tier_id = str(entry[0])
				break
		var slot: String = SLOTS[rng.randi_range(0, SLOTS.size() - 1)]
		var item := piece_id(tier_id, slot)
		var def := def_for(item)
		var max_dur := int(def["max_durability"])
		var left := clampi(int(round(max_dur * rng.randf_range(
			float(frac[0]), float(frac[1])))), 1, max_dur)
		out.append({"item": item, "count": 1,
			"nsid": def["nsid"], "name": def["name"],
			"tier": tier_id, "slot": slot,
			"rarity": def["rarity"],
			"durability_left": left, "max_durability": max_dur,
			"enchant_roll": rng.randf()
				< float(table["enchant_chance"])})
	return out

# ---------------------------------------------------------------------------
# Display + persistence helpers
# ---------------------------------------------------------------------------

## Inventory tooltip lines for a piece (main slot_button tip /
## hover label / JEI detail). durability_left -1 = full.
static func tooltip_lines(item: int,
		durability_left: int = -1) -> Array:
	var def := def_for(item)
	if def.is_empty():
		return []
	var tier := tier_def(str(def["tier"]))
	var max_dur := int(def["max_durability"])
	var left := max_dur if durability_left < 0 \
		else clampi(durability_left, 0, max_dur)
	var lines: Array = [
		"%s  (%s)" % [def["name"], def["nsid"]],
		"%s · %s" % [RARITIES[def["rarity"]]["label"],
			SLOT_LABELS[def["slot"]]],
		"+%d Armor" % int(def["points"]),
	]
	if float(def["toughness"]) > 0.0:
		lines.append("+%.0f Armor Toughness" % float(def["toughness"]))
	if float(def["knockback_resist"]) > 0.0:
		lines.append("+%d%% Knockback Resistance"
			% int(round(float(def["knockback_resist"]) * 100.0)))
	lines.append("Durability %d / %d" % [left, max_dur])
	lines.append("Set: %s (2) %s · (4) %s" % [tier["set_name"],
		tier["set_bonus"][2]["label"],
		tier["set_bonus"][4]["label"]])
	return lines

static func tooltip_text(item: int,
		durability_left: int = -1) -> String:
	return "\n".join(tooltip_lines(item, durability_left))

## Save encoding for main's text save header, one line per worn
## piece, mirroring "# offhand %d" / "# toolwear %d %d":
##   # armor helmet 440 55
## parse_save_line returns {slot, item, durability} or {}.
static func save_lines(equipped: Dictionary) -> Array:
	var lines: Array = []
	for slot in SLOTS:
		var state: Dictionary = equipped.get(slot, {})
		if state.is_empty():
			continue
		lines.append("# armor %s %d %d" % [slot,
			int(state.get("item", 0)),
			int(state.get("durability", 0))])
	return lines

static func parse_save_line(line: String) -> Dictionary:
	var parts := line.strip_edges().split(" ")
	if parts.size() != 5 or parts[0] != "#" or parts[1] != "armor":
		return {}
	var slot := parts[2]
	var item := int(parts[3])
	var check := can_equip(item, slot, int(parts[4]))
	if not bool(check["ok"]):
		return {}
	return {"slot": slot, "item": item,
		"durability": int(parts[4])}

## JSON-friendly round-trip: {slot: [item, durability_left]}.
static func serialize(equipped: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for slot in SLOTS:
		var state: Dictionary = equipped.get(slot, {})
		if not state.is_empty():
			out[slot] = [int(state.get("item", 0)),
				int(state.get("durability", 0))]
	return out

static func deserialize(data: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for slot in data:
		var entry: Array = data[slot]
		if entry.size() < 2:
			continue
		var item := int(entry[0])
		if bool(can_equip(item, str(slot), int(entry[1]))["ok"]):
			out[str(slot)] = make_state(item, int(entry[1]))
	return out

# ---------------------------------------------------------------------------
# Instance wrapper: main can hold one GearSystems and call these,
# or keep its own equipped dict and use the statics. State lives
# here only as a convenience; the dict shape is the contract.
# ---------------------------------------------------------------------------
var equipped: Dictionary = {}

func equip_item(item: int, durability_left: int = -1) -> Dictionary:
	var result := equip(equipped, item, durability_left)
	if bool(result["ok"]):
		equipped = result["equipped"]
	return result

func unequip_slot(slot: String) -> Dictionary:
	var result := unequip(equipped, slot)
	if bool(result["ok"]):
		equipped = result["equipped"]
	return result

func totals_now() -> Dictionary:
	return totals(equipped)

func armor_points() -> float:
	return float(totals(equipped)["armor_points"])

func armor_toughness() -> float:
	return float(totals(equipped)["toughness"])

## One incoming hit: returns apply_wear() result and adopts the
## worn-down state. Main calls this only for armor-reducible
## damage (mob causes), not fall/fire/drowning/starvation.
func take_hit(amount: float) -> Dictionary:
	var result := apply_wear(equipped, amount)
	equipped = result["equipped"]
	return result

# ---------------------------------------------------------------------------
# Selftest: failures array, [] = pass (house convention).
# ---------------------------------------------------------------------------
static func _expect(failures: Array, condition: bool,
		message: String) -> void:
	if not condition:
		failures.append(message)

static func selftest() -> Array:
	var failures: Array = []
	# --- Id allocation: range shape + collision proof ---
	_expect(failures, ID_END - ID_BASE + 1 == TIERS.size() * SLOTS.size(),
		"gear id range must hold exactly tiers x slots")
	_expect(failures, ID_END < RESERVED_BASE
		and RESERVED_END < BUFFER_BASE
		and BUFFER_END < MOD_ITEM_BASE,
		"gear/reserved/buffer ranges must stay below mod items")
	for occupied in OCCUPIED_RANGES:
		var lo := int(occupied[0])
		var hi := int(occupied[1])
		_expect(failures, hi < ID_BASE or lo > BUFFER_END,
			"gear ids collide with occupied range %s (%d..%d)"
				% [occupied[2], lo, hi])
	var all_pieces := pieces()
	_expect(failures, all_pieces.size() == 24, "24 armor pieces")
	var seen_ids: Dictionary = {}
	var seen_nsids: Dictionary = {}
	var seen_names: Dictionary = {}
	for item in all_pieces:
		var def: Dictionary = all_pieces[item]
		_expect(failures, is_gear(int(item))
			and not seen_ids.has(item), "piece id unique/in range")
		seen_ids[item] = true
		_expect(failures, not seen_nsids.has(def["nsid"])
			and id_for_nsid(str(def["nsid"])) == int(item),
			"nsid unique and round-trips: " + str(def["nsid"]))
		seen_nsids[def["nsid"]] = true
		_expect(failures, not seen_names.has(def["name"]),
			"display name unique: " + str(def["name"]))
		seen_names[def["name"]] = true
		_expect(failures, int(def["max_durability"])
			== int(SLOT_DURABILITY_BASE[def["slot"]])
				* int(tier_def(str(def["tier"]))["durability_factor"]),
			"durability = slot base x tier factor: " + str(def["name"]))
	_expect(failures, item_names().size() == 24, "item_names covers all")
	_expect(failures, not is_gear(430) and not is_gear(464)
		and not is_gear(500) and not is_gear(267),
		"produce/reserved/mod/leather ids are not gear")
	# --- Tier totals (genre-standard table) ---
	var expected_points := {"leather": 7, "verdigris": 12,
		"graveiron": 15, "sunblood": 11, "starglass": 20,
		"graveplate": 20}
	for tier in TIERS:
		var full: Dictionary = {}
		for slot in SLOTS:
			full[slot] = make_state(piece_id(str(tier["id"]), slot))
		var t := totals(full)
		_expect(failures, int(t["armor_points_raw"])
			>= int(expected_points[tier["id"]]),
			"%s full set points" % tier["id"])
		_expect(failures, float(t["armor_points"]) <= ARMOR_POINTS_CAP,
			"%s points capped at 20" % tier["id"])
		_expect(failures, (t["active_bonuses"] as Array).size() == 1
			and int(t["active_bonuses"][0]["threshold"]) == 4,
			"%s 4-piece set bonus active" % tier["id"])
	var glass: Dictionary = {}
	for slot in SLOTS:
		glass[slot] = make_state(piece_id("starglass", slot))
	_expect(failures, float(totals(glass)["toughness"]) == 8.0,
		"starglass toughness 2 x 4")
	var plate: Dictionary = {}
	for slot in SLOTS:
		plate[slot] = make_state(piece_id("graveplate", slot))
	var plate_totals := totals(plate)
	_expect(failures, float(plate_totals["toughness"]) == 14.0,
		"graveplate toughness 3 x 4 + 2 set bonus")
	_expect(failures, absf(float(plate_totals["knockback_resist"])
		- 0.50) < 0.001, "graveplate knockback 0.1 x 4 + 0.1 set")
	# Mixed set: 2-piece threshold, no 4-piece.
	var mixed := {SLOTS[0]: make_state(piece_id("leather", "helmet")),
		SLOTS[1]: make_state(piece_id("leather", "chestplate"))}
	var mixed_totals := totals(mixed)
	_expect(failures, (mixed_totals["active_bonuses"] as Array).size() == 1
		and int(mixed_totals["active_bonuses"][0]["threshold"]) == 2
		and absf(float(mixed_totals["modifiers"]["hunger_drain_mult"])
			- 0.90) < 0.001, "2-piece set bonus")
	_expect(failures, totals({})["armor_points"] == 0.0
		and (totals({})["active_bonuses"] as Array).is_empty(),
		"empty equipped totals zero")
	# Broken / misplaced pieces contribute nothing.
	var broken := {"helmet": make_state(piece_id("graveiron", "helmet"), 0)}
	_expect(failures, totals(broken)["armor_points"] == 0.0,
		"broken piece gives no points")
	var misplaced := {"boots": make_state(piece_id("graveiron", "helmet"))}
	_expect(failures, totals(misplaced)["armor_points"] == 0.0
		and not validate_equipped(misplaced).is_empty(),
		"misplaced piece gives no points and fails validation")
	_expect(failures, validate_equipped(glass).is_empty(),
		"valid equipped passes validation")
	# --- Equip validation ---
	var helm := piece_id("graveiron", "helmet")
	_expect(failures, bool(can_equip(helm)["ok"]), "equip helmet ok")
	_expect(failures, bool(can_equip(helm, "helmet")["ok"]),
		"equip helmet in helmet slot ok")
	_expect(failures, not bool(can_equip(helm, "boots")["ok"]),
		"helmet in boots slot rejected")
	_expect(failures, not bool(can_equip(267)["ok"]),
		"leather material is not equippable")
	_expect(failures, not bool(can_equip(helm, "", 0)["ok"]),
		"broken piece not equippable")
	_expect(failures, not bool(can_equip(9999)["ok"]),
		"unknown item not equippable")
	var worn := equip({}, helm)
	_expect(failures, bool(worn["ok"])
		and (worn["replaced"] as Dictionary).is_empty(),
		"equip into empty slot")
	var swapped := equip(worn["equipped"], piece_id("starglass", "helmet"))
	_expect(failures, bool(swapped["ok"])
		and int(swapped["replaced"]["item"]) == helm,
		"equip returns replaced piece, never destroys it")
	var removed := unequip(swapped["equipped"], "helmet")
	_expect(failures, bool(removed["ok"])
		and (removed["equipped"] as Dictionary).is_empty(),
		"unequip empties slot")
	_expect(failures, not bool(unequip({}, "helmet")["ok"]),
		"unequip empty slot reports error")
	# Trim compatibility: state dict carries world_content2 keys.
	var state := make_state(helm)
	_expect(failures, state.has("item") and state.has("slot")
		and state.has("defense") and state.has("durability"),
		"state dict is apply_trim-compatible")
	_expect(failures, enchant_kinds(helm) == ["helmet", "armor"]
		and enchant_kinds(piece_id("leather", "boots"))
			== ["boots", "armor"]
		and enchant_kinds(267).is_empty(), "enchant kinds")
	# --- Wear / repair / upgrade ---
	_expect(failures, wear_for_damage(0.0) == 0
		and wear_for_damage(3.0) == 1
		and wear_for_damage(8.0) == 2
		and wear_for_damage(40.0) == 10, "wear = max(1, damage/4)")
	var fragile := {"helmet": make_state(
		piece_id("leather", "helmet"), 2)}
	var hit := apply_wear(fragile, 8.0)
	_expect(failures, (hit["broken"] as Array).size() == 1
		and (hit["equipped"] as Dictionary).is_empty(),
		"wear breaks and removes piece")
	_expect(failures, int(fragile["helmet"]["durability"]) == 2,
		"apply_wear does not mutate input")
	var repaired := repair_with_material(make_state(helm, 10))
	_expect(failures, bool(repaired["ok"])
		and int(repaired["state"]["durability"]) > 10
		and int(repaired["cost"][0]["item"]) == MAT_IRON_INGOT,
		"unit repair restores 25% for 1 material")
	_expect(failures, not bool(repair_with_material(
		make_state(helm))["ok"]), "full piece cannot be repaired")
	var half_glass := make_state(piece_id("starglass", "chestplate"),
		int(def_for(piece_id("starglass", "chestplate"))
			["max_durability"]) / 2)
	var upgraded := upgraded_durability(half_glass,
		piece_id("graveplate", "chestplate"))
	_expect(failures, upgraded > 0 and upgraded
		< int(def_for(piece_id("graveplate", "chestplate"))
			["max_durability"]), "upgrade keeps worn fraction")
	# --- Reduction formula mirrors main.gd damage_after_armor ---
	_expect(failures, absf(reduction_fraction(10.0, 20.0, 0.0)
		- 0.60) < 0.001, "20 armor vs 10 damage = 60% reduction")
	_expect(failures, reduction_fraction(10.0, 0.0, 0.0) == 0.0
		and reduction_fraction(0.0, 20.0, 8.0) == 0.0,
		"no armor / no damage = no reduction")
	_expect(failures, reduction_fraction(100.0, 20.0, 12.0) <= 0.80,
		"reduction capped at 80%")
	# --- Recipes ---
	var recipe_list := recipes()
	var shaped := shaped_recipes()
	_expect(failures, recipe_list.size() == 24
		and shaped.size() == 24, "one recipe per piece, both shapes")
	for i in recipe_list.size():
		var recipe: Dictionary = recipe_list[i]
		var def := def_for(int(recipe["out"][0]))
		_expect(failures, not def.is_empty()
			and int(recipe["out"][1]) == 1
			and bool(recipe["bench"]), "recipe out/bench sane")
		var material_total := 0
		for ingredient in recipe["in"]:
			if int(ingredient[0]) == int(def["material"]):
				material_total += int(ingredient[1])
		if str(def["tier"]) == "graveplate":
			_expect(failures, material_total == 4
				and int(recipe["in"][0][0])
					== piece_id("starglass", str(def["slot"])),
				"graveplate recipe = starglass piece + 4 hide")
		else:
			_expect(failures, material_total
				== int(SLOT_MATERIAL_COUNT[def["slot"]]),
				"classic material count: " + str(def["name"]))
		var shaped_cells := 0
		for row in shaped[i]["pattern"]:
			for cell in row:
				if int(cell) != 0:
					shaped_cells += 1
		var list_cells := 0
		for ingredient in recipe["in"]:
			list_cells += int(ingredient[1])
		_expect(failures, shaped_cells == list_cells,
			"shaped pattern count matches list recipe: "
				+ str(def["name"]))
	# --- Loot ---
	for structure in STRUCTURE_LOOT:
		_expect(failures, bool(loot_table(structure)["known"]),
			"loot table known: " + structure)
		var drops := roll_loot(structure, 12345)
		var again := roll_loot(structure, 12345)
		_expect(failures, drops == again,
			"loot deterministic: " + structure)
		for drop in drops:
			_expect(failures, is_gear(int(drop["item"]))
				and int(drop["durability_left"]) >= 1
				and int(drop["durability_left"])
					<= int(drop["max_durability"])
				and RARITIES.has(drop["rarity"]),
				"loot drop sane: " + structure)
	_expect(failures, normalize_structure("ruin:temple") == "temple"
		and normalize_structure("Buried Treasure") == "buried_treasure"
		and normalize_structure("nope") == "",
		"structure name normalization")
	_expect(failures, not bool(loot_table("nope")["known"])
		and str(loot_table("nope")["structure"]) == "chest",
		"unknown structure falls back to chest table")
	# Higher SiteGen loot_tier must not weaken average tier rank.
	var rank_sum := {1: 0.0, 5: 0.0}
	var rank_count := {1: 0, 5: 0}
	for seed_value in range(200):
		for loot_tier in [1, 5]:
			for drop in roll_loot("ruin", seed_value, loot_tier):
				rank_sum[loot_tier] += float(
					def_for(int(drop["item"]))["tier_rank"])
				rank_count[loot_tier] += 1
	_expect(failures, rank_count[1] > 0 and rank_count[5] > 0
		and rank_sum[5] / rank_count[5]
			>= rank_sum[1] / rank_count[1],
		"loot_tier 5 rolls stronger gear than loot_tier 1")
	# Village loot never exceeds its table (no starglass+).
	for seed_value in range(100):
		for drop in roll_loot("village", seed_value):
			_expect(failures, str(drop["tier"]) in
				["leather", "verdigris", "graveiron"],
				"village loot tier ceiling")
	# --- Display + persistence ---
	var tip := tooltip_lines(helm, 100)
	_expect(failures, tip.size() >= 5
		and str(tip[0]).contains("argutus:graveiron_helmet"),
		"tooltip carries name + nsid")
	_expect(failures, tooltip_lines(267).is_empty(),
		"non-gear tooltip empty")
	var lines := save_lines(glass)
	_expect(failures, lines.size() == 4, "one save line per worn piece")
	for line in lines:
		var parsed := parse_save_line(str(line))
		_expect(failures, not parsed.is_empty()
			and is_gear(int(parsed["item"])), "save line round-trips")
	_expect(failures, parse_save_line("# armor boots %d 10" % helm)
		.is_empty(), "save line with wrong slot rejected")
	_expect(failures, deserialize(serialize(glass)) == glass,
		"serialize/deserialize round-trips")
	_expect(failures, deserialize({"helmet": [267, 10],
		"boots": [piece_id("leather", "boots"), 10]}).size() == 1,
		"deserialize drops invalid entries")
	# --- Instance wrapper --- (load by path, not the class_name:
	# a fresh class_name is absent from the global class cache
	# until an editor scan, which would fail compilation here)
	var gear: Variant = load("res://scripts/gear_systems.gd").new()
	_expect(failures, gear.armor_points() == 0.0, "wrapper starts bare")
	gear.equip_item(helm)
	_expect(failures, gear.armor_points() == 2.0, "wrapper equip totals")
	var wrapper_hit: Dictionary = gear.take_hit(8.0)
	_expect(failures, int(wrapper_hit["wear_per_piece"]) == 2
		and int(gear.equipped["helmet"]["durability"])
			== int(def_for(helm)["max_durability"]) - 2,
		"wrapper take_hit wears equipped")
	return failures
