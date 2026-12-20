class_name MapUi
extends Control

## Minimap + world map + waypoints (SYSTEMS lane).
##
## Terrain is rendered from the same deterministic height/biome
## functions as the LOD horizon (shared palette), so the map is
## infinite like the world: pan anywhere, it renders. Player edits
## are not reflected (height function only) — honest cut, same as LOD.
##
## Minimap: top-right, north-up, player arrow + markers,
## edge-clamped markers for off-range waypoints. Texture re-renders
## only after moving 8+ blocks.
## World map (N / /map): full-screen, drag to pan, wheel to zoom,
## click to drop a custom marker; the side list renames it (LineEdit),
## cycles its colour, teleports to it, or deletes it. A single death
## marker (kind "death", red X, not a diamond) is set automatically
## via add_death_marker() and replaces any prior one. Markers persist
## as JSON at save_path (per-world path passed to setup(); default
## user://waypoints.json), kind included.
##
## Claim overlay: feed claim_protection.build_map_overlay() output to
## set_claim_overlay(). Player claims draw as solid translucent
## circles (or rects, if an entry carries rect/min-max/half_extents),
## site claims as dashed circles, contested sites red-dashed. Colour
## is a stable hash of faction/owner, so a faction keeps its colour
## across sessions. Drawn on minimap (no labels) and world map
## (name + faction/tax labels when the claim is big enough on
## screen), clipped to the map rect, under markers/player. The side
## panel carries a Claims ON/OFF toggle + legend. Controller: right
## stick pans, LT/RT zoom while the world map is open.

signal waypoint_teleport(wp: Dictionary)
signal world_map_toggled(open: bool)

const Lod := preload("res://scripts/lod_horizon.gd")

const MINIMAP_PX := 168
const MINIMAP_SPAN := 128.0 # blocks across the minimap
const WORLD_PX := 512 # rendered terrain texture size
const WAYPOINT_COLORS := [
	Color(1.0, 0.85, 0.3), Color(0.4, 0.9, 1.0), Color(1.0, 0.45, 0.45),
	Color(0.55, 1.0, 0.55), Color(0.85, 0.6, 1.0), Color(1.0, 0.65, 0.3),
]
# Original claim palette (dark-fantasy, readable over terrain).
const CLAIM_COLORS := [
	Color(0.95, 0.78, 0.35), Color(0.35, 0.85, 0.80),
	Color(0.95, 0.45, 0.55), Color(0.55, 0.90, 0.45),
	Color(0.75, 0.55, 1.0), Color(1.0, 0.62, 0.30),
	Color(0.45, 0.65, 1.0), Color(0.80, 0.90, 0.40),
]
const CLAIM_CONTESTED_COLOR := Color(1.0, 0.25, 0.20)
const KIND_CUSTOM := "custom"
const KIND_DEATH := "death"
const DEATH_NAME := "Death"
const DEATH_COLOR := Color(1.0, 0.15, 0.15)
const MAX_NAME_LEN := 40

var height_fn: Callable
var biome_fn: Callable
var sea_level := 23
var save_path := "user://waypoints.json"

var minimap_visible := true
var world_open := false
var player_pos := Vector3.ZERO
var player_yaw := 0.0
var waypoints: Array = [] # [{name, pos: Vector3, color: Color, kind}]
var claim_overlay: Dictionary = {} # build_map_overlay() snapshot
var claims_visible := true
var _claim_shapes: Array = [] # normalize_claim_overlay() output
var _claims_btn: Button
var _claims_label: Label
var _first_side_btn: Button
var _stick_panning := false

var _minimap_tex: ImageTexture
var _minimap_center := Vector2.INF
# Incremental terrain render job (minimap + world map): rows are
# sampled inside a per-frame budget in _process. The old one-shot
# 128x128 minimap render (16k height+biome samples) every 8 blocks
# of movement was a prime every-couple-seconds hitch.
var _render_job: Dictionary = {}
var _world_tex: ImageTexture
var _world_center := Vector2.ZERO # world xz at map centre
var _world_scale := 0.5 # screen px per block
var _world_dirty := true
var _dragging := false
var _drag_moved := 0.0
var _side_panel: PanelContainer
var _side_list: VBoxContainer
var _name_edits: Array = [] # LineEdit per waypoint index (side list)
var _title_label: Label
var _coord_label: Label

func setup(p_height_fn: Callable, p_biome_fn: Callable, p_sea: int,
		p_save_path: String = "user://waypoints.json") -> void:
	height_fn = p_height_fn
	biome_fn = p_biome_fn
	sea_level = p_sea
	save_path = p_save_path
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_side_panel()
	load_waypoints()

func _build_side_panel() -> void:
	_side_panel = PanelContainer.new()
	_side_panel.visible = false
	add_child(_side_panel)
	var vbox := VBoxContainer.new()
	_side_panel.add_child(vbox)
	_title_label = Label.new()
	_title_label.text = "World Map"
	_title_label.add_theme_font_size_override("font_size", 22)
	vbox.add_child(_title_label)
	_coord_label = Label.new()
	_coord_label.text = "drag / right stick: pan · wheel / LT·RT: zoom · click: add marker"
	_coord_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vbox.add_child(_coord_label)
	var add_btn := Button.new()
	add_btn.text = "Add marker here"
	add_btn.pressed.connect(func() -> void:
		add_waypoint("", player_pos)
		_focus_marker_name(waypoints.size() - 1))
	vbox.add_child(add_btn)
	_first_side_btn = add_btn
	var center_btn := Button.new()
	center_btn.text = "Centre on player"
	center_btn.pressed.connect(func() -> void:
		_world_center = Vector2(player_pos.x, player_pos.z)
		_world_dirty = true
		queue_redraw())
	vbox.add_child(center_btn)
	_claims_btn = Button.new()
	_claims_btn.text = "Claims: ON"
	_claims_btn.tooltip_text = "Show/hide land claims on the map"
	_claims_btn.pressed.connect(func() -> void:
		set_claims_visible(not claims_visible))
	vbox.add_child(_claims_btn)
	_claims_label = Label.new()
	_claims_label.text = "solid = player claim · dashed = site claim"
	_claims_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_claims_label.add_theme_font_size_override("font_size", 12)
	_claims_label.modulate = Color(1, 1, 1, 0.75)
	vbox.add_child(_claims_label)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(scroll)
	_side_list = VBoxContainer.new()
	_side_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_side_list)
	var close_btn := Button.new()
	close_btn.text = "Close (N)"
	close_btn.pressed.connect(func() -> void: set_world_open(false))
	vbox.add_child(close_btn)

