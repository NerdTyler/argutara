//! gdext bridge: exposes the Rust core simulation to the Godot client.
//! The client falls back to its GDScript mirror when the extension
//! library is absent (e.g. a Windows build without the .dll), so the
//! bridge is an accelerator and single-source-of-truth, not a hard dep.

use argutus_core::chunk_store;
use argutus_core::lighting;
use argutus_core::meshing::{self, Cell, Face, MeshOptions, Tile};
use argutus_core::scheduler::{DueEvent, Pos, Scheduler};
use argutus_core::survival;
use argutus_core::world;
use godot::prelude::*;
use std::cell::RefCell;
#[cfg(feature = "opus")]
use std::collections::HashMap;

struct ArgutusExtension;

#[gdextension]
unsafe impl ExtensionLibrary for ArgutusExtension {}

#[derive(GodotClass)]
#[class(base=RefCounted)]
struct ArgutusCore {
    base: Base<RefCounted>,
    /// §4.5 scheduled ticks: the one stateful piece of the bridge.
    /// GDScript keeps a mirror with identical semantics for builds
    /// without the extension library; only one of the two ever runs.
    scheduler: RefCell<Scheduler>,
    /// Proximity voice opus state (Lane B): one encoder (own mic),
    /// one decoder per peer tag — interleaved peers must never
    /// share decoder state. Main-thread only, like the scheduler.
    #[cfg(feature = "opus")]
    opus_encoder: RefCell<Option<(u32, opus::Encoder)>>,
    #[cfg(feature = "opus")]
    opus_decoders: RefCell<HashMap<i64, (u32, opus::Decoder)>>,
}

#[godot_api]
impl IRefCounted for ArgutusCore {
    fn init(base: Base<RefCounted>) -> Self {
        Self {
            base,
            scheduler: RefCell::new(Scheduler::default()),
            #[cfg(feature = "opus")]
            opus_encoder: RefCell::new(None),
            #[cfg(feature = "opus")]
            opus_decoders: RefCell::new(HashMap::new()),
        }
    }
}

#[godot_api]
impl ArgutusCore {
    /// Terrain height at a column — the authoritative worldgen spec.
    #[func]
    fn set_seed(&self, seed: i64) {
        world::set_seed(seed);
    }

    #[func]
    fn height_at(&self, x: i64, z: i64) -> i64 {
        world::height_at(x as i32, z as i32) as i64
    }

    #[func]
    fn biome_at(&self, x: i64, z: i64) -> i64 {
        world::biome_at(x as i32, z as i32) as i64
    }

    /// Whole-chunk generation in Rust (fast path); the GDScript mirror
    /// produces identical bytes and remains the fallback.
    #[func]
    fn generate_chunk(&self, cx: i64, cz: i64) -> PackedByteArray {
        PackedByteArray::from(world::generate_chunk(cx as i32, cz as i32).as_slice())
    }

    #[func]
    fn is_tree_column(&self, x: i64, z: i64) -> bool {
        world::is_tree_column(x as i32, z as i32)
    }

    /// Seconds to break a block holding an item (survival spec).
    #[func]
    fn break_seconds(&self, block: i64, held_item: i64) -> f64 {
        survival::break_seconds(block as u8, held_item as u32) as f64
    }

    /// Uniform tax by government type (Argutus doctrine).
    #[func]
    fn tax_rate_percent(&self, government: GString) -> i64 {
        let gov = match government.to_string().as_str() {
            "fascist" => argutus_core::Government::Fascist,
            "oligarchy" => argutus_core::Government::Oligarchy,
            "anarchist" => argutus_core::Government::Anarchist,
            "warband" => argutus_core::Government::Warband,
            "monarchy" => argutus_core::Government::Monarchy,
            "junta" => argutus_core::Government::Junta,
            "theocracy" => argutus_core::Government::Theocracy,
            "feudal" => argutus_core::Government::Feudal,
            "technocracy" => argutus_core::Government::Technocracy,
            "collective" => argutus_core::Government::Collective,
            _ => argutus_core::Government::Republic,
        };
        gov.tax_rate_percent() as i64
    }

