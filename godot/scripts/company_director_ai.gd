class_name CompanyDirectorAi
extends RefCounted
## Deterministic, opt-in Company Director AI for Argutara (Round 6, Lane 3).
##
## IMPORTANT — OFFLINE PLUGIN ALIGNMENT NOTICE:
## In the sandbox environment, `docs/PLUGIN_SCOPE.md`, `docs/DESIGN.md`, and
## Tyler Berberian's Argutus Companies plugin source were unreadable offline.
## Rather than inventing divergent mechanics, every tunable threshold below
## (restock ratios, price bounds, payroll interval, tax schedule) is isolated
## as a documented conservative default pending integration verification.
##
## Hard Invariants (enforced unconditionally, even when opted in):
## 1. Opt-in default OFF both globally (`global_enabled = false`) and per
##    company (`enabled = false`, `auto_run = false`). Never runs actions,
##    never spends money, and never claims land unless explicitly opted in.
## 2. Never-claim-land: land claiming/expansion/seizure actions are always
##    rejected regardless of opt-in or imported federation events.
## 3. No-burn-money: every spend (restock, payroll, tax) requires a named
##    non-empty destination account/treasury. Zero coins are ever destroyed.
## 4. Uniform tax by governance type (no arbitrary per-company tax skew).
## 5. No bosses anywhere in decision tables or event schemas.
## 6. Godot 4.8 headless trap fix: inside `selftest()`, use `load()` and
##    untyped local vars (never `CompanyDirectorAi.new()`).

const DOMAIN := "company-director-ai"
const FED_KIND := 30078
const FED_TOPIC := "argutus-fed"
const MAX_APPLIED_IDS := 8192
const MAX_AUDIT_ENTRIES := 512

const DEFAULT_GLOBAL_ENABLED := false
const DEFAULT_COMPANY_ENABLED := false
const DEFAULT_AUTO_RUN := false

## Actions unconditionally forbidden to prevent unauthorized territorial expansion.
const FORBIDDEN_ACTION_TYPES := [
	"claim_land",
	"expand_claim",
	"annex_chunk",
	"buy_plot",
	"claim_chunk",
	"seize_land",
	"claim_territory",
]

## Allowed deterministic proposal action types.
const ALLOWED_ACTION_TYPES := [
	"restock_low_inventory",
	"adjust_price",
	"schedule_payroll",
	"open_stall",
	"pause_stall",
]

## Canonical uniform tax rates by government type (docs/DESIGN.md /
## tax_rates_canonical.gd). Unknown/non-canonical (e.g. guild) = 0%.
const GOV_TAX_RATES := {
	"fascist": 0.10,
	"monarchy": 0.05, "junta": 0.05, "theocracy": 0.05, "feudal": 0.05,
	"technocracy": 0.05, "republic": 0.05, "collective": 0.05,
	"oligarchy": 0.01,
	"anarchist": 0.0, "warband": 0.0, "wilderness": 0.0,
}

## Conservative decision-table thresholds.
## AMBIGUOUS OFFLINE: Confirm ratios/intervals against Argutus Companies plugin.
const RESTOCK_LOW_STOCK_RATIO := 0.25
const RESTOCK_TARGET_RATIO := 0.80
const HIGH_DEMAND_STOCK_RATIO := 0.20
const OVERSTOCK_RATIO := 0.85
const PRICE_MIN_MULTIPLIER := 0.70
const PRICE_MAX_MULTIPLIER := 1.40
const PRICE_STEP_RATIO := 0.05
const DEFAULT_PAYROLL_INTERVAL_TICKS := 240
const MIN_PAYROLL_RESERVE_MULT := 2.0

var node_id: String = "local"
var instance_id: String = "default"
var global_enabled: bool = DEFAULT_GLOBAL_ENABLED
var tax_treasury_default: String = "crown_treasury"

var _seq: int = 0
var _prev_event_id: String = ""
var _companies: Dictionary = {}
var _proposals: Dictionary = {}
var _accounts: Dictionary = {}
var _applied_ids: Array = []
var _applied_id_set: Dictionary = {}
var _audit_log: Array = []


func _init(p_node_id: String = "local", p_instance_id: String = "default") -> void:
	node_id = p_node_id if not p_node_id.strip_edges().is_empty() else "local"
	instance_id = p_instance_id if not p_instance_id.strip_edges().is_empty() else "default"
	global_enabled = DEFAULT_GLOBAL_ENABLED


func get_uniform_tax_rate(gov_type: String) -> float:
	var key = gov_type.strip_edges().to_lower()
	if GOV_TAX_RATES.has(key):
		return float(GOV_TAX_RATES[key])
	return 0.0


func set_global_enabled(enabled: bool, actor_npub: String = "", ts: int = 0) -> Dictionary:
	global_enabled = enabled
	_append_audit("global_opt_in", {
		"enabled": global_enabled,
		"actor_npub": actor_npub,
		"ts": ts,
	})
	return {"ok": true, "global_enabled": global_enabled}


