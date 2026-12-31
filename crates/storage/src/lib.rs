//! A local, versioned GenesisMap SQLite save. This layer knows about slots,
//! not game rules. The caller must validate a loaded snapshot with sim-core.
//! Keep the SQLite file on a local filesystem; both generations are in the
//! same file, so this is crash protection, not an off-device backup.

use rusqlite::{Connection, OpenFlags, OptionalExtension, TransactionBehavior};
use std::{error, fmt, path::Path, time::Duration};

const APP_ID: i64 = 0x474D4150; // GMAP
const SCHEMA_VERSION: i64 = 1;
/// Storage safety bound (UTF-8 bytes), not a world-size limit.
pub const MAX_SNAPSHOT_BYTES: usize = 64 * 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Slot {
    Current,
    Previous,
}

impl Slot {
    fn id(self) -> i64 {
        match self {
            Self::Current => 0,
            Self::Previous => 1,
        }
    }
}

#[derive(Debug)]
pub enum Error {
    Sqlite(rusqlite::Error),
    NotGenesisMap,
    UnsupportedSchema(i64),
    InvalidSnapshot,
    TooLarge,
    MissingSlot(Slot),
    UnsafeJournal,
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Sqlite(e) => write!(f, "SQLite: {e}"),
            Self::NotGenesisMap => f.write_str("not a GenesisMap save"),
            Self::UnsupportedSchema(v) => write!(f, "unsupported storage schema {v}"),
            Self::InvalidSnapshot => f.write_str("snapshot must be a JSON object"),
            Self::TooLarge => f.write_str("snapshot exceeds storage size limit"),
            Self::MissingSlot(s) => write!(f, "no snapshot in {s:?} slot"),
            Self::UnsafeJournal => f.write_str("unsupported SQLite journal mode"),
        }
    }
}

impl error::Error for Error {
    fn source(&self) -> Option<&(dyn error::Error + 'static)> {
        match self {
            Self::Sqlite(e) => Some(e),
            _ => None,
        }
    }
}

impl From<rusqlite::Error> for Error {
    fn from(value: rusqlite::Error) -> Self {
        Self::Sqlite(value)
    }
}

type Result<T> = std::result::Result<T, Error>;

fn validate(payload: &str) -> Result<()> {
    if payload.len() > MAX_SNAPSHOT_BYTES {
        return Err(Error::TooLarge);
    }
    // Do not build a second, arbitrarily large tree solely to validate JSON.
    let starts_object = payload
        .bytes()
        .find(|b| !matches!(b, b' ' | b'\n' | b'\r' | b'\t'))
        == Some(b'{');
    if !starts_object || serde_json::from_str::<serde::de::IgnoredAny>(payload).is_err() {
        return Err(Error::InvalidSnapshot);
    }
    Ok(())
}

fn prepare(conn: &Connection) -> Result<()> {
    conn.busy_timeout(Duration::from_secs(5))?;
    conn.pragma_update(None, "trusted_schema", false)?;
    Ok(())
}

// Called under a transaction; do not adopt someone else's user_version=0 DB.
fn check_schema(conn: &Connection, allow_init: bool) -> Result<()> {
    let id: i64 = conn.pragma_query_value(None, "application_id", |r| r.get(0))?;
    let version: i64 = conn.pragma_query_value(None, "user_version", |r| r.get(0))?;
    if allow_init && id == 0 && version == 0 {
        let empty: bool =
            conn.query_row("SELECT NOT EXISTS(SELECT 1 FROM sqlite_schema)", [], |r| {
                r.get(0)
            })?;
        if empty {
            conn.execute_batch(
                "CREATE TABLE snapshots (
                    slot INTEGER PRIMARY KEY CHECK (slot IN (0,1)),
                    payload TEXT NOT NULL
                ) STRICT;",
            )?;
            conn.pragma_update(None, "application_id", APP_ID)?;
            conn.pragma_update(None, "user_version", SCHEMA_VERSION)?;
            return Ok(());
        }
    }
    if id != APP_ID {
        return Err(Error::NotGenesisMap);
    }
    if version != SCHEMA_VERSION {
        return Err(Error::UnsupportedSchema(version));
    }
    // v1 contains one table and no views, triggers, or application indexes.
    let valid: bool = conn.query_row(
        "SELECT count(*)=1 AND count(CASE WHEN name='snapshots' AND type='table' THEN 1 END)=1
         FROM sqlite_schema WHERE name NOT GLOB 'sqlite_*'",
        [],
        |r| r.get(0),
    )?;
    if !valid {
        return Err(Error::NotGenesisMap);
    }
    Ok(())
}

