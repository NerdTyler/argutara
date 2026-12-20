# Wiring Lane B — party arenas playable + civic ticks/panels

Base: v0.23.43. Owned files: `godot/scripts/wiring_b.gd` (new)
and this doc. **Integrated into `main.gd` in v0.23.44** (all
10 hooks below applied as written).

## 1. Party arenas: spleef / parkour / tower defense playable vs NPCs

Before: every party mode was the same generic arena — kill all
NPC mobs (which spawned as `combatant`, not a `MOB_DEFS` type,
so they fell back to boars) or time out with the pool "held".
Now the three modes with dedicated modules run on them:

- **Spleef (Ashfall Pit)** — `PartySpleef` 12×12, 2 snow layers
  (y=40 / y=36) at the existing party site (10000,40,10000),
  stone rim + spectate ledge. NPC agents run the grid, avoid
  cracking cells, drop a layer when their cell breaks, and
  break cells under opponents at a skill-scaled cadence. The
  player breaks cells by mining snow (4 Hz world poll turns a
  mined intact cell into a crumbling cell; broken cells clear
  in the world). Falling through both layers eliminates
  (player teleports to the rim to spectate). Sudden decay and
  the 120 s round timer come from the module.
- **Parkour (Spire Ascent)** — `PartyParkour` checkpoints with
  generated stepping platforms (gaps ≤4 horizontal, ≤1
  vertical, so every jump is makeable). NPC runners race the
  course at skill speed with skill-scaled falls back to their
  checkpoint. Player checkpoints register by proximity
  (2.6 blocks); falling 7+ below the next checkpoint respawns
  at the last one. First to the Belfry Summit wins; at the
  300 s match timeout the furthest runner wins (nobody past
  checkpoint 1 → full refunds).
- **Tower Defense (Bastion Hold)** — `PartyTowerDefense` lane,
  12 cobble pads, spawner gate, shrine bastion. 20 s prep
  (NPC defenders each raise up to 2 towers with their own
  gold; player places via `/party tower <type>` or by placing
  a lantern on a pad = Ember Brazier, refused placements
  return the lantern), waves auto-start when prep expires or
  early via `/party wave`, 10 s between waves. Enemies are
  husk/skeleton/hollow-walker bodies walking the lane; towers
  fire inside the module and kill rewards land in the tower
  owner's match wallet. Victory splits the prize among all
  defenders; defeat sends the whole pool to the named treasury
  as a repair fund. No bosses — standard archetypes only.
- NPC bodies are villagers driven by `party_body_tick`
  (sim position → node, mob-BT wander skipped, same guard
  shape as Lane A's citizen bodies).
- Other 11 modes keep the legacy generic arena unchanged
  (`try_start_party_match()` returns false for them).

### Prize money (no burned money)

Entry fees escrow at start: player's fee in coins (existing
named stake grant if broke), NPC fees from named
`npc_purse:<id>` sources, all into `escrow:party:<mode>` in
`wiring_b.ledger`. `payout_plan()` is pure and accounts for
the whole pool in every outcome: winner/winners share + 5%
house cut (matches `PartyModes.prize_split`) to a **named**
treasury recipient (`village_treasury:<x,z>` of the nearest
village, else `arena:treasury`); abort/leave/no-winner =
full per-entrant refunds; TD defeat = whole pool to the named
treasury. A burn/empty recipient forces refunds instead of a
sink. Payout applies exactly once (`paid` flag); NPC winnings
accumulate in `npc_purses` and are announced in chat.

## 2. Civic world-clock ticks

`civic_tick(delta, ctx)` — call every live-systems tick; day
work runs once per `floor(world_day)` rollover (idempotent
within a day, catch-up safe after load):

- **Stall leases**: `process_lease_expiries(day)` — expired
  stalls go vacant, stock moves to claimable escrow (nothing
  lost). Rollover also `reset_daily_caps()` and rotates every
  stall's featured deal.
