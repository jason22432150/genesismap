//! Bounded local housing and inventory decisions. Construction is routed
//! through the same validated BuildAt command as manual placement.
use super::{
    check_build_at, distance, find_harvest, live_member, Activity, Building, Commodity, Economy,
    EconomyEvent, EventKind, Map, Resident, ResidentialExpansion, Tribe, TribeAction,
    MAX_RESIDENCES,
};
use crate::{
    footprint::{ResidentialSites, RESIDENTIAL_REACH},
    CombatDuty, PlacedBuilding, NEED_MAX,
};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

const HOUSING_CAPACITY: u16 = 20;
const LEGACY_HOUSING_CAPACITY: u16 = 8;
const RESIDENCE_CAPACITY: u16 = 20;
const SITE_SEARCH: i64 = 5;
const SHELTER_REACH: u64 = 5;
const EQUIPMENT_CAPACITY: u16 = 12;
const PLANK_RESERVE: u32 = 2;
const STONE_RESERVE: u32 = 6;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EquipmentKind {
    WorkKit,
    GuardKit,
}

/// Abstract game inventory, not real implements or instructions.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct EquipmentStock {
    pub work_kits: u16,
    pub guard_kits: u16,
}

impl EquipmentStock {
    pub fn is_empty(&self) -> bool {
        self.work_kits == 0 && self.guard_kits == 0
    }

    pub(super) fn valid(&self) -> bool {
        u32::from(self.work_kits) + u32::from(self.guard_kits) <= u32::from(EQUIPMENT_CAPACITY)
    }

    fn has_room(self) -> bool {
        self.valid() && self.work_kits + self.guard_kits < EQUIPMENT_CAPACITY
    }
}

pub(super) fn lodging_capacity(economy: &Economy) -> u16 {
    let center = if economy
        .placed
        .iter()
        .any(|p| p.building == Building::Settlement)
    {
        HOUSING_CAPACITY
    } else if economy.settlement {
        LEGACY_HOUSING_CAPACITY
    } else {
        0
    };
    center.saturating_add(
        u16::try_from(economy.residence_count())
            .unwrap_or(u16::MAX)
            .saturating_mul(RESIDENCE_CAPACITY),
    )
}

fn demand(map: &Map, tribe: &Tribe, residents: &[Resident], alive: usize) -> ResidentialExpansion {
    use ResidentialExpansion as E;
    if !map.ecology_enabled() {
        E::EcologyDisabled
    } else if alive == 0 {
        E::NoResidents
    } else if !tribe.economy.settlement {
        E::NeedsSettlement
    } else if alive <= usize::from(tribe.economy.lodging_capacity()) {
        E::EnoughHousing
    } else if tribe.economy.residence_count() >= MAX_RESIDENCES {
        E::ResidenceLimit
    } else if food_stress(tribe.id, residents, alive) {
        E::PausedForFood
    } else {
        E::Ready
    }
}

// Pre-filter the actual tribe's geographically eligible workers once, then
// each candidate uses just its four tile lookups rather than a population scan.
fn worker_coverage(map: &Map, tribe: &Tribe, residents: &[Resident]) -> BTreeSet<(u32, u32)> {
    residents
        .iter()
        .filter(|r| {
            live_member(r, tribe.id)
                && r.age_ticks >= 20
                && r.energy > 10
                && r.hunger < 90
                && distance(tribe.x, tribe.y, r.x, r.y) <= RESIDENTIAL_REACH + 1
                && map.passable(r.x, r.y)
        })
        .flat_map(|r| {
            [
                Some((r.x, r.y)),
                r.x.checked_sub(1).map(|x| (x, r.y)),
                r.y.checked_sub(1).map(|y| (r.x, y)),
                r.x.checked_add(1).map(|x| (x, r.y)),
                r.y.checked_add(1).map(|y| (r.x, y)),
            ]
            .into_iter()
            .flatten()
        })
        .collect()
}

struct HouseWalker {
    index: usize,
    id: u64,
    origin: (u32, u32),
    neighbors: [Option<(u32, u32)>; 4],
}

