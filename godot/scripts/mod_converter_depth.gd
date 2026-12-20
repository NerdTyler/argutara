class_name ModConverterDepth
extends RefCounted

## Extended clean-room mod converter mapping table, report-card accuracy scorer,
## and built-in synthetic sandbox test suite for Argutara.
##
## Maps generic behavioral tokens (blocks, items, recipes, tags, loot entries,
## crafting stations, biomes, tool tiers, status effects) onto original dark
## fantasy Argutara identifiers with explicit confidence tiers.
## Strictly MIT / clean-room: zero external proprietary code, assets, or names.

const TIER_EXACT := "exact"
const TIER_ADAPTED := "adapted"
const TIER_STUB := "stub"
const TIER_UNSUPPORTED := "unsupported"

const TIER_SCORES := {
	"exact": 1.0,
	"adapted": 0.72,
	"stub": 0.25,
	"unsupported": 0.0,
}

const CATEGORY_WEIGHTS := {
	"blocks": 1.25,
	"items": 1.15,
	"recipes": 1.10,
	"tags": 0.75,
	"loot_entries": 1.00,
	"crafting_stations": 1.05,
	"biomes": 0.90,
	"tool_tiers": 0.95,
	"status_effects": 0.85,
}

const ALLOWED_LICENSES := [
	"mit",
	"cc0-1.0",
	"cc0",
	"apache-2.0",
	"bsd-2-clause",
	"bsd-3-clause",
	"isc",
	"unlicense",
	"zlib",
]

const FORBIDDEN_LICENSE_TOKENS := [
	"proprietary",
	"all-rights-reserved",
	"arr",
	"non-commercial",
	"cc-by-nc",
	"gpl-3.0-only-no-mit",
	"commercial-restricted",
	"unlicensed-dump",
]

const FLAGGED_ASSET_TOKENS := [
	"extracted_jar_texture",
	"ripped_audio",
	"proprietary_atlas",
	"decompiled_bytecode",
	"copyrighted_soundbank",
	"third_party_non_mit",
]

const CATEGORIES := [
	"blocks",
	"items",
	"recipes",
	"tags",
	"loot_entries",
	"crafting_stations",
	"biomes",
	"tool_tiers",
	"status_effects",
]

var version: int = 1
var mappings: Dictionary = {}
var last_report: Dictionary = {}
var custom_overrides: Dictionary = {}
var auto_run_director: bool = false


func _init() -> void:
	mappings = build_default_mappings()


