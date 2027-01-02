//! Optional next-generation economy. Only native, tick-bound operations
//! change the existing community stock; the world never calls a provider.
use crate::{
    footprint,
    map::{mix, Map},
    Activity, AnimalSpecies, CombatDuty, Commodity, EventKind, Navigation, Resident, Terrain,
    Tribe,
};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet, VecDeque};

const PERIOD: u64 = 12;
const HISTORY: usize = 128;
const FARM_GROWTH: u8 = 4;
const MAX_HERD: u16 = 8;
const MAX_NUMBER: u64 = (1 << 53) - 1;
type Point = (u32, u32);

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum IndustryEventKind {
    Sowed,
    Harvested,
    FarmLost,
    PastureLost,
    Captured,
    HerdBorn,
    HerdSlaughtered,
    HerdFed,
    FamineStarted,
    FamineEnded,
    Sickened,
    Recovered,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct IndustryEvent {
    pub tick: u64,
    pub tribe: u64,
    pub kind: IndustryEventKind,
    pub amount: u16,
    pub worker: Option<u64>,
    pub position: Point,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Farm {
    pub position: Point,
    pub growth: u8,
    pub planted: bool,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Herd {
    pub species: AnimalSpecies,
    pub count: u16,
    pub fed_cycles: u8,
}
#[derive(Clone, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TownDevelopment {
    pub farm: Option<Farm>,
    pub pasture: Option<Point>,
    pub herd: Option<Herd>,
    pub harvested_food: u64,
    pub slaughtered_food: u64,
    pub famine: bool,
    pub sick: BTreeMap<u64, u64>,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct EconomyDevelopment {
    pub commerce: crate::Commerce,
    pub disease_enabled: bool,
    pub famine_enabled: bool,
    pub towns: BTreeMap<u64, TownDevelopment>,
    pub history: VecDeque<IndustryEvent>,
}
impl Default for EconomyDevelopment {
    fn default() -> Self {
        Self {
            commerce: crate::Commerce::default(),
            disease_enabled: true,
            famine_enabled: true,
            towns: BTreeMap::new(),
            history: VecDeque::new(),
        }
    }
}
fn distance(a: Point, b: Point) -> u32 {
    a.0.abs_diff(b.0) + a.1.abs_diff(b.1)
}
fn local(tribe: &Tribe) -> Point {
    (tribe.x, tribe.y)
}
fn empty_grass(map: &Map, tribes: &[Tribe], p: Point) -> bool {
    map.tile(p.0, p.1)
        .is_some_and(|t| t.terrain == Terrain::Grassland && t.deposit.is_none())
        && !tribes.iter().any(|t| local(t) == p)
        && footprint::building_at(tribes, p.0, p.1).is_none()
        && !tribes.iter().any(|t| {
            t.economy.nation.is_some_and(|n| {
                p.0 >= n.territory.min_x
                    && p.0 <= n.territory.max_x
                    && p.1 >= n.territory.min_y
                    && p.1 <= n.territory.max_y
            })
        })
}
fn find_plot(
    map: &Map,
    tribes: &[Tribe],
    towns: &BTreeMap<u64, TownDevelopment>,
    home: Point,
    exclude: Option<Point>,
) -> Option<Point> {
    let taken: BTreeSet<_> = towns
        .values()
        .flat_map(|s| {
            s.farm
                .as_ref()
                .map(|f| f.position)
                .into_iter()
                .chain(s.pasture)
        })
        .collect();
    let mut sites = Vec::new();
    for y in home.1.saturating_sub(5)..=home.1.saturating_add(5).min(map.height - 1) {
        for x in home.0.saturating_sub(5)..=home.0.saturating_add(5).min(map.width - 1) {
            let p = (x, y);
            if distance(home, p) <= 5
                && !taken.contains(&p)
                && exclude != Some(p)
                && empty_grass(map, tribes, p)
            {
                sites.push(p);
            }
        }
    }
    sites.into_iter().min_by_key(|p| (distance(*p, home), *p))
}
fn eligible(r: &Resident, tribe: u64) -> bool {
    r.tribe_id == Some(tribe)
        && r.health > 0
        && r.is_adult()
        && r.combat_duty == CombatDuty::Civilian
        && r.energy >= 25
        && r.hunger < 70
        && !matches!(
            r.activity,
            Activity::Fighting | Activity::Withdrawing | Activity::Eating | Activity::Resting
        )
}
fn work_at(
    map: &Map,
    residents: &mut [Resident],
    tribe: u64,
    site: Point,
    used: &mut BTreeSet<u64>,
    events: &mut Vec<EventKind>,
) -> Option<u64> {
    let r = residents
        .iter_mut()
        .filter(|r| eligible(r, tribe) && !used.contains(&r.id) && distance((r.x, r.y), site) <= 8)
        .min_by_key(|r| (distance((r.x, r.y), site), r.id))?;
    used.insert(r.id);
    if distance((r.x, r.y), site) > 1 {
        let mut current = (r.x, r.y);
        let next = crate::foraging::neighbors(current)
            .into_iter()
            .flatten()
            .filter(|p| map.passable(p.0, p.1) && distance(*p, site) < distance(current, site))
            .min_by_key(|p| (distance(*p, site), *p))?;
        current = next;
        r.x = current.0;
        r.y = current.1;
        r.nav = Navigation::default();
        r.energy = r.energy.saturating_sub(2);
        r.activity = Activity::Working;
        events.push(EventKind::Moved {
            id: r.id,
            x: r.x,
            y: r.y,
        });
        return None;
    }
    r.activity = Activity::Working;
    r.energy = r.energy.saturating_sub(4);
    Some(r.id)
}
fn emit(history: &mut VecDeque<IndustryEvent>, output: &mut Vec<EventKind>, entry: IndustryEvent) {
    if history.len() >= HISTORY {
        history.pop_front();
    }
    history.push_back(entry.clone());
    output.push(EventKind::Industry { event: entry });
}
impl EconomyDevelopment {
    pub(crate) fn valid(&self, map: &Map, tribes: &[Tribe], tick: u64, next_id: u64) -> bool {
        let mut sites = BTreeSet::new();
        self.commerce.valid(map, tribes, tick, next_id)
            && self.towns.len() <= tribes.len()
            && self.history.len() <= HISTORY
            && self.towns.iter().all(|(id, t)| {
                tribes.iter().any(|tribe| tribe.id == *id)
                    && t.harvested_food <= MAX_NUMBER
                    && t.slaughtered_food <= MAX_NUMBER
                    && t.farm.as_ref().is_none_or(|f| {
                        map.contains(f.position.0, f.position.1)
                            && sites.insert(f.position)
                            && f.growth <= FARM_GROWTH
                            && (f.planted || f.growth == 0)
                    })
                    && t.pasture
                        .is_none_or(|p| map.contains(p.0, p.1) && sites.insert(p))
                    && t.herd.as_ref().is_none_or(|h| {
                        t.pasture.is_some()
                            && h.species != AnimalSpecies::Fish
                            && (1..=MAX_HERD).contains(&h.count)
                            && h.fed_cycles <= 2
                    })
                    && t.sick.len() <= crate::POPULATION_LIMIT
                    && t.sick.iter().all(|(r, until)| {
                        *r > 0 && *r < next_id && *until <= tick.saturating_add(48)
                    })
            })
            && self.history.iter().all(|e| {
                e.tick <= tick
                    && tribes.iter().any(|t| t.id == e.tribe)
                    && map.contains(e.position.0, e.position.1)
                    && e.worker.is_none_or(|r| r > 0 && r < next_id)
            })
            && self
                .history
                .iter()
                .zip(self.history.iter().skip(1))
                .all(|(a, b)| a.tick <= b.tick)
    }
    pub(crate) fn advance(
        &mut self,
        map: &mut Map,
        tribes: &mut [Tribe],
        residents: &mut [Resident],
        seed: u64,
        tick: u64,
        events: &mut Vec<EventKind>,
    ) {
        let mut used = BTreeSet::new();
        for i in 0..tribes.len() {
            let id = tribes[i].id;
            if !tick.wrapping_add(id).is_multiple_of(PERIOD) {
                continue;
            }
            let home = local(&tribes[i]);
            let living = residents
                .iter()
                .filter(|r| r.tribe_id == Some(id) && r.health > 0)
                .count();
            if living == 0 {
                continue;
            }
            let mut state = self.towns.remove(&id).unwrap_or_default();
            macro_rules! event {
                ($kind:expr,$amount:expr,$worker:expr,$position:expr) => {
                    emit(
                        &mut self.history,
                        events,
                        IndustryEvent {
                            tick,
                            tribe: id,
                            kind: $kind,
                            amount: $amount,
                            worker: $worker,
                            position: $position,
                        },
                    )
                };
            }
            let hungry = residents
                .iter()
                .filter(|r| r.tribe_id == Some(id) && r.health > 0 && r.hunger >= 65 && r.food == 0)
                .count();
            let famine = self.famine_enabled
                && hungry * 2 >= living
                && tribes[i].economy.stock.food < (living as u32).min(10);
            if state.famine != famine {
                event!(
                    if famine {
                        IndustryEventKind::FamineStarted
                    } else {
                        IndustryEventKind::FamineEnded
                    },
                    hungry as u16,
                    None,
                    home
                );
                state.famine = famine;
            }
            if !self.disease_enabled {
                state.sick.clear();
            } else {
                let recovered: Vec<_> = state
                    .sick
                    .iter()
                    .filter_map(|(&resident, &until)| {
                        (until <= tick
                            || !residents.iter().any(|r| r.id == resident && r.health > 0))
                        .then_some(resident)
                    })
                    .collect();
                for resident in recovered {
                    state.sick.remove(&resident);
                    event!(IndustryEventKind::Recovered, 0, Some(resident), home);
                }
                for r in residents
                    .iter_mut()
                    .filter(|r| state.sick.contains_key(&r.id))
                {
                    r.energy = r.energy.saturating_sub(4);
                    // Illness consumes energy and weakens health; existing physiology
                    // remains responsible for death attribution and starvation.
                    r.health = r.health.saturating_sub(2).max(1);
                }
                if living >= 6
                    && (famine || living > usize::from(tribes[i].economy.lodging_capacity()))
                    && mix(seed ^ tick ^ id).is_multiple_of(5)
                {
                    if let Some(r) = residents
                        .iter()
                        .filter(|r| {
                            r.tribe_id == Some(id)
                                && r.health > 0
                                && !state.sick.contains_key(&r.id)
                        })
                        .min_by_key(|r| (r.health, r.id))
                    {
                        state.sick.insert(r.id, tick.saturating_add(48));
                        event!(IndustryEventKind::Sickened, 1, Some(r.id), (r.x, r.y));
                    }
                }
            }
            if !tribes[i].economy.settlement {
                self.towns.insert(id, state);
                continue;
            }
            if let Some(f) = &state.farm {
                if map
                    .tile(f.position.0, f.position.1)
                    .is_none_or(|t| t.terrain != Terrain::Grassland || t.deposit.is_some())
                    || footprint::building_at(tribes, f.position.0, f.position.1).is_some()
                {
                    let p = f.position;
                    state.farm = None;
                    event!(IndustryEventKind::FarmLost, 0, None, p);
                }
            }
            // Fixed local production steps. The farm's stock is the same as
            // every other game action, never a second food inventory.
            if state.farm.is_none()
                && tribes[i].economy.stock.wood >= 3
                && tribes[i].economy.stock.food >= 4
            {
                if let Some(p) = find_plot(map, tribes, &self.towns, home, state.pasture) {
                    if let Some(worker) = work_at(map, residents, id, p, &mut used, events) {
                        let stock = &mut tribes[i].economy.stock;
                        stock.wood -= 2;
                        stock.food -= 2;
                        state.farm = Some(Farm {
                            position: p,
                            growth: 0,
                            planted: true,
                        });
                        event!(IndustryEventKind::Sowed, 2, Some(worker), p);
                    }
                }
            } else if let Some(farm) = state.farm.as_mut() {
                let p = farm.position;
                if let Some(worker) = work_at(map, residents, id, p, &mut used, events) {
                    let capacity = tribes[i].economy.capacity();
                    let stock = &mut tribes[i].economy.stock;
                    if !farm.planted && stock.food >= 2 {
                        stock.food -= 2;
                        farm.planted = true;
                        event!(IndustryEventKind::Sowed, 2, Some(worker), p);
                    } else if farm.planted {
                        // Same world seasons as existing ecology. Winter takes twice as long.
                        if (tick / 1200 / 8) % 4 != 3 || (tick / PERIOD).is_multiple_of(2) {
                            farm.growth = farm.growth.saturating_add(1).min(FARM_GROWTH);
                        }
                        if farm.growth == FARM_GROWTH {
                            let yield_amount = if (tick / 1200 / 8) % 4 == 3 { 5 } else { 8 };
                            if stock.add(Commodity::Food, yield_amount, capacity).is_some() {
                                farm.planted = false;
                                farm.growth = 0;
                                state.harvested_food = state
                                    .harvested_food
                                    .saturating_add(u64::from(yield_amount))
                                    .min(MAX_NUMBER);
                                event!(
                                    IndustryEventKind::Harvested,
                                    yield_amount as u16,
                                    Some(worker),
                                    p
                                );
                            }
                        }
                    }
                }
            }
            // Herd growth must begin with the capture of real wild animals.
            // No food is credited for capture, feeding or birth.
            if state.farm.is_some()
                && state.harvested_food > 0
                && state.pasture.is_none()
                && tribes[i].economy.stock.wood >= 4
            {
                if let Some(p) = find_plot(
                    map,
                    tribes,
                    &self.towns,
                    home,
                    state.farm.as_ref().map(|f| f.position),
                ) {
                    if work_at(map, residents, id, p, &mut used, events).is_some() {
                        tribes[i].economy.stock.wood -= 3;
                        state.pasture = Some(p);
                    }
                }
            }
            if let Some(p) = state.pasture {
                if map
                    .tile(p.0, p.1)
                    .is_none_or(|t| t.terrain != Terrain::Grassland || t.deposit.is_some())
                    || footprint::building_at(tribes, p.0, p.1).is_some()
                {
                    let lost = state.herd.take().map_or(0, |h| h.count);
                    state.pasture = None;
                    event!(IndustryEventKind::PastureLost, lost, None, p);
                }
            }
            if let Some(p) = state.pasture {
                if let Some(worker) = work_at(map, residents, id, p, &mut used, events) {
                    if state.herd.as_ref().is_none_or(|h| h.count < 2) {
                        let species = state.herd.as_ref().map(|h| h.species);
                        if let Some((animal, kind)) = map
                            .wildlife
                            .as_mut()
                            .and_then(|w| w.capture_near(p, species))
                        {
                            let herd = state.herd.get_or_insert(Herd {
                                species: kind,
                                count: 0,
                                fed_cycles: 0,
                            });
                            herd.count += 1;
                            event!(IndustryEventKind::Captured, 1, Some(worker), animal);
                        }
                    } else if let Some(herd) = state.herd.as_mut() {
                        let capacity = tribes[i].economy.capacity();
                        let stock = &mut tribes[i].economy.stock;
                        if herd.count >= 3 && (famine || stock.food < 8) {
                            if stock.add(Commodity::Food, 4, capacity).is_some() {
                                herd.count -= 1;
                                herd.fed_cycles = 0;
                                state.slaughtered_food =
                                    state.slaughtered_food.saturating_add(4).min(MAX_NUMBER);
                                event!(IndustryEventKind::HerdSlaughtered, 4, Some(worker), p);
                            }
                        } else if stock.food >= 8 && herd.count < MAX_HERD {
                            stock.food -= 2;
                            herd.fed_cycles += 1;
                            event!(IndustryEventKind::HerdFed, 2, Some(worker), p);
                            if herd.fed_cycles >= 3 {
                                herd.fed_cycles = 0;
                                herd.count += 1;
                                event!(IndustryEventKind::HerdBorn, 1, Some(worker), p);
                            }
                        }
                    }
                }
            }
            self.towns.insert(id, state);
        }
    }
}