fn house_walkers(map: &Map, tribe: &Tribe, residents: &[Resident], tick: u64) -> Vec<HouseWalker> {
    residents
        .iter()
        .enumerate()
        .filter_map(|(index, r)| {
            if !live_member(r, tribe.id)
                || r.age_ticks < 20
                || r.hunger >= 65
                || r.energy <= 26
                || !matches!(tick.wrapping_add(r.id) % 4, 1 | 3)
                || distance(tribe.x, tribe.y, r.x, r.y) > RESIDENTIAL_REACH + 9
                || !map.passable(r.x, r.y)
            {
                return None;
            }
            let (x, y) = (r.x, r.y);
            let neighbors = [
                x.checked_sub(1).map(|n| (n, y)),
                y.checked_sub(1).map(|n| (x, n)),
                x.checked_add(1).map(|n| (n, y)),
                y.checked_add(1).map(|n| (x, n)),
            ]
            .map(|cell| cell.filter(|&(nx, ny)| map.passable(nx, ny)));
            Some(HouseWalker {
                index,
                id: r.id,
                origin: (x, y),
                neighbors,
            })
        })
        .collect()
}

fn walk_to_house(
    walkers: &[HouseWalker],
    placement: PlacedBuilding,
) -> Option<(u64, u64, usize, u32, u32)> {
    walkers
        .iter()
        .filter_map(|r| {
            let away = placement.distance_to(r.origin.0, r.origin.1);
            if !(2..=9).contains(&away) {
                return None;
            }
            r.neighbors
                .into_iter()
                .flatten()
                .find(|&(nx, ny)| placement.distance_to(nx, ny) < away)
                .map(|(nx, ny)| (away, r.id, r.index, nx, ny))
        })
        .min()
}

pub(super) fn residential_expansion_status(
    map: &Map,
    tribes: &[Tribe],
    tribe: &Tribe,
    residents: &[Resident],
) -> ResidentialExpansion {
    use ResidentialExpansion as E;
    let alive = residents
        .iter()
        .filter(|r| live_member(r, tribe.id))
        .count();
    let pressure = demand(map, tribe, residents, alive);
    if pressure != E::Ready {
        return pressure;
    }
    let sites = ResidentialSites::new(map, tribes, tribe);
    if sites.find(|_| true).is_none() {
        return E::NoSuitablePlot;
    }
    if tribe.economy.build_stock(Building::Residence).is_err() {
        return E::NeedsMaterials;
    }
    let coverage = worker_coverage(map, tribe, residents);
    if coverage.is_empty()
        || sites
            .find(|placement| placement.cells().any(|cell| coverage.contains(&cell)))
            .is_none()
    {
        return E::NeedsWorker;
    }
    E::Ready
}

pub(super) enum HousingOrder {
    Action(TribeAction),
    Approach(EventKind),
}

pub(super) fn plan_housing(
    map: &Map,
    tribes: &[Tribe],
    tribe: &Tribe,
    residents: &mut [Resident],
    alive: usize,
    tick: u64,
) -> Option<HousingOrder> {
    if demand(map, tribe, residents, alive) != ResidentialExpansion::Ready {
        return None;
    }
    let sites = ResidentialSites::new(map, tribes, tribe);
    let (wood, stone) = Building::Residence.cost();
    let lacking = [
        (
            Commodity::Wood,
            wood.saturating_sub(tribe.economy.stock.wood),
        ),
        (
            Commodity::Stone,
            stone.saturating_sub(tribe.economy.stock.stone),
        ),
    ];
    if lacking.iter().any(|(_, amount)| *amount > 0) {
        sites.find(|_| true)?; // Do not stockpile for a house with no available site.
        for (kind, needed) in lacking {
            if needed == 0 {
                continue;
            }
            if let Some(action) = find_harvest(map, tribe, residents, kind, needed) {
                return Some(HousingOrder::Action(action));
            }
        }
        return lacking
            .into_iter()
            .filter(|(_, amount)| *amount > 0)
            .find_map(|(kind, _)| material_step(map, tribe, residents, tick, kind, true))
            .map(|step| HousingOrder::Approach(advance_worker(residents, step)));
    }
    let coverage = worker_coverage(map, tribe, residents);
    if !coverage.is_empty() {
        if let Some(placement) =
            sites.find(|placement| placement.cells().any(|cell| coverage.contains(&cell)))
        {
            return Some(HousingOrder::Action(TribeAction::BuildAt {
                tribe_id: tribe.id,
                building: Building::Residence,
                x: placement.x,
                y: placement.y,
            }));
        }
    }
    let walkers = house_walkers(map, tribe, residents, tick);
    if walkers.is_empty() {
        return None;
    }
    let mut approach = None;
    sites.find(|placement| {
        // Walk a previously eligible actor toward the first reachable plot.
        approach = walk_to_house(&walkers, placement);
        approach.is_some()
    });
    approach.map(|step| HousingOrder::Approach(advance_worker(residents, step)))
}

