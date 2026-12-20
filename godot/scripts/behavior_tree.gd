class_name BehaviorTree
extends RefCounted
## Behavior-tree NPC AI (adoption queue): selector / sequence /
## condition / action composites+leaves, plus inverter, succeeder,
## repeater, cooldown and parallel decorators. Trees are plain
## Dictionaries (serializable shape, mod-friendly); leaves hold
## Callables. Tick writes decisions into a blackboard Dictionary
## (ctx); the caller (main.gd / EcsRtsim near-tier) executes the
## resulting ctx["intent"] — movement via pathfinding, combat, trade.
## The tree itself never touches the scene tree, so it runs headless,
## server-side, and in selftest.
##
## Leaf contract: fn(ctx: Dictionary, delta: float) -> int status
## (SUCCESS / FAILURE / RUNNING). Conditions may return bool instead
## (true = SUCCESS). Composite memory: a RUNNING child is resumed
## next tick instead of restarting, unless params {"reactive": true}
## (re-evaluate from the first child every tick — right for guards
## who must notice a threat mid-patrol).
##
## Built-in NPC trees: villager_tree(), guard_tree(),
## mercenary_tree() for ECS citizens (blackboard via citizen_ctx()),
## and hostile_tree() / passive_tree() / neutral_tree() /
## villager_mob_tree() driving main.gd mobs (mob_tree_for()). Blackboard fields they read (all optional,
## missing = safe default):
##   hp, max_hp, hunger (0..100, high = hungry), has_food, is_night,
##   work_hours, threat_dist (blocks, -1/none = no threat),
##   enemy_visible, enemy_dist, alarm, at_post, post_dist,
##   contract_active, contract_paid, pay_overdue_days, employer_dist,
##   morale (0..100), better_offer, home_dist, at_home
## Intents they write: flee, eat, sleep, go_home, work, trade, idle,
## engage, call_backup, respond_alarm, patrol, return_post,
## demand_pay, quit_contract, defect, follow_employer, guard_camp.

const SUCCESS := 0
const FAILURE := 1
const RUNNING := 2

const STATUS_NAMES := {SUCCESS: "SUCCESS", FAILURE: "FAILURE",
	RUNNING: "RUNNING"}
const NODE_TYPES := ["selector", "sequence", "parallel", "condition",
	"action", "inverter", "succeeder", "repeater", "cooldown"]


# ---------------------------------------------------------------------------
# Builders
# ---------------------------------------------------------------------------

static func selector(name: String, children: Array,
		params: Dictionary = {}) -> Dictionary:
	return {"type": "selector", "name": name, "children": children,
		"params": params, "state": {}}


static func sequence(name: String, children: Array,
		params: Dictionary = {}) -> Dictionary:
	return {"type": "sequence", "name": name, "children": children,
		"params": params, "state": {}}


static func parallel(name: String, children: Array,
		success_threshold: int = 1) -> Dictionary:
	return {"type": "parallel", "name": name, "children": children,
		"params": {"success_threshold": success_threshold}, "state": {}}


static func condition(name: String, fn: Callable) -> Dictionary:
	return {"type": "condition", "name": name, "fn": fn,
		"children": [], "params": {}, "state": {}}


static func action(name: String, fn: Callable) -> Dictionary:
	return {"type": "action", "name": name, "fn": fn,
		"children": [], "params": {}, "state": {}}


static func inverter(child: Dictionary) -> Dictionary:
	return {"type": "inverter", "name": "not:" + str(child["name"]),
		"children": [child], "params": {}, "state": {}}


static func succeeder(child: Dictionary) -> Dictionary:
	return {"type": "succeeder", "name": "try:" + str(child["name"]),
		"children": [child], "params": {}, "state": {}}


static func repeater(child: Dictionary, times: int) -> Dictionary:
	return {"type": "repeater", "name": "repeat%d:%s" % [times,
		str(child["name"])], "children": [child],
		"params": {"times": times}, "state": {}}


static func cooldown(child: Dictionary, seconds: float) -> Dictionary:
	return {"type": "cooldown", "name": "cooldown:%s" % str(child["name"]),
		"children": [child], "params": {"seconds": seconds},
		"state": {"left": 0.0}}


# ---------------------------------------------------------------------------
# Tick
# ---------------------------------------------------------------------------

