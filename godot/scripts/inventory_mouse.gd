extends RefCounted
## Minecraft-style inventory mouse behavior (Tyler ruling 2026-12-18):
## left-click pick up / place / swap stack, right-click pick half /
## place single, shift-click quick-move between inventory / hotbar /
## chest / crafting, drag distribute evenly (left) / single each
## (right), double-click gather same item, number keys 1-9 swap the
## hovered slot with that hotbar slot. Controller: A pick/place
## (double-tap A gathers), X half/single, Y quick-move, LB/RB cycle
## slot focus. Touch: tap = left-click, long-press = right-click,
## drag with a held stack distributes, drag from a stack drops it on
## the release slot. Cursor-held stack renders following the pointer.
##
## Model: main.gd keeps inventory/chest as item_id -> count dicts and
## hotbar/craft as item-id arrays (save format, crafting, trading all
## speak that). This module owns real slot partitions (inv / hotbar /
## chest / craft, stacks capped at 64) plus the cursor stack, and
## reconciles both ways in sync(): external dict changes (gain/lose/
## craft/trade/deposit) are applied to the partitions as surplus /
## deficit, then the dicts and id arrays are written back from the
## partitions. The cursor stack is excluded from the inventory dict
## while held (totals_with_cursor() covers saving). No operation
## creates or destroys items; selftest() asserts conservation of
## per-item totals across every transfer.

const STACK_MAX := 64
const INV_MIN := 27
const CHEST_MIN := 27
const CONTAINERS := ["inv", "hotbar", "chest", "craft"]

# Slot partitions: name -> Array of Vector2i(item_id, count); (0,0) empty.
var containers: Dictionary = {"inv": [], "hotbar": [], "chest": [], "craft": []}
var cursor := Vector2i.ZERO # held stack, (0,0) = empty hand
var chest_open := false
var panel_open := false

var _initialized := false
var _synced_inv: Dictionary = {} # last written inventory totals
var _synced_chest: Dictionary = {}
var _chest_key := "" # "" = no chest open; else str(cell)
var _chest_ref: Dictionary = {} # last chest dict seen (for fold-back)
var _last_hotbar_ids: Array = []
var _last_craft_ids: Array = []

# UI wiring (set by main.gd).
var on_change: Callable # called after any slot mutation: refresh panel
var icon_fn: Callable # (item_id) -> Texture2D for the cursor stack
var cursor_view: Control # CursorView, created via make_cursor_view()
var controller_mode := false
var hovered: Array = [] # [container, index] under the mouse, or []
var focused: Array = [] # [container, index] with controller/key focus
var _registry: Dictionary = {} # "name:index" -> Button
var _registry_order: Array = [] # registry keys in wire order
var _drag: Dictionary = {} # active drag-paint {button, slots, visited}
var _shift_sweep: Dictionary = {} # active shift-drag {visited}
var _last_press: Dictionary = {} # for touch long-press conversion
var _touch: Dictionary = {} # active touch {pos, slot, start, dragged...}
var _last_a_msec := 0
var _last_a_slot: Array = []


# ---------------------------------------------------------------------------
# Slot primitives
# ---------------------------------------------------------------------------

func _ensure_sizes() -> void:
	_resize("hotbar", 9)
	_resize("craft", 9)
	if (containers["inv"] as Array).size() < INV_MIN:
		_resize("inv", INV_MIN)
	if chest_open and (containers["chest"] as Array).size() < CHEST_MIN:
		_resize("chest", CHEST_MIN)


func _resize(name: String, size: int) -> void:
	var slots: Array = containers[name]
	while slots.size() < size:
		slots.append(Vector2i.ZERO)
	containers[name] = slots


func _grow(name: String) -> void:
	# inv/chest grow by a row of 9 so nothing is ever refused a home.
	_resize(name, (containers[name] as Array).size() + 9)


func slot_at(name: String, idx: int) -> Vector2i:
	var slots: Array = containers.get(name, [])
	if idx < 0 or idx >= slots.size():
		return Vector2i.ZERO
	return slots[idx]


func _set_slot(name: String, idx: int, stack: Vector2i) -> void:
	if stack.y <= 0:
		stack = Vector2i.ZERO
	(containers[name] as Array)[idx] = stack


static func canonical_item(item: int) -> int:
	# Legacy seeds/produce/hoe/raw-gold/starglass ids sat inside the
	# variant/dyed block ranges and displayed as concrete/carpet/etc.
	# Item-form variant/dyed blocks are 1000+id, so raw ids in any
	# item container are unambiguous legacy items. Canonicalize at
	# every ingress (chest/cursor/craft included, not just inventory)
	# so a corrupted stack can never re-enter as "concrete".
	if item >= 210 and item <= 220:
		return 400 + (item - 210)
	if item >= 230 and item <= 240:
		return 420 + (item - 230)
	match item:
		200: return 350
		110: return 351
		111: return 352
	if item >= 112 and item <= 254:
		return 1000 + item # raw variant/dyed block -> item form
	return item


