//! Bounded social and political decisions, evaluated against live game state.
use crate::*;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

const MEMORIES: usize = 8;
const HISTORY: usize = 96;
const BONDS: usize = 4000;
const SOCIAL_PERIOD: u64 = 30;
pub(crate) const CIVIC_PERIOD: u64 = 100;
macro_rules! words {
 ($n:ident {$($v:ident),+}) => {
  #[derive(Clone,Copy,Debug,PartialEq,Eq,Serialize,Deserialize)]
  #[serde(rename_all="snake_case")] pub enum $n {$($v),+}
 };
}
// Session-only host-authorized mutual agreement; deliberately not a Command
// or ModelAction wire variant. A pending meeting never enters Snapshot::pending.
words!(BilateralAgreement { Pact, Peace });
impl BilateralAgreement {
    pub fn kind(self) -> DiplomaticKind {
        match self {
            Self::Pact => DiplomaticKind::Pact,
            Self::Peace => DiplomaticKind::Peace,
        }
    }
    pub fn expected_relation(self) -> RelationStatus {
        match self {
            Self::Pact => RelationStatus::Neutral,
            Self::Peace => RelationStatus::Hostile,
        }
    }
}
/// A read-only exact-pair forecast, not a reservation or consent.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum BilateralReadiness {
    Ready,
    CoolingDown { ready_tick: u64 },
    Rejected { reason: DiplomaticRejection },
}
/// Exact host-authored, actor-oriented barter terms. Not a queued command.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BilateralTradeTerms {
    pub offer: Commodity,
    pub offer_count: u16,
    pub request: Commodity,
    pub request_count: u16,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BilateralTradeRejection {
    NotContactable,
    Hostile,
    Cooldown,
    NotComplementary,
    Economy(EconomyRejection),
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BilateralTradeReadiness {
    Ready,
    CoolingDown { ready_tick: u64 },
    Rejected { reason: BilateralTradeRejection },
}
const MEETING_CONTACT_RANGE: u64 = 24;

words!(SocialChoice {
    Befriend,
    Betray,
    Court,
    Care,
    Guard,
    Flee
});
words!(CivilizationChoice {
    Trade,
    Pact,
    Betray,
    Peace,
    Faith,
    FoundNation,
    DeclareWar,
    Defend,
    Withdraw,
    FoodDispute
});
words!(Temperament {
    Generous,
    Ambitious,
    Loyal,
    Pragmatic
});
words!(Goal {
    Survival,
    Companionship,
    Family,
    Prosperity
});
words!(Faith {
    Hearth,
    Exchange,
    Sovereignty
});
words!(Scope { Resident, Tribe });
words!(StoryAction {
    Befriend,
    Betray,
    Court,
    Care,
    Trade,
    Pact,
    Peace,
    Faith,
    FoundNation,
    Birth,
    Death,
    Succession,
    DeclareWar,
    Defend,
    Withdraw,
    Guard,
    Flee,
    FoodDisputeStarted,
    FoodDisputeSucceeded,
    FoodDisputeFailed,
    FoodDisputeCancelled,
    FoodDisputeExpired
});
words!(BattleKind {
    Engaged,
    Withdrew,
    Approached,
    Fallen
});
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BattleStance {
    #[default]
    Peaceful,
    Defending,
    Withdrawing,
}
fn full_morale() -> u8 {
    100
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct BattleRecord {
    pub tick: u64,
    pub actor: u64,
    pub target: u64,
    pub actor_tribe: u64,
    pub target_tribe: u64,
    pub kind: BattleKind,
    pub amount: u16,
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Story {
    pub tick: u64,
    pub actor: u64,
    pub target: u64,
    pub scope: Scope,
    pub action: StoryAction,
    pub model: bool,
    pub amount: i32,
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Person {
    pub temperament: Temperament,
    pub goal: Goal,
    pub partner: Option<u64>,
    pub parents: Option<[u64; 2]>,
    pub memories: Vec<Story>,
    pub last_decision: u64,
    pub last_model_decision: u64,
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Bond {
    pub a: u64,
    pub b: u64,
    pub trust: i16,
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Culture {
    #[serde(default)]
    pub stance: BattleStance,
    #[serde(default = "full_morale")]
    pub morale: u8,
    pub leader: Option<u64>,
    pub faith: Faith,
    pub legitimacy: u8,
    pub last_decision: u64,
    pub last_model_decision: u64,
}
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Civilization {
    #[serde(default)]
    pub battles: Vec<BattleRecord>,
    #[serde(default, skip_serializing_if = "FoodDisputes::is_empty")]
    pub disputes: FoodDisputes,
    pub people: BTreeMap<u64, Person>,
    pub bonds: Vec<Bond>,
    pub cultures: BTreeMap<u64, Culture>,
    pub history: Vec<Story>,
}
fn append<T>(v: &mut Vec<T>, entry: T, limit: usize) {
    if v.len() == limit {
        v.remove(0);
    }
    v.push(entry);
}
fn distance(x: u32, y: u32, ox: u32, oy: u32) -> u64 {
    u64::from(x.abs_diff(ox)) + u64::from(y.abs_diff(oy))
}
fn key(a: u64, b: u64) -> (u64, u64) {
    (a.min(b), a.max(b))
}
fn living(residents: &[Resident], id: u64) -> bool {
    residents
        .iter()
        .any(|r| r.health > 0 && r.tribe_id == Some(id))
}
impl Civilization {
    pub(crate) fn has_dispute_state(&self) -> bool {
        !self.disputes.is_empty()
            || self
                .history
                .iter()
                .chain(self.people.values().flat_map(|p| p.memories.iter()))
                .any(|s| {
                    matches!(
                        s.action,
                        StoryAction::FoodDisputeStarted
                            | StoryAction::FoodDisputeSucceeded
                            | StoryAction::FoodDisputeFailed
                            | StoryAction::FoodDisputeCancelled
                            | StoryAction::FoodDisputeExpired
                    )
                })
    }
    pub(crate) fn record_dispute_result(&mut self, r: DisputeRecord) {
        let action = match r.outcome {
            DisputeOutcome::Success => StoryAction::FoodDisputeSucceeded,
            DisputeOutcome::Failed => StoryAction::FoodDisputeFailed,
            DisputeOutcome::Cancelled => StoryAction::FoodDisputeCancelled,
            DisputeOutcome::Expired => StoryAction::FoodDisputeExpired,
        };
        self.record(Story {
            tick: r.tick,
            actor: r.intent.actor,
            target: r.intent.target,
            scope: Scope::Tribe,
            action,
            model: r.intent.model,
            amount: i32::from(r.transferred),
        });
    }
    pub(crate) fn legacy_battle_compatible(&self) -> bool {
        let old = |s: &Story| {
            !matches!(
                s.action,
                StoryAction::DeclareWar
                    | StoryAction::Defend
                    | StoryAction::Withdraw
                    | StoryAction::Guard
                    | StoryAction::Flee
            )
        };
        self.battles.is_empty()
            && self
                .cultures
                .values()
                .all(|c| c.stance == BattleStance::Peaceful && c.morale == 100)
            && self.history.iter().all(old)
            && self.people.values().all(|p| p.memories.iter().all(old))
    }
    fn record(&mut self, s: Story) {
        if s.scope == Scope::Resident {
            for id in [s.actor, s.target] {
                if id != 0 {
                    if let Some(p) = self.people.get_mut(&id) {
                        append(&mut p.memories, s.clone(), MEMORIES);
                    }
                }
            }
        }
        append(&mut self.history, s, HISTORY);
    }
    fn trust(&self, a: u64, b: u64) -> i16 {
        let (a, b) = key(a, b);
        self.bonds
            .binary_search_by_key(&(a, b), |v| (v.a, v.b))
            .ok()
            .map_or(0, |i| self.bonds[i].trust)
    }
    fn alter(&mut self, a: u64, b: u64, delta: i16) -> bool {
        let (a, b) = key(a, b);
        match self.bonds.binary_search_by_key(&(a, b), |v| (v.a, v.b)) {
            Ok(i) => self.bonds[i].trust = (self.bonds[i].trust + delta).clamp(-100, 100),
            Err(i) if self.bonds.len() < BONDS => self.bonds.insert(i, Bond { a, b, trust: delta }),
            Err(_) => return false,
        };
        true
    }
    fn person(id: u64, seed: u64) -> Person {
        let temperament = [
            Temperament::Generous,
            Temperament::Ambitious,
            Temperament::Loyal,
            Temperament::Pragmatic,
        ][((seed ^ id.wrapping_mul(6364136223846793005)) % 4) as usize];
        Person {
            temperament,
            goal: Goal::Survival,
            partner: None,
            parents: None,
            memories: vec![],
            last_decision: 0,
            last_model_decision: 0,
        }
    }
    pub(crate) fn sync(
        &mut self,
        residents: &[Resident],
        tribes: &[Tribe],
        tick: u64,
        seed: u64,
        kinds: &[EventKind],
    ) {
        let ids: BTreeSet<_> = residents.iter().map(|r| r.id).collect();
        self.people.retain(|id, _| ids.contains(id));
        self.bonds
            .retain(|v| ids.contains(&v.a) && ids.contains(&v.b));
        for r in residents {
            let p = self
                .people
                .entry(r.id)
                .or_insert_with(|| Self::person(r.id, seed));
            if p.partner.is_some_and(|id| !ids.contains(&id)) {
                p.partner = None;
            }
            p.goal = if r.hunger > 55 || r.health < 65 {
                Goal::Survival
            } else if p.partner.is_some() {
                Goal::Family
            } else if p.temperament == Temperament::Ambitious {
                Goal::Prosperity
            } else {
                Goal::Companionship
            };
        }
        for kind in kinds {
            match *kind {
                EventKind::Born {
                    id,
                    parent,
                    other_parent,
                } => {
                    if let Some(p) = self.people.get_mut(&id) {
                        p.parents = Some([parent, other_parent]);
                    }
                    self.record(Story {
                        tick,
                        actor: parent,
                        target: id,
                        scope: Scope::Resident,
                        action: StoryAction::Birth,
                        model: false,
                        amount: 1,
                    });
                }
                EventKind::Died { id, .. } => self.record(Story {
                    tick,
                    actor: id,
                    target: 0,
                    scope: Scope::Resident,
                    action: StoryAction::Death,
                    model: false,
                    amount: 0,
                }),
                _ => {}
            }
        }
        for tribe in tribes {
            let c = self.cultures.entry(tribe.id).or_insert(Culture {
                stance: BattleStance::Peaceful,
                morale: 100,
                leader: None,
                faith: Faith::Hearth,
                legitimacy: 50,
                last_decision: 0,
                last_model_decision: 0,
            });
            if c.leader.is_none_or(|id| !ids.contains(&id))
                || (c.legitimacy < 20 && tick.is_multiple_of(100))
            {
                let elected = residents
                    .iter()
                    .filter(|r| r.tribe_id == Some(tribe.id) && r.health > 0)
                    .max_by_key(|r| {
                        let loyalty = self
                            .bonds
                            .iter()
                            .filter(|b| b.a == r.id || b.b == r.id)
                            .map(|b| i32::from(b.trust))
                            .sum::<i32>();
                        (loyalty, r.age_ticks, std::cmp::Reverse(r.id))
                    })
                    .map(|r| r.id);
                let changed = c.leader != elected;
                c.leader = elected;
                c.legitimacy = 50;
                if changed {
                    self.record(Story {
                        tick,
                        actor: tribe.id,
                        target: elected.unwrap_or(0),
                        scope: Scope::Tribe,
                        action: StoryAction::Succession,
                        model: false,
                        amount: 0,
                    });
                }
            }
        }
    }
    pub(crate) fn paired(&self, a: u64, b: u64) -> bool {
        self.people.get(&a).is_some_and(|p| p.partner == Some(b))
    }
    fn social_actor_ready(&self, resident: &Resident, tick: u64, model: bool) -> bool {
        self.people.get(&resident.id).is_some_and(|person| {
            let last = if model {
                person.last_model_decision
            } else {
                person.last_decision
            };
            resident.health > 0 && (last == 0 || tick.saturating_sub(last) >= SOCIAL_PERIOD)
        })
    }
    fn social_guard_available(&self, resident: &Resident, choice: SocialChoice) -> bool {
        let Some(tribe) = resident.tribe_id else {
            return false;
        };
        match choice {
            SocialChoice::Guard => {
                resident.combat_duty != CombatDuty::Guard
                    && resident.is_adult()
                    && resident.health >= 45
                    && resident.energy >= 20
                    && !self
                        .cultures
                        .get(&tribe)
                        .is_some_and(|c| c.stance == BattleStance::Withdrawing)
            }
            SocialChoice::Flee => resident.combat_duty == CombatDuty::Guard,
            _ => false,
        }
    }
    fn social_target<'a, K>(
        &self,
        r: &Resident,
        residents: impl Iterator<Item = (K, &'a Resident)>,
        choice: SocialChoice,
    ) -> Option<K> {
        if choice == SocialChoice::Care && r.food == 0 {
            return None;
        }
        let id = r.id;
        let person = self.people.get(&id)?;
        let selected = residents
            .filter(|(_, x)| {
                x.id != id
                    && x.health > 0
                    && x.tribe_id == r.tribe_id
                    && distance(r.x, r.y, x.x, x.y) <= 5
            })
            .filter(|(_, x)| {
                let Some(other) = self.people.get(&x.id) else {
                    return false;
                };
                let trust = self.trust(id, x.id);
                match choice {
                    SocialChoice::Befriend => trust < 70,
                    SocialChoice::Court => {
                        r.age_ticks >= r.species.adulthood_ticks()
                            && x.age_ticks >= x.species.adulthood_ticks()
                            && trust >= 24
                            && person.partner.is_none()
                            && other.partner.is_none()
                            && person.parents.is_none_or(|p| !p.contains(&x.id))
                            && other.parents.is_none_or(|p| !p.contains(&id))
                            && !person
                                .parents
                                .zip(other.parents)
                                .is_some_and(|(a, b)| a.iter().any(|p| b.contains(p)))
                    }
                    SocialChoice::Care => r.food > 0 && x.food < MAX_CARRIED_FOOD && x.hunger >= 35,
                    SocialChoice::Betray => trust >= 20,
                    SocialChoice::Guard | SocialChoice::Flee => false,
                }
            })
            .max_by_key(|(_, x)| {
                let bond = self.trust(id, x.id);
                (
                    match choice {
                        SocialChoice::Care => i32::from(x.hunger),
                        SocialChoice::Befriend => i32::from(bond),
                        _ => i32::from(bond),
                    },
                    std::cmp::Reverse(x.id),
                )
            })
            .filter(|(_, target)| {
                self.bonds.len() < BONDS
                    || self
                        .bonds
                        .binary_search_by_key(&key(id, target.id), |v| (v.a, v.b))
                        .is_ok()
            });
        selected.map(|(j, _)| j)
    }
    fn social(
        &mut self,
        residents: &mut [Resident],
        tick: u64,
        id: u64,
        choice: SocialChoice,
        model: bool,
        expected_target: Option<u64>,
    ) -> bool {
        let Some(i) = residents.iter().position(|r| r.id == id && r.health > 0) else {
            return false;
        };
        if !self.social_actor_ready(&residents[i], tick, model) {
            return false;
        }
        if matches!(choice, SocialChoice::Guard | SocialChoice::Flee) {
            if expected_target.is_some() {
                return false;
            }
            let resident = &mut residents[i];
            if !self.social_guard_available(resident, choice) {
                return false;
            }
            if choice == SocialChoice::Guard {
                resident.combat_duty = CombatDuty::Guard;
            } else {
                resident.combat_duty = CombatDuty::Civilian;
                if matches!(
                    resident.activity,
                    Activity::Fighting | Activity::Withdrawing
                ) {
                    resident.activity = Activity::Idle;
                    resident.nav = Default::default();
                }
            }
            let p = self.people.get_mut(&id).unwrap();
            p.last_decision = tick;
            if model {
                p.last_model_decision = tick;
            }
            self.record(Story {
                tick,
                actor: id,
                target: 0,
                scope: Scope::Resident,
                action: if choice == SocialChoice::Guard {
                    StoryAction::Guard
                } else {
                    StoryAction::Flee
                },
                model,
                amount: 1,
            });
            return true;
        }
        let choice_target = self.social_target(&residents[i], residents.iter().enumerate(), choice);
        let Some(j) = choice_target else { return false };
        let target = residents[j].id;
        if expected_target.is_some_and(|expected| expected != target) {
            return false;
        }
        let (action, delta, amount) = match choice {
            SocialChoice::Befriend => (StoryAction::Befriend, 12, 12),
            SocialChoice::Court => (StoryAction::Court, 16, 16),
            SocialChoice::Care => (StoryAction::Care, 12, 1),
            SocialChoice::Betray => (StoryAction::Betray, -35, -35),
            SocialChoice::Guard | SocialChoice::Flee => return false,
        };
        if !self.alter(id, target, delta) {
            return false;
        }
        if choice == SocialChoice::Court {
            self.people.get_mut(&id).unwrap().partner = Some(target);
            self.people.get_mut(&target).unwrap().partner = Some(id);
        }
        if choice == SocialChoice::Betray && self.paired(id, target) {
            self.people.get_mut(&id).unwrap().partner = None;
            self.people.get_mut(&target).unwrap().partner = None;
        }
        if choice == SocialChoice::Care {
            residents[i].food -= 1;
            residents[j].food += 1;
        }
        if let Some(c) = residents[i]
            .tribe_id
            .and_then(|t| self.cultures.get_mut(&t))
        {
            c.legitimacy = (i16::from(c.legitimacy)
                + if choice == SocialChoice::Betray {
                    -8
                } else {
                    2
                })
            .clamp(0, 100) as u8;
        }
        let p = self.people.get_mut(&id).unwrap();
        p.last_decision = tick;
        if model {
            p.last_model_decision = tick;
        }
        self.record(Story {
            tick,
            actor: id,
            target,
            scope: Scope::Resident,
            action,
            model,
            amount,
        });
        true
    }
    pub(crate) fn valid(
        &self,
        tick: u64,
        next: u64,
        residents: &[Resident],
        tribes: &[Tribe],
    ) -> bool {
        let ids: BTreeSet<_> = residents.iter().map(|r| r.id).collect();
        let story = |s: &Story| {
            s.tick <= tick
                && match s.action {
                    StoryAction::FoodDisputeSucceeded => {
                        s.scope == Scope::Tribe
                            && s.target > 0
                            && s.actor != s.target
                            && (1..=4).contains(&s.amount)
                    }
                    StoryAction::FoodDisputeStarted
                    | StoryAction::FoodDisputeFailed
                    | StoryAction::FoodDisputeCancelled
                    | StoryAction::FoodDisputeExpired => {
                        s.scope == Scope::Tribe
                            && s.target > 0
                            && s.actor != s.target
                            && s.amount == 0
                    }
                    _ => true,
                }
                && s.actor > 0
                && match s.scope {
                    Scope::Resident => s.actor < next && s.target < next,
                    Scope::Tribe => {
                        s.actor <= tribes.len() as u64
                            && (s.target <= tribes.len() as u64
                                || s.action == StoryAction::Succession && s.target < next)
                    }
                }
        };
        self.people.keys().copied().eq(ids.iter().copied())
            && self.cultures.len() == tribes.len()
            && self.cultures.iter().all(|(&id, c)| {
                id > 0
                    && id <= tribes.len() as u64
                    && c.legitimacy <= 100
                    && c.morale <= 100
                    && c.last_decision <= tick
                    && c.last_model_decision <= c.last_decision
                    && c.leader.is_none_or(|l| {
                        residents
                            .iter()
                            .any(|r| r.id == l && r.tribe_id == Some(id))
                    })
            })
            && self.people.iter().all(|(&id, p)| {
                p.parents
                    .is_none_or(|[a, b]| a > 0 && b > 0 && a != b && a < id && b < id)
                    && p.partner.is_none_or(|x| {
                        if x == id || !self.paired(x, id) {
                            return false;
                        }
                        let a = residents
                            .binary_search_by_key(&id, |r| r.id)
                            .ok()
                            .map(|i| &residents[i]);
                        let b = residents
                            .binary_search_by_key(&x, |r| r.id)
                            .ok()
                            .map(|i| &residents[i]);
                        a.zip(b).is_some_and(|(a, b)| {
                            a.health > 0
                                && b.health > 0
                                && a.species == b.species
                                && a.tribe_id == b.tribe_id
                                && a.age_ticks >= a.species.adulthood_ticks()
                                && b.age_ticks >= b.species.adulthood_ticks()
                        }) && self.people.get(&x).is_some_and(|other| {
                            p.parents.is_none_or(|parents| !parents.contains(&x))
                                && other.parents.is_none_or(|parents| !parents.contains(&id))
                                && !p
                                    .parents
                                    .zip(other.parents)
                                    .is_some_and(|(a, b)| a.iter().any(|p| b.contains(p)))
                        })
                    })
                    && p.last_decision <= tick
                    && p.last_model_decision <= p.last_decision
                    && p.memories.len() <= MEMORIES
                    && p.memories.iter().all(story)
            })
            && self.bonds.len() <= BONDS
            && self
                .bonds
                .windows(2)
                .all(|w| (w[0].a, w[0].b) < (w[1].a, w[1].b))
            && self.bonds.iter().all(|b| {
                b.a < b.b
                    && ids.contains(&b.a)
                    && ids.contains(&b.b)
                    && (-100..=100).contains(&b.trust)
            })
            && self.battles.len() <= 128
            && self.battles.windows(2).all(|w| w[0].tick <= w[1].tick)
            && self.battles.iter().all(|b| {
                b.tick <= tick
                    && b.actor > 0
                    && b.actor < next
                    && b.actor_tribe > 0
                    && b.actor_tribe <= tribes.len() as u64
                    && match b.kind {
                        BattleKind::Engaged => {
                            b.target > 0
                                && b.target < next
                                && b.actor != b.target
                                && b.target_tribe > 0
                                && b.target_tribe <= tribes.len() as u64
                                && b.actor_tribe != b.target_tribe
                                && (1..=10).contains(&b.amount)
                        }
                        BattleKind::Approached | BattleKind::Withdrew | BattleKind::Fallen => {
                            b.target == 0 && b.target_tribe == 0 && b.amount == 0
                        }
                    }
            })
            && self.disputes.valid(tick, tribes, &self.battles)
            && self.history.len() <= HISTORY
            && self.history.windows(2).all(|w| w[0].tick <= w[1].tick)
            && self.history.iter().all(story)
    }
}

// Canonical, deterministic living peers shared by normal civic action
// selection and the dispatch-time host target preview.
fn civic_guard_change(r: &Resident, withdraw: bool, current: usize, max_guards: usize) -> bool {
    if withdraw {
        r.combat_duty == CombatDuty::Guard
    } else {
        r.combat_duty != CombatDuty::Guard
            && r.is_adult()
            && r.health >= 60
            && r.energy >= 20
            && current < max_guards
    }
}
fn civic_peers(tribes: &[Tribe], residents: &[Resident], id: u64) -> Vec<u64> {
    let Some(source) = tribes.iter().find(|t| t.id == id) else {
        return Vec::new();
    };
    let living_ids: BTreeSet<_> = residents
        .iter()
        .filter(|r| r.health > 0)
        .filter_map(|r| r.tribe_id)
        .collect();
    let mut others = tribes
        .iter()
        .filter(|t| t.id != id && living_ids.contains(&t.id))
        .map(|t| (distance(source.x, source.y, t.x, t.y), t.id))
        .collect::<Vec<_>>();
    others.sort_unstable();
    others.into_iter().map(|(_, id)| id).collect()
}
pub(crate) fn relation_choice(choice: CivilizationChoice) -> bool {
    matches!(
        choice,
        CivilizationChoice::Pact
            | CivilizationChoice::Peace
            | CivilizationChoice::Betray
            | CivilizationChoice::DeclareWar
    )
}
fn directed_civic(choice: CivilizationChoice) -> bool {
    matches!(
        choice,
        CivilizationChoice::Trade
            | CivilizationChoice::Pact
            | CivilizationChoice::Betray
            | CivilizationChoice::Peace
            | CivilizationChoice::DeclareWar
    )
}
fn civic_diplomatic_kind(
    choice: CivilizationChoice,
    status: RelationStatus,
) -> Option<DiplomaticKind> {
    Some(match (choice, status) {
        (CivilizationChoice::Pact, RelationStatus::Neutral) => DiplomaticKind::Pact,
        (CivilizationChoice::Betray, RelationStatus::Allied) => DiplomaticKind::Betray,
        (CivilizationChoice::Betray | CivilizationChoice::DeclareWar, RelationStatus::Neutral) => {
            DiplomaticKind::DeclareWar
        }
        (CivilizationChoice::Peace, RelationStatus::Hostile) => DiplomaticKind::Peace,
        _ => return None,
    })
}
fn civic_trade_order(a: &Tribe, b: &Tribe, residents: &[Resident]) -> Option<TribeAction> {
    let items = [
        Commodity::Food,
        Commodity::Wood,
        Commodity::Stone,
        Commodity::Planks,
    ];
    for offer in items {
        for request in items {
            if offer == request
                || a.economy.stock.count(offer) < a.economy.stock.count(request).saturating_add(2)
                || b.economy.stock.count(request) < b.economy.stock.count(offer).saturating_add(2)
            {
                continue;
            }
            if economy::check_trade(a, b, residents, (offer, 2), (request, 2)).is_ok() {
                return Some(TribeAction::Trade {
                    from: a.id,
                    to: b.id,
                    offer,
                    offer_count: 2,
                    request,
                    request_count: 2,
                });
            }
        }
    }
    None
}

impl Simulation {
    fn bilateral_trade_parties(
        &self,
        actor: u64,
        target: u64,
    ) -> Result<(usize, usize, u64), BilateralTradeRejection> {
        use BilateralTradeRejection as R;
        if !self.bilateral_contact(actor, target) {
            return Err(R::NotContactable);
        }
        if self.relations.status(actor, target) == RelationStatus::Hostile {
            return Err(R::Hostile);
        }
        let a = self
            .tribes
            .iter()
            .position(|t| t.id == actor)
            .ok_or(R::NotContactable)?;
        let b = self
            .tribes
            .iter()
            .position(|t| t.id == target)
            .ok_or(R::NotContactable)?;
        let civ = self.civilization.as_ref().ok_or(R::NotContactable)?;
        let mut ready_tick = self.tick;
        for id in [actor, target] {
            let last = civ.cultures[&id].last_model_decision;
            if last != 0 && self.tick.saturating_sub(last) < CIVIC_PERIOD {
                ready_tick = ready_tick.max(last.checked_add(CIVIC_PERIOD).ok_or(R::Cooldown)?);
            }
        }
        Ok((a, b, ready_tick))
    }

    fn bilateral_trade_stocks(
        a: &Tribe,
        b: &Tribe,
        residents: &[Resident],
        terms: BilateralTradeTerms,
    ) -> Result<(Stock, Stock), BilateralTradeRejection> {
        use BilateralTradeRejection as R;
        if ![2, 5, 10].contains(&terms.offer_count) || ![2, 5, 10].contains(&terms.request_count) {
            return Err(R::Economy(EconomyRejection::InvalidQuantity));
        }
        let stocks = economy::check_trade(
            a,
            b,
            residents,
            (terms.offer, terms.offer_count),
            (terms.request, terms.request_count),
        )
        .map_err(R::Economy)?;
        let surplus = |t: &Tribe, offer, request, count| {
            t.economy.stock.count(offer)
                >= t.economy
                    .stock
                    .count(request)
                    .saturating_add(u32::from(count))
        };
        if !surplus(a, terms.offer, terms.request, terms.offer_count)
            || !surplus(b, terms.request, terms.offer, terms.request_count)
        {
            return Err(R::NotComplementary);
        }
        Ok(stocks)
    }

    /// Pure current exact-pair legality. A cooldown is a lower bound, not a reserve.
    pub fn bilateral_trade_readiness(
        &self,
        actor: u64,
        target: u64,
        terms: BilateralTradeTerms,
    ) -> BilateralTradeReadiness {
        use BilateralTradeReadiness::*;
        let (a, b, ready_tick) = match self.bilateral_trade_parties(actor, target) {
            Ok(v) => v,
            Err(reason) => return Rejected { reason },
        };
        match Self::bilateral_trade_stocks(
            &self.tribes[a],
            &self.tribes[b],
            &self.residents(),
            terms,
        ) {
            Err(reason) => Rejected { reason },
            Ok(_) if ready_tick > self.tick => CoolingDown { ready_tick },
            Ok(_) => Ready,
        }
    }

    /// A closed, bounded list of genuinely complementary legal exchanges.
    pub fn bilateral_trade_candidates(&self, actor: u64, target: u64) -> Vec<BilateralTradeTerms> {
        let Ok((a, b, _)) = self.bilateral_trade_parties(actor, target) else {
            return Vec::new();
        };
        let residents = self.residents();
        let items = [
            Commodity::Food,
            Commodity::Wood,
            Commodity::Stone,
            Commodity::Planks,
        ];
        let mut result = Vec::new();
        for (offer_count, request_count) in [
            (2, 2),
            (5, 5),
            (10, 10),
            (10, 5),
            (5, 10),
            (2, 5),
            (5, 2),
            (2, 10),
            (10, 2),
        ] {
            for offer in items {
                for request in items {
                    if offer == request {
                        continue;
                    }
                    let terms = BilateralTradeTerms {
                        offer,
                        offer_count,
                        request,
                        request_count,
                    };
                    if Self::bilateral_trade_stocks(
                        &self.tribes[a],
                        &self.tribes[b],
                        &residents,
                        terms,
                    )
                    .is_ok()
                    {
                        result.push(terms);
                        if result.len() == 8 {
                            return result;
                        }
                    }
                }
            }
        }
        result
    }

    /// Both stocks are calculated before either is written. No queued or
    /// alternate-target path; host owns exact consent and ticket validity.
    pub fn settle_bilateral_trade(
        &mut self,
        actor: u64,
        target: u64,
        terms: BilateralTradeTerms,
    ) -> Result<Event, BilateralTradeRejection> {
        let (a, b, ready_tick) = self.bilateral_trade_parties(actor, target)?;
        let (sa, sb) = Self::bilateral_trade_stocks(
            &self.tribes[a],
            &self.tribes[b],
            &self.residents(),
            terms,
        )?;
        if ready_tick > self.tick {
            return Err(BilateralTradeRejection::Cooldown);
        }
        self.tribes[a].economy.stock = sa;
        self.tribes[b].economy.stock = sb;
        let civ = self.civilization.as_mut().expect("validated civilization");
        for id in [actor, target] {
            let culture = civ.cultures.get_mut(&id).expect("validated culture");
            culture.last_decision = self.tick;
            culture.last_model_decision = self.tick;
        }
        civ.record(Story {
            tick: self.tick,
            actor,
            target,
            scope: Scope::Tribe,
            action: StoryAction::Trade,
            model: true,
            amount: i32::from(terms.offer_count),
        });
        Ok(Event {
            tick: self.tick,
            kind: EventKind::Economy {
                event: EconomyEvent::Traded {
                    from: actor,
                    to: target,
                    offer: terms.offer,
                    offer_count: terms.offer_count,
                    request: terms.request,
                    request_count: terms.request_count,
                },
            },
        })
    }

    /// Exact current relation evidence; avoids cloning the entire table.
    pub fn relation_record(&self, actor: u64, peer: u64) -> Option<Relation> {
        self.relations.record(actor, peer)
    }

    /// The host may offer a meeting only between living, contactable
    /// civilizations. This answers a read-only eligibility question.
    pub fn bilateral_contact(&self, actor: u64, peer: u64) -> bool {
        let Some(civ) = self.civilization.as_ref() else {
            return false;
        };
        if actor == peer || actor == 0 || peer == 0 {
            return false;
        }
        let Some(a) = self.tribes.iter().find(|t| t.id == actor) else {
            return false;
        };
        let Some(b) = self.tribes.iter().find(|t| t.id == peer) else {
            return false;
        };
        if !civ.cultures.contains_key(&actor)
            || !civ.cultures.contains_key(&peer)
            || distance(a.x, a.y, b.x, b.y) > MEETING_CONTACT_RANGE
        {
            return false;
        }
        let mut alive = [false, false];
        for (_, resident) in self.world.query::<&Resident>().iter() {
            if resident.health == 0 {
                continue;
            }
            if resident.tribe_id == Some(actor) {
                alive[0] = true;
            }
            if resident.tribe_id == Some(peer) {
                alive[1] = true;
            }
            if alive == [true, true] {
                return true;
            }
        }
        false
    }

    /// Native legality shared by preview and settlement. A ready tick is only
    /// a lower bound while the current pair and all rules remain unchanged.
    pub fn bilateral_agreement_readiness(
        &self,
        actor: u64,
        target: u64,
        agreement: BilateralAgreement,
    ) -> BilateralReadiness {
        use BilateralReadiness::*;
        let reject = |reason| Rejected { reason };
        if actor == target {
            return reject(DiplomaticRejection::SameTribe);
        }
        if !self.tribes.iter().any(|t| t.id == actor) || !self.tribes.iter().any(|t| t.id == target)
        {
            return reject(DiplomaticRejection::UnknownTribe);
        }
        let mut alive = [false; 2];
        for (_, resident) in self.world.query::<&Resident>().iter() {
            if resident.health > 0 {
                alive[0] |= resident.tribe_id == Some(actor);
                alive[1] |= resident.tribe_id == Some(target);
                if alive == [true; 2] {
                    break;
                }
            }
        }
        if alive != [true; 2] {
            return reject(DiplomaticRejection::Extinct);
        }
        if !self.bilateral_contact(actor, target) {
            return reject(DiplomaticRejection::InvalidTransition);
        }
        let c = self
            .civilization
            .as_ref()
            .expect("contact validates civilization");
        let mut ready_tick = self.tick;
        for id in [actor, target] {
            let last = c.cultures[&id].last_model_decision;
            if last != 0 && self.tick.saturating_sub(last) < CIVIC_PERIOD {
                let Some(next) = last.checked_add(CIVIC_PERIOD) else {
                    return reject(DiplomaticRejection::Cooldown);
                };
                ready_tick = ready_tick.max(next);
            }
        }
        if let Some(relation) = self.relation_record(actor, target) {
            ready_tick = ready_tick.max(relation.cooldown_until);
        }
        let action = DiplomaticAction {
            actor,
            target,
            kind: agreement.kind(),
        };
        // Check transition and table capacity at the earliest eligible time,
        // so a permanent denial cannot be mislabelled as a temporary wait.
        match self.relations.allows(action, ready_tick) {
            Err(reason) => reject(reason),
            Ok(_) if ready_tick > self.tick => CoolingDown { ready_tick },
            Ok(_) => Ready,
        }
    }

    /// Apply only the exact, host-authorized mutual pact or peace. The host
    /// owns session/ticket/consent validation and must call this at the current
    /// simulation boundary, never via an untrusted model or serialized queue.
    /// The native relation and culture rules remain the only state authority.
    pub fn settle_bilateral_agreement(
        &mut self,
        actor: u64,
        target: u64,
        agreement: BilateralAgreement,
    ) -> Event {
        let action = DiplomaticAction {
            actor,
            target,
            kind: agreement.kind(),
        };
        let rejected = |reason| Event {
            tick: self.tick,
            kind: EventKind::Diplomacy {
                event: DiplomaticEvent::Rejected {
                    action,
                    origin: DiplomaticOrigin::Model,
                    reason,
                },
            },
        };
        match self.bilateral_agreement_readiness(actor, target, agreement) {
            BilateralReadiness::Ready => {}
            BilateralReadiness::CoolingDown { .. } => {
                return rejected(DiplomaticRejection::Cooldown);
            }
            BilateralReadiness::Rejected { reason } => return rejected(reason),
        }
        self.apply_diplomatic_transition(
            action,
            DiplomaticOrigin::Model,
            DiplomaticIntentTrigger::Civic,
            DiplomaticOrigin::Model,
        )
    }

    /// Sole autonomous state transition, reached after a validated agenda
    /// decision (or the existing host-authorized formal bilateral agreement).
    pub(crate) fn apply_diplomatic_transition(
        &mut self,
        action: DiplomaticAction,
        origin: DiplomaticOrigin,
        trigger: DiplomaticIntentTrigger,
        initiator_origin: DiplomaticOrigin,
    ) -> Event {
        let rejected = |reason| Event {
            tick: self.tick,
            kind: EventKind::Diplomacy {
                event: DiplomaticEvent::Rejected {
                    action,
                    origin,
                    reason,
                },
            },
        };
        let residents = self.residents();
        if !self.diplomacy_actor_ready(action, initiator_origin)
            || !self.diplomacy_executor_ready(action, origin)
        {
            return rejected(DiplomaticRejection::Cooldown);
        }
        if trigger == DiplomaticIntentTrigger::FoodDispute
            && [initiator_origin, origin].into_iter().any(|source| {
                !self
                    .food_dispute_quote_for(action.actor, source == DiplomaticOrigin::Model)
                    .is_some_and(|q| q.eligible && q.target == Some(action.target))
            })
        {
            return rejected(DiplomaticRejection::InvalidTransition);
        }
        let event = self.relations.decide(
            &self.tribes,
            |t| living(&residents, t),
            action,
            self.tick,
            origin,
        );
        if matches!(event, DiplomaticEvent::Changed { .. }) {
            if let Some(c) = self.civilization.as_mut() {
                let agreement = matches!(action.kind, DiplomaticKind::Pact | DiplomaticKind::Peace);
                let ids = if agreement {
                    vec![action.actor, action.target]
                } else {
                    vec![action.actor]
                };
                for id in ids {
                    let culture = c.cultures.get_mut(&id).expect("validated culture");
                    if action.kind == DiplomaticKind::Peace
                        && !self
                            .relations
                            .hostile_pairs()
                            .any(|(a, b)| a == id || b == id)
                    {
                        culture.stance = BattleStance::Peaceful;
                    }
                    if !agreement {
                        culture.stance = BattleStance::Defending;
                    }
                    culture.last_decision = self.tick;
                    if origin == DiplomaticOrigin::Model {
                        culture.last_model_decision = self.tick;
                    }
                    culture.legitimacy = if agreement {
                        culture.legitimacy.saturating_add(5).min(100)
                    } else {
                        culture.legitimacy.saturating_sub(15)
                    };
                }
                let story = if trigger == DiplomaticIntentTrigger::FoodDispute {
                    c.disputes.start(
                        self.tick,
                        action.actor,
                        action.target,
                        origin == DiplomaticOrigin::Model,
                    );
                    StoryAction::FoodDisputeStarted
                } else {
                    match action.kind {
                        DiplomaticKind::Pact => StoryAction::Pact,
                        DiplomaticKind::Peace => StoryAction::Peace,
                        DiplomaticKind::Betray => StoryAction::Betray,
                        DiplomaticKind::DeclareWar => StoryAction::DeclareWar,
                    }
                };
                c.record(Story {
                    tick: self.tick,
                    actor: action.actor,
                    target: action.target,
                    scope: Scope::Tribe,
                    action: story,
                    model: origin == DiplomaticOrigin::Model,
                    amount: 0,
                });
            }
        }
        Event {
            tick: self.tick,
            kind: EventKind::Diplomacy { event },
        }
    }

    pub fn settle_food_dispute_target(
        &mut self,
        actor: u64,
        expected_target: u64,
    ) -> Option<Vec<Event>> {
        if !self
            .food_dispute_quote(actor)
            .is_some_and(|q| q.eligible && q.target == Some(expected_target))
        {
            return None;
        }
        let mut kinds = Vec::new();
        self.civic_decision_scoped(
            actor,
            CivilizationChoice::FoodDispute,
            true,
            Some(expected_target),
            &mut kinds,
        )
        .then(|| {
            kinds
                .into_iter()
                .map(|kind| Event {
                    tick: self.tick,
                    kind,
                })
                .collect()
        })
    }

    pub fn civilization(&self) -> Option<&Civilization> {
        self.civilization.as_ref()
    }
    pub fn civilization_demo() -> Result<Self, String> {
        Self::civilization_demo_with_ecology(false)
    }

    pub fn playable_civilization_demo() -> Result<Self, String> {
        Self::civilization_demo_with_ecology(true)
    }

    fn civilization_demo_with_ecology(richer: bool) -> Result<Self, String> {
        let mut s = Self::scenario_base(971, 80, 64, richer)?;
        // Connected fictional playfield keeps village encounters observable.
        for operation in [
            EditOperation::SetTerrain(Terrain::Grassland),
            EditOperation::SetElevation(1),
        ] {
            s.edit(MapEdit {
                area: EditArea::Rectangle(Rect {
                    x0: 13,
                    y0: 15,
                    x1: 47,
                    y1: 48,
                }),
                operation,
            })
            .map_err(|_| "playfield")?;
        }
        Self::start_civilization(
            s,
            &[
                (Species::Human, 12, 20, 22),
                (Species::Elf, 12, 40, 22),
                (Species::Dwarf, 12, 30, 41),
            ],
            richer,
        )
    }

    pub(crate) fn start_civilization(
        mut s: Self,
        camps: &[(Species, u16, u32, u32)],
        richer: bool,
    ) -> Result<Self, String> {
        for &(species, count, x, y) in camps {
            for operation in [
                EditOperation::SetTerrain(Terrain::Grassland),
                EditOperation::SetElevation(1),
            ] {
                s.edit(MapEdit {
                    area: EditArea::Rectangle(Rect {
                        x0: x - 7,
                        y0: y - 7,
                        x1: x + 7,
                        y1: y + 7,
                    }),
                    operation,
                })
                .map_err(|_| "terrain")?;
            }
            if !richer {
                for dy in [-4i32, -2, 2, 4] {
                    for dx in [-4i32, -2, 2, 4] {
                        s.edit(MapEdit {
                            area: EditArea::Brush {
                                x: (x as i32 + dx) as u32,
                                y: (y as i32 + dy) as u32,
                                radius: 0,
                            },
                            operation: EditOperation::SetDeposit(Some(Deposit {
                                resource: Resource::Food,
                                amount: 120,
                            })),
                        })
                        .map_err(|_| "food")?;
                    }
                }
            }
            for (dx, dy, res) in [
                (-1i32, -3i32, Resource::Wood),
                (1, 3, Resource::Stone),
                (3, -1, Resource::Wood),
                (-3, 1, Resource::Stone),
            ] {
                s.edit(MapEdit {
                    area: EditArea::Brush {
                        x: (x as i32 + dx) as u32,
                        y: (y as i32 + dy) as u32,
                        radius: 0,
                    },
                    operation: EditOperation::SetDeposit(Some(Deposit {
                        resource: res,
                        amount: 96,
                    })),
                })
                .map_err(|_| "material")?;
            }
            s.queue(Command::FoundTribe {
                species,
                count,
                x,
                y,
            })?;
        }
        if richer && !s.enable_richer_ecology() {
            return Err("richer ecology initialization".into());
        }
        s.step();
        if s.tribes.len() != 3 {
            return Err("three villages required".into());
        }
        // Established hamlets have real, paid-for structures from which
        // villagers can trade and elect how to found a nation.
        for tribe in &mut s.tribes {
            tribe.economy.stock.food = 6;
            tribe.economy.stock.wood = if tribe.id == 1 { 20 } else { 12 };
            tribe.economy.stock.stone = if tribe.id == 3 { 19 } else { 10 };
        }
        // Start with physical settlements and warehouses; all placements use
        // the same footprint and material checks as normal construction.
        let mut residents = s.residents();
        for i in 0..s.tribes.len() {
            let id = s.tribes[i].id;
            let (x, y) = (s.tribes[i].x, s.tribes[i].y);
            for building in [Building::Settlement, Building::Warehouse] {
                let mut success = false;
                let mut worker_site = None;
                let mut rejected = std::collections::BTreeMap::<String, usize>::new();
                // Keep historical placements where the old compact search
                // succeeds. Richer natural deposits can occupy all 16 anchors;
                // continue through bounded, individually validated nearby land.
                let mut anchors: Vec<_> = (-2i32..=1)
                    .flat_map(|dy| (-2i32..=1).map(move |dx| (dx, dy)))
                    .collect();
                anchors.extend(
                    (-5i32..=4)
                        .flat_map(|dy| (-5i32..=4).map(move |dx| (dx, dy)))
                        .filter(|(dx, dy)| !((-2..=1).contains(dx) && (-2..=1).contains(dy))),
                );
                'plots: for (dx, dy) in anchors {
                    let action = TribeAction::BuildAt {
                        tribe_id: id,
                        building,
                        x: (x as i32 + dx) as u32,
                        y: (y as i32 + dy) as u32,
                    };
                    let event = economy::apply(&mut s.map, &mut s.tribes, &residents, action);
                    if let EconomyEvent::Rejected { reason, .. } = event {
                        if reason == crate::EconomyRejection::NoWorker && worker_site.is_none() {
                            worker_site = Some(((x as i32 + dx) as u32, (y as i32 + dy) as u32));
                        }
                        *rejected.entry(format!("{reason:?}")).or_default() += 1;
                    } else {
                        success = true;
                        break 'plots;
                    }
                }
                if !success {
                    // This world is still staged and unpublished. If genuinely
                    // legal ground exists but no founder spawned close enough,
                    // choose that founder's initial work position. Re-run the
                    // same native placement and material check.
                    if let Some((xx, yy)) = worker_site {
                        if let Some(worker) = residents
                            .iter_mut()
                            .filter(|r| {
                                r.tribe_id == Some(id)
                                    && r.health > 0
                                    && r.energy > 10
                                    && r.hunger < 90
                            })
                            .min_by_key(|r| (r.x.abs_diff(xx) + r.y.abs_diff(yy), r.id))
                        {
                            worker.x = xx;
                            worker.y = yy;
                            worker.nav = crate::Navigation::default();
                            for (_, actual) in s.world.query::<&mut Resident>().iter() {
                                if actual.id == worker.id {
                                    actual.x = xx;
                                    actual.y = yy;
                                    actual.nav = crate::Navigation::default();
                                    break;
                                }
                            }
                            let event = economy::apply(
                                &mut s.map,
                                &mut s.tribes,
                                &residents,
                                TribeAction::BuildAt {
                                    tribe_id: id,
                                    building,
                                    x: xx,
                                    y: yy,
                                },
                            );
                            success = !matches!(event, EconomyEvent::Rejected { .. });
                        }
                    }
                }
                if !success {
                    return Err(format!(
                        "no starting plot for village {id} building {building:?}: {rejected:?}"
                    ));
                }
            }
        }
        for (_, r) in s.world.query::<&mut Resident>().iter() {
            r.age_ticks = r.species.adulthood_ticks() + ((r.id * 7) % 60) as u32;
            r.food = 6;
        }
        let mut c = Civilization::default();
        c.sync(&s.residents(), &s.tribes, s.tick, s.seed, &[]);
        c.cultures.get_mut(&2).unwrap().faith = Faith::Exchange;
        c.cultures.get_mut(&3).unwrap().faith = Faith::Sovereignty;
        s.civilization = Some(c);
        s.combat_enabled = true;
        Self::restore(s.snapshot())
    }
    pub(crate) fn social_action_available(&self, id: u64, choice: SocialChoice, tick: u64) -> bool {
        if !matches!(choice, SocialChoice::Guard | SocialChoice::Flee) {
            return self.social_target_at(id, choice, tick).is_some();
        }
        if !self.combat_enabled && matches!(choice, SocialChoice::Guard | SocialChoice::Flee) {
            return false;
        }
        let Some(c) = &self.civilization else {
            return false;
        };
        let mut query = self.world.query::<&Resident>();
        let Some((_, actor)) = query.iter().find(|(_, r)| r.id == id) else {
            return false;
        };
        if !c.social_actor_ready(actor, tick, true) {
            return false;
        }
        c.social_guard_available(actor, choice)
    }

    fn social_target_at(&self, id: u64, choice: SocialChoice, tick: u64) -> Option<u64> {
        if matches!(choice, SocialChoice::Guard | SocialChoice::Flee) {
            return None;
        }
        let c = self.civilization.as_ref()?;
        let mut query = self.world.query::<&Resident>();
        let (_, actor) = query.iter().find(|(_, r)| r.id == id)?;
        if !c.social_actor_ready(actor, tick, true) {
            return None;
        }
        c.social_target(
            actor,
            self.world
                .query::<&Resident>()
                .iter()
                .map(|(_, r)| (r.id, r)),
            choice,
        )
    }

    /// Host-selected exact directed social target, not a model-supplied ID.
    /// The snapshot may change while a response is pending; never retarget it.
    pub fn social_expected_target(&self, id: u64, choice: SocialChoice) -> Option<u64> {
        self.social_target_at(id, choice, self.tick)
    }

    /// Session-only synchronous settlement; successful social actions retain
    /// their actual native Story receipt. Native social actions emit no separate
    /// EventKind, so Some(empty) means a real Story was applied, not a fake event.
    pub fn settle_social_target(
        &mut self,
        id: u64,
        choice: SocialChoice,
        expected: u64,
    ) -> Option<Vec<Event>> {
        if expected == 0 || self.social_expected_target(id, choice) != Some(expected) {
            return None;
        }
        self.social_decision_scoped(id, choice, true, Some(expected))
            .then(Vec::new)
    }

    pub(crate) fn social_decision(&mut self, id: u64, choice: SocialChoice, model: bool) -> bool {
        self.social_decision_scoped(id, choice, model, None)
    }

    fn social_decision_scoped(
        &mut self,
        id: u64,
        choice: SocialChoice,
        model: bool,
        expected_target: Option<u64>,
    ) -> bool {
        if !self.combat_enabled && matches!(choice, SocialChoice::Guard | SocialChoice::Flee) {
            return false;
        }
        let Some(c) = self.civilization.as_mut() else {
            return false;
        };
        let mut r: Vec<_> = self
            .world
            .query::<&Resident>()
            .iter()
            // Exact-target settlement already selected against the entire live
            // world synchronously, with exclusive &mut access. Only these two
            // resident records can be affected by the native social action.
            .filter(|(_, r)| expected_target.is_none_or(|target| r.id == id || r.id == target))
            .map(|(h, r)| (h, r.clone()))
            .collect();
        r.sort_unstable_by_key(|(_, r)| r.id);
        let mut people: Vec<_> = r.iter().map(|(_, r)| r.clone()).collect();
        if !c.social(&mut people, self.tick, id, choice, model, expected_target) {
            return false;
        }
        for ((h, _), person) in r.into_iter().zip(people) {
            *self.world.get::<&mut Resident>(h).expect("living resident") = person;
        }
        true
    }
    fn civic_actor_ready(
        &self,
        id: u64,
        choice: CivilizationChoice,
        model: bool,
        tick: u64,
        residents: &[Resident],
    ) -> bool {
        if !self.combat_enabled
            && matches!(
                choice,
                CivilizationChoice::DeclareWar
                    | CivilizationChoice::Defend
                    | CivilizationChoice::Withdraw
                    | CivilizationChoice::FoodDispute
            )
        {
            return false;
        }
        let Some(culture) = self.civilization.as_ref().and_then(|c| c.cultures.get(&id)) else {
            return false;
        };
        let last = if model {
            culture.last_model_decision
        } else {
            culture.last_decision
        };
        living(residents, id) && (last == 0 || tick.saturating_sub(last) >= CIVIC_PERIOD)
    }

    pub(crate) fn civic_action_available(
        &self,
        id: u64,
        choice: CivilizationChoice,
        tick: u64,
    ) -> bool {
        if directed_civic(choice) {
            return self.civic_expected_target(id, choice).is_some();
        }
        if choice == CivilizationChoice::FoodDispute {
            return false;
        }
        let residents = self.residents();
        if !self.civic_actor_ready(id, choice, true, tick, &residents) {
            return false;
        }
        let culture = &self
            .civilization
            .as_ref()
            .expect("validated civilization")
            .cultures[&id];
        match choice {
            CivilizationChoice::Faith => true,
            CivilizationChoice::FoundNation => economy::model_economy_available(
                &self.map,
                &self.tribes,
                &residents,
                TribeAction::FoundNation { tribe_id: id },
            ),
            CivilizationChoice::Defend | CivilizationChoice::Withdraw => {
                let withdraw = choice == CivilizationChoice::Withdraw;
                let desired = if withdraw {
                    BattleStance::Withdrawing
                } else {
                    BattleStance::Defending
                };
                let roster = residents
                    .iter()
                    .filter(|r| r.tribe_id == Some(id) && r.health > 0);
                let current = roster
                    .clone()
                    .filter(|r| r.combat_duty == CombatDuty::Guard)
                    .count();
                let max_guards = (roster.clone().count() / 3).clamp(1, 4);
                culture.stance != desired
                    || roster
                        .into_iter()
                        .any(|r| civic_guard_change(r, withdraw, current, max_guards))
            }
            _ => false,
        }
    }

    /// Preview the same deterministic, fully eligible current target the
    /// ordinary model-directed policy would select. Host stores this value at
    /// dispatch; the model itself supplies neither IDs nor trade parameters.
    pub fn civic_expected_target(&self, id: u64, choice: CivilizationChoice) -> Option<u64> {
        if !directed_civic(choice) {
            return None;
        }
        let residents = self.residents();
        if !self.civic_actor_ready(id, choice, true, self.tick, &residents) {
            return None;
        }
        let source = self.tribes.iter().find(|t| t.id == id)?;
        civic_peers(&self.tribes, &residents, id)
            .into_iter()
            .find(|&target| {
                let status = self.relations.status(id, target);
                if choice == CivilizationChoice::Trade {
                    status != RelationStatus::Hostile
                        && self
                            .tribes
                            .iter()
                            .find(|t| t.id == target)
                            .is_some_and(|peer| {
                                civic_trade_order(source, peer, &residents).is_some()
                            })
                } else {
                    civic_diplomatic_kind(choice, status).is_some_and(|kind| {
                        self.diplomatic_candidate_available(
                            DiplomaticAction {
                                actor: id,
                                target,
                                kind,
                            },
                            DiplomaticOrigin::Model,
                            DiplomaticIntentTrigger::Civic,
                        )
                    })
                }
            })
    }

    /// Session-only host-authorized directed proposal. A changed candidate
    /// invalidates the response; even native selection is restricted to the
    /// exact peer. No serialized pending command can replay later.
    pub fn settle_civic_target(
        &mut self,
        id: u64,
        choice: CivilizationChoice,
        expected_target: u64,
    ) -> Option<Vec<Event>> {
        if expected_target == 0 || self.civic_expected_target(id, choice) != Some(expected_target) {
            return None;
        }
        let mut events = Vec::new();
        self.civic_decision_scoped(id, choice, true, Some(expected_target), &mut events)
            .then(|| {
                events
                    .into_iter()
                    .map(|kind| Event {
                        tick: self.tick,
                        kind,
                    })
                    .collect()
            })
    }

    pub(crate) fn civic_decision(
        &mut self,
        id: u64,
        choice: CivilizationChoice,
        model: bool,
        events: &mut Vec<EventKind>,
    ) -> bool {
        self.civic_decision_scoped(id, choice, model, None, events)
    }
    pub(crate) fn civic_decision_scoped(
        &mut self,
        id: u64,
        choice: CivilizationChoice,
        model: bool,
        expected_target: Option<u64>,
        events: &mut Vec<EventKind>,
    ) -> bool {
        let residents = self.residents();
        if !self.civic_actor_ready(id, choice, model, self.tick, &residents) {
            return false;
        }
        let origin = if model {
            DiplomaticOrigin::Model
        } else {
            DiplomaticOrigin::LocalRules
        };
        if relation_choice(choice) {
            for target in civic_peers(&self.tribes, &residents, id) {
                if expected_target.is_some_and(|t| t != target) {
                    continue;
                }
                let Some(kind) = civic_diplomatic_kind(choice, self.relations.status(id, target))
                else {
                    continue;
                };
                if let Some(event) = self.begin_diplomatic_intent(
                    DiplomaticAction {
                        actor: id,
                        target,
                        kind,
                    },
                    origin,
                    DiplomaticIntentTrigger::Civic,
                ) {
                    events.push(event);
                    return true;
                }
            }
            return false;
        }
        let quote = if choice == CivilizationChoice::FoodDispute {
            let Some(q) = self
                .food_dispute_quote_for(id, model)
                .filter(|q| q.eligible)
            else {
                return false;
            };
            Some(q)
        } else {
            None
        };
        if let Some(q) = quote {
            let target = q.target.expect("validated quote");
            if expected_target.is_some_and(|t| t != target) {
                return false;
            }
            if self.relations.status(id, target) == RelationStatus::Neutral {
                if let Some(event) = self.begin_diplomatic_intent(
                    DiplomaticAction {
                        actor: id,
                        target,
                        kind: DiplomaticKind::DeclareWar,
                    },
                    origin,
                    DiplomaticIntentTrigger::FoodDispute,
                ) {
                    events.push(event);
                    return true;
                }
                return false;
            }
        }
        let c = self.civilization.as_mut().expect("validated civilization");
        let culture = &c.cultures[&id];
        let mut others = civic_peers(&self.tribes, &residents, id);
        if let Some(target) = expected_target {
            others.retain(|other| *other == target);
        }
        let mut target = 0;
        let mut amount = 0;
        let action = match choice {
            CivilizationChoice::FoodDispute => {
                target = quote.and_then(|q| q.target).expect("validated quote");
                c.disputes.start(self.tick, id, target, model);
                StoryAction::FoodDisputeStarted
            }
            CivilizationChoice::Defend | CivilizationChoice::Withdraw => {
                let withdraw = choice == CivilizationChoice::Withdraw;
                let desired = if withdraw {
                    BattleStance::Withdrawing
                } else {
                    BattleStance::Defending
                };
                let mut roster: Vec<_> = residents
                    .iter()
                    .filter(|r| r.tribe_id == Some(id) && r.health > 0)
                    .collect();
                roster.sort_by_key(|r| r.id);
                let current = roster
                    .iter()
                    .filter(|r| r.combat_duty == CombatDuty::Guard)
                    .count();
                let max_guards = (roster.len() / 3).clamp(1, 4);
                let mut count = 0;
                for r in roster {
                    let change = civic_guard_change(r, withdraw, current + count, max_guards);
                    if change {
                        if let Some((_, p)) = self
                            .world
                            .query::<&mut Resident>()
                            .iter()
                            .find(|(_, p)| p.id == r.id)
                        {
                            p.combat_duty = if withdraw {
                                CombatDuty::Civilian
                            } else {
                                CombatDuty::Guard
                            };
                            if withdraw
                                && matches!(p.activity, Activity::Fighting | Activity::Withdrawing)
                            {
                                p.activity = Activity::Idle;
                                p.nav = Default::default();
                            }
                            count += 1;
                            events.push(EventKind::Combat {
                                event: CombatEvent::GuardAssigned {
                                    resident_id: r.id,
                                    enabled: !withdraw,
                                },
                            });
                        }
                    }
                }
                if count == 0 && culture.stance == desired {
                    return false;
                }
                c.cultures.get_mut(&id).unwrap().stance = desired;
                amount = count as i32;
                if withdraw {
                    StoryAction::Withdraw
                } else {
                    StoryAction::Defend
                }
            }
            CivilizationChoice::Faith => {
                let old = culture.faith;
                let next = match old {
                    Faith::Hearth => Faith::Exchange,
                    Faith::Exchange => Faith::Sovereignty,
                    Faith::Sovereignty => Faith::Hearth,
                };
                c.cultures.get_mut(&id).unwrap().faith = next;
                // Beliefs change the real political economic policy, where a nation exists.
                let policy = match next {
                    Faith::Hearth => NationPolicy::Subsistence,
                    Faith::Exchange => NationPolicy::Craft,
                    Faith::Sovereignty => NationPolicy::Territorial,
                };
                if self.tribes[(id - 1) as usize].economy.nation.is_some() {
                    let event = economy::apply(
                        &mut self.map,
                        &mut self.tribes,
                        &residents,
                        TribeAction::SetPolicy {
                            tribe_id: id,
                            policy,
                        },
                    );
                    if !matches!(event, EconomyEvent::Rejected { .. }) {
                        events.push(EventKind::Economy { event });
                    }
                }
                StoryAction::Faith
            }
            CivilizationChoice::FoundNation => {
                let event = economy::apply(
                    &mut self.map,
                    &mut self.tribes,
                    &residents,
                    TribeAction::FoundNation { tribe_id: id },
                );
                if matches!(event, EconomyEvent::Rejected { .. }) {
                    return false;
                }
                events.push(EventKind::Economy { event });
                StoryAction::FoundNation
            }
            CivilizationChoice::Trade => {
                for other in others {
                    if self.relations.status(id, other) == RelationStatus::Hostile {
                        continue;
                    }
                    let a = &self.tribes[(id - 1) as usize];
                    let b = &self.tribes[(other - 1) as usize];
                    if let Some(order) = civic_trade_order(a, b, &residents) {
                        let event =
                            economy::apply(&mut self.map, &mut self.tribes, &residents, order);
                        if !matches!(event, EconomyEvent::Rejected { .. }) {
                            events.push(EventKind::Economy { event });
                            target = other;
                            amount = 2;
                            break;
                        }
                    }
                }
                if target == 0 {
                    return false;
                }
                StoryAction::Trade
            }
            _ => unreachable!("diplomatic choices require a deliberation"),
        };
        // A ceasefire releases both sides from the former conflict, but
        // preserves readiness while another hostile relation still exists.
        if action == StoryAction::Peace
            && target != 0
            && !self
                .relations
                .hostile_pairs()
                .any(|(a, b)| a == target || b == target)
        {
            if let Some(opponent) = c.cultures.get_mut(&target) {
                opponent.stance = BattleStance::Peaceful;
            }
        }
        let culture = c.cultures.get_mut(&id).unwrap();
        if matches!(
            action,
            StoryAction::DeclareWar | StoryAction::Betray | StoryAction::FoodDisputeStarted
        ) {
            culture.stance = BattleStance::Defending;
        }
        if action == StoryAction::Peace
            && !self
                .relations
                .hostile_pairs()
                .any(|(a, b)| a == id || b == id)
        {
            culture.stance = BattleStance::Peaceful;
        }
        culture.last_decision = self.tick;
        if model {
            culture.last_model_decision = self.tick;
        }
        culture.legitimacy = if matches!(
            action,
            StoryAction::Betray | StoryAction::DeclareWar | StoryAction::FoodDisputeStarted
        ) {
            culture.legitimacy.saturating_sub(15)
        } else {
            culture.legitimacy.saturating_add(5).min(100)
        };
        c.record(Story {
            tick: self.tick,
            actor: id,
            target,
            scope: Scope::Tribe,
            action,
            model,
            amount,
        });
        true
    }
    pub(crate) fn civilization_step(&mut self, kinds: &mut Vec<EventKind>, external: &[u64]) {
        if self.civilization.is_none() {
            return;
        }
        let residents = self.residents();
        let Some(c) = self.civilization.as_mut() else {
            return;
        };
        c.sync(&residents, &self.tribes, self.tick, self.seed, kinds);
        if self.tick.is_multiple_of(20) {
            for (&id, culture) in &mut c.cultures {
                if !self
                    .relations
                    .hostile_pairs()
                    .any(|(a, b)| a == id || b == id)
                {
                    culture.morale = culture.morale.saturating_add(4).min(100);
                }
            }
        }
        // Stagger citizens by stable ID, and prioritize genuine needs/relationships.
        for r in &residents {
            if !self.tick.wrapping_add(r.id).is_multiple_of(SOCIAL_PERIOD) {
                continue;
            }
            let temperament = self.civilization.as_ref().unwrap().people[&r.id].temperament;
            let tribe_faith = r
                .tribe_id
                .and_then(|id| self.civilization.as_ref().unwrap().cultures.get(&id))
                .map(|c| c.faith);
            let hostile = r.tribe_id.is_some_and(|id| {
                self.relations
                    .hostile_pairs()
                    .any(|(a, b)| a == id || b == id)
            });
            if hostile
                && r.combat_duty == CombatDuty::Guard
                && r.health < 35
                && self.social_decision(r.id, SocialChoice::Flee, false)
            {
                continue;
            }
            let choices =
                if tribe_faith == Some(Faith::Hearth) || temperament == Temperament::Generous {
                    [
                        SocialChoice::Care,
                        SocialChoice::Court,
                        SocialChoice::Befriend,
                    ]
                } else if temperament == Temperament::Ambitious && r.hunger > 55 {
                    [
                        SocialChoice::Betray,
                        SocialChoice::Befriend,
                        SocialChoice::Care,
                    ]
                } else {
                    [
                        SocialChoice::Court,
                        SocialChoice::Befriend,
                        SocialChoice::Care,
                    ]
                };
            for choice in choices {
                if self.social_decision(r.id, choice, false) {
                    break;
                }
            }
        }
        let culture = self.civilization.as_ref().unwrap().cultures.clone();
        for (id, c) in culture {
            if !self.tick.wrapping_add(id * 17).is_multiple_of(CIVIC_PERIOD) {
                continue;
            }
            if !external.contains(&id)
                && c.faith == Faith::Sovereignty
                && self.food_dispute_quote_for(id, false).is_some_and(|q| {
                    q.eligible
                        && q.foodless_hungry >= 3
                        && u32::from(q.foodless_hungry) * 2 >= u32::from(q.living)
                        && q.shortfall >= 4
                })
                && self.civic_decision(id, CivilizationChoice::FoodDispute, false, kinds)
            {
                continue;
            }
            let hostile = self
                .relations
                .hostile_pairs()
                .any(|(a, b)| a == id || b == id);
            if hostile {
                // When morale has fallen, peace is preferable. While conflict
                // remains viable, protect the village with a bounded guard roster.
                let choices = if c.morale < 65 || c.stance == BattleStance::Withdrawing {
                    [CivilizationChoice::Peace, CivilizationChoice::Withdraw]
                } else {
                    [CivilizationChoice::Defend, CivilizationChoice::Peace]
                };
                if choices
                    .into_iter()
                    .any(|choice| self.civic_decision(id, choice, false, kinds))
                {
                    continue;
                }
            }
            let choices = match c.faith {
                Faith::Hearth => [
                    CivilizationChoice::Peace,
                    CivilizationChoice::Pact,
                    CivilizationChoice::Trade,
                    CivilizationChoice::FoundNation,
                    CivilizationChoice::Faith,
                ],
                Faith::Exchange => [
                    CivilizationChoice::Trade,
                    CivilizationChoice::FoundNation,
                    CivilizationChoice::Pact,
                    CivilizationChoice::Peace,
                    CivilizationChoice::Faith,
                ],
                Faith::Sovereignty => [
                    CivilizationChoice::FoundNation,
                    CivilizationChoice::Betray,
                    CivilizationChoice::Trade,
                    CivilizationChoice::Pact,
                    CivilizationChoice::Faith,
                ],
            };
            for choice in choices {
                if self.civic_decision(id, choice, false, kinds) {
                    break;
                }
            }
        }
    }
}

impl Civilization {
    pub(crate) fn record_battles(
        &mut self,
        tick: u64,
        residents: &[Resident],
        events: &[EventKind],
    ) {
        let mut moves = BTreeSet::new();
        let mut fallen = BTreeSet::new();
        let tribe = |id: u64| {
            residents
                .binary_search_by_key(&id, |r| r.id)
                .ok()
                .and_then(|i| residents[i].tribe_id)
                .unwrap_or(0)
        };
        for event in events {
            let EventKind::Combat { event } = event else {
                continue;
            };
            let (kind, actor, target, amount) = match *event {
                CombatEvent::Engaged {
                    attacker_id,
                    defender_id,
                    damage,
                } => {
                    fallen.insert(defender_id);
                    (BattleKind::Engaged, attacker_id, defender_id, damage)
                }
                CombatEvent::Withdrew { resident_id, .. } => {
                    (BattleKind::Withdrew, resident_id, 0, 0)
                }
                CombatEvent::Approached { resident_id, .. } => {
                    if !moves.insert(tribe(resident_id)) {
                        continue;
                    }
                    (BattleKind::Approached, resident_id, 0, 0)
                }
                _ => continue,
            };
            let actor_tribe = tribe(actor);
            let target_tribe = tribe(target);
            if actor_tribe == 0 {
                continue;
            }
            if kind == BattleKind::Engaged {
                if target_tribe == 0 {
                    continue;
                }
                if let Some(c) = self.cultures.get_mut(&target_tribe) {
                    c.morale = c.morale.saturating_sub(3);
                }
            }
            if kind == BattleKind::Withdrew {
                if let Some(c) = self.cultures.get_mut(&actor_tribe) {
                    c.morale = c.morale.saturating_sub(1);
                }
            }
            append(
                &mut self.battles,
                BattleRecord {
                    tick,
                    actor,
                    target,
                    actor_tribe,
                    target_tribe,
                    kind,
                    amount,
                },
                128,
            );
        }
        for id in fallen {
            let actor_tribe = tribe(id);
            if actor_tribe != 0
                && residents
                    .binary_search_by_key(&id, |r| r.id)
                    .ok()
                    .is_some_and(|i| residents[i].health == 0)
            {
                if let Some(c) = self.cultures.get_mut(&actor_tribe) {
                    c.morale = c.morale.saturating_sub(8);
                }
                append(
                    &mut self.battles,
                    BattleRecord {
                        tick,
                        actor: id,
                        target: 0,
                        actor_tribe,
                        target_tribe: 0,
                        kind: BattleKind::Fallen,
                        amount: 0,
                    },
                    128,
                );
            }
        }
    }
}
