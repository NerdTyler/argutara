//! World simulation spec: deterministic biomes/terrain/caves/chasms/ores,
//! face-culled meshing data, and the edit-save format.
//!
//! The Godot client mirrors this exact integer-hash algorithm in
//! GDScript; this module is the authoritative spec (same seed, same
//! biomes, heights, caves, ores on both sides). The gdext bridge calls
//! height_at/biome_at directly when present.

use std::collections::BTreeMap;

pub const WORLD_SEED: i64 = 20_261_218;
/// Active world seed (Tyler bug: bridge ignored per-world seed,
/// every world generated identical terrain). Set via set_seed.
pub static ACTIVE_SEED: std::sync::atomic::AtomicI64 =
    std::sync::atomic::AtomicI64::new(WORLD_SEED);
pub fn set_seed(seed: i64) {
    ACTIVE_SEED.store(seed, std::sync::atomic::Ordering::Relaxed);
}
pub fn active_seed() -> i64 {
    ACTIVE_SEED.load(std::sync::atomic::Ordering::Relaxed)
}
pub const CHUNK_SIZE: i32 = 16;
pub const WORLD_HEIGHT: i32 = 64;

pub const BLOCK_AIR: u8 = 0;
pub const BLOCK_GRASS: u8 = 1;
pub const BLOCK_DIRT: u8 = 2;
pub const BLOCK_STONE: u8 = 3;
pub const BLOCK_LOG: u8 = 4;
pub const BLOCK_LEAVES: u8 = 5;
pub const BLOCK_SAND: u8 = 6;
pub const BLOCK_PLANKS: u8 = 7;
pub const BLOCK_EMBER: u8 = 8;
pub const BLOCK_COBBLE: u8 = 9;
pub const BLOCK_WORKBENCH: u8 = 10;
pub const BLOCK_FURNACE: u8 = 11;
// Slice 4 worldgen blocks.
pub const BLOCK_SNOW: u8 = 12;
pub const BLOCK_MUD: u8 = 13;
pub const BLOCK_ASHEN_CLAY: u8 = 14;
pub const BLOCK_GRAVEL: u8 = 15;
pub const BLOCK_DARK_LOG: u8 = 16;
pub const BLOCK_DARK_LEAVES: u8 = 17;
pub const BLOCK_THORNBUSH: u8 = 18;
pub const BLOCK_COAL_ORE: u8 = 19;
pub const BLOCK_COPPER_ORE: u8 = 20;
pub const BLOCK_IRON_ORE: u8 = 21;
pub const BLOCK_GOLD_ORE: u8 = 22;
pub const BLOCK_STARGLASS_ORE: u8 = 23;
pub const BLOCK_BEDROCK: u8 = 24;
pub const BLOCK_FROSTSTONE: u8 = 25;
pub const BLOCK_ASHSTONE: u8 = 26;
pub const BLOCK_MOSSSTONE: u8 = 27;
pub const BLOCK_GRAVESLATE: u8 = 28;
pub const BLOCK_OAK_LOG: u8 = 29;
pub const BLOCK_OAK_LEAVES: u8 = 30;
pub const BLOCK_SNOW_LEAVES: u8 = 31;
pub const BLOCK_FARMLAND: u8 = 32;
pub const BLOCK_BLIGHTED_SOIL: u8 = 33;
pub const BLOCK_WARD_CIRCLE: u8 = 34;
pub const BLOCK_SHRINE: u8 = 35;
pub const BLOCK_INFUSION_ALTAR: u8 = 36;
pub const BLOCK_CONSEC_GROUND: u8 = 37;
pub const CROP_BASE: u8 = 40; // + species*3 + stage, 11 species
pub const CROP_SPECIES: usize = 11;
pub const BLOCK_CHEST: u8 = 73;
pub const BLOCK_STONE_BRICKS: u8 = 74;
pub const BLOCK_MOSSY_BRICKS: u8 = 75;
pub const BLOCK_GLASS: u8 = 76;
pub const BLOCK_LANTERN: u8 = 77;
pub const BLOCK_DARK_PLANKS: u8 = 78;
pub const BLOCK_PATH: u8 = 79;
pub const BLOCK_SPAWNER: u8 = 80;
pub const BLOCK_BED: u8 = 81;
pub const BLOCK_BOOKSHELF: u8 = 82;
pub const BLOCK_FENCE: u8 = 83;
pub const BLOCK_GENERATOR: u8 = 84;
pub const BLOCK_CONDUIT: u8 = 85;
pub const BLOCK_HARVESTER: u8 = 86;
pub const BLOCK_MINER: u8 = 87;
pub const BLOCK_PROCESSOR: u8 = 88;
pub const BLOCK_GENETICS_LAB: u8 = 89;
pub const BLOCK_TURRET: u8 = 90;
pub const BLOCK_CONVEYOR: u8 = 91;
pub const BLOCK_SCRUBBER: u8 = 92;
pub const BLOCK_STEAM_ENGINE: u8 = 93;
pub const BLOCK_CONTAINMENT: u8 = 94;
pub const BLOCK_WATER: u8 = 95;
pub const BLOCK_LAVA: u8 = 96;
pub const BLOCK_ICE: u8 = 97;
pub const BLOCK_KELP: u8 = 98;
pub const BLOCK_CORAL: u8 = 99;
pub const SEA_LEVEL: i32 = 23;
pub const MAX_BLOCK: u8 = 254; // variants/dyed/family/sign

