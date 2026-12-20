//! Argutus Voxel dedicated server (Rust).
//!
//! Raw WebSocket + JSON protocol, Nostr signed-challenge login,
//! authoritative block edits and mob simulation. Terrain comes from
//! argutus-core (fixed world seed); edits persist in the shared
//! "x y z block" save format.
//!
//! Usage: argutus-server [--port=7777] [--allowlist=npub1...,npub1...]
//!                       [--save=path] [--seed=N (accepted, seed is fixed)]

mod nostr;
mod protocol;
mod ws;

use argutus_core::world::{
    biome_at, generate_chunk, height_at, parse_edits, serialize_edits, Edits, BIOME_DARKWOOD,
    BIOME_DESERT, BIOME_PLAINS, BIOME_SWAMP, BIOME_TUNDRA, MAX_BLOCK, WORLD_HEIGHT,
};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::Read;
use std::net::{Shutdown, TcpListener, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const REACH: f64 = 8.0;
const DAY_LENGTH: f64 = 600.0;
const MOB_CAP: usize = 10;

enum OutMsg {
    Text(String),
    Binary(Vec<u8>),
    Pong(Vec<u8>),
    Close,
}

struct Client {
    npub: Option<String>,
    name: String,
    pos: Option<[f64; 3]>,
    tx: Sender<OutMsg>,
    /// Negotiated wire protocol: 0 unknown (v1 text), 1 v1, 2 binary.
    protocol: u64,
    caps: u64,
    seq_out: u64,
    entity_sync: protocol::EntitySync,
}

/// Mob kinds mirror MOB_DEFS in the Godot client (Slice 6).
/// No creepers, ever.
#[derive(Clone, Copy, PartialEq)]
struct MobKind(&'static str);

impl MobKind {
    fn as_str(&self) -> &'static str {
        self.0
    }
    fn hp(&self) -> i32 {
        match self.0 {
            "boar" | "pig" | "deer" => 10,
            "sheep" => 8,
            "chicken" => 4,
            "cow" => 12,
            "husk" | "ash_hound" => 16,
            "skeleton" | "wolf" => 14,
            "spider" | "goblin" => 12,
            "cave_spider" => 10,
            "bear" => 30,
            "marsh_lurker" => 22,
            "grave_bat" => 6,
            "cave_troll" => 70,
            "fox" => 8,
            "hollow_walker" => 40,
            "ash_husk" => 14,
            "frost_husk" => 20,
            "swamp_husk" => 18,
            _ => 10,
        }
    }
    fn speed(&self) -> f64 {
        match self.0 {
            "husk" => 3.1,
            "skeleton" => 2.6,
            "spider" => 3.8,
            "cave_spider" => 4.0,
            "goblin" => 3.4,
            "wolf" => 3.6,
            "bear" => 3.0,
            "ash_hound" => 4.2,
            "grave_bat" => 4.5,
            "cave_troll" => 2.2,
            "hollow_walker" => 3.4,
            _ => 1.2,
        }
    }
    fn hostile(&self) -> bool {
        matches!(
            self.0,
            "husk" | "skeleton" | "spider" | "cave_spider" | "goblin" | "marsh_lurker"
                | "ash_hound" | "grave_bat" | "cave_troll" | "hollow_walker" | "ash_husk"
                | "frost_husk" | "swamp_husk"
        )
    }
    fn undead(&self) -> bool {
        matches!(self.0, "husk" | "skeleton" | "hollow_walker" | "ash_husk" | "frost_husk" | "swamp_husk")
    }
    fn ranged(&self) -> bool {
        self.0 == "skeleton"
    }
    fn damage(&self) -> i32 {
        match self.0 {
            "skeleton" | "wolf" | "cave_spider" | "ash_hound" | "ash_husk" | "swamp_husk" => 3,
            "bear" => 6,
            "cave_troll" => 9,
            "hollow_walker" => 7,
            "marsh_lurker" => 4,
            "grave_bat" => 1,
            _ => 2,
        }
    }
    fn drop_item(&self) -> u32 {
        match self.0 {
            "pig" => 268,
            "sheep" => 269,
            "chicken" => 270,
            "cow" | "deer" => 271,
            "skeleton" | "frost_husk" => 274,
            "spider" => 320,
            "cave_spider" => 321,
            "goblin" => 310,
            "wolf" | "bear" | "marsh_lurker" | "fox" => 322,
            "ash_hound" | "ash_husk" => 107,
            "grave_bat" => 324,
            "cave_troll" => 325,
            "hollow_walker" => 111,
            "swamp_husk" => 234,
            _ => 106,
        }
    }
}

struct Mob {
    id: u64,
    kind: MobKind,
    pos: [f64; 3],
    yaw: f64,
    hp: i32,
    wander_angle: f64,
    wander_timer: f64,
    attack_cd: f64,
    love: f64,
    love_kind: &'static str,
    age: f64,
    sterile: bool,
}

struct Server {
    edits: Mutex<Edits>,
    machine_fuel: Mutex<HashMap<(i32, i32, i32), f64>>,
    edit_times: Mutex<HashMap<u64, Vec<std::time::Instant>>>,
    clients: Mutex<HashMap<u64, Client>>,
    mobs: Mutex<Vec<Mob>>,
    save_path: String,
    allowlist: Vec<String>,
    next_peer: AtomicU64,
    next_mob: AtomicU64,
    mob_tick: AtomicU64,
}

impl Server {
    fn send_to(&self, peer: u64, msg: &Value) {
        let mut clients = self.clients.lock().unwrap();
        if let Some(client) = clients.get_mut(&peer) {
            let out = frame_for_client(client, msg);
            let _ = client.tx.send(out);
        }
    }

    /// Send to every authenticated client, optionally skipping one peer.
    /// v2 clients get binary edit/entity frames; v1 clients the exact
    /// same JSON text as before negotiation existed.
    fn broadcast_authed(&self, msg: &Value, except: Option<u64>) {
        let mut clients = self.clients.lock().unwrap();
        for (peer, client) in clients.iter_mut() {
            if client.npub.is_some() && Some(*peer) != except {
                let out = frame_for_client(client, msg);
                let _ = client.tx.send(out);
            }
        }
    }

    fn send_binary_to(&self, peer: u64, build: impl FnOnce(u64) -> Vec<u8>) {
        let mut clients = self.clients.lock().unwrap();
        if let Some(client) = clients.get_mut(&peer) {
            client.seq_out += 1;
            let _ = client.tx.send(OutMsg::Binary(build(client.seq_out)));
        }
    }

    fn save_world(&self) {
        let text = {
            let edits = self.edits.lock().unwrap();
            serialize_edits(&edits)
        };
        let tmp = format!("{}.tmp", self.save_path);
        if std::fs::write(&tmp, &text).is_ok() {
            if let Err(e) = std::fs::rename(&tmp, &self.save_path) {
                eprintln!("argutus-server: save rename failed: {e}");
            }
        } else {
            eprintln!(
                "argutus-server: could not write save file {}",
                self.save_path
            );
        }
    }
}

/// One outbound message in the client's negotiated wire form.
/// Only the hot paths have a v2 form; auth/chat/player_state and
/// everything else stay v1 JSON even for v2 clients.
fn frame_for_client(client: &mut Client, msg: &Value) -> OutMsg {
    if client.protocol == protocol::VERSION {
        let seq = client.seq_out + 1;
        let binary = match msg.get("type").and_then(Value::as_str).unwrap_or("") {
            "edit" if client.caps & protocol::CAP_DELTA != 0 => {
                let edit = (
                    msg.get("x").and_then(Value::as_i64).unwrap_or(0),
                    msg.get("y").and_then(Value::as_i64).unwrap_or(0),
                    msg.get("z").and_then(Value::as_i64).unwrap_or(0),
                    msg.get("block").and_then(Value::as_u64).unwrap_or(0),
                );
                Some(protocol::encode_edit_batch(&[edit], seq))
            }
            "mob_state" if client.caps & protocol::CAP_ENTITIES != 0 => {
                let entities: Vec<protocol::Entity> = msg
                    .get("mobs")
                    .and_then(Value::as_array)
                    .map(|mobs| {
                        mobs.iter()
                            .filter_map(|mob| {
                                let arr = mob.as_array()?;
                                let pos = parse_pos(arr.get(2))?;
                                Some(protocol::Entity {
                                    id: arr.first()?.as_u64()?,
                                    kind: arr.get(1)?.as_str()?.to_string(),
                                    pos,
                                    yaw: arr.get(3).and_then(Value::as_f64).unwrap_or(0.0),
                                    hp: arr.get(4).and_then(Value::as_i64).unwrap_or(0),
                                    flags: 0,
                                })
                            })
                            .collect()
                    })
                    .unwrap_or_default();
                let tick = msg.get("tick").and_then(Value::as_u64).unwrap_or(0);
                Some(client.entity_sync.encode(tick, &entities, seq))
            }
            _ => None,
        };
        if let Some(bytes) = binary {
            client.seq_out = seq;
            return OutMsg::Binary(bytes);
        }
    }
    OutMsg::Text(msg.to_string())
}

/// Edit validation, mirroring the Godot server: known block, inside
/// world height, sender within reach of the block center.
fn validate_edit(sender_pos: Option<[f64; 3]>, x: i64, y: i64, z: i64, block: i64) -> bool {
    if !(0..=MAX_BLOCK as i64).contains(&block) || !(0..WORLD_HEIGHT as i64).contains(&y) {
        return false;
    }
    let Some(pos) = sender_pos else {
        return false;
    };
    let center = [x as f64 + 0.5, y as f64 + 0.5, z as f64 + 0.5];
    dist(pos, center) <= REACH
}

fn dist(a: [f64; 3], b: [f64; 3]) -> f64 {
    ((a[0] - b[0]).powi(2) + (a[1] - b[1]).powi(2) + (a[2] - b[2]).powi(2)).sqrt()
}

fn now_unix() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// Small xorshift RNG seeded from /dev/urandom (time/pid fallback).
struct Rng(u64);

impl Rng {
    fn new() -> Self {
        let mut seed = [0u8; 8];
        let seeded = std::fs::File::open("/dev/urandom")
            .and_then(|mut f| f.read_exact(&mut seed))
            .is_ok();
        let mut state = if seeded {
            u64::from_le_bytes(seed)
        } else {
            (now_unix() as u64) ^ ((std::process::id() as u64) << 32) ^ 0x9E3779B97F4A7C15
        };
        if state == 0 {
            state = 0x2545F4914F6CDD1D;
        }
        Rng(state)
    }
    fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.0 = x;
        x
    }
    fn next_f64(&mut self) -> f64 {
        (self.next_u64() >> 11) as f64 / (1u64 << 53) as f64
    }
    fn range(&mut self, lo: f64, hi: f64) -> f64 {
        lo + self.next_f64() * (hi - lo)
    }
    fn hex_bytes(&mut self, n: usize) -> String {
        let mut out = String::new();
        while out.len() < n * 2 {
            out.push_str(&format!("{:016x}", self.next_u64()));
        }
        out.truncate(n * 2);
        out
    }
}

