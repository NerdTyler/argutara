# Gemini module fidelity audit vs PLUGIN_SCOPE.md

Audited 2026-12-19 against `docs/PLUGIN_SCOPE.md` (Tyler rulings as recorded
there). Scope: all 26 Gemini modules named in the audit order, in
`godot/scripts/`. Read-only audit — no code edited, nothing published.
Line refs are `file.gd:line` at audit time (HEAD `4beeb1b`, v0.23.32).

Verdicts: **FAITHFUL** (matches rulings) · **GAPS** (faithful core, missing
ruled mechanics) · **DIVERGENT** (contradicts a ruling or replaces a locked
roster/number set) · **INVENTED** (no plugin counterpart; judged only on the
cross-cutting laws). "Missing" means absent from the module, not necessarily
absent from the game — several mechanics may live in `main.gd`/other modules;
wiring was not audited beyond preload presence (all 26 are preloaded in
`main.gd`, most module headers still claim "nothing wired yet" — stale).

## Cross-cutting findings (apply to nearly every module)

1. **No burned money — largely honored, and self-tested.** The economy
   modules reject tax/rent/fee transfers with no named recipient
   (`missing_tax_recipient`, `rejected_burn`, burn-sink blocklists) and
   assert coin conservation in selftests. Exceptions: `party_tower_defense`
   (below), and minting (not burning) in `tutorial_quests` starter grants,
   `content_packs` coin pouches, `advancement_tree` item rewards.
