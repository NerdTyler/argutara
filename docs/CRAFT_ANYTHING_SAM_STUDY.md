# Craft Anything via Sam — clean-room Minecraft study (2026-12-19)

Tyler order: "Use sam to craftanything minecraft." Run on the gaming PC
(Sam/Hermes backend), craft-anything-cli 0.7.0, `--clean-room` throughout.
No Minecraft jar/files/assets/instance folders were read, opened, listed or
decompiled; both prompts hard-forbade it and Sam confirmed no tools/files used.
Behavior notes from public knowledge only.

## What actually ran (honest log)

1. `ai detect` found two no-key backends: **Hermes Agent** (Sam,
   `~/.local/bin/hermes`) and the local model server on :1235
   (huihui-qwen4-35b-a3b-abliterated, Sam's model).
2. Added backend **"Hermes Agent"** (agent_cli/hermes); `ai test` passed
   (Hermes v0.23.3). Ran `setup --client hermes -y`: Craft Anything MCP +
   skill registered into Sam (`~/.hermes/config.yaml`, backup kept;
   `~/.hermes/skills/craft-anything/`).
3. Full-study `chat` via Hermes Agent: **timed out at 900 s, zero output**
   (investigator tool loop too heavy for the local model; log
   `~/.config/craft-anything/logs/agent-2026-12-19-230244-25836-0.log`).
4. Added backend **"Sam Local Model"** (openai_compatible,
   http://127.0.0.1:1235/v1, Sam's Qwen model directly, lean tools).
   First attempts died with `503: server is shutting down`: **sam-health
   self-heal timer (every 3 min) reloads the model server**, killing any
   generation longer than ~3 min. Paused `sam-health.timer` during each
   study chunk and restored it after (verified active at end; llama-model
   and hermes-gateway active).
5. Two scoped chunks then completed clean, EXIT:0:
   - Menus/UI: 7600 in / 5397 out tokens.
   - Mechanics: 7647 in / 9761 out tokens.
   Projects on the PC: `~/argutara-craft-study/` (prompts, outputs, .cany).

Caveat: this is Sam's local model recalling public behavior through Craft
Anything's clean-room chat — not screenshot/inspection evidence. Numbers
Sam flagged (verify) stay flagged. Some UI details drift Bedrock-ward
(e.g. create-world tabs, controller mappings); Tyler's reference
screenshots + UI_PARITY.md outrank Sam where they conflict.

## Diff vs docs/MC_PARITY_STUDY.md

**Agrees / confirms (already ranked there):** exhaustion+saturation hunger
model, light-0 hostile spawns, attack charge/crit/sweep/shield wiring,
XP curve + anvil prior-work, furnace 10 s / blast+smoker 5 s, brewing
20 s, breeding 5-min cooldown, phantom 3-day trigger, stack-size groups,
day length 20 min (our 10 min = open Tyler decision), advancements +
statistics screens P1, pause menu composition.

**New specifics Sam adds that MC_PARITY_STUDY lacked:**
- Exact exhaustion threshold 4.0 and cost table (sprint ~0.1/m, hit 0.1,
  jump 0.05, sprint-jump 0.2) — verify table before locking.
- Mining break-time formula `hardness x 1.5 / speed` (wrong tool x5),
  speed multipliers wood/gold 2, stone 4, iron 6, diamond 8, netherite 9.
- Durability table: wood 59, gold 32, stone 131, iron 250, diamond 781,
  netherite 2031 (map to our tiers when wiring per-stack durability).
- Mob caps approx: 70 hostile / 10 animals / 5 water / 15 ambient;
  spawn distance rules (24+ blocks, despawn 32/128).
- Fuel values: coal 8 items, blaze rod 10, lava bucket 100, planks 1.5.
- UI build order Sam suggests matches our lane: P0 title/worlds/create/
  options-video/pause/HUD/inventory/crafting, then multiplayer/containers/
  advancements/statistics.

**Where Sam is weaker than MC_PARITY_STUDY (keep ours):** no per-stack
item identity, block-state geometry, redstone depth, villager economy,
random-tick consumers, or Argutara-state awareness — Sam studied Minecraft
in isolation, MC_PARITY_STUDY diffed against our code. Sam's charge timing
(~0.625 s, 2x cap) and several numbers are recall-flagged; verify against
wiki before implementing.

**Queue feed additions:** exhaustion cost table + saturation wiring,
break-time formula audit, durability numbers per tier, mob cap numbers,
fuel table. Everything else already queued in MC_PARITY_STUDY §5.

---

## Raw output 1 — menus/UI (Sam via Craft Anything)

# Minecraft Java Edition (recent, ~1.20–1.21) — Clean-Room UI Parity Checklist

Source: observed behavior + public knowledge only. No game files read. Where version drift makes exact order uncertain, it's flagged. Priority: **P0** = core loop must-have, **P1** = expected for parity, **P2** = polish/nice-to-have.

---

## 1. Title screen — P0
- **Layout**: centered logo (with animated "splash" yellow text at an angle near it), vertical stack of buttons beneath; secondary buttons (language/globe, quit) in a corner.
- **Buttons, in order (typical recent)**: Singleplayer · Multiplayer · (Minecraft Academy or News — version-dependent) · Options… · language selector · Quit.
- **Behavior**: Singleplayer → world list; Multiplayer → server list; Options… → options screen; language opens language list.
- **Keys**: arrow/mouse to navigate, Enter to activate. No meaningful hotkeys.
- **Controller**: D-pad/stick navigate, A select, B does nothing.

## 2. Singleplayer world list — P0
- **Layout**: "Create New World" button at top; scrollable list of saved worlds, each showing name and "Last played" date/time.
- **Buttons, in order**: Create New World · (per world) Play Selected World · Edit · Delete (selection-dependent; older versions also had Recreate/Revert for snapshots — version-dependent).
- **Behavior**: click world to play it; Delete prompts a confirm dialog; Edit opens the create-world screen pre-filled.
- **Keys**: arrows + Enter; typing filters? (no native search in Java — flag as parity-optional).
- **Controller**: A play/create, X/Y or menu button for edit/delete (mapping varies), B back.

## 3. Create world — P0
- **Layout**: tabbed dialog (tabs: **Game** and **World**; some versions add an "Other"/info tab).
- **Game tab contents, in order**: Game Mode (dropdown or cycle button) · Difficulty · Allow Cheats toggle · Bonus Chest toggle · (version-dependent: boss music, respawn radius, starting biome, etc.).
- **World tab contents**: Seed (text field) · World Type (Default/Single Biome/Large Biomes/Large Biomes 2/Amplified[deprecated]/version-specific) · "Customize" (opens world-type detail with preset import) · "Data Packs & Behavior Packs" button opening a modal list.
- **Buttons**: Create Customized (bottom) · Cancel.
- **Behavior**: invalid seed shows error text; changing tab keeps values; "Did you mean…?" suggestions exist for mistyped settings in some versions (P2).
- **Keys**: Tab switches pages; Esc cancels.
- **Controller**: bumpers/LB-RB switch tabs, A confirm.

## 4. Multiplayer server list — P1
- **Layout**: "Add Server" button top; list of entries each with name, MOTD (multi-line), status icon (green/yellow/red) and ping bar; selected entry shows details.
- **Buttons, in order**: Add Server · Server Defaults · (selection) Edit/Delete.
- **Add Server screen**: Server Name field, Address field; Done/Cancel.
- **Behavior**: pinging updates status (Server Info / Server Full / Incompatible / Unknown); double-click or Join to connect; connection errors show a reason dialog.
- **Keys**: arrows, Enter; typing in add dialog.
- **Controller**: A add/join, B back, X delete (approximate).

## 5. Options screens — P0
- **Structure**: Options… opens a menu of categories (exact grouping changed in 1.20 when video/audio were reorganized; treat category list as version-dependent).
- **Video/Graphics settings, observed set**: FOV (slider, A+B mode), Brightness/Gamma, Graphics (Fancy/Fast), Render Distance, Simulation Distance, FPS limit, Resolution/Fullscreen, VSync, Performance vs Quality preset (version-dependent).
- **Audio**: Music volume, Sound, Ambient, etc., master volume.
- **Other**: Language, Chat settings, Sensitivity, Difficulty, Accessibility text background.
- **Behavior**: changes apply instantly; "Done" returns; Esc backs one level.
- **Keys**: sliders via arrows; Esc back.
- **Controller**: full navigation support since 1.19.x; A select, B back.
- Priority: video/audio/FOV/difficulty P0; accessibility, language P1.

## 6. Pause menu — P0
- **Buttons, in order (recent Java)**: Back to Game · Advancements · Statistics · Options… · Open to LAN · Save and Quit to Title.
- **Behavior**: game halts (singleplayer); Open to LAN opens a small dialog (mode, allow cheats, port) then starts a LAN world; quit saves.
- **Keys**: Esc opens/closes.
- **Controller**: Start opens; B closes.
- **P0**: Back to Game, Options, Save & Quit. **P1**: Advancements, Statistics, Open to LAN.

## 7. HUD — P0
- **Elements, top-to-bottom**: hearts (10, with absorption golden overlay) · armor icons · hunger drumsticks (with saturation) · air bubbles (only underwater) · XP bar + level number above hotbar; hotbar = 9 slots with selection highlight; boss health bar top-center during boss fights; toasts slide in top-right; F3 debug text left (P2 for parity).
- **Creative mode**: hearts/hunger/armor hidden; hotbar only (plus inventory "creative tabs" P1).
- **Keys**: 1–9 select slot, mouse wheel cycles; F1 hide HUD; F3 debug; F5 POV cycle.
- **Controller**: D-pad up cycles hotbar (approximate), no number keys.
- **P0**: hotbar, hearts, hunger, XP bar. **P1**: armor, air bubbles, absorption, toasts. **P2**: debug overlay, boss bar.

## 8. Inventory (survival) — P0
- **Layout**: 2×2 crafting grid top-left with result slot right of it (arrows between); player preview/paper-doll center-left with 4 armor slots; 27 main slots (9×3) + hotbar row; recipe-book toggle icon (right side).
- **Behavior**: drag to move; shift-click quick-moves; double-click collects matching; hover + 1–9 swaps with hotbar slot; Q drops one, Ctrl+Q drops stack; recipe book shows known/craftable recipes (click to auto-fill grid — P1).
- **Keys**: E or Esc to close; Q drop.
- **Controller**: full inventory nav with bumpers for tabs (1.19+).
- **P0**: slot grid, hotbar swap, crafting 2×2. **P1**: recipe book, armor slots, shift-click. **P2**: creative tabs.

## 9. Crafting table — P0
- **Layout**: title "Crafting"; 3×3 grid left, result slot right; recipe-book icon (version-dependent placement).
- **Behavior**: place inputs, result updates live; take result (shift-click crafts max); close returns items to inventory.
- **Keys**: Esc close.
- **Controller**: standard gamepad nav.
- **P0**: grid + result. **P1**: recipe book integration.

## 10. Containers — P1
- **Chest**: 27 slots (3×9); double chest = 54; opening one side of a pair merges the layout.
- **Furnace / Blast Furnace / Smoker**: input slot, fuel slot, output slot, progress arrow; fuel flame gauge; burn time and XP progress arrows. Smelter types are 2× faster for their domain (behavior note).
- **Barrel**: 27 slots, behaves like chest.
- **Hopper**: 5 slots. **Dispenser/Dropper**: 3×3 grid + single output-ish slot behavior (differs subtly — verify in-game).
- **Ender chest**: 27 shared-across-dimension personal slots.
- **Shulker box**: keeps contents when broken; 27 slots.
- **Common behavior**: Esc close, items dropped on break/death rules, hopper auto-transfer.
- **Priority**: chest/furnace P0–P1 (furnace is core), others P2.

## 11. Advancements — P1
- **Layout**: tabbed tree screens; top tabs by category (Minecraft / Nether / End / Adventure / Husbandry — version-dependent); grid of advancement icons; gray = locked, colored border = completed; lines/edges show prerequisites; goal description on hover/selection; "Go Back" button.
- **Behavior**: completion fires a toast + chat message; some advancements are challenges (fire border glow).
- **Keys**: Esc back; Tab cycles tabs (approximate).
- **Controller**: bumpers switch tabs.
- **P1**: full screen; **P2**: toasts.

## 12. Statistics — P1
- **Layout**: tabbed screen: All / Blocks / Items (+ Mobs in some versions); scrollable list of counter names with numeric values; "Stats Reset" option (confirm dialog) to zero counters.
- **Behavior**: counters increment live from gameplay (blocks mined/placed, distance walked, kills, etc.).
- **Keys**: arrows scroll, Esc back.
- **P1** overall; **P2** reset feature.

---

## Cross-cutting parity notes
- **Observed vs known**: all of the above is from behavior + public docs; exact button order and tab composition drift between versions (notably 1.19→1.20 reorganizations). Re-verify ordering on your target version before treating it as gospel.
- **Controller parity** (P2 unless target requires it): full gamepad menu navigation exists in recent Java (1.19+); A=select/confirm, B=back, Start=pause, bumpers=tab switching is the stable pattern.
- **Not verified here**: exact language-button placement on title, current tab count in world creation, statistics tab list — mark as open questions if exact fidelity matters.

**Suggested build order**: P0 screens (1,2,3,5-video,6,7-hotbar/hearts,8,9) → P1 (4,10-core,11) → P2 (12, recipe book, toasts, controller).

---

## Raw output 2 — mechanics (Sam via Craft Anything)

# Minecraft Java (recent, ~1.21) — Clean-Room Parity Checklist

Basis: observable behavior + public knowledge of vanilla Java Edition. No game files read. Numbers I'm confident about are stated plainly; a few are flagged **(verify)** where my recall is uncertain — check against the wiki before locking them in.

---

## 1. Player survival stats — **P0**

| Mechanic | Numbers |
|---|---|
| Health | 20 HP = 10 hearts |
| Hunger bar | 20 points = 10 drumsticks |
| Saturation (hidden) | 0–20, depletes before hunger |
| Exhaustion threshold | 4.0 exhaustion accumulated → if saturation > 0: −1 saturation; else −1 hunger |
| Passive regen | 1 HP per 4 s when hunger ≥ 18; with saturation ≥ 6, ~1 HP per 1 s **(verify)** |
| Starvation | At hunger 0: 1 HP per 4 s; Easy floors at 5 hearts, Normal at half a heart, Hard can kill **(verify floor values)** |
| Common exhaustion costs | Sprint ~0.1/m; melee hit 0.1; taking damage 0.1; eating 0.3; block break/place ~0.005; jump 0.05, sprint-jump 0.2 **(verify exact table)** |
| Food examples | Bread 5 hunger/6.0 sat; cooked beef 8/12.8; golden carrot 6/14.4 |

Clone risk: many clones deplete hunger on a timer instead of the exhaustion-threshold model.

## 2. Mining tiers & harvest rules — **P0**

- Tool tiers: hand → wood → stone → iron → diamond → netherite. A block has a harvest tier; tool tier below it = no drop (block still breaks).
- Stone+/any pickaxe tier: stone, coal. **Stone pickaxe** tier: iron ore, lapis. **Iron pickaxe** tier: gold, redstone, diamond, emerald. Diamond/netherite for obsidian.
- Break time formula: `hardness × 1.5 / tool speed multiplier` when the tool is correct; wrong/no tool uses `hardness × 5`. Speed multipliers: wood/gold 2, stone 4, iron 6, diamond 8, netherite 9 **(netherite value is 1.20.5+, verify)**.
- Haste adds speed, Mining Fatigue subtracts; Haste can enable instant-mine thresholds.

## 3. Tool durability — **P1**

Wood 59, gold 32, stone 131, iron 250, diamond 781, netherite 2031. Unbreaking multiplies effective uses (avg ×(1 + level/(level+1))? — commonly implemented as level-dependent chance to skip). Mending repairs from XP orbs instead of degrading.

## 4. XP curve & enchanting — **P1**

Total XP to reach level *n* (exact public formula):
- 0–16: `n² + 6n`
- 17–31: `2.5n² − 40.5n + 360`
- ≥32: `4.5n² − 162.5n + 2220`

- Enchanting table: costs 1–3 levels + 1–3 lapis depending on chosen option; max level requirement 30.
- Anvil: each operation raises a "prior work penalty" that **doubles** (1, 2, 4, 8…); beyond ~39–40 effective cost the slot shows "Too Expensive!" **(verify threshold)**.

## 5. Combat — **P0**

- Weapon base damage (Java): wooden/gold sword 4, stone 5, iron 6, diamond 7, netherite 8.
- Attack charge: holding attack charges up to a max multiplier of ~2.0× over ~0.625 s; damage scales with charge **(verify timing)**.
- Crits: 1.5× when falling (not in water/lava, not climbing, not blinded) — **P0**, most clones miss it.
- Sweep attack (sword, on ground, no移动 penalty mid-swing): hits all mobs in an arc at reduced damage (~1.5 base); Sweeping Edge adds ~33%/level **(verify)**; separate short cooldown (~0.25 s, verify).
- Shield: blocks ~100% of frontal melee/projectile; axes disable it for 5 s.
- Knockback: base knockback on hit; Knockback enchant extends distance; Resistance/armor reduce damage: `damage × (1 − armor/25)` style reduction + armor toughness **(derive formula from wiki if needed)**.
- Bow: full draw 1 s; damage scales with charge/velocity (~1 at min to ~9–10 at max); Power adds ~25%/level (approx). Arrow adds its own damage.
- Attack cooldown (1.9+): minimum ~0.625 s between full-power hits **(verify)** — critical parity item.

## 6. Farming — **P1**

- Crops (wheat/carrot/potato/beetroot): 7 growth stages, random-tick based, require light level ≥ 9 and hydrated farmland.
- Bone meal: advances stage with a chance table; each use ~25% chance per attempt (verify).
- Trees: saplings need light ≥ 8?(verify) and space; sugar cane/bamboo grow on random ticks adjacent to water.
- Melon/pumpkin stems spawn fruit on adjacent blocks.

## 7. Breeding — **P1**

- Feed (wheat etc.) → "love mode" ~30 s; attempt to breed every ~5 s while close.
- Baby born; parents get a **5-minute (6000-tick) cooldown** before breeding again.
- Baby growth: 20 min natural; feeding/bone meal reduces remaining time (each bone meal ~10% chance to cut 10%).

## 8. Sleep & phantoms — **P2**

- Sleeping in a bed (overworld, safe) sets spawn, skips night to dawn, resets thunder.
- Phantoms: player who hasn't slept 3+ in-game days starts spawning phantoms at night; spawn chance ramps to ~90% by ~day 5 (verify exact curve). They only spawn if the player is above sea level and not under blocks.

## 9. Death drops — **P0**

- Items drop at death location (respawn on bed/world spawn); `keepInventory` gamerule overrides.
- XP: death drops orbs computed from the player's level via a public formula (drops a fraction of stored XP; verify exact split) — not a flat "lose your XP bar."
- Items in inventories despawn on the 5-minute mob/item timer like dropped items.

## 10. Mob spawning — **P1**

- **Light level 0** required for hostile mobs since 1.18 (before: ≤7) — huge parity trap; torches/spawn-proofing behavior changed.
- Spawn requires 2-block air space, suitable block below, distance ≥ 24 from player for full mechanics (spawn sphere 144–256 blocks from player for despawn/cap logic).
- Per-player caps (approx, verify): 70 hostile, 10 animals, 5 water, 15 ambient.
- Despawn: beyond 32 blocks (random tick) / 44+ (instant for some); outside 128 blocks for caps.

## 11. Day length — **P0**

- Full cycle 24000 ticks = 20 min: day ~10 min, night ~4 min, dawn/dusk transitions (verify split); `/time` ticks linearly. Mob burning depends on direct sky light at daytime.

## 12. Stack sizes — **P0**

- Default 64. **16**: ender pearls, signs, buckets, eggs, snowballs, books, written books? (written books 1 — verify). **1**: potions, cake, minecart?, ender chest?, tools/armor. Buckets empty→water/lava stack to 16? (verify). Most clones wrongly make everything stack to 64 or 1.

## 13. Furnace / brewing — **P0/P1**

- Furnace: 200 ticks = **10 s** per item; blast furnace & smoker: 100 ticks = **5 s** (for their item classes), same fuel consumption.
- Fuels: coal/charcoal 8 items, blaze rod 10, lava bucket 100, planks 1.5.
- Brewing stand: 20 s (400 ticks) per operation; 1 blaze powder = 20 brews; ingredients consumed per recipe; fuel does not carry over between items? (verify).

---

# Top 15 mechanics clones most commonly get wrong

1. **Harvest tiers**: letting any tool drop anything instead of gating drops by tool tier.
2. **Mining speed formula**: using flat hardness instead of `hardness × 1.5 / speed` with per-material multipliers.
3. **Attack cooldown/charge**: instant hits or charge without the 1.9-style recharge and 2× cap.
4. **Crit rule**: missing the "must be falling" 1.5× condition, or applying it in water.
5. **Hunger model**: timer-based depletion instead of exhaustion threshold (4.0) + saturation buffer.
6. **Regen conditions**: regen without hunger ≥18 / saturation gating.
7. **Mob spawn light**: using ≤7 instead of light level 0 (post-1.18).
8. **Shield vs axe**: no 5 s disable window; or blocking from behind.
9. **Bow damage**: flat damage instead of charge-scaled; Power scaling wrong.
10. **XP curve**: linear XP instead of the three-piece quadratic formula.
11. **Anvil penalty**: not doubling prior-work cost / missing "Too Expensive."
12. **Furnace timing**: 10 s vs 5 s (blast/smoker) confusion; wrong fuel values.
13. **Breeding cooldown**: love-mode duration confused with the 5-minute parent cooldown.
14. **Phantoms**: skipping the 3-day no-sleep trigger entirely.
15. **Stack sizes**: blanket 64s; missing the 16-item group (ender pearls, signs, buckets, eggs, snowballs, books) and 1-item group (potions, cake, tools).

Runner-up traps: day length 20 min not 24; sweep attack missing; death XP not orb-split correctly; saturation hidden bar omitted.

---

**Observed vs inferred:** All numbers above are from public knowledge (recall), none read from files this session. Confident: HP/hunger/saturation, exhaustion threshold, tool durability table, XP formulas, sword damage, 1.18 light-0 spawns, furnace 10 s/5 s, brewing 20 s, day 20 min, breeding 5-min cooldown. Flagged **(verify)**: exact exhaustion cost table, regen saturation rate, sweep numbers, charge timing, anvil threshold, stack-size edge cases, phantom ramp. No tools used, per your instruction — no evidence ids cited.
