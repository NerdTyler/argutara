//! Palette chunk store: the save-format successor to the legacy `u8` chunk
//! plus `"x y z block"` edit lines (see `world.rs`).
//!
//! Design rules, in order of importance:
//!
//! 1. **Content identity is a namespaced string ID** (`argutus:stone`,
//!    `examplemod:ember_block`). Numeric IDs are a `u16` palette local to a
//!    chunk (or shared via [`WorldPalette`]); they never outlive the palette
//!    that defines them. A chunk therefore holds up to 65,536 distinct IDs —
//!    the `u8` ceiling of 256 block types is gone.
//! 2. **Unknown mod IDs are preserved exactly.** Deserialization never
//!    consults a registry, never normalizes, and never substitutes air for an
//!    ID it does not recognize. A chunk saved with a mod installed loads,
//!    re-saves byte-identically, and keeps its blocks with the mod removed;
//!    the blocks come back when the mod does. Palette order is preserved too
//!    (compaction is an explicit [`Chunk::compact_palette`] call, never a
//!    side effect of saving).
//! 3. **No external dependencies.** Compression is hand-rolled: bit-packed
//!    palette indices plus run-length encoding with LEB128 varints, whichever
//!    is smaller per payload, with a raw fallback so incompressible data
//!    never grows beyond the packed size plus a tag byte. (No deflate: core
//!    has no crates available, and RLE over palette indices captures most of
//!    the win on terrain-shaped data anyway.)
//! 4. **Corruption is loud.** Magic, format version, and a CRC-32 over the
//!    whole body are checked before any field is trusted; every length,
//!    count, index, and run total is bounds-checked during parsing. A bad
//!    file is an `Err`, never a silently half-loaded chunk.
//!
//! Cell layout matches `world.rs`: index `(y * 16 + z) * 16 + x`, chunk
//! footprint 16×16, height 64, 16,384 cells. Light is packed one byte per cell
//! (low nibble = sky 0–15, high nibble = block 0–15), 16,384 bytes raw,
//! RLE-compressed in the file like everything else.
//!
//! This module is intentionally self-contained (std only, no `crate::`
//! references) so it can be verified standalone with
//! `rustc --test chunk_store.rs`. Wiring it into the crate is one line in
//! `lib.rs`: `pub mod chunk_store;`
//!
//! ## Binary format v1
//!
//! ```text
//! magic          6 bytes  "ARGCHK"
//! version        u16 LE   1
//! flags          u8       must be 0 in v1
//! cx, cz         zigzag varint each
//! palette        varint count (1..=65536), then per entry:
//!                  varint byte-len (1..=1024) + UTF-8 bytes, entry 0 = argutus:air
//! bits           u8       bit width of palette indices (= bits_for(count))
//! blocks         u8 tag   0 = raw bit-packed words, 1 = RLE over indices
//!                  raw: varint byte-len (= bits*2048) + little-endian words
//!                  rle: (varint run_len-1, varint palette index)* summing to 16384
//! light          u8 tag   0 = raw 16384 packed bytes, 1 = RLE over bytes
//! metadata       varint count, then per entry (keys strictly increasing):
//!                  string key, u8 value tag, tagged payload
//! cell metadata  varint count, then per entry (cell indices increasing):
//!                  varint cell index, metadata map as above (non-empty)
//! checksum       u32 LE   CRC-32 (IEEE) of every preceding byte
//! ```
//!
//! Varints are canonical LEB128 (overlong encodings are rejected). Each
//! payload independently picks raw vs RLE by whichever encodes smaller, so
//! encoding is deterministic: `serialize(deserialize(serialize(c)))` is
//! byte-identical to `serialize(c)`.

use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::fmt;
use std::time::{Duration, Instant};

pub const CHUNK_X: usize = 16;
pub const CHUNK_Y: usize = 64;
pub const CHUNK_Z: usize = 16;
pub const CELLS: usize = CHUNK_X * CHUNK_Y * CHUNK_Z; // 16_384
/// Packed light size: one byte per cell, low nibble sky / high nibble block.
pub const LIGHT_BYTES: usize = CELLS; // 16_384
/// Palette index 0 is always this ID.
pub const AIR_ID: &str = "argutus:air";
/// Hard cap on distinct IDs per palette (`u16` indices).
pub const MAX_PALETTE: usize = u16::MAX as usize + 1; // 65_536

pub const FORMAT_MAGIC: &[u8; 6] = b"ARGCHK";
pub const FORMAT_VERSION: u16 = 1;

const MAX_ID_BYTES: usize = 1024;
const MAX_META_KEY_BYTES: usize = 256;
const MAX_META_ENTRIES: usize = 65_536;
/// Sanity cap on input size: a legitimate v1 chunk is well under this
/// (worst case ≈ 32 KiB packed blocks + 16 KiB light + palette/metadata).
const MAX_INPUT_BYTES: usize = 16 * 1024 * 1024;

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ChunkStoreError {
    /// ID failed namespaced-ID validation (`ns:path`, lowercase — same rules
    /// as `NamespacedId::parse` in `lib.rs`).
    InvalidId(String),
    /// Coordinates outside 16×64×16.
    OutOfBounds { x: i32, y: i32, z: i32 },
    /// Palette already holds 65,536 distinct IDs.
    PaletteFull,
    /// Palette index with no entry.
    UnknownPaletteIndex(u16),
    /// Light level above 15.
    InvalidLight(u8),
    /// Input does not start with the format magic.
    BadMagic,
    /// Format version this build cannot read.
    UnsupportedVersion(u16),
    /// CRC-32 mismatch: the file is corrupt (or truncated/extended).
    ChecksumMismatch { expected: u32, actual: u32 },
    /// Input ended before a complete chunk could be read.
    Truncated,
    /// Extra bytes after the chunk body.
    TrailingBytes(usize),
    /// Structurally invalid data (bad counts, runs, indices, flags, …).
    Corrupt(String),
    /// A legacy edit line that does not parse.
    LegacyLine { line: usize, message: String },
    /// Slice of the wrong length (legacy chunk, light, index list, …).
    WrongLength { expected: usize, actual: usize },
    /// IDs with no mapping in a caller-supplied table. Never silently
    /// replaced with air — the caller decides.
    UnknownIds(Vec<String>),
    /// Migration base chunk is for different coordinates than requested.
    CoordMismatch { expected: (i32, i32), actual: (i32, i32) },
}

impl fmt::Display for ChunkStoreError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidId(s) => write!(f, "invalid namespaced id: '{s}'"),
            Self::OutOfBounds { x, y, z } => {
                write!(f, "cell ({x}, {y}, {z}) outside 16x64x16 chunk")
            }
            Self::PaletteFull => write!(f, "palette full ({MAX_PALETTE} ids)"),
            Self::UnknownPaletteIndex(i) => write!(f, "palette index {i} has no entry"),
            Self::InvalidLight(v) => write!(f, "light level {v} above 15"),
            Self::BadMagic => write!(f, "not an argutus chunk file (bad magic)"),
            Self::UnsupportedVersion(v) => {
                write!(f, "chunk format v{v} not supported (this build reads v{FORMAT_VERSION})")
            }
            Self::ChecksumMismatch { expected, actual } => write!(
                f,
                "chunk checksum mismatch (stored {expected:#010x}, computed {actual:#010x}): file is corrupt"
            ),
            Self::Truncated => write!(f, "chunk data truncated"),
            Self::TrailingBytes(n) => write!(f, "{n} trailing bytes after chunk body"),
            Self::Corrupt(m) => write!(f, "corrupt chunk data: {m}"),
            Self::LegacyLine { line, message } => {
                write!(f, "legacy save line {line}: {message}")
            }
            Self::WrongLength { expected, actual } => {
                write!(f, "wrong length: want {expected}, got {actual}")
            }
            Self::UnknownIds(ids) => write!(f, "no mapping for ids: {}", ids.join(", ")),
            Self::CoordMismatch { expected, actual } => write!(
                f,
                "chunk coords mismatch: want {expected:?}, base chunk is {actual:?}"
            ),
        }
    }
}
impl std::error::Error for ChunkStoreError {}

type Result<T> = std::result::Result<T, ChunkStoreError>;

fn corrupt<T>(msg: impl Into<String>) -> Result<T> {
    Err(ChunkStoreError::Corrupt(msg.into()))
}

// ---------------------------------------------------------------------------
// Namespaced IDs
// ---------------------------------------------------------------------------

fn valid_part(s: &str) -> bool {
    // Mirrors lib.rs `valid_part` exactly so IDs accepted here are accepted
    // by the registry and vice versa.
    !s.is_empty()
        && s.chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, '_' | '-' | '/'))
}

/// Validate a namespaced ID (`namespace:path`). This gates *new* IDs entering
/// a palette through the checked API; IDs read from disk or migrated from a
/// legacy table are preserved exactly without re-validation (see
/// [`Chunk::intern_preserving_exact`]).
pub fn validate_namespaced_id(id: &str) -> Result<()> {
    match id.split_once(':') {
        Some((ns, path)) if valid_part(ns) && valid_part(path) => Ok(()),
        _ => Err(ChunkStoreError::InvalidId(id.to_string())),
    }
}

/// The placeholder ID a legacy `u8` block with no table entry migrates to.
/// The numeric value survives in the name, so nothing is lost and a later
/// table fix can map it back.
pub fn unknown_legacy_id(block: u8) -> String {
    format!("legacy:unknown_{block}")
}

/// Bit width needed for palette indices into a palette of `len` entries.
/// 0 for a single-entry (all-air) palette, 16 at the 65,536 cap.
pub fn bits_for_palette_len(len: usize) -> u8 {
    if len <= 1 {
        0
    } else {
        // Bits needed to represent len-1.
        (usize::BITS - (len - 1).leading_zeros()) as u8
    }
}

/// Cell index for local coordinates, or `None` outside the chunk.
/// Layout matches `world.rs`: `(y * 16 + z) * 16 + x`.
pub fn cell_index(x: usize, y: usize, z: usize) -> Option<usize> {
    if x < CHUNK_X && y < CHUNK_Y && z < CHUNK_Z {
        Some((y * CHUNK_Z + z) * CHUNK_X + x)
    } else {
        None
    }
}

/// Inverse of [`cell_index`].
pub fn cell_coords(index: usize) -> Option<(usize, usize, usize)> {
    if index >= CELLS {
        return None;
    }
    Some((index % CHUNK_X, index / (CHUNK_X * CHUNK_Z), (index / CHUNK_X) % CHUNK_Z))
}

// ---------------------------------------------------------------------------
// Metadata values
// ---------------------------------------------------------------------------

/// A typed metadata value. `F64` is serialized as its exact bit pattern, so
/// NaN payloads and negative zero survive a roundtrip.
#[derive(Debug, Clone)]
pub enum MetaValue {
    Bool(bool),
    I64(i64),
    F64(f64),
    String(String),
    Bytes(Vec<u8>),
}