/// Wild plant biome affinity per species (mirrors CROPS in main.gd).
pub const CROP_BIOMES: [&[i32]; CROP_SPECIES] = [
    &[BIOME_PLAINS, BIOME_PINE],
    &[BIOME_PLAINS, BIOME_PINE],
    &[BIOME_PINE, BIOME_PLAINS],
    &[BIOME_PLAINS, BIOME_SWAMP],
    &[BIOME_DARKWOOD, BIOME_SWAMP],
    &[BIOME_PLAINS, BIOME_PINE],
    &[BIOME_DARKWOOD, BIOME_SWAMP],
    &[BIOME_TUNDRA, BIOME_DARKWOOD],
    &[BIOME_SWAMP, BIOME_DARKWOOD],
    &[BIOME_DARKWOOD, BIOME_SWAMP],
    &[BIOME_DESERT],
];

pub fn wild_plant_at(x: i32, z: i32) -> Option<usize> {
    if hash2(x as i64, z as i64, 701) < 0.985 {
        return None;
    }
    let biome = biome_at(x, z);
    let candidates: Vec<usize> = (0..CROP_SPECIES)
        .filter(|&i| CROP_BIOMES[i].contains(&biome))
        .collect();
    if candidates.is_empty() {
        return None;
    }
    Some(candidates[(hash2(x as i64, z as i64, 702) * candidates.len() as f64) as usize % candidates.len()])
}

// Biomes (Slice 4): temperature/moisture noise.
pub const BIOME_PINE: i32 = 0;
pub const BIOME_PLAINS: i32 = 1;
pub const BIOME_DESERT: i32 = 2;
pub const BIOME_TUNDRA: i32 = 3;
pub const BIOME_SWAMP: i32 = 4;
pub const BIOME_DARKWOOD: i32 = 5;

pub fn biome_name(biome: i32) -> &'static str {
    match biome {
        BIOME_PLAINS => "Steppe Plains",
        BIOME_DESERT => "Ashland Badlands",
        BIOME_TUNDRA => "Snow Tundra",
        BIOME_SWAMP => "Grave Swamp",
        BIOME_DARKWOOD => "Darkwood",
        _ => "Pine Forest",
    }
}

/// Integer hash shared bit-for-bit with the GDScript client. [0, 1).
pub fn hash2(x: i64, z: i64, salt: i64) -> f64 {
    let mut h = (active_seed() as u64)
        ^ (x as u64).wrapping_mul(6_364_136_223_846_793_005)
        ^ (z as u64).wrapping_mul(1_442_695_040_888_963_407)
        ^ (salt as u64).wrapping_mul(2_685_821_657_736_338_717);
    h = h.wrapping_mul(6_364_136_223_846_793_005);
    h ^= h >> 29;
    h = h.wrapping_mul(1_442_695_040_888_963_407);
    h ^= h >> 32;
    (h & 0xFF_FFFF) as f64 / 16_777_216.0
}

