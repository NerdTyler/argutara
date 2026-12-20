#!/usr/bin/env python3
"""Argutara -- Minecraft server importer / porting reporter.

MIT. Python standard library only.

What this does (stage 1 of the server-import plan, see
docs/SERVER_IMPORT.md):

  * Parses server.properties and maps known keys to Argutus equivalents.
  * Converts whitelist.json / ops.json / banned-players.json /
    banned-ips.json into an Argutus npub-allowlist *placeholder* format.
    Minecraft names/UUIDs are listed; the npub field is left null because
    a Minecraft UUID cannot be turned into a Nostr key -- each player has
    to link their npub once. Nothing is invented.
  * Inventories playerdata / stats / advancements by filename and count
    only. Player .dat files are NBT; this tool does NOT parse NBT and
    does not claim to.
  * Inventories worlds (region/entity/poi .mca counts and sizes,
    level.dat, datapacks). Anvil world conversion is a separate future
    stage; this tool reports what is there, it does not convert blocks.
  * Inventories plugins/*.jar: reads plugin.yml / paper-plugin.yml from
    the jar, scans every .class file's constant pool for API references
    (org/bukkit, io/papermc, CraftBukkit/NMS, packet libraries, ...),
    classifies each referenced API as supported-by-shim / partial /
    unsupported, and gives a per-plugin porting verdict.

What this does NOT do, ever: run Bukkit/Paper plugins. They are Java
bytecode for a JVM server; Argutara is Godot + Rust. Arbitrary
plugins cannot run unmodified here. The honest path is porting plugin
logic to the Bukkit-API-shaped shim in godot/scripts/bukkit_shim.gd,
and this report exists to size that work plugin by plugin.

Usage:
    python3 tools/server_import.py /path/to/minecraft-server
    python3 tools/server_import.py /path/to/minecraft-server --out-dir out/
    python3 tools/server_import.py --commands          # command table only
    python3 tools/server_import.py /path/to/server --commands

Outputs (into --out-dir, default: current directory; the source server
folder is only ever read, never written):
    server-import-report.json
    server-import-report.md
"""

from __future__ import annotations

import argparse
import datetime
import json
import re
import struct
import sys
import zipfile
from pathlib import Path

SCHEMA_VERSION = 1

# ---------------------------------------------------------------------------
# Command compatibility table (stage 2).
#
# Status meanings:
#   native     -- works in Argutara today (godot/scripts/main.gd
#                 run_command), possibly with reduced syntax (see note).
#   partial    -- name recognised / behaviour approximated; not parity.
#   stub       -- not implemented; should answer with a clear "not ported
#                 yet" message rather than "unknown command" once the
#                 shim command registry is wired into run_command.
#   no-equiv   -- no Argutus equivalent exists or is planned as-is.
#
# Keep in sync with docs/SERVER_IMPORT.md.
# ---------------------------------------------------------------------------
COMMAND_TABLE = [
    # command, status, note
    ("help", "native", "Lists Argutus commands."),
    ("tp / teleport", "partial", "Argutus: /tp x y z only. No player-to-player, relative (~), or facing syntax yet."),
    ("give", "partial", "Argutus: /give <numeric item id> [count]. Minecraft item names / NBT components not accepted yet."),
    ("gamemode", "partial", "survival|creative (creative = fly toggle). adventure/spectator not distinct modes yet."),
    ("time", "partial", "day|night only. No set <ticks> / add / query yet."),
    ("weather", "partial", "Acknowledged; full weather simulation is a pending slice."),
    ("say", "native", "Broadcasts as [Server] message."),
    ("seed", "native", "Prints the world seed."),
    ("home", "native", "Argutus command (not vanilla): teleport to spawn/home point."),
    ("party", "native", "Argutus command (not vanilla): start a party match."),
    ("list", "stub", "Player list exists on Tab; /list command not wired yet."),
    ("tell / msg / w", "stub", "Private messages not implemented yet."),
    ("me", "stub", "Emote chat not implemented yet."),
    ("kick", "stub", "Needs server-side player management wiring."),
    ("ban / ban-ip", "stub", "Importer carries ban lists; enforcement command not wired yet."),
    ("pardon / pardon-ip", "stub", "See ban."),
    ("whitelist", "stub", "Argutus uses an npub allowlist (--allowlist=); in-game editing not wired yet."),
    ("op / deop", "stub", "Argutus ops are npub-based placeholders from the importer; no in-game command yet."),
    ("spawnpoint", "stub", "Per-player spawn not implemented yet."),
    ("setworldspawn", "stub", "World spawn is fixed in this slice."),
    ("difficulty", "stub", "No difficulty setting yet."),
    ("gamerule", "stub", "No gamerule system yet; rules live in config."),
    ("kill", "stub", "Not implemented yet."),
    ("clear", "stub", "Inventory clear not implemented yet."),
    ("effect", "stub", "Status effects exist in sorcery; /effect command not wired."),
    ("enchant", "stub", "Enchanting exists; command form not wired."),
    ("xp / experience", "stub", "XP exists; command form not wired."),
    ("summon", "stub", "Mob spawning exists internally; command form not wired."),
    ("setblock / fill / clone", "stub", "Block editing exists internally; region commands not wired. WorldEdit-style // commands likewise stubbed per-plugin."),
    ("stop", "stub", "Dedicated server shutdown command not wired yet."),
    ("save-all / save-on / save-off", "stub", "Argutus saves on its own schedule; manual save command not wired."),
    ("tps / mspt", "stub", "No TPS reporting yet (Godot host tick differs from Bukkit's 20 TPS model)."),
    ("plugins / pl", "stub", "Should list Argutus modules + imported-plugin stubs; not wired yet."),
    ("version / ver", "stub", "Not wired yet."),
    ("reload", "no-equiv", "Bukkit /reload semantics (hot-reloading Java plugins) have no Argutus equivalent and are not planned."),
    ("data / execute / function / schedule (datapack)", "no-equiv", "Vanilla datapack command functions are not executed; datapacks are inventoried only."),
    ("advancement / recipe / loot / attribute / bossbar / scoreboard / team / title / playsound (vanilla)", "stub", "Underlying systems partial or absent; command forms not wired. Scoreboard/team have no direct equivalent yet."),
    ("<any custom plugin command>", "stub", "Registered as a clear stub naming the source plugin until that plugin is ported to the shim. Never silently swallowed, never faked."),
]