impl PartialEq for MetaValue {
    /// `F64` compares by bit pattern, so NaN payloads are equal to
    /// themselves and `-0.0 != 0.0` — metadata equality is exact, matching
    /// the serialized form.
    fn eq(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Bool(a), Self::Bool(b)) => a == b,
            (Self::I64(a), Self::I64(b)) => a == b,
            (Self::F64(a), Self::F64(b)) => a.to_bits() == b.to_bits(),
            (Self::String(a), Self::String(b)) => a == b,
            (Self::Bytes(a), Self::Bytes(b)) => a == b,
            _ => false,
        }
    }
}
impl Eq for MetaValue {}

/// Chunk-level (or per-cell) metadata map. `BTreeMap` so serialization order
/// is canonical regardless of insertion order.
pub type MetaMap = BTreeMap<String, MetaValue>;

// ---------------------------------------------------------------------------
// World palette (shared u16 palette across chunks)
// ---------------------------------------------------------------------------

/// A world-scoped palette: one `u16` assignment shared by every chunk, for
/// callers that want stable numeric IDs at runtime (networking, meshing).
/// Chunk files still store their own palette of namespaced strings — the
/// world palette is a runtime view, rebuilt by interning chunk palettes.
#[derive(Debug, Clone)]
pub struct WorldPalette {
    ids: Vec<String>,
    by_id: HashMap<String, u16>,
}

impl Default for WorldPalette {
    fn default() -> Self {
        Self::new()
    }
}

impl WorldPalette {
    /// New palette with `argutus:air` interned at index 0.
    pub fn new() -> Self {
        let mut p = Self { ids: Vec::new(), by_id: HashMap::new() };
        p.intern_preserving_exact(AIR_ID).expect("air always fits");
        p
    }

    /// Intern a validated namespaced ID, returning its `u16` index.
    pub fn intern(&mut self, id: &str) -> Result<u16> {
        validate_namespaced_id(id)?;
        self.intern_preserving_exact(id)
    }

    /// Intern without validation, preserving the string exactly. For IDs
    /// coming from disk or a legacy table, where rejecting or rewriting an
    /// unknown mod's ID would destroy data.
    pub fn intern_preserving_exact(&mut self, id: &str) -> Result<u16> {
        if let Some(&i) = self.by_id.get(id) {
            return Ok(i);
        }
        if self.ids.len() >= MAX_PALETTE {
            return Err(ChunkStoreError::PaletteFull);
        }
        let i = self.ids.len() as u16;
        self.ids.push(id.to_string());
        self.by_id.insert(id.to_string(), i);
        Ok(i)
    }

    pub fn index_of(&self, id: &str) -> Option<u16> {
        self.by_id.get(id).copied()
    }

    pub fn id_of(&self, index: u16) -> Option<&str> {
        self.ids.get(index as usize).map(String::as_str)
    }

    pub fn ids(&self) -> &[String] {
        &self.ids
    }

    pub fn len(&self) -> usize {
        self.ids.len()
    }

    pub fn is_empty(&self) -> bool {
        self.ids.is_empty()
    }
}

// ---------------------------------------------------------------------------
// Chunk
// ---------------------------------------------------------------------------

/// Which encoding a payload chose (smaller wins; ties go to raw).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PayloadEncoding {
    Raw,
    Rle,
}

impl PayloadEncoding {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Raw => "raw",
            Self::Rle => "rle",
        }
    }
}

/// Size accounting for one chunk, for comparing against the legacy formats.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChunkStats {
    pub palette_len: usize,
    pub bits: u8,
    pub non_air: usize,
    /// Bytes the bit-packed indices occupy in memory / raw payload.
    pub packed_block_bytes: usize,
    /// Packed light size (always [`LIGHT_BYTES`]).
    pub light_bytes: usize,
    pub block_encoding: PayloadEncoding,
    pub light_encoding: PayloadEncoding,
    /// Full serialized size including header, palette, metadata, checksum.
    pub serialized_bytes: usize,
    /// Legacy `u8` chunk size (16,384) — capped at 256 block types.
    pub legacy_u8_bytes: usize,
    /// Naive `u16`-per-cell size (32,768).
    pub raw_u16_bytes: usize,
}

/// One 16×64×16 chunk: per-chunk `u16` palette of namespaced IDs, bit-packed
/// indices, packed light nibbles, chunk metadata, and per-cell metadata
/// (block-entity style data keyed by cell index).
#[derive(Clone)]
pub struct Chunk {
    cx: i32,
    cz: i32,
    palette: Vec<String>,
    by_id: HashMap<String, u16>,
    bits: u8,
    /// Bit-packed indices, LSB-first continuous stream across words.
    /// Length is `bits * 256` words (16,384 cells × bits / 64).
    words: Vec<u64>,
    /// Packed light nibbles, channel-split (see the light section below).
    light: Vec<u8>,
    metadata: MetaMap,
    cell_metadata: BTreeMap<usize, MetaMap>,
    non_air: usize,
}

impl fmt::Debug for Chunk {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Chunk")
            .field("cx", &self.cx)
            .field("cz", &self.cz)
            .field("palette_len", &self.palette.len())
            .field("bits", &self.bits)
            .field("non_air", &self.non_air)
            .field("metadata_keys", &self.metadata.len())
            .field("cell_metadata_cells", &self.cell_metadata.len())
            .finish()
    }
}

impl PartialEq for Chunk {
    /// Semantic equality: same coords, palette (order included), every cell,
    /// light, and metadata. Raw word padding is not compared.
    fn eq(&self, other: &Self) -> bool {
        self.cx == other.cx
            && self.cz == other.cz
            && self.palette == other.palette
            && self.light == other.light
            && self.metadata == other.metadata
            && self.cell_metadata == other.cell_metadata
            && (0..CELLS).all(|i| self.index_at(i) == other.index_at(i))
    }
}
impl Eq for Chunk {}

impl Chunk {
    /// New all-air chunk at chunk coordinates `(cx, cz)`, sky light 15,
    /// block light 0 everywhere (recompute light after filling terrain).
    pub fn new(cx: i32, cz: i32) -> Self {
        let mut chunk = Self {
            cx,
            cz,
            palette: vec![AIR_ID.to_string()],
            by_id: HashMap::from([(AIR_ID.to_string(), 0)]),
            bits: 0,
            words: Vec::new(),
            light: vec![0; LIGHT_BYTES],
            metadata: MetaMap::new(),
            cell_metadata: BTreeMap::new(),
            non_air: 0,
        };
        chunk.fill_light(15, 0).expect("15/0 are valid light levels");
        chunk
    }

    pub fn cx(&self) -> i32 {
        self.cx
    }

    pub fn cz(&self) -> i32 {
        self.cz
    }

    pub fn palette(&self) -> &[String] {
        &self.palette
    }

    pub fn palette_len(&self) -> usize {
        self.palette.len()
    }

    /// Current bit width of the packed indices.
    pub fn bits(&self) -> u8 {
        self.bits
    }

    pub fn non_air_count(&self) -> usize {
        self.non_air
    }

    pub fn is_empty(&self) -> bool {
        self.non_air == 0
    }

    // -- palette -----------------------------------------------------------

    /// Intern a validated namespaced ID into this chunk's palette.
    /// Growing past a power of two repacks the indices at the wider width;
    /// existing cells are preserved.
    pub fn intern(&mut self, id: &str) -> Result<u16> {
        validate_namespaced_id(id)?;
        self.intern_preserving_exact(id)
    }

    /// Intern without validation, preserving the string byte-for-byte.
    /// This is the unknown-mod path: IDs from disk or legacy tables enter
    /// the palette exactly as written, even if current validation rules
    /// would reject them. Only emptiness is refused (it cannot roundtrip
    /// distinctly from corruption).
    pub fn intern_preserving_exact(&mut self, id: &str) -> Result<u16> {
        if id.is_empty() {
            return Err(ChunkStoreError::InvalidId(id.to_string()));
        }
        if let Some(&i) = self.by_id.get(id) {
            return Ok(i);
        }
        if self.palette.len() >= MAX_PALETTE {
            return Err(ChunkStoreError::PaletteFull);
        }
        let i = self.palette.len() as u16;
        self.palette.push(id.to_string());
        self.by_id.insert(id.to_string(), i);
        let needed = bits_for_palette_len(self.palette.len());
        if needed > self.bits {
            self.repack(needed);
        }
        Ok(i)
    }

    pub fn palette_index_of(&self, id: &str) -> Option<u16> {
        self.by_id.get(id).copied()
    }

    pub fn id_of_index(&self, index: u16) -> Option<&str> {
        self.palette.get(index as usize).map(String::as_str)
    }

    /// Drop palette entries no cell references (air is always kept),
    /// preserving the relative order of the survivors, and repack at the
    /// narrower width if one now suffices. Explicit only — saving never
    /// compacts, so unknown IDs survive load/save cycles untouched.
    pub fn compact_palette(&mut self) {
        let mut used = vec![false; self.palette.len()];
        used[0] = true;
        for cell in 0..CELLS {
            used[self.index_at(cell) as usize] = true;
        }
        if used.iter().all(|&u| u) {
            return;
        }
        let mut remap = vec![0u16; self.palette.len()];
        let mut palette = Vec::new();
        for (old, id) in self.palette.iter().enumerate() {
            if used[old] {
                remap[old] = palette.len() as u16;
                palette.push(id.clone());
            }
        }
        let indices: Vec<u16> =
            (0..CELLS).map(|c| remap[self.index_at(c) as usize]).collect();
        self.by_id =
            palette.iter().enumerate().map(|(i, id)| (id.clone(), i as u16)).collect();
        self.palette = palette;
        self.bits = bits_for_palette_len(self.palette.len());
        self.words = vec![0; self.bits as usize * 256];
        for (cell, &idx) in indices.iter().enumerate() {
            self.set_index_raw(cell, idx);
        }
    }

    // -- cells -------------------------------------------------------------

    fn index_at(&self, cell: usize) -> u16 {
        if self.bits == 0 {
            return 0;
        }
        let bits = self.bits as usize;
        let bitpos = cell * bits;
        let (word, shift) = (bitpos / 64, bitpos % 64);
        let mask = (1u64 << bits) - 1;
        let mut v = (self.words[word] >> shift) & mask;
        if shift + bits > 64 {
            v |= (self.words[word + 1] << (64 - shift)) & mask;
        }
        v as u16
    }

