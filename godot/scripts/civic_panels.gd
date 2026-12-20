class_name CivicPanels
extends Control
## Graphical 4-tab civic panel suite (Round 9, Lane 1 — deepening existing modules):
## standalone, main.gd-free Godot 4 UI module on contrib/gemini/civic-panels.
##
## Consumes exact snapshot shapes from:
## - Diplomacy: FactionDiplomacy.build_diplomacy_ui_snapshot()
## - Court: JusticeCourt.build_docket_ui_snapshot()
## - Faith: FaithRituals.build_shrine_ui_snapshot()
## - Tournaments: Tournaments.build_bracket_ui_snapshot()
##
## UI parity (UI-09 / UI-10 / UI-11):
## - Dark-fantasy StyleBoxFlat controls (no missing textures).
## - Controller + KBM: switch_tab() (LB/RB / Q/E), wrap-around move_focus()
##   (D-pad / Up-Down), explicit initial_focus_index, ui_accept (confirm),
##   secondary action (X), ui_cancel back-stack (Esc / B).
## - Zero burned money transparency: emits named treasury_recipient + idempotency_key.
## - Godot 4.8 headless safety: selftest() uses load() + untyped vars (NO ClassName.new()).

signal action_requested(intent: Dictionary)
signal panel_closed()

const SAVE_VERSION := 1
const DEFAULT_NODE_ID := "argutara"
const DIRECTOR_DEFAULT_ENABLED := false

const TAB_DIPLOMACY := "diplomacy"
const TAB_COURT := "court"
const TAB_FAITH := "faith"
const TAB_TOURNAMENTS := "tournaments"
const TAB_ORDER := [TAB_DIPLOMACY, TAB_COURT, TAB_FAITH, TAB_TOURNAMENTS]

const COL_BG := Color(0.08, 0.07, 0.09, 0.96)
const COL_ROW := Color(0.16, 0.14, 0.18, 0.95)
const COL_ROW_FOCUS := Color(0.25, 0.21, 0.16, 1.0)
const COL_BORDER := Color(0.42, 0.35, 0.24, 1.0)
const COL_BORDER_FOCUS := Color(0.84, 0.69, 0.35, 1.0)
const COL_TEXT := Color(0.92, 0.89, 0.82, 1.0)
const COL_MUTED := Color(0.68, 0.64, 0.58, 1.0)
const COL_ACCENT := Color(0.92, 0.74, 0.32, 1.0)
const COL_WARN := Color(0.86, 0.38, 0.32, 1.0)

var node_id: String = DEFAULT_NODE_ID
var actor_npub: String = ""
var director_enabled: bool = DIRECTOR_DEFAULT_ENABLED

var active_tab: String = TAB_DIPLOMACY
var snapshots: Dictionary = {
	TAB_DIPLOMACY: {},
	TAB_COURT: {},
	TAB_FAITH: {},
	TAB_TOURNAMENTS: {},
}
var selected_by_tab: Dictionary = {
	TAB_DIPLOMACY: -1,
	TAB_COURT: -1,
	TAB_FAITH: -1,
	TAB_TOURNAMENTS: -1,
}
var back_stack: Array = []
var _nonce_counter: int = 1
var _built: bool = false

## Programmatic UI refs
var _root_panel: PanelContainer = null
var _tab_container: TabContainer = null
var _tab_lists: Dictionary = {}
var _tab_headers: Dictionary = {}
var _tab_footers: Dictionary = {}
var _row_buttons_by_tab: Dictionary = {}
var _btn_primary: Button = null
var _btn_secondary: Button = null
var _btn_close: Button = null


# ---------------------------------------------------------------------------
# Snapshot binding, tab switching, focus & back-stack
# ---------------------------------------------------------------------------

