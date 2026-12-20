class_name ContentVolumePack
extends RefCounted

## Argutara Round 9, Lane 4 — Additive Content Volume Pack
##
## Pure additive data module matching existing schemas:
##   - structure_pack_2.gd (+10 structure templates)
##   - npc_dialogue.gd     (+6 branching NPC dialogue trees)
##   - tutorial_quests.gd  (+10 side quests)
##   - sorcery_spells.gd   (+12 Sorcery spells: 3 per school)
##
## Design invariants:
##   - Director default OFF (DIRECTOR_ENABLED_DEFAULT := false)
##   - Zero filesystem or save-path I/O
##   - Zero boss entities or boss rooms (explicit has_boss: false on every entry)
##   - Dialogue rule: "access, never power"; local barks bridge_excluded: true (sec 24.2)
##   - Godot 4.8 class_name trap safe: selftest() uses load() + untyped vars

const PACK_ID := "content_volume_pack"
const PACK_VERSION := "1.0.0"
const BASE_VERSION := "v0.23.18"
const DIRECTOR_ENABLED_DEFAULT := false

const FED_EVENT_KIND := 30078
const FED_DOMAIN_TAG := "argutara-content-volume"
const FED_NETWORK_TAG := "argutus-fed"
const MAX_APPLIED_IDS := 8192

const EXPECTED_STRUCTURE_COUNT := 10
const EXPECTED_DIALOGUE_COUNT := 6
const EXPECTED_QUEST_COUNT := 10
const EXPECTED_SPELL_COUNT := 12
const EXPECTED_TOTAL_COUNT := 38

const VALID_BIOMES := [
	"borderlands",
	"ash_plains",
	"emberdeep",
	"salt_flats",
	"moss_fen",
	"highland_quarry",
	"the_hollow",
	"coastal_marsh",
	"basalt_ridge",
	"ironwood",
]

const VALID_SPELL_SCHOOLS := [
	"ember",
	"ward",
	"void",
	"mending",
]

var _instance_id: String = ""
var _applied_ids: Array = []
var _applied_id_set: Dictionary = {}
var _last_event_order: Dictionary = {}
var _last_seq: int = 0
var _last_prev: String = ""
var _custom_overrides: Dictionary = {}


func _init(instance_id: String = "local") -> void:
	_instance_id = instance_id if not instance_id.is_empty() else "local"


static func get_structures() -> Array:
	return [
		{
			"id": "border_tollhouse",
			"name": "Border Tollhouse",
			"size_xyz": [14, 9, 12],
			"biomes": ["borderlands", "highland_quarry"],
			"connectors": ["road_north", "road_south", "gate_west"],
			"palette": ["cut_slate", "charred_oak", "embersteel_trim", "iron_grate"],
			"loot_table_id": "lt_cvp_tollhouse",
			"claim_radius": 18,
			"min_spacing": 96,
			"has_boss": false,
			"has_boss_room": false,
			"tags": ["civic", "roadside", "the_realm"],
			"description": "A squat slate customs post guarding a trade road of The Realm, staffed by weary collectors who distrust unsealed wagons.",
		},
		{
			"id": "salt_granary",
			"name": "Salt Granary",
			"size_xyz": [18, 11, 14],
			"biomes": ["salt_flats", "coastal_marsh"],
			"connectors": ["dock_east", "road_west"],
			"palette": ["bleached_lime", "tarred_pine", "brine_brick", "copper_band"],
			"loot_table_id": "lt_cvp_salt_granary",
			"claim_radius": 20,
			"min_spacing": 112,
			"has_boss": false,
			"has_boss_room": false,
			"tags": ["trade", "storage", "civic"],
			"description": "Vaulted lime-brick bins kept dry against salt fog, storing grain and curing brine for frontier caravans.",
		},
		{
			"id": "ruined_viaduct",
			"name": "Ruined Viaduct",
			"size_xyz": [28, 14, 8],
			"biomes": ["ash_plains", "basalt_ridge"],
			"connectors": ["span_east", "span_west", "arch_under"],
			"palette": ["weathered_basalt", "ash_mortar", "cracked_flint", "rust_iron"],
			"loot_table_id": "lt_cvp_viaduct",
			"claim_radius": 22,
			"min_spacing": 140,
			"has_boss": false,
			"has_boss_room": false,
			"tags": ["ruin", "crossing", "hazard"],
			"description": "Three jagged basalt arches spanning an ash gulch; Bone archer patrols sometimes nest on the broken parapet.",
		},
		{
			"id": "vigil_beacon",
			"name": "Vigil Beacon",
			"size_xyz": [9, 18, 9],
			"biomes": ["highland_quarry", "borderlands", "basalt_ridge"],
			"connectors": ["trail_south", "stair_base"],
			"palette": ["granite_ashlar", "embersteel_brazier", "dark_iron", "soot_stone"],
			"loot_table_id": "lt_cvp_vigil_beacon",
			"claim_radius": 16,
			"min_spacing": 128,
			"has_boss": false,
			"has_boss_room": false,
			"tags": ["watch", "signal", "the_realm"],
			"description": "A narrow signal tower fitted with a hooded Embersteel brazier that warns nearby settlements when The Hollow stirs.",
		},
		{
			"id": "ash_chapel",
			"name": "Ash Chapel",
			"size_xyz": [16, 13, 20],
			"biomes": ["ash_plains", "the_hollow", "ironwood"],
			"connectors": ["path_south", "cloister_east"],
			"palette": ["cinder_stone", "pale_ashwood", "runewire_inlay", "tarnished_brass"],
			"loot_table_id": "lt_cvp_ash_chapel",
			"claim_radius": 20,
			"min_spacing": 136,
			"has_boss": false,
			"has_boss_room": false,
			"tags": ["shrine", "sanctuary", "quiet"],
			"description": "A roofless nave sheltering a weathered Shrine of dominion where travelers leave a Grave-token to steady their minds against Hollowing.",
		},
		{
			"id": "mossy_wellhouse",
			"name": "Mossy Wellhouse",
			"size_xyz": [10, 8, 10],
			"biomes": ["moss_fen", "ironwood", "borderlands"],
			"connectors": ["path_north", "path_east"],
			"palette": ["moss_cobble", "damp_cedar", "slate_shingle", "verdigris_chain"],
			"loot_table_id": "lt_cvp_wellhouse",
			"claim_radius": 14,
			"min_spacing": 88,
			"has_boss": false,
			"has_boss_room": false,
			"tags": ["water", "waystop", "peaceful"],
			"description": "A low cedar pavilion over a deep spring fed by ironwood roots, kept clean by passing herbalists and scouts.",
		},
		{
			"id": "quarry_ramp",
			"name": "Quarry Ramp",
			"size_xyz": [22, 12, 14],
			"biomes": ["highland_quarry", "basalt_ridge"],
			"connectors": ["pit_bottom", "ridge_top", "cart_rail_west"],
			"palette": ["dressed_granite", "hemlock_beam", "quarry_shale", "forged_spike"],
			"loot_table_id": "lt_cvp_quarry_ramp",
			"claim_radius": 20,
			"min_spacing": 120,
			"has_boss": false,
			"has_boss_room": false,
			"tags": ["industry", "stone", "rail"],
			"description": "A stepped haulage incline framed with timber pulleys for lifting bridge stone out of deep granite cuts.",
		},
		{
			"id": "hollow_cellar",
			"name": "Hollow Cellar",
			"size_xyz": [15, 7, 15],
			"biomes": ["the_hollow", "moss_fen", "ash_plains"],
			"connectors": ["stair_hatch_north", "tunnel_east"],
			"palette": ["black_schist", "rotted_elm", "voidglass_shard", "damp_clay"],
			"loot_table_id": "lt_cvp_hollow_cellar",
			"claim_radius": 16,
			"min_spacing": 116,
			"has_boss": false,
			"has_boss_room": false,
			"tags": ["underground", "blight", "salvage"],
			"description": "A collapsed root-vault smelling of wet Blight; lone Husk drifters and the occasional Hollow-walker linger outside the iron hatch.",
		},
		{
			"id": "ember_foundry_wing",
			"name": "Ember Foundry Wing",
			"size_xyz": [20, 12, 16],
			"biomes": ["emberdeep", "basalt_ridge"],
			"connectors": ["slag_chute_east", "road_south", "flue_north"],
			"palette": ["firebrick", "embersteel_plate", "obsidian_slag", "soot_timber"],
			"loot_table_id": "lt_cvp_foundry_wing",
			"claim_radius": 22,
			"min_spacing": 144,
			"has_boss": false,
			"has_boss_room": false,
			"tags": ["forge", "emberdeep", "craft"],
			"description": "A side furnace bay vented toward Emberdeep fissures, built for tempering Embersteel ingots without cracking the molds.",
		},
		{
			"id": "sentinel_gate",
			"name": "Sentinel Gate",
			"size_xyz": [16, 15, 8],
			"biomes": ["borderlands", "emberdeep", "highland_quarry"],
			"connectors": ["road_north", "road_south", "wall_east", "wall_west"],
			"palette": ["dressed_basalt", "runewire_strip", "embersteel_portcullis", "slate_cap"],
			"loot_table_id": "lt_cvp_sentinel_gate",
			"claim_radius": 20,
			"min_spacing": 152,
			"has_boss": false,
			"has_boss_room": false,
			"tags": ["fortification", "gate", "the_realm"],
			"description": "A narrow stone arch threaded with dormant Runewire conduits that once counted every axle crossing into the inner marches.",
		},
	]


