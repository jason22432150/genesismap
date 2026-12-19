//! The only authority over world state. No clock, renderer, network or filesystem
//! access in this library. One call to step advances one logical tick.
mod map;

use hecs::World;
pub use map::{Terrain, TileEdit, CHUNK_SIDE, DEFAULT_SIDE};
use serde::{Deserialize, Serialize};

pub const POPULATION_LIMIT: usize = 1_000;
pub const QUEUE_LIMIT: usize = 4_096;
pub const SNAPSHOT_VERSION: u32 = 1;
/// Prototype scheduling rate. Changing presentation speed never changes a tick.
pub const TICKS_PER_SECOND: u32 = 10;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Species {
    Human,
    Elf,
    Dwarf,
    Orc,
}

/// Stable, game-owned id; never expose an ECS handle in files or the UI.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Resident {
    pub id: u64,
    pub species: Species,
    pub x: u32,
    pub y: u32,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Command {
    Spawn { species: Species },
    Paint { x: u32, y: u32, terrain: Terrain },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Rejection {
    PopulationLimit,
    OutsideMap,
    TickExhausted,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum EventKind {
    Spawned { id: u64 },
    Painted { x: u32, y: u32, terrain: Terrain },
    Rejected { reason: Rejection },
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Event {
    pub tick: u64,
    pub kind: EventKind,
}

/// The wire format for this prototype; never serialize hecs entities or hash
/// table iteration order. Future format changes require a new schema version.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Snapshot {
    pub version: u32,
    pub seed: u64,
    pub tick: u64,
    pub rng_state: u64,
    pub width: u32,
    pub height: u32,
    pub entities: Vec<Resident>,
    pub edits: Vec<TileEdit>,
    pub pending: Vec<Command>,
}

pub struct Simulation {
    world: World,
    map: map::Map,
    seed: u64,
    tick: u64,
    rng_state: u64,
    pending: Vec<Command>,
}

impl Simulation {
    pub fn new(seed: u64) -> Self {
        Self {
            world: World::new(),
            map: map::Map::new(seed, DEFAULT_SIDE, DEFAULT_SIDE),
            seed,
            tick: 0,
            rng_state: seed,
            pending: Vec::new(),
        }
    }

    /// Work submitted between ticks is applied in FIFO order at the next tick.
    /// No commands are silently discarded when the input queue is full.
    pub fn queue(&mut self, command: Command) -> Result<(), &'static str> {
        if self.tick == u64::MAX {
            return Err("tick counter exhausted");
        }
        if self.pending.len() >= QUEUE_LIMIT {
            return Err("command queue full");
        }
        self.pending.push(command);
        Ok(())
    }

    pub fn tick(&self) -> u64 {
        self.tick
    }
    pub fn population(&self) -> usize {
        self.world.len() as usize
    }
    pub fn terrain_at(&self, x: u32, y: u32) -> Option<Terrain> {
        self.map.tile(x, y)
    }
    /// Returns one clipped chunk of row-major terrain (east, then south).
    /// Nonexistent chunk indices return an empty vector.
    pub fn chunk(&self, cx: u32, cy: u32) -> Vec<Terrain> {
        self.map.chunk(cx, cy)
    }

    fn random(&mut self) -> u64 {
        self.rng_state = self.rng_state.wrapping_add(0x9e37_79b9_7f4a_7c15);
        map::mix(self.rng_state)
    }

    pub fn step(&mut self) -> Vec<Event> {
        let Some(next) = self.tick.checked_add(1) else {
            return vec![Event {
                tick: self.tick,
                kind: EventKind::Rejected {
                    reason: Rejection::TickExhausted,
                },
            }];
        };
        self.tick = next;
        let commands = std::mem::take(&mut self.pending);
        let mut events = Vec::with_capacity(commands.len());
        for command in commands {
            let kind = match command {
                Command::Spawn { species } => {
                    if self.population() >= POPULATION_LIMIT {
                        EventKind::Rejected {
                            reason: Rejection::PopulationLimit,
                        }
                    } else {
                        // No removal exists in schema v1. When introducing it,
                        // persist a monotonic id allocator, not a count.
                        let id = u64::from(self.world.len()) + 1;
                        let x = (self.random() % u64::from(self.map.width)) as u32;
                        let y = (self.random() % u64::from(self.map.height)) as u32;
                        self.world.spawn((Resident { id, species, x, y },));
                        EventKind::Spawned { id }
                    }
                }
                Command::Paint { x, y, terrain } => {
                    if self.map.paint(x, y, terrain) {
                        EventKind::Painted { x, y, terrain }
                    } else {
                        EventKind::Rejected {
                            reason: Rejection::OutsideMap,
                        }
                    }
                }
            };
            events.push(Event {
                tick: self.tick,
                kind,
            });
        }
        events
    }

    pub fn snapshot(&self) -> Snapshot {
        let mut entities: Vec<_> = self
            .world
            .query::<&Resident>()
            .iter()
            .map(|(_, resident)| resident.clone())
            .collect();
        entities.sort_unstable_by_key(|resident| resident.id);
        Snapshot {
            version: SNAPSHOT_VERSION,
            seed: self.seed,
            tick: self.tick,
            rng_state: self.rng_state,
            width: self.map.width,
            height: self.map.height,
            entities,
            edits: self.map.edits(),
            pending: self.pending.clone(),
        }
    }

    /// Validate the complete snapshot before handing out a replacement world.
    pub fn restore(snapshot: Snapshot) -> Result<Self, String> {
        if snapshot.version != SNAPSHOT_VERSION {
            return Err("unsupported simulation schema".into());
        }
        if snapshot.width == 0 || snapshot.height == 0 {
            return Err("empty map dimensions".into());
        }
        if snapshot.entities.len() > POPULATION_LIMIT || snapshot.pending.len() > QUEUE_LIMIT {
            return Err("snapshot exceeds population or queue limit".into());
        }
        if snapshot.tick == u64::MAX && !snapshot.pending.is_empty() {
            return Err("terminal world contains unexecutable commands".into());
        }
        let mut map = map::Map::new(snapshot.seed, snapshot.width, snapshot.height);
        let mut last = None;
        for edit in snapshot.edits {
            let key = (edit.x, edit.y);
            if last.is_some_and(|previous| previous >= key)
                || !map.contains(edit.x, edit.y)
                || map.tile(edit.x, edit.y) == Some(edit.terrain)
            {
                return Err("noncanonical or invalid terrain override".into());
            }
            map.paint(edit.x, edit.y, edit.terrain);
            last = Some(key);
        }
        let mut world = World::new();
        for (i, resident) in snapshot.entities.into_iter().enumerate() {
            if resident.id != i as u64 + 1 || !map.contains(resident.x, resident.y) {
                return Err("invalid resident id/order/position".into());
            }
            world.spawn((resident,));
        }
        Ok(Self {
            world,
            map,
            seed: snapshot.seed,
            tick: snapshot.tick,
            rng_state: snapshot.rng_state,
            pending: snapshot.pending,
        })
    }
}
