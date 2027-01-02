//! Godot is a view/controller. All authoritative mutations go through genesis-core.
mod ai_dialogue;
mod ai_meeting;
mod ai_runtime;
mod ai_thinking;
mod ai_transcript;
mod motion_history;
mod valley_learning;

use ai_runtime::AiRuntime;
use genesis_core::{
    Building, Capability, Command, Commodity, Deposit, DiplomaticAction, DiplomaticKind,
    EcologyKind, EcologyStage, EcologyView, EditArea, EditOperation, EditOutcome, Event, MapEdit,
    NationPolicy, Rect, Resource, Role, Simulation, Snapshot, Species, Terrain, TerrainGeneration,
    Tile, TribeAction, CHUNK_SIDE, MAX_BRUSH_RADIUS, MAX_DEPOSIT_AMOUNT, MAX_ELEVATION,
    MIN_ELEVATION,
};
use genesis_storage::Slot;
use godot::prelude::*;
use std::collections::VecDeque;

struct GenesisExtension;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum WorldSession {
    Fresh,
    Normal,
    Tutorial,
}

impl WorldSession {
    fn allows_tutorial(self, role: Role) -> bool {
        self == Self::Fresh && role == Role::Editor && role.allows(Capability::ManageWorld)
    }

    fn allows_io(self) -> bool {
        self != Self::Tutorial
    }

    fn allows_role(self, role: Role) -> bool {
        self != Self::Tutorial || role != Role::God
    }

    fn mark_used(&mut self) {
        if *self == Self::Fresh {
            *self = Self::Normal;
        }
    }
}

// SAFETY: the binding owns initialization; this type overrides no callbacks.
#[gdextension]
unsafe impl ExtensionLibrary for GenesisExtension {}

#[derive(GodotClass)]
#[class(base=RefCounted)]
struct GenesisWorld {
    sim: Simulation,
    session: WorldSession,
    overview: OverviewState,
    mode: Role,
    recent: VecDeque<Event>,
    recent_control: VecDeque<Event>,
    motion: motion_history::MotionHistory,
    ai: AiRuntime,
    base: Base<RefCounted>,
}

#[godot_api]
impl IRefCounted for GenesisWorld {
    fn init(base: Base<RefCounted>) -> Self {
        Self {
            sim: Simulation::new(0),
            session: WorldSession::Fresh,
            overview: OverviewState::default(),
            mode: Role::Editor,
            recent: VecDeque::new(),
            recent_control: VecDeque::new(),
            motion: motion_history::MotionHistory::default(),
            ai: AiRuntime::new(),
            base,
        }
    }
}

const MAX_ADVANCE: i64 = 100;
const MAX_OVERVIEW_SIDE: u32 = 1024;

type Cell = (u32, u32);
type PaintBaseline = Vec<(Cell, Option<Terrain>)>;

#[derive(Default)]
struct OverviewState {
    revision: i64,
    // The Godot editor edits via MapEdit, not queued Paint. Only restoration
    // of an old snapshot can introduce pending native Paint in this bridge.
    restored_paints: Vec<Cell>,
}

impl OverviewState {
    fn dirty(&mut self) {
        self.revision = self.revision.saturating_add(1);
    }

    fn edit(&mut self, outcome: &Result<EditOutcome, String>) {
        if outcome.as_ref().is_ok_and(|edit| edit.changed_tiles != 0) {
            self.dirty();
        }
    }

    fn world_replaced(&mut self) {
        self.restored_paints.clear();
        self.dirty();
    }

    fn restored_commands(&mut self, commands: &[Command]) {
        self.restored_paints = commands
            .iter()
            .filter_map(|command| match command {
                Command::Paint { x, y, .. } => Some((*x, *y)),
                _ => None,
            })
            .collect();
        self.restored_paints.sort_unstable();
        self.restored_paints.dedup();
    }

    fn paint_baseline(&mut self, sim: &Simulation) -> PaintBaseline {
        if sim.tick() == u64::MAX {
            return Vec::new();
        }
        std::mem::take(&mut self.restored_paints)
            .into_iter()
            .map(|cell @ (x, y)| (cell, sim.terrain_at(x, y)))
            .collect()
    }

    fn step(&mut self, sim: &Simulation, before: PaintBaseline) {
        if before
            .into_iter()
            .any(|((x, y), old)| sim.terrain_at(x, y) != old)
        {
            self.dirty();
        }
    }
}

fn overview_extent(width: u32, height: u32) -> (u32, u32) {
    let longest = width.max(height);
    if longest <= MAX_OVERVIEW_SIDE {
        return (width, height);
    }
    let scale = |len: u32| {
        // Keep both endpoints when there are at least two source cells, even
        // on the very narrowest maps. One-cell axes stay one pixel.
        if len <= 1 {
            return 1;
        }
        let numerator = u64::from(len) * u64::from(MAX_OVERVIEW_SIDE) + u64::from(longest) / 2;
        ((numerator / u64::from(longest)) as u32).max(2)
    };
    (scale(width), scale(height))
}

fn overview_sample(index: u32, output: u32, world: u32) -> u32 {
    if output <= 1 {
        return 0;
    }
    let intervals = u64::from(output - 1);
    ((u64::from(index) * u64::from(world - 1) + intervals / 2) / intervals) as u32
}

fn overview_rgba(terrain: Terrain) -> [u8; 4] {
    match terrain {
        // Same sRGB palette as the navigable atlas view.
        Terrain::Grassland => [0x86, 0xaa, 0x70, 0xff],
        Terrain::Forest => [0x48, 0x76, 0x5d, 0xff],
        Terrain::Mountain => [0x96, 0x9d, 0x97, 0xff],
        Terrain::River => [0x5f, 0x9e, 0xa9, 0xff],
        Terrain::Desert => [0xc6, 0xaa, 0x75, 0xff],
        Terrain::Snow => [0xd7, 0xe4, 0xdb, 0xff],
        Terrain::Mana => [0x96, 0x8c, 0xaf, 0xff],
    }
}

fn render_overview(sim: &Simulation) -> Vec<u8> {
    let (width, height) = overview_extent(sim.width(), sim.height());
    let mut pixels = Vec::with_capacity((width * height * 4) as usize);
    let columns: Vec<_> = (0..width)
        .map(|x| overview_sample(x, width, sim.width()))
        .collect();
    for row in 0..height {
        let y = overview_sample(row, height, sim.height());
        for &x in &columns {
            let terrain = sim.terrain_at(x, y).expect("overview sample within world");
            pixels.extend_from_slice(&overview_rgba(terrain));
        }
    }
    pixels
}

const RECENT_EVENTS: usize = 32;
const RESERVED_CONTROL_EVENTS: usize = 8;

fn species(code: i64) -> Option<Species> {
    [Species::Human, Species::Elf, Species::Dwarf, Species::Orc]
        .get(usize::try_from(code).ok()?)
        .copied()
}

const TUTORIAL_SIDE: u32 = 16;
const TUTORIAL_HOME: (u32, u32) = (7, 7);
const TUTORIAL_POPULATION: u16 = 6;

// Authored practice and demo fixtures keep their original background terrain.
// Only ordinary new worlds select the new default terrain generator.
fn tutorial_world() -> Option<Simulation> {
    let mut sim = Simulation::with_terrain_generation(
        24,
        TUTORIAL_SIDE,
        TUTORIAL_SIDE,
        genesis_core::TerrainGeneration::LegacyPatchesV1,
    )
    .ok()?;
    let area = EditArea::Rectangle(Rect {
        x0: 0,
        y0: 0,
        x1: TUTORIAL_SIDE - 1,
        y1: TUTORIAL_SIDE - 1,
    });
    for operation in [
        EditOperation::SetTerrain(Terrain::Grassland),
        EditOperation::SetElevation(1),
    ] {
        sim.edit(MapEdit { area, operation }).ok()?;
    }
    for (x, y, resource) in [(7, 8, Resource::Wood), (6, 7, Resource::Stone)] {
        sim.edit(MapEdit {
            area: EditArea::Brush { x, y, radius: 0 },
            operation: EditOperation::SetDeposit(Some(Deposit {
                resource,
                amount: 90,
            })),
        })
        .ok()?;
    }
    // The food tile (8,7) is deliberately blank. The learner paints it using
    // the same validated editor route as the sandbox.
    let (x, y) = TUTORIAL_HOME;
    sim.queue(Command::FoundTribe {
        species: Species::Human,
        count: TUTORIAL_POPULATION,
        x,
        y,
    })
    .ok()?;
    let events = sim.step();
    if !events.iter().any(|event| {
        matches!(
            event.kind,
            genesis_core::EventKind::TribeFounded {
                id: 1,
                count: TUTORIAL_POPULATION
            }
        )
    }) || sim.combat_enabled()
    {
        return None;
    }
    // Tutorial undo history begins with learner edits, not fixture creation.
    Simulation::restore(sim.snapshot()).ok()
}

fn survival_demo() -> Option<Simulation> {
    survival_demo_with_ecology(false)
}

fn survival_demo_with_ecology(richer: bool) -> Option<Simulation> {
    let mut sim = Simulation::with_terrain_generation(
        42,
        64,
        64,
        genesis_core::TerrainGeneration::LegacyPatchesV1,
    )
    .ok()?;
    let patch = EditArea::Rectangle(Rect {
        x0: 2,
        y0: 2,
        x1: 15,
        y1: 15,
    });
    for operation in [
        EditOperation::SetTerrain(Terrain::Grassland),
        EditOperation::SetElevation(1),
    ] {
        sim.edit(MapEdit {
            area: patch,
            operation,
        })
        .ok()?;
    }
    if !richer {
        for (x, y) in [(5, 6), (6, 11), (12, 6), (11, 12)] {
            sim.edit(MapEdit {
                area: EditArea::Brush { x, y, radius: 0 },
                operation: EditOperation::SetDeposit(Some(Deposit {
                    resource: Resource::Food,
                    amount: 400,
                })),
            })
            .ok()?;
        }
    }
    if richer && !sim.enable_richer_ecology() {
        return None;
    }
    for (species, x, y) in [
        (Species::Human, 7, 7),
        (Species::Elf, 8, 7),
        (Species::Dwarf, 7, 8),
        (Species::Orc, 8, 8),
    ] {
        sim.queue(Command::SpawnAt { species, x, y }).ok()?;
    }
    sim.step();
    if sim.population() != 4 {
        return None;
    }
    Simulation::restore(sim.snapshot()).ok()
}

/// Authored starter camp with real depletable supplies, but no completed buildings.
/// All homes and later town work must be built by the ordinary native plan.
fn residential_demo() -> Option<Simulation> {
    residential_demo_with_ecology(false)
}