static func get_dialogues() -> Array:
	return [
		{
			"id": "dlg_blacksmith",
			"npc_role": "blacksmith",
			"display_name": "Master Orven",
			"home_structure_id": "ember_foundry_wing",
			"design_rule": "access, never power",
			"has_boss": false,
			"local_barks": [
				{"id": "bark_smith_1", "text": "Mind the slag trough—Embersteel cools uneven in a draft.", "bridge_excluded": true},
				{"id": "bark_smith_2", "text": "No free steel here, only access to a hot anvil when the bellows breathe.", "bridge_excluded": true},
			],
			"quest_hooks": ["q_embersteel_quench", "q_lantern_repair"],
			"root_node_id": "root",
			"nodes": {
				"root": {
					"text": "The wing furnace is holding steady. You need a quench bath, a bent lantern repaired, or just hearth warmth?",
					"choices": [
						{"label": "Ask about Embersteel quenching.", "rep_gate": 0, "next": "quench_info", "quest_hook_id": "q_embersteel_quench"},
						{"label": "Bring up the broken vigil lanterns.", "rep_gate": 0, "next": "lantern_info", "quest_hook_id": "q_lantern_repair"},
						{"label": "Request guild access to the side forge.", "rep_gate": 25, "next": "guild_access"},
						{"label": "Leave the foundry.", "rep_gate": 0, "next": "end"},
					],
				},
				"quench_info": {
					"text": "Salt water from the granary ruins the edge. Bring clean wellhouse spring water and three slag billets, and I will let you use the deep trough.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Step away.", "rep_gate": 0, "next": "end"},
					],
				},
				"lantern_info": {
					"text": "Runewire collars rust through on the highland line. Fetch scrap brass from a ruined viaduct and I can crimp fresh housings.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Step away.", "rep_gate": 0, "next": "end"},
					],
				},
				"guild_access": {
					"text": "Your standing is clear with the Realm smiths. The side bay key is yours—no stronger blades, just shorter waits at the coals.",
					"choices": [
						{"label": "Thank Orven and return.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"end": {
					"text": "Keep your gloves dry and your tongs straight.",
					"choices": [],
				},
			},
		},
		{
			"id": "dlg_shrine_keeper",
			"npc_role": "shrine_keeper",
			"display_name": "Sister Maren",
			"home_structure_id": "ash_chapel",
			"design_rule": "access, never power",
			"has_boss": false,
			"local_barks": [
				{"id": "bark_shrine_1", "text": "Set your Grave-token beside the ash bowl, not inside it.", "bridge_excluded": true},
				{"id": "bark_shrine_2", "text": "The Shrine of dominion asks for witness, never tribute.", "bridge_excluded": true},
			],
			"quest_hooks": ["q_blight_sample", "q_vigil_watch"],
			"root_node_id": "root",
			"nodes": {
				"root": {
					"text": "The wind carries grey dust off The Hollow tonight. What draws you under this open roof?",
					"choices": [
						{"label": "Ask about the Blight samples.", "rep_gate": 0, "next": "blight_info", "quest_hook_id": "q_blight_sample"},
						{"label": "Offer to share a vigil watch.", "rep_gate": 10, "next": "vigil_info", "quest_hook_id": "q_vigil_watch"},
						{"label": "Ask for passage to the cloister archive.", "rep_gate": 30, "next": "cloister_access"},
						{"label": "Bow and depart.", "rep_gate": 0, "next": "end"},
					],
				},
				"blight_info": {
					"text": "I need one sealed vial scraped from a hollow cellar beam so our scribes can chart how fast Hollowing creeps east.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Depart.", "rep_gate": 0, "next": "end"},
					],
				},
				"vigil_info": {
					"text": "Light the highland beacon before moonset and record whether any Hollow-walker shadows cross the ridge.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Depart.", "rep_gate": 0, "next": "end"},
					],
				},
				"cloister_access": {
					"text": "You have kept your word to the chapel. The cloister ledger shelf is open to you whenever you seek quiet study.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Depart.", "rep_gate": 0, "next": "end"},
					],
				},
				"end": {
					"text": "May your steps stay clear of the grey.",
					"choices": [],
				},
			},
		},
		{
			"id": "dlg_market_factor",
			"npc_role": "market_factor",
			"display_name": "Factor Haldrik",
			"home_structure_id": "salt_granary",
			"design_rule": "access, never power",
			"has_boss": false,
			"local_barks": [
				{"id": "bark_factor_1", "text": "Dry brine sells honest; wet sacks breed ledger arguments.", "bridge_excluded": true},
				{"id": "bark_factor_2", "text": "We weigh every crate twice before it leaves the granary yard.", "bridge_excluded": true},
			],
			"quest_hooks": ["q_supply_caravan", "q_salt_delivery"],
			"root_node_id": "root",
			"nodes": {
				"root": {
					"text": "Crates are stacked high and wagons are short on axles. Looking to move goods or inspect manifests?",
					"choices": [
						{"label": "Hear about the stalled supply caravan.", "rep_gate": 0, "next": "caravan_info", "quest_hook_id": "q_supply_caravan"},
						{"label": "Take the salt delivery docket.", "rep_gate": 0, "next": "salt_info", "quest_hook_id": "q_salt_delivery"},
						{"label": "Check bonded stall availability.", "rep_gate": 20, "next": "stall_access"},
						{"label": "Close the ledger.", "rep_gate": 0, "next": "end"},
					],
				},
				"caravan_info": {
					"text": "Two carts waited past dusk near the border tollhouse. Verify their seals and escort the tally back before the brine softens.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"salt_info": {
					"text": "Haul a sealed cask of curing salt to the sentinel gate stores and have the warden stamp the receipt.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"stall_access": {
					"text": "Good name, good credit. I can reserve a dry awning slot in the outer yard—same fair rates as every merchant.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"end": {
					"text": "Fair weights on the road ahead.",
					"choices": [],
				},
			},
		},
		{
			"id": "dlg_dock_warden",
			"npc_role": "dock_warden",
			"display_name": "Warden Sela",
			"home_structure_id": "border_tollhouse",
			"design_rule": "access, never power",
			"has_boss": false,
			"local_barks": [
				{"id": "bark_warden_1", "text": "Chain goes down at bell-eight, charter or no charter.", "bridge_excluded": true},
				{"id": "bark_warden_2", "text": "Fog hides flat-bottom skiffs better than any cloak.", "bridge_excluded": true},
			],
			"quest_hooks": ["q_civic_charter", "q_bridge_stone"],
			"root_node_id": "root",
			"nodes": {
				"root": {
					"text": "The marsh tide is pulling hard today. State your crossing business and keep the berth lane clear.",
					"choices": [
						{"label": "Discuss the civic charter renewal.", "rep_gate": 0, "next": "charter_info", "quest_hook_id": "q_civic_charter"},
						{"label": "Ask about the bridge stone shipment.", "rep_gate": 10, "next": "bridge_info", "quest_hook_id": "q_bridge_stone"},
						{"label": "Request lantern-pier docking hours.", "rep_gate": 25, "next": "pier_access"},
						{"label": "Step off the quay.", "rep_gate": 0, "next": "end"},
					],
				},
				"charter_info": {
					"text": "Three frontier posts must countersign the civic charter parchment before the tollhouse lifts winter surcharges.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"bridge_info": {
					"text": "The ruined viaduct needs fresh keystone blocks hauled from the quarry ramp before high water cuts the east ford.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"pier_access": {
					"text": "Your record is spotless. You may moor after curfew at the south lantern-pier—just douse open pitch torches near the hemp.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"end": {
					"text": "Watch the wet planks.",
					"choices": [],
				},
			},
		},
		{
			"id": "dlg_scribe",
			"npc_role": "scribe",
			"display_name": "Archivist Corin",
			"home_structure_id": "sentinel_gate",
			"design_rule": "access, never power",
			"has_boss": false,
			"local_barks": [
				{"id": "bark_scribe_1", "text": "Ink freezes faster than rumor on this gatehouse wall.", "bridge_excluded": true},
				{"id": "bark_scribe_2", "text": "Voidglass lenses crack if you polish them dry.", "bridge_excluded": true},
			],
			"quest_hooks": ["q_lost_ledger", "q_voidglass_lens"],
			"root_node_id": "root",
			"nodes": {
				"root": {
					"text": "Do not breathe on the damp folios. Are you returning a borrowed tally, or tracing an older road mark?",
					"choices": [
						{"label": "Ask about the lost ledger.", "rep_gate": 0, "next": "ledger_info", "quest_hook_id": "q_lost_ledger"},
						{"label": "Inquire about the Voidglass lens.", "rep_gate": 15, "next": "lens_info", "quest_hook_id": "q_voidglass_lens"},
						{"label": "Ask for reading desk privileges.", "rep_gate": 30, "next": "desk_access"},
						{"label": "Step out quietly.", "rep_gate": 0, "next": "end"},
					],
				},
				"ledger_info": {
					"text": "Last season's transit ledger vanished somewhere between the mossy wellhouse and the ruined viaduct. Recover it intact if the binding holds.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"lens_info": {
					"text": "Our survey scope lost its Voidglass prism. Bring a clear shard from the hollow cellar edge so the gate watch can calibrate the Runewire dial.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"desk_access": {
					"text": "The upper folio bench is open to you during daylight hours. You'll find road maps of The Realm—no secret arts, only accurate ink.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"end": {
					"text": "Leave the stool tucked under the rail.",
					"choices": [],
				},
			},
		},
		{
			"id": "dlg_frontier_scout",
			"npc_role": "frontier_scout",
			"display_name": "Scout Vael",
			"home_structure_id": "vigil_beacon",
			"design_rule": "access, never power",
			"has_boss": false,
			"local_barks": [
				{"id": "bark_scout_1", "text": "Listen for dry bone clicking against slate—Bone archer scouts move upwind.", "bridge_excluded": true},
				{"id": "bark_scout_2", "text": "Never sprint straight into fresh ash; Hollow-walker prints stay cold.", "bridge_excluded": true},
			],
			"quest_hooks": ["q_vigil_watch", "q_blight_sample"],
			"root_node_id": "root",
			"nodes": {
				"root": {
					"text": "Keep your hood low by the parapet. The border ridge looks calm, which usually means we missed a trail.",
					"choices": [
						{"label": "Compare notes on the vigil watch.", "rep_gate": 0, "next": "watch_info", "quest_hook_id": "q_vigil_watch"},
						{"label": "Ask where Blight seepage was last spotted.", "rep_gate": 0, "next": "seep_info", "quest_hook_id": "q_blight_sample"},
						{"label": "Request ridge-trail marker maps.", "rep_gate": 20, "next": "map_access"},
						{"label": "Head down the stairs.", "rep_gate": 0, "next": "end"},
					],
				},
				"watch_info": {
					"text": "Two flashes mean Husk stragglers; three slow flashes mean keep the beacon banked and alert the nearest tollhouse.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"seep_info": {
					"text": "The hollow cellar north of the moss fen showed fresh grey crust at dawn. Keep your sleeves bound tight if you climb down.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"map_access": {
					"text": "You've earned the cairn code. Use these carved markers to shortcut between the wellhouse and the sentinel gate.",
					"choices": [
						{"label": "Back.", "rep_gate": 0, "next": "root"},
						{"label": "Leave.", "rep_gate": 0, "next": "end"},
					],
				},
				"end": {
					"text": "Stay off the skyline after dusk.",
					"choices": [],
				},
			},
		},
	]


