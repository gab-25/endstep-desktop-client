mod support;

use endstep_core::limited::{
    Blocked, DraftState, Pool, PoolSource, blocked, can_save, deck_body, deck_count, deck_name, editions,
    has_custom_settings, initial_split, pack_source_body, parse_state, reset_body, summary,
};
use serde_json::{Value, json};
use std::collections::BTreeMap;
use support::fixture;

fn fx(name: &str) -> Value {
    serde_json::from_str(&fixture(&format!("draft/{name}.json"))).unwrap()
}

fn s(v: &[&str]) -> Vec<String> {
    v.iter().map(|x| x.to_string()).collect()
}

#[test]
fn bloccati() {
    assert_eq!(blocked(&json!({"format": "winston"})), Some(Blocked::Variant));
    assert_eq!(blocked(&json!({"format": "richman"})), Some(Blocked::Variant));
    assert_eq!(blocked(&json!({"format": "booster", "draftTournament": true})), Some(Blocked::Tournament));
    assert_eq!(blocked(&fx("lobby_draft_set")["response"]["config"]), None);
    assert_eq!(blocked(&json!({"format": "sealed"})), None);
}

#[test]
fn corpo_set() {
    assert_eq!(pack_source_body("set", &s(&["TRK"]), 3, false, ""), fx("lobby_draft_set")["request"]);
    assert_eq!(pack_source_body("set", &s(&["TRK"]), 3, true, ""), fx("lobby_sealed_set")["request"]);
    let per_pack = pack_source_body("set", &s(&["TRK", "FRA", "SLZ"]), 3, false, "");
    assert_eq!(per_pack["packSets"], json!(["TRK", "FRA", "SLZ"]));
    let chaos = pack_source_body("chaos", &[], 3, false, "");
    assert_eq!(chaos["packSource"], "chaos");
    assert_eq!(chaos["packSets"], json!(["RANDOM", "RANDOM", "RANDOM"]));
    assert_eq!(pack_source_body("chaos", &[], 3, true, "")["sealedPackSets"].as_array().unwrap().len(), 6);
    assert_eq!(pack_source_body("cube", &[], 3, false, "c1"), json!({"packSource": "cube", "cubeId": "c1"}));
}

#[test]
fn reset_e_personalizzate() {
    assert_eq!(reset_body("set", 3)["nativeBoosterSize"], true);
    assert_eq!(reset_body("cube", 3)["nativeBoosterSize"], false);
    assert_eq!(reset_body("set", 3), json!({"packsPerPlayer": 3, "cardsPerPack": 15, "nativeBoosterSize": true, "picksPerPass": 1}));
    assert!(!has_custom_settings(&json!({})));
    assert!(!has_custom_settings(&json!({"packsPerPlayer": 3, "cardsPerPack": 15, "picksPerPass": 1})));
    assert!(has_custom_settings(&json!({"packsPerPlayer": 4})));
    assert!(has_custom_settings(&json!({"picksPerPass": 2})));
}

#[test]
fn riepilogo() {
    assert_eq!(summary(&fx("lobby_draft_set")["response"]["config"]), "3 × 15 · pick 1");
    assert_eq!(summary(&json!({})), "3 × 15 · pick 1");
}

#[test]
fn edizioni() {
    let (recent, all) = editions(&fx("draft_editions"));
    assert_eq!(recent.len(), 6);
    assert_eq!(recent[0]["code"], "TRK");
    assert_eq!(all[0]["name"], "Alchemy: Secrets of Strixhaven");
    assert_eq!(all.len(), 6);
    let many: Vec<Value> = (0..20).map(|i| json!({"code": format!("S{i}"), "name": format!("Set {i:02}")})).collect();
    assert_eq!(editions(&json!({"editions": many})).0.len(), 12);
}

#[test]
fn divisione() {
    let draft = Pool { source: PoolSource::Draft, id: "d".into(), cards: s(&["A", "B", "B"]), art: BTreeMap::new() };
    assert_eq!(initial_split(&draft, &s(&["B"])), (s(&["A", "B"]), s(&["B"])));
    let sealed = Pool { source: PoolSource::Sealed, id: "l".into(), cards: s(&["A", "B"]), art: BTreeMap::new() };
    assert_eq!(initial_split(&sealed, &[]), (vec![], s(&["A", "B"])));
}

#[test]
fn nome() {
    assert_eq!(deck_name(PoolSource::Draft, "2026-12-31"), "Draft pool \u{2014} 2026-12-31");
    assert_eq!(deck_name(PoolSource::Sealed, "2026-12-31"), "Sealed pool \u{2014} 2026-12-31");
}

#[test]
fn corpo_deck() {
    let first: DraftState = parse_state(&fx("draft_state_first")).unwrap();
    let deck = s(&["Temporal Conqueror", "Dominion Supervisor", "Dominion Supervisor"]);
    let body = deck_body(PoolSource::Draft, "Draft pool \u{2014} 2026-12-31", &deck, &s(&["X"]), &[("Island".into(), 2)], &first.art);
    assert_eq!(body["format"], "draft");
    assert_eq!(body["name"], "Draft pool \u{2014} 2026-12-31");
    let cards = body["cards"].as_array().unwrap();
    assert_eq!(cards[0], json!({"name": "Temporal Conqueror", "quantity": 1, "setCode": "TRK", "collectorNumber": "219"}));
    assert_eq!(cards[1]["name"], "Dominion Supervisor");
    assert_eq!(cards[1]["quantity"], 2);
    assert_eq!(cards.last().unwrap(), &json!({"name": "Island", "quantity": 2}));
    assert_eq!(body["sideboard"], json!([{"name": "X", "quantity": 1}]));
    let sealed = deck_body(PoolSource::Sealed, "n", &[], &[], &[("Forest".into(), 0)], &first.art);
    assert_eq!(sealed["format"], "sealed");
    assert_eq!(sealed["cards"], json!([]));
}

#[test]
fn quaranta() {
    let deck: Vec<String> = (0..38).map(|i| format!("C{i}")).collect();
    let basics = vec![("Island".to_string(), 2)];
    assert_eq!(deck_count(&deck, &basics), 40);
    assert!(can_save(&deck, &basics));
    assert!(!can_save(&deck[..37], &basics));
}
