class_name VillageExpansion
extends RefCounted
## Village growth + government building styles.
##
## Argutara is the standalone version of Tyler's Argutus plugins:
## this mirrors the plugin town-planner design (docs/PLUGIN_SCOPE.md
## slice 5): shrine -> temple -> cathedral tiers, market, barracks,
## mill, smith, farm, service desks, beds/housing capacity gating
## arrivals, population tiers, treasury/upkeep rails with no
## conjuring (construction is paid from the village treasury to
## named builder citizens — no burned money), village founding
## geography only (villagers are not converted), Director opt-in
## default OFF for player factions (NPC villages expand on their
## own; a player-owned village expands only when its owner opts in).
##
## Each of the 11 locked governments builds in its own style:
## palette blocks, wall/roof heights, and a building priority order
## that reflects the government identity in PLUGIN_SCOPE.md (a
## theocracy raises its temple first, a warband its barracks, an
## oligarchy its market, an anarchist association housing and farms
## with no civic monument at all).
##
## Growth is a pure state machine: tick_day() advances population
## toward housing capacity and starts the next planned building
## when population and treasury allow. State serializes to plain
## dictionaries (federation-friendly stable ids). site_gen.gd stamps
## the generated buildings with the government palette today; the
## tick is driven by main.gd's world clock.

# Block ids mirror main.gd / site_gen.gd.
const B_LOG := 4
const B_PLANKS := 7
const B_COBBLE := 9
const B_DARK_LOG := 16
const B_FROSTSTONE := 25
const B_ASHSTONE := 26
const B_MOSSSTONE := 27
const B_GRAVESLATE := 28
const B_STONE_BRICKS := 74
const B_MOSSY_BRICKS := 75
const B_DARK_PLANKS := 78

## Growth stages by population (plugin population tiers).
const STAGES := [
	{"name": "hamlet", "min_pop": 0, "claim_bonus": 0},
	{"name": "village", "min_pop": 10, "claim_bonus": 8},
	{"name": "town", "min_pop": 20, "claim_bonus": 18},
	{"name": "city", "min_pop": 35, "claim_bonus": 32},
	{"name": "capital", "min_pop": 55, "claim_bonus": 50},
]

## Building catalogue: plugin town-planner set. beds = housing
## capacity added; cost = coins paid from treasury to builders;
## min_stage = growth stage that unlocks it; service = desk/service
## the building provides once built.
const BUILDINGS := {
	"house": {"beds": 4, "cost": 120, "min_stage": 0, "service": "housing"},
	"farm": {"beds": 0, "cost": 80, "min_stage": 0, "service": "food"},
	"well": {"beds": 0, "cost": 60, "min_stage": 0, "service": "water"},
	"shrine": {"beds": 0, "cost": 150, "min_stage": 0, "service": "shrine"},
	"market": {"beds": 0, "cost": 300, "min_stage": 1, "service": "market"},
	"smithy": {"beds": 0, "cost": 250, "min_stage": 1, "service": "smith"},
	"mill": {"beds": 0, "cost": 220, "min_stage": 1, "service": "mill"},
	"inn": {"beds": 6, "cost": 280, "min_stage": 1, "service": "inn"},
	"storehouse": {"beds": 0, "cost": 180, "min_stage": 1, "service": "storage"},
	"barracks": {"beds": 8, "cost": 400, "min_stage": 2, "service": "barracks"},
	"temple": {"beds": 0, "cost": 600, "min_stage": 2, "service": "temple"},
	"healer": {"beds": 0, "cost": 320, "min_stage": 2, "service": "healer"},
	"library": {"beds": 0, "cost": 380, "min_stage": 2, "service": "library"},
	"town_hall": {"beds": 0, "cost": 700, "min_stage": 3, "service": "civic"},
	"cathedral": {"beds": 0, "cost": 1500, "min_stage": 3, "service": "cathedral"},
	"keep": {"beds": 10, "cost": 1800, "min_stage": 3, "service": "keep"},
	"guild_hall": {"beds": 0, "cost": 650, "min_stage": 3, "service": "guild"},
	"apartments": {"beds": 12, "cost": 800, "min_stage": 3, "service": "housing"},
}

