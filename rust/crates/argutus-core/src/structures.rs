//! Slice 7 structures spec: semi-rare dungeons + faction villages.
//! Deterministic placement from seed; layout mirrors main.gd exactly
//! so Rust-bridge chunks and GDScript-mirror chunks agree byte for byte.

use crate::world::*;

pub const GOVERNMENTS: [&str; 11] = [
    "fascist", "monarchy", "junta", "theocracy", "feudal", "technocracy",
    "republic", "collective", "oligarchy", "anarchist", "warband",
];
pub const FACTION_NAMES: [&str; 11] = [
    "House Emberfall", "The Pine Covenant", "Gravewatch", "Clan Stonehoof",
    "The Ashen Court", "Freeholders of the Steppe", "Order of the Pale Shrine",
    "The Darkwood Compact", "Tundra Clans", "Marshlight Commune",
    "The Gilded Syndicate",
];
pub const VILLAGE_CELL: i32 = 128;
pub const DUNGEON_CELL: i32 = 96;

pub fn tax_rate_percent(government: &str) -> u32 {
    match government {
        "fascist" => 10,
        "oligarchy" => 1,
        "anarchist" | "warband" => 0,
        _ => 5,
    }
}

pub fn village_anchor(cell_x: i32, cell_z: i32) -> Option<(i32, i32)> {
    if hash2(cell_x as i64, cell_z as i64, 901) > 0.55 {
        return None;
    }
    let ax = cell_x * VILLAGE_CELL + 24 + (hash2(cell_x as i64, cell_z as i64, 902) * 80.0) as i32;
    let az = cell_z * VILLAGE_CELL + 24 + (hash2(cell_x as i64, cell_z as i64, 903) * 80.0) as i32;
    if (ax - 8) * (ax - 8) + (az - 8) * (az - 8) < 80 * 80 {
        return None;
    }
    Some((ax, az))
}

pub fn dungeon_anchor(cell_x: i32, cell_z: i32) -> Option<(i32, i32)> {
    if hash2(cell_x as i64, cell_z as i64, 951) > 0.50 {
        return None;
    }
    let ax = cell_x * DUNGEON_CELL + 16 + (hash2(cell_x as i64, cell_z as i64, 952) * 64.0) as i32;
    let az = cell_z * DUNGEON_CELL + 16 + (hash2(cell_x as i64, cell_z as i64, 953) * 64.0) as i32;
    if (ax - 8) * (ax - 8) + (az - 8) * (az - 8) < 64 * 64 {
        return None;
    }
    Some((ax, az))
}

#[derive(Debug, Clone)]
pub struct VillageInfo {
    pub center: (i32, i32),
    pub faction: &'static str,
    pub government: &'static str,
    pub tax: u32,
    pub biome: i32,
}

pub fn village_info(center: (i32, i32)) -> VillageInfo {
    let cell_x = center.0.div_euclid(VILLAGE_CELL);
    let cell_z = center.1.div_euclid(VILLAGE_CELL);
    let government = GOVERNMENTS
        [(hash2(cell_x as i64, cell_z as i64, 904) * GOVERNMENTS.len() as f64) as usize % GOVERNMENTS.len()];
    let faction = FACTION_NAMES
        [(hash2(cell_x as i64, cell_z as i64, 905) * FACTION_NAMES.len() as f64) as usize % FACTION_NAMES.len()];
    VillageInfo {
        center,
        faction,
        government,
        tax: tax_rate_percent(government),
        biome: biome_at(center.0, center.1),
    }
}

pub fn nearest_village(x: i32, z: i32, max_dist: f64) -> Option<VillageInfo> {
    let cell_x = x.div_euclid(VILLAGE_CELL);
    let cell_z = z.div_euclid(VILLAGE_CELL);
    let mut best: Option<VillageInfo> = None;
    let mut best_dist = max_dist;
    for dz in -1i32..=1 {
        for dx in -1i32..=1 {
            if let Some(anchor) = village_anchor(cell_x + dx, cell_z + dz) {
                let d = ((x - anchor.0) as f64).hypot((z - anchor.1) as f64);
                if d < best_dist {
                    best_dist = d;
                    best = Some(village_info(anchor));
                }
            }
        }
    }
    best
}

