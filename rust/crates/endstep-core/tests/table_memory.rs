mod support;

use endstep_core::protocol::table_memory as tm;
use serde_json::json;
use support::MemSettings;

#[test]
fn bucket_of() {
    for f in ["booster", "winston", "richman"] {
        assert_eq!(tm::bucket_of(f), "draft");
    }
    assert_eq!(tm::bucket_of(""), "constructed");
    assert_eq!(tm::bucket_of("sealed"), "sealed");
}

#[test]
fn game_key() {
    assert_eq!(tm::game_key("constructed", "Commander"), "commander");
    assert_eq!(tm::game_key("constructed", "momir-basic"), "momir");
    assert_eq!(tm::game_key("sealed", "casual"), "sealed");
    assert_eq!(tm::game_key("weird", "casual"), "constructed");
}

#[test]
fn key_of() {
    assert_eq!(tm::key_of(&json!({"format": "constructed", "formatId": "Pauper"})), "constructed");
    assert_eq!(tm::key_of(&json!({"format": "commander", "formatId": "duel-commander"})), "duelCommander");
    assert_eq!(tm::key_of(&json!({"format": "constructed", "formatId": "forgetful-fish"})), "fish");
    assert_eq!(tm::key_of(&json!({"format": "constructed", "formatId": "casual", "vsBot": true})), "vsBot");
    assert_eq!(tm::key_of(&json!({"format": "booster"})), "draft");
    assert_eq!(tm::key_of(&json!({"format": 3})), "constructed");
}

#[test]
fn from_config_like_site() {
    let m = tm::from_config(&json!({"format": "constructed", "formatId": "casual", "gamesPerMatch": 3.0,
        "visibility": "public", "allowSpectators": false, "botSeats": [], "aiProfile": null}));
    assert_eq!(m, json!({"formatId": "casual", "formatLabel": "Casual", "gamesPerMatch": 3}));
    let d = tm::from_config(&json!({"format": "winston", "formatId": "", "chaosTheme": null, "podSize": 8}));
    assert_eq!(d, json!({"formatId": "casual", "formatLabel": "Casual", "variant": "winston", "podSize": 8, "chaosTheme": null}));
    let p = tm::from_config(&json!({"format": "constructed", "formatId": "Pauper"}));
    assert_eq!(p["formatLabel"], json!("Pauper"));
}

#[test]
fn clean_with_wrong_types() {
    assert_eq!(tm::clean(&json!({"podSize": 5, "freeMulligans": 11, "gamesPerMatch": 1, "aiProfile": "Cautious", "junk": 1})),
        json!({"gamesPerMatch": 1, "aiProfile": "Cautious"}));
    assert_eq!(tm::clean(&json!({"startingLife": "20", "rollbackEnabled": 1, "packSets": ["a", 2], "chaosTheme": 3})), json!({}));
    assert_eq!(tm::clean(&json!({"startingLife": 20.0, "packSets": ["a"], "chaosTheme": null, "deckBuildMinutes": 4})),
        json!({"startingLife": 20, "packSets": ["a"], "chaosTheme": null}));
    assert_eq!(tm::clean(&json!("x")), json!({}));
}

#[test]
fn config_for_empty_and_full_memory() {
    assert_eq!(tm::config_for("constructed", &json!({})), json!({"podSize": 2, "formatId": "casual", "format": "constructed"}));
    assert_eq!(tm::config_for("constructed", &json!({"formatId": "Pauper", "podSize": 4, "gamesPerMatch": 3, "timeBankSeconds": 60, "rollbackEnabled": true})),
        json!({"podSize": 4, "formatId": "Pauper", "format": "constructed", "gamesPerMatch": 3, "timeBankSeconds": 60, "rollbackEnabled": true}));
    assert_eq!(tm::config_for("vs_bot", &json!({"aiProfile": "Reckless", "timeBankSeconds": 60})),
        json!({"podSize": 2, "formatId": "casual", "format": "constructed", "gamesPerMatch": 1, "vsBot": true, "aiOpponent": true, "aiProfile": "Reckless"}));
    assert_eq!(tm::config_for("commander", &json!({"freeMulligans": 1})),
        json!({"podSize": 2, "formatId": "Commander", "format": "commander", "freeMulligans": 1}));
    assert_eq!(tm::config_for("forgetful_fish", &json!({"dandanMulligan": true})),
        json!({"podSize": 2, "formatId": "forgetful-fish", "format": "constructed", "gamesPerMatch": 1, "dandanMulligan": true}));
    assert_eq!(tm::config_for("freeplay", &json!({"startingLife": 30})),
        json!({"podSize": 2, "formatId": "casual", "format": "freeplay", "startingLife": 30}));
    assert_eq!(tm::config_for("draft", &json!({"podSize": 2})), endstep_core::protocol::formats::table_config("draft", ""));
    assert_eq!(tm::config_for("nope", &json!({})), json!({}));
}

#[test]
fn read_and_remember_roundtrip() {
    let mut s = MemSettings::default();
    assert_eq!(tm::read(Some(&s), "constructed"), json!({}));
    tm::remember(Some(&mut s), &json!({"format": "constructed", "formatId": "Pauper", "gamesPerMatch": 3, "podSize": 2}));
    assert_eq!(tm::read(Some(&s), "constructed"), json!({"formatId": "Pauper", "formatLabel": "Pauper", "gamesPerMatch": 3, "podSize": 2}));
    assert_eq!(tm::read(Some(&s), "nope"), json!({}));
    assert_eq!(tm::read(None, "constructed"), json!({}));
}
