class_name ArgutusSystems
extends RefCounted
## Argutus depth systems (Slice 14): governed NPC citizens, companies,
## Faction Director, mercenaries, races, faith, justice, crown,
## tournaments, MMO classes, federation wallet/trends, social/QoL state.
## Pure state machines ticked by main.gd; server-authoritative when hosted.
## Rules carried from Tyler's plugins (docs/PLUGIN_SCOPE.md):
## no burned money, uniform tax by government, unitary factions.

const TAX_RATES := {
	"fascist": 10, "monarchy": 5, "junta": 5, "theocracy": 5,
	"feudal": 5, "technocracy": 5, "republic": 5, "collective": 5,
	"oligarchy": 1, "anarchist": 0, "warband": 0, "wilderness": 0,
}

const RACES := {
	"human": {"hp": 20, "speed": 1.0, "xp": 1.25, "active": "RALLY"},
	"elf": {"hp": 18, "speed": 1.10, "xp": 1.0, "active": "ENTANGLE"},
	"dwarf": {"hp": 24, "speed": 0.92, "xp": 1.0, "active": "STONEFORM"},
	"orc": {"hp": 26, "speed": 1.0, "xp": 0.75, "active": "WAR CRY"},
	"halfling": {"hp": 18, "speed": 1.0, "xp": 1.0, "active": "VANISH"},
	"tiefling": {"hp": 20, "speed": 1.0, "xp": 1.0, "active": "INFERNO"},
	"merfolk": {"hp": 20, "speed": 1.0, "xp": 1.0, "active": "TIDAL SURGE"},
	"demon": {"hp": 22, "speed": 1.0, "xp": 1.0, "active": "FLAME LEAP"},
	"aarakocra": {"hp": 12, "speed": 1.0, "xp": 1.0, "active": "DIVE BOMB"},
	"treant": {"hp": 22, "speed": 0.95, "xp": 1.0, "active": "BLOOM"},
}
const SUBRACES := ["", "vampire", "werewolf"] # one slot, mutually exclusive

const MMO_CLASSES := {
	"warrior": {"role": "tank", "ability": "Shieldwall"},
	"ranger": {"role": "ranged", "ability": "Volley"},
	"sorcerer": {"role": "caster", "ability": "Hexbolt"},
	"engineer": {"role": "support", "ability": "Overcharge"},
	"cleric": {"role": "healer", "ability": "Mend"},
	"rogue": {"role": "burst", "ability": "Ambush"},
}

const FAITH_TENETS := ["Undeath", "Harvest", "War", "Wealth", "Knowledge",
	"Sea", "Sun", "Darkness", "Craft", "Death"]

var citizens: Array = [] # {name, job, village, morale, faith, wage, employer}
var companies: Dictionary = {} # name -> {treasury, owner, employees:[idx]}
var factions: Dictionary = {} # name -> {government, treasury, legitimacy, subjects:[]}
var faiths: Dictionary = {} # name -> {tenets:[a,b], founder, stance}
var cases: Array = [] # justice: {accused, charge, evidence, status, sentence}
var tournaments: Array = [] # {host, purse, entrants:[], champion}
var wallet: Dictionary = {} # npub -> coins (shared across worlds)
var ledger: Array = [] # append-only money movements, named recipients
var trend_window: Dictionary = {} # item -> {volume, direction}
var player_race := "human"
var player_subrace := ""
var player_class := "warrior"
var class_level := 1
var class_xp := 0
var director_log: Array = []
var rng := RandomNumberGenerator.new()

func _init() -> void:
	rng.seed = 20261218
	factions["Argutus"] = {"government": "monarchy", "treasury": 5000,
		"legitimacy": 50, "subjects": []}
	faiths["The Pine Covenant"] = {"tenets": ["Harvest", "Craft"],
		"founder": "seeded", "stance": "proselytizing"}
	faiths["The Hollow Choir"] = {"tenets": ["Undeath", "Darkness"],
		"founder": "seeded", "stance": "insular"}

static func tax_rate(government: String) -> int:
	return int(TAX_RATES.get(government.to_lower(), 0))

func move_money(from_key: String, to_key: String, amount: int,
		reason: String) -> bool:
	# No burned money: every coin lands in a named purse or the move fails.
	if amount <= 0:
		return false
	if int(wallet.get(from_key, 0)) < amount:
		return false
	wallet[from_key] = int(wallet[from_key]) - amount
	wallet[to_key] = int(wallet.get(to_key, 0)) + amount
	ledger.append({"from": from_key, "to": to_key, "amount": amount,
		"reason": reason})
	return true

