mod support;

use endstep_core::json;
use endstep_core::protocol::models::{Deck, DeckCard};
use serde_json::{Value, json};

fn load(name: &str) -> Value {
    json::parse(&support::fixture(&format!("decks/{name}"))).unwrap()
}

fn cards(list: &[DeckCard]) -> Vec<(String, i64, String)> {
    list.iter().map(|c| (c.name.clone(), c.count, c.printing())).collect()
}

#[test]
fn deck_from_list_item() {
    let item = load("decks_get.json")[0].clone();
    let d = Deck::from_value(&item);
    assert_eq!(d.id, "00000000-0000-4000-8000-000000000002");
    assert_eq!(d.name, "Recon deck");
    assert_eq!(d.format, "constructed");
    assert_eq!(d.format_id, "Pauper");
    assert_eq!(d.folder_id, "00000000-0000-4000-8000-000000000001");
    assert_eq!(d.cover, "Lightning Bolt");
    assert!(!d.cover_chosen);
    assert_eq!(d.updated_at, "2026-12-29T14:39:09.360Z");
    assert_eq!(d.card_count, 60);
    assert!(d.main.is_empty());
    assert!(d.commanders.is_empty());
    assert_eq!(d.companion, "");
    assert!(!d.complete, "una voce dell'elenco non ha le carte");
    assert_eq!(d.raw, item);
}

#[test]
fn deck_from_detail() {
    let d = Deck::from_value(&load("deck_detail.json"));
    assert!(d.complete);
    assert_eq!(d.name, "Recon deck renamed");
    assert_eq!(d.folder_id, "", "folderId null diventa stringa vuota");
    assert_eq!(d.main.len(), 8);
    assert_eq!(d.count("main"), 60);
    assert_eq!(d.count("sideboard"), 3);
    assert_eq!(d.count("other"), 0);
    assert_eq!(d.card_count, 60, "senza cardCount si conta il main");
    let bolt = &d.main[2];
    assert_eq!(bolt.name, "Lightning Bolt");
    assert_eq!(bolt.count, 4);
    assert_eq!(bolt.set_code, "slc");
    assert_eq!(bolt.collector_number, "114");
    assert_eq!(bolt.printing(), "slc:114");
    assert_eq!(d.main[0].printing(), "");
    assert_eq!(d.sideboard[0].name, "Naturalize");
    assert_eq!(d.cover_set_code, "slc");
    assert_eq!(d.cover_collector_number, "114");
    assert!(d.cover_chosen);
}

#[test]
fn commander_deck_from_detail() {
    let d = Deck::from_value(&load("deck_detail_commander.json"));
    assert_eq!(d.format, "commander");
    assert_eq!(d.format_id, "Commander");
    assert_eq!(d.commanders, vec!["Azusa, Lost but Seeking".to_string()]);
    assert_eq!(d.count("main"), 99);
    assert_eq!(d.card_count, 100, "il comandante conta nel totale");
}

#[test]
fn deck_tolerates_missing_fields() {
    let d = Deck::from_value(&json!({}));
    assert_eq!(d.id, "");
    assert_eq!(d.card_count, 0);
    assert!(!d.complete);
    let bad = Deck::from_value(&json!({"cards": "no", "commanders": [1, {"quantity": 1}], "cover": "x", "companion": null}));
    assert!(bad.complete);
    assert!(bad.main.is_empty());
    assert!(bad.commanders.is_empty());
    assert_eq!(bad.cover, "");
    let c = DeckCard::from_value(&json!({"name": "Island"}));
    assert_eq!(c.count, 1, "senza quantità: una copia");
    assert_eq!(c.printing(), "");
    assert!(Deck::from_value(&json!("non un oggetto")).id.is_empty());
}

#[test]
fn deck_payload_roundtrip() {
    let detail = load("deck_detail.json");
    let p = Deck::from_value(&detail).to_payload();
    assert_eq!(p["cards"], detail["cards"]);
    assert_eq!(p["sideboard"], detail["sideboard"]);
    assert_eq!(p["commanders"], json!([]));
    assert_eq!(p["companion"], Value::Null);
    assert_eq!(p["name"], json!("Recon deck renamed"));
    assert_eq!(p["format"], json!("constructed"));
    assert_eq!(p["formatId"], json!("Pauper"));
    assert!(p.get("folderId").is_none(), "folderId null non si manda");
    let again = Deck::from_value(&p);
    assert_eq!(cards(&again.main), cards(&Deck::from_value(&detail).main));
}

#[test]
fn commander_payload() {
    let detail = load("deck_detail_commander.json");
    let p = Deck::from_value(&detail).to_payload();
    assert_eq!(p["commanders"], detail["commanders"]);
    assert_eq!(p["cards"], detail["cards"]);
}

#[test]
fn printing_setter() {
    let mut c = DeckCard::from_value(&json!({"name": "Lightning Bolt", "quantity": 2}));
    c.set_printing("M10:146");
    assert_eq!(c.set_code, "m10");
    assert_eq!(c.collector_number, "146");
    assert_eq!(c.to_value(), json!({"name": "Lightning Bolt", "quantity": 2, "setCode": "m10", "collectorNumber": "146"}));
    c.set_printing("");
    assert_eq!(c.to_value(), json!({"name": "Lightning Bolt", "quantity": 2}));
    c.set_printing(":x");
    assert_eq!(c.printing(), "");
}

#[test]
fn quantity_as_string_or_invalid() {
    assert_eq!(DeckCard::from_value(&json!({"name": "A", "quantity": "3"})).count, 3);
    assert_eq!(DeckCard::from_value(&json!({"name": "A", "quantity": "x"})).count, 1);
}