# ---------------------------------------------------------------------------
# Waypoints
# ---------------------------------------------------------------------------

static func _is_death(wp: Dictionary) -> bool:
	return str(wp.get("kind", KIND_CUSTOM)) == KIND_DEATH

func add_waypoint(wp_name: String, pos: Vector3) -> Dictionary:
	var custom_count := 0
	for wp in waypoints:
		if not _is_death(wp):
			custom_count += 1
	var clean := wp_name.strip_edges().left(MAX_NAME_LEN)
	if clean == "":
		var n := custom_count + 1
		while find_waypoint("Waypoint %d" % n) != -1:
			n += 1
		clean = "Waypoint %d" % n
	var wp := {
		"name": clean,
		"pos": pos,
		"color": WAYPOINT_COLORS[custom_count % WAYPOINT_COLORS.size()],
		"kind": KIND_CUSTOM,
	}
	waypoints.append(wp)
	save_waypoints()
	_refresh_side_list()
	queue_redraw()
	return wp

## Set (or move) the single automatic death marker. Any prior death
## marker is replaced; custom markers are untouched. Call on death
## with the death position; it persists with the other markers.
func add_death_marker(pos: Vector3) -> Dictionary:
	var prior := find_death_marker()
	if prior != -1:
		waypoints.remove_at(prior)
	var wp := {
		"name": DEATH_NAME,
		"pos": pos,
		"color": DEATH_COLOR,
		"kind": KIND_DEATH,
	}
	waypoints.append(wp)
	save_waypoints()
	_refresh_side_list()
	queue_redraw()
	return wp

## Remove the death marker, if any (e.g. after recovering the drop).
func clear_death_marker() -> bool:
	var i := find_death_marker()
	if i == -1:
		return false
	return remove_waypoint(i)

func find_death_marker() -> int:
	for i in waypoints.size():
		if _is_death(waypoints[i]):
			return i
	return -1

## The death marker Dictionary, or {} when there is none.
func death_marker() -> Dictionary:
	var i := find_death_marker()
	return waypoints[i] if i != -1 else {}

func rename_waypoint(index: int, new_name: String) -> bool:
	if not _apply_rename(index, new_name):
		return false
	_refresh_side_list()
	return true

# Rename without rebuilding the side list, so a LineEdit committing on
# focus-exit cannot free the control the player just clicked.
func _apply_rename(index: int, new_name: String) -> bool:
	if index < 0 or index >= waypoints.size() \
			or _is_death(waypoints[index]):
		return false
	var clean := new_name.strip_edges().left(MAX_NAME_LEN)
	if clean == "":
		return false
	waypoints[index]["name"] = clean
	save_waypoints()
	queue_redraw()
	return true

func set_waypoint_color(index: int, color: Color) -> bool:
	if index < 0 or index >= waypoints.size() \
			or _is_death(waypoints[index]):
		return false
	waypoints[index]["color"] = color
	save_waypoints()
	_refresh_side_list()
	queue_redraw()
	return true

## Advance a custom marker to the next palette colour.
func cycle_waypoint_color(index: int) -> bool:
	if index < 0 or index >= waypoints.size() \
			or _is_death(waypoints[index]):
		return false
	var current: Color = waypoints[index]["color"]
	var next := 0
	for i in WAYPOINT_COLORS.size():
		if current.is_equal_approx(WAYPOINT_COLORS[i]):
			next = (i + 1) % WAYPOINT_COLORS.size()
			break
	return set_waypoint_color(index, WAYPOINT_COLORS[next])

func remove_waypoint(index: int) -> bool:
	if index < 0 or index >= waypoints.size():
		return false
	waypoints.remove_at(index)
	save_waypoints()
	_refresh_side_list()
	queue_redraw()
	return true

func find_waypoint(query: String) -> int:
	if query.is_valid_int():
		var i := int(query) - 1
		return i if i >= 0 and i < waypoints.size() else -1
	# "death" means the death marker even if a custom marker took
	# the name first.
	if query.to_lower() == DEATH_NAME.to_lower():
		var d := find_death_marker()
		if d != -1:
			return d
	for i in waypoints.size():
		if str(waypoints[i]["name"]).to_lower() == query.to_lower():
			return i
	return -1

func save_waypoints() -> void:
	var data: Array = []
	for wp in waypoints:
		var p: Vector3 = wp["pos"]
		var c: Color = wp["color"]
		data.append({"name": wp["name"], "pos": [p.x, p.y, p.z],
			"color": [c.r, c.g, c.b],
			"kind": KIND_DEATH if _is_death(wp) else KIND_CUSTOM})
	# Per-world save_path may live in a directory not created yet.
	var base_dir := save_path.get_base_dir()
	if base_dir != "":
		DirAccess.make_dir_recursive_absolute(base_dir)
	var f := FileAccess.open(save_path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(
			{"app": "argutara", "kind": "waypoints", "version": 2,
				"waypoints": data}))

func load_waypoints() -> int:
	waypoints.clear()
	if not FileAccess.file_exists(save_path):
		return 0
	var parsed: Variant = JSON.parse_string(
		FileAccess.get_file_as_string(save_path))
	if typeof(parsed) != TYPE_DICTIONARY:
		return 0
	for entry in parsed.get("waypoints", []):
		if typeof(entry) != TYPE_DICTIONARY or not entry.has("pos"):
			continue
		var p: Array = entry["pos"]
		if p.size() < 3:
			continue
		var c: Array = entry.get("color", [1, 0.85, 0.3])
		if c.size() < 3:
			c = [1, 0.85, 0.3]
		# Pre-kind files (version 1) load as custom markers.
		var kind := KIND_DEATH \
			if str(entry.get("kind", KIND_CUSTOM)) == KIND_DEATH \
			else KIND_CUSTOM
		if kind == KIND_DEATH:
			# At most one death marker; the last one in the file wins.
			var prior := find_death_marker()
			if prior != -1:
				waypoints.remove_at(prior)
		waypoints.append({
			"name": DEATH_NAME if kind == KIND_DEATH else
				str(entry.get("name", "Waypoint")),
			"pos": Vector3(float(p[0]), float(p[1]), float(p[2])),
			"color": DEATH_COLOR if kind == KIND_DEATH else
				Color(float(c[0]), float(c[1]), float(c[2])),
			"kind": kind,
		})
	_refresh_side_list()
	return waypoints.size()

