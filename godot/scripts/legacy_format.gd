class_name LegacyFormat
extends RefCounted

# Legacy Java world export/import: level.dat + Anvil .mca
# palette format, original code for interoperability, no Mojang assets.
# Loss/conversion reports are first-class; unknown blocks placeholder
# with ids preserved in a sidecar.

const DATA_VERSION := 3465 # 1.20.1-era palette format

# Argutus block id -> legacy block name (closest equivalent).
const TO_MC := {
	1: "minecraft:grass_block", 2: "minecraft:dirt", 3: "minecraft:stone",
	4: "minecraft:spruce_log", 5: "minecraft:spruce_leaves",
	6: "minecraft:sand", 7: "minecraft:spruce_planks",
	8: "minecraft:magma_block", 9: "minecraft:cobblestone",
	10: "minecraft:crafting_table", 11: "minecraft:furnace",
	12: "minecraft:snow_block", 13: "minecraft:mud",
	14: "minecraft:terracotta", 15: "minecraft:gravel",
	16: "minecraft:dark_oak_log", 17: "minecraft:dark_oak_leaves",
	18: "minecraft:dead_bush", 19: "minecraft:coal_ore",
	20: "minecraft:copper_ore", 21: "minecraft:iron_ore",
	22: "minecraft:gold_ore", 23: "minecraft:diamond_ore",
	24: "minecraft:bedrock", 25: "minecraft:calcite",
	26: "minecraft:smooth_sandstone", 27: "minecraft:mossy_cobblestone",
	28: "minecraft:deepslate", 29: "minecraft:oak_log",
	30: "minecraft:oak_leaves", 31: "minecraft:spruce_leaves",
	32: "minecraft:farmland", 33: "minecraft:podzol",
	34: "minecraft:enchanting_table", 35: "minecraft:beacon",
	36: "minecraft:brewing_stand", 37: "minecraft:grass_block",
	73: "minecraft:chest", 74: "minecraft:stone_bricks",
	75: "minecraft:mossy_stone_bricks", 76: "minecraft:glass",
	77: "minecraft:lantern", 78: "minecraft:dark_oak_planks",
	79: "minecraft:dirt_path", 80: "minecraft:spawner",
	81: "minecraft:red_bed", 82: "minecraft:bookshelf",
	83: "minecraft:spruce_fence", 84: "minecraft:blast_furnace",
	85: "minecraft:redstone_block", 86: "minecraft:piston",
	87: "minecraft:dispenser", 88: "minecraft:smoker",
	89: "minecraft:brewing_stand", 90: "minecraft:dispenser",
	91: "minecraft:rail", 92: "minecraft:beacon",
	93: "minecraft:furnace", 94: "minecraft:reinforced_deepslate",
	95: "minecraft:water", 96: "minecraft:lava", 97: "minecraft:ice",
	98: "minecraft:kelp", 99: "minecraft:fire_coral_block",
	254: "minecraft:oak_sign", 255: "minecraft:bedrock",
}

static func mc_name(block: int) -> String:
	if TO_MC.has(block):
		return TO_MC[block]
	if block >= 40 and block <= 72:
		return "minecraft:wheat" # crops, lossy
	if block >= 110 and block < 182:
		return "minecraft:stone_bricks" # variants, lossy (material in report)
	if block >= 182 and block < 246:
		return "minecraft:white_wool" # dyed, lossy
	if block >= 246 and block < 254:
		return "minecraft:polished_andesite"
	return "minecraft:air"

static func from_mc(name: String) -> int:
	for id in TO_MC:
		if TO_MC[id] == name:
			return id
	return -1

