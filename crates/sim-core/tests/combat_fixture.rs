use genesis_core::{
    CombatDuty, CombatEvent, Command, DeathCause, DiplomaticAction, DiplomaticKind, EditArea,
    EditOperation, EventKind, MapEdit, Rect, Simulation, Species, Terrain, POPULATION_LIMIT,
};

fn terrain(sim: &mut Simulation, area: EditArea, terrain: Terrain) {
    sim.edit(MapEdit {
        area,
        operation: EditOperation::SetTerrain(terrain),
    })
    .unwrap();
}

fn arena(sealed: bool, defender_health: u16) -> Simulation {
    let mut sim = Simulation::with_dimensions(0, 12, 4).unwrap();
    terrain(
        &mut sim,
        EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 11,
            y1: 3,
        }),
        Terrain::Grassland,
    );
    if sealed {
        for (x, y) in [(1, 1), (2, 0), (3, 1), (2, 2)] {
            terrain(
                &mut sim,
                EditArea::Brush { x, y, radius: 0 },
                Terrain::River,
            );
        }
    }
    for (x, species) in [(5, Species::Human), (8, Species::Elf)] {
        sim.queue(Command::FoundTribe {
            species,
            count: 2,
            x,
            y: 1,
        })
        .unwrap();
    }
    sim.step();
    let mut snapshot = sim.snapshot();
    assert_eq!(snapshot.entities.len(), 4);
    snapshot.tick = 3;
    for (index, r) in snapshot.entities.iter_mut().enumerate() {
        r.age_ticks = 101;
        r.reproduction_cooldown = 180;
        r.y = 1;
        r.x = if index == 2 && !sealed { 3 } else { 2 };
        r.combat_duty = if index <= 2 {
            CombatDuty::Guard
        } else {
            CombatDuty::Civilian
        };
    }
    snapshot.entities[2].health = defender_health;
    Simulation::restore(snapshot).unwrap()
}

fn command(sim: &mut Simulation, enabled: bool, kind: DiplomaticKind) {
    sim.queue(Command::SetCombatEnabled { enabled }).unwrap();
    sim.queue(Command::Diplomacy {
        action: DiplomaticAction {
            actor: 1,
            target: 2,
            kind,
        },
    })
    .unwrap();
}

#[test]
fn disabled_or_allied_combat_never_hurts_people() {
    for (enabled, relation) in [
        (false, DiplomaticKind::DeclareWar),
        (true, DiplomaticKind::Pact),
    ] {
        let mut sim = arena(true, 100);
        assert!(!sim.combat_enabled());
        command(&mut sim, enabled, relation);
        for _ in 0..15 {
            assert!(!sim.step().iter().any(|e| matches!(
                e.kind,
                EventKind::Combat {
                    event: CombatEvent::Engaged { .. }
                } | EventKind::Died {
                    cause: DeathCause::Combat,
                    ..
                }
            )));
        }
        assert!(sim.residents().iter().all(|r| r.health == 100));
    }
}

#[test]
fn close_hostile_contact_resolves_one_casualty_and_civilians_are_unchanged() {
    let mut sim = arena(true, 31);
    let map = sim.snapshot().edits;
    command(&mut sim, true, DiplomaticKind::DeclareWar);
    let first = sim.step();
    assert!(first.iter().any(|e| matches!(
        e.kind,
        EventKind::Combat {
            event: CombatEvent::Engaged { defender_id: 3, .. }
        }
    )));
    assert!(sim.residents().iter().any(|r| r.id == 3 && r.health == 11));
    let mut deaths = Vec::new();
    for _ in 0..16 {
        deaths.extend(sim.step().into_iter().filter_map(|e| match e.kind {
            EventKind::Died {
                id,
                cause: DeathCause::Combat,
            } => Some(id),
            _ => None,
        }));
    }
    assert_eq!(deaths, vec![3]);
    assert_eq!(sim.population(), 3);
    assert!(sim
        .residents()
        .iter()
        .any(|r| r.id == 4 && r.health == 100 && r.tribe_id == Some(2)));
    assert_eq!(sim.snapshot().edits, map);
}

#[test]
fn withdrawing_to_a_free_tile_avoids_contact_and_replays_after_save() {
    let mut sim = arena(false, 29);
    command(&mut sim, true, DiplomaticKind::DeclareWar);
    let first = sim.step();
    assert!(first.iter().any(|e| matches!(
        e.kind,
        EventKind::Combat {
            event: CombatEvent::Withdrew { resident_id: 3, .. }
        }
    )));
    assert!(sim.residents().iter().any(|r| r.id == 3 && r.health == 29));
    let json = serde_json::to_string(&sim.snapshot()).unwrap();
    let mut reopened = Simulation::restore(serde_json::from_str(&json).unwrap()).unwrap();
    assert!(reopened.combat_enabled());
    for _ in 0..60 {
        assert_eq!(sim.step(), reopened.step());
    }
    assert_eq!(sim.snapshot(), reopened.snapshot());
}

#[test]
fn a_roster_uses_the_same_residents_and_does_not_expand_population_limit() {
    let mut sim = Simulation::with_dimensions(0, 12, 4).unwrap();
    terrain(
        &mut sim,
        EditArea::Rectangle(Rect {
            x0: 0,
            y0: 0,
            x1: 11,
            y1: 3,
        }),
        Terrain::Grassland,
    );
    for x in 0..10 {
        sim.queue(Command::FoundTribe {
            species: Species::Human,
            count: 100,
            x,
            y: 1,
        })
        .unwrap();
    }
    sim.step();
    assert_eq!(sim.population(), POPULATION_LIMIT);
    let guards = sim
        .residents()
        .iter()
        .filter(|r| r.combat_duty == CombatDuty::Guard)
        .count();
    assert_eq!(guards, 20);
    sim.queue(Command::SetGuard {
        resident_id: 3,
        enabled: true,
    })
    .unwrap();
    sim.queue(Command::Spawn {
        species: Species::Human,
    })
    .unwrap();
    sim.step();
    assert_eq!(sim.population(), POPULATION_LIMIT);
    assert!(sim
        .residents()
        .iter()
        .any(|r| r.id == 3 && r.combat_duty == CombatDuty::Guard));
}