static func tick(node: Dictionary, ctx: Dictionary,
		delta: float = 0.05) -> int:
	match str(node.get("type", "")):
		"condition", "action":
			return _tick_leaf(node, ctx, delta)
		"selector":
			return _tick_selector(node, ctx, delta)
		"sequence":
			return _tick_sequence(node, ctx, delta)
		"parallel":
			return _tick_parallel(node, ctx, delta)
		"inverter":
			var s := tick(node["children"][0], ctx, delta)
			if s == SUCCESS:
				return FAILURE
			if s == FAILURE:
				return SUCCESS
			return RUNNING
		"succeeder":
			var s2 := tick(node["children"][0], ctx, delta)
			return RUNNING if s2 == RUNNING else SUCCESS
		"repeater":
			return _tick_repeater(node, ctx, delta)
		"cooldown":
			return _tick_cooldown(node, ctx, delta)
		_:
			_ctx_error(ctx, "unknown node type in '%s'" % str(
				node.get("name", "?")))
			return FAILURE


static func _tick_leaf(node: Dictionary, ctx: Dictionary,
		delta: float) -> int:
	var fn: Variant = node.get("fn")
	if not (fn is Callable) or not (fn as Callable).is_valid():
		_ctx_error(ctx, "leaf '%s' has no valid fn" % str(node["name"]))
		return FAILURE
	var result: Variant = (fn as Callable).call(ctx, delta)
	if result is bool:
		return SUCCESS if result else FAILURE
	var status := int(result)
	if status < SUCCESS or status > RUNNING:
		_ctx_error(ctx, "leaf '%s' returned bad status %d" % [
			str(node["name"]), status])
		return FAILURE
	return status


static func _start_index(node: Dictionary) -> int:
	if bool((node["params"] as Dictionary).get("reactive", false)):
		return 0
	return int((node["state"] as Dictionary).get("running_child", 0))


static func _tick_selector(node: Dictionary, ctx: Dictionary,
		delta: float) -> int:
	# First child that succeeds (or is running) wins; all fail = fail.
	var children: Array = node["children"]
	for i in range(_start_index(node), children.size()):
		var s := tick(children[i], ctx, delta)
		if s == RUNNING:
			node["state"]["running_child"] = i
			return RUNNING
		if s == SUCCESS:
			node["state"].erase("running_child")
			return SUCCESS
	node["state"].erase("running_child")
	return FAILURE


static func _tick_sequence(node: Dictionary, ctx: Dictionary,
		delta: float) -> int:
	# All children must succeed; first failure/running stops the chain.
	var children: Array = node["children"]
	for i in range(_start_index(node), children.size()):
		var s := tick(children[i], ctx, delta)
		if s == RUNNING:
			node["state"]["running_child"] = i
			return RUNNING
		if s == FAILURE:
			node["state"].erase("running_child")
			return FAILURE
	node["state"].erase("running_child")
	return SUCCESS


static func _tick_parallel(node: Dictionary, ctx: Dictionary,
		delta: float) -> int:
	var threshold := int((node["params"] as Dictionary).get(
		"success_threshold", 1))
	var successes := 0
	var running := 0
	for child in node["children"]:
		var s := tick(child, ctx, delta)
		if s == SUCCESS:
			successes += 1
		elif s == RUNNING:
			running += 1
	if successes >= threshold:
		return SUCCESS
	if running > 0:
		return RUNNING
	return FAILURE


static func _tick_repeater(node: Dictionary, ctx: Dictionary,
		delta: float) -> int:
	var times := int((node["params"] as Dictionary).get("times", 1))
	var done := int((node["state"] as Dictionary).get("done", 0))
	while done < times:
		var s := tick(node["children"][0], ctx, delta)
		if s == RUNNING:
			node["state"]["done"] = done
			return RUNNING
		if s == FAILURE:
			node["state"]["done"] = 0
			return FAILURE
		done += 1
	node["state"]["done"] = 0
	return SUCCESS


static func _tick_cooldown(node: Dictionary, ctx: Dictionary,
		delta: float) -> int:
	var left := float((node["state"] as Dictionary).get("left", 0.0))
	if left > 0.0:
		node["state"]["left"] = maxf(left - delta, 0.0)
		return FAILURE
	var s := tick(node["children"][0], ctx, delta)
	if s == SUCCESS:
		node["state"]["left"] = float(
			(node["params"] as Dictionary).get("seconds", 1.0))
	return s


static func reset(node: Dictionary) -> void:
	node["state"] = {}
	if node["type"] == "cooldown":
		node["state"] = {"left": 0.0}
	for child in node.get("children", []):
		reset(child)


static func _ctx_error(ctx: Dictionary, message: String) -> void:
	if not ctx.has("bt_errors"):
		ctx["bt_errors"] = []
	(ctx["bt_errors"] as Array).append(message)


# ---------------------------------------------------------------------------
# Introspection (debug dumps, mod docs, validation)
# ---------------------------------------------------------------------------

static func describe(node: Dictionary, indent: int = 0) -> String:
	var line := "  ".repeat(indent) + str(node.get("type", "?")) \
		+ " " + str(node.get("name", "?"))
	var lines: Array = [line]
	for child in node.get("children", []):
		lines.append(describe(child, indent + 1))
	return "\n".join(lines)