static func loss_report(edits: Dictionary, extras: Dictionary = {}) -> Array:
	var lines: Array = []
	var counts := {"crops": 0, "variants": 0, "dyed": 0, "machines": 0,
		"sorcery": 0, "unknown": 0}
	for pos in edits:
		var block: int = edits[pos]
		if block >= 40 and block <= 72:
			counts["crops"] += 1
		elif block >= 110 and block < 182:
			counts["variants"] += 1
		elif block >= 182 and block < 246:
			counts["dyed"] += 1
		elif block >= 84 and block <= 94:
			counts["machines"] += 1
		elif block in [33, 34, 35, 36, 37]:
			counts["sorcery"] += 1
		elif block > 254:
			counts["unknown"] += 1
	lines.append("Sorcery/corruption blocks mapped lossily: %d (Blight/Hollowing/research do not export)" % counts["sorcery"])
	lines.append("Machines mapped to nearest blocks: %d (power/automation do not export)" % counts["machines"])
	lines.append("Crops -> wheat: %d; variants -> material cube: %d; dyed -> white wool: %d" % [
		counts["crops"], counts["variants"], counts["dyed"]])
	lines.append("Unknown/modded blocks -> bedrock placeholder: %d" % counts["unknown"])
	lines.append("Factions/claims, economy, Nostr identity/permissions, custom mobs/NPCs, inventory: do not export")
	if extras.has("corruption_chunks"):
		lines.append("Corrupted chunks: %d" % int(extras["corruption_chunks"]))
	return lines

# --- NBT writer/reader (big-endian, gzip for level.dat) ---
class NbtWriter:
	var buf := PackedByteArray()
	func u8(v: int) -> void: buf.append(v & 0xff)
	func i16(v: int) -> void:
		buf.append((v >> 8) & 0xff); buf.append(v & 0xff)
	func i32(v: int) -> void:
		for shift in [24, 16, 8, 0]:
			buf.append((v >> shift) & 0xff)
	func i64(v: int) -> void:
		for shift in [56, 48, 40, 32, 24, 16, 8, 0]:
			buf.append((v >> shift) & 0xff)
	func string(v: String) -> void:
		var bytes := v.to_utf8_buffer()
		i16(bytes.size())
		buf.append_array(bytes)
	func tag_string(name: String, v: String) -> void:
		u8(8); string(name); string(v)
	func tag_int(name: String, v: int) -> void:
		u8(3); string(name); i32(v)
	func tag_long(name: String, v: int) -> void:
		u8(4); string(name); i64(v)
	func tag_byte(name: String, v: int) -> void:
		u8(1); string(name); u8(v)

static func chunk_nbt(cx: int, cz: int, edits: Dictionary) -> PackedByteArray:
	var w := NbtWriter.new()
	w.u8(10); w.string("") # root compound
	w.tag_int("DataVersion", DATA_VERSION)
	w.tag_int("xPos", cx)
	w.tag_int("zPos", cz)
	w.tag_int("yPos", 0)
	w.tag_string("Status", "minecraft:full")
	# sections list
	w.u8(9); w.string("sections"); w.u8(10); w.i32(4)
	for section_y in 4:
		w.tag_byte("Y", section_y)
		# palette for this section
		var palette: Array[String] = ["minecraft:air"]
		var indices: Array[int] = []
		indices.resize(4096)
		for y in 16:
			for z in 16:
				for x in 16:
					var pos := Vector3i(cx * 16 + x, section_y * 16 + y, cz * 16 + z)
					var name := mc_name(int(edits.get(pos, 0)))
					var idx := palette.find(name)
					if idx < 0:
						palette.append(name)
						idx = palette.size() - 1
					indices[(y * 16 + z) * 16 + x] = idx
		w.u8(10); w.string("block_states")
		w.u8(9); w.string("palette"); w.u8(10); w.i32(palette.size())
		for name in palette:
			w.tag_string("Name", name)
			w.u8(0)
		if palette.size() > 1:
			var bits := maxi(4, int(ceil(log(palette.size()) / log(2))))
			var per_long := 64 / bits
			var longs := int(ceil(4096.0 / per_long))
			w.u8(12); w.string("data"); w.i32(longs)
			for li in longs:
				var value := 0
				for k in per_long:
					var ii := li * per_long + k
					if ii < 4096:
						value |= indices[ii] << (k * bits)
				w.i64(value)
		w.u8(0) # end block_states
		w.u8(0) # end section
	w.u8(0) # end root
	return w.buf

