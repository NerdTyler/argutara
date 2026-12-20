class_name LocalizationTables
extends RefCounted

## Complete parallel localization tables for Argutara (en / es / zh).
## MIT-licensed, clean-room, original dark fantasy terminology.
## Hermetic: zero disk/network I/O in lookups or selftest().

const DEFAULT_LOCALE: String = "en"
const SUPPORTED_LOCALES: Array[String] = ["en", "es", "zh"]

const LOCALE_LABELS: Dictionary = {
	"en": "English",
	"es": "Español",
	"zh": "简体中文",
}

const TABLES: Dictionary = {
	"en": {
		# Core HUD
		"hud.health": "Health: {current}/{max}",
		"hud.stamina": "Stamina: {current}/{max}",
		"hud.sorcery": "Sorcery: {current}/{max}",
		"hud.runewire_charge": "Runewire Charge: {pct}%",
		"hud.coords": "X:{x} Y:{y} Z:{z}",
		"hud.realm_label": "Realm: {realm}",
		"hud.biome_label": "Biome: {biome}",
		"hud.day_cycle": "Day {day} · {phase}",
		"hud.drop_prompt": "Press {key} to drop {item}",
		"hud.grave_compass": "Grave-token {dist}m away ({dir})",
		"hud.coin_balance": "Coin: {amount}",
		"hud.treasury_status": "Treasury: {amount}",
		"hud.director_off": "Director Auto-Run: OFF",
		"hud.director_on": "Director Auto-Run: ON",

		# Menus & Settings
		"menu.play": "Enter The Realm",
		"menu.resume": "Resume",
		"menu.save": "Save World",
		"menu.settings": "Settings",
		"menu.language": "Language",
		"menu.language_hint": "Select display language (fallback: English)",
		"menu.accessibility": "Accessibility",
		"menu.controls": "Controls",
		"menu.audio": "Audio",
		"menu.video": "Video",
		"menu.quit": "Quit to Title",
		"menu.director_toggle": "Director Auto-Run (default OFF)",
		"menu.cjk_font_notice": "CJK glyphs require OFL font pack (UI-04)",

		# Controls (KBM + Controller Parity, Drop = G)
		"ctrl.drop_item": "Drop Item (G)",
		"ctrl.drop_binding": "Drop: [{kbm}] / [{pad}]",
		"ctrl.interact": "Interact: [{kbm}] / [{pad}]",
		"ctrl.attack": "Strike: [{kbm}] / [{pad}]",
		"ctrl.place": "Place Block: [{kbm}] / [{pad}]",
		"ctrl.break": "Break Block: [{kbm}] / [{pad}]",
		"ctrl.inventory": "Satchel: [{kbm}] / [{pad}]",
		"ctrl.sprint": "Sprint: [{kbm}] / [{pad}]",
		"ctrl.crouch": "Crouch: [{kbm}] / [{pad}]",
		"ctrl.jump": "Jump: [{kbm}] / [{pad}]",
		"ctrl.pause": "Menu: [{kbm}] / [{pad}]",
		"ctrl.swap_hotbar": "Hotbar: Scroll / LB·RB",

		# Dark Fantasy World & Entities
		"realm.the_realm": "The Realm",
		"realm.emberdeep": "Emberdeep",
		"realm.the_hollow": "The Hollow",
		"entity.husk": "Husk",
		"entity.bone_archer": "Bone archer",
		"entity.hollow_walker": "Hollow-walker",
		"magic.sorcery": "Sorcery",
		"magic.runewire": "Runewire",
		"structure.shrine_of_dominion": "Shrine of dominion",
		"item.grave_token": "Grave-token",
		"material.embersteel": "Embersteel",
		"material.voidglass": "Voidglass",

		# Factions, Governments & Uniform Taxes
		"gov.header": "Government: {type}",
		"gov.tax_rate": "Uniform Tax Rate: {rate}%",
		"gov.tax_collected": "Tax collected: {amount} coin to {treasury}",
		"gov.no_burned_money": "No coin is ever destroyed; unrouted tax enters escrow.",
		"gov.escrow_held": "Treasury missing — {amount} coin held safely in escrow.",
		"gov.type.monarchy": "Monarchy",
		"gov.type.republic": "Republic",
		"gov.type.theocracy": "Theocracy",
		"gov.type.guild_council": "Guild Council",
		"gov.type.oligarchy": "Oligarchy",
		"gov.type.feudal": "Feudal Compact",
		"gov.type.commune": "Commune",
		"gov.type.technocracy": "Technocracy",
		"gov.type.triarchy": "Triarchy",
		"gov.type.merchant_league": "Merchant League",
		"gov.type.magocracy": "Magocracy",
		"gov.type.anarchy_compact": "Free Compact",

		# Claim Protection
		"claim.entered": "Entered claim: {name} ({faction})",
		"claim.exited": "Left claim: {name} — open frontier",
		"claim.inside_protected": "Inside protected claim ({name})",
		"claim.outside_frontier": "Unclaimed frontier",
		"claim.denied_break": "Cannot break blocks inside {name}.",
		"claim.denied_place": "Cannot place blocks inside {name}.",
		"claim.denied_interact": "Shrine of dominion denies access in {name}.",
		"claim.granted": "Build permission granted in {name}.",
		"claim.shrine_active": "Shrine of dominion active · Radius: {radius}m",

		# Company Shops
		"shop.open": "{shop} is open",
		"shop.closed": "{shop} is closed until {hour}:00",
		"shop.buy_ok": "Bought {qty}x {item} for {price} coin.",
		"shop.sell_ok": "Sold {qty}x {item} for {price} coin.",
		"shop.insufficient_coin": "Need {price} coin (have {balance}).",
		"shop.out_of_stock": "{item} is currently out of stock.",
		"shop.stock_count": "Stock: {qty}",
		"shop.escrow_safe": "Order funds held in escrow until handoff.",

		# Market Stalls
		"market.lease_active": "Stall #{id} leased until Day {day}",
		"market.lease_expired": "Stall #{id} lease expired.",
		"market.escrow_refund": "Returned {amount} escrow coin for Stall #{id} (zero burned).",
		"market.renew_ok": "Renewed Stall #{id} for {days} days ({price} coin).",
		"market.owner": "Proprietor: {owner}",

		# Citizen Schedules
		"citizen.phase.morning": "Morning",
		"citizen.phase.midday": "Midday",
		"citizen.phase.evening": "Evening",
		"citizen.phase.night": "Night",
		"citizen.act.work": "{name} is working at {site}.",
		"citizen.act.trade": "{name} is tending a market stall.",
		"citizen.act.patrol": "{name} is patrolling {site}.",
		"citizen.act.rest": "{name} is resting indoors.",
		"citizen.act.shelter": "{name} is sheltering from The Hollow.",

		# Content Packs & Loot Rarities
		"loot.pack_loaded": "Content pack loaded: {pack} ({count} entries)",
		"loot.rarity.common": "Common",
		"loot.rarity.uncommon": "Uncommon",
		"loot.rarity.rare": "Rare",
		"loot.rarity.relic": "Relic",
		"loot.rarity.voidforged": "Voidforged",
		"loot.drop_notice": "Recovered [{rarity}] {item} x{qty}",

		# Party Modes (Spleef, Parkour, Tower Defense — Standard Waves Only)
		"party.mode.spleef": "Spleef",
		"party.mode.parkour": "Parkour",
		"party.mode.tower_defense": "Tower Defense",
		"party.spleef.round_start": "Spleef Round {round} started! Stay aloft.",
		"party.spleef.eliminated": "{player} fell into the pit and is eliminated.",
		"party.spleef.rematch": "Rematch queued for {count} players.",
		"party.parkour.checkpoint": "Checkpoint {idx}/{total} · Split: {time}s",
		"party.parkour.finish": "{player} finished in {time}s (Best: {best}s)",
		"party.td.wave_start": "Wave {wave}/{total} approaching from The Hollow!",
		"party.td.wave_clear": "Wave {wave} cleared! Standard bounty: {amount} coin.",
		"party.td.tower_refund": "Sold {tower} — refunded {amount} coin (zero burned).",

		# Accessibility & Toasts
		"a11y.subtitles": "Subtitles: {state}",
		"a11y.high_contrast": "High Contrast: {state}",
		"a11y.colorblind": "Palette Assist: {mode}",
		"a11y.font_scale": "UI Text Scale: {pct}%",
		"a11y.screen_reader": "Screen Reader Cues: {state}",
		"toast.saved": "World saved.",
		"toast.language_changed": "Language set to {locale}.",
		"toast.error": "Action failed: {reason}",
		"toast.offline_mode": "Running offline with local realm state.",

		# Grave-token Death Loot Notices (Zero Decay)
		"death.fallen": "You fell at X:{x} Y:{y} Z:{z}.",
		"death.grave_created": "Grave-token bound with {count} items — zero item decay.",
		"death.grave_recovered": "Grave-token claimed! Restored {count} items intact.",
		"death.no_decay_hint": "Items inside a Grave-token never degenerate over time.",

		# Slash Commands
		"cmd.help": "/help — Show available commands",
		"cmd.claim": "/claim — Inspect or manage Shrine of dominion claims",
		"cmd.shop": "/shop — Browse nearby company shops",
		"cmd.market": "/market — Inspect or renew market stalls",
		"cmd.tax": "/tax — View uniform tax rate and treasury",
		"cmd.lang": "/lang <code> — Switch language (en, es, zh)",
		"cmd.party": "/party <mode> — Start Spleef, Parkour, or Tower Defense",
	},
	"es": {
		# Core HUD
		"hud.health": "Salud: {current}/{max}",
		"hud.stamina": "Resistencia: {current}/{max}",
		"hud.sorcery": "Hechicería: {current}/{max}",
		"hud.runewire_charge": "Carga de hilorrúnico: {pct}%",
		"hud.coords": "X:{x} Y:{y} Z:{z}",
		"hud.realm_label": "Reino: {realm}",
		"hud.biome_label": "Bioma: {biome}",
		"hud.day_cycle": "Día {day} · {phase}",
		"hud.drop_prompt": "Pulsa {key} para soltar {item}",
		"hud.grave_compass": "Ficha funeraria a {dist}m ({dir})",
		"hud.coin_balance": "Monedas: {amount}",
		"hud.treasury_status": "Tesorería: {amount}",
		"hud.director_off": "Director automático: NO",
		"hud.director_on": "Director automático: SÍ",

		# Menus & Settings
		"menu.play": "Entrar en El Reino",
		"menu.resume": "Continuar",
		"menu.save": "Guardar mundo",
		"menu.settings": "Ajustes",
		"menu.language": "Idioma",
		"menu.language_hint": "Elige el idioma de pantalla (respaldo: inglés)",
		"menu.accessibility": "Accesibilidad",
		"menu.controls": "Controles",
		"menu.audio": "Audio",
		"menu.video": "Vídeo",
		"menu.quit": "Volver al título",
		"menu.director_toggle": "Director automático (desactivado por defecto)",
		"menu.cjk_font_notice": "Los glifos CJK requieren el paquete tipográfico OFL (UI-04)",

		# Controls (KBM + Controller Parity, Drop = G)
		"ctrl.drop_item": "Soltar objeto (G)",
		"ctrl.drop_binding": "Soltar: [{kbm}] / [{pad}]",
		"ctrl.interact": "Interactuar: [{kbm}] / [{pad}]",
		"ctrl.attack": "Golpear: [{kbm}] / [{pad}]",
		"ctrl.place": "Colocar bloque: [{kbm}] / [{pad}]",
		"ctrl.break": "Romper bloque: [{kbm}] / [{pad}]",
		"ctrl.inventory": "Alforja: [{kbm}] / [{pad}]",
		"ctrl.sprint": "Correr: [{kbm}] / [{pad}]",
		"ctrl.crouch": "Agacharse: [{kbm}] / [{pad}]",
		"ctrl.jump": "Saltar: [{kbm}] / [{pad}]",
		"ctrl.pause": "Menú: [{kbm}] / [{pad}]",
		"ctrl.swap_hotbar": "Barra rápida: Rueda / LB·RB",

		# Dark Fantasy World & Entities
		"realm.the_realm": "El Reino",
		"realm.emberdeep": "Brasahonda",
		"realm.the_hollow": "La Hondonada",
		"entity.husk": "Cáscara",
		"entity.bone_archer": "Arquero óseo",
		"entity.hollow_walker": "Errante hueco",
		"magic.sorcery": "Hechicería",
		"magic.runewire": "Hilorrúnico",
		"structure.shrine_of_dominion": "Santuario de dominio",
		"item.grave_token": "Ficha funeraria",
		"material.embersteel": "Acero de brasa",
		"material.voidglass": "Cristal del vacío",

		# Factions, Governments & Uniform Taxes
		"gov.header": "Gobierno: {type}",
		"gov.tax_rate": "Tasa impositiva uniforme: {rate}%",
		"gov.tax_collected": "Impuesto recaudado: {amount} monedas a {treasury}",
		"gov.no_burned_money": "Nunca se destruye dinero; el impuesto sin destino pasa a custodia.",
		"gov.escrow_held": "Falta tesorería: {amount} monedas guardadas en custodia.",
		"gov.type.monarchy": "Monarquía",
		"gov.type.republic": "República",
		"gov.type.theocracy": "Teocracia",
		"gov.type.guild_council": "Consejo gremial",
		"gov.type.oligarchy": "Oligarquía",
		"gov.type.feudal": "Pacto feudal",
		"gov.type.commune": "Comuna",
		"gov.type.technocracy": "Tecnocracia",
		"gov.type.triarchy": "Triarquía",
		"gov.type.merchant_league": "Liga mercantil",
		"gov.type.magocracy": "Magocracia",
		"gov.type.anarchy_compact": "Pacto libre",

		# Claim Protection
		"claim.entered": "Entraste al territorio: {name} ({faction})",
		"claim.exited": "Saliste de {name} — frontera abierta",
		"claim.inside_protected": "Dentro de territorio protegido ({name})",
		"claim.outside_frontier": "Frontera sin reclamar",
		"claim.denied_break": "No puedes romper bloques dentro de {name}.",
		"claim.denied_place": "No puedes colocar bloques dentro de {name}.",
		"claim.denied_interact": "El Santuario de dominio niega el acceso en {name}.",
		"claim.granted": "Permiso de construcción concedido en {name}.",
		"claim.shrine_active": "Santuario de dominio activo · Radio: {radius}m",

		# Company Shops
		"shop.open": "{shop} está abierto",
		"shop.closed": "{shop} está cerrado hasta las {hour}:00",
		"shop.buy_ok": "Compraste {qty}x {item} por {price} monedas.",
		"shop.sell_ok": "Vendiste {qty}x {item} por {price} monedas.",
		"shop.insufficient_coin": "Necesitas {price} monedas (tienes {balance}).",
		"shop.out_of_stock": "{item} está agotado actualmente.",
		"shop.stock_count": "Existencias: {qty}",
		"shop.escrow_safe": "Fondos del pedido protegidos en custodia hasta la entrega.",

		# Market Stalls
		"market.lease_active": "Puesto #{id} alquilado hasta el día {day}",
		"market.lease_expired": "El alquiler del puesto #{id} ha vencido.",
		"market.escrow_refund": "Devueltas {amount} monedas en custodia del puesto #{id} (cero destruido).",
		"market.renew_ok": "Puesto #{id} renovado por {days} días ({price} monedas).",
		"market.owner": "Propietario: {owner}",

		# Citizen Schedules
		"citizen.phase.morning": "Mañana",
		"citizen.phase.midday": "Mediodía",
		"citizen.phase.evening": "Tarde",
		"citizen.phase.night": "Noche",
		"citizen.act.work": "{name} trabaja en {site}.",
		"citizen.act.trade": "{name} atiende un puesto del mercado.",
		"citizen.act.patrol": "{name} patrulla {site}.",
		"citizen.act.rest": "{name} descansa bajo techo.",
		"citizen.act.shelter": "{name} se refugia de La Hondonada.",

		# Content Packs & Loot Rarities
		"loot.pack_loaded": "Paquete cargado: {pack} ({count} entradas)",
		"loot.rarity.common": "Común",
		"loot.rarity.uncommon": "Poco común",
		"loot.rarity.rare": "Raro",
		"loot.rarity.relic": "Reliquia",
		"loot.rarity.voidforged": "Forjado en el vacío",
		"loot.drop_notice": "Recuperado [{rarity}] {item} x{qty}",

		# Party Modes (Spleef, Parkour, Tower Defense — Standard Waves Only)
		"party.mode.spleef": "Spleef",
		"party.mode.parkour": "Parkour",
		"party.mode.tower_defense": "Defensa de torres",
		"party.spleef.round_start": "¡Comienza la ronda {round} de Spleef! No caigas.",
		"party.spleef.eliminated": "{player} cayó al foso y quedó eliminado.",
		"party.spleef.rematch": "Revancha en cola para {count} jugadores.",
		"party.parkour.checkpoint": "Control {idx}/{total} · Parcial: {time}s",
		"party.parkour.finish": "{player} terminó en {time}s (Mejor: {best}s)",
		"party.td.wave_start": "¡Oleada {wave}/{total} acercándose desde La Hondonada!",
		"party.td.wave_clear": "¡Oleada {wave} despejada! Recompensa estándar: {amount} monedas.",
		"party.td.tower_refund": "Vendiste {tower} — reembolsadas {amount} monedas (cero destruido).",

		# Accessibility & Toasts
		"a11y.subtitles": "Subtítulos: {state}",
		"a11y.high_contrast": "Alto contraste: {state}",
		"a11y.colorblind": "Asistencia de paleta: {mode}",
		"a11y.font_scale": "Escala de texto: {pct}%",
		"a11y.screen_reader": "Avisos de lector de pantalla: {state}",
		"toast.saved": "Mundo guardado.",
		"toast.language_changed": "Idioma cambiado a {locale}.",
		"toast.error": "Acción fallida: {reason}",
		"toast.offline_mode": "Ejecutando sin conexión con estado local.",

		# Grave-token Death Loot Notices (Zero Decay)
		"death.fallen": "Caíste en X:{x} Y:{y} Z:{z}.",
		"death.grave_created": "Ficha funeraria vinculada con {count} objetos — sin deterioro.",
		"death.grave_recovered": "¡Ficha funeraria recuperada! {count} objetos intactos.",
		"death.no_decay_hint": "Los objetos de una Ficha funeraria nunca se degradan.",

		# Slash Commands
		"cmd.help": "/help — Muestra los comandos disponibles",
		"cmd.claim": "/claim — Consulta o gestiona territorios del Santuario de dominio",
		"cmd.shop": "/shop — Explora tiendas de compañía cercanas",
		"cmd.market": "/market — Consulta o renueva puestos del mercado",
		"cmd.tax": "/tax — Consulta la tasa impositiva uniforme y tesorería",
		"cmd.lang": "/lang <code> — Cambia el idioma (en, es, zh)",
		"cmd.party": "/party <mode> — Inicia Spleef, Parkour o Defensa de torres",
	},
	"zh": {
		# Core HUD
		"hud.health": "生命值：{current}/{max}",
		"hud.stamina": "耐力：{current}/{max}",
		"hud.sorcery": "巫术：{current}/{max}",
		"hud.runewire_charge": "符文线充能：{pct}%",
		"hud.coords": "X:{x} Y:{y} Z:{z}",
		"hud.realm_label": "境域：{realm}",
		"hud.biome_label": "群系：{biome}",
		"hud.day_cycle": "第 {day} 天 · {phase}",
		"hud.drop_prompt": "按 {key} 丢弃 {item}",
		"hud.grave_compass": "墓印距离 {dist}米（{dir}）",
		"hud.coin_balance": "金币：{amount}",
		"hud.treasury_status": "国库：{amount}",
		"hud.director_off": "导演自动运行：关",
		"hud.director_on": "导演自动运行：开",

		# Menus & Settings
		"menu.play": "进入境域",
		"menu.resume": "继续",
		"menu.save": "保存世界",
		"menu.settings": "设置",
		"menu.language": "语言",
		"menu.language_hint": "选择显示语言（回退：英语）",
		"menu.accessibility": "无障碍",
		"menu.controls": "操作",
		"menu.audio": "音频",
		"menu.video": "画面",
		"menu.quit": "返回标题",
		"menu.director_toggle": "导演自动运行（默认关闭）",
		"menu.cjk_font_notice": "中日韩字形需要 OFL 字体包（UI-04）",

		# Controls (KBM + Controller Parity, Drop = G)
		"ctrl.drop_item": "丢弃物品 (G)",
		"ctrl.drop_binding": "丢弃：[{kbm}] / [{pad}]",
		"ctrl.interact": "交互：[{kbm}] / [{pad}]",
		"ctrl.attack": "攻击：[{kbm}] / [{pad}]",
		"ctrl.place": "放置方块：[{kbm}] / [{pad}]",
		"ctrl.break": "破坏方块：[{kbm}] / [{pad}]",
		"ctrl.inventory": "背包：[{kbm}] / [{pad}]",
		"ctrl.sprint": "疾跑：[{kbm}] / [{pad}]",
		"ctrl.crouch": "潜行：[{kbm}] / [{pad}]",
		"ctrl.jump": "跳跃：[{kbm}] / [{pad}]",
		"ctrl.pause": "菜单：[{kbm}] / [{pad}]",
		"ctrl.swap_hotbar": "快捷栏：滚轮 / LB·RB",

		# Dark Fantasy World & Entities
		"realm.the_realm": "境域",
		"realm.emberdeep": "余烬深渊",
		"realm.the_hollow": "虚谷",
		"entity.husk": "枯壳",
		"entity.bone_archer": "白骨射手",
		"entity.hollow_walker": "虚谷行者",
		"magic.sorcery": "巫术",
		"magic.runewire": "符文线",
		"structure.shrine_of_dominion": "统御神龛",
		"item.grave_token": "墓印",
		"material.embersteel": "烬钢",
		"material.voidglass": "虚空璃",

		# Factions, Governments & Uniform Taxes
		"gov.header": "政体：{type}",
		"gov.tax_rate": "统一税率：{rate}%",
		"gov.tax_collected": "已征税：{amount} 金币入 {treasury}",
		"gov.no_burned_money": "金币绝不销毁；无归属税款自动进入托管。",
		"gov.escrow_held": "国库缺失——{amount} 金币已安全托管。",
		"gov.type.monarchy": "君主制",
		"gov.type.republic": "共和制",
		"gov.type.theocracy": "神权制",
		"gov.type.guild_council": "公会评议会",
		"gov.type.oligarchy": "寡头制",
		"gov.type.feudal": "封建盟约",
		"gov.type.commune": "公社",
		"gov.type.technocracy": "技术官僚制",
		"gov.type.triarchy": "三头政体",
		"gov.type.merchant_league": "商盟",
		"gov.type.magocracy": "巫师政体",
		"gov.type.anarchy_compact": "自由盟约",

		# Claim Protection
		"claim.entered": "进入领地：{name}（{faction}）",
		"claim.exited": "离开领地：{name} — 开放边境",
		"claim.inside_protected": "位于受保护领地内（{name}）",
		"claim.outside_frontier": "未认领边境",
		"claim.denied_break": "无法在 {name} 内破坏方块。",
		"claim.denied_place": "无法在 {name} 内放置方块。",
		"claim.denied_interact": "统御神龛拒绝了你在 {name} 中的交互。",
		"claim.granted": "已获得 {name} 的建造权限。",
		"claim.shrine_active": "统御神龛已激活 · 半径：{radius}米",

		# Company Shops
		"shop.open": "{shop} 正在营业",
		"shop.closed": "{shop} 已打烊，{hour}:00 开门",
		"shop.buy_ok": "花费 {price} 金币购买了 {qty}x {item}。",
		"shop.sell_ok": "出售 {qty}x {item} 获得 {price} 金币。",
		"shop.insufficient_coin": "需要 {price} 金币（当前 {balance}）。",
		"shop.out_of_stock": "{item} 当前缺货。",
		"shop.stock_count": "库存：{qty}",
		"shop.escrow_safe": "订单资金在交付前由托管保护。",

		# Market Stalls
		"market.lease_active": "#{id} 号摊位租期至第 {day} 天",
		"market.lease_expired": "#{id} 号摊位租约已到期。",
		"market.escrow_refund": "已退回 #{id} 号摊位托管金币 {amount}（零销毁）。",
		"market.renew_ok": "已为 #{id} 号摊位续租 {days} 天（{price} 金币）。",
		"market.owner": "摊主：{owner}",

		# Citizen Schedules
		"citizen.phase.morning": "清晨",
		"citizen.phase.midday": "正午",
		"citizen.phase.evening": "黄昏",
		"citizen.phase.night": "夜晚",
		"citizen.act.work": "{name} 正在 {site} 工作。",
		"citizen.act.trade": "{name} 正在照看集市摊位。",
		"citizen.act.patrol": "{name} 正在巡逻 {site}。",
		"citizen.act.rest": "{name} 正在室内休息。",
		"citizen.act.shelter": "{name} 正在躲避虚谷。",

		# Content Packs & Loot Rarities
		"loot.pack_loaded": "已加载内容包：{pack}（{count} 条目）",
		"loot.rarity.common": "普通",
		"loot.rarity.uncommon": "精良",
		"loot.rarity.rare": "稀有",
		"loot.rarity.relic": "遗物",
		"loot.rarity.voidforged": "虚铸",
		"loot.drop_notice": "获得 [{rarity}] {item} x{qty}",

		# Party Modes (Spleef, Parkour, Tower Defense — Standard Waves Only)
		"party.mode.spleef": "掘地求生",
		"party.mode.parkour": "跑酷",
		"party.mode.tower_defense": "塔防",
		"party.spleef.round_start": "掘地求生第 {round} 回合开始！别掉下去。",
		"party.spleef.eliminated": "{player} 掉入深坑，已被淘汰。",
		"party.spleef.rematch": "已为 {count} 名玩家排入重赛。",
		"party.parkour.checkpoint": "检查点 {idx}/{total} · 分段：{time}秒",
		"party.parkour.finish": "{player} 以 {time}秒完赛（最佳：{best}秒）",
		"party.td.wave_start": "第 {wave}/{total} 波正从虚谷逼近！",
		"party.td.wave_clear": "第 {wave} 波已清除！标准赏金：{amount} 金币。",
		"party.td.tower_refund": "已出售 {tower} — 退还 {amount} 金币（零销毁）。",

		# Accessibility & Toasts
		"a11y.subtitles": "字幕：{state}",
		"a11y.high_contrast": "高对比度：{state}",
		"a11y.colorblind": "色觉辅助：{mode}",
		"a11y.font_scale": "界面字号：{pct}%",
		"a11y.screen_reader": "屏幕朗读提示：{state}",
		"toast.saved": "世界已保存。",
		"toast.language_changed": "语言已切换为 {locale}。",
		"toast.error": "操作失败：{reason}",
		"toast.offline_mode": "正在以本地境域状态离线运行。",

		# Grave-token Death Loot Notices (Zero Decay)
		"death.fallen": "你在 X:{x} Y:{y} Z:{z} 倒下了。",
		"death.grave_created": "墓印已绑定 {count} 件物品——零衰减。",
		"death.grave_recovered": "已取回墓印！{count} 件物品完好无损。",
		"death.no_decay_hint": "墓印中的物品永不随时间衰减。",

		# Slash Commands
		"cmd.help": "/help — 显示可用命令",
		"cmd.claim": "/claim — 查看或管理统御神龛领地",
		"cmd.shop": "/shop — 浏览附近商会商店",
		"cmd.market": "/market — 查看或续租集市摊位",
		"cmd.tax": "/tax — 查看统一税率与国库",
		"cmd.lang": "/lang <code> — 切换语言（en、es、zh）",
		"cmd.party": "/party <mode> — 启动掘地求生、跑酷或塔防",
	},
}


