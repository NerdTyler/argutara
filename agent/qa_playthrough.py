#!/usr/bin/env python3
"""Standing QA loop: scripted agent playthrough against a local server.

Starts nothing itself: point --server at a running argutus-server.
Exercises spawn/observe/move/mine/place/craft/chat/combat/swim-search
through the agent API exactly as an external agent would, prints a
JSON report, exits nonzero on any failed check. Screenshot gallery
is gathered separately via Godot --shot staging (docs/qa/).

--offline-audit needs no server: it checks the agent client's own
drop/recipe tables and verb surface against the core loop
(mine/craft/build/farm/fight/sleep/explore), exercising eat/farm/
shoot/sleep/interact logic against a stubbed bot. It passes since
the agent drop/recipe/verb fix (docs/CORE_LOOP_AUDIT.md #4);
sleep and ranged shoot remain protocol-unsupported and are
checked to SAY so, never to fake success. Skipped live checks
are reported as skipped, never as passes.
"""
import argparse
import json
import math
import sys
import time

from argutara_agent import (Bot, Identity, DROPS, DROP_COUNTS, RECIPES,
                            FURNACE_RECIPES, can_harvest, drop_for)

RESULTS = []
SKIPPED = []


def check(name, ok, detail=""):
    RESULTS.append({"check": name, "ok": bool(ok), "detail": str(detail)})
    print(("PASS " if ok else "FAIL ") + name + (f" — {detail}" if detail else ""))
    return ok


def skip(name, reason):
    SKIPPED.append({"check": name, "reason": str(reason)})
    print(f"SKIP {name} — {reason}")


# Expected mining yields, mirroring main.gd block_drop() /
# MinecraftRules.agent_drop_table(). Essence ids are 280-286: an
# ore must never drop one.
EXPECTED_DROPS = {1: 2, 3: 9, 12: 2, 19: 107, 20: 108, 21: 109,
                  22: 351, 23: 352}
EXPECTED_COUNTS = {19: 2, 20: 2, 21: 1, 22: 1, 23: 2}
EXPECTED_RECIPES = {  # chest/bed/hoe outputs + inputs (main.gd)
    "chest": (73, 1, {7: 8}, True),
    "bed": (81, 1, {266: 3, 7: 3}, True),
    "hoe": (350, 1, {7: 2, 100: 2}, True),
}


class _StubWS:
    def __init__(self):
        self.sent = []

    def send_text(self, text):
        self.sent.append(json.loads(text))


def _stub_bot(blocks=None, inventory=None, hunger=20):
    """Offline Bot: no connection, scripted blocks/edits/messages."""
    bot = Bot("ws://127.0.0.1:1", Identity.generate(), name="OfflineQA")
    bot.pos = [8.5, 32.0, 8.5]
    bot.hunger = hunger
    bot.inventory = dict(inventory or {})
    bot.ws = _StubWS()
    world = dict(blocks or {})
    bot.block_at = lambda x, y, z: world.get((x, y, z), 0)

    def fake_edit(x, y, z, block, wait=3.0):
        world[(x, y, z)] = block
        return True

    bot._edit = fake_edit
    bot._world = world
    return bot


