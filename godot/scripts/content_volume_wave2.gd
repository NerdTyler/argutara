class_name ContentVolumeWave2
extends RefCounted

## Argutara Review-Phase Lane 2: Content Volume Wave 2
## Pure additive content volume using existing module schemas.
## Zero new game systems, zero local disk I/O, Director default OFF,
## zero bosses / boss rooms, original dark-fantasy naming only.
##
## Merge note (Godot 4.8 class_name trap fix):
##   Use `const ContentVolumeWave2Mod := preload("res://scripts/content_volume_wave2.gd")`
##   in integration code instead of shadowing the class_name.

const VERSION := "w2.1.0"
const BASE_TAG := "v0.23.18"
const PACK_ID := "argutara-content-volume-w2"
const FED_KIND := 30078
const FED_TOPIC := "argutus-fed"
const MAX_APPLIED_IDS := 8192
const DIRECTOR_DEFAULT_ENABLED := false

## Canonical uniform tax by government type (integer bps, docs/DESIGN.md /
## tax_rates_canonical.gd). Unknown/non-canonical government = 0 bps.
## No invented seller/guild/crown split: tax depends only on government,
## routes to the named treasury, burn = 0.
const TAX_RATES := {
	"fascist": 1000,
	"monarchy": 500, "junta": 500, "theocracy": 500, "feudal": 500,
	"technocracy": 500, "republic": 500, "collective": 500,
	"oligarchy": 100,
	"anarchist": 0, "warband": 0, "wilderness": 0,
}
const BURN_BPS := 0


static func tax_bps_for(gov_type: String) -> int:
	return int(TAX_RATES.get(gov_type.strip_edges().to_lower(), 0))


const SORCERY_SCHOOLS := ["ember", "ward", "void", "mending"]
const STANDARD_PROFESSIONS := [
	"farmer",
	"blacksmith",
	"fletcher",
	"mason",
	"cartographer",
	"cleric",
	"leatherworker",
	"librarian",
]
const RARE_PROFESSIONS := ["herbalist", "relic_appraiser"]

## Runtime federation deduplication state (in-memory only; zero disk I/O).
var _applied_ids: Array = []
var _applied_set: Dictionary = {}
var _last_lww: Dictionary = {"seq": -1, "ts": -1, "node_id": "", "id": ""}
var _imported_overrides: Dictionary = {}
var _claimed_quest_ids: Dictionary = {}


# ---------------------------------------------------------------------------
# 1. VILLAGER TRADE TABLES (+10: 8 professions + 2 rare traveling specialists)
# ---------------------------------------------------------------------------