pub fn hash3(x: i64, y: i64, z: i64, salt: i64) -> f64 {
    let mut h = (active_seed() as u64)
        ^ (x as u64).wrapping_mul(6_364_136_223_846_793_005)
        ^ (y as u64).wrapping_mul(2_862_933_555_777_941_757)
        ^ (z as u64).wrapping_mul(1_442_695_040_888_963_407)
        ^ (salt as u64).wrapping_mul(2_685_821_657_736_338_717);
    h = h.wrapping_mul(6_364_136_223_846_793_005);
    h ^= h >> 29;
    h = h.wrapping_mul(1_442_695_040_888_963_407);
    h ^= h >> 32;
    (h & 0xFF_FFFF) as f64 / 16_777_216.0
}

fn value_noise(x: i32, z: i32, scale: f64, salt: i64) -> f64 {
    let gx = x as f64 / scale;
    let gz = z as f64 / scale;
    let xi = gx.floor() as i64;
    let zi = gz.floor() as i64;
    let xf = gx - xi as f64;
    let zf = gz - zi as f64;
    let u = xf * xf * (3.0 - 2.0 * xf);
    let v = zf * zf * (3.0 - 2.0 * zf);
    let a = hash2(xi, zi, salt);
    let b = hash2(xi + 1, zi, salt);
    let c = hash2(xi, zi + 1, salt);
    let d = hash2(xi + 1, zi + 1, salt);
    a + (b - a) * u + (c - a) * v + (a - b - c + d) * u * v
}

fn noise3(x: i32, y: i32, z: i32, scale: f64, salt: i64) -> f64 {
    let (gx, gy, gz) = (x as f64 / scale, y as f64 / scale, z as f64 / scale);
    let (xi, yi, zi) = (gx.floor() as i64, gy.floor() as i64, gz.floor() as i64);
    let (xf, yf, zf) = (gx - xi as f64, gy - yi as f64, gz - zi as f64);
    let u = xf * xf * (3.0 - 2.0 * xf);
    let v = yf * yf * (3.0 - 2.0 * yf);
    let w = zf * zf * (3.0 - 2.0 * zf);
    let c = |dx: i64, dy: i64, dz: i64| hash3(xi + dx, yi + dy, zi + dz, salt);
    let x00 = c(0, 0, 0) + (c(1, 0, 0) - c(0, 0, 0)) * u;
    let x10 = c(0, 1, 0) + (c(1, 1, 0) - c(0, 1, 0)) * u;
    let x01 = c(0, 0, 1) + (c(1, 0, 1) - c(0, 0, 1)) * u;
    let x11 = c(0, 1, 1) + (c(1, 1, 1) - c(0, 1, 1)) * u;
    let y0 = x00 + (x10 - x00) * v;
    let y1 = x01 + (x11 - x01) * v;
    y0 + (y1 - y0) * w
}

pub fn temperature_at(x: i32, z: i32) -> f64 {
    value_noise(x, z, 96.0, 201)
}

pub fn moisture_at(x: i32, z: i32) -> f64 {
    value_noise(x, z, 80.0, 202)
}

pub fn biome_at(x: i32, z: i32) -> i32 {
    if (x - 8) * (x - 8) + (z - 8) * (z - 8) < 28 * 28 {
        return BIOME_PINE;
    }
    let temp = temperature_at(x, z);
    let moist = moisture_at(x, z);
    if temp < 0.30 {
        BIOME_TUNDRA
    } else if temp > 0.70 && moist < 0.45 {
        BIOME_DESERT
    } else if moist > 0.74 && temp > 0.35 && temp < 0.68 {
        BIOME_SWAMP
    } else if moist > 0.60 && temp > 0.42 && temp < 0.72 {
        BIOME_DARKWOOD
    } else if moist < 0.38 && temp > 0.38 && temp < 0.72 {
        BIOME_PLAINS
    } else {
        BIOME_PINE
    }
}

pub fn chasm_depth(x: i32, z: i32) -> f64 {
    if (x - 8) * (x - 8) + (z - 8) * (z - 8) < 24 * 24 {
        return 0.0;
    }
    let line = (value_noise(x, z, 42.0, 401) - 0.5).abs();
    let segment = value_noise(x, z, 90.0, 402);
    if segment < 0.62 || line > 0.012 {
        return 0.0; // chasms are rare (Tyler tuning)
    }
    (1.0 - line / 0.012) * 13.0 * segment
}

