class_name ShopStallPanels
extends Control
## Graphical shop & market-stall panels (Round 2, Lane 1):
## standalone, main.gd-free UI module on branch contrib/gemini/shop-stall-panels.
##
## Consumes exact snapshot shapes from:
## - CompanyShops.build_shop_ui_snapshot()
## - MarketStalls.build_stall_ui_snapshot()
##
## Federation wire conventions matched verbatim to:
## - NerdTyler/argutus-market @ 7bb917d:
##   * Price-book feed: kind 30078, tags [["d","price-book"],["t","argutus-market"]]
##   * Receipt stream: MarketEvent {seq, instance, ts, type, prev, id, data}
##     with TRADE_BUY / TRADE_SELL and additive tax / tax-faction /
##     tax-faction-name / tax-percent fields (SPEC.md §M24/§M26).
## - NerdTyler/Argutus-factions @ 24fd1d2:
##   * Server/node id convention alongside "vanilla" and "hybrid": "argutara".
##
## UI Parity:
## - Controller + KBM parity: explicit initial_focus_index (UI-11), spatial
##   row navigation (UI-09), menu back-stack (UI-10), confirm/alt/back hints.
## - Dark fantasy styling built programmatically with StyleBoxFlat (no missing textures).
## - Zero burned money transparency: every row & footer shows tax % and named recipient.
## - Selftest: static func selftest() -> Array returning failure strings ([] = pass).

signal action_requested(intent: Dictionary)
signal panel_closed(source_id: String)

const SAVE_VERSION := 1
const DEFAULT_NODE_ID := "argutara"
const KIND_APP_DATA := 30078
const PRICE_BOOK_APP := "argutus-market"
const PRICE_BOOK_DTAG := "price-book"

const MODE_NONE := ""
const MODE_SHOP := "company_shop"
const MODE_STALL := "market_stall"

## Dark fantasy color palette (original, no external textures required).
const COL_BG := Color(0.08, 0.07, 0.09, 0.96)
const COL_PANEL := Color(0.13, 0.11, 0.14, 0.98)
const COL_ROW := Color(0.17, 0.15, 0.19, 0.95)
const COL_ROW_FOCUS := Color(0.25, 0.21, 0.16, 1.0)
const COL_BORDER := Color(0.42, 0.35, 0.24, 1.0)
const COL_BORDER_FOCUS := Color(0.82, 0.67, 0.34, 1.0)
const COL_TEXT := Color(0.92, 0.89, 0.82, 1.0)
const COL_MUTED := Color(0.68, 0.64, 0.58, 1.0)
const COL_FEATURED := Color(0.92, 0.74, 0.32, 1.0)
const COL_WARN := Color(0.86, 0.36, 0.32, 1.0)
const COL_OK := Color(0.46, 0.78, 0.54, 1.0)

## Runtime view state (hermetic & JSON-serializable).
var node_id: String = DEFAULT_NODE_ID
var actor_npub: String = ""
var mode: String = MODE_NONE
var active_snapshot: Dictionary = {}
var selected_index: int = -1
var back_stack: Array = []
var prev_event_id: String = ""
var _event_seq: int = 1
var _nonce_counter: int = 1
var _built: bool = false

## Programmatic Godot 4 UI node refs (created lazily via build_ui()).
var _root_panel: PanelContainer = null
var _title_label: Label = null
var _status_label: Label = null
var _scroll: ScrollContainer = null
var _rows_box: VBoxContainer = null
var _empty_label: Label = null
var _footer_tax_label: Label = null
var _footer_controls_label: Label = null
var _btn_primary: Button = null
var _btn_secondary: Button = null
var _btn_close: Button = null
var _row_buttons: Array = []


# ---------------------------------------------------------------------------
# Pure federation helpers (matched to argutus-market @ 7bb917d)
# ---------------------------------------------------------------------------

static func compute_tax_breakdown(unit_price: int, qty: int, tax_rate: int) -> Dictionary:
	var gross := maxi(0, unit_price) * maxi(0, qty)
	var rate := clampi(tax_rate, 0, 100)
	var tax := int((gross * rate) / 100)
	return {
		"gross": gross,
		"rate": rate,
		"tax": tax,
		"net": gross - tax,
	}


