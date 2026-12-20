extends Node3D

# Content visuals lane: in-world rendering for content_systems.gd.
# content_systems.gd owns pure logic/state; this node draws it:
# boss bars + scoreboard sidebar HUD, biome/weather ambience (fog +
# particles), and rail/logic/banner/cart visual markers built from
# plain colored boxes — no new block IDs, no palette changes.
# main.gd hooks: setup() once, tick() per frame, layout() on resize.

const BOSS_COLORS := {
	"pink": Color(0.95, 0.45, 0.75), "blue": Color(0.30, 0.55, 0.95),
	"red": Color(0.85, 0.16, 0.16), "green": Color(0.30, 0.80, 0.35),
	"yellow": Color(0.95, 0.85, 0.25), "purple": Color(0.62, 0.35, 0.95),
	"white": Color(0.92, 0.92, 0.92),
}
const BANNER_COLOR_VALUES := {
	"white": Color(0.93, 0.93, 0.90), "orange": Color(0.92, 0.52, 0.16),
	"magenta": Color(0.85, 0.30, 0.75), "light_blue": Color(0.45, 0.70, 0.95),
	"yellow": Color(0.95, 0.85, 0.25), "lime": Color(0.55, 0.85, 0.30),
	"pink": Color(0.95, 0.65, 0.80), "gray": Color(0.45, 0.45, 0.48),
	"light_gray": Color(0.75, 0.75, 0.78), "cyan": Color(0.20, 0.70, 0.75),
	"purple": Color(0.50, 0.30, 0.80), "blue": Color(0.20, 0.35, 0.85),
	"brown": Color(0.45, 0.30, 0.18), "green": Color(0.25, 0.60, 0.30),
	"red": Color(0.80, 0.18, 0.18), "black": Color(0.08, 0.08, 0.10),
}

var content: Variant # content_systems.gd instance (state source)
var weather_override := "" # screenshot staging / commands; "" = live weather

var _layer: CanvasLayer
var _boss_stack: VBoxContainer
var _boss_controls: Dictionary = {} # bar id -> BarControl
var _boss_display: Dictionary = {} # bar id -> smoothed progress 0..1
var _boss_signature := ""
var _sidebar: PanelContainer
var _sidebar_box: VBoxContainer
var _sidebar_rows := 0
var _sidebar_signature := ""
var _vp := Vector2(1280, 720)


# One boss bar's fill, drawn directly: dark trough, colored fill,
# segment ticks when the bar declares segments, pale edge highlight.
class BarControl:
	extends Control
	var progress := 1.0
	var fill_color := Color(0.62, 0.35, 0.95)
	var segments := 0

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.04, 0.03, 0.06, 0.88))
		var inner := r.grow(-2.0)
		var filled := Rect2(inner.position,
			Vector2(inner.size.x * clampf(progress, 0.0, 1.0), inner.size.y))
		if filled.size.x > 0.0:
			draw_rect(filled, fill_color)
			draw_rect(Rect2(filled.position,
				Vector2(filled.size.x, 3.0)), fill_color.lightened(0.45))
		if segments > 1:
			for i in range(1, segments):
				var x := inner.position.x + inner.size.x * float(i) / float(segments)
				draw_line(Vector2(x, inner.position.y),
					Vector2(x, inner.end.y), Color(0, 0, 0, 0.75), 2.0)
		draw_rect(r, Color(0, 0, 0, 0.9), false, 1.0)


func setup(content_ref: Variant) -> void:
	content = content_ref
	_layer = CanvasLayer.new()
	_layer.layer = 5
	add_child(_layer)
	_boss_stack = VBoxContainer.new()
	_boss_stack.add_theme_constant_override("separation", 4)
	_boss_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(_boss_stack)
	_sidebar = PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.03, 0.05, 0.62)
	style.set_content_margin_all(8)
	_sidebar.add_theme_stylebox_override("panel", style)
	_sidebar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sidebar.visible = false
	_sidebar_box = VBoxContainer.new()
	_sidebar_box.add_theme_constant_override("separation", 1)
	_sidebar.add_child(_sidebar_box)
	_layer.add_child(_sidebar)
	layout(_vp)


func layout(vp: Vector2) -> void:
	if vp.x < 50.0 or vp.y < 50.0:
		return
	_vp = vp
	if _boss_stack == null:
		return
	var bw := minf(420.0, vp.x - 24.0)
	_boss_stack.anchor_left = 0.5
	_boss_stack.anchor_right = 0.5
	_boss_stack.anchor_top = 0.0
	_boss_stack.anchor_bottom = 0.0
	_boss_stack.offset_left = -bw / 2.0
	_boss_stack.offset_right = bw / 2.0
	_boss_stack.offset_top = 8.0
	_boss_stack.offset_bottom = 8.0
	var sw := minf(220.0, vp.x * 0.42)
	var sh := 36.0 + float(_sidebar_rows) * 21.0
	_sidebar.anchor_left = 1.0
	_sidebar.anchor_right = 1.0
	_sidebar.anchor_top = 0.5
	_sidebar.anchor_bottom = 0.5
	_sidebar.offset_left = -sw - 12.0
	_sidebar.offset_right = -12.0
	_sidebar.offset_top = -sh / 2.0
	_sidebar.offset_bottom = sh / 2.0


static func boss_signature(bars: Dictionary) -> String:
	var parts: Array = []
	var ids := bars.keys()
	ids.sort()
	for id in ids:
		var bar: Dictionary = bars[id]
		parts.append("%s|%s|%s|%d" % [id, bar.get("title", ""),
			bar.get("color", ""), int(bar.get("segments", 0))])
	return ";".join(parts)


static func score_signature(slot: String, rows: Array) -> String:
	var parts: Array = [slot]
	for row in rows:
		parts.append("%s=%d" % [row[0], int(row[1])])
	return ";".join(parts)


