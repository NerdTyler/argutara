# Argutara QA report — standing loop

Run each release:
1. `rust/target/release/argutus-server --port=7788 --save=/tmp/qa-world.txt &`
2. `python3 agent/qa_playthrough.py --server ws://127.0.0.1:7788`
3. Screenshot gallery via Godot staging under Xvfb:
   `xvfb-run -a godot --path godot --rendering-driver opengl3 -- --screenshot=docs/qa/<name>.png --shot=<mode>`
   (spawn=sky, mining, craft=inventory, farm, combat=mobs,
   swim=coast, village, night, cave)

## 2026-12-19 run (v0.23.9 → v0.23.10)

Agent playthrough: **15/15 PASS** — join+Nostr auth, spawn, observe
(blocks/vitals), move at player speed, mine ground, place back,
mine logs, craft planks, craft sticks, chat relay between two
agents, peer visibility, combat attack, water found, anti-cheat
reach refusal.

Gallery: spawn.png, mining.png, craft.png, farm.png, combat.png,
swim.png, village.png, night.png, cave.png in this directory.
Dimensions have no screenshot staging mode yet — noted, not faked.

### Bugs found and fixed
1. **Rust dedicated server silently dropped chat.** Godot host
   relayed `{"type":"chat"}`; argutus-server had no handler, so
   agents (and players on a dedicated server) could not talk.
   Repro: two agents, one chats, other receives nothing.
   Fix: authed-only relay, 500-char cap, sender excluded.
   Verified by QA check "chat relay between agents".
2. **QA water scan** (test bug, not game): surface scan looked
   above the water block instead of at it. Fixed in the script.

### Observations (not fixed, for Tyler's eye)
- spawn.png: pale specks visible in daytime sky (particles or
  stars not fully faded at that staging time); fog edge and cloud
  layer read clearly, square sun occluded correctly by cloud.

## 2026-12-19 run (v0.23.18 gap-fill + stability)
Agent playthrough 15/15 PASS vs dedicated server. Dimension QA
screenshots emberdeep.png/hollow.png + third-person body.png added
(0 script errors after dimension_edits fix). Selftest PASS with
stability/gear/world-life/player-body/mod-creator module tests.