static func get_trade_tables() -> Array:
	return [
		{
			"id": "w2_trade_farmer_bogharvest",
			"profession": "farmer",
			"is_rare_specialist": false,
			"title": "Ashenmire Bog-Harvest Peddler",
			"tax_profile": "canonical_gov",
			"tax_rates": TAX_RATES.duplicate(),
			"burn_on_trade": false,
			"has_boss": false,
			"tiers": [
				{"tier": 1, "input_item": "coin_copper", "input_qty": 12, "output_item": "mire_oat_bundle", "output_qty": 4, "max_uses": 12, "rep_gain": 1},
				{"tier": 2, "input_item": "peat_turnip", "input_qty": 6, "output_item": "coin_copper", "output_qty": 18, "max_uses": 10, "rep_gain": 1},
				{"tier": 3, "input_item": "coin_copper", "input_qty": 34, "output_item": "salted_fennel_loaf", "output_qty": 3, "max_uses": 8, "rep_gain": 2},
			],
		},
		{
			"id": "w2_trade_blacksmith_slagforge",
			"profession": "blacksmith",
			"is_rare_specialist": false,
			"title": "Cinderkiln Slag-Iron Smith",
			"tax_profile": "canonical_gov",
			"tax_rates": TAX_RATES.duplicate(),
			"burn_on_trade": false,
			"has_boss": false,
			"tiers": [
				{"tier": 1, "input_item": "coin_copper", "input_qty": 40, "output_item": "riveted_nail_pack", "output_qty": 8, "max_uses": 10, "rep_gain": 1},
				{"tier": 2, "input_item": "raw_bog_iron", "input_qty": 5, "output_item": "coin_copper", "output_qty": 55, "max_uses": 8, "rep_gain": 2},
				{"tier": 3, "input_item": "coin_copper", "input_qty": 120, "output_item": "tempered_mattock_head", "output_qty": 1, "max_uses": 4, "rep_gain": 3},
			],
		},
		{
			"id": "w2_trade_fletcher_marshyew",
			"profession": "fletcher",
			"is_rare_specialist": false,
			"title": "Thornfell Marsh-Yew Fletcher",
			"tax_profile": "canonical_gov",
			"tax_rates": TAX_RATES.duplicate(),
			"burn_on_trade": false,
			"has_boss": false,
			"tiers": [
				{"tier": 1, "input_item": "coin_copper", "input_qty": 22, "output_item": "ash_shaft_bundle", "output_qty": 6, "max_uses": 12, "rep_gain": 1},
				{"tier": 2, "input_item": "crow_vane_feather", "input_qty": 8, "output_item": "coin_copper", "output_qty": 30, "max_uses": 10, "rep_gain": 1},
				{"tier": 3, "input_item": "coin_copper", "input_qty": 85, "output_item": "bodkin_bolt_quiver", "output_qty": 1, "max_uses": 5, "rep_gain": 2},
			],
		},
		{
			"id": "w2_trade_mason_quarrywright",
			"profession": "mason",
			"is_rare_specialist": false,
			"title": "Barrowgate Dressed-Stone Mason",
			"tax_profile": "canonical_gov",
			"tax_rates": TAX_RATES.duplicate(),
			"burn_on_trade": false,
			"has_boss": false,
			"tiers": [
				{"tier": 1, "input_item": "coin_copper", "input_qty": 18, "output_item": "dressed_shale_block", "output_qty": 8, "max_uses": 16, "rep_gain": 1},
				{"tier": 2, "input_item": "crushed_limestone", "input_qty": 10, "output_item": "coin_copper", "output_qty": 28, "max_uses": 12, "rep_gain": 1},
				{"tier": 3, "input_item": "coin_copper", "input_qty": 64, "output_item": "waterproof_lime_mortar", "output_qty": 4, "max_uses": 8, "rep_gain": 2},
			],
		},
		{
			"id": "w2_trade_cartographer_tidal",
			"profession": "cartographer",
			"is_rare_specialist": false,
			"title": "Saltwake Sounding Cartographer",
			"tax_profile": "canonical_gov",
			"tax_rates": TAX_RATES.duplicate(),
			"burn_on_trade": false,
			"has_boss": false,
			"tiers": [
				{"tier": 1, "input_item": "coin_copper", "input_qty": 36, "output_item": "vellum_grid_sheet", "output_qty": 2, "max_uses": 10, "rep_gain": 1},
				{"tier": 2, "input_item": "iron_gall_ink", "input_qty": 3, "output_item": "coin_copper", "output_qty": 42, "max_uses": 8, "rep_gain": 1},
				{"tier": 3, "input_item": "coin_copper", "input_qty": 110, "output_item": "chart_cairn_pass", "output_qty": 1, "max_uses": 3, "rep_gain": 3},
			],
		},
		{
			"id": "w2_trade_cleric_saltshrine",
			"profession": "cleric",
			"is_rare_specialist": false,
			"title": "Hollowbrook Vigil Cleric",
			"tax_profile": "canonical_gov",
			"tax_rates": TAX_RATES.duplicate(),
			"burn_on_trade": false,
			"has_boss": false,
			"tiers": [
				{"tier": 1, "input_item": "coin_copper", "input_qty": 28, "output_item": "tallow_vigil_candle", "output_qty": 4, "max_uses": 12, "rep_gain": 1},
				{"tier": 2, "input_item": "beeswax_cake", "input_qty": 4, "output_item": "coin_copper", "output_qty": 36, "max_uses": 10, "rep_gain": 1},
				{"tier": 3, "input_item": "coin_copper", "input_qty": 95, "output_item": "salt_blessed_incense", "output_qty": 2, "max_uses": 6, "rep_gain": 2},
			],
		},
		{
			"id": "w2_trade_leatherworker_tanner",
			"profession": "leatherworker",
			"is_rare_specialist": false,
			"title": "Grimshear Hide-Curtain Tanner",
			"tax_profile": "canonical_gov",
			"tax_rates": TAX_RATES.duplicate(),
			"burn_on_trade": false,
			"has_boss": false,
			"tiers": [
				{"tier": 1, "input_item": "coin_copper", "input_qty": 26, "output_item": "oiled_strap_coil", "output_qty": 4, "max_uses": 12, "rep_gain": 1},
				{"tier": 2, "input_item": "cured_boar_hide", "input_qty": 3, "output_item": "coin_copper", "output_qty": 44, "max_uses": 8, "rep_gain": 2},
				{"tier": 3, "input_item": "coin_copper", "input_qty": 105, "output_item": "waxed_courier_satchel", "output_qty": 1, "max_uses": 4, "rep_gain": 2},
			],
		},
		{
			"id": "w2_trade_librarian_ledger",
			"profession": "librarian",
			"is_rare_specialist": false,
			"title": "Coldspire Ledger Archivist",
			"tax_profile": "canonical_gov",
			"tax_rates": TAX_RATES.duplicate(),
			"burn_on_trade": false,
			"has_boss": false,
			"tiers": [
				{"tier": 1, "input_item": "coin_copper", "input_qty": 32, "output_item": "rag_folio_quire", "output_qty": 3, "max_uses": 10, "rep_gain": 1},
				{"tier": 2, "input_item": "sealed_survey_note", "input_qty": 2, "output_item": "coin_copper", "output_qty": 50, "max_uses": 6, "rep_gain": 2},
				{"tier": 3, "input_item": "coin_copper", "input_qty": 140, "output_item": "primer_runic_index", "output_qty": 1, "max_uses": 3, "rep_gain": 3},
			],
		},
		{
			"id": "w2_trade_rare_herbalist",
			"profession": "herbalist",
			"is_rare_specialist": true,
			"title": "Traveling Mire-Herbalist Caravan",
			"tax_profile": "canonical_gov",
			"tax_rates": TAX_RATES.duplicate(),
			"burn_on_trade": false,
			"has_boss": false,
			"tiers": [
				{"tier": 1, "input_item": "coin_copper", "input_qty": 45, "output_item": "dried_bitter_moss", "output_qty": 3, "max_uses": 6, "rep_gain": 2},
				{"tier": 2, "input_item": "pale_nightcap_stem", "input_qty": 4, "output_item": "coin_copper", "output_qty": 72, "max_uses": 5, "rep_gain": 2},
				{"tier": 3, "input_item": "coin_copper", "input_qty": 160, "output_item": "poultice_ashroot_salve", "output_qty": 1, "max_uses": 3, "rep_gain": 3},
			],
		},
		{
			"id": "w2_trade_rare_relic_appraiser",
			"profession": "relic_appraiser",
			"is_rare_specialist": true,
			"title": "Wandering Relic Appraiser",
			"tax_profile": "canonical_gov",
			"tax_rates": TAX_RATES.duplicate(),
			"burn_on_trade": false,
			"has_boss": false,
			"tiers": [
				{"tier": 1, "input_item": "coin_copper", "input_qty": 60, "output_item": "brass_touchstone_kit", "output_qty": 1, "max_uses": 4, "rep_gain": 2},
				{"tier": 2, "input_item": "tarnished_signet_shard", "input_qty": 2, "output_item": "coin_copper", "output_qty": 95, "max_uses": 4, "rep_gain": 2},
				{"tier": 3, "input_item": "coin_copper", "input_qty": 210, "output_item": "authenticated_survey_seal", "output_qty": 1, "max_uses": 2, "rep_gain": 4},
			],
		},
	]


# ---------------------------------------------------------------------------
# 2. STRUCTURE TEMPLATES (+8, structure_pack_2.gd schema, all has_boss: false)
# ---------------------------------------------------------------------------

