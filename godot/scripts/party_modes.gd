class_name PartyModes
extends RefCounted

# Slice 9 party modes: shared framework + all 14 modes (Tyler: ALL of
# them). NPC combatants with skill scaling, mixed lobbies fill with
# NPCs, prize-pool economy (entry fees -> pool, named house cut, no
# burned money), dark gothic template levels, level export data packs.
# The match simulation here is the authority model: the Godot host runs
# it live with the player injected; selftest runs NPC-only matches to a
# win condition for every mode.

const MODES := [
	"spleef", "arena", "hunger_games", "bedwars", "parkour", "skywars",
	"build_battle", "tower_defense", "dungeon_rush", "king_of_hill",
	"capture_banner", "murder_mystery", "hide_seek", "race",
]

const MODE_NAMES := {
	"spleef": "Spleef", "arena": "PvP/PvE Arena",
	"hunger_games": "Hunger Games", "bedwars": "Bedwars",
	"parkour": "Parkour", "skywars": "Skywars",
	"build_battle": "Build Battle", "tower_defense": "Tower Defense",
	"dungeon_rush": "Dungeon Rush", "king_of_hill": "King of the Hill",
	"capture_banner": "Capture the Banner",
	"murder_mystery": "Murder Mystery", "hide_seek": "Hide and Seek",
	"race": "Foot Race",
}

# Three original dark-gothic template levels per mode. Layouts are
# authored parameters (size/material/theme), generated procedurally —
# no copied maps or assets.
const LEVELS := {
	"spleef": ["Cathedral Nave", "Frozen Crypt", "Ashen Dome"],
	"arena": ["Gravepit Colosseum", "Thorn Arena", "Ember Ring"],
	"hunger_games": ["Blighted Vale", "Hollowwood", "Sunken Parish"],
	"bedwars": ["Graveyard Isles", "Cathedral Spires", "Drowned Towers"],
	"parkour": ["Crypt Descent", "Rooftop Run", "Chasm Leaps"],
	"skywars": ["Spire Islands", "Floating Tombs", "Storm Perches"],
	"build_battle": ["Gothic Plots", "Shrine Plots", "Keep Plots"],
	"tower_defense": ["Graveyard Lane", "Cathedral Approach", "Bridge of Bones"],
	"dungeon_rush": ["Sunken Crypt", "Emberdeep Gate", "Hollow Warren"],
	"king_of_hill": ["Crown Hill", "Altar Rock", "Banner Mound"],
	"capture_banner": ["Twin Chapels", "Warfield", "Frozen Ford"],
	"murder_mystery": ["Manor of Veils", "Abandoned Abbey", "Night Market"],
	"hide_seek": ["Prop Graveyard", "Cathedral Stores", "Village Dusk"],
	"race": ["Pilgrim Road", "Chasm Sprint", "Rooftop Relay"],
}

static func default_config() -> Dictionary:
	return {"mode": "spleef", "combatants": 8, "npc_skill": 2,
		"entry_fee": 10, "rounds": 1, "size": 1, "loot": 1, "level": 0,
		"teams": false}

static func npc_stats(skill: int) -> Dictionary:
	# Skill 1..5: reaction, accuracy, aggression, gear tier.
	return {
		"reaction": clampf(0.9 - 0.14 * skill, 0.15, 0.9),
		"accuracy": clampf(0.35 + 0.13 * skill, 0.0, 0.97),
		"aggression": clampf(0.3 + 0.15 * skill, 0.0, 1.0),
		"gear": skill,
		"hp": 16 + skill * 2,
		"damage": 2 + skill,
	}

