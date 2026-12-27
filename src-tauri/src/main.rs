#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
mod bridge;
mod chats;
mod launch;
mod live;
mod store;
#[cfg(target_os = "windows")]
mod windows;
use std::{
    sync::Mutex,
    time::{SystemTime, UNIX_EPOCH},
};
use store::{Edit, Result};
use tauri::{Manager, State};
use uuid::Uuid;

struct Workspace {
    runtime: live::Runtime,
    db: Mutex<rusqlite::Connection>,
    launches: Mutex<launch::Coordinator>,
}
fn now() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs() as i64
}
const LOCK: &str = "Workspace busy. Try again.";

// Keep the native title bar in sync with Profile without changing the OS preference.
#[tauri::command]
fn appearance(window: tauri::Window, mode: &str) -> Result<()> {
    let theme = match mode {
        "light" => Some(tauri::Theme::Light),
        "dark" => Some(tauri::Theme::Dark),
        "system" => None,
        _ => return Err("Choose System, Light or Dark.".into()),
    };
    window.set_theme(theme).map_err(|e| e.to_string())
}

#[tauri::command]
fn profiles(state: State<Workspace>) -> Result<Vec<store::Record>> {
    let db = state.db.lock().map_err(|_| LOCK)?;
    store::prune(&db, now())?;
    store::list(&db)
}
#[tauri::command]
fn history(state: State<Workspace>, id: Uuid) -> Result<Vec<store::Session>> {
    let db = state.db.lock().map_err(|_| LOCK)?;
    store::sessions(&db, id, -1)
}
#[tauri::command]
fn update(state: State<Workspace>, id: Uuid, expected: i64, edit: Edit) -> Result<()> {
    live::edit(&state, id, expected, edit)
}
#[tauri::command]
fn preview(state: State<Workspace>, id: Uuid, scenario: String) -> Result<launch::Preview> {
    let db = state.db.lock().map_err(|_| LOCK)?;
    let current = store::sessions(&db, id, 1)?
        .pop()
        .ok_or("No saved session.")?;
    state
        .launches
        .lock()
        .map_err(|_| LOCK)?
        .begin(id, &current.items, &scenario)
}
#[tauri::command]
fn dismiss(state: State<Workspace>, id: Uuid, token: Uuid) -> Result<()> {
    state.launches.lock().map_err(|_| LOCK)?.end(id, token);
    Ok(())
}
#[cfg(feature = "smoke")]
#[tauri::command]
fn trace_step(step: String) {
    eprintln!("Smoke step {step}");
}
#[cfg(feature = "smoke")]
#[tauri::command]
fn finish_smoke(app: tauri::AppHandle, success: bool, step: String) {
    println!("Smoke test {success} at {step}");
    app.exit(if success { 0 } else { 1 });
}
fn main() {
    if bridge::native() {
        return;
    }
    let context = tauri::generate_context!();
    #[cfg(feature = "smoke")]
    let context = {
        let mut ctx = context;
        ctx.config_mut().app.windows[0].visible = false;
        ctx.config_mut().app.windows[0].focus = false;
        ctx
    };
    let builder = tauri::Builder::default().setup(|app| {
        #[cfg(not(feature = "smoke"))]
        let folder = app.path().app_local_data_dir()?;
        #[cfg(feature = "smoke")]
        let folder = {
            #[cfg(target_os = "macos")]
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);
            let path =
                std::path::PathBuf::from(std::env::var("PROFILE_TEST_DIR")?).canonicalize()?;
            if !path
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .starts_with("profile-lab.")
                || path.parent().and_then(|p| p.file_name()) != Some(std::ffi::OsStr::new(".build"))
            {
                return Err("Expected a dedicated lab path".into());
            }
            path.join("app-test")
        };
        std::fs::create_dir_all(&folder)?;
        let db = store::open(&folder.join("profiles.sqlite3")).map_err(std::io::Error::other)?;
        app.manage(Workspace {
            runtime: live::Runtime::load(&db),
            db: Mutex::new(db),
            launches: Mutex::default(),
        });
        #[cfg(not(feature = "smoke"))]
        live::background(app)?;
        Ok(())
    });
    #[cfg(feature = "smoke")]
    let builder = builder
        .on_page_load(|webview, payload| {
            if payload.event() == tauri::webview::PageLoadEvent::Finished {
                eprintln!("Smoke page loaded");
                webview.eval(include_str!("../smoke.js")).unwrap();
            }
        })
        .invoke_handler(tauri::generate_handler![
            appearance,
            profiles,
            history,
            update,
            preview,
            dismiss,
            chats::check_chat,
            bridge::groups,
            bridge::pair_chrome,
            live::desktop_tool,
            live::perform,
            live::live_status,
            live::export_setup,
            live::read_setup,
            trace_step,
            finish_smoke
        ]);
    #[cfg(not(feature = "smoke"))]
    let builder = builder.invoke_handler(tauri::generate_handler![
        appearance,
        profiles,
        history,
        update,
        preview,
        dismiss,
        chats::check_chat,
        bridge::groups,
        bridge::pair_chrome,
        live::desktop_tool,
        live::perform,
        live::live_status,
        live::export_setup,
        live::read_setup
    ]);
    builder
        .build(context)
        .expect("Could not start Profile")
        .run(|_app, _event| {
            #[cfg(all(target_os = "macos", not(feature = "smoke")))]
            if let tauri::RunEvent::Reopen {
                has_visible_windows: false,
                ..
            } = _event
            {
                if let Some(window) = _app.get_webview_window("main") {
                    let _ = window.show();
                    let _ = window.unminimize();
                    let _ = window.set_focus();
                }
            }
        });
}

#[cfg(test)]
mod tests;
