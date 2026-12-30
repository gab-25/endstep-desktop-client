use endstep_core::protocol::formats;
use serde_json::json;

#[test]
fn all_formats_from_site() {
    let pairs: Vec<(&str, &str, &str)> = formats::ALL.iter().map(|f| (f.bucket, f.format_id, f.label)).collect();
    assert_eq!(pairs, vec![
        ("constructed", "casual", "Casual / no banlist"),
        ("constructed", "Standard", "Standard"),
        ("constructed", "Pioneer", "Pioneer"),
        ("constructed", "Modern", "Modern"),
        ("constructed", "Legacy", "Legacy"),
        ("constructed", "Vintage", "Vintage"),
        ("constructed", "Pauper", "Pauper"),
        ("commander", "Commander", "Commander"),
        ("constructed", "canadian-highlander", "Canadian Highlander"),
        ("commander", "duel-commander", "Duel Commander"),
        ("constructed", "momir-basic", "Momir Basic"),
        ("constructed", "forgetful-fish", "Forgetful Fish"),
        ("draft", "casual", "Draft"),
        ("sealed", "casual", "Sealed"),
        ("freeplay", "casual", "Freeplay"),
    ]);
}

#[test]
fn label() {
    assert_eq!(formats::label("constructed", "casual"), "Casual / no banlist");
    assert_eq!(formats::label("constructed", "Pauper"), "Pauper");
    assert_eq!(formats::label("commander", "duel-commander"), "Duel Commander");
    assert_eq!(formats::label("draft", "casual"), "Draft");
    assert_eq!(formats::label("constructed", "Premodern"), "Premodern");
    assert_eq!(formats::label("freeplay", ""), "Freeplay");
    assert_eq!(formats::label("booster", "casual"), "Draft");
    assert_eq!(formats::label("booster", ""), "Draft");
}

#[test]
fn deck_fits_table_rules() {
    let fits = |b: &str, f: &str, tb: &str, tf: &str| formats::deck_fits_table(Some((b, f)), tb, tf);
    assert!(fits("constructed", "Pauper", "constructed", "casual"));
    assert!(!fits("commander", "Commander", "constructed", "casual"));
    assert!(fits("draft", "casual", "freeplay", "casual"));
    assert!(!fits("constructed", "Modern", "constructed", "Pauper"));
    assert!(fits("constructed", "casual", "constructed", "Pauper"));
    assert!(fits("constructed", "Modern", "constructed", "Modern"));
    assert!(!fits("commander", "duel-commander", "commander", "Commander"));
    assert!(fits("sealed", "casual", "sealed", "casual"));
    assert!(fits("commander", "Commander", "constructed", "momir-basic"));
    assert!(!formats::deck_fits_table(None, "constructed", "casual"));
    assert!(formats::deck_fits_table(None, "freeplay", "casual"));
}

#[test]
fn table_configs() {
    assert_eq!(formats::table_config("vs_bot", ""), json!({"podSize": 2, "formatId": "casual", "format": "constructed", "gamesPerMatch": 1, "vsBot": true, "aiOpponent": true}));
    assert_eq!(formats::table_config("constructed", ""), json!({"podSize": 2, "formatId": "casual", "format": "constructed"}));
    assert_eq!(formats::table_config("constructed", "Pauper"), json!({"podSize": 2, "formatId": "Pauper", "format": "constructed"}));
    assert_eq!(formats::table_config("commander", ""), json!({"podSize": 2, "formatId": "Commander", "format": "commander"}));
    assert_eq!(formats::table_config("commander", "duel-commander"), json!({"podSize": 2, "formatId": "duel-commander", "format": "commander"}));
    assert_eq!(formats::table_config("commander", "Pauper"), json!({"podSize": 2, "formatId": "Commander", "format": "commander"}));
    assert_eq!(formats::table_config("momir", ""), json!({"podSize": 2, "formatId": "momir-basic", "format": "constructed", "gamesPerMatch": 1}));
    assert_eq!(formats::table_config("forgetful_fish", ""), json!({"podSize": 2, "formatId": "forgetful-fish", "format": "constructed", "gamesPerMatch": 1}));
    assert_eq!(formats::table_config("freeplay", ""), json!({"podSize": 2, "formatId": "casual", "format": "freeplay"}));
    assert_eq!(formats::table_config("sealed", ""), json!({"podSize": 8, "formatId": "casual", "format": "sealed", "draftTournament": false}));
    assert_eq!(formats::table_config("draft", ""), json!({"podSize": 8, "formatId": "casual", "format": "booster", "draftTournament": false, "deckBuildMinutes": 30, "packsPerPlayer": 3, "cardsPerPack": 15, "pickTimerSeconds": 60}));
    assert_eq!(formats::table_config("nope", ""), json!({}));
    for k in formats::TABLE_KINDS {
        assert_ne!(formats::table_config(k, ""), json!({}), "{k}");
    }
}

#[test]
fn deck_formats_without_momir() {
    let ids: Vec<String> = formats::deck_formats().iter().map(|f| format!("{}:{}", f.bucket, f.format_id)).collect();
    assert_eq!(ids.len(), formats::ALL.len() - 1);
    assert!(!ids.contains(&"constructed:momir-basic".to_string()));
}

#[test]
fn deck_label() {
    assert_eq!(formats::deck_label("constructed", ""), "");
    assert_eq!(formats::deck_label("constructed", "Pauper"), "Pauper");
    assert_eq!(formats::deck_label("constructed", "Premodern"), "Premodern");
}
