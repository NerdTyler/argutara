//! Texture pack format spec.
//!
//! Three routes, one loader:
//! 1. Built-in pack — original 32x dark-fantasy textures in the spirit of
//!    DokuCraft Dark (the Argutus servers' pack). No third-party art ships
//!    with the game.
//! 2. User packs — a folder or zip with `textures/<name>.png` (32x32,
//!    any size is scaled), optional `pack.txt` with name/author lines.
//! 3. Imported Minecraft resource packs — a zip/folder containing
//!    `assets/minecraft/textures/block/*.png`; the mapping below resolves
//!    Minecraft names to Argutus texture names. Players import packs they
//!    already have (e.g. their own DokuCraft Dark zip); the game never
//!    redistributes them.

/// Every texture the mesher can ask for, in atlas order.
pub const TEXTURE_NAMES: &[&str] = &[
    "grass_top",
    "grass_side",
    "dirt",
    "stone",
    "cobble",
    "log_side",
    "log_top",
    "leaves",
    "sand",
    "planks",
    "ember",
    "workbench_top",
    "workbench_side",
    "furnace_side",
    "furnace_top",
];

/// Minecraft block texture candidates per Argutus texture, first hit wins.
pub fn minecraft_candidates(texture: &str) -> &'static [&'static str] {
    match texture {
        "grass_top" => &["grass_block_top"],
        "grass_side" => &["grass_block_side"],
        "dirt" => &["dirt"],
        "stone" => &["stone"],
        "cobble" => &["cobblestone"],
        "log_side" => &["spruce_log", "oak_log", "dark_oak_log"],
        "log_top" => &["spruce_log_top", "oak_log_top", "dark_oak_log_top"],
        "leaves" => &["spruce_leaves", "oak_leaves", "dark_oak_leaves"],
        "sand" => &["sand"],
        "planks" => &["spruce_planks", "oak_planks", "dark_oak_planks"],
        "ember" => &["magma_block", "glowstone"],
        "workbench_top" => &["crafting_table_top"],
        "workbench_side" => &["crafting_table_side"],
        "furnace_side" => &["furnace_front"],
        "furnace_top" => &["furnace_top"],
        _ => &[],
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_texture_has_a_minecraft_mapping() {
        for name in TEXTURE_NAMES {
            assert!(
                !minecraft_candidates(name).is_empty(),
                "no Minecraft mapping for {name}"
            );
        }
    }
}