static func build_default_mappings() -> Dictionary:
	return {
		"blocks": {
			"generic:stone": {"target": "argutara:slate_stone", "tier": TIER_EXACT, "note": "Direct structural stone block"},
			"generic:cobble": {"target": "argutara:rough_cairn", "tier": TIER_EXACT, "note": "Fractured masonry block"},
			"generic:dirt": {"target": "argutara:peat_soil", "tier": TIER_EXACT, "note": "Basic ground soil"},
			"generic:grass_soil": {"target": "argutara:moss_turf", "tier": TIER_EXACT, "note": "Surface turf layer"},
			"generic:sand": {"target": "argutara:ash_sand", "tier": TIER_EXACT, "note": "Gravity-affected granular sand"},
			"generic:gravel": {"target": "argutara:shale_grit", "tier": TIER_EXACT, "note": "Loose falling aggregate"},
			"generic:log_oak": {"target": "argutara:ironbark_log", "tier": TIER_EXACT, "note": "Primary deciduous timber"},
			"generic:planks_oak": {"target": "argutara:ironbark_planks", "tier": TIER_EXACT, "note": "Milled timber planks"},
			"generic:log_spruce": {"target": "argutara:gravepine_log", "tier": TIER_EXACT, "note": "Highland dark conifer log"},
			"generic:planks_spruce": {"target": "argutara:gravepine_planks", "tier": TIER_EXACT, "note": "Dark conifer planks"},
			"generic:leaves": {"target": "argutara:canopy_fronds", "tier": TIER_ADAPTED, "note": "Uses Argutara wind-sway foliage shader"},
			"generic:glass": {"target": "argutara:quarry_pane", "tier": TIER_EXACT, "note": "Translucent kiln-fired glass"},
			"generic:iron_ore": {"target": "argutara:bog_iron_vein", "tier": TIER_EXACT, "note": "Mid-tier ferrous ore"},
			"generic:coal_ore": {"target": "argutara:pitch_coal_vein", "tier": TIER_EXACT, "note": "Smelting fuel ore"},
			"generic:gold_ore": {"target": "argutara:sunbrass_vein", "tier": TIER_ADAPTED, "note": "Mapped to dark-fantasy gilding alloy"},
			"generic:torch": {"target": "argutara:tallow_sconce", "tier": TIER_EXACT, "note": "Standard wall/floor light source"},
			"generic:obsidian": {"target": "argutara:basalt_glass", "tier": TIER_EXACT, "note": "High-blast volcanic stone"},
			"generic:bricks": {"target": "argutara:kiln_brick", "tier": TIER_EXACT, "note": "Masonry fired brick"},
			"generic:ice": {"target": "argutara:rime_plate", "tier": TIER_ADAPTED, "note": "Low-friction slippery ice slab"},
			"generic:fluid_water": {"target": "argutara:cold_water", "tier": TIER_EXACT, "note": "Flowing liquid channel"},
			"generic:fluid_lava": {"target": "argutara:slag_magma", "tier": TIER_ADAPTED, "note": "Harmful slow-flow molten block"},
			"generic:red_signal_wire": {"target": "argutara:rune_conduit", "tier": TIER_STUB, "note": "Signal propagation pending full pulse solver"},
			"generic:portal_frame": {"target": "argutara:rift_monolith", "tier": TIER_UNSUPPORTED, "note": "Cross-realm transport deferred"},
		},
		"items": {
			"generic:stick": {"target": "argutara:ash_shaft", "tier": TIER_EXACT, "note": "Basic crafting shaft"},
			"generic:coal": {"target": "argutara:pitch_coal", "tier": TIER_EXACT, "note": "Kiln fuel unit"},
			"generic:iron_ingot": {"target": "argutara:iron_bar", "tier": TIER_EXACT, "note": "Standard forged metal bar"},
			"generic:gold_ingot": {"target": "argutara:sunbrass_bar", "tier": TIER_ADAPTED, "note": "Trade and gilding bar"},
			"generic:gem_high": {"target": "argutara:void_shard", "tier": TIER_ADAPTED, "note": "High-tier crystalline reagent"},
			"generic:string": {"target": "argutara:flax_twine", "tier": TIER_EXACT, "note": "Woven cordage"},
			"generic:leather": {"target": "argutara:cured_hide", "tier": TIER_EXACT, "note": "Tanned armor backing"},
			"generic:bread": {"target": "argutara:hearth_loaf", "tier": TIER_EXACT, "note": "Staple ration"},
			"generic:arrow": {"target": "argutara:iron_bolt", "tier": TIER_EXACT, "note": "Ranged projectile"},
			"generic:bow": {"target": "argutara:yew_recurve", "tier": TIER_EXACT, "note": "Primary ranged weapon"},
			"generic:pickaxe_iron": {"target": "argutara:iron_pick", "tier": TIER_EXACT, "note": "Standard mining tool"},
			"generic:sword_iron": {"target": "argutara:iron_blade", "tier": TIER_EXACT, "note": "Standard melee blade"},
			"generic:axe_iron": {"target": "argutara:iron_hatchet", "tier": TIER_EXACT, "note": "Timber felling tool"},
			"generic:bucket": {"target": "argutara:pitch_pail", "tier": TIER_EXACT, "note": "Liquid transport vessel"},
			"generic:compass": {"target": "argutara:lodestar_dial", "tier": TIER_ADAPTED, "note": "Points to world hearth origin"},
			"generic:potion_vial": {"target": "argutara:tonic_phial", "tier": TIER_ADAPTED, "note": "Alchemical vessel"},
			"generic:music_disc": {"target": "argutara:bark_scroll", "tier": TIER_STUB, "note": "Playback deck not yet wired"},
		},
		"recipes": {
			"generic:shaped_3x3": {"target": "argutara:grid_recipe_3x3", "tier": TIER_EXACT, "note": "Standard 3x3 grid recipe"},
			"generic:shaped_2x2": {"target": "argutara:grid_recipe_2x2", "tier": TIER_EXACT, "note": "Hand-craft 2x2 grid recipe"},
			"generic:shapeless": {"target": "argutara:shapeless_recipe", "tier": TIER_EXACT, "note": "Order-independent ingredient mix"},
			"generic:smelting": {"target": "argutara:kiln_smelt", "tier": TIER_EXACT, "note": "Thermal conversion with fuel"},
			"generic:blasting": {"target": "argutara:foundry_blast", "tier": TIER_ADAPTED, "note": "High-heat ore smelt mapped to foundry speed"},
			"generic:smoking": {"target": "argutara:hearth_cure", "tier": TIER_ADAPTED, "note": "Food curing mapped to hearth cycle"},
			"generic:stonecutting": {"target": "argutara:mason_carve", "tier": TIER_ADAPTED, "note": "Single-input masonry transform"},
			"generic:smithing_trim": {"target": "argutara:anvil_inlay", "tier": TIER_STUB, "note": "Cosmetic inlay visuals pending"},
			"generic:brewing_stand": {"target": "argutara:alembic_distill", "tier": TIER_STUB, "note": "Multi-stage alchemy queue stubbed"},
		},
		"tags": {
			"generic:logs": {"target": "argutara:tag_timber_logs", "tier": TIER_EXACT, "note": "All choppable log blocks"},
			"generic:planks": {"target": "argutara:tag_milled_planks", "tier": TIER_EXACT, "note": "All milled plank blocks"},
			"generic:ores": {"target": "argutara:tag_ore_veins", "tier": TIER_EXACT, "note": "Harvestable mineral veins"},
			"generic:stones": {"target": "argutara:tag_masonry_stone", "tier": TIER_EXACT, "note": "Structural stone family"},
			"generic:fuels": {"target": "argutara:tag_kiln_fuels", "tier": TIER_EXACT, "note": "Combustible furnace inputs"},
			"generic:foods": {"target": "argutara:tag_rations", "tier": TIER_EXACT, "note": "Consumable nourishment items"},
			"generic:tools_mine": {"target": "argutara:tag_excavators", "tier": TIER_EXACT, "note": "Pick and shovel tool group"},
			"generic:fluids": {"target": "argutara:tag_liquids", "tier": TIER_ADAPTED, "note": "Mapped to Argutara flow-cell tags"},
			"generic:banner_patterns": {"target": "argutara:tag_heraldry_glyphs", "tier": TIER_STUB, "note": "Faction heraldry glyphs pending"},
		},
		"loot_entries": {
			"generic:item_drop": {"target": "argutara:loot_item", "tier": TIER_EXACT, "note": "Direct weighted item entry"},
			"generic:tag_expand": {"target": "argutara:loot_tag_pool", "tier": TIER_EXACT, "note": "Expands tag group into weighted pool"},
			"generic:nested_table": {"target": "argutara:loot_subtable", "tier": TIER_EXACT, "note": "Delegates roll to child table"},
			"generic:count_uniform": {"target": "argutara:loot_range_count", "tier": TIER_EXACT, "note": "Uniform min/max stack count"},
			"generic:silk_preserve": {"target": "argutara:loot_intact_harvest", "tier": TIER_ADAPTED, "note": "Preserves block form when intact trait active"},
			"generic:fortune_scale": {"target": "argutara:loot_bounty_bonus", "tier": TIER_ADAPTED, "note": "Scales yield using deterministic bonus curve"},
			"generic:condition_biome": {"target": "argutara:loot_region_gate", "tier": TIER_ADAPTED, "note": "Evaluates against Argutara biome key"},
			"generic:function_enchant_random": {"target": "argutara:loot_sigil_roll", "tier": TIER_STUB, "note": "Sigil rolling waits on enchantment table"},
		},
		"crafting_stations": {
			"generic:crafting_table": {"target": "argutara:carpenter_bench", "tier": TIER_EXACT, "note": "3x3 assembly station"},
			"generic:furnace": {"target": "argutara:clay_kiln", "tier": TIER_EXACT, "note": "Standard smelting kiln"},
			"generic:blast_furnace": {"target": "argutara:bloomery_foundry", "tier": TIER_ADAPTED, "note": "Faster ore processing station"},
			"generic:anvil": {"target": "argutara:iron_anvil", "tier": TIER_EXACT, "note": "Tool repair and forging station"},
			"generic:stonecutter": {"target": "argutara:mason_table", "tier": TIER_ADAPTED, "note": "Block carving station"},
			"generic:grindstone": {"target": "argutara:whetstone_wheel", "tier": TIER_EXACT, "note": "Blade sharpening and repair"},
			"generic:loom": {"target": "argutara:weavers_frame", "tier": TIER_STUB, "note": "Cloth pattern UI queued"},
			"generic:enchanting_table": {"target": "argutara:sigil_lectern", "tier": TIER_STUB, "note": "Sigil imbuing deferred"},
		},
		"biomes": {
			"generic:plains": {"target": "argutara:ashen_steppe", "tier": TIER_EXACT, "note": "Open rolling highland steppe"},
			"generic:forest": {"target": "argutara:ironbark_wood", "tier": TIER_EXACT, "note": "Dense temperate timberland"},
			"generic:taiga": {"target": "argutara:gravepine_reach", "tier": TIER_EXACT, "note": "Cold conifer uplands"},
			"generic:swamp": {"target": "argutara:pale_marsh", "tier": TIER_EXACT, "note": "Foggy lowland bog"},
			"generic:desert": {"target": "argutara:cinder_dunes", "tier": TIER_ADAPTED, "note": "Dry ash-and-sand expanse"},
			"generic:mountains": {"target": "argutara:crag_peaks", "tier": TIER_EXACT, "note": "High elevation rocky peaks"},
			"generic:ocean": {"target": "argutara:grey_deep", "tier": TIER_EXACT, "note": "Cold deep sea"},
			"generic:river": {"target": "argutara:slate_channel", "tier": TIER_EXACT, "note": "Freshwater drainage channel"},
			"generic:badlands": {"target": "argutara:rust_mesa", "tier": TIER_ADAPTED, "note": "Iron-stained stratified plateaus"},
			"generic:deep_cavern": {"target": "argutara:hollow_deeps", "tier": TIER_ADAPTED, "note": "Subterranean vaulted caverns"},
		},
		"tool_tiers": {
			"generic:wood": {"target": "argutara:tier_timber", "tier": TIER_EXACT, "note": "Harvest level 0, low durability"},
			"generic:stone": {"target": "argutara:tier_slate", "tier": TIER_EXACT, "note": "Harvest level 1, early mining"},
			"generic:iron": {"target": "argutara:tier_bog_iron", "tier": TIER_EXACT, "note": "Harvest level 2, mid progression"},
			"generic:gold": {"target": "argutara:tier_sunbrass", "tier": TIER_ADAPTED, "note": "Fast swing, low durability"},
			"generic:diamond": {"target": "argutara:tier_voidsteel", "tier": TIER_ADAPTED, "note": "Harvest level 3, high durability"},
			"generic:nether_alloy": {"target": "argutara:tier_cinderplate", "tier": TIER_ADAPTED, "note": "Harvest level 4, heat-resistant"},
		},
		"status_effects": {
			"generic:speed": {"target": "argutara:fx_haste_stride", "tier": TIER_EXACT, "note": "Movement velocity modifier"},
			"generic:slowness": {"target": "argutara:fx_mire_drag", "tier": TIER_EXACT, "note": "Movement speed penalty"},
			"generic:haste": {"target": "argutara:fx_quick_hands", "tier": TIER_EXACT, "note": "Dig and swing speed boost"},
			"generic:strength": {"target": "argutara:fx_iron_vigor", "tier": TIER_EXACT, "note": "Melee damage multiplier"},
			"generic:regen": {"target": "argutara:fx_hearth_mend", "tier": TIER_EXACT, "note": "Gradual health restoration"},
			"generic:poison": {"target": "argutara:fx_bog_blight", "tier": TIER_EXACT, "note": "Non-lethal damage over time"},
			"generic:fire_resist": {"target": "argutara:fx_ash_ward", "tier": TIER_EXACT, "note": "Heat and flame mitigation"},
			"generic:night_vision": {"target": "argutara:fx_owl_sight", "tier": TIER_ADAPTED, "note": "Gamma lift with dark-fantasy vignette"},
			"generic:water_breathing": {"target": "argutara:fx_gill_draft", "tier": TIER_EXACT, "note": "Prevents drowning drain"},
			"generic:levitation": {"target": "argutara:fx_updraft", "tier": TIER_STUB, "note": "Vertical drift awaits air-impulse tuning"},
		},
	}


