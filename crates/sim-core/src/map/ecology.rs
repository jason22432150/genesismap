//! Reusable, finite natural sources. All untouched habitat sites are lazily
//! determined by the seed and coordinate. Only partly harvested sources and
//! time-limited recoveries occupy per-world memory or appear in a save.
use super::{mix, Resource, Terrain};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

const SITE_SIDE: u32 = 8;
type Point = (u32, u32);
// At most one renewable and one finite stone site per 8×8 square.
pub const MAX_ECOLOGY_SITES: usize = 2 * (super::MAX_MAP_SIDE / SITE_SIDE).pow(2) as usize;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EcologyKind {
    Tree,
    Fruit,
    Wildlife,
    Stone,
}

impl EcologyKind {
    pub fn resource(self) -> Resource {
        match self {
            Self::Tree => Resource::Wood,
            Self::Fruit | Self::Wildlife => Resource::Food,
            Self::Stone => Resource::Stone,
        }
    }

    /// Yield units in one harvest cycle, not a count of animals or individual trees.
    pub fn capacity(self) -> u16 {
        match self {
            Self::Tree => 24,
            Self::Fruit => 18,
            Self::Wildlife => 10,
            Self::Stone => 28,
        }
    }

    pub fn growing_ticks(self) -> u64 {
        match self {
            Self::Tree => 180,
            Self::Fruit => 64,
            Self::Wildlife => 120,
            Self::Stone => 0,
        }
    }

    pub fn recovery_ticks(self) -> u64 {
        match self {
            Self::Tree => 360,
            Self::Fruit => 120,
            Self::Wildlife => 240,
            Self::Stone => 0,
        }
    }

    fn cycle_ticks(self) -> u64 {
        self.growing_ticks() + self.recovery_ticks()
    }