static func get_structure_templates() -> Array:
	return [
		{
			"id": "w2_struct_marsh_causeway",
			"slug": "marsh_causeway",
			"display_name": "Ashenmire Marsh Causeway",
			"biome_tags": ["ashenmire", "fen", "wetland"],
			"footprint": {"x": 24, "y": 5, "z": 6},
			"rarity_weight": 18,
			"has_boss": false,
			"boss_room": false,
			"palette": ["rotten_pilings", "bog_oak_plank", "mossy_shale", "tallow_lantern"],
			"loot_tables": ["w2_loot_marsh_bundle"],
			"notes": "Raised timber trestle spanning shallow peat water with marker braziers.",
		},
		{
			"id": "w2_struct_timber_mill",
			"slug": "timber_mill",
			"display_name": "Thornfell Timber Mill",
			"biome_tags": ["thornfell", "pine_reach", "riverbank"],
			"footprint": {"x": 16, "y": 11, "z": 12},
			"rarity_weight": 14,
			"has_boss": false,
			"boss_room": false,
			"palette": ["hewed_pine_beam", "wet_shingle", "iron_flume_plate", "stacked_cordwood"],
			"loot_tables": ["w2_loot_mill_supplies"],
			"notes": "Water-driven saw frame and covered drying shed beside fast creeks.",
		},
		{
			"id": "w2_struct_coast_lighthouse",
			"slug": "coast_lighthouse",
			"display_name": "Saltwake Coast Lighthouse",
			"biome_tags": ["saltwake", "sea_cliff", "shingle_coast"],
			"footprint": {"x": 11, "y": 22, "z": 11},
			"rarity_weight": 9,
			"has_boss": false,
			"boss_room": false,
			"palette": ["salt_bleached_granite", "slate_cap", "brass_mirror_frame", "storm_oil_lamp"],
			"loot_tables": ["w2_loot_lighthouse_charts"],
			"notes": "Tapered masonry beacon with spiral stairs and oil locker on cliff headlands.",
		},
		{
			"id": "w2_struct_frost_cairn",
			"slug": "frost_cairn",
			"display_name": "Coldspire Frost Cairn",
			"biome_tags": ["coldspire", "tundra", "high_pass"],
			"footprint": {"x": 9, "y": 8, "z": 9},
			"rarity_weight": 20,
			"has_boss": false,
			"boss_room": false,
			"palette": ["rime_basalt", "packed_scree", "carved_waystone", "frozen_ash"],
			"loot_tables": ["w2_loot_cairn_offering"],
			"notes": "Stacked basalt waymarker sheltering travellers from ridge whiteouts.",
		},
		{
			"id": "w2_struct_highland_watch",
			"slug": "highland_watch",
			"display_name": "Grimshear Highland Watch",
			"biome_tags": ["grimshear", "moor", "ridge"],
			"footprint": {"x": 13, "y": 15, "z": 13},
			"rarity_weight": 11,
			"has_boss": false,
			"boss_room": false,
			"palette": ["dry_stone_wall", "charred_timber", "signal_pan", "iron_grate"],
			"loot_tables": ["w2_loot_watch_stores"],
			"notes": "Abandoned border signal tower overlooking windswept stone passes.",
		},
		{
			"id": "w2_struct_ash_kiln",
			"slug": "ash_kiln",
			"display_name": "Cinderkiln Ash Kiln",
			"biome_tags": ["cinderkiln", "ash_waste", "scree_basin"],
			"footprint": {"x": 14, "y": 9, "z": 14},
			"rarity_weight": 15,
			"has_boss": false,
			"boss_room": false,
			"palette": ["fired_brick", "soot_slag", "charcoal_bed", "clay_flue"],
			"loot_tables": ["w2_loot_kiln_slag"],
			"notes": "Domed charcoal and lime kiln built from vitrified brick and slag rings.",
		},
		{
			"id": "w2_struct_deep_cistern",
			"slug": "deep_cistern",
			"display_name": "Hollowbrook Deep Cistern",
			"biome_tags": ["hollowbrook", "subterranean", "karst"],
			"footprint": {"x": 18, "y": 10, "z": 18},
			"rarity_weight": 10,
			"has_boss": false,
			"boss_room": false,
			"palette": ["damp_limestone", "vaulted_arch_stone", "still_water_basin", "copper_siphon"],
			"loot_tables": ["w2_loot_cistern_relics"],
			"notes": "Sunken stone reservoir lined with vaulted arches and dry maintenance ledges.",
		},
		{
			"id": "w2_struct_old_granary_vault",
			"slug": "old_granary_vault",
			"display_name": "Barrowgate Old Granary Vault",
			"biome_tags": ["barrowgate", "steppe", "ruined_hamlet"],
			"footprint": {"x": 15, "y": 9, "z": 19},
			"rarity_weight": 12,
			"has_boss": false,
			"boss_room": false,
			"palette": ["dressed_shale_block", "banded_oak_door", "lead_flashing", "clay_amphora"],
			"loot_tables": ["w2_loot_granary_cache"],
			"notes": "Thick-walled grain storehouse converted to dry cellar bays and sealed bins.",
		},
	]


# ---------------------------------------------------------------------------
# 3. BRANCHING NPC DIALOGUE TREES (+4, npc_dialogue.gd schema)
#    "access, never power" rep, §24.2 bridge_excluded: true, §73 quest hooks
# ---------------------------------------------------------------------------

