//! Seeded natural-relief terrain. Only a small drainage lattice is cached;
//! any map cell (or chunk) is sampled independently from immutable fields.
//! All geography uses integer interpolation for identical snapshots on all
//! supported platforms, regardless of query order.
use super::{mix, Terrain, Tile};
use std::{cmp::Reverse, collections::BinaryHeap};

const MAX_INTERVALS: u32 = 128;
const MIN_STEP: u32 = 8;
const NO_PARENT: usize = usize::MAX;
const Q: i32 = 256;
const FIELD_MAX: i32 = 1023;

#[derive(Clone, Copy)]
struct Node {
    h: i16,
    moisture: i16,
    heat: i16,
    mana: i16,
}

#[derive(Clone, Copy)]
struct Point {
    x: i32,
    y: i32,
}
#[derive(Clone, Copy)]
struct Channel {
    start: Point,
    end: Point,
    start_h: i16,
    end_h: i16,
    width: u32,
    lake: bool,
}

impl Channel {
    // Project in Q8 fixed point, then measure the Euclidean distance to the
    // finite segment. Segments share exact lattice endpoints, even at edges.
    fn sample(self, point: Point) -> (u32, i16) {
        let (dx, dy) = (self.end.x - self.start.x, self.end.y - self.start.y);
        let (px, py) = (point.x - self.start.x, point.y - self.start.y);
        let length_sq = dx * dx + dy * dy;
        let t = if length_sq == 0 {
            0
        } else {
            ((px * dx + py * dy) * Q / length_sq).clamp(0, Q)
        };
        let x = px * Q - dx * t;
        let y = py * Q - dy * t;
        let distance = ((i64::from(x) * i64::from(x) + i64::from(y) * i64::from(y)) as u64)
            .isqrt()
            .div_ceil(Q as u64) as u32;
        let height = blend(i32::from(self.start_h), i32::from(self.end_h), t) as i16;
        (distance, height)
    }
}

pub(super) struct NaturalRelief {
    width: u32,
    height: u32,
    step: u32,
    cols: usize,
    rows: usize,
    nodes: Vec<Node>,
    channels: Vec<Channel>,
    // Compact per-lattice-cell influence lists, not a world tile cache.
    nearby: Vec<Vec<u16>>,
}

fn blend(a: i32, b: i32, t: i32) -> i32 {
    (a * (Q - t) + b * t + Q / 2).div_euclid(Q)
}

fn weight(offset: u32, span: u32) -> i32 {
    if span == 0 {
        return 0;
    }
    let t = (offset * Q as u32 / span).min(Q as u32) as i32;
    t * t * (3 * Q - 2 * t) / (Q * Q)
}

fn noise(seed: u64, x: u32, y: u32, span: u32) -> i32 {
    let point = |u: u32, v: u32| {
        (mix(seed ^ (u64::from(u) << 32) ^ u64::from(v)) & FIELD_MAX as u64) as i32
    };
    let (u, v) = (x / span, y / span);
    let (dx, dy) = (weight(x % span, span), weight(y % span, span));
    blend(
        blend(point(u, v), point(u + 1, v), dx),
        blend(point(u, v + 1), point(u + 1, v + 1), dx),
        dy,
    )
}

fn field(seed: u64, x: u32, y: u32, scale: u32) -> i32 {
    let warp = noise(seed ^ 0x31b7_5c90, x, y, scale) / 8;
    let ax = x + warp as u32;
    let ay = y + (noise(seed ^ 0xa113_8e41, x, y, scale) / 8) as u32;
    let regional = noise(seed ^ 0x15cb_62c1, ax, ay, scale);
    let folds = noise(seed ^ 0x7bc5_1639, ax, ay, (scale / 3).max(4));
    let ridge = FIELD_MAX - (2 * folds - FIELD_MAX).abs();
    let local = noise(seed ^ 0x4e85_1bd3, x, y, (scale / 8).max(4));
    // The regional field forms coherent highlands and lowlands; the folded
    // octave supplies connected narrow ridge lines within those highlands.
    let uplift = (regional - 250).max(0);
    regional * 4 + ridge * uplift / 140 + local
}

