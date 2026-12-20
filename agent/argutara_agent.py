#!/usr/bin/env python3
"""Argutara agent API: headless bot client over the real game protocol.

Stdlib only. Joins a dedicated server (Rust argutus-server or Godot
host) with a Nostr identity (kind-22242 challenge, BIP340), negotiates
protocol v2 for chunk data, and exposes observation/action JSON.

Server-authoritative: the bot is a normal player. Movement speed,
edit reach/rate, village claims and anti-cheat all apply exactly as
they do to a human client. Inventory/health/hunger/crafting are
client-side in Argutara today, so the bot tracks its own locally
(same rules as the Godot client); the server validates every edit.

Usage:
  argutara_agent.py keygen [--key FILE]
  argutara_agent.py serve --server ws://127.0.0.1:7777 [--port 8790]
  argutara_agent.py example --server ws://127.0.0.1:7777
See docs/AGENT_API.md.
"""
import argparse
import base64
import binascii
import hashlib
import json
import math
import os
import secrets
import socket
import struct
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

# ---------------------------------------------------------------------------
# secp256k1 + BIP340 Schnorr (pure python, signing only)
# ---------------------------------------------------------------------------
_P = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F
_N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
_G = (0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798,
      0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8)


def _add(a, b):
    if a is None:
        return b
    if b is None:
        return a
    x1, y1 = a
    x2, y2 = b
    if x1 == x2 and y1 != y2:
        return None
    if a == b:
        lam = (3 * x1 * x1) * pow(2 * y1, _P - 2, _P) % _P
    else:
        lam = (y2 - y1) * pow(x2 - x1, _P - 2, _P) % _P
    x3 = (lam * lam - x1 - x2) % _P
    return (x3, (lam * (x1 - x3) - y1) % _P)


def _mul(k, point=_G):
    result = None
    addend = point
    while k:
        if k & 1:
            result = _add(result, addend)
        addend = _add(addend, addend)
        k >>= 1
    return result


def _tagged(tag, data):
    h = hashlib.sha256(tag.encode()).digest()
    return hashlib.sha256(h + h + data).digest()


def bip340_sign(privkey: bytes, msg32: bytes, aux: bytes = None) -> bytes:
    d0 = int.from_bytes(privkey, "big")
    if not (1 <= d0 < _N):
        raise ValueError("bad privkey")
    pub = _mul(d0)
    d = d0 if pub[1] % 2 == 0 else _N - d0
    aux = aux or secrets.token_bytes(32)
    t = bytes(a ^ b for a, b in zip(d.to_bytes(32, "big"),
                                     _tagged("BIP0340/aux", aux)))
    rand = _tagged("BIP0340/nonce", t + pub[0].to_bytes(32, "big") + msg32)
    k0 = int.from_bytes(rand, "big") % _N
    if k0 == 0:
        raise ValueError("bad nonce")
    r_point = _mul(k0)
    k = k0 if r_point[1] % 2 == 0 else _N - k0
    e = int.from_bytes(_tagged(
        "BIP0340/challenge",
        r_point[0].to_bytes(32, "big") + pub[0].to_bytes(32, "big") + msg32),
        "big") % _N
    sig = r_point[0].to_bytes(32, "big") + ((k + e * d) % _N).to_bytes(32, "big")
    return sig


# bech32 (BIP173) for npub/nsec
_CHARSET = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"


def _bech32_polymod(values):
    gen = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
    chk = 1
    for v in values:
        b = chk >> 25
        chk = (chk & 0x1ffffff) << 5 ^ v
        for i in range(5):
            if (b >> i) & 1:
                chk ^= gen[i]
    return chk


def _convertbits(data, frm, to, pad=True):
    acc = bits = 0
    out = []
    maxv = (1 << to) - 1
    for value in data:
        acc = (acc << frm) | value
        bits += frm
        while bits >= to:
            bits -= to
            out.append((acc >> bits) & maxv)
    if pad and bits:
        out.append((acc << (to - bits)) & maxv)
    return out


def bech32_encode(hrp, payload: bytes) -> str:
    data = _convertbits(payload, 8, 5)
    values = [ord(c) >> 5 for c in hrp] + [0] + \
        [ord(c) & 31 for c in hrp] + data
    polymod = _bech32_polymod(values + [0] * 6) ^ 1
    checksum = [(polymod >> 5 * (5 - i)) & 31 for i in range(6)]
    return hrp + "1" + "".join(_CHARSET[d] for d in data + checksum)


def bech32_decode(text):
    text = text.strip().lower()
    pos = text.rfind("1")
    hrp, data = text[:pos], [_CHARSET.index(c) for c in text[pos + 1:]]
    return hrp, bytes(_convertbits(data[:-6], 5, 8, False))


