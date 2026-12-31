//! Bounded, transient presentation events; never part of a save or AI input.
use genesis_core::{CombatEvent, Event, EventKind, POPULATION_LIMIT};
use std::collections::VecDeque;

const ACTION_TICKS: u64 = 4;
const FALL_TICKS: u64 = 14;

#[derive(Default)]
pub(crate) struct MotionHistory {
    contacts: VecDeque<Event>,
    deaths: VecDeque<Event>,
}

impl MotionHistory {
    pub(crate) fn clear(&mut self) {
        self.contacts.clear();
        self.deaths.clear();
    }

    pub(crate) fn record(&mut self, tick: u64, events: &[Event]) {
        for (queue, lifetime) in [
            (&mut self.contacts, ACTION_TICKS),
            (&mut self.deaths, FALL_TICKS),
        ] {
            queue.retain(|event| event.tick <= tick && tick - event.tick < lifetime);
        }
        for event in events {
            let (queue, lifetime) = match &event.kind {
                EventKind::Combat {
                    event: CombatEvent::Engaged { damage, .. },
                } if *damage > 0 => (&mut self.contacts, ACTION_TICKS),
                EventKind::Died { .. } => (&mut self.deaths, FALL_TICKS),
                _ => continue,
            };
            if event.tick > tick || tick - event.tick >= lifetime {
                continue;
            }
            queue.push_back(event.clone());
            while queue.len() > POPULATION_LIMIT * lifetime as usize {
                queue.pop_front();
            }
        }
    }

    pub(crate) fn events(&self) -> Vec<&Event> {
        self.contacts.iter().chain(self.deaths.iter()).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hit(tick: u64) -> Event {
        Event {
            tick,
            kind: EventKind::Combat {
                event: CombatEvent::Engaged {
                    attacker_id: 1,
                    defender_id: 2,
                    damage: 1,
                },
            },
        }
    }

    #[test]
    fn retains_contacts_despite_unrelated_events_and_expires() {
        let mut history = MotionHistory::default();
        history.record(100, &[hit(100)]);
        let noise = vec![
            Event {
                tick: 101,
                kind: EventKind::Moved { id: 1, x: 2, y: 3 }
            };
            5000
        ];
        history.record(101, &noise);
        assert_eq!(history.events(), vec![&hit(100)]);
        history.record(104, &[]);
        assert!(history.events().is_empty());
        history.record(105, &[hit(105)]);
        history.clear();
        assert!(history.events().is_empty());
    }

    #[test]
    fn bounded_under_burst() {
        let mut history = MotionHistory::default();
        history.record(
            10,
            &vec![hit(10); POPULATION_LIMIT * ACTION_TICKS as usize + 100],
        );
        assert_eq!(
            history.events().len(),
            POPULATION_LIMIT * ACTION_TICKS as usize
        );
    }
}
