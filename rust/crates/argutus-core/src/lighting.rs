//! Clean-room voxel light propagation for one 16x64x16 chunk.
//!
//! This module is deliberately standalone (no crate dependencies) so it can
//! be verified with `rustc --edition=2021 --test lighting.rs` before it is
//! declared in `lib.rs`. Block ids below mirror `world.rs` / `main.gd`.
//!
//! # Model
//!
//! * One packed byte per cell: **sky light in the high nibble, block light
//!   in the low nibble**, each `0..=15`.
//! * Index order matches the rest of the project:
//!   `index = (y * 16 + z) * 16 + x`.
//! * Every block id has a [`LightMaterial`]: an `opacity` (attenuation paid
//!   when light *enters* the cell) and an `emission` (block-light level the
//!   cell itself radiates). Entering a cell costs `max(1, opacity)` levels,
//!   except that opacity `15` is fully opaque: no light enters at all
//!   (an opaque emitter such as ember still radiates from its own cell).
//! * Sky light has one special rule, the usual voxel one: a level-15 sky
//!   beam travelling straight down through a clear cell (opacity `<= 1`,
//!   i.e. air, glass, plants) stays at 15. That is what makes open columns
//!   fully lit all the way down while the space under an overhang decays
//!   one level per sideways step. Through leaves (opacity 2) or water
//!   (opacity 3) the beam is attenuated like any other light.
//! * The two channels propagate independently; rendering combines them.
//!
//! # Borders
//!
//! Light crosses chunk borders through an explicit neighbour callback:
//! given a local coordinate just outside the chunk (one axis `-1` or `16`,
//! or `y = -1` / `y = 64`), it returns that outside cell's block and packed
//! light, or `None` for "dark / unloaded". The one exception is above the
//! chunk: if the callback returns `None` at `y = 64` (or no callback is
//! given), open sky (level 15) is assumed above. Returning `Some` at
//! `y = 64` suppresses that assumption for the column, which is how a
//! stacked chunk above would roof this one.
//!
//! Incremental edits report every border cell whose packed light changed
//! ([`EditReport::border_changes`]); the caller turns those into
//! [`NeighborSeed`]s for the adjacent chunk (see
//! [`BorderChange::to_seed`]) and feeds them to
//! [`ChunkLight::apply_border_seed`] (brightening) or
//! [`ChunkLight::apply_border_change`] (any change, including darkening).
//! That pair is the whole border-crossing protocol; nothing here reaches
//! into a neighbouring chunk on its own.
//!
//! # Incremental edits
//!
//! [`ChunkLight::apply_edit`] assumes the stored light was valid for the
//! chunk *before* the edit, and that `blocks` already contains the new
//! block. Per channel it runs the classic two-queue algorithm: if the edit
//! can only darken (opacity rose, or emission fell) it first *unlights*
//! every cell that could have depended on the old value, then *relights*
//! from the surviving boundary, emitters inside the cleared region, border
//! seeds and open sky. If the edit can only brighten, it seeds a relight
//! directly. The result is identical to a full [`ChunkLight::relight`]
//! (the tests check this over randomised edit sequences, with and without
//! border neighbours).
//!
//! Everything is deterministic: fixed neighbour order, FIFO bucket queues
//! by light level, no hashing, no floating point.

use std::collections::VecDeque;
use std::fmt;
use std::time::{Duration, Instant};

pub const CHUNK_WIDTH: usize = 16;
pub const CHUNK_HEIGHT: usize = 64;
pub const CHUNK_DEPTH: usize = 16;
pub const CHUNK_VOLUME: usize = CHUNK_WIDTH * CHUNK_HEIGHT * CHUNK_DEPTH;
pub const MAX_LIGHT: u8 = 15;
/// Opacity at or above this value blocks light completely.
pub const OPACITY_OPAQUE: u8 = 15;

/// Fixed neighbour visit order (+x, -x, +y, -y, +z, -z); part of the
/// determinism contract.
pub const NEIGHBOR_DIRS: [(i32, i32, i32); 6] = [
    (1, 0, 0),
    (-1, 0, 0),
    (0, 1, 0),
    (0, -1, 0),
    (0, 0, 1),
    (0, 0, -1),
];

// Block ids mirrored from world.rs / main.gd (only the ones lighting
// treats specially, plus anchors for the ranges).
pub const BLOCK_AIR: u8 = 0;
pub const BLOCK_LEAVES: u8 = 5;
pub const BLOCK_EMBER: u8 = 8;
pub const BLOCK_DARK_LEAVES: u8 = 17;
pub const BLOCK_THORNBUSH: u8 = 18;
pub const CROP_BASE: u8 = 40; // 40..=72, 11 species x 3 stages
pub const BLOCK_GLASS: u8 = 76;
pub const BLOCK_LANTERN: u8 = 77;
pub const BLOCK_SPAWNER: u8 = 80;
pub const BLOCK_BED: u8 = 81;
pub const BLOCK_FENCE: u8 = 83;
pub const BLOCK_WATER: u8 = 95;
pub const BLOCK_LAVA: u8 = 96;
pub const BLOCK_ICE: u8 = 97;
pub const BLOCK_KELP: u8 = 98;
pub const BLOCK_CORAL: u8 = 99;
pub const VARIANT_BASE: u8 = 110; // 110..=181, 8 materials x 9 forms
pub const DYED_BASE: u8 = 182; // wool 182..=197, carpet 198..=213,
                               // glass 214..=229, concrete 230..=245
pub const BLOCK_SIGN: u8 = 254;

/// Cell index in project order. Panics if out of bounds (like slicing);
/// use [`checked_index`] when the coordinate is untrusted.
pub fn index(x: usize, y: usize, z: usize) -> usize {
    checked_index(x, y, z).expect("lighting index out of bounds")
}

pub fn checked_index(x: usize, y: usize, z: usize) -> Option<usize> {
    if x < CHUNK_WIDTH && y < CHUNK_HEIGHT && z < CHUNK_DEPTH {
        Some((y * CHUNK_DEPTH + z) * CHUNK_WIDTH + x)
    } else {
        None
    }
}

fn coords(pos: usize) -> (usize, usize, usize) {
    // Dims are powers of two: x = low 4 bits, z = next 4, y = the rest.
    (pos & 15, pos >> 8, (pos >> 4) & 15)
}

fn is_border(x: usize, y: usize, z: usize) -> bool {
    x == 0
        || x == CHUNK_WIDTH - 1
        || y == 0
        || y == CHUNK_HEIGHT - 1
        || z == 0
        || z == CHUNK_DEPTH - 1
}

/// Pack sky (high nibble) and block (low nibble) light. Inputs clamp to 15.
pub fn pack(sky: u8, block: u8) -> u8 {
    (sky.min(MAX_LIGHT) << 4) | block.min(MAX_LIGHT)
}

pub fn sky_of(packed: u8) -> u8 {
    packed >> 4
}

pub fn block_of(packed: u8) -> u8 {
    packed & 0x0f
}

// ---------------------------------------------------------------------------
// Materials
// ---------------------------------------------------------------------------

/// How one block id interacts with light.
///
/// `opacity` is the attenuation paid when light enters the cell
/// (`0` = perfectly clear air, `1` = glass/plants, `2` = leaves/ice,
/// `3` = water/lava, `15` = fully opaque). `emission` is the block-light
/// level the cell itself radiates (`0` for almost everything).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct LightMaterial {
    pub opacity: u8,
    pub emission: u8,
}

impl LightMaterial {
    pub const fn new(opacity: u8, emission: u8) -> Self {
        Self {
            opacity: if opacity > OPACITY_OPAQUE {
                OPACITY_OPAQUE
            } else {
                opacity
            },
            emission: if emission > MAX_LIGHT {
                MAX_LIGHT
            } else {
                emission
            },
        }
    }

    pub const AIR: Self = Self::new(0, 0);
    pub const CLEAR: Self = Self::new(1, 0);
    pub const OPAQUE: Self = Self::new(OPACITY_OPAQUE, 0);
}

/// Source of per-block materials. Implemented by [`DefaultMaterials`] and
/// by any closure `Fn(u8) -> LightMaterial`, so mods/tests can override
/// individual ids and fall back to [`default_material`] for the rest.
pub trait MaterialTable {
    fn material(&self, block: u8) -> LightMaterial;
}

