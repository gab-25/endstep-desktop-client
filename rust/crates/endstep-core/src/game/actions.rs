//! Costruttori dei payload delle azioni di gioco (GAME_ACTION.payload), come `game_actions.gd`.
//! Senza matchId né promptVersion: li aggiunge chi invia.

use crate::protocol::values::{to_int, to_str};
use serde_json::{Map, Value, json};

/// Interi di un elenco (come `int(v)` di Godot).
pub fn ints(values: &Value) -> Value {
    Value::Array(values.as_array().map(|a| a.iter().map(|v| json!(to_int(v, 0))).collect()).unwrap_or_default())
}

/// `int(chiave)` di Godot per una chiave diventata testo: anche "98.0" vale 98.
fn key_int(k: &str) -> i64 {
    k.parse::<i64>().ok().or_else(|| k.parse::<f64>().ok().map(|f| f as i64)).unwrap_or(0)
}

/// `{str(int(chiave)): int(valore)}`.
pub fn int_map(values: &Value) -> Value {
    let mut out = Map::new();
    if let Some(o) = values.as_object() {
        for (k, v) in o {
            out.insert(key_int(k).to_string(), json!(to_int(v, 0)));
        }
    }
    Value::Object(out)
}

/// `{type, ...campi}`.
pub fn simple(kind: &str, fields: &[(&str, Value)]) -> Value {
    let mut p = Map::new();
    p.insert("type".into(), json!(kind));
    for (k, v) in fields {
        p.insert((*k).into(), v.clone());
    }
    Value::Object(p)
}

pub fn play_card(card_id: i64, ability_index: i64, auto_pass: bool) -> Value {
    let mut p = json!({"type": "PLAY_CARD", "cardId": card_id, "autoPassAfter": auto_pass});
    if ability_index >= 0 {
        p["abilityIndex"] = json!(ability_index);
    }
    p
}

pub fn yes(value: &str) -> Value {
    let mut p = json!({"type": "YES"});
    if !value.is_empty() {
        p["stringValue"] = json!(value);
    }
    p
}

/// `defenders`: assente (un solo difensore) oppure `{idAttaccante: indice del difensore}`, che il
/// sito manda nel campo `blockers`.
pub fn declare_attackers(ids: &Value, defenders: Option<&Value>) -> Value {
    let mut p = json!({"type": "DECLARE_ATTACKERS", "attackers": ints(ids)});
    if let Some(d) = defenders.filter(|d| d.is_object()) {
        p["blockers"] = int_map(d);
    }
    p
}

/// `blocks`: `{idBloccante: idAttaccante}`. `assignments`: assente oppure `{idBloccante:
/// [idAttaccante, …]}`; un dizionario anche vuoto produce il campo, come nel sito.
pub fn declare_blockers(blocks: &Value, assignments: Option<&Value>) -> Value {
    let mut p = json!({"type": "DECLARE_BLOCKERS", "blockers": int_map(blocks)});
    if let Some(a) = assignments {
        let mut conv = Map::new();
        if let Some(o) = a.as_object() {
            for (k, v) in o {
                conv.insert(key_int(k).to_string(), ints(v));
            }
        }
        p["blockerAssignments"] = Value::Object(conv);
    }
    p
}

pub fn ordered(kind: &str, ids: &Value) -> Value {
    json!({"type": kind, "orderedCards": ints(ids)})
}

pub fn string_choice(kind: &str, value: &str) -> Value {
    json!({"type": kind, "stringValue": value})
}

pub fn number(kind: &str, n: i64) -> Value {
    json!({"type": kind, "numberValue": n})
}

/// Testo del tipo di un'azione (per i log).
pub fn kind_of(action: &Value) -> String {
    action.get("type").map(to_str).unwrap_or_default()
}
