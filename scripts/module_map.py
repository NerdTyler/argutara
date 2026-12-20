#!/usr/bin/env python3
"""Generate docs/MODULE_MAP.md from the code (stdlib only).

The map answers, for every godot/scripts/*.gd module: what it is for,
whether a player can actually reach it (live) or it is only
instantiated/persisted/selftested (state-only / selftest-only), which
save-file section it owns, and which chat commands reach it.

Classification is evidence-based, from call sites in the integrator
files — main.gd plus any wiring_*.gd that main.gd actually preloads
(a wiring file main.gd does not preload yet wires nothing) —
excluding selftest functions and the save/load header code:

  live           called from gameplay/UI/command code in an
                 integrator file, beyond selftest + save/load
  state-only     instantiated in main.gd, persisted in the save file,
                 and selftested, but no gameplay/UI/command call
                 site: players cannot reach it yet (module-only)
  selftest-only  preloaded and selftested, never instantiated live
  orphaned       not preloaded by main.gd at all

Usage:
  python3 scripts/module_map.py           # rewrite docs/MODULE_MAP.md
  python3 scripts/module_map.py --check   # fail if map misses a module
"""
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "godot" / "scripts"
OUT = ROOT / "docs" / "MODULE_MAP.md"

SAVE_OVERRIDES = {
    "main": "whole file (`# …` header lines + edit lines)",
    "gear_systems": "`# armor …` lines (`Gear.save_lines`)",
    "inventory_mouse": "`# item` / `# hotbar` totals (cursor folded in)",
    "lua_mods": "`# modalloc` / `# modblock` lines",
    "stability_systems": "sidecar `.sha256` + `.bak1`/stamped backups",
    "argutus_systems": "none in world save (in-memory; see FEDERATION)",
    "claim_protection": "`# claims {json}`",
    "federation_sync": "`# federation_sync {json}`",
}
PURPOSE_OVERRIDES = {
    "main": "The game: world streaming/meshing, player, UI/menus, "
            "multiplayer, save/load, chat commands, selftest gate; "
            "integrator file that preloads every other module",
    "wiring_a": "Lane A live-wiring glue: citizen schedule bodies, "
                "flora worldgen, es/zh UI localization, tutorial HUD, "
                "biome ambience audio (docs/WIRING_A.md)",
    "bukkit_shim": "Bukkit/Spigot plugin API shim for imported server "
                   "plugins; honest stubs, never fake success "
                   "(docs/SERVER_IMPORT.md)",
    "accessibility_audit": "Accessibility audit: colorblind palettes, "
                           "WCAG contrast checks, remapping presets, "
                           "font scaling (docs/ACCESSIBILITY_AUDIT.md)",
    "music_discs": "Music disc catalog/playback state with federation "
                   "sync serialization (docs/MUSIC_DISCS.md)",
    "claim_protection": "Faction claim protection & player land claims: "
                        "edit authorization, claim create/release, map "
                        "overlay (docs/CLAIM_PROTECTION.md)",
    "world_life": "World life: river carving from region hydrology, "
                  "villager bodies/dialogue, synth ambience loops "
                  "(docs/WORLD_LIFE.md)",
}
NON_LIVE_FUNCS = re.compile(
    r"selftest|_write_save_header|^save_world$|^load_world$|"
    r"write_save_sidecar|pump_save_job|_finish_save_job")
NON_LIVE_METHODS = {"selftest", "new", "to_dict", "from_dict"}
CALL_RE = re.compile(r"\b(\w+)\.(\w+)\s*\(")


def preloads(text):
    """alias -> module stem for `const Alias := preload(...)` lines."""
    return dict(re.findall(
        r'const\s+(\w+)\s*:?=\s*preload\("res://scripts/(\w+)\.gd"\)', text))


def func_ranges(text):
    lines = text.splitlines()
    starts = [(m.group(1), i) for i, line in enumerate(lines)
              if (m := re.match(r"func\s+(\w+)", line))]
    return [(name, start,
             starts[i + 1][1] if i + 1 < len(starts) else len(lines))
            for i, (name, start) in enumerate(starts)]


