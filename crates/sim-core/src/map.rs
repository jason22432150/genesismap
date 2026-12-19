//! Generator v1. Reconstruct base terrain from the world seed on demand;
//! only overrides take memory or enter a snapshot. Coordinates are x east, y south.
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

pub const CHUNK_SIDE: u32 = 32;
pub const DEFAULT_SIDE: u32 = 512;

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
#[serde(deny_unknown_fields)]
pub struct TileEdit {
    pub x: u32,
    pub y: u32,
    pub terrain: Terrain,
}

pub(crate) struct Map {
    pub(crate) width: u32,
    pub(crate) height: u32,
    seed: u64,
    edits: BTreeMap<(u32, u32), Terrain>,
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
        }
    }

    pub(crate) fn contains(&self, x: u32, y: u32) -> bool {
        x < self.width && y < self.height
    }

    fn base(&self, x: u32, y: u32) -> Terrain {
        // Seeded patches with gently irregular edges. No floating-point math,
        // iteration-order dependency, or mutable generator cursor per chunk.
        let jitter = mix(self.seed ^ ((x as u64) << 32 | y as u64));
        let ax = (u64::from(x) + (jitter & 3)) / 10;
        let ay = (u64::from(y) + ((jitter >> 2) & 3)) / 10;
        let sample = mix(self.seed ^ ((ax << 32) | ay));
        match sample % 24 {
            0..=8 => Terrain::Grassland,
            9..=13 => Terrain::Forest,
            14..=16 => Terrain::Mountain,
            17..=18 => Terrain::River,
            19..=20 => Terrain::Desert,
            21..=22 => Terrain::Snow,
            _ => Terrain::Mana,
        }
    }

    pub(crate) fn tile(&self, x: u32, y: u32) -> Option<Terrain> {
        self.contains(x, y).then(|| {
            self.edits
                .get(&(x, y))
                .copied()
                .unwrap_or_else(|| self.base(x, y))
        })
    }

    pub(crate) fn paint(&mut self, x: u32, y: u32, terrain: Terrain) -> bool {
        if !self.contains(x, y) {
            return false;
        }
        if self.base(x, y) == terrain {
            self.edits.remove(&(x, y));
        } else {
            self.edits.insert((x, y), terrain);
        }
        true
    }

    pub(crate) fn chunk(&self, cx: u32, cy: u32) -> Vec<Terrain> {
        let (Some(left), Some(top)) = (cx.checked_mul(CHUNK_SIDE), cy.checked_mul(CHUNK_SIDE))
        else {
            return Vec::new();
        };
        if !self.contains(left, top) {
            return Vec::new();
        }
        let mut out = Vec::with_capacity((CHUNK_SIDE * CHUNK_SIDE) as usize);
        for y in top..self.height.min(top.saturating_add(CHUNK_SIDE)) {
            for x in left..self.width.min(left.saturating_add(CHUNK_SIDE)) {
                out.push(self.tile(x, y).expect("range checked on both axes"));
            }
        }
        out
    }

    pub(crate) fn edits(&self) -> Vec<TileEdit> {
        self.edits
            .iter()
            .map(|(&(x, y), &terrain)| TileEdit { x, y, terrain })
            .collect()
    }
}