static func format_minutes_hhmm(minute_of_day: int) -> String:
	var m := posmod(minute_of_day, 1440)
	return "%02d:%02d" % [int(m / 60), m % 60]


static func treasury_recipient_for(snapshot: Dictionary) -> String:
	var faction := str(snapshot.get("faction_id", "")).strip_edges()
	var rate := int(snapshot.get("tax_rate", 0))
	if rate <= 0:
		return "untaxed (0%)"
	if not faction.is_empty():
		return "faction:" + faction
	var explicit_key := str(snapshot.get("tax_recipient_key", "")).strip_edges()
	if not explicit_key.is_empty():
		return explicit_key
	return ""


## Parses a signed Nostr kind-30078 price-book content JSON matching
## NerdTyler/argutus-market PriceFeed.java verbatim.
static func parse_price_book_payload(content_json: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(content_json)
	if not (parsed is Dictionary):
		return {"ok": false, "reason": "invalid_json", "items": {}}
	var d: Dictionary = parsed
	if str(d.get("app", "")) != PRICE_BOOK_APP or str(d.get("kind", "")) != PRICE_BOOK_DTAG:
		return {"ok": false, "reason": "unexpected_envelope", "items": {}}
	var items_v: Variant = d.get("items", {})
	if not (items_v is Dictionary):
		return {"ok": false, "reason": "invalid_items", "items": {}}
	var clean_items := {}
	for k in (items_v as Dictionary).keys():
		var qv: Variant = items_v[k]
		if not (qv is Dictionary):
			continue
		var q: Dictionary = qv
		clean_items[str(k)] = {
			"price": float(q.get("price", 0.0)),
			"stock": float(q.get("stock", 0.0)),
			"buy": float(q.get("buy", 0.0)),
			"sell": float(q.get("sell", 0.0)),
			"elasticity": float(q.get("elasticity", 0.0)),
		}
	return {
		"ok": true,
		"reason": "",
		"day": int(d.get("day", 0)),
		"state": str(d.get("state", "")),
		"items": clean_items,
	}


func next_idempotency_key(action: String, source_id: String, item_id: String) -> String:
	var key := "%s:%s:%s:%s:%d" % [node_id, action, source_id, item_id, _nonce_counter]
	_nonce_counter += 1
	return key


func build_intent(action: String, qty: int = 1, ts_ms: int = 0) -> Dictionary:
	var rows: Array = active_snapshot.get("rows", [])
	if selected_index < 0 or selected_index >= rows.size():
		return {"ok": false, "reason": "no_selection"}
	var row: Dictionary = rows[selected_index]
	var clean_action := action.strip_edges().to_lower()
	var source_id := str(active_snapshot.get("shop_id", active_snapshot.get("stall_id", "")))
	var item_id := str(row.get("item_id", ""))
	var unit_price := int(row.get("unit_price", 0))
	if clean_action == "sell" and mode == MODE_SHOP:
		unit_price = int(row.get("buy_price", -1))
		if unit_price < 0:
			return {"ok": false, "reason": "buyback_disabled"}
	var rate := int(row.get("tax_rate", active_snapshot.get("tax_rate", 0)))
	var breakdown := compute_tax_breakdown(unit_price, qty, rate)
	var recip := treasury_recipient_for(active_snapshot)
	if int(breakdown["tax"]) > 0 and recip.is_empty():
		return {"ok": false, "reason": "missing_tax_recipient"}
	var idem := next_idempotency_key(clean_action, source_id, item_id)
	var ev_type := "TRADE_BUY" if (clean_action == "buy" or clean_action == "trade") else "TRADE_SELL"
	var faction_id := str(active_snapshot.get("faction_id", ""))
	var market_event := {
		"seq": _event_seq,
		"instance": node_id,
		"ts": ts_ms,
		"type": ev_type,
		"prev": prev_event_id,
		"data": {
			"item": item_id,
			"qty": str(maxi(1, qty)),
			"gross": str(breakdown["gross"]),
			"net": str(breakdown["net"]),
			"tax": str(breakdown["tax"]),
			"tax-faction": faction_id,
			"tax-faction-name": faction_id,
			"tax-percent": str(rate),
			"actor-npub": actor_npub,
			"idempotency-key": idem,
			"source-id": source_id,
			"source-mode": mode,
		},
	}
	_event_seq += 1
	return {
		"ok": true,
		"action": clean_action,
		"source_mode": mode,
		"shop_id": str(active_snapshot.get("shop_id", "")),
		"stall_id": str(active_snapshot.get("stall_id", "")),
		"item_id": item_id,
		"qty": maxi(1, qty),
		"actor_npub": actor_npub,
		"idempotency_key": idem,
		"expected_unit_price": unit_price,
		"expected_tax_rate": rate,
		"expected_tax": int(breakdown["tax"]),
		"expected_net": int(breakdown["net"]),
		"treasury_recipient": recip,
		"node_id": node_id,
		"market_event": market_event,
	}


# ---------------------------------------------------------------------------
# Snapshot binding, focus & back-stack (UI-09 / UI-10 / UI-11)
# ---------------------------------------------------------------------------

func bind_snapshot(snapshot: Dictionary, push_back_stack: bool = false) -> Dictionary:
	if not bool(snapshot.get("ok", false)):
		return {"ok": false, "reason": str(snapshot.get("reason", "invalid_snapshot"))}
	if push_back_stack and not active_snapshot.is_empty():
		back_stack.append({"mode": mode, "snapshot": active_snapshot.duplicate(true), "selected_index": selected_index})
	active_snapshot = snapshot.duplicate(true)
	mode = MODE_STALL if snapshot.has("stall_id") else MODE_SHOP
	var rows: Array = snapshot.get("rows", [])
	var init_idx := int(snapshot.get("initial_focus_index", 0 if not rows.is_empty() else -1))
	if rows.is_empty():
		selected_index = -1
	else:
		selected_index = clampi(init_idx, 0, rows.size() - 1)
	if _built:
		_refresh_ui()
	return {"ok": true, "mode": mode, "selected_index": selected_index, "row_count": rows.size()}


func move_focus(delta: int) -> int:
	var rows: Array = active_snapshot.get("rows", [])
	if rows.is_empty():
		selected_index = -1
		return selected_index
	selected_index = posmod(maxi(0, selected_index) + delta, rows.size())
	if _built:
		_update_row_focus_styles()
	return selected_index


func trigger_primary(qty: int = 1, ts_ms: int = 0) -> Dictionary:
	var action := "buy" if mode == MODE_SHOP else "trade"
	var intent := build_intent(action, qty, ts_ms)
	if bool(intent.get("ok", false)):
		action_requested.emit(intent)
	return intent


func trigger_secondary(qty: int = 1, ts_ms: int = 0) -> Dictionary:
	var action := "sell" if mode == MODE_SHOP else "inspect"
	var intent := build_intent(action, qty, ts_ms)
	if bool(intent.get("ok", false)):
		action_requested.emit(intent)
	return intent


## Pops back-stack if nested; otherwise closes the panel and emits panel_closed.
func handle_cancel() -> Dictionary:
	if not back_stack.is_empty():
		var prev: Dictionary = back_stack.pop_back()
		active_snapshot = (prev["snapshot"] as Dictionary).duplicate(true)
		mode = str(prev["mode"])
		selected_index = int(prev["selected_index"])
		if _built:
			_refresh_ui()
		return {"closed": false, "restored_mode": mode, "selected_index": selected_index}
	var closed_id := str(active_snapshot.get("shop_id", active_snapshot.get("stall_id", "")))
	active_snapshot = {}
	mode = MODE_NONE
	selected_index = -1
	if _built:
		visible = false
	panel_closed.emit(closed_id)
	return {"closed": true, "closed_id": closed_id}


# ---------------------------------------------------------------------------
# Programmatic Godot 4 UI construction (dark fantasy, no missing textures)
# ---------------------------------------------------------------------------

static func _make_box(bg: Color, border: Color, border_w: int = 1, pad: int = 8) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(3)
	sb.set_content_margin_all(pad)
	return sb


func build_ui() -> void:
	if _built:
		return
	_built = true
	anchors_preset = Control.PRESET_CENTER
	custom_minimum_size = Vector2(560, 420)

	_root_panel = PanelContainer.new()
	_root_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root_panel.add_theme_stylebox_override("panel", _make_box(COL_BG, COL_BORDER, 2, 12))
	add_child(_root_panel)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	_root_panel.add_child(outer)

	# Header
	_title_label = Label.new()
	_title_label.add_theme_color_override("font_color", COL_FEATURED)
	outer.add_child(_title_label)

	_status_label = Label.new()
	_status_label.add_theme_color_override("font_color", COL_MUTED)
	outer.add_child(_status_label)

	# Scrollable listing area
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(_scroll)

	_rows_box = VBoxContainer.new()
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 4)
	_scroll.add_child(_rows_box)

	_empty_label = Label.new()
	_empty_label.text = "No listings available."
	_empty_label.add_theme_color_override("font_color", COL_MUTED)
	_empty_label.visible = false
	outer.add_child(_empty_label)

	# Tax / recipient transparency footer ("no burned money")
	_footer_tax_label = Label.new()
	_footer_tax_label.add_theme_color_override("font_color", COL_TEXT)
	outer.add_child(_footer_tax_label)

	# Controller + KBM action bar
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	outer.add_child(bar)

	_btn_primary = Button.new()
	_btn_primary.text = "[Enter / A] Buy"
	_btn_primary.pressed.connect(func() -> void: trigger_primary())
	bar.add_child(_btn_primary)

	_btn_secondary = Button.new()
	_btn_secondary.text = "[X] Sell"
	_btn_secondary.pressed.connect(func() -> void: trigger_secondary())
	bar.add_child(_btn_secondary)

	_btn_close = Button.new()
	_btn_close.text = "[Esc / B] Back"
	_btn_close.pressed.connect(func() -> void: handle_cancel())
	bar.add_child(_btn_close)

	_footer_controls_label = Label.new()
	_footer_controls_label.text = "Up/Down or D-pad: select  |  Enter/A: confirm  |  X: alt  |  Esc/B: back"
	_footer_controls_label.add_theme_color_override("font_color", COL_MUTED)
	outer.add_child(_footer_controls_label)

	if not active_snapshot.is_empty():
		_refresh_ui()