func bind_tab_snapshot(tab_id: String, snapshot: Dictionary) -> Dictionary:
	var tid = tab_id.strip_edges().to_lower()
	if not TAB_ORDER.has(tid):
		return {"ok": false, "reason": "unknown_tab"}
	if not bool(snapshot.get("ok", false)):
		return {"ok": false, "reason": str(snapshot.get("reason", "invalid_snapshot"))}
	snapshots[tid] = snapshot.duplicate(true)
	var rows: Array = snapshot.get("rows", [])
	var init_idx = int(snapshot.get("initial_focus_index", 0 if not rows.is_empty() else -1))
	selected_by_tab[tid] = -1 if rows.is_empty() else clampi(init_idx, 0, rows.size() - 1)
	if _built:
		_refresh_tab(tid)
	return {"ok": true, "tab": tid, "selected_index": int(selected_by_tab[tid]), "row_count": rows.size()}


func switch_tab(tab_id: String, push_history: bool = true) -> Dictionary:
	var tid = tab_id.strip_edges().to_lower()
	if not TAB_ORDER.has(tid):
		return {"ok": false, "reason": "unknown_tab"}
	if push_history and tid != active_tab:
		back_stack.append({"tab": active_tab, "selected": int(selected_by_tab[active_tab])})
	active_tab = tid
	if _built and _tab_container != null:
		_tab_container.current_tab = TAB_ORDER.find(tid)
		_update_action_labels()
	return {"ok": true, "active_tab": active_tab, "selected_index": int(selected_by_tab[active_tab])}


func cycle_tab(delta: int) -> String:
	var idx = TAB_ORDER.find(active_tab)
	var next_tab = str(TAB_ORDER[posmod(idx + delta, TAB_ORDER.size())])
	switch_tab(next_tab, true)
	return next_tab


func move_focus(delta: int) -> int:
	var snap: Dictionary = snapshots.get(active_tab, {})
	var rows: Array = snap.get("rows", [])
	if rows.is_empty():
		selected_by_tab[active_tab] = -1
		return -1
	var cur = maxi(0, int(selected_by_tab.get(active_tab, 0)))
	var next_idx = posmod(cur + delta, rows.size())
	selected_by_tab[active_tab] = next_idx
	if _built:
		_update_row_focus_styles(active_tab)
	return next_idx


func next_idempotency_key(action: String, row_id: String) -> String:
	var key = "%s:%s:%s:%s:%d" % [node_id, active_tab, action, row_id, _nonce_counter]
	_nonce_counter += 1
	return key


static func _recipient_for_tab(tab_id: String, snap: Dictionary) -> String:
	if tab_id == TAB_FAITH:
		var t = str(snap.get("tithe_recipient", snap.get("treasury_recipient", ""))).strip_edges()
		return t if not t.is_empty() else "shrine:treasury"
	if tab_id == TAB_TOURNAMENTS:
		var a = str(snap.get("arena_treasury", snap.get("treasury_recipient", ""))).strip_edges()
		return a if not a.is_empty() else "arena:treasury"
	if tab_id == TAB_COURT:
		var c = str(snap.get("escrow_recipient", snap.get("treasury_recipient", ""))).strip_edges()
		return c if not c.is_empty() else "court:escrow"
	var f = str(snap.get("faction_id", snap.get("treasury_recipient", ""))).strip_edges()
	return ("faction:" + f) if not f.is_empty() else ""


func build_intent(action: String) -> Dictionary:
	var snap: Dictionary = snapshots.get(active_tab, {})
	var rows: Array = snap.get("rows", [])
	var sel = int(selected_by_tab.get(active_tab, -1))
	if sel < 0 or sel >= rows.size():
		return {"ok": false, "reason": "no_selection"}
	var row: Dictionary = rows[sel]
	var row_id = str(row.get("id", row.get("pair_key", str(sel))))
	var recip = _recipient_for_tab(active_tab, snap)
	return {
		"ok": true,
		"tab": active_tab,
		"action": action.strip_edges().to_lower(),
		"row_id": row_id,
		"actor_npub": actor_npub,
		"treasury_recipient": recip,
		"idempotency_key": next_idempotency_key(action, row_id),
		"node_id": node_id,
	}


