# Argutus Minecraft plugin scope → Argutara extraction

Sources read 2026-12-18: top-level SPEC/README/DESIGN docs in the plugin dirs
below (staged/build trees skipped except where a staged note is the only record
of a ruling), `~/memory/topics/minecraft-argutus.md`, and the current
`~/workspace/argutus-voxel/docs/DESIGN.md` + `FEDERATION.md` for gap-flagging.
Status tags: **[Tyler]** = his ruling/order/approval in the doc;
**[default]** = assistant design default / PROPOSED number awaiting his ruling
or balance audit; **[locked]** = spec says locked/approved as a whole.

Cross-cutting laws (apply to every system below):
- **No burned money [Tyler, 2026-12-11]**: "never let the money just disappear /
  make it go where it is meant to go" — every charge names its recipient;
  failed credit refunds the payer; all deliberate sinks routed live Dec 11,
  amounts unchanged. (`~/memory/topics/minecraft-argutus.md`,
  `~/workspace/minecraft-factions/SPEC.md` 1.6.18–1.6.20)
- **Uniform transaction tax by government type [Tyler, 2026-12-11]**, not leader
  discretion, same rate across contract/market/exchange taxes, NPC
  companies/citizens/Directors pay on the same surfaces as players:
  **Fascist 10%; Monarchy/Junta/Theocracy/Feudal/Technocracy/Republic/Collective
  5%; Oligarchy 1%; Anarchist/Warband/wilderness/unknown 0%**. Companies taxed
  where based (HQ) and operating. (`~/memory/topics/minecraft-argutus.md`,
  `~/workspace/argutus-factions/staged-faction-tax-rate/BUILD-NOTES.md`,
  `~/workspace/argutus-companies/SPEC.md` §24/§29,
  `~/workspace/argutus-market/SPEC.md` §M24/§M26,
  `~/workspace/argutus-npcs-industry/SPEC.md` §100)
  NOTE: this is the *transaction* tax. The older per-government *weekly levy*
  rates in Factions SPEC (below) are a separate surface and were not replaced.
- **Both-controls / Interface Law [Tyler, 2026-11-27]**: fully playable by
  controller and KBM; every player-facing function ships twice — GUI hub +
  text command with full parity. (`~/memory/topics/minecraft-argutus.md`;
  repeated in every plugin README/SPEC)
- **"Argutus is Argutus" unitary factions [Tyler]**: one faction entity across
  servers — identity/roster/diplomacy/government/treasury single record; only
  towns/claims/citizens/town treasuries are per-world. Companies likewise
  cross-server (Tyler ON 2026-12-02, existing companies carry over untouched).
  (`~/workspace/minecraft-factions/CROSS-SERVER-DESIGN.md`,
  `~/workspace/argutus-companies/SPEC.md` §20, memory topic)
- **Optional-addon modularity**: each system is a separate module that degrades
  gracefully without the others (Faith/Justice/Crown/etc. READMEs) — matches
  DESIGN.md's "first-party modules on the public mod API."
- Daily simulation beat **04:00 America/Detroit** across NPCs/Faith/Crown/
  Schemes; weekly tax Sundays 04:00 ET. (respective SPECs)
- All numbers live in config; tuning needs no recompile. (all SPECs)

## 1. Factions / governments / tax / war / politics
Source: `~/workspace/minecraft-factions/SPEC.md` (APPROVED by Tyler 2025-11-25
[sic 2026-11-25], roster CLOSED at 11) + README; memory topic.

