class_name WiringB
extends RefCounted
## Lane B live wiring (v0.23.43 base): party arenas playable +
## civic world-clock ticks/panels. main.gd owns the world; this
## file owns the glue. Every main.gd touch is listed in
## docs/WIRING_B.md (this lane does NOT edit main.gd).
##
## 1. Party arenas: spleef / parkour / tower_defense run on their
##    dedicated modules (party_spleef/party_parkour/
##    party_tower_defense) instead of the generic kill-all-NPCs
##    arena. NPC combatants are simulated here (grid agents /
##    course runners / tower-defense defenders) and shown as
##    villager bodies; TD enemies are husk/skeleton/hollow_walker
##    bodies on the lane. Arena geometry is generated from the
##    pure layout_blocks() plan at the existing party site.
##    Prize money is escrowed at start (player fee + named NPC
##    purses) and paid out exactly once by payout_plan(): winner
##    share + 5% house cut to a NAMED treasury recipient, full
##    refunds on abort/no-winner, whole pool to the named
##    treasury on a TD defeat. Nothing is burned, ever.
## 2. Civic world-clock: civic_tick() is driven by world_day.
##    Day rollover expires market-stall leases (stock to escrow),
##    resets daily caps, rotates featured deals, expires
##    diplomacy treaties/proposals, fires court stale-case and
##    banish-expiry timers, and enforces tournament registration
##    deadlines (seed at >=2 entrants, cancel+refund below that).
##    Faith blessings tick down every call. Court verdicts and
##    tournament forfeits are NEVER auto-issued: timers notify.
## 3. Civic panels: the four module snapshots do not share one
##    shape (only diplomacy has ok+rows), so normalize_*() maps
##    each into CivicPanels' {ok, rows, controls} contract and
##    refresh_civic_panels() binds all four tabs. Panel intents
##    route through on_civic_intent() exactly once
##    (idempotency keys), money actions only with a named,
##    non-burn treasury recipient.
##
## Rulings honored: MIT/clean-room only, no bosses (TD waves are
## the module's standard archetypes), Director OFF everywhere
## (never enabled here; wave/prep timers are match rules the
## player starts, not a director), canonical uniform tax is
## read from the modules, never redefined, infinite map (arena
## is one fixed party site, civic state is day-keyed).

const PartyModesMod := preload("res://scripts/party_modes.gd")
const SpleefMod := preload("res://scripts/party_spleef.gd")
const ParkourMod := preload("res://scripts/party_parkour.gd")
const TowerDefenseMod := preload("res://scripts/party_tower_defense.gd")
const CivicPanelsMod := preload("res://scripts/civic_panels.gd")
const MarketStallsMod := preload("res://scripts/market_stalls.gd")
const DiplomacyMod := preload("res://scripts/faction_diplomacy.gd")
const CourtMod := preload("res://scripts/justice_court.gd")
const FaithMod := preload("res://scripts/faith_rituals.gd")
const TournamentsMod := preload("res://scripts/tournaments.gd")

# Block ids mirrored from main.gd (arena dressing only; main
# stays the authority if these ever move).
const B_AIR := 0
const B_PLANKS := 7
const B_COBBLE := 9
const B_SNOW := 12
const B_GRAVESLATE := 28
const B_SHRINE := 35
const B_STONE_BRICKS := 74
const B_MOSSY_BRICKS := 75
const B_GLASS := 76
const B_LANTERN := 77
const B_DARK_PLANKS := 78
const B_SPAWNER := 80
const B_FENCE := 83
const ITEM_COIN := 310

const ARENA_BASE := Vector3i(10000, 40, 10000) # existing party site
const SUPPORTED_MODES := ["spleef", "parkour", "tower_defense"]
const HOUSE_CUT_PCT := 5 # matches PartyModes.prize_split
const MATCH_TIMEOUT_SEC := 300.0
const SPLEEF_GRID := 12
const SPLEEF_LAYER_DY := [0, -4] # top layer y offset, lower layer
const TD_PREP_SEC := 20.0
const TD_BETWEEN_WAVES_SEC := 10.0
const TD_PADS := [Vector2i(4, 2), Vector2i(8, 2), Vector2i(4, -2),
	Vector2i(8, -2), Vector2i(10, 6), Vector2i(14, 6),
	Vector2i(10, 10), Vector2i(14, 10), Vector2i(16, 14),
	Vector2i(20, 14), Vector2i(16, 10), Vector2i(20, 10)]
const TD_TOWER_BLOCK := {"ember_brazier": B_LANTERN,
	"iron_ballista": B_FENCE, "frost_obelisk": B_GLASS,
	"wraith_lantern": B_GRAVESLATE}
const TD_ENEMY_MOB := {"husk": "husk", "bone_archer": "skeleton",
	"hollow_walker": "hollow_walker"}
const BURN_RECIPIENTS := ["", "burn", "burned", "null", "none",
	"void", "sink", "zero", "0x0"]

# Civic timer defaults (days); ctx may override per call.
const COURT_OPEN_STALE_DAYS := 3
const COURT_TRIAL_STALE_DAYS := 7
const TOURN_REGISTRATION_DAYS := 7
const TOURN_STALE_DAYS := 14

var host: Node = null
var rng := RandomNumberGenerator.new()

# --- party match state ---
var match_state: Dictionary = {} # {} = no live Lane B match
var spleef = null
var parkour = null
var tower_defense = null
var agents: Dictionary = {} # entrant_id -> agent dict (NPC sim)
var ledger: Array = [] # {from,to,amount,reason} append-only
var npc_purses: Dictionary = {} # npc_id -> coins won/held
var _poll_accum := 0.0
var _enemy_bodies: Dictionary = {} # td enemy id -> mob id

# --- civic state ---
var last_civic_day := -1
var court_seen_day: Dictionary = {} # case_id -> first day seen
var court_notified: Dictionary = {} # case_id|kind -> true
var tourn_seen_day: Dictionary = {} # tournament_id -> first day
var tourn_notified: Dictionary = {}
var intent_seen: Dictionary = {} # idempotency_key -> true
var _civic_connected := false


func setup(host_node: Node) -> void:
	host = host_node
	rng.randomize()


static func supports_mode(mode: String) -> bool:
	return SUPPORTED_MODES.has(mode.strip_edges().to_lower())


static func is_valid_recipient(recipient: String) -> bool:
	return not BURN_RECIPIENTS.has(recipient.strip_edges().to_lower())


func _ledger(from_key: String, to_key: String, amount: int,
		reason: String) -> void:
	if amount == 0:
		return
	ledger.append({"from": from_key, "to": to_key,
		"amount": amount, "reason": reason})


# ---------------------------------------------------------------------------
# Prize money: pure payout plan (no-burn, exactly accounted)
# ---------------------------------------------------------------------------

static func payout_plan(config: Dictionary, entrants: Array,
		outcome: Dictionary, treasury_recipient: String) -> Dictionary:
	## outcome: {kind: "winner"|"winners"|"refund"|"treasury",
	## winner_id / winner_ids}. Returns payouts summing to the
	## pool exactly; burned is always 0. A missing/burn treasury
	## recipient falls back to full refunds (money never vanishes
	## into an unnamed sink).
	var fee := maxi(0, int(config.get("entry_fee", 0)))
	var pool := fee * entrants.size()
	var kind := str(outcome.get("kind", "refund"))
	var treasury := treasury_recipient.strip_edges()
	if kind != "refund" and not is_valid_recipient(treasury):
		kind = "refund"
	var payouts: Array = []
	var house := 0
	if pool == 0 or entrants.is_empty():
		return {"pool": pool, "house_cut": 0, "payouts": payouts,
			"burned": 0, "kind": kind}
	if kind == "refund":
		for e in entrants:
			payouts.append({"to": str(e["id"]), "amount": fee,
				"reason": "party_refund"})
	elif kind == "treasury":
		house = pool
		payouts.append({"to": treasury, "amount": pool,
			"reason": "party_pool_to_treasury"})
	else:
		var winners: Array = []
		if kind == "winners":
			for wid in outcome.get("winner_ids", []):
				winners.append(str(wid))
		elif str(outcome.get("winner_id", "")) != "":
			winners.append(str(outcome["winner_id"]))
		if winners.is_empty():
			return payout_plan(config, entrants,
				{"kind": "refund"}, treasury)
		house = pool * HOUSE_CUT_PCT / 100
		var net := pool - house
		var share := net / winners.size()
		var remainder := net - share * winners.size()
		for i in winners.size():
			var amt := share + (remainder if i == 0 else 0)
			if amt > 0:
				payouts.append({"to": winners[i], "amount": amt,
					"reason": "party_prize"})
		if house > 0:
			payouts.append({"to": treasury, "amount": house,
				"reason": "party_house_cut"})
	var paid := 0
	for p in payouts:
		paid += int(p["amount"])
	return {"pool": pool, "house_cut": house, "payouts": payouts,
		"burned": pool - paid, "kind": kind}


# ---------------------------------------------------------------------------
# Arena layout: pure block plan (offsets from ARENA_BASE)
# ---------------------------------------------------------------------------

