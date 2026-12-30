mod support;

use endstep_core::decks::deck_legality::{Cache, LegalityResult, own_format, request_for, to_result, validate};
use endstep_core::net::client::Client;
use endstep_core::protocol::models::{Deck, DeckCard};
use serde_json::json;
use std::sync::Arc;
use support::{FakeClock, FakeTransport, json_reply};

fn card(name: &str, count: i64) -> DeckCard {
    DeckCard { name: name.into(), count, ..Default::default() }
}

fn deck() -> Deck {
    Deck { format: "constructed".into(), format_id: "Pauper".into(), main: vec![card("Lightning Bolt", 2), card("Mountain", 1)],
        sideboard: vec![card("Duress", 1)], ..Default::default() }
}

#[test]
fn request_body_and_key() {
    let mut d = deck();
    d.companion = "Lurrus".into();
    let r = request_for(&d, "");
    assert_eq!(r.format, "Pauper");
    assert_eq!(r.body["formats"], json!(["Standard", "Pioneer", "Modern", "Legacy", "Vintage", "Pauper", "Premodern", "casual"]));
    assert_eq!(r.body["mainboard"], json!(["Lightning Bolt", "Lightning Bolt", "Mountain"]));
    assert_eq!(r.body["sideboard"], json!(["Duress"]));
    assert_eq!(r.body["commanders"], json!([]));
    assert_eq!(r.body["companion"], json!("Lurrus"));
    assert!(!r.empty);
    let mut swapped = d.clone();
    swapped.main.reverse();
    assert_eq!(request_for(&swapped, "").key, r.key, "la chiave non dipende dall'ordine");
    let other = request_for(&d, "Gladiator");
    assert_eq!(other.format, "Gladiator");
    assert_ne!(other.key, r.key, "un formato fuori dall'elenco del sito cambia la chiave");
    assert!(request_for(&Deck::default(), "").empty);
    let long = Deck { main: vec![card(&"x".repeat(300), 1)], ..Default::default() };
    assert_eq!(request_for(&long, "").body["mainboard"][0].as_str().unwrap().len(), 200);
}

#[test]
fn own_formats() {
    assert_eq!(own_format(&deck()), "Pauper");
    assert_eq!(own_format(&Deck { format: "commander".into(), ..Default::default() }), "Commander");
    assert_eq!(own_format(&Deck::default()), "casual");
}

#[test]
fn results() {
    let by = json!({"Pauper": {"legal": false, "issues": [{"code": "x"}, 3]}, "casual": {"legal": true}, "bad": 1});
    let r = to_result("Pauper", Some(&by));
    assert_eq!(r.legal, Some(false));
    assert_eq!(r.issues, vec![json!({"code": "x"})]);
    assert!(r.error.is_empty());
    assert_eq!(r.by_format["casual"], json!({"legal": true, "issues": []}));
    assert!(r.by_format.get("bad").is_none());
    let missing = to_result("Modern", Some(&by));
    assert_eq!(missing.legal, None);
    assert!(missing.check_error);
    assert!(to_result("Pauper", None).check_error);
}

#[test]
fn cache_expires_and_caps() {
    let mut c = Cache::default();
    let r = LegalityResult { format: "Pauper".into(), legal: Some(true), ..Default::default() };
    c.put("a", r.clone(), 100.0);
    assert!(c.get("a", 159.0).is_some());
    assert!(c.get("a", 160.0).is_none(), "60 secondi");
    for i in 0..40 {
        c.put(&format!("k{i}"), r.clone(), 200.0 + i as f64);
    }
    assert_eq!(c.len(), 32);
    assert!(c.get("k0", 210.0).is_none(), "i più vecchi escono");
    assert!(c.get("k39", 210.0).is_some());
    c.put("z", r, 1000.0);
    assert_eq!(c.len(), 1, "gli scaduti si tolgono a ogni inserimento");
}

#[tokio::test]
async fn validate_and_fallback() {
    let t = FakeTransport::default();
    t.route("/api/forge/validate-deck", json_reply(200, r#"{"Pauper":{"legal":true}}"#));
    let client = Client::new(Arc::new(t.clone()), Arc::new(FakeClock::new(0.0)));
    let req = request_for(&deck(), "");
    assert_eq!(validate(&client, &req).await, Some(json!({"Pauper": {"legal": true}})));
    let t = FakeTransport::default();
    t.route("/api/forge/validate-deck", json_reply(404, "{}"));
    t.route("/api/forge/formats/Pauper/validate-deck", json_reply(200, r#"{"legal":false}"#));
    let client = Client::new(Arc::new(t.clone()), Arc::new(FakeClock::new(0.0)));
    assert_eq!(validate(&client, &req).await, Some(json!({"Pauper": {"legal": false}})));
    let body = serde_json::from_slice::<serde_json::Value>(t.requests()[1].body.as_ref().unwrap()).unwrap();
    assert!(body.get("formats").is_none(), "il ripiego non manda i formati");
    let t = FakeTransport::default();
    t.route("/api/forge/validate-deck", json_reply(500, "{}"));
    let client = Client::new(Arc::new(t.clone()), Arc::new(FakeClock::new(0.0)));
    assert_eq!(validate(&client, &req).await, None);
    assert_eq!(t.requests().len(), 1);
}

#[test]
fn absurd_counts_are_capped() {
    let d = Deck { main: vec![card("Island", i64::MAX)], ..Default::default() };
    assert_eq!(request_for(&d, "").body["mainboard"].as_array().unwrap().len(), 10_000);
}
