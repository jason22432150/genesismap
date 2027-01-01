use crate::{
    directed_choice, directed_social_choice, AgentId, Observation, ScheduleError, DIRECTED_CHOICES,
    DIRECTED_SOCIAL_CHOICES,
};
use genesis_core::{
    Building, CivilizationChoice, CrisisChoice, GranaryChoice, ModelAction, NationPolicy,
    SocialChoice,
};
use serde::{Deserialize, Serialize};

pub const MAX_RESPONSE_BYTES: usize = 1_024;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Proposal {
    Social { choice: SocialChoice },
    Civilization { choice: CivilizationChoice },
    Granary { choice: GranaryChoice },
    Crisis { choice: CrisisChoice },
    Wait,
    Rest {},
    Build { building: Building },
    Craft { batches: u16 },
    SetPolicy { policy: NationPolicy },
}

impl Proposal {
    pub fn wire_json(&self) -> serde_json::Value {
        let mut wire = serde_json::to_value(self).expect("closed proposal");
        let object = wire.as_object_mut().expect("proposal object");
        let action = object.remove("kind").expect("kind");
        object.insert("action".into(), action);
        wire
    }

    pub fn parse(json: &str) -> Result<Self, ScheduleError> {
        if json.len() > MAX_RESPONSE_BYTES {
            return Err(ScheduleError::InvalidProposal);
        }
        // Empty struct variants, rather than unit variants, force Serde to reject extra fields.
        #[derive(Deserialize)]
        #[serde(tag = "action", rename_all = "snake_case", deny_unknown_fields)]
        enum Strict {
            Social { choice: SocialChoice },
            Civilization { choice: CivilizationChoice },
            Granary { choice: GranaryChoice },
            Crisis { choice: CrisisChoice },
            Wait {},
            Rest {},
            Build { building: Building },
            Craft { batches: u16 },
            SetPolicy { policy: NationPolicy },
        }
        let wire =
            serde_json::from_str::<Strict>(json).map_err(|_| ScheduleError::InvalidProposal)?;
        Ok(match wire {
            Strict::Social { choice } => Self::Social { choice },
            Strict::Civilization { choice } => Self::Civilization { choice },
            Strict::Granary { choice } => Self::Granary { choice },
            Strict::Crisis { choice } => Self::Crisis { choice },
            Strict::Wait {} => Self::Wait,
            Strict::Rest {} => Self::Rest {},
            // Repeatable explicit plots are selected by native local policy
            // or the player, not by the legacy provider action.
            Strict::Build {
                building: Building::Residence,
            } => return Err(ScheduleError::InvalidProposal),
            Strict::Build { building } => Self::Build { building },
            Strict::Craft { batches } if (1..=4).contains(&batches) => Self::Craft { batches },
            Strict::Craft { .. } => return Err(ScheduleError::InvalidProposal),
            Strict::SetPolicy { policy } => Self::SetPolicy { policy },
        })
    }