static func layout_blocks(mode: String) -> Dictionary:
	## {blocks: [[Vector3i offset, block], ...], clear: Rect3i-ish
	## {min,max}, spawns: [Vector3 offset], extra per mode}.
	var blocks: Array = []
	var spawns: Array = []
	var extra := {}
	match mode:
		"spleef":
			var g := SPLEEF_GRID
			for layer in 2:
				for x in g:
					for z in g:
						blocks.append([Vector3i(x - g / 2,
							SPLEEF_LAYER_DY[layer], z - g / 2), B_SNOW])
			# Stone rim + spectate ledge west, corner spires.
			for i in range(-g / 2 - 2, g / 2 + 2):
				blocks.append([Vector3i(i, 0, -g / 2 - 2), B_MOSSY_BRICKS])
				blocks.append([Vector3i(i, 0, g / 2 + 1), B_MOSSY_BRICKS])
				blocks.append([Vector3i(-g / 2 - 2, 0, i), B_MOSSY_BRICKS])
				blocks.append([Vector3i(g / 2 + 1, 0, i), B_MOSSY_BRICKS])
			for corner in [Vector2i(-g / 2 - 2, -g / 2 - 2),
					Vector2i(g / 2 + 1, -g / 2 - 2),
					Vector2i(-g / 2 - 2, g / 2 + 1),
					Vector2i(g / 2 + 1, g / 2 + 1)]:
				for dy in range(1, 6):
					blocks.append([Vector3i(corner.x, dy, corner.y),
						B_GRAVESLATE])
				blocks.append([Vector3i(corner.x, 6, corner.y),
					B_LANTERN])
			extra["clear_min"] = Vector3i(-g / 2 - 3, -6, -g / 2 - 3)
			extra["clear_max"] = Vector3i(g / 2 + 2, 8, g / 2 + 2)
		"parkour":
			var cps: Array = ParkourMod._default_course_checkpoints()
			var points: Array = []
			for cp in cps:
				points.append(cp["pos"])
			# Stepping platforms between checkpoints: gaps <=4
			# horizontal, <=1 vertical, so every jump is makeable.
			for s in range(points.size() - 1):
				var a: Vector3 = points[s]
				var b: Vector3 = points[s + 1]
				var steps := maxi(1, int(ceil(
					Vector2(b.x - a.x, b.z - a.z).length() / 3.5)))
				for i in range(steps + 1):
					var p: Vector3 = a.lerp(b, float(i) / steps)
					var cell := Vector3i(roundi(p.x),
						roundi(p.y) - 1, roundi(p.z))
					var wide := i == 0 or i == steps
					for dx in range(-1, 2) if wide else [0]:
						for dz in range(-1, 2) if wide else [0]:
							blocks.append([cell + Vector3i(dx, 0, dz),
								B_DARK_PLANKS if wide else B_PLANKS])
					if wide:
						blocks.append([cell + Vector3i(1, 1, 1),
							B_LANTERN])
			extra["checkpoints"] = points
			extra["clear_min"] = Vector3i(-4, -2, -4)
			extra["clear_max"] = Vector3i(18, 18, 56)
		"tower_defense":
			var lane: Array = TowerDefenseMod._default_lanes()[0]
			for s in range(lane.size() - 1):
				var a: Vector3 = lane[s]
				var b: Vector3 = lane[s + 1]
				var steps := int(a.distance_to(b))
				for i in range(steps + 1):
					var p: Vector3 = a.lerp(b, float(i) / maxi(1, steps))
					blocks.append([Vector3i(roundi(p.x), 0,
						roundi(p.z)), B_STONE_BRICKS])
			for pad in TD_PADS:
				blocks.append([Vector3i(pad.x, 0, pad.y), B_COBBLE])
			blocks.append([Vector3i(0, 1, 0), B_SPAWNER])
			blocks.append([Vector3i(24, 1, 12), B_SHRINE])
			blocks.append([Vector3i(24, 2, 12), B_LANTERN])
			extra["lane"] = lane
			extra["clear_min"] = Vector3i(-3, -1, -4)
			extra["clear_max"] = Vector3i(27, 8, 16)
	return {"blocks": blocks, "spawns": spawns, "extra": extra}


static func spleef_cell_world(layer: int, x: int, z: int) -> Vector3i:
	return ARENA_BASE + Vector3i(x - SPLEEF_GRID / 2,
		SPLEEF_LAYER_DY[clampi(layer, 0, 1)], z - SPLEEF_GRID / 2)


static func spleef_world_cell(world: Vector3i) -> Dictionary:
	var off := world - ARENA_BASE
	var layer := -1
	for l in 2:
		if off.y == SPLEEF_LAYER_DY[l]:
			layer = l
	var gx := off.x + SPLEEF_GRID / 2
	var gz := off.z + SPLEEF_GRID / 2
	if layer < 0 or gx < 0 or gz < 0 or gx >= SPLEEF_GRID \
			or gz >= SPLEEF_GRID:
		return {}
	return {"layer": layer, "x": gx, "z": gz}


static func td_lane_point(progress: float) -> Vector3:
	var lane: Array = TowerDefenseMod._default_lanes()[0]
	var total := 0.0
	for s in range(lane.size() - 1):
		total += (lane[s] as Vector3).distance_to(lane[s + 1])
	var want := clampf(progress, 0.0, 1.0) * total
	for s in range(lane.size() - 1):
		var a: Vector3 = lane[s]
		var b: Vector3 = lane[s + 1]
		var seg := a.distance_to(b)
		if want <= seg or s == lane.size() - 2:
			return Vector3(ARENA_BASE) + a.lerp(b,
				clampf(want / maxf(seg, 0.001), 0.0, 1.0)) \
				+ Vector3(0.5, 1.0, 0.5)
		want -= seg
	return Vector3(ARENA_BASE) + Vector3(24.5, 1.0, 12.5)


# ---------------------------------------------------------------------------
# Party match runtime (pure sim; host glue below applies it)
# ---------------------------------------------------------------------------

func start_match(config: Dictionary, opts: Dictionary = {}) -> Dictionary:
	## opts: {player_name ("" = NPC-only), treasury_recipient,
	## seed}. Escrows entry fees into the ledger; the host hook
	## collects the player's fee in coins before calling this.
	var mode := str(config.get("mode", "")).to_lower()
	if not supports_mode(mode):
		return {"ok": false, "reason": "unsupported_mode"}
	if not match_state.is_empty() \
			and not bool(match_state.get("finished", false)):
		return {"ok": false, "reason": "match_already_live"}
	var player_name := str(opts.get("player_name", ""))
	var combatants: Array = PartyModesMod.make_combatants(config,
		player_name)
	var entrants: Array = []
	agents.clear()
	_enemy_bodies.clear()
	for i in combatants.size():
		var c: Dictionary = combatants[i]
		var is_player := bool(c["is_player"])
		var eid := "player" if is_player else "npc%d" % i
		entrants.append({"id": eid, "name": str(c["name"]),
			"is_player": is_player})
		agents[eid] = {"id": eid, "name": str(c["name"]),
			"is_player": is_player, "mob_id": -1,
			"pos": Vector3(ARENA_BASE) + Vector3(0.5, 1.0, 0.5),
			"skill": int(c["skill"]), "alive": true,
			"trigger_cd": randf_range(1.0, 2.5), "target": Vector3.ZERO,
			"layer": 0, "seg_dist": 0.0, "fall_cd": 0.0,
			"placed": 0}
	var fee := maxi(0, int(config.get("entry_fee", 0)))
	var escrow := "escrow:party:%s" % mode
	for e in entrants:
		var src := "player" if bool(e["is_player"]) \
			else "npc_purse:%s" % str(e["id"])
		_ledger(src, escrow, fee, "party_entry_fee")
	match_state = {"mode": mode, "config": config.duplicate(true),
		"entrants": entrants, "elapsed": 0.0, "finished": false,
		"paid": false, "treasury_recipient":
			str(opts.get("treasury_recipient", "arena:treasury")),
		"prep_left": TD_PREP_SEC, "status": ""}
	rng.seed = int(opts.get("seed", 12345)) \
		+ PartyModesMod.MODES.find(mode) * 7919
	spleef = null
	parkour = null
	tower_defense = null
	match mode:
		"spleef":
			spleef = SpleefMod.new(SPLEEF_GRID, SPLEEF_GRID, 2)
			for e in entrants:
				spleef.add_player(str(e["id"]), str(e["name"]))
				var a: Dictionary = agents[e["id"]]
				var idx := entrants.find(e)
				var gx := 2 + (idx % 4) * 3
				var gz := 2 + (idx / 4) * 3
				a["pos"] = Vector3(spleef_cell_world(0, gx, gz)) \
					+ Vector3(0.5, 1.0, 0.5)
				a["target"] = a["pos"]
			spleef.start_round()
		"parkour":
			parkour = ParkourMod.new()
			for e in entrants:
				parkour.register_runner(str(e["id"]), str(e["name"]))
				parkour.start_run(str(e["id"]))
				var a2: Dictionary = agents[e["id"]]
				a2["pos"] = _parkour_point(0.0) \
					+ Vector3(float(entrants.find(e) % 3) - 1.0, 0, 0)
		"tower_defense":
			tower_defense = TowerDefenseMod.new()
			for e in entrants:
				tower_defense.add_player(str(e["id"]))
				var a3: Dictionary = agents[e["id"]]
				a3["pos"] = Vector3(ARENA_BASE) \
					+ Vector3(12.5, 1.0, 6.5)
	return {"ok": true, "mode": mode, "entrants": entrants,
		"layout": layout_blocks(mode),
		"pool": fee * entrants.size()}


func _parkour_point(dist: float) -> Vector3:
	var cps: Array = parkour.checkpoints
	var pts: Array = []
	for cp in cps:
		pts.append(Vector3(ARENA_BASE) + (cp["pos"] as Vector3)
			+ Vector3(0.5, 0.0, 0.5))
	var want := maxf(0.0, dist)
	for s in range(pts.size() - 1):
		var seg := (pts[s] as Vector3).distance_to(pts[s + 1])
		if want <= seg or s == pts.size() - 2:
			return (pts[s] as Vector3).lerp(pts[s + 1],
				clampf(want / maxf(seg, 0.001), 0.0, 1.0))
		want -= seg
	return pts[pts.size() - 1]


func _parkour_total_dist() -> float:
	var total := 0.0
	var cps: Array = parkour.checkpoints
	for s in range(cps.size() - 1):
		total += (cps[s]["pos"] as Vector3).distance_to(
			cps[s + 1]["pos"])
	return total


func _finish(outcome: Dictionary, events: Array,
		headline: String) -> void:
	if bool(match_state.get("finished", false)):
		return
	match_state["finished"] = true
	match_state["status"] = headline
	var plan := payout_plan(match_state["config"],
		match_state["entrants"], outcome,
		str(match_state["treasury_recipient"]))
	match_state["payout"] = plan
	var escrow := "escrow:party:%s" % str(match_state["mode"])
	for p in plan["payouts"]:
		var to := str(p["to"])
		var dest := to
		if to.begins_with("npc"):
			dest = "npc_purse:%s" % to
			npc_purses[to] = int(npc_purses.get(to, 0)) \
				+ int(p["amount"])
		_ledger(escrow, dest, int(p["amount"]), str(p["reason"]))
	events.append({"kind": "party_finished", "text": headline,
		"payout": plan, "outcome": outcome})


