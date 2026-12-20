class_name ContentPacks
extends RefCounted
## Original dark-fantasy content packs (Lane 2): biome flora, structure template
## metadata, and rarity-tiered loot tables. Standalone, main.gd-free module on
## branch contrib/gemini/content-packs.
##
## Design rulings honored:
## - Original dark-fantasy assets/names only (Realm, Emberdeep, Hollow, highland,
##   marsh, ashland, taiga, coast).
## - NO bosses or boss arenas anywhere (every structure carries has_boss := false;
##   bosses are deferred to the later combat update).
## - No burned money (loot coins are freshly rolled rewards returned to caller).
## - Deterministic weighted rolling from caller-supplied seed.
## - Selftest: static func selftest() -> Array returning failure strings ([] = pass).

const SAVE_VERSION := 1
const RARITY_TIERS := ["common", "uncommon", "rare", "relic"]

## Biome flora & trees catalog (biome_id -> Array of entry Dictionaries).
const BIOME_FLORA := {
	"realm_plains": [
		{"id": "flora:pale_oat", "name": "Pale Oat", "kind": "grass", "reagent": "grain_husk", "rarity": "common"},
		{"id": "flora:dusk_oak", "name": "Dusk Oak", "kind": "tree", "reagent": "iron_acorn", "rarity": "common"},
		{"id": "flora:lantern_clover", "name": "Lantern Clover", "kind": "herb", "reagent": "dew_mote", "rarity": "uncommon"},
	],
	"taiga": [
		{"id": "flora:frost_pine", "name": "Frost Pine", "kind": "tree", "reagent": "amber_resin", "rarity": "common"},
		{"id": "flora:rime_fern", "name": "Rime Fern", "kind": "fern", "reagent": "cold_frond", "rarity": "common"},
		{"id": "flora:silver_thistle", "name": "Silver Thistle", "kind": "herb", "reagent": "ward_petal", "rarity": "uncommon"},
	],
	"marsh": [
		{"id": "flora:bog_willow", "name": "Bog Willow", "kind": "tree", "reagent": "weeping_bark", "rarity": "common"},
		{"id": "flora:corpse_reed", "name": "Grave Reed", "kind": "reed", "reagent": "salt_fiber", "rarity": "common"},
		{"id": "flora:mire_bell", "name": "Mire Bell", "kind": "flower", "reagent": "veil_spore", "rarity": "rare"},
	],
	"highland": [
		{"id": "flora:crag_cedar", "name": "Crag Cedar", "kind": "tree", "reagent": "red_heartwood", "rarity": "common"},
		{"id": "flora:storm_heather", "name": "Storm Heather", "kind": "shrub", "reagent": "spark_leaf", "rarity": "uncommon"},
	],
	"coast": [
		{"id": "flora:salt_cypress", "name": "Salt Cypress", "kind": "tree", "reagent": "brine_cone", "rarity": "common"},
		{"id": "flora:tide_kelp", "name": "Tide Kelp", "kind": "aquatic", "reagent": "kelp_gel", "rarity": "common"},
	],
	"ashland": [
		{"id": "flora:cinder_birch", "name": "Cinder Birch", "kind": "tree", "reagent": "ash_bark", "rarity": "common"},
		{"id": "flora:soot_cap", "name": "Soot Cap", "kind": "fungus", "reagent": "char_spore", "rarity": "uncommon"},
	],
	"emberdeep": [
		{"id": "flora:ember_frond", "name": "Ember Frond", "kind": "shrub", "reagent": "ember_ash", "rarity": "uncommon"},
		{"id": "flora:magma_stalk", "name": "Magma Stalk", "kind": "fungus", "reagent": "cinder_ichor", "rarity": "rare"},
	],
	"hollow": [
		{"id": "flora:void_lichen", "name": "Void Lichen", "kind": "moss", "reagent": "void_dust", "rarity": "rare"},
		{"id": "flora:pale_spire_weed", "name": "Pale Spire Weed", "kind": "herb", "reagent": "hollow_filament", "rarity": "relic"},
	],
}

