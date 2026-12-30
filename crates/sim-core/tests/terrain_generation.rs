use genesis_core::{
    Deposit, EditArea, EditOperation, MapEdit, Resource, Simulation, Snapshot, Terrain,
    TerrainGeneration, Tile, CHUNK_SIDE, SNAPSHOT_VERSION,
};
use std::collections::VecDeque;

fn kind(terrain: Terrain) -> usize {
    match terrain {
        Terrain::Grassland => 0,
        Terrain::Forest => 1,
        Terrain::Mountain => 2,
        Terrain::River => 3,
        Terrain::Desert => 4,
        Terrain::Snow => 5,
        Terrain::Mana => 6,
    }
}

fn raster(sim: &Simulation) -> Vec<Tile> {
    let width = sim.width() as usize;
    let height = sim.height() as usize;
    let mut out = vec![sim.tile_at(0, 0).unwrap(); width * height];
    for cy in 0..sim.height().div_ceil(CHUNK_SIDE) {
        for cx in 0..sim.width().div_ceil(CHUNK_SIDE) {
            let x = (cx * CHUNK_SIDE) as usize;
            let y = (cy * CHUNK_SIDE) as usize;
            let span = (width - x).min(CHUNK_SIDE as usize);
            let chunk = sim.tile_chunk(cx, cy);
            for (row, cells) in chunk.chunks_exact(span).enumerate() {
                let index = (y + row) * width + x;
                out[index..index + span].copy_from_slice(cells);
            }
        }
    }
    out
}

struct Metrics {
    matched: usize,
    edges: usize,
    regions: [usize; 7],
    largest: [usize; 7],
    count: [usize; 7],
}
fn neighbors(i: usize, w: usize, h: usize) -> impl Iterator<Item = usize> {
    let x = i % w;
    let y = i / w;
    [
        (x != 0).then(|| i - 1),
        (x + 1 < w).then_some(i + 1),
        (y != 0).then(|| i - w),
        (y + 1 < h).then_some(i + w),
    ]
    .into_iter()
    .flatten()
}
fn metrics(grid: &[Tile], width: usize, height: usize) -> Metrics {
    let mut m = Metrics {
        matched: 0,
        edges: 0,
        regions: [0; 7],
        largest: [0; 7],
        count: [0; 7],
    };
    let mut visited = vec![false; grid.len()];
    let mut pending = VecDeque::<usize>::new();
    for start in 0..grid.len() {
        let target = grid[start].terrain;
        let k = kind(target);
        m.count[k] += 1;
        for i in [
            (start % width + 1 < width).then_some(start + 1),
            (start / width + 1 < height).then_some(start + width),
        ]
        .into_iter()
        .flatten()
        {
            m.edges += 1;
            m.matched += usize::from(grid[i].terrain == target);
        }
        if visited[start] {
            continue;
        }
        visited[start] = true;
        pending.push_back(start);
        let mut area = 0;
        while let Some(i) = pending.pop_front() {
            area += 1;
            for next in neighbors(i, width, height) {
                if !visited[next] && grid[next].terrain == target {
                    visited[next] = true;
                    pending.push_back(next);
                }
            }
        }
        m.regions[k] += 1;
        m.largest[k] = m.largest[k].max(area);
    }
    m
}

fn agreement(m: &Metrics) -> f64 {
    m.matched as f64 / m.edges as f64
}

