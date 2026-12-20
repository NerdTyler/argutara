class_name Localization
extends RefCounted

# Localization (Tyler): Spanish first, Simplified Chinese zh-CN,
# Traditional zh-TW, community translation data packs (JSON in
# user://lang/<code>.json overriding/extending these tables).
# CJK: Godot default font fallback renders CJK glyphs in UI/chat;
# IME composition is handled by the OS text field on desktop/mobile.

const STRINGS := {
	"en": {"play": "Singleplayer", "party": "Party Modes", "world": "World",
		"inventory": "Inventory & Crafting", "chat": "Chat", "save": "Save World",
		"quit": "Quit Game", "health": "Health", "hunger": "Hunger"},
	"es": {"play": "Un jugador", "party": "Modos de fiesta", "world": "Mundo",
		"inventory": "Inventario y fabricación", "chat": "Chat", "save": "Guardar mundo",
		"quit": "Salir", "health": "Salud", "hunger": "Hambre"},
	"zh-CN": {"play": "单人游戏", "party": "派对模式", "world": "世界",
		"inventory": "物品栏与合成", "chat": "聊天", "save": "保存世界",
		"quit": "退出游戏", "health": "生命", "hunger": "饥饿"},
	"zh-TW": {"play": "單人遊戲", "party": "派對模式", "world": "世界",
		"inventory": "物品欄與合成", "chat": "聊天", "save": "儲存世界",
		"quit": "離開遊戲", "health": "生命", "hunger": "飢餓"},
}
const LANGUAGES := ["en", "es", "zh-CN", "zh-TW"]

static func tr_key(lang: String, key: String) -> String:
	# Community pack override first.
	var pack_path := "user://lang/%s.json" % lang
	if FileAccess.file_exists(pack_path):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(pack_path))
		if typeof(parsed) == TYPE_DICTIONARY and parsed.has(key):
			return str(parsed[key])
	var table: Dictionary = STRINGS.get(lang, STRINGS["en"])
	return str(table.get(key, STRINGS["en"].get(key, key)))