    fn set_index_raw(&mut self, cell: usize, index: u16) {
        if self.bits == 0 {
            debug_assert_eq!(index, 0);
            return;
        }
        let bits = self.bits as usize;
        let bitpos = cell * bits;
        let (word, shift) = (bitpos / 64, bitpos % 64);
        let mask = ((1u64 << bits) - 1) << shift;
        self.words[word] = (self.words[word] & !mask) | ((index as u64) << shift & mask);
        if shift + bits > 64 {
            let hi_bits = shift + bits - 64;
            let hi_mask = (1u64 << hi_bits) - 1;
            self.words[word + 1] =
                (self.words[word + 1] & !hi_mask) | ((index as u64 >> (bits - hi_bits)) & hi_mask);
        }
    }

    fn repack(&mut self, new_bits: u8) {
        let indices: Vec<u16> = (0..CELLS).map(|c| self.index_at(c)).collect();
        self.bits = new_bits;
        self.words = vec![0; new_bits as usize * 256];
        for (cell, &idx) in indices.iter().enumerate() {
            self.set_index_raw(cell, idx);
        }
    }

    fn checked_cell(&self, x: usize, y: usize, z: usize) -> Result<usize> {
        cell_index(x, y, z).ok_or(ChunkStoreError::OutOfBounds {
            x: x as i32,
            y: y as i32,
            z: z as i32,
        })
    }

    /// Palette index at a cell.
    pub fn get_index(&self, x: usize, y: usize, z: usize) -> Result<u16> {
        Ok(self.index_at(self.checked_cell(x, y, z)?))
    }

    /// Set a cell by palette index. Returns the previous index.
    pub fn set_index(&mut self, x: usize, y: usize, z: usize, index: u16) -> Result<u16> {
        let cell = self.checked_cell(x, y, z)?;
        self.set_index_at_cell(cell, index)
    }

    fn set_index_at_cell(&mut self, cell: usize, index: u16) -> Result<u16> {
        if index as usize >= self.palette.len() {
            return Err(ChunkStoreError::UnknownPaletteIndex(index));
        }
        let old = self.index_at(cell);
        if old == 0 && index != 0 {
            self.non_air += 1;
        } else if old != 0 && index == 0 {
            self.non_air -= 1;
        }
        self.set_index_raw(cell, index);
        Ok(old)
    }

    /// Namespaced ID at a cell.
    pub fn get_id(&self, x: usize, y: usize, z: usize) -> Result<&str> {
        let idx = self.get_index(x, y, z)?;
        Ok(&self.palette[idx as usize])
    }

    /// Set a cell by namespaced ID (validated, interned on first use).
    /// Returns the previous ID.
    pub fn set_id(&mut self, x: usize, y: usize, z: usize, id: &str) -> Result<String> {
        let cell = self.checked_cell(x, y, z)?;
        let index = self.intern(id)?;
        let old = self.set_index_at_cell(cell, index)?;
        Ok(self.palette[old as usize].clone())
    }

    /// Set a cell by ID preserved exactly, without validation — the
    /// migration / unknown-mod path. Returns the previous ID.
    pub fn set_id_preserving_exact(
        &mut self,
        x: usize,
        y: usize,
        z: usize,
        id: &str,
    ) -> Result<String> {
        let cell = self.checked_cell(x, y, z)?;
        let index = self.intern_preserving_exact(id)?;
        let old = self.set_index_at_cell(cell, index)?;
        Ok(self.palette[old as usize].clone())
    }

    /// Fill every cell with one ID.
    pub fn fill(&mut self, id: &str) -> Result<()> {
        let index = self.intern(id)?;
        for cell in 0..CELLS {
            self.set_index_raw(cell, index);
        }
        self.non_air = if index == 0 { 0 } else { CELLS };
        Ok(())
    }

    /// All 16,384 palette indices in cell order.
    pub fn indices_vec(&self) -> Vec<u16> {
        (0..CELLS).map(|c| self.index_at(c)).collect()
    }

    // -- light -------------------------------------------------------------
    // Packed layout: one byte per cell, low nibble = sky, high nibble =
    // block. Uniform light (the common case) RLE-compresses to a few bytes
    // in the file; in memory it stays directly indexable.

    fn light_nibble(&self, cell: usize, block: bool) -> u8 {
        let byte = self.light[cell];
        if block { byte >> 4 } else { byte & 0x0F }
    }

    fn set_light_nibble(&mut self, cell: usize, block: bool, level: u8) {
        let slot = &mut self.light[cell];
        if block {
            *slot = (*slot & 0x0F) | (level << 4);
        } else {
            *slot = (*slot & 0xF0) | level;
        }
    }

    /// `(sky, block)` light at a cell, each 0–15.
    pub fn get_light(&self, x: usize, y: usize, z: usize) -> Result<(u8, u8)> {
        let cell = self.checked_cell(x, y, z)?;
        Ok((self.light_nibble(cell, false), self.light_nibble(cell, true)))
    }

    pub fn set_light(&mut self, x: usize, y: usize, z: usize, sky: u8, block: u8) -> Result<()> {
        if sky > 15 {
            return Err(ChunkStoreError::InvalidLight(sky));
        }
        if block > 15 {
            return Err(ChunkStoreError::InvalidLight(block));
        }
        let cell = self.checked_cell(x, y, z)?;
        self.set_light_nibble(cell, false, sky);
        self.set_light_nibble(cell, true, block);
        Ok(())
    }

    pub fn fill_light(&mut self, sky: u8, block: u8) -> Result<()> {
        if sky > 15 {
            return Err(ChunkStoreError::InvalidLight(sky));
        }
        if block > 15 {
            return Err(ChunkStoreError::InvalidLight(block));
        }
        self.light.fill(sky | (block << 4));
        Ok(())
    }

    /// The raw packed light bytes ([`LIGHT_BYTES`] long).
    pub fn packed_light(&self) -> &[u8] {
        &self.light
    }

    /// Replace packed light wholesale (length must be [`LIGHT_BYTES`]).
    pub fn set_packed_light(&mut self, light: &[u8]) -> Result<()> {
        if light.len() != LIGHT_BYTES {
            return Err(ChunkStoreError::WrongLength {
                expected: LIGHT_BYTES,
                actual: light.len(),
            });
        }
        self.light.copy_from_slice(light);
        Ok(())
    }

    // -- metadata ----------------------------------------------------------

    pub fn metadata(&self) -> &MetaMap {
        &self.metadata
    }

    pub fn set_metadata(&mut self, key: impl Into<String>, value: MetaValue) {
        self.metadata.insert(key.into(), value);
    }

    pub fn remove_metadata(&mut self, key: &str) -> Option<MetaValue> {
        self.metadata.remove(key)
    }

    pub fn cell_metadata(&self, x: usize, y: usize, z: usize) -> Result<Option<&MetaMap>> {
        let cell = self.checked_cell(x, y, z)?;
        Ok(self.cell_metadata.get(&cell))
    }

    pub fn set_cell_metadata(
        &mut self,
        x: usize,
        y: usize,
        z: usize,
        key: impl Into<String>,
        value: MetaValue,
    ) -> Result<()> {
        let cell = self.checked_cell(x, y, z)?;
        self.cell_metadata.entry(cell).or_default().insert(key.into(), value);
        Ok(())
    }

    pub fn remove_cell_metadata(
        &mut self,
        x: usize,
        y: usize,
        z: usize,
        key: &str,
    ) -> Result<Option<MetaValue>> {
        let cell = self.checked_cell(x, y, z)?;
        let removed = self.cell_metadata.get_mut(&cell).and_then(|m| m.remove(key));
        if self.cell_metadata.get(&cell).is_some_and(|m| m.is_empty()) {
            self.cell_metadata.remove(&cell);
        }
        Ok(removed)
    }

    /// All per-cell metadata, keyed by cell index.
    pub fn all_cell_metadata(&self) -> &BTreeMap<usize, MetaMap> {
        &self.cell_metadata
    }

    // -- world palette conversion ------------------------------------------

    /// This chunk's cells as indices into `world`. Fails listing every ID
    /// the world palette does not know — unknown IDs are reported, never
    /// dropped to air. Use [`Chunk::intern_into_world`] to adopt them.
    pub fn remap_to_world(&self, world: &WorldPalette) -> Result<Vec<u16>> {
        let mut remap = Vec::with_capacity(self.palette.len());
        let mut unknown = Vec::new();
        for id in &self.palette {
            match world.index_of(id) {
                Some(i) => remap.push(i),
                None => {
                    unknown.push(id.clone());
                    remap.push(0);
                }
            }
        }
        if !unknown.is_empty() {
            return Err(ChunkStoreError::UnknownIds(unknown));
        }
        Ok((0..CELLS).map(|c| remap[self.index_at(c) as usize]).collect())
    }

    /// Intern every ID in this chunk's palette into `world` (preserving
    /// unknown IDs exactly) and return the cells as world indices.
    pub fn intern_into_world(&self, world: &mut WorldPalette) -> Result<Vec<u16>> {
        let mut remap = Vec::with_capacity(self.palette.len());
        for id in &self.palette {
            remap.push(world.intern_preserving_exact(id)?);
        }
        Ok((0..CELLS).map(|c| remap[self.index_at(c) as usize]).collect())
    }

    /// Build a chunk from world-palette indices. The local palette is built
    /// in first-seen order with air forced to index 0. `light` is packed
    /// light bytes, or `None` for the default (sky 15, block 0).
    pub fn from_world_indices(
        cx: i32,
        cz: i32,
        world: &WorldPalette,
        indices: &[u16],
        light: Option<&[u8]>,
    ) -> Result<Self> {
        if indices.len() != CELLS {
            return Err(ChunkStoreError::WrongLength {
                expected: CELLS,
                actual: indices.len(),
            });
        }
        let mut chunk = Self::new(cx, cz);
        // Intern in first-seen order first so repacking happens once per
        // width step, then write cells.
        let mut remap: HashMap<u16, u16> = HashMap::new();
        for &wi in indices {
            if !remap.contains_key(&wi) {
                let id = world
                    .id_of(wi)
                    .ok_or(ChunkStoreError::UnknownPaletteIndex(wi))?;
                let local = chunk.intern_preserving_exact(id)?;
                remap.insert(wi, local);
            }
        }
        for (cell, &wi) in indices.iter().enumerate() {
            chunk.set_index_at_cell(cell, remap[&wi])?;
        }
        if let Some(light) = light {
            chunk.set_packed_light(light)?;
        }
        Ok(chunk)
    }

    // -- stats -------------------------------------------------------------

    pub fn stats(&self) -> ChunkStats {
        let (block_encoding, _) = encode_block_payload(self);
        let (light_encoding, _) = encode_byte_payload(&self.light);
        ChunkStats {
            palette_len: self.palette.len(),
            bits: self.bits,
            non_air: self.non_air,
            packed_block_bytes: self.bits as usize * (CELLS / 8),
            light_bytes: LIGHT_BYTES,
            block_encoding,
            light_encoding,
            serialized_bytes: self.serialize().len(),
            legacy_u8_bytes: CELLS,
            raw_u16_bytes: CELLS * 2,
        }
    }

