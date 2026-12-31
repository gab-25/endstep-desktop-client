mod support;

use endstep_core::limited::{
    DraftState, Drafter, PoolSource, Printing, idle_warning_at, is_newer, parse_pool, parse_state, printing_of,
    seconds_left,
};
use serde_json::Value;
use support::fixture;

fn json(name: &str) -> Value {
    serde_json::from_str(&fixture(&format!("draft/{name}.json"))).unwrap()
}

fn first() -> DraftState {
    parse_state(&json("draft_state_first")).unwrap()
}

fn after_pick() -> DraftState {
    parse_state(&json("draft_pick")["response"]).unwrap()
}

#[test]
fn stato_iniziale() {
    let s = first();
    assert_eq!(s.pack.len(), 14);
    assert!(s.picks.is_empty());
    assert_eq!(s.pack_number, 0);
    assert_eq!(s.total_picks, 42);
    assert_eq!(s.timer_seconds, 60);
    assert_eq!(s.pick_deadline, None);
    assert_eq!(s.players.len(), 8);
    assert_eq!(s.players[1], Drafter { id: "bot-ai-1".into(), name: "Bot 1".into(), is_bot: true });
    assert!(!s.players[0].is_bot);
    assert_eq!(s.server_now, 1798710163305);
    assert_eq!(s.can_undo, Some(false));
    assert!(!s.is_complete);
    assert_eq!(s.draft_id, "bd6622dd-a504-4fe9-ac9f-ae1d769470d7");
    assert_eq!(s.lobby_id, "0fd287af-9de7-4f62-b8a3-4919d20409af");
}

#[test]
fn risposta_pick_e_ws() {
    let p = after_pick();
    assert_eq!(p.pack.len(), 13);
    assert_eq!(p.picks, vec!["Temporal Conqueror".to_string()]);
    assert!(parse_state(&json("draft_pack_ws")["payload"]).is_some());
}

#[test]
fn fine() {
    let c = parse_state(&json("draft_pick_complete")["response"]).unwrap();
    assert!(c.is_complete);
    assert!(c.pack.is_empty());
    assert_eq!(c.picks.len(), 42);
}

#[test]
fn non_booster() {
    let mut v = json("draft_state_first");
    v["format"] = "winston".into();
    assert!(parse_state(&v).is_none());
    let mut v = json("draft_state_first");
    v.as_object_mut().unwrap().remove("draftId");
    assert!(parse_state(&v).is_none());
    assert!(parse_state(&Value::Null).is_none());
}

#[test]
fn piu_recente() {
    let (a, b) = (first(), after_pick());
    assert!(!is_newer(Some(&b), &a));
    assert!(is_newer(Some(&a), &b));
    assert!(is_newer(Some(&a), &a));
    assert!(is_newer(None, &a));
    let mut other = a.clone();
    other.draft_id = "altro".into();
    assert!(is_newer(Some(&b), &other));
}

#[test]
fn secondi_rimasti() {
    assert_eq!(seconds_left(Some(100_000), 50_000, 1_000, 1_000), Some(50));
    assert_eq!(seconds_left(Some(100_000), 50_000, 1_000, 6_500), Some(45));
    assert_eq!(seconds_left(Some(100_000), 50_000, 1_000, 99_000), Some(0));
    assert_eq!(seconds_left(None, 50_000, 1_000, 1_000), None);
}

#[test]
fn soglia_inattivita() {
    assert_eq!(idle_warning_at(60), 30);
    assert_eq!(idle_warning_at(200), 60);
    assert_eq!(idle_warning_at(0), 0);
}

#[test]
fn pool() {
    let d = parse_pool(&json("draft_pool")).unwrap();
    assert_eq!(d.source, PoolSource::Draft);
    assert_eq!(d.id, "bd6622dd-a504-4fe9-ac9f-ae1d769470d7");
    assert_eq!(d.cards.len(), 42);
    let s = parse_pool(&json("sealed_pool")).unwrap();
    assert_eq!(s.source, PoolSource::Sealed);
    assert_eq!(s.id, "5208555a-4027-46a4-965b-d106d58860da");
    assert_eq!(s.cards.len(), 84);
    let w = parse_pool(&json("sealed_complete_ws")["payload"]).unwrap();
    assert_eq!(w.source, PoolSource::Sealed);
    assert_eq!(w.cards.len(), 84);
    assert!(parse_pool(&serde_json::json!({"pool": []})).is_none());
}

#[test]
fn stampa() {
    let s = first();
    assert_eq!(
        printing_of(&s.art, "Temporal Conqueror"),
        Some(&Printing { set_code: "TRK".into(), collector_number: "219".into() })
    );
    assert_eq!(printing_of(&s.art, "Nessuna"), None);
}

#[test]
fn numeri_decimali() {
    // Da GDScript (JSON.parse_string) i numeri arrivano come decimali.
    let mut v = json("draft_state_first");
    v["serverNow"] = serde_json::json!(1798710163305.0);
    v["pickDeadline"] = serde_json::json!(1798710193305.0);
    v["timerSeconds"] = serde_json::json!(60.0);
    let s = parse_state(&v).unwrap();
    assert_eq!(s.server_now, 1798710163305);
    assert_eq!(s.pick_deadline, Some(1798710193305));
    assert_eq!(s.timer_seconds, 60);
}