type BlockList = Vec<(i32, i32, i32, u8)>;

pub fn village_blocks(center: (i32, i32)) -> BlockList {
    let mut out: BlockList = Vec::new();
    let base_y = height_at(center.0, center.1);
    let biome = biome_at(center.0, center.1);
    let wall = if biome == BIOME_DARKWOOD || biome == BIOME_SWAMP {
        BLOCK_DARK_PLANKS
    } else {
        BLOCK_PLANKS
    };
    let log_block = if biome == BIOME_DARKWOOD || biome == BIOME_SWAMP {
        BLOCK_DARK_LOG
    } else {
        BLOCK_LOG
    };
    for dz in -18i32..=18 {
        for dx in -18i32..=18 {
            let (wx, wz) = (center.0 + dx, center.1 + dz);
            let ground = if dx.abs() <= 1 || dz.abs() <= 1 {
                BLOCK_PATH
            } else if biome == BIOME_DESERT {
                BLOCK_SAND
            } else if biome == BIOME_TUNDRA {
                BLOCK_SNOW
            } else if biome == BIOME_SWAMP {
                BLOCK_MUD
            } else {
                BLOCK_GRASS
            };
            out.push((wx, base_y, wz, ground));
            for dy in 1i32..=8 {
                out.push((wx, base_y + dy, wz, BLOCK_AIR));
            }
            for dy in 1i32..=3 {
                out.push((wx, base_y - dy, wz, BLOCK_DIRT));
            }
        }
    }
    let houses: [(i32, i32); 5] = [(-11, -11), (11, -11), (-11, 11), (11, 11), (0, -14)];
    for (house_i, (ox, oz)) in houses.iter().enumerate() {
        let (hx, hz) = (center.0 + ox, center.1 + oz);
        for dz in -3i32..=3 {
            for dx in -3i32..=3 {
                let edge = dx.abs() == 3 || dz.abs() == 3;
                out.push((hx + dx, base_y, hz + dz, BLOCK_PLANKS));
                for dy in 1i32..=3 {
                    let mut block = BLOCK_AIR;
                    if edge {
                        block = wall;
                        if dy == 2 && (dx == 0 || dz == 0) {
                            block = BLOCK_GLASS;
                        }
                        if dz == 3 && dx == 0 && dy <= 2 {
                            block = BLOCK_AIR;
                        }
                        if dx.abs() == 3 && dz.abs() == 3 {
                            block = log_block;
                        }
                    }
                    out.push((hx + dx, base_y + dy, hz + dz, block));
                }
                let roof_y = base_y + 4 + if dx.abs() <= 1 && dz.abs() <= 1 { 1 } else { 0 };
                out.push((hx + dx, roof_y, hz + dz, BLOCK_DARK_PLANKS));
            }
        }
        out.push((hx - 2, base_y + 1, hz - 2, BLOCK_BED));
        out.push((
            hx + 2,
            base_y + 1,
            hz - 2,
            if house_i % 2 == 0 { BLOCK_CHEST } else { BLOCK_WORKBENCH },
        ));
        out.push((hx, base_y + 3, hz, BLOCK_LANTERN));
    }
    for dx in -2i32..=2 {
        out.push((center.0 + dx, base_y + 3, center.1 + 5, BLOCK_DARK_PLANKS));
        out.push((center.0 + dx, base_y + 1, center.1 + 6, BLOCK_FENCE));
    }
    out.push((center.0, base_y + 1, center.1 + 5, BLOCK_CHEST));
    out.push((center.0 + 14, base_y + 1, center.1, BLOCK_SHRINE));
    out.push((center.0 - 14, base_y + 1, center.1, BLOCK_LANTERN));
    for dz in -4i32..=4 {
        for dx in -3i32..=3 {
            out.push((center.0 - 14 + dx, base_y, center.1 + 8 + dz, BLOCK_FARMLAND));
            out.push((
                center.0 - 14 + dx,
                base_y + 1,
                center.1 + 8 + dz,
                CROP_BASE + (((dx + dz + 20) % 5) as u8) * 3 + 2,
            ));
        }
    }
    for dz in -1i32..=1 {
        for dx in -1i32..=1 {
            if dx != 0 || dz != 0 {
                out.push((center.0 + dx, base_y + 1, center.1 - 5 + dz, BLOCK_COBBLE));
            }
        }
    }
    out
}

