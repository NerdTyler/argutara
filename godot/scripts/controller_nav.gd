class_name ControllerNav
extends RefCounted
## Controller spatial focus navigation + menu back-stack (Lane B).
## Standalone, main.gd-free module: nothing here is wired into the live
## game yet; Gord integrates via the hooks in the header notes below.
##
## Why: main.gd controller_menu_input() currently moves D-pad focus with
## find_next_valid_focus()/find_prev_valid_focus() (linear tree order), so
## D-pad Right in a 9-wide inventory grid or a two-column options panel
## walks the tree instead of moving spatially. This module is the pure
## picker that replaces that branch: snapshot the visible controls once
## per press, ask for the best index in a direction, grab_focus() it.
##
## Integrator wiring (main.gd, not done here):
##   const ControllerNavMod := preload("res://scripts/controller_nav.gd")
##   # preload by path, not the class_name: a fresh class_name is absent
##   # from the global class cache until the editor re-imports (same note
##   # as gear_systems.gd / claim_protection.gd integration).
##   var nav_stack = ControllerNavMod.BackStack.new()
##   # D-pad branch: collect the open panel's focusable controls in a
##   # stable order, then:
##   var items := ControllerNavMod.items_from_controls(controls)
##   var cur := controls.find(get_viewport().gui_get_focus_owner())
##   var nxt := ControllerNavMod.pick(items, cur, dir)  # dir: Vector2
##   if nxt >= 0:
##       ControllerNavMod.focus_index(items, nxt)
##   # Opening a sub-panel: nav_stack.push("options", cur)
##   # B button: var back := nav_stack.pop()  # {} = nothing to go back to
##   #   -> close current panel, reopen back["id"], restore focus to
##   #      back["focus_index"] (re-snapshot items first; indices are
##   #      only meaningful against the same control order).
##
## Conventions matched to the repo: class_name + extends RefCounted,
## static func selftest() -> Array returning plain failure strings
## ([] = pass), no scene-tree state in the core picker.
##
## Item shapes accepted by pick()/first_focusable() (indices in the
## result always refer to positions in the array you passed in):
##   - Rect2                       (always visible + focusable)
##   - Control                     (rect/visible/focusable derived live)
##   - Dictionary {
##       "rect": Rect2,            # optional if "control" given
##       "control": Control,       # optional
##       "visible": bool = true,   # explicit key overrides the control
##       "focusable": bool = true, # explicit key overrides the control
##       "enabled": bool = true,   # false = skipped like disabled
##     }
## A zero/negative-size rect is never eligible (collapsed/hidden cell).

const DIR_UP := Vector2(0.0, -1.0)
const DIR_DOWN := Vector2(0.0, 1.0)
const DIR_LEFT := Vector2(-1.0, 0.0)
const DIR_RIGHT := Vector2(1.0, 0.0)

## Cone half-angle gate: candidate centre must lie within acos(MIN_DOT)
## of the pressed direction (~69 degrees). Rejects mostly-perpendicular
## candidates so D-pad Right never jumps to the row below.
const MIN_DOT := 0.35
## Score = primary_distance + CROSS_WEIGHT * effective_cross_offset.
## Cross-axis misalignment is penalised harder than distance so the
## aligned cell wins over a nearer diagonal.
const CROSS_WEIGHT := 2.5
## Fraction of cross-axis interval overlap subtracted from the cross
## offset: a wide button whose band overlaps the current control's band
## counts as better aligned than its centre alone suggests.
const OVERLAP_FACTOR := 0.5
const EPS := 0.001


# ---------------------------------------------------------------------------
# Item normalisation (pure snapshot; Control reads happen only here)
# ---------------------------------------------------------------------------

