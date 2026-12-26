use super::*;
use crate::launch::{
    decide,
    Activity::{Busy, Idle, Unknown as ActivityUnknown},
    Coordinator,
    Observation::{Different, Matching},
};
use crate::store::*;

fn cs() -> Profile {
    let item = |s: &str| Item {
        id: Uuid::new_v4(),
        kind: "codex".into(),
        label: s.into(),
        target: format!("codex://threads/{}", Uuid::new_v4()),
        layout: "left".into(),
        reuse: "move".into(),
        frames: Default::default(),
        browser: None,
    };
    Profile {
        id: Uuid::new_v4(),
        name: "CS".into(),
        desktop: true,
        days: Some(30),
        items: vec![item("Algorithms"), item("Data structures")],
    }
}
fn save(db: &mut rusqlite::Connection, p: &Profile) -> i64 {
    apply(db, p.id, 0, Edit::Save { setup: p.clone() }, 100).unwrap();
    sessions(db, p.id, 1).unwrap()[0].revision
}
fn local() -> rusqlite::Connection {
    open(std::path::Path::new(":memory:")).unwrap()
}

#[test]
fn restart_restore_and_partial_update() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("test.db");
    let mut db = open(&file).unwrap();
    let mut p = cs();
    let r = save(&mut db, &p);
    let mut item = p.items[0].clone();
    item.layout = "right".into();
    apply(
        &mut db,
        p.id,
        r,
        Edit::Session {
            items: vec![item.clone()],
        },
        105,
    )
    .unwrap();
    drop(db);
    let mut db = open(&file).unwrap();
    let row = list(&db).unwrap().pop().unwrap();
    assert_eq!(row.setup, p);
    assert_eq!(row.current.items, vec![item.clone(), p.items[1].clone()]);
    p.days = None;
    apply(
        &mut db,
        p.id,
        row.current.revision,
        Edit::Save { setup: p.clone() },
        106,
    )
    .unwrap();
    let rev = sessions(&db, p.id, 1).unwrap()[0].revision;
    apply(&mut db, p.id, rev, Edit::Restore { revision: r }, 107).unwrap();
    let h = sessions(&db, p.id, -1).unwrap();
    assert_eq!(h[0].items, p.items);
    assert_eq!(h[1].items[0], item);
    assert_eq!(h.len(), 4);
}
#[test]
fn retention_and_dormancy() {
    let mut db = local();
    let mut a = cs();
    let b = cs();
    let c = cs();
    a.days = None;
    for p in [&a, &b] {
        let r = save(&mut db, p);
        apply(&mut db, p.id, r, Edit::Reset, 101).unwrap();
    }
    let r = save(&mut db, &c);
    let gap = 35 * 86400;
    prune(&db, gap).unwrap();
    for (p, n) in [(&a, 2), (&b, 1), (&c, 1)] {
        assert_eq!(sessions(&db, p.id, -1).unwrap().len(), n);
    }
    apply(&mut db, c.id, r, Edit::Reset, gap).unwrap();
    assert_eq!(sessions(&db, c.id, -1).unwrap().len(), 2);
}
#[test]
fn failed_write_rolls_back_both_records() {
    let mut db = local();
    let mut p = cs();
    let r = save(&mut db, &p);
    db.execute_batch("CREATE TRIGGER fail BEFORE INSERT ON sessions BEGIN SELECT RAISE(ABORT,'interruption'); END;").unwrap();
    p.name = "Changed".into();
    assert!(apply(&mut db, p.id, r, Edit::Save { setup: p }, 104).is_err());
    let row = list(&db).unwrap().pop().unwrap();
    assert_eq!(row.setup.name, "CS");
    assert_eq!(row.current.revision, r);
}
#[test]
fn reject_foreign_stale_or_unsafe_changes() {
    let mut db = local();
    let p = cs();
    let r = save(&mut db, &p);
    let foreign = save(&mut db, &cs());
    for (rev, edit) in [
        (r, Edit::Restore { revision: foreign }),
        (0, Edit::Reset),
        (r, Edit::Session { items: cs().items }),
    ] {
        assert!(apply(&mut db, p.id, rev, edit, 101).is_err());
    }
    let mut invalid = p.clone();
    invalid.items[0].target = "codex://threads/new".into();
    assert!(apply(&mut db, p.id, r, Edit::Save { setup: invalid }, 105).is_err());
    assert_eq!(sessions(&db, p.id, -1).unwrap().len(), 1)
}
#[test]
fn same_profile_joins_and_late_completion_cannot_end_new_run() {
    let mut engine = Coordinator::default();
    let p = cs();
    let a = engine.begin(p.id, &p.items, "matching").unwrap();
    assert_eq!(
        engine.begin(p.id, &p.items, "active").unwrap().token,
        a.token
    );
    assert_eq!(a.rows.len(), 2);
    engine.end(p.id, a.token);
    let b = engine.begin(p.id, &p.items, "active").unwrap();
    engine.end(p.id, a.token);
    assert_ne!(a.token, b.token);
    assert_eq!(
        b.token,
        engine.begin(p.id, &p.items, "matching").unwrap().token
    );
}
#[test]
fn never_automatically_repurpose_chat() {
    let p = cs();
    let i = &p.items[0];
    for (a, b) in [(Busy, Idle), (Idle, Busy), (Busy, ActivityUnknown)] {
        assert_eq!(decide(i, Matching, a, b), "Protect running conversation");
    }
    assert_eq!(
        decide(i, Matching, Idle, ActivityUnknown),
        "Protect and inspect"
    );
    assert_eq!(
        decide(i, Different, Idle, Idle),
        "Ask before switching chat"
    );
    assert_eq!(decide(i, Matching, Idle, Idle), "Move verified match");
}

