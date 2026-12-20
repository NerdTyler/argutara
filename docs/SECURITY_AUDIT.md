# Argutara Security Audit

Date: 2026-12-20. Scope: Nostr auth and `nsec` handling, kind-30078
federation signing/verification, multiplayer/server authority and
anti-cheat, mod/data-pack sandboxing, secrets in the tree, updater
integrity, and letters/mail privacy. Method: static, read-only code
review; no code was executed and nothing was fixed. Line numbers are
as of the audit. Tyler's ruling that `nsec` paste login is allowed
(local signing only) is taken as given and audited against, not
relitigated.

Severity key: CRITICAL = unauthenticated or relay-supplied input can
damage a host/world/files today. HIGH = identity, economy, or update
compromise under plausible conditions, or a latent hole one wiring
step from live. MED = abuse/DoS/privacy with narrower conditions.
LOW = hardening and hygiene.

## Ranked summary

| # | Sev | Finding |
|---|-----|---------|
| 1 | CRITICAL | Godot host accepts server→client message types from any connected peer, unauthenticated: world edits, world-state replacement, mob attacks on the host player |
| 2 | CRITICAL | Relay-fetched schematic/world `id` is used unsanitized in file paths; schematic auto-saves on fetch (path traversal, trust-file overwrite) |
| 3 | HIGH | All 46 Gemini `import_*_event` federation functions trust unsigned envelopes; even the verified path has no author allowlist, so any key can overwrite claims/shops/stalls with a huge `seq` |
| 4 | HIGH | Auth challenge is auto-signed for any server with a constant relay tag over plaintext `ws://` — challenge-relay impersonation |
| 5 | HIGH | Remembered/generated private key stored as plaintext hex in `user://identity.txt`; no keychain, encryption, or permissions; session-only flag can be reset by re-applying identity |
| 6 | HIGH | Letters mail: plaintext body/enclosures in a kind-30078 envelope, unsigned import mints escrow coins/items |
| 7 | HIGH | Server authority is partial: client-owned inventory/health/economy; edits need no inventory/tool/cooldown (Godot); movement cap is per-message, not per-second |
| 8 | HIGH | Updater: unsigned manifest, SHA-256 optional, no re-verification at apply time, ZIP entries extracted without path sanitization |
| 9 | HIGH | Relay mod install can overwrite an existing mod of the same id from any author; a stale local `main.lua` then activates under the attacker's manifest |
| 10 | HIGH | No connection/message/rate limits on the Godot host; malformed messages can crash peers; expensive Schnorr verify is unauthenticated CPU |
| 11 | MED | Price-book and profile-name relay data: signature proves *some* key, not the expected author (profile is not verified at all) |
| 12 | MED | Lua sandbox: cyclic-table recursion crash, `string.format` width and `table.concat`/`table.insert` bypass size caps; mods auto-enable and see all chat |
| 13 | MED | Texture/data/server-media imports: ZIP/PNG decompression bombs; server-media manifest hash excludes URLs (SSRF/tracking swap under trusted consent) |
| 14 | MED | Java mod converter: comment/TOML injection from jar-controlled names into generated `main.lua`/`mod.toml`; server-import ZIP has no size caps |
| 15 | MED | Private world/schematic encryption is AES-256-CBC with no MAC, key derived directly from the private key hex |
| 16 | MED | Agent API HTTP control surface on localhost has no auth token or CSRF/rebinding defense |
| 17 | LOW | Secrets scan clean in tracked tree (details below); in-game reference strings remain (details below) |

## CRITICAL

### 1. Godot host message-direction confusion (unauthenticated world damage)

`handle_message()` is one shared dispatcher for client and host
(`godot/scripts/main.gd:11187`), and `poll_sockets()` feeds every
connected peer's messages into it (`main.gd:11394` area) whether or
not that peer has authenticated. Several branches are server→client
types with no mode or auth check:

- `"edit"` (`main.gd:11201`) → `client_apply_edit()` writes the block
  into the host's world.
