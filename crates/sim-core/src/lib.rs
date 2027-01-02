//! The only authority over world state. No clock, renderer, network or filesystem
//! access in this library. One call to step advances one logical tick.
mod authority;
mod behavior;
mod civilization;
mod combat;
mod diplomacy;
mod diplomatic_intent;
pub use diplomatic_intent::*;
mod commerce;
mod economy;
mod industry;
pub use commerce::{
    Cargo, CargoEnd, Commerce, Loan, MarketEvent, MarketEventKind, MarketPolicy, MarketRoute,
    MarketTown, Organization, OrganizationKind, Payment, ProcessRecipe, RoadSegment, Shipment,
};
pub use industry::{
    BuildingCondition, CropKind, CropRecipe, EconomyDevelopment, Farm, Herd, IndustryEvent,
    IndustryEventKind, ProductionLedger, TownDevelopment,
};
mod food_dispute;
mod wildlife;
pub use wildlife::{
    Animal, AnimalEvent, AnimalEventType, AnimalSpecies, AnimalState, Wildlife, WILDLIFE_LIMIT,
};
mod footprint;
mod foraging;
mod life;
mod map;
mod tribe;
mod valley;
mod world_setup;
pub use civilization::*;
pub use valley::{
    Council, CrisisChoice, CrisisMandate, CrisisOutcome, CrisisQuote, CrisisReason, CrisisRecord,
    GranaryChoice, Mandate, Valley, ValleyForecast, COUNCIL_PERIOD,
};
pub use world_setup::{MapPreset, Scenario, VillageSpec, WorldSetup};

pub use authority::{Capability, Role};
pub use behavior::Navigation;
pub use combat::{CombatDuty, CombatEvent};
use diplomacy::Relations;
pub use diplomacy::{
    DiplomaticAction, DiplomaticEvent, DiplomaticKind, DiplomaticOrigin, DiplomaticRejection,
    Relation, RelationStatus, DIPLOMACY_COOLDOWN,
};
pub use economy::{
    Building, Commodity, Economy, EconomyEvent, EconomyRejection, EquipmentKind, EquipmentStock,
    Nation, NationPolicy, ResidentialExpansion, Stock, Territory, TribeAction,
};
pub use food_dispute::{
    DisputeOutcome, DisputeReason, DisputeRecord, FoodDispute, FoodDisputeQuote, FoodDisputes,
};
pub use footprint::PlacedBuilding;
pub use foraging::FoodKnowledge;
pub use life::{Activity, DeathCause, MAX_CARRIED_FOOD, NEED_MAX};
pub use tribe::{Tribe, DEFAULT_TRIBE_SIZE, MAX_TRIBES, MAX_TRIBE_SIZE};

use hecs::World;
pub use map::{
    Deposit, EcologyChange, EcologyKind, EcologyProfile, EcologySnapshot, EcologyStage,
    EcologyView, EditArea, EditError, EditOperation, EditOutcome, MapEdit, RandomSite, Rect,
    Resource, Terrain, TerrainGeneration, Tile, TileEdit, CHUNK_SIDE, DEFAULT_SIDE,
    MAX_BRUSH_RADIUS, MAX_DEPOSIT_AMOUNT, MAX_ECOLOGY_SITES, MAX_EDIT_TILES, MAX_ELEVATION,
    MAX_MAP_SIDE, MAX_OVERRIDES, MIN_ELEVATION,
};
use serde::{Deserialize, Serialize};

pub const POPULATION_LIMIT: usize = 1_000;
pub const QUEUE_LIMIT: usize = 4_096;
pub const SNAPSHOT_VERSION: u32 = 24;
// Largest integer represented exactly by the JSON/Godot view as well as by Rust.
const MAX_RESIDENT_ID: u64 = (1 << 53) - 1;
/// Prototype scheduling rate. Changing presentation speed never changes a tick.
pub const TICKS_PER_SECOND: u32 = 10;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Species {
    Human,
    Elf,
    Dwarf,
    Orc,
}

/// Stable, game-owned id; never expose an ECS handle in files or the UI.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Resident {
    pub id: u64,
    pub species: Species,
    pub x: u32,
    pub y: u32,
    pub age_ticks: u32,
    pub hunger: u16,
    pub energy: u16,
    pub health: u16,
    pub reproduction_cooldown: u16,
    pub food: u16,
    pub activity: Activity,
    pub nav: Navigation,
    #[serde(default, skip_serializing_if = "FoodKnowledge::is_empty")]
    pub food_knowledge: FoodKnowledge,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tribe_id: Option<u64>,
    #[serde(default)]
    pub combat_duty: CombatDuty,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    Diplomacy {
        action: DiplomaticAction,
    },
    SetCombatEnabled {
        enabled: bool,
    },
    SetGuard {
        resident_id: u64,
        enabled: bool,
    },
    Spawn {
        species: Species,
    },
    ModelProposal {
        serial: u64,
        action: ModelAction,
    },
    SpawnAt {
        species: Species,
        x: u32,
        y: u32,
    },
    FoundTribe {
        species: Species,
        count: u16,
        x: u32,
        y: u32,
    },
    TribeAction {
        action: TribeAction,
    },
    Paint {
        x: u32,
        y: u32,
        terrain: Terrain,
    },
}

/// Native allowlist for already-scoped provider proposals.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
pub enum ModelAction {
    Social {
        resident_id: u64,
        choice: SocialChoice,
    },
    Civilization {
        tribe_id: u64,
        choice: CivilizationChoice,
    },
    FoodDispute {
        tribe_id: u64,
        expected_target: u64,
    },
    Granary {
        tribe_id: u64,
        choice: GranaryChoice,
    },
    Crisis {
        tribe_id: u64,
        round: u64,
        choice: CrisisChoice,
    },
    Rest {
        resident_id: u64,
    },
    Build {
        tribe_id: u64,
        building: Building,
    },
    Craft {
        tribe_id: u64,
        batches: u16,
    },
    SetPolicy {
        tribe_id: u64,
        policy: NationPolicy,
    },
}

