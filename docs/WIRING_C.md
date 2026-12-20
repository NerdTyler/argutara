# Wiring Lane C1 — federation relay pub/sub + security HIGH fixes

Base: v0.23.43. Owned files: `godot/scripts/wiring_c_federation.gd`
(new), this doc. Audit refs: `docs/SECURITY_AUDIT.md`
(2026-12-20); federation doctrine: `docs/FEDERATION.md`.

Status, stated plainly: **integrated into `main.gd` in v0.23.44**
(gate, transport start/poll/stop, importer registry, fed
import/export, price-book + profile gates, relay-mod verify +
install guard, save/load, selftest). **Node author keys and the
price-book author are pinned** (Tyler order 2026-12-20, in
`setup_wiring_c()`): hybrid/vanilla node author and price-book
author = the shared Argutus Market identity
(`npub1agmz06678880vrpjfaua7aphs9u6pg2dlcm4z2cd8eyk70cpu5cqlg2mnz`,
minted on hybrid, key copied to vanilla — one market identity
signing the price feed); argutara node author = Tyler
(`npub1jj3h8jyj4crlkpd9g2g9a0gkf6wqesceaqw3cma3m3smppjdtdesw8he6q`).
Verification alone is not authorization (audit HIGH #3) — these
pins are the authorization.

## What landed

One boundary module, `WiringCFederation`, that every
relay-supplied kind-30078 envelope must cross before any module
importer sees it, plus the relay transport itself.

### Transport (pub/sub)

- One `WebSocketPeer` to **`wss://relay.argutus.party`** only.
  `validate_relay_url()` refuses `ws://`, IP literals (including
  tailnet/LAN addresses), `localhost`, userinfo and query strings,
  and any non-canonical host unless `allow_custom_relay` is set
  explicitly. A home IP can therefore never be dialed, configured
  or leaked by this module. No private key is held, stored, logged
  or transmitted here; the host signs locally (existing
  `fed_export_signed`) and hands over signed events.
- `start()` / `poll()` (call every frame or on a timer; at most 32
  packets handled per call) / `stop()`. Reconnect with 2 s → 60 s
  exponential backoff. Subscription is one `REQ` with two filters:
  federation `d` tags (claims/shops/stalls + price-book + every
  registered importer's domain) scoped to allowlisted `authors`
  when pinned, `since` = now − max age, limit 200; plus mod
  listings (`#t=argutara-mod`, limit 50) when `subscribe_mods`.
  **Mail (`argutara-mail`) is never subscribed.**
- `publish(event)` re-verifies the signed event, refuses unsigned
  envelopes / plaintext mail / public balance fields / non-self
  authors (when `self_pubkey` pinned), queues bounded (64,
  deduped, 12/min), and surfaces relay `OK`/`NOTICE` via the
  `publish_result` signal. Note the relay write whitelist: a
  non-whitelisted key gets `OK false`, reported once, never
  retried in a loop.
- Inbound `EVENT` frames route by `d` tag: mod listings to
  `verify_relay_mod_event()` (never auto-install), everything else
  through the gate to the registered importer, or to the
  `event_accepted` signal / `on_event` callback when no registry
  is populated.

### The gate — HIGH #3 (unsigned importers, no author policy)

`authorize(event, policy)` order is cheap-to-expensive so forged
traffic never reaches Schnorr verify:

1. Exact shape: 64-hex id/pubkey, 128-hex sig (unsigned envelopes
   die here), kind, integral `created_at`, content is a **string**
   ≤ 512 KiB (decoded-dictionary content is unsigned by
   definition), ≤ 32 tags of ≤ 8 string parts.
2. Exactly one `d` tag, equal to the policy's `expected_d`;
   required `t` tag (`argutus-fed` for federation domains).
3. Freshness: not > 300 s in the future, not older than max age
   (30 d default; price book 2 d; policy may set 0 for bootstrap
   snapshots, where the high-water guard still applies).
4. **Author policy, before crypto:**
   - `node_allowlist` (default, state-bearing domains): `node` tag
     must be a known node and the author must be in
     `node_allowlist[node]` or `domain_allowlist[d]`. Empty
     allowlist → `allowlist_unconfigured`, fail closed.
   - `actor_self` (per-player domains): `actor-npub` tag must
     resolve to the event pubkey.
   - `price_book_authors`: author must be a pinned price-book key.
   There is deliberately **no "any signed key" policy**.
5. Verify rate limit (token buckets: 30/min global, 10/min per
   claimed author), then `Nostr.verify_event`.
6. Binding: `actor-npub` tag and inner `data.actor_npub` must
   resolve to the author; canonical inner `instance` must match
   the `node` tag. `seq` must be a non-negative integer; inner
   `ts` must not be in the future.
7. Dedup + replay high-water **after** verify (a forged copy
   cannot poison the cursor against the real event): duplicate id
   dropped; `created_at` older than the per-(author, d) high-water
   rejected as replay even after the 8192-id FIFO evicts; `seq`
   jumping more than 1,000,000 past the high-water rejected
   (a huge-`seq` event can no longer win LWW forever).
8. Accepted-per-author rate limit (60/min), then the cursor and
   high-water are recorded (exactly-once; `consume: false` peeks
   for price/profile/mod checks).

`import_verified(event, importer, policy)` is the only sanctioned
way to feed an envelope to a module importer: the importer runs
iff the gate passes and receives only the seven signed NIP-01
fields — unsigned sidecars (`payload`, `envelope_type`,
`_author_pubkey`, …) are stripped, so importers parse the signed
content string. `register_known_importers(instances)` registers
45 of the 46 Gemini `import_*_event` functions by module name
(d-tag + policy table in the module; per-player domains are
`actor_self`, everything else `node_allowlist` until Gord/Tyler
classifies otherwise). The 46th, letters mail, is excluded on
purpose (below). `route_event(event)` dispatches by `d` tag and
refuses mail outright.

### Letters — HIGH #6 (plaintext + escrow minting)

- `guard_publish()` refuses `d=argutara-mail` and any content
  carrying body + enclosures: mail never goes on the public relay
  as kind 30078. The transport never subscribes to it either.
- `import_letters_event(event, letters, {transport: "private"})`
  requires the host to state the envelope arrived privately
  (host-unwrapped NIP-17 gift wrap or local transfer); anything
  else is refused. Sender must equal the event author
  (`actor_self` + `data.sender_npub` binding), recipient required,
  enclosures capped (≤ 1,000,000 coins, ≤ 12 items, qty ≤ 999).
- **Debit-before-escrow:** enclosed coins/items import only
  against `record_verified_debit(letter_id, sender, coins, items)`
  recorded by the host after actually debiting the sender on the
  sending node, matching exactly (coins + canonical items hash),
  consumed exactly once on successful import. No debit → no
  escrow → forged mail mints nothing. Debits persist in
  `to_dict()` so escrow cannot strand across restarts.
- Still owed outside this lane (not module-feasible): NIP-17/NIP-44
  encryption itself, and keeping letter bodies out of exported
  world saves (`main.gd` save path). Until then mail stays
  local/private-transport only.

### Relay mods — HIGH #9 (author spoofing, stale code)

`verify_relay_mod_event(event, opts)` never installs; it returns a
bound listing for the host consent UI:

- Signature verified; `d` must equal `argutara-mod:<listing id>`
  with a safe slug id; `t=argutara-mod` required.
- Content `author_npub` must resolve to the event pubkey
  (`mod_author_spoof` otherwise); the returned listing's
  `author_npub` is overwritten with the npub derived from the
  verified pubkey, so UI can never display a claimed identity.
- Every file's decoded size + SHA-256 verified up front, duplicate
  paths rejected, `total_bytes` must match.
- Manifest `entry` pointing at a file the listing does not carry
  (the stale local `main.lua` activation) is refused.
- `opts.existing_files` (what is already in `user://mods/<id>/`):
  any non-listing file refuses install unless
  `install_into_clean_dir` is set — Gord's hook must clear the
  directory (or install fresh) and only then pass that flag.
- `opts.installed` {author, mod_version}: silent author change and
  downgrade are refused unless explicitly allowed after user
  consent. Newly installed mods should still default to disabled
  in the loader (host hook; `lua_mods.gd` defaults enabled).

### Rate/size limits — HIGH #10 (module-feasible part)

Packet cap 512 KiB before JSON parse, content cap, tag caps,
32 packets/poll, verify buckets (above), accepted-author bucket,
publish bucket + queue cap, subscription limits. Host-side peer
limits, auth timeouts and message-shape validation in `main.gd`
remain integrator work (see "Not in this lane").

### Price book + profile — MED #11

`authorize_price_book(event)` pins authors, `d=price-book`, 2-day
freshness, and requires a price-book-shaped inner payload.
`authorize_profile(event, expected_pubkey)` verifies kind-0,
requires author == the identity being named, and returns a
control-character-stripped, 40-char-capped display name.

## Exact hooks for Gord (`main.gd`, integrator)

Preload near the other module preloads (suffix avoids the
class_name shadow trap):

```gdscript
const WiringCFedMod := preload("res://scripts/wiring_c_federation.gd")
var wiring_c = WiringCFedMod.new()
```

Configure with the pinned node keys (established Argutus
identities — **do not invent or hardcode guesses**):

```gdscript
wiring_c.configure({
    "node_allowlist": {"hybrid": [FED_MARKET_NPUB],
        "vanilla": [FED_MARKET_NPUB],
        "argutara": [FED_TYLER_NPUB]},
    "price_book_authors": [FED_MARKET_NPUB],
    "self_pubkey": identity_pubkey})
wiring_c.register_known_importers({
    "races_classes": races_classes, # ... every live module instance
    "market_order_book": market_order_book})
wiring_c.on_status = func(s): add_chat("Federation: " + s)
wiring_c.start()
# in _process / net poll:
wiring_c.poll()
# on shutdown / menu:
wiring_c.stop()
```

Replace the federation paths:

- `fed_import_verified(event)` → route through the gate so the
  allowlist applies (today it verifies but authorizes any key):
  `wiring_c.import_verified(event, Callable(fed_sync, "import_event"), {"expected_d": "argutara-" + domain, "author_policy": WiringCFedMod.POLICY_NODE})`,
  then the existing payload-apply match. Or register fed_sync's
  three domains in the registry and let `route_event` do it.
- `fed_export_signed(domain)` output → `wiring_c.publish(ev)`
  (unsigned output when no local key is refused by the guard —
  label it local-only in UI instead of publishing).
- `poll_market()` → subscribe via wiring_c and apply
  `authorize_price_book` verdicts (or the registered
  `market_order_book` importer); delete the unauthenticated-author
  acceptance. `poll_relay()` profile → `authorize_profile(event,
  identity_pubkey)` before persisting any name.
- Relay mod install UI → `verify_relay_mod_event(event, {existing_files: <scan user://mods/<id>>, installed: <current meta>})`,
  show derived author npub + version delta, install into a clean
  directory, default the mod to disabled.
- Letters → never publish/subscribe; private import via
  `import_letters_event`, and call `record_verified_debit` at the
  point the sending node actually debits the sender.
- Save/load: `payload["wiring_c_federation"] = wiring_c.to_dict()`
  / `wiring_c.from_dict(...)` (dedup cursor, high-water, debits,
  stats; no keys).
- Selftest gate, next to `WiringA.selftest()`:
  `failures.append_array(WiringCFedMod.selftest())` — measured
  2026-12-20 headless (Godot 4.8, standalone runner loading the
  module): **0 failures in ~41 s**, Schnorr-heavy in pure
  GDScript. Budget for that in the publish gate, or run it as a
  separate lane gate.

## Not in this lane (honest cuts)

- HIGH #4 (auth-challenge server binding, `wss` game transport),
  #5 (key storage), #7 (server authority), #8 (updater signing),
  and the `main.gd` halves of #10 (peer/message limits) need
  `main.gd` / Rust / updater changes — integrator lanes, not
  module-feasible here. Nothing in this module weakens them.
- NIP-17 gift-wrap / NIP-44 encryption for mail and trend
  reporting (FEDERATION.md stage 2) are not implemented; the gate
  is ready to sit behind a host unwrapper.
- No live relay test was run from this lane (no pinned node keys
  to authorize against yet, and publish needs a whitelisted key).
  Transport logic is covered by filter/queue/guard selftests only;
  first live `REQ`/`EVENT` round-trip is a Gord integration check.
- Actor-self domains sync public per-player state (characters,
  progress) by design; anything private must not use those
  domains. Balances are refused at publish, but a domain payload
  that embeds balances under other key names would still need a
  doctrine review before its importer is registered.