- `"world_state"` (`main.gd:11199`) → `client_world_state()` clears
  and replaces the host's edit set.
- `"mob_state"` (`main.gd:11258`), `"corruption_state"`
  (`main.gd:11254`), `"chunk_data"` (`main.gd:11292`) mutate host
  simulation state.
- `"mob_attack"` (`main.gd:11284`) damages the host player by an
  attacker-chosen amount.
- `"chisel"` (`main.gd:11204`) applies chisel edits with no auth,
  reach, or claim check (unlike `server_request_edit`,
  `main.gd:11789`, which does check all three).
- `"voice"` (`main.gd:11265`) is rebroadcast to authenticated peers
  and played on the host even from an unauthenticated sender;
  `"media_manifest"` (`main.gd:11275`) pops a consent dialog (or
  auto-downloads if trusted) on the host; `"auth_result"`,
  `"identity"`, `"peer_left"` (`main.gd:11193-11286`) let a peer
  spoof identities and kick avatars locally.

Anyone who can open a WebSocket to a hosting player (LAN, tunnel,
port-forward) can grief the world and hurt the host without a Nostr
account. The Rust server does this correctly: unauthenticated peers
may only send `auth_response`/`hello`
(`rust/crates/argutus-server/src/main.rs`, `handle_client`), and
binary edit/chunk frames check `authed` in `handle_binary`.

Fix: split the dispatcher by role. On host/server, accept only
client→server types (`auth_response`, `edit_request`,
`player_state`, `attack_mob`, `interact_*`, `cast`, `chat`,
`chunk_request`, `voice`, `entity_resync`) and require
`peer_identities.has(sender)` for everything except
`auth_response`/`hello`. On client, accept only server→client types
and only from the server socket. Add a regression test that an
unauthenticated peer sending `edit`/`world_state`/`mob_attack`
changes nothing.

### 2. Relay-supplied ids reach file paths unsanitized

- Schematics: `Schematics.save_file()` builds
  `user://schematics/<id>.json` from `schem["id"]` with no
  sanitization (`godot/scripts/schematics.gd:211-213`), and
  `validate()` never checks `id`/`name`. A relay fetch auto-saves
  whatever arrives (`sys_relay_event_route`, `main.gd:17440-17556`)
  after only a signature check — the event author is not compared
  to the npub the user asked for, and the `d` tag id is not compared
  to the content id. An id containing `../` segments writes
  attacker JSON outside `user://schematics/`, e.g. over
  `user://worlds/index.json`, `user://servers.json`,
  `user://mods/mods_state.json`, or the server-media trust file
  (poisoning future media consent).
- Worlds: `apply_relay_world()` (`main.gd:9929`) verifies the
  signature (`WorldSync.parse_event`, `world_sync.gd:86-88`) but not
  that the author is the requested owner, nor the `d` tag, nor the
  kind. It then adopts `content["id"]` as `current_world["id"]`,
  which `save_path()` interpolates into
  `user://worlds/<id>/save.txt` (`main.gd:9530-9537`); world deletion
  recursively removes `user://worlds/<id>` (`main.gd:9728`). A
  hostile or compromised relay can substitute another author's
  signed world and steer later saves/deletes outside the worlds dir.

Fix: validate every externally supplied id against a strict slug
(`[a-z0-9][a-z0-9_-]{0,63}`) at parse time (schematic, world, mod,
server, letter, claim), reject path separators everywhere an id
becomes a path, and bind relay events to the requested author +
expected `d` tag + kind before applying or saving. Never auto-save
a fetched schematic without showing author/id, or save under a
locally generated name.

## HIGH

### 3. Federation imports trust unsigned envelopes; verified path has no author policy