func _refresh_ui() -> void:
	if not _built:
		return
	visible = not active_snapshot.is_empty()
	if not visible:
		return
	var title := str(active_snapshot.get("name", "Market"))
	var gov := str(active_snapshot.get("government", "wilderness"))
	var rate := int(active_snapshot.get("tax_rate", 0))
	var recip := treasury_recipient_for(active_snapshot)
	_title_label.text = "%s  (%s)" % [title, "Stall" if mode == MODE_STALL else "Company Shop"]

	if mode == MODE_STALL:
		var open_now := bool(active_snapshot.get("is_open_now", false))
		var hrs: Dictionary = active_snapshot.get("market_hours", {})
		var hrs_txt := "%s-%s" % [
			format_minutes_hhmm(int(hrs.get("open_minute", 360))),
			format_minutes_hhmm(int(hrs.get("close_minute", 1200))),
		]
		_status_label.text = "%s  |  Hours %s" % ["OPEN" if open_now else "CLOSED", hrs_txt]
		_status_label.add_theme_color_override("font_color", COL_OK if open_now else COL_WARN)
		_btn_primary.text = "[Enter / A] Trade"
		_btn_secondary.text = "[X] Inspect"
	else:
		var is_open := bool(active_snapshot.get("open", true))
		_status_label.text = "%s  |  Company: %s" % ["OPEN" if is_open else "CLOSED", str(active_snapshot.get("company_id", ""))]
		_status_label.add_theme_color_override("font_color", COL_OK if is_open else COL_WARN)
		_btn_primary.text = "[Enter / A] Buy"
		_btn_secondary.text = "[X] Sell"

	_footer_tax_label.text = "Tax: %d%% (%s)  |  Recipient: %s  |  Node: %s" % [
		rate, gov if not gov.is_empty() else "wilderness",
		recip if not recip.is_empty() else "MISSING — trades blocked",
		node_id,
	]

	for child in _rows_box.get_children():
		child.queue_free()
	_row_buttons.clear()
	var rows: Array = active_snapshot.get("rows", [])
	_empty_label.visible = rows.is_empty()
	var feat_id := str(active_snapshot.get("featured_item_id", ""))
	for i in range(rows.size()):
		var r: Dictionary = rows[i]
		var iid := str(r.get("item_id", ""))
		var label_txt := str(r.get("label", iid))
		var price := int(r.get("unit_price", 0))
		var stock := int(r.get("stock", 0))
		var r_rate := int(r.get("tax_rate", rate))
		var badge := " [FEATURED]" if (bool(r.get("featured", false)) or (not feat_id.is_empty() and iid == feat_id)) else ""
		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.text = "%s%s  |  %d c (tax %d%%)  |  Stock: %d" % [label_txt, badge, price, r_rate, stock]
		var idx := i
		btn.pressed.connect(func() -> void:
			selected_index = idx
			_update_row_focus_styles()
		)
		_rows_box.add_child(btn)
		_row_buttons.append(btn)
	_update_row_focus_styles()


