use endstep_core::game::actions as a;
use endstep_core::game::phase_stops::PhaseStops;
use serde_json::json;

#[test]
fn payloads() {
    assert_eq!(a::play_card(7, -1, true), json!({"type": "PLAY_CARD", "cardId": 7, "autoPassAfter": true}));
    assert_eq!(a::play_card(7, 0, false), json!({"type": "PLAY_CARD", "cardId": 7, "autoPassAfter": false, "abilityIndex": 0}));
    assert_eq!(a::yes(""), json!({"type": "YES"}));
    assert_eq!(a::yes("Play first"), json!({"type": "YES", "stringValue": "Play first"}));
    assert_eq!(a::declare_attackers(&json!([1, "2", 3.0]), None), json!({"type": "DECLARE_ATTACKERS", "attackers": [1, 2, 3]}));
    assert_eq!(a::declare_attackers(&json!([1]), Some(&json!({"1": 0, "5": 1.0}))), json!({"type": "DECLARE_ATTACKERS", "attackers": [1], "blockers": {"1": 0, "5": 1}}));
    assert_eq!(a::declare_blockers(&json!({"10": 1}), None), json!({"type": "DECLARE_BLOCKERS", "blockers": {"10": 1}}));
    assert_eq!(a::declare_blockers(&json!({}), Some(&json!({}))), json!({"type": "DECLARE_BLOCKERS", "blockers": {}, "blockerAssignments": {}}));
    assert_eq!(a::declare_blockers(&json!({"10": 1}), Some(&json!({"10": [1, "2"]}))),
        json!({"type": "DECLARE_BLOCKERS", "blockers": {"10": 1}, "blockerAssignments": {"10": [1, 2]}}));
    assert_eq!(a::simple("CHOOSE_MODE", &[("orderedCards", json!([])), ("cancel", json!(true))]), json!({"type": "CHOOSE_MODE", "orderedCards": [], "cancel": true}));
    assert_eq!(a::ints(&json!([1.9, "x", null])), json!([1, 0, 0]));
    assert_eq!(a::declare_blockers(&json!({"98.0": 4.0}), None)["blockers"], json!({"98": 4}), "chiavi float");
}

fn st(game_id: &str, game_number: Option<i64>, played: Option<i64>) -> (String, serde_json::Value) {
    let mut score = serde_json::Map::new();
    if let Some(n) = game_number { score.insert("gameNumber".into(), json!(n)); }
    if let Some(p) = played { score.insert("gamesPlayed".into(), json!(p)); }
    (game_id.into(), if score.is_empty() { json!(null) } else { serde_json::Value::Object(score) })
}

#[test]
fn phase_stops_first_state_then_new_games() {
    let mut p = PhaseStops::default();
    let (g, s) = st("g1", Some(1), Some(0));
    assert!(p.on_state(Some((&g, &s))));
    assert!(!p.on_state(Some((&g, &s))), "stesso gameId");
    assert!(!p.on_event("GAME_STARTED", Some((&g, &s))), "stessa gara");
    assert!(!p.on_event("GAME_OUTCOME", Some((&g, &s))));
    assert!(p.on_event("GAME_STARTED", Some((&g, &s))), "dopo un esito: gara nuova");
    let (g2, s2) = st("g1", Some(2), Some(1));
    assert!(p.on_event("GAME_STARTED", Some((&g2, &s2))), "gameNumber cambiato");
    let (g3, s3) = st("g1", Some(2), Some(2));
    assert!(p.on_event("GAME_STARTED", Some((&g3, &s3))), "gamesPlayed cresciuto");
}

#[test]
fn phase_stops_started_before_any_state() {
    let mut p = PhaseStops::default();
    assert!(p.on_event("GAME_STARTED", None));
    let (g, s) = st("g1", None, Some(0));
    assert!(!p.on_state(Some((&g, &s))), "già partiti prima dello stato");
    p.reset();
    assert!(p.on_state(Some((&g, &s))));
    assert!(!p.on_state(None));
    assert_eq!(endstep_core::game::phase_stops::game_number(None), 1);
    assert_eq!(endstep_core::game::phase_stops::games_played(Some(&json!({"gamesPlayed": "3"}))), 3);
}
