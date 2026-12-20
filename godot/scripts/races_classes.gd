# Argutara — Races, Subraces, Classes (locked Argutus plugin design)
# MIT License. Pure in-memory state; persistence via to_dict()/from_dict().
# Federation envelope: kind 30078, tags [["d","argutara-characters"],["t","argutus-fed"],["node",node_id]].
#
# Tyler ruling: copy Argutus plugin rulings exactly (docs/PLUGIN_SCOPE.md §4/§10).
# - Base races: the 10 NAMED in §4 (human, elf, dwarf, orc, halfling, tiefling,
#   merfolk, demon, aarakocra, treant). Tyler reconciled the old "11" count:
#   vampire and werewolf are not base races; they occupy the single subrace
#   slot below. There is no 11th base race to invent.
# - Race pick is PERMANENT (admin set only). Informed pick: pros/cons per race.
# - One signature active per race, cooldown-only, NO mana/energy anywhere.
# - Vampire + werewolf: single subrace slot, mutually exclusive. Werewolf morph
#   scale 2.0. Effective race (ethnostate math) = subrace when afflicted.
# - Classes: locked 20 (WoW+Diablo union), NOT race-bound, first pick free and
#   binding, switch = flat 500 to a NAMED recipient (no burn), NO actives in v1,
#   no mana/energy. Class passive/talent numbers are NOT given by the plugins:
#   placeholders only, flagged undecided — no talent trees invented.
# - Legacy saves: halffolk->halfling; ashenborn->human (FLAGGED, plugins do not
#   decide migration); invented classes alias to closest locked class (FLAGGED);
#   legacy race "vampire" routes to base human + vampire subrace (§4).
class_name RacesClasses
extends RefCounted

const MODULE_ID := "races-classes"
const SCHEMA_VERSION := 2
const FED_KIND := 30078
const FED_D_TAG := "argutara-characters"
const FED_T_TAG := "argutus-fed"
const DEFAULT_NODE_ID := "argutara"
const MAX_APPLIED_IDS := 8192

const DROP_KEY := "G"
const DIRECTOR_AUTORUN_DEFAULT := false
const CLASS_SWITCH_FEE := 500
const RACE_PERMANENT := true
const CLASS_ACTIVES_V1 := false

const REJECT_SUBRACE_CONFLICT := "rejected_subrace_conflict"
const REJECT_DUPLICATE := "rejected_duplicate"
const REJECT_STALE_LWW := "rejected_stale_lww"
const REJECT_INVALID_EVENT := "rejected_invalid_event"
const REJECT_INVALID_SUBRACE := "rejected_invalid_subrace"
const REJECT_UNKNOWN_ACTOR := "rejected_unknown_actor"
const REJECT_RACE_PERMANENT := "rejected_race_permanent"
const REJECT_FEE_RECIPIENT := "rejected_fee_recipient_required"
const REJECT_FEE_UNPAID := "rejected_fee_unpaid"

const VALID_TIME_OF_DAY := ["day", "night", "dawn", "dusk"]
const VALID_SUBRACES := ["none", "vampire", "werewolf"]

# Legacy id migration (load/import/register normalization only; the catalogs
# never contain these ids). FLAGGED for Tyler: plugins do not decide the
# ashenborn / invented-class destinations.
const LEGACY_RACE_ALIASES := {"halffolk": "halfling", "ashenborn": "human"}
const LEGACY_CLASS_ALIASES := {
	"warden": "warrior",
	"ranger": "hunter",
	"smith": "warrior",
	"arcanist": "mage",
	"skirmisher": "rogue",
	"envoy": "priest",
}
const BURN_SINKS := ["", "burn", "void", "sink", "system", "null", "none"]

# Subraces: one slot, mutually exclusive. No invented stat deltas — packages are
# the §4 perk/drawback lists; numeric fields only where §4 gives a number.
const SUBRACES := {
	"none": {
		"id": "none", "name": "Unafflicted", "exclusive_with": [],
		"stat_mods": {}, "day_mods": {}, "night_mods": {}, "passives": [],
		"pros": [], "cons": [], "scale": 1.0, "signature_active": {},
	},
	"vampire": {
		"id": "vampire", "name": "Vampire", "exclusive_with": ["werewolf"],
		"stat_mods": {}, "day_mods": {}, "night_mods": {},
		"passives": ["night_strength_speed_night_vision", "lifesteal_20pct_melee",
			"hostiles_do_not_target", "hunger_no_drain_at_night", "sunlight_dot",
			"normal_food_50pct", "cannot_sleep_by_night", "blood_feeding",
			"nether_night_package_always_on"],
		"pros": ["night Strength I / Speed I / Night Vision (always-on in Nether)",
			"lifesteal 20% of melee", "hostiles don't target", "hunger doesn't drain at night",
			"blood feeding: mob +2 hunger, player transfer 2 hunger, 2s sip cooldown"],
		"cons": ["sunlight damage over time (shade/water/helmet prevent)",
			"normal food 50% effective", "cannot sleep at night (sleep by day)"],
		"lifesteal_frac": 0.20, "normal_food_mult": 0.5, "scale": 1.0,
		"signature_active": {"ability_id": "summon_thrall", "name": "Summon Thrall",
			"cooldown_sec": 90.0, "resource_type": "none", "resource_cost": 0,
			"description": "Random hostile fights for you 30s (never creeper, never enderman); no loot/XP",
			"keybind_hint": {"kbm": "sneak+right-click empty hand", "controller": "sneak+use empty hand", "drop_key": "G"}},
	},
	"werewolf": {
		"id": "werewolf", "name": "Werewolf", "exclusive_with": ["vampire"],
		"stat_mods": {}, "day_mods": {}, "night_mods": {},
		"passives": ["night_strength_speed_night_vision", "nether_night_package_always_on",
			"night_hunger_plus_50pct", "meat_full_nonmeat_50pct", "no_sunlight_damage",
			"full_moon_forced_wolf_form"],
		"pros": ["night Strength I / Speed I / Night Vision (always-on in Nether)",
			"no sunlight damage", "wolf morph form at scale 2.0"],
		"cons": ["night hunger +50%", "non-meat food 50% effective",
			"full moon: forced wolf form dusk to dawn, unmorph and sleep refused (not in Nether/End)"],
		"night_hunger_mult": 1.5, "nonmeat_food_mult": 0.5, "scale": 2.0,
		"signature_active": {"ability_id": "pack_howl", "name": "Pack Howl",
			"cooldown_sec": 90.0, "resource_type": "none", "resource_cost": 0,
			"description": "Summon 2 wolves for 30s",
			"keybind_hint": {"kbm": "sneak+right-click empty hand", "controller": "sneak+use empty hand", "drop_key": "G"}},
	},
}