fn residential_demo_with_ecology(richer: bool) -> Option<Simulation> {
    const CAMP: (u32, u32) = (24, 24);
    const FOUNDERS: u16 = 48;
    let mut sim = if richer {
        Simulation::with_terrain_generation(197, 96, 96, TerrainGeneration::CoherentBiomesV2)
    } else {
        Simulation::with_ecology_generation(197, 96, 96, TerrainGeneration::CoherentBiomesV2)
    }
    .ok()?;
    let patch = EditArea::Rectangle(Rect {
        x0: 12,
        y0: 12,
        x1: 36,
        y1: 36,
    });
    for operation in [
        EditOperation::SetTerrain(Terrain::Grassland),
        EditOperation::SetElevation(1),
    ] {
        sim.edit(MapEdit {
            area: patch,
            operation,
        })
        .ok()?;
    }
    for (x, y, resource) in [
        (22, 24, Resource::Wood),
        (26, 24, Resource::Stone),
        (24, 22, Resource::Food),
        (24, 26, Resource::Food),
        (21, 23, Resource::Food),
        (27, 23, Resource::Food),
        (21, 25, Resource::Food),
        (27, 25, Resource::Food),
    ] {
        if richer && resource == Resource::Food {
            continue;
        }
        sim.edit(MapEdit {
            area: EditArea::Brush { x, y, radius: 0 },
            operation: EditOperation::SetDeposit(Some(Deposit {
                resource,
                amount: 900,
            })),
        })
        .ok()?;
    }
    if richer && !sim.enable_richer_ecology() {
        return None;
    }
    sim.queue(Command::FoundTribe {
        species: Species::Human,
        count: FOUNDERS,
        x: CAMP.0,
        y: CAMP.1,
    })
    .ok()?;
    sim.step();
    if sim.population() != usize::from(FOUNDERS) {
        return None;
    }
    let mut opening = sim.snapshot();
    let camp = opening.tribes.first_mut()?;
    camp.economy.stock.food = 6;
    camp.economy.stock.wood = 18;
    camp.economy.stock.stone = 15;
    // Fixture setup only. Normal autonomous orders still spend this stock and
    // validate available camp, workers, safe land, and actual owned footprints.
    Simulation::restore(opening).ok()
}

/// Starter world for comparing two local tribes without editing an archive.
fn tribal_demo() -> Option<Simulation> {
    realm_demo_with_ecology(false, false)
}

fn playable_demo() -> Option<Simulation> {
    realm_demo_with_ecology(true, false)
}

fn realm_demo_with_ecology(playable: bool, richer: bool) -> Option<Simulation> {
    let size = if playable { 512 } else { 64 };
    let second = if playable { 13 } else { 26 };
    let mut sim = Simulation::with_terrain_generation(
        42,
        size,
        size,
        genesis_core::TerrainGeneration::LegacyPatchesV1,
    )
    .ok()?;
    let patch = EditArea::Rectangle(Rect {
        x0: 2,
        y0: 2,
        x1: 37,
        y1: 17,
    });
    for operation in [
        EditOperation::SetTerrain(Terrain::Grassland),
        EditOperation::SetElevation(1),
    ] {
        sim.edit(MapEdit {
            area: patch,
            operation,
        })
        .ok()?;
    }
    for (home_x, home_y) in [(6, 7), (second, 7)] {
        for (x, y, resource) in [
            (home_x - 1, home_y, Resource::Wood),
            (home_x + 1, home_y, Resource::Stone),
            (home_x, home_y - 2, Resource::Food),
            (home_x - 2, home_y + 2, Resource::Food),
            (home_x + 2, home_y + 2, Resource::Food),
            (home_x, home_y + 4, Resource::Food),
        ] {
            if richer && resource == Resource::Food {
                continue;
            }
            sim.edit(MapEdit {
                area: EditArea::Brush { x, y, radius: 0 },
                operation: EditOperation::SetDeposit(Some(Deposit {
                    resource,
                    amount: 700,
                })),
            })
            .ok()?;
        }
    }
    if richer && !sim.enable_richer_ecology() {
        return None;
    }
    for (species, x, y) in [(Species::Human, 6, 7), (Species::Elf, second, 7)] {
        sim.queue(Command::FoundTribe {
            species,
            count: 20,
            x,
            y,
        })
        .ok()?;
    }
    if playable {
        sim.queue(Command::SetCombatEnabled { enabled: true })
            .ok()?;
    }
    sim.step();
    if sim.tribes().len() != 2 || sim.population() != 40 {
        return None;
    }
    Simulation::restore(sim.snapshot()).ok()
}

fn ecology_demo_with_ecology(richer: bool) -> Option<Simulation> {
    let mut sim = if richer {
        Simulation::with_richer_ecology_generation(24, 96, 96, TerrainGeneration::CoherentBiomesV2)
    } else {
        Simulation::with_ecology_generation(24, 96, 96, TerrainGeneration::CoherentBiomesV2)
    }
    .ok()?;
    sim.queue(Command::FoundTribe {
        species: Species::Human,
        count: 6,
        x: 47,
        y: 15,
    })
    .ok()?;
    sim.step();
    (!sim.tribes().is_empty()).then_some(sim)
}

fn commodity(raw: i64) -> Option<Commodity> {
    [
        Commodity::Food,
        Commodity::Wood,
        Commodity::Stone,
        Commodity::Planks,
    ]
    .get(usize::try_from(raw).ok()?)
    .copied()
}

fn positive(raw: i64) -> Option<u16> {
    u16::try_from(raw).ok().filter(|&n| n > 0)
}

const PALETTE: [Terrain; 7] = [
    Terrain::Grassland,
    Terrain::Forest,
    Terrain::Mountain,
    Terrain::River,
    Terrain::Desert,
    Terrain::Snow,
    Terrain::Mana,
];

fn tile_codes(tile: Tile) -> [i32; 4] {
    let terrain = PALETTE
        .iter()
        .position(|&t| t == tile.terrain)
        .expect("every terrain has a bridge palette entry") as i32;
    let (resource, amount) = tile.deposit.map_or((0, 0), |deposit| {
        let id = match deposit.resource {
            Resource::Food => 1,
            Resource::Wood => 2,
            Resource::Stone => 3,
        };
        (id, i32::from(deposit.amount))
    });
    [terrain, i32::from(tile.elevation), resource, amount]
}

fn coord(v: i64) -> Result<u32, &'static str> {
    u32::try_from(v).map_err(|_| "invalid map coordinate")
}

fn brush(x: i64, y: i64, radius: i64) -> Result<EditArea, &'static str> {
    let radius = u32::try_from(radius).map_err(|_| "invalid brush radius")?;
    if radius > MAX_BRUSH_RADIUS {
        return Err("invalid brush radius");
    }
    Ok(EditArea::Brush {
        x: coord(x)?,
        y: coord(y)?,
        radius,
    })
}

fn rect(x0: i64, y0: i64, x1: i64, y1: i64) -> Result<Rect, &'static str> {
    Ok(Rect {
        x0: coord(x0)?,
        y0: coord(y0)?,
        x1: coord(x1)?,
        y1: coord(y1)?,
    })
}

fn flood(x: i64, y: i64, x0: i64, y0: i64, x1: i64, y1: i64) -> Result<EditArea, &'static str> {
    Ok(EditArea::Flood {
        x: coord(x)?,
        y: coord(y)?,
        bounds: Some(rect(x0, y0, x1, y1)?),
    })
}

fn deposit(id: i64, amount: i64) -> Result<Option<Deposit>, &'static str> {
    let resource = match (id, amount) {
        (0, 0) => return Ok(None),
        (1, _) => Resource::Food,
        (2, _) => Resource::Wood,
        (3, _) => Resource::Stone,
        _ => return Err("invalid resource id or removal quantity"),
    };
    let amount = u16::try_from(amount).map_err(|_| "invalid deposit quantity")?;
    if amount == 0 || amount > MAX_DEPOSIT_AMOUNT {
        return Err("invalid deposit quantity");
    }
    Ok(Some(Deposit { resource, amount }))
}

fn deposit_density(id: i64, amount: i64, percent: i64) -> Result<EditOperation, &'static str> {
    let percent = u8::try_from(percent).map_err(|_| "invalid deposit density")?;
    if percent > 100 {
        return Err("invalid deposit density");
    }
    let deposit = deposit(id, amount)?;
    if deposit.is_none() {
        return Err("use the resource eraser for removal");
    }
    Ok(EditOperation::DepositDensity { deposit, percent })
}

fn operation(code: i64, value: i64, amount: i64) -> Result<EditOperation, &'static str> {
    match code {
        0 if amount == 0 => {
            let index = usize::try_from(value).map_err(|_| "invalid terrain id")?;
            let terrain = PALETTE.get(index).ok_or("invalid terrain id")?;
            Ok(EditOperation::SetTerrain(*terrain))
        }
        1 if amount == 0 => {
            let h = i16::try_from(value).map_err(|_| "invalid elevation")?;
            if !(MIN_ELEVATION..=MAX_ELEVATION).contains(&h) {
                return Err("invalid elevation");
            }
            Ok(EditOperation::SetElevation(h))
        }
        2 if amount == 0 => {
            let delta = i16::try_from(value).map_err(|_| "invalid elevation delta")?;
            let range = MAX_ELEVATION - MIN_ELEVATION;
            if !(-range..=range).contains(&delta) {
                return Err("invalid elevation delta");
            }
            Ok(EditOperation::AddElevation(delta))
        }
        3 if value == 0 && amount == 0 => Ok(EditOperation::Smooth),
        4 => Ok(EditOperation::SetDeposit(deposit(value, amount)?)),
        // Packed notation is available to data-driven inspectors; normal UI
        // callers use the explicit deposit methods.
        5 if amount >= 0 => deposit_density(value, amount % 1024, amount / 1024),
        _ => Err("invalid editor operation or unused quantity"),
    }
}

fn ecology_codes(source: Option<EcologyView>) -> [i32; 5] {
    let Some(source) = source else {
        return [0; 5];
    };
    let kind = match source.kind {
        EcologyKind::Tree => 1,
        EcologyKind::Fruit => 2,
        EcologyKind::Wildlife => 3,
        EcologyKind::Stone => 4,
    };
    let stage = match source.stage {
        EcologyStage::Growing => 0,
        EcologyStage::Available => 1,
        EcologyStage::Recovering => 2,
        EcologyStage::Spent => 3,
    };
    [
        kind,
        stage,
        i32::from(source.available),
        i32::from(source.capacity),
        i32::try_from(source.ticks_until_change).unwrap_or(i32::MAX),
    ]
}

fn building_kind(code: i64) -> Option<Building> {
    match code {
        0 => Some(Building::Settlement),
        1 => Some(Building::Warehouse),
        2 => Some(Building::Workshop),
        3 => Some(Building::Residence),
        _ => None,
    }
}

fn outcome(result: Result<EditOutcome, String>) -> VarDictionary {
    let mut payload = VarDictionary::new();
    let mut chunks = Array::<Vector2i>::new();
    let (changed, error) = match result {
        Ok(report) => {
            for (cx, cy) in report.dirty_chunks {
                chunks.push(Vector2i::new(cx as i32, cy as i32));
            }
            (report.changed_tiles as i64, GString::new())
        }
        Err(err) => (0, GString::from(&err)),
    };
    payload.set("ok", error.is_empty());
    payload.set("error", &error);
    payload.set("changed_tiles", changed);
    payload.set("dirty_chunks", &chunks);
    payload
}

