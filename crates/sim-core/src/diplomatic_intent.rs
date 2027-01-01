//! Ephemeral diplomacy agenda. The world keeps stepping while participants
//! deliberate; neither a model proposal nor a native policy is an agreement.
use crate::*;
use std::collections::VecDeque;

const MAX_AGENDAS: usize = 24;
const NATIVE_LIMIT: u64 = 30;
const MODEL_LIMIT: u64 = 7_200;
const TURN_INTERVAL: u64 = 3;
const REOPEN_INTERVAL: u64 = 30;
// Native emissary contact is bounded independently of the existing 24-tile
// model meeting transport. The connected three-village scenario spans 29 tiles.
const CONTACT_RANGE: u64 = 32;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum DiplomaticIntentTrigger {
    Civic,
    FoodDispute,
    NationPolicy,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum DiplomaticIntentStatus {
    Pending,
    Claimed,
    Confirmed,
    Declined,
    Cancelled,
    Expired,
    Rejected,
}
impl DiplomaticIntentStatus {
    pub fn active(self) -> bool {
        matches!(self, Self::Pending | Self::Claimed)
    }
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum DiplomaticEndReason {
    AuthorizationChanged,
    ModelFailed,
    Deadline,
    NoConsensus,
    WorldConditionsChanged,
    ParticipantDeclined,
    NativeRejected,
    NativeConfirmed,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum DiplomaticResolution {
    BilateralAccepted,
    EscalationAfterResponse,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum DiplomaticNativeTurnKind {
    Reason,
    Response,
    Clarify,
    Confirm,
    Reject,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct DiplomaticPartyEvidence {
    pub id: u64,
    pub living: u32,
    pub hungry: u32,
    pub stock: Stock,
    pub faith: Option<Faith>,
    pub policy: Option<NationPolicy>,
    pub morale: Option<u8>,
    pub leader: Option<u64>,
    pub stance: Option<BattleStance>,
    pub distance: u64,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct DiplomaticNativeTurn {
    pub tick: u64,
    pub speaker: u64,
    pub kind: DiplomaticNativeTurnKind,
    pub evidence: DiplomaticPartyEvidence,
}
#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
pub struct DiplomaticIntentView {
    pub id: u64,
    pub action: DiplomaticAction,
    pub origin: DiplomaticOrigin,
    pub trigger: DiplomaticIntentTrigger,
    pub status: DiplomaticIntentStatus,
    pub claimed_by_model: bool,
    pub opened_tick: u64,
    pub deadline_tick: u64,
    pub evidence: [DiplomaticPartyEvidence; 2],
    pub turns: Vec<DiplomaticNativeTurn>,
    pub result: Option<Event>,
    pub reason: Option<DiplomaticEndReason>,
    pub relation: Option<Relation>,
}
struct Intent {
    view: DiplomaticIntentView,
    terminal_tick: Option<u64>,
}
#[derive(Default)]
pub(crate) struct DiplomaticLedger {
    next_id: u64,
    intents: VecDeque<Intent>,
}
impl Intent {
    fn finish(&mut self, tick: u64, status: DiplomaticIntentStatus, reason: DiplomaticEndReason) {
        self.view.status = status;
        self.view.reason = Some(reason);
        self.terminal_tick = Some(tick);
    }
}
fn same_pair(a: DiplomaticAction, b: DiplomaticAction) -> bool {
    (a.actor == b.actor && a.target == b.target) || (a.actor == b.target && a.target == b.actor)
}
fn bilateral(kind: DiplomaticKind) -> bool {
    matches!(kind, DiplomaticKind::Pact | DiplomaticKind::Peace)
}
fn food_pressure(a: DiplomaticPartyEvidence, b: DiplomaticPartyEvidence) -> bool {
    a.stock.food < a.living / 2 && b.stock.food > a.stock.food
}
fn material_pressure(a: DiplomaticPartyEvidence, b: DiplomaticPartyEvidence) -> bool {
    (b.stock.wood >= a.stock.wood.saturating_add(4)
        || b.stock.stone >= a.stock.stone.saturating_add(4))
        && (a.stock.wood < 6 || a.stock.stone < 4)
}
fn territorial(a: DiplomaticPartyEvidence) -> bool {
    a.policy == Some(NationPolicy::Territorial) || a.faith == Some(Faith::Sovereignty)
}
fn accepts_bilateral(
    action: DiplomaticAction,
    a: DiplomaticPartyEvidence,
    b: DiplomaticPartyEvidence,
) -> bool {
    match action.kind {
        // A territorial party with a real unresolved claim may reject an
        // alliance. Need and identity, not predetermined forced agreement.
        DiplomaticKind::Pact => {
            !(territorial(b) && (food_pressure(b, a) || material_pressure(b, a)))
        }
        // Either side may want safety despite existing hostility: reject
        // only a still-strong territorial opponent intent on a live claim.
        DiplomaticKind::Peace => {
            !(territorial(b)
                && b.morale.unwrap_or(100) >= 80
                && b.stance != Some(BattleStance::Withdrawing)
                && (food_pressure(b, a) || material_pressure(b, a)))
        }
        _ => false,
    }
}

// A queued legacy command receives its exact target at queue time. Bindings
// are deliberately excluded from snapshots: restoration never resurrects a
// missing deliberation authorization.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) struct LegacyDiplomaticBinding {
    pub action: ModelAction,
    pub target: u64,
    pub relation: Option<Relation>,
}

impl Simulation {
    fn diplomacy_evidence(&self, action: DiplomaticAction) -> Option<[DiplomaticPartyEvidence; 2]> {
        if action.actor == action.target || action.actor == 0 || action.target == 0 {
            return None;
        }
        let a = self.tribes.iter().find(|t| t.id == action.actor)?;
        let b = self.tribes.iter().find(|t| t.id == action.target)?;
        let distance = u64::from(a.x.abs_diff(b.x)) + u64::from(a.y.abs_diff(b.y));
        if distance > CONTACT_RANGE {
            return None;
        }
        let mut values = [a, b].map(|t| {
            let culture = self
                .civilization
                .as_ref()
                .and_then(|c| c.cultures.get(&t.id));
            DiplomaticPartyEvidence {
                id: t.id,
                living: 0,
                hungry: 0,
                stock: t.economy.stock,
                faith: culture.map(|c| c.faith),
                policy: t.economy.nation.map(|n| n.policy),
                morale: culture.map(|c| c.morale),
                leader: culture.and_then(|c| c.leader),
                stance: culture.map(|c| c.stance),
                distance,
            }
        });
        if self.civilization.is_some() && values.iter().any(|v| v.faith.is_none()) {
            return None;
        }
        for (_, r) in self.world.query::<&Resident>().iter() {
            if r.health == 0 {
                continue;
            }
            if let Some(v) = values.iter_mut().find(|v| r.tribe_id == Some(v.id)) {
                v.living += 1;
                v.hungry += u32::from(r.hunger >= 70 && r.food == 0);
            }
        }
        (values.iter().all(|v| v.living > 0)).then_some(values)
    }
    fn diplomacy_trigger_valid(
        &self,
        action: DiplomaticAction,
        origin: DiplomaticOrigin,
        trigger: DiplomaticIntentTrigger,
        evidence: [DiplomaticPartyEvidence; 2],
    ) -> bool {
        let [a, b] = evidence;
        let hostile = !bilateral(action.kind);
        if trigger == DiplomaticIntentTrigger::FoodDispute {
            return action.kind == DiplomaticKind::DeclareWar
                && self
                    .food_dispute_quote_for(action.actor, origin == DiplomaticOrigin::Model)
                    .is_some_and(|q| q.eligible && q.target == Some(action.target));
        }
        if trigger == DiplomaticIntentTrigger::NationPolicy {
            // Only the actual initiating nation's policy can justify its
            // escalation; an opponent changing policy cannot silently retarget it.
            let is_territorial = if hostile {
                a.policy == Some(NationPolicy::Territorial)
            } else {
                a.policy == Some(NationPolicy::Territorial)
                    || b.policy == Some(NationPolicy::Territorial)
            };
            return self.civilization.is_none()
                && a.policy.is_some()
                && b.policy.is_some()
                && hostile == is_territorial;
        }
        if self.civilization.is_none() || (hostile && !self.combat_enabled) {
            return false;
        }
        !hostile
            || food_pressure(a, b)
            || material_pressure(a, b)
            || (territorial(a)
                && (origin == DiplomaticOrigin::Model || a.stock.food < a.living / 2))
    }
    pub(crate) fn diplomacy_actor_ready(
        &self,
        action: DiplomaticAction,
        origin: DiplomaticOrigin,
    ) -> bool {
        self.civilization.as_ref().is_none_or(|c| {
            c.cultures.get(&action.actor).is_some_and(|v| {
                let last = if origin == DiplomaticOrigin::Model {
                    v.last_model_decision
                } else {
                    v.last_decision
                };
                last == 0 || self.tick.saturating_sub(last) >= civilization::CIVIC_PERIOD
            })
        })
    }
    pub(crate) fn diplomacy_executor_ready(
        &self,
        action: DiplomaticAction,
        origin: DiplomaticOrigin,
    ) -> bool {
        self.diplomacy_actor_ready(action, origin)
            && !(origin == DiplomaticOrigin::Model
                && bilateral(action.kind)
                && self.civilization.as_ref().is_some_and(|c| {
                    c.cultures.get(&action.target).is_some_and(|v| {
                        v.last_model_decision != 0
                            && self.tick.saturating_sub(v.last_model_decision)
                                < civilization::CIVIC_PERIOD
                    })
                }))
    }
    fn native_fallback_ready(
        &self,
        view: &DiplomaticIntentView,
        evidence: [DiplomaticPartyEvidence; 2],
    ) -> bool {
        let [a, b] = evidence;
        // An unclaimed model's proposal is not transferable model authority.
        // Native entry must have the same positive resource tension as an
        // independently initiated local civic escalation.
        let has_local_basis = view.origin != DiplomaticOrigin::Model
            || view.trigger != DiplomaticIntentTrigger::Civic
            || bilateral(view.action.kind)
            || !view.turns.is_empty()
            || food_pressure(a, b)
            || material_pressure(a, b);
        has_local_basis
            && self.diplomacy_actor_ready(view.action, DiplomaticOrigin::LocalRules)
            && self.diplomacy_trigger_valid(
                view.action,
                DiplomaticOrigin::LocalRules,
                view.trigger,
                evidence,
            )
    }
    pub(crate) fn diplomatic_candidate_available(
        &self,
        action: DiplomaticAction,
        origin: DiplomaticOrigin,
        trigger: DiplomaticIntentTrigger,
    ) -> bool {
        if self
            .tick
            .checked_mul(MAX_AGENDAS as u64)
            .and_then(|t| t.checked_add(1))
            .is_none()
            || self.tick.checked_add(NATIVE_LIMIT).is_none()
        {
            return false;
        }
        if self.diplomatic_ledger.intents.iter().any(|i| {
            let a = i.view.action;
            if i.view.status.active() {
                return [a.actor, a.target]
                    .iter()
                    .any(|id| *id == action.actor || *id == action.target);
            }
            same_pair(a, action)
                && i.terminal_tick
                    .is_some_and(|t| self.tick.saturating_sub(t) < REOPEN_INTERVAL)
        }) {
            return false;
        }
        if self.diplomatic_ledger.intents.len() >= MAX_AGENDAS
            && !self.diplomatic_ledger.intents.iter().any(|i| {
                !i.view.status.active()
                    && i.terminal_tick
                        .is_some_and(|t| self.tick.saturating_sub(t) >= REOPEN_INTERVAL)
            })
        {
            return false;
        }
        if !self.diplomacy_actor_ready(action, origin)
            || self.relations.allows(action, self.tick).is_err()
        {
            return false;
        }
        self.diplomacy_evidence(action).is_some_and(|e| {
            // Preserve the old local admission rule: a positive resource
            // tension must motivate escalation. A persistent territorial
            // shortage can then remain meaningful if the peer stock fluctuates.
            if trigger == DiplomaticIntentTrigger::Civic
                && origin == DiplomaticOrigin::LocalRules
                && !bilateral(action.kind)
                && !food_pressure(e[0], e[1])
                && !material_pressure(e[0], e[1])
            {
                return false;
            }
            self.diplomacy_trigger_valid(action, origin, trigger, e)
        })
    }
    pub(crate) fn begin_diplomatic_intent(
        &mut self,
        action: DiplomaticAction,
        origin: DiplomaticOrigin,
        trigger: DiplomaticIntentTrigger,
    ) -> Option<EventKind> {
        if !self.diplomatic_candidate_available(action, origin, trigger) {
            return None;
        }
        let evidence = self.diplomacy_evidence(action)?;
        // Session-only IDs are deterministic for a fresh tick, even after a
        // completed agenda is saved and the ephemeral history is discarded.
        let tick_base = self.tick.checked_mul(MAX_AGENDAS as u64)?;
        let id = self
            .diplomatic_ledger
            .next_id
            .max(tick_base)
            .checked_add(1)?;
        let deadline_tick = self.tick.checked_add(NATIVE_LIMIT)?;
        if self.diplomatic_ledger.intents.len() >= MAX_AGENDAS {
            let index = self.diplomatic_ledger.intents.iter().position(|i| {
                !i.view.status.active()
                    && i.terminal_tick
                        .is_some_and(|t| self.tick.saturating_sub(t) >= REOPEN_INTERVAL)
            })?;
            self.diplomatic_ledger.intents.remove(index);
        }
        self.diplomatic_ledger.next_id = id;
        self.diplomatic_ledger.intents.push_back(Intent {
            view: DiplomaticIntentView {
                id,
                action,
                origin,
                trigger,
                status: DiplomaticIntentStatus::Pending,
                claimed_by_model: false,
                opened_tick: self.tick,
                deadline_tick,
                evidence,
                turns: vec![],
                result: None,
                reason: None,
                relation: self.relation_record(action.actor, action.target),
            },
            terminal_tick: None,
        });
        Some(EventKind::DiplomaticIntentOpened {
            intent_id: id,
            action,
        })
    }
    pub fn diplomatic_intents(&self) -> Vec<DiplomaticIntentView> {
        self.diplomatic_ledger
            .intents
            .iter()
            .map(|i| i.view.clone())
            .collect()
    }
    fn diplomatic_intent_evidence(&self, id: u64) -> Option<[DiplomaticPartyEvidence; 2]> {
        let view = &self
            .diplomatic_ledger
            .intents
            .iter()
            .find(|i| i.view.id == id)?
            .view;
        if !view.status.active()
            || self.tick >= view.deadline_tick
            || self.relation_record(view.action.actor, view.action.target) != view.relation
        {
            return None;
        }
        let current = self.diplomacy_evidence(view.action)?;
        if current
            .iter()
            .zip(view.evidence)
            .any(|(a, b)| a.leader != b.leader)
            || !self.diplomacy_trigger_valid(view.action, view.origin, view.trigger, current)
        {
            return None;
        }
        Some(current)
    }
    pub fn diplomatic_intent_is_live(&self, id: u64) -> bool {
        self.diplomatic_intent_evidence(id).is_some()
    }
    /// Earliest legal model dispatch tick for this exact claimed agenda.
    /// None means no valid current claim or no eligible time before expiry.
    /// A future tick is only a lower bound; the host must recheck on dispatch.
    pub fn claimed_diplomatic_ready_tick(&self, id: u64) -> Option<u64> {
        self.diplomatic_intent_evidence(id)?;
        let view = &self
            .diplomatic_ledger
            .intents
            .iter()
            .find(|i| i.view.id == id)?
            .view;
        if view.status != DiplomaticIntentStatus::Claimed
            || !self.bilateral_contact(view.action.actor, view.action.target)
        {
            return None;
        }
        let c = self.civilization.as_ref()?;
        let actor = c.cultures.get(&view.action.actor)?;
        let mut ready_tick = self.tick;
        let mut last_ticks = vec![actor.last_model_decision];
        if view.origin == DiplomaticOrigin::LocalRules {
            last_ticks.push(actor.last_decision);
        }
        if bilateral(view.action.kind) {
            last_ticks.push(c.cultures.get(&view.action.target)?.last_model_decision);
        }
        for last in last_ticks {
            if last != 0 && self.tick.saturating_sub(last) < civilization::CIVIC_PERIOD {
                ready_tick = ready_tick.max(last.checked_add(civilization::CIVIC_PERIOD)?);
            }
        }
        if let Some(relation) = view.relation {
            ready_tick = ready_tick.max(relation.cooldown_until);
        }
        if ready_tick >= view.deadline_tick
            || self.relations.allows(view.action, ready_tick).is_err()
        {
            return None;
        }
        Some(ready_tick)
    }
    /// Host preflight before dispatching any claimed agenda turn.
    pub fn claimed_diplomatic_readiness(&self, id: u64) -> bool {
        self.claimed_diplomatic_ready_tick(id) == Some(self.tick)
    }
    pub fn claim_diplomatic_intent(&mut self, id: u64) -> bool {
        if !self.diplomatic_intent_is_live(id)
            || !self
                .diplomatic_ledger
                .intents
                .iter()
                .find(|i| i.view.id == id)
                .is_some_and(|i| self.bilateral_contact(i.view.action.actor, i.view.action.target))
        {
            return false;
        }
        let Some(intent) = self.diplomatic_ledger.intents.iter_mut().find(|i| {
            i.view.id == id
                && i.view.status == DiplomaticIntentStatus::Pending
                && i.view.turns.is_empty()
        }) else {
            return false;
        };
        let Some(deadline) = self.tick.checked_add(MODEL_LIMIT) else {
            return false;
        };
        intent.view.status = DiplomaticIntentStatus::Claimed;
        intent.view.claimed_by_model = true;
        intent.view.deadline_tick = deadline;
        true
    }
    pub fn cancel_diplomatic_intent(&mut self, id: u64, reason: DiplomaticEndReason) -> bool {
        if matches!(
            reason,
            DiplomaticEndReason::NativeConfirmed | DiplomaticEndReason::NativeRejected
        ) {
            return false;
        }
        let Some(intent) = self
            .diplomatic_ledger
            .intents
            .iter_mut()
            .find(|i| i.view.id == id && i.view.status.active())
        else {
            return false;
        };
        let status = match reason {
            DiplomaticEndReason::ParticipantDeclined => DiplomaticIntentStatus::Declined,
            DiplomaticEndReason::Deadline => DiplomaticIntentStatus::Expired,
            DiplomaticEndReason::NoConsensus => DiplomaticIntentStatus::Declined,
            _ => DiplomaticIntentStatus::Cancelled,
        };
        intent.finish(self.tick, status, reason);
        true
    }
    fn complete_diplomatic_intent(
        &mut self,
        id: u64,
        asserted_action: DiplomaticAction,
        resolution: DiplomaticResolution,
        claimed: bool,
    ) -> Option<Event> {
        let view = self
            .diplomatic_ledger
            .intents
            .iter()
            .find(|i| i.view.id == id)?
            .view
            .clone();
        if view.action != asserted_action
            || (view.status == DiplomaticIntentStatus::Claimed) != claimed
            || (!claimed && view.status != DiplomaticIntentStatus::Pending)
            || !view.status.active()
            || (bilateral(view.action.kind)
                != (resolution == DiplomaticResolution::BilateralAccepted))
        {
            return None;
        }
        let Some(evidence) = self.diplomatic_intent_evidence(id) else {
            self.cancel_diplomatic_intent(id, DiplomaticEndReason::WorldConditionsChanged);
            return None;
        };
        if (claimed && !self.bilateral_contact(view.action.actor, view.action.target))
            || (!claimed && !self.native_fallback_ready(&view, evidence))
        {
            self.cancel_diplomatic_intent(id, DiplomaticEndReason::WorldConditionsChanged);
            return None;
        }
        if !claimed
            && !(view.turns.len() == 5
                && view.turns[4].speaker == view.action.actor
                && view.turns[4].kind == DiplomaticNativeTurnKind::Confirm
                && (!bilateral(view.action.kind)
                    || view.turns[3].kind == DiplomaticNativeTurnKind::Confirm))
        {
            return None;
        }
        // Native fallback is a real native decision; retain the initiator's
        // model origin separately on the intent, not on its native result.
        let origin = if claimed {
            DiplomaticOrigin::Model
        } else {
            DiplomaticOrigin::LocalRules
        };
        let event =
            self.apply_diplomatic_transition(view.action, origin, view.trigger, view.origin);
        let changed = matches!(
            event.kind,
            EventKind::Diplomacy {
                event: DiplomaticEvent::Changed { .. }
            }
        );
        let intent = self
            .diplomatic_ledger
            .intents
            .iter_mut()
            .find(|i| i.view.id == id)?;
        intent.view.result = Some(event.clone());
        intent.finish(
            self.tick,
            if changed {
                DiplomaticIntentStatus::Confirmed
            } else {
                DiplomaticIntentStatus::Rejected
            },
            if changed {
                DiplomaticEndReason::NativeConfirmed
            } else {
                DiplomaticEndReason::NativeRejected
            },
        );
        Some(event)
    }
    /// Host may submit only the current claimed exact agenda after its own
    /// ticket-bound public turn/consent validation. No queued command involved.
    pub fn settle_claimed_diplomacy(
        &mut self,
        id: u64,
        action: DiplomaticAction,
        resolution: DiplomaticResolution,
    ) -> Option<Event> {
        self.complete_diplomatic_intent(id, action, resolution, true)
    }
    pub(crate) fn advance_native_diplomacy(&mut self, events: &mut Vec<EventKind>) {
        let active: Vec<_> = self
            .diplomatic_ledger
            .intents
            .iter()
            .filter(|i| i.view.status.active())
            .map(|i| (i.view.id, i.view.status, i.view.deadline_tick))
            .collect();
        for (id, status, deadline) in active {
            if self.tick >= deadline {
                self.cancel_diplomatic_intent(id, DiplomaticEndReason::Deadline);
                continue;
            }
            let Some(evidence) = self.diplomatic_intent_evidence(id) else {
                self.cancel_diplomatic_intent(id, DiplomaticEndReason::WorldConditionsChanged);
                continue;
            };
            if status == DiplomaticIntentStatus::Claimed {
                continue;
            }
            let view = &self
                .diplomatic_ledger
                .intents
                .iter()
                .find(|i| i.view.id == id)
                .expect("live")
                .view;
            let next = view.turns.len();
            if self
                .tick
                .saturating_sub(view.turns.last().map_or(view.opened_tick, |t| t.tick))
                < TURN_INTERVAL
            {
                continue;
            }
            if !self.native_fallback_ready(view, evidence) {
                self.cancel_diplomatic_intent(id, DiplomaticEndReason::WorldConditionsChanged);
                continue;
            }
            let action = view.action;
            let speaker = next % 2;
            let kind = match next {
                0 => DiplomaticNativeTurnKind::Reason,
                1 => DiplomaticNativeTurnKind::Response,
                2 => DiplomaticNativeTurnKind::Clarify,
                3 if bilateral(action.kind)
                    && !accepts_bilateral(action, evidence[0], evidence[1]) =>
                {
                    DiplomaticNativeTurnKind::Reject
                }
                3 if bilateral(action.kind) => DiplomaticNativeTurnKind::Confirm,
                3 => DiplomaticNativeTurnKind::Reject,
                4 => DiplomaticNativeTurnKind::Confirm,
                _ => continue,
            };
            let intent = self
                .diplomatic_ledger
                .intents
                .iter_mut()
                .find(|i| i.view.id == id)
                .expect("live");
            intent.view.turns.push(DiplomaticNativeTurn {
                tick: self.tick,
                speaker: evidence[speaker].id,
                kind,
                evidence: evidence[speaker],
            });
            if kind == DiplomaticNativeTurnKind::Reject && bilateral(action.kind) {
                intent.finish(
                    self.tick,
                    DiplomaticIntentStatus::Declined,
                    DiplomaticEndReason::ParticipantDeclined,
                );
                continue;
            }
            if next == 4 {
                let resolution = if bilateral(action.kind) {
                    DiplomaticResolution::BilateralAccepted
                } else {
                    DiplomaticResolution::EscalationAfterResponse
                };
                if let Some(event) = self.complete_diplomatic_intent(id, action, resolution, false)
                {
                    events.push(event.kind);
                }
            }
        }
    }
}