## Style per government. palette: wall/roof/trim/floor block ids.
## priority: build order after the founding houses/farm/well.
## growth: population growth multiplier (government identity:
## collective member cap +5 and pooled levy grow fast; warband
## claim limit half and no tax grow slow; anarchist no tax but
## voluntary pot only).
const STYLES := {
	"monarchy": {
		"style_name": "royal stone-and-timber",
		"palette": {"wall": B_STONE_BRICKS, "roof": B_DARK_PLANKS,
			"trim": B_LOG, "floor": B_PLANKS},
		"wall_height": 3, "roof_height": 2, "growth": 1.0,
		"priority": ["shrine", "market", "smithy", "inn", "barracks",
			"temple", "town_hall", "keep", "cathedral"],
	},
	"republic": {
		"style_name": "civic brick",
		"palette": {"wall": B_COBBLE, "roof": B_PLANKS,
			"trim": B_STONE_BRICKS, "floor": B_PLANKS},
		"wall_height": 3, "roof_height": 1, "growth": 1.1,
		"priority": ["market", "library", "town_hall", "inn", "mill",
			"healer", "guild_hall", "apartments"],
	},
	"theocracy": {
		"style_name": "temple whitewash and slate",
		"palette": {"wall": B_STONE_BRICKS, "roof": B_GRAVESLATE,
			"trim": B_FROSTSTONE, "floor": B_STONE_BRICKS},
		"wall_height": 4, "roof_height": 2, "growth": 1.0,
		"priority": ["shrine", "temple", "healer", "library",
			"cathedral", "market", "inn"],
	},
	"oligarchy": {
		"style_name": "merchant darkwood",
		"palette": {"wall": B_DARK_PLANKS, "roof": B_GRAVESLATE,
			"trim": B_STONE_BRICKS, "floor": B_DARK_PLANKS},
		"wall_height": 3, "roof_height": 2, "growth": 1.15,
		"priority": ["market", "storehouse", "guild_hall", "inn",
			"apartments", "library", "town_hall"],
	},
	"warband": {
		"style_name": "war-camp rough timber",
		"palette": {"wall": B_LOG, "roof": B_DARK_PLANKS,
			"trim": B_COBBLE, "floor": B_COBBLE},
		"wall_height": 2, "roof_height": 1, "growth": 0.7,
		"priority": ["barracks", "smithy", "storehouse", "shrine",
			"keep", "market"],
	},
	"collective": {
		"style_name": "commune mossstone",
		"palette": {"wall": B_MOSSSTONE, "roof": B_PLANKS,
			"trim": B_LOG, "floor": B_PLANKS},
		"wall_height": 2, "roof_height": 1, "growth": 1.25,
		"priority": ["farm", "mill", "storehouse", "healer",
			"apartments", "library", "market"],
	},
	"fascist": {
		"style_name": "regime ashstone monumental",
		"palette": {"wall": B_ASHSTONE, "roof": B_GRAVESLATE,
			"trim": B_STONE_BRICKS, "floor": B_ASHSTONE},
		"wall_height": 4, "roof_height": 1, "growth": 1.05,
		"priority": ["barracks", "town_hall", "smithy", "market",
			"keep", "apartments"],
	},
	"junta": {
		"style_name": "garrison cobble",
		"palette": {"wall": B_COBBLE, "roof": B_DARK_PLANKS,
			"trim": B_ASHSTONE, "floor": B_COBBLE},
		"wall_height": 3, "roof_height": 1, "growth": 0.9,
		"priority": ["barracks", "smithy", "storehouse", "healer",
			"keep", "market"],
	},
	"anarchist": {
		"style_name": "freehold patchwork",
		"palette": {"wall": B_PLANKS, "roof": B_PLANKS,
			"trim": B_LOG, "floor": B_PLANKS},
		"wall_height": 2, "roof_height": 1, "growth": 0.85,
		"priority": ["farm", "mill", "inn", "library", "healer",
			"market"],
	},
	"feudal": {
		"style_name": "manor stone and dark timber",
		"palette": {"wall": B_COBBLE, "roof": B_DARK_PLANKS,
			"trim": B_DARK_LOG, "floor": B_PLANKS},
		"wall_height": 3, "roof_height": 2, "growth": 1.0,
		"priority": ["shrine", "mill", "smithy", "barracks",
			"temple", "keep", "market"],
	},
	"technocracy": {
		"style_name": "institute froststone",
		"palette": {"wall": B_FROSTSTONE, "roof": B_GRAVESLATE,
			"trim": B_STONE_BRICKS, "floor": B_FROSTSTONE},
		"wall_height": 3, "roof_height": 1, "growth": 1.1,
		"priority": ["library", "mill", "smithy", "healer",
			"guild_hall", "apartments", "market"],
	},
}

