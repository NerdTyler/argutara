# Damage (Minecraft-like; 1 heart = 2 HP, player 20 HP)

## Difficulty scaling (mob damage to player)
| Difficulty | Multiplier |
|---|---|
| Peaceful | 0x (hostiles cannot hurt you) |
| Easy | 0.5x |
| Normal | 1x |
| Hard / Hardcore | 1.5x |
| UHC | 1x, no regen |

Set with `/difficulty peaceful|easy|normal|hard|hardcore|uhc`.
Scaled damage rounds, minimum 1 HP when nonzero, then armor applies.

## Armor
Minecraft formula: reduction = min(20, max(armor/5,
armor - damage/(2 + toughness/4))) / 25, capped at 80%.

## Mob base damage (Normal, HP)
Husk 2, Bone Archer 3 (arrow), Spider 2, Goblin 2, Wolf 3 (neutral),
Bear 6 (neutral), Cave Troll 9, Hollow-Walker 7, Pale Wyrm 12,
Crownless King 14. Full table: MOB_DEFS in godot/scripts/main.gd.

## Player weapons (HP)
Fist 1, Wooden Pickaxe 2, Stone Pickaxe 3, Wooden Sword 4,
Wooden Axe 7. Higher tiers follow Minecraft: stone sword 5,
iron 6, diamond 7, netherite 8 as those items land.
