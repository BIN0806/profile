use crate::{
    now,
    store::{self, Edit, Item, Profile, Result},
    Workspace, LOCK,
};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::{
    collections::{HashMap, HashSet},
    sync::{
        atomic::{AtomicBool, Ordering},
        Mutex,
    },
};
use tauri::{AppHandle, Manager};
use uuid::Uuid;

#[derive(Default)]
pub struct Runtime {
    boot: Option<Uuid>,
    sessions: Mutex<HashMap<Uuid, Running>>,
    busy: AtomicBool,
    pub paused: AtomicBool,
}
#[derive(Clone, Default, Serialize, Deserialize)]
struct Running {
    space: Option<u64>,
    suspended: HashSet<Uuid>,
    #[serde(skip)]
    browsers: HashSet<Uuid>,
    windows: HashMap<Uuid, (String, String, Value)>,
    #[serde(skip)]
    probes: HashMap<Uuid, (String, [f64; 5])>,
    last: Option<i64>,
}

impl Runtime {
    pub fn load(db: &rusqlite::Connection) -> Self {
        #[cfg(target_os = "macos")]
        let token = std::process::Command::new("/usr/sbin/sysctl")
            .args(["-n", "kern.bootsessionuuid"])
            .output()
            .ok()
            .filter(|o| o.status.success())
            .and_then(|o| Uuid::parse_str(String::from_utf8_lossy(&o.stdout).trim()).ok());
        #[cfg(not(target_os = "macos"))]
        let token = None;
        token
            .and_then(|t| Self::recover(db, t).ok())
            .unwrap_or_default()
    }
    fn recover(db: &rusqlite::Connection, boot: Uuid) -> rusqlite::Result<Self> {
        db.execute_batch("CREATE TABLE IF NOT EXISTS runtime_links(profile TEXT PRIMARY KEY REFERENCES profiles(id) ON DELETE CASCADE,boot TEXT NOT NULL,value TEXT NOT NULL);")?;
        db.execute(
            "DELETE FROM runtime_links WHERE boot<>?1",
            [boot.to_string()],
        )?;
        let mut q = db.prepare("SELECT profile,value FROM runtime_links WHERE boot=?1")?;
        let mut runs = HashMap::new();
        for row in q.query_map([boot.to_string()], |r| {
            Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
        })? {
            let (key, raw) = row?;
            if let (Ok(id), Ok(mut run)) =
                (Uuid::parse_str(&key), serde_json::from_str::<Running>(&raw))
            {
                // A newly started Profile must revalidate process, window and target before observing changes.
                run.suspended.extend(run.windows.keys().copied());
                runs.insert(id, run);
            }
        }
        Ok(Self {
            boot: Some(boot),
            sessions: Mutex::new(runs),
            ..Default::default()
        })
    }
    fn remember(&self, db: &rusqlite::Connection, id: Uuid, run: &Running) -> bool {
        let Some(boot) = self.boot else { return false };
        let Ok(data) = serde_json::to_string(run) else {
            return false;
        };
        db.execute(
            "INSERT OR REPLACE INTO runtime_links VALUES(?1,?2,?3)",
            rusqlite::params![id.to_string(), boot.to_string(), data],
        )
        .is_ok()
    }
}
struct Guard<'a>(&'a AtomicBool);
impl Drop for Guard<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::Release)
    }
}
fn claim(runtime: &Runtime) -> Result<Guard<'_>> {
    if runtime.busy.swap(true, Ordering::AcqRel) {
        return Err("An operation is already in progress. No duplicate request was sent.".into());
    }
    Ok(Guard(&runtime.busy))
}
// Do not overwrite a manual revision with geometry from windows that still
// belong to the previous revision. Keep the IDs to avoid duplicate launches.
pub fn edit(state: &Workspace, id: Uuid, expected: i64, edit: Edit) -> Result<()> {
    let _guard = claim(&state.runtime)?;
    let mut db = state.db.lock().map_err(|_| LOCK)?;
    let before = store::sessions(&db, id, 1)?.pop();
    store::apply(&mut db, id, expected, edit, now())?;
    if let Some(run) = state
        .runtime
        .sessions
        .lock()
        .map_err(|_| LOCK)?
        .get_mut(&id)
    {
        if let Some(after) = store::sessions(&db, id, 1)?.pop() {
            run.windows.retain(|key, (kind, target, _)| {
                after
                    .items
                    .iter()
                    .any(|item| item.id == *key && item.kind == *kind && item.target == *target)
            });
            run.suspended
                .retain(|key| after.items.iter().any(|item| item.id == *key));
            run.browsers
                .retain(|key| after.items.iter().any(|item| item.id == *key));
            for item in after.items {
                if before.as_ref().is_some_and(|s| s.items.contains(&item)) {
                    continue;
                }
                run.suspended.insert(item.id);
                run.browsers.remove(&item.id);
                run.probes.remove(&item.id);
            }
            state.runtime.remember(&db, id, run);
        }
    }
    Ok(())
}