    /// Full-chunk light propagation in Rust (§4.1). `borders` is
    /// 4 sides (west, east, north, south) x 64 y x 16 edge x
    /// (block, packed light) byte pairs from neighbor chunks.
    #[func]
    fn compute_light(&self, data: PackedByteArray, borders: PackedByteArray) -> PackedByteArray {
        let blocks = data.as_slice();
        let border = borders.as_slice();
        let neighbor = |x: i32, y: i32, z: i32| -> Option<lighting::NeighborCell> {
            if y < 0 || y >= 64 {
                return None;
            }
            let (side, edge) = if x == -1 {
                (0usize, z)
            } else if x == 16 {
                (1usize, z)
            } else if z == -1 {
                (2usize, x)
            } else if z == 16 {
                (3usize, x)
            } else {
                return None;
            };
            if !(0..16).contains(&edge) {
                return None;
            }
            let i = (side * 64 * 16 + y as usize * 16 + edge as usize) * 2;
            if i + 1 >= border.len() {
                return None;
            }
            Some(lighting::NeighborCell {
                block: border[i],
                light: border[i + 1],
            })
        };
        match lighting::relight_chunk(blocks, Some(&neighbor)) {
            Ok(light) => PackedByteArray::from(light.as_slice()),
            Err(_) => PackedByteArray::new(),
        }
    }

    /// Capability gate for threaded meshing: true only in builds
    /// compiled with gdext `experimental-threads`. Older bridge
    /// binaries lack this method, and the client falls back to
    /// main-thread meshing instead of crashing in the binding.
    #[func]
    fn mesh_thread_safe(&self) -> bool {
        true
    }

    #[func]
    fn mod_api_version(&self) -> i64 {
        argutus_core::MOD_API_VERSION as i64
    }

    // -- §4.5 scheduled ticks -------------------------------------------
    // Events cross the bridge as a flat PackedInt64Array, stride 8:
    // [lane, x, y, z, id, due_tick, fired_tick, extra]
    // lane 0 node timer: id = tag, extra = interval or -1 (one-shot)
    // lane 1 fluid:      id = fluid kind, extra = distance to focus
    // lane 2 random:     id = block id, extra = rule id

    /// Fresh scheduler (world load / exit to title). Clock back to 0.
    #[func]
    fn sched_reset(&self) {
        *self.scheduler.borrow_mut() = Scheduler::default();
    }

    #[func]
    fn sched_now(&self) -> i64 {
        self.scheduler.borrow().now() as i64
    }

    /// [node_timers, fluid_cells, tracked_blocks, random_rules]
    #[func]
    fn sched_pending(&self) -> PackedInt64Array {
        let counts = self.scheduler.borrow().pending_counts();
        PackedInt64Array::from(
            &[
                counts.node_timers as i64,
                counts.fluid_cells as i64,
                counts.tracked_blocks as i64,
                counts.random_rules as i64,
            ][..],
        )
    }

    #[func]
    fn sched_set_focus(&self, x: i64, y: i64, z: i64) {
        self.scheduler
            .borrow_mut()
            .set_focus(Pos::new(x as i32, y as i32, z as i32));
    }

    /// One-shot node timer; replaces any timer at the same (pos, tag).
    /// Returns the timer id.
    #[func]
    fn sched_schedule_node(&self, x: i64, y: i64, z: i64, delay_ticks: i64, tag: i64) -> i64 {
        self.scheduler
            .borrow_mut()
            .schedule_node(
                Pos::new(x as i32, y as i32, z as i32),
                delay_ticks.max(0) as u64,
                tag as u32,
            )
            .0 as i64
    }

    /// Repeating node timer; -1 if interval < 1.
    #[func]
    fn sched_schedule_repeating(
        &self,
        x: i64,
        y: i64,
        z: i64,
        interval_ticks: i64,
        tag: i64,
    ) -> i64 {
        match self.scheduler.borrow_mut().schedule_repeating_node(
            Pos::new(x as i32, y as i32, z as i32),
            interval_ticks.max(0) as u64,
            tag as u32,
        ) {
            Ok(id) => id.0 as i64,
            Err(_) => -1,
        }
    }

    #[func]
    fn sched_cancel_node(&self, x: i64, y: i64, z: i64, tag: i64) -> bool {
        self.scheduler
            .borrow_mut()
            .cancel_node(Pos::new(x as i32, y as i32, z as i32), tag as u32)
    }

