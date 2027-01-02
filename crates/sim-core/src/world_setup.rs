//! Explicit game-start configuration. The original demos and save schema remain
//! intact; custom worlds are completely staged before the bridge publishes them.
use crate::{EditArea, EditOperation, MapEdit, Rect, Simulation, Species, Terrain};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Scenario {
    Valley,
    Civilization,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum MapPreset {
    Plain,
    Valley,
    WoodedHills,
}
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct VillageSpec {
    pub species: Species,
    pub count: u16,
}
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct WorldSetup {
    pub scenario: Scenario,
    pub map: MapPreset,
    pub seed: u64,
    pub width: u32,
    pub height: u32,
    pub villages: Vec<VillageSpec>,
}

impl WorldSetup {
    fn validate(&self) -> Result<(), String> {
        let (size, lo, hi, count) = match self.scenario {
            Scenario::Valley => ((64, 48), 4, 12, 2),
            Scenario::Civilization => ((80, 64), 6, 24, 3),
        };
        if ![size, (128, 96), (256, 192)].contains(&(self.width, self.height)) {
            return Err("unsupported scenario size".into());
        }
        if self.villages.len() != count
            || self.villages.iter().any(|v| !(lo..=hi).contains(&v.count))
        {
            return Err("invalid scenario villages".into());
        }
        if self
            .villages
            .iter()
            .map(|v| usize::from(v.count))
            .sum::<usize>()
            > crate::POPULATION_LIMIT
        {
            return Err("population exceeds world limit".into());
        }
        Ok(())
    }
}

fn paint(sim: &mut Simulation, rect: Rect, terrain: Terrain, elevation: i16) -> Result<(), String> {
    for operation in [
        EditOperation::SetTerrain(terrain),
        EditOperation::SetElevation(elevation),
    ] {
        sim.edit(MapEdit {
            area: EditArea::Rectangle(rect),
            operation,
        })
        .map_err(|_| "map terrain".to_owned())?;
    }
    Ok(())
}
fn rect(x0: u32, y0: u32, x1: u32, y1: u32) -> Rect {
    Rect { x0, y0, x1, y1 }
}

impl Simulation {
    /// The curated story maps intentionally keep their prior generator, even
    /// when ordinary worlds adopt a newer default terrain algorithm.
    pub(crate) fn with_scenario_ecology(
        seed: u64,
        width: u32,
        height: u32,
    ) -> Result<Self, crate::EditError> {
        let mut sim = Self::with_terrain_generation(
            seed,
            width,
            height,
            crate::TerrainGeneration::CoherentBiomesV2,
        )?;
        sim.enable_ecology();
        Ok(sim)
    }

    pub(crate) fn scenario_base(
        seed: u64,
        width: u32,
        height: u32,
        richer: bool,
    ) -> Result<Self, String> {
        if richer {
            Self::with_terrain_generation(
                seed,
                width,
                height,
                crate::TerrainGeneration::CoherentBiomesV2,
            )
        } else {
            Self::with_scenario_ecology(seed, width, height)
        }
        .map_err(|_| "dimensions".into())
    }

    /// Legacy authored scenario fixture used by controlled tests and learning.
    pub fn configured_world(setup: &WorldSetup) -> Result<Self, String> {
        Self::configured_world_with_ecology(setup, false)
    }

    /// Player-facing new scenario: wild food, no authored food crates.
    pub fn configured_playable_world(setup: &WorldSetup) -> Result<Self, String> {
        Self::configured_world_with_ecology(setup, true)
    }

    fn configured_world_with_ecology(setup: &WorldSetup, richer: bool) -> Result<Self, String> {
        setup.validate()?;
        let w = setup.width;
        let h = setup.height;
        let mut s = Self::scenario_base(setup.seed, w, h, richer)?;
        // Presets visibly alter the native terrain rather than merely naming
        // different seeds. The unpainted coherent terrain remains seed-specific.
        let shift = (setup.seed % 7) as u32;
        match setup.map {
            MapPreset::Plain => {
                paint(
                    &mut s,
                    rect(w / 10, h / 8, w * 9 / 10, h * 7 / 8),
                    Terrain::Grassland,
                    1,
                )?;
                paint(
                    &mut s,
                    rect(w / 8 + shift, h / 8, w / 4 + shift, h / 4),
                    Terrain::Forest,
                    2,
                )?;
            }
            MapPreset::Valley => {
                paint(
                    &mut s,
                    rect(w / 12 + shift, h / 8, w * 11 / 12, h / 4),
                    Terrain::Mountain,
                    12,
                )?;
                paint(
                    &mut s,
                    rect(w / 12, h * 3 / 4, w * 11 / 12 - shift, h * 7 / 8),
                    Terrain::Mountain,
                    10,
                )?;
                paint(
                    &mut s,
                    rect(w / 12, h / 3, w * 11 / 12, h * 2 / 3),
                    Terrain::Grassland,
                    1,
                )?;
                // Water runs beside the northern ridge, never through camps.
                paint(
                    &mut s,
                    rect(w / 12, h / 4 + 2, w * 11 / 12, h / 4 + 3),
                    Terrain::River,
                    -1,
                )?;
            }
            MapPreset::WoodedHills => {
                paint(
                    &mut s,
                    rect(w / 10, h / 10, w * 9 / 10, h * 9 / 10),
                    Terrain::Forest,
                    3,
                )?;
                paint(
                    &mut s,
                    rect(w / 6 + shift, h / 7, w / 3 + shift, h / 3),
                    Terrain::Mountain,
                    9,
                )?;
                paint(
                    &mut s,
                    rect(w * 2 / 3 - shift, h * 2 / 3, w * 5 / 6 - shift, h * 5 / 6),
                    Terrain::Mountain,
                    11,
                )?;
            }
        }
        let (base_w, base_h, points): (u32, u32, &[(u32, u32)]) = match setup.scenario {
            Scenario::Valley => (64, 48, &[(20, 22), (35, 22)]),
            Scenario::Civilization => (80, 64, &[(20, 22), (40, 22), (30, 41)]),
        };
        let camps: Vec<_> = setup
            .villages
            .iter()
            .zip(points)
            .map(|(v, &(x, y))| {
                (
                    v.species,
                    v.count,
                    x + (w - base_w) / 2,
                    y + (h - base_h) / 2,
                )
            })
            .collect();
        // Level separate founding areas and narrow connected paths. Material
        // deposits and proper building placement are initialized by the same
        // scenario functions as the legacy starts.
        let hub = (camps[0].2, camps[0].3);
        for &(_, _, x, y) in &camps {
            let r = if setup.scenario == Scenario::Valley {
                4
            } else {
                7
            };
            paint(
                &mut s,
                rect(x - r, y - r, x + r, y + r),
                Terrain::Grassland,
                1,
            )?;
            paint(
                &mut s,
                rect(hub.0.min(x), hub.1 - 1, hub.0.max(x), hub.1 + 1),
                Terrain::Grassland,
                1,
            )?;
            paint(
                &mut s,
                rect(x - 1, hub.1.min(y), x + 1, hub.1.max(y)),
                Terrain::Grassland,
                1,
            )?;
        }
        if richer && setup.scenario == Scenario::Civilization {
            s.enable_economic_development();
        }
        match setup.scenario {
            Scenario::Valley => Self::start_valley(s, &camps, richer),
            Scenario::Civilization => Self::start_civilization(s, &camps, richer),
        }
    }
}