## Structure template metadata (NO boss arenas; every entry has has_boss: false).
const STRUCTURE_TEMPLATES := {
	"tpl:camp": {
		"id": "tpl:camp",
		"name": "Wayfarer Camp",
		"kind": "camp",
		"size": Vector2i(9, 9),
		"biomes": ["realm_plains", "taiga", "coast", "highland"],
		"loot_table": "loot:camp",
		"danger": 1,
		"has_boss": false,
	},
	"tpl:watchtower": {
		"id": "tpl:watchtower",
		"name": "Broken Watchtower",
		"kind": "watchtower",
		"size": Vector2i(11, 11),
		"biomes": ["realm_plains", "highland", "ashland"],
		"loot_table": "loot:watchtower",
		"danger": 2,
		"has_boss": false,
	},
	"tpl:shrine": {
		"id": "tpl:shrine",
		"name": "Weathered Shrine",
		"kind": "shrine",
		"size": Vector2i(13, 13),
		"biomes": ["realm_plains", "marsh", "taiga", "emberdeep"],
		"loot_table": "loot:shrine",
		"danger": 2,
		"has_boss": false,
	},
	"tpl:waystation": {
		"id": "tpl:waystation",
		"name": "Road Waystation",
		"kind": "waystation",
		"size": Vector2i(15, 11),
		"biomes": ["realm_plains", "coast", "highland"],
		"loot_table": "loot:camp",
		"danger": 1,
		"has_boss": false,
	},
	"tpl:manor": {
		"id": "tpl:manor",
		"name": "Forsaken Manor",
		"kind": "manor",
		"size": Vector2i(19, 17),
		"biomes": ["marsh", "ashland", "realm_plains"],
		"loot_table": "loot:crypt",
		"danger": 3,
		"has_boss": false,
	},
	"tpl:crypt_ruin": {
		"id": "tpl:crypt_ruin",
		"name": "Barrow Crypt Ruin",
		"kind": "crypt_ruin",
		"size": Vector2i(17, 17),
		"biomes": ["marsh", "ashland", "emberdeep", "hollow"],
		"loot_table": "loot:crypt",
		"danger": 4,
		"has_boss": false,
	},
}

## Weighted loot tables keyed by table_id.
const LOOT_TABLES := {
	"loot:camp": [
		{"item_id": "item:dried_ration", "name": "Dried Ration", "rarity": "common", "weight": 40, "min": 1, "max": 3},
		{"item_id": "item:torch_bundle", "name": "Tallow Torch", "rarity": "common", "weight": 35, "min": 2, "max": 5},
		{"item_id": "item:coin_pouch", "name": "Coin Pouch", "rarity": "common", "weight": 30, "min": 4, "max": 12},
		{"item_id": "item:iron_nail_kit", "name": "Smith's Kit", "rarity": "uncommon", "weight": 15, "min": 1, "max": 2},
		{"item_id": "item:sorcery_scroll_spark", "name": "Sorcery Scroll: Kindling", "rarity": "rare", "weight": 5, "min": 1, "max": 1},
	],
	"loot:watchtower": [
		{"item_id": "item:coin_pouch", "name": "Coin Pouch", "rarity": "common", "weight": 35, "min": 8, "max": 20},
		{"item_id": "item:bone_arrow_bundle", "name": "Fletched Bolts", "rarity": "common", "weight": 35, "min": 4, "max": 12},
		{"item_id": "item:tempered_ingot", "name": "Tempered Iron Ingot", "rarity": "uncommon", "weight": 20, "min": 1, "max": 3},
		{"item_id": "item:embersteel_shard", "name": "Embersteel Shard", "rarity": "rare", "weight": 8, "min": 1, "max": 2},
		{"item_id": "item:grave_token", "name": "Grave-Token", "rarity": "relic", "weight": 2, "min": 1, "max": 1},
	],
	"loot:shrine": [
		{"item_id": "item:ward_petal", "name": "Ward Petal", "rarity": "common", "weight": 35, "min": 2, "max": 4},
		{"item_id": "item:sorcery_scroll_ward", "name": "Sorcery Scroll: Veil Ward", "rarity": "uncommon", "weight": 25, "min": 1, "max": 1},
		{"item_id": "item:veil_vial", "name": "Stabilizing Vial", "rarity": "rare", "weight": 12, "min": 1, "max": 2},
		{"item_id": "item:grave_token", "name": "Grave-Token", "rarity": "relic", "weight": 3, "min": 1, "max": 1},
	],
	"loot:crypt": [
		{"item_id": "item:coin_pouch", "name": "Old Coin Pouch", "rarity": "common", "weight": 30, "min": 15, "max": 40},
		{"item_id": "item:silver_dust", "name": "Silver Dust", "rarity": "uncommon", "weight": 25, "min": 2, "max": 5},
		{"item_id": "item:embersteel_ingot", "name": "Embersteel Ingot", "rarity": "rare", "weight": 12, "min": 1, "max": 2},
		{"item_id": "item:voidglass_shard", "name": "Voidglass Shard", "rarity": "rare", "weight": 8, "min": 1, "max": 2},
		{"item_id": "item:sorcery_scroll_anchor", "name": "Sorcery Scroll: Soul Anchor", "rarity": "relic", "weight": 3, "min": 1, "max": 1},
		{"item_id": "item:grave_token", "name": "Grave-Token", "rarity": "relic", "weight": 2, "min": 1, "max": 1},
	],
}

## Optional runtime custom packs layered atop built-ins.
var custom_flora: Dictionary = {}
var custom_structures: Dictionary = {}
var custom_loot_tables: Dictionary = {}