static func get_quests() -> Array:
	return [
		{
			"id": "q_civic_charter",
			"title": "Civic Charter",
			"summary": "Collect three post stamps to renew the border tollhouse winter charter across The Realm.",
			"giver_dialogue_id": "dlg_dock_warden",
			"structure_id": "border_tollhouse",
			"prerequisites": [],
			"steps": [
				{"action_id": "speak_npc", "target_id": "dlg_dock_warden", "count": 1, "label": "Take the unsigned charter from Warden Sela"},
				{"action_id": "visit_structure", "target_id": "salt_granary", "count": 1, "label": "Have Factor Haldrik stamp the granary seal"},
				{"action_id": "visit_structure", "target_id": "sentinel_gate", "count": 1, "label": "Log the countersignature at the Sentinel Gate"},
			],
			"rewards": [
				{"id": "rw_civic_charter_rep", "type": "reputation", "item_id": "rep_the_realm_civic", "amount": 20, "idempotent": true, "burn_on_claim": false},
				{"id": "rw_civic_charter_token", "type": "token", "item_id": "grave_token", "amount": 1, "idempotent": true, "burn_on_claim": false},
			],
			"has_boss": false,
			"has_boss_room": false,
		},
		{
			"id": "q_supply_caravan",
			"title": "Supply Caravan",
			"summary": "Verify two delayed brine wagons between the salt granary and the border tollhouse.",
			"giver_dialogue_id": "dlg_market_factor",
			"structure_id": "salt_granary",
			"prerequisites": [],
			"steps": [
				{"action_id": "inspect_object", "target_id": "caravan_manifest_seal", "count": 2, "label": "Check intact wax seals on both wagons"},
				{"action_id": "speak_npc", "target_id": "dlg_market_factor", "count": 1, "label": "Report wagon counts to Factor Haldrik"},
			],
			"rewards": [
				{"id": "rw_supply_caravan_coin", "type": "currency", "item_id": "realm_silver", "amount": 35, "idempotent": true, "burn_on_claim": false},
				{"id": "rw_supply_caravan_rep", "type": "reputation", "item_id": "rep_granary_guild", "amount": 15, "idempotent": true, "burn_on_claim": false},
			],
			"has_boss": false,
			"has_boss_room": false,
		},
		{
			"id": "q_lantern_repair",
			"title": "Lantern Repair",
			"summary": "Salvage brass fittings from the ruined viaduct to restore Runewire road lanterns.",
			"giver_dialogue_id": "dlg_blacksmith",
			"structure_id": "ruined_viaduct",
			"prerequisites": [],
			"steps": [
				{"action_id": "collect_item", "target_id": "tarnished_brass_collar", "count": 4, "label": "Recover brass collars along the viaduct arches"},
				{"action_id": "craft_item", "target_id": "runewire_lantern_housing", "count": 2, "label": "Crimp replacement housings at the foundry wing"},
			],
			"rewards": [
				{"id": "rw_lantern_repair_item", "type": "item", "item_id": "runewire_spool", "amount": 2, "idempotent": true, "burn_on_claim": false},
				{"id": "rw_lantern_repair_rep", "type": "reputation", "item_id": "rep_ember_smiths", "amount": 15, "idempotent": true, "burn_on_claim": false},
			],
			"has_boss": false,
			"has_boss_room": false,
		},
		{
			"id": "q_blight_sample",
			"title": "Blight Sample",
			"summary": "Seal a crust of Blight from a hollow cellar beam so Sister Maren can chart Hollowing spread.",
			"giver_dialogue_id": "dlg_shrine_keeper",
			"structure_id": "hollow_cellar",
			"prerequisites": [],
			"steps": [
				{"action_id": "collect_item", "target_id": "sealed_blight_vial", "count": 1, "label": "Scrape Blight crust inside the Hollow Cellar"},
				{"action_id": "speak_npc", "target_id": "dlg_shrine_keeper", "count": 1, "label": "Deliver the vial to Sister Maren at the Ash Chapel"},
			],
			"rewards": [
				{"id": "rw_blight_sample_rep", "type": "reputation", "item_id": "rep_ash_chapel", "amount": 20, "idempotent": true, "burn_on_claim": false},
				{"id": "rw_blight_sample_item", "type": "item", "item_id": "cinder_salve", "amount": 2, "idempotent": true, "burn_on_claim": false},
			],
			"has_boss": false,
			"has_boss_room": false,
		},
		{
			"id": "q_lost_ledger",
			"title": "Lost Ledger",
			"summary": "Locate last season's missing transit ledger between the mossy wellhouse and ruined viaduct.",
			"giver_dialogue_id": "dlg_scribe",
			"structure_id": "mossy_wellhouse",
			"prerequisites": ["q_civic_charter"],
			"steps": [
				{"action_id": "search_container", "target_id": "wellhouse_satchel", "count": 1, "label": "Search the damp satchel beneath the wellhouse bench"},
				{"action_id": "speak_npc", "target_id": "dlg_scribe", "count": 1, "label": "Return the ledger to Archivist Corin"},
			],
			"rewards": [
				{"id": "rw_lost_ledger_rep", "type": "reputation", "item_id": "rep_realm_archive", "amount": 25, "idempotent": true, "burn_on_claim": false},
				{"id": "rw_lost_ledger_item", "type": "item", "item_id": "realm_ink_vial", "amount": 3, "idempotent": true, "burn_on_claim": false},
			],
			"has_boss": false,
			"has_boss_room": false,
		},
		{
			"id": "q_embersteel_quench",
			"title": "Embersteel Quench",
			"summary": "Draw pure spring water from the mossy wellhouse to temper Embersteel billets cleanly.",
			"giver_dialogue_id": "dlg_blacksmith",
			"structure_id": "ember_foundry_wing",
			"prerequisites": ["q_lantern_repair"],
			"steps": [
				{"action_id": "collect_item", "target_id": "spring_water_flask", "count": 3, "label": "Fill flasks at the Mossy Wellhouse"},
				{"action_id": "deliver_item", "target_id": "embersteel_slag_billet", "count": 3, "label": "Place billets and water at the Ember Foundry Wing trough"},
			],
			"rewards": [
				{"id": "rw_embersteel_quench_item", "type": "item", "item_id": "embersteel_ingot", "amount": 2, "idempotent": true, "burn_on_claim": false},
				{"id": "rw_embersteel_quench_rep", "type": "reputation", "item_id": "rep_ember_smiths", "amount": 25, "idempotent": true, "burn_on_claim": false},
			],
			"has_boss": false,
			"has_boss_room": false,
		},
		{
			"id": "q_voidglass_lens",
			"title": "Voidglass Lens",
			"summary": "Recover a clear Voidglass shard to recalibrate the Sentinel Gate's Runewire dial.",
			"giver_dialogue_id": "dlg_scribe",
			"structure_id": "hollow_cellar",
			"prerequisites": ["q_blight_sample"],
			"steps": [
				{"action_id": "collect_item", "target_id": "clear_voidglass_shard", "count": 1, "label": "Gather an uncracked Voidglass shard from the Hollow Cellar"},
				{"action_id": "deliver_item", "target_id": "sentinel_dial_socket", "count": 1, "label": "Seat the lens inside the Sentinel Gate survey scope"},
			],
			"rewards": [
				{"id": "rw_voidglass_lens_item", "type": "item", "item_id": "voidglass_prism", "amount": 1, "idempotent": true, "burn_on_claim": false},
				{"id": "rw_voidglass_lens_rep", "type": "reputation", "item_id": "rep_realm_archive", "amount": 25, "idempotent": true, "burn_on_claim": false},
			],
			"has_boss": false,
			"has_boss_room": false,
		},
		{
			"id": "q_bridge_stone",
			"title": "Bridge Stone",
			"summary": "Mark and haul dressed granite keystones from the quarry ramp to shore up the ruined viaduct.",
			"giver_dialogue_id": "dlg_dock_warden",
			"structure_id": "quarry_ramp",
			"prerequisites": ["q_supply_caravan"],
			"steps": [
				{"action_id": "collect_item", "target_id": "dressed_keystone", "count": 2, "label": "Stage keystone blocks on the Quarry Ramp rail cart"},
				{"action_id": "deliver_item", "target_id": "viaduct_brace_slot", "count": 2, "label": "Drop both blocks at the Ruined Viaduct abutment"},
			],
			"rewards": [
				{"id": "rw_bridge_stone_coin", "type": "currency", "item_id": "realm_silver", "amount": 50, "idempotent": true, "burn_on_claim": false},
				{"id": "rw_bridge_stone_rep", "type": "reputation", "item_id": "rep_the_realm_civic", "amount": 20, "idempotent": true, "burn_on_claim": false},
			],
			"has_boss": false,
			"has_boss_room": false,
		},
		{
			"id": "q_vigil_watch",
			"title": "Vigil Watch",
			"summary": "Tend the highland vigil beacon through dusk and log any Husk or Bone archer sightings.",
			"giver_dialogue_id": "dlg_frontier_scout",
			"structure_id": "vigil_beacon",
			"prerequisites": ["q_blight_sample"],
			"steps": [
				{"action_id": "ignite_object", "target_id": "vigil_brazier", "count": 1, "label": "Light the Embersteel brazier atop the Vigil Beacon"},
				{"action_id": "inspect_object", "target_id": "ridge_signal_slate", "count": 1, "label": "Record dusk sightings on the scout slate"},
			],
			"rewards": [
				{"id": "rw_vigil_watch_rep", "type": "reputation", "item_id": "rep_frontier_scouts", "amount": 25, "idempotent": true, "burn_on_claim": false},
				{"id": "rw_vigil_watch_token", "type": "token", "item_id": "grave_token", "amount": 1, "idempotent": true, "burn_on_claim": false},
			],
			"has_boss": false,
			"has_boss_room": false,
		},
		{
			"id": "q_salt_delivery",
			"title": "Salt Delivery",
			"summary": "Carry a sealed curing-salt cask from the salt granary to the sentinel gate stores.",
			"giver_dialogue_id": "dlg_market_factor",
			"structure_id": "sentinel_gate",
			"prerequisites": ["q_supply_caravan"],
			"steps": [
				{"action_id": "collect_item", "target_id": "sealed_salt_cask", "count": 1, "label": "Pick up the stamped cask at the Salt Granary"},
				{"action_id": "deliver_item", "target_id": "sentinel_store_rack", "count": 1, "label": "Unpack the cask inside the Sentinel Gate storeroom"},
			],
			"rewards": [
				{"id": "rw_salt_delivery_coin", "type": "currency", "item_id": "realm_silver", "amount": 40, "idempotent": true, "burn_on_claim": false},
				{"id": "rw_salt_delivery_rep", "type": "reputation", "item_id": "rep_granary_guild", "amount": 20, "idempotent": true, "burn_on_claim": false},
			],
			"has_boss": false,
			"has_boss_room": false,
		},
	]