static func validate(node: Dictionary) -> Array:
	var errors: Array = []
	_validate_into(node, errors)
	return errors


static func _validate_into(node: Dictionary, errors: Array) -> void:
	var node_type := str(node.get("type", ""))
	var node_name := str(node.get("name", "?"))
	if not NODE_TYPES.has(node_type):
		errors.append("'%s': unknown type '%s'" % [node_name, node_type])
		return
	var children: Array = node.get("children", [])
	match node_type:
		"condition", "action":
			var fn: Variant = node.get("fn")
			if not (fn is Callable) or not (fn as Callable).is_valid():
				errors.append("'%s': leaf without valid fn" % node_name)
			if not children.is_empty():
				errors.append("'%s': leaf with children" % node_name)
		"selector", "sequence", "parallel":
			if children.is_empty():
				errors.append("'%s': empty composite" % node_name)
		"inverter", "succeeder", "repeater", "cooldown":
			if children.size() != 1:
				errors.append("'%s': decorator needs exactly 1 child"
					% node_name)
	for child in children:
		_validate_into(child, errors)


# ---------------------------------------------------------------------------
# Blackboard helpers for the built-in trees
# ---------------------------------------------------------------------------

static func _num(ctx: Dictionary, key: String, fallback: float) -> float:
	return float(ctx.get(key, fallback))


static func _intent(name: String) -> Callable:
	return func(ctx: Dictionary, _delta: float) -> int:
		ctx["intent"] = name
		return SUCCESS


static func _cond(fn: Callable) -> Callable:
	return fn


# ---------------------------------------------------------------------------
# Built-in NPC trees
# ---------------------------------------------------------------------------

static func villager_tree() -> Dictionary:
	return selector("villager", [
		sequence("flee_threat", [
			condition("threat_close", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					var dist := _num(ctx, "threat_dist", -1.0)
					return dist >= 0.0 and dist < 14.0)),
			action("flee", _intent("flee")),
		]),
		sequence("eat", [
			condition("hungry", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return _num(ctx, "hunger", 0.0) >= 70.0)),
			condition("has_food", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("has_food", false)))),
			action("eat", _intent("eat")),
		]),
		sequence("sleep_at_night", [
			condition("is_night", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("is_night", false)))),
			selector("home_or_sleep", [
				sequence("already_home", [
					condition("at_home", _cond(
						func(ctx: Dictionary, _d: float) -> bool:
							return bool(ctx.get("at_home", false)))),
					action("sleep", _intent("sleep")),
				]),
				action("go_home", _intent("go_home")),
			]),
		]),
		sequence("work", [
			condition("work_hours", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("work_hours", true)))),
			action("work", _intent("work")),
		]),
		action("idle", _intent("idle")),
	], {"reactive": true})


static func guard_tree() -> Dictionary:
	return selector("guard", [
		sequence("engage_enemy", [
			condition("enemy_visible", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("enemy_visible", false)))),
			selector("fight_or_backup", [
				sequence("wounded", [
					condition("hp_low", _cond(
						func(ctx: Dictionary, _d: float) -> bool:
							var max_hp := maxf(
								_num(ctx, "max_hp", 20.0), 1.0)
							return _num(ctx, "hp", max_hp) / max_hp < 0.3)),
					action("call_backup", _intent("call_backup")),
				]),
				action("engage", _intent("engage")),
			]),
		]),
		sequence("answer_alarm", [
			condition("alarm", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("alarm", false)))),
			action("respond_alarm", _intent("respond_alarm")),
		]),
		sequence("return_to_post", [
			condition("away_from_post", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return _num(ctx, "post_dist", 0.0) > 24.0)),
			action("return_post", _intent("return_post")),
		]),
		action("patrol", _intent("patrol")),
	], {"reactive": true})


static func mercenary_tree() -> Dictionary:
	# Coin first: an unpaid mercenary does not fight for free, and a
	# demoralized one with a better offer walks. No burned money, no
	# free swords — the contract is the faction's ledger problem.
	return selector("mercenary", [
		sequence("defect", [
			condition("morale_broken", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return _num(ctx, "morale", 50.0) < 20.0)),
			condition("better_offer", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("better_offer", false)))),
			action("defect", _intent("defect")),
		]),
		sequence("unpaid", [
			condition("contract_active", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("contract_active", false)))),
			condition("pay_overdue", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return _num(ctx, "pay_overdue_days", 0.0) >= 1.0)),
			selector("demand_or_quit", [
				sequence("long_overdue", [
					condition("overdue_3d", _cond(
						func(ctx: Dictionary, _d: float) -> bool:
							return _num(ctx, "pay_overdue_days", 0.0) >= 3.0)),
					action("quit_contract", _intent("quit_contract")),
				]),
				action("demand_pay", _intent("demand_pay")),
			]),
		]),
		sequence("fight_for_contract", [
			condition("contract_active", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("contract_active", false)))),
			condition("enemy_visible", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("enemy_visible", false)))),
			action("engage", _intent("engage")),
		]),
		sequence("follow_employer", [
			condition("contract_active", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("contract_active", false)))),
			condition("employer_far", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return _num(ctx, "employer_dist", 0.0) > 12.0)),
			action("follow_employer", _intent("follow_employer")),
		]),
		action("guard_camp", _intent("guard_camp")),
	], {"reactive": true})


