#!/usr/bin/env python3
"""Argutara multiplayer soak harness: validate, expand, drive, measure.

Stdlib only. The scenario rules here mirror
``StabilitySystems.validate_soak_scenario`` / ``expand_soak_scenario``
/ ``soak_metrics`` in godot/scripts/stability_systems.gd (section 6)
exactly -- same constants, issue codes, caps, and thresholds -- so a
scenario that passes here passes in Godot and vice versa. If those
rules change, change both sides.

Commands:
  soak_harness.py example [--clients N] [--duration S]
      Print a valid starter scenario as JSON.
  soak_harness.py validate SCENARIO.json [--expand] [--json]
      Validate (and optionally print the expanded timeline).
      Exit 0 when valid, 2 when not.
  soak_harness.py metrics SAMPLES.json[.jsonl] [--threshold k=v ...]
      Aggregate soak samples with the GDScript thresholds.
      Exit 0 on pass, 1 on fail/no_data.
  soak_harness.py run SCENARIO.json --server ws://127.0.0.1:7777
          [--time-scale F] [--allow-remote] [--out REPORT.json]
          [--samples-out SAMPLES.jsonl]
      Drive real bots (agent/argutara_agent.py Bot) against a
      dedicated server. Localhost only unless --allow-remote is
      given explicitly: a soak is load generation, do not point it
      at someone else's server. Exit 0 pass, 1 metrics fail,
      2 invalid scenario/refused target, 3 connection failure.
  soak_harness.py selftest
      Pure-logic tests (fake bots + fake clock, no server needed).

Honesty notes (what the agent API cannot do):
  * ``save`` actions are recorded as skipped/unsupported. There is
    no agent verb to force a server save; the harness never fakes
    one. Persistence coverage comes from edits surviving a
    reconnect, which the scenario can arrange.
  * ``tick_ms`` in samples is harness scheduler wake lag while
    idle-waiting (wall ms), NOT a server tick time -- the agent
    protocol does not expose one. The report says so in
    ``tick_ms_source``. Blocking bot work (connect, walk, edit
    ack) is measured separately as ``actions.latency_ms`` and
    never counted as tick lag.
  * Bytes in/out are counted by wrapping each bot's WebSocket
    send/receive hooks; they are payload bytes, not wire bytes.
  * ``edit`` first walks the bot next to the target (straight
    line, player speed) when it is out of reach, then mines
    (block 0) or places. ``place`` needs the block in the bot's
    inventory, exactly like a human player.
  * Identities are ephemeral in-memory keypairs per client
    (reused across that client's reconnects). No nsec is written
    to disk or printed.
"""
import argparse
import json
import math
import os
import random
import sys
import time
from urllib.parse import urlparse

# --- Mirrored from stability_systems.gd section 6 ---------------------------
SOAK_KINDS = ["join", "leave", "reconnect", "move", "edit", "chat",
              "inventory", "combat", "save", "idle"]
SOAK_MAX_ACTIONS = 100000
SOAK_MAX_RATE = 1000.0
WORLD_HEIGHT = 64
MAX_BLOCK = 254
MAX_COORD = 30000000
DEFAULT_THRESHOLDS = {
    "max_tick_p95_ms": 50.0,
    "max_tick_p99_ms": 100.0,
    "max_disconnects": 0,
    "max_errors": 0,
    "min_edit_accept_rate": 0.99,
}
LOCAL_HOSTS = {"127.0.0.1", "localhost", "::1"}


def _is_num(v):
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def _num(v, default=0.0):
    return float(v) if _is_num(v) else default


def _int(v, default=0):
    return int(v) if _is_num(v) and math.isfinite(float(v)) else default


def percentile(sorted_values, q):
    """Nearest-rank percentile, same as StabilitySystems.percentile."""
    if not sorted_values:
        return 0.0
    rank = int(math.ceil(max(0.0, min(1.0, q)) * len(sorted_values)))
    return float(sorted_values[max(0, min(rank - 1,
                                           len(sorted_values) - 1))])


def expand_scenario(scenario):
    """Flatten {times, every_s} repeats; sort; cap. Mirror of GD."""
    timeline = []
    truncated = False
    for raw in scenario.get("actions", []) or []:
        if not isinstance(raw, dict):
            continue
        times = max(1, min(_int(raw.get("times", 1), 1),
                           SOAK_MAX_ACTIONS))
        every = _num(raw.get("every_s", 0.0))
        if not math.isfinite(every) or every < 0.0:
            every = 0.0
        for i in range(times):
            if len(timeline) >= SOAK_MAX_ACTIONS:
                truncated = True
                break
            entry = dict(raw)
            entry["at_s"] = _num(raw.get("at_s", 0.0)) + every * i
            entry.pop("times", None)
            entry.pop("every_s", None)
            timeline.append(entry)
        if truncated:
            break

    def sort_key(a):
        at = _num(a.get("at_s", 0.0))
        return (at if math.isfinite(at) else math.inf,
                _int(a.get("client", 0)), str(a.get("kind", "")))

    timeline.sort(key=sort_key)
    return {"timeline": timeline, "truncated": truncated}


