# Argutara world life: rivers, NPC dialogue, citizen bodies, ambience

Lane C module, 2026-12-19, against v0.23.17. One new standalone
module, `godot/scripts/world_life.gd` (`class_name WorldLife`,
`extends RefCounted`), closing three gaps from `docs/DO_IT_ALL.md` /
`docs/QUEUE.md`:

1. **Rivers carved into chunks** — region hydrology polylines become
   deterministic chunk-local block edits (channel, depth profile,
   banks, bed, flow) that never overwrite player edits.
2. **NPC dialogue** — data-driven dialogue trees, barks, rumors and
   per-NPC memory, plus **ECS citizen body** spawn/despawn/seed plan
   data so RTSim citizens can materialize.
3. **Ambience audio** — synthesized seamless loop streams + one-shots
   for every `polish_systems.gd` ambience channel, with a mixer
   plan/rig driven by polish gains, events and captions.

**Status: module-level, not live.** Nothing is wired into `main.gd`
yet (no main edits in this lane, nothing committed/published).
Everything is pure data / pure functions except the optional
ambience rig's `AudioStreamPlayer`s, so the whole module is
headless-selftestable: `WorldLife.selftest() -> Array` of failure
strings, empty = pass, same convention as the other lane modules.

Determinism rules throughout: no global RNG, no wall clock.
Variation comes from `hash2(seed, x, z, salt)`, FNV string hashes
and explicit day/time arguments, so server, client, replay and
chunk-border neighbours derive identical results.

---

## 1. Rivers

Input is `region_worldgen.gd` hydrology output verbatim:
`{id, source, mouth, points: [Vector2i world], width: 2..4, flow,
crosses_border}` — points ~16 blocks apart, source first, mouth
last. Real rivers on the default seed run 4–11 points (~48–160
blocks, width mostly 2): streams, not Amazon. The walk cap allows
~1536 blocks in theory.

### Algorithm

- `prepare_river(river, height_fn, opts)` densifies one polyline
  and grades a water level along it from main's `height_at_local`
  (authoritative terrain; region `elevation_at` is placement-grade
  only and must not set water levels). Raw level = terrain − 1
  (surface one block below bank top), clamped to sea level, then
  slope-limited both directions (max 1 block per 6) with one
  smoothing pass — road grading, so a terrain rise the region walk
  didn't see becomes a shallow reach instead of a tunnel, and a dip
  becomes a stepped fall instead of a floating sheet.
- `river_chunk_plan(cx, cz, prepared_rivers, height_fn, opts)`
  resolves every column of one chunk against the prepared rivers:
  distance to nearest segment (segment-bbox reject keeps per-chunk
  cost flat), arc position → graded level + channel half-width
  (narrow spring at source, flared mouth, flow adds girth).
  - **Channel** (`dist <= half_width`): bed block (gravel/sand/mud
    by biome + hash), water column (centre depth 2, width-4 rivers
    3, edges shoal to 1), ice surface in tundra, sparse kelp in
    deeper non-tundra/desert water, air-clear of generated
    terrain/trees above the surface.
  - **Bank ring** (next 1.6 blocks): gentle banks reskinned
    sand/gravel/mud/dirt/snow by biome, shallow banks beach-filled
    up to water level, cliffs (terrain > water + 2) left alone.
  - **Mouth merge**: columns already below sea level are skipped —
    ocean/lake fill owns them.
  - Overlaps resolve to the most-inside channel, river-id lexical
    tie-break. Edits are sorted `(x, z, y)`, deduplicated per cell,
    each carrying `pos`, chunk-`local`, `block`, `kind`
    (`water|ice|kelp|bed|bank|clear`), `river_id`, `water_y`,
    `depth`, `flow_dir`, `flow_speed`.
- Border seamlessness is structural: a column's resolution is a
  pure function of (seed, river, height_fn, column), computed from
  the *whole* polyline profile, never from chunk-local state.
- `river_at(x, z, prepared_rivers)` is the gameplay query:
  in/near river, depth, water_y, flow direction/speed (current
  push, fishing, ambience `near_water` via `near_water_from_query`).
- Instance caches: `rivers_for_chunk(seed, cx, cz, radius=1)` reads
  cached hydrology facets of the 3×3 surrounding regions
  (~3.5 ms per uncached region measured, 25 regions in 87 ms;
  zero once cached), `prepared_for()` caches graded profiles by
  `seed|river_id`, `chunk_river_plan()` is the one-call path.
  `clear_caches()` on world-seed change. Radius 2 is available if
  a seed ever grows a monster river.

