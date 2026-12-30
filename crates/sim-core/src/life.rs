//! Prototype physiology and deterministic same-species pairing. The durations
//! are compressed simulation ticks, not a commitment to final gameplay balance.
use crate::{EventKind, Navigation, Resident, Species};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

pub const NEED_MAX: u16 = 100;
pub const MAX_CARRIED_FOOD: u16 = 16;
const REPRODUCTION_COOLDOWN: u16 = 180;

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Activity {
    #[default]
    Idle,
    Exploring,
    SeekingFood,
    Gathering,
    Eating,
    Resting,
    Working,
    Fighting,
    Withdrawing,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DeathCause {
    Starvation,
    Exhaustion,
    OldAge,
    Combat,
}

#[derive(Clone, Copy)]
pub(crate) struct Profile {
    pub(crate) adult_at: u32,
    pub(crate) max_age: u32,
    hunger_increment: u16,
    energy_cost: u16,
}

impl Species {
    pub(crate) fn profile(self) -> Profile {
        match self {
            Self::Human => Profile {
                adult_at: 80,
                max_age: 960,
                hunger_increment: 6,
                energy_cost: 4,
            },
            Self::Elf => Profile {
                adult_at: 100,
                max_age: 1440,
                hunger_increment: 5,
                energy_cost: 3,
            },
            Self::Dwarf => Profile {
                adult_at: 90,
                max_age: 1200,
                hunger_increment: 6,
                energy_cost: 3,
            },
            Self::Orc => Profile {
                adult_at: 60,
                max_age: 800,
                hunger_increment: 7,
                energy_cost: 4,
            },
        }
    }

    pub fn adulthood_ticks(self) -> u32 {
        self.profile().adult_at
    }
    pub fn lifespan_ticks(self) -> u32 {
        self.profile().max_age
    }
}

impl Resident {
    pub(crate) fn newborn(id: u64, species: Species, x: u32, y: u32) -> Self {
        Self {
            id,
            species,
            x,
            y,
            age_ticks: 0,
            hunger: 0,
            energy: NEED_MAX,
            health: NEED_MAX,
            reproduction_cooldown: 0,
            food: 0,
            activity: Activity::Idle,
            nav: Navigation::default(),
            food_knowledge: crate::FoodKnowledge::default(),
            tribe_id: None,
            combat_duty: crate::CombatDuty::default(),
        }
    }

    pub fn is_adult(&self) -> bool {
        self.age_ticks >= self.species.adulthood_ticks()
    }

    pub(crate) fn valid_life(&self, width: u32, height: u32) -> bool {
        self.age_ticks < self.species.lifespan_ticks()
            && self.hunger <= NEED_MAX
            && self.energy <= NEED_MAX
            && (1..=NEED_MAX).contains(&self.health)
            && self.reproduction_cooldown <= REPRODUCTION_COOLDOWN
            && self.food <= MAX_CARRIED_FOOD
            && self.nav.valid(self.x, self.y, width, height)
    }

    pub(crate) fn age_tick(&mut self) -> Option<DeathCause> {
        let profile = self.species.profile();
        self.age_ticks += 1;
        self.reproduction_cooldown = self.reproduction_cooldown.saturating_sub(1);
        if self.age_ticks >= profile.max_age {
            return Some(DeathCause::OldAge);
        }
        if !self.age_ticks.is_multiple_of(crate::TICKS_PER_SECOND) {
            return None;
        }
        self.hunger = self
            .hunger
            .saturating_add(profile.hunger_increment)
            .min(NEED_MAX);
        self.energy = self.energy.saturating_sub(profile.energy_cost);
        let starving = self.hunger >= 95;
        let exhausted = self.energy == 0;
        if starving {
            self.health = self.health.saturating_sub(15);
        }
        if exhausted {
            self.health = self.health.saturating_sub(10);
        }
        if !starving && !exhausted && self.hunger <= 30 && self.energy >= 60 {
            self.health = self.health.saturating_add(2).min(NEED_MAX);
        }
        if self.health == 0 {
            return Some(if starving {
                DeathCause::Starvation
            } else {
                DeathCause::Exhaustion
            });
        }
        None
    }

    fn ready_to_pair(&self) -> bool {
        self.is_adult()
            && self.reproduction_cooldown == 0
            && self.hunger <= 35
            && self.energy >= 55
            && self.health >= 70
    }

    fn apply_reproduction_cost(&mut self) {
        self.reproduction_cooldown = REPRODUCTION_COOLDOWN;
        self.hunger = (self.hunger + 15).min(NEED_MAX);
        self.energy = self.energy.saturating_sub(20);
    }
}

/// Deterministic (input sorted by stable resident ID) and capped. Pairing
/// requires both adults to be on passable cells plus same tile or cardinal adjacency.
pub(crate) fn reproduce(
    residents: &mut [Resident],
    available: usize,
    mut allocate: impl FnMut() -> Option<u64>,
    passable: impl Fn(u32, u32) -> bool,
    paired: impl Fn(u64, u64) -> bool,
    events: &mut Vec<EventKind>,
) -> Vec<Resident> {
    if available == 0 {
        return Vec::new();
    }
    let mut candidates = BTreeMap::<(Species, Option<u64>, u32, u32), BTreeSet<usize>>::new();
    for (index, resident) in residents.iter().enumerate() {
        if resident.ready_to_pair() && passable(resident.x, resident.y) {
            candidates
                .entry((resident.species, resident.tribe_id, resident.x, resident.y))
                .or_default()
                .insert(index);
        }
    }
    let mut born = Vec::with_capacity(available.min(residents.len() / 2));
    // Indices refer to stable ID order, not ECS handles or hash iteration order.
    for index in 0..residents.len() {
        if born.len() == available {
            break;
        }
        let Resident {
            species,
            tribe_id,
            x,
            y,
            ..
        } = residents[index];
        if !candidates
            .get_mut(&(species, tribe_id, x, y))
            .is_some_and(|set| set.remove(&index))
        {
            continue;
        }
        let positions = [
            Some((x, y)),
            x.checked_sub(1).map(|x| (x, y)),
            x.checked_add(1).map(|x| (x, y)),
            y.checked_sub(1).map(|y| (x, y)),
            y.checked_add(1).map(|y| (x, y)),
        ];
        let partner = positions
            .into_iter()
            .flatten()
            .filter_map(|(x, y)| {
                candidates
                    .get(&(species, tribe_id, x, y))
                    .and_then(|set| {
                        set.iter()
                            .find(|&&j| paired(residents[index].id, residents[j].id))
                    })
                    .copied()
            })
            .min();
        let Some(partner) = partner else {
            continue;
        };
        let Some(id) = allocate() else {
            break;
        };
        let other = &residents[partner];
        candidates
            .get_mut(&(species, tribe_id, other.x, other.y))
            .expect("partner group exists")
            .remove(&partner);
        let (parent, other_parent) = (residents[index].id, residents[partner].id);
        residents[index].apply_reproduction_cost();
        residents[partner].apply_reproduction_cost();
        let mut child = Resident::newborn(id, species, x, y);
        child.tribe_id = tribe_id;
        born.push(child);
        events.push(EventKind::Born {
            id,
            parent,
            other_parent,
        });
    }
    born
}
