//! Clean-room face-culled voxel mesher for one 16x64x16 chunk.
//!
//! This module is deliberately standalone (std only, no crate-internal
//! dependencies) so it can be exercised with `rustc --test meshing.rs`
//! and dropped into `argutus-core` as `pub mod meshing;` unchanged.
//!
//! Behaviour mirrors the Godot client's mesher in `godot/scripts/main.gd`
//! (`build_chunk_mesh`, `face_shade`, `face_texture`) where that client
//! has an opinion, and adds baked-light sampling where it does not:
//!
//! * Air emits nothing. Crops (ids 40..=72), thornbush (18) and kelp (98)
//!   emit two crossed, double-sided quads sized by growth stage
//!   (thornbush/kelp use the mature stage), never a cube.
//! * A cube face is emitted iff the adjacent cell is air, a crop, or a
//!   thornbush, or is water/lava/glass/kelp *different from this block*.
//!   So stone shows its face against glass, glass hides its face against
//!   stone, glass-against-glass and water-against-water hide the shared
//!   faces, and water against lava shows both faces. Dyed glass
//!   (ids 214..=229) is *not* in the transparent set in `main.gd`, so it
//!   culls like an opaque block here too — faithful, quirk and all.
//! * Vertex AO uses the standard side/side/corner rule with shade levels
//!   `[0.55, 0.72, 0.87, 1.0]`. Occluders are every non-air block except
//!   water/lava/glass/kelp and crops; note thornbush *does* occlude AO
//!   in `main.gd` even though faces are drawn against it, and so it does
//!   here.
//! * Face shading: top 1.0, +/-z 0.86, +/-x 0.72, bottom 0.45, times the
//!   same per-block brightness variation hash the client uses, times the
//!   dye tint for dyed blocks.
//! * Corner order and triangle winding match the client's face table
//!   (Godot front faces wind clockwise seen from outside):
//!   indices `0,2,1 / 0,3,2` per quad.
//!
//! What the client does not have yet, added here:
//!
//! * Packed per-cell light bytes (high nibble sky 0..=15, low nibble
//!   block light 0..=15; see [`pack_light`]). A face vertex samples the
//!   light of the cell in front of the face, smoothed over the side and
//!   corner cells touching that vertex (non-occluding cells only), so
//!   light gradients bend around corners instead of stepping per face.
//!   Block light is warm-tinted, sky light is neutral, and the two
//!   combine by component-wise maximum. Emissive blocks (lava, ember,
//!   lantern, ...) floor their own faces' block light so they glow even
//!   before a lighting pass has propagated their light.
//! * Texture selection is fully abstracted: the caller supplies a
//!   callback mapping `(block, face)` to a [`Tile`] (atlas index + UV
//!   rect). [`tile_key`] folds variant/dyed/stone-family/sign ids down
//!   to the material/kind the client would texture them with, so the
//!   callback only has to resolve a key to atlas coordinates.
//!
//! Coordinates: block/light slices are indexed `(y * 16 + z) * 16 + x`,
//! exactly like `idx()` in `main.gd` and `world.rs`. Output positions
//! are `options.origin + local`, so a caller meshing chunk `(cx, cz)`
//! passes origin `[cx * 16, 0, cz * 16]` and gets world-space vertices
//! like the client builds. The neighbour callback is consulted, in
//! world coordinates, for every cell outside the chunk (face culling,
//! AO and light sampling at the borders) and must return that cell's
//! block id and packed light; return [`Cell::air`] for open sky,
//! an opaque block below the world, etc. — the mesher does not guess.
//!
//! Example (ignore: needs a real atlas callback in game code):
//!
//! ```ignore
//! let mesh = meshing::mesh_chunk(
//!     &blocks, Some(&light),
//!     &|wx, wy, wz| world.cell_at(wx, wy, wz),
//!     &|block, face| atlas.tile_for(meshing::tile_key(block), face),
//!     &meshing::MeshOptions { origin: [cx * 16, 0, cz * 16], ..Default::default() },
//! );
//! ```

use std::fmt;
use std::time::{Duration, Instant};

// ---------------------------------------------------------------------------
// Chunk geometry and block ids (mirror main.gd / world.rs)
// ---------------------------------------------------------------------------

pub const SIZE_X: usize = 16;
pub const HEIGHT: usize = 64;
pub const SIZE_Z: usize = 16;
pub const VOLUME: usize = SIZE_X * HEIGHT * SIZE_Z; // 16_384

/// Slice index of a local cell: `(y * 16 + z) * 16 + x`.
#[inline]
pub fn idx(x: usize, y: usize, z: usize) -> usize {
    (y * SIZE_Z + z) * SIZE_X + x
}

pub const AIR: u8 = 0;
pub const GRASS: u8 = 1;
pub const STONE: u8 = 3;
pub const PLANKS: u8 = 7;
pub const EMBER: u8 = 8;
pub const THORNBUSH: u8 = 18;
pub const CROP_BASE: u8 = 40; // + species * 3 + stage, 11 species -> 40..=72
pub const CROP_SPECIES: u8 = 11;
pub const GLASS: u8 = 76;
pub const LANTERN: u8 = 77;
pub const WATER: u8 = 95;
pub const LAVA: u8 = 96;
pub const KELP: u8 = 98;
pub const VARIANT_BASE: u8 = 110; // 8 materials x 9 forms -> 110..=181
pub const DYED_BASE: u8 = 182; // 4 kinds x 16 colours -> 182..=245
pub const STONE_FAMILY_BASE: u8 = 246; // 2 bases x 4 finishes -> 246..=253
pub const SIGN_BLOCK: u8 = 254;

/// Materials behind variant ids, in `VARIANT_MATERIALS` order in main.gd:
/// pine planks, dark planks, stone, cobble, stone bricks, graveslate,
/// mossstone, froststone. Each owns 9 consecutive form ids
/// (stairs/slab/wall/fence/gate/door/trapdoor/button/plate); like the
/// client, every form is meshed as a full cube for now.
pub const VARIANT_MATERIALS: [u8; 8] = [7, 78, 3, 9, 74, 28, 27, 25];
pub const VARIANT_FORMS: u8 = 9;

/// Dye tints in main.gd `DYE_RGB` order (white .. black).
pub const DYE_RGB: [[f32; 3]; 16] = [
    [0.92, 0.92, 0.92],
    [0.90, 0.50, 0.15],
    [0.75, 0.35, 0.70],
    [0.40, 0.65, 0.90],
    [0.95, 0.85, 0.20],
    [0.45, 0.80, 0.25],
    [0.95, 0.60, 0.70],
    [0.40, 0.40, 0.42],
    [0.70, 0.70, 0.72],
    [0.20, 0.65, 0.70],
    [0.50, 0.30, 0.75],
    [0.20, 0.30, 0.80],
    [0.45, 0.30, 0.18],
    [0.30, 0.55, 0.25],
    [0.80, 0.20, 0.20],
    [0.12, 0.12, 0.14],
];

// ---------------------------------------------------------------------------
// Block classification (the transparency rules, in one place)
// ---------------------------------------------------------------------------

#[inline]
pub fn is_crop(block: u8) -> bool {
    (CROP_BASE..CROP_BASE + CROP_SPECIES * 3).contains(&block)
}

