//! Slice 5 sorcery/farming/breeding/corruption rules spec.
//! Mechanics modeled on Thaumcraft-style design patterns (aspect
//! research, charge economy, spreading corruption, personal warp,
//! infusion instability, golem automation) with original names/code.

pub const ASPECTS: [&str; 6] = ["ember", "grave", "verdant", "storm", "void", "order"];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BreedMethod {
    Normal,
    CrossElixir,
    Cursed,
    MachineLab,
}

/// Whether a pairing can produce offspring, and whether the offspring
/// is sterile. Cross-species needs elixir or the genetics lab;
/// monsters need the cursed path or lab containment — never plain feed.
pub fn breeding_outcome(
    same_species: bool,
    a_monster: bool,
    b_monster: bool,
    method: BreedMethod,
) -> Option<bool> {
    // Returns Some(sterile) if breeding is possible.
    match method {
        BreedMethod::Normal => {
            if a_monster || b_monster || !same_species {
                None
            } else {
                Some(false)
            }
        }
        BreedMethod::CrossElixir => {
            if a_monster || b_monster {
                None
            } else {
                Some(!same_species)
            }
        }
        BreedMethod::Cursed => {
            if a_monster && b_monster {
                Some(false)
            } else {
                None
            }
        }
        BreedMethod::MachineLab => Some(false),
    }
}

/// Blight stage name for a chunk corruption value 0..=100.
pub fn corruption_stage(value: f64) -> &'static str {
    if value >= 75.0 {
        "Blighted"
    } else if value >= 50.0 {
        "Warped"
    } else if value >= 25.0 {
        "Tainted"
    } else if value > 0.0 {
        "Faintly stained"
    } else {
        "Clean"
    }
}

/// Corruption added by an action. Cursed work corrupts far more than
/// careful casting; cleansing is negative.
pub fn corruption_delta(action: &str) -> f64 {
    match action {
        "careless_casting" => 3.0,
        "cursed_breeding_feed" => 6.0,
        "cursed_offspring" => 10.0,
        "infusion_instability" => 8.0,
        "cleansing_rite" => -30.0,
        "machine_scrubber_cycle" => -5.0,
        _ => 0.0,
    }
}

/// Forbidden branch gate: grave research required.
pub fn forbidden_unlocked(grave_research: u32) -> bool {
    grave_research >= 3
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn breeding_gates() {
        assert_eq!(breeding_outcome(true, false, false, BreedMethod::Normal), Some(false));
        assert_eq!(breeding_outcome(false, false, false, BreedMethod::Normal), None);
        assert_eq!(breeding_outcome(false, false, false, BreedMethod::CrossElixir), Some(true));
        assert_eq!(breeding_outcome(true, true, true, BreedMethod::Normal), None);
        assert_eq!(breeding_outcome(false, true, true, BreedMethod::CrossElixir), None);
        assert_eq!(breeding_outcome(false, true, true, BreedMethod::Cursed), Some(false));
        assert_eq!(breeding_outcome(false, false, false, BreedMethod::Cursed), None);
        assert_eq!(breeding_outcome(false, true, false, BreedMethod::MachineLab), Some(false));
    }

    #[test]
    fn corruption_stages_and_deltas() {
        assert_eq!(corruption_stage(0.0), "Clean");
        assert_eq!(corruption_stage(30.0), "Tainted");
        assert_eq!(corruption_stage(60.0), "Warped");
        assert_eq!(corruption_stage(90.0), "Blighted");
        assert!(corruption_delta("cursed_offspring") > corruption_delta("careless_casting"));
        assert!(corruption_delta("cleansing_rite") < 0.0);
        assert!(!forbidden_unlocked(2));
        assert!(forbidden_unlocked(3));
    }
}