# ---------------------------------------------------------------------------
# Bukkit API classification (stage 3). Mirrors godot/scripts/bukkit_shim.gd.
#
# "supported" = the shim provides a direct GDScript analogue a porter can
#               translate to (signals / call_later / config / commands).
# "partial"   = an analogue exists but with a smaller surface (plain
#               dictionaries instead of rich Java objects, fewer methods).
# "unsupported" = no analogue; that part of the plugin needs a redesign
#               or a new Argutus system, not a translation.
#
# Matching is by longest prefix, on internal class names (org/bukkit/...).
# ---------------------------------------------------------------------------
API_CLASSIFICATION = [
    # --- supported by the shim -------------------------------------------
    ("org/bukkit/event/block/BlockBreakEvent", "supported", "shim signal block_break (cancellable event dict)"),
    ("org/bukkit/event/block/BlockPlaceEvent", "supported", "shim signal block_place (cancellable event dict)"),
    ("org/bukkit/event/player/PlayerJoinEvent", "supported", "shim signal player_join"),
    ("org/bukkit/event/player/PlayerQuitEvent", "supported", "shim signal player_quit"),
    ("org/bukkit/event/player/AsyncPlayerChatEvent", "supported", "shim signal player_chat (Argutus chat is not async-threaded; handler runs on host)"),
    ("org/bukkit/event/player/PlayerChatEvent", "supported", "shim signal player_chat"),
    ("org/bukkit/event/entity/PlayerDeathEvent", "supported", "shim signal player_death"),
    ("org/bukkit/event/player/PlayerRespawnEvent", "supported", "shim signal player_respawn"),
    ("org/bukkit/command/CommandExecutor", "supported", "shim register_command(name, callable)"),
    ("org/bukkit/command/CommandSender", "supported", "sender is a Dictionary {id, name, npub, op, permissions}; reply via return value / message field"),
    ("org/bukkit/command/Command", "supported", "shim command registry entry"),
    ("org/bukkit/plugin/java/JavaPlugin", "supported", "lifecycle analogue: on_enable()/on_disable() on a BukkitShim subclass"),
    ("org/bukkit/scheduler/BukkitScheduler", "supported", "shim call_later(seconds, callable) / schedule_delayed(ticks, callable) / call_repeating"),
    ("org/bukkit/scheduler/BukkitRunnable", "supported", "a Callable passed to call_later/call_repeating"),
    ("org/bukkit/scheduler/BukkitTask", "supported", "task id returned by call_later/call_repeating; cancel_task(id)"),
    ("org/bukkit/configuration/file/FileConfiguration", "supported", "shim config get_config(dot.path, default) / set_config(dot.path, value), JSON-backed"),
    ("org/bukkit/configuration/ConfigurationSection", "supported", "nested Dictionary under a dot path"),
    # --- partial ----------------------------------------------------------
    ("org/bukkit/event/Listener", "partial", "connect to shim signals instead of @EventHandler methods"),
    ("org/bukkit/event/EventHandler", "partial", "signal connect; no priority/ignoreCancelled semantics yet"),
    ("org/bukkit/event/EventPriority", "partial", "no handler-priority ordering in the shim yet"),
    ("org/bukkit/event/Cancellable", "partial", "event Dictionary key 'cancelled'"),
    ("org/bukkit/entity/Player", "partial", "player Dictionary {id, name, npub, op, permissions, position}; no rich method surface"),
    ("org/bukkit/entity/Entity", "partial", "entity Dictionary; limited fields"),
    ("org/bukkit/World", "partial", "world identified by name/seed in Argutus; block get/set goes through host, not a World object"),
    ("org/bukkit/Location", "partial", "Vector3 / Vector3i + world name"),
    ("org/bukkit/block/Block", "partial", "block id + Vector3i position; no BlockState/meta"),
    ("org/bukkit/Material", "partial", "Argutus block/item ids differ; name mapping table needed per material used"),
    ("org/bukkit/inventory/ItemStack", "partial", "item id + count Dictionary; no item meta/components"),
    ("org/bukkit/inventory/PlayerInventory", "partial", "host inventory arrays; no Bukkit inventory API"),
    ("org/bukkit/ChatColor", "partial", "plain-text chat; colour codes stripped/ignored"),
    ("org/bukkit/Bukkit", "partial", "no static server facade; the shim instance is the facade"),
    ("org/bukkit/Server", "partial", "see Bukkit facade note"),
    ("org/bukkit/permissions/Permission", "partial", "permission strings on the player Dictionary; no attachment/defaults system"),
    ("org/bukkit/permissions/Permissible", "partial", "has_permission(sender, perm) helper on the shim"),
    ("org/bukkit/plugin/Plugin", "partial", "mod manifest (mod.toml) + shim subclass"),
    ("org/bukkit/plugin/PluginManager", "partial", "no runtime plugin manager; modules load at startup"),
    ("org/bukkit/GameMode", "partial", "survival/creative only today"),
    ("org/bukkit/Difficulty", "partial", "no difficulty setting yet"),
    ("org/bukkit/OfflinePlayer", "partial", "npub-keyed records; Minecraft UUIDs do not carry as identity"),
    # --- explicitly unsupported (named so the report can say why) --------
    ("org/bukkit/craftbukkit", "unsupported", "CraftBukkit internals: server-implementation classes, no Argutus equivalent"),
    ("net/minecraft", "unsupported", "NMS (net.minecraft.server) internals: no Argutus equivalent, version-locked even on Paper"),
    ("io/papermc", "unsupported", "Paper-specific API: no shim analogue yet (some Paper events could be added to the shim on demand)"),
    ("com/destroystokyo/paper", "unsupported", "Paper-specific API: no shim analogue yet"),
    ("net/kyori/adventure", "unsupported", "Adventure text components: Argutus chat is plain text"),
    ("com/comphenix/protocol", "unsupported", "ProtocolLib packet interception: Argutus protocol is its own; no packet layer to hook"),
    ("net/md_5/bungee", "unsupported", "BungeeCord/Velocity proxy messaging: no proxy layer in Argutus yet"),
    ("org/bukkit/scoreboard", "unsupported", "Scoreboards: no Argutus equivalent yet"),
    ("org/bukkit/boss", "unsupported", "Boss bars: Argutus has a boss bar HUD element but no plugin API for it yet"),
    ("org/bukkit/advancement", "unsupported", "Advancements: no Argutus equivalent yet"),
    ("org/bukkit/inventory/meta", "unsupported", "Item meta/components: Argutus items are id+count today"),
    ("org/bukkit/enchantments", "unsupported", "Enchantment API objects: enchanting exists, API surface does not"),
    ("org/bukkit/potion", "unsupported", "Potion effect API objects: effects exist in sorcery, API surface does not"),
    ("org/bukkit/entity/Villager", "unsupported", "Villager/NPC API: Argutus NPCs are first-party modules with their own systems"),
    ("org/bukkit/generator", "unsupported", "World generators: Argutus worldgen is Rust core, not plugin-extensible this way"),
    ("org/bukkit/map", "unsupported", "Map items/renderers: no equivalent"),
    ("org/bukkit/structure", "unsupported", "Structure API: no equivalent"),
    ("org/bukkit/loot", "unsupported", "Loot table API: no equivalent"),
    ("org/bukkit/block/data", "unsupported", "BlockData API: Argutus block states are a smaller internal set"),
    ("org/bukkit/event/inventory", "unsupported", "Inventory click/drag events: chest-GUI exists, event API does not"),
    ("org/bukkit/event/entity", "unsupported", "Entity events beyond player death: no shim signals yet (add on demand)"),
    ("org/bukkit/event/block", "unsupported", "Block events beyond break/place: no shim signals yet (add on demand)"),
    ("org/bukkit/event/player", "unsupported", "Player events beyond join/quit/chat/respawn: no shim signals yet (add on demand)"),
    ("org/bukkit/event/world", "unsupported", "World events: no shim signals yet"),
    ("org/bukkit/event/server", "unsupported", "Server events: no shim signals yet"),
    ("org/bukkit/event", "unsupported", "Event type with no shim signal yet"),
    ("org/bukkit/command/TabCompleter", "unsupported", "Tab completion: no Argutus command-completion API yet"),
    ("org/bukkit/configuration/serialization", "unsupported", "Bukkit config serialisation of objects: shim config is plain JSON values"),
    ("org/bukkit/util", "unsupported", "Bukkit utility classes (Vector, BoundingBox, ...): use Godot Vector3/AABB instead"),
    ("org/bukkit", "unsupported", "Bukkit API with no shim analogue (see docs/SERVER_IMPORT.md)"),
]