### Player-edit protection (two layers)

1. **Explicit**: `opts.protected` (Dictionary with `Vector3i` keys —
   main's `edits` dict drops straight in — or an Array of
   `Vector3i`) / `opts.protect_fn(pos) -> bool`. Matching edits are
   dropped from the plan and counted in `stats.protected_skipped`;
   `stamp_river_plan()` re-checks at apply time, so a bridge, dam
   or bank house survives even a stale plan applied to a live chunk.
2. **Wiring order**: stamp into chunk data *before* main overlays
   its edits dict (as `generate_chunk` already does for site
   stamps), so edits win even if the caller forgets layer 1. Note
   the mirror path (`generate_chunk_mirror`) applies edits inside
   the data before `stamp_region_sites` runs — there, layer 1 with
   `protected = edits` is load-bearing, not belt-and-braces.

Carving only writes generated terrain, never below y=1, and only in
the `realm` dimension (`opts.dimension` gate). River water is
static source water like ocean fill; `flow_dir/flow_speed` are data
for current push/fishing/ambience, not fluid simulation. If a
player breaks a bank, main's scheduled fluid ticks take over from
there, same as the sea.

### Wiring (main.gd)

```gdscript
const WorldLife := preload("res://scripts/world_life.gd")
var world_life = WorldLife.new() # one per world; clear_caches() in set_world_seed

# In stamp_region_sites(data, cx, cz), BEFORE SiteGen buildings so
# foundations/bridges win over the channel, and before the edits
# overlay in generate_chunk:
var plan = world_life.chunk_river_plan(world_seed, cx, cz,
    func(x: int, z: int) -> int: return height_at_local(x, z),
    {"biome_fn": func(x: int, z: int) -> int: return biome_at_local(x, z),
     "protected": edits, "dimension": dimension})
WorldLife.stamp_river_plan(data, cx, cz, plan, {"protected": edits})
```

Because the stamp runs on chunk data after both the Rust bridge and
the GDScript mirror produce it, both paths carve identically — no
Rust mirror change needed. Sharing one region-data cache between
`SiteGen.sites_for_region` (whose facets already include hydrology)
and `rivers_for_chunk` would avoid generating hydrology twice;
correctness does not depend on it.

---

## 2. NPC dialogue, memory, rumors, barks

An NPC's social state is one plain-data ECS component, `"dialogue"`
(JSON-safe, survives body despawn and `EcsRtsim.serialize()`):

```gdscript
{npc_key, name, job, village, faction, tree: "citizen",
 personality: {warmth, gossip, greed, piety, courage}, # 0..1
 memory: {affinity: -100..100, met_count, last_met_day, flags: {},
   known_rumors: [rumor dicts], topics: [], trades, gifts,
   offenses, last_bark_at}}
```

- `npc_key(site_id, index, name)` is stable across region
  regeneration; `personality_for(key, job)` is deterministic from
  identity with bounded profession leans (merchants greedier,
  priests pious, innkeepers gossipy…).
- `dialogue_component(npc)` builds/normalizes the component,
  preserving saved memory.
- `record_event(memory, event, day, detail)` — met/trade/gift/help/
  quest_done/rumor_shared raise affinity, insult/theft/
  witnessed_crime/attack lower it (clamped, offenses counted).
  `decay_memory(memory, days_absent)` cools affinity toward 0
  (grudges slower than fondness), forgets expired rumors, never
  drops flags/counts.

### Trees

`DIALOGUE_TREES["citizen"]` is data: nodes `{text, choices: [{id,
label, next, when, effects}]}`. Greetings branch on memory
(stranger / met / friend ≥ +40 / hostile ≤ −40); topics cover work
(per-job nodes for farmer/smith/priest/merchant/guard/herbalist/
miner/fisher/innkeeper + default, via the `job_topic` alias),
village/faction/tax, rumors, trade, quest hints, blessing, amends
(hostile path, offered once via flag). Text templates fill
`{name} {job} {village} {faction} {government} {tax_rate} {player}
{river_name} {rumor}`.

Conditions (`when`, all must hold): `min/max_affinity`,
`met_before`, `job_in`, `weather_in`, `time_in`
(day/night/dawn/dusk), `flag`, `not_flag`, `has_rumor`, `gold_min`,
`hollowing_max`, `hunger_max`, `energy_min`. The trade choice hides
itself at hollowing > 60, mirroring main's existing refusal.