    // -- serialization -----------------------------------------------------

    /// Serialize to the v1 binary format (see module docs).
    pub fn serialize(&self) -> Vec<u8> {
        let mut out = Vec::new();
        out.extend_from_slice(FORMAT_MAGIC);
        out.extend_from_slice(&FORMAT_VERSION.to_le_bytes());
        out.push(0); // flags
        write_varint(&mut out, zigzag(self.cx as i64));
        write_varint(&mut out, zigzag(self.cz as i64));

        write_varint(&mut out, self.palette.len() as u64);
        for id in &self.palette {
            write_varint(&mut out, id.len() as u64);
            out.extend_from_slice(id.as_bytes());
        }
        out.push(self.bits);

        let (enc, payload) = encode_block_payload(self);
        out.push(enc.tag());
        out.extend_from_slice(&payload);

        let (enc, payload) = encode_byte_payload(&self.light);
        out.push(enc.tag());
        out.extend_from_slice(&payload);

        write_meta_map(&mut out, &self.metadata);
        write_varint(&mut out, self.cell_metadata.len() as u64);
        for (cell, map) in &self.cell_metadata {
            write_varint(&mut out, *cell as u64);
            write_meta_map(&mut out, map);
        }

        let crc = crc32(&out);
        out.extend_from_slice(&crc.to_le_bytes());
        out
    }

    /// Parse a v1 chunk. Magic, version, and CRC-32 are verified before any
    /// field is trusted; unknown IDs in the palette are preserved exactly.
    pub fn deserialize(bytes: &[u8]) -> Result<Self> {
        if bytes.len() > MAX_INPUT_BYTES {
            return corrupt(format!("input {} bytes exceeds sanity cap", bytes.len()));
        }
        if bytes.len() < FORMAT_MAGIC.len() + 2 + 1 + 4 {
            return Err(ChunkStoreError::Truncated);
        }
        if &bytes[..FORMAT_MAGIC.len()] != FORMAT_MAGIC {
            return Err(ChunkStoreError::BadMagic);
        }
        let version = u16::from_le_bytes([bytes[6], bytes[7]]);
        if version != FORMAT_VERSION {
            return Err(ChunkStoreError::UnsupportedVersion(version));
        }
        let (body, crc_bytes) = bytes.split_at(bytes.len() - 4);
        let stored = u32::from_le_bytes(crc_bytes.try_into().expect("4 bytes"));
        let computed = crc32(body);
        if stored != computed {
            return Err(ChunkStoreError::ChecksumMismatch {
                expected: stored,
                actual: computed,
            });
        }

        let mut r = Reader { buf: &body[8..], pos: 0 };
        let flags = r.byte()?;
        if flags != 0 {
            return corrupt(format!("unknown flags {flags:#04x}"));
        }
        let cx = unzigzag(r.varint()?);
        let cz = unzigzag(r.varint()?);
        let (cx, cz) = (
            i32::try_from(cx).map_err(|_| ChunkStoreError::Corrupt("cx out of range".into()))?,
            i32::try_from(cz).map_err(|_| ChunkStoreError::Corrupt("cz out of range".into()))?,
        );

        let palette_len = r.varint()?;
        if palette_len == 0 || palette_len > MAX_PALETTE as u64 {
            return corrupt(format!("palette count {palette_len} out of range"));
        }
        let mut palette: Vec<String> = Vec::with_capacity(palette_len as usize);
        let mut by_id: HashMap<String, u16> = HashMap::with_capacity(palette_len as usize);
        for i in 0..palette_len {
            let id = r.string(MAX_ID_BYTES)?;
            if id.is_empty() {
                return corrupt("empty palette id");
            }
            if by_id.insert(id.clone(), i as u16).is_some() {
                return corrupt(format!("duplicate palette id '{id}'"));
            }
            palette.push(id);
        }
        if palette[0] != AIR_ID {
            return corrupt(format!("palette[0] is '{}', want {AIR_ID}", palette[0]));
        }

        let bits = r.byte()?;
        let want_bits = bits_for_palette_len(palette.len());
        if bits != want_bits {
            return corrupt(format!(
                "bits {bits} does not match palette size {} (want {want_bits})",
                palette.len()
            ));
        }

        // Blocks.
        let mut chunk = Self {
            cx,
            cz,
            palette,
            by_id,
            bits,
            words: vec![0; bits as usize * 256],
            light: vec![0; LIGHT_BYTES],
            metadata: MetaMap::new(),
            cell_metadata: BTreeMap::new(),
            non_air: 0,
        };
        match r.byte()? {
            0 => {
                let len = r.varint()?;
                let want = bits as u64 * (CELLS as u64 / 8);
                if len != want {
                    return corrupt(format!("raw block payload {len} bytes, want {want}"));
                }
                let raw = r.bytes(len as usize)?;
                for (i, word) in chunk.words.iter_mut().enumerate() {
                    *word = u64::from_le_bytes(
                        raw[i * 8..i * 8 + 8].try_into().expect("8 bytes"),
                    );
                }
                for cell in 0..CELLS {
                    let idx = chunk.index_at(cell);
                    if idx as usize >= chunk.palette.len() {
                        return corrupt(format!(
                            "cell {cell} index {idx} outside palette of {}",
                            chunk.palette.len()
                        ));
                    }
                    if idx != 0 {
                        chunk.non_air += 1;
                    }
                }
            }
            1 => {
                let mut cell = 0usize;
                while cell < CELLS {
                    let run = r.varint()? + 1;
                    let idx = r.varint()?;
                    if idx >= chunk.palette.len() as u64 {
                        return corrupt(format!(
                            "rle index {idx} outside palette of {}",
                            chunk.palette.len()
                        ));
                    }
                    if run > (CELLS - cell) as u64 {
                        return corrupt("rle block runs overrun chunk");
                    }
                    if idx != 0 {
                        for _ in 0..run {
                            chunk.set_index_raw(cell, idx as u16);
                            cell += 1;
                        }
                        chunk.non_air += run as usize;
                    } else {
                        cell += run as usize; // words start zeroed = air
                    }
                }
            }
            tag => return corrupt(format!("unknown block payload tag {tag}")),
        }

        // Light.
        chunk.light = decode_byte_payload(&mut r, LIGHT_BYTES)?;

        chunk.metadata = read_meta_map(&mut r)?;
        let cell_meta_count = r.varint()?;
        if cell_meta_count > CELLS as u64 {
            return corrupt(format!("cell metadata count {cell_meta_count} out of range"));
        }
        let mut prev: Option<usize> = None;
        for _ in 0..cell_meta_count {
            let cell = r.varint()?;
            if cell >= CELLS as u64 {
                return corrupt(format!("cell metadata index {cell} out of range"));
            }
            let cell = cell as usize;
            if prev.is_some_and(|p| cell <= p) {
                return corrupt("cell metadata indices not strictly increasing");
            }
            prev = Some(cell);
            let map = read_meta_map(&mut r)?;
            if map.is_empty() {
                return corrupt("empty cell metadata map");
            }
            chunk.cell_metadata.insert(cell, map);
        }

        if r.pos != r.buf.len() {
            return Err(ChunkStoreError::TrailingBytes(r.buf.len() - r.pos));
        }
        Ok(chunk)
    }
}

impl PayloadEncoding {
    fn tag(self) -> u8 {
        match self {
            Self::Raw => 0,
            Self::Rle => 1,
        }
    }
}

// ---------------------------------------------------------------------------
// Payload codecs (RLE + varint, raw fallback)
// ---------------------------------------------------------------------------

/// Encode block indices: raw bit-packed words vs RLE runs, smaller wins.
/// Returns the encoding and the payload *after* the tag byte.
fn encode_block_payload(chunk: &Chunk) -> (PayloadEncoding, Vec<u8>) {
    let mut raw = Vec::with_capacity(4 + chunk.words.len() * 8);
    write_varint(&mut raw, (chunk.words.len() * 8) as u64);
    for word in &chunk.words {
        raw.extend_from_slice(&word.to_le_bytes());
    }

    let mut rle = Vec::new();
    let mut cell = 0;
    while cell < CELLS {
        let idx = chunk.index_at(cell);
        let mut run = 1usize;
        while cell + run < CELLS && chunk.index_at(cell + run) == idx {
            run += 1;
        }
        write_varint(&mut rle, (run - 1) as u64);
        write_varint(&mut rle, idx as u64);
        cell += run;
    }

    if rle.len() < raw.len() {
        (PayloadEncoding::Rle, rle)
    } else {
        (PayloadEncoding::Raw, raw)
    }
}

/// Encode a byte payload (light): raw vs RLE, smaller wins.
fn encode_byte_payload(data: &[u8]) -> (PayloadEncoding, Vec<u8>) {
    let mut raw = Vec::with_capacity(4 + data.len());
    write_varint(&mut raw, data.len() as u64);
    raw.extend_from_slice(data);

    let mut rle = Vec::new();
    let mut i = 0;
    while i < data.len() {
        let byte = data[i];
        let mut run = 1usize;
        while i + run < data.len() && data[i + run] == byte {
            run += 1;
        }
        write_varint(&mut rle, (run - 1) as u64);
        rle.push(byte);
        i += run;
    }

    if rle.len() < raw.len() {
        (PayloadEncoding::Rle, rle)
    } else {
        (PayloadEncoding::Raw, raw)
    }
}

fn decode_byte_payload(r: &mut Reader<'_>, want_len: usize) -> Result<Vec<u8>> {
    match r.byte()? {
        0 => {
            let len = r.varint()?;
            if len != want_len as u64 {
                return corrupt(format!("raw byte payload {len} bytes, want {want_len}"));
            }
            Ok(r.bytes(want_len)?.to_vec())
        }
        1 => {
            let mut out = Vec::with_capacity(want_len);
            while out.len() < want_len {
                let run = r.varint()? + 1;
                let byte = r.byte()?;
                if run > (want_len - out.len()) as u64 {
                    return corrupt("rle byte runs overrun payload");
                }
                out.resize(out.len() + run as usize, byte);
            }
            Ok(out)
        }
        tag => corrupt(format!("unknown byte payload tag {tag}")),
    }
}

// ---------------------------------------------------------------------------
// Varint / zigzag / CRC-32 primitives
// ---------------------------------------------------------------------------

fn write_varint(out: &mut Vec<u8>, mut v: u64) {
    loop {
        let byte = (v & 0x7F) as u8;
        v >>= 7;
        if v == 0 {
            out.push(byte);
            return;
        }
        out.push(byte | 0x80);
    }
}

fn zigzag(v: i64) -> u64 {
    ((v << 1) ^ (v >> 63)) as u64
}