# Non-Bukkit references worth flagging by name.
EXTERNAL_FLAG_PREFIXES = [
    ("java/lang/reflect", "reflection", "Reflection into server/plugin internals does not port; the accessed surface must be redesigned."),
    ("java/sql", "database-jdbc", "Direct JDBC: Argutus storage is files/JSON per module; a storage rewrite is needed."),
    ("org/sqlite", "database-sqlite", "Bundled SQLite: storage rewrite needed."),
    ("com/mysql", "database-mysql", "MySQL connector: storage rewrite needed."),
    ("org/mariadb", "database-mariadb", "MariaDB connector: storage rewrite needed."),
    ("com/mongodb", "database-mongodb", "MongoDB driver: storage rewrite needed."),
    ("redis/clients", "database-redis", "Redis client: no equivalent service in Argutus."),
    ("net/milkbowl/vault", "vault-api", "Vault economy/permission/chat API: Argutus economy/permissions are first-party modules; bridge would be new work."),
    ("me/clip/placeholderapi", "placeholderapi", "PlaceholderAPI: no placeholder system in Argutus chat yet."),
    ("com/sk89q/worldedit", "worldedit-api", "WorldEdit API: no region-editing API in Argutus yet."),
    ("com/earth2me/essentials", "essentials-api", "EssentialsX API: its commands become stubs unless ported."),
]

# server.properties keys with a known Argutus mapping / note.
PROPERTY_NOTES = {
    "motd": "Carries as the server display name/description text (plain text; formatting codes stripped).",
    "max-players": "Carries as a player cap setting (host-enforced cap is a wiring TODO).",
    "server-port": "Argutus dedicated server takes --server=<port>; value can be reused.",
    "server-ip": "Bind address; Argutus binds all interfaces by default.",
    "level-name": "Names the main world folder; used by this importer to find worlds.",
    "level-seed": "Numeric seeds can seed Argutus worldgen, but terrain will NOT match Minecraft's -- different generator. Same seed, different world.",
    "gamemode": "survival/creative carry; adventure/spectator have no distinct Argutus mode yet.",
    "difficulty": "No Argutus difficulty setting yet; recorded only.",
    "pvp": "Recorded; PvP toggle wiring is a TODO.",
    "white-list": "Maps to the npub allowlist (--allowlist=) once players link npubs.",
    "enforce-whitelist": "See white-list.",
    "online-mode": "No equivalent: Argutus identity is Nostr keys, not Mojang/Microsoft accounts. Offline-mode UUIDs are name-derived and carry no authority.",
    "spawn-protection": "No spawn-protection radius yet; recorded only.",
    "view-distance": "Argutus chunk streaming distance is a client/host setting, not this value.",
    "simulation-distance": "No direct equivalent.",
    "allow-flight": "Creative flight exists; anti-flight kick semantics do not.",
    "enable-command-block": "Command blocks do not exist in Argutus; recorded only.",
    "allow-nether": "Argutus dimensions (Emberdeep/Hollow) are its own; recorded only.",
    "generate-structures": "Argutus structures are its own generator's; recorded only.",
    "hardcore": "No hardcore mode yet; recorded only.",
    "force-gamemode": "Recorded only.",
    "player-idle-timeout": "No idle kick yet; recorded only.",
    "max-world-size": "No world border yet; recorded only.",
    "resource-pack": "Minecraft resource packs do not apply; Argutus texture packs are a separate system (Minecraft-format packs can be imported there).",
    "rcon.port": "No RCON in Argutus; recorded only. Do not expose RCON passwords -- this report never copies rcon.password.",
    "rcon.password": "SECRET: redacted by this importer, never copied into reports. No RCON in Argutus.",
    "enable-rcon": "No RCON in Argutus; recorded only.",
    "query.port": "No GameSpy query protocol; recorded only.",
    "enable-query": "No GameSpy query protocol; recorded only.",
    "broadcast-rcon-to-ops": "No RCON; recorded only.",
    "op-permission-level": "Argutus ops are npub placeholders with a level field; level semantics are not Bukkit's.",
    "function-permission-level": "Datapack functions do not run in Argutus; recorded only.",
    "max-tick-time": "Watchdog setting; no equivalent.",
    "network-compression-threshold": "Argutus transport is WebSocket/JSON; no equivalent.",
    "prevent-proxy-connections": "No equivalent; identity is key-signed.",
    "hide-online-players": "Recorded only.",
    "entity-broadcast-range-percentage": "No equivalent.",
    "rate-limit": "No equivalent.",
    "sync-chunk-writes": "Argutus save format differs; no equivalent.",
    "text-filtering-config": "No equivalent.",
    "initial-enabled-packs": "Datapacks are inventoried, not executed.",
    "initial-disabled-packs": "Datapacks are inventoried, not executed.",
}

