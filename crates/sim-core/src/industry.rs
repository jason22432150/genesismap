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
    BuildingRepaired,
    BuildingReinforced,
    BuildingDemolished,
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
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CropKind {
    #[default]
    Grain,
    Root,
    Orchard,
    Custom,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CropRecipe {
    pub kind: CropKind,
    pub seed_food: u16,
    pub growth_steps: u8,
    pub harvest_food: u16,
}
impl Default for CropRecipe {
    fn default() -> Self {
        Self::grain()
    }
}
impl CropRecipe {
    pub const fn grain() -> Self {
        Self {
            kind: CropKind::Grain,
            seed_food: 2,
            growth_steps: 4,
            harvest_food: 8,
        }
    }
    pub const fn root() -> Self {
        Self {
            kind: CropKind::Root,
            seed_food: 1,
            growth_steps: 3,
            harvest_food: 5,
        }
    }
    pub const fn orchard() -> Self {
        Self {
            kind: CropKind::Orchard,
            seed_food: 3,
            growth_steps: 7,
            harvest_food: 12,
        }
    }
    pub fn custom(seed_food: u16, growth_steps: u8, harvest_food: u16) -> Option<Self> {
        let value = Self {
            kind: CropKind::Custom,
            seed_food,
            growth_steps,
            harvest_food,
        };
        value.valid().then_some(value)
    }
    pub fn valid(self) -> bool {
        match self.kind {
            CropKind::Grain => self == Self::grain(),
            CropKind::Root => self == Self::root(),
            CropKind::Orchard => self == Self::orchard(),
            CropKind::Custom => {
                (1..=4).contains(&self.seed_food)
                    && (3..=8).contains(&self.growth_steps)
                    && self.harvest_food > self.seed_food
                    && self.harvest_food <= self.seed_food + u16::from(self.growth_steps) * 2
            }
        }
    }
    fn is_grain(&self) -> bool {
        *self == Self::grain()
    }
    fn choose(stock: u32) -> Self {
        if stock < 8 {
            Self::root()
        } else if stock >= 30 {
            Self::orchard()
        } else {
            Self::grain()
        }
    }
    fn yield_for(self, winter: bool) -> u32 {
        u32::from(if winter {
            self.harvest_food.saturating_sub(3).max(self.seed_food + 1)
        } else {
            self.harvest_food
        })
    }
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Farm {
    pub position: Point,
    pub growth: u8,
    pub planted: bool,
    #[serde(default, skip_serializing_if = "CropRecipe::is_grain")]
    pub recipe: CropRecipe,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Herd {
    pub species: AnimalSpecies,
    pub count: u16,
    pub fed_cycles: u8,
}
/// Cumulative production receipts, not another inventory. Every count comes
/// from a successfully applied native event in the current simulation tick.
#[derive(Clone, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ProductionLedger {
    pub wood_harvested: u64,
    pub stone_harvested: u64,
    pub planks: u64,
    pub wood_for_planks: u64,
    #[serde(default)]
    pub stone_for_planks: u64,
    pub work_kits: u64,
    pub guard_kits: u64,
    pub transport_tools: u64,
    pub roads_built: u64,
    pub buildings: u64,
}
impl ProductionLedger {
    fn is_empty(&self) -> bool {
        *self == Self::default()
    }
    fn valid(&self) -> bool {
        self.planks <= MAX_NUMBER
            && self.wood_for_planks >= self.planks
            && self.wood_for_planks <= self.planks.saturating_mul(6).min(MAX_NUMBER)
            && self.stone_for_planks <= self.planks.saturating_mul(2).min(MAX_NUMBER)
            && [
                self.wood_harvested,
                self.stone_harvested,
                self.work_kits,
                self.guard_kits,
                self.transport_tools,
                self.roads_built,
                self.buildings,
            ]
            .into_iter()
            .all(|n| n <= MAX_NUMBER)
    }
    fn add(field: &mut u64, amount: u64) {
        *field = field.saturating_add(amount).min(MAX_NUMBER);
    }
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BuildingCondition {
    pub building: crate::Building,
    pub position: Point,
    pub durability: u8,
    pub level: u8,
    pub last_wear_tick: u64,
    pub wood_spent: u64,
    pub stone_spent: u64,
    pub planks_spent: u64,
}
impl BuildingCondition {
    fn new(placement: crate::PlacedBuilding, tick: u64) -> Self {
        Self {
            building: placement.building,
            position: (placement.x, placement.y),
            durability: 100,
            level: 1,
            last_wear_tick: tick,
            wood_spent: 0,
            stone_spent: 0,
            planks_spent: 0,
        }
    }
    fn valid(&self, tick: u64, tribe: &Tribe) -> bool {
        self.durability <= 100
            && (1..=2).contains(&self.level)
            && self.last_wear_tick <= tick
            && [self.wood_spent, self.stone_spent, self.planks_spent]
                .into_iter()
                .all(|n| n <= MAX_NUMBER)
            && tribe
                .economy
                .placed
                .iter()
                .any(|p| (p.x, p.y) == self.position && p.building == self.building)
    }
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
    #[serde(default, skip_serializing_if = "ProductionLedger::is_empty")]
    pub production: ProductionLedger,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub crop_plan: Option<CropRecipe>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub building_conditions: Vec<BuildingCondition>,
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
    roads: &[crate::RoadSegment],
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
                && roads.binary_search_by_key(&p, |r| r.position).is_err()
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
    pub(crate) fn has_building_lifecycle(&self) -> bool {
        self.commerce.has_market_institutions()
            || self
                .towns
                .values()
                .any(|t| !t.building_conditions.is_empty() || t.production.stone_for_planks > 0)
            || self.history.iter().any(|e| {
                matches!(
                    e.kind,
                    IndustryEventKind::BuildingRepaired
                        | IndustryEventKind::BuildingReinforced
                        | IndustryEventKind::BuildingDemolished
                )
            })
    }
    pub(crate) fn record_demolition(&mut self, tribe: u64, position: Point, tick: u64) {
        if let Some(town) = self.towns.get_mut(&tribe) {
            town.building_conditions.retain(|b| b.position != position);
        }
        if self.history.len() >= HISTORY {
            self.history.pop_front();
        }
        self.history.push_back(IndustryEvent {
            tick,
            tribe,
            kind: IndustryEventKind::BuildingDemolished,
            amount: 1,
            worker: None,
            position,
        });
    }

    pub(crate) fn has_infrastructure(&self) -> bool {
        self.commerce.has_infrastructure()
            || self.towns.values().any(|t| {
                !t.production.is_empty()
                    || t.crop_plan.is_some()
                    || t.farm.as_ref().is_some_and(|f| !f.recipe.is_grain())
            })
    }
    pub(crate) fn observe_production(&mut self, events: &[crate::Event]) {
        use crate::{EconomyEvent, EquipmentKind, MarketEventKind};
        for entry in events {
            match &entry.kind {
                EventKind::Economy { event } => match event {
                    EconomyEvent::Harvested {
                        tribe_id,
                        resource,
                        amount,
                        ..
                    } => {
                        let p = &mut self.towns.entry(*tribe_id).or_default().production;
                        match resource {
                            Commodity::Wood => {
                                ProductionLedger::add(&mut p.wood_harvested, u64::from(*amount))
                            }
                            Commodity::Stone => {
                                ProductionLedger::add(&mut p.stone_harvested, u64::from(*amount))
                            }
                            _ => {}
                        }
                    }
                    EconomyEvent::Crafted { tribe_id, batches } => {
                        let p = &mut self.towns.entry(*tribe_id).or_default().production;
                        ProductionLedger::add(&mut p.planks, u64::from(*batches));
                        ProductionLedger::add(&mut p.wood_for_planks, u64::from(*batches) * 2);
                    }
                    EconomyEvent::EquipmentCrafted { tribe_id, kind, .. } => {
                        let p = &mut self.towns.entry(*tribe_id).or_default().production;
                        match kind {
                            EquipmentKind::WorkKit => ProductionLedger::add(&mut p.work_kits, 1),
                            EquipmentKind::GuardKit => ProductionLedger::add(&mut p.guard_kits, 1),
                        }
                    }
                    EconomyEvent::Built { tribe_id, .. }
                    | EconomyEvent::BuiltAt { tribe_id, .. } => ProductionLedger::add(
                        &mut self
                            .towns
                            .entry(*tribe_id)
                            .or_default()
                            .production
                            .buildings,
                        1,
                    ),
                    _ => {}
                },
                EventKind::Market { event } => match event.kind {
                    MarketEventKind::OrganizationInput => {
                        let p = &mut self.towns.entry(event.from).or_default().production;
                        match event.item {
                            Some(Commodity::Wood) => {
                                ProductionLedger::add(&mut p.wood_for_planks, event.amount)
                            }
                            Some(Commodity::Stone) => {
                                ProductionLedger::add(&mut p.stone_for_planks, event.amount)
                            }
                            _ => {}
                        }
                    }
                    MarketEventKind::OrganizationProcessed
                        if event.item == Some(Commodity::Planks) =>
                    {
                        ProductionLedger::add(
                            &mut self.towns.entry(event.from).or_default().production.planks,
                            event.amount,
                        )
                    }
                    MarketEventKind::RoadBuilt => ProductionLedger::add(
                        &mut self
                            .towns
                            .entry(event.from)
                            .or_default()
                            .production
                            .roads_built,
                        1,
                    ),
                    MarketEventKind::TransportBuilt => ProductionLedger::add(
                        &mut self
                            .towns
                            .entry(event.from)
                            .or_default()
                            .production
                            .transport_tools,
                        1,
                    ),
                    _ => {}
                },
                _ => {}
            }
        }
    }

    pub(crate) fn valid(&self, map: &Map, tribes: &[Tribe], tick: u64, next_id: u64) -> bool {
        let mut sites = BTreeSet::new();
        self.commerce.valid(map, tribes, tick, next_id)
            && self.towns.len() <= tribes.len()
            && self.history.len() <= HISTORY
            && self.towns.iter().all(|(id, t)| {
                tribes.iter().any(|tribe| tribe.id == *id)
                    && t.building_conditions.len() <= crate::economy::MAX_RESIDENCES + 3
                    && t.building_conditions
                        .windows(2)
                        .all(|w| w[0].position < w[1].position)
                    && tribes
                        .iter()
                        .find(|tribe| tribe.id == *id)
                        .is_some_and(|tribe| {
                            t.building_conditions.iter().all(|b| b.valid(tick, tribe))
                        })
                    && t.production.valid()
                    && t.crop_plan.is_none_or(|r| r.valid())
                    && t.harvested_food <= MAX_NUMBER
                    && t.slaughtered_food <= MAX_NUMBER
                    && t.farm.as_ref().is_none_or(|f| {
                        map.contains(f.position.0, f.position.1)
                            && sites.insert(f.position)
                            && f.recipe.valid()
                            && f.growth <= f.recipe.growth_steps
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
            state.building_conditions.retain(|b| {
                tribes[i]
                    .economy
                    .placed
                    .iter()
                    .any(|p| (p.x, p.y) == b.position && p.building == b.building)
            });
            for placement in &tribes[i].economy.placed {
                if !state
                    .building_conditions
                    .iter()
                    .any(|b| b.position == (placement.x, placement.y))
                {
                    state
                        .building_conditions
                        .push(BuildingCondition::new(*placement, tick));
                }
            }
            state.building_conditions.sort_by_key(|b| b.position);
            let mut serviced = false;
            let market_established = self
                .commerce
                .towns
                .get(&id)
                .is_some_and(|m| m.completed_trades >= 2);
            for condition in &mut state.building_conditions {
                let p = condition.position;
                if tick.saturating_sub(condition.last_wear_tick) >= 120 {
                    condition.last_wear_tick = tick;
                    condition.durability = condition
                        .durability
                        .saturating_sub(if condition.level == 2 { 1 } else { 2 });
                }
                if serviced {
                    continue;
                }
                let stock = &tribes[i].economy.stock;
                let repair = condition.durability < 80 && stock.wood >= 2 && stock.stone >= 2;
                let reinforce = condition.level == 1
                    && condition.durability >= 90
                    && market_established
                    && tribes[i].economy.workshop
                    && stock.planks >= 6
                    && stock.stone >= 6;
                if !repair && !reinforce {
                    continue;
                }
                if let Some(worker) = work_at(map, residents, id, p, &mut used, events) {
                    let stock = &mut tribes[i].economy.stock;
                    if repair {
                        stock.wood -= 1;
                        stock.stone -= 1;
                        condition.wood_spent =
                            condition.wood_spent.saturating_add(1).min(MAX_NUMBER);
                        condition.stone_spent =
                            condition.stone_spent.saturating_add(1).min(MAX_NUMBER);
                        let old = condition.durability;
                        condition.durability = old.saturating_add(20).min(100);
                        event!(
                            IndustryEventKind::BuildingRepaired,
                            u16::from(condition.durability - old),
                            Some(worker),
                            p
                        );
                    } else {
                        stock.planks -= 3;
                        stock.stone -= 2;
                        condition.planks_spent =
                            condition.planks_spent.saturating_add(3).min(MAX_NUMBER);
                        condition.stone_spent =
                            condition.stone_spent.saturating_add(2).min(MAX_NUMBER);
                        condition.level = 2;
                        condition.durability = 100;
                        event!(IndustryEventKind::BuildingReinforced, 2, Some(worker), p);
                    }
                    serviced = true;
                }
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
                for r in residents.iter_mut().filter(|r| {
                    r.tribe_id == Some(id) && r.health > 0 && state.sick.contains_key(&r.id)
                }) {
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
            let planned_recipe = state
                .crop_plan
                .unwrap_or_else(|| CropRecipe::choose(tribes[i].economy.stock.food));
            if state.farm.is_none()
                && tribes[i].economy.stock.wood >= 3
                && tribes[i].economy.stock.food >= u32::from(planned_recipe.seed_food) + 2
            {
                if let Some(p) = find_plot(
                    map,
                    tribes,
                    &self.towns,
                    self.commerce.roads(),
                    home,
                    state.pasture,
                ) {
                    if let Some(worker) = work_at(map, residents, id, p, &mut used, events) {
                        let stock = &mut tribes[i].economy.stock;
                        stock.wood -= 2;
                        stock.food -= u32::from(planned_recipe.seed_food);
                        state.farm = Some(Farm {
                            position: p,
                            growth: 0,
                            planted: true,
                            recipe: planned_recipe,
                        });
                        event!(
                            IndustryEventKind::Sowed,
                            planned_recipe.seed_food,
                            Some(worker),
                            p
                        );
                    }
                }
            } else if let Some(farm) = state.farm.as_mut() {
                let p = farm.position;
                if let Some(worker) = work_at(map, residents, id, p, &mut used, events) {
                    let capacity = tribes[i].economy.capacity();
                    let stock = &mut tribes[i].economy.stock;
                    if !farm.planted && stock.food >= u32::from(planned_recipe.seed_food) {
                        stock.food -= u32::from(planned_recipe.seed_food);
                        farm.planted = true;
                        farm.recipe = planned_recipe;
                        event!(
                            IndustryEventKind::Sowed,
                            planned_recipe.seed_food,
                            Some(worker),
                            p
                        );
                    } else if farm.planted {
                        // Same world seasons as existing ecology. Winter takes twice as long.
                        if (tick / 1200 / 8) % 4 != 3 || (tick / PERIOD).is_multiple_of(2) {
                            farm.growth =
                                farm.growth.saturating_add(1).min(farm.recipe.growth_steps);
                        }
                        if farm.growth == farm.recipe.growth_steps {
                            let yield_amount = farm.recipe.yield_for((tick / 1200 / 8) % 4 == 3);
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
                    self.commerce.roads(),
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