fn main() {
    let mut port: u16 = 7777;
    let mut allowlist: Vec<String> = Vec::new();
    let mut save_path = "./argutus_voxel_save.txt".to_string();
    for arg in std::env::args().skip(1) {
        if let Some(v) = arg.strip_prefix("--port=") {
            port = v.parse().unwrap_or_else(|_| {
                eprintln!("argutus-server: bad --port value '{v}'");
                std::process::exit(2);
            });
        } else if let Some(v) = arg.strip_prefix("--allowlist=") {
            allowlist = v
                .split(',')
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
                .collect();
        } else if let Some(v) = arg.strip_prefix("--save=") {
            save_path = v.to_string();
        } else if arg.starts_with("--seed=") {
            println!("argutus-server: --seed accepted; world seed is fixed in argutus-core");
        } else {
            eprintln!("argutus-server: unknown argument '{arg}'");
            eprintln!("usage: argutus-server [--port=7777] [--allowlist=npub1...,...] [--save=path]");
            std::process::exit(2);
        }
    }

    let edits = match std::fs::read_to_string(&save_path) {
        Ok(text) => match parse_edits(&text) {
            Ok(edits) => {
                println!("argutus-server: loaded {} edits from {save_path}", edits.len());
                edits
            }
            Err(e) => {
                eprintln!("argutus-server: save file {save_path} is corrupt ({e}); refusing to start and overwrite it");
                std::process::exit(1);
            }
        },
        Err(_) => Edits::new(),
    };

    let server = Arc::new(Server {
        edits: Mutex::new(edits),
        machine_fuel: Mutex::new(HashMap::new()),
        edit_times: Mutex::new(HashMap::new()),
        clients: Mutex::new(HashMap::new()),
        mobs: Mutex::new(Vec::new()),
        save_path,
        allowlist,
        next_peer: AtomicU64::new(2), // 1 is the host convention from the Godot server
        next_mob: AtomicU64::new(1),
        mob_tick: AtomicU64::new(0),
    });

    let listener = TcpListener::bind(("0.0.0.0", port)).unwrap_or_else(|e| {
        eprintln!("argutus-server: cannot bind port {port}: {e}");
        std::process::exit(1);
    });
    let lan_hint = lan_address()
        .map(|ip| format!("ws://{ip}:{port}"))
        .unwrap_or_else(|| format!("ws://<this-machine-ip>:{port}"));
    println!(
        "Argutus Voxel dedicated server (Rust) listening on port {port} — LAN: {lan_hint}{}",
        if server.allowlist.is_empty() {
            String::new()
        } else {
            format!(" — allowlist: {} npub(s)", server.allowlist.len())
        }
    );

    {
        let server = Arc::clone(&server);
        std::thread::spawn(move || mob_sim_loop(server));
    }

    for stream in listener.incoming() {
        match stream {
            Ok(stream) => {
                let server = Arc::clone(&server);
                std::thread::spawn(move || handle_client(server, stream));
            }
            Err(e) => eprintln!("argutus-server: accept failed: {e}"),
        }
    }
}

