//! Binary wire protocol v2 — Rust mirror of godot/scripts/protocol_v2.gd.
//!
//! Frame: [version u8 = 2][type u8][seq varint][payload][crc32 u32 LE].
//! Varints are unsigned LEB128, signed values zigzag. The server
//! negotiates per client: hello (binary or v1 JSON) -> hello_ack;
//! v2 clients get edit_batch / entity_snapshot / chunk_data binary
//! frames, everyone else keeps exact v1 JSON text. Auth, chat and
//! player_state stay JSON on both versions (no v2 form by design).
//! Decoders never panic on hostile input: bounds, count caps and CRC
//! are checked and reported as Err.

pub const VERSION: u64 = 2;
pub const MIN_VERSION: u64 = 1;
pub const MAX_VERSION: u64 = 2;
pub const CAP_CHUNK: u64 = 1;
pub const CAP_DELTA: u64 = 2;
pub const CAP_ENTITIES: u64 = 4;
pub const CAP_ALL: u64 = CAP_CHUNK | CAP_DELTA | CAP_ENTITIES;

const TYPE_HELLO: u8 = 1;
const TYPE_HELLO_ACK: u8 = 2;
const TYPE_CHUNK: u8 = 3;
const TYPE_EDIT_BATCH: u8 = 5;
const TYPE_ENTITY_SNAPSHOT: u8 = 6;
const TYPE_ENTITY_DELTA: u8 = 7;
const TYPE_PING: u8 = 8;
const TYPE_PONG: u8 = 9;
const TYPE_ERROR: u8 = 10;
const TYPE_CHUNK_REQUEST: u8 = 11;

const MAX_PACKET_BYTES: usize = 4 * 1024 * 1024;
const MAX_EDITS: u64 = 65536;
const MAX_ENTITIES: u64 = 4096;
const MAX_STRING_BYTES: u64 = 4096;
const CHUNK_XZ: usize = 16;
const MAX_HEIGHT: usize = 256;

#[derive(Debug, Clone, PartialEq)]
pub enum Frame {
    Hello {
        seq: u64,
        min_version: u64,
        max_version: u64,
        caps: u64,
        name: String,
    },
    HelloAck {
        seq: u64,
        chosen_version: u64,
        caps: u64,
    },
    Chunk {
        seq: u64,
        cx: i64,
        cz: i64,
        height: usize,
        data: Vec<u8>,
    },
    EditBatch {
        seq: u64,
        edits: Vec<(i64, i64, i64, u64)>,
    },
    EntitySnapshot {
        seq: u64,
        tick: u64,
        entities: Vec<Entity>,
    },
    EntityDelta {
        seq: u64,
        base_tick: u64,
        tick: u64,
        removed: Vec<u64>,
        entities: Vec<Entity>,
    },
    ChunkRequest {
        seq: u64,
        cx: i64,
        cz: i64,
    },
    Ping {
        seq: u64,
        nonce: u64,
    },
    Pong {
        seq: u64,
        nonce: u64,
    },
    Error {
        seq: u64,
        code: u64,
        message: String,
    },
}

#[derive(Debug, Clone, PartialEq)]
pub struct Entity {
    pub id: u64,
    pub kind: String,
    pub pos: [f64; 3],
    pub yaw: f64,
    pub hp: i64,
    pub flags: u8,
}

/// v2 only when the peer's range includes it; otherwise v1 JSON.
pub fn negotiate(remote_min: u64, remote_max: u64, remote_caps: u64) -> (u64, u64) {
    if remote_max >= VERSION && remote_min <= VERSION {
        (VERSION, remote_caps & CAP_ALL)
    } else {
        (1, 0)
    }
}

pub fn crc32(bytes: &[u8]) -> u32 {
    let mut table = [0u32; 256];
    for (i, entry) in table.iter_mut().enumerate() {
        let mut c = i as u32;
        for _ in 0..8 {
            c = if c & 1 != 0 {
                (c >> 1) ^ 0xEDB8_8320
            } else {
                c >> 1
            };
        }
        *entry = c;
    }
    let mut crc = 0xFFFF_FFFFu32;
    for &byte in bytes {
        crc = table[((crc ^ byte as u32) & 0xff) as usize] ^ (crc >> 8);
    }
    crc ^ 0xFFFF_FFFF
}