def validate_scenario(scenario):
    """Mirror of StabilitySystems.validate_soak_scenario."""
    issues = []

    def add(code, severity, detail):
        issues.append({"code": code, "severity": severity,
                       "detail": detail})

    if not isinstance(scenario, dict):
        scenario = {}
    duration = _num(scenario.get("duration_s", 0.0))
    clients = _int(scenario.get("clients", 0))
    tick_rate = _int(scenario.get("tick_rate", 20), 20)
    if not str(scenario.get("name", "")).strip():
        add("missing_name", "warning", "scenario has no name")
    if not math.isfinite(duration) or duration < 60.0 \
            or duration > 86400.0:
        add("bad_duration", "error",
            f"duration_s must be 60..86400, got {duration}")
    if clients < 1 or clients > 64:
        add("bad_clients", "error",
            f"clients must be 1..64, got {clients}")
    if tick_rate < 1 or tick_rate > 60:
        add("bad_tick_rate", "error",
            f"tick_rate must be 1..60, got {tick_rate}")
    actions = scenario.get("actions", []) or []
    if not actions:
        add("no_actions", "error", "scenario has no actions")
    expanded = expand_scenario(scenario)
    if expanded["truncated"]:
        add("too_many_actions", "error",
            f"expanded actions exceed cap {SOAK_MAX_ACTIONS}")
    if duration > 0.0 and len(expanded["timeline"]) / duration \
            > SOAK_MAX_RATE:
        add("action_flood", "error",
            f"{len(expanded['timeline']) / duration:.1f} actions/s "
            f"exceeds cap {SOAK_MAX_RATE:.1f}")
    joined = {}
    saw_save = False
    saw_reconnect = False
    prev_at = -1.0
    for a in expanded["timeline"]:
        at = _num(a.get("at_s", 0.0))
        client = _int(a.get("client", 0))
        kind = str(a.get("kind", ""))
        if at < prev_at:
            add("unsorted", "warning",
                "actions not sorted by at_s (harness sorts anyway)")
        prev_at = at
        if not math.isfinite(at) or at < 0.0 or at > duration:
            add("action_out_of_window", "error",
                f"{kind} at {at}s outside 0..{duration:.1f}s")
        if client < 0 or client >= max(clients, 1):
            add("bad_client", "error",
                f"client {client} outside 0..{clients - 1}")
            continue
        if kind not in SOAK_KINDS:
            add("bad_kind", "error", f"unknown action kind: {kind}")
            continue
        if kind in ("join", "reconnect"):
            if joined.get(client, False):
                add("double_join", "error",
                    f"client {client} {kind} while already joined")
            joined[client] = True
            if kind == "reconnect":
                saw_reconnect = True
        elif kind == "leave":
            if not joined.get(client, False):
                add("leave_without_join", "warning",
                    f"client {client} leaves without joining")
            joined[client] = False
        elif kind == "save":
            saw_save = True
        elif kind == "edit":
            if not joined.get(client, False):
                add("action_before_join", "error",
                    f"client {client} edits before joining")
            y = _int(a.get("y", 32), 32)
            block = _int(a.get("block", 1), 1)
            if y < 0 or y >= WORLD_HEIGHT or block < 0 \
                    or block > MAX_BLOCK \
                    or abs(_int(a.get("x", 0))) > MAX_COORD \
                    or abs(_int(a.get("z", 0))) > MAX_COORD:
                add("bad_edit", "error",
                    "edit target/block out of range")
        else:
            if not joined.get(client, False):
                add("action_before_join", "error",
                    f"client {client} does {kind} before joining")
    if not saw_save:
        add("no_save", "warning",
            "soak never saves; add a save action to cover persistence")
    if not saw_reconnect and clients > 1:
        add("no_reconnect", "warning",
            "soak never reconnects; add one to cover resync")
    ok = all(i["severity"] != "error" for i in issues)
    return {"ok": ok, "issues": issues,
            "expanded_actions": len(expanded["timeline"]),
            "duration_s": duration, "clients": clients,
            "tick_rate": tick_rate,
            "tick_budget_ms": 1000.0 / max(tick_rate, 1)}


