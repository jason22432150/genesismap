//! Procedural base terrain only. No dense map, mutable random state or tile cache.
use super::{mix, natural::NaturalRelief, Terrain, Tile};
use serde::{Deserialize, Serialize};

/// Part of the save format; changing a generator must not change previously
/// implicit tiles. Both versions still use the same sparse override mechanism.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TerrainGeneration {
    LegacyPatchesV1,
    CoherentBiomesV2,
    #[default]
    NaturalReliefV3,
}

pub(super) struct Generator {
    pub(super) version: TerrainGeneration,
    seed: u64,
    river: Option<River>,
    natural: Option<NaturalRelief>,
}
impl Generator {
    pub(super) fn new(seed: u64, width: u32, height: u32, version: TerrainGeneration) -> Self {
        let river = if version == TerrainGeneration::CoherentBiomesV2 {
            River::new(seed, width, height)
        } else {
            None
        };
        Self {
            version,
            seed,
            river,
            natural: (version == TerrainGeneration::NaturalReliefV3)
                .then(|| NaturalRelief::new(seed, width, height)),
        }
    }

    pub(super) fn tile(&self, x: u32, y: u32) -> Tile {
        match self.version {
            TerrainGeneration::LegacyPatchesV1 => legacy_tile(self.seed, x, y),
            TerrainGeneration::CoherentBiomesV2 => self.coherent_tile(x, y),
            TerrainGeneration::NaturalReliefV3 => self
                .natural
                .as_ref()
                .expect("natural generator has a drainage lattice")
                .tile(x, y),
        }
    }

    fn coherent_tile(&self, x: u32, y: u32) -> Tile {
        let channel = self
            .river
            .as_ref()
            .and_then(|river| river.classify(self.seed, x, y));
        if channel == Some(Channel::Water) {
            return Tile {
                terrain: Terrain::River,
                elevation: -1,
                deposit: None,
            };
        }
        let Climate {
            relief,
            warmth,
            humidity,
            mana,
        } = Climate::at(self.seed, x, y);
        let terrain = if warmth <= 75 || (relief >= 177 && warmth <= 113) {
            Terrain::Snow
        } else if relief >= 174 {
            Terrain::Mountain
        } else if mana >= 186 && humidity >= 102 {
            Terrain::Mana
        } else if warmth >= 147 && humidity <= 121 {
            Terrain::Desert
        } else if humidity >= 137 {
            Terrain::Forest
        } else {
            Terrain::Grassland
        };
        let elevation = match terrain {
            Terrain::Snow => 3 + (relief / 80) as i16,
            Terrain::Mountain => 4 + ((relief - 174) / 14) as i16,
            Terrain::Mana => 1 + (relief / 105) as i16,
            Terrain::Forest => (relief / 50) as i16,
            Terrain::Grassland | Terrain::Desert => (relief / 56) as i16 - 1,
            Terrain::River => unreachable!("channel classified before land"),
        };
        // Gentle banks: shore tiles keep their biome but do not jump from a
        // low waterline straight to a mountain crest.
        let elevation = match channel {
            Some(Channel::InnerBank) => elevation.min(0),
            Some(Channel::OuterBank) => elevation.min(2),
            _ => elevation,
        };
        Tile {
            terrain,
            elevation,
            deposit: None,
        }
    }
}

const Q8: u32 = 256;
const CLIMATE_GRID: u32 = 64;

/// Smoothstep in fixed point. In particular it is platform independent and
/// continuous across both lattice and render chunks.
fn smooth_weight(offset: u32, span: u32) -> u32 {
    (offset * offset * (3 * span - 2 * offset) * Q8 + span * span * span / 2) / (span * span * span)
}

fn blend(a: u32, b: u32, t: u32) -> u32 {
    (a * (Q8 - t) + b * t + Q8 / 2) / Q8
}