static func get_spells() -> Array:
	return [
		# --- Ember school (3) ---
		{
			"id": "sp_ember_spark_lattice",
			"name": "Spark Lattice",
			"school": "ember",
			"tier": 1,
			"prerequisites": [],
			"reagents": {"ember_dust": 2},
			"blight_cost": 0,
			"hollowing_cost": 1,
			"cooldown_sec": 6.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_ember_lattice_arc",
			"description": "Snaps a tight web of Emberdeep sparks across a short arc to light braziers or drive back a Husk.",
		},
		{
			"id": "sp_ember_slag_veil",
			"name": "Slag Veil",
			"school": "ember",
			"tier": 2,
			"prerequisites": ["sp_ember_spark_lattice"],
			"reagents": {"ember_dust": 3, "embersteel_filings": 1},
			"blight_cost": 1,
			"hollowing_cost": 2,
			"cooldown_sec": 12.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_ember_slag_shroud",
			"description": "Raises a drifting screen of hot ash that blunts Bone archer volleys for several breaths.",
		},
		{
			"id": "sp_ember_furnace_pulse",
			"name": "Furnace Pulse",
			"school": "ember",
			"tier": 3,
			"prerequisites": ["sp_ember_slag_veil"],
			"reagents": {"embersteel_filings": 2, "ash_salt": 2},
			"blight_cost": 2,
			"hollowing_cost": 3,
			"cooldown_sec": 20.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_ember_radial_pulse",
			"description": "Releases a controlled wave of dry kiln heat around the caster, clearing light frost and staggering nearby foes.",
		},
		# --- Ward school (3) ---
		{
			"id": "sp_ward_runewire_seal",
			"name": "Runewire Seal",
			"school": "ward",
			"tier": 1,
			"prerequisites": [],
			"reagents": {"runewire_scrap": 2},
			"blight_cost": 0,
			"hollowing_cost": 1,
			"cooldown_sec": 8.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_ward_wire_sigil",
			"description": "Threads a glowing Runewire glyph across a doorway or hatch, sounding a chime when crossed.",
		},
		{
			"id": "sp_ward_ash_aegis",
			"name": "Ash Aegis",
			"school": "ward",
			"tier": 2,
			"prerequisites": ["sp_ward_runewire_seal"],
			"reagents": {"runewire_scrap": 2, "grave_ash": 1},
			"blight_cost": 1,
			"hollowing_cost": 2,
			"cooldown_sec": 14.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_ward_ash_shell",
			"description": "Binds a brittle crust of consecrated ash around the shoulder to absorb a single glancing strike.",
		},
		{
			"id": "sp_ward_dominion_ring",
			"name": "Dominion Ring",
			"school": "ward",
			"tier": 3,
			"prerequisites": ["sp_ward_ash_aegis"],
			"reagents": {"grave_token": 1, "runewire_scrap": 3},
			"blight_cost": 2,
			"hollowing_cost": 3,
			"cooldown_sec": 24.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_ward_shrine_circle",
			"description": "Traces a temporary Shrine of dominion perimeter that slows Hollow-walker encroachment for a short stand.",
		},
		# --- Void school (3) ---
		{
			"id": "sp_void_voidglass_glint",
			"name": "Voidglass Glint",
			"school": "void",
			"tier": 1,
			"prerequisites": [],
			"reagents": {"voidglass_splinter": 1},
			"blight_cost": 1,
			"hollowing_cost": 1,
			"cooldown_sec": 7.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_void_glint_reveal",
			"description": "Refracts lantern light through a Voidglass splinter to outline hidden hatches and Blight seams.",
		},
		{
			"id": "sp_void_hollow_step",
			"name": "Hollow Step",
			"school": "void",
			"tier": 2,
			"prerequisites": ["sp_void_voidglass_glint"],
			"reagents": {"voidglass_splinter": 2, "grave_ash": 1},
			"blight_cost": 2,
			"hollowing_cost": 2,
			"cooldown_sec": 15.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_void_short_blink",
			"description": "Slips a few paces sideways through thin shadow drawn from The Hollow without disturbing loose gravel.",
		},
		{
			"id": "sp_void_null_siphon",
			"name": "Null Siphon",
			"school": "void",
			"tier": 3,
			"prerequisites": ["sp_void_hollow_step"],
			"reagents": {"voidglass_splinter": 3, "blight_resin": 1},
			"blight_cost": 3,
			"hollowing_cost": 4,
			"cooldown_sec": 26.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_void_dampen_field",
			"description": "Pulls ambient Blight static into a tiny flask, briefly silencing hostile Sorcery echoes nearby.",
		},
		# --- Mending school (3) ---
		{
			"id": "sp_mend_cinder_salve",
			"name": "Cinder Salve",
			"school": "mending",
			"tier": 1,
			"prerequisites": [],
			"reagents": {"moss_leaf": 2, "ash_salt": 1},
			"blight_cost": 0,
			"hollowing_cost": 1,
			"cooldown_sec": 9.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_mend_warm_poultice",
			"description": "Warms crushed fen moss into a clean poultice that slowly closes scrapes and chills.",
		},
		{
			"id": "sp_mend_vessel_anchor",
			"name": "Vessel Anchor",
			"school": "mending",
			"tier": 2,
			"prerequisites": ["sp_mend_cinder_salve"],
			"reagents": {"moss_leaf": 2, "grave_ash": 1},
			"blight_cost": 0,
			"hollowing_cost": 2,
			"cooldown_sec": 16.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_mend_steady_breath",
			"description": "Steadies breathing against encroaching Hollowing, restoring composure while standing near a beacon or well.",
		},
		{
			"id": "sp_mend_vigil_grace",
			"name": "Vigil Grace",
			"school": "mending",
			"tier": 3,
			"prerequisites": ["sp_mend_vessel_anchor", "sp_ward_runewire_seal"],
			"reagents": {"grave_token": 1, "moss_leaf": 3},
			"blight_cost": 1,
			"hollowing_cost": 3,
			"cooldown_sec": 28.0,
			"input_kbm": "Q",
			"input_controller": "RB",
			"has_boss": false,
			"effect_id": "fx_mend_lantern_restore",
			"description": "Shares a calm lantern glow among nearby allies, gently easing minor fatigue and fresh Blight dust.",
		},
	]