- `federation_sync.gd` exports envelopes with `"sig": ""` by default
  (`federation_sync.gd:146-187`) and `import_event()`
  (`federation_sync.gd:242`) checks kind/id/tags/payload and LWW
  ordering only — no signature, no author. `main.gd` wraps it
  correctly in `fed_import_verified()` (`main.gd:11507-11510`,
  `Nostr.verify_event` first) and signs on export when a local key
  exists (`fed_export_signed`, `main.gd:11491-11505`; unsigned and
  labeled when it does not). But `fed_import_verified` has no live
  caller today, and verification alone is not authorization: any
  freshly generated key can sign a claims/shops/stalls event with a
  huge `seq`/`ts` and permanently win LWW (the dedup cursor is
  bounded at 8192 with FIFO eviction, so old events also replay
  after eviction). The `actor-npub`/`node` tags are self-asserted
  and never compared to `event.pubkey`.
- The same pattern repeats in all 46 Gemini module
  `import_*_event` functions (46 files; e.g.
  `races_classes.gd:978` character import,
  `artifacts_relics.gd:705` relic import, `worldedit_tools.gd:715`
  edit import, `mod_browser_curation.gd:521`,
  `server_browser.gd:862`, `market_order_book.gd:717`,
  `letters_mail.gd:917`). None calls `verify_event`; the only
  `verify_event` callers in the tree are `main.gd` (auth, market,
  federation wrapper, world), `relay_mods.gd:109`,
  `schematics.gd:302`, `server_media.gd:707`, `world_sync.gd:87`.
  Today the Gemini imports are exercised only by their own
  selftests, so this is latent — but the moment any is wired to a
  relay subscription or peer message as-is, unsigned forged state
  (characters, relics, edits, listings, prices) applies. Several
  also accept `content` as an already-decoded Dictionary, which a
  real signed Nostr event never has, so they cannot be fed verified
  events without changes.

Fix: one shared gate — `verify_event` + kind + `d`/`t` tags +
author allowlist (node keys for federation domains; the actor's own
key for per-player domains) + `actor-npub`/`node` must match
`event.pubkey` + `created_at` freshness + sane `seq` bounds
(reject far-future `seq`/`ts` instead of letting it win forever).
Route every `import_*_event` through it or rename them to make the
unverified contract explicit, and add a selftest that a forged
unsigned envelope is rejected for each domain. Do not publish
unsigned exports to a relay; label them local-only.

### 4. Auth challenge can be relayed; transport is plaintext

Login itself is sound in shape: kind-22242, 128-bit random
challenge, 300 s window, signature + event-id verified
(`main.gd:10785-10799`; Rust mirror
`rust/crates/argutus-server/src/nostr.rs:41-79`, k256 BIP340). But:

- The client auto-signs any challenge from any server it connects
  to (`client_auth_challenge`, `main.gd:10801-10808`) with a
  constant `["relay", "argutus-voxel"]` tag. A malicious server can
  obtain a challenge from a target server, present it to a victim
  who joins the malicious server, and replay the signed response to
  the target within the window — full impersonation of the victim's
  npub on that server. The external-signer template has the same
  constant tag (`main.gd:10913-10914`), so the signer cannot warn
  the user which server they are logging into.
- Game traffic is `ws://` (`start_client`, `main.gd:11119-11132`;
  Rust server binds `0.0.0.0` with no TLS,
  `rust/crates/argutus-server/src/ws.rs:1-6` header admits this).
  On a shared network, chat, voice, positions, and npubs are
  readable and messages are injectable by a MITM after auth (the
  session itself is unauthenticated per-message).

Fix: bind the challenge to the server identity — include the
server's npub (servers should have a keypair and sign the
challenge) or at minimum the exact host:port the user typed, in the
signed tags, and verify it server-side; show the destination in the
signer template. Offer `wss://` (TLS or tunnel) for non-LAN hosting
and warn on plaintext join. Also reject duplicate concurrent
sessions for one npub (or explicitly allow and label them), and
treat the claimed display name as untrusted (it is self-asserted,
40 chars, `main.gd:10822`; newline/control characters are not
stripped, enabling chat-log spoofing).

### 5. Private key storage is plaintext