func canonicalize_all(inv: Dictionary, hotbar_ids: Array,
		craft_ids: Array, chest: Dictionary) -> int:
	var moved := 0
	for dict in [inv, chest]:
		var rebuilt: Dictionary = {}
		for item in dict:
			var mapped := canonical_item(int(item))
			if mapped != int(item):
				moved += int(dict[item])
			rebuilt[mapped] = int(rebuilt.get(mapped, 0)) + int(dict[item])
		dict.clear()
		for item in rebuilt:
			dict[item] = rebuilt[item]
	for ids in [hotbar_ids, craft_ids]:
		for i in ids.size():
			var mapped2 := canonical_item(int(ids[i]))
			if mapped2 != int(ids[i]):
				moved += 1
			ids[i] = mapped2
	for name in CONTAINERS:
		var slots: Array = containers[name]
		for i in slots.size():
			var s: Vector2i = slots[i]
			if s.x != 0:
				var mapped3 := canonical_item(s.x)
				if mapped3 != s.x:
					moved += s.y
					slots[i] = Vector2i(mapped3, s.y)
	if cursor.x != 0:
		var mapped4 := canonical_item(cursor.x)
		if mapped4 != cursor.x:
			moved += cursor.y
			cursor = Vector2i(mapped4, cursor.y)
	# Synced baselines must canonicalize too, or the diff would
	# resurrect the legacy id as a deficit/surplus pair.
	for dict2 in [_synced_inv, _synced_chest]:
		var rebuilt2: Dictionary = {}
		for item2 in dict2:
			var mapped5 := canonical_item(int(item2))
			rebuilt2[mapped5] = int(rebuilt2.get(mapped5, 0)) + int(dict2[item2])
		dict2.clear()
		for item3 in rebuilt2:
			dict2[item3] = rebuilt2[item3]
	for ids2 in [_last_hotbar_ids, _last_craft_ids]:
		for i2 in ids2.size():
			ids2[i2] = canonical_item(int(ids2[i2]))
	return moved


func totals(names: Array, include_cursor: bool = false) -> Dictionary:
	var out: Dictionary = {}
	for name in names:
		for stack in containers[name]:
			if stack.x != 0 and stack.y > 0:
				out[stack.x] = int(out.get(stack.x, 0)) + stack.y
	if include_cursor and cursor.x != 0 and cursor.y > 0:
		out[cursor.x] = int(out.get(cursor.x, 0)) + cursor.y
	return out


func _add_to(name: String, item: int, count: int, grow: bool = false) -> int:
	# Merge into same-item stacks, then empty slots. Returns leftover.
	var slots: Array = containers[name]
	for pass_i in 2:
		for i in slots.size():
			if count <= 0:
				return 0
			var s: Vector2i = slots[i]
			if pass_i == 0 and s.x == item and s.y < STACK_MAX:
				var move := mini(STACK_MAX - s.y, count)
				_set_slot(name, i, Vector2i(item, s.y + move))
				count -= move
			elif pass_i == 1 and s.x == 0:
				var move2 := mini(STACK_MAX, count)
				_set_slot(name, i, Vector2i(item, move2))
				count -= move2
	if count > 0 and grow and name in ["inv", "chest"]:
		_grow(name)
		return _add_to(name, item, count, true)
	return count


func _remove_from(names: Array, item: int, count: int) -> int:
	# Remove up to count of item across containers in order. Leftover.
	for name in names:
		var slots: Array = containers[name]
		for i in slots.size():
			if count <= 0:
				return 0
			var s: Vector2i = slots[i]
			if s.x == item and s.y > 0:
				var take := mini(s.y, count)
				_set_slot(name, i, Vector2i(item, s.y - take))
				count -= take
	return count


# ---------------------------------------------------------------------------
# Minecraft transfers. Each returns true if anything changed.
# ---------------------------------------------------------------------------

func left_click(name: String, idx: int) -> bool:
	var s := slot_at(name, idx)
	if cursor.x == 0:
		if s.x == 0:
			return false
		cursor = s
		_set_slot(name, idx, Vector2i.ZERO)
		return true
	if s.x == 0:
		_set_slot(name, idx, cursor)
		cursor = Vector2i.ZERO
		return true
	if s.x == cursor.x:
		var move := mini(STACK_MAX - s.y, cursor.y)
		if move <= 0:
			return false
		_set_slot(name, idx, Vector2i(s.x, s.y + move))
		cursor = Vector2i(cursor.x, cursor.y - move) if cursor.y > move else Vector2i.ZERO
		return true
	_set_slot(name, idx, cursor) # swap different items
	cursor = s
	return true


func right_click(name: String, idx: int) -> bool:
	var s := slot_at(name, idx)
	if cursor.x == 0:
		if s.x == 0:
			return false
		var take := (s.y + 1) / 2 # pick up half, rounded up
		cursor = Vector2i(s.x, take)
		_set_slot(name, idx, Vector2i(s.x, s.y - take))
		return true
	if s.x == 0 or (s.x == cursor.x and s.y < STACK_MAX):
		_set_slot(name, idx, Vector2i(cursor.x, s.y + 1)) # place single
		cursor = Vector2i(cursor.x, cursor.y - 1) if cursor.y > 1 else Vector2i.ZERO
		return true
	if s.x == cursor.x:
		return false # full stack of the same item
	_set_slot(name, idx, cursor) # right-click swap, like Minecraft
	cursor = s
	return true


func quick_move_targets(name: String) -> Array:
	match name:
		"chest":
			return ["inv", "hotbar"]
		"craft":
			return ["inv", "hotbar"]
		"inv":
			return ["chest"] if chest_open else ["hotbar"]
		"hotbar":
			return ["chest"] if chest_open else ["inv"]
	return []


func quick_move(name: String, idx: int) -> bool:
	var s := slot_at(name, idx)
	if s.x == 0:
		return false
	var remaining := s.y
	for target in quick_move_targets(name):
		if remaining <= 0:
			break
		remaining = _add_to(target, s.x, remaining)
	_set_slot(name, idx, Vector2i(s.x, remaining))
	return remaining < s.y


func _drag_eligible(slots: Array) -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	for entry in slots:
		var key := "%s:%d" % [entry[0], entry[1]]
		if seen.has(key):
			continue
		seen[key] = true
		var s := slot_at(entry[0], entry[1])
		if s.x == 0 or (s.x == cursor.x and s.y < STACK_MAX):
			out.append(entry)
	return out


func drag_preview_remaining(button: int, slots: Array) -> int:
	# Cursor count left if the drag were released now (for the label).
	if cursor.x == 0:
		return 0
	var eligible := _drag_eligible(slots)
	if eligible.is_empty():
		return cursor.y
	var left := cursor.y
	if button == MOUSE_BUTTON_RIGHT:
		for entry in eligible:
			if left <= 0:
				break
			left -= 1
	else:
		var per := maxi(1, cursor.y / eligible.size())
		for entry in eligible:
			if left <= 0:
				break
			var s := slot_at(entry[0], entry[1])
			left -= mini(per, mini(STACK_MAX - s.y, left))
	return left


