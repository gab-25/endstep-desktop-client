use endstep_core::services::table_service::{bot_seats_body, default_name, is_ffa_pod, normalize_code, update_error, uses_bot_seats, warning};
use serde_json::json;

#[test]
fn default_names() {
    assert_eq!(default_name("vs_bot", "gab"), "gab's practice table");
    assert_eq!(default_name("vs_bot", ""), "Solo's practice table");
    assert_eq!(default_name("draft", "gab"), "gab's Draft pod");
    assert_eq!(default_name("constructed", ""), "Open's Constructed table");
    assert_eq!(default_name("weird", "x"), "x's weird table");
}

#[test]
fn codes() {
    assert_eq!(normalize_code(" abcd1234 "), "ABCD1234");
    assert_eq!(normalize_code("https://endstep.cc/join/ab12cd?x=1"), "AB12CD");
    assert_eq!(normalize_code("join/abc"), "");
    assert_eq!(normalize_code("abc-1234"), "");
    assert_eq!(normalize_code(&"A".repeat(17)), "");
}

#[test]
fn warnings_and_errors() {
    assert_eq!(warning(&json!({"matchmakingWarning": "  careful  "})), "careful");
    assert_eq!(warning(&json!({"matchmakingWarning": 3})), "");
    assert_eq!(update_error(&json!({"vsBot": true})), "Failed to add the bot");
    assert_eq!(update_error(&json!({"vsBot": false})), "Failed to remove the bot");
    assert_eq!(update_error(&json!({"podSize": 4, "name": "x"})), "Failed to rename the table", "nell'ordine del sito");
    assert_eq!(update_error(&json!({"other": 1})), "Failed to update game rule");
}

#[test]
fn bot_seats() {
    assert!(uses_bot_seats(&json!({"podSize": 4})));
    assert!(uses_bot_seats(&json!({"format": "booster"})));
    assert!(!uses_bot_seats(&json!({"podSize": 2, "format": "constructed"})));
    assert!(is_ffa_pod(&json!({"podSize": 4, "format": "constructed"})));
    assert!(!is_ffa_pod(&json!({"podSize": 8, "format": "booster"})));
    let cfg = json!({"podSize": 4, "botSeats": [{"id": "b1", "deckId": "d"}, {"id": "b2", "deckId": null}, {"x": 1}]});
    assert_eq!(bot_seats_body(&cfg), json!([{"id": "b1", "deckId": "d"}, {"id": "b2", "deckId": ""}]));
    let draft = json!({"format": "draft", "botSeats": [{"id": "b1", "deckId": "d"}]});
    assert_eq!(bot_seats_body(&draft), json!([{"id": "b1"}]));
}