func _shadow_label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.9))
	label.add_theme_constant_override("shadow_offset_x", 1)
	label.add_theme_constant_override("shadow_offset_y", 1)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _rebuild_boss_stack(bars: Dictionary) -> void:
	for child in _boss_stack.get_children():
		child.queue_free()
	_boss_controls.clear()
	var ids := bars.keys()
	ids.sort()
	for id in ids:
		var bar: Dictionary = bars[id]
		var title := _shadow_label(str(bar.get("title", id)), 17, Color.WHITE)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_boss_stack.add_child(title)
		var control := BarControl.new()
		control.custom_minimum_size = Vector2(0, 14)
		control.fill_color = BOSS_COLORS.get(str(bar.get("color", "purple")),
			BOSS_COLORS["purple"])
		control.segments = int(bar.get("segments", 0))
		control.progress = float(_boss_display.get(id, bar.get("progress", 1.0)))
		control.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_boss_stack.add_child(control)
		_boss_controls[id] = control


func _rebuild_sidebar(slot: String, rows: Array) -> void:
	for child in _sidebar_box.get_children():
		child.queue_free()
	_sidebar_rows = rows.size()
	var display := slot
	if content != null and content.score_objectives.has(slot):
		display = str(content.score_objectives[slot].get("display", slot))
	var title := _shadow_label(display, 17, Color(1.0, 0.85, 0.35))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_sidebar_box.add_child(title)
	for row in rows:
		var line := HBoxContainer.new()
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var name_label := _shadow_label(str(row[0]), 16, Color.WHITE)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(name_label)
		var score_label := _shadow_label(str(int(row[1])), 16,
			Color(0.95, 0.35, 0.30))
		line.add_child(score_label)
		_sidebar_box.add_child(line)
	layout(_vp)


func refresh_hud(delta: float, hud_visible: bool) -> void:
	if content == null or _boss_stack == null:
		return
	var bars: Dictionary = content.boss_bars
	var signature := boss_signature(bars)
	if signature != _boss_signature:
		_boss_signature = signature
		_rebuild_boss_stack(bars)
	for id in bars:
		var target := clampf(float(bars[id].get("progress", 1.0)), 0.0, 1.0)
		var shown := float(_boss_display.get(id, target))
		shown = move_toward(shown, target, delta * 0.8)
		_boss_display[id] = shown
		if _boss_controls.has(id):
			var control: BarControl = _boss_controls[id]
			if absf(control.progress - shown) > 0.0005:
				control.progress = shown
				control.queue_redraw()
	for id in _boss_display.keys():
		if not bars.has(id):
			_boss_display.erase(id)
	_boss_stack.visible = hud_visible and not bars.is_empty()
	var slot := str(content.score_display_slot)
	var rows: Array = content.scoreboard_sidebar(slot) if slot != "" else []
	var score_sig := score_signature(slot, rows)
	if score_sig != _sidebar_signature:
		_sidebar_signature = score_sig
		_rebuild_sidebar(slot, rows)
	_sidebar.visible = hud_visible and slot != ""



# ---------------------------------------------------------------------------
# Weather + biome ambience: fog color/density blended from the biome
# ambience table over the day/night sky, drifting biome motes, and
# rain/snow precipitation following the player. CPUParticles3D so the
# compatibility renderer (web/Quest) draws it the same way.
# ---------------------------------------------------------------------------
const PARTICLE_SPECS := {
	"pollen": {"color": Color(0.85, 0.90, 0.45, 0.75), "amount": 90,
		"size": 0.045, "dir": Vector3(0.4, 0.15, 0.2), "speed": 0.55,
		"gravity": Vector3(0, 0.03, 0), "lifetime": 7.0},
	"dust": {"color": Color(0.88, 0.74, 0.50, 0.55), "amount": 140,
		"size": 0.04, "dir": Vector3(1.0, 0.05, 0.3), "speed": 1.6,
		"gravity": Vector3(0, -0.02, 0), "lifetime": 5.0},
	"snow_motes": {"color": Color(0.95, 0.97, 1.0, 0.85), "amount": 160,
		"size": 0.06, "dir": Vector3(0.2, -1.0, 0.1), "speed": 0.8,
		"gravity": Vector3(0, -0.12, 0), "lifetime": 8.0},
	"spores": {"color": Color(0.55, 0.90, 0.45, 0.7), "amount": 110,
		"size": 0.05, "dir": Vector3(0.2, 0.3, 0.2), "speed": 0.4,
		"gravity": Vector3(0, 0.05, 0), "lifetime": 8.0},
	"embers": {"color": Color(1.0, 0.50, 0.15, 0.95), "amount": 130,
		"size": 0.05, "dir": Vector3(0.15, 1.0, 0.1), "speed": 1.1,
		"gravity": Vector3(0, 0.25, 0), "lifetime": 4.5},
	"void_motes": {"color": Color(0.65, 0.45, 1.0, 0.8), "amount": 100,
		"size": 0.055, "dir": Vector3(0.1, 0.2, 0.1), "speed": 0.35,
		"gravity": Vector3(0, 0.0, 0), "lifetime": 9.0},
	"spray": {"color": Color(0.75, 0.88, 1.0, 0.6), "amount": 120,
		"size": 0.045, "dir": Vector3(0.5, 0.4, 0.2), "speed": 0.9,
		"gravity": Vector3(0, -0.3, 0), "lifetime": 4.0},
}
const FOG_DENSITY := {
	"pine_forest": 0.005, "plains": 0.0035, "desert": 0.0045,
	"snow": 0.006, "swamp": 0.011, "emberdeep": 0.009,
	"hollow": 0.013, "ocean": 0.005,
}

var _ambience_particles: CPUParticles3D
var _weather_particles: CPUParticles3D
var _ambience_kind := ""
var _precip_kind := ""
var _lightning_timer := 6.0
var _lightning_flash := 0.0