impl NaturalRelief {
    pub(super) fn new(seed: u64, width: u32, height: u32) -> Self {
        debug_assert!(width > 0 && height > 0);
        let step = (width.max(height) - 1)
            .div_ceil(MAX_INTERVALS)
            .max(MIN_STEP);
        let cols = ((width - 1).div_ceil(step) + 1) as usize;
        let rows = ((height - 1).div_ceil(step) + 1) as usize;
        let n = cols * rows;
        let scale = (width.max(height) / 3).clamp(32, 192);
        let cap = (width.min(height) / 3).clamp(6, 62) as i32;
        let position = |index: usize| {
            let x = ((index % cols) as u32 * step).min(width - 1);
            let y = ((index / cols) as u32 * step).min(height - 1);
            (x, y)
        };
        let raw: Vec<_> = (0..n)
            .map(|i| {
                let (x, y) = position(i);
                field(seed, x, y, scale)
            })
            .collect();
        let low = *raw.iter().min().unwrap();
        let high = *raw.iter().max().unwrap();
        let heights: Vec<_> = raw
            .iter()
            .map(|&h| ((h - low) * cap / (high - low).max(1)) as i16)
            .collect();
        let weather_span = (scale / 2).max(16);
        let nodes: Vec<_> = (0..n)
            .map(|i| {
                let (x, y) = position(i);
                let h = heights[i];
                // A prevailing west-east wind drops moisture rising over
                // mountain ranges, leaving drier ground east of a ridge.
                let west = i.saturating_sub(2).max(i / cols * cols);
                let upwind = heights[west];
                let rain_shadow = i32::from((upwind - h).max(0)) * 13;
                let rise = i32::from((h - upwind).max(0)) * 5;
                let wet = noise(seed ^ 0xc91a_c34d, x, y, weather_span);
                let finer = noise(seed ^ 0xc8ee_15a1, x, y, (weather_span / 3).max(8));
                let moisture = ((wet * 3 + finer) / 4 + rise - rain_shadow).clamp(0, FIELD_MAX);
                let latitude = i32::try_from(y * 200 / height.max(1)).unwrap_or(0);
                let heat = 850 - latitude - i32::from(h) * 9
                    + (noise(seed ^ 0x2ec0_d4d9, x, y, weather_span) - 512) / 4;
                let mana = noise(seed ^ 0x983e_65cf, x, y, (weather_span / 2).max(12));
                Node {
                    h,
                    moisture: moisture as i16,
                    heat: heat.clamp(0, FIELD_MAX) as i16,
                    mana: mana as i16,
                }
            })
            .collect();
        let mut result = Self {
            width,
            height,
            step,
            cols,
            rows,
            nodes,
            channels: Vec::new(),
            nearby: vec![Vec::new(); n],
        };
        // Narrow maps deliberately remain playable land, not a water wall.
        if width.min(height) >= 24 {
            result.drain(seed);
        }
        result
    }

    fn position(&self, index: usize) -> Point {
        Point {
            x: (((index % self.cols) as u32 * self.step).min(self.width - 1)) as i32,
            y: (((index / self.cols) as u32 * self.step).min(self.height - 1)) as i32,
        }
    }