func abort_match(reason: String = "left") -> Array:
	var events: Array = []
	if match_state.is_empty() \
			or bool(match_state.get("finished", false)):
		return events
	_finish({"kind": "refund"}, events,
		"Party match ended (%s) — entry fees refunded" % reason)
	return events


func party_tick(delta: float, ctx: Dictionary = {}) -> Array:
	## ctx: {player_pos: Vector3 (omit for NPC-only sim)}.
	## Returns event dicts; host glue chats/teleports/pays.
	var events: Array = []
	if match_state.is_empty() \
			or bool(match_state.get("finished", false)):
		return events
	var dt := clampf(delta, 0.0, 0.25)
	match_state["elapsed"] = float(match_state["elapsed"]) + dt
	match str(match_state["mode"]):
		"spleef":
			_spleef_tick(dt, ctx, events)
		"parkour":
			_parkour_tick(dt, ctx, events)
		"tower_defense":
			_td_tick(dt, ctx, events)
	if not bool(match_state.get("finished", false)) \
			and float(match_state["elapsed"]) >= MATCH_TIMEOUT_SEC:
		_timeout_finish(events)
	return events


func _timeout_finish(events: Array) -> void:
	match str(match_state["mode"]):
		"parkour":
			var best := ""
			var best_cp := -1
			var best_time := 1e9
			for e in match_state["entrants"]:
				var r: Dictionary = parkour.runners[e["id"]]
				var cp := int(r["checkpoint_index"])
				if cp > best_cp or (cp == best_cp
						and float(r["elapsed"]) < best_time):
					best = str(e["id"])
					best_cp = cp
					best_time = float(r["elapsed"])
			if best_cp >= 1:
				_finish({"kind": "winner", "winner_id": best},
					events, "Parkour time! %s was furthest" \
					% _entrant_name(best))
				return
		"tower_defense":
			_finish({"kind": "refund"}, events,
				"Bastion Hold time — entry fees refunded")
			return
	_finish({"kind": "refund"}, events,
		"Party time! Entry fees refunded")


func _entrant_name(eid: String) -> String:
	for e in match_state.get("entrants", []):
		if str(e["id"]) == eid:
			return str(e["name"])
	return eid


func _spleef_tick(dt: float, ctx: Dictionary, events: Array) -> void:
	spleef.tick(dt)
	if spleef.phase == "countdown":
		match_state["status"] = "Spleef starts in %d…" \
			% int(ceil(spleef.countdown_remaining))
		return
	if spleef.phase == "finished":
		_finish({"kind": "winner", "winner_id": spleef.winner_id},
			events, "Spleef winner: %s" \
			% _entrant_name(spleef.winner_id))
		return
	# Player fell through both layers -> eliminated, spectate rim.
	if ctx.has("player_pos") and agents.has("player"):
		var pp: Vector3 = ctx["player_pos"]
		agents["player"]["pos"] = pp
		if pp.y < float(ARENA_BASE.y) + SPLEEF_LAYER_DY[1] - 1.0 \
				and str(spleef.players["player"]["status"]) == "alive":
			spleef.eliminate_player("player")
			events.append({"kind": "party_eliminated",
				"id": "player", "text": "You fell! Spectating."})
			events.append({"kind": "party_teleport",
				"pos": Vector3(ARENA_BASE) + Vector3(-8.5, 1.0, 0.5)})
	for eid in agents.keys():
		var a: Dictionary = agents[eid]
		if bool(a["is_player"]) and ctx.has("player_pos"):
			continue
		if str(spleef.players[eid]["status"]) != "alive":
			a["alive"] = false
			continue
		_spleef_agent(dt, a, events)
	var alive: Array = spleef.alive_player_ids()
	match_state["status"] = "Spleef: %d alive · %ds left" % [
		alive.size(), int(spleef.round_duration
		- spleef.elapsed_time)]
	if spleef.phase == "finished":
		_finish({"kind": "winner", "winner_id": spleef.winner_id},
			events, "Spleef winner: %s" \
			% _entrant_name(spleef.winner_id))


func _spleef_agent(dt: float, a: Dictionary, events: Array) -> void:
	var pos: Vector3 = a["pos"]
	var cell := spleef_world_cell(Vector3i(floori(pos.x),
		ARENA_BASE.y + SPLEEF_LAYER_DY[int(a["layer"])],
		floori(pos.z)))
	if cell.is_empty():
		cell = {"layer": int(a["layer"]), "x": SPLEEF_GRID / 2,
			"z": SPLEEF_GRID / 2}
	var here: Dictionary = spleef.cells["%d:%d:%d" % [cell["layer"],
		cell["x"], cell["z"]]]
	if int(here["state"]) == 2: # broken underfoot: drop a layer
		if int(a["layer"]) == 0:
			a["layer"] = 1
			pos.y = float(ARENA_BASE.y) + SPLEEF_LAYER_DY[1] + 1.0
			a["pos"] = pos
			events.append({"kind": "party_drop", "id": a["id"],
				"text": "%s dropped to the lower floor" % a["name"]})
		else:
			spleef.eliminate_player(str(a["id"]))
			a["alive"] = false
			events.append({"kind": "party_eliminated", "id": a["id"],
				"text": "%s is out" % a["name"]})
			return
	# Move toward target; pick a fresh intact cell when close or
	# when the target cell crumbles.
	var target: Vector3 = a["target"]
	if pos.distance_to(target) < 0.6 or int(here["state"]) == 1:
		var best := Vector3.ZERO
		var found := false
		for _try in 12:
			var gx := rng.randi_range(0, SPLEEF_GRID - 1)
			var gz := rng.randi_range(0, SPLEEF_GRID - 1)
			var c: Dictionary = spleef.cells["%d:%d:%d" % [
				int(a["layer"]), gx, gz]]
			if int(c["state"]) == 0:
				best = Vector3(spleef_cell_world(
					int(a["layer"]), gx, gz)) \
					+ Vector3(0.5, 1.0, 0.5)
				found = true
				break
		if found:
			a["target"] = best
			target = best
	var speed := 2.4 + 0.45 * int(a["skill"])
	var flat := Vector3(target.x - pos.x, 0.0, target.z - pos.z)
	if flat.length() > 0.05:
		pos += flat.normalized() * minf(speed * dt, flat.length())
	pos.y = float(ARENA_BASE.y) + SPLEEF_LAYER_DY[int(a["layer"])] + 1.0
	a["pos"] = pos
	# Break cells under opponents (skill-scaled cadence).
	a["trigger_cd"] = float(a["trigger_cd"]) - dt
	if float(a["trigger_cd"]) <= 0.0:
		a["trigger_cd"] = clampf(2.6 - 0.35 * int(a["skill"]),
			0.7, 2.6) * rng.randf_range(0.7, 1.3)
		var victims: Array = []
		for oid in agents.keys():
			if oid == a["id"]:
				continue
			if str(spleef.players[oid]["status"]) == "alive":
				victims.append(oid)
		if not victims.is_empty():
			var vid: String = victims[rng.randi() % victims.size()]
			var vp: Vector3 = agents[vid]["pos"]
			if bool(agents[vid]["is_player"]) \
					and agents.has("player"):
				vp = agents["player"]["pos"]
			var vlayer := 0 if vp.y > float(ARENA_BASE.y) - 2.0 else 1
			var vc := spleef_world_cell(Vector3i(floori(vp.x),
				ARENA_BASE.y + SPLEEF_LAYER_DY[vlayer],
				floori(vp.z)))
			if not vc.is_empty():
				spleef.trigger_cell(int(vc["layer"]), int(vc["x"]),
					int(vc["z"]), str(a["id"]))


func spleef_player_break(world_cell: Vector3i) -> bool:
	## Host hook (or world poll): player mined a spleef cell.
	if spleef == null or match_state.is_empty():
		return false
	var c := spleef_world_cell(world_cell)
	if c.is_empty():
		return false
	return spleef.trigger_cell(int(c["layer"]), int(c["x"]),
		int(c["z"]), "player")


func _parkour_tick(dt: float, ctx: Dictionary, events: Array) -> void:
	parkour.tick(dt)
	var total := _parkour_total_dist()
	var cps: Array = parkour.checkpoints
	# Cumulative distance of each checkpoint.
	var cp_dist: Array = [0.0]
	for s in range(cps.size() - 1):
		cp_dist.append(float(cp_dist[s]) + (cps[s]["pos"] as Vector3)
			.distance_to(cps[s + 1]["pos"]))
	if ctx.has("player_pos") and agents.has("player"):
		var pp: Vector3 = ctx["player_pos"]
		agents["player"]["pos"] = pp
		var r: Dictionary = parkour.runners["player"]
		if str(r["state"]) == "active":
			var next_idx := int(r["checkpoint_index"]) + 1
			if next_idx < cps.size():
				var cp_world := Vector3(ARENA_BASE) \
					+ (cps[next_idx]["pos"] as Vector3) \
					+ Vector3(0.5, 0.0, 0.5)
				if pp.distance_to(cp_world) <= 2.6:
					var res: Dictionary = parkour.reach_checkpoint(
						"player", next_idx)
					if bool(res.get("accepted", false)):
						events.append({"kind": "party_checkpoint",
							"id": "player",
							"text": "Checkpoint %s (%0.1fs)" % [
								str(cps[next_idx]["name"]),
								float(res["split_time"])]})
						if bool(res.get("finished", false)):
							_finish({"kind": "winner",
								"winner_id": "player"}, events,
								"Parkour winner: %s" \
								% _entrant_name("player"))
							return
				elif pp.y < cp_world.y - 7.0:
					var fall: Dictionary = parkour.report_fall(
						"player", parkour.fall_y_threshold - 1.0)
					if bool(fall.get("respawned", false)):
						events.append({"kind": "party_teleport",
							"pos": Vector3(ARENA_BASE)
								+ (fall["respawn_pos"] as Vector3)
								+ Vector3(0.5, 0.5, 0.5),
							"text": "Fell! Back to checkpoint"})
	for eid in agents.keys():
		var a: Dictionary = agents[eid]
		if bool(a["is_player"]) and ctx.has("player_pos"):
			continue
		var run: Dictionary = parkour.runners[eid]
		if str(run["state"]) != "active":
			continue
		a["fall_cd"] = maxf(0.0, float(a["fall_cd"]) - dt)
		if float(a["fall_cd"]) > 0.0:
			continue
		var speed := 2.1 + 0.38 * int(a["skill"])
		a["seg_dist"] = float(a["seg_dist"]) + speed * dt
		# Occasional fall back to last checkpoint (skill-scaled).
		if rng.randf() < dt * clampf(0.10 - 0.015 * int(a["skill"]),
				0.01, 0.10):
			var fall2: Dictionary = parkour.report_fall(str(eid),
				parkour.fall_y_threshold - 1.0)
			if bool(fall2.get("respawned", false)):
				a["seg_dist"] = float(cp_dist[
					int(run["checkpoint_index"])])
				a["fall_cd"] = 1.0
				events.append({"kind": "party_drop", "id": eid,
					"text": "%s fell" % a["name"]})
		a["pos"] = _parkour_point(float(a["seg_dist"]))
		var next_cp := int(run["checkpoint_index"]) + 1
		if next_cp < cps.size() \
				and float(a["seg_dist"]) >= float(cp_dist[next_cp]):
			var res2: Dictionary = parkour.reach_checkpoint(
				str(eid), next_cp)
			if bool(res2.get("finished", false)):
				_finish({"kind": "winner", "winner_id": str(eid)},
					events, "Parkour winner: %s" % a["name"])
				return
	var focus := "player" if agents.has("player") \
		and bool(agents["player"]["is_player"]) else str(
		match_state["entrants"][0]["id"])
	var fr: Dictionary = parkour.runners.get(focus, {})
	match_state["status"] = "Parkour: checkpoint %d/%d · %0.1fs" % [
		int(fr.get("checkpoint_index", 0)), cps.size() - 1,
		float(fr.get("elapsed", 0.0))]