# Never copy secret values into a report that may be shared.
REDACTED_PROPERTY_KEYS = {"rcon.password", "management-server-secret"}


# ---------------------------------------------------------------------------
# Small parsers
# ---------------------------------------------------------------------------

def parse_properties(path: Path) -> dict:
    """Parse a Java .properties file (the subset Minecraft uses)."""
    props: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line or line[0] in "#!":
            continue
        # key=value or key:value or key value; Minecraft writes key=value.
        m = re.match(r"([^=:\s]+)\s*[=:]\s*(.*)$", line)
        if m:
            key, value = m.group(1), m.group(2)
        else:
            parts = line.split(None, 1)
            key, value = parts[0], (parts[1] if len(parts) > 1 else "")
        # Minimal Java-properties unescaping.
        value = value.replace("\\:", ":").replace("\\=", "=").replace("\\\\", "\\")
        props[key.strip()] = value.strip()
    return props


def load_json_list(path: Path, warnings: list) -> list:
    if not path.is_file():
        return []
    try:
        data = json.loads(path.read_text(encoding="utf-8", errors="replace"))
    except (OSError, json.JSONDecodeError) as exc:
        warnings.append(f"{path.name}: could not parse ({exc}); treated as empty.")
        return []
    if isinstance(data, list):
        return data
    warnings.append(f"{path.name}: expected a JSON list, got {type(data).__name__}; treated as empty.")
    return []


def parse_plugin_yml(text: str) -> dict:
    """Minimal YAML subset parser for plugin.yml / paper-plugin.yml.

    Handles top-level scalars, inline [a, b] lists, block lists, and the
    `commands:` block (command names + their description/usage/aliases).
    This is deliberately not a general YAML parser; anything it cannot
    read is left out rather than guessed.
    """
    info: dict = {"commands": {}}
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        i += 1
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if line[0] in " \t":
            continue  # nested content handled by block consumers below
        m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if not m:
            continue
        key, value = m.group(1), m.group(2).strip()
        if key == "commands" and not value:
            # Indented block: command names at first indent level.
            current = None
            base_indent = None
            while i < len(lines):
                sub = lines[i]
                if sub.strip() and not sub[0] in " \t":
                    break
                i += 1
                if not sub.strip() or sub.lstrip().startswith("#"):
                    continue
                indent = len(sub) - len(sub.lstrip())
                if base_indent is None:
                    base_indent = indent
                stripped = sub.strip()
                if indent <= base_indent:
                    cm = re.match(r"^([A-Za-z0-9_.-]+):\s*$", stripped)
                    current = cm.group(1) if cm else None
                    if current:
                        info["commands"][current] = {}
                elif current:
                    km = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", stripped)
                    if km and km.group(1) in ("description", "usage", "aliases", "permission"):
                        info["commands"][current][km.group(1)] = _yaml_scalar(km.group(2))
            continue
        if value == "":
            # Possible block list: following indented "- item" lines.
            items = []
            while i < len(lines):
                sub = lines[i]
                if sub.strip() and not sub[0] in " \t":
                    break
                i += 1
                item = re.match(r"^\s*-\s+(.*)$", sub)
                if item:
                    items.append(_yaml_scalar(item.group(1)))
            if items:
                info[key] = items
            continue
        info[key] = _yaml_scalar(value)
    return info


def _yaml_scalar(value: str):
    value = value.strip()
    if value.startswith("[") and value.endswith("]"):
        inner = value[1:-1].strip()
        if not inner:
            return []
        return [_yaml_scalar(part) for part in inner.split(",")]
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    if value.lower() in ("true", "false"):
        return value.lower() == "true"
    return value


# ---------------------------------------------------------------------------
# Java .class constant-pool scanning
# ---------------------------------------------------------------------------

_CP_FIXED_SIZES = {3: 4, 4: 4, 5: 8, 6: 8, 7: 2, 8: 2, 9: 4, 10: 4,
                   11: 4, 12: 4, 15: 3, 16: 2, 17: 4, 18: 4, 19: 2, 20: 2}