/// Species index 0..11 for a crop id, `None` otherwise.
#[inline]
pub fn crop_species(block: u8) -> Option<u8> {
    is_crop(block).then(|| (block - CROP_BASE) / 3)
}

/// Growth stage 0..=2 for a crop id; thornbush/kelp report mature (2),
/// matching the client's cross-quad sizing. `None` for non-plants.
#[inline]
pub fn plant_stage(block: u8) -> Option<u8> {
    if is_crop(block) {
        Some((block - CROP_BASE) % 3)
    } else if block == THORNBUSH || block == KELP {
        Some(2)
    } else {
        None
    }
}

/// Blocks drawn as crossed quads instead of a cube: crops, thornbush, kelp.
#[inline]
pub fn is_cross_plant(block: u8) -> bool {
    plant_stage(block).is_some()
}

/// The client's see-through set for face culling: water, lava, glass, kelp.
/// (Crops/thornbush are handled separately; dyed glass is absent, as in
/// main.gd.)
#[inline]
pub fn is_see_through(block: u8) -> bool {
    matches!(block, WATER | LAVA | GLASS | KELP)
}

/// Should `block` draw its face toward adjacent cell `adjacent`?
/// This is the exact predicate from `build_chunk_mesh`, negated.
#[inline]
pub fn face_visible(block: u8, adjacent: u8) -> bool {
    adjacent == AIR
        || is_crop(adjacent)
        || adjacent == THORNBUSH
        || (is_see_through(adjacent) && adjacent != block)
}

/// Does `block` occlude vertex AO (and block smooth-light bleed)?
/// Exact `occ` predicate from main.gd: non-air, not water/lava/glass/
/// kelp, not a crop. Thornbush occludes; that is the client's behaviour.
#[inline]
pub fn ao_occludes(block: u8) -> bool {
    block != AIR && !is_see_through(block) && !is_crop(block)
}

#[inline]
pub fn is_variant(block: u8) -> bool {
    (VARIANT_BASE..DYED_BASE).contains(&block)
}

/// Base material block behind a variant id (planks/stone/...).
#[inline]
pub fn variant_material(block: u8) -> Option<u8> {
    is_variant(block)
        .then(|| VARIANT_MATERIALS[((block - VARIANT_BASE) / VARIANT_FORMS) as usize])
}

#[inline]
pub fn is_dyed(block: u8) -> bool {
    (DYED_BASE..STONE_FAMILY_BASE).contains(&block)
}

/// Dyed kind: 0 wool, 1 carpet, 2 glass, 3 concrete. `None` if not dyed.
#[inline]
pub fn dyed_kind(block: u8) -> Option<u8> {
    is_dyed(block).then(|| (block - DYED_BASE) / 16)
}

/// Dye colour index 0..16. `None` if not dyed.
#[inline]
pub fn dyed_colour(block: u8) -> Option<u8> {
    is_dyed(block).then(|| (block - DYED_BASE) % 16)
}

/// Vertex tint for a dyed block, white for everything else.
#[inline]
pub fn dyed_tint(block: u8) -> [f32; 3] {
    match dyed_colour(block) {
        Some(c) => DYE_RGB[c as usize],
        None => [1.0, 1.0, 1.0],
    }
}

#[inline]
pub fn is_stone_family(block: u8) -> bool {
    (STONE_FAMILY_BASE..SIGN_BLOCK).contains(&block)
}

/// What texture a block wants, after folding the id families the way
/// `face_texture` in main.gd does. The caller's tile callback resolves
/// this (plus the face) to an atlas rect; the mesher never knows the
/// atlas layout.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum TileKey {
    /// Texture as this plain block id. Variants fold to their material,
    /// signs fold to planks, everything else is itself (crops,
    /// thornbush and kelp included — the callback distinguishes them
    /// by id and by `Face::Cross`).
    Block(u8),
    /// Dyed block: texture by kind (0 wool, 1 carpet, 2 glass,
    /// 3 concrete in the client: wool/wool/glass/stone tiles) and let
    /// the vertex colour carry the dye. The mesher already multiplies
    /// [`dyed_tint`] into the vertex colour.
    Dyed { kind: u8, colour: u8 },
    /// Stone family: `bricks` picks the stone-bricks base over plain
    /// stone (the client's only distinction), `finish` is
    /// 0 polished / 1 chiseled / 2 cracked / 3 mossy for callers whose
    /// atlas has all four.
    StoneFamily { bricks: bool, finish: u8 },
}

pub fn tile_key(block: u8) -> TileKey {
    if let Some(material) = variant_material(block) {
        TileKey::Block(material)
    } else if is_dyed(block) {
        TileKey::Dyed {
            kind: dyed_kind(block).unwrap(),
            colour: dyed_colour(block).unwrap(),
        }
    } else if is_stone_family(block) {
        let rel = block - STONE_FAMILY_BASE;
        TileKey::StoneFamily {
            bricks: rel >= 4,
            finish: rel % 4,
        }
    } else if block == SIGN_BLOCK {
        TileKey::Block(PLANKS)
    } else {
        TileKey::Block(block)
    }
}

/// Block-light level a block's own faces are floored at, so emissive
/// blocks glow before/without light propagation. 0 for ordinary blocks.
pub fn emissive_level(block: u8) -> u8 {
    match block {
        LAVA => 15,
        LANTERN => 14,
        EMBER => 12,
        _ => 0,
    }
}

// ---------------------------------------------------------------------------
// Packed light
// ---------------------------------------------------------------------------

/// Pack sky (high nibble) and block light (low nibble), each 0..=15
/// (values are masked to a nibble).
#[inline]
pub const fn pack_light(sky: u8, block: u8) -> u8 {
    ((sky & 0x0F) << 4) | (block & 0x0F)
}

#[inline]
pub const fn sky_light(packed: u8) -> u8 {
    packed >> 4
}

#[inline]
pub const fn block_light(packed: u8) -> u8 {
    packed & 0x0F
}

/// Full daylight, no block light — the default when no light slice is
/// supplied, reproducing the client's current unlit look.
pub const FULL_SKY: u8 = pack_light(15, 0);

// ---------------------------------------------------------------------------
// Faces
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Face {
    PosX,
    NegX,
    PosY,
    NegY,
    PosZ,
    NegZ,
    /// Crossed plant quad (no single outward normal; vertices carry
    /// `+Y` normals like the client).
    Cross,
}

impl Face {
    pub const CUBE: [Face; 6] = [
        Face::PosX,
        Face::NegX,
        Face::PosY,
        Face::NegY,
        Face::PosZ,
        Face::NegZ,
    ];

    #[inline]
    pub fn normal(self) -> [i32; 3] {
        match self {
            Face::PosX => [1, 0, 0],
            Face::NegX => [-1, 0, 0],
            Face::PosY | Face::Cross => [0, 1, 0],
            Face::NegY => [0, -1, 0],
            Face::PosZ => [0, 0, 1],
            Face::NegZ => [0, 0, -1],
        }
    }

    /// Directional face shading from `face_shade` in main.gd.
    #[inline]
    pub fn shade(self) -> f32 {
        match self {
            Face::PosY | Face::Cross => 1.0,
            Face::NegY => 0.45,
            Face::PosX | Face::NegX => 0.72,
            Face::PosZ | Face::NegZ => 0.86,
        }
    }