static func export_world(edits: Dictionary, seed_value: int,
		world_name: String, out_dir: String) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(out_dir + "/region")
	# level.dat (gzipped NBT)
	var w := NbtWriter.new()
	w.u8(10); w.string("")
	w.u8(10); w.string("Data")
	w.tag_string("LevelName", world_name)
	w.tag_int("DataVersion", DATA_VERSION)
	w.tag_int("SpawnX", 8); w.tag_int("SpawnY", 40); w.tag_int("SpawnZ", 8)
	w.tag_long("RandomSeed", seed_value)
	w.tag_int("GameType", 0)
	w.u8(0); w.u8(0)
	var level_file := FileAccess.open(out_dir + "/level.dat", FileAccess.WRITE)
	level_file.store_buffer(w.buf.compress(FileAccess.COMPRESSION_GZIP))
	level_file.close()
	# Region file with chunks covering edits (r.0.0 + neighbors as needed)
	var chunks: Dictionary = {}
	for pos: Vector3i in edits:
		chunks[Vector2i(floori(pos.x / 16.0), floori(pos.z / 16.0))] = true
	if chunks.is_empty():
		chunks[Vector2i.ZERO] = true
	var regions: Dictionary = {}
	for chunk: Vector2i in chunks:
		var region := Vector2i(floori(chunk.x / 32.0), floori(chunk.y / 32.0))
		if not regions.has(region):
			regions[region] = []
		regions[region].append(chunk)
	for region: Vector2i in regions:
		var header := PackedByteArray()
		header.resize(8192)
		var body := PackedByteArray()
		var sector := 2
		for chunk: Vector2i in regions[region]:
			var nbt := chunk_nbt(chunk.x, chunk.y, edits)
			var compressed := nbt.compress(FileAccess.COMPRESSION_DEFLATE)
			var record := PackedByteArray()
			var length := compressed.size() + 1
			for shift in [24, 16, 8, 0]:
				record.append((length >> shift) & 0xff)
			record.append(2) # zlib
			record.append_array(compressed)
			var sectors := int(ceil(record.size() / 4096.0))
			record.resize(sectors * 4096)
			var local_x := chunk.x - region.x * 32
			var local_z := chunk.y - region.y * 32
			var header_idx := (local_z * 32 + local_x) * 4
			header[header_idx] = (sector >> 16) & 0xff
			header[header_idx + 1] = (sector >> 8) & 0xff
			header[header_idx + 2] = sector & 0xff
			header[header_idx + 3] = sectors
			body.append_array(record)
			sector += sectors
		var path := "%s/region/r.%d.%d.mca" % [out_dir, region.x, region.y]
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_buffer(header)
		f.store_buffer(body)
		f.close()
	return {"chunks": chunks.size(), "loss": loss_report(edits),
		"path": out_dir}