Core:
- **[locked]** Scope is a big server: percentages over absolutes, caps are
  config. Member cap base **25**; claim limit **10 base + 5/member**;
  claiming costs **50** from treasury (or claimer's balance if short);
  founding home chunk free. Ranks: Leader, Council/Officer, Member, Recruit —
  permissions set BY GOVERNMENT.
- **[locked]** Treasury daily land upkeep progressive by sprawl: chunks 1–20
  **2/day**, 21–40 **5/day**, 41+ **10/day** (35 chunks = 115/day). Empty
  treasury → warning → oldest claims auto-drop after **24h** grace
  (Anarchist 12h). No silent wipes.
- **[locked]** Government change: **500** from treasury, **7-day** cooldown,
  **24h** transition with no buffs. Informed pick GUI shows every government's
  pros/cons/tax at founding.
- **[Tyler]** Citizenship baseline: factionless is measurably worse, not a
  lockout — only factions claim land; factionless pay **+10pp** auction fees,
  **−5%** market sell prices; members **+5%** job payouts in own land;
  faction-home respawn **25** (some governments free), factionless world-spawn
  respawn **50**, never below 0 balance. Net member advantage ~10–15%.
- **[locked]** Weekly tax engine: levy on **average daily-snapshot balance −
  250 floor**, Sundays 04:00 ET; recruit pays half rate; never taxed negative.
  **[Tyler]** Offline members taxed only once faction has **5+ members OR 30+
  claims**, with 3-day warning on crossing.
- **[Tyler, 2026-12-09/10]** Trust: `/f trust` (Officer+) lets trusted outsiders
  build/break/containers/doors in claims, syncs cross-server, works across
  enemy factions, grants NO rank/treasury/claim/PvP rights; group trust added.
  (SPEC 1.6.16/1.6.17; memory topic)
- Territory alerts on border crossing [Tyler, 2026-12-03]. Enclaves allowed —
  contiguity gate removed 2026-11-28 (SPEC 1.6.3).

The 11 governments (weekly levy + identity; all [locked] 2026-11-25):
1. **Monarchy** — king alone decides; tax king-set **0–30%** (default 15%);
   upkeep −25%, claim limit +20%, +10% "royal mint" on tax; leader offline
   7+ days → Regency (buffs off, upkeep +25%, officer may pay **1,000** to
   crown self; leave penalty waived).
2. **Republic** — elected President, **14-day** term; tax/treasury >250/war/
   gov-change need votes (24h); tax voted **0–20%** (default 15%); +10% XP in
   own land, claim limit +10 flat, member cap +5, Luck +1 for 24h after a tax
   vote passes; president alone spends ≤250/day.
3. **Theocracy** — High Priest + council of 2–3 clergy (2-of-3 for war/gov);
   **fixed 10% tithe, cannot be lowered ever**; Regen I near faction altar in
   own land, +25% damage vs undead, free home respawn, upkeep −15%; cannot
   ally with majority-Demon/Tiefling factions; altar destroyed = buffs off.
4. **Merchant Oligarchy** — 3 richest by lifetime treasury contributions are
   the Board; tax **0–12%** (default 5%) + 5% transaction tax on member
   auction sales; treasury interest **2%/week capped 100/week**; upkeep −10%;
   5% better market prices or weekly dividend 25/member when treasury >5,000;
   joining fee **100**; treasury <500 = insolvent, buffs off (7-day founding
   grace).
5. **Warband** — Warlord; anyone may challenge by duel for leadership; **0%
   tax** — treasury from tribute (**15%** of member mob-kill/market earnings
   in enemy/neutral land), deposits, raid loot; +10% melee in enemy/neutral
   land; upkeep 0 for first 15 chunks; kill-bounty **5%** of killed enemy's
   carried balance (floor-protected) **[Tyler kept]**; claim limit HALF;
   truces only (max 3 days), no alliances; **no `/f home`**; always
   war-eligible (no newbie protection).
6. **Collective** — rotating weekly Coordinator; any member can call a vote;
   flat **40% weekly levy pooled**, surplus above **1,000** reserve split
   equally as dividend (only members taxed this cycle + 7+ days tenure);
   hunger drains 20% slower in own land; upkeep −10%, member cap +5;
   **chests in faction land are faction-accessible** (default ON, Collective
   only) **[Tyler kept]**; war by full vote 24h.
7. **Fascist Regime** — Supreme Leader alone, Deputy succeeds instantly (no
   Regency); tax leader-set **10–25%** (default 18%, floor 10%); +5% job/market
   earnings, upkeep −15%, instant war, espionage defence +25%; cannot ally
   Republic/Collective/Anarchist; +5pp auction fees; members cannot leave at
   war; tax >20% → coup thresholds −10 points.
8. **Military Dictatorship (Junta)** — Commander + officer corps (officers
   only no-confidence, lower coup threshold); fixed levy **15%**, auto **25%**
   at war; −10% PvP damage taken in own land, free home respawn, upkeep −20%
   at war, espionage defence +15%; 14 days no war → all buffs halve; −5%
   job/market earnings; recruits have no rights.
9. **Anarchist Free Association** — no leader (rotating powerless
   Spokesperson); kicks/decisions need **75%** vote; **0% tax enforced by
   plugin**, voluntary public pot; keep all earnings, leave anytime, +10% XP
   everywhere, upkeep −25%, claim limit +3/member; 12h claim-drop grace;
   cannot declare formal war or binding alliances (24h handshake truces);
   coup-proof (nobody to overthrow); anyone can invite (espionage hole).
10. **Feudal Pact** — King + Officers as LORDS with personal fiefs the King
    cannot govern inside; members pay **10%** to lord's fief fund, lords pay
    **30%** of fief fund upward; fiefs pay own upkeep, royal treasury pays
    capital only; largest claim limit (**+15 per lord**), upkeep −15% in own
    fief; lords may secede with fief; lord may declare fief NEUTRAL once per
    war.
11. **Technocracy** — Council = 3 highest total Core Skills levels,
    recalculated at weekly tax; highest is Director; out-level him and you
    ARE Director; 7+ days tenure to be eligible; tax council-set **0–20%**
    (default 10%, 2-of-3, 1h); +15% Skills XP, upkeep −10%, espionage defence
    +10% vs Recon/Map; council average level below threshold → buffs halve.

Flavor layer **[Tyler-approved]**:
- **Titles** (display only): Kingdom/Empire/Principality/Sultanate;
  Federation/Commonwealth/Free Cities; National State/Directorate;
  Command/Protectorate; Commune/Free Territory/Syndicate; etc. Change 100.
- **Doctrines** (one per faction, +/− pair; change 250, 7-day cooldown):
  Militarist (+5% PvP dmg enemy/neutral, +5% auction fees), Mercantile (+5%
  sell prices, +10% upkeep), Agrarian (+10% crops/Farmer, −5% mining etc.),
  Industrial (inverse), Scholarly (+10% Skills XP, −5% PvP dmg), Ascetic
  (−20% upkeep, tax capped 12%).
- **Global stacking caps [locked]**: additive never multiplicative; XP bonus
  cap **+50%**, PvP damage bonus cap **+15%**, damage-reduction cap **−25%**.

Racial composition **[Tyler, 2026-11-25]** (weekly, daily snapshots, needs 4+
members else "Founding"):
- Homeland synergy in own land: Human +5% job payouts; Elf +5% speed; Dwarf
  ore double-drop +10pts; Vampire sunlight damage halved; Orc +5% melee;
  Halfling crop double-drop +15pts; Tiefling Hellish Rebuke +10pts; Merfolk
  dry-out paused; Demon water/rain damage halved; Aarakocra flight hunger
  −50%; Treant Verdant Presence radius 8→12.
- **Ethnostate** 90%+ one race: full synergy, coup thresholds +15, civil-war
  triggers +10, upkeep −10%, tax collection +10% (collection bonuses cap
  +15%); recruitment pool = one race; kinship lock (no alliance with
  different-race ethnostate); honorary citizens (≤10% others) second-class:
  no synergy, +5pts tax, cannot hold Officer+.
- **Dominant** 75–89%: half synergy (state race only), cohesion +5.
- **Melting Pot** 4+ races, none >40%: half synergy for EVERY member;
  diversity dividend +1% job payouts/distinct race cap +8%; auction fees
  −5pts; coup thresholds −10; civil war splits along racial clusters;
  treasury receives only 90% of levy.
- Named gov×composition synergies: Holy Homeland, National Unity,
  Representative Diversity, Proletarian International (dividend tenure 7→3d),
  Kinship Warband, Rootless Association (XP +15% everywhere), Cursed
  Theocracy.
- **Cursed Theocracy [Tyler]**: Demon Ethnostate + Theocracy flips — Desecration
  Rite **666** from treasury + 7-day transition; Soul Tithe fixed 10%; Cursed
  Altar gives Strength I (mirror of Regen); +25% vs living; hellfire rebirth
  (free respawn + 30s Fire Resistance); alliance lock reverses (never normal
  Theocracy; may ally Demon/Vampire/Tiefling-majority); altar chunk always
  visible on enemy maps; +15% damage from normal-Theocracy members; Weakness
  I in holy altar radius; collapse below Ethnostate reverts, re-curse costs
  fresh 666. Tiefling ethnostates do NOT trigger it.

Dirty systems **[Tyler: "allow coups", civil wars, espionage all IN]**:
- Coups (4+ members): palace coup = Officer+ secretly gathers **40%** signed
  support (leader offline 3+ days/Regency → instant transfer; active leader →
  24h confidence vote); popular revolt petition **60%**; Junta officer
  no-confidence **30% of officers**. Plotter bond **250**; 7+ days tenure;
  14-day per-player cooldown; minimum **2 supporters besides plotter**;
  successful coup = only free government change (7-day cooldown starts at
  takeover); 3 days Instability after (no buffs, upkeep +25%); failed =
  Traitors 7 days (exile 14-day no-rejoin or public pardon); failed with 30%+
  support → civil war.
- Civil wars: triggers above + Feudal strip/secession contested. Split:
  loyalists keep name/home/proportional treasury; rebels keep claims with
  their set homes (Feudal: whole fief) + proportional treasury; nobody loses
  personal money/items ever. **72h** war, PvP everywhere, claim contesting
  only between the sides; hold enemy home chunk **cumulative 60 min** to win;
  else more claims wins. Peace: amnesty-rejoin (default ON), exile, or survive
  as permanent faction if holding a capital chunk. 14-day immunity after.
- Espionage (treasury-paid, 24h cooldown/action/faction): Recon **100**/85%,
  Map claims **150**/75%, Steal funds **150**/50% (10% of target treasury cap
  1,000; crit fail exposes faction), Sabotage **300**/50% (upkeep +100% 3 days
  + Watch disabled), Incite unrest **400**/45% (coup threshold −15pts 7 days),
  Decapitate **500 + 5% of target treasury**/35% (buffs off 24h; 7-day
  immunity after). 48h hostile-action alert immunity after a successful hit
  (Recon/Map exempt); defence modifier cap +40, min success 5%. Watch
  **25/day** for +20% defence + attacker identification chance. Government
  modifiers (Fascist +25, Junta +15, Theocracy +10, Republic recon easier/
  sabotage harder, Anarchist −25 defence but half yield, Oligarchy pay double
  for +10 attack). Planted infiltrators with Exposure meter → 100% = named.
- Diplomacy/war: Ally/Truce/Neutral/Enemy per government rules. **R67
  [Tyler ruling pass]**: war-lapse auto-peace abolished — no auto-peace by
  default (supersedes the original 7-day lapse). Religious wars (Faith §F11),
  LIFT_BLOCKADE settlement term, INSTANT vs BY-LETTER declaration form choice.
- **Military system [Tyler: "add a military system… join as an enlisted and
  work your way up… participate in coups"]**: 8-step ladder Recruit → Private
  → Corporal → Sergeant → Lieutenant → Captain → Commander → General, names
  flavored per government (Theocracy Initiate→Grand Templar; Feudal
  Levy→Knight Banneret; Warband Thrall-Fighter→Warlord's Hand; Anarchist =
  reputation titles only). Soldiers paid daily from treasury even idle;
  Junta/Fascist/Warband premium pay ×1.3 + promotion thresholds ×0.8;
  Republic rotation terms + pension credit; Collective equal pay; Monarchy
  Royal Guard ×1.25 at capital; Theocracy temple guard restricted to state
  faith; Feudal levy quota per claim. Citizens auto-promote to Sergeant in
  player factions, leader approval beyond. Muster/ROE/war-goals addendum
  ("Warlord Path"). Director NEVER list additions.
- **Constitutions** (v1.4.0): per-faction constitution, amendment mechanics by
  government, succession rules, archive (Crown United Kingdom archives junior
  charter into senior constitution).
- **Traditions [Tyler-approved 2026-11-27; numbers DESIGN DEFAULTS]**: 16 —
  Seafaring, Horse Lords, Master Smiths, Night Worship, Steppe Riders, Rooted
  Groves, Counting Houses, Iron Discipline, Sacred Architecture, Road
  Wardens, Bountiful Harvest, Archivists, Oathbound, Shadow Brokers, Master
  Masons, Hall of the Dead. Few slots, grow with faction; picked once, earned
  ever after (deed gates); replacement rare/costly/can shake the state;
  rulings R34–R41.
- **Unitary + invasion**: invasion = scheduled operation in defender's world,
  **NO OFFLINE RAIDING (hard law)** — defender-presence rule; inventories
  never cross. (`CROSS-SERVER-DESIGN.md` §12)

## 2. Companies / NPCs / Director
Sources: `~/workspace/argutus-companies/SPEC.md` (LOCKED 2026-11-27) + README;
`~/workspace/argutus-npcs-industry/SPEC.md` (§1–§105; note: this is the live
tree, `~/workspace/argutus-npcs/` is stale per memory topic) + README +
`*DESIGN.md` briefs; memory topic.

Companies:
- Faction = politics, company = business; a player can be in both. Found →
  CEO; appoint board, hire employees, company treasury, payday wages
  (CEO-set automatic salary; wage 0 disables payday). Claim land with
  per-chunk upkeep, designate HQ. **Tenancy**: company land inside faction
  territory with permission; revocation = eviction with grace period.
- Board pushout: board can vote CEO out, install successor.
- Industry identity tied to Core jobs; crew bonus near company-mates; company
  storage vault at HQ; death cover (treasury pays members' faction respawn
  fees); company tiers from treasury/claims milestones.
- **Contracts board**: factions/players post escrowed jobs; companies bid,
  deliver, get paid. Cross-server contract board [Tyler, 2026-12-07].
- **Government climate** — each government holds different power over
  companies: Fascist charters/directives/nationalization + guaranteed state
  contracts; Monarchy royal charter + monopolies; Junta requisitions;
  Republic due-process (charters irrevocable, nationalization full market
  value 100% cash only); Collective collectivization vote (equity → co-op
  membership); Oligarchy near-zero state power; Anarchist none; Theocracy
  unholy-trade rules; Technocracy audits (only government that can lose its
  own seizure on the merits). HQ government holds charter powers; operations
  governments tax where operating.
- **Nationalization [Tyler, 2026-11-27]**: complex state seizure with grounds
  (debt default ≥7 days, ≥3 missed tax collections or ≥300 outstanding,
  charter violations), filing bond **5%** of valuation, compensation floor
  (14 days wages+upkeep untouchable), per-government compensation forms
  (Fascist book value 20% cash/80% state bonds; Republic 100% cash; Monarchy
  cash or crown bonds).
- **Banking & loans [Tyler, 2026-11-27]** (§18): chartered banking companies,
  transfer-only loans with grace/penalty/default ladder, deposits with **0.40
  reserve** and bank-run freeze, faith × government usury matrix, sovereign
  loans with waivable capital floor, Director borrowing gates, NPC banks,
  citizen microloans.
- **Stock market [Tyler, 2026-11-27]** (§19) + unified cross-server exchange
  (§20); **NPC stock participation [Tyler: "allow npcs to participate"]** and
  market-sim waves A/B/C **[Tyler: "add it" each]**: shorts/margin, bonds,
  index funds, options, futures, proxy fights, bank runs (§31–§33).
- Conflict suite: corporate espionage (intel, treasury siphon, moles),
  employee strikes (wage demand tabled), debt takeovers (buy broke rival's
  debt, seize HQ). Theater events post to community chat.
- **Company towns [Tyler, 2026-12-11]** (§27) and **company-founded sovereign
  factions** (§28); charter history: rent, renewal negotiation, **tax farming**
  [Tyler: rent mandatory, token optional] (§30).
- HQ law [Tyler, 2026-12-06]: an HQ must exist and its placement is judged.

NPCs (citizens + workers):
- Two kinds: **citizens** (housing, food, purses, service desks, faith,
  families) and **paid workers** (Farmer, Woodcutter, Fisher, Miner, Digger,
  Guard, Hauler, Builder — Builder at **28% of player rate**, output to chests
  only: **no Jobs money, no Skill XP, no auto-sell, config-locked**).
  Worker station + work zone radius **24**; guard leash **32**, never leaves
  claim, never raids; Miner/Digger only inside player-marked quarry box
  (free-roam mining permanently excluded); chest full → idle, items never
  voided into money.
- **Caps [config]**: workers/player **3**, workers/company **10**,
  workers/faction **10**, citizens/faction **20**, citizens/company **10**,
  NPCs/server **80**, NPCs/chunk **8**. **[Tyler, 2026-12-06] Tyler as CEO has
  NO cap** on NPC employees ("allow me to employ as many npcs as i want").
- Companies hire NPCs, treasury pays wages; unpaid day 3 → NPC quits (Maren/
  Mashka/Rowan precedent); no re-hire mechanic established. Wage day judged
  before it is spent (auto-pay fix).
- Money loop with population tiers; government/doctrine/company trait stack
  applies to NPCs; self-founding NPC companies with daily director; town
  building + roads from real materials (planner); atrocity/outlaw punishment
  for civilian kills; Dread (fear tactics) for own kills; death-purse
  waterfall; inter-faction migration (people vote with their feet).
- **Open competition [Tyler, 2026-12-10: "Rip out all player supremacy and
  restore Zephyr"]**: no player-protective rails; NPC rivals are named
  ("start naming the ceos… so people can see names for rivals"); company
  influence system [Tyler: "make it so"].
- Generations & families (households, children, aging, elders/pensions,
  children first heirs); **Seasons** fully integrated but shipped **disabled**
  (`seasons.enabled: false`); health & plague (per-government health table,
  HEALER desk, quarantine); prisoners & ransom (execution = worst atrocity);
  crime & smuggling (shadow-board black market); ports & ships (freight/
  migration/trade by sea); caravans, festivals, veterans, transport network
  with tolls/upgrades; citizen requests; Gazette (on-demand, never
  auto-posted/bridged); Barks (local flavor speech, structurally off-bridge).
- **NPC factions + Faction Director [Tyler, 2026-11-27]** (§25): NPC factions
  are real factions in every system; Director competence handicap cadence
  **×0.7**, larger reserves. **Player-faction Director is mandate-scoped,
  opt-in, default OFF** — auto-plot/auto-plan/auto-chest toggles default OFF,
  VICEROY mandate only; **Director NEVER claims new land** (queue-only at
  every mandate); never initiates schemes for a player faction; demotes to
  ADVISOR when leader active, resumes after absence threshold (default 14
  days). Director decision cadence tightened to hourly (§59). Per-town
  faction-AI on/off. Multiple towns per faction, mayors by government.
- **Village founding [Tyler: "Allow npc factions to start from villager
  villages"]**: NPC faction may found capital at a generated village
  (preferred over raw terrain); beds count as housing stock day one; vanilla
  villagers remain ordinary villagers — NOT converted/conscripted/paid
  (named decision); no conjuring — standard treasury/upkeep/Director rails,
  only gift is geography. (`VILLAGE-FOUNDING-DESIGN.md`)
- Annexation (conquer ground, take city); tourism + hotels/B&B; apartments/
  mansions (dense housing); construction law (started build does not stop);
  import markup; sustainability; injury/healing/taverns; company donations by
  government law; contribution log + loyalty bonuses; labour unions;
  inter-town requisition; industry engine (staffed industries produce, sell
  into market, pay dividends) + industry sites/corporate office; naval
  presence/underway/station; sovereign charters + builder companies;
  institutions waves 1–3 [Tyler: "start it all"]; mercenaries [Tyler: "Can you
  add mercenaries in" / "Player and npcs"] incl. mercenary fleet service;
  **Great Projects** — 7 types incl. THE GREAT WORK (mints an Artifact);
  citizen investors [Tyler: "npcs can be investors"].
- **Zombie citizens [Tyler, 2026-12-06]**: "let the zombies exist off rotten
  flesh"; zombie NPCs "shouldnt attack their fellow npcs." Husk workers
  staged. **Building ignores torches [Tyler, 2026-12-16]**: never removed/
  counted/billed/placed/obstructions; lanterns/candles untouched.
- Ideology pressure across borders (§26); succession lines feeding Crown
  personal unions; cities give quests (Director quest pass + ruler
  commissions).

## 3. Market / economy / mail
Sources: `~/workspace/argutus-market/SPEC.md` (§M1–§M26) + README.
- **§50 price book**: shadow-quote engine; prices follow a supply ("mimic")
  curve as stock moves; curve-integrated settlement (money-printer fix).
  **§51 backup market**: buy/sell against the book; modded items (any
  namespace) always trade from reference book. Daily sell cap (scoped §M22).
- **Standalone economy**: market IS the economy (Vault provider), owns
  balances; refuses to hijack an existing economy unless explicitly told.
  XP market (`/xpbuy`/`/xpsell`) and enchant market in the same book.
- **Federation §M11**: prices/trends travel, balances never public; trend
  reports as NIP-17 gift-wrapped DMs; remote influence capped **5%/window**;
  behavior scoring → de-weight/quarantine/auto-revoke. Public feed = signed
  kind-30078 `d=price-book`. Receipts hash-chained, rebuildable, audit diff
  never overwrites live. (Already in FEDERATION.md.)
- **Faction purchase tax [Tyler, 2026-12-11]**: buying items while standing in
  claimed territory pays fee to that faction's treasury (location tax, not
  membership; wilderness untaxed; sells/XP/enchants untaxed). v1 flat **2.0%**
  default, Anarchist collects 0; superseded in rate by the uniform table
  (§M26) — rate by government type. Failed treasury leg refunds buyer.
  Market-maker reserve fund (§M25).
- **Mail**: mailbox per player across servers, addressed by username or linked
  npub (`/market linknpub`, proof by NIP-17 DM code; never asks nsec); money +
  item attachments; two-step send with staging; unclaimed expires **30 days**
  (money refunds, items return, fund goes home). **Try-and-warn item
  crossing**: exact stack + portable form; crossed copy offered with loss
  report, or original stays in escrow; base item absent → no substitution,
  waits in escrow. **Sender-funded compensation**: losses valued from book
  quotes, sender escrows fund, unspent returns. Exactly-once claim.
- Identity modes AUTO/OWN KEY/BUNKER (NIP-46); dedicated key, never personal.

## 4. Races
Source: `~/workspace/minecraft-races/SPEC.md` (Tyler-approved 2026-11-25) + README.
- Pick on first join, **permanent** (admin `/race set` only; change rules
  TBD by Tyler); informed pick menu (full pros/cons + confirm); starter kits;
  tag in chat/tab; effects tick 2s; numbers in config. One pick shared across
  servers. Movement-speed contribution cap +10% [default].
- **10 base races** (perk/drawback pairs; one signature active each,
  sneak+right-click empty hand, cooldown-only, no mana):
  - **Human**: +25% XP, hunger −20% drain, no cons. RALLY heal 6 HP + Speed I
    10s, cd 90s.
  - **Elf**: +10% speed, fall dmg −50%, arrow dmg +20%, Night Vision in dark;
    max HP 18, Mining Fatigue below Y=0. ENTANGLE root 12 blocks/3s, cd 60s.
  - **Dwarf**: max HP 24, Haste I below Y=40, Night Vision below Y=30, 15%
    ore double-drop; −8% speed, hunger +25% in surface daylight. STONEFORM
    Resistance III + Slowness I 6s, cd 90s.
  - **Orc**: max HP 26, melee +15%, Resistance I below half HP; XP −25%,
    hunger +30%, bow −20%. WAR CRY Strength II + Speed I 8s, allies in 8
    blocks Strength I, cd 90s.
  - **Halfling**: Luck, 25% crop double-drop, fall dmg −75%, shorter mob
    detection; max HP 18, melee −15%. VANISH invis 6s, cd 75s.
  - **Tiefling**: fire dmg −50%, Night Vision dark, Hellish Rebuke 20%
    attacker ignites; freeze 2×, healing potions −25%. INFERNO ignite enemies
    in 5 blocks, cd 75s.
  - **Merfolk [Tyler refinement]**: water breathing + underwater Night
    Vision; ocean full (Dolphin's Grace, trident +25%), rivers/lakes partial
    (trident +10%, no Grace), rain mercy (pauses dry-out, Speed I land);
    **dry-out 5 min** → Weakness I + Slowness I until immersed. TIDAL SURGE
    knockback+Slowness 6 blocks, resets dry-out, cd 60s.
  - **Demon**: fire/lava immune (swims in lava), Strength I in Nether, melee
    ignites; **water/rain is acid** (DoT), Slowness I in cold biomes. FLAME
    LEAP blink ≤10 blocks + ignite, cd 60s.
  - **Aarakocra [Tyler addition]**: creative-style flight, Slow Falling when
    airborne; max HP 12, flight burns hunger fast, grounded when starving,
    no flight in diamond/netherite armor or rain, Weakness I below Y=20.
    DIVE BOMB +100% next melee within 3s, cd 45s.
  - **Treant**: photosynthesis (sunlight hunger +1/8s, never drains),
    Regen I in rain, **Verdant Presence** crops/plants grow faster in 8
    blocks, max HP 22; fire dmg +50%, axes +25% vs treants, hunger 2× without
    sunlight. BLOOM heal allies 4 HP in 6 blocks + bonemeal burst, cd 75s.
  - (Tyler reconciled the old 11 count: vampire and werewolf became
    subraces, below — legacy Vampire/Werewolf entries route into
    base-race-then-subrace. There is no 11th base race.)
- **Vampire subrace overlay [Tyler, 2026-11-27]**: one SUBRACE slot on base
  race (Dwarf-Vampire etc.); host traits remain; conflict table per axis
  (sunlight/sleep/night senses/feeding = subrace; rest = host). **Subrace
  Unity**: ethnostate math reads EFFECTIVE race = Vampire. **Nether rule
  [Tyler]**: night package always-on in Nether. Package: night Strength I/
  Speed I/Night Vision, lifesteal 20% of melee, hostiles don't target,
  hunger doesn't drain at night, sunlight DoT (no ignition; shade/water/
  helmet prevent), normal food 50%, cannot sleep (later: sleep by day).
  **Blood feeding [Tyler design]**: right-click mob/player empty hand, no
  damage, 2s sip cooldown; mob +2 hunger; player = transfer 2 hunger;
  undead/vampires give nothing; victim notified. SUMMON THRALL: random
  hostile fights 30s (pool zombie/husk/drowned/zombie villager/skeleton/
  stray/spider/cave spider/witch/pillager — **NEVER creeper, NEVER
  enderman**), no loot/XP, cd 90s.
  - Acquisition doors: (1) selectable at pick; (2) transmissible by
    consent turning (offer/accept only for players — hard rule; citizens by
    disposition, forced = assault/grievance; sire-progeny recorded);
    (3) **accidental transmission [Tyler]**: feeding chance **0.02**/feeding
    [default], accumulates in 7-day window (×(1+0.5×prior)), victim must
    survive, staged onset 3 stages/3 days, lineage marked ACCIDENTAL,
    **players fully exposed exactly as citizens** ("feeding on players
    should be just as dangerous"); (4) **Rite of the First Night [Tyler]**:
    self-turning dark ritual, no sire. **Blessing [Tyler]**: temple rite
    prevents accidental vampirism taking root (chance 0) while it holds,
    default 30 days, offering into temple economy.
- **Werewolf subrace [Tyler, 2026-12-08]**: second curse, same single slot,
  mutually exclusive with Vampire; no bespoke variants; effective race =
  Werewolf. Night Strength I/Speed I/Night Vision (Nether always-on), night
  hunger +50%, meat full / non-meat 50%, no sunlight damage. Morph form =
  wolf at **scale 2.0 [Tyler]** ("a WEREWOLF, not a wolf"). PACK HOWL summons
  2 wolves 30s, cd 90s. **Full moon**: forced wolf form dusk→dawn, unmorph
  and sleep refused, guards read forced form hostile; no forcing in
  Nether/End. Doors mirror vampire (selectable/consent/accidental via wolf-
  form melee 0.02).
- **Bespoke variants [Tyler-approved]**: Treant×Vampire = **CURSED TREANT**,
  Demon×Vampire = **BLOOD DEMON** — designed sheets, not stacks.
- **Per-race heights [Tyler, 2026-12-03]**: native SCALE per race (e.g. Orc
  1.1), hitbox/eye height derive; step height etc. untouched.
- **Morphs [Tyler, 2026-12-03]**: `/morph` other shape — player hidden, real
  entity proxy glued per tick, scale = animal's (bat 0.5 fits 1-block hole
  [Tyler]; Iron Golem 1.5); armor stow (morph wears no armor); feat-earned
  forms incl. **Skeleton [Tyler: "kill enough of them" + "no burn" + "Allow
  the bow too"]** — HP 20, attack 3, daylight-burn exempt, BOWSHOT one true
  arrow cd 1000ms.
- Sleep rules [Tyler, 2026-12-03]: Nether beds for peoples of the dark,
  vampires sleep by day.

## 5. Sorcery
Sources: `~/workspace/argutus-sorcery/DESIGN-BRIEF.md` (APPROVED by Tyler
2026-12-05 with amendments) + `~/workspace/minecraft-sorcery/SPEC.md` (shipped
1.0.1) + README. **Note conflict with DESIGN.md**: plugin sorcery is
Warp/Taint corruption, NOT plant reagents — see gaps.
- **[Tyler rulings]** Corruption in BOTH tracks — **Warp** on caster, **Taint**
  on land; access BOTH — open floor, gated ceiling; **nothing permanent** —
  everything cleansable, steep cost curve; **corrupted churches** spread
  corruption instead of cleansing; **corruption powers + debuffs** — mixed
  state, strongest powers require Sticky Warp.
- Warp: Fleeting 0–300 (decays) + Sticky 0–700 (no decay) = Effective ≤1,000.
  Gain fills Fleeting; past 200, half of new gain spills to Sticky; End draw/
  heavy taint/twists add Sticky directly. [default numbers] Gain by tier×source
  (Overworld/Nether/End): T0 0/1/2, T1 1/2/4, T2 3/6/10, T3 7/13/22, T4
  14/26/45. Taint to casting chunk: T0 0/1/2, T1 1/2/5, T2 3/7/13, T3
  7/15/28, T4 14/30/55. Costs paid even on failure.
- Warp bands: Touched 25–74 (2% twist T2+, Rift-sight, true omens), Marked
  75–149 (5%), … Hunted 300–499 (15% twist; casting surge −25% T3+ cooldowns
  in corrupted land; Sticky 200+ manifestations may fight for caster),
  Reality-Thin 750–1,000 (25% twist T4; Thin-walking needs Sticky 600+).
  Taint bands with saturation/spread/decay; living on tainted land effects
  [Tyler amendment]; rifts/mini-rifts leak creatures + add Taint until closed.
- Casting: grimoire + wand + foci, item-based (never command casting); source
  draw Overworld (open, weakest, cleanest) / Nether (attunement T2+, ~2×
  corruption, heat/fire/blood) / End (gated ceiling, ~3×, space/mind/void);
  T3 channel 1.5s, T4 3s [default]; twists: Backlash, Wrong aspect, Overdraw,
  Manifestation, Rift-spark, Personal echo.
- Progression: **no class/race/faction lock** — anyone with a grimoire casts;
  ceiling gated by source attunement + spell discovery + focus mastery;
  unlocks permanent, cross-server, never re-earned ("effort in acquisition;
  use is generous"). Unlock channels [proposed]: shrine rite, dimension
  pilgrimage, omen/discovery, rift service, mentorship, feat/honor grant,
  relic focus.
- Tiers: 0 Cantrip, 1 Basic (open floor), 2 Adept, 3 Master, 4 Dimensional.
  V1 starter spells (12): Kindling Charm (T0), Gale Step, Stoneward Aegis,
  Mending Touch, Ember Bolt (T1); Ashen Veil, Lantern of the Far Shore, Rift
  Seam (−10 Taint) (T2); Netherstep, Void Grasp (T3); Chorus Bell, Borrowed
  Starfall (T4). Cut rule: cut from bottom of Tier 4 up before cutting
  corruption/cleansing/hooks.
- Cleansing: personal/assisted/Faith-shrine Warp cleansing; land rites, ward
  stakes, shrine/faction anchor; corrupted-church reconsecration; major
  cleansing never transfers Sticky to helper [proposed, Tyler to confirm].
- Race aptitudes [proposed multipliers]: Elf Warp ×0.80; Dwarf Warp ×0.85/
  Taint ×1.10; Orc ×1.10/×1.15; Halfling Taint ×0.80; Tiefling Nether Warp
  ×0.75; Demon Warp ×0.70/Taint ×1.35; Merfolk ×0.95/Taint ×0.85 near water;
  Treant Overworld Warp ×0.75, land cleansing +15%; Vampire Warp ×0.90/Sticky
  ×1.10; Aarakocra movement stability +2; Human baseline. No hard locks.
- Hooks: Faith tenet stances Forbid/Tolerate/Embrace + corrupted churches
  (shrine corruption state, taint aura, inverted services); Justice offenses
  (Unattuned Dimensional Casting T3+, High-Warp Working in Territory);
  Factions threshold alerts; Companies sell foci/reagents/cleansing kits —
  **no separate sorcery currency**. NPC casters = V2.
- NEVER list: no permanent corruption, no command casting, no real-money
  power, no sorcery currency, no hard race/class lock, no claim-protection
  bypass griefing, no uncontrolled offline cascade, no client mods.

## 6. Faith
Sources: `~/workspace/argutus-faith/FAITH-SPEC.md` (§F1–§F19) + README +
`VAMPIRE-CHURCH-DESIGN.md`.
- Religion object: name, founder (player/prophet/seeded), **two tenets** from
  Undeath, Harvest, War, Wealth, Knowledge, Sea, Sun, Darkness, Craft, Death;
  proselytizing vs insular stance; holy text name. Seeded world religions so
  map is never faith-empty; founding at tier-2+ temple for a cost; NPC
  prophets ~1/server/month found faiths/heresies.
- Citizen faith field; conversion drift via temple presence, PRIEST citizens
  (service desk, funerals), missionaries on transport network, household
  drift, state pressure. Affects morale/strikes/migration/requests/barks.
  Daily 04:00 processing; composition bands, majority faith.
- Buildings shrine → temple → cathedral over the Factions altar (anti-
  duplication: Faith extends altar, never duplicates); first TEMPLE + every
  CATHEDRAL = holy site.
- State religion switching **[Tyler §F9/F10]**: authority by government,
  presence, **30-day cooldown (Fascist 14)**, wartime ban, rededication-or-
  contested temples, abandoned-faithful shock, loyalist remnants, settlement
  history; theocracy-vs-state-church hierarchy; Cult of the State (collapses
  on regime change); Theocracy censure pressure; Fascist schism rolls.
- **Religious warfare [Tyler §F11]**: formal war type; evidenced casus belli
  (persecution ledger, holy sites, apostasy, heresy, cult-state standing CB);
  Call to the Faithful; war score; religious settlements (temple handover,
  holy-site custodianship, forced freedom/conversion, reparations to faith,
  prisoner release); religious-war annexation limit.
- **Pilgrimage [Tyler-approved; numbers defaults]**: declared journeys to holy
  sites/relic temples, **600-block minimum** per leg, honest travel (fast/mod
  travel VOIDS), dual close-outs, citizen pilgrims with caps, pilgrim
  protection (PILGRIM KILL at 2× into persecution ledger), grand circuit (two
  relics, one road, R52).
- **Vampire cure + blessing + confirmation [Tyler]**: cure rite temple tiers
  by affliction age; every cure = CURED-UNCONFIRMED, **30-day** confirmation
  deadline (pilgrimage), staged relapse STIRRING → THIRST → SHADOW → FULL
  RELAPSE one stage/7 days; blessing rite (priest + offering, 25/30 days)
  blocks accidental transmission. Werewolf cure parity [Tyler, 2026-12-08].
- **Vampire Church [Tyler, 2026-11-29]**: a vampire-founded faith refuses
  cures, bestows vampirism as mirror rite (consent end-to-end), blessing slot
  becomes ward/Mantle under vampire law, directory, urging (preaching converts
  holder faction's citizens within consent bound), NPC priest officiation.
  State cults follow the leader's vampire nature [Tyler, 2026-12-03].
- Corruption stance [Tyler sorcery train]: faith doctrine on sorcery;
  compliance law (church→people, faith→churches, forced conversion);
  cross-server registry (one registry, two worlds) + settlement shards;
  faith foundings announced as server stories. Death/funerals (priest reduces
  funeral cost in death-purse waterfall).

## 7. Justice
Sources: `~/workspace/argutus-justice/SPEC.md` (§J1–§J18) + README.
- **[Tyler: "add it in as a separate module" + "add a criminal justice
  system"]** Law codes with constitutional limits per government; evidence &
  warrants; courts by government (Republic juries with player jurors, Warband
  trial by combat, Junta courts-martial…); sentences; full prison system
  (facilities, escapes-as-projects, commutation, guard bribery, negotiation/
  petitions/parole oaths).
- **Autonomous prisons [Tyler: "the factions and companies can build and run
  the prisons on their own without player intervention"]**: Director-operated
  faction prisons + company-run private prisons.
- **Director fallback jurisdiction [Tyler amendment]**: MACHINE-SENTENCED —
  mid-band caps, never capital, auto-review; judging precedence human → NPC
  citizen judge → Director fallback (NPC verdicts carry no MACHINE-SENTENCED
  flag).
- **Trial by combat [Tyler second-shelf "Yes for all", R42–R47]**: government
  matrix (Theocracy/Warband embrace; Fascist/Junta/Monarchy/Feudal permit;
  Oligarchy/Collective/Anarchist restrict; Republic criminal BANNED by
  eternity clause, consented civil limb IN; Technocracy NO duels); informed
  wager (sentence sealed first); champions with per-bout consent (capital-
  aware; one-side mercenary champions); R43 sedition rule (demand only vs
  death sentence; winning commutes to LIFE IMPRISONMENT, never acquittal);
  unlawful refusal = Crown legitimacy event (×2 Fascist codes).
- Cross-server warrants & bounties; published read-only enacted-law API
  (Sorcery reads law articles); law-code shards; artifact theft = aggravated
  theft; status offenses (vampirism) where constitution allows.

## 8. Crown (grand strategy)
Sources: `~/workspace/argutus-crown/SPEC.md` (§C0–§C12) + README.
- **Governing law §C0**: it must happen TO the player or PAY the player —
  never require maintenance; Director daily cycle carries everything; a
  mechanic that pings a chore is not in.
- Subjects: vassals/tributaries/puppets, daily auto-tribute, derived liberty
  desire → demands → rebellion → independence; integration over **30 days**
  (leader keeps rank seat); release for goodwill; Director never offers a
  player faction's own subjugation.
- Claims & cores: claims from lost land/holy sites/fabrication projects
  (treasury+time+attribution risk)/missions; cores automatic+invisible (long
  holding + demographic majority).
- War exhaustion: per-war-day accrual (occupied home claims, score deficit;
  blockade pressure 0.8/day), peace recovery; yours exact, theirs honest band.
- Legitimacy DERIVED from append-only event ledger only (successions,
  victories, faith sanction, reigns, pretenders) — no API adds it otherwise;
  low legitimacy → pretender foreign crowns can fund.
- Coalitions: infamy line → public coalition; dissolves when infamy cools or
  punitive war resolves. Mission trees: shared statehood starter + one short
  tree per government (5 nodes), reward-only, faction-level conditions only.
- Occupation: ONE settling number, advances daily, drives garrison bill + tax
  factor, ZERO notifications (test-enforced invariant).
- **Personal unions [Tyler]**: one sovereign two crowns; no tribute/liberty/
  protection/absorption; mutual defence standing; junior's separate war needs
  sovereign assent; strain from decree-rule dissolves at succession; full
  generation + high legitimacy → **UNITED KINGDOM** (only peaceful full-merge
  path; double leader confirmation; junior charter archived).
- **Charters [Tyler]**: Personal/Standard/Grand exploration charters
  **75/radius 8/14d · 400/20/30d · 1500/40/60d** [defaults]; company charters
  under license; Nether/End in scope; fees → Frontier Bounty Fund; rights =
  claim-discount rebate, exploitation gating, first-refusal TRUE BLOCKING
  VETO on pre-claim hook; survey prospects.
- Map modes: political layer hard deliverable (claims drawn live, stable
  per-faction colour, subjects shaded); Faith, Claims&Cores exact-public;
  unrest/exhaustion estimates hidden by default. Annals (Core) chronicle.

## 9. Tournaments
Sources: `~/workspace/argutus-tournaments/SPEC.md` (§T1–§T17, R27–R33) + README.
Numbers **[defaults]** awaiting Tyler/balance audit.
- Called events, never timers: host faction spends treasury, designated arena,
  brackets, purses, citizen champions, pari-mutuel book, renown, Annals.
  Never hosting loses nothing.
- **[Tyler rulings]** R27 yield rule — citizen bouts NEVER lethal; deathmatch
  opt-in, player-only, default off. R28 war enemies only by explicit
  invitation under truce. R29 champion winnings split faction + personal
  share **0.25**. R30 BOTH books — system book and licensed company books —
  behind law × faith GamblingGate (note: system-book cut originally burned;
  no-burned-money doctrine reroutes it). R31 results IN-GAME ONLY, no bridge
  posting. R32 renown/titles shared across servers. R33 Directors may host
  for NPC factions.

## 10. MMO classes / quests / Core progression
Sources: `~/workspace/argutus-mmo/MMO-DESIGN.md` + `SPEC.md` (§M1–§M21);
`~/workspace/argutus-core/README.md`, `PHASE2-SPEC.md`, `PHASE3-SPEC.md`.
- **Addictive on purpose [Tyler: "It needs to be."]**: every chapter report
  names hooks — always-visible next goal, session loop, daily/weekly rhythms,
  visible standing, progression never dead-ends; locked numbers stay locked.
  **Overlord taste note [Tyler]**: overwhelming ruler, fanatically loyal NPC
  administration, commissions in ruler's/faction's name, Adventurer's Guild
  ranked boards; flavour first, concrete mechanics surfaced as named calls.
- Classes **[Tyler]**: roster = **union of WoW + Diablo lists, 20 classes** —
  Warrior, Paladin, Hunter, Rogue, Priest, Death Knight, Shaman, Mage,
  Warlock, Monk, Druid, Demon Hunter, Evoker, Barbarian, Sorcerer,
  Necromancer, Witch Doctor, Spiritborn, Crusader, Wizard. **NOT bound by
  race** (corrected ruling); first pick free and binding, switch = flat
  **500** fee, no daily gate. **No actives in v1** (passives/procs + talents;
  one class active later only by Tyler amendment; mana/energy refused
  outright). Talent respec commit-once-change-rarely.
- Progression: class XP from module content only, never converts to/from
  money or skill XP; curve `80 + 20L + 4L²`; **soft cap 50**, level count
  uncapped; **Paragon** 500 XP/rank, bonus `min(5.0, 0.1×ranks)`% — standing
  only in shipped build. Gear stats on the item; composition caps + PvP
  envelope; legendaries/commissioned crafting mint seams.
- Parties ad-hoc **≤5**, full class XP to each in-range member. Open-world
  boss sites, not instances (v1); death = encounter reset + repair/wound cost
  + short lockout, no item loss; encounter-mob scaling only; citizens on
  existing rails only; **no module currency** (Divinity/market money only);
  no Crown triumphs in v1.
- **Quests = contract family [Tyler integration amendment]**: cities/factions
  give quests from their purse via Companies board engine; only families the
  engine can honestly judge; tiers **I/II/III** (objective ×1.0/×1.5/×2.0,
  XP ×1/×1.5/×2, recommended levels 1/15/30) — **recommendation is
  information, never a gate**. **Adventurer ranks [Tyler hard law: rank
  gating CLOSED]** — Copper 0, Iron 5, Silver 10, Gold 20, Platinum 35,
  Mithril 50, Orichalcum 75, Adamantite 100 completions; visible standing
  ONLY, buys nothing. Class quests pay class XP + mark, never money.
  Seat gate closed at TOWN; hard rank gating for quest postings retired
  (memory topic).
- Core Jobs: **Miner, Woodcutter, Digger, Farmer, Fisher, Hunter** (Builder
  OUT — too farmable). Hold ≤3 jobs, payouts **100%/70%/45%** by slot
  **[Tyler anti-multiclass]**, **1,000/day** money cap, overflow → banked
  skill XP **[Tyler]**; placed-block anti-farm tracker (incl. crops);
  spawner mobs tiny pay, spawner destruction worth more. Livestock: Farmer
  pay only on player-bred animals (provenance tag).
- Core Skills: **Mining, Woodcutting, Excavation, Farming, Fishing, Combat**;
  lifetime XP, levels derived; **passives only [Tyler: "no active things,
  that's what the race stuff is for"]**; Combat bonus vs mobs only, minor PvP
  smoothing; curve "kinda like Diablo IV" [Tyler]. Essentials: homes/warps/
  back; Guide book; Blueprints (capture/share/approvals/author royalties);
  Feller tree-felling.

## 11. Artifacts / Letters / Schemes / Blockades / Link
- **Artifacts** (`~/workspace/argutus-artifacts/SPEC.md` A0–A15, R1–R7
  [Tyler rulings in text]): named unique PHYSICAL items with provenance
  ledger (append-only); one live bound item per id ever, dupes **deleted**
  (R3); capture vests only after enemy holds **24h** (R4); destruction real
  unless rite of preservation (cathedral-tier, officiated, heavy cost) makes
  it indestructible — still stealable/ransomable (R2); citizens/NPC rulers may
  hold (R6); effects are **events, not auras** (Crown legitimacy ledger
  events of five classes, Faith relic-resting fact, Justice aggravated
  theft); **no map markers ever (R5)**; forging commissions, canonization,
  charter discovery, tournament prizes, seeded world artifacts, GREAT WORK
  mint hook.
- **Letters** (`~/workspace/argutus-letters/SPEC.md` §L0–§L16): **two-channel
  law [Tyler verbatim: "for 3 keep both, with bonuses for using the
  non-instant declaration"]** — instant diplomacy untouched/untaxed/ungated;
  letter form earns bonus package paid for hand-carried risk. R61 pouch/
  guaranteed delivery = ZERO bonuses; R62 carrier's private brawl doesn't
  void, only declarer-faction hostile acts do; R63 undelivered Tier 0 expires
  **30 days**; R64 alliance ratification = Tier 2 instrument; R65 decoy cap
  **3/dispatch**; R66 broken seal voids bonus never the act, forged seal voids
  act in full. "Theft steals paper, not peace."
- **Schemes** (`~/workspace/argutus-schemes/SPEC.md` §S0–§S16, R54–R60):
  espionage is EYES, schemes are HANDS; started once, ridden on daily cycle,
  no check-in chore. Four schemes: **Fabricate Claim** (project XOR scheme
  R58; late exposure destroys claim, grants victim annexation-grade CB R55),
  **Sway/Turn** (citizens covertly; player officers only via R56 overt bribe —
  offer shown, player decides, refusal spends scheme), **Undermine** (capped
  legitimacy weather, floor-enforced), **Assassination** (citizens only,
  never players; confirm-at-ready or pre-authorized, signed act R59); plus
  **HUNT** counter-scheme (suspicion-backed / blind standing R60). Sabotage is
  NOT a scheme. Handicap: NPC factions full menu vs NPC at ×0.7 cadence cap 1;
  vs player factions HUNT only. Director NEVER initiates for player faction.
  No map layer ever.
- **Blockades** (`~/workspace/argutus-blockades/SPEC.md` §B1–§B14, R67–R72):
  ONE war action inside declared war — armed ships off enemy port strangle
  sea trade until beaten/bought off/recalled/unfunded/war ends; no lapse
  ending (R67); effectiveness from NPCs ShipMath (one formula); Crown
  exhaustion pull 0.8/day; mercenary hulls; player blockade-runners resolved,
  caught runners filed into Justice as smuggling; LIFT BLOCKADE settlement
  term (indemnity treasury→treasury, no buy-off immunity).
- **Link** (`~/workspace/argutus-link/SPEC.md`): Bedrock↔Java identity merge
  exactly-once [Tyler design] — wallet move, skills/MMO XP/renown sum, jobs
  union one legal step, race/faction survivor-wins. Craft analogue: npub is
  the person (already FEDERATION.md).

---

## (1) Gaps vs current DESIGN.md / FEDERATION.md

DESIGN.md currently names the systems in one line and captures: uniform tax +
no burned money (no table), villages linked to factions, companies hire
villagers, Director opt-in default OFF, sorcery = plant reagents + six schools
(fire/frost/grave/storm/nature/void), faith = shrines/blessings/holy vs grave.
Missing or contradicted:

1. **Sorcery model conflict (biggest)**: plugin sorcery is Warp/Taint
   corruption with Overworld/Nether/End source draws, tiers 0–4, 12 named
   spells, corrupted churches, cleansing campaigns — Tyler-approved
   2026-12-05. DESIGN.md's plant-reagent/school model is a different system
   (Dec 18 ruling). Both can coexist (reagents as foci/cleansing inputs;
   Emberdeep/Hollow = Nether/End draws) but DESIGN.md must say how, or one
   silently replaces an approved system. Race aptitudes, twist table, NEVER
   list also uncaptured.
2. **Governments entirely absent**: 11 governments, weekly levy table, titles,
   doctrines, composition (Ethnostate/Dominant/Melting Pot + Cursed
   Theocracy), coups/civil wars/espionage, military ladder, constitutions,
   traditions, trust, citizenship baseline. DESIGN.md slice 6 says
   "factions/claims/governments/tax" with no scope — this is the largest
   single system in the stack.
3. **Tax table absent**: uniform transaction rates (10/5/1/0) and the weekly
   levy engine (average-balance, 250 floor, offline thresholds) — FEDERATION
   stage 4 needs the table to price Craft territory tax.
4. **Races absent**: 10 base races + signature actives, Vampire/Werewolf subrace
   overlays with 4 acquisition doors + blessing, bespoke variants, heights,
   morphs. DESIGN.md has no player-race system at all (villagers only).
5. **MMO absent**: 20 WoW∪Diablo classes, passives/talents, soft cap 50 +
   Paragon, parties ≤5, boss sites, quest contract families + tiers,
   adventurer ranks (no gating), addictive-on-purpose hooks, Overlord taste.
   DESIGN.md dungeons exist but aren't boss sites/quest content.
6. **Core Jobs/Skills absent**: 6 jobs (100/70/45, 1,000/day cap→XP overflow,
   anti-farm placed-block rule), 6 passive skills — Technocracy, companies'
   industry identity, and NPC worker bounds all key off these.
7. **Companies scope absent**: contracts board, tenancy, board pushout,
   government climate/nationalization, banking (0.40 reserve, usury matrix),
   stock market + NPC participation + derivatives waves, company towns,
   sovereign company factions, tax farming.
8. **NPC depth absent**: citizens vs workers, caps (3/10/10/20/10/80/8, Tyler
   CEO uncapped), wages/quit-at-unpaid-day-3, families/generations, plague,
   prisoners/ransom, crime/smuggling, ports/ships/caravans/tolls, migration,
   NPC factions + Director mandates/handicap/NEVER list, village-founding
   rules (villagers NOT converted), open-competition/no-player-supremacy,
   zombie citizens, building-ignores-torches.
9. **Faith scope absent**: tenets, state-religion switching rules, religious
   war type + CB evidence, pilgrimage, cure/blessing/relapse, Vampire Church,
   corrupted churches, compliance law. DESIGN.md "holy vs grave magic" is not
   this system.
10. **Justice/Crown/Tournaments/Artifacts/Letters/Schemes/Blockades absent**
    as named modules — DESIGN.md lists justice/crown/tournaments in the intro
    line only; artifacts/letters/schemes/blockades not mentioned at all.
11. **Cross-cutting laws absent**: Interface Law (GUI+text parity — in Craft:
    controller+KBM parity per surface), Crown §C0 no-chore law, schemes/
    tournaments called-not-timer shape, daily 04:00 beat, config-everything,
    optional-module degradation, no-map-marker rules (artifacts/schemes),
    results-in-game-only (tournaments), instant channel never taxed (letters).
12. **FEDERATION.md gaps**: stage 4 tax needs the uniform table + weekly levy
    question (does Craft run the levy on shared wallet?); mail stage should
    cite try-and-warn/compensation-fund/30-day expiry rules; faction stage
    should cite trust, constitutions, invasion no-offline-raiding (present),
    and that companies/faith registry/justice warrants/renown are also
    unitary records in the plugin stack, not just factions+wallet.

## (2) Roadmap items exceeding near-term slices

Everything in §6–§11 above is post-slice-6 material at plugin scale; the
heaviest, in rough dependency order: full 11-government politics (coups/civil
wars/espionage/constitutions/traditions/military), racial composition,
subrace transmission webs + morphs, Warp/Taint + rifts + corrupted churches,
faith registry + religious wars + pilgrimage + Vampire Church, justice courts/
prisons/trial-by-combat, Crown subjects/unions/charters/coalitions, companies
banking/stock/derivatives/nationalization, NPC generations/plague/ports/
naval/Great Projects/institutions, MMO talents/gear/boss sites/quest tiers,
artifacts/letters/schemes/blockades/tournaments. Several carry Tyler-locked
numbers (governments, races, classes, tax) and several are explicitly
design-default numbers awaiting his ruling (traditions, tournaments,
pilgrimage, charters, sorcery tables) — port the locked ones verbatim, flag
the defaults when implementing.

## (3) What should shape slices 5–8 specifically

(DESIGN.md order: 5 Structures/villages+faction link, 6 Argutus systems I,
7 Dimensions/bosses, 8 Machines.)

Slice 5 (villages/structures):
- Village founding law: generated village = valid NPC-faction capital site,
  preferred over raw terrain; beds = housing stock day one; **vanilla
  villagers are NOT converted** into citizens — citizens arrive on normal
  rails around them; no conjuring (standard treasury/upkeep from day one);
  footprint claims priced on normal rails; claimed village blocked.
  (`VILLAGE-FOUNDING-DESIGN.md`) Decide now whether Craft villagers ARE the
  citizens (DESIGN.md says "villagers are NPC citizens") — that contradicts
  the plugin ruling; either record the deliberate difference or keep two
  populations.
- Village buildings should map to plugin town-planner set: shrine→temple→
  cathedral tiers, market, barracks, mill, smith, farm, service desks
  (priest/healer/shopkeeper), beds/housing capacity gating arrivals.
- Dungeons = MMO boss sites (open-world, not instances) + charter discovery
  targets; seed artifact/relic placement hooks now (relic temple = pilgrimage
  destination, holy site).
- Citizens need purses/wages/food/housing fields from birth — retrofitting
  the money loop onto decorative villagers is the expensive path. Caps
  (citizens/faction 20, NPCs/chunk 8) should shape village size generation.

Slice 6 (factions/claims/governments/tax, market):
- Implement the tax table + no-burned-money as the founding economy law;
  market purchase tax is location-based (claim owner collects, wilderness 0,
  sells untaxed), fee refund on failed treasury leg.
- Claims: 10+5/member, 50/claim, home chunk free, progressive upkeep
  2/5/10, 24h grace then oldest drop, enclaves allowed, trust grants.
- Government pick must be informed (full pros/cons GUI) even if only 3
  governments ship first (plugin Phase 1 precedent: Monarchy/Republic/
  Warband — three tax models); roster closed at 11, don't invent a 12th.
- Citizenship baseline gradient (factionless −5% sell, +10pp fees, respawn
  25 vs 50) is the join incentive — cheap to ship, load-bearing.
- Director opt-in default OFF + NEVER-claims-land from day one; NPC faction
  handicap ×0.7. Companies hire villagers only via treasury-paid wages with
  quit-at-unpaid-day-3; worker output to chests, no auto-sell, Builder 28%.
- Market: price book supply curve + daily sell cap + mail try-and-warn/
  compensation/30-day expiry are the shipped shapes; federation stage 1
  already live per FEDERATION.md.

Slice 7 (Emberdeep/Hollow, bosses):
- Dimensions are sorcery sources: Emberdeep = Nether draw (attunement,
  ~2× corruption, vampire/werewolf night package always-on, Demon Strength,
  Nether beds for peoples of the dark), Hollow = End draw (gated ceiling,
  ~3×, Sticky spill). Boss sites + Pale Wyrm/Crownless King should drop
  encounter materials feeding the real economy, death = reset + wound cost,
  no item loss (MMO Q6).
- Charter scope includes dimensions; first-refusal veto seam belongs in the
  claim path before charters exist.

Slice 8 (machines):
- Machines-vs-sorcery parity table in DESIGN.md is new (no plugin precedent);
  plugin precedent that DOES apply: no separate currency, costs paid on
  failure, failure modes named per path, and the genetics lab must respect
  subrace consent law (deliberate turning = consent; accidents are the
  dangerous exception) and blessing defense.
- Automation must not void items into money (worker chest-full = idle) and
  must respect anti-farm placed-block provenance (Core tracker + livestock
  provenance) or it becomes a money printer against the price book.
