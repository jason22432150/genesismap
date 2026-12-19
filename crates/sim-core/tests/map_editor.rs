use genesis_core::{
    Command, Deposit, EditArea, EditError, EditOperation, MapEdit, Rect, Resource, Simulation,
    Snapshot, Species, Terrain, CHUNK_SIDE, DEFAULT_SIDE, MAX_DEPOSIT_AMOUNT, MAX_ELEVATION,
    MAX_MAP_SIDE, SNAPSHOT_VERSION,
};

fn point(x: u32, y: u32) -> EditArea {
    EditArea::Brush { x, y, radius: 0 }
}

fn rect(x0: u32, y0: u32, x1: u32, y1: u32) -> EditArea {
    EditArea::Rectangle(Rect { x0, y0, x1, y1 })
}

fn op(area: EditArea, operation: EditOperation) -> MapEdit {
    MapEdit { area, operation }
}

fn different_terrain(terrain: Terrain) -> Terrain {
    if terrain == Terrain::Mana {
        Terrain::River
    } else {
        Terrain::Mana
    }
}

#[test]
fn square_map_streams_chunkwise_without_allocating_overrides() {
    let a = Simulation::new(72);
    let same = Simulation::new(72);
    let different = Simulation::new(73);
    let mut traversed = 0;
    for cy in 0..DEFAULT_SIDE / CHUNK_SIDE {
        for cx in 0..DEFAULT_SIDE / CHUNK_SIDE {
            let chunk = a.tile_chunk(cx, cy);
            assert_eq!(chunk, same.tile_chunk(cx, cy));
            for (index, tile) in chunk.iter().enumerate() {
                let index = index as u32;
                assert_eq!(
                    Some(*tile),
                    a.tile_at(
                        cx * CHUNK_SIDE + index % CHUNK_SIDE,
                        cy * CHUNK_SIDE + index / CHUNK_SIDE
                    )
                );
                traversed += 1;
            }
        }
    }
    assert_eq!(traversed, DEFAULT_SIDE * DEFAULT_SIDE);
    assert_ne!(a.tile_chunk(0, 0), different.tile_chunk(0, 0));
    assert!(a.snapshot().edits.is_empty());
}

#[test]
fn boundary_brush_and_reverse_selection_are_atomic_with_partial_edge_chunks() {
    let mut sim = Simulation::with_dimensions(0, 65, 70).unwrap();
    assert_eq!(sim.tile_chunk(2, 2).len(), 6);
    assert!(sim.tile_chunk(3, 2).is_empty());
    let cross = sim
        .edit(op(
            EditArea::Brush {
                x: 32,
                y: 32,
                radius: 2,
            },
            EditOperation::SetElevation(30),
        ))
        .unwrap();
    assert_eq!(cross.changed_tiles, 13);
    assert_eq!(cross.dirty_chunks, vec![(0, 0), (0, 1), (1, 0), (1, 1)]);
    assert_ne!(sim.tile_at(30, 30).unwrap().elevation, 30);
    let corner = sim
        .edit(op(
            EditArea::Brush {
                x: 64,
                y: 69,
                radius: 1,
            },
            EditOperation::SetElevation(44),
        ))
        .unwrap();
    assert_eq!(corner.changed_tiles, 3);
    assert_eq!(corner.dirty_chunks, vec![(1, 2), (2, 2)]);
    let selection = sim
        .edit(op(rect(5, 6, 4, 4), EditOperation::AddElevation(15)))
        .unwrap();
    assert_eq!(selection.changed_tiles, 6);
    assert_eq!(selection.dirty_chunks, vec![(0, 0)]);
}

#[test]
fn smoothing_uses_preoperation_neighbors_and_rounds_towards_zero() {
    let mut sim = Simulation::with_dimensions(0, 3, 1).unwrap();
    sim.edit(op(rect(0, 0, 2, 0), EditOperation::SetElevation(0)))
        .unwrap();
    sim.edit(op(point(1, 0), EditOperation::SetElevation(30)))
        .unwrap();
    sim.edit(op(rect(0, 0, 2, 0), EditOperation::Smooth))
        .unwrap();
    assert_eq!(
        sim.tile_chunk(0, 0)
            .iter()
            .map(|tile| tile.elevation)
            .collect::<Vec<_>>(),
        vec![15, 10, 15]
    );
}

