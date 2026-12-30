use endstep_core::decks::format_choices as fc;
use endstep_core::protocol::formats;
use serde_json::{Value, json};

fn server() -> Vec<Value> {
    json!([
        {"id": "Standard", "displayName": "Standard"},
        {"id": "Premodern", "displayName": "Premodern", "gameType": "Constructed"},
        {"id": "pauper-commander", "displayName": "Pauper Commander", "managed": true, "policyProfileId": "pauper-commander"},
        {"id": "momir-basic", "displayName": "Momir Basic"},
        {"id": "Commander", "displayName": "Commander"},
        {"id": "gladiator", "displayName": "Gladiator", "pointsEnabled": true},
        "non un oggetto"
    ]).as_array().unwrap().clone()
}

#[test]
fn choices_static_then_server() {
    let c = fc::choices(&server());
    let labels: Vec<&str> = c.iter().map(|x| x["label"].as_str().unwrap()).collect();
    let statics: Vec<&str> = formats::deck_formats().iter().map(|f| f.label).collect();
    assert_eq!(&labels[..14], &statics[..]);
    assert_eq!(&labels[14..], &["Premodern", "Pauper Commander", "Gladiator"]);
    let pc = fc::find(&c, "Pauper Commander").unwrap();
    assert_eq!((pc["bucket"].as_str(), pc["format_id"].as_str(), pc["group"].as_str()), (Some("commander"), Some("pauper-commander"), Some("Commander and variants")));
    assert_eq!(fc::find(&c, "Casual / no banlist").unwrap()["desc"], json!("Any cards, no ban list"));
    assert_eq!(fc::find(&c, "Canadian Highlander").unwrap()["group"], json!("Other games"));
    assert_eq!(fc::find(&c, "Draft").unwrap()["group"], json!("Limited"));
    assert_eq!(fc::find(&c, "Freeplay").unwrap()["desc"], json!("Any cards, no deck rules"));
    assert_eq!(fc::find(&c, "Premodern").unwrap()["group"], json!("Constructed"));
    assert!(fc::find(&c, "Nope").is_none());
    assert_eq!(fc::choices(&[]).len(), 14);
}

#[test]
fn labels_recent_and_companion() {
    let s = server();
    assert_eq!(fc::deck_label("constructed", "", &s), "");
    assert_eq!(fc::deck_label("constructed", "casual", &s), "Casual / no banlist");
    assert_eq!(fc::deck_label("commander", "pauper-commander", &s), "Pauper Commander");
    assert_eq!(fc::deck_label("constructed", "oddball", &s), "oddball");
    assert!(fc::is_static("Pauper"));
    assert!(!fc::is_static("Premodern"));
    assert!(fc::has_companion(&s, "gladiator"));
    assert!(fc::has_companion(&s, "pauper-commander"));
    assert!(!fc::has_companion(&s, "Standard"));
    let decks = [("constructed", "Pauper", "2026-12-29"), ("constructed", "", "2026-12-30"), ("constructed", "Modern", "2026-12-28"),
        ("constructed", "Pauper", "2026-12-27"), ("constructed", "Legacy", "2026-12-26"), ("constructed", "Vintage", "2026-12-25")];
    let decks: Vec<fc::DeckFormat> = decks.iter().map(|(b, f, u)| fc::DeckFormat { bucket: b.to_string(), format_id: f.to_string(), updated_at: u.to_string() }).collect();
    assert_eq!(fc::recent(&decks, &[]), vec!["Pauper", "Modern", "Legacy"]);
    let c = fc::choices(&[]);
    let filtered = fc::filter(&c, " COMMONS ");
    let f: Vec<&str> = filtered.iter().map(|x| x["label"].as_str().unwrap()).collect();
    assert_eq!(f, vec!["Pauper"]);
    assert_eq!(fc::filter(&c, "").len(), 14);
}