def offline_audit():
    mismatches = {block: (DROPS.get(block, block), want)
                  for block, want in EXPECTED_DROPS.items()
                  if DROPS.get(block, block) != want}
    check("agent drop table: ores yield raw materials",
          not mismatches,
          f"mismatches block->(agent,want) {mismatches}" if mismatches
          else "all expected drops match")
    counts = {b: DROP_COUNTS.get(b, 1) for b in EXPECTED_COUNTS}
    check("agent drop counts: coal/copper/starglass x2",
          counts == EXPECTED_COUNTS, counts)
    check("agent drops: no essence ids 280-286",
          not [d for d in DROPS.values() if 280 <= d <= 286],
          DROPS)
    # Harvest tiers: wood pick (101) drops coal, not iron; stone
    # pick (104) drops iron/gold/starglass; bare hand drops stone
    # family nothing. mine() must refuse BEFORE breaking the ore.
    tier_ok = (can_harvest(19, 101) and not can_harvest(21, 101)
               and can_harvest(21, 104) and can_harvest(23, 104)
               and not can_harvest(3, None) and can_harvest(1, None)
               and drop_for(21, 101) == (None, 0)
               and drop_for(19, 101) == (107, 2))
    check("harvest tiers: pick tier gates ore drops", tier_ok)
    bot = _stub_bot(blocks={(9, 32, 8): 21}, inventory={101: 1})
    refused = bot.mine(9, 32, 8)
    check("mine iron with wood pick: refused, ore intact",
          not refused["ok"] and bot._world[(9, 32, 8)] == 21
          and 109 not in bot.inventory, refused)
    bot.inventory[104] = 1
    mined = bot.mine(9, 32, 8)
    check("mine iron with stone pick: raw graveiron 109 x1",
          mined["ok"] and mined["drop"] == 109
          and bot.inventory.get(109) == 1, mined)
    # Recipe chain: 3 logs must reach a wooden pickaxe through the
    # agent table alone (planks -> sticks -> workbench -> pick).
    inv = {4: 3}
    chain_ok = True
    for recipe in ("planks", "planks", "planks", "sticks",
                   "workbench", "wooden_pickaxe"):
        if recipe not in RECIPES:
            chain_ok = False
            break
        out, count, inputs, _bench = RECIPES[recipe]
        if any(inv.get(item, 0) < need for item, need in inputs.items()):
            chain_ok = False
            break
        for item, need in inputs.items():
            inv[item] -= need
        inv[out] = inv.get(out, 0) + count
    check("agent recipe chain: logs -> wooden pickaxe",
          chain_ok and inv.get(101, 0) == 1, f"inv={inv}")
    for recipe in ("chest", "bed", "hoe", "furnace"):
        check(f"agent recipe present: {recipe}", recipe in RECIPES,
              f"have {sorted(RECIPES)}")
    check("chest/bed/hoe recipes match main.gd",
          all(RECIPES.get(name) == want
              for name, want in EXPECTED_RECIPES.items()),
          {name: RECIPES.get(name) for name in EXPECTED_RECIPES})
    check("smelting recipes: raw ore + coal -> ingots",
          FURNACE_RECIPES.get("graveiron_ingot") == (301, 1, {109: 1, 107: 1}, False)
          and FURNACE_RECIPES.get("copper_ingot", (0,))[0] == 300
          and FURNACE_RECIPES.get("gold_ingot", (0,))[0] == 302,
          FURNACE_RECIPES)
    # Core-loop verbs an agent player needs. Missing = dead end in
    # the agent surface (farm/fight-ranged/sleep/eat/build-use).
    for verb in ("eat", "sleep", "interact", "farm", "shoot"):
        check(f"agent verb present: {verb}", hasattr(Bot, verb),
              "no such Bot method" if not hasattr(Bot, verb) else "")
    # Verb behavior, not just presence (stubbed offline bot).
    bot = _stub_bot(inventory={105: 1, 260: 1}, hunger=10)
    ate = bot.eat()
    check("eat: best food consumed, hunger restored (bread 6)",
          ate["ok"] and ate["ate"] == 260 and bot.hunger == 16
          and 260 not in bot.inventory, ate)
    bot.hunger = 20
    check("eat: refused at full hunger", not bot.eat(105)["ok"])
    bot = _stub_bot(blocks={(8, 31, 8): 1}, inventory={350: 1, 400: 1})
    tilled = bot.farm(8, 31, 8)
    planted = bot.farm(8, 31, 8)
    check("farm: hoe tills grass->farmland, seed plants crop 40",
          tilled.get("farm_action") == "till"
          and planted.get("farm_action") == "plant"
          and bot._world.get((8, 32, 8)) == 40
          and 400 not in bot.inventory, f"{tilled} {planted}")
    bot = _stub_bot(blocks={(9, 32, 8): 81})
    slept = bot.sleep()
    check("sleep: bed found but protocol-unsupported, not faked",
          not slept["ok"] and slept.get("unsupported")
          and bot.spawn_point is not None, slept)
    bot = _stub_bot(blocks={(9, 32, 8): 84, (7, 32, 8): 73},
                    inventory={107: 2})
    machine = bot.interact(9, 32, 8, item=107)
    chest = bot.interact(7, 32, 8)
    mob = bot.interact(mob_id=7, item=107)
    check("interact: machine/mob use protocol verbs, chest honest",
          machine["ok"] and mob["ok"]
          and [m["type"] for m in bot.ws.sent]
          == ["interact_machine", "interact_mob"]
          and not chest["ok"] and chest.get("unsupported"),
          f"{machine} {chest} {mob} sent={bot.ws.sent}")
    bot = _stub_bot(inventory={359: 1, 362: 2})
    bot.mobs = [{"id": 1, "kind": "boar", "pos": [8.5, 32.0, 20.5],
                 "yaw": 0, "hp": 10},
                {"id": 2, "kind": "boar", "pos": [8.5, 32.0, 12.5],
                 "yaw": 0, "hp": 10}]
    far = bot.shoot(1)
    near = bot.shoot(2)
    check("shoot: ranged unsupported (arrow kept), in-reach fires",
          not far["ok"] and far.get("unsupported")
          and near["ok"] and near["damage"] == 6
          and bot.inventory.get(362) == 1
          and bot.ws.sent[-1] == {"type": "attack_mob", "id": 2,
                                  "damage": 6},
          f"{far} {near}")
    failed = [r for r in RESULTS if not r["ok"]]
    print(json.dumps({"mode": "offline-audit",
                      "passed": len(RESULTS) - len(failed),
                      "failed": failed, "skipped": SKIPPED}, indent=1))
    return 1 if failed else 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--server", default="ws://127.0.0.1:7788")
    parser.add_argument("--key", default="/tmp/qa-agent.nsec")
    parser.add_argument("--key2", default="/tmp/qa-agent2.nsec")
    parser.add_argument("--offline-audit", action="store_true",
                        help="no server: audit agent tables/verbs "
                             "against the core loop (see docstring)")
    args = parser.parse_args()
    if args.offline_audit:
        return offline_audit()

    bot = Bot(args.server, Identity.load(args.key), name="QAAgent").connect()
    check("join+nostr auth", bot.peer is not None, bot.identity.npub)
    spawn = bot.teleport_spawn()
    check("spawn on surface", spawn["ok"] and bot.pos[1] > 5, bot.pos)
    obs = bot.observe(radius=6)
    check("observe blocks", len(obs["blocks"]) > 50, len(obs["blocks"]))
    check("observe vitals", obs["health"] == 20 and obs["hunger"] == 20)

    before = list(bot.pos)
    bot.move_to(bot.pos[0] + 4, bot.pos[1], bot.pos[2])
    check("move at player speed", abs(bot.pos[0] - before[0] - 4) < 0.1, bot.pos)

    # Mine the block underfoot, then place it back.
    gx, gz = math.floor(bot.pos[0]), math.floor(bot.pos[2])
    gy = bot.surface_y(gx, gz)
    mined = bot.mine(gx, gy, gz)
    check("mine ground block", mined["ok"], mined)
    if mined["ok"] and mined.get("drop") is not None \
            and mined["drop"] < 100:
        placed = bot.place(gx, gy, gz, mined["drop"])
        check("place block back", placed["ok"], placed)
    elif mined["ok"]:
        skip("place block back",
             f"drop {mined.get('drop')} is not a placeable block "
             f"(harvest={mined.get('harvest')})")

    # Find and mine logs (walk a search spiral), craft planks+sticks.
    logs_mined = 0
    for ring in range(0, 64, 8):
        if logs_mined >= 3:
            break
        for dx, dz in [(ring, 0), (-ring, 0), (0, ring), (0, -ring)]:
            x, z = 8 + dx, 8 + dz
            y = bot.surface_y(x, z)
            bot.move_to(x + 0.5, y + 1.0, z + 0.5)
            obs = bot.observe(radius=7)
            for entry in obs["blocks"]:
                if entry["block"] in (4, 16, 29):
                    lx, ly, lz = entry["pos"]
                    if math.dist(bot.pos, [lx, ly, lz]) <= 6:
                        if bot.mine(lx, ly, lz)["ok"]:
                            logs_mined += 1
                            break
            if logs_mined >= 3:
                break
    check("mine logs", logs_mined >= 1, f"{logs_mined} logs, inv={bot.inventory}")
    if bot.inventory.get(4, 0) or bot.inventory.get(16, 0) \
            or bot.inventory.get(29, 0):
        # Normalize log variants to pine log for the recipe table.
        # This MASKS a real dead end (list recipes accept only pine
        # log; docs/CORE_LOOP_AUDIT.md) — say so instead of hiding it.
        variants = [v for v in (16, 29) if bot.inventory.get(v, 0)]
        if variants:
            skip("darkwood/oak log -> planks",
                 f"mined variant logs {variants}; agent/game list "
                 "recipes accept only pine log, QA normalizes")
        for variant in (16, 29):
            bot.inventory[4] = bot.inventory.get(4, 0) \
                + bot.inventory.pop(variant, 0)
        crafted = bot.craft("planks")
        check("craft planks", crafted["ok"], crafted)
        sticks = bot.craft("sticks")
        check("craft sticks", sticks["ok"], sticks)
        # Bench chain: more planks -> workbench -> place -> pickaxe.
        while bot.inventory.get(4, 0) and bot.inventory.get(7, 0) < 9:
            if not bot.craft("planks")["ok"]:
                break
        if bot.inventory.get(7, 0) >= 7 and bot.inventory.get(100, 0) >= 2:
            bench = bot.craft("workbench")
            check("craft workbench", bench["ok"], bench)
            placed_bench = False
            bx, bz = math.floor(bot.pos[0]), math.floor(bot.pos[2])
            for dx, dz in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1)]:
                by = bot.surface_y(bx + dx, bz + dz)
                if bot.block_at(bx + dx, by + 1, bz + dz) == 0:
                    placed_bench = bot.place(bx + dx, by + 1, bz + dz,
                                             10)["ok"]
                    if placed_bench:
                        break
            check("place workbench", placed_bench,
                  f"inv={bot.inventory}")
            if placed_bench:
                pick = bot.craft("wooden_pickaxe")
                check("craft wooden pickaxe at bench", pick["ok"], pick)
        else:
            skip("workbench -> wooden pickaxe chain",
                 f"not enough planks/sticks: inv={bot.inventory}")
    else:
        skip("craft planks/sticks/workbench chain", "no logs mined")

    # Explore: walk a chunk-plus away and observe fresh terrain.
    ex = bot.pos[0] + 24
    ez = bot.pos[2]
    bot.move_to(ex, bot.surface_y(math.floor(ex), math.floor(ez)) + 1.0, ez)
    obs = bot.observe(radius=6)
    check("explore: move 24 blocks, observe new terrain",
          abs(bot.pos[0] - ex) < 0.1 and len(obs["blocks"]) > 50,
          f"pos={bot.pos} blocks={len(obs['blocks'])}")
    # Core-loop verbs: attempt what inventory/protocol allow,
    # skip honestly otherwise (sleep has no protocol verb at all).
    if bot.inventory.get(350, 0):
        fx, fz = math.floor(bot.pos[0]), math.floor(bot.pos[2])
        fy = bot.surface_y(fx + 1, fz)
        farmed = bot.farm(fx + 1, fy, fz)
        check("farm: till/plant/harvest", farmed["ok"], farmed)
    else:
        skip("farm: till/plant/harvest", "no hoe in inventory")
    slept = bot.sleep()
    if slept["ok"]:
        check("sleep: bed at night", True, slept)
    else:
        skip("sleep: bed at night", slept.get("error", slept))
    if bot.hunger < 20:
        ate = bot.eat()
        if ate["ok"]:
            check("eat: restore hunger", True, ate)
        else:
            skip("eat: restore hunger", ate.get("error", ate))
    else:
        skip("eat: restore hunger", "hunger full, nothing to restore")

    # Chat relay: second bot must receive it (Rust server dropped
    # chat before the QA fix).
    bot2 = Bot(args.server, Identity.load(args.key2), name="QAListener").connect()
    bot2.teleport_spawn()
    bot.chat("qa ping")
    deadline = time.time() + 4
    while time.time() < deadline and "qa ping" not in bot2.chat_log:
        time.sleep(0.1)
    check("chat relay between agents", "qa ping" in bot2.chat_log,
          bot2.chat_log)
    check("peer visibility", len(bot2.players) >= 1, bot2.players)
    bot2.close()

    # Combat: wait for a mob, approach, attack.
    deadline = time.time() + 20
    while time.time() < deadline and not bot.mobs:
        time.sleep(0.5)
    if bot.mobs:
        mob = min(bot.mobs, key=lambda m: math.dist(bot.pos, m["pos"]))
        mx, my, mz = mob["pos"]
        bot.move_to(mx, my, mz)
        hp_before = mob["hp"]
        bot.attack(mob["id"], damage=4)
        # Verify damage actually landed (hp drop or mob gone),
        # not merely that the attack message was sent.
        deadline = time.time() + 3
        damaged = False
        while time.time() < deadline and not damaged:
            time.sleep(0.2)
            current = [m for m in bot.mobs if m["id"] == mob["id"]]
            damaged = not current or current[0]["hp"] < hp_before
        check("combat damage applied", damaged,
              f"{mob['kind']} hp was {hp_before}")
    else:
        skip("combat damage applied", "no mobs spawned in 20s")

    # Swim search: find water (block 60-ish varies; scan surface lows).
    water = None
    for dx in range(-48, 49, 4):
        for dz in range(-48, 49, 4):
            y = bot.surface_y(8 + dx, 8 + dz)
            if bot.block_at(8 + dx, y, 8 + dz) == 95:
                water = (8 + dx, y, 8 + dz)
                break
        if water:
            break
    if water is not None:
        check("water found for swim check", True, water)
    else:
        skip("water found for swim check", "none in scan area")

    # Anti-cheat: far edit must be refused by the server.
    far = bot.mine(math.floor(bot.pos[0]) + 40, math.floor(bot.pos[1]),
                   math.floor(bot.pos[2]))
    check("anti-cheat reach", not far["ok"], far)

    bot.close()
    failed = [r for r in RESULTS if not r["ok"]]
    print(json.dumps({"passed": len(RESULTS) - len(failed),
                      "failed": failed, "skipped": SKIPPED}, indent=1))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