impl GenesisWorld {
    fn submit(
        &mut self,
        area: Result<EditArea, &'static str>,
        operation: Result<EditOperation, &'static str>,
    ) -> VarDictionary {
        if !self.mode.allows(Capability::EditMap) {
            return outcome(Err("map editing requires Editor mode".into()));
        }
        let result = area
            .and_then(|area| operation.map(|operation| MapEdit { area, operation }))
            .map_err(str::to_owned)
            .and_then(|edit| self.sim.edit(edit).map_err(|err| err.to_string()));
        if result.as_ref().is_ok_and(|edit| edit.changed_tiles != 0) {
            self.session.mark_used();
        }
        self.overview.edit(&result);
        outcome(result)
    }
    fn submit_tribe(&mut self, action: TribeAction) -> bool {
        self.mode.allows(Capability::ManageTribes)
            && self.sim.queue(Command::TribeAction { action }).is_ok()
    }

    fn replace_world(&mut self, sim: Simulation) {
        self.sim = sim;
        self.session = WorldSession::Normal;
        self.overview.world_replaced();
        self.recent.clear();
        self.recent_control.clear();
        self.motion.clear();
        self.ai.clear_world();
    }

    fn advance_one(&mut self) -> usize {
        self.session.mark_used();
        let paint_baseline = self.overview.paint_baseline(&self.sim);
        let external = if self.sim.civilization().is_some() {
            self.ai.civilization_external_control()
        } else {
            Vec::new()
        };
        let mut events = self
            .sim
            .step_with_ai_control(self.ai.crisis_external_control(), &external);
        self.overview.step(&self.sim, paint_baseline);
        if self.session != WorldSession::Tutorial {
            self.ai.tick(&mut self.sim, &events);
            events.extend(self.ai.take_meeting_events());
        }
        self.motion.record(self.sim.tick(), &events);
        let n = events.len();
        for event in events {
            use genesis_core::{CombatEvent, EventKind};
            match event.kind {
                EventKind::Moved { .. }
                | EventKind::Gathered { .. }
                | EventKind::Ate { .. }
                | EventKind::Rested { .. }
                | EventKind::Combat {
                    event: CombatEvent::Approached { .. },
                } => {}
                EventKind::Diplomacy { .. }
                | EventKind::Combat {
                    event: CombatEvent::GuardAssigned { .. } | CombatEvent::Enabled { .. },
                } => {
                    self.recent_control.push_back(event);
                    if self.recent_control.len() > RESERVED_CONTROL_EVENTS {
                        self.recent_control.pop_front();
                    }
                }
                _ => {
                    self.recent.push_back(event);
                    if self.recent.len() > RECENT_EVENTS - RESERVED_CONTROL_EVENTS {
                        self.recent.pop_front();
                    }
                }
            }
        }
        n
    }
}

#[godot_api]
impl GenesisWorld {
    #[func]
    fn begin_tutorial(&mut self) -> bool {
        if !self.session.allows_tutorial(self.mode) {
            return false;
        }
        let Some(sim) = tutorial_world() else {
            return false;
        };
        self.replace_world(sim);
        self.session = WorldSession::Tutorial;
        true
    }