    /// The four unit-cube corners, in the client's face-table order.
    fn corners(self) -> [[f32; 3]; 4] {
        match self {
            Face::PosX => [[1., 0., 0.], [1., 1., 0.], [1., 1., 1.], [1., 0., 1.]],
            Face::NegX => [[0., 0., 1.], [0., 1., 1.], [0., 1., 0.], [0., 0., 0.]],
            Face::PosY => [[0., 1., 1.], [1., 1., 1.], [1., 1., 0.], [0., 1., 0.]],
            Face::NegY => [[0., 0., 0.], [1., 0., 0.], [1., 0., 1.], [0., 0., 1.]],
            Face::PosZ => [[0., 0., 1.], [1., 0., 1.], [1., 1., 1.], [0., 1., 1.]],
            Face::NegZ => [[1., 0., 0.], [0., 0., 0.], [0., 1., 0.], [1., 1., 0.]],
            Face::Cross => [[0.; 3]; 4], // handled separately
        }
    }

    /// UV corner selector per vertex, matching the client's two corner
    /// orderings: faces PosX..NegY use one, PosZ/NegZ the other.
    /// Entries are `(u_is_max, v_is_max)` into the tile rect
    /// `[u0, v0, u1, v1]`, where `v0` is the rect's top edge as the
    /// client passes `Rect2.position.y` (bottom vertices get `v1`).
    fn uv_corners(self) -> [(bool, bool); 4] {
        match self {
            Face::PosZ | Face::NegZ | Face::Cross => {
                [(false, true), (true, true), (true, false), (false, false)]
            }
            _ => [(false, true), (false, false), (true, false), (true, true)],
        }
    }
}

// ---------------------------------------------------------------------------
// Inputs and outputs
// ---------------------------------------------------------------------------

/// One cell as reported by the neighbour callback (and used internally).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Cell {
    pub block: u8,
    /// Packed light byte, see [`pack_light`].
    pub light: u8,
}

impl Cell {
    pub fn new(block: u8, light: u8) -> Self {
        Cell { block, light }
    }
    /// Open air in full daylight.
    pub fn air() -> Self {
        Cell {
            block: AIR,
            light: FULL_SKY,
        }
    }
    /// Opaque, unlit — e.g. below the world floor.
    pub fn opaque() -> Self {
        Cell {
            block: STONE,
            light: 0,
        }
    }
}

/// Atlas tile chosen by the caller's callback for one block/face.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Tile {
    /// Opaque tile index, copied to every vertex of the quad
    /// (`Mesh::tile_indices`) for shaders/atlas arrays that want it.
    pub index: u32,
    /// UV rect `[u0, v0, u1, v1]`; `v0` is the top edge (see
    /// `Face::uv_corners`).
    pub rect: [f32; 4],
}

impl Tile {
    pub fn new(index: u32, rect: [f32; 4]) -> Self {
        Tile { index, rect }
    }
    /// Whole-texture tile (no atlas), for tests and single-texture use.
    pub fn full(index: u32) -> Self {
        Tile {
            index,
            rect: [0.0, 0.0, 1.0, 1.0],
        }
    }
}

/// Fallback tile callback: index is the folded block id (dyed/stone
/// family keep their own id), rect is the full texture. Real callers
/// pass an atlas lookup keyed on [`tile_key`].
pub fn default_tile(block: u8, _face: Face) -> Tile {
    let index = match tile_key(block) {
        TileKey::Block(id) => id as u32,
        _ => block as u32,
    };
    Tile::full(index)
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MeshOptions {
    /// World-space position of local cell (0,0,0)'s minimum corner.
    /// Also feeds the per-block variation hash, like the client.
    pub origin: [i32; 3],
    /// Vertex AO on/off.
    pub ao: bool,
    /// Smooth (4-cell averaged) light sampling vs face-cell only.
    pub smooth_light: bool,
    /// Per-block brightness variation hash (0.94..=1.0), as the client.
    pub variation: bool,
    /// Brightness floor at light level 0, so caves are dark, not void.
    pub ambient_floor: f32,
    /// Daylight scale applied to sky light (1.0 noon, ~0.15 midnight).
    pub sky_scale: f32,
    /// Floor emissive blocks' faces at their [`emissive_level`].
    pub emissive: bool,
    /// Flip a quad's diagonal when that interpolates AO/light better
    /// (a00+a11 vs a01+a10). Off by default to match the client's
    /// fixed triangulation exactly.
    pub flip_quad_diagonal: bool,
    /// Exact GDScript-client light: gray `light_brightness` curve from
    /// the face cell's packed light only (no smooth sampling, no warm
    /// block tint, no emissive floor). The gdext swap uses this so
    /// Rust meshing is pixel-parity with the mirror it replaces; the
    /// smooth/warm model above stays available behind a future
    /// screenshot-approved flip.
    pub legacy_client_light: bool,
}

impl Default for MeshOptions {
    fn default() -> Self {
        MeshOptions {
            origin: [0, 0, 0],
            ao: true,
            smooth_light: true,
            variation: true,
            ambient_floor: 0.05,
            sky_scale: 1.0,
            emissive: true,
            flip_quad_diagonal: false,
            legacy_client_light: false,
        }
    }
}

/// Meshed chunk geometry, ready to hand to Godot `ArrayMesh` arrays
/// (positions/normals/colors/uvs/indices) or any other renderer.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Mesh {
    pub positions: Vec<[f32; 3]>,
    pub normals: Vec<[f32; 3]>,
    /// RGBA vertex colour: face shade x variation x AO x light x dye
    /// tint. Alpha is always 1.0 (the client alpha-scissors textures).
    pub colors: Vec<[f32; 4]>,
    pub uvs: Vec<[f32; 2]>,
    /// Atlas tile index per vertex, from the tile callback.
    pub tile_indices: Vec<u32>,
    pub indices: Vec<u32>,
    /// Quads emitted (cube face = 1, plant cross = 2). Tracked
    /// separately because plant quads are double-sided (4 triangles).
    pub quads: usize,
}

impl Mesh {
    pub fn vertex_count(&self) -> usize {
        self.positions.len()
    }
    pub fn triangle_count(&self) -> usize {
        self.indices.len() / 3
    }
    pub fn is_empty(&self) -> bool {
        self.indices.is_empty()
    }
}

// ---------------------------------------------------------------------------
// The mesher
// ---------------------------------------------------------------------------

const AO_SHADES: [f32; 4] = [0.55, 0.72, 0.87, 1.0];
const PLANT_HEIGHT: [f32; 3] = [0.35, 0.65, 0.95];
const PLANT_HALF_WIDTH: [f32; 3] = [0.28, 0.40, 0.50];

/// Per-block brightness variation, bit-identical to main.gd:
/// `0.94 + 0.06 * (((wx*73 + y*149 + wz*31) & 15) / 15)`.
fn variation(wx: i32, y: i32, wz: i32) -> f32 {
    let h = (wx as i64 * 73 + y as i64 * 149 + wz as i64 * 31) & 15;
    0.94 + 0.06 * (h as f32 / 15.0)
}

