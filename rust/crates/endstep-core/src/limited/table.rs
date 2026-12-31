//! Regole del tavolo Limited: tavoli che il client non avvia, corpi dei PATCH della fonte dei
//! pacchetti, impostazioni personalizzate, riepilogo ed elenco dei set.

use serde_json::{Value, json};

/// Perché un tavolo Limited non si può avviare dal client.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Blocked {
    /// Varianti Winston e Richman: mai osservate.
    Variant,
    /// "Tournament after": arriva con i tornei (fase 5).
    Tournament,
}

pub fn blocked(config: &Value) -> Option<Blocked> {
    match config.get("format").and_then(Value::as_str) {
        Some("winston" | "richman") => Some(Blocked::Variant),
        Some("booster" | "sealed") if config.get("draftTournament") == Some(&Value::Bool(true)) => Some(Blocked::Tournament),
        _ => None,
    }
}

/// Corpo del `PATCH /lobbies/{id}` per la fonte dei pacchetti ("set", "chaos", "cube"). Con un
/// solo set lo si ripete per ogni pacchetto; il sealed usa `sealedPackSets` (6 pacchetti).
pub fn pack_source_body(source: &str, sets: &[String], packs: i64, sealed: bool, cube_id: &str) -> Value {
    let n = if sealed { 6 } else { packs.max(1) as usize };
    let key = if sealed { "sealedPackSets" } else { "packSets" };
    match source {
        "cube" => json!({"packSource": "cube", "cubeId": cube_id}),
        "chaos" => {
            let mut v = json!({"packSource": "chaos"});
            v[key] = json!(vec!["RANDOM"; n]);
            v
        }
        _ => {
            let list: Vec<String> = if sets.len() == 1 { vec![sets[0].clone(); n] } else { sets.to_vec() };
            let mut v = json!({"packSource": "set", "nativeBoosterSize": true});
            v[key] = json!(list);
            v
        }
    }
}

/// Corpo di "Reset draft settings".
pub fn reset_body(pack_source: &str, packs_default: i64) -> Value {
    json!({"packsPerPlayer": packs_default, "cardsPerPack": 15, "nativeBoosterSize": pack_source != "cube", "picksPerPass": 1})
}

fn int_or(config: &Value, k: &str, d: i64) -> i64 {
    config.get(k).and_then(Value::as_i64).unwrap_or(d)
}

/// true se pacchetti, carte o scelte per giro non sono quelli predefiniti (3, 15, 1).
pub fn has_custom_settings(config: &Value) -> bool {
    int_or(config, "packsPerPlayer", 3) != 3 || int_or(config, "cardsPerPack", 15) != 15 || int_or(config, "picksPerPass", 1) != 1
}

/// "{packs} × {cards} · pick {n}".
pub fn summary(config: &Value) -> String {
    format!(
        "{} \u{d7} {} \u{b7} pick {}",
        int_or(config, "packsPerPlayer", 3),
        int_or(config, "cardsPerPack", 15),
        int_or(config, "picksPerPass", 1)
    )
}

/// (12 set più recenti nell'ordine del server, tutti in ordine A–Z) da `draft-editions`.
pub fn editions(v: &Value) -> (Vec<Value>, Vec<Value>) {
    let list: Vec<Value> = v.get("editions").and_then(Value::as_array).cloned().unwrap_or_default();
    let recent = list.iter().take(12).cloned().collect();
    let mut all = list;
    all.sort_by_key(|e| e.get("name").and_then(Value::as_str).unwrap_or_default().to_lowercase());
    (recent, all)
}