func taxed_purchase(buyer: String, seller: String, faction_name: String,
		price: int) -> Dictionary:
	# Uniform tax by government type; tax -> faction treasury, rest -> seller.
	var gov := str(factions.get(faction_name, {}).get("government", "anarchist"))
	var tax := price * tax_rate(gov) / 100
	if int(wallet.get(buyer, 0)) < price:
		return {"ok": false, "reason": "insufficient funds"}
	wallet[buyer] = int(wallet[buyer]) - price
	wallet[seller] = int(wallet.get(seller, 0)) + (price - tax)
	if factions.has(faction_name):
		factions[faction_name]["treasury"] = \
			int(factions[faction_name]["treasury"]) + tax
	ledger.append({"from": buyer, "to": seller, "amount": price - tax,
		"reason": "purchase"})
	if tax > 0:
		ledger.append({"from": buyer, "to": "faction:" + faction_name,
			"amount": tax, "reason": "tax %s %d%%" % [gov, tax_rate(gov)]})
	return {"ok": true, "tax": tax, "seller_got": price - tax}

func spawn_citizens(village: String, count: int) -> int:
	var jobs := ["farmer", "smith", "priest", "guard", "merchant",
		"miner", "baker", "scribe"]
	var names := ["Maren", "Tomas", "Ilsa", "Brand", "Odette", "Caspar",
		"Runa", "Felix", "Agnes", "Lorenz", "Mira", "Hob"]
	for i in count:
		citizens.append({
			"name": names[(citizens.size() + i) % names.size()],
			"job": jobs[i % jobs.size()], "village": village,
			"morale": 60, "faith": "The Pine Covenant",
			"wage": 5, "employer": "", "schedule": "work",
		})
	return count

func citizen_schedule(hour: float) -> String:
	if hour < 6.0 or hour >= 22.0:
		return "sleep"
	if hour < 8.0:
		return "breakfast"
	if hour < 12.0:
		return "work"
	if hour < 13.0:
		return "lunch"
	if hour < 18.0:
		return "work"
	return "leisure"

func hire_citizen(company: String, citizen_index: int) -> bool:
	if not companies.has(company) or citizen_index < 0 \
			or citizen_index >= citizens.size():
		return false
	if str(citizens[citizen_index]["employer"]) != "":
		return false
	citizens[citizen_index]["employer"] = company
	companies[company]["employees"].append(citizen_index)
	return true

func found_company(name: String, owner: String, capital: int) -> bool:
	if companies.has(name) or int(wallet.get(owner, 0)) < capital:
		return false
	wallet[owner] = int(wallet[owner]) - capital
	companies[name] = {"treasury": capital, "owner": owner, "employees": []}
	ledger.append({"from": owner, "to": "company:" + name,
		"amount": capital, "reason": "founding capital"})
	return true

func director_tick(day: int) -> Array:
	# Faction Director: wages, morale, taxes, mercenary contracts, events.
	# Auto-run is opt-in per Tyler's rule; caller decides whether to tick.
	var events: Array = []
	for company_name in companies:
		var company: Dictionary = companies[company_name]
		for idx in company["employees"].duplicate():
			var wage := int(citizens[idx]["wage"])
			if int(company["treasury"]) >= wage:
				company["treasury"] = int(company["treasury"]) - wage
				var key := "citizen:" + str(citizens[idx]["name"])
				wallet[key] = int(wallet.get(key, 0)) + wage
				citizens[idx]["morale"] = mini(100,
					int(citizens[idx]["morale"]) + 2)
				ledger.append({"from": "company:" + company_name,
					"to": key, "amount": wage, "reason": "daily wage"})
			else:
				citizens[idx]["morale"] = maxi(0,
					int(citizens[idx]["morale"]) - 15)
				if int(citizens[idx]["morale"]) < 25:
					citizens[idx]["employer"] = ""
					company["employees"].erase(idx)
					events.append("%s quit %s (unpaid)" % [
						citizens[idx]["name"], company_name])
	for faction_name in factions:
		var faction: Dictionary = factions[faction_name]
		for subject in faction["subjects"]:
			var tribute := 10
			if factions.has(subject):
				var paid := mini(tribute, int(factions[subject]["treasury"]))
				factions[subject]["treasury"] = \
					int(factions[subject]["treasury"]) - paid
				faction["treasury"] = int(faction["treasury"]) + paid
				ledger.append({"from": "faction:" + subject,
					"to": "faction:" + faction_name, "amount": paid,
					"reason": "crown tribute day %d" % day})
	events.append("Director day %d: %d citizens, %d companies, %d factions" % [
		day, citizens.size(), companies.size(), factions.size()])
	director_log.append_array(events)
	return events