fn unzigzag(v: u64) -> i64 {
    ((v >> 1) as i64) ^ -((v & 1) as i64)
}

struct Reader<'a> {
    buf: &'a [u8],
    pos: usize,
}

impl Reader<'_> {
    fn byte(&mut self) -> Result<u8> {
        let b = *self.buf.get(self.pos).ok_or(ChunkStoreError::Truncated)?;
        self.pos += 1;
        Ok(b)
    }

    fn bytes(&mut self, n: usize) -> Result<&[u8]> {
        let end = self.pos.checked_add(n).ok_or(ChunkStoreError::Truncated)?;
        let slice = self.buf.get(self.pos..end).ok_or(ChunkStoreError::Truncated)?;
        self.pos = end;
        Ok(slice)
    }

    /// Canonical LEB128: overlong encodings and >64-bit values are corrupt.
    fn varint(&mut self) -> Result<u64> {
        let start = self.pos;
        let mut value: u64 = 0;
        let mut shift = 0u32;
        loop {
            let byte = self.byte()?;
            if shift == 63 && byte > 1 {
                return corrupt("varint overflows u64");
            }
            value |= ((byte & 0x7F) as u64) << shift;
            if byte & 0x80 == 0 {
                break;
            }
            shift += 7;
            if shift >= 70 {
                return corrupt("varint too long");
            }
        }
        // Canonical check: re-encoding must use the same byte count.
        let mut minimal = 1usize;
        let mut v = value;
        while v >= 0x80 {
            v >>= 7;
            minimal += 1;
        }
        if self.pos - start != minimal {
            return corrupt("non-canonical (overlong) varint");
        }
        Ok(value)
    }

    fn string(&mut self, max_len: usize) -> Result<String> {
        let len = self.varint()?;
        if len > max_len as u64 {
            return corrupt(format!("string of {len} bytes exceeds cap {max_len}"));
        }
        let raw = self.bytes(len as usize)?;
        std::str::from_utf8(raw)
            .map(str::to_string)
            .map_err(|_| ChunkStoreError::Corrupt("invalid UTF-8 string".into()))
    }
}

const CRC_TABLE: [u32; 256] = {
    let mut table = [0u32; 256];
    let mut i = 0;
    while i < 256 {
        let mut c = i as u32;
        let mut k = 0;
        while k < 8 {
            c = if c & 1 != 0 { 0xEDB8_8320 ^ (c >> 1) } else { c >> 1 };
            k += 1;
        }
        table[i] = c;
        i += 1;
    }
    table
};

/// CRC-32 (IEEE 802.3, reflected) — the format's corruption check.
pub fn crc32(bytes: &[u8]) -> u32 {
    let mut crc = !0u32;
    for &b in bytes {
        crc = CRC_TABLE[((crc ^ b as u32) & 0xFF) as usize] ^ (crc >> 8);
    }
    !crc
}

// ---------------------------------------------------------------------------
// Metadata codec
// ---------------------------------------------------------------------------

fn write_meta_map(out: &mut Vec<u8>, map: &MetaMap) {
    write_varint(out, map.len() as u64);
    for (key, value) in map {
        write_varint(out, key.len() as u64);
        out.extend_from_slice(key.as_bytes());
        match value {
            MetaValue::Bool(b) => {
                out.push(0);
                out.push(*b as u8);
            }
            MetaValue::I64(v) => {
                out.push(1);
                write_varint(out, zigzag(*v));
            }
            MetaValue::F64(v) => {
                out.push(2);
                out.extend_from_slice(&v.to_bits().to_le_bytes());
            }
            MetaValue::String(s) => {
                out.push(3);
                write_varint(out, s.len() as u64);
                out.extend_from_slice(s.as_bytes());
            }
            MetaValue::Bytes(b) => {
                out.push(4);
                write_varint(out, b.len() as u64);
                out.extend_from_slice(b);
            }
        }
    }
}

fn read_meta_map(r: &mut Reader<'_>) -> Result<MetaMap> {
    let count = r.varint()?;
    if count > MAX_META_ENTRIES as u64 {
        return corrupt(format!("metadata count {count} out of range"));
    }
    let mut map = MetaMap::new();
    let mut prev_key: Option<String> = None;
    for _ in 0..count {
        let key = r.string(MAX_META_KEY_BYTES)?;
        if key.is_empty() {
            return corrupt("empty metadata key");
        }
        if prev_key.as_deref().is_some_and(|p| key.as_str() <= p) {
            return corrupt("metadata keys not strictly increasing");
        }
        prev_key = Some(key.clone());
        let value = match r.byte()? {
            0 => match r.byte()? {
                0 => MetaValue::Bool(false),
                1 => MetaValue::Bool(true),
                b => return corrupt(format!("invalid bool byte {b}")),
            },
            1 => MetaValue::I64(unzigzag(r.varint()?)),
            2 => {
                let raw = r.bytes(8)?;
                MetaValue::F64(f64::from_bits(u64::from_le_bytes(
                    raw.try_into().expect("8 bytes"),
                )))
            }
            3 => MetaValue::String(r.string(MAX_INPUT_BYTES)?),
            4 => {
                let len = r.varint()?;
                if len > MAX_INPUT_BYTES as u64 {
                    return corrupt("metadata bytes exceed sanity cap");
                }
                MetaValue::Bytes(r.bytes(len as usize)?.to_vec())
            }
            tag => return corrupt(format!("unknown metadata value tag {tag}")),
        };
        map.insert(key, value);
    }
    Ok(map)
}

// ---------------------------------------------------------------------------
// Load timing helpers
// ---------------------------------------------------------------------------

/// Deserialize and report how long it took.
pub fn deserialize_timed(bytes: &[u8]) -> Result<(Chunk, Duration)> {
    let start = Instant::now();
    let chunk = Chunk::deserialize(bytes)?;
    Ok((chunk, start.elapsed()))
}

/// Result of [`benchmark_load`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LoadBenchmark {
    pub iterations: usize,
    pub input_bytes: usize,
    pub total: Duration,
    pub per_load: Duration,
}

/// Deserialize `bytes` `iterations` times and time it. For "how fast do
/// chunks load" questions with a real number instead of a guess.
pub fn benchmark_load(bytes: &[u8], iterations: usize) -> Result<LoadBenchmark> {
    let iterations = iterations.max(1);
    // Fail fast on corrupt input before timing anything.
    std::hint::black_box(Chunk::deserialize(bytes)?.non_air_count());
    let start = Instant::now();
    for _ in 0..iterations {
        let chunk = Chunk::deserialize(bytes)?;
        std::hint::black_box(chunk.non_air_count());
        std::hint::black_box(chunk.palette_len());
    }
    let total = start.elapsed();
    Ok(LoadBenchmark {
        iterations,
        input_bytes: bytes.len(),
        total,
        per_load: total / iterations as u32,
    })
}

// ---------------------------------------------------------------------------
// Legacy migration
// ---------------------------------------------------------------------------

/// Outcome of a legacy migration: the migrated chunk plus an honest account
/// of what was applied, skipped, and preserved-as-unknown.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MigrationReport {
    pub chunk: Chunk,
    /// Edits/cells written into the chunk.
    pub applied: usize,
    /// Legacy edits whose coordinates fall outside this chunk (a whole-world
    /// edit file migrated chunk by chunk). Not an error.
    pub skipped_outside: usize,
    /// Legacy `u8` block values with no entry in the ID table. They were
    /// preserved as `legacy:unknown_<n>` IDs, not dropped to air.
    pub unknown_block_ids: Vec<u8>,
}

fn table_map<'a>(id_table: &[(u8, &'a str)]) -> HashMap<u8, &'a str> {
    // Later entries win on duplicate keys.
    id_table.iter().copied().collect()
}

/// Migrate a legacy `u8` chunk (16,384 bytes, `(y*16+z)*16+x` order — the
/// `world.rs` layout) into a palette chunk. `id_table` maps legacy block
/// numbers to namespaced IDs (e.g. `&[(0, "argutus:air"), (3,
/// "argutus:stone")]`); unmapped values are preserved as
/// `legacy:unknown_<n>`. Table IDs are preserved exactly, not re-validated.
/// Light defaults to sky 15 / block 0 — recompute after migration.
pub fn migrate_u8_chunk(
    cx: i32,
    cz: i32,
    data: &[u8],
    id_table: &[(u8, &str)],
) -> Result<MigrationReport> {
    if data.len() != CELLS {
        return Err(ChunkStoreError::WrongLength { expected: CELLS, actual: data.len() });
    }
    let table = table_map(id_table);
    let mut chunk = Chunk::new(cx, cz);
    // Intern every distinct value up front (first-seen order), then write.
    let mut remap: HashMap<u8, u16> = HashMap::new();
    let mut unknown = BTreeSet::new();
    for &block in data {
        if !remap.contains_key(&block) {
            let id = match table.get(&block) {
                Some(id) => (*id).to_string(),
                None => {
                    unknown.insert(block);
                    unknown_legacy_id(block)
                }
            };
            let idx = chunk.intern_preserving_exact(&id)?;
            remap.insert(block, idx);
        }
    }
    for (cell, &block) in data.iter().enumerate() {
        chunk.set_index_at_cell(cell, remap[&block])?;
    }
    Ok(MigrationReport {
        chunk,
        applied: CELLS,
        skipped_outside: 0,
        unknown_block_ids: unknown.into_iter().collect(),
    })
}

/// Migrate legacy edit lines (`"x y z block"` world coordinates, `#` header
/// comments — the `world.rs` save format) onto a chunk. Edits inside chunk
/// `(cx, cz)` are applied; edits elsewhere are counted in
/// `skipped_outside` so a whole-world save can be migrated one chunk at a
/// time. `base` supplies the generated terrain to apply edits onto (its
/// coordinates must match); `None` starts from air. Malformed lines are a
/// loud error with the line number, matching `parse_edits` strictness.
/// Unmapped block values are preserved as `legacy:unknown_<n>`.
pub fn migrate_legacy_edits(
    text: &str,
    cx: i32,
    cz: i32,
    id_table: &[(u8, &str)],
    base: Option<Chunk>,
) -> Result<MigrationReport> {
    let mut chunk = match base {
        Some(base) => {
            if (base.cx(), base.cz()) != (cx, cz) {
                return Err(ChunkStoreError::CoordMismatch {
                    expected: (cx, cz),
                    actual: (base.cx(), base.cz()),
                });
            }
            base
        }
        None => Chunk::new(cx, cz),
    };
    let table = table_map(id_table);
    let (mut applied, mut skipped_outside) = (0usize, 0usize);
    let mut unknown = BTreeSet::new();

    for (line_no, raw_line) in text.lines().enumerate() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let err = |message: String| ChunkStoreError::LegacyLine {
            line: line_no + 1,
            message,
        };
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() != 4 {
            return Err(err("want 'x y z block'".to_string()));
        }
        let parse_i64 = |s: &str| {
            s.parse::<i64>().map_err(|_| err(format!("bad number '{s}'")))
        };
        let (wx, wy, wz) = (parse_i64(parts[0])?, parse_i64(parts[1])?, parse_i64(parts[2])?);
        let block: u32 = parts[3]
            .parse()
            .map_err(|_| err(format!("bad block '{}'", parts[3])))?;
        let block = u8::try_from(block).map_err(|_| err(format!("block {block} above 255")))?;

        let (lx, lz) = (wx - cx as i64 * CHUNK_X as i64, wz - cz as i64 * CHUNK_Z as i64);
        if !(0..CHUNK_X as i64).contains(&lx)
            || !(0..CHUNK_Y as i64).contains(&wy)
            || !(0..CHUNK_Z as i64).contains(&lz)
        {
            skipped_outside += 1;
            continue;
        }
        let id = match table.get(&block) {
            Some(id) => (*id).to_string(),
            None => {
                unknown.insert(block);
                unknown_legacy_id(block)
            }
        };
        chunk.set_id_preserving_exact(lx as usize, wy as usize, lz as usize, &id)?;
        applied += 1;
    }

    Ok(MigrationReport {
        chunk,
        applied,
        skipped_outside,
        unknown_block_ids: unknown.into_iter().collect(),
    })
}