static func effective_weather(weather: String, biome: String) -> String:
	if biome in ["emberdeep", "hollow"]:
		return "clear" # other realms have their own sky
	if biome == "snow" and weather in ["rain", "storm"]:
		return "snow"
	return weather if weather in ["clear", "rain", "storm", "snow"] else "clear"


static func fog_density(biome: String, weather: String) -> float:
	var density := float(FOG_DENSITY.get(biome, 0.004))
	match weather:
		"rain": density += 0.008
		"storm": density += 0.014
		"snow": density += 0.010
	return density


static func fog_color(biome_fog: Color, sky: Color, weather: String) -> Color:
	var color := sky.lerp(biome_fog, 0.5)
	match weather:
		"rain": color = color.lerp(Color(0.38, 0.42, 0.48), 0.45)
		"storm": color = color.lerp(Color(0.24, 0.27, 0.33), 0.55)
		"snow": color = color.lerp(Color(0.82, 0.86, 0.92), 0.45)
	return color


func _make_particles() -> CPUParticles3D:
	var particles := CPUParticles3D.new()
	particles.local_coords = false
	particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	particles.emitting = false
	add_child(particles)
	return particles


func _particle_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = color
	return mat


func _configure_ambience(kind: String) -> void:
	if kind == _ambience_kind:
		return
	_ambience_kind = kind
	if not PARTICLE_SPECS.has(kind):
		_ambience_particles.emitting = false
		return
	var spec: Dictionary = PARTICLE_SPECS[kind]
	var mesh := BoxMesh.new()
	var size := float(spec["size"])
	mesh.size = Vector3(size, size, size)
	mesh.material = _particle_material(spec["color"])
	_ambience_particles.mesh = mesh
	_ambience_particles.amount = int(spec["amount"])
	_ambience_particles.lifetime = float(spec["lifetime"])
	_ambience_particles.preprocess = float(spec["lifetime"])
	_ambience_particles.emission_box_extents = Vector3(16, 5, 16)
	_ambience_particles.direction = spec["dir"]
	_ambience_particles.spread = 35.0
	_ambience_particles.gravity = spec["gravity"]
	_ambience_particles.initial_velocity_min = float(spec["speed"]) * 0.5
	_ambience_particles.initial_velocity_max = float(spec["speed"]) * 1.4
	_ambience_particles.emitting = true


func _configure_precip(weather: String) -> void:
	if weather == _precip_kind:
		return
	_precip_kind = weather
	if weather == "clear":
		_weather_particles.emitting = false
		return
	var mesh := BoxMesh.new()
	match weather:
		"rain", "storm":
			mesh.size = Vector3(0.02, 0.55, 0.02)
			mesh.material = _particle_material(Color(0.65, 0.78, 0.95, 0.55))
			_weather_particles.amount = 900 if weather == "storm" else 600
			_weather_particles.lifetime = 1.1
			_weather_particles.direction = Vector3(0.18 if weather == "storm" else 0.05, -1, 0)
			_weather_particles.initial_velocity_min = 13.0
			_weather_particles.initial_velocity_max = 17.0
			_weather_particles.gravity = Vector3(0, -6, 0)
		"snow":
			mesh.size = Vector3(0.07, 0.07, 0.07)
			mesh.material = _particle_material(Color(0.96, 0.98, 1.0, 0.9))
			_weather_particles.amount = 500
			_weather_particles.lifetime = 6.0
			_weather_particles.direction = Vector3(0.25, -1, 0.1)
			_weather_particles.initial_velocity_min = 1.2
			_weather_particles.initial_velocity_max = 2.2
			_weather_particles.gravity = Vector3(0, -0.35, 0)
	_weather_particles.mesh = mesh
	_weather_particles.preprocess = _weather_particles.lifetime
	_weather_particles.emission_box_extents = Vector3(18, 1, 18)
	_weather_particles.spread = 4.0
	_weather_particles.emitting = true



# --- Precipitation with per-column surface termination ---
# Tyler bug: rain/snow fell through ceilings and ground. CPUParticles
# cannot collide per column, so drops are simulated here: each drop
# falls until it reaches the highest solid block in its column
# (roof, terrain, cave ceiling from above), then splashes (rain) or
# settles briefly (snow) and respawns. Nothing renders under a roof.
var _precip_mm: MultiMeshInstance3D
var _splash_mm: MultiMeshInstance3D
var _drops: Array = [] # {pos: Vector3, speed: float, splash: float}
var _surface_cache: Dictionary = {}
var _surface_cache_age := 0.0
var _precip_mesh_kind := ""
var _precip_parity := 0

func precip_active() -> bool:
	return _precip_kind in ["rain", "storm", "snow"] and not _drops.is_empty()

func _precip_surface(surface_fn: Callable, x: int, z: int) -> float:
	var key := Vector2i(x, z)
	if _surface_cache.has(key):
		return float(_surface_cache[key])
	var y := float(surface_fn.call(x, z)) if surface_fn.is_valid() else 0.0
	if _surface_cache.size() > 4096:
		_surface_cache.clear()
	_surface_cache[key] = y
	return y

func _ensure_precip_nodes() -> void:
	if _precip_mm != null:
		return
	_precip_mm = MultiMeshInstance3D.new()
	_precip_mm.multimesh = MultiMesh.new()
	_precip_mm.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_precip_mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_precip_mm)
	_splash_mm = MultiMeshInstance3D.new()
	_splash_mm.multimesh = MultiMesh.new()
	_splash_mm.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_splash_mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var splash_mesh := BoxMesh.new()
	splash_mesh.size = Vector3(0.22, 0.02, 0.22)
	splash_mesh.material = _particle_material(Color(0.75, 0.86, 1.0, 0.6))
	_splash_mm.multimesh.mesh = splash_mesh
	add_child(_splash_mm)