func _td_tick(dt: float, ctx: Dictionary, events: Array) -> void:
	var td = tower_defense
	if td.phase == "victory" or td.phase == "defeat":
		_td_finish(events)
		return
	if td.phase == "prep":
		# NPC defenders build during prep (own gold, own towers).
		for eid in agents.keys():
			var a: Dictionary = agents[eid]
			if bool(a["is_player"]) and ctx.has("player_pos"):
				continue
			if int(a["placed"]) < 2:
				_td_npc_place(str(eid), events)
		match_state["prep_left"] = float(match_state["prep_left"]) - dt
		match_state["status"] = "Bastion Hold: wave %d in %ds — " \
			% [td.wave_index + 2, int(ceil(
				float(match_state["prep_left"])))] \
			+ "/party tower <type> · /party wave"
		if float(match_state["prep_left"]) <= 0.0:
			td_start_wave(events)
		return
	td.tick(dt)
	match_state["status"] = "Bastion Hold wave %d/%d · lives %d" \
		% [td.wave_index + 1, td.waves.size(), td.lives] \
		+ " · enemies %d" % td.enemies.size()
	if td.phase == "prep":
		match_state["prep_left"] = TD_BETWEEN_WAVES_SEC
		events.append({"kind": "party_wave_cleared",
			"text": "Wave cleared! Prep %ds" \
			% int(TD_BETWEEN_WAVES_SEC)})
	elif td.phase == "victory" or td.phase == "defeat":
		_td_finish(events)


func _td_finish(events: Array) -> void:
	if tower_defense.phase == "victory":
		var winners: Array = []
		for e in match_state["entrants"]:
			winners.append(str(e["id"]))
		_finish({"kind": "winners", "winner_ids": winners}, events,
			"Bastion held! Defenders split the prize")
	else:
		_finish({"kind": "treasury"}, events,
			"The bastion fell — pool to %s (repair fund)" \
			% str(match_state["treasury_recipient"]))


func _td_npc_place(eid: String, events: Array) -> void:
	var types := ["ember_brazier", "iron_ballista",
		"frost_obelisk", "wraith_lantern"]
	var order := TD_PADS.duplicate()
	order.shuffle()
	for pad in order:
		if _td_pad_taken(pad):
			continue
		var t: String = types[rng.randi() % types.size()]
		var res: Dictionary = tower_defense.place_tower(eid, t,
			pad.x, pad.y)
		if bool(res.get("ok", false)):
			agents[eid]["placed"] = int(agents[eid]["placed"]) + 1
			events.append({"kind": "party_tower", "id": eid,
				"tower_type": t, "pad": pad,
				"text": "%s raised a %s" % [
					agents[eid]["name"], t]})
			return


func _td_pad_taken(pad: Vector2i) -> bool:
	for tid in tower_defense.towers.keys():
		var t: Dictionary = tower_defense.towers[tid]
		if int(t["grid_x"]) == pad.x and int(t["grid_z"]) == pad.y:
			return true
	return false


func td_player_place(tower_type: String) -> Dictionary:
	if tower_defense == null or match_state.is_empty() \
			or bool(match_state.get("finished", false)):
		return {"ok": false, "reason": "no_match"}
	for pad in TD_PADS:
		if _td_pad_taken(pad):
			continue
		var res: Dictionary = tower_defense.place_tower("player",
			tower_type, pad.x, pad.y)
		if bool(res.get("ok", false)):
			res["pad"] = pad
			res["tower_type"] = tower_type
		return res
	return {"ok": false, "reason": "no_free_pad"}


func td_start_wave(events: Array = []) -> bool:
	if tower_defense == null:
		return false
	if tower_defense.start_next_wave():
		events.append({"kind": "party_wave",
			"text": "Wave %d!" % (tower_defense.wave_index + 1)})
		return true
	return false


func party_status_text() -> String:
	if match_state.is_empty():
		return "No party match. /party starts one."
	if bool(match_state.get("finished", false)):
		return str(match_state.get("status", "Match finished"))
	var head := str(match_state.get("status", ""))
	return head if head != "" else "Party: %s" \
		% str(match_state["mode"])


# ---------------------------------------------------------------------------
# Civic world-clock ticks
# ---------------------------------------------------------------------------

func civic_tick(delta: float, ctx: Dictionary) -> Array:
	## ctx: {world_day: float, now_ts: int (unix; banish expiry),
	## market_stalls, faction_diplomacy, justice_court,
	## faith_rituals, tournaments, wallets: Dictionary (for
	## tournament cancel refunds), tournament_auto_seed: bool
	## (default true)}. Returns event dicts {kind, text, ...}.
	## Safe to call every frame: day work runs once per day.
	var events: Array = []
	var faith = ctx.get("faith_rituals")
	if faith != null and delta > 0.0:
		var res: Dictionary = faith.tick_blessings(delta)
		for exp in res.get("expired", []):
			events.append({"kind": "blessing_expired",
				"text": "Blessing faded: %s (%s)" % [
					str(exp.get("blessing_id", "")),
					str(exp.get("actor_npub", ""))]})
	var day := int(floor(float(ctx.get("world_day", 0.0))))
	if last_civic_day >= 0 and day <= last_civic_day:
		return events
	var first := last_civic_day < 0
	var rolled := not first and day > last_civic_day
	last_civic_day = day
	var stalls = ctx.get("market_stalls")
	if stalls != null:
		var lease: Dictionary = stalls.process_lease_expiries(day)
		for sid in lease.get("expired_ids", []):
			events.append({"kind": "stall_lease_expired",
				"stall_id": str(sid),
				"text": "Stall lease expired: %s (stock in escrow)"
					% str(sid)})
		if rolled:
			stalls.reset_daily_caps()
			for sid2 in stalls.stalls.keys():
				stalls.rotate_featured_deal(str(sid2), day)
			events.append({"kind": "civic_day",
				"text": "Day %d: market caps reset, featured "
					% day + "deals rotated"})
	var diplomacy = ctx.get("faction_diplomacy")
	if diplomacy != null:
		for key in diplomacy.expire_treaties(day):
			events.append({"kind": "treaty_expired",
				"text": "Treaty expired: %s" % str(key)})
	_court_timers(day, int(ctx.get("now_ts", 0)), ctx, events)
	_tournament_timers(day, ctx, events)
	return events


func _court_timers(day: int, now_ts: int, ctx: Dictionary,
		events: Array) -> void:
	var court = ctx.get("justice_court")
	if court == null:
		return
	for rec in court.list_crimes():
		var case_id := str(rec.get("case_id", ""))
		var status := str(rec.get("status", ""))
		if not court_seen_day.has(case_id):
			court_seen_day[case_id] = day
		var age := day - int(court_seen_day[case_id])
		var stale_after := COURT_OPEN_STALE_DAYS if status == "open" \
			else COURT_TRIAL_STALE_DAYS
		if status in ["open", "trial"] and age >= stale_after:
			var key := case_id + "|" + status
			if not court_notified.has(key):
				court_notified[key] = true
				events.append({"kind": "court_case_stale",
					"case_id": case_id,
					"text": "Court: case %s %s for %d days "
						% [case_id, status, age]
						+ "(no auto-verdict; convene or dismiss)"})
		var banish_until := int(rec.get("banish_until_ts", 0))
		if banish_until > 0 and now_ts > 0 \
				and now_ts >= banish_until:
			var bkey := case_id + "|banish"
			if not court_notified.has(bkey):
				court_notified[bkey] = true
				events.append({"kind": "banish_expired",
					"case_id": case_id,
					"text": "Banishment lifted: %s (%s)" % [
						str(rec.get("accused_npub", "")), case_id]})