# ---------------------------------------------------------------------------
# Claim overlay (claim_protection.build_map_overlay snapshot)
# ---------------------------------------------------------------------------

## Feed a build_map_overlay() Dictionary (or {} to clear). Safe to
## call every tick: shapes are re-normalized, redraw only queued.
func set_claim_overlay(overlay: Dictionary) -> void:
	claim_overlay = overlay
	_claim_shapes = normalize_claim_overlay(overlay)
	_refresh_claims_label()
	queue_redraw()

func clear_claim_overlay() -> void:
	set_claim_overlay({})

func set_claims_visible(on: bool) -> void:
	claims_visible = on
	if _claims_btn:
		_claims_btn.text = "Claims: ON" if on else "Claims: OFF"
	queue_redraw()

func claim_shape_count() -> int:
	return _claim_shapes.size()

## For the integrator's overlay refresh: centre the
## build_map_overlay() query on what the player is looking at
## (world-map centre when open, else the player) and size the
## span to the visible blocks.
func overlay_query_center() -> Vector2:
	return _world_center if world_open \
		else Vector2(player_pos.x, player_pos.z)

func overlay_query_span() -> int:
	if not world_open:
		return int(MINIMAP_SPAN) + 64
	return clampi(int(1100.0 / maxf(_world_scale, 0.05)), 256, 8192)

func _refresh_claims_label() -> void:
	if _claims_label == null:
		return
	var players := 0
	var sites := 0
	for s in _claim_shapes:
		if bool(s.get("site", false)):
			sites += 1
		else:
			players += 1
	_claims_label.text = "%d player · %d site claim(s)\nsolid = player · dashed = site · red dashed = contested" \
		% [players, sites]

## Stable colour for a claim entry: FNV-1a over faction, else owner,
## else id/name, into CLAIM_COLORS. Same faction = same colour on
## every map, every session. Contested sites are always red.
static func claim_color_for(entry: Dictionary, is_site: bool) -> Color:
	if is_site and bool(entry.get("contested", false)):
		return CLAIM_CONTESTED_COLOR
	var key := str(entry.get("faction", "")).strip_edges()
	if key == "":
		key = str(entry.get("owner_id", "")).strip_edges()
	if key == "":
		key = str(entry.get("id", entry.get("name", "claim")))
	var h := 2166136261
	for i in key.length():
		h = ((h ^ key.unicode_at(i)) * 16777619) & 0x7fffffff
	return CLAIM_COLORS[h % CLAIM_COLORS.size()]

static func _entry_center(entry: Dictionary) -> Vector2:
	var p: Variant = entry.get("pos", Vector2.ZERO)
	if p is Vector2i:
		return Vector2(p)
	if p is Vector2:
		return p
	if p is Vector3:
		return Vector2(p.x, p.z)
	if p is Array and (p as Array).size() >= 2:
		return Vector2(float(p[0]), float(p[1]))
	return Vector2.ZERO

## World-space rect for rect-shaped claims, or a zero-size rect when
## the entry is a circle. Accepts rect: Rect2/[x,z,w,h],
## min+max: Vector2i/Vector2/[x,z], half_extents around pos.
static func _entry_rect(entry: Dictionary, center: Vector2) -> Rect2:
	var r: Variant = entry.get("rect", null)
	if r is Rect2 and (r as Rect2).size.x > 0.0 \
			and (r as Rect2).size.y > 0.0:
		return r
	if r is Array and (r as Array).size() >= 4:
		var a: Array = r
		return Rect2(float(a[0]), float(a[1]), float(a[2]), float(a[3]))
	if entry.has("min") and entry.has("max"):
		var lo := _entry_center({"pos": entry["min"]})
		var hi := _entry_center({"pos": entry["max"]})
		return Rect2(lo, hi - lo).abs()
	var he: Variant = entry.get("half_extents", null)
	if he is Vector2i or he is Vector2:
		var half := Vector2(he)
		if half.x > 0.0 and half.y > 0.0:
			return Rect2(center - half, half * 2.0)
	return Rect2()

## Normalize a build_map_overlay() snapshot into drawable shapes:
## [{shape: "circle"|"rect", center: Vector2 (world xz),
##   radius: float (blocks), rect: Rect2 (world xz, rects only),
##   label, sublabel, color, site, contested, tax_rate}].
## Entries with no positive radius/rect are dropped, never drawn
## as a dot at origin.
static func normalize_claim_overlay(overlay: Dictionary) -> Array:
	var out: Array = []
	for spec in [["player_claims", false], ["site_claims", true]]:
		var entries: Variant = overlay.get(spec[0], [])
		if not (entries is Array):
			continue
		for e_v in entries:
			if not (e_v is Dictionary):
				continue
			var e: Dictionary = e_v
			var is_site: bool = spec[1]
			var center := _entry_center(e)
			var rect := _entry_rect(e, center)
			var radius := float(e.get("radius",
				e.get("claim_radius", 0)))
			if rect.size.x <= 0.0 and radius <= 0.0:
				continue
			if rect.size.x > 0.0:
				center = rect.get_center()
			var label := str(e.get("name", "")).strip_edges()
			if label == "":
				label = str(e.get("faction", "")).strip_edges()
			if label == "":
				label = "Site claim" if is_site else "Claim"
			var bits: Array = []
			var faction := str(e.get("faction", "")).strip_edges()
			if faction != "" and faction != label:
				bits.append(faction)
			var gov := str(e.get("government", "")).strip_edges()
			if gov != "":
				bits.append(gov)
			if e.has("tax_rate"):
				bits.append("tax %d%%" % int(e["tax_rate"]))
			if bool(e.get("contested", false)):
				bits.append("contested")
			out.append({
				"shape": "rect" if rect.size.x > 0.0 else "circle",
				"center": center,
				"radius": radius,
				"rect": rect,
				"label": label,
				"sublabel": " · ".join(bits),
				"color": claim_color_for(e, is_site),
				"site": is_site,
				"contested": bool(e.get("contested", false)),
				"tax_rate": int(e.get("tax_rate", 0)),
			})
	return out

