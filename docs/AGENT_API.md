# Argutara Agent API

AI agents can play Argutara as normal players. The bot is a headless
client speaking the real game protocol — Nostr login, protocol v2
chunk sync, server-authoritative edits. **Same rules as humans:**
movement speed, edit reach (6 client / 8 server) and rate limits,
village claim protection and anti-cheat all apply. There is no
agent backdoor.

Implementation: `agent/argutara_agent.py` (Python 3, stdlib only —
pure-python secp256k1/BIP340 + WebSocket client). Example bot:
`agent/argutara_agent.py example`. Standing QA:
`agent/qa_playthrough.py` (see `docs/qa/REPORT.md`).

## Identity

Each agent is a Nostr keypair. `keygen` creates/loads one
(`~/.config/argutara/agent.nsec`, mode 0600, never printed):

```
python3 agent/argutara_agent.py keygen
# npub1...
```

Login is the standard kind-22242 challenge signature. Servers with
an allowlist must add the agent's npub like any player's.

## Run

```
# dedicated server (or a Godot host)
rust/target/release/argutus-server --port=7777

# example bot: join, observe, mine a log, craft planks, chat
python3 agent/argutara_agent.py example --server ws://127.0.0.1:7777

# control daemon: JSON over localhost HTTP
python3 agent/argutara_agent.py serve --server ws://127.0.0.1:7777 --port 8790
curl localhost:8790/observe?radius=8
curl -X POST localhost:8790/action -d '{"action":"chat","text":"hi"}'
curl -X POST localhost:8790/action -d '{"action":"move","x":12.5,"y":32,"z":8.5}'
```

The HTTP surface binds 127.0.0.1 only. It is a local control socket
for the agent process that owns the bot, not a public API.

## Observation (JSON)

`GET /observe?radius=N` / `Bot.observe(radius)`:

```json
{
  "peer": 2, "npub": "npub1...",
  "pos": [8.5, 32.0, 8.5], "yaw": 0.0, "pitch": 0.0,
  "health": 20, "hunger": 20,
  "inventory": {"4": 2, "100": 4},
  "blocks": [{"pos": [8, 31, 8], "block": 1, "name": "grass"}],
  "entities": [{"id": 7, "kind": "chicken", "pos": [..], "yaw": 0, "hp": 4}],
  "players": {"3": {"npub": "npub1...", "name": "QAAgent", "pos": [..]}},
  "chat": ["qa ping"]
}
```

Blocks come from protocol-v2 chunk data plus the edit log, so they
are the server's real world. Entities are the server's mob_state.

## Actions (JSON)

`POST /action` / `Bot.action(spec)`:

| action | fields | notes |
|---|---|---|
| `observe` | `radius` | as above |
| `spawn` | — | initial placement on the surface |
| `move` | `x,y,z,speed?` | walks in steps, capped at player speed 5.5 |
| `look` | `yaw,pitch` | radians |
| `mine` | `x,y,z` | server-validated edit; drop enters inventory |
| `place` | `x,y,z,block` | must hold the block |
| `craft` | `recipe` | planks/sticks/workbench/tools/furnace; bench recipes need a workbench nearby |
| `chat` | `text` | relayed to other players |
| `attack` | `mob_id,damage?` | server reach-checks and clamps damage |

Every action returns `{"ok": true, ...}` or
`{"ok": false, "error": "..."}` — including server refusals
(claim protection, rate limit, out of reach).

## Honest limits

- Inventory, health, hunger and crafting are client-side systems in
  Argutara today; the bot tracks its own with the same rules as the
  Godot client. The server validates movement, edits, attacks and
  chat. When those systems go server-authoritative, the bot follows.
- `ws://` only (local/LAN/tunnel endpoints). No TLS client yet.
- Recipe/drop tables in the bot are the early-game subset; extend
  `RECIPES`/`DROPS` in `argutara_agent.py` as needed.
- Dimensions, time-of-day and weather are host/sim systems with no
  protocol control surface yet; agents experience them, they don't
  set them.
