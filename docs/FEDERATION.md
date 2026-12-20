# Federation link: Argutara ↔ Minecraft servers

Tyler's ruling (2026-12-18): link the economy and factions with the
Minecraft servers. Argutara becomes the **third node** in the
existing Argutus federation — hybrid Minecraft, vanilla Minecraft, and
Craft — under the same laws that already govern the two Minecraft
servers:

- **"Argutus is Argutus"**: a faction is ONE entity spanning all
  worlds. Identity, roster, diplomacy, government, and the faction
  treasury are a single record. Only physical things stay per-world:
  towns, claims, citizens, town treasuries.
- **No burned money**: every charge names its recipient; failed
  credits refund the payer. Uniform tax by government type.
- **Prices travel, balances don't go public**: the market federation
  doctrine (§M11) — demand signals and public prices move over Nostr;
  balances and per-player trades never touch public relays.

## Identity bridge

The npub is the person. A Minecraft player who ran `/market linknpub`
is the same person logging into Craft with that npub — same faction
membership, same wallet, same mail. No new account linking step in
Craft: Nostr login *is* the link.

## Economy link, in stages

1. **Price federation (live in Craft now).** Author pinned
   2026-12-20 to the shared Argutus Market identity
   (`npub1agmz06678880vrpjfaua7aphs9u6pg2dlcm4z2cd8eyk70cpu5cqlg2mnz`,
   one identity across hybrid + vanilla); federation node authors
   pinned likewise (hybrid/vanilla = market identity, argutara =
   Tyler) in `setup_wiring_c()`. Craft subscribes to the
   market's signed public price feed (kind 30078, `d=price-book`) on
   relay.argutus.party, verifies the signature, and prices its market
   from the same book as the Minecraft servers. Minecraft item keys
   map to Craft items (spruce/oak log → pine log, etc.). Consuming the
   feed sends nothing back.
2. **Trend reporting.** Craft reports its trade volumes to the hub as
   NIP-17 gift-wrapped DMs, bounded influence (5%/window cap), exactly
   like a Minecraft market instance joining the federation. Craft
   trades then move Minecraft prices and vice versa.
3. **Shared wallet.** One balance per npub across all three worlds.
   Money moves between worlds by the existing exactly-once mail/transfer
   mechanism (expiry refunds), never by copying balances. The Rust
   server holds Craft-side wallet state per npub; settlement events are
   hash-chained receipts (kind 30078 to owner relays only), rebuildable
   like the Minecraft market books.
4. **Faction treasury + tax.** Craft market purchases in claimed
   territory pay the same territory tax into the same faction treasury
   the Minecraft servers use. Companies hire across worlds; contracts
   settle from the one treasury.

## Faction link, in stages

1. **Roster/government read.** Craft reads the unitary faction record
   (published as signed events by the faction system): a player logging
   into Craft sees their Minecraft faction, rank, and government.
2. **Claims in Craft.** Faction claims/towns exist physically in the
   Craft world, owned by the same faction record. Village allegiance
   (DESIGN.md) plugs into this.
3. **Diplomacy/war.** Wars and alliances are the faction's everywhere;
   invasion rules per the unitary design (fought in the defender's
   world, inventories never cross, no offline raiding).

## What needs Minecraft-side work

Stages 2–4 and faction stages need matching changes in ArgutusMarket /
ArgutusFactions plugins and a deploy in a verified empty-server window
(deploy law). Craft-side stage 1 needs nothing from Minecraft — it
consumes the public feed that already exists. Nothing in this link
weakens the relay whitelist or publishes balances.