static func tree_for_role(role: String) -> Dictionary:
	match role:
		"guard":
			return guard_tree()
		"mercenary":
			return mercenary_tree()
		_:
			return villager_tree()


# ---------------------------------------------------------------------------
# Mob trees (driving main.gd mobs) + citizen blackboard builder
# ---------------------------------------------------------------------------
## Mob blackboard fields (all optional, missing = safe default):
##   hp, max_hp, player_dist, threat_dist (nearest monster, villager),
##   fleeing (recently hurt), shy (deer/fox), ranged, low_hp_flee
##   (goblin), crop_near (goblin), provoked (neutral aggro / bear
##   proximity), tamed, owner_dist, hostile_near (guard pets),
##   love (breeding), graze_phase (0..1, deterministic per mob),
##   hunger, has_food, is_night, work_hours, home_dist, at_home
## Intents written (plus ctx["speed_mult"]): flee, chase, attack,
## kite, shoot, steal_crop, graze, wander, seek_mate, follow_owner,
## guard_owner, trade, eat, sleep, go_home, work, idle. main.gd
## executes generic intents itself; steal_crop / seek_mate /
## follow_owner / guard_owner fall through to its existing special
## execution (crop theft, breeding pairs, pet targeting) — the tree
## still owns the decision, recorded as mob["bt_intent"].

static func _intent_ms(name: String, speed_mult: float) -> Callable:
	return func(ctx: Dictionary, _delta: float) -> int:
		ctx["intent"] = name
		ctx["speed_mult"] = speed_mult
		return SUCCESS


static func _cond_flag(key: String) -> Callable:
	return func(ctx: Dictionary, _d: float) -> bool:
		return bool(ctx.get(key, false))


static func _tamed_branch() -> Dictionary:
	return sequence("tamed", [
		condition("tamed", _cond_flag("tamed")),
		selector("pet_duty", [
			sequence("guard", [
				condition("hostile_near", _cond_flag("hostile_near")),
				action("guard_owner", _intent_ms("guard_owner", 1.4)),
			]),
			sequence("follow", [
				condition("owner_far", _cond(
					func(ctx: Dictionary, _d: float) -> bool:
						return _num(ctx, "owner_dist", 0.0) > 3.0)),
				action("follow_owner", _intent_ms("follow_owner", 1.4)),
			]),
			action("idle", _intent_ms("idle", 0.0)),
		]),
	])


static func _graze_wander() -> Dictionary:
	return selector("graze_or_wander", [
		sequence("graze", [
			condition("graze_phase", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return _num(ctx, "graze_phase", 1.0) < 0.35)),
			action("graze", _intent_ms("graze", 0.0)),
		]),
		action("wander", _intent_ms("wander", 1.0)),
	])


static func hostile_tree() -> Dictionary:
	return selector("hostile", [
		sequence("flee", [
			selector("flee_why", [
				condition("fleeing", _cond_flag("fleeing")),
				condition("low_hp_flee", _cond_flag("low_hp_flee")),
			]),
			action("flee", _intent_ms("flee", 1.3)),
		]),
		sequence("ranged", [
			condition("ranged", _cond_flag("ranged")),
			condition("player_in_range", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return _num(ctx, "player_dist", 999.0) < 26.0)),
			selector("kite_shoot_chase", [
				sequence("too_close", [
					condition("player_close", _cond(
						func(ctx: Dictionary, _d: float) -> bool:
							return _num(ctx, "player_dist", 999.0) < 8.0)),
					action("kite", _intent_ms("kite", 1.0)),
				]),
				sequence("shooting_band", [
					condition("player_mid", _cond(
						func(ctx: Dictionary, _d: float) -> bool:
							return _num(ctx, "player_dist", 999.0) <= 16.0)),
					action("shoot", _intent_ms("shoot", 1.0)),
				]),
				action("chase", _intent_ms("chase", 1.0)),
			]),
		]),
		sequence("raid_crops", [
			condition("crop_near", _cond_flag("crop_near")),
			action("steal_crop", _intent_ms("steal_crop", 1.0)),
		]),
		sequence("hunt_player", [
			condition("player_near", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return _num(ctx, "player_dist", 999.0) < 24.0)),
			selector("attack_or_chase", [
				sequence("in_reach", [
					condition("player_in_reach", _cond(
						func(ctx: Dictionary, _d: float) -> bool:
							return _num(ctx, "player_dist", 999.0) < 1.5)),
					action("attack", _intent_ms("attack", 1.0)),
				]),
				action("chase", _intent_ms("chase", 1.0)),
			]),
		]),
		action("wander", _intent_ms("wander", 1.0)),
	], {"reactive": true})