2. **Uniform tax table — correct rates, wrong unknown default.** Every copy
   of the table is fascist 10 / standard seven 5 / oligarchy 1 /
   anarchist+warband 0, wilderness/empty/none 0. But an *unknown* non-empty
   government string falls back to **5**, where PLUGIN_SCOPE says
   "Anarchist/Warband/wilderness/**unknown 0%**". Same fallback in
   `claim_protection.gd:63`, `company_shops.gd:59`, `market_stalls.gd:69`,
   `federation_sync.gd:82`, `faction_diplomacy.gd:87` (inherited from
   `argutus_systems.gd:69`, not Gemini's invention — fix once, centrally).
   `justice_court.gd:48-54,113` is worse: only fascist/oligarchy/anarchist/
   warband/wilderness are explicit, everything else incl. empty/unknown/none
   defaults to 0.05. Its `compute_tax_owed` is also dead code — no verdict
   path calls it; fines are untaxed flat transfers (`justice_court.gd:717`).
3. **Director default OFF — honored everywhere, mostly inert.** Every module
   defaults its director/auto-run flag false. In most (shops, stalls,
   schedules, ambience, converter, party_*) the flag gates nothing — it is a
   stored boolean, not a mandate. Only `claim_protection.gd:135,219-220`
   (Director NEVER claims, enforced even when ON) and
   `federation_sync.gd:207-218` (rejects Director-owned claims on import)
   give it teeth. No module implements mandate scope, ADVISOR demotion, or
   the ×0.7 NPC-faction handicap.
4. **Both-controls — snapshot-deep.** Modules ship `build_*_ui_snapshot`
   models with kbm/controller hints; only `shop_stall_panels.gd:447-466`
   handles real input (ui_up/ui_down/ui_accept/ui_cancel — no left/right,
   no quantity keys). **No module ships the text-command half** of the
   Interface Law (GUI + command parity); `localization_tables` has command
   strings but no commands. If commands live in `main.gd`, parity is
   unverifiable from these modules.
5. **Daily 04:00 beat — absent everywhere.** No module references 04:00
   America/Detroit or a daily simulation beat. Daily mechanics are
   caller-driven resets/expiries (`market_stalls.gd:443` reset_daily_caps,
   `schemes_intrigue.gd:284` expire_secrets, `faction_diplomacy.gd:247`
   expire_treaties, `letters_mail.gd:616` process_expired_letters) with no
   beat contract, and no weekly Sunday levy anywhere.
6. **Config numbers — not config.** PLUGIN_SCOPE: "All numbers live in
   config; tuning needs no recompile." Gemini numbers are `const` tables and
   literals in code (tax tables ×6 copies, schedules, catalogs, modifier
   tables). Only `party_modes` takes a config Dictionary. Every invented
   number below is therefore a recompile-to-tune number.
7. **Unitary factions — federation shape is uniform but blunt.** Later
   modules all use kind-30078 envelopes, LWW (seq > ts > node_id > id),
   8192-id dedup. That is a *replication* shape, not the unitary record:
   whole-payload LWW can silently overwrite a faction's single record with a
   stale node's copy, and `federation_sync` syncs **claims** across nodes
   (`federation_sync.gd:30-34`) where PLUGIN_SCOPE says claims/towns are
   per-world — only identity/roster/diplomacy/government/treasury are
   unitary. Public kind-30078 also carries payloads PLUGIN_SCOPE keeps
   private (letter bodies, scheme plots, court dockets — see per-module).
8. **Vampire/werewolf mutual exclusion — honored where present.** Only
   `races_classes` implements subraces; exclusion is enforced
   (`races_classes.gd:167,197,720-773`). No other module touches it — notably
   `faith_rituals` has no cure/blessing/confirmation despite Faith owning
   those rites in PLUGIN_SCOPE §6.

## Per-module verdicts

### claim_protection.gd (829) — GAPS
Faithful: tax table + no-burn transfer with recipient guard
(`claim_protection.gd:83-114`), Director default OFF and never-claims
(`:30,135,219`), wilderness untaxed, map overlay.
Divergent/missing vs §1: claims are free radius circles (4–64,
`claim_protection.gd:17-19,210-271`) — no 50/claim cost, no 10+5/member
limit, no progressive upkeep 2/5/10, no 24h grace/auto-drop, no founding
home chunk. Overlap rejection (`:222-241`) forbids enclaves-in-territory and
company tenancy shapes. "Ally build" flag (`:262,420`) is not `/f trust`
(no Officer+ gate, no cross-server trust record, no enemy-faction trust).
No government permission matrix, no territory alerts. Unknown-gov tax = 5
(`:63`).

### company_shops.gd (753) — GAPS
Faithful: uniform tax, atomic buy/sell, missing-recipient rejection,
ledger, Director OFF.
Divergent: **sell-to-shop is taxed** (`company_shops.gd:330-416`, tax at
`:362-392`); PLUGIN_SCOPE §3 market shape taxes buys by location and leaves
sells untaxed — if company shops follow the market shape this is wrong, if
they follow generic transaction tax it needs saying. Tax jurisdiction is
the shop's stored government string, not "taxed where based (HQ) and
operating" (§2) — no HQ, no operating-location check. Missing: tenancy,
contracts board, board pushout, government climate/nationalization,
company treasury rules (wallets are caller dictionaries). Unknown-gov = 5
(`:59`).

### market_stalls.gd (910) — GAPS
Faithful: uniform tax both sides, rent/renew reject without recipient
(`market_stalls.gd:259,301`), escrow recovery of stock on expiry/release
(`:146-163,352-378`) — genuinely no-burn for items too.
Divergent/invented: stall leases, market hours 06:00–20:00 (`:21-22`),
featured-deal discounts up to 90% (`:402,473`), per-player daily caps
(`:443,509`) have no plugin counterpart — invented numbers, const-locked.
Buy-side offers taxed same as sell-side (`:479-580`), same §3 question as
company_shops. Daily caps reset is caller-driven, no 04:00 beat.
Unknown-gov = 5 (`:69`).

### citizen_schedules.gd (508) — GAPS
Faithful: Director OFF, controller/KBM snapshot, minute-of-day clock.
Missing vs §2: roles are farmer/merchant/blacksmith/guard/priest/builder/
scribe/mayor (`citizen_schedules.gd:24-37`) — not the citizen/worker split,
no purses/wages/food/housing, no caps (20/faction etc.), no quit-at-
unpaid-day-3, no families. Schedules are const tables (`:37-125`), not
config. Promotion/demotion bridge (`:270-294`) materializes bodies with no
wage or cap check. Harmless as a schedule table; it is not the NPC system.

### content_packs.gd (379) — INVENTED, cross-cutting OK
No plugin counterpart. Honors: original names, `has_boss: false` enforced
by validator (`content_packs.gd:255-256`) — consistent with bosses deferred
to combat update, but note PLUGIN_SCOPE §10 wants boss *sites* seeded;
this module actively rejects them. Coin pouches are minted loot
(`:127,132,145`) — "freshly rolled rewards" per header (`:12`); minting is
not burning, but it is unpriced against the §3 price book. No Director flag
at all (only module besides party_modes/shop panels without one).

### mod_converter_depth.gd (721) — DIVERGENT (license law)
Clean-room mapping/scoring is in spirit. But `ALLOWED_LICENSES`
(`mod_converter_depth.gd:36-46`) accepts Apache-2.0, BSD, ISC, CC0,
Unlicense, Zlib — Tyler's ruling is **MIT-only code reuse** (AGENTS.md hard
rule 1; PLUGIN_SCOPE "only MIT code copied"). A converter that green-lights
Apache/BSD source contradicts it. Director flag inert (`:84`). No money/tax
surface.

