//! Argutus Voxel simulation core — Slice 0 foundation.
//!
//! Design rules baked in from the start:
//! - Content identity is a namespaced string ID (`argutus:stone`,
//!   `examplemod:ember_block`). Numeric IDs are a per-world palette only.
//! - Mods register content through the same registry path as core content.
//! - Argutus economy doctrine (no burned money, uniform government tax)
//!   lives in the core, not in per-module code.

pub mod packs;
pub mod sorcery;
pub mod machines;
pub mod structures;
pub mod survival;
pub mod world;
pub mod scheduler;
pub mod chunk_store;
pub mod meshing;
pub mod lighting;

use std::collections::HashMap;
use std::fmt;

/// Current public mod API version. Mods declare the version they target;
/// a major mismatch is a loud load error, never a silent skip.
pub const MOD_API_VERSION: u32 = 1;

// ---------------------------------------------------------------------------
// Namespaced IDs
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct NamespacedId {
    pub namespace: String,
    pub path: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum IdError {
    MissingNamespace(String),
    InvalidCharacter(String),
    EmptyPart(String),
}

impl fmt::Display for IdError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            IdError::MissingNamespace(s) => write!(f, "id '{s}' has no namespace (want ns:path)"),
            IdError::InvalidCharacter(s) => write!(f, "id '{s}' contains invalid characters"),
            IdError::EmptyPart(s) => write!(f, "id '{s}' has an empty namespace or path"),
        }
    }
}
impl std::error::Error for IdError {}

fn valid_part(s: &str) -> bool {
    !s.is_empty()
        && s.chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, '_' | '-' | '/'))
}

impl NamespacedId {
    pub fn parse(s: &str) -> Result<Self, IdError> {
        let (ns, path) = s
            .split_once(':')
            .ok_or_else(|| IdError::MissingNamespace(s.to_string()))?;
        if ns.is_empty() || path.is_empty() {
            return Err(IdError::EmptyPart(s.to_string()));
        }
        if !valid_part(ns) || !valid_part(path) {
            return Err(IdError::InvalidCharacter(s.to_string()));
        }
        Ok(Self {
            namespace: ns.to_string(),
            path: path.to_string(),
        })
    }

    pub fn argutus(path: &str) -> Self {
        Self::parse(&format!("argutus:{path}")).expect("core ids are valid")
    }
}

impl fmt::Display for NamespacedId {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}:{}", self.namespace, self.path)
    }
}

// ---------------------------------------------------------------------------
// Registry: one path for core content and mod content alike
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RegistryError {
    Duplicate(NamespacedId),
    Unknown(NamespacedId),
}

impl fmt::Display for RegistryError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            RegistryError::Duplicate(id) => write!(f, "duplicate registration: {id}"),
            RegistryError::Unknown(id) => write!(f, "unknown id: {id}"),
        }
    }
}
impl std::error::Error for RegistryError {}

/// Assigns dense numeric palette IDs to namespaced content IDs.
/// Palette IDs are runtime-only; saves store the namespaced ID.
#[derive(Debug, Default)]
pub struct Registry {
    by_id: HashMap<NamespacedId, u32>,
    by_palette: Vec<NamespacedId>,
}

impl Registry {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn register(&mut self, id: NamespacedId) -> Result<u32, RegistryError> {
        if self.by_id.contains_key(&id) {
            return Err(RegistryError::Duplicate(id));
        }
        let palette = self.by_palette.len() as u32;
        self.by_id.insert(id.clone(), palette);
        self.by_palette.push(id);
        Ok(palette)
    }

    pub fn palette_id(&self, id: &NamespacedId) -> Result<u32, RegistryError> {
        self.by_id
            .get(id)
            .copied()
            .ok_or_else(|| RegistryError::Unknown(id.clone()))
    }

    pub fn id_for_palette(&self, palette: u32) -> Option<&NamespacedId> {
        self.by_palette.get(palette as usize)
    }

    pub fn len(&self) -> usize {
        self.by_palette.len()
    }

    pub fn is_empty(&self) -> bool {
        self.by_palette.is_empty()
    }
}

// ---------------------------------------------------------------------------
// Chunk sections: 16^3 palette-indexed block storage
// ---------------------------------------------------------------------------

pub const SECTION_SIZE: usize = 16;
pub const SECTION_VOLUME: usize = SECTION_SIZE * SECTION_SIZE * SECTION_SIZE;

/// One 16×16×16 section. Slice 0 stores a flat palette array; palette
/// compression (bit-packing) is a Slice 1 profiling decision, not a guess.
#[derive(Debug, Clone)]
pub struct Section {
    blocks: Box<[u32; SECTION_VOLUME]>,
    non_air: usize,
}

impl Default for Section {
    fn default() -> Self {
        Self::new()
    }
}

impl Section {
    pub fn new() -> Self {
        Self {
            blocks: Box::new([0; SECTION_VOLUME]),
            non_air: 0,
        }
    }

    fn index(x: usize, y: usize, z: usize) -> usize {
        debug_assert!(x < SECTION_SIZE && y < SECTION_SIZE && z < SECTION_SIZE);
        (y * SECTION_SIZE + z) * SECTION_SIZE + x
    }

    pub fn get(&self, x: usize, y: usize, z: usize) -> u32 {
        self.blocks[Self::index(x, y, z)]
    }

    /// Palette 0 is always air. Returns the previous block.
    pub fn set(&mut self, x: usize, y: usize, z: usize, palette: u32) -> u32 {
        let i = Self::index(x, y, z);
        let old = self.blocks[i];
        if old == 0 && palette != 0 {
            self.non_air += 1;
        } else if old != 0 && palette == 0 {
            self.non_air -= 1;
        }
        self.blocks[i] = palette;
        old
    }