static func passive_tree() -> Dictionary:
	return selector("passive", [
		sequence("flee", [
			selector("flee_why", [
				condition("fleeing", _cond_flag("fleeing")),
				sequence("shy", [
					condition("is_shy", _cond_flag("shy")),
					condition("player_close", _cond(
						func(ctx: Dictionary, _d: float) -> bool:
							return _num(ctx, "player_dist", 999.0) < 10.0)),
				]),
			]),
			action("flee", _intent_ms("flee", 1.3)),
		]),
		_tamed_branch(),
		sequence("seek_mate", [
			condition("in_love", _cond_flag("love")),
			action("seek_mate", _intent_ms("seek_mate", 1.5)),
		]),
		_graze_wander(),
	], {"reactive": true})


static func neutral_tree() -> Dictionary:
	return selector("neutral", [
		sequence("flee", [
			condition("fleeing", _cond_flag("fleeing")),
			action("flee", _intent_ms("flee", 1.3)),
		]),
		_tamed_branch(),
		sequence("provoked", [
			condition("provoked", _cond_flag("provoked")),
			selector("attack_or_chase", [
				sequence("in_reach", [
					condition("player_in_reach", _cond(
						func(ctx: Dictionary, _d: float) -> bool:
							return _num(ctx, "player_dist", 999.0) < 1.6)),
					action("attack", _intent_ms("attack", 1.0)),
				]),
				action("chase", _intent_ms("chase", 1.0)),
			]),
		]),
		sequence("seek_mate", [
			condition("in_love", _cond_flag("love")),
			action("seek_mate", _intent_ms("seek_mate", 1.5)),
		]),
		_graze_wander(),
	], {"reactive": true})


static func villager_mob_tree() -> Dictionary:
	# The embodied villager mob: same priorities as the ECS citizen
	# villager_tree, plus standing to trade when the player is near
	# during the day. Speed multipliers ride along for main.gd.
	return selector("villager_mob", [
		sequence("flee_threat", [
			condition("threat_close", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					var dist := _num(ctx, "threat_dist", -1.0)
					return dist >= 0.0 and dist < 14.0)),
			action("flee", _intent_ms("flee", 1.3)),
		]),
		sequence("flee_hurt", [
			condition("fleeing", _cond_flag("fleeing")),
			action("flee", _intent_ms("flee", 1.3)),
		]),
		sequence("eat", [
			condition("hungry", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return _num(ctx, "hunger", 0.0) >= 70.0)),
			condition("has_food", _cond_flag("has_food")),
			action("eat", _intent_ms("eat", 0.0)),
		]),
		sequence("sleep_at_night", [
			condition("is_night", _cond_flag("is_night")),
			selector("home_or_sleep", [
				sequence("already_home", [
					condition("at_home", _cond_flag("at_home")),
					action("sleep", _intent_ms("sleep", 0.0)),
				]),
				action("go_home", _intent_ms("go_home", 1.0)),
			]),
		]),
		sequence("trade", [
			condition("work_hours", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("work_hours", true)))),
			condition("player_near", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return _num(ctx, "player_dist", 999.0) < 4.0)),
			action("trade", _intent_ms("trade", 0.0)),
		]),
		sequence("work", [
			condition("work_hours", _cond(
				func(ctx: Dictionary, _d: float) -> bool:
					return bool(ctx.get("work_hours", true)))),
			action("work", _intent_ms("work", 0.6)),
		]),
		action("idle", _intent_ms("idle", 0.0)),
	], {"reactive": true})


static func mob_tree_for(mob_type: String, def: Dictionary) -> Dictionary:
	## Pick the driving tree from the mob definition main.gd owns.
	if mob_type == "villager":
		return villager_mob_tree()
	if bool(def.get("hostile", false)):
		return hostile_tree()
	if bool(def.get("neutral", false)):
		return neutral_tree()
	return passive_tree()


