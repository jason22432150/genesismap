//! Bounded fictional resource disputes. An intent creates no resources.
//! Only native game contact records provide evidence for abstract resolution.
use crate::{civilization::BattleStance, diplomacy::Relations, *};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

const DURATION: u64 = 100;
const COOLDOWN: u64 = 200;
const MAX_PENDING: usize = 16;
const MAX_HISTORY: usize = 64;
const MAX_CONTACTS: u32 = POPULATION_LIMIT as u32 * DURATION as u32;

pub(crate) struct DisputeFrame<'a> {
    pub tick: u64,
    pub tribes: &'a mut [Tribe],
    pub relations: &'a Relations,
    pub residents: &'a [Resident],
    pub events: &'a [EventKind],
    pub enabled: bool,
}
fn evidence(
    battles: &[crate::BattleRecord],
    i: &FoodDispute,
    end: u64,
) -> ([u32; 2], Option<u64>, bool) {
    let mut counts = [0u32; 2];
    let mut last = None;
    for b in battles
        .iter()
        .filter(|b| b.tick > i.started && b.tick <= end && b.kind == crate::BattleKind::Engaged)
    {
        let index = if (b.actor_tribe, b.target_tribe) == (i.actor, i.target) {
            0
        } else if (b.actor_tribe, b.target_tribe) == (i.target, i.actor) {
            1
        } else {
            continue;
        };
        counts[index] += 1;
        last = Some(b.tick);
    }
    (
        counts,
        last,
        battles.len() < 128 || battles.first().is_some_and(|b| b.tick <= i.started),
    )
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub struct FoodDisputeQuote {
    pub eligible: bool,
    pub reason: DisputeReason,
    pub target: Option<u64>,
    pub foodless_hungry: u16,
    pub living: u16,
    pub shortfall: u32,
    pub maximum_transfer: u8,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DisputeReason {
    Available,
    CombatDisabled,
    Extinct,
    NoShortage,
    NoHungry,
    NoRoom,
    NoTarget,
    Busy,
    Cooldown,
    Peace,
    Withdrawn,
    NoContact,
    NoAdvantage,
    EvidenceUnavailable,
    Resolved,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DisputeOutcome {
    Success,
    Failed,
    Cancelled,
    Expired,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct FoodDispute {
    pub actor: u64,
    pub target: u64,
    pub started: u64,
    pub expires: u64,
    pub model: bool,
    pub contacts: [u32; 2],
    pub last_evidence_tick: Option<u64>,
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct DisputeRecord {
    pub intent: FoodDispute,
    pub tick: u64,
    pub outcome: DisputeOutcome,
    pub reason: DisputeReason,
    pub stock_before: [u32; 2],
    pub stock_after: [u32; 2],
    pub transferred: u8,
}
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct FoodDisputes {
    pub pending: Vec<FoodDispute>,
    pub history: Vec<DisputeRecord>,
    pub cooldown_until: BTreeMap<u64, u64>,
}

#[derive(Clone, Copy)]
struct Pressure {
    living: u16,
    hungry: u16,
    shortfall: u32,
    room: u32,
}
fn pressure(tribes: &[Tribe], residents: &[Resident], actor: u64) -> Pressure {
    let own = &tribes[(actor - 1) as usize].economy;
    let mut living = 0;
    let mut hungry = 0;
    for r in residents
        .iter()
        .filter(|r| r.tribe_id == Some(actor) && r.health > 0)
    {
        living += 1;
        hungry += u16::from(r.hunger >= 70 && r.food == 0);
    }
    Pressure {
        living,
        hungry,
        shortfall: u32::from(living)
            .clamp(4, 12)
            .saturating_sub(own.stock.food),
        room: u64::from(own.capacity()).saturating_sub(own.stock.total()) as u32,
    }
}
impl Pressure {
    fn reason(self) -> DisputeReason {
        if self.living == 0 {
            DisputeReason::Extinct
        } else if self.shortfall == 0 {
            DisputeReason::NoShortage
        } else if self.hungry == 0 {
            DisputeReason::NoHungry
        } else if self.room == 0 {
            DisputeReason::NoRoom
        } else {
            DisputeReason::Available
        }
    }
    fn maximum(self, target: &Tribe) -> u8 {
        4u32.min(self.shortfall)
            .min(self.room)
            .min(target.economy.stock.food.saturating_sub(4)) as u8
    }
}
impl FoodDisputes {
    pub(crate) fn is_empty(&self) -> bool {
        self.pending.is_empty() && self.history.is_empty() && self.cooldown_until.is_empty()
    }
    fn busy(&self, id: u64) -> bool {
        self.pending.iter().any(|p| p.actor == id || p.target == id)
    }
    fn cooling(&self, id: u64, tick: u64) -> bool {
        self.cooldown_until.get(&id).is_some_and(|&end| tick < end)
    }
    pub(crate) fn quote(
        &self,
        world: &Simulation,
        actor: u64,
        residents: &[Resident],
        model: bool,
    ) -> FoodDisputeQuote {
        let p = pressure(&world.tribes, residents, actor);
        let mut reason = p.reason();
        if !world.combat_enabled {
            reason = DisputeReason::CombatDisabled;
        } else if self.busy(actor) || self.pending.len() >= MAX_PENDING {
            reason = DisputeReason::Busy;
        } else if self.cooling(actor, world.tick)
            || world
                .civilization
                .as_ref()
                .and_then(|c| c.cultures.get(&actor))
                .is_some_and(|c| {
                    let last = if model {
                        c.last_model_decision
                    } else {
                        c.last_decision
                    };
                    last != 0 && world.tick.saturating_sub(last) < crate::civilization::CIVIC_PERIOD
                })
        {
            reason = DisputeReason::Cooldown;
        }
        let mut target = None;
        let mut maximum = 0;
        if reason == DisputeReason::Available {
            let relations = world.relations.all();
            let own = &world.tribes[(actor - 1) as usize];
            let mut neighbours: Vec<_> = world.tribes.iter().filter(|t| t.id != actor).collect();
            neighbours.sort_by_key(|t| {
                (
                    u64::from(t.x.abs_diff(own.x)) + u64::from(t.y.abs_diff(own.y)),
                    t.id,
                )
            });
            for t in neighbours {
                let relation = world.relations.status(actor, t.id);
                if t.id == actor
                    || self.busy(t.id)
                    || self.cooling(t.id, world.tick)
                    || relation == RelationStatus::Allied
                    || !residents
                        .iter()
                        .any(|r| r.tribe_id == Some(t.id) && r.health > 0)
                    || (relation == RelationStatus::Neutral
                        && relations.iter().any(|r| {
                            r.a == actor.min(t.id)
                                && r.b == actor.max(t.id)
                                && world.tick < r.cooldown_until
                        }))
                {
                    continue;
                }
                maximum = p.maximum(t);
                if maximum > 0 {
                    target = Some(t.id);
                    break;
                }
            }
            if target.is_none() {
                reason = DisputeReason::NoTarget;
            }
        }
        FoodDisputeQuote {
            eligible: reason == DisputeReason::Available,
            reason,
            target,
            foodless_hungry: p.hungry,
            living: p.living,
            shortfall: p.shortfall,
            maximum_transfer: maximum,
        }
    }
    pub(crate) fn start(&mut self, tick: u64, actor: u64, target: u64, model: bool) {
        self.pending.push(FoodDispute {
            actor,
            target,
            started: tick,
            expires: tick.saturating_add(DURATION),
            model,
            contacts: [0; 2],
            last_evidence_tick: None,
        });
        self.pending.sort_by_key(|p| p.actor);
        for id in [actor, target] {
            self.cooldown_until
                .insert(id, tick.saturating_add(COOLDOWN));
        }
    }
    pub(crate) fn advance(
        &mut self,
        frame: DisputeFrame<'_>,
        withdrawing: &BTreeSet<u64>,
        battles: &[crate::BattleRecord],
    ) -> Vec<DisputeRecord> {
        let DisputeFrame {
            tick,
            tribes,
            relations,
            residents,
            events,
            enabled: combat_enabled,
        } = frame;
        let mut closed = Vec::new();
        let membership: BTreeMap<_, _> = residents
            .iter()
            .filter_map(|r| r.tribe_id.map(|id| (r.id, id)))
            .collect();
        for mut intent in std::mem::take(&mut self.pending) {
            if tick > intent.started && intent.last_evidence_tick.is_none_or(|old| old < tick) {
                for event in events {
                    let EventKind::Combat {
                        event:
                            CombatEvent::Engaged {
                                attacker_id,
                                defender_id,
                                ..
                            },
                    } = event
                    else {
                        continue;
                    };
                    let pair = membership.get(attacker_id).zip(membership.get(defender_id));
                    let index = match pair {
                        Some((&a, &b)) if (a, b) == (intent.actor, intent.target) => 0,
                        Some((&a, &b)) if (a, b) == (intent.target, intent.actor) => 1,
                        _ => continue,
                    };
                    intent.contacts[index] =
                        intent.contacts[index].saturating_add(1).min(MAX_CONTACTS);
                    intent.last_evidence_tick = Some(tick);
                }
            }
            let a = (intent.actor - 1) as usize;
            let b = (intent.target - 1) as usize;
            let p = pressure(tribes, residents, intent.actor);
            let early = if !combat_enabled {
                Some(DisputeReason::CombatDisabled)
            } else if relations.status(intent.actor, intent.target) != RelationStatus::Hostile {
                Some(DisputeReason::Peace)
            } else if withdrawing.contains(&intent.actor) {
                Some(DisputeReason::Withdrawn)
            } else if p.living == 0
                || !residents
                    .iter()
                    .any(|r| r.tribe_id == Some(intent.target) && r.health > 0)
            {
                Some(DisputeReason::Extinct)
            } else {
                None
            };
            let (outcome, reason, transfer) = if let Some(reason) = early {
                (DisputeOutcome::Cancelled, reason, 0)
            } else if tick < intent.expires {
                self.pending.push(intent);
                continue;
            } else if p.reason() != DisputeReason::Available {
                (DisputeOutcome::Cancelled, p.reason(), 0)
            } else if p.maximum(&tribes[b]) == 0 {
                (DisputeOutcome::Cancelled, DisputeReason::NoTarget, 0)
            } else if evidence(battles, &intent, tick)
                != (intent.contacts, intent.last_evidence_tick, true)
            {
                (
                    DisputeOutcome::Cancelled,
                    DisputeReason::EvidenceUnavailable,
                    0,
                )
            } else if intent.contacts == [0; 2] {
                (DisputeOutcome::Expired, DisputeReason::NoContact, 0)
            } else if intent.contacts[0] <= intent.contacts[1] {
                (DisputeOutcome::Failed, DisputeReason::NoAdvantage, 0)
            } else {
                (
                    DisputeOutcome::Success,
                    DisputeReason::Resolved,
                    p.maximum(&tribes[b]),
                )
            };
            let stock_before = [tribes[a].economy.stock.food, tribes[b].economy.stock.food];
            tribes[a].economy.stock.food += u32::from(transfer);
            tribes[b].economy.stock.food -= u32::from(transfer);
            let record = DisputeRecord {
                intent,
                tick,
                outcome,
                reason,
                stock_before,
                stock_after: [tribes[a].economy.stock.food, tribes[b].economy.stock.food],
                transferred: transfer,
            };
            for id in [record.intent.actor, record.intent.target] {
                self.cooldown_until
                    .insert(id, tick.saturating_add(COOLDOWN));
            }
            if self.history.len() == MAX_HISTORY {
                self.history.remove(0);
            }
            self.history.push(record.clone());
            closed.push(record);
        }
        self.cooldown_until.retain(|_, until| *until > tick);
        closed
    }

    pub(crate) fn valid(
        &self,
        tick: u64,
        tribes: &[Tribe],
        battles: &[crate::BattleRecord],
    ) -> bool {
        let known = |id| id > 0 && id <= tribes.len() as u64;
        let valid_intent = |i: &FoodDispute| {
            known(i.actor)
                && known(i.target)
                && i.actor != i.target
                && i.started > 0
                && i.started <= tick
                && i.expires == i.started.saturating_add(DURATION)
                && i.contacts.iter().all(|&n| n <= MAX_CONTACTS)
                && (i.contacts != [0; 2]) == i.last_evidence_tick.is_some()
                && i.last_evidence_tick
                    .is_none_or(|t| t > i.started && t <= tick && t <= i.expires)
        };
        let mut occupied = BTreeSet::new();
        // Consecutive histories may be bounded, but retained intent timelines
        // must never overlap for either participant or bypass their cooldown.
        let mut next_allowed = BTreeMap::<u64, u64>::new();
        let mut lifecycle_valid = true;
        for h in &self.history {
            for id in [h.intent.actor, h.intent.target] {
                if next_allowed
                    .get(&id)
                    .is_some_and(|&until| h.intent.started < until)
                {
                    lifecycle_valid = false;
                }
                next_allowed.insert(id, h.tick.saturating_add(COOLDOWN));
            }
        }
        for p in &self.pending {
            if [p.actor, p.target]
                .iter()
                .any(|id| next_allowed.get(id).is_some_and(|&until| p.started < until))
            {
                lifecycle_valid = false;
            }
        }
        for (&id, &until) in &next_allowed {
            if until > tick && self.cooldown_until.get(&id).is_none_or(|&end| end < until) {
                lifecycle_valid = false;
            }
        }
        let evidence_valid = |i: &FoodDispute, end: u64| {
            let (counts, last, complete) = evidence(battles, i, end);
            if complete {
                counts == i.contacts && last == i.last_evidence_tick
            } else {
                counts[0] <= i.contacts[0]
                    && counts[1] <= i.contacts[1]
                    && last.is_none_or(|t| i.last_evidence_tick == Some(t))
            }
        };
        lifecycle_valid
            && self.pending.len() <= MAX_PENDING
            && self.history.len() <= MAX_HISTORY
            && self.pending.windows(2).all(|p| p[0].actor < p[1].actor)
            && self.pending.iter().all(|p| {
                valid_intent(p)
                    && evidence_valid(p, tick)
                    && p.expires > tick
                    && occupied.insert(p.actor)
                    && occupied.insert(p.target)
                    && [p.actor, p.target].iter().all(|id| {
                        self.cooldown_until
                            .get(id)
                            .is_some_and(|end| *end >= p.started.saturating_add(COOLDOWN))
                    })
            })
            && self
                .cooldown_until
                .iter()
                .all(|(&id, &end)| known(id) && end > tick && end <= tick.saturating_add(COOLDOWN))
            && self.history.windows(2).all(|r| r[0].tick <= r[1].tick)
            && self.history.iter().all(|r| {
                valid_intent(&r.intent)
                    && evidence_valid(&r.intent, r.tick)
                    && r.tick >= r.intent.started
                    && r.tick <= tick
                    && r.tick <= r.intent.expires
                    && r.intent.last_evidence_tick.is_none_or(|t| t <= r.tick)
                    && r.transferred <= 4
                    && r.stock_before
                        .iter()
                        .chain(&r.stock_after)
                        .all(|&n| n <= 120)
                    && r.stock_before[0].checked_add(u32::from(r.transferred))
                        == Some(r.stock_after[0])
                    && r.stock_before[1].checked_sub(u32::from(r.transferred))
                        == Some(r.stock_after[1])
                    && match r.outcome {
                        DisputeOutcome::Success => {
                            r.tick == r.intent.expires
                                && r.reason == DisputeReason::Resolved
                                && r.transferred > 0
                                && r.stock_after[1] >= 4
                                && r.intent.contacts[0] > r.intent.contacts[1]
                        }
                        DisputeOutcome::Failed => {
                            r.tick == r.intent.expires
                                && r.reason == DisputeReason::NoAdvantage
                                && r.transferred == 0
                                && r.intent.contacts != [0; 2]
                                && r.intent.contacts[0] <= r.intent.contacts[1]
                        }
                        DisputeOutcome::Expired => {
                            r.tick == r.intent.expires
                                && r.reason == DisputeReason::NoContact
                                && r.transferred == 0
                                && r.intent.contacts == [0; 2]
                        }
                        DisputeOutcome::Cancelled => {
                            r.transferred == 0
                                && matches!(
                                    r.reason,
                                    DisputeReason::CombatDisabled
                                        | DisputeReason::Peace
                                        | DisputeReason::Withdrawn
                                        | DisputeReason::Extinct
                                        | DisputeReason::NoShortage
                                        | DisputeReason::NoHungry
                                        | DisputeReason::NoRoom
                                        | DisputeReason::NoTarget
                                        | DisputeReason::EvidenceUnavailable
                                )
                        }
                    }
            })
    }
}

impl Simulation {
    pub fn food_dispute_quote(&self, actor: u64) -> Option<FoodDisputeQuote> {
        self.food_dispute_quote_for(actor, true)
    }
    pub(crate) fn food_dispute_quote_for(
        &self,
        actor: u64,
        model: bool,
    ) -> Option<FoodDisputeQuote> {
        let c = self.civilization.as_ref()?;
        if actor == 0 || actor > self.tribes.len() as u64 || !c.cultures.contains_key(&actor) {
            return None;
        }
        Some(c.disputes.quote(self, actor, &self.residents(), model))
    }
}
impl Civilization {
    pub(crate) fn update_disputes(&mut self, frame: DisputeFrame<'_>) -> Vec<DisputeRecord> {
        if self.disputes.pending.is_empty() && self.disputes.cooldown_until.is_empty() {
            return Vec::new();
        }
        let withdrawing = self
            .cultures
            .iter()
            .filter_map(|(&id, c)| (c.stance == BattleStance::Withdrawing).then_some(id))
            .collect();
        self.disputes.advance(frame, &withdrawing, &self.battles)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn incomplete_native_history_and_tied_contact_evidence_never_award_food() {
        let world = Simulation::civilization_demo().unwrap();
        let mut residents = world.residents();
        for r in &mut residents {
            if r.tribe_id == Some(1) {
                r.food = 0;
                r.hunger = 80;
            }
        }
        let a = residents.iter().find(|r| r.tribe_id == Some(1)).unwrap().id;
        let b = residents.iter().find(|r| r.tribe_id == Some(2)).unwrap().id;
        for truncated in [false, true] {
            let mut tribes = world.tribes.clone();
            tribes[0].economy.stock.food = 0;
            tribes[1].economy.stock.food = 25;
            let mut relations = Relations::default();
            assert!(matches!(
                relations.decide(
                    &tribes,
                    |_| true,
                    DiplomaticAction {
                        actor: 1,
                        target: 2,
                        kind: DiplomaticKind::DeclareWar
                    },
                    1,
                    DiplomaticOrigin::Model
                ),
                DiplomaticEvent::Changed { .. }
            ));
            let mut d = FoodDisputes::default();
            d.start(1, 1, 2, true);
            let first = crate::BattleRecord {
                tick: 100,
                actor: a,
                target: b,
                actor_tribe: 1,
                target_tribe: 2,
                kind: crate::BattleKind::Engaged,
                amount: 1,
            };
            let mut battles = vec![first.clone()];
            let second = crate::BattleRecord {
                tick: 100,
                actor: b,
                target: a,
                actor_tribe: 2,
                target_tribe: 1,
                kind: crate::BattleKind::Engaged,
                amount: 1,
            };
            if truncated {
                battles.resize(128, first);
                d.pending[0].contacts = [128, 0];
            } else {
                battles.push(second);
                d.pending[0].contacts = [1, 1];
            }
            d.pending[0].last_evidence_tick = Some(100);
            let result = d.advance(
                DisputeFrame {
                    tick: 101,
                    tribes: &mut tribes,
                    relations: &relations,
                    residents: &residents,
                    events: &[],
                    enabled: true,
                },
                &BTreeSet::new(),
                &battles,
            );
            assert_eq!(result[0].transferred, 0);
            assert_eq!(result[0].stock_before, result[0].stock_after);
            assert_eq!(
                result[0].reason,
                if truncated {
                    DisputeReason::EvidenceUnavailable
                } else {
                    DisputeReason::NoAdvantage
                }
            );
        }
    }
}
