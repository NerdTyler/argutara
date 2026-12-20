class_name ItemPickup
extends RefCounted

# Distance item pickup (Tyler ruling, Minecraft-style behavior reference
# only — original code): drops magnetize toward the player inside
# MAGNET_RADIUS, accelerating as they close, and are collected inside
# PICKUP_RADIUS with a synthesized pop. No through-wall magnet: the
# caller supplies a solid-block test and the segment must be clear.
# Player-dropped items (G) wait PLAYER_DROP_DELAY so they are not
# instantly re-collected; world drops (mining/mobs) wait the shorter
# WORLD_DROP_DELAY. A full inventory leaves the drop in the world:
# capacity is INVENTORY_SLOTS stacks of STACK_MAX (the 27-slot grid +
# 9-slot hotbar the UI already draws); pickup takes only what fits,
# merging into the existing stack first, remainder stays as a drop.

const MAGNET_RADIUS := 2.5
const PICKUP_RADIUS := 1.2
const WORLD_DROP_DELAY := 0.5
const PLAYER_DROP_DELAY := 2.0
const STACK_MAX := 64
const INVENTORY_SLOTS := 36

static func can_pickup(age: float, pickup_delay: float) -> bool:
	return age >= pickup_delay

# How many of `item` fit: room left in its existing stack(s) plus any
# free slots. Legacy over-full inventories (gain paths other than
# pickup are uncapped) simply report no free slots.
static func room_for(inventory: Dictionary, item: int) -> int:
	var used_slots := 0
	for held in inventory:
		var count := int(inventory[held])
		if count > 0:
			used_slots += int(ceil(float(count) / STACK_MAX))
	var have := int(inventory.get(item, 0))
	var stack_room := 0
	if have > 0:
		stack_room = int(ceil(float(have) / STACK_MAX)) * STACK_MAX - have
	var free_slots := maxi(0, INVENTORY_SLOTS - used_slots)
	return stack_room + free_slots * STACK_MAX

static func take_amount(inventory: Dictionary, item: int, count: int) -> int:
	return mini(count, room_for(inventory, item))

# Velocity for one magnet step: steer toward the target at a desired
# speed that grows as the drop closes in, so the pull visibly
# accelerates instead of snapping. Outside MAGNET_RADIUS the velocity
# is returned untouched (normal gravity/rest physics applies).
static func magnet_velocity(pos: Vector3, vel: Vector3, target: Vector3,
		delta: float) -> Vector3:
	var to_target := target - pos
	var dist := to_target.length()
	if dist > MAGNET_RADIUS or dist < 0.001:
		return vel
	var closeness := 1.0 - dist / MAGNET_RADIUS # 0 at edge, 1 at player
	var desired := to_target / dist * (2.5 + 6.0 * closeness)
	return vel.move_toward(desired, (18.0 + 30.0 * closeness) * delta)

# Segment clear of solid blocks? Samples every ~0.2 blocks, skipping
# the endpoint cells (the drop may rest against a block, the player
# stands in one). `is_solid` takes a Vector3i cell.
static func has_line_of_sight(from_pos: Vector3, to_pos: Vector3,
		is_solid: Callable) -> bool:
	var dist := from_pos.distance_to(to_pos)
	if dist < 0.001:
		return true
	var from_cell := Vector3i(floori(from_pos.x), floori(from_pos.y), floori(from_pos.z))
	var to_cell := Vector3i(floori(to_pos.x), floori(to_pos.y), floori(to_pos.z))
	var steps := maxi(1, int(ceil(dist / 0.2)))
	for i in range(1, steps):
		var p := from_pos.lerp(to_pos, float(i) / float(steps))
		var cell := Vector3i(floori(p.x), floori(p.y), floori(p.z))
		if cell == from_cell or cell == to_cell:
			continue
		if bool(is_solid.call(cell)):
			return false
	return true

# Pickup pop: synthesized original (no samples, MIT) — a short rising
# sine chirp with a soft click, ~0.09 s. Caller caches the stream.
static func pop_stream() -> AudioStreamWAV:
	var rate := 22050
	var dur := 0.09
	var frames := int(rate * dur)
	var data := PackedByteArray()
	data.resize(frames * 2)
	var phase := 0.0
	for i in frames:
		var t := float(i) / rate
		var freq := lerpf(520.0, 940.0, t / dur)
		phase += TAU * freq / rate
		var env := sin(PI * t / dur)
		var sample := sin(phase) * 0.75 * env
		if i < 64: # soft attack click
			sample += (1.0 - float(i) / 64.0) * 0.18
		var v := clampi(int(sample * 20000.0), -32767, 32767)
		data.encode_s16(i * 2, v)
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = rate
	stream.data = data
	return stream

