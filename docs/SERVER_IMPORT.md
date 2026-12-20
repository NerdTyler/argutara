# Importing a Minecraft server into Argutara

Tyler's ruling (2026-12-18): Minecraft servers — Paper and friends —
import into Argutus. This doc is the honest version of what that means,
stage by stage. The short version:

> **Your server's data and settings carry. Your plugins do not run.**
> Bukkit/Paper plugins are Java bytecode built for a JVM server.
> Argutara is Godot + Rust. There is no JVM here, and no amount of
> shim changes that. Arbitrary plugins will never run unmodified in
> Argutus — anyone who tells you otherwise is selling something. What
> exists instead: an importer that reports exactly what you have, a
> command-compatibility layer so muscle memory mostly works, and a
> Bukkit-API-shaped shim so plugin *logic* can be ported by translation
> instead of redesign where the API surface allows.

Tyler's own Argutus plugins (factions/governments/tax, companies/NPCs,
market, races, faith, justice, crown, tournaments, MMO, sorcery) are
already first-party Argutus modules on the public mod API. They do not
go through the importer or the shim at all — this pipeline is for the
rest of a Minecraft server: its world, its people, its settings, and
third-party plugins a server owner brings along.

## The three stages

### Stage 1 — Server importer (exists: `tools/server_import.py`)

Stdlib-only Python, read-only on the source folder:

```
python3 tools/server_import.py /path/to/minecraft-server [--out-dir out/]
python3 tools/server_import.py --commands   # command table only
```

Writes `server-import-report.json` + `server-import-report.md`:

- **`server.properties`** parsed, each key annotated with its Argutus
  mapping or an explicit "no equivalent" note. Secret values
  (`rcon.password`, management secrets) are redacted, never copied.
- **Whitelist / ops / bans** (`whitelist.json`, `ops.json`,
  `banned-players.json`, `banned-ips.json`) converted to the
  `argutus-allowlist-placeholder/v1` format: Minecraft name + UUID
  listed, `npub: null`, `link_status: "needs-npub-link"`. A Minecraft
  UUID cannot be turned into a Nostr key — each player links their own
  npub once, the owner fills it in, and the dedicated server starts
  with `--allowlist=npub1...,npub1...`. Until linked, an entry grants
  nothing. That is deliberate: inventing identities would be worse.
  IP bans are listed for the record only; Argutus identity is an npub,
  so IP enforcement belongs at the network layer.
- **Playerdata inventory**: `playerdata/*.dat`, `stats/*.json`,
  `advancements/*.json` counted and listed by filename. Player `.dat`
  files are NBT; the importer does **not** parse NBT and does not claim
  to. Inventories, positions, and XP do not carry yet.
- **World inventory**: per world folder (main level, nether, end, and
  any other folder with `region/` or `level.dat`): region/entities/poi
  `.mca` counts and sizes, `level.dat` presence, datapack list.
  **Inventoried, not converted.** Anvil block/entity conversion is its
  own future stage with a loss/conversion report (see DESIGN.md
  rulings: "Minecraft world export AND import (Anvil/NBT, loss/
  conversion reports, roundtrip)"). Same seed does not mean same
  terrain either — Argutus worldgen is a different generator.
- **Plugin inventory + porting report**: every `plugins/*.jar` gets
  its `plugin.yml`/`paper-plugin.yml` read (name, version, main class,
  api-version, dependencies, declared commands), then every `.class`
  file's constant pool is scanned for API references (`org/bukkit`,
  `io/papermc`, CraftBukkit/NMS, ProtocolLib, Vault, databases,
  reflection, …). Each referenced API is classified
  **supported-by-shim / partial / unsupported** against
  `godot/scripts/bukkit_shim.gd`, external red flags are named, and the
  plugin gets a verdict (below). Declared plugin commands are listed
  as stubs-to-be (stage 2).

The scan sees referenced class *names*, not behaviour. A
"portable-small" verdict sizes the API surface; it does not guarantee
the logic inside is trivial, and a plugin can hide work behind
reflection — which is itself flagged when seen.

### Stage 2 — Command compatibility

