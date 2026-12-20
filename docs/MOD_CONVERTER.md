# Mod converter: Forge/Fabric jar -> Argutara mod

`tools/mod_converter.py` (Python 3, stdlib only). Drag-and-drop equivalent:
name the file, get a mod folder plus an honest report card.

```
python3 tools/mod_converter.py convert <jar|zip> [more...] [--out DIR] [--json]
python3 tools/mod_converter.py convert --batch DIR [--out DIR] [--json]
python3 tools/mod_converter.py analyze <jar|zip> [--json]   # report only
python3 tools/mod_converter.py validate <mod-dir> [--json]  # sandbox test
python3 tools/mod_converter.py <jar|zip>                    # = convert
echo '{"op":"convert","path":"x.jar","out":"mods"}' | \
  python3 tools/mod_converter.py agent                      # JSON-lines API
```

Agent API: one JSON object per line on stdin, one per line out.
Ops: `convert {path,out?}`, `analyze {path}`, `validate {path}`,
`batch {dir,out?}`. Every result is `{"ok": bool, ...}`; `--json` on the
CLI prints the same objects. `convert -` reads a single JSON op from stdin.

## The honest contract

**No arbitrary jar runs unmodified in Argutara, and this tool never claims
otherwise.** Java bytecode is not executed, decompiled, or translated.
Class files are read only for constant-pool strings (API references,
namespaced ids, method-name hints) — that is the behaviour *spec*, not the
behaviour. Three tiers, and the report card scores each jar across them:

| tier | what | how |
|---|---|---|
| **auto** | data pack: recipes, loot tables, tags | direct-converted to `data/*.json` in Argutara shape |
| **semi** | content identity: blocks/items from lang files, models, blockstates, loot, recipe outputs, code id strings; textures; mapped APIs | inferred `register_block/item/recipe` Lua stub + texture inventory; needs tuning |
| **manual** | Java behaviour: block entities, entities, GUIs, renderers, mixins, networking, worldgen code, advancements/functions | listed in `AGENT_PORTING.md` with Lua equivalents where they exist and "no API yet" where they don't |

Score formula (printed in every report, no black box): auto = clean
recipes + loot + tags; semi = flagged recipes + 0.5/texture + 1/inferred
block-or-item + 0.25/mapped API ref; manual = 1/class + 1/other-data-file
+ 0.25/unmapped API ref. A pure data pack scores ~100% auto. A big
code mod scores mostly manual — that is the truth, not a bug.

## What it reads

- Manifests: `fabric.mod.json`, `quilt.mod.json`,
  `META-INF/mods.toml` (Forge), `META-INF/neoforge.mods.toml`,
  `pack.mcmeta` (data/resource packs).
- `data/<ns>/recipes|loot_tables|tags/**.json` — shaped/shapeless/
  smelting-family/stonecutting recipes (pattern counts, bench/furnace
  flags), loot drops (conditions are dropped **and counted**, never
  silently), tag values. `minecraft:<id>` refs map to `argutus:<slug>`
  only where the slug is known to exist in `main.gd`'s `ITEM_NAMES`
  (e.g. `iron_ingot -> argutus:graveiron_ingot`); unknown refs stay
  `minecraft:*` and are flagged unresolved instead of guessed. Tag
  ingredients (`#c:ingots`) are flagged for expansion from `data/tags.json`.
- `assets/<ns>/lang/en_us.json`, `models/`, `blockstates/` — content
  identity + display names.
- `assets/<ns>/textures/**/*.png` — **listed** in `data/textures.json`
  (path, size, sha256). Art is never extracted: licence. Redraw it, or
  license it yourself. Same reason models/sounds are inventoried, not copied.
- `*.class` — constant-pool Utf8 scan (proper CP parser; strings fallback
  for obfuscated/truncated files, mode reported). API refs are matched
  against a mapping table (`Registry -> register_*`, `BlockEntity -> no
  API yet`, `Mixin -> no equivalent, redesign as hooks`, ...).

Safety: entries are never extracted to disk (zip-slip impossible), entry/
total size caps guard against zip bombs, skipped entries are reported.

## What it emits (`<out>/<mod-id>/`, install = copy to `user://mods/<id>/`)

- `mod.toml` — the manifest the real loader reads (`lua_mods.gd`).
- `mod.json` — same manifest as JSON for tooling/agents, plus
  `converted_from` provenance (source file, loader, licence, authors).
- `main.lua` — stub in the sandboxed Lua subset using the real
  `argutus.register_block/item/recipe` patterns; only recipes whose refs
  all resolve are emitted live, the rest are `-- TODO` comments with the
  unresolved refs named. Behaviour TODOs list every class found.
- `data/recipes.json`, `data/loot.json`, `data/tags.json`,
  `data/textures.json`.
- `conversion_report.json` / `.md` — report card (auto/semi/manual %,
  buckets, counts, install/verify steps).
- `AGENT_PORTING.md` — the hand-off brief for a human or agent doing the
  manual tier: unmapped APIs, behaviour specs from names/data, Lua API
  equivalents table, test checklist, sandbox verification steps.

Remember the registry reality the stub lands in (docs/MODDING.md): first
12 mod blocks across all mods (id-sorted) get real byte slots, the rest
are save-safe placeholders; removing a mod leaves named placeholders,
never silently swapped content.

## Sandbox test (`validate`)

Structure validation of an emitted or hand-written mod folder: manifest
shape (`id` regex, `x.y.z` version, mod.toml/mod.json agreement — mod.json
alone does **not** load), Lua source cap, forbidden-global scan
(`io/os/require/...` raise in the sandbox), varargs check, register-id
audit (in-namespace, unique), recipe-output resolution warnings, data
JSON parse, and a relay data-tier cap report (512 KiB / 64 files,
`main.lua` never installs from a relay listing). `convert` runs it on
every emitted folder and folds the result into its JSON.

Optional engine gate (hook note only — the converter never launches the
game): `godot --headless --path godot -- --selftest` exercises
`LuaMods.selftest()`, including registry allocation and placeholders.
Then copy to `user://mods/<id>/`, launch, and do the place/break/craft/
save-reload checks in `AGENT_PORTING.md`.

## Licence

Converted data is derived from the source jar. Redistribute a conversion
only if the source mod's licence allows it; the report carries the
declared licence/authors so that decision is informed, not assumed.
