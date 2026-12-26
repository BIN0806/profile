use crate::store::{Item, Result};
use serde::Serialize;
use std::collections::HashMap;
use uuid::Uuid;

#[derive(Default)]
pub struct Coordinator(HashMap<Uuid, Preview>);

#[derive(Clone, Serialize)]
pub struct Preview {
    pub token: Uuid,
    pub rows: Vec<Row>,
}
#[derive(Clone, Serialize)]
pub struct Row {
    pub id: Uuid,
    pub label: String,
    pub decision: String,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Activity {
    Unknown,
    Idle,
    Busy,
}
#[derive(Clone, Copy)]
pub enum Observation {
    Missing,
    Matching,
    Different,
    Failed,
    Unknown,
}

pub fn decide(
    item: &Item,
    window: Observation,
    server: Activity,
    accessibility: Activity,
) -> &'static str {
    use Observation::*;
    match window {
        Missing => return "Request a new window",
        Failed => return "Retry only this window",
        Unknown => return "Protect and inspect",
        _ => (),
    }
    if item.kind == "codex" {
        if [server, accessibility].contains(&Activity::Busy) {
            return "Protect running conversation";
        }
        if server != Activity::Idle || accessibility != Activity::Idle {
            return "Protect and inspect";
        }
        if matches!(window, Different) {
            return "Ask before switching chat";
        }
    }
    if matches!(window, Different) && ["note", "workspace"].contains(&item.kind.as_str()) {
        return "Ask before changing workspace";
    }
    if matches!(window, Different) {
        return "Request a new window";
    }
    match item.reuse.as_str() {
        "move" => "Move verified match",
        "leave" => "Keep in place",
        _ => "Ask before moving",
    }
}

impl Coordinator {
    pub fn begin(&mut self, id: Uuid, items: &[Item], scenario: &str) -> Result<Preview> {
        if let Some(plan) = self.0.get(&id) {
            return Ok(plan.clone());
        }
        use Activity::*;
        let (window, server, ax) = match scenario {
            "missing" => (Observation::Missing, Unknown, Unknown),
            "matching" => (Observation::Matching, Idle, Idle),
            "different" => (Observation::Different, Idle, Idle),
            "active" => (Observation::Matching, Busy, Unknown),
            "unknown" => (Observation::Unknown, Unknown, Unknown),
            "failed" => (Observation::Failed, Unknown, Unknown),
            _ => return Err("Unsupported preview.".into()),
        };
        let rows = items
            .iter()
            .map(|item| Row {
                id: item.id,
                label: item.label.clone(),
                decision: decide(item, window, server, ax).into(),
            })
            .collect();
        let preview = Preview {
            token: Uuid::new_v4(),
            rows,
        };
        self.0.insert(id, preview.clone());
        Ok(preview)
    }
    pub fn end(&mut self, id: Uuid, token: Uuid) {
        if self.0.get(&id).is_some_and(|p| p.token == token) {
            self.0.remove(&id);
        }
    }
}