func register_override(category: String, source_key: String, target: String, tier: String, note: String = "") -> bool:
	if not CATEGORIES.has(category):
		return false
	if not TIER_SCORES.has(tier):
		return false
	if source_key.strip_edges().is_empty() or target.strip_edges().is_empty():
		return false
	if not custom_overrides.has(category):
		custom_overrides[category] = {}
	custom_overrides[category][source_key] = {
		"target": target,
		"tier": tier,
		"note": note,
	}
	return true


func lookup_mapping(category: String, source_key: String) -> Dictionary:
	if custom_overrides.has(category) and custom_overrides[category].has(source_key):
		var ov: Dictionary = custom_overrides[category][source_key]
		return {
			"source": source_key,
			"category": category,
			"target": str(ov.get("target", "")),
			"tier": str(ov.get("tier", TIER_STUB)),
			"note": str(ov.get("note", "")),
			"overridden": true,
		}
	if mappings.has(category) and mappings[category].has(source_key):
		var entry: Dictionary = mappings[category][source_key]
		return {
			"source": source_key,
			"category": category,
			"target": str(entry.get("target", "")),
			"tier": str(entry.get("tier", TIER_STUB)),
			"note": str(entry.get("note", "")),
			"overridden": false,
		}
	return {
		"source": source_key,
		"category": category,
		"target": "argutara:stub_" + source_key.replace(":", "_"),
		"tier": TIER_STUB,
		"note": "Unmapped key; generated clean-room placeholder stub",
		"unmapped": true,
		"overridden": false,
	}