    /// Queue a fluid cell; deduplicated by (pos, kind), earliest due
    /// wins. Returns the due tick.
    #[func]
    fn sched_enqueue_fluid(&self, x: i64, y: i64, z: i64, kind: i64, delay_ticks: i64) -> i64 {
        self.scheduler
            .borrow_mut()
            .enqueue_fluid(
                Pos::new(x as i32, y as i32, z as i32),
                kind as u32,
                delay_ticks.max(0) as u64,
            )
            .due_tick() as i64
    }

    /// Cancel every fluid kind pending at a position; returns count.
    #[func]
    fn sched_cancel_fluid_at(&self, x: i64, y: i64, z: i64) -> i64 {
        self.scheduler
            .borrow_mut()
            .cancel_fluid_at(Pos::new(x as i32, y as i32, z as i32)) as i64
    }

    /// Advance one tick and return due events (flat, stride 8).
    #[func]
    fn sched_tick(&self) -> PackedInt64Array {
        let report = self.scheduler.borrow_mut().tick();
        let mut flat: Vec<i64> = Vec::with_capacity(report.events.len() * 8);
        for event in &report.events {
            let (lane, id, extra) = match *event {
                DueEvent::NodeTimer { tag, interval, .. } => {
                    (0i64, tag as i64, interval.map_or(-1, |i| i as i64))
                }
                DueEvent::Fluid { kind, distance, .. } => (1, kind as i64, distance as i64),
                DueEvent::RandomTick { rule, block, .. } => (2, block as i64, rule.0 as i64),
            };
            let pos = event.pos();
            flat.extend_from_slice(&[
                lane,
                pos.x as i64,
                pos.y as i64,
                pos.z as i64,
                id,
                event.due_tick() as i64,
                event.fired_tick() as i64,
                extra,
            ]);
        }
        PackedInt64Array::from(&flat[..])
    }

    #[func]
    fn sched_serialize(&self) -> PackedByteArray {
        PackedByteArray::from(self.scheduler.borrow().serialize_binary().as_slice())
    }

    #[func]
    fn sched_deserialize(&self, bytes: PackedByteArray) -> bool {
        match Scheduler::deserialize_binary(bytes.as_slice()) {
            Ok(scheduler) => {
                *self.scheduler.borrow_mut() = scheduler;
                true
            }
            Err(_) => false,
        }
    }