    #[func]
    fn begin_world(&mut self, seed: i64) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Ok(seed) = u64::try_from(seed) else {
            return false;
        };
        self.replace_world(Simulation::new(seed));
        true
    }

    #[func]
    fn begin_world_sized(&mut self, seed: i64, width: i64, height: i64) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let (Ok(seed), Ok(width), Ok(height)) = (
            u64::try_from(seed),
            u32::try_from(width),
            u32::try_from(height),
        ) else {
            return false;
        };
        let Ok(sim) = Simulation::with_dimensions(seed, width, height) else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_ecology_world(&mut self, seed: i64, width: i64, height: i64) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let (Ok(seed), Ok(width), Ok(height)) = (
            u64::try_from(seed),
            u32::try_from(width),
            u32::try_from(height),
        ) else {
            return false;
        };
        let Ok(mut sim) = Simulation::with_richer_ecology_generation(
            seed,
            width,
            height,
            TerrainGeneration::default(),
        ) else {
            return false;
        };
        sim.enable_economic_development();
        self.replace_world(sim);
        true
    }

    /// Stable render-only terrain generation identifier. Historical terrain
    /// stays in the authoritative simulation; the client does not generate it.
    #[func]
    fn terrain_generation_code(&self) -> i64 {
        match self.sim.terrain_generation() {
            TerrainGeneration::LegacyPatchesV1 => 0,
            TerrainGeneration::CoherentBiomesV2 => 1,
            TerrainGeneration::NaturalReliefV3 => 2,
        }
    }

    #[func]
    fn ecology_enabled(&self) -> bool {
        self.sim.ecology_enabled()
    }

    #[func]
    fn activate_ecology(&mut self) -> bool {
        self.session.allows_io()
            && self.mode.allows(Capability::ManageWorld)
            && self.sim.enable_ecology()
    }

    /// Normal seeded ecology, with only a starter camp; all later facilities
    /// and virtual equipment must come from the ordinary simulation.
    #[func]
    fn begin_ecology_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Some(sim) = ecology_demo_with_ecology(false) else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_richer_ecology_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Some(sim) = ecology_demo_with_ecology(true) else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_residential_ecology_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Some(sim) = residential_demo_with_ecology(true) else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_survival_ecology_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Some(sim) = survival_demo_with_ecology(true) else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_tribal_ecology_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Some(sim) = realm_demo_with_ecology(false, true) else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_playable_ecology_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Some(sim) = realm_demo_with_ecology(true, true) else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_civilization_ecology_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let Some(sim) = Simulation::playable_civilization_demo().ok() else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_valley_ecology_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let Some(sim) = Simulation::playable_valley_demo().ok() else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_residential_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Some(sim) = residential_demo() else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_survival_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Some(sim) = survival_demo() else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    /// A human-confirmed wizard candidate, validated and fully constructed
    /// before any existing simulation or its agents are replaced.
    #[func]
    fn begin_configured_world(
        &mut self,
        scenario: i64,
        map: i64,
        seed: i64,
        dimensions: Vector2i,
        species_codes: PackedInt32Array,
        counts: PackedInt32Array,
    ) -> bool {
        self.begin_configured_world_inner(
            scenario,
            map,
            seed,
            dimensions,
            species_codes,
            counts,
            false,
        )
    }

    #[func]
    fn begin_configured_playable_world(
        &mut self,
        scenario: i64,
        map: i64,
        seed: i64,
        dimensions: Vector2i,
        species_codes: PackedInt32Array,
        counts: PackedInt32Array,
    ) -> bool {
        self.begin_configured_world_inner(
            scenario,
            map,
            seed,
            dimensions,
            species_codes,
            counts,
            true,
        )
    }

    #[allow(clippy::too_many_arguments)]
    fn begin_configured_world_inner(
        &mut self,
        scenario: i64,
        map: i64,
        seed: i64,
        dimensions: Vector2i,
        species_codes: PackedInt32Array,
        counts: PackedInt32Array,
        richer: bool,
    ) -> bool {
        use genesis_core::{MapPreset, Scenario, VillageSpec, WorldSetup};
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let scenario = match scenario {
            0 => Scenario::Valley,
            1 => Scenario::Civilization,
            _ => return false,
        };
        let map = match map {
            0 => MapPreset::Plain,
            1 => MapPreset::Valley,
            2 => MapPreset::WoodedHills,
            _ => return false,
        };
        let (Ok(seed), Ok(width), Ok(height)) = (
            u64::try_from(seed),
            u32::try_from(dimensions.x),
            u32::try_from(dimensions.y),
        ) else {
            return false;
        };
        if species_codes.len() != counts.len() || !(2..=3).contains(&counts.len()) {
            return false;
        }
        let mut villages = Vec::new();
        for (&code, &count) in species_codes.as_slice().iter().zip(counts.as_slice()) {
            let (Some(species), Ok(count)) = (species(i64::from(code)), u16::try_from(count))
            else {
                return false;
            };
            villages.push(VillageSpec { species, count });
        }
        let setup = WorldSetup {
            scenario,
            map,
            seed,
            width,
            height,
            villages,
        };
        let candidate = if richer {
            Simulation::configured_playable_world(&setup)
        } else {
            Simulation::configured_world(&setup)
        };
        let Ok(sim) = candidate else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_civilization_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let Ok(sim) = Simulation::civilization_demo() else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_valley_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let Ok(sim) = Simulation::valley_demo() else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_tribal_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Some(sim) = tribal_demo() else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn begin_playable_demo(&mut self) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageWorld) {
            return false;
        }
        let Some(sim) = playable_demo() else {
            return false;
        };
        self.replace_world(sim);
        true
    }

    #[func]
    fn queue_diplomacy(&mut self, actor: i64, target: i64, code: i64) -> bool {
        if !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let (Ok(actor), Ok(target)) = (u64::try_from(actor), u64::try_from(target)) else {
            return false;
        };
        if actor == 0 || target == 0 || actor == target {
            return false;
        }
        let kind = match code {
            0 => DiplomaticKind::Pact,
            1 => DiplomaticKind::DeclareWar,
            2 => DiplomaticKind::Betray,
            3 => DiplomaticKind::Peace,
            _ => return false,
        };
        self.sim
            .queue(Command::Diplomacy {
                action: DiplomaticAction {
                    actor,
                    target,
                    kind,
                },
            })
            .is_ok()
    }

    #[func]
    fn set_economic_hazards(&mut self, disease: bool, famine: bool) -> bool {
        self.session.allows_io()
            && self.mode.allows(Capability::ManageTribes)
            && self.sim.set_economic_hazards(disease, famine)
    }

    #[func]
    fn set_economic_crop(
        &mut self,
        tribe: i64,
        preset: i64,
        seed_food: i64,
        growth_steps: i64,
        harvest_food: i64,
    ) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let Ok(id) = u64::try_from(tribe) else {
            return false;
        };
        use genesis_core::CropRecipe;
        let recipe = match preset {
            -1 => return self.sim.clear_crop_recipe(id),
            0 => CropRecipe::grain(),
            1 => CropRecipe::root(),
            2 => CropRecipe::orchard(),
            3 => {
                let (Ok(seed), Ok(growth), Ok(harvest)) = (
                    u16::try_from(seed_food),
                    u8::try_from(growth_steps),
                    u16::try_from(harvest_food),
                ) else {
                    return false;
                };
                let Some(custom) = CropRecipe::custom(seed, growth, harvest) else {
                    return false;
                };
                custom
            }
            _ => return false,
        };
        self.sim.set_crop_recipe(id, recipe)
    }

    #[func]
    fn preview_economic_demolition(&self, tribe: i64, x: i64, y: i64) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return "unauthorized".into();
        }
        let (Ok(id), Ok(x), Ok(y)) = (u64::try_from(tribe), u32::try_from(x), u32::try_from(y))
        else {
            return "invalid_coordinate".into();
        };
        match self.sim.preview_economic_demolition(id, x, y) {
            Ok(()) => GString::new(),
            Err(e) => e.into(),
        }
    }

    #[func]
    fn demolish_economic_building(
        &mut self,
        tribe: i64,
        x: i64,
        y: i64,
        kind: i64,
        revision: i64,
    ) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return "unauthorized".into();
        }
        if revision != self.overview.revision {
            return "preview_changed".into();
        }
        let (Ok(id), Ok(x), Ok(y), Some(kind)) = (
            u64::try_from(tribe),
            u32::try_from(x),
            u32::try_from(y),
            building_kind(kind),
        ) else {
            return "invalid_coordinate".into();
        };
        if !self
            .sim
            .building_at(x, y)
            .is_some_and(|(owner, p)| owner == id && p.x == x && p.y == y && p.building == kind)
        {
            return "preview_changed".into();
        }
        match self.sim.demolish_economic_building(id, x, y) {
            Ok(()) => {
                self.overview.dirty();
                GString::new()
            }
            Err(e) => e.into(),
        }
    }

    #[func]
    fn set_economic_tax(&mut self, tribe: i64, basis_points: i64) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let Ok(id) = u64::try_from(tribe) else {
            return false;
        };
        if basis_points == -1 {
            return self.sim.set_economic_tax(id, None);
        }
        let Ok(rate) = u16::try_from(basis_points) else {
            return false;
        };
        self.sim.set_economic_tax(id, Some(rate))
    }

    #[func]
    fn set_economic_market_policy(&mut self, tribe: i64, preset: i64) -> bool {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let Ok(id) = u64::try_from(tribe) else {
            return false;
        };
        use genesis_core::MarketPolicy;
        let policy = match preset {
            -1 => None,
            0 => Some(MarketPolicy::Open),
            1 => Some(MarketPolicy::Licensed),
            2 => Some(MarketPolicy::Embargo),
            _ => return false,
        };
        self.sim.set_market_policy(id, policy)
    }

    #[func]
    fn set_combat_enabled(&mut self, enabled: bool) -> bool {
        self.mode.allows(Capability::ManageTribes)
            && self
                .sim
                .queue(Command::SetCombatEnabled { enabled })
                .is_ok()
    }

    #[func]
    fn set_guard(&mut self, id: i64, enabled: bool) -> bool {
        if !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let Ok(resident_id) = u64::try_from(id) else {
            return false;
        };
        resident_id != 0
            && self
                .sim
                .queue(Command::SetGuard {
                    resident_id,
                    enabled,
                })
                .is_ok()
    }

    #[func]
    fn queue_tribe(&mut self, code: i64, count: i64, x: i64, y: i64) -> bool {
        if !self.mode.allows(Capability::ManageTribes) {
            return false;
        }
        let (Some(species), Some(count), Ok(x), Ok(y)) =
            (species(code), positive(count), coord(x), coord(y))
        else {
            return false;
        };
        if count > 1000
            || !self
                .sim
                .terrain_at(x, y)
                .is_some_and(|t| t != Terrain::River)
        {
            return false;
        }
        self.sim
            .queue(Command::FoundTribe {
                species,
                count,
                x,
                y,
            })
            .is_ok()
    }

    #[func]
    fn queue_tribe_harvest(&mut self, id: i64, x: i64, y: i64, resource: i64, amount: i64) -> bool {
        let (Ok(tribe_id), Ok(x), Ok(y), Some(resource), Some(amount)) = (
            u64::try_from(id),
            coord(x),
            coord(y),
            commodity(resource),
            positive(amount),
        ) else {
            return false;
        };
        if tribe_id == 0 || resource == Commodity::Planks {
            return false;
        }
        self.submit_tribe(TribeAction::Harvest {
            tribe_id,
            x,
            y,
            resource,
            amount,
        })
    }

    #[func]
    fn building_dimensions(&self, code: i64) -> Vector2i {
        let Some(building) = building_kind(code) else {
            return Vector2i::ZERO;
        };
        let (width, height) = building.footprint();
        Vector2i::new(width as i32, height as i32)
    }

    #[func]
    fn preview_tribe_build(&self, id: i64, code: i64, x: i64, y: i64) -> VarDictionary {
        let mut preview = VarDictionary::new();
        let answer = if !self.mode.allows(Capability::ManageTribes) {
            Err("mode_denied".to_owned())
        } else if let (Ok(tribe_id), Some(building), Ok(x), Ok(y)) =
            (u64::try_from(id), building_kind(code), coord(x), coord(y))
        {
            self.sim
                .check_build_at(tribe_id, building, x, y)
                .map_err(|reason| {
                    serde_json::to_value(reason)
                        .ok()
                        .and_then(|name| name.as_str().map(str::to_owned))
                        .unwrap_or_else(|| "invalid_placement".to_owned())
                })
        } else {
            Err("footprint_outside".to_owned())
        };
        preview.set("size", self.building_dimensions(code));
        match answer {
            Ok(placement) => {
                preview.set("ok", true);
                preview.set("error", &GString::new());
                preview.set("elevation", i64::from(placement.elevation));
            }
            Err(error) => {
                preview.set("ok", false);
                preview.set("error", &GString::from(&error));
            }
        }
        preview
    }

    #[func]
    fn queue_tribe_build_at(&mut self, id: i64, code: i64, x: i64, y: i64) -> bool {
        let (Ok(tribe_id), Some(building), Ok(x), Ok(y)) =
            (u64::try_from(id), building_kind(code), coord(x), coord(y))
        else {
            return false;
        };
        self.mode.allows(Capability::ManageTribes)
            && self.sim.check_build_at(tribe_id, building, x, y).is_ok()
            && self.submit_tribe(TribeAction::BuildAt {
                tribe_id,
                building,
                x,
                y,
            })
    }

    #[func]
    fn queue_tribe_build(&mut self, id: i64, code: i64) -> bool {
        let Ok(tribe_id) = u64::try_from(id) else {
            return false;
        };
        let Some(building) = building_kind(code) else {
            return false;
        };
        if tribe_id == 0 || building == Building::Residence {
            return false;
        }
        self.submit_tribe(TribeAction::Build { tribe_id, building })
    }

    #[func]
    fn queue_tribe_craft(&mut self, id: i64, batches: i64) -> bool {
        let (Ok(tribe_id), Some(batches)) = (u64::try_from(id), positive(batches)) else {
            return false;
        };
        if tribe_id == 0 {
            return false;
        }
        self.submit_tribe(TribeAction::Craft { tribe_id, batches })
    }

    #[func]
    fn queue_tribe_trade(
        &mut self,
        from: i64,
        to: i64,
        offer: i64,
        offer_count: i64,
        request: i64,
        request_count: i64,
    ) -> bool {
        let (Ok(from), Ok(to), Some(offer), Some(offer_count), Some(request), Some(request_count)) = (
            u64::try_from(from),
            u64::try_from(to),
            commodity(offer),
            positive(offer_count),
            commodity(request),
            positive(request_count),
        ) else {
            return false;
        };
        if from == 0 || to == 0 || from == to || offer == request {
            return false;
        }
        self.submit_tribe(TribeAction::Trade {
            from,
            to,
            offer,
            offer_count,
            request,
            request_count,
        })
    }

    #[func]
    fn request_nation(&mut self, id: i64) -> bool {
        let Ok(tribe_id) = u64::try_from(id) else {
            return false;
        };
        tribe_id != 0 && self.submit_tribe(TribeAction::FoundNation { tribe_id })
    }

    #[func]
    fn set_tribe_policy(&mut self, id: i64, code: i64) -> bool {
        let Ok(tribe_id) = u64::try_from(id) else {
            return false;
        };
        let policy = match code {
            0 => NationPolicy::Subsistence,
            1 => NationPolicy::Craft,
            2 => NationPolicy::Territorial,
            _ => return false,
        };
        tribe_id != 0 && self.submit_tribe(TribeAction::SetPolicy { tribe_id, policy })
    }

    #[func]
    fn ai_tailscale_http_supported(&self) -> bool {
        cfg!(any(target_os = "windows", target_os = "macos"))
    }

    #[func]
    fn wizard_chat_endpoint(&self, base: GString) -> GString {
        genesis_ai_provider::wizard_chat_endpoint(&base.to_string())
            .map(|s| GString::from(s.as_str()))
            .unwrap_or_default()
    }

    #[func]
    fn begin_ai_model_probe(
        &mut self,
        id: GString,
        endpoint: GString,
        require_key: bool,
        tailnet: bool,
        entered_key: GString,
    ) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("unauthorized");
        }
        ai_runtime::message(self.ai.begin_catalog(
            &id.to_string(),
            &endpoint.to_string(),
            require_key,
            tailnet,
            zeroize::Zeroizing::new(entered_key.to_string()),
        ))
    }

    // Discard-only, safe even after leaving God mode; cannot read data or
    // trigger another request.
    #[func]
    fn discard_ai_model_probe(&mut self) {
        self.ai.discard_catalog();
    }

    #[func]
    fn poll_ai_model_probe(&mut self) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            self.ai.discard_catalog();
            return GString::from(r#"{"state":"error","error":"unauthorized"}"#);
        }
        GString::from(self.ai.poll_catalog().as_str())
    }

    // Explicit metadata-only probe of the saved, trusted profile.
    #[func]
    fn begin_ai_capacity_probe(&mut self, alias: GString) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("unauthorized");
        }
        ai_runtime::message(self.ai.begin_capacity_probe(&alias.to_string()))
    }

    #[func]
    fn poll_ai_capacity_probe(&mut self) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            self.ai.discard_capacity_probe();
            return GString::from(r#"{"state":"error","error":"unauthorized"}"#);
        }
        GString::from(self.ai.poll_capacity_probe().as_str())
    }

    #[func]
    fn ai_thinking_settings_json(&self) -> GString {
        GString::from(self.ai.thinking_settings_json().as_str())
    }

    #[func]
    fn set_ai_thinking_settings_json(&mut self, value: GString) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("unauthorized");
        }
        ai_runtime::message(
            self.ai
                .set_thinking_settings_json(&self.sim, &value.to_string()),
        )
    }

    #[func]
    fn begin_ai_model_reasoning_probe(&mut self, alias: GString, enable_thinking: bool) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("unauthorized");
        }
        ai_runtime::message(
            self.ai
                .begin_reasoning_probe(&alias.to_string(), enable_thinking),
        )
    }

    #[func]
    fn poll_ai_model_reasoning_probe(&mut self) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            self.ai.discard_reasoning_probe();
            return GString::from(r#"{"state":"error","error":"unauthorized"}"#);
        }
        GString::from(self.ai.poll_reasoning_probe().as_str())
    }

    #[func]
    fn discard_ai_model_reasoning_probe(&mut self) {
        self.ai.discard_reasoning_probe();
    }

    #[func]
    fn ai_meeting_limit(&self) -> i64 {
        self.ai.meeting_limit()
    }

    #[func]
    fn set_ai_meeting_limit(&mut self, limit: i64) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("unauthorized");
        }
        ai_runtime::message(self.ai.set_meeting_limit(limit))
    }

    #[func]
    fn start_ai_meeting(&mut self, initiator: i64, peer: i64) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("unauthorized");
        }
        ai_runtime::message(self.ai.start_meeting(&self.sim, initiator, peer))
    }

    #[func]
    fn set_ai_profile(
        &mut self,
        id: GString,
        endpoint: GString,
        model: GString,
        require_key: bool,
    ) -> GString {
        self.set_ai_profile_with_transport(id, endpoint, model, require_key, false)
    }

    #[func]
    fn set_ai_profile_with_transport(
        &mut self,
        id: GString,
        endpoint: GString,
        model: GString,
        require_key: bool,
        allow_tailscale_http: bool,
    ) -> GString {
        self.set_ai_profile_with_options(
            id,
            endpoint,
            model,
            require_key,
            allow_tailscale_http,
            false,
        )
    }

    #[func]
    fn set_ai_profile_with_options(
        &mut self,
        id: GString,
        endpoint: GString,
        model: GString,
        require_key: bool,
        allow_tailscale_http: bool,
        llama_cpp_compatibility: bool,
    ) -> GString {
        self.set_ai_profile_with_budget_mode(
            id,
            endpoint,
            model,
            require_key,
            allow_tailscale_http,
            llama_cpp_compatibility,
            false,
        )
    }

    #[func]
    #[allow(clippy::too_many_arguments)]
    fn set_ai_profile_with_budget_mode(
        &mut self,
        id: GString,
        endpoint: GString,
        model: GString,
        require_key: bool,
        allow_tailscale_http: bool,
        llama_cpp_compatibility: bool,
        unlimited: bool,
    ) -> GString {
        if !self.session.allows_io() {
            return GString::from("tutorial uses local rules only");
        }
        if !self.mode.allows(Capability::ManageTribes) {
            return GString::from("AI settings require God mode");
        }
        ai_runtime::message(self.ai.set_profile(
            &id.to_string(),
            &endpoint.to_string(),
            &model.to_string(),
            require_key,
            allow_tailscale_http,
            llama_cpp_compatibility,
            unlimited,
        ))
    }

    /// Human-facing confirmation snapshot; no mutation, URL, key or model
    /// observation. The raw exact string is required when removing.
    #[func]
    fn ai_profile_remove_preview_json(&self, id: GString) -> GString {
        let id = id.to_string();
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from(
                serde_json::json!({"ok":false,"id":id,"error":"unauthorized"})
                    .to_string()
                    .as_str(),
            );
        }
        GString::from(self.ai.profile_removal_preview(&self.sim, &id).as_str())
    }

    #[func]
    #[allow(clippy::too_many_arguments)]
    fn replace_ai_profile_exact(
        &mut self,
        id: GString,
        endpoint: GString,
        model: GString,
        require_key: bool,
        allow_tailscale_http: bool,
        llama_cpp_compatibility: bool,
        unlimited: bool,
        expected: GString,
    ) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("unauthorized");
        }
        ai_runtime::message(self.ai.replace_profile_exact(
            &mut self.sim,
            &id.to_string(),
            &endpoint.to_string(),
            &model.to_string(),
            require_key,
            allow_tailscale_http,
            llama_cpp_compatibility,
            unlimited,
            &expected.to_string(),
        ))
    }

    #[func]
    fn remove_ai_profiles_exact(&mut self, expected: GString) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("unauthorized");
        }
        if expected.to_string().len() > 262_144 {
            return GString::from("invalid_profile_batch");
        }
        let Ok(previews) = serde_json::from_str::<std::collections::BTreeMap<String, String>>(
            &expected.to_string(),
        ) else {
            return GString::from("invalid_profile_batch");
        };
        ai_runtime::message(self.ai.remove_profiles_exact(&mut self.sim, previews))
    }

    #[func]
    fn remove_ai_profile(&mut self, id: GString, expected_preview: GString) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("unauthorized");
        }
        ai_runtime::message(self.ai.remove_profile(
            &mut self.sim,
            &id.to_string(),
            &expected_preview.to_string(),
        ))
    }

    #[func]
    fn set_ai_key(&mut self, id: GString, secret: GString) -> GString {
        if !self.session.allows_io() {
            return GString::from("tutorial uses local rules only");
        }
        if !self.mode.allows(Capability::ManageTribes) {
            return GString::from("AI settings require God mode");
        }
        ai_runtime::message(self.ai.set_key(&id.to_string(), &secret.to_string()))
    }

    #[func]
    fn remove_ai_key(&mut self, id: GString) -> GString {
        if !self.session.allows_io() {
            return GString::from("tutorial uses local rules only");
        }
        if !self.mode.allows(Capability::ManageTribes) {
            return GString::from("AI settings require God mode");
        }
        ai_runtime::message(self.ai.remove_key(&id.to_string()))
    }

    #[func]
    fn configure_ai_agent(
        &mut self,
        kind: i64,
        id: i64,
        profile: GString,
        period_ticks: i64,
        budget: i64,
    ) -> GString {
        if !self.session.allows_io() {
            return GString::from("tutorial uses local rules only");
        }
        if !self.mode.allows(Capability::ManageTribes) {
            return GString::from("AI settings require God mode");
        }
        ai_runtime::message(self.ai.configure(
            &self.sim,
            kind,
            id,
            &profile.to_string(),
            period_ticks,
            budget,
            false,
        ))
    }

    #[func]
    fn configure_ai_agent_fallback(
        &mut self,
        kind: i64,
        id: i64,
        profile: GString,
        period_ticks: i64,
        budget: i64,
        pause_agent: bool,
    ) -> GString {
        if !self.session.allows_io() {
            return GString::from("tutorial uses local rules only");
        }
        if !self.mode.allows(Capability::ManageTribes) {
            return GString::from("AI settings require God mode");
        }
        ai_runtime::message(self.ai.configure(
            &self.sim,
            kind,
            id,
            &profile.to_string(),
            period_ticks,
            budget,
            pause_agent,
        ))
    }

    #[func]
    fn trigger_ai_agent(&mut self, kind: i64, id: i64) -> GString {
        if !self.session.allows_io() {
            return GString::from("tutorial uses local rules only");
        }
        if !self.mode.allows(Capability::ManageTribes) {
            return GString::from("AI settings require God mode");
        }
        ai_runtime::message(self.ai.trigger(kind, id))
    }

    #[func]
    fn set_ai_learning_defaults(&mut self, enabled: bool, limit: i64) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("AI learning settings require God mode in a real world");
        }
        ai_runtime::message(self.ai.set_learning_defaults(enabled, limit))
    }

    #[func]
    fn set_ai_learning_enabled(&mut self, tribe_id: i64, enabled: bool) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("AI learning settings require God mode in a real world");
        }
        ai_runtime::message(self.ai.set_learning(&self.sim, tribe_id, enabled))
    }

    #[func]
    fn set_ai_learning_limit(&mut self, limit: i64) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("AI learning settings require God mode in a real world");
        }
        ai_runtime::message(self.ai.set_learning_limit(&self.sim, limit))
    }

    #[func]
    fn rollback_ai_learning(&mut self, tribe_id: i64) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("AI learning settings require God mode in a real world");
        }
        ai_runtime::message(self.ai.rollback_learning(&self.sim, tribe_id))
    }

    #[func]
    fn ai_transcript_revision(&self) -> GString {
        GString::from(self.ai.transcript_revision().to_string().as_str())
    }

    #[func]
    fn ai_transcript_json(&self) -> GString {
        GString::from(self.ai.transcript().as_str())
    }

    #[func]
    fn ai_dialogue_revision(&self) -> GString {
        GString::from(self.ai.dialogue_revision().to_string().as_str())
    }

    #[func]
    fn ai_dialogue_json(&self) -> GString {
        GString::from(self.ai.dialogue_view().as_str())
    }

    #[func]
    fn set_ai_dialogue_mode(&mut self, enabled: bool) -> GString {
        if !self.session.allows_io() || !self.mode.allows(Capability::ManageTribes) {
            return GString::from("dialogue settings require God mode outside tutorial");
        }
        self.ai.set_dialogue_mode(enabled);
        GString::default()
    }

    /// Nonsecret local performance preference. It does not authorize or assign a model.
    #[func]
    fn ai_performance_preset(&self) -> i64 {
        self.ai.performance_preset().index()
    }

    #[func]
    fn set_ai_performance_preset(&mut self, index: i64) -> GString {
        if !self.session.allows_io() {
            return GString::from("tutorial uses fixed local rules");
        }
        let Some(preset) = genesis_ai::PerformancePreset::from_index(index) else {
            return GString::from("invalid AI performance preset");
        };
        self.ai.set_performance_preset(preset);
        GString::default()
    }

    #[func]
    fn ai_pacing_level(&self) -> i64 {
        if self.session.allows_io() {
            self.ai.pacing_level(&self.sim)
        } else {
            0
        }
    }

    #[func]
    fn ai_status_json(&self) -> GString {
        GString::from(self.ai.status().as_str())
    }

    #[func]
    fn player_mode(&self) -> i64 {
        match self.mode {
            Role::Observer => 0,
            Role::Editor => 1,
            Role::God => 2,
        }
    }

    #[func]
    fn set_player_mode(&mut self, mode: i64) -> bool {
        let role = match mode {
            0 => Role::Observer,
            1 => Role::Editor,
            2 => Role::God,
            _ => return false,
        };
        if !self.session.allows_role(role) {
            return false;
        }
        self.mode = role;
        if !role.allows(Capability::ManageTribes) {
            self.ai.discard_capacity_probe();
            self.ai.discard_reasoning_probe();
        }
        if role != Role::Editor {
            self.session.mark_used();
        }
        true
    }

    // Presentation-only native contact/death history, independent of journal noise.
    #[func]
    fn motion_events_json(&self) -> GString {
        serde_json::to_string(&self.motion.events())
            .map(|s| GString::from(s.as_str()))
            .unwrap_or_default()
    }

    #[func]
    fn last_events_json(&self) -> GString {
        // Public play events show outcomes, not rejected private proposals.
        let mut visible: Vec<_> = self
            .recent
            .iter()
            .chain(self.recent_control.iter())
            .filter(|event| match &event.kind {
                genesis_core::EventKind::ModelResolved { .. } => false,
                genesis_core::EventKind::Economy {
                    event: genesis_core::EconomyEvent::Rejected { .. },
                } if self.mode == Role::Observer => false,
                _ => true,
            })
            .collect();
        visible.sort_by_key(|event| event.tick);
        serde_json::to_string(&visible)
            .map(|s| GString::from(s.as_str()))
            .unwrap_or_default()
    }

    /// Size of the compact overview, not the authoritative cell dimensions.
    #[func]
    fn overview_size(&self) -> Vector2i {
        let (w, h) = overview_extent(self.sim.width(), self.sim.height());
        Vector2i::new(w as i32, h as i32)
    }

    /// Terrain-only top-down RGBA8, row-major starting at map cell (0,0).
    #[func]
    fn overview_pixels(&self) -> PackedByteArray {
        let pixels = render_overview(&self.sim);
        PackedByteArray::from(pixels.as_slice())
    }

    /// Invalidate the frontend image once per authoritative map revision.
    #[func]
    fn overview_revision(&self) -> i64 {
        self.overview.revision
    }

    #[func]
    fn map_size(&self) -> Vector2i {
        Vector2i::new(self.sim.width() as i32, self.sim.height() as i32)
    }

    #[func]
    fn chunk_side(&self) -> i64 {
        i64::from(CHUNK_SIDE)
    }

    #[func]
    fn residential_status(&self, tribe_id: i64) -> GString {
        let status = u64::try_from(tribe_id)
            .ok()
            .and_then(|id| self.sim.residential_status(id))
            .and_then(|status| serde_json::to_value(status).ok());
        GString::from(
            status
                .as_ref()
                .and_then(|value| value.as_str())
                .unwrap_or("unknown_tribe"),
        )
    }

    #[func]
    fn wildlife_json(&self) -> GString {
        let value = self
            .sim
            .wildlife()
            .map(|w| {
                let animals: Vec<_> = w
                    .animals
                    .iter()
                    .map(|a| {
                        serde_json::json!({
                            "id":a.id,"species":a.species,"x":a.x,"y":a.y,"health":a.health,
                            "max_health":a.max_health,"state":a.state,
                        })
                    })
                    .collect();
                serde_json::json!({"animals":animals,"events":w.events})
            })
            .unwrap_or(serde_json::json!({"animals":[],"events":[]}));
        GString::from(value.to_string().as_str())
    }

    #[func]
    fn view_json(&self) -> GString {
        let people = self.sim.residents();
        let mut counts = std::collections::BTreeMap::<u64, usize>::new();
        for r in &people {
            if let Some(id) = r.tribe_id {
                *counts.entry(id).or_default() += 1;
            }
        }
        let tribes: Vec<_> = self
            .sim
            .tribes()
            .into_iter()
            .map(|t| {
                serde_json::json!({
                    "id": t.id, "x": t.x, "y": t.y, "species": t.species,
                    "members": counts.get(&t.id).copied().unwrap_or(0),
                    "lodging_capacity": t.economy.lodging_capacity(),
                    "residence_count": t.economy.residence_count(),
                    "economy": t.economy,
                    "food_dispute": self.sim.food_dispute_quote(t.id),
                    "industry": self.sim.economic_development().and_then(|d| d.towns.get(&t.id)).map(|i| serde_json::json!({
                        "farm": i.farm, "pasture": i.pasture, "herd": i.herd,
                        "harvested_food": i.harvested_food, "slaughtered_food": i.slaughtered_food,
                        "famine": i.famine, "sick_count": i.sick.len(), "production": i.production, "crop_plan": i.crop_plan, "building_conditions": i.building_conditions,
                    })),
                    "market": self.sim.economic_development().and_then(|d| d.commerce.towns.get(&t.id)).map(|m| serde_json::json!({
                        "completed_trades": m.completed_trades, "price": m.price,
                        "issued": m.issued, "wallet": m.wallet, "treasury": m.treasury,
                        "bank": m.bank, "loan": m.loan, "tax_basis_points": m.tax_basis_points, "transport_tools": m.transport_kits.len(),
                        "tax_override":m.tax_override,"market_policy":m.market_policy,"policy_override":m.policy_override,
                        "organizations": m.organizations.iter().map(|o| serde_json::json!({
                            "kind":o.kind,"leader":o.leader,"members":o.members.len(),"funds":o.funds,"stock":o.stock,"transactions":o.transactions,"process":o.process
                        })).collect::<Vec<_>>(),
                    })),
                    "shipments": self.sim.economic_development().map(|d| d.commerce.shipments.iter().filter(|s| s.cargo.owner == t.id || s.cargo.receiver == t.id).collect::<Vec<_>>()),
                    "market_history": self.sim.economic_development().map(|d| d.commerce.history.iter().rev().filter(|e| e.from == t.id || e.to == t.id).take(6).collect::<Vec<_>>()),
                    "industry_history": self.sim.economic_development().map(|d| d.history.iter().rev().filter(|e| e.tribe == t.id).take(6).collect::<Vec<_>>()),

                })
            })
            .collect();
        let residents: Vec<_> = people
            .into_iter()
            .map(|r| {
                serde_json::json!({
                    "id":r.id, "tribe_id":r.tribe_id, "species":r.species, "x":r.x, "y":r.y,
                    "age_ticks":r.age_ticks, "hunger":r.hunger, "energy":r.energy,
                    "health":r.health, "activity":r.activity, "combat_duty":r.combat_duty,
                })
            })
            .collect();
        let view = serde_json::json!({
            "seed": self.sim.seed().to_string(),
            "tick": self.sim.tick().to_string(),
            "width": self.sim.width(),
            "height": self.sim.height(),
            "residents": residents,
            "tribes": tribes,
            "relations": self.sim.relations(),
            "combat_enabled": self.sim.combat_enabled(),
            "ecology_enabled": self.sim.ecology_enabled(),
            "economic_development_enabled": self.sim.economic_development().is_some(),
            "roads": self.sim.economic_development().map_or(&[][..], |d| d.commerce.roads()),
            "economic_hazards": self.sim.economic_development().map(|d| serde_json::json!({"disease":d.disease_enabled,"famine":d.famine_enabled})),
            "valley":self.sim.valley(),
            "valley_crisis": self.sim.valley_crisis(),
            "civilization":self.sim.civilization(),
        });
        GString::from(view.to_string().as_str())
    }

    #[func]
    fn tile_info(&self, x: i64, y: i64) -> PackedInt32Array {
        let (Ok(x), Ok(y)) = (coord(x), coord(y)) else {
            return PackedInt32Array::new();
        };
        self.sim
            .tile_at(x, y)
            .map(|tile| PackedInt32Array::from(tile_codes(tile).as_slice()))
            .unwrap_or_default()
    }

    #[func]
    fn tile_chunk(&self, cx: i64, cy: i64) -> PackedInt32Array {
        let (Ok(cx), Ok(cy)) = (coord(cx), coord(cy)) else {
            return PackedInt32Array::new();
        };
        let codes: Vec<i32> = self
            .sim
            .tile_chunk(cx, cy)
            .into_iter()
            .flat_map(tile_codes)
            .collect();
        PackedInt32Array::from(codes.as_slice())
    }

    #[func]
    fn tile_ecology(&self, x: i64, y: i64) -> PackedInt32Array {
        let (Ok(x), Ok(y)) = (coord(x), coord(y)) else {
            return PackedInt32Array::new();
        };
        self.sim
            .ecology_at(x, y)
            .filter(|source| source.kind != genesis_core::EcologyKind::Wildlife)
            .map(|source| PackedInt32Array::from(ecology_codes(Some(source)).as_slice()))
            .unwrap_or_default()
    }

    #[func]
    fn ecology_chunk(&self, cx: i64, cy: i64) -> PackedInt32Array {
        let (Ok(cx), Ok(cy)) = (coord(cx), coord(cy)) else {
            return PackedInt32Array::new();
        };
        if !self.sim.ecology_enabled() {
            return PackedInt32Array::new();
        }
        let codes: Vec<i32> = self
            .sim
            .ecology_chunk(cx, cy)
            .into_iter()
            .flat_map(|source| {
                ecology_codes(source.filter(|v| v.kind != genesis_core::EcologyKind::Wildlife))
            })
            .collect();
        PackedInt32Array::from(codes.as_slice())
    }

    #[func]
    fn edit_brush(
        &mut self,
        x: i64,
        y: i64,
        radius: i64,
        op: i64,
        value: i64,
        amount: i64,
    ) -> VarDictionary {
        self.submit(brush(x, y, radius), operation(op, value, amount))
    }

    #[func]
    #[allow(clippy::too_many_arguments)]
    fn edit_rect(
        &mut self,
        x0: i64,
        y0: i64,
        x1: i64,
        y1: i64,
        op: i64,
        value: i64,
        amount: i64,
    ) -> VarDictionary {
        self.submit(
            rect(x0, y0, x1, y1).map(EditArea::Rectangle),
            operation(op, value, amount),
        )
    }

    #[func]
    #[allow(clippy::too_many_arguments)]
    fn edit_flood(
        &mut self,
        x: i64,
        y: i64,
        x0: i64,
        y0: i64,
        x1: i64,
        y1: i64,
        op: i64,
        value: i64,
        amount: i64,
    ) -> VarDictionary {
        self.submit(flood(x, y, x0, y0, x1, y1), operation(op, value, amount))
    }

    #[func]
    fn deposit_brush(
        &mut self,
        x: i64,
        y: i64,
        radius: i64,
        resource: i64,
        amount: i64,
        density: i64,
    ) -> VarDictionary {
        self.submit(
            brush(x, y, radius),
            deposit_density(resource, amount, density),
        )
    }

    #[func]
    #[allow(clippy::too_many_arguments)]
    fn deposit_rect(
        &mut self,
        x0: i64,
        y0: i64,
        x1: i64,
        y1: i64,
        resource: i64,
        amount: i64,
        density: i64,
    ) -> VarDictionary {
        self.submit(
            rect(x0, y0, x1, y1).map(EditArea::Rectangle),
            deposit_density(resource, amount, density),
        )
    }

    #[func]
    #[allow(clippy::too_many_arguments)]
    fn deposit_flood(
        &mut self,
        x: i64,
        y: i64,
        x0: i64,
        y0: i64,
        x1: i64,
        y1: i64,
        resource: i64,
        amount: i64,
        density: i64,
    ) -> VarDictionary {
        self.submit(
            flood(x, y, x0, y0, x1, y1),
            deposit_density(resource, amount, density),
        )
    }

    #[func]
    fn undo_edit(&mut self) -> VarDictionary {
        if !self.mode.allows(Capability::EditMap) {
            return outcome(Err("map editing requires Editor mode".into()));
        }
        let result = self.sim.undo().map_err(|err| err.to_string());
        self.overview.edit(&result);
        outcome(result)
    }

    #[func]
    fn redo_edit(&mut self) -> VarDictionary {
        if !self.mode.allows(Capability::EditMap) {
            return outcome(Err("map editing requires Editor mode".into()));
        }
        let result = self.sim.redo().map_err(|err| err.to_string());
        self.overview.edit(&result);
        outcome(result)
    }

    #[func]
    fn snapshot_json(&self) -> GString {
        serde_json::to_string(&self.sim.snapshot())
            .map(|s| GString::from(s.as_str()))
            .unwrap_or_default()
    }

    #[func]
    fn advance(&mut self) -> i64 {
        if !self.mode.allows(Capability::ControlTime) {
            return 0;
        }
        self.advance_one() as i64
    }

    #[func]
    fn advance_ticks(&mut self, requested: i64) -> i64 {
        if !self.mode.allows(Capability::ControlTime) || !(1..=MAX_ADVANCE).contains(&requested) {
            return 0;
        }
        let mut done = 0;
        for _ in 0..requested {
            if self.sim.tick() == u64::MAX {
                break;
            }
            self.advance_one();
            done += 1;
        }
        done
    }

    /// Timer-driven advancement, not a different simulation. Never skip a
    /// tick's work; if its budget is reached, yield to the next timer callback.
    /// Manual deterministic callers keep using advance_ticks.
    #[func]
    fn advance_ticks_budgeted(&mut self, requested: i64) -> i64 {
        if !self.mode.allows(Capability::ControlTime) || !(1..=MAX_ADVANCE).contains(&requested) {
            return 0;
        }
        let started = std::time::Instant::now();
        let budget =
            std::time::Duration::from_millis(self.ai.performance_preset().timer_budget_ms());
        let mut done = 0;
        for _ in 0..requested {
            if self.sim.tick() == u64::MAX || (done > 0 && started.elapsed() >= budget) {
                break;
            }
            self.advance_one();
            done += 1;
        }
        done
    }

    #[func]
    fn queue_resident(&mut self, code: i64) -> bool {
        if !self.mode.allows(Capability::SpawnResidents) {
            return false;
        }
        let Some(species) = species(code) else {
            return false;
        };
        self.sim.queue(Command::Spawn { species }).is_ok()
    }

    #[func]
    fn queue_resident_at(&mut self, code: i64, x: i64, y: i64) -> bool {
        if !self.mode.allows(Capability::SpawnResidents) {
            return false;
        }
        let (Some(species), Ok(x), Ok(y)) = (species(code), coord(x), coord(y)) else {
            return false;
        };
        if !self
            .sim
            .terrain_at(x, y)
            .is_some_and(|terrain| terrain != Terrain::River)
        {
            return false;
        }
        self.sim.queue(Command::SpawnAt { species, x, y }).is_ok()
    }

    #[func]
    fn terrain_code(&self, x: i64, y: i64) -> i32 {
        let (Ok(x), Ok(y)) = (u32::try_from(x), u32::try_from(y)) else {
            return -1;
        };
        self.sim
            .terrain_at(x, y)
            .and_then(|t| PALETTE.iter().position(|p| p == &t))
            .map_or(-1, |i| i as i32)
    }

    /// The trusted local client supplies a fixed app-private save path, never AI input.
    #[func]
    fn write_save(&self, path: GString) -> GString {
        if !self.session.allows_io() {
            return GString::from("tutorial world cannot access save files");
        }
        let result = serde_json::to_string(&self.sim.snapshot())
            .map_err(|e| e.to_string())
            .and_then(|s| {
                genesis_storage::save(path.to_string(), &s).map_err(|e| e.to_string())?;
                self.ai.write_learning_metadata(&path.to_string(), &s)
            });
        GString::from(result.err().unwrap_or_default().as_str())
    }

    /// Read only the current slot's display metadata. This does not replace the
    /// world, load the AI sidecar, dispatch inference, or claim restore succeeded.
    #[func]
    fn save_preview_json(&self, path: GString) -> GString {
        if !self.session.allows_io() {
            return GString::from("{\"ok\":false}");
        }
        let result = genesis_storage::load_readonly(path.to_string(), Slot::Current)
            .ok()
            .and_then(|payload| {
                let snapshot = serde_json::from_str::<Snapshot>(&payload).ok()?;
                Some((snapshot, save_payload_fingerprint(&payload)))
            })
            .map(|(snapshot, fingerprint)| {
                serde_json::json!({
                    "ok": true,
                    "fingerprint": fingerprint,
                    "seed": snapshot.seed.to_string(),
                    "tick": snapshot.tick,
                    "width": snapshot.width,
                    "height": snapshot.height,
                    "residents": snapshot.entities.len(),
                    "tribes": snapshot.tribes.len(),
                    "scenario": if snapshot.valley.is_some() { "valley" }
                        else if snapshot.civilization.is_some() { "civilization" }
                        else { "world" },
                })
            })
            .unwrap_or_else(|| serde_json::json!({"ok": false}));
        GString::from(result.to_string().as_str())
    }

    #[func]
    fn read_save(&mut self, path: GString, previous: bool) -> GString {
        self.read_save_checked(path, previous, None)
    }

    /// Only the current generation whose exact bytes the user confirmed may
    /// replace the current world. The compared bytes are the ones restored.
    #[func]
    fn read_save_confirmed(&mut self, path: GString, fingerprint: GString) -> GString {
        let expected = fingerprint.to_string();
        self.read_save_checked(path, false, Some(&expected))
    }
}

