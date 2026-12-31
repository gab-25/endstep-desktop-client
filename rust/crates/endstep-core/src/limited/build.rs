//! Regole della costruzione del deck limited: divisione iniziale del pool, terre base, conto,
//! nome e corpo di `POST /api/decks`.

use super::state::{Pool, PoolSource, Printing, printing_of};
use serde_json::{Value, json};
use std::collections::BTreeMap;

pub const BASICS: [&str; 6] = ["Plains", "Island", "Swamp", "Mountain", "Forest", "Wastes"];
pub const MIN_DECK: usize = 40;

/// (mazzo, pool) iniziali: nel draft le scelte vanno nel mazzo tranne quelle messe da parte
/// ("On the side", con molteplicità); nel sealed tutto parte nel pool.
pub fn initial_split(pool: &Pool, on_side: &[String]) -> (Vec<String>, Vec<String>) {
    if pool.source == PoolSource::Sealed {
        return (Vec::new(), pool.cards.clone());
    }
    let mut side: Vec<String> = on_side.to_vec();
    let mut deck = Vec::new();
    let mut rest = Vec::new();
    for c in &pool.cards {
        if let Some(i) = side.iter().position(|x| x == c) {
            side.remove(i);
            rest.push(c.clone());
        } else {
            deck.push(c.clone());
        }
    }
    (deck, rest)
}

/// "Draft pool — AAAA-MM-GG" / "Sealed pool — AAAA-MM-GG".
pub fn deck_name(source: PoolSource, date: &str) -> String {
    let kind = if source == PoolSource::Sealed { "Sealed" } else { "Draft" };
    format!("{kind} pool \u{2014} {date}")
}

fn grouped(cards: &[String], art: &BTreeMap<String, Printing>) -> Vec<Value> {
    let mut order: Vec<(String, i64)> = Vec::new();
    for c in cards {
        match order.iter_mut().find(|(n, _)| n == c) {
            Some((_, q)) => *q += 1,
            None => order.push((c.clone(), 1)),
        }
    }
    order
        .into_iter()
        .map(|(name, quantity)| {
            let mut v = json!({"name": name, "quantity": quantity});
            if let Some(p) = printing_of(art, &name) {
                v["setCode"] = json!(p.set_code);
                v["collectorNumber"] = json!(p.collector_number);
            }
            v
        })
        .collect()
}

/// Corpo di `POST /api/decks`: carte raggruppate per nome (ordine della prima comparsa), terre
/// base in coda al mazzo, stampa dal pool quando nota.
pub fn deck_body(
    source: PoolSource,
    name: &str,
    deck: &[String],
    sideboard: &[String],
    basics: &[(String, i64)],
    art: &BTreeMap<String, Printing>,
) -> Value {
    let mut cards = grouped(deck, art);
    for (b, n) in basics {
        if *n > 0 {
            cards.push(json!({"name": b, "quantity": n}));
        }
    }
    let format = if source == PoolSource::Sealed { "sealed" } else { "draft" };
    json!({"name": name, "format": format, "cards": cards, "sideboard": grouped(sideboard, art)})
}

/// Carte nel mazzo, terre base comprese.
pub fn deck_count(deck: &[String], basics: &[(String, i64)]) -> usize {
    deck.len() + basics.iter().map(|(_, n)| (*n).max(0) as usize).sum::<usize>()
}

/// "Save deck" attivo da `MIN_DECK` carte.
pub fn can_save(deck: &[String], basics: &[(String, i64)]) -> bool {
    deck_count(deck, basics) >= MIN_DECK
}