static func get_volume_counts() -> Dictionary:
	var structures: Array = get_structures()
	var dialogues: Array = get_dialogues()
	var quests: Array = get_quests()
	var spells: Array = get_spells()
	var school_counts = {}
	for sp in spells:
		var s: String = str(sp.get("school", ""))
		school_counts[s] = int(school_counts.get(s, 0)) + 1
	return {
		"structures": structures.size(),
		"dialogues": dialogues.size(),
		"quests": quests.size(),
		"spells": spells.size(),
		"total": structures.size() + dialogues.size() + quests.size() + spells.size(),
		"spells_by_school": school_counts,
		"director_enabled_default": DIRECTOR_ENABLED_DEFAULT,
	}


static func _dfs_has_cycle(node_id: String, graph: Dictionary, color: Dictionary) -> bool:
	var state: int = int(color.get(node_id, 0))
	if state == 1:
		return true
	if state == 2:
		return false
	color[node_id] = 1
	var deps: Array = graph.get(node_id, [])
	for dep in deps:
		var dep_id: String = str(dep)
		if graph.has(dep_id) and _dfs_has_cycle(dep_id, graph, color):
			return true
	color[node_id] = 2
	return false


static func validate_all() -> Dictionary:
	var errors: Array = []
	var structures: Array = get_structures()
	var dialogues: Array = get_dialogues()
	var quests: Array = get_quests()
	var spells: Array = get_spells()

	if structures.size() != EXPECTED_STRUCTURE_COUNT:
		errors.append("Expected %d structures, got %d" % [EXPECTED_STRUCTURE_COUNT, structures.size()])
	if dialogues.size() != EXPECTED_DIALOGUE_COUNT:
		errors.append("Expected %d dialogues, got %d" % [EXPECTED_DIALOGUE_COUNT, dialogues.size()])
	if quests.size() != EXPECTED_QUEST_COUNT:
		errors.append("Expected %d quests, got %d" % [EXPECTED_QUEST_COUNT, quests.size()])
	if spells.size() != EXPECTED_SPELL_COUNT:
		errors.append("Expected %d spells, got %d" % [EXPECTED_SPELL_COUNT, spells.size()])

	var all_ids: Dictionary = {}
	var structure_ids: Dictionary = {}
	var quest_ids: Dictionary = {}
	var dialogue_ids: Dictionary = {}
	var spell_ids: Dictionary = {}

	# 1. Validate structures
	for st in structures:
		var sid: String = str(st.get("id", ""))
		if sid.is_empty():
			errors.append("Structure missing id")
			continue
		if all_ids.has(sid):
			errors.append("Duplicate global id: %s" % sid)
		all_ids[sid] = "structure"
		structure_ids[sid] = true

		if st.get("has_boss", true) != false:
			errors.append("Structure %s must have has_boss == false" % sid)
		if st.get("has_boss_room", false) != false:
			errors.append("Structure %s must have has_boss_room == false" % sid)
		var size_xyz: Array = st.get("size_xyz", [])
		if size_xyz.size() != 3:
			errors.append("Structure %s size_xyz must have 3 elements" % sid)
		var biomes: Array = st.get("biomes", [])
		if biomes.is_empty():
			errors.append("Structure %s has no biomes" % sid)
		for b in biomes:
			if not VALID_BIOMES.has(str(b)):
				errors.append("Structure %s uses invalid biome: %s" % [sid, str(b)])
		if str(st.get("loot_table_id", "")).is_empty():
			errors.append("Structure %s missing loot_table_id" % sid)
		if int(st.get("claim_radius", 0)) <= 0:
			errors.append("Structure %s claim_radius must be > 0" % sid)
		if int(st.get("min_spacing", 0)) <= 0:
			errors.append("Structure %s min_spacing must be > 0" % sid)

	# Pre-collect quest IDs for dialogue hook verification
	for q in quests:
		var qid: String = str(q.get("id", ""))
		if not qid.is_empty():
			quest_ids[qid] = true

	# 2. Validate dialogues
	for dlg in dialogues:
		var did: String = str(dlg.get("id", ""))
		if did.is_empty():
			errors.append("Dialogue missing id")
			continue
		if all_ids.has(did):
			errors.append("Duplicate global id: %s" % did)
		all_ids[did] = "dialogue"
		dialogue_ids[did] = true

		if dlg.get("has_boss", true) != false:
			errors.append("Dialogue %s must have has_boss == false" % did)
		if str(dlg.get("design_rule", "")) != "access, never power":
			errors.append("Dialogue %s must declare design_rule 'access, never power'" % did)
		var home_id: String = str(dlg.get("home_structure_id", ""))
		if not structure_ids.has(home_id):
			errors.append("Dialogue %s references unknown home_structure_id: %s" % [did, home_id])
		for bark in dlg.get("local_barks", []):
			if bark.get("bridge_excluded", false) != true:
				errors.append("Dialogue %s bark %s must have bridge_excluded == true" % [did, str(bark.get("id", ""))])
		for hook_id in dlg.get("quest_hooks", []):
			if not quest_ids.has(str(hook_id)):
				errors.append("Dialogue %s quest_hook references unknown quest: %s" % [did, str(hook_id)])

		var nodes: Dictionary = dlg.get("nodes", {})
		var root_id: String = str(dlg.get("root_node_id", ""))
		if not nodes.has(root_id):
			errors.append("Dialogue %s missing root_node_id target: %s" % [did, root_id])
		for node_key in nodes.keys():
			var node_data: Dictionary = nodes[node_key]
			for choice in node_data.get("choices", []):
				var next_id: String = str(choice.get("next", ""))
				if not nodes.has(next_id):
					errors.append("Dialogue %s node %s has invalid choice target: %s" % [did, str(node_key), next_id])
				if choice.has("quest_hook_id"):
					var qh: String = str(choice.get("quest_hook_id", ""))
					if not quest_ids.has(qh):
						errors.append("Dialogue %s choice references unknown quest_hook_id: %s" % [did, qh])

	# 3. Validate quests
	var quest_graph: Dictionary = {}
	for q in quests:
		var qid: String = str(q.get("id", ""))
		if qid.is_empty():
			errors.append("Quest missing id")
			continue
		if all_ids.has(qid):
			errors.append("Duplicate global id: %s" % qid)
		all_ids[qid] = "quest"

		if q.get("has_boss", true) != false:
			errors.append("Quest %s must have has_boss == false" % qid)
		if q.get("has_boss_room", false) != false:
			errors.append("Quest %s must have has_boss_room == false" % qid)
		var giver: String = str(q.get("giver_dialogue_id", ""))
		if not dialogue_ids.has(giver):
			errors.append("Quest %s references unknown giver_dialogue_id: %s" % [qid, giver])
		var q_struct: String = str(q.get("structure_id", ""))
		if not structure_ids.has(q_struct):
			errors.append("Quest %s references unknown structure_id: %s" % [qid, q_struct])
		var prereqs: Array = q.get("prerequisites", [])
		quest_graph[qid] = prereqs
		for pq in prereqs:
			if not quest_ids.has(str(pq)):
				errors.append("Quest %s references unknown prerequisite: %s" % [qid, str(pq)])
		var steps: Array = q.get("steps", [])
		if steps.is_empty():
			errors.append("Quest %s has no steps" % qid)
		for rw in q.get("rewards", []):
			if rw.get("idempotent", false) != true:
				errors.append("Quest %s reward %s must be idempotent" % [qid, str(rw.get("id", ""))])
			if rw.get("burn_on_claim", true) != false:
				errors.append("Quest %s reward %s must have burn_on_claim == false" % [qid, str(rw.get("id", ""))])

	var q_color: Dictionary = {}
	for qid_key in quest_graph.keys():
		if _dfs_has_cycle(str(qid_key), quest_graph, q_color):
			errors.append("Cycle detected in quest prerequisites involving: %s" % str(qid_key))

	# 4. Validate spells
	var spell_graph: Dictionary = {}
	var school_counts: Dictionary = {}
	for sp in spells:
		var spid: String = str(sp.get("id", ""))
		if spid.is_empty():
			errors.append("Spell missing id")
			continue
		if all_ids.has(spid):
			errors.append("Duplicate global id: %s" % spid)
		all_ids[spid] = "spell"
		spell_ids[spid] = true

		if sp.get("has_boss", true) != false:
			errors.append("Spell %s must have has_boss == false" % spid)
		var school: String = str(sp.get("school", ""))
		if not VALID_SPELL_SCHOOLS.has(school):
			errors.append("Spell %s uses invalid school: %s" % [spid, school])
		school_counts[school] = int(school_counts.get(school, 0)) + 1
		if str(sp.get("input_kbm", "")) != "Q":
			errors.append("Spell %s must support KBM input 'Q'" % spid)
		if str(sp.get("input_controller", "")) != "RB":
			errors.append("Spell %s must support controller input 'RB'" % spid)
		if float(sp.get("cooldown_sec", 0.0)) <= 0.0:
			errors.append("Spell %s cooldown_sec must be > 0" % spid)
		if int(sp.get("blight_cost", -1)) < 0:
			errors.append("Spell %s blight_cost must be >= 0" % spid)
		if int(sp.get("hollowing_cost", -1)) < 0:
			errors.append("Spell %s hollowing_cost must be >= 0" % spid)
		spell_graph[spid] = sp.get("prerequisites", [])

	for sch in VALID_SPELL_SCHOOLS:
		if int(school_counts.get(sch, 0)) != 3:
			errors.append("School %s expected 3 spells, got %d" % [sch, int(school_counts.get(sch, 0))])

	for spid_key in spell_graph.keys():
		for dep in spell_graph[spid_key]:
			if not spell_ids.has(str(dep)):
				errors.append("Spell %s references unknown prerequisite: %s" % [str(spid_key), str(dep)])

	var sp_color: Dictionary = {}
	for spid_key in spell_graph.keys():
		if _dfs_has_cycle(str(spid_key), spell_graph, sp_color):
			errors.append("Cycle detected in spell prerequisites involving: %s" % str(spid_key))

	if all_ids.size() != EXPECTED_TOTAL_COUNT:
		errors.append("Expected %d unique IDs, got %d" % [EXPECTED_TOTAL_COUNT, all_ids.size()])

	return {
		"ok": errors.is_empty(),
		"counts": get_volume_counts(),
		"unique_ids": all_ids.size(),
		"errors": errors,
	}