## Normalise one item to {"rect": Rect2, "eligible": bool,
## "control": Control-or-null}. Unknown types are ineligible.
static func normalize_item(item: Variant) -> Dictionary:
	var rect := Rect2()
	var visible := true
	var focusable := true
	var enabled := true
	var control: Variant = null
	if item is Rect2:
		rect = item
	elif item is Control:
		control = item
		var derived := _control_state(item)
		rect = derived["rect"]
		visible = derived["visible"]
		focusable = derived["focusable"]
		enabled = derived["enabled"]
	elif item is Dictionary:
		if item.has("control") and item["control"] is Control \
				and is_instance_valid(item["control"]):
			control = item["control"]
			var derived := _control_state(control)
			rect = derived["rect"]
			visible = derived["visible"]
			focusable = derived["focusable"]
			enabled = derived["enabled"]
		if item.has("rect") and item["rect"] is Rect2:
			rect = item["rect"]
		if item.has("visible"):
			visible = bool(item["visible"])
		if item.has("focusable"):
			focusable = bool(item["focusable"])
		if item.has("enabled"):
			enabled = bool(item["enabled"])
	else:
		return {"rect": rect, "eligible": false, "control": null}
	var eligible := visible and focusable and enabled \
		and rect.size.x > 0.0 and rect.size.y > 0.0
	return {"rect": rect, "eligible": eligible, "control": control}


static func _control_state(control: Control) -> Dictionary:
	var enabled := true
	if "disabled" in control and bool(control.get("disabled")):
		enabled = false
	return {
		"rect": control.get_global_rect(),
		"visible": control.is_visible_in_tree() if control.is_inside_tree() \
			else control.visible,
		"focusable": control.focus_mode != Control.FOCUS_NONE,
		"enabled": enabled,
	}


## Snapshot Controls into item dictionaries, preserving input order and
## length (non-Control / freed entries become ineligible placeholders)
## so a picked index maps straight back into `controls`.
static func items_from_controls(controls: Array) -> Array:
	var items: Array = []
	for entry in controls:
		if entry is Control and is_instance_valid(entry):
			var state := _control_state(entry)
			items.append({
				"control": entry,
				"rect": state["rect"],
				"visible": state["visible"],
				"focusable": state["focusable"],
				"enabled": state["enabled"],
			})
		else:
			items.append({"control": null, "rect": Rect2(),
				"visible": false, "focusable": false, "enabled": false})
	return items


## grab_focus() the control behind items[idx]. False when the item has
## no live in-tree control (e.g. pure Rect2 items); the caller then
## applies the index to its own widget list.
static func focus_index(items: Array, idx: int) -> bool:
	if idx < 0 or idx >= items.size():
		return false
	var control: Variant = normalize_item(items[idx])["control"]
	if control is Control and is_instance_valid(control) \
			and control.is_inside_tree():
		control.grab_focus()
		return true
	return false


# ---------------------------------------------------------------------------
# Spatial picker (pure)
# ---------------------------------------------------------------------------