static func get_dialogue_trees() -> Array:
	return [
		{
			"id": "w2_dlg_traveling_herbalist",
			"npc_role": "traveling_herbalist",
			"npc_name": "Maren of the Mire",
			"rep_policy": "access_never_power",
			"rep_access_only": true,
			"bridge_excluded": true,
			"has_boss": false,
			"root_node": "n_greet",
			"nodes": {
				"n_greet": {
					"text": "Keep your boots out of the brine-trough, traveler. Mire-moss bruises if you stamp near it.",
					"bridge_excluded": true,
					"choices": [
						{"label": "Ask about healing marsh herbs", "next": "n_herbs", "rep_req": 0},
						{"label": "Ask what she needs from the causeway", "next": "n_quest", "rep_req": 0, "quest_hook": "w2_quest_bog_samples"},
						{"label": "Open specialist apothecary ledger", "next": "n_trade", "rep_req": 10, "unlock_access": "w2_trade_rare_herbalist"},
					],
				},
				"n_herbs": {
					"text": "Bitter moss slows fever; ashroot dries a weeping scrape. Neither makes a weak blade strike harder, mind you.",
					"bridge_excluded": true,
					"choices": [
						{"label": "Return to greeting", "next": "n_greet", "rep_req": 0},
					],
				},
				"n_quest": {
					"text": "Bring four pale nightcap stems off the Ashenmire Marsh Causeway and I will log your name with the caravan stewards.",
					"bridge_excluded": true,
					"quest_hook": "w2_quest_bog_samples",
					"choices": [
						{"label": "Accept the errand", "next": "n_end", "rep_req": 0, "grant_quest": "w2_quest_bog_samples"},
						{"label": "Decline for now", "next": "n_end", "rep_req": 0},
					],
				},
				"n_trade": {
					"text": "Good — the stewards trust your tally. Take a look at the waxed jars.",
					"bridge_excluded": true,
					"open_trade": "w2_trade_rare_herbalist",
					"choices": [],
				},
				"n_end": {
					"text": "Walk dry roads while you still have them.",
					"bridge_excluded": true,
					"choices": [],
				},
			},
		},
		{
			"id": "w2_dlg_road_warden",
			"npc_role": "road_warden",
			"npc_name": "Halric Dun",
			"rep_policy": "access_never_power",
			"rep_access_only": true,
			"bridge_excluded": true,
			"has_boss": false,
			"root_node": "n_greet",
			"nodes": {
				"n_greet": {
					"text": "Fog is rolling off Grimshear ridge. Check your lantern oil before passing the stone markers.",
					"bridge_excluded": true,
					"choices": [
						{"label": "Ask about highland signal towers", "next": "n_watch", "rep_req": 0},
						{"label": "Offer to inspect the Highland Watch", "next": "n_quest", "rep_req": 0, "quest_hook": "w2_quest_watch_signal"},
						{"label": "Request road-warden ledger access", "next": "n_gate", "rep_req": 15, "unlock_access": "highland_pass_roster"},
					],
				},
				"n_watch": {
					"text": "No war-horns today, just rusted iron pans and damp kindling. Someone needs to verify the beacons still catch spark.",
					"bridge_excluded": true,
					"choices": [
						{"label": "Return to greeting", "next": "n_greet", "rep_req": 0},
					],
				},
				"n_quest": {
					"text": "Climb to the Grimshear Highland Watch and relight the dry signal pan so Saltwake confirms sightline.",
					"bridge_excluded": true,
					"quest_hook": "w2_quest_watch_signal",
					"choices": [
						{"label": "Take the flint tally", "next": "n_end", "rep_req": 0, "grant_quest": "w2_quest_watch_signal"},
						{"label": "Not today", "next": "n_end", "rep_req": 0},
					],
				},
				"n_gate": {
					"text": "Your name is clear on the bridge roster. Read the patrol notes freely — they won't grant you sharper steel, only fair warning.",
					"bridge_excluded": true,
					"choices": [],
				},
				"n_end": {
					"text": "Keep to the pale stones.",
					"bridge_excluded": true,
					"choices": [],
				},
			},
		},
		{
			"id": "w2_dlg_stone_mason",
			"npc_role": "stone_mason",
			"npc_name": "Bramm Quarryhand",
			"rep_policy": "access_never_power",
			"rep_access_only": true,
			"bridge_excluded": true,
			"has_boss": false,
			"root_node": "n_greet",
			"nodes": {
				"n_greet": {
					"text": "Mind the lime dust. Bad mortar lets frost pry an arch apart in two winters.",
					"bridge_excluded": true,
					"choices": [
						{"label": "Ask about waterproof cistern mortar", "next": "n_mortar", "rep_req": 0},
						{"label": "Ask if the cistern needs masonry work", "next": "n_quest", "rep_req": 0, "quest_hook": "w2_quest_cistern_seal"},
						{"label": "Browse guild masonry trade sheet", "next": "n_trade", "rep_req": 5, "unlock_access": "w2_trade_mason_quarrywright"},
					],
				},
				"n_mortar": {
					"text": "Crushed shale, kiln ash, and patience. Good work keeps water clean; it buys you no favor with fate.",
					"bridge_excluded": true,
					"choices": [
						{"label": "Return to greeting", "next": "n_greet", "rep_req": 0},
					],
				},
				"n_quest": {
					"text": "Patch the cracked siphon ledge in Hollowbrook Deep Cistern and mark the level gauge.",
					"bridge_excluded": true,
					"quest_hook": "w2_quest_cistern_seal",
					"choices": [
						{"label": "Accept masonry contract", "next": "n_end", "rep_req": 0, "grant_quest": "w2_quest_cistern_seal"},
						{"label": "Leave it for now", "next": "n_end", "rep_req": 0},
					],
				},
				"n_trade": {
					"text": "Ledger is open. Fair weight, fair count, no burnt silver.",
					"bridge_excluded": true,
					"open_trade": "w2_trade_mason_quarrywright",
					"choices": [],
				},
				"n_end": {
					"text": "Square your corners.",
					"bridge_excluded": true,
					"choices": [],
				},
			},
		},
		{
			"id": "w2_dlg_archive_clerk",
			"npc_role": "archive_clerk",
			"npc_name": "Sister Orin",
			"rep_policy": "access_never_power",
			"rep_access_only": true,
			"bridge_excluded": true,
			"has_boss": false,
			"root_node": "n_greet",
			"nodes": {
				"n_greet": {
					"text": "Quiet boots on the slate floor. Dampness is worse than thieves in an old granary vault.",
					"bridge_excluded": true,
					"choices": [
						{"label": "Ask about the granary vault inventory", "next": "n_vault", "rep_req": 0},
						{"label": "Offer to catalog sealed survey notes", "next": "n_quest", "rep_req": 0, "quest_hook": "w2_quest_granary_ledger"},
						{"label": "Request reading-desk access", "next": "n_trade", "rep_req": 12, "unlock_access": "w2_trade_librarian_ledger"},
					],
				},
				"n_vault": {
					"text": "Half of Barrowgate's harvest tallies sit behind lead-flashed doors. Counting grain won't make you stronger — just harder to fool.",
					"bridge_excluded": true,
					"choices": [
						{"label": "Return to greeting", "next": "n_greet", "rep_req": 0},
					],
				},
				"n_quest": {
					"text": "Verify three amphora seal marks inside the Old Granary Vault and copy the intact dates onto this slate.",
					"bridge_excluded": true,
					"quest_hook": "w2_quest_granary_ledger",
					"choices": [
						{"label": "Take the blank tally slate", "next": "n_end", "rep_req": 0, "grant_quest": "w2_quest_granary_ledger"},
						{"label": "Maybe later", "next": "n_end", "rep_req": 0},
					],
				},
				"n_trade": {
					"text": "You have the steward's stamp. Take a stool by the cold lamp.",
					"bridge_excluded": true,
					"open_trade": "w2_trade_librarian_ledger",
					"choices": [],
				},
				"n_end": {
					"text": "Keep the wax seals unbroken.",
					"bridge_excluded": true,
					"choices": [],
				},
			},
		},
	]


