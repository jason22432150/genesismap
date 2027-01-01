//! Local deterministic diplomacy for fictional tribes. External models cannot
//! submit any of these actions. All pair identity is normalized.
use crate::{NationPolicy, Resident, Tribe};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

pub const DIPLOMACY_COOLDOWN: u64 = 60;
const LOCAL_INTERVAL: u64 = 40;
const MAX_LOCAL_CANDIDATES: usize = 16;
const MAX_RELATIONS: usize = 4_096;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RelationStatus {
    Neutral,
    Allied,
    Hostile,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Relation {
    pub a: u64,
    pub b: u64,
    pub status: RelationStatus,
    pub cooldown_until: u64,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DiplomaticKind {
    Pact,
    DeclareWar,
    Betray,
    Peace,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DiplomaticAction {
    pub actor: u64,
    pub target: u64,
    pub kind: DiplomaticKind,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DiplomaticOrigin {
    Model,
    Manual,
    LocalRules,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DiplomaticRejection {
    SameTribe,
    UnknownTribe,
    Extinct,
    Cooldown,
    InvalidTransition,
    RelationLimit,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum DiplomaticEvent {
    Changed {
        action: DiplomaticAction,
        origin: DiplomaticOrigin,
        from: RelationStatus,
        to: RelationStatus,
        cooldown_until: u64,
    },
    Rejected {
        action: DiplomaticAction,
        origin: DiplomaticOrigin,
        reason: DiplomaticRejection,
    },
}

#[derive(Default)]
pub(crate) struct Relations(BTreeMap<(u64, u64), Relation>);

fn pair(a: u64, b: u64) -> (u64, u64) {
    (a.min(b), a.max(b))
}

impl Relations {
    pub(crate) fn record(&self, a: u64, b: u64) -> Option<Relation> {
        self.0.get(&pair(a, b)).copied()
    }

    pub(crate) fn restore(
        relations: Vec<Relation>,
        tribes: &[Tribe],
        tick: u64,
    ) -> Result<Self, String> {
        if relations.len() > MAX_RELATIONS {
            return Err("relation table exceeds limit".into());
        }
        let mut out = Self::default();
        let mut previous = None;
        for relation in relations {
            let key = (relation.a, relation.b);
            if relation.a == 0
                || relation.a >= relation.b
                || relation.b > tribes.len() as u64
                || relation.cooldown_until == 0
                || relation.cooldown_until > tick.saturating_add(DIPLOMACY_COOLDOWN)
                || previous.is_some_and(|old| old >= key)
            {
                return Err("invalid or unordered relation".into());
            }
            previous = Some(key);
            out.0.insert(key, relation);
        }
        Ok(out)
    }
    pub(crate) fn all(&self) -> Vec<Relation> {
        self.0.values().copied().collect()
    }
    pub(crate) fn status(&self, a: u64, b: u64) -> RelationStatus {
        self.0
            .get(&pair(a, b))
            .map_or(RelationStatus::Neutral, |r| r.status)
    }
    pub(crate) fn hostile_pairs(&self) -> impl Iterator<Item = (u64, u64)> + '_ {
        self.0
            .iter()
            .filter_map(|(&key, r)| (r.status == RelationStatus::Hostile).then_some(key))
    }
    pub(crate) fn allows(
        &self,
        action: DiplomaticAction,
        tick: u64,
    ) -> Result<(RelationStatus, RelationStatus), DiplomaticRejection> {
        let key = pair(action.actor, action.target);
        if !self.0.contains_key(&key) && self.0.len() >= MAX_RELATIONS {
            return Err(DiplomaticRejection::RelationLimit);
        }
        if self.0.get(&key).is_some_and(|r| tick < r.cooldown_until) {
            return Err(DiplomaticRejection::Cooldown);
        }
        let from = self.status(action.actor, action.target);
        let to = match (from, action.kind) {
            (RelationStatus::Neutral, DiplomaticKind::Pact) => RelationStatus::Allied,
            (RelationStatus::Neutral, DiplomaticKind::DeclareWar)
            | (RelationStatus::Allied, DiplomaticKind::Betray) => RelationStatus::Hostile,
            (RelationStatus::Hostile, DiplomaticKind::Peace) => RelationStatus::Neutral,
            _ => return Err(DiplomaticRejection::InvalidTransition),
        };
        Ok((from, to))
    }
    fn change(
        &mut self,
        action: DiplomaticAction,
        tick: u64,
        origin: DiplomaticOrigin,
    ) -> DiplomaticEvent {
        match self.allows(action, tick) {
            Ok((from, to)) => {
                let (a, b) = pair(action.actor, action.target);
                let cooldown_until = tick.saturating_add(DIPLOMACY_COOLDOWN);
                self.0.insert(
                    (a, b),
                    Relation {
                        a,
                        b,
                        status: to,
                        cooldown_until,
                    },
                );
                DiplomaticEvent::Changed {
                    action,
                    origin,
                    from,
                    to,
                    cooldown_until,
                }
            }
            Err(reason) => DiplomaticEvent::Rejected {
                action,
                origin,
                reason,
            },
        }
    }
    pub(crate) fn manual(
        &mut self,
        tribes: &[Tribe],
        living: impl Fn(u64) -> bool,
        action: DiplomaticAction,
        tick: u64,
    ) -> DiplomaticEvent {
        self.decide(tribes, living, action, tick, DiplomaticOrigin::Manual)
    }
    pub(crate) fn decide(
        &mut self,
        tribes: &[Tribe],
        living: impl Fn(u64) -> bool,
        action: DiplomaticAction,
        tick: u64,
        origin: DiplomaticOrigin,
    ) -> DiplomaticEvent {
        let known = |id: u64| id != 0 && id <= tribes.len() as u64;
        let rejection = if action.actor == action.target {
            Some(DiplomaticRejection::SameTribe)
        } else if !known(action.actor) || !known(action.target) {
            Some(DiplomaticRejection::UnknownTribe)
        } else if !living(action.actor) || !living(action.target) {
            Some(DiplomaticRejection::Extinct)
        } else {
            None
        };
        if let Some(reason) = rejection {
            return DiplomaticEvent::Rejected {
                action,
                origin,
                reason,
            };
        }
        self.change(action, tick, origin)
    }

    pub(crate) fn local(
        &mut self,
        tribes: &[Tribe],
        residents: &[Resident],
        tick: u64,
    ) -> Option<DiplomaticEvent> {
        if !tick.is_multiple_of(LOCAL_INTERVAL) {
            return None;
        }
        let living: BTreeSet<_> = residents
            .iter()
            .filter(|r| r.health > 0)
            .filter_map(|r| r.tribe_id)
            .collect();
        let nations: Vec<_> = tribes
            .iter()
            .filter_map(|tribe| {
                tribe
                    .economy
                    .nation
                    .filter(|_| living.contains(&tribe.id))
                    .map(|nation| (tribe.id, nation.policy))
            })
            .collect();
        if nations.len() < 2 {
            return None;
        }
        let epoch = tick / LOCAL_INTERVAL;
        let total = nations.len();
        let first = (epoch % total as u64) as usize;
        let stride = (epoch % (total as u64 - 1)) as usize + 1;
        for index in 0..total.min(MAX_LOCAL_CANDIDATES) {
            let (a, pa) = nations[(first + index) % total];
            let (b, pb) = nations[(first + index + stride) % total];
            let territorial = pa == NationPolicy::Territorial || pb == NationPolicy::Territorial;
            let (actor, target) = if pa == NationPolicy::Territorial {
                (a, b)
            } else if pb == NationPolicy::Territorial {
                (b, a)
            } else {
                pair(a, b)
            };
            let kind = match (self.status(a, b), territorial) {
                (RelationStatus::Neutral, false) => DiplomaticKind::Pact,
                (RelationStatus::Neutral, true) => DiplomaticKind::DeclareWar,
                (RelationStatus::Allied, true) => DiplomaticKind::Betray,
                (RelationStatus::Hostile, false) => DiplomaticKind::Peace,
                _ => continue,
            };
            let action = DiplomaticAction {
                actor,
                target,
                kind,
            };
            if self.allows(action, tick).is_ok() {
                return Some(self.change(action, tick, DiplomaticOrigin::LocalRules));
            }
        }
        None
    }
}
