use super::*;
use std::collections::{BTreeSet, HashSet, VecDeque};

const MAX_HISTORY_ENTRIES: usize = 64;
const MAX_HISTORY_TILES: usize = 2 * MAX_EDIT_TILES;

type Point = (u32, u32);

/// Inclusive rectangle, including both drag endpoints. Endpoints may be
/// supplied in either order; coordinates must still lie on the map.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rect {
    pub x0: u32,
    pub y0: u32,
    pub x1: u32,
    pub y1: u32,
}

impl Rect {
    fn normalized(self) -> Self {
        Self {
            x0: self.x0.min(self.x1),
            y0: self.y0.min(self.y1),
            x1: self.x0.max(self.x1),
            y1: self.y0.max(self.y1),
        }
    }

    fn contains(self, (x, y): Point) -> bool {
        (self.x0..=self.x1).contains(&x) && (self.y0..=self.y1).contains(&y)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EditArea {
    /// Integer circle clipped to world edges. Radius 0 paints one tile.
    Brush {
        x: u32,
        y: u32,
        radius: u32,
    },
    Rectangle(Rect),
    /// Visit only 4-connected cells of the seed cell's original terrain.
    Flood {
        x: u32,
        y: u32,
        bounds: Option<Rect>,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EditOperation {
    SetTerrain(Terrain),
    SetElevation(i16),
    AddElevation(i16),
    /// Mean of self and valid cardinal neighbors, rounded toward zero.
    Smooth,
    SetDeposit(Option<Deposit>),
    /// Apply to a deterministic seed/coordinate subset; other cells are untouched.
    DepositDensity {
        deposit: Option<Deposit>,
        percent: u8,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MapEdit {
    pub area: EditArea,
    pub operation: EditOperation,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EditOutcome {
    pub changed_tiles: usize,
    /// Unique changed chunk indices in sorted (cx, cy) order.
    pub dirty_chunks: Vec<(u32, u32)>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EditError {
    Dimensions,
    OutsideMap,
    BrushRadius,
    TooManyTiles,
    TooManyOverrides,
    Elevation,
    DepositAmount,
    DepositDensity,
    NoUndo,
    NoRedo,
    ProtectedHome,
    ProtectedFootprint,
}

impl std::fmt::Display for EditError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Self::Dimensions => "map dimensions outside limits",
            Self::OutsideMap => "edit outside map or selection",
            Self::BrushRadius => "brush radius outside limits",
            Self::TooManyTiles => "edit exceeds tile budget",
            Self::TooManyOverrides => "map exceeds override budget",
            Self::Elevation => "elevation outside limits",
            Self::DepositAmount => "deposit amount outside limits",
            Self::DepositDensity => "deposit density outside 0–100%",
            Self::NoUndo => "no map edit to undo",
            Self::NoRedo => "no map edit to redo",
            Self::ProtectedHome => "edit would place a tribe home on impassable terrain",
            Self::ProtectedFootprint => "edit would invalidate a building footprint",
        })
    }
}
impl std::error::Error for EditError {}

#[derive(Clone, Copy)]
struct Diff {
    point: Point,
    before: Tile,
    after: Tile,
}

#[derive(Default)]
pub(super) struct History {
    undo: VecDeque<Vec<Diff>>,
    redo: Vec<Vec<Diff>>,
    undo_tiles: usize,
}

impl History {
    fn push(&mut self, diff: Vec<Diff>) {
        self.redo.clear();
        self.undo_tiles += diff.len();
        self.undo.push_back(diff);
        while self.undo.len() > MAX_HISTORY_ENTRIES || self.undo_tiles > MAX_HISTORY_TILES {
            self.undo_tiles -= self.undo.pop_front().expect("nonempty history").len();
        }
    }
}

fn neighbors((x, y): Point) -> impl Iterator<Item = Point> {
    [
        x.checked_sub(1).map(|x| (x, y)),
        x.checked_add(1).map(|x| (x, y)),
        y.checked_sub(1).map(|y| (x, y)),
        y.checked_add(1).map(|y| (x, y)),
    ]
    .into_iter()
    .flatten()
}

impl Map {
    fn checked_rect(&self, rect: Rect) -> Result<Rect, EditError> {
        let rect = rect.normalized();
        if !self.contains(rect.x1, rect.y1) {
            return Err(EditError::OutsideMap);
        }
        Ok(rect)
    }

    fn targets(&self, area: EditArea) -> Result<Vec<Point>, EditError> {
        match area {
            EditArea::Brush { x, y, radius } => {
                if !self.contains(x, y) {
                    return Err(EditError::OutsideMap);
                }
                if radius > MAX_BRUSH_RADIUS {
                    return Err(EditError::BrushRadius);
                }
                let mut targets = Vec::new();
                for py in y.saturating_sub(radius)..=(y + radius).min(self.height - 1) {
                    for px in x.saturating_sub(radius)..=(x + radius).min(self.width - 1) {
                        if px.abs_diff(x).pow(2) + py.abs_diff(y).pow(2) <= radius.pow(2) {
                            targets.push((px, py));
                        }
                    }
                }
                Ok(targets)
            }
            EditArea::Rectangle(rect) => {
                let rect = self.checked_rect(rect)?;
                let count = u64::from(rect.x1 - rect.x0 + 1) * u64::from(rect.y1 - rect.y0 + 1);
                if count > MAX_EDIT_TILES as u64 {
                    return Err(EditError::TooManyTiles);
                }
                Ok((rect.y0..=rect.y1)
                    .flat_map(|y| (rect.x0..=rect.x1).map(move |x| (x, y)))
                    .collect())
            }
            EditArea::Flood { x, y, bounds } => {
                let bounds = match bounds {
                    Some(rect) => self.checked_rect(rect)?,
                    None => Rect {
                        x0: 0,
                        y0: 0,
                        x1: self.width - 1,
                        y1: self.height - 1,
                    },
                };
                if !bounds.contains((x, y)) {
                    return Err(EditError::OutsideMap);
                }
                let terrain = self.tile(x, y).expect("bounds checked").terrain;
                let mut seen = HashSet::from([(x, y)]);
                let mut pending = VecDeque::from([(x, y)]);
                let mut connected = Vec::new();
                while let Some(point) = pending.pop_front() {
                    if connected.len() == MAX_EDIT_TILES {
                        return Err(EditError::TooManyTiles);
                    }
                    connected.push(point);
                    for (nx, ny) in neighbors(point) {
                        if bounds.contains((nx, ny))
                            && seen.insert((nx, ny))
                            && self
                                .tile(nx, ny)
                                .is_some_and(|tile| tile.terrain == terrain)
                        {
                            pending.push_back((nx, ny));
                        }
                    }
                }
                Ok(connected)
            }
        }
    }

    fn apply_to(
        &self,
        point: Point,
        mut tile: Tile,
        operation: EditOperation,
    ) -> Result<Tile, EditError> {
        match operation {
            EditOperation::SetTerrain(terrain) => tile.terrain = terrain,
            EditOperation::SetElevation(height) => tile.elevation = height,
            EditOperation::AddElevation(delta) => {
                tile.elevation = tile
                    .elevation
                    .checked_add(delta)
                    .ok_or(EditError::Elevation)?;
            }
            EditOperation::Smooth => {
                let (sum, count) = neighbors(point)
                    .filter_map(|(x, y)| self.tile(x, y))
                    .fold((i32::from(tile.elevation), 1), |(sum, count), other| {
                        (sum + i32::from(other.elevation), count + 1)
                    });
                tile.elevation = (sum / count) as i16;
            }
            EditOperation::SetDeposit(deposit) => tile.deposit = deposit,
            EditOperation::DepositDensity { deposit, percent } => {
                let hash = mix((self.seed ^ 0x4856_2efb_a287_12e7)
                    .wrapping_add(u64::from(point.0) << 32 | u64::from(point.1)));
                if hash % 100 < u64::from(percent) {
                    tile.deposit = deposit;
                }
            }
        }
        tile.validate()?;
        Ok(tile)
    }

    #[cfg(test)]
    pub(crate) fn edit(&mut self, edit: MapEdit) -> Result<EditOutcome, EditError> {
        self.edit_checked(edit, |_, _, _| Ok(()))
    }

    pub(crate) fn edit_checked(
        &mut self,
        edit: MapEdit,
        allowed: impl Fn(Point, Tile, Tile) -> Result<(), EditError>,
    ) -> Result<EditOutcome, EditError> {
        if let EditOperation::DepositDensity { deposit, percent } = edit.operation {
            if percent > 100 {
                return Err(EditError::DepositDensity);
            }
            if let Some(deposit) = deposit {
                validate_deposit(deposit)?;
            }
        }
        let mut changes = Vec::new();
        let mut prospective_overrides = self.edits.len() as isize;
        for point @ (x, y) in self.targets(edit.area)? {
            let before = self.tile(x, y).expect("targets are prevalidated");
            let after = self.apply_to(point, before, edit.operation)?;
            if before != after {
                allowed(point, before, after)?;
                prospective_overrides += isize::from(self.base(x, y) != after)
                    - isize::from(self.edits.contains_key(&point));
                changes.push(Diff {
                    point,
                    before,
                    after,
                });
            }
        }
        if prospective_overrides > MAX_OVERRIDES as isize {
            return Err(EditError::TooManyOverrides);
        }
        let outcome = self.apply(&changes, true);
        if !changes.is_empty() {
            self.history.push(changes);
        }
        Ok(outcome)
    }

    fn apply(&mut self, changes: &[Diff], forward: bool) -> EditOutcome {
        let mut dirty = BTreeSet::new();
        for diff in changes {
            let (x, y) = diff.point;
            self.put(x, y, if forward { diff.after } else { diff.before });
            dirty.insert((x / CHUNK_SIDE, y / CHUNK_SIDE));
        }
        EditOutcome {
            changed_tiles: changes.len(),
            dirty_chunks: dirty.into_iter().collect(),
        }
    }

    pub(crate) fn undo_checked(
        &mut self,
        allowed: impl Fn(Point, Tile, Tile) -> Result<(), EditError>,
    ) -> Result<EditOutcome, EditError> {
        let latest = self.history.undo.back().ok_or(EditError::NoUndo)?;
        for diff in latest {
            allowed(diff.point, diff.after, diff.before)?;
        }
        let changes = self.history.undo.pop_back().expect("history peeked");
        self.history.undo_tiles -= changes.len();
        let result = self.apply(&changes, false);
        self.history.redo.push(changes);
        Ok(result)
    }

    pub(crate) fn redo_checked(
        &mut self,
        allowed: impl Fn(Point, Tile, Tile) -> Result<(), EditError>,
    ) -> Result<EditOutcome, EditError> {
        let latest = self.history.redo.last().ok_or(EditError::NoRedo)?;
        for diff in latest {
            allowed(diff.point, diff.before, diff.after)?;
        }
        let changes = self.history.redo.pop().expect("history peeked");
        let result = self.apply(&changes, true);
        self.history.undo_tiles += changes.len();
        self.history.undo.push_back(changes);
        Ok(result)
    }
}