def class_constant_pool_strings(data: bytes) -> list:
    """Return the Utf8 strings from a .class file's constant pool.

    Raises ValueError on anything that is not a parseable class file;
    the caller falls back to a printable-strings scan and says so.
    """
    if len(data) < 10 or data[:4] != b"\xca\xfe\xba\xbe":
        raise ValueError("not a class file (bad magic)")
    cp_count = struct.unpack_from(">H", data, 8)[0]
    offset = 10
    strings = []
    index = 1
    while index < cp_count:
        if offset >= len(data):
            raise ValueError("truncated constant pool")
        tag = data[offset]
        offset += 1
        if tag == 1:  # CONSTANT_Utf8
            if offset + 2 > len(data):
                raise ValueError("truncated Utf8 entry")
            length = struct.unpack_from(">H", data, offset)[0]
            offset += 2
            raw = data[offset:offset + length]
            if len(raw) != length:
                raise ValueError("truncated Utf8 bytes")
            offset += length
            strings.append(raw.decode("utf-8", errors="replace"))
        elif tag in _CP_FIXED_SIZES:
            offset += _CP_FIXED_SIZES[tag]
            if tag in (5, 6):  # long/double take two pool slots
                index += 1
        else:
            raise ValueError(f"unknown constant pool tag {tag}")
        index += 1
    return strings


_API_REF_RE = re.compile(
    r"(?:org/bukkit|io/papermc|com/destroystokyo/paper|net/minecraft|"
    r"net/kyori/adventure|com/comphenix/protocol|net/md_5/bungee|"
    r"java/lang/reflect|java/sql|org/sqlite|com/mysql|org/mariadb|"
    r"com/mongodb|redis/clients|net/milkbowl/vault|"
    r"me/clip/placeholderapi|com/sk89q/worldedit|"
    r"com/earth2me/essentials)[A-Za-z0-9_$/]*"
)


def extract_api_refs(strings) -> set:
    """Pull API class references out of constant-pool strings.

    References appear as bare internal names (org/bukkit/entity/Player),
    inside descriptors (Lorg/bukkit/entity/Player;), and occasionally in
    dotted form (org.bukkit.entity.Player) in string literals.
    """
    refs = set()
    for s in strings:
        for match in _API_REF_RE.findall(s):
            refs.add(match.rstrip("/"))
        if s.startswith(("org.bukkit.", "io.papermc.", "net.minecraft.")):
            refs.add(s.replace(".", "/"))
    return refs


def classify_ref(ref: str):
    """Return (status, note) for one API reference, longest prefix wins."""
    best = None
    for prefix, status, note in API_CLASSIFICATION:
        if ref == prefix or ref.startswith(prefix + "/") or ref.startswith(prefix + "$"):
            if best is None or len(prefix) > len(best[0]):
                best = (prefix, status, note)
    if best:
        return best[1], best[2]
    return "unsupported", "No shim analogue."


# ---------------------------------------------------------------------------
# Server folder inventory
# ---------------------------------------------------------------------------

def inventory_world(path: Path) -> dict:
    def count_files(sub: str, pattern: str):
        folder = path / sub
        if not folder.is_dir():
            return 0, 0, []
        files = sorted(folder.glob(pattern))
        return len(files), sum(f.stat().st_size for f in files if f.is_file()), [f.name for f in files]

    region_n, region_bytes, _ = count_files("region", "*.mca")
    entities_n, entities_bytes, _ = count_files("entities", "*.mca")
    poi_n, poi_bytes, _ = count_files("poi", "*.mca")
    playerdata_n, _, playerdata_files = count_files("playerdata", "*.dat")
    stats_n, _, _ = count_files("stats", "*.json")
    advancements_n, _, _ = count_files("advancements", "*.json")
    datapacks = []
    dp_dir = path / "datapacks"
    if dp_dir.is_dir():
        datapacks = sorted(p.name for p in dp_dir.iterdir())
    level_dat = path / "level.dat"
    return {
        "name": path.name,
        "path": str(path),
        "level_dat_present": level_dat.is_file(),
        "level_dat_bytes": level_dat.stat().st_size if level_dat.is_file() else 0,
        "region_files": region_n,
        "region_bytes": region_bytes,
        "entities_files": entities_n,
        "entities_bytes": entities_bytes,
        "poi_files": poi_n,
        "poi_bytes": poi_bytes,
        "playerdata_files": playerdata_n,
        "playerdata_filenames": playerdata_files,
        "stats_files": stats_n,
        "advancements_files": advancements_n,
        "datapacks": datapacks,
        "conversion_note": (
            "Inventoried only. Anvil (.mca) block/entity conversion is a "
            "separate future stage with a loss/conversion report; no "
            "blocks were converted by this tool. Player .dat files are "
            "NBT and were counted by filename, not parsed."
        ),
    }


def find_worlds(server_dir: Path, props: dict) -> list:
    candidates: dict[str, Path] = {}
    level_name = props.get("level-name", "world")
    for name in (level_name, f"{level_name}_nether", f"{level_name}_the_end",
                 "world", "world_nether", "world_the_end"):
        p = server_dir / name
        if p.is_dir():
            candidates[name] = p
    # Any other top-level folder that looks like a world.
    for child in sorted(server_dir.iterdir()):
        if child.is_dir() and child.name not in candidates:
            if (child / "region").is_dir() or (child / "level.dat").is_file():
                candidates[child.name] = child
    return [inventory_world(candidates[name]) for name in sorted(candidates)]


