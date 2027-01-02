//! Seeded initial natural resources and sparse regional random regeneration.
//! Only changed or relocated slots are persisted; the old fixed cooldown
//! reader exists for legacy save migration.
use super::{mix, Resource, Terrain, Tile};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

const SITE_SIDE: u32 = 8;
type Point = (u32, u32);
type Slot = (u32, u32, bool);
const MAX_SPAWN_ATTEMPTS: usize = 64;
// Legacy two regional slots unchanged; richer worlds add one independent fruit.
const MAX_REGIONS: usize = (super::MAX_MAP_SIDE / SITE_SIDE).pow(2) as usize;
const LEGACY_MAX_ECOLOGY_SITES: usize = 2 * MAX_REGIONS;
pub const MAX_ECOLOGY_SITES: usize = 3 * MAX_REGIONS;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EcologyProfile {
    RicherV1,
}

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

/// One relocated (or vacant) regional slot. A vacant slot remembers only the
/// last coordinate, never a cooldown deadline. The slot index is derived.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct RandomSite {
    pub x: u32,
    pub y: u32,
    pub kind: EcologyKind,
    pub remaining: u16,
}
impl RandomSite {
    fn slot(self) -> Slot {
        slot(self.x, self.y, self.kind)
    }
    fn point(self) -> Point {
        (self.x, self.y)
    }
}
fn slot(x: u32, y: u32, kind: EcologyKind) -> Slot {
    (x / SITE_SIDE, y / SITE_SIDE, kind == EcologyKind::Stone)
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct EcologySnapshot {
    pub enabled_since: Option<u64>,
    pub changes: Vec<EcologyChange>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub random: Option<Vec<RandomSite>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub profile: Option<EcologyProfile>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub extra_fruit: Option<Vec<RandomSite>>,
}

impl EcologySnapshot {
    pub(crate) fn has_richer_fields(&self) -> bool {
        self.profile.is_some() || self.extra_fruit.is_some()
    }
    pub(crate) fn is_disabled(&self) -> bool {
        self.enabled_since.is_none()
            && self.changes.is_empty()
            && self.random.is_none()
            && self.profile.is_none()
            && self.extra_fruit.is_none()
    }
}

#[derive(Default)]
pub(super) struct Ecology {
    now: u64,
    enabled_since: Option<u64>,
    changed: BTreeMap<Point, EcologyChange>,
    // Legacy cooldown reader only. Initial growth is a pure coordinate/time
    // function; current vacancies use the separate bounded lottery.
    due: BTreeSet<(u64, Point)>,
    occupied: BTreeSet<Point>,
    random: bool,
    relocated: BTreeMap<Slot, RandomSite>,
    vacant: BTreeSet<Slot>,
    richer: bool,
    extra_fruit: BTreeMap<Point, RandomSite>,
    extra_vacant: BTreeSet<Point>,
}

fn region_pattern(seed: u64, rx: u32, ry: u32) -> u64 {
    mix(seed ^ 0x3c19_ae87_4595_b6cb ^ ((u64::from(rx) << 32) | u64::from(ry)))
}
fn original_point(seed: u64, key: Slot) -> Point {
    let pattern = region_pattern(seed, key.0, key.1);
    let offset = if key.2 { 4 } else { 0 };
    (
        key.0 * SITE_SIDE + ((pattern as u32 & 7) ^ offset),
        key.1 * SITE_SIDE + (((pattern as u32 >> 3) & 7) ^ offset),
    )
}
// A third coordinate is guaranteed distinct from both original coordinates.
// Its mapping does not change either original renewable or stone generator.
fn extra_point(seed: u64, region: Point) -> Point {
    let (x, y) = original_point(seed, (region.0, region.1, false));
    (
        region.0 * SITE_SIDE + ((x % SITE_SIDE) ^ 2),
        region.1 * SITE_SIDE + ((y % SITE_SIDE) ^ 2),
    )
}
fn region_of(x: u32, y: u32) -> Point {
    (x / SITE_SIDE, y / SITE_SIDE)
}
fn site(seed: u64, x: u32, y: u32) -> Option<(EcologyKind, u64, bool)> {
    let pattern = region_pattern(seed, x / SITE_SIDE, y / SITE_SIDE);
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
        self.random = true;
        true
    }

    pub(super) fn enable_richer(&mut self) -> bool {
        if self.now != 0 || !self.enable() {
            return false;
        }
        self.richer = true;
        true
    }
    pub(super) fn richer_enabled(&self) -> bool {
        self.richer
    }
    fn extra_location(&self, seed: u64, region: Point) -> Point {
        self.extra_fruit
            .get(&region)
            .map_or_else(|| extra_point(seed, region), |r| r.point())
    }
    fn original_location(&self, seed: u64, key: Slot) -> Point {
        self.relocated
            .get(&key)
            .map_or_else(|| original_point(seed, key), |r| r.point())
    }
    pub(super) fn enabled(&self) -> bool {
        self.enabled_since.is_some()
    }

    pub(super) fn is_occupied(&self, x: u32, y: u32) -> bool {
        self.occupied.contains(&(x, y))
    }
    pub(super) fn wildlife_source(&self, seed: u64, region: (u32, u32)) -> Point {
        self.relocated
            .get(&(region.0, region.1, false))
            .map_or_else(
                || original_point(seed, (region.0, region.1, false)),
                |r| r.point(),
            )
    }
    pub(super) fn vacate(&mut self, x: u32, y: u32) {
        self.occupied.remove(&(x, y));
    }

    pub(super) fn occupy(&mut self, x: u32, y: u32) {
        self.occupied.insert((x, y));
    }

    #[cfg(test)]
    pub(super) fn use_legacy_for_fixture(&mut self) {
        self.random = false;
    }

    /// Convert already-validated legacy exhausted records, not untouched or
    /// partially harvested sources. Old finite authored deposits are separate.
    pub(super) fn migrate_random(&mut self, seed: u64) {
        if !self.enabled() || self.random {
            return;
        }
        self.random = true;
        let exhausted: Vec<_> = self
            .changed
            .values()
            .filter(|c| c.remaining == 0)
            .copied()
            .collect();
        for c in exhausted {
            let kind = site(seed, c.x, c.y).expect("validated seeded point").0;
            self.changed.remove(&(c.x, c.y));
            self.mark_vacant(RandomSite {
                x: c.x,
                y: c.y,
                kind,
                remaining: 0,
            });
        }
        self.due.clear();
    }
    fn mark_vacant(&mut self, source: RandomSite) {
        self.vacant.insert(source.slot());
        self.relocated.insert(source.slot(), source);
    }
    pub(super) fn advance(
        &mut self,
        now: u64,
        seed: u64,
        width: u32,
        height: u32,
        tile: impl Fn(u32, u32) -> Tile,
    ) {
        debug_assert!(now >= self.now);
        self.now = now;
        while self.due.first().is_some_and(|(tick, _)| *tick <= now) {
            let (_, p) = self.due.pop_first().expect("queue prefix checked");
            self.changed.remove(&p);
        }
        if !self.random || (self.vacant.is_empty() && self.extra_vacant.is_empty()) {
            return;
        }
        // Bounded work even on maximal maps. A seeded rotating start chooses
        // at most 64 vacancies without scanning the map or all empty slots.
        let start = mix(seed ^ now.wrapping_mul(0xd6e8_feb8_6659_fd93));
        let begin = (
            (start as u32) % width.div_ceil(SITE_SIDE),
            ((start >> 32) as u32) % height.div_ceil(SITE_SIDE),
            false,
        );
        let legacy_budget = if self.extra_vacant.is_empty() {
            MAX_SPAWN_ATTEMPTS
        } else {
            MAX_SPAWN_ATTEMPTS / 2
        };
        let candidates: Vec<_> = self
            .vacant
            .range(begin..)
            .chain(self.vacant.range(..begin))
            .take(legacy_budget)
            .copied()
            .collect();
        let extra_budget = MAX_SPAWN_ATTEMPTS - candidates.len();
        for key in candidates {
            let old = self.relocated[&key];
            let random =
                mix(start ^ (u64::from(key.0) << 32) ^ (u64::from(key.1) << 1) ^ u64::from(key.2));
            let x = key.0 * SITE_SIDE + (random as u32 & 7);
            let y = key.1 * SITE_SIDE + ((random as u32 >> 3) & 7);
            if x >= width || y >= height || (x, y) == old.point() || self.occupied.contains(&(x, y))
            {
                continue;
            }
            if self.richer && self.extra_location(seed, (key.0, key.1)) == (x, y) {
                continue;
            }
            let other_key = (key.0, key.1, !key.2);
            // Never reuse the other slot, including a hidden or vacant site.
            if let Some(other) = self.relocated.get(&other_key) {
                if other.point() == (x, y) {
                    continue;
                }
            } else if site(seed, x, y).is_some_and(|(k, _, _)| slot(x, y, k) == other_key) {
                continue;
            }
            let t = tile(x, y);
            if t.deposit.is_some()
                || !old.kind.suitable(t.terrain)
                || (key.2 && t.terrain != Terrain::Mountain)
            {
                continue;
            }
            if (random >> 32) % 512 >= spawn_weight(seed, now, x, y, old.kind, t) {
                continue;
            }
            self.relocated.insert(
                key,
                RandomSite {
                    x,
                    y,
                    remaining: old.kind.capacity(),
                    ..old
                },
            );
            self.vacant.remove(&key);
        }
        // Shared per-tick bound: when both categories have vacancies,
        // reserve half for each. Legacy-only worlds follow exactly the old
        // rotating sequence and full 64-attempt budget.
        if self.richer && extra_budget > 0 && !self.extra_vacant.is_empty() {
            let begin = (begin.0, begin.1);
            let extra: Vec<_> = self
                .extra_vacant
                .range(begin..)
                .chain(self.extra_vacant.range(..begin))
                .take(extra_budget)
                .copied()
                .collect();
            for region in extra {
                let old = self.extra_fruit[&region];
                let n = mix(start
                    ^ 0x98d1_afc3_4c65_385b
                    ^ (u64::from(region.0) << 32)
                    ^ u64::from(region.1));
                let x = region.0 * SITE_SIDE + (n as u32 & 7);
                let y = region.1 * SITE_SIDE + ((n >> 3) as u32 & 7);
                let p = (x, y);
                if x >= width
                    || y >= height
                    || p == old.point()
                    || self.occupied.contains(&p)
                    || [false, true]
                        .into_iter()
                        .any(|stone| self.original_location(seed, (region.0, region.1, stone)) == p)
                {
                    continue;
                }
                let t = tile(x, y);
                if t.deposit.is_some()
                    || !EcologyKind::Fruit.suitable(t.terrain)
                    || (n >> 32) % 512 >= spawn_weight(seed, now, x, y, EcologyKind::Fruit, t)
                {
                    continue;
                }
                self.extra_fruit.insert(
                    region,
                    RandomSite {
                        x,
                        y,
                        kind: EcologyKind::Fruit,
                        remaining: EcologyKind::Fruit.capacity(),
                    },
                );
                self.extra_vacant.remove(&region);
            }
        }
    }

    pub(super) fn read(&self, seed: u64, x: u32, y: u32, terrain: Terrain) -> Option<EcologyView> {
        let since = self.enabled_since?;
        if self.occupied.contains(&(x, y)) {
            return None;
        }
        if self.random {
            for stone in [false, true] {
                if let Some(source) = self
                    .relocated
                    .get(&(x / SITE_SIDE, y / SITE_SIDE, stone))
                    .filter(|r| r.point() == (x, y))
                {
                    return (source.remaining > 0 && source.kind.suitable(terrain)).then_some(
                        EcologyView {
                            kind: source.kind,
                            stage: EcologyStage::Available,
                            available: source.remaining,
                            capacity: source.kind.capacity(),
                            ticks_until_change: 0,
                        },
                    );
                }
            }
        }
        if self.richer {
            let region = region_of(x, y);
            if self.extra_location(seed, region) == (x, y) {
                let remaining = self
                    .extra_fruit
                    .get(&region)
                    .map_or(EcologyKind::Fruit.capacity(), |r| r.remaining);
                return (remaining > 0 && EcologyKind::Fruit.suitable(terrain)).then_some(
                    EcologyView {
                        kind: EcologyKind::Fruit,
                        stage: EcologyStage::Available,
                        available: remaining,
                        capacity: EcologyKind::Fruit.capacity(),
                        ticks_until_change: 0,
                    },
                );
            }
        }
        let (kind, first_growth, common_land) = site(seed, x, y)?;
        if self.random && self.relocated.contains_key(&slot(x, y, kind)) {
            return None;
        }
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

    pub(super) fn take(
        &mut self,
        seed: u64,
        x: u32,
        y: u32,
        view: EcologyView,
        requested: u16,
    ) -> u16 {
        let taken = requested.min(view.available);
        if taken == 0 {
            return 0;
        }
        let remaining = view.available - taken;
        if self.richer
            && view.kind == EcologyKind::Fruit
            && self.extra_location(seed, region_of(x, y)) == (x, y)
        {
            let region = region_of(x, y);
            self.extra_fruit.insert(
                region,
                RandomSite {
                    x,
                    y,
                    kind: EcologyKind::Fruit,
                    remaining,
                },
            );
            if remaining == 0 {
                self.extra_vacant.insert(region);
            }
            return taken;
        }
        if self.random {
            let key = slot(x, y, view.kind);
            if remaining == 0 || self.relocated.contains_key(&key) {
                let source = RandomSite {
                    x,
                    y,
                    kind: view.kind,
                    remaining,
                };
                self.changed.remove(&(x, y));
                if remaining == 0 {
                    self.mark_vacant(source);
                } else {
                    self.relocated.insert(key, source);
                }
                return taken;
            }
        }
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
            random: self
                .random
                .then(|| self.relocated.values().copied().collect()),
            profile: self.richer.then_some(EcologyProfile::RicherV1),
            extra_fruit: self
                .richer
                .then(|| self.extra_fruit.values().copied().collect()),
        }
    }

    pub(super) fn restore(
        snapshot: EcologySnapshot,
        seed: u64,
        width: u32,
        height: u32,
        now: u64,
    ) -> Result<Self, &'static str> {
        if snapshot
            .changes
            .len()
            .saturating_add(snapshot.random.as_ref().map_or(0, Vec::len))
            > LEGACY_MAX_ECOLOGY_SITES
        {
            return Err("ecology exceeds natural site limit");
        }
        // A richer profile and its separate records are an inseparable v21
        // extension. The legacy activation/slot format remains unchanged.
        let richer = snapshot.profile == Some(EcologyProfile::RicherV1);
        if richer != snapshot.extra_fruit.is_some()
            || richer && (snapshot.random.is_none() || snapshot.enabled_since != Some(0))
            || snapshot
                .extra_fruit
                .as_ref()
                .is_some_and(|rows| rows.len() > MAX_REGIONS)
        {
            return Err("invalid richer ecology profile or slot count");
        }
        let Some(since) = snapshot.enabled_since else {
            if !snapshot.changes.is_empty()
                || snapshot.random.is_some()
                || snapshot.has_richer_fields()
            {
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
            random: snapshot.random.is_some(),
            richer,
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
            if ecology.random && change.remaining == 0 {
                return Err("random ecology cannot contain legacy exhaustion timers");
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
        if let Some(records) = snapshot.random {
            let initial_slots: BTreeSet<_> = ecology
                .changed
                .keys()
                .filter_map(|&(x, y)| site(seed, x, y).map(|(k, _, _)| slot(x, y, k)))
                .collect();
            let mut last = None;
            let mut points = BTreeSet::new();
            for r in records {
                let key = r.slot();
                if r.x >= width
                    || r.y >= height
                    || r.remaining > r.kind.capacity()
                    || last.is_some_and(|old| old >= key)
                    || !points.insert(r.point())
                {
                    return Err("invalid random ecology slot");
                }
                if initial_slots.contains(&key) {
                    return Err("random ecology overlaps initial harvested slot");
                }
                let original = original_point(seed, key);
                if original.0 >= width
                    || original.1 >= height
                    || !site(seed, original.0, original.1).is_some_and(|(k, first_growth, _)| {
                        k == r.kind && now - since >= first_growth
                    })
                {
                    return Err("random ecology kind differs from seeded slot");
                }
                if r.remaining == 0 {
                    ecology.vacant.insert(key);
                }
                ecology.relocated.insert(key, r);
                last = Some(key);
            }
            for (&key, r) in &ecology.relocated {
                let other = (key.0, key.1, !key.2);
                if !ecology.relocated.contains_key(&other)
                    && site(seed, r.x, r.y).is_some_and(|(k, _, _)| slot(r.x, r.y, k) == other)
                {
                    return Err("random ecology overlaps other seeded slot");
                }
            }
        }
        if let Some(records) = snapshot.extra_fruit {
            let mut last = None;
            for r in records {
                let region = region_of(r.x, r.y);
                let initial = extra_point(seed, region);
                if r.kind != EcologyKind::Fruit
                    || r.remaining > EcologyKind::Fruit.capacity()
                    || r.x >= width
                    || r.y >= height
                    || initial.0 >= width
                    || initial.1 >= height
                    || last.is_some_and(|old| old >= region)
                    || [false, true].into_iter().any(|stone| {
                        ecology.original_location(seed, (region.0, region.1, stone)) == r.point()
                    })
                {
                    return Err("invalid extra fruit slot");
                }
                if r.remaining == 0 {
                    ecology.extra_vacant.insert(region);
                }
                ecology.extra_fruit.insert(region, r);
                last = Some(region);
            }
            // Even an untouched extra candidate is reserved; no original
            // relocated record may claim it unless that extra slot moved.
            for (&key, source) in &ecology.relocated {
                if ecology.extra_location(seed, (key.0, key.1)) == source.point() {
                    return Err("random ecology overlaps extra fruit slot");
                }
            }
        }
        Ok(ecology)
    }
}

/// Same 32-bit DJB2/mixer and region/time bucket as the Godot atmosphere.
fn weather_bucket(seed: u64, tick: u64, x: u32, y: u32) -> u32 {
    let epoch = (tick / 240).saturating_sub(u64::from(tick % 240 < 12));
    let key = format!("{}:{}:{}:{}", seed, epoch, x / 32, y / 32);
    let mut v = key.bytes().fold(5381u32, |h, c| {
        h.wrapping_mul(33).wrapping_add(u32::from(c))
    });
    v = (v ^ (v >> 16)).wrapping_mul(0x45d9f3b);
    v = (v ^ (v >> 16)).wrapping_mul(0x45d9f3b);
    (v ^ (v >> 16)) % 100
}
fn spawn_weight(seed: u64, tick: u64, x: u32, y: u32, kind: EcologyKind, t: Tile) -> u64 {
    if kind == EcologyKind::Stone {
        return 1;
    }
    let bucket = weather_bucket(seed, tick, x, y);
    let snow_climate = t.terrain == Terrain::Snow || t.elevation >= 24;
    let snow = snow_climate && (44..80).contains(&bucket);
    let wet = if snow_climate {
        (80..91).contains(&bucket)
    } else if t.terrain == Terrain::Desert {
        (86..94).contains(&bucket)
    } else if matches!(t.terrain, Terrain::Forest | Terrain::River) {
        (48..85).contains(&bucket)
    } else {
        (61..90).contains(&bucket)
    };
    let base = match kind {
        EcologyKind::Tree => 8,
        EcologyKind::Fruit => 32,
        EcologyKind::Wildlife => 24,
        EcologyKind::Stone => unreachable!(),
    };
    // Four eight-day seasons; winter and snow suppress, rain favors vegetation.
    let season = (tick / 1200 / 8) % 4;
    let season_weight = match (kind, season) {
        (EcologyKind::Fruit, 0 | 1) => 3,
        (_, 3) => 1,
        _ => 2,
    };
    let climate_weight = if snow {
        1
    } else if wet && kind != EcologyKind::Wildlife {
        3
    } else {
        2
    };
    let habitat_weight = if t.terrain == Terrain::Forest && kind == EcologyKind::Tree {
        2
    } else {
        1
    };
    (base * season_weight * climate_weight * habitat_weight / 4).max(1)
}

#[cfg(test)]
mod climate_tests {
    use super::*;
    #[test]
    fn richer_max_map_lottery_reserves_both_slot_kinds_and_never_exceeds_64_probes() {
        let seed = 17;
        let mut original = Vec::new();
        let mut extra = Vec::new();
        for rx in 0..160 {
            let region = (rx, 0);
            let p = original_point(seed, (rx, 0, false));
            original.push(RandomSite {
                x: p.0,
                y: p.1,
                kind: site(seed, p.0, p.1).unwrap().0,
                remaining: 0,
            });
            let p = extra_point(seed, region);
            extra.push(RandomSite {
                x: p.0,
                y: p.1,
                kind: EcologyKind::Fruit,
                remaining: 0,
            });
        }
        let snap = EcologySnapshot {
            enabled_since: Some(0),
            changes: Vec::new(),
            random: Some(original),
            profile: Some(EcologyProfile::RicherV1),
            extra_fruit: Some(extra),
        };
        let mut e = Ecology::restore(
            snap.clone(),
            seed,
            super::super::MAX_MAP_SIDE,
            super::super::MAX_MAP_SIDE,
            1000,
        )
        .unwrap();
        let mut replay = Ecology::restore(
            snap,
            seed,
            super::super::MAX_MAP_SIDE,
            super::super::MAX_MAP_SIDE,
            1000,
        )
        .unwrap();
        let probes = std::cell::Cell::new(0);
        let grass = Tile {
            terrain: Terrain::Grassland,
            elevation: 1,
            deposit: None,
        };
        for tick in 1001..=1120 {
            probes.set(0);
            e.advance(
                tick,
                seed,
                super::super::MAX_MAP_SIDE,
                super::super::MAX_MAP_SIDE,
                |_, _| {
                    probes.set(probes.get() + 1);
                    grass
                },
            );
            replay.advance(
                tick,
                seed,
                super::super::MAX_MAP_SIDE,
                super::super::MAX_MAP_SIDE,
                |_, _| grass,
            );
            assert!(probes.get() <= 64);
            assert_eq!(e.snapshot(), replay.snapshot());
            for (region, r) in &e.extra_fruit {
                assert!([false, true].into_iter().all(|stone| e
                    .original_location(seed, (region.0, region.1, stone))
                    != r.point()));
            }
        }
        assert!(e.extra_fruit.values().any(|r| r.remaining > 0));
        assert!(e.relocated.values().any(|r| r.remaining > 0));
    }

    #[test]
    fn richer_slot_restore_rejects_duplicate_kind_amount_and_all_original_collisions() {
        let seed = 17;
        let p = extra_point(seed, (0, 0));
        let good = EcologySnapshot {
            enabled_since: Some(0),
            changes: Vec::new(),
            random: Some(Vec::new()),
            profile: Some(EcologyProfile::RicherV1),
            extra_fruit: Some(vec![RandomSite {
                x: p.0,
                y: p.1,
                kind: EcologyKind::Fruit,
                remaining: 3,
            }]),
        };
        assert!(Ecology::restore(good.clone(), seed, 64, 64, 1000).is_ok());
        let mut duplicate = good.clone();
        duplicate
            .extra_fruit
            .as_mut()
            .unwrap()
            .push(good.extra_fruit.as_ref().unwrap()[0]);
        assert!(Ecology::restore(duplicate, seed, 64, 64, 1000).is_err());
        let mut wrong = good.clone();
        wrong.extra_fruit.as_mut().unwrap()[0].kind = EcologyKind::Tree;
        assert!(Ecology::restore(wrong, seed, 64, 64, 1000).is_err());
        let mut wrong = good.clone();
        wrong.extra_fruit.as_mut().unwrap()[0].remaining = 19;
        assert!(Ecology::restore(wrong, seed, 64, 64, 1000).is_err());
        for stone in [false, true] {
            let mut conflict = good.clone();
            let p = original_point(seed, (0, 0, stone));
            let r = &mut conflict.extra_fruit.as_mut().unwrap()[0];
            r.x = p.0;
            r.y = p.1;
            assert!(
                Ecology::restore(conflict, seed, 64, 64, 1000).is_err(),
                "extra cannot overlap original seeded slot"
            );
        }
        // An original slot cannot relocate to an untouched extra coordinate,
        // even if either record is vacant, hidden or currently depleted.
        let original = original_point(seed, (0, 0, false));
        let kind = site(seed, original.0, original.1).unwrap().0;
        for remaining in [0, 1] {
            let mut conflict = good.clone();
            conflict.extra_fruit = Some(Vec::new());
            conflict.random = Some(vec![RandomSite {
                x: p.0,
                y: p.1,
                kind,
                remaining,
            }]);
            assert!(Ecology::restore(conflict, seed, 64, 64, 1000).is_err());
            let mut conflict = good.clone();
            conflict.random = Some(vec![RandomSite {
                x: p.0,
                y: p.1,
                kind,
                remaining,
            }]);
            assert!(Ecology::restore(conflict, seed, 64, 64, 1000).is_err());
        }
    }

    #[test]
    fn climate_and_season_weights_have_real_effects() {
        let grass = Tile {
            terrain: Terrain::Grassland,
            elevation: 0,
            deposit: None,
        };
        let forest = Tile {
            terrain: Terrain::Forest,
            ..grass
        };
        let clear_seed = (0..200).find(|s| weather_bucket(*s, 0, 0, 0) < 24).unwrap();
        let wet_seed = (0..200)
            .find(|s| (61..73).contains(&weather_bucket(*s, 0, 0, 0)))
            .unwrap();
        assert!(
            spawn_weight(clear_seed, 0, 0, 0, EcologyKind::Tree, forest)
                > spawn_weight(clear_seed, 0, 0, 0, EcologyKind::Tree, grass)
        );
        assert!(
            spawn_weight(wet_seed, 0, 0, 0, EcologyKind::Fruit, grass)
                > spawn_weight(clear_seed, 0, 0, 0, EcologyKind::Fruit, grass)
        );
        let winter = 3 * 8 * 1200;
        let clear_winter = (0..200)
            .find(|s| weather_bucket(*s, winter, 0, 0) < 24)
            .unwrap();
        assert!(
            spawn_weight(clear_winter, winter, 0, 0, EcologyKind::Fruit, grass)
                < spawn_weight(clear_seed, 0, 0, 0, EcologyKind::Fruit, grass)
        );
    }

    #[test]
    fn weather_matches_godot_4_4_1_measured_hash_and_transition() {
        // Actual Godot String.hash values: 3370157323, 215284015, 4040070558.
        assert_eq!(weather_bucket(17, 0, 0, 0), 68);
        assert_eq!(weather_bucket(42, 252, 96, 64), 15);
        assert_eq!(weather_bucket(u64::MAX, 28 * 240 + 12, 127 * 32, 0), 87);
        assert_eq!(weather_bucket(17, 240, 0, 0), 68);
    }
}