    fn drain(&mut self, seed: u64) {
        let n = self.nodes.len();
        let mut queue = BinaryHeap::new();
        let mut parent = vec![NO_PARENT; n];
        let mut filled: Vec<_> = self.nodes.iter().map(|p| p.h).collect();
        let mut visited = vec![false; n];
        for y in 0..self.rows {
            for x in 0..self.cols {
                if x == 0 || x + 1 == self.cols || y == 0 || y + 1 == self.rows {
                    let i = y * self.cols + x;
                    queue.push(Reverse((filled[i], i)));
                    visited[i] = true;
                }
            }
        }
        // Priority flood gives every depression a finite downstream escape
        // and produces a strictly earlier parent for each visited node.
        let mut order = Vec::with_capacity(n);
        let mut basin: Vec<usize> = (0..n).collect();
        while let Some(Reverse((h, i))) = queue.pop() {
            order.push(i);
            let (x, y) = (i % self.cols, i / self.cols);
            for ny in y.saturating_sub(1)..=(y + 1).min(self.rows - 1) {
                for nx in x.saturating_sub(1)..=(x + 1).min(self.cols - 1) {
                    let j = ny * self.cols + nx;
                    if visited[j] {
                        continue;
                    }
                    visited[j] = true;
                    parent[j] = i;
                    basin[j] = basin[i];
                    filled[j] = filled[j].max(h);
                    queue.push(Reverse((filled[j], j)));
                }
            }
        }
        let mut flow = vec![1u32; n];
        for &i in order.iter().rev() {
            if parent[i] != NO_PARENT {
                flow[parent[i]] += flow[i];
            }
        }
        let outlet = (0..n)
            .filter(|&i| parent[i] == NO_PARENT)
            .max_by_key(|&i| (flow[i], Reverse(i)))
            .unwrap();
        let threshold = (flow[outlet] / 38).max(3);
        if flow[outlet] < threshold {
            return;
        }
        let mut pool_candidates = Vec::new();
        for i in 0..n {
            if basin[i] != outlet || parent[i] == NO_PARENT || flow[i] < threshold {
                continue;
            }
            let j = parent[i];
            let (a, b) = (self.position(i), self.position(j));
            let radius =
                (self.step / 8 + (flow[i] / threshold).ilog2() / 2 + 1).min((self.step / 3).max(1));
            // Small deterministic bend inside each coarse edge, no sharp
            // rectangular canals. Both halves meet and retain downstream h.
            let bend = (mix(seed ^ i as u64 ^ 0x7c53_1a61) % 3) as i32 - 1;
            let span = (self.step / 5) as i32 * bend;
            let mid = Point {
                x: ((a.x + b.x) / 2 + (b.y - a.y).signum() * span).clamp(0, self.width as i32 - 1),
                y: ((a.y + b.y) / 2 - (b.x - a.x).signum() * span).clamp(0, self.height as i32 - 1),
            };
            let ah = filled[i] - 2;
            let bh = filled[j] - 2;
            let mh = (ah + bh).div_euclid(2);
            self.add_channel(Channel {
                start: a,
                end: mid,
                start_h: ah,
                end_h: mh,
                width: radius,
                lake: false,
            });
            self.add_channel(Channel {
                start: mid,
                end: b,
                start_h: mh,
                end_h: bh,
                width: radius,
                lake: false,
            });
            // Prefer a real depression on a low-gradient channel, then a
            // widened lowland reach. This gives flat connected lake pools
            // without flooding an entire generated map or inventing stock.
            if flow[i] >= threshold * 2 && filled[i] - filled[j] <= 2 && filled[i] <= 42 {
                pool_candidates.push((filled[i] - self.nodes[i].h, flow[i], Reverse(i)));
            }
        }
        pool_candidates.sort_unstable_by(|a, b| b.cmp(a));
        let mut lakes: Vec<Point> = Vec::new();
        for (_, _, Reverse(i)) in pool_candidates {
            let p = self.position(i);
            if lakes
                .iter()
                .any(|q| (p.x - q.x).abs() + (p.y - q.y).abs() < (self.step * 4) as i32)
            {
                continue;
            }
            let level = filled[i] - 2;
            self.add_channel(Channel {
                start: p,
                end: p,
                start_h: level,
                end_h: level,
                width: (self.step * 3 / 4).clamp(4, 20),
                lake: true,
            });
            lakes.push(p);
            if lakes.len() >= 3 {
                break;
            }
        }
    }

    fn add_channel(&mut self, channel: Channel) {
        let index = self.channels.len() as u16;
        // At most two segments per lattice node, plus three lake circles:
        // <= 33,285 at the maximum map dimensions, well within u16.
        self.channels.push(channel);
        let bound = (channel.width + 4) as i32;
        let lo_x =
            ((channel.start.x.min(channel.end.x) - bound).max(0) as u32 / self.step) as usize;
        let lo_y =
            ((channel.start.y.min(channel.end.y) - bound).max(0) as u32 / self.step) as usize;
        let hi_x = (((channel.start.x.max(channel.end.x) + bound) as u32 / self.step) as usize)
            .min(self.cols - 1);
        let hi_y = (((channel.start.y.max(channel.end.y) + bound) as u32 / self.step) as usize)
            .min(self.rows - 1);
        for row in lo_y..=hi_y {
            for col in lo_x..=hi_x {
                self.nearby[row * self.cols + col].push(index);
            }
        }
    }