struct Writer(Vec<u8>);

impl Writer {
    fn u8(&mut self, value: u8) {
        self.0.push(value);
    }
    fn varint(&mut self, mut value: u64) {
        loop {
            let byte = (value & 0x7f) as u8;
            value >>= 7;
            if value == 0 {
                self.0.push(byte);
                return;
            }
            self.0.push(byte | 0x80);
        }
    }
    fn zigzag(&mut self, value: i64) {
        self.varint(((value << 1) ^ (value >> 63)) as u64);
    }
    fn string(&mut self, value: &str) {
        self.varint(value.len() as u64);
        self.0.extend_from_slice(value.as_bytes());
    }
    fn frame(self, frame_type: u8, seq: u64) -> Vec<u8> {
        let mut out = Vec::with_capacity(self.0.len() + 8);
        out.push(VERSION as u8);
        out.push(frame_type);
        let mut head = Writer(Vec::new());
        head.varint(seq);
        out.extend_from_slice(&head.0);
        out.extend_from_slice(&self.0);
        let crc = crc32(&out);
        out.extend_from_slice(&crc.to_le_bytes());
        out
    }
}

struct Reader<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    fn u8(&mut self) -> Result<u8, String> {
        let value = *self.data.get(self.pos).ok_or("unexpected end of packet")?;
        self.pos += 1;
        Ok(value)
    }
    fn varint(&mut self) -> Result<u64, String> {
        let mut result: u64 = 0;
        let mut shift = 0u32;
        for _ in 0..10 {
            let byte = self.u8().map_err(|_| "truncated varint")?;
            if shift == 63 && byte & 0x7e != 0 {
                return Err("varint overflow".into());
            }
            result |= ((byte & 0x7f) as u64) << shift;
            if byte & 0x80 == 0 {
                return Ok(result);
            }
            shift += 7;
            if shift > 63 {
                return Err("varint too long".into());
            }
        }
        Err("varint too long".into())
    }
    fn zigzag(&mut self) -> Result<i64, String> {
        let u = self.varint()?;
        Ok(((u >> 1) as i64) ^ -((u & 1) as i64))
    }
    fn string(&mut self) -> Result<String, String> {
        let length = self.varint()?;
        if length > MAX_STRING_BYTES || length as usize > self.data.len() - self.pos {
            return Err("bad string length".into());
        }
        let text =
            String::from_utf8_lossy(&self.data[self.pos..self.pos + length as usize]).into_owned();
        self.pos += length as usize;
        Ok(text)
    }
}

#[allow(dead_code)] // codec completeness; ws opcode already splits binary
pub fn is_binary_packet(bytes: &[u8]) -> bool {
    bytes.len() >= 7 && bytes[0] == VERSION as u8 && matches!(bytes[1], 1..=11)
}

fn read_entities(r: &mut Reader) -> Result<Vec<Entity>, String> {
    let kind_count = r.varint()?;
    if kind_count > 256 {
        return Err("bad entity kind count".into());
    }
    let mut kinds = Vec::new();
    for _ in 0..kind_count {
        kinds.push(r.string()?);
    }
    let count = r.varint()?;
    if count > MAX_ENTITIES {
        return Err("bad entity count".into());
    }
    let mut entities = Vec::new();
    for _ in 0..count {
        let id = r.varint()?;
        let kind = r.varint()? as usize;
        let pos = [
            r.zigzag()? as f64 / 1000.0,
            r.zigzag()? as f64 / 1000.0,
            r.zigzag()? as f64 / 1000.0,
        ];
        let yaw = r.zigzag()? as f64 / 1000.0;
        let hp = r.zigzag()?;
        let flags = r.u8()?;
        let kind = kinds.get(kind).ok_or("bad entity kind index")?.clone();
        entities.push(Entity {
            id,
            kind,
            pos,
            yaw,
            hp,
            flags,
        });
    }
    Ok(entities)
}

