//! Local single-player modes. Switching mode is a local UI action; this
//! capability table is not a network authentication/authorization boundary.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Role {
    Observer,
    Editor,
    God,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Capability {
    EditMap,
    SpawnResidents,
    ManageTribes,
    ManageWorld,
    ControlTime,
    LoadWorld,
}

impl Role {
    pub const fn allows(self, capability: Capability) -> bool {
        matches!(
            (self, capability),
            (_, Capability::LoadWorld)
                | (Self::Editor, Capability::EditMap | Capability::ManageWorld)
                | (Self::Observer, Capability::ControlTime)
                | (
                    Self::God,
                    Capability::SpawnResidents
                        | Capability::ManageTribes
                        | Capability::ManageWorld
                        | Capability::ControlTime
                )
        )
    }
}