#[cfg(target_os = "macos")]
pub fn helper(input: Value) -> Result<Value> {
    use std::{
        io::Write,
        process::{Command, Stdio},
    };
    let executable = std::env::current_exe().map_err(|_| "App path unavailable.")?;
    let path = executable.with_file_name("profile-helper");
    #[cfg(debug_assertions)]
    let path = if path.is_file() {
        path
    } else {
        std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../.build/debug/profile-probe")
    };
    let mut child = Command::new(path)
        .arg("runtime")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| "Mac helper unavailable. Rebuild or reinstall Profile.")?;
    let bytes = serde_json::to_vec(&input).map_err(|_| "Invalid input.")?;
    child
        .stdin
        .take()
        .ok_or("No helper input.")?
        .write_all(&bytes)
        .map_err(|_| "Native request failed.")?;
    let output = child
        .wait_with_output()
        .map_err(|_| "The helper exited unexpectedly.")?;
    serde_json::from_slice(&output.stdout)
        .map_err(|_| "No valid response from the Mac helper.".to_string())
}
#[cfg(target_os = "windows")]
pub fn helper(input: Value) -> Result<Value> {
    crate::windows::helper(input)
}
#[cfg(not(any(target_os = "windows", target_os = "macos")))]
pub fn helper(_: Value) -> Result<Value> {
    Err("Native controls are not available on this system.".into())
}

