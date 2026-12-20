# Argutus Voxel — Architecture

Working title only. Original name/assets; Minecraft's mechanics are the reference,
Mojang's IP is not used.

## Rulings already made

- **Godot + Rust, long term** (Tyler, 2026-12-18). Open source end to end.
- **Modding-first:** the public mod API is a core system, not a later add-on.
  First-party Argutus systems are built on it as proof.
- **Both controls:** fully playable by controller and keyboard/mouse.
- **Dark fantasy** look, consistent with the Argutus servers.
- **No burned money:** every charge in the economy names its recipient;
  failed credits refund the payer. Enforced in the Rust core, not per-module.
- **Uniform tax by government type**, not leader discretion:
  fascist 10%; monarchy/junta/theocracy/feudal/technocracy/republic/collective 5%;
  oligarchy 1%; anarchist/warband 0%.

## Layer split

### Rust core (`rust/crates/argutus-core`, grows into a workspace)

Authoritative simulation, deterministic where it matters, fully testable headless:

- **Registries:** namespaced IDs (`argutus:stone`, `examplemod:ember_block`) for
  blocks, items, recipes, biomes, entities, jobs, spells. Mods register through
  the same path as core content. IDs are stable in saves; numeric IDs are a
  per-world palette, never persisted as identity.
- **World:** 16×16 columns of 16³ sections, palette-compressed block storage,
  deterministic seeded terrain generation, chunk streaming radius, save format
  versioned from day one.
- **Meshing data:** face-culled chunk meshes computed in Rust (greedy meshing
  later if profiling demands it), handed to Godot as arrays.
- **Entities/NPCs:** simulation-side actors (workers, guards, Director) with
  jobs, wages, and state machines ported from ArgutusNPCs rules.
- **Systems modules:** factions/claims/governments, companies/treasuries,
  market/economy, races, faith, justice, crown, tournaments, MMO classes,
  sorcery, artifacts, letters, schemes, blockades — ported rule-by-rule from
  the Java plugins, with their locked numbers and tests as the spec.
- **Dedicated server:** headless Rust binary sharing the core; server-authoritative,
  versioned protocol, chunk/entity streaming. Runs on the ThinkPad.
- **Persistence:** versioned world files + SQLite for metadata/economy ledgers.

### Godot client (`godot/`)

- Rendering, chunk mesh nodes, lighting/sky/day-night presentation.
- Input: controller and keyboard/mouse parity, remappable.
- UI: inventory, crafting, faction/company/market screens — controller-navigable
  by design (the chest-GUI lesson from the plugins).
- Audio, particles, animation. GDScript shell; hot paths call into Rust via gdext.

### Modding tiers

1. **Data packs** — TOML/JSON manifests + data files: blocks, items, recipes,
   loot, biomes, structures. No code, safe by construction, hot-reloadable in dev.
2. **Lua scripts** — sandboxed (no filesystem/network, instruction quotas),
   server-side authoritative hooks: events, custom behaviors, commands, GUIs.
   Lua because modders already know it (Luanti, WoW, Factorio).
3. **Rust modules** — first-party Argutus systems and trusted native extensions,
   compiled against the core API.

Every mod declares `api_version`, dependencies, and side (server/client/both).
Server syncs required data/assets to joining clients; mismatches fail loudly
with the mod named, never silently.

## Slice roadmap

Each slice lands verified (tests + a thing Tyler can run) before the next starts.

- **Slice 0 — Foundation (this scaffold).** Repo layout, registries, chunk
  storage, mod manifest validation, tax table, Godot shell launches.
- **Slice 1 — Voxel proof. DONE 2026-12-18.** Seeded terrain, chunk streaming,
  face-culled meshing, first-person controller+KBM movement with voxel
  collision, break/place blocks, hotbar, save/load world. Terrain algorithm
  lives in the Rust core as spec; the client mirrors it bit-for-bit until
  the gdext bridge replaces the mirror.
- **Multiplayer routes pulled forward into Slice 1 (Tyler's order,
  2026-12-18):** LAN host, join by address, LAN discovery, and a
  self-hosted dedicated server mode are live now over WebSocket, with
  server-validated edits and edit sync on join. The Rust dedicated server
  binary replaces the Godot server mode in Slice 3 — DONE 2026-12-18 (Rust server + JSON protocol + gdext bridge). Slice 3; protocol and save
  format carry over.
- **Slice 2 — Survival basics. DONE 2026-12-18.** Inventory, crafting,
  tools, break times, drops, health/hunger, day/night, boars + husks.
  Plus Tyler's same-day orders: texture pack system (built-in DokuCraft
  Dark style, user packs, Minecraft pack import) and **Nostr accounts
  as the login method** (signed kind-22242 challenge, local generated
  identity or linked npub + external signer, never an nsec; optional
  server allowlist).
- **Slice 3 — DONE 2026-12-18 (Rust server + JSON protocol + gdext bridge). Slice 3 — Rust server + gdext bridge.** Headless Rust dedicated server
  on the ThinkPad, authoritative inventory, client calls core directly.
- **Slice 4 — Mod API proof.** Example mod adds block+item+recipe+Lua hook
  through public API only; data-pack hot reload; client asset sync.
- **Slice 5 — Argutus systems I.** Factions/claims/governments/tax, market
  economy with no-burned-money ledger.
- **Slice 6 — Argutus systems II.** Companies, NPC employees/Director, races.
- **Slice 7+ —** Faith, justice, crown, tournaments, MMO classes, sorcery,
  artifacts, letters, schemes, blockades; structures, dimensions, weather,
  redstone-equivalent, mod browser. Ordered by Tyler's priorities, not by
  Minecraft's feature list.

## Known risks, stated plainly

- Godot large-world performance: mitigated by Rust meshing, chunk LOD, and
  profiling gates at Slice 1/3. If a hard ceiling shows up, the Rust core
  survives a client rewrite — that's why the sim lives in Rust.
- Full Minecraft parity is a multi-year target. The roadmap chases a playable
  Argutus world first, parity where it earns its keep.
- Mod API stability: versioned from Slice 4; breaking changes bump major and
  ship a migration note, or mods die and the whole point is lost.