func register_company(company_id: String, config: Dictionary = {}) -> Dictionary:
	var cid = company_id.strip_edges()
	if cid.is_empty():
		return {"ok": false, "error": "empty_company_id"}

	var gov_type = str(config.get("gov_type", "wilderness")).strip_edges().to_lower()
	if not GOV_TAX_RATES.has(gov_type):
		gov_type = "wilderness"

	var treasury_id = str(config.get("treasury_id", cid + "_treasury")).strip_edges()
	if treasury_id.is_empty():
		treasury_id = cid + "_treasury"

	var balance = int(max(0, int(config.get("balance", 0))))
	var company = {
		"company_id": cid,
		"name": str(config.get("name", cid)),
		# HARD DEFAULT OFF: callers must explicitly opt in via set_company_opt_in().
		"enabled": DEFAULT_COMPANY_ENABLED,
		"auto_run": DEFAULT_AUTO_RUN,
		"gov_type": gov_type,
		"treasury_id": treasury_id,
		"tax_treasury_id": str(config.get("tax_treasury_id", tax_treasury_default)).strip_edges(),
		"payroll_treasury_id": str(config.get("payroll_treasury_id", "")).strip_edges(),
		"balance": balance,
		"staff_count": int(max(0, int(config.get("staff_count", 0)))),
		"payroll_cost": int(max(0, int(config.get("payroll_cost", 0)))),
		"payroll_interval_ticks": int(max(1, int(config.get("payroll_interval_ticks", DEFAULT_PAYROLL_INTERVAL_TICKS)))),
		"last_payroll_tick": int(config.get("last_payroll_tick", 0)),
		"items": _deep_copy_dict(config.get("items", {})),
		"stalls": _deep_copy_dict(config.get("stalls", {})),
		"last_tick": int(config.get("last_tick", 0)),
		"updated_seq": int(config.get("updated_seq", 0)),
		"updated_ts": int(config.get("updated_ts", 0)),
		"updated_node": str(config.get("updated_node", node_id)),
		"updated_id": str(config.get("updated_id", "")),
	}
	_companies[cid] = company
	if not _accounts.has(treasury_id):
		_accounts[treasury_id] = balance
	_append_audit("company_registered", {
		"company_id": cid,
		"enabled": false,
		"auto_run": false,
		"gov_type": gov_type,
	})
	return {"ok": true, "company_id": cid, "enabled": false, "auto_run": false}


func set_company_opt_in(company_id: String, enabled: bool, auto_run: bool = false, actor_npub: String = "", ts: int = 0) -> Dictionary:
	var cid = company_id.strip_edges()
	if not _companies.has(cid):
		return {"ok": false, "error": "company_not_found"}
	var company: Dictionary = _companies[cid]
	company["enabled"] = enabled
	# Auto-run is strictly impossible when the company itself is disabled.
	company["auto_run"] = auto_run if enabled else false
	company["updated_ts"] = ts
	_companies[cid] = company
	_append_audit("company_opt_in", {
		"company_id": cid,
		"enabled": company["enabled"],
		"auto_run": company["auto_run"],
		"actor_npub": actor_npub,
		"ts": ts,
	})
	return {
		"ok": true,
		"company_id": cid,
		"enabled": company["enabled"],
		"auto_run": company["auto_run"],
	}


func get_company(company_id: String) -> Dictionary:
	var cid = company_id.strip_edges()
	if not _companies.has(cid):
		return {}
	return _deep_copy_dict(_companies[cid])


func is_action_forbidden(action_type: String) -> bool:
	var norm = action_type.strip_edges().to_lower()
	return FORBIDDEN_ACTION_TYPES.has(norm)


func validate_proposal_invariants(company_id: String, proposal: Dictionary) -> Dictionary:
	var action_type = str(proposal.get("action_type", "")).strip_edges().to_lower()
	if action_type.is_empty():
		return {"ok": false, "error": "missing_action_type"}
	if is_action_forbidden(action_type):
		return {"ok": false, "error": "forbidden_land_claim_invariant"}
	if not ALLOWED_ACTION_TYPES.has(action_type):
		return {"ok": false, "error": "unsupported_action_type"}

	if not _companies.has(company_id):
		return {"ok": false, "error": "company_not_found"}

	var company: Dictionary = _companies[company_id]
	if not global_enabled:
		return {"ok": false, "error": "global_director_disabled"}
	if not bool(company.get("enabled", false)):
		return {"ok": false, "error": "company_director_disabled"}

	var amount = int(proposal.get("amount", 0))
	if amount < 0:
		return {"ok": false, "error": "negative_amount_forbidden"}

	# No-burn-money invariant: any spend must name a non-empty destination account.
	if amount > 0:
		var payee_id = str(proposal.get("payee_id", "")).strip_edges()
		if payee_id.is_empty():
			return {"ok": false, "error": "missing_payee_no_burn_invariant"}
		var tax_amount = int(proposal.get("tax_amount", 0))
		if tax_amount > 0:
			var tax_treasury = str(proposal.get("tax_treasury_id", "")).strip_edges()
			if tax_treasury.is_empty():
				return {"ok": false, "error": "missing_tax_treasury_no_burn_invariant"}
		if int(company.get("balance", 0)) < amount + tax_amount:
			return {"ok": false, "error": "insufficient_balance"}

	if action_type == "adjust_price":
		var item_id = str(proposal.get("target_id", "")).strip_edges()
		var items: Dictionary = company.get("items", {})
		if not items.has(item_id):
			return {"ok": false, "error": "item_not_found"}
		var item: Dictionary = items[item_id]
		var base_price = float(max(1.0, float(item.get("base_price", 1.0))))
		var proposed_price = float(proposal.get("unit_price", base_price))
		var min_price = base_price * PRICE_MIN_MULTIPLIER
		var max_price = base_price * PRICE_MAX_MULTIPLIER
		if proposed_price < min_price - 0.001 or proposed_price > max_price + 0.001:
			return {"ok": false, "error": "price_out_of_safe_bounds"}

	return {"ok": true}