func export_volume_event(node_id: String, seq: int, ts: int, actor_npub: String = "") -> Dictionary:
	var eff_seq: int = seq if seq > 0 else (_last_seq + 1)
	var idem_key: String = "%s:%s:%d:%d" % [FED_DOMAIN_TAG, node_id, eff_seq, ts]
	var event = {
		"kind": FED_EVENT_KIND,
		"tags": [
			["d", FED_DOMAIN_TAG],
			["t", FED_NETWORK_TAG],
			["node", node_id],
		],
		"seq": eff_seq,
		"instance": _instance_id,
		"ts": ts,
		"type": "content_volume_snapshot",
		"prev": _last_prev,
		"idempotency-key": idem_key,
		"actor-npub": actor_npub,
		"data": {
			"pack_id": PACK_ID,
			"pack_version": PACK_VERSION,
			"director_enabled_default": DIRECTOR_ENABLED_DEFAULT,
			"counts": get_volume_counts(),
			"custom_overrides": _custom_overrides.duplicate(true),
		},
	}
	_last_seq = eff_seq
	_last_prev = idem_key
	return event


func _compare_lww(a: Dictionary, b: Dictionary) -> int:
	# Ordering: seq > ts > node_id > id
	var seq_a: int = int(a.get("seq", 0))
	var seq_b: int = int(b.get("seq", 0))
	if seq_a != seq_b:
		return 1 if seq_a > seq_b else -1
	var ts_a: int = int(a.get("ts", 0))
	var ts_b: int = int(b.get("ts", 0))
	if ts_a != ts_b:
		return 1 if ts_a > ts_b else -1
	var node_a: String = str(a.get("node_id", ""))
	var node_b: String = str(b.get("node_id", ""))
	if node_a != node_b:
		return 1 if node_a > node_b else -1
	var id_a: String = str(a.get("id", ""))
	var id_b: String = str(b.get("id", ""))
	if id_a != id_b:
		return 1 if id_a > id_b else -1
	return 0