func drag_distribute(button: int, slots: Array) -> bool:
	if cursor.x == 0:
		return false
	var eligible := _drag_eligible(slots)
	if eligible.is_empty():
		return false
	var item := cursor.x
	var left := cursor.y
	if button == MOUSE_BUTTON_RIGHT:
		for entry in eligible: # one into each slot
			if left <= 0:
				break
			var s := slot_at(entry[0], entry[1])
			_set_slot(entry[0], entry[1], Vector2i(item, s.y + 1))
			left -= 1
	else:
		var per := maxi(1, cursor.y / eligible.size()) # even split
		for entry in eligible:
			if left <= 0:
				break
			var s2 := slot_at(entry[0], entry[1])
			var move := mini(per, mini(STACK_MAX - s2.y, left))
			if move > 0:
				_set_slot(entry[0], entry[1], Vector2i(item, s2.y + move))
				left -= move
	cursor = Vector2i(item, left) if left > 0 else Vector2i.ZERO
	return true


func gather(name: String, idx: int) -> bool:
	# Double-click: collect the same item from every container into
	# the cursor, up to a full stack. Partial stacks first.
	var changed := false
	if cursor.x == 0:
		var s := slot_at(name, idx)
		if s.x == 0:
			return false
		cursor = s
		_set_slot(name, idx, Vector2i.ZERO)
		changed = true
	if cursor.y >= STACK_MAX:
		return changed
	for pass_i in 2:
		for cname in CONTAINERS:
			var slots: Array = containers[cname]
			for i in slots.size():
				if cursor.y >= STACK_MAX:
					return true
				var s2: Vector2i = slots[i]
				if s2.x != cursor.x or s2.y <= 0:
					continue
				if pass_i == 0 and s2.y >= STACK_MAX:
					continue
				var take := mini(STACK_MAX - cursor.y, s2.y)
				_set_slot(cname, i, Vector2i(s2.x, s2.y - take))
				cursor = Vector2i(cursor.x, cursor.y + take)
				changed = true
	return changed


func number_swap(name: String, idx: int, hotbar_idx: int) -> bool:
	if hotbar_idx < 0 or hotbar_idx >= 9:
		return false
	if name == "hotbar" and idx == hotbar_idx:
		return false
	var a := slot_at(name, idx)
	var b := slot_at("hotbar", hotbar_idx)
	if a == b:
		return false
	_set_slot(name, idx, b)
	_set_slot("hotbar", hotbar_idx, a)
	return true



func sort_slots(name: String, mode: int = 0, names: Dictionary = {}) -> void:
	# QoL sort: merge stacks of each item (cap 64), order by type id /
	# name / count, empties last. Conservation by construction.
	var by_item := totals([name])
	var items: Array = by_item.keys()
	items.sort_custom(func(a: int, b: int) -> bool:
		if mode == 1:
			return str(names.get(a, a)) < str(names.get(b, b))
		if mode == 2:
			return int(by_item[a]) > int(by_item[b])
		return a < b)
	var slots: Array = containers[name]
	for i in slots.size():
		slots[i] = Vector2i.ZERO
	for item in items:
		_add_to(name, int(item), int(by_item[item]), name in ["inv", "chest"])


# ---------------------------------------------------------------------------
# Reconciliation with main.gd's dict/array model.
# sync() is called on every panel refresh: external changes to the
# inventory dict (gain/lose/craft/trade) and to the hotbar/craft id
# arrays (pick-block, focus cycle, scripted grid) are folded into the
# partitions, then dicts/ids are written back from the partitions.
# chest_key is "" when no chest is open, else a stable chest identity
# (str(cell)); chest is that chest's dict (ignored when key is "").
# prefer_hotbar_deficit: on panel open after gameplay, consumption
# came from the held hotbar stack, so deficits drain hotbar first.
# ---------------------------------------------------------------------------

func sync(inv: Dictionary, hotbar_ids: Array, craft_ids: Array,
		chest: Dictionary, chest_key: String,
		prefer_hotbar_deficit: bool = false) -> void:
	canonicalize_all(inv, hotbar_ids, craft_ids, chest)
	_ensure_sizes()
	if not _initialized:
		_build(inv, hotbar_ids, craft_ids)
		_initialized = true
		_synced_inv = totals(["inv", "hotbar", "craft"])
	else:
		_apply_dict_diff(inv, _synced_inv, hotbar_ids, prefer_hotbar_deficit)
		_honor_external_hotbar(hotbar_ids)
		_honor_external_craft(craft_ids)
	# Chest partition lifecycle: fold the old chest back into its dict
	# when the open chest changes/closes, build the new one.
	if chest_key != _chest_key:
		if _chest_key != "" and not _chest_ref.is_empty():
			_write_dict(_chest_ref, totals(["chest"]))
		containers["chest"] = []
		chest_open = chest_key != ""
		_chest_key = chest_key
		_chest_ref = chest if chest_open else {}
		if chest_open:
			_ensure_sizes()
			for item in chest:
				_add_to("chest", int(item), int(chest[item]), true)
			_synced_chest = totals(["chest"])
	elif chest_open:
		_chest_ref = chest
		_apply_chest_diff(chest)
	_writeback(inv, hotbar_ids, craft_ids, chest)