func _update_precip(delta: float, weather: String, player_pos: Vector3,
		surface_fn: Callable) -> void:
	_ensure_precip_nodes()
	if weather == "clear":
		_drops.clear()
		_precip_mm.visible = false
		_splash_mm.visible = false
		return
	var want := 900 if weather == "storm" else (600 if weather == "rain" else 500)
	var is_snow := weather == "snow"
	_surface_cache_age += delta
	if _surface_cache_age > 1.0:
		_surface_cache_age = 0.0
		_surface_cache.clear() # roofs built/removed take effect
	while _drops.size() < want:
		_drops.append(_spawn_drop(player_pos, is_snow, true))
	if _drops.size() > want:
		_drops.resize(want)
	if _precip_mesh_kind != weather:
		_precip_mesh_kind = weather
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.07, 0.07, 0.07) if is_snow else Vector3(0.02, 0.55, 0.02)
		mesh.material = _particle_material(
			Color(0.96, 0.98, 1.0, 0.9) if is_snow else Color(0.65, 0.78, 0.95, 0.55))
		_precip_mm.multimesh.mesh = mesh
	_precip_mm.multimesh.instance_count = _drops.size()
	_splash_mm.multimesh.instance_count = _drops.size()
	_precip_mm.visible = true
	_splash_mm.visible = true
	var wind := 2.5 if weather == "storm" else (0.8 if is_snow else 0.4)
	# Half the drops integrate per frame at double dt (30 Hz sim):
	# rain at 15 m/s doesn't need 60 Hz, and 600 dict updates +
	# 1200 MultiMesh writes was a 1.5 ms/frame tax.
	_precip_parity = 1 - _precip_parity
	delta *= 2.0
	for i in range(_precip_parity, _drops.size(), 2):
		var drop: Dictionary = _drops[i]
		var pos: Vector3 = drop["pos"]
		if float(drop["splash"]) > 0.0:
			# Splash/drift at the surface, then respawn.
			drop["splash"] = float(drop["splash"]) - delta
			var t := 1.0 - clampf(float(drop["splash"]) / 0.28, 0.0, 1.0)
			var s := 0.4 + t * 1.4
			_splash_mm.multimesh.set_instance_transform(i,
				Transform3D(Basis().scaled(Vector3(s, 1, s)), pos))
			_precip_mm.multimesh.set_instance_transform(i,
				Transform3D(Basis().scaled(Vector3.ZERO), pos))
			if float(drop["splash"]) <= 0.0:
				_drops[i] = _spawn_drop(player_pos, is_snow, false)
			continue
		pos.y -= float(drop["speed"]) * delta
		pos.x += wind * delta
		if is_snow:
			pos.x += sin(Time.get_ticks_msec() / 700.0 + float(i)) * delta * 0.6
		var surface := _precip_surface(surface_fn,
			floori(pos.x), floori(pos.z))
		if pos.y <= surface + 0.05:
			# Terminate AT the highest solid block: roof/ground.
			pos.y = surface + 0.06
			drop["pos"] = pos
			drop["splash"] = 0.28
			_drops[i] = drop
			continue
		if absf(pos.x - player_pos.x) > 22.0 or absf(pos.z - player_pos.z) > 22.0:
			_drops[i] = _spawn_drop(player_pos, is_snow, false)
			continue
		drop["pos"] = pos
		_drops[i] = drop
		_precip_mm.multimesh.set_instance_transform(i,
			Transform3D(Basis.IDENTITY, pos))
		_splash_mm.multimesh.set_instance_transform(i,
			Transform3D(Basis().scaled(Vector3.ZERO), pos))

func _spawn_drop(player_pos: Vector3, is_snow: bool, anywhere: bool) -> Dictionary:
	var x := player_pos.x + randf_range(-18.0, 18.0)
	var z := player_pos.z + randf_range(-18.0, 18.0)
	var y := player_pos.y + (randf_range(2.0, 14.0) if anywhere else 13.0)
	return {"pos": Vector3(x, y, z),
		"speed": randf_range(1.2, 2.2) if is_snow else randf_range(13.0, 17.0),
		"splash": 0.0}

func update_weather(delta: float, ctx: Dictionary) -> void:
	if content == null:
		return
	var active := bool(ctx.get("world_active", false))
	var biome := str(ctx.get("biome", "pine_forest"))
	var weather := effective_weather(
		weather_override if weather_override != "" else str(ctx.get("weather", "clear")),
		biome)
	var player_pos: Vector3 = ctx.get("player_pos", Vector3.ZERO)
	if _ambience_particles == null:
		_ambience_particles = _make_particles()
		_weather_particles = _make_particles()
	var ambience: Dictionary = content.ambience_for(biome)
	_configure_ambience(str(ambience.get("particles", "none")) if active else "none")
	_precip_kind = weather if active else "clear"
	_update_precip(delta, _precip_kind, player_pos,
		ctx.get("surface_y", Callable()))
	_ambience_particles.position = player_pos + Vector3(0, 4, 0)
	var env: Environment = ctx.get("env")
	if env == null or not active:
		return
	# Fog/sky: update_day_night already set the sky this frame; blend
	# the biome ambience over it, smoothed so biome borders don't pop.
	var sky := env.background_color
	var target_color := fog_color(ambience.get("fog", sky), sky, weather)
	var blend := 1.0 - exp(-delta * 1.6)
	env.fog_light_color = env.fog_light_color.lerp(target_color, blend)
	env.fog_density = lerpf(env.fog_density,
		maxf(fog_density(biome, weather), float(ctx.get("render_fog", 0.0))), blend)
	env.background_color = sky.lerp(target_color, 0.25)
	# Storm lightning: brief ambient flash, random cadence.
	_lightning_flash = maxf(_lightning_flash - delta * 6.0, 0.0)
	if weather == "storm":
		_lightning_timer -= delta
		if _lightning_timer <= 0.0:
			_lightning_timer = randf_range(4.0, 11.0)
			_lightning_flash = 1.0
	if _lightning_flash > 0.0:
		env.ambient_light_energy += _lightning_flash * 1.2
		env.background_color = env.background_color.lerp(
			Color(0.85, 0.88, 1.0), _lightning_flash * 0.35)