impl<F: Fn(u8) -> LightMaterial> MaterialTable for F {
    fn material(&self, block: u8) -> LightMaterial {
        self(block)
    }
}

/// The built-in material table for the current block ids.
#[derive(Debug, Clone, Copy, Default)]
pub struct DefaultMaterials;

impl MaterialTable for DefaultMaterials {
    fn material(&self, block: u8) -> LightMaterial {
        default_material(block)
    }
}

pub fn default_material(block: u8) -> LightMaterial {
    LightMaterial {
        opacity: DEFAULT_OPACITY[block as usize],
        emission: DEFAULT_EMISSION[block as usize],
    }
}

/// Opacity for every u8 block id. Unknown / item / missing ids are opaque:
/// the safe default is that light does not leak through content we do not
/// understand.
pub const DEFAULT_OPACITY: [u8; 256] = {
    let mut t = [OPACITY_OPAQUE; 256];
    t[BLOCK_AIR as usize] = 0;
    // Leaves and other dappled canopies.
    t[BLOCK_LEAVES as usize] = 2;
    t[BLOCK_DARK_LEAVES as usize] = 2;
    t[30] = 2; // oak leaves
    t[31] = 2; // snow leaves
    t[BLOCK_THORNBUSH as usize] = 2;
    t[BLOCK_CORAL as usize] = 2;
    t[BLOCK_ICE as usize] = 2;
    // Fluids attenuate harder; depth in water goes dark fast.
    t[BLOCK_WATER as usize] = 3;
    t[BLOCK_LAVA as usize] = 3;
    // Clear-ish: glass, plants, and partial blocks light spills around.
    t[BLOCK_GLASS as usize] = 1;
    t[BLOCK_LANTERN as usize] = 1;
    t[BLOCK_SPAWNER as usize] = 1;
    t[BLOCK_BED as usize] = 1;
    t[BLOCK_FENCE as usize] = 1;
    t[BLOCK_KELP as usize] = 1;
    t[BLOCK_SIGN as usize] = 1;
    t[34] = 1; // ward circle (flat)
    t[37] = 1; // consecrated ground (flat)
    t[79] = 1; // dirt path (slab-ish)
               // Crops / wild plants, all species and stages.
    let mut id = CROP_BASE as usize;
    while id <= 72 {
        t[id] = 1;
        id += 1;
    }
    // Variants 110..=181: form = (id - 110) % 9 in
    // [stairs, slab, wall, fence, gate, door, trapdoor, button, plate].
    // Full-height forms stay opaque; partial forms let light spill.
    let mut id = VARIANT_BASE as usize;
    while id < DYED_BASE as usize {
        let form = (id - VARIANT_BASE as usize) % 9;
        if matches!(form, 1 | 3 | 4 | 6 | 7 | 8) {
            t[id] = 1;
        }
        id += 1;
    }
    // Dyed carpet (198..=213) and dyed glass (214..=229) are clear-ish;
    // dyed wool and concrete stay opaque.
    let mut id = 198usize;
    while id <= 229 {
        t[id] = 1;
        id += 1;
    }
    t
};

/// Block-light emission for every u8 block id.
pub const DEFAULT_EMISSION: [u8; 256] = {
    let mut t = [0u8; 256];
    t[BLOCK_EMBER as usize] = 15;
    t[BLOCK_LAVA as usize] = 15;
    t[BLOCK_LANTERN as usize] = 14;
    t[34] = 9; // ward circle
    t[35] = 9; // shrine
    t[36] = 9; // infusion altar
    t[37] = 9; // consecrated ground
    t[BLOCK_SPAWNER as usize] = 6;
    t[84] = 6; // generator
    t[90] = 6; // turret
    t[93] = 6; // steam engine
    t
};

// ---------------------------------------------------------------------------
// Border interface
// ---------------------------------------------------------------------------

/// One cell just outside the chunk, as reported by the neighbour callback.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NeighborCell {
    pub block: u8,
    /// Packed sky/block light of the outside cell.
    pub light: u8,
}

/// Neighbour lookup: local coordinates of a cell just outside the chunk
/// (one axis `-1`/`16`, or `y` `-1`/`64`; the other axes in range).
/// Return `None` for dark/unloaded. See the module docs for the open-sky
/// assumption at `y = 64`.
pub type NeighborFn<'a> = &'a dyn Fn(i32, i32, i32) -> Option<NeighborCell>;

/// An outside cell offered to a chunk as a light source, in the receiving
/// chunk's local coordinates. Exactly one axis must be just outside
/// (`-1`/`16`, or `y` `-1`/`64`) and the others in range.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NeighborSeed {
    pub x: i32,
    pub y: i32,
    pub z: i32,
    pub block: u8,
    pub light: u8,
}

impl NeighborSeed {
    fn cell(&self) -> NeighborCell {
        NeighborCell {
            block: self.block,
            light: self.light,
        }
    }

    /// The inside cell adjacent to this seed, if the seed is well-formed.
    fn adjacent_inside(&self) -> Option<(usize, usize, usize)> {
        let axes = [
            (self.x, CHUNK_WIDTH as i32),
            (self.y, CHUNK_HEIGHT as i32),
            (self.z, CHUNK_DEPTH as i32),
        ];
        let mut outside = 0;
        let mut inside = [0usize; 3];
        for (i, &(v, dim)) in axes.iter().enumerate() {
            if v == -1 {
                outside += 1;
                inside[i] = 0;
            } else if v == dim {
                outside += 1;
                inside[i] = (dim - 1) as usize;
            } else if v >= 0 && v < dim {
                inside[i] = v as usize;
            } else {
                return None;
            }
        }
        if outside == 1 {
            Some((inside[0], inside[1], inside[2]))
        } else {
            None
        }
    }
}

/// A border cell whose packed light changed during an incremental update.
/// Forward these to the neighbouring chunk so light keeps crossing.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BorderChange {
    pub x: usize,
    pub y: usize,
    pub z: usize,
    pub old: u8,
    pub new: u8,
}

impl BorderChange {
    /// Convert to a seed in the receiving chunk's local coordinates.
    /// `offset` shifts this chunk's coordinates into the receiver's frame:
    /// e.g. a change at `x = 15` forwarded to the chunk east of this one
    /// uses offset `(-16, 0, 0)`, landing at `x = -1` there. `block` is
    /// the current block id at the changed cell.
    pub fn to_seed(&self, block: u8, offset: (i32, i32, i32)) -> NeighborSeed {
        NeighborSeed {
            x: self.x as i32 + offset.0,
            y: self.y as i32 + offset.1,
            z: self.z as i32 + offset.2,
            block,
            light: self.new,
        }
    }
}

/// What an incremental update did. `unlighted_cells` / `raised_cells` are
/// diagnostics (summed over both channels); `border_changes` is the part
/// the caller must forward to neighbouring chunks.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct EditReport {
    pub changed_cells: usize,
    pub border_changes: Vec<BorderChange>,
    pub unlighted_cells: usize,
    pub raised_cells: usize,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LightingError {
    WrongBlockLength { expected: usize, got: usize },
    PositionOutOfBounds { x: usize, y: usize, z: usize },
    InvalidBorderSeed { x: i32, y: i32, z: i32 },
    BorderSeedPositionMismatch,
}

impl fmt::Display for LightingError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            LightingError::WrongBlockLength { expected, got } => {
                write!(f, "block slice has {got} cells, want {expected}")
            }
            LightingError::PositionOutOfBounds { x, y, z } => {
                write!(f, "position ({x}, {y}, {z}) is outside the chunk")
            }
            LightingError::InvalidBorderSeed { x, y, z } => {
                write!(
                    f,
                    "border seed ({x}, {y}, {z}) is not adjacent to the chunk"
                )
            }
            LightingError::BorderSeedPositionMismatch => {
                write!(f, "old and new border seeds are at different positions")
            }
        }
    }
}
impl std::error::Error for LightingError {}

// ---------------------------------------------------------------------------
// Propagation core
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Channel {
    Sky,
    Block,
}