static func citizen_ctx(comps: Dictionary, env: Dictionary) -> Dictionary:
	## ECS citizen components + world env -> blackboard the citizen
	## trees (villager/guard/mercenary) actually read. env keys:
	## hour, is_night, work_hours, threat_dist, enemy_visible,
	## enemy_dist, alarm. Missing pieces default safe.
	var needs: Dictionary = comps.get("needs", {})
	var job: Dictionary = comps.get("job", {})
	var citizen: Dictionary = comps.get("citizen", {})
	var health: Dictionary = comps.get("health", {})
	var pos: Vector3 = comps.get("position", {}).get("pos", Vector3.ZERO)
	var home_pos: Vector3 = job.get("home_pos", pos)
	var work_pos: Vector3 = job.get("work_pos", pos)
	var hour := float(env.get("hour", 12.0))
	var ctx := {
		"hp": float(health.get("hp", 20.0)),
		"max_hp": float(health.get("max_hp", 20.0)),
		"hunger": float(needs.get("hunger",
			citizen.get("hunger", 0.0))),
		"energy": float(needs.get("energy", 80.0)),
		"morale": float(needs.get("morale",
			citizen.get("morale", 50.0))),
		"has_food": int(needs.get("food", 0)) > 0 \
			or bool(job.get("has_food", false)),
		"hour": hour,
		"is_night": bool(env.get("is_night",
			hour < 5.5 or hour >= 18.5)),
		"work_hours": bool(env.get("work_hours",
			hour >= 7.0 and hour < 17.0)),
		"threat_dist": float(env.get("threat_dist", -1.0)),
		"enemy_visible": bool(env.get("enemy_visible", false)),
		"enemy_dist": float(env.get("enemy_dist", -1.0)),
		"alarm": bool(env.get("alarm", false)),
		"home_dist": pos.distance_to(home_pos),
		"at_home": pos.distance_to(home_pos) < 2.0,
		"work_dist": pos.distance_to(work_pos),
		"at_work": pos.distance_to(work_pos) < 2.0,
		"post_dist": pos.distance_to(work_pos),
		"at_post": pos.distance_to(work_pos) < 2.0,
		"contract_active": bool(job.get("contract_active", false)),
		"contract_paid": bool(job.get("contract_paid", true)),
		"pay_overdue_days": float(job.get("pay_overdue_days", 0.0)),
		"employer_dist": float(env.get("employer_dist", 0.0)),
		"better_offer": bool(job.get("better_offer", false)),
		"intent": "",
	}
	return ctx


# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func _intent_of(tree: Dictionary, ctx: Dictionary) -> String:
	ctx.erase("intent")
	tick(tree, ctx, 0.05)
	return str(ctx.get("intent", ""))