func submit_proposal(company_id: String, proposal_data: Dictionary, ts: int = 0) -> Dictionary:
	var cid = company_id.strip_edges()
	var check = validate_proposal_invariants(cid, proposal_data)
	if not bool(check.get("ok", false)):
		return check

	_seq += 1
	var pid = str(proposal_data.get("proposal_id", "")).strip_edges()
	if pid.is_empty():
		pid = "%s:%s:prop:%d" % [node_id, cid, _seq]

	var proposal = {
		"proposal_id": pid,
		"company_id": cid,
		"action_type": str(proposal_data.get("action_type", "")).strip_edges().to_lower(),
		"status": "pending",
		"reason": str(proposal_data.get("reason", "")),
		"decision_rule": str(proposal_data.get("decision_rule", "manual")),
		"target_id": str(proposal_data.get("target_id", "")).strip_edges(),
		"quantity": int(max(0, int(proposal_data.get("quantity", 0)))),
		"unit_price": float(proposal_data.get("unit_price", 0.0)),
		"amount": int(max(0, int(proposal_data.get("amount", 0)))),
		"tax_amount": int(max(0, int(proposal_data.get("tax_amount", 0)))),
		"payee_id": str(proposal_data.get("payee_id", "")).strip_edges(),
		"tax_treasury_id": str(proposal_data.get("tax_treasury_id", "")).strip_edges(),
		"burned_coins": 0,
		"created_ts": ts,
		"seq": _seq,
		"ts": ts,
		"node_id": node_id,
		"id": pid,
	}
	_proposals[pid] = proposal
	_append_audit("proposal_created", {
		"proposal_id": pid,
		"company_id": cid,
		"action_type": proposal["action_type"],
		"decision_rule": proposal["decision_rule"],
		"amount": proposal["amount"],
		"tax_amount": proposal["tax_amount"],
	})
	return {"ok": true, "proposal": _deep_copy_dict(proposal)}


func approve_proposal(proposal_id: String, actor_npub: String = "", ts: int = 0) -> Dictionary:
	var pid = proposal_id.strip_edges()
	if not _proposals.has(pid):
		return {"ok": false, "error": "proposal_not_found"}
	var proposal: Dictionary = _proposals[pid]
	if str(proposal.get("status", "")) != "pending":
		return {"ok": false, "error": "proposal_not_pending"}

	var cid = str(proposal.get("company_id", ""))
	var check = validate_proposal_invariants(cid, proposal)
	if not bool(check.get("ok", false)):
		return check

	var company: Dictionary = _companies[cid]
	var action_type = str(proposal.get("action_type", ""))
	var target_id = str(proposal.get("target_id", ""))
	var amount = int(proposal.get("amount", 0))
	var tax_amount = int(proposal.get("tax_amount", 0))
	var payee_id = str(proposal.get("payee_id", ""))
	var tax_treasury_id = str(proposal.get("tax_treasury_id", ""))

	# Debit company and credit named destinations (zero burned coins).
	if amount > 0 or tax_amount > 0:
		var total_debit = amount + tax_amount
		company["balance"] = int(company.get("balance", 0)) - total_debit
		_accounts[str(company.get("treasury_id", ""))] = company["balance"]
		if amount > 0:
			_accounts[payee_id] = int(_accounts.get(payee_id, 0)) + amount
		if tax_amount > 0:
			_accounts[tax_treasury_id] = int(_accounts.get(tax_treasury_id, 0)) + tax_amount

	match action_type:
		"restock_low_inventory":
			var items: Dictionary = company.get("items", {})
			if items.has(target_id):
				var item: Dictionary = items[target_id]
				item["stock"] = int(item.get("stock", 0)) + int(proposal.get("quantity", 0))
				items[target_id] = item
				company["items"] = items
		"adjust_price":
			var items_p: Dictionary = company.get("items", {})
			if items_p.has(target_id):
				var item_p: Dictionary = items_p[target_id]
				item_p["price"] = float(proposal.get("unit_price", item_p.get("price", 1.0)))
				items_p[target_id] = item_p
				company["items"] = items_p
		"schedule_payroll":
			company["last_payroll_tick"] = int(company.get("last_tick", 0))
		"open_stall":
			var stalls_o: Dictionary = company.get("stalls", {})
			if stalls_o.has(target_id):
				var st_o: Dictionary = stalls_o[target_id]
				st_o["open"] = true
				stalls_o[target_id] = st_o
				company["stalls"] = stalls_o
		"pause_stall":
			var stalls_p: Dictionary = company.get("stalls", {})
			if stalls_p.has(target_id):
				var st_p: Dictionary = stalls_p[target_id]
				st_p["open"] = false
				stalls_p[target_id] = st_p
				company["stalls"] = stalls_p

	company["updated_ts"] = ts
	_companies[cid] = company
	proposal["status"] = "executed"
	proposal["approved_by"] = actor_npub
	proposal["executed_ts"] = ts
	proposal["burned_coins"] = 0
	_proposals[pid] = proposal

	_append_audit("proposal_executed", {
		"proposal_id": pid,
		"company_id": cid,
		"action_type": action_type,
		"amount": amount,
		"tax_amount": tax_amount,
		"payee_id": payee_id,
		"tax_treasury_id": tax_treasury_id,
		"burned_coins": 0,
		"actor_npub": actor_npub,
	})
	return {"ok": true, "proposal": _deep_copy_dict(proposal), "burned_coins": 0}