const BASE_RACES := {
	"human": {
		"id": "human",
		"name": "Human",
		"title": "Human",
		"description": "+25% XP; hunger drains 20% slower",
		"pros": ["+25% XP", "hunger drains 20% slower"],
		"cons": ["No drawbacks (plugin: no cons)"],
		"stats": {
			"max_hp": 20,
			"move_speed_mult": 1.0,
			"xp_mult": 1.25,
			"hunger_drain_mult": 0.8,
			"melee_damage_mult": 1.0,
			"bow_damage_mult": 1.0
		},
		"passives": ["xp_bonus_25pct", "hunger_drain_minus_20pct"],
		"allowed_subraces": ["none", "vampire", "werewolf"],
		"signature_active": {
			"ability_id": "rally",
			"name": "Rally",
			"cooldown_sec": 90.0,
			"resource_type": "none",
			"resource_cost": 0,
			"description": "Heal 6 HP + Speed I for 10s",
			"keybind_hint": {
				"kbm": "sneak+right-click empty hand",
				"controller": "sneak+use empty hand",
				"drop_key": "G"
			}
		}
	},
	"elf": {
		"id": "elf",
		"name": "Elf",
		"title": "Elf",
		"description": "+10% speed; fall damage -50%; arrow damage +20%; Night Vision in darkness",
		"pros": ["+10% speed", "fall damage -50%", "arrow damage +20%", "Night Vision in darkness"],
		"cons": ["Max HP 18", "Mining Fatigue below Y=0"],
		"stats": {
			"max_hp": 18,
			"move_speed_mult": 1.1,
			"xp_mult": 1.0,
			"hunger_drain_mult": 1.0,
			"melee_damage_mult": 1.0,
			"bow_damage_mult": 1.2,
			"fall_damage_mult": 0.5
		},
		"passives": ["speed_plus_10pct", "fall_damage_minus_50pct", "arrow_damage_plus_20pct", "night_vision_dark", "mining_fatigue_below_y0"],
		"allowed_subraces": ["none", "vampire", "werewolf"],
		"signature_active": {
			"ability_id": "entangle",
			"name": "Entangle",
			"cooldown_sec": 60.0,
			"resource_type": "none",
			"resource_cost": 0,
			"description": "Root target within 12 blocks for 3s",
			"keybind_hint": {
				"kbm": "sneak+right-click empty hand",
				"controller": "sneak+use empty hand",
				"drop_key": "G"
			}
		}
	},
	"dwarf": {
		"id": "dwarf",
		"name": "Dwarf",
		"title": "Dwarf",
		"description": "Max HP 24; Haste I below Y=40; Night Vision below Y=30; 15% ore double-drop",
		"pros": ["Max HP 24", "Haste I below Y=40", "Night Vision below Y=30", "15% ore double-drop"],
		"cons": ["-8% speed", "hunger +25% in surface daylight"],
		"stats": {
			"max_hp": 24,
			"move_speed_mult": 0.92,
			"xp_mult": 1.0,
			"hunger_drain_mult": 1.0,
			"melee_damage_mult": 1.0,
			"bow_damage_mult": 1.0,
			"ore_double_drop_chance": 0.15
		},
		"passives": ["haste_below_y40", "night_vision_below_y30", "ore_double_drop_15pct"],
		"allowed_subraces": ["none", "vampire", "werewolf"],
		"signature_active": {
			"ability_id": "stoneform",
			"name": "Stoneform",
			"cooldown_sec": 90.0,
			"resource_type": "none",
			"resource_cost": 0,
			"description": "Resistance III + Slowness I for 6s",
			"keybind_hint": {
				"kbm": "sneak+right-click empty hand",
				"controller": "sneak+use empty hand",
				"drop_key": "G"
			}
		}
	},
	"orc": {
		"id": "orc",
		"name": "Orc",
		"title": "Orc",
		"description": "Max HP 26; melee +15%; Resistance I below half HP",
		"pros": ["Max HP 26", "melee +15%", "Resistance I below half HP"],
		"cons": ["XP -25%", "hunger +30%", "bow damage -20%"],
		"stats": {
			"max_hp": 26,
			"move_speed_mult": 1.0,
			"xp_mult": 0.75,
			"hunger_drain_mult": 1.3,
			"melee_damage_mult": 1.15,
			"bow_damage_mult": 0.8
		},
		"passives": ["melee_plus_15pct", "resistance_below_half_hp"],
		"allowed_subraces": ["none", "vampire", "werewolf"],
		"signature_active": {
			"ability_id": "war_cry",
			"name": "War Cry",
			"cooldown_sec": 90.0,
			"resource_type": "none",
			"resource_cost": 0,
			"description": "Strength II + Speed I 8s; allies within 8 blocks gain Strength I",
			"keybind_hint": {
				"kbm": "sneak+right-click empty hand",
				"controller": "sneak+use empty hand",
				"drop_key": "G"
			}
		}
	},
	"halfling": {
		"id": "halfling",
		"name": "Halfling",
		"title": "Halfling",
		"description": "Luck; 25% crop double-drop; fall damage -75%; shorter mob detection range",
		"pros": ["Luck", "25% crop double-drop", "fall damage -75%", "shorter mob detection range"],
		"cons": ["Max HP 18", "melee -15%"],
		"stats": {
			"max_hp": 18,
			"move_speed_mult": 1.0,
			"xp_mult": 1.0,
			"hunger_drain_mult": 1.0,
			"melee_damage_mult": 0.85,
			"bow_damage_mult": 1.0,
			"fall_damage_mult": 0.25,
			"crop_double_drop_chance": 0.25
		},
		"passives": ["luck", "crop_double_drop_25pct", "fall_damage_minus_75pct", "short_mob_detection"],
		"allowed_subraces": ["none", "vampire", "werewolf"],
		"signature_active": {
			"ability_id": "vanish",
			"name": "Vanish",
			"cooldown_sec": 75.0,
			"resource_type": "none",
			"resource_cost": 0,
			"description": "Invisibility for 6s",
			"keybind_hint": {
				"kbm": "sneak+right-click empty hand",
				"controller": "sneak+use empty hand",
				"drop_key": "G"
			}
		}
	},
	"tiefling": {
		"id": "tiefling",
		"name": "Tiefling",
		"title": "Tiefling",
		"description": "fire damage -50%; Night Vision in darkness; Hellish Rebuke: 20% attacker ignites",
		"pros": ["fire damage -50%", "Night Vision in darkness", "Hellish Rebuke: 20% attacker ignites"],
		"cons": ["freeze damage x2", "healing potions -25%"],
		"stats": {
			"max_hp": 20,
			"move_speed_mult": 1.0,
			"xp_mult": 1.0,
			"hunger_drain_mult": 1.0,
			"melee_damage_mult": 1.0,
			"bow_damage_mult": 1.0,
			"fire_damage_mult": 0.5,
			"freeze_damage_mult": 2.0,
			"healing_potion_mult": 0.75
		},
		"passives": ["fire_damage_minus_50pct", "night_vision_dark", "hellish_rebuke_20pct"],
		"allowed_subraces": ["none", "vampire", "werewolf"],
		"signature_active": {
			"ability_id": "inferno",
			"name": "Inferno",
			"cooldown_sec": 75.0,
			"resource_type": "none",
			"resource_cost": 0,
			"description": "Ignite enemies within 5 blocks",
			"keybind_hint": {
				"kbm": "sneak+right-click empty hand",
				"controller": "sneak+use empty hand",
				"drop_key": "G"
			}
		}
	},
	"merfolk": {
		"id": "merfolk",
		"name": "Merfolk",
		"title": "Merfolk",
		"description": "water breathing; underwater Night Vision; ocean: Dolphin's Grace, trident +25%; rivers/lakes: trident +10%; rain pauses dry-out, Speed I on land in rain",
		"pros": ["water breathing", "underwater Night Vision", "ocean: Dolphin's Grace, trident +25%", "rivers/lakes: trident +10%", "rain pauses dry-out, Speed I on land in rain"],
		"cons": ["dry-out after 5 min on land: Weakness I + Slowness I until immersed"],
		"stats": {
			"max_hp": 20,
			"move_speed_mult": 1.0,
			"xp_mult": 1.0,
			"hunger_drain_mult": 1.0,
			"melee_damage_mult": 1.0,
			"bow_damage_mult": 1.0,
			"trident_damage_mult_ocean": 1.25,
			"trident_damage_mult_freshwater": 1.1,
			"dry_out_sec": 300
		},
		"passives": ["water_breathing", "underwater_night_vision", "ocean_grace", "dry_out_5min"],
		"allowed_subraces": ["none", "vampire", "werewolf"],
		"signature_active": {
			"ability_id": "tidal_surge",
			"name": "Tidal Surge",
			"cooldown_sec": 60.0,
			"resource_type": "none",
			"resource_cost": 0,
			"description": "Knockback + Slowness within 6 blocks; resets dry-out",
			"keybind_hint": {
				"kbm": "sneak+right-click empty hand",
				"controller": "sneak+use empty hand",
				"drop_key": "G"
			}
		}
	},
	"demon": {
		"id": "demon",
		"name": "Demon",
		"title": "Demon",
		"description": "fire/lava immune, swims in lava; Strength I in the Nether; melee ignites target",
		"pros": ["fire/lava immune, swims in lava", "Strength I in the Nether", "melee ignites target"],
		"cons": ["water/rain is acid (damage over time)", "Slowness I in cold biomes"],
		"stats": {
			"max_hp": 20,
			"move_speed_mult": 1.0,
			"xp_mult": 1.0,
			"hunger_drain_mult": 1.0,
			"melee_damage_mult": 1.0,
			"bow_damage_mult": 1.0
		},
		"passives": ["fire_lava_immune", "nether_strength", "melee_ignites", "water_acid"],
		"allowed_subraces": ["none", "vampire", "werewolf"],
		"signature_active": {
			"ability_id": "flame_leap",
			"name": "Flame Leap",
			"cooldown_sec": 60.0,
			"resource_type": "none",
			"resource_cost": 0,
			"description": "Blink up to 10 blocks + ignite",
			"keybind_hint": {
				"kbm": "sneak+right-click empty hand",
				"controller": "sneak+use empty hand",
				"drop_key": "G"
			}
		}
	},
	"aarakocra": {
		"id": "aarakocra",
		"name": "Aarakocra",
		"title": "Aarakocra",
		"description": "creative-style flight; Slow Falling while airborne",
		"pros": ["creative-style flight", "Slow Falling while airborne"],
		"cons": ["Max HP 12", "flight burns hunger fast", "grounded when starving", "no flight in diamond/netherite armor or rain", "Weakness I below Y=20"],
		"stats": {
			"max_hp": 12,
			"move_speed_mult": 1.0,
			"xp_mult": 1.0,
			"hunger_drain_mult": 1.0,
			"melee_damage_mult": 1.0,
			"bow_damage_mult": 1.0
		},
		"passives": ["flight", "slow_falling_airborne"],
		"allowed_subraces": ["none", "vampire", "werewolf"],
		"signature_active": {
			"ability_id": "dive_bomb",
			"name": "Dive Bomb",
			"cooldown_sec": 45.0,
			"resource_type": "none",
			"resource_cost": 0,
			"description": "+100% next melee within 3s",
			"keybind_hint": {
				"kbm": "sneak+right-click empty hand",
				"controller": "sneak+use empty hand",
				"drop_key": "G"
			}
		}
	},
	"treant": {
		"id": "treant",
		"name": "Treant",
		"title": "Treant",
		"description": "photosynthesis: sunlight hunger +1/8s, never drains; Regen I in rain; Verdant Presence: crops/plants grow faster within 8 blocks; Max HP 22",
		"pros": ["photosynthesis: sunlight hunger +1/8s, never drains", "Regen I in rain", "Verdant Presence: crops/plants grow faster within 8 blocks", "Max HP 22"],
		"cons": ["fire damage +50%", "axes +25% vs treants", "hunger 2x without sunlight"],
		"stats": {
			"max_hp": 22,
			"move_speed_mult": 1.0,
			"xp_mult": 1.0,
			"hunger_drain_mult": 1.0,
			"melee_damage_mult": 1.0,
			"bow_damage_mult": 1.0,
			"fire_damage_mult": 1.5,
			"hunger_drain_mult_no_sunlight": 2.0
		},
		"passives": ["photosynthesis", "regen_in_rain", "verdant_presence_8"],
		"allowed_subraces": ["none", "vampire", "werewolf"],
		"signature_active": {
			"ability_id": "bloom",
			"name": "Bloom",
			"cooldown_sec": 75.0,
			"resource_type": "none",
			"resource_cost": 0,
			"description": "Heal allies 4 HP within 6 blocks + bonemeal burst",
			"keybind_hint": {
				"kbm": "sneak+right-click empty hand",
				"controller": "sneak+use empty hand",
				"drop_key": "G"
			}
		}
	}
}