    pub fn is_empty(&self) -> bool {
        self.non_air == 0
    }

    pub fn non_air_count(&self) -> usize {
        self.non_air
    }
}

// ---------------------------------------------------------------------------
// Mod manifests
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ModSide {
    Server,
    Client,
    Both,
}

#[derive(Debug, Clone)]
pub struct ModManifest {
    pub id: String,
    pub version: String,
    pub api_version: u32,
    pub side: ModSide,
    pub dependencies: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ManifestError {
    InvalidModId(String),
    ApiVersionMismatch { declared: u32, supported: u32 },
}

impl fmt::Display for ManifestError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            ManifestError::InvalidModId(id) => write!(f, "invalid mod id: '{id}'"),
            ManifestError::ApiVersionMismatch { declared, supported } => write!(
                f,
                "mod targets API v{declared}, engine supports v{supported}"
            ),
        }
    }
}
impl std::error::Error for ManifestError {}

impl ModManifest {
    pub fn validate(&self) -> Result<(), ManifestError> {
        // Mod id doubles as the content namespace, so it obeys namespace rules.
        if !valid_part(&self.id) || self.id.contains('/') {
            return Err(ManifestError::InvalidModId(self.id.clone()));
        }
        if self.api_version != MOD_API_VERSION {
            return Err(ManifestError::ApiVersionMismatch {
                declared: self.api_version,
                supported: MOD_API_VERSION,
            });
        }
        Ok(())
    }
}

// ---------------------------------------------------------------------------
// Argutus economy doctrine: uniform tax by government type
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Government {
    Fascist,
    Monarchy,
    Junta,
    Theocracy,
    Feudal,
    Technocracy,
    Republic,
    Collective,
    Oligarchy,
    Anarchist,
    Warband,
}

impl Government {
    /// Uniform rate set by government type, never leader discretion.
    /// Same rate across contract, market, and exchange taxes.
    pub fn tax_rate_percent(self) -> u32 {
        match self {
            Government::Fascist => 10,
            Government::Monarchy
            | Government::Junta
            | Government::Theocracy
            | Government::Feudal
            | Government::Technocracy
            | Government::Republic
            | Government::Collective => 5,
            Government::Oligarchy => 1,
            Government::Anarchist | Government::Warband => 0,
        }
    }
}

/// Tax on an amount, in whole currency units, rounded down.
/// The recipient is the taxing faction's treasury — money is routed,
/// never burned. Callers must credit the named recipient.
pub fn tax_due(amount: u64, government: Government) -> u64 {
    amount * government.tax_rate_percent() as u64 / 100
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ids_require_namespace_and_lowercase() {
        assert!(NamespacedId::parse("argutus:stone").is_ok());
        assert!(NamespacedId::parse("examplemod:ember_block").is_ok());
        assert!(matches!(
            NamespacedId::parse("stone"),
            Err(IdError::MissingNamespace(_))
        ));
        assert!(matches!(
            NamespacedId::parse("Argutus:Stone"),
            Err(IdError::InvalidCharacter(_))
        ));
        assert!(matches!(
            NamespacedId::parse(":stone"),
            Err(IdError::EmptyPart(_))
        ));
    }

    #[test]
    fn registry_assigns_stable_palette_and_rejects_duplicates() {
        let mut reg = Registry::new();
        let air = reg.register(NamespacedId::argutus("air")).unwrap();
        let stone = reg.register(NamespacedId::argutus("stone")).unwrap();
        let ember = reg
            .register(NamespacedId::parse("examplemod:ember_block").unwrap())
            .unwrap();
        assert_eq!((air, stone, ember), (0, 1, 2));
        assert_eq!(
            reg.id_for_palette(ember).unwrap().to_string(),
            "examplemod:ember_block"
        );
        assert!(matches!(
            reg.register(NamespacedId::argutus("stone")),
            Err(RegistryError::Duplicate(_))
        ));
    }

    #[test]
    fn section_tracks_non_air() {
        let mut s = Section::new();
        assert!(s.is_empty());
        s.set(1, 2, 3, 7);
        s.set(1, 2, 3, 9);
        assert_eq!(s.get(1, 2, 3), 9);
        assert_eq!(s.non_air_count(), 1);
        s.set(1, 2, 3, 0);
        assert!(s.is_empty());
    }

    #[test]
    fn manifest_validation_is_loud() {
        let ok = ModManifest {
            id: "examplemod".into(),
            version: "0.1.0".into(),
            api_version: MOD_API_VERSION,
            side: ModSide::Both,
            dependencies: vec![],
        };
        assert!(ok.validate().is_ok());

        let mut bad_api = ok.clone();
        bad_api.api_version = MOD_API_VERSION + 1;
        assert!(matches!(
            bad_api.validate(),
            Err(ManifestError::ApiVersionMismatch { .. })
        ));

        let mut bad_id = ok;
        bad_id.id = "Bad Id".into();
        assert!(matches!(
            bad_id.validate(),
            Err(ManifestError::InvalidModId(_))
        ));
    }

    #[test]
    fn tax_table_matches_argutus_doctrine() {
        assert_eq!(tax_due(1000, Government::Fascist), 100);
        assert_eq!(tax_due(1000, Government::Monarchy), 50);
        assert_eq!(tax_due(1000, Government::Republic), 50);
        assert_eq!(tax_due(1000, Government::Oligarchy), 10);
        assert_eq!(tax_due(1000, Government::Anarchist), 0);
        assert_eq!(tax_due(1000, Government::Warband), 0);
    }
}