Common vanilla/Paper command names keep working or fail honestly.
Status key: **native** = works today; **partial** = works with reduced
syntax; **stub** = recognised, answers "not ported yet", does nothing;
**no-equiv** = no Argutus equivalent exists or is planned as-is.
Native/partial below reflect `run_command` in
`godot/scripts/main.gd` as of this writing; stubs land when the shim's
command registry is wired into `run_command` (its own slice — the shim
is standalone today). `tools/server_import.py --commands` prints this
same table; keep the two in sync.

| Command | Status | Note |
|---|---|---|
| `/help` | native | Lists Argutus commands. |
| `/tp` / `/teleport` | partial | `/tp x y z` only. No player-to-player, relative (`~`), or facing syntax yet. |
| `/give` | partial | `/give <numeric item id> [count]`. Minecraft item names / NBT components not accepted yet. |
| `/gamemode` | partial | survival\|creative (creative = fly toggle). adventure/spectator not distinct modes yet. |
| `/time` | partial | day\|night only. No `set <ticks>` / add / query yet. |
| `/weather` | partial | Acknowledged; full weather simulation is a pending slice. |
| `/say` | native | Broadcasts as `[Server] message`. |
| `/seed` | native | Prints the world seed. |
| `/home` | native | Argutus command (not vanilla): teleport to spawn/home point. |
| `/party` | native | Argutus command (not vanilla): start a party match. |
| `/list` | stub | Player list exists on Tab; `/list` command not wired yet. |
| `/tell` / `/msg` / `/w` | stub | Private messages not implemented yet. |
| `/me` | stub | Emote chat not implemented yet. |
| `/kick` | stub | Needs server-side player management wiring. |
| `/ban` / `/ban-ip` | stub | Importer carries ban lists; enforcement command not wired yet. |
| `/pardon` / `/pardon-ip` | stub | See `/ban`. |
| `/whitelist` | stub | Argutus uses an npub allowlist (`--allowlist=`); in-game editing not wired yet. |
| `/op` / `/deop` | stub | Argutus ops are npub-based placeholders from the importer; no in-game command yet. |
| `/spawnpoint` | stub | Per-player spawn not implemented yet. |
| `/setworldspawn` | stub | World spawn is fixed in this slice. |
| `/difficulty` | stub | No difficulty setting yet. |
| `/gamerule` | stub | No gamerule system yet; rules live in config. |
| `/kill` | stub | Not implemented yet. |
| `/clear` | stub | Inventory clear not implemented yet. |
| `/effect` | stub | Status effects exist in sorcery; `/effect` command not wired. |
| `/enchant` | stub | Enchanting exists; command form not wired. |
| `/xp` / `/experience` | stub | XP exists; command form not wired. |
| `/summon` | stub | Mob spawning exists internally; command form not wired. |
| `/setblock` / `/fill` / `/clone` | stub | Block editing exists internally; region commands not wired. WorldEdit-style `//` commands likewise stubbed per-plugin. |
| `/stop` | stub | Dedicated server shutdown command not wired yet. |
| `/save-all` / `/save-on` / `/save-off` | stub | Argutus saves on its own schedule; manual save command not wired. |
| `/tps` / `/mspt` | stub | No TPS reporting yet (Godot host tick differs from Bukkit's 20 TPS model). |
| `/plugins` / `/pl` | stub | Should list Argutus modules + imported-plugin stubs; not wired yet. |
| `/version` / `/ver` | stub | Not wired yet. |
| `/reload` | no-equiv | Bukkit `/reload` semantics (hot-reloading Java plugins) have no Argutus equivalent and are not planned. |
| `/data` / `/execute` / `/function` / `/schedule` (datapack) | no-equiv | Vanilla datapack command functions are not executed; datapacks are inventoried only. |
| `/advancement` / `/recipe` / `/loot` / `/attribute` / `/bossbar` / `/scoreboard` / `/team` / `/title` / `/playsound` (vanilla) | stub | Underlying systems partial or absent; command forms not wired. Scoreboard/team have no direct equivalent yet. |
| any custom plugin command | stub | Registered as a clear stub naming the source plugin until that plugin is ported to the shim. Never silently swallowed, never faked. |

The stub rule matters: `/warp` from an unported plugin answers
"`/warp` is from Minecraft plugin EssentialsX, not ported to Argutus
yet — stub, does nothing." It never pretends to work, and it never
looks like a typo'd unknown command.

### Stage 3 — Bukkit-shaped shim + porting (`godot/scripts/bukkit_shim.gd`)

Original GDScript on the mod API, shaped like the slice of Bukkit that
small plugins actually use:

- **Lifecycle**: subclass `BukkitShim`, override `on_enable()` /
  `on_disable()` (the `JavaPlugin` shape).
- **Events as signals** with cancellable event Dictionaries:
  `block_break`, `block_place`, `player_join`, `player_quit`,
  `player_chat` (message rewritable, cancellable), `player_death`,
  `player_respawn`. Handlers set `event["cancelled"] = true` to veto —
  the `Cancellable` pattern, translated. No handler priorities yet.
- **Scheduler**: `call_later(seconds, callable)`,
  `call_repeating(...)`, `cancel_task(id)`, plus tick-shaped
  `schedule_delayed(ticks, ...)` / `schedule_repeating(...)`
  (20 ticks = 1 second) for direct translation.
- **Config**: dot-path `get_config("a.b", default)` /
  `set_config("a.b", value)`, JSON-backed save/load. Bukkit YAML does
  not load as-is; keys translate once during the port.
- **Commands**: `register_command(name, callable, usage, description,
  permission)`; `register_stub(name, source_plugin)` for unported
  plugin commands; `dispatch_command(sender, text)` returns
  `{handled, ok, message}`. A real registration always beats a stub.
- **Players/senders** are plain Dictionaries
  `{id, name, npub, op, permissions, position}` — no rich Java object
  graph. `has_permission(sender, perm)` covers the common check.

**Wiring status, plainly:** the shim is standalone today. `main.gd`
does not instantiate it yet; wiring (host emits `emit_*` where blocks
break/place and players join/chat/die, `run_command` falls through to
`dispatch_command`) is its own slice. Ported logic can be exercised
against the class directly before then, but it does not affect the
live game until wired.

## Plugin porting verdicts

The importer assigns one per jar:

| Verdict | Meaning |
|---|---|
| `portable-small` | Every referenced Bukkit API has a shim analogue (or none are referenced). A focused GDScript rewrite against the shim should cover it. |
| `portable-with-work` | ≥60% of referenced APIs have analogues; the unsupported remainder needs redesign or new shim surface. |
| `major-rewrite` | Most of the plugin sits on Bukkit surface Argutus does not have, or it touches server internals/packets/reflection. The feature needs a redesign on Argutus systems, if it is possible at all. |
| `not-a-plugin` | No `plugin.yml`/`paper-plugin.yml`, or not a readable jar. Paper would not load it either. |

## What carries / needs porting / can't

**Carries (stage 1, today):** server settings with per-key notes;
whitelist/ops/bans as npub-link placeholders; a full inventory of
worlds, playerdata, datapacks, and plugins with per-plugin porting
verdicts and command-stub lists. Texture packs already import through
the texture-pack system (user-supplied, never redistributed).

**Needs porting (human/AI work, sized by the report):** every plugin's
logic, translated to the shim or rebuilt as an Argutus module; plugin
config/data files (formats are per-plugin — the report notes whether
the data folder exists); material/item-name mappings where a plugin
used `Material`/`ItemStack`; permission setups (strings carry,
attachment/defaults systems do not).

**Can't (no honest version exists):** running plugin jars unmodified;
NMS/CraftBukkit internals; packet interception (ProtocolLib);
BungeeCord/Velocity proxy messaging; datapack command functions;
`/reload` hot-reload semantics; Mojang/Microsoft account identity
(Argutus identity is Nostr keys — that one is a feature); Minecraft
terrain from a seed; player inventories/positions until NBT playerdata
parsing exists; world blocks until the Anvil conversion stage lands.

**Not yet, but planned:** Anvil/NBT world + playerdata conversion with
loss reports (DESIGN.md ruling); shim wiring into the host; more shim
event surface on demand (entity/block/player events beyond the current
set are classified unsupported until a real port needs them — the
importer report is how we find out which ones matter).
