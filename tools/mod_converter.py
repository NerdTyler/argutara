#!/usr/bin/env python3
"""Argutara mod converter: Forge/Fabric/NeoForge/Quilt jar (or data/resource
pack zip) -> Argutara mod folder + honest porting report.

HONEST CONTRACT: no arbitrary jar runs unmodified in Argutara. Java bytecode
is never executed, translated instruction-by-instruction, or copied. What
converts automatically is the *data* tier (recipes / loot / tags JSON, the
same tier relay listings install). What is inferred (blocks/items from lang
files, models, loot, recipe outputs, class names) becomes a Lua stub using
the real register_block/item/recipe patterns from godot/scripts/lua_mods.gd
that a human or agent must tune. Everything else (Java behaviour, mixins,
renderers, GUIs, networking, worldgen code) is reported as manual work in
AGENT_PORTING.md with the API references found in class constant pools.

Stdlib only. Usage (drag-and-drop equivalent: just name the file):

  mod_converter.py convert <jar|zip> [more jars...] [--out DIR] [--json]
  mod_converter.py convert --batch DIR [--out DIR] [--json]
  mod_converter.py analyze <jar|zip> [--json]          # report only, no emit
  mod_converter.py validate <mod-dir> [--json]         # sandbox structure test
  mod_converter.py <jar|zip>                           # = convert
  mod_converter.py agent                               # JSON-lines stdin/stdout
  echo '{"op":"convert","path":"x.jar","out":"mods"}' | mod_converter.py agent

Agent ops: convert {path,out?} | analyze {path} | validate {path} |
batch {dir,out?}. One JSON object per line in, one per line out; every
result is {"ok": bool, ...} and errors never raise across the wire.

Emitted folder (install = copy into user://mods/<id>/):
  mod.toml            real loader manifest (lua_mods.gd reads this)
  mod.json            same manifest as JSON (tooling/agent surface)
  main.lua            register_* stub (sandboxed Lua subset, no io/os)
  data/recipes.json   direct-converted recipes (Argutara shape)
  data/loot.json      direct-converted loot tables (conditions flagged)
  data/tags.json      direct-converted tags
  data/textures.json  texture inventory ONLY (art is not copied: licence)
  conversion_report.json / .md   report card (auto/semi/manual %)
  AGENT_PORTING.md    unmapped APIs, behaviour specs, Lua equivalents,
                      test checklist, sandbox verification steps

Licence note: converted data is derived from the source jar. Redistribute
only if the source mod's licence allows it; textures/models/sounds are
listed, never extracted, for exactly that reason.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import struct
import sys
import zipfile
from collections import Counter
from pathlib import Path

TOOL_VERSION = "1.0.0"
API_VERSION = 1
MAX_ENTRY_BYTES = 8 * 1024 * 1024
MAX_TOTAL_BYTES = 256 * 1024 * 1024
MAX_ENTRIES = 20000
# Relay data-tier caps (godot/scripts/relay_mods.gd) -- reported, not enforced.
RELAY_MAX_TOTAL = 512 * 1024
RELAY_MAX_FILE = 256 * 1024
RELAY_MAX_FILES = 64
RELAY_EXTS = {"toml", "json", "txt", "md"}

MOD_ID_RE = re.compile(r"^[a-z][a-z0-9_]{1,31}$")
VERSION_RE = re.compile(r"^\d+\.\d+\.\d+$")
NSID_RE = re.compile(r"^[a-z][a-z0-9_.-]*:[a-z0-9_/.-]+$")

# minecraft:<id> -> argutus:<slug>. Slugs are display-name slugs from
# main.gd ITEM_NAMES / vanilla_slug_ids() (e.g. "Graveiron Ingot" ->
# graveiron_ingot). Only mappings we are sure exist; anything else stays
# minecraft:* and is flagged unresolved instead of guessed.
VANILLA_MAP = {
    "stone": "stone", "dirt": "dirt", "grass_block": "grass",
    "cobblestone": "cobblestone", "sand": "sand", "gravel": "gravel",
    "glass": "glass", "chest": "chest", "furnace": "furnace",
    "crafting_table": "workbench", "stick": "stick", "apple": "apple",
    "egg": "egg", "wool": "wool", "leather": "leather",
    "feather": "feather", "bone": "bone", "arrow": "arrow",
    "shield": "shield", "stone_bricks": "stone_bricks",
    "bookshelf": "bookshelf", "bedrock": "bedrock", "farmland": "farmland",
    "oak_planks": "planks", "spruce_planks": "planks",
    "birch_planks": "planks", "jungle_planks": "planks",
    "acacia_planks": "planks", "dark_oak_planks": "planks",
    "oak_log": "steppe_oak_log", "oak_leaves": "steppe_oak_leaves",
    "iron_ingot": "graveiron_ingot", "gold_ingot": "sunblood_gold_ingot",
    "copper_ingot": "verdigris_copper_ingot", "coal": "cinder_coal",
    "iron_pickaxe": "graveiron_pickaxe", "iron_axe": "graveiron_axe",
    "stone_pickaxe": "stone_pickaxe", "stone_axe": "stone_axe",
    "stone_sword": "stone_sword", "wooden_pickaxe": "wooden_pickaxe",
    "wooden_axe": "wooden_axe", "wooden_sword": "wooden_sword",
    "bow": "bow", "bucket": "bucket", "water_bucket": "water_bucket",
    "lava_bucket": "lava_bucket", "boat": "boat", "lantern": "lantern",
    "bed": "bed", "fence": "fence", "oak_fence": "fence",
    "dirt_path": "dirt_path", "snow": "snowy_earth",
    "mossy_stone_bricks": "mossy_bricks",
}

# Java API surface -> Argutara Lua equivalent. (substring, equivalent, tier)
# tier "semi" = a real hook/pattern exists, behaviour still needs rewriting;
# "manual" = no equivalent today, needs engine work or a redesign.
API_MAP = [
    ("Registry.register", "argutus.register_block/item/recipe({...})", "semi"),
    ("core/Registry", "argutus.register_block/item/recipe({...})", "semi"),
    ("ModInitializer", "main.lua top level runs at load; argutus.on(\"load\", fn)", "semi"),
    ("IEventBus", "argutus.on(event, fn) hooks", "semi"),
    ("DeferredRegister", "argutus.register_block/item/recipe({...})", "semi"),
    ("BuiltInRegistries", "argutus.register_* + namespaced ids", "semi"),
    ("net/minecraft/world/level/block/Block", "argutus.register_block({hardness,light_level,drops,texture,color})", "semi"),
    ("net/minecraft/world/item/Item", "argutus.register_item({max_stack,food,damage,texture,color})", "semi"),
    ("BlockItem", "automatic: every register_block gets a block item", "semi"),
    ("net/minecraft/world/item/crafting", "argutus.register_recipe({output,ingredients,bench,furnace})", "semi"),
    ("LootTable", "data/loot.json (converted) + register_block drops", "semi"),
    ("TagKey", "data/tags.json (converted); no runtime tag query hook yet", "semi"),
    ("UseOnContext", "argutus.on(\"block_place\"/\"block_break\", fn) -- no use-item hook yet", "manual"),
    ("InteractionResult", "no use/interact hook yet (block_break/block_place/chat/tick/join/leave only)", "manual"),
    ("BlockEntity", "no block-entity/tile API yet; state must live in Lua tables keyed by pos", "manual"),
    ("net/minecraft/world/entity", "no register_entity yet -- see docs/MODDING_EASY.md entity spec (proposed)", "manual"),
    ("MobEffect", "no status-effect API yet", "manual"),
    ("Enchantment", "no enchantment API yet", "manual"),
    ("AbstractContainerMenu", "no custom GUI API yet; chest-GUI pattern is engine-side only", "manual"),
    ("Screen", "no custom GUI API yet", "manual"),
    ("net/minecraft/client/renderer", "no renderer/model API yet; texture+color tint only", "manual"),
    ("ModelLayer", "no model API yet -- see docs/MODDING_EASY.md model spec (proposed)", "manual"),
    ("Particle", "no particle API yet", "manual"),
    ("SoundEvent", "no mod sound API yet", "manual"),
    ("Biome", "data-pack biome tier is design-only; no register_biome yet", "manual"),
    ("ConfiguredFeature", "no worldgen-feature API yet", "manual"),
    ("PlacedFeature", "no worldgen-feature API yet", "manual"),
    ("Structure", "no structure API yet (schematics/region sites are engine-side)", "manual"),
    ("Dimension", "no dimension API for mods yet", "manual"),
    ("ServerPlayer", "hooks get {peer,npub,name}; no player-object API", "manual"),
    ("CommandSourceStack", "argutus.register_command(name, fn)", "semi"),
    ("Brigadier", "argutus.register_command(name, fn) (flat args, no Brigadier tree)", "semi"),
    ("Packet", "no mod networking API; server-authoritative protocol is closed", "manual"),
    ("FriendlyByteBuf", "no mod networking API", "manual"),
    ("Mixin", "mixins have no equivalent and never will in the sandbox; redesign as hooks", "manual"),
    ("org/spongepowered/asm", "mixins have no equivalent; redesign as hooks", "manual"),
    ("AccessWidener", "no equivalent; sandbox API is the whole surface", "manual"),
    ("Capability", "no capability/attachment API yet", "manual"),
    ("AttachmentType", "no attachment API yet", "manual"),
    ("SavedData", "no persistent mod storage API yet; save sidecar holds content ids only", "manual"),
    ("CompoundTag", "no NBT API; Lua tables only, not persisted", "manual"),
    ("FabricLoader", "mod.toml dependencies + load order (manager resolves topo order)", "semi"),
    ("ModContainer", "mod.toml manifest", "semi"),
    ("Event", "argutus.on(event, fn): block_break/block_place/tick/player_join/player_leave/player_chat", "semi"),
    ("TickEvent", "argutus.on(\"tick\", fn) (small quota: keep cheap)", "semi"),
    ("PlayerEvent", "argutus.on(\"player_join\"/\"player_leave\", fn)", "semi"),
    ("java/io/", "FORBIDDEN in sandbox (io/os/require raise); no filesystem", "manual"),
    ("java/net/", "FORBIDDEN in sandbox; no network", "manual"),
    ("java/lang/Thread", "no threads; instruction quota per call", "manual"),
    ("java/lang/reflect", "no reflection; Lua subset has no metatables", "manual"),
]

HOOKS = ["block_break", "block_place", "tick", "player_join",
         "player_leave", "player_chat", "load", "unload"]


def sanitize_id(raw: str, fallback: str = "convertedmod") -> str:
    s = re.sub(r"[^a-z0-9_]", "_", (raw or "").strip().lower())
    s = re.sub(r"_+", "_", s).strip("_")
    if not s or not s[0].isalpha():
        s = "m_" + s
    s = s[:32].rstrip("_")
    return s if MOD_ID_RE.match(s) else fallback


def sanitize_path_id(raw: str) -> str:
    s = re.sub(r"[^a-z0-9_]", "_", (raw or "").strip().lower())
    return re.sub(r"_+", "_", s).strip("_") or "thing"


def titleize(path_id: str) -> str:
    return " ".join(w.capitalize() for w in path_id.split("_") if w) or "Thing"


def norm_version(raw) -> str:
    v = re.sub(r"[^0-9.]", "", str(raw or ""))
    parts = [p for p in v.split(".") if p != ""]
    while len(parts) < 3:
        parts.append("0")
    out = ".".join(parts[:3])
    return out if VERSION_RE.match(out) else "0.1.0"


def map_ref(ref, mod_id: str, source_ns: str):
    """minecraft:x -> argutus:slug|None ; <source_ns>:x -> <mod_id>:x ;
    other ns:x kept + flagged by caller. Returns (new_ref, status)."""
    if not isinstance(ref, str) or ":" not in ref:
        return ref, "bare"
    ns, path = ref.split(":", 1)
    if ns == "minecraft":
        slug = VANILLA_MAP.get(path)
        return (f"argutus:{slug}", "mapped") if slug else (ref, "unresolved")
    if ns == source_ns:
        return f"{mod_id}:{sanitize_path_id(path.split('/')[-1])}", "own"
    return ref, "foreign"


# --------------------------------------------------------------------------
# Jar reading (never extracts entries to disk; zip-slip is impossible here)
# --------------------------------------------------------------------------

class Jar:
    def __init__(self, path: Path):
        self.path = path
        self.entries: dict[str, bytes] = {}
        self.skipped: list[str] = []
        total = 0
        with zipfile.ZipFile(path) as zf:
            infos = zf.infolist()
            if len(infos) > MAX_ENTRIES:
                raise ValueError(f"too many entries ({len(infos)} > {MAX_ENTRIES})")
            for info in infos:
                name = info.filename.replace("\\", "/")
                if name.endswith("/") or name.startswith("/") or ".." in name.split("/"):
                    continue
                if info.file_size > MAX_ENTRY_BYTES:
                    self.skipped.append(f"{name} ({info.file_size} bytes, over cap)")
                    continue
                total += info.file_size
                if total > MAX_TOTAL_BYTES:
                    raise ValueError("archive too large when uncompressed (zip-bomb guard)")
                self.entries[name] = zf.read(info)

    def json(self, name: str):
        try:
            return json.loads(self.entries[name].decode("utf-8", "replace"))
        except Exception:
            return None

    def text(self, name: str) -> str:
        return self.entries[name].decode("utf-8", "replace")


def parse_mods_toml(text: str) -> dict:
    """Just enough TOML for mods.toml: [[mods]] table, flat string keys,
    plus modLoader / license at top level. Not a general TOML parser."""
    out: dict = {}
    section = ""
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[[") and line.endswith("]]"):
            section = line[2:-2].strip()
            continue
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1].strip()
            continue
        m = re.match(r'^([A-Za-z0-9_.-]+)\s*=\s*"(.*)"\s*$', line)
        if m and section in ("", "mods"):
            out.setdefault(m.group(1), m.group(2))
    return out


def detect_manifest(jar: Jar) -> dict:
    """Loader, id, name, version, description, authors, license, deps."""
    info = {"loader": "unknown", "id": "", "name": "", "version": "",
            "description": "", "authors": [], "license": "",
            "dependencies": [], "entrypoints": []}
    if "fabric.mod.json" in jar.entries:
        d = jar.json("fabric.mod.json") or {}
        info.update(loader="fabric", id=d.get("id", ""), name=d.get("name", ""),
                    version=d.get("version", ""),
                    description=d.get("description", ""),
                    authors=[a if isinstance(a, str) else a.get("name", "")
                             for a in d.get("authors", [])],
                    license=d.get("license", "") if isinstance(d.get("license"), str)
                    else ", ".join(d.get("license", [])),
                    dependencies=sorted((d.get("depends") or {}).keys()),
                    entrypoints=sorted((d.get("entrypoints") or {}).keys()))
    elif "quilt.mod.json" in jar.entries:
        d = (jar.json("quilt.mod.json") or {}).get("quilt_loader", {})
        meta = d.get("metadata", {})
        info.update(loader="quilt", id=d.get("id", ""), name=meta.get("name", ""),
                    version=d.get("version", ""),
                    description=meta.get("description", ""),
                    license=str(meta.get("license", "")))
    else:
        for cand in ("META-INF/neoforge.mods.toml", "META-INF/mods.toml"):
            if cand in jar.entries:
                d = parse_mods_toml(jar.text(cand))
                info.update(
                    loader="neoforge" if "neoforge" in cand else "forge",
                    id=d.get("modId", ""), name=d.get("displayName", ""),
                    version=d.get("version", ""),
                    description=d.get("description", ""),
                    authors=[d["authors"]] if d.get("authors") else [],
                    license=d.get("license", ""))
                break
    if info["loader"] == "unknown" and "pack.mcmeta" in jar.entries:
        d = jar.json("pack.mcmeta") or {}
        info["loader"] = "datapack/resourcepack"
        info["description"] = str((d.get("pack") or {}).get("description", ""))
    if not info["id"]:
        stem = re.sub(r"[-_](forge|fabric|neoforge|quilt)?[-_]?\d.*$", "",
                      jar.path.stem, flags=re.I)
        info["id"] = stem
    info["id"] = sanitize_id(info["id"])
    info["name"] = (info["name"] or titleize(info["id"]))[:64]
    info["version"] = norm_version(info["version"])
    info["description"] = str(info["description"])[:500]
    return info


# --------------------------------------------------------------------------
# Class-file constant-pool scan (strings only; bytecode is never run/copied)
# --------------------------------------------------------------------------

_CP_SIZES = {3: 4, 4: 4, 5: 8, 6: 8, 7: 2, 8: 2, 9: 4, 10: 4, 11: 4,
             12: 4, 15: 3, 16: 2, 17: 4, 18: 4, 19: 2, 20: 2}


def constant_pool_strings(data: bytes) -> tuple[list[str], str]:
    """Utf8 constant-pool entries of a .class file. Falls back to a
    printable-strings scan for obfuscated/truncated/fake classes."""
    if len(data) < 10 or data[:4] != b"\xca\xfe\xba\xbe":
        return _strings_fallback(data), "strings-fallback (not a class file)"
    try:
        pos = 8
        (count,) = struct.unpack_from(">H", data, pos)
        pos += 2
        out: list[str] = []
        i = 1
        while i < count:
            tag = data[pos]
            pos += 1
            if tag == 1:  # Utf8
                (ln,) = struct.unpack_from(">H", data, pos)
                pos += 2
                out.append(data[pos:pos + ln].decode("utf-8", "replace"))
                pos += ln
            elif tag in _CP_SIZES:
                pos += _CP_SIZES[tag]
                if tag in (5, 6):  # long/double take two slots
                    i += 1
            else:
                return _strings_fallback(data), f"strings-fallback (bad cp tag {tag})"
            i += 1
        return out, "constant-pool"
    except Exception as exc:  # truncated etc.
        return _strings_fallback(data), f"strings-fallback ({type(exc).__name__})"


def _strings_fallback(data: bytes) -> list[str]:
    return [m.decode("ascii", "replace")
            for m in re.findall(rb"[ -~]{4,}", data)]


def scan_classes(jar: Jar, source_ns: str) -> dict:
    classes = sorted(n for n in jar.entries if n.endswith(".class"))
    api_refs: Counter = Counter()
    method_hints: Counter = Counter()
    nsids: set[str] = set()
    class_names: list[str] = []
    parse_modes: Counter = Counter()
    interesting = ("net/minecraft/", "net/fabricmc/", "net/minecraftforge/",
                   "net/neoforged/", "org/spongepowered/", "com/mojang/",
                   "java/io/", "java/net/", "java/lang/reflect",
                   "java/lang/Thread")
    for name in classes:
        class_names.append(name[:-6])
        strings, mode = constant_pool_strings(jar.entries[name])
        parse_modes[mode] += 1
        for s in strings:
            if any(k in s for k in interesting):
                # Keep the class part of descriptors: Lnet/.../Block; -> path
                ref = s.strip("L;()[]")
                ref = re.split(r"[;()]", ref)[0]
                if "/" in ref and len(ref) < 160:
                    api_refs[ref] += 1
            if NSID_RE.match(s) and not s.endswith((".json", ".png")):
                nsids.add(s)
            if re.match(r"^(on|register|tick|use|attack|hurt|die|interact|"
                        r"append|get|set|is|can|should)[A-Z]", s) and len(s) < 48:
                method_hints[s] += 1
    mapped, unmapped = [], []
    for ref, n in api_refs.most_common():
        hit = next((m for m in API_MAP if m[0] in ref), None)
        row = {"ref": ref, "uses": n,
               "lua_equivalent": hit[1] if hit else None,
               "tier": hit[2] if hit else "manual"}
        (mapped if hit and hit[2] == "semi" else unmapped).append(row)
    return {"class_count": len(classes), "class_names": class_names,
            "parse_modes": dict(parse_modes),
            "api_refs_mapped": mapped, "api_refs_unmapped": unmapped,
            "method_hints": [m for m, _ in method_hints.most_common(60)],
            "namespaced_ids_in_code": sorted(nsids)[:200]}


# --------------------------------------------------------------------------
# Data-pack conversion: recipes / loot / tags -> Argutara data JSON
# --------------------------------------------------------------------------

def _ingredient_refs(node) -> list[str]:
    refs = []
    if isinstance(node, dict):
        if "item" in node:
            refs.append(node["item"])
        elif "tag" in node:
            refs.append("#" + node["tag"])
        for v in node.values():
            if isinstance(v, (dict, list)):
                refs += _ingredient_refs(v)
    elif isinstance(node, list):
        for v in node:
            refs += _ingredient_refs(v)
    return refs


def convert_recipe(rid: str, d: dict, mod_id: str, source_ns: str) -> dict:
    rtype = str(d.get("type", "")).split(":")[-1]
    result = d.get("result") or d.get("output") or {}
    if isinstance(result, str):
        result = {"item": result}
    out_ref, out_status = map_ref(result.get("item") or result.get("id", ""),
                                  mod_id, source_ns)
    counts: Counter = Counter()
    unresolved: list[str] = []
    if rtype == "crafting_shaped":
        key = d.get("key") or {}
        for row in d.get("pattern") or []:
            for ch in row:
                if ch in (" ", "."):
                    continue
                for ref in _ingredient_refs(key.get(ch, {})):
                    _add_ingredient(counts, unresolved, ref, mod_id, source_ns)
    elif rtype in ("crafting_shapeless",):
        for ing in d.get("ingredients") or []:
            for ref in _ingredient_refs(ing):
                _add_ingredient(counts, unresolved, ref, mod_id, source_ns)
    else:  # smelting/blasting/smoking/campfire/stonecutting/smithing/...
        for field in ("ingredient", "base", "addition", "template"):
            for ref in _ingredient_refs(d.get(field, {})):
                _add_ingredient(counts, unresolved, ref, mod_id, source_ns)
    bench = rtype in ("crafting_shaped", "crafting_shapeless") and (
        rtype == "crafting_shapeless" or _pattern_needs_bench(d))
    return {
        "id": f"{mod_id}:{sanitize_path_id(rid.split(':', 1)[-1].split('/')[-1])}_recipe",
        "source_id": rid, "source_type": d.get("type", ""),
        "output": out_ref, "output_count": int(result.get("count", 1) or 1),
        "ingredients": dict(sorted(counts.items())),
        "bench": bool(bench),
        "furnace": rtype in ("smelting", "blasting", "smoking",
                             "campfire_cooking"),
        "unresolved_refs": sorted(set(unresolved)),
        "output_unresolved": out_status in ("unresolved", "foreign", "bare"),
        "notes": ([] if rtype in ("crafting_shaped", "crafting_shapeless",
                                  "smelting", "blasting", "smoking",
                                  "campfire_cooking", "stonecutting")
                  else [f"recipe type {rtype!r} has no direct Argutara "
                        "equivalent; shape preserved, semantics manual"]),
    }


def _pattern_needs_bench(d: dict) -> bool:
    pat = d.get("pattern") or []
    return len(pat) > 2 or any(len(r) > 2 for r in pat)


def _add_ingredient(counts, unresolved, ref, mod_id, source_ns):
    if ref.startswith("#"):
        unresolved.append(ref + " (tag ingredient: expand from data/tags.json)")
        return
    new, status = map_ref(ref, mod_id, source_ns)
    if status in ("unresolved", "foreign", "bare"):
        unresolved.append(ref)
    counts[new] += 1


def convert_loot(lid: str, d: dict, mod_id: str, source_ns: str) -> dict:
    drops, conditions = [], 0

    def walk(node):
        nonlocal conditions
        if isinstance(node, dict):
            if node.get("type", "").endswith(":item") or "name" in node and \
                    str(node.get("type", "")).endswith("item"):
                ref, status = map_ref(node.get("name", ""), mod_id, source_ns)
                drops.append({"item": ref, "unresolved": status in
                              ("unresolved", "foreign", "bare")})
            if "conditions" in node:
                conditions += len(node["conditions"]) if isinstance(
                    node["conditions"], list) else 1
            for v in node.values():
                walk(v)
        elif isinstance(node, list):
            for v in node:
                walk(v)

    walk(d)
    return {"id": lid, "type": d.get("type", ""), "drops": drops,
            "conditions_dropped": conditions,
            "notes": (["loot conditions/functions are NOT converted; "
                       "drops are unconditional until ported by hand"]
                      if conditions else [])}


def convert_tag(tid: str, d: dict, mod_id: str, source_ns: str) -> dict:
    values, unresolved = [], []
    for v in d.get("values") or []:
        ref = v.get("id") if isinstance(v, dict) else v
        if not isinstance(ref, str):
            continue
        if ref.startswith("#"):
            values.append(ref)
            continue
        new, status = map_ref(ref, mod_id, source_ns)
        if status in ("unresolved", "foreign", "bare"):
            unresolved.append(ref)
        values.append(new)
    return {"id": tid, "replace": bool(d.get("replace", False)),
            "values": values, "unresolved_refs": unresolved}


# --------------------------------------------------------------------------
# Whole-jar analysis
# --------------------------------------------------------------------------

def analyze(jar: Jar) -> dict:
    manifest = detect_manifest(jar)
    mod_id, source_ns = manifest["id"], manifest["id"]
    names = sorted(jar.entries)
    buckets: Counter = Counter()
    recipes, loot, tags = [], [], []
    textures, models, blockstates, lang_names = [], [], [], {}
    other_data: list[str] = []
    blocks: dict[str, dict] = {}
    items: dict[str, dict] = {}

    def note_block(path_id, source, name=""):
        pid = sanitize_path_id(path_id)
        blocks.setdefault(pid, {"id": f"{mod_id}:{pid}", "path": pid,
                                "name": name or titleize(pid),
                                "sources": []})["sources"].append(source)

    def note_item(path_id, source, name=""):
        pid = sanitize_path_id(path_id)
        if pid in blocks:
            return
        items.setdefault(pid, {"id": f"{mod_id}:{pid}", "path": pid,
                               "name": name or titleize(pid),
                               "sources": []})["sources"].append(source)

    for name in names:
        parts = name.split("/")
        if name.endswith(".class"):
            buckets["classes"] += 1
            continue
        if len(parts) >= 4 and parts[0] == "data":
            ns, kind = parts[1], parts[2]
            stem = "/".join(parts[3:]).rsplit(".", 1)[0]
            d = jar.json(name) if name.endswith(".json") else None
            if kind in ("recipes", "recipe") and isinstance(d, dict):
                recipes.append(convert_recipe(f"{ns}:{stem}", d, mod_id, source_ns))
                buckets["recipes"] += 1
            elif kind in ("loot_tables", "loot_table") and isinstance(d, dict):
                loot.append(convert_loot(f"{ns}:{stem}", d, mod_id, source_ns))
                buckets["loot_tables"] += 1
                if "/blocks/" in name or stem.startswith("blocks/"):
                    note_block(stem.split("/")[-1], "loot_table")
            elif kind == "tags" and isinstance(d, dict):
                tags.append(convert_tag(f"{ns}:{stem}", d, mod_id, source_ns))
                buckets["tags"] += 1
            else:
                buckets[f"data/{kind}"] += 1
                other_data.append(name)
            continue
        if len(parts) >= 4 and parts[0] == "assets":
            ns, kind = parts[1], parts[2]
            if kind == "textures" and name.endswith(".png"):
                textures.append({"path": name, "bytes": len(jar.entries[name]),
                                 "sha256": hashlib.sha256(
                                     jar.entries[name]).hexdigest()})
                buckets["textures"] += 1
            elif kind == "models":
                models.append(name)
                buckets["models"] += 1
                if "/block/" in name:
                    note_block(Path(name).stem, "block_model")
                elif "/item/" in name:
                    note_item(Path(name).stem, "item_model")
            elif kind == "blockstates":
                blockstates.append(name)
                buckets["blockstates"] += 1
                note_block(Path(name).stem, "blockstate")
            elif kind == "lang" and name.endswith(".json"):
                d = jar.json(name) or {}
                if Path(name).stem in ("en_us", "en_gb"):
                    for k, v in d.items():
                        m = re.match(r"^(block|item)\.([^.]+)\.(.+)$", k)
                        if m and isinstance(v, str):
                            lang_names[(m.group(1), m.group(3))] = v
                buckets["lang"] += 1
            else:
                buckets[f"assets/{kind}"] += 1
            continue
        buckets["other_files"] += 1

    for (kind, path_id), disp in lang_names.items():
        (note_block if kind == "block" else note_item)(path_id, "lang", disp)
    for r in recipes:  # recipe outputs in own namespace are content too
        if r["output"].startswith(mod_id + ":"):
            pid = r["output"].split(":", 1)[1]
            if pid not in blocks and pid not in items:
                note_item(pid, "recipe_output")
    for lt in loot:
        for drop in lt["drops"]:
            if drop["item"].startswith(mod_id + ":"):
                pid = drop["item"].split(":", 1)[1]
                if pid not in blocks and pid not in items:
                    note_item(pid, "loot_drop")

    code = scan_classes(jar, source_ns)
    for nsid in code["namespaced_ids_in_code"]:
        ns, path = nsid.split(":", 1)
        if ns == source_ns and "/" not in path:
            pid = sanitize_path_id(path)
            if pid not in blocks and pid not in items:
                note_item(pid, "code_string_id (block or item unknown)")

    # Behaviour specs: class names are the spec we can honestly extract.
    behaviours = []
    for cn in code["class_names"]:
        leaf = cn.split("/")[-1]
        kind = next((k for k in ("BlockEntity", "Block", "Item", "Entity",
                                 "Screen", "Menu", "Recipe", "Feature",
                                 "Biome", "Effect", "Enchantment", "Mixin",
                                 "Packet", "Command", "Event")
                     if leaf.endswith(k) or k in leaf), "class")
        behaviours.append({"class": cn, "kind_hint": kind})

    report = {
        "tool": "argutara-mod-converter", "tool_version": TOOL_VERSION,
        "source": {"file": jar.path.name, "bytes": jar.path.stat().st_size,
                   "sha256": hashlib.sha256(jar.path.read_bytes()).hexdigest(),
                   "entries": len(names), "skipped_entries": jar.skipped},
        "manifest": manifest,
        "honest_contract": "This jar does NOT run unmodified in Argutara. "
                           "Data converts; Java behaviour must be rewritten "
                           "in sandboxed Lua (see AGENT_PORTING.md).",
        "buckets": dict(sorted(buckets.items())),
        "content": {"blocks": sorted(blocks.values(), key=lambda b: b["id"]),
                    "items": sorted(items.values(), key=lambda b: b["id"])},
        "recipes": recipes, "loot": loot, "tags": tags,
        "textures": textures, "models": models, "blockstates": blockstates,
        "other_data_files": other_data,
        "code": code, "behaviours": behaviours,
    }
    report["scores"] = score(report)
    return report


def score(r: dict) -> dict:
    """Transparent unit weighting; formula printed in the report card."""
    auto = semi = manual = 0.0
    for rec in r["recipes"]:
        if rec["unresolved_refs"] or rec["output_unresolved"] or rec["notes"]:
            semi += 1
        else:
            auto += 1
    auto += len(r["loot"]) + len(r["tags"])          # direct-converted JSON
    semi += 0.5 * len(r["textures"])                 # listed, art not copied
    semi += len(r["content"]["blocks"]) + len(r["content"]["items"])
    semi += 0.25 * len(r["code"]["api_refs_mapped"])
    manual += 0.25 * len(r["code"]["api_refs_unmapped"])
    manual += len(r["code"]["class_names"])          # behaviour rewrite
    manual += len(r["other_data_files"])             # advancements/worldgen/...
    total = auto + semi + manual
    if total == 0:
        return {"auto_pct": 0.0, "semi_pct": 0.0, "manual_pct": 100.0,
                "units": {"auto": 0, "semi": 0, "manual": 0},
                "formula": "nothing convertible found"}
    pct = lambda x: round(100.0 * x / total, 1)  # noqa: E731
    a, s = pct(auto), pct(semi)
    return {"auto_pct": a, "semi_pct": s,
            "manual_pct": round(100.0 - a - s, 1),
            "units": {"auto": auto, "semi": semi, "manual": manual},
            "formula": "auto=clean recipes+loot+tags; semi=flagged recipes"
                       "+0.5/texture+1/inferred block-or-item"
                       "+0.25/mapped API; manual=1/class+1/other-data-file"
                       "+0.25/unmapped API"}


# --------------------------------------------------------------------------
# Emission: mod folder + Lua stub + report card + AGENT_PORTING.md
# --------------------------------------------------------------------------

def lua_str(s: str) -> str:
    return '"' + str(s).replace("\\", "\\\\").replace('"', '\\"') \
        .replace("\n", " ") + '"'


def emit_lua(r: dict) -> str:
    m = r["manifest"]
    lines = [
        f"-- {m['name']} ({m['id']}) -- converted stub, NOT the original mod.",
        f"-- Source: {r['source']['file']} ({m['loader']}). Java behaviour was",
        "-- not translated; see AGENT_PORTING.md for what to rewrite here.",
        "-- Sandbox: no io/os/require/network. Hooks: " + ", ".join(HOOKS) + ".",
        f"local mod_id = {lua_str(m['id'])}",
        "",
    ]
    for b in r["content"]["blocks"]:
        lines += [
            f"-- inferred from: {', '.join(sorted(set(b['sources'])))}",
            "argutus.register_block({",
            f"  id = mod_id .. {lua_str(':' + b['path'])},",
            f"  name = {lua_str(b['name'])},",
            "  hardness = 1.5, -- TODO tune (not recoverable from data)",
            f"  drops = mod_id .. {lua_str(':' + b['path'])},",
            "  -- texture = \"stone\", color = \"#888888\", light_level = 0,",
            "})", "",
        ]
    for it in r["content"]["items"]:
        lines += [
            f"-- inferred from: {', '.join(sorted(set(it['sources'])))}",
            "argutus.register_item({",
            f"  id = mod_id .. {lua_str(':' + it['path'])},",
            f"  name = {lua_str(it['name'])},",
            "  max_stack = 64, -- TODO tune; food/damage if edible/weapon",
            "})", "",
        ]
    known = {c["id"] for c in r["content"]["blocks"] + r["content"]["items"]}
    for rec in r["recipes"]:
        refs = set(rec["ingredients"]) | {rec["output"]}
        resolvable = all(x in known or x.startswith("argutus:")
                         for x in refs) and not rec["unresolved_refs"]
        if not resolvable:
            lines.append(f"-- TODO recipe {rec['source_id']} skipped: "
                         f"unresolved {rec['unresolved_refs'] or sorted(refs - known)}"
                         " (see data/recipes.json)")
            continue
        ings = ", ".join(f"[{lua_str(k)}] = {v}"
                         for k, v in rec["ingredients"].items())
        lines += [
            "argutus.register_recipe({",
            f"  id = {lua_str(rec['id'])},",
            f"  output = {lua_str(rec['output'])},",
            f"  output_count = {rec['output_count']},",
            f"  ingredients = {{{ings}}},",
            f"  bench = {'true' if rec['bench'] else 'false'},"
            f" furnace = {'true' if rec['furnace'] else 'false'},",
            "})", "",
        ]
    lines += [
        "-- Behaviour TODOs (from class scan; implement as hooks):",
    ]
    for b in r["behaviours"][:40]:
        lines.append(f"--   {b['class']}  [{b['kind_hint']}]")
    lines += [
        "-- Example hook (uncomment + adapt):",
        "-- argutus.on(\"block_break\", function(ev)",
        "--   if ev.block_id == mod_id .. \":example\" then",
        "--     argutus.log(\"broken\")",
        "--   end",
        "--   return true -- false cancels the break",
        "-- end)",
        f"argutus.log({lua_str(m['id'] + ' converted stub loaded')})",
        "",
    ]
    return "\n".join(lines)


def report_md(r: dict) -> str:
    m, s = r["manifest"], r["scores"]
    out = [
        f"# Conversion report: {m['name']} (`{m['id']}`)", "",
        f"> {r['honest_contract']}", "",
        f"- Source: `{r['source']['file']}` ({r['source']['bytes']} bytes, "
        f"sha256 `{r['source']['sha256'][:16]}...`, loader: {m['loader']}, "
        f"version {m['version']})",
        f"- **Auto {s['auto_pct']}% / Semi {s['semi_pct']}% / "
        f"Manual {s['manual_pct']}%** (units {s['units']})",
        f"- Formula: {s['formula']}", "",
        "## What was found", "",
        "| bucket | count |", "|---|---|",
    ]
    out += [f"| {k} | {v} |" for k, v in r["buckets"].items()]
    out += [
        "", "## What converted", "",
        f"- Recipes: {len(r['recipes'])} -> `data/recipes.json` "
        f"({sum(1 for x in r['recipes'] if x['unresolved_refs'])} with "
        "unresolved refs, flagged inline)",
        f"- Loot tables: {len(r['loot'])} -> `data/loot.json` "
        "(conditions dropped + counted, never silently)",
        f"- Tags: {len(r['tags'])} -> `data/tags.json`",
        f"- Blocks inferred: {len(r['content']['blocks'])}, items inferred: "
        f"{len(r['content']['items'])} -> `main.lua` register_* stub",
        f"- Textures: {len(r['textures'])} listed in `data/textures.json` "
        "(art NOT copied -- licence; redraw or license it yourself)",
        f"- Classes scanned: {r['code']['class_count']} "
        f"({r['code']['parse_modes']}); API refs mapped "
        f"{len(r['code']['api_refs_mapped'])}, unmapped "
        f"{len(r['code']['api_refs_unmapped'])} -> `AGENT_PORTING.md`",
        "", "## Install / verify", "",
        "1. Copy this folder to `user://mods/" + m["id"] + "/`.",
        "2. `python3 tools/mod_converter.py validate <folder>` (sandbox test).",
        "3. Launch Argutara; check the Lua-mods chat line + craft/place test.",
        "4. Optional engine gate: `godot --headless --path godot -- --selftest`"
        " (hook note only; converter never launches the game).",
        "",
    ]
    if r["source"]["skipped_entries"]:
        out += ["## Skipped entries (size cap)", ""] + \
               [f"- {x}" for x in r["source"]["skipped_entries"]] + [""]
    return "\n".join(out)


def agent_porting_md(r: dict) -> str:
    m = r["manifest"]
    out = [
        f"# AGENT_PORTING: {m['name']} (`{m['id']}`) -> Argutara", "",
        "You are porting behaviour, not translating bytecode. The jar does",
        "not run unmodified; nothing here was decompiled. Specs below come",
        "from names, data files, and constant-pool API references only --",
        "verify every behaviour against the original mod's docs/play.", "",
        "## Lua API equivalents (real surface, lua_mods.gd)", "",
        "| Java / loader concept | Argutara Lua |", "|---|---|",
        "| Registry.register / DeferredRegister | "
        "`argutus.register_block/item/recipe({...})` |",
        "| Block properties | `register_block{id,name,hardness,light_level,"
        "texture,color,drops,drops_count}` |",
        "| Item properties | `register_item{id,name,max_stack,food,damage,"
        "texture,color}` |",
        "| Recipe | `register_recipe{id,output,output_count,ingredients,"
        "bench,furnace}` (ingredients: list, {id,count} list, or id->count) |",
        "| Events | `argutus.on(event, fn)` -- " + ", ".join(HOOKS) +
        "; block_break/block_place/player_chat cancellable (return false) |",
        "| Commands | `argutus.register_command(name, fn)` |",
        "| Logging | `argutus.log(msg)` |",
        "| Files/network/threads/reflection | forbidden sentinels; redesign |",
        "| Entities/models/GUI/particles/sounds/worldgen | NO API yet; spec "
        "in docs/MODDING_EASY.md, do not fake it |",
        "", "Lua subset limits: no metatables/coroutines/goto/varargs/"
        "colon-methods/bitwise; quota-bounded; ids must be in your own "
        f"namespace (`{m['id']}:...`), vanilla is `argutus:<slug>`. First 12 "
        "mod blocks (id-sorted, all mods) get byte slots, rest are save-safe "
        "placeholders (byte 255 + sidecar id) -- still placeable/droppable.",
        "", "## Mapped API references (semi: hook exists, rewrite logic)", "",
    ]
    out += [f"- `{x['ref']}` x{x['uses']} -> {x['lua_equivalent']}"
            for x in r["code"]["api_refs_mapped"]] or ["- (none)"]
    out += ["", "## Unmapped API references (manual / no equivalent)", ""]
    out += [f"- `{x['ref']}` x{x['uses']}" +
            (f" -- {x['lua_equivalent']}" if x["lua_equivalent"] else "")
            for x in r["code"]["api_refs_unmapped"]] or ["- (none)"]
    out += ["", "## Behaviour specs extracted from names/data", "",
            "Class inventory (kind hint from the name; confirm semantics):", ""]
    out += [f"- `{b['class']}` [{b['kind_hint']}]" for b in r["behaviours"]] \
        or ["- (no classes: data/resource pack)"]
    if r["code"]["method_hints"]:
        out += ["", "Method-name hints from constant pools: " +
                ", ".join(f"`{x}`" for x in r["code"]["method_hints"])]
    out += ["", "Content to re-create (stub already registers these):", ""]
    out += [f"- block `{b['id']}` \"{b['name']}\" "
            f"(from {', '.join(sorted(set(b['sources'])))})"
            for b in r["content"]["blocks"]]
    out += [f"- item `{i['id']}` \"{i['name']}\" "
            f"(from {', '.join(sorted(set(i['sources'])))})"
            for i in r["content"]["items"]]
    unresolved = sorted({u for rec in r["recipes"]
                         for u in rec["unresolved_refs"]})
    if unresolved:
        out += ["", "Unresolved recipe refs (map to argutus: slugs, expand "
                "tags, or register the missing content):"] + \
               [f"- `{u}`" for u in unresolved]
    if r["other_data_files"]:
        out += ["", "Other data files NOT converted (advancements/worldgen/"
                "functions/structures...):"] + \
               [f"- `{x}`" for x in r["other_data_files"][:100]]
    out += [
        "", "## Test checklist", "",
        "- [ ] `mod_converter.py validate <folder>` passes (sandbox test)",
        "- [ ] Every register_* id is in-namespace, unique, name present",
        "- [ ] Every recipe output/ingredient resolves (own id or argutus:)",
        "- [ ] In game: block placeable, break drops the right item",
        "- [ ] In game: each recipe craftable (bench/furnace as flagged)",
        "- [ ] Hooks: break/place/chat cancellation tested both ways",
        "- [ ] Save + reload: mod content survives (placeholder sidecar)",
        "- [ ] Remove mod, load save: named placeholders, no silent swap",
        "- [ ] Multiplayer: peer without the mod gets required-mod warning",
        "", "## Sandbox verification steps", "",
        "1. `python3 tools/mod_converter.py validate <folder> --json` -- "
        "manifest shape, Lua forbidden-global scan, register-id audit, "
        "recipe-ref resolution, data JSON parse, relay-cap report.",
        "2. Copy to `user://mods/" + m["id"] + "/`, launch Argutara, read "
        "the Lua-mods load line; a faulting mod is quarantined after "
        "5 consecutive hook faults, others keep running.",
        "3. Optional engine selftest hook (not run by the converter): "
        "`godot --headless --path godot -- --selftest` exercises "
        "LuaMods.selftest() incl. registry allocation/placeholders.",
        "4. Relay publish is data-tier only today (mod.toml + data/*."
        "toml|json|txt|md, 512 KiB total, hash-verified); main.lua does "
        "NOT install from a relay listing -- ship code mods manually "
        "until the sandboxed-runtime relay tier lands.",
        "",
    ]
    return "\n".join(out)


def convert(path: Path, out_root: Path) -> dict:
    jar = Jar(path)
    r = analyze(jar)
    m = r["manifest"]
    dest = out_root / m["id"]
    (dest / "data").mkdir(parents=True, exist_ok=True)
    manifest = {"id": m["id"], "name": m["name"], "version": m["version"],
                "api_version": API_VERSION, "side": "both",
                "dependencies": [], "entry": "main.lua",
                "description": (m["description"] or
                                f"Converted from {m['loader']} jar; see "
                                "AGENT_PORTING.md")[:500],
                "converted_from": {"file": r["source"]["file"],
                                   "loader": m["loader"],
                                   "license": m["license"],
                                   "authors": m["authors"]}}
    (dest / "mod.json").write_text(json.dumps(manifest, indent=2) + "\n")
    toml = [f'id = "{m["id"]}"', f'name = "{m["name"]}"',
            f'version = "{m["version"]}"', f"api_version = {API_VERSION}",
            'side = "both"', "dependencies = []", 'entry = "main.lua"',
            "description = " + json.dumps(manifest["description"])]
    (dest / "mod.toml").write_text("\n".join(toml) + "\n")
    (dest / "main.lua").write_text(emit_lua(r))
    for fname, payload in (("recipes.json", r["recipes"]),
                           ("loot.json", r["loot"]),
                           ("tags.json", r["tags"]),
                           ("textures.json", r["textures"])):
        (dest / "data" / fname).write_text(
            json.dumps(payload, indent=2) + "\n")
    (dest / "conversion_report.json").write_text(
        json.dumps(r, indent=2, default=str) + "\n")
    (dest / "conversion_report.md").write_text(report_md(r))
    (dest / "AGENT_PORTING.md").write_text(agent_porting_md(r))
    validation = validate(dest)
    return {"ok": validation["ok"], "mod_id": m["id"], "loader": m["loader"],
            "out_dir": str(dest), "scores": r["scores"],
            "counts": {"blocks": len(r["content"]["blocks"]),
                       "items": len(r["content"]["items"]),
                       "recipes": len(r["recipes"]),
                       "loot": len(r["loot"]), "tags": len(r["tags"]),
                       "textures": len(r["textures"]),
                       "classes": r["code"]["class_count"]},
            "validation": validation,
            "honest_contract": r["honest_contract"]}


# --------------------------------------------------------------------------
# Sandbox validation of an emitted (or hand-written) mod folder
# --------------------------------------------------------------------------

def validate(dest: Path) -> dict:
    errors, warnings = [], []
    if not dest.is_dir():
        return {"ok": False, "errors": [f"not a directory: {dest}"],
                "warnings": []}
    manifest = {}
    if (dest / "mod.json").exists():
        try:
            manifest = json.loads((dest / "mod.json").read_text())
        except Exception as exc:
            errors.append(f"mod.json does not parse: {exc}")
    toml_path = dest / "mod.toml"
    if not toml_path.exists():
        errors.append("mod.toml missing (the real loader reads mod.toml; "
                      "mod.json alone will not load)")
    else:
        toml = parse_mods_toml(toml_path.read_text())
        for k in ("id", "name", "version"):
            if toml.get(k) and manifest.get(k) and \
                    str(toml[k]) != str(manifest[k]):
                errors.append(f"mod.toml/mod.json disagree on {k}")
        manifest = {**toml, **manifest}
    mod_id = str(manifest.get("id", ""))
    if not MOD_ID_RE.match(mod_id):
        errors.append(f"id must match [a-z][a-z0-9_]{{1,31}}, got {mod_id!r}")
    if not VERSION_RE.match(str(manifest.get("version", ""))):
        errors.append(f"version must be x.y.z, got {manifest.get('version')!r}")
    if int(manifest.get("api_version", API_VERSION) or 0) != API_VERSION:
        warnings.append("api_version is not 1 (only version that exists)")

    registered: dict[str, str] = {}
    lua_path = dest / str(manifest.get("entry", "main.lua"))
    if lua_path.exists():
        src = lua_path.read_text()
        if len(src.encode()) > 256 * 1024:
            errors.append("main.lua over the 256 KiB source cap")
        code_only = re.sub(r"--[^\n]*", "", src)
        for bad in ("io", "os", "require", "loadstring", "dofile",
                    "getmetatable", "setmetatable", "debug", "package"):
            if re.search(rf"(?<![\w.]){bad}\s*[.(]", code_only):
                errors.append(f"forbidden sandbox global used: {bad}")
        if re.search(r"\bfunction\s*\([^)]*\.\.\.", code_only):
            errors.append("varargs (...) not in the Lua subset")
        for kind, nsid in re.findall(
                r"register_(block|item|recipe)\s*\(\s*\{[^}]*?"
                r"id\s*=\s*(?:mod_id\s*\.\.\s*)?\"([^\"]+)\"",
                code_only, re.S):
            full = (mod_id + nsid) if nsid.startswith(":") else nsid
            if not full.startswith(mod_id + ":"):
                errors.append(f"register_{kind} id outside namespace: {full}")
            if full in registered:
                errors.append(f"duplicate register id: {full}")
            registered[full] = kind
        for out_ref in re.findall(r"output\s*=\s*\"([^\"]+)\"", code_only):
            if out_ref not in registered and \
                    not out_ref.startswith("argutus:"):
                warnings.append(f"recipe output not registered: {out_ref}")
    else:
        warnings.append("no main.lua (data-only mod; relay-installable tier)")

    data_files, relay_total = [], 0
    for p in sorted(dest.rglob("*")):
        if not p.is_file():
            continue
        rel = str(p.relative_to(dest))
        if p.suffix == ".json":
            try:
                json.loads(p.read_text())
            except Exception as exc:
                errors.append(f"{rel} does not parse: {exc}")
        if rel == "mod.toml" or (rel.startswith("data/") and
                                 p.suffix.lstrip(".") in RELAY_EXTS):
            data_files.append(rel)
            relay_total += p.stat().st_size
            if p.stat().st_size > RELAY_MAX_FILE:
                warnings.append(f"{rel} over relay per-file cap")
    relay_ok = relay_total <= RELAY_MAX_TOTAL and \
        len(data_files) <= RELAY_MAX_FILES
    if not relay_ok:
        warnings.append("data tier over relay caps (512 KiB / 64 files)")
    return {"ok": not errors, "mod_id": mod_id, "errors": errors,
            "warnings": warnings,
            "registered": registered,
            "relay_data_tier": {"files": data_files, "bytes": relay_total,
                                "within_caps": relay_ok,
                                "note": "main.lua never installs from relay"},
            "godot_selftest_hook": "optional, not run here: "
                                   "godot --headless --path godot -- "
                                   "--selftest (LuaMods.selftest)"}


# --------------------------------------------------------------------------
# CLI + agent (JSON-lines) surface
# --------------------------------------------------------------------------

def run_op(op: dict) -> dict:
    try:
        kind = op.get("op", "convert")
        if kind == "convert":
            return convert(Path(op["path"]), Path(op.get("out", "converted-mods")))
        if kind == "analyze":
            r = analyze(Jar(Path(op["path"])))
            return {"ok": True, "report": r}
        if kind == "validate":
            return validate(Path(op["path"]))
        if kind == "batch":
            return batch(Path(op["dir"]), Path(op.get("out", "converted-mods")))
        return {"ok": False, "error": f"unknown op {kind!r}"}
    except Exception as exc:
        return {"ok": False, "error": f"{type(exc).__name__}: {exc}"}


def batch(src_dir: Path, out_root: Path) -> dict:
    jars = sorted(p for p in src_dir.iterdir()
                  if p.suffix.lower() in (".jar", ".zip"))
    results = [run_op({"op": "convert", "path": str(p), "out": str(out_root)})
               for p in jars]
    return {"ok": all(r["ok"] for r in results), "count": len(results),
            "results": results}


def agent_loop() -> int:
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            op = json.loads(line)
        except Exception as exc:
            print(json.dumps({"ok": False, "error": f"bad JSON: {exc}"}),
                  flush=True)
            continue
        print(json.dumps(run_op(op), default=str), flush=True)
    return 0


def main(argv=None) -> int:
    argv = list(sys.argv[1:] if argv is None else argv)
    # Drag-and-drop equivalent: bare jar/zip paths mean convert.
    if argv and argv[0].lower().endswith((".jar", ".zip")):
        argv = ["convert"] + argv
    ap = argparse.ArgumentParser(
        prog="mod_converter.py",
        description="Forge/Fabric jar -> Argutara mod folder + porting "
                    "report. No jar runs unmodified; data converts, "
                    "behaviour is reported for rewrite in Lua.")
    sub = ap.add_subparsers(dest="cmd")
    for name in ("convert", "analyze", "validate"):
        p = sub.add_parser(name)
        p.add_argument("paths", nargs="*",
                       help="jar/zip file(s), or mod dir for validate; "
                            "'-' reads a JSON op from stdin")
        p.add_argument("--out", default="converted-mods")
        p.add_argument("--batch", metavar="DIR",
                       help="convert every .jar/.zip in DIR")
        p.add_argument("--json", action="store_true")
    sub.add_parser("agent", help="JSON-lines stdin/stdout agent API")
    args = ap.parse_args(argv)
    if args.cmd in (None, "agent"):
        return agent_loop() if args.cmd == "agent" else (ap.print_help() or 2)

    if args.paths == ["-"]:  # stdin JSON mode for a single op
        op = json.loads(sys.stdin.read() or "{}")
        op.setdefault("op", args.cmd)
        result = run_op(op)
        print(json.dumps(result, indent=2, default=str))
        return 0 if result["ok"] else 1
    if args.batch:
        result = batch(Path(args.batch), Path(args.out))
        print(json.dumps(result, indent=2, default=str) if args.json else
              "\n".join(_human(r) for r in result["results"]))
        return 0 if result["ok"] else 1
    if not args.paths:
        ap.error(f"{args.cmd} needs a path (or --batch DIR, or '-')")
    results = []
    for path in args.paths:
        op = {"op": args.cmd, "path": path, "out": args.out}
        results.append(run_op(op))
    if args.json:
        print(json.dumps(results[0] if len(results) == 1 else results,
                         indent=2, default=str))
    else:
        for r in results:
            print(_human(r))
    return 0 if all(r["ok"] for r in results) else 1


def _human(r: dict) -> str:
    if not r.get("ok") and "error" in r:
        return f"ERROR: {r['error']}"
    if "scores" in r:
        s = r["scores"]
        return (f"{r['mod_id']} ({r['loader']}) -> {r['out_dir']}\n"
                f"  auto {s['auto_pct']}% / semi {s['semi_pct']}% / "
                f"manual {s['manual_pct']}%  counts {r['counts']}\n"
                f"  validation ok={r['validation']['ok']} "
                f"errors={r['validation']['errors']} "
                f"warnings={r['validation']['warnings']}\n"
                f"  {r['honest_contract']}")
    if "report" in r:
        rep, s = r["report"], r["report"]["scores"]
        return (f"{rep['manifest']['id']} ({rep['manifest']['loader']}): "
                f"auto {s['auto_pct']}% / semi {s['semi_pct']}% / "
                f"manual {s['manual_pct']}%  buckets {rep['buckets']}")
    return json.dumps(r, indent=2, default=str)


if __name__ == "__main__":
    raise SystemExit(main())