pub(super) fn build_order(
    map: &Map,
    tribes: &[Tribe],
    tribe: &Tribe,
    residents: &[Resident],
    building: Building,
) -> Option<TribeAction> {
    let (hx, hy) = (i64::from(tribe.x), i64::from(tribe.y));
    // At most a small, fixed neighborhood. Shortest northwest-anchor distance
    // first, with stable clockwise-independent row/column ties.
    for radius in 1..=SITE_SEARCH {
        for dy in -radius..=radius {
            let dx = radius - dy.abs();
            let candidates = if dx == 0 {
                [Some(0), None]
            } else {
                [Some(-dx), Some(dx)]
            };
            for dx in candidates.into_iter().flatten() {
                let (Ok(x), Ok(y)) = (u32::try_from(hx + dx), u32::try_from(hy + dy)) else {
                    continue;
                };
                if check_build_at(map, tribes, residents, tribe.id, building, x, y).is_ok() {
                    return Some(TribeAction::BuildAt {
                        tribe_id: tribe.id,
                        building,
                        x,
                        y,
                    });
                }
            }
        }
    }
    None
}

struct LodgingSite {
    destination: Destination,
    capacity: u16,
    used: u16,
}

fn site_distance(tribe: &Tribe, building: Building, x: u32, y: u32) -> u64 {
    tribe
        .economy
        .placed
        .iter()
        .find(|p| p.building == building)
        .map_or_else(|| distance(tribe.x, tribe.y, x, y), |p| p.distance_to(x, y))
}

fn lodging_sites(tribe: &Tribe) -> Vec<LodgingSite> {
    let economy = &tribe.economy;
    let mut sites = Vec::new();
    if let Some(center) = economy
        .placed
        .iter()
        .find(|p| p.building == Building::Settlement)
    {
        sites.push(LodgingSite {
            destination: Destination::Footprint(*center),
            capacity: HOUSING_CAPACITY,
            used: 0,
        });
    } else if economy.settlement {
        sites.push(LodgingSite {
            destination: Destination::Cell(tribe.x, tribe.y),
            capacity: LEGACY_HOUSING_CAPACITY,
            used: 0,
        });
    }
    sites.extend(economy.placed.iter().filter_map(|placement| {
        (placement.building == Building::Residence).then_some(LodgingSite {
            destination: Destination::Footprint(*placement),
            capacity: RESIDENCE_CAPACITY,
            used: 0,
        })
    }));
    sites
}

