//! Seeded terrain, sparse overrides and atomic authoring edits. Only queried
//! chunks are materialized; history is local to the editing session.
mod editing;

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

pub use editing::{EditArea, EditError, EditOperation, EditOutcome, MapEdit, Rect};
pub const CHUNK_SIDE: u32 = 32;
pub const DEFAULT_SIDE: u32 = 512;
pub const MAX_MAP_SIDE: u32 = 4_096;
pub const MIN_ELEVATION: i16 = -32;
pub const MAX_ELEVATION: i16 = 64;
pub const MAX_BRUSH_RADIUS: u32 = 16;
pub const MAX_DEPOSIT_AMOUNT: u16 = 1_000;
pub const MAX_EDIT_TILES: usize = 65_536;
pub const MAX_OVERRIDES: usize = 262_144;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Terrain {
    Grassland,
    Forest,
    Mountain,
    River,
    Desert,
    Snow,
    Mana,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Resource {
    Food,
    Wood,
    Stone,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Deposit {
    pub resource: Resource,
    pub amount: u16,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Tile {
    pub terrain: Terrain,
    pub elevation: i16,
    pub deposit: Option<Deposit>,
}

impl Tile {
    fn validate(self) -> Result<(), EditError> {
        if !(MIN_ELEVATION..=MAX_ELEVATION).contains(&self.elevation) {
            return Err(EditError::Elevation);
        }
        if let Some(deposit) = self.deposit {
            validate_deposit(deposit)?;
        }
        Ok(())
    }
}

fn validate_deposit(deposit: Deposit) -> Result<(), EditError> {
    if !(1..=MAX_DEPOSIT_AMOUNT).contains(&deposit.amount) {
        return Err(EditError::DepositAmount);
    }
    Ok(())
}

/// v1 saves omit both rich fields. A v2 override must provide an elevation;
/// absence of a deposit means that there is no deposit at that location.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TileEdit {
    pub x: u32,
    pub y: u32,
    pub terrain: Terrain,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub elevation: Option<i16>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub deposit: Option<Deposit>,
}

pub(crate) struct Map {
    pub(crate) width: u32,
    pub(crate) height: u32,
    seed: u64,
    edits: BTreeMap<(u32, u32), Tile>,
    history: editing::History,
}

pub(crate) fn mix(mut value: u64) -> u64 {
    value = (value ^ (value >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    value = (value ^ (value >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    value ^ (value >> 31)
}

impl Map {
    pub(crate) fn new(seed: u64, width: u32, height: u32) -> Self {
        Self {
            width,
            height,
            seed,
            edits: BTreeMap::new(),
            history: Default::default(),
        }
    }

    pub(crate) fn valid_dimensions(width: u32, height: u32) -> bool {
        (1..=MAX_MAP_SIDE).contains(&width) && (1..=MAX_MAP_SIDE).contains(&height)
    }

    pub(crate) fn contains(&self, x: u32, y: u32) -> bool {
        x < self.width && y < self.height
    }

    fn base(&self, x: u32, y: u32) -> Tile {
        // Keep the v1 terrain/chunk generator exactly stable for old saves.
        let jitter = mix(self.seed ^ ((x as u64) << 32 | y as u64));
        let ax = (u64::from(x) + (jitter & 3)) / 10;
        let ay = (u64::from(y) + ((jitter >> 2) & 3)) / 10;
        let sample = mix(self.seed ^ ((ax << 32) | ay));
        let terrain = match sample % 24 {
            0..=8 => Terrain::Grassland,
            9..=13 => Terrain::Forest,
            14..=16 => Terrain::Mountain,
            17..=18 => Terrain::River,
            19..=20 => Terrain::Desert,
            21..=22 => Terrain::Snow,
            _ => Terrain::Mana,
        };
        let elevation = match terrain {
            Terrain::Grassland => 0,
            Terrain::Forest | Terrain::Desert | Terrain::Mana => 1,
            Terrain::River => -1,
            Terrain::Snow => 3,
            Terrain::Mountain => 5 + ((sample >> 8) & 3) as i16,
        };
        Tile {
            terrain,
            elevation,
            deposit: None,
        }
    }

    fn put(&mut self, x: u32, y: u32, tile: Tile) {
        if self.base(x, y) == tile {
            self.edits.remove(&(x, y));
        } else {
            self.edits.insert((x, y), tile);
        }
    }

    pub(crate) fn tile(&self, x: u32, y: u32) -> Option<Tile> {
        self.contains(x, y).then(|| {
            self.edits
                .get(&(x, y))
                .copied()
                .unwrap_or_else(|| self.base(x, y))
        })
    }

    pub(crate) fn passable(&self, x: u32, y: u32) -> bool {
        self.tile(x, y)
            .is_some_and(|tile| tile.terrain != Terrain::River)
    }

    pub(crate) fn food_at(&self, x: u32, y: u32) -> u16 {
        self.resource_at(x, y, Resource::Food)
    }

    pub(crate) fn resource_at(&self, x: u32, y: u32, resource: Resource) -> u16 {
        self.tile(x, y)
            .and_then(|tile| tile.deposit)
            .filter(|deposit| deposit.resource == resource)
            .map_or(0, |deposit| deposit.amount)
    }

    /// A simulation gather is not an editor action. Old edit diffs contain
    /// complete tile states, so allowing them after depletion could duplicate
    /// harvested resources. Separate playback from authoring by discarding
    /// the old edit session only on a successful gather.
    pub(crate) fn take_food(&mut self, x: u32, y: u32, requested: u16) -> u16 {
        self.take_resource(x, y, Resource::Food, requested)
    }

    pub(crate) fn take_resource(
        &mut self,
        x: u32,
        y: u32,
        resource: Resource,
        requested: u16,
    ) -> u16 {
        let Some(mut tile) = self.tile(x, y) else {
            return 0;
        };
        let Some(mut food) = tile.deposit.filter(|deposit| deposit.resource == resource) else {
            return 0;
        };
        let taken = requested.min(food.amount);
        if taken == 0 {
            return 0;
        }
        food.amount -= taken;
        tile.deposit = (food.amount != 0).then_some(food);
        self.put(x, y, tile);
        self.history = Default::default();
        taken
    }

    pub(crate) fn chunk(&self, cx: u32, cy: u32) -> Vec<Tile> {
        let (Some(left), Some(top)) = (cx.checked_mul(CHUNK_SIDE), cy.checked_mul(CHUNK_SIDE))
        else {
            return Vec::new();
        };
        if !self.contains(left, top) {
            return Vec::new();
        }
        let mut out = Vec::with_capacity((CHUNK_SIDE * CHUNK_SIDE) as usize);
        for y in top..self.height.min(top + CHUNK_SIDE) {
            for x in left..self.width.min(left + CHUNK_SIDE) {
                out.push(self.tile(x, y).expect("range checked on both axes"));
            }
        }
        out
    }

    pub(crate) fn edits(&self) -> Vec<TileEdit> {
        self.edits
            .iter()
            .map(|(&(x, y), tile)| TileEdit {
                x,
                y,
                terrain: tile.terrain,
                elevation: Some(tile.elevation),
                deposit: tile.deposit,
            })
            .collect()
    }

    pub(crate) fn restore_override(&mut self, edit: TileEdit, version: u32) -> Result<(), String> {
        if !self.contains(edit.x, edit.y) {
            return Err("terrain override is outside map".into());
        }
        let base = self.base(edit.x, edit.y);
        let elevation = match (version, edit.elevation, edit.deposit) {
            (1, None, None) => base.elevation,
            (2, Some(elevation), _) => elevation,
            _ => return Err("terrain override does not match schema version".into()),
        };
        let tile = Tile {
            terrain: edit.terrain,
            elevation,
            deposit: edit.deposit,
        };
        tile.validate().map_err(|err| err.to_string())?;
        if tile == base {
            return Err("redundant terrain override".into());
        }
        self.put(edit.x, edit.y, tile);
        Ok(())
    }
}
