# Races & Classes Fidelity (`races_classes_fidelity.gd`)

**Ruling:** Tyler — copy Argutus plugin rulings exactly (`docs/PLUGIN_SCOPE.md` §4/§10).
The old open-ruling audit is **resolved by plugin ruling**: `races_classes.gd`
now ships the locked rosters, so this module is a lock-mode validator against
them. Director default OFF, `BURN_BPS := 0`, no `main.gd` edits.

## Locked approved sets (defaults)

- **Base races (10):** human, elf, dwarf, orc, halfling, tiefling, merfolk,
  demon, aarakocra, treant. Tyler reconciled the old 11 count: vampire and
  werewolf are subraces, not base races. No 11th base race is approved.
- **Subraces:** none, vampire, werewolf (mutually exclusive, always enforced).
- **Classes (20):** warrior, paladin, hunter, rogue, priest, death_knight,
  shaman, mage, warlock, monk, druid, demon_hunter, evoker, barbarian,
  sorcerer, necromancer, witch_doctor, spiritborn, crusader, wizard.
- **Abilities:** race/subrace signature actives only (rally, entangle,
  stoneform, war_cry, vanish, inferno, tidal_surge, flame_leap, dive_bomb,
  bloom, summon_thrall, pack_howl). Class actives / mana / energy stats fail
  locked validation (§10: no actives in v1, mana/energy refused).

## Validator

`validate_locked_roster(sheet, lock_config={})` — **`locked_mode` defaults
true**, approved sets default to the locked rosters above; `lock_config` may
override any `approved_*` list or set `locked_mode:false` (compatibility:
unapproved entries warn; vampire+werewolf still errors). Sheet keys accept
both `race`/`class` and `race_id`/`class_id`/`subrace_id`. Legacy ids
(halffolk, ashenborn, warden/ranger/smith/arcanist/skirmisher/envoy) report
their migration target; in locked mode the removed invented ids error,
halffolk warns (pure rename).

## Matrix

`get_reconciliation_matrix()` rows are `RESOLVED_BY_PLUGIN_RULING` except the
genuinely undecided, which `list_divergences()` returns:

1. `class_passive_numbers` — plugins give no passive/talent numbers; placeholders only.
2. `legacy_migration_destinations` — ashenborn→human and invented-class
   aliases are integrator choices, not plugin rulings.

`record_ruling(id, ruling)` accepts the old rulings plus
`resolved_by_plugin_ruling` / `tyler_ruling_needed`. `to_dict`/`from_dict`
round-trip; absent `default_locked_mode` restores **true**.