func hire_mercenary(faction_name: String, cost: int) -> Dictionary:
	if not factions.has(faction_name) \
			or int(factions[faction_name]["treasury"]) < cost:
		return {"ok": false}
	factions[faction_name]["treasury"] = \
		int(factions[faction_name]["treasury"]) - cost
	var key := "mercenary:" + faction_name
	wallet[key] = int(wallet.get(key, 0)) + cost
	ledger.append({"from": "faction:" + faction_name, "to": key,
		"amount": cost, "reason": "mercenary contract"})
	return {"ok": true, "strength": cost / 10}

func found_faith(name: String, founder: String, tenet_a: String,
		tenet_b: String) -> bool:
	if faiths.has(name) or tenet_a not in FAITH_TENETS \
			or tenet_b not in FAITH_TENETS or tenet_a == tenet_b:
		return false
	faiths[name] = {"tenets": [tenet_a, tenet_b], "founder": founder,
		"stance": "proselytizing"}
	return true

func file_case(accused: String, charge: String, evidence: int) -> int:
	cases.append({"accused": accused, "charge": charge,
		"evidence": evidence, "status": "open", "sentence": ""})
	return cases.size() - 1

func judge_case(index: int, government: String) -> String:
	# Courts by government; Director fallback is machine-sentenced, capped.
	if index < 0 or index >= cases.size():
		return "no such case"
	var c: Dictionary = cases[index]
	if int(c["evidence"]) < 2:
		c["status"] = "acquitted"
		c["sentence"] = "insufficient evidence"
	elif government == "republic":
		c["status"] = "convicted (jury)"
		c["sentence"] = "fine + restitution"
	elif government == "warband":
		c["status"] = "trial by combat offered"
		c["sentence"] = "champion bout; victory commutes, never acquits"
	elif government == "junta":
		c["status"] = "convicted (court-martial)"
		c["sentence"] = "prison labour"
	else:
		c["status"] = "convicted (MACHINE-SENTENCED)"
		c["sentence"] = "mid-band fine, auto-review"
	return "%s: %s — %s" % [c["accused"], c["status"], c["sentence"]]

func run_tournament(host_faction: String, purse: int,
		entrants: Array) -> Dictionary:
	# Citizen bouts never lethal (R27); champion split 0.25 personal (R29);
	# purse from host treasury, every coin named (no burn).
	if entrants.size() < 2 or not factions.has(host_faction) \
			or int(factions[host_faction]["treasury"]) < purse:
		return {"ok": false}
	factions[host_faction]["treasury"] = \
		int(factions[host_faction]["treasury"]) - purse
	var bracket := entrants.duplicate()
	while bracket.size() > 1:
		var next_round: Array = []
		for i in range(0, bracket.size() - 1, 2):
			next_round.append(bracket[i] if rng.randf() < 0.5
				else bracket[i + 1])
		if bracket.size() % 2 == 1:
			next_round.append(bracket[bracket.size() - 1])
		bracket = next_round
	var champion := str(bracket[0])
	var personal := purse / 4
	wallet["champion:" + champion] = \
		int(wallet.get("champion:" + champion, 0)) + personal
	factions[host_faction]["treasury"] = \
		int(factions[host_faction]["treasury"]) + (purse - personal)
	ledger.append({"from": "faction:" + host_faction,
		"to": "champion:" + champion, "amount": personal,
		"reason": "tournament purse (0.25 personal share)"})
	ledger.append({"from": "faction:" + host_faction,
		"to": "faction:" + host_faction, "amount": purse - personal,
		"reason": "tournament renown fund retained"})
	tournaments.append({"host": host_faction, "purse": purse,
		"entrants": entrants, "champion": champion})
	return {"ok": true, "champion": champion, "personal": personal}

func gain_class_xp(amount: int) -> bool:
	class_xp += int(amount * float(RACES[player_race]["xp"]))
	var needed := class_level * 100
	if class_xp >= needed:
		class_xp -= needed
		class_level += 1
		return true
	return false

func record_trend(item: String, volume: int, bought: bool) -> void:
	# Federation stage 2: bounded trend signals (demand only, money local).
	var entry: Dictionary = trend_window.get(item,
		{"volume": 0, "direction": 0})
	entry["volume"] = mini(1000, int(entry["volume"]) + volume)
	entry["direction"] = clampi(int(entry["direction"]) +
		(1 if bought else -1), -5, 5) # max 5%/window price influence
	trend_window[item] = entry

func trend_report() -> Dictionary:
	return {"app": "argutus-craft", "kind": "trend-report",
		"items": trend_window.duplicate(true)}

func summary() -> String:
	return "Citizens %d · Companies %d · Factions %d · Faiths %d · Cases %d · Tournaments %d · Race %s%s · Class %s Lv%d" % [
		citizens.size(), companies.size(), factions.size(), faiths.size(),
		cases.size(), tournaments.size(), player_race,
		("-" + player_subrace) if player_subrace != "" else "",
		player_class, class_level]