pub fn decode(bytes: &[u8]) -> Result<Frame, String> {
    if bytes.len() < 7 {
        return Err("packet too short".into());
    }
    if bytes.len() > MAX_PACKET_BYTES {
        return Err("packet too large".into());
    }
    if bytes[0] != VERSION as u8 {
        return Err(format!("unsupported protocol version {}", bytes[0]));
    }
    let frame_type = bytes[1];
    let body = &bytes[..bytes.len() - 4];
    let stored = u32::from_le_bytes(bytes[bytes.len() - 4..].try_into().unwrap());
    if crc32(body) != stored {
        return Err("crc mismatch".into());
    }
    let mut r = Reader { data: body, pos: 2 };
    let seq = r.varint()?;
    let frame = match frame_type {
        TYPE_HELLO | TYPE_HELLO_ACK => {
            let min_version = r.varint()?;
            let max_version = r.varint()?;
            let caps = r.varint()?;
            let name = r.string()?;
            if frame_type == TYPE_HELLO {
                Frame::Hello {
                    seq,
                    min_version,
                    max_version,
                    caps,
                    name,
                }
            } else {
                let chosen_version = r.varint()?;
                Frame::HelloAck {
                    seq,
                    chosen_version,
                    caps,
                }
            }
        }
        TYPE_CHUNK => {
            let cx = r.zigzag()?;
            let cz = r.zigzag()?;
            let height = r.varint()? as usize;
            if height == 0 || height > MAX_HEIGHT {
                return Err("bad chunk height".into());
            }
            let _flags = r.u8()?;
            let palette_count = r.varint()?;
            if palette_count == 0 || palette_count > 8192 {
                return Err("bad palette size".into());
            }
            let mut palette = Vec::new();
            for _ in 0..palette_count {
                palette.push(r.varint()?);
            }
            let total = CHUNK_XZ * CHUNK_XZ * height;
            let mut data = vec![0u8; total];
            let mut filled = 0usize;
            while filled < total {
                let run = r.varint()? as usize;
                let index = r.varint()? as usize;
                if run == 0 || filled + run > total || index >= palette.len() {
                    return Err("bad chunk run".into());
                }
                let block = (palette[index] & 0xff) as u8;
                data[filled..filled + run].fill(block);
                filled += run;
            }
            Frame::Chunk {
                seq,
                cx,
                cz,
                height,
                data,
            }
        }
        TYPE_EDIT_BATCH => {
            let count = r.varint()?;
            if count > MAX_EDITS {
                return Err("bad edit count".into());
            }
            let mut edits = Vec::new();
            for _ in 0..count {
                edits.push((r.zigzag()?, r.zigzag()?, r.zigzag()?, r.varint()?));
            }
            Frame::EditBatch { seq, edits }
        }
        TYPE_ENTITY_SNAPSHOT => {
            let tick = r.varint()?;
            let entities = read_entities(&mut r)?;
            Frame::EntitySnapshot {
                seq,
                tick,
                entities,
            }
        }
        TYPE_ENTITY_DELTA => {
            let base_tick = r.varint()?;
            let tick = r.varint()?;
            let removed_count = r.varint()?;
            if removed_count > MAX_ENTITIES {
                return Err("bad removed count".into());
            }
            let mut removed = Vec::new();
            for _ in 0..removed_count {
                removed.push(r.varint()?);
            }
            let entities = read_entities(&mut r)?;
            Frame::EntityDelta {
                seq,
                base_tick,
                tick,
                removed,
                entities,
            }
        }
        TYPE_CHUNK_REQUEST => Frame::ChunkRequest {
            seq,
            cx: r.zigzag()?,
            cz: r.zigzag()?,
        },
        TYPE_PING => Frame::Ping {
            seq,
            nonce: r.varint()?,
        },
        TYPE_PONG => Frame::Pong {
            seq,
            nonce: r.varint()?,
        },
        TYPE_ERROR => Frame::Error {
            seq,
            code: r.varint()?,
            message: r.string()?,
        },
        other => return Err(format!("unknown packet type {other}")),
    };
    if r.pos != body.len() {
        return Err("trailing bytes in packet".into());
    }
    Ok(frame)
}

pub fn encode_hello_ack(chosen_version: u64, seq: u64, name: &str) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.varint(MIN_VERSION);
    w.varint(MAX_VERSION);
    w.varint(CAP_ALL);
    w.string(name);
    w.varint(chosen_version);
    w.frame(TYPE_HELLO_ACK, seq)
}