    /// §4.2 Rust meshing, pixel-parity with the GDScript mesher
    /// (legacy_client_light). Inputs:
    /// - `data`, `light`: 16x64x16 chunk bytes, `(y*16+z)*16+x`.
    /// - `borders`: one-cell shell as (block, packed light) pairs:
    ///   west/east slabs 64y x 18z (z=-1..16), north/south slabs
    ///   64y x 16x, below/above slabs 18z x 18x. 10,000 bytes total.
    /// - `atlas`: 256 blocks x 4 face kinds (top, bottom, side,
    ///   cross-plant) x [u0, v0, u1, v1] floats.
    /// Returns [verts, normals, colors, uvs, indices] packed arrays,
    /// or an empty Array on malformed input (caller falls back).
    #[func]
    fn mesh_chunk(
        &self,
        data: PackedByteArray,
        light: PackedByteArray,
        borders: PackedByteArray,
        atlas: PackedFloat32Array,
        origin_x: i64,
        origin_z: i64,
    ) -> Array<Variant> {
        let blocks = data.as_slice();
        let light = light.as_slice();
        let shell = borders.as_slice();
        let atlas = atlas.as_slice();
        if blocks.len() != meshing::VOLUME
            || light.len() != meshing::VOLUME
            || shell.len() != 10_000
            || atlas.len() != 256 * 4 * 4
        {
            return Array::new();
        }
        let (ox, oz) = (origin_x as i32, origin_z as i32);
        let neighbor = |wx: i32, wy: i32, wz: i32| -> Cell {
            let (x, y, z) = (wx - ox, wy, wz - oz);
            let cell = if y < 0 {
                Some(8704 + ((z + 1) * 18 + (x + 1)) as usize * 2)
            } else if y >= 64 {
                Some(9352 + ((z + 1) * 18 + (x + 1)) as usize * 2)
            } else if x == -1 {
                Some((y * 18 + (z + 1)) as usize * 2)
            } else if x == 16 {
                Some(2304 + (y * 18 + (z + 1)) as usize * 2)
            } else if z == -1 {
                Some(4608 + (y * 16 + x) as usize * 2)
            } else if z == 16 {
                Some(6656 + (y * 16 + x) as usize * 2)
            } else {
                None
            };
            match cell {
                Some(i) if i + 1 < shell.len() => Cell::new(shell[i], shell[i + 1]),
                // Outside the shell the mesher never asks; open sky.
                _ => Cell::air(),
            }
        };
        let tile = |block: u8, face: Face| -> Tile {
            let kind = match face {
                Face::PosY => 0usize,
                Face::NegY => 1,
                Face::Cross => 3,
                _ => 2,
            };
            let i = (block as usize * 4 + kind) * 4;
            Tile::new(
                block as u32,
                [atlas[i], atlas[i + 1], atlas[i + 2], atlas[i + 3]],
            )
        };
        let mesh = meshing::mesh_chunk(
            blocks,
            Some(light),
            &neighbor,
            &tile,
            &MeshOptions {
                origin: [ox, 0, oz],
                legacy_client_light: true,
                ..Default::default()
            },
        );
        let verts: Vec<Vector3> = mesh
            .positions
            .iter()
            .map(|p| Vector3::new(p[0], p[1], p[2]))
            .collect();
        let normals: Vec<Vector3> = mesh
            .normals
            .iter()
            .map(|p| Vector3::new(p[0], p[1], p[2]))
            .collect();
        let colors: Vec<Color> = mesh
            .colors
            .iter()
            .map(|c| Color::from_rgba(c[0], c[1], c[2], c[3]))
            .collect();
        let uvs: Vec<Vector2> = mesh.uvs.iter().map(|p| Vector2::new(p[0], p[1])).collect();
        let indices: Vec<i32> = mesh.indices.iter().map(|&i| i as i32).collect();
        let mut out = Array::<Variant>::new();
        out.push(&PackedVector3Array::from(&verts[..]).to_variant());
        out.push(&PackedVector3Array::from(&normals[..]).to_variant());
        out.push(&PackedColorArray::from(&colors[..]).to_variant());
        out.push(&PackedVector2Array::from(&uvs[..]).to_variant());
        out.push(&PackedInt32Array::from(&indices[..]).to_variant());
        out
    }

    /// Threaded-meshing entry: like `mesh_chunk`, but the border
    /// shell is assembled here from raw neighbor chunks so the
    /// main-thread snapshot is memcpy-only (packing the shell in
    /// GDScript cost ~2-8 ms/chunk on the frame). `neighbors_data`
    /// / `neighbors_light`: 8 chunks concatenated, order dz=-1..1,
    /// dx=-1..1 excluding (0,0); missing chunk = zero-filled
    /// (air + dark, matching mesh_borders semantics).
    #[func]
    fn mesh_chunk_neighbors(
        &self,
        data: PackedByteArray,
        light: PackedByteArray,
        neighbors_data: PackedByteArray,
        neighbors_light: PackedByteArray,
        atlas: PackedFloat32Array,
        origin_x: i64,
        origin_z: i64,
    ) -> Array<Variant> {
        const VOL: usize = meshing::VOLUME; // 16*64*16
        let nd = neighbors_data.as_slice();
        let nl = neighbors_light.as_slice();
        if data.len() != VOL || light.len() != VOL || nd.len() != 8 * VOL || nl.len() != 8 * VOL {
            return Array::new();
        }
        // Neighbor slot for (dx, dz) in -1..=1 excluding (0,0).
        let slot = |dx: i32, dz: i32| -> usize {
            let i = (dz + 1) * 3 + (dx + 1);
            if i > 4 {
                (i - 1) as usize
            } else {
                i as usize
            }
        };
        let cell = |dx: i32, dz: i32, x: usize, y: usize, z: usize| -> (u8, u8) {
            let base = slot(dx, dz) * VOL + (y * 16 + z) * 16 + x;
            (nd[base], nl[base])
        };
        let mut shell = vec![0u8; 10_000];
        for y in 0..64usize {
            for zi in 0..18usize {
                let (dz, lz) = if zi == 0 {
                    (-1, 15)
                } else if zi == 17 {
                    (1, 0)
                } else {
                    (0, zi - 1)
                };
                let (b, l) = cell(-1, dz, 15, y, lz);
                let wi = (y * 18 + zi) * 2;
                shell[wi] = b;
                shell[wi + 1] = l;
                let (b, l) = cell(1, dz, 0, y, lz);
                let ei = 2304 + (y * 18 + zi) * 2;
                shell[ei] = b;
                shell[ei + 1] = l;
            }
            for x in 0..16usize {
                let (b, l) = cell(0, -1, x, y, 15);
                let ni = 4608 + (y * 16 + x) * 2;
                shell[ni] = b;
                shell[ni + 1] = l;
                let (b, l) = cell(0, 1, x, y, 0);
                let si = 6656 + (y * 16 + x) * 2;
                shell[si] = b;
                shell[si + 1] = l;
            }
        }
        for zi in 0..18usize {
            for xi in 0..18usize {
                let bi = 8704 + (zi * 18 + xi) * 2;
                shell[bi] = 24; // BEDROCK legacy id (main.gd BEDROCK := 24)
                shell[bi + 1] = 15 << 4;
                let ai = 9352 + (zi * 18 + xi) * 2;
                shell[ai] = 0; // AIR
                shell[ai + 1] = 15 << 4;
            }
        }
        self.mesh_chunk(
            data,
            light,
            PackedByteArray::from(&shell[..]),
            atlas,
            origin_x,
            origin_z,
        )
    }

