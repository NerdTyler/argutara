# Argutara

Argutara is a voxel sandbox I'm building with Godot and Rust. Dark
fantasy, infinite world, and a lot of systems most voxel games leave
to mods: factions, companies, markets, citizens with schedules,
diplomacy, courts, faith, crowns, tournaments, sorcery that corrupts
the land if you're careless with it.

It's alpha. It runs, it's playable, and plenty of it is still rough.
Things break, balance is guesswork in places, and some systems exist
as working code that isn't fully hooked into the game yet. I'd rather
say that up front than dress it up.

Play it in the browser or grab a download here:
**https://argutus.party/play** — Windows, Linux, macOS, Android.
Updates are opt-in and download in the background. The macOS build
isn't notarized, so first launch is right-click → Open.

![Title screen](docs/menu-title.png)

![Spawn](docs/qa/spawn.png)

## Downloads

Current builds live on the site, same files the in-game updater
uses:

- [Windows](https://argutus.party/play/downloads/Argutara-windows.zip)
- [Linux](https://argutus.party/play/downloads/Argutara-linux.zip)
- [macOS](https://argutus.party/play/downloads/Argutara.zip)
  (not notarized — first launch is right-click → Open)
- [Android](https://argutus.party/play/downloads/Argutara-android.apk)
  (sideload; allow installs from your browser if it asks)
- Or just [play in the browser](https://argutus.party/play/play/)

Checksums for the current version are in
[version.json](https://argutus.party/play/version.json).

## What's in it

- A seeded, infinite world: biomes, rivers, oceans, caves, ores,
  villages, dungeons. Fog and a render-distance slider instead of
  fake scenery in the distance.
- The usual survival loop — mine, craft, build, farm, fight, sleep —
  with tool tiers that matter, hunger, XP, enchanting, brewing. When
  you die your gear goes in a grave where you fell. It waits for you.
  It doesn't rot away on a timer.
- The Argutus systems. Claim land for your faction, run a company,
  stock a shop, hire citizens and pay them wages, tax people based on
  what kind of government you run. Money never just disappears in
  this game: every fee and tax names who receives it.
- Sorcery, and the Blight that spreads when people use it badly.
  Veil Stability drains underground and near rifts. You can chisel
  blocks down to 16³ sub-voxels.
- Multiplayer: LAN, a self-hosted dedicated server (Rust), and
  worlds synced over Nostr relays. Your account is a Nostr key —
  you sign a challenge to log in, there's no password to leak.
- Modding is the point, not an afterthought. Data packs if you don't
  code, sandboxed Lua if you do, Rust if you really do. The built-in
  systems above are modules on the same public API modders get.
  There's an in-game mod creator with hot reload, and a converter
  that looks at mods from other voxel games and tells you honestly
  what can be carried over and what can't.
- Controller and keyboard/mouse both work properly, not as an
  afterthought. Touch too. Drop is G, not Q.
- Party modes — spleef, parkour, tower defense, arenas — playable
  solo against NPCs.

![Inventory](docs/inventory-layout.png)

![A village](docs/qa/village.png)

## Building it yourself

You need Godot **4.8 stable** (the regular build, not .NET) with the
matching export templates, and Rust via [rustup](https://rustup.rs).
Other Godot versions aren't supported; the project targets 4.8 and
the export templates have to match the editor exactly.

The game runs without the native Rust bridge — there's a GDScript
fallback, and the web/Android builds always use it — but desktop
performance needs the bridge, and those libraries aren't in git.
Build them first:

```sh
cargo test --manifest-path rust/Cargo.toml
scripts/build_bridge.sh            # linux | windows | macos
scripts/build_bridge.sh --check

godot --path godot
godot --headless --path godot -- --selftest
```

Windows and macOS bridges are cross-built with cargo-zigbuild; see
the script if you need those. The dedicated server is
`cargo run --manifest-path rust/Cargo.toml -p argutus-server`.

`docs/MODULE_MAP.md` lists every module and whether it's actually
live in the game or still just state and tests. That distinction
matters here, so it's written down instead of implied.

## Where things live

- `godot/` — the game client
- `rust/` — core simulation, dedicated server, Godot bridge
- `agent/` — a bot client that plays through the same rules as a
  person; we use it for QA
- `docs/` — design notes, audits, and the honest list of what's
  missing (`docs/QUEUE.md`)
- `mods/` — example mods
- `tools/` — the mod converter

## Contributing

Patches welcome. Read `CONTRIBUTING.md` first — the short version is
MIT-licensed code only, everything else we study and write our own
version of, and please run the selftest before sending anything.
Releases go out through the maintainer so the version numbers and
the update feed stay sane.

## License

MIT. See `LICENSE`, and `THIRD_PARTY_LICENSES.md` for the bits that
came from elsewhere. The art and audio are original, public domain,
or synthesized. Other games were a reference for how things should
feel, never a source of code or assets.
