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

#[test]
fn new_playable_scenarios_have_no_authored_food_crates() {
    for scenario in [Scenario::Valley, Scenario::Civilization] {
        for map in [MapPreset::Plain, MapPreset::Valley, MapPreset::WoodedHills] {
            for seed in [81, 427, 777] {
                let cfg = config(scenario, map, seed);
                let s = Simulation::configured_playable_world(&cfg).unwrap();
                assert!(s.richer_ecology_enabled());
                for y in 0..s.height() {
                    for x in 0..s.width() {
                        assert!(
                            s.tile_at(x, y)
                                .unwrap()
                                .deposit
                                .is_none_or(|d| d.resource != Resource::Food),
                            "{scenario:?}/{map:?}/{seed} finite food at {x},{y}"
                        );
                    }
                }
                for t in s.tribes() {
                    for r in [Resource::Wood, Resource::Stone] {
                        assert!((t.y - 4..=t.y + 4).any(|y| (t.x - 4..=t.x + 4).any(|x| s
                            .tile_at(x, y)
                            .unwrap()
                            .deposit
                            .is_some_and(|d| d.resource == r))));
                    }
                }
                assert_eq!(
                    s.snapshot(),
                    Simulation::configured_playable_world(&cfg)
                        .unwrap()
                        .snapshot()
                );
            }
        }
    }
}

#[test]
fn playable_scenarios_can_find_wild_food_and_survive_without_crates() {
    use genesis_core::{Commodity, EcologyKind, EconomyEvent, EventKind};
    use std::collections::{HashSet, VecDeque};
    for scenario in [Scenario::Valley, Scenario::Civilization] {
        for map in [MapPreset::Plain, MapPreset::Valley, MapPreset::WoodedHills] {
            for seed in [81, 427, 777] {
                let cfg = config(scenario, map, seed);
                let mut s = Simulation::configured_playable_world(&cfg).unwrap();
                let initial = s.population();
                for tribe in s.tribes() {
                    let mut seen = HashSet::new();
                    let mut queue = VecDeque::from([(tribe.x, tribe.y, 0)]);
                    let mut fruit = 0;
                    let mut nearest = 17;
                    while let Some((x, y, distance)) = queue.pop_front() {
                        if distance > 16
                            || !seen.insert((x, y))
                            || s.tile_at(x, y).is_none_or(|t| t.terrain == Terrain::River)
                        {
                            continue;
                        }
                        if s.ecology_at(x, y)
                            .is_some_and(|v| v.kind == EcologyKind::Fruit && v.available > 0)
                        {
                            fruit += 1;
                            nearest = nearest.min(distance);
                        }
                        for (dx, dy) in [(-1i32, 0), (1, 0), (0, -1), (0, 1)] {
                            if let (Some(nx), Some(ny)) =
                                (x.checked_add_signed(dx), y.checked_add_signed(dy))
                            {
                                queue.push_back((nx, ny, distance + 1));
                            }
                        }
                    }
                    eprintln!("PLAYABLE_NEAR {scenario:?}/{map:?}/{seed} tribe={} distance={nearest} sources={fruit}",tribe.id);
                    assert!(
                        fruit > 0,
                        "{scenario:?}/{map:?}/{seed} tribe {} lacks reachable nearby wild fruit within 16 passable steps",
                        tribe.id
                    );
                }
                let mut food = 0u64;
                let mut alive200 = 0;
                for tick in 1..=600 {
                    for event in s.step() {
                        match event.kind {
                            EventKind::Gathered {
                                resource: Resource::Food,
                                amount,
                                ..
                            }
                            | EventKind::Economy {
                                event:
                                    EconomyEvent::Harvested {
                                        resource: Commodity::Food,
                                        amount,
                                        ..
                                    },
                            } => food += u64::from(amount),
                            _ => {}
                        }
                    }
                    if tick == 200 {
                        alive200 = s.population();
                    }
                }
                eprintln!("PLAYABLE_WILD {scenario:?}/{map:?}/{seed} initial={initial} alive200={alive200} alive600={} wild_food={food}",s.population());
                assert!(
                    food > 0 && alive200 > initial / 2 && s.population() > 0,
                    "early survival without authored food is broken"
                );
            }
        }
    }
}
