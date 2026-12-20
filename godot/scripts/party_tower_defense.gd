class_name PartyTowerDefense
extends RefCounted

## Standalone isolated party mode module: Cooperative Lane Tower Defense.
## Dark fantasy theme ("Bastion Hold"). Standard wave archetypes only:
## Husk, Bone archer, Hollow-walker. Refunds route back to player wallet
## (no burned money). Hermetic with zero FileAccess / user:// I/O.

const PHASE_PREP := "prep"
const PHASE_WAVE := "wave"
const PHASE_VICTORY := "victory"
const PHASE_DEFEAT := "defeat"

const TOWER_DEFS := {
	"ember_brazier": {
		"name": "Ember Brazier",
		"cost": 50,
		"damage": 12.0,
		"range": 3.5,
		"fire_rate": 1.0,
		"upgrade_cost": 40,
		"upgrade_damage_mult": 1.55,
	},
	"iron_ballista": {
		"name": "Iron Ballista",
		"cost": 75,
		"damage": 22.0,
		"range": 5.5,
		"fire_rate": 0.7,
		"upgrade_cost": 60,
		"upgrade_damage_mult": 1.6,
	},
	"frost_obelisk": {
		"name": "Frost Obelisk",
		"cost": 65,
		"damage": 8.0,
		"range": 4.0,
		"fire_rate": 1.2,
		"upgrade_cost": 50,
		"upgrade_damage_mult": 1.45,
	},
	"wraith_lantern": {
		"name": "Wraith Lantern",
		"cost": 90,
		"damage": 16.0,
		"range": 4.5,
		"fire_rate": 1.35,
		"upgrade_cost": 70,
		"upgrade_damage_mult": 1.55,
	},
}

const ENEMY_ARCHETYPES := {
	"husk": {
		"name": "Husk",
		"hp": 45.0,
		"speed": 0.10,
		"reward": 12,
		"leak_damage": 1,
	},
	"bone_archer": {
		"name": "Bone Archer",
		"hp": 35.0,
		"speed": 0.13,
		"reward": 15,
		"leak_damage": 1,
	},
	"hollow_walker": {
		"name": "Hollow-walker",
		"hp": 95.0,
		"speed": 0.075,
		"reward": 24,
		"leak_damage": 2,
	},
}

var phase: String = PHASE_PREP
var max_lives: int = 20
var lives: int = 20
var wave_index: int = -1
var starting_gold: int = 200
var sell_refund_ratio: float = 1.0 # no burned money: full refund
var auto_run_director: bool = false

var lanes: Array = []
var waves: Array = []
var wallets: Dictionary = {}
var towers: Dictionary = {}
var enemies: Array = []
var spawn_queue: Array = []
var _spawn_timer: float = 0.0
var _next_tower_id: int = 1
var _next_enemy_id: int = 1


func _init() -> void:
	lanes = _default_lanes()
	waves = _default_waves()


static func _default_lanes() -> Array:
	return [
		[Vector3(0.0, 0.0, 0.0), Vector3(12.0, 0.0, 0.0), Vector3(12.0, 0.0, 12.0), Vector3(24.0, 0.0, 12.0)],
	]


static func _default_waves() -> Array:
	return [
		{"name": "Wave 1 — Shambling Dead", "interval": 1.0, "spawns": ["husk", "husk", "husk", "bone_archer"]},
		{"name": "Wave 2 — Ashen Volleys", "interval": 0.9, "spawns": ["husk", "bone_archer", "bone_archer", "husk", "bone_archer"]},
		{"name": "Wave 3 — Hollow March", "interval": 0.85, "spawns": ["hollow_walker", "husk", "bone_archer", "hollow_walker"]},
	]


func add_player(player_id: String, initial_gold: int = -1) -> bool:
	var pid := player_id.strip_edges()
	if pid.is_empty() or wallets.has(pid):
		return false
	wallets[pid] = starting_gold if initial_gold < 0 else maxi(0, initial_gold)
	return true


func get_wallet(player_id: String) -> int:
	return int(wallets.get(player_id, 0))


func place_tower(player_id: String, tower_type: String, grid_x: int, grid_z: int) -> Dictionary:
	if phase == PHASE_VICTORY or phase == PHASE_DEFEAT:
		return {"ok": false, "reason": "match_over"}
	if not wallets.has(player_id):
		return {"ok": false, "reason": "unknown_player"}
	if not TOWER_DEFS.has(tower_type):
		return {"ok": false, "reason": "unknown_tower"}
	for tid in towers.keys():
		var existing: Dictionary = towers[tid]
		if int(existing["grid_x"]) == grid_x and int(existing["grid_z"]) == grid_z:
			return {"ok": false, "reason": "tile_occupied"}

	var def: Dictionary = TOWER_DEFS[tower_type]
	var cost := int(def["cost"])
	if get_wallet(player_id) < cost:
		return {"ok": false, "reason": "insufficient_gold"}

	wallets[player_id] = get_wallet(player_id) - cost
	var tid := "tower_%d" % _next_tower_id
	_next_tower_id += 1
	towers[tid] = {
		"id": tid,
		"owner_id": player_id,
		"type": tower_type,
		"level": 1,
		"invested": cost,
		"grid_x": grid_x,
		"grid_z": grid_z,
		"damage": float(def["damage"]),
		"range": float(def["range"]),
		"fire_rate": float(def["fire_rate"]),
		"cooldown": 0.0,
	}
	return {"ok": true, "tower_id": tid, "wallet": get_wallet(player_id)}


