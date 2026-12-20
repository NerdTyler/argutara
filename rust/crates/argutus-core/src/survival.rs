//! Slice 2 survival rules spec: hardness, tools, drops, recipes, vitals.
//! The Godot client mirrors these numbers; this module is the authority
//! the gdext bridge will call directly.

use crate::world::*;

// Item ids: blocks keep their block id; non-block items start at 100.
pub const ITEM_STICK: u32 = 100;
pub const ITEM_WOOD_PICK: u32 = 101;
pub const ITEM_WOOD_AXE: u32 = 102;
pub const ITEM_WOOD_SWORD: u32 = 103;
pub const ITEM_STONE_PICK: u32 = 104;
pub const ITEM_APPLE: u32 = 105;
pub const ITEM_RAW_MEAT: u32 = 106;
pub const ITEM_COAL: u32 = 107;
pub const ITEM_RAW_COPPER: u32 = 108;
pub const ITEM_RAW_IRON: u32 = 109;
pub const ITEM_RAW_GOLD: u32 = 110;
pub const ITEM_STARGLASS: u32 = 111;

pub const BLOCK_COBBLE: u8 = 9;
pub const BLOCK_WORKBENCH: u8 = 10;
pub const BLOCK_FURNACE: u8 = 11;

/// Seconds to break by hand. Tools divide this (see `tool_multiplier`).
pub fn hardness(block: u8) -> f32 {
    match block {
        BLOCK_LEAVES | BLOCK_DARK_LEAVES | BLOCK_OAK_LEAVES | BLOCK_SNOW_LEAVES
        | BLOCK_THORNBUSH => 0.2,
        BLOCK_GRASS | BLOCK_DIRT | BLOCK_SAND | BLOCK_SNOW | BLOCK_MUD | BLOCK_GRAVEL => 0.5,
        BLOCK_LOG | BLOCK_DARK_LOG | BLOCK_OAK_LOG | BLOCK_PLANKS | BLOCK_WORKBENCH => 1.5,
        BLOCK_STONE | BLOCK_COBBLE | BLOCK_FURNACE | BLOCK_ASHEN_CLAY | BLOCK_FROSTSTONE
        | BLOCK_ASHSTONE | BLOCK_MOSSSTONE | BLOCK_GRAVESLATE => 2.5,
        BLOCK_COAL_ORE | BLOCK_COPPER_ORE => 3.0,
        BLOCK_IRON_ORE | BLOCK_GOLD_ORE => 3.5,
        BLOCK_EMBER | BLOCK_STARGLASS_ORE => 4.0,
        BLOCK_BEDROCK => 999.0,
        _ => 1.0,
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ToolKind {
    None,
    Pick,
    Axe,
    Sword,
}

pub fn tool_kind(item: u32) -> ToolKind {
    match item {
        ITEM_WOOD_PICK | ITEM_STONE_PICK => ToolKind::Pick,
        ITEM_WOOD_AXE => ToolKind::Axe,
        ITEM_WOOD_SWORD => ToolKind::Sword,
        _ => ToolKind::None,
    }
}

/// Break-speed multiplier of a held item against a block.
pub fn tool_multiplier(item: u32, block: u8) -> f32 {
    let stone_like = matches!(
        block,
        BLOCK_STONE | BLOCK_COBBLE | BLOCK_FURNACE | BLOCK_EMBER | BLOCK_ASHEN_CLAY
            | BLOCK_FROSTSTONE | BLOCK_ASHSTONE | BLOCK_MOSSSTONE | BLOCK_GRAVESLATE
            | BLOCK_COAL_ORE | BLOCK_COPPER_ORE | BLOCK_IRON_ORE | BLOCK_GOLD_ORE
            | BLOCK_STARGLASS_ORE
    );
    let wood_like = matches!(
        block,
        BLOCK_LOG | BLOCK_DARK_LOG | BLOCK_OAK_LOG | BLOCK_PLANKS | BLOCK_WORKBENCH
    );
    match (item, stone_like, wood_like) {
        (ITEM_WOOD_PICK, true, _) => 2.5,
        (ITEM_STONE_PICK, true, _) => 4.0,
        (ITEM_WOOD_AXE, _, true) => 2.5,
        (ITEM_WOOD_SWORD, _, _) if block == BLOCK_LEAVES => 3.0,
        _ => 1.0,
    }
}

pub fn break_seconds(block: u8, held_item: u32) -> f32 {
    hardness(block) / tool_multiplier(held_item, block)
}

/// What a broken block drops (item id, count). Leaves roll for an apple
/// in the client; the guaranteed drop is nothing.
pub fn block_drop(block: u8) -> Option<(u32, u32)> {
    match block {
        BLOCK_GRASS | BLOCK_DIRT => Some((BLOCK_DIRT as u32, 1)),
        BLOCK_STONE => Some((BLOCK_COBBLE as u32, 1)),
        BLOCK_LEAVES | BLOCK_DARK_LEAVES | BLOCK_OAK_LEAVES | BLOCK_SNOW_LEAVES => None,
        BLOCK_SNOW => Some((BLOCK_DIRT as u32, 1)),
        BLOCK_COAL_ORE => Some((ITEM_COAL, 2)),
        BLOCK_COPPER_ORE => Some((ITEM_RAW_COPPER, 2)),
        BLOCK_IRON_ORE => Some((ITEM_RAW_IRON, 1)),
        BLOCK_GOLD_ORE => Some((ITEM_RAW_GOLD, 1)),
        BLOCK_STARGLASS_ORE => Some((ITEM_STARGLASS, 2)),
        BLOCK_BEDROCK => None,
        BLOCK_AIR => None,
        other => Some((other as u32, 1)),
    }
}

pub fn food_value(item: u32) -> Option<u32> {
    match item {
        ITEM_APPLE => Some(4),
        ITEM_RAW_MEAT => Some(3),
        _ => None,
    }
}

pub fn attack_damage(item: u32) -> u32 {
    match item {
        ITEM_WOOD_SWORD => 5,
        ITEM_WOOD_AXE => 4,
        ITEM_STONE_PICK => 3,
        ITEM_WOOD_PICK => 2,
        _ => 1,
    }
}

#[derive(Debug, Clone, Copy)]
pub struct Recipe {
    pub name: &'static str,
    pub output: (u32, u32),
    pub ingredients: &'static [(u32, u32)],
    pub needs_workbench: bool,
}

pub const RECIPES: &[Recipe] = &[
    Recipe {
        name: "Planks x4",
        output: (BLOCK_PLANKS as u32, 4),
        ingredients: &[(BLOCK_LOG as u32, 1)],
        needs_workbench: false,
    },
    Recipe {
        name: "Sticks x4",
        output: (ITEM_STICK, 4),
        ingredients: &[(BLOCK_PLANKS as u32, 2)],
        needs_workbench: false,
    },
    Recipe {
        name: "Workbench",
        output: (BLOCK_WORKBENCH as u32, 1),
        ingredients: &[(BLOCK_PLANKS as u32, 4)],
        needs_workbench: false,
    },
    Recipe {
        name: "Wooden Pickaxe",
        output: (ITEM_WOOD_PICK, 1),
        ingredients: &[(BLOCK_PLANKS as u32, 3), (ITEM_STICK, 2)],
        needs_workbench: true,
    },
    Recipe {
        name: "Wooden Axe",
        output: (ITEM_WOOD_AXE, 1),
        ingredients: &[(BLOCK_PLANKS as u32, 3), (ITEM_STICK, 2)],
        needs_workbench: true,
    },
    Recipe {
        name: "Wooden Sword",
        output: (ITEM_WOOD_SWORD, 1),
        ingredients: &[(BLOCK_PLANKS as u32, 2), (ITEM_STICK, 1)],
        needs_workbench: true,
    },
    Recipe {
        name: "Stone Pickaxe",
        output: (ITEM_STONE_PICK, 1),
        ingredients: &[(BLOCK_COBBLE as u32, 3), (ITEM_STICK, 2)],
        needs_workbench: true,
    },
    Recipe {
        name: "Furnace",
        output: (BLOCK_FURNACE as u32, 1),
        ingredients: &[(BLOCK_COBBLE as u32, 8)],
        needs_workbench: true,
    },
];

pub fn can_craft(recipe: &Recipe, inventory: &dyn Fn(u32) -> u32, near_workbench: bool) -> bool {
    if recipe.needs_workbench && !near_workbench {
        return false;
    }
    recipe
        .ingredients
        .iter()
        .all(|&(item, count)| inventory(item) >= count)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    #[test]
    fn tools_speed_the_right_blocks() {
        assert!(break_seconds(BLOCK_STONE, ITEM_STONE_PICK) < break_seconds(BLOCK_STONE, 0));
        assert!(break_seconds(BLOCK_LOG, ITEM_WOOD_AXE) < break_seconds(BLOCK_LOG, 0));
        // Wrong tool, no bonus.
        assert_eq!(tool_multiplier(ITEM_WOOD_AXE, BLOCK_STONE), 1.0);
    }

    #[test]
    fn drops_follow_survival_rules() {
        assert_eq!(block_drop(BLOCK_GRASS), Some((BLOCK_DIRT as u32, 1)));
        assert_eq!(block_drop(BLOCK_STONE), Some((BLOCK_COBBLE as u32, 1)));
        assert_eq!(block_drop(BLOCK_LEAVES), None);
        assert_eq!(block_drop(BLOCK_LOG), Some((BLOCK_LOG as u32, 1)));
    }

    #[test]
    fn crafting_gates_on_ingredients_and_workbench() {
        let mut inv: HashMap<u32, u32> = HashMap::new();
        inv.insert(BLOCK_PLANKS as u32, 3);
        inv.insert(ITEM_STICK, 2);
        let pick = RECIPES.iter().find(|r| r.output.0 == ITEM_WOOD_PICK).unwrap();
        let get = |item: u32| *inv.get(&item).unwrap_or(&0);
        assert!(!can_craft(pick, &get, false));
        assert!(can_craft(pick, &get, true));
        let planks = &RECIPES[0];
        assert!(!can_craft(planks, &get, true)); // no log
    }
}