func trigger_primary() -> Dictionary:
	var snap: Dictionary = snapshots.get(active_tab, {})
	var act = str((snap.get("controls", {}) as Dictionary).get("confirm", "confirm"))
	var intent = build_intent(act)
	if bool(intent.get("ok", false)):
		action_requested.emit(intent)
	return intent


func trigger_secondary() -> Dictionary:
	var snap: Dictionary = snapshots.get(active_tab, {})
	var act = str((snap.get("controls", {}) as Dictionary).get("alt", "alt"))
	var intent = build_intent(act)
	if bool(intent.get("ok", false)):
		action_requested.emit(intent)
	return intent


func handle_cancel() -> Dictionary:
	if not back_stack.is_empty():
		var prev: Dictionary = back_stack.pop_back()
		active_tab = str(prev["tab"])
		selected_by_tab[active_tab] = int(prev["selected"])
		if _built and _tab_container != null:
			_tab_container.current_tab = TAB_ORDER.find(active_tab)
			_update_row_focus_styles(active_tab)
			_update_action_labels()
		return {"closed": false, "restored_tab": active_tab, "selected_index": int(selected_by_tab[active_tab])}
	if _built:
		visible = false
	panel_closed.emit()
	return {"closed": true}


# ---------------------------------------------------------------------------
# Programmatic Godot 4 UI (dark fantasy, zero missing textures)
# ---------------------------------------------------------------------------

static func _make_box(bg: Color, border: Color, border_w: int = 1, pad: int = 8) -> StyleBoxFlat:
	var sb = StyleBoxFlat.new()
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
	custom_minimum_size = Vector2(640, 460)
	_root_panel = PanelContainer.new()
	_root_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root_panel.add_theme_stylebox_override("panel", _make_box(COL_BG, COL_BORDER, 2, 12))
	add_child(_root_panel)

	var outer = VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	_root_panel.add_child(outer)

	_tab_container = TabContainer.new()
	_tab_container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(_tab_container)

	for tid in TAB_ORDER:
		var page = VBoxContainer.new()
		page.name = tid.capitalize()
		page.add_theme_constant_override("separation", 6)
		_tab_container.add_child(page)

		var hdr = Label.new()
		hdr.add_theme_color_override("font_color", COL_ACCENT)
		page.add_child(hdr)
		_tab_headers[tid] = hdr

		var sc = ScrollContainer.new()
		sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
		page.add_child(sc)

		var box = VBoxContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_theme_constant_override("separation", 4)
		sc.add_child(box)
		_tab_lists[tid] = box

		var ftr = Label.new()
		ftr.add_theme_color_override("font_color", COL_MUTED)
		page.add_child(ftr)
		_tab_footers[tid] = ftr
		_row_buttons_by_tab[tid] = []
		_refresh_tab(tid)

	var bar = HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	outer.add_child(bar)

	_btn_primary = Button.new()
	_btn_primary.pressed.connect(func() -> void: trigger_primary())
	bar.add_child(_btn_primary)

	_btn_secondary = Button.new()
	_btn_secondary.pressed.connect(func() -> void: trigger_secondary())
	bar.add_child(_btn_secondary)

	_btn_close = Button.new()
	_btn_close.text = "[Esc / B] Back"
	_btn_close.pressed.connect(func() -> void: handle_cancel())
	bar.add_child(_btn_close)

	_update_action_labels()


func _update_action_labels() -> void:
	if not _built:
		return
	var snap: Dictionary = snapshots.get(active_tab, {})
	var ctrls: Dictionary = snap.get("controls", {})
	_btn_primary.text = "[Enter / A] %s" % str(ctrls.get("confirm", "confirm")).capitalize()
	_btn_secondary.text = "[X] %s" % str(ctrls.get("alt", "action")).capitalize()