func mapping_stats() -> Dictionary:
	var by_tier := {
		TIER_EXACT: 0,
		TIER_ADAPTED: 0,
		TIER_STUB: 0,
		TIER_UNSUPPORTED: 0,
	}
	var by_category := {}
	var total := 0
	for cat in CATEGORIES:
		var cat_dict: Dictionary = mappings.get(cat, {})
		by_category[cat] = cat_dict.size()
		for k in cat_dict.keys():
			var t := str(cat_dict[k].get("tier", TIER_STUB))
			if by_tier.has(t):
				by_tier[t] += 1
			total += 1
	return {
		"total_mappings": total,
		"by_tier": by_tier,
		"by_category": by_category,
	}


func evaluate_manifest(manifest: Variant) -> Dictionary:
	var report := {
		"mod_id": "",
		"mod_name": "",
		"license": "",
		"rejected": false,
		"rejection_reasons": [],
		"license_warnings": [],
		"asset_warnings": [],
		"duplicate_ids": [],
		"malformed_entries": [],
		"unmapped_keys": [],
		"stubbed_keys": [],
		"unsupported_keys": [],
		"per_category": {},
		"totals": {
			"exact": 0,
			"adapted": 0,
			"stub": 0,
			"unsupported": 0,
			"entries": 0,
		},
		"score": 0.0,
		"grade": "F",
		"summary_lines": [],
	}

	if typeof(manifest) != TYPE_DICTIONARY or manifest.is_empty():
		report["rejected"] = true
		report["rejection_reasons"].append("Manifest is empty or not a dictionary")
		report["summary_lines"].append("REJECTED: Empty or malformed manifest payload.")
		last_report = report
		return report

	var m: Dictionary = manifest
	var mod_id := str(m.get("mod_id", "")).strip_edges()
	var mod_name := str(m.get("mod_name", mod_id)).strip_edges()
	if mod_id.is_empty():
		report["malformed_entries"].append("missing:mod_id")
		report["rejected"] = true
		report["rejection_reasons"].append("Missing required mod_id field")

	report["mod_id"] = mod_id
	report["mod_name"] = mod_name

	var lic_raw := str(m.get("license", "")).strip_edges()
	var lic_low := lic_raw.to_lower()
	report["license"] = lic_raw
	if lic_low.is_empty():
		report["license_warnings"].append("Missing license declaration; manual MIT audit required")
	elif _contains_any_token(lic_low, FORBIDDEN_LICENSE_TOKENS):
		report["rejected"] = true
		report["rejection_reasons"].append("Disallowed license detected: %s" % lic_raw)
		report["license_warnings"].append("License rejected for Argutara MIT-only compatibility: %s" % lic_raw)
	elif not ALLOWED_LICENSES.has(lic_low):
		report["license_warnings"].append("Unrecognized license '%s'; verify MIT compatibility before bundling" % lic_raw)

	var assets: Variant = m.get("assets", [])
	if typeof(assets) == TYPE_ARRAY:
		for asset in assets:
			var a_str := str(asset).to_lower()
			if _contains_any_token(a_str, FLAGGED_ASSET_TOKENS):
				report["rejected"] = true
				report["asset_warnings"].append("Flagged non-clean-room asset token: %s" % str(asset))
				report["rejection_reasons"].append("Rejected flagged asset: %s" % str(asset))
	elif assets != null:
		report["malformed_entries"].append("invalid_type:assets")

	var entries_root: Variant = m.get("entries", {})
	if typeof(entries_root) != TYPE_DICTIONARY:
		report["malformed_entries"].append("invalid_type:entries")
		report["rejected"] = true
		report["rejection_reasons"].append("Manifest entries field must be a dictionary")
		report["summary_lines"].append("REJECTED: Manifest entries field is malformed.")
		last_report = report
		return report

	var entries: Dictionary = entries_root
	var weighted_earned := 0.0
	var weighted_possible := 0.0
	var seen_global := {}

	for cat in CATEGORIES:
		var cat_raw: Variant = entries.get(cat, [])
		var cat_report := {
			"count": 0,
			"exact": 0,
			"adapted": 0,
			"stub": 0,
			"unsupported": 0,
			"score": 0.0,
		}
		if cat_raw == null:
			report["per_category"][cat] = cat_report
			continue
		if typeof(cat_raw) != TYPE_ARRAY:
			report["malformed_entries"].append("invalid_category_type:%s" % cat)
			report["per_category"][cat] = cat_report
			continue

		var cat_weight := float(CATEGORY_WEIGHTS.get(cat, 1.0))
		var cat_earned := 0.0
		var cat_possible := 0.0
		var seen_in_cat := {}

		for item in cat_raw:
			var key := ""
			if typeof(item) == TYPE_STRING:
				key = str(item).strip_edges()
			elif typeof(item) == TYPE_DICTIONARY and item.has("id"):
				key = str(item["id"]).strip_edges()
			else:
				report["malformed_entries"].append("%s:invalid_entry" % cat)
				continue

			if key.is_empty():
				report["malformed_entries"].append("%s:empty_id" % cat)
				continue

			if seen_in_cat.has(key) or seen_global.has("%s::%s" % [cat, key]):
				report["duplicate_ids"].append("%s:%s" % [cat, key])
				continue

			seen_in_cat[key] = true
			seen_global["%s::%s" % [cat, key]] = true

			var mapped := lookup_mapping(cat, key)
			var tier := str(mapped.get("tier", TIER_STUB))
			var t_score := float(TIER_SCORES.get(tier, 0.0))

			cat_report["count"] += 1
			cat_report[tier] += 1
			cat_earned += t_score
			cat_possible += 1.0

			report["totals"]["entries"] += 1
			report["totals"][tier] += 1
			weighted_earned += t_score * cat_weight
			weighted_possible += cat_weight

			if bool(mapped.get("unmapped", false)):
				report["unmapped_keys"].append("%s:%s" % [cat, key])
			if tier == TIER_STUB:
				report["stubbed_keys"].append("%s:%s" % [cat, key])
			elif tier == TIER_UNSUPPORTED:
				report["unsupported_keys"].append("%s:%s" % [cat, key])

		if cat_possible > 0.0:
			cat_report["score"] = snappedf((cat_earned / cat_possible) * 100.0, 0.1)
		report["per_category"][cat] = cat_report

	if weighted_possible > 0.0:
		var base_score := (weighted_earned / weighted_possible) * 100.0
		var penalty := float(report["duplicate_ids"].size()) * 2.5 + float(report["malformed_entries"].size()) * 3.0
		report["score"] = snappedf(clampf(base_score - penalty, 0.0, 100.0), 0.1)
	else:
		report["score"] = 0.0
		if not report["rejected"]:
			report["malformed_entries"].append("empty:no_valid_entries")

	if report["rejected"]:
		report["score"] = 0.0
		report["grade"] = "F"
	else:
		report["grade"] = _score_to_grade(float(report["score"]))

	report["summary_lines"] = _build_summary_lines(report)
	last_report = report
	return report