/// Light level 0..=15 to brightness, with an ambient floor and a
/// gentle gamma so mid levels read darker than linear.
fn light_curve(level: f32, floor: f32) -> f32 {
    let t = (level / 15.0).clamp(0.0, 1.0);
    // Polynomial approximation of t^1.4 (exact at 0 and 1, within
    // ~0.02 between); avoids a powf per vertex in the hot loop.
    floor + (1.0 - floor) * (t * (0.6 + 0.4 * t))
}

/// Combine averaged sky/block levels into an RGB light multiplier.
/// Sky is neutral, block light warm; component-wise max, so a torch
/// in daylight tints shadows without double-brightening lit faces.
fn light_rgb(sky: f32, block: f32, options: &MeshOptions) -> [f32; 3] {
    let s = light_curve(sky * options.sky_scale, options.ambient_floor);
    let b = light_curve(block, options.ambient_floor);
    [s.max(b), s.max(b * 0.85), s.max(b * 0.60)]
}

/// GDScript `light_brightness(packed)` exactly: combined level is
/// `max(block, round(sky * 0.92))`, brightness
/// `0.16 + 0.84 * (combined / 15)^1.35`, gray.
pub fn legacy_light_brightness(packed: u8) -> f32 {
    let combined = (packed & 15).max(((packed >> 4) as f32 * 0.92).round() as u8);
    0.16 + 0.84 * (combined as f32 / 15.0).powf(1.35)
}

/// Mesh one chunk.
///
/// * `blocks`: [`VOLUME`] block ids, [`idx`] order. Panics on wrong length.
/// * `light`: optional [`VOLUME`] packed light bytes; `None` means
///   full daylight everywhere inside the chunk.
/// * `neighbor`: world-coordinate cell lookup for positions outside the
///   chunk (any axis, including above/below).
/// * `tile`: atlas tile for a `(block, face)` pair; see [`tile_key`].
pub fn mesh_chunk(
    blocks: &[u8],
    light: Option<&[u8]>,
    neighbor: &dyn Fn(i32, i32, i32) -> Cell,
    tile: &dyn Fn(u8, Face) -> Tile,
    options: &MeshOptions,
) -> Mesh {
    assert_eq!(
        blocks.len(),
        VOLUME,
        "blocks must be {VOLUME} bytes (16x64x16)"
    );
    if let Some(l) = light {
        assert_eq!(l.len(), VOLUME, "light must be {VOLUME} bytes");
    }
    let [ox, oy, oz] = options.origin;

    // Local-or-neighbour cell fetch; coordinates are local and may step
    // one cell outside the chunk on any axis (AO/light corners).
    let cell_at = |x: i32, y: i32, z: i32| -> Cell {
        if (0..SIZE_X as i32).contains(&x)
            && (0..HEIGHT as i32).contains(&y)
            && (0..SIZE_Z as i32).contains(&z)
        {
            let i = idx(x as usize, y as usize, z as usize);
            Cell {
                block: blocks[i],
                light: light.map_or(FULL_SKY, |l| l[i]),
            }
        } else {
            neighbor(ox + x, oy + y, oz + z)
        }
    };

    let non_air = blocks.iter().filter(|&&b| b != AIR).count();
    let mut mesh = Mesh::default();
    let guess = (non_air * 2).min(VOLUME);
    mesh.positions.reserve(guess);
    mesh.normals.reserve(guess);
    mesh.colors.reserve(guess);
    mesh.uvs.reserve(guess);
    mesh.tile_indices.reserve(guess);
    mesh.indices.reserve(guess / 2 * 3);

    for y in 0..HEIGHT as i32 {
        for z in 0..SIZE_Z as i32 {
            for x in 0..SIZE_X as i32 {
                let block = blocks[idx(x as usize, y as usize, z as usize)];
                if block == AIR {
                    continue;
                }
                let var = if options.variation {
                    variation(ox + x, oy + y, oz + z)
                } else {
                    1.0
                };
                if let Some(stage) = plant_stage(block) {
                    emit_plant(&mut mesh, block, stage, x, y, z, var, &cell_at, tile, options);
                    continue;
                }
                let tint = dyed_tint(block);
                for face in Face::CUBE {
                    let n = face.normal();
                    let adjacent = cell_at(x + n[0], y + n[1], z + n[2]);
                    if !face_visible(block, adjacent.block) {
                        continue;
                    }
                    emit_face(
                        &mut mesh, block, face, x, y, z, var, tint, &cell_at, tile, options,
                    );
                }
            }
        }
    }
    mesh
}

/// Convenience wrapper: no baked light, block-only neighbour lookup in
/// full daylight, [`default_tile`] textures, default options at origin.
pub fn mesh_chunk_simple(blocks: &[u8], neighbor_block: &dyn Fn(i32, i32, i32) -> u8) -> Mesh {
    mesh_chunk(
        blocks,
        None,
        &|wx, wy, wz| Cell::new(neighbor_block(wx, wy, wz), FULL_SKY),
        &default_tile,
        &MeshOptions::default(),
    )
}