fn lan_address() -> Option<String> {
    let socket = UdpSocket::bind("0.0.0.0:0").ok()?;
    socket.connect("8.8.8.8:80").ok()?;
    Some(socket.local_addr().ok()?.ip().to_string())
}

fn handle_client(server: Arc<Server>, stream: TcpStream) {
    let peer = server.next_peer.fetch_add(1, Ordering::SeqCst);
    let mut reader = match ws::handshake(&stream) {
        Ok(reader) => reader,
        Err(e) => {
            eprintln!("argutus-server: peer {peer} handshake failed: {e}");
            return;
        }
    };
    let _ = stream.set_nodelay(true);

    let (tx, rx) = channel::<OutMsg>();
    {
        let mut writer = match stream.try_clone() {
            Ok(w) => w,
            Err(_) => return,
        };
        std::thread::spawn(move || {
            while let Ok(msg) = rx.recv() {
                let result = match msg {
                    OutMsg::Text(text) => ws::write_text(&mut writer, &text),
                    OutMsg::Binary(bytes) => ws::write_binary(&mut writer, &bytes),
                    OutMsg::Pong(payload) => ws::write_frame(&mut writer, 0xA, &payload),
                    OutMsg::Close => {
                        let _ = ws::write_frame(&mut writer, 0x8, &[]);
                        break;
                    }
                };
                if result.is_err() {
                    break;
                }
            }
            let _ = writer.shutdown(Shutdown::Both);
        });
    }

    server.clients.lock().unwrap().insert(
        peer,
        Client {
            npub: None,
            name: String::new(),
            pos: None,
            tx: tx.clone(),
            protocol: 0,
            caps: 0,
            seq_out: 0,
            entity_sync: protocol::EntitySync::default(),
        },
    );

    let challenge = Rng::new().hex_bytes(16);
    let _ = tx.send(OutMsg::Text(
        json!({"type": "auth_challenge", "challenge": challenge}).to_string(),
    ));
    println!("argutus-server: peer {peer} connected, Nostr challenge sent");

    let mut authed = false;
    let mut fragment: Option<(u8, Vec<u8>)> = None;
    loop {
        let message = match ws::read_message(&mut reader, &mut fragment) {
            Ok(m) => m,
            Err(_) => break,
        };
        match message {
            ws::Message::Close => break,
            ws::Message::Ping(payload) => {
                let _ = tx.send(OutMsg::Pong(payload));
            }
            ws::Message::Pong => {}
            ws::Message::Binary(bytes) => {
                handle_binary(&server, peer, &bytes, authed, &tx);
            }
            ws::Message::Text(text) => {
                let Ok(msg) = serde_json::from_str::<Value>(&text) else {
                    continue;
                };
                let msg_type = msg.get("type").and_then(Value::as_str).unwrap_or("");
                if msg_type == "hello" {
                    let min = msg.get("min_version").and_then(Value::as_u64).unwrap_or(1);
                    let max = msg.get("max_version").and_then(Value::as_u64).unwrap_or(1);
                    let caps = msg.get("caps").and_then(Value::as_u64).unwrap_or(0);
                    negotiate_client(&server, peer, min, max, caps, &tx);
                    continue;
                }
                if !authed {
                    if msg_type != "auth_response" {
                        continue; // unauthenticated: ignore everything else
                    }
                    match authenticate(&server, peer, &msg, &challenge) {
                        Ok(()) => authed = true,
                        Err(reason) => {
                            println!("argutus-server: peer {peer} auth rejected: {reason}");
                            let _ = tx.send(OutMsg::Text(
                                json!({
                                    "type": "auth_result", "ok": false, "peer": peer,
                                    "message": format!("Nostr login rejected: {reason}")
                                })
                                .to_string(),
                            ));
                            break;
                        }
                    }
                    continue;
                }
                match msg_type {
                    "player_state" => handle_player_state(&server, peer, &msg),
                    "entity_resync" => {
                        // Client refused a wrong-base delta: next
                        // mob_state to them is a full snapshot.
                        if let Some(client) =
                            server.clients.lock().unwrap().get_mut(&peer)
                        {
                            client.entity_sync.request_snapshot();
                        }
                    }
                    "edit_request" => handle_edit_request(&server, peer, &msg),
                    "chat" => {
                        // Relay like the Godot host: authed peers only,
                        // capped length, sender excluded (they echo
                        // locally). Was silently dropped (QA find).
                        if let Some(text) = msg.get("text").and_then(Value::as_str) {
                            let text: String = text.chars().take(500).collect();
                            if !text.trim().is_empty() {
                                server.broadcast_authed(
                                    &json!({"type": "chat", "text": text, "peer": peer}),
                                    Some(peer),
                                );
                            }
                        }
                    }
                    "attack_mob" => handle_attack_mob(&server, peer, &msg),
                    "interact_mob" => handle_interact_mob(&server, peer, &msg),
                    "interact_machine" => handle_interact_machine(&server, peer, &msg),
                    _ => {}
                }
            }
        }
    }

    let was_authed = {
        let mut clients = server.clients.lock().unwrap();
        clients.remove(&peer).map(|c| c.npub.is_some()).unwrap_or(false)
    };
    // Writer drains queued messages (e.g. auth_result) before its
    // Close frame and shutdown — shutting down here would race it.
    let _ = tx.send(OutMsg::Close);
    println!("argutus-server: peer {peer} disconnected");
    if was_authed {
        server.broadcast_authed(&json!({"type": "peer_left", "peer": peer}), None);
    }
}