pub fn encode_edit_batch(edits: &[(i64, i64, i64, u64)], seq: u64) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.varint(edits.len() as u64);
    for &(x, y, z, block) in edits {
        w.zigzag(x);
        w.zigzag(y);
        w.zigzag(z);
        w.varint(block);
    }
    w.frame(TYPE_EDIT_BATCH, seq)
}

fn write_entities(w: &mut Writer, entities: &[Entity]) {
    let mut kinds: Vec<&str> = Vec::new();
    for entity in entities {
        if !kinds.contains(&entity.kind.as_str()) {
            kinds.push(entity.kind.as_str());
        }
    }
    w.varint(kinds.len() as u64);
    for kind in &kinds {
        w.string(kind);
    }
    w.varint(entities.len() as u64);
    for entity in entities {
        w.varint(entity.id);
        w.varint(kinds.iter().position(|k| *k == entity.kind).unwrap_or(0) as u64);
        for axis in entity.pos {
            w.zigzag((axis * 1000.0).round() as i64);
        }
        w.zigzag((entity.yaw * 1000.0).round() as i64);
        w.zigzag(entity.hp);
        w.u8(entity.flags);
    }
}

pub fn encode_entity_snapshot(tick: u64, entities: &[Entity], seq: u64) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.varint(tick);
    write_entities(&mut w, entities);
    w.frame(TYPE_ENTITY_SNAPSHOT, seq)
}

/// Delta against `base_tick`: changed/new entities + removed ids.
/// Mirror of protocol_v2.gd encode_entity_delta, byte for byte.
pub fn encode_entity_delta(
    base_tick: u64,
    tick: u64,
    changed: &[Entity],
    removed: &[u64],
    seq: u64,
) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.varint(base_tick);
    w.varint(tick);
    w.varint(removed.len() as u64);
    for id in removed {
        w.varint(*id);
    }
    write_entities(&mut w, changed);
    w.frame(TYPE_ENTITY_DELTA, seq)
}

/// Per-client live entity sync: diffs each mob_state against what
/// this client was last sent. First send, every 25th send, and
/// after request_snapshot() (client refused a wrong-base delta)
/// go out as full snapshots; the rest are deltas incl. removals.
/// Mirrors the GDScript session logic in protocol_v2.gd.
#[derive(Default)]
pub struct EntitySync {
    prev: std::collections::HashMap<u64, Entity>,
    prev_tick: Option<u64>,
    since_snapshot: u32,
    force_snapshot: bool,
}

impl EntitySync {
    pub fn request_snapshot(&mut self) {
        self.force_snapshot = true;
    }

    pub fn encode(&mut self, tick: u64, entities: &[Entity], seq: u64) -> Vec<u8> {
        let tick = match self.prev_tick {
            Some(prev) if tick <= prev => prev + 1,
            _ => tick,
        };
        let current: std::collections::HashMap<u64, Entity> =
            entities.iter().map(|e| (e.id, e.clone())).collect();
        let changed: Vec<Entity> = entities
            .iter()
            .filter(|e| match self.prev.get(&e.id) {
                None => true,
                Some(old) => {
                    old.kind != e.kind
                        || old.hp != e.hp
                        || old.flags != e.flags
                        || (old.yaw - e.yaw).abs() > 0.01
                        || old
                            .pos
                            .iter()
                            .zip(e.pos.iter())
                            .map(|(a, b)| (a - b).powi(2))
                            .sum::<f64>()
                            .sqrt()
                            > 0.01
                }
            })
            .cloned()
            .collect();
        let mut removed: Vec<u64> = self
            .prev
            .keys()
            .filter(|id| !current.contains_key(id))
            .copied()
            .collect();
        removed.sort_unstable();
        let snapshot = self.force_snapshot
            || self.prev_tick.is_none()
            || self.since_snapshot >= 25
            || (entities.len() >= 8 && changed.len() + removed.len() >= entities.len());
        let bytes = if snapshot {
            self.since_snapshot = 0;
            encode_entity_snapshot(tick, entities, seq)
        } else {
            self.since_snapshot += 1;
            encode_entity_delta(self.prev_tick.unwrap_or(0), tick, &changed, &removed, seq)
        };
        self.force_snapshot = false;
        self.prev = current;
        self.prev_tick = Some(tick);
        bytes
    }
}