#[allow(clippy::too_many_arguments)]
fn emit_face(
    mesh: &mut Mesh,
    block: u8,
    face: Face,
    x: i32,
    y: i32,
    z: i32,
    var: f32,
    tint: [f32; 3],
    cell_at: &dyn Fn(i32, i32, i32) -> Cell,
    tile: &dyn Fn(u8, Face) -> Tile,
    options: &MeshOptions,
) {
    let n = face.normal();
    // Tangent axes in x,y,z order, skipping the normal axis — the same
    // order the client's AO walk uses.
    let axes = [[1, 0, 0], [0, 1, 0], [0, 0, 1]];
    let normal_axis = if n[0] != 0 {
        0
    } else if n[1] != 0 {
        1
    } else {
        2
    };
    let tangents: [[i32; 3]; 2] = {
        let mut t = [[0; 3]; 2];
        let mut k = 0;
        for (axis, a) in axes.iter().enumerate() {
            if axis != normal_axis {
                t[k] = *a;
                k += 1;
            }
        }
        t
    };
    let tangent_axis = [
        if tangents[0][0] != 0 {
            0
        } else if tangents[0][1] != 0 {
            1
        } else {
            2
        },
        if tangents[1][0] != 0 {
            0
        } else if tangents[1][1] != 0 {
            1
        } else {
            2
        },
    ];

    let base = [x + n[0], y + n[1], z + n[2]]; // cell in front of the face
    let corners = face.corners();
    let uv_corners = face.uv_corners();
    let tile = tile(block, face);
    let [u0, v0, u1, v1] = tile.rect;
    let shade = face.shade() * var;
    let emissive = if options.emissive {
        emissive_level(block) as f32
    } else {
        0.0
    };

    let face_cell = cell_at(base[0], base[1], base[2]);
    let start = mesh.positions.len() as u32;
    let mut ao_levels = [3u8; 4];
    for (ci, corner) in corners.iter().enumerate() {
        // Sign of this corner along each tangent axis: -1 or +1.
        let off = [
            (corner[0] * 2.0 - 1.0) as i32,
            (corner[1] * 2.0 - 1.0) as i32,
            (corner[2] * 2.0 - 1.0) as i32,
        ];
        let t0 = [
            tangents[0][0] * off[tangent_axis[0]],
            tangents[0][1] * off[tangent_axis[0]],
            tangents[0][2] * off[tangent_axis[0]],
        ];
        let t1 = [
            tangents[1][0] * off[tangent_axis[1]],
            tangents[1][1] * off[tangent_axis[1]],
            tangents[1][2] * off[tangent_axis[1]],
        ];
        let side1 = cell_at(base[0] + t0[0], base[1] + t0[1], base[2] + t0[2]);
        let side2 = cell_at(base[0] + t1[0], base[1] + t1[1], base[2] + t1[2]);
        let corner_cell = cell_at(
            base[0] + t0[0] + t1[0],
            base[1] + t0[1] + t1[1],
            base[2] + t0[2] + t1[2],
        );

        let ao = if options.ao {
            let s1 = ao_occludes(side1.block);
            let s2 = ao_occludes(side2.block);
            let c = ao_occludes(corner_cell.block);
            if s1 && s2 {
                0
            } else {
                3 - s1 as u8 - s2 as u8 - c as u8
            }
        } else {
            3
        };
        ao_levels[ci] = ao;

        // Smooth light: average the face cell with the non-occluding
        // side/corner cells touching this vertex. Occluders are left
        // out so a wall beside the face does not suck light out of it
        // (AO already darkens that corner); the face cell itself is
        // always counted, even if it is e.g. glass or a thornbush.
        let (mut sky, mut blk, mut count) = (
            sky_light(face_cell.light) as f32,
            block_light(face_cell.light) as f32,
            1.0f32,
        );
        if options.smooth_light {
            for cell in [side1, side2, corner_cell] {
                if !ao_occludes(cell.block) {
                    sky += sky_light(cell.light) as f32;
                    blk += block_light(cell.light) as f32;
                    count += 1.0;
                }
            }
        }
        let rgb = if options.legacy_client_light {
            let g = legacy_light_brightness(face_cell.light);
            [g, g, g]
        } else {
            light_rgb(sky / count, (blk / count).max(emissive), options)
        };
        let k = shade * AO_SHADES[ao as usize];
        mesh.positions.push([
            (options.origin[0] + x) as f32 + corner[0],
            (options.origin[1] + y) as f32 + corner[1],
            (options.origin[2] + z) as f32 + corner[2],
        ]);
        mesh.normals.push([n[0] as f32, n[1] as f32, n[2] as f32]);
        mesh.colors.push([
            k * rgb[0] * tint[0],
            k * rgb[1] * tint[1],
            k * rgb[2] * tint[2],
            1.0,
        ]);
        let (u_max, v_max) = uv_corners[ci];
        mesh.uvs
            .push([if u_max { u1 } else { u0 }, if v_max { v1 } else { v0 }]);
        mesh.tile_indices.push(tile.index);
    }

    // Client winding: 0,2,1 / 0,3,2. Optionally flip the diagonal when
    // the other pairing interpolates AO more evenly.
    let flip = options.flip_quad_diagonal
        && (ao_levels[0] as u16 + ao_levels[2] as u16)
            < (ao_levels[1] as u16 + ao_levels[3] as u16);
    if flip {
        mesh.indices.extend_from_slice(&[
            start + 1,
            start + 3,
            start + 2,
            start + 1,
            start,
            start + 3,
        ]);
    } else {
        mesh.indices.extend_from_slice(&[
            start,
            start + 2,
            start + 1,
            start,
            start + 3,
            start + 2,
        ]);
    }
    mesh.quads += 1;
}

#[allow(clippy::too_many_arguments)]
fn emit_plant(
    mesh: &mut Mesh,
    block: u8,
    stage: u8,
    x: i32,
    y: i32,
    z: i32,
    var: f32,
    cell_at: &dyn Fn(i32, i32, i32) -> Cell,
    tile: &dyn Fn(u8, Face) -> Tile,
    options: &MeshOptions,
) {
    let ph = PLANT_HEIGHT[stage as usize];
    let pw = PLANT_HALF_WIDTH[stage as usize];
    let tile = tile(block, Face::Cross);
    let [u0, v0, u1, v1] = tile.rect;
    // Plants are lit by their own cell (kelp sits in water, crops on
    // farmland); no AO, no face shade, normals up — as the client.
    let own = cell_at(x, y, z);
    let rgb = if options.legacy_client_light {
        let g = legacy_light_brightness(own.light);
        [g, g, g]
    } else {
        light_rgb(
            sky_light(own.light) as f32,
            block_light(own.light) as f32,
            options,
        )
    };
    let centre = [
        (options.origin[0] + x) as f32 + 0.5,
        (options.origin[1] + y) as f32,
        (options.origin[2] + z) as f32 + 0.5,
    ];
    // Client vertex colours: dimmer at the base, white at the tips.
    let cols = [[0.9, 0.95, 0.85], [0.9, 0.95, 0.85], [1.0; 3], [1.0; 3]];
    let uvs = [[u0, v1], [u1, v1], [u1, v0], [u0, v0]];
    for diag in [[1.0f32, 1.0], [1.0, -1.0]] {
        // diag.normalized() * pw, as in main.gd.
        let d = [diag[0] * pw / std::f32::consts::SQRT_2, diag[1] * pw / std::f32::consts::SQRT_2];
        let corners = [
            [centre[0] - d[0], centre[1], centre[2] - d[1]],
            [centre[0] + d[0], centre[1], centre[2] + d[1]],
            [centre[0] + d[0], centre[1] + ph, centre[2] + d[1]],
            [centre[0] - d[0], centre[1] + ph, centre[2] - d[1]],
        ];
        let start = mesh.positions.len() as u32;
        for ci in 0..4 {
            mesh.positions.push(corners[ci]);
            mesh.normals.push([0.0, 1.0, 0.0]);
            mesh.colors.push([
                cols[ci][0] * var * rgb[0],
                cols[ci][1] * var * rgb[1],
                cols[ci][2] * var * rgb[2],
                1.0,
            ]);
            mesh.uvs.push(uvs[ci]);
            mesh.tile_indices.push(tile.index);
        }
        // Double-sided, both windings, exactly as the client emits.
        mesh.indices.extend_from_slice(&[
            start,
            start + 2,
            start + 1,
            start,
            start + 3,
            start + 2,
            start,
            start + 1,
            start + 2,
            start,
            start + 2,
            start + 3,
        ]);
        mesh.quads += 1;
    }
}

// ---------------------------------------------------------------------------
// Benchmark helper
// ---------------------------------------------------------------------------

/// Quads a naive mesher would emit: 6 per cube block, 2 per cross
/// plant, 0 for air — the baseline face culling is measured against.
pub fn naive_quad_count(blocks: &[u8]) -> usize {
    blocks
        .iter()
        .map(|&b| {
            if b == AIR {
                0
            } else if is_cross_plant(b) {
                2
            } else {
                6
            }
        })
        .sum()
}

#[derive(Debug, Clone, PartialEq)]
pub struct BenchReport {
    pub label: String,
    pub iterations: u32,
    /// Quads the mesher actually emitted (per mesh).
    pub quads: usize,
    /// Quads a naive per-block mesher would emit, if known.
    pub naive_quads: Option<usize>,
    pub vertices: usize,
    pub triangles: usize,
    pub total: Duration,
    pub per_iter: Duration,
}