pub(super) fn shelter(
    map: &Map,
    tribes: &mut [Tribe],
    residents: &mut [Resident],
    tick: u64,
    events: &mut Vec<EventKind>,
) {
    for tribe in tribes.iter_mut() {
        tribe.economy.lodging_used = 0;
    }
    if residents.is_empty() {
        return;
    }
    // Initialize only for tribes that can actually use a bed this tick.
    let mut sites = (0..tribes.len())
        .map(|_| None::<Vec<LodgingSite>>)
        .collect::<Vec<_>>();
    // Stable traversal with a rotating priority. Each footprint pays its own
    // bed capacity; the stored aggregate remains the UI's actual utilization.
    let count = residents.len();
    let start = (tick % count as u64) as usize;
    for offset in 0..count {
        let resident = &mut residents[(start + offset) % count];
        let Some(id) = resident.tribe_id else {
            continue;
        };
        let Ok(i) = tribes.binary_search_by_key(&id, |t| t.id) else {
            continue;
        };
        if resident.health == 0
            || resident.age_ticks < 20
            || resident.hunger >= 55
            || resident.energy > 80
            || !map.passable(resident.x, resident.y)
        {
            continue;
        }
        let tribe = &mut tribes[i];
        let sites = sites[i].get_or_insert_with(|| lodging_sites(tribe));
        let (x, y) = (resident.x, resident.y);
        let phase = tick.wrapping_add(resident.id);
        if let Some(site) = sites
            .iter_mut()
            .find(|site| site.used < site.capacity && site.destination.distance(x, y) == 0)
        {
            site.used += 1;
            tribe.economy.lodging_used += 1;
            if phase % 8 == 2 && resident.energy < 72 {
                resident.energy = resident.energy.saturating_add(18).min(NEED_MAX);
                resident.activity = Activity::Resting;
                events.push(EventKind::Economy {
                    event: EconomyEvent::Lodged {
                        tribe_id: id,
                        resident_id: resident.id,
                    },
                });
            }
            continue;
        }
        // Ordinary behavior uses phase 0. The expansion worker also avoids
        // phase 2, so no actor can teleport or receive duplicate house moves.
        if !(48..=70).contains(&resident.energy) || phase % 4 != 2 {
            continue;
        }
        let neighbors = [
            x.checked_sub(1).map(|next| (next, y)),
            y.checked_sub(1).map(|next| (x, next)),
            x.checked_add(1).map(|next| (next, y)),
            y.checked_add(1).map(|next| (x, next)),
        ];
        let best = sites
            .iter()
            .enumerate()
            .filter_map(|(index, site)| {
                let away = site.destination.distance(x, y);
                if site.used >= site.capacity || !(1..=SHELTER_REACH).contains(&away) {
                    return None;
                }
                neighbors
                    .into_iter()
                    .flatten()
                    .find(|&(nx, ny)| {
                        map.passable(nx, ny) && site.destination.distance(nx, ny) < away
                    })
                    .map(|(nx, ny)| (away, index, nx, ny))
            })
            .min();
        if let Some((_, index, nx, ny)) = best {
            resident.x = nx;
            resident.y = ny;
            resident.energy = resident.energy.saturating_sub(1);
            resident.nav = Default::default();
            resident.activity = Activity::Exploring;
            if sites[index].destination.distance(nx, ny) == 0 {
                sites[index].used += 1;
                tribe.economy.lodging_used += 1;
            }
            events.push(EventKind::Moved {
                id: resident.id,
                x: nx,
                y: ny,
            });
        }
    }
}

fn food_stress(tribe_id: u64, residents: &[Resident], alive: usize) -> bool {
    alive > 0
        && residents
            .iter()
            .filter(|r| live_member(r, tribe_id) && r.hunger >= 75)
            .count()
            * 3
            >= alive
}

pub(super) fn food_window(tribe_id: u64, tick: u64, residents: &[Resident], alive: usize) -> bool {
    // Preserve a regular logistics window even when a small ration pool is
    // immediately consumed. Measurable hunger still overrides the schedule.
    ((tick / super::TOWN_INTERVAL).wrapping_add(tribe_id)).is_multiple_of(2)
        || food_stress(tribe_id, residents, alive)
}

