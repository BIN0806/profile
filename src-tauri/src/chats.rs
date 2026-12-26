//! Resolve only the requested local IDs. No messages, tool calls or history enter the workspace DB.
use crate::store::{Item, Result};
use serde_json::{json, Value};
use std::{
    collections::HashMap,
    io::{BufRead, BufReader, Read, Write},
    path::Path,
    process::{Command, Stdio},
    sync::mpsc,
    time::Duration,
};
use uuid::Uuid;

fn parse(link: &str) -> Option<Uuid> {
    let key = link.strip_prefix("codex://threads/")?;
    let id = Uuid::parse_str(key).ok()?;
    (id.hyphenated().to_string().eq_ignore_ascii_case(key) && !id.is_nil()).then_some(id)
}

fn metadata(thread: &Value, id: Uuid, live: bool) -> Option<Value> {
    let observed = Uuid::parse_str(thread["id"].as_str()?).ok()?;
    let title = thread["name"].as_str()?.trim();
    if id != observed
        || title.is_empty()
        || title.len() > 512
        || title.chars().any(char::is_control)
    {
        return None;
    }
    let activity = match thread["status"]["type"].as_str() {
        Some("active") => "active",
        Some("idle") if live => "idle",
        _ => "unknown",
    };
    Some(json!({"id":id,"title":title,"activity":activity}))
}
fn read_many(ids: Vec<Uuid>, live: bool) -> HashMap<Uuid, Value> {
    let mut found = HashMap::new();
    let names = [
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "/Applications/Codex.app/Contents/Resources/codex",
        "/Applications/ChatGPT.app/Contents/Resources/codex",
        "/opt/homebrew/bin/codex",
        "/usr/local/bin/codex",
    ];
    let Some(binary) = names.iter().find(|p| Path::new(p).is_file()) else {
        return found;
    };
    let mut cmd = Command::new(binary);
    cmd.arg("app-server");
    if live {
        cmd.arg("proxy");
    } else {
        cmd.args(["--listen", "stdio://"]);
    }
    if let Some(home) = std::env::var_os("HOME") {
        cmd.current_dir(home);
    }
    let Ok(mut child) = cmd
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    else {
        return found;
    };
    let mut input = child.stdin.take().unwrap();
    let output = child.stdout.take().unwrap();
    let (tx, rx) = mpsc::channel();
    let expected = ids.clone();
    std::thread::spawn(move || {
        let mut stream = BufReader::new(output);
        let mut line = Vec::new();
        loop {
            line.clear();
            if !matches!(stream.by_ref().take(2_000_000).read_until(b'\n',&mut line),Ok(n) if n>0 && n<2_000_000)
            {
                break;
            }
            let Ok(reply) = serde_json::from_slice::<Value>(&line) else {
                continue;
            };
            if reply.get("method").is_some() {
                continue;
            }
            let Some(n) = reply["id"].as_u64() else {
                continue;
            };
            if n == 0 {
                if tx.send((0, None)).is_err() {
                    break;
                }
            } else if let Some(id) = expected.get(n as usize - 1) {
                let value = metadata(&reply["result"]["thread"], *id, live);
                if tx.send((n, value)).is_err() {
                    break;
                }
            }
        }
    });
    let deadline = std::time::Instant::now() + Duration::from_secs(if live { 3 } else { 8 });
    let timeout = || deadline.saturating_duration_since(std::time::Instant::now());
    let init = json!({"id":0,"method":"initialize","params":{"clientInfo":{"name":"profile-workspace","version":env!("CARGO_PKG_VERSION")}}});
    if writeln!(input, "{init}").is_ok() && matches!(rx.recv_timeout(timeout()), Ok((0, _))) {
        let _ = writeln!(input, "{}", json!({"method":"initialized","params":{}}));
        for (i, id) in ids.iter().enumerate() {
            let request = json!({"id":i+1,"method":"thread/read","params":{"threadId":id,"includeTurns":false}});
            if writeln!(input, "{request}").is_err() {
                break;
            }
        }
        for _ in 0..ids.len() {
            let Ok((n, result)) = rx.recv_timeout(timeout()) else {
                break;
            };
            if let Some(m) = result {
                found.insert(ids[n as usize - 1], m);
            }
        }
    }
    drop(input);
    // Only stop our own short-lived metadata client, never the desktop app or an active turn.
    for _ in 0..10 {
        if matches!(child.try_wait(), Ok(Some(_))) {
            return found;
        }
        std::thread::sleep(Duration::from_millis(25));
    }
    let _ = child.kill();
    let _ = child.wait();
    found
}
fn resolve(ids: Vec<Uuid>) -> HashMap<Uuid, Value> {
    if ids.is_empty() || !cfg!(target_os = "macos") {
        return HashMap::new();
    }
    let mut result = read_many(ids.clone(), true);
    let other: Vec<_> = ids
        .into_iter()
        .filter(|id| !result.contains_key(id))
        .collect();
    if !other.is_empty() {
        result.extend(read_many(other, false));
    }
    result
}

pub fn map(items: &[Item]) -> HashMap<Uuid, Value> {
    let targets: Vec<_> = items
        .iter()
        .filter(|i| i.kind == "codex")
        .filter_map(|i| parse(&i.target).map(|t| (i.id, t)))
        .collect();
    let records = resolve(targets.iter().map(|(_, t)| *t).collect());
    targets
        .into_iter()
        .filter_map(|(key, t)| records.get(&t).cloned().map(|m| (key, m)))
        .collect()
}

#[tauri::command]
pub async fn check_chat(link: String) -> Result<Value> {
    let id = parse(&link).ok_or("Paste the complete local chat link from Codex.")?;
    tauri::async_runtime::spawn_blocking(move || {
        resolve(vec![id]).remove(&id).ok_or_else(|| {
            "Could not identify this local chat. Check its link, title and account.".to_owned()
        })
    })
    .await
    .map_err(|_| "Chat lookup interrupted.".to_string())?
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn strict_chat_uri_and_minimal_reply() {
        let id = Uuid::new_v4();
        let link = format!("codex://threads/{id}");
        assert_eq!(parse(&link), Some(id));
        assert!(parse(&(link + "?next=x")).is_none());
        let chat =
            json!({"name":"Data structures","id":id,"preview":"private","status":{"type":"idle"}});
        assert!(metadata(&chat, Uuid::new_v4(), true).is_none());
        assert_eq!(metadata(&chat, id, false).unwrap()["activity"], "unknown");
        assert_eq!(
            metadata(&chat, id, true).unwrap(),
            json!({"title":"Data structures","id":id,"activity":"idle"})
        );
    }
    #[test]
    fn disposable_metadata_lookup() {
        let Ok(folder) = std::env::var("PROFILE_LAB") else {
            return;
        };
        assert!(folder.starts_with("profile-lab.") && !folder.contains('/'));
        let file = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../.build")
            .join(&folder)
            .join("fixture-threads.json");
        let raw: Value = serde_json::from_slice(&std::fs::read(file).unwrap()).unwrap();
        let ids = raw["entries"]
            .as_array()
            .unwrap()
            .iter()
            .map(|e| Uuid::parse_str(e["id"].as_str().unwrap()).unwrap())
            .collect();
        let found = resolve(ids);
        assert_eq!(found.len(), 2);
        for v in found.values() {
            assert!(v["title"] == "Profile • Phase 0 fixture" && v.get("preview").is_none());
        }
    }
}