    /// Exact closed candidate list for the current host-owned observation.
    pub(crate) fn available(
        world: &genesis_core::Simulation,
        actor: AgentId,
        observation: &Observation,
        directed_targets: Option<[Option<u64>; DIRECTED_CHOICES.len()]>,
        social_targets: Option<[Option<u64>; DIRECTED_SOCIAL_CHOICES.len()]>,
    ) -> Vec<Self> {
        let mut candidates = vec![Self::Wait];
        if observation.in_valley_crisis() {
            candidates.extend(
                [CrisisChoice::Abstain, CrisisChoice::Raid].map(|choice| Self::Crisis { choice }),
            );
        } else if observation.in_valley() {
            candidates.extend(
                [
                    GranaryChoice::Keep,
                    GranaryChoice::Share,
                    GranaryChoice::Reciprocate,
                ]
                .map(|choice| Self::Granary { choice }),
            );
        } else {
            match actor {
                AgentId::Resident(_) => {
                    candidates.push(Self::Rest {});
                    candidates.extend(
                        [
                            SocialChoice::Befriend,
                            SocialChoice::Betray,
                            SocialChoice::Court,
                            SocialChoice::Care,
                            SocialChoice::Guard,
                            SocialChoice::Flee,
                        ]
                        .map(|choice| Self::Social { choice }),
                    );
                }
                AgentId::Tribe(_) => {
                    candidates.extend(
                        [
                            Building::Settlement,
                            Building::Warehouse,
                            Building::Workshop,
                        ]
                        .map(|building| Self::Build { building }),
                    );
                    candidates.extend((1..=4).map(|batches| Self::Craft { batches }));
                    candidates.extend(
                        [
                            NationPolicy::Subsistence,
                            NationPolicy::Craft,
                            NationPolicy::Territorial,
                        ]
                        .map(|policy| Self::SetPolicy { policy }),
                    );
                    candidates.extend(
                        [
                            CivilizationChoice::Trade,
                            CivilizationChoice::Pact,
                            CivilizationChoice::Betray,
                            CivilizationChoice::Peace,
                            CivilizationChoice::Faith,
                            CivilizationChoice::FoundNation,
                            CivilizationChoice::DeclareWar,
                            CivilizationChoice::Defend,
                            CivilizationChoice::Withdraw,
                            CivilizationChoice::FoodDispute,
                        ]
                        .map(|choice| Self::Civilization { choice }),
                    );
                }
            }
        }
        candidates.retain(|proposal| {
            if let (Some(targets), Some((_, index))) =
                (social_targets, directed_social_choice(*proposal))
            {
                return targets[index].is_some();
            }
            if let (Some(targets), Some((_, index))) =
                (directed_targets, directed_choice(*proposal))
            {
                // Same current native exact candidate captured for dispatch.
                return targets[index].is_some();
            }
            let native = match (*proposal, actor) {
                (Self::Wait, _) => return true,
                (
                    Self::Civilization {
                        choice: CivilizationChoice::FoodDispute,
                    },
                    AgentId::Tribe(tribe_id),
                ) => observation
                    .dispute_target()
                    .map(|expected_target| ModelAction::FoodDispute {
                        tribe_id,
                        expected_target,
                    }),
                (Self::Crisis { choice }, AgentId::Tribe(tribe_id)) => match observation {
                    Observation::Tribe {
                        valley: Some(old), ..
                    } => Some(ModelAction::Crisis {
                        tribe_id,
                        round: old.round,
                        choice,
                    }),
                    _ => None,
                },
                _ => proposal.command(actor).ok().flatten(),
            };
            native.is_some_and(|action| world.model_action_is_available(&action))
        });
        candidates
    }

    pub(crate) fn command(self, actor: AgentId) -> Result<Option<ModelAction>, ScheduleError> {
        let action = match (actor, self) {
            (AgentId::Resident(resident_id), Self::Social { choice }) => ModelAction::Social {
                resident_id,
                choice,
            },
            (AgentId::Tribe(tribe_id), Self::Civilization { choice }) => {
                ModelAction::Civilization { tribe_id, choice }
            }
            (AgentId::Tribe(tribe_id), Self::Granary { choice }) => {
                ModelAction::Granary { tribe_id, choice }
            }
            (_, Self::Wait) => return Ok(None),
            (AgentId::Resident(id), Self::Rest {}) => {
                return Ok(Some(ModelAction::Rest { resident_id: id }))
            }
            (AgentId::Tribe(tribe_id), Self::Build { building })
                if building != Building::Residence =>
            {
                ModelAction::Build { tribe_id, building }
            }
            (AgentId::Tribe(tribe_id), Self::Craft { batches }) => {
                ModelAction::Craft { tribe_id, batches }
            }
            (AgentId::Tribe(tribe_id), Self::SetPolicy { policy }) => {
                ModelAction::SetPolicy { tribe_id, policy }
            }
            _ => return Err(ScheduleError::Unauthorized),
        };
        Ok(Some(action))
    }
}