const FOUNDING := ["house", "house", "farm", "well"]


static func style_for(government: String) -> Dictionary:
	return STYLES.get(government.to_lower(), STYLES["anarchist"])


static func stage_for_population(population: int) -> int:
	var stage := 0
	for i in STAGES.size():
		if population >= int(STAGES[i]["min_pop"]):
			stage = i
	return stage


static func housing_capacity(buildings: Array) -> int:
	var beds := 0
	for b_v in buildings:
		var kind := str((b_v as Dictionary).get("kind", ""))
		beds += int(BUILDINGS.get(kind, {}).get("beds", 0))
	return beds


## Ordered build plan for a government: founding set, then the
## government priority, with housing interleaved so arrivals are
## never gated by a monument (plugin: beds gate arrivals).
static func build_plan(government: String, target_buildings: int) -> Array:
	var plan: Array = FOUNDING.duplicate()
	var priority: Array = style_for(government)["priority"]
	var pi := 0
	while plan.size() < target_buildings:
		# Every third slot is housing until late stages.
		if plan.size() % 3 == 2:
			plan.append("house")
		elif pi < priority.size():
			plan.append(str(priority[pi]))
			pi += 1
		else:
			plan.append("house")
	return plan


## Fresh expansion state for a generated village site.
static func new_state(site: Dictionary) -> Dictionary:
	var government := str(site.get("government", "anarchist"))
	var buildings: Array = []
	for b_v in site.get("buildings", []):
		buildings.append({"kind": str((b_v as Dictionary).get("kind", "house")),
			"offset": (b_v as Dictionary).get("offset", Vector2i.ZERO),
			"built_day": 0})
	return {
		"village_id": str(site.get("id", "")),
		"government": government,
		"population": int(site.get("population", 6)),
		"treasury": int(site.get("treasury", 0)),
		"buildings": buildings,
		"day": 0,
		# Director opt-in default OFF: NPC villages expand; player
		# villages only when the owner turns it on.
		"auto_expand": not bool(site.get("player_owned", false)),
		"ledger": [],
	}


## Advance one in-game day. Returns events that happened:
## [{type: "arrival"|"built"|"stage_up"|"stalled", ...}].
## Money: construction cost moves treasury -> builder wages in the
## ledger (named recipients, nothing burned). Population only
## grows into free beds; a full village stalls until housing is
## built, exactly like the plugin housing gate.
static func tick_day(state: Dictionary) -> Array:
	var events: Array = []
	state["day"] = int(state["day"]) + 1
	var government := str(state["government"])
	var style := style_for(government)
	var buildings: Array = state["buildings"]
	var capacity := housing_capacity(buildings)
	var population := int(state["population"])
	var stage_before := stage_for_population(population)

	# Arrivals: one household every few days while beds are free,
	# scaled by government growth. Deterministic in (day, village).
	if capacity > population:
		var period := maxi(1, roundi(3.0 / float(style["growth"])))
		if int(state["day"]) % period == 0:
			var arrivals := mini(2, capacity - population)
			state["population"] = population + arrivals
			population += arrivals
			events.append({"type": "arrival", "count": arrivals,
				"population": population})
	elif capacity <= population:
		events.append({"type": "stalled", "reason": "no free beds",
			"population": population, "capacity": capacity})

	# Tax income into the treasury (uniform rate by government;
	# the coin comes from citizens' trade, named in the ledger).
	var tax := _tax_income(government, population)
	if tax > 0:
		state["treasury"] = int(state["treasury"]) + tax
		(state["ledger"] as Array).append({"day": int(state["day"]),
			"from": "citizens", "to": "village_treasury",
			"amount": tax, "reason": "transaction tax"})

	# Construction: next planned building the stage unlocks and
	# the treasury can pay builders for. Housing jumps the queue
	# when the village is full.
	if bool(state.get("auto_expand", true)):
		var stage := stage_for_population(population)
		var plan := build_plan(government, buildings.size() + 4)
		var next_kind := ""
		if capacity <= population:
			next_kind = "house" if stage < 3 else "apartments"
		else:
			for kind_v in plan:
				var kind := str(kind_v)
				if _count_kind(buildings, kind) < _plan_count(plan, kind) \
						and int(BUILDINGS[kind]["min_stage"]) <= stage:
					next_kind = kind
					break
		if next_kind != "":
			var cost := int(BUILDINGS[next_kind]["cost"])
			if int(state["treasury"]) >= cost:
				state["treasury"] = int(state["treasury"]) - cost
				(state["ledger"] as Array).append({
					"day": int(state["day"]),
					"from": "village_treasury", "to": "builder_citizens",
					"amount": cost, "reason": "build " + next_kind})
				buildings.append({"kind": next_kind,
					"offset": _next_offset(buildings),
					"built_day": int(state["day"])})
				events.append({"type": "built", "kind": next_kind,
					"cost": cost,
					"service": str(BUILDINGS[next_kind]["service"])})

	var stage_after := stage_for_population(int(state["population"]))
	if stage_after > stage_before:
		events.append({"type": "stage_up",
			"stage": str(STAGES[stage_after]["name"]),
			"claim_bonus": int(STAGES[stage_after]["claim_bonus"])})
	return events


