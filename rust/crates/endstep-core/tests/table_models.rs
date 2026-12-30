mod support;

use endstep_core::json;
use endstep_core::protocol::models::TableInfo;
use serde_json::{Value, json};

const HOST: &str = "00000000-0000-4000-8000-000000000028";
const GUEST: &str = "00000000-0000-4000-8000-000000000033";
const DECK: &str = "00000000-0000-4000-8000-000000000002";

fn load(name: &str) -> Value {
    json::parse(&support::fixture(&format!("lobby/{name}"))).unwrap()
}

#[test]
fn table_from_create_response() {
    let d = load("lobby_create.json");
    let t = TableInfo::from_value(&d);
    assert_eq!(t.id, "00000000-0000-4000-8000-000000000029");
    assert_eq!(t.name, "Recon table");
    assert_eq!(t.status, "waiting");
    assert!(t.is_private);
    assert_eq!(t.invite_code, "INVITE01");
    assert_eq!(t.host_user_id, HOST);
    assert_eq!(t.config["format"], json!("constructed"));
    assert_eq!(t.cell, "c1");
    assert_eq!(t.seats.len(), 1);
    let s = &t.seats[0];
    assert_eq!(s.index, 0);
    assert_eq!(s.user_id, HOST);
    assert_eq!(s.username, "player_a");
    assert!(s.is_host);
    assert!(!s.is_bot);
    assert_eq!(s.deck_id, "");
    assert!(t.is_host(HOST));
    assert!(!t.is_host(GUEST));
    assert!(!t.is_host(""));
    assert_eq!(t.raw, d);
}

#[test]
fn table_from_lobby_update() {
    let env = load("lobby_update_ws.json");
    let t = TableInfo::from_value(&env["payload"]);
    assert_eq!(t.name, "Recon table 2");
    assert_eq!(t.cell, "");
    assert_eq!(t.seats.len(), 2);
    assert_eq!(t.seats[0].deck_id, DECK);
    assert!(t.seats[0].is_host);
    assert_eq!(t.seats[1].user_id, GUEST);
    assert_eq!(t.seats[1].username, "player_b");
    assert_eq!(t.seats[1].index, 1);
    assert!(!t.seats[1].is_host);
    assert_eq!(t.seats[1].deck_id, "");
}

#[test]
fn table_bot_seats() {
    let mut d = load("lobby_create.json");
    d["config"]["botSeats"] = json!([{"id": "bot-1", "deckId": "D9"}]);
    let t = TableInfo::from_value(&d);
    assert_eq!(t.seats.len(), 2);
    assert!(t.seats[1].is_bot);
    assert_eq!(t.seats[1].user_id, "bot-1");
    assert_eq!(t.seats[1].deck_id, "D9");
    assert_eq!(t.seats[1].index, 1);
}

#[test]
fn table_tolerates_missing_fields() {
    let t = TableInfo::from_value(&json!({}));
    assert_eq!(t.id, "");
    assert!(!t.is_private);
    assert!(t.seats.is_empty());
    assert_eq!(t.config, json!({}));
    let t = TableInfo::from_value(&json!({"seats": [1, {"seat_number": "2"}], "config": "x", "cellSocket": "y"}));
    assert_eq!(t.seats.len(), 1);
    assert_eq!(t.seats[0].index, 2);
}

#[test]
fn table_ready_match_visibility_deck_format() {
    let t = TableInfo::from_value(&load("lobby_detail_playing.json"));
    assert_eq!(t.status, "playing");
    assert_eq!(t.match_id, "00000000-0000-4000-8000-000000000038");
    assert_eq!(t.visibility, "private");
    assert_eq!(t.ready, vec![GUEST.to_string(), HOST.to_string()]);
    assert!(t.is_ready(HOST));
    assert!(!t.is_ready(""));
    assert_eq!(t.deck_format, json!({HOST: "casual", GUEST: "casual"}));
    assert!(t.has_seat(GUEST));
    assert!(!t.has_seat("someone"));
    let c = TableInfo::from_value(&load("lobby_create.json"));
    assert_eq!(c.match_id, "");
    assert!(c.ready.is_empty());
    assert_eq!(c.deck_format, json!({}));
    assert_eq!(TableInfo::from_value(&json!({"is_private": false})).visibility, "public");
    assert_eq!(TableInfo::from_value(&json!({"is_private": true})).visibility, "private");
    assert_eq!(TableInfo::from_value(&json!({})).visibility, "");
    assert_eq!(TableInfo::from_value(&json!({"ready": ["a", 3, "", null]})).ready, vec!["a".to_string()]);
}