# ---------------------------------------------------------------------------
# 4. SIDE QUESTS (+8, tutorial_quests.gd schema, acyclic prereqs, burn_on_claim: false)
# ---------------------------------------------------------------------------

static func get_side_quests() -> Array:
	return [
		{
			"id": "w2_quest_bog_samples",
			"title": "Nightcaps on the Causeway",
			"giver_role": "traveling_herbalist",
			"prereqs": [],
			"target_structure": "marsh_causeway",
			"objective_type": "gather",
			"objective_item": "pale_nightcap_stem",
			"objective_qty": 4,
			"has_boss": false,
			"rewards": {
				"coin_copper": 45,
				"rep_faction": "caravan_stewards",
				"rep_amount": 5,
				"items": [{"id": "dried_bitter_moss", "qty": 2}],
				"burn_on_claim": false,
			},
		},
		{
			"id": "w2_quest_mill_sluice",
			"title": "Clear the Thornfell Sluice",
			"giver_role": "farmer",
			"prereqs": [],
			"target_structure": "timber_mill",
			"objective_type": "repair",
			"objective_item": "iron_flume_plate",
			"objective_qty": 2,
			"has_boss": false,
			"rewards": {
				"coin_copper": 55,
				"rep_faction": "thornfell_guild",
				"rep_amount": 6,
				"items": [{"id": "hewed_pine_beam", "qty": 6}],
				"burn_on_claim": false,
			},
		},
		{
			"id": "w2_quest_lighthouse_oil",
			"title": "Wick and Storm-Oil",
			"giver_role": "cartographer",
			"prereqs": ["w2_quest_mill_sluice"],
			"target_structure": "coast_lighthouse",
			"objective_type": "deliver",
			"objective_item": "storm_oil_lamp",
			"objective_qty": 2,
			"has_boss": false,
			"rewards": {
				"coin_copper": 75,
				"rep_faction": "saltwake_harbor",
				"rep_amount": 8,
				"items": [{"id": "vellum_grid_sheet", "qty": 2}],
				"burn_on_claim": false,
			},
		},
		{
			"id": "w2_quest_cairn_markers",
			"title": "Stones Against the Whiteout",
			"giver_role": "road_warden",
			"prereqs": [],
			"target_structure": "frost_cairn",
			"objective_type": "inspect",
			"objective_item": "carved_waystone",
			"objective_qty": 3,
			"has_boss": false,
			"rewards": {
				"coin_copper": 60,
				"rep_faction": "road_wardens",
				"rep_amount": 6,
				"items": [{"id": "tallow_vigil_candle", "qty": 4}],
				"burn_on_claim": false,
			},
		},
		{
			"id": "w2_quest_watch_signal",
			"title": "Dry Kindling on Grimshear",
			"giver_role": "road_warden",
			"prereqs": ["w2_quest_cairn_markers"],
			"target_structure": "highland_watch",
			"objective_type": "activate",
			"objective_item": "signal_pan",
			"objective_qty": 1,
			"has_boss": false,
			"rewards": {
				"coin_copper": 80,
				"rep_faction": "road_wardens",
				"rep_amount": 8,
				"items": [{"id": "oiled_strap_coil", "qty": 3}],
				"burn_on_claim": false,
			},
		},
		{
			"id": "w2_quest_kiln_lining",
			"title": "Patch the Cinderkiln Flue",
			"giver_role": "blacksmith",
			"prereqs": [],
			"target_structure": "ash_kiln",
			"objective_type": "deliver",
			"objective_item": "fired_brick",
			"objective_qty": 6,
			"has_boss": false,
			"rewards": {
				"coin_copper": 65,
				"rep_faction": "cinderkiln_smiths",
				"rep_amount": 6,
				"items": [{"id": "riveted_nail_pack", "qty": 4}],
				"burn_on_claim": false,
			},
		},
		{
			"id": "w2_quest_cistern_seal",
			"title": "Lime Mortar for Hollowbrook",
			"giver_role": "stone_mason",
			"prereqs": ["w2_quest_kiln_lining"],
			"target_structure": "deep_cistern",
			"objective_type": "repair",
			"objective_item": "waterproof_lime_mortar",
			"objective_qty": 3,
			"has_boss": false,
			"rewards": {
				"coin_copper": 90,
				"rep_faction": "mason_guild",
				"rep_amount": 9,
				"items": [{"id": "dressed_shale_block", "qty": 8}],
				"burn_on_claim": false,
			},
		},
		{
			"id": "w2_quest_granary_ledger",
			"title": "Three Unbroken Seals",
			"giver_role": "archive_clerk",
			"prereqs": ["w2_quest_bog_samples"],
			"target_structure": "old_granary_vault",
			"objective_type": "catalog",
			"objective_item": "sealed_survey_note",
			"objective_qty": 3,
			"has_boss": false,
			"rewards": {
				"coin_copper": 85,
				"rep_faction": "coldspire_archive",
				"rep_amount": 10,
				"items": [{"id": "rag_folio_quire", "qty": 2}],
				"burn_on_claim": false,
			},
		},
	]


# ---------------------------------------------------------------------------
# 5. SORCERY SPELLS (+8, sorcery_spells.gd schema, 2 per school)
#    ember / ward / void / mending, acyclic prereqs, KBM Q / controller RB
# ---------------------------------------------------------------------------