func _build(inv: Dictionary, hotbar_ids: Array, craft_ids: Array) -> void:
	var remaining: Dictionary = inv.duplicate()
	var claimed: Dictionary = {}
	for i in mini(9, hotbar_ids.size()):
		var id := int(hotbar_ids[i])
		if id != 0 and not claimed.has(id) and int(remaining.get(id, 0)) > 0:
			claimed[id] = true
			var take := mini(STACK_MAX, int(remaining[id]))
			_set_slot("hotbar", i, Vector2i(id, take))
			remaining[id] = int(remaining[id]) - take
	for i in mini(9, craft_ids.size()):
		var cid := int(craft_ids[i])
		if cid != 0 and int(remaining.get(cid, 0)) > 0:
			_set_slot("craft", i, Vector2i(cid, 1))
			remaining[cid] = int(remaining[cid]) - 1
	for item in remaining:
		if int(remaining[item]) > 0:
			_add_to("inv", int(item), int(remaining[item]), true)


func _apply_dict_diff(inv: Dictionary, synced: Dictionary,
		hotbar_ids: Array, prefer_hotbar_deficit: bool) -> void:
	var items: Dictionary = {}
	for item in inv:
		items[item] = true
	for item in synced:
		items[item] = true
	for item in items:
		var delta := int(inv.get(item, 0)) - int(synced.get(item, 0))
		if delta > 0:
			_add_surplus(int(item), delta, hotbar_ids)
		elif delta < 0:
			var order := ["hotbar", "inv", "craft"] if prefer_hotbar_deficit \
				else ["inv", "hotbar", "craft"]
			var leftover := _remove_from(order, int(item), -delta)
			if leftover > 0 and cursor.x == int(item):
				# Consumption ate into the held stack (only possible
				# via scripted lose_item while holding): stay truthful
				# to the dict rather than duplicating.
				cursor = Vector2i(cursor.x, cursor.y - leftover) \
					if cursor.y > leftover else Vector2i.ZERO


func _add_surplus(item: int, count: int, hotbar_ids: Array) -> void:
	# A freshly gained item that main.gd auto-assigned to an empty
	# hotbar slot lands in that slot; everything else stacks in inv.
	for i in mini(9, hotbar_ids.size()):
		if count <= 0:
			return
		if int(hotbar_ids[i]) == item and slot_at("hotbar", i).x == 0:
			var move := mini(STACK_MAX, count)
			_set_slot("hotbar", i, Vector2i(item, move))
			count -= move
	if count > 0:
		_add_to("inv", item, count, true)


func _honor_external_hotbar(hotbar_ids: Array) -> void:
	for i in mini(9, hotbar_ids.size()):
		var want := int(hotbar_ids[i])
		if i < _last_hotbar_ids.size() and want == int(_last_hotbar_ids[i]):
			continue # our own writeback, partition is truth
		var s := slot_at("hotbar", i)
		if want == s.x:
			continue
		_set_slot("hotbar", i, Vector2i.ZERO)
		if s.x != 0:
			_add_to("inv", s.x, s.y, true) # displaced stack goes home
		if want != 0:
			# Pull the requested item's stack out of inv/craft. If it
			# is not owned, the slot clears (Minecraft pick-block).
			var pulled := _pull("inv", want, STACK_MAX)
			if pulled < STACK_MAX:
				pulled += _pull("craft", want, STACK_MAX - pulled)
			if pulled > 0:
				_set_slot("hotbar", i, Vector2i(want, pulled))


func _honor_external_craft(craft_ids: Array) -> void:
	for i in mini(9, craft_ids.size()):
		var want := int(craft_ids[i])
		if i < _last_craft_ids.size() and want == int(_last_craft_ids[i]):
			continue
		var s := slot_at("craft", i)
		if want == s.x:
			continue
		_set_slot("craft", i, Vector2i.ZERO)
		if s.x != 0:
			_add_to("inv", s.x, s.y, true)
		if want != 0 and _pull("inv", want, 1) > 0:
			_set_slot("craft", i, Vector2i(want, 1))


func _pull(name: String, item: int, count: int) -> int:
	var slots: Array = containers[name]
	var pulled := 0
	for i in slots.size():
		if pulled >= count:
			break
		var s: Vector2i = slots[i]
		if s.x == item and s.y > 0:
			var take := mini(count - pulled, s.y)
			_set_slot(name, i, Vector2i(item, s.y - take))
			pulled += take
	return pulled


func _apply_chest_diff(chest: Dictionary) -> void:
	var items: Dictionary = {}
	for item in chest:
		items[item] = true
	for item in _synced_chest:
		items[item] = true
	for item in items:
		var delta := int(chest.get(item, 0)) - int(_synced_chest.get(item, 0))
		if delta > 0:
			_add_to("chest", int(item), delta, true)
		elif delta < 0:
			_remove_from(["chest"], int(item), -delta)


func _write_dict(dict: Dictionary, new_totals: Dictionary) -> void:
	dict.clear()
	for item in new_totals:
		if int(new_totals[item]) > 0:
			dict[item] = int(new_totals[item])


func _writeback(inv: Dictionary, hotbar_ids: Array, craft_ids: Array,
		chest: Dictionary) -> void:
	_write_dict(inv, totals(["inv", "hotbar", "craft"]))
	while hotbar_ids.size() < 9:
		hotbar_ids.append(0)
	for i in 9:
		hotbar_ids[i] = slot_at("hotbar", i).x
	while craft_ids.size() < 9:
		craft_ids.append(0)
	for i in 9:
		craft_ids[i] = slot_at("craft", i).x
	if chest_open:
		_write_dict(chest, totals(["chest"]))
		_synced_chest = chest.duplicate()
	_synced_inv = inv.duplicate()
	_last_hotbar_ids = hotbar_ids.duplicate()
	_last_craft_ids = craft_ids.duplicate()


