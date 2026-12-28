//! Win32 pilot. Only position a window whose process this instance started.
use crate::store::{self, Result};
use serde_json::{json, Value};
use std::{
    path::Path,
    process::Command,
    ptr::{null, null_mut},
    thread::sleep,
    time::Duration,
};
use windows_sys::Win32::{
    Foundation::{CloseHandle, FILETIME, HWND, RECT},
    System::Threading::{GetProcessTimes, OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION},
    UI::{Shell::ShellExecuteW, WindowsAndMessaging::*},
};

fn process_start(pid: u32) -> Option<u64> {
    unsafe {
        let handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
        if handle.is_null() {
            return None;
        }
        let (mut created, mut end, mut kernel, mut user) = (
            FILETIME::default(),
            FILETIME::default(),
            FILETIME::default(),
            FILETIME::default(),
        );
        let ok = GetProcessTimes(handle, &mut created, &mut end, &mut kernel, &mut user);
        CloseHandle(handle);
        (ok != 0).then_some(((created.dwHighDateTime as u64) << 32) | created.dwLowDateTime as u64)
    }
}
fn belongs(win: HWND, pid: u32) -> bool {
    unsafe {
        let mut observed = 0;
        GetWindowThreadProcessId(win, &mut observed) != 0
            && observed == pid
            && IsWindowVisible(win) != 0
            && GetWindow(win, GW_OWNER).is_null()
    }
}
unsafe extern "system" fn collect(win: HWND, param: isize) -> i32 {
    // EnumWindows invokes this synchronously on the calling thread.
    let (pid, windows) = &mut *(param as *mut (u32, Vec<HWND>));
    if belongs(win, *pid) {
        windows.push(win)
    }
    1
}
fn only_window(pid: u32) -> Option<HWND> {
    let mut entries = (pid, Vec::<HWND>::new());
    if unsafe {
        EnumWindows(
            Some(collect),
            (&mut entries as *mut (u32, Vec<HWND>)) as isize,
        )
    } == 0
    {
        return None;
    }
    if entries.1.len() == 1 {
        entries.1.pop()
    } else {
        None
    }
}
fn show_document(kind: &str, target: &str) -> Result<()> {
    let file = Path::new(target);
    let ext = file
        .extension()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    let local = file.is_absolute()
        && target.as_bytes().get(1) == Some(&b':')
        && !target.get(2..).unwrap_or("").contains(':');
    let safe = match kind {
        "url" => store::web_url(target),
        "folder" => local && file.is_dir(),
        "file" => {
            local
                && file.is_file()
                && [
                    "txt", "pdf", "md", "png", "jpeg", "jpg", "docx", "xlsx", "pptx",
                ]
                .contains(&ext.as_str())
        }
        _ => false,
    };
    if !safe {
        return Err(
            "Choose a local document, folder or web address supported by the Windows pilot.".into(),
        );
    }
    let value: Vec<_> = target.encode_utf16().chain([0]).collect();
    let outcome = unsafe {
        ShellExecuteW(
            null_mut(),
            null(),
            value.as_ptr(),
            null(),
            null(),
            SW_SHOWNORMAL,
        )
    };
    if outcome as isize <= 32 {
        return Err("Windows could not open this reference.".into());
    }
    Ok(())
}
fn frame(win: HWND) -> Result<RECT> {
    let mut r = RECT::default();
    if unsafe { IsIconic(win) != 0 || IsZoomed(win) != 0 || GetWindowRect(win, &mut r) == 0 } {
        return Err("Restore this window before capturing or moving it.".into());
    }
    Ok(r)
}
fn task(input: &Value, i: &Value, display: &str, work: &RECT, row: &mut Value) -> Result<()> {
    let kind = i["kind"].as_str().ok_or("Missing resource type.")?;
    let target = i["target"].as_str().ok_or("Missing reference.")?;
    if kind == "codex" {
        row["state"] = json!("left");
        row["message"] = json!("Native chat identity is unknown. Inspect Codex manually.");
        return Ok(());
    }
    let capture = input["action"] == "capture";
    if kind != "app" {
        if !capture {
            show_document(kind, target)?;
        }
        row["state"] = json!("left");
        row["message"] = json!("Requested the associated app. Window ownership is unverified.");
        return Ok(());
    }
    let key = i["id"].as_str().ok_or("Missing ID.")?;
    let b = &input["bindings"][key];
    let (pid, started, win) = if let (Some(pid), Some(created), Some(number)) = (
        b["pid"].as_u64(),
        b["started"].as_u64(),
        b["number"].as_u64(),
    ) {
        (pid as u32, created, number as HWND)
    } else {
        if capture {
            return Err("No linked application.".into());
        }
        let path = Path::new(target);
        let name = path
            .file_name()
            .and_then(|x| x.to_str())
            .unwrap_or("")
            .to_ascii_lowercase();
        if !path.is_absolute()
            || target.as_bytes().get(1) != Some(&b':')
            || !name.ends_with(".exe")
            || !path.is_file()
            || ["profile-desktop.exe", "codex.exe", "obsidian.exe"].contains(&name.as_str())
        {
            return Err("Choose an installed Windows application by its full .exe path.".into());
        }
        let mut child = Command::new(path)
            .spawn()
            .map_err(|_| "Windows could not start this app.")?;
        let pid = child.id();
        let created = process_start(pid).ok_or("Unable to verify the new process.")?;
        let mut stable = None;
        for _ in 0..30 {
            sleep(Duration::from_millis(200));
            if child.try_wait().ok().flatten().is_some() {
                return Err(
                    "The application handed off to another process. No window was moved.".into(),
                );
            }
            let w = only_window(pid);
            if w.is_some() && w == stable {
                break;
            }
            stable = w;
        }
        (
            pid,
            created,
            stable.ok_or("No unique new window. Inspect the app.")?,
        )
    };
    let confirmed = || process_start(pid) == Some(started) && belongs(win, pid);
    if !confirmed() {
        return Err("The linked process or window changed. Inspect it before resuming.".into());
    }
    row["binding"] = json!({"pid":pid,"started":started,"number":win as usize});
    let w = (work.right - work.left) as f64;
    let h = (work.bottom - work.top) as f64;
    let before = frame(win)?;
    if capture {
        row["frame"] = json!([
            0,
            (before.left - work.left) as f64 / w,
            (before.top - work.top) as f64 / h,
            (before.right - before.left) as f64 / w,
            (before.bottom - before.top) as f64 / h
        ])
    } else {
        let preset = match i["layout"].as_str().unwrap_or("") {
            "left" => Some([0., 0., 0., 0.5, 1.]),
            "right" => Some([0., 0.5, 0., 0.5, 1.]),
            "full" => Some([0., 0., 0., 1., 1.]),
            "topLeft" => Some([0., 0., 0., 0.5, 0.5]),
            "bottomLeft" => Some([0., 0., 0.5, 0.5, 0.5]),
            "topRight" => Some([0., 0.5, 0., 0.5, 0.5]),
            "bottomRight" => Some([0., 0.5, 0.5, 0.5, 0.5]),
            _ => None,
        };
        if let Some(v) = serde_json::from_value::<[f64; 5]>(i["frames"][display].clone())
            .ok()
            .or(preset)
        {
            let width = (v[3] * w).max(160.).min(w) as i32;
            let height = (v[4] * h).max(100.).min(h) as i32;
            let x = (work.left + (v[1] * w) as i32).clamp(work.left, work.right - width);
            let y = (work.top + (v[2] * h) as i32).clamp(work.top, work.bottom - height);
            if !confirmed()
                || unsafe {
                    SetWindowPos(
                        win,
                        null_mut(),
                        x,
                        y,
                        width,
                        height,
                        SWP_NOACTIVATE | SWP_NOZORDER,
                    )
                } == 0
            {
                return Err("Windows denied placement.".into());
            }
            let r = frame(win)?;
            if !confirmed()
                || [
                    r.left - x,
                    r.top - y,
                    r.right - x - width,
                    r.bottom - y - height,
                ]
                .iter()
                .any(|d| d.abs() > 10)
            {
                return Err("Windows did not keep the requested position.".into());
            }
        }
    }
    row["state"] = json!("ready");
    row["message"] = json!("Application window verified.");
    Ok(())
}
pub fn helper(input: Value) -> Result<Value> {
    if input["action"] == "status" {
        return Ok(json!({"message":"Windows pilot · Local app windows on the current desktop."}));
    }
    if input["desktop"] == true && input["action"] == "launch" {
        return Ok(
            json!({"blocked":"Virtual desktop switching is unavailable in this Windows pilot.","desktopBlocked":true}),
        );
    }
    let mut work = RECT::default();
    if unsafe { SystemParametersInfoW(SPI_GETWORKAREA, 0, (&mut work as *mut RECT).cast(), 0) } == 0
    {
        return Err("No Windows work area.".into());
    }
    let display = format!(
        "{}x{}@{},{}",
        work.right - work.left,
        work.bottom - work.top,
        work.left,
        work.top
    );
    if input["action"] == "display" {
        return Ok(json!({"display": display}));
    }
    let mut rows = vec![];
    for i in input["items"].as_array().ok_or("Missing items.")? {
        let mut row = json!({"id":i["id"],"state":"attention"});
        if let Err(e) = task(&input, i, &display, &work, &mut row) {
            row["message"] = json!(e)
        }
        rows.push(row)
    }
    Ok(json!({"rows":rows,"display":display}))
}