/// Terrain surface height (top solid block y) for a world column.
pub fn height_at(x: i32, z: i32) -> i32 {
    let n = 0.65 * value_noise(x, z, 28.0, 1) + 0.35 * value_noise(x, z, 9.0, 2);
    let mut h = 20.0 + n * 20.0;
    match biome_at(x, z) {
        BIOME_PLAINS => h = h + (29.0 - h) * 0.55,
        BIOME_SWAMP => h = h + (25.0 - h) * 0.7,
        BIOME_DESERT => h += value_noise(x, z, 14.0, 203) * 5.0 - 2.0,
        BIOME_TUNDRA => h += 2.0,
        BIOME_DARKWOOD => h -= 2.0,
        _ => {}
    }
    let ridge = value_noise(x, z, 64.0, 204);
    if ridge > 0.72 {
        h += (ridge - 0.72) * 64.0;
    }
    h -= chasm_depth(x, z);
    (h as i32).clamp(8, WORLD_HEIGHT - 10)
}

pub fn is_cave(x: i32, y: i32, z: i32, surface_h: i32) -> bool {
    // Solid stone cap under the surface (Tyler tuning): rare
    // entrances shaft through, tunnels widen with depth,
    // caverns only deep. Mirrors main.gd is_cave exactly.
    if y <= 2 || y > surface_h {
        return false;
    }
    let depth = surface_h - y;
    let tunnel = (noise3(x, y, z, 7.0, 501) - 0.5).abs();
    let entrance = value_noise(x, z, 20.0, 503) > 0.92;
    if depth < 6 {
        return entrance && tunnel < 0.05;
    }
    let tunnel_thr = 0.02 + 0.035 * ((depth - 6) as f64 / 12.0).clamp(0.0, 1.0);
    if tunnel < tunnel_thr {
        return true;
    }
    depth >= 12 && noise3(x, y, z, 13.0, 502) > 0.83
}

pub fn biome_stone(biome: i32, y: i32) -> u8 {
    if y < 14 {
        return BLOCK_GRAVESLATE;
    }
    match biome {
        BIOME_TUNDRA => BLOCK_FROSTSTONE,
        BIOME_DESERT => BLOCK_ASHSTONE,
        BIOME_SWAMP | BIOME_DARKWOOD => BLOCK_MOSSSTONE,
        _ => BLOCK_STONE,
    }
}

fn ore_score(x: i32, y: i32, z: i32, salt: i64) -> f64 {
    let cell = hash3(
        x.div_euclid(2) as i64,
        y.div_euclid(2) as i64,
        z.div_euclid(2) as i64,
        salt,
    );
    0.65 * cell + 0.35 * hash3(x as i64, y as i64, z as i64, salt + 50)
}

pub fn ore_at(x: i32, y: i32, z: i32, surface_h: i32) -> u8 {
    if y > surface_h - 4 {
        return BLOCK_STONE;
    }
    let biome = biome_at(x, z);
    if hash3(x as i64, y as i64, z as i64, 600) < 0.90 {
        return BLOCK_STONE;
    }
    if y < 15 && ore_score(x, y, z, 605) > if biome == BIOME_TUNDRA { 0.890 } else { 0.910 } {
        return BLOCK_STARGLASS_ORE;
    }
    if y < 12 && ore_score(x, y, z, 606) > if biome == BIOME_DESERT { 0.910 } else { 0.920 } {
        return BLOCK_EMBER;
    }
    if y < 20 && ore_score(x, y, z, 604) > if biome == BIOME_DESERT { 0.870 } else { 0.890 } {
        return BLOCK_GOLD_ORE;
    }
    if y < 30
        && ore_score(x, y, z, 603)
            > if biome == BIOME_DARKWOOD || biome == BIOME_PINE { 0.840 } else { 0.860 }
    {
        return BLOCK_IRON_ORE;
    }
    if y < 36 && ore_score(x, y, z, 602) > if biome == BIOME_PLAINS { 0.820 } else { 0.840 } {
        return BLOCK_COPPER_ORE;
    }
    if ore_score(x, y, z, 601) > 0.800 {
        return BLOCK_COAL_ORE;
    }
    if ore_score(x, y, z, 607) > 0.850 {
        return BLOCK_GRAVEL;
    }
    BLOCK_STONE
}