static func get_sorcery_spells() -> Array:
	return [
		# EMBER (2)
		{
			"id": "w2_spell_ember_slag_wake",
			"school": "ember",
			"tier": 2,
			"display_name": "Slag Wake",
			"prereqs": [],
			"blight_cost": 6,
			"hollowing_cost": 2,
			"cooldown_s": 5.0,
			"input_kbm": "Q",
			"input_pad": "RB",
			"has_boss": false,
			"effect_summary": "Leaves a short trail of hot cinders that slows pursuing vermin and dries damp stone.",
		},
		{
			"id": "w2_spell_ember_kiln_breath",
			"school": "ember",
			"tier": 3,
			"display_name": "Kiln Breath",
			"prereqs": ["w2_spell_ember_slag_wake"],
			"blight_cost": 11,
			"hollowing_cost": 4,
			"cooldown_s": 9.0,
			"input_kbm": "Q",
			"input_pad": "RB",
			"has_boss": false,
			"effect_summary": "Projects a tight cone of dry furnace heat capable of thawing rime and igniting signal pans.",
		},
		# WARD (2)
		{
			"id": "w2_spell_ward_shale_skin",
			"school": "ward",
			"tier": 2,
			"display_name": "Shale Skin",
			"prereqs": [],
			"blight_cost": 5,
			"hollowing_cost": 3,
			"cooldown_s": 8.0,
			"input_kbm": "Q",
			"input_pad": "RB",
			"has_boss": false,
			"effect_summary": "Hardens outer garments with a brief brittle shell that blunts glancing rubble.",
		},
		{
			"id": "w2_spell_ward_threshold_line",
			"school": "ward",
			"tier": 3,
			"display_name": "Threshold Line",
			"prereqs": ["w2_spell_ward_shale_skin"],
			"blight_cost": 10,
			"hollowing_cost": 5,
			"cooldown_s": 14.0,
			"input_kbm": "Q",
			"input_pad": "RB",
			"has_boss": false,
			"effect_summary": "Traces a narrow salt-chalk arc across a doorway that pushes back minor stray shades.",
		},
		# VOID (2)
		{
			"id": "w2_spell_void_hush_step",
			"school": "void",
			"tier": 2,
			"display_name": "Hush Step",
			"prereqs": [],
			"blight_cost": 7,
			"hollowing_cost": 4,
			"cooldown_s": 7.0,
			"input_kbm": "Q",
			"input_pad": "RB",
			"has_boss": false,
			"effect_summary": "Mutes footfalls on gravel and plank walkways for six seconds of quiet passage.",
		},
		{
			"id": "w2_spell_void_dim_lantern",
			"school": "void",
			"tier": 3,
			"display_name": "Dim Lantern",
			"prereqs": ["w2_spell_void_hush_step"],
			"blight_cost": 12,
			"hollowing_cost": 6,
			"cooldown_s": 12.0,
			"input_kbm": "Q",
			"input_pad": "RB",
			"has_boss": false,
			"effect_summary": "Draws glare into a small pocket of shadow, reducing detection range along open ridges.",
		},
		# MENDING (2)
		{
			"id": "w2_spell_mending_knit_linen",
			"school": "mending",
			"tier": 2,
			"display_name": "Knit Linen",
			"prereqs": [],
			"blight_cost": 4,
			"hollowing_cost": 2,
			"cooldown_s": 6.5,
			"input_kbm": "Q",
			"input_pad": "RB",
			"has_boss": false,
			"effect_summary": "Stitches shallow cuts and stabilizes sprains without restoring lost hollowing.",
		},
		{
			"id": "w2_spell_mending_vigil_balm",
			"school": "mending",
			"tier": 3,
			"display_name": "Vigil Balm",
			"prereqs": ["w2_spell_mending_knit_linen"],
			"blight_cost": 8,
			"hollowing_cost": 3,
			"cooldown_s": 11.0,
			"input_kbm": "Q",
			"input_pad": "RB",
			"has_boss": false,
			"effect_summary": "Steadies breathing and purges mild mire-chill for the caster and adjacent allies.",
		},
	]


# ---------------------------------------------------------------------------
# 6. COUNTS, VALIDATION, IDEMPOTENT REWARDS, FEDERATION SYNC, SERIALIZATION
# ---------------------------------------------------------------------------

func get_volume_counts() -> Dictionary:
	return {
		"trade_tables": get_trade_tables().size(),
		"structures": get_structure_templates().size(),
		"dialogues": get_dialogue_trees().size(),
		"side_quests": get_side_quests().size(),
		"sorcery_spells": get_sorcery_spells().size(),
		"total_entries": (
			get_trade_tables().size()
			+ get_structure_templates().size()
			+ get_dialogue_trees().size()
			+ get_side_quests().size()
			+ get_sorcery_spells().size()
		),
		"director_default": DIRECTOR_DEFAULT_ENABLED,
		"max_applied_ids": MAX_APPLIED_IDS,
	}


func claim_quest_reward(quest_id: String) -> Dictionary:
	var quests := get_side_quests()
	var found: Dictionary = {}
	for q in quests:
		if String(q.get("id", "")) == quest_id:
			found = q
			break
	if found.is_empty():
		return {"ok": false, "reason": "unknown_quest", "quest_id": quest_id}
	if _claimed_quest_ids.has(quest_id):
		return {"ok": true, "idempotent_replay": true, "quest_id": quest_id, "reward": {}}
	var reward: Dictionary = found.get("rewards", {})
	if bool(reward.get("burn_on_claim", false)):
		return {"ok": false, "reason": "burn_forbidden", "quest_id": quest_id}
	_claimed_quest_ids[quest_id] = true
	return {"ok": true, "idempotent_replay": false, "quest_id": quest_id, "reward": reward.duplicate(true)}


static func _check_dag_acyclic(items: Array, label: String, errors: Array) -> void:
	var known := {}
	var adj := {}
	for it in items:
		var iid := String(it.get("id", ""))
		known[iid] = true
		adj[iid] = it.get("prereqs", [])
	# 0 = unvisited, 1 = visiting, 2 = done
	var state := {}
	for iid in known.keys():
		state[iid] = 0
	for iid in known.keys():
		if state[iid] == 0:
			var stack := [{"id": iid, "idx": 0}]
			state[iid] = 1
			while not stack.is_empty():
				var top = stack[stack.size() - 1]
				var cur_id := String(top["id"])
				var prereqs: Array = adj.get(cur_id, [])
				var idx: int = int(top["idx"])
				if idx < prereqs.size():
					top["idx"] = idx + 1
					var dep := String(prereqs[idx])
					if not known.has(dep):
						errors.append("%s:%s missing prereq %s" % [label, cur_id, dep])
					elif int(state.get(dep, 0)) == 1:
						errors.append("%s: cycle detected involving %s -> %s" % [label, cur_id, dep])
					elif int(state.get(dep, 0)) == 0:
						state[dep] = 1
						stack.append({"id": dep, "idx": 0})
				else:
					state[cur_id] = 2
					stack.pop_back()


