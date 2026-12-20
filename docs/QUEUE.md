# Argutara queue

Deferred and queued work, newest ruling first. This file is the
parking lot for things explicitly *not* being done in the current
pass, so they don't get re-pitched or half-built. Detail behind each
item: `docs/DO_IT_ALL.md` (2026-12-19 gap audit).

## Deferred: bosses → later combat update

- **No boss work until the combat update.** Ruled 2026-12-19 for the
  do-it-all pass: no new bosses, no boss arenas/phases/loot, no
  boss-bar expansion. The existing primitive stays as-is
  (`crownless_king` mob + `/boss` spawn + boss-bar UI) — it is not
  the combat update and shouldn't grow by accretion.
- When the combat update opens, it should probably take armor/gear
  with it: armor slots are currently UI labels and `armor_points`
  is never set by worn gear (DO_IT_ALL.md, gear sets = missing).
  Bosses without gear progression would land flat.

## Queued: wire polish_systems.gd into main.gd

`godot/scripts/polish_systems.gd` landed standalone (2026-12-19,
not wired, not committed). Wiring slice, in dependency order:

- [ ] Preload + instance in main; call `PolishSystems.selftest()`
      from the main selftest lane.
- [ ] Particle bursts at event sites: block break/place, mob hit/
      crit/death, xp/level-up, enchant, splash, land, eat. Tint
      block_break by block material color; quality from
      accessibility apply-plan.
- [ ] Hand viewmodel node (held item + hand) driven by
      trigger_swing/update_swing + bob_pose + equip_pose.
- [ ] Own player body node for third person (reuse avatar builder);
      third_person_offset with raycast clearance.
- [ ] Ambience synth loops (cave drips, rain, thunder, birds, wind,
      water, night insects, rumble) + loop players fed by
      update_ambience gains/events; captions to HUD when subtitles
      on; lightning flash scaled by flash_scale.
- [ ] Toast queue HUD panel replacing single-label toast();
      enqueue_recipe on ingredient pickup, not just craft-panel
      refresh; persist seen recipes in the save.
- [ ] Accessibility options page backed by validate_accessibility /
      presets / apply-plan (subtitles, reduce_flashing,
      reduced_motion, text_scale become real; add auto-jump,
      auto-swing, high-contrast HUD).
- [ ] Replace inline auto-tune (main sys_tick) with
      update_autotune controller; keep slider as manual lock.
- [ ] Tutorial objective line on HUD from tutorial_next flags.

## Queued: gaps from the do-it-all audit

- [ ] Armor items + equipping + set bonuses (gear sets missing).
- [ ] ECS citizens materialize bodies via on_promote/on_demote;
      seed citizens per region as sites enter range, not once.
- [ ] NPC dialogue: barks/rumors/trade talk at minimum; dialogue
      trees + per-NPC memory if it earns it.
- [ ] Carve region river polylines into chunk generation (banks,
      depth, flow direction) — data already generated.
- [ ] Company shopfronts + market-stall stock/prices (companies and
      stalls are state/structure only today).
- [x] Faction claim protection (Gemini contrib v0.23.19; map overlay drawn + wired v0.23.20) for site_gen claim_radius + block
      placing; player land claims + map overlay.
- [ ] Friends persist + real presence; social party (invite, party
      chat, markers); relay server/world browser listings with real
      players/ping/MOTD.
- [ ] Chest loot per structure table (consume world_content2
      blueprint loot), rarity tiers, unique/named drops.
- [ ] Enchanting table interaction + per-item enchant storage +
      applied effects (inventory is item→count today).
- [ ] Unify the three structure systems' loot/claim rules
      (main villages vs site_gen vs world_content2).

## Not queued / settled

- Fake LOD landscape stays off (Tyler ruling 2026-12-19): real
  chunks + fog at render-distance edge. Auto-tune must respect it.
- Party Modes minigames are live and separate from social party.