## Sutherland–Hodgman clip of a polygon to a rect (screen space),
## so big claims never paint over the side panel / HUD.
static func clip_polygon_to_rect(poly: PackedVector2Array,
		rect: Rect2) -> PackedVector2Array:
	var out := poly
	# Each edge: keep points where dot(p - edge_point, inward) >= 0.
	var edges := [
		[rect.position, Vector2.RIGHT],
		[Vector2(rect.end.x, rect.position.y), Vector2.LEFT],
		[rect.position, Vector2.DOWN],
		[Vector2(rect.position.x, rect.end.y), Vector2.UP],
	]
	for edge in edges:
		if out.is_empty():
			break
		var origin: Vector2 = edge[0]
		var inward: Vector2 = edge[1]
		var next := PackedVector2Array()
		for i in out.size():
			var cur := out[i]
			var prev := out[i - 1]
			var cur_in := (cur - origin).dot(inward) >= 0.0
			var prev_in := (prev - origin).dot(inward) >= 0.0
			if cur_in != prev_in:
				var d := cur - prev
				var denom := d.dot(inward)
				if absf(denom) > 0.0001:
					var t := (origin - prev).dot(inward) / denom
					next.append(prev + d * clampf(t, 0.0, 1.0))
			if cur_in:
				next.append(cur)
		out = next
	return out

## Screen-space polygon for one claim shape, clipped to the map
## rect. Empty when the claim is fully off-map.
static func claim_screen_polygon(shape: Dictionary, center_xz: Vector2,
		scale: float, rect: Rect2) -> PackedVector2Array:
	if str(shape.get("shape", "circle")) == "rect":
		var wr: Rect2 = shape["rect"]
		var tl := world_to_screen(wr.position, center_xz, scale, rect)
		var sr := Rect2(tl, wr.size * scale).intersection(rect)
		if sr.size.x <= 0.0 or sr.size.y <= 0.0:
			return PackedVector2Array()
		return PackedVector2Array([sr.position,
			Vector2(sr.end.x, sr.position.y), sr.end,
			Vector2(sr.position.x, sr.end.y)])
	var c := world_to_screen(shape["center"], center_xz, scale, rect)
	var r_px := float(shape["radius"]) * scale
	if r_px < 1.0 or not rect.grow(r_px).has_point(c):
		return PackedVector2Array()
	var segs := clampi(int(r_px * 1.5), 24, 72)
	var poly := PackedVector2Array()
	for i in segs:
		var a := TAU * float(i) / float(segs)
		poly.append(c + Vector2(cos(a), sin(a)) * r_px)
	return clip_polygon_to_rect(poly, rect)

func _draw_claim_overlay(center_xz: Vector2, scale: float,
		rect: Rect2, detailed: bool) -> void:
	if not claims_visible or _claim_shapes.is_empty():
		return
	# Sites first, player claims on top (player = actionable).
	for pass_site in [true, false]:
		for shape in _claim_shapes:
			if bool(shape["site"]) != pass_site:
				continue
			var poly := claim_screen_polygon(shape, center_xz,
				scale, rect)
			if poly.size() < 3:
				continue
			var color: Color = shape["color"]
			var fill := color
			fill.a = 0.20 if detailed else 0.24
			draw_colored_polygon(poly, fill)
			var closed := poly.duplicate()
			closed.append(poly[0])
			var width := 2.5 if detailed else 1.5
			if bool(shape["contested"]):
				width += 0.75
			# Dark underlay so the border reads over bright terrain.
			_draw_claim_outline(closed, shape,
				Color(0, 0, 0, 0.55), width + 2.0)
			var line := color
			line.a = 0.95
			_draw_claim_outline(closed, shape, line, width)
			if detailed:
				_draw_claim_label(shape, center_xz, scale, rect)

func _draw_claim_outline(closed: PackedVector2Array,
		shape: Dictionary, color: Color, width: float) -> void:
	if not bool(shape["site"]):
		draw_polyline(closed, color, width)
		return
	# Dashed outline for site claims (contested = same, red/thicker).
	# Phase carries across polygon segments: circle segments are
	# shorter than one dash, so per-segment dashes would look solid.
	var dash := 10.0
	var period := 17.0
	var phase := 0.0 # distance already travelled along the outline
	for i in closed.size() - 1:
		var a := closed[i]
		var b := closed[i + 1]
		var seg_len := a.distance_to(b)
		if seg_len < 0.5:
			continue
		var dir := (b - a) / seg_len
		var t := 0.0
		while t < seg_len:
			var in_period := fmod(phase + t, period)
			if in_period < dash:
				var end := minf(t + (dash - in_period), seg_len)
				draw_line(a + dir * t, a + dir * end, color, width)
				t = end
			else:
				t = minf(t + (period - in_period), seg_len)
		phase += seg_len