## Best index to move focus to from `current` in `direction`
## (any non-zero Vector2; normalised internally, diagonals allowed).
## Returns -1 when nothing eligible lies in that direction.
##
## opts (all optional):
##   "wrap": bool = false        wrap to the far side when at an edge
##   "min_dot": float = MIN_DOT  cone gate, clamped to [0, 1]
##   "cross_weight": float = CROSS_WEIGHT, clamped to >= 0
##   "overlap_factor": float = OVERLAP_FACTOR, clamped to [0, 1]
##
## `current` may be -1 / out of range / a zero-size rect (no focus yet):
## then the first eligible item in reading order is returned, same as
## first_focusable(). A current item that is merely disabled/invisible
## still anchors the search from its rect.
static func pick(items: Array, current: int, direction: Vector2,
		opts: Dictionary = {}) -> int:
	if items.is_empty() or direction.length() < EPS:
		return -1
	var dir := direction.normalized()
	if current < 0 or current >= items.size():
		return first_focusable(items)
	var cur_rect: Rect2 = normalize_item(items[current])["rect"]
	if cur_rect.size.x <= 0.0 or cur_rect.size.y <= 0.0:
		return first_focusable(items)
	var wrap := bool(opts.get("wrap", false))
	var min_dot := clampf(float(opts.get("min_dot", MIN_DOT)), 0.0, 1.0)
	var cross_weight := maxf(float(opts.get("cross_weight", CROSS_WEIGHT)), 0.0)
	var overlap_factor := clampf(
		float(opts.get("overlap_factor", OVERLAP_FACTOR)), 0.0, 1.0)
	var origin := cur_rect.get_center()
	var perp := Vector2(-dir.y, dir.x)

	var best := -1
	var best_score := INF
	var best_cross := INF
	var best_primary := INF
	var best_wrap := -1
	var best_wrap_value := -INF
	for i in items.size():
		if i == current:
			continue
		var norm := normalize_item(items[i])
		if not norm["eligible"]:
			continue
		var rect: Rect2 = norm["rect"]
		var delta := rect.get_center() - origin
		var dist := delta.length()
		if dist < EPS:
			continue
		var primary := delta.dot(dir)
		var cross := absf(delta.dot(perp))
		var cross_eff := maxf(0.0, cross - overlap_factor
			* _cross_overlap(cur_rect, rect, dir))
		if primary > EPS:
			if primary / dist < min_dot:
				continue
			var score := primary + cross_weight * cross_eff
			# Deterministic tie-break: score, then alignment, then
			# distance, then lowest index (scan order keeps it).
			if score < best_score - EPS \
					or (absf(score - best_score) <= EPS
						and (cross_eff < best_cross - EPS
							or (absf(cross_eff - best_cross) <= EPS
								and primary < best_primary - EPS))):
				best = i
				best_score = score
				best_cross = cross_eff
				best_primary = primary
		elif wrap and primary < -EPS:
			if -primary / dist < min_dot:
				continue
			# Farthest behind, penalised by misalignment: D-pad Down
			# at the bottom of a column wraps to its top, D-pad Right
			# at a row's end wraps to that row's start.
			var value := -primary - cross_weight * cross_eff
			if value > best_wrap_value + EPS:
				best_wrap = i
				best_wrap_value = value
	if best >= 0:
		return best
	return best_wrap if wrap else -1


## pick() over a plain Rect2 array (same opts). Thin alias so callers
## with raw rects (inventory grids, slot layouts) read clearly.
static func pick_rects(rects: Array, current: int, direction: Vector2,
		opts: Dictionary = {}) -> int:
	return pick(rects, current, direction, opts)


## Score of one candidate (lower = better), INF when the cone/primary
## gate rejects it. Exposed for integrator debugging and tests; wrap
## candidates are not scored here.
static func score_candidate(current_rect: Rect2, candidate_rect: Rect2,
		direction: Vector2, opts: Dictionary = {}) -> float:
	if direction.length() < EPS:
		return INF
	var dir := direction.normalized()
	var delta := candidate_rect.get_center() - current_rect.get_center()
	var dist := delta.length()
	if dist < EPS:
		return INF
	var primary := delta.dot(dir)
	if primary <= EPS:
		return INF
	var min_dot := clampf(float(opts.get("min_dot", MIN_DOT)), 0.0, 1.0)
	if primary / dist < min_dot:
		return INF
	var cross_weight := maxf(float(opts.get("cross_weight", CROSS_WEIGHT)), 0.0)
	var overlap_factor := clampf(
		float(opts.get("overlap_factor", OVERLAP_FACTOR)), 0.0, 1.0)
	var cross := absf(delta.dot(Vector2(-dir.y, dir.x)))
	var cross_eff := maxf(0.0, cross - overlap_factor
		* _cross_overlap(current_rect, candidate_rect, dir))
	return primary + cross_weight * cross_eff


## First eligible index in reading order (topmost row, then leftmost;
## centres within 8px vertically count as the same row). -1 if none.
static func first_focusable(items: Array) -> int:
	var best := -1
	var best_center := Vector2.ZERO
	for i in items.size():
		var norm := normalize_item(items[i])
		if not norm["eligible"]:
			continue
		var center: Vector2 = (norm["rect"] as Rect2).get_center()
		if best < 0 or center.y < best_center.y - 8.0 \
				or (absf(center.y - best_center.y) <= 8.0
					and center.x < best_center.x - EPS):
			best = i
			best_center = center
	return best


## Overlap length of the two rects' intervals on the cross axis.
## Only meaningful for axis-aligned directions (D-pad); diagonals get 0.
static func _cross_overlap(a: Rect2, b: Rect2, dir: Vector2) -> float:
	if absf(dir.x) > 0.99:
		return maxf(0.0, minf(a.position.y + a.size.y,
			b.position.y + b.size.y) - maxf(a.position.y, b.position.y))
	if absf(dir.y) > 0.99:
		return maxf(0.0, minf(a.position.x + a.size.x,
			b.position.x + b.size.x) - maxf(a.position.x, b.position.x))
	return 0.0