/// Settle one client's wire protocol from its hello and ack it.
/// v2 ack goes binary; v1 ack is the same fields as JSON text.
fn negotiate_client(
    server: &Server,
    peer: u64,
    remote_min: u64,
    remote_max: u64,
    remote_caps: u64,
    tx: &Sender<OutMsg>,
) {
    let (version, caps) = protocol::negotiate(remote_min, remote_max, remote_caps);
    {
        let mut clients = server.clients.lock().unwrap();
        if let Some(client) = clients.get_mut(&peer) {
            client.protocol = version;
            client.caps = caps;
        }
    }
    println!("argutus-server: peer {peer} negotiated protocol v{version}");
    if version == protocol::VERSION {
        server.send_binary_to(peer, |seq| {
            protocol::encode_hello_ack(version, seq, "argutus-server")
        });
    } else {
        let _ = tx.send(OutMsg::Text(
            json!({
                "type": "hello_ack", "min_version": protocol::MIN_VERSION,
                "max_version": protocol::MAX_VERSION, "caps": protocol::CAP_ALL,
                "chosen_version": 1, "name": "argutus-server"
            })
            .to_string(),
        ));
    }
}

/// Binary v2 inbound. Hello/ping work pre-auth (negotiation and
/// liveness are not gameplay); edit_batch and chunk_request require
/// auth and go through the exact same validation as v1 JSON.
/// Corrupt frames are dropped (error frame if v2), never fatal.
fn handle_binary(server: &Server, peer: u64, bytes: &[u8], authed: bool, tx: &Sender<OutMsg>) {
    let frame = match protocol::decode(bytes) {
        Ok(frame) => frame,
        Err(error) => {
            let is_v2 = server
                .clients
                .lock()
                .unwrap()
                .get(&peer)
                .map(|c| c.protocol == protocol::VERSION)
                .unwrap_or(false);
            if is_v2 {
                server.send_binary_to(peer, |seq| protocol::encode_error(400, &error, seq));
            }
            return;
        }
    };
    match frame {
        protocol::Frame::Hello {
            min_version,
            max_version,
            caps,
            ..
        } => {
            negotiate_client(server, peer, min_version, max_version, caps, tx);
        }
        protocol::Frame::Ping { nonce, .. } => {
            server.send_binary_to(peer, |seq| protocol::encode_pong(nonce, seq));
        }
        protocol::Frame::EditBatch { edits, .. } => {
            if !authed {
                return;
            }
            // Same per-edit validation + rate limit as v1 edit_request.
            for (x, y, z, block) in edits {
                apply_edit_request(server, peer, x, y, z, block as i64);
            }
        }
        protocol::Frame::ChunkRequest { cx, cz, .. } => {
            if !authed {
                return;
            }
            let has_cap = server
                .clients
                .lock()
                .unwrap()
                .get(&peer)
                .map(|c| c.caps & protocol::CAP_CHUNK != 0)
                .unwrap_or(false);
            if !has_cap || cx.abs() > 1_000_000 || cz.abs() > 1_000_000 {
                return;
            }
            let mut data = generate_chunk(cx as i32, cz as i32);
            {
                let edits = server.edits.lock().unwrap();
                for ((x, y, z), block) in edits.iter() {
                    let (lx, lz) = (x - cx as i32 * 16, z - cz as i32 * 16);
                    if (0..16).contains(&lx)
                        && (0..16).contains(&lz)
                        && (0..WORLD_HEIGHT).contains(y)
                    {
                        data[((*y * 16 + lz) * 16 + lx) as usize] = *block;
                    }
                }
            }
            server.send_binary_to(peer, |seq| {
                protocol::encode_chunk(cx, cz, &data, seq).unwrap_or_default()
            });
        }
        _ => {} // hello_ack / pong / error / server-originated types: ignore
    }
}