func reject_proposal(proposal_id: String, reason: String = "", actor_npub: String = "", ts: int = 0) -> Dictionary:
	var pid = proposal_id.strip_edges()
	if not _proposals.has(pid):
		return {"ok": false, "error": "proposal_not_found"}
	var proposal: Dictionary = _proposals[pid]
	if str(proposal.get("status", "")) != "pending":
		return {"ok": false, "error": "proposal_not_pending"}
	proposal["status"] = "rejected"
	proposal["reject_reason"] = reason
	proposal["rejected_by"] = actor_npub
	proposal["rejected_ts"] = ts
	_proposals[pid] = proposal
	_append_audit("proposal_rejected", {
		"proposal_id": pid,
		"company_id": str(proposal.get("company_id", "")),
		"reason": reason,
		"actor_npub": actor_npub,
	})
	return {"ok": true, "proposal": _deep_copy_dict(proposal)}


func evaluate_company(company_id: String, current_tick: int, ts: int = 0) -> Dictionary:
	var cid = company_id.strip_edges()
	if not _companies.has(cid):
		return {"ok": false, "ran": false, "error": "company_not_found", "proposals": []}
	if not global_enabled:
		return {"ok": true, "ran": false, "reason": "global_director_disabled", "proposals": []}

	var company: Dictionary = _companies[cid]
	if not bool(company.get("enabled", false)):
		return {"ok": true, "ran": false, "reason": "company_director_disabled", "proposals": []}

	company["last_tick"] = current_tick
	_companies[cid] = company

	var created_ids: Array = []
	var executed_ids: Array = []
	var skipped_reasons: Array = []
	var gov_type = str(company.get("gov_type", "unclaimed"))
	var tax_rate = get_uniform_tax_rate(gov_type)
	var tax_treasury = str(company.get("tax_treasury_id", tax_treasury_default)).strip_edges()
	var projected_balance = int(company.get("balance", 0))
	var items: Dictionary = company.get("items", {})
	var stalls: Dictionary = company.get("stalls", {})

	# Decision Table 1: Restock low inventory.
	var item_keys = items.keys()
	item_keys.sort()
	for ik in item_keys:
		var item: Dictionary = items[ik]
		var stock = int(item.get("stock", 0))
		var max_stock = int(max(1, int(item.get("max_stock", 1))))
		var ratio = float(stock) / float(max_stock)
		if ratio <= RESTOCK_LOW_STOCK_RATIO:
			var target_stock = int(round(float(max_stock) * RESTOCK_TARGET_RATIO))
			var order_qty = int(max(0, target_stock - stock))
			var unit_cost = int(max(0, int(item.get("unit_cost", 1))))
			var supplier_id = str(item.get("supplier_treasury_id", "")).strip_edges()
			if order_qty > 0:
				var subtotal = order_qty * unit_cost
				var tax_amt = int(round(float(subtotal) * tax_rate))
				if supplier_id.is_empty():
					skipped_reasons.append("restock_skipped_no_supplier:%s" % str(ik))
				elif tax_amt > 0 and tax_treasury.is_empty():
					skipped_reasons.append("restock_skipped_no_tax_treasury:%s" % str(ik))
				elif projected_balance >= subtotal + tax_amt:
					var res = submit_proposal(cid, {
						"action_type": "restock_low_inventory",
						"decision_rule": "rule_restock_low_stock",
						"target_id": str(ik),
						"quantity": order_qty,
						"amount": subtotal,
						"tax_amount": tax_amt,
						"payee_id": supplier_id,
						"tax_treasury_id": tax_treasury,
						"reason": "Stock %.0f%% <= %.0f%% threshold" % [ratio * 100.0, RESTOCK_LOW_STOCK_RATIO * 100.0],
					}, ts)
					if bool(res.get("ok", false)):
						var prop_id = str(res["proposal"]["proposal_id"])
						created_ids.append(prop_id)
						projected_balance -= (subtotal + tax_amt)
				else:
					skipped_reasons.append("restock_insufficient_balance:%s" % str(ik))

	# Decision Table 2: Adjust prices within safe bounds.
	for ik2 in item_keys:
		var item2: Dictionary = items[ik2]
		var stock2 = int(item2.get("stock", 0))
		var max_stock2 = int(max(1, int(item2.get("max_stock", 1))))
		var ratio2 = float(stock2) / float(max_stock2)
		var base_price = float(max(1.0, float(item2.get("base_price", 1.0))))
		var cur_price = float(item2.get("price", base_price))
		var min_price = base_price * PRICE_MIN_MULTIPLIER
		var max_price = base_price * PRICE_MAX_MULTIPLIER
		var new_price = cur_price
		var p_reason = ""

		if ratio2 <= HIGH_DEMAND_STOCK_RATIO and cur_price < max_price - 0.001:
			new_price = min(max_price, snappedf(cur_price * (1.0 + PRICE_STEP_RATIO), 0.01))
			p_reason = "High demand (stock %.0f%%); raise within cap" % [ratio2 * 100.0]
		elif ratio2 >= OVERSTOCK_RATIO and cur_price > min_price + 0.001:
			new_price = max(min_price, snappedf(cur_price * (1.0 - PRICE_STEP_RATIO), 0.01))
			p_reason = "Overstock (stock %.0f%%); lower within floor" % [ratio2 * 100.0]

		if abs(new_price - cur_price) > 0.001:
			var p_res = submit_proposal(cid, {
				"action_type": "adjust_price",
				"decision_rule": "rule_bounded_price_adjust",
				"target_id": str(ik2),
				"unit_price": new_price,
				"amount": 0,
				"tax_amount": 0,
				"reason": p_reason,
			}, ts)
			if bool(p_res.get("ok", false)):
				created_ids.append(str(p_res["proposal"]["proposal_id"]))

	# Decision Table 3: Schedule payroll when interval elapsed.
	var staff_count = int(company.get("staff_count", 0))
	var payroll_cost = int(company.get("payroll_cost", 0))
	var payroll_interval = int(company.get("payroll_interval_ticks", DEFAULT_PAYROLL_INTERVAL_TICKS))
	var last_payroll = int(company.get("last_payroll_tick", 0))
	var payroll_due = staff_count > 0 and payroll_cost > 0 and (current_tick - last_payroll) >= payroll_interval
	var payroll_shortfall = false

	if payroll_due:
		var payroll_treasury = str(company.get("payroll_treasury_id", "")).strip_edges()
		var payroll_tax = int(round(float(payroll_cost) * tax_rate))
		if payroll_treasury.is_empty():
			skipped_reasons.append("payroll_skipped_no_treasury")
		elif payroll_tax > 0 and tax_treasury.is_empty():
			skipped_reasons.append("payroll_skipped_no_tax_treasury")
		elif projected_balance >= payroll_cost + payroll_tax:
			var pay_res = submit_proposal(cid, {
				"action_type": "schedule_payroll",
				"decision_rule": "rule_schedule_payroll",
				"target_id": "payroll",
				"amount": payroll_cost,
				"tax_amount": payroll_tax,
				"payee_id": payroll_treasury,
				"tax_treasury_id": tax_treasury,
				"reason": "Payroll interval elapsed (%d ticks)" % [current_tick - last_payroll],
			}, ts)
			if bool(pay_res.get("ok", false)):
				created_ids.append(str(pay_res["proposal"]["proposal_id"]))
				projected_balance -= (payroll_cost + payroll_tax)
		else:
			payroll_shortfall = true
			skipped_reasons.append("payroll_insufficient_balance")

	# Decision Table 4: Open or pause stalls based on stock and reserve health.
	var stall_keys = stalls.keys()
	stall_keys.sort()
	var total_stock = 0
	for ik3 in item_keys:
		total_stock += int(items[ik3].get("stock", 0))
	var min_reserve = int(round(float(payroll_cost) * MIN_PAYROLL_RESERVE_MULT))
	var reserve_healthy = payroll_cost == 0 or projected_balance >= min_reserve

	for sk in stall_keys:
		var stall: Dictionary = stalls[sk]
		var is_open = bool(stall.get("open", false))
		if is_open and (total_stock == 0 or payroll_shortfall):
			var pause_res = submit_proposal(cid, {
				"action_type": "pause_stall",
				"decision_rule": "rule_pause_empty_or_shortfall",
				"target_id": str(sk),
				"amount": 0,
				"tax_amount": 0,
				"reason": "No stock or payroll shortfall",
			}, ts)
			if bool(pause_res.get("ok", false)):
				created_ids.append(str(pause_res["proposal"]["proposal_id"]))
		elif (not is_open) and total_stock > 0 and reserve_healthy and (not payroll_shortfall):
			var open_res = submit_proposal(cid, {
				"action_type": "open_stall",
				"decision_rule": "rule_open_stocked_healthy",
				"target_id": str(sk),
				"amount": 0,
				"tax_amount": 0,
				"reason": "Stock available and reserve healthy",
			}, ts)
			if bool(open_res.get("ok", false)):
				created_ids.append(str(open_res["proposal"]["proposal_id"]))

	# Explicit auto-run ONLY when global + company + auto_run are ALL true.
	if bool(company.get("auto_run", false)):
		for pid in created_ids:
			var ex = approve_proposal(str(pid), "auto-director", ts)
			if bool(ex.get("ok", false)):
				executed_ids.append(str(pid))

	return {
		"ok": true,
		"ran": true,
		"auto_run": bool(company.get("auto_run", false)),
		"proposals": created_ids,
		"executed": executed_ids,
		"skipped": skipped_reasons,
	}