func _tournament_timers(day: int, ctx: Dictionary,
		events: Array) -> void:
	var tourn = ctx.get("tournaments")
	if tourn == null:
		return
	var reg_days := int(ctx.get("tournament_registration_days",
		TOURN_REGISTRATION_DAYS))
	var auto_seed := bool(ctx.get("tournament_auto_seed", true))
	for tid in tourn.tournaments.keys():
		var t: Dictionary = tourn.tournaments[tid]
		var state := str(t.get("state", ""))
		if not tourn_seen_day.has(tid):
			tourn_seen_day[tid] = day
		var age := day - int(tourn_seen_day[tid])
		if state == "registration" and age >= reg_days:
			var entrants: Array = t.get("entrants", [])
			if entrants.size() >= 2 and auto_seed:
				var res: Dictionary = tourn.seed_bracket(str(tid))
				if bool(res.get("ok", false)):
					events.append({"kind": "tournament_seeded",
						"tournament_id": str(tid),
						"text": "Tournament %s: registration "
							% str(tid) + "closed, bracket seeded"})
			elif entrants.size() < 2:
				var wallets: Dictionary = ctx.get("wallets", {})
				var res2: Dictionary = tourn.cancel_tournament(
					str(tid), wallets,
					{"reason": "registration_deadline"})
				if bool(res2.get("ok", false)):
					events.append({"kind": "tournament_cancelled",
						"tournament_id": str(tid),
						"text": "Tournament %s cancelled at "
							% str(tid)
							+ "deadline; %d coins refunded"
							% int(res2.get("refunded", 0))})
			elif not tourn_notified.has(str(tid) + "|reg"):
				tourn_notified[str(tid) + "|reg"] = true
				events.append({"kind": "tournament_deadline",
					"tournament_id": str(tid),
					"text": "Tournament %s registration deadline "
						% str(tid) + "reached (seed it)"})
		elif state in ["seeded", "in_progress"] \
				and age >= TOURN_STALE_DAYS:
			var skey := str(tid) + "|stale"
			if not tourn_notified.has(skey):
				tourn_notified[skey] = true
				events.append({"kind": "tournament_stale",
					"tournament_id": str(tid),
					"text": "Tournament %s %s for %d days "
						% [str(tid), state, age]
						+ "(no auto-forfeit)"})


# ---------------------------------------------------------------------------
# Civic panels: snapshot normalization + binding + intent routing
# ---------------------------------------------------------------------------

static func _rows_snapshot(rows: Array, controls: Dictionary,
		extra: Dictionary = {}) -> Dictionary:
	var snap := {"ok": true, "rows": rows, "controls": controls,
		"initial_focus_index": 0 if not rows.is_empty() else -1}
	for k in extra.keys():
		snap[k] = extra[k]
	return snap


static func normalize_diplomacy(diplomacy, faction_id: String) -> Dictionary:
	var raw: Dictionary = diplomacy.build_diplomacy_ui_snapshot(
		faction_id)
	var rows: Array = []
	for r in raw.get("rows", []):
		var row: Dictionary = r.duplicate(true)
		row["id"] = str(r.get("pair_key", ""))
		row["label"] = "%s — %s%s" % [str(r.get("other_faction", "")),
			str(r.get("relation", "")),
			" (until day %d)" % int(r["expires_day"])
				if int(r.get("expires_day", -1)) >= 0 else ""]
		rows.append(row)
	# Pending proposals are actionable rows too.
	var pkeys: Array = diplomacy.proposals.keys()
	pkeys.sort()
	for pid in pkeys:
		var p: Dictionary = diplomacy.proposals[pid]
		if str(p.get("status", "")) != "pending":
			continue
		rows.append({"id": "proposal:" + str(pid),
			"proposal_id": str(pid),
			"label": "Proposal: %s -> %s (%s)" % [
				str(p.get("from_faction", "")),
				str(p.get("to_faction", "")),
				str(p.get("relation", ""))]})
	if rows.is_empty():
		rows.append({"id": "none",
			"label": "No relations or proposals for %s" % faction_id})
	return _rows_snapshot(rows,
		{"confirm": "inspect_treaty", "alt": "accept_treaty",
			"back": "close"},
		{"faction_id": faction_id,
			"treasury_recipient": "faction:" + faction_id})


static func normalize_court(court) -> Dictionary:
	var raw: Dictionary = court.build_docket_ui_snapshot()
	var rows: Array = []
	for c in raw.get("cases", []):
		rows.append({"id": "case:" + str(c.get("case_id", "")),
			"case_id": str(c.get("case_id", "")),
			"label": "%s — %s vs %s [%s]" % [
				str(c.get("crime_type", "")),
				str(c.get("accused_npub", "")),
				str(c.get("faction_id", "")),
				str(c.get("status", ""))]})
	for b in raw.get("bounties", []):
		rows.append({"id": "bounty:" + str(b.get("bounty_id", "")),
			"bounty_id": str(b.get("bounty_id", "")),
			"label": "Bounty %d on %s [%s]" % [
				int(b.get("amount", 0)),
				str(b.get("target_npub", "")),
				str(b.get("status", ""))]})
	if rows.is_empty():
		rows.append({"id": "none", "label": "Docket empty"})
	return _rows_snapshot(rows,
		{"confirm": "inspect_case", "alt": "convene_trial",
			"back": "close"},
		{"counts": raw.get("counts", {}),
			"escrow_recipient": "court:escrow",
			"treasury_recipient": "court:escrow"})


static func normalize_faith(faith, actor: String = "") -> Dictionary:
	var rows: Array = []
	var recipient := ""
	var shrines: Array = faith.list_shrines()
	if not shrines.is_empty():
		var first: Dictionary = shrines[0]
		var snap: Dictionary = faith.build_shrine_ui_snapshot(
			str(first.get("shrine_id", "")), actor)
		if bool(snap.get("ok", false)):
			recipient = str(snap["shrine"].get(
				"treasury_recipient", ""))
			for r in snap.get("rituals", []):
				rows.append({"id": "ritual:" + str(r.get("id", "")),
					"ritual_id": str(r.get("id", "")),
					"shrine_id": str(first.get("shrine_id", "")),
					"label": "%s (%s, tithe %d)" % [
						str(r.get("name", "")),
						str(r.get("aspect", "")),
						int(r.get("min_coin_tithe", 0))]})
	if rows.is_empty():
		var catalog: Dictionary = faith.get_blessing_catalog()
		var keys: Array = catalog.keys()
		keys.sort()
		for bid in keys:
			rows.append({"id": "blessing:" + str(bid),
				"blessing_id": str(bid),
				"label": "Blessing: %s" % str(
					catalog[bid].get("name", bid))})
	return _rows_snapshot(rows,
		{"confirm": "perform_ritual", "alt": "apply_blessing",
			"back": "close"},
		{"tithe_recipient": recipient,
			"treasury_recipient": recipient})


static func normalize_tournaments(tourn) -> Dictionary:
	var rows: Array = []
	var recipient := ""
	var ids: Array = tourn.tournaments.keys()
	ids.sort()
	for tid in ids:
		var t: Dictionary = tourn.tournaments[tid]
		if recipient == "":
			recipient = str(t.get("treasury_recipient", ""))
		rows.append({"id": "tournament:" + str(tid),
			"tournament_id": str(tid),
			"label": "%s [%s] entrants %d fee %d pool %d" % [
				str(t.get("title", tid)), str(t.get("state", "")),
				(t.get("entrants", []) as Array).size(),
				int(t.get("entry_fee", 0)),
				tourn.get_escrow_balance(str(tid))]})
	if rows.is_empty():
		rows.append({"id": "none", "label": "No tournaments"})
	return _rows_snapshot(rows,
		{"confirm": "register_entrant", "alt": "seed_bracket",
			"back": "close"},
		{"arena_treasury": recipient,
			"treasury_recipient": recipient})


func refresh_civic_panels(panels, ctx: Dictionary) -> Dictionary:
	## Binds all four tabs from live module instances in ctx.
	var faction := str(ctx.get("faction_id", "Argutus"))
	var actor := str(ctx.get("actor", ""))
	var results := {}
	if ctx.get("faction_diplomacy") != null:
		results["diplomacy"] = panels.bind_tab_snapshot("diplomacy",
			normalize_diplomacy(ctx["faction_diplomacy"], faction))
	if ctx.get("justice_court") != null:
		results["court"] = panels.bind_tab_snapshot("court",
			normalize_court(ctx["justice_court"]))
	if ctx.get("faith_rituals") != null:
		results["faith"] = panels.bind_tab_snapshot("faith",
			normalize_faith(ctx["faith_rituals"], actor))
	if ctx.get("tournaments") != null:
		results["tournaments"] = panels.bind_tab_snapshot(
			"tournaments", normalize_tournaments(ctx["tournaments"]))
	return results


func on_civic_intent(intent: Dictionary, ctx: Dictionary) -> Dictionary:
	## Exactly-once routing. ctx: module instances + actor +
	## faction_id + wallets. Money moves only inside the modules
	## (escrow/tithe/tribute), each with its named recipient;
	## a burn/empty recipient on a money action is refused here.
	var idem := str(intent.get("idempotency_key", ""))
	if idem != "" and intent_seen.has(idem):
		return {"ok": false, "reason": "duplicate_intent"}
	if idem != "":
		intent_seen[idem] = true
	var tab := str(intent.get("tab", ""))
	var action := str(intent.get("action", ""))
	var row_id := str(intent.get("row_id", ""))
	var actor := str(ctx.get("actor",
		intent.get("actor_npub", "")))
	var recipient := str(intent.get("treasury_recipient", ""))
	match tab:
		"diplomacy":
			var diplomacy = ctx.get("faction_diplomacy")
			if diplomacy == null:
				return {"ok": false, "reason": "no_diplomacy"}
			if action in ["accept_treaty", "decline_treaty"] \
					and row_id.begins_with("proposal:"):
				var pid := row_id.trim_prefix("proposal:")
				var faction := str(ctx.get("faction_id", "Argutus"))
				if action == "accept_treaty":
					return diplomacy.accept_treaty(pid, faction,
						int(ctx.get("day", 0)))
				return diplomacy.decline_treaty(pid, faction)
			return {"ok": true, "reason": "inspect",
				"text": "Diplomacy row %s" % row_id}
		"court":
			var court = ctx.get("justice_court")
			if court == null:
				return {"ok": false, "reason": "no_court"}
			if action == "convene_trial" \
					and row_id.begins_with("case:"):
				return court.convene_trial(
					row_id.trim_prefix("case:"), actor, [],
					int(ctx.get("now_ts", -1)), actor)
			return {"ok": true, "reason": "inspect",
				"text": "Court row %s (verdicts are never "
					% row_id + "auto-issued)"}
		"faith":
			var faith = ctx.get("faith_rituals")
			if faith == null:
				return {"ok": false, "reason": "no_faith"}
			if action == "perform_ritual" \
					and row_id.begins_with("ritual:"):
				var shrines: Array = faith.list_shrines()
				if shrines.is_empty():
					return {"ok": false, "reason": "no_shrine"}
				var shrine: Dictionary = shrines[0]
				var tithe_recipient := str(shrine.get(
					"treasury_recipient", recipient))
				if not is_valid_recipient(tithe_recipient):
					return {"ok": false,
						"reason": "rejected_burn"}
				var rid := row_id.trim_prefix("ritual:")
				var spec: Dictionary = faith.get_ritual_catalog() \
					.get(rid, {})
				return faith.perform_ritual(actor,
					str(shrine.get("shrine_id", "")), rid,
					{"coin_tithe": int(spec.get(
						"min_coin_tithe", 0)),
						"treasury_recipient": tithe_recipient},
					"", int(ctx.get("now_ts", 0)))
			if row_id.begins_with("blessing:"):
				return faith.apply_blessing(actor,
					row_id.trim_prefix("blessing:"), "",
					int(ctx.get("now_ts", 0)))
			return {"ok": true, "reason": "inspect",
				"text": "Faith row %s" % row_id}
		"tournaments":
			var tourn = ctx.get("tournaments")
			if tourn == null:
				return {"ok": false, "reason": "no_tournaments"}
			if not row_id.begins_with("tournament:"):
				return {"ok": true, "reason": "inspect",
					"text": "No tournament selected"}
			var tid := row_id.trim_prefix("tournament:")
			if action == "register_entrant":
				var wallets: Dictionary = ctx.get("wallets", {})
				return tourn.register_entrant(tid, actor, wallets,
					{"idempotency_key": idem})
			if action == "seed_bracket":
				return tourn.seed_bracket(tid)
			return {"ok": true, "reason": "inspect",
				"text": "Tournament %s" % tid}
	return {"ok": false, "reason": "unknown_tab"}