#[test]
fn changing_settings_keeps_restored_windows() {
    let mut db = local();
    let mut p = cs();
    let initial = save(&mut db, &p);
    p.items.pop();
    apply(&mut db, p.id, initial, Edit::Save { setup: p.clone() }, 102).unwrap();
    let r = sessions(&db, p.id, 1).unwrap()[0].revision;
    apply(&mut db, p.id, r, Edit::Restore { revision: initial }, 105).unwrap();
    p.desktop = false;
    let r = sessions(&db, p.id, 1).unwrap()[0].revision;
    apply(&mut db, p.id, r, Edit::Save { setup: p }, 110).unwrap();
    let record = list(&db).unwrap().pop().unwrap();
    assert_eq!(record.setup.items.len(), 1);
    assert_eq!(record.current.items.len(), 2);
    assert_eq!(record.current.items[1].reuse, "ask");
}

#[test]
fn transfer_creates_fresh_ids_resets_consent_and_drops_browser_pairings() {
    let mut p = cs();
    p.items[0].kind = "chrome".into();
    p.items[0].target = "CS".into();
    p.items[0].browser = Some(Browser {
        source: Some(Uuid::new_v4()),
        urls: vec!["https://example.org".into()],
        tracking: "group".into(),
        empty: false,
    });
    let raw = serde_json::json!({"version":1,"setup":p});
    let new = live::read_setup(raw.to_string()).unwrap();
    assert_ne!(new.id, p.id);
    assert_ne!(new.items[0].id, p.items[0].id);
    assert!(new.items[0].browser.as_ref().unwrap().source.is_none());
    assert!(new.items.iter().all(|i| i.reuse == "ask"));
    let mut invalid = raw;
    invalid["version"] = serde_json::json!(2);
    assert!(live::read_setup(invalid.to_string()).is_err());
}
#[test]
fn ignore_invalid_frame_data_and_nonweb_tabs() {
    let mut item = cs().items.remove(0);
    item.frames
        .insert("1440x900@0,0".into(), [0., 0., 0., 0.5, 1.]);
    assert!(validate(&[item.clone()]).is_ok());
    item.frames
        .insert("1440x900@0,0".into(), [0., 0., 0., -1., 1.]);
    assert!(validate(&[item]).is_err());
    assert!(!web_url("javascript:alert(1)"));
    assert!(!web_url("https://me:secret@example.org/"));
}
