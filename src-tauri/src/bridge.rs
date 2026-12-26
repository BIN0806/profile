//! Chrome Native Messaging. Only a locally registered extension origin is accepted.
use crate::{
    now,
    store::{self, Item, Result},
};
use rusqlite::{params, Connection, OptionalExtension};
use serde_json::{json, Value};
use std::{
    io::{Read, Write},
    path::{Path, PathBuf},
    sync::Mutex,
};
use tauri::{AppHandle, Manager};
use uuid::Uuid;

fn storage() -> Option<PathBuf> {
    #[cfg(target_os = "macos")]
    return Some(PathBuf::from(std::env::var_os("HOME")?).join("Library/Application Support"));
    #[cfg(target_os = "windows")]
    return Some(PathBuf::from(std::env::var_os("LOCALAPPDATA")?));
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    None
}
fn manifest(root: &Path) -> PathBuf {
    root.join("Google/Chrome/NativeMessagingHosts/local.profile.tabs.json")
}
fn prepare(db: &Connection) -> rusqlite::Result<()> {
    db.busy_timeout(std::time::Duration::from_secs(2))?;
    db.execute_batch("CREATE TABLE IF NOT EXISTS picker(browser TEXT PRIMARY KEY,expires INTEGER);CREATE TABLE IF NOT EXISTS browsers(id TEXT PRIMARY KEY, seen INTEGER, groups_json TEXT);
      CREATE TABLE IF NOT EXISTS jobs(id TEXT PRIMARY KEY, browser TEXT, expires INTEGER, body TEXT, reply TEXT);
      CREATE TABLE IF NOT EXISTS browser_frames(item TEXT PRIMARY KEY,browser TEXT,stamp INTEGER,title TEXT,rect TEXT);
      CREATE TABLE IF NOT EXISTS snapshots(item TEXT PRIMARY KEY,browser TEXT, stamp INTEGER, body TEXT);")
}
fn origin(id: &str) -> Result<String> {
    if id.len() != 32 || !id.bytes().all(|c| (b'a'..=b'p').contains(&c)) {
        return Err("Enter the 32-letter extension ID from Chrome.".into());
    }
    Ok(format!("chrome-extension://{id}/"))
}
#[tauri::command]
pub fn pair_chrome(app: AppHandle, extension: String) -> Result<()> {
    let root = storage().ok_or("Chrome pairing unavailable.")?;
    let path = manifest(&root);
    let caller = origin(extension.trim())?;
    let exe = std::env::current_exe().map_err(|_| "App path unavailable.")?;
    let data = app
        .path()
        .app_local_data_dir()
        .map_err(|_| "Storage unavailable.")?;
    if data != root.join("local.profile.workspace") {
        return Err("Cannot verify application storage.".into());
    }
    if !cfg!(target_os = "macos") {
        return Err("Register the host on this platform before connecting.".into());
    }
    let host = json!({"name":"local.profile.tabs","description":"Profile tabs","type":"stdio","path":exe,"allowed_origins":[caller]});
    std::fs::create_dir_all(path.parent().unwrap())
        .map_err(|_| "Could not create Chrome registration folder.")?;
    if path.exists() {
        let current: Value = serde_json::from_slice(
            &std::fs::read(&path).map_err(|_| "Cannot read Chrome registration.")?,
        )
        .map_err(|_| "Unexpected Chrome registration.")?;
        if current["name"] != "local.profile.tabs"
            || current["allowed_origins"] != host["allowed_origins"]
        {
            return Err(
                "A different Chrome extension is registered. Review the existing registration."
                    .into(),
            );
        }
    }
    std::fs::write(path, host.to_string())
        .map_err(|_| "Unable to register this Chrome extension.".into())
}

#[tauri::command]
pub async fn groups(app: AppHandle) -> Result<Vec<Value>> {
    tauri::async_runtime::spawn_blocking(move || read_groups(app.state::<crate::Workspace>()))
        .await
        .map_err(|_| "Chrome unavailable.".to_string())?
}
fn read_groups(state: tauri::State<crate::Workspace>) -> Result<Vec<Value>> {
    {
        let db = state.db.lock().map_err(|_| crate::LOCK)?;
        prepare(&db).map_err(|_| "Chrome unavailable.")?;
        db.execute("UPDATE browsers SET groups_json='[]'", [])
            .map_err(|_| "Chrome unavailable.")?;
        db.execute(
            "INSERT OR REPLACE INTO picker SELECT id,?1 FROM browsers WHERE seen>?2",
            params![now() + 4, now() - 15],
        )
        .map_err(|_| "Chrome unavailable.")?;
    }
    std::thread::sleep(std::time::Duration::from_millis(2400));
    let db = state.db.lock().map_err(|_| crate::LOCK)?;
    prepare(&db).map_err(|_| "Chrome unavailable.")?;
    let mut statement = db
        .prepare("SELECT id,groups_json FROM browsers WHERE seen>?1")
        .map_err(|_| "Chrome unavailable.")?;
    let mut result = vec![];
    let mut rows = statement
        .query([now() - 20])
        .map_err(|_| "Chrome unavailable.")?;
    while let Ok(Some(r)) = rows.next() {
        let id: String = r.get(0).map_err(|_| "Browser missing.")?;
        let raw: String = r.get(1).map_err(|_| "Groups missing.")?;
        let list: Vec<Value> = serde_json::from_str(&raw).unwrap_or_default();
        for g in list {
            result.push(json!({"source":id,"name":g["name"],"urls":g["urls"]}))
        }
    }
    drop(rows);
    drop(statement);
    let _ = db.execute("UPDATE browsers SET groups_json='[]'", []);
    Ok(result)
}

fn valid_urls(list: &Value) -> bool {
    list.as_array()
        .is_some_and(|v| v.len() <= 100 && v.iter().all(|x| x.as_str().is_some_and(store::web_url)))
}
fn handle(db: &Connection, msg: Value, client: Uuid) -> Option<Value> {
    let client = client.to_string();
    let stamp = now();
    match msg["type"].as_str()? {
        "groups" => {
            let groups = msg["groups"].as_array()?;
            if groups.len() > 100
                || groups.iter().any(|g| {
                    g["name"]
                        .as_str()
                        .is_none_or(|s| s.is_empty() || s.len() > 256)
                        || !valid_urls(&g["urls"])
                        || g["urls"].as_array().is_none_or(|a| a.is_empty())
                })
            {
                return None;
            }
            db.execute(
                "INSERT OR REPLACE INTO browsers VALUES(?1,?2,?3)",
                params![client, stamp, msg["groups"].to_string()],
            )
            .ok()?;
        }
        "frame" => {
            let key = Uuid::parse_str(msg["item"].as_str()?).ok()?.to_string();
            let title = msg["name"].as_str()?;
            if title.len() > 256 {
                return None;
            }
            if msg["frame"].is_null() {
                db.execute(
                    "DELETE FROM browser_frames WHERE item=?1 AND browser=?2",
                    params![key, client],
                )
                .ok()?;
            } else {
                let rect: [i32; 4] = serde_json::from_value(msg["frame"].clone()).ok()?;
                if rect.iter().any(|v| v.unsigned_abs() > 100_000) || rect[2] < 80 || rect[3] < 50 {
                    return None;
                }
                db.execute(
                    "INSERT OR REPLACE INTO browser_frames VALUES(?1,?2,?3,?4,?5)",
                    params![key, client, stamp, title, msg["frame"].to_string()],
                )
                .ok()?;
            }
        }
        "snapshot" => {
            let item = msg["item"].as_str()?;
            let mut profile_item = None;
            for rec in store::list(db).ok()? {
                for it in rec.current.items {
                    if it.id.to_string() == item
                        && it.browser.as_ref().is_some_and(|b| {
                            b.source.map(|s| s.to_string()).as_ref() == Some(&client)
                                && b.tracking != "fixed"
                        })
                    {
                        profile_item = Some(it)
                    }
                }
            }
            let it = profile_item?;
            if msg["name"] != it.target
                || !valid_urls(&msg["urls"])
                || (msg["urls"].as_array()?.is_empty() && msg["empty"] != true)
            {
                return None;
            }
            db.execute(
                "INSERT OR REPLACE INTO snapshots VALUES(?1,?2,?3,?4)",
                params![item, client, stamp, msg.to_string()],
            )
            .ok()?;
        }
        "done" => {
            let reply = if msg["ok"] == true { "ok" } else { "attention" };
            db.execute(
                "UPDATE jobs SET reply=?1 WHERE id=?2 AND browser=?3 AND expires>=?4",
                params![reply, msg["job"].as_str()?, client, stamp],
            )
            .ok()?;
        }
        "poll" => {
            db.execute("INSERT INTO browsers VALUES(?1,?2,'[]') ON CONFLICT(id) DO UPDATE SET seen=excluded.seen",params![client,stamp]).ok()?;
            if db
                .execute(
                    "DELETE FROM picker WHERE browser=?1 AND expires>=?2",
                    params![client, stamp],
                )
                .ok()?
                == 1
            {
                return Some(json!({"list":true}));
            }
            db.execute("DELETE FROM jobs WHERE expires<?1", [stamp])
                .ok()?;
            let (id,raw):(String,String)=db.query_row("SELECT id,body FROM jobs WHERE browser=?1 AND expires>?2 AND reply IS NULL LIMIT 1",params![client,stamp],|r|Ok((r.get(0)?,r.get(1)?))).optional().ok()??;
            if db
                .execute(
                    "UPDATE jobs SET reply='pending' WHERE id=?1 AND reply IS NULL",
                    [&id],
                )
                .ok()?
                == 1
            {
                let body: Value = serde_json::from_str(&raw).ok()?;
                return Some(json!({"job":id,"body":body}));
            }
        }
        _ => {}
    }
    None
}
pub fn native() -> bool {
    let Some(caller) = std::env::args()
        .nth(1)
        .filter(|s| s.starts_with("chrome-extension://"))
    else {
        return false;
    };
    let _ = serve(&caller);
    true
}
fn serve(caller: &str) -> Option<()> {
    let root = storage()?;
    let registration: Value = serde_json::from_slice(&std::fs::read(manifest(&root)).ok()?).ok()?;
    if registration["allowed_origins"] != json!([caller])
        || registration["path"] != json!(std::env::current_exe().ok()?)
    {
        return None;
    }
    let db = store::open(&root.join("local.profile.workspace/profiles.sqlite3")).ok()?;
    prepare(&db).ok()?;
    let mut stdin = std::io::stdin().lock();
    let mut out = std::io::stdout().lock();
    let mut paired = None;
    loop {
        let mut len = [0; 4];
        stdin.read_exact(&mut len).ok()?;
        let size = u32::from_ne_bytes(len) as usize;
        if size > 900000 {
            return None;
        }
        let mut raw = vec![0; size];
        stdin.read_exact(&mut raw).ok()?;
        let msg: Value = serde_json::from_slice(&raw).ok()?;
        let key = Uuid::parse_str(msg["client"].as_str()?).ok()?;
        if *paired.get_or_insert(key) != key {
            return None;
        }
        let reply = handle(&db, msg, key).unwrap_or(json!({})).to_string();
        out.write_all(&(reply.len() as u32).to_ne_bytes()).ok()?;
        out.write_all(reply.as_bytes()).ok()?;
        out.flush().ok()?;
    }
}
pub fn frame(db: &Mutex<Connection>, item: &Item) -> Option<[i32; 4]> {
    let client = item.browser.as_ref()?.source?;
    let conn = db.lock().ok()?;
    let raw:String=conn.query_row("SELECT rect FROM browser_frames WHERE item=?1 AND browser=?2 AND title=?3 AND stamp>=?4",params![item.id.to_string(),client.to_string(),item.target,now()-18],|r|r.get(0)).ok()?;
    serde_json::from_str(&raw).ok()
}
pub fn online(db: &Mutex<Connection>, item: &Item) -> bool {
    let Some(client) = item.browser.as_ref().and_then(|b| b.source) else {
        return true;
    };
    db.lock().is_ok_and(|db| {
        db.query_row(
            "SELECT 1 FROM browsers WHERE id=?1 AND seen>?2",
            params![client.to_string(), now() - 4],
            |_| Ok(()),
        )
        .is_ok()
    })
}
pub fn launch(db: &Mutex<Connection>, item: &Item, bounds: &Value, fresh: bool) -> Result<()> {
    let b = item.browser.as_ref().ok_or("No saved tabs.")?;
    let client = b.source.ok_or("No browser selected.")?.to_string();
    let job = Uuid::new_v4().to_string();
    {
        let conn = db.lock().map_err(|_| crate::LOCK)?;
        prepare(&conn).map_err(|_| "Bridge unavailable.")?;
        if conn
            .query_row(
                "SELECT 1 FROM browsers WHERE id=?1 AND seen>?2",
                params![client, now() - 15],
                |_| Ok(()),
            )
            .is_err()
        {
            return Err("Reconnect the selected Chrome profile, then retry.".into());
        }
        let request = json!({"fresh":fresh,"bounds":bounds,"item":item.id,"name":item.target,"urls":b.urls,"tracking":b.tracking});
        conn.execute(
            "INSERT INTO jobs VALUES(?1,?2,?3,?4,NULL)",
            params![job, client, now() + 12, request.to_string()],
        )
        .map_err(|_| "Could not request the group.")?;
    }
    for _ in 0..52 {
        std::thread::sleep(std::time::Duration::from_millis(250));
        let conn = db.lock().map_err(|_| crate::LOCK)?;
        let status = conn
            .query_row("SELECT reply FROM jobs WHERE id=?1", [&job], |r| {
                r.get::<_, Option<String>>(0)
            })
            .ok()
            .flatten();
        match status.as_deref() {
            Some("ok") => return Ok(()),
            Some("attention") => break,
            _ => {}
        }
    }
    Err("Chrome could not confirm the group. Inspect Chrome before retrying.".into())
}

pub fn sync(db: &mut Connection, active: impl Fn(Uuid) -> bool) -> Result<bool> {
    prepare(db).map_err(|_| "Bridge unavailable.")?;
    let _ = db.execute("DELETE FROM browsers WHERE seen<?1", [now() - 30]);
    let _ = db.execute("DELETE FROM jobs WHERE expires<?1", [now() - 1]);
    let _ = db.execute("DELETE FROM snapshots WHERE stamp<?1", [now() - 86400]);
    let _ = db.execute("DELETE FROM browser_frames WHERE stamp<?1", [now() - 20]);
    let mut changed = false;
    for record in store::list(db)? {
        let mut updates = vec![];
        let mut consumed = vec![];
        for mut item in record.current.items {
            let Some(ref mut b) = item.browser else {
                continue;
            };
            let Some(client) = b.source else { continue };
            let Some(raw) = db
                .query_row(
                    "SELECT body FROM snapshots WHERE item=?1 AND browser=?2",
                    params![item.id.to_string(), client.to_string()],
                    |r| r.get::<_, String>(0),
                )
                .ok()
            else {
                continue;
            };
            consumed.push((item.id.to_string(), raw.clone()));
            if !active(item.id) {
                continue;
            }
            let Ok(s) = serde_json::from_str::<Value>(&raw) else {
                continue;
            };
            if b.tracking == "fixed" || s["name"] != item.target || !valid_urls(&s["urls"]) {
                continue;
            }
            let urls: Vec<String> = serde_json::from_value(s["urls"].clone()).unwrap_or_default();
            if urls != b.urls {
                b.empty = urls.is_empty();
                b.urls = urls;
                updates.push(item);
            }
        }
        if !updates.is_empty() {
            store::apply(
                db,
                record.setup.id,
                record.current.revision,
                store::Edit::Session { items: updates },
                now(),
            )?;
            changed = true
        }
        for (id, body) in consumed {
            let _ = db.execute(
                "DELETE FROM snapshots WHERE item=?1 AND body=?2",
                params![id, body],
            );
        }
    }
    Ok(changed)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::{Edit, Profile};
    fn fixture(tracking: &str) -> (Connection, Uuid, Item) {
        let mut db = store::open(Path::new(":memory:")).unwrap();
        prepare(&db).unwrap();
        let client = Uuid::new_v4();
        let item:Item=serde_json::from_value(json!({
       "id":Uuid::new_v4(),"kind":"chrome","label":"Tabs","target":"CS","layout":"left","reuse":"ask",
       "browser":{"source":client,"urls":["https://example.org/old"],"tracking":tracking}
    })).unwrap();
        let p = Profile {
            id: Uuid::new_v4(),
            name: "Study".into(),
            desktop: true,
            days: Some(30),
            items: vec![item.clone()],
        };
        store::apply(&mut db, p.id, 0, Edit::Save { setup: p }, now()).unwrap();
        (db, client, item)
    }
    #[test]
    fn browser_frames_require_correct_source_name_and_freshness() {
        let (conn, client, item) = fixture("group");
        let db = Mutex::new(conn);
        let send = |id: Uuid, title: &str, rect: Value| {
            handle(
                &db.lock().unwrap(),
                json!({"type":"frame","name":title,"item":item.id,"frame":rect}),
                id,
            );
        };
        let rect = json!([-230, 45, 800, 600]);
        assert!(!online(&db, &item));
        handle(&db.lock().unwrap(), json!({"type":"poll"}), client);
        assert!(online(&db, &item));
        send(Uuid::new_v4(), "CS", rect.clone());
        assert_eq!(frame(&db, &item), None);
        send(client, "Other", rect.clone());
        assert_eq!(frame(&db, &item), None);
        send(client, "CS", rect.clone());
        send(client, "CS", json!([0, 0, 1, 1]));
        assert_eq!(frame(&db, &item), Some([-230, 45, 800, 600]));
        db.lock()
            .unwrap()
            .execute("UPDATE browser_frames SET stamp=0", [])
            .unwrap();
        assert_eq!(frame(&db, &item), None);
        send(client, "CS", rect);
        send(client, "CS", Value::Null);
        assert_eq!(frame(&db, &item), None);
    }
    #[test]
    fn browser_messages_are_scoped() {
        let (mut db, client, item) = fixture("group");
        let mut msg = json!({"type":"snapshot","item":item.id,"name":"CS","urls":["https://example.org/new"]});
        handle(&db, msg.clone(), Uuid::new_v4());
        assert!(!sync(&mut db, |_| true).unwrap());
        handle(&db, msg.clone(), client);
        assert!(sync(&mut db, |_| true).unwrap());
        assert!(!sync(&mut db, |_| true).unwrap());
        let record = store::list(&db).unwrap().pop().unwrap();
        assert_eq!(record.setup.items[0], item);
        assert_eq!(
            record.current.items[0].browser.as_ref().unwrap().urls,
            ["https://example.org/new"]
        );
        msg["urls"] = json!([]);
        handle(&db, msg.clone(), client);
        assert!(!sync(&mut db, |_| true).unwrap());
        msg["empty"] = json!(true);
        handle(&db, msg, client);
        assert!(sync(&mut db, |_| true).unwrap());
        assert!(
            store::list(&db).unwrap()[0].current.items[0]
                .browser
                .as_ref()
                .unwrap()
                .empty
        );
    }
    #[test]
    fn fixed_and_unsafe_groups_are_rejected() {
        let (mut db, client, item) = fixture("fixed");
        handle(
            &db,
            json!({"type":"snapshot","item":item.id,"name":"CS","urls":["https://example.org/new"]}),
            client,
        );
        assert!(!sync(&mut db, |_| true).unwrap());
        assert!(!valid_urls(&json!(["https://user:secret@example.org"])));
        assert!(!valid_urls(&json!(["file:///tmp"])));
        assert!(origin("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa").is_ok());
        assert!(origin("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaZ").is_err());
    }
    #[test]
    fn jobs_are_claimed_once_by_only_the_paired_browser() {
        let (db, client, _) = fixture("window");
        db.execute(
            "INSERT INTO jobs VALUES('job',?1,?2,'{}',NULL)",
            params![client.to_string(), now() + 15],
        )
        .unwrap();
        let msg = json!({"type":"poll"});
        assert!(handle(&db, msg.clone(), Uuid::new_v4()).is_none());
        assert_eq!(handle(&db, msg.clone(), client).unwrap()["job"], "job");
        assert!(handle(&db, msg, client).is_none());
    }
}
