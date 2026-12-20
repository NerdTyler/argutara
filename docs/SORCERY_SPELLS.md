# Sorcery Spells (`contrib/gemini/sorcery-spells`)

Standalone data-driven Sorcery spell trees across four schools (`ember`, `ward`, `void`, `mending`) with 16 acyclic spells, reagents, Blight/Hollowing corruption cost scaling (`0..100`), cooldown tracking, per-actor unlocks, KBM (`Q` cast default) + controller parity snapshots, and Federation (`kind: 30078`) sync.

## Loading in Godot 4.8 (avoiding `class_name` shadowing)

Always alias preloads with the `*Mod` suffix so they do not shadow `class_name SorcerySpells`:

```gdscript
const SorcerySpellsMod = preload("res://scripts/sorcery_spells.gd")

var sorcery := SorcerySpellsMod.new("argutara", "world_1")
sorcery.learn_spell("npub1mage", "ember_spark", "idem_learn_1", 10)
```

Inside headless `static func selftest() -> Array`, the module uses `var _script = load("res://scripts/sorcery_spells.gd")` with untyped vars (no `SorcerySpells.new()`).

## Spell Schools (16 Spells, Acyclic Trees)

| School | Tier 1 | Tier 2 | Tier 3 | Tier 4 |
| --- | --- | --- | --- | --- |
| `ember` | Ember Spark (`ember_spark`) | Furnace Skin (`ember_furnace_skin`) | Emberdeep Lance (`ember_lance`) | Cinder Storm (`ember_cinder_storm`) |
| `ward` | Runewire Seal (`ward_runewire_seal`) | Iron Veil (`ward_iron_veil`) | Sanctuary Bell (`ward_sanctuary_bell`) | Bastion Dome (`ward_bastion_dome`) |
| `void` | Voidglass Step (`void_glass_step`) | Hollow Tether (`void_tether`) | Lantern of The Hollow (`void_lantern`) | Rift Cut (`void_rift_cut`) |
| `mending` | Ash Suture (`mending_suture`) | Purify Draught (`mending_purify_draught`) | Marrow Knit (`mending_marrow_knit`) | Emberdeep Rite (`mending_ember_rite`) |

Verify acyclicity at any time after registering custom spells via `validate_spell_tree_acyclic()`.

## Costs, Corruption Scaling & Controls

- **Corruption range:** `0.0..100.0` for both `blight` and `hollowing`.
- **Dynamic scaling (`get_effective_costs`):**
  - Mana cost scales up to `+25%` with current Blight (`blight / 100`).
  - Stamina cost scales up to `+20%` with current Hollowing (`hollowing / 100`).
  - `blight_cost` and `hollowing_cost` scale up to `+50%` with current respective exposure.
- **Reagents:** Every spell consumes explicit reagent counts (e.g., `ember_dust`, `embersteel_filings`, `voidglass_shard`, `grave_token`, `silver_salt`, `ash_herb`).
- **Director auto-run default OFF:** `DIRECTOR_AUTO_RUN_DEFAULT := false`.
- **Input parity (`get_ui_snapshot`):**
  - KBM: `cast = "Q"` (default), `cycle_school = "Tab"`, `next_spell = "E"`, `prev_spell = "R"`.
  - Controller: `cast = "RB"`, `cycle_school = "Y"`, `next_spell = "D-Right"`, `prev_spell = "D-Left"`.

## Federation Sync (`kind: 30078`)

- Tags: `[["d", "argutara-sorcery-spells"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", idem], ["actor-npub", npub]]`
- Envelope JSON content: `{seq, instance, ts, type, prev, data}`
- LWW conflict resolution: `seq > ts > node_id > id`
- Dedup cache cap: `MAX_APPLIED_IDS := 8192`
- Supported event types: `spell_learn`, `spell_register`, `cooldown_set`, `spell_cast_log`.

## Key API

| Method | Purpose |
| --- | --- |
| `register_spell(spell_data)` | Adds or overrides a data-driven spell entry |
| `list_spells(school_filter)` | Returns sorted spells, optionally filtered by school |
| `validate_spell_tree_acyclic()` | DFS check confirming no prerequisite cycles |
| `get_effective_costs(spell_id, blight, hollowing)` | Computes corruption-scaled mana, stamina, and taint costs |
| `learn_spell(actor_npub, spell_id, idempotency_key, ts)` | Unlocks a spell once prerequisites are satisfied |
| `validate_cast(actor_npub, spell_id, actor_state, now_ts)` | Checks unlock, cooldown, mana, stamina, reagents, and corruption cap |
| `cast_spell(actor_npub, spell_id, actor_state, idempotency_key, now_ts)` | Applies cast, deducts resources, sets cooldown (idempotent) |
| `is_on_cooldown(actor_npub, spell_id, now_ts)` | Returns whether a spell is still cooling down |
| `get_ui_snapshot(actor_npub, now_ts)` | Returns school tree UI state with KBM (`Q`) + controller bindings |
| `export_sorcery_event(...)` / `import_sorcery_event(event)` | Federation `kind: 30078` sync |
| `to_dict()` / `from_dict(data)` | Save/load dictionary serialization |
| `selftest()` | Headless self-test returning `Array` of error strings |

## Wiring Points (for Integrator)

- Bind player quick-cast action (`Q` / `RB`) to `cast_spell()` with live inventory reagent counts and Blight/Hollowing meters.
- Route Federation relay events tagged `["d", "argutara-sorcery-spells"]` into `import_sorcery_event()`.
- Populate the spellbook panel from `get_ui_snapshot(actor_npub, now_ts)`.
- Do not modify `godot/scripts/main.gd` inside this lane.