# ---------------------------------------------------------------------------
# World markers: rails, logic/rune nodes, placed banners, minecarts.
# Plain colored boxes on holder nodes — no new block IDs. Structure
# rebuilds only when the content dicts change (checked 4x/s or forced
# after a command); power glow + cart motion update every frame.
# Logic circuits tick at 10 Hz and carts roll here so placed systems
# are live in-world, not just command-stepped.
# ---------------------------------------------------------------------------
const MARKER_CAP := 1500
const LOGIC_PLATE_COLORS := {
	"wire": Color(0.35, 0.12, 0.10), "repeater": Color(0.55, 0.52, 0.48),
	"not": Color(0.30, 0.35, 0.55), "and": Color(0.40, 0.30, 0.60),
	"or": Color(0.25, 0.50, 0.50), "lever": Color(0.50, 0.38, 0.22),
	"button": Color(0.45, 0.45, 0.48), "pressure": Color(0.60, 0.55, 0.45),
	"lamp": Color(0.55, 0.42, 0.20), "piston": Color(0.50, 0.50, 0.54),
	"door": Color(0.45, 0.32, 0.18),
}
const RAIL_COLORS := {
	"straight": Color(0.62, 0.64, 0.68), "curve": Color(0.62, 0.64, 0.68),
	"slope": Color(0.62, 0.64, 0.68), "powered": Color(0.95, 0.75, 0.25),
	"detector": Color(0.80, 0.35, 0.25), "activator": Color(0.65, 0.40, 0.90),
}

var placed_banners: Dictionary = {} # Vector3i -> banner dict

var _marker_root: Node3D
var _marker_signature := ""
var _marker_timer := 0.0
var _logic_timer := 0.0
var _glow_nodes: Array = [] # {node, cell, base_color, lamp}
var _cart_nodes: Array = []
var _box_mesh: BoxMesh
var _material_cache: Dictionary = {}
var _fireworks: Array = [] # [CPUParticles3D, ttl]


func place_banner(cell: Vector3i, banner: Dictionary) -> void:
	placed_banners[cell] = banner.duplicate(true)
	sync_markers(true)