/// Palette + RLE chunk frame, index order (y*16 + z)*16 + x — the
/// same layout argutus-core generate_chunk produces.
pub fn encode_chunk(cx: i64, cz: i64, data: &[u8], seq: u64) -> Option<Vec<u8>> {
    let column = CHUNK_XZ * CHUNK_XZ;
    if data.is_empty() || data.len() % column != 0 {
        return None;
    }
    let height = data.len() / column;
    if height == 0 || height > MAX_HEIGHT {
        return None;
    }
    let mut palette: Vec<u8> = Vec::new();
    for &block in data {
        if !palette.contains(&block) {
            palette.push(block);
        }
    }
    let mut w = Writer(Vec::new());
    w.zigzag(cx);
    w.zigzag(cz);
    w.varint(height as u64);
    w.u8(0); // no light payload
    w.varint(palette.len() as u64);
    for &block in &palette {
        w.varint(block as u64);
    }
    let mut i = 0;
    while i < data.len() {
        let value = data[i];
        let mut run = 1;
        while i + run < data.len() && data[i + run] == value {
            run += 1;
        }
        w.varint(run as u64);
        w.varint(palette.iter().position(|b| *b == value).unwrap_or(0) as u64);
        i += run;
    }
    Some(w.frame(TYPE_CHUNK, seq))
}

#[allow(dead_code)] // interop vector + future server ping
pub fn encode_ping(nonce: u64, seq: u64) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.varint(nonce);
    w.frame(TYPE_PING, seq)
}

pub fn encode_pong(nonce: u64, seq: u64) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.varint(nonce);
    w.frame(TYPE_PONG, seq)
}

