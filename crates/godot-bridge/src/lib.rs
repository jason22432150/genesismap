//! Godot is a view/controller. All authoritative mutations go through genesis-core.
mod ai_runtime;

use ai_runtime::AiRuntime;
use genesis_core::{
    Building, Capability, Command, Commodity, Deposit, DiplomaticAction, DiplomaticKind, EditArea,
    EditOperation, EditOutcome, Event, MapEdit, NationPolicy, Rect, Resource, Role, Simulation,
    Snapshot, Species, Terrain, Tile, TribeAction, CHUNK_SIDE, MAX_BRUSH_RADIUS,
    MAX_DEPOSIT_AMOUNT, MAX_ELEVATION, MIN_ELEVATION,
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
    mode: Role,
    recent: VecDeque<Event>,
    recent_control: VecDeque<Event>,
    ai: AiRuntime,
    base: Base<RefCounted>,
}

#[godot_api]
impl IRefCounted for GenesisWorld {
    fn init(base: Base<RefCounted>) -> Self {
        Self {
            sim: Simulation::new(0),
            session: WorldSession::Fresh,
            mode: Role::Editor,
            recent: VecDeque::new(),
            recent_control: VecDeque::new(),
            ai: AiRuntime::new(),
            base,
        }
    }
}

const MAX_ADVANCE: i64 = 100;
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

fn tutorial_world() -> Option<Simulation> {
    let mut sim = Simulation::with_dimensions(24, TUTORIAL_SIDE, TUTORIAL_SIDE).ok()?;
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
    let mut sim = Simulation::with_dimensions(42, 64, 64).ok()?;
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

/// Starter world for comparing two local tribes without editing an archive.
fn tribal_demo() -> Option<Simulation> {
    realm_demo(false)
}

fn playable_demo() -> Option<Simulation> {
    realm_demo(true)
}

fn realm_demo(playable: bool) -> Option<Simulation> {
    let size = if playable { 512 } else { 64 };
    let second = if playable { 13 } else { 26 };
    let mut sim = Simulation::with_dimensions(42, size, size).ok()?;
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
        outcome(result)
    }
    fn submit_tribe(&mut self, action: TribeAction) -> bool {
        self.mode.allows(Capability::ManageTribes)
            && self.sim.queue(Command::TribeAction { action }).is_ok()
    }

    fn replace_world(&mut self, sim: Simulation) {
        self.sim = sim;
        self.session = WorldSession::Normal;
        self.recent.clear();
        self.recent_control.clear();
        self.ai.clear_world();
    }

    fn advance_one(&mut self) -> usize {
        self.session.mark_used();
        let events = self.sim.step();
        if self.session != WorldSession::Tutorial {
            self.ai.tick(&mut self.sim, &events);
        }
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
    fn queue_tribe_build(&mut self, id: i64, code: i64) -> bool {
        let Ok(tribe_id) = u64::try_from(id) else {
            return false;
        };
        let building = match code {
            0 => Building::Settlement,
            1 => Building::Warehouse,
            2 => Building::Workshop,
            _ => return false,
        };
        if tribe_id == 0 {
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
    fn set_ai_profile(
        &mut self,
        id: GString,
        endpoint: GString,
        model: GString,
        require_key: bool,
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
    fn ai_status_json(&self) -> GString {
        GString::from(self.ai.status().as_str())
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
        if role != Role::Editor {
            self.session.mark_used();
        }
        true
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

    #[func]
    fn map_size(&self) -> Vector2i {
        Vector2i::new(self.sim.width() as i32, self.sim.height() as i32)
    }

    #[func]
    fn chunk_side(&self) -> i64 {
        i64::from(CHUNK_SIDE)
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
                    "economy": t.economy,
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
        outcome(self.sim.undo().map_err(|err| err.to_string()))
    }

    #[func]
    fn redo_edit(&mut self) -> VarDictionary {
        if !self.mode.allows(Capability::EditMap) {
            return outcome(Err("map editing requires Editor mode".into()));
        }
        outcome(self.sim.redo().map_err(|err| err.to_string()))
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
            .and_then(|s| genesis_storage::save(path.to_string(), &s).map_err(|e| e.to_string()));
        GString::from(result.err().unwrap_or_default().as_str())
    }

    #[func]
    fn read_save(&mut self, path: GString, previous: bool) -> GString {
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
            .and_then(|s| serde_json::from_str::<Snapshot>(&s).map_err(|e| e.to_string()))
            .and_then(Simulation::restore);
        match result {
            Ok(sim) => {
                self.replace_world(sim);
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