class NbtReader:
	var buf: PackedByteArray
	var pos := 0
	func _init(data: PackedByteArray) -> void:
		buf = data
	func u8() -> int:
		var v := buf[pos]; pos += 1; return v
	func i16() -> int:
		var v := (buf[pos] << 8) | buf[pos + 1]; pos += 2
		return v - 65536 if v > 32767 else v
	func i32() -> int:
		var v := 0
		for i in 4:
			v = (v << 8) | buf[pos]; pos += 1
		return v - 4294967296 if v > 2147483647 else v
	func i64() -> int:
		var v := 0
		for i in 8:
			v = (v << 8) | buf[pos]; pos += 1
		return v
	func string() -> String:
		var length := i16()
		var bytes := buf.slice(pos, pos + length)
		pos += length
		return bytes.get_string_from_utf8()
	func payload(tag: int) -> Variant:
		match tag:
			0: return null
			1: return u8()
			2: return i16()
			3: return i32()
			4: return i64()
			5:
				pos += 4; return 0.0
			6:
				pos += 8; return 0.0
			7:
				var n := i32(); var b := buf.slice(pos, pos + n); pos += n; return b
			8: return string()
			9:
				var item_tag := u8()
				var n := i32()
				var list: Array = []
				for i in n:
					list.append(payload(item_tag))
				return list
			10:
				var dict := {}
				while true:
					var child_tag := u8()
					if child_tag == 0:
						break
					var child_name := string()
					dict[child_name] = payload(child_tag)
				return dict
			11:
				var n := i32(); var arr: Array = []
				for i in n: arr.append(i32())
				return arr
			12:
				var n := i32(); var arr: Array = []
				for i in n: arr.append(i64())
				return arr
		return null
	func root() -> Dictionary:
		var tag := u8()
		if tag != 10:
			return {}
		string()
		return payload(10)

static func import_world(dir: String) -> Dictionary:
	var edits: Dictionary = {}
	var unknown: Dictionary = {}
	var report: Array = []
	var mapped := 0
	var region_dir := DirAccess.open(dir + "/region")
	if region_dir == null:
		return {"error": "no region folder", "edits": edits, "report": report}
	for file_name in region_dir.get_files():
		if not file_name.ends_with(".mca"):
			continue
		var data := FileAccess.get_file_as_bytes(dir + "/region/" + file_name)
		if data.size() < 8192:
			continue
		for i in 1024:
			var offset := (data[i * 4] << 16) | (data[i * 4 + 1] << 8) | data[i * 4 + 2]
			if offset == 0:
				continue
			var start := offset * 4096
			if start + 5 > data.size():
				continue
			var length := (data[start] << 24) | (data[start + 1] << 16) \
				| (data[start + 2] << 8) | data[start + 3]
			var compression := data[start + 4]
			var payload := data.slice(start + 5, start + 4 + length)
			var nbt_data: PackedByteArray
			if compression == 2:
				nbt_data = payload.decompress_dynamic(-1, FileAccess.COMPRESSION_DEFLATE)
			elif compression == 1:
				nbt_data = payload.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
			else:
				continue
			var chunk: Dictionary = NbtReader.new(nbt_data).root()
			var cx := int(chunk.get("xPos", 0))
			var cz := int(chunk.get("zPos", 0))
			for section in chunk.get("sections", []):
				var section_y := int(section.get("Y", 0))
				var states: Dictionary = section.get("block_states", {})
				var palette: Array = states.get("palette", [])
				if palette.is_empty():
					continue
				var names: Array[String] = []
				for entry in palette:
					names.append(str(entry.get("Name", "minecraft:air")))
				var longs: Array = states.get("data", [])
				var bits := maxi(4, int(ceil(log(maxi(names.size(), 2)) / log(2))))
				var per_long := 64 / bits
				var mask := (1 << bits) - 1
				for index in 4096:
					var palette_idx := 0
					if not longs.is_empty():
						var li := index / per_long
						var shift := (index % per_long) * bits
						if li < longs.size():
							palette_idx = (int(longs[li]) >> shift) & mask
					if palette_idx >= names.size():
						continue
					var name := names[palette_idx]
					if name == "minecraft:air":
						continue
					var x := index % 16
					var z := (index / 16) % 16
					var y := index / 256
					var pos := Vector3i(cx * 16 + x, section_y * 16 + y, cz * 16 + z)
					var block := from_mc(name)
					if block < 0:
						unknown[pos] = name
						edits[pos] = 255 # error placeholder, id in sidecar
					else:
						edits[pos] = block
						mapped += 1
	report.append("Blocks mapped: %d" % mapped)
	report.append("Unknown/modded placeholdered: %d (ids preserved in sidecar)" % unknown.size())
	report.append("Entities, redstone states, block entities: dropped (not imported)")
	return {"edits": edits, "unknown": unknown, "report": report}