func _score_to_grade(score: float) -> String:
	if score >= 90.0:
		return "A"
	if score >= 80.0:
		return "B"
	if score >= 65.0:
		return "C"
	if score >= 50.0:
		return "D"
	return "F"


func _contains_any_token(haystack: String, tokens: Array) -> bool:
	for tok in tokens:
		if haystack.find(str(tok).to_lower()) != -1:
			return true
	return false


func _build_summary_lines(report: Dictionary) -> Array:
	var lines: Array = []
	var header := "%s (%s) — Grade %s (%.1f%%)" % [
		str(report.get("mod_name", "Unnamed")),
		str(report.get("mod_id", "unknown")),
		str(report.get("grade", "F")),
		float(report.get("score", 0.0)),
	]
	lines.append(header)
	if bool(report.get("rejected", false)):
		lines.append("STATUS: REJECTED (%d reason(s))" % report["rejection_reasons"].size())
	else:
		var t: Dictionary = report["totals"]
		lines.append("Entries: %d | Exact: %d | Adapted: %d | Stub: %d | Unsupported: %d" % [
			int(t.get("entries", 0)),
			int(t.get("exact", 0)),
			int(t.get("adapted", 0)),
			int(t.get("stub", 0)),
			int(t.get("unsupported", 0)),
		])
	if not report["unmapped_keys"].is_empty():
		lines.append("Unmapped keys: %d" % report["unmapped_keys"].size())
	if not report["duplicate_ids"].is_empty():
		lines.append("Duplicate IDs: %d" % report["duplicate_ids"].size())
	if not report["license_warnings"].is_empty():
		lines.append("License warnings: %d" % report["license_warnings"].size())
	if not report["asset_warnings"].is_empty():
		lines.append("Asset warnings: %d" % report["asset_warnings"].size())
	return lines