`start_dialogue(npc, ctx, memory?) -> session` and
`choose_dialogue(session, choice_id, ctx) -> session` are a pure
state machine. Sessions carry presented `text`, filtered `choices`
(id + label), working `memory`, `history`, `ended`, and `effects`.
Effects are **intents main executes** — `open_trade`, `quest_hint
{topic}`, plus `affinity`/`set_flag`/`learn_rumor` which are also
applied to session memory immediately so the tree can branch on
them. This module never moves coin or items: no burned money here.
Unknown/filtered choices return the session with `error` set.
`validate_dialogue_trees()` proves structure (all `next` resolve,
unique choice ids, every node reachable, greetings present).

`trade_terms(npc, memory, ctx)` gives trade talk + pricing guidance
(`refuses`, `price_mult` 0.85–1.15 from affinity + greed, `line`).
Main's `execute_trade` stays authoritative for coin/tax; wiring may
multiply base price by `price_mult` or ignore it.

### Rumors

Generated from world **facts** main passes in — never invented
places; absent facts produce fewer rumors. `make_rumors(facts, day)`
covers contested borders, ruins (blighted or guarded), ore
affinity, danger, blight susceptibility, rivers, faction/government/
tax, weather, village. Each rumor: `{id, kind, subject, text,
truth, day_created, expires_day}`.
`rumors_for_npc(npc, rumors, day)` is the deterministic subset an
NPC knows (gossip + job: merchants/innkeepers hear most).
`learn_rumor` dedupes and caps at 12; `rumor_to_tell` picks the
day's unexpired rumor; `gossip_exchange(a, mem_a, b, mem_b, day)`
lets two citizens swap one rumor each on a gossip beat.

### Barks

`bark(npc, memory, ctx) -> {kind, text, cooldown_s}` with priority
threat > storm/rain > hungry/tired (ECS needs) > hostile > night >
friend > job work > greeting/idle. Selection is deterministic per
(npc, kind, 6-hour bucket) so lines don't shuffle per frame.
`should_bark(memory, dist, now_s, kind)` gates distance (≤14) and
per-kind cooldown; main stamps `memory.last_bark_at` when one fires.

### Wiring (main.gd)

- **Interact**: in `interact_action()`'s villager branch (and for
  ECS body mobs, §3), build `npc` from the mob's `dialogue`
  component (or mob name/profession/home for legacy villagers),
  `ctx` from live facts (day/hour/weather, village/faction/
  government/tax from `nearest_village`/site, `river_name` from
  the nearest prepared river, `rumor` = `rumor_to_tell(...)` or a
  fresh `rumors_for_npc(make_rumors(facts))` pick, `hollowing`,
  player gold, ECS needs). Render `session.text` + choice buttons
  (both-controls: focusable, controller-selectable like the craft
  panel); on choice, `choose_dialogue`, execute `new_effects`
  (`open_trade` → existing trade UI, `quest_hint` → chat/journal),
  write `session.memory` back to the ECS component / mob dict.
- **Events**: `record_event` on trade completion, gift, theft,
  witnessed crime, attack — wherever main already detects them.
- **Barks**: 1–2 Hz ticker over materialized bodies within 14
  blocks; show as nameplate bubble or chat line; stamp cooldown.
- **Rumors/gossip**: refresh fact rumors when a region/site enters
  range; run `gossip_exchange` on a daily/far-tier beat between
  same-village citizens, not per frame.

---

## 3. ECS citizen bodies

`EcsRtsim` citizens are bodiless until main materializes them; this
is the plan layer between the ECS store and main's mob system. Pure
dictionaries, no nodes.

- `body_plan(ecs_id, comps, ctx)` → `{action: spawn|keep|despawn|
  none, reason, pos, dist, tier, anim_state, …}` plus, for
  spawn/keep, appearance + identity: `mob_type: "villager"`, name,
  profession, `npc_key`, robe colour (profession base tinted toward
  faction hue), deterministic scale 0.95–1.05, nameplate
  `"Name the job"` + visibility distance, `purse` (citizen wealth),
  `home`, advisory `yaw`/`moving`. Bodies follow NEAR tier (0) **and**
  radius, whichever is stricter: spawn ≤ 80, despawn > 112
  (hysteresis inside/around ECS `near_radius` 96), dead citizens
  and non-realm dimensions despawn, citizens in dialogue/trade
  (`ctx.protected_ids`) never despawn mid-conversation.
  `anim_state` maps job state → walk/flee/work/sleep/eat/idle.