# ---------------------------------------------------------------------------
# Query helpers
# ---------------------------------------------------------------------------

func flora_for_biome(biome_id: String) -> Array:
	var key := biome_id.strip_edges().to_lower()
	var out: Array = []
	for e in BIOME_FLORA.get(key, []):
		out.append((e as Dictionary).duplicate(true))
	for e in custom_flora.get(key, []):
		out.append((e as Dictionary).duplicate(true))
	return out


func structures_for_biome(biome_id: String) -> Array:
	var key := biome_id.strip_edges().to_lower()
	var out: Array = []
	for tid in STRUCTURE_TEMPLATES.keys():
		var t: Dictionary = STRUCTURE_TEMPLATES[tid]
		if (t["biomes"] as Array).has(key):
			out.append(t.duplicate(true))
	for tid in custom_structures.keys():
		var t: Dictionary = custom_structures[tid]
		if (t["biomes"] as Array).has(key):
			out.append(t.duplicate(true))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["id"]) < str(b["id"]))
	return out


func get_loot_table(table_id: String) -> Array:
	var out: Array = []
	for e in LOOT_TABLES.get(table_id, []):
		out.append((e as Dictionary).duplicate(true))
	for e in custom_loot_tables.get(table_id, []):
		out.append((e as Dictionary).duplicate(true))
	return out


# ---------------------------------------------------------------------------
# Deterministic weighted loot roller
# ---------------------------------------------------------------------------

func roll_loot(table_id: String, seed_val: int, rolls: int = 3) -> Dictionary:
	var table := get_loot_table(table_id)
	if table.is_empty():
		return {"ok": false, "reason": "table_not_found", "drops": []}
	var total_weight := 0
	for e in table:
		total_weight += maxi(0, int((e as Dictionary).get("weight", 0)))
	if total_weight <= 0:
		return {"ok": false, "reason": "zero_weight_table", "drops": []}

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var drops: Array = []
	var count := maxi(0, rolls)
	for _i in range(count):
		var pick := rng.randi_range(0, total_weight - 1)
		var acc := 0
		var chosen: Dictionary = table[0]
		for e in table:
			var ed: Dictionary = e
			var w := maxi(0, int(ed.get("weight", 0)))
			acc += w
			if pick < acc:
				chosen = ed
				break
		var lo := int(chosen.get("min", 1))
		var hi := maxi(lo, int(chosen.get("max", lo)))
		var qty := rng.randi_range(lo, hi)
		drops.append({
			"item_id": str(chosen["item_id"]),
			"name": str(chosen.get("name", chosen["item_id"])),
			"rarity": str(chosen.get("rarity", "common")),
			"qty": qty,
		})
	return {"ok": true, "reason": "", "table_id": table_id, "seed": seed_val, "drops": drops}


# ---------------------------------------------------------------------------
# Pack validator & hermetic JSON serialization
# ---------------------------------------------------------------------------

static func validate_pack(pack: Dictionary) -> Dictionary:
	var errors: Array = []
	if int(pack.get("version", -1)) != SAVE_VERSION:
		errors.append("unsupported_version")
	var structs_v: Variant = pack.get("structures", {})
	if structs_v is Dictionary:
		for tid in (structs_v as Dictionary).keys():
			var s: Variant = structs_v[tid]
			if not (s is Dictionary):
				errors.append("non_dict_structure:" + str(tid))
				continue
			var sd: Dictionary = s
			if bool(sd.get("has_boss", false)):
				errors.append("boss_not_allowed:" + str(tid))
			var sz_v: Variant = sd.get("size", [])
			if sz_v is Array and (sz_v as Array).size() != 2:
				errors.append("bad_size:" + str(tid))
	var loot_v: Variant = pack.get("loot_tables", {})
	if loot_v is Dictionary:
		for lid in (loot_v as Dictionary).keys():
			var arr: Variant = loot_v[lid]
			if not (arr is Array):
				errors.append("bad_loot_table:" + str(lid))
				continue
			for e in arr:
				if not (e is Dictionary):
					errors.append("non_dict_loot_entry:" + str(lid))
					continue
				var ed: Dictionary = e
				if int(ed.get("weight", 0)) < 0:
					errors.append("negative_weight:" + str(lid))
				if not RARITY_TIERS.has(str(ed.get("rarity", "common"))):
					errors.append("invalid_rarity:" + str(lid))
	return {"ok": errors.is_empty(), "errors": errors}


func to_dict() -> Dictionary:
	var s_out := {}
	for tid in custom_structures.keys():
		var t: Dictionary = custom_structures[tid]
		var sz: Vector2i = t["size"]
		var tc := t.duplicate(true)
		tc["size"] = [sz.x, sz.y]
		s_out[str(tid)] = tc
	return {
		"version": SAVE_VERSION,
		"flora": custom_flora.duplicate(true),
		"structures": s_out,
		"loot_tables": custom_loot_tables.duplicate(true),
	}


