use endstep_core::decks::deck_draft::{curve, group_key, group_kind, groups, is_land, natural_nocase_cmp, type_counts};
use serde_json::{Value, json};
use std::cmp::Ordering;

fn info(name: &str) -> Value {
    match name {
        "Lightning Bolt" => json!({"cmc": 1, "typeLine": "Instant", "colors": ["R"], "rarity": "common"}),
        "Goblin Guide" => json!({"cmc": 1.0, "typeLine": "Creature — Goblin", "colors": ["R"], "rarity": "rare"}),
        "Mountain" => json!({"cmc": 0, "typeLine": "Basic Land — Mountain", "colors": [], "rarity": "common"}),
        "Boros Charm" => json!({"cmc": 2, "typeLine": "Instant", "colors": ["R", "W"], "rarity": "Uncommon"}),
        "Emrakul" => json!({"cmc": 15, "typeLine": "Legendary Creature — Eldrazi", "colors": [], "rarity": "mythic"}),
        "Mox" => json!({"cmc": null, "typeLine": "Artifact", "rarity": "special"}),
        _ => json!({}),
    }
}

fn main_cards() -> Vec<(String, i64)> {
    ["Mountain", "Lightning Bolt", "Goblin Guide", "Boros Charm", "Emrakul", "Mox", "Unknown"]
        .iter().map(|n| (n.to_string(), 2)).collect()
}

#[test]
fn keys() {
    assert_eq!(group_key(&info("Mountain"), "cost"), "land");
    assert_eq!(group_key(&info("Goblin Guide"), "cost"), "1");
    assert_eq!(group_key(&info("Emrakul"), "cost"), "5+");
    assert_eq!(group_key(&info("Mox"), "cost"), "0");
    assert_eq!(group_key(&info("Goblin Guide"), "type"), "creature");
    assert_eq!(group_key(&info("Mountain"), "type"), "land");
    assert_eq!(group_key(&info("Mox"), "type"), "artifact");
    assert_eq!(group_key(&info("Boros Charm"), "color"), "multi");
    assert_eq!(group_key(&info("Emrakul"), "color"), "colorless");
    assert_eq!(group_key(&info("Lightning Bolt"), "color"), "R");
    assert_eq!(group_key(&info("Boros Charm"), "rarity"), "uncommon");
    assert_eq!(group_key(&info("Mox"), "rarity"), "other");
    assert_eq!(group_key(&json!({}), "cost"), "unresolved");
    assert!(is_land(&info("Mountain")));
    assert!(!is_land(&json!({"typeLine": "Landfall Creature"})));
    assert_eq!(group_kind("cmc"), "cost");
    assert_eq!(group_kind("colour"), "color");
    assert_eq!(group_kind("x"), "none");
}

#[test]
fn groups_by_cost_sorted() {
    let g = groups(&main_cards(), "cost", &info);
    let keys: Vec<&str> = g.iter().map(|x| x.key.as_str()).collect();
    assert_eq!(keys, vec!["land", "0", "1", "2", "5+", "unresolved"]);
    assert_eq!(g[2].label, "1 mana");
    assert_eq!(g[2].cards, vec![2, 1], "stesso costo: per nome (Goblin prima di Lightning)");
    assert_eq!(g[4].label, "5+ mana");
    assert_eq!(g.last().unwrap().label, "Loading");
    let none = groups(&main_cards(), "none", &info);
    assert_eq!(none.len(), 1);
    assert_eq!(none[0].label, "All cards");
    assert_eq!(none[0].cards.len(), 7);
}

#[test]
fn natural_order() {
    assert_eq!(natural_nocase_cmp("card 2", "Card 10"), Ordering::Less);
    assert_eq!(natural_nocase_cmp("abc", "ABD"), Ordering::Less);
    assert_eq!(natural_nocase_cmp("b", "a"), Ordering::Greater);
}

#[test]
fn stats() {
    let c = curve(&main_cards(), &info);
    assert_eq!(c["0"], json!(2));
    assert_eq!(c["1"], json!(4));
    assert_eq!(c["2"], json!(2));
    assert_eq!(c["5+"], json!(2));
    let t = type_counts(&main_cards(), &info);
    assert_eq!(t, json!({"Creatures": 4, "Spells": 6, "Lands": 2}));
}