static func _tax_income(government: String, population: int) -> int:
	# Uniform transaction tax by government (Tyler's table, via
	# ArgutusSystems): daily trade volume scales with population.
	var rates := {"fascist": 10, "monarchy": 5, "junta": 5,
		"theocracy": 5, "feudal": 5, "technocracy": 5, "republic": 5,
		"collective": 5, "oligarchy": 1, "anarchist": 0, "warband": 0}
	var rate := int(rates.get(government.to_lower(), 0))
	return population * rate / 10


static func _count_kind(buildings: Array, kind: String) -> int:
	var n := 0
	for b_v in buildings:
		if str((b_v as Dictionary).get("kind", "")) == kind:
			n += 1
	return n


static func _plan_count(plan: Array, kind: String) -> int:
	var n := 0
	for k_v in plan:
		if str(k_v) == kind:
			n += 1
	return n


## Next building cell on the expanding ring grid (12-block cells,
## same layout site_gen uses), skipping occupied cells.
static func _next_offset(buildings: Array) -> Vector2i:
	var taken := {}
	for b_v in buildings:
		var off: Vector2i = (b_v as Dictionary).get("offset", Vector2i.ZERO)
		taken["%d,%d" % [roundi(off.x / 12.0), roundi(off.y / 12.0)]] = true
	for ring in range(1, 8):
		for gz in range(-ring, ring + 1):
			for gx in range(-ring, ring + 1):
				if maxi(absi(gx), absi(gz)) != ring:
					continue
				if not taken.has("%d,%d" % [gx, gz]):
					return Vector2i(gx * 12, gz * 12)
	return Vector2i.ZERO


static func serialize(state: Dictionary) -> Dictionary:
	var buildings: Array = []
	for b_v in state["buildings"]:
		var b: Dictionary = b_v
		var off: Vector2i = b.get("offset", Vector2i.ZERO)
		buildings.append({"kind": str(b["kind"]),
			"offset": [off.x, off.y],
			"built_day": int(b.get("built_day", 0))})
	return {"village_id": str(state["village_id"]),
		"government": str(state["government"]),
		"population": int(state["population"]),
		"treasury": int(state["treasury"]),
		"day": int(state["day"]),
		"auto_expand": bool(state.get("auto_expand", true)),
		"buildings": buildings, "ledger": state["ledger"]}


static func deserialize(data: Dictionary) -> Dictionary:
	var buildings: Array = []
	for b_v in data.get("buildings", []):
		var b: Dictionary = b_v
		var off: Array = b.get("offset", [0, 0])
		buildings.append({"kind": str(b["kind"]),
			"offset": Vector2i(int(off[0]), int(off[1])),
			"built_day": int(b.get("built_day", 0))})
	return {"village_id": str(data.get("village_id", "")),
		"government": str(data.get("government", "anarchist")),
		"population": int(data.get("population", 0)),
		"treasury": int(data.get("treasury", 0)),
		"day": int(data.get("day", 0)),
		"auto_expand": bool(data.get("auto_expand", true)),
		"buildings": buildings, "ledger": data.get("ledger", [])}


