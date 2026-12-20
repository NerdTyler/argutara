# Faith (`godot/scripts/faith_rituals.gd`)

Aligned to **PLUGIN_SCOPE.md §6** (Tyler ruling: copy the Argutus Faith
plugin design exactly). The old invented five "aspects"
(ember/dawn/stone/vigil/grave) are **not** the religion model anymore.

## §6 religion object

`found_religion(name, founder, tenet_a, tenet_b, stance, holy_text, opts)`
creates: name, founder (`founder_kind`: player/prophet/seeded), **two
distinct tenets** from Undeath, Harvest, War, Wealth, Knowledge, Sea,
Sun, Darkness, Craft, Death; stance `proselytizing` vs `insular`;
holy text name; **corruption stance** on sorcery
(`Forbid`/`Tolerate`/`Embrace`, changeable via `set_corruption_stance`);
treasury recipient (tithes route there, never burned).
`inspect_religion` / `list_religions` read them back.

**Vampire Church** = a vampire-*founded* faith (`founder_is_vampire` /
`vampire_church` opt). An Undeath tenet alone does not make one.

## State religion switching

`set_state_religion(faction_id, religion_id, government, day, at_war)`:
**30-day cooldown** between switches, **Fascist 14 days**, **wartime
switching ban**. Flagged interpretation: first adoption is not a
switch, so cooldown/wartime ban apply only when replacing an existing
state religion. Authority-by-government, presence requirements,
rededication/contested temples, Cult of the State etc. (§6) are not in
this module yet — caller/integrator scope, undecided here.

## Cure / blessing / confirmation

- `set_affliction(actor, "vampire"|"werewolf", day)` seeds state.
- `perform_cure_rite(actor, religion_id, day)` — **Vampire Church
  refuses cures**. Every cure lands **CURED-UNCONFIRMED** with a
  **30-day** confirmation deadline.
- `confirm_cure(actor, day)` inside the window (pilgrimage close-out
  is the caller's job) → `confirmed_cured`; late confirmation rejects.
- `tick_afflictions(day)` — unconfirmed past deadline relapses one
  stage per **7 days**: `STIRRING` (deadline+1) → `THIRST` (+7) →
  `SHADOW` (+14) → `FULL` (+21, fully afflicted again).
- **Werewolf cure parity**: identical rite/state machine/stage names
  (stage naming reuse flagged; §6 names the stages for vampires).
- `apply_transmission_blessing(actor, religion_id, day, days=30)` —
  blessing **blocks accidental transmission** through day+30
  (`can_transmit_accidentally`, `attempt_accidental_transmission`).
  Vampire Church slot records as `mantle` (ward/Mantle, §6).
- `bestow_vampirism(religion_id, target, consent, day)` — Vampire
  Church only, **consent end-to-end**; no consent, no bestowal.

## Shrines, rituals, tithe (kept API)

`register_shrine` / `dedicate_shrine` now take a **tenet** in the old
aspect parameter position. Legacy aspect names still parse and map —
**flagged mapping**: ember→Craft, dawn→Sun, stone→War, vigil→Death,
grave→Death — and the record carries `migrated_from_aspect: true`.
v1 saves migrate the same way in `from_dict` (save version now 2).
Blessing/ritual catalogs keep their ids; their `aspect` field is now
tenet-derived (`tenet` is the real field). `perform_ritual` tithe
routing unchanged: coin tithe goes to a named valid treasury or the
ritual rejects `rejected_burn` — zero burned money.

## Federation

Kind-30078 `argutara-faith` events as before (faith registry is
cross-server per §6), plus `religion_found` and `state_religion_set`
event types. LWW `seq > ts > node_id > id`, 8192-id dedup.

## Flagged defaults (plugins give no number)

- Blessing durations/cooldowns (240–420s / 45–120s), ritual
  corruption deltas, devotion gains, tithe minimums (10/25), devotion
  tiers: pre-existing invented catalog numbers, kept and flagged.
- Default corruption stance when unspecified: `Tolerate`.
- Blessing duration: scope says 25/30 days; default fixed at **30**
  per Tyler brief, parameterizable per rite.
- Cure rite temple-tier-by-affliction-age (§6) not modeled: no tier
  input exists in this module yet. Undecided/integrator scope.
- Pilgrimage, religious war/CB, citizen faith field + 04:00 drift,
  temple tiers/holy sites: §6 systems not in this module.

## Wiring

Already wired in `main.gd` (preload as `FaithRitualsMod`, instance,
`to_dict`/`from_dict` save hooks, `selftest()` in the headless suite).
New APIs above are module-level until Gord wires UI/commands.
Director auto-run defaults OFF.