const CLASSES := {
	"warrior": {
		"id": "warrior",
		"name": "Warrior",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"paladin": {
		"id": "paladin",
		"name": "Paladin",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"hunter": {
		"id": "hunter",
		"name": "Hunter",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"rogue": {
		"id": "rogue",
		"name": "Rogue",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"priest": {
		"id": "priest",
		"name": "Priest",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"death_knight": {
		"id": "death_knight",
		"name": "Death Knight",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"shaman": {
		"id": "shaman",
		"name": "Shaman",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"mage": {
		"id": "mage",
		"name": "Mage",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"warlock": {
		"id": "warlock",
		"name": "Warlock",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"monk": {
		"id": "monk",
		"name": "Monk",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"druid": {
		"id": "druid",
		"name": "Druid",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"demon_hunter": {
		"id": "demon_hunter",
		"name": "Demon Hunter",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"evoker": {
		"id": "evoker",
		"name": "Evoker",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"barbarian": {
		"id": "barbarian",
		"name": "Barbarian",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"sorcerer": {
		"id": "sorcerer",
		"name": "Sorcerer",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"necromancer": {
		"id": "necromancer",
		"name": "Necromancer",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"witch_doctor": {
		"id": "witch_doctor",
		"name": "Witch Doctor",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"spiritborn": {
		"id": "spiritborn",
		"name": "Spiritborn",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"crusader": {
		"id": "crusader",
		"name": "Crusader",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	},
	"wizard": {
		"id": "wizard",
		"name": "Wizard",
		"role": "",
		"stat_mods": {},
		"passives": [],
		"abilities": [],
		"actives_v1": false,
		"resource_type": "none",
		"passives_status": "placeholder_undecided_plugin_numbers_not_given",
		"talents_status": "placeholder_undecided_no_talent_tree_invented"
	}
}

var node_id: String = DEFAULT_NODE_ID
var instance_id: String = "default"
var _seq_counter: int = 0
var characters: Dictionary = {}
var cooldowns: Dictionary = {}
var _lww_state: Dictionary = {}
var _applied_ids: Array = []
var _applied_id_set: Dictionary = {}
# Legacy-id migrations applied on load/import/register, for audit/flagging.
var migrations: Array = []


func _init(p_node_id: String = DEFAULT_NODE_ID, p_instance_id: String = "default") -> void:
	node_id = p_node_id if not p_node_id.is_empty() else DEFAULT_NODE_ID
	instance_id = p_instance_id if not p_instance_id.is_empty() else "default"


func _now_ts() -> int:
	return int(Time.get_unix_time_from_system())


func _next_seq() -> int:
	_seq_counter += 1
	return _seq_counter


func _normalize_subrace(subrace_id: String) -> String:
	var s = subrace_id.strip_edges().to_lower()
	return "none" if s.is_empty() else s


# Canonical race id, or "" if unknown. Legacy aliases resolve (flagged in docs).
static func normalize_race_id(race_id: String) -> String:
	var r = race_id.strip_edges().to_lower()
	if BASE_RACES.has(r):
		return r
	return str(LEGACY_RACE_ALIASES.get(r, ""))


# Canonical class id, "" for unpicked/unknown. Legacy aliases resolve.
static func normalize_class_id(class_id: String) -> String:
	var c = class_id.strip_edges().to_lower().replace(" ", "_").replace("-", "_")
	if c.is_empty():
		return ""
	if CLASSES.has(c):
		return c
	return str(LEGACY_CLASS_ALIASES.get(c, ""))


func _normalize_time_of_day(time_of_day: String) -> String:
	var t = time_of_day.strip_edges().to_lower()
	return t if t in VALID_TIME_OF_DAY else "day"


func _is_night(time_of_day: String) -> bool:
	var t = _normalize_time_of_day(time_of_day)
	return t == "night" or t == "dusk"


func _record_applied_id(event_id: String) -> void:
	if event_id.is_empty() or _applied_id_set.has(event_id):
		return
	_applied_ids.append(event_id)
	_applied_id_set[event_id] = true
	while _applied_ids.size() > MAX_APPLIED_IDS:
		var evicted: String = str(_applied_ids[0])
		_applied_ids.remove_at(0)
		_applied_id_set.erase(evicted)


func _record_migration(actor: String, field: String, from_id: String, to_id: String) -> void:
	if from_id != to_id and not from_id.is_empty():
		migrations.append({"actor_npub": actor, "field": field, "from": from_id, "to": to_id})


func _is_lww_newer(incoming: Dictionary, existing: Dictionary) -> bool:
	if existing.is_empty():
		return true
	if int(incoming.get("seq", 0)) != int(existing.get("seq", 0)):
		return int(incoming.get("seq", 0)) > int(existing.get("seq", 0))
	if int(incoming.get("ts", 0)) != int(existing.get("ts", 0)):
		return int(incoming.get("ts", 0)) > int(existing.get("ts", 0))
	if str(incoming.get("node_id", "")) != str(existing.get("node_id", "")):
		return str(incoming.get("node_id", "")) > str(existing.get("node_id", ""))
	return str(incoming.get("id", "")) > str(existing.get("id", ""))


func _extract_tag(tags: Array, tag_name: String) -> String:
	for tag in tags:
		if typeof(tag) == TYPE_ARRAY and tag.size() >= 2 and str(tag[0]) == tag_name:
			return str(tag[1])
	return ""


func has_subrace_conflict(data: Dictionary) -> bool:
	var found_vampire = false
	var found_werewolf = false
	for key in ["subrace_id", "subrace", "secondary_subrace"]:
		var s = _normalize_subrace(str(data.get(key, "none")))
		if s == "vampire":
			found_vampire = true
		elif s == "werewolf":
			found_werewolf = true
	if bool(data.get("is_vampire", false)) or bool(data.get("vampire", false)):
		found_vampire = true
	if bool(data.get("is_werewolf", false)) or bool(data.get("werewolf", false)):
		found_werewolf = true
	for key in ["subraces", "afflictions"]:
		var val = data.get(key, [])
		if typeof(val) == TYPE_ARRAY:
			for item in val:
				var s2 = _normalize_subrace(str(item))
				if s2 == "vampire":
					found_vampire = true
				elif s2 == "werewolf":
					found_werewolf = true
	return found_vampire and found_werewolf


func get_base_races() -> Dictionary:
	return BASE_RACES.duplicate(true)


func get_subraces() -> Dictionary:
	return SUBRACES.duplicate(true)


func get_classes() -> Dictionary:
	return CLASSES.duplicate(true)


# §10: NO class actives in v1 — always empty for a valid class.
func get_class_abilities(class_id: String) -> Array:
	var cid = normalize_class_id(class_id)
	if cid.is_empty():
		return []
	return CLASSES[cid]["abilities"].duplicate(true)


func get_race_signature(race_id: String) -> Dictionary:
	var rid = normalize_race_id(race_id)
	if rid.is_empty():
		return {}
	return BASE_RACES[rid]["signature_active"].duplicate(true)


# Informed-pick data (§4 menu / §10 class pick): full pros/cons + confirm data.
func get_informed_pick_data() -> Dictionary:
	var races: Array = []
	for rid in BASE_RACES.keys():
		var r: Dictionary = BASE_RACES[rid]
		races.append({"id": rid, "name": r["name"], "max_hp": r["stats"]["max_hp"],
			"pros": r["pros"].duplicate(), "cons": r["cons"].duplicate(),
			"signature_active": r["signature_active"].duplicate(true),
			"permanent": true})
	var classes: Array = []
	for cid in CLASSES.keys():
		classes.append({"id": cid, "name": CLASSES[cid]["name"], "race_bound": false,
			"first_pick_free": true, "switch_fee": CLASS_SWITCH_FEE,
			"actives_v1": false, "resource_type": "none",
			"passives_status": CLASSES[cid]["passives_status"]})
	var subs: Array = []
	for sid in ["vampire", "werewolf"]:
		var s: Dictionary = SUBRACES[sid]
		subs.append({"id": sid, "name": s["name"], "pros": s["pros"].duplicate(),
			"cons": s["cons"].duplicate(), "scale": s["scale"],
			"signature_active": s["signature_active"].duplicate(true),
			"mutually_exclusive_with": s["exclusive_with"].duplicate()})
	return {"races": races, "classes": classes, "subraces": subs,
		"race_count_named": races.size(), "race_count_claimed_by_plugin_scope": 11,
		"class_count": classes.size()}


# Bespoke variants (§4): designed sheets, not stacks — name only here; the
# variant stat sheets themselves are not specified in PLUGIN_SCOPE (flagged).
func effective_variant(race_id: String, subrace_id: String) -> String:
	var rid = normalize_race_id(race_id)
	var sid = _normalize_subrace(subrace_id)
	if sid == "vampire" and rid == "treant":
		return "cursed_treant"
	if sid == "vampire" and rid == "demon":
		return "blood_demon"
	return ""


# Effective race for ethnostate/composition math: subrace when afflicted (§4).
func effective_race(actor_npub: String) -> String:
	var npub = actor_npub.strip_edges()
	if not characters.has(npub):
		return ""
	var sid = _normalize_subrace(str(characters[npub].get("subrace_id", "none")))
	if sid != "none":
		return sid
	return str(characters[npub].get("race_id", ""))


func register_character(actor_npub: String, race_id: String, class_id: String, options: Dictionary = {}) -> Dictionary:
	var npub = actor_npub.strip_edges()
	if npub.is_empty():
		return {"ok": false, "status": "rejected_empty_npub"}
	if has_subrace_conflict(options):
		return {"ok": false, "status": REJECT_SUBRACE_CONFLICT,
			"reason": "An actor cannot hold both vampire and werewolf subraces simultaneously."}
	var raw_race = race_id.strip_edges().to_lower()
	var sub_id = _normalize_subrace(str(options.get("subrace_id", options.get("subrace", "none"))))
	# §4 legacy: vampire was the original 11th pick; route base-then-subrace.
	if raw_race == "vampire" or raw_race == "werewolf":
		if sub_id == "none":
			sub_id = raw_race
		raw_race = "human"
		_record_migration(npub, "race_id", race_id.strip_edges().to_lower(), "human+" + sub_id)
	var rid = normalize_race_id(raw_race)
	if rid.is_empty():
		return {"ok": false, "status": "rejected_invalid_race", "race_id": raw_race}
	_record_migration(npub, "race_id", raw_race, rid)
	# class_id may be "" = not picked yet; first pick later is free (§10).
	var raw_class = class_id.strip_edges().to_lower()
	var cid = normalize_class_id(raw_class)
	if not raw_class.is_empty() and cid.is_empty():
		return {"ok": false, "status": "rejected_invalid_class", "class_id": raw_class}
	_record_migration(npub, "class_id", raw_class, cid)
	if not SUBRACES.has(sub_id):
		return {"ok": false, "status": REJECT_INVALID_SUBRACE, "subrace_id": sub_id}
	var sheet = {
		"actor_npub": npub,
		"display_name": str(options.get("display_name", npub.left(12))),
		"race_id": rid,
		"race_locked": true,
		"subrace_id": sub_id,
		"class_id": cid,
		"class_pick_made": not cid.is_empty(),
		"level": max(1, int(options.get("level", 1))),
		"xp": max(0, int(options.get("xp", 0))),
		"seq": int(options.get("seq", _next_seq())),
		"ts": int(options.get("ts", _now_ts())),
		"prev": str(options.get("prev", "")),
		"node_id": str(options.get("node_id", node_id)),
	}
	characters[npub] = sheet
	if not cooldowns.has(npub):
		cooldowns[npub] = {}
	return {"ok": true, "status": "registered", "character": sheet.duplicate(true)}


func has_character(actor_npub: String) -> bool:
	return characters.has(actor_npub.strip_edges())


func get_character(actor_npub: String) -> Dictionary:
	var npub = actor_npub.strip_edges()
	if not characters.has(npub):
		return {}
	return characters[npub].duplicate(true)


func list_characters() -> Array:
	var out: Array = []
	for npub in characters.keys():
		out.append(characters[npub].duplicate(true))
	return out


func remove_character(actor_npub: String) -> bool:
	var npub = actor_npub.strip_edges()
	if not characters.has(npub):
		return false
	characters.erase(npub)
	cooldowns.erase(npub)
	_lww_state.erase(npub)
	return true


# §4: race is PERMANENT. Only an initial pick (no race locked yet) or an
# explicit admin flag (options.admin == true, the /race set route) may change it.
func set_race(actor_npub: String, race_id: String, options: Dictionary = {}) -> Dictionary:
	var npub = actor_npub.strip_edges()
	if not characters.has(npub):
		return {"ok": false, "status": REJECT_UNKNOWN_ACTOR}
	var rid = normalize_race_id(race_id)
	if rid.is_empty():
		return {"ok": false, "status": "rejected_invalid_race", "race_id": race_id.strip_edges().to_lower()}
	var current = str(characters[npub].get("race_id", ""))
	if rid == current:
		return {"ok": true, "status": "race_unchanged", "race_id": rid}
	var initial = current.is_empty() or not bool(characters[npub].get("race_locked", true))
	if not initial and not bool(options.get("admin", false)):
		return {"ok": false, "status": REJECT_RACE_PERMANENT, "race_id": current,
			"reason": "Race pick is permanent; admin set only (options.admin)."}
	characters[npub]["race_id"] = rid
	characters[npub]["race_locked"] = true
	characters[npub]["seq"] = _next_seq()
	characters[npub]["ts"] = _now_ts()
	return {"ok": true, "status": "race_updated", "race_id": rid,
		"admin": bool(options.get("admin", false))}


# §10: not race-bound; first pick free and binding; switch = flat 500 routed to
# a NAMED recipient (no burn). Payment routes, in order:
#  - options.wallets {payer_id: balance, recipient: balance}: debited/credited here
#    (payer = options.payer, default actor_npub); missing recipient wallet rejects.
#  - else options.fee_escrowed == true + options.fee_recipient: integrator has
#    escrowed the 500 for that recipient; recorded on the sheet for settlement.
#  - otherwise the switch rejects — the fee never just disappears.
func set_class(actor_npub: String, class_id: String, options: Dictionary = {}) -> Dictionary:
	var npub = actor_npub.strip_edges()
	if not characters.has(npub):
		return {"ok": false, "status": REJECT_UNKNOWN_ACTOR}
	var cid = normalize_class_id(class_id)
	if cid.is_empty():
		return {"ok": false, "status": "rejected_invalid_class", "class_id": class_id.strip_edges().to_lower()}
	var current = str(characters[npub].get("class_id", ""))
	if cid == current:
		return {"ok": true, "status": "class_unchanged", "class_id": cid, "fee": 0}
	if current.is_empty() or not bool(characters[npub].get("class_pick_made", not current.is_empty())):
		characters[npub]["class_id"] = cid
		characters[npub]["class_pick_made"] = true
		characters[npub]["seq"] = _next_seq()
		characters[npub]["ts"] = _now_ts()
		return {"ok": true, "status": "class_first_pick", "class_id": cid, "fee": 0}
	var recipient = str(options.get("fee_recipient", "")).strip_edges()
	if recipient.to_lower() in BURN_SINKS:
		return {"ok": false, "status": REJECT_FEE_RECIPIENT, "fee": CLASS_SWITCH_FEE,
			"reason": "Class switch fee 500 needs a named recipient (no burned money)."}
	var fee_status = ""
	if options.get("wallets", null) is Dictionary:
		var wallets: Dictionary = options["wallets"]
		var payer = str(options.get("payer", npub)).strip_edges()
		if not wallets.has(recipient):
			return {"ok": false, "status": REJECT_FEE_RECIPIENT, "fee": CLASS_SWITCH_FEE,
				"reason": "Fee recipient has no wallet to credit (no burned money)."}
		if int(wallets.get(payer, 0)) < CLASS_SWITCH_FEE:
			return {"ok": false, "status": REJECT_FEE_UNPAID, "fee": CLASS_SWITCH_FEE,
				"reason": "Insufficient balance for the 500 class switch fee."}
		wallets[payer] = int(wallets[payer]) - CLASS_SWITCH_FEE
		wallets[recipient] = int(wallets[recipient]) + CLASS_SWITCH_FEE
		fee_status = "paid"
	elif bool(options.get("fee_escrowed", false)):
		fee_status = "escrowed"
	else:
		return {"ok": false, "status": REJECT_FEE_UNPAID, "fee": CLASS_SWITCH_FEE,
			"fee_recipient": recipient,
			"reason": "Pass options.wallets to pay, or escrow the 500 and pass fee_escrowed."}
	characters[npub]["class_id"] = cid
	characters[npub]["class_pick_made"] = true
	characters[npub]["last_class_switch_fee"] = {"amount": CLASS_SWITCH_FEE,
		"recipient": recipient, "status": fee_status, "from_class": current}
	characters[npub]["seq"] = _next_seq()
	characters[npub]["ts"] = _now_ts()
	cooldowns[npub] = {}
	return {"ok": true, "status": "class_updated", "class_id": cid,
		"fee": CLASS_SWITCH_FEE, "fee_recipient": recipient, "fee_status": fee_status}


func can_apply_subrace(actor_npub: String, subrace_id: String) -> Dictionary:
	var npub = actor_npub.strip_edges()
	var sid = _normalize_subrace(subrace_id)
	if not characters.has(npub):
		return {"allowed": false, "status": REJECT_UNKNOWN_ACTOR, "reason": "Actor not registered."}
	if not SUBRACES.has(sid):
		return {"allowed": false, "status": REJECT_INVALID_SUBRACE, "reason": "Unknown subrace."}
	if sid == "none":
		return {"allowed": true, "status": "allowed_cure", "current_subrace": str(characters[npub]["subrace_id"])}
	var current = _normalize_subrace(str(characters[npub].get("subrace_id", "none")))
	if current == sid:
		return {"allowed": true, "status": "already_active", "current_subrace": current}
	if current in SUBRACES[sid].get("exclusive_with", []):
		return {"allowed": false, "status": REJECT_SUBRACE_CONFLICT,
			"current_subrace": current, "requested_subrace": sid,
			"reason": "Must cure %s before applying %s (single subrace slot)." % [current, sid]}
	return {"allowed": true, "status": "allowed", "current_subrace": current}


func apply_subrace(actor_npub: String, subrace_id: String, options: Dictionary = {}) -> Dictionary:
	if has_subrace_conflict(options):
		return {"ok": false, "status": REJECT_SUBRACE_CONFLICT,
			"reason": "Conflicting vampire/werewolf flags in request."}
	var npub = actor_npub.strip_edges()
	var sid = _normalize_subrace(subrace_id)
	var check = can_apply_subrace(npub, sid)
	if not bool(check.get("allowed", false)):
		return {"ok": false, "status": str(check.get("status", REJECT_SUBRACE_CONFLICT)),
			"reason": str(check.get("reason", "Subrace conflict.")),
			"current_subrace": str(check.get("current_subrace", "none")),
			"requested_subrace": sid}
	var previous = _normalize_subrace(str(characters[npub].get("subrace_id", "none")))
	characters[npub]["subrace_id"] = sid
	characters[npub]["seq"] = int(options.get("seq", _next_seq()))
	characters[npub]["ts"] = int(options.get("ts", _now_ts()))
	return {"ok": true, "status": "subrace_applied" if sid != "none" else "subrace_cured",
		"previous_subrace": previous, "subrace_id": sid,
		"effective_race": effective_race(npub),
		"variant": effective_variant(str(characters[npub].get("race_id", "")), sid)}


func cure_subrace(actor_npub: String, reason: String = "cleansed") -> Dictionary:
	var npub = actor_npub.strip_edges()
	if not characters.has(npub):
		return {"ok": false, "status": REJECT_UNKNOWN_ACTOR}
	var previous = _normalize_subrace(str(characters[npub].get("subrace_id", "none")))
	characters[npub]["subrace_id"] = "none"
	characters[npub]["seq"] = _next_seq()
	characters[npub]["ts"] = _now_ts()
	return {"ok": true, "status": "subrace_cured", "previous_subrace": previous,
		"subrace_id": "none", "reason": reason}


# Signature actives only: race active + subrace active. Classes have NO actives
# in v1 (§10) and there is no mana/energy — cooldown is the only gate.
# resource_pool is accepted for call compatibility and ignored.
func trigger_ability(actor_npub: String, ability_id: String, time_of_day: String = "day", resource_pool: Dictionary = {}) -> Dictionary:
	var npub = actor_npub.strip_edges()
	if not characters.has(npub):
		return {"ok": false, "status": REJECT_UNKNOWN_ACTOR}
	var sheet: Dictionary = characters[npub]
	var spec: Dictionary = {}
	var source = ""
	var race_sig: Dictionary = BASE_RACES[str(sheet["race_id"])]["signature_active"]
	if str(race_sig.get("ability_id", "")) == ability_id:
		spec = race_sig
		source = "race"
	else:
		var sub_sig: Dictionary = SUBRACES[_normalize_subrace(str(sheet["subrace_id"]))].get("signature_active", {})
		if not sub_sig.is_empty() and str(sub_sig.get("ability_id", "")) == ability_id:
			spec = sub_sig
			source = "subrace"
	if spec.is_empty():
		return {"ok": false, "status": "rejected_unknown_ability", "ability_id": ability_id,
			"reason": "Only race/subrace signature actives exist; classes have no actives in v1."}
	if not cooldowns.has(npub):
		cooldowns[npub] = {}
	var remaining = float(cooldowns[npub].get(ability_id, 0.0))
	if remaining > 0.0:
		return {"ok": false, "status": "rejected_on_cooldown", "ability_id": ability_id,
			"remaining_sec": remaining}
	var cd = float(spec.get("cooldown_sec", 0.0))
	cooldowns[npub][ability_id] = cd
	return {"ok": true, "status": "triggered", "ability_id": ability_id,
		"name": str(spec.get("name", ability_id)), "source": source,
		"resource_type": "none", "resource_cost": 0,
		"cooldown_applied_sec": cd, "power_mult": 1.0,
		"time_of_day": _normalize_time_of_day(time_of_day),
		"keybind_hint": spec.get("keybind_hint", {}).duplicate(true)}


func tick_cooldowns(delta_sec: float) -> void:
	if delta_sec <= 0.0:
		return
	for npub in cooldowns.keys():
		var cd_map: Dictionary = cooldowns[npub]
		for ab_id in cd_map.keys():
			cd_map[ab_id] = maxf(0.0, float(cd_map[ab_id]) - delta_sec)


func get_ability_cooldown(actor_npub: String, ability_id: String) -> float:
	var npub = actor_npub.strip_edges()
	if not cooldowns.has(npub):
		return 0.0
	return float(cooldowns[npub].get(ability_id, 0.0))


func get_all_cooldowns(actor_npub: String) -> Dictionary:
	var npub = actor_npub.strip_edges()
	if not cooldowns.has(npub):
		return {}
	return cooldowns[npub].duplicate(true)


func compute_effective_stats(actor_npub: String, time_of_day: String = "day") -> Dictionary:
	var npub = actor_npub.strip_edges()
	if not characters.has(npub):
		return {}
	var sheet: Dictionary = characters[npub]
	var race: Dictionary = BASE_RACES[str(sheet["race_id"])]
	var sub_id = _normalize_subrace(str(sheet["subrace_id"]))
	var sub: Dictionary = SUBRACES[sub_id]
	var stats: Dictionary = race["stats"].duplicate(true)
	# No mana/energy, no invented class/subrace stat deltas (§4/§10).
	stats["scale"] = float(sub.get("scale", 1.0))
	var passives: Array = []
	for p in race.get("passives", []):
		passives.append(p)
	for p in sub.get("passives", []):
		passives.append(p)
	return {
		"actor_npub": npub,
		"race_id": str(sheet["race_id"]),
		"subrace_id": sub_id,
		"effective_race": effective_race(npub),
		"variant": effective_variant(str(sheet["race_id"]), sub_id),
		"class_id": str(sheet.get("class_id", "")),
		"level": int(sheet.get("level", 1)),
		"time_of_day": _normalize_time_of_day(time_of_day),
		"night_package_active": sub_id != "none" and _is_night(time_of_day),
		"stats": stats,
		"passives": passives,
		"signature_active": race["signature_active"].duplicate(true),
		"subrace_signature_active": sub.get("signature_active", {}).duplicate(true),
	}


func export_character_event(actor_npub: String, event_type: String = "character_upsert", prev_id: String = "", idempotency_key: String = "") -> Dictionary:
	var npub = actor_npub.strip_edges()
	if not characters.has(npub):
		return {"ok": false, "status": REJECT_UNKNOWN_ACTOR}
	var sheet: Dictionary = characters[npub]
	var seq = int(sheet.get("seq", _next_seq()))
	var ts = int(sheet.get("ts", _now_ts()))
	var idem = idempotency_key if not idempotency_key.is_empty() else "%s:%s:%d:%d" % [node_id, npub, seq, ts]
	var payload = {
		"seq": seq, "instance": instance_id, "ts": ts, "type": event_type,
		"prev": prev_id if not prev_id.is_empty() else str(sheet.get("prev", "")),
		"data": {
			"actor_npub": npub,
			"display_name": str(sheet.get("display_name", npub.left(12))),
			"race_id": str(sheet.get("race_id", "human")),
			"subrace_id": _normalize_subrace(str(sheet.get("subrace_id", "none"))),
			"class_id": str(sheet.get("class_id", "")),
			"level": int(sheet.get("level", 1)),
			"xp": int(sheet.get("xp", 0)),
		},
	}
	var event = {
		"id": "%s-%s-%d" % [FED_D_TAG, npub.left(12), seq],
		"kind": FED_KIND, "pubkey": npub, "created_at": ts,
		"tags": [["d", FED_D_TAG], ["t", FED_T_TAG], ["node", node_id],
			["idempotency-key", idem], ["actor-npub", npub]],
		"content": JSON.stringify(payload),
	}
	return {"ok": true, "event": event, "payload": payload}


func import_character_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "status": REJECT_INVALID_EVENT, "reason": "Wrong event kind."}
	var tags_val = event.get("tags", [])
	if typeof(tags_val) != TYPE_ARRAY:
		return {"ok": false, "status": REJECT_INVALID_EVENT, "reason": "Missing tags array."}
	var tags: Array = tags_val
	if _extract_tag(tags, "d") != FED_D_TAG or _extract_tag(tags, "t") != FED_T_TAG:
		return {"ok": false, "status": REJECT_INVALID_EVENT, "reason": "Missing required d/t federation tags."}
	var remote_node = _extract_tag(tags, "node")
	var idem_key = _extract_tag(tags, "idempotency-key")
	var actor_npub = _extract_tag(tags, "actor-npub")
	var ev_id = str(event.get("id", idem_key))
	if idem_key.is_empty() or actor_npub.is_empty():
		return {"ok": false, "status": REJECT_INVALID_EVENT, "reason": "Missing idempotency-key or actor-npub tag."}
	var dedup_key = idem_key
	if _applied_id_set.has(dedup_key):
		return {"ok": false, "status": REJECT_DUPLICATE, "idempotency_key": dedup_key}
	var payload: Dictionary = {}
	var content_val = event.get("content", "")
	if typeof(content_val) == TYPE_DICTIONARY:
		payload = content_val
	elif typeof(content_val) == TYPE_STRING and not str(content_val).is_empty():
		var parsed = JSON.parse_string(str(content_val))
		if typeof(parsed) != TYPE_DICTIONARY:
			return {"ok": false, "status": REJECT_INVALID_EVENT, "reason": "Invalid JSON content."}
		payload = parsed
	else:
		return {"ok": false, "status": REJECT_INVALID_EVENT, "reason": "Empty event content."}
	var data_val = payload.get("data", {})
	if typeof(data_val) != TYPE_DICTIONARY:
		return {"ok": false, "status": REJECT_INVALID_EVENT, "reason": "Missing data object."}
	var data: Dictionary = data_val
	if has_subrace_conflict(data):
		_record_applied_id(dedup_key)
		return {"ok": false, "status": REJECT_SUBRACE_CONFLICT, "actor_npub": actor_npub,
			"reason": "Remote event attempted to assign both vampire and werewolf subraces."}
	var incoming_sub = _normalize_subrace(str(data.get("subrace_id", data.get("subrace", "none"))))
	if not SUBRACES.has(incoming_sub):
		return {"ok": false, "status": REJECT_INVALID_SUBRACE, "subrace_id": incoming_sub}
	var incoming_lww = {"seq": int(payload.get("seq", 0)),
		"ts": int(payload.get("ts", event.get("created_at", 0))),
		"node_id": remote_node, "id": ev_id}
	if not _is_lww_newer(incoming_lww, _lww_state.get(actor_npub, {})):
		_record_applied_id(dedup_key)
		return {"ok": false, "status": REJECT_STALE_LWW, "actor_npub": actor_npub}
	if characters.has(actor_npub):
		var cur_sub = _normalize_subrace(str(characters[actor_npub].get("subrace_id", "none")))
		if cur_sub in SUBRACES[incoming_sub].get("exclusive_with", []) and not bool(data.get("cleansed_first", false)):
			_record_applied_id(dedup_key)
			return {"ok": false, "status": REJECT_SUBRACE_CONFLICT, "actor_npub": actor_npub,
				"current_subrace": cur_sub, "requested_subrace": incoming_sub,
				"reason": "Remote event cannot overwrite %s with %s without curing first." % [cur_sub, incoming_sub]}
	var raw_race = str(data.get("race_id", "human")).strip_edges().to_lower()
	if raw_race == "vampire" or raw_race == "werewolf":
		if incoming_sub == "none":
			incoming_sub = raw_race
		raw_race = "human"
	var rid = normalize_race_id(raw_race)
	if rid.is_empty():
		return {"ok": false, "status": "rejected_invalid_race", "race_id": raw_race}
	_record_migration(actor_npub, "race_id", raw_race, rid)
	var raw_class = str(data.get("class_id", "")).strip_edges().to_lower()
	var cid = normalize_class_id(raw_class)
	if not raw_class.is_empty() and cid.is_empty():
		return {"ok": false, "status": "rejected_invalid_class", "class_id": raw_class}
	_record_migration(actor_npub, "class_id", raw_class, cid)
	var sheet = {
		"actor_npub": actor_npub,
		"display_name": str(data.get("display_name", actor_npub.left(12))),
		"race_id": rid, "race_locked": true,
		"subrace_id": incoming_sub,
		"class_id": cid, "class_pick_made": not cid.is_empty(),
		"level": max(1, int(data.get("level", 1))),
		"xp": max(0, int(data.get("xp", 0))),
		"seq": int(incoming_lww["seq"]), "ts": int(incoming_lww["ts"]),
		"prev": str(payload.get("prev", "")), "node_id": remote_node,
	}
	characters[actor_npub] = sheet
	if not cooldowns.has(actor_npub):
		cooldowns[actor_npub] = {}
	_lww_state[actor_npub] = incoming_lww
	_record_applied_id(dedup_key)
	return {"ok": true, "status": "imported", "actor_npub": actor_npub, "character": sheet.duplicate(true)}


func build_character_ui_snapshot(actor_npub: String, time_of_day: String = "day") -> Dictionary:
	var npub = actor_npub.strip_edges()
	if not characters.has(npub):
		return {"ok": false, "status": REJECT_UNKNOWN_ACTOR}
	var sheet: Dictionary = characters[npub]
	var race: Dictionary = BASE_RACES[str(sheet["race_id"])]
	var sub_id = _normalize_subrace(str(sheet["subrace_id"]))
	var sub: Dictionary = SUBRACES[sub_id]
	var cid = str(sheet.get("class_id", ""))
	var cls: Dictionary = CLASSES.get(cid, {"id": "", "name": "Unpicked", "role": ""})
	var resolved = compute_effective_stats(npub, time_of_day)
	var ability_cards: Array = []
	for spec in [race["signature_active"], sub.get("signature_active", {})]:
		if spec is Dictionary and not spec.is_empty():
			var ab_id = str(spec["ability_id"])
			var rem = get_ability_cooldown(npub, ab_id)
			ability_cards.append({"ability_id": ab_id, "name": str(spec["name"]),
				"cooldown_sec": float(spec["cooldown_sec"]), "remaining_sec": rem,
				"ready": rem <= 0.0, "resource_type": "none", "resource_cost": 0,
				"power_mult": 1.0, "cooldown_mult": 1.0,
				"keybind_hint": spec.get("keybind_hint", {}).duplicate(true)})
	return {
		"ok": true, "actor_npub": npub,
		"display_name": str(sheet.get("display_name", npub.left(12))),
		"race": {"id": str(race["id"]), "name": str(race["name"]), "title": str(race["title"]),
			"pros": race["pros"].duplicate(), "cons": race["cons"].duplicate(),
			"permanent": true},
		"subrace": {"id": str(sub["id"]), "name": str(sub["name"]),
			"exclusive_with": sub.get("exclusive_with", []).duplicate(),
			"scale": float(sub.get("scale", 1.0))},
		"effective_race": effective_race(npub),
		"variant": effective_variant(str(sheet["race_id"]), sub_id),
		"class": {"id": str(cls["id"]), "name": str(cls["name"]), "role": str(cls["role"]),
			"actives_v1": false, "switch_fee": CLASS_SWITCH_FEE},
		"level": int(sheet.get("level", 1)),
		"time_of_day": _normalize_time_of_day(time_of_day),
		"effective_stats": resolved.get("stats", {}),
		"passives": resolved.get("passives", []),
		"abilities": ability_cards,
		"controls": {"kbm_open": "C", "controller_open": "View/Select",
			"drop_key": DROP_KEY, "controller_drop": "D-Pad Down",
			"director_autorun_default": DIRECTOR_AUTORUN_DEFAULT},
	}


func to_dict() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION, "module": MODULE_ID,
		"node_id": node_id, "instance_id": instance_id,
		"seq_counter": _seq_counter,
		"characters": characters.duplicate(true),
		"cooldowns": cooldowns.duplicate(true),
		"lww_state": _lww_state.duplicate(true),
		"applied_ids": _applied_ids.duplicate(),
		"migrations": migrations.duplicate(true),
	}


func from_dict(data: Dictionary) -> void:
	node_id = str(data.get("node_id", DEFAULT_NODE_ID))
	instance_id = str(data.get("instance_id", "default"))
	_seq_counter = int(data.get("seq_counter", 0))
	characters = {}
	cooldowns = {}
	_lww_state = {}
	_applied_ids = []
	_applied_id_set = {}
	migrations = []
	var mig_val = data.get("migrations", [])
	if typeof(mig_val) == TYPE_ARRAY:
		migrations = mig_val.duplicate(true)
	var chars_val = data.get("characters", {})
	if typeof(chars_val) == TYPE_DICTIONARY:
		for npub in chars_val.keys():
			if typeof(chars_val[npub]) != TYPE_DICTIONARY:
				continue
			var sheet: Dictionary = (chars_val[npub] as Dictionary).duplicate(true)
			if has_subrace_conflict(sheet):
				continue
			var actor = str(npub)
			var raw_race = str(sheet.get("race_id", "human")).strip_edges().to_lower()
			var sub_id = _normalize_subrace(str(sheet.get("subrace_id", "none")))
			if raw_race == "vampire" or raw_race == "werewolf":
				if sub_id == "none":
					sub_id = raw_race
				raw_race = "human"
			var rid = normalize_race_id(raw_race)
			if rid.is_empty():
				# Unknown legacy race: fall back to human, flagged — never crash a load.
				_record_migration(actor, "race_id", raw_race, "human")
				rid = "human"
			else:
				_record_migration(actor, "race_id", raw_race, rid)
			var raw_class = str(sheet.get("class_id", "")).strip_edges().to_lower()
			var cid = normalize_class_id(raw_class)
			if not raw_class.is_empty() and cid.is_empty():
				# Unknown legacy class: unpick (free first pick), flagged.
				_record_migration(actor, "class_id", raw_class, "")
			else:
				_record_migration(actor, "class_id", raw_class, cid)
			if not SUBRACES.has(sub_id):
				sub_id = "none"
			sheet["actor_npub"] = actor
			sheet["race_id"] = rid
			sheet["race_locked"] = bool(sheet.get("race_locked", true))
			sheet["subrace_id"] = sub_id
			sheet["class_id"] = cid
			sheet["class_pick_made"] = bool(sheet.get("class_pick_made", not cid.is_empty())) and not cid.is_empty()
			characters[actor] = sheet
	var cd_val = data.get("cooldowns", {})
	if typeof(cd_val) == TYPE_DICTIONARY:
		cooldowns = cd_val.duplicate(true)
	var lww_val = data.get("lww_state", {})
	if typeof(lww_val) == TYPE_DICTIONARY:
		_lww_state = lww_val.duplicate(true)
	var ids_val = data.get("applied_ids", [])
	if typeof(ids_val) == TYPE_ARRAY:
		for item in ids_val:
			_record_applied_id(str(item))


static func selftest() -> Array:
	var failures: Array = []
	var _script = load("res://scripts/races_classes.gd")
	var rc = _script.new("argutara", "selftest")

	# Locked rosters: 10 base races + vampire/werewolf subrace slot, 20 classes (§10).
	if rc.get_base_races().size() != 10:
		failures.append("expected_10_named_base_races")
	for rid in ["human", "elf", "dwarf", "orc", "halfling", "tiefling", "merfolk", "demon", "aarakocra", "treant"]:
		if not rc.get_base_races().has(rid):
			failures.append("missing_locked_race_" + rid)
	if rc.get_base_races().has("halffolk") or rc.get_base_races().has("ashenborn"):
		failures.append("invented_race_still_in_catalog")
	if rc.get_base_races().has("vampire") or rc.get_base_races().has("werewolf"):
		failures.append("subrace_must_not_be_base_race")
	if rc.get_classes().size() != 20:
		failures.append("expected_20_locked_classes")
	for cid in ["warrior", "paladin", "hunter", "rogue", "priest", "death_knight", "shaman",
			"mage", "warlock", "monk", "druid", "demon_hunter", "evoker", "barbarian",
			"sorcerer", "necromancer", "witch_doctor", "spiritborn", "crusader", "wizard"]:
		if not rc.get_classes().has(cid):
			failures.append("missing_locked_class_" + cid)
	for cid in ["warden", "ranger", "smith", "arcanist", "skirmisher", "envoy"]:
		if rc.get_classes().has(cid):
			failures.append("invented_class_still_in_catalog_" + cid)
	# HP 12-26 scale, no mana anywhere, no class actives in v1.
	for rid in rc.get_base_races().keys():
		var r = rc.get_base_races()[rid]
		var hp = int(r["stats"]["max_hp"])
		if hp < 12 or hp > 26:
			failures.append("race_hp_off_plugin_scale_" + rid)
		if r["stats"].has("max_mana") or str(r["signature_active"]["resource_type"]) != "none":
			failures.append("mana_present_" + rid)
		if r["pros"].is_empty() or r["cons"].is_empty():
			failures.append("informed_pick_data_missing_" + rid)
	if int(rc.get_base_races()["aarakocra"]["stats"]["max_hp"]) != 12:
		failures.append("aarakocra_hp_must_be_12")
	if int(rc.get_base_races()["orc"]["stats"]["max_hp"]) != 26:
		failures.append("orc_hp_must_be_26")
	for cid in rc.get_classes().keys():
		if not rc.get_class_abilities(cid).is_empty():
			failures.append("class_actives_must_not_exist_v1_" + cid)

	var npub = "npub1selftestcharacter0001"
	var reg = rc.register_character(npub, "treant", "", {"display_name": "Kaelen"})
	if not bool(reg.get("ok", false)):
		failures.append("register_character_failed")
	# First class pick free; switch needs 500 to a named recipient (no burn).
	var first = rc.set_class(npub, "druid")
	if not bool(first.get("ok", false)) or int(first.get("fee", -1)) != 0:
		failures.append("first_class_pick_must_be_free")
	var no_recip = rc.set_class(npub, "mage")
	if bool(no_recip.get("ok", true)) or str(no_recip.get("status", "")) != "rejected_fee_recipient_required":
		failures.append("class_switch_without_recipient_must_reject")
	var unpaid = rc.set_class(npub, "mage", {"fee_recipient": "guild_treasury"})
	if bool(unpaid.get("ok", true)) or str(unpaid.get("status", "")) != "rejected_fee_unpaid":
		failures.append("class_switch_unpaid_must_reject")
	var wallets = {npub: 600, "guild_treasury": 100}
	var paid = rc.set_class(npub, "mage", {"fee_recipient": "guild_treasury", "wallets": wallets})
	if not bool(paid.get("ok", false)) or int(wallets[npub]) != 100 or int(wallets["guild_treasury"]) != 600:
		failures.append("class_switch_fee_transfer_failed")
	# Race permanent: plain set rejects, admin set works.
	var perm = rc.set_race(npub, "elf")
	if bool(perm.get("ok", true)) or str(perm.get("status", "")) != "rejected_race_permanent":
		failures.append("race_must_be_permanent")
	var admin = rc.set_race(npub, "elf", {"admin": true})
	if not bool(admin.get("ok", false)):
		failures.append("admin_race_set_failed")

	# Signature active: cooldown-only, no resource.
	var trig = rc.trigger_ability(npub, "entangle", "night", {})
	if not bool(trig.get("ok", false)) or int(trig.get("resource_cost", -1)) != 0:
		failures.append("signature_active_failed")
	if float(trig.get("cooldown_applied_sec", 0.0)) != 60.0:
		failures.append("entangle_cooldown_must_be_60")
	var cd_before = rc.get_ability_cooldown(npub, "entangle")
	rc.tick_cooldowns(2.0)
	if not (rc.get_ability_cooldown(npub, "entangle") < cd_before):
		failures.append("cooldown_tick_failed")
	if bool(rc.trigger_ability(npub, "fireball", "day", {}).get("ok", true)):
		failures.append("class_active_must_not_trigger")

	# Subrace single slot, mutual exclusion, werewolf scale 2.0, effective race.
	if not bool(rc.apply_subrace(npub, "vampire").get("ok", false)):
		failures.append("apply_vampire_failed")
	var conflict_local = rc.apply_subrace(npub, "werewolf")
	if bool(conflict_local.get("ok", true)) or str(conflict_local.get("status", "")) != "rejected_subrace_conflict":
		failures.append("local_vampire_werewolf_conflict_not_rejected")
	if rc.effective_race(npub) != "vampire":
		failures.append("effective_race_must_be_subrace")
	if not bool(rc.cure_subrace(npub, "shrine_ritual").get("ok", false)):
		failures.append("cure_subrace_failed")
	if not bool(rc.apply_subrace(npub, "werewolf").get("ok", false)):
		failures.append("apply_werewolf_after_cure_failed")
	var wolf_stats = rc.compute_effective_stats(npub, "night")
	if float(wolf_stats["stats"]["scale"]) != 2.0:
		failures.append("werewolf_scale_must_be_2_0")
	if wolf_stats["stats"].has("max_mana"):
		failures.append("effective_stats_must_not_have_mana")

	# UI snapshot: drop=G, Director OFF.
	var snap = rc.build_character_ui_snapshot(npub, "night")
	if not bool(snap.get("ok", false)):
		failures.append("ui_snapshot_failed")
	if str(snap["controls"]["drop_key"]) != "G":
		failures.append("drop_key_mismatch")
	if bool(snap["controls"]["director_autorun_default"]):
		failures.append("director_autorun_must_default_false")

	# Legacy migration on load: halffolk->halfling, ashenborn->human, warden->warrior.
	var rc_legacy = _script.new()
	rc_legacy.from_dict({"characters": {
		"npub1legacy1": {"race_id": "halffolk", "class_id": "ranger", "subrace_id": "none"},
		"npub1legacy2": {"race_id": "ashenborn", "class_id": "warden", "subrace_id": "none"},
		"npub1legacy3": {"race_id": "vampire", "class_id": "arcanist", "subrace_id": "none"},
	}})
	if str(rc_legacy.get_character("npub1legacy1").get("race_id", "")) != "halfling":
		failures.append("legacy_halffolk_must_map_halfling")
	if str(rc_legacy.get_character("npub1legacy2").get("race_id", "")) != "human":
		failures.append("legacy_ashenborn_must_map_human")
	if str(rc_legacy.get_character("npub1legacy2").get("class_id", "")) != "warrior":
		failures.append("legacy_warden_must_map_warrior")
	var leg3 = rc_legacy.get_character("npub1legacy3")
	if str(leg3.get("race_id", "")) != "human" or str(leg3.get("subrace_id", "")) != "vampire":
		failures.append("legacy_vampire_race_must_route_base_plus_subrace")
	if rc_legacy.migrations.is_empty():
		failures.append("legacy_migrations_must_be_recorded")

	# Federation export/import + remote conflict rejection.
	var exp = rc.export_character_event(npub, "character_upsert")
	if not bool(exp.get("ok", false)):
		failures.append("export_event_failed")
	var rc2 = _script.new("hybrid", "selftest")
	if not bool(rc2.import_character_event(exp["event"]).get("ok", false)):
		failures.append("import_event_failed")
	if str(rc2.import_character_event(exp["event"]).get("status", "")) != "rejected_duplicate":
		failures.append("dedup_failed")
	var bad_event = {
		"id": "bad-conflict-1", "kind": 30078, "pubkey": "npub1badconflict0002",
		"created_at": 1700000100,
		"tags": [["d", "argutara-characters"], ["t", "argutus-fed"], ["node", "vanilla"],
			["idempotency-key", "idem-bad-conflict-1"], ["actor-npub", "npub1badconflict0002"]],
		"content": JSON.stringify({"seq": 5, "instance": "selftest", "ts": 1700000100,
			"type": "character_upsert", "prev": "",
			"data": {"actor_npub": "npub1badconflict0002", "race_id": "human",
				"class_id": "warrior", "subrace_id": "vampire",
				"secondary_subrace": "werewolf"}}),
	}
	var bad_imp = rc2.import_character_event(bad_event)
	if bool(bad_imp.get("ok", true)) or str(bad_imp.get("status", "")) != "rejected_subrace_conflict":
		failures.append("remote_conflict_not_rejected")

	# JSON roundtrip.
	var parsed = JSON.parse_string(JSON.stringify(rc.to_dict()))
	var rc3 = _script.new()
	rc3.from_dict(parsed)
	if not rc3.has_character(npub):
		failures.append("serialization_roundtrip_failed")
	return failures