static func build_sandbox_manifests() -> Array:
	return [
		{
			"name": "clean_mit_pass",
			"manifest": {
				"mod_id": "hearth_masonry",
				"mod_name": "Hearth Masonry Pack",
				"license": "MIT",
				"assets": ["textures/slate_trim_mit.png"],
				"entries": {
					"blocks": ["generic:stone", "generic:cobble", "generic:bricks", "generic:torch"],
					"items": ["generic:stick", "generic:iron_ingot", "generic:bread"],
					"recipes": ["generic:shaped_3x3", "generic:smelting"],
					"tags": ["generic:stones", "generic:fuels"],
					"crafting_stations": ["generic:crafting_table", "generic:furnace"],
					"biomes": ["generic:plains", "generic:forest"],
					"tool_tiers": ["generic:stone", "generic:iron"],
					"status_effects": ["generic:regen"],
				},
			},
			"expect_rejected": false,
			"expect_min_score": 95.0,
		},
		{
			"name": "partial_adaptation",
			"manifest": {
				"mod_id": "ashwood_frontier",
				"mod_name": "Ashwood Frontier",
				"license": "MIT",
				"assets": ["textures/ash_frond_cc0.png"],
				"entries": {
					"blocks": ["generic:leaves", "generic:ice", "generic:fluid_lava", "generic:stone"],
					"items": ["generic:gold_ingot", "generic:gem_high", "generic:compass"],
					"recipes": ["generic:blasting", "generic:smoking", "generic:stonecutting"],
					"loot_entries": ["generic:silk_preserve", "generic:fortune_scale"],
					"biomes": ["generic:desert", "generic:badlands"],
					"tool_tiers": ["generic:diamond", "generic:nether_alloy"],
					"status_effects": ["generic:night_vision"],
				},
			},
			"expect_rejected": false,
			"expect_min_score": 65.0,
			"expect_max_score": 92.0,
		},
		{
			"name": "unknown_id_stub",
			"manifest": {
				"mod_id": "obscure_curios",
				"mod_name": "Obscure Curios",
				"license": "CC0-1.0",
				"assets": [],
				"entries": {
					"blocks": ["generic:stone", "mystery:chrono_brick"],
					"items": ["mystery:star_quill"],
					"status_effects": ["mystery:gloom_echo"],
				},
			},
			"expect_rejected": false,
			"expect_unmapped_count": 3,
		},
		{
			"name": "license_risk_rejection",
			"manifest": {
				"mod_id": "locked_pack",
				"mod_name": "Locked Proprietary Pack",
				"license": "All-Rights-Reserved Proprietary",
				"assets": ["extracted_jar_texture/block_atlas.png"],
				"entries": {
					"blocks": ["generic:stone"],
				},
			},
			"expect_rejected": true,
			"expect_asset_warning": true,
		},
		{
			"name": "duplicate_id_conflict",
			"manifest": {
				"mod_id": "dup_test_pack",
				"mod_name": "Duplicate Test Pack",
				"license": "MIT",
				"assets": [],
				"entries": {
					"blocks": ["generic:stone", "generic:stone", "generic:cobble"],
					"items": ["generic:stick", "generic:stick"],
				},
			},
			"expect_rejected": false,
			"expect_duplicate_count": 2,
		},
		{
			"name": "empty_malformed_manifest",
			"manifest": {},
			"expect_rejected": true,
		},
		{
			"name": "mixed_unsupported_pack",
			"manifest": {
				"mod_id": "rift_architects",
				"mod_name": "Rift Architects",
				"license": "Apache-2.0",
				"assets": [],
				"entries": {
					"blocks": ["generic:portal_frame", "generic:red_signal_wire", "generic:obsidian"],
					"recipes": ["generic:smithing_trim", "generic:brewing_stand"],
					"crafting_stations": ["generic:loom", "generic:enchanting_table"],
				},
			},
			"expect_rejected": false,
			"expect_unsupported_count": 1,
		},
	]