static func selftest() -> Array:
	var failures: Array = []
	# Every government has a distinct style and a valid plan.
	var style_names := {}
	for gov in STYLES:
		var style: Dictionary = STYLES[gov]
		if style_names.has(str(style["style_name"])):
			failures.append("duplicate style for " + gov)
		style_names[str(style["style_name"])] = true
		for kind_v in style["priority"]:
			if not BUILDINGS.has(str(kind_v)):
				failures.append(gov + " priority unknown building " + str(kind_v))
	if STYLES.size() != 11:
		failures.append("eleven governments styled")
	# Theocracy builds temple before market; warband barracks first;
	# anarchist never plans a civic monument.
	var theo := build_plan("theocracy", 14)
	if theo.find("temple") < 0 or theo.find("temple") > theo.find("market"):
		failures.append("theocracy temple before market")
	var war := build_plan("warband", 10)
	if war.find("barracks") < 0:
		failures.append("warband plans barracks")
	var free := build_plan("anarchist", 16)
	if free.has("town_hall") or free.has("keep") or free.has("cathedral"):
		failures.append("anarchist plans no monument")
	# Housing gates arrivals: full village stalls, no growth.
	var site := {"id": "village:9,9", "government": "monarchy",
		"population": 8, "treasury": 0,
		"buildings": [{"kind": "house", "offset": Vector2i(12, 0)},
			{"kind": "house", "offset": Vector2i(-12, 0)}]}
	var state := new_state(site)
	for _i in 10:
		tick_day(state)
	if int(state["population"]) != 8:
		failures.append("population gated by beds")
	# Treasury pays builders, nothing burned: ledger balances.
	var rich := new_state({"id": "village:1,1", "government": "theocracy",
		"population": 24, "treasury": 5000,
		"buildings": [{"kind": "house", "offset": Vector2i(12, 0)},
			{"kind": "house", "offset": Vector2i(-12, 0)},
			{"kind": "house", "offset": Vector2i(0, 12)},
			{"kind": "house", "offset": Vector2i(0, -12)},
			{"kind": "house", "offset": Vector2i(12, 12)},
			{"kind": "house", "offset": Vector2i(-12, 12)},
			{"kind": "shrine", "offset": Vector2i(12, -12)}]})
	var built_kinds: Array = []
	for _i in 60:
		for ev_v in tick_day(rich):
			if str((ev_v as Dictionary)["type"]) == "built":
				built_kinds.append(str((ev_v as Dictionary)["kind"]))
	if built_kinds.is_empty():
		failures.append("village expands over time")
	var ledger_in := 0
	var ledger_out := 0
	for entry_v in rich["ledger"]:
		var entry: Dictionary = entry_v
		if str(entry["to"]) == "village_treasury":
			ledger_in += int(entry["amount"])
		if str(entry["from"]) == "village_treasury":
			ledger_out += int(entry["amount"])
			if str(entry["to"]) == "":
				failures.append("construction payment names recipient")
	if 5000 + ledger_in - ledger_out != int(rich["treasury"]):
		failures.append("treasury ledger balances, no burned money")
	if int(rich["population"]) <= 24:
		failures.append("population grows into new beds")
	# Player-owned village: Director OFF, no auto expansion.
	var owned := new_state({"id": "village:2,2", "government": "republic",
		"population": 30, "treasury": 9000, "player_owned": true,
		"buildings": [{"kind": "house", "offset": Vector2i(12, 0)}]})
	var before := (owned["buildings"] as Array).size()
	for _i in 30:
		tick_day(owned)
	if (owned["buildings"] as Array).size() != before:
		failures.append("player village does not auto-expand (Director OFF)")
	# Serialize round-trip.
	var round_trip := deserialize(serialize(rich))
	if int(round_trip["population"]) != int(rich["population"]) \
			or (round_trip["buildings"] as Array).size() \
				!= (rich["buildings"] as Array).size():
		failures.append("expansion state round-trips")
	# Stage thresholds.
	if stage_for_population(9) != 0 or stage_for_population(10) != 1 \
			or stage_for_population(55) != 4:
		failures.append("stage thresholds")
	return failures
