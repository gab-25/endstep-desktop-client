//! Patch dei replay e dei delta, come `patch.gd` (funzione `j` del sito).
//!
//! - `{"s": valore}` sostituisce il valore;
//! - `{"o": {...}, "d": [chiavi]}` unisce le chiavi in un oggetto, poi rimuove `d`;
//! - `{"a": [voci]}` ricostruisce un array; ogni voce è `{"v": valore}` oppure
//!   `{"id": id, "p": patch}` (riusa l'elemento con quell'id).

use serde_json::{Map, Value};
use std::collections::HashMap;

/// Chiave di un id: stringhe e interi sono chiavi diverse, come nei `Dictionary` di Godot.
fn id_key(v: &Value) -> Option<String> {
    match v {
        Value::String(s) => Some(format!("s:{s}")),
        Value::Number(n) if n.is_i64() => Some(format!("i:{}", n.as_i64().unwrap_or(0))),
        _ => None,
    }
}

pub fn apply(prev: &Value, p: &Value) -> Value {
    if let Some(s) = p.get("s") {
        return s.clone();
    }
    if let Some(ops) = p.get("o") {
        let mut n: Map<String, Value> = prev.as_object().cloned().unwrap_or_default();
        if let Some(ops) = ops.as_object() {
            for (k, op) in ops {
                let cur = n.get(k).cloned().unwrap_or(Value::Null);
                n.insert(k.clone(), apply(&cur, op));
            }
        }
        if let Some(Value::Array(del)) = p.get("d") {
            for k in del {
                if let Value::String(k) = k {
                    n.remove(k);
                }
            }
        }
        return Value::Object(n);
    }
    let mut by_id: HashMap<String, &Value> = HashMap::new();
    if let Value::Array(items) = prev {
        for e in items {
            if let Some(key) = e.get("id").and_then(id_key) {
                by_id.insert(key, e);
            }
        }
    }
    let mut out = Vec::new();
    if let Some(Value::Array(entries)) = p.get("a") {
        for e in entries {
            if let Some(v) = e.get("v") {
                out.push(v.clone());
            } else {
                let old = e.get("id").and_then(id_key).and_then(|k| by_id.get(&k).copied()).cloned();
                let old = old.unwrap_or(Value::Null);
                match e.get("p") {
                    Some(sub) => out.push(apply(&old, sub)),
                    None => out.push(old),
                }
            }
        }
    }
    Value::Array(out)
}