def soak_metrics(samples, thresholds=None):
    """Mirror of StabilitySystems.soak_metrics."""
    thresholds = thresholds or {}
    out = {"samples": len(samples), "duration_s": 0.0,
           "peak_clients": 0, "tick_avg_ms": 0.0, "tick_p95_ms": 0.0,
           "tick_p99_ms": 0.0, "tick_worst_ms": 0.0,
           "bytes_in": 0, "bytes_out": 0, "edits_applied": 0,
           "edits_rejected": 0, "edit_accept_rate": 1.0,
           "disconnects": 0, "errors": 0, "invalid_samples": 0,
           "failures": [], "verdict": "no_data"}
    if not samples:
        return out
    ticks = []
    first_t = math.inf
    last_t = -math.inf
    for s in samples:
        if not isinstance(s, dict):
            out["invalid_samples"] += 1
            continue
        tick = _num(s.get("tick_ms", -1.0), -1.0)
        if not math.isfinite(tick) or tick < 0.0:
            out["invalid_samples"] += 1
            continue
        ticks.append(max(0.0, min(tick, 10000.0)))
        t = _num(s.get("t_s", 0.0))
        if math.isfinite(t):
            first_t = min(first_t, t)
            last_t = max(last_t, t)
        out["peak_clients"] = max(out["peak_clients"],
                                  _int(s.get("clients", 0)))
        for counter in ("bytes_in", "bytes_out", "edits_applied",
                        "edits_rejected", "disconnects", "errors"):
            out[counter] += max(0, _int(s.get(counter, 0)))
    if not ticks:
        return out
    if last_t >= first_t and first_t != math.inf:
        out["duration_s"] = last_t - first_t
    ticks.sort()
    out["tick_avg_ms"] = sum(ticks) / len(ticks)
    out["tick_p95_ms"] = percentile(ticks, 0.95)
    out["tick_p99_ms"] = percentile(ticks, 0.99)
    out["tick_worst_ms"] = float(ticks[-1])
    edits_total = out["edits_applied"] + out["edits_rejected"]
    if edits_total > 0:
        out["edit_accept_rate"] = out["edits_applied"] / edits_total

    def thr(key):
        return _num(thresholds.get(key, DEFAULT_THRESHOLDS[key]),
                    DEFAULT_THRESHOLDS[key])

    failures = []
    if out["tick_p95_ms"] > thr("max_tick_p95_ms"):
        failures.append(f"tick p95 {out['tick_p95_ms']:.2f}ms over "
                        f"{thr('max_tick_p95_ms'):.2f}ms")
    if out["tick_p99_ms"] > thr("max_tick_p99_ms"):
        failures.append(f"tick p99 {out['tick_p99_ms']:.2f}ms over "
                        f"{thr('max_tick_p99_ms'):.2f}ms")
    if out["disconnects"] > thr("max_disconnects"):
        failures.append(f"{out['disconnects']} disconnects over "
                        f"allowance {int(thr('max_disconnects'))}")
    if out["errors"] > thr("max_errors"):
        failures.append(f"{out['errors']} errors over allowance "
                        f"{int(thr('max_errors'))}")
    if out["edit_accept_rate"] < thr("min_edit_accept_rate"):
        failures.append(f"edit accept rate "
                        f"{out['edit_accept_rate']:.4f} under "
                        f"{thr('min_edit_accept_rate'):.4f}")
    out["failures"] = failures
    out["verdict"] = "fail" if failures else "pass"
    return out


def format_soak_report(m):
    """Mirror of StabilitySystems.format_soak_report."""
    if m.get("verdict", "no_data") == "no_data":
        return "soak: no samples"
    lines = [
        f"soak samples={m['samples']} duration={m['duration_s']:.0f}s "
        f"peak_clients={m['peak_clients']} "
        f"tick avg={m['tick_avg_ms']:.2f}ms p95={m['tick_p95_ms']:.2f} "
        f"p99={m['tick_p99_ms']:.2f} worst={m['tick_worst_ms']:.2f} "
        f"verdict={m['verdict']}",
        f"  bytes in={m['bytes_in']} out={m['bytes_out']} "
        f"edits applied={m['edits_applied']} "
        f"rejected={m['edits_rejected']} "
        f"accept={m['edit_accept_rate']:.4f} "
        f"disconnects={m['disconnects']} errors={m['errors']}",
    ]
    lines += [f"  FAILURE: {f}" for f in m.get("failures", [])]
    return "\n".join(lines)