    fn sample(&self, x: u32, y: u32) -> (Node, usize) {
        let gx = (x / self.step) as usize;
        let gy = (y / self.step) as usize;
        let nx = (gx + 1).min(self.cols - 1);
        let ny = (gy + 1).min(self.rows - 1);
        let a = self.nodes[gy * self.cols + gx];
        let b = self.nodes[gy * self.cols + nx];
        let c = self.nodes[ny * self.cols + gx];
        let d = self.nodes[ny * self.cols + nx];
        let dx = (x - gx as u32 * self.step) * Q as u32
            / (((nx as u32 * self.step).min(self.width - 1)).saturating_sub(gx as u32 * self.step))
                .max(1);
        let dy = (y - gy as u32 * self.step) * Q as u32
            / (((ny as u32 * self.step).min(self.height - 1))
                .saturating_sub(gy as u32 * self.step))
            .max(1);
        let f = |field: fn(Node) -> i16| {
            blend(
                blend(i32::from(field(a)), i32::from(field(b)), dx as i32),
                blend(i32::from(field(c)), i32::from(field(d)), dx as i32),
                dy as i32,
            ) as i16
        };
        (
            Node {
                h: f(|n| n.h),
                moisture: f(|n| n.moisture),
                heat: f(|n| n.heat),
                mana: f(|n| n.mana),
            },
            gy * self.cols + gx,
        )
    }

    pub(super) fn tile(&self, x: u32, y: u32) -> Tile {
        let (mut node, i) = self.sample(x, y);
        let point = Point {
            x: x as i32,
            y: y as i32,
        };
        let mut water: Option<(bool, i16)> = None;
        let mut bank: Option<(u32, i16)> = None;
        for &id in &self.nearby[i] {
            let channel = self.channels[id as usize];
            let (distance, height) = channel.sample(point);
            if distance <= channel.width {
                // Lakes remain flat even where the connected river meets
                // their margin. Lowest overlapping water level wins.
                let level = (channel.lake, height);
                if water.is_none_or(|(lake, h)| level.0 && !lake || level.0 == lake && level.1 < h)
                {
                    water = Some(level);
                }
            } else {
                let offset = distance - channel.width;
                if offset <= 4 && bank.is_none_or(|(d, h)| offset < d || offset == d && height < h)
                {
                    bank = Some((offset, height));
                }
            }
        }
        if let Some((_, elevation)) = water {
            return Tile {
                terrain: Terrain::River,
                elevation,
                deposit: None,
            };
        }
        if let Some((distance, height)) = bank {
            let rise = (distance as i16) * 2;
            node.h = node.h.clamp(height + 1, height + rise + 1);
            node.moisture = (node.moisture + 180).min(FIELD_MAX as i16);
        }
        let terrain = if node.h >= 52 || (node.h >= 43 && node.heat <= 350) {
            Terrain::Snow
        } else if node.h >= 34 {
            Terrain::Mountain
        } else if node.mana >= 835 && node.h >= 3 {
            Terrain::Mana
        } else if node.moisture < 330 && node.heat >= 430 {
            Terrain::Desert
        } else if node.moisture >= 530 {
            Terrain::Forest
        } else {
            Terrain::Grassland
        };
        Tile {
            terrain,
            elevation: node.h,
            deposit: None,
        }
    }