fn authenticate(server: &Server, peer: u64, msg: &Value, challenge: &str) -> Result<(), String> {
    let event = msg.get("event").ok_or("missing event")?;
    let npub = nostr::verify_auth_event(event, challenge, now_unix())?;
    if !server.allowlist.is_empty() && !server.allowlist.contains(&npub) {
        return Err("npub not on server allowlist".into());
    }
    let name: String = msg
        .get("name")
        .and_then(Value::as_str)
        .unwrap_or("")
        .chars()
        .take(40)
        .collect();

    // Existing identities go to the new client first.
    let existing: Vec<Value> = {
        let clients = server.clients.lock().unwrap();
        clients
            .iter()
            .filter(|(id, c)| **id != peer && c.npub.is_some())
            .map(|(id, c)| json!({"type": "identity", "peer": id, "npub": c.npub, "name": c.name}))
            .collect()
    };

    {
        let mut clients = server.clients.lock().unwrap();
        let client = clients.get_mut(&peer).ok_or("client vanished")?;
        client.npub = Some(npub.clone());
        client.name = name.clone();
    }
    println!("argutus-server: peer {peer} authenticated as {}", short_npub(&npub));

    server.send_to(
        peer,
        &json!({
            "type": "auth_result", "ok": true, "peer": peer,
            "message": format!("Logged in as {}", short_npub(&npub))
        }),
    );
    let edit_list: Vec<Value> = {
        let edits = server.edits.lock().unwrap();
        edits
            .iter()
            .map(|((x, y, z), block)| json!([x, y, z, block]))
            .collect()
    };
    server.send_to(peer, &json!({"type": "world_state", "edits": edit_list}));
    for identity in existing {
        server.send_to(peer, &identity);
    }
    server.broadcast_authed(
        &json!({"type": "identity", "peer": peer, "npub": npub, "name": name}),
        None,
    );
    Ok(())
}

fn short_npub(npub: &str) -> String {
    if npub.len() > 20 {
        format!("{}…{}", &npub[..12], &npub[npub.len() - 4..])
    } else {
        npub.to_string()
    }
}

fn handle_player_state(server: &Server, peer: u64, msg: &Value) {
    let Some(pos) = parse_pos(msg.get("pos")) else {
        return;
    };
    // Anti-cheat: reject teleport-speed movement (server authority).
    // Generous cap covers sprint/fly/vehicles; violations dropped.
    {
        let clients = server.clients.lock().unwrap();
        if let Some(client) = clients.get(&peer) {
            if let Some(old) = client.pos {
                if dist(old, pos) > 40.0 {
                    return;
                }
            }
        }
    }
    let yaw = msg.get("yaw").and_then(Value::as_f64).unwrap_or(0.0);
    {
        let mut clients = server.clients.lock().unwrap();
        if let Some(client) = clients.get_mut(&peer) {
            client.pos = Some(pos);
        }
    }
    server.broadcast_authed(
        &json!({"type": "player_state", "peer": peer, "pos": pos, "yaw": yaw}),
        Some(peer),
    );
}

fn parse_pos(value: Option<&Value>) -> Option<[f64; 3]> {
    let arr = value?.as_array()?;
    if arr.len() != 3 {
        return None;
    }
    Some([arr[0].as_f64()?, arr[1].as_f64()?, arr[2].as_f64()?])
}

fn sender_pos(server: &Server, peer: u64) -> Option<[f64; 3]> {
    server
        .clients
        .lock()
        .unwrap()
        .get(&peer)
        .and_then(|c| c.pos)
}

fn handle_edit_request(server: &Server, peer: u64, msg: &Value) {
    let (Some(x), Some(y), Some(z), Some(block)) = (
        msg.get("x").and_then(Value::as_i64),
        msg.get("y").and_then(Value::as_i64),
        msg.get("z").and_then(Value::as_i64),
        msg.get("block").and_then(Value::as_i64),
    ) else {
        return;
    };
    apply_edit_request(server, peer, x, y, z, block);
}

/// One authoritative edit, shared by v1 edit_request and v2
/// edit_batch: rate limit, reach/block/height validation, village
/// claim protection, persist, broadcast (binary to v2 clients).
fn apply_edit_request(server: &Server, peer: u64, x: i64, y: i64, z: i64, block: i64) {
    // Anti-cheat: edit-rate limit 30/s per peer.
    {
        let now = std::time::Instant::now();
        let mut times = server.edit_times.lock().unwrap();
        let entry = times.entry(peer).or_default();
        entry.retain(|t| now.duration_since(*t).as_secs_f64() < 1.0);
        if entry.len() >= 30 {
            return;
        }
        entry.push(now);
    }
    if !validate_edit(sender_pos(server, peer), x, y, z, block) {
        return;
    }
    // Village claim protection: breaking inside a claimed village is
    // refused unless the block is a player edit being undone.
    if block == 0 {
        let is_edit = server
            .edits
            .lock()
            .unwrap()
            .contains_key(&(x as i32, y as i32, z as i32));
        if !is_edit && argutus_core::structures::nearest_village(x as i32, z as i32, 21.0).is_some()
        {
            return;
        }
    }
    {
        let mut edits = server.edits.lock().unwrap();
        edits.insert((x as i32, y as i32, z as i32), block as u8);
    }
    server.save_world();
    server.broadcast_authed(
        &json!({"type": "edit", "x": x, "y": y, "z": z, "block": block}),
        None,
    );
}