func get_ui_snapshot(company_id: String = "") -> Dictionary:
	var pending: Array = []
	for pid in _proposals.keys():
		var prop: Dictionary = _proposals[pid]
		if str(prop.get("status", "")) == "pending":
			if company_id.is_empty() or str(prop.get("company_id", "")) == company_id:
				pending.append(_deep_copy_dict(prop))

	var company_summary: Array = []
	var ckeys = _companies.keys()
	ckeys.sort()
	for cid in ckeys:
		if not company_id.is_empty() and str(cid) != company_id:
			continue
		var c: Dictionary = _companies[cid]
		company_summary.append({
			"company_id": cid,
			"name": str(c.get("name", cid)),
			"enabled": bool(c.get("enabled", false)),
			"auto_run": bool(c.get("auto_run", false)),
			"gov_type": str(c.get("gov_type", "unclaimed")),
			"tax_rate": get_uniform_tax_rate(str(c.get("gov_type", "unclaimed"))),
			"balance": int(c.get("balance", 0)),
			"staff_count": int(c.get("staff_count", 0)),
			"last_tick": int(c.get("last_tick", 0)),
		})

	return {
		"domain": DOMAIN,
		"global_enabled": global_enabled,
		"invariants": {
			"opt_in_default_off": true,
			"never_claim_land": true,
			"no_burn_money": true,
			"uniform_tax_by_gov": true,
			"no_bosses": true,
		},
		"ambiguity_flags": [
			"docs/PLUGIN_SCOPE.md unreadable offline; verify proposal vs auto-run authority.",
			"GOV_TAX_RATES canonical (unknown=0%); verify payroll interval ticks.",
			"Confirm Argutus Companies supplier_treasury_id and payroll_treasury_id naming.",
		],
		"companies": company_summary,
		"pending_proposals": pending,
		"recent_audit_count": _audit_log.size(),
		"controls": {
			"kbm": {"approve": "Enter", "reject": "Backspace", "toggle_opt_in": "O", "next": "Down", "prev": "Up"},
			"controller": {"approve": "A / Cross", "reject": "B / Circle", "toggle_opt_in": "X / Square", "next": "D-Pad Down", "prev": "D-Pad Up"},
		},
	}