impl Chunk {
    /// Export back to a legacy `u8` chunk via a reverse ID table. Fails
    /// listing every *used* ID with no legacy number — blocks are never
    /// silently turned into air to fit the old format.
    pub fn to_legacy_u8(&self, id_table: &[(u8, &str)]) -> Result<Vec<u8>> {
        let reverse: HashMap<&str, u8> =
            id_table.iter().map(|&(n, id)| (id, n)).collect();
        let mut remap: Vec<Option<u8>> = vec![None; self.palette.len()];
        let mut unknown = Vec::new();
        let mut used = vec![false; self.palette.len()];
        for cell in 0..CELLS {
            used[self.index_at(cell) as usize] = true;
        }
        for (i, id) in self.palette.iter().enumerate() {
            if !used[i] {
                continue;
            }
            match reverse.get(id.as_str()) {
                Some(&n) => remap[i] = Some(n),
                None => unknown.push(id.clone()),
            }
        }
        if !unknown.is_empty() {
            return Err(ChunkStoreError::UnknownIds(unknown));
        }
        Ok((0..CELLS)
            .map(|c| remap[self.index_at(c) as usize].expect("used ids checked above"))
            .collect())
    }
}


// ---------------------------------------------------------------------------
// Legacy block IDs + edits-chunk save wiring (§4.4)
// ---------------------------------------------------------------------------

/// Namespaced ID for a legacy `u8` block number (main.gd block table).
/// Families fold programmatically (crops, variants, dyed, stone
/// family); numbers with no block meaning are preserved as
/// `legacy:unknown_<n>`, never dropped.
pub fn legacy_block_id(block: u8) -> String {
    const NAMED: &[(u8, &str)] = &[
        (0, "air"), (1, "grass"), (2, "dirt"), (3, "stone"),
        (4, "pine_log"), (5, "pine_leaves"), (6, "sand"), (7, "planks"),
        (8, "ember_block"), (9, "cobblestone"), (10, "workbench"),
        (11, "furnace"), (12, "snowy_earth"), (13, "mud"),
        (14, "ashen_clay"), (15, "gravel"), (16, "darkwood_log"),
        (17, "darkwood_leaves"), (18, "thornbush"),
        (19, "cinder_coal_ore"), (20, "verdigris_copper_ore"),
        (21, "graveiron_ore"), (22, "sunblood_gold_ore"),
        (23, "starglass_ore"), (24, "bedrock"), (25, "froststone"),
        (26, "ashstone"), (27, "mossstone"), (28, "graveslate"),
        (29, "steppe_oak_log"), (30, "steppe_oak_leaves"),
        (31, "snow_pine_needles"), (32, "farmland"),
        (33, "blighted_soil"), (34, "ward_circle"), (35, "shrine"),
        (36, "infusion_altar"), (37, "consecrated_ground"),
        (73, "chest"), (74, "stone_bricks"), (75, "mossy_bricks"),
        (76, "glass"), (77, "lantern"), (78, "dark_planks"),
        (79, "dirt_path"), (80, "spawner_cage"), (81, "bed"),
        (82, "bookshelf"), (83, "fence"), (84, "ember_engine"),
        (85, "power_conduit"), (86, "auto_harvester"),
        (87, "auto_miner"), (88, "processor"), (89, "genetics_lab"),
        (90, "defense_turret"), (91, "conveyor"), (92, "blight_scrubber"),
        (93, "steam_engine"), (94, "containment_shielding"),
        (95, "water"), (96, "lava"), (97, "ice"), (98, "kelp"),
        (99, "grave_coral"), (254, "sign"), (255, "missing_mod_block"),
    ];
    if let Some((_, name)) = NAMED.iter().find(|(n, _)| *n == block) {
        return format!("argutus:{name}");
    }
    match block {
        40..=72 => {
            const CROPS: [&str; 11] = [
                "rye", "rootveg", "tuber", "cabbage", "berry", "sage",
                "mandrake", "moonpetal", "nightshade", "gravebloom",
                "emberroot",
            ];
            let rel = block - 40;
            format!("argutus:crop_{}_{}", CROPS[(rel / 3) as usize], rel % 3)
        }
        110..=181 => {
            const MATERIALS: [&str; 8] = [
                "pine_plank", "dark_plank", "stone", "cobblestone",
                "stone_brick", "graveslate", "mossstone", "froststone",
            ];
            const FORMS: [&str; 9] = [
                "stairs", "slab", "wall", "fence", "fence_gate", "door",
                "trapdoor", "button", "pressure_plate",
            ];
            let rel = block - 110;
            format!(
                "argutus:{}_{}",
                MATERIALS[(rel / 9) as usize],
                FORMS[(rel % 9) as usize]
            )
        }
        182..=245 => {
            const COLORS: [&str; 16] = [
                "white", "orange", "magenta", "light_blue", "yellow",
                "lime", "pink", "gray", "light_gray", "cyan", "purple",
                "blue", "brown", "green", "red", "black",
            ];
            const KINDS: [&str; 4] = ["wool", "carpet", "glass", "concrete"];
            let rel = block - 182;
            format!(
                "argutus:{}_{}",
                COLORS[(rel % 16) as usize],
                KINDS[(rel / 16) as usize]
            )
        }
        246..=253 => {
            const FINISHES: [&str; 4] =
                ["polished", "chiseled", "cracked", "mossy"];
            let rel = block - 246;
            let base = if rel < 4 { "stone" } else { "stone_bricks" };
            format!("argutus:{}_{}", FINISHES[(rel % 4) as usize], base)
        }
        _ => unknown_legacy_id(block),
    }
}

/// Full legacy table, all 256 numbers, for migration both ways.
pub fn legacy_id_table() -> Vec<(u8, String)> {
    (0..=255u8).map(|b| (b, legacy_block_id(b))).collect()
}

/// Cell-metadata key marking an explicit air edit in an edits chunk
/// (a mined-out block), which the palette alone cannot distinguish
/// from untouched air.
pub const EDIT_MARKER_KEY: &str = "argutus:edit";

/// Encode one chunk's player edits as a palette chunk: air base,
/// edited cells at their namespaced IDs, air edits marked in cell
/// metadata. `edits` are world `(x, y, z, block)` inside chunk
/// `(cx, cz)`; out-of-chunk or out-of-height edits are an error, not
/// silently skipped (the caller groups by chunk).
pub fn encode_edits_chunk(
    cx: i32,
    cz: i32,
    edits: &[(i32, i32, i32, u8)],
) -> Result<Vec<u8>> {
    let mut chunk = Chunk::new(cx, cz);
    chunk.set_metadata("argutus:edits_only", MetaValue::Bool(true));
    // Cell order, so encoding is deterministic for a given edit set
    // regardless of caller iteration order (palette order included).
    let mut sorted: Vec<(i32, i32, i32, u8)> = edits.to_vec();
    sorted.sort_by_key(|&(wx, wy, wz, _)| (wy, wz, wx));
    for &(wx, wy, wz, block) in &sorted {
        let (lx, lz) = (wx - cx * CHUNK_X as i32, wz - cz * CHUNK_Z as i32);
        if !(0..CHUNK_X as i32).contains(&lx)
            || !(0..CHUNK_Y as i32).contains(&wy)
            || !(0..CHUNK_Z as i32).contains(&lz)
        {
            return Err(ChunkStoreError::CoordMismatch {
                expected: (cx, cz),
                actual: (
                    wx.div_euclid(CHUNK_X as i32),
                    wz.div_euclid(CHUNK_Z as i32),
                ),
            });
        }
        let (lx, ly, lz) = (lx as usize, wy as usize, lz as usize);
        chunk.set_id_preserving_exact(lx, ly, lz, &legacy_block_id(block))?;
        if block == 0 {
            chunk.set_cell_metadata(lx, ly, lz, EDIT_MARKER_KEY, MetaValue::Bool(true))?;
        }
    }
    Ok(chunk.serialize())
}