func _draw_claim_label(shape: Dictionary, center_xz: Vector2,
		scale: float, rect: Rect2) -> void:
	var c := world_to_screen(shape["center"], center_xz, scale, rect)
	var extent_px: float
	if str(shape["shape"]) == "rect":
		extent_px = minf((shape["rect"] as Rect2).size.x,
			(shape["rect"] as Rect2).size.y) * scale * 0.5
	else:
		extent_px = float(shape["radius"]) * scale
	# Only label claims big enough on screen and centred on-map;
	# small/off-centre claims are in the legend count + /claim info.
	if extent_px < 34.0 or not rect.has_point(c):
		return
	var font := get_theme_default_font()
	var label := str(shape["label"])
	var sub := str(shape["sublabel"]) if extent_px >= 52.0 else ""
	var w := font.get_string_size(label,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	if sub != "":
		w = maxf(w, font.get_string_size(sub,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x)
	var box := Rect2(c - Vector2(w * 0.5 + 5.0, 12.0),
		Vector2(w + 10.0, 38.0 if sub != "" else 22.0))
	box.position.x = clampf(box.position.x, rect.position.x + 2.0,
		maxf(rect.position.x + 2.0, rect.end.x - box.size.x - 2.0))
	box.position.y = clampf(box.position.y, rect.position.y + 2.0,
		maxf(rect.position.y + 2.0, rect.end.y - box.size.y - 2.0))
	draw_rect(box, Color(0.03, 0.03, 0.06, 0.72))
	var color: Color = shape["color"]
	draw_rect(box, Color(color.r, color.g, color.b, 0.8), false, 1.0)
	draw_string(font, box.position + Vector2(5, 16), label,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color.WHITE)
	if sub != "":
		draw_string(font, box.position + Vector2(5, 32), sub,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 12,
			Color(1, 1, 1, 0.8))

# ---------------------------------------------------------------------------
# Coordinate transforms (static, selftested)
# ---------------------------------------------------------------------------

static func world_to_screen(world_xz: Vector2, center_xz: Vector2,
		scale: float, rect: Rect2) -> Vector2:
	# North (-z) up, east (+x) right.
	return rect.get_center() + (world_xz - center_xz) * scale

static func screen_to_world(screen: Vector2, center_xz: Vector2,
		scale: float, rect: Rect2) -> Vector2:
	return center_xz + (screen - rect.get_center()) / scale

# ---------------------------------------------------------------------------
# Terrain rendering
# ---------------------------------------------------------------------------

func render_terrain(center_xz: Vector2, span_blocks: float,
		px: int) -> Image:
	var img := Image.create(px, px, false, Image.FORMAT_RGB8)
	_render_rows(img, center_xz, span_blocks, px, 0, px)
	return img

func _render_rows(img: Image, center_xz: Vector2, span_blocks: float,
		px: int, row0: int, row1: int) -> void:
	var step := span_blocks / float(px)
	for py in range(row0, row1):
		var wz := int(center_xz.y - span_blocks * 0.5 + (py + 0.5) * step)
		for px_x in px:
			var wx := int(center_xz.x - span_blocks * 0.5 + (px_x + 0.5) * step)
			var h := int(height_fn.call(wx, wz))
			img.set_pixel(px_x, py, Lod.surface_color(
				int(biome_fn.call(wx, wz)), h, sea_level))

func _queue_render(kind: String, center_xz: Vector2,
		span_blocks: float, px: int) -> void:
	_render_job = {"kind": kind, "center": center_xz, "span": span_blocks,
		"px": px, "row": 0,
		"img": Image.create(px, px, false, Image.FORMAT_RGB8)}

func _process(delta: float) -> void:
	if world_open:
		_poll_controller_map(delta)
	if height_fn.is_null():
		return
	if world_open and _world_dirty and _render_job.get("kind", "") != "world":
		_queue_render("world", _world_center,
			_map_rect().size.x / _world_scale, WORLD_PX)
	if _render_job.is_empty():
		return
	var deadline := Time.get_ticks_usec() + 800
	var px := int(_render_job["px"])
	while Time.get_ticks_usec() < deadline:
		var row := int(_render_job["row"])
		if row >= px:
			var tex := ImageTexture.create_from_image(_render_job["img"])
			if _render_job["kind"] == "minimap":
				_minimap_tex = tex
				_minimap_center = _render_job["center"]
			else:
				_world_tex = tex
				_world_dirty = false
			_render_job = {}
			queue_redraw()
			return
		_render_rows(_render_job["img"], _render_job["center"],
			float(_render_job["span"]), px, row, row + 1)
		_render_job["row"] = row + 1

# Controller parity for the map itself: right stick pans, LT/RT
# zoom (D-pad/A stay on the side-panel focus chain, B closes via
# main back_action). Terrain re-renders when the stick releases,
# same as mouse drag.
func _poll_controller_map(delta: float) -> void:
	var stick := Vector2(
		Input.get_joy_axis(0, JOY_AXIS_RIGHT_X),
		Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y))
	var zoom_in := Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT)
	var zoom_out := Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT)
	var moved := false
	if stick.length() > 0.25:
		_world_center += stick * (620.0 * delta) / _world_scale
		_stick_panning = true
		moved = true
	elif _stick_panning:
		_stick_panning = false
		_world_dirty = true
		moved = true
	if zoom_in > 0.25 or zoom_out > 0.25:
		var factor := exp((zoom_in - zoom_out) * 1.6 * delta)
		_world_scale = clampf(_world_scale * factor, 0.05, 4.0)
		_world_dirty = true
		moved = true
	if moved:
		queue_redraw()

func set_player(pos: Vector3, yaw: float) -> void:
	if pos.distance_squared_to(player_pos) < 0.25 \
			and absf(yaw - player_yaw) < 0.02 and not world_open:
		return
	player_pos = pos
	player_yaw = yaw
	queue_redraw()

func set_world_open(open: bool) -> void:
	world_open = open
	mouse_filter = Control.MOUSE_FILTER_STOP if open \
		else Control.MOUSE_FILTER_IGNORE
	_side_panel.visible = open
	if open:
		_world_center = Vector2(player_pos.x, player_pos.z)
		_world_dirty = true
		_refresh_side_list()
		_refresh_claims_label()
		# Controller/keyboard land somewhere predictable; without
		# this, D-pad has no focus owner on first open.
		if _first_side_btn:
			_first_side_btn.grab_focus.call_deferred()
	world_map_toggled.emit(open)
	queue_redraw()

# One row per marker: [colour][name LineEdit][Go][x] + coords below.
# Custom markers rename/recolour freely; the death row is locked to
# its name/colour but can still teleport or be deleted (= cleared).
func _refresh_side_list() -> void:
	if _side_list == null:
		return
	for child in _side_list.get_children():
		child.queue_free()
	_name_edits.clear()
	for i in waypoints.size():
		var wp: Dictionary = waypoints[i]
		var p: Vector3 = wp["pos"]
		var death := _is_death(wp)
		var idx := i
		var entry := VBoxContainer.new()
		var row := HBoxContainer.new()
		var color_btn := Button.new()
		color_btn.text = "●"
		color_btn.custom_minimum_size = Vector2(34, 0)
		color_btn.disabled = death
		color_btn.tooltip_text = "Last death" if death \
			else "Cycle marker colour"
		for state in ["font_color", "font_hover_color",
				"font_pressed_color", "font_focus_color",
				"font_disabled_color"]:
			color_btn.add_theme_color_override(state, wp["color"])
		color_btn.pressed.connect(func() -> void:
			cycle_waypoint_color(idx))
		row.add_child(color_btn)
		var name_edit := LineEdit.new()
		name_edit.text = str(wp["name"])
		name_edit.placeholder_text = "Marker name"
		name_edit.max_length = MAX_NAME_LEN
		name_edit.editable = not death
		name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_edit.tooltip_text = "Last death (%d, %d)" % [int(p.x), int(p.z)] \
			if death else "Rename marker (%d, %d)" % [int(p.x), int(p.z)]
		var commit := func() -> void:
			if idx >= waypoints.size() or _is_death(waypoints[idx]):
				return
			var clean := name_edit.text.strip_edges()
			if clean == "":
				name_edit.text = str(waypoints[idx]["name"])
				return
			_apply_rename(idx, clean)
			name_edit.text = str(waypoints[idx]["name"])
		name_edit.text_submitted.connect(func(_t: String) -> void:
			commit.call()
			name_edit.release_focus())
		name_edit.focus_exited.connect(commit)
		row.add_child(name_edit)
		_name_edits.append(name_edit)
		var go := Button.new()
		go.text = "Go"
		go.tooltip_text = "Teleport to %s" % str(wp["name"])
		go.pressed.connect(func() -> void:
			if idx < waypoints.size():
				waypoint_teleport.emit(waypoints[idx]))
		row.add_child(go)
		var del := Button.new()
		del.text = "x"
		del.tooltip_text = "Clear death marker" if death \
			else "Delete marker"
		del.pressed.connect(func() -> void: remove_waypoint(idx))
		row.add_child(del)
		entry.add_child(row)
		var coords := Label.new()
		coords.text = "last death · %d, %d" % [int(p.x), int(p.z)] \
			if death else "%d, %d" % [int(p.x), int(p.z)]
		coords.add_theme_font_size_override("font_size", 12)
		coords.modulate = Color(1, 1, 1, 0.7)
		entry.add_child(coords)
		_side_list.add_child(entry)