fn save_payload_fingerprint(payload: &str) -> String {
    ring::digest::digest(&ring::digest::SHA256, payload.as_bytes())
        .as_ref()
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

impl GenesisWorld {
    fn read_save_checked(
        &mut self,
        path: GString,
        previous: bool,
        expected: Option<&str>,
    ) -> GString {
        if !self.session.allows_io() {
            return GString::from("tutorial world cannot access save files");
        }
        if !self.mode.allows(Capability::LoadWorld) {
            return GString::from("mode does not allow world loading");
        }
        let slot = if previous {
            Slot::Previous
        } else {
            Slot::Current
        };
        let result = genesis_storage::load(path.to_string(), slot)
            .map_err(|e| e.to_string())
            .and_then(|s| {
                if expected.is_some_and(|wanted| save_payload_fingerprint(&s) != wanted) {
                    return Err("save_changed".into());
                }
                let snapshot = serde_json::from_str::<Snapshot>(&s).map_err(|e| e.to_string())?;
                let mut pending = OverviewState::default();
                pending.restored_commands(&snapshot.pending);
                Simulation::restore(snapshot).map(|sim| (sim, pending.restored_paints, s))
            });
        match result {
            Ok((sim, restored_paints, saved_snapshot)) => {
                self.replace_world(sim);
                self.overview.restored_paints = restored_paints;
                self.ai.read_learning_metadata(
                    &path.to_string(),
                    &saved_snapshot,
                    previous,
                    self.sim.valley().is_some(),
                );
                GString::default()
            }
            Err(err) => GString::from(err.as_str()),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn playable_starts_have_only_wild_food_and_keep_legacy_fixtures() {
        for sim in [
            survival_demo_with_ecology(true),
            residential_demo_with_ecology(true),
            realm_demo_with_ecology(false, true),
            realm_demo_with_ecology(true, true),
            ecology_demo_with_ecology(true),
            Simulation::playable_valley_demo().ok(),
            Simulation::playable_civilization_demo().ok(),
        ] {
            let sim = sim.expect("player scenario");
            assert!(sim.richer_ecology_enabled());
            assert!(sim.population() > 0);
            for y in 0..sim.height() {
                for x in 0..sim.width() {
                    assert!(sim
                        .tile_at(x, y)
                        .unwrap()
                        .deposit
                        .is_none_or(|d| d.resource != Resource::Food));
                }
            }
        }
        for legacy in [
            survival_demo(),
            residential_demo(),
            tribal_demo(),
            playable_demo(),
            Simulation::valley_demo().ok(),
            Simulation::civilization_demo().ok(),
        ] {
            let legacy = legacy.expect("controlled legacy fixture");
            assert!(!legacy.richer_ecology_enabled());
            assert!(
                (0..legacy.height()).any(|y| (0..legacy.width()).any(|x| legacy
                    .tile_at(x, y)
                    .unwrap()
                    .deposit
                    .is_some_and(|d| d.resource == Resource::Food)))
            );
        }
    }

    #[test]
    fn playable_demos_survive_by_wild_gathering() {
        use genesis_core::{EconomyEvent, EventKind};
        for (name, sim) in [
            ("survival", survival_demo_with_ecology(true)),
            ("residential", residential_demo_with_ecology(true)),
            ("tribal", realm_demo_with_ecology(false, true)),
            ("campaign", realm_demo_with_ecology(true, true)),
            ("ecology", ecology_demo_with_ecology(true)),
            ("valley", Simulation::playable_valley_demo().ok()),
            (
                "civilization",
                Simulation::playable_civilization_demo().ok(),
            ),
        ] {
            let mut sim = sim.unwrap();
            let initial = sim.population();
            let mut alive200 = 0;
            let mut food = 0u64;
            for i in 1..=600 {
                for event in sim.step() {
                    match event.kind {
                        EventKind::Gathered {
                            resource: Resource::Food,
                            amount,
                            ..
                        }
                        | EventKind::Economy {
                            event:
                                EconomyEvent::Harvested {
                                    resource: Commodity::Food,
                                    amount,
                                    ..
                                },
                        } => food += u64::from(amount),
                        _ => {}
                    }
                }
                if i == 200 {
                    alive200 = sim.population();
                }
            }
            eprintln!("PLAYABLE_DEMO_WILD {name} initial={initial} alive200={alive200} alive600={} wild_food={food}",sim.population());
            assert!(
                food > 0 && alive200 > initial / 2 && sim.population() > 0,
                "{name} no successful early food survival"
            );
        }
    }

    #[test]
    fn residential_demo_builds_distinct_funded_homes_without_player_and_stops_at_capacity() {
        use genesis_core::{EconomyEvent, EventKind, ResidentialExpansion};
        let mut world = residential_demo().expect("ready demo camp");
        let initial = world.snapshot();
        assert_eq!(world.population(), 48);
        assert!(initial.tribes[0].economy.placed.is_empty());
        assert_eq!(
            world.residential_status(1),
            Some(ResidentialExpansion::NeedsSettlement)
        );
        assert!(!world.combat_enabled());
        assert_eq!(
            initial,
            residential_demo().expect("deterministic camp").snapshot()
        );
        let mut housing = Vec::new();
        let mut enough_at = None;
        for _ in 0..480 {
            for event in world.step() {
                if let EventKind::Economy {
                    event: EconomyEvent::BuiltAt { placement, .. },
                } = event.kind
                {
                    if matches!(
                        placement.building,
                        Building::Settlement | Building::Residence
                    ) {
                        assert_eq!((placement.width, placement.height), (2, 2));
                        for y in placement.y..placement.y + placement.height {
                            for x in placement.x..placement.x + placement.width {
                                assert_eq!(world.building_at(x, y), Some((1, placement)));
                            }
                        }
                        housing.push(placement);
                    }
                }
            }
            let tribes = world.tribes();
            let economy = &tribes[0].economy;
            if world.residential_status(1) == Some(ResidentialExpansion::EnoughHousing)
                && economy.residence_count() == 2
            {
                assert!(world.population() > 40);
                enough_at.get_or_insert(world.tick());
            }
            if enough_at.is_some_and(|tick| world.tick() - tick >= 40) {
                assert_eq!(economy.residence_count(), 2);
                assert_eq!(economy.lodging_capacity(), 60);
                assert!(economy.lodging_used <= economy.lodging_capacity());
                break;
            }
        }
        assert!(
            enough_at.is_some(),
            "no two-room growth: {:?}",
            world.tribes()
        );
        assert_eq!(housing.len(), 3, "first center plus two independent houses");
        let snapshot = world.snapshot();
        assert_eq!(
            Simulation::restore(snapshot.clone()).unwrap().snapshot(),
            snapshot
        );
    }

    #[test]
    fn tutorial_is_restricted_to_a_fresh_editor_session() {
        assert!(WorldSession::Fresh.allows_tutorial(Role::Editor));
        assert!(!WorldSession::Fresh.allows_tutorial(Role::God));
        assert!(!WorldSession::Fresh.allows_tutorial(Role::Observer));
        let mut session = WorldSession::Fresh;
        session.mark_used();
        assert!(!session.allows_tutorial(Role::Editor));
        session = WorldSession::Tutorial;
        session.mark_used();
        assert_eq!(session, WorldSession::Tutorial);
        assert!(!session.allows_tutorial(Role::Editor));
        assert!(!session.allows_io());
        assert!(!session.allows_role(Role::God));
        assert!(session.allows_role(Role::Editor));
        assert!(session.allows_role(Role::Observer));
        assert!(WorldSession::Normal.allows_io());
    }

    #[test]
    fn tutorial_fixture_is_isolated_flat_and_unstocked_until_learner_edit() {
        let mut sim = tutorial_world().expect("tutorial fixture");
        assert_eq!(sim.snapshot(), tutorial_world().unwrap().snapshot());
        assert_eq!(
            (sim.width(), sim.height(), sim.tick(), sim.population()),
            (16, 16, 1, 6)
        );
        assert!(!sim.combat_enabled());
        assert!(sim.undo().is_err());
        let tribes = sim.tribes();
        assert_eq!(tribes.len(), 1);
        assert_eq!(
            (tribes[0].x, tribes[0].y, tribes[0].economy.stock.food),
            (7, 7, 0)
        );
        for y in 0..16 {
            for x in 0..16 {
                let tile = sim.tile_at(x, y).unwrap();
                assert_eq!((tile.terrain, tile.elevation), (Terrain::Grassland, 1));
                assert!(tile
                    .deposit
                    .is_none_or(|deposit| deposit.resource != Resource::Food));
            }
        }
        assert_eq!(
            sim.tile_at(7, 8).unwrap().deposit.unwrap().resource,
            Resource::Wood
        );
        assert_eq!(
            sim.tile_at(6, 7).unwrap().deposit.unwrap().resource,
            Resource::Stone
        );
        assert!(sim.tile_at(8, 7).unwrap().deposit.is_none());
    }

    #[test]
    fn tutorial_food_paint_advances_real_native_harvest_and_eating() {
        use genesis_core::{EconomyEvent, EventKind};
        let mut sim = tutorial_world().unwrap();
        let edit = MapEdit {
            area: EditArea::Brush {
                x: 8,
                y: 7,
                radius: 0,
            },
            operation: operation(4, 1, 40).unwrap(),
        };
        assert!(Role::Editor.allows(Capability::EditMap));
        assert!(!Role::Editor.allows(Capability::ControlTime));
        assert_eq!(sim.edit(edit).unwrap().changed_tiles, 1);
        assert_eq!(sim.tile_at(8, 7).unwrap().deposit.unwrap().amount, 40);
        assert!(Role::Observer.allows(Capability::ControlTime));
        assert!(!Role::Observer.allows(Capability::EditMap));
        let mut eaten = 0;
        let mut gathered = 0;
        for _ in 0..70 {
            for event in sim.step() {
                match event.kind {
                    EventKind::Ate { .. } => eaten += 1,
                    EventKind::Gathered {
                        x: 8,
                        y: 7,
                        resource: Resource::Food,
                        amount,
                        ..
                    }
                    | EventKind::Economy {
                        event:
                            EconomyEvent::Harvested {
                                x: 8,
                                y: 7,
                                resource: Commodity::Food,
                                amount,
                                ..
                            },
                    } => gathered += amount,
                    _ => {}
                }
            }
        }
        let remaining = sim.tile_at(8, 7).unwrap().deposit.map_or(0, |d| d.amount);
        assert!(
            eaten > 0 && gathered > 0,
            "workers must use the actual food"
        );
        assert_eq!(40, remaining + gathered);
        assert_eq!(sim.tick(), 71);
        assert!(sim
            .residents()
            .iter()
            .all(|resident| resident.tribe_id == Some(1) && resident.health > 0));
        assert!(sim.tribes()[0].economy.stock.total() > 0);
    }

    fn paint_tile(
        sim: &mut Simulation,
        x: u32,
        y: u32,
        terrain: Terrain,
    ) -> Result<EditOutcome, String> {
        sim.edit(MapEdit {
            area: EditArea::Brush { x, y, radius: 0 },
            operation: EditOperation::SetTerrain(terrain),
        })
        .map_err(|err| err.to_string())
    }

    fn overview_corners(world_size: (u32, u32), out_size: (u32, u32)) {
        let (w, h) = world_size;
        let (iw, ih) = out_size;
        let mut sim = Simulation::with_dimensions(42, w, h).unwrap();
        let corners = [
            (0, 0, Terrain::Forest),
            (w - 1, 0, Terrain::Desert),
            (0, h - 1, Terrain::Snow),
            (w - 1, h - 1, Terrain::Mana),
        ];
        for (x, y, terrain) in corners {
            paint_tile(&mut sim, x, y, terrain).unwrap();
        }
        let snapshot = sim.snapshot();
        let pixels = render_overview(&sim);
        assert_eq!(overview_extent(w, h), out_size);
        assert_eq!(pixels.len(), (iw * ih * 4) as usize);
        for index_terrain in [
            (0, Terrain::Forest),
            (iw - 1, Terrain::Desert),
            ((ih - 1) * iw, Terrain::Snow),
            (iw * ih - 1, Terrain::Mana),
        ] {
            let (cell, terrain) = index_terrain;
            let i = (cell * 4) as usize;
            assert_eq!(pixels[i..i + 4], overview_rgba(terrain));
        }
        assert_eq!(sim.snapshot(), snapshot, "overview is read-only");
    }

    #[test]
    fn native_overview_covers_512_cells_per_side_with_exact_corner_colors() {
        overview_corners((512, 512), (512, 512));
    }

    #[test]
    fn native_overview_downsampling_preserves_aspect_and_endpoints() {
        overview_corners((1536, 768), (1024, 512));
        assert_eq!(overview_extent(768, 1536), (512, 1024));
        assert_eq!(overview_extent(2, 4096), (2, 1024));
        assert_eq!(overview_extent(1, 4096), (1, 1024));
        assert_eq!(overview_sample(0, 1, 1), 0);
        assert_eq!(overview_sample(1, 2, 2), 1);
        assert_eq!(overview_sample(1023, 1024, 4096), 4095);
        assert_eq!(overview_sample(1, 3, 6), 3);
    }

    #[test]
    fn native_overview_revision_changes_only_for_committed_map_mutations_and_replace() {
        let mut sim = Simulation::with_dimensions(4, 16, 16).unwrap();
        let mut overview = OverviewState::default();
        let old = sim.terrain_at(0, 0).unwrap();
        let changed = if old == Terrain::Forest {
            Terrain::Mana
        } else {
            Terrain::Forest
        };
        overview.edit(&paint_tile(&mut sim, 0, 0, old));
        overview.edit(&paint_tile(&mut sim, 16, 0, changed));
        assert_eq!(overview.revision, 0);
        overview.edit(&paint_tile(&mut sim, 0, 0, changed));
        assert_eq!(overview.revision, 1);
        let deposit = MapEdit {
            area: EditArea::Brush {
                x: 0,
                y: 0,
                radius: 0,
            },
            operation: EditOperation::SetDeposit(Some(Deposit {
                resource: Resource::Food,
                amount: 42,
            })),
        };
        overview.edit(&sim.edit(deposit).map_err(|err| err.to_string()));
        assert_eq!(overview.revision, 2);
        overview.edit(&sim.undo().map_err(|err| err.to_string()));
        assert_eq!(overview.revision, 3);
        overview.edit(&sim.redo().map_err(|err| err.to_string()));
        assert_eq!(overview.revision, 4);
        for _ in 0..6 {
            let before = overview.paint_baseline(&sim);
            sim.step();
            overview.step(&sim, before);
        }
        assert_eq!(overview.revision, 4);
        overview.world_replaced();
        assert_eq!(overview.revision, 5);
    }

    #[test]
    fn restored_pending_paint_invalidates_only_when_there_is_a_visible_change() {
        let sim = Simulation::new(2);
        let at = (0, 0);
        let unchanged = sim.terrain_at(at.0, at.1).unwrap();
        let changed = if unchanged == Terrain::Snow {
            Terrain::Desert
        } else {
            Terrain::Snow
        };
        for (terrain, expected) in [(unchanged, 0), (changed, 1)] {
            let mut snapshot = sim.snapshot();
            snapshot.pending.push(Command::Paint {
                x: at.0,
                y: at.1,
                terrain,
            });
            snapshot.pending.push(Command::Paint {
                x: u32::MAX,
                y: u32::MAX,
                terrain,
            });
            let mut overview = OverviewState::default();
            overview.restored_commands(&snapshot.pending);
            let mut restored = Simulation::restore(snapshot).unwrap();
            let before = overview.paint_baseline(&restored);
            restored.step();
            overview.step(&restored, before);
            assert_eq!(overview.revision, expected);
            assert!(overview.paint_baseline(&restored).is_empty());
        }
    }

    #[test]
    fn numeric_inputs_do_not_wrap_or_mutate_on_invalid_values() {
        assert!(coord(-1).is_err());
        assert!(coord(i64::MAX).is_err());
        assert!(brush(0, 0, i64::from(MAX_BRUSH_RADIUS) + 1).is_err());
        assert!(rect(-1, 0, 5, 3).is_err());
        assert!(flood(0, 0, 0, 0, i64::MAX, 5).is_err());
        assert!(operation(0, 4_294_967_296, 0).is_err());
        assert!(operation(1, 65_536, 0).is_err());
        assert!(operation(2, 200, 0).is_err());
        assert!(operation(3, 1, 0).is_err());
        assert!(operation(4, 0, 1).is_err());
        assert!(operation(4, 4, 10).is_err());
        assert!(operation(4, 1, 0).is_err());
        assert!(operation(4, 1, 1_001).is_err());
        assert!(operation(5, 3, i64::MAX).is_err());
        assert!(operation(4, 0, 0).is_ok());
        assert!(deposit_density(1, 30, -1).is_err());
        assert!(deposit_density(1, 30, 101).is_err());
        assert!(deposit_density(1, 30, 0).is_ok());
        assert_eq!(
            deposit_density(3, 1_000, 100),
            Ok(EditOperation::DepositDensity {
                deposit: Some(Deposit {
                    resource: Resource::Stone,
                    amount: 1_000
                }),
                percent: 100
            })
        );
    }

    #[test]
    fn packed_tile_contract_is_stable() {
        assert_eq!(
            tile_codes(Tile {
                terrain: Terrain::Mana,
                elevation: -3,
                deposit: Some(Deposit {
                    resource: Resource::Wood,
                    amount: 100
                }),
            }),
            [6, -3, 2, 100]
        );
        assert_eq!(
            tile_codes(Tile {
                terrain: Terrain::Grassland,
                elevation: 0,
                deposit: None
            }),
            [0, 0, 0, 0]
        );
    }
}
