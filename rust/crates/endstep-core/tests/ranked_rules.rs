//! Regole pure del draft classificato (`endstep_core::ranked`).
mod support;

use endstep_core::ranked::*;
use serde_json::{Value, json};

fn fx(name: &str) -> Value {
    serde_json::from_str(&support::fixture(&format!("ranked/{name}.json"))).unwrap()
}

const BEFORE: i64 = 1_798_804_800_000; // 2027-01-01T12:00:00Z
const AFTER: i64 = BEFORE + 120_000;

#[test]
fn stato_della_pagina() {
    assert_eq!(page_state(&fx("hub_guest")), "offer");
    assert_eq!(page_state(&fx("hub_pod_bundle")), "pod");
    assert_eq!(page_state(&fx("hub_run_drafting_bundle")), "drafting");
    assert_eq!(page_state(&fx("hub_run_building_bundle")), "building");
    assert_eq!(page_state(&fx("hub_run_ready_bundle")), "ready");
    assert_eq!(page_state(&fx("hub_run_looking_bundle")), "looking");
    assert_eq!(page_state(&fx("hub_run_playing_bundle")), "playing");
    assert_eq!(page_state(&fx("hub_run_settling_bundle")), "settling");
}

#[test]
fn precedenza_settling_su_tutto() {
    // la fixture settling ha anche queuedSince e uno slot matched
    let h = fx("hub_run_settling_bundle");
    assert!(h["run"]["queuedSince"].is_string());
    assert_eq!(page_state(&h), "settling");
    // playing batte looking
    let mut p = fx("hub_run_playing_bundle");
    p["run"]["queuedSince"] = json!("2027-01-01T12:00:00.000Z");
    assert_eq!(page_state(&p), "playing");
}

#[test]
fn vista_della_pagina() {
    assert_eq!(page_view(&fx("hub_guest")), "closed");
    let mut pod = fx("hub_pod_bundle");
    pod["entry"] = json!({"code": "guest_username", "error": "x"});
    assert_eq!(page_view(&pod), "run"); // pod batte entry
    assert_eq!(page_view(&fx("hub_no_products_bundle")), "empty");
    assert_eq!(page_view(&fx("hub_recent_bundle")), "products");
}

#[test]
fn ritmo() {
    assert_eq!(poll_seconds(&fx("hub_guest")), 30);
    assert_eq!(poll_seconds(&fx("hub_pod_bundle")), 3);
    assert_eq!(poll_seconds(&fx("hub_run_ready_bundle")), 30);
    assert_eq!(poll_seconds(&fx("hub_run_playing_bundle")), 3);
    assert_eq!(poll_seconds(&fx("hub_run_looking_bundle")), 3);
    assert_eq!(poll_seconds(&fx("hub_run_drafting_bundle")), 3);
    assert_eq!(poll_seconds(&fx("hub_run_building_bundle")), 30);
}

#[test]
fn avvisi_di_chiusura() {
    let n = entry_notice(&fx("hub_guest")).unwrap();
    assert_eq!(n.title, "Ranked isn’t open to you yet");
    assert!(n.settings);
    assert_eq!(n.error, "Ranked needs a named account. Choose a username first. Open tables below are open to everyone.");
    let n = entry_notice(&fx("hub_named")).unwrap();
    assert!(!n.settings);
    assert_eq!(n.title, "Ranked isn’t open to you yet");
    assert_eq!(entry_notice(&fx("hub_closed_disabled_bundle")).unwrap().title, "Ranked is closed right now");
    let t = json!({"entry": {"code": "restricted", "error": "e"}});
    assert_eq!(entry_notice(&t).unwrap().title, "Ranked is in testing");
    let t = json!({"entry": {"code": "no_credential", "error": "e"}});
    assert!(entry_notice(&t).unwrap().settings);
    assert!(entry_notice(&fx("hub_recent_bundle")).is_none());
}

#[test]
fn costo_di_uscita() {
    assert_eq!(leave_text(&json!({"leaveCostNow": -12.4, "leaveQuote": {"free": false}})), "Leaving now costs 12 rating");
    assert_eq!(leave_text(&json!({"leaveCostNow": -1234.0})), "Leaving now costs 1,234 rating");
    assert_eq!(leave_text(&json!({"leaveCostNow": 0})), "Leaving now costs no rating");
    assert_eq!(
        leave_text(&json!({"leaveCostNow": -30, "leaveQuote": {"free": true}})),
        "Leaving now is free: it uses your free leave."
    );
}

#[test]
fn applica_la_run() {
    let mut h = fx("hub_guest");
    let active = fx("hub_run_ready_bundle")["run"].clone();
    apply_run(&mut h, active.clone());
    assert_eq!(h["run"], active);
    let mut settled = active.clone();
    settled["status"] = json!("settled");
    apply_run(&mut h, settled.clone());
    assert!(h["run"].is_null());
    assert_eq!(h["recent"][0]["id"], settled["id"]);
    let mut v = fx("hub_recent_bundle");
    let mut void = active;
    void["status"] = json!("void");
    void["id"] = json!("nuova");
    apply_run(&mut v, void);
    assert_eq!(v["recent"][0]["id"], "nuova");
    assert_eq!(v["recent"].as_array().unwrap().len(), 3);
}

#[test]
fn slot_in_corso() {
    let s = live_slot(&fx("hub_run_playing_bundle")["run"]).unwrap();
    assert_eq!(s, (1, "m-1111".to_string(), "4242".to_string()));
    let s = live_slot(&fx("hub_run_playing_dbid_bundle")["run"]).unwrap();
    assert_eq!(s, (1, String::new(), "4242".to_string()));
    assert!(live_slot(&fx("hub_run_ready_bundle")["run"]).is_none());
}

#[test]
fn conferma_aperta() {
    let h = fx("hub_pod_ready_bundle");
    assert_eq!(open_ready_check(&h, BEFORE).unwrap()["kind"], "pod");
    assert!(open_ready_check(&h, AFTER).is_none());
    let mut c = h.clone();
    c["readyCheck"]["confirmed"] = json!(true);
    assert!(open_ready_check(&c, BEFORE).is_none());
    assert!(open_ready_check(&fx("hub_guest"), BEFORE).is_none());
}

#[test]
fn tempo_mancante() {
    assert_eq!(ms_until("2027-01-01T12:01:00.000Z", BEFORE), Some(60_000));
    assert_eq!(ms_until("2027-01-01T12:00:00Z", AFTER), Some(-120_000));
    assert_eq!(ms_until("non una data", BEFORE), None);
}

#[test]
fn hub_parziale() {
    assert_eq!(page_state(&json!({})), "offer");
    assert_eq!(page_view(&json!({})), "empty");
    assert_eq!(poll_seconds(&json!({})), 30);
    let r = json!({"run": {"status": "active"}});
    assert_eq!(page_state(&r), "ready");
    assert_eq!(record(&r["run"]), (0, 0, 0));
    assert!(live_slot(&json!({"slots": "x"})).is_none());
    assert_eq!(leave_text(&json!({})), "Leaving now costs no rating");
}

#[test]
fn prodotto() {
    let h = fx("hub_guest");
    let id = h["products"][0]["id"].as_str().unwrap().to_string();
    assert_eq!(product_of(&h, &id).unwrap()["name"], "Vintage Cube");
    assert!(product_of(&h, "altro").is_none());
}

#[test]
fn risultato() {
    assert_eq!(record(&fx("hub_recent_bundle")["recent"][0]), (2, 1, 0));
}