# After click-placing a marker, put the cursor in its name field with
# the default name selected so typing replaces it.
func _focus_marker_name(index: int) -> void:
	if index < 0 or index >= _name_edits.size():
		return
	var edit: LineEdit = _name_edits[index]
	edit.grab_focus.call_deferred()
	edit.select_all.call_deferred()

func _map_rect() -> Rect2:
	# Square map area left of the side panel.
	var vp := get_viewport_rect().size
	var side_w := 260.0
	var side := minf(vp.x - side_w - 32.0, vp.y - 32.0)
	return Rect2(Vector2(16, (vp.y - side) * 0.5), Vector2(side, side))

func _gui_input(event: InputEvent) -> void:
	if not world_open:
		return
	var rect := _map_rect()
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_world_scale = clampf(_world_scale * 1.25, 0.05, 4.0)
			_world_dirty = true
			queue_redraw()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_world_scale = clampf(_world_scale / 1.25, 0.05, 4.0)
			_world_dirty = true
			queue_redraw()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_dragging = true
				_drag_moved = 0.0
			else:
				_dragging = false
				if _drag_moved < 4.0 and rect.has_point(mb.position):
					var wxz := screen_to_world(mb.position,
						_world_center, _world_scale, rect)
					# y filled in by main via height on teleport;
					# store surface-ish placeholder 0 = "surface".
					add_waypoint("", Vector3(wxz.x, 0.0, wxz.y))
					_focus_marker_name(waypoints.size() - 1)
				_world_dirty = true
				queue_redraw()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging:
			_drag_moved += mm.relative.length()
			_world_center -= mm.relative / _world_scale
			queue_redraw()
		if rect.has_point(mm.position):
			var wxz := screen_to_world(mm.position, _world_center,
				_world_scale, rect)
			_coord_label.text = "x %d · z %d · drag pan · wheel zoom · click: add marker" \
				% [int(wxz.x), int(wxz.y)]

func _draw() -> void:
	if world_open:
		_draw_world_map()
	elif minimap_visible:
		_draw_minimap()

func _draw_minimap() -> void:
	var vp := get_viewport_rect().size
	var rect := Rect2(Vector2(vp.x - MINIMAP_PX - 14, 14),
		Vector2(MINIMAP_PX, MINIMAP_PX))
	var center := Vector2(player_pos.x, player_pos.z)
	if (_minimap_tex == null or _minimap_center == Vector2.INF \
			or center.distance_to(_minimap_center) > 24.0) \
			and _render_job.get("kind", "") != "minimap":
		_queue_render("minimap", center, MINIMAP_SPAN, 96)
	# Texture is centred on _minimap_center; offset for player drift.
	var drift := Vector2.ZERO if _minimap_center == Vector2.INF else \
		(center - _minimap_center) / MINIMAP_SPAN * MINIMAP_PX
	draw_rect(rect.grow(2), Color(0.05, 0.05, 0.08, 0.85))
	if _minimap_tex:
		draw_texture_rect(_minimap_tex,
			Rect2(rect.position - drift, rect.size), false)
	_draw_claim_overlay(center, MINIMAP_PX / MINIMAP_SPAN, rect, false)
	draw_rect(rect, Color(0.85, 0.75, 0.45, 0.9), false, 2.0)
	# Markers (edge-clamped); death drawn last so it stays on top.
	var scale := MINIMAP_PX / MINIMAP_SPAN
	for pass_death in [false, true]:
		for wp in waypoints:
			if _is_death(wp) != pass_death:
				continue
			var p: Vector3 = wp["pos"]
			var sp := world_to_screen(Vector2(p.x, p.z), center, scale, rect)
			var clamped := Vector2(clampf(sp.x, rect.position.x + 7,
				rect.end.x - 7), clampf(sp.y, rect.position.y + 7,
				rect.end.y - 7))
			_draw_marker(clamped, 5.0, wp)
	# Player arrow.
	var forward := Vector2(-sin(player_yaw), -cos(player_yaw))
	var c := rect.get_center()
	var tip := c + forward * 9.0
	var left := c + forward.rotated(2.5) * 7.0
	var right := c + forward.rotated(-2.5) * 7.0
	draw_colored_polygon(PackedVector2Array([tip, left, right]),
		Color.WHITE)
	draw_string(get_theme_default_font(), rect.position + Vector2(6, 16),
		"N", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
	draw_string(get_theme_default_font(),
		rect.position + Vector2(6, MINIMAP_PX - 6),
		"%d, %d" % [int(player_pos.x), int(player_pos.z)],
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.85))