static func make_combatants(config: Dictionary, player_name: String = "") -> Array:
	var count := clampi(int(config.get("combatants", 8)), 2, 24)
	var skill := clampi(int(config.get("npc_skill", 2)), 1, 5)
	var names := ["Ash", "Bram", "Cora", "Dain", "Elowen", "Fen", "Gwen",
		"Haldor", "Isolde", "Joren", "Kael", "Lira", "Maren", "Nils",
		"Odessa", "Perrin", "Quill", "Runa", "Sten", "Tova", "Ulf",
		"Vera", "Wren", "Yara"]
	var combatants: Array = []
	for i in count:
		var is_player := i == 0 and player_name != ""
		combatants.append({
			"name": player_name if is_player else names[i % names.size()],
			"is_player": is_player,
			"team": i % 2 if bool(config.get("teams", false)) else i,
			"hp": 20.0, "alive": true, "score": 0, "kills": 0,
			"pos": Vector2(cos(TAU * i / count), sin(TAU * i / count)) * 14.0,
			"skill": skill, "role": "", "bed": true, "progress": 0.0,
			"found": false, "build_score": 0,
		})
	return combatants

static func prize_split(config: Dictionary, combatant_count: int) -> Dictionary:
	# Entry fees -> prize pool; house cut 5% named to the host/faction
	# treasury. Nothing burned: pool = winner + house exactly.
	var pool := int(config.get("entry_fee", 0)) * combatant_count
	var house := pool * 5 / 100
	return {"pool": pool, "house_cut": house, "winner": pool - house}