static func direction_from_string(name: String) -> Vector2:
	match name.strip_edges().to_lower():
		"up":
			return DIR_UP
		"down":
			return DIR_DOWN
		"left":
			return DIR_LEFT
		"right":
			return DIR_RIGHT
	return Vector2.ZERO


## Dominant-axis name for a direction ("up"/"down"/"left"/"right"),
## "" for a zero vector.
static func direction_name(direction: Vector2) -> String:
	if direction.length() < EPS:
		return ""
	if absf(direction.x) >= absf(direction.y):
		return "right" if direction.x > 0.0 else "left"
	return "down" if direction.y > 0.0 else "up"


# ---------------------------------------------------------------------------
# Back-stack (pure): panel history for the B button
# ---------------------------------------------------------------------------

## Menu back-stack. Each entry: {"id": String, "focus_index": int,
## "data": Dictionary}. Pure logic, no scene references: ids are the
## integrator's panel names ("pause", "options", "worlds", ...).
class BackStack:
	extends RefCounted

	const MAX_DEPTH := 32

	var _entries: Array = []

	## Push a panel. Re-pushing an id already in the stack truncates
	## everything above it and refreshes its entry (opening Options
	## from Pause, going back, opening Options again never duplicates).
	## Returns true when a new entry was added; false for a refresh,
	## an empty id, or a full stack (MAX_DEPTH).
	func push(id: String, focus_index: int = -1,
			data: Dictionary = {}) -> bool:
		if id.is_empty():
			return false
		var existing := _find(id)
		if existing >= 0:
			_entries.resize(existing + 1)
			_entries[existing] = _entry(id, focus_index, data)
			return false
		if _entries.size() >= MAX_DEPTH:
			return false
		_entries.append(_entry(id, focus_index, data))
		return true

	## Pop the top entry (a copy; mutating it cannot corrupt the
	## stack). {} when empty: B at the root does nothing.
	func pop() -> Dictionary:
		if _entries.is_empty():
			return {}
		return (_entries.pop_back() as Dictionary).duplicate(true)

	## Top entry copy without popping. {} when empty.
	func peek() -> Dictionary:
		if _entries.is_empty():
			return {}
		return (_entries[_entries.size() - 1] as Dictionary).duplicate(true)

	func current_id() -> String:
		if _entries.is_empty():
			return ""
		return str(_entries[_entries.size() - 1]["id"])

	func depth() -> int:
		return _entries.size()

	func is_empty() -> bool:
		return _entries.is_empty()

	func clear() -> void:
		_entries.clear()

	func contains(id: String) -> bool:
		return _find(id) >= 0

	## Panel ids bottom-to-top (breadcrumb / debug).
	func ids() -> Array:
		var out: Array = []
		for entry in _entries:
			out.append(str(entry["id"]))
		return out

	## Replace the top entry in place (panel swaps without growing
	## history). False when empty or id is empty / already below top.
	func replace_top(id: String, focus_index: int = -1,
			data: Dictionary = {}) -> bool:
		if _entries.is_empty() or id.is_empty():
			return false
		var existing := _find(id)
		if existing >= 0 and existing < _entries.size() - 1:
			return false
		_entries[_entries.size() - 1] = _entry(id, focus_index, data)
		return true

	## Remove `id` and everything above it, returning its entry copy
	## ("close back to Pause"). {} and no change when id is absent.
	func pop_to(id: String) -> Dictionary:
		var idx := _find(id)
		if idx < 0:
			return {}
		var entry: Dictionary = (_entries[idx] as Dictionary).duplicate(true)
		_entries.resize(idx)
		return entry

	## Remember where focus was on the top panel before opening a
	## child, so pop() can restore it. False when empty.
	func set_top_focus(focus_index: int) -> bool:
		if _entries.is_empty():
			return false
		_entries[_entries.size() - 1]["focus_index"] = focus_index
		return true

	func to_dict() -> Dictionary:
		return {"entries": _entries.duplicate(true)}

	## Load a to_dict() snapshot, skipping malformed entries and
	## capping at MAX_DEPTH. Returns entries loaded.
	func load_dict(snapshot: Dictionary) -> int:
		_entries.clear()
		var raw: Variant = snapshot.get("entries", [])
		if not (raw is Array):
			return 0
		for entry in raw:
			if _entries.size() >= MAX_DEPTH:
				break
			if entry is Dictionary and not str(entry.get("id", "")).is_empty():
				var data: Variant = entry.get("data", {})
				_entries.append(_entry(str(entry["id"]),
					int(entry.get("focus_index", -1)),
					data if data is Dictionary else {}))
		return _entries.size()

	func _find(id: String) -> int:
		for i in _entries.size():
			if str(_entries[i]["id"]) == id:
				return i
		return -1

	func _entry(id: String, focus_index: int, data: Dictionary) -> Dictionary:
		return {"id": id, "focus_index": focus_index,
			"data": data.duplicate(true)}