### localization_tables.gd (701) — GAPS (strings contradict mechanics)
en/es/zh parity tables, drop=G and controller strings present. But strings
assert mechanics the modules don't implement: "unrouted tax enters escrow"
(`localization_tables.gd:82`) — modules *reject* unrouted tax, no escrow
exists; escrow-refund and tower-refund strings (`:121,156`) describe
partial-refund behavior `party_tower_defense` explicitly removed. Command
strings (`:175-176`) with no commands behind them (Interface Law gap #4).

### party_modes.gd (274) — GAPS
14 modes, config-Dictionary driven (only module honoring config-numbers).
House cut is a flat **5%** (`party_modes.gd:86-91`) regardless of host
government — if the cut is a transaction tax it violates the uniform table
(fascist host should be 10, anarchist/warband/wilderness 0); if it's a
house fee, the recipient is named only in a comment (`:87-88`), the return
dict carries no recipient — no-burn is asserted, not enforced. Entry fee
default 10 (`:51`) invented. No Director flag, no UI snapshot, no
both-controls surface. NPC combatants die in simulation with no yield rule
(cf. tournaments R27 — party modes aren't tournaments, but citizen/NPC
lethality is unaddressed).

### party_parkour.gd (310) / party_spleef.gd (423) — INVENTED, OK
No money, no tax, Director OFF (inert), UI snapshots with controller hints.
No plugin counterpart and no ruling touched. Spleef elimination is
fall-based, no lethality question.

### party_tower_defense.gd (409) — DIVERGENT (burn + mint, if gold is real)
Sell refund is 100% (`party_tower_defense.gd:82,191-195`) — good. But
place/upgrade deduct wallet gold to **no recipient**
(`:127-182`, deductions at `:144,177`) and unsold towers' invested gold
simply vanishes at match end; starting gold 200 is minted (`:81,119`) and
kill rewards mint (`:288-292`). If this gold is match-local scrip, that's
fine but nowhere stated; if it ever touches real wallets it burns and
mints against §cross-cutting law 1. Needs an explicit isolation statement
or recipient routing.

### shop_stall_panels.gd (609) — GAPS
Faithful: tax breakdown math matches modules (`shop_stall_panels.gd:83-93`),
missing-recipient blocks taxed intent (`:170`), price-book kind-30078 /
`d=price-book` shape matches §3 federation. Divergent: recipient display
invents `faction:<id>` from snapshot faction_id (`:100-113`) — a named
recipient the economy modules may not actually credit. Real input handling
exists but partial (`:447-466`: up/down/accept/cancel only). No text-command
parity. No Director flag (UI module; acceptable).

### federation_sync.gd (436) — DIVERGENT (unitary scope)
Faithful: no-burn + uniform-rate validation on import
(`federation_sync.gd:219-240`), Director-claim rejection (`:207-218`),
dedup/LWW. Divergent: syncs claims/shops/stalls as whole-domain payloads
across argutara/vanilla/hybrid (`:30-35`) — claims are per-world under the
unitary ruling, and whole-payload LWW lets a stale node overwrite the
single record instead of merging unitary fields. Balances/treasuries in
payloads ride public kind-30078; §3 says balances never public. Unknown-gov
= 5 (`:82`), and validation enforces that wrong rate on peers.

### faction_diplomacy.gd (581) — DIVERGENT (government rules absent)
Faithful: tribute/reparations no-burn with recipient guards
(`faction_diplomacy.gd:269-353`), unitary diplomacy record shape, Director
OFF. Divergent: `set_relation`/`declare_war`/`make_peace` (`:149-191`)
take no government input — Warband truces-only/max-3-days, Anarchist no
formal war or binding alliances, Fascist alliance bans (Republic/
Collective/Anarchist), Theocracy demon-alliance ban, kinship lock: none
enforced, all settable. Treaty/relation expiry auto-reverts to neutral
(`:247-265`) — for war relations set with an expiry this is the auto-peace
R67 abolished. Default truce 7 days (`:186`) exceeds Warband's 3. Vassal
relation exists (`:28`) with no tribute rate, liberty desire, or Crown §8
mechanics. Unknown-gov = 5 (`:87`); tax table present but unused by any
transfer here.

### justice_court.gd (1407) — GAPS, tax table DIVERGENT
Faithful: escrow bounties with burn-recipient blocklist
(`justice_court.gd:57-64,405-550`), cancel refunds poster, fines/restitution
route to named wallets (`:684-780`), Director OFF, unitary warrant/docket
shape. Divergent: tax table defaults unknown/empty to 5% and
`compute_tax_owed` is dead code (`:48-54,109-118`). Missing vs §7: verdicts
are only acquitted/fine/restitution/banish (`:35-40`) — no prison system,
no trial by combat (R42–R47 government matrix), no jury rules (panel votes
exist `:573-683` with no government-dependent composition), no
MACHINE-SENTENCED Director fallback with mid-band caps, no law codes /
constitutional limits, no autonomous prisons. Crime list (`:17-24`) omits
artifact theft (aggravated), sorcery offenses, status offenses.

### faith_rituals.gd (1062) — DIVERGENT (invented system replaces §6)
Faithful: tithe routes to named treasury or rejects
(`faith_rituals.gd:535-637`, guard `:556-565`), burn-sink blocklist,
Director OFF. Divergent: religion is five invented "aspects"
(ember/dawn/stone/vigil/grave, `:24`) with blessing/ritual catalogs
(`:38-188`) — no two-tenet religion object, no proselytizing stance, no
state-religion switching (30d/Fascist 14d), no religious war/CB, no
pilgrimage, **no vampire cure/blessing/confirmation or Vampire Church**
(Faith's ruled jobs), no citizen faith field or 04:00 conversion drift.
Corruption is Blight/Hollowing meters (`:15-16,497-534`), a third corruption
model beside plugin Warp/Taint and DESIGN plant reagents — PLUGIN_SCOPE
gap #1 unresolved here. Blessing durations 240–420s and tithe minimums are
invented const numbers.

### tutorial_quests.gd (626) — GAPS
Faithful: reward claim requires source treasury or explicit starter-grant
flag, double-claim blocked (`tutorial_quests.gd:331-381`), drop=G hints
kbm+pad, skip exists (`:382-387`) so the chain doesn't hard-gate play.
Divergent: `starter_grant=true` is a sanctioned mint (`:18,357-377`) —
220 coins total across the chain (`:44-187`) created from nothing; fine if
Tyler wants a starter grant, but it is a money source with no ruling behind
it. Ordered prereq chain is tutorial-appropriate; not the §10 quest-contract
family (no purse-funded postings, tiers, adventurer ranks).

### advancement_tree.gd (1111) — INVENTED, mostly OK
No plugin counterpart (nearest: §10 visible standing). Rewards are badges/
renown XP/items, no coins (`advancement_tree.gd:95-386`) — renown_xp is a
new progression currency; §10 says no module currency and class XP never
converts — renown here converts to nothing, but it is a second standing
track beside adventurer ranks. Item rewards mint items. Director OFF,
snapshot parity hints. Prereq gating is advancement-appropriate, not rank
gating of content.

### structure_pack_2.gd (1079) — INVENTED, OK with note
Castle/ruin/dungeon-room catalog, `has_boss: false` everywhere, boss name
tokens forbidden (`structure_pack_2.gd:33-34`). Same note as content_packs:
actively excludes the boss sites §10/§(3) want seeded. Federation placement
sync is per-world data riding the unitary shape (cf. federation_sync).
Director OFF (inert). No money surface.

### biome_ambience.gd (503) — INVENTED, OK
Pure ambience mix tables, no money/tax/Director behavior (flag inert).
Federation-syncing ambience overrides is harmless but pointless unitary
surface. Numbers const-locked.

### schemes_intrigue.gd (644) — DIVERGENT (§11 schemes replaced)
Faithful: escrow assassin contracts refund on cancel, blackmail/bribe
no-burn guards (`schemes_intrigue.gd:210-402`), Director OFF.
Divergent: plot kinds are coup/embezzle/**sabotage**/smear/espionage
(`:24`) — PLUGIN_SCOPE §11: "Sabotage is NOT a scheme", and the four ruled
schemes (Fabricate Claim, Sway/Turn, Undermine, Assassination) plus HUNT
are absent. Assassin contracts take any `target_id` (`:299-339`) — no
citizens-only/never-players enforcement, no signed-act/confirm-at-ready
(R59). No daily-cycle riding (advance is caller-pushed `:163-175`), no
NPC-vs-player handicap (full menu vs player factions, no HUNT-only limit),
no Director-never-initiates enforcement beyond the inert flag. Plots ride
public kind-30078 (`:406-484`) — §11: no map layer ever, and covert plots
on a public relay defeat the system.

### letters_mail.gd (1207) — DIVERGENT (privacy + §11 letter law absent)
Faithful: escrow enclosures lossless, expiry returns to sender with refund
(`letters_mail.gd:616-632`), postage routes to named treasury or 0 in
wilderness (`:136-154`), Director OFF, cross-server mailbox shape.
Divergent: letter bodies ride **plaintext kind-30078 content**
(`:197-227`, `"envelope_type": "relay_nip17_ready"` is a label, not
encryption) — §3 mail is NIP-17 gift-wrapped; publishing private mail to a
relay is the single worst privacy divergence in the set. Postage by seal
tier 1/3/5/12 (`:28-33`) invented; expiry 7 days (`:42`) vs §3/§11 30 days.
None of the §11 two-channel law: no instant-vs-letter bonus package, no
decoys (R65), no broken/forged seal rules (R66), no Tier 0/2 instruments.

### artifacts_relics.gd (1060) — GAPS
Faithful: 1-of-1 catalog, duplicate mint rejected
(`artifacts_relics.gd:288-291`), append-only provenance (`:531-621`),
grave custody lossless, no map markers anywhere (R5 honored by absence).
Missing vs §11: capture vesting after 24h enemy hold (R4) — transfer is
instant (`:334-386`); destruction/rite-of-preservation (R2) — relics are
simply non-burnable/non-decayable; citizen/NPC-ruler holders (R6) —
holder types are player/faction/shrine/grave/escrow (`:18`), no citizen;
effects-as-events (Crown/Faith/Justice hooks) absent; dupe *deletion* (R3)
is mint rejection only, no federation dupe resolution beyond LWW.

### tournaments.gd (938) — GAPS (R27–R33 mostly absent)
Faithful: entry-fee escrow, cancel refunds every entrant, arena fee
requires named treasury, exact integer payout conservation
(`tournaments.gd:194-645`), Director OFF. Divergent/missing: arena fee is
invented bps up to 25% (`:72-74,217-222`) — R30's system-book cut rerouted
by no-burn doctrine is not this; no pari-mutuel book or GamblingGate
(law × faith) at all. No citizen champions, so R27 yield rule and R29
0.25 champion split are unimplemented; no deathmatch opt-in flag (R27);
no war-enemy invitation/truce check (R28); no renown/titles (R32);
Director hosting for NPC factions (R33) is the inert flag. Prize split
60/30/10 (`:72`) invented. Results ride federation events (`:700-787`) —
R31 in-game only, no bridge posting, needs the integrator to keep these
off public relays.

### races_classes.gd (1291) — DIVERGENT (locked rosters replaced)
Faithful: **vampire/werewolf mutual exclusion enforced**
(`races_classes.gd:27,167,197,561-600,720-773`), one subrace slot, cure
exists, unitary character record, drop=G, controller hints, Director OFF.
Divergent vs §4/§10 locked rosters: **6 races** (human/elf/dwarf/orc/
halffolk/ashenborn, `:30-152`) vs 11 ruled — tiefling, merfolk, demon,
aarakocra, treant missing, halfling renamed, ashenborn invented; stats are
HP-100/D&D-attribute scale (`:37-47`) vs ruled HP 12–26 perk/drawback
pairs; no signature actives, heights, morphs, feeding, transmission doors,
blessing, full-moon forced form, werewolf scale 2.0. **6 invented classes**
(warden/ranger/smith/arcanist/skirmisher/envoy, `:218-490`) vs 20
WoW∪Diablo ruled; classes have **actives with mana/stamina costs**
(`:803-859`) where §10 rules no actives in v1 and mana/energy refused
outright. `set_race`/`set_class` are free and instant (`:692-719`) vs race
permanent and class switch flat 500. Subrace stat deltas invented. This
module needs a Tyler ruling that Argutara deliberately diverges, or a
rewrite to the locked rosters — it cannot silently stand as the port.

### weather_seasons.gd (1201) — DIVERGENT (seasons on, invented modifiers)
PLUGIN_SCOPE §2: Seasons shipped **disabled** (`seasons.enabled: false`).
This module has no enable/disable switch at all — calendar, weather rolls
and modifiers are always live (`weather_seasons.gd:465-805`), 28-day
seasons (`:23`) and crop/market/travel/corruption modifier tables
(`:57-164`, stacking to crop ×1.45 in events) are invented const numbers
that move the economy (market_bonus_mult) with no ruling. Director OFF.
Federation calendar sync is reasonable unitary-adjacent shape.

## Summary

| Module | Verdict |
|---|---|
| claim_protection | GAPS |
| company_shops | GAPS |
| market_stalls | GAPS |
| citizen_schedules | GAPS |
| content_packs | INVENTED, OK |
| mod_converter_depth | DIVERGENT (license) |
| localization_tables | GAPS |
| party_modes | GAPS |
| party_parkour | INVENTED, OK |
| party_spleef | INVENTED, OK |
| party_tower_defense | DIVERGENT (burn/mint if real gold) |
| shop_stall_panels | GAPS |
| federation_sync | DIVERGENT (unitary scope) |
| faction_diplomacy | DIVERGENT (gov rules) |
| justice_court | GAPS + tax DIVERGENT |
| faith_rituals | DIVERGENT (replaces §6) |
| tutorial_quests | GAPS |
| advancement_tree | INVENTED, OK |
| structure_pack_2 | INVENTED, OK |
| biome_ambience | INVENTED, OK |
| schemes_intrigue | DIVERGENT (replaces §11) |
| letters_mail | DIVERGENT (plaintext mail) |
| artifacts_relics | GAPS |
| tournaments | GAPS (R27–R33 absent) |
| races_classes | DIVERGENT (locked rosters) |
| weather_seasons | DIVERGENT (seasons on) |

**Pattern:** Gemini faithfully implements the two laws it was evidently
briefed on — no burned money and Director-default-OFF — and copies the tax
rates correctly. It does not implement the systems PLUGIN_SCOPE actually
specifies: where a ruled system exists (faith, schemes, letters, races/
classes, diplomacy, seasons), the module is a plausible invented substitute
with invented const numbers, missing the ruled mechanics, government
matrices, daily 04:00 beat, config layer, and text-command parity. Nothing
here is unusable, but faith/schemes/letters/races-classes/diplomacy/
weather should not be wired as "the plugin system ported" without Tyler
either ruling the divergence deliberate for Argutara or ordering the ruled
mechanics in. Highest-risk single items: plaintext mail on kind-30078
(`letters_mail.gd:197-227`), public scheme plots, unknown-government tax
defaulting to 5% in six places, and seasons always-on moving market prices.
