use genesis_core::{
    Building, MapPreset, Resource, Scenario, Simulation, Species, Terrain, VillageSpec, WorldSetup,
};

fn config(scenario: Scenario, map: MapPreset, seed: u64) -> WorldSetup {
    WorldSetup {
        scenario,
        map,
        seed,
        width: 128,
        height: 96,
        villages: if scenario == Scenario::Valley {
            vec![
                VillageSpec {
                    species: Species::Orc,
                    count: 5,
                },
                VillageSpec {
                    species: Species::Dwarf,
                    count: 11,
                },
            ]
        } else {
            vec![
                VillageSpec {
                    species: Species::Orc,
                    count: 6,
                },
                VillageSpec {
                    species: Species::Human,
                    count: 17,
                },
                VillageSpec {
                    species: Species::Elf,
                    count: 24,
                },
            ]
        },
    }
}

#[test]
fn custom_scenarios_use_real_dimensions_population_and_terrain() {
    for scenario in [Scenario::Valley, Scenario::Civilization] {
        let mut grids = Vec::new();
        for preset in [MapPreset::Plain, MapPreset::Valley, MapPreset::WoodedHills] {
            let cfg = config(scenario, preset, 427);
            let sim = Simulation::configured_world(&cfg).unwrap();
            let snap = sim.snapshot();
            assert_eq!((snap.seed, snap.width, snap.height), (427, 128, 96));
            assert_eq!(sim.tribes().len(), cfg.villages.len());
            for (i, (tribe, village)) in sim.tribes().iter().zip(&cfg.villages).enumerate() {
                assert_eq!(tribe.id, i as u64 + 1);
                assert_eq!(tribe.species, village.species);
                assert_eq!(
                    sim.residents()
                        .iter()
                        .filter(|r| r.tribe_id == Some(tribe.id) && r.species == village.species)
                        .count(),
                    usize::from(village.count)
                );
                assert_ne!(
                    sim.tile_at(tribe.x, tribe.y).unwrap().terrain,
                    Terrain::River
                );
            }
            assert_eq!(snap, Simulation::configured_world(&cfg).unwrap().snapshot());
            assert_eq!(snap, Simulation::restore(snap.clone()).unwrap().snapshot());
            let mut tiles = Vec::new();
            for y in 0..snap.height {
                for x in 0..snap.width {
                    tiles.push(sim.tile_at(x, y).unwrap().terrain);
                }
            }
            grids.push(tiles);
        }
        assert!(grids[0] != grids[1] && grids[1] != grids[2] && grids[0] != grids[2]);
    }
}

#[test]
fn invalid_configuration_is_rejected_without_partial_world() {
    let original = config(Scenario::Valley, MapPreset::Valley, 5);
    let mut invalid = original.clone();
    invalid.width = 1;
    assert!(Simulation::configured_world(&invalid).is_err());
    invalid = original.clone();
    invalid.villages.pop();
    assert!(Simulation::configured_world(&invalid).is_err());
    invalid = original.clone();
    invalid.villages[0].count = 13;
    assert!(Simulation::configured_world(&invalid).is_err());
    invalid = original;
    invalid.villages[0].count = 0;
    assert!(Simulation::configured_world(&invalid).is_err());
}

#[test]
fn each_map_shape_has_native_resources_connected_camps_and_saveable_structures() {
    for scenario in [Scenario::Valley, Scenario::Civilization] {
        for (w, h) in [
            if scenario == Scenario::Valley {
                (64, 48)
            } else {
                (80, 64)
            },
            (128, 96),
            (256, 192),
        ] {
            for preset in [MapPreset::Plain, MapPreset::Valley, MapPreset::WoodedHills] {
                let mut cfg = config(scenario, preset, 777);
                cfg.width = w;
                cfg.height = h;
                let s = Simulation::configured_world(&cfg).unwrap();
                let tribes = s.tribes();
                let mut areas = [0usize; 3];
                let mut grid = Vec::new();
                for y in 0..h {
                    for x in 0..w {
                        let tile = s.tile_at(x, y).unwrap();
                        grid.push(tile.terrain);
                        match tile.terrain {
                            Terrain::Grassland => areas[0] += 1,
                            Terrain::Mountain => areas[1] += 1,
                            Terrain::Forest => areas[2] += 1,
                            _ => {}
                        }
                    }
                }
                assert!(match preset {
                    MapPreset::Plain => areas[0] > areas[2],
                    MapPreset::Valley => areas[1] > 0,
                    MapPreset::WoodedHills => areas[2] > areas[0],
                });
                for t in &tribes {
                    for r in [Resource::Food, Resource::Wood, Resource::Stone] {
                        assert!((t.y - 4..=t.y + 4).any(|y| (t.x - 4..=t.x + 4).any(|x| s
                            .tile_at(x, y)
                            .unwrap()
                            .deposit
                            .is_some_and(|d| d.resource == r))));
                    }
                    if scenario == Scenario::Civilization {
                        assert!(t
                            .economy
                            .placed
                            .iter()
                            .any(|p| p.building == Building::Warehouse
                                && p.width == 2
                                && p.height == 2));
                    }
                    let hub = &tribes[0];
                    assert!((hub.x.min(t.x)..=hub.x.max(t.x)).all(|x| s
                        .tile_at(x, hub.y)
                        .unwrap()
                        .terrain
                        != Terrain::River));
                    assert!((hub.y.min(t.y)..=hub.y.max(t.y)).all(|y| s
                        .tile_at(t.x, y)
                        .unwrap()
                        .terrain
                        != Terrain::River));
                }
                cfg.seed += 1;
                let next = Simulation::configured_world(&cfg).unwrap();
                assert!((0..h).any(|y| (0..w)
                    .any(|x| next.tile_at(x, y).unwrap().terrain != grid[(y * w + x) as usize])));
                let snap = s.snapshot();
                assert_eq!(snap.version, genesis_core::SNAPSHOT_VERSION);
                assert_eq!(
                    snap.terrain_generation,
                    genesis_core::TerrainGeneration::CoherentBiomesV2
                );
                assert_eq!(snap, Simulation::restore(snap.clone()).unwrap().snapshot());
            }
        }
    }
}