/// Decode an edits chunk back to world `(x, y, z, block)` edits.
/// A namespaced ID with no legacy number (a mod block) is a loud
/// `UnknownIds` error: the caller must fall back, never air-fill.
pub fn decode_edits_chunk(bytes: &[u8]) -> Result<(i32, i32, Vec<(i32, i32, i32, u8)>)> {
    let chunk = Chunk::deserialize(bytes)?;
    let reverse: HashMap<String, u8> = legacy_id_table()
        .into_iter()
        .map(|(n, id)| (id, n))
        .collect();
    let mut edits = Vec::new();
    let mut unknown = Vec::new();
    for cell in 0..CELLS {
        let id = chunk.id_of_index(chunk.index_at(cell)).unwrap_or(AIR_ID);
        let marked = chunk
            .all_cell_metadata()
            .get(&cell)
            .is_some_and(|m| m.contains_key(EDIT_MARKER_KEY));
        if id == AIR_ID && !marked {
            continue;
        }
        match reverse.get(id) {
            Some(&block) => {
                let (lx, ly, lz) = cell_coords(cell).expect("cell in range");
                edits.push((
                    chunk.cx() * CHUNK_X as i32 + lx as i32,
                    ly as i32,
                    chunk.cz() * CHUNK_Z as i32 + lz as i32,
                    block,
                ));
            }
            None => {
                if !unknown.contains(&id.to_string()) {
                    unknown.push(id.to_string());
                }
            }
        }
    }
    if !unknown.is_empty() {
        return Err(ChunkStoreError::UnknownIds(unknown));
    }
    Ok((chunk.cx(), chunk.cz(), edits))
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;

    /// Deterministic xorshift64* — property-ish coverage without a rand crate.
    struct Rng(u64);
    impl Rng {
        fn next(&mut self) -> u64 {
            let mut x = self.0;
            x ^= x >> 12;
            x ^= x << 25;
            x ^= x >> 27;
            self.0 = x;
            x.wrapping_mul(0x2545_F491_4F6C_DD1D)
        }
        fn below(&mut self, n: usize) -> usize {
            (self.next() % n as u64) as usize
        }
    }

    fn terrain_chunk() -> Chunk {
        let mut c = Chunk::new(3, -2);
        for y in 0..CHUNK_Y {
            for z in 0..CHUNK_Z {
                for x in 0..CHUNK_X {
                    let id = match y {
                        0 => "argutus:bedrock",
                        1..=20 => "argutus:stone",
                        21..=24 => "argutus:dirt",
                        25 => "argutus:grass",
                        _ => continue,
                    };
                    c.set_id(x, y, z, id).unwrap();
                }
            }
        }
        c
    }

    #[test]
    fn crc32_matches_known_vector() {
        assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
        assert_eq!(crc32(b""), 0);
    }

    #[test]
    fn bits_widths() {
        assert_eq!(bits_for_palette_len(1), 0);
        assert_eq!(bits_for_palette_len(2), 1);
        assert_eq!(bits_for_palette_len(3), 2);
        assert_eq!(bits_for_palette_len(256), 8);
        assert_eq!(bits_for_palette_len(257), 9);
        assert_eq!(bits_for_palette_len(65_536), 16);
    }

    #[test]
    fn empty_chunk_roundtrips_tiny() {
        let c = Chunk::new(0, 0);
        assert!(c.is_empty());
        let bytes = c.serialize();
        assert!(bytes.len() < 64, "empty chunk serialized to {} bytes", bytes.len());
        let back = Chunk::deserialize(&bytes).unwrap();
        assert_eq!(back, c);
        assert_eq!(back.serialize(), bytes, "re-serialize must be byte-identical");
    }

    #[test]
    fn more_than_255_ids_roundtrip() {
        let mut c = Chunk::new(-1, 5);
        // 600 distinct IDs across several namespaces: past the u8 ceiling.
        for i in 0..600 {
            let id = format!("mod{}:block_{i}", i % 7);
            c.intern(&id).unwrap();
        }
        assert_eq!(c.palette_len(), 601);
        assert_eq!(c.bits(), 10);
        let mut rng = Rng(0xC0FFEE);
        for cell in 0..CELLS {
            let (x, y, z) = cell_coords(cell).unwrap();
            c.set_index(x, y, z, rng.below(601) as u16).unwrap();
        }
        let bytes = c.serialize();
        let back = Chunk::deserialize(&bytes).unwrap();
        assert_eq!(back, c);
        assert_eq!(back.palette_len(), 601);
        assert_eq!(back.serialize(), bytes);
    }

    #[test]
    fn unknown_mod_ids_preserved_exactly() {
        let mut c = Chunk::new(0, 0);
        c.set_id(1, 10, 1, "deleted_mod:ember_thing/v2").unwrap();
        c.set_id(2, 10, 2, "argutus:stone").unwrap();
        // Even an ID current validation would reject survives via the
        // preserving path, byte-for-byte.
        c.set_id_preserving_exact(3, 10, 3, "LegacyMod:Weird-Block").unwrap();
        assert!(validate_namespaced_id("LegacyMod:Weird-Block").is_err());

        let bytes = c.serialize();
        // No registry is consulted on load: unknown IDs just come back.
        let back = Chunk::deserialize(&bytes).unwrap();
        assert_eq!(back.get_id(1, 10, 1).unwrap(), "deleted_mod:ember_thing/v2");
        assert_eq!(back.get_id(3, 10, 3).unwrap(), "LegacyMod:Weird-Block");
        assert_eq!(back.palette(), c.palette(), "palette order preserved");
        assert_eq!(back.serialize(), bytes, "load/save cycle is byte-stable");
    }

    #[test]
    fn palette_growth_repacks_without_losing_cells() {
        let mut c = Chunk::new(0, 0);
        c.set_id(0, 0, 0, "argutus:stone").unwrap();
        c.set_id(15, 63, 15, "argutus:stone").unwrap();
        assert_eq!(c.bits(), 1);
        // Cross several width thresholds (2 -> 4 -> 8 -> 16 -> 32 entries).
        for i in 0..40 {
            c.intern(&format!("argutus:filler_{i}")).unwrap();
        }
        assert_eq!(c.bits(), 6);
        assert_eq!(c.get_id(0, 0, 0).unwrap(), "argutus:stone");
        assert_eq!(c.get_id(15, 63, 15).unwrap(), "argutus:stone");
        assert_eq!(c.non_air_count(), 2);
        // Compaction drops the unused fillers and narrows back down.
        c.compact_palette();
        assert_eq!(c.palette_len(), 2);
        assert_eq!(c.bits(), 1);
        assert_eq!(c.get_id(15, 63, 15).unwrap(), "argutus:stone");
    }

    #[test]
    fn deterministic_random_roundtrips() {
        for (seed, palette_size) in [(1u64, 2usize), (42, 17), (7, 300), (99, 5000)] {
            let mut rng = Rng(seed);
            let mut c = Chunk::new(rng.below(200) as i32 - 100, rng.below(200) as i32 - 100);
            for i in 1..palette_size {
                c.intern(&format!("propmod:item_{i}")).unwrap();
            }
            for cell in 0..CELLS {
                let (x, y, z) = cell_coords(cell).unwrap();
                // Weighted toward air/low indices, like real terrain.
                let idx = if rng.below(3) == 0 { 0 } else { rng.below(palette_size) };
                c.set_index(x, y, z, idx as u16).unwrap();
                c.set_light(x, y, z, rng.below(16) as u8, rng.below(16) as u8).unwrap();
            }
            c.set_metadata("seed", MetaValue::I64(seed as i64));
            c.set_cell_metadata(1, 2, 3, "contents", MetaValue::Bytes(vec![9, 8, 7]))
                .unwrap();

            let bytes = c.serialize();
            let back = Chunk::deserialize(&bytes).unwrap();
            assert_eq!(back, c, "seed {seed} palette {palette_size}");
            assert_eq!(back.serialize(), bytes, "seed {seed} byte-stable");
        }
    }

    #[test]
    fn light_nibbles_do_not_clobber_neighbors() {
        let mut c = Chunk::new(0, 0);
        assert_eq!(c.get_light(0, 0, 0).unwrap(), (15, 0));
        c.set_light(0, 0, 0, 3, 14).unwrap();
        c.set_light(1, 0, 0, 7, 1).unwrap();
        assert_eq!(c.get_light(0, 0, 0).unwrap(), (3, 14));
        assert_eq!(c.get_light(1, 0, 0).unwrap(), (7, 1));
        assert_eq!(c.get_light(2, 0, 0).unwrap(), (15, 0));
        assert_eq!(c.set_light(0, 0, 0, 16, 0), Err(ChunkStoreError::InvalidLight(16)));
        let back = Chunk::deserialize(&c.serialize()).unwrap();
        assert_eq!(back.get_light(1, 0, 0).unwrap(), (7, 1));
    }

    #[test]
    fn metadata_roundtrips_all_types() {
        let mut c = terrain_chunk();
        c.set_metadata("name", MetaValue::String("ember deep".into()));
        c.set_metadata("visited", MetaValue::Bool(true));
        c.set_metadata("depth", MetaValue::I64(-123_456));
        c.set_metadata("temp", MetaValue::F64(f64::from_bits(0x7FF8_0000_0000_0001))); // NaN payload
        c.set_metadata("blob", MetaValue::Bytes(vec![0, 1, 2, 250, 255]));
        c.set_cell_metadata(4, 25, 4, "owner", MetaValue::String("nerdtyler".into()))
            .unwrap();

        let bytes = c.serialize();
        let back = Chunk::deserialize(&bytes).unwrap();
        assert_eq!(back, c);
        match &back.metadata()["temp"] {
            MetaValue::F64(v) => assert_eq!(v.to_bits(), 0x7FF8_0000_0000_0001),
            other => panic!("temp came back as {other:?}"),
        }
        assert_eq!(
            back.cell_metadata(4, 25, 4).unwrap().unwrap()["owner"],
            MetaValue::String("nerdtyler".into())
        );
        assert_eq!(back.serialize(), bytes);
    }

    #[test]
    fn corruption_is_loud() {
        let bytes = terrain_chunk().serialize();

        let mut bad_magic = bytes.clone();
        bad_magic[0] = b'X';
        assert_eq!(Chunk::deserialize(&bad_magic), Err(ChunkStoreError::BadMagic));

        let mut bad_version = bytes.clone();
        bad_version[6] = 99;
        assert_eq!(
            Chunk::deserialize(&bad_version),
            Err(ChunkStoreError::UnsupportedVersion(99))
        );

        // Flip a payload byte: checksum catches it before parsing.
        let mut flipped = bytes.clone();
        let mid = flipped.len() / 2;
        flipped[mid] ^= 0xFF;
        assert!(matches!(
            Chunk::deserialize(&flipped),
            Err(ChunkStoreError::ChecksumMismatch { .. })
        ));

        assert_eq!(Chunk::deserialize(&bytes[..10]), Err(ChunkStoreError::Truncated));
        assert_eq!(Chunk::deserialize(&[]), Err(ChunkStoreError::Truncated));

        // Trailing garbage with a *fixed-up* checksum still fails.
        let mut trailing = bytes[..bytes.len() - 4].to_vec();
        trailing.push(0xAB);
        let crc = crc32(&trailing);
        trailing.extend_from_slice(&crc.to_le_bytes());
        assert!(matches!(
            Chunk::deserialize(&trailing),
            Err(ChunkStoreError::TrailingBytes(1))
        ));
    }

    #[test]
    fn terrain_size_beats_legacy_by_a_lot() {
        let c = terrain_chunk();
        let stats = c.stats();
        assert_eq!(stats.block_encoding, PayloadEncoding::Rle);
        assert_eq!(stats.light_encoding, PayloadEncoding::Rle);
        assert_eq!(stats.legacy_u8_bytes, 16_384);
        assert_eq!(stats.raw_u16_bytes, 32_768);
        // Layered terrain + uniform light: a few hundred bytes, not 16 KiB.
        assert!(
            stats.serialized_bytes < 1024,
            "terrain chunk serialized to {} bytes (legacy u8: {})",
            stats.serialized_bytes,
            stats.legacy_u8_bytes
        );
        println!(
            "terrain chunk: {} bytes serialized vs {} legacy u8 vs {} raw u16 \
             (palette {}, {} bits, non-air {})",
            stats.serialized_bytes,
            stats.legacy_u8_bytes,
            stats.raw_u16_bytes,
            stats.palette_len,
            stats.bits,
            stats.non_air
        );
    }

    #[test]
    fn incompressible_data_falls_back_to_raw() {
        let mut rng = Rng(1234);
        let mut c = Chunk::new(0, 0);
        for i in 1..300 {
            c.intern(&format!("chaosmod:block_{i}")).unwrap();
        }
        for cell in 0..CELLS {
            let (x, y, z) = cell_coords(cell).unwrap();
            c.set_index(x, y, z, rng.below(300) as u16).unwrap();
            c.set_light(x, y, z, rng.below(16) as u8, rng.below(16) as u8).unwrap();
        }
        let stats = c.stats();
        assert_eq!(stats.bits, 9);
        assert_eq!(stats.packed_block_bytes, 9 * 2048);
        assert_eq!(stats.block_encoding, PayloadEncoding::Raw);
        assert_eq!(stats.light_encoding, PayloadEncoding::Raw);
        // Worst case is bounded: packed blocks + packed light + overhead.
        assert!(stats.serialized_bytes <= stats.packed_block_bytes + LIGHT_BYTES + 8192);
        let back = Chunk::deserialize(&c.serialize()).unwrap();
        assert_eq!(back, c);
        println!(
            "random 300-id chunk: {} bytes serialized (packed blocks {}, light {})",
            stats.serialized_bytes, stats.packed_block_bytes, LIGHT_BYTES
        );
    }

    #[test]
    fn world_palette_conversion() {
        let mut world = WorldPalette::new();
        for i in 0..400 {
            world.intern(&format!("worldmod:block_{i}")).unwrap();
        }
        assert_eq!(world.len(), 401);
        assert_eq!(world.id_of(0), Some(AIR_ID));

        let mut rng = Rng(5);
        let indices: Vec<u16> = (0..CELLS).map(|_| rng.below(401) as u16).collect();
        let chunk = Chunk::from_world_indices(2, 2, &world, &indices, None).unwrap();
        assert_eq!(chunk.remap_to_world(&world).unwrap(), indices);

        // Unknown ID: remap reports it, intern_into_world adopts it exactly.
        let mut with_unknown = chunk.clone();
        with_unknown.set_id(0, 0, 0, "gone_mod:relic").unwrap();
        assert_eq!(
            with_unknown.remap_to_world(&world),
            Err(ChunkStoreError::UnknownIds(vec!["gone_mod:relic".to_string()]))
        );
        let adopted = with_unknown.intern_into_world(&mut world).unwrap();
        assert_eq!(world.id_of(adopted[0]), Some("gone_mod:relic"));
        assert_eq!(with_unknown.remap_to_world(&world).unwrap(), adopted);
    }

    const TABLE: &[(u8, &str)] = &[
        (0, "argutus:air"),
        (1, "argutus:grass"),
        (2, "argutus:dirt"),
        (3, "argutus:stone"),
        (24, "argutus:bedrock"),
    ];

    #[test]
    fn migrate_u8_chunk_and_back() {
        let mut data = vec![0u8; CELLS];
        for (i, b) in data.iter_mut().enumerate() {
            let (_, y, _) = cell_coords(i).unwrap();
            *b = match y {
                0 => 24,
                1..=20 => 3,
                21..=24 => 2,
                25 => 1,
                _ => 0,
            };
        }
        data[cell_index(5, 30, 5).unwrap()] = 200; // no table entry
        let report = migrate_u8_chunk(1, 1, &data, TABLE).unwrap();
        assert_eq!(report.applied, CELLS);
        assert_eq!(report.unknown_block_ids, vec![200]);
        assert_eq!(report.chunk.get_id(5, 30, 5).unwrap(), "legacy:unknown_200");
        assert_eq!(report.chunk.get_id(0, 0, 0).unwrap(), "argutus:bedrock");

        // Export refuses to silently air-out the unknown block...
        assert_eq!(
            report.chunk.to_legacy_u8(TABLE),
            Err(ChunkStoreError::UnknownIds(vec!["legacy:unknown_200".to_string()]))
        );
        // ...but with the placeholder in the table it roundtrips exactly.
        let mut full_table = TABLE.to_vec();
        full_table.push((200, "legacy:unknown_200"));
        assert_eq!(report.chunk.to_legacy_u8(&full_table).unwrap(), data);

        assert!(matches!(
            migrate_u8_chunk(0, 0, &[0u8; 10], TABLE),
            Err(ChunkStoreError::WrongLength { .. })
        ));
    }

    #[test]
    fn migrate_legacy_edit_lines() {
        // Whole-world save: edits for chunk (1, -1) plus others elsewhere.
        let text = "\
# argutus-voxel save v1 seed=20261218
16 25 0 1
17 25 0 3
31 63 15 200
0 25 0 3
20 99 0 3
";
        // Chunk (1,-1) covers x 16..32, z -16..0. Wait: z=0 is chunk 0, so
        // use cz=0 chunk: x 16..32, z 0..16.
        let report = migrate_legacy_edits(text, 1, 0, TABLE, None).unwrap();
        assert_eq!(report.applied, 3);
        assert_eq!(report.skipped_outside, 2); // x=0 edit and y=99 edit
        assert_eq!(report.unknown_block_ids, vec![200]);
        assert_eq!(report.chunk.get_id(0, 25, 0).unwrap(), "argutus:grass");
        assert_eq!(report.chunk.get_id(1, 25, 0).unwrap(), "argutus:stone");
        assert_eq!(report.chunk.get_id(15, 63, 15).unwrap(), "legacy:unknown_200");

        // Negative chunk coordinates: chunk (-1,-1) covers x -16..0, z -16..0.
        let report = migrate_legacy_edits("-1 10 -1 3\n", -1, -1, TABLE, None).unwrap();
        assert_eq!(report.applied, 1);
        assert_eq!(report.chunk.get_id(15, 10, 15).unwrap(), "argutus:stone");

        // Base chunk coords must match.
        assert!(matches!(
            migrate_legacy_edits("", 0, 0, TABLE, Some(Chunk::new(9, 9))),
            Err(ChunkStoreError::CoordMismatch { .. })
        ));
        // Malformed lines are loud, with the line number.
        assert!(matches!(
            migrate_legacy_edits("# hdr\n1 2 3\n", 0, 0, TABLE, None),
            Err(ChunkStoreError::LegacyLine { line: 2, .. })
        ));
        assert!(matches!(
            migrate_legacy_edits("1 2 3 999\n", 0, 0, TABLE, None),
            Err(ChunkStoreError::LegacyLine { line: 1, .. })
        ));
    }

    #[test]
    fn load_timing_helpers() {
        let bytes = terrain_chunk().serialize();
        let (chunk, elapsed) = deserialize_timed(&bytes).unwrap();
        assert_eq!(chunk.cx(), 3);
        println!("single load: {elapsed:?} for {} bytes", bytes.len());

        let bench = benchmark_load(&bytes, 50).unwrap();
        assert_eq!(bench.iterations, 50);
        assert_eq!(bench.input_bytes, bytes.len());
        assert!(bench.per_load <= bench.total);
        println!(
            "benchmark_load: {} iterations, {:?} total, {:?}/load",
            bench.iterations, bench.total, bench.per_load
        );

        assert!(benchmark_load(b"garbage", 10).is_err());
    }

    #[test]
    fn id_validation_mirrors_registry_rules() {
        assert!(validate_namespaced_id("argutus:stone").is_ok());
        assert!(validate_namespaced_id("examplemod:ember_block").is_ok());
        assert!(validate_namespaced_id("stone").is_err());
        assert!(validate_namespaced_id("Argutus:Stone").is_err());
        assert!(validate_namespaced_id(":stone").is_err());
        assert!(validate_namespaced_id("argutus:").is_err());
        assert!(validate_namespaced_id("argutus:sto ne").is_err());
    }

    #[test]
    fn legacy_table_is_unique_and_roundtrips() {
        let table = legacy_id_table();
        assert_eq!(table.len(), 256);
        let mut ids: Vec<&String> = table.iter().map(|(_, id)| id).collect();
        ids.sort();
        ids.dedup();
        assert_eq!(ids.len(), 256, "legacy ids must be unique");
        assert_eq!(legacy_block_id(0), "argutus:air");
        assert_eq!(legacy_block_id(3), "argutus:stone");
        assert_eq!(legacy_block_id(40), "argutus:crop_rye_0");
        assert_eq!(legacy_block_id(72), "argutus:crop_emberroot_2");
        assert_eq!(legacy_block_id(110), "argutus:pine_plank_stairs");
        assert_eq!(legacy_block_id(182), "argutus:white_wool");
        assert_eq!(legacy_block_id(245), "argutus:black_concrete");
        assert_eq!(legacy_block_id(253), "argutus:mossy_stone_bricks");
        assert_eq!(legacy_block_id(100), "legacy:unknown_100");
    }

    #[test]
    fn edits_chunk_roundtrip_including_air_and_unknown() {
        let edits = vec![
            (16, 30, -16, 3u8),   // stone, chunk (1,-1) corner
            (17, 30, -15, 0),     // explicit air edit (mined)
            (20, 31, -12, 100),   // no legacy block meaning: preserved
            (31, 63, -1, 245),    // black concrete, far corner
            (18, 5, -14, 95),     // water
        ];
        let bytes = encode_edits_chunk(1, -1, &edits).unwrap();
        assert_eq!(&bytes[..6], FORMAT_MAGIC);
        let (cx, cz, mut back) = decode_edits_chunk(&bytes).unwrap();
        assert_eq!((cx, cz), (1, -1));
        back.sort();
        let mut want = edits.clone();
        want.sort();
        assert_eq!(back, want);
        // Re-encode is byte-identical (deterministic format).
        assert_eq!(encode_edits_chunk(1, -1, &back).unwrap(), bytes);
        // Out-of-chunk edit is loud, not skipped.
        assert!(encode_edits_chunk(1, -1, &[(0, 30, 0, 3)]).is_err());
        // Corruption is loud.
        let mut bad = bytes.clone();
        bad[20] ^= 0xFF;
        assert!(decode_edits_chunk(&bad).is_err());
    }

    #[test]
    fn edits_chunk_unknown_mod_id_is_loud() {
        let mut chunk = Chunk::new(0, 0);
        chunk.set_id(1, 2, 3, "examplemod:ember_block").unwrap();
        let bytes = chunk.serialize();
        match decode_edits_chunk(&bytes) {
            Err(ChunkStoreError::UnknownIds(ids)) => {
                assert_eq!(ids, vec!["examplemod:ember_block".to_string()]);
            }
            other => panic!("want UnknownIds, got {other:?}"),
        }
    }
}