fn wanted(tribe: &Tribe, residents: &[Resident], alive: usize) -> Option<EquipmentKind> {
    let economy = &tribe.economy;
    if !economy.workshop
        || alive == 0
        || !economy.equipment.has_room()
        || food_stress(tribe.id, residents, alive)
    {
        return None;
    }
    let guards = residents
        .iter()
        .filter(|r| live_member(r, tribe.id) && r.combat_duty == CombatDuty::Guard)
        .take(4)
        .count() as u16;
    let workers = (alive as u16).saturating_sub(guards).min(8);
    // One batch per quiet interval; never make gear faster than the tribe can
    // feed itself. Stable alternating priority stops one category hogging work.
    match (
        economy.equipment.work_kits < workers,
        economy.equipment.guard_kits < guards,
    ) {
        (true, true) if economy.equipment.guard_kits < economy.equipment.work_kits => {
            Some(EquipmentKind::GuardKit)
        }
        (true, _) => Some(EquipmentKind::WorkKit),
        (false, true) => Some(EquipmentKind::GuardKit),
        (false, false) => None,
    }
}

pub(super) fn try_equipment(
    map: &Map,
    tribe: &mut Tribe,
    residents: &mut [Resident],
    alive: usize,
) -> Option<EconomyEvent> {
    let kind = wanted(tribe, residents, alive)?;
    if tribe.economy.stock.planks <= PLANK_RESERVE || tribe.economy.stock.stone <= STONE_RESERVE {
        return None;
    }
    let index = residents.iter().position(|r| {
        live_member(r, tribe.id)
            && r.age_ticks >= 20
            && r.hunger < 70
            && r.energy > 24
            && map.passable(r.x, r.y)
            && site_distance(tribe, Building::Workshop, r.x, r.y) <= 1
    })?;
    // Two existing virtual counters -> one abstract equipment unit. Keep
    // spare processed goods and never consume food, raw wood, or building
    // reserves. Equipment does not modify real-world concepts or combat rules.
    let stock = &mut tribe.economy.stock;
    stock.planks -= 1;
    stock.stone -= 1;
    match kind {
        EquipmentKind::WorkKit => tribe.economy.equipment.work_kits += 1,
        EquipmentKind::GuardKit => tribe.economy.equipment.guard_kits += 1,
    }
    let resident = &mut residents[index];
    resident.activity = Activity::Working;
    resident.energy = resident.energy.saturating_sub(2);
    Some(EconomyEvent::EquipmentCrafted {
        tribe_id: tribe.id,
        resident_id: resident.id,
        kind,
    })
}

pub(super) fn gather_spare(
    map: &Map,
    tribe: &Tribe,
    residents: &[Resident],
    alive: usize,
) -> Option<TribeAction> {
    wanted(tribe, residents, alive)?;
    if tribe.economy.stock.planks <= PLANK_RESERVE {
        return None;
    }
    find_harvest(
        map,
        tribe,
        residents,
        Commodity::Stone,
        (STONE_RESERVE + 2).saturating_sub(tribe.economy.stock.stone),
    )
}

#[derive(Clone, Copy)]
enum Destination {
    Cell(u32, u32),
    Footprint(crate::PlacedBuilding),
}
impl Destination {
    fn distance(self, x: u32, y: u32) -> u64 {
        match self {
            Self::Cell(tx, ty) => distance(tx, ty, x, y),
            Self::Footprint(p) => p.distance_to(x, y),
        }
    }
}

fn work_step(
    map: &Map,
    tribe_id: u64,
    residents: &[Resident],
    tick: u64,
    target: Destination,
    avoid_lodging_slot: bool,
) -> Option<(u64, u64, usize, u32, u32)> {
    residents
        .iter()
        .enumerate()
        .filter_map(|(i, r)| {
            if !live_member(r, tribe_id)
                || r.age_ticks < 20
                || r.hunger >= 65
                || r.energy <= 26
                || tick.wrapping_add(r.id).is_multiple_of(4)
                || (avoid_lodging_slot && tick.wrapping_add(r.id) % 4 == 2)
                || !map.passable(r.x, r.y)
            {
                return None;
            }
            let away = target.distance(r.x, r.y);
            if !(2..=9).contains(&away) {
                return None;
            }
            let (x, y) = (r.x, r.y);
            [
                x.checked_sub(1).map(|n| (n, y)),
                y.checked_sub(1).map(|n| (x, n)),
                x.checked_add(1).map(|n| (n, y)),
                y.checked_add(1).map(|n| (x, n)),
            ]
            .into_iter()
            .flatten()
            .find(|&(nx, ny)| map.passable(nx, ny) && target.distance(nx, ny) < away)
            .map(|(nx, ny)| (away, r.id, i, nx, ny))
        })
        .min()
}