func close_panel(inv: Dictionary, hotbar_ids: Array, craft_ids: Array,
		chest: Dictionary, chest_key: String) -> void:
	# Panel closing: sync, return the cursor stack to the inventory
	# (Minecraft drops it; returning it cannot lose items), fold the
	# chest partition back into its dict.
	if _initialized:
		sync(inv, hotbar_ids, craft_ids, chest, chest_key)
		if cursor.x != 0:
			_add_to("inv", cursor.x, cursor.y, true)
			cursor = Vector2i.ZERO
		if chest_open:
			_write_dict(chest, totals(["chest"]))
			containers["chest"] = []
			chest_open = false
			_chest_key = ""
			_chest_ref = {}
		_writeback(inv, hotbar_ids, craft_ids, chest)
	panel_open = false
	_drag.clear()
	_shift_sweep.clear()
	_touch.clear()
	update_cursor_view()


func totals_with_cursor(inv: Dictionary) -> Dictionary:
	# For saving while a stack is held: the dict excludes the cursor.
	var out: Dictionary = inv.duplicate()
	if cursor.x != 0 and cursor.y > 0:
		out[cursor.x] = int(out.get(cursor.x, 0)) + cursor.y
	return out


func before_grid_craft(inv: Dictionary, hotbar_ids: Array,
		craft_ids: Array) -> void:
	if _initialized:
		sync(inv, hotbar_ids, craft_ids, _chest_ref, _chest_key)


func after_grid_craft(inv: Dictionary, hotbar_ids: Array,
		craft_ids: Array) -> void:
	# craft_grid_result already did lose(ingredients)+gain(result) on
	# the dict. Consume one from each craft slot, then re-baseline so
	# the following sync only folds in the crafted result.
	if not _initialized:
		return
	for i in 9:
		var s := slot_at("craft", i)
		if s.x != 0:
			_set_slot("craft", i, Vector2i(s.x, s.y - 1))
	_synced_inv = totals(["inv", "hotbar", "craft"])
	sync(inv, hotbar_ids, craft_ids, _chest_ref, _chest_key)


# ---------------------------------------------------------------------------
# UI: cursor-held stack view + slot input wiring. main.gd creates the
# view once, calls begin_registry() + wire_slot() per slot button on
# each panel refresh, and sets on_change/icon_fn/panel_open.
# ---------------------------------------------------------------------------

class CursorView:
	extends Control
	var owner_mouse: RefCounted
	var icon: Texture2D
	var count := 0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		top_level = true
		z_index = 200
		custom_minimum_size = Vector2(48, 48)
		size = Vector2(48, 48)

	func _process(_delta: float) -> void:
		if owner_mouse:
			owner_mouse._cursor_view_process(self)

	func _input(event: InputEvent) -> void:
		if owner_mouse:
			owner_mouse._global_input(event, self)

	func _draw() -> void:
		if icon:
			draw_texture_rect(icon, Rect2(Vector2.ZERO, Vector2(44, 44)), false)
		if count > 1:
			var font := get_theme_default_font()
			var text := str(count)
			var pos := Vector2(46, 46) - Vector2(
				font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x, 0)
			draw_string(font, pos + Vector2(1, 1), text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.BLACK)
			draw_string(font, pos, text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)


func make_cursor_view() -> Control:
	cursor_view = CursorView.new()
	cursor_view.owner_mouse = self
	cursor_view.visible = false
	return cursor_view


func update_cursor_view() -> void:
	if cursor_view == null:
		return
	cursor_view.visible = panel_open and cursor.x != 0
	if cursor_view.visible:
		cursor_view.icon = icon_fn.call(cursor.x) if icon_fn.is_valid() else null
		cursor_view.count = drag_preview_remaining(
			int(_drag.get("button", MOUSE_BUTTON_LEFT)),
			_drag.get("slots", [])) if not _drag.is_empty() else cursor.y
		cursor_view.queue_redraw()


func _cursor_view_process(view: Control) -> void:
	_tick_touch_long_press()
	if not view.visible:
		return
	var pos := view.get_viewport().get_mouse_position()
	if controller_mode and not focused.is_empty():
		var btn: Button = _registry.get("%s:%d" % [focused[0], focused[1]])
		if btn and is_instance_valid(btn):
			pos = btn.get_global_rect().get_center()
	elif not _touch.is_empty():
		pos = _touch["pos"]
	view.position = pos - Vector2(22, 22)


func begin_registry() -> void:
	_registry.clear()
	_registry_order.clear()


func wire_slot(btn: Button, name: String, idx: int) -> void:
	var key := "%s:%d" % [name, idx]
	_registry[key] = btn
	_registry_order.append(key)
	btn.gui_input.connect(func(event: InputEvent) -> void:
		_slot_gui_input(btn, name, idx, event))
	btn.mouse_entered.connect(func() -> void:
		hovered = [name, idx]
		_slot_entered(name, idx))
	btn.mouse_exited.connect(func() -> void:
		if hovered == [name, idx]:
			hovered = [])
	btn.focus_entered.connect(func() -> void:
		focused = [name, idx])


func restore_focus() -> void:
	if not controller_mode or focused.is_empty():
		return
	var btn: Button = _registry.get("%s:%d" % [focused[0], focused[1]])
	if btn and is_instance_valid(btn) and not btn.disabled:
		btn.grab_focus()


func _changed() -> void:
	update_cursor_view()
	if on_change.is_valid():
		on_change.call()


func _slot_entered(name: String, idx: int) -> void:
	if not _drag.is_empty():
		var slots: Array = _drag["slots"]
		if [name, idx] not in slots:
			slots.append([name, idx])
			_drag["slots"] = slots
			update_cursor_view() # preview remaining count
	elif not _shift_sweep.is_empty():
		var key := "%s:%d" % [name, idx]
		if not (_shift_sweep["visited"] as Dictionary).has(key):
			(_shift_sweep["visited"] as Dictionary)[key] = true
			if quick_move(name, idx):
				_changed()