pub fn is_tree_column(x: i32, z: i32) -> bool {
    if (x - 8).abs() <= 7 && (z - 8).abs() <= 7 {
        return false;
    }
    if chasm_depth(x, z) > 3.0 {
        return false;
    }
    let density = match biome_at(x, z) {
        BIOME_DARKWOOD => 0.988,
        BIOME_SWAMP => 0.994,
        BIOME_PLAINS => 0.997,
        BIOME_TUNDRA => 0.995,
        BIOME_DESERT => 0.994,
        _ => 0.992,
    };
    hash2(x as i64, z as i64, 77) > density
}

fn trunk_height(x: i32, z: i32, dark: bool) -> i32 {
    if dark {
        5 + (hash2(x as i64, z as i64, 78) * 3.0) as i32
    } else {
        4 + (hash2(x as i64, z as i64, 78) * 2.0) as i32
    }
}

/// Generate one chunk's block data: index (y*16 + z)*16 + x.
pub fn generate_chunk(cx: i32, cz: i32) -> Vec<u8> {
    let mut data = vec![BLOCK_AIR; (WORLD_HEIGHT * CHUNK_SIZE * CHUNK_SIZE) as usize];
    let idx = |x: i32, y: i32, z: i32| ((y * CHUNK_SIZE + z) * CHUNK_SIZE + x) as usize;

    for lz in 0..CHUNK_SIZE {
        for lx in 0..CHUNK_SIZE {
            let (wx, wz) = (cx * CHUNK_SIZE + lx, cz * CHUNK_SIZE + lz);
            let h = height_at(wx, wz);
            let biome = biome_at(wx, wz);
            let in_chasm = chasm_depth(wx, wz) > 6.0;
            for y in 0..=h {
                if y == 0 {
                    data[idx(lx, y, lz)] = BLOCK_BEDROCK;
                    continue;
                }
                if is_cave(wx, y, wz, h) {
                    continue;
                }
                let block = if y == h {
                    if in_chasm {
                        BLOCK_GRAVEL
                    } else {
                        match biome {
                            BIOME_DESERT => {
                                if moisture_at(wx, wz) < 0.28 { BLOCK_ASHEN_CLAY } else { BLOCK_SAND }
                            }
                            BIOME_TUNDRA => BLOCK_SNOW,
                            BIOME_SWAMP => BLOCK_MUD,
                            _ => if h <= 22 { BLOCK_SAND } else { BLOCK_GRASS },
                        }
                    }
                } else if y >= h - 2 {
                    match biome {
                        BIOME_DESERT => {
                            if moisture_at(wx, wz) < 0.28 { BLOCK_ASHEN_CLAY } else { BLOCK_SAND }
                        }
                        BIOME_SWAMP => BLOCK_MUD,
                        _ => if h <= 22 { BLOCK_SAND } else { BLOCK_DIRT },
                    }
                } else {
                    let ore = ore_at(wx, y, wz, h);
                    if ore == BLOCK_STONE { biome_stone(biome, y) } else { ore }
                };
                data[idx(lx, y, lz)] = block;
            }
        }
    }

    // Hydrology mirror of main.gd: sea fill, tundra ice, kelp/coral, lava.
    for lz in 0..CHUNK_SIZE {
        for lx in 0..CHUNK_SIZE {
            let (wx, wz) = (cx * CHUNK_SIZE + lx, cz * CHUNK_SIZE + lz);
            let biome = biome_at(wx, wz);
            let h = height_at(wx, wz);
            if h < SEA_LEVEL {
                for y in (h + 1)..=SEA_LEVEL {
                    if data[idx(lx, y, lz)] == BLOCK_AIR {
                        data[idx(lx, y, lz)] = BLOCK_WATER;
                    }
                }
                if biome == BIOME_TUNDRA {
                    data[idx(lx, SEA_LEVEL, lz)] = BLOCK_ICE;
                } else if h < SEA_LEVEL - 2 && hash2(wx as i64, wz as i64, 801) < 0.08 {
                    data[idx(lx, h + 1, lz)] = BLOCK_KELP;
                } else if matches!(biome, BIOME_SWAMP | BIOME_DESERT)
                    && hash2(wx as i64, wz as i64, 802) < 0.05
                {
                    data[idx(lx, h + 1, lz)] = BLOCK_CORAL;
                }
            }
            for y in 1..6 {
                if data[idx(lx, y, lz)] == BLOCK_AIR && hash2(wx as i64, wz as i64, 803) < 0.6 {
                    data[idx(lx, y, lz)] = BLOCK_LAVA;
                }
            }
        }
    }

    for wz in (cz * CHUNK_SIZE - 2)..(cz * CHUNK_SIZE + CHUNK_SIZE + 2) {
        for wx in (cx * CHUNK_SIZE - 2)..(cx * CHUNK_SIZE + CHUNK_SIZE + 2) {
            if !is_tree_column(wx, wz) {
                continue;
            }
            let biome = biome_at(wx, wz);
            let ground = height_at(wx, wz);
            let (lx0, lz0) = (wx - cx * CHUNK_SIZE, wz - cz * CHUNK_SIZE);
            if biome == BIOME_DESERT {
                if (0..CHUNK_SIZE).contains(&lx0) && (0..CHUNK_SIZE).contains(&lz0) {
                    let thorn_h = 2 + (hash2(wx as i64, wz as i64, 78) * 2.0) as i32;
                    for y in (ground + 1)..(ground + 1 + thorn_h) {
                        if y < WORLD_HEIGHT && data[idx(lx0, y, lz0)] == BLOCK_AIR {
                            data[idx(lx0, y, lz0)] = BLOCK_THORNBUSH;
                        }
                    }
                }
                continue;
            }
            let dark = biome == BIOME_DARKWOOD || biome == BIOME_SWAMP;
            let log_block = if dark {
                BLOCK_DARK_LOG
            } else if biome == BIOME_PLAINS {
                BLOCK_OAK_LOG
            } else {
                BLOCK_LOG
            };
            let leaf_block = if dark {
                BLOCK_DARK_LEAVES
            } else if biome == BIOME_PLAINS {
                BLOCK_OAK_LEAVES
            } else if biome == BIOME_TUNDRA {
                BLOCK_SNOW_LEAVES
            } else {
                BLOCK_LEAVES
            };
            let top = ground + trunk_height(wx, wz, dark);
            for dy in -2..=1 {
                let y = top + dy;
                let radius: i32 = if dy <= -1 { 2 } else { 1 };
                for dz in -radius..=radius {
                    for dx in -radius..=radius {
                        if dx.abs() == radius && dz.abs() == radius && dy < 1
                            && hash2((wx + dx) as i64, (wz + dz) as i64, 90 + dy as i64) > 0.5
                        {
                            continue;
                        }
                        if dx == 0 && dz == 0 && dy <= 0 {
                            continue;
                        }
                        let (lx, lz) = (wx + dx - cx * CHUNK_SIZE, wz + dz - cz * CHUNK_SIZE);
                        if (0..CHUNK_SIZE).contains(&lx)
                            && (0..CHUNK_SIZE).contains(&lz)
                            && (0..WORLD_HEIGHT).contains(&y)
                            && data[idx(lx, y, lz)] == BLOCK_AIR
                        {
                            data[idx(lx, y, lz)] = leaf_block;
                        }
                    }
                }
            }
            if (0..CHUNK_SIZE).contains(&lx0) && (0..CHUNK_SIZE).contains(&lz0) {
                for y in (ground + 1)..=top {
                    if y < WORLD_HEIGHT {
                        data[idx(lx0, y, lz0)] = log_block;
                    }
                }
            }
        }
    }
    // Wild plants by biome affinity.
    for lz in 0..CHUNK_SIZE {
        for lx in 0..CHUNK_SIZE {
            let (wx, wz) = (cx * CHUNK_SIZE + lx, cz * CHUNK_SIZE + lz);
            if let Some(species) = wild_plant_at(wx, wz) {
                let h = height_at(wx, wz);
                if h + 1 < WORLD_HEIGHT
                    && [BLOCK_GRASS, BLOCK_DIRT, BLOCK_MUD, BLOCK_SNOW].contains(&data[idx(lx, h, lz)])
                    && data[idx(lx, h + 1, lz)] == BLOCK_AIR
                {
                    data[idx(lx, h + 1, lz)] = CROP_BASE + species as u8 * 3 + 2;
                }
            }
        }
    }
    crate::structures::stamp_structures(&mut data, cx, cz);
    data
}