impl BenchReport {
    /// Percentage of naive quads culled away, if a baseline is known.
    pub fn culled_percent(&self) -> Option<f64> {
        self.naive_quads
            .filter(|&n| n > 0)
            .map(|n| 100.0 * (1.0 - self.quads as f64 / n as f64))
    }
}

impl fmt::Display for BenchReport {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            f,
            "{}: {} quads ({} verts, {} tris)",
            self.label, self.quads, self.vertices, self.triangles
        )?;
        if let (Some(naive), Some(pct)) = (self.naive_quads, self.culled_percent()) {
            write!(f, ", naive {naive} quads, {pct:.1}% culled")?;
        }
        write!(
            f,
            ", {:.3} ms/mesh over {} iters",
            self.per_iter.as_secs_f64() * 1000.0,
            self.iterations
        )
    }
}

/// Time `iterations` runs of a meshing closure (after one warm-up run)
/// and report quad/vertex counts from the last mesh produced.
pub fn benchmark<F: FnMut() -> Mesh>(label: &str, iterations: u32, mut f: F) -> BenchReport {
    let iterations = iterations.max(1);
    let _ = std::hint::black_box(f()); // warm-up: caches, allocator
    let start = Instant::now();
    let mut mesh = Mesh::default();
    for _ in 0..iterations {
        mesh = std::hint::black_box(f());
    }
    let total = start.elapsed();
    BenchReport {
        label: label.to_string(),
        iterations,
        quads: mesh.quads,
        naive_quads: None,
        vertices: mesh.vertex_count(),
        triangles: mesh.triangle_count(),
        total,
        per_iter: total / iterations,
    }
}

/// Benchmark [`mesh_chunk`] on a chunk, with the naive quad baseline
/// filled in for comparison.
pub fn benchmark_chunk(
    label: &str,
    iterations: u32,
    blocks: &[u8],
    light: Option<&[u8]>,
    neighbor: &dyn Fn(i32, i32, i32) -> Cell,
    tile: &dyn Fn(u8, Face) -> Tile,
    options: &MeshOptions,
) -> BenchReport {
    let mut report = benchmark(label, iterations, || {
        mesh_chunk(blocks, light, neighbor, tile, options)
    });
    report.naive_quads = Some(naive_quad_count(blocks));
    report
}