def all_calls(text, ranges):
    """[(ident, method, enclosing_func)] for every ident.method( call."""
    out = []
    func_at = {}
    for name, start, end in ranges:
        for i in range(start, end):
            func_at[i] = name
    for i, line in enumerate(text.splitlines()):
        for ident, method in CALL_RE.findall(line):
            out.append((ident, method, func_at.get(i, "<top-level>")))
    return out


def instances(text, alias):
    # var name only: `var x: Dictionary = Alias.new().method()` must
    # not capture the type name as an instance variable.
    pat = re.compile(r"(?:var\s+)?(\w+)\s*(?::\s*[\w\[\]]+)?"
                     r"\s*(?::=|=)\s*" + alias + r"\.new\(\)(?!\.)")
    return {m.group(1) for line in text.splitlines()
            if alias in line for m in [pat.search(line)] if m}


def header_purpose(text, stem):
    if stem in PURPOSE_OVERRIDES:
        return PURPOSE_OVERRIDES[stem]
    block = []
    for line in text.splitlines()[:45]:
        s = line.strip()
        if s.startswith("#"):
            s = s.lstrip("#").strip()
            if s and "SPDX" not in s:
                block.append(s)
            elif block:
                break
        elif block:
            break
    purpose = re.sub(r"\s+", " ", " ".join(block)).strip()
    # Strip lane/branch bookkeeping, keep the description.
    purpose = re.sub(r"^Lane \w+ live wiring \([^)]*\):\s*", "", purpose)
    purpose = re.sub(r"^Argutara\s*[—-]\s*[^:]{0,60}?(Module|module)"
                     r"\s*(\([^)]*\))?\s*[:—-]?\s*", "", purpose)
    purpose = re.sub(r"\s*\((Round|Lane|Remaining Lane|contrib)[^)]*\)",
                     "", purpose)
    purpose = re.sub(r":?\s*[Ss]tandalone, main\.gd-free[^.]*\.", ".",
                     purpose)
    purpose = re.sub(r"\s*License: MIT[^.]*\.", "", purpose)
    purpose = re.sub(r"\s*MIT License[^.]*\.", "", purpose)
    purpose = re.sub(r"\s*Clean-room, MIT-licensed[^.]*\.", "", purpose)
    purpose = re.sub(r"\s*Co-author credit:[^.]*\.", "", purpose)
    # Stale wiring claims in headers: the Status column is the truth.
    purpose = re.sub(r"\s*Nothing here is wired[^.]*\.", "", purpose)
    purpose = re.sub(r"^Argutara\s*[—-]\s*", "", purpose)
    purpose = re.sub(r"^(Round|Remaining Lane) \d+, Lane \d+:\s*",
                     "", purpose)
    purpose = re.sub(r"^Argutara (Round|Remaining Lane) \d+, Lane \d+"
                     r"\s*[—-]\s*", "", purpose)
    purpose = re.sub(r"\s+", " ", purpose).strip(" .") + (
        "." if purpose else "")
    if len(purpose) > 190:
        purpose = purpose[:187].rsplit(" ", 1)[0] + "…"
    return purpose or "(no header comment; see module doc)"


def command_map(main_text, ranges):
    """cmd -> body text from run_command/run_systems_command arms,
    with delegated run_*_command/sys_*_command bodies merged in."""
    lines = main_text.splitlines()
    bodies = {name: "\n".join(lines[s:e]) for name, s, e in ranges}
    cmds = {}
    for fn in ("run_command", "run_systems_command"):
        # Arm boundaries: next quoted label or the `_:` fallback
        # (otherwise the last quoted arm swallows the rest).
        for arm in re.split(r'\n\t\t(?="|_\s*:)', bodies.get(fn, "")):
            m = re.match(r'\s*((?:"\w+"\s*,?\s*)+):', arm)
            if not m:
                continue
            labels = re.findall(r'"(\w+)"', m.group(1))
            # Group arm with a nested match: attribute per sub-arm,
            # not the whole group body to every label in it.
            subs = re.split(r'\n\t\t\t\t(?=")', arm)
            sub_map = {}
            for sub in subs[1:]:
                sm = re.match(r'\s*"\w+"\s*:', sub)
                if sm:
                    sub_map[re.findall(r'"(\w+)"', sm.group(0))[0]] = sub
            if len(sub_map) >= 2:
                for cmd in labels:
                    if cmd in sub_map:
                        cmds.setdefault(cmd, []).append(sub_map[cmd])
            else:
                for cmd in labels:
                    cmds.setdefault(cmd, []).append(arm)
    for cmd, chunks in cmds.items():
        merged = "\n".join(chunks)
        for delegate in re.findall(
                r"\b(run_\w+_command|sys_\w+_command)\s*\(", merged):
            if delegate in bodies and delegate not in (
                    "run_command", "run_systems_command"):
                merged += "\n" + bodies[delegate]
        cmds[cmd] = merged
    return cmds