func upgrade_tower(player_id: String, tower_id: String) -> Dictionary:
	if not towers.has(tower_id):
		return {"ok": false, "reason": "unknown_tower"}
	var t: Dictionary = towers[tower_id]
	if str(t["owner_id"]) != player_id:
		return {"ok": false, "reason": "not_owner"}
	if int(t["level"]) >= 3:
		return {"ok": false, "reason": "max_level"}

	var def: Dictionary = TOWER_DEFS[str(t["type"])]
	var cost := int(def["upgrade_cost"]) * int(t["level"])
	if get_wallet(player_id) < cost:
		return {"ok": false, "reason": "insufficient_gold"}

	wallets[player_id] = get_wallet(player_id) - cost
	t["level"] = int(t["level"]) + 1
	t["invested"] = int(t["invested"]) + cost
	t["damage"] = snappedf(float(t["damage"]) * float(def["upgrade_damage_mult"]), 0.1)
	return {"ok": true, "tower_id": tower_id, "level": int(t["level"]), "wallet": get_wallet(player_id)}


func sell_tower(player_id: String, tower_id: String) -> Dictionary:
	if not towers.has(tower_id):
		return {"ok": false, "reason": "unknown_tower"}
	var t: Dictionary = towers[tower_id]
	if str(t["owner_id"]) != player_id:
		return {"ok": false, "reason": "not_owner"}

	var refund := int(floor(float(t["invested"]) * sell_refund_ratio))
	# Refund routes strictly back to owner's wallet — no burned money.
	wallets[player_id] = get_wallet(player_id) + refund
	towers.erase(tower_id)
	return {"ok": true, "refund": refund, "wallet": get_wallet(player_id)}


func start_next_wave() -> bool:
	if phase == PHASE_VICTORY or phase == PHASE_DEFEAT or phase == PHASE_WAVE:
		return false
	var next_idx := wave_index + 1
	if next_idx >= waves.size():
		phase = PHASE_VICTORY
		return false
	wave_index = next_idx
	phase = PHASE_WAVE
	spawn_queue = waves[wave_index]["spawns"].duplicate()
	_spawn_timer = 0.0
	return true


func tick(delta: float) -> void:
	if phase != PHASE_WAVE:
		return
	var dt := maxf(0.0, delta)
	var wave_interval := float(waves[wave_index].get("interval", 1.0))

	if not spawn_queue.is_empty():
		_spawn_timer -= dt
		if _spawn_timer <= 0.0:
			var archetype: String = str(spawn_queue.pop_front())
			_spawn_enemy(archetype)
			_spawn_timer = wave_interval

	# Advance enemies along lane progress [0.0 .. 1.0]
	var remaining: Array = []
	for e in enemies:
		e["progress"] = float(e["progress"]) + float(e["speed"]) * dt
		if float(e["progress"]) >= 1.0:
			lives = maxi(0, lives - int(e["leak_damage"]))
		else:
			remaining.append(e)
	enemies = remaining

	if lives <= 0:
		phase = PHASE_DEFEAT
		return

	# Fire towers at furthest-along living enemy
	for tid in towers.keys():
		var t: Dictionary = towers[tid]
		t["cooldown"] = maxf(0.0, float(t["cooldown"]) - dt)
		if float(t["cooldown"]) <= 0.0 and not enemies.is_empty():
			var target_idx := _find_lead_enemy_index()
			if target_idx != -1:
				var e: Dictionary = enemies[target_idx]
				e["hp"] = float(e["hp"]) - float(t["damage"])
				t["cooldown"] = 1.0 / maxf(0.1, float(t["fire_rate"]))
				if float(e["hp"]) <= 0.0:
					_award_kill_reward(str(t["owner_id"]), int(e["reward"]))
					enemies.remove_at(target_idx)

	if spawn_queue.is_empty() and enemies.is_empty():
		if wave_index >= waves.size() - 1:
			phase = PHASE_VICTORY
		else:
			phase = PHASE_PREP


func _spawn_enemy(archetype: String) -> void:
	var def: Dictionary = ENEMY_ARCHETYPES.get(archetype, ENEMY_ARCHETYPES["husk"])
	enemies.append({
		"id": _next_enemy_id,
		"archetype": archetype,
		"name": str(def["name"]),
		"hp": float(def["hp"]),
		"max_hp": float(def["hp"]),
		"speed": float(def["speed"]),
		"reward": int(def["reward"]),
		"leak_damage": int(def["leak_damage"]),
		"lane": 0,
		"progress": 0.0,
	})
	_next_enemy_id += 1