fn channel_get(light: &[u8], pos: usize, channel: Channel) -> u8 {
    match channel {
        Channel::Sky => sky_of(light[pos]),
        Channel::Block => block_of(light[pos]),
    }
}

fn channel_set(light: &mut [u8], pos: usize, channel: Channel, level: u8) {
    let level = level.min(MAX_LIGHT);
    light[pos] = match channel {
        Channel::Sky => (level << 4) | block_of(light[pos]),
        Channel::Block => (sky_of(light[pos]) << 4) | level,
    };
}

/// Per-call snapshot of the material table: 256 lookups up front instead
/// of a callback per propagation step.
struct MaterialCache {
    opacity: [u8; 256],
    emission: [u8; 256],
}

impl MaterialCache {
    fn new<M: MaterialTable + ?Sized>(materials: &M) -> Self {
        let mut cache = Self {
            opacity: [0; 256],
            emission: [0; 256],
        };
        for block in 0..=255u8 {
            let m = materials.material(block);
            cache.opacity[block as usize] = m.opacity.min(OPACITY_OPAQUE);
            cache.emission[block as usize] = m.emission.min(MAX_LIGHT);
        }
        cache
    }
}

fn opacity_of(cache: &MaterialCache, block: u8) -> u8 {
    cache.opacity[block as usize]
}

fn emission_of(cache: &MaterialCache, block: u8) -> u8 {
    cache.emission[block as usize]
}

/// Level that arrives in a target cell when light of `level` travels in
/// direction `dir` into a cell of the given opacity. `0` means nothing
/// arrives (blocked or fully attenuated).
fn step_candidate(level: u8, target_opacity: u8, dir: (i32, i32, i32), channel: Channel) -> u8 {
    if level == 0 || target_opacity >= OPACITY_OPAQUE {
        return 0;
    }
    // The sky beam: full-strength daylight falling straight down through
    // a clear cell does not decay.
    if channel == Channel::Sky && dir == (0, -1, 0) && level == MAX_LIGHT && target_opacity <= 1 {
        return MAX_LIGHT;
    }
    level.saturating_sub(target_opacity.max(1))
}

/// Source level an outside cell offers on one channel. Block light also
/// honours the outside block's own emission, so a caller that only knows
/// the neighbour's blocks (light byte still dark) still seeds correctly.
fn source_level(cell: NeighborCell, channel: Channel, cache: &MaterialCache) -> u8 {
    match channel {
        Channel::Sky => sky_of(cell.light),
        Channel::Block => block_of(cell.light).max(emission_of(cache, cell.block)),
    }
}

/// Best level arriving at border cell `pos` from outside the chunk:
/// explicit seed first, then the neighbour callback, then (above the
/// chunk only) assumed open sky.
fn external_candidate(
    pos: usize,
    channel: Channel,
    blocks: &[u8],
    cache: &MaterialCache,
    neighbor: Option<NeighborFn>,
    extra_seed: Option<&NeighborSeed>,
) -> u8 {
    let (x, y, z) = coords(pos);
    if !is_border(x, y, z) {
        return 0;
    }
    let target_opacity = opacity_of(cache, blocks[pos]);
    let mut best = 0u8;
    for &dir in NEIGHBOR_DIRS.iter() {
        let (ox, oy, oz) = (x as i32 + dir.0, y as i32 + dir.1, z as i32 + dir.2);
        let outside = ox < 0
            || ox >= CHUNK_WIDTH as i32
            || oy < 0
            || oy >= CHUNK_HEIGHT as i32
            || oz < 0
            || oz >= CHUNK_DEPTH as i32;
        if !outside {
            continue;
        }
        // Travel direction is from the outside cell into this one.
        let travel = (-dir.0, -dir.1, -dir.2);
        let offered = if let Some(seed) = extra_seed.filter(|s| (s.x, s.y, s.z) == (ox, oy, oz)) {
            Some(source_level(seed.cell(), channel, cache))
        } else if let Some(cell) = neighbor.and_then(|f| f(ox, oy, oz)) {
            Some(source_level(cell, channel, cache))
        } else if oy == CHUNK_HEIGHT as i32 && channel == Channel::Sky {
            Some(MAX_LIGHT) // open sky above the chunk
        } else {
            None
        };
        if let Some(level) = offered {
            best = best.max(step_candidate(level, target_opacity, travel, channel));
        }
    }
    best
}

type Buckets = [VecDeque<usize>; 16];

fn empty_buckets() -> Buckets {
    Default::default()
}

#[derive(Default)]
struct Counters {
    unlighted: usize,
    raised: usize,
}

/// Flood raised cells outward, brightest first. A cell is only ever
/// raised, and candidates never exceed the level being processed
/// (the sky beam keeps 15 at 15, handled by the FIFO within bucket 15),
/// so one descending pass settles everything.
fn propagate(
    channel: Channel,
    blocks: &[u8],
    light: &mut [u8],
    cache: &MaterialCache,
    buckets: &mut Buckets,
    counters: &mut Counters,
) {
    for level in (1..=MAX_LIGHT).rev() {
        while let Some(pos) = buckets[level as usize].pop_front() {
            if channel_get(light, pos, channel) != level {
                continue; // stale entry: raised further, or unlighted since
            }
            let (x, y, z) = coords(pos);
            for &dir in NEIGHBOR_DIRS.iter() {
                let (nx, ny, nz) = (x as i32 + dir.0, y as i32 + dir.1, z as i32 + dir.2);
                if nx < 0
                    || nx >= CHUNK_WIDTH as i32
                    || ny < 0
                    || ny >= CHUNK_HEIGHT as i32
                    || nz < 0
                    || nz >= CHUNK_DEPTH as i32
                {
                    continue; // border crossing is the caller's protocol
                }
                let npos = index(nx as usize, ny as usize, nz as usize);
                let candidate =
                    step_candidate(level, opacity_of(cache, blocks[npos]), dir, channel);
                if candidate > channel_get(light, npos, channel) {
                    channel_set(light, npos, channel, candidate);
                    buckets[candidate as usize].push_back(npos);
                    counters.raised += 1;
                }
            }
        }
    }
}

/// Two-queue darkening: clear `initial` and every cell that could have
/// depended on it, then relight the cleared region from whatever still
/// shines into it (surviving boundary cells, emitters inside the region,
/// border seeds, open sky).
///
/// A neighbour could have depended on a cleared cell when its level is
/// below the cleared level (light only decays as it spreads), or when it
/// is the cell directly below a cleared 15-sky cell and itself holds 15
/// (the undecayed sky beam). Over-clearing is safe: the relight phase
/// restores any cell that had an independent source, because along the
/// path from that source the first cleared cell borders a surviving cell
/// that gets queued as a relight seed.
fn unlight_and_relight(
    channel: Channel,
    initial: usize,
    blocks: &[u8],
    light: &mut [u8],
    cache: &MaterialCache,
    neighbor: Option<NeighborFn>,
    extra_seed: Option<&NeighborSeed>,
    counters: &mut Counters,
) {
    let mut buckets = empty_buckets();
    let mut removed: Vec<usize> = Vec::new();
    let mut queue: VecDeque<(usize, u8)> = VecDeque::new();

    let old_level = channel_get(light, initial, channel);
    channel_set(light, initial, channel, 0);
    removed.push(initial);
    queue.push_back((initial, old_level));
    counters.unlighted += 1;

    while let Some((pos, cleared_level)) = queue.pop_front() {
        let (x, y, z) = coords(pos);
        for &dir in NEIGHBOR_DIRS.iter() {
            let (nx, ny, nz) = (x as i32 + dir.0, y as i32 + dir.1, z as i32 + dir.2);
            if nx < 0
                || nx >= CHUNK_WIDTH as i32
                || ny < 0
                || ny >= CHUNK_HEIGHT as i32
                || nz < 0
                || nz >= CHUNK_DEPTH as i32
            {
                continue;
            }
            let npos = index(nx as usize, ny as usize, nz as usize);
            let nlevel = channel_get(light, npos, channel);
            if nlevel == 0 {
                continue;
            }
            let dependent = nlevel < cleared_level
                || (channel == Channel::Sky
                    && dir == (0, -1, 0)
                    && cleared_level == MAX_LIGHT
                    && nlevel == MAX_LIGHT
                    && opacity_of(cache, blocks[npos]) <= 1);
            if dependent {
                channel_set(light, npos, channel, 0);
                removed.push(npos);
                queue.push_back((npos, nlevel));
                counters.unlighted += 1;
            } else {
                // Independent source (or brighter than anything the cleared
                // cell could have given it): seed the relight from here.
                buckets[nlevel as usize].push_back(npos);
            }
        }
    }

    // Reseed the cleared region: intrinsic emission and outside light.
    for &pos in removed.iter() {
        let mut seed = match channel {
            Channel::Sky => 0,
            Channel::Block => emission_of(&cache, blocks[pos]),
        };
        seed = seed.max(external_candidate(
            pos, channel, blocks, cache, neighbor, extra_seed,
        ));
        if seed > channel_get(light, pos, channel) {
            channel_set(light, pos, channel, seed);
            buckets[seed as usize].push_back(pos);
            counters.raised += 1;
        }
    }
    propagate(channel, blocks, light, cache, &mut buckets, counters);
}