/// Run two meshing closures head-to-head (e.g. AO on vs off, smooth
/// light vs flat) and return both reports for quad/time comparison.
pub fn benchmark_compare<A: FnMut() -> Mesh, B: FnMut() -> Mesh>(
    label_a: &str,
    mut a: A,
    label_b: &str,
    mut b: B,
    iterations: u32,
) -> (BenchReport, BenchReport) {
    (
        benchmark(label_a, iterations, &mut a),
        benchmark(label_b, iterations, &mut b),
    )
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;

    fn empty() -> Vec<u8> {
        vec![AIR; VOLUME]
    }

    fn put(blocks: &mut [u8], x: usize, y: usize, z: usize, block: u8) {
        blocks[idx(x, y, z)] = block;
    }

    /// Options with variation off so colours are exact.
    fn exact() -> MeshOptions {
        MeshOptions {
            variation: false,
            ..Default::default()
        }
    }

    fn mesh(blocks: &[u8]) -> Mesh {
        mesh_chunk(
            blocks,
            None,
            &|_, _, _| Cell::air(),
            &default_tile,
            &exact(),
        )
    }

    fn approx(a: f32, b: f32) -> bool {
        (a - b).abs() < 1e-5
    }

    #[test]
    fn single_cube_six_quads() {
        let mut blocks = empty();
        put(&mut blocks, 8, 8, 8, STONE);
        let m = mesh(&blocks);
        assert_eq!(m.quads, 6);
        assert_eq!(m.vertex_count(), 24);
        assert_eq!(m.indices.len(), 36);
        assert_eq!(m.triangle_count(), 12);
        assert_eq!(m.normals.len(), 24);
        assert_eq!(m.colors.len(), 24);
        assert_eq!(m.uvs.len(), 24);
        assert_eq!(m.tile_indices.len(), 24);
        assert!(m.tile_indices.iter().all(|&t| t == STONE as u32));
        // Every normal axis appears, top face is unshaded white in daylight.
        for face in Face::CUBE {
            let n = face.normal();
            assert!(m
                .normals
                .iter()
                .any(|v| *v == [n[0] as f32, n[1] as f32, n[2] as f32]));
        }
        let top: Vec<_> = m
            .normals
            .iter()
            .zip(&m.colors)
            .filter(|(n, _)| **n == [0.0, 1.0, 0.0])
            .map(|(_, c)| *c)
            .collect();
        assert_eq!(top.len(), 4);
        assert!(top.iter().all(|c| approx(c[0], 1.0) && approx(c[3], 1.0)));
        // Bottom face carries the 0.45 shade.
        assert!(m
            .normals
            .iter()
            .zip(&m.colors)
            .filter(|(n, _)| **n == [0.0, -1.0, 0.0])
            .all(|(_, c)| approx(c[0], 0.45)));
        // Positions span exactly the unit cube at (8,8,8).
        for axis in 0..3 {
            let lo = m.positions.iter().map(|p| p[axis]).fold(f32::MAX, f32::min);
            let hi = m.positions.iter().map(|p| p[axis]).fold(f32::MIN, f32::max);
            assert!(approx(lo, 8.0) && approx(hi, 9.0));
        }
        assert_eq!(naive_quad_count(&blocks), 6);
        assert!(mesh(&empty()).is_empty());
    }

    #[test]
    fn tile_callback_rect_and_index() {
        let mut blocks = empty();
        put(&mut blocks, 0, 0, 0, GRASS);
        let m = mesh_chunk(
            &blocks,
            None,
            &|_, _, _| Cell::air(),
            &|block, face| {
                assert_eq!(block, GRASS);
                // Top vs side tiles, like the client's [top, bottom, side].
                match face {
                    Face::PosY => Tile::new(7, [0.25, 0.5, 0.5, 0.75]),
                    _ => Tile::new(3, [0.0, 0.0, 0.25, 0.25]),
                }
            },
            &exact(),
        );
        let top_uvs: Vec<_> = m
            .normals
            .iter()
            .zip(&m.uvs)
            .zip(&m.tile_indices)
            .filter(|((n, _), _)| **n == [0.0, 1.0, 0.0])
            .map(|((_, uv), t)| (*uv, *t))
            .collect();
        assert_eq!(top_uvs.len(), 4);
        assert!(top_uvs.iter().all(|(_, t)| *t == 7));
        assert!(top_uvs
            .iter()
            .all(|(uv, _)| (0.25..=0.5).contains(&uv[0]) && (0.5..=0.75).contains(&uv[1])));
        // All four rect corners are used on the top face.
        for corner in [[0.25, 0.5], [0.25, 0.75], [0.5, 0.5], [0.5, 0.75]] {
            assert!(top_uvs.iter().any(|(uv, _)| *uv == corner));
        }
    }

    #[test]
    fn adjacent_cubes_cull_shared_faces() {
        let mut blocks = empty();
        put(&mut blocks, 8, 8, 8, STONE);
        put(&mut blocks, 9, 8, 8, STONE);
        let m = mesh(&blocks);
        assert_eq!(m.quads, 10); // 6 + 6 - 2 shared
        assert_eq!(m.vertex_count(), 40);
        assert_eq!(naive_quad_count(&blocks), 12);
    }

    #[test]
    fn neighbour_callback_culls_border_faces() {
        let mut blocks = empty();
        put(&mut blocks, 0, 8, 8, STONE);
        // Solid world to the -x side: that face is culled.
        let m = mesh_chunk(
            &blocks,
            None,
            &|wx, _, _| {
                if wx < 32 { // west of this chunk (origin x=32)
                    Cell::opaque()
                } else {
                    Cell::air()
                }
            },
            &default_tile,
            &MeshOptions {
                origin: [32, 0, -16],
                ..exact()
            },
        );
        assert_eq!(m.quads, 5);
        // Origin shifts positions into world space.
        let lo_x = m.positions.iter().map(|p| p[0]).fold(f32::MAX, f32::min);
        assert!(approx(lo_x, 32.0));
        // Same cube with open neighbours: all six faces.
        assert_eq!(mesh(&blocks).quads, 6);
    }

    #[test]
    fn ao_darkens_occluded_corner() {
        let mut blocks = empty();
        put(&mut blocks, 8, 8, 8, STONE);
        // Two side occluders above the +x+z top corner: AO level 0.
        put(&mut blocks, 9, 9, 8, STONE);
        put(&mut blocks, 8, 9, 9, STONE);
        let m = mesh(&blocks);
        let top_corner = |x: f32, z: f32| {
            m.positions
                .iter()
                .zip(&m.normals)
                .zip(&m.colors)
                .find(|((p, n), _)| {
                    **n == [0.0, 1.0, 0.0] && approx(p[0], x) && approx(p[1], 9.0) && approx(p[2], z)
                })
                .map(|(_, c)| c[0])
                .expect("top vertex")
        };
        assert!(approx(top_corner(9.0, 9.0), 0.55)); // both sides blocked
        assert!(approx(top_corner(8.0, 8.0), 1.0)); // open corner
        // One side occluder only: level 2, shade 0.87.
        let mut blocks = empty();
        put(&mut blocks, 8, 8, 8, STONE);
        put(&mut blocks, 9, 9, 8, STONE);
        let m = mesh(&blocks);
        let c = m
            .positions
            .iter()
            .zip(&m.normals)
            .zip(&m.colors)
            .find(|((p, n), _)| {
                **n == [0.0, 1.0, 0.0] && approx(p[0], 9.0) && approx(p[1], 9.0) && approx(p[2], 9.0)
            })
            .map(|(_, c)| c[0])
            .unwrap();
        assert!(approx(c, 0.87));
        // AO off: no darkening.
        let m = mesh_chunk(
            &blocks,
            None,
            &|_, _, _| Cell::air(),
            &default_tile,
            &MeshOptions {
                ao: false,
                ..exact()
            },
        );
        assert!(m
            .normals
            .iter()
            .zip(&m.colors)
            .filter(|(n, _)| **n == [0.0, 1.0, 0.0])
            .all(|(_, c)| approx(c[0], 1.0)));
    }

    #[test]
    fn packed_light_and_smooth_sampling() {
        assert_eq!(sky_light(pack_light(15, 3)), 15);
        assert_eq!(block_light(pack_light(15, 3)), 3);
        assert_eq!(pack_light(0x1F, 0x2A), 0xFA); // masked to nibbles

        let mut blocks = empty();
        put(&mut blocks, 8, 8, 8, STONE);
        let top_r = |m: &Mesh| {
            m.normals
                .iter()
                .zip(&m.colors)
                .filter(|(n, _)| **n == [0.0, 1.0, 0.0])
                .map(|(_, c)| c[0])
                .fold(f32::MIN, f32::max)
        };
        // Total darkness: ambient floor only.
        let dark = vec![0u8; VOLUME];
        let m = mesh_chunk(
            &blocks,
            Some(&dark),
            &|_, _, _| Cell::new(AIR, 0),
            &default_tile,
            &exact(),
        );
        assert!(approx(top_r(&m), 0.05));
        // Warm block light at full level: r=1, g=0.85, b=0.60 on top.
        let torch = vec![pack_light(0, 15); VOLUME];
        let m = mesh_chunk(
            &blocks,
            Some(&torch),
            &|_, _, _| Cell::new(AIR, pack_light(0, 15)),
            &default_tile,
            &exact(),
        );
        let top = m
            .normals
            .iter()
            .zip(&m.colors)
            .find(|(n, _)| **n == [0.0, 1.0, 0.0])
            .map(|(_, c)| *c)
            .unwrap();
        assert!(approx(top[0], 1.0) && approx(top[1], 0.85) && approx(top[2], 0.60));
        // One lit cell above the cube: flat sampling reads it at full
        // strength, smooth sampling averages it with dark neighbours.
        let mut spot = vec![0u8; VOLUME];
        spot[idx(8, 9, 8)] = pack_light(15, 0);
        let flat = mesh_chunk(
            &blocks,
            Some(&spot),
            &|_, _, _| Cell::new(AIR, 0),
            &default_tile,
            &MeshOptions {
                smooth_light: false,
                ..exact()
            },
        );
        let smooth = mesh_chunk(
            &blocks,
            Some(&spot),
            &|_, _, _| Cell::new(AIR, 0),
            &default_tile,
            &exact(),
        );
        assert!(approx(top_r(&flat), 1.0));
        assert!(top_r(&smooth) > 0.05 && top_r(&smooth) < 1.0);
        // Emissive lava glows in darkness; ordinary stone does not.
        let mut lava = empty();
        put(&mut lava, 8, 8, 8, LAVA);
        let m = mesh_chunk(
            &lava,
            Some(&dark),
            &|_, _, _| Cell::new(AIR, 0),
            &default_tile,
            &exact(),
        );
        assert!(approx(top_r(&m), 1.0));
    }

    #[test]
    fn transparency_rules_match_client() {
        // Predicate level.
        assert!(face_visible(STONE, AIR));
        assert!(face_visible(STONE, GLASS));
        assert!(!face_visible(GLASS, STONE));
        assert!(!face_visible(GLASS, GLASS));
        assert!(!face_visible(WATER, WATER));
        assert!(face_visible(WATER, LAVA));
        assert!(face_visible(LAVA, WATER));
        assert!(face_visible(STONE, CROP_BASE));
        assert!(face_visible(STONE, THORNBUSH));
        assert!(face_visible(WATER, KELP));
        assert!(!face_visible(STONE, STONE));
        // Dyed glass culls like opaque, as in main.gd.
        assert!(!face_visible(STONE, DYED_BASE + 32));
        // AO occluders: thornbush yes, crops/water/glass/kelp no.
        assert!(ao_occludes(THORNBUSH));
        assert!(!ao_occludes(CROP_BASE));
        assert!(!ao_occludes(WATER) && !ao_occludes(GLASS) && !ao_occludes(KELP));

        let pair = |a: u8, b: u8| {
            let mut blocks = empty();
            put(&mut blocks, 8, 8, 8, a);
            put(&mut blocks, 9, 8, 8, b);
            mesh(&blocks).quads
        };
        assert_eq!(pair(STONE, GLASS), 11); // stone shows face, glass hides
        assert_eq!(pair(GLASS, GLASS), 10); // shared faces hidden
        assert_eq!(pair(WATER, WATER), 10);
        assert_eq!(pair(WATER, LAVA), 12); // both interface faces drawn
        assert_eq!(pair(STONE, STONE), 10);
    }

    #[test]
    fn plants_are_cross_quads() {
        for (block, height) in [
            (CROP_BASE, 0.35),     // stage 0
            (CROP_BASE + 2, 0.95), // stage 2
            (THORNBUSH, 0.95),
            (KELP, 0.95),
        ] {
            let mut blocks = empty();
            put(&mut blocks, 8, 8, 8, block);
            let m = mesh(&blocks);
            assert_eq!(m.quads, 2, "block {block}");
            assert_eq!(m.vertex_count(), 8);
            assert_eq!(m.indices.len(), 24); // double-sided
            assert!(m.normals.iter().all(|n| *n == [0.0, 1.0, 0.0]));
            let hi_y = m.positions.iter().map(|p| p[1]).fold(f32::MIN, f32::max);
            let lo_y = m.positions.iter().map(|p| p[1]).fold(f32::MAX, f32::min);
            assert!(approx(lo_y, 8.0) && approx(hi_y, 8.0 + height));
            // Cross stays inside the cell footprint.
            assert!(m
                .positions
                .iter()
                .all(|p| (8.0..=9.0).contains(&p[0]) && (8.0..=9.0).contains(&p[2])));
            assert_eq!(naive_quad_count(&blocks), 2);
        }
        // Stone against a crop still draws the shared face.
        let mut blocks = empty();
        put(&mut blocks, 8, 8, 8, STONE);
        put(&mut blocks, 9, 8, 8, CROP_BASE + 2);
        assert_eq!(mesh(&blocks).quads, 6 + 2);
        // Water against kelp: water cube plus kelp cross.
        let mut blocks = empty();
        put(&mut blocks, 8, 8, 8, WATER);
        put(&mut blocks, 9, 8, 8, KELP);
        assert_eq!(mesh(&blocks).quads, 6 + 2);
    }

    #[test]
    fn tile_keys_fold_id_families() {
        assert_eq!(tile_key(STONE), TileKey::Block(STONE));
        assert_eq!(tile_key(VARIANT_BASE), TileKey::Block(PLANKS)); // pine plank stairs
        assert_eq!(tile_key(VARIANT_BASE + 9), TileKey::Block(78)); // dark plank
        assert_eq!(tile_key(VARIANT_BASE + 2 * 9 + 1), TileKey::Block(STONE));
        assert_eq!(
            tile_key(DYED_BASE + 32 + 5),
            TileKey::Dyed {
                kind: 2,
                colour: 5
            }
        );
        assert_eq!(
            tile_key(STONE_FAMILY_BASE),
            TileKey::StoneFamily {
                bricks: false,
                finish: 0
            }
        );
        assert_eq!(
            tile_key(STONE_FAMILY_BASE + 7),
            TileKey::StoneFamily {
                bricks: true,
                finish: 3
            }
        );
        assert_eq!(tile_key(SIGN_BLOCK), TileKey::Block(PLANKS));
        // Dyed tint lands in the vertex colour (red wool: 0.80,0.20,0.20).
        let mut blocks = empty();
        put(&mut blocks, 8, 8, 8, DYED_BASE + 14);
        let m = mesh(&blocks);
        let top = m
            .normals
            .iter()
            .zip(&m.colors)
            .find(|(n, _)| **n == [0.0, 1.0, 0.0])
            .map(|(_, c)| *c)
            .unwrap();
        assert!(approx(top[0], 0.80) && approx(top[1], 0.20) && approx(top[2], 0.20));
    }

    #[test]
    fn benchmark_reports_quads_and_time() {
        // Solid lower half: heavy culling versus the naive baseline.
        let mut blocks = empty();
        for y in 0..32 {
            for z in 0..SIZE_Z {
                for x in 0..SIZE_X {
                    put(&mut blocks, x, y, z, STONE);
                }
            }
        }
        let report = benchmark_chunk(
            "half-solid",
            20,
            &blocks,
            None,
            &|_, _, _| Cell::air(),
            &default_tile,
            &MeshOptions::default(),
        );
        println!("{report}");
        assert_eq!(report.naive_quads, Some(32 * 256 * 6));
        // Surface only: top 256 + four sides 32*16 each + bottom 256
        // (neighbour below is air in this harness).
        assert_eq!(report.quads, 256 + 4 * 32 * 16 + 256);
        assert!(report.culled_percent().unwrap() > 90.0);
        assert_eq!(report.vertices, report.quads * 4);
        assert!(report.per_iter > Duration::ZERO);

        let (ao, flat) = benchmark_compare(
            "ao+smooth",
            || mesh_chunk(&blocks, None, &|_, _, _| Cell::air(), &default_tile, &MeshOptions::default()),
            "flat",
            || {
                mesh_chunk(
                    &blocks,
                    None,
                    &|_, _, _| Cell::air(),
                    &default_tile,
                    &MeshOptions {
                        ao: false,
                        smooth_light: false,
                        ..Default::default()
                    },
                )
            },
            20,
        );
        println!("{ao}\n{flat}");
        assert_eq!(ao.quads, flat.quads); // same geometry, different shading cost
    }

    #[test]
    fn legacy_client_light_matches_gdscript_curve() {
        // Values from main.gd light_brightness: 0.16 floor, full sky
        // combines to round(15*0.92)=14 (not 15), block 15 wins.
        assert!(approx(legacy_light_brightness(0), 0.16));
        assert!(approx(
            legacy_light_brightness(pack_light(15, 0)),
            0.16 + 0.84 * (14.0f32 / 15.0).powf(1.35)
        ));
        assert!(approx(legacy_light_brightness(pack_light(0, 15)), 1.0));
        // A lone stone cube in full sky: top face gray = curve(240),
        // bottom = 0.45 * curve, no warm tint (r == g == b).
        let mut blocks = empty();
        put(&mut blocks, 8, 8, 8, STONE);
        let light = vec![pack_light(15, 0); VOLUME];
        let m = mesh_chunk(
            &blocks,
            Some(&light),
            &|_, _, _| Cell::new(AIR, pack_light(15, 0)),
            &default_tile,
            &MeshOptions {
                variation: false,
                legacy_client_light: true,
                ..Default::default()
            },
        );
        let g = legacy_light_brightness(pack_light(15, 0));
        for (normal, color) in m.normals.iter().zip(&m.colors) {
            assert!(approx(color[0], color[1]) && approx(color[1], color[2]));
            let shade = match *normal {
                [0.0, 1.0, 0.0] => 1.0,
                [0.0, -1.0, 0.0] => 0.45,
                [_, 0.0, 0.0] => 0.72,
                _ => 0.86,
            };
            assert!(approx(color[0], shade * g), "{normal:?} {color:?}");
        }
    }
}