func export_director_event(event_type: String, data: Dictionary, actor_npub: String = "", idempotency_key: String = "", ts: int = 0) -> Dictionary:
	_seq += 1
	var ev_ts = ts
	var idem = idempotency_key.strip_edges()
	if idem.is_empty():
		idem = "%s:%s:%d:%d" % [node_id, event_type, _seq, ev_ts]
	var ev_id = "ev_%s_%d_%d" % [node_id, _seq, ev_ts]
	var payload = {
		"seq": _seq,
		"instance": instance_id,
		"ts": ev_ts,
		"type": event_type,
		"prev": _prev_event_id,
		"data": _deep_copy_dict(data),
	}
	var tags = [
		["d", "argutara-" + DOMAIN],
		["t", FED_TOPIC],
		["node", node_id],
		["idempotency-key", idem],
		["actor-npub", actor_npub],
	]
	_prev_event_id = ev_id
	return {
		"id": ev_id,
		"kind": FED_KIND,
		"created_at": ev_ts,
		"tags": tags,
		"content": JSON.stringify(payload),
		"node_id": node_id,
		"idempotency_key": idem,
		"actor_npub": actor_npub,
	}


func import_director_event(event: Dictionary) -> Dictionary:
	if int(event.get("kind", -1)) != FED_KIND:
		return {"ok": false, "error": "invalid_kind"}

	var ev_id = str(event.get("id", "")).strip_edges()
	var tags: Array = event.get("tags", [])
	var has_domain_tag = false
	var has_fed_tag = false
	var ev_node = str(event.get("node_id", "")).strip_edges()
	var idem = str(event.get("idempotency_key", "")).strip_edges()
	var actor = str(event.get("actor_npub", "")).strip_edges()

	for t in tags:
		if typeof(t) == TYPE_ARRAY and t.size() >= 2:
			var k = str(t[0])
			var v = str(t[1])
			if k == "d" and v == "argutara-" + DOMAIN:
				has_domain_tag = true
			elif k == "t" and v == FED_TOPIC:
				has_fed_tag = true
			elif k == "node" and ev_node.is_empty():
				ev_node = v
			elif k == "idempotency-key" and idem.is_empty():
				idem = v
			elif k == "actor-npub" and actor.is_empty():
				actor = v

	if not has_domain_tag or not has_fed_tag:
		return {"ok": false, "error": "missing_required_tags"}

	var dedup_key = idem if not idem.is_empty() else ev_id
	if not dedup_key.is_empty() and _applied_id_set.has(dedup_key):
		return {"ok": true, "applied": false, "reason": "duplicate_idempotency_key"}

	var raw_content = event.get("content", "")
	var payload: Dictionary = {}
	if typeof(raw_content) == TYPE_STRING:
		var parsed = JSON.parse_string(raw_content)
		if typeof(parsed) != TYPE_DICTIONARY:
			return {"ok": false, "error": "invalid_content_json"}
		payload = parsed
	elif typeof(raw_content) == TYPE_DICTIONARY:
		payload = raw_content
	else:
		return {"ok": false, "error": "invalid_content_type"}

	var ev_seq = int(payload.get("seq", 0))
	var ev_ts = int(payload.get("ts", event.get("created_at", 0)))
	var ev_type = str(payload.get("type", "")).strip_edges()
	var data: Dictionary = payload.get("data", {}) if typeof(payload.get("data", {})) == TYPE_DICTIONARY else {}

	# Enforce hard invariants on imported events.
	if is_action_forbidden(ev_type) or is_action_forbidden(str(data.get("action_type", ""))):
		return {"ok": false, "error": "forbidden_land_claim_invariant"}

	var applied = false
	match ev_type:
		"director_opt_in":
			var cid = str(data.get("company_id", "")).strip_edges()
			if _companies.has(cid):
				var cur: Dictionary = _companies[cid]
				if _is_newer_lww(ev_seq, ev_ts, ev_node, ev_id, int(cur.get("updated_seq", 0)), int(cur.get("updated_ts", 0)), str(cur.get("updated_node", "")), str(cur.get("updated_id", ""))):
					cur["enabled"] = bool(data.get("enabled", false))
					cur["auto_run"] = bool(data.get("auto_run", false)) if bool(cur["enabled"]) else false
					cur["updated_seq"] = ev_seq
					cur["updated_ts"] = ev_ts
					cur["updated_node"] = ev_node
					cur["updated_id"] = ev_id
					_companies[cid] = cur
					applied = true
		"proposal_sync":
			var pid = str(data.get("proposal_id", ev_id)).strip_edges()
			if not pid.is_empty():
				var should_apply = true
				if _proposals.has(pid):
					var pcur: Dictionary = _proposals[pid]
					should_apply = _is_newer_lww(ev_seq, ev_ts, ev_node, ev_id, int(pcur.get("seq", 0)), int(pcur.get("ts", 0)), str(pcur.get("node_id", "")), str(pcur.get("id", "")))
				if should_apply:
					var synced = _deep_copy_dict(data)
					synced["proposal_id"] = pid
					synced["seq"] = ev_seq
					synced["ts"] = ev_ts
					synced["node_id"] = ev_node
					synced["id"] = ev_id
					synced["burned_coins"] = 0
					_proposals[pid] = synced
					applied = true
		"global_opt_in":
			global_enabled = bool(data.get("enabled", false))
			applied = true
		_:
			return {"ok": false, "error": "unknown_event_type"}

	if not dedup_key.is_empty():
		_record_applied_id(dedup_key)
	_append_audit("event_imported", {
		"event_id": ev_id,
		"type": ev_type,
		"applied": applied,
		"actor_npub": actor,
	})
	return {"ok": true, "applied": applied, "event_type": ev_type}