def save_sections(main_text):
    """instance var -> save header key, from _write_save_header."""
    return {inst: key for key, inst in re.findall(
        r'store_line\("# (\w+) " \+ JSON\.stringify\((\w+)\.to_dict\(\)\)\)',
        main_text)}


def main():
    check = "--check" in sys.argv
    modules = sorted(SCRIPTS.glob("*.gd"))
    texts = {p.stem: p.read_text(errors="replace") for p in modules}
    main_text = texts["main"]
    main_pre = {mod: alias for alias, mod in preloads(main_text).items()}
    # Integrators: main.gd + wiring_*.gd files main.gd preloads. A
    # wiring file not yet preloaded by main wires nothing live.
    integrators = ["main"] + sorted(
        s for s in texts if s.startswith("wiring_") and s in main_pre)
    integ = {}
    for stem in integrators:
        text = texts[stem]
        integ[stem] = {
            "text": text,
            "pre": {mod: alias for alias, mod in preloads(text).items()},
            "calls": all_calls(text, func_ranges(text)),
        }
    main_ranges = func_ranges(main_text)
    cmds = command_map(main_text, main_ranges)
    # Attribute a command only when the module ident is actually
    # used (ident.method / ident.property), not when an English
    # word in a comment matches a generic instance name ("content").
    cmd_idents = {cmd: set(re.findall(r"\b(\w+)\.", body))
                  for cmd, body in cmds.items()}
    save_by_inst = save_sections(main_text)
    referenced_by = {}
    for stem, text in texts.items():
        for mod in preloads(text).values():
            if mod != stem:
                referenced_by.setdefault(mod, set()).add(stem)

    rows, counts = [], {}
    for path in modules:
        stem, text = path.stem, texts[path.stem]
        idents = set()
        for data in integ.values():
            alias = data["pre"].get(stem)
            if alias:
                idents.add(alias)
                idents |= instances(data["text"], alias)
        live_calls, selftest_called = set(), False
        for data in integ.values():
            for ident, method, fn in data["calls"]:
                if ident not in idents:
                    continue
                if method.endswith("selftest"):
                    selftest_called = True
                elif (method not in NON_LIVE_METHODS
                      and not NON_LIVE_FUNCS.search(fn)):
                    live_calls.add(method)
        has_selftest = bool(re.search(r"^func \w*selftest\(", text, re.M))
        # Inline `Alias.new().method()` in an integrator is a live call.
        for data in integ.values():
            alias = data["pre"].get(stem)
            if alias:
                for method in re.findall(
                        r"\b" + alias + r"\.new\(\)\.(\w+)\s*\(",
                        data["text"]):
                    if method not in NON_LIVE_METHODS:
                        live_calls.add(method)
        main_alias = main_pre.get(stem)
        inst_vars = instances(main_text, main_alias) if main_alias else set()
        save_key = next((save_by_inst[v] for v in inst_vars
                         if v in save_by_inst), None)
        if stem in SAVE_OVERRIDES:
            save = SAVE_OVERRIDES[stem]
        elif save_key:
            save = f"`# {save_key} {{json}}`"
        elif re.search(r"^func (to_dict|from_dict)\(", text, re.M):
            save = "has to_dict/from_dict, **not in save header**"
        else:
            save = "—"
        mod_cmds = sorted("/" + cmd for cmd, words in cmd_idents.items()
                          if words & idents)
        if stem == "main":
            status = "**live (the game)**"
        elif stem not in main_pre and stem not in integ:
            status = "**orphaned**"
        elif live_calls:
            status = "**live**"
        elif inst_vars or save_key:
            status = "state-only"
        else:
            status = "selftest-only"
        counts[status] = counts.get(status, 0) + 1
        doc = ROOT / "docs" / (stem.upper() + ".md")
        doc_cell = f"[{doc.name}]({doc.name})" if doc.exists() else "—"
        evidence = []
        if live_calls:
            evidence.append("calls: " + ", ".join(sorted(live_calls)[:4]) +
                            ("…" if len(live_calls) > 4 else ""))
        if stem == "main":
            evidence.append("selftest gate: run_selftest()")
        elif selftest_called:
            evidence.append("selftest ✓")
        elif has_selftest:
            evidence.append("selftest defined, NOT called")
        else:
            evidence.append("no selftest")
        others = sorted(referenced_by.get(stem, set()) - {"main"})
        if others:
            evidence.append("used by " + ", ".join(others[:3]))
        rows.append(
            f"| `{stem}.gd` | {status} | {header_purpose(text, stem)} "
            f"| {save} | {', '.join(mod_cmds) or '—'} "
            f"| {'; '.join(evidence)} | {doc_cell} |")

    try:
        head = subprocess.run(
            ["git", "rev-parse", "--short", "HEAD"], cwd=ROOT,
            capture_output=True, text=True, timeout=10).stdout.strip()
    except Exception:
        head = "?"
    version = re.search(r'VERSION := "([^"]+)"', texts["updater"]).group(1)
    summary = ", ".join(f"{v} {k.strip('*')}" for k, v in
                        sorted(counts.items(), key=lambda kv: -kv[1]))
    integ_list = " + ".join(f"`{s}.gd`" for s in integrators)
    doc = f"""# Module map — what is live, what is module-only

Snapshot: v{version} @ `{head}`, {len(modules)} modules in
`godot/scripts/` ({summary}). Generated by `scripts/module_map.py`
from call-site evidence in the integrator files ({integ_list});
regenerate after any wiring slice
(`python3 scripts/module_map.py`), verify coverage with `--check`.
Do not hand-edit the table. A `wiring_*.gd` file that `main.gd`
does not preload yet counts as orphaned and wires nothing — that is
the honest state until the integrator lands it.

## How to read the status column

- **live** — reachable in play: called from gameplay, UI, or chat
  command code in an integrator file, beyond the selftest gate and
  the save/load round-trip. The Evidence column names example live
  call sites (methods invoked on the module/instance).
- **state-only** — instantiated in `main.gd`, persisted in the save
  file, and selftested, but **no gameplay/UI/command call site**:
  players cannot reach it yet. This is the honest meaning of the
  "module-level complete; NOT wired" status lines in the per-module
  docs. Wiring one of these live is a wiring slice, not a rewrite:
  state, save format, and tests already exist.
- **selftest-only** — preloaded and gated by `selftest()`, never
  instantiated in live play.
- **orphaned** — not preloaded by `main.gd` at all.

"Save section" is the `# key {{json}}` header line the module owns in
the world save (`user://worlds/<id>/save.txt`), written by
`_write_save_header` and parsed back in `load_world`. "Commands" are
chat commands whose dispatch arm in `run_command` /
`run_systems_command` (plus delegated `run_*_command` helpers)
references the module; a module can also be live without a command
(UI, worldgen, tick). Absence of a command is not absence of wiring,
and presence in the save file is not presence in gameplay.

| Module | Status | Purpose | Save section | Commands | Evidence | Doc |
|---|---|---|---|---|---|---|
""" + "\n".join(rows) + "\n"

    if check:
        existing = OUT.read_text() if OUT.exists() else ""
        missing = [p.name for p in modules if f"`{p.name}`" not in existing]
        if missing:
            print(f"MODULE_MAP missing {len(missing)}: {missing}")
            return 1
        print(f"MODULE_MAP covers all {len(modules)} modules")
        return 0
    OUT.write_text(doc)
    print(f"wrote {OUT} ({len(modules)} modules: {summary})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