fn execute(
    state: &Workspace,
    id: Uuid,
    action: &str,
    only: Option<Uuid>,
    approved: bool,
    here: bool,
    automatic: bool,
    allow_once: &[Uuid],
) -> Result<Value> {
    let _guard = claim(&state.runtime)?;
    if matches!(action, "inspect" | "status" | "settings") {
        return helper(json!({"action":action,"items":[],"bindings":{},"desktop":false}));
    }
    if !["launch", "capture"].contains(&action) {
        return Err("Unsupported action.".into());
    }
    let (setup, current) = {
        let db = state.db.lock().map_err(|_| LOCK)?;
        let setup = store::setup(&db, id)?.ok_or("Profile missing.")?;
        let session = store::sessions(&db, id, 1)?
            .pop()
            .ok_or("Session unavailable.")?;
        (setup, session)
    };
    let mut running = state
        .runtime
        .sessions
        .lock()
        .map_err(|_| LOCK)?
        .get(&id)
        .cloned()
        .unwrap_or_default();
    running.windows.retain(|k, (kind, target, _)| {
        current
            .items
            .iter()
            .any(|i| i.id == *k && i.kind == *kind && i.target == *target)
    });
    let bindings: HashMap<_, _> = running
        .windows
        .iter()
        .map(|(id, (_, _, binding))| (*id, binding.clone()))
        .collect();
    if !setup.desktop {
        running.space = None;
    }
    let items: Vec<Item> = current
        .items
        .iter()
        .filter(|i| {
            (!automatic || !running.suspended.contains(&i.id))
                && only.is_none_or(|x| x == i.id)
                && (action != "capture"
                    || bindings.contains_key(&i.id)
                    || running.browsers.contains(&i.id))
        })
        .cloned()
        .collect();
    if items.is_empty() {
        if action == "capture" {
            return Ok(json!({"rows":[],"message":"Resume first to link windows for capture."}));
        }
        return Err("No matching item.".into());
    }
    let separate = setup.desktop && !here;
    let (paired, native): (Vec<_>, Vec<_>) = items.iter().partition(|i| {
        action == "capture" && running.browsers.contains(&i.id)
            || action == "launch"
                && i.browser.as_ref().is_some_and(|b| {
                    b.empty || b.source.is_some() && !bindings.contains_key(&i.id) && !approved
                })
    });
    let chats = if action == "launch" && !cfg!(feature = "smoke") {
        crate::chats::map(&items)
    } else {
        HashMap::new()
    };
    let mut browser_frames = HashMap::new();
    if action == "capture" {
        for item in &paired {
            if let Some(frame) = crate::bridge::frame(&state.db, item) {
                browser_frames.insert(item.id, frame);
            }
        }
    }
    let request = json!({"browserFrames":browser_frames,"chats":chats,"action":action,"desktop":separate,"space":running.space,"items":native,"browserLayout":paired,
        "bindings":bindings,"allowOnce":allow_once,"approved":if approved{only}else{None}});
    let mut report = helper(request)?;
    if let Some(space) = report["space"].as_u64() {
        running.space = Some(space)
    }
    if report["blocked"].is_string() {
        if report["missingDesktop"] == true {
            running.space = None;
            if let Ok(db) = state.db.lock() {
                state.runtime.remember(&db, id, &running);
            }
            state
                .runtime
                .sessions
                .lock()
                .map_err(|_| LOCK)?
                .insert(id, running);
        }
        return Ok(report);
    }
    if report["chromeStarted"] == true {
        for _ in 0..32 {
            if paired
                .iter()
                .all(|item| crate::bridge::online(&state.db, item))
            {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(250));
        }
    }
    for item in paired {
        if action == "capture" {
            continue;
        }
        let (status, msg) = if report["destinationChanged"] == true {
            (
                "attention",
                "The desktop changed before Chrome could open. Retry this window.".to_string(),
            )
        } else if item.browser.as_ref().is_some_and(|b| b.empty) {
            (
                "left",
                "Last session was empty. Restore a previous session to reopen its tabs."
                    .to_string(),
            )
        } else {
            match crate::bridge::launch(
                &state.db,
                item,
                &report["bounds"][item.id.to_string()],
                report["createdSpace"] == true,
            ) {
                Ok(()) => {
                    running.browsers.insert(item.id);
                    running.suspended.remove(&item.id);
                    let actual = crate::bridge::frame(&state.db, item);
                    let target = &report["bounds"][item.id.to_string()];
                    let placed = actual.is_some_and(|rect| {
                        ["left", "top", "width", "height"]
                            .iter()
                            .enumerate()
                            .all(|(n, k)| {
                                target[*k]
                                    .as_i64()
                                    .is_none_or(|v| v.abs_diff(rect[n] as i64) <= 12)
                            })
                    });
                    let verified_space=!separate || actual.is_some_and(|rect|{
                       helper(json!({"action":"checkBrowser","items":[],"bindings":{},"desktop":false,"space":running.space,"browserFrames":{item.id.to_string():rect}})).is_ok_and(|r|r["matched"]==true)
                    });
                    if !verified_space {
                        (
                            "attention",
                            "Group is open. Cannot confirm the requested Space. Inspect Chrome."
                                .into(),
                        )
                    } else if placed {
                        (
                            "ready",
                            "Chrome confirmed the linked group and window frame.".into(),
                        )
                    } else {
                        ("ready","Group linked. Chrome kept a different frame. Move the window to save its new position.".into())
                    }
                }
                Err(e) if e.starts_with("Reconnect") => (
                    "permission",
                    format!("{e} Open the saved URLs once in the default Chrome profile?"),
                ),
                Err(e) => ("attention", e),
            }
        };
        report["rows"]
            .as_array_mut()
            .ok_or("Missing results.")?
            .push(json!({"id":item.id,"state":status,"message":msg}));
    }
    let mut changes = vec![];
    let display = report["display"].as_str().unwrap_or("").to_owned();
    for row in report["rows"].as_array().ok_or("Missing launch results.")? {
        let Ok(key) = serde_json::from_value::<Uuid>(row["id"].clone()) else {
            continue;
        };
        let Some(item) = items.iter().find(|i| i.id == key) else {
            continue;
        };
        if row["state"] == "ready" && action == "launch" {
            running.suspended.remove(&key);
            if item.browser.as_ref().is_some_and(|b| b.source.is_some())
                && !row["binding"].is_object()
            {
                running.browsers.insert(key);
            }
        }
        if row["binding"].is_object()
            && action == "launch"
            && (item.kind != "codex" || row["verifiedChat"] == true)
        {
            running.windows.insert(
                key,
                (
                    item.kind.clone(),
                    item.target.clone(),
                    row["binding"].clone(),
                ),
            );
        }
        if action == "capture" && row["state"] == "ready" && !display.is_empty() {
            if let Ok(frame) = serde_json::from_value::<[f64; 5]>(row["frame"].clone()) {
                let frame = frame.map(|n| (n * 10000.).round() / 10000.);
                let sample = (display.clone(), frame);
                let stable = running.probes.get(&key) == Some(&sample);
                running.probes.insert(key, sample);
                if (!automatic || stable) && item.frames.get(&display) != Some(&frame) {
                    let mut updated = item.clone();
                    updated.frames.insert(display.clone(), frame);
                    changes.push(updated);
                }
            }
        }
    }
    if action == "launch" {
        running.probes.clear()
    }
    if !changes.is_empty() {
        let mut db = state.db.lock().map_err(|_| LOCK)?;
        store::apply(
            &mut db,
            id,
            current.revision,
            Edit::Session { items: changes },
            now(),
        )?;
        running.last = Some(now());
        report["saved"] = json!(true);
    }
    if action == "launch" {
        if let Ok(db) = state.db.lock() {
            report["remembered"] = json!(state.runtime.remember(&db, id, &running));
        }
    }
    report["tracked"] = json!(running.windows.len() + running.browsers.len());
    report["last"] = json!(running.last);
    state
        .runtime
        .sessions
        .lock()
        .map_err(|_| LOCK)?
        .insert(id, running);
    Ok(report)
}
#[tauri::command]
pub async fn desktop_tool(
    app: AppHandle,
    operation: String,
    choice: Option<String>,
    id: Option<Uuid>,
) -> Result<Value> {
    if !cfg!(target_os = "macos") && operation != "display" {
        return Err("This shortcut needs macOS. Enter the path directly.".into());
    }
    let selection = choice.as_deref().unwrap_or("");
    let allowed = match operation.as_str() {
        "choose" => matches!(selection, "file" | "folder" | "app"),
        "integrations" => matches!(selection, "chrome" | "obsidian"),
        "settings" | "status" | "reveal" | "display" => true,
        "export" => id.is_some(),
        _ => false,
    };
    if !allowed {
        return Err("Unknown desktop action.".into());
    }
    let contents = if operation == "export" {
        Some(export_setup(
            app.state::<Workspace>(),
            id.ok_or("Missing profile.")?,
        )?)
    } else {
        None
    };
    tauri::async_runtime::spawn_blocking(move||{
    let reply=helper(json!({"action":operation,"desktop":false,"items":[],"bindings":{},"selection":choice,"contents":contents}))?;
    if let Some(reason)=reply["blocked"].as_str(){return Err(reason.to_owned())}
    Ok(reply)
 }).await.map_err(|_|"Desktop operation interrupted.".to_string())?
}

