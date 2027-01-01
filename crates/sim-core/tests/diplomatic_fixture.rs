use genesis_core::{
    CombatDuty, Command, DiplomaticAction, DiplomaticEvent, DiplomaticKind, DiplomaticOrigin,
    DiplomaticRejection, EditArea, EditOperation, Event, EventKind, MapEdit, ModelAction, Nation,
    NationPolicy, RelationStatus, Simulation, Snapshot, Species, Terrain, Territory, TribeAction,
    DIPLOMACY_COOLDOWN,
};

fn fixture() -> Simulation {
    let mut sim = Simulation::with_terrain_generation(
        17,
        8,
        4,
        genesis_core::TerrainGeneration::LegacyPatchesV1,
    )
    .unwrap();
    sim.edit(MapEdit {
        area: EditArea::Rectangle(genesis_core::Rect {
            x0: 0,
            y0: 0,
            x1: 7,
            y1: 3,
        }),
        operation: EditOperation::SetTerrain(Terrain::Grassland),
    })
    .unwrap();
    for x in [1, 5] {
        sim.queue(Command::FoundTribe {
            species: Species::Human,
            count: 2,
            x,
            y: 1,
        })
        .unwrap();
    }
    sim.step();
    sim
}
fn dispatch(
    sim: &mut Simulation,
    actor: u64,
    target: u64,
    kind: DiplomaticKind,
) -> DiplomaticEvent {
    sim.queue(Command::Diplomacy {
        action: DiplomaticAction {
            actor,
            target,
            kind,
        },
    })
    .unwrap();
    sim.step()
        .into_iter()
        .find_map(|Event { kind, .. }| match kind {
            EventKind::Diplomacy { event } => Some(event),
            _ => None,
        })
        .unwrap()
}
fn advance_until(sim: &mut Simulation, to: u64) -> Vec<Event> {
    let mut events = Vec::new();
    while sim.tick() < to {
        events.extend(sim.step());
    }
    events
}
#[test]
fn accepted_transitions_normalize_pairs_and_reject_spam() {
    let mut sim = fixture();
    assert_eq!(sim.relation_status(1, 2), RelationStatus::Neutral);
    let until = sim.tick() + 1 + DIPLOMACY_COOLDOWN;
    assert!(
        matches!(dispatch(&mut sim,2,1,DiplomaticKind::Pact),DiplomaticEvent::Changed{
        from:RelationStatus::Neutral,to:RelationStatus::Allied,origin:DiplomaticOrigin::Manual,cooldown_until,..} if cooldown_until==until)
    );
    assert_eq!(
        sim.relations()
            .iter()
            .map(|r| (r.a, r.b))
            .collect::<Vec<_>>(),
        [(1, 2)]
    );
    assert_eq!(sim.relation_status(2, 1), RelationStatus::Allied);
    let next = sim.relations().clone();
    assert!(matches!(
        dispatch(&mut sim, 1, 2, DiplomaticKind::Betray),
        DiplomaticEvent::Rejected {
            reason: DiplomaticRejection::Cooldown,
            ..
        }
    ));
    assert_eq!(sim.relations(), next);
    advance_until(&mut sim, until - 1);
    assert!(matches!(
        dispatch(&mut sim, 1, 2, DiplomaticKind::Betray),
        DiplomaticEvent::Changed {
            from: RelationStatus::Allied,
            to: RelationStatus::Hostile,
            ..
        }
    ));
    let until = sim.relations()[0].cooldown_until;
    advance_until(&mut sim, until - 1);
    assert!(matches!(
        dispatch(&mut sim, 2, 1, DiplomaticKind::Peace),
        DiplomaticEvent::Changed {
            to: RelationStatus::Neutral,
            ..
        }
    ));
    assert_eq!(sim.relation_status(1, 2), RelationStatus::Neutral);
}

#[test]
fn invalid_sides_and_invalid_transition_are_rejected_without_relationship_change() {
    let mut sim = fixture();
    for (actor, target, kind, expected) in [
        (1, 1, DiplomaticKind::Pact, DiplomaticRejection::SameTribe),
        (
            1,
            99,
            DiplomaticKind::Pact,
            DiplomaticRejection::UnknownTribe,
        ),
        (
            1,
            2,
            DiplomaticKind::Peace,
            DiplomaticRejection::InvalidTransition,
        ),
        (
            1,
            2,
            DiplomaticKind::Betray,
            DiplomaticRejection::InvalidTransition,
        ),
    ] {
        assert!(
            matches!(dispatch(&mut sim,actor,target,kind),DiplomaticEvent::Rejected{reason,..}if reason==expected)
        );
        assert!(sim.relations().is_empty());
    }
    let mut snap = sim.snapshot();
    snap.entities.retain(|r| r.tribe_id != Some(2));
    let mut sim = Simulation::restore(snap).unwrap();
    assert!(matches!(
        dispatch(&mut sim, 1, 2, DiplomaticKind::DeclareWar),
        DiplomaticEvent::Rejected {
            reason: DiplomaticRejection::Extinct,
            ..
        }
    ));
}