#[test]
fn same_terrain_fill_does_not_cross_disconnected_tiles_or_selection() {
    let mut sim = Simulation::with_dimensions(5, 5, 5).unwrap();
    sim.edit(op(
        rect(0, 0, 4, 4),
        EditOperation::SetTerrain(Terrain::River),
    ))
    .unwrap();
    sim.edit(op(
        rect(0, 0, 1, 0),
        EditOperation::SetTerrain(Terrain::Grassland),
    ))
    .unwrap();
    sim.edit(op(
        rect(2, 1, 4, 1),
        EditOperation::SetTerrain(Terrain::Grassland),
    ))
    .unwrap();
    sim.edit(op(
        EditArea::Flood {
            x: 0,
            y: 0,
            bounds: None,
        },
        EditOperation::SetTerrain(Terrain::Forest),
    ))
    .unwrap();
    assert_eq!(sim.terrain_at(1, 0), Some(Terrain::Forest));
    assert_eq!(sim.terrain_at(2, 1), Some(Terrain::Grassland)); // diagonal only
    sim.edit(op(
        EditArea::Flood {
            x: 2,
            y: 1,
            bounds: Some(Rect {
                x0: 3,
                y0: 1,
                x1: 2,
                y1: 1,
            }),
        },
        EditOperation::SetTerrain(Terrain::Snow),
    ))
    .unwrap();
    assert_eq!(sim.terrain_at(3, 1), Some(Terrain::Snow));
    assert_eq!(sim.terrain_at(4, 1), Some(Terrain::Grassland));
}

#[test]
fn resource_density_repeats_across_restores_and_never_changes_other_cells() {
    let deposit = Some(Deposit {
        resource: Resource::Wood,
        amount: MAX_DEPOSIT_AMOUNT,
    });
    let mut sim = Simulation::new(3);
    let mut same = Simulation::restore(sim.snapshot()).unwrap();
    let zero = sim
        .edit(op(
            rect(0, 0, 15, 15),
            EditOperation::DepositDensity {
                deposit,
                percent: 0,
            },
        ))
        .unwrap();
    assert_eq!(zero.changed_tiles, 0);
    let half = op(
        rect(0, 0, 15, 15),
        EditOperation::DepositDensity {
            deposit,
            percent: 50,
        },
    );
    let changed = sim.edit(half).unwrap();
    assert!((1..256).contains(&changed.changed_tiles));
    assert_eq!(same.edit(half).unwrap(), changed);
    assert_eq!(sim.snapshot(), same.snapshot());
    assert_eq!(sim.tile_at(16, 15).unwrap().deposit, None);
    assert_eq!(sim.edit(half).unwrap().changed_tiles, 0);
    let all = sim
        .edit(op(
            rect(0, 0, 15, 15),
            EditOperation::DepositDensity {
                deposit,
                percent: 100,
            },
        ))
        .unwrap();
    assert_eq!(changed.changed_tiles + all.changed_tiles, 256);
    assert_eq!(sim.tile_at(15, 15).unwrap().deposit, deposit);
    sim.edit(op(point(15, 15), EditOperation::SetDeposit(None)))
        .unwrap();
    assert_eq!(sim.tile_at(15, 15).unwrap().deposit, None);
}

#[test]
fn failures_do_not_change_world_or_discard_redo() {
    let mut sim = Simulation::new(5);
    assert!(matches!(
        Simulation::with_dimensions(0, MAX_MAP_SIDE + 1, 512),
        Err(EditError::Dimensions)
    ));
    sim.edit(op(point(2, 0), EditOperation::SetElevation(MAX_ELEVATION)))
        .unwrap();
    sim.edit(op(point(0, 0), EditOperation::SetElevation(40)))
        .unwrap();
    sim.undo().unwrap();
    let before = sim.snapshot();
    for (edit, error) in [
        (
            op(rect(1, 0, 2, 0), EditOperation::AddElevation(1)),
            EditError::Elevation,
        ),
        (
            op(rect(0, 0, 256, 255), EditOperation::SetElevation(12)),
            EditError::TooManyTiles,
        ),
        (
            op(rect(0, 0, u32::MAX, 2), EditOperation::Smooth),
            EditError::OutsideMap,
        ),
        (
            op(
                EditArea::Brush {
                    x: 0,
                    y: 0,
                    radius: u32::MAX,
                },
                EditOperation::Smooth,
            ),
            EditError::BrushRadius,
        ),
        (
            op(
                point(0, 0),
                EditOperation::SetDeposit(Some(Deposit {
                    resource: Resource::Food,
                    amount: 0,
                })),
            ),
            EditError::DepositAmount,
        ),
        (
            op(
                point(0, 0),
                EditOperation::DepositDensity {
                    deposit: None,
                    percent: 101,
                },
            ),
            EditError::DepositDensity,
        ),
        (
            op(
                EditArea::Flood {
                    x: 0,
                    y: 0,
                    bounds: Some(Rect {
                        x0: 2,
                        y0: 2,
                        x1: 4,
                        y1: 4,
                    }),
                },
                EditOperation::Smooth,
            ),
            EditError::OutsideMap,
        ),
    ] {
        assert_eq!(sim.edit(edit), Err(error));
        assert_eq!(sim.snapshot(), before);
    }
    assert_eq!(sim.redo().unwrap().changed_tiles, 1);
    assert_eq!(sim.tile_at(0, 0).unwrap().elevation, 40);
}

#[test]
fn oversized_connected_fill_is_rejected_without_partial_changes() {
    let mut sim = Simulation::with_dimensions(6, 257, 256).unwrap();
    sim.edit(op(
        rect(0, 0, 255, 255),
        EditOperation::SetTerrain(Terrain::River),
    ))
    .unwrap();
    sim.edit(op(
        rect(256, 0, 256, 255),
        EditOperation::SetTerrain(Terrain::River),
    ))
    .unwrap();
    let before = sim.snapshot();
    assert_eq!(
        sim.edit(op(
            EditArea::Flood {
                x: 0,
                y: 0,
                bounds: None
            },
            EditOperation::SetTerrain(Terrain::Mana)
        )),
        Err(EditError::TooManyTiles)
    );
    assert_eq!(sim.snapshot(), before);
}