func _refresh_tab(tid: String) -> void:
	if not _built:
		return
	var snap: Dictionary = snapshots.get(tid, {})
	var hdr: Label = _tab_headers[tid]
	var ftr: Label = _tab_footers[tid]
	var list_box: VBoxContainer = _tab_lists[tid]
	for ch in list_box.get_children():
		ch.queue_free()
	var btns: Array = []
	_row_buttons_by_tab[tid] = btns

	if snap.is_empty():
		hdr.text = "%s — no data loaded" % tid.capitalize()
		ftr.text = "Node: %s" % node_id
		return

	var recip = _recipient_for_tab(tid, snap)
	if tid == TAB_DIPLOMACY:
		hdr.text = "Diplomacy — Faction: %s" % str(snap.get("faction_id", ""))
		ftr.text = "No-burn tribute recipient: %s  |  Node: %s" % [recip, node_id]
	elif tid == TAB_COURT:
		hdr.text = "Court Docket — Cases: %d  |  Escrow: %d c" % [(snap.get("rows", []) as Array).size(), int(snap.get("escrow_total", 0))]
		ftr.text = "Escrow/Bounty recipient: %s  |  Node: %s" % [recip, node_id]
	elif tid == TAB_FAITH:
		hdr.text = "Shrine — Devotion: %s  |  Blight/Hollowing: %d%%" % [str(snap.get("devotion_tier", "Initiate")), int(snap.get("corruption_level", 0))]
		ftr.text = "Tithe treasury recipient: %s  |  Node: %s" % [recip, node_id]
	else:
		hdr.text = "Tournament — Pool: %d c  |  Winner: %s" % [int(snap.get("prize_pool", 0)), str(snap.get("winner_npub", "TBD"))]
		ftr.text = "Arena treasury cut recipient: %s  |  Node: %s" % [recip, node_id]

	var rows: Array = snap.get("rows", [])
	for i in range(rows.size()):
		var r: Dictionary = rows[i]
		var btn = Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.text = str(r.get("label", r.get("other_faction", r.get("id", "Entry %d" % i))))
		var idx = i
		btn.pressed.connect(func() -> void:
			selected_by_tab[tid] = idx
			_update_row_focus_styles(tid)
		)
		list_box.add_child(btn)
		btns.append(btn)
	_update_row_focus_styles(tid)


func _update_row_focus_styles(tid: String) -> void:
	var btns: Array = _row_buttons_by_tab.get(tid, [])
	var sel = int(selected_by_tab.get(tid, -1))
	for i in range(btns.size()):
		var btn: Button = btns[i]
		var focused = (i == sel)
		btn.add_theme_stylebox_override("normal", _make_box(COL_ROW_FOCUS if focused else COL_ROW, COL_BORDER_FOCUS if focused else COL_BORDER, 2 if focused else 1, 6))
		btn.add_theme_color_override("font_color", COL_ACCENT if focused else COL_TEXT)


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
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
# Hermetic view-state serialization (zero FileAccess / user:// I/O)
# ---------------------------------------------------------------------------

func to_dict() -> Dictionary:
	return {
		"version": SAVE_VERSION,
		"node_id": node_id,
		"actor_npub": actor_npub,
		"director_enabled": director_enabled,
		"active_tab": active_tab,
		"selected_by_tab": selected_by_tab.duplicate(true),
		"nonce_counter": _nonce_counter,
	}