Per Tyler's ruling, paste login is implemented as local signing:
the field is masked (`main.gd:13417-13419`), cleared immediately
(`main.gd:10658-10660`), the remember checkbox defaults off
(`main.gd:13427-13428`), and no code path transmits the private key
or `nsec` (searched all `identity_privkey`/`privkey_hex` uses:
signing, world/schematic encryption, and local storage only). That
part is correct.

Storage is the weak point: `save_identity()` writes npub, private
key hex, and name as three plaintext lines in
`user://identity.txt` (`main.gd:10613-10619`). A generated local
identity is always remembered (`generate_local_identity`,
`main.gd:10648-10654`, `apply_identity` default `remember=true`,
`main.gd:10630`). There is no OS keychain, no passphrase encryption,
and no file-permission tightening; on web, `user://` is browser
storage readable by any script on the origin. Anyone with the file
(device backup, sync folder, another local app, a future
path-traversal bug like #2) owns the full Nostr identity, not just
a game account. Two smaller defects compound it:
`apply_identity()` never checks the private key actually derives
the npub (a mismatched/corrupted `identity.txt` makes the client
display one identity while signing as another), and re-applying
identity from `build_menu()` (`main.gd:13358`) resets
`identity_remember` to the default `true`, after which
`poll_relay()`'s `save_identity()` (`main.gd:10772`) can persist a
key the user chose session-only.

Fix: store the key in the OS keychain/credential store where
available; otherwise encrypt at rest with a user passphrase
(NIP-49-style) and set `0600`-equivalent permissions. Verify
key↔npub match in `apply_identity` and refuse mismatches. Make
`remember` an explicit parameter with no default-true path, and
never let profile-name saving rewrite the key line. Warn plainly
in the generate-identity flow that the stored key is the account.

### 6. Letters mail is plaintext and its escrow can be minted

`letters_mail.gd` builds kind-30078 envelopes whose `content` is
the full letter JSON — subject, body, enclosed coins/items —
unencrypted (`_build_envelope`, `letters_mail.gd:197-228`;
`export_mail_event`, `letters_mail.gd:903`). The header calls this
"NIP-17-ready", but as built it is a public app-data event: if it
is ever published to a relay as-is, anyone can read the mail and
see who was paid what. `import_mail_event`
(`letters_mail.gd:917`) verifies no signature and trusts
sender/recipient/actor tags; it creates escrow directly from the
imported `enclosed_coins`/`enclosed_items`, which
`claim_enclosures` (`letters_mail.gd:479`) then pays out — forged
mail mints currency and items. Letters also persist in plaintext
inside the world save (`main.gd:12140`, `12631-12634`), so sharing
a save shares the mailbox. Today `main.gd` does not wire mail to a
relay, which limits exposure to the save file and the latent import.

Fix: do not publish mail as kind 30078. Use NIP-17 gift-wrapped
DMs (or at minimum NIP-44 encryption to the recipient) with sender
signature verification and debit-before-escrow accounting on the
sending node; imported escrow must reference a verified debit, not
create value. Until then, label the module local-only and keep
bodies out of any synced/exported save.

### 7. Server authority gaps (anti-cheat)

What is enforced is real: authenticated edit requests check block
range, height, reach, and claim protection (`main.gd:11789-11812`;
Rust `validate_edit` + 30 edits/s rate limit + village protection
in `apply_edit_request`); attack damage is clamped and reach-checked
(`main.gd:5147-5158`, Rust `handle_attack_mob`); broadcasts go only
to authenticated peers. What is not:

- Inventory, health, hunger, XP, crafting, and economy are
  client-owned (the agent API header says so explicitly,
  `agent/argutara_agent.py:12-15`). A modified client duplicates
  items, ignores damage, and mints coins locally; federation/shop
  state then trusts those balances.
- Edits require no inventory, tool, break time, or (Godot host)
  cooldown/rate limit, and any block id in range is placeable —
  including bedrock and ore blocks. `save_world()` runs per
  authoritative edit on the Godot host (`main.gd:11765-11787`), so
  edit spam is also disk/CPU DoS. The Rust server rate-limits edits
  but rewrites the whole save per edit through a shared `.tmp` path
  (concurrent saves race) and has no claim-protection parity beyond
  village break protection.
- Movement: Godot clamps each `player_state` message to 6 m
  (`main.gd:11838-11858`) and Rust rejects >40 m per message
  (`handle_player_state`), but neither limits messages per second
  or checks elapsed time, and the first reported position is
  accepted anywhere — speed/teleport hacks are a matter of send
  rate. Positions are not checked finite/in-bounds.
- `cast`, `interact_mob`, `interact_machine` accept
  attacker-chosen focus/item with no inventory, mana, cooldown, or
  (Godot `cast`) distance check (`main.gd:11234-11253`); Rust
  machine fueling and mob elixirs are free (`handle_interact_*`).

Fix: decide the trust model explicitly. For public servers, move
inventory/health/economy server-side (or sign/checkpoint them),
require block possession + tool + break-time + per-peer edit rate
on both servers, validate movement by distance-per-second with a
spawn anchor and finite checks, and debounce/coalesce saves with
per-writer temp files. Until then, document that allowlisted/
trusted-player hosting is the supported model.

### 8. Updater integrity rests on TLS to one origin

Good: opt-in by default (`updater.gd:45`), version must be newer
to download and to apply (`updater.gd:373`, no downgrade-apply),
size and SHA-256 are checked when present
(`updater.gd:254-275`), publish script generates real hashes
(`scripts/publish.sh` manifest step), macOS swap verifies and
rolls back (`updater.gd` swap script). Gaps:

- The manifest is unsigned and build URLs inside it can point
  anywhere; SHA-256 is optional — if `sha256` is absent or empty,
  verification is skipped entirely (`updater.gd:271-272`), same for
  `size`. A compromised or spoofed manifest (or a downgraded
  redirect) therefore delivers arbitrary code to auto-update users.
- `update_url=` in `user://settings.txt` overrides the manifest
  URL with no scheme/host restriction (`updater.gd:84-90`), so any
  local write to settings (see #2) becomes code execution at next
  check.
- The staged ZIP is not re-hashed at apply time
  (`apply_pending_update`, `updater.gd:362`): `pending.txt` names
  an arbitrary zip path and version, and whatever is there at
  restart is extracted and swapped in. Local tampering between
  download and restart is undetected.
- ZIP entries are extracted as `extract_dir + "/" + entry` with no
  traversal check (`updater.gd:389-396`) — a crafted update ZIP
  writes outside the staging dir before the swap script even runs.
  The manifest `version` string is likewise interpolated into the
  staged filename unsanitized. Swap scripts interpolate install
  paths inside double quotes without escaping embedded quotes.

Fix: sign the manifest (e.g. with a pinned Nostr key verified by
the existing `verify_event`, or minisign-style) and require
`sha256`+`size`; restrict build URLs to https on the expected
host; ignore or https-pin `update_url`; record the expected hash
in `pending.txt` and re-verify before extraction; reject ZIP
entries and version strings containing `..`, absolute paths, or
separators; shell-quote paths in swap scripts.

### 9. Relay mod install: author spoofing and stale-code activation

Listings are signature-verified and data-only (`.toml/.json/.txt/
.md`, size caps, per-file SHA-256, traversal-proof paths —
`relay_mods.gd:108-200`), which is the right boundary. But install
trusts the listing `id` alone: `author_npub` in content is never
checked against the event pubkey (display spoofing,
`relay_mods.gd:125-126` stores `_author_pubkey` but UI shows the
content field), the `d` tag id is not checked against the listing
id, there is no downgrade or author-change warning, duplicate file
paths in one listing silently last-win, and install overwrites
files in `user://mods/<id>/` without clearing the directory. If a
user already has a local Lua mod with that id, an attacker's
data-only listing (new `mod.toml` with `entry = "main.lua"`)
reactivates the pre-existing local `main.lua` under attacker
control of manifest/dependencies — and mods are enabled by default
on next load (`lua_mods.gd` `is_mod_enabled` defaults true;
`main.gd:1002` loads user mods at startup).

Fix: bind listing id + author to the signed event, show author
npub and version delta at install, refuse silent author change or
downgrade for an installed id, reject duplicate paths, and install
into a clean directory (or refuse if non-listing files such as
`.lua` already exist there). Default newly installed mods to
disabled until the user enables them.

### 10. Availability: no limits, malformed-message crashes

Godot host: no max peers, no auth timeout (challenges never
expire), no per-peer message rate/size limits; JSON text frames
have no size cap (`protocol_v2.gd` caps binary at 4 MiB, but
`decode_any` parses unbounded JSON text). `handle_message`
indexes message fields directly (`message["x"]`, `pos_arr[2]`,
`entry[0]`, …), so malformed shapes throw and can kill the host
loop. Each `auth_response` triggers a pure-GDScript Schnorr verify
(`nostr_identity.gd`, admittedly not constant-time, lines 14-16) —
unauthenticated CPU amplification, as is relay event verification
on fetch. Chat from authenticated peers has no length cap on the
Godot host (Rust caps at 500 chars). `chunk_request` generates
arbitrary far-away chunks on demand (Godot and Rust; Rust caps
coordinates at ±1,000,000 but not request rate).
Rust server: thread-per-connection with no cap, no handshake/read
timeouts (slow-loris), unbounded outbound channel (slow reader =
memory growth), `edit_times`/`machine_fuel` maps grow forever,
handshake header line is read unbounded before the 16 KiB total
check (`ws.rs` handshake), unmasked client frames and RSV/control
violations are accepted.

Fix: cap peers, packet size (both frame kinds), message rate, and
auth attempts/timeout; validate message shapes before indexing;
rate-limit verify and chunk generation; bound queues and maps;
add socket timeouts; enforce RFC 6455 masking/control rules.

## MED

### 11. Relay data without author binding (market, profile)

`poll_market()` subscribes to kind-30078 `#d=price-book` with no
`authors` filter and accepts any validly signed book
(`main.gd:10713-10752`) — anyone who can publish to the relay can
spoof prices. `poll_relay()` accepts kind-0 profile content with
no signature, author, or kind check at all and persists the name
(`main.gd:10754-10783`); a relay operator (or anyone able to inject
an EVENT frame) renames the local user. Fix: pin expected author
pubkeys for price-book, verify profile events and match
`pubkey == identity_pubkey`, cap/sanitize display names.

### 12. Lua sandbox hardening

The sandbox design is strong: tree-walking interpreter, no
io/os/require/network, forbidden sentinels, quotas, call-depth and
source caps, per-mod VM, fault quarantine (`lua_mods.gd:1-130`,
host API in `main.gd:1002` is only `log`). Escapes found are
denial-of-service, not host access: a cyclic table passed to
`register_*` recurses forever in `_lua_to_gd`
(`lua_mods.gd:1573-1587`); `string.format` width
(`lua_mods.gd` `_string_format`) allocates unbounded output in one
instruction; `table.concat` has no output cap and `table.insert`
bypasses `MAX_TABLE_ENTRIES` (direct index assignment in the
builtin, unlike the checked assignment path at
`lua_mods.gd:2414-2415`). Sentinel tables (`__builtin`,
`__lua_fn`) can be forged by constructing the table literally —
impact is limited to capabilities the mod already has, but it
means the sentinel is not a security boundary. Policy issues:
mods auto-enable, `player_chat` hooks see all chat text, block
hooks can cancel other players' edits, and recipes can register
arbitrary output counts (economy duping by design of the API).
Fix: cycle/depth detection in conversion, output caps in
format/concat, cap checks in table builtins, unforgeable function
values, and a permissions prompt (chat access, edit cancellation)
at enable time.

### 13. Import bombs and server-media URL swap

Texture packs read only wanted PNG basenames from ZIPs without
extracting (`texture_packs.gd:273-318`) — good — but each entry is
decompressed unbounded and PNGs are decoded at full dimensions
before resize (zip/image bombs); folder packs recurse without
depth/symlink limits. Server media is otherwise exemplary
(consent, hash-bound trust, magic-byte sniffing, https-only,
content-addressed cache — `server_media.gd`), except
`manifest_hash()` excludes entry URLs (`server_media.gd:382-395`),
so under an already-trusted manifest the fetch URL can be swapped
to an internal/tracking endpoint (bytes still hash-verified, so
this is SSRF/tracking, not content injection), `server_id` in the
live `media_manifest` message is unauthenticated, and
`fetch_consented_media()` (`main.gd:11333`) downloads bodies into
RAM with no size cap and follows redirects without re-validating
the target. Fix: decompressed-size and dimension caps, include
URLs in the manifest hash, cap download size/time, re-validate
redirects, bind `server_id` to the authenticated server identity.

### 14. Converter/importer injection and bombs

`tools/mod_converter.py` never extracts jar entries and caps
entry/total sizes (Jar class) — good. But generated `main.lua`
interpolates jar-controlled names/sources/class names into `--`
comments unsanitized (`emit_lua`), so a newline in a mod name or
entry path injects arbitrary Lua into the converted stub (sandboxed,
but not what the user reviewed); `mod.toml` emission interpolates
`name`/`version` into quoted TOML without escaping, allowing
manifest injection (e.g. rewriting `entry`). `tools/server_import.py`
reads every `.class` entry with no size/count caps (zip bomb).
Fix: strip newlines/control chars from anything emitted into
comments, TOML-escape via a real serializer, cap server-import
entries like the converter does.

### 15. Private-content encryption

`world_sync.gd:40-70`: AES-256-CBC, random IV, key =
SHA-256(`"argutus-craft-world:" + privkey_hex`). No MAC/AEAD
(malleability; the outer event signature covers ciphertext only
when author binding is enforced, which #2 shows it is not), key
material is the raw private key hex (any future leak of derived
material or oracle is key-adjacent), zero padding with
`strip_edges()` on decrypt, and only the owner can ever decrypt
(no sharing). Fix: NIP-44 (or AES-GCM/ChaCha20-Poly1305 with a
HKDF-derived, domain-separated key), authenticate before decrypt,
and bind author/`d`/kind on parse.

### 16. Agent API local control surface

`agent/argutara_agent.py` serves `GET /observe` and
`POST /action` on `127.0.0.1` with no token, Origin, or Host
check — any local process, and potentially a website via
simple-request/DNS-rebinding tricks, can drive the bot as the
user's npub. Key file is written then `chmod 0600` (brief
world-readable window; parent dir not tightened), and its bech32
decode does not verify checksum/hrp before using the key. Fix:
per-run bearer token printed for the operator, Host/Origin
validation, `os.open` with `0600` from the start, checksum-checked
key parsing.

## LOW / hygiene

- `nostr_identity.gd` is correctness-first and not constant-time
  (stated at lines 14-16); fine for a game client, but do not reuse
  it where timing oracles matter. `verify_event` coerces types
  (`int()`, `str()` on tags/content) before recomputing the id, so
  non-canonical events can verify; require exact NIP-01 types.
  Generated keys are not range-checked before use (failure is
  handled, probability negligible).
- LAN discovery is unauthenticated UDP and auto-fills the join
  field from any broadcaster (`main.gd:11916-11940`); hosting
  broadcasts presence + LAN addresses. Acceptable for LAN, but do
  not auto-join from discovery.
- Chat has no length/newline sanitization on the Godot host;
  display names are self-asserted (see #4). Parental chat filter
  is a two-word replace, not a safety system.
- Rust challenge RNG is xorshift seeded per-connection from
  `/dev/urandom` (acceptable), with a time/pid fallback that should
  instead fail closed. `short_npub` slicing assumes ASCII (true
  for verified npubs).
- Crash/stability logs redact `nsec`-shaped strings
  (`stability_systems.gd` redaction) — good; ensure identity file
  contents and chat are never included in diagnostics bundles.
- Dependencies are few (serde_json, k256, sha2; godot-rust, opus).
  No `unsafe` in first-party Rust except the gdext
  `ExtensionLibrary` impl. Pin/audit updates as usual; the bundled
  libopus C code is the main native attack surface (voice packets
  are size/rate capped in `voice_audio.gd:38-43` — keep it that
  way, and note unauthenticated voice reaches the decoder via #1).

## Secrets scan (locations/types only, no values)

Scanned the tree excluding `.git`, `rust/target`, and `build/` for
`nsec1…` strings, private-key blocks, common token shapes
(GitHub/OpenAI/AWS/Slack), credential assignments, 64-hex key
assignments, tailnet (100.64/10) and RFC1918 addresses.

- No `nsec`, private key, API token, or credential assignment found
  in tracked source/docs. Test-only keys exist and are safe to
  publish as long as they are never used for real identities:
  a trivially-known private key in `relay_mods.gd` selftest,
  fixed test secrets in `rust/crates/argutus-server/src/nostr.rs`
  tests, and a hardcoded public npub in `main.gd` selftest
  (public key only; it does identify the owner's account in the
  public repo — confirm that is intended).
- One untracked, gitignored file contains a publish target with a
  tailnet address and username/path: `scripts/publish.local.env`
  (listed in `.gitignore`, mode 0600). It must stay out of public
  pushes; `scripts/publish.sh` correctly reads it from the
  environment instead of hardcoding. The only RFC1918 address in
  tracked code is a placeholder example in the join field
  (`main.gd:13486`).
- `agent/__pycache__/*.pyc` is tracked (bytecode in repo; add
  `__pycache__/` to `.gitignore` and untrack). Public hostnames
  (`argutus.party`, `relay.argutus.party`) appear throughout by
  design; no home IP or tailnet address was found in tracked files.

## In-game reference strings

No DokuCraft references anywhere in shipped scripts. Remaining
Minecraft/Mojang mentions in `godot/scripts/` are mostly comments
and clean-room study notes, plus these player-visible or
file-visible strings to remove if the no-references rule is strict:
controls help says "Controller (Minecraft layout)"
(`main.gd:8305`), credits say "No Mojang assets" (`main.gd:13232`),
splash "No creepers!" (`main.gd:13334`), a selectable
`creeper_face` banner pattern (`content_systems.gd:536`,
`content_visuals.gd:732`), legacy world export writes
`minecraft:` block ids (`legacy_format.gd:13-58`, interoperability
format), and texture-pack import looks under
`assets/minecraft/textures/block/` (`texture_packs.gd:298-318`,
import compatibility). The last two are functional interop, not
branding; the first four are visible in-game.

## What is already done well

- Local-only signing; masked, immediately cleared `nsec` field;
  remember-me defaults off; external-signer path exists.
- Auth challenge shape (kind, randomness, expiry, allowlist) and
  Rust server auth gating, edit rate limit, and validation.
- `fed_import_verified` verifies before applying; relay
  mods/schematics/server-media/world events verify signatures;
  server-media consent is hash-bound and content-addressed.
- Relay mod listings are data-only with hash/path/size checks;
  Lua sandbox has quotas and no ambient authority; converter never
  extracts jars and caps archive sizes.
- Updater is opt-in, refuses downgrade-apply, checks size/SHA when
  present, and the publish pipeline verifies artifacts and live
  hashes. `publish.local.env` discipline keeps the tailnet target
  out of the repo.

## Recommended fix order

1. Role-split `handle_message` + auth gate (#1) and id
   sanitization + relay author binding (#2) — both are live
   unauthenticated/relay-triggered damage.
2. Challenge-to-server binding and `wss` option (#4); key storage
   hardening (#5).
3. Federation verification gate + author policy before wiring any
   `import_*_event` or mail to a relay (#3, #6).
4. Updater manifest signing + apply-time re-verification +
   ZIP-entry sanitization (#8); mod-install author/clean-dir
   rules (#9).
5. Rate/size/shape limits everywhere (#10), then MED items in
   order (#11-#16) and hygiene.