func run_sandbox_suite() -> Dictionary:
	var results: Array = []
	var passed := 0
	var cases := build_sandbox_manifests()
	for tc in cases:
		var report := evaluate_manifest(tc["manifest"])
		var ok := true
		var reasons: Array = []
		if tc.has("expect_rejected") and bool(report["rejected"]) != bool(tc["expect_rejected"]):
			ok = false
			reasons.append("rejected mismatch")
		if tc.has("expect_min_score") and float(report["score"]) < float(tc["expect_min_score"]):
			ok = false
			reasons.append("score below min")
		if tc.has("expect_max_score") and float(report["score"]) > float(tc["expect_max_score"]):
			ok = false
			reasons.append("score above max")
		if tc.has("expect_unmapped_count") and report["unmapped_keys"].size() != int(tc["expect_unmapped_count"]):
			ok = false
			reasons.append("unmapped count mismatch")
		if tc.has("expect_duplicate_count") and report["duplicate_ids"].size() != int(tc["expect_duplicate_count"]):
			ok = false
			reasons.append("duplicate count mismatch")
		if tc.has("expect_unsupported_count") and report["unsupported_keys"].size() != int(tc["expect_unsupported_count"]):
			ok = false
			reasons.append("unsupported count mismatch")
		if tc.has("expect_asset_warning") and bool(tc["expect_asset_warning"]) and report["asset_warnings"].is_empty():
			ok = false
			reasons.append("missing expected asset warning")
		if ok:
			passed += 1
		results.append({
			"name": str(tc["name"]),
			"passed": ok,
			"grade": str(report["grade"]),
			"score": float(report["score"]),
			"rejected": bool(report["rejected"]),
			"reasons": reasons,
		})
	return {
		"total": cases.size(),
		"passed": passed,
		"failed": cases.size() - passed,
		"results": results,
	}


