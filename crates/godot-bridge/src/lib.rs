//! Godot is a view/controller. All authoritative mutations go through genesis-core.
use genesis_core::{Command, Simulation, Snapshot, Species, Terrain};
use genesis_storage::Slot;
use godot::prelude::*;

struct GenesisExtension;

// SAFETY: the binding owns initialization; this type overrides no callbacks.
#[gdextension]
unsafe impl ExtensionLibrary for GenesisExtension {}

#[derive(GodotClass)]
#[class(base=RefCounted)]
struct GenesisWorld {
    sim: Simulation,
    base: Base<RefCounted>,
}

#[godot_api]
impl IRefCounted for GenesisWorld {
    fn init(base: Base<RefCounted>) -> Self {
        Self {
            sim: Simulation::new(0),
            base,
        }
    }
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

#[godot_api]
impl GenesisWorld {
    #[func]
    fn begin_world(&mut self, seed: i64) -> bool {
        let Ok(seed) = u64::try_from(seed) else {
            return false;
        };
        self.sim = Simulation::new(seed);
        true
    }

    #[func]
    fn snapshot_json(&self) -> GString {
        serde_json::to_string(&self.sim.snapshot())
            .map(|s| GString::from(s.as_str()))
            .unwrap_or_default()
    }

    #[func]
    fn advance(&mut self) -> i64 {
        self.sim.step().len() as i64
    }

    #[func]
    fn queue_resident(&mut self, species: i64) -> bool {
        let species = match species {
            0 => Species::Human,
            1 => Species::Elf,
            2 => Species::Dwarf,
            3 => Species::Orc,
            _ => return false,
        };
        self.sim.queue(Command::Spawn { species }).is_ok()
    }

    #[func]
    fn terrain_code(&self, x: i32, y: i32) -> i32 {
        let (Ok(x), Ok(y)) = (u32::try_from(x), u32::try_from(y)) else {
            return -1;
        };
        self.sim
            .terrain_at(x, y)
            .and_then(|t| PALETTE.iter().position(|p| p == &t))
            .map_or(-1, |i| i as i32)
    }

    #[func]
    fn queue_paint(&mut self, x: i32, y: i32, terrain: i32) -> bool {
        let (Ok(x), Ok(y), Ok(i)) = (u32::try_from(x), u32::try_from(y), usize::try_from(terrain))
        else {
            return false;
        };
        let Some(t) = PALETTE.get(i) else {
            return false;
        };
        if self.sim.terrain_at(x, y).is_none() {
            return false;
        }
        self.sim.queue(Command::Paint { x, y, terrain: *t }).is_ok()
    }

    /// The trusted local client supplies a fixed app-private save path, never AI input.
    #[func]
    fn write_save(&self, path: GString) -> GString {
        let result = serde_json::to_string(&self.sim.snapshot())
            .map_err(|e| e.to_string())
            .and_then(|s| genesis_storage::save(path.to_string(), &s).map_err(|e| e.to_string()));
        GString::from(result.err().unwrap_or_default().as_str())
    }

    #[func]
    fn read_save(&mut self, path: GString, previous: bool) -> GString {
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
                self.sim = sim;
                GString::default()
            }
            Err(err) => GString::from(err.as_str()),
        }
    }
}