func validate_all() -> Dictionary:
	var errors: Array = []
	var seen_ids := {}

	var trades := get_trade_tables()
	if trades.size() != 10:
		errors.append("expected 10 trade tables, got %d" % trades.size())
	var seen_prof := {}
	for t in trades:
		var tid := String(t.get("id", ""))
		if seen_ids.has(tid):
			errors.append("duplicate id: %s" % tid)
		seen_ids[tid] = true
		var prof := String(t.get("profession", ""))
		seen_prof[prof] = true
		if bool(t.get("burn_on_trade", false)):
			errors.append("trade %s burns coins" % tid)
		if bool(t.get("has_boss", false)):
			errors.append("trade %s has_boss must be false" % tid)
		var tr: Dictionary = t.get("tax_rates", {})
		if tr != TAX_RATES:
			errors.append("trade %s tax_rates not canonical gov table" % tid)
		if tax_bps_for("guild") != 0 or tax_bps_for("unknown_gov") != 0 or BURN_BPS != 0:
			errors.append("unknown gov tax / burn must be 0")
	for p in STANDARD_PROFESSIONS:
		if not seen_prof.has(p):
			errors.append("missing standard profession trade table: %s" % p)
	for p in RARE_PROFESSIONS:
		if not seen_prof.has(p):
			errors.append("missing rare specialist trade table: %s" % p)

	var structs := get_structure_templates()
	if structs.size() != 8:
		errors.append("expected 8 structures, got %d" % structs.size())
	var struct_slugs := {}
	for s in structs:
		var sid := String(s.get("id", ""))
		if seen_ids.has(sid):
			errors.append("duplicate id: %s" % sid)
		seen_ids[sid] = true
		struct_slugs[String(s.get("slug", ""))] = true
		if bool(s.get("has_boss", false)) or bool(s.get("boss_room", false)):
			errors.append("structure %s must have has_boss=false and boss_room=false" % sid)

	var dlgs := get_dialogue_trees()
	if dlgs.size() != 4:
		errors.append("expected 4 dialogues, got %d" % dlgs.size())
	for d in dlgs:
		var did := String(d.get("id", ""))
		if seen_ids.has(did):
			errors.append("duplicate id: %s" % did)
		seen_ids[did] = true
		if not bool(d.get("rep_access_only", false)):
			errors.append("dialogue %s must set rep_access_only=true" % did)
		if not bool(d.get("bridge_excluded", false)):
			errors.append("dialogue %s must set bridge_excluded=true (§24.2)" % did)
		if bool(d.get("has_boss", false)):
			errors.append("dialogue %s must set has_boss=false" % did)
		var nodes: Dictionary = d.get("nodes", {})
		if not nodes.has(String(d.get("root_node", ""))):
			errors.append("dialogue %s missing root_node" % did)
		for nk in nodes.keys():
			var node: Dictionary = nodes[nk]
			if not bool(node.get("bridge_excluded", false)):
				errors.append("dialogue %s node %s missing bridge_excluded=true" % [did, nk])

	var quests := get_side_quests()
	if quests.size() != 8:
		errors.append("expected 8 side quests, got %d" % quests.size())
	for q in quests:
		var qid := String(q.get("id", ""))
		if seen_ids.has(qid):
			errors.append("duplicate id: %s" % qid)
		seen_ids[qid] = true
		if bool(q.get("has_boss", false)):
			errors.append("quest %s must set has_boss=false" % qid)
		var reward: Dictionary = q.get("rewards", {})
		if bool(reward.get("burn_on_claim", false)):
			errors.append("quest %s must set burn_on_claim=false" % qid)
		var ts := String(q.get("target_structure", ""))
		if not struct_slugs.has(ts):
			errors.append("quest %s unknown target_structure %s" % [qid, ts])
	_check_dag_acyclic(quests, "quests", errors)

	var spells := get_sorcery_spells()
	if spells.size() != 8:
		errors.append("expected 8 sorcery spells, got %d" % spells.size())
	var school_counts := {}
	for sc in SORCERY_SCHOOLS:
		school_counts[sc] = 0
	for sp in spells:
		var spid := String(sp.get("id", ""))
		if seen_ids.has(spid):
			errors.append("duplicate id: %s" % spid)
		seen_ids[spid] = true
		var school := String(sp.get("school", ""))
		if not school_counts.has(school):
			errors.append("spell %s invalid school %s" % [spid, school])
		else:
			school_counts[school] = int(school_counts[school]) + 1
		if int(sp.get("blight_cost", 0)) <= 0 or int(sp.get("hollowing_cost", 0)) <= 0:
			errors.append("spell %s must have positive blight_cost and hollowing_cost" % spid)
		if String(sp.get("input_kbm", "")) != "Q" or String(sp.get("input_pad", "")) != "RB":
			errors.append("spell %s must bind KBM Q / pad RB" % spid)
		if bool(sp.get("has_boss", false)):
			errors.append("spell %s must set has_boss=false" % spid)
	for sc in SORCERY_SCHOOLS:
		if int(school_counts[sc]) != 2:
			errors.append("school %s expected 2 spells, got %d" % [sc, int(school_counts[sc])])
	_check_dag_acyclic(spells, "spells", errors)

	if DIRECTOR_DEFAULT_ENABLED:
		errors.append("DIRECTOR_DEFAULT_ENABLED must be false")

	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"counts": get_volume_counts(),
	}


func export_volume_event(
	actor_npub: String,
	node_id: String,
	seq: int,
	ts: int,
	prev: String,
	idempotency_key: String
) -> Dictionary:
	var payload := {
		"seq": seq,
		"instance": PACK_ID,
		"ts": ts,
		"type": "content_volume_wave2",
		"prev": prev,
		"data": {
			"version": VERSION,
			"base_tag": BASE_TAG,
			"director_default": DIRECTOR_DEFAULT_ENABLED,
			"counts": get_volume_counts(),
		},
	}
	return {
		"id": idempotency_key,
		"kind": FED_KIND,
		"pubkey": actor_npub,
		"created_at": ts,
		"tags": [
			["d", PACK_ID],
			["t", FED_TOPIC],
			["node", node_id],
			["idempotency-key", idempotency_key],
			["actor-npub", actor_npub],
		],
		"content": JSON.stringify(payload),
	}