static func normalize_locale(locale: String) -> String:
	var cleaned: String = locale.strip_edges().to_lower().replace("-", "_")
	return cleaned


static func resolve_chain(locale: String) -> Array[String]:
	var chain: Array[String] = []
	var norm: String = normalize_locale(locale)
	if not norm.is_empty():
		chain.append(norm)
		var sep_idx: int = norm.find("_")
		if sep_idx > 0:
			var base_lang: String = norm.substr(0, sep_idx)
			if not chain.has(base_lang):
				chain.append(base_lang)
	if not chain.has(DEFAULT_LOCALE):
		chain.append(DEFAULT_LOCALE)
	return chain


static func tr_key(key: String, locale: String = DEFAULT_LOCALE) -> String:
	var chain: Array[String] = resolve_chain(locale)
	for candidate in chain:
		if TABLES.has(candidate):
			var tbl: Dictionary = TABLES[candidate]
			if tbl.has(key):
				var val: String = str(tbl[key])
				if not val.is_empty():
					return val
	return key


static func fmt(key: String, args: Dictionary = {}, locale: String = DEFAULT_LOCALE) -> String:
	var out: String = tr_key(key, locale)
	for arg_name in args.keys():
		var token: String = "{" + str(arg_name) + "}"
		out = out.replace(token, str(args[arg_name]))
	return out