pub fn encode_error(code: u64, message: &str, seq: u64) -> Vec<u8> {
    let mut w = Writer(Vec::new());
    w.varint(code);
    w.string(&message.chars().take(512).collect::<String>());
    w.frame(TYPE_ERROR, seq)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(bytes: &[u8]) -> String {
        bytes.iter().map(|b| format!("{b:02x}")).collect()
    }

    #[test]
    fn crc32_vector() {
        assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
    }

    #[test]
    fn interop_ping_vector_matches_gdscript() {
        // protocol_v2.gd selftest asserts the same bytes.
        assert_eq!(hex(&encode_ping(1234, 1)), "020801d2099cf946b2");
        assert_eq!(
            decode(&encode_ping(1234, 1)).unwrap(),
            Frame::Ping {
                seq: 1,
                nonce: 1234
            }
        );
    }

    #[test]
    fn hello_ack_and_negotiate() {
        assert_eq!(negotiate(1, 2, CAP_ALL), (2, CAP_ALL));
        assert_eq!(negotiate(1, 1, 0), (1, 0));
        assert_eq!(negotiate(3, 4, CAP_ALL), (1, 0));
        match decode(&encode_hello_ack(2, 7, "server")).unwrap() {
            Frame::HelloAck {
                seq,
                chosen_version,
                caps,
            } => {
                assert_eq!((seq, chosen_version, caps), (7, 2, CAP_ALL));
            }
            other => panic!("wrong frame {other:?}"),
        }
    }

    #[test]
    fn edit_batch_roundtrip_signed() {
        let edits = vec![
            (-100000, 63, 100000, 246),
            (0, 0, 0, 0),
            (127, 128, -129, 65535),
        ];
        match decode(&encode_edit_batch(&edits, 9)).unwrap() {
            Frame::EditBatch { seq, edits: got } => {
                assert_eq!(seq, 9);
                assert_eq!(got, edits);
            }
            other => panic!("wrong frame {other:?}"),
        }
    }

    #[test]
    fn entity_snapshot_roundtrip() {
        let entities = vec![
            Entity {
                id: 1,
                kind: "boar".into(),
                pos: [10.5, 21.0, -3.25],
                yaw: 1.5,
                hp: 12,
                flags: 1,
            },
            Entity {
                id: 2,
                kind: "husk".into(),
                pos: [0.0, 20.0, 0.0],
                yaw: -0.25,
                hp: 20,
                flags: 0,
            },
        ];
        match decode(&encode_entity_snapshot(900, &entities, 5)).unwrap() {
            Frame::EntitySnapshot {
                tick,
                entities: got,
                ..
            } => {
                assert_eq!(tick, 900);
                assert_eq!(got, entities);
            }
            other => panic!("wrong frame {other:?}"),
        }
    }

    #[test]
    fn entity_delta_live_sequence() {
        let boar = |x: f64, hp: i64| Entity {
            id: 1,
            kind: "boar".into(),
            pos: [x, 21.0, 3.0],
            yaw: 0.5,
            hp,
            flags: 0,
        };
        let sheep = Entity {
            id: 2,
            kind: "sheep".into(),
            pos: [4.0, 21.0, 3.0],
            yaw: 0.0,
            hp: 8,
            flags: 0,
        };
        let mut sync = EntitySync::default();
        // First send: snapshot.
        match decode(&sync.encode(7, &[boar(1.0, 10)], 1)).unwrap() {
            Frame::EntitySnapshot { tick, entities, .. } => {
                assert_eq!((tick, entities.len()), (7, 1));
            }
            other => panic!("expected snapshot, got {other:?}"),
        }
        // Spawn: delta with only the new entity, base = last tick.
        match decode(&sync.encode(8, &[boar(1.0, 10), sheep.clone()], 2)).unwrap() {
            Frame::EntityDelta {
                base_tick,
                tick,
                removed,
                entities,
                ..
            } => {
                assert_eq!((base_tick, tick), (7, 8));
                assert!(removed.is_empty());
                assert_eq!(entities, vec![sheep]);
            }
            other => panic!("expected delta, got {other:?}"),
        }
        // Removal + move: removed ids ride the delta.
        match decode(&sync.encode(9, &[boar(2.0, 9)], 3)).unwrap() {
            Frame::EntityDelta {
                base_tick,
                removed,
                entities,
                ..
            } => {
                assert_eq!(base_tick, 8);
                assert_eq!(removed, vec![2]);
                assert_eq!(entities, vec![boar(2.0, 9)]);
            }
            other => panic!("expected removal delta, got {other:?}"),
        }
        // Idle: empty delta. Resync request: snapshot again.
        match decode(&sync.encode(10, &[boar(2.0, 9)], 4)).unwrap() {
            Frame::EntityDelta {
                removed, entities, ..
            } => assert!(removed.is_empty() && entities.is_empty()),
            other => panic!("expected idle delta, got {other:?}"),
        }
        sync.request_snapshot();
        assert!(matches!(
            decode(&sync.encode(11, &[boar(2.0, 9)], 5)).unwrap(),
            Frame::EntitySnapshot { tick: 11, .. }
        ));
    }

    #[test]
    fn chunk_roundtrip_and_compression() {
        let height = 64;
        let mut data = vec![0u8; 16 * 16 * height];
        for y in 0..height {
            for z in 0..16 {
                for x in 0..16 {
                    let index = (y * 16 + z) * 16 + x;
                    data[index] = if y < 20 {
                        3
                    } else if y == 20 {
                        1
                    } else {
                        0
                    };
                    if (x + z + y) % 97 == 0 {
                        data[index] = 8;
                    }
                }
            }
        }
        let packet = encode_chunk(-3, 12, &data, 42).unwrap();
        assert!(packet.len() < data.len() / 4);
        match decode(&packet).unwrap() {
            Frame::Chunk {
                cx,
                cz,
                height: h,
                data: got,
                ..
            } => {
                assert_eq!((cx, cz, h), (-3, 12, height));
                assert_eq!(got, data);
            }
            other => panic!("wrong frame {other:?}"),
        }
        assert!(encode_chunk(0, 0, &[1, 2, 3], 0).is_none());
    }

    #[test]
    fn corruption_rejected() {
        let mut packet = encode_ping(1234, 1);
        packet[3] ^= 0xff;
        assert!(decode(&packet).is_err());
        assert!(decode(&[]).is_err());
        assert!(decode(&encode_ping(1, 0)[..5]).is_err());
        let mut wrong_version = encode_ping(1, 0);
        wrong_version[0] = 99;
        assert!(decode(&wrong_version).is_err());
        assert!(is_binary_packet(&encode_ping(1, 0)));
        assert!(!is_binary_packet(b"{\"type\":\"edit\"}"));
    }
}