func _box_material(color: Color, emissive: float = 0.0) -> StandardMaterial3D:
	var key := "%s|%.2f" % [color.to_html(), emissive]
	if _material_cache.has(key):
		return _material_cache[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.9
	if emissive > 0.0:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = emissive
	_material_cache[key] = mat
	return mat


func _box(parent: Node3D, size: Vector3, pos: Vector3, color: Color,
		rot: Vector3 = Vector3.ZERO, emissive: float = 0.0) -> MeshInstance3D:
	if _box_mesh == null:
		_box_mesh = BoxMesh.new()
		_box_mesh.size = Vector3.ONE
	var node := MeshInstance3D.new()
	node.mesh = _box_mesh
	node.scale = size
	node.position = pos
	node.rotation = rot
	node.material_override = _box_material(color, emissive)
	parent.add_child(node)
	return node


func _holder(parent: Node3D, pos: Vector3) -> Node3D:
	var node := Node3D.new()
	node.position = pos
	parent.add_child(node)
	return node


func _build_rail(cell: Vector3i, rail: Dictionary) -> void:
	var kind := str(rail.get("kind", "straight"))
	var dir: Vector3i = rail.get("dir", Vector3i(1, 0, 0))
	var holder := _holder(_marker_root, Vector3(cell) + Vector3(0.5, 0.04, 0.5))
	var yaw := atan2(float(dir.x), float(dir.z))
	var pitch := 0.0
	if kind == "slope" and dir.y != 0:
		pitch = -atan2(float(dir.y),
			Vector2(float(dir.x), float(dir.z)).length())
	holder.basis = Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
	var wood := Color(0.42, 0.30, 0.18)
	for offset in [-0.34, 0.0, 0.34]:
		_box(holder, Vector3(0.92, 0.06, 0.22), Vector3(0, 0.03, offset), wood)
	var steel: Color = RAIL_COLORS.get(kind, RAIL_COLORS["straight"])
	var powered := bool(rail.get("powered", true))
	var glow := 0.9 if kind == "powered" and powered else 0.0
	if kind == "powered" and not powered:
		steel = steel.darkened(0.55)
	for side in [-0.28, 0.28]:
		_box(holder, Vector3(0.07, 0.08, 1.02), Vector3(side, 0.10, 0),
			steel, Vector3.ZERO, glow)
	if kind == "curve":
		for side in [-0.28, 0.28]:
			_box(holder, Vector3(0.52, 0.08, 0.07), Vector3(0.24, 0.10, side),
				steel, Vector3.ZERO, glow)
	if kind in ["detector", "activator"]:
		_box(holder, Vector3(0.5, 0.05, 0.5), Vector3(0, 0.07, 0),
			steel.darkened(0.25), Vector3.ZERO, 0.35)


func _build_logic(cell: Vector3i, node_data: Dictionary) -> void:
	var kind := str(node_data.get("kind", "wire"))
	var holder := _holder(_marker_root, Vector3(cell) + Vector3(0.5, 0.02, 0.5))
	var plate: Color = LOGIC_PLATE_COLORS.get(kind, Color(0.5, 0.5, 0.5))
	if kind == "door":
		_box(holder, Vector3(0.9, 1.9, 0.14), Vector3(0, 0.95, 0), plate)
		_box(holder, Vector3(0.12, 0.12, 0.2), Vector3(0.3, 0.95, 0),
			Color(0.85, 0.70, 0.30))
		return
	if kind == "piston":
		_box(holder, Vector3(0.85, 0.7, 0.85), Vector3(0, 0.35, 0), plate)
		_box(holder, Vector3(0.9, 0.16, 0.9), Vector3(0, 0.78, 0),
			Color(0.55, 0.40, 0.24))
		return
	_box(holder, Vector3(0.92, 0.08, 0.92), Vector3(0, 0.04, 0), plate)
	match kind:
		"wire":
			_box(holder, Vector3(0.95, 0.05, 0.20), Vector3(0, 0.10, 0),
				Color(0.75, 0.18, 0.12))
			_box(holder, Vector3(0.20, 0.05, 0.95), Vector3(0, 0.10, 0),
				Color(0.75, 0.18, 0.12))
		"lever":
			var on := bool(node_data.get("state", false))
			_box(holder, Vector3(0.22, 0.18, 0.34), Vector3(0, 0.16, 0),
				Color(0.35, 0.35, 0.38))
			_box(holder, Vector3(0.07, 0.62, 0.07), Vector3(0, 0.45, 0),
				Color(0.60, 0.45, 0.26),
				Vector3(0.65 if on else -0.65, 0, 0))
			_box(holder, Vector3(0.14, 0.14, 0.14),
				Vector3(0, 0.72, 0.20 if on else -0.20),
				Color(0.85, 0.25, 0.20))
		"lamp":
			var lamp := _box(holder, Vector3(0.55, 0.55, 0.55),
				Vector3(0, 0.42, 0), Color(0.95, 0.75, 0.35))
			lamp.material_override = _box_material(
				Color(0.95, 0.75, 0.35), 0.0).duplicate()
			_glow_nodes.append({"node": lamp, "cell": cell,
				"base_color": Color(0.95, 0.75, 0.35), "lamp": true})
		"repeater", "not", "and", "or":
			_box(holder, Vector3(0.5, 0.22, 0.5), Vector3(0, 0.19, 0),
				plate.lightened(0.2))
			_box(holder, Vector3(0.16, 0.3, 0.16), Vector3(0, 0.42, 0),
				Color(0.95, 0.30, 0.20), Vector3.ZERO, 0.4)
		"button":
			_box(holder, Vector3(0.34, 0.14, 0.22), Vector3(0, 0.14, 0),
				Color(0.70, 0.68, 0.64))
		"pressure":
			_box(holder, Vector3(0.8, 0.05, 0.8), Vector3(0, 0.10, 0),
				plate.lightened(0.25))
	# Power post: height + brightness track signal strength 0..15.
	var post := _box(holder, Vector3(0.10, 0.3, 0.10), Vector3(0.34, 0.2, 0.34),
		Color(0.95, 0.30, 0.20))
	post.material_override = _box_material(Color(0.95, 0.30, 0.20), 0.0).duplicate()
	_glow_nodes.append({"node": post, "cell": cell,
		"base_color": Color(0.95, 0.30, 0.20), "lamp": false})


# Pattern glyphs as flat boxes on the cloth: [size2, offset2, rot_z].
# Cloth is 0.85 wide x 1.5 tall, offsets from cloth center.
static func banner_pattern_boxes(pattern: String) -> Array:
	match pattern:
		"base": return [[Vector2(0.85, 1.5), Vector2.ZERO, 0.0]]
		"stripe_top": return [[Vector2(0.85, 0.34), Vector2(0, 0.58), 0.0]]
		"stripe_bottom": return [[Vector2(0.85, 0.34), Vector2(0, -0.58), 0.0]]
		"stripe_left": return [[Vector2(0.28, 1.5), Vector2(-0.285, 0), 0.0]]
		"stripe_right": return [[Vector2(0.28, 1.5), Vector2(0.285, 0), 0.0]]
		"cross": return [[Vector2(0.24, 1.5), Vector2.ZERO, 0.0],
			[Vector2(0.85, 0.24), Vector2.ZERO, 0.0]]
		"diagonal": return [[Vector2(0.30, 1.75), Vector2.ZERO, 0.51]]
		"border": return [[Vector2(0.85, 0.16), Vector2(0, 0.67), 0.0],
			[Vector2(0.85, 0.16), Vector2(0, -0.67), 0.0],
			[Vector2(0.16, 1.5), Vector2(-0.345, 0), 0.0],
			[Vector2(0.16, 1.5), Vector2(0.345, 0), 0.0]]
		"circle": return [[Vector2(0.52, 0.52), Vector2.ZERO, PI / 4.0]]
		"pine": return [[Vector2(0.62, 0.34), Vector2(0, -0.28), 0.0],
			[Vector2(0.46, 0.34), Vector2(0, 0.08), 0.0],
			[Vector2(0.30, 0.34), Vector2(0, 0.44), 0.0],
			[Vector2(0.14, 0.30), Vector2(0, -0.58), 0.0]]
		"crown": return [[Vector2(0.66, 0.22), Vector2(0, 0.28), 0.0],
			[Vector2(0.16, 0.34), Vector2(-0.25, 0.52), 0.0],
			[Vector2(0.16, 0.42), Vector2(0, 0.56), 0.0],
			[Vector2(0.16, 0.34), Vector2(0.25, 0.52), 0.0]]
		"skull": return [[Vector2(0.5, 0.55), Vector2(0, 0.18), 0.0],
			[Vector2(0.34, 0.2), Vector2(0, -0.2), 0.0]]
		"creeper_face": return [[Vector2(0.18, 0.18), Vector2(-0.18, 0.22), 0.0],
			[Vector2(0.18, 0.18), Vector2(0.18, 0.22), 0.0],
			[Vector2(0.16, 0.34), Vector2(0, -0.08), 0.0],
			[Vector2(0.3, 0.16), Vector2(0, -0.3), 0.0]]
		"flower": return [[Vector2(0.2, 0.2), Vector2.ZERO, 0.0],
			[Vector2(0.2, 0.2), Vector2(0, 0.3), 0.0],
			[Vector2(0.2, 0.2), Vector2(0, -0.3), 0.0],
			[Vector2(0.2, 0.2), Vector2(-0.3, 0), 0.0],
			[Vector2(0.2, 0.2), Vector2(0.3, 0), 0.0]]
		"bricks": return [[Vector2(0.85, 0.09), Vector2(0, 0.45), 0.0],
			[Vector2(0.85, 0.09), Vector2(0, 0.0), 0.0],
			[Vector2(0.85, 0.09), Vector2(0, -0.45), 0.0],
			[Vector2(0.09, 0.45), Vector2(-0.2, 0.22), 0.0],
			[Vector2(0.09, 0.45), Vector2(0.2, -0.22), 0.0]]
		"gradient": return [[Vector2(0.85, 0.38), Vector2(0, 0.56), 0.0],
			[Vector2(0.85, 0.38), Vector2(0, 0.19), 0.0],
			[Vector2(0.85, 0.38), Vector2(0, -0.19), 0.0],
			[Vector2(0.85, 0.38), Vector2(0, -0.56), 0.0]]
	return []


func _build_banner(cell: Vector3i, banner: Dictionary) -> void:
	var holder := _holder(_marker_root, Vector3(cell) + Vector3(0.5, 0, 0.5))
	var wood := Color(0.42, 0.30, 0.18)
	_box(holder, Vector3(0.09, 2.7, 0.09), Vector3(0, 1.35, 0), wood)
	_box(holder, Vector3(1.05, 0.08, 0.08), Vector3(0, 2.52, 0), wood)
	var base_color: Color = BANNER_COLOR_VALUES.get(
		str(banner.get("base", "white")), Color.WHITE)
	_box(holder, Vector3(0.85, 1.5, 0.06), Vector3(0, 1.72, 0), base_color)
	var layer_index := 0
	for layer in banner.get("layers", []):
		var color: Color = BANNER_COLOR_VALUES.get(
			str(layer.get("color", "white")), Color.WHITE)
		var pattern := str(layer.get("pattern", ""))
		var boxes := banner_pattern_boxes(pattern)
		for i in boxes.size():
			var spec: Array = boxes[i]
			var size2: Vector2 = spec[0]
			var offset2: Vector2 = spec[1]
			var draw_color := color
			if pattern == "gradient":
				draw_color = base_color.lerp(color, 0.25 + 0.25 * float(i))
			_box(holder, Vector3(size2.x, size2.y, 0.03),
				Vector3(offset2.x, 1.72 + offset2.y, 0.05 + layer_index * 0.012),
				draw_color, Vector3(0, 0, float(spec[2])))
			# Back face: mirrored so the glyph reads correctly from behind.
			_box(holder, Vector3(size2.x, size2.y, 0.03),
				Vector3(-offset2.x, 1.72 + offset2.y, -0.05 - layer_index * 0.012),
				draw_color, Vector3(0, 0, -float(spec[2])))
		layer_index += 1


func _marker_signature_now() -> String:
	var parts: Array = []
	for cell in content.rails:
		var rail: Dictionary = content.rails[cell]
		parts.append("r%s%s%s%s" % [cell, rail.get("kind", ""),
			rail.get("dir", Vector3i.ZERO), rail.get("powered", true)])
	for cell in content.logic_nodes:
		var node_data: Dictionary = content.logic_nodes[cell]
		parts.append("l%s%s%s" % [cell, node_data.get("kind", ""),
			node_data.get("state", false)])
	for cell in placed_banners:
		parts.append("b%s%s" % [cell, JSON.stringify(placed_banners[cell])])
	parts.sort()
	return ";".join(parts)


func sync_markers(force: bool = false) -> void:
	if content == null:
		return
	if _marker_root == null:
		_marker_root = Node3D.new()
		add_child(_marker_root)
	var signature := _marker_signature_now()
	if not force and signature == _marker_signature:
		return
	_marker_signature = signature
	for child in _marker_root.get_children():
		child.queue_free()
	_glow_nodes.clear()
	var built := 0
	for cell in content.rails:
		if built >= MARKER_CAP:
			break
		_build_rail(cell, content.rails[cell])
		built += 1
	for cell in content.logic_nodes:
		if built >= MARKER_CAP:
			break
		_build_logic(cell, content.logic_nodes[cell])
		built += 1
	for cell in placed_banners:
		if built >= MARKER_CAP:
			break
		_build_banner(cell, placed_banners[cell])
		built += 1


func _build_cart() -> Node3D:
	var holder := Node3D.new()
	var iron := Color(0.42, 0.44, 0.48)
	_box(holder, Vector3(0.85, 0.10, 0.85), Vector3(0, 0.28, 0), iron)
	for side in [-0.39, 0.39]:
		_box(holder, Vector3(0.07, 0.45, 0.85), Vector3(side, 0.52, 0), iron)
		_box(holder, Vector3(0.85, 0.45, 0.07), Vector3(0, 0.52, side), iron)
	_box(holder, Vector3(0.9, 0.07, 0.9), Vector3(0, 0.76, 0),
		Color(0.55, 0.40, 0.24))
	for sx in [-0.3, 0.3]:
		for sz in [-0.3, 0.3]:
			_box(holder, Vector3(0.16, 0.22, 0.16), Vector3(sx, 0.11, sz),
				Color(0.16, 0.16, 0.18))
	add_child(holder)
	return holder


func update_markers(delta: float, ctx: Dictionary) -> void:
	if content == null or not bool(ctx.get("world_active", false)):
		return
	_marker_timer -= delta
	if _marker_timer <= 0.0:
		_marker_timer = 0.25
		sync_markers()
	# Live systems: circuits tick, carts roll.
	_logic_timer -= delta
	if _logic_timer <= 0.0:
		_logic_timer = 0.1
		if not content.logic_nodes.is_empty():
			content.logic_tick()
	for entry in _glow_nodes:
		var power: int = content.logic_power_at(entry["cell"])
		var node: MeshInstance3D = entry["node"]
		var mat := node.material_override as StandardMaterial3D
		var base: Color = entry["base_color"]
		if bool(entry["lamp"]):
			mat.emission_enabled = power > 0
			mat.emission = base
			mat.emission_energy_multiplier = 1.6
			mat.albedo_color = base if power > 0 else base.darkened(0.55)
		else:
			node.scale.y = 0.08 + 0.5 * float(power) / 15.0
			node.position.y = 0.08 + node.scale.y / 2.0
			mat.emission_enabled = power > 0
			mat.emission = base
			mat.emission_energy_multiplier = float(power) / 15.0
			mat.albedo_color = base.lerp(Color(0.25, 0.08, 0.06),
				1.0 - float(power) / 15.0)
	while _cart_nodes.size() < content.carts.size():
		_cart_nodes.append(_build_cart())
	while _cart_nodes.size() > content.carts.size():
		_cart_nodes.pop_back().queue_free()
	for i in content.carts.size():
		content.cart_step(i, delta)
		var cart: Dictionary = content.carts[i]
		var node: Node3D = _cart_nodes[i]
		node.position = cart["pos"]
		var vel: Vector3 = cart["vel"]
		if vel.length() > 0.2:
			node.rotation.y = atan2(vel.x, vel.z)
	for i in range(_fireworks.size() - 1, -1, -1):
		_fireworks[i][1] -= delta
		if _fireworks[i][1] <= 0.0:
			_fireworks[i][0].queue_free()
			_fireworks.remove_at(i)


func launch_firework(firework: Dictionary, at: Vector3) -> void:
	var stars: Array = firework.get("stars", [])
	var color := Color(0.95, 0.35, 0.30)
	if not stars.is_empty():
		color = BANNER_COLOR_VALUES.get(str(stars[0].get("color", "red")), color)
	var particles := CPUParticles3D.new()
	particles.amount = int(firework.get("particle_count", 40))
	particles.lifetime = 1.7
	particles.one_shot = true
	particles.explosiveness = 0.92
	particles.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
	particles.emission_sphere_radius = 0.25
	particles.direction = Vector3.UP
	particles.spread = 180.0
	particles.gravity = Vector3(0, -4.5, 0)
	particles.initial_velocity_min = 6.0
	particles.initial_velocity_max = 10.5
	particles.damping_min = 0.6
	particles.damping_max = 1.2
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.09, 0.09, 0.09)
	mesh.material = _particle_material(Color(color.r, color.g, color.b, 0.95))
	particles.mesh = mesh
	particles.position = at + Vector3(0, float(firework.get("apex_height", 22.0)) * 0.55, 0)
	add_child(particles)
	particles.emitting = true
	_fireworks.append([particles, 2.4])