    #[cfg(test)]
    pub(super) fn lattice_count(&self) -> usize {
        self.nodes.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::{BTreeMap, VecDeque};

    fn water_connected(g: &NaturalRelief, w: u32, h: u32) {
        let cells: Vec<_> = (0..h)
            .flat_map(|y| (0..w).map(move |x| g.tile(x, y).terrain == Terrain::River))
            .collect();
        let total = cells.iter().filter(|&&water| water).count();
        assert!(
            total > 0 && total * 4 < cells.len(),
            "water coverage {total}/{}",
            cells.len()
        );
        let first = cells.iter().position(|&water| water).unwrap();
        let mut visited = vec![false; cells.len()];
        let mut queue = VecDeque::new();
        visited[first] = true;
        queue.push_back(first);
        let (w, h) = (w as usize, h as usize);
        let mut count = 0;
        while let Some(i) = queue.pop_front() {
            count += 1;
            let (x, y) = (i % w, i / w);
            for j in [
                (x > 0).then(|| i - 1),
                (x + 1 < w).then_some(i + 1),
                (y > 0).then(|| i - w),
                (y + 1 < h).then_some(i + w),
            ]
            .into_iter()
            .flatten()
            {
                if cells[j] && !visited[j] {
                    visited[j] = true;
                    queue.push_back(j);
                }
            }
        }
        assert_eq!(count, total, "generated waterways must be connected");
    }

    #[test]
    fn drainage_graph_has_lowland_pools_tributaries_and_declining_water_levels() {
        for seed in [1, 42, 2026] {
            let g = NaturalRelief::new(seed, 512, 512);
            let mut junctions = BTreeMap::new();
            let mut lakes = 0;
            for segment in &g.channels {
                assert!(
                    segment.start_h >= segment.end_h,
                    "downstream channel runs uphill"
                );
                if segment.lake {
                    assert_eq!(segment.start_h, segment.end_h);
                    lakes += 1;
                } else {
                    *junctions
                        .entry((segment.end.x, segment.end.y))
                        .or_insert(0u32) += 1;
                }
            }
            assert!(
                junctions.values().any(|&count| count >= 2),
                "no tributary confluence"
            );
            assert!(lakes >= 1, "no lowland or depression lake pool");
            water_connected(&g, 512, 512);
            eprintln!(
                "natural drainage seed={seed}: segments={} pools={lakes} confluences={}",
                g.channels.len(),
                junctions.values().filter(|&&count| count >= 2).count()
            );
        }
    }

    #[test]
    fn diverse_seeds_and_rectangles_have_connected_bounded_hydrology() {
        for seed in 0..24 {
            let (w, h) = if seed % 2 == 0 {
                (256, 192)
            } else {
                (192, 256)
            };
            let g = NaturalRelief::new(seed, w, h);
            water_connected(&g, w, h);
        }
        for (w, h) in [(701, 389), (389, 701)] {
            let g = NaturalRelief::new(73, w, h);
            water_connected(&g, w, h);
        }
    }

    #[test]
    fn largest_lattice_has_bounded_resident_memory() {
        let g = NaturalRelief::new(42, 4096, 4096);
        assert!(g.lattice_count() <= 129 * 129);
        let resident_bytes = g.nodes.capacity() * std::mem::size_of::<Node>()
            + g.channels.capacity() * std::mem::size_of::<Channel>()
            + g.nearby.capacity() * std::mem::size_of::<Vec<u16>>()
            + g.nearby
                .iter()
                .map(|v| v.capacity() * std::mem::size_of::<u16>())
                .sum::<usize>();
        assert!(
            resident_bytes < 2 * 1024 * 1024,
            "hydrology allocated {resident_bytes} bytes"
        );
        eprintln!(
            "4096x4096 nodes={} channels={} retained geometry bytes={resident_bytes}",
            g.nodes.len(),
            g.channels.len()
        );
    }

    #[test]
    #[ignore = "reports machine-specific local timings rather than enforcing a wall-clock promise"]
    fn report_generation_and_overview_sample_p95() {
        use std::time::Instant;
        for width in [512, 4096] {
            let mut construction = Vec::new();
            let mut sampled = Vec::new();
            let output = width.min(1024);
            for seed in 40..60 {
                let start = Instant::now();
                let g = NaturalRelief::new(seed, width, width);
                construction.push(start.elapsed().as_secs_f64() * 1000.0);
                let start = Instant::now();
                let mut check = 0i64;
                for y in 0..output {
                    for x in 0..output {
                        let tx = x * (width - 1) / (output - 1);
                        let ty = y * (width - 1) / (output - 1);
                        check += i64::from(g.tile(tx, ty).elevation);
                    }
                }
                std::hint::black_box(check);
                sampled.push(start.elapsed().as_secs_f64() * 1000.0);
            }
            construction.sort_by(f64::total_cmp);
            sampled.sort_by(f64::total_cmp);
            eprintln!("natural {width}x{width}: generation p95={:.3}ms; {output}x{output} sampled overview p95={:.3}ms",construction[18],sampled[18]);
        }
    }
}