static func _lww_wins(candidate: Dictionary, current: Dictionary) -> bool:
	if int(candidate.get("seq", -1)) != int(current.get("seq", -1)):
		return int(candidate.get("seq", -1)) > int(current.get("seq", -1))
	if int(candidate.get("ts", -1)) != int(current.get("ts", -1)):
		return int(candidate.get("ts", -1)) > int(current.get("ts", -1))
	if String(candidate.get("node_id", "")) != String(current.get("node_id", "")):
		return String(candidate.get("node_id", "")) > String(current.get("node_id", ""))
	return String(candidate.get("id", "")) > String(current.get("id", ""))


func import_volume_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "reason": "invalid_kind"}
	var tags: Array = event.get("tags", [])
	var d_tag := ""
	var node_id := ""
	var idem_key := String(event.get("id", ""))
	for tg in tags:
		if tg is Array and tg.size() >= 2:
			var k := String(tg[0])
			var v := String(tg[1])
			if k == "d":
				d_tag = v
			elif k == "node":
				node_id = v
			elif k == "idempotency-key" and not v.is_empty():
				idem_key = v
	if d_tag != PACK_ID:
		return {"ok": false, "reason": "wrong_d_tag", "d_tag": d_tag}
	if idem_key.is_empty():
		return {"ok": false, "reason": "missing_idempotency_key"}
	if _applied_set.has(idem_key):
		return {"ok": true, "deduped": true, "id": idem_key}

	var parsed = JSON.parse_string(String(event.get("content", "")))
	if not (parsed is Dictionary):
		return {"ok": false, "reason": "invalid_json"}

	var candidate := {
		"seq": int(parsed.get("seq", -1)),
		"ts": int(parsed.get("ts", event.get("created_at", -1))),
		"node_id": node_id,
		"id": idem_key,
	}

	_applied_ids.append(idem_key)
	_applied_set[idem_key] = true
	if _applied_ids.size() > MAX_APPLIED_IDS:
		var evict := String(_applied_ids.pop_front())
		_applied_set.erase(evict)

	if _lww_wins(candidate, _last_lww):
		_last_lww = candidate
		_imported_overrides = parsed.get("data", {}).duplicate(true)
		return {"ok": true, "deduped": false, "applied": true, "id": idem_key}

	return {"ok": true, "deduped": false, "applied": false, "reason": "stale_lww", "id": idem_key}


func to_dict() -> Dictionary:
	return {
		"version": VERSION,
		"pack_id": PACK_ID,
		"counts": get_volume_counts(),
		"applied_ids": _applied_ids.duplicate(),
		"last_lww": _last_lww.duplicate(true),
		"imported_overrides": _imported_overrides.duplicate(true),
		"claimed_quest_ids": _claimed_quest_ids.duplicate(true),
	}


func from_dict(data: Dictionary) -> bool:
	if not (data is Dictionary):
		return false
	if String(data.get("pack_id", "")) != PACK_ID:
		return false
	_applied_ids.clear()
	_applied_set.clear()
	var ids: Array = data.get("applied_ids", [])
	for raw_id in ids:
		var s_id := String(raw_id)
		if not _applied_set.has(s_id):
			_applied_ids.append(s_id)
			_applied_set[s_id] = true
	while _applied_ids.size() > MAX_APPLIED_IDS:
		var evict := String(_applied_ids.pop_front())
		_applied_set.erase(evict)
	var lww = data.get("last_lww", {})
	if lww is Dictionary:
		_last_lww = lww.duplicate(true)
	var overrides = data.get("imported_overrides", {})
	if overrides is Dictionary:
		_imported_overrides = overrides.duplicate(true)
	var claimed = data.get("claimed_quest_ids", {})
	if claimed is Dictionary:
		_claimed_quest_ids = claimed.duplicate(true)
	return true


# ---------------------------------------------------------------------------
# 7. SELFTEST (Godot 4.8 class_name trap safe: load() + untyped vars)
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var results: Array = []
	var _script = load("res://scripts/content_volume_wave2.gd")
	var inst = _script.new()

	var val = inst.validate_all()
	results.append({
		"name": "validate_all_ok",
		"pass": bool(val.get("ok", false)),
		"detail": str(val.get("errors", [])),
	})

	var counts = inst.get_volume_counts()
	var counts_ok = (
		int(counts.get("trade_tables", 0)) == 10
		and int(counts.get("structures", 0)) == 8
		and int(counts.get("dialogues", 0)) == 4
		and int(counts.get("side_quests", 0)) == 8
		and int(counts.get("sorcery_spells", 0)) == 8
		and not bool(counts.get("director_default", true))
	)
	results.append({"name": "volume_counts_exact", "pass": counts_ok, "detail": str(counts)})

	var r1 = inst.claim_quest_reward("w2_quest_bog_samples")
	var r2 = inst.claim_quest_reward("w2_quest_bog_samples")
	results.append({
		"name": "quest_reward_idempotent",
		"pass": bool(r1.get("ok", false)) and not bool(r1.get("idempotent_replay", true)) and bool(r2.get("ok", false)) and bool(r2.get("idempotent_replay", false)),
		"detail": "first=%s second=%s" % [str(r1.get("idempotent_replay")), str(r2.get("idempotent_replay"))],
	})

	var ev1 = inst.export_volume_event("npub1test", "node-a", 1, 1700000001, "", "evt-w2-001")
	var imp1 = inst.import_volume_event(ev1)
	var imp2 = inst.import_volume_event(ev1)
	var ev_stale = inst.export_volume_event("npub1test", "node-a", 0, 1700000000, "", "evt-w2-000")
	var imp_stale = inst.import_volume_event(ev_stale)
	results.append({
		"name": "federation_export_import_dedupe_lww",
		"pass": (
			int(ev1.get("kind", -1)) == 30078
			and bool(imp1.get("applied", false))
			and bool(imp2.get("deduped", false))
			and not bool(imp_stale.get("applied", true))
		),
		"detail": "imp1=%s imp2=%s stale=%s" % [str(imp1), str(imp2), str(imp_stale)],
	})

	var snap = inst.to_dict()
	var inst2 = _script.new()
	var restored = inst2.from_dict(snap)
	results.append({
		"name": "roundtrip_to_from_dict",
		"pass": restored and inst2.to_dict().get("applied_ids", []).size() == 2,
		"detail": "restored=%s" % str(restored),
	})

	var failures: Array = []
	for r in results:
		if not bool(r.get("pass", r.get("ok", false))):
			failures.append("content_volume_wave2: " + str(r.get("name", "?")) + " " + str(r.get("detail", "")))
	return failures