#[test]
fn coherent_biomes_join_neighbors_into_much_larger_components() {
    let cases = [
        (1, 512, 512),
        (42, 512, 512),
        (2026, 512, 512),
        (37, 701, 389),
        (38, 389, 701),
    ];
    for (seed, width, height) in cases {
        let old = Simulation::with_terrain_generation(
            seed,
            width,
            height,
            TerrainGeneration::LegacyPatchesV1,
        )
        .unwrap();
        let new = Simulation::with_terrain_generation(
            seed,
            width,
            height,
            genesis_core::TerrainGeneration::CoherentBiomesV2,
        )
        .unwrap();
        let old = metrics(&raster(&old), width as usize, height as usize);
        let grid = raster(&new);
        let new_stats = metrics(&grid, width as usize, height as usize);
        let old_regions: usize = old.regions.iter().sum();
        let new_regions: usize = new_stats.regions.iter().sum();
        eprintln!("seed {seed} {width}x{height}: same-neighbor {:.2}% -> {:.2}%; components {old_regions} -> {new_regions}; biggest patch {} -> {}; new counts {:?}",
            agreement(&old)*100.0,agreement(&new_stats)*100.0,old.largest.iter().max().unwrap(),new_stats.largest.iter().max().unwrap(),new_stats.count);
        assert!(agreement(&new_stats) > 0.94 && agreement(&new_stats) > agreement(&old) + 0.07);
        assert!(new_regions * 3 < old_regions);
        assert!(
            new_stats.count.iter().all(|&count| count >= 96),
            "all seven terrain classes on representative worlds"
        );
        assert!(
            grid.iter().all(|tile| tile.deposit.is_none()),
            "terrain upgrade does not create resource stock"
        );
        assert_eq!(new_stats.regions[kind(Terrain::River)], 1);
        let horizontal = width > height || (width == height && seed & 1 == 0);
        let (long, cross) = if horizontal {
            (width, height)
        } else {
            (height, width)
        };
        for along in [0, long - 1] {
            assert!((0..cross).any(|i| {
                let (x, y) = if horizontal { (along, i) } else { (i, along) };
                new.terrain_at(x, y) == Some(Terrain::River)
            }));
        }
        assert!(grid
            .iter()
            .filter(|tile| tile.terrain == Terrain::River)
            .all(|tile| tile.elevation == -1));
    }
}