class Identity:
    def __init__(self, privkey: bytes):
        self.privkey = privkey
        self.pubkey = _mul(int.from_bytes(privkey, "big"))[0].to_bytes(32, "big")

    @property
    def npub(self):
        return bech32_encode("npub", self.pubkey)

    @property
    def nsec(self):
        return bech32_encode("nsec", self.privkey)

    @classmethod
    def generate(cls):
        while True:
            key = secrets.token_bytes(32)
            if 1 <= int.from_bytes(key, "big") < _N:
                return cls(key)

    @classmethod
    def load(cls, path):
        if os.path.exists(path):
            text = open(path).read().strip()
            if text.startswith("nsec1"):
                return cls(bech32_decode(text)[1])
            return cls(bytes.fromhex(text))
        ident = cls.generate()
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        with open(path, "w") as f:
            f.write(ident.nsec + "\n")
        os.chmod(path, 0o600)
        return ident

    def sign_event(self, kind, tags, content):
        event = {"pubkey": self.pubkey.hex(), "created_at": int(time.time()),
                 "kind": kind, "tags": tags, "content": content}
        serialized = json.dumps(
            [0, event["pubkey"], event["created_at"], kind, tags, content],
            separators=(",", ":"), ensure_ascii=False)
        event["id"] = hashlib.sha256(serialized.encode()).hexdigest()
        event["sig"] = bip340_sign(
            self.privkey, bytes.fromhex(event["id"])).hex()
        return event