def convert_people(server_dir: Path, warnings: list) -> dict:
    """whitelist/ops/bans -> Argutus npub-allowlist placeholder format."""
    def placeholder(entry, role, extra=None):
        out = {
            "minecraft_name": entry.get("name"),
            "minecraft_uuid": entry.get("uuid"),
            "npub": None,
            "link_status": "needs-npub-link",
            "role": role,
        }
        if extra:
            out.update(extra)
        return out

    whitelist = [placeholder(e, "allowlisted")
                 for e in load_json_list(server_dir / "whitelist.json", warnings)
                 if isinstance(e, dict)]
    ops = [placeholder(e, "op", {
                "op_level": e.get("level"),
                "bypasses_player_limit": e.get("bypassesPlayerLimit"),
            })
           for e in load_json_list(server_dir / "ops.json", warnings)
           if isinstance(e, dict)]
    banned_players = [placeholder(e, "banned", {
                          "ban_reason": e.get("reason"),
                          "ban_source": e.get("source"),
                          "ban_created": e.get("created"),
                          "ban_expires": e.get("expires"),
                      })
                      for e in load_json_list(server_dir / "banned-players.json", warnings)
                      if isinstance(e, dict)]
    banned_ips = [{
        "ip": e.get("ip"),
        "ban_reason": e.get("reason"),
        "ban_source": e.get("source"),
        "ban_created": e.get("created"),
        "ban_expires": e.get("expires"),
        "note": "IP bans have no Argutus equivalent (identity is an npub); "
                "listed for the record, enforce at the network layer if needed.",
    } for e in load_json_list(server_dir / "banned-ips.json", warnings)
        if isinstance(e, dict)]
    usercache = load_json_list(server_dir / "usercache.json", warnings)

    return {
        "format": "argutus-allowlist-placeholder/v1",
        "linking_note": (
            "A Minecraft UUID cannot be converted into a Nostr key. Each "
            "player links their own npub once (they generate/link it in "
            "Argutara and give the npub to the server owner); fill it "
            "into the npub field, set link_status to 'linked', then start "
            "the dedicated server with --allowlist=npub1...,npub1... using "
            "the linked allowlisted+op npubs. Until then these entries "
            "grant nothing -- that is deliberate, not a bug."
        ),
        "allowlist": whitelist,
        "ops": ops,
        "banned_players": banned_players,
        "banned_ips": banned_ips,
        "usercache_entries": len(usercache),
    }


def scan_plugin_jar(jar_path: Path, server_dir: Path) -> dict:
    result = {
        "jar": jar_path.name,
        "jar_bytes": jar_path.stat().st_size,
        "plugin_yml": None,
        "name": None,
        "version": None,
        "main_class": None,
        "api_version": None,
        "depend": [],
        "softdepend": [],
        "commands": {},
        "class_files": 0,
        "classes_unparseable": 0,
        "api_refs": {"supported": [], "partial": [], "unsupported": []},
        "external_flags": [],
        "data_folder_present": False,
        "verdict": None,
        "verdict_reason": None,
    }
    refs: set = set()
    try:
        zf = zipfile.ZipFile(jar_path)
    except (OSError, zipfile.BadZipFile) as exc:
        result["verdict"] = "not-a-plugin"
        result["verdict_reason"] = f"Not a readable jar/zip: {exc}"
        return result

    with zf:
        names = zf.namelist()
        for candidate in ("plugin.yml", "paper-plugin.yml"):
            if candidate in names:
                try:
                    text = zf.read(candidate).decode("utf-8", errors="replace")
                except (OSError, KeyError) as exc:
                    result["verdict_reason"] = f"{candidate} unreadable: {exc}"
                    text = ""
                info = parse_plugin_yml(text)
                result["plugin_yml"] = candidate
                result["name"] = info.get("name")
                result["version"] = info.get("version")
                result["main_class"] = info.get("main")
                result["api_version"] = info.get("api-version")
                for key in ("depend", "softdepend"):
                    value = info.get(key, [])
                    result[key] = value if isinstance(value, list) else [value]
                result["commands"] = info.get("commands", {})
                break

        for name in names:
            if not name.endswith(".class"):
                continue
            result["class_files"] += 1
            try:
                data = zf.read(name)
            except (OSError, KeyError):
                result["classes_unparseable"] += 1
                continue
            try:
                strings = class_constant_pool_strings(data)
            except ValueError:
                result["classes_unparseable"] += 1
                # Fallback: printable ASCII runs. Still only a scan.
                strings = [m.decode("ascii", errors="ignore")
                           for m in re.findall(rb"[\x20-\x7e]{6,}", data)]
            refs |= extract_api_refs(strings)

    if result["name"]:
        result["data_folder_present"] = (server_dir / "plugins" / str(result["name"])).is_dir()

    flags = {}
    for ref in sorted(refs):
        flagged = False
        for prefix, flag, note in EXTERNAL_FLAG_PREFIXES:
            if ref == prefix or ref.startswith(prefix + "/"):
                flags[flag] = note
                flagged = True
                break
        if flagged:
            continue
        status, _note = classify_ref(ref)
        result["api_refs"][status].append(ref)
    result["external_flags"] = [{"flag": k, "note": v} for k, v in sorted(flags.items())]

    # --- verdict -----------------------------------------------------------
    counts = {k: len(v) for k, v in result["api_refs"].items()}
    total = sum(counts.values())
    hard_blockers = [f["flag"] for f in result["external_flags"]
                     if f["flag"] in ("reflection",)]
    nms = [r for r in result["api_refs"]["unsupported"]
           if r.startswith(("net/minecraft", "org/bukkit/craftbukkit",
                            "com/comphenix/protocol"))]
    if result["plugin_yml"] is None:
        result["verdict"] = "not-a-plugin"
        result["verdict_reason"] = ("No plugin.yml/paper-plugin.yml in the jar; "
                                    "Paper would not load this as a plugin either.")
    elif total == 0 and not result["external_flags"]:
        result["verdict"] = "portable-small"
        result["verdict_reason"] = ("No Bukkit API references found in the constant "
                                    "pool scan; logic is likely self-contained. "
                                    "Still a rewrite into GDScript/mod form -- "
                                    "the jar itself never runs in Argutus.")
    else:
        portable_share = (counts["supported"] + counts["partial"]) / total if total else 0
        result["portable_share"] = round(portable_share, 3)
        if nms or hard_blockers:
            result["verdict"] = "major-rewrite"
            reasons = []
            if nms:
                reasons.append(f"touches server internals/packets ({len(nms)} refs, e.g. {nms[0]})")
            if hard_blockers:
                reasons.append("uses reflection")
            result["verdict_reason"] = ("Cannot be ported mechanically: " +
                                        "; ".join(reasons) +
                                        ". The feature needs a redesign on Argutus systems, if it is possible at all.")
        elif counts["unsupported"] == 0:
            result["verdict"] = "portable-small"
            result["verdict_reason"] = ("Every referenced Bukkit API has a shim analogue "
                                        f"({counts['supported']} supported, {counts['partial']} partial). "
                                        "A focused GDScript rewrite against bukkit_shim.gd should cover it.")
        elif portable_share >= 0.6:
            result["verdict"] = "portable-with-work"
            result["verdict_reason"] = (f"{counts['supported'] + counts['partial']}/{total} referenced APIs "
                                        "have shim analogues; the unsupported remainder needs "
                                        "redesign or new shim surface (see list).")
        else:
            result["verdict"] = "major-rewrite"
            result["verdict_reason"] = (f"Only {counts['supported'] + counts['partial']}/{total} referenced APIs "
                                        "have shim analogues; most of this plugin sits on "
                                        "Bukkit surface Argutus does not have.")
    result["api_ref_counts"] = counts
    result["command_stubs"] = [
        {"command": "/" + cmd, "source_plugin": result["name"] or jar_path.name,
         "status": "stub",
         "message": f"/{cmd} is from Minecraft plugin {result['name'] or jar_path.name}, "
                    "not ported to Argutus yet -- stub, does nothing."}
        for cmd in sorted(result["commands"])
    ]
    return result


