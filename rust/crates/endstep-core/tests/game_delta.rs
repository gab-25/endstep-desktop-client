mod support;

use endstep_core::protocol::game_delta;
use serde_json::{Value, json};

fn base() -> Value {
    serde_json::from_str(&support::fixture("game_state_initial.json")).unwrap()
}

#[test]
fn hashv2_state_players_and_pending() {
    let b = base();
    let seq = b["sequenceNumber"].as_f64().unwrap() as i64;
    let mut d = json!({"baseSeq": seq, "hashV": 2, "pendingAction": {"type": "PRIORITY", "promptVersion": 9},
        "patch": {"state": {"turnNumber": 3, "sequenceNumber": seq + 1}, "players": [{"i": 0, "life": 11}]}});
    let n = game_delta::apply(&b, &d).unwrap();
    assert_eq!(n["turnNumber"], json!(3));
    assert_eq!(n["sequenceNumber"], json!(seq + 1));
    assert_eq!(n["players"][0]["life"], json!(11));
    assert_eq!(n["players"][1]["life"], b["players"][1]["life"]);
    assert_eq!(n["pendingAction"]["promptVersion"], json!(9));
    assert_eq!(n["players"][0]["name"], b["players"][0]["name"]);
    d.as_object_mut().unwrap().remove("pendingAction");
    assert!(game_delta::apply(&b, &d).unwrap().get("pendingAction").is_none());
}

#[test]
fn hashv4_zones_stack_priv() {
    let mut b = base();
    b["players"][0]["hand"] = json!([{"id": "h1", "name": "A"}]);
    b["players"][0]["graveyard"] = json!([]);
    let mut d = json!({"baseSeq": 123, "hashV": 4, "patch": {"state": {},
        "stack": {"a": [{"v": {"id": "s1", "name": "Bolt"}}]},
        "zones": [{"i": 0, "graveyard": {"a": [{"v": {"id": "g1", "name": "Swamp"}}]}}],
        "priv": {"players": [{"i": 0, "set": {"hand": [{"id": "h2", "name": "B"}], "life": 1}, "unset": ["libraryTop"]}],
            "keywordReminders": {"x": 1}}}});
    let n = game_delta::apply(&b, &d).unwrap();
    assert_eq!(n["stack"][0]["name"], json!("Bolt"));
    assert_eq!(n["players"][0]["graveyard"][0]["name"], json!("Swamp"));
    assert_eq!(n["players"][0]["hand"][0]["id"], json!("h2"));
    assert_ne!(n["players"][0]["life"], json!(1));
    assert_eq!(n["keywordReminders"], json!({"x": 1}));
    d["hashV"] = json!(2);
    assert_eq!(game_delta::apply(&b, &d).unwrap()["stack"], b["stack"]);
}

#[test]
fn keyword_reminders_null_removes() {
    let mut b = base();
    b["keywordReminders"] = json!({"x": 1});
    let d = json!({"hashV": 3, "patch": {"priv": {"keywordReminders": null}}});
    assert!(game_delta::apply(&b, &d).unwrap().get("keywordReminders").is_none());
}

#[test]
fn unknown_or_malformed_returns_none() {
    let b = base();
    assert!(game_delta::apply(&b, &json!({"hashV": 9, "patch": {}})).is_none());
    assert!(game_delta::apply(&b, &json!({"hashV": 2})).is_none());
    assert!(game_delta::apply(&b, &json!({"hashV": 4, "patch": {"stack": {"a": [1]}}})).is_none());
    assert!(game_delta::apply(&b, &json!({"hashV": 4, "patch": {"stack": {"zz": 1}}})).is_none());
}

#[test]
fn game_delta_with_wrong_types_returns_none_or_ignores() {
    let b = base();
    // Tipi sbagliati: come la versione GDScript, i campi non validi si ignorano senza panic.
    assert!(game_delta::apply(&b, &json!({"hashV": "x", "patch": {}})).is_none());
    let n = game_delta::apply(&b, &json!({"hashV": 4, "patch": {"state": 5, "players": "no", "zones": {"i": 0}, "priv": [1]}})).unwrap();
    assert_eq!(n["players"], b["players"]);
}