fn handle_attack_mob(server: &Server, peer: u64, msg: &Value) {
    let (Some(mob_id), Some(damage)) = (
        msg.get("id").and_then(Value::as_u64),
        msg.get("damage").and_then(Value::as_i64),
    ) else {
        return;
    };
    let Some(pos) = sender_pos(server, peer) else {
        return;
    };
    let death = {
        let mut mobs = server.mobs.lock().unwrap();
        let Some(index) = mobs.iter().position(|m| m.id == mob_id) else {
            return;
        };
        if dist(pos, mobs[index].pos) > REACH {
            return;
        }
        mobs[index].hp -= damage.clamp(1, 10) as i32;
        if mobs[index].hp <= 0 {
            let mob = mobs.remove(index);
            Some((mob.kind, mob.pos))
        } else {
            None
        }
    };
    if let Some((kind, pos)) = death {
        server.broadcast_authed(
            &json!({
                "type": "mob_died", "mob_type": kind.as_str(),
                "pos": pos, "killer": peer, "drop_item": kind.drop_item()
            }),
            None,
        );
    }
}

fn handle_interact_machine(server: &Server, peer: u64, msg: &Value) {
    let (Some(pos_arr), Some(item)) = (msg.get("pos").and_then(Value::as_array),
        msg.get("item").and_then(Value::as_i64)) else {
        return;
    };
    if pos_arr.len() != 3 {
        return;
    }
    let pos = (
        pos_arr[0].as_i64().unwrap_or(0) as i32,
        pos_arr[1].as_i64().unwrap_or(0) as i32,
        pos_arr[2].as_i64().unwrap_or(0) as i32,
    );
    let Some(sender) = sender_pos(server, peer) else {
        return;
    };
    if dist(sender, [pos.0 as f64, pos.1 as f64, pos.2 as f64]) > REACH + 2.0 {
        return;
    }
    // Fueling a generator is the server-tracked machine interaction;
    // turret/miner sim runs in the mob loop from placed edits.
    if matches!(item, 107 | 8 | 4 | 16 | 29) {
        let mut fuel = server.machine_fuel.lock().unwrap();
        *fuel.entry(pos).or_insert(0.0) += if item == 8 { 90.0 } else { 60.0 };
    }
}

fn handle_interact_mob(server: &Server, peer: u64, msg: &Value) {
    let (Some(mob_id), Some(item)) = (
        msg.get("id").and_then(Value::as_u64),
        msg.get("item").and_then(Value::as_i64),
    ) else {
        return;
    };
    let Some(pos) = sender_pos(server, peer) else {
        return;
    };
    let mut mobs = server.mobs.lock().unwrap();
    let Some(mob) = mobs.iter_mut().find(|m| m.id == mob_id) else {
        return;
    };
    if dist(pos, mob.pos) > REACH {
        return;
    }
    // Elixir gates mirror the client: cursed for monsters, breeding
    // elixir for animals, stabilizing clears sterility.
    match item {
        296 if mob.kind.hostile() => {
            mob.love = 30.0;
            mob.love_kind = "cursed";
        }
        294 if !mob.kind.hostile() => {
            mob.love = 30.0;
            mob.love_kind = "cross";
        }
        295 => {
            if mob.sterile {
                mob.sterile = false;
            } else if !mob.kind.hostile() {
                mob.love = 30.0;
                mob.love_kind = "cross";
            }
        }
        _ if !mob.kind.hostile() && mob.age <= 0.0 && !mob.sterile => {
            mob.love = 30.0;
            mob.love_kind = "normal";
        }
        _ => {}
    }
}

// ---------------------------------------------------------------------------
// Mob simulation: 10 Hz tick, mob_state broadcast every 200 ms.
// ---------------------------------------------------------------------------