func from_dict(data: Dictionary) -> Dictionary:
	var check := validate_pack(data)
	if not bool(check["ok"]):
		return {"ok": false, "errors": check["errors"]}
	custom_flora = (data.get("flora", {}) as Dictionary).duplicate(true)
	custom_loot_tables = (data.get("loot_tables", {}) as Dictionary).duplicate(true)
	custom_structures.clear()
	var s_in: Dictionary = data.get("structures", {})
	for tid in s_in.keys():
		var sd: Dictionary = (s_in[tid] as Dictionary).duplicate(true)
		var sz_v: Variant = sd.get("size", [9, 9])
		if sz_v is Array and (sz_v as Array).size() == 2:
			sd["size"] = Vector2i(int(sz_v[0]), int(sz_v[1]))
		sd["has_boss"] = false
		custom_structures[str(tid)] = sd
	return {"ok": true, "errors": []}


# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures: Array = []
	var cp = load("res://scripts/content_packs.gd").new()

	# 1. All core biomes have flora
	for b in ["realm_plains", "taiga", "marsh", "highland", "coast", "ashland", "emberdeep", "hollow"]:
		_expect(failures, not cp.flora_for_biome(b).is_empty(), "biome %s missing flora" % b)

	# 2. No structure template has a boss
	for tid in STRUCTURE_TEMPLATES.keys():
		var t: Dictionary = STRUCTURE_TEMPLATES[tid]
		_expect(failures, not bool(t.get("has_boss", true)), "structure %s must set has_boss=false" % tid)
		_expect(failures, LOOT_TABLES.has(str(t["loot_table"])), "structure %s references missing loot table" % tid)

	# 3. Biome structure filtering
	_expect(failures, not cp.structures_for_biome("marsh").is_empty(), "marsh should have structures")
	_expect(failures, not cp.structures_for_biome("hollow").is_empty(), "hollow should have structures")

	# 4. Deterministic loot rolling
	var r1 = cp.roll_loot("loot:crypt", 424242, 4)
	var r2 = cp.roll_loot("loot:crypt", 424242, 4)
	_expect(failures, bool(r1["ok"]) and (r1["drops"] as Array).size() == 4, "loot roll count mismatch")
	_expect(failures, JSON.stringify(r1["drops"]) == JSON.stringify(r2["drops"]), "seeded loot roll must be deterministic")
	_expect(failures, not bool(cp.roll_loot("loot:nonexistent", 1, 1)["ok"]), "missing loot table must fail")

	# 5. Loot table schema validity
	for lid in LOOT_TABLES.keys():
		for e in LOOT_TABLES[lid]:
			var ed: Dictionary = e
			_expect(failures, int(ed.get("weight", 0)) > 0, "table %s entry weight must be > 0" % lid)
			_expect(failures, RARITY_TIERS.has(str(ed.get("rarity", ""))), "table %s invalid rarity" % lid)

	# 6. Validator rejects boss structures and bad rarities
	var bad_pack := {
		"version": SAVE_VERSION,
		"structures": {"tpl:bad": {"size": [15, 15], "has_boss": true}},
		"loot_tables": {"loot:bad": [{"item_id": "x", "rarity": "mythic", "weight": -1}]},
	}
	var vbad := validate_pack(bad_pack)
	_expect(failures, not bool(vbad["ok"]) and (vbad["errors"] as Array).size() >= 3,
		"validator must reject has_boss, invalid rarity, and negative weight")

	# 7. Hermetic JSON round-trip for custom pack
	var custom := {
		"version": SAVE_VERSION,
		"flora": {"marsh": [{"id": "flora:ash_lotus", "name": "Ash Lotus", "kind": "flower", "reagent": "ash_petal", "rarity": "rare"}]},
		"structures": {"tpl:custom_cairn": {"id": "tpl:custom_cairn", "name": "Hollow Cairn", "kind": "shrine", "size": [7, 7], "biomes": ["hollow"], "loot_table": "loot:shrine", "danger": 2, "has_boss": false}},
		"loot_tables": {},
	}
	var parsed: Variant = JSON.parse_string(JSON.stringify(custom))
	_expect(failures, parsed is Dictionary, "JSON round-trip must parse as Dictionary")
	if parsed is Dictionary:
		var lr = cp.from_dict(parsed)
		_expect(failures, bool(lr["ok"]), "valid custom pack should load")
		_expect(failures, cp.flora_for_biome("marsh").size() == 4, "custom flora should layer onto built-ins")
		_expect(failures, cp.structures_for_biome("hollow").size() == 2, "custom structure should layer onto built-ins")

	return failures