def example_scenario(clients=4, duration_s=300):
    """A valid starter soak: join, wander/chat/edit, reconnect, save."""
    clients = max(1, min(int(clients), 64))
    duration_s = max(60, min(int(duration_s), 86400))
    actions = []

    def repeats(at_s, every_s):
        # Last repeat must land before the leave/save tail.
        return max(1, (duration_s - 15 - at_s) // every_s + 1)

    for c in range(clients):
        actions.append({"at_s": 0, "client": c, "kind": "join"})
        # Client 0 leaves/reconnects mid-run, so its actions do
        # not repeat across that gap.
        move = {"at_s": 10 + min(c, 5), "client": c, "kind": "move"}
        chat = {"at_s": 20 + min(c, 5), "client": c, "kind": "chat",
                "text": f"soak bot {c} checking in"}
        if c > 0:
            move.update(times=repeats(10 + min(c, 5), 55), every_s=55)
            chat.update(times=repeats(20 + min(c, 5), 110), every_s=110)
        actions += [move, chat,
                    {"at_s": 30 + min(c, 5), "client": c, "kind": "inventory"}]
    mid = duration_s // 2
    actions.append({"at_s": mid, "client": 0, "kind": "leave"})
    actions.append({"at_s": mid + 5, "client": 0,
                    "kind": "reconnect"})
    actions.append({"at_s": duration_s - 10, "client": 0,
                    "kind": "save"})
    for c in range(clients):
        actions.append({"at_s": duration_s - 5 + min(c, 4),
                        "client": c, "kind": "leave"})
    return {"name": "example-soak", "seed": 12345,
            "duration_s": duration_s, "clients": clients,
            "tick_rate": 20, "actions": actions}


def is_local_server(url):
    parsed = urlparse(url)
    return parsed.scheme == "ws" \
        and (parsed.hostname or "") in LOCAL_HOSTS


# --- Bot driver --------------------------------------------------------------

def _default_bot_factory(server, identity, name):
    try:
        from argutara_agent import Bot
    except ImportError:
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        from argutara_agent import Bot
    return Bot(server, identity, name=name)


def _default_identity_factory():
    try:
        from argutara_agent import Identity
    except ImportError:
        sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
        from argutara_agent import Identity
    return Identity.generate()


class SoakDriver:
    """Executes an expanded timeline against real (or fake) bots.

    ``bot_factory(server, identity, name)`` and
    ``identity_factory()`` are injectable for the selftest; the
    defaults use argutara_agent.Bot with ephemeral identities.
    ``clock``/``sleep`` are injectable for the same reason.
    """

    def __init__(self, server, bot_factory=None, identity_factory=None,
                 clock=time.monotonic, sleep=time.sleep, log=None):
        self.server = server
        self.bot_factory = bot_factory or _default_bot_factory
        self.identity_factory = identity_factory \
            or _default_identity_factory
        self.clock = clock
        self.sleep = sleep
        self.log = log or (lambda msg: None)

    def run(self, scenario, time_scale=1.0, sample_interval_s=1.0,
            allow_remote=False, max_clients=64, thresholds=None):
        validation = validate_scenario(scenario)
        if not validation["ok"]:
            raise ValueError("invalid scenario: " + "; ".join(
                f"{i['code']}: {i['detail']}"
                for i in validation["issues"]
                if i["severity"] == "error"))
        if not allow_remote and not is_local_server(self.server):
            raise ValueError(
                f"refusing non-local server {self.server!r} "
                "(pass --allow-remote only for a server you own)")
        clients = validation["clients"]
        if clients > max_clients:
            raise ValueError(f"scenario wants {clients} clients, "
                             f"harness cap is {max_clients}")
        if not math.isfinite(time_scale) or time_scale <= 0:
            raise ValueError("time_scale must be positive")
        duration = validation["duration_s"]
        timeline = expand_scenario(scenario)["timeline"]
        seed = _int(scenario.get("seed", 0))
        rngs = {c: random.Random(seed * 100003 + c)
                for c in range(clients)}
        identities = {}
        bots = {}          # client -> bot (joined)
        spawn_pos = {}
        counters = {"bytes_in": 0, "bytes_out": 0, "edits_applied": 0,
                    "edits_rejected": 0, "disconnects": 0, "errors": 0}
        totals = dict(counters)
        stats = {"attempted": 0, "ok": 0, "failed": 0, "skipped": 0,
                 "by_kind": {}, "latencies_ms": []}
        unsupported = []
        samples = []
        start = self.clock()

        def bump(key, n=1):
            counters[key] += n
            totals[key] += n

        def scenario_now():
            return (self.clock() - start) * time_scale

        wake_lag_ms = [0.0]

        def wait_until(at_s):
            while True:
                remaining = at_s / time_scale - (self.clock() - start)
                if remaining <= 0:
                    return
                nap = min(0.05, remaining)
                expected = self.clock() + nap
                self.sleep(nap)
                wake_lag_ms[0] = max(
                    wake_lag_ms[0],
                    (self.clock() - expected) * 1000.0)

        def check_disconnects():
            for c in list(bots):
                if not getattr(bots[c], "alive", True):
                    bump("disconnects")
                    self.log(f"client {c} disconnected unexpectedly")
                    del bots[c]

        def take_sample(at_s):
            sample = {"t_s": at_s, "clients": len(bots),
                      "tick_ms": max(0.0, wake_lag_ms[0])}
            wake_lag_ms[0] = 0.0
            sample.update(counters)
            samples.append(sample)
            for key in counters:
                counters[key] = 0

        def wrap_bytes(bot):
            ws = getattr(bot, "ws", None)
            if ws is not None:
                orig_text, orig_bin = ws.send_text, ws.send_binary

                def send_text(text, _orig=orig_text):
                    bump("bytes_out", len(text.encode()))
                    return _orig(text)

                def send_binary(data, _orig=orig_bin):
                    bump("bytes_out", len(data))
                    return _orig(data)

                ws.send_text, ws.send_binary = send_text, send_binary
            for hook in ("_on_text", "_on_binary"):
                orig = getattr(bot, hook, None)
                if orig is None:
                    continue

                def counted(payload, _orig=orig, _hook=hook):
                    if _hook == "_on_text":
                        bump("bytes_in", len(json.dumps(
                            payload).encode()))
                    else:
                        bump("bytes_in", len(payload))
                    return _orig(payload)

                setattr(bot, hook, counted)

        def connect(c):
            if c not in identities:
                identities[c] = self.identity_factory()
            bot = self.bot_factory(self.server, identities[c],
                                   f"SoakBot{c}")
            bot.connect()
            wrap_bytes(bot)
            bot.teleport_spawn()
            bots[c] = bot
            spawn_pos[c] = list(bot.pos)
            return bot

        def record(kind, outcome):
            stats["attempted"] += 1
            stats[outcome] += 1
            entry = stats["by_kind"].setdefault(
                kind, {"ok": 0, "failed": 0, "skipped": 0})
            entry[outcome] += 1

        def execute(a):
            kind = str(a.get("kind", ""))
            c = _int(a.get("client", 0))
            t0 = self.clock()
            try:
                if kind == "join":
                    if c in bots:
                        record(kind, "skipped")
                        return
                    connect(c)
                    record(kind, "ok")
                elif kind == "reconnect":
                    old = bots.pop(c, None)
                    if old is not None:
                        old.close()
                    connect(c)
                    record(kind, "ok")
                elif kind == "leave":
                    bot = bots.pop(c, None)
                    if bot is None:
                        record(kind, "skipped")
                        return
                    bot.close()
                    record(kind, "ok")
                elif kind == "save":
                    if "save" not in unsupported:
                        unsupported.append("save")
                    record(kind, "skipped")
                elif kind == "idle":
                    record(kind, "ok")
                elif c not in bots:
                    bump("errors")
                    record(kind, "failed")
                elif kind == "move":
                    bot = bots[c]
                    if all(k in a for k in ("x", "y", "z")):
                        target = [_num(a["x"]), _num(a["y"]),
                                  _num(a["z"])]
                    else:
                        base = spawn_pos.get(c, list(bot.pos))
                        rng = rngs[c]
                        target = [base[0] + rng.uniform(-8, 8),
                                  bot.pos[1],
                                  base[2] + rng.uniform(-8, 8)]
                    bot.move_to(*target)
                    record(kind, "ok")
                elif kind == "chat":
                    bots[c].chat(str(a.get(
                        "text", f"soak bot {c} at "
                        f"{scenario_now():.0f}s")))
                    record(kind, "ok")
                elif kind == "inventory":
                    obs = bots[c].observe(radius=2)
                    record(kind, "ok" if isinstance(obs, dict)
                           else "failed")
                elif kind == "combat":
                    bot = bots[c]
                    mobs = getattr(bot, "mobs", []) or []
                    if not mobs:
                        record(kind, "skipped")
                        return
                    nearest = min(mobs, key=lambda m: math.dist(
                        bot.pos, m["pos"]))
                    bot.attack(nearest["id"])
                    record(kind, "ok")
                elif kind == "edit":
                    bot = bots[c]
                    x, y, z = (_int(a.get("x", 0)), _int(a.get("y", 32)),
                               _int(a.get("z", 0)))
                    block = _int(a.get("block", 1), 1)
                    if math.dist(bot.pos,
                                 [x + 0.5, y + 0.5, z + 0.5]) > 5.0:
                        bot.move_to(x + 1.5, y + 1.0, z + 0.5)
                    result = bot.mine(x, y, z) if block == 0 \
                        else bot.place(x, y, z, block)
                    if result.get("ok"):
                        bump("edits_applied")
                        record(kind, "ok")
                    else:
                        bump("edits_rejected")
                        record(kind, "failed")
                else:
                    bump("errors")
                    record(kind, "failed")
            except Exception as exc:  # counted, never hidden
                bump("errors")
                record(kind, "failed")
                self.log(f"client {c} {kind} failed: {exc}")
            finally:
                stats["latencies_ms"].append(
                    (self.clock() - t0) * 1000.0)

        sample_at = 0.0
        try:
            for a in timeline:
                at = _num(a.get("at_s", 0.0))
                while sample_at < at and sample_at <= duration:
                    wait_until(sample_at)
                    check_disconnects()
                    take_sample(sample_at)
                    sample_at += sample_interval_s
                wait_until(at)
                check_disconnects()
                execute(a)
            while sample_at <= duration:
                wait_until(sample_at)
                check_disconnects()
                take_sample(sample_at)
                sample_at += sample_interval_s
        finally:
            for bot in list(bots.values()):
                try:
                    bot.close()
                except Exception:
                    pass
            bots.clear()
        metrics = soak_metrics(samples, thresholds)
        lat = sorted(stats.pop("latencies_ms"))
        stats["latency_ms"] = {
            "count": len(lat),
            "avg": sum(lat) / len(lat) if lat else 0.0,
            "p95": percentile(lat, 0.95),
            "max": lat[-1] if lat else 0.0,
        }
        return {
            "scenario": str(scenario.get("name", "")),
            "server": self.server,
            "time_scale": time_scale,
            "scenario_duration_s": duration,
            "wall_s": self.clock() - start,
            "validation": validation,
            "expanded_actions": len(timeline),
            "actions": stats,
            "unsupported_actions": unsupported,
            "totals": totals,
            "samples": samples,
            "metrics": metrics,
            "report": format_soak_report(metrics),
            "tick_ms_source": "harness scheduler wake lag while "
                              "idle-waiting, wall ms (agent "
                              "protocol exposes no server tick "
                              "time; blocking work is in "
                              "actions.latency_ms)",
            "bytes_source": "bot WebSocket payload bytes",
        }


# --- CLI ---------------------------------------------------------------------

def _load_json(path):
    with open(path) as f:
        return json.load(f)


def _load_samples(path):
    text = open(path).read().strip()
    if not text:
        return []
    try:
        data = json.loads(text)
    except json.JSONDecodeError:
        return [json.loads(line) for line in text.splitlines()
                if line.strip()]
    if isinstance(data, dict):
        return data.get("samples", [])
    return data


def main(argv=None):
    parser = argparse.ArgumentParser(description="Argutara soak harness")
    sub = parser.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("example")
    p.add_argument("--clients", type=int, default=4)
    p.add_argument("--duration", type=int, default=300)
    p = sub.add_parser("validate")
    p.add_argument("scenario")
    p.add_argument("--expand", action="store_true")
    p.add_argument("--json", action="store_true")
    p = sub.add_parser("metrics")
    p.add_argument("samples")
    p.add_argument("--threshold", action="append", default=[],
                   metavar="KEY=VALUE")
    p = sub.add_parser("run")
    p.add_argument("scenario")
    p.add_argument("--server", default="ws://127.0.0.1:7777")
    p.add_argument("--time-scale", type=float, default=1.0)
    p.add_argument("--sample-interval", type=float, default=1.0)
    p.add_argument("--allow-remote", action="store_true")
    p.add_argument("--max-clients", type=int, default=64)
    p.add_argument("--out")
    p.add_argument("--samples-out")
    sub.add_parser("selftest")
    args = parser.parse_args(argv)

    if args.cmd == "example":
        print(json.dumps(example_scenario(args.clients,
                                          args.duration), indent=2))
        return 0
    if args.cmd == "validate":
        scenario = _load_json(args.scenario)
        result = validate_scenario(scenario)
        if args.json:
            out = dict(result)
            if args.expand:
                out["timeline"] = expand_scenario(scenario)["timeline"]
            print(json.dumps(out, indent=2))
        else:
            for issue in result["issues"]:
                print(f"{issue['severity'].upper()} {issue['code']}: "
                      f"{issue['detail']}")
            print(f"{'VALID' if result['ok'] else 'INVALID'}: "
                  f"{result['expanded_actions']} expanded actions, "
                  f"{result['clients']} clients, "
                  f"{result['duration_s']:.0f}s, tick budget "
                  f"{result['tick_budget_ms']:.1f}ms")
            if args.expand:
                for a in expand_scenario(scenario)["timeline"]:
                    print(f"  {a['at_s']:>8.1f}s client "
                          f"{a.get('client', 0)} {a.get('kind', '')}")
        return 0 if result["ok"] else 2
    if args.cmd == "metrics":
        thresholds = {}
        for item in args.threshold:
            key, _, value = item.partition("=")
            if key not in DEFAULT_THRESHOLDS:
                print(f"unknown threshold {key!r}; have "
                      f"{sorted(DEFAULT_THRESHOLDS)}", file=sys.stderr)
                return 2
            thresholds[key] = float(value)
        metrics = soak_metrics(_load_samples(args.samples), thresholds)
        print(format_soak_report(metrics))
        return 0 if metrics["verdict"] == "pass" else 1
    if args.cmd == "run":
        scenario = _load_json(args.scenario)
        driver = SoakDriver(args.server,
                            log=lambda m: print(m, file=sys.stderr))
        try:
            result = driver.run(
                scenario, time_scale=args.time_scale,
                sample_interval_s=args.sample_interval,
                allow_remote=args.allow_remote,
                max_clients=args.max_clients)
        except ValueError as exc:
            print(f"refused: {exc}", file=sys.stderr)
            return 2
        except (ConnectionError, TimeoutError, OSError) as exc:
            print(f"connection failure: {exc}", file=sys.stderr)
            return 3
        print(result["report"])
        print(f"actions attempted={result['actions']['attempted']} "
              f"ok={result['actions']['ok']} "
              f"failed={result['actions']['failed']} "
              f"skipped={result['actions']['skipped']} "
              f"unsupported={result['unsupported_actions']}")
        print(f"note: tick_ms is {result['tick_ms_source']}")
        if args.out:
            with open(args.out, "w") as f:
                json.dump(result, f, indent=2)
            print(f"report written to {args.out}")
        if args.samples_out:
            with open(args.samples_out, "w") as f:
                for sample in result["samples"]:
                    f.write(json.dumps(sample) + "\n")
            print(f"samples written to {args.samples_out}")
        return 0 if result["metrics"]["verdict"] == "pass" else 1
    if args.cmd == "selftest":
        return selftest()
    return 2


# --- Selftest (fake bots, fake clock, no server) -----------------------------

def selftest():
    failures = []

    def check(cond, label):
        print(("PASS " if cond else "FAIL ") + label)
        if not cond:
            failures.append(label)

    # Validation parity with the GDScript rules.
    good = example_scenario(4, 300)
    check(validate_scenario(good)["ok"], "example scenario validates")
    bad = validate_scenario({
        "name": "x", "duration_s": 600, "clients": 2, "tick_rate": 20,
        "actions": [
            {"at_s": 0, "client": 0, "kind": "edit", "x": 0, "y": 30,
             "z": 0, "block": 5},
            {"at_s": 1, "client": 0, "kind": "join"},
            {"at_s": 2, "client": 0, "kind": "join"},
            {"at_s": float("nan"), "client": 1, "kind": "join"},
            {"at_s": 500, "client": 0, "kind": "save"}]})
    codes = [i["code"] for i in bad["issues"]]
    check(not bad["ok"] and "action_before_join" in codes
          and "double_join" in codes
          and "action_out_of_window" in codes,
          f"edit-before-join/double-join/NaN caught: {codes}")
    flood = validate_scenario({
        "name": "flood", "duration_s": 60, "clients": 1,
        "tick_rate": 20,
        "actions": [
            {"at_s": 0, "client": 0, "kind": "join"},
            {"at_s": 1, "client": 0, "kind": "chat", "times": 100000,
             "every_s": 0.001},
            {"at_s": 59, "client": 0, "kind": "save"}]})
    check(not flood["ok"], "flood scenario rejected")
    check(not validate_scenario({"duration_s": 10, "clients": 0,
                                 "actions": []})["ok"],
          "bad duration/clients/no-actions rejected")

    # Expansion: repeats, sorting, cap.
    expanded = expand_scenario({"actions": [
        {"at_s": 10, "client": 1, "kind": "chat", "times": 3,
         "every_s": 5},
        {"at_s": 0, "client": 0, "kind": "join"}]})
    check([a["at_s"] for a in expanded["timeline"]]
          == [0, 10, 15, 20] and not expanded["truncated"],
          "expand flattens repeats and sorts")
    capped = expand_scenario({"actions": [
        {"at_s": 0, "client": 0, "kind": "chat", "times": 60000,
         "every_s": 0.001},
        {"at_s": 1, "client": 0, "kind": "chat", "times": 60000,
         "every_s": 0.001}]})
    check(capped["truncated"]
          and len(capped["timeline"]) == SOAK_MAX_ACTIONS,
          "expand caps at SOAK_MAX_ACTIONS with truncated flag")

    # Metrics: pass, fail, no_data, invalid samples.
    samples = [{"t_s": i, "clients": 2, "tick_ms": 10.0,
                "bytes_in": 100, "bytes_out": 50,
                "edits_applied": 10, "edits_rejected": 0,
                "disconnects": 0, "errors": 0} for i in range(20)]
    m = soak_metrics(samples)
    check(m["verdict"] == "pass" and m["tick_p95_ms"] == 10.0
          and m["bytes_in"] == 2000 and m["peak_clients"] == 2,
          "metrics pass case aggregates")
    m_fail = soak_metrics(samples + [{"t_s": 99, "clients": 2,
                                      "tick_ms": 500.0,
                                      "disconnects": 1}])
    check(m_fail["verdict"] == "fail" and m_fail["failures"],
          f"metrics fail case names failures: {m_fail['failures']}")
    check(soak_metrics([])["verdict"] == "no_data"
          and format_soak_report(soak_metrics([]))
          == "soak: no samples", "metrics no_data case")
    check(soak_metrics([{"tick_ms": -1}, "junk"])
          ["invalid_samples"] == 2, "invalid samples counted")

    # Localhost guard.
    check(is_local_server("ws://127.0.0.1:7777")
          and is_local_server("ws://localhost:7777")
          and not is_local_server("ws://example.com:7777")
          and not is_local_server("wss://127.0.0.1:7777"),
          "localhost guard accepts only local ws://")

    # Driver against fake bots with a fake clock.
    class FakeBot:
        def __init__(self, server, identity, name):
            self.pos = [8.5, 40.0, 8.5]
            self.mobs = []
            self.alive = False
            self.ws = None
            self.inventory = {5: 2}
            self.chats = []

        def connect(self):
            self.alive = True
            return self

        def close(self):
            self.alive = False

        def teleport_spawn(self):
            return {"ok": True, "pos": self.pos}

        def move_to(self, x, y, z):
            self.pos = [x, y, z]
            return {"ok": True, "pos": self.pos}

        def chat(self, text):
            self.chats.append(text)
            return {"ok": True}

        def observe(self, radius=8):
            return {"pos": self.pos, "inventory": self.inventory}

        def mine(self, x, y, z):
            return {"ok": True, "mined": 5}

        def place(self, x, y, z, block):
            if self.inventory.get(block, 0) <= 0:
                return {"ok": False, "error": "no block"}
            self.inventory[block] -= 1
            return {"ok": True, "placed": block}

        def attack(self, mob_id):
            return {"ok": True}

    now = [0.0]
    driver = SoakDriver(
        "ws://127.0.0.1:7777",
        bot_factory=lambda s, i, n: FakeBot(s, i, n),
        identity_factory=lambda: object(),
        clock=lambda: now[0],
        sleep=lambda s: now.__setitem__(0, now[0] + s))
    scenario = {"name": "fake", "seed": 7, "duration_s": 60,
                "clients": 2, "tick_rate": 20,
                "actions": [
                    {"at_s": 0, "client": 0, "kind": "join"},
                    {"at_s": 0, "client": 1, "kind": "join"},
                    {"at_s": 5, "client": 0, "kind": "move"},
                    {"at_s": 10, "client": 0, "kind": "chat"},
                    {"at_s": 15, "client": 0, "kind": "edit",
                     "x": 9, "y": 39, "z": 8, "block": 0},
                    {"at_s": 20, "client": 0, "kind": "edit",
                     "x": 9, "y": 40, "z": 8, "block": 5},
                    {"at_s": 25, "client": 1, "kind": "inventory"},
                    {"at_s": 30, "client": 1, "kind": "combat"},
                    {"at_s": 35, "client": 0, "kind": "save"},
                    {"at_s": 40, "client": 1, "kind": "leave"},
                    {"at_s": 45, "client": 1, "kind": "reconnect"},
                    {"at_s": 55, "client": 0, "kind": "leave"},
                    {"at_s": 56, "client": 1, "kind": "leave"}]}
    result = driver.run(scenario, time_scale=60.0,
                        sample_interval_s=10.0)
    check(result["metrics"]["verdict"] == "pass",
          f"fake run passes metrics: {result['report']}")
    check(result["totals"]["edits_applied"] == 2
          and result["totals"]["edits_rejected"] == 0
          and result["unsupported_actions"] == ["save"]
          and result["actions"]["by_kind"]["combat"]["skipped"] == 1
          and result["actions"]["failed"] == 0,
          "fake run: edits applied, save/combat honestly skipped")
    check(len(result["samples"]) == 7
          and result["metrics"]["peak_clients"] == 2,
          "fake run samples cover the scenario window")
    try:
        driver.run(scenario, allow_remote=False)
        check(True, "local run allowed without --allow-remote")
    except Exception as exc:
        check(False, f"local run refused: {exc}")
    remote = SoakDriver("ws://example.com:7777",
                        bot_factory=lambda s, i, n: FakeBot(s, i, n),
                        identity_factory=lambda: object(),
                        clock=lambda: now[0],
                        sleep=lambda s: None)
    try:
        remote.run(scenario)
        check(False, "remote run refused without --allow-remote")
    except ValueError:
        check(True, "remote run refused without --allow-remote")

    print("SOAK_HARNESS_SELFTEST_"
          + ("PASS" if not failures else f"FAIL {failures}"))
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