## Build a BackStack from a to_dict() snapshot.
static func back_stack_from_dict(snapshot: Dictionary) -> BackStack:
	var stack := BackStack.new()
	stack.load_dict(snapshot)
	return stack


# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	var check := func(cond: bool, label: String) -> void:
		if not cond:
			failures.append(label)

	# 3x3 inventory-style grid, 48px cells, index = row * 3 + col.
	var grid: Array = []
	for row in 3:
		for col in 3:
			grid.append(Rect2(col * 48, row * 48, 40, 40))
	check.call(pick_rects(grid, 4, DIR_RIGHT) == 5, "grid right")
	check.call(pick_rects(grid, 4, DIR_LEFT) == 3, "grid left")
	check.call(pick_rects(grid, 4, DIR_DOWN) == 7, "grid down")
	check.call(pick_rects(grid, 4, DIR_UP) == 1, "grid up")
	check.call(pick_rects(grid, 4, Vector2(1, 1)) == 8, "grid diagonal")
	check.call(pick_rects(grid, 5, DIR_RIGHT) == -1, "grid edge no wrap")
	check.call(pick_rects(grid, 5, DIR_RIGHT, {"wrap": true}) == 3,
		"grid wrap right to row start")
	check.call(pick_rects(grid, 7, DIR_DOWN, {"wrap": true}) == 1,
		"grid wrap down to column top")
	check.call(pick_rects(grid, 0, DIR_LEFT) == -1, "grid corner left")
	check.call(pick_rects(grid, 4, Vector2.ZERO) == -1, "zero direction")
	check.call(pick_rects([], 0, DIR_RIGHT) == -1, "empty items")
	check.call(pick_rects(grid, -1, DIR_DOWN) == 0,
		"no current -> first focusable")
	check.call(pick_rects(grid, 99, DIR_DOWN) == 0,
		"out-of-range current -> first focusable")

	# Vertical menu column; invisible + unfocusable + disabled skipped.
	var menu: Array = [
		{"rect": Rect2(100, 0, 200, 40)},
		{"rect": Rect2(100, 50, 200, 40), "visible": false},
		{"rect": Rect2(100, 100, 200, 40), "focusable": false},
		{"rect": Rect2(100, 150, 200, 40), "enabled": false},
		{"rect": Rect2(100, 200, 200, 40)},
	]
	check.call(pick(menu, 0, DIR_DOWN) == 4, "menu skips ineligible")
	check.call(pick(menu, 4, DIR_UP) == 0, "menu up skips ineligible")
	check.call(pick(menu, 0, DIR_DOWN, {"wrap": true}) == 4,
		"menu down before wrap")
	check.call(pick(menu, 4, DIR_DOWN, {"wrap": true}) == 0,
		"menu wrap down to top")
	check.call(first_focusable(menu) == 0, "menu first focusable")
	# Disabled current still anchors from its rect.
	check.call(pick(menu, 3, DIR_DOWN) == 4, "disabled current anchors")
	# Zero-size rect never eligible.
	var with_collapsed: Array = [Rect2(0, 0, 40, 40), Rect2(0, 50, 0, 40),
		Rect2(0, 100, 40, 40)]
	check.call(pick(with_collapsed, 0, DIR_DOWN) == 2, "zero-size skipped")

	# Cone gate: mostly-perpendicular candidate rejected by default,
	# admitted when the integrator widens min_dot.
	var cone: Array = [Rect2(0, 0, 40, 40), Rect2(50, 200, 40, 40)]
	check.call(pick(cone, 0, DIR_RIGHT) == -1, "cone rejects perpendicular")
	check.call(pick(cone, 0, DIR_RIGHT, {"min_dot": 0.2}) == 1,
		"cone widened by opts")
	check.call(score_candidate(cone[0], cone[1], DIR_RIGHT) == INF,
		"score INF outside cone")
	check.call(score_candidate(cone[1], cone[0], DIR_RIGHT) == INF,
		"score INF behind")
	check.call(score_candidate(grid[4], grid[5], DIR_RIGHT) < INF,
		"score finite ahead")

	# Alignment beats raw distance: far aligned vs near diagonal.
	var staggered: Array = [Rect2(0, 0, 40, 40), Rect2(140, 0, 40, 40),
		Rect2(50, 50, 40, 40)]
	check.call(pick(staggered, 0, DIR_RIGHT) == 1,
		"aligned far beats diagonal near")

	# Overlap bonus: wide band-overlapping button below beats a nearer
	# narrow off-axis one only because of the overlap term.
	var wide: Array = [Rect2(0, 0, 40, 40), Rect2(-60, 100, 200, 40),
		Rect2(30, 70, 40, 40)]
	check.call(pick(wide, 0, DIR_DOWN) == 1, "overlap bonus wide button")
	check.call(pick(wide, 0, DIR_DOWN, {"overlap_factor": 0.0}) == 2,
		"no overlap bonus flips pick")

	# Deterministic tie: symmetric candidates -> lowest index.
	var tie: Array = [Rect2(0, 0, 40, 40), Rect2(100, -50, 40, 40),
		Rect2(100, 50, 40, 40)]
	check.call(pick(tie, 0, DIR_RIGHT) == 1, "tie keeps lowest index")

	# Reading order: same-row leftmost first even if listed later.
	var reading: Array = [Rect2(200, 100, 40, 40), Rect2(0, 104, 40, 40),
		Rect2(0, 0, 40, 40)]
	check.call(first_focusable(reading) == 2, "reading order top row")
	check.call(first_focusable([reading[0], reading[1]]) == 1,
		"reading order same row leftmost")
	check.call(first_focusable([{"rect": Rect2(0, 0, 40, 40),
		"visible": false}]) == -1, "reading order none eligible")

	# Direction helpers.
	check.call(direction_from_string(" Down ") == DIR_DOWN, "dir from string")
	check.call(direction_from_string("sideways") == Vector2.ZERO,
		"dir from bad string")
	check.call(direction_name(Vector2(0.2, -1)) == "up", "dir name up")
	check.call(direction_name(Vector2(-3, 1)) == "left", "dir name left")
	check.call(direction_name(Vector2.ZERO) == "", "dir name zero")

	# Control snapshot: Button focusable, plain Control not, disabled
	# Button ineligible; indices preserved incl. junk entries.
	var btn := Button.new()
	btn.position = Vector2(0, 0)
	btn.size = Vector2(120, 40)
	var label := Control.new()
	label.position = Vector2(0, 50)
	label.size = Vector2(120, 40)
	var disabled_btn := Button.new()
	disabled_btn.position = Vector2(0, 100)
	disabled_btn.size = Vector2(120, 40)
	disabled_btn.disabled = true
	var snap := items_from_controls([btn, label, disabled_btn, null])
	check.call(snap.size() == 4, "snapshot preserves length")
	check.call(normalize_item(snap[0])["eligible"], "snapshot button eligible")
	check.call(not normalize_item(snap[1])["eligible"],
		"snapshot plain control ineligible")
	check.call(not normalize_item(snap[2])["eligible"],
		"snapshot disabled ineligible")
	check.call(not normalize_item(snap[3])["eligible"],
		"snapshot null placeholder ineligible")
	check.call(pick(snap, 0, DIR_DOWN) == -1,
		"snapshot pick finds nothing eligible below")
	check.call(not focus_index(snap, 0),
		"focus_index refuses out-of-tree control")
	check.call(not focus_index(snap, 99), "focus_index bad index")
	btn.free()
	label.free()
	disabled_btn.free()

	# Back-stack behaviour.
	var stack := BackStack.new()
	check.call(stack.is_empty() and stack.depth() == 0, "stack starts empty")
	check.call(stack.pop().is_empty(), "stack pop empty")
	check.call(stack.peek().is_empty(), "stack peek empty")
	check.call(stack.current_id() == "", "stack current empty")
	check.call(not stack.push(""), "stack rejects empty id")
	check.call(stack.push("pause", 2), "stack push pause")
	check.call(stack.push("options", 0, {"tab": "video"}),
		"stack push options")
	check.call(stack.push("controls", 5), "stack push controls")
	check.call(stack.depth() == 3 and stack.current_id() == "controls",
		"stack depth/current")
	check.call(stack.ids() == ["pause", "options", "controls"], "stack ids")
	check.call(stack.contains("options") and not stack.contains("worlds"),
		"stack contains")
	# Re-push truncates above and refreshes instead of duplicating.
	check.call(not stack.push("options", 3), "stack re-push refreshes")
	check.call(stack.ids() == ["pause", "options"], "stack re-push truncates")
	check.call(int(stack.peek()["focus_index"]) == 3,
		"stack re-push updates focus")
	check.call(stack.set_top_focus(7)
		and int(stack.peek()["focus_index"]) == 7, "stack set_top_focus")
	# Peek/pop copies cannot corrupt the stack.
	var peeked := stack.peek()
	peeked["id"] = "mutated"
	check.call(stack.current_id() == "options", "stack peek is a copy")
	var popped := stack.pop()
	check.call(str(popped["id"]) == "options"
		and int(popped["focus_index"]) == 7, "stack pop returns entry")
	check.call(stack.current_id() == "pause", "stack pop exposes parent")
	# Push data is copied in.
	var payload := {"tab": "audio"}
	stack.push("options", 1, payload)
	payload["tab"] = "mutated"
	check.call(str(stack.peek()["data"]["tab"]) == "audio",
		"stack push copies data")
	# replace_top + pop_to.
	check.call(stack.replace_top("worlds", 4), "stack replace_top")
	check.call(stack.ids() == ["pause", "worlds"], "stack replace ids")
	check.call(not stack.replace_top("pause"), "stack replace rejects below")
	stack.push("confirm", 0)
	var back := stack.pop_to("pause")
	check.call(str(back["id"]) == "pause" and stack.is_empty(),
		"stack pop_to root")
	check.call(stack.pop_to("pause").is_empty(), "stack pop_to absent")
	check.call(not stack.replace_top("options"), "stack replace empty")
	check.call(not stack.set_top_focus(1), "stack set focus empty")
	# Serialisation round-trip incl. malformed entries skipped.
	stack.push("pause", 2)
	stack.push("options", 6, {"tab": "video"})
	var restored := back_stack_from_dict(stack.to_dict())
	check.call(restored.ids() == ["pause", "options"]
		and int(restored.peek()["focus_index"]) == 6
		and str(restored.peek()["data"]["tab"]) == "video",
		"stack dict round-trip")
	var junk := back_stack_from_dict({"entries": [
		{"id": ""}, {"nope": 1}, "junk", {"id": "pause", "focus_index": 1}]})
	check.call(junk.ids() == ["pause"], "stack load skips malformed")
	check.call(back_stack_from_dict({}).is_empty(), "stack load empty dict")
	# Depth cap rejects instead of growing unbounded.
	var deep := BackStack.new()
	var filled := true
	for i in BackStack.MAX_DEPTH:
		filled = deep.push("panel_%d" % i) and filled
	check.call(filled and deep.depth() == BackStack.MAX_DEPTH,
		"stack fills to cap")
	check.call(not deep.push("one_too_many"), "stack cap rejects push")
	deep.clear()
	check.call(deep.is_empty(), "stack clear")

	return failures
