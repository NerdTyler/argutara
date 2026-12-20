# MC Parity Gaps — clean-room study diff (2026-12-20)

Source: Tyler-uploaded clean-room study HTML (loops/features/
restrictions, Java 26.4.1 behavior) diffed vs Argutara v0.23.47+
and docs/MC_PARITY_STUDY.md (v0.23.17). Behavior only; no Mojang
code/assets/names in-game; no creepers; bosses deferred
(has_boss: false); death loot = non-degenerating grave (ruling,
diverges from 5-min despawn on purpose); drop=G, cast=Q/RB;
infinite map, no fake LOD; uniform gov tax, 0 burned; Director OFF;
Runewire quasi-connectivity explicitly disabled.

## Already covered (do not rebuild)
Harvest rules, 20 TPS scheduler, fluids, 2x2/3x3+list crafting,
light propagation, grave+death marker, difficulty, infinite chunks,
enchant/anvil math (cap 39, 15 shelves), runewire signal/observer/
comparator/push-12, villager workstations/gossip/restock-2/hero
discount, mob A*/pack/morale, dimension content (no bosses),
letters NIP-17 shape (plaintext ruling OPEN), races fidelity audit
(invented entries flagged, ruling OPEN), federation stages
(author allowlist fail-closed, auto-peace OFF flagged).

## Implemented in this queue (module-level, selftest-gated)
1. station_depth: whetstone, shape-cutter, map table, template
   forge, compost, hearth-fire, loom.
2. automation_depth: funnel, ejector edges, ward pyramid,
   tide ring, fullness signal.
3. survival_qol_depth: saturation/exhaustion/regen, portable
   storage non-nestable, drag-distribute, fishing odds,
   spawn/despawn bands.

## Honest remaining gaps (ranked, not faked as done)
P0 per-stack item metadata + save migration (blocks live
enchant/anvil/grindstone identity); block-state geometry
(stairs/slabs/doors collision+facing); in-world placement/wiring
for runewire/stations/automation (modules exist, blocks don't);
furnace-family timed block entities; status-effect HUD/potions
live wiring; combat charge/crit/shield live wiring; rivers
carved + ocean/jungle/savanna biomes; world height 64 vs 384
and day length 10 vs 20 min (Tyler decisions); transport
placeable rails/boats/mounts; portal linking rules; gamerules
parse/apply verification; JEI-style uses/drops lookup;
accessibility subtitles/remapping consumption.
