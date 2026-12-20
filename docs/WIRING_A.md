# Wiring Lane A — live gameplay integration

Base: v0.23.42. Owned files: `godot/scripts/wiring_a.gd` (new),
this doc, and the minimal `godot/scripts/main.gd` hooks listed
below. No version bump, no publish, no commit (integrator's call).

Five module-only systems are now live:

## 1. Citizen schedules → visible bodies moving by schedule

- Citizens seeded from SiteGen rosters into EcsRtsim are also
  registered in `CitizenSchedules` (profession → schedule role:
  smith→blacksmith, innkeeper→merchant, carpenter→builder,
  miller/herbalist/hunter/miner/fisher→farmer, others direct).
  Anchors: home/work as seeded; market = center+(6,−4),
  tavern = center+(−6,4), plaza = site center, shelter = home.
- `wiring_a.citizen_tick(minute)` runs in `update_live_systems`
  **before** `ecs.tick`: `resolve_target` picks the activity for
  the clock minute and the ECS job destination is set to that
  anchor (`dest_kind="task"` with a long current task so arrival
  parks at the anchor and ECS work-hours defaults cannot send
  them home early; sleep uses `dest_kind="home"` + intent sleep).
- Behavior tree keeps urgent intents only (flee/eat/engage/
  respond_alarm/call_backup); routine BT work/idle/go_home/sleep
  is suppressed via `citizen_intent` so it cannot fight the
  schedule. After flee/eat finishes, the schedule re-asserts.
- Visible bodies are the existing `reconcile_citizen_bodies`
  villager mobs. `citizen_body_tick` in `update_mobs` suppresses
  mob-BT wander for schedule citizens: node position/facing/walk
  animation follow the ECS (schedule) position.
- Cut/limit: citizens still seed once, from the player's starting
  region roster (existing behavior, unchanged); schedule state is
  re-derived from the clock, not saved (anchors are deterministic
  from the site). Alert modes (raid/storm shelter) exist in the
  module but no live event sets them yet.

## 2. Flora content → worldgen placement

- `stamp_flora` runs in `generate_chunk` after dimension
  transform and at the tail of `generate_chunk_mirror`, so
  Rust-bridge and GDScript-mirror chunks stay byte-identical
  (the second stamp is idempotent; dimension flora blocks are
  transform-stable), after player edits are overlaid; it only writes AIR
  (WATER for aquatic) cells above suitable ground and skips any
  player-edited cell, so builds and removals always win.
- Species per column is deterministic from (world_seed, x, z):
  rarity-weighted pick from `ContentPacks.flora_for_biome`, then
  a rarity density gate (common 3.0%, uncommon 1.8%, rare 0.8%,
  relic 0.3%; trees ×0.25). Spawn clearing (8,8)±7 stays clear.
- Biome keys: plains→realm_plains, desert→ashland, tundra→taiga,
  swamp→marsh, darkwood→hollow, pine→taiga; height ≥44→highland,
  height ≤24 in pine/plains→coast; emberdeep/hollow dimensions
  use their own flora. All eight content biomes occur.
- Growth forms reuse existing blocks: tree = 2-log sapling tree
  with leaf cap (log/leaf species by biome), shrub = thornbush,
  aquatic = kelp, fungus = coral, moss = dark leaves,
  grass/herb/flower/fern/reagent = mature crop form. The
  look-at (jade) label names the actual species, rarity, and
  reagent for the column.
- Cut: flora reagents are named, not yet dropped as items on
  harvest (crop-form flora drops its crop produce/seed like wild
  crops); custom-pack flora layers in via `flora_for_biome` but
  no live pack loader feeds `custom_flora` yet.

## 3. Localization es/zh → UI strings actually switching

- `bind_ui` walks the control tree and remembers the English
  text of every Button/Label/CheckBox that exactly matches a
  translatable string; `apply_locale` re-texts them from
  `LocalizationTables` (en/es/zh), `localization.gd`
  (en/es/zh-CN/zh-TW), and a small `EXTRA_UI` table in
  `wiring_a.gd` for menu/pause strings the tables lack
  (Singleplayer, Multiplayer, Game Menu, Save & Exit, …).
- Switching happens live from the Options → Language button and
  `/lang`, is applied on menu build and pause open, and the
  objective tracker frame localizes with it. Language choice
  persists through the existing options save.
- Cut: dynamic strings (counts, item names, chat, quest titles)
  stay English; zh-TW falls back to zh-CN table strings where
  no Traditional entry exists. CJK font pack (UI-04) unchanged.

## 4. Tutorial quests → HUD objective tracker

- Top-left objective label shows current quest (n/12, title,
  progress/target, summary, KBM or controller hint), hidden in
  menu/server/pause and when skipped/finished. `/tutorial`
  prints it; `/tutorial skip|reset` work.
- Real actions advance the chain at their success points:
  drop (G), harvest drop, any craft (both craft paths), place
  block, place lantern (hearth), place conduit (runewire),
  `/claim create`, villager trade, equip armor, grave recovery,
  shrine cleanse, and entering a new biome (tracker tick).
- Coin rewards auto-claim through `claim_reward` with the
  explicit `starter_grant` source (no burned money, source is
  named; double-claim is blocked by the module) and land in
  inventory as coins. Progress persists via the existing
  `tutorial_quests` save line.
- Cut: `reward_item` strings (e.g. `item:torch_bundle`) have no
  inventory-id mapping yet, so only coins are granted; any craft
  counts for the workbench quest, any harvested drop counts as
  gathering.

## 5. Biome ambience → audio playback

- The 0.25 s ambience block now calls
  `wiring_a.ambience_tick` instead of the polish/world_life rig:
  `BiomeAmbience.resolve_mix(biome, minute, weather, hollowing,
  underground)` → `step_mix` crossfade → three live
  `AudioStreamPlayer` layers (bed, weather, tension) using
  world_life's synthesized loop beds mapped by cue id, gain from
  the mix `gain_db`/`tension_db` × SFX volume, pitch from the
  mix lowpass. Scatter pool cues fire timed synthesized
  one-shots (interval/jitter from the table). Subtitle caption
  shows `[ambience: biome · cue]`. Stops on exit to title,
  volume 0, and dedicated server.
- Weather mapping: snow→fog, emberdeep clear→ashfall.
- Cut: lowpass/reverb are approximated by pitch (no audio-bus
  effects are created); thunder flash from the old rig is gone
  (it was unused by main.gd); the old polish ambience channels
  no longer play, so per-channel birds/rain gains are replaced
  by the BiomeAmbience table's bed/scatter design.

## Every main.gd touch (line numbers at time of writing)

| Line | Hook |
| --- | --- |
| 71 | `const WiringA := preload(...)` |
| 523 | `var wiring_a = WiringA.new()` |
| 1198 | `_ready`: `wiring_a.setup(self)` after `build_hud()` |
| 1637 | `generate_chunk`: dimension transform, then `stamp_flora`, return |
| 1823 | `generate_chunk_mirror` tail: same `stamp_flora` (bridge/mirror byte parity; second stamp idempotent) |
| 3294 | harvest drop → `tutorial_action("gather_material")` |
| 3343 | place success → `tutorial_place(place_block)` |
| 3573, 3808 | both craft paths → `tutorial_action("craft_tool")` |
| 4226 | grave recovery → `tutorial_action("recover_grave")` |
| 4852 | `update_mobs`: `citizen_body_tick` guard + continue |
| 5701 | armor equip → `tutorial_action("equip_gear")` |
| 6425 | trade success → `tutorial_action("market_trade")` |
| 7003 | shrine cleanse → `tutorial_action("cleanse_shrine")` |
| 8433 | `set_pause_visible`: `apply_locale(language)` on open |
| 8456 | `exit_to_title`: `ambience_stop()` |
| 8767 | `/tutorial` → `tutorial_command(parts)` |
| 8792 | `/lang`: bind + apply locale |
| 9453 | drop item → `tutorial_action("drop_item")` |
| 9497 | jade label: flora species line |
| 11531 | `/claim create` ok → `tutorial_action("claim_land")` |
| 13245 | Options language button: bind + apply locale |
| 13872 | `build_menu` tail: bind + apply locale |
| 14276 | near_fn: `citizen_intent` wraps BT intent |
| 14315 | citizen seeding: `register_citizen(...)` |
| 14318 | `citizen_tick(minute)` before `ecs.tick` |
| 14473–14485 | ambience block: biome key, `wiring_a.tick`, `ambience_tick` (replaces world_life rig call) |
| 17118 | `sys_selftest`: `WiringA.selftest()` |

## Gates

- `WiringA.selftest()` (in `sys_selftest`): locale switching on a
  bound button es→zh→en; all 8 flora biome keys reachable,
  deterministic species, stamp places flora, edited cells never
  overwritten; citizen market destination at 12:30, body moves
  toward it under `ecs.tick`, sleep/home at midnight, BT flee
  still wins; tutorial drop+gather advance and pay coins once;
  ambience cue→channel mapping, weather mapping, scatter synth.
- Headless `--selftest` and `--single`/`--menu` boots: see lane
  report for exact output.