def build_report(server_dir: Path) -> dict:
    warnings: list = []
    props_path = server_dir / "server.properties"
    props = parse_properties(props_path) if props_path.is_file() else {}
    if not props_path.is_file():
        warnings.append("server.properties not found; is this a Minecraft server folder?")

    properties = []
    for key in sorted(props):
        value = props[key]
        if key in REDACTED_PROPERTY_KEYS:
            value = "<redacted -- secret, never copied into reports>"
        properties.append({
            "key": key,
            "value": value,
            "argutus_note": PROPERTY_NOTES.get(key, "No known Argutus mapping; recorded as-is."),
        })

    worlds = find_worlds(server_dir, props)
    people = convert_people(server_dir, warnings)

    plugins_dir = server_dir / "plugins"
    plugins = []
    if plugins_dir.is_dir():
        for jar in sorted(plugins_dir.glob("*.jar")):
            plugins.append(scan_plugin_jar(jar, server_dir))

    extra_configs = [name for name in (
        "bukkit.yml", "spigot.yml", "paper.yml", "config/paper-global.yml",
        "config/paper-world-defaults.yml", "eula.txt", "server-icon.png",
    ) if (server_dir / name).is_file()]
    server_jars = sorted(p.name for p in server_dir.glob("*.jar"))

    return {
        "schema": "argutus-server-import-report",
        "schema_version": SCHEMA_VERSION,
        "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "source_server_dir": str(server_dir),
        "honest_limits": [
            "Bukkit/Paper plugins are Java bytecode and do NOT run in Argutara (Godot + Rust). Nothing in this report changes that; plugins must be ported to the shim (godot/scripts/bukkit_shim.gd) or replaced by first-party Argutus modules.",
            "Worlds are inventoried (region/entity/poi counts), not converted. Anvil conversion is a future stage with its own loss report.",
            "Player .dat files are NBT; counted by filename only, not parsed. Inventories/positions/XP do not carry yet.",
            "Minecraft UUIDs cannot become Nostr keys; allowlist/ops entries are placeholders until each player links an npub.",
            "API classification comes from a constant-pool string scan: it sees referenced class names, not behaviour. A 'portable-small' verdict sizes the API surface, it does not guarantee the logic is trivial.",
        ],
        "warnings": warnings,
        "server_properties": properties,
        "extra_config_files_present": extra_configs,
        "server_jars_present": server_jars,
        "people": people,
        "worlds": worlds,
        "plugins": plugins,
        "command_table": [
            {"command": c, "status": s, "note": n} for c, s, n in COMMAND_TABLE
        ],
        "summary": {
            "worlds": len(worlds),
            "region_files_total": sum(w["region_files"] for w in worlds),
            "playerdata_files_total": sum(w["playerdata_files"] for w in worlds),
            "allowlist_entries": len(people["allowlist"]),
            "op_entries": len(people["ops"]),
            "banned_players": len(people["banned_players"]),
            "banned_ips": len(people["banned_ips"]),
            "plugins_total": len(plugins),
            "plugin_verdicts": {
                verdict: sum(1 for p in plugins if p["verdict"] == verdict)
                for verdict in sorted({p["verdict"] for p in plugins})
            },
            "plugin_command_stubs": sum(len(p["command_stubs"]) for p in plugins),
        },
    }


# ---------------------------------------------------------------------------
# Markdown rendering
# ---------------------------------------------------------------------------

def _md_escape(text) -> str:
    return str(text).replace("|", "\\|").replace("\n", " ")


def command_table_markdown() -> str:
    lines = ["| Command | Status | Note |", "|---|---|---|"]
    for cmd, status, note in COMMAND_TABLE:
        lines.append(f"| `/{_md_escape(cmd)}` | {status} | {_md_escape(note)} |")
    return "\n".join(lines)


