# Advancement Tree — Integration Guide (`contrib/gemini/advancement-tree`)

Clean-room, MIT-licensed module for **Remaining Lane 5** (`advancement-tree`). Zero edits to `godot/scripts/main.gd` are included in this patch.

## 1. Preload Pattern (Godot 4.8 `class_name` Trap Fix)

Never shadow `class_name AdvancementTree` with a matching `const` name:

```gdscript
const AdvancementTreeMod := preload("res://scripts/advancement_tree.gd")
var advancements := AdvancementTreeMod.new("argutara")
```

Inside `static func selftest() -> Array`, never call `AdvancementTree.new()` directly. Load dynamically with untyped vars:

```gdscript
var _adv_script = load("res://scripts/advancement_tree.gd")
var _adv_errors = _adv_script.selftest()
```

## 2. Categories & Nodes (5 Categories, 28 Acyclic Nodes)

- `survival` (6): `surv_first_light` → `surv_gather_timber` → (`surv_hearth_shelter` → `surv_torch_ward` → `surv_first_dawn`, `surv_drop_share`).
- `craft_smith` (6): `craft_timber_tools` → `craft_quarry_stone` → `craft_ember_kiln` → `craft_embersteel_ingot` → (`craft_embersteel_edge`, `craft_voidglass_lens`).
- `realm_civic` (6): `civic_first_claim` → (`civic_tax_charter` → `civic_diplomacy_pact` → `civic_court_steward`, `civic_market_stall` → `civic_company_shop`).
- `sorcery_wire` (5): `wire_first_runewire` → `wire_signal_gate` → `wire_sorcery_focus` → `wire_shrine_dominion` → `wire_grave_token_rite`.
- `exploration` (5): `expl_biome_wanderer` → `expl_forgotten_ruin` → `expl_emberdeep_descent` → `expl_hollow_threshold` → `expl_night_stalkers` (Husk, Bone archer, Hollow-walker — **no bosses**).

All rewards are strictly idempotent claim-once descriptors (`title_badge`, `renown_xp`, `emblem`, `items`) with **zero burned money**.

## 3. Exact `godot/scripts/main.gd` Wiring Anchors (for Gord)

1. **`save_world` (line 11521):**
   ```gdscript
   world_data["advancements"] = advancements.to_dict()
   ```
2. **`load_world` (line 11747):**
   ```gdscript
   if world_data.has("advancements"):
       advancements.from_dict(world_data["advancements"])
   ```
3. **`sys_selftest` (after line 16006):**
   ```gdscript
   var _adv_script = load("res://scripts/advancement_tree.gd")
   for _err in _adv_script.selftest():
       errors.append("advancement_tree: " + str(_err))
   ```
4. **Federation relay hook (kind `30078`):**
   - Outbound: call `advancements.export_advancement_event(actor_npub, adv_id, node_id, instance)` when an advancement unlocks or rewards are claimed.
   - Inbound: route events with tag `["d", "argutara-advancements"]` and `["t", "argutus-fed"]` to `advancements.import_advancement_event(event)`.
   - Ordering: deterministic LWW (`seq > ts > node_id > id`) with `MAX_APPLIED_IDS := 8192` FIFO dedup cursor and **monotonic union** unlock/claim semantics.

## 4. Controls & Rulings Parity

- Drop key hint: `G` (`DROP_KEY_ACTION := "G"`).
- Director auto-run default: `false` (`DIRECTOR_AUTO_RUN_DEFAULT := false`).
- KBM + controller snapshot via `build_tree_ui_snapshot(actor_npub, category_id, selected_id, input_mode)`.
