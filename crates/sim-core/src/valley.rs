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
#[derive(Clone, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Valley {
    /// Positive: the west gave more than it received. Negative: east gave more.
    pub balance: i32,
    pub mandates: [Option<Mandate>; 2],
    pub history: Vec<Council>,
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

impl Valley {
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
                    && r.gift <= 6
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
            6.min(stock_after[from].saturating_sub(4))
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
        let mut s = Self::with_scenario_ecology(81, 64, 48).map_err(|_| "dimensions")?;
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
        Self::start_valley(s, &[(Species::Human, 8, 20, 22), (Species::Elf, 8, 35, 22)])
    }

    pub(crate) fn start_valley(
        mut s: Self,
        camps: &[(Species, u16, u32, u32)],
    ) -> Result<Self, String> {
        for &(species, count, x, y) in camps {
            for (dx, dy, res, amount) in [
                (0, 2, Resource::Food, 45),
                (2, 2, Resource::Food, 40),
                (1, 0, Resource::Wood, 90),
                (-1, 0, Resource::Stone, 90),
            ] {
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
