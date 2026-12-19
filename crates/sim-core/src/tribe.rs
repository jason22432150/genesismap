//! Stable tribe identity, initial population bounds and snapshot validation.
use crate::{map::Map, Economy, Species, Terrain, Tile};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

pub const DEFAULT_TRIBE_SIZE: u16 = 20;
pub const MAX_TRIBE_SIZE: u16 = 100;
pub const MAX_TRIBES: usize = 1_000;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Tribe {
    pub id: u64,
    pub species: Species,
    pub x: u32,
    pub y: u32,
    pub economy: Economy,
}

pub(crate) fn validate_all(tribes: &[Tribe], map: &Map) -> Result<(), String> {
    if tribes.len() > MAX_TRIBES {
        return Err("too many tribes".into());
    }
    let mut homes = BTreeSet::new();
    let mut claimed = BTreeSet::new();
    for (index, tribe) in tribes.iter().enumerate() {
        if tribe.id != index as u64 + 1
            || !map.passable(tribe.x, tribe.y)
            || !homes.insert((tribe.x, tribe.y))
            || !tribe
                .economy
                .validate(tribe.x, tribe.y, map.width, map.height)
        {
            return Err("invalid tribe id/order/home/economy".into());
        }
        if let Some(nation) = tribe.economy.nation {
            let claim = nation.territory;
            // Individual validation above limits each claim to nine cells.
            for y in claim.min_y..=claim.max_y {
                for x in claim.min_x..=claim.max_x {
                    if !claimed.insert((x, y)) {
                        return Err("overlapping national territories".into());
                    }
                }
            }
        }
    }
    Ok(())
}

pub(crate) fn allows_tile(tribes: &[Tribe], (x, y): (u32, u32), tile: Tile) -> bool {
    tile.terrain != Terrain::River || !tribes.iter().any(|tribe| tribe.x == x && tribe.y == y)
}