    pub(super) fn suitable(self, terrain: Terrain) -> bool {
        match self {
            Self::Tree => matches!(terrain, Terrain::Forest | Terrain::Grassland),
            Self::Fruit => matches!(
                terrain,
                Terrain::Forest | Terrain::Grassland | Terrain::Mana
            ),
            Self::Wildlife => matches!(
                terrain,
                Terrain::Forest | Terrain::Grassland | Terrain::Mana | Terrain::Mountain
            ),
            Self::Stone => terrain != Terrain::River,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EcologyStage {
    Growing,
    Available,
    Recovering,
    Spent,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct EcologyView {
    pub kind: EcologyKind,
    pub stage: EcologyStage,
    pub available: u16,
    pub capacity: u16,
    /// Zero when available: maturity lasts until this batch is exhausted.
    pub ticks_until_change: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct EcologyChange {
    pub x: u32,
    pub y: u32,
    pub remaining: u16,
    pub exhausted_at: Option<u64>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct EcologySnapshot {
    pub enabled_since: Option<u64>,
    pub changes: Vec<EcologyChange>,
}

impl EcologySnapshot {
    pub(crate) fn is_disabled(&self) -> bool {
        self.enabled_since.is_none() && self.changes.is_empty()
    }
}

#[derive(Default)]
pub(super) struct Ecology {
    now: u64,
    enabled_since: Option<u64>,
    changed: BTreeMap<Point, EcologyChange>,
    // Only actual exhausted sites enter the deadline queue. Initial growth is
    // a pure coordinate/time function and never scans the map each tick.
    due: BTreeSet<(u64, Point)>,
    occupied: BTreeSet<Point>,
}

fn site(seed: u64, x: u32, y: u32) -> Option<(EcologyKind, u64, bool)> {
    let key = (u64::from(x / SITE_SIDE) << 32) | u64::from(y / SITE_SIDE);
    let pattern = mix(seed ^ 0x3c19_ae87_4595_b6cb ^ key);
    let (rx, ry) = (pattern as u32 & 7, pattern as u32 >> 3 & 7);
    if (x % SITE_SIDE, y % SITE_SIDE) == (rx ^ 4, ry ^ 4) {
        return Some((EcologyKind::Stone, 0, !(pattern >> 28).is_multiple_of(5)));
    }
    if (x % SITE_SIDE, y % SITE_SIDE) != (rx, ry) {
        return None;
    }
    let kind = match (pattern >> 6) % 100 {
        0..=42 => EcologyKind::Tree,
        43..=76 => EcologyKind::Fruit,
        _ => EcologyKind::Wildlife,
    };
    // Most sites start mature; others establish within one growth interval.
    let first_growth = if (pattern >> 33) & 3 == 0 {
        1 + (pattern >> 35) % kind.growing_ticks()
    } else {
        0
    };
    Some((kind, first_growth, true))
}

impl Ecology {
    pub(super) fn enable(&mut self) -> bool {
        if self.enabled_since.is_some() {
            return false;
        }
        self.enabled_since = Some(self.now);
        true
    }

    pub(super) fn enabled(&self) -> bool {
        self.enabled_since.is_some()
    }

    pub(super) fn occupy(&mut self, x: u32, y: u32) {
        self.occupied.insert((x, y));
    }

    pub(super) fn advance(&mut self, now: u64) {
        debug_assert!(now >= self.now);
        self.now = now;
        while self.due.first().is_some_and(|(tick, _)| *tick <= now) {
            let (_, p) = self.due.pop_first().expect("queue prefix checked");
            self.changed.remove(&p);
        }
    }

    pub(super) fn read(&self, seed: u64, x: u32, y: u32, terrain: Terrain) -> Option<EcologyView> {
        let since = self.enabled_since?;
        let (kind, first_growth, common_land) = site(seed, x, y)?;
        if !kind.suitable(terrain)
            || !(common_land || terrain == Terrain::Mountain)
            || self.occupied.contains(&(x, y))
        {
            return None;
        }
        let capacity = kind.capacity();
        let (stage, available, ticks_until_change) = match self.changed.get(&(x, y)) {
            Some(EcologyChange {
                exhausted_at: Some(exhausted),
                ..
            }) => {
                let elapsed = self.now - exhausted;
                let remaining = kind.cycle_ticks() - elapsed;
                if elapsed < kind.recovery_ticks() {
                    (
                        EcologyStage::Recovering,
                        0,
                        remaining - kind.growing_ticks(),
                    )
                } else {
                    (EcologyStage::Growing, 0, remaining)
                }
            }
            Some(EcologyChange { remaining: 0, .. }) => (EcologyStage::Spent, 0, 0),
            Some(change) => (EcologyStage::Available, change.remaining, 0),
            None if self.now - since < first_growth => {
                (EcologyStage::Growing, 0, first_growth - (self.now - since))
            }
            None => (EcologyStage::Available, capacity, 0),
        };
        Some(EcologyView {
            kind,
            stage,
            available,
            capacity,
            ticks_until_change,
        })
    }

    pub(super) fn take(&mut self, x: u32, y: u32, view: EcologyView, requested: u16) -> u16 {
        let taken = requested.min(view.available);
        if taken == 0 {
            return 0;
        }
        let remaining = view.available - taken;
        let exhausted_at = (remaining == 0 && view.kind != EcologyKind::Stone).then_some(self.now);
        if exhausted_at.is_some() {
            if let Some(when) = self.now.checked_add(view.kind.cycle_ticks()) {
                self.due.insert((when, (x, y)));
            }
        }
        self.changed.insert(
            (x, y),
            EcologyChange {
                x,
                y,
                exhausted_at,
                remaining,
            },
        );
        taken
    }

    pub(super) fn snapshot(&self) -> EcologySnapshot {
        EcologySnapshot {
            enabled_since: self.enabled_since,
            changes: self.changed.values().copied().collect(),
        }
    }

    pub(super) fn restore(
        snapshot: EcologySnapshot,
        seed: u64,
        width: u32,
        height: u32,
        now: u64,
    ) -> Result<Self, &'static str> {
        if snapshot.changes.len() > MAX_ECOLOGY_SITES {
            return Err("ecology exceeds natural site limit");
        }
        let Some(since) = snapshot.enabled_since else {
            if !snapshot.changes.is_empty() {
                return Err("disabled ecology contains harvested sources");
            }
            return Ok(Self {
                now,
                ..Self::default()
            });
        };
        if since > now {
            return Err("ecology activation is later than the world tick");
        }
        let mut ecology = Self {
            now,
            enabled_since: Some(since),
            ..Self::default()
        };
        let mut previous = None;
        for change in snapshot.changes {
            let p = (change.x, change.y);
            let Some((kind, first_growth, _)) = site(seed, change.x, change.y) else {
                return Err("ecology change is not a seeded candidate");
            };
            if change.x >= width || change.y >= height || previous.is_some_and(|p0| p0 >= p) {
                return Err("ecology changes are outside map or not in canonical order");
            }
            match change.exhausted_at {
                Some(tick)
                    if change.remaining == 0
                        && (since..=now).contains(&tick)
                        && tick - since >= first_growth
                        && now - tick < kind.cycle_ticks() =>
                {
                    if let Some(when) = tick.checked_add(kind.cycle_ticks()) {
                        ecology.due.insert((when, p));
                    }
                }
                None if kind == EcologyKind::Stone && change.remaining == 0 => {}
                None if (1..kind.capacity()).contains(&change.remaining)
                    && now - since >= first_growth => {}
                _ => return Err("ecology change has invalid yield or timer"),
            }
            ecology.changed.insert(p, change);
            previous = Some(p);
        }
        Ok(ecology)
    }
}
