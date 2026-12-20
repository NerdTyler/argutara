class_name Extras
extends RefCounted

# Mobile/extras/vehicles logic (Tyler rulings): seasons/weather,
# achievements, vehicle roster machine+magic parity, component damage
# consequences (sink/fall/lift-loss/flood/disable), multiblock assembly.

const SEASONS := ["Spring", "Summer", "Autumn", "Winter"]
const ACHIEVEMENTS := [
	["first_steps", "First Steps", "Join a world"],
	["timber", "Timber", "Break a log"],
	["stone_age", "Stone Age", "Craft a stone pickaxe"],
	["farmer", "Farmer", "Harvest a crop"],
	["breeder", "Breeder", "Breed two animals"],
	["cursed", "Cursed Path", "Breed monsters by cursed sorcery"],
	["engineer", "Engineer", "Power a machine network"],
	["geneticist", "Geneticist", "Splice in a genetics lab"],
	["villager_friend", "Village Friend", "Trade with a villager"],
	["dungeon_delver", "Dungeon Delver", "Loot a dungeon chest"],
	["party_winner", "Party Winner", "Win a party match"],
	["sailor", "Sailor", "Ride a boat"],
	["skybound", "Skybound", "Fly an airship or plane"],
	["faction_tax", "Taxpayer", "Pay faction tax in a trade"],
]

static func season_for_day(day: int) -> String:
	return SEASONS[(day / 7) % 4]

static func weather_for_day(day: int, seed_value: int) -> String:
	var roll := absi(day * 2654435761 + seed_value) % 100
	if roll < 55:
		return "clear"
	if roll < 85:
		return "rain"
	return "storm"

# Vehicle roster: machine + magic equivalent per class (parity).
const VEHICLES := {
	"boat": ["Boat", "Runed Skiff"], "ship": ["Sailing Ship", "Levitating Barge"],
	"submarine": ["Submarine", "Drowned-Bell Submersible"],
	"airship": ["Ember Airship", "Rune Balloon"],
	"plane": ["Ember Plane", "Rune-Wing Glider"],
	"helicopter": ["Steam Helicopter", "Whirlwind Rotor"],
	"car": ["Steam Carriage", "Bound-Beast Cart"],
	"truck": ["Cargo Truck", "Golem Wagon"],
	"tank": ["Diesel Tank", "Golem-Hulled War Engine"],
	"apc": ["Armored Carrier", "Warded War Wagon"],
	"cart": ["Rail Cart", "Runed Rail Sled"],
}

static func make_vehicle(kind: String, magic: bool) -> Dictionary:
	return {"kind": kind, "magic": magic,
		"name": VEHICLES[kind][1 if magic else 0],
		"pos": Vector3.ZERO, "vel": Vector3.ZERO, "yaw": 0.0,
		"hull": 100.0, "buoyancy": 100.0, "wing": 100.0, "rotor": 100.0,
		"envelope": 100.0, "engine": 100.0, "tracks": 100.0,
		"passengers": [], "cargo": {}, "fuel": 100.0, "owner": "",
		"state": "operational"}

static func damage_vehicle(vehicle: Dictionary, component: String,
		amount: float) -> String:
	# Component damage consequences are physical (Tyler ruling).
	vehicle[component] = clampf(float(vehicle.get(component, 100.0)) - amount, 0.0, 100.0)
	var kind := str(vehicle["kind"])
	var state := "operational"
	match kind:
		"boat", "ship":
			if float(vehicle["buoyancy"]) < 40.0 or float(vehicle["hull"]) < 25.0:
				state = "sinking" # list, settle, go down; salvageable wreck
			elif float(vehicle["buoyancy"]) < 70.0:
				state = "listing"
		"submarine":
			if float(vehicle["hull"]) < 30.0:
				state = "flooding"
			elif float(vehicle["buoyancy"]) < 40.0:
				state = "emergency_surface"
		"plane":
			if float(vehicle["wing"]) < 35.0 or float(vehicle["engine"]) < 20.0:
				state = "falling" # glide/spiral/crash by remaining lift
			elif float(vehicle["wing"]) < 65.0:
				state = "gliding"
		"helicopter":
			if float(vehicle["rotor"]) < 40.0:
				state = "losing_lift"
		"airship":
			if float(vehicle["envelope"]) < 50.0:
				state = "descending"
		"car", "truck", "tank", "apc", "cart":
			if float(vehicle["tracks"]) < 20.0 or float(vehicle["engine"]) < 15.0:
				state = "disabled"
	vehicle["state"] = state
	return state

static func step_vehicle(vehicle: Dictionary, delta: float,
		throttle: float, turn: float) -> void:
	# Simple robust physics; passengers inherit vehicle transform
	# (deck-relative: caller locks passenger offset each frame).
	var state := str(vehicle["state"])
	vehicle["yaw"] = float(vehicle["yaw"]) + turn * delta * 0.8
	var forward := Vector3(-sin(float(vehicle["yaw"])), 0, -cos(float(vehicle["yaw"])))
	var speed := throttle * 10.0
	if state in ["disabled", "sinking", "falling"]:
		speed = 0.0
	vehicle["vel"] = forward * speed
	var pos: Vector3 = vehicle["pos"]
	pos += vehicle["vel"] * delta
	match state:
		"sinking", "flooding", "descending", "losing_lift":
			pos.y -= delta * 1.2
		"falling":
			pos.y -= delta * 6.0
			pos += forward * delta * 4.0 # glide forward while falling
		"gliding":
			pos.y -= delta * 1.5
	vehicle["pos"] = pos
	if throttle != 0.0:
		vehicle["fuel"] = maxf(float(vehicle["fuel"]) - delta * 0.5, 0.0)

static func assemble_multiblock(blocks: Dictionary, helm: Vector3i,
		max_blocks: int = 512) -> Dictionary:
	# Flood-fill connected structure from helm/core block.
	var visited: Dictionary = {}
	var queue: Array[Vector3i] = [helm]
	visited[helm] = true
	var parts: Array = []
	while not queue.is_empty() and parts.size() < max_blocks:
		var current: Vector3i = queue.pop_front()
		if not blocks.has(current):
			continue
		parts.append([current.x - helm.x, current.y - helm.y,
			current.z - helm.z, blocks[current]])
		for dir in [Vector3i(1,0,0), Vector3i(-1,0,0), Vector3i(0,1,0),
				Vector3i(0,-1,0), Vector3i(0,0,1), Vector3i(0,0,-1)]:
			var next: Vector3i = current + dir
			if blocks.has(next) and not visited.has(next):
				visited[next] = true
				queue.append(next)
	var mass := parts.size()
	var lift := 0
	for part in parts:
		if part[3] in [84, 93]: # engines
			lift += 40
		if part[3] in [34, 94]: # ward/containment ~ levitation runes
			lift += 25
	return {"parts": parts, "mass": mass, "lift": lift,
		"can_fly": lift >= mass, "helm": helm}
