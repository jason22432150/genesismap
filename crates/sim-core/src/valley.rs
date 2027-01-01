//! A self-contained two-camp ruleset. The harvest is an explicit production source;
//! gifts are transfers, not new food. No network, clock, or narrative text enters a save.
use crate::{
    Command, Deposit, EditArea, EditOperation, MapEdit, Rect, Resource, Simulation, Species,
    Terrain, Tribe,
};
use serde::{Deserialize, Serialize};

pub const COUNCIL_PERIOD: u64 = 60;
const HISTORY: usize = 12;
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GranaryChoice {
    Keep,
    Share,
    Reciprocate,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Mandate {
    pub round: u64,
    pub choice: GranaryChoice,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Council {
    pub round: u64,
    pub donor: u64,
    pub choice: GranaryChoice,
    pub model: bool,
    pub harvest: u8,
    pub spoiled: u8,
    pub stock_before: [u32; 2],
    pub gift: u8,
    pub stock_after: [u32; 2],
    pub living: [u16; 2],
    pub balance_after: i32,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CrisisChoice {
    Abstain,
    Raid,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CrisisMandate {
    pub round: u64,
    pub choice: CrisisChoice,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CrisisReason {
    Available,
    Extinct,
    NoShortage,
    NoHungry,
    NoRoom,
    NoFood,
    Cooldown,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CrisisOutcome {
    Abstained,
    Averted,
    Failed,
    Success,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct CrisisQuote {
    pub round: u64,
    pub actor: u64,
    pub eligible: bool,
    pub reason: CrisisReason,
    pub hungry: u16,
    pub shortfall: u32,
    pub maximum_transfer: u8,
    pub tension_until: u64,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CrisisRecord {
    pub round: u64,
    pub actor: u64,
    pub model: bool,
    pub outcome: CrisisOutcome,
    pub reason: CrisisReason,
    pub stock_before: [u32; 2],
    pub stock_after: [u32; 2],
    pub transferred: u8,
    pub tension_until: u64,
}

#[derive(Clone, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Valley {
    /// Positive: the west gave more than it received. Negative: east gave more.
    pub balance: i32,
    pub mandates: [Option<Mandate>; 2],
    pub history: Vec<Council>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub crisis_mandate: Option<CrisisMandate>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub crisis_history: Vec<CrisisRecord>,
    #[serde(default, skip_serializing_if = "is_zero")]
    pub tension_until: u64,
}

/// Read-only estimate if the next council settled against the current world.
/// The very same calculation is used at actual settlement; workers, hunger
/// and available stock can change between an estimate and the council.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
pub struct ValleyForecast {
    pub round: u64,
    pub donor: u64,
    pub settle_tick: u64,
    pub living: [u16; 2],
    pub stock_before_harvest: [u32; 2],
    pub stock_after_harvest: [u32; 2],
    pub harvest: u8,
    pub spoiled: u8,
    pub donor_capacity: u32,
    pub donor_minimum_food: u32,
    pub receiver_capacity: u32,
    pub receiver_room_after_spoilage: u32,
    pub receiver_food_target: u32,
    pub receiver_food_shortfall: u32,
    pub donor_owes_receiver: bool,
    pub gift_if_share: u8,
    pub gift_if_reciprocate: u8,
    pub stock_if_share: [u32; 2],
}

fn is_zero(n: &u64) -> bool {
    *n == 0
}

impl Valley {
    pub(crate) fn has_crisis_state(&self) -> bool {
        self.crisis_mandate.is_some() || !self.crisis_history.is_empty() || self.tension_until != 0
    }
    pub(crate) fn crisis_quote(
        &self,
        round: u64,
        tribes: &[Tribe],
        living: [u16; 2],
        hungry: [u16; 2],
    ) -> CrisisQuote {
        let donor = ((round - 1) % 2) as usize;
        let actor = 1 - donor;
        let own = &tribes[actor].economy;
        let neighbour = &tribes[donor].economy;
        let shortfall = u32::from(living[actor])
            .clamp(4, 12)
            .saturating_sub(own.stock.food);
        let room = u64::from(own.capacity()).saturating_sub(own.stock.total());
        let maximum = 4u32
            .min(shortfall)
            .min(neighbour.stock.food.saturating_sub(4))
            .min(room as u32) as u8;
        let reason = if living.contains(&0) {
            CrisisReason::Extinct
        } else if self.tension_until >= round {
            CrisisReason::Cooldown
        } else if shortfall == 0 {
            CrisisReason::NoShortage
        } else if hungry[actor] == 0 {
            CrisisReason::NoHungry
        } else if room == 0 {
            CrisisReason::NoRoom
        } else if maximum == 0 {
            CrisisReason::NoFood
        } else {
            CrisisReason::Available
        };
        CrisisQuote {
            round,
            actor: actor as u64 + 1,
            eligible: reason == CrisisReason::Available,
            reason,
            hungry: hungry[actor],
            shortfall,
            maximum_transfer: maximum,
            tension_until: self.tension_until,
        }
    }

    pub(crate) fn settle_crisis(
        &mut self,
        round: u64,
        seed: u64,
        tribes: &mut [Tribe],
        living: [u16; 2],
        hungry: [u16; 2],
        model_controlled: bool,
    ) {
        let quote = self.crisis_quote(round, tribes, living, hungry);
        let actor = (quote.actor - 1) as usize;
        let donor = 1 - actor;
        let mandate = self.crisis_mandate.take().filter(|m| m.round == round);
        // A real external controller never inherits an offline raid on errors.
        // Offline choices require severe pressure and the reciprocal village's
        // distrust (unreturned aid), not merely a lean store.
        let offline = !model_controlled
            && quote.eligible
            && quote.hungry >= 3
            && u32::from(quote.hungry) * 2 >= u32::from(living[actor])
            && quote.shortfall >= 4
            && (if actor == 0 {
                self.balance > 0
            } else {
                self.balance < 0
            });
        let choice = mandate
            .map(|m| m.choice)
            .or(offline.then_some(CrisisChoice::Raid));
        let Some(choice) = choice else {
            return;
        };
        let stock_before = [tribes[0].economy.stock.food, tribes[1].economy.stock.food];
        let mut transferred = 0;
        let outcome = match choice {
            CrisisChoice::Abstain => CrisisOutcome::Abstained,
            CrisisChoice::Raid if !quote.eligible => CrisisOutcome::Averted,
            CrisisChoice::Raid => {
                self.tension_until = round.saturating_add(2);
                // Reproducible abstract game event; no real-world combat parameters.
                if crate::map::mix(seed ^ crate::map::mix(round)).is_multiple_of(2) {
                    transferred = quote.maximum_transfer;
                    tribes[actor].economy.stock.food += u32::from(transferred);
                    tribes[donor].economy.stock.food -= u32::from(transferred);
                    CrisisOutcome::Success
                } else {
                    CrisisOutcome::Failed
                }
            }
        };
        let stock_after = [tribes[0].economy.stock.food, tribes[1].economy.stock.food];
        if self.crisis_history.len() == HISTORY {
            self.crisis_history.remove(0);
        }
        self.crisis_history.push(CrisisRecord {
            round,
            actor: quote.actor,
            model: mandate.is_some(),
            outcome,
            reason: quote.reason,
            stock_before,
            stock_after,
            transferred,
            tension_until: self.tension_until,
        });
    }

    pub(crate) fn valid(&self, tick: u64, tribes: &[Tribe]) -> bool {
        if tribes.len() < 2 || self.history.len() > HISTORY {
            return false;
        }
        let end = tick / COUNCIL_PERIOD;
        let expected = (end.min(HISTORY as u64)) as usize;
        self.history.len() == expected
            && self.history.iter().enumerate().all(|(i, r)| {
                let round = end - expected as u64 + 1 + i as u64;
                let from = (round.saturating_sub(1) % 2) as usize;
                r.round == round
                    && r.donor == from as u64 + 1
                    && (r.choice != GranaryChoice::Keep || r.gift == 0)
                    && (r.gift == 0
                        || (r.stock_before[from] >= 4 + u32::from(r.gift)
                            && r.living[0] > 0
                            && r.living[1] > 0))
                    && r.living
                        .iter()
                        .all(|&n| usize::from(n) <= crate::POPULATION_LIMIT)
                    && (round != 1 || r.balance_after == i32::from(r.gift))
                    && u64::from(r.balance_after.unsigned_abs()) <= round.saturating_mul(6)
                    && r.gift
                        <= if self
                            .crisis_history
                            .iter()
                            .any(|c| c.round < round && round <= c.tension_until)
                        {
                            3
                        } else {
                            6
                        }
                    && r.harvest <= 18
                    && r.spoiled <= 14
                    && r.stock_before[from].checked_sub(u32::from(r.gift))
                        == Some(r.stock_after[from])
                    && r.stock_before[1 - from].checked_add(u32::from(r.gift))
                        == Some(r.stock_after[1 - from])
                    && r.stock_before
                        .iter()
                        .chain(&r.stock_after)
                        .all(|v| *v <= 120)
                    && (i == 0
                        || self.history[i - 1]
                            .balance_after
                            .saturating_add(if from == 0 {
                                i32::from(r.gift)
                            } else {
                                -i32::from(r.gift)
                            })
                            == r.balance_after)
            })
            && self.history.last().map_or(0, |v| v.balance_after) == self.balance
            && self.mandates.iter().flatten().all(|m| m.round == end + 1)
            && self.crisis_mandate.is_none_or(|m| m.round == end + 1)
            && self.crisis_history.len() <= HISTORY
            && self.tension_until <= end.saturating_add(2)
            && self.crisis_history.iter().enumerate().all(|(i, c)| {
                let actor = (c.round % 2) as usize;
                let donor = 1 - actor;
                let attempt = matches!(c.outcome, CrisisOutcome::Success | CrisisOutcome::Failed);
                let previous_tension = if i > 0 {
                    Some(self.crisis_history[i - 1].tension_until)
                } else if self.crisis_history.len() < HISTORY {
                    Some(0)
                } else {
                    None
                };
                c.round > 0
                    && c.round <= end
                    && c.actor == actor as u64 + 1
                    && (i == 0 || self.crisis_history[i - 1].round < c.round)
                    && c.transferred <= 4
                    && (c.model || attempt)
                    && (c.transferred == 0 || c.stock_after[donor] >= 4)
                    && previous_tension.is_none_or(|prev| {
                        if attempt {
                            c.round > prev
                        } else {
                            c.tension_until == prev
                        }
                    })
                    && c.stock_before
                        .iter()
                        .chain(c.stock_after.iter())
                        .all(|n| *n <= 120)
                    && c.stock_before[actor].checked_add(u32::from(c.transferred))
                        == Some(c.stock_after[actor])
                    && c.stock_before[donor].checked_sub(u32::from(c.transferred))
                        == Some(c.stock_after[donor])
                    && (c.outcome == CrisisOutcome::Success) == (c.transferred > 0)
                    && (!matches!(c.outcome, CrisisOutcome::Success | CrisisOutcome::Failed)
                        || (c.reason == CrisisReason::Available
                            && c.tension_until == c.round.saturating_add(2)))
                    && (c.outcome != CrisisOutcome::Averted || c.reason != CrisisReason::Available)
                    && c.tension_until <= c.round.saturating_add(2)
                    && self
                        .history
                        .iter()
                        .find(|r| r.round == c.round)
                        .is_none_or(|r| r.stock_after == c.stock_before)
            })
            && self.crisis_history.last().map_or(0, |c| c.tension_until) == self.tension_until
    }
    fn forecast(&self, round: u64, tribes: &[Tribe], living: [u16; 2]) -> ValleyForecast {
        let from = ((round - 1) % 2) as usize;
        let to = 1 - from;
        let rich = &tribes[from].economy;
        let poor = &tribes[to].economy;
        let harvest = if living[from] > 0 {
            u64::from(rich.capacity())
                .saturating_sub(rich.stock.total())
                .min(18) as u8
        } else {
            0
        };
        let spoiled = poor.stock.food.min(14) as u8;
        let stock_before = [tribes[0].economy.stock.food, tribes[1].economy.stock.food];
        let mut stock_after = stock_before;
        stock_after[from] += u32::from(harvest);
        stock_after[to] -= u32::from(spoiled);
        let owed = if from == 0 {
            self.balance < 0
        } else {
            self.balance > 0
        };
        let target = u32::from(living[to]).clamp(4, 12);
        let need = target.saturating_sub(stock_after[to]);
        let room = u64::from(poor.capacity())
            .saturating_sub(poor.stock.total().saturating_sub(u64::from(spoiled)))
            as u32;
        let gift = if living[from] > 0 && living[to] > 0 {
            (if self.tension_until >= round { 3 } else { 6 })
                .min(stock_after[from].saturating_sub(4))
                .min(need)
                .min(room) as u8
        } else {
            0
        };
        let mut stock_if_share = stock_after;
        stock_if_share[from] -= u32::from(gift);
        stock_if_share[to] += u32::from(gift);
        ValleyForecast {
            round,
            donor: from as u64 + 1,
            settle_tick: round.saturating_mul(COUNCIL_PERIOD),
            living,
            stock_before_harvest: stock_before,
            stock_after_harvest: stock_after,
            harvest,
            spoiled,
            donor_capacity: rich.capacity(),
            donor_minimum_food: 4,
            receiver_capacity: poor.capacity(),
            receiver_room_after_spoilage: room,
            receiver_food_target: target,
            receiver_food_shortfall: need,
            donor_owes_receiver: owed,
            gift_if_share: gift,
            gift_if_reciprocate: if owed { gift } else { 0 },
            stock_if_share,
        }
    }
    pub(crate) fn council(&mut self, tick: u64, tribes: &mut [Tribe], living: [u16; 2]) {
        if !tick.is_multiple_of(COUNCIL_PERIOD) {
            return;
        }
        let round = tick / COUNCIL_PERIOD;
        let quote = self.forecast(round, tribes, living);
        let from = (quote.donor - 1) as usize;
        let to = 1 - from;
        let harvest = quote.harvest;
        let spoiled = quote.spoiled;
        let stock_before = quote.stock_after_harvest;
        tribes[from].economy.stock.food += u32::from(harvest);
        tribes[to].economy.stock.food -= u32::from(spoiled);
        let plan = self.mandates[from].filter(|p| p.round == round);
        let choice = plan.map_or(
            if from == 0 {
                GranaryChoice::Share
            } else {
                GranaryChoice::Reciprocate
            },
            |p| p.choice,
        );
        let gift = match choice {
            GranaryChoice::Keep => 0,
            GranaryChoice::Share => quote.gift_if_share,
            GranaryChoice::Reciprocate => quote.gift_if_reciprocate,
        };
        tribes[from].economy.stock.food -= u32::from(gift);
        tribes[to].economy.stock.food += u32::from(gift);
        self.balance = self.balance.saturating_add(if from == 0 {
            i32::from(gift)
        } else {
            -i32::from(gift)
        });
        let stock_after = [tribes[0].economy.stock.food, tribes[1].economy.stock.food];
        if self.history.len() == HISTORY {
            self.history.remove(0);
        }
        self.history.push(Council {
            round,
            donor: from as u64 + 1,
            choice,
            model: plan.is_some(),
            harvest,
            spoiled,
            stock_before,
            gift,
            stock_after,
            living,
            balance_after: self.balance,
        });
        self.mandates = [None; 2];
    }
}

impl Simulation {
    pub fn valley(&self) -> Option<&Valley> {
        self.valley.as_ref()
    }
    pub fn valley_crisis(&self) -> Option<CrisisQuote> {
        self.valley_crisis_at(self.tick / COUNCIL_PERIOD + 1)
    }
    pub(crate) fn valley_crisis_at(&self, round: u64) -> Option<CrisisQuote> {
        let valley = self.valley.as_ref()?;
        let mut living = [0; 2];
        let mut hungry = [0; 2];
        for r in self.residents() {
            if let Some(id @ (1 | 2)) = r.tribe_id.filter(|_| r.health > 0) {
                let i = (id - 1) as usize;
                living[i] += 1;
                if r.hunger >= 70 && r.food == 0 {
                    hungry[i] += 1;
                }
            }
        }
        Some(valley.crisis_quote(round, &self.tribes, living, hungry))
    }
    pub fn valley_forecast(&self) -> Option<ValleyForecast> {
        let valley = self.valley.as_ref()?;
        let mut living = [0; 2];
        for r in self.residents() {
            if let Some(id @ (1 | 2)) = r.tribe_id.filter(|_| r.health > 0) {
                living[(id - 1) as usize] += 1;
            }
        }
        Some(valley.forecast(self.tick / COUNCIL_PERIOD + 1, &self.tribes, living))
    }
    pub fn valley_demo() -> Result<Self, String> {
        Self::valley_demo_with_ecology(false)
    }

    pub fn playable_valley_demo() -> Result<Self, String> {
        Self::valley_demo_with_ecology(true)
    }

    fn valley_demo_with_ecology(richer: bool) -> Result<Self, String> {
        let mut s = Self::scenario_base(81, 64, 48, richer)?;
        for operation in [
            EditOperation::SetTerrain(Terrain::Grassland),
            EditOperation::SetElevation(1),
        ] {
            s.edit(MapEdit {
                area: EditArea::Rectangle(Rect {
                    x0: 13,
                    y0: 15,
                    x1: 42,
                    y1: 30,
                }),
                operation,
            })
            .map_err(|_| "fields")?;
        }
        Self::start_valley(
            s,
            &[(Species::Human, 8, 20, 22), (Species::Elf, 8, 35, 22)],
            richer,
        )
    }

    pub(crate) fn start_valley(
        mut s: Self,
        camps: &[(Species, u16, u32, u32)],
        richer: bool,
    ) -> Result<Self, String> {
        for &(species, count, x, y) in camps {
            for (dx, dy, res, amount) in [
                (0, 2, Resource::Food, 45),
                (2, 2, Resource::Food, 40),
                (1, 0, Resource::Wood, 90),
                (-1, 0, Resource::Stone, 90),
            ] {
                if richer && res == Resource::Food {
                    continue;
                }
                s.edit(MapEdit {
                    area: EditArea::Brush {
                        x: (x as i32 + dx) as u32,
                        y: (y as i32 + dy) as u32,
                        radius: 0,
                    },
                    operation: EditOperation::SetDeposit(Some(Deposit {
                        resource: res,
                        amount,
                    })),
                })
                .map_err(|_| "field")?;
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
        if s.tribes.len() != 2 {
            return Err("two founding camps required".into());
        }
        for tribe in &mut s.tribes {
            tribe.economy.stock.food = if tribe.id == 1 { 10 } else { 2 };
        }
        s.valley = Some(Valley::default());
        Self::restore(s.snapshot())
    }
}

#[cfg(test)]
mod forecast_tests {
    use super::*;

    #[test]
    fn exact_forecast_matches_settlement_for_distinct_risks_and_choices() {
        let s = Simulation::valley_demo().unwrap();
        for (from_food, to_food, living, balance) in [
            (0, 0, [8, 8], 0),
            (10, 2, [8, 8], -4),
            (10, 40, [8, 8], 0),
            (10, 2, [8, 0], 0),
            (10, 2, [0, 8], -4),
            (10, 2, [4, 12], -4),
        ] {
            for choice in [
                GranaryChoice::Keep,
                GranaryChoice::Share,
                GranaryChoice::Reciprocate,
            ] {
                let mut tribes = s.tribes.clone();
                tribes[0].economy.stock.food = from_food;
                tribes[1].economy.stock.food = to_food;
                let mut valley = Valley {
                    balance,
                    ..Valley::default()
                };
                let quote = valley.forecast(1, &tribes, living);
                valley.mandates[0] = Some(Mandate { round: 1, choice });
                valley.council(60, &mut tribes, living);
                let result = valley.history.last().unwrap();
                let gift = match choice {
                    GranaryChoice::Keep => 0,
                    GranaryChoice::Share => quote.gift_if_share,
                    GranaryChoice::Reciprocate => quote.gift_if_reciprocate,
                };
                assert_eq!(
                    (
                        result.harvest,
                        result.spoiled,
                        result.stock_before,
                        result.gift
                    ),
                    (
                        quote.harvest,
                        quote.spoiled,
                        quote.stock_after_harvest,
                        gift
                    )
                );
                assert_eq!(
                    result.stock_before.iter().sum::<u32>(),
                    result.stock_after.iter().sum::<u32>()
                );
                if gift > 0 {
                    assert!(result.stock_after[0] >= quote.donor_minimum_food);
                }
                if choice == GranaryChoice::Share {
                    assert_eq!(result.stock_after, quote.stock_if_share);
                }
            }
        }
    }
}

#[cfg(test)]
mod crisis_tests {
    use super::*;
    #[test]
    fn crisis_is_a_separate_conserved_settlement_and_old_state_remains_peaceful() {
        let s = Simulation::valley_demo().unwrap();
        let mut tribes = s.tribes.clone();
        tribes[0].economy.stock.food = 20;
        tribes[1].economy.stock.food = 0;
        let mut v = Valley::default();
        v.mandates[0] = Some(Mandate {
            round: 1,
            choice: GranaryChoice::Keep,
        });
        assert!(v.crisis_quote(1, &tribes, [8, 8], [0, 4]).eligible);
        v.crisis_mandate = Some(CrisisMandate {
            round: 1,
            choice: CrisisChoice::Raid,
        });
        v.council(60, &mut tribes, [8, 8]);
        v.settle_crisis(1, 81, &mut tribes, [8, 8], [0, 4], true);
        let gift = v.history.last().unwrap();
        let crisis = v.crisis_history.last().unwrap();
        assert_eq!(gift.gift, 0);
        assert_eq!(gift.stock_after, crisis.stock_before);
        assert_eq!(
            crisis.stock_before.iter().sum::<u32>(),
            crisis.stock_after.iter().sum::<u32>()
        );
        assert!(crisis.transferred <= 4);
        assert_eq!(crisis.actor, 2);
        assert!(v.tension_until > 1);
        assert!(!v.crisis_quote(2, &tribes, [8, 8], [4, 0]).eligible);
        assert_eq!(v.balance, 0);
    }
    #[test]
    fn fixed_world_seed_does_not_permanently_favour_either_receiving_village() {
        let s = Simulation::valley_demo().unwrap();
        for parity in [0, 1] {
            let mut success = false;
            let mut failure = false;
            for round in (1..25).filter(|r| r % 2 == parity) {
                let mut tribes = s.tribes.clone();
                let actor = (round % 2) as usize;
                tribes[actor].economy.stock.food = 0;
                tribes[1 - actor].economy.stock.food = 20;
                let mut v = Valley {
                    crisis_mandate: Some(CrisisMandate {
                        round,
                        choice: CrisisChoice::Raid,
                    }),
                    ..Valley::default()
                };
                v.settle_crisis(round, 81, &mut tribes, [8, 8], [4, 4], true);
                let r = v.crisis_history[0];
                success |= r.outcome == CrisisOutcome::Success;
                failure |= r.outcome == CrisisOutcome::Failed;
            }
            assert!(
                success && failure,
                "each receiver must have both possible results in same seed"
            );
        }
    }
    #[test]
    fn offline_requires_pressure_unreturned_aid_and_no_model_authority() {
        let s = Simulation::valley_demo().unwrap();
        for (controlled, balance, hungry, expected) in [
            (false, -6, [0, 4], true),
            (true, -6, [0, 4], false),
            (false, 0, [0, 4], false),
            (false, -6, [0, 1], false),
        ] {
            let mut tribes = s.tribes.clone();
            tribes[0].economy.stock.food = 20;
            tribes[1].economy.stock.food = 0;
            let mut v = Valley {
                balance,
                ..Valley::default()
            };
            v.settle_crisis(1, 81, &mut tribes, [8, 8], hungry, controlled);
            assert_eq!(!v.crisis_history.is_empty(), expected);
        }
    }
    #[test]
    fn normal_gift_can_avert_raid_and_full_store_or_no_food_blocks_it() {
        let s = Simulation::valley_demo().unwrap();
        let mut tribes = s.tribes.clone();
        tribes[0].economy.stock.food = 24;
        tribes[1].economy.stock.food = 2;
        let mut v = Valley {
            crisis_mandate: Some(CrisisMandate {
                round: 1,
                choice: CrisisChoice::Raid,
            }),
            ..Valley::default()
        };
        v.council(60, &mut tribes, [4, 4]);
        let gift = v.history[0];
        assert_eq!(gift.gift, 4);
        v.settle_crisis(1, 81, &mut tribes, [4, 4], [0, 4], true);
        assert_eq!(v.crisis_history[0].outcome, CrisisOutcome::Averted);
        assert_eq!(v.crisis_history[0].transferred, 0);
        assert_eq!(v.tension_until, 0);
        tribes[0].economy.stock.food = 4;
        tribes[1].economy.stock.food = 0;
        assert_eq!(
            v.crisis_quote(1, &tribes, [4, 4], [0, 4]).reason,
            CrisisReason::NoFood
        );
        tribes[0].economy.stock.food = 20;
        tribes[1].economy.stock.wood = tribes[1].economy.capacity();
        assert_eq!(
            v.crisis_quote(1, &tribes, [4, 4], [0, 4]).reason,
            CrisisReason::NoRoom
        );
    }
    #[test]
    fn restored_crisis_records_reject_forged_cooldown_and_offline_abstention() {
        let s = Simulation::valley_demo().unwrap();
        let mut tribes = s.tribes.clone();
        let mut v = Valley::default();
        for round in 1..=2 {
            let actor = (round % 2) as usize;
            let donor = 1 - actor;
            tribes[actor].economy.stock.food = 0;
            tribes[donor].economy.stock.food = 20;
            v.mandates[donor] = Some(Mandate {
                round,
                choice: GranaryChoice::Keep,
            });
            v.crisis_mandate = Some(CrisisMandate {
                round,
                choice: CrisisChoice::Raid,
            });
            v.council(round * COUNCIL_PERIOD, &mut tribes, [8, 8]);
            v.settle_crisis(round, 81, &mut tribes, [8, 8], [4, 4], true);
        }
        assert!(v.valid(120, &tribes));
        assert_eq!(v.crisis_history[1].outcome, CrisisOutcome::Averted);
        let mut forged = v.clone();
        forged.crisis_history[1].model = false;
        assert!(!forged.valid(120, &tribes));
        let mut forged = v.clone();
        forged.crisis_history[1].outcome = CrisisOutcome::Failed;
        forged.crisis_history[1].reason = CrisisReason::Available;
        forged.crisis_history[1].tension_until = 4;
        forged.tension_until = 4;
        assert!(!forged.valid(120, &tribes));
    }
}