# ---------------------------------------------------------------------------
# Host glue (main.gd hooks call these; duck-typed like wiring_a)
# ---------------------------------------------------------------------------

func _host_ctx() -> Dictionary:
	var systems = host.get("systems")
	return {"world_day": float(host.get("world_day")),
		"now_ts": int(Time.get_unix_time_from_system()),
		"market_stalls": host.get("market_stalls"),
		"faction_diplomacy": host.get("faction_diplomacy"),
		"justice_court": host.get("justice_court"),
		"faith_rituals": host.get("faith_rituals"),
		"tournaments": host.get("tournaments"),
		"wallets": systems.wallet if systems else {},
		"actor": str(host.call("claim_actor_id")),
		"faction_id": "Argutus",
		"day": int(floor(float(host.get("world_day"))))}


func _chat(text: String) -> void:
	if host and text != "":
		host.call("add_chat", text)


func try_start_party_match() -> bool:
	## Replacement head for start_party_match(): returns true if
	## Lane B took the match (spleef/parkour/tower_defense),
	## false to fall through to the legacy generic arena.
	if host == null:
		return false
	var config: Dictionary = host.get("party_config")
	if config.is_empty():
		config = PartyModesMod.default_config()
		host.set("party_config", config)
	if not supports_mode(str(config.get("mode", ""))):
		return false
	host.call("start_single")
	var fee := int(config.get("entry_fee", 0))
	if int(host.call("item_count", ITEM_COIN)) < fee:
		host.call("gain_item", ITEM_COIN, fee) # named stake grant
	host.call("lose_item", ITEM_COIN, fee)
	var treasury := _treasury_recipient()
	var player_name := str(host.get("identity_name"))
	if player_name == "":
		player_name = "You"
	var res := start_match(config, {"player_name": player_name,
		"treasury_recipient": treasury,
		"seed": int(host.get("world_seed"))})
	if not bool(res.get("ok", false)):
		host.call("gain_item", ITEM_COIN, fee) # refund, no burn
		_chat("Party: " + str(res.get("reason", "?")))
		return true
	_build_arena_in_world()
	_spawn_party_bodies()
	var start_pos: Vector3 = agents["player"]["pos"]
	host.set("player_pos", start_pos)
	host.set("velocity", Vector3.ZERO)
	host.set("party_match", {"config": config.duplicate(),
		"combatants": res["entrants"], "arena": ARENA_BASE,
		"started": Time.get_ticks_msec(), "finished": false,
		"wiring_b": true})
	host.set("net_status", "Party: %s — prize pool %d coins "
		% [PartyModesMod.MODE_NAMES[config["mode"]],
			int(res["pool"])] + "(house cut to %s)" % treasury)
	host.call("update_hud")
	_chat(party_status_text())
	return true


func _treasury_recipient() -> String:
	if host == null:
		return "arena:treasury"
	var pp: Vector3 = host.get("player_pos")
	var village: Dictionary = host.call("nearest_village",
		floori(pp.x), floori(pp.z))
	if not village.is_empty():
		var center: Vector2i = village["center"]
		return "village_treasury:%d,%d" % [center.x, center.y]
	return "arena:treasury"


func _build_arena_in_world() -> void:
	var layout := layout_blocks(str(match_state["mode"]))
	var extra: Dictionary = layout["extra"]
	var lo: Vector3i = extra["clear_min"]
	var hi: Vector3i = extra["clear_max"]
	for x in range(lo.x, hi.x + 1):
		for y in range(lo.y, hi.y + 1):
			for z in range(lo.z, hi.z + 1):
				host.call("set_block", ARENA_BASE.x + x,
					ARENA_BASE.y + y, ARENA_BASE.z + z, B_AIR)
	for entry in layout["blocks"]:
		var off: Vector3i = entry[0]
		host.call("set_block", ARENA_BASE.x + off.x,
			ARENA_BASE.y + off.y, ARENA_BASE.z + off.z,
			int(entry[1]))


func _spawn_party_bodies() -> void:
	for eid in agents.keys():
		var a: Dictionary = agents[eid]
		if bool(a["is_player"]):
			continue
		var mob: Dictionary = host.call("spawn_mob", "villager",
			a["pos"])
		mob["name"] = a["name"]
		mob["party"] = true
		mob["party_b_id"] = eid
		mob["aggro"] = false
		a["mob_id"] = int(mob["id"])


func party_body_tick(mob: Dictionary, delta: float) -> bool:
	## update_mobs guard (beside wiring_a.citizen_body_tick):
	## Lane B bodies follow the sim, mob-BT wander is skipped.
	var eid := str(mob.get("party_b_id", ""))
	if eid == "":
		return false
	var pos: Vector3
	if eid.begins_with("td_enemy:"):
		var enemy_id := int(eid.trim_prefix("td_enemy:"))
		pos = _td_enemy_pos(enemy_id)
		if pos == Vector3.INF:
			return true # despawn handled in host tick
	elif agents.has(eid):
		pos = agents[eid]["pos"]
	else:
		return true
	var last: Vector3 = mob.get("party_b_last", pos)
	var vel := (pos - last) / maxf(delta, 0.001)
	mob["party_b_last"] = pos
	mob["pos"] = pos
	mob["vel"] = vel
	var node: Node3D = mob["node"]
	var visual_y := float(mob.get("visual_y", pos.y))
	visual_y = lerpf(visual_y, pos.y, clampf(delta * 10.0, 0.0, 1.0))
	mob["visual_y"] = visual_y
	node.position = Vector3(pos.x, visual_y, pos.z)
	var flat := Vector3(vel.x, 0.0, vel.z)
	if flat.length() > 0.05:
		mob["yaw"] = atan2(flat.x, flat.z) + PI
	node.rotation.y = float(mob.get("yaw", 0.0))
	if host and host.has_method("animate_mob"):
		host.call("animate_mob", mob, delta, flat.length())
	return true


func _td_enemy_pos(enemy_id: int) -> Vector3:
	if tower_defense == null:
		return Vector3.INF
	for e in tower_defense.enemies:
		if int(e["id"]) == enemy_id:
			return td_lane_point(float(e["progress"]))
	return Vector3.INF


func host_party_tick(delta: float) -> void:
	## Replaces update_party() for Lane B matches.
	if host == null or match_state.is_empty():
		return
	if bool(match_state.get("finished", false)):
		return
	var events := party_tick(delta,
		{"player_pos": host.get("player_pos")})
	_poll_world(delta, events)
	_apply_events(events)
	_sync_td_enemy_bodies()
	if not bool(match_state.get("finished", false)):
		host.set("net_status", party_status_text())


func _poll_world(delta: float, events: Array) -> void:
	## 4 Hz world poll: spleef cells the player mined (now AIR)
	## crumble; broken cells clear in the world; TD pads where
	## the player placed a lantern become ember braziers.
	_poll_accum += delta
	if _poll_accum < 0.25:
		return
	_poll_accum = 0.0
	if spleef != null:
		for key in spleef.cells.keys():
			var c: Dictionary = spleef.cells[key]
			var w := spleef_cell_world(int(c["layer"]),
				int(c["x"]), int(c["z"]))
			var block := int(host.call("get_block", w.x, w.y, w.z))
			if int(c["state"]) == 0 and block == B_AIR:
				spleef.trigger_cell(int(c["layer"]), int(c["x"]),
					int(c["z"]), "player")
			elif int(c["state"]) == 2 and block != B_AIR:
				host.call("set_block", w.x, w.y, w.z, B_AIR)
	if tower_defense != null:
		for pad in TD_PADS:
			if _td_pad_taken(pad):
				continue
			var w2 := ARENA_BASE + Vector3i(pad.x, 1, pad.y)
			if int(host.call("get_block", w2.x, w2.y, w2.z)) \
					== B_LANTERN:
				var res: Dictionary = tower_defense.place_tower(
					"player", "ember_brazier", pad.x, pad.y)
				if bool(res.get("ok", false)):
					events.append({"kind": "party_tower",
						"id": "player",
						"tower_type": "ember_brazier",
						"pad": pad,
						"text": "Ember Brazier raised (%d gold left)"
							% tower_defense.get_wallet("player")})
				else:
					host.call("set_block", w2.x, w2.y, w2.z, B_AIR)
					host.call("gain_item", B_LANTERN, 1)
					_chat("Tower refused (%s); lantern returned"
						% str(res.get("reason", "?")))


