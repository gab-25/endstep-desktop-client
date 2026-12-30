mod support;

use endstep_core::json;
use endstep_core::protocol::models::MatchListing;
use serde_json::{Value, json};

fn load(name: &str) -> Value {
    json::parse(&support::fixture(&format!("lobby/{name}"))).unwrap()
}

#[test]
fn match_listing_from_live() {
    let g = load("matches_live.json")["games"][2].clone();
    let m = MatchListing::from_value(&g);
    assert_eq!(m.match_id, "00000000-0000-4000-8000-000000000014");
    assert_eq!(m.players, vec!["player_j", "player_k"]);
    assert_eq!(m.format_label, "Pauper");
    assert!(m.watchable);
    assert_eq!(m.spectator_count, 0);
    assert_eq!(m.game_number, 0);
    assert_eq!(m.score, "");
    let c = MatchListing::from_value(&load("matches_live.json")["games"][1]);
    assert_eq!(c.format_label, "Commander");
    assert_eq!(c.spectator_count, 1);
    assert_eq!(c.players, vec!["player_x", "player_h", "player_i"]);
}

#[test]
fn match_listing_from_active() {
    let m = MatchListing::from_value(&load("matches_active.json")[0]);
    assert_eq!(m.match_id, "00000000-0000-4000-8000-000000000005");
    assert_eq!(m.players, vec!["Forge AI"]);
    assert_eq!(m.format_label, "Casual / no banlist");
    assert!(!m.watchable);
}

#[test]
fn match_listing_dedupes_players() {
    let p = MatchListing::from_value(&json!({"matchId": "m", "player1": {"username": "a"}, "player2": {"username": "a"}}));
    assert_eq!(p.players, vec!["a"]);
}