/// Brightening-only update at one cell: raise it from its intrinsic
/// emission, outside light and lit neighbours, then flood outward.
/// Neighbours are also queued so light can newly pass *through* the cell
/// (e.g. a roof block removed under open sky).
fn relight_seed_cell(
    channel: Channel,
    pos: usize,
    blocks: &[u8],
    light: &mut [u8],
    cache: &MaterialCache,
    neighbor: Option<NeighborFn>,
    extra_seed: Option<&NeighborSeed>,
    counters: &mut Counters,
) {
    let mut buckets = empty_buckets();
    let mut candidate = match channel {
        Channel::Sky => 0,
        Channel::Block => emission_of(&cache, blocks[pos]),
    };
    candidate = candidate.max(external_candidate(
        pos, channel, blocks, cache, neighbor, extra_seed,
    ));
    let (x, y, z) = coords(pos);
    let target_opacity = opacity_of(cache, blocks[pos]);
    for &dir in NEIGHBOR_DIRS.iter() {
        let (nx, ny, nz) = (x as i32 + dir.0, y as i32 + dir.1, z as i32 + dir.2);
        if nx < 0
            || nx >= CHUNK_WIDTH as i32
            || ny < 0
            || ny >= CHUNK_HEIGHT as i32
            || nz < 0
            || nz >= CHUNK_DEPTH as i32
        {
            continue;
        }
        let npos = index(nx as usize, ny as usize, nz as usize);
        let nlevel = channel_get(light, npos, channel);
        if nlevel > 0 {
            // Travel direction is from the neighbour into this cell.
            candidate = candidate.max(step_candidate(
                nlevel,
                target_opacity,
                (-dir.0, -dir.1, -dir.2),
                channel,
            ));
            buckets[nlevel as usize].push_back(npos);
        }
    }
    if candidate > channel_get(light, pos, channel) {
        channel_set(light, pos, channel, candidate);
        buckets[candidate as usize].push_back(pos);
        counters.raised += 1;
    }
    propagate(channel, blocks, light, cache, &mut buckets, counters);
}

fn check_blocks(blocks: &[u8]) -> Result<(), LightingError> {
    if blocks.len() == CHUNK_VOLUME {
        Ok(())
    } else {
        Err(LightingError::WrongBlockLength {
            expected: CHUNK_VOLUME,
            got: blocks.len(),
        })
    }
}

// ---------------------------------------------------------------------------
// Chunk light field
// ---------------------------------------------------------------------------

/// Packed light for one chunk, in the same index order as the blocks.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChunkLight {
    data: Box<[u8; CHUNK_VOLUME]>,
}

impl Default for ChunkLight {
    fn default() -> Self {
        Self::new_dark()
    }
}

impl ChunkLight {
    pub fn new_dark() -> Self {
        Self {
            data: Box::new([0; CHUNK_VOLUME]),
        }
    }

    pub fn from_packed(packed: &[u8]) -> Result<Self, LightingError> {
        check_blocks(packed)?;
        let mut light = Self::new_dark();
        light.data.copy_from_slice(packed);
        Ok(light)
    }

    pub fn as_slice(&self) -> &[u8] {
        &self.data[..]
    }

    pub fn packed_at(&self, x: usize, y: usize, z: usize) -> Option<u8> {
        checked_index(x, y, z).map(|i| self.data[i])
    }

    pub fn sky_at(&self, x: usize, y: usize, z: usize) -> Option<u8> {
        self.packed_at(x, y, z).map(sky_of)
    }

    pub fn block_at(&self, x: usize, y: usize, z: usize) -> Option<u8> {
        self.packed_at(x, y, z).map(block_of)
    }

    /// Full relight from scratch: emitters, open sky above, and whatever
    /// the neighbour callback reports across the borders.
    pub fn relight<M: MaterialTable + ?Sized>(
        &mut self,
        blocks: &[u8],
        neighbor: Option<NeighborFn>,
        materials: &M,
    ) -> Result<(), LightingError> {
        check_blocks(blocks)?;
        let cache = MaterialCache::new(materials);
        self.data.fill(0);
        let mut counters = Counters::default();
        for channel in [Channel::Sky, Channel::Block] {
            let mut buckets = empty_buckets();
            for pos in 0..CHUNK_VOLUME {
                let mut seed = match channel {
                    Channel::Sky => 0,
                    Channel::Block => emission_of(&cache, blocks[pos]),
                };
                let (x, y, z) = coords(pos);
                if is_border(x, y, z) {
                    seed = seed.max(external_candidate(
                        pos, channel, blocks, &cache, neighbor, None,
                    ));
                }
                if seed > 0 {
                    channel_set(&mut self.data[..], pos, channel, seed);
                    buckets[seed as usize].push_back(pos);
                }
            }
            propagate(
                channel,
                blocks,
                &mut self.data[..],
                &cache,
                &mut buckets,
                &mut counters,
            );
        }
        Ok(())
    }

    pub fn relight_default(
        &mut self,
        blocks: &[u8],
        neighbor: Option<NeighborFn>,
    ) -> Result<(), LightingError> {
        self.relight(blocks, neighbor, &DefaultMaterials)
    }

    /// Incremental relight after one block edit. `blocks` must already
    /// contain the new block at `(x, y, z)`; `old_block` is what was
    /// there before, and the stored light must have been valid for the
    /// pre-edit chunk. Pass the neighbour callback if border light
    /// matters: without it the sides/bottom are treated as dark, so
    /// light that had crossed in from a neighbour and gets unlighted
    /// cannot be restored (open sky above is still assumed).
    pub fn apply_edit<M: MaterialTable + ?Sized>(
        &mut self,
        blocks: &[u8],
        x: usize,
        y: usize,
        z: usize,
        old_block: u8,
        neighbor: Option<NeighborFn>,
        materials: &M,
    ) -> Result<EditReport, LightingError> {
        check_blocks(blocks)?;
        let pos = checked_index(x, y, z).ok_or(LightingError::PositionOutOfBounds { x, y, z })?;
        let new_block = blocks[pos];
        if new_block == old_block {
            return Ok(EditReport::default());
        }
        let cache = MaterialCache::new(materials);
        let before = self.data.to_vec();
        let mut counters = Counters::default();
        let opacity_rose = opacity_of(&cache, new_block) > opacity_of(&cache, old_block);
        for channel in [Channel::Sky, Channel::Block] {
            let darkens = opacity_rose
                || (channel == Channel::Block
                    && emission_of(&cache, new_block) < emission_of(&cache, old_block));
            if darkens {
                unlight_and_relight(
                    channel,
                    pos,
                    blocks,
                    &mut self.data[..],
                    &cache,
                    neighbor,
                    None,
                    &mut counters,
                );
            } else {
                relight_seed_cell(
                    channel,
                    pos,
                    blocks,
                    &mut self.data[..],
                    &cache,
                    neighbor,
                    None,
                    &mut counters,
                );
            }
        }
        Ok(self.report_since(&before, &counters))
    }

    pub fn apply_edit_default(
        &mut self,
        blocks: &[u8],
        x: usize,
        y: usize,
        z: usize,
        old_block: u8,
        neighbor: Option<NeighborFn>,
    ) -> Result<EditReport, LightingError> {
        self.apply_edit(blocks, x, y, z, old_block, neighbor, &DefaultMaterials)
    }