fn read_slot(conn: &Connection, slot: Slot) -> Result<String> {
    // Avoid materializing an oversized text in Rust. Use a BLOB length to
    // count UTF-8 bytes, not Unicode codepoints.
    let record: Option<Option<String>> = conn
        .query_row(
            "SELECT CASE WHEN length(CAST(payload AS BLOB)) <= ?2 THEN payload END
             FROM snapshots WHERE slot=?1",
            (slot.id(), MAX_SNAPSHOT_BYTES as i64),
            |r| r.get(0),
        )
        .optional()?;
    let payload = record
        .ok_or(Error::MissingSlot(slot))?
        .ok_or(Error::TooLarge)?;
    validate(&payload)?;
    Ok(payload)
}

/// Commit the new current generation and rotate current → previous atomically.
/// A previous slot is absent until the second successful save. The parent
/// directory must already exist. Refuses unrelated and future-version stores.
pub fn save(path: impl AsRef<Path>, snapshot: &str) -> Result<()> {
    save_with(path.as_ref(), snapshot, |_| Ok(()))
}

fn save_with(
    path: &Path,
    snapshot: &str,
    before_commit: impl FnOnce(&Connection) -> Result<()>,
) -> Result<()> {
    validate(snapshot)?;
    // Do not interpret file: names as SQLite URI options.
    let mut conn = Connection::open_with_flags(
        path,
        OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_CREATE,
    )?;
    prepare(&conn)?;
    conn.pragma_update(None, "synchronous", "FULL")?;
    let mode: String = conn.pragma_query_value(None, "journal_mode", |r| r.get(0))?;
    if !matches!(mode.as_str(), "delete" | "truncate" | "persist" | "wal") {
        return Err(Error::UnsafeJournal);
    }
    let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
    check_schema(&tx, true)?;
    // Never displace the backup with a corrupt current snapshot.
    match read_slot(&tx, Slot::Current) {
        Ok(_) => {
            tx.execute(
                "INSERT OR REPLACE INTO snapshots(slot,payload) SELECT 1,payload FROM snapshots WHERE slot=0",
                [],
            )?;
        }
        Err(Error::MissingSlot(_)) => {}
        Err(e) => return Err(e),
    }
    tx.execute(
        "INSERT OR REPLACE INTO snapshots(slot,payload) VALUES(0,?1)",
        [snapshot],
    )?;
    before_commit(&tx)?;
    tx.commit()?;
    Ok(())
}

/// Open an existing save. Missing files are never created. A write-capable
/// handle, when available, lets SQLite recover a hot rollback journal after
/// interruption. In normal reads no SQL write is issued.
pub fn load(path: impl AsRef<Path>, slot: Slot) -> Result<String> {
    let p = path.as_ref();
    let conn = Connection::open_with_flags(p, OpenFlags::SQLITE_OPEN_READ_WRITE)
        .or_else(|_| Connection::open_with_flags(p, OpenFlags::SQLITE_OPEN_READ_ONLY))?;
    load_from_connection(conn, slot)
}

/// The save browser must never open an archive for writes or create a file.
pub fn load_readonly(path: impl AsRef<Path>, slot: Slot) -> Result<String> {
    let conn = Connection::open_with_flags(path.as_ref(), OpenFlags::SQLITE_OPEN_READ_ONLY)?;
    load_from_connection(conn, slot)
}

fn load_from_connection(mut conn: Connection, slot: Slot) -> Result<String> {
    prepare(&conn)?;
    let tx = conn.transaction()?;
    check_schema(&tx, false)?;
    let result = read_slot(&tx, slot)?;
    tx.commit()?;
    Ok(result)
}

#[cfg(test)]
mod tests;