static func selftest() -> Array:
	var failures: Array = []

	# Composite semantics.
	var yes := condition("yes", func(_c: Dictionary, _d: float) -> bool:
		return true)
	var no := condition("no", func(_c: Dictionary, _d: float) -> bool:
		return false)
	if tick(selector("s", [no, yes]), {}) != SUCCESS:
		failures.append("selector picks first success")
	if tick(selector("s", [no, no]), {}) != FAILURE:
		failures.append("selector all-fail")
	if tick(sequence("s", [yes, yes]), {}) != SUCCESS:
		failures.append("sequence all-success")
	if tick(sequence("s", [yes, no]), {}) != FAILURE:
		failures.append("sequence stops at failure")
	if tick(inverter(no), {}) != SUCCESS:
		failures.append("inverter")
	if tick(succeeder(no), {}) != SUCCESS:
		failures.append("succeeder")
	if tick(parallel("p", [yes, no], 1), {}) != SUCCESS:
		failures.append("parallel threshold met")
	if tick(parallel("p", [yes, no], 2), {}) != FAILURE:
		failures.append("parallel threshold unmet")

	# RUNNING memory: sequence resumes at the running child, and a
	# reactive selector re-checks higher-priority branches.
	var calls: Array = []
	var slow := action("slow", func(_c: Dictionary, _d: float) -> int:
		calls.append("slow")
		return RUNNING if calls.size() < 2 else SUCCESS)
	var after := action("after", func(_c: Dictionary, _d: float) -> int:
		calls.append("after")
		return SUCCESS)
	var seq := sequence("seq", [slow, after])
	if tick(seq, {}) != RUNNING or tick(seq, {}) != SUCCESS:
		failures.append("sequence running resume")
	if calls != ["slow", "slow", "after"]:
		failures.append("sequence resume order: " + str(calls))

	# Repeater + cooldown.
	var count := [0]
	var bump := action("bump", func(_c: Dictionary, _d: float) -> int:
		count[0] += 1
		return SUCCESS)
	if tick(repeater(bump, 3), {}) != SUCCESS or count[0] != 3:
		failures.append("repeater runs N times")
	var cooled := cooldown(bump, 1.0)
	tick(cooled, {}, 0.05)
	if tick(cooled, {}, 0.05) != FAILURE:
		failures.append("cooldown blocks immediate rerun")
	tick(cooled, {}, 1.0)
	if tick(cooled, {}, 0.05) != SUCCESS:
		failures.append("cooldown expires")

	# Validation catches malformed trees; built-ins are clean.
	if validate({"type": "selector", "name": "empty", "children": [],
			"params": {}, "state": {}}).is_empty():
		failures.append("validate empty composite")
	if validate({"type": "action", "name": "nofn", "children": [],
			"params": {}, "state": {}}).is_empty():
		failures.append("validate leaf without fn")
	for role in ["villager", "guard", "mercenary"]:
		var tree := tree_for_role(role)
		if not validate(tree).is_empty():
			failures.append("built-in tree valid: " + role)
		if describe(tree).find(role) < 0:
			failures.append("describe names tree: " + role)

	# Villager scenarios.
	var villager := villager_tree()
	if _intent_of(villager, {"threat_dist": 5.0}) != "flee":
		failures.append("villager flees threat")
	if _intent_of(villager, {"hunger": 90.0, "has_food": true}) != "eat":
		failures.append("villager eats")
	if _intent_of(villager, {"hunger": 90.0, "has_food": false,
			"work_hours": true}) != "work":
		failures.append("villager without food works")
	if _intent_of(villager, {"is_night": true, "at_home": true}) != "sleep":
		failures.append("villager sleeps at home")
	if _intent_of(villager, {"is_night": true, "at_home": false}) != "go_home":
		failures.append("villager goes home at night")
	if _intent_of(villager, {"work_hours": false}) != "idle":
		failures.append("villager idles off-hours")
	# Threat outranks hunger and night (reactive priority).
	if _intent_of(villager, {"threat_dist": 3.0, "hunger": 99.0,
			"has_food": true, "is_night": true}) != "flee":
		failures.append("villager threat priority")

	# Guard scenarios.
	var guard := guard_tree()
	if _intent_of(guard, {"enemy_visible": true, "hp": 20.0,
			"max_hp": 20.0}) != "engage":
		failures.append("guard engages")
	if _intent_of(guard, {"enemy_visible": true, "hp": 4.0,
			"max_hp": 20.0}) != "call_backup":
		failures.append("wounded guard calls backup")
	if _intent_of(guard, {"alarm": true}) != "respond_alarm":
		failures.append("guard answers alarm")
	if _intent_of(guard, {"post_dist": 40.0}) != "return_post":
		failures.append("guard returns to post")
	if _intent_of(guard, {}) != "patrol":
		failures.append("guard patrols")

	# Mercenary scenarios: coin gates the sword.
	var merc := mercenary_tree()
	if _intent_of(merc, {"contract_active": true,
			"enemy_visible": true}) != "engage":
		failures.append("paid mercenary fights")
	if _intent_of(merc, {"contract_active": true, "pay_overdue_days": 1.0,
			"enemy_visible": true}) != "demand_pay":
		failures.append("unpaid mercenary demands pay before fighting")
	if _intent_of(merc, {"contract_active": true,
			"pay_overdue_days": 4.0}) != "quit_contract":
		failures.append("long-unpaid mercenary quits")
	if _intent_of(merc, {"morale": 10.0, "better_offer": true,
			"contract_active": true}) != "defect":
		failures.append("demoralized mercenary defects")
	if _intent_of(merc, {"contract_active": true,
			"employer_dist": 30.0}) != "follow_employer":
		failures.append("mercenary follows employer")
	if _intent_of(merc, {}) != "guard_camp":
		failures.append("idle mercenary guards camp")

	# Mob trees: hostile / passive / neutral / villager.
	for mob_tree in [hostile_tree(), passive_tree(), neutral_tree(),
			villager_mob_tree()]:
		if not validate(mob_tree).is_empty():
			failures.append("mob tree invalid: " + str(mob_tree["name"]))
	if str(mob_tree_for("villager", {})["name"]) != "villager_mob" \
			or str(mob_tree_for("husk", {"hostile": true})["name"]) \
				!= "hostile" \
			or str(mob_tree_for("wolf", {"neutral": true})["name"]) \
				!= "neutral" \
			or str(mob_tree_for("cow", {})["name"]) != "passive":
		failures.append("mob_tree_for mapping wrong")
	var hostile := hostile_tree()
	if _intent_of(hostile, {"player_dist": 10.0}) != "chase" \
			or _intent_of(hostile, {"player_dist": 1.0}) != "attack" \
			or _intent_of(hostile, {"player_dist": 40.0}) != "wander" \
			or _intent_of(hostile, {"player_dist": 10.0,
				"fleeing": true}) != "flee":
		failures.append("hostile chase/attack/wander/flee wrong")
	if _intent_of(hostile, {"ranged": true, "player_dist": 5.0}) \
				!= "kite" \
			or _intent_of(hostile, {"ranged": true,
				"player_dist": 12.0}) != "shoot" \
			or _intent_of(hostile, {"ranged": true,
				"player_dist": 20.0}) != "chase" \
			or _intent_of(hostile, {"ranged": true,
				"player_dist": 30.0}) != "wander":
		failures.append("hostile ranged kite/shoot/chase wrong")
	if _intent_of(hostile, {"crop_near": true,
				"player_dist": 10.0}) != "steal_crop" \
			or _intent_of(hostile, {"crop_near": true,
				"low_hp_flee": true}) != "flee":
		failures.append("hostile goblin crop/flee wrong")
	var flee_ctx := {"player_dist": 5.0, "fleeing": true}
	tick(hostile, flee_ctx, 0.05)
	if absf(float(flee_ctx.get("speed_mult", 0.0)) - 1.3) > 0.001:
		failures.append("mob tree speed_mult not written")
	var passive := passive_tree()
	if _intent_of(passive, {"graze_phase": 0.1}) != "graze" \
			or _intent_of(passive, {"graze_phase": 0.9}) != "wander" \
			or _intent_of(passive, {"shy": true,
				"player_dist": 5.0}) != "flee" \
			or _intent_of(passive, {"shy": true,
				"player_dist": 20.0, "graze_phase": 0.9}) != "wander" \
			or _intent_of(passive, {"love": true}) != "seek_mate" \
			or _intent_of(passive, {"tamed": true,
				"owner_dist": 10.0}) != "follow_owner" \
			or _intent_of(passive, {"tamed": true, "owner_dist": 1.0,
				"hostile_near": true}) != "guard_owner" \
			or _intent_of(passive, {"tamed": true,
				"owner_dist": 1.0}) != "idle":
		failures.append("passive graze/flee/mate/pet wrong")
	var neutral := neutral_tree()
	if _intent_of(neutral, {"graze_phase": 0.9}) != "wander" \
			or _intent_of(neutral, {"provoked": true,
				"player_dist": 5.0}) != "chase" \
			or _intent_of(neutral, {"provoked": true,
				"player_dist": 1.0}) != "attack" \
			or _intent_of(neutral, {"provoked": true,
				"fleeing": true, "player_dist": 5.0}) != "flee":
		failures.append("neutral provoked/flee wrong")
	var villager_mob := villager_mob_tree()
	if _intent_of(villager_mob, {"threat_dist": 5.0,
				"player_dist": 2.0}) != "flee" \
			or _intent_of(villager_mob, {"is_night": true,
				"at_home": false}) != "go_home" \
			or _intent_of(villager_mob, {"is_night": true,
				"at_home": true}) != "sleep" \
			or _intent_of(villager_mob, {"work_hours": true,
				"player_dist": 2.0}) != "trade" \
			or _intent_of(villager_mob, {"work_hours": true,
				"player_dist": 20.0}) != "work" \
			or _intent_of(villager_mob, {"work_hours": false,
				"player_dist": 20.0}) != "idle":
		failures.append("villager mob flee/home/trade/work wrong")

	# citizen_ctx: ECS components -> blackboard the trees read.
	var ctx := citizen_ctx({
		"position": {"pos": Vector3(10, 0, 0)},
		"needs": {"hunger": 80.0, "energy": 30.0, "morale": 60.0,
			"food": 2},
		"job": {"role": "farmer", "home_pos": Vector3.ZERO,
			"work_pos": Vector3(11, 0, 0)},
		"health": {"hp": 15.0, "max_hp": 20.0},
	}, {"hour": 10.0, "threat_dist": -1.0})
	if float(ctx["hunger"]) != 80.0 or not bool(ctx["has_food"]) \
			or not bool(ctx["work_hours"]) or bool(ctx["is_night"]) \
			or bool(ctx["at_home"]) or not bool(ctx["at_work"]) \
			or absf(float(ctx["home_dist"]) - 10.0) > 0.001:
		failures.append("citizen_ctx fields wrong: " + str(ctx))
	if _intent_of(villager_tree(), ctx) != "eat":
		failures.append("citizen_ctx hungry villager does not eat")
	var night_ctx := citizen_ctx({
		"position": {"pos": Vector3(10, 0, 0)},
		"needs": {"hunger": 0.0, "food": 0},
		"job": {"home_pos": Vector3.ZERO},
	}, {"hour": 23.0})
	if not bool(night_ctx["is_night"]) \
			or _intent_of(villager_tree(), night_ctx) != "go_home":
		failures.append("citizen_ctx night villager does not go home")


	return failures