    /// Brightening light arriving from a neighbouring chunk (the usual
    /// forward of a [`BorderChange`]). Increase-only: if the outside cell
    /// may have *darkened*, use [`ChunkLight::apply_border_change`].
    pub fn apply_border_seed<M: MaterialTable + ?Sized>(
        &mut self,
        blocks: &[u8],
        seed: NeighborSeed,
        neighbor: Option<NeighborFn>,
        materials: &M,
    ) -> Result<EditReport, LightingError> {
        check_blocks(blocks)?;
        let (x, y, z) = seed
            .adjacent_inside()
            .ok_or(LightingError::InvalidBorderSeed {
                x: seed.x,
                y: seed.y,
                z: seed.z,
            })?;
        let cache = MaterialCache::new(materials);
        let before = self.data.to_vec();
        let mut counters = Counters::default();
        for channel in [Channel::Sky, Channel::Block] {
            relight_seed_cell(
                channel,
                index(x, y, z),
                blocks,
                &mut self.data[..],
                &cache,
                neighbor,
                Some(&seed),
                &mut counters,
            );
        }
        Ok(self.report_since(&before, &counters))
    }

    pub fn apply_border_seed_default(
        &mut self,
        blocks: &[u8],
        seed: NeighborSeed,
        neighbor: Option<NeighborFn>,
    ) -> Result<EditReport, LightingError> {
        self.apply_border_seed(blocks, seed, neighbor, &DefaultMaterials)
    }

    /// An outside cell changed from `old` to `new` (same position).
    /// Handles darkening across the border with the same two-queue
    /// unlight/relight as a local edit. If a neighbour callback is also
    /// passed it should already reflect the new state; `new` takes
    /// precedence at its own position either way.
    pub fn apply_border_change<M: MaterialTable + ?Sized>(
        &mut self,
        blocks: &[u8],
        old: NeighborSeed,
        new: NeighborSeed,
        neighbor: Option<NeighborFn>,
        materials: &M,
    ) -> Result<EditReport, LightingError> {
        check_blocks(blocks)?;
        if (old.x, old.y, old.z) != (new.x, new.y, new.z) {
            return Err(LightingError::BorderSeedPositionMismatch);
        }
        let (x, y, z) = new
            .adjacent_inside()
            .ok_or(LightingError::InvalidBorderSeed {
                x: new.x,
                y: new.y,
                z: new.z,
            })?;
        if old == new {
            return Ok(EditReport::default());
        }
        let cache = MaterialCache::new(materials);
        let before = self.data.to_vec();
        let mut counters = Counters::default();
        for channel in [Channel::Sky, Channel::Block] {
            let pos = index(x, y, z);
            if source_level(new.cell(), channel, &cache) < source_level(old.cell(), channel, &cache)
            {
                unlight_and_relight(
                    channel,
                    pos,
                    blocks,
                    &mut self.data[..],
                    &cache,
                    neighbor,
                    Some(&new),
                    &mut counters,
                );
            } else {
                relight_seed_cell(
                    channel,
                    pos,
                    blocks,
                    &mut self.data[..],
                    &cache,
                    neighbor,
                    Some(&new),
                    &mut counters,
                );
            }
        }
        Ok(self.report_since(&before, &counters))
    }

    pub fn apply_border_change_default(
        &mut self,
        blocks: &[u8],
        old: NeighborSeed,
        new: NeighborSeed,
        neighbor: Option<NeighborFn>,
    ) -> Result<EditReport, LightingError> {
        self.apply_border_change(blocks, old, new, neighbor, &DefaultMaterials)
    }

    fn report_since(&self, before: &[u8], counters: &Counters) -> EditReport {
        let mut report = EditReport {
            unlighted_cells: counters.unlighted,
            raised_cells: counters.raised,
            ..EditReport::default()
        };
        for (pos, (&old, &new)) in before.iter().zip(self.data.iter()).enumerate() {
            if old != new {
                report.changed_cells += 1;
                let (x, y, z) = coords(pos);
                if is_border(x, y, z) {
                    report
                        .border_changes
                        .push(BorderChange { x, y, z, old, new });
                }
            }
        }
        report
    }
}

/// Full relight into a fresh [`ChunkLight`] with custom materials.
pub fn relight_chunk_with<M: MaterialTable + ?Sized>(
    blocks: &[u8],
    neighbor: Option<NeighborFn>,
    materials: &M,
) -> Result<ChunkLight, LightingError> {
    let mut light = ChunkLight::new_dark();
    light.relight(blocks, neighbor, materials)?;
    Ok(light)
}

/// Full relight into a fresh [`ChunkLight`] with the default materials.
pub fn relight_chunk(
    blocks: &[u8],
    neighbor: Option<NeighborFn>,
) -> Result<ChunkLight, LightingError> {
    relight_chunk_with(blocks, neighbor, &DefaultMaterials)
}

// ---------------------------------------------------------------------------
// Benchmark helpers (return durations; assertions, if any, are the caller's)
// ---------------------------------------------------------------------------

/// Deterministic, non-trivial scene for benchmarking: stone depths with a
/// cave pocket and lanterns, a grass surface, leaf canopy patches, a
/// water pond and an ember block. Not worldgen — just lighting load.
pub fn benchmark_scene_blocks() -> Vec<u8> {
    let mut blocks = vec![BLOCK_AIR; CHUNK_VOLUME];
    for y in 0..CHUNK_HEIGHT {
        for z in 0..CHUNK_DEPTH {
            for x in 0..CHUNK_WIDTH {
                let id = if y < 24 {
                    3 // stone
                } else if y == 24 {
                    1 // grass
                } else if y == 25 && (x * 7 + z * 13) % 11 == 0 {
                    BLOCK_LEAVES
                } else if y == 25 && x >= 11 && z >= 11 {
                    BLOCK_WATER
                } else {
                    BLOCK_AIR
                };
                blocks[index(x, y, z)] = id;
            }
        }
    }
    // Cave pocket with light sources.
    for y in 10..18 {
        for z in 3..13 {
            for x in 3..13 {
                blocks[index(x, y, z)] = BLOCK_AIR;
            }
        }
    }
    blocks[index(4, 11, 4)] = BLOCK_LANTERN;
    blocks[index(11, 16, 11)] = BLOCK_EMBER;
    blocks[index(8, 26, 8)] = BLOCK_LANTERN;
    blocks
}

/// Time `iterations` full relights of `blocks` (default materials, no
/// neighbours), reusing one light buffer.
pub fn benchmark_full_relight(blocks: &[u8], iterations: u32) -> Result<Duration, LightingError> {
    check_blocks(blocks)?;
    let mut light = ChunkLight::new_dark();
    let start = Instant::now();
    for _ in 0..iterations {
        light.relight_default(blocks, None)?;
        std::hint::black_box(light.as_slice());
    }
    Ok(start.elapsed())
}