func _is_newer_lww(seq_a: int, ts_a: int, node_a: String, id_a: String, seq_b: int, ts_b: int, node_b: String, id_b: String) -> bool:
	if seq_a != seq_b:
		return seq_a > seq_b
	if ts_a != ts_b:
		return ts_a > ts_b
	if node_a != node_b:
		return node_a > node_b
	return id_a > id_b


func _record_applied_id(key: String) -> void:
	if _applied_id_set.has(key):
		return
	_applied_ids.append(key)
	_applied_id_set[key] = true
	while _applied_ids.size() > MAX_APPLIED_IDS:
		var old_key = str(_applied_ids.pop_front())
		_applied_id_set.erase(old_key)


func _append_audit(kind: String, details: Dictionary) -> void:
	_audit_log.append({
		"kind": kind,
		"details": _deep_copy_dict(details),
	})
	while _audit_log.size() > MAX_AUDIT_ENTRIES:
		_audit_log.pop_front()


func _deep_copy_dict(src: Dictionary) -> Dictionary:
	return src.duplicate(true)


func to_dict() -> Dictionary:
	return {
		"domain": DOMAIN,
		"node_id": node_id,
		"instance_id": instance_id,
		"global_enabled": global_enabled,
		"tax_treasury_default": tax_treasury_default,
		"seq": _seq,
		"prev_event_id": _prev_event_id,
		"companies": _deep_copy_dict(_companies),
		"proposals": _deep_copy_dict(_proposals),
		"accounts": _deep_copy_dict(_accounts),
		"applied_ids": _applied_ids.duplicate(),
		"audit_log": _audit_log.duplicate(true),
	}


func from_dict(data: Dictionary) -> void:
	node_id = str(data.get("node_id", "local"))
	instance_id = str(data.get("instance_id", "default"))
	global_enabled = bool(data.get("global_enabled", DEFAULT_GLOBAL_ENABLED))
	tax_treasury_default = str(data.get("tax_treasury_default", "crown_treasury"))
	_seq = int(data.get("seq", 0))
	_prev_event_id = str(data.get("prev_event_id", ""))
	_companies = _deep_copy_dict(data.get("companies", {}))
	_proposals = _deep_copy_dict(data.get("proposals", {}))
	_accounts = _deep_copy_dict(data.get("accounts", {}))
	_applied_ids = []
	_applied_id_set = {}
	var saved_ids: Array = data.get("applied_ids", [])
	for sid in saved_ids:
		_record_applied_id(str(sid))
	_audit_log = []
	var saved_audit: Array = data.get("audit_log", [])
	for entry in saved_audit:
		if typeof(entry) == TYPE_DICTIONARY:
			_audit_log.append(entry.duplicate(true))