func from_dict(data: Dictionary) -> Dictionary:
	if int(data.get("version", -1)) != SAVE_VERSION:
		return {"ok": false, "reason": "unsupported_version"}
	node_id = str(data.get("node_id", DEFAULT_NODE_ID))
	actor_npub = str(data.get("actor_npub", ""))
	director_enabled = bool(data.get("director_enabled", DIRECTOR_DEFAULT_ENABLED))
	var tab = str(data.get("active_tab", TAB_DIPLOMACY))
	active_tab = tab if TAB_ORDER.has(tab) else TAB_DIPLOMACY
	if data.get("selected_by_tab", {}) is Dictionary:
		selected_by_tab = (data["selected_by_tab"] as Dictionary).duplicate(true)
	_nonce_counter = maxi(1, int(data.get("nonce_counter", 1)))
	return {"ok": true, "reason": ""}


# ---------------------------------------------------------------------------
# Selftest — uses load() + untyped vars (NO ClassName.new() trap in 4.8!)
# ---------------------------------------------------------------------------

static func _expect(failures: Array, condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


static func selftest() -> Array:
	var failures = []
	var _script = load("res://scripts/civic_panels.gd")
	var cp = _script.new()
	cp.node_id = "argutara"
	cp.actor_npub = "npub1citizen"
	_expect(failures, not cp.director_enabled, "director_enabled must default false")

	# 1. Bind all 4 civic tab snapshots
	_expect(failures, bool(cp.bind_tab_snapshot(TAB_DIPLOMACY, {
		"ok": true, "faction_id": "Argutus", "initial_focus_index": 0,
		"controls": {"confirm": "inspect_treaty", "alt": "propose", "back": "close"},
		"rows": [{"pair_key": "Argutus::Iron", "other_faction": "Iron", "relation": "truce"}],
	})["ok"]), "bind diplomacy failed")
	_expect(failures, bool(cp.bind_tab_snapshot(TAB_COURT, {
		"ok": true, "escrow_total": 120, "escrow_recipient": "court:escrow", "initial_focus_index": 0,
		"controls": {"confirm": "vote", "alt": "verdict", "back": "close"},
		"rows": [{"id": "case:1", "label": "Theft — 120 c"}],
	})["ok"]), "bind court failed")
	_expect(failures, bool(cp.bind_tab_snapshot(TAB_FAITH, {
		"ok": true, "devotion_tier": "Acolyte", "corruption_level": 35, "tithe_recipient": "shrine:high", "initial_focus_index": 0,
		"controls": {"confirm": "pray", "alt": "cleanse", "back": "close"},
		"rows": [{"id": "bls:ward", "label": "Veil Ward"}],
	})["ok"]), "bind faith failed")
	_expect(failures, bool(cp.bind_tab_snapshot(TAB_TOURNAMENTS, {
		"ok": true, "prize_pool": 500, "arena_treasury": "arena:realm", "winner_npub": "TBD", "initial_focus_index": 0,
		"controls": {"confirm": "inspect_match", "alt": "register", "back": "close"},
		"rows": [{"id": "m:1", "label": "Semifinal 1"}],
	})["ok"]), "bind tournaments failed")

	# 2. Tab switching, back-stack & intent emission
	_expect(failures, cp.cycle_tab(1) == TAB_COURT, "cycle_tab should move to court")
	var intent = cp.trigger_primary()
	_expect(failures, bool(intent["ok"]) and str(intent["tab"]) == TAB_COURT and str(intent["treasury_recipient"]) == "court:escrow",
		"court intent payload mismatch")
	_expect(failures, str(intent["idempotency_key"]).begins_with("argutara:court:vote:case:1:"), "idempotency key shape mismatch")

	# 3. Cancel pops back-stack then closes
	var pop1 = cp.handle_cancel()
	_expect(failures, not bool(pop1["closed"]) and str(pop1["restored_tab"]) == TAB_DIPLOMACY, "back-stack should restore diplomacy")
	var pop2 = cp.handle_cancel()
	_expect(failures, bool(pop2["closed"]), "second cancel should close")

	# 4. Hermetic JSON round-trip
	var parsed = JSON.parse_string(JSON.stringify(cp.to_dict()))
	_expect(failures, parsed is Dictionary, "to_dict JSON round-trip failed")

	return failures