def render_markdown(report: dict) -> str:
    s = report["summary"]
    out = []
    out.append("# Minecraft server import report -- Argutara")
    out.append("")
    out.append(f"- Source: `{report['source_server_dir']}`")
    out.append(f"- Generated: {report['generated_at']}")
    out.append(f"- Worlds inventoried: {s['worlds']} "
               f"({s['region_files_total']} region files, "
               f"{s['playerdata_files_total']} playerdata files)")
    out.append(f"- People: {s['allowlist_entries']} allowlisted, {s['op_entries']} ops, "
               f"{s['banned_players']} banned players, {s['banned_ips']} banned IPs")
    out.append(f"- Plugins: {s['plugins_total']} jars, verdicts {s['plugin_verdicts']}, "
               f"{s['plugin_command_stubs']} plugin commands become stubs")
    out.append("")
    out.append("## Honest limits (read first)")
    out.append("")
    for limit in report["honest_limits"]:
        out.append(f"- {limit}")
    if report["warnings"]:
        out.append("")
        out.append("Warnings:")
        for warning in report["warnings"]:
            out.append(f"- {warning}")
    out.append("")
    out.append("## server.properties")
    out.append("")
    if report["server_properties"]:
        out.append("| Key | Value | Argutus note |")
        out.append("|---|---|---|")
        for prop in report["server_properties"]:
            out.append(f"| `{prop['key']}` | `{_md_escape(prop['value'])}` | {_md_escape(prop['argutus_note'])} |")
    else:
        out.append("No server.properties found.")
    if report["extra_config_files_present"]:
        out.append("")
        out.append("Other server config files present (inventoried, not parsed): "
                   + ", ".join(f"`{n}`" for n in report["extra_config_files_present"]))
    if report["server_jars_present"]:
        out.append("")
        out.append("Server jars present (not used by Argutus): "
                   + ", ".join(f"`{n}`" for n in report["server_jars_present"]))
    out.append("")
    out.append("## People -> npub allowlist placeholders")
    out.append("")
    out.append(report["people"]["linking_note"])
    for title, key in (("Allowlist (whitelist.json)", "allowlist"),
                       ("Ops (ops.json)", "ops"),
                       ("Banned players (banned-players.json)", "banned_players")):
        entries = report["people"][key]
        out.append("")
        out.append(f"### {title}: {len(entries)}")
        if entries:
            out.append("")
            out.append("| Minecraft name | Minecraft UUID | npub | Status |")
            out.append("|---|---|---|---|")
            for e in entries:
                out.append(f"| {_md_escape(e['minecraft_name'])} | `{e['minecraft_uuid']}` | "
                           f"{e['npub'] or '(unlinked)'} | {e['link_status']} |")
    if report["people"]["banned_ips"]:
        out.append("")
        out.append(f"### Banned IPs: {len(report['people']['banned_ips'])} "
                   "(no Argutus equivalent; network-layer only)")
    out.append("")
    out.append("## Worlds (inventory only -- not converted)")
    out.append("")
    if report["worlds"]:
        out.append("| World | Region .mca | Entities .mca | POI .mca | Playerdata | Stats | Advancements | Datapacks |")
        out.append("|---|---:|---:|---:|---:|---:|---:|---:|")
        for w in report["worlds"]:
            out.append(f"| {w['name']} | {w['region_files']} | {w['entities_files']} | "
                       f"{w['poi_files']} | {w['playerdata_files']} | {w['stats_files']} | "
                       f"{w['advancements_files']} | {len(w['datapacks'])} |")
        out.append("")
        out.append(report["worlds"][0]["conversion_note"])
    else:
        out.append("No world folders found.")
    out.append("")
    out.append("## Plugins (porting report -- jars do not run in Argutus)")
    out.append("")
    if not report["plugins"]:
        out.append("No plugins/*.jar found.")
    for p in report["plugins"]:
        title = p["name"] or p["jar"]
        out.append(f"### {title} (`{p['jar']}`)")
        out.append("")
        out.append(f"- Verdict: **{p['verdict']}** -- {p['verdict_reason']}")
        if p["plugin_yml"]:
            out.append(f"- {p['plugin_yml']}: name={p['name']} version={p['version']} "
                       f"main={p['main_class']} api-version={p['api_version']}")
            if p["depend"]:
                out.append(f"- Hard dependencies: {', '.join(map(str, p['depend']))}")
            if p["softdepend"]:
                out.append(f"- Soft dependencies: {', '.join(map(str, p['softdepend']))}")
        out.append(f"- Classes scanned: {p['class_files']} "
                   f"({p['classes_unparseable']} unparseable, fallback string scan used)")
        counts = p.get("api_ref_counts", {})
        out.append(f"- API refs: {counts.get('supported', 0)} supported-by-shim, "
                   f"{counts.get('partial', 0)} partial, {counts.get('unsupported', 0)} unsupported")
        for status in ("supported", "partial", "unsupported"):
            refs = p["api_refs"][status]
            if refs:
                out.append(f"- {status}: " + ", ".join(f"`{r}`" for r in refs))
        for flag in p["external_flags"]:
            out.append(f"- External flag **{flag['flag']}**: {flag['note']}")
        if p["command_stubs"]:
            out.append("- Commands that become clear stubs until ported: "
                       + ", ".join(f"`{c['command']}`" for c in p["command_stubs"]))
        out.append(f"- Plugin data folder present: {'yes' if p['data_folder_present'] else 'no'} "
                   "(config/data formats are per-plugin; porting reads them case by case)")
        out.append("")
    out.append("## Command compatibility")
    out.append("")
    out.append(command_table_markdown())
    out.append("")
    return "\n".join(out)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(
        description="Inventory a Minecraft (Paper/Bukkit) server folder for "
                    "import into Argutara. Read-only on the source.")
    parser.add_argument("server_dir", nargs="?",
                        help="Path to the Minecraft server folder")
    parser.add_argument("--out-dir", default=".",
                        help="Where to write server-import-report.json/.md "
                             "(default: current directory)")
    parser.add_argument("--commands", action="store_true",
                        help="Print the command compatibility table")
    args = parser.parse_args(argv)

    if args.commands and not args.server_dir:
        print("# Argutara command compatibility\n")
        print(command_table_markdown())
        return 0
    if not args.server_dir:
        parser.error("server_dir is required (or use --commands alone)")

    server_dir = Path(args.server_dir).expanduser()
    if not server_dir.is_dir():
        print(f"error: {server_dir} is not a directory", file=sys.stderr)
        return 2

    report = build_report(server_dir)
    out_dir = Path(args.out_dir).expanduser()
    out_dir.mkdir(parents=True, exist_ok=True)
    json_path = out_dir / "server-import-report.json"
    md_path = out_dir / "server-import-report.md"
    json_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    md_path.write_text(render_markdown(report), encoding="utf-8")

    s = report["summary"]
    print(f"Scanned {server_dir}")
    print(f"  worlds={s['worlds']} region_files={s['region_files_total']} "
          f"playerdata={s['playerdata_files_total']}")
    print(f"  allowlist={s['allowlist_entries']} ops={s['op_entries']} "
          f"banned={s['banned_players']} banned_ips={s['banned_ips']}")
    print(f"  plugins={s['plugins_total']} verdicts={s['plugin_verdicts']} "
          f"command_stubs={s['plugin_command_stubs']}")
    print(f"Wrote {json_path} and {md_path}")
    if args.commands:
        print("\n# Argutara command compatibility\n")
        print(command_table_markdown())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