pub fn dungeon_blocks(anchor: (i32, i32)) -> BlockList {
    let mut out: BlockList = Vec::new();
    let surface = height_at(anchor.0, anchor.1);
    let floor_y = 10;
    for dz in -2i32..=2 {
        for dx in -2i32..=2 {
            if dx.abs() == 2 || dz.abs() == 2 {
                out.push((anchor.0 + dx, surface + 1, anchor.1 + dz, BLOCK_MOSSY_BRICKS));
            }
            out.push((
                anchor.0 + dx,
                surface,
                anchor.1 + dz,
                if dx != 0 || dz != 0 { BLOCK_MOSSY_BRICKS } else { BLOCK_AIR },
            ));
        }
    }
    for y in (floor_y + 1)..surface {
        for dz in -1i32..=1 {
            for dx in -1i32..=1 {
                out.push((
                    anchor.0 + dx,
                    y,
                    anchor.1 + dz,
                    if dx.abs() == 1 || dz.abs() == 1 { BLOCK_MOSSY_BRICKS } else { BLOCK_AIR },
                ));
            }
        }
    }
    let rooms: [(i32, i32, i32); 3] = [(0, 0, 5), (12, 0, 5), (24, 4, 6)];
    for (ox, oz, r) in rooms {
        let (rx, rz) = (anchor.0 + ox, anchor.1 + oz);
        for dz in -r..=r {
            for dx in -r..=r {
                let edge = dx.abs() == r || dz.abs() == r;
                out.push((
                    rx + dx,
                    floor_y,
                    rz + dz,
                    if (dx + dz) % 3 == 0 { BLOCK_MOSSY_BRICKS } else { BLOCK_STONE_BRICKS },
                ));
                out.push((rx + dx, floor_y + 5, rz + dz, BLOCK_STONE_BRICKS));
                for dy in 1i32..=4 {
                    out.push((
                        rx + dx,
                        floor_y + dy,
                        rz + dz,
                        if edge {
                            if (dx + dy + dz) % 4 == 0 { BLOCK_MOSSY_BRICKS } else { BLOCK_STONE_BRICKS }
                        } else {
                            BLOCK_AIR
                        },
                    ));
                }
            }
        }
        out.push((rx, floor_y + 4, rz, BLOCK_LANTERN));
    }
    for x in (anchor.0 + 5)..(anchor.0 + 25) {
        let z_off = if x < anchor.0 + 18 {
            0
        } else {
            ((x - (anchor.0 + 18)) as f64 * 0.6) as i32
        };
        for dz in -1i32..=1 {
            out.push((x, floor_y, anchor.1 + z_off + dz, BLOCK_STONE_BRICKS));
            out.push((x, floor_y + 4, anchor.1 + z_off + dz, BLOCK_STONE_BRICKS));
            for dy in 1i32..=3 {
                out.push((
                    x,
                    floor_y + dy,
                    anchor.1 + z_off + dz,
                    if dz.abs() == 1 { BLOCK_STONE_BRICKS } else { BLOCK_AIR },
                ));
            }
        }
    }
    out.push((anchor.0 + 12, floor_y + 1, anchor.1, BLOCK_SPAWNER));
    out.push((anchor.0 + 24, floor_y + 1, anchor.1 + 4, BLOCK_CHEST));
    out.push((anchor.0 + 22, floor_y + 1, anchor.1 + 2, BLOCK_CHEST));
    out.push((anchor.0, floor_y + 1, anchor.1 - 3, BLOCK_BOOKSHELF));
    out
}