#[test]
fn coherent_generation_is_seeded_at_chunk_boundaries_and_largest_map_stays_lazy() {
    let a = Simulation::with_terrain_generation(
        42,
        93,
        68,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    let same = Simulation::with_terrain_generation(
        42,
        93,
        68,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    let different = Simulation::with_terrain_generation(
        44,
        93,
        68,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    assert_eq!(raster(&a), raster(&same));
    assert_ne!(raster(&a), raster(&different));
    for point @ (x, y) in [(31, 31), (32, 31), (63, 63), (64, 64), (92, 67)] {
        let cx = x / CHUNK_SIDE;
        let cy = y / CHUNK_SIDE;
        let chunk = a.tile_chunk(cx, cy);
        let span = (a.width() - cx * CHUNK_SIDE).min(CHUNK_SIDE);
        let i = ((y % CHUNK_SIDE) * span + x % CHUNK_SIDE) as usize;
        assert_eq!(Some(chunk[i]), a.tile_at(x, y), "{point:?}");
    }
    let large = Simulation::with_terrain_generation(
        42,
        4096,
        4096,
        genesis_core::TerrainGeneration::CoherentBiomesV2,
    )
    .unwrap();
    assert_eq!(large.tile_chunk(127, 127).len(), 1024);
    assert!(large.tile_chunk(128, 127).is_empty());
    let snapshot = large.snapshot();
    assert!(snapshot.edits.is_empty());
    assert!(
        serde_json::to_vec(&snapshot).unwrap().len() < 512,
        "do not expand seeded implicit tiles"
    );
}

fn fingerprint(sim: &Simulation) -> u64 {
    let mut n = 0xcbf2_9ce4_8422_2325_u64;
    for tile in raster(sim) {
        let elevation = tile.elevation.to_le_bytes();
        for b in [kind(tile.terrain) as u8, elevation[0], elevation[1]] {
            n = (n ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3);
        }
    }
    n
}

#[test]
fn original_v6_fingerprint_and_explicit_deposits_survive_migration() {
    let original =
        Simulation::with_terrain_generation(42, 64, 48, TerrainGeneration::LegacyPatchesV1)
            .unwrap();
    // Fixture taken from the pre-change tile algorithm, with no explicit edits.
    assert_eq!(fingerprint(&original), 0x2be9_cb23_de27_51d6);
    let mut old = serde_json::to_value(original.snapshot()).unwrap();
    old["version"] = serde_json::json!(6);
    for resident in old["entities"].as_array_mut().unwrap() {
        resident.as_object_mut().unwrap().remove("food_knowledge");
    }
    old.as_object_mut().unwrap().remove("ecology");
    old.as_object_mut().unwrap().remove("terrain_generation");
    let old_json = old.clone();
    let migrated = Simulation::restore(serde_json::from_value::<Snapshot>(old).unwrap()).unwrap();
    assert_eq!(
        migrated.snapshot().terrain_generation,
        TerrainGeneration::LegacyPatchesV1
    );
    assert_eq!(fingerprint(&migrated), 0x2be9_cb23_de27_51d6);
    let mut old = old_json;
    old["edits"] = serde_json::json!([{"x":2,"y":4,"terrain":"mana","elevation":6,
        "deposit":{"resource":"food","amount":19}}]);
    let migrated = Simulation::restore(serde_json::from_value::<Snapshot>(old).unwrap()).unwrap();
    assert_eq!(migrated.tile_at(2, 4).unwrap().terrain, Terrain::Mana);
    assert_eq!(
        migrated.tile_at(2, 4).unwrap().deposit,
        Some(Deposit {
            resource: Resource::Food,
            amount: 19
        })
    );
    assert_eq!(migrated.tile_at(63, 47), original.tile_at(63, 47));
    assert_eq!(migrated.snapshot().version, SNAPSHOT_VERSION);
    let encoded = serde_json::to_vec(&migrated.snapshot()).unwrap();
    let reopened =
        Simulation::restore(serde_json::from_slice::<Snapshot>(&encoded).unwrap()).unwrap();
    assert_eq!(raster(&reopened), raster(&migrated));
}

#[test]
fn current_generation_roundtrips_and_unknown_kinds_fail_closed() {
    let mut new = Simulation::with_dimensions(99, 67, 81).unwrap();
    new.edit(MapEdit {
        area: EditArea::Brush {
            x: 31,
            y: 32,
            radius: 0,
        },
        operation: EditOperation::SetDeposit(Some(Deposit {
            resource: Resource::Wood,
            amount: 25,
        })),
    })
    .unwrap();
    let current = new.snapshot();
    assert_eq!(
        current.terrain_generation,
        TerrainGeneration::NaturalReliefV3
    );
    let mut bytes = serde_json::to_value(current).unwrap();
    let reopened =
        Simulation::restore(serde_json::from_value::<Snapshot>(bytes.clone()).unwrap()).unwrap();
    assert_eq!(raster(&new), raster(&reopened));
    bytes["terrain_generation"] = serde_json::json!("unknown_v42");
    assert!(serde_json::from_value::<Snapshot>(bytes.clone()).is_err());
    bytes.as_object_mut().unwrap().remove("terrain_generation");
    assert!(serde_json::from_value::<Snapshot>(bytes).is_err());
}

#[test]
#[ignore = "release-mode measurement; not a CI timing gate"]
fn compare_streamed_generation_cost() {
    for mode in [
        TerrainGeneration::LegacyPatchesV1,
        TerrainGeneration::CoherentBiomesV2,
    ] {
        let sim = Simulation::with_terrain_generation(2026, 512, 512, mode).unwrap();
        let start = std::time::Instant::now();
        let mut visited = 0;
        for _ in 0..4 {
            for cy in 0..16 {
                for cx in 0..16 {
                    visited += std::hint::black_box(sim.tile_chunk(cx, cy)).len();
                }
            }
        }
        assert_eq!(visited, 4 * 512 * 512);
        eprintln!(
            "{mode:?}: {visited} cells in {:?} (4× full map, one 32×32 chunk at a time)",
            start.elapsed()
        );
    }
}
