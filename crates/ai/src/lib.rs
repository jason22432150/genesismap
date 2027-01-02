//! Budgeted decisions, with explicit host-authorized local exemption. This crate performs no provider/network I/O.
//! The host dispatches each Request once and acknowledges its worker after it
//! stops I/O, even after a logical timeout, reassignment, or world reset.
//! Completion returns only typed actions.
pub mod dialogue_wire;
pub mod learning;
mod proposal;

use genesis_core::{Activity, Command, Economy, Event, EventKind, Simulation, Species};
pub use proposal::{Proposal, MAX_RESPONSE_BYTES};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet, VecDeque};

pub const MAX_AGENTS: usize = 32;
pub const MAX_IN_FLIGHT: usize = 4;
pub const MAX_GLOBAL_ATTEMPTS: u32 = 100;
pub const MAX_PROFILE_ATTEMPTS: u32 = 40;
pub const MAX_AGENT_ATTEMPTS: u32 = 100;
pub const MIN_PERIOD_TICKS: u64 = 10;
pub const MAX_PERIOD_TICKS: u64 = 3600;
pub const MAX_PROFILE_LEN: usize = 32;
pub const LOCAL_PROFILE: &str = "local";
/// Local scheduling and request-size policy, not model-server configuration.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PerformancePreset {
    Low,
    Balanced,
    #[default]
    High,
}
impl PerformancePreset {
    pub const fn from_index(index: i64) -> Option<Self> {
        match index {
            0 => Some(Self::Low),
            1 => Some(Self::Balanced),
            2 => Some(Self::High),
            _ => None,
        }
    }
    pub const fn index(self) -> i64 {
        match self {
            Self::Low => 0,
            Self::Balanced => 1,
            Self::High => 2,
        }
    }
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Low => "low",
            Self::Balanced => "balanced",
            Self::High => "high",
        }
    }
    pub const fn max_in_flight(self) -> usize {
        match self {
            Self::Low => 1,
            Self::Balanced => 2,
            Self::High => MAX_IN_FLIGHT,
        }
    }
    pub const fn timer_budget_ms(self) -> u64 {
        match self {
            Self::Low => 8,
            Self::Balanced => 16,
            Self::High => 32,
        }
    }
    pub const fn default_period_ticks(self) -> u64 {
        match self {
            Self::Low => 120,
            Self::Balanced => 60,
            Self::High => 30,
        }
    }
    pub const fn output_tokens(self) -> u32 {
        match self {
            Self::Low => 96,
            Self::Balanced | Self::High => 128,
        }
    }
    pub const fn context_hint(self) -> [u32; 2] {
        match self {
            Self::Low => [2048, 4096],
            Self::Balanced => [4096, 8192],
            Self::High => [8192, 16384],
        }
    }
}
/// Per-decision inference policy, separate from worker capacity.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ThinkingStrength {
    Fast,
    #[default]
    Balanced,
    Deep,
}
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ThinkingMode {
    #[default]
    Auto,
    Fast,
    Balanced,
    Deep,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ThinkingPreset {
    pub max_tokens: u16,
    pub timeout_ms: u64,
    pub temperature_milli: u16,
    pub history_limit: u8,
    pub reasoning_budget_tokens: u16,
    /// Desired thinking, not an assertion that a provider supports it.
    pub thinking: bool,
}
impl ThinkingStrength {
    pub const fn preset(self) -> ThinkingPreset {
        let (max_tokens, timeout_ms, temperature_milli, history_limit, thinking) = match self {
            Self::Fast => (128, 12_000, 0, 2, false),
            Self::Balanced => (256, 20_000, 0, 4, false),
            Self::Deep => (512, 45_000, 100, 8, true),
        };
        ThinkingPreset {
            max_tokens,
            timeout_ms,
            temperature_milli,
            history_limit,
            reasoning_budget_tokens: if thinking { 256 } else { 0 },
            thinking,
        }
    }
}
impl ThinkingMode {
    fn select(self, actor: AgentId, major: bool, meeting: bool) -> ThinkingStrength {
        match self {
            Self::Fast => ThinkingStrength::Fast,
            Self::Balanced => ThinkingStrength::Balanced,
            Self::Deep => ThinkingStrength::Deep,
            Self::Auto if meeting || major => ThinkingStrength::Deep,
            Self::Auto if matches!(actor, AgentId::Resident(_)) => ThinkingStrength::Fast,
            Self::Auto => ThinkingStrength::Balanced,
        }
    }
}
impl ThinkingPreset {
    pub fn validate(self) -> bool {
        (64..=512).contains(&self.max_tokens)
            && (5_000..=45_000).contains(&self.timeout_ms)
            && self.temperature_milli <= 700
            && self.history_limit <= 8
            && self.reasoning_budget_tokens <= self.max_tokens.saturating_sub(128)
            && (!self.thinking || self.max_tokens >= 128)
    }
}
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
struct SelectedThinking {
    strength: ThinkingStrength,
    preset: ThinkingPreset,
}
/// Wall-clock limits are explicit policies, never values supplied by a model.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum DecisionTiming {
    #[default]
    Standard,
    LlamaCpp,
}
impl DecisionTiming {
    pub const fn attempt_ms(self) -> u64 {
        match self {
            Self::Standard => 5_000,
            Self::LlamaCpp => 12_000,
        }
    }

    const fn decision_ms(self) -> u64 {
        match self {
            Self::Standard => 15_000,
            Self::LlamaCpp => 27_000,
        }
    }
}

const MAX_OBSERVATION_TICKS: u64 = 100;
const STRATEGY_ATTEMPT_MS: u64 = 30_000;
const STRATEGY_TOTAL_MS: u64 = 60_000;
const DIRECTED_CHOICES: [genesis_core::CivilizationChoice; 5] = [
    genesis_core::CivilizationChoice::Trade,
    genesis_core::CivilizationChoice::Pact,
    genesis_core::CivilizationChoice::Betray,
    genesis_core::CivilizationChoice::Peace,
    genesis_core::CivilizationChoice::DeclareWar,
];
const MAX_IMMEDIATE_EVENTS: usize = 64;

const DIRECTED_SOCIAL_CHOICES: [genesis_core::SocialChoice; 4] = [
    genesis_core::SocialChoice::Care,
    genesis_core::SocialChoice::Befriend,
    genesis_core::SocialChoice::Court,
    genesis_core::SocialChoice::Betray,
];
fn directed_social_choice(proposal: Proposal) -> Option<(genesis_core::SocialChoice, usize)> {
    let Proposal::Social { choice } = proposal else {
        return None;
    };
    DIRECTED_SOCIAL_CHOICES
        .iter()
        .position(|c| *c == choice)
        .map(|index| (choice, index))
}
fn skip_provider_for_mask(mask: &[Proposal], meeting_expected: bool) -> bool {
    !meeting_expected && mask == [Proposal::Wait]
}

fn directed_choice(proposal: Proposal) -> Option<(genesis_core::CivilizationChoice, usize)> {
    let Proposal::Civilization { choice } = proposal else {
        return None;
    };
    DIRECTED_CHOICES
        .iter()
        .position(|candidate| *candidate == choice)
        .map(|index| (choice, index))
}

#[derive(Clone, Eq, PartialEq)]
struct StrategyFacts {
    nation: Option<genesis_core::Nation>,
    civilization: Option<(genesis_core::BattleStance, genesis_core::Faith, Option<u64>)>,
    combat_enabled: bool,
    relations: Vec<(u64, genesis_core::RelationStatus)>,
}

impl StrategyFacts {
    fn capture(world: &Simulation, actor: AgentId) -> Option<Self> {
        let AgentId::Tribe(id) = actor else {
            return None;
        };
        let tribe = world.tribes().into_iter().find(|t| t.id == id)?;
        let civilization = world
            .civilization()
            .and_then(|c| c.cultures.get(&id))
            .map(|culture| (culture.stance, culture.faith, culture.leader));
        let mut relations = world
            .relations()
            .into_iter()
            .filter_map(|r| {
                if r.a == id {
                    Some((r.b, r.status))
                } else if r.b == id {
                    Some((r.a, r.status))
                } else {
                    None
                }
            })
            .collect::<Vec<_>>();
        relations.sort_by_key(|r| r.0);
        Some(Self {
            nation: tribe.economy.nation,
            civilization,
            combat_enabled: world.combat_enabled(),
            relations,
        })
    }

    fn revalidates(&self, current: &Self, proposal: Proposal) -> bool {
        match proposal {
            Proposal::SetPolicy { policy } => {
                self.nation.is_some_and(|n| n.policy != policy) && self.nation == current.nation
            }
            Proposal::Civilization {
                choice:
                    genesis_core::CivilizationChoice::Defend
                    | genesis_core::CivilizationChoice::Withdraw,
            } => {
                self.combat_enabled
                    && current.combat_enabled
                    && self.civilization.is_some()
                    && self.civilization == current.civilization
                    && self.relations == current.relations
            }
            _ => false,
        }
    }
}