- `reconcile_bodies(citizens, existing_bodies, ctx)` reconciles a
  whole snapshot `[{id, comps}]` against `{ecs_id: mob_id}`:
  `{spawn, despawn, update, deferred}`, nearest-first, capped
  (`max_bodies`, default 24; over-cap spawns defer, they don't
  vanish), and bodies whose entity vanished retire with
  `reason: "entity_gone"`. Deterministic order: distance, then id.
- `promote_plan` / `demote_plan` adapt the same logic to
  `EcsRtsim.on_promote/on_demote(id, comps)` hook signatures.
- `seed_plan_for_site(site, existing_keys, height_fn)` fixes
  seed-once: per-village roster → spawn-ready
  `{npc_key, components, tags, role, home_pos, work_pos}` including
  the `dialogue` component, deduped by `npc_key` against
  already-seeded citizens. Home/work offsets mirror main's current
  seeding ring so citizens travel between distinct posts.

### Wiring (main.gd)

- **Seeding**: replace the `ecs_citizens_seeded` once-block in
  `update_live_systems` with per-region seeding as sites enter
  range: collect existing `npc_key`s from
  `ecs.query(["dialogue"])`, then for each village site
  `seed_plan_for_site(...)` → `ecs.spawn(components, tags)`,
  `ecs.ensure_citizen`, `ecs.assign_job(role, work_pos, home_pos)`,
  `citizen_trees[id] = BehaviorTree.tree_for_role(role)`.
- **Bodies**: after `ecs.tick(...)` (or via the promote/demote
  hooks), snapshot `ecs.query(["citizen", "position"])` into
  `[{id, comps: ecs.components_of(id)}]`, keep an
  `ecs_id -> mob` map, `reconcile_bodies(...)`, then apply:
  spawn → `spawn_mob(plan.mob_type, plan.pos)` + copy
  name/profession/purse/home, `mob.ecs_id`, `mob.npc_key`,
  `node.scale *= plan.scale`; update → `mob.pos/yaw`, anim state;
  despawn → `node.queue_free()`, erase mob. ECS state (needs, job,
  dialogue memory) is untouched by despawn and keeps simulating in
  far/dormant tiers. Nameplate rendering is main's (plan carries
  text + distance).

---

## 4. Ambience audio

`PolishSystems` owns the mixing brain (gains, thunder/chirp events,
captions); this section owns the sound. Original synth, no samples,
MIT like `combat_sounds.gd`.

### Loop specs

Every polish channel gets a seamless loop bed — birds is a distant
chorus bed under the chirp one-shots, thunder a low storm-rumble
bed under strike one-shots. 22050 Hz 16-bit mono, generated lazily
on first audible use and cached (~3 MB total if all eight ever
generate; a surface player only pays for channels they hear).

| channel | loop | trim | synth |
|---|---|---|---|
| birds | 12 s | −7 dB | sparse FM chirp motifs over faint leaf noise |
| rain | 6 s | −4 dB | high-passed noise wash + patter clicks |
| thunder | 10 s | −9 dB | very low-passed noise, slow storm swells (bed) |
| cave | 12 s | −7 dB | sine drips with double echo over low air bed |
| wind | 8 s | −8 dB | low-passed noise, gust LFO on cutoff + level |
| water | 7 s | −7 dB | band-passed noise babble + plinks |
| night | 9 s | −10 dB | two detuned cricket pulse trains + faint air |
| rumble | 8 s | −7 dB | 38/57 Hz sines (integer cycles) + low noise |

One-shots: `chirp` (0.7 s motif) and `thunder_strike`
(`near`: crack + boom, 3.2 s; `far`: slow low roll, 3.8 s).

Seam method: generate duration + 0.6 s, crossfade the tail spill
into the head, remove DC, peak-normalize to spec, `LOOP_FORWARD`
over the full duration. LFOs use integer cycles over the loop so
swells are periodic before the crossfade runs. `ambience_spec(kind)`
exposes duration/trim/peak/synth/caption (caption straight from
`Polish.caption_for`, never duplicated strings); unknown kinds
resolve empty / null stream.

### Mixer plan + rig