- **Diplomacy**: `expire_treaties(day)` — lapsed truces/
  treaties return to neutral, pending proposals expire.
- **Court timers**: open cases stale ≥3 days and trials ≥7
  days fire a one-time reminder event; `banish_until_ts`
  expiry fires "Banishment lifted" (host passes unix
  `now_ts`). Verdicts are **never** auto-issued.
- **Tournament timers**: registration deadline (first seen
  +7 days): ≥2 entrants → bracket seeded; <2 → cancelled
  with full entry refunds into `ctx.wallets`. Seeded/
  in-progress ≥14 days → stale reminder, no auto-forfeit.
  `ctx.tournament_auto_seed=false` downgrades seeding to a
  reminder.
- **Faith**: `tick_blessings(delta)` every call; expiries
  announced.
- Every firing returns `{kind, text}` events; the host hook
  chats them. Director stays OFF in every module (asserted
  in selftest); prep/wave/deadline timers are match/civic
  rules, not a director. Canonical uniform tax is read from
  the modules (fascist 10 / standard 5 / oligarchy 1 /
  anarchist+warband 0), never redefined here.

## 3. Civic panels

The four module snapshots don't share one shape — only
diplomacy returns `{ok, rows}`; court returns cases/bounties,
faith returns rituals (and errors with no shrine), tournaments
return bracket rounds — so binding them raw into
`CivicPanels.bind_tab_snapshot` fails. `normalize_*()` maps
each into `{ok, rows:[{id,label,…}], controls,
initial_focus_index, treasury_recipient}` (diplomacy rows add
pending proposals; faith falls back to the blessing catalog
when no shrine exists). `refresh_civic_panels()` binds all
four tabs; `open_civic_panel(tab)` mounts the existing
`civic_panels` instance (build_ui once, action signal
connected once) and shows it.

