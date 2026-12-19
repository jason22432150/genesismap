//! Authoritative placement constraints for explicitly anchored structures.
//! Legacy compact facilities remain at their camp, without relocating old saves.
use crate::{map::Map, Building, EconomyRejection, EditError, Terrain, Tile, Tribe};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

const MAX_BUILD_REACH: u64 = 6;
const MAX_HEIGHT_SPREAD: i16 = 2;
type Cell = (u32, u32);

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PlacedBuilding {
    pub building: Building,
    /// Northwest cell; the extent grows east and south.
    pub x: u32,
    pub y: u32,
    pub width: u32,
    pub height: u32,
    /// Highest ground elevation across the footprint, in native map units.
    pub elevation: i16,
}

impl PlacedBuilding {
    fn new(building: Building, x: u32, y: u32) -> Self {
        let (width, height) = building.footprint();
        Self {
            building,
            x,
            y,
            width,
            height,
            elevation: 0,
        }
    }

    pub fn contains(self, x: u32, y: u32) -> bool {
        x.checked_sub(self.x).is_some_and(|dx| dx < self.width)
            && y.checked_sub(self.y).is_some_and(|dy| dy < self.height)
    }

    fn cells(self) -> impl Iterator<Item = Cell> {
        let right = self.x.saturating_add(self.width);
        let bottom = self.y.saturating_add(self.height);
        (self.y..bottom).flat_map(move |y| (self.x..right).map(move |x| (x, y)))
    }

    pub(crate) fn distance_to(self, x: u32, y: u32) -> u64 {
        let right = self.x.saturating_add(self.width.saturating_sub(1));
        let bottom = self.y.saturating_add(self.height.saturating_sub(1));
        u64::from(x.abs_diff(x.clamp(self.x, right)))
            + u64::from(y.abs_diff(y.clamp(self.y, bottom)))
    }
}

pub(crate) fn building_at(tribes: &[Tribe], x: u32, y: u32) -> Option<(u64, PlacedBuilding)> {
    tribes.iter().find_map(|tribe| {
        tribe
            .economy
            .placed
            .iter()
            .copied()
            .find(|placed| placed.contains(x, y))
            .map(|placed| (tribe.id, placed))
    })
}

fn foundation_height(
    map: &Map,
    tribe: &Tribe,
    plan: PlacedBuilding,
) -> Result<i16, EconomyRejection> {
    use EconomyRejection as E;
    if (plan.width, plan.height) != plan.building.footprint()
        || plan.x >= map.width
        || plan.y >= map.height
        || plan.width > map.width - plan.x
        || plan.height > map.height - plan.y
    {
        return Err(E::FootprintOutside);
    }
    let mut high = i16::MIN;
    let mut low = i16::MAX;
    for (x, y) in plan.cells() {
        let reach = u64::from(tribe.x.abs_diff(x)) + u64::from(tribe.y.abs_diff(y));
        if reach > MAX_BUILD_REACH {
            return Err(E::FootprintOutOfReach);
        }
        let tile = map.tile(x, y).ok_or(E::FootprintOutside)?;
        if tile.terrain == Terrain::River {
            return Err(E::FootprintBlocked);
        }
        if tile.deposit.is_some() {
            return Err(E::FootprintDeposit);
        }
        high = high.max(tile.elevation);
        low = low.min(tile.elevation);
    }
    if high - low > MAX_HEIGHT_SPREAD {
        return Err(E::FootprintUnlevel);
    }
    Ok(high)
}

pub(crate) fn check_ground(
    map: &Map,
    tribes: &[Tribe],
    tribe: &Tribe,
    building: Building,
    x: u32,
    y: u32,
) -> Result<PlacedBuilding, EconomyRejection> {
    let mut plan = PlacedBuilding::new(building, x, y);
    plan.elevation = foundation_height(map, tribe, plan)?;
    if plan.cells().any(|(x, y)| {
        tribes.iter().any(|tribe| (tribe.x, tribe.y) == (x, y))
            || building_at(tribes, x, y).is_some()
    }) {
        return Err(EconomyRejection::FootprintOverlap);
    }
    if plan.cells().any(|(x, y)| {
        map.ecology_at(x, y).is_some_and(|source| {
            source.available > 0 && source.kind != crate::EcologyKind::Wildlife
        })
    }) {
        return Err(EconomyRejection::FootprintDeposit);
    }
    Ok(plan)
}

pub(crate) fn validate_layout(tribes: &[Tribe], map: &Map) -> Result<(), String> {
    let mut occupied: BTreeSet<_> = tribes.iter().map(|tribe| (tribe.x, tribe.y)).collect();
    for tribe in tribes {
        for &placement in &tribe.economy.placed {
            let elevation = foundation_height(map, tribe, placement)
                .map_err(|reason| format!("invalid explicit building footprint: {reason:?}"))?;
            if elevation != placement.elevation {
                return Err(
                    "explicit building foundation elevation does not match its terrain".into(),
                );
            }
            if placement.cells().any(|cell| !occupied.insert(cell)) {
                return Err("overlapping building footprints or camps".into());
            }
        }
    }
    Ok(())
}

/// A bounded native geometry index for validation of an atomic editor batch.
/// It is not a movement obstacle map; NPC traversal rules stay unchanged.
pub(crate) struct ProtectedTiles {
    homes: BTreeSet<Cell>,
    buildings: BTreeSet<Cell>,
}

impl ProtectedTiles {
    pub(crate) fn new(tribes: &[Tribe]) -> Self {
        Self {
            homes: tribes.iter().map(|tribe| (tribe.x, tribe.y)).collect(),
            buildings: tribes
                .iter()
                .flat_map(|tribe| &tribe.economy.placed)
                .flat_map(|placement| placement.cells())
                .collect(),
        }
    }

    pub(crate) fn validate(&self, at: Cell, before: Tile, after: Tile) -> Result<(), EditError> {
        if after.terrain == Terrain::River && self.homes.contains(&at) {
            return Err(EditError::ProtectedHome);
        }
        if (after.terrain == Terrain::River
            || after.deposit.is_some()
            || after.elevation != before.elevation)
            && self.buildings.contains(&at)
        {
            return Err(EditError::ProtectedFootprint);
        }
        Ok(())
    }
}