func _find_lead_enemy_index() -> int:
	var best_idx := -1
	var best_prog := -1.0
	for i in range(enemies.size()):
		var p := float(enemies[i]["progress"])
		if p > best_prog:
			best_prog = p
			best_idx = i
	return best_idx


func _award_kill_reward(owner_id: String, reward: int) -> void:
	if wallets.has(owner_id):
		wallets[owner_id] = get_wallet(owner_id) + reward


func get_ui_snapshot(focus_player_id: String = "") -> Dictionary:
	return {
		"mode": "party_tower_defense",
		"title": "Bastion Hold",
		"phase": phase,
		"wave_number": wave_index + 1,
		"wave_total": waves.size(),
		"lives": lives,
		"max_lives": max_lives,
		"tower_count": towers.size(),
		"enemy_count": enemies.size(),
		"queued_spawns": spawn_queue.size(),
		"wallet": get_wallet(focus_player_id) if not focus_player_id.is_empty() else 0,
		"input_hints": {
			"kbm": {
				"place_tower": "LMB",
				"upgrade_tower": "U",
				"sell_tower": "X",
				"start_wave": "Enter",
				"drop_item": "G",
			},
			"controller": {
				"place_tower": "RT",
				"upgrade_tower": "Y",
				"sell_tower": "X",
				"start_wave": "Start",
				"drop_item": "DPad Down",
			},
		},
	}


func to_dict() -> Dictionary:
	return {
		"phase": phase,
		"lives": lives,
		"max_lives": max_lives,
		"wave_index": wave_index,
		"sell_refund_ratio": sell_refund_ratio,
		"auto_run_director": auto_run_director,
		"wallets": wallets.duplicate(true),
		"towers": towers.duplicate(true),
		"enemies": enemies.duplicate(true),
		"spawn_queue": spawn_queue.duplicate(),
	}


func from_dict(data: Dictionary) -> void:
	if data.is_empty():
		return
	phase = str(data.get("phase", PHASE_PREP))
	lives = int(data.get("lives", max_lives))
	max_lives = int(data.get("max_lives", 20))
	wave_index = int(data.get("wave_index", -1))
	sell_refund_ratio = 1.0 # no-burn: ignore legacy partial ratio
	auto_run_director = bool(data.get("auto_run_director", false))
	var wl: Variant = data.get("wallets", {})
	if typeof(wl) == TYPE_DICTIONARY:
		wallets = wl.duplicate(true)
	var tw: Variant = data.get("towers", {})
	if typeof(tw) == TYPE_DICTIONARY:
		towers = tw.duplicate(true)
	var en: Variant = data.get("enemies", [])
	if typeof(en) == TYPE_ARRAY:
		enemies = en.duplicate(true)
	var sq: Variant = data.get("spawn_queue", [])
	if typeof(sq) == TYPE_ARRAY:
		spawn_queue = sq.duplicate()


static func selftest() -> Array:
	var failures: Array = []
	var td = load("res://scripts/party_tower_defense.gd").new()
	td.add_player("p1", 200)

	var placed = td.place_tower("p1", "ember_brazier", 4, 2)
	if not bool(placed.get("ok", false)):
		failures.append("place_tower failed for valid placement")
	var tid := str(placed.get("tower_id", ""))
	if td.get_wallet("p1") != 150:
		failures.append("wallet did not deduct tower cost")

	var up = td.upgrade_tower("p1", tid)
	if not bool(up.get("ok", false)) or int(up.get("level", 0)) != 2:
		failures.append("upgrade_tower failed")
	if td.get_wallet("p1") != 110:
		failures.append("wallet did not deduct upgrade cost")

	var placed2 = td.place_tower("p1", "iron_ballista", 6, 2)
	var tid2 := str(placed2.get("tower_id", ""))
	var before_sell = td.get_wallet("p1")
	var sold = td.sell_tower("p1", tid2)
	if not bool(sold.get("ok", false)):
		failures.append("sell_tower failed")
	if td.get_wallet("p1") != before_sell + int(sold.get("refund", 0)):
		failures.append("sell refund did not route back to player wallet")

	if not td.start_next_wave():
		failures.append("start_next_wave failed")
	for _i in range(40):
		td.tick(0.5)
	if td.phase != PHASE_PREP and td.phase != PHASE_VICTORY:
		failures.append("wave did not resolve after sustained ticks")

	var snap = td.get_ui_snapshot("p1")
	if not snap.has("input_hints") or not snap.has("lives"):
		failures.append("tower defense ui snapshot missing required fields")

	var saved = td.to_dict()
	var restored = load("res://scripts/party_tower_defense.gd").new()
	restored.from_dict(saved)
	if restored.get_wallet("p1") != td.get_wallet("p1"):
		failures.append("from_dict failed to restore wallet")
	if restored.auto_run_director:
		failures.append("auto_run_director must default to false")

	return failures
