//! Seeded terrain, sparse overrides and atomic authoring edits. Only queried
//! chunks are materialized; history is local to the editing session.
mod ecology;
mod editing;
mod generation;
mod natural;

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

use ecology::Ecology;
pub use ecology::{
    EcologyChange, EcologyKind, EcologyProfile, EcologySnapshot, EcologyStage, EcologyView,
    RandomSite, MAX_ECOLOGY_SITES,
};
pub use editing::{EditArea, EditError, EditOperation, EditOutcome, MapEdit, Rect};
use generation::Generator;
pub use generation::TerrainGeneration;
pub const CHUNK_SIDE: u32 = 32;
pub const DEFAULT_SIDE: u32 = 512;
pub const MAX_MAP_SIDE: u32 = 4_096;
pub const MIN_ELEVATION: i16 = -32;
pub const MAX_ELEVATION: i16 = 64;
pub const MAX_BRUSH_RADIUS: u32 = 16;
pub const MAX_DEPOSIT_AMOUNT: u16 = 1_000;
pub const MAX_EDIT_TILES: usize = 65_536;
pub const MAX_OVERRIDES: usize = 262_144;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Terrain {
    Grassland,
    Forest,
    Mountain,
    River,
    Desert,
    Snow,
    Mana,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Resource {
    Food,
    Wood,
    Stone,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Deposit {
    pub resource: Resource,
    pub amount: u16,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Tile {
    pub terrain: Terrain,
    pub elevation: i16,
    pub deposit: Option<Deposit>,
}

impl Tile {
    fn validate(self) -> Result<(), EditError> {
        if !(MIN_ELEVATION..=MAX_ELEVATION).contains(&self.elevation) {
            return Err(EditError::Elevation);
        }
        if let Some(deposit) = self.deposit {
            validate_deposit(deposit)?;
        }
        Ok(())
    }
}

fn validate_deposit(deposit: Deposit) -> Result<(), EditError> {
    if !(1..=MAX_DEPOSIT_AMOUNT).contains(&deposit.amount) {
        return Err(EditError::DepositAmount);
    }
    Ok(())
}

/// v1 saves omit both rich fields. A v2 override must provide an elevation;
/// absence of a deposit means that there is no deposit at that location.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TileEdit {
    pub x: u32,
    pub y: u32,
    pub terrain: Terrain,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub elevation: Option<i16>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub deposit: Option<Deposit>,
}

pub(crate) struct Map {
    pub(crate) width: u32,
    pub(crate) height: u32,
    seed: u64,
    generator: Generator,
    edits: BTreeMap<(u32, u32), Tile>,
    history: editing::History,
    ecology: Ecology,
    pub(crate) wildlife: Option<crate::Wildlife>,
}

pub(crate) fn mix(mut value: u64) -> u64 {
    value = (value ^ (value >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    value = (value ^ (value >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    value ^ (value >> 31)
}

impl Map {
    #[cfg(test)]
    pub(crate) fn new(seed: u64, width: u32, height: u32) -> Self {
        Self::with_generation(seed, width, height, TerrainGeneration::default())
    }

    pub(crate) fn with_generation(
        seed: u64,
        width: u32,
        height: u32,
        version: TerrainGeneration,
    ) -> Self {
        Self {
            width,
            height,
            seed,
            generator: Generator::new(seed, width, height, version),
            edits: BTreeMap::new(),
            history: Default::default(),
            ecology: Ecology::default(),
            wildlife: None,
        }
    }

    pub(crate) fn terrain_generation(&self) -> TerrainGeneration {
        self.generator.version
    }

    pub(crate) fn valid_dimensions(width: u32, height: u32) -> bool {
        (1..=MAX_MAP_SIDE).contains(&width) && (1..=MAX_MAP_SIDE).contains(&height)
    }

    pub(crate) fn contains(&self, x: u32, y: u32) -> bool {
        x < self.width && y < self.height
    }

    fn base(&self, x: u32, y: u32) -> Tile {
        self.generator.tile(x, y)
    }

    fn put(&mut self, x: u32, y: u32, tile: Tile) {
        if self.base(x, y) == tile {
            self.edits.remove(&(x, y));
        } else {
            self.edits.insert((x, y), tile);
        }
    }

    pub(crate) fn tile(&self, x: u32, y: u32) -> Option<Tile> {
        self.contains(x, y).then(|| {
            self.edits
                .get(&(x, y))
                .copied()
                .unwrap_or_else(|| self.base(x, y))
        })
    }

    pub(crate) fn enable_ecology(&mut self) -> bool {
        self.ecology.enable()
    }

    pub(crate) fn enable_richer_ecology(&mut self) -> bool {
        self.ecology.enable_richer()
    }
    pub(crate) fn richer_ecology_enabled(&self) -> bool {
        self.ecology.richer_enabled()
    }

    pub(crate) fn ecology_enabled(&self) -> bool {
        self.ecology.enabled()
    }

    pub(crate) fn advance_ecology(&mut self, tick: u64) {
        let edits = &self.edits;
        let generator = &self.generator;
        self.ecology
            .advance(tick, self.seed, self.width, self.height, |x, y| {
                edits
                    .get(&(x, y))
                    .copied()
                    .unwrap_or_else(|| generator.tile(x, y))
            });
    }

    pub(crate) fn enable_wildlife(&mut self) {
        if self.ecology_enabled() && self.wildlife.is_none() {
            self.wildlife = Some(Default::default());
        }
    }
    pub(crate) fn advance_wildlife(&mut self, tick: u64) {
        if let Some(mut animals) = self.wildlife.take() {
            animals.advance(self, self.seed, tick);
            self.wildlife = Some(animals);
        }
    }
    pub(crate) fn remove_invalid_wildlife(&mut self) {
        if let Some(mut animals) = self.wildlife.take() {
            animals.remove_invalid(self);
            self.wildlife = Some(animals);
        }
    }
    pub(crate) fn animal_tile_open(&self, x: u32, y: u32) -> bool {
        self.tile(x, y).is_some_and(|t| t.deposit.is_none()) && !self.ecology.is_occupied(x, y)
    }
    pub(crate) fn wildlife_source(&self, region: (u32, u32)) -> Option<(u32, u32)> {
        let p = self.ecology.wildlife_source(self.seed, region);
        self.ecology_at(p.0, p.1)
            .is_some_and(|v| v.kind == EcologyKind::Wildlife && v.available > 0)
            .then_some(p)
    }
    pub(crate) fn claim_wildlife(&mut self, p: (u32, u32)) -> u16 {
        let Some(v) = self
            .ecology_at(p.0, p.1)
            .filter(|v| v.kind == EcologyKind::Wildlife)
        else {
            return 0;
        };
        self.ecology.take(self.seed, p.0, p.1, v, v.available)
    }
    pub(crate) fn migrate_random_ecology(&mut self) {
        self.ecology.migrate_random(self.seed);
    }

    pub(crate) fn occupy_ecology_at(&mut self, x: u32, y: u32) {
        self.ecology.occupy(x, y);
    }

    pub(crate) fn vacate_ecology_footprint(&mut self, placement: crate::PlacedBuilding) {
        for (x, y) in placement.cells() {
            self.ecology.vacate(x, y);
        }
    }

    pub(crate) fn occupy_ecology_footprint(&mut self, placement: crate::PlacedBuilding) {
        for y in placement.y..placement.y + placement.height {
            for x in placement.x..placement.x + placement.width {
                self.occupy_ecology_at(x, y);
            }
        }
    }

    pub(crate) fn ecology_at(&self, x: u32, y: u32) -> Option<EcologyView> {
        if !self.ecology_enabled() {
            return None;
        }
        self.ecology_on_tile(x, y, self.tile(x, y)?)
    }

    fn ecology_on_tile(&self, x: u32, y: u32, tile: Tile) -> Option<EcologyView> {
        if tile.deposit.is_some() {
            return None;
        }
        self.ecology.read(self.seed, x, y, tile.terrain)
    }

    pub(crate) fn ecology_chunk(&self, cx: u32, cy: u32) -> Vec<Option<EcologyView>> {
        let (Some(left), Some(top)) = (cx.checked_mul(CHUNK_SIDE), cy.checked_mul(CHUNK_SIDE))
        else {
            return Vec::new();
        };
        if !self.contains(left, top) {
            return Vec::new();
        }
        let mut out = Vec::with_capacity((CHUNK_SIDE * CHUNK_SIDE) as usize);
        for y in top..self.height.min(top + CHUNK_SIDE) {
            for x in left..self.width.min(left + CHUNK_SIDE) {
                out.push(self.ecology_at(x, y));
            }
        }
        out
    }

    pub(crate) fn ecology_snapshot(&self) -> EcologySnapshot {
        self.ecology.snapshot()
    }

    pub(crate) fn restore_ecology(
        &mut self,
        snapshot: EcologySnapshot,
        tick: u64,
    ) -> Result<(), &'static str> {
        self.ecology = Ecology::restore(snapshot, self.seed, self.width, self.height, tick)?;
        Ok(())
    }

    pub(crate) fn passable(&self, x: u32, y: u32) -> bool {
        self.tile(x, y)
            .is_some_and(|tile| tile.terrain != Terrain::River)
    }

    pub(crate) fn food_at(&self, x: u32, y: u32) -> u16 {
        self.resource_at(x, y, Resource::Food)
    }

    pub(crate) fn resource_at(&self, x: u32, y: u32, resource: Resource) -> u16 {
        let Some(tile) = self.tile(x, y) else {
            return 0;
        };
        if let Some(deposit) = tile.deposit {
            return if deposit.resource == resource {
                deposit.amount
            } else {
                0
            };
        }
        self.ecology_on_tile(x, y, tile)
            .filter(|source| {
                source.kind.resource() == resource
                    && (self.wildlife.is_none() || source.kind != EcologyKind::Wildlife)
            })
            .map_or(0, |source| source.available)
    }

    /// A simulation gather is not an editor action. Old edit diffs contain
    /// complete tile states, so allowing them after depletion could duplicate
    /// harvested resources. Separate playback from authoring by discarding
    /// the old edit session only on a successful gather.
    pub(crate) fn take_food(&mut self, x: u32, y: u32, requested: u16) -> u16 {
        self.take_resource(x, y, Resource::Food, requested)
    }

    pub(crate) fn take_resource(
        &mut self,
        x: u32,
        y: u32,
        resource: Resource,
        requested: u16,
    ) -> u16 {
        let Some(mut tile) = self.tile(x, y) else {
            return 0;
        };
        let Some(mut stock) = tile.deposit else {
            return self
                .ecology_on_tile(x, y, tile)
                .filter(|source| {
                    source.kind.resource() == resource
                        && (self.wildlife.is_none() || source.kind != EcologyKind::Wildlife)
                })
                .map_or(0, |source| {
                    self.ecology.take(self.seed, x, y, source, requested)
                });
        };
        if stock.resource != resource {
            return 0;
        }
        let taken = requested.min(stock.amount);
        if taken == 0 {
            return 0;
        }
        stock.amount -= taken;
        tile.deposit = (stock.amount != 0).then_some(stock);
        self.put(x, y, tile);
        self.history = Default::default();
        taken
    }

    pub(crate) fn chunk(&self, cx: u32, cy: u32) -> Vec<Tile> {
        let (Some(left), Some(top)) = (cx.checked_mul(CHUNK_SIDE), cy.checked_mul(CHUNK_SIDE))
        else {
            return Vec::new();
        };
        if !self.contains(left, top) {
            return Vec::new();
        }
        let mut out = Vec::with_capacity((CHUNK_SIDE * CHUNK_SIDE) as usize);
        for y in top..self.height.min(top + CHUNK_SIDE) {
            for x in left..self.width.min(left + CHUNK_SIDE) {
                out.push(self.tile(x, y).expect("range checked on both axes"));
            }
        }
        out
    }

    pub(crate) fn edits(&self) -> Vec<TileEdit> {
        self.edits
            .iter()
            .map(|(&(x, y), tile)| TileEdit {
                x,
                y,
                terrain: tile.terrain,
                elevation: Some(tile.elevation),
                deposit: tile.deposit,
            })
            .collect()
    }

    pub(crate) fn restore_override(&mut self, edit: TileEdit, version: u32) -> Result<(), String> {
        if !self.contains(edit.x, edit.y) {
            return Err("terrain override is outside map".into());
        }
        let base = self.base(edit.x, edit.y);
        let elevation = match (version, edit.elevation, edit.deposit) {
            (1, None, None) => base.elevation,
            (2, Some(elevation), _) => elevation,
            _ => return Err("terrain override does not match schema version".into()),
        };
        let tile = Tile {
            terrain: edit.terrain,
            elevation,
            deposit: edit.deposit,
        };
        tile.validate().map_err(|err| err.to_string())?;
        if tile == base {
            return Err("redundant terrain override".into());
        }
        self.put(edit.x, edit.y, tile);
        Ok(())
    }
}

#[cfg(test)]
mod ecology_fixtures {
    use super::*;

    fn full_map() -> Map {
        let mut map = Map::new(17, 65, 70);
        map.edit_checked(
            MapEdit {
                area: EditArea::Rectangle(Rect {
                    x0: 0,
                    y0: 0,
                    x1: 64,
                    y1: 69,
                }),
                operation: EditOperation::SetTerrain(Terrain::Grassland),
            },
            |_, _, _| Ok(()),
        )
        .unwrap();
        assert!(map.enable_ecology());
        map.ecology.use_legacy_for_fixture();
        map
    }

    fn find(map: &Map, kind: EcologyKind) -> (u32, u32, EcologyView) {
        (0..map.height)
            .flat_map(|y| (0..map.width).map(move |x| (x, y)))
            .find_map(|(x, y)| {
                map.ecology_at(x, y)
                    .filter(|view| view.kind == kind && view.stage == EcologyStage::Available)
                    .map(|view| (x, y, view))
            })
            .expect("natural fixture contains each supplied habitat")
    }

    #[test]
    fn richer_extra_fruit_depletes_relocates_and_respects_manual_deposit_and_structure() {
        let mut rich = Map::new(17, 8, 8);
        let mut legacy = Map::new(17, 8, 8);
        for map in [&mut rich, &mut legacy] {
            map.edit_checked(
                MapEdit {
                    area: EditArea::Rectangle(Rect {
                        x0: 0,
                        y0: 0,
                        x1: 7,
                        y1: 7,
                    }),
                    operation: EditOperation::SetTerrain(Terrain::Grassland),
                },
                |_, _, _| Ok(()),
            )
            .unwrap();
        }
        assert!(rich.enable_richer_ecology());
        assert!(legacy.enable_ecology());
        let point = (0..8)
            .flat_map(|y| (0..8).map(move |x| (x, y)))
            .find(|&(x, y)| {
                legacy.ecology_at(x, y).is_none()
                    && rich
                        .ecology_at(x, y)
                        .is_some_and(|v| v.kind == EcologyKind::Fruit)
            })
            .unwrap();
        assert_eq!(rich.take_resource(point.0, point.1, Resource::Food, 4), 4);
        let partial = rich.ecology_snapshot();
        assert_eq!(partial.extra_fruit.as_ref().unwrap()[0].remaining, 14);
        assert!(partial.random.as_ref().unwrap().is_empty());
        let mut replay = Map::new(17, 8, 8);
        replay
            .edit_checked(
                MapEdit {
                    area: EditArea::Rectangle(Rect {
                        x0: 0,
                        y0: 0,
                        x1: 7,
                        y1: 7,
                    }),
                    operation: EditOperation::SetTerrain(Terrain::Grassland),
                },
                |_, _, _| Ok(()),
            )
            .unwrap();
        replay.restore_ecology(partial, 0).unwrap();
        assert_eq!(
            replay.ecology_at(point.0, point.1),
            rich.ecology_at(point.0, point.1)
        );
        for map in [&mut rich, &mut replay] {
            map.edit_checked(
                MapEdit {
                    area: EditArea::Brush {
                        x: point.0,
                        y: point.1,
                        radius: 0,
                    },
                    operation: EditOperation::SetDeposit(Some(Deposit {
                        resource: Resource::Food,
                        amount: 3,
                    })),
                },
                |_, _, _| Ok(()),
            )
            .unwrap();
            assert!(map.ecology_at(point.0, point.1).is_none());
            assert_eq!(map.take_resource(point.0, point.1, Resource::Food, 3), 3);
            // Explicit authored zero deposit remains finite; removing the
            // override reveals the same partially harvested natural source.
            map.edit_checked(
                MapEdit {
                    area: EditArea::Brush {
                        x: point.0,
                        y: point.1,
                        radius: 0,
                    },
                    operation: EditOperation::SetDeposit(None),
                },
                |_, _, _| Ok(()),
            )
            .unwrap();
            assert_eq!(map.ecology_at(point.0, point.1).unwrap().available, 14);
            assert_eq!(map.take_resource(point.0, point.1, Resource::Food, 14), 14);
            assert!(map.ecology_at(point.0, point.1).is_none());
            for y in 0..8 {
                for x in 0..8 {
                    map.occupy_ecology_at(x, y);
                }
            }
        }
        for tick in 1..500 {
            rich.advance_ecology(tick);
            replay.advance_ecology(tick);
            assert_eq!(rich.ecology_snapshot(), replay.ecology_snapshot());
        }
        assert_eq!(
            rich.ecology_snapshot().extra_fruit.unwrap()[0].remaining,
            0,
            "occupied world cannot spawn fruit"
        );
        // Restore sparse depletion without structures into a new synthetic map,
        // then successful lottery must relocate away from both original slots.
        let mut open = Map::new(17, 8, 8);
        open.edit_checked(
            MapEdit {
                area: EditArea::Rectangle(Rect {
                    x0: 0,
                    y0: 0,
                    x1: 7,
                    y1: 7,
                }),
                operation: EditOperation::SetTerrain(Terrain::Grassland),
            },
            |_, _, _| Ok(()),
        )
        .unwrap();
        open.restore_ecology(rich.ecology_snapshot(), 499).unwrap();
        let mut found = None;
        for tick in 500..=4000 {
            open.advance_ecology(tick);
            let r = open.ecology_snapshot().extra_fruit.unwrap()[0];
            if r.remaining > 0 {
                found = Some(r);
                break;
            }
        }
        let r = found.expect("extra fruit relocates by bounded lottery");
        assert_ne!((r.x, r.y), point);
        assert!(
            legacy.ecology_at(r.x, r.y).is_none(),
            "no original slot collision"
        );
        assert_eq!(r.remaining, EcologyKind::Fruit.capacity());
    }

    #[test]
    fn exhausted_natural_source_disappears_and_reappears_elsewhere_without_timer() {
        let mut map = full_map();
        map.migrate_random_ecology();
        let (x, y, view) = find(&map, EcologyKind::Fruit);
        let region = (x / 8, y / 8);
        assert_eq!(
            map.take_resource(x, y, Resource::Food, u16::MAX),
            view.capacity
        );
        assert!(
            map.ecology_at(x, y).is_none(),
            "depleted nature must disappear immediately, never show cooldown"
        );
        let mut found = None;
        for tick in 1..=4000 {
            map.advance_ecology(tick);
            for yy in region.1 * 8..((region.1 + 1) * 8).min(map.height) {
                for xx in region.0 * 8..((region.0 + 1) * 8).min(map.width) {
                    if map
                        .ecology_at(xx, yy)
                        .is_some_and(|v| v.kind == EcologyKind::Fruit && v.available > 0)
                    {
                        found = Some((xx, yy));
                    }
                }
            }
            if found.is_some() {
                break;
            }
        }
        assert_ne!(
            found.expect("seeded lottery eventually replenishes this open habitat"),
            (x, y)
        );
    }

    #[test]
    fn repeatedly_harvested_wildlife_has_only_one_regional_slot() {
        let mut map = full_map();
        map.migrate_random_ecology();
        let (x, y, _) = find(&map, EcologyKind::Wildlife);
        let region = (x / 8, y / 8);
        let mut last = (x, y);
        let mut now = 0;
        for _ in 0..3 {
            assert_eq!(
                map.take_resource(last.0, last.1, Resource::Food, u16::MAX),
                EcologyKind::Wildlife.capacity()
            );
            assert!(map.ecology_at(last.0, last.1).is_none());
            let mut next = None;
            for tick in now + 1..=now + 4000 {
                map.advance_ecology(tick);
                let entries: Vec<_> = (region.1 * 8..((region.1 + 1) * 8).min(map.height))
                    .flat_map(|y| {
                        (region.0 * 8..((region.0 + 1) * 8).min(map.width)).map(move |x| (x, y))
                    })
                    .filter_map(|p| map.ecology_at(p.0, p.1).map(|v| (p, v)))
                    .collect();
                assert!(entries.len() <= 2);
                if let Some((p, _)) = entries
                    .iter()
                    .find(|(_, v)| v.kind == EcologyKind::Wildlife && v.available > 0)
                {
                    next = Some(*p);
                    now = tick;
                    break;
                }
            }
            let p = next.expect("wildlife returns");
            assert_ne!(p, last);
            last = p;
        }
        assert_eq!(map.ecology_snapshot().random.unwrap().len(), 1);
    }

    #[test]
    fn random_vacancy_and_relocation_replay_exactly() {
        let mut left = full_map();
        left.migrate_random_ecology();
        let (x, y, v) = find(&left, EcologyKind::Fruit);
        left.take_resource(x, y, Resource::Food, v.capacity);
        let mut right = full_map();
        right.restore_ecology(left.ecology_snapshot(), 0).unwrap();
        assert!(right.ecology_at(x, y).is_none());
        for tick in 1..=1000 {
            left.advance_ecology(tick);
            right.advance_ecology(tick);
            assert_eq!(left.ecology_snapshot(), right.ecology_snapshot());
        }
        let snapshot = left.ecology_snapshot();
        let site = snapshot.random.as_ref().unwrap()[0];
        assert!(site.remaining > 0 && (site.x, site.y) != (x, y));
        assert_eq!((site.x / 8, site.y / 8), (x / 8, y / 8));
        right.restore_ecology(snapshot.clone(), 1000).unwrap();
        assert_eq!(
            left.ecology_at(site.x, site.y),
            right.ecology_at(site.x, site.y)
        );
        let mut malformed = snapshot.clone();
        malformed.random.as_mut().unwrap().push(site);
        assert!(right.restore_ecology(malformed, 1000).is_err());
        let mut malformed = snapshot;
        malformed.random.as_mut().unwrap()[0].remaining = site.kind.capacity() + 1;
        assert!(right.restore_ecology(malformed, 1000).is_err());
    }

    #[test]
    fn legacy_exhaustion_migrates_without_refilling_and_partial_yield_is_preserved() {
        let mut map = full_map();
        let (x, y, v) = find(&map, EcologyKind::Fruit);
        let (tx, ty, t) = find(&map, EcologyKind::Tree);
        map.take_resource(tx, ty, Resource::Wood, 2);
        map.take_resource(x, y, Resource::Food, v.capacity);
        let old = map.ecology_snapshot();
        assert!(old.random.is_none());
        map.restore_ecology(old, 0).unwrap();
        map.migrate_random_ecology();
        assert!(map.ecology_at(x, y).is_none());
        assert_eq!(map.resource_at(tx, ty, Resource::Wood), t.capacity - 2);
        assert_eq!(map.ecology_snapshot().random.unwrap()[0].remaining, 0);
    }

    #[test]
    fn depleted_stone_relocates_only_in_mountain_habitat() {
        let mut map = full_map();
        map.migrate_random_ecology();
        let (x, y, v) = find(&map, EcologyKind::Stone);
        map.take_resource(x, y, Resource::Stone, v.capacity);
        for tick in 1..=4000 {
            map.advance_ecology(tick);
        }
        assert_eq!(map.ecology_snapshot().random.unwrap()[0].remaining, 0);
        map.edit(MapEdit {
            area: EditArea::Rectangle(Rect {
                x0: x / 8 * 8,
                y0: y / 8 * 8,
                x1: (x / 8 * 8 + 7).min(map.width - 1),
                y1: (y / 8 * 8 + 7).min(map.height - 1),
            }),
            operation: EditOperation::SetTerrain(Terrain::Mountain),
        })
        .unwrap();
        let mut new = None;
        for tick in 4001..=30000 {
            map.advance_ecology(tick);
            let site = map.ecology_snapshot().random.unwrap()[0];
            if site.remaining > 0 {
                new = Some(site);
                break;
            }
        }
        let site = new.expect("rare mountain minerals can appear");
        assert_ne!((site.x, site.y), (x, y));
        assert_eq!(map.tile(site.x, site.y).unwrap().terrain, Terrain::Mountain);
    }

    #[test]
    fn random_spawn_cannot_replace_occupied_or_authored_cells() {
        let mut map = full_map();
        map.migrate_random_ecology();
        let (x, y, v) = find(&map, EcologyKind::Fruit);
        map.take_resource(x, y, Resource::Food, v.capacity);
        let (left, top) = (x / 8 * 8, y / 8 * 8);
        let mut authored = None;
        for yy in top..(top + 8).min(map.height) {
            for xx in left..(left + 8).min(map.width) {
                if (xx, yy) == (x, y) {
                    continue;
                }
                if authored.is_none() && map.ecology_at(xx, yy).is_none() {
                    map.edit_checked(
                        MapEdit {
                            area: EditArea::Brush {
                                x: xx,
                                y: yy,
                                radius: 0,
                            },
                            operation: EditOperation::SetDeposit(Some(Deposit {
                                resource: Resource::Wood,
                                amount: 3,
                            })),
                        },
                        |_, _, _| Ok(()),
                    )
                    .unwrap();
                    authored = Some((xx, yy));
                } else {
                    map.occupy_ecology_at(xx, yy);
                }
            }
        }
        for tick in 1..=2000 {
            map.advance_ecology(tick);
        }
        assert_eq!(map.ecology_snapshot().random.unwrap()[0].remaining, 0);
        let (ax, ay) = authored.unwrap();
        assert_eq!(map.resource_at(ax, ay, Resource::Wood), 3);
        assert!(map.ecology_at(ax, ay).is_none());
    }

    #[test]
    fn renewable_yield_depletes_before_recovery_growing_and_mature() {
        for kind in [EcologyKind::Tree, EcologyKind::Fruit, EcologyKind::Wildlife] {
            let mut map = full_map();
            let (x, y, start) = find(&map, kind);
            let stock = kind.resource();
            let unrelated = if stock == Resource::Wood {
                Resource::Food
            } else {
                Resource::Wood
            };
            let now = 0;
            assert_eq!(map.take_resource(x, y, unrelated, 1), 0);
            assert_eq!(map.take_resource(x, y, stock, 1), 1);
            assert_eq!(map.resource_at(x, y, stock), start.capacity - 1);
            assert_eq!(map.take_resource(x, y, stock, u16::MAX), start.capacity - 1);
            assert_eq!(map.take_resource(x, y, stock, 1), 0);
            let depleted = map.ecology_at(x, y).unwrap();
            assert_eq!(depleted.stage, EcologyStage::Recovering);
            assert_eq!(depleted.ticks_until_change, kind.recovery_ticks());
            let snapshot = map.ecology_snapshot();
            assert_eq!(snapshot.changes.len(), 1);
            map.restore_ecology(snapshot, now).unwrap();
            map.advance_ecology(now + kind.recovery_ticks() - 1);
            assert_eq!(map.resource_at(x, y, stock), 0);
            assert_eq!(map.ecology_at(x, y).unwrap().ticks_until_change, 1);
            map.advance_ecology(now + kind.recovery_ticks());
            assert_eq!(map.ecology_at(x, y).unwrap().stage, EcologyStage::Growing);
            assert_eq!(
                map.ecology_at(x, y).unwrap().ticks_until_change,
                kind.growing_ticks()
            );
            map.advance_ecology(now + kind.recovery_ticks() + kind.growing_ticks());
            assert_eq!(map.ecology_at(x, y), Some(start));
            assert!(map.ecology_snapshot().changes.is_empty());
        }
    }

    #[test]
    fn stone_exhaustion_survives_time_and_authored_deposit_never_regrows() {
        let mut map = full_map();
        let (x, y, stone) = find(&map, EcologyKind::Stone);
        assert_eq!(
            map.take_resource(x, y, Resource::Stone, u16::MAX),
            stone.capacity
        );
        let saved = map.ecology_snapshot();
        map.restore_ecology(saved, 0).unwrap();
        map.advance_ecology(100_000);
        let empty = map.ecology_at(x, y).unwrap();
        assert_eq!(
            (empty.stage, empty.available, empty.ticks_until_change),
            (EcologyStage::Spent, 0, 0)
        );
        assert_eq!(map.take_resource(x, y, Resource::Stone, 1), 0);

        let (x, y, tree) = find(&map, EcologyKind::Tree);
        let old_stock = MapEdit {
            area: EditArea::Brush { x, y, radius: 0 },
            operation: EditOperation::SetDeposit(Some(Deposit {
                resource: Resource::Wood,
                amount: 7,
            })),
        };
        assert_eq!(map.take_resource(x, y, Resource::Wood, 2), 2);
        map.edit_checked(old_stock, |_, _, _| Ok(())).unwrap();
        assert!(map.ecology_at(x, y).is_none());
        assert_eq!(map.take_resource(x, y, Resource::Wood, 100), 7);
        assert!(map.tile(x, y).unwrap().deposit.is_none());
        assert_eq!(map.ecology_at(x, y).unwrap().available, tree.capacity - 2);
        map.advance_ecology(1_000_000);
        assert_eq!(map.resource_at(x, y, Resource::Wood), tree.capacity - 2);
    }

    #[test]
    fn earthworks_and_undo_cannot_reset_partly_harvested_habitats() {
        let mut map = full_map();
        let (x, y, start) = find(&map, EcologyKind::Tree);
        assert_eq!(map.take_resource(x, y, Resource::Wood, 2), 2);
        map.edit_checked(
            MapEdit {
                area: EditArea::Brush { x, y, radius: 0 },
                operation: EditOperation::SetTerrain(Terrain::River),
            },
            |_, _, _| Ok(()),
        )
        .unwrap();
        assert!(map.ecology_at(x, y).is_none());
        map.undo_checked(|_, _, _| Ok(())).unwrap();
        assert_eq!(map.ecology_at(x, y).unwrap().available, start.capacity - 2);
        map.occupy_ecology_at(x, y);
        assert_eq!(map.resource_at(x, y, Resource::Wood), 0);
    }

    #[test]
    fn occupied_footprint_hides_a_recovering_habitat_without_resurrecting_it() {
        use crate::{footprint, Building, Economy, EconomyRejection, Species, Tribe};
        let mut map = full_map();
        // Make level construction ground without altering its ecological kind.
        map.edit_checked(
            MapEdit {
                area: EditArea::Rectangle(Rect {
                    x0: 0,
                    y0: 0,
                    x1: 64,
                    y1: 69,
                }),
                operation: EditOperation::SetElevation(0),
            },
            |_, _, _| Ok(()),
        )
        .unwrap();
        let (x, y) = (1..map.height - 1)
            .flat_map(|y| (1..map.width - 1).map(move |x| (x, y)))
            .find(|&(x, y)| {
                map.ecology_at(x, y)
                    .is_some_and(|view| view.kind == EcologyKind::Tree && view.available > 0)
                    && [(x + 1, y), (x, y + 1), (x + 1, y + 1)]
                        .into_iter()
                        .all(|(x, y)| {
                            map.ecology_at(x, y).is_none_or(|view| {
                                view.available == 0 || view.kind == EcologyKind::Wildlife
                            })
                        })
            })
            .unwrap();
        let tribe = Tribe {
            id: 1,
            species: Species::Human,
            x: x - 1,
            y,
            economy: Economy::default(),
        };
        let camp = [tribe.clone()];
        assert_eq!(
            footprint::check_ground(&map, &camp, &tribe, Building::Settlement, x, y),
            Err(EconomyRejection::FootprintDeposit)
        );
        assert_eq!(
            map.take_resource(x, y, Resource::Wood, u16::MAX),
            EcologyKind::Tree.capacity()
        );
        let placement =
            footprint::check_ground(&map, &camp, &tribe, Building::Settlement, x, y).unwrap();
        map.occupy_ecology_footprint(placement);
        map.advance_ecology(50_000);
        assert!(map.ecology_at(x, y).is_none());
        assert_eq!(map.resource_at(x, y, Resource::Wood), 0);
        assert!(map.ecology_snapshot().changes.is_empty());
    }

    #[test]
    fn restore_rejects_duplicate_full_future_and_early_records() {
        let mut map = full_map();
        let (x, y, start) = find(&map, EcologyKind::Stone);
        assert_eq!(map.take_resource(x, y, Resource::Stone, 1), 1);
        let good = map.ecology_snapshot();
        let mut corrupt = good.clone();
        corrupt.changes.push(corrupt.changes[0]);
        assert!(map.restore_ecology(corrupt, 0).is_err());
        let mut corrupt = good.clone();
        corrupt.changes[0].remaining = start.capacity;
        assert!(map.restore_ecology(corrupt, 0).is_err());
        let mut corrupt = good.clone();
        corrupt.enabled_since = Some(5);
        assert!(map.restore_ecology(corrupt, 0).is_err());
        let mut corrupt = good;
        corrupt.changes[0].remaining = 0;
        corrupt.changes[0].exhausted_at = Some(0);
        assert!(map.restore_ecology(corrupt, 0).is_err());
    }
}