func _sync_td_enemy_bodies() -> void:
	if tower_defense == null or host == null:
		return
	var live := {}
	for e in tower_defense.enemies:
		var eid := int(e["id"])
		live[eid] = true
		if not _enemy_bodies.has(eid):
			var mob: Dictionary = host.call("spawn_mob",
				TD_ENEMY_MOB.get(str(e["archetype"]), "husk"),
				td_lane_point(float(e["progress"])))
			mob["name"] = str(e["name"])
			mob["party"] = true
			mob["party_b_id"] = "td_enemy:%d" % eid
			mob["aggro"] = false
			_enemy_bodies[eid] = int(mob["id"])
	var mobs: Array = host.get("mobs")
	for eid2 in _enemy_bodies.keys():
		if live.has(eid2):
			continue
		for i in range(mobs.size() - 1, -1, -1):
			if int(mobs[i].get("id", -2)) \
					== int(_enemy_bodies[eid2]):
				mobs[i]["node"].queue_free()
				mobs.remove_at(i)
		_enemy_bodies.erase(eid2)


func _apply_events(events: Array) -> void:
	for ev in events:
		match str(ev.get("kind", "")):
			"party_teleport":
				host.set("player_pos", ev["pos"])
				host.set("velocity", Vector3.ZERO)
				_chat(str(ev.get("text", "")))
			"party_tower":
				var pad: Vector2i = ev["pad"]
				var w := ARENA_BASE + Vector3i(pad.x, 1, pad.y)
				host.call("set_block", w.x, w.y, w.z,
					int(TD_TOWER_BLOCK.get(
						str(ev["tower_type"]), B_LANTERN)))
				_chat(str(ev.get("text", "")))
			"party_finished":
				_apply_payout(ev)
			_:
				_chat(str(ev.get("text", "")))


func _apply_payout(ev: Dictionary) -> void:
	if bool(match_state.get("paid", false)):
		return
	match_state["paid"] = true
	var plan: Dictionary = ev["payout"]
	for p in plan["payouts"]:
		var to := str(p["to"])
		var amount := int(p["amount"])
		if to == "player":
			host.call("gain_item", ITEM_COIN, amount)
			_chat("Prize: %d coins" % amount)
			if str(ev.get("outcome", {}).get("kind", "")) \
					in ["winner", "winners"]:
				host.call("unlock_achievement", "party_winner")
		elif to.begins_with("village_treasury:"):
			var key := to.trim_prefix("village_treasury:")
			var treasuries: Dictionary = host.get(
				"village_treasury")
			treasuries[key] = int(treasuries.get(key, 500)) + amount
			_chat("House cut %d coins to village treasury %s"
				% [amount, key])
		elif to.begins_with("npc"):
			_chat("%s takes %d coins (NPC purse)"
				% [_entrant_name(to), amount])
		else:
			_chat("%d coins to %s" % [amount, to])
	host.set("net_status", str(ev.get("text", "Party finished")))
	var pm: Dictionary = host.get("party_match")
	pm["finished"] = true
	host.set("party_match", pm)
	host.call("update_hud")


func host_civic_tick(delta: float) -> void:
	if host == null:
		return
	for ev in civic_tick(delta, _host_ctx()):
		_chat(str(ev.get("text", "")))


func open_civic_panel(tab: String = "diplomacy") -> void:
	if host == null:
		return
	var panels = host.get("civic_panels")
	if panels == null:
		return
	panels.node_id = "argutara"
	panels.actor_npub = str(host.get("identity_npub"))
	if panels.get_parent() == null:
		panels.build_ui()
		panels.visible = false
		host.add_child(panels)
	if not _civic_connected:
		_civic_connected = true
		panels.action_requested.connect(
			func(intent: Dictionary) -> void:
				var res := on_civic_intent(intent, _host_ctx())
				_chat("Civic %s: %s" % [
					str(intent.get("action", "")),
					"ok" if bool(res.get("ok", false))
						else str(res.get("reason",
							res.get("error", "?")))])
				refresh_civic_panels(panels, _host_ctx()))
	refresh_civic_panels(panels, _host_ctx())
	panels.switch_tab(tab)
	panels.visible = true


# ---------------------------------------------------------------------------
# Commands (/party subcommands, /civic)
# ---------------------------------------------------------------------------

func party_command(parts) -> String: # PackedStringArray from main
	var sub := str(parts[1]).to_lower() if parts.size() >= 2 \
		else "status"
	match sub:
		"status":
			return party_status_text()
		"leave", "abort":
			var events := abort_match("left")
			if host:
				_apply_events(events)
			return "Match left; entry fees refunded" \
				if not events.is_empty() else "No live match"
		"tower":
			var t := str(parts[2]).to_lower() \
				if parts.size() >= 3 else "ember_brazier"
			var res := td_player_place(t)
			if bool(res.get("ok", false)):
				if host:
					_apply_events([{"kind": "party_tower",
						"id": "player", "tower_type": t,
						"pad": res["pad"], "text": ""}])
				return "%s raised (%d gold left)" % [t,
					tower_defense.get_wallet("player")]
			return "Tower refused: %s (types: ember_brazier, " \
				% str(res.get("reason", "?")) \
				+ "iron_ballista, frost_obelisk, wraith_lantern)"
		"wave":
			var events2: Array = []
			if td_start_wave(events2):
				return "Wave %d!" \
					% (tower_defense.wave_index + 1)
			return "No wave to start (prep running or match over)"
		"gold":
			if tower_defense:
				return "Bastion gold: %d" \
					% tower_defense.get_wallet("player")
			return "Gold is a tower-defense thing"
	return "/party status|leave|tower <type>|wave|gold"


func civic_command(parts) -> String: # PackedStringArray from main
	var sub := str(parts[1]).to_lower() if parts.size() >= 2 \
		else "diplomacy"
	if sub in ["diplomacy", "court", "faith", "tournaments"]:
		open_civic_panel(sub)
		return "Civic panel: %s" % sub
	if sub == "status":
		return "Civic clock day %d; timers: stall leases, " \
			% last_civic_day \
			+ "treaties, court stale/banish, tournament " \
			+ "deadlines, blessings"
	return "/civic diplomacy|court|faith|tournaments|status"


# ---------------------------------------------------------------------------
# Persistence (wiring state only; modules save themselves)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {"last_civic_day": last_civic_day,
		"court_seen_day": court_seen_day.duplicate(true),
		"court_notified": court_notified.duplicate(true),
		"tourn_seen_day": tourn_seen_day.duplicate(true),
		"tourn_notified": tourn_notified.duplicate(true),
		"intent_seen": intent_seen.duplicate(true),
		"npc_purses": npc_purses.duplicate(true),
		"ledger": ledger.duplicate(true)}


func from_dict(data: Dictionary) -> void:
	if data.is_empty():
		return
	last_civic_day = int(data.get("last_civic_day", -1))
	for key in ["court_seen_day", "court_notified",
			"tourn_seen_day", "tourn_notified", "intent_seen",
			"npc_purses"]:
		var v: Variant = data.get(key, {})
		if v is Dictionary:
			set(key, v.duplicate(true))
	var led: Variant = data.get("ledger", [])
	if led is Array:
		ledger = led.duplicate(true)


# ---------------------------------------------------------------------------
# Selftest (hermetic; no host, no disk)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool,
		message: String) -> void:
	if not condition:
		failures.append("wiring_b: " + message)