func import_volume_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_EVENT_KIND:
		return {"applied": false, "reason": "invalid_kind"}

	var has_domain = false
	var node_id = ""
	for tag in event.get("tags", []):
		if tag is Array and tag.size() >= 2:
			if str(tag[0]) == "d" and str(tag[1]) == FED_DOMAIN_TAG:
				has_domain = true
			elif str(tag[0]) == "node":
				node_id = str(tag[1])
	if not has_domain:
		return {"applied": false, "reason": "invalid_domain_tag"}

	var idem_key: String = str(event.get("idempotency-key", ""))
	if idem_key.is_empty():
		return {"applied": false, "reason": "missing_idempotency_key"}
	if _applied_id_set.has(idem_key):
		return {"applied": false, "reason": "duplicate_idempotency_key"}

	var incoming_order = {
		"seq": int(event.get("seq", 0)),
		"ts": int(event.get("ts", 0)),
		"node_id": node_id,
		"id": idem_key,
	}
	if not _last_event_order.is_empty() and _compare_lww(incoming_order, _last_event_order) < 0:
		return {"applied": false, "reason": "stale_lww"}

	# Bounded deduplication window (MAX_APPLIED_IDS := 8192)
	if _applied_ids.size() >= MAX_APPLIED_IDS:
		var evicted: String = str(_applied_ids.pop_front())
		_applied_id_set.erase(evicted)
	_applied_ids.append(idem_key)
	_applied_id_set[idem_key] = true

	_last_event_order = incoming_order
	_last_seq = max(_last_seq, int(incoming_order["seq"]))
	_last_prev = idem_key

	var payload: Dictionary = event.get("data", {})
	var overrides: Variant = payload.get("custom_overrides", {})
	if overrides is Dictionary:
		for k in overrides.keys():
			_custom_overrides[str(k)] = overrides[k]

	return {
		"applied": true,
		"reason": "ok",
		"seq": _last_seq,
		"applied_count": _applied_ids.size(),
	}