    // -- §4.4 palette chunk store (save migration) ----------------------

    /// Namespaced palette ID for a legacy block number.
    #[func]
    fn palette_legacy_id(&self, block: i64) -> GString {
        GString::from(chunk_store::legacy_block_id(block as u8).as_str())
    }

    /// Encode one chunk's edits (flat [x, y, z, block] world coords)
    /// as an ARGCHK palette chunk. Empty array on error.
    #[func]
    fn palette_encode_edits(&self, cx: i64, cz: i64, flat: PackedInt64Array) -> PackedByteArray {
        let flat = flat.as_slice();
        if flat.len() % 4 != 0 {
            return PackedByteArray::new();
        }
        let edits: Vec<(i32, i32, i32, u8)> = flat
            .chunks_exact(4)
            .map(|c| (c[0] as i32, c[1] as i32, c[2] as i32, c[3] as u8))
            .collect();
        match chunk_store::encode_edits_chunk(cx as i32, cz as i32, &edits) {
            Ok(bytes) => PackedByteArray::from(bytes.as_slice()),
            Err(_) => PackedByteArray::new(),
        }
    }

    /// Decode an ARGCHK edits chunk: [cx, cz, x, y, z, block, ...].
    /// Empty array on corrupt data or unknown mod IDs (loud failure;
    /// caller falls back to the legacy text save).
    #[func]
    fn palette_decode_edits(&self, bytes: PackedByteArray) -> PackedInt64Array {
        match chunk_store::decode_edits_chunk(bytes.as_slice()) {
            Ok((cx, cz, edits)) => {
                let mut flat: Vec<i64> = vec![cx as i64, cz as i64];
                for (x, y, z, block) in edits {
                    flat.extend_from_slice(&[x as i64, y as i64, z as i64, block as i64]);
                }
                PackedInt64Array::from(&flat[..])
            }
            Err(_) => PackedInt64Array::new(),
        }
    }

    // -- Proximity voice opus (Lane B) --------------------------------
    // Codec id 1 in voice_audio.gd packets. 20 ms mono frames,
    // VoIP application, 24 kbit/s VBR. Empty array = error (bad
    // rate/frame size); caller falls back to ADPCM, never fakes it.

    #[func]
    fn opus_available(&self) -> bool {
        cfg!(feature = "opus")
    }

    #[func]
    fn opus_reset_encoder(&self) {
        #[cfg(feature = "opus")]
        {
            *self.opus_encoder.borrow_mut() = None;
        }
    }

