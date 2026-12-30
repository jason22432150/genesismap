//! Authoritative placement constraints for explicitly anchored structures.
//! Legacy compact facilities remain at their camp, without relocating old saves.
use crate::{map::Map, Building, EconomyRejection, EditError, Terrain, Tile, Tribe};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

const MAX_BUILD_REACH: u64 = 6;
pub(crate) const RESIDENTIAL_REACH: u64 = 14;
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

    pub(crate) fn cells(self) -> impl Iterator<Item = Cell> {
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
    if plan.width == 0
        || plan.height == 0
        || plan.x >= map.width
        || plan.y >= map.height
        || plan.width > map.width - plan.x
        || plan.height > map.height - plan.y
    {
        return Err(E::FootprintOutside);
    }
    let reach_limit = if plan.building == Building::Residence {
        RESIDENTIAL_REACH
    } else {
        MAX_BUILD_REACH
    };
    let mut high = i16::MIN;
    let mut low = i16::MAX;
    for (x, y) in plan.cells() {
        let reach = u64::from(tribe.x.abs_diff(x)) + u64::from(tribe.y.abs_diff(y));
        if reach > reach_limit {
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

fn neighbors((x, y): Cell) -> impl Iterator<Item = Cell> {
    [
        x.checked_sub(1).map(|nx| (nx, y)),
        y.checked_sub(1).map(|ny| (x, ny)),
        x.checked_add(1).map(|nx| (nx, y)),
        y.checked_add(1).map(|ny| (x, ny)),
    ]
    .into_iter()
    .flatten()
}

fn attached(
    placement: PlacedBuilding,
    connected: &BTreeSet<Cell>,
    open_gap: impl Fn(Cell) -> bool,
) -> bool {
    placement.cells().any(|candidate| {
        neighbors(candidate).any(|neighbor| {
            connected.contains(&neighbor)
                || (open_gap(neighbor)
                    && neighbors(neighbor).any(|opposite| connected.contains(&opposite)))
        })
    })
}

/// A temporary local index per requested plan, not a map-wide tick scan.
/// Reuse it while pruning candidate anchors; do not repeatedly search every
/// world structure for each prospective cell.
pub(crate) struct ResidentialSites<'a> {
    map: &'a Map,
    tribe: &'a Tribe,
    occupied: BTreeSet<Cell>,
    frontage: BTreeSet<Cell>,
    foreign: BTreeSet<Cell>,
}

impl<'a> ResidentialSites<'a> {
    pub(crate) fn new(map: &'a Map, tribes: &[Tribe], tribe: &'a Tribe) -> Self {
        let mut result = Self {
            map,
            tribe,
            occupied: BTreeSet::new(),
            frontage: BTreeSet::new(),
            foreign: BTreeSet::new(),
        };
        let mut attached_to = BTreeSet::from([(tribe.x, tribe.y)]);
        let local = |(x, y): Cell| {
            u64::from(tribe.x.abs_diff(x)) + u64::from(tribe.y.abs_diff(y)) <= RESIDENTIAL_REACH + 2
        };
        for other in tribes.iter().filter(|other| {
            // Every existing footprint is within its own camp radius.
            u64::from(tribe.x.abs_diff(other.x)) + u64::from(tribe.y.abs_diff(other.y))
                <= 2 * RESIDENTIAL_REACH + 2
        }) {
            if local((other.x, other.y)) {
                result.occupied.insert((other.x, other.y));
            }
            for &placed in &other.economy.placed {
                for cell in placed.cells().filter(|&cell| local(cell)) {
                    result.occupied.insert(cell);
                    if other.id == tribe.id
                        && matches!(placed.building, Building::Settlement | Building::Residence)
                    {
                        attached_to.insert(cell);
                    }
                }
            }
            if other.id != tribe.id {
                if let Some(nation) = other.economy.nation {
                    let claim = nation.territory;
                    for y in claim.min_y..=claim.max_y {
                        for x in claim.min_x..=claim.max_x {
                            if local((x, y)) {
                                result.foreign.insert((x, y));
                            }
                        }
                    }
                }
            }
        }
        for site in attached_to {
            for gap @ (x, y) in neighbors(site) {
                result.frontage.insert(gap); // A shared edge is always connected.
                if !result.occupied.contains(&gap)
                    && !result.foreign.contains(&gap)
                    && map.tile(x, y).is_some_and(|tile| {
                        tile.terrain != Terrain::River && tile.deposit.is_none()
                    })
                    && map
                        .ecology_at(x, y)
                        .is_none_or(|source| source.available == 0)
                {
                    result.frontage.extend(neighbors(gap));
                }
            }
        }
        result
    }

    fn check(&self, x: u32, y: u32) -> Result<PlacedBuilding, EconomyRejection> {
        let mut plan = PlacedBuilding::new(Building::Residence, x, y);
        plan.elevation = foundation_height(self.map, self.tribe, plan)?;
        if plan.cells().any(|cell| self.occupied.contains(&cell)) {
            return Err(EconomyRejection::FootprintOverlap);
        }
        if plan.cells().any(|cell| self.foreign.contains(&cell)) {
            return Err(EconomyRejection::FootprintForeignClaim);
        }
        if !plan.cells().any(|cell| self.frontage.contains(&cell)) {
            return Err(EconomyRejection::FootprintDisconnected);
        }
        if plan.cells().any(|(x, y)| {
            self.map
                .ecology_at(x, y)
                .is_some_and(|source| source.available > 0)
        }) {
            return Err(EconomyRejection::FootprintDeposit);
        }
        Ok(plan)
    }

    /// Visit nearest northwest anchors first, then stable row/column order.
    /// Legal plans are bounded by the same geometry check as the command.
    pub(crate) fn find(
        &self,
        mut accept: impl FnMut(PlacedBuilding) -> bool,
    ) -> Option<PlacedBuilding> {
        let (cx, cy) = (i64::from(self.tribe.x), i64::from(self.tribe.y));
        for radius in 1..=RESIDENTIAL_REACH as i64 {
            for dy in -radius..=radius {
                let dx = radius - dy.abs();
                let choices = if dx == 0 {
                    [Some(0), None]
                } else {
                    [Some(-dx), Some(dx)]
                };
                for dx in choices.into_iter().flatten() {
                    let (Ok(x), Ok(y)) = (u32::try_from(cx + dx), u32::try_from(cy + dy)) else {
                        continue;
                    };
                    let trial = PlacedBuilding::new(Building::Residence, x, y);
                    if !trial.cells().any(|cell| self.frontage.contains(&cell)) {
                        continue;
                    }
                    if let Ok(plan) = self.check(x, y) {
                        if accept(plan) {
                            return Some(plan);
                        }
                    }
                }
            }
        }
        None
    }
}

pub(crate) fn check_ground(
    map: &Map,
    tribes: &[Tribe],
    tribe: &Tribe,
    building: Building,
    x: u32,
    y: u32,
) -> Result<PlacedBuilding, EconomyRejection> {
    if building == Building::Residence {
        return ResidentialSites::new(map, tribes, tribe).check(x, y);
    }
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

pub(crate) fn validate_layout(
    tribes: &[Tribe],
    map: &Map,
    snapshot_version: u32,
) -> Result<(), String> {
    let mut occupied: BTreeSet<_> = tribes.iter().map(|tribe| (tribe.x, tribe.y)).collect();
    for tribe in tribes {
        for &placement in &tribe.economy.placed {
            // v8 through v14 wrote the old two-cell warehouses. Preserve
            // their exact extent in newer saves rather than reserving a new
            // row that may already contain a building, camp or resources.
            let extent = (placement.width, placement.height);
            let valid_extent = match placement.building {
                Building::Warehouse => {
                    extent == (2, 1) || (snapshot_version >= 15 && extent == (2, 2))
                }
                building => extent == building.footprint(),
            };
            if !valid_extent {
                return Err("invalid explicit building footprint: FootprintOutside".into());
            }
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
    for tribe in tribes {
        let mut connected = BTreeSet::from([(tribe.x, tribe.y)]);
        let mut residences = Vec::new();
        for &plan in &tribe.economy.placed {
            match plan.building {
                Building::Settlement => connected.extend(plan.cells()),
                Building::Residence => residences.push(plan),
                _ => {}
            }
        }
        while !residences.is_empty() {
            let before = residences.len();
            residences.retain(|&house| {
                // Validate the historic geometry, not today's ownership or
                // transient gaps. Later borders/earthworks never unbuild.
                if !attached(house, &connected, |_| true) {
                    return true;
                }
                connected.extend(house.cells());
                false
            });
            if residences.len() == before {
                return Err("residential placement is disconnected from its settlement".into());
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