pub fn chunk_block(data: &[u8], x: i32, y: i32, z: i32) -> u8 {
    if !(0..CHUNK_SIZE).contains(&x)
        || !(0..CHUNK_SIZE).contains(&z)
        || !(0..WORLD_HEIGHT).contains(&y)
    {
        return BLOCK_AIR;
    }
    data[((y * CHUNK_SIZE + z) * CHUNK_SIZE + x) as usize]
}

/// One exposed block face: local position, outward normal, block type.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Face {
    pub x: i32,
    pub y: i32,
    pub z: i32,
    pub normal: [i32; 3],
    pub block: u8,
}

pub const FACE_NORMALS: [[i32; 3]; 6] = [
    [1, 0, 0],
    [-1, 0, 0],
    [0, 1, 0],
    [0, -1, 0],
    [0, 0, 1],
    [0, 0, -1],
];

pub fn mesh_chunk(
    cx: i32,
    cz: i32,
    data: &[u8],
    neighbor: &dyn Fn(i32, i32, i32) -> u8,
) -> Vec<Face> {
    let mut faces = Vec::new();
    for y in 0..WORLD_HEIGHT {
        for z in 0..CHUNK_SIZE {
            for x in 0..CHUNK_SIZE {
                let block = chunk_block(data, x, y, z);
                if block == BLOCK_AIR {
                    continue;
                }
                for normal in FACE_NORMALS {
                    let (nx, ny, nz) = (x + normal[0], y + normal[1], z + normal[2]);
                    let adjacent = if (0..CHUNK_SIZE).contains(&nx)
                        && (0..CHUNK_SIZE).contains(&nz)
                        && (0..WORLD_HEIGHT).contains(&ny)
                    {
                        chunk_block(data, nx, ny, nz)
                    } else if ny < 0 {
                        BLOCK_BEDROCK
                    } else {
                        neighbor(cx * CHUNK_SIZE + nx, ny, cz * CHUNK_SIZE + nz)
                    };
                    if adjacent == BLOCK_AIR {
                        faces.push(Face { x, y, z, normal, block });
                    }
                }
            }
        }
    }
    faces
}