pub fn stamp_structures(data: &mut [u8], cx: i32, cz: i32) {
    let idx = |x: i32, y: i32, z: i32| ((y * CHUNK_SIZE + z) * CHUNK_SIZE + x) as usize;
    let stamp = |data: &mut [u8], blocks: BlockList| {
        for (wx, y, wz, block) in blocks {
            let (lx, lz) = (wx - cx * CHUNK_SIZE, wz - cz * CHUNK_SIZE);
            if (0..CHUNK_SIZE).contains(&lx)
                && (0..CHUNK_SIZE).contains(&lz)
                && y > 0
                && y < WORLD_HEIGHT
            {
                data[idx(lx, y, lz)] = block;
            }
        }
    };
    let cell_x = (cx * CHUNK_SIZE).div_euclid(VILLAGE_CELL);
    let cell_z = (cz * CHUNK_SIZE).div_euclid(VILLAGE_CELL);
    for dz in -1i32..=1 {
        for dx in -1i32..=1 {
            if let Some(anchor) = village_anchor(cell_x + dx, cell_z + dz) {
                if (anchor.0 - cx * CHUNK_SIZE).abs() < 48 && (anchor.1 - cz * CHUNK_SIZE).abs() < 48 {
                    stamp(data, village_blocks(anchor));
                }
            }
        }
    }
    let dcell_x = (cx * CHUNK_SIZE).div_euclid(DUNGEON_CELL);
    let dcell_z = (cz * CHUNK_SIZE).div_euclid(DUNGEON_CELL);
    for dz in -1i32..=1 {
        for dx in -1i32..=1 {
            if let Some(anchor) = dungeon_anchor(dcell_x + dx, dcell_z + dz) {
                if (anchor.0 - cx * CHUNK_SIZE).abs() < 56 && (anchor.1 - cz * CHUNK_SIZE).abs() < 56 {
                    stamp(data, dungeon_blocks(anchor));
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn villages_and_dungeons_exist_and_are_rare() {
        let mut villages = 0;
        let mut dungeons = 0;
        for cx in -8..8 {
            for cz in -8..8 {
                if village_anchor(cx, cz).is_some() {
                    villages += 1;
                }
                if dungeon_anchor(cx, cz).is_some() {
                    dungeons += 1;
                }
            }
        }
        assert!(villages > 10 && villages < 200, "villages {villages}");
        assert!(dungeons > 10 && dungeons < 200, "dungeons {dungeons}");
    }

    #[test]
    fn village_has_faction_government_tax() {
        let mut found = None;
        for cx in -4..4 {
            for cz in -4..4 {
                if let Some(anchor) = village_anchor(cx, cz) {
                    found = Some(village_info(anchor));
                }
            }
        }
        let info = found.expect("a village in scan");
        assert!(GOVERNMENTS.contains(&info.government));
        assert_eq!(info.tax, tax_rate_percent(info.government));
        let blocks = village_blocks(info.center);
        assert!(blocks.iter().any(|&(_, _, _, b)| b == BLOCK_CHEST));
        assert!(blocks.iter().any(|&(_, _, _, b)| b == BLOCK_SHRINE));
    }

    #[test]
    fn dungeon_has_spawner_and_loot() {
        let mut found = None;
        for cx in -4..4 {
            for cz in -4..4 {
                if let Some(anchor) = dungeon_anchor(cx, cz) {
                    found = Some(anchor);
                }
            }
        }
        let blocks = dungeon_blocks(found.expect("a dungeon in scan"));
        assert!(blocks.iter().any(|&(_, _, _, b)| b == BLOCK_SPAWNER));
        assert!(blocks.iter().filter(|&&(_, _, _, b)| b == BLOCK_CHEST).count() >= 2);
    }
}