static func selftest() -> Array:
	var results: Array = []
	var _script = load("res://scripts/company_director_ai.gd")
	var ai = _script.new("node_alpha", "test_inst")

	# 1. Opt-in defaults must be OFF globally and per company.
	ai.register_company("iron_ledger", {
		"name": "Iron Ledger Co.",
		"gov_type": "guild",
		"balance": 500,
		"treasury_id": "iron_ledger_treasury",
		"payroll_treasury_id": "iron_ledger_payroll",
		"tax_treasury_id": "guild_hall_treasury",
		"staff_count": 3,
		"payroll_cost": 60,
		"payroll_interval_ticks": 100,
		"last_payroll_tick": 0,
		"items": {
			"ash_ingot": {
				"stock": 2,
				"max_stock": 20,
				"unit_cost": 5,
				"base_price": 10.0,
				"price": 10.0,
				"supplier_treasury_id": "foundry_guild",
			}
		},
		"stalls": {"north_stall": {"open": false}},
	})
	var off_eval = ai.evaluate_company("iron_ledger", 150, 1000)
	results.append({
		"name": "default_global_off",
		"pass": (not ai.global_enabled) and (not bool(off_eval.get("ran", true))),
	})

	ai.set_global_enabled(true, "npub1owner", 1001)
	var co_off_eval = ai.evaluate_company("iron_ledger", 150, 1002)
	results.append({
		"name": "default_company_off",
		"pass": not bool(co_off_eval.get("ran", true)),
	})

	# 2. Hard never-claim-land invariant even when opted in.
	ai.set_company_opt_in("iron_ledger", true, false, "npub1owner", 1003)
	var land_res = ai.submit_proposal("iron_ledger", {
		"action_type": "claim_land",
		"target_id": "chunk_12_4",
		"amount": 0,
	}, 1004)
	results.append({
		"name": "never_claim_land",
		"pass": (not bool(land_res.get("ok", true))) and str(land_res.get("error", "")) == "forbidden_land_claim_invariant",
	})

	# 3. Hard no-burn-money invariant.
	var burn_res = ai.submit_proposal("iron_ledger", {
		"action_type": "restock_low_inventory",
		"target_id": "ash_ingot",
		"quantity": 5,
		"amount": 25,
		"payee_id": "",
	}, 1005)
	results.append({
		"name": "no_burn_money",
		"pass": (not bool(burn_res.get("ok", true))) and str(burn_res.get("error", "")) == "missing_payee_no_burn_invariant",
	})

	# 4. Deterministic proposals created in queue when auto_run is false.
	var eval_res = ai.evaluate_company("iron_ledger", 150, 1006)
	var props: Array = eval_res.get("proposals", [])
	results.append({
		"name": "queue_proposals_no_autorun",
		"pass": bool(eval_res.get("ran", false)) and props.size() >= 3 and eval_res.get("executed", []).size() == 0,
	})

	# 5. Federation export/import + idempotency dedup + LWW.
	var ev = ai.export_director_event("director_opt_in", {
		"company_id": "iron_ledger",
		"enabled": true,
		"auto_run": false,
	}, "npub1owner", "idem_001", 1010)
	var peer = _script.new("node_beta", "test_inst")
	peer.register_company("iron_ledger", {"gov_type": "guild", "balance": 100})
	var imp1 = peer.import_director_event(ev)
	var imp2 = peer.import_director_event(ev)
	results.append({
		"name": "federation_import_and_dedup",
		"pass": int(ev.get("kind", 0)) == 30078 and bool(imp1.get("applied", false)) and (not bool(imp2.get("applied", true))),
	})

	# 6. Round-trip serialization.
	var saved = ai.to_dict()
	var restored = _script.new("node_restore", "test_inst")
	restored.from_dict(saved)
	var snap = restored.get_ui_snapshot("iron_ledger")
	results.append({
		"name": "round_trip_dict_and_ui_snapshot",
		"pass": bool(snap.get("invariants", {}).get("never_claim_land", false)) and snap.get("companies", []).size() == 1,
	})

	results.append({
		"name": "canonical_tax_rates_unknown_zero",
		"pass": absf(ai.get_uniform_tax_rate("fascist") - 0.10) < 0.0001 and absf(ai.get_uniform_tax_rate("monarchy") - 0.05) < 0.0001 and absf(ai.get_uniform_tax_rate("oligarchy") - 0.01) < 0.0001 and ai.get_uniform_tax_rate("guild") == 0.0 and ai.get_uniform_tax_rate("unknown_gov") == 0.0,
	})

	var failures: Array = []
	for r in results:
		if not bool(r.get("pass", r.get("ok", false))):
			failures.append("company_director_ai: " + str(r.get("name", "?")))
	return failures
