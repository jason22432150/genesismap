//! Bounded local housing and inventory decisions. Construction is routed
//! through the same validated BuildAt command as manual placement.
use super::{
    check_build_at, distance, find_harvest, live_member, Activity, Building, Commodity, Economy,
    EconomyEvent, EventKind, Map, Resident, Tribe, TribeAction,
};
use crate::{CombatDuty, NEED_MAX};
use serde::{Deserialize, Serialize};

const HOUSING_CAPACITY: u16 = 20;
const LEGACY_HOUSING_CAPACITY: u16 = 8;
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
    if economy
        .placed
        .iter()
        .any(|p| p.building == Building::Settlement)
    {
        HOUSING_CAPACITY
    } else if economy.settlement {
        LEGACY_HOUSING_CAPACITY
    } else {
        0
    }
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

fn site_distance(tribe: &Tribe, building: Building, x: u32, y: u32) -> u64 {
    tribe
        .economy
        .placed
        .iter()
        .find(|p| p.building == building)
        .map_or_else(|| distance(tribe.x, tribe.y, x, y), |p| p.distance_to(x, y))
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
    // Stable traversal with a rotating priority; no extra per-resident queues
    // or allocations. Ordinary movement remains free for unsheltered actors.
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
        let tribe = &mut tribes[i];
        if tribe.economy.lodging_used >= tribe.economy.lodging_capacity()
            || resident.health == 0
            || resident.age_ticks < 20
            || resident.hunger >= 55
            || resident.energy > 80
            || !map.passable(resident.x, resident.y)
        {
            continue;
        }
        let away = site_distance(tribe, Building::Settlement, resident.x, resident.y);
        let phase = tick.wrapping_add(resident.id);
        if away == 0 {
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
        // Ordinary behavior moves on phase 0 (mod 4). Housing never grants a
        // second move on that tick, never teleports, and never interrupts
        // eating or critical hunger. A blocked path leaves normal needs intact.
        if away > SHELTER_REACH || !(48..=70).contains(&resident.energy) || phase % 4 != 2 {
            continue;
        }
        let (x, y) = (resident.x, resident.y);
        let candidates = [
            x.checked_sub(1).map(|next| (next, y)),
            y.checked_sub(1).map(|next| (x, next)),
            x.checked_add(1).map(|next| (next, y)),
            y.checked_add(1).map(|next| (x, next)),
        ];
        if let Some((nx, ny)) = candidates.into_iter().flatten().find(|&(nx, ny)| {
            map.passable(nx, ny) && site_distance(tribe, Building::Settlement, nx, ny) < away
        }) {
            resident.x = nx;
            resident.y = ny;
            resident.energy = resident.energy.saturating_sub(1);
            resident.nav = Default::default();
            resident.activity = Activity::Exploring;
            if site_distance(tribe, Building::Settlement, nx, ny) == 0 {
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
            if let Some(step) = work_step(map, tribe.id, residents, tick, Destination::Cell(x, y)) {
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
        .find_map(|(kind, _)| material_step(map, tribe, residents, tick, kind))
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
            work_step(map, tribe.id, residents, tick, target)
        })?;
    let r = &mut residents[step.2];
    (r.x, r.y) = (step.3, step.4);
    r.energy = r.energy.saturating_sub(1);
    r.nav = Default::default();
    r.activity = Activity::Working;
    Some(EventKind::Moved {
        id: r.id,
        x: r.x,
        y: r.y,
    })
}