static func selftest() -> Array:
	var failures: Array = []
	var wiring = load("res://scripts/wiring_b.gd").new()

	# Payout plan: every outcome accounts for the whole pool.
	var cfg := {"mode": "spleef", "entry_fee": 10}
	var entrants := [{"id": "player"}, {"id": "npc1"},
		{"id": "npc2"}, {"id": "npc3"}]
	for outcome in [{"kind": "winner", "winner_id": "npc1"},
			{"kind": "winners",
				"winner_ids": ["player", "npc1", "npc2"]},
			{"kind": "refund"}, {"kind": "treasury"},
			{"kind": "winner", "winner_id": ""}]:
		var plan := payout_plan(cfg, entrants, outcome,
			"arena:treasury")
		_expect(failures, int(plan["burned"]) == 0,
			"payout burned money for " + str(outcome["kind"]))
		_expect(failures, int(plan["pool"]) == 40, "pool size")
	var win_plan := payout_plan(cfg, entrants,
		{"kind": "winner", "winner_id": "player"}, "arena:treasury")
	_expect(failures, int(win_plan["house_cut"]) == 2,
		"house cut 5% of 40")
	# Burn recipient -> refunds, never a sink.
	var burn_plan := payout_plan(cfg, entrants,
		{"kind": "winner", "winner_id": "player"}, "burn")
	_expect(failures, str(burn_plan["kind"]) == "refund"
		and int(burn_plan["burned"]) == 0,
		"burn recipient must refund")

	# Layouts: spleef grid exact, parkour jumps makeable, TD lane.
	var s_layout := layout_blocks("spleef")
	var snow := 0
	for entry in s_layout["blocks"]:
		if int(entry[1]) == B_SNOW:
			snow += 1
	_expect(failures, snow == SPLEEF_GRID * SPLEEF_GRID * 2,
		"spleef snow cells")
	_expect(failures, spleef_world_cell(
		spleef_cell_world(1, 3, 4)) == {"layer": 1, "x": 3, "z": 4},
		"spleef cell round-trip")
	var p_layout := layout_blocks("parkour")
	_expect(failures, p_layout["blocks"].size() > 40,
		"parkour platforms")
	var td_layout := layout_blocks("tower_defense")
	_expect(failures, td_layout["blocks"].size() > 40, "td lane")
	_expect(failures, td_lane_point(0.0).distance_to(
		td_lane_point(1.0)) > 20.0, "td lane length")

	# Spleef: NPC-only match runs to a winner, prize accounted.
	var res: Dictionary = wiring.start_match(
		{"mode": "spleef", "combatants": 6, "npc_skill": 3,
			"entry_fee": 10}, {"seed": 42})
	_expect(failures, bool(res.get("ok", false)), "spleef start")
	var guard := 0
	while not bool(wiring.match_state.get("finished", false)) \
			and guard < 4000:
		wiring.party_tick(0.1)
		guard += 1
	_expect(failures, bool(wiring.match_state.get("finished", false)),
		"spleef match did not finish")
	_expect(failures, int(wiring.match_state["payout"]["burned"]) == 0,
		"spleef payout burned")
	_expect(failures, not wiring.spleef.auto_run_director,
		"spleef director must stay off")

	# Parkour: NPC race finishes; player checkpoint + fall paths.
	var wiring2 = load("res://scripts/wiring_b.gd").new()
	wiring2.start_match({"mode": "parkour", "combatants": 4,
		"npc_skill": 4, "entry_fee": 5},
		{"player_name": "You", "seed": 7})
	var cp1: Vector3 = Vector3(ARENA_BASE) \
		+ (wiring2.parkour.checkpoints[1]["pos"] as Vector3) \
		+ Vector3(0.5, 0.0, 0.5)
	var ev: Array = wiring2.party_tick(0.1, {"player_pos": cp1})
	_expect(failures, int(wiring2.parkour.runners["player"]
		["checkpoint_index"]) == 1, "player checkpoint 1")
	var ev2: Array = wiring2.party_tick(0.1,
		{"player_pos": cp1 + Vector3(0, -20, 0)})
	var teleported := false
	for e in ev2:
		if str(e.get("kind", "")) == "party_teleport":
			teleported = true
	_expect(failures, teleported, "player fall respawn teleport")
	guard = 0
	while not bool(wiring2.match_state.get("finished", false)) \
			and guard < 4000:
		wiring2.party_tick(0.1,
			{"player_pos": Vector3(ARENA_BASE)
				+ Vector3(0.5, 2.0, 0.5)})
		guard += 1
	_expect(failures, bool(wiring2.match_state.get("finished", false)),
		"parkour match did not finish (NPC winner)")
	_expect(failures, int(wiring2.match_state["payout"]["burned"]) == 0,
		"parkour payout burned")

	# Tower defense: prep builds, waves run, victory splits pool.
	var wiring3 = load("res://scripts/wiring_b.gd").new()
	wiring3.start_match({"mode": "tower_defense", "combatants": 4,
		"npc_skill": 3, "entry_fee": 10},
		{"player_name": "You", "seed": 9})
	var placed: Dictionary = wiring3.td_player_place("ember_brazier")
	_expect(failures, bool(placed.get("ok", false)),
		"player tower place")
	_expect(failures, wiring3.tower_defense.get_wallet("player")
		== 150, "player tower gold deducted")
	guard = 0
	while not bool(wiring3.match_state.get("finished", false)) \
			and guard < 8000:
		wiring3.party_tick(0.1,
			{"player_pos": Vector3(ARENA_BASE)
				+ Vector3(12.5, 1.0, 6.5)})
		guard += 1
	_expect(failures, bool(wiring3.match_state.get("finished", false)),
		"td match did not finish")
	_expect(failures, wiring3.tower_defense.towers.size() >= 4,
		"npc defenders built towers")
	_expect(failures, int(wiring3.match_state["payout"]["burned"]) == 0,
		"td payout burned")
	_expect(failures, not wiring3.tower_defense.auto_run_director,
		"td director must stay off")
	# Abort refunds in full.
	var wiring4 = load("res://scripts/wiring_b.gd").new()
	wiring4.start_match({"mode": "spleef", "combatants": 4,
		"entry_fee": 10}, {"player_name": "You"})
	wiring4.abort_match("test")
	_expect(failures, str(wiring4.match_state["payout"]["kind"])
		== "refund", "abort refunds")

	# Civic clock: lease expiry, treaty expiry, blessing expiry,
	# court stale + banish, tournament deadline seed + cancel.
	var civic = load("res://scripts/wiring_b.gd").new()
	var stalls = MarketStallsMod.new()
	stalls.register_stall("s1", "plaza", "owner1", "Argutus",
		"republic", Vector2i(0, 0), {"lease_end_day": 2})
	stalls.set_offer("s1", "owner1", "apple", 5, 7)
	var diplomacy = DiplomacyMod.new()
	diplomacy.make_peace("Argutus", "Rival", 0, 2)
	diplomacy.propose_treaty("Argutus", "Rival", "ally", 0, 2)
	var court = CourtMod.new()
	var filed: Dictionary = court.file_crime({
		"crime_type": "theft", "accused_npub": "npub_accused",
		"accuser_npub": "npub_accuser", "faction_id": "Argutus",
		"case_id": "case1", "ts": 1000})
	_expect(failures, bool(filed.get("ok", false)), "file crime")
	var faith = FaithMod.new()
	faith.register_shrine("shrine1", "Hearth Shrine", "Argutus",
		Vector2i(0, 0), "ember", "faction:Argutus")
	faith.apply_blessing("npub_actor", "hearth_warmth", "shrine1", 0)
	var tourn = TournamentsMod.new()
	var wallets := {"p1": 100, "p2": 100, "p3": 100,
		"arena_treasury": 0}
	tourn.create_tournament("Cup", "duel_1v1", "npub_host",
		{"tournament_id": "t1", "entry_fee": 10,
			"treasury_recipient": "arena_treasury"})
	tourn.register_entrant("t1", "p1", wallets)
	tourn.register_entrant("t1", "p2", wallets)
	tourn.create_tournament("Lonely Cup", "duel_1v1", "npub_host",
		{"tournament_id": "t2", "entry_fee": 10,
			"treasury_recipient": "arena_treasury"})
	tourn.register_entrant("t2", "p3", wallets)
	var ctx := {"world_day": 0.5, "now_ts": 1000,
		"market_stalls": stalls, "faction_diplomacy": diplomacy,
		"justice_court": court, "faith_rituals": faith,
		"tournaments": tourn, "wallets": wallets,
		"actor": "npub_actor", "faction_id": "Argutus", "day": 0}
	civic.civic_tick(0.1, ctx)
	# Blessing (300s) expires on the second-scale tick.
	var bless_ev: Array = civic.civic_tick(301.0, ctx)
	var bless_gone := false
	for e in bless_ev:
		if str(e.get("kind", "")) == "blessing_expired":
			bless_gone = true
	_expect(failures, bless_gone, "blessing expiry event")
	# Jump past every deadline: day 10.
	ctx["world_day"] = 10.5
	ctx["day"] = 10
	var day_ev: Array = civic.civic_tick(0.1, ctx)
	var kinds := {}
	for e in day_ev:
		kinds[str(e.get("kind", ""))] = true
	_expect(failures, kinds.has("stall_lease_expired"),
		"stall lease expiry")
	_expect(failures, str(stalls.get_stall("s1").get(
		"owner_id", "?")) == "", "stall vacant after expiry")
	_expect(failures, int(stalls.claim_escrow_items("owner1")
		.get("apple", 0)) == 7, "expired stock in escrow")
	_expect(failures, kinds.has("treaty_expired"),
		"treaty expiry")
	_expect(failures, str(diplomacy.get_relation("Argutus",
		"Rival")["relation"]) == "neutral", "truce lapsed neutral")
	_expect(failures, kinds.has("court_case_stale"),
		"court stale timer")
	_expect(failures, kinds.has("tournament_seeded"),
		"tournament deadline seed")
	_expect(failures, kinds.has("tournament_cancelled"),
		"tournament deadline cancel")
	_expect(failures, int(wallets["p3"]) == 100,
		"cancelled tournament refunded entrant")
	# Same day again: no double-fire.
	var again: Array = civic.civic_tick(0.1, ctx)
	_expect(failures, again.is_empty(), "civic tick idempotent")
	# Banish expiry by unix ts.
	var court2 = CourtMod.new()
	court2.file_crime({"crime_type": "grief",
		"accused_npub": "npub_bad", "accuser_npub": "npub_acc",
		"faction_id": "Argutus", "case_id": "case2", "ts": 100})
	court2.convene_trial("case2", "npub_judge", [], 100)
	court2.issue_verdict("case2", "banish",
		{"banish_until_ts": 5000, "ts": 200})
	var civic2 = load("res://scripts/wiring_b.gd").new()
	var banish_ev: Array = civic2.civic_tick(0.1,
		{"world_day": 1.5, "now_ts": 6000,
			"justice_court": court2})
	var banish_gone := false
	for e in banish_ev:
		if str(e.get("kind", "")) == "banish_expired":
			banish_gone = true
	_expect(failures, banish_gone, "banish expiry event")

	# Panels: all four snapshots normalize + bind; intents route
	# exactly once.
	var panels = CivicPanelsMod.new()
	var bind_res: Dictionary = civic.refresh_civic_panels(panels,
		ctx)
	for tab in ["diplomacy", "court", "faith", "tournaments"]:
		_expect(failures, bool(bind_res.get(tab, {}).get(
			"ok", false)), "panel bind " + tab)
		_expect(failures, not (panels.snapshots[tab].get(
			"rows", []) as Array).is_empty(), "panel rows " + tab)
	panels.free()
	var intent := {"tab": "tournaments",
		"action": "register_entrant", "row_id": "tournament:t2",
		"idempotency_key": "test-intent-1",
		"treasury_recipient": "arena_treasury"}
	var first: Dictionary = civic.on_civic_intent(intent, ctx)
	var second: Dictionary = civic.on_civic_intent(intent, ctx)
	_expect(failures, str(second.get("reason", ""))
		== "duplicate_intent", "intent exactly once")
	# Canonical tax untouched (read from modules).
	_expect(failures, MarketStallsMod.tax_rate_for_government(
		"fascist") == 10, "tax fascist 10")
	_expect(failures, MarketStallsMod.tax_rate_for_government(
		"republic") == 5, "tax standard 5")
	_expect(failures, MarketStallsMod.tax_rate_for_government(
		"oligarchy") == 1, "tax oligarchy 1")
	_expect(failures, MarketStallsMod.tax_rate_for_government(
		"anarchist") == 0, "tax anarchist 0")
	_expect(failures, not stalls.director_enabled
		and not diplomacy.director_enabled
		and not tourn.director_enabled
		and not court.get_director_autorun()
		and not faith.director_auto_run,
		"directors must stay off")
	# Persistence round-trip.
	var restored = load("res://scripts/wiring_b.gd").new()
	restored.from_dict(civic.to_dict())
	_expect(failures, restored.last_civic_day
		== civic.last_civic_day, "civic state round-trip")
	return failures
