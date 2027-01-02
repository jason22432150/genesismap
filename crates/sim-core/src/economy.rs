//! Local P04 economy. Stocks and terrain deposits have one Rust authority.
//! The deterministic offline planner submits the same checked actions as a
//! player command. No provider, travel network or market is implied.
use crate::{
    footprint, map::Map, Activity, EventKind, PlacedBuilding, Resident, Resource, Tribe,
    MAX_CARRIED_FOOD,
};
use serde::{Deserialize, Serialize};

#[path = "autonomous.rs"]
mod autonomous;
pub use autonomous::{EquipmentKind, EquipmentStock};

const BASE_CAPACITY: u32 = 40;
const WAREHOUSE_CAPACITY: u32 = 120;
const HARVEST_LIMIT: u16 = 12;
const CAMP_REACH: u32 = 4;
const FOUNDING_POPULATION: usize = 3;
const TOWN_INTERVAL: u64 = 8;
/// Construction capacity is a safety budget, not a one-home rule.
pub const MAX_RESIDENCES: usize = 50;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Commodity {
    Food,
    Wood,
    Stone,
    Planks,
}

impl Commodity {
    fn resource(self) -> Option<Resource> {
        match self {
            Self::Food => Some(Resource::Food),
            Self::Wood => Some(Resource::Wood),
            Self::Stone => Some(Resource::Stone),
            Self::Planks => None,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Stock {
    pub food: u32,
    pub wood: u32,
    pub stone: u32,
    pub planks: u32,
}

impl Stock {
    pub fn total(self) -> u64 {
        u64::from(self.food) + u64::from(self.wood) + u64::from(self.stone) + u64::from(self.planks)
    }

    pub fn count(self, item: Commodity) -> u32 {
        match item {
            Commodity::Food => self.food,
            Commodity::Wood => self.wood,
            Commodity::Stone => self.stone,
            Commodity::Planks => self.planks,
        }
    }

    fn slot(&mut self, item: Commodity) -> &mut u32 {
        match item {
            Commodity::Food => &mut self.food,
            Commodity::Wood => &mut self.wood,
            Commodity::Stone => &mut self.stone,
            Commodity::Planks => &mut self.planks,
        }
    }

    pub(crate) fn remove(&mut self, item: Commodity, amount: u32) -> Option<()> {
        let slot = self.slot(item);
        *slot = slot.checked_sub(amount)?;
        Some(())
    }

    pub(crate) fn add(&mut self, item: Commodity, amount: u32, capacity: u32) -> Option<()> {
        if self.total().checked_add(u64::from(amount))? > u64::from(capacity) {
            return None;
        }
        let slot = self.slot(item);
        *slot = slot.checked_add(amount)?;
        Some(())
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Building {
    Settlement,
    Warehouse,
    Workshop,
    Residence,
}

impl Building {
    pub const fn footprint(self) -> (u32, u32) {
        // New buildings use a four-cell foundation. Historical warehouse
        // dimensions are validated separately when restoring a snapshot.
        (2, 2)
    }

    fn rank(self) -> u8 {
        match self {
            Self::Settlement => 0,
            Self::Warehouse => 1,
            Self::Workshop => 2,
            Self::Residence => 3,
        }
    }

    pub fn cost(self) -> (u32, u32) {
        match self {
            Self::Settlement | Self::Residence => (4, 3),
            Self::Warehouse => (6, 4),
            Self::Workshop => (4, 4),
        }
    }
}

fn placement_order(placed: &PlacedBuilding) -> (u8, u32, u32) {
    (placed.building.rank(), placed.y, placed.x)
}

/// Read-only reason why the selected tribe's own expansion can or cannot start.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ResidentialExpansion {
    EcologyDisabled,
    NoResidents,
    NeedsSettlement,
    EnoughHousing,
    PausedForFood,
    ResidenceLimit,
    NoSuitablePlot,
    NeedsMaterials,
    NeedsWorker,
    Ready,
}

pub(crate) fn residential_expansion_status(
    map: &Map,
    tribes: &[Tribe],
    tribe: &Tribe,
    residents: &[Resident],
) -> ResidentialExpansion {
    autonomous::residential_expansion_status(map, tribes, tribe, residents)
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NationPolicy {
    Subsistence,
    Craft,
    Territorial,
}

/// A stable, inclusive display rectangle. This prototype does not expand
/// claims, apply diplomacy, or treat political claims as pathing obstacles.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Territory {
    pub min_x: u32,
    pub min_y: u32,
    pub max_x: u32,
    pub max_y: u32,
}

impl Territory {
    fn around(x: u32, y: u32, width: u32, height: u32) -> Self {
        Self {
            min_x: x.saturating_sub(1),
            min_y: y.saturating_sub(1),
            max_x: x.saturating_add(1).min(width.saturating_sub(1)),
            max_y: y.saturating_add(1).min(height.saturating_sub(1)),
        }
    }

    pub fn intersects(self, other: Self) -> bool {
        self.min_x <= other.max_x
            && other.min_x <= self.max_x
            && self.min_y <= other.max_y
            && other.min_y <= self.max_y
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Nation {
    pub policy: NationPolicy,
    pub territory: Territory,
}

#[derive(Clone, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Economy {
    pub stock: Stock,
    pub settlement: bool,
    pub warehouse: bool,
    pub workshop: bool,
    pub nation: Option<Nation>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub placed: Vec<PlacedBuilding>,
    #[serde(default, skip_serializing_if = "EquipmentStock::is_empty")]
    pub equipment: EquipmentStock,
    #[serde(default, skip_serializing_if = "is_zero")]
    pub lodging_used: u16,
}

fn is_zero(value: &u16) -> bool {
    *value == 0
}

impl Economy {
    pub fn lodging_capacity(&self) -> u16 {
        autonomous::lodging_capacity(self)
    }

    pub fn residence_count(&self) -> usize {
        self.placed
            .iter()
            .filter(|placement| placement.building == Building::Residence)
            .count()
    }

    pub(crate) fn has_autonomy_state(&self) -> bool {
        self.lodging_used != 0 || !self.equipment.is_empty()
    }

    pub fn capacity(&self) -> u32 {
        if self.warehouse {
            WAREHOUSE_CAPACITY
        } else {
            BASE_CAPACITY
        }
    }

    pub(crate) fn validate(&self, x: u32, y: u32, width: u32, height: u32) -> bool {
        if self.stock.total() > u64::from(self.capacity())
            || self.lodging_used > self.lodging_capacity()
            || usize::from(self.lodging_used) > crate::POPULATION_LIMIT
            || !self.equipment.valid()
            || (!self.workshop && !self.equipment.is_empty())
            || ((self.warehouse || self.workshop) && !self.settlement)
            || (self.stock.planks > 0 && !self.settlement)
            || self.placed.len() > MAX_RESIDENCES + 3
            || self.residence_count() > MAX_RESIDENCES
            || self.placed.iter().any(|placement| {
                if placement.building == Building::Residence {
                    !self.settlement
                } else {
                    !self.has(placement.building)
                }
            })
            || self.placed.windows(2).any(|pair| {
                placement_order(&pair[0]) >= placement_order(&pair[1])
                    || (pair[0].building == pair[1].building
                        && pair[0].building != Building::Residence)
            })
        {
            return false;
        }
        self.nation.is_none_or(|nation| {
            self.settlement
                && self.warehouse
                && nation.territory == Territory::around(x, y, width, height)
        })
    }

    fn has(&self, building: Building) -> bool {
        match building {
            Building::Settlement => self.settlement,
            Building::Warehouse => self.warehouse,
            Building::Workshop => self.workshop,
            Building::Residence => self.residence_count() > 0,
        }
    }

    fn build_stock(&self, building: Building) -> Result<Stock, EconomyRejection> {
        use EconomyRejection as E;
        if building == Building::Residence {
            if self.residence_count() >= MAX_RESIDENCES {
                return Err(E::ResidenceLimit);
            }
        } else if self.has(building) {
            return Err(E::AlreadyBuilt);
        }
        if building != Building::Settlement && !self.settlement {
            return Err(E::MissingBuilding);
        }
        let (wood, stone) = building.cost();
        let mut stock = self.stock;
        stock
            .remove(Commodity::Wood, wood)
            .ok_or(E::NotEnoughStock)?;
        stock
            .remove(Commodity::Stone, stone)
            .ok_or(E::NotEnoughStock)?;
        Ok(stock)
    }

    fn complete_build(&mut self, building: Building, stock: Stock) {
        self.stock = stock;
        match building {
            Building::Settlement => self.settlement = true,
            Building::Warehouse => self.warehouse = true,
            Building::Workshop => self.workshop = true,
            Building::Residence => {} // Its explicit placement is the authority.
        }
    }

    fn choose_plan(&self) -> Option<Building> {
        [
            Building::Settlement,
            Building::Warehouse,
            Building::Workshop,
        ]
        .into_iter()
        .find(|&building| !self.has(building))
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum TribeAction {
    Harvest {
        tribe_id: u64,
        x: u32,
        y: u32,
        resource: Commodity,
        amount: u16,
    },
    Build {
        tribe_id: u64,
        building: Building,
    },
    /// Explicit player and autonomous local placement. Provider proposals
    /// do not gain this placement capability.
    BuildAt {
        tribe_id: u64,
        building: Building,
        x: u32,
        y: u32,
    },
    Craft {
        tribe_id: u64,
        batches: u16,
    },
    Trade {
        from: u64,
        to: u64,
        offer: Commodity,
        offer_count: u16,
        request: Commodity,
        request_count: u16,
    },
    FoundNation {
        tribe_id: u64,
    },
    SetPolicy {
        tribe_id: u64,
        policy: NationPolicy,
    },
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EconomyRejection {
    UnknownTribe,
    InvalidQuantity,
    InvalidResource,
    WrongLocation,
    NoWorker,
    NotEnoughDeposit,
    NotEnoughStock,
    InventoryFull,
    AlreadyBuilt,
    FootprintOutside,
    FootprintBlocked,
    FootprintOverlap,
    FootprintDeposit,
    FootprintUnlevel,
    FootprintOutOfReach,
    FootprintDisconnected,
    FootprintForeignClaim,
    ResidenceRequiresPlot,
    ResidenceLimit,
    MissingBuilding,
    TradeSameParty,
    TradeSameCommodity,
    PopulationTooSmall,
    AlreadyNation,
    TerritoryConflict,
    NoNation,
    UnchangedPolicy,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum EconomyEvent {
    Harvested {
        tribe_id: u64,
        worker_id: u64,
        x: u32,
        y: u32,
        resource: Commodity,
        amount: u16,
    },
    Built {
        tribe_id: u64,
        building: Building,
    },
    BuiltAt {
        tribe_id: u64,
        placement: PlacedBuilding,
    },
    EquipmentCrafted {
        tribe_id: u64,
        resident_id: u64,
        kind: EquipmentKind,
    },
    Lodged {
        tribe_id: u64,
        resident_id: u64,
    },
    Crafted {
        tribe_id: u64,
        batches: u16,
    },
    Traded {
        from: u64,
        to: u64,
        offer: Commodity,
        offer_count: u16,
        request: Commodity,
        request_count: u16,
    },
    Founded {
        tribe_id: u64,
        territory: Territory,
    },
    PolicyChanged {
        tribe_id: u64,
        policy: NationPolicy,
    },
    Rationed {
        tribe_id: u64,
        resident_id: u64,
    },
    Rejected {
        action: TribeAction,
        reason: EconomyRejection,
    },
}

fn distance(x: u32, y: u32, ox: u32, oy: u32) -> u64 {
    u64::from(x.abs_diff(ox)) + u64::from(y.abs_diff(oy))
}

fn live_member(resident: &Resident, tribe_id: u64) -> bool {
    resident.tribe_id == Some(tribe_id) && resident.health > 0
}

fn worker(residents: &[Resident], tribe_id: u64, x: u32, y: u32, map: &Map) -> Option<u64> {
    residents
        .iter()
        .filter(|r| {
            live_member(r, tribe_id)
                && r.energy > 10
                && r.hunger < 90
                && map.passable(r.x, r.y)
                && distance(r.x, r.y, x, y) <= 1
        })
        .map(|r| r.id)
        .min()
}

fn can_build_at(resident: &Resident, tribe_id: u64, map: &Map, placement: PlacedBuilding) -> bool {
    live_member(resident, tribe_id)
        && resident.energy > 10
        && resident.hunger < 90
        && map.passable(resident.x, resident.y)
        && placement.distance_to(resident.x, resident.y) <= 1
}

pub(crate) fn check_build_at(
    map: &Map,
    tribes: &[Tribe],
    residents: &[Resident],
    tribe_id: u64,
    building: Building,
    x: u32,
    y: u32,
) -> Result<(usize, PlacedBuilding, Stock), EconomyRejection> {
    use EconomyRejection as E;
    let i = tribes
        .iter()
        .position(|tribe| tribe.id == tribe_id)
        .ok_or(E::UnknownTribe)?;
    let tribe = &tribes[i];
    if !map.passable(tribe.x, tribe.y) {
        return Err(E::WrongLocation);
    }
    let placement = footprint::check_ground(map, tribes, tribe, building, x, y)?;
    if !residents
        .iter()
        .any(|r| can_build_at(r, tribe_id, map, placement))
    {
        return Err(E::NoWorker);
    }
    let stock = tribe.economy.build_stock(building)?;
    Ok((i, placement, stock))
}

/// Pure trade preflight shared by native candidate selection and actual
/// application. Return replacement stocks only after every condition holds.
pub(crate) fn check_trade(
    from: &Tribe,
    to: &Tribe,
    residents: &[Resident],
    offer: (Commodity, u16),
    request: (Commodity, u16),
) -> Result<(Stock, Stock), EconomyRejection> {
    use EconomyRejection as E;
    if from.id == to.id {
        return Err(E::TradeSameParty);
    }
    let (offer, offer_count) = offer;
    let (request, request_count) = request;
    if offer_count == 0 || request_count == 0 {
        return Err(E::InvalidQuantity);
    }
    if offer == request {
        return Err(E::TradeSameCommodity);
    }
    if !residents.iter().any(|r| live_member(r, from.id))
        || !residents.iter().any(|r| live_member(r, to.id))
    {
        return Err(E::NoWorker);
    }
    let (a, b) = (&from.economy, &to.economy);
    if !a.settlement || !b.settlement {
        return Err(E::MissingBuilding);
    }
    let (mut sa, mut sb) = (a.stock, b.stock);
    let (oc, rc) = (u32::from(offer_count), u32::from(request_count));
    sa.remove(offer, oc).ok_or(E::NotEnoughStock)?;
    sb.remove(request, rc).ok_or(E::NotEnoughStock)?;
    sa.add(request, rc, a.capacity()).ok_or(E::InventoryFull)?;
    sb.add(offer, oc, b.capacity()).ok_or(E::InventoryFull)?;
    Ok((sa, sb))
}

fn model_worker(map: &Map, tribe: &Tribe, residents: &[Resident]) -> Result<(), EconomyRejection> {
    if !map.passable(tribe.x, tribe.y) {
        return Err(EconomyRejection::WrongLocation);
    }
    if !residents.iter().any(|r| live_member(r, tribe.id)) {
        return Err(EconomyRejection::NoWorker);
    }
    Ok(())
}
fn prepare_build(
    map: &Map,
    tribe: &Tribe,
    residents: &[Resident],
    building: Building,
) -> Result<Stock, EconomyRejection> {
    if building == Building::Residence {
        return Err(EconomyRejection::ResidenceRequiresPlot);
    }
    model_worker(map, tribe, residents)?;
    tribe.economy.build_stock(building)
}
fn prepare_craft(
    map: &Map,
    tribe: &Tribe,
    residents: &[Resident],
    batches: u16,
) -> Result<Stock, EconomyRejection> {
    use EconomyRejection as E;
    if !map.passable(tribe.x, tribe.y) {
        return Err(E::WrongLocation);
    }
    if !(1..=HARVEST_LIMIT).contains(&batches) {
        return Err(E::InvalidQuantity);
    }
    model_worker(map, tribe, residents)?;
    let econ = &tribe.economy;
    if !econ.workshop {
        return Err(E::MissingBuilding);
    }
    let mut stock = econ.stock;
    stock
        .remove(Commodity::Wood, u32::from(batches) * 2)
        .ok_or(E::NotEnoughStock)?;
    stock
        .add(Commodity::Planks, u32::from(batches), econ.capacity())
        .ok_or(E::InventoryFull)?;
    Ok(stock)
}
fn prepare_nation(
    map: &Map,
    tribes: &[Tribe],
    tribe: &Tribe,
    residents: &[Resident],
) -> Result<Territory, EconomyRejection> {
    use EconomyRejection as E;
    if !map.passable(tribe.x, tribe.y) {
        return Err(E::WrongLocation);
    }
    if tribe.economy.nation.is_some() {
        return Err(E::AlreadyNation);
    }
    if !tribe.economy.settlement || !tribe.economy.warehouse {
        return Err(E::MissingBuilding);
    }
    if residents
        .iter()
        .filter(|r| live_member(r, tribe.id))
        .take(FOUNDING_POPULATION)
        .count()
        < FOUNDING_POPULATION
    {
        return Err(E::PopulationTooSmall);
    }
    let territory = Territory::around(tribe.x, tribe.y, map.width, map.height);
    if tribes.iter().any(|other| {
        other
            .economy
            .nation
            .is_some_and(|n| n.territory.intersects(territory))
    }) {
        return Err(E::TerritoryConflict);
    }
    Ok(territory)
}
fn check_policy(
    tribe: &Tribe,
    residents: &[Resident],
    policy: NationPolicy,
) -> Result<(), EconomyRejection> {
    use EconomyRejection as E;
    if !residents.iter().any(|r| live_member(r, tribe.id)) {
        return Err(E::NoWorker);
    }
    let nation = tribe.economy.nation.as_ref().ok_or(E::NoNation)?;
    if nation.policy == policy {
        return Err(E::UnchangedPolicy);
    }
    Ok(())
}
pub(crate) fn model_economy_available(
    map: &Map,
    tribes: &[Tribe],
    residents: &[Resident],
    action: TribeAction,
) -> bool {
    let id = match action {
        TribeAction::Build { tribe_id, .. }
        | TribeAction::Craft { tribe_id, .. }
        | TribeAction::FoundNation { tribe_id }
        | TribeAction::SetPolicy { tribe_id, .. } => tribe_id,
        _ => return false,
    };
    let Some(tribe) = tribes.iter().find(|t| t.id == id) else {
        return false;
    };
    match action {
        TribeAction::Build { building, .. } => {
            prepare_build(map, tribe, residents, building).is_ok()
        }
        TribeAction::Craft { batches, .. } => prepare_craft(map, tribe, residents, batches).is_ok(),
        TribeAction::FoundNation { .. } => prepare_nation(map, tribes, tribe, residents).is_ok(),
        TribeAction::SetPolicy { policy, .. } => check_policy(tribe, residents, policy).is_ok(),
        _ => false,
    }
}

fn checked_apply(
    map: &mut Map,
    tribes: &mut [Tribe],
    residents: &[Resident],
    action: TribeAction,
) -> Result<EconomyEvent, EconomyRejection> {
    use EconomyRejection as E;
    let lookup = |id| {
        tribes
            .iter()
            .position(|t| t.id == id)
            .ok_or(E::UnknownTribe)
    };
    let home = |map: &Map, tribe: &Tribe| {
        map.passable(tribe.x, tribe.y)
            .then_some(())
            .ok_or(E::WrongLocation)
    };
    match action {
        TribeAction::Harvest {
            tribe_id,
            x,
            y,
            resource,
            amount,
        } => {
            let i = lookup(tribe_id)?;
            if !(1..=HARVEST_LIMIT).contains(&amount) {
                return Err(E::InvalidQuantity);
            }
            let source = resource.resource().ok_or(E::InvalidResource)?;
            let tribe = &tribes[i];
            home(map, tribe)?;
            if !map.passable(x, y) || distance(tribe.x, tribe.y, x, y) > u64::from(CAMP_REACH) {
                return Err(E::WrongLocation);
            }
            let worker_id = worker(residents, tribe_id, x, y, map).ok_or(E::NoWorker)?;
            if map.resource_at(x, y, source) < amount {
                return Err(E::NotEnoughDeposit);
            }
            let mut stock = tribe.economy.stock;
            stock
                .add(resource, u32::from(amount), tribe.economy.capacity())
                .ok_or(E::InventoryFull)?;
            // All checks are complete; the map was mutably borrowed throughout
            // and no other operation may change the deposit before this take.
            let taken = map.take_resource(x, y, source, amount);
            debug_assert_eq!(taken, amount);
            tribes[i].economy.stock = stock;
            Ok(EconomyEvent::Harvested {
                tribe_id,
                worker_id,
                x,
                y,
                resource,
                amount,
            })
        }
        TribeAction::Build { tribe_id, building } => {
            let i = lookup(tribe_id)?;
            let tribe = &mut tribes[i];
            let stock = prepare_build(map, tribe, residents, building)?;
            tribe.economy.complete_build(building, stock);
            Ok(EconomyEvent::Built { tribe_id, building })
        }
        TribeAction::BuildAt {
            tribe_id,
            building,
            x,
            y,
        } => {
            let (i, placement, stock) =
                check_build_at(map, tribes, residents, tribe_id, building, x, y)?;
            let economy = &mut tribes[i].economy;
            economy.complete_build(building, stock);
            economy.placed.push(placement);
            economy.placed.sort_unstable_by_key(placement_order);
            map.occupy_ecology_footprint(placement);
            Ok(EconomyEvent::BuiltAt {
                tribe_id,
                placement,
            })
        }
        TribeAction::Craft { tribe_id, batches } => {
            let i = lookup(tribe_id)?;
            let tribe = &mut tribes[i];
            let stock = prepare_craft(map, tribe, residents, batches)?;
            tribe.economy.stock = stock;
            Ok(EconomyEvent::Crafted { tribe_id, batches })
        }
        TribeAction::Trade {
            from,
            to,
            offer,
            offer_count,
            request,
            request_count,
        } => {
            let (i, j) = (lookup(from)?, lookup(to)?);
            let (sa, sb) = check_trade(
                &tribes[i],
                &tribes[j],
                residents,
                (offer, offer_count),
                (request, request_count),
            )?;
            tribes[i].economy.stock = sa;
            tribes[j].economy.stock = sb;
            Ok(EconomyEvent::Traded {
                from,
                to,
                offer,
                offer_count,
                request,
                request_count,
            })
        }
        TribeAction::FoundNation { tribe_id } => {
            let i = lookup(tribe_id)?;
            let territory = prepare_nation(map, tribes, &tribes[i], residents)?;
            tribes[i].economy.nation = Some(Nation {
                policy: NationPolicy::Subsistence,
                territory,
            });
            Ok(EconomyEvent::Founded {
                tribe_id,
                territory,
            })
        }
        TribeAction::SetPolicy { tribe_id, policy } => {
            let i = lookup(tribe_id)?;
            check_policy(&tribes[i], residents, policy)?;
            tribes[i]
                .economy
                .nation
                .as_mut()
                .expect("validated nation")
                .policy = policy;
            Ok(EconomyEvent::PolicyChanged { tribe_id, policy })
        }
    }
}

pub(crate) fn apply(
    map: &mut Map,
    tribes: &mut [Tribe],
    residents: &[Resident],
    action: TribeAction,
) -> EconomyEvent {
    checked_apply(map, tribes, residents, action)
        .unwrap_or_else(|reason| EconomyEvent::Rejected { action, reason })
}

fn find_harvest(
    map: &Map,
    tribe: &Tribe,
    residents: &[Resident],
    item: Commodity,
    wished: u32,
) -> Option<TribeAction> {
    let source = item.resource()?;
    let room = tribe
        .economy
        .capacity()
        .saturating_sub(tribe.economy.stock.total() as u32);
    let max = room.min(wished).min(u32::from(HARVEST_LIMIT)) as u16;
    if max == 0 {
        return None;
    }
    let (x, y) = (tribe.x, tribe.y);
    let ymax = (y + CAMP_REACH).min(map.height - 1);
    let xmax = (x + CAMP_REACH).min(map.width - 1);
    for dy in y.saturating_sub(CAMP_REACH)..=ymax {
        for dx in x.saturating_sub(CAMP_REACH)..=xmax {
            if distance(x, y, dx, dy) > u64::from(CAMP_REACH) || !map.passable(dx, dy) {
                continue;
            }
            let amount = map.resource_at(dx, dy, source).min(max);
            if amount != 0 && worker(residents, tribe.id, dx, dy, map).is_some() {
                return Some(TribeAction::Harvest {
                    tribe_id: tribe.id,
                    x: dx,
                    y: dy,
                    resource: item,
                    amount,
                });
            }
        }
    }
    None
}

fn plan(
    map: &Map,
    tribes: &[Tribe],
    tribe: &Tribe,
    residents: &[Resident],
    alive: usize,
    allow_founding: bool,
    tick: u64,
) -> Option<TribeAction> {
    if alive == 0 || !map.passable(tribe.x, tribe.y) {
        return None;
    }
    let econ = &tribe.economy;
    let id = tribe.id;
    if allow_founding && econ.warehouse && econ.nation.is_none() && alive >= FOUNDING_POPULATION {
        return Some(TribeAction::FoundNation { tribe_id: id });
    }
    if let Some(building) = econ.choose_plan() {
        let (wood, stone) = building.cost();
        if econ.stock.wood >= wood && econ.stock.stone >= stone {
            if !map.ecology_enabled() {
                return Some(TribeAction::Build {
                    tribe_id: id,
                    building,
                });
            }
            if let Some(action) = autonomous::build_order(map, tribes, tribe, residents, building) {
                return Some(action);
            }
        }
        for (item, needed) in [
            (Commodity::Wood, wood.saturating_sub(econ.stock.wood)),
            (Commodity::Stone, stone.saturating_sub(econ.stock.stone)),
        ] {
            if let Some(action) = find_harvest(map, tribe, residents, item, needed) {
                return Some(action);
            }
        }
    }
    let policy = econ.nation.map_or(NationPolicy::Subsistence, |n| n.policy);
    let food_goal = if map.ecology_enabled() {
        (alive as u32).clamp(2, 5)
    } else {
        (alive as u32 * 2).min(12)
    };
    let food_window =
        !map.ecology_enabled() || autonomous::food_window(tribe.id, tick, residents, alive);
    if (policy != NationPolicy::Craft || map.ecology_enabled()) && food_window {
        if let Some(action) = find_harvest(
            map,
            tribe,
            residents,
            Commodity::Food,
            food_goal.saturating_sub(econ.stock.food),
        ) {
            return Some(action);
        }
    }
    if policy == NationPolicy::Territorial {
        if let Some(action) = find_harvest(
            map,
            tribe,
            residents,
            Commodity::Stone,
            12_u32.saturating_sub(econ.stock.stone),
        ) {
            return Some(action);
        }
    }
    if econ.workshop && econ.stock.planks < 8 {
        if econ.stock.wood >= 2 {
            return Some(TribeAction::Craft {
                tribe_id: id,
                batches: 1,
            });
        }
        if let Some(action) =
            find_harvest(map, tribe, residents, Commodity::Wood, 2 - econ.stock.wood)
        {
            return Some(action);
        }
    }
    if map.ecology_enabled() {
        // A full reserve can refill after work/logistics. Otherwise a
        // constant ration trickle can monopolize every interval.
        None
    } else {
        find_harvest(
            map,
            tribe,
            residents,
            Commodity::Food,
            food_goal.saturating_sub(econ.stock.food),
        )
    }
}

pub(crate) fn run(
    map: &mut Map,
    residents: &mut [Resident],
    tribes: &mut [Tribe],
    tick: u64,
    events: &mut Vec<EventKind>,
    allow_local_founding: bool,
) {
    // A ration is a transfer out of stock, never a free meal. Actors still
    // consume it through their own behavior, so individual needs are preserved.
    for resident in residents.iter_mut() {
        if resident.health == 0
            || resident.hunger < 24
            || resident.food >= MAX_CARRIED_FOOD
            || resident.food != 0
        {
            continue;
        }
        let Some(tribe_id) = resident.tribe_id else {
            continue;
        };
        let Ok(index) = tribes.binary_search_by_key(&tribe_id, |t| t.id) else {
            continue;
        };
        let tribe = &mut tribes[index];
        if !tribe.economy.settlement || distance(resident.x, resident.y, tribe.x, tribe.y) > 1 {
            continue;
        }
        if tribe.economy.stock.remove(Commodity::Food, 1).is_some() {
            resident.food += 1;
            events.push(EventKind::Economy {
                event: EconomyEvent::Rationed {
                    tribe_id,
                    resident_id: resident.id,
                },
            });
        }
    }

    let ecology = map.ecology_enabled();
    if ecology {
        autonomous::shelter(map, tribes, residents, tick, events);
    }

    for i in 0..tribes.len() {
        let id = tribes[i].id;
        if !tick.wrapping_add(id).is_multiple_of(TOWN_INTERVAL) {
            continue;
        }
        let alive = residents.iter().filter(|r| live_member(r, id)).count();
        let tribe = &tribes[i];
        let can_found =
            if allow_local_founding && tribe.economy.warehouse && tribe.economy.nation.is_none() {
                let candidate = Territory::around(tribe.x, tribe.y, map.width, map.height);
                !tribes.iter().any(|other| {
                    other
                        .economy
                        .nation
                        .is_some_and(|n| n.territory.intersects(candidate))
                })
            } else {
                false
            };
        let housing = autonomous::plan_housing(map, tribes, tribe, residents, alive, tick);
        let action = if let Some(decision) = housing {
            match decision {
                autonomous::HousingOrder::Action(action) => action,
                autonomous::HousingOrder::Approach(event) => {
                    events.push(event);
                    continue;
                }
            }
        } else if let Some(action) = plan(map, tribes, tribe, residents, alive, can_found, tick) {
            action
        } else {
            if !ecology {
                continue;
            }
            if let Some(event) = autonomous::try_equipment(map, &mut tribes[i], residents, alive) {
                events.push(EventKind::Economy { event });
                continue;
            }
            if let Some(action) = autonomous::gather_spare(map, &tribes[i], residents, alive) {
                action
            } else {
                if let Some(event) = autonomous::seek_work(map, &tribes[i], residents, alive, tick)
                {
                    events.push(event);
                    continue;
                }
                let Some(action) = find_harvest(
                    map,
                    &tribes[i],
                    residents,
                    Commodity::Food,
                    (alive as u32 * 2)
                        .min(12)
                        .saturating_sub(tribes[i].economy.stock.food),
                ) else {
                    continue;
                };
                action
            }
        };
        let event = apply(map, tribes, residents, action);
        if let EconomyEvent::BuiltAt { placement, .. } = event {
            if let Some(resident) = residents.iter_mut().find(|r| {
                can_build_at(r, id, map, placement)
                    && (placement.building != Building::Residence || r.age_ticks >= 20)
            }) {
                resident.activity = Activity::Working;
            }
        }
        if let EconomyEvent::Harvested { worker_id, .. } = event {
            if let Some(resident) = residents.iter_mut().find(|r| r.id == worker_id) {
                resident.activity = Activity::Working;
                resident.energy = resident.energy.saturating_sub(3);
            }
        }
        events.push(EventKind::Economy { event });
    }
}

/// A small additional native trade job lets communities build a real surplus
/// instead of every village pursuing the identical immediate construction cap.
/// Survival remains in the ordinary loop and active couriers aren't reassigned.
pub(crate) fn trade_specialization(
    map: &mut Map,
    tribes: &mut [Tribe],
    residents: &mut [Resident],
    carriers: &std::collections::BTreeSet<u64>,
    tick: u64,
    events: &mut Vec<EventKind>,
) {
    if tribes.len() < 2 {
        return;
    }
    for i in 0..tribes.len() {
        let id = tribes[i].id;
        if !tick.wrapping_add(id).is_multiple_of(24) || !tribes[i].economy.warehouse {
            continue;
        }
        let mut available: Vec<_> = residents
            .iter()
            .filter(|r| {
                r.tribe_id == Some(id)
                    && r.is_adult()
                    && r.health > 0
                    && r.hunger < 65
                    && r.energy > 26
                    && !carriers.contains(&r.id)
                    && r.combat_duty == crate::CombatDuty::Civilian
            })
            .cloned()
            .collect();
        if available.is_empty() {
            continue;
        }
        let tribe = &tribes[i];
        let mut choices = Vec::new();
        for item in [Commodity::Wood, Commodity::Stone] {
            if tribe.economy.stock.count(item) >= 16
                || !tribes
                    .iter()
                    .any(|t| t.id != id && t.economy.settlement && t.economy.stock.count(item) < 8)
            {
                continue;
            }
            let Some(resource) = item.resource() else {
                continue;
            };
            let mut local = 0u32;
            for y in tribe.y.saturating_sub(CAMP_REACH)..=(tribe.y + CAMP_REACH).min(map.height - 1)
            {
                for x in
                    tribe.x.saturating_sub(CAMP_REACH)..=(tribe.x + CAMP_REACH).min(map.width - 1)
                {
                    if distance(tribe.x, tribe.y, x, y) <= u64::from(CAMP_REACH)
                        && map.passable(x, y)
                    {
                        local += u32::from(map.resource_at(x, y, resource));
                    }
                }
            }
            if local > 0 {
                choices.push((
                    std::cmp::Reverse(local),
                    if (id % 2 == 1) == (item == Commodity::Wood) {
                        0
                    } else {
                        1
                    },
                    item,
                ));
            }
        }
        choices.sort_by_key(|c| (c.0, c.1));
        let Some((_, _, item)) = choices.first().copied() else {
            continue;
        };
        if let Some(action) = find_harvest(
            map,
            tribe,
            &available,
            item,
            16 - tribe.economy.stock.count(item),
        ) {
            let e = apply(map, tribes, &available, action);
            if let EconomyEvent::Harvested { worker_id, .. } = e {
                if let Some(worker) = residents.iter_mut().find(|r| r.id == worker_id) {
                    worker.energy = worker.energy.saturating_sub(3);
                    worker.activity = Activity::Working;
                }
            }
            events.push(EventKind::Economy { event: e });
        } else if let Some(e) =
            autonomous::seek_trade_material(map, tribe, &mut available, tick, item)
        {
            if let EventKind::Moved { id, .. } = e {
                if let Some(worker) = available.into_iter().find(|r| r.id == id) {
                    if let Some(actual) = residents.iter_mut().find(|r| r.id == id) {
                        *actual = worker;
                    }
                }
            }
            events.push(e);
        }
    }
}