impl ModelAction {
    fn tribe_action(self) -> Option<TribeAction> {
        Some(match self {
            Self::Granary { .. }
            | Self::Crisis { .. }
            | Self::Rest { .. }
            | Self::Social { .. }
            | Self::Civilization { .. }
            | Self::FoodDispute { .. } => return None,
            Self::Build {
                building: Building::Residence,
                ..
            } => return None,
            Self::Build { tribe_id, building } => TribeAction::Build { tribe_id, building },
            Self::Craft { tribe_id, batches } if (1..=4).contains(&batches) => {
                TribeAction::Craft { tribe_id, batches }
            }
            Self::Craft { .. } => return None,
            Self::SetPolicy { tribe_id, policy } => TribeAction::SetPolicy { tribe_id, policy },
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Rejection {
    PopulationLimit,
    OutsideMap,
    Impassable,
    IdExhausted,
    TribeSize,
    TribeLimit,
    HomeOccupied,
    GuardUnavailable,
    ProtectedHome,
    ProtectedFootprint,
    MapOverrideLimit,
    TickExhausted,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum EventKind {
    Market {
        event: MarketEvent,
    },
    Industry {
        event: IndustryEvent,
    },
    Diplomacy {
        event: DiplomaticEvent,
    },
    DiplomaticIntentOpened {
        intent_id: u64,
        action: DiplomaticAction,
    },
    Combat {
        event: CombatEvent,
    },
    ModelResolved {
        serial: u64,
        applied: bool,
    },
    TribeFounded {
        id: u64,
        count: u16,
    },
    Economy {
        event: EconomyEvent,
    },
    Spawned {
        id: u64,
    },
    Born {
        id: u64,
        parent: u64,
        other_parent: u64,
    },
    Died {
        id: u64,
        cause: DeathCause,
    },
    Moved {
        id: u64,
        x: u32,
        y: u32,
    },
    Gathered {
        id: u64,
        x: u32,
        y: u32,
        resource: Resource,
        amount: u16,
    },
    Ate {
        id: u64,
    },
    Rested {
        id: u64,
    },
    Painted {
        x: u32,
        y: u32,
        terrain: Terrain,
    },
    Rejected {
        reason: Rejection,
    },
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Event {
    pub tick: u64,
    pub kind: EventKind,
}

/// The wire format for this prototype; never serialize hecs entities or hash
/// table iteration order. Future format changes require a new schema version.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "SnapshotWire")]
pub struct Snapshot {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub economic_development: Option<EconomyDevelopment>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub civilization: Option<Civilization>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub valley: Option<Valley>,
    pub version: u32,
    pub seed: u64,
    pub tick: u64,
    pub rng_state: u64,
    pub next_resident_id: u64,
    pub terrain_generation: TerrainGeneration,
    pub width: u32,
    pub height: u32,
    pub entities: Vec<Resident>,
    pub tribes: Vec<Tribe>,
    pub relations: Vec<Relation>,
    pub combat_enabled: bool,
    pub ecology: EcologySnapshot,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub wildlife: Option<Wildlife>,
    pub edits: Vec<TileEdit>,
    pub pending: Vec<Command>,
}

/// Deserialize older snapshots only through the closed legacy shape. A v3
/// document with missing physiology or mixing v2/v3 records is rejected.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct SnapshotWire {
    economic_development: Option<EconomyDevelopment>,
    civilization: Option<Civilization>,
    valley: Option<Valley>,
    version: u32,
    seed: u64,
    tick: u64,
    rng_state: u64,
    next_resident_id: Option<u64>,
    terrain_generation: Option<TerrainGeneration>,
    width: u32,
    height: u32,
    entities: Vec<ResidentWire>,
    tribes: Option<Vec<Tribe>>,
    relations: Option<Vec<Relation>>,
    combat_enabled: Option<bool>,
    ecology: Option<EcologySnapshot>,
    wildlife: Option<Wildlife>,
    edits: Vec<TileEdit>,
    pending: Vec<Command>,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum ResidentWire {
    Current(Resident),
    Legacy(LegacyResident),
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct LegacyResident {
    id: u64,
    species: Species,
    x: u32,
    y: u32,
}

impl TryFrom<SnapshotWire> for Snapshot {
    type Error = &'static str;

    fn try_from(wire: SnapshotWire) -> Result<Self, Self::Error> {
        let mut entities = Vec::with_capacity(wire.entities.len().min(POPULATION_LIMIT));
        for record in wire.entities {
            let resident = match (wire.version, record) {
                (1 | 2, ResidentWire::Legacy(old)) => {
                    Resident::newborn(old.id, old.species, old.x, old.y)
                }
                (3, ResidentWire::Current(current)) if current.tribe_id.is_none() => current,
                (4..=SNAPSHOT_VERSION, ResidentWire::Current(current)) => current,
                _ => return Err("resident fields do not match snapshot schema"),
            };
            if wire.version < 14 && !resident.food_knowledge.is_empty() {
                return Err("legacy snapshot contains food knowledge");
            }
            entities.push(resident);
        }
        let next_resident_id = match (wire.version, wire.next_resident_id) {
            (1 | 2, None) => entities
                .last()
                .map_or(1, |resident| resident.id.saturating_add(1)),
            (3..=SNAPSHOT_VERSION, Some(next)) => next,
            _ => return Err("resident allocator does not match snapshot schema"),
        };
        let tribes = match (wire.version, wire.tribes) {
            (1..=3, None) => Vec::new(),
            (4..=SNAPSHOT_VERSION, Some(tribes)) => tribes,
            _ => return Err("tribe state does not match snapshot schema"),
        };
        let (relations, combat_enabled) = match (wire.version, wire.relations, wire.combat_enabled)
        {
            (1..=5, None, None) => (Vec::new(), false),
            (6..=SNAPSHOT_VERSION, Some(relations), Some(combat_enabled)) => {
                (relations, combat_enabled)
            }
            _ => return Err("diplomacy or combat state does not match snapshot schema"),
        };
        let terrain_generation = match (wire.version, wire.terrain_generation) {
            (1..=6, None) => TerrainGeneration::LegacyPatchesV1,
            (7..=SNAPSHOT_VERSION, Some(generation))
                if wire.version >= 16 || generation != TerrainGeneration::NaturalReliefV3 =>
            {
                generation
            }
            _ => return Err("terrain generator does not match snapshot schema"),
        };
        let ecology = match (wire.version, wire.ecology) {
            (1..=8, None) => EcologySnapshot::default(),
            (9..=18, Some(ecology)) if ecology.random.is_none() => ecology,
            (19..=SNAPSHOT_VERSION, Some(ecology))
                if ecology.enabled_since.is_some() == ecology.random.is_some() =>
            {
                ecology
            }
            _ => return Err("ecology state does not match snapshot schema"),
        };
        if wire.version < 21 && ecology.has_richer_fields() {
            return Err("legacy snapshot contains richer ecology");
        }
        if ecology.profile.is_some() != ecology.extra_fruit.is_some()
            || ecology.profile.is_some() && ecology.enabled_since != Some(0)
        {
            return Err("invalid richer ecology marker");
        }
        if wire.version < 20 && wire.wildlife.is_some()
            || wire.version >= 20 && wire.wildlife.is_some() != ecology.enabled_since.is_some()
        {
            return Err("wildlife state does not match snapshot schema");
        }
        if wire.version < 22 && wire.economic_development.is_some() {
            return Err("legacy snapshot contains economic development");
        }
        if wire.version < 23
            && wire
                .economic_development
                .as_ref()
                .is_some_and(|d| d.has_infrastructure())
        {
            return Err("legacy snapshot contains infrastructure");
        }
        if wire.version < 24
            && wire
                .economic_development
                .as_ref()
                .is_some_and(|d| d.has_building_lifecycle())
        {
            return Err("legacy snapshot contains building lifecycle");
        }
        Ok(Self {
            economic_development: wire.economic_development,
            wildlife: wire.wildlife,
            version: wire.version,
            valley: wire.valley,
            civilization: wire.civilization,
            ecology,
            terrain_generation,
            seed: wire.seed,
            tick: wire.tick,
            rng_state: wire.rng_state,
            next_resident_id,
            width: wire.width,
            height: wire.height,
            entities,
            tribes,
            relations,
            combat_enabled,
            edits: wire.edits,
            pending: wire.pending,
        })
    }
}

pub struct Simulation {
    economic_development: Option<EconomyDevelopment>,
    civilization: Option<Civilization>,
    fresh_world: bool,
    valley: Option<Valley>,
    world: World,
    tribes: Vec<Tribe>,
    relations: Relations,
    combat_enabled: bool,
    map: map::Map,
    seed: u64,
    tick: u64,
    rng_state: u64,
    next_resident_id: u64,
    pending: Vec<Command>,
    diplomatic_ledger: diplomatic_intent::DiplomaticLedger,
    legacy_diplomatic_targets:
        std::collections::BTreeMap<u64, diplomatic_intent::LegacyDiplomaticBinding>,
}

impl Simulation {
    pub fn new(seed: u64) -> Self {
        Self::with_dimensions(seed, DEFAULT_SIDE, DEFAULT_SIDE).expect("default map is valid")
    }

    pub fn with_dimensions(seed: u64, width: u32, height: u32) -> Result<Self, EditError> {
        Self::with_terrain_generation(seed, width, height, TerrainGeneration::default())
    }

    /// Natural sources are opt-in: older saves and curated, finite-resource
    /// fixtures keep their original terrain and authored resource behavior.
    pub fn with_ecology(seed: u64, width: u32, height: u32) -> Result<Self, EditError> {
        Self::with_ecology_generation(seed, width, height, TerrainGeneration::default())
    }

    /// Explicit terrain version for curated maps and regression fixtures.
    pub fn with_ecology_generation(
        seed: u64,
        width: u32,
        height: u32,
        generation: TerrainGeneration,
    ) -> Result<Self, EditError> {
        let mut sim = Self::with_terrain_generation(seed, width, height, generation)?;
        sim.enable_ecology();
        Ok(sim)
    }

    /// Explicit new-world-only richer profile. Restored legacy worlds and
    /// already activated ecology cannot silently change their mechanics.
    pub fn with_richer_ecology_generation(
        seed: u64,
        width: u32,
        height: u32,
        generation: TerrainGeneration,
    ) -> Result<Self, EditError> {
        let mut sim = Self::with_terrain_generation(seed, width, height, generation)?;
        sim.enable_richer_ecology();
        Ok(sim)
    }
    pub fn enable_richer_ecology(&mut self) -> bool {
        if !self.fresh_world || self.tick != 0 || self.population() != 0 || !self.tribes.is_empty()
        {
            return false;
        }
        let enabled = self.map.enable_richer_ecology();
        if enabled {
            self.map.enable_wildlife();
        }
        enabled
    }
    pub fn richer_ecology_enabled(&self) -> bool {
        self.map.richer_ecology_enabled()
    }

    pub fn economic_development(&self) -> Option<&EconomyDevelopment> {
        self.economic_development.as_ref()
    }

    /// New-world-only opt in. Old saves never silently acquire new mechanics.
    pub fn enable_economic_development(&mut self) -> bool {
        if !self.fresh_world
            || self.tick != 0
            || self.population() != 0
            || !self.tribes.is_empty()
            || self.economic_development.is_some()
        {
            return false;
        }
        self.economic_development = Some(EconomyDevelopment::default());
        true
    }

    /// Settings are scoped to an already-enabled world and persist in its save.
    pub fn set_economic_hazards(&mut self, disease: bool, famine: bool) -> bool {
        let Some(development) = self.economic_development.as_mut() else {
            return false;
        };
        development.disease_enabled = disease;
        development.famine_enabled = famine;
        for town in development.towns.values_mut() {
            if !disease {
                town.sick.clear();
            }
            if !famine {
                town.famine = false;
            }
        }
        true
    }

    /// Change only the next sowing plan; an already funded crop keeps its recipe.
    pub fn set_crop_recipe(&mut self, tribe: u64, recipe: CropRecipe) -> bool {
        if !recipe.valid() || !self.tribes.iter().any(|t| t.id == tribe) {
            return false;
        }
        let Some(development) = self.economic_development.as_mut() else {
            return false;
        };
        development.towns.entry(tribe).or_default().crop_plan = Some(recipe);
        true
    }

    pub fn clear_crop_recipe(&mut self, tribe: u64) -> bool {
        if !self.tribes.iter().any(|t| t.id == tribe) {
            return false;
        }
        let Some(development) = self.economic_development.as_mut() else {
            return false;
        };
        if let Some(town) = development.towns.get_mut(&tribe) {
            town.crop_plan = None;
        }
        true
    }

    /// Explicit player action, scoped to existing new-economy worlds.
    /// Validate all resulting layout, stock, and lodging before changing anything.
    fn plan_economic_demolition(
        &self,
        tribe: u64,
        x: u32,
        y: u32,
    ) -> Result<(Vec<Tribe>, PlacedBuilding), &'static str> {
        let Some(development) = self.economic_development.as_ref() else {
            return Err("economy_disabled");
        };
        let Some(i) = self.tribes.iter().position(|t| t.id == tribe) else {
            return Err("unknown_tribe");
        };
        let Some(placement) = self.tribes[i]
            .economy
            .placed
            .iter()
            .find(|p| p.x == x && p.y == y)
            .copied()
        else {
            return Err("no_structure");
        };
        if placement.building == Building::Settlement {
            return Err("protected_settlement");
        }
        if self
            .residents()
            .iter()
            .any(|r| placement.contains(r.x, r.y))
        {
            return Err("occupied_structure");
        }
        let mut candidate = self.tribes.clone();
        let camp = (candidate[i].x, candidate[i].y);
        let economy = &mut candidate[i].economy;
        if placement.building == Building::Warehouse {
            if economy.nation.is_some()
                || development
                    .commerce
                    .shipments
                    .iter()
                    .any(|s| s.cargo.owner == tribe || s.cargo.receiver == tribe)
            {
                return Err("warehouse_required");
            }
            economy.warehouse = false;
        } else if placement.building == Building::Workshop {
            if !economy.equipment.is_empty() {
                return Err("workshop_has_equipment");
            }
            economy.workshop = false;
        }
        economy.placed.retain(|p| *p != placement);
        if !economy.validate(camp.0, camp.1, self.map.width, self.map.height) {
            return Err("inventory_or_lodging");
        }
        if footprint::validate_layout(&candidate, &self.map, SNAPSHOT_VERSION).is_err() {
            return Err("disconnected_structure");
        }
        Ok((candidate, placement))
    }

    pub fn preview_economic_demolition(
        &self,
        tribe: u64,
        x: u32,
        y: u32,
    ) -> Result<(), &'static str> {
        self.plan_economic_demolition(tribe, x, y).map(|_| ())
    }

    pub fn demolish_economic_building(
        &mut self,
        tribe: u64,
        x: u32,
        y: u32,
    ) -> Result<(), &'static str> {
        let (candidate, placement) = self.plan_economic_demolition(tribe, x, y)?;
        self.tribes = candidate;
        self.map.vacate_ecology_footprint(placement);
        if let Some(development) = self.economic_development.as_mut() {
            development.record_demolition(tribe, (x, y), self.tick);
        }
        Ok(())
    }

    /// A human may override a country's fiscal policy; None restores native policy.
    pub fn set_economic_tax(&mut self, tribe: u64, rate: Option<u16>) -> bool {
        if rate.is_some_and(|r| r > 2000) {
            return false;
        }
        let Some(policy) = self
            .tribes
            .iter()
            .find(|t| t.id == tribe)
            .and_then(|t| t.economy.nation.map(|n| n.policy))
        else {
            return false;
        };
        let Some(d) = self.economic_development.as_mut() else {
            return false;
        };
        d.commerce.configure_tax(tribe, policy, rate, self.tick);
        true
    }

    pub fn set_market_policy(&mut self, tribe: u64, policy: Option<MarketPolicy>) -> bool {
        if !self
            .tribes
            .iter()
            .any(|t| t.id == tribe && t.economy.settlement)
        {
            return false;
        }
        let Some(d) = self.economic_development.as_mut() else {
            return false;
        };
        d.commerce.configure_market(tribe, policy, self.tick);
        true
    }

    pub fn ecology_enabled(&self) -> bool {
        self.map.ecology_enabled()
    }

    /// One-way world setting. No terrain or finite deposit is rewritten.
    pub fn enable_ecology(&mut self) -> bool {
        let enabled = self.map.enable_ecology();
        self.map.enable_wildlife();
        enabled
    }

    pub fn wildlife(&self) -> Option<&Wildlife> {
        self.map.wildlife.as_ref()
    }

    pub fn ecology_at(&self, x: u32, y: u32) -> Option<EcologyView> {
        self.map.ecology_at(x, y)
    }

    /// Row-major, clipped to exactly the matching map chunk. An absent source
    /// is included as None, so indices continue to line up with tile_chunk.
    pub fn ecology_chunk(&self, cx: u32, cy: u32) -> Vec<Option<EcologyView>> {
        self.map.ecology_chunk(cx, cy)
    }

    pub fn with_terrain_generation(
        seed: u64,
        width: u32,
        height: u32,
        generation: TerrainGeneration,
    ) -> Result<Self, EditError> {
        if !map::Map::valid_dimensions(width, height) {
            return Err(EditError::Dimensions);
        }
        Ok(Self {
            fresh_world: true,
            economic_development: None,
            world: World::new(),
            valley: None,
            civilization: None,
            tribes: Vec::new(),
            relations: Relations::default(),
            combat_enabled: false,
            map: map::Map::with_generation(seed, width, height, generation),
            seed,
            tick: 0,
            rng_state: seed,
            next_resident_id: 1,
            pending: Vec::new(),
            diplomatic_ledger: Default::default(),
            legacy_diplomatic_targets: Default::default(),
        })
    }

    /// Work submitted between ticks is applied in FIFO order at the next tick.
    /// No commands are silently discarded when the input queue is full.
    pub fn queue(&mut self, command: Command) -> Result<(), &'static str> {
        if self.tick == u64::MAX {
            return Err("tick counter exhausted");
        }
        if self.pending.len() >= QUEUE_LIMIT {
            return Err("command queue full");
        }
        if let Command::ModelProposal { serial, action } = &command {
            let binding = match *action {
                ModelAction::Civilization { tribe_id, choice }
                    if civilization::relation_choice(choice) =>
                {
                    self.civic_expected_target(tribe_id, choice)
                        .map(|target| (tribe_id, target))
                }
                ModelAction::FoodDispute {
                    tribe_id,
                    expected_target,
                } => Some((tribe_id, expected_target)),
                _ => None,
            };
            if self
                .pending
                .iter()
                .any(|c| matches!(c,Command::ModelProposal{serial:s,..} if s==serial))
            {
                // A reused serial cannot authorize either queued relationship proposal.
                self.legacy_diplomatic_targets.remove(serial);
            } else if let Some((actor, target)) = binding {
                self.legacy_diplomatic_targets.insert(
                    *serial,
                    diplomatic_intent::LegacyDiplomaticBinding {
                        action: *action,
                        target,
                        relation: self.relation_record(actor, target),
                    },
                );
            }
        }
        self.pending.push(command);
        Ok(())
    }

    /// Native queued model serials; includes duplicates for ownership validation.
    pub fn pending_model_serials(&self) -> Vec<u64> {
        self.pending
            .iter()
            .filter_map(|command| match command {
                Command::ModelProposal { serial, .. } => Some(*serial),
                _ => None,
            })
            .collect()
    }

    /// Cancel only host-owned model proposals which have not settled yet.
    /// Preserve the original order and every other native command.
    pub fn cancel_pending_model_serials(&mut self, serials: &[u64]) -> Vec<u64> {
        let mut canceled = Vec::new();
        self.pending.retain(|command| {
            if let Command::ModelProposal { serial, .. } = command {
                if serials.contains(serial) {
                    canceled.push(*serial);
                    return false;
                }
            }
            true
        });
        for serial in &canceled {
            self.legacy_diplomatic_targets.remove(serial);
        }
        canceled
    }

    /// A fresh scheduler must not reuse a receipt still in the saved command queue.
    pub fn highest_pending_model_serial(&self) -> u64 {
        self.pending
            .iter()
            .filter_map(|command| match command {
                Command::ModelProposal { serial, .. } => Some(*serial),
                _ => None,
            })
            .max()
            .unwrap_or_default()
    }

    pub fn tick(&self) -> u64 {
        self.tick
    }
    pub fn population(&self) -> usize {
        self.world.len() as usize
    }
    pub fn terrain_generation(&self) -> TerrainGeneration {
        self.map.terrain_generation()
    }

    pub fn seed(&self) -> u64 {
        self.seed
    }
    pub fn width(&self) -> u32 {
        self.map.width
    }
    pub fn height(&self) -> u32 {
        self.map.height
    }

    pub fn terrain_at(&self, x: u32, y: u32) -> Option<Terrain> {
        self.tile_at(x, y).map(|tile| tile.terrain)
    }
    pub fn tile_at(&self, x: u32, y: u32) -> Option<Tile> {
        self.map.tile(x, y)
    }

    /// Returns one clipped chunk of row-major terrain (east, then south).
    /// Nonexistent chunk indices return an empty vector.
    pub fn chunk(&self, cx: u32, cy: u32) -> Vec<Terrain> {
        self.tile_chunk(cx, cy)
            .into_iter()
            .map(|tile| tile.terrain)
            .collect()
    }

    pub fn tile_chunk(&self, cx: u32, cy: u32) -> Vec<Tile> {
        self.map.chunk(cx, cy)
    }

    /// Authoritative map editor transaction; does not advance a simulation tick.
    /// Use only from the local editor authority, never directly from an AI proposal.
    pub fn edit(&mut self, edit: MapEdit) -> Result<EditOutcome, EditError> {
        let protected = footprint::ProtectedTiles::new(&self.tribes);
        let outcome = self.map.edit_checked(edit, |p, before, after| {
            protected.validate(p, before, after)
        })?;
        self.invalidate_routes(&outcome);
        Ok(outcome)
    }
    pub fn undo(&mut self) -> Result<EditOutcome, EditError> {
        let protected = footprint::ProtectedTiles::new(&self.tribes);
        let outcome = self
            .map
            .undo_checked(|p, before, after| protected.validate(p, before, after))?;
        self.invalidate_routes(&outcome);
        Ok(outcome)
    }
    pub fn redo(&mut self) -> Result<EditOutcome, EditError> {
        let protected = footprint::ProtectedTiles::new(&self.tribes);
        let outcome = self
            .map
            .redo_checked(|p, before, after| protected.validate(p, before, after))?;
        self.invalidate_routes(&outcome);
        Ok(outcome)
    }

    fn invalidate_routes(&mut self, outcome: &EditOutcome) {
        if outcome.changed_tiles != 0 {
            self.map.remove_invalid_wildlife();
            for (_, resident) in self.world.query_mut::<&mut Resident>() {
                resident.nav = Navigation::default();
            }
        }
    }

    fn random(&mut self) -> u64 {
        self.rng_state = self.rng_state.wrapping_add(0x9e37_79b9_7f4a_7c15);
        map::mix(self.rng_state)
    }

    fn allocate_id(allocator: &mut u64) -> Option<u64> {
        if *allocator > MAX_RESIDENT_ID {
            return None;
        }
        let id = *allocator;
        *allocator += 1;
        Some(id)
    }

    fn spawn(&mut self, species: Species, position: Option<(u32, u32)>) -> EventKind {
        let Err(reason) = self.try_spawn(species, position) else {
            return EventKind::Spawned {
                id: self.next_resident_id - 1,
            };
        };
        EventKind::Rejected { reason }
    }

    fn try_spawn(
        &mut self,
        species: Species,
        position: Option<(u32, u32)>,
    ) -> Result<(), Rejection> {
        if self.population() >= POPULATION_LIMIT {
            return Err(Rejection::PopulationLimit);
        }
        if let Some((x, y)) = position {
            if !self.map.contains(x, y) {
                return Err(Rejection::OutsideMap);
            }
            if !self.map.passable(x, y) {
                return Err(Rejection::Impassable);
            }
        }
        let id = Self::allocate_id(&mut self.next_resident_id).ok_or(Rejection::IdExhausted)?;
        // Keep legacy seeded starting positions (including on river terrain).
        let (x, y) = position.unwrap_or_else(|| {
            (
                (self.random() % u64::from(self.map.width)) as u32,
                (self.random() % u64::from(self.map.height)) as u32,
            )
        });
        self.world.spawn((Resident::newborn(id, species, x, y),));
        Ok(())
    }

    fn found_tribe(
        &mut self,
        species: Species,
        count: u16,
        x: u32,
        y: u32,
    ) -> Result<u64, Rejection> {
        if !(1..=MAX_TRIBE_SIZE).contains(&count) {
            return Err(Rejection::TribeSize);
        }
        if self.tribes.len() >= MAX_TRIBES {
            return Err(Rejection::TribeLimit);
        }
        if !self.map.contains(x, y) {
            return Err(Rejection::OutsideMap);
        }
        if !self.map.passable(x, y) {
            return Err(Rejection::Impassable);
        }
        if self.tribes.iter().any(|tribe| tribe.x == x && tribe.y == y)
            || footprint::building_at(&self.tribes, x, y).is_some()
        {
            return Err(Rejection::HomeOccupied);
        }
        if self.population() + usize::from(count) > POPULATION_LIMIT {
            return Err(Rejection::PopulationLimit);
        }
        let next = self
            .next_resident_id
            .checked_add(u64::from(count))
            .filter(|&next| next <= MAX_RESIDENT_ID + 1)
            .ok_or(Rejection::IdExhausted)?;
        let id = self.tribes.len() as u64 + 1;
        self.tribes.push(Tribe {
            id,
            species,
            x,
            y,
            economy: Economy::default(),
        });
        self.map.occupy_ecology_at(x, y);
        for resident_id in self.next_resident_id..next {
            let mut resident = Resident::newborn(resident_id, species, x, y);
            resident.tribe_id = Some(id);
            if resident_id - self.next_resident_id < 2 {
                resident.combat_duty = CombatDuty::Guard;
            }
            self.world.spawn((resident,));
        }
        self.next_resident_id = next;
        Ok(id)
    }

    /// The explicit structure covering this cell (legacy installations remain
    /// inside their camp and do not occupy other cells).
    pub fn building_at(&self, x: u32, y: u32) -> Option<(u64, PlacedBuilding)> {
        footprint::building_at(&self.tribes, x, y)
    }

    /// Validate an explicit construction exactly as at Tick commit, without
    /// consuming supplies or reserving space. A later command rechecks state.
    pub fn check_build_at(
        &self,
        tribe_id: u64,
        building: Building,
        x: u32,
        y: u32,
    ) -> Result<PlacedBuilding, EconomyRejection> {
        economy::check_build_at(
            &self.map,
            &self.tribes,
            &self.residents(),
            tribe_id,
            building,
            x,
            y,
        )
        .map(|(_, placement, _)| placement)
    }

    /// Read only one selected tribe's housing outlook. The UI does not run
    /// bounded plot searches for every visible tribe on every frame.
    pub fn residential_status(&self, tribe_id: u64) -> Option<ResidentialExpansion> {
        let tribe = self.tribes.iter().find(|tribe| tribe.id == tribe_id)?;
        Some(economy::residential_expansion_status(
            &self.map,
            &self.tribes,
            tribe,
            &self.residents(),
        ))
    }

    pub fn tribes(&self) -> Vec<Tribe> {
        self.tribes.clone()
    }

    pub fn relations(&self) -> Vec<Relation> {
        self.relations.all()
    }
    pub fn relation_status(&self, a: u64, b: u64) -> RelationStatus {
        self.relations.status(a, b)
    }
    pub fn combat_enabled(&self) -> bool {
        self.combat_enabled
    }

    fn granary_available_at(&self, tribe_id: u64, tick: u64) -> bool {
        let round = tick.div_ceil(COUNCIL_PERIOD);
        let donor = (round.saturating_sub(1) % 2) + 1;
        self.valley.is_some()
            && tribe_id == donor
            && self
                .world
                .query::<&Resident>()
                .iter()
                .any(|(_, r)| r.tribe_id == Some(tribe_id) && r.health > 0)
    }
    fn crisis_available_at(&self, tribe_id: u64, round: u64, tick: u64) -> bool {
        tick.div_ceil(COUNCIL_PERIOD) == round
            && round != 0
            && self
                .valley
                .as_ref()
                .is_some_and(|v| v.crisis_mandate.is_none())
            && self
                .valley_crisis_at(round)
                .is_some_and(|q| q.actor == tribe_id && q.eligible)
    }

    /// Read-only model admission preview. Immediate directed choices use
    /// the captured current candidate; queued actions use the next native
    /// tick (the command loop runs after advancing the tick).
    /// This is not a promise that a later response remains executable.
    pub fn model_action_is_available(&self, action: &ModelAction) -> bool {
        let Some(next) = self.tick.checked_add(1) else {
            return false;
        };
        match *action {
            ModelAction::Social {
                resident_id,
                choice,
            } => {
                if matches!(choice, SocialChoice::Guard | SocialChoice::Flee) {
                    self.social_action_available(resident_id, choice, next)
                } else {
                    self.social_expected_target(resident_id, choice).is_some()
                }
            }
            ModelAction::Civilization { tribe_id, choice } => {
                self.civic_action_available(tribe_id, choice, next)
            }
            ModelAction::FoodDispute {
                tribe_id,
                expected_target,
            } => self.food_dispute_quote(tribe_id).is_some_and(|q| {
                q.eligible
                    && q.target == Some(expected_target)
                    && (self.relation_status(tribe_id, expected_target) == RelationStatus::Hostile
                        || self.diplomatic_candidate_available(
                            DiplomaticAction {
                                actor: tribe_id,
                                target: expected_target,
                                kind: DiplomaticKind::DeclareWar,
                            },
                            DiplomaticOrigin::Model,
                            DiplomaticIntentTrigger::FoodDispute,
                        ))
            }),
            ModelAction::Granary { tribe_id, .. } => self.granary_available_at(tribe_id, next),
            ModelAction::Crisis {
                tribe_id, round, ..
            } => self.crisis_available_at(tribe_id, round, next),
            ModelAction::Rest { resident_id } => self
                .world
                .query::<&Resident>()
                .iter()
                .any(|(_, r)| r.id == resident_id && behavior::model_rest_available(r, next)),
            _ => action.tribe_action().is_some_and(|a| {
                economy::model_economy_available(&self.map, &self.tribes, &self.residents(), a)
            }),
        }
    }

    pub fn step(&mut self) -> Vec<Event> {
        self.step_with_ai_control([false; 2], &[])
    }
    /// External assignment suppresses offline crisis action, including failures.
    /// Not part of durable world state; explicit recorded mandates still settle.
    pub fn step_with_crisis_control(&mut self, external: [bool; 2]) -> Vec<Event> {
        self.step_with_ai_control(external, &[])
    }
    pub fn step_with_ai_control(
        &mut self,
        external: [bool; 2],
        external_civilization: &[u64],
    ) -> Vec<Event> {
        let Some(next) = self.tick.checked_add(1) else {
            return vec![Event {
                tick: self.tick,
                kind: EventKind::Rejected {
                    reason: Rejection::TickExhausted,
                },
            }];
        };
        self.tick = next;
        self.map.advance_ecology(next);
        let commands = std::mem::take(&mut self.pending);
        let legacy_diplomatic_targets = std::mem::take(&mut self.legacy_diplomatic_targets);
        let first_new_id = self.next_resident_id;
        let mut events = Vec::with_capacity(commands.len());
        let mut rest_requests = std::collections::BTreeMap::new();
        for command in commands {
            let kind = match command {
                Command::Diplomacy { action } => EventKind::Diplomacy {
                    event: self.relations.manual(
                        &self.tribes,
                        |id| {
                            self.world
                                .query::<&Resident>()
                                .iter()
                                .any(|(_, r)| r.tribe_id == Some(id) && r.health > 0)
                        },
                        action,
                        self.tick,
                    ),
                },
                Command::SetCombatEnabled { enabled } => {
                    self.combat_enabled = enabled;
                    EventKind::Combat {
                        event: CombatEvent::Enabled { enabled },
                    }
                }
                Command::SetGuard {
                    resident_id,
                    enabled,
                } => {
                    if let Some((_, resident)) = self
                        .world
                        .query_mut::<&mut Resident>()
                        .into_iter()
                        .find(|(_, r)| r.id == resident_id && r.tribe_id.is_some() && r.health > 0)
                    {
                        resident.combat_duty = if enabled {
                            CombatDuty::Guard
                        } else {
                            CombatDuty::Civilian
                        };
                        EventKind::Combat {
                            event: CombatEvent::GuardAssigned {
                                resident_id,
                                enabled,
                            },
                        }
                    } else {
                        EventKind::Rejected {
                            reason: Rejection::GuardUnavailable,
                        }
                    }
                }
                Command::ModelProposal { serial, action } => {
                    if serial == 0 {
                        EventKind::ModelResolved {
                            serial,
                            applied: false,
                        }
                    } else if let ModelAction::Social {
                        resident_id,
                        choice,
                    } = action
                    {
                        let applied = self.social_decision(resident_id, choice, true);
                        EventKind::ModelResolved { serial, applied }
                    } else if let ModelAction::FoodDispute {
                        tribe_id,
                        expected_target,
                    } = action
                    {
                        let mut kinds = Vec::new();
                        let applied = legacy_diplomatic_targets.get(&serial).is_some_and(|b| {
                            b.action == action
                                && b.target == expected_target
                                && b.relation == self.relation_record(tribe_id, expected_target)
                        }) && self
                            .food_dispute_quote(tribe_id)
                            .is_some_and(|q| q.eligible && q.target == Some(expected_target))
                            && self.civic_decision_scoped(
                                tribe_id,
                                CivilizationChoice::FoodDispute,
                                true,
                                Some(expected_target),
                                &mut kinds,
                            );
                        events.extend(kinds.into_iter().map(|kind| Event {
                            tick: self.tick,
                            kind,
                        }));
                        EventKind::ModelResolved { serial, applied }
                    } else if let ModelAction::Civilization { tribe_id, choice } = action {
                        let mut kinds = Vec::new();
                        let applied = if civilization::relation_choice(choice) {
                            legacy_diplomatic_targets.get(&serial).is_some_and(|b| {
                                b.action == action
                                    && b.relation == self.relation_record(tribe_id, b.target)
                                    && self.civic_expected_target(tribe_id, choice)
                                        == Some(b.target)
                                    && self.civic_decision_scoped(
                                        tribe_id,
                                        choice,
                                        true,
                                        Some(b.target),
                                        &mut kinds,
                                    )
                            })
                        } else {
                            choice != CivilizationChoice::FoodDispute
                                && self.civic_decision(tribe_id, choice, true, &mut kinds)
                        };
                        events.extend(kinds.into_iter().map(|kind| Event {
                            tick: self.tick,
                            kind,
                        }));
                        EventKind::ModelResolved { serial, applied }
                    } else if let ModelAction::Granary { tribe_id, choice } = action {
                        let round = self.tick.div_ceil(COUNCIL_PERIOD);
                        let alive = self.granary_available_at(tribe_id, self.tick);
                        let applied = if let Some(v) = self.valley.as_mut().filter(|_| alive) {
                            v.mandates[(tribe_id - 1) as usize] = Some(Mandate { round, choice });
                            true
                        } else {
                            false
                        };
                        EventKind::ModelResolved { serial, applied }
                    } else if let ModelAction::Crisis {
                        tribe_id,
                        round,
                        choice,
                    } = action
                    {
                        let eligible = self.crisis_available_at(tribe_id, round, self.tick);
                        let applied = if let Some(v) = self
                            .valley
                            .as_mut()
                            .filter(|v| eligible && v.crisis_mandate.is_none())
                        {
                            v.crisis_mandate = Some(CrisisMandate { round, choice });
                            true
                        } else {
                            false
                        };
                        EventKind::ModelResolved { serial, applied }
                    } else if let ModelAction::Rest { resident_id } = action {
                        if self.world.query::<&Resident>().iter().any(|(_, resident)| {
                            resident.id == resident_id
                                && behavior::can_request_rest(resident, self.tick)
                        }) {
                            if let std::collections::btree_map::Entry::Vacant(entry) =
                                rest_requests.entry(resident_id)
                            {
                                entry.insert(serial);
                                continue;
                            }
                        }
                        EventKind::ModelResolved {
                            serial,
                            applied: false,
                        }
                    } else if let Some(action) = action.tribe_action() {
                        let residents = self.residents();
                        let event =
                            economy::apply(&mut self.map, &mut self.tribes, &residents, action);
                        let applied = !matches!(event, EconomyEvent::Rejected { .. });
                        events.push(Event {
                            tick: self.tick,
                            kind: EventKind::Economy { event },
                        });
                        EventKind::ModelResolved { serial, applied }
                    } else {
                        EventKind::ModelResolved {
                            serial,
                            applied: false,
                        }
                    }
                }
                Command::Spawn { species } => self.spawn(species, None),
                Command::SpawnAt { species, x, y } => self.spawn(species, Some((x, y))),
                Command::FoundTribe {
                    species,
                    count,
                    x,
                    y,
                } => match self.found_tribe(species, count, x, y) {
                    Ok(id) => EventKind::TribeFounded { id, count },
                    Err(reason) => EventKind::Rejected { reason },
                },
                Command::TribeAction { action } => {
                    let residents = self.residents();
                    EventKind::Economy {
                        event: economy::apply(&mut self.map, &mut self.tribes, &residents, action),
                    }
                }
                Command::Paint { x, y, terrain } => {
                    match self.edit(MapEdit {
                        area: EditArea::Brush { x, y, radius: 0 },
                        operation: EditOperation::SetTerrain(terrain),
                    }) {
                        Ok(_) => EventKind::Painted { x, y, terrain },
                        Err(EditError::TooManyOverrides) => EventKind::Rejected {
                            reason: Rejection::MapOverrideLimit,
                        },
                        Err(EditError::ProtectedHome) => EventKind::Rejected {
                            reason: Rejection::ProtectedHome,
                        },
                        Err(EditError::ProtectedFootprint) => EventKind::Rejected {
                            reason: Rejection::ProtectedFootprint,
                        },
                        Err(_) => EventKind::Rejected {
                            reason: Rejection::OutsideMap,
                        },
                    }
                }
            };
            events.push(Event {
                tick: self.tick,
                kind,
            });
        }
        self.map.advance_wildlife(self.tick);
        self.life_step(
            first_new_id,
            &rest_requests,
            &mut events,
            external,
            external_civilization,
        );
        if let Some(development) = self.economic_development.as_mut() {
            development.observe_production(&events);
        }
        events
    }

    fn life_step(
        &mut self,
        first_new_id: u64,
        rest_requests: &std::collections::BTreeMap<u64, u64>,
        events: &mut Vec<Event>,
        external: [bool; 2],
        external_civilization: &[u64],
    ) {
        let mut residents: Vec<_> = self
            .world
            .query::<&Resident>()
            .iter()
            .filter(|(_, resident)| resident.id < first_new_id)
            .map(|(handle, resident)| (handle, resident.clone()))
            .collect();
        residents.sort_unstable_by_key(|(_, resident)| resident.id);
        let mut handles = Vec::with_capacity(residents.len());
        let mut survivors = Vec::with_capacity(residents.len());
        let mut kinds = Vec::new();
        for (handle, mut resident) in residents {
            if let Some(cause) = resident.age_tick() {
                self.world.despawn(handle).expect("live ECS handle");
                kinds.push(EventKind::Died {
                    id: resident.id,
                    cause,
                });
            } else {
                handles.push(handle);
                survivors.push(resident);
            }
        }
        let active_carriers = self
            .economic_development
            .as_ref()
            .map(|d| d.commerce.active_carriers())
            .unwrap_or_default();
        let before = kinds.len();
        behavior::run(
            &mut self.map,
            &mut survivors,
            self.tick,
            rest_requests,
            &active_carriers,
            &mut kinds,
        );
        let completed: std::collections::BTreeSet<_> = kinds[before..]
            .iter()
            .filter_map(|kind| match kind {
                EventKind::Rested { id } if rest_requests.contains_key(id) => Some(*id),
                _ => None,
            })
            .collect();
        kinds.extend(
            rest_requests
                .iter()
                .map(|(id, serial)| EventKind::ModelResolved {
                    serial: *serial,
                    applied: completed.contains(id),
                }),
        );
        economy::run(
            &mut self.map,
            &mut survivors,
            &mut self.tribes,
            self.tick,
            &mut kinds,
            self.civilization.is_none(),
        );
        if let Some(development) = self.economic_development.as_mut() {
            economy::trade_specialization(
                &mut self.map,
                &mut self.tribes,
                &mut survivors,
                &active_carriers,
                self.tick,
                &mut kinds,
            );
            development.advance(
                &mut self.map,
                &mut self.tribes,
                &mut survivors,
                self.seed,
                self.tick,
                &mut kinds,
            );
            let reserved_sites: std::collections::BTreeSet<_> = development
                .towns
                .values()
                .flat_map(|t| {
                    t.farm
                        .as_ref()
                        .map(|f| f.position)
                        .into_iter()
                        .chain(t.pasture)
                })
                .collect();
            development.commerce.advance(
                (&self.map, &reserved_sites),
                &mut self.tribes,
                &mut survivors,
                &self.relations,
                self.tick,
                &mut kinds,
            );
        }
        self.map.remove_invalid_wildlife();
        if let Some(v) = self.valley.as_mut() {
            if self.tick.is_multiple_of(COUNCIL_PERIOD) {
                let mut living = [0; 2];
                let mut hungry = [0; 2];
                for r in &survivors {
                    if let Some(id @ (1 | 2)) = r.tribe_id {
                        let i = (id - 1) as usize;
                        living[i] += 1;
                        if r.hunger >= 70 && r.food == 0 {
                            hungry[i] += 1;
                        }
                    }
                }
                v.council(self.tick, &mut self.tribes, living);
                let round = self.tick / COUNCIL_PERIOD;
                v.settle_crisis(
                    round,
                    self.seed,
                    &mut self.tribes,
                    living,
                    hungry,
                    external[(round % 2) as usize],
                );
            }
        }
        if self.civilization.is_none() {
            if let Some(action) =
                self.relations
                    .local_candidate(&self.tribes, &survivors, self.tick)
            {
                if let Some(event) = self.begin_diplomatic_intent(
                    action,
                    DiplomaticOrigin::LocalRules,
                    DiplomaticIntentTrigger::NationPolicy,
                ) {
                    kinds.push(event);
                }
            }
        }
        if self.combat_enabled {
            combat::run(
                &self.map,
                &self.relations,
                &mut survivors,
                self.tick,
                &mut kinds,
            );
        } else {
            combat::clear_status(&mut survivors);
        }
        if let Some(c) = self.civilization.as_mut() {
            c.record_battles(self.tick, &survivors, &kinds);
            for result in c.update_disputes(food_dispute::DisputeFrame {
                tick: self.tick,
                tribes: &mut self.tribes,
                relations: &self.relations,
                residents: &survivors,
                events: &kinds,
                enabled: self.combat_enabled,
            }) {
                c.record_dispute_result(result);
            }
        }
        let (handles, mut survivors): (Vec<_>, Vec<_>) = handles
            .into_iter()
            .zip(survivors)
            .filter(|(handle, r)| {
                if r.health == 0 {
                    self.world.despawn(*handle).expect("live ECS handle");
                    kinds.push(EventKind::Died {
                        id: r.id,
                        cause: DeathCause::Combat,
                    });
                    false
                } else {
                    true
                }
            })
            .unzip();
        let available = POPULATION_LIMIT - self.population();
        let born = life::reproduce(
            &mut survivors,
            available,
            || Self::allocate_id(&mut self.next_resident_id),
            |x, y| self.map.passable(x, y),
            |a, b| self.civilization.as_ref().is_none_or(|c| c.paired(a, b)),
            &mut kinds,
        );
        for (handle, resident) in handles.into_iter().zip(survivors) {
            *self
                .world
                .get::<&mut Resident>(handle)
                .expect("live ECS handle") = resident;
        }
        for resident in born {
            self.world.spawn((resident,));
        }
        self.civilization_step(&mut kinds, external_civilization);
        self.advance_native_diplomacy(&mut kinds);
        events.extend(kinds.into_iter().map(|kind| Event {
            tick: self.tick,
            kind,
        }));
    }

    /// Bounded live read of two exact residents in one ECS pass. Only the
    /// requested records are cloned, without sorting or copying the world.
    pub fn resident_pair(&self, first: u64, second: u64) -> Option<(Resident, Resident)> {
        if first == second {
            return None;
        }
        let mut a = None;
        let mut b = None;
        for (_, resident) in self.world.query::<&Resident>().iter() {
            if resident.id == first {
                a = Some(resident.clone());
            } else if resident.id == second {
                b = Some(resident.clone());
            }
            if a.is_some() && b.is_some() {
                break;
            }
        }
        a.zip(b)
    }

    pub fn residents(&self) -> Vec<Resident> {
        let mut entities: Vec<_> = self
            .world
            .query::<&Resident>()
            .iter()
            .map(|(_, resident)| resident.clone())
            .collect();
        entities.sort_unstable_by_key(|resident| resident.id);
        entities
    }

    pub fn snapshot(&self) -> Snapshot {
        Snapshot {
            economic_development: self.economic_development.clone(),
            version: SNAPSHOT_VERSION,
            valley: self.valley.clone(),
            civilization: self.civilization.clone(),
            terrain_generation: self.map.terrain_generation(),
            seed: self.seed,
            tick: self.tick,
            rng_state: self.rng_state,
            next_resident_id: self.next_resident_id,
            width: self.map.width,
            height: self.map.height,
            entities: self.residents(),
            tribes: self.tribes(),
            relations: self.relations(),
            combat_enabled: self.combat_enabled,
            ecology: self.map.ecology_snapshot(),
            wildlife: self.map.wildlife.clone(),
            edits: self.map.edits(),
            pending: self.pending.clone(),
        }
    }

    /// Validate the complete snapshot before handing out a replacement world.
    pub fn restore(snapshot: Snapshot) -> Result<Self, String> {
        if !matches!(snapshot.version, 1..=SNAPSHOT_VERSION) {
            return Err("unsupported simulation schema".into());
        }
        if !map::Map::valid_dimensions(snapshot.width, snapshot.height)
            || snapshot.edits.len() > MAX_OVERRIDES
        {
            return Err("map dimensions or override count outside limits".into());
        }
        if snapshot.entities.len() > POPULATION_LIMIT || snapshot.pending.len() > QUEUE_LIMIT {
            return Err("snapshot exceeds population or queue limit".into());
        }
        if snapshot.tick == u64::MAX && !snapshot.pending.is_empty() {
            return Err("terminal world contains unexecutable commands".into());
        }
        if (snapshot.version < 7
            && snapshot.terrain_generation != TerrainGeneration::LegacyPatchesV1)
            || (snapshot.version < 16
                && snapshot.terrain_generation == TerrainGeneration::NaturalReliefV3)
        {
            return Err("unsupported terrain generation for legacy snapshot".into());
        }
        let mut map = map::Map::with_generation(
            snapshot.seed,
            snapshot.width,
            snapshot.height,
            snapshot.terrain_generation,
        );
        let mut last = None;
        for edit in snapshot.edits {
            let key = (edit.x, edit.y);
            if last.is_some_and(|previous| previous >= key) {
                return Err("noncanonical terrain override ordering".into());
            }
            map.restore_override(edit, snapshot.version.min(2))?;
            last = Some(key);
        }
        let tribes = snapshot.tribes;
        if snapshot.version < 13
            && (snapshot
                .civilization
                .as_ref()
                .is_some_and(|c| !c.legacy_battle_compatible())
                || snapshot.pending.iter().any(|c| {
                    matches!(
                        c,
                        Command::ModelProposal {
                            action: ModelAction::Social {
                                choice: SocialChoice::Guard | SocialChoice::Flee,
                                ..
                            } | ModelAction::Civilization {
                                choice: CivilizationChoice::DeclareWar
                                    | CivilizationChoice::Defend
                                    | CivilizationChoice::Withdraw,
                                ..
                            },
                            ..
                        }
                    )
                }))
        {
            return Err("invalid battle state or schema".into());
        }
        if snapshot.civilization.as_ref().is_some_and(|c| {
            snapshot.version < 12
                || snapshot.valley.is_some()
                || !c.valid(
                    snapshot.tick,
                    snapshot.next_resident_id,
                    &snapshot.entities,
                    &tribes,
                )
        }) || snapshot.version < 12
            && snapshot.pending.iter().any(|c| {
                matches!(
                    c,
                    Command::ModelProposal {
                        action: ModelAction::Social { .. } | ModelAction::Civilization { .. },
                        ..
                    }
                )
            })
        {
            return Err("invalid civilization state or schema".into());
        }
        if snapshot.version < 18
            && (snapshot
                .civilization
                .as_ref()
                .is_some_and(Civilization::has_dispute_state)
                || snapshot.pending.iter().any(|c| {
                    matches!(
                        c,
                        Command::ModelProposal {
                            action: ModelAction::Civilization {
                                choice: CivilizationChoice::FoodDispute,
                                ..
                            } | ModelAction::FoodDispute { .. },
                            ..
                        }
                    )
                }))
        {
            return Err("legacy snapshot contains food disputes".into());
        }
        if snapshot.version < 17
            && (snapshot
                .valley
                .as_ref()
                .is_some_and(Valley::has_crisis_state)
                || snapshot.pending.iter().any(|c| {
                    matches!(
                        c,
                        Command::ModelProposal {
                            action: ModelAction::Crisis { .. },
                            ..
                        }
                    )
                }))
        {
            return Err("legacy snapshot contains crisis state".into());
        }
        if snapshot
            .valley
            .as_ref()
            .is_some_and(|v| snapshot.version < 11 || !v.valid(snapshot.tick, &tribes))
            || (snapshot.version < 11
                && snapshot.pending.iter().any(|c| {
                    matches!(
                        c,
                        Command::ModelProposal {
                            action: ModelAction::Granary { .. },
                            ..
                        }
                    )
                }))
        {
            return Err("invalid valley state or schema".into());
        }
        if snapshot.version < 4
            && (!tribes.is_empty()
                || snapshot.pending.iter().any(|command| {
                    matches!(
                        command,
                        Command::FoundTribe { .. } | Command::TribeAction { .. }
                    )
                }))
        {
            return Err("legacy snapshot contains tribe data".into());
        }
        if snapshot.version < 5
            && snapshot
                .pending
                .iter()
                .any(|command| matches!(command, Command::ModelProposal { .. }))
        {
            return Err("legacy snapshot contains P05 action".into());
        }
        if snapshot.version < 6
            && (snapshot.combat_enabled
                || !snapshot.relations.is_empty()
                || snapshot.pending.iter().any(|command| {
                    matches!(
                        command,
                        Command::Diplomacy { .. }
                            | Command::SetCombatEnabled { .. }
                            | Command::SetGuard { .. }
                    )
                }))
        {
            return Err("legacy snapshot contains P06 action or state".into());
        }
        if snapshot.version < 8
            && (tribes.iter().any(|tribe| !tribe.economy.placed.is_empty())
                || snapshot.pending.iter().any(|command| {
                    matches!(
                        command,
                        Command::TribeAction {
                            action: TribeAction::BuildAt { .. }
                        }
                    )
                }))
        {
            return Err("legacy snapshot contains explicit building footprints".into());
        }
        if snapshot.version < 9 && !snapshot.ecology.is_disabled() {
            return Err("legacy snapshot contains ecology state".into());
        }
        if snapshot.version < 10
            && (tribes.iter().any(|tribe| {
                tribe
                    .economy
                    .placed
                    .iter()
                    .any(|placement| placement.building == Building::Residence)
            }) || snapshot.pending.iter().any(|command| {
                matches!(
                    command,
                    Command::TribeAction {
                        action: TribeAction::Build {
                            building: Building::Residence,
                            ..
                        } | TribeAction::BuildAt {
                            building: Building::Residence,
                            ..
                        }
                    } | Command::ModelProposal {
                        action: ModelAction::Build {
                            building: Building::Residence,
                            ..
                        },
                        ..
                    }
                )
            }))
        {
            return Err("legacy snapshot contains residential expansion state or commands".into());
        }
        if snapshot.ecology.is_disabled()
            && tribes
                .iter()
                .any(|tribe| tribe.economy.has_autonomy_state())
        {
            return Err("disabled ecology contains autonomous settlement state".into());
        }
        tribe::validate_all(&tribes, &map, snapshot.version)?;
        if snapshot.version < 21 && snapshot.ecology.has_richer_fields() {
            return Err("legacy snapshot contains richer ecology".into());
        }
        if snapshot.version < 19 && snapshot.ecology.random.is_some() {
            return Err("legacy snapshot contains random ecology".into());
        }
        if snapshot.version >= 19
            && snapshot.ecology.enabled_since.is_some() != snapshot.ecology.random.is_some()
        {
            return Err("random ecology marker does not match activation".into());
        }
        map.restore_ecology(snapshot.ecology, snapshot.tick)?;
        if snapshot.version < 19 {
            map.migrate_random_ecology();
        }
        for tribe in &tribes {
            map.occupy_ecology_at(tribe.x, tribe.y);
            for &placement in &tribe.economy.placed {
                map.occupy_ecology_footprint(placement);
            }
        }
        if snapshot.version < 20 {
            if snapshot.wildlife.is_some() {
                return Err("legacy snapshot contains wildlife".into());
            }
            map.enable_wildlife();
        } else {
            if snapshot.wildlife.is_some() != map.ecology_enabled() {
                return Err("wildlife state does not match ecology".into());
            }
            if snapshot
                .wildlife
                .as_ref()
                .is_some_and(|w| !w.validate(&map, snapshot.tick, snapshot.next_resident_id))
            {
                return Err("invalid wildlife state".into());
            }
            map.wildlife = snapshot.wildlife;
        }
        let relations = Relations::restore(snapshot.relations, &tribes, snapshot.tick)?;
        let mut world = World::new();
        let mut max_id = 0;
        for resident in snapshot.entities {
            if snapshot.version < 14 && !resident.food_knowledge.is_empty() {
                return Err("legacy snapshot contains food knowledge".into());
            }
            if !resident
                .food_knowledge
                .valid(map.width, map.height, snapshot.tick)
            {
                return Err("invalid resident food knowledge".into());
            }
            if resident.id <= max_id
                || resident.id > MAX_RESIDENT_ID
                || (snapshot.version < 3 && resident.id != max_id + 1)
                || !map.contains(resident.x, resident.y)
                || !resident.valid_life(map.width, map.height)
            {
                return Err("invalid resident id/order/position/physiology".into());
            }
            if let Some(tribe_id) = resident.tribe_id {
                if snapshot.version < 4
                    || tribe_id == 0
                    || !usize::try_from(tribe_id - 1)
                        .ok()
                        .and_then(|i| tribes.get(i))
                        .is_some_and(|tribe| {
                            tribe.id == tribe_id && tribe.species == resident.species
                        })
                {
                    return Err("invalid resident tribe membership".into());
                }
            }
            if (resident.combat_duty == CombatDuty::Guard && resident.tribe_id.is_none())
                || (snapshot.version < 6
                    && (resident.combat_duty != CombatDuty::Civilian
                        || matches!(
                            resident.activity,
                            Activity::Fighting | Activity::Withdrawing
                        )))
            {
                return Err("invalid guard duty or activity".into());
            }
            max_id = resident.id;
            world.spawn((resident,));
        }
        let next_resident_id = snapshot.next_resident_id;
        if next_resident_id <= max_id
            || next_resident_id > MAX_RESIDENT_ID + 1
            || (snapshot.version < 3 && next_resident_id != max_id + 1)
        {
            return Err("invalid resident allocator state".into());
        }
        if snapshot.version < 22 && snapshot.economic_development.is_some()
            || snapshot.version < 23
                && snapshot
                    .economic_development
                    .as_ref()
                    .is_some_and(|d| d.has_infrastructure())
            || snapshot.version < 24
                && snapshot
                    .economic_development
                    .as_ref()
                    .is_some_and(|d| d.has_building_lifecycle())
            || snapshot
                .economic_development
                .as_ref()
                .is_some_and(|d| !d.valid(&map, &tribes, snapshot.tick, next_resident_id))
        {
            return Err("invalid economic development state".into());
        }
        Ok(Self {
            economic_development: snapshot.economic_development,
            fresh_world: false,
            world,
            tribes,
            relations,
            combat_enabled: snapshot.combat_enabled,
            valley: snapshot.valley,
            civilization: snapshot.civilization,
            map,
            seed: snapshot.seed,
            tick: snapshot.tick,
            rng_state: snapshot.rng_state,
            next_resident_id,
            pending: snapshot.pending,
            diplomatic_ledger: Default::default(),
            legacy_diplomatic_targets: Default::default(),
        })
    }
}
