# Argutara Parity Phase — Lane 3: Villager Economy Depth

**Module:** `godot/scripts/villager_econ_depth.gd` (`class_name VillagerEconDepth extends RefCounted`)  
**Branch:** `contrib/gemini/villager-econ-depth`  
**Base:** `main @ f7bb93a` (`v0.23.18`)  
**Status:** Standalone module; **zero edits to `godot/scripts/main.gd`**.

## Godot 4.8 `class_name` Trap Fix

When integrating into callers or test harnesses, never shadow the class name with the preload constant:

```gdscript
const VillagerEconDepthMod := preload("res://scripts/villager_econ_depth.gd")
```

Inside `static func selftest() -> Array`, this module uses `load("res://scripts/villager_econ_depth.gd")` with untyped variables (no `VillagerEconDepth.new()`).

## Scope & Clean-Room Parity Rules

1. **Profession Workstations (all 8 professions)**
   - Professions: `farmer` (`harvest_mill`), `blacksmith` (`ember_anvil`), `fletcher` (`fletching_bench`), `mason` (`chisel_table`), `cartographer` (`survey_desk`), `cleric` (`shrine_lectern`), `leatherworker` (`tanning_vat`), `librarian` (`codex_lectern`).
   - Lifecycle: `register_workstation()` -> `claim_workstation()` -> `bind_workstation()` -> `record_work_visit()` / `release_workstation()` / `orphan_workstation()` / `reclaim_orphaned_workstation()`.
   - A villager must complete a daily work-visit to their bound workstation during work hours (`8..17`) before restocking.

2. **Gossip Propagation**
   - Five typed memories: `minor_positive`, `major_positive`, `minor_negative`, `major_negative`, `trading`.
   - Daily decay applied once per game day via `decay_daily_gossip(game_day)`.
   - Strict player-to-player isolation under `gossip_memory[villager_id][player_id][memory_type]`.
   - Bounded rumor ring (`MAX_RUMOR_RING := 128`) per villager.

3. **Restock Rules & Price Clamping**
   - Max `2` restocks per game day (`MAX_RESTOCKS_PER_DAY := 2`), strictly during work hours (`8..17`), requiring a matching daily work-visit.
   - Supply exhaustion sets `exhausted = true` and `supply_lock = true` until a valid restock clears it.
   - Price multiplier safely clamped to `[0.5, 2.0]`.

4. **Raid-Defense Discounts ("Hero of the Hearth") & No-Burn Tax Routing**
   - Timed faction discount granted after defending a settlement raid (`HERO_MAX_DISCOUNT_BPS := 2500`, non-stacking cap).
   - Tax is computed strictly on **net price** after discount using canonical `ArgutusSystems.TAX_RATES`:
     - `fascist`: 1000 bps (10%)
     - `monarchy`, `junta`, `theocracy`, `feudal`, `technocracy`, `republic`, `collective`: 500 bps (5%)
     - `oligarchy`: 100 bps (1%)
     - `anarchist`, `warband`, `wilderness`: 0 bps (0%)
   - Tax routes to the named treasury (`treasury_id`); **zero burned coins** (`burn_bps: 0`, `burned_coins: 0`).

5. **Federation Wire Format (`kind: 30078`)**
   - Tags: `[["d", "argutara-villager-econ-depth"], ["t", "argutus-fed"], ["node", node_id], ["idempotency-key", ...], ["actor-npub", ...]]`
   - Content JSON: `{seq, instance, ts, type, prev, data}`
   - Deduplication: bounded ring `MAX_APPLIED_IDS := 8192`.
   - Conflict resolution: Last-Write-Wins `seq > ts > node_id > id`.

## Recommended Wiring Points (for Gord / Integrator)

- **`villager_trades.gd`**: Delegate workstation ownership, restock eligibility, gossip multiplier, and net-price tax quotes to `VillagerEconDepthMod`.
- **Day-cycle tick**: Call `decay_daily_gossip(game_day)` once per day transition.
- **Raid completion hook**: Call `grant_hero_of_hearth(player_id, faction_id, game_day)` for defenders.
- **Federation relay**: Route `kind: 30078` events with `d = "argutara-villager-econ-depth"` to `import_villager_econ_event()`.
- **Director**: Remains `DIRECTOR_DEFAULT_ENABLED := false`.

## Honest Cuts / Pending Local Checks

- No Godot 4.8 binary is installed in the sandbox VM, so live headless `selftest()` execution is pending on a Godot 4.8 host.
- Schnorr `sig` verification/signing belongs in Gord's relay layer and is intentionally excluded here.
- Integration into `godot/scripts/main.gd` is intentionally omitted per strict contributor rules.
