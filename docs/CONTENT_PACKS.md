# Content Packs Integration Guide (`godot/scripts/content_packs.gd`)

Standalone module for Lane 2 ("Content packs") — `docs/QUEUE.md` gaps:
> *"Chest loot per structure table (`world_content2` blueprint loot), rarity tiers, unique/named drops"*

Branch: `contrib/gemini/content-packs` (base: `main` @ `f7bb93a`, `v0.23.18`).
Status: **module-level complete; NOT wired into `godot/scripts/main.gd`, `site_gen.gd`, or `world_content2.gd`**.

## Exact Wiring Points for Gord

### 1. Preload & instance (`godot/scripts/main.gd` near lines 30–37 or 390–391)
```gdscript
const ContentPacks := preload("res://scripts/content_packs.gd")
var content_packs := ContentPacks.new()
```

### 2. Biome flora hook (`region_worldgen.gd` / chunk decoration)
```gdscript
var flora := content_packs.flora_for_biome(biome_name)
```
Covers `realm_plains`, `taiga`, `marsh`, `highland`, `coast`, `ashland`, `emberdeep`, and `hollow` with original dark-fantasy flora and sorcery reagents.

### 3. Structure template & chest loot hooks (`site_gen.gd` / `world_content2.gd`)
```gdscript
var candidates := content_packs.structures_for_biome(biome_name)
# Every template guarantees has_boss == false.
var loot := content_packs.roll_loot(str(tpl["loot_table"]), chunk_seed, 3)
```
Loot uses deterministic seeded weighted rolling across `common`, `uncommon`, `rare`, and `relic` tiers (`grave_token`, `embersteel`, `voidglass`, sorcery scrolls, coins).

### 4. Custom pack loading & validation
Validate any mod/data pack dict before merging:
```gdscript
var check := ContentPacks.validate_pack(pack_dict)
if bool(check["ok"]):
	content_packs.from_dict(pack_dict)
```

### 5. Register `selftest()` in `sys_selftest()` (`main.gd` lines 15993–16007)
Add directly after `ModCreator.selftest()` (line 16006):
```gdscript
	failures.append_array(ContentPacks.selftest())
```

## Design Rulings Checklist
- Dark fantasy original names only (no banned/borrowed asset names).
- Zero bosses or boss arenas (`has_boss: false` enforced by validator and `from_dict()`).
- Deterministic, hermetic, JSON-safe, zero disk I/O in selftest.
- `godot/scripts/main.gd` untouched.
