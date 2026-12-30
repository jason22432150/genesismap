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
    pub(crate) fn council(&mut self, tick: u64, tribes: &mut [Tribe], living: [u16; 2]) {
        if !tick.is_multiple_of(COUNCIL_PERIOD) {
            return;
        }
        let round = tick / COUNCIL_PERIOD;
        let from = ((round - 1) % 2) as usize;
        let to = 1 - from;
        let rich = &mut tribes[from].economy;
        let harvest = if living[from] > 0 {
            (u64::from(rich.capacity()).saturating_sub(rich.stock.total())).min(18) as u8
        } else {
            0
        };
        rich.stock.food += u32::from(harvest);
        let poor = &mut tribes[to].economy;
        let spoiled = poor.stock.food.min(14) as u8;
        poor.stock.food -= u32::from(spoiled);
        let stock_before = [tribes[0].economy.stock.food, tribes[1].economy.stock.food];
        let owed = if from == 0 {
            self.balance < 0
        } else {
            self.balance > 0
        };
        let plan = self.mandates[from].filter(|p| p.round == round);
        // West keeps four rations but helps without a prior debt. East normally
        // repays gifts; if its neighbour has never helped it keeps a buffer.
        let choice = plan.map_or(
            if from == 0 {
                GranaryChoice::Share
            } else {
                GranaryChoice::Reciprocate
            },
            |p| p.choice,
        );
        let neighbour_need = u32::from(living[to])
            .clamp(4, 12)
            .saturating_sub(stock_before[to]);
        let room =
            (u64::from(tribes[to].economy.capacity()) - tribes[to].economy.stock.total()) as u32;
        let willing =
            choice == GranaryChoice::Share || (choice == GranaryChoice::Reciprocate && owed);
        let mut gift = 0;
        if willing && living[from] > 0 && living[to] > 0 {
            gift = 6
                .min(stock_before[from].saturating_sub(4))
                .min(neighbour_need)
                .min(room) as u8;
            tribes[from].economy.stock.food -= u32::from(gift);
            tribes[to].economy.stock.food += u32::from(gift);
        }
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
