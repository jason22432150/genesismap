//! Independent, deterministic animal population. Events are public game outcomes,
//! not model decisions. The original regional wildlife yield is moved into an
//! animal once; ordinary map and village harvests cannot collect living stock.
use crate::{
    foraging::neighbors,
    map::{mix, Map},
    Terrain,
};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeSet, VecDeque};

pub const WILDLIFE_LIMIT: usize = 512;
const HISTORY_LIMIT: usize = 128;
const MAX_ANIMAL_ID: u64 = (1 << 53) - 1;
const REGION: u32 = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AnimalSpecies {
    Rabbit,
    Deer,
    Boar,
    Fish,
}
impl AnimalSpecies {
    fn aquatic(self) -> bool {
        self == Self::Fish
    }
    fn hp(self) -> u16 {
        match self {
            Self::Rabbit => 6,
            Self::Deer => 9,
            Self::Boar => 12,
            Self::Fish => 4,
        }
    }
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AnimalState {
    Idle,
    Wandering,
    Fleeing,
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Animal {
    pub id: u64,
    pub species: AnimalSpecies,
    pub x: u32,
    pub y: u32,
    pub health: u16,
    pub max_health: u16,
    pub state: AnimalState,
    origin: (u32, u32),
    food: u16,
    threat: Option<(u32, u32)>,
    afraid_until: u64,
}
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AnimalEventType {
    Hit,
    Harvested,
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct AnimalEvent {
    pub tick: u64,
    #[serde(rename = "type")]
    pub kind: AnimalEventType,
    pub resident_id: u64,
    pub animal_id: u64,
    pub species: AnimalSpecies,
    pub food: u16,
    pub x: u32,
    pub y: u32,
}
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Wildlife {
    pub animals: Vec<Animal>,
    pub events: VecDeque<AnimalEvent>,
    next_id: u64,
}
impl Default for Wildlife {
    fn default() -> Self {
        Self {
            animals: Vec::new(),
            events: VecDeque::new(),
            next_id: 1,
        }
    }
}
type Point = (u32, u32);
fn dist(a: Point, b: Point) -> u32 {
    a.0.abs_diff(b.0) + a.1.abs_diff(b.1)
}
fn region(p: Point) -> Point {
    (p.0 / REGION, p.1 / REGION)
}
fn habitat(map: &Map, p: Point, species: AnimalSpecies) -> bool {
    map.animal_tile_open(p.0, p.1)
        && map.tile(p.0, p.1).is_some_and(|tile| {
            if species.aquatic() {
                tile.terrain == Terrain::River
            } else {
                matches!(
                    tile.terrain,
                    Terrain::Forest | Terrain::Grassland | Terrain::Mana | Terrain::Mountain
                )
            }
        })
}
impl Wildlife {
    pub(crate) fn validate(&self, map: &Map, tick: u64, next_resident: u64) -> bool {
        let mut regions = BTreeSet::new();
        let mut occupied = BTreeSet::new();
        let mut seen_events = std::collections::BTreeMap::new();
        let mut ended = BTreeSet::new();
        self.next_id > 0
            && self.next_id <= MAX_ANIMAL_ID + 1
            && self.animals.len() <= WILDLIFE_LIMIT
            && self.animals.iter().filter(|a| a.species.aquatic()).count() <= 128
            && self.animals.iter().filter(|a| !a.species.aquatic()).count() <= 384
            && self.events.len() <= HISTORY_LIMIT
            && self.animals.windows(2).all(|a| a[0].id < a[1].id)
            && self.animals.iter().all(|a| {
                a.id > 0
                    && a.id < self.next_id
                    && a.health > 0
                    && a.health <= a.max_health
                    && a.max_health == a.species.hp()
                    && a.food > 0
                    && a.food <= 10
                    && habitat(map, (a.x, a.y), a.species)
                    && a.origin.0 < map.width.div_ceil(REGION)
                    && a.origin.1 < map.height.div_ceil(REGION)
                    && regions.insert((a.origin, a.species.aquatic()))
                    && occupied.insert((a.x, a.y))
                    && a.threat.is_none_or(|p| map.contains(p.0, p.1))
                    && a.afraid_until <= tick.saturating_add(24)
                    && (a.state != AnimalState::Fleeing
                        || (a.threat.is_some() && a.afraid_until >= tick))
            })
            && self.events.iter().all(|e| {
                e.tick <= tick
                    && e.resident_id > 0
                    && e.resident_id < next_resident
                    && e.animal_id > 0
                    && e.animal_id < self.next_id
                    && map.contains(e.x, e.y)
                    && !ended.contains(&e.animal_id)
                    && seen_events.entry(e.animal_id).or_insert(e.species) == &e.species
                    && self
                        .animals
                        .iter()
                        .find(|a| a.id == e.animal_id)
                        .is_none_or(|a| {
                            a.species == e.species && e.kind != AnimalEventType::Harvested
                        })
                    && (e.kind != AnimalEventType::Harvested || ended.insert(e.animal_id))
                    && match e.kind {
                        AnimalEventType::Hit => e.food == 0,
                        AnimalEventType::Harvested => e.food > 0 && e.food <= 10,
                    }
            })
            && self
                .events
                .iter()
                .zip(self.events.iter().skip(1))
                .all(|(a, b)| a.tick <= b.tick)
    }
    pub(crate) fn remove_invalid(&mut self, map: &Map) {
        self.animals.retain(|a| habitat(map, (a.x, a.y), a.species));
    }
    fn create(&mut self, species: AnimalSpecies, p: Point, food: u16) {
        if self.next_id > MAX_ANIMAL_ID {
            return;
        }
        self.animals.push(Animal {
            id: self.next_id,
            species,
            x: p.0,
            y: p.1,
            health: species.hp(),
            max_health: species.hp(),
            state: AnimalState::Idle,
            origin: region(p),
            food,
            threat: None,
            afraid_until: 0,
        });
        self.next_id += 1;
    }
    pub(crate) fn advance(&mut self, map: &mut Map, seed: u64, tick: u64) {
        self.remove_invalid(map);
        let mut occupied: BTreeSet<Point> = self.animals.iter().map(|a| (a.x, a.y)).collect();
        for a in &mut self.animals {
            if a.afraid_until <= tick && a.state == AnimalState::Fleeing {
                a.state = AnimalState::Idle;
                a.threat = None;
            }
            if !tick.wrapping_add(a.id).is_multiple_of(8) {
                continue;
            }
            let p = (a.x, a.y);
            let n = mix(seed ^ tick.rotate_left(18) ^ a.id.wrapping_mul(0x9e3779b97f4a7c15));
            let fleeing = a.state == AnimalState::Fleeing;
            if !fleeing && n.is_multiple_of(4) {
                a.state = AnimalState::Idle;
                continue;
            }
            let mut options = neighbors(p)
                .into_iter()
                .flatten()
                .filter(|q| habitat(map, *q, a.species) && !occupied.contains(q))
                .collect::<Vec<_>>();
            if let Some(threat) = a.threat.filter(|_| fleeing) {
                options.retain(|q| dist(*q, threat) > dist(p, threat));
                options.sort_by_key(|q| {
                    (
                        std::cmp::Reverse(dist(*q, threat)),
                        mix(n ^ u64::from(q.0).rotate_left(32) ^ u64::from(q.1)),
                    )
                });
            }
            if !options.is_empty() {
                let q = if fleeing {
                    options[0]
                } else {
                    options[(n as usize) % options.len()]
                };
                occupied.remove(&p);
                occupied.insert(q);
                a.x = q.0;
                a.y = q.1;
                if !fleeing {
                    a.state = AnimalState::Wandering
                }
            } else if !fleeing {
                a.state = AnimalState::Idle
            }
        }
        if tick <= 1 || self.animals.len() >= WILDLIFE_LIMIT || self.next_id > MAX_ANIMAL_ID {
            return;
        }
        let mut land_count = self.animals.iter().filter(|a| !a.species.aquatic()).count();
        let mut fish_count = self.animals.len() - land_count;
        let mut slots: BTreeSet<_> = self
            .animals
            .iter()
            .map(|a| (a.origin, a.species.aquatic()))
            .collect();
        // Bounded, seeded region probes. Existing natural stock is transferred
        // rather than duplicated. No full-map scan or fixed respawn timer.
        let richer = map.richer_ecology_enabled();
        let probes = if richer { 12 } else { 8 };
        for i in 0..probes {
            if self.animals.len() >= WILDLIFE_LIMIT || self.next_id > MAX_ANIMAL_ID {
                break;
            }
            let n = mix(seed ^ tick.wrapping_mul(0xd6e8feb86659fd93) ^ i);
            let r = (
                (n as u32) % map.width.div_ceil(REGION),
                ((n >> 32) as u32) % map.height.div_ceil(REGION),
            );
            if let Some(p) = map.wildlife_source(r).filter(|p| {
                land_count < 384 && !slots.contains(&(r, false)) && !occupied.contains(p)
            }) {
                let species = match (n >> 12) % 3 {
                    0 => AnimalSpecies::Rabbit,
                    1 => AnimalSpecies::Deer,
                    _ => AnimalSpecies::Boar,
                };
                if habitat(map, p, species) {
                    let food = map.claim_wildlife(p);
                    if food > 0 {
                        self.create(species, p, food);
                        land_count += 1;
                        slots.insert((r, false));
                        occupied.insert(p);
                    }
                }
            }
            // Richer water lottery is independent of the region's low bits;
            // otherwise power-of-two maps accidentally confine fish probes to
            // a few columns. Legacy saves retain their exact old sequence.
            let fish_spawn = if richer {
                mix(n ^ 0x658d_34ef_f0ac_91ab).is_multiple_of(24)
            } else {
                n.is_multiple_of(32)
            };
            if fish_count < 128 && !slots.contains(&(r, true)) && fish_spawn {
                let p = (
                    r.0 * REGION + ((n >> 9) as u32 & 7),
                    r.1 * REGION + ((n >> 17) as u32 & 7),
                );
                if habitat(map, p, AnimalSpecies::Fish) && !occupied.contains(&p) {
                    self.create(AnimalSpecies::Fish, p, 4);
                    fish_count += 1;
                    slots.insert((r, true));
                    occupied.insert(p);
                }
            }
        }
    }
    /// Transfer a living nearby land animal out of wild population, once.
    /// The domestic herd owns the animal after capture; no meat is awarded.
    pub(crate) fn capture_near(
        &mut self,
        site: Point,
        species: Option<AnimalSpecies>,
    ) -> Option<(Point, AnimalSpecies)> {
        let index = self.animals.iter().position(|a| {
            !a.species.aquatic()
                && a.health == a.max_health
                && dist((a.x, a.y), site) <= 1
                && species.is_none_or(|s| s == a.species)
        })?;
        let animal = self.animals.remove(index);
        Some(((animal.x, animal.y), animal.species))
    }

    pub(crate) fn local_candidates(&self, from: Point) -> Vec<(u64, Point)> {
        self.animals
            .iter()
            .filter(|a| dist((a.x, a.y), from) <= 9)
            .map(|a| (a.id, (a.x, a.y)))
            .collect()
    }
    pub(crate) fn interact(
        &mut self,
        id: u64,
        resident: u64,
        at: Point,
        room: u16,
        tick: u64,
    ) -> Option<u16> {
        let i = self.animals.iter().position(|a| a.id == id)?;
        let a = &mut self.animals[i];
        if dist(at, (a.x, a.y)) > 1 || room < a.food {
            return None;
        }
        a.health = a.health.saturating_sub(3);
        let done = a.health == 0;
        let event = AnimalEvent {
            tick,
            kind: if done {
                AnimalEventType::Harvested
            } else {
                AnimalEventType::Hit
            },
            resident_id: resident,
            animal_id: a.id,
            species: a.species,
            food: if done { a.food } else { 0 },
            x: a.x,
            y: a.y,
        };
        let food = event.food;
        self.events.push_back(event);
        while self.events.len() > HISTORY_LIMIT {
            self.events.pop_front();
        }
        if done {
            self.animals.remove(i);
        } else {
            a.state = AnimalState::Fleeing;
            a.threat = Some(at);
            a.afraid_until = tick.saturating_add(24);
        }
        Some(food)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{EcologyKind, EditArea, EditOperation, MapEdit, Rect, Resource};
    #[test]
    fn living_regional_stock_is_not_gatherable_by_any_ordinary_resource_path() {
        let mut map = Map::new(27, 96, 96);
        map.enable_ecology();
        map.enable_wildlife();
        map.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: 0,
                y0: 0,
                x1: 95,
                y1: 95,
            }),
            operation: EditOperation::SetTerrain(Terrain::Grassland),
        })
        .unwrap();
        let p = (0..96)
            .flat_map(|y| (0..96).map(move |x| (x, y)))
            .find(|&(x, y)| {
                map.ecology_at(x, y)
                    .is_some_and(|v| v.kind == EcologyKind::Wildlife && v.available > 0)
            })
            .unwrap();
        let old = map.ecology_at(p.0, p.1).unwrap().available;
        assert_eq!(map.food_at(p.0, p.1), 0);
        assert_eq!(map.take_food(p.0, p.1, 1), 0);
        assert_eq!(map.take_resource(p.0, p.1, Resource::Food, 10), 0);
        assert_eq!(map.claim_wildlife(p), old);
        assert_eq!(map.claim_wildlife(p), 0);
    }
    #[test]
    fn livestock_capture_removes_exact_living_animal_without_food_or_fish() {
        let mut w = Wildlife::default();
        w.create(AnimalSpecies::Rabbit, (7, 7), 8);
        w.create(AnimalSpecies::Fish, (7, 7), 4);
        w.create(AnimalSpecies::Deer, (15, 15), 12);
        assert_eq!(w.capture_near((7, 7), Some(AnimalSpecies::Fish)), None);
        assert_eq!(w.capture_near((7, 7), Some(AnimalSpecies::Deer)), None);
        assert_eq!(
            w.capture_near((7, 7), None),
            Some(((7, 7), AnimalSpecies::Rabbit))
        );
        assert_eq!(w.capture_near((7, 7), None), None);
        assert_eq!(w.animals.len(), 2);
        assert!(w.events.is_empty());
    }
    #[test]
    fn actual_contact_reduces_hp_and_flees_before_single_food_result() {
        let mut map = Map::new(1, 16, 16);
        map.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: 0,
                y0: 0,
                x1: 15,
                y1: 15,
            }),
            operation: EditOperation::SetTerrain(Terrain::Grassland),
        })
        .unwrap();
        let mut w = Wildlife::default();
        w.create(AnimalSpecies::Boar, (7, 7), 10);
        let id = w.animals[0].id;
        assert_eq!(w.interact(id, 1, (7, 6), 16, 1), Some(0));
        assert_eq!(w.animals[0].health, 9);
        assert_eq!(w.animals[0].state, AnimalState::Fleeing);
        // At its scheduled native movement, escape strictly increases its
        // distance from the observed threat where a legal cell is available.
        w.advance(&mut map, 1, 7);
        let a = &w.animals[0];
        assert!(dist((a.x, a.y), (7, 6)) > 1);
        let p = (a.x, a.y);
        assert_eq!(w.interact(id, 1, p, 16, 8), Some(0));
        assert_eq!(w.interact(id, 1, p, 16, 12), Some(0));
        assert_eq!(w.interact(id, 1, p, 16, 16), Some(10));
        assert_eq!(w.interact(id, 1, p, 16, 20), None);
        assert_eq!(w.events.iter().map(|e| e.food).sum::<u16>(), 10);
    }
}