func _draw_world_map() -> void:
	var vp := get_viewport_rect().size
	draw_rect(Rect2(Vector2.ZERO, vp), Color(0.03, 0.03, 0.06, 0.88))
	var rect := _map_rect()
	_side_panel.position = Vector2(rect.end.x + 12, rect.position.y)
	_side_panel.size = Vector2(248, rect.size.y)
	if _world_tex:
		draw_texture_rect(_world_tex, rect, false)
	_draw_claim_overlay(_world_center, _world_scale, rect, true)
	draw_rect(rect, Color(0.85, 0.75, 0.45), false, 2.0)
	# Markers; death drawn last so it stays on top.
	for pass_death in [false, true]:
		for wp in waypoints:
			if _is_death(wp) != pass_death:
				continue
			var p: Vector3 = wp["pos"]
			var sp := world_to_screen(Vector2(p.x, p.z), _world_center,
				_world_scale, rect)
			if not rect.grow(8).has_point(sp):
				continue
			var death := _is_death(wp)
			_draw_marker(sp, 7.0, wp)
			draw_string(get_theme_default_font(), sp + Vector2(11, 4),
				str(wp["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 15,
				Color(1.0, 0.45, 0.45) if death else Color.WHITE)
	var pp := world_to_screen(Vector2(player_pos.x, player_pos.z),
		_world_center, _world_scale, rect)
	var forward := Vector2(-sin(player_yaw), -cos(player_yaw))
	draw_colored_polygon(PackedVector2Array([
		pp + forward * 11.0, pp + forward.rotated(2.5) * 8.0,
		pp + forward.rotated(-2.5) * 8.0]), Color.WHITE)

func _draw_marker(c: Vector2, r: float, wp: Dictionary) -> void:
	if _is_death(wp):
		_draw_death_marker(c, r + 1.5)
	else:
		_draw_diamond(c, r, wp["color"])

# Death: red X in a ring — distinct from custom diamonds at a glance,
# even edge-clamped on the minimap or over a red custom marker.
func _draw_death_marker(c: Vector2, r: float) -> void:
	draw_arc(c, r + 2.0, 0.0, TAU, 24, Color.BLACK, 3.5)
	draw_arc(c, r + 2.0, 0.0, TAU, 24, DEATH_COLOR, 2.0)
	var d := Vector2(r * 0.72, r * 0.72)
	for a: Vector2 in [c - d, c + Vector2(d.x, -d.y)]:
		var b: Vector2 = c + (c - a)
		draw_line(a, b, Color.BLACK, 4.5)
		draw_line(a, b, DEATH_COLOR, 2.5)

func _draw_diamond(c: Vector2, r: float, color: Color) -> void:
	draw_colored_polygon(PackedVector2Array([
		c + Vector2(0, -r), c + Vector2(r, 0),
		c + Vector2(0, r), c + Vector2(-r, 0)]), color)
	draw_polyline(PackedVector2Array([
		c + Vector2(0, -r), c + Vector2(r, 0), c + Vector2(0, r),
		c + Vector2(-r, 0), c + Vector2(0, -r)]), Color.BLACK, 1.5)

# ---------------------------------------------------------------------------
# Selftest
# ---------------------------------------------------------------------------

static func selftest() -> Array:
	var failures: Array = []
	# Transform roundtrip.
	var rect := Rect2(Vector2(16, 16), Vector2(600, 600))
	var world := Vector2(123.0, -456.0)
	var screen := world_to_screen(world, Vector2(100, -400), 0.5, rect)
	if screen_to_world(screen, Vector2(100, -400), 0.5, rect) \
			.distance_to(world) > 0.01:
		failures.append("map transform roundtrip failed")
	# North is up: a point north (-z) of centre draws above centre.
	if world_to_screen(Vector2(0, -100), Vector2.ZERO, 1.0, rect).y \
			>= rect.get_center().y:
		failures.append("map north is not up")
	# Waypoint CRUD + persistence roundtrip on a temp file.
	var ui = load("res://scripts/map_ui.gd").new()
	ui.setup(
		func(x: int, _z: int) -> int: return 30 if x < 0 else 15,
		func(_x: int, _z: int) -> int: return 0,
		23, "user://sys_test_waypoints.json")
	ui.add_waypoint("Home", Vector3(8, 32, 8))
	ui.add_waypoint("", Vector3(-40, 30, 90))
	if ui.waypoints.size() != 2 or ui.find_waypoint("home") != 0 \
			or ui.find_waypoint("2") != 1 or ui.find_waypoint("nope") != -1:
		failures.append("map waypoint add/find wrong")
	# Rename + colour cycle on a custom marker.
	var color_before: Color = ui.waypoints[1]["color"]
	if not ui.rename_waypoint(1, "  Mine  ") \
			or str(ui.waypoints[1]["name"]) != "Mine" \
			or ui.rename_waypoint(1, "   ") \
			or not ui.cycle_waypoint_color(1) \
			or (ui.waypoints[1]["color"] as Color) == color_before:
		failures.append("map marker rename/colour wrong")
	# Death marker: second death replaces the first, customs untouched.
	ui.add_death_marker(Vector3(100, 40, 100))
	ui.add_death_marker(Vector3(-12, 35, 60))
	var death_count := 0
	for wp in ui.waypoints:
		if str(wp.get("kind", "")) == "death":
			death_count += 1
	if ui.waypoints.size() != 3 or death_count != 1 \
			or ui.find_waypoint("death") != 2 \
			or (ui.death_marker()["pos"] as Vector3) != Vector3(-12, 35, 60) \
			or (ui.death_marker()["color"] as Color) != DEATH_COLOR:
		failures.append("map death marker replace wrong")
	# Death marker refuses rename/recolour (stays recognisable).
	if ui.rename_waypoint(2, "Oops") or ui.cycle_waypoint_color(2) \
			or str(ui.waypoints[2]["name"]) != DEATH_NAME:
		failures.append("map death marker rename/colour not locked")
	var ui2 = load("res://scripts/map_ui.gd").new()
	ui2.setup(ui.height_fn, ui.biome_fn, 23,
		"user://sys_test_waypoints.json")
	if ui2.waypoints.size() != 3 \
			or str(ui2.waypoints[0]["name"]) != "Home" \
			or str(ui2.waypoints[0].get("kind", "")) != "custom" \
			or str(ui2.waypoints[1]["name"]) != "Mine" \
			or (ui2.waypoints[1]["pos"] as Vector3) != Vector3(-40, 30, 90) \
			or (ui2.waypoints[1]["color"] as Color) == color_before \
			or str(ui2.waypoints[2].get("kind", "")) != "death" \
			or (ui2.waypoints[2]["pos"] as Vector3) != Vector3(-12, 35, 60):
		failures.append("map waypoint persistence roundtrip failed")
	if not ui2.clear_death_marker() or ui2.clear_death_marker() \
			or ui2.waypoints.size() != 2 or not ui2.death_marker().is_empty():
		failures.append("map death marker clear wrong")
	if not ui2.remove_waypoint(0) or ui2.remove_waypoint(9):
		failures.append("map waypoint remove wrong")
	# Legacy version-1 file (no kind field) loads as custom markers.
	var legacy := FileAccess.open("user://sys_test_waypoints.json",
		FileAccess.WRITE)
	legacy.store_string(JSON.stringify({"app": "argutara",
		"kind": "waypoints", "version": 1, "waypoints": [
			{"name": "Old", "pos": [1, 2, 3], "color": [1, 0, 0]}]}))
	legacy.close()
	var ui3 = load("res://scripts/map_ui.gd").new()
	ui3.setup(ui.height_fn, ui.biome_fn, 23,
		"user://sys_test_waypoints.json")
	if ui3.waypoints.size() != 1 \
			or str(ui3.waypoints[0].get("kind", "")) != "custom":
		failures.append("map legacy waypoint load wrong")
	ui3.free()
	# Claim overlay: normalize player circle + rect + site circle,
	# drop radius-less junk, stable faction colours, contested red.
	var overlay := {
		"player_claims": [
			{"id": "c1", "name": "Home Plot", "owner_id": "alice",
				"pos": Vector2i(0, 0), "radius": 32,
				"faction": "Pine Covenant", "government": "republic",
				"tax_rate": 5, "member_count": 2, "ally_count": 0},
			{"id": "c2", "name": "Rect Farm", "owner_id": "alice",
				"pos": Vector2i(200, 100), "radius": 0,
				"rect": Rect2(180, 80, 40, 30),
				"faction": "Pine Covenant", "tax_rate": 5},
			{"id": "junk", "name": "No Radius", "pos": Vector2i(9, 9),
				"radius": 0},
		],
		"site_claims": [
			{"id": "s1", "name": "Emberfall", "kind": "village",
				"pos": Vector2i(-160, -80), "claim_radius": 64,
				"faction": "House Emberfall",
				"government": "monarchy", "tax_rate": 5,
				"contested": false},
			{"id": "s2", "name": "War Camp", "kind": "village",
				"pos": Vector2i(400, 400), "claim_radius": 48,
				"faction": "Gravewatch", "tax_rate": 10,
				"contested": true},
		],
	}
	var shapes := normalize_claim_overlay(overlay)
	if shapes.size() != 4:
		failures.append("claim overlay normalize count %d != 4"
			% shapes.size())
	else:
		if str(shapes[0]["shape"]) != "circle" \
				or float(shapes[0]["radius"]) != 32.0 \
				or str(shapes[0]["label"]) != "Home Plot" \
				or not str(shapes[0]["sublabel"]).contains("tax 5%") \
				or bool(shapes[0]["site"]):
			failures.append("claim overlay player circle wrong")
		if str(shapes[1]["shape"]) != "rect" \
				or (shapes[1]["center"] as Vector2) != Vector2(200, 95) \
				or (shapes[0]["color"] as Color) \
					!= (shapes[1]["color"] as Color):
			failures.append("claim overlay rect / faction colour wrong")
		if not bool(shapes[2]["site"]) \
				or float(shapes[2]["radius"]) != 64.0 \
				or (shapes[3]["color"] as Color) \
					!= CLAIM_CONTESTED_COLOR \
				or not str(shapes[3]["sublabel"]).contains("contested"):
			failures.append("claim overlay site/contested wrong")
	# Colour stability: same entry in, same colour out.
	if claim_color_for(overlay["player_claims"][0], false) \
			!= claim_color_for(overlay["player_claims"][0], false):
		failures.append("claim colour not deterministic")
	# Screen polygons: centred circle fits, edge circle clips to the
	# map rect, far claim is empty, rect intersects exactly.
	var map_rect := Rect2(Vector2(16, 16), Vector2(600, 600))
	var centred := claim_screen_polygon(shapes[0], Vector2.ZERO,
		0.5, map_rect)
	if centred.size() < 12:
		failures.append("claim centred polygon too small")
	for p in centred:
		if not map_rect.grow(0.01).has_point(p):
			failures.append("claim polygon escapes map rect")
			break
	var edge := claim_screen_polygon(
		{"shape": "circle", "center": Vector2(290, 0), "radius": 64.0},
		Vector2.ZERO, 1.0, map_rect)
	if edge.is_empty():
		failures.append("claim edge polygon empty (should clip)")
	for p in edge:
		if not map_rect.grow(0.01).has_point(p):
			failures.append("claim clipped polygon escapes map rect")
			break
	if not claim_screen_polygon(
			{"shape": "circle", "center": Vector2(9000, 9000),
				"radius": 32.0},
			Vector2.ZERO, 0.5, map_rect).is_empty():
		failures.append("claim far polygon not empty")
	var rect_poly := claim_screen_polygon(shapes[1], Vector2(200, 95),
		1.0, map_rect)
	if rect_poly.size() != 4 \
			or rect_poly[0] != Vector2(296, 301) \
			or rect_poly[2] != Vector2(336, 331):
		failures.append("claim rect polygon wrong: %s" % str(rect_poly))
	# Instance API: set / toggle / clear.
	ui.set_claim_overlay(overlay)
	if ui.claim_shape_count() != 4 or not ui.claims_visible:
		failures.append("claim overlay set wrong")
	ui.set_claims_visible(false)
	if ui.claims_visible \
			or str(ui._claims_btn.text) != "Claims: OFF":
		failures.append("claim overlay toggle wrong")
	ui.set_claims_visible(true)
	ui.clear_claim_overlay()
	if ui.claim_shape_count() != 0:
		failures.append("claim overlay clear wrong")
	# Terrain render: land west (h=30), water east (h=15 < sea 23).
	var img: Image = ui.render_terrain(Vector2.ZERO, 64.0, 32)
	if img.get_width() != 32:
		failures.append("map terrain render size wrong")
	elif img.get_pixel(4, 16) == img.get_pixel(28, 16):
		failures.append("map terrain land/water colours identical")
	DirAccess.remove_absolute("user://sys_test_waypoints.json")
	ui.free()
	ui2.free()
	return failures
