# Content Volume Wave 2 — Integration Guide

Branch: `contrib/gemini/content-volume-wave2` (base `main` @ `f7bb93a` / `v0.23.18`)  
Scope: **Review-Phase Lane 2 (`content-volume-wave2`)** — pure additive content volume only. Zero new game systems, zero edits to `godot/scripts/main.gd`, zero `FileAccess` / `user://` I/O, Director default **OFF**, zero bosses / boss rooms (`has_boss: false` everywhere), zero Minecraft / DokuCraft references.

## Frozen-Area Compliance

This patch does **not** touch or alter any of the areas awaiting Tyler Berberian's playtest rulings:
- `letters` plaintext handling
- `races/classes` locking
- `diplomacy` auto-peace
- `federation` balance visibility

## Preload Pattern (Godot 4.8 `class_name` Trap Fix)

Always alias the preload so it never shadows `class_name ContentVolumeWave2`:

```gdscript
const ContentVolumeWave2Mod := preload("res://scripts/content_volume_wave2.gd")
```

Inside `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/content_volume_wave2.gd")` and untyped vars (no `ContentVolumeWave2.new()`).

## Contents Summary (+38 Total Additive Entries)

Every entry uses a `w2_` prefix to avoid colliding with Wave 1 (`content_volume_pack.gd`) and base module IDs:

| Category | Count | Target Module Schema | Key Constraints |
| --- | ---: | --- | --- |
| Villager trade tables | 10 | `villager_trades.gd` | All 8 standard professions + 2 rare traveling specialists (`herbalist`, `relic_appraiser`); canonical `TAX_RATES` (`burn_bps: 0`, sum `10000`) |
| Structure templates | 8 | `structure_pack_2.gd` | `marsh_causeway`, `timber_mill`, `coast_lighthouse`, `frost_cairn`, `highland_watch`, `ash_kiln`, `deep_cistern`, `old_granary_vault`; all `has_boss: false`, `boss_room: false` |
| Branching NPC dialogues | 4 | `npc_dialogue.gd` | Traveling herbalist, road warden, stone mason, archive clerk; `"access, never power"` rep (`rep_access_only: true`), §24.2 `bridge_excluded: true` local barks, §73 quest hooks |
| Side quests | 8 | `tutorial_quests.gd` | Acyclic prerequisite DAG, `target_structure` mapped to Wave 2 structures, idempotent `burn_on_claim: false` rewards |
| Sorcery spells | 8 | `sorcery_spells.gd` | 2 per school (`ember`, `ward`, `void`, `mending`), acyclic prereqs, positive `blight_cost` / `hollowing_cost`, bound to KBM `Q` / controller `RB` |

## Merge Hooks (for Gord)

1. **Trade tables (`villager_trades.gd`):**
   ```gdscript
   for table in ContentVolumeWave2Mod.get_trade_tables():
       villager_trades.register_table(table)
   ```
2. **Structure templates (`structure_pack_2.gd`):**
   ```gdscript
   for tmpl in ContentVolumeWave2Mod.get_structure_templates():
       structure_pack_2.register_template(tmpl)
   ```
3. **NPC dialogue trees (`npc_dialogue.gd`):**
   ```gdscript
   for tree in ContentVolumeWave2Mod.get_dialogue_trees():
       npc_dialogue.register_tree(tree)
   ```
   All nodes carry `bridge_excluded: true` (§24.2) and `rep_access_only: true`.
4. **Side quests (`tutorial_quests.gd`):**
   ```gdscript
   for quest in ContentVolumeWave2Mod.get_side_quests():
       tutorial_quests.register_quest(quest)
   ```
5. **Sorcery spells (`sorcery_spells.gd`):**
   ```gdscript
   for spell in ContentVolumeWave2Mod.get_sorcery_spells():
       sorcery_spells.register_spell(spell)
   ```
6. **Federation sync hook (`kind: 30078`):**
   - `d`-tag: `argutara-content-volume-w2`
   - `t`-tag: `argutus-fed`
   - Deduplication window: `MAX_APPLIED_IDS := 8192`
   - LWW ordering: `seq > ts > node_id > id`
   - Methods: `export_volume_event(actor_npub, node_id, seq, ts, prev, idempotency_key)` and `import_volume_event(event)`
   - Schnorr `sig` signing stays in Gord's relay layer.
7. **Startup validation & selftest hook:**
   ```gdscript
   var w2 = ContentVolumeWave2Mod.new()
   var report: Dictionary = w2.validate_all()
   assert(bool(report["ok"]), str(report["errors"]))
   ```
   Add `ContentVolumeWave2Mod.selftest()` to your headless test runner.

## Public API Reference

- `validate_all() -> Dictionary` — checks exact counts, ID uniqueness, `TAX_RATES` conservation (`sum == 10000`, `burn_bps == 0`), `has_boss == false`, `boss_room == false`, `rep_access_only == true`, §24.2 `bridge_excluded == true`, acyclic DAG prereqs for quests and spells, KBM `Q` / pad `RB` bindings, and `DIRECTOR_DEFAULT_ENABLED == false`.
- `get_volume_counts() -> Dictionary` — returns category counts, `total_entries`, `director_default`, and `max_applied_ids`.
- `claim_quest_reward(quest_id: String) -> Dictionary` — idempotent in-memory claim helper enforcing `burn_on_claim: false`.
- `export_volume_event(...) -> Dictionary` — builds a `kind: 30078` event with `d=argutara-content-volume-w2`.
- `import_volume_event(event: Dictionary) -> Dictionary` — verifies `kind` and `d`-tag, dedupes against `MAX_APPLIED_IDS := 8192`, and applies via LWW.
- `to_dict() -> Dictionary` / `from_dict(data: Dictionary) -> bool` — round-trip state serialization.
- `static func selftest() -> Array` — Godot 4.8-safe self-test using `load()` and untyped vars.

## Honest Cuts / Local Verification Pending

- **Godot 4.8 headless run:** Godot is not installed in the authoring sandbox, so `ContentVolumeWave2.selftest()` must be executed locally by Gord on Godot 4.8 headless.
- **Wave 1 cross-file ID audit:** Wave 1 (`content_volume_pack.gd`) and base module source files were not present in the sandbox checkout. All Wave 2 IDs use a `w2_` prefix to prevent collisions; run a cross-file duplicate check after rebasing onto `main` @ `f7bb93a`.
- **Relay Schnorr signing:** Event `sig` generation and verification remain in Gord's relay layer outside this module.
- **Localization:** Dialogue and display strings are English only (`es`/`zh` localization not bundled in this Wave 2 lane).
