use endstep_core::services::lobby::list_source;
use endstep_core::services::matchmaking::{Duration, best_mine, duration, queue_body};
use serde_json::json;

#[test]
fn queue_bodies() {
    let sel = json!([
        {"format_id": "Pauper", "deck_id": "d1", "ranked": true},
        {"format_id": "Pauper", "deck_id": "dup"},
        {"format_id": "casual", "deck_id": "", "ranked": false},
        {"format_id": "Modern", "ranked": true, "stakes": "ranked", "length": "bo1"},
        3, {"format_id": ""}
    ]);
    let b = queue_body(sel.as_array().unwrap(), "either", "bo3", 10, true);
    assert_eq!(b, json!({"formats": ["Pauper", "casual", "Modern"], "stakes": "either", "length": "bo3",
        "intents": [{"format": "Pauper", "stakes": "either", "length": "bo3"}, {"format": "casual", "stakes": "casual", "length": "bo3"},
            {"format": "Modern", "stakes": "ranked", "length": "bo1"}],
        "ratingRange": {"Pauper": 25, "Modern": 25}, "decks": {"Pauper": "d1"}}));
    let any = queue_body(sel.as_array().unwrap(), "ranked", "bo3", 0, false);
    assert_eq!(any["stakes"], json!("either"));
    assert_eq!(any["ratingRange"], json!({}));
    assert!(any["intents"].as_array().unwrap().iter().all(|i| i["stakes"] == json!("either")));
    assert_eq!(queue_body(sel.as_array().unwrap(), "ranked", "bo3", 5000, true)["ratingRange"]["Pauper"], json!(1000));
}

#[test]
fn best_mine_table() {
    let me = "u1";
    let tables = json!([
        {"id": "a", "status": "waiting", "readyDeadlineAt": 5000, "seats": [{"user_id": "u1"}], "config": {"formatId": "Pauper", "ranked": true}, "cellSocket": {"cell": "c2"}},
        {"id": "b", "status": "waiting", "readyDeadlineAt": 9000, "seats": [{"user_id": "u1"}]},
        {"id": "c", "status": "waiting", "readyDeadlineAt": 99000, "seats": [{"user_id": "other"}]},
        {"id": "d", "status": "playing", "readyDeadlineAt": 99000, "seats": [{"user_id": "u1"}]},
        {"id": "e", "status": "waiting", "readyDeadlineAt": 100, "seats": [{"user_id": "u1"}]},
        {"id": "f", "status": "waiting", "readyDeadlineAt": "x", "seats": [{"user_id": "u1"}]}
    ]);
    let list = tables.as_array().unwrap();
    assert_eq!(best_mine(list, me, 1000.0, &[]).unwrap()["id"], json!("b"));
    assert_eq!(best_mine(list, me, 1000.0, &["b".into()]).unwrap()["id"], json!("a"));
    assert!(best_mine(list, "", 1000.0, &[]).is_none());
    assert!(best_mine(list, me, 10000.0, &[]).is_none());
}

#[test]
fn durations() {
    assert_eq!(duration(42), Duration::Seconds(42));
    assert_eq!(duration(125), Duration::Minutes(2, 5));
    assert_eq!(duration(3725), Duration::Hours(1, 2));
}

#[test]
fn list_sources() {
    assert_eq!(list_source("lobbies", &json!({"lobbies": [1]})), Some(json!([1])));
    assert_eq!(list_source("lobbiesMine", &json!([2])), Some(json!([2])));
    assert_eq!(list_source("lobbies", &json!({"x": 1})), None);
    assert_eq!(list_source("spectatable", &json!({"games": []})), Some(json!([])));
    assert_eq!(list_source("spectatable", &json!([])), None);
    assert_eq!(list_source("activeMatches", &json!([3])), Some(json!([3])));
    assert_eq!(list_source("activeDrafts", &json!({"drafts": [4]})), Some(json!([4])));
    assert_eq!(list_source("queue", &json!({"rows": [5], "n": 1})), Some(json!({"rows": [5], "n": 1})));
    assert_eq!(list_source("queue", &json!({"n": 1})), None);
    assert_eq!(list_source("nope", &json!([])), None);
}