#[tauri::command]
pub async fn perform(
    app: AppHandle,
    id: Uuid,
    action: String,
    only: Option<Uuid>,
    approved: bool,
    here: bool,
    allow_once: Option<Vec<Uuid>>,
) -> Result<Value> {
    tauri::async_runtime::spawn_blocking(move || {
        execute(
            &app.state::<Workspace>(),
            id,
            &action,
            only,
            approved,
            here,
            false,
            allow_once.as_deref().unwrap_or_default(),
        )
    })
    .await
    .map_err(|_| "Operation interrupted.".to_string())?
}
#[tauri::command]
pub fn live_status(state: tauri::State<Workspace>, id: Uuid) -> Result<Value> {
    let revision = {
        let db = state.db.lock().map_err(|_| LOCK)?;
        store::sessions(&db, id, 1)?.first().map(|s| s.revision)
    };
    let sessions = state.runtime.sessions.lock().map_err(|_| LOCK)?;
    let run = sessions.get(&id);
    Ok(
        json!({"revision":revision,"suspended":run.is_some_and(|r|!r.suspended.is_empty()),"tracked":run.map(|x|x.windows.len()+x.browsers.len()).unwrap_or(0),"space":run.and_then(|x|x.space),"last":run.and_then(|x|x.last),"paused":state.runtime.paused.load(Ordering::Relaxed)}),
    )
}

