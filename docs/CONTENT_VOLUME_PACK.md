# Content Volume Pack — Integration Guide (Round 9, Lane 4)

Standalone additive content expansion for Argutara (`main` @ `f7bb93a` / `v0.23.18`). Uses existing module schemas only — zero new systems, zero edits to `godot/scripts/main.gd`, zero `FileAccess`/`user://` I/O, zero boss rooms (`has_boss: false` on every entry), and Director default OFF (`DIRECTOR_ENABLED_DEFAULT := false`).

## Preload (Godot 4.8 `class_name` Trap Fix)

Always alias the preload to avoid shadowing `class_name ContentVolumePack`:

```gdscript
const ContentVolumePackMod := preload("res://scripts/content_volume_pack.gd")
```

Inside headless `selftest()` functions, use `load()` and untyped vars rather than `ContentVolumePack.new()`:

```gdscript
var _script = load("res://scripts/content_volume_pack.gd")
var pack = _script.new("local")
```

## Volume Summary (38 New Entries)

| Category | Count | Target Module |
| --- | ---: | --- |
| Structure templates | 10 | `godot/scripts/structure_pack_2.gd` |
| Branching NPC dialogues | 6 | `godot/scripts/npc_dialogue.gd` |
| Side quests | 10 | `godot/scripts/tutorial_quests.gd` |
| Sorcery spells (3 per school) | 12 | `godot/scripts/sorcery_spells.gd` |
| **Total** | **38** | — |

## Merge Hooks for Gord

### 1. `godot/scripts/structure_pack_2.gd` (+10 Structures)

IDs: `border_tollhouse`, `salt_granary`, `ruined_viaduct`, `vigil_beacon`, `ash_chapel`, `mossy_wellhouse`, `quarry_ramp`, `hollow_cellar`, `ember_foundry_wing`, `sentinel_gate`.

```gdscript
const ContentVolumePackMod := preload("res://scripts/content_volume_pack.gd")

func _append_content_volume_structures(target: Array) -> void:
	for entry in ContentVolumePackMod.get_structures():
		target.append(entry)
```

Schema keys preserved: `id`, `name`, `size_xyz`, `biomes`, `connectors`, `palette`, `loot_table_id`, `claim_radius`, `min_spacing`, `has_boss: false`, `has_boss_room: false`.

### 2. `godot/scripts/npc_dialogue.gd` (+6 Branching Trees)

IDs: `dlg_blacksmith`, `dlg_shrine_keeper`, `dlg_market_factor`, `dlg_dock_warden`, `dlg_scribe`, `dlg_frontier_scout`.

```gdscript
const ContentVolumePackMod := preload("res://scripts/content_volume_pack.gd")

func _append_content_volume_dialogues(target: Array) -> void:
	for tree in ContentVolumePackMod.get_dialogues():
		target.append(tree)
```

Design notes:
- Enforces `"access, never power"` on every reputation-gated branch.
- §24.2 local barks carry `bridge_excluded: true`.
- §73 `quest_hooks` and per-choice `quest_hook_id` map directly to quests in `get_quests()`.

### 3. `godot/scripts/tutorial_quests.gd` (+10 Side Quests)

IDs: `q_civic_charter`, `q_supply_caravan`, `q_lantern_repair`, `q_blight_sample`, `q_lost_ledger`, `q_embersteel_quench`, `q_voidglass_lens`, `q_bridge_stone`, `q_vigil_watch`, `q_salt_delivery`.

```gdscript
const ContentVolumePackMod := preload("res://scripts/content_volume_pack.gd")

func _append_content_volume_quests(target: Array) -> void:
	for quest in ContentVolumePackMod.get_quests():
		target.append(quest)
```

Every reward descriptor is idempotent and non-burning (`idempotent: true`, `burn_on_claim: false`). Prerequisite graph is validated acyclic.

### 4. `godot/scripts/sorcery_spells.gd` (+12 Sorcery Spells)

- **ember**: `sp_ember_spark_lattice`, `sp_ember_slag_veil`, `sp_ember_furnace_pulse`
- **ward**: `sp_ward_runewire_seal`, `sp_ward_ash_aegis`, `sp_ward_dominion_ring`
- **void**: `sp_void_voidglass_glint`, `sp_void_hollow_step`, `sp_void_null_siphon`
- **mending**: `sp_mend_cinder_salve`, `sp_mend_vessel_anchor`, `sp_mend_vigil_grace`

```gdscript
const ContentVolumePackMod := preload("res://scripts/content_volume_pack.gd")

func _append_content_volume_spells(target: Array) -> void:
	for spell in ContentVolumePackMod.get_spells():
		target.append(spell)
```

Every spell includes acyclic `prerequisites`, `reagents`, `blight_cost`, `hollowing_cost`, `cooldown_sec`, `input_kbm: "Q"`, `input_controller: "RB"`, and `has_boss: false`.

## Validation & Selftest

```gdscript
const ContentVolumePackMod := preload("res://scripts/content_volume_pack.gd")

var report := ContentVolumePackMod.validate_all()
assert(report.ok, str(report.errors))
assert(ContentVolumePackMod.selftest().is_empty())
```

`validate_all()` checks:
1. Exact entry counts (10 structures, 6 dialogues, 10 quests, 12 spells; 38 total).
2. Zero bosses (`has_boss == false`, `has_boss_room == false`).
3. Valid biome IDs on all structures.
4. Valid dialogue `root_node_id`, choice `next` targets, §24.2 `bridge_excluded: true` barks, and §73 `quest_hooks`.
5. Acyclic prerequisite DAGs for both quests and spells (DFS 3-color cycle detection).
6. Global ID uniqueness across all 38 entries.

## Federation Wire Format

- `kind`: `30078`
- Tags: `[["d", "argutara-content-volume"], ["t", "argutus-fed"], ["node", node_id]]`
- Envelope keys: `seq`, `instance`, `ts`, `type`, `prev`, `idempotency-key`, `actor-npub`, `data`
- Deduplication cap: `MAX_APPLIED_IDS := 8192`
- Conflict tie-breaker: LWW `seq > ts > node_id > id`
- Signing (`sig`): handled in Gord's relay layer (Schnorr signing is outside this pure data module).

## Cut & Verification Notes

- `godot/scripts/main.gd` is untouched.
- No live Godot 4.8 binary is installed in the sandbox VM, so headless `sys_selftest` remains a local gate for Gord after merging.
- This pack uses standalone merge helpers rather than mutating the four target module files directly so Gord can review and wire each hook independently.