/// Time `iterations` incremental edits toggling one cell between
/// `block_a` and `block_b` (default materials, no neighbours). Setup
/// (initial full relight) is not timed; each timed edit includes the
/// report diff, as in real use.
pub fn benchmark_incremental_edit(
    blocks: &[u8],
    x: usize,
    y: usize,
    z: usize,
    block_a: u8,
    block_b: u8,
    iterations: u32,
) -> Result<Duration, LightingError> {
    check_blocks(blocks)?;
    let pos = checked_index(x, y, z).ok_or(LightingError::PositionOutOfBounds { x, y, z })?;
    let mut blocks = blocks.to_vec();
    blocks[pos] = block_a;
    let mut light = relight_chunk(&blocks, None)?;
    let start = Instant::now();
    for i in 0..iterations {
        let (old, new) = if i % 2 == 0 {
            (block_a, block_b)
        } else {
            (block_b, block_a)
        };
        blocks[pos] = new;
        let report = light.apply_edit_default(&blocks, x, y, z, old, None)?;
        std::hint::black_box(report.changed_cells);
    }
    Ok(start.elapsed())
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;

    const STONE: u8 = 3;
    const GRASS: u8 = 1;

    fn filled(block: u8) -> Vec<u8> {
        vec![block; CHUNK_VOLUME]
    }

    fn set(blocks: &mut [u8], x: usize, y: usize, z: usize, block: u8) {
        blocks[index(x, y, z)] = block;
    }

    fn sky(light: &ChunkLight, x: usize, y: usize, z: usize) -> u8 {
        light.sky_at(x, y, z).unwrap()
    }

    fn blk(light: &ChunkLight, x: usize, y: usize, z: usize) -> u8 {
        light.block_at(x, y, z).unwrap()
    }

    fn max_block(light: &ChunkLight) -> u8 {
        light.as_slice().iter().map(|&p| block_of(p)).max().unwrap()
    }

    #[test]
    fn pack_unpack_and_index_order() {
        assert_eq!(pack(15, 14), 0xfe);
        assert_eq!(sky_of(0xfe), 15);
        assert_eq!(block_of(0xfe), 14);
        assert_eq!(pack(99, 99), 0xff, "levels clamp to 15");
        assert_eq!(index(0, 0, 0), 0);
        assert_eq!(index(1, 0, 0), 1);
        assert_eq!(index(0, 0, 1), 16);
        assert_eq!(index(0, 1, 0), 256);
        assert_eq!(index(15, 63, 15), CHUNK_VOLUME - 1);
        assert_eq!(checked_index(16, 0, 0), None);
        assert_eq!(checked_index(0, 64, 0), None);
    }

    #[test]
    fn material_table_covers_current_blocks() {
        let m = |b: u8| default_material(b);
        assert_eq!(m(BLOCK_AIR), LightMaterial::new(0, 0));
        assert_eq!(m(BLOCK_GLASS).opacity, 1);
        assert_eq!(m(CROP_BASE).opacity, 1, "crops are translucent");
        assert_eq!(m(72).opacity, 1, "last crop stage");
        assert_eq!(m(BLOCK_LEAVES).opacity, 2);
        assert_eq!(m(BLOCK_DARK_LEAVES).opacity, 2);
        assert_eq!(m(30).opacity, 2, "oak leaves");
        assert_eq!(m(BLOCK_WATER).opacity, 3);
        assert_eq!(m(BLOCK_ICE).opacity, 2);
        assert_eq!(m(BLOCK_EMBER), LightMaterial::new(15, 15));
        assert_eq!(m(BLOCK_LAVA), LightMaterial::new(3, 15));
        assert_eq!(m(BLOCK_LANTERN), LightMaterial::new(1, 14));
        assert_eq!(m(STONE).opacity, 15);
        // Dyed ranges: carpet and glass clear-ish, wool/concrete opaque.
        assert_eq!(m(198).opacity, 1, "dyed carpet");
        assert_eq!(m(214 + 3).opacity, 1, "dyed glass");
        assert_eq!(m(182).opacity, 15, "dyed wool");
        assert_eq!(m(230).opacity, 15, "dyed concrete");
        // Variants: fence form spills, door form blocks.
        assert_eq!(m(VARIANT_BASE + 3).opacity, 1, "variant fence");
        assert_eq!(m(VARIANT_BASE + 5).opacity, 15, "variant door");
        assert_eq!(m(BLOCK_SIGN).opacity, 1);
        // Unknown / item / missing ids never leak light.
        assert_eq!(m(100).opacity, 15);
        assert_eq!(m(255), LightMaterial::OPAQUE);
    }

    #[test]
    fn open_sky_column_is_fully_lit_to_the_ground() {
        let mut blocks = filled(BLOCK_AIR);
        for z in 0..16 {
            for x in 0..16 {
                set(&mut blocks, x, 10, z, GRASS);
            }
        }
        let light = relight_chunk(&blocks, None).unwrap();
        for y in 11..64 {
            assert_eq!(sky(&light, 8, y, 8), 15, "y={y}");
        }
        assert_eq!(sky(&light, 8, 10, 8), 0, "inside the ground block");
        assert_eq!(sky(&light, 8, 9, 8), 0, "under a sealed ground layer");
        assert_eq!(max_block(&light), 0);
    }

    #[test]
    fn sky_overhang_decays_sideways_under_the_roof() {
        let mut blocks = filled(BLOCK_AIR);
        // Stone roof over the west half at y=40; east half open.
        for z in 0..16 {
            for x in 0..8 {
                set(&mut blocks, x, 40, z, STONE);
            }
        }
        let light = relight_chunk(&blocks, None).unwrap();
        assert_eq!(sky(&light, 0, 41, 8), 15, "above the roof");
        assert_eq!(sky(&light, 0, 40, 8), 0, "inside the roof");
        assert_eq!(sky(&light, 8, 39, 8), 15, "open column beside the roof");
        // One level per step westward under the overhang.
        for x in 0..8 {
            assert_eq!(sky(&light, x, 39, 8), 7 + x as u8, "x={x}");
        }
        // The gradient persists deeper: each level is fed sideways from
        // the open columns, not from above.
        assert_eq!(sky(&light, 7, 20, 8), 14);
        assert_eq!(sky(&light, 0, 20, 8), 7);
    }

    #[test]
    fn glass_roof_keeps_sky_leaves_and_water_attenuate() {
        // Glass roof: beam passes undecayed.
        let mut blocks = filled(BLOCK_AIR);
        for z in 0..16 {
            for x in 0..16 {
                set(&mut blocks, x, 40, z, BLOCK_GLASS);
            }
        }
        let light = relight_chunk(&blocks, None).unwrap();
        assert_eq!(sky(&light, 8, 40, 8), 15);
        assert_eq!(sky(&light, 8, 39, 8), 15);
        assert_eq!(sky(&light, 8, 0, 8), 15);

        // Leaves canopy: -2 into the leaves, then -1 per air cell below.
        let mut blocks = filled(BLOCK_AIR);
        for z in 0..16 {
            for x in 0..16 {
                set(&mut blocks, x, 40, z, BLOCK_LEAVES);
            }
        }
        let light = relight_chunk(&blocks, None).unwrap();
        assert_eq!(sky(&light, 8, 41, 8), 15);
        assert_eq!(sky(&light, 8, 40, 8), 13);
        assert_eq!(sky(&light, 8, 39, 8), 12);
        assert_eq!(sky(&light, 8, 38, 8), 11);

        // Water column at the top: -3 per cell of depth.
        let mut blocks = filled(BLOCK_AIR);
        for y in 60..64 {
            for z in 0..16 {
                for x in 0..16 {
                    set(&mut blocks, x, y, z, BLOCK_WATER);
                }
            }
        }
        let light = relight_chunk(&blocks, None).unwrap();
        assert_eq!(sky(&light, 8, 63, 8), 12);
        assert_eq!(sky(&light, 8, 62, 8), 9);
        assert_eq!(sky(&light, 8, 61, 8), 6);
        assert_eq!(sky(&light, 8, 60, 8), 3);
        assert_eq!(sky(&light, 8, 59, 8), 2);
    }

    #[test]
    fn torch_manhattan_falloff_in_a_cave() {
        // A torch is not a core block id; supply it via the material
        // callback (id 200, emission 14) to exercise that path.
        let torch = |b: u8| {
            if b == 200 {
                LightMaterial::new(1, 14)
            } else {
                default_material(b)
            }
        };
        let mut blocks = filled(STONE);
        for y in 17..48 {
            for z in 1..15 {
                for x in 1..15 {
                    set(&mut blocks, x, y, z, BLOCK_AIR);
                }
            }
        }
        set(&mut blocks, 8, 32, 8, 200);
        let light = relight_chunk_with(&blocks, None, &torch).unwrap();
        assert_eq!(blk(&light, 8, 32, 8), 14);
        assert_eq!(blk(&light, 9, 32, 8), 13);
        assert_eq!(blk(&light, 5, 32, 8), 11);
        assert_eq!(blk(&light, 8, 37, 8), 9);
        assert_eq!(blk(&light, 8, 32, 1), 7);
        assert_eq!(blk(&light, 9, 33, 9), 11, "diagonal costs Manhattan");
        assert_eq!(blk(&light, 10, 29, 12), 5, "2+3+4 steps from 14");
        assert_eq!(blk(&light, 8, 45, 8), 1, "13 steps");
        assert_eq!(blk(&light, 8, 46, 8), 0, "14 steps: fully decayed");
        assert_eq!(blk(&light, 0, 32, 8), 0, "inside the cave wall");
        // Sealed cave: no sky anywhere in the pocket.
        assert_eq!(sky(&light, 8, 32, 8), 0);
        assert_eq!(sky(&light, 8, 47, 8), 0);
    }

    #[test]
    fn opacity_tunnels_glass_leaves_water() {
        // Three sealed tunnels, lantern at x=2, test material at x=3.
        let mut blocks = filled(STONE);
        for (z, material) in [(4usize, BLOCK_GLASS), (8, BLOCK_LEAVES), (12, BLOCK_WATER)] {
            for x in 1..15 {
                set(&mut blocks, x, 32, z, BLOCK_AIR);
            }
            set(&mut blocks, 2, 32, z, BLOCK_LANTERN);
            set(&mut blocks, 3, 32, z, material);
        }
        let light = relight_chunk(&blocks, None).unwrap();
        // Glass costs the usual 1; leaves cost 2; water costs 3.
        assert_eq!((blk(&light, 3, 32, 4), blk(&light, 4, 32, 4)), (13, 12));
        assert_eq!((blk(&light, 3, 32, 8), blk(&light, 4, 32, 8)), (12, 11));
        assert_eq!((blk(&light, 3, 32, 12), blk(&light, 4, 32, 12)), (11, 10));
        assert_eq!(blk(&light, 1, 32, 4), 13, "behind the lantern");
    }

    #[test]
    fn opaque_emitter_radiates_but_holds_no_sky() {
        let mut blocks = filled(BLOCK_AIR);
        set(&mut blocks, 8, 32, 8, BLOCK_EMBER);
        set(&mut blocks, 8, 20, 8, BLOCK_LAVA);
        let light = relight_chunk(&blocks, None).unwrap();
        assert_eq!(blk(&light, 8, 32, 8), 15);
        assert_eq!(sky(&light, 8, 32, 8), 0, "ember is opaque");
        assert_eq!(blk(&light, 9, 32, 8), 14);
        assert_eq!(sky(&light, 8, 31, 8), 14, "shadow cell refilled sideways");
        assert_eq!(blk(&light, 8, 20, 8), 15, "lava cell");
        assert_eq!(blk(&light, 8, 21, 8), 14);
    }

    #[test]
    fn border_neighbours_seed_full_relight() {
        // Sealed tunnel along x at y=32, z=8.
        let mut blocks = filled(STONE);
        for x in 0..16 {
            set(&mut blocks, x, 32, 8, BLOCK_AIR);
        }
        let neighbor = |x: i32, y: i32, z: i32| -> Option<NeighborCell> {
            match (x, y, z) {
                // Lantern just west of the chunk, light byte supplied.
                (-1, 32, 8) => Some(NeighborCell {
                    block: BLOCK_LANTERN,
                    light: pack(0, 14),
                }),
                // Bright sky just east of the chunk (cave mouth).
                (16, 32, 8) => Some(NeighborCell {
                    block: BLOCK_AIR,
                    light: pack(15, 0),
                }),
                _ => None,
            }
        };
        let light = relight_chunk(&blocks, Some(&neighbor)).unwrap();
        assert_eq!(blk(&light, 0, 32, 8), 13, "crossed the west border");
        assert_eq!(blk(&light, 1, 32, 8), 12);
        assert_eq!(blk(&light, 13, 32, 8), 0, "decayed before the far end");
        assert_eq!(sky(&light, 15, 32, 8), 14, "crossed the east border");
        assert_eq!(sky(&light, 14, 32, 8), 13);
        assert_eq!(sky(&light, 0, 32, 8), 0);

        // Emission fallback: neighbour reports the block but a dark byte.
        let dark_byte = |x: i32, y: i32, z: i32| -> Option<NeighborCell> {
            if (x, y, z) == (-1, 32, 8) {
                Some(NeighborCell {
                    block: BLOCK_LANTERN,
                    light: 0,
                })
            } else {
                None
            }
        };
        let light = relight_chunk(&blocks, Some(&dark_byte)).unwrap();
        assert_eq!(blk(&light, 0, 32, 8), 13);
    }

    #[test]
    fn neighbour_above_suppresses_open_sky_for_that_column() {
        let blocks = filled(BLOCK_AIR);
        let neighbor = |x: i32, y: i32, z: i32| -> Option<NeighborCell> {
            if (x, y, z) == (8, 64, 8) {
                Some(NeighborCell {
                    block: STONE,
                    light: 0,
                })
            } else {
                None
            }
        };
        let light = relight_chunk(&blocks, Some(&neighbor)).unwrap();
        assert_eq!(sky(&light, 7, 63, 8), 15, "open column");
        assert_eq!(sky(&light, 8, 63, 8), 14, "roofed from above, side-lit");
        assert_eq!(sky(&light, 8, 40, 8), 14);
    }

    #[test]
    fn removing_the_only_lantern_leaves_darkness() {
        let mut blocks = filled(STONE);
        for y in 24..40 {
            for z in 4..12 {
                for x in 4..12 {
                    set(&mut blocks, x, y, z, BLOCK_AIR);
                }
            }
        }
        set(&mut blocks, 8, 32, 8, BLOCK_LANTERN);
        let mut light = relight_chunk(&blocks, None).unwrap();
        assert_eq!(blk(&light, 8, 32, 8), 14);

        set(&mut blocks, 8, 32, 8, BLOCK_AIR);
        let report = light
            .apply_edit_default(&blocks, 8, 32, 8, BLOCK_LANTERN, None)
            .unwrap();
        assert!(report.changed_cells > 50, "the lit pocket went dark");
        assert_eq!(max_block(&light), 0);
        assert_eq!(light, relight_chunk(&blocks, None).unwrap());
    }

    #[test]
    fn second_source_refills_after_removal() {
        let mut blocks = filled(BLOCK_AIR);
        set(&mut blocks, 4, 32, 8, BLOCK_LANTERN);
        set(&mut blocks, 12, 32, 8, BLOCK_LANTERN);
        let mut light = relight_chunk(&blocks, None).unwrap();
        assert_eq!(blk(&light, 8, 32, 8), 10, "midpoint, 4 from each");

        set(&mut blocks, 4, 32, 8, BLOCK_AIR);
        light
            .apply_edit_default(&blocks, 4, 32, 8, BLOCK_LANTERN, None)
            .unwrap();
        assert_eq!(blk(&light, 8, 32, 8), 10, "still fed by the survivor");
        assert_eq!(blk(&light, 4, 32, 8), 6, "8 steps from the survivor");
        assert_eq!(blk(&light, 0, 32, 8), 2);
        assert_eq!(sky(&light, 4, 32, 8), 15, "sky channel untouched");
        assert_eq!(light, relight_chunk(&blocks, None).unwrap());
    }

    #[test]
    fn placing_and_removing_a_roof_block_moves_the_sky_beam() {
        let mut blocks = filled(BLOCK_AIR);
        let mut light = relight_chunk(&blocks, None).unwrap();
        assert_eq!(sky(&light, 8, 0, 8), 15);

        set(&mut blocks, 8, 40, 8, STONE);
        light
            .apply_edit_default(&blocks, 8, 40, 8, BLOCK_AIR, None)
            .unwrap();
        assert_eq!(sky(&light, 8, 40, 8), 0);
        assert_eq!(sky(&light, 8, 39, 8), 14, "side-lit under the block");
        assert_eq!(sky(&light, 8, 0, 8), 14, "whole column drops to 14");
        assert_eq!(sky(&light, 7, 39, 8), 15, "neighbour column intact");
        assert_eq!(light, relight_chunk(&blocks, None).unwrap());

        set(&mut blocks, 8, 40, 8, BLOCK_AIR);
        light
            .apply_edit_default(&blocks, 8, 40, 8, STONE, None)
            .unwrap();
        assert_eq!(sky(&light, 8, 0, 8), 15, "beam restored");
        assert_eq!(light, relight_chunk(&blocks, None).unwrap());
    }

    #[test]
    fn opening_a_roof_lets_sky_into_the_cave() {
        let mut blocks = filled(BLOCK_AIR);
        for z in 0..16 {
            for x in 0..16 {
                set(&mut blocks, x, 40, z, STONE);
            }
        }
        let mut light = relight_chunk(&blocks, None).unwrap();
        assert_eq!(sky(&light, 8, 39, 8), 0, "sealed under the roof");

        set(&mut blocks, 8, 40, 8, BLOCK_AIR);
        light
            .apply_edit_default(&blocks, 8, 40, 8, STONE, None)
            .unwrap();
        assert_eq!(sky(&light, 8, 39, 8), 15, "beam through the hole");
        assert_eq!(sky(&light, 8, 0, 8), 15);
        assert_eq!(sky(&light, 7, 39, 8), 14);
        assert_eq!(sky(&light, 0, 39, 8), 7);
        assert_eq!(light, relight_chunk(&blocks, None).unwrap());
    }

    #[test]
    fn border_crossing_round_trip_between_two_chunks() {
        // Chunk A: place a lantern on its east border.
        let mut blocks_a = filled(BLOCK_AIR);
        let mut light_a = relight_chunk(&blocks_a, None).unwrap();
        set(&mut blocks_a, 15, 32, 8, BLOCK_LANTERN);
        let report = light_a
            .apply_edit_default(&blocks_a, 15, 32, 8, BLOCK_AIR, None)
            .unwrap();
        let change = report
            .border_changes
            .iter()
            .find(|c| (c.x, c.y, c.z) == (15, 32, 8))
            .expect("border cell change reported");
        assert_eq!(change.old, pack(15, 0));
        assert_eq!(change.new, pack(15, 14));

        // Forward it into chunk B (east of A): offset (-16, 0, 0).
        let seed = change.to_seed(BLOCK_LANTERN, (-16, 0, 0));
        assert_eq!((seed.x, seed.y, seed.z), (-1, 32, 8));
        let blocks_b = filled(BLOCK_AIR);
        let mut light_b = relight_chunk(&blocks_b, None).unwrap();
        assert_eq!(blk(&light_b, 0, 32, 8), 0);
        light_b
            .apply_border_seed_default(&blocks_b, seed, None)
            .unwrap();
        assert_eq!(blk(&light_b, 0, 32, 8), 13, "light crossed into B");
        assert_eq!(blk(&light_b, 1, 32, 8), 12);
        assert_eq!(sky(&light_b, 0, 32, 8), 15);

        // Remove the lantern in A and forward the darkening to B.
        set(&mut blocks_a, 15, 32, 8, BLOCK_AIR);
        let report = light_a
            .apply_edit_default(&blocks_a, 15, 32, 8, BLOCK_LANTERN, None)
            .unwrap();
        let change = report
            .border_changes
            .iter()
            .find(|c| (c.x, c.y, c.z) == (15, 32, 8))
            .expect("border darkening reported");
        let dark_seed = change.to_seed(BLOCK_AIR, (-16, 0, 0));
        light_b
            .apply_border_change_default(&blocks_b, seed, dark_seed, None)
            .unwrap();
        assert_eq!(max_block(&light_b), 0, "B went dark again");
        assert_eq!(sky(&light_b, 0, 32, 8), 15, "sky survived the unlight");
    }

    /// Deterministic pseudo-random edit sequences must always land exactly
    /// on the full-relight result, with and without border neighbours.
    #[test]
    fn incremental_edits_match_full_relight() {
        let palette = [
            BLOCK_AIR,
            STONE,
            BLOCK_GLASS,
            BLOCK_LEAVES,
            BLOCK_WATER,
            BLOCK_LANTERN,
            BLOCK_EMBER,
            CROP_BASE,
            BLOCK_LAVA,
            GRASS,
        ];
        // Constant neighbours: a lantern west, bright sky east, dark north.
        let neighbor = |x: i32, y: i32, z: i32| -> Option<NeighborCell> {
            match (x, y, z) {
                (-1, 30, 8) => Some(NeighborCell {
                    block: BLOCK_LANTERN,
                    light: pack(0, 14),
                }),
                (16, 45, 4) => Some(NeighborCell {
                    block: BLOCK_AIR,
                    light: pack(15, 0),
                }),
                _ => None,
            }
        };
        for use_neighbor in [false, true] {
            let nb: Option<NeighborFn> = if use_neighbor { Some(&neighbor) } else { None };
            let mut blocks = benchmark_scene_blocks();
            let mut light = relight_chunk(&blocks, nb).unwrap();
            let mut state: u64 = 0x9e37_79b9_7f4a_7c15;
            let mut next = move || {
                state ^= state << 13;
                state ^= state >> 7;
                state ^= state << 17;
                state
            };
            for step in 0..80 {
                let x = (next() % 16) as usize;
                let y = (next() % 64) as usize;
                let z = (next() % 16) as usize;
                let new_block = palette[(next() % palette.len() as u64) as usize];
                let old_block = blocks[index(x, y, z)];
                blocks[index(x, y, z)] = new_block;
                light
                    .apply_edit_default(&blocks, x, y, z, old_block, nb)
                    .unwrap();
                let expected = relight_chunk(&blocks, nb).unwrap();
                assert_eq!(
                    light, expected,
                    "step {step}: edit ({x}, {y}, {z}) {old_block} -> {new_block}, neighbor={use_neighbor}"
                );
            }
        }
    }

    #[test]
    fn relight_is_deterministic() {
        let blocks = benchmark_scene_blocks();
        let a = relight_chunk(&blocks, None).unwrap();
        let b = relight_chunk(&blocks, None).unwrap();
        assert_eq!(a, b);
        assert_eq!(sky(&a, 8, 63, 8), 15);
        assert_eq!(max_block(&a), 15, "ember in the cave");
        assert!(blk(&a, 4, 11, 4) == 14, "cave lantern");
    }

    #[test]
    fn errors_are_reported_not_panicked() {
        let short = vec![0u8; 100];
        assert!(matches!(
            relight_chunk(&short, None),
            Err(LightingError::WrongBlockLength { .. })
        ));
        let blocks = filled(BLOCK_AIR);
        let mut light = ChunkLight::new_dark();
        assert!(matches!(
            light.apply_edit_default(&blocks, 16, 0, 0, BLOCK_AIR, None),
            Err(LightingError::PositionOutOfBounds { .. })
        ));
        let inside_seed = NeighborSeed {
            x: 3,
            y: 3,
            z: 3,
            block: BLOCK_LANTERN,
            light: pack(0, 14),
        };
        assert!(matches!(
            light.apply_border_seed_default(&blocks, inside_seed, None),
            Err(LightingError::InvalidBorderSeed { .. })
        ));
        let west = NeighborSeed {
            x: -1,
            y: 3,
            z: 3,
            block: BLOCK_LANTERN,
            light: pack(0, 14),
        };
        let east = NeighborSeed { x: 16, ..west };
        assert!(matches!(
            light.apply_border_change_default(&blocks, west, east, None),
            Err(LightingError::BorderSeedPositionMismatch)
        ));
        // No-op edit and no-op border change report zero work.
        let report = light
            .apply_edit_default(&blocks, 1, 2, 3, BLOCK_AIR, None)
            .unwrap();
        assert_eq!(report, EditReport::default());
        let report = light
            .apply_border_change_default(&blocks, west, west, None)
            .unwrap();
        assert_eq!(report, EditReport::default());
    }

    #[test]
    fn benchmarks_run_within_generous_bounds() {
        let blocks = benchmark_scene_blocks();
        let full = benchmark_full_relight(&blocks, 20).unwrap();
        let edit =
            benchmark_incremental_edit(&blocks, 8, 14, 8, BLOCK_AIR, BLOCK_LANTERN, 200).unwrap();
        println!("benchmark: 20 full relights in {full:?}");
        println!("benchmark: 200 incremental lantern toggles in {edit:?}");
        // Deliberately generous: this guards against pathological blowups,
        // not machine speed. Real numbers are printed above.
        assert!(
            full < Duration::from_secs(10),
            "full relight too slow: {full:?}"
        );
        assert!(
            edit < Duration::from_secs(10),
            "incremental edit too slow: {edit:?}"
        );
    }
}
