mod support;

use endstep_core::json;
use endstep_core::protocol::models::{Card, GameState};
use serde_json::{Value, json};

fn load() -> Value {
    json::parse(&support::fixture("game_state_initial.json")).unwrap()
}

#[test]
fn game_state_parses_fixture() {
    let d = load();
    let gs = GameState::from_value(&d).unwrap();
    assert_eq!(gs.players.len(), 2);
    assert_eq!(gs.players[0].life, 20);
    assert_eq!(gs.turn_number, 0);
    let p = gs.pending_action.as_ref().unwrap();
    assert_eq!(p.r#type, "YES_NO");
    assert_eq!(p.string_options, json!(["Play first", "Draw first"]));
    assert_eq!(p.prompt_version, 1);
    assert_eq!(p.min_count, d["pendingAction"].get("min").and_then(Value::as_i64).unwrap_or(0));
    assert_eq!(p.max_count, d["pendingAction"].get("max").and_then(Value::as_i64).unwrap_or(0));
}

#[test]
fn hidden_card_detected() {
    assert!(Card::from_value(&json!({"id": 3, "name": "Hidden card", "faceDown": true})).is_hidden());
    assert!(Card::from_value(&json!({"id": 4, "name": "", "faceDown": true})).is_hidden());
    assert!(!Card::from_value(&json!({"id": 5, "name": "Island"})).is_hidden());
}

#[test]
fn game_state_rejects_missing_players() {
    assert!(GameState::from_value(&json!({"gameId": "x"})).is_none());
    assert!(GameState::from_value(&json!({"players": []})).is_none());
    assert!(GameState::from_value(&json!({"gameId": "x", "players": "no"})).is_none());
}

#[test]
fn cards_are_parsed() {
    let mut d = load();
    d["players"][0]["hand"] = json!([{"id": "7", "name": "Island", "power": "2", "tapped": true, "types": ["Land"]}]);
    let gs = GameState::from_value(&d).unwrap();
    let c = &gs.players[0].hand[0];
    assert_eq!(c.id, 7);
    assert_eq!(c.power, 2);
    assert!(c.tapped);
    assert_eq!(c.types, json!(["Land"]));
}

#[test]
fn card_ids_as_float_or_string() {
    for id in [json!(3.0), json!("3")] {
        assert_eq!(Card::from_value(&json!({"id": id})).id, 3);
    }
    assert_eq!(Card::from_value(&json!({"id": 1010000007})).id, 1010000007);
}

#[test]
fn card_defaults_and_counters() {
    let c = Card::from_value(&json!({"counters": [1], "types": "x"}));
    assert_eq!(c.counters, json!([1]));
    assert_eq!(c.types, json!([]));
    assert_eq!(Card::from_value(&json!({"counters": "x"})).counters, json!({}));
}

#[test]
fn four_player_fixture() {
    let gs = GameState::from_value(&json::parse(&support::fixture("game_state_4p.json")).unwrap()).unwrap();
    assert_eq!(gs.players.len(), 4);
}