func _slot_gui_input(btn: Button, name: String, idx: int,
		event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index not in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			return
		btn.accept_event() # slot logic owns the click, not Button.pressed
		controller_mode = false
		if not mb.pressed:
			return # release handled globally (drag may end off-slot)
		_last_press = {"slot": [name, idx], "button": mb.button_index,
			"cursor_before": cursor, "msec": Time.get_ticks_msec()}
		if mb.shift_pressed:
			_shift_sweep = {"visited": {"%s:%d" % [name, idx]: true}}
			if quick_move(name, idx):
				_changed()
		elif mb.double_click and mb.button_index == MOUSE_BUTTON_LEFT:
			_drag.clear()
			if gather(name, idx):
				_changed()
		elif cursor.x != 0:
			# Held stack: defer to release so a drag can distribute;
			# a plain click (one slot) applies on release.
			_drag = {"button": mb.button_index, "slots": [[name, idx]]}
			update_cursor_view()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if left_click(name, idx):
				_changed()
		else:
			if right_click(name, idx):
				_changed()
	elif event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo and key.keycode in \
				[KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			btn.accept_event()
			focused = [name, idx]
			if left_click(name, idx):
				_changed()


func _global_input(event: InputEvent, view: Control) -> void:
	if event is InputEventMouseMotion:
		controller_mode = false
		return
	if event is InputEventScreenTouch:
		_touch_event(event as InputEventScreenTouch)
		return
	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if not _touch.is_empty():
			_touch["pos"] = drag.position
			if drag.position.distance_to(_touch["start_pos"]) > 24.0:
				_touch["dragged"] = true
			var at := _slot_at_point(drag.position)
			if not at.is_empty():
				_touch["end_slot"] = at
		return
	if not panel_open:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			if not _shift_sweep.is_empty():
				_shift_sweep.clear()
			if not _drag.is_empty() and \
					mb.button_index == int(_drag["button"]):
				var slots: Array = _drag["slots"]
				var button := int(_drag["button"])
				_drag.clear()
				var changed := false
				if slots.size() <= 1:
					changed = left_click(slots[0][0], slots[0][1]) \
						if button == MOUSE_BUTTON_LEFT \
						else right_click(slots[0][0], slots[0][1])
				else:
					changed = drag_distribute(button, slots)
				view.get_viewport().set_input_as_handled()
				if changed:
					_changed()
				else:
					update_cursor_view()
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		var focus_owner := view.get_viewport().gui_get_focus_owner()
		if focus_owner is LineEdit or focus_owner is TextEdit:
			return # typing in chat/search: digits are text, not swaps
		if key.pressed and not key.echo and key.keycode >= KEY_1 \
				and key.keycode <= KEY_9 and not hovered.is_empty():
			# Number key while hovering: swap with that hotbar slot.
			view.get_viewport().set_input_as_handled()
			if number_swap(hovered[0], hovered[1], key.keycode - KEY_1):
				_changed()
		return
	if event is InputEventJoypadButton:
		var joy := event as InputEventJoypadButton
		if not joy.pressed:
			return
		controller_mode = true
		match joy.button_index:
			JOY_BUTTON_A:
				if not focused.is_empty() and _focus_is_slot(view):
					view.get_viewport().set_input_as_handled()
					var now := Time.get_ticks_msec()
					var changed := false
					if focused == _last_a_slot and now - _last_a_msec < 350:
						changed = gather(focused[0], focused[1])
						_last_a_slot = []
					else:
						changed = left_click(focused[0], focused[1])
						_last_a_slot = focused.duplicate()
						_last_a_msec = now
					if changed:
						_changed()
			JOY_BUTTON_X: # half / single; never toggles the panel shut
				view.get_viewport().set_input_as_handled()
				if not focused.is_empty() and _focus_is_slot(view) \
						and right_click(focused[0], focused[1]):
					_changed()
			JOY_BUTTON_Y: # quick-move; never sorts under the panel
				view.get_viewport().set_input_as_handled()
				if not focused.is_empty() and _focus_is_slot(view) \
						and quick_move(focused[0], focused[1]):
					_changed()
			JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER:
				view.get_viewport().set_input_as_handled()
				_cycle_focus(1 if joy.button_index == \
					JOY_BUTTON_RIGHT_SHOULDER else -1)


func _focus_is_slot(view: Control) -> bool:
	var owner := view.get_viewport().gui_get_focus_owner()
	if owner == null:
		return false
	for key in _registry:
		if _registry[key] == owner:
			return true
	return false


func _cycle_focus(step: int) -> void:
	if _registry_order.is_empty():
		return
	var at := -1
	if not focused.is_empty():
		at = _registry_order.find("%s:%d" % [focused[0], focused[1]])
	for probe in _registry_order.size():
		at = (at + step + _registry_order.size()) % _registry_order.size() \
			if at >= 0 else (0 if step > 0 else _registry_order.size() - 1)
		var btn: Button = _registry.get(_registry_order[at])
		if btn and is_instance_valid(btn) and not btn.disabled \
				and btn.is_visible_in_tree():
			var parts := str(_registry_order[at]).split(":")
			focused = [parts[0], int(parts[1])]
			btn.grab_focus()
			return


func _slot_at_point(pos: Vector2) -> Array:
	for key in _registry_order:
		var btn: Button = _registry.get(key)
		if btn and is_instance_valid(btn) and btn.is_visible_in_tree() \
				and btn.get_global_rect().has_point(pos):
			var parts := str(key).split(":")
			return [parts[0], int(parts[1])]
	return []


# Touch: tap arrives as an emulated left-click (Godot default), drag
# with a held stack distributes via the mouse drag path. Tracked here:
# long-press = right-click, drag-from-stack = drop on release slot.
func _touch_event(touch: InputEventScreenTouch) -> void:
	if not panel_open:
		return
	if touch.pressed:
		_touch = {"pos": touch.position, "start_pos": touch.position,
			"slot": _slot_at_point(touch.position),
			"end_slot": _slot_at_point(touch.position),
			"start_msec": Time.get_ticks_msec(), "dragged": false,
			"long_pressed": false, "cursor_before": cursor}
	else:
		if not _touch.is_empty() and bool(_touch["dragged"]) \
				and not bool(_touch["long_pressed"]):
			var start_slot: Array = _touch["slot"]
			var end_slot: Array = _touch["end_slot"]
			# Picked a stack up at touch-down and dragged it elsewhere:
			# place/swap on the release slot.
			if (_touch["cursor_before"] as Vector2i).x == 0 \
					and cursor.x != 0 and not end_slot.is_empty() \
					and end_slot != start_slot:
				if left_click(end_slot[0], end_slot[1]):
					_changed()
		_touch.clear()


func _tick_touch_long_press() -> void:
	if _touch.is_empty() or bool(_touch["dragged"]) \
			or bool(_touch["long_pressed"]):
		return
	if Time.get_ticks_msec() - int(_touch["start_msec"]) < 400:
		return
	var slot: Array = _touch["slot"]
	if slot.is_empty():
		return
	_touch["long_pressed"] = true
	if not _drag.is_empty():
		# Held stack, press deferred: long-press = place single/swap.
		_drag.clear()
		if right_click(slot[0], slot[1]):
			_changed()
	elif (_touch["cursor_before"] as Vector2i).x == 0 and cursor.x != 0 \
			and _last_press.get("slot", []) == slot:
		# Emulated tap already picked the whole stack up; convert to
		# a half pickup by returning the excess to the slot.
		var keep := (cursor.y + 1) / 2
		var back := cursor.y - keep
		if back > 0:
			var s := slot_at(slot[0], slot[1])
			_set_slot(slot[0], slot[1],
				Vector2i(cursor.x, s.y + back) if s.x == cursor.x \
				else Vector2i(cursor.x, back))
			cursor = Vector2i(cursor.x, keep)
			_changed()


# ---------------------------------------------------------------------------
# Headless selftest: every transfer, conservation asserted after each.
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	var m: RefCounted = (load("res://scripts/inventory_mouse.gd") as GDScript).new()
	m._ensure_sizes()
	m.chest_open = true
	m._ensure_sizes()
	# Seed: inv dirt 40, stone 10, dirt 30 (second stack); hotbar
	# planks 5; chest dirt 20, ember 3; craft log 1 + log 1.
	m._set_slot("inv", 0, Vector2i(2, 40))
	m._set_slot("inv", 1, Vector2i(3, 10))
	m._set_slot("inv", 2, Vector2i(2, 30))
	m._set_slot("hotbar", 0, Vector2i(7, 5))
	m._set_slot("chest", 0, Vector2i(2, 20))
	m._set_slot("chest", 1, Vector2i(8, 3))
	m._set_slot("craft", 0, Vector2i(4, 1))
	m._set_slot("craft", 3, Vector2i(4, 1))
	var expected: Array = [m.totals(
		["inv", "hotbar", "chest", "craft"], true)]
	var check := func(label: String) -> void:
		var now: Dictionary = m.totals(
			["inv", "hotbar", "chest", "craft"], true)
		if now != expected[0]:
			failures.append("inventory_mouse conservation after %s: %s != %s"
				% [label, str(now), str(expected[0])])
	var expect := func(label: String, cond: bool) -> void:
		if not cond:
			failures.append("inventory_mouse %s" % label)
		check.call(label)

	# Left-click pickup / place / merge-to-cap / swap.
	expect.call("pickup", m.left_click("inv", 0) and m.cursor == Vector2i(2, 40)
		and m.slot_at("inv", 0) == Vector2i.ZERO)
	expect.call("place", m.left_click("inv", 5)
		and m.slot_at("inv", 5) == Vector2i(2, 40) and m.cursor.x == 0)
	m.left_click("inv", 2) # cursor dirt 30
	expect.call("merge cap", m.left_click("inv", 5)
		and m.slot_at("inv", 5) == Vector2i(2, 64)
		and m.cursor == Vector2i(2, 6))
	expect.call("swap", m.left_click("inv", 1)
		and m.slot_at("inv", 1) == Vector2i(2, 6)
		and m.cursor == Vector2i(3, 10))
	m.left_click("inv", 6) # park stone 10
	# Right-click half (ceil) / single place / swap.
	expect.call("half", m.right_click("inv", 5) and m.cursor == Vector2i(2, 32)
		and m.slot_at("inv", 5) == Vector2i(2, 32))
	expect.call("single", m.right_click("inv", 7)
		and m.slot_at("inv", 7) == Vector2i(2, 1)
		and m.cursor == Vector2i(2, 31))
	expect.call("right swap", m.right_click("hotbar", 0)
		and m.slot_at("hotbar", 0) == Vector2i(2, 31)
		and m.cursor == Vector2i(7, 5))
	m.left_click("inv", 8) # park planks 5
	# Quick-move: chest -> inv (merge first), inv -> chest (open),
	# craft -> inv, hotbar -> chest (open).
	expect.call("quick chest->inv", m.quick_move("chest", 1)
		and m.slot_at("chest", 1).x == 0
		and m.totals(["inv"]).get(8, 0) == 3)
	expect.call("quick inv->chest", m.quick_move("inv", 6)
		and m.slot_at("inv", 6).x == 0
		and m.totals(["chest"]).get(3, 0) == 10)
	expect.call("quick craft->inv", m.quick_move("craft", 0)
		and m.slot_at("craft", 0).x == 0
		and m.totals(["inv"]).get(4, 0) == 1)
	m.chest_open = false
	expect.call("quick inv->hotbar", m.quick_move("inv", 8)
		and m.slot_at("hotbar", 1) == Vector2i(7, 5))
	expect.call("quick hotbar->inv", m.quick_move("hotbar", 1)
		and m.slot_at("hotbar", 1).x == 0
		and m.totals(["inv"]).get(7, 0) == 5)
	m.chest_open = true
	# Drag distribute left (even + remainder) and right (single each),
	# ineligible slots (different item) excluded.
	m.left_click("hotbar", 0) # cursor dirt 31
	expect.call("drag left", m.drag_distribute(MOUSE_BUTTON_LEFT,
		[["inv", 10], ["inv", 11], ["inv", 12], ["inv", 2]])
		and m.slot_at("inv", 10) == Vector2i(2, 10)
		and m.slot_at("inv", 11) == Vector2i(2, 10)
		and m.slot_at("inv", 12) == Vector2i(2, 10)
		and m.cursor == Vector2i(2, 1))
	m.left_click("inv", 11) # merge remainder in, then pick the stack up
	m.left_click("inv", 11) # cursor dirt 11
	expect.call("drag right", m.drag_distribute(MOUSE_BUTTON_RIGHT,
		[["chest", 5], ["chest", 6], ["chest", 7]])
		and m.slot_at("chest", 5) == Vector2i(2, 1)
		and m.slot_at("chest", 7) == Vector2i(2, 1)
		and m.cursor == Vector2i(2, 8))
	m.left_click("inv", 13) # park dirt 8
	# Double-click gather: cursor empty, gather dirt to a full stack
	# from inv/chest/hotbar partials first.
	expect.call("gather", m.gather("inv", 13) and m.cursor == Vector2i(2, 64))
	m.left_click("inv", 14) # park gathered 64
	# Number-key swap hovered <-> hotbar.
	expect.call("number swap", m.number_swap("inv", 14, 4)
		and m.slot_at("hotbar", 4) == Vector2i(2, 64)
		and m.slot_at("inv", 14).x == 0)
	expect.call("number swap hotbar<->hotbar", m.number_swap("hotbar", 4, 0)
		and m.slot_at("hotbar", 0) == Vector2i(2, 64))
	# Quick-move remainder when targets are full: fill hotbar, close
	# chest, quick-move inv stack -> stays put, nothing lost.
	m.chest_open = false
	for i in 9:
		if m.slot_at("hotbar", i).x == 0:
			m._set_slot("hotbar", i, Vector2i(3, 64))
	expected[0] = m.totals(["inv", "hotbar", "chest", "craft"], true)
	var before_full: Vector2i = m.slot_at("inv", 8)
	expect.call("quick full remainder", not m.quick_move("inv", 8)
		and m.slot_at("inv", 8) == before_full)
	m.chest_open = true

	# Sort: stacks merge, empties last, totals conserved.
	m.sort_slots("inv")
	expect.call("sort slots", m.slot_at("inv", 0).x != 0
		and m.totals(["inv"]).get(2, 0) > 0)
	# Reconciliation with the dict model.
	var r: RefCounted = (load("res://scripts/inventory_mouse.gd") as GDScript).new()
	var expect_r := func(label: String, cond: bool) -> void:
		if not cond:
			failures.append("inventory_mouse %s" % label)
	var inv: Dictionary = {2: 100, 7: 5, 4: 3} # dirt, planks, log
	var hotbar_ids: Array = [2, 0, 0, 0, 0, 0, 0, 0, 0]
	var craft_ids: Array = [4, 0, 0, 4, 0, 0, 0, 0, 0]
	var chest: Dictionary = {8: 70}
	r.sync(inv, hotbar_ids, craft_ids, chest, "1,2,3")
	expect_r.call("sync build totals", inv == {2: 100, 7: 5, 4: 3}
		and chest == {8: 70})
	expect_r.call("sync build slots", r.slot_at("hotbar", 0) == Vector2i(2, 64)
		and r.slot_at("craft", 0) == Vector2i(4, 1)
		and r.slot_at("craft", 3) == Vector2i(4, 1)
		and r.totals(["inv"]).get(2, 0) == 36
		and r.totals(["chest"]).get(8, 0) == 70)
	# External gain auto-assigned to hotbar + external loss.
	inv[9] = 12 # workbench gained; main.gd put it in hotbar slot 1
	hotbar_ids[1] = 9
	inv[2] = 90 # 10 dirt consumed from the held stack
	r.sync(inv, hotbar_ids, craft_ids, chest, "1,2,3", true)
	expect_r.call("sync surplus/deficit", r.slot_at("hotbar", 1) == Vector2i(9, 12)
		and r.slot_at("hotbar", 0) == Vector2i(2, 54)
		and inv.get(2, 0) == 90 and inv.get(9, 0) == 12)
	# Pickup then save-totals include the cursor; close returns it.
	r.left_click("hotbar", 1)
	r.sync(inv, hotbar_ids, craft_ids, chest, "1,2,3")
	expect_r.call("cursor excluded from dict", not inv.has(9)
		and r.totals_with_cursor(inv).get(9, 0) == 12
		and hotbar_ids[1] == 0)
	r.close_panel(inv, hotbar_ids, craft_ids, chest, "1,2,3")
	expect_r.call("close returns cursor + folds chest",
		inv.get(9, 0) == 12 and r.cursor.x == 0 and chest == {8: 70}
		and not r.chest_open)
	# Grid craft: consume one per craft slot, result folds into inv.
	r.sync(inv, hotbar_ids, craft_ids, {}, "")
	inv[4] = int(inv.get(4, 0)) - 2 # lose 2 log
	inv[7] = int(inv.get(7, 0)) + 4 # gain 4 planks
	r.after_grid_craft(inv, hotbar_ids, craft_ids)
	expect_r.call("grid craft consume", r.slot_at("craft", 0).x == 0
		and r.slot_at("craft", 3).x == 0 and craft_ids[0] == 0
		and inv.get(4, 0) == 1 and inv.get(7, 0) == 9)
	# External hotbar set (pick-block) pulls the stack from inv.
	hotbar_ids[2] = 7
	r.sync(inv, hotbar_ids, craft_ids, {}, "")
	expect_r.call("pick-block pull", r.slot_at("hotbar", 2) == Vector2i(7, 9)
		and inv.get(7, 0) == 9)
	return failures
