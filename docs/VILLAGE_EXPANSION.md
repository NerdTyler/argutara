# Village expansion — government building styles and growth

Tyler's order (2026-12-20): each village expands with specific
building styles and types, like the plugin, based on faction type.

Argutara is the standalone version of the Argutus plugins, so this
mirrors the plugin town-planner design (`docs/PLUGIN_SCOPE.md`
slice 5) rather than inventing a new one:

- Building set: shrine → temple → cathedral tiers, market,
  barracks, mill, smith, farm, service desks (priest/healer/
  shopkeeper), inn, storehouse, library, town hall, keep, guild
  hall, apartments.
- Beds/housing capacity gates arrivals. A full village stalls
  until housing is built.
- Population tiers: hamlet → village (10) → town (20) → city
  (35) → capital (55); claim radius grows with stage.
- No conjuring: construction is paid from the village treasury to
  named builder citizens. Treasury income is the uniform
  transaction tax by government. Nothing is burned; the ledger
  balances.
- Village founding is geography only; generated villagers are not
  converted or conscripted.
- Director opt-in default OFF: NPC villages expand on their own,
  a player-owned village only when its owner turns auto-expand on.

## Styles by government

Each of the 11 locked governments has its own palette (wall /
roof / trim / floor blocks), wall and roof heights, growth rate,
and building priority reflecting its plugin identity:

| Government | Style | Builds early |
|---|---|---|
| Monarchy | royal stone-and-timber | shrine, market, barracks, keep |
| Republic | civic brick | market, library, town hall |
| Theocracy | temple whitewash and slate | shrine, temple, cathedral |
| Oligarchy | merchant darkwood | market, storehouse, guild hall |
| Warband | war-camp rough timber | barracks, smithy, keep |
| Collective | commune mossstone | farm, mill, apartments |
| Fascist | regime ashstone monumental | barracks, town hall, keep |
| Junta | garrison cobble | barracks, smithy, storehouse |
| Anarchist | freehold patchwork | farm, mill, inn — no monument |
| Feudal | manor stone and dark timber | shrine, mill, barracks, keep |
| Technocracy | institute froststone | library, mill, smithy |

Palette chart: `docs/qa/village_styles.png` (chart, not a
screenshot).

## Where it lives

- `godot/scripts/village_expansion.gd` — styles, building
  catalogue, build plans, growth state machine (`tick_day`),
  serialize/deserialize, selftest.
- `godot/scripts/site_gen.gd` — generated villages take their
  building types from the government plan and stamp with the
  government palette/heights; site dicts carry `style_name`,
  `palette`, `growth_stage`, `housing_capacity`. Expansion
  selftest runs inside `SiteGen.selftest()`, which main already
  calls.

## Hook-in still owed (integrator, main.gd)

The growth tick is module-complete and selftested; driving it
from the live world clock is the remaining wiring, deliberately
not done here because a parallel lane holds main.gd:

1. On world day rollover, for each spawned village site, load or
   create `VillageExpansion.new_state(site)`, call `tick_day`,
   persist `serialize(state)` in the world save keyed by
   `village_id`.
2. On a `built` event, stamp the new building (same palette path
   as `stamp_sites_into_chunk`) into loaded chunks / record it as
   a world edit so it survives reload; spawn arriving citizens
   through the existing villager/citizen path.
3. Surface stage/style in the village/Jade readout.

Until that lands: villages generate in government style with
government building types (live), and expansion over time is
coded + selftested, not yet ticking in play. Coded ≠ wired.