    #[func]
    fn opus_encode(&self, samples: PackedFloat32Array, sample_rate: i64) -> PackedByteArray {
        #[cfg(not(feature = "opus"))]
        return PackedByteArray::new();
        #[cfg(feature = "opus")]
        {
        let rate = sample_rate as u32;
        if !matches!(rate, 8000 | 12000 | 16000 | 24000 | 48000) {
            return PackedByteArray::new();
        }
        let mut slot = self.opus_encoder.borrow_mut();
        if slot.as_ref().map(|(r, _)| *r) != Some(rate) {
            match opus::Encoder::new(rate, opus::Channels::Mono, opus::Application::Voip) {
                Ok(mut encoder) => {
                    let _ = encoder.set_bitrate(opus::Bitrate::Bits(24_000));
                    *slot = Some((rate, encoder));
                }
                Err(_) => return PackedByteArray::new(),
            }
        }
        let (_, encoder) = slot.as_mut().unwrap();
        let mut out = vec![0u8; 4000];
        match encoder.encode_float(samples.as_slice(), &mut out) {
            Ok(n) => PackedByteArray::from(&out[..n]),
            Err(_) => PackedByteArray::new(),
        }
        }
    }

    /// Decode one frame for `peer` (empty data = packet-loss
    /// concealment for frame_samples). Per-peer decoder state.
    #[func]
    fn opus_decode_peer(
        &self,
        peer: i64,
        data: PackedByteArray,
        sample_rate: i64,
        frame_samples: i64,
    ) -> PackedFloat32Array {
        #[cfg(not(feature = "opus"))]
        return PackedFloat32Array::new();
        #[cfg(feature = "opus")]
        {
        let rate = sample_rate as u32;
        if !matches!(rate, 8000 | 12000 | 16000 | 24000 | 48000)
            || !(80..=5760).contains(&frame_samples)
        {
            return PackedFloat32Array::new();
        }
        let mut decoders = self.opus_decoders.borrow_mut();
        if decoders.len() > 64 && !decoders.contains_key(&peer) {
            decoders.clear(); // bounded; peers re-sync on next frame
        }
        if decoders.get(&peer).map(|(r, _)| *r) != Some(rate) {
            match opus::Decoder::new(rate, opus::Channels::Mono) {
                Ok(decoder) => {
                    decoders.insert(peer, (rate, decoder));
                }
                Err(_) => return PackedFloat32Array::new(),
            }
        }
        let (_, decoder) = decoders.get_mut(&peer).unwrap();
        let mut out = vec![0f32; frame_samples as usize];
        match decoder.decode_float(data.as_slice(), &mut out, false) {
            Ok(n) => PackedFloat32Array::from(&out[..n]),
            Err(_) => PackedFloat32Array::new(),
        }
        }
    }

    #[func]
    fn opus_decode(
        &self,
        data: PackedByteArray,
        sample_rate: i64,
        frame_samples: i64,
    ) -> PackedFloat32Array {
        self.opus_decode_peer(0, data, sample_rate, frame_samples)
    }
}

#[cfg(all(test, feature = "opus"))]
mod opus_tests {
    /// The binding's codec path without Godot: 48 kHz 20 ms tone
    /// round-trips well under ADPCM size, PLC fills a lost frame.
    #[test]
    fn opus_roundtrip_and_plc() {
        let mut encoder =
            opus::Encoder::new(48000, opus::Channels::Mono, opus::Application::Voip).unwrap();
        encoder.set_bitrate(opus::Bitrate::Bits(24_000)).unwrap();
        let tone: Vec<f32> = (0..960)
            .map(|i| (std::f32::consts::TAU * 440.0 * i as f32 / 48000.0).sin() * 0.5)
            .collect();
        let mut packet = vec![0u8; 4000];
        let n = encoder.encode_float(&tone, &mut packet).unwrap();
        assert!(n > 0 && n < 200, "24kbit/s 20ms frame, got {n} bytes");
        let mut decoder = opus::Decoder::new(48000, opus::Channels::Mono).unwrap();
        let mut decoded = vec![0f32; 960];
        let m = decoder
            .decode_float(&packet[..n], &mut decoded, false)
            .unwrap();
        assert_eq!(m, 960);
        let rms = (decoded.iter().map(|s| s * s).sum::<f32>() / 960.0).sqrt();
        assert!(rms > 0.1, "decoded tone too quiet: rms {rms}");
        // Packet-loss concealment: empty input, full frame out.
        let mut plc = vec![0f32; 960];
        let m = decoder.decode_float(&[], &mut plc, false).unwrap();
        assert_eq!(m, 960);
    }
}