`on_civic_intent()` routes panel actions exactly once
(idempotency keys): accept/decline treaty proposals, convene
trial, perform ritual (tithe = catalog minimum, recipient =
shrine's named treasury; burn recipient refused), apply
blessing, register tournament entrant (fee escrows inside
the module), seed bracket. Inspect actions just report.
Money only moves inside the modules, each with its named
recipient.

Commands: `/civic diplomacy|court|faith|tournaments|status`,
`/party status|leave|tower <type>|wave|gold` (bare `/party`
still starts a match).

## Exact main.gd hooks for the integrator

Line numbers are v0.23.43 `main.gd` as read for this lane;
anchors are quoted so they survive Lane C drift.

1. After line 71 (`const WiringA := preload(...)`):
   ```gdscript
   const WiringB := preload("res://scripts/wiring_b.gd") # Lane B party/civic
   ```
2. After line 523 (`var wiring_a = WiringA.new() ...`):
   ```gdscript
   var wiring_b = WiringB.new() # Lane B: party arenas + civic ticks/panels
   ```
3. After line 1198 (`wiring_a.setup(self) # Lane A`):
   ```gdscript
   wiring_b.setup(self) # Lane B
   ```
4. Line 4852, after the citizen body guard — party bodies:
   ```gdscript
   if wiring_a.citizen_body_tick(mobs[i], delta): # Lane A schedule body
       continue
   if wiring_b.party_body_tick(mobs[i], delta): # Lane B party body
       continue
   ```
5. Line 7407 `start_party_match()` — first lines become:
   ```gdscript
   func start_party_match() -> void:
       if wiring_b.try_start_party_match(): # Lane B spleef/parkour/TD
           return
       if party_config.is_empty():
   ```
   (rest of the legacy function unchanged for the other modes;
   the Party Modes menu button at line 13706 already calls
   `start_party_match`, no change needed there.)
6. Line 14455 `update_party(delta)` becomes:
   ```gdscript
   if wiring_b.match_state.is_empty():
       update_party(delta)
   else:
       wiring_b.host_party_tick(delta) # Lane B arena runtime
   ```
7. In `update_live_systems` (line 14234), before line 14335
   (`voice_session.set_ptt_held(...)`):
   ```gdscript
   wiring_b.host_civic_tick(delta) # Lane B civic world-clock
   ```
8. Commands, replacing lines 8614–8623 (`"party":` …
   `"ritual":` block) — bare `/party` still starts, subcommands
   and `/civic` route to Lane B, old info lines kept:
   ```gdscript
   "party":
       if parts.size() >= 2:
           add_chat(wiring_b.party_command(parts)) # Lane B
       else:
           start_party_match()
   "partymode":
       add_chat("Party modes: spleef (Ashfall Pit), parkour (Spire Ascent), towerdefense (Bastion Hold) — /party starts arena match")
   "civic":
       add_chat(wiring_b.civic_command(parts)) # Lane B panels
   "diplomacy":
       wiring_b.open_civic_panel("diplomacy") # Lane B
   "court":
       wiring_b.open_civic_panel("court") # Lane B
   "ritual":
       wiring_b.open_civic_panel("faith") # Lane B
   ```
9. Save: after line 12209 (`# faction_diplomacy ...`):
   ```gdscript
   f.store_line("# wiring_b " + JSON.stringify(wiring_b.to_dict()))
   ```
   Load: beside the `# civic_panels` branch (line 12559):
   ```gdscript
   elif line.begins_with("# wiring_b "):
       var parsed_wiring_b: Variant = JSON.parse_string(line.substr(11))
       if parsed_wiring_b is Dictionary:
           wiring_b.from_dict(parsed_wiring_b)
   ```
10. Selftest: after line 17118 (`WiringA.selftest()`):
    ```gdscript
    failures.append_array(WiringB.selftest()) # Lane B
    ```

Note: `wiring_b.gd.uid` does not exist yet — Godot generates
it on next editor/import pass, same as any new script.

## Gates

- `WiringB.selftest()` (hermetic, no host/disk): payout plan
  sums to pool with `burned == 0` for winner/winners/refund/
  treasury/no-winner and burn-recipient-forces-refund; layout
  cell counts + spleef cell round-trip; full NPC spleef match
  to a winner; parkour player checkpoint + fall-respawn
  teleport + NPC winner; TD player tower placement/gold, NPC
  defenders build, match finishes, payout accounted; abort
  refunds; civic day jump fires stall lease expiry (+stock
  escrow claimable), treaty expiry to neutral, court stale,
  tournament deadline seed and cancel-with-refund, blessing
  expiry, banish expiry, same-day idempotence; all four panel
  snapshots normalize/bind with rows; intent exactly-once;
  canonical tax rates; all directors OFF; persistence
  round-trip.
- Run for this lane:
  `Godot_v4.8-stable_linux.x86_64 --headless --path godot
  --script /tmp/wiring_b_runner.gd` →
  `WIRING_B SELFTEST PASS` (exit 0; OpenXR loader noise only).
  Full `--selftest` boot was not run — `main.gd` hooks above
  are not applied yet, so it would not exercise this lane.

## Honest cuts

- Arena runtime is host-simulated single-player/host-side;
  no multiplayer replication of Lane B matches (module
  `to_dict`/`from_dict` exist for a future sync slice).
- TD balance is the module's: 20 lives vs ~15 total leak
  damage means a no-tower defense still "wins" by survival;
  defeat needs leaked damage ≥ lives. Not retuned here.
- Spleef player cell-breaking is poll-based (4 Hz), so a
  mined cell starts crumbling up to 0.25 s late.
- Court/tournament first-seen days are wiring state (saved
  via hook 9); a case filed before this lane ships starts
  its stale clock at first tick after wiring.
- Panel rows are label+id; rich per-row detail (evidence,
  bracket rounds) stays in the module snapshots for a
  follow-up UI slice. Ritual intent always tithes the
  catalog minimum from the first shrine.