static func simulate_match(config: Dictionary, seed_value: int = 12345) -> Dictionary:
	# Deterministic NPC-only match to a win condition (selftest + NPC
	# fill resolution). Live play uses the same rules with the player.
	var mode := str(config.get("mode", "spleef"))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + MODES.find(mode) * 7919
	var combatants := make_combatants(config)
	var stats := npc_stats(int(config.get("npc_skill", 2)))
	var tick := 0
	var zone_radius := 30.0
	var core_hp := 100.0
	var wave := 0
	if mode == "murder_mystery":
		combatants[0]["role"] = "murderer"
		combatants[1]["role"] = "detective"
		for i in range(2, combatants.size()):
			combatants[i]["role"] = "innocent"
	var winner := ""
	while tick < 4000 and winner == "":
		tick += 1
		var alive: Array = combatants.filter(func(c): return c["alive"])
		match mode:
			"spleef", "skywars":
				# Floor/islands shrink; combatants knock each other off.
				for c in alive:
					if rng.randf() < 0.02 + 0.004 * tick * 0.01:
						c["alive"] = false
						c["score"] = tick
				if alive.size() <= 1:
					winner = alive[0]["name"] if alive.size() == 1 else combatants[0]["name"]
			"arena", "hunger_games":
				if mode == "hunger_games":
					zone_radius = maxf(zone_radius - 0.05, 2.0)
					for c in alive:
						if c["pos"].length() > zone_radius:
							c["hp"] -= 0.5
				fight_tick(alive, stats, rng)
				if alive.size() <= 1:
					winner = alive[0]["name"] if alive.size() == 1 else combatants[0]["name"]
			"bedwars":
				for c in alive:
					if c["bed"] and rng.randf() < 0.01:
						c["bed"] = false
				fight_tick(alive, stats, rng)
				for c in combatants:
					if not c["alive"] and c["bed"]:
						c["alive"] = true
						c["hp"] = 20.0
				var standing: Array = combatants.filter(
					func(c): return c["alive"] or c["bed"])
				if standing.size() <= 1:
					winner = standing[0]["name"] if standing.size() == 1 else combatants[0]["name"]
			"parkour", "race":
				for c in alive:
					c["progress"] += rng.randf_range(0.4, 1.0) * (0.7 + 0.1 * int(c["skill"]))
					if c["progress"] >= 100.0:
						winner = c["name"]
						c["score"] = 1000 - tick
			"build_battle":
				for c in alive:
					c["build_score"] += rng.randi_range(0, 3)
				if tick >= 120:
					var best: Dictionary = alive[0]
					for c in alive:
						if int(c["build_score"]) > int(best["build_score"]):
							best = c
					winner = best["name"]
			"tower_defense":
				if tick % 20 == 0:
					wave += 1
					core_hp -= maxf(12.0 - float(alive.size()), 0.0) * rng.randf()
					for c in alive:
						c["score"] += rng.randi_range(1, 5)
				if wave >= 10 or core_hp <= 0.0:
					var best_td: Dictionary = alive[0]
					for c in alive:
						if int(c["score"]) > int(best_td["score"]):
							best_td = c
					winner = best_td["name"] if core_hp > 0.0 else "The Horde"
			"dungeon_rush":
				for c in alive:
					c["progress"] += rng.randf_range(0.2, 0.9)
					c["hp"] -= rng.randf() * 0.15
					if c["hp"] <= 0.0:
						c["alive"] = false
					if c["progress"] >= 60.0 and winner == "":
						winner = c["name"]
				if alive.is_empty():
					winner = "The Dungeon"
			"king_of_hill":
				var holder: Dictionary = alive[rng.randi() % alive.size()]
				holder["score"] += 1
				fight_tick(alive, stats, rng)
				for c in combatants:
					if not c["alive"]:
						c["alive"] = true
						c["hp"] = 20.0
					if int(c["score"]) >= 60:
						winner = c["name"]
			"capture_banner":
				var team_scores := [0, 0]
				for c in alive:
					if rng.randf() < 0.02:
						c["score"] += 1
						team_scores[int(c["team"]) % 2] += 1
				fight_tick(alive, stats, rng)
				for c in combatants:
					if not c["alive"]:
						c["alive"] = true
						c["hp"] = 20.0
				if team_scores[0] >= 3 or team_scores[1] >= 3:
					winner = "Team %s" % ("Ember" if team_scores[0] >= 3 else "Grave")
			"murder_mystery":
				var murderer: Dictionary = combatants[0]
				if murderer["alive"] and rng.randf() < 0.08:
					var victims: Array = alive.filter(
						func(c): return c["role"] != "murderer")
					if not victims.is_empty():
						victims[rng.randi() % victims.size()]["alive"] = false
				if rng.randf() < 0.02 + 0.001 * tick:
					murderer["alive"] = false
				var innocents: Array = combatants.filter(
					func(c): return c["alive"] and c["role"] != "murderer")
				if not murderer["alive"]:
					winner = "Innocents"
				elif innocents.is_empty():
					winner = "Murderer"
			"hide_seek":
				for c in alive:
					if int(c["team"]) != 0 and not c["found"] and rng.randf() < 0.015:
						c["found"] = true
						c["score"] = tick
				var hidden: Array = alive.filter(
					func(c): return int(c["team"]) != 0 and not c["found"])
				if hidden.is_empty():
					winner = "Seeker"
				elif tick >= 600:
					winner = "Hiders"
			_:
				winner = combatants[0]["name"]
	if winner == "":
		# Timeout: highest score wins (never a hung match).
		var best_any: Dictionary = combatants[0]
		for c in combatants:
			if int(c["score"]) > int(best_any["score"]):
				best_any = c
		winner = best_any["name"]
	var split := prize_split(config, combatants.size())
	return {"mode": mode, "winner": winner, "ticks": tick,
		"combatants": combatants, "prize": split,
		"level": LEVELS[mode][int(config.get("level", 0)) % 3]}

static func fight_tick(alive: Array, stats: Dictionary, rng: RandomNumberGenerator) -> void:
	if alive.size() < 2:
		return
	for c in alive:
		if rng.randf() < float(stats["aggression"]) * 0.5:
			var target: Dictionary = alive[rng.randi() % alive.size()]
			if target == c:
				continue
			if rng.randf() < float(stats["accuracy"]):
				target["hp"] -= float(stats["damage"]) * rng.randf_range(0.6, 1.4)
				if target["hp"] <= 0.0 and target["alive"]:
					target["alive"] = false
					c["kills"] += 1
					c["score"] += 10

# Level editor/export: data-pack JSON, modding-first sharing.
static func export_level(level: Dictionary) -> String:
	return JSON.stringify({"format": "argutus-party-level", "version": 1,
		"mode": level.get("mode", "arena"), "name": level.get("name", "Untitled"),
		"author_npub": level.get("author_npub", ""),
		"blocks": level.get("blocks", []),
		"spawns": level.get("spawns", [])})

static func import_level(text: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	if str(parsed.get("format", "")) != "argutus-party-level":
		return {}
	return parsed
