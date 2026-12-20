//! Slice 8 machines spec: electricity/automation as a full parallel
//! path to sorcery — parity of outcome, different costs (fuel,
//! maintenance, noise, breakdown vs reagents, curses, faith).

use crate::world::*;

pub const GENERATOR_SUPPLY: u32 = 16;

pub fn is_machine(block: u8) -> bool {
    (BLOCK_GENERATOR..=BLOCK_CONTAINMENT).contains(&block)
}

pub fn is_generator(block: u8) -> bool {
    block == BLOCK_GENERATOR || block == BLOCK_STEAM_ENGINE
}

pub fn demand(block: u8) -> u32 {
    match block {
        BLOCK_HARVESTER => 4,
        BLOCK_MINER => 6,
        BLOCK_PROCESSOR => 5,
        BLOCK_GENETICS_LAB => 8,
        BLOCK_TURRET => 5,
        BLOCK_CONVEYOR => 1,
        BLOCK_SCRUBBER => 7,
        _ => 0,
    }
}

/// A network is powered when fueled generators cover total demand.
pub fn network_powered(supply: u32, demand_total: u32) -> bool {
    supply > 0 && supply >= demand_total
}

/// Sorcery <-> machine parity pairs (DESIGN.md table, as data).
pub const PARITY_PAIRS: [(&str, &str); 6] = [
    ("breeding elixir", "genetics lab"),
    ("cursed monster breeding", "genetics lab containment splicing"),
    ("growth blessing", "auto harvester"),
    ("transmutation", "processor"),
    ("wards", "defense turrets"),
    ("cleansing rite", "blight scrubber"),
];

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn power_math() {
        assert!(network_powered(12, 12));
        assert!(!network_powered(12, 13));
        assert!(!network_powered(0, 0));
        assert_eq!(demand(BLOCK_GENETICS_LAB), 8);
        assert!(is_machine(BLOCK_TURRET));
        assert!(is_generator(BLOCK_STEAM_ENGINE));
        assert!(!is_machine(BLOCK_STONE));
    }
}
