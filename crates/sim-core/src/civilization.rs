//! Bounded social and political decisions, evaluated against live game state.
use crate::*;
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

const MEMORIES: usize = 8;
const HISTORY: usize = 96;
const BONDS: usize = 4000;
const SOCIAL_PERIOD: u64 = 30;
const CIVIC_PERIOD: u64 = 100;
macro_rules! words {
 ($n:ident {$($v:ident),+}) => {
  #[derive(Clone,Copy,Debug,PartialEq,Eq,Serialize,Deserialize)]
  #[serde(rename_all="snake_case")] pub enum $n {$($v),+}
 };
}
words!(SocialChoice {
    Befriend,
    Betray,
    Court,
    Care
});
words!(CivilizationChoice {
    Trade,
    Pact,
    Betray,
    Peace,
    Faith,
    FoundNation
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
    Succession
});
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
    pub leader: Option<u64>,
    pub faith: Faith,
    pub legitimacy: u8,
    pub last_decision: u64,
    pub last_model_decision: u64,
}
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Civilization {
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
    fn social(
        &mut self,
        residents: &mut [Resident],
        tick: u64,
        id: u64,
        choice: SocialChoice,
        model: bool,
    ) -> bool {
        let Some(i) = residents.iter().position(|r| r.id == id && r.health > 0) else {
            return false;
        };
        let Some(person) = self.people.get(&id) else {
            return false;
        };
        let last = if model {
            person.last_model_decision
        } else {
            person.last_decision
        };
        if last != 0 && tick.saturating_sub(last) < SOCIAL_PERIOD {
            return false;
        }
        let r = &residents[i];
        let choice_target = residents
            .iter()
            .enumerate()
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
            .map(|(j, _)| j);
        let Some(j) = choice_target else { return false };
        let target = residents[j].id;
        let (action, delta, amount) = match choice {
            SocialChoice::Befriend => (StoryAction::Befriend, 12, 12),
            SocialChoice::Court => (StoryAction::Court, 16, 16),
            SocialChoice::Care => (StoryAction::Care, 12, 1),
            SocialChoice::Betray => (StoryAction::Betray, -35, -35),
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
            && self.history.len() <= HISTORY
            && self.history.windows(2).all(|w| w[0].tick <= w[1].tick)
            && self.history.iter().all(story)
    }
}

impl Simulation {
    pub fn civilization(&self) -> Option<&Civilization> {
        self.civilization.as_ref()
    }
    pub fn civilization_demo() -> Result<Self, String> {
        let mut s = Self::with_ecology(971, 80, 64).map_err(|_| "dimensions")?;
        for (species, x, y) in [
            (Species::Human, 20, 22),
            (Species::Elf, 40, 22),
            (Species::Dwarf, 30, 41),
        ] {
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
                count: 12,
                x,
                y,
            })?;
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
        let residents = s.residents();
        for i in 0..s.tribes.len() {
            let id = s.tribes[i].id;
            let (x, y) = (s.tribes[i].x, s.tribes[i].y);
            for building in [Building::Settlement, Building::Warehouse] {
                let mut success = false;
                'plots: for dy in -2i32..=1 {
                    for dx in -2i32..=1 {
                        let action = TribeAction::BuildAt {
                            tribe_id: id,
                            building,
                            x: (x as i32 + dx) as u32,
                            y: (y as i32 + dy) as u32,
                        };
                        let event = economy::apply(&mut s.map, &mut s.tribes, &residents, action);
                        if !matches!(event, EconomyEvent::Rejected { .. }) {
                            success = true;
                            break 'plots;
                        }
                    }
                }
                if !success {
                    return Err(format!(
                        "no starting plot for village {id} building {building:?}"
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
        s.civilization = Some(c);
        s.combat_enabled = true;
        Self::restore(s.snapshot())
    }
    pub(crate) fn social_decision(&mut self, id: u64, choice: SocialChoice, model: bool) -> bool {
        let Some(c) = self.civilization.as_mut() else {
            return false;
        };
        let mut r: Vec<_> = self
            .world
            .query::<&Resident>()
            .iter()
            .map(|(h, r)| (h, r.clone()))
            .collect();
        r.sort_unstable_by_key(|(_, r)| r.id);
        let mut people: Vec<_> = r.iter().map(|(_, r)| r.clone()).collect();
        if !c.social(&mut people, self.tick, id, choice, model) {
            return false;
        }
        for ((h, _), person) in r.into_iter().zip(people) {
            *self.world.get::<&mut Resident>(h).expect("living resident") = person;
        }
        true
    }
    pub(crate) fn civic_decision(
        &mut self,
        id: u64,
        choice: CivilizationChoice,
        model: bool,
        events: &mut Vec<EventKind>,
    ) -> bool {
        if self.civilization.is_none() {
            return false;
        }
        let residents = self.residents();
        let Some(c) = self.civilization.as_mut() else {
            return false;
        };
        let Some(culture) = c.cultures.get(&id) else {
            return false;
        };
        let last = if model {
            culture.last_model_decision
        } else {
            culture.last_decision
        };
        if !living(&residents, id) || (last != 0 && self.tick.saturating_sub(last) < CIVIC_PERIOD) {
            return false;
        }
        let mut others: Vec<_> = self
            .tribes
            .iter()
            .filter(|t| t.id != id && living(&residents, t.id))
            .map(|t| t.id)
            .collect();
        let source = &self.tribes[(id - 1) as usize];
        others.sort_by_key(|&other| {
            let t = &self.tribes[(other - 1) as usize];
            (distance(source.x, source.y, t.x, t.y), other)
        });
        let mut target = 0;
        let mut amount = 0;
        let action = match choice {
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
                let items = [
                    Commodity::Food,
                    Commodity::Wood,
                    Commodity::Stone,
                    Commodity::Planks,
                ];
                'targets: for other in others {
                    if self.relations.status(id, other) == RelationStatus::Hostile {
                        continue;
                    }
                    for offer in items {
                        for request in items {
                            if offer == request {
                                continue;
                            }
                            let a = &self.tribes[(id - 1) as usize].economy.stock;
                            let b = &self.tribes[(other - 1) as usize].economy.stock;
                            if a.count(offer) < a.count(request).saturating_add(4)
                                || b.count(request) < b.count(offer).saturating_add(4)
                            {
                                continue;
                            }
                            let event = economy::apply(
                                &mut self.map,
                                &mut self.tribes,
                                &residents,
                                TribeAction::Trade {
                                    from: id,
                                    to: other,
                                    offer,
                                    offer_count: 2,
                                    request,
                                    request_count: 2,
                                },
                            );
                            if !matches!(event, EconomyEvent::Rejected { .. }) {
                                events.push(EventKind::Economy { event });
                                target = other;
                                amount = 2;
                                break 'targets;
                            }
                        }
                    }
                }
                if target == 0 {
                    return false;
                }
                StoryAction::Trade
            }
            _ => {
                for other in others {
                    let status = self.relations.status(id, other);
                    let kind = match (choice, status) {
                        (CivilizationChoice::Pact, RelationStatus::Neutral) => DiplomaticKind::Pact,
                        (CivilizationChoice::Betray, RelationStatus::Allied) => {
                            DiplomaticKind::Betray
                        }
                        (CivilizationChoice::Betray, RelationStatus::Neutral) => {
                            DiplomaticKind::DeclareWar
                        }
                        (CivilizationChoice::Peace, RelationStatus::Hostile) => {
                            DiplomaticKind::Peace
                        }
                        _ => continue,
                    };
                    let action = DiplomaticAction {
                        actor: id,
                        target: other,
                        kind,
                    };
                    let event = self.relations.decide(
                        &self.tribes,
                        |t| living(&residents, t),
                        action,
                        self.tick,
                        if model {
                            DiplomaticOrigin::Model
                        } else {
                            DiplomaticOrigin::LocalRules
                        },
                    );
                    if matches!(event, DiplomaticEvent::Changed { .. }) {
                        events.push(EventKind::Diplomacy { event });
                        target = other;
                        break;
                    }
                }
                if target == 0 {
                    return false;
                }
                match choice {
                    CivilizationChoice::Pact => StoryAction::Pact,
                    CivilizationChoice::Peace => StoryAction::Peace,
                    _ => StoryAction::Betray,
                }
            }
        };
        let culture = c.cultures.get_mut(&id).unwrap();
        culture.last_decision = self.tick;
        if model {
            culture.last_model_decision = self.tick;
        }
        culture.legitimacy = if action == StoryAction::Betray {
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
    pub(crate) fn civilization_step(&mut self, kinds: &mut Vec<EventKind>) {
        if self.civilization.is_none() {
            return;
        }
        let residents = self.residents();
        let Some(c) = self.civilization.as_mut() else {
            return;
        };
        c.sync(&residents, &self.tribes, self.tick, self.seed, kinds);
        // Stagger citizens by stable ID, and prioritize genuine needs/relationships.
        for r in &residents {
            if !self.tick.wrapping_add(r.id).is_multiple_of(SOCIAL_PERIOD) {
                continue;
            }
            let p = &self.civilization.as_ref().unwrap().people[&r.id];
            let tribe_faith = r
                .tribe_id
                .and_then(|id| self.civilization.as_ref().unwrap().cultures.get(&id))
                .map(|c| c.faith);
            let choices =
                if tribe_faith == Some(Faith::Hearth) || p.temperament == Temperament::Generous {
                    [
                        SocialChoice::Care,
                        SocialChoice::Court,
                        SocialChoice::Befriend,
                    ]
                } else if p.temperament == Temperament::Ambitious && r.hunger > 55 {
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