static func extract_placeholders(text: String) -> Array[String]:
	var found: Array[String] = []
	var pos: int = 0
	while pos < text.length():
		var open_idx: int = text.find("{", pos)
		if open_idx == -1:
			break
		var close_idx: int = text.find("}", open_idx + 1)
		if close_idx == -1:
			break
		var name: String = text.substr(open_idx + 1, close_idx - open_idx - 1)
		if not name.is_empty() and not found.has(name):
			found.append(name)
		pos = close_idx + 1
	found.sort()
	return found


static func coverage_report(locale: String) -> Dictionary:
	var norm: String = normalize_locale(locale)
	var base: Dictionary = TABLES[DEFAULT_LOCALE]
	var total_en: int = base.size()
	var missing: Array[String] = []
	var extra: Array[String] = []
	var empty_values: Array[String] = []
	var placeholder_mismatches: Array[String] = []

	if not TABLES.has(norm):
		for k in base.keys():
			missing.append(str(k))
		return {
			"locale": norm,
			"total_en": total_en,
			"present": 0,
			"missing": missing,
			"extra": extra,
			"empty_values": empty_values,
			"placeholder_mismatches": placeholder_mismatches,
			"parity_pct": 0.0,
			"ok": false,
		}

	var target: Dictionary = TABLES[norm]
	var present: int = 0
	for k in base.keys():
		var key_str: String = str(k)
		if not target.has(key_str):
			missing.append(key_str)
			continue
		present += 1
		var target_val: String = str(target[key_str])
		if target_val.strip_edges().is_empty():
			empty_values.append(key_str)
		var base_ph: Array[String] = extract_placeholders(str(base[key_str]))
		var target_ph: Array[String] = extract_placeholders(target_val)
		if base_ph != target_ph:
			placeholder_mismatches.append(key_str)

	for k in target.keys():
		var key_str: String = str(k)
		if not base.has(key_str):
			extra.append(key_str)

	var parity_pct: float = 0.0
	if total_en > 0:
		parity_pct = (float(present) / float(total_en)) * 100.0
	var ok: bool = missing.is_empty() and extra.is_empty() and empty_values.is_empty() and placeholder_mismatches.is_empty()
	return {
		"locale": norm,
		"total_en": total_en,
		"present": present,
		"missing": missing,
		"extra": extra,
		"empty_values": empty_values,
		"placeholder_mismatches": placeholder_mismatches,
		"parity_pct": parity_pct,
		"ok": ok,
	}