#[cfg(not(feature = "smoke"))]
pub fn background(app: &tauri::App) -> std::result::Result<(), Box<dyn std::error::Error>> {
    use tauri::menu::{Menu, MenuItem};
    use tauri::tray::TrayIconBuilder;
    use tauri::Emitter;
    let open = MenuItem::with_id(app, "show", "Open Profile", true, None::<&str>)?;
    let pause = MenuItem::with_id(app, "pause", "Pause automatic saving", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Quit Profile", true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&open, &pause, &quit])?;
    let tray = TrayIconBuilder::with_id("profile")
        .icon(
            app.default_window_icon()
                .ok_or("Profile icon missing")?
                .clone(),
        )
        .tooltip("Profile · Automatic saving enabled")
        .menu(&menu)
        .on_menu_event(move |app, event| match event.id.as_ref() {
            "show" => {
                if let Some(w) = app.get_webview_window("main") {
                    let _ = w.show();
                    let _ = w.unminimize();
                    let _ = w.set_focus();
                }
            }
            "pause" => {
                let off = !app
                    .state::<Workspace>()
                    .runtime
                    .paused
                    .fetch_xor(true, Ordering::AcqRel);
                let _ = pause.set_text(if off {
                    "Resume automatic saving"
                } else {
                    "Pause automatic saving"
                });
                if let Some(t) = app.tray_by_id("profile") {
                    let _ = t.set_tooltip(Some(if off {
                        "Profile · Saving paused"
                    } else {
                        "Profile · Automatic saving enabled"
                    }));
                }
                let _ = app.emit("sync-status", ());
            }
            "quit" => app.exit(0),
            _ => {}
        })
        .build(app)?;
    let _ = tray;
    if let Some(w) = app.get_webview_window("main") {
        let window = w.clone();
        w.on_window_event(move |event| {
            if let tauri::WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let _ = window.hide();
            }
        });
    }
    let handle = app.handle().clone();
    std::thread::spawn(move || loop {
        std::thread::sleep(std::time::Duration::from_secs(6));
        let state = handle.state::<Workspace>();
        if state.runtime.paused.load(Ordering::Acquire) {
            continue;
        }
        if let Ok(_guard) = claim(&state.runtime) {
            let active: HashSet<_> = state
                .runtime
                .sessions
                .lock()
                .map(|s| {
                    s.values()
                        .flat_map(|r| r.browsers.iter().copied())
                        .collect()
                })
                .unwrap_or_default();
            if state.db.lock().is_ok_and(|mut db| {
                crate::bridge::sync(&mut db, |item| active.contains(&item)).unwrap_or(false)
            }) {
                let _ = handle.emit("sync-status", ());
            }
        }
        let ids = state
            .runtime
            .sessions
            .lock()
            .map(|sessions| {
                sessions
                    .iter()
                    .filter(|(_, r)| {
                        !r.browsers.is_empty()
                            || r.windows.keys().any(|key| !r.suspended.contains(key))
                    })
                    .map(|(id, _)| *id)
                    .collect::<Vec<_>>()
            })
            .unwrap_or_default();
        for id in ids {
            if let Ok(report) = execute(&state, id, "capture", None, false, false, true, &[]) {
                if report["saved"] == true {
                    let _ = handle.emit("sync-status", ());
                }
            }
        }
    });
    Ok(())
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Transfer {
    version: u8,
    setup: Profile,
}
fn portable(mut p: Profile) -> Result<Profile> {
    store::validate(&p.items)?;
    if p.name.trim().is_empty() || p.name.len() > 160 || p.days.is_some_and(|d| d == 0 || d > 36500)
    {
        return Err("Invalid profile settings.".into());
    }
    for item in &mut p.items {
        if let Some(ref mut b) = item.browser {
            b.source = None
        }
        if let Ok(u) = url::Url::parse(&item.target) {
            if !u.username().is_empty() || u.password().is_some() {
                return Err("Remove credentials before transferring this link.".into());
            }
        }
    }
    Ok(p)
}
#[tauri::command]
pub fn export_setup(state: tauri::State<Workspace>, id: Uuid) -> Result<String> {
    let db = state.db.lock().map_err(|_| LOCK)?;
    let setup = portable(store::setup(&db, id)?.ok_or("Unknown profile.")?)?;
    serde_json::to_string_pretty(&Transfer { version: 1, setup })
        .map_err(|_| "Export failed.".into())
}
#[tauri::command]
pub fn read_setup(raw: String) -> Result<Profile> {
    if raw.len() > 5_000_000 {
        return Err("File too large.".into());
    }
    let t: Transfer = serde_json::from_str(&raw).map_err(|_| "Invalid Profile JSON.")?;
    if t.version != 1 {
        return Err("Unsupported format version.".into());
    }
    let mut p = portable(t.setup)?;
    p.id = Uuid::new_v4();
    for item in &mut p.items {
        item.id = Uuid::new_v4();
        item.reuse = "ask".into();
    }
    Ok(p)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn only_same_boot_recovers_live_connections() {
        let mut db = store::open(std::path::Path::new(":memory:")).unwrap();
        let id = Uuid::new_v4();
        let key = Uuid::new_v4();
        let boot = Uuid::new_v4();
        let item:Item=serde_json::from_value(json!({"id":key,"target":"Example","label":"Example","kind":"app","reuse":"ask","layout":"left"})).unwrap();
        let profile = Profile {
            id,
            name: "CS".into(),
            items: vec![item],
            days: Some(30),
            desktop: true,
        };
        store::apply(&mut db, id, 0, Edit::Save { setup: profile }, 100).unwrap();
        let state = Runtime::recover(&db, boot).unwrap();
        let mut run = Running {
            space: Some(123),
            ..Default::default()
        };
        run.windows.insert(
            key,
            (
                "app".into(),
                "Example".into(),
                json!({"number":45,"pid":1,"started":4}),
            ),
        );
        assert!(state.remember(&db, id, &run));
        let reloaded = Runtime::recover(&db, boot).unwrap();
        let saved = reloaded.sessions.lock().unwrap();
        assert_eq!(saved[&id].space, Some(123));
        assert!(saved[&id].suspended.contains(&key));
        let restarted = Runtime::recover(&db, Uuid::new_v4()).unwrap();
        assert!(restarted.sessions.lock().unwrap().is_empty());
        assert_eq!(store::list(&db).unwrap().len(), 1);
    }
    #[test]
    fn manual_revision_holds_old_window_until_resumed() {
        let db = store::open(std::path::Path::new(":memory:")).unwrap();
        let state = Workspace {
            runtime: Runtime::default(),
            db: Mutex::new(db),
            launches: Mutex::default(),
        };
        let id = Uuid::new_v4();
        let key = Uuid::new_v4();
        let mut item:Item=serde_json::from_value(json!({"id":key,"target":"Example","label":"Example","kind":"app","reuse":"ask","layout":"left"})).unwrap();
        let profile = Profile {
            id,
            name: "Test".into(),
            items: vec![item.clone()],
            days: Some(30),
            desktop: false,
        };
        edit(&state, id, 0, Edit::Save { setup: profile }).unwrap();
        let mut running = Running::default();
        running.windows.insert(
            key,
            (
                "app".into(),
                "Example".into(),
                json!({"pid":11,"number":12,"started":0}),
            ),
        );
        state.runtime.sessions.lock().unwrap().insert(id, running);
        item.layout = "right".into();
        edit(&state, id, 1, Edit::Session { items: vec![item] }).unwrap();
        let capture = execute(&state, id, "capture", None, false, false, true, &[]).unwrap();
        assert_eq!(capture["rows"], json!([]));
        let sessions = state.runtime.sessions.lock().unwrap();
        assert!(sessions[&id].windows.contains_key(&key));
        assert!(sessions[&id].suspended.contains(&key));
        let db = state.db.lock().unwrap();
        let history = store::sessions(&db, id, -1).unwrap();
        assert_eq!(history.len(), 2);
        assert_eq!(history[0].items[0].layout, "right");
        assert_eq!(history[1].items[0].layout, "left");
    }
}
