use rusqlite::{params, Connection, OptionalExtension, TransactionBehavior};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, HashSet},
    path::Path,
};
use url::Url;
use uuid::Uuid;

pub type Result<T> = std::result::Result<T, String>;
fn db_error(_: rusqlite::Error) -> String {
    "Could not access the local profile database.".into()
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Item {
    pub id: Uuid,
    pub kind: String,
    pub label: String,
    pub target: String,
    pub reuse: String,
    pub layout: String,
    #[serde(default)]
    pub frames: BTreeMap<String, [f64; 5]>,
    #[serde(default)]
    pub browser: Option<Browser>,
}
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Browser {
    pub urls: Vec<String>,
    pub tracking: String,
    #[serde(default)]
    pub source: Option<Uuid>,
    #[serde(default)]
    pub empty: bool,
}

pub fn web_url(t: &str) -> bool {
    t.len() <= 4096
        && !t.chars().any(char::is_control)
        && t.trim() == t
        && Url::parse(t).is_ok_and(|u| {
            matches!(u.scheme(), "https" | "http")
                && u.username().is_empty()
                && u.password().is_none()
                && u.host_str().is_some()
        })
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(deny_unknown_fields)]
pub struct Profile {
    pub id: Uuid,
    pub name: String,
    pub desktop: bool,
    pub days: Option<u32>,
    pub items: Vec<Item>,
}

#[derive(Debug, Serialize)]
pub struct Session {
    pub revision: i64,
    pub time: i64,
    pub source: String,
    pub items: Vec<Item>,
}

#[derive(Debug, Serialize)]
pub struct Record {
    pub setup: Profile,
    pub current: Session,
}

fn valid_item(item: &Item) -> bool {
    let t = item.target.trim();
    if item.frames.len() > 50
        || item.frames.iter().any(|(k, v)| {
            k.len() > 512
                || k.is_empty()
                || !k.chars().all(|c| c.is_ascii_digit() || "x@,|-".contains(c))
                || v.iter().any(|n| !n.is_finite() || n.abs() > 32.0)
                || v[0] < 0.0
                || v[0].fract() != 0.0
                || v[3] <= 0.0
                || v[4] <= 0.0
        })
    {
        return false;
    }
    if let Some(b) = &item.browser {
        if item.kind != "chrome"
            || b.urls.len() > 100
            || b.urls.iter().any(|u| !web_url(u))
            || !["group", "window", "fixed"].contains(&b.tracking.as_str())
            || (b.empty && !b.urls.is_empty())
        {
            return false;
        }
    }
    if item.label.trim().is_empty()
        || item.label.len() > 240
        || t.is_empty()
        || t.len() > 4096
        || item.target.chars().any(char::is_control)
        || !["ask", "leave", "move"].contains(&item.reuse.as_str())
        || ![
            "auto",
            "left",
            "right",
            "topLeft",
            "bottomLeft",
            "topRight",
            "bottomRight",
            "full",
        ]
        .contains(&item.layout.as_str())
    {
        return false;
    }
    match item.kind.as_str() {
        "codex" => t
            .strip_prefix("codex://threads/")
            .is_some_and(|raw| raw.len() == 36 && Uuid::parse_str(raw).is_ok()),
        "url" => web_url(&item.target),
        "app" | "file" | "folder" | "chrome" | "note" | "workspace" => true,
        _ => false,
    }
}

pub fn validate(items: &[Item]) -> Result<()> {
    if encode(items)?.len() > 3_000_000 {
        return Err("This workspace exceeds the 3 MB limit.".into());
    }
    let mut ids = HashSet::new();
    if items.is_empty() || items.len() > 100 {
        return Err("Choose between 1 and 100 windows.".into());
    }
    for (i, item) in items.iter().enumerate() {
        if !ids.insert(item.id) || !valid_item(item) {
            return Err(format!(
                "Check the label, reference and placement for window {}.",
                i + 1
            ));
        }
    }
    Ok(())
}

pub fn open(path: &Path) -> Result<Connection> {
    let conn = Connection::open(path).map_err(db_error)?;
    conn.execute_batch(
        "PRAGMA foreign_keys=ON;
      PRAGMA synchronous=FULL;
      CREATE TABLE IF NOT EXISTS profiles (id TEXT PRIMARY KEY, setup TEXT NOT NULL);
      CREATE TABLE IF NOT EXISTS sessions (
        revision INTEGER PRIMARY KEY AUTOINCREMENT,
        profile TEXT NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
        time INTEGER NOT NULL, superseded INTEGER, source TEXT NOT NULL, items TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS by_profile ON sessions(profile,revision DESC);",
    )
    .map_err(db_error)?;
    Ok(conn)
}
fn encode<T: Serialize + ?Sized>(value: &T) -> Result<String> {
    serde_json::to_string(value).map_err(|_| "Invalid record.".to_string())
}
fn decode<T: serde::de::DeserializeOwned>(value: String) -> Result<T> {
    serde_json::from_str(&value)
        .map_err(|_| "Unreadable local record. No changes made.".to_string())
}
pub fn setup(conn: &Connection, id: Uuid) -> Result<Option<Profile>> {
    conn.query_row(
        "SELECT setup FROM profiles WHERE id=?1",
        [id.to_string()],
        |r| r.get(0),
    )
    .optional()
    .map_err(db_error)?
    .map(decode)
    .transpose()
}

pub fn sessions(conn: &Connection, id: Uuid, limit: i64) -> Result<Vec<Session>> {
    let mut stmt=conn.prepare("SELECT revision,time,source,items FROM sessions WHERE profile=?1 ORDER BY revision DESC LIMIT ?2").map_err(db_error)?;
    let mut rows = stmt
        .query(params![id.to_string(), limit])
        .map_err(db_error)?;
    let mut result = vec![];
    while let Some(row) = rows.next().map_err(db_error)? {
        result.push(Session {
            revision: row.get(0).map_err(db_error)?,
            time: row.get(1).map_err(db_error)?,
            source: row.get(2).map_err(db_error)?,
            items: decode(row.get(3).map_err(db_error)?)?,
        });
    }
    Ok(result)
}
pub fn list(conn: &Connection) -> Result<Vec<Record>> {
    let mut stmt = conn
        .prepare("SELECT setup FROM profiles ORDER BY rowid")
        .map_err(db_error)?;
    let mut records = vec![];
    let mut rows = stmt.query([]).map_err(db_error)?;
    while let Some(row) = rows.next().map_err(db_error)? {
        let setup: Profile = decode(row.get(0).map_err(db_error)?)?;
        let current = sessions(conn, setup.id, 1)?
            .pop()
            .ok_or("Missing current session.")?;
        records.push(Record { setup, current });
    }
    Ok(records)
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "camelCase", deny_unknown_fields)]
pub enum Edit {
    Save { setup: Profile },
    Session { items: Vec<Item> },
    Restore { revision: i64 },
    Reset,
}

pub fn prune(conn: &Connection, now: i64) -> Result<()> {
    for record in list(conn)? {
        if let Some(days) = record.setup.days {
            conn.execute(
                "DELETE FROM sessions WHERE profile=?1 AND superseded<?2 AND revision<>?3",
                params![
                    record.setup.id.to_string(),
                    now - i64::from(days) * 86400,
                    record.current.revision
                ],
            )
            .map_err(db_error)?;
        }
    }
    Ok(())
}
pub fn apply(conn: &mut Connection, id: Uuid, expected: i64, edit: Edit, now: i64) -> Result<()> {
    let tx = conn
        .transaction_with_behavior(TransactionBehavior::Immediate)
        .map_err(db_error)?;
    let old = setup(&tx, id)?;
    let latest = sessions(&tx, id, 1)?.pop();
    if expected != latest.as_ref().map_or(0, |s| s.revision) {
        return Err("This profile has changed. Refresh before saving.".into());
    }
    let (source, items) = match edit {
        Edit::Save { mut setup } => {
            setup.name = setup.name.trim().to_owned();
            if setup.id != id
                || setup.name.is_empty()
                || setup.name.len() > 160
                || setup.days.is_some_and(|d| !(1..=36500).contains(&d))
            {
                return Err("Check the profile name and history period.".into());
            }
            validate(&setup.items)?;
            let mut merged = setup.items.clone();
            // A settings edit must not erase later work in an unchanged window.
            if let (Some(prev), Some(session)) = (&old, &latest) {
                if prev.items == setup.items {
                    // A history restore may include a window absent from today's setup.
                    merged = session.items.clone();
                }
                for item in &mut merged {
                    if let Some(original) = prev.items.iter().find(|o| o.id == item.id) {
                        if let Some(last) = session
                            .items
                            .iter()
                            .find(|o| o.id == item.id && o.kind == item.kind)
                        {
                            if original.target == item.target {
                                item.target = last.target.clone()
                            }
                            if original.layout == item.layout {
                                item.layout = last.layout.clone()
                            }
                            if original.frames == item.frames
                                && original.layout == item.layout
                                && original.target == item.target
                            {
                                item.frames = last.frames.clone();
                            }
                            if original.browser == item.browser && original.target == item.target {
                                item.browser = last.browser.clone();
                            }
                        }
                    }
                }
            }
            tx.execute("INSERT INTO profiles (id,setup) VALUES (?1,?2) ON CONFLICT(id) DO UPDATE SET setup=excluded.setup",params![id.to_string(),encode(&setup)?]).map_err(db_error)?;
            ("setup", merged)
        }
        Edit::Session { items: changes } => {
            validate(&changes)?;
            let mut merged = latest.ok_or("No previous session.")?.items;
            for change in changes {
                let item = merged
                    .iter_mut()
                    .find(|o| o.id == change.id && o.kind == change.kind)
                    .ok_or("Unrecognized window.")?;
                item.target = change.target;
                item.layout = change.layout;
                item.frames = change.frames;
                item.browser = change.browser;
            }
            ("session", merged)
        }
        Edit::Reset => ("reset", old.ok_or("No saved setup.")?.items),
        Edit::Restore { revision } => {
            let raw = tx
                .query_row(
                    "SELECT items FROM sessions WHERE profile=?1 AND revision=?2",
                    params![id.to_string(), revision],
                    |r| r.get(0),
                )
                .optional()
                .map_err(db_error)?
                .ok_or("This revision is unavailable.")?;
            let mut restored: Vec<Item> = decode(raw)?;
            // Preserve current safety choices even when restoring older data.
            let original = old.ok_or("No saved setup.")?;
            for item in &mut restored {
                item.reuse = original
                    .items
                    .iter()
                    .find(|x| x.id == item.id && x.kind == item.kind)
                    .map_or_else(|| "ask".into(), |x| x.reuse.clone());
            }
            ("restore", restored)
        }
    };
    validate(&items)?;
    let key = id.to_string();
    tx.execute(
        "INSERT INTO sessions(profile,time,source,items) VALUES(?1,?2,?3,?4)",
        params![key, now, source, encode(&items)?],
    )
    .map_err(db_error)?;
    // Preserve the prior good session, even if a dormant profile was resumed
    // after its retention interval. Expiry starts when a revision is superseded.
    if expected > 0 {
        tx.execute(
            "UPDATE sessions SET superseded=?1 WHERE profile=?2 AND revision=?3",
            params![now, key, expected],
        )
        .map_err(db_error)?;
    }
    prune(&tx, now)?;
    tx.commit().map_err(db_error)
}