static func selftest() -> Array:
	var failures: Array = []
	var target := Vector3(0.0, 0.9, 0.0)
	# Magnetize: from inside the radius the drop closes to pickup
	# range quickly, and its speed grows as it approaches.
	var pos := Vector3(2.4, 0.9, 0.0)
	var vel := Vector3.ZERO
	var first_speed := -1.0
	var peak_speed := 0.0
	var steps := 0
	while pos.distance_to(target) > PICKUP_RADIUS and steps < 120:
		vel = magnet_velocity(pos, vel, target, 1.0 / 60.0)
		if first_speed < 0.0:
			first_speed = vel.length()
		peak_speed = maxf(peak_speed, vel.length())
		pos += vel / 60.0
		steps += 1
	if pos.distance_to(target) > PICKUP_RADIUS:
		failures.append("magnet drop never reached pickup radius (dist %.2f)" % pos.distance_to(target))
	if peak_speed <= first_speed + 0.5:
		failures.append("magnet pull did not accelerate (first %.2f peak %.2f)" % [first_speed, peak_speed])
	# Outside the radius: no pull at all.
	var far_vel := magnet_velocity(Vector3(3.0, 0.9, 0.0), Vector3.ZERO, target, 1.0 / 60.0)
	if far_vel != Vector3.ZERO:
		failures.append("magnet pulled from outside radius: %s" % str(far_vel))
	# Line of sight: a solid cell between drop and player blocks the
	# magnet; a clear segment passes.
	var wall := func(cell: Vector3i) -> bool: return cell.x == 1
	if has_line_of_sight(Vector3(2.4, 0.9, 0.5), Vector3(0.5, 0.9, 0.5), wall):
		failures.append("magnet line-of-sight passed through a wall")
	var clear := func(_cell: Vector3i) -> bool: return false
	if not has_line_of_sight(Vector3(2.4, 0.9, 0.5), Vector3(0.5, 0.9, 0.5), clear):
		failures.append("magnet line-of-sight blocked on a clear segment")
	# Pickup delay: G-dropped items wait out PLAYER_DROP_DELAY,
	# world drops only WORLD_DROP_DELAY.
	if can_pickup(0.4, WORLD_DROP_DELAY) or not can_pickup(0.5, WORLD_DROP_DELAY):
		failures.append("world drop pickup delay wrong")
	if can_pickup(0.5, PLAYER_DROP_DELAY) or can_pickup(1.9, PLAYER_DROP_DELAY) \
			or not can_pickup(2.0, PLAYER_DROP_DELAY):
		failures.append("player drop pickup delay wrong (instant re-pickup)")
	# Full inventory: 36 full stacks leave no room for a new item, so
	# the drop stays in the world (take 0).
	var full: Dictionary = {}
	for i in INVENTORY_SLOTS:
		full[1000 + i] = STACK_MAX
	if take_amount(full, 7, 1) != 0:
		failures.append("full inventory still takes a new item")
	# Stack merging: with every slot used but the held stack short,
	# pickup tops that stack up and leaves the remainder behind.
	var merging: Dictionary = {7: STACK_MAX - 4}
	for i in INVENTORY_SLOTS - 1:
		merging[1000 + i] = STACK_MAX
	if room_for(merging, 7) != 4 or take_amount(merging, 7, 10) != 4:
		failures.append("stack-merge room wrong: room %d take %d" % [
			room_for(merging, 7), take_amount(merging, 7, 10)])
	# Free slots take whole stacks; an over-stack count spans slots.
	if take_amount({}, 7, 10) != 10:
		failures.append("empty inventory refused a pickup")
	var spanning: Dictionary = {7: STACK_MAX + 1} # 2 slots, 63 room
	for i in INVENTORY_SLOTS - 2:
		spanning[1000 + i] = STACK_MAX
	if room_for(spanning, 7) != STACK_MAX - 1:
		failures.append("multi-stack room wrong: %d" % room_for(spanning, 7))
	# Pop sound is a real synthesized stream.
	var pop := pop_stream()
	if pop == null or pop.data.size() < 1000 \
			or pop.format != AudioStreamWAV.FORMAT_16_BITS:
		failures.append("pickup pop stream missing/short")
	return failures