func to_dict() -> Dictionary:
	return {
		"version": version,
		"auto_run_director": auto_run_director,
		"custom_overrides": custom_overrides.duplicate(true),
		"last_report": last_report.duplicate(true),
	}


func from_dict(data: Dictionary) -> void:
	if data.is_empty():
		return
	version = int(data.get("version", 1))
	auto_run_director = bool(data.get("auto_run_director", false))
	var ov: Variant = data.get("custom_overrides", {})
	if typeof(ov) == TYPE_DICTIONARY:
		custom_overrides = ov.duplicate(true)
	var rep: Variant = data.get("last_report", {})
	if typeof(rep) == TYPE_DICTIONARY:
		last_report = rep.duplicate(true)


static func selftest() -> Array:
	var failures: Array = []
	var conv = load("res://scripts/mod_converter_depth.gd").new()
	var stats = conv.mapping_stats()
	if int(stats.get("total_mappings", 0)) < 75:
		failures.append("mapping_stats total_mappings expected >= 75")
	if conv.auto_run_director:
		failures.append("auto_run_director must default to false")

	var suite = conv.run_sandbox_suite()
	if int(suite.get("total", 0)) < 6:
		failures.append("sandbox suite expected >= 6 test cases")
	if int(suite.get("failed", 1)) != 0:
		failures.append("sandbox suite failed %d case(s)" % int(suite.get("failed", 0)))

	var override_ok = conv.register_override("blocks", "custom:ember_tile", "argutara:kiln_tile", TIER_EXACT, "Selftest override")
	if not override_ok:
		failures.append("register_override returned false for valid input")
	var looked = conv.lookup_mapping("blocks", "custom:ember_tile")
	if str(looked.get("target", "")) != "argutara:kiln_tile" or not bool(looked.get("overridden", false)):
		failures.append("lookup_mapping did not return custom override")

	var snap = conv.to_dict()
	var restored = load("res://scripts/mod_converter_depth.gd").new()
	restored.from_dict(snap)
	var restored_lookup = restored.lookup_mapping("blocks", "custom:ember_tile")
	if str(restored_lookup.get("target", "")) != "argutara:kiln_tile":
		failures.append("from_dict failed to restore custom_overrides")
	if restored.auto_run_director:
		failures.append("restored auto_run_director must remain false")

	return failures