func _update_row_focus_styles() -> void:
	for i in range(_row_buttons.size()):
		var btn: Button = _row_buttons[i]
		var focused := (i == selected_index)
		var bg := COL_ROW_FOCUS if focused else COL_ROW
		var brd := COL_BORDER_FOCUS if focused else COL_BORDER
		btn.add_theme_stylebox_override("normal", _make_box(bg, brd, 2 if focused else 1, 6))
		btn.add_theme_color_override("font_color", COL_FEATURED if focused else COL_TEXT)


func _unhandled_input(event: InputEvent) -> void:
	if not visible or active_snapshot.is_empty():
		return
	if event.is_action_pressed("ui_down"):
		move_focus(1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_up"):
		move_focus(-1)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_accept"):
		trigger_primary()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		handle_cancel()
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------------------
# Hermetic view-state serialization (JSON-safe, zero disk I/O)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"actor_npub": actor_npub,
		"mode": mode,
		"selected_index": selected_index,
		"prev_event_id": prev_event_id,
		"event_seq": _event_seq,
		"nonce_counter": _nonce_counter,
		"back_stack_depth": back_stack.size(),
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", DEFAULT_NODE_ID))
	actor_npub = str(data.get("actor_npub", ""))
	mode = str(data.get("mode", MODE_NONE))
	selected_index = int(data.get("selected_index", -1))
	prev_event_id = str(data.get("prev_event_id", ""))
	_event_seq = maxi(1, int(data.get("event_seq", 1)))
	_nonce_counter = maxi(1, int(data.get("nonce_counter", 1)))
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------------------
# Selftest (hermetic, zero disk I/O)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures: Array = []
	var panel = load("res://scripts/shop_stall_panels.gd").new()
	panel.node_id = "argutara"
	panel.actor_npub = "npub1testactor000000000000000000000000000000000000000000000000"

	# 1. Price/tax breakdown math
	var tb := compute_tax_breakdown(100, 2, 5)
	_expect(failures, int(tb["gross"]) == 200 and int(tb["tax"]) == 10 and int(tb["net"]) == 190,
		"tax breakdown mismatch on 2x100 @ 5%")
	var tb_wild := compute_tax_breakdown(100, 1, 0)
	_expect(failures, int(tb_wild["tax"]) == 0 and int(tb_wild["net"]) == 100,
		"wilderness 0% tax breakdown mismatch")

	# 2. Bind CompanyShops snapshot & check initial focus (UI-11)
	var shop_snap := {
		"ok": true,
		"shop_id": "shop:ironworks",
		"name": "Ironworks Stall",
		"company_id": "Ironworks",
		"faction_id": "Argutus",
		"government": "monarchy",
		"tax_rate": 5,
		"open": true,
		"initial_focus_index": 1,
		"controls": {"confirm": "buy", "alt": "sell", "back": "close"},
		"rows": [
			{"index": 0, "item_id": "100", "label": "Stick", "unit_price": 5, "buy_price": 2, "stock": 10, "max_stock": 64, "tax_rate": 5, "can_buy": true, "can_sell": true},
			{"index": 1, "item_id": "105", "label": "Apple", "unit_price": 20, "buy_price": 10, "stock": 8, "max_stock": 20, "tax_rate": 5, "can_buy": true, "can_sell": true},
		],
	}
	var b1 = panel.bind_snapshot(shop_snap)
	_expect(failures, bool(b1["ok"]) and str(b1["mode"]) == MODE_SHOP and int(b1["selected_index"]) == 1,
		"shop snapshot bind/initial_focus mismatch")

	# 3. Focus navigation (UI-09) wraps cleanly
	_expect(failures, panel.move_focus(1) == 0, "focus wrap forward failed")
	_expect(failures, panel.move_focus(-1) == 1, "focus wrap backward failed")

	# 4. Federation intent & MarketEvent payload shape
	var intent = panel.trigger_primary(2, 1766000000000)
	_expect(failures, bool(intent["ok"]) and str(intent["item_id"]) == "105", "primary buy intent item mismatch")
	_expect(failures, str(intent["treasury_recipient"]) == "faction:Argutus", "treasury recipient must be named")
	_expect(failures, str(intent["idempotency_key"]).begins_with("argutara:buy:shop:ironworks:105:"), "idempotency key shape mismatch")
	var me: Dictionary = intent["market_event"]
	_expect(failures, str(me["type"]) == "TRADE_BUY" and str(me["instance"]) == "argutara", "MarketEvent type/instance mismatch")
	_expect(failures, str(me["data"]["tax-faction"]) == "Argutus" and str(me["data"]["tax-percent"]) == "5", "MarketEvent additive tax fields mismatch")

	# 5. Missing treasury recipient blocks taxed intent (no burned money)
	var bad_snap := shop_snap.duplicate(true)
	bad_snap["faction_id"] = ""
	bad_snap["tax_rate"] = 10
	panel.bind_snapshot(bad_snap)
	var bad_intent = panel.trigger_primary(1, 0)
	_expect(failures, not bool(bad_intent["ok"]) and str(bad_intent["reason"]) == "missing_tax_recipient",
		"tax > 0 without recipient must be rejected")

	# 6. Stall snapshot + back-stack push/pop (UI-10)
	panel.bind_snapshot(shop_snap)
	var stall_snap := {
		"ok": true,
		"stall_id": "stall:1",
		"market_id": "market:plaza",
		"name": "East Plaza Stall",
		"owner_id": "alice",
		"faction_id": "Argutus",
		"government": "monarchy",
		"tax_rate": 5,
		"is_open_now": true,
		"market_hours": {"open_minute": 360, "close_minute": 1200},
		"featured_item_id": "105",
		"initial_focus_index": 0,
		"controls": {"confirm": "trade", "alt": "inspect", "back": "close"},
		"rows": [],
	}
	var b2 = panel.bind_snapshot(stall_snap, true)
	_expect(failures, bool(b2["ok"]) and str(b2["mode"]) == MODE_STALL and int(b2["selected_index"]) == -1,
		"empty stall snapshot should set selected_index=-1")
	_expect(failures, not bool(panel.trigger_primary()["ok"]), "empty stall trade must fail cleanly")
	var pop1 = panel.handle_cancel()
	_expect(failures, not bool(pop1["closed"]) and str(pop1["restored_mode"]) == MODE_SHOP, "back-stack should restore shop")
	var pop2 = panel.handle_cancel()
	_expect(failures, bool(pop2["closed"]), "second cancel should close panel")

	# 7. Price-book kind-30078 parser (NerdTyler/argutus-market PriceFeed.java)
	var sample_pb := JSON.stringify({
		"app": "argutus-market",
		"kind": "price-book",
		"day": 14,
		"state": "OPEN",
		"items": {"log": {"price": 12.5, "stock": 40.0, "buy": 13.0, "sell": 11.5, "elasticity": 0.25}},
	})
	var pb := parse_price_book_payload(sample_pb)
	_expect(failures, bool(pb["ok"]) and int(pb["day"]) == 14 and float(pb["items"]["log"]["price"]) == 12.5,
		"price-book parser mismatch")

	# 8. Hermetic JSON round-trip of view state
	var saved = panel.to_dict()
	var parsed: Variant = JSON.parse_string(JSON.stringify(saved))
	_expect(failures, parsed is Dictionary, "view state JSON round-trip failed")
	if parsed is Dictionary:
		var p2 = load("res://scripts/shop_stall_panels.gd").new()
		_expect(failures, bool(p2.from_dict(parsed)["ok"]), "from_dict failed")
		_expect(failures, p2.node_id == "argutara", "node_id preserved across round-trip")

	return failures