const MAX_ATTEMPTS_PER_DECISION: u8 = 2;
const REPORT_CAP: usize = 64;
const RETRY_DELAY_MS: u64 = 250;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Ord, PartialOrd, Serialize)]
#[serde(tag = "kind", content = "id", rename_all = "snake_case")]
pub enum AgentId {
    Tribe(u64),
    Resident(u64),
}
impl AgentId {
    pub fn subject(self) -> u64 {
        match self {
            Self::Tribe(id) | Self::Resident(id) => id,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Fallback {
    #[default]
    LocalRules,
    PauseAgent,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct AgentConfig {
    pub id: AgentId,
    pub profile: String,
    pub period_ticks: u64,
    pub budget: u32,
    pub fallback: Fallback,
}
impl AgentConfig {
    pub fn local(id: AgentId) -> Self {
        Self {
            id,
            profile: LOCAL_PROFILE.into(),
            period_ticks: 60,
            budget: 10,
            fallback: Fallback::LocalRules,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum ScheduleError {
    InvalidConfig,
    UnknownAgent,
    QueueFull,
    Paused,
    UnknownTicket,
    Stale,
    Timeout,
    Budget,
    InvalidProposal,
    ActionUnavailable,
    #[serde(rename = "no_available_actions")]
    NoAvailableAction,
    Unauthorized,
    WorldQueueFull,
    ProviderFailure,
    Exhausted,
}
impl std::fmt::Display for ScheduleError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{self:?}")
    }
}
impl std::error::Error for ScheduleError {}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct Ticket {
    pub serial: u64,
    pub revision: u64,
    pub agent: AgentId,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
#[serde(tag = "scope", rename_all = "snake_case")]
pub enum Observation {
    Tribe {
        id: u64,
        species: Species,
        x: u32,
        y: u32,
        living_members: usize,
        economy: Economy,
        #[serde(skip_serializing_if = "Option::is_none")]
        industry: Option<Box<serde_json::Value>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        wildlife: Option<WildlifeSummary>,
        #[serde(skip_serializing_if = "Option::is_none")]
        food_dispute: Option<Box<genesis_core::FoodDisputeQuote>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        valley: Option<Box<ValleyNews>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        civilization: Option<Box<serde_json::Value>>,
    },
    Resident {
        id: u64,
        species: Species,
        tribe_id: Option<u64>,
        x: u32,
        y: u32,
        hunger: u16,
        energy: u16,
        health: u16,
        activity: Activity,
        #[serde(skip_serializing_if = "Option::is_none")]
        wildlife: Option<WildlifeSummary>,
        #[serde(skip_serializing_if = "Option::is_none")]
        civilization: Option<Box<serde_json::Value>>,
    },
}
/// Aggregate local sensing; never include animal coordinates, identities,
/// health or remote population totals in a model request.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct WildlifeSummary {
    nearby_land: usize,
    nearby_fish: usize,
}
impl WildlifeSummary {
    fn nearby(world: &Simulation, x: u32, y: u32) -> Option<Self> {
        let animals = &world.wildlife()?.animals;
        let mut summary = Self {
            nearby_land: 0,
            nearby_fish: 0,
        };
        for a in animals
            .iter()
            .filter(|a| a.x.abs_diff(x).saturating_add(a.y.abs_diff(y)) <= 9)
        {
            if a.species == genesis_core::AnimalSpecies::Fish {
                summary.nearby_fish += 1;
            } else {
                summary.nearby_land += 1;
            }
        }
        Some(summary)
    }
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
pub struct ValleyNews {
    round: u64,
    next_harvest_tribe: u64,
    neighbour_food: u32,
    neighbour_population: usize,
    net_food_given: i32,
    last_council: Option<genesis_core::Council>,
    forecast: genesis_core::ValleyForecast,
    goal: &'static str,
    ticks_until_settlement: u64,
    foodless_hungry_residents: [usize; 2],
    recent_councils: Vec<genesis_core::Council>,
    recorded_pledge: Option<genesis_core::Mandate>,
    crisis: genesis_core::CrisisQuote,
    recorded_crisis: Option<genesis_core::CrisisMandate>,
    recent_crises: Vec<genesis_core::CrisisRecord>,
}
impl Observation {
    /// Compact only bounded historical lists in the external wire view.
    /// The authoritative observation and all action validation remain intact.
    pub fn wire_json(&self, preset: PerformancePreset) -> Result<String, serde_json::Error> {
        if preset == PerformancePreset::High {
            return serde_json::to_string(self);
        }
        let (history, battles, memories, councils) = if preset == PerformancePreset::Low {
            (4, 3, 3, 2)
        } else {
            (12, 6, 6, 3)
        };
        self.wire_json_with_limits(history, battles, memories, councils)
    }
    pub fn wire_json_with_history(&self, limit: u8) -> Result<String, serde_json::Error> {
        let n = usize::from(limit.min(8));
        self.wire_json_with_limits(n, n, n, n)
    }
    fn wire_json_with_limits(
        &self,
        history: usize,
        battles: usize,
        memories: usize,
        councils: usize,
    ) -> Result<String, serde_json::Error> {
        let mut wire = serde_json::to_value(self)?;
        fn head(value: &mut serde_json::Value, n: usize) {
            if let Some(a) = value.as_array_mut() {
                a.truncate(n);
            }
        }
        fn tail(value: &mut serde_json::Value, n: usize) {
            if let Some(a) = value.as_array_mut() {
                let excess = a.len().saturating_sub(n);
                a.drain(..excess);
            }
        }
        if let Some(civ) = wire.get_mut("civilization") {
            if let Some(v) = civ.get_mut("recent_public_events") {
                head(v, history);
            }
            if let Some(v) = civ
                .get_mut("battle")
                .and_then(|v| v.get_mut("recent_events"))
            {
                head(v, battles);
            }
            if let Some(v) = civ.get_mut("person").and_then(|v| v.get_mut("memories")) {
                tail(v, memories);
            }
        }
        if let Some(valley) = wire.get_mut("valley") {
            for key in ["recent_councils", "recent_crises"] {
                if let Some(v) = valley.get_mut(key) {
                    head(v, councils);
                }
            }
        }
        serde_json::to_string(&wire)
    }

    /// Capacity-aware slow backend and meeting scope use the smallest
    /// existing history caps. All present facts, neighbors and authoritative
    /// typed observation remain intact regardless of configured preset.
    pub fn wire_json_for_backend(
        &self,
        _preset: PerformancePreset,
    ) -> Result<String, serde_json::Error> {
        self.wire_json(PerformancePreset::Low)
    }

    fn dispute_target(&self) -> Option<u64> {
        match self {
            Self::Tribe {
                food_dispute: Some(q),
                ..
            } if q.eligible => q.target,
            _ => None,
        }
    }
    pub fn in_valley(&self) -> bool {
        matches!(
            self,
            Self::Tribe {
                valley: Some(_),
                ..
            }
        )
    }
    pub fn in_valley_crisis(&self) -> bool {
        matches!(self, Self::Tribe { id, valley: Some(v), .. } if *id == v.crisis.actor && v.crisis.eligible)
    }
    pub fn in_civilization(&self) -> bool {
        match self {
            Self::Tribe { civilization, .. } | Self::Resident { civilization, .. } => {
                civilization.is_some()
            }
        }
    }

    fn civilization_identity(&self, current: &Self) -> bool {
        if !self.in_civilization() || !current.in_civilization() {
            return false;
        }
        match (self, current) {
            (
                Self::Tribe {
                    id: a, species: b, ..
                },
                Self::Tribe {
                    id: c, species: d, ..
                },
            ) => (a, b) == (c, d),
            (
                Self::Resident {
                    id: a,
                    species: b,
                    tribe_id: c,
                    ..
                },
                Self::Resident {
                    id: d,
                    species: e,
                    tribe_id: f,
                    ..
                },
            ) => (a, b, c) == (d, e, f),
            _ => false,
        }
    }

    fn current(world: &Simulation, agent: AgentId) -> Option<Self> {
        match agent {
            AgentId::Tribe(id) => {
                let tribe = world.tribes().into_iter().find(|tribe| tribe.id == id)?;
                let residents = world.residents();
                let living_members = residents.iter().filter(|r| r.tribe_id == Some(id)).count();
                if living_members == 0 {
                    return None;
                }
                Some(Self::Tribe {
                    id,
                    species: tribe.species,
                    x: tribe.x,
                    y: tribe.y,
                    living_members,
                    wildlife:WildlifeSummary::nearby(world,tribe.x,tribe.y),
                    industry: world.economic_development().map(|d| {
                        let town=d.towns.get(&id);
                        let market=d.commerce.towns.get(&id);
                        let shipments: Vec<_>=d.commerce.shipments.iter().filter(|s|s.cargo.owner==id || s.cargo.receiver==id).take(4).map(|s|serde_json::json!({
                            "from":s.cargo.owner,"to":s.cargo.receiver,"item":s.cargo.item,"count":s.cargo.count,"returning":s.returning,"route":s.market_route,
                        })).collect();
                        let organizations: Vec<_>=market.into_iter().flat_map(|m|m.organizations.iter()).map(|o|serde_json::json!({
                            "kind":o.kind,"members":o.members.len(),"stock":o.stock,"process":o.process,"transactions":o.transactions,
                        })).collect();
                        let recent: Vec<_>=d.commerce.history.iter().rev().filter(|e|e.from==id||e.to==id).take(4).map(|e|serde_json::json!({"kind":e.kind,"amount":e.amount,"item":e.item,"route":e.route})).collect();
                        Box::new(serde_json::json!({
                            "farm":town.and_then(|t|t.farm.as_ref()),"crop_plan":town.and_then(|t|t.crop_plan),
                            "livestock":town.and_then(|t|t.herd.as_ref()),"famine":town.is_some_and(|t|t.famine),
                            "sick_count":town.map_or(0,|t|t.sick.len()),
                            "production":town.map(|t|&t.production),
                            "market_price":market.map(|m|m.price),"tax_basis_points":market.map(|m|m.tax_basis_points),
                            "market_policy":market.map(|m|m.market_policy),"bank_reserve":market.map(|m|m.bank),
                            "own_treasury":market.and_then(|m|m.treasury.get(&id)).copied(),
                            "active_shipments":shipments,"organizations":organizations,"recent_market_events":recent,
                        }))
                    }),

                    civilization: world.civilization().map(|c| {
                        let neighbours: Vec<_> = world.tribes().into_iter().filter(|t| t.id != id).take(8).map(|t| serde_json::json!({
                            "id": t.id, "relation": world.relation_status(id, t.id), "food": t.economy.stock.food,
                            "wood": t.economy.stock.wood, "stone": t.economy.stock.stone,
                            "culture": c.cultures.get(&t.id),
                        })).collect();
                        let recent: Vec<_> = c.history.iter().rev().take(24).collect();
                        let own_guards = residents.iter().filter(|r| r.health > 0 && r.tribe_id == Some(id) && r.combat_duty == genesis_core::CombatDuty::Guard).count();
                        let hostile_tribes: Vec<_> = world.tribes().into_iter().filter(|t| t.id != id && world.relation_status(id, t.id) == genesis_core::RelationStatus::Hostile).map(|t| t.id).take(16).collect();
                        let battle_events: Vec<_> = c.battles.iter().rev().filter(|e| e.actor_tribe == id || e.target_tribe == id).take(12).collect();
                        Box::new(serde_json::json!({"culture": c.cultures.get(&id), "neighbours": neighbours,
                            "recent_public_events": recent, "battle":{"enabled":world.combat_enabled(), "own_guards":own_guards,
                            "hostile_tribes":hostile_tribes, "recent_events":battle_events}}))
                    }),
                    food_dispute: world.food_dispute_quote(id).map(Box::new),
                    economy: tribe.economy,
                    valley: world
                        .valley()
                        .filter(|_| matches!(id, 1 | 2))
                        .and_then(|v| {
                            let other = world.tribes().into_iter().find(|t| t.id == 3 - id)?;
                            let round = world.tick() / genesis_core::COUNCIL_PERIOD + 1;
                            Some(Box::new(ValleyNews {
                                round,
                                next_harvest_tribe: (round - 1) % 2 + 1,
                                neighbour_food: other.economy.stock.food,
                                neighbour_population: residents
                                    .iter()
                                    .filter(|r| r.tribe_id == Some(other.id))
                                    .count(),
                                net_food_given: if id == 1 {
                                    v.balance
                                } else {
                                    v.balance.saturating_neg()
                                },
                                last_council: v.history.last().copied(),
                                forecast: world.valley_forecast()?,
                                goal: if id == 1 { "cooperative_resilience" } else { "reciprocal_resilience" },
                                ticks_until_settlement: (round.saturating_mul(genesis_core::COUNCIL_PERIOD)).saturating_sub(world.tick()),
                                foodless_hungry_residents: [1, 2].map(|tribe_id| residents.iter().filter(|r| r.tribe_id == Some(tribe_id) && r.health > 0 && r.food == 0 && r.hunger >= 70).count()),
                                recent_councils: v.history.iter().rev().take(4).copied().collect(),
                                recorded_pledge: v.mandates[(id - 1) as usize].filter(|p| p.round == round),
                                crisis: world.valley_crisis()?,
                                recorded_crisis: v.crisis_mandate.filter(|m| m.round == round && id != (round - 1) % 2 + 1),
                                recent_crises: v.crisis_history.iter().rev().take(4).copied().collect(),
                            }))
                        }),
                })
            }
            AgentId::Resident(id) => {
                let r = world.residents().into_iter().find(|r| r.id == id)?;
                Some(Self::Resident {
                    id,
                    species: r.species,
                    tribe_id: r.tribe_id,
                    x: r.x,
                    y: r.y,
                    hunger: r.hunger,
                    energy: r.energy,
                    health: r.health,
                    activity: r.activity,
                    wildlife:WildlifeSummary::nearby(world,r.x,r.y),
                    civilization: world.civilization().map(|c| {
                        let residents = world.residents();
                        let peers: Vec<_> = residents.iter().filter(|other| other.id != id && other.tribe_id == r.tribe_id && other.x.abs_diff(r.x).saturating_add(other.y.abs_diff(r.y)) <= 8).take(8).map(|other| serde_json::json!({
                            "id": other.id, "hunger": other.hunger, "energy": other.energy, "health": other.health,
                            "age_ticks": other.age_ticks, "activity": other.activity,
                        })).collect();
                        let bonds: Vec<_> = c.bonds.iter().filter(|b| b.a == id || b.b == id).take(12).collect();
                        let nearby_hostiles = residents.iter().filter(|other| other.health > 0 && other.x.abs_diff(r.x).saturating_add(other.y.abs_diff(r.y)) <= 8
                            && r.tribe_id.zip(other.tribe_id).is_some_and(|(a,b)| a != b && world.relation_status(a,b) == genesis_core::RelationStatus::Hostile)).count();
                        let battle_events: Vec<_> = c.battles.iter().rev().filter(|e| e.actor == id || e.target == id).take(8).collect();
                        let culture = r.tribe_id.and_then(|id|c.cultures.get(&id));
                        let morale = culture.map(|culture|culture.morale);
                        Box::new(serde_json::json!({"person": c.people.get(&id), "age_ticks": r.age_ticks, "food":r.food,
                            "nearby_people": peers, "relationships": bonds,
                            "battle":{"enabled":world.combat_enabled(),"duty":r.combat_duty,"nearby_hostiles":nearby_hostiles,
                            "recent_events":battle_events,"morale":morale,"stance":culture.map(|c|c.stance)}}))
                    }),
                })
            }
        }
    }

    fn still_current(&self, current: &Self) -> bool {
        match (self, current) {
            (
                Self::Resident {
                    id: a,
                    species: b,
                    tribe_id: c,
                    x: d,
                    y: e,
                    ..
                },
                Self::Resident {
                    id: f,
                    species: g,
                    tribe_id: h,
                    x: i,
                    y: j,
                    ..
                },
            ) => (a, b, c, d, e) == (f, g, h, i, j),
            (
                Self::Tribe {
                    id: a,
                    species: b,
                    x: c,
                    y: d,
                    living_members: e,
                    economy: f,
                    food_dispute: g,
                    valley: h,
                    civilization: i,
                    ..
                },
                Self::Tribe {
                    id: j,
                    species: k,
                    x: l,
                    y: m,
                    living_members: n,
                    economy: o,
                    food_dispute: p,
                    valley: q,
                    civilization: r,
                    ..
                },
            ) => {
                // Wildlife and industry summaries are advisory only. Preserve
                // previous freshness conditions,
                // without invalidating an unrelated decision when it moves.
                (a, b, c, d, e, f, g, h, i) == (j, k, l, m, n, o, p, q, r)
            }
            _ => false,
        }
    }
}

/// Exact current candidates for replay or native inspection; no model call.
pub fn available_proposals_for(world: &Simulation, actor: AgentId) -> Vec<Proposal> {
    Observation::current(world, actor).map_or_else(Vec::new, |observation| {
        Proposal::available(world, actor, &observation, None, None)
    })
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
pub struct Request {
    pub ticket: Ticket,
    pub agent: AgentId,
    pub profile: String,
    /// The dispatcher must match the exact current profile policy.
    pub unlimited: bool,
    pub observation: Observation,
    pub attempt: u8,
    /// Absolute deadline on the scheduler host's monotonically increasing
    /// millisecond clock. The worker must bound I/O by the allowance remaining.
    pub deadline_ms: u64,
    // Trusted host metadata, deliberately excluded from legacy Request
    // serialization. Runtime explicitly publishes this readonly evidence.
    #[serde(skip)]
    directed_targets: Option<[Option<u64>; DIRECTED_CHOICES.len()]>,
    #[serde(skip)]
    social_targets: Option<[Option<u64>; DIRECTED_SOCIAL_CHOICES.len()]>,
    #[serde(skip)]
    available_proposals: Option<Vec<Proposal>>,
    #[serde(skip)]
    thinking: Option<SelectedThinking>,
}

impl Request {
    pub fn available_proposals(&self) -> Option<&[Proposal]> {
        self.available_proposals.as_deref()
    }
    pub fn available_proposals_json(&self) -> Vec<serde_json::Value> {
        self.available_proposals()
            .unwrap_or_default()
            .iter()
            .map(Proposal::wire_json)
            .collect()
    }
    pub fn thinking_strength(&self) -> Option<ThinkingStrength> {
        self.thinking.map(|selected| selected.strength)
    }
    pub fn thinking_preset(&self) -> Option<ThinkingPreset> {
        self.thinking.map(|selected| selected.preset)
    }
    pub fn social_targets_json(&self) -> serde_json::Value {
        let mut map = serde_json::Map::new();
        if let Some(targets) = self.social_targets {
            for (choice, target) in DIRECTED_SOCIAL_CHOICES.into_iter().zip(targets) {
                if let Some(id) = target {
                    let key = match choice {
                        genesis_core::SocialChoice::Care => "care",
                        genesis_core::SocialChoice::Befriend => "befriend",
                        genesis_core::SocialChoice::Court => "court",
                        genesis_core::SocialChoice::Betray => "betray",
                        _ => unreachable!("closed directed social choices"),
                    };
                    map.insert(key.to_owned(), serde_json::json!(id));
                }
            }
        }
        serde_json::Value::Object(map)
    }
    pub fn directed_targets_json(&self) -> serde_json::Value {
        let mut map = serde_json::Map::new();
        if let Some(targets) = self.directed_targets {
            for (choice, target) in DIRECTED_CHOICES.into_iter().zip(targets) {
                let Some(id) = target else {
                    continue;
                };
                let key = match choice {
                    genesis_core::CivilizationChoice::Trade => "trade",
                    genesis_core::CivilizationChoice::Pact => "pact",
                    genesis_core::CivilizationChoice::Betray => "betray",
                    genesis_core::CivilizationChoice::Peace => "peace",
                    genesis_core::CivilizationChoice::DeclareWar => "declare_war",
                    _ => unreachable!("closed directed choice set"),
                };
                map.insert(key.to_owned(), serde_json::json!(id));
            }
        }
        serde_json::Value::Object(map)
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PublicOutcome {
    LocalRules,
    Queued,
    Executed,
    PledgeRecorded,
    CrisisRecorded,
    DisputeRecorded,
    DiplomacyProposed,
    Rejected,
    Wait,
    Fallback,
    Paused,
}
/// An opaque native sequence, encoded as decimal text so JSON consumers that
/// use floating-point numbers cannot round or conflate adjacent IDs.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct PublicSequence(u64);
impl PublicSequence {
    pub fn value(self) -> u64 {
        self.0
    }
}

impl Serialize for PublicSequence {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.collect_str(&self.0)
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct PublicReport {
    pub agent: AgentId,
    pub tick: u64,
    pub outcome: PublicOutcome,
    pub reason: Option<ScheduleError>,
    pub assignment_id: PublicSequence,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub decision_id: Option<PublicSequence>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub action: Option<Proposal>,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct PublicAgent {
    pub id: AgentId,
    pub assignment_id: PublicSequence,
    /// An authorized current external request whose worker has not returned.
    pub thinking: bool,
    pub external: bool,
    pub paused: bool,
    pub pending: bool,
    /// An eligible request not yet charged or dispatched because capacity is full.
    pub waiting_for_capacity: bool,
    pub in_flight: bool,
    /// Its result can no longer act, but its physical worker still owns a slot.
    pub waiting_for_worker: bool,
    pub used_attempts: u64,
    pub limited_attempts: u32,
    pub unlimited: bool,
    pub pause_reason: Option<&'static str>,
    pub attempt_budget: u32,
}

#[derive(Clone)]
struct Decision {
    observation: Observation,
    tick: u64,
    seed: u64,
    started_ms: u64,
    timing: DecisionTiming,
    revision: u64,
    // Populated only at actual dispatch under the capacity-aware policy.
    strategy: Option<StrategyFacts>,
    backend_aware: bool,
    directed_targets: Option<[Option<u64>; DIRECTED_CHOICES.len()]>,
    directed_relations: [Option<genesis_core::Relation>; DIRECTED_CHOICES.len()],
    dispute_relation: Option<genesis_core::Relation>,
    social_targets: Option<[Option<u64>; DIRECTED_SOCIAL_CHOICES.len()]>,
    available_proposals: Option<Vec<Proposal>>,
    thinking: Option<SelectedThinking>,
    meeting_expected: bool,
    major_event: bool,
}
fn directed_relation_stamps(
    world: &Simulation,
    actor: AgentId,
    targets: Option<[Option<u64>; DIRECTED_CHOICES.len()]>,
) -> [Option<genesis_core::Relation>; DIRECTED_CHOICES.len()] {
    match (actor, targets) {
        (AgentId::Tribe(id), Some(targets)) => {
            targets.map(|target| target.and_then(|peer| world.relation_record(id, peer)))
        }
        _ => [None; DIRECTED_CHOICES.len()],
    }
}

fn dispute_relation_stamp(
    world: &Simulation,
    actor: AgentId,
    observation: &Observation,
) -> Option<genesis_core::Relation> {
    match actor {
        AgentId::Tribe(id) => observation
            .dispute_target()
            .and_then(|peer| world.relation_record(id, peer)),
        _ => None,
    }
}

impl Decision {
    fn same_directed_target(
        &self,
        world: &Simulation,
        actor: u64,
        choice: genesis_core::CivilizationChoice,
        index: usize,
        target: u64,
    ) -> bool {
        world.civic_expected_target(actor, choice) == Some(target)
            && world.relation_record(actor, target) == self.directed_relations[index]
    }
    fn attempt_ms(&self) -> u64 {
        if let Some(selected) = self.thinking {
            if self.meeting_expected || self.strategy.is_some() {
                selected.preset.timeout_ms
            } else {
                selected.preset.timeout_ms.min(20_000)
            }
        } else if self.strategy.is_some() {
            STRATEGY_ATTEMPT_MS
        } else {
            self.timing.attempt_ms()
        }
    }
    fn decision_ms(&self) -> u64 {
        if self.thinking.is_some() {
            self.attempt_ms()
                .saturating_mul(2)
                .saturating_add(RETRY_DELAY_MS)
                .min(STRATEGY_TOTAL_MS)
        } else if self.strategy.is_some() {
            STRATEGY_TOTAL_MS
        } else {
            self.timing.decision_ms()
        }
    }
}
struct Live {
    request: Request,
    decision: Decision,
}

struct Flight {
    ticket: Ticket,
    profile: String,
    // Captured when physically dispatched; never recomputed from an alias.
    backend: String,
    meeting: bool,
    timed_out: bool,
    revoked: bool,
}

enum Work {
    Idle,
    Queued,
    Retry {
        decision: Box<Decision>,
        attempt: u8,
        ready_ms: u64,
        last_error: ScheduleError,
    },
    Active(Box<Live>),
}
struct Slot {
    config: AgentConfig,
    assignment_id: PublicSequence,
    timing: DecisionTiming,
    next_tick: u64,
    last_valley_round: Option<u64>,
    next_manual_ms: u64,
    followup: bool,
    queued_automatic: bool,
    followup_automatic: bool,
    major_event: bool,
    last_external_tick: Option<u64>,
    last_external_ms: Option<u64>,
    waiting_for_capacity: bool,
    revision: u64,
    used: u32,
    total_used: u64,
    unlimited: bool,
    pause_reason: Option<&'static str>,
    paused: bool,
    work: Work,
}
struct PendingReceipt {
    profile: String,
    agent: AgentId,
    assignment_id: PublicSequence,
    action: Proposal,
}
impl PendingReceipt {
    fn report(&self, serial: u64, tick: u64, outcome: PublicOutcome) -> PublicReport {
        PublicReport {
            agent: self.agent,
            tick,
            outcome,
            reason: None,
            assignment_id: self.assignment_id,
            decision_id: Some(PublicSequence(serial)),
            action: Some(self.action),
        }
    }
}

/// Snapshot of exactly one alias's logical assignments and dispatched work.
#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct ProfileRemovalSnapshot {
    pub actors: Vec<AgentId>,
    pub assignments: Vec<(AgentId, PublicSequence)>,
    pub queued_actors: Vec<AgentId>,
    pub pending_serials: Vec<u64>,
    pub physical_flights: Vec<Ticket>,
}

#[derive(Default)]
pub struct Scheduler {
    performance: PerformancePreset,
    agents: BTreeMap<AgentId, Slot>,
    used_by_agent: BTreeMap<AgentId, u32>,
    total_by_agent: BTreeMap<AgentId, u64>,
    reports: VecDeque<PublicReport>,
    // Immediate native events are session-only and drained by runtime.
    // One directed settlement emits one event; reserve before mutation.
    immediate_events: Vec<Event>,
    awaiting: BTreeMap<u64, PendingReceipt>,
    // Physical reservations are independent of logical tickets and survive
    // reassignment/reset until acknowledged by the host. At most MAX_IN_FLIGHT.
    flights: BTreeMap<AgentId, Flight>,
    // Each alias identifies a host-validated backend; aliases share the most
    // conservative declared capacity. Profile removal never changes a flight.
    backend_assignments: BTreeMap<String, (String, usize)>,
    backend_latency_ms: BTreeMap<String, u64>,
    // Transient runtime gate for the non-current participants of a meeting.
    meeting_blocked: BTreeSet<AgentId>,
    backend_mode: bool,
    action_filter_enabled: bool,
    thinking_mode: ThinkingMode,
    thinking_presets: [Option<ThinkingPreset>; 3],
    profile_thinking: BTreeMap<String, ThinkingMode>,
    agent_thinking: BTreeMap<AgentId, ThinkingMode>,
    meeting_expected: BTreeSet<AgentId>,
    learning_fixed_actors: BTreeSet<AgentId>,
    priority_next: bool,
    profile_attempts: BTreeMap<String, u32>,
    total_attempts: u32,
    serial: u64,
    assignment_serial: u64,
    last_ms: u64,
    cursor: Option<AgentId>,
}

impl Scheduler {
    pub fn new() -> Self {
        Self::default()
    }
    pub fn set_action_filter_enabled(&mut self, enabled: bool) {
        self.action_filter_enabled = enabled;
    }
    pub fn set_thinking_mode(&mut self, mode: ThinkingMode) {
        self.thinking_mode = mode;
    }
    pub fn set_thinking_preset(
        &mut self,
        strength: ThinkingStrength,
        preset: ThinkingPreset,
    ) -> Result<(), ScheduleError> {
        if !preset.validate() {
            return Err(ScheduleError::InvalidConfig);
        }
        self.thinking_presets[strength as usize] = Some(preset);
        Ok(())
    }
    pub fn set_profile_thinking_mode(&mut self, profile: &str, mode: Option<ThinkingMode>) {
        if let Some(mode) = mode {
            self.profile_thinking.insert(profile.to_owned(), mode);
        } else {
            self.profile_thinking.remove(profile);
        }
    }
    pub fn set_agent_thinking_mode(&mut self, actor: AgentId, mode: Option<ThinkingMode>) {
        if let Some(mode) = mode {
            self.agent_thinking.insert(actor, mode);
        } else {
            self.agent_thinking.remove(&actor);
        }
    }
    pub fn set_meeting_expected(&mut self, actors: &[AgentId]) {
        self.meeting_expected = actors.iter().copied().collect();
    }
    pub fn set_learning_fixed_actors(&mut self, actors: &[AgentId]) {
        self.learning_fixed_actors = actors.iter().copied().collect();
    }
    pub fn charge_manual_probe(
        &mut self,
        profile: &str,
        unlimited: bool,
    ) -> Result<(), ScheduleError> {
        if profile == LOCAL_PROFILE
            || profile.is_empty()
            || profile.len() > MAX_PROFILE_LEN
            || !profile
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-' | b'.'))
        {
            return Err(ScheduleError::InvalidConfig);
        }
        if !unlimited {
            if self.total_attempts >= MAX_GLOBAL_ATTEMPTS
                || self.profile_attempts(profile) >= MAX_PROFILE_ATTEMPTS
            {
                return Err(ScheduleError::Budget);
            }
            self.total_attempts += 1;
            *self.profile_attempts.entry(profile.to_owned()).or_default() += 1;
        }
        Ok(())
    }
    pub fn performance_preset(&self) -> PerformancePreset {
        self.performance
    }
    pub fn set_performance_preset(&mut self, preset: PerformancePreset) {
        if self.performance == preset {
            return;
        }
        self.performance = preset;
        if preset == PerformancePreset::Low {
            for slot in self
                .agents
                .values_mut()
                .filter(|s| s.config.profile != LOCAL_PROFILE)
            {
                if slot.queued_automatic && matches!(slot.work, Work::Queued) {
                    slot.work = Work::Idle;
                }
                if slot.followup_automatic {
                    slot.followup = false;
                }
                slot.queued_automatic = false;
                slot.followup_automatic = false;
            }
        }
    }
    pub fn physical_workers(&self) -> usize {
        self.flights.len()
    }

    /// Read-only meeting admission. Neither an active (even revoked or timed
    /// out) physical worker nor an ordinary proposal awaiting its native
    /// receipt may be overtaken by a new meeting. An undispatched queued item
    /// can instead become the first meeting turn without charging twice.
    pub fn meeting_open_eligible(&self, actor: AgentId) -> bool {
        matches!(actor, AgentId::Tribe(_))
            && !self.flights.contains_key(&actor)
            && !self.awaiting.values().any(|receipt| receipt.agent == actor)
            && self.agents.get(&actor).is_some_and(|slot| {
                slot.config.profile != LOCAL_PROFILE
                    && !slot.paused
                    && matches!(slot.work, Work::Idle | Work::Queued)
                    && (slot.unlimited
                        || (slot.used < slot.config.budget
                            && self.total_attempts < MAX_GLOBAL_ATTEMPTS
                            && self.profile_attempts(&slot.config.profile) < MAX_PROFILE_ATTEMPTS))
            })
    }

    pub fn set_meeting_blocked(&mut self, blocked: &[AgentId]) {
        self.meeting_blocked = blocked
            .iter()
            .copied()
            .filter(|id| self.agents.contains_key(id))
            .collect();
    }

    /// Host-supplied opaque backend identity and bounded service capacity.
    /// A replacement alias does not alter previously dispatched leases.
    pub fn set_backend_capacity(&mut self, profile: &str, backend: String, capacity: usize) {
        self.backend_assignments.insert(
            profile.to_owned(),
            (backend, capacity.clamp(1, MAX_IN_FLIGHT)),
        );
        self.prune_backend_latency();
    }

    pub fn remove_backend_capacity(&mut self, profile: &str) {
        self.backend_assignments.remove(profile);
        self.prune_backend_latency();
    }

    fn prune_backend_latency(&mut self) {
        self.backend_latency_ms.retain(|key, _| {
            self.backend_assignments
                .values()
                .any(|(backend, _)| key == backend)
        });
    }

    pub fn backend_latency(&self, profile: &str) -> Option<u64> {
        self.backend_for_profile(profile)
            .and_then(|key| self.backend_latency_ms.get(key).copied())
    }

    pub fn take_immediate_events(&mut self) -> Vec<Event> {
        std::mem::take(&mut self.immediate_events)
    }

    pub fn backend_for_profile(&self, profile: &str) -> Option<&str> {
        self.backend_assignments
            .get(profile)
            .map(|(key, _)| key.as_str())
    }

    fn backend_key<'a>(&'a self, profile: &'a str) -> &'a str {
        self.backend_for_profile(profile).unwrap_or(profile)
    }

    pub fn backend_has_capacity(&self, profile: &str, reserved: &[(String, usize)]) -> bool {
        if profile == LOCAL_PROFILE {
            return true;
        }
        let key = self.backend_key(profile);
        let capacity = self
            .backend_assignments
            .values()
            .filter(|(backend, _)| backend == key)
            .map(|(_, capacity)| *capacity)
            .min()
            .unwrap_or(1);
        let physical = self.flights.values().filter(|f| f.backend == key).count();
        let learning = reserved
            .iter()
            .filter(|(backend, _)| backend == key)
            .fold(0usize, |sum, (_, n)| sum.saturating_add(*n));
        physical.saturating_add(learning) < capacity
    }

    /// Smooth latency only for the current validated backend mapping. New
    /// automatic requests by the same actor cannot outrun observed service
    /// work, while explicit triggers and other actors remain eligible.
    pub fn observe_backend_latency(&mut self, profile: &str, backend: &str, elapsed_ms: u64) {
        if self.backend_for_profile(profile) != Some(backend) {
            return;
        }
        let sample = elapsed_ms.clamp(250, STRATEGY_TOTAL_MS);
        let previous = self
            .backend_latency_ms
            .entry(backend.to_owned())
            .or_insert(sample);
        *previous = previous.saturating_mul(3).saturating_add(sample) / 4;
    }
    pub fn configure(&mut self, config: AgentConfig) -> Result<(), ScheduleError> {
        self.configure_with_timing(config, DecisionTiming::Standard)
    }
    pub fn configure_with_timing(
        &mut self,
        config: AgentConfig,
        timing: DecisionTiming,
    ) -> Result<(), ScheduleError> {
        self.configure_with_policy(config, timing, false)
    }
    /// The native host may exempt only a validated, explicitly approved local
    /// provider. This crate has no connectivity or identity knowledge.
    pub fn configure_with_policy(
        &mut self,
        config: AgentConfig,
        timing: DecisionTiming,
        unlimited: bool,
    ) -> Result<(), ScheduleError> {
        if unlimited && (timing != DecisionTiming::LlamaCpp || config.profile == LOCAL_PROFILE) {
            return Err(ScheduleError::InvalidConfig);
        }
        if config.id.subject() == 0
            || config.profile.is_empty()
            || config.profile.len() > MAX_PROFILE_LEN
            || !config
                .profile
                .bytes()
                .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'-' | b'.'))
            || !(MIN_PERIOD_TICKS..=MAX_PERIOD_TICKS).contains(&config.period_ticks)
            || !(1..=MAX_AGENT_ATTEMPTS).contains(&config.budget)
        {
            return Err(ScheduleError::InvalidConfig);
        }
        if !self.agents.contains_key(&config.id) && self.agents.len() == MAX_AGENTS {
            return Err(ScheduleError::QueueFull);
        }
        let used = self
            .used_by_agent
            .get(&config.id)
            .copied()
            .unwrap_or_default();
        let total_used = self
            .total_by_agent
            .get(&config.id)
            .copied()
            .unwrap_or_default();
        let revision = self.agents.get(&config.id).map_or(0, |slot| slot.revision);
        let assignment = self
            .assignment_serial
            .checked_add(1)
            .ok_or(ScheduleError::Exhausted)?;
        self.assignment_serial = assignment;
        self.revoke_flight(config.id);
        self.agents.insert(
            config.id,
            Slot {
                config,
                assignment_id: PublicSequence(assignment),
                timing,
                next_tick: 0,
                last_valley_round: None,
                next_manual_ms: 0,
                followup: false,
                queued_automatic: false,
                followup_automatic: false,
                major_event: false,
                last_external_tick: None,
                last_external_ms: None,
                waiting_for_capacity: false,
                revision,
                used,
                total_used,
                unlimited,
                pause_reason: None,
                paused: false,
                work: Work::Idle,
            },
        );
        Ok(())
    }
    pub fn trigger(&mut self, id: AgentId) -> Result<(), ScheduleError> {
        let slot = self
            .agents
            .get_mut(&id)
            .ok_or(ScheduleError::UnknownAgent)?;
        if slot.paused {
            return Err(ScheduleError::Paused);
        }
        if matches!(slot.work, Work::Idle | Work::Queued) {
            slot.work = Work::Queued;
            slot.queued_automatic = false;
        } else if matches!(slot.work, Work::Active(_) | Work::Retry { .. }) {
            slot.followup = true;
            slot.followup_automatic = false;
        }
        Ok(())
    }
    fn revoke_flight(&mut self, id: AgentId) {
        if let Some(flight) = self.flights.get_mut(&id) {
            flight.revoked = true;
        }
    }
    /// Alias ownership follows dispatch, even when the actor has since switched.
    pub fn profile_removal_snapshot(&self, profile: &str) -> ProfileRemovalSnapshot {
        if profile == LOCAL_PROFILE {
            return ProfileRemovalSnapshot::default();
        }
        ProfileRemovalSnapshot {
            actors: self
                .agents
                .iter()
                .filter_map(|(&actor, slot)| (slot.config.profile == profile).then_some(actor))
                .collect(),
            assignments: self
                .agents
                .iter()
                .filter_map(|(&actor, slot)| {
                    (slot.config.profile == profile).then_some((actor, slot.assignment_id))
                })
                .collect(),
            queued_actors: self
                .agents
                .iter()
                .filter_map(|(&actor, slot)| {
                    (slot.config.profile == profile
                        && (matches!(slot.work, Work::Queued | Work::Retry { .. })
                            || slot.followup))
                        .then_some(actor)
                })
                .collect(),
            pending_serials: self
                .awaiting
                .iter()
                .filter_map(|(&serial, receipt)| (receipt.profile == profile).then_some(serial))
                .collect(),
            physical_flights: self
                .flights
                .values()
                .filter_map(|flight| (flight.profile == profile).then_some(flight.ticket))
                .collect(),
        }
    }
    /// Fail closed when a loaded/reset queue contains a model proposal whose
    /// dispatch ownership is unknown. Duplicated serials are also ambiguous.
    pub fn profile_removal_safe(&self, world: &Simulation) -> bool {
        let mut seen = BTreeSet::new();
        world
            .pending_model_serials()
            .into_iter()
            .all(|serial| seen.insert(serial) && self.awaiting.contains_key(&serial))
    }

    /// Revoke a single alias, never an entire backend. Physical reservations
    /// survive until the exact worker retires; cumulative budgets survive
    /// removal and subsequent re-creation of the profile.
    pub fn revoke_profile(&mut self, world: &mut Simulation, profile: &str) -> Vec<AgentId> {
        if profile == LOCAL_PROFILE || !self.profile_removal_safe(world) {
            return Vec::new();
        }
        let scoped = self.profile_removal_snapshot(profile);
        for serial in world.cancel_pending_model_serials(&scoped.pending_serials) {
            if let Some(receipt) = self.awaiting.remove(&serial) {
                self.publish(receipt.report(serial, world.tick(), PublicOutcome::Rejected));
            }
        }
        for ticket in scoped.physical_flights {
            if let Some(flight) = self.flights.get_mut(&ticket.agent) {
                if flight.ticket == ticket {
                    flight.revoked = true;
                }
            }
        }
        for actor in &scoped.actors {
            // A currently assigned actor leaves external scheduling entirely.
            // Native simulation continues; a historical worker may belong to
            // another alias and must not have its ownership changed.
            self.agents.remove(actor);
            self.meeting_blocked.remove(actor);
        }
        self.remove_backend_capacity(profile);
        self.profile_thinking.remove(profile);
        scoped.actors
    }

    pub fn remove(&mut self, id: AgentId) -> bool {
        self.revoke_flight(id);
        self.agents.remove(&id).is_some()
    }
    pub fn clear_world(&mut self) {
        self.agents.clear();
        self.used_by_agent.clear();
        self.total_by_agent.clear();
        self.reports.clear();
        self.immediate_events.clear();
        self.awaiting.clear();
        self.cursor = None;
        self.priority_next = false;
        self.meeting_blocked.clear();
        self.meeting_expected.clear();
        self.learning_fixed_actors.clear();
        self.agent_thinking.clear();
        for flight in self.flights.values_mut() {
            flight.revoked = true;
        }
        // Keep physical reservations, global/profile billing and both sequences.
    }
    pub fn reset_world(&mut self) {
        self.clear_world();
    }
    pub fn total_attempts(&self) -> u32 {
        self.total_attempts
    }
    pub fn profile_attempts(&self, profile: &str) -> u32 {
        self.profile_attempts
            .get(profile)
            .copied()
            .unwrap_or_default()
    }
    pub fn public_reports(&self) -> Vec<PublicReport> {
        self.reports.iter().copied().collect()
    }
    pub fn assigned_profile(&self, id: AgentId) -> Option<&str> {
        self.agents.get(&id).map(|s| s.config.profile.as_str())
    }
    pub fn public_agents(&self) -> Vec<PublicAgent> {
        self.public_agents_at(self.last_ms)
    }

    /// Project deadlines without polling, charging budgets or mutating state.
    /// Hosts with separate workers should use the exact worker-aware variant.
    pub fn public_agents_at(&self, now_ms: u64) -> Vec<PublicAgent> {
        self.public_agents_with_active_workers(now_ms, |_| true)
    }

    /// A read-only UI view. A completed worker awaiting the game's next tick
    /// can remain physically reserved but must not be displayed as thinking.
    pub fn public_agents_with_active_workers(
        &self,
        now_ms: u64,
        worker_is_running: impl Fn(Ticket) -> bool,
    ) -> Vec<PublicAgent> {
        let now = self.last_ms.max(now_ms);
        self.agents
            .iter()
            .map(|(&id, slot)| {
                let external = slot.config.profile != LOCAL_PROFILE;
                let flight = self.flights.get(&id);
                let thinking = external
                    && !slot.paused
                    && matches!(
                        (&slot.work, flight),
                        (Work::Active(live), Some(active))
                            if active.ticket == live.request.ticket
                                && !active.timed_out
                                && !active.revoked
                                && now < live.request.deadline_ms
                                && worker_is_running(active.ticket)
                    );
                PublicAgent {
                    id,
                    assignment_id: slot.assignment_id,
                    external,
                    thinking,
                    paused: slot.paused,
                    pending: self.awaiting.values().any(|receipt| receipt.agent == id)
                        || slot.followup
                        || slot.waiting_for_capacity
                        || matches!(slot.work, Work::Queued | Work::Retry { .. }),
                    waiting_for_capacity: slot.waiting_for_capacity,
                    in_flight: flight.is_some(),
                    waiting_for_worker: flight
                        .is_some_and(|flight| flight.timed_out || flight.revoked),
                    used_attempts: slot.total_used,
                    limited_attempts: slot.used,
                    unlimited: slot.unlimited,
                    pause_reason: slot.pause_reason,
                    attempt_budget: slot.config.budget,
                }
            })
            .collect()
    }

    /// 0 = no valid external work, 1 = ordinary valid decision, 2 = important.
    /// Pure projection only: a completed/expired/revoked worker still owns its
    /// physical lease until acknowledgement but never slows the world.
    pub fn pacing_level(
        &self,
        world: &Simulation,
        now_ms: u64,
        worker_is_running: impl Fn(Ticket) -> bool,
        meeting_is_valid: impl Fn(Ticket) -> bool,
    ) -> i64 {
        let now = self.last_ms.max(now_ms);
        let mut level = 0;
        for (&actor, flight) in &self.flights {
            let Some(slot) = self.agents.get(&actor) else {
                continue;
            };
            let Work::Active(live) = &slot.work else {
                continue;
            };
            let decision = &live.decision;
            if slot.paused
                || slot.config.profile == LOCAL_PROFILE
                || flight.profile != slot.config.profile
                || live.request.profile != slot.config.profile
                || flight.ticket != live.request.ticket
                || flight.timed_out
                || flight.revoked
                || now >= live.request.deadline_ms
                || now.saturating_sub(decision.started_ms) >= decision.decision_ms()
                || world.seed() != decision.seed
                || world.tick() < decision.tick
                || !worker_is_running(flight.ticket)
            {
                continue;
            }
            let Some(current) = Observation::current(world, actor) else {
                continue;
            };
            if flight.meeting {
                if decision.observation.civilization_identity(&current)
                    && meeting_is_valid(flight.ticket)
                {
                    return 2;
                }
                continue;
            }
            if decision.meeting_expected {
                continue;
            }
            let Some(mask) = decision.available_proposals.as_ref() else {
                // Standalone legacy scheduler (the native runtime always opts
                // into exact masks). Never guess an important action without one.
                if Self::fresh(world, decision, actor, now) {
                    level = 1;
                }
                continue;
            };
            if decision.strategy.is_some()
                && mask.iter().copied().any(|proposal| {
                    matches!(
                        proposal,
                        Proposal::SetPolicy { .. }
                            | Proposal::Civilization {
                                choice: genesis_core::CivilizationChoice::Defend
                                    | genesis_core::CivilizationChoice::Withdraw
                            }
                    ) && Self::strategy_fresh(world, decision, actor, now, proposal)
                        && proposal
                            .command(actor)
                            .ok()
                            .flatten()
                            .is_some_and(|a| world.model_action_is_available(&a))
                })
            {
                return 2;
            }
            if !Self::same_clock(world, decision, now) {
                continue;
            }
            // Unrelated world changes do not expire directed/social intents.
            // Economic and personal-rest choices keep the existing strict
            // observation rules. Examine only the bounded dispatch mask.
            let viable = mask.iter().copied().any(|proposal| {
                if proposal==Proposal::Wait {return false;}
                if let Some((choice,index))=directed_choice(proposal) {
                    return decision.observation.civilization_identity(&current)
                        && matches!(actor,AgentId::Tribe(id) if decision.directed_targets.and_then(|t|t[index]).is_some_and(|target|decision.same_directed_target(world,id,choice,index,target)));
                }
                if let Some((choice,index))=directed_social_choice(proposal) {
                    return decision.observation.civilization_identity(&current)
                        && matches!(actor,AgentId::Resident(id) if decision.social_targets.and_then(|t|t[index]).is_some_and(|target|world.social_expected_target(id,choice)==Some(target)));
                }
                let action=match proposal {
                    Proposal::Crisis {choice} => {
                        let Observation::Tribe {valley:Some(old),..} = &decision.observation else {return false;};
                        let AgentId::Tribe(tribe_id)=actor else {return false;};
                        Some(genesis_core::ModelAction::Crisis {tribe_id,round:old.round,choice})
                    }
                    Proposal::Granary {..} => {
                        let Observation::Tribe {valley:Some(old),..} = &decision.observation else {return false;};
                        if world.tick()/genesis_core::COUNCIL_PERIOD+1!=old.round {
                            return false;
                        }
                        proposal.command(actor).ok().flatten()
                    }
                    Proposal::Civilization {choice:genesis_core::CivilizationChoice::FoodDispute} => {
                        if !decision.observation.civilization_identity(&current) {return false;}
                        let AgentId::Tribe(tribe_id)=actor else {return false;};
                        decision.observation.dispute_target().filter(|t|current.dispute_target()==Some(*t) && world.relation_record(tribe_id,*t)==decision.dispute_relation).map(|expected_target|genesis_core::ModelAction::FoodDispute {tribe_id,expected_target})
                    }
                    Proposal::Social{..}|Proposal::Civilization{..} => {
                        if !decision.observation.civilization_identity(&current) {return false;}
                        proposal.command(actor).ok().flatten()
                    }
                    _ => {
                        if !decision.observation.still_current(&current) {return false;}
                        proposal.command(actor).ok().flatten()
                    }
                };
                action.is_some_and(|a|world.model_action_is_available(&a))
            });
            if viable {
                if decision.major_event || decision.observation.in_valley_crisis() {
                    return 2;
                }
                level = 1;
            }
        }
        level
    }

    pub fn notify_events(&mut self, world: &Simulation, events: &[Event]) {
        // Only lifecycle events can enqueue. Results from an AI action do not
        // recursively trigger dispatch. Take bounded snapshots once.
        let mut residents = None;
        // Authoritative tick events are bounded by the core's command and population limits.
        for event in events {
            if let EventKind::ModelResolved { serial, applied } = event.kind {
                if let Some(receipt) = self.awaiting.remove(&serial) {
                    let outcome = if applied && matches!(receipt.action, Proposal::Granary { .. }) {
                        PublicOutcome::PledgeRecorded
                    } else if applied && matches!(receipt.action, Proposal::Crisis { .. }) {
                        PublicOutcome::CrisisRecorded
                    } else if applied
                        && matches!(
                            receipt.action,
                            Proposal::Civilization {
                                choice: genesis_core::CivilizationChoice::FoodDispute
                            }
                        )
                    {
                        PublicOutcome::DisputeRecorded
                    } else if applied {
                        PublicOutcome::Executed
                    } else {
                        PublicOutcome::Rejected
                    };
                    self.publish(receipt.report(serial, event.tick, outcome));
                }
                continue;
            }
            // In the capacity-aware scheduler, actual diplomatic transitions
            // and founding a nation are important context changes. Coalesce as
            // a bool, not a new request; their automatic dispatch still obeys
            // the configured period and service backpressure.
            if self.backend_mode || !self.backend_assignments.is_empty() {
                let changed = match event.kind {
                    EventKind::Diplomacy {
                        event: genesis_core::DiplomaticEvent::Changed { action, .. },
                    } => [Some(action.actor), Some(action.target)],
                    EventKind::Economy {
                        event: genesis_core::EconomyEvent::Founded { tribe_id, .. },
                    } => [Some(tribe_id), None],
                    _ => [None, None],
                };
                for tribe in changed.into_iter().flatten() {
                    let id = AgentId::Tribe(tribe);
                    if world.valley().is_some() && matches!(id, AgentId::Tribe(1 | 2)) {
                        continue;
                    }
                    if let Some(slot) = self.agents.get_mut(&id).filter(|slot| !slot.paused) {
                        slot.major_event = true;
                    }
                }
            }
            let agent = match event.kind {
                EventKind::TribeFounded { id, .. } => Some(AgentId::Tribe(id)),
                EventKind::Born { id, .. } => residents
                    .get_or_insert_with(|| world.residents())
                    .iter()
                    .find(|r| r.id == id)
                    .and_then(|r| r.tribe_id)
                    .map(AgentId::Tribe),
                _ => None,
            };
            if let Some(agent) = agent {
                // A council is scheduled by harvest round, not births/founding.
                // Lifecycle events must not open the manual re-evaluation path.
                if world.valley().is_some() && matches!(agent, AgentId::Tribe(1 | 2)) {
                    continue;
                }
                if let Some(slot) = self.agents.get_mut(&agent).filter(|s| !s.paused) {
                    if matches!(event.kind, EventKind::TribeFounded { .. }) {
                        slot.major_event = true;
                    }
                    if self.performance == PerformancePreset::Low
                        && slot.config.profile != LOCAL_PROFILE
                    {
                        // Keep founding pending for the major-event gate.
                    } else if matches!(slot.work, Work::Idle) {
                        slot.work = Work::Queued;
                        slot.queued_automatic = true;
                    } else if matches!(slot.work, Work::Active(_) | Work::Retry { .. })
                        && !slot.followup
                    {
                        slot.followup = true;
                        slot.followup_automatic = true;
                    }
                }
            }
        }
    }
    fn report(
        &mut self,
        agent: AgentId,
        tick: u64,
        outcome: PublicOutcome,
        reason: Option<ScheduleError>,
    ) {
        self.publish(PublicReport {
            agent,
            tick,
            outcome,
            reason,
            assignment_id: self.agents[&agent].assignment_id,
            decision_id: None,
            action: None,
        });
    }
    fn publish(&mut self, report: PublicReport) {
        if self.reports.len() == REPORT_CAP {
            self.reports.pop_front();
        }
        self.reports.push_back(report);
    }
    fn fallback(&mut self, agent: AgentId, tick: u64, reason: ScheduleError) {
        let slot = self.agents.get_mut(&agent).expect("known agent");
        slot.work = Work::Idle;
        if slot.config.fallback == Fallback::PauseAgent
            || matches!(
                reason,
                ScheduleError::Budget | ScheduleError::Exhausted | ScheduleError::UnknownAgent
            )
        {
            slot.paused = true;
            if slot.pause_reason.is_none() {
                slot.pause_reason = Some(match reason {
                    ScheduleError::Budget => "budget",
                    ScheduleError::Timeout => "timeout",
                    ScheduleError::Stale => "stale",
                    ScheduleError::InvalidProposal => "invalid_proposal",
                    ScheduleError::Unauthorized => "unauthorized",
                    ScheduleError::WorldQueueFull => "world_queue_full",
                    ScheduleError::UnknownAgent => "unknown_agent",
                    ScheduleError::Exhausted => "exhausted",
                    _ => "provider_failure",
                });
            }
        }
        let outcome = if slot.config.fallback == Fallback::PauseAgent {
            PublicOutcome::Paused
        } else {
            PublicOutcome::Fallback
        };
        self.report(agent, tick, outcome, Some(reason));
    }
    fn same_clock(world: &Simulation, decision: &Decision, now: u64) -> bool {
        let elapsed = now.saturating_sub(decision.started_ms);
        (if let Some(selected) = decision.thinking {
            elapsed < selected.preset.timeout_ms.min(20_000)
        } else {
            elapsed < decision.timing.decision_ms()
                && (decision.strategy.is_none() || elapsed < decision.timing.attempt_ms())
        }) && world.seed() == decision.seed
            && world.tick() >= decision.tick
            && world.tick() - decision.tick <= MAX_OBSERVATION_TICKS
    }

    fn strategy_fresh(
        world: &Simulation,
        decision: &Decision,
        id: AgentId,
        now: u64,
        proposal: Proposal,
    ) -> bool {
        let Some(old) = &decision.strategy else {
            return false;
        };
        if now.saturating_sub(decision.started_ms) >= decision.decision_ms()
            || world.seed() != decision.seed
            || world.tick() < decision.tick
        {
            return false;
        }
        // Scope and identity never rely on the model's supplied arguments.
        let Some(Observation::Tribe {
            id: actual_id,
            species,
            x,
            y,
            ..
        }) = Observation::current(world, id)
        else {
            return false;
        };
        let Observation::Tribe {
            id: original_id,
            species: old_species,
            x: old_x,
            y: old_y,
            ..
        } = &decision.observation
        else {
            return false;
        };
        if (&actual_id, &species, &x, &y) != (original_id, old_species, old_x, old_y) {
            return false;
        }
        if !world
            .residents()
            .iter()
            .any(|r| r.tribe_id == Some(actual_id) && r.health > 0)
        {
            return false;
        }
        StrategyFacts::capture(world, id).is_some_and(|current| old.revalidates(&current, proposal))
    }
    fn fresh(world: &Simulation, decision: &Decision, id: AgentId, now: u64) -> bool {
        Self::same_clock(world, decision, now)
            && Observation::current(world, id)
                .is_some_and(|o| decision.observation.still_current(&o))
    }
    fn retry_or_fallback(
        &mut self,
        world: &Simulation,
        id: AgentId,
        live: Live,
        now: u64,
        error: ScheduleError,
        retriable: bool,
    ) {
        if retriable
            && !live.decision.meeting_expected
            && live.request.attempt < MAX_ATTEMPTS_PER_DECISION
            && Self::fresh(world, &live.decision, id, now)
            && now
                .saturating_add(RETRY_DELAY_MS)
                .saturating_sub(live.decision.started_ms)
                < live.decision.decision_ms()
        {
            self.agents.get_mut(&id).expect("known agent").work = Work::Retry {
                decision: Box::new(live.decision),
                attempt: live.request.attempt + 1,
                ready_ms: now.saturating_add(RETRY_DELAY_MS),
                last_error: error,
            };
        } else {
            self.fallback(id, world.tick(), error);
        }
    }
    fn take_active(&mut self, ticket: Ticket) -> Result<Live, ScheduleError> {
        let slot = self
            .agents
            .get_mut(&ticket.agent)
            .ok_or(ScheduleError::UnknownTicket)?;
        if !matches!(&slot.work,Work::Active(live) if live.request.ticket==ticket) {
            return Err(ScheduleError::UnknownTicket);
        }
        match std::mem::replace(&mut slot.work, Work::Idle) {
            Work::Active(live) => Ok(*live),
            _ => unreachable!("verified active"),
        }
    }
    /// Retire the exact physical reservation before considering a logical result.
    fn acknowledge(&mut self, ticket: Ticket) -> Result<Live, ScheduleError> {
        let flight = match self.flights.entry(ticket.agent) {
            std::collections::btree_map::Entry::Occupied(entry) if entry.get().ticket == ticket => {
                entry.remove()
            }
            _ => return Err(ScheduleError::UnknownTicket),
        };
        if flight.revoked {
            return Err(ScheduleError::UnknownTicket);
        }
        if flight.timed_out {
            return Err(ScheduleError::Timeout);
        }
        self.take_active(ticket)
    }
    fn now(&mut self, now_ms: u64) -> u64 {
        self.last_ms = self.last_ms.max(now_ms);
        self.last_ms
    }

    pub fn poll(&mut self, world: &Simulation, now_ms: u64) -> Vec<Request> {
        self.poll_with_reserved_workers(world, now_ms, 0)
    }
    /// Separate bounded learning worker occupies the same physical pool.
    pub fn poll_with_reserved_workers(
        &mut self,
        world: &Simulation,
        now_ms: u64,
        reserved: usize,
    ) -> Vec<Request> {
        self.poll_internal(world, now_ms, reserved, None)
    }

    /// Capacity-aware host path. Learning leases are immutable opaque backend
    /// keys plus counts, held until the host sees the real worker exit.
    pub fn poll_with_backend_reservations(
        &mut self,
        world: &Simulation,
        now_ms: u64,
        reserved: &[(String, usize)],
    ) -> Vec<Request> {
        let total = reserved
            .iter()
            .fold(0usize, |sum, (_, n)| sum.saturating_add(*n));
        self.poll_internal(world, now_ms, total, Some(reserved))
    }

    fn poll_internal(
        &mut self,
        world: &Simulation,
        now_ms: u64,
        reserved: usize,
        backend_reserved: Option<&[(String, usize)]>,
    ) -> Vec<Request> {
        let available = self.performance.max_in_flight().saturating_sub(reserved);
        let backend_aware = backend_reserved.is_some();
        self.backend_mode |= backend_aware;
        let now = self.now(now_ms);
        self.serial = self.serial.max(world.highest_pending_model_serial());
        let tick = world.tick();
        let expired: Vec<_> = self
            .agents
            .values()
            .filter_map(|slot| match &slot.work {
                Work::Active(live) if now >= live.request.deadline_ms => Some(live.request.ticket),
                _ => None,
            })
            .collect();
        for ticket in expired {
            if let Ok(live) = self.take_active(ticket) {
                let mut meeting = false;
                if let Some(flight) = self
                    .flights
                    .get_mut(&ticket.agent)
                    .filter(|f| f.ticket == ticket)
                {
                    flight.timed_out = true;
                    meeting = flight.meeting;
                }
                self.retry_or_fallback(
                    world,
                    ticket.agent,
                    live,
                    now,
                    ScheduleError::Timeout,
                    !meeting,
                );
            }
        }
        // A timed-out or otherwise blocked retry must still resolve to its
        // fallback at the overall decision deadline, even if its old worker
        // hasn't returned. No new attempt or cap release is implied.
        let exhausted: Vec<_> = self
            .agents
            .iter()
            .filter_map(|(&id, slot)| match &slot.work {
                Work::Retry {
                    decision,
                    last_error,
                    ..
                } if now.saturating_sub(decision.started_ms) >= decision.decision_ms() => {
                    Some((id, *last_error))
                }
                _ => None,
            })
            .collect();
        for (id, reason) in exhausted {
            self.fallback(id, tick, reason);
        }
        for slot in self.agents.values_mut() {
            slot.waiting_for_capacity = false;
        }
        let mut order: Vec<_> = self.agents.keys().copied().collect();
        if let Some(cursor) = self.cursor {
            let offset = order.partition_point(|&id| id <= cursor);
            order.rotate_left(offset);
        }
        let mut requests = Vec::new();
        let crisis = world.valley_crisis();
        let valley_round = world
            .valley()
            .map(|_| tick / genesis_core::COUNCIL_PERIOD + 1);
        // Only real hunger with no carried food and deficient communal stock
        // opens an automatic decision in low mode. Aggregate once, bounded
        // by the native population cap, rather than repeat for each agent.
        let mut pressure = std::collections::BTreeSet::new();
        if (backend_aware || self.performance == PerformancePreset::Low)
            && self.flights.len() < available
            && self.agents.values().any(|s| {
                s.config.profile != LOCAL_PROFILE
                    && matches!(s.config.id, AgentId::Tribe(_))
                    && !s.paused
                    && matches!(s.work, Work::Idle)
                    && tick >= s.next_tick
                    && (self.performance != PerformancePreset::Low
                        || s.last_external_tick.is_none_or(|last| {
                            tick.saturating_sub(last)
                                >= PerformancePreset::Low.default_period_ticks()
                        }))
            })
        {
            let mut needs = BTreeMap::<u64, (u32, bool)>::new();
            for r in world.residents().iter().filter(|r| r.health > 0) {
                if let Some(id) = r.tribe_id {
                    let n = needs.entry(id).or_default();
                    n.0 += 1;
                    n.1 |= r.hunger >= 70 && r.food == 0;
                }
            }
            for t in world.tribes() {
                if needs.get(&t.id).is_some_and(|&(living, hungry)| {
                    hungry && t.economy.stock.food < living.clamp(4, 12)
                }) {
                    pressure.insert(t.id);
                }
            }
        }
        // Alternate priority rounds with ordinary round-robin so persistent
        // major-event pressure cannot starve another tribe.
        if backend_aware && self.priority_next {
            order.sort_by_key(|id| {
                let slot = &self.agents[id];
                let major =
                    slot.major_event || matches!(id, AgentId::Tribe(t) if pressure.contains(t));
                !major
            });
        }
        for id in order {
            if (backend_aware && self.meeting_blocked.contains(&id))
                || self.awaiting.values().any(|receipt| receipt.agent == id)
            {
                continue;
            }
            let profile = self.agents[&id].config.profile.as_str();
            let local = profile == LOCAL_PROFILE;
            let backend_available = backend_reserved
                .is_none_or(|reserved| self.backend_has_capacity(profile, reserved));
            let backend = self.backend_key(profile).to_owned();
            let observed_latency = self.backend_latency_ms.get(&backend).copied().unwrap_or(0);
            let filter_enabled = self.action_filter_enabled;
            let fixed_learning = self.learning_fixed_actors.contains(&id);
            let mode = self
                .agent_thinking
                .get(&id)
                .or_else(|| self.profile_thinking.get(profile))
                .copied()
                .unwrap_or(self.thinking_mode);
            let presets = self.thinking_presets;
            let choose_thinking = |major, meeting| {
                filter_enabled.then(|| {
                    if fixed_learning {
                        return SelectedThinking {
                            strength: ThinkingStrength::Fast,
                            preset: ThinkingPreset {
                                history_limit: 4,
                                ..ThinkingStrength::Fast.preset()
                            },
                        };
                    }
                    let strength = mode.select(id, major, meeting);
                    SelectedThinking {
                        strength,
                        preset: presets[strength as usize].unwrap_or_else(|| strength.preset()),
                    }
                })
            };
            let slot = self.agents.get_mut(&id).expect("known agent");
            if slot.paused {
                continue;
            }
            // The donor governs gifts; a genuinely insecure receiver gets one separate crisis decision.
            let council_round = valley_round.filter(|_| matches!(id, AgentId::Tribe(1 | 2)));
            let crisis_role = crisis.is_some_and(|q| q.eligible && id == AgentId::Tribe(q.actor));
            if let Some(round) = council_round {
                if id != AgentId::Tribe((round - 1) % 2 + 1)
                    && (!crisis_role
                        || world.valley().is_some_and(|v| v.crisis_mandate.is_some())
                        || (slot.last_valley_round == Some(round)
                            && !matches!(slot.work, Work::Retry { .. })))
                {
                    continue;
                }
                // Automatic polling may be configured below 60 ticks. Still
                // request once per round; explicit queued re-evaluation is allowed.
                if matches!(slot.work, Work::Idle)
                    && slot.last_valley_round == Some(round)
                    && !slot.followup
                {
                    continue;
                }
            }
            if slot.followup && matches!(slot.work, Work::Idle) {
                slot.work = Work::Queued;
                slot.queued_automatic = slot.followup_automatic;
                slot.followup = false;
                slot.followup_automatic = false;
            }
            let low_external =
                self.performance == PerformancePreset::Low && slot.config.profile != LOCAL_PROFILE;
            let major = match id {
                AgentId::Tribe(tribe) => {
                    slot.major_event
                        || pressure.contains(&tribe)
                        || (council_round.is_some()
                            && (pressure.contains(&1) || pressure.contains(&2)))
                }
                AgentId::Resident(_) => false,
            };
            let eligible = match slot.work {
                Work::Idle => {
                    crisis_role
                        || (tick >= slot.next_tick
                            && (!low_external
                                || (major
                                    && slot.last_external_tick.is_none_or(|last| {
                                        tick.saturating_sub(last)
                                            >= PerformancePreset::Low.default_period_ticks()
                                    }))))
                }
                Work::Queued => now >= slot.next_manual_ms,
                Work::Retry { .. } => true,
                Work::Active(_) => false,
            };
            if !eligible {
                continue;
            }
            if matches!(slot.work, Work::Active(_)) {
                continue;
            }
            if backend_aware
                && !local
                && !crisis_role
                && valley_round.is_none()
                && (matches!(slot.work, Work::Idle)
                    || matches!(slot.work, Work::Queued) && slot.queued_automatic)
                && slot
                    .last_external_ms
                    .is_some_and(|last| now.saturating_sub(last) < observed_latency)
            {
                continue;
            }
            if !local
                && (!backend_available
                    || self.flights.len() >= available
                    || self.flights.contains_key(&id))
            {
                slot.waiting_for_capacity = backend_aware;
                continue;
            }
            let (decision, attempt) = match std::mem::replace(&mut slot.work, Work::Idle) {
                Work::Retry {
                    decision,
                    attempt,
                    ready_ms,
                    last_error,
                } => {
                    if now < ready_ms {
                        slot.work = Work::Retry {
                            decision,
                            attempt,
                            ready_ms,
                            last_error,
                        };
                        continue;
                    }
                    if !Self::fresh(world, &decision, id, now) {
                        self.fallback(id, tick, ScheduleError::Stale);
                        continue;
                    }
                    let mut decision = *decision;
                    if decision.thinking
                        != choose_thinking(decision.major_event, decision.meeting_expected)
                    {
                        self.fallback(id, tick, ScheduleError::Stale);
                        continue;
                    }
                    if filter_enabled {
                        let Some(observation) = Observation::current(world, id) else {
                            self.fallback(id, tick, ScheduleError::Stale);
                            continue;
                        };
                        if let AgentId::Tribe(actor) = id {
                            if decision.directed_targets.is_some() {
                                decision.directed_targets = Some(
                                    DIRECTED_CHOICES
                                        .map(|choice| world.civic_expected_target(actor, choice)),
                                );
                            }
                        }
                        if let AgentId::Resident(actor) = id {
                            if decision.social_targets.is_some() {
                                decision.social_targets = Some(
                                    DIRECTED_SOCIAL_CHOICES
                                        .map(|choice| world.social_expected_target(actor, choice)),
                                );
                            }
                        }
                        let mask = Proposal::available(
                            world,
                            id,
                            &observation,
                            decision.directed_targets,
                            decision.social_targets,
                        );
                        if skip_provider_for_mask(&mask, decision.meeting_expected) {
                            self.report(
                                id,
                                tick,
                                PublicOutcome::LocalRules,
                                Some(ScheduleError::NoAvailableAction),
                            );
                            continue;
                        }
                        decision.tick = tick;
                        decision.directed_relations =
                            directed_relation_stamps(world, id, decision.directed_targets);
                        decision.dispute_relation = dispute_relation_stamp(world, id, &observation);
                        decision.observation = observation;
                        decision.available_proposals = Some(mask);
                        if decision.strategy.is_some() {
                            decision.strategy = StrategyFacts::capture(world, id);
                        }
                    }
                    (decision, attempt)
                }
                Work::Idle | Work::Queued => {
                    if !crisis_role {
                        let period = if low_external {
                            slot.config
                                .period_ticks
                                .max(PerformancePreset::Low.default_period_ticks())
                        } else {
                            slot.config.period_ticks
                        };
                        slot.next_tick = tick.saturating_add(period);
                    }
                    slot.major_event = false;
                    slot.queued_automatic = false;
                    slot.last_valley_round = council_round;
                    slot.next_manual_ms = now.saturating_add(RETRY_DELAY_MS);
                    let Some(observation) = Observation::current(world, id) else {
                        self.fallback(id, tick, ScheduleError::UnknownAgent);
                        continue;
                    };
                    if local {
                        self.report(id, tick, PublicOutcome::LocalRules, None);
                        continue;
                    }
                    let Some(revision) = slot.revision.checked_add(1) else {
                        self.fallback(id, tick, ScheduleError::Exhausted);
                        continue;
                    };
                    slot.revision = revision;
                    let meeting_expected = self.action_filter_enabled
                        && self.meeting_expected.contains(&id)
                        && matches!(id, AgentId::Tribe(_))
                        && observation.in_civilization()
                        && !observation.in_valley();
                    let directed_targets = match id {
                        AgentId::Tribe(actor)
                            if !meeting_expected
                                && observation.in_civilization()
                                && !observation.in_valley() =>
                        {
                            Some(
                                DIRECTED_CHOICES
                                    .map(|choice| world.civic_expected_target(actor, choice)),
                            )
                        }
                        _ => None,
                    };
                    let social_targets = match id {
                        AgentId::Resident(actor)
                            if self.action_filter_enabled && observation.in_civilization() =>
                        {
                            Some(
                                DIRECTED_SOCIAL_CHOICES
                                    .map(|choice| world.social_expected_target(actor, choice)),
                            )
                        }
                        _ => None,
                    };
                    let available_proposals = self.action_filter_enabled.then(|| {
                        if meeting_expected {
                            vec![Proposal::Wait]
                        } else {
                            Proposal::available(
                                world,
                                id,
                                &observation,
                                directed_targets,
                                social_targets,
                            )
                        }
                    });
                    if available_proposals
                        .as_ref()
                        .is_some_and(|p| skip_provider_for_mask(p, meeting_expected))
                    {
                        self.report(
                            id,
                            tick,
                            PublicOutcome::LocalRules,
                            Some(ScheduleError::NoAvailableAction),
                        );
                        continue;
                    }
                    let thinking = choose_thinking(major || crisis_role, meeting_expected);
                    let strategy = if backend_aware
                        && (slot.timing == DecisionTiming::LlamaCpp || thinking.is_some())
                        && available_proposals.as_ref().is_none_or(|choices| {
                            choices.iter().any(|p| {
                                matches!(
                                    p,
                                    Proposal::SetPolicy { .. }
                                        | Proposal::Civilization {
                                            choice: genesis_core::CivilizationChoice::Defend
                                                | genesis_core::CivilizationChoice::Withdraw
                                        }
                                )
                            })
                        })
                        && !observation.in_valley()
                        && matches!(id, AgentId::Tribe(_))
                    {
                        StrategyFacts::capture(world, id)
                    } else {
                        None
                    };
                    (
                        Decision {
                            directed_relations: directed_relation_stamps(
                                world,
                                id,
                                directed_targets,
                            ),
                            dispute_relation: dispute_relation_stamp(world, id, &observation),
                            observation,
                            tick,
                            seed: world.seed(),
                            started_ms: now,
                            timing: slot.timing,
                            revision,
                            strategy,
                            backend_aware,
                            directed_targets,
                            social_targets,
                            available_proposals,
                            thinking,
                            meeting_expected,
                            major_event: major || crisis_role,
                        },
                        1,
                    )
                }
                Work::Active(_) => unreachable!("active skipped"),
            };
            if !slot.unlimited {
                let reached = if slot.used >= slot.config.budget {
                    Some("agent_budget")
                } else if self.total_attempts >= MAX_GLOBAL_ATTEMPTS {
                    Some("session_budget")
                } else if self
                    .profile_attempts
                    .get(&slot.config.profile)
                    .copied()
                    .unwrap_or_default()
                    >= MAX_PROFILE_ATTEMPTS
                {
                    Some("profile_budget")
                } else {
                    None
                };
                if let Some(reason) = reached {
                    slot.pause_reason = Some(reason);
                    self.fallback(id, tick, ScheduleError::Budget);
                    continue;
                }
            }
            let deadline_ms = now
                .saturating_add(decision.attempt_ms())
                .min(decision.started_ms.saturating_add(decision.decision_ms()));
            if now >= deadline_ms {
                self.fallback(id, tick, ScheduleError::Timeout);
                continue;
            }
            let Some(serial) = self.serial.checked_add(1) else {
                self.fallback(id, tick, ScheduleError::Exhausted);
                continue;
            };
            self.serial = serial;
            let ticket = Ticket {
                serial,
                revision: decision.revision,
                agent: id,
            };
            let request = Request {
                ticket,
                agent: id,
                profile: slot.config.profile.clone(),
                unlimited: slot.unlimited,
                observation: decision.observation.clone(),
                attempt,
                deadline_ms,
                directed_targets: decision.directed_targets,
                social_targets: decision.social_targets,
                available_proposals: decision.available_proposals.clone(),
                thinking: decision.thinking,
            };
            slot.last_external_tick = Some(tick);
            slot.last_external_ms = Some(now);
            slot.total_used = slot.total_used.saturating_add(1);
            self.total_by_agent.insert(id, slot.total_used);
            if !slot.unlimited {
                self.total_attempts += 1;
                slot.used += 1;
                self.used_by_agent.insert(id, slot.used);
                *self
                    .profile_attempts
                    .entry(slot.config.profile.clone())
                    .or_default() += 1;
            }
            slot.work = Work::Active(Box::new(Live {
                request: request.clone(),
                decision,
            }));
            self.flights.insert(
                id,
                Flight {
                    ticket,
                    profile: request.profile.clone(),
                    backend,
                    meeting: false,
                    timed_out: false,
                    revoked: false,
                },
            );
            self.cursor = Some(id);
            requests.push(request);
        }
        if backend_aware && !requests.is_empty() {
            self.priority_next = !self.priority_next;
        }
        requests
    }

    /// Explicit runtime binding: only an exact current Chronicle tribe request
    /// can be redirected to its separately authorized meeting protocol. Once
    /// bound, it can no longer apply an ordinary model proposal.
    pub fn bind_meeting_ticket(&mut self, ticket: Ticket) -> Result<(), ScheduleError> {
        let Some(flight) = self.flights.get_mut(&ticket.agent) else {
            return Err(ScheduleError::UnknownTicket);
        };
        if flight.ticket != ticket || flight.revoked || flight.timed_out {
            return Err(ScheduleError::UnknownTicket);
        }
        let Some(slot) = self.agents.get(&ticket.agent) else {
            return Err(ScheduleError::UnknownTicket);
        };
        let Work::Active(live) = &slot.work else {
            return Err(ScheduleError::UnknownTicket);
        };
        if live.request.ticket != ticket
            || slot.config.profile == LOCAL_PROFILE
            || slot.paused
            || !live.decision.backend_aware
            || self.action_filter_enabled && !live.decision.meeting_expected
            || !matches!(ticket.agent, AgentId::Tribe(_))
            || live.decision.observation.in_valley()
            || !live.decision.observation.in_civilization()
        {
            return Err(ScheduleError::Unauthorized);
        }
        flight.meeting = true;
        Ok(())
    }

    /// Retire a validated meeting turn without ever enqueueing a game action.
    /// The host owns the meeting state machine and must separately validate
    /// its exact pair, proposal token, assignment and native settlement.
    pub fn complete_meeting_wait(
        &mut self,
        world: &Simulation,
        ticket: Ticket,
        now_ms: u64,
    ) -> Result<(), ScheduleError> {
        let Some(f) = self.flights.get(&ticket.agent) else {
            return Err(ScheduleError::UnknownTicket);
        };
        if f.ticket != ticket {
            return Err(ScheduleError::UnknownTicket);
        }
        if !f.meeting {
            return Err(ScheduleError::Unauthorized);
        }
        let now = self.now(now_ms);
        let live = self.acknowledge(ticket)?;
        let error = if now >= live.request.deadline_ms
            || now.saturating_sub(live.decision.started_ms) >= live.decision.decision_ms()
        {
            Some(ScheduleError::Timeout)
        } else if world.seed() != live.decision.seed
            || world.tick() < live.decision.tick
            || !matches!(ticket.agent, AgentId::Tribe(id) if world.residents().iter().any(|r| r.tribe_id == Some(id) && r.health > 0))
            || !Observation::current(world, ticket.agent)
                .is_some_and(|o| live.decision.observation.civilization_identity(&o))
        {
            Some(ScheduleError::Stale)
        } else {
            None
        };
        if let Some(error) = error {
            self.fallback(ticket.agent, world.tick(), error);
            return Err(error);
        }
        let receipt = PendingReceipt {
            profile: live.request.profile.clone(),
            agent: ticket.agent,
            assignment_id: self.agents[&ticket.agent].assignment_id,
            action: Proposal::Wait,
        };
        self.publish(receipt.report(ticket.serial, world.tick(), PublicOutcome::Wait));
        Ok(())
    }

    pub fn complete(
        &mut self,
        world: &mut Simulation,
        ticket: Ticket,
        now_ms: u64,
        json: &str,
    ) -> Result<(), ScheduleError> {
        let now = self.now(now_ms);
        let meeting = self
            .flights
            .get(&ticket.agent)
            .is_some_and(|f| f.ticket == ticket && f.meeting);
        let live = self.acknowledge(ticket)?;
        if meeting || live.decision.meeting_expected {
            self.fallback(ticket.agent, world.tick(), ScheduleError::Unauthorized);
            return Err(ScheduleError::Unauthorized);
        }
        if now >= live.request.deadline_ms {
            self.retry_or_fallback(world, ticket.agent, live, now, ScheduleError::Timeout, true);
            return Err(ScheduleError::Timeout);
        }
        let verified = (|| {
            let mut proposal = Proposal::parse(json)?;
            if live
                .decision
                .available_proposals
                .as_ref()
                .is_some_and(|mask| !mask.contains(&proposal))
            {
                return Err(ScheduleError::ActionUnavailable);
            }
            let valley = live.decision.observation.in_valley();
            let crisis = live.decision.observation.in_valley_crisis();
            if crisis {
                if proposal == Proposal::Wait {
                    proposal = Proposal::Crisis {
                        choice: genesis_core::CrisisChoice::Abstain,
                    };
                }
                if !matches!(proposal, Proposal::Crisis { .. }) {
                    return Err(ScheduleError::Unauthorized);
                }
            } else if matches!(proposal, Proposal::Crisis { .. })
                || (valley && !matches!(proposal, Proposal::Granary { .. } | Proposal::Wait))
            {
                return Err(ScheduleError::Unauthorized);
            }
            if let Some((choice, index)) =
                directed_social_choice(proposal).filter(|_| live.decision.social_targets.is_some())
            {
                let AgentId::Resident(actor) = ticket.agent else {
                    return Err(ScheduleError::Unauthorized);
                };
                if !Self::same_clock(world, &live.decision, now)
                    || !Observation::current(world, ticket.agent)
                        .is_some_and(|o| live.decision.observation.civilization_identity(&o))
                {
                    return Err(ScheduleError::Stale);
                }
                let expected = live
                    .decision
                    .social_targets
                    .and_then(|targets| targets[index])
                    .ok_or(ScheduleError::Unauthorized)?;
                if world.social_expected_target(actor, choice) != Some(expected) {
                    return Err(ScheduleError::Stale);
                }
                // Native immediate social settlement records Story, no separate
                // event or pending command; the core again validates the pair.
                let receipt = PendingReceipt {
                    profile: live.request.profile.clone(),
                    agent: ticket.agent,
                    assignment_id: self.agents[&ticket.agent].assignment_id,
                    action: proposal,
                };
                if self.immediate_events.len() >= MAX_IMMEDIATE_EVENTS {
                    return Err(ScheduleError::WorldQueueFull);
                }
                let outcome = match world.settle_social_target(actor, choice, expected) {
                    Some(events) => {
                        debug_assert!(
                            events.is_empty(),
                            "social mutation writes native story only"
                        );
                        self.immediate_events.extend(events);
                        PublicOutcome::Executed
                    }
                    None => PublicOutcome::Rejected,
                };
                return Ok(receipt.report(ticket.serial, world.tick(), outcome));
            }
            // A council vote is a conditional policy, not an immediate spend.
            // Its mandate expires at the council boundary; the core rechecks
            // food and living members at settlement. Economic orders keep their
            // original stricter observation-freshness requirement.
            let strategy_valid =
                !valley && Self::strategy_fresh(world, &live.decision, ticket.agent, now, proposal);
            if let Some((choice, index)) = directed_choice(proposal).filter(|(choice, _)| {
                live.decision.backend_aware || *choice != genesis_core::CivilizationChoice::Trade
            }) {
                let AgentId::Tribe(actor) = ticket.agent else {
                    return Err(ScheduleError::Unauthorized);
                };
                if !live.decision.observation.in_civilization() || valley {
                    return Err(ScheduleError::Unauthorized);
                }
                // Directed native choices retain the short clock/same actor,
                // but independently changing unrelated population/history no
                // longer invalidates a still identical exact candidate.
                if !Self::same_clock(world, &live.decision, now)
                    || !Observation::current(world, ticket.agent)
                        .is_some_and(|o| live.decision.observation.civilization_identity(&o))
                {
                    return Err(ScheduleError::Stale);
                }
                let expected = live
                    .decision
                    .directed_targets
                    .and_then(|targets| targets[index])
                    .ok_or(ScheduleError::Unauthorized)?;
                if !live
                    .decision
                    .same_directed_target(world, actor, choice, index, expected)
                {
                    return Err(ScheduleError::Stale);
                }
                if self.immediate_events.len() >= MAX_IMMEDIATE_EVENTS {
                    return Err(ScheduleError::WorldQueueFull);
                }
                let receipt = PendingReceipt {
                    profile: live.request.profile.clone(),
                    agent: ticket.agent,
                    assignment_id: self.agents[&ticket.agent].assignment_id,
                    action: proposal,
                };
                // This native API atomically rechecks the exact candidate
                // at apply, mutates only on actual success, and does not
                // serialize any pending model command.
                let outcome = match world.settle_civic_target(actor, choice, expected) {
                    Some(events) => {
                        debug_assert_eq!(events.len(), 1);
                        let opened = events.iter().any(|event| {
                            matches!(event.kind, EventKind::DiplomaticIntentOpened { .. })
                        });
                        self.immediate_events.extend(events);
                        if opened {
                            PublicOutcome::DiplomacyProposed
                        } else {
                            PublicOutcome::Executed
                        }
                    }
                    None => PublicOutcome::Rejected,
                };
                return Ok(receipt.report(ticket.serial, world.tick(), outcome));
            }
            // Neutral food disputes follow the same exact pre-declaration
            // deliberation; existing hostile disputes can still resolve
            // immediately through the native quote gate.
            if matches!(
                proposal,
                Proposal::Civilization {
                    choice: genesis_core::CivilizationChoice::FoodDispute
                }
            ) {
                let AgentId::Tribe(actor) = ticket.agent else {
                    return Err(ScheduleError::Unauthorized);
                };
                if !live.decision.observation.in_civilization() || valley {
                    return Err(ScheduleError::Unauthorized);
                }
                if !Self::same_clock(world, &live.decision, now)
                    || !Observation::current(world, ticket.agent)
                        .is_some_and(|o| live.decision.observation.civilization_identity(&o))
                {
                    return Err(ScheduleError::Stale);
                }
                let expected = live
                    .decision
                    .observation
                    .dispute_target()
                    .ok_or(ScheduleError::Unauthorized)?;
                if Observation::current(world, ticket.agent)
                    .is_none_or(|o| o.dispute_target() != Some(expected))
                    || world.relation_record(actor, expected) != live.decision.dispute_relation
                {
                    return Err(ScheduleError::Stale);
                }
                if self.immediate_events.len() >= MAX_IMMEDIATE_EVENTS {
                    return Err(ScheduleError::WorldQueueFull);
                }
                let receipt = PendingReceipt {
                    profile: live.request.profile.clone(),
                    agent: ticket.agent,
                    assignment_id: self.agents[&ticket.agent].assignment_id,
                    action: proposal,
                };
                let outcome = match world.settle_food_dispute_target(actor, expected) {
                    Some(events) => {
                        let opened = events.iter().any(|event| {
                            matches!(event.kind, EventKind::DiplomaticIntentOpened { .. })
                        });
                        self.immediate_events.extend(events);
                        if opened {
                            PublicOutcome::DiplomacyProposed
                        } else {
                            PublicOutcome::DisputeRecorded
                        }
                    }
                    None => PublicOutcome::Rejected,
                };
                return Ok(receipt.report(ticket.serial, world.tick(), outcome));
            }
            if strategy_valid {
                // The core still applies the exact existing typed proposal,
                // checks living members, eligibility and native costs.
            } else if matches!(
                proposal,
                Proposal::Social { .. } | Proposal::Civilization { .. }
            ) {
                // Intent only; the native core selects current eligible targets.
                // Still bind the authenticated agent, world lifetime and time window.
                if !live.decision.observation.in_civilization() {
                    return Err(ScheduleError::Unauthorized);
                }
                if !Self::same_clock(world, &live.decision, now)
                    || !Observation::current(world, ticket.agent)
                        .is_some_and(|o| live.decision.observation.civilization_identity(&o))
                {
                    return Err(ScheduleError::Stale);
                }
            } else if crisis {
                let Observation::Tribe {
                    valley: Some(old), ..
                } = &live.decision.observation
                else {
                    return Err(ScheduleError::Unauthorized);
                };
                if !Self::same_clock(world, &live.decision, now)
                    || world.valley().is_none_or(|v| v.crisis_mandate.is_some())
                    || !world.valley_crisis().is_some_and(|q| {
                        q.round == old.round
                            && q.eligible
                            && ticket.agent == AgentId::Tribe(q.actor)
                    })
                {
                    return Err(ScheduleError::Stale);
                }
            } else if matches!(proposal, Proposal::Granary { .. })
                || valley && proposal == Proposal::Wait
            {
                let Observation::Tribe {
                    valley: Some(old), ..
                } = &live.decision.observation
                else {
                    return Err(ScheduleError::Unauthorized);
                };
                if !Self::same_clock(world, &live.decision, now)
                    || world.valley().is_none()
                    || world.tick() / genesis_core::COUNCIL_PERIOD + 1 != old.round
                    || ticket.agent != AgentId::Tribe(old.forecast.donor)
                {
                    return Err(ScheduleError::Stale);
                }
            } else if !Self::fresh(world, &live.decision, ticket.agent, now) {
                return Err(ScheduleError::Stale);
            }
            let receipt = PendingReceipt {
                profile: live.request.profile.clone(),
                agent: ticket.agent,
                assignment_id: self.agents[&ticket.agent].assignment_id,
                action: proposal,
            };
            let command = if let Proposal::Crisis { choice } = proposal {
                let Observation::Tribe {
                    valley: Some(old),
                    id,
                    ..
                } = &live.decision.observation
                else {
                    return Err(ScheduleError::Unauthorized);
                };
                Some(genesis_core::ModelAction::Crisis {
                    tribe_id: *id,
                    round: old.round,
                    choice,
                })
            } else {
                proposal.command(ticket.agent)?
            };
            let Some(action) = command else {
                return Ok(receipt.report(ticket.serial, world.tick(), PublicOutcome::Wait));
            };
            world
                .queue(Command::ModelProposal {
                    serial: ticket.serial,
                    action,
                })
                .map_err(|_| ScheduleError::WorldQueueFull)?;
            let report = receipt.report(ticket.serial, world.tick(), PublicOutcome::Queued);
            self.awaiting.insert(ticket.serial, receipt);
            Ok(report)
        })();
        match verified {
            Ok(report) => {
                self.publish(report);
                Ok(())
            }
            Err(error) => {
                self.fallback(ticket.agent, world.tick(), error);
                Err(error)
            }
        }
    }
    pub fn fail(
        &mut self,
        world: &Simulation,
        ticket: Ticket,
        now_ms: u64,
        retriable: bool,
    ) -> Result<(), ScheduleError> {
        self.finish_failure(world, ticket, now_ms, retriable, false)
    }

    /// A physical worker stopped due to a transport timeout. Keep the timeout
    /// classification even when it reports a little before the host deadline.
    pub fn fail_timeout(
        &mut self,
        world: &Simulation,
        ticket: Ticket,
        now_ms: u64,
    ) -> Result<(), ScheduleError> {
        self.finish_failure(world, ticket, now_ms, true, true)
    }

    fn finish_failure(
        &mut self,
        world: &Simulation,
        ticket: Ticket,
        now_ms: u64,
        retriable: bool,
        transport_timeout: bool,
    ) -> Result<(), ScheduleError> {
        let now = self.now(now_ms);
        let meeting = self
            .flights
            .get(&ticket.agent)
            .is_some_and(|f| f.ticket == ticket && f.meeting);
        let live = self.acknowledge(ticket)?;
        let timed_out = transport_timeout || now >= live.request.deadline_ms;
        let error = if timed_out {
            ScheduleError::Timeout
        } else {
            ScheduleError::ProviderFailure
        };
        self.retry_or_fallback(
            world,
            ticket.agent,
            live,
            now,
            error,
            !meeting && (retriable || timed_out),
        );
        if timed_out {
            Err(ScheduleError::Timeout)
        } else {
            Ok(())
        }
    }
}

#[cfg(test)]
mod wildlife_advisory_freshness_tests {
    use super::*;
    #[test]
    fn wildlife_movement_does_not_invalidate_fresh_economic_proposals() {
        let world = Simulation::valley_demo().unwrap();
        let observed = Observation::current(&world, AgentId::Tribe(1)).unwrap();
        let mut moved = observed.clone();
        if let Observation::Tribe { wildlife, .. } = &mut moved {
            *wildlife = Some(WildlifeSummary {
                nearby_land: 19,
                nearby_fish: 5,
            });
        }
        assert_ne!(observed, moved);
        assert!(observed.still_current(&moved));
        if let Observation::Tribe { economy, .. } = &mut moved {
            economy.stock.food += 1;
        }
        assert!(!observed.still_current(&moved));
    }
}

#[cfg(test)]
mod native_wait_mask_tests {
    use super::*;
    #[test]
    fn ineligible_valley_native_wait_mask_skips_only_when_not_meeting() {
        let world = Simulation::valley_demo().unwrap();
        let actor = AgentId::Tribe(2);
        let mask = available_proposals_for(&world, actor);
        assert_eq!(mask, vec![Proposal::Wait]);
        assert!(skip_provider_for_mask(&mask, false));
        assert!(!skip_provider_for_mask(&mask, true));
        let donor = available_proposals_for(&world, AgentId::Tribe(1));
        assert!(!skip_provider_for_mask(&donor, false));
    }
}

#[cfg(test)]
mod industry_advisory_tests {
    use super::*;
    #[test]
    fn public_industry_data_is_available_to_the_model_but_not_action_authority() {
        let mut world = Simulation::with_dimensions(31, 24, 24).unwrap();
        world
            .edit(genesis_core::MapEdit {
                area: genesis_core::EditArea::Rectangle(genesis_core::Rect {
                    x0: 0,
                    y0: 0,
                    x1: 23,
                    y1: 23,
                }),
                operation: genesis_core::EditOperation::SetTerrain(
                    genesis_core::Terrain::Grassland,
                ),
            })
            .unwrap();
        assert!(world.enable_economic_development());
        world
            .queue(genesis_core::Command::FoundTribe {
                species: Species::Human,
                count: 8,
                x: 10,
                y: 10,
            })
            .unwrap();
        world.step();
        let observation = Observation::current(&world, AgentId::Tribe(1)).unwrap();
        let mut modified = observation.clone();
        let Observation::Tribe {
            industry: Some(public),
            ..
        } = &observation
        else {
            panic!("public economy data missing")
        };
        assert!(public.get("active_shipments").is_some());
        assert!(!public.to_string().contains("citizen_wallets"));
        if let Observation::Tribe { industry, .. } = &mut modified {
            *industry = Some(Box::new(serde_json::json!({"active_shipments":99})));
        }
        assert!(observation.still_current(&modified));
    }
}