fn material_step(
    map: &Map,
    tribe: &Tribe,
    residents: &[Resident],
    tick: u64,
    item: Commodity,
    avoid_lodging_slot: bool,
) -> Option<(u64, u64, usize, u32, u32)> {
    let source = item.resource()?;
    let reach = super::CAMP_REACH;
    let mut best = None;
    for y in tribe.y.saturating_sub(reach)..=(tribe.y + reach).min(map.height - 1) {
        for x in tribe.x.saturating_sub(reach)..=(tribe.x + reach).min(map.width - 1) {
            if distance(tribe.x, tribe.y, x, y) > u64::from(reach)
                || !map.passable(x, y)
                || map.resource_at(x, y, source) == 0
            {
                continue;
            }
            if let Some(step) = work_step(
                map,
                tribe.id,
                residents,
                tick,
                Destination::Cell(x, y),
                avoid_lodging_slot,
            ) {
                if best.is_none_or(|old| step < old) {
                    best = Some(step);
                }
            }
        }
    }
    best
}

/// A single bounded movement toward a resource or workshop when an ordinary
/// town order has no nearby worker. Cannot move an NPC that already used its
/// ordinary action this tick, and hunger/rest always take precedence.
pub(super) fn seek_work(
    map: &Map,
    tribe: &Tribe,
    residents: &mut [Resident],
    alive: usize,
    tick: u64,
) -> Option<EventKind> {
    let e = &tribe.economy;
    let (wood_need, stone_need) = e.choose_plan().map_or((0, 0), Building::cost);
    let equipment = wanted(tribe, residents, alive).is_some() && e.stock.planks > PLANK_RESERVE;
    let materials = [
        (
            Commodity::Food,
            e.stock.food < (alive as u32).clamp(2, 5)
                && food_window(tribe.id, tick, residents, alive),
        ),
        (
            Commodity::Wood,
            e.stock.wood < wood_need || (e.workshop && e.stock.planks < 8 && e.stock.wood < 2),
        ),
        (
            Commodity::Stone,
            e.stock.stone < stone_need || (equipment && e.stock.stone <= STONE_RESERVE),
        ),
    ];
    let step = materials
        .into_iter()
        .filter(|&(_, needed)| needed)
        .find_map(|(kind, _)| material_step(map, tribe, residents, tick, kind, false))
        .or_else(|| {
            if !equipment || e.stock.stone <= STONE_RESERVE {
                return None;
            }
            let target = e
                .placed
                .iter()
                .find(|p| p.building == Building::Workshop)
                .copied()
                .map_or(Destination::Cell(tribe.x, tribe.y), Destination::Footprint);
            work_step(map, tribe.id, residents, tick, target, false)
        })?;
    Some(advance_worker(residents, step))
}

pub(super) fn seek_trade_material(
    map: &Map,
    tribe: &Tribe,
    residents: &mut [Resident],
    tick: u64,
    item: Commodity,
) -> Option<EventKind> {
    let step = material_step(map, tribe, residents, tick, item, false)?;
    Some(advance_worker(residents, step))
}
fn advance_worker(residents: &mut [Resident], step: (u64, u64, usize, u32, u32)) -> EventKind {
    let r = &mut residents[step.2];
    (r.x, r.y) = (step.3, step.4);
    r.energy = r.energy.saturating_sub(1);
    r.nav = Default::default();
    r.activity = Activity::Working;
    EventKind::Moved {
        id: r.id,
        x: r.x,
        y: r.y,
    }
}