#[test]
fn undo_never_rewinds_tick_residents_rng_or_pending_queue() {
    let mut sim = Simulation::new(3);
    let before = sim.tile_at(6, 6).unwrap();
    let edit = op(
        point(6, 6),
        EditOperation::SetTerrain(different_terrain(before.terrain)),
    );
    sim.edit(edit).unwrap();
    sim.queue(Command::Spawn {
        species: Species::Dwarf,
    })
    .unwrap();
    sim.step();
    sim.queue(Command::Spawn {
        species: Species::Orc,
    })
    .unwrap();
    let changed = sim.snapshot();
    assert_eq!(sim.undo().unwrap().changed_tiles, 1);
    let restored = sim.snapshot();
    assert_eq!(sim.tile_at(6, 6), Some(before));
    assert_eq!(
        (
            restored.tick,
            restored.entities,
            restored.rng_state,
            restored.pending
        ),
        (
            changed.tick,
            changed.entities,
            changed.rng_state,
            changed.pending
        )
    );
    assert!(sim.snapshot().edits.is_empty());
    let no_op = op(point(6, 6), EditOperation::SetTerrain(before.terrain));
    assert_eq!(sim.edit(no_op).unwrap().changed_tiles, 0);
    sim.redo().unwrap();
    sim.undo().unwrap();
    sim.edit(op(point(6, 6), EditOperation::SetElevation(-32)))
        .unwrap();
    assert_eq!(sim.redo(), Err(EditError::NoRedo));
}

#[test]
fn undo_history_is_bounded_and_not_saved() {
    let mut sim = Simulation::new(5);
    for height in -5..60 {
        sim.edit(op(point(0, 0), EditOperation::SetElevation(height)))
            .unwrap();
    }
    let mut reopened = Simulation::restore(sim.snapshot()).unwrap();
    assert_eq!(reopened.undo(), Err(EditError::NoUndo));
    for _ in 0..64 {
        sim.undo().unwrap();
    }
    assert_eq!(sim.undo(), Err(EditError::NoUndo));
    assert_eq!(sim.tile_at(0, 0).unwrap().elevation, -5);
}

#[test]
fn pre_p02_snapshot_preserves_legacy_terrain_and_roundtrips_back_to_editor() {
    let mut json: serde_json::Value = serde_json::from_str(
        r#"{
        "version":1,"seed":42,"tick":8,"rng_state":42,"width":512,"height":512,
        "entities":[],"edits":[{"x":2,"y":4,"terrain":"mana"}],
        "pending":[{"type":"spawn","species":"human"}]
    }"#,
    )
    .unwrap();
    // Use a known different value without depending on the prototype terrain at (2,4).
    let base = Simulation::with_terrain_generation(
        42,
        512,
        512,
        genesis_core::TerrainGeneration::LegacyPatchesV1,
    )
    .unwrap()
    .tile_at(2, 4)
    .unwrap();
    let chosen = different_terrain(base.terrain);
    json["edits"][0]["terrain"] = serde_json::to_value(chosen).unwrap();
    let mut sim = Simulation::restore(serde_json::from_value(json).unwrap()).unwrap();
    assert_eq!(sim.tile_at(2, 4).unwrap().terrain, chosen);
    assert_eq!(sim.tile_at(2, 4).unwrap().elevation, base.elevation);
    assert_eq!(sim.tick(), 8);
    sim.step();
    sim.edit(op(point(2, 4), EditOperation::SetElevation(29)))
        .unwrap();
    sim.edit(op(
        point(2, 4),
        EditOperation::SetDeposit(Some(Deposit {
            resource: Resource::Stone,
            amount: 77,
        })),
    ))
    .unwrap();
    let serialized = serde_json::to_vec(&sim.snapshot()).unwrap();
    let mut decoded: Snapshot = serde_json::from_slice(&serialized).unwrap();
    assert_eq!(decoded.version, SNAPSHOT_VERSION);
    assert_eq!(
        Simulation::restore(decoded.clone()).unwrap().snapshot(),
        sim.snapshot()
    );
    decoded.edits[0].elevation = None;
    assert!(Simulation::restore(decoded).is_err());
}

#[test]
#[ignore = "release-mode measurement; not a CI timing gate"]
fn measure_streamed_512_square_map() {
    let sim = Simulation::new(2026);
    let time = std::time::Instant::now();
    let mut observed = 0;
    for cy in 0..16 {
        for cx in 0..16 {
            observed += std::hint::black_box(sim.tile_chunk(cx, cy)).len();
        }
    }
    assert_eq!(observed, 262_144);
    eprintln!(
        "owned chunk at a time; {observed} cells in {:?}",
        time.elapsed()
    );
}