// Edit save format: header comments + "x y z block" lines, shared with
// the Godot client. Old (pre-Slice-4) saves load unchanged; edits above
// the old height are fine, the world just got taller.
pub type Edits = BTreeMap<(i32, i32, i32), u8>;

pub fn serialize_edits(edits: &Edits) -> String {
    let mut out = format!("# argutus-voxel save v1 seed={WORLD_SEED}\n");
    for ((x, y, z), block) in edits {
        out.push_str(&format!("{x} {y} {z} {block}\n"));
    }
    out
}

pub fn parse_edits(text: &str) -> Result<Edits, String> {
    let mut edits = Edits::new();
    for (line_no, line) in text.lines().enumerate() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() != 4 {
            return Err(format!("save line {}: want 'x y z block'", line_no + 1));
        }
        let parse = |s: &str| {
            s.parse::<i32>()
                .map_err(|_| format!("save line {}: bad number '{s}'", line_no + 1))
        };
        let (x, y, z) = (parse(parts[0])?, parse(parts[1])?, parse(parts[2])?);
        let block: u8 = parts[3]
            .parse()
            .map_err(|_| format!("save line {}: bad block '{}'", line_no + 1, parts[3]))?;
        edits.insert((x, y, z), block);
    }
    Ok(edits)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    #[test]
    fn terrain_is_deterministic_and_in_range() {
        for (x, z) in [(0, 0), (8, 8), (-40, 17), (500, -500)] {
            let h = height_at(x, z);
            assert_eq!(h, height_at(x, z));
            assert!((8..WORLD_HEIGHT - 6).contains(&h), "height {h} at {x},{z}");
        }
        assert_eq!(generate_chunk(0, 0), generate_chunk(0, 0));
        assert_ne!(generate_chunk(0, 0), generate_chunk(3, -2));
    }

    #[test]
    fn all_biomes_generate() {
        let mut found = HashSet::new();
        for x in (-900..=900).step_by(24) {
            for z in (-900..=900).step_by(24) {
                found.insert(biome_at(x, z));
            }
        }
        for biome in [BIOME_PINE, BIOME_PLAINS, BIOME_DESERT, BIOME_TUNDRA, BIOME_SWAMP, BIOME_DARKWOOD] {
            assert!(found.contains(&biome), "biome {} never generated", biome_name(biome));
        }
        assert_eq!(biome_at(8, 8), BIOME_PINE, "spawn stays pine");
    }

    #[test]
    fn caves_chasms_and_ores_exist() {
        let mut cave_air = 0;
        let mut ores = HashSet::new();
        for (cx, cz) in [(0, 0), (2, -1), (-3, 2), (5, 5), (-6, -4)] {
            let data = generate_chunk(cx, cz);
            for y in 3..WORLD_HEIGHT {
                for z in 0..CHUNK_SIZE {
                    for x in 0..CHUNK_SIZE {
                        let block = chunk_block(&data, x, y, z);
                        let (wx, wz) = (cx * CHUNK_SIZE + x, cz * CHUNK_SIZE + z);
                        if block == BLOCK_AIR && y < height_at(wx, wz) - 2 {
                            cave_air += 1;
                        }
                        if [BLOCK_COAL_ORE, BLOCK_COPPER_ORE, BLOCK_IRON_ORE, BLOCK_GOLD_ORE, BLOCK_STARGLASS_ORE].contains(&block) {
                            ores.insert(block);
                        }
                    }
                }
            }
        }
        assert!(cave_air >= 20, "caves barely carve: {cave_air}");
        assert!(ores.len() >= 3, "ore variety too low: {ores:?}");
        let mut chasm = false;
        for x in (-600..=600).step_by(6) {
            for z in (-600..=600).step_by(6) {
                if chasm_depth(x, z) > 8.0 {
                    chasm = true;
                }
            }
        }
        assert!(chasm, "no chasm in scan");
        // Stone cap: near-surface cave air must be rare.
        let (mut shallow, mut cols) = (0, 0);
        for x in (-200..=200).step_by(3) {
            for z in (-200..=200).step_by(3) {
                let h = height_at(x, z);
                cols += 1;
                for y in (h - 5)..h {
                    if is_cave(x, y, z, h) {
                        shallow += 1;
                    }
                }
            }
        }
        assert!(shallow * 20 < cols, "near-surface caves too dense: {shallow}/{cols}");
    }

    #[test]
    fn chunk_has_surface_and_bedrock() {
        let data = generate_chunk(0, 0);
        let h = height_at(8, 8);
        let top = chunk_block(&data, 8, h, 8);
        assert!([BLOCK_GRASS, BLOCK_SAND, BLOCK_AIR].contains(&top), "top {top}");
        assert_eq!(chunk_block(&data, 8, 0, 8), BLOCK_BEDROCK);
        assert_eq!(chunk_block(&data, 8, WORLD_HEIGHT - 1, 8), BLOCK_AIR);
    }

    #[test]
    fn meshing_culls_hidden_faces() {
        let mut data = vec![BLOCK_AIR; (WORLD_HEIGHT * CHUNK_SIZE * CHUNK_SIZE) as usize];
        data[((10 * CHUNK_SIZE + 8) * CHUNK_SIZE + 8) as usize] = BLOCK_STONE;
        let faces = mesh_chunk(0, 0, &data, &|_, _, _| BLOCK_AIR);
        assert_eq!(faces.len(), 6);
        data[((10 * CHUNK_SIZE + 8) * CHUNK_SIZE + 9) as usize] = BLOCK_STONE;
        let faces = mesh_chunk(0, 0, &data, &|_, _, _| BLOCK_AIR);
        assert_eq!(faces.len(), 10);
        let terrain = generate_chunk(0, 0);
        let solid = terrain.iter().filter(|&&b| b != BLOCK_AIR).count();
        let faces = mesh_chunk(0, 0, &terrain, &|_, _, _| BLOCK_AIR);
        assert!(faces.len() > 500);
        assert!(faces.len() < solid * 2);
    }

    #[test]
    fn edits_roundtrip_through_save_format() {
        let mut edits = Edits::new();
        edits.insert((8, 14, 8), BLOCK_EMBER);
        edits.insert((-3, 20, 41), BLOCK_AIR);
        edits.insert((8, 60, 8), BLOCK_STARGLASS_ORE); // above old height
        let text = serialize_edits(&edits);
        assert_eq!(parse_edits(&text).unwrap(), edits);
        assert!(parse_edits("not a save").is_err());
    }
}