static func selftest() -> Array:
	var failures: Array = []

	for loc in SUPPORTED_LOCALES:
		if not TABLES.has(loc):
			failures.append("missing locale table: " + loc)
			continue
		var rep: Dictionary = coverage_report(loc)
		if not rep["ok"]:
			if not (rep["missing"] as Array).is_empty():
				failures.append(loc + " missing keys: " + str(rep["missing"]))
			if not (rep["extra"] as Array).is_empty():
				failures.append(loc + " extra keys: " + str(rep["extra"]))
			if not (rep["empty_values"] as Array).is_empty():
				failures.append(loc + " empty values: " + str(rep["empty_values"]))
			if not (rep["placeholder_mismatches"] as Array).is_empty():
				failures.append(loc + " placeholder mismatches: " + str(rep["placeholder_mismatches"]))

	# Verify fallback chain: requested_locale -> base_lang -> en -> raw_key
	if resolve_chain("es_MX") != ["es_mx", "es", "en"]:
		failures.append("resolve_chain failed for es_MX")
	if resolve_chain("zh-CN") != ["zh_cn", "zh", "en"]:
		failures.append("resolve_chain failed for zh-CN")
	if resolve_chain("fr_FR") != ["fr_fr", "fr", "en"]:
		failures.append("resolve_chain failed for fr_FR")
	if tr_key("menu.play", "es_MX") != "Entrar en El Reino":
		failures.append("fallback es_MX -> es failed")
	if tr_key("menu.play", "zh-CN") != "进入境域":
		failures.append("fallback zh-CN -> zh failed")
	if tr_key("menu.play", "fr_FR") != "Enter The Realm":
		failures.append("fallback fr_FR -> en failed")
	if tr_key("nonexistent.raw.key", "zh") != "nonexistent.raw.key":
		failures.append("fallback to raw_key failed")

	# Verify placeholder interpolation
	var formatted_en: String = fmt("hud.drop_prompt", {"key": "G", "item": "Embersteel"}, "en")
	if formatted_en != "Press G to drop Embersteel":
		failures.append("fmt en mismatch: " + formatted_en)
	var formatted_es: String = fmt("hud.drop_prompt", {"key": "G", "item": "Acero de brasa"}, "es_ES")
	if formatted_es != "Pulsa G para soltar Acero de brasa":
		failures.append("fmt es mismatch: " + formatted_es)
	var formatted_zh: String = fmt("hud.drop_prompt", {"key": "G", "item": "烬钢"}, "zh_CN")
	if formatted_zh != "按 G 丢弃 烬钢":
		failures.append("fmt zh mismatch: " + formatted_zh)

	# Verify forbidden tokens do not appear in any string value
	var banned: Array[String] = [
		"mine" + "craft",
		"doku" + "craft",
		"cree" + "per",
		"bo" + "ss",
	]
	for loc in SUPPORTED_LOCALES:
		if not TABLES.has(loc):
			continue
		var tbl: Dictionary = TABLES[loc]
		for k in tbl.keys():
			var lower_val: String = str(tbl[k]).to_lower()
			for term in banned:
				if lower_val.find(term) != -1:
					failures.append("forbidden term in " + loc + "." + str(k) + ": " + term)

	return failures