struct Climate {
    relief: u32,
    warmth: u32,
    humidity: u32,
    mana: u32,
}
impl Climate {
    fn at(seed: u64, x: u32, y: u32) -> Self {
        let row = y / CLIMATE_GRID;
        let column = x / CLIMATE_GRID;
        let dx = smooth_weight(x % CLIMATE_GRID, CLIMATE_GRID);
        let dy = smooth_weight(y % CLIMATE_GRID, CLIMATE_GRID);
        let lattice = |gx: u32, gy: u32| {
            mix(seed ^ 0x06ac_0471_15a9_be29 ^ ((u64::from(gx) << 32) | u64::from(gy))) as u32
        };
        let a = lattice(column, row);
        let b = lattice(column + 1, row);
        let c = lattice(column, row + 1);
        let d = lattice(column + 1, row + 1);
        let field = |shift: u32| {
            let byte = |value: u32| (value >> shift) & 255;
            blend(blend(byte(a), byte(b), dx), blend(byte(c), byte(d), dx), dy)
        };
        Self {
            relief: field(0),
            warmth: field(8),
            humidity: field(16),
            mana: field(24),
        }
    }
}

#[derive(Clone, Copy, Eq, PartialEq)]
enum Channel {
    Water,
    InnerBank,
    OuterBank,
}

struct River {
    horizontal: bool,
    cross_side: u32,
    anchor: u32,
    half: u32,
    slow_amplitude: u32,
    fast_amplitude: u32,
}
impl River {
    fn new(seed: u64, width: u32, height: u32) -> Option<Self> {
        let horizontal = width > height || (width == height && seed & 1 == 0);
        let cross_side = if horizontal { height } else { width };
        if cross_side < 16 {
            return None;
        }
        let anchor = cross_side * (31 + (mix(seed ^ 0x1913_6faf_2a34_4c60) % 39) as u32) / 100;
        Some(Self {
            horizontal,
            cross_side,
            anchor,
            half: (cross_side / 160).clamp(1, 4),
            slow_amplitude: (cross_side / 5).min(42),
            fast_amplitude: (cross_side / 7).min(20),
        })
    }

    fn blend_bend(seed: u64, along: u32, spacing: u32, amplitude: u32) -> i32 {
        let weight = smooth_weight(along % spacing, spacing);
        let sample =
            |knot: u32| (mix(seed ^ u64::from(knot)) % u64::from(2 * amplitude + 1)) as u32;
        let k = along / spacing;
        blend(sample(k), sample(k + 1), weight) as i32 - amplitude as i32
    }

    fn classify(&self, seed: u64, x: u32, y: u32) -> Option<Channel> {
        let (along, cross) = if self.horizontal { (x, y) } else { (y, x) };
        if self.anchor.abs_diff(cross) > self.slow_amplitude + self.fast_amplitude + self.half + 3 {
            return None;
        }
        let slow = Self::blend_bend(
            seed ^ 0xb7d8_4e0e_53af_464b,
            along,
            128,
            self.slow_amplitude,
        );
        let fast = Self::blend_bend(seed ^ 0x4b16_19e0_8efe_c269, along, 64, self.fast_amplitude);
        // Bends have bounded amplitude and spacing, so adjacent columns or
        // rows overlap: the initial river is a single four-connected channel.
        let center = (self.anchor as i32 + slow + fast).clamp(
            self.half as i32 + 1,
            (self.cross_side - self.half - 2) as i32,
        ) as u32;
        let distance = center.abs_diff(cross);
        if distance <= self.half {
            Some(Channel::Water)
        } else if distance == self.half + 1 {
            Some(Channel::InnerBank)
        } else if distance <= self.half + 3 {
            Some(Channel::OuterBank)
        } else {
            None
        }
    }
}

// Original v1-v6 function: keep constants, classification and elevation intact.
fn legacy_tile(seed: u64, x: u32, y: u32) -> Tile {
    let jitter = mix(seed ^ ((x as u64) << 32 | y as u64));
    let ax = (u64::from(x) + (jitter & 3)) / 10;
    let ay = (u64::from(y) + ((jitter >> 2) & 3)) / 10;
    let sample = mix(seed ^ ((ax << 32) | ay));
    let terrain = match sample % 24 {
        0..=8 => Terrain::Grassland,
        9..=13 => Terrain::Forest,
        14..=16 => Terrain::Mountain,
        17..=18 => Terrain::River,
        19..=20 => Terrain::Desert,
        21..=22 => Terrain::Snow,
        _ => Terrain::Mana,
    };
    let elevation = match terrain {
        Terrain::Grassland => 0,
        Terrain::Forest | Terrain::Desert | Terrain::Mana => 1,
        Terrain::River => -1,
        Terrain::Snow => 3,
        Terrain::Mountain => 5 + ((sample >> 8) & 3) as i16,
    };
    Tile {
        terrain,
        elevation,
        deposit: None,
    }
}