#[test]
fn local_nation_policies_are_deterministic_and_respect_pair_cooldown() {
    let mut initial = fixture().snapshot();
    for tribe in &mut initial.tribes {
        tribe.economy.settlement = true;
        tribe.economy.warehouse = true;
        tribe.economy.stock.food = tribe.economy.capacity();
        tribe.economy.nation = Some(Nation {
            policy: NationPolicy::Subsistence,
            territory: Territory {
                min_x: tribe.x - 1,
                max_x: tribe.x + 1,
                min_y: 0,
                max_y: 2,
            },
        });
    }
    let mut sim = Simulation::restore(initial).unwrap();
    let opening = advance_until(&mut sim, 40);
    assert!(opening
        .iter()
        .any(|e| matches!(e.kind, EventKind::DiplomaticIntentOpened { .. })));
    assert_eq!(sim.relation_status(1, 2), RelationStatus::Neutral);
    let first = advance_until(&mut sim, 55);
    assert!(first.iter().any(|e| matches!(
        e.kind,
        EventKind::Diplomacy {
            event: DiplomaticEvent::Changed {
                origin: DiplomaticOrigin::LocalRules,
                to: RelationStatus::Allied,
                ..
            }
        }
    )));
    let snapshot = sim.snapshot();
    let mut reopened = Simulation::restore(
        serde_json::from_str(&serde_json::to_string(&snapshot).unwrap()).unwrap(),
    )
    .unwrap();
    for world in [&mut sim, &mut reopened] {
        world
            .queue(Command::TribeAction {
                action: TribeAction::SetPolicy {
                    tribe_id: 1,
                    policy: NationPolicy::Territorial,
                },
            })
            .unwrap();
    }
    let until_open = advance_until(&mut sim, 120);
    assert_eq!(advance_until(&mut reopened, 120), until_open);
    assert_eq!(sim.relation_status(1, 2), RelationStatus::Allied);
    let elapsed = advance_until(&mut sim, 135);
    assert_eq!(advance_until(&mut reopened, 135), elapsed);
    let diplomacy: Vec<_> = elapsed
        .iter()
        .filter_map(|e| match e.kind {
            EventKind::Diplomacy { event } => Some((e.tick, event)),
            _ => None,
        })
        .collect();
    assert!(matches!(
        diplomacy.as_slice(),
        [(
            135,
            DiplomaticEvent::Changed {
                origin: DiplomaticOrigin::LocalRules,
                from: RelationStatus::Allied,
                to: RelationStatus::Hostile,
                ..
            }
        )]
    ));
    assert_eq!(sim.snapshot(), reopened.snapshot());
}

#[test]
fn invalid_or_dup_pair_state_is_rejected_at_restore() {
    let mut sim = fixture();
    dispatch(&mut sim, 1, 2, DiplomaticKind::DeclareWar);
    let valid = sim.snapshot();
    for mutation in [
        (|s: &mut Snapshot| s.relations[0].a = 2) as fn(&mut Snapshot),
        |s| s.relations[0].b = 999,
        |s| s.relations[0].cooldown_until = u64::MAX,
        |s| s.relations.push(s.relations[0]),
    ] {
        let mut corrupted = valid.clone();
        mutation(&mut corrupted);
        assert!(Simulation::restore(corrupted).is_err());
    }
}

#[test]
fn v5_pending_model_commit_survives_migration_without_enabling_combat() {
    let mut original = fixture();
    original
        .queue(Command::ModelProposal {
            serial: 23,
            action: ModelAction::Rest { resident_id: 1 },
        })
        .unwrap();
    let mut old = serde_json::to_value(original.snapshot()).unwrap();
    old["version"] = serde_json::json!(5);
    for resident in old["entities"].as_array_mut().unwrap() {
        resident.as_object_mut().unwrap().remove("food_knowledge");
    }
    old.as_object_mut().unwrap().remove("ecology");
    old.as_object_mut().unwrap().remove("relations");
    old.as_object_mut().unwrap().remove("combat_enabled");
    old.as_object_mut().unwrap().remove("terrain_generation");
    for resident in old["entities"].as_array_mut().unwrap() {
        resident.as_object_mut().unwrap().remove("combat_duty");
    }
    let mut current = Simulation::restore(serde_json::from_value(old).unwrap()).unwrap();
    assert!(!current.combat_enabled());
    assert!(current
        .residents()
        .iter()
        .all(|r| r.combat_duty == CombatDuty::Civilian));
    assert_eq!(current.highest_pending_model_serial(), 23);
    assert!(current
        .step()
        .iter()
        .any(|e| matches!(e.kind, EventKind::ModelResolved { serial: 23, .. })));
}