# ---------------------------------------------------------------------------
# Minimal WebSocket client (RFC6455, client-masked)
# ---------------------------------------------------------------------------
class WSClient:
    def __init__(self, url, timeout=10.0):
        parsed = urlparse(url)
        if parsed.scheme not in ("ws", ""):
            raise ValueError("only ws:// supported (use a local/tunnel endpoint)")
        host = parsed.hostname or "127.0.0.1"
        port = parsed.port or 80
        path = parsed.path or "/"
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.buf = b""
        key = base64.b64encode(secrets.token_bytes(16)).decode()
        self.sock.sendall((
            f"GET {path} HTTP/1.1\r\nHost: {host}:{port}\r\n"
            "Upgrade: websocket\r\nConnection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
        ).encode())
        while b"\r\n\r\n" not in self.buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise ConnectionError("handshake closed")
            self.buf += chunk
        head, self.buf = self.buf.split(b"\r\n\r\n", 1)
        if b"101" not in head.split(b"\r\n")[0]:
            raise ConnectionError(f"handshake failed: {head[:120]!r}")
        self.lock = threading.Lock()

    def send(self, opcode, payload: bytes):
        mask = secrets.token_bytes(4)
        header = bytes([0x80 | opcode])
        n = len(payload)
        if n < 126:
            header += bytes([0x80 | n])
        elif n < 65536:
            header += bytes([0x80 | 126]) + struct.pack(">H", n)
        else:
            header += bytes([0x80 | 127]) + struct.pack(">Q", n)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        with self.lock:
            self.sock.sendall(header + mask + masked)

    def send_text(self, text):
        self.send(0x1, text.encode())

    def send_binary(self, data):
        self.send(0x2, data)

    def _read(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise ConnectionError("closed")
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def recv(self):
        """Returns (opcode, payload); answers pings itself."""
        fragments = []
        frag_opcode = None
        while True:
            b0, b1 = self._read(2)
            fin, opcode = b0 & 0x80, b0 & 0x0F
            masked, n = b1 & 0x80, b1 & 0x7F
            if n == 126:
                n = struct.unpack(">H", self._read(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", self._read(8))[0]
            mask = self._read(4) if masked else None
            payload = self._read(n)
            if mask:
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
            if opcode == 0x9:
                self.send(0xA, payload)
                continue
            if opcode == 0x8:
                raise ConnectionError("server closed")
            if opcode != 0x0:
                frag_opcode = opcode
            fragments.append(payload)
            if fin:
                return frag_opcode, b"".join(fragments)

    def close(self):
        try:
            self.send(0x8, b"")
            self.sock.close()
        except OSError:
            pass


# ---------------------------------------------------------------------------
# Protocol v2 chunk codec (mirror of protocol.rs / protocol_v2.gd)
# ---------------------------------------------------------------------------
def _varint(n):
    out = b""
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out += bytes([b | 0x80])
        else:
            return out + bytes([b])


def _zigzag(n):
    return _varint((n << 1) ^ (n >> 63) if n >= 0 else ((-n << 1) - 1))


def _frame(frame_type, seq, payload):
    body = bytes([2, frame_type]) + _varint(seq) + payload
    crc = binascii.crc32(body) & 0xFFFFFFFF
    return body + struct.pack("<I", crc)


class _Reader:
    def __init__(self, data):
        self.data, self.pos = data, 0

    def varint(self):
        result = shift = 0
        while True:
            b = self.data[self.pos]
            self.pos += 1
            result |= (b & 0x7F) << shift
            if not b & 0x80:
                return result
            shift += 7

    def zigzag(self):
        n = self.varint()
        return (n >> 1) ^ -(n & 1)

    def u8(self):
        v = self.data[self.pos]
        self.pos += 1
        return v


BLOCK_NAMES = {0: "air", 1: "grass", 2: "dirt", 3: "stone", 4: "log",
               5: "leaves", 6: "sand", 7: "planks", 8: "ember", 9: "cobble",
               10: "workbench", 11: "furnace", 12: "snow", 13: "mud",
               14: "ashen_clay", 15: "gravel", 16: "dark_log",
               17: "dark_leaves", 18: "thornbush", 19: "coal_ore",
               20: "copper_ore", 21: "iron_ore", 22: "gold_ore",
               23: "starglass_ore", 24: "bedrock", 25: "froststone",
               26: "ashstone", 27: "mossstone", 28: "graveslate",
               29: "oak_log", 30: "oak_leaves", 32: "farmland", 73: "chest",
               81: "bed"}
# What mining yields (client-side drop table, mirrors main.gd
# block_drop() and MinecraftRules.agent_drop_table() /
# agent_drop_counts()). Ores drop RAW materials -- coal 107, raw
# copper 108, raw graveiron 109, raw gold 351, starglass 352 --
# never the essence ids 280-286 (docs/CORE_LOOP_AUDIT.md #4).
# Chance drops (leaves -> apple 12%) are omitted: the agent must
# not guarantee them, so leaves yield nothing here.
DROPS = {1: 2, 3: 9, 12: 2, 19: 107, 20: 108, 21: 109,
         22: 351, 23: 352}
DROP_COUNTS = {19: 2, 20: 2, 23: 2}  # default count is 1
UNBREAKABLE = {24, 95, 96}  # bedrock, water, lava (required_tool)
NO_DROP = {5, 17, 30, 31}   # leaf blocks: chance drop only, see above
# Harvest tiers, mirroring MinecraftRules.required_tool(): block ->
# minimum pickaxe tier before it drops anything. Tier 1 = wooden
# pick (101), tier 2 = stone pick (104) or better, tier 3 =
# graveiron pick (355). Wrong tier still breaks the block in game
# but yields no drop; Bot.mine() refuses by default so an agent
# cannot silently waste an ore (pass force=True for game parity).
PICK_TIERS = {101: 1, 104: 2, 355: 3}
REQUIRED_PICK_TIER = {
    **{block: 2 for block in (21, 22, 23, 8)},          # iron/gold/
    #                                                     starglass/ember
    **{block: 1 for block in (3, 9, 11, 19, 20, 25, 26, 27, 28,
                              74, 75, 34, 35, 36, 77, 97)},
}
RECIPES = {  # name -> (out_item, out_count, {in_item: count}, needs_bench)
    "planks": (7, 4, {4: 1}, False),
    "sticks": (100, 4, {7: 2}, False),
    "workbench": (10, 1, {7: 4}, False),
    "wooden_pickaxe": (101, 1, {7: 3, 100: 2}, True),
    "wooden_axe": (102, 1, {7: 3, 100: 2}, True),
    "wooden_sword": (103, 1, {7: 2, 100: 1}, True),
    "stone_pickaxe": (104, 1, {9: 3, 100: 2}, True),
    "furnace": (11, 1, {9: 8}, True),
    # Shaped-grid staples in game (SHAPED_RECIPES) / list recipes in
    # MinecraftRules.core_loop_recipes(): chest 8 planks, bed
    # 3 wool (266) + 3 planks, wooden hoe 2 planks + 2 sticks
    # (main.gd RECIPES). All bench recipes.
    "chest": (73, 1, {7: 8}, True),
    "bed": (81, 1, {266: 3, 7: 3}, True),
    "hoe": (350, 1, {7: 2, 100: 2}, True),
    "bow": (359, 1, {100: 3, 320: 3}, True),
    "arrow": (362, 4, {100: 1, 272: 1}, True),
}
# Furnace-proximity recipes (main.gd RECIPES "furnace": true):
# smelting is what the raw ore drops above are for. Same tuple
# shape; craft() checks for a furnace block (11) nearby instead
# of a workbench.
FURNACE_RECIPES = {
    "copper_ingot": (300, 1, {108: 1, 107: 1}, False),
    "graveiron_ingot": (301, 1, {109: 1, 107: 1}, False),
    "gold_ingot": (302, 1, {351: 1, 107: 1}, False),
}
# Hunger restored, mirroring main.gd food_value() + CROPS food.
# Milk (273) is absent on purpose: eat_selected() treats it as a
# hollowing cure, not food, and the bot tracks no hollowing.
FOOD_VALUES = {105: 4, 106: 3, 268: 3, 269: 3, 270: 3, 271: 3,
               260: 6, 261: 10, 262: 8, 263: 14, 264: 8, 265: 2,
               **{420 + i: v for i, v in enumerate(
                   (4, 4, 3, 4, 3, 1, 0, 0, 0, 0, 0)) if v}}
MACHINE_BLOCKS = {84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94}


def can_harvest(block, held_item):
    """True when held_item meets the block's drop gate (rules
    can_harvest). held_item 0/None = bare hand."""
    if block in UNBREAKABLE:
        return False
    need = REQUIRED_PICK_TIER.get(block, 0)
    return need == 0 or PICK_TIERS.get(held_item, 0) >= need


def drop_for(block, held_item=None):
    """(drop_item|None, count) for mining block with held_item,
    mirroring block_drop(): crops 40..72 (species*3+stage) yield
    produce 420+species x2 when mature, seed 400+species x1 when
    not; unlisted blocks drop themselves."""
    if block in UNBREAKABLE or block in NO_DROP:
        return None, 0
    if not can_harvest(block, held_item):
        return None, 0
    if 40 <= block <= 72:
        species, stage = divmod(block - 40, 3)
        return (420 + species, 2) if stage >= 2 else (400 + species, 1)
    return DROPS.get(block, block), DROP_COUNTS.get(block, 1)
WALK_SPEED = 5.5   # blocks/s, same as a player
REACH = 6.0        # client reach; server allows 8


class Bot:
    def __init__(self, server_url, identity, name="ArgutaraAgent"):
        self.url, self.identity, self.name = server_url, identity, name
        self.ws = None
        self.peer = None
        self.pos = [8.5, 40.0, 8.5]
        self.yaw = 0.0
        self.pitch = 0.0
        self.health = 20
        self.hunger = 20
        self.spawn_point = None  # set by sleep(); local only, see there
        self.inventory = {}
        self.edits = {}
        self.chunks = {}
        self.mobs = []
        self.players = {}
        self.chat_log = []
        self.seq = 0
        self.alive = False
        self._edit_waiters = []
        self._lock = threading.Lock()

    # -- connection ---------------------------------------------------------
    def connect(self, timeout=15.0):
        self.ws = WSClient(self.url)
        self.alive = True
        threading.Thread(target=self._recv_loop, daemon=True).start()
        # v2 hello: chunk cap only; mob_state/edit stay JSON.
        self.ws.send_text(json.dumps(
            {"type": "hello", "min_version": 1, "max_version": 2, "caps": 1}))
        deadline = time.time() + timeout
        while time.time() < deadline:
            if self.peer is not None:
                return self
            time.sleep(0.05)
        raise TimeoutError("auth did not complete")

    def close(self):
        self.alive = False
        if self.ws:
            self.ws.close()

    def _recv_loop(self):
        try:
            while self.alive:
                opcode, payload = self.ws.recv()
                if opcode == 0x1:
                    self._on_text(json.loads(payload.decode()))
                elif opcode == 0x2:
                    self._on_binary(payload)
        except (ConnectionError, OSError, ValueError):
            self.alive = False

    def _on_text(self, msg):
        kind = msg.get("type")
        if kind == "auth_challenge":
            event = self.identity.sign_event(
                22242, [["challenge", msg["challenge"]]], "")
            self.ws.send_text(json.dumps(
                {"type": "auth_response", "event": event, "name": self.name}))
        elif kind == "auth_result":
            if msg.get("ok"):
                self.peer = msg["peer"]
                self._send_state()
            else:
                raise ConnectionError(msg.get("message", "auth rejected"))
        elif kind == "world_state":
            for x, y, z, block in msg.get("edits", []):
                self.edits[(x, y, z)] = block
        elif kind == "edit":
            key = (msg["x"], msg["y"], msg["z"])
            self.edits[key] = msg["block"]
            cx, cz = msg["x"] // 16, msg["z"] // 16
            if (cx, cz) in self.chunks and 0 <= msg["y"] < 64:
                data = self.chunks[(cx, cz)]
                data[(msg["y"] * 16 + (msg["z"] - cz * 16)) * 16
                     + (msg["x"] - cx * 16)] = msg["block"]
            with self._lock:
                self._edit_waiters = [w for w in self._edit_waiters
                                      if not w(key, msg["block"])]
        elif kind == "mob_state":
            self.mobs = [{"id": m[0], "kind": m[1], "pos": m[2],
                          "yaw": m[3], "hp": m[4]} for m in msg.get("mobs", [])]
        elif kind == "identity":
            self.players[msg["peer"]] = {"npub": msg.get("npub"),
                                          "name": msg.get("name")}
        elif kind == "player_state":
            self.players.setdefault(msg["peer"], {}).update(
                {"pos": msg.get("pos"), "yaw": msg.get("yaw")})
        elif kind == "peer_left":
            self.players.pop(msg["peer"], None)
        elif kind == "chat":
            self.chat_log.append(msg.get("text", ""))
        elif kind == "mob_died":
            if msg.get("killer") == self.peer:
                drop = msg.get("drop_item")
                if drop:
                    self.inventory[drop] = self.inventory.get(drop, 0) + 1
        elif kind == "mob_attack":
            self.health = max(0, self.health - int(msg.get("damage", 2)))

    def _on_binary(self, payload):
        if len(payload) < 7 or payload[0] != 2:
            return
        body, stored = payload[:-4], struct.unpack("<I", payload[-4:])[0]
        if binascii.crc32(body) & 0xFFFFFFFF != stored:
            return
        frame_type = payload[1]
        r = _Reader(payload[2:-4])
        r.varint()  # seq
        if frame_type == 3:  # chunk_data
            cx, cz = r.zigzag(), r.zigzag()
            height = r.varint()
            r.u8()  # light flag
            palette = [r.varint() for _ in range(r.varint())]
            data = bytearray()
            while len(data) < height * 256:
                run, idx = r.varint(), r.varint()
                data.extend([palette[idx]] * run)
            self.chunks[(cx, cz)] = data

    def _send_state(self):
        self.ws.send_text(json.dumps(
            {"type": "player_state", "pos": self.pos, "yaw": self.yaw}))

    # -- observation --------------------------------------------------------
    def request_chunk(self, cx, cz, wait=5.0):
        if (cx, cz) in self.chunks:
            return True
        self.seq += 1
        self.ws.send_binary(_frame(11, self.seq, _zigzag(cx) + _zigzag(cz)))
        deadline = time.time() + wait
        while time.time() < deadline:
            if (cx, cz) in self.chunks:
                return True
            time.sleep(0.02)
        return False

    def block_at(self, x, y, z):
        if (x, y, z) in self.edits:
            return self.edits[(x, y, z)]
        cx, cz = x // 16, z // 16
        if (cx, cz) not in self.chunks:
            if not self.request_chunk(cx, cz):
                return None
        if not (0 <= y < 64):
            return 0
        return self.chunks[(cx, cz)][(y * 16 + (z - cz * 16)) * 16 + (x - cx * 16)]

    def surface_y(self, x, z):
        for y in range(63, -1, -1):
            block = self.block_at(x, y, z)
            if block:
                return y
        return 0

    def observe(self, radius=8):
        px, py, pz = (math.floor(v) for v in self.pos)
        blocks = []
        for dx in range(-radius, radius + 1):
            for dz in range(-radius, radius + 1):
                for dy in range(-4, 5):
                    x, y, z = px + dx, py + dy, pz + dz
                    block = self.block_at(x, y, z)
                    if block:
                        blocks.append({"pos": [x, y, z], "block": block,
                                       "name": BLOCK_NAMES.get(block, str(block))})
        return {
            "peer": self.peer, "npub": self.identity.npub,
            "pos": self.pos, "yaw": self.yaw, "pitch": self.pitch,
            "health": self.health, "hunger": self.hunger,
            "inventory": {str(k): v for k, v in self.inventory.items()},
            "blocks": blocks, "entities": self.mobs,
            "players": {str(k): v for k, v in self.players.items()},
            "chat": self.chat_log[-20:],
        }

    # -- actions (all server-validated, player rules) -----------------------
    def look(self, yaw=None, pitch=None):
        if yaw is not None:
            self.yaw = yaw
        if pitch is not None:
            self.pitch = max(-1.55, min(1.55, pitch))
        self._send_state()
        return {"ok": True, "yaw": self.yaw, "pitch": self.pitch}

    def move_to(self, x, y, z, speed=WALK_SPEED):
        """Walk in straight steps at player speed; no teleporting."""
        speed = min(speed, WALK_SPEED)
        target = [float(x), float(y), float(z)]
        while True:
            delta = [target[i] - self.pos[i] for i in range(3)]
            dist = math.sqrt(sum(d * d for d in delta))
            if dist < 0.05:
                break
            step = min(dist, speed * 0.1)
            self.pos = [self.pos[i] + delta[i] / dist * step for i in range(3)]
            self.yaw = math.atan2(-delta[0], -delta[2])
            self._send_state()
            time.sleep(0.1)
        self.pos = target
        self._send_state()
        return {"ok": True, "pos": self.pos}

    def teleport_spawn(self):
        """Initial placement only: first player_state sets spawn."""
        x, z = math.floor(self.pos[0]), math.floor(self.pos[2])
        self.pos[1] = self.surface_y(x, z) + 1.0
        self._send_state()
        return {"ok": True, "pos": self.pos}

    def _edit(self, x, y, z, block, wait=3.0):
        done = threading.Event()
        result = {}

        def waiter(key, applied):
            if key == (x, y, z):
                result["block"] = applied
                done.set()
                return True
            return False

        with self._lock:
            self._edit_waiters.append(waiter)
        self.ws.send_text(json.dumps(
            {"type": "edit_request", "x": x, "y": y, "z": z, "block": block}))
        ok = done.wait(wait)
        return ok and result.get("block") == block

    def best_pick(self):
        """Highest-tier pickaxe in inventory, or None (bare hand)."""
        picks = [item for item in PICK_TIERS
                 if self.inventory.get(item, 0) > 0]
        return max(picks, key=lambda item: PICK_TIERS[item], default=None)

    def mine(self, x, y, z, held=None, force=False):
        """Mine one block. held defaults to the best pickaxe in
        inventory (a player would select it); pass held=0 for bare
        hand. If the held tool is below the block's harvest tier
        the mine is refused BEFORE breaking anything -- in game the
        block would break with no drop, silently wasting the ore.
        force=True restores that parity (breaks, drop None)."""
        block = self.block_at(x, y, z)
        if not block:
            return {"ok": False, "error": "nothing to mine"}
        if block in UNBREAKABLE:
            return {"ok": False, "error": f"block {block} is unbreakable"}
        if math.dist(self.pos, [x + 0.5, y + 0.5, z + 0.5]) > REACH:
            return {"ok": False, "error": "out of reach"}
        if held is None:
            held = self.best_pick()
        if not can_harvest(block, held) and not force:
            return {"ok": False, "harvest": False, "mined": block,
                    "error": f"needs pickaxe tier "
                             f"{REQUIRED_PICK_TIER.get(block, 0)} to drop "
                             f"(held {held}); not broken -- craft a "
                             f"better pick or pass force=True"}
        if not self._edit(x, y, z, 0):
            return {"ok": False, "error": "server refused edit (claim/rate/reach)"}
        drop, count = drop_for(block, held)
        if drop is not None and count:
            self.inventory[drop] = self.inventory.get(drop, 0) + count
        return {"ok": True, "mined": block, "name": BLOCK_NAMES.get(block),
                "drop": drop, "count": count, "held": held,
                "harvest": can_harvest(block, held)}

    def place(self, x, y, z, block):
        if self.inventory.get(block, 0) <= 0 and block < 100:
            return {"ok": False, "error": f"no block {block} in inventory"}
        if math.dist(self.pos, [x + 0.5, y + 0.5, z + 0.5]) > REACH:
            return {"ok": False, "error": "out of reach"}
        if not self._edit(x, y, z, block):
            return {"ok": False, "error": "server refused edit"}
        if block in self.inventory:
            self.inventory[block] -= 1
            if self.inventory[block] <= 0:
                del self.inventory[block]
        return {"ok": True, "placed": block}

    def _near_block(self, block):
        px, py, pz = (math.floor(v) for v in self.pos)
        return any(self.block_at(px + dx, py + dy, pz + dz) == block
                   for dx in range(-3, 4) for dy in range(-2, 3)
                   for dz in range(-3, 4))

    def craft(self, recipe):
        if recipe in FURNACE_RECIPES:
            out, count, inputs, _ = FURNACE_RECIPES[recipe]
            if not self._near_block(11):
                return {"ok": False, "error": "needs a furnace nearby"}
        elif recipe in RECIPES:
            out, count, inputs, bench = RECIPES[recipe]
            if bench and not self._near_block(10):
                return {"ok": False, "error": "needs a workbench nearby"}
        else:
            return {"ok": False,
                    "error": f"unknown recipe; have "
                             f"{sorted(RECIPES) + sorted(FURNACE_RECIPES)}"}
        for item, need in inputs.items():
            if self.inventory.get(item, 0) < need:
                return {"ok": False, "error": f"missing item {item} x{need}"}
        for item, need in inputs.items():
            self.inventory[item] -= need
            if self.inventory[item] <= 0:
                del self.inventory[item]
        self.inventory[out] = self.inventory.get(out, 0) + count
        return {"ok": True, "crafted": out, "count": count}

    def chat(self, text):
        self.ws.send_text(json.dumps({"type": "chat", "text": text[:500]}))
        return {"ok": True}

    def attack(self, mob_id, damage=4):
        self.ws.send_text(json.dumps(
            {"type": "attack_mob", "id": mob_id, "damage": damage}))
        return {"ok": True}

    # -- core-loop verbs --------------------------------------------------
    # Protocol reality (rust argutus-server + Godot host dispatch):
    # player_state / edit_request / chat / attack_mob / interact_mob /
    # interact_machine are the whole client->server surface. There is
    # NO eat, sleep, farm, shoot, or time-of-day verb, and remote chat
    # "/sleep" is relayed as text, never executed host-side. So:
    # eat/farm mirror the Godot client's own client-side systems
    # (hunger/inventory are client-side for humans too; farm edits go
    # through server-validated edit_request), interact uses the real
    # interact_mob/interact_machine verbs where they exist, and
    # sleep/shoot report their protocol limit instead of faking it.
    def eat(self, item=None):
        """Eat one food item (best in inventory if item is None).
        Mirrors eat_selected(): refused at full hunger, hunger
        capped at 20. Milk is a cure in game, not food -- refused."""
        if item is None:
            foods = [i for i in FOOD_VALUES
                     if self.inventory.get(i, 0) > 0]
            if not foods:
                return {"ok": False, "error": "no food in inventory"}
            item = max(foods, key=lambda i: FOOD_VALUES[i])
        value = FOOD_VALUES.get(item, 0)
        if value <= 0:
            return {"ok": False, "error": f"item {item} is not food"}
        if self.inventory.get(item, 0) <= 0:
            return {"ok": False, "error": f"no item {item} in inventory"}
        if self.hunger >= 20:
            return {"ok": False, "error": "hunger already full"}
        self.inventory[item] -= 1
        if self.inventory[item] <= 0:
            del self.inventory[item]
        self.hunger = min(20, self.hunger + value)
        return {"ok": True, "ate": item, "restored": value,
                "hunger": self.hunger}

    def sleep(self, x=None, y=None, z=None):
        """Attempt to sleep at a bed (coords, or nearest bed in
        reach). UNSUPPORTED by the protocol: time-of-day is a
        host/sim system with no client verb and no sync to agents,
        so the server clock cannot be advanced or even read here.
        Records the local spawn point (what a bed would set) and
        returns ok=False/unsupported=True -- never a fake dawn.
        Wiring point for Gord: a server "sleep" verb that runs
        MinecraftRules.sleep_verdict host-side and broadcasts time."""
        bed = None
        if x is not None:
            if self.block_at(x, y, z) == 81:
                bed = (x, y, z)
        else:
            px, py, pz = (math.floor(v) for v in self.pos)
            bed = next(((px + dx, py + dy, pz + dz)
                        for dx in range(-3, 4) for dy in range(-2, 3)
                        for dz in range(-3, 4)
                        if self.block_at(px + dx, py + dy, pz + dz) == 81),
                       None)
        if bed is None:
            return {"ok": False, "unsupported": True,
                    "error": "no bed in reach; and sleep has no "
                             "protocol verb (see docstring)"}
        if math.dist(self.pos, [bed[0] + 0.5, bed[1] + 0.5,
                                bed[2] + 0.5]) > REACH:
            return {"ok": False, "unsupported": True,
                    "error": "bed out of reach"}
        self.spawn_point = list(self.pos)
        return {"ok": False, "unsupported": True, "bed": list(bed),
                "spawn_point": self.spawn_point,
                "error": "protocol has no sleep/time verb: bed found "
                         "and spawn recorded locally, server time "
                         "unchanged"}

    def interact(self, x=None, y=None, z=None, item=None, mob_id=None):
        """Use a mob or block. Mobs and machines use the real
        protocol verbs (interact_mob / interact_machine, both
        reach-checked server-side). Bed delegates to sleep()
        (unsupported, see there). Chest storage and workbench/
        furnace UIs are client-side in game with no protocol
        surface: reported, not faked -- craft() already enforces
        bench/furnace proximity."""
        if mob_id is not None:
            if item is not None and self.inventory.get(item, 0) <= 0:
                return {"ok": False, "error": f"no item {item} in inventory"}
            self.ws.send_text(json.dumps(
                {"type": "interact_mob", "id": mob_id,
                 "item": item or 0}))
            # Godot client consumes the held item on mob interact.
            if item is not None and item >= 100:
                self.inventory[item] -= 1
                if self.inventory[item] <= 0:
                    del self.inventory[item]
            return {"ok": True, "interacted_mob": mob_id, "item": item}
        if x is None:
            return {"ok": False, "error": "interact needs x,y,z or mob_id"}
        block = self.block_at(x, y, z)
        if not block:
            return {"ok": False, "error": "nothing to interact with"}
        if math.dist(self.pos, [x + 0.5, y + 0.5, z + 0.5]) > REACH:
            return {"ok": False, "error": "out of reach"}
        if block == 81:
            return self.sleep(x, y, z)
        if block in MACHINE_BLOCKS:
            if item is not None and self.inventory.get(item, 0) <= 0:
                return {"ok": False, "error": f"no item {item} in inventory"}
            self.ws.send_text(json.dumps(
                {"type": "interact_machine", "pos": [x, y, z],
                 "item": item or 0}))
            return {"ok": True, "interacted_machine": block,
                    "pos": [x, y, z], "item": item}
        if block == 73:
            return {"ok": False, "unsupported": True, "block": block,
                    "error": "chest contents are client-side in game; "
                             "no protocol surface for agent storage"}
        if block in (10, 11):
            return {"ok": True, "block": block,
                    "note": "station in reach; use craft() "
                            "(proximity is enforced there)"}
        return {"ok": False, "unsupported": True, "block": block,
                "error": f"no agent interaction for block {block}"}

    def farm(self, x, y, z, seed=None):
        """Till / plant / harvest at a cell, mirroring
        try_farm_action(): hoe (350) tills grass/dirt/mud to
        farmland (32); a seed (400-410) plants crop stage 0 on
        farmland/grass/dirt/mud/consecrated ground (37) with air
        above; a crop block (40-72) is harvested via mine().
        All edits are server-validated edit_requests."""
        block = self.block_at(x, y, z)
        if block is None:
            return {"ok": False, "error": "unknown block (chunk not loaded)"}
        if 40 <= block <= 72:
            result = self.mine(x, y, z)
            result["farm_action"] = "harvest"
            return result
        if math.dist(self.pos, [x + 0.5, y + 0.5, z + 0.5]) > REACH:
            return {"ok": False, "error": "out of reach"}
        explicit_seed = seed is not None
        if seed is None:
            seeds = [i for i in range(400, 411)
                     if self.inventory.get(i, 0) > 0]
            seed = seeds[0] if seeds else None
        # Till before planting when both are possible: main allows
        # planting straight on grass, but farmland is the loop.
        # An explicit seed= means "plant now".
        if block in (1, 2, 13) and not explicit_seed \
                and self.inventory.get(350, 0) > 0:
            if not self._edit(x, y, z, 32):
                return {"ok": False, "error": "server refused till edit"}
            return {"ok": True, "farm_action": "till", "pos": [x, y, z]}
        if seed is not None and block in (32, 1, 2, 13, 37):
            if not 400 <= seed <= 410:
                return {"ok": False, "error": f"item {seed} is not a seed"}
            if self.inventory.get(seed, 0) <= 0:
                return {"ok": False, "error": f"no seed {seed} in inventory"}
            if self.block_at(x, y + 1, z) != 0:
                return {"ok": False, "error": "cell above soil is not air"}
            if not self._edit(x, y + 1, z, 40 + (seed - 400) * 3):
                return {"ok": False, "error": "server refused plant edit"}
            self.inventory[seed] -= 1
            if self.inventory[seed] <= 0:
                del self.inventory[seed]
            return {"ok": True, "farm_action": "plant", "seed": seed,
                    "crop": 40 + (seed - 400) * 3, "pos": [x, y + 1, z]}
        if block in (1, 2, 13):
            if self.inventory.get(350, 0) <= 0:
                return {"ok": False,
                        "error": "tilling needs a hoe (350); craft 'hoe'"}
            if not self._edit(x, y, z, 32):
                return {"ok": False, "error": "server refused till edit"}
            return {"ok": True, "farm_action": "till", "pos": [x, y, z]}
        return {"ok": False,
                "error": f"cannot farm block {block} "
                         f"(till grass/dirt/mud, plant on soil, "
                         f"harvest a crop)"}

    def shoot(self, mob_id, draw_seconds=1.0):
        """Fire a bow (359) at a mob, consuming one arrow (362).
        Damage mirrors MinecraftRules.bow_shot(): power from draw
        (full at 1.0s), damage ceil(power*3*2), min power 0.1.
        PROTOCOL LIMIT: there is no projectile verb; the only
        damage path is attack_mob, which the server reach-checks
        at 8 blocks. Beyond that this returns unsupported WITHOUT
        consuming an arrow -- true ranged fire needs a server
        projectile verb (wiring point for Gord)."""
        if self.inventory.get(359, 0) <= 0:
            return {"ok": False, "error": "no bow (359) in inventory"}
        if self.inventory.get(362, 0) <= 0:
            return {"ok": False, "error": "no arrows (362) in inventory"}
        t = max(0.0, min(1.0, draw_seconds))  # full charge = 20 ticks
        power = max(0.0, min(1.0, (t * t + 2.0 * t) / 3.0))
        if power < 0.1:
            return {"ok": False, "error": "draw too short"}
        mob = next((m for m in self.mobs if m["id"] == mob_id), None)
        if mob is None:
            return {"ok": False, "error": f"mob {mob_id} not observed"}
        dist = math.dist(self.pos, mob["pos"])
        if dist > 8.0:  # server attack_mob REACH
            return {"ok": False, "unsupported": True, "distance": dist,
                    "error": "no projectile verb in protocol; "
                             "attack_mob is reach-capped at 8 blocks, "
                             "arrow not consumed"}
        damage = math.ceil(power * 3.0 * 2.0)
        self.inventory[362] -= 1
        if self.inventory[362] <= 0:
            del self.inventory[362]
        self.ws.send_text(json.dumps(
            {"type": "attack_mob", "id": mob_id, "damage": damage}))
        return {"ok": True, "shot": mob_id, "damage": damage,
                "power": power, "distance": dist,
                "note": "delivered via attack_mob (no projectile verb)"}

    def action(self, spec):
        """Dispatch one JSON action dict (HTTP/CLI surface)."""
        kind = spec.get("action")
        if kind == "observe":
            return self.observe(int(spec.get("radius", 8)))
        if kind == "move":
            return self.move_to(spec["x"], spec["y"], spec["z"],
                                float(spec.get("speed", WALK_SPEED)))
        if kind == "look":
            return self.look(spec.get("yaw"), spec.get("pitch"))
        if kind == "mine":
            return self.mine(int(spec["x"]), int(spec["y"]), int(spec["z"]),
                             spec.get("held"), bool(spec.get("force")))
        if kind == "place":
            return self.place(int(spec["x"]), int(spec["y"]), int(spec["z"]),
                              int(spec["block"]))
        if kind == "craft":
            return self.craft(spec["recipe"])
        if kind == "chat":
            return self.chat(spec["text"])
        if kind == "attack":
            return self.attack(int(spec["mob_id"]), int(spec.get("damage", 4)))
        if kind == "eat":
            return self.eat(spec.get("item"))
        if kind == "sleep":
            return self.sleep(spec.get("x"), spec.get("y"), spec.get("z"))
        if kind == "interact":
            return self.interact(spec.get("x"), spec.get("y"),
                                 spec.get("z"), spec.get("item"),
                                 spec.get("mob_id"))
        if kind == "farm":
            return self.farm(int(spec["x"]), int(spec["y"]),
                             int(spec["z"]), spec.get("seed"))
        if kind == "shoot":
            return self.shoot(int(spec["mob_id"]),
                              float(spec.get("draw_seconds", 1.0)))
        if kind == "spawn":
            return self.teleport_spawn()
        return {"ok": False, "error": f"unknown action {kind!r}"}


# ---------------------------------------------------------------------------
# Local HTTP control surface + CLI
# ---------------------------------------------------------------------------
def serve(bot, port):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def _reply(self, obj, code=200):
            body = json.dumps(obj).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            parsed = urlparse(self.path)
            if parsed.path == "/observe":
                radius = int(parse_qs(parsed.query).get("radius", [8])[0])
                self._reply(bot.observe(radius))
            elif parsed.path == "/health":
                self._reply({"ok": bot.alive, "peer": bot.peer,
                             "npub": bot.identity.npub})
            else:
                self._reply({"ok": False, "error": "GET /observe or /health"}, 404)

        def do_POST(self):
            if urlparse(self.path).path != "/action":
                return self._reply({"ok": False, "error": "POST /action"}, 404)
            length = int(self.headers.get("Content-Length", 0))
            try:
                spec = json.loads(self.rfile.read(length) or b"{}")
                self._reply(bot.action(spec))
            except Exception as exc:  # honest error surface for agents
                self._reply({"ok": False, "error": str(exc)}, 400)

    print(f"agent API on http://127.0.0.1:{port} "
          f"(GET /observe, POST /action) npub={bot.identity.npub}")
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()


def example(server, key_path):
    """Example bot: spawn, look around, mine a log, craft planks, chat."""
    bot = Bot(server, Identity.load(key_path), name="ExampleBot").connect()
    print("joined as", bot.identity.npub, "peer", bot.peer)
    print(bot.teleport_spawn())
    obs = bot.observe(radius=6)
    print(f"observe: {len(obs['blocks'])} blocks, "
          f"{len(obs['entities'])} entities, pos {obs['pos']}")
    logs = [b for b in obs["blocks"] if b["block"] in (4, 16, 29)]
    if logs:
        target = min(logs, key=lambda b: math.dist(bot.pos, b["pos"]))
        x, y, z = target["pos"]
        bot.move_to(x + 1.5, bot.pos[1], z + 0.5)
        print("mine:", bot.mine(x, y, z))
        print("craft:", bot.craft("planks"))
    bot.chat("hello from an Argutara agent")
    time.sleep(0.5)
    print("inventory:", bot.inventory)
    bot.close()
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description="Argutara agent API")
    sub = parser.add_subparsers(dest="cmd", required=True)
    for name in ("keygen", "serve", "example"):
        p = sub.add_parser(name)
        p.add_argument("--key", default=os.path.expanduser(
            "~/.config/argutara/agent.nsec"))
        if name != "keygen":
            p.add_argument("--server", default="ws://127.0.0.1:7777")
        if name == "serve":
            p.add_argument("--port", type=int, default=8790)
    args = parser.parse_args(argv)
    if args.cmd == "keygen":
        ident = Identity.load(args.key)
        print(ident.npub)
        return 0
    if args.cmd == "example":
        return example(args.server, args.key)
    bot = Bot(args.server, Identity.load(args.key)).connect()
    bot.teleport_spawn()
    serve(bot, args.port)
    return 0


if __name__ == "__main__":
    sys.exit(main())