`ambience_mix_plan(gains, events, ctx)` is pure: polish gains →
per-channel `{action play|stop, gain, volume_db (linear_to_db +
trim), pitch, caption}` (play threshold 0.01 effective gain),
polish events → one-shots (thunder: near/far variant by distance,
`delay_s` preserved, `flash` scaled by accessibility
`flash_scale`; chirp at event gain), captions from
`Polish.active_captions` respecting `subtitles`. `muted` /
`volume_scale` (main's sfx slider) apply on top; gains already
include master/ambience volume from polish targets.
`make_ambience_ctx(...)` builds the polish context from main facts
(`cave_depth = surface_y − player_y`, etc.).

The instance rig is the ~5-line wiring path:
`ambience_rig_update(delta, ctx, parent)` advances the polish
mixer, applies the plan to lazily-created non-positional
`AudioStreamPlayer`s parented to main (loop streams generate on
first audible gain; silent channels stop), fires one-shots
(delayed thunder via `SceneTreeTimer`, concurrency capped at 4),
and returns `{gains, targets, events, captions, captions_changed,
plan, flash}`. `parent = null` (headless/server) computes the plan
and plays nothing. `ambience_rig_stop()` silences loops;
`ambience_seed(n)` seeds polish's thunder/chirp scheduler.

### Wiring (main.gd)

```gdscript
# Per frame or 10 Hz in _process / update_live_systems:
var ctx = WorldLife.make_ambience_ctx(content_biome_key(), weather,
    dimension, time_of_day, player_pos.y,
    float(height_at(floori(player_pos.x), floori(player_pos.z))),
    near_water, # max of river query + shore scan, main-side
    {"ambience_volume": ambience_volume, # options/accessibility
     "subtitles": subtitles,
     "flash_scale": 0.2 if reduce_flashing else 1.0,
     "volume_scale": sfx_volume,
     "muted": mode == "server"})
var amb = world_life.ambience_rig_update(delta, ctx, self)
if amb.captions_changed:
    caption_label.text = "\n".join(amb.captions) # HUD, subtitles on
if amb.flash > 0.0:
    sky_flash = amb.flash # lightning flash, accessibility-scaled
```

`ambience_volume` does not exist in main's options yet (polish
accessibility defaults it to 0.8); interim wiring can pass
`sfx_volume` for both. Captions need a HUD label — polish already
decides *which* lines, this decides *when they change*.

---

## Selftest

`WorldLife.selftest()` covers: river determinism, chunk-locality,
sorted/deduped edits, depth profile + flow, border continuity,
protected-cell skipping at plan and stamp time, mouth merge,
dimension gate, real region river through the cached path; dialogue
tree validation, greeting branches, job alias, quest/rumor/trade
effects, condition filtering (hollowing, amends-once), trade
refusals/pricing, memory events/decay, rumor generation/knowledge/
learning/expiry/gossip spread, bark priority/determinism/cooldown;
body spawn/despawn/protected/dead/promote/demote, reconcile
cap/order/vanished-entity retirement, seed-plan keys/dedupe;
ambience spec/channel coverage, loop shape/peak/DC/non-silence,
synth determinism, one-shots, mixer plan dB/captions/subtitles/
mute/thunder flash scaling, headless rig gains through polish.

Measured headless (Godot 4.8, this VM): `selftest()` 0 failures in
~5.2 s (it force-generates every loop); per-loop synth 74–179 ms
lazy on first audible use; 64 cached chunk river plans in 30 ms;
uncached region hydrology ~3.5 ms/region.

Wire into main's selftest lane like the other modules:

```gdscript
for failure in WorldLife.selftest():
    failures.append(str(failure))
```

## Honest gaps (module-level until wired)

- No dialogue UI, bark bubble, nameplate rendering or caption HUD
  exists in main yet — plans/sessions/captions are ready for them.
- `price_mult` and quest hints are advisory until main consumes
  them; trade execution and quest state stay main's.
- River flow is data (push/fishing/ambience), not fluid simulation;
  no waterfalls/rapids blocks, no lava rivers in emberdeep, no
  bridges auto-built where roads cross rivers (site/roads are
  separate systems; buildings stamped after rivers win the cells).
- Legacy mob villagers (main villages) and ECS citizens remain two
  populations until seeding/body wiring lands; dialogue works for
  both shapes, memory persistence for legacy villagers needs a save
  field on the mob dict (ECS citizens get it via `ecs.serialize()`
  if main persists the store).
- Ambience loops are non-positional beds; positional water/cave
  sources (riverbank emitters) would be a follow-up using
  `river_at` + `AudioStreamPlayer3D`.