func to_dict() -> Dictionary:
	return {
		"pack_id": PACK_ID,
		"pack_version": PACK_VERSION,
		"base_version": BASE_VERSION,
		"instance_id": _instance_id,
		"director_enabled_default": DIRECTOR_ENABLED_DEFAULT,
		"last_seq": _last_seq,
		"last_prev": _last_prev,
		"applied_ids": _applied_ids.duplicate(),
		"last_event_order": _last_event_order.duplicate(true),
		"custom_overrides": _custom_overrides.duplicate(true),
		"counts": get_volume_counts(),
	}


func from_dict(data: Dictionary) -> bool:
	if str(data.get("pack_id", "")) != PACK_ID:
		return false
	_instance_id = str(data.get("instance_id", "local"))
	_last_seq = int(data.get("last_seq", 0))
	_last_prev = str(data.get("last_prev", ""))
	_applied_ids = []
	_applied_id_set = {}
	var raw_ids: Variant = data.get("applied_ids", [])
	if raw_ids is Array:
		for raw_id in raw_ids:
			var s: String = str(raw_id)
			if not _applied_id_set.has(s):
				if _applied_ids.size() >= MAX_APPLIED_IDS:
					var evicted: String = str(_applied_ids.pop_front())
					_applied_id_set.erase(evicted)
				_applied_ids.append(s)
				_applied_id_set[s] = true
	var raw_order: Variant = data.get("last_event_order", {})
	_last_event_order = raw_order.duplicate(true) if raw_order is Dictionary else {}
	var raw_overrides: Variant = data.get("custom_overrides", {})
	_custom_overrides = raw_overrides.duplicate(true) if raw_overrides is Dictionary else {}
	return true


static func selftest() -> Array:
	# Godot 4.8 class_name trap fix: load() + untyped vars (no ClassName.new())
	var failures: Array = []
	var _script = load("res://scripts/content_volume_pack.gd")
	if _script == null:
		failures.append("Failed to load res://scripts/content_volume_pack.gd")
		return failures

	var pack = _script.new("selftest-node")
	var counts = pack.get_volume_counts()
	if int(counts.get("structures", 0)) != 10:
		failures.append("Expected 10 structures in selftest")
	if int(counts.get("dialogues", 0)) != 6:
		failures.append("Expected 6 dialogues in selftest")
	if int(counts.get("quests", 0)) != 10:
		failures.append("Expected 10 quests in selftest")
	if int(counts.get("spells", 0)) != 12:
		failures.append("Expected 12 spells in selftest")
	if bool(counts.get("director_enabled_default", true)) != false:
		failures.append("Director default must be false")

	var validation = pack.validate_all()
	if not bool(validation.get("ok", false)):
		failures.append("validate_all() failed: %s" % str(validation.get("errors", [])))

	var evt = pack.export_volume_event("node-a", 1, 1734650000, "npub1selftest")
	if int(evt.get("kind", -1)) != 30078:
		failures.append("export_volume_event() must emit kind 30078")

	var receiver = _script.new("selftest-recv")
	var res1 = receiver.import_volume_event(evt)
	if not bool(res1.get("applied", false)):
		failures.append("First import_volume_event() should apply")
	var res2 = receiver.import_volume_event(evt)
	if bool(res2.get("applied", true)):
		failures.append("Duplicate import_volume_event() must be rejected")

	var snap = receiver.to_dict()
	var restored = _script.new("selftest-restored")
	if not restored.from_dict(snap):
		failures.append("from_dict() failed on valid snapshot")
	var res3 = restored.import_volume_event(evt)
	if bool(res3.get("applied", true)):
		failures.append("Restored pack must remember applied idempotency key")

	return failures
