use crate::{AgentId, ScheduleError};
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