fn mob_sim_loop(server: Arc<Server>) {
    let mut rng = Rng::new();
    let mut time_of_day = 0.30f64;
    let mut spawn_timer = 2.0f64;
    let mut tick: u64 = 0;
    let dt = 0.1;
    loop {
        std::thread::sleep(Duration::from_millis(100));
        tick += 1;
        time_of_day = (time_of_day + dt / DAY_LENGTH) % 1.0;
        let night = time_of_day < 0.23 || time_of_day > 0.77;

        // Snapshot authenticated player positions.
        let players: Vec<(u64, [f64; 3])> = {
            let clients = server.clients.lock().unwrap();
            clients
                .iter()
                .filter(|(_, c)| c.npub.is_some())
                .filter_map(|(id, c)| c.pos.map(|pos| (*id, pos)))
                .collect()
        };

        spawn_timer -= dt;
        if spawn_timer <= 0.0 {
            spawn_timer = 4.0;
            if !players.is_empty() {
                let (_, anchor) = players[(rng.next_u64() as usize) % players.len()];
                let angle = rng.range(0.0, std::f64::consts::TAU);
                let distance = rng.range(14.0, 26.0);
                let sx = (anchor[0] + angle.cos() * distance).floor() as i32;
                let sz = (anchor[2] + angle.sin() * distance).floor() as i32;
                let biome = biome_at(sx, sz);
                let underground = anchor[1] < height_at(anchor[0].floor() as i32, anchor[2].floor() as i32) as f64 - 6.0;
                let kind = if underground {
                    let table = ["cave_spider", "grave_bat", "goblin", "cave_spider", "goblin"];
                    if rng.next_f64() < 0.04 {
                        MobKind("cave_troll")
                    } else {
                        MobKind(table[(rng.next_u64() as usize) % table.len()])
                    }
                } else if night {
                    let table: &[&str] = match biome {
                        BIOME_DESERT => &["ash_husk", "ash_hound", "skeleton"],
                        BIOME_TUNDRA => &["frost_husk", "skeleton", "wolf"],
                        BIOME_SWAMP => &["swamp_husk", "marsh_lurker", "spider"],
                        BIOME_DARKWOOD => &["husk", "spider", "goblin", "skeleton"],
                        BIOME_PLAINS => &["husk", "skeleton", "spider"],
                        _ => &["husk", "skeleton", "spider", "wolf"],
                    };
                    if rng.next_f64() < 0.015 {
                        MobKind("hollow_walker")
                    } else {
                        MobKind(table[(rng.next_u64() as usize) % table.len()])
                    }
                } else {
                    let table: &[&str] = match biome {
                        BIOME_PLAINS => &["cow", "sheep", "pig", "chicken"],
                        BIOME_DESERT => &["sheep", "chicken"],
                        BIOME_TUNDRA => &["sheep", "boar"],
                        BIOME_SWAMP => &["pig", "chicken"],
                        BIOME_DARKWOOD => &["boar", "pig"],
                        _ => &["boar", "pig", "chicken"],
                    };
                    if rng.next_f64() < 0.18 {
                        MobKind(["deer", "fox", "wolf", "bear"][(rng.next_u64() as usize) % 4])
                    } else {
                        MobKind(table[(rng.next_u64() as usize) % table.len()])
                    }
                };
                let count = {
                    let mobs = server.mobs.lock().unwrap();
                    mobs.iter().filter(|m| m.kind.hostile() == kind.hostile()).count()
                };
                if count < MOB_CAP {
                    let y = if underground {
                        anchor[1] + 0.5
                    } else {
                        height_at(sx, sz) as f64 + 1.0
                    };
                    let mob = Mob {
                        id: server.next_mob.fetch_add(1, Ordering::SeqCst),
                        kind,
                        pos: [sx as f64 + 0.5, y, sz as f64 + 0.5],
                        yaw: 0.0,
                        hp: kind.hp(),
                        wander_angle: rng.range(0.0, std::f64::consts::TAU),
                        wander_timer: rng.range(1.5, 4.0),
                        attack_cd: 0.0,
                        love: 0.0,
                        love_kind: "",
                        age: 0.0,
                        sterile: false,
                    };
                    server.mobs.lock().unwrap().push(mob);
                }
            }
        }

        let mut attacks: Vec<(u64, i32)> = Vec::new();
        {
            let mut mobs = server.mobs.lock().unwrap();
            mobs.retain(|mob| {
                // Undead burn at dawn on the surface; spiders/goblins/bats retreat.
                if !night && !players.is_empty() {
                    let surface = height_at(mob.pos[0].floor() as i32, mob.pos[2].floor() as i32) as f64;
                    if mob.pos[1] > surface - 4.0
                        && (mob.kind.undead() || matches!(mob.kind.0, "spider" | "goblin" | "grave_bat"))
                    {
                        return false;
                    }
                }
                players.is_empty()
                    || players.iter().any(|(_, pos)| dist(mob.pos, *pos) <= 64.0)
            });
            // Breeding pairs (feed via interact_mob): babies inherit kind;
            // cross-species hybrid naming is client-side, server keeps
            // the mother's kind with sterile flag for elixir crosses.
            let mut babies: Vec<Mob> = Vec::new();
            {
                let mut paired: Vec<u64> = Vec::new();
                for i in 0..mobs.len() {
                    if mobs[i].love <= 0.0 || paired.contains(&mobs[i].id) {
                        continue;
                    }
                    for j in 0..mobs.len() {
                        if i == j || mobs[j].love <= 0.0 || paired.contains(&mobs[j].id) {
                            continue;
                        }
                        let compatible = (mobs[i].love_kind == "cursed"
                            && mobs[j].love_kind == "cursed"
                            && mobs[i].kind.hostile()
                            && mobs[j].kind.hostile())
                            || (!mobs[i].kind.hostile()
                                && !mobs[j].kind.hostile()
                                && (mobs[i].kind == mobs[j].kind
                                    || mobs[i].love_kind == "cross"
                                    || mobs[j].love_kind == "cross"));
                        if compatible && dist(mobs[i].pos, mobs[j].pos) < 3.0 {
                            paired.push(mobs[i].id);
                            paired.push(mobs[j].id);
                            let sterile = mobs[i].kind != mobs[j].kind
                                && mobs[i].love_kind == "cross";
                            babies.push(Mob {
                                id: server.next_mob.fetch_add(1, Ordering::SeqCst),
                                kind: mobs[i].kind,
                                pos: mobs[i].pos,
                                yaw: 0.0,
                                hp: mobs[i].kind.hp(),
                                wander_angle: 0.0,
                                wander_timer: 2.0,
                                attack_cd: 0.0,
                                love: 0.0,
                                love_kind: "",
                                age: 90.0,
                                sterile,
                            });
                            mobs[i].love = 0.0;
                            mobs[j].love = 0.0;
                            break;
                        }
                    }
                }
            }
            mobs.extend(babies);
            for mob in mobs.iter_mut() {
                mob.wander_timer -= dt;
                mob.attack_cd = (mob.attack_cd - dt).max(0.0);
                let nearest = players
                    .iter()
                    .min_by(|a, b| dist(mob.pos, a.1).total_cmp(&dist(mob.pos, b.1)));
                let mut dir = [mob.wander_angle.sin(), mob.wander_angle.cos()];
                mob.love = (mob.love - dt).max(0.0);
                mob.age = (mob.age - dt).max(0.0);
                if mob.kind.ranged() {
                    if let Some((peer, pos)) = nearest {
                        let to_player = [pos[0] - mob.pos[0], pos[2] - mob.pos[2]];
                        let horizontal = (to_player[0].powi(2) + to_player[1].powi(2)).sqrt();
                        if dist(mob.pos, *pos) < 26.0 && horizontal > 0.01 {
                            dir = if horizontal < 8.0 {
                                [-to_player[0] / horizontal, -to_player[1] / horizontal]
                            } else {
                                [to_player[0] / horizontal, to_player[1] / horizontal]
                            };
                            if horizontal < 24.0 && mob.attack_cd <= 0.0 {
                                mob.attack_cd = 2.2;
                                attacks.push((*peer, mob.kind.damage()));
                            }
                        }
                    }
                } else if mob.kind.hostile() {
                    if let Some((peer, pos)) = nearest {
                        let to_player = [pos[0] - mob.pos[0], pos[2] - mob.pos[2]];
                        let horizontal = (to_player[0].powi(2) + to_player[1].powi(2)).sqrt();
                        if dist(mob.pos, *pos) < 24.0 && horizontal > 0.01 {
                            dir = [to_player[0] / horizontal, to_player[1] / horizontal];
                            if horizontal < 1.5 && mob.attack_cd <= 0.0 {
                                mob.attack_cd = 1.0;
                                attacks.push((*peer, mob.kind.damage()));
                            }
                        }
                    }
                } else if mob.wander_timer <= 0.0 {
                    mob.wander_timer = rng.range(1.5, 4.0);
                    mob.wander_angle = rng.range(0.0, std::f64::consts::TAU);
                    dir = [mob.wander_angle.sin(), mob.wander_angle.cos()];
                }
                let speed = mob.kind.speed();
                mob.pos[0] += dir[0] * speed * dt;
                mob.pos[2] += dir[1] * speed * dt;
                mob.yaw = dir[0].atan2(dir[1]);
                // Ground following with smoothing (no block collision sim).
                let ground = height_at(mob.pos[0].floor() as i32, mob.pos[2].floor() as i32) as f64 + 1.0;
                if mob.pos[1] > ground - 6.0 {
                    mob.pos[1] += (ground - mob.pos[1]) * (dt * 6.0).min(1.0);
                }
            }
        }
        for (peer, damage) in attacks {
            server.send_to(peer, &json!({"type": "mob_attack", "damage": damage}));
        }

        // Machine sim (1 Hz): fueled generators power nearby turrets/miners
        // placed as edits. Simplified network: any fueled generator within
        // 16 blocks powers the machine.
        if tick % 10 == 0 {
            let machine_edits: Vec<((i32, i32, i32), u8)> = {
                let edits = server.edits.lock().unwrap();
                edits
                    .iter()
                    .filter(|(_, block)| argutus_core::machines::is_machine(**block))
                    .map(|(pos, block)| (*pos, *block))
                    .collect()
            };
            let fueled: Vec<(i32, i32, i32)> = {
                let mut fuel = server.machine_fuel.lock().unwrap();
                for value in fuel.values_mut() {
                    *value = (*value - 1.0).max(0.0);
                }
                fuel.iter()
                    .filter(|(_, value)| **value > 0.0)
                    .map(|(pos, _)| *pos)
                    .collect()
            };
            let powered = |pos: (i32, i32, i32)| {
                fueled.iter().any(|g| {
                    (g.0 - pos.0).abs() <= 16
                        && (g.1 - pos.1).abs() <= 16
                        && (g.2 - pos.2).abs() <= 16
                })
            };
            for (pos, block) in &machine_edits {
                if !powered(*pos) {
                    continue;
                }
                match *block {
                    argutus_core::world::BLOCK_TURRET => {
                        let turret = [pos.0 as f64 + 0.5, pos.1 as f64 + 1.0, pos.2 as f64 + 0.5];
                        let mut mobs = server.mobs.lock().unwrap();
                        if let Some(mob) = mobs
                            .iter_mut()
                            .filter(|m| m.kind.hostile() && dist(m.pos, turret) < 20.0)
                            .min_by(|a, b| dist(a.pos, turret).total_cmp(&dist(b.pos, turret)))
                        {
                            mob.hp -= 5;
                        }
                        mobs.retain(|m| m.hp > 0);
                    }
                    argutus_core::world::BLOCK_MINER => {
                        // Drill down: clear the first solid edit/generated
                        // block below by recording an air edit.
                        for dy in 1..20 {
                            let target = (pos.0, pos.1 - dy, pos.2);
                            let existing = server.edits.lock().unwrap().get(&target).copied();
                            if existing != Some(0) {
                                server.edits.lock().unwrap().insert(target, 0);
                                server.broadcast_authed(
                                    &json!({"type": "edit", "x": target.0, "y": target.1,
                                            "z": target.2, "block": 0}),
                                    None,
                                );
                                break;
                            }
                        }
                    }
                    _ => {}
                }
            }
        }

        if tick % 2 == 0 {
            let state: Vec<Value> = {
                let mobs = server.mobs.lock().unwrap();
                mobs.iter()
                    .map(|m| json!([m.id, m.kind.as_str(), m.pos, m.yaw, m.hp]))
                    .collect()
            };
            let mob_tick = server.mob_tick.fetch_add(1, Ordering::SeqCst);
            server.broadcast_authed(
                &json!({"type": "mob_state", "tick": mob_tick, "mobs": state}),
                None,
            );
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn edit_validation_rules() {
        let pos = Some([8.5, 15.0, 8.5]);
        assert!(validate_edit(pos, 10, 15, 8, 8)); // ember within reach
        assert!(validate_edit(pos, 8, 14, 8, 0)); // breaking is block 0
        assert!(!validate_edit(pos, 10, 15, 8, 255)); // unknown block
        assert!(validate_edit(pos, 10, 15, 8, 23)); // starglass ore is known
        assert!(!validate_edit(pos, 10, 15, 8, -1));
        assert!(!validate_edit(pos, 10, 64, 8, 1)); // above world height
        assert!(!validate_edit(pos, 10, -1, 8, 1));
        assert!(!validate_edit(pos, 30, 15, 8, 1)); // out of reach
        assert!(!validate_edit(None, 10, 15, 8, 1)); // no known position
    }
}
