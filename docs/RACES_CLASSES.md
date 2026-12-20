# Races, Subraces & Classes (`races_classes.gd`)

**Module:** `godot/scripts/races_classes.gd` (`class_name RacesClasses extends RefCounted`)
**Ruling:** Tyler — copy Argutus plugin rulings exactly (`docs/PLUGIN_SCOPE.md` §4 races, §10 classes).
No `FileAccess`/`user://` I/O in-module; persistence via `to_dict()`/`from_dict()`, federation kind 30078.

## Races (§4) — locked roster, permanent pick

Named base races (10): **human, elf, dwarf, orc, halfling, tiefling, merfolk,
demon, aarakocra, treant**. Each carries the §4 perk/drawback pair as data
(`pros`/`cons` for the informed-pick menu, `get_informed_pick_data()`), HP on
the 12–26 plugin scale (aarakocra 12, elf/halfling 18, treant 22, dwarf 24,
orc 26; races §4 gives no HP for — human, tiefling, merfolk, demon — use the
vanilla 20, **flagged assumption**), and one signature active, cooldown-only,
**no mana/energy anywhere**:

| Race | Signature active | CD |
|---|---|---|
| Human | Rally (heal 6 + Speed I 10s) | 90s |
| Elf | Entangle (root 12 blocks/3s) | 60s |
| Dwarf | Stoneform (Resistance III + Slowness I 6s) | 90s |
| Orc | War Cry (Strength II + Speed I 8s, allies Strength I) | 90s |
| Halfling | Vanish (invis 6s) | 75s |
| Tiefling | Inferno (ignite enemies in 5 blocks) | 75s |
| Merfolk | Tidal Surge (knockback+Slowness 6 blocks, resets dry-out) | 60s |
| Demon | Flame Leap (blink ≤10 + ignite) | 60s |
| Aarakocra | Dive Bomb (+100% next melee in 3s) | 45s |
| Treant | Bloom (heal allies 4 in 6 blocks + bonemeal) | 75s |

> **Count reconciled by Tyler:** the old "11" referred to vampire before it
> became a subrace. The locked roster is **10 base races** above, plus one
> mutually exclusive subrace slot for **vampire or werewolf**. There is no
> 11th base race.

- **Race is permanent.** `set_race(actor, race, options={})` rejects changes
  (`rejected_race_permanent`) unless it is the initial pick (no race locked
  yet) or `options.admin == true` (the `/race set` route).
- Removed invented races: `halffolk` → renamed **halfling** (legacy alias on
  load/import/register), `ashenborn` → removed.
- **⚠ Migration flag:** legacy `ashenborn` saves alias to **human**. The
  plugins do not decide migration; this destination is an integrator choice
  for Tyler to confirm. Every migration is recorded in `migrations` (persisted).
- Legacy race `vampire`/`werewolf` routes per §4: base human + that subrace.

## Subraces (§4) — one slot, mutually exclusive

`vampire` and `werewolf` share a single slot; applying one while the other is
active rejects (`rejected_subrace_conflict`) locally, on load, and on
federation import — cure first. No invented stat deltas; packages are the §4
lists (night Strength/Speed/Night Vision, Nether always-on, etc.).
Vampire: lifesteal 20%, sunlight DoT, normal food 50%, blood feeding,
**Summon Thrall** cd 90. Werewolf: night hunger +50%, non-meat 50%, no
sunlight damage, full-moon forced form, morph **scale 2.0**, **Pack Howl**
cd 90. `effective_race()` returns the subrace when afflicted (ethnostate
math); bespoke variants surface as `variant`: `cursed_treant` (treant×vampire),
`blood_demon` (demon×vampire) — names only; §4 does not give their stat
sheets (**flagged undecided**).

## Classes (§10) — locked 20, no actives in v1

**Warrior, Paladin, Hunter, Rogue, Priest, Death Knight, Shaman, Mage,
Warlock, Monk, Druid, Demon Hunter, Evoker, Barbarian, Sorcerer, Necromancer,
Witch Doctor, Spiritborn, Crusader, Wizard** (ids snake_case). Not race-bound.

- First pick free and binding: `register_character` accepts `class_id=""`
  (unpicked); the first `set_class` is free.
- Switch = **flat 500 to a named recipient — no burned money.**
  `set_class(actor, class, options)`: pass `options.fee_recipient` plus either
  `options.wallets` (debited/credited here; payer = `options.payer` or the
  actor; missing recipient wallet rejects) or `options.fee_escrowed=true`
  (integrator escrowed the 500 for that recipient; recorded on the sheet as
  `last_class_switch_fee` for settlement). No recipient → reject; unpaid → reject.
- **No class actives in v1, no mana/energy.** `get_class_abilities()` returns
  `[]`; `trigger_ability()` only fires race/subrace signature actives.
- **⚠ Undecided:** class passive/talent numbers are not given by the plugins.
  Entries carry `passives: []`, `stat_mods: {}` and
  `passives_status/talents_status: placeholder_undecided…` — no talent trees invented.
- Removed invented classes warden/ranger/smith/arcanist/skirmisher/envoy.
  **⚠ Migration flag:** legacy aliases warden→warrior, ranger→hunter,
  smith→warrior, arcanist→mage, skirmisher→rogue, envoy→priest (closest-fit
  integrator choice, Tyler to confirm). Unknown legacy class → unpicked
  (free re-pick), recorded in `migrations`.

## API notes for the integrator (main.gd)

Public names unchanged. Signature additions are backward-compatible optional
`options` params on `set_race`/`set_class`; behavior changes are the rulings
themselves (permanent race, paid class switch, signature-only abilities).
`compute_effective_stats` now returns plugin-scale stats (no `max_mana`/
`max_stamina`/attributes), plus `effective_race`, `variant`, `scale`,
`signature_active`. UI snapshot `abilities` = race+subrace signature cards;
`controls.drop_key = "G"`, Director default OFF. Schema version 2; `from_dict`
migrates v1 sheets. New: `normalize_race_id/class_id`, `get_race_signature`,
`get_informed_pick_data`, `effective_race`, `effective_variant`, `migrations`.