# ctx: {env, player_pos, weather, biome, time_of_day, hud_visible,
# world_active}.
func tick(delta: float, ctx: Dictionary) -> void:
	refresh_hud(delta, bool(ctx.get("hud_visible", false)))
	update_weather(delta, ctx)
	update_markers(delta, ctx)


static func selftest() -> Array:
	var failures: Array = []
	var content_script: GDScript = load("res://scripts/content_systems.gd")
	var probe: Variant = content_script.new()
	for color_name in probe.BOSS_BAR_COLORS:
		if not BOSS_COLORS.has(color_name):
			failures.append("boss color unmapped: " + str(color_name))
	for color_name in probe.BANNER_COLORS:
		if not BANNER_COLOR_VALUES.has(color_name):
			failures.append("banner color unmapped: " + str(color_name))
	var bars := {"b": {"title": "B", "color": "red", "segments": 0},
		"a": {"title": "A", "color": "blue", "segments": 4}}
	if boss_signature(bars) != boss_signature(bars.duplicate(true)):
		failures.append("boss signature unstable")
	if score_signature("kills", [["sam", 5]]) == score_signature("kills", [["sam", 6]]):
		failures.append("score signature ignores values")
	for biome in probe.BIOME_AMBIENCE:
		var kind := str(probe.BIOME_AMBIENCE[biome]["particles"])
		if kind != "none" and not PARTICLE_SPECS.has(kind):
			failures.append("ambience particles unmapped: " + kind)
		if not FOG_DENSITY.has(biome):
			failures.append("fog density unmapped: " + str(biome))
	if not (fog_density("plains", "storm") > fog_density("plains", "rain")
			and fog_density("plains", "rain") > fog_density("plains", "clear")):
		failures.append("fog density weather ordering wrong")
	if effective_weather("rain", "snow") != "snow":
		failures.append("cold biome rain should fall as snow")
	if effective_weather("storm", "hollow") != "clear":
		failures.append("hollow should not get surface weather")
	for pattern in probe.BANNER_PATTERNS:
		var boxes := banner_pattern_boxes(pattern)
		if boxes.is_empty():
			failures.append("banner pattern has no glyph: " + str(pattern))
		for spec in boxes:
			var offset2: Vector2 = spec[1]
			if absf(offset2.x) > 0.43 or absf(offset2.y) > 0.76:
				failures.append("banner glyph off cloth: " + str(pattern))
	for kind in ["straight", "curve", "slope", "powered", "detector", "activator"]:
		if not RAIL_COLORS.has(kind):
			failures.append("rail kind unmapped: " + kind)
	for kind in ["wire", "repeater", "not", "and", "or", "lever", "lamp", "piston"]:
		if not LOGIC_PLATE_COLORS.has(kind):
			failures.append("logic kind unmapped: " + kind)
	return failures
