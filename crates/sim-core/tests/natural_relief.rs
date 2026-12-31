use genesis_core::{
    Deposit, EditArea, EditOperation, MapEdit, Resource, Simulation, Snapshot, Terrain,
    TerrainGeneration, Tile, CHUNK_SIDE, SNAPSHOT_VERSION,
};
fn kind(t: Terrain) -> u8 {
    match t {
        Terrain::Grassland => 0,
        Terrain::Forest => 1,
        Terrain::Mountain => 2,
        Terrain::River => 3,
        Terrain::Desert => 4,
        Terrain::Snow => 5,
        Terrain::Mana => 6,
    }
}
fn fingerprint(s: &Simulation) -> u64 {
    let mut n = 0xcbf2_9ce4_8422_2325_u64;
    for y in 0..s.height() {
        for x in 0..s.width() {
            let t = s.tile_at(x, y).unwrap();
            let e = t.elevation.to_le_bytes();
            for b in [kind(t.terrain), e[0], e[1]] {
                n = (n ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3);
            }
        }
    }
    n
}

#[test]
fn old_native_v2_seed_fingerprint_survives_v16_restore() {
    let old = Simulation::with_terrain_generation(42, 64, 48, TerrainGeneration::CoherentBiomesV2)
        .unwrap();
    // Actual v15 native bridge, seed 42, 64×48: terrain code + i16 height.
    assert_eq!(fingerprint(&old), 0xee9f_4e2b_0173_62dd);
    let mut snap = old.snapshot();
    snap.version = 15;
    let restored = Simulation::restore(
        serde_json::from_slice::<Snapshot>(&serde_json::to_vec(&snap).unwrap()).unwrap(),
    )
    .unwrap();
    assert_eq!(
        restored.terrain_generation(),
        TerrainGeneration::CoherentBiomesV2
    );
    assert_eq!(fingerprint(&restored), 0xee9f_4e2b_0173_62dd);
    assert_eq!(restored.snapshot().version, SNAPSHOT_VERSION);
}
#[test]
fn naturally_generated_world_roundtrips_edits_and_rejects_legacy_schema_claims() {
    let mut new = Simulation::with_dimensions(42, 512, 512).unwrap();
    assert_eq!(new.terrain_generation(), TerrainGeneration::NaturalReliefV3);
    let fresh = new.snapshot();
    assert_eq!(fresh.version, SNAPSHOT_VERSION);
    assert!(fresh.edits.is_empty());
    let expected = fingerprint(&new);
    assert_eq!(
        expected,
        fingerprint(&Simulation::with_dimensions(42, 512, 512).unwrap())
    );
    assert_ne!(
        expected,
        fingerprint(&Simulation::with_dimensions(43, 512, 512).unwrap())
    );
    let mut counts = [0usize; 7];
    let (mut lo, mut hi) = (i16::MAX, i16::MIN);
    for y in 0..512 {
        for x in 0..512 {
            let t = new.tile_at(x, y).unwrap();
            counts[kind(t.terrain) as usize] += 1;
            lo = lo.min(t.elevation);
            hi = hi.max(t.elevation);
            assert!(t.deposit.is_none());
        }
    }
    assert!(hi - lo >= 35 && counts.iter().all(|&n| n >= 64));
    let edit = MapEdit {
        area: EditArea::Brush {
            x: 31,
            y: 32,
            radius: 0,
        },
        operation: EditOperation::SetDeposit(Some(Deposit {
            resource: Resource::Wood,
            amount: 25,
        })),
    };
    new.edit(edit).unwrap();
    let original = new.snapshot();
    assert_eq!(original.edits.len(), 1);
    let actual = Simulation::restore(
        serde_json::from_slice::<Snapshot>(&serde_json::to_vec(&original).unwrap()).unwrap(),
    )
    .unwrap();
    assert_eq!(actual.snapshot(), original);
    assert_eq!(
        actual.tile_at(31, 32).unwrap().deposit,
        Some(Deposit {
            resource: Resource::Wood,
            amount: 25
        })
    );
    let mut forged = original.clone();
    forged.version = 15;
    assert!(Simulation::restore(forged.clone()).is_err());
    assert!(serde_json::from_slice::<Snapshot>(&serde_json::to_vec(&forged).unwrap()).is_err());
    let mut forged = original;
    forged.version = SNAPSHOT_VERSION + 1;
    assert!(Simulation::restore(forged).is_err());
}
#[test]
fn chunk_boundaries_and_max_world_remain_sparse() {
    for (w, h) in [
        (93, 68),
        (701, 389),
        (389, 701),
        (4096, 4096),
        (1, 4096),
        (4096, 1),
    ] {
        let s = Simulation::with_dimensions(73, w, h).unwrap();
        assert!(s.snapshot().edits.is_empty());
        assert!(serde_json::to_vec(&s.snapshot()).unwrap().len() < 512);
        for (x, y) in [
            (0, 0),
            (31.min(w - 1), 32.min(h - 1)),
            (32.min(w - 1), 31.min(h - 1)),
            (w - 1, h - 1),
        ] {
            let (cx, cy) = (x / CHUNK_SIDE, y / CHUNK_SIDE);
            let chunk = s.tile_chunk(cx, cy);
            let stride = (w - cx * CHUNK_SIDE).min(CHUNK_SIDE);
            let i = ((y % CHUNK_SIDE) * stride + x % CHUNK_SIDE) as usize;
            assert_eq!(s.tile_at(x, y), Some(chunk[i]));
        }
    }
}
#[test]
fn generated_land_is_not_exhausted_by_rivers_and_ecology_remains_real() {
    let s = Simulation::with_ecology(42, 512, 512).unwrap();
    let mut land = 0;
    let mut sources = 0;
    for y in 0..512 {
        for x in 0..512 {
            let t: Tile = s.tile_at(x, y).unwrap();
            if t.terrain != Terrain::River {
                land += 1;
            } else {
                assert!(s.ecology_at(x, y).is_none());
            }
            sources += usize::from(s.ecology_at(x, y).is_some());
        }
    }
    assert!(land > 512 * 512 * 3 / 4);
    assert!(sources > 0);
}
