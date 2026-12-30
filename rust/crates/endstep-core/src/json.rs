//! Parsing JSON con le regole di `json_util.gd`: i float interi entro ±2^53 diventano interi,
//! così id e contatori restano interi.

use serde_json::{Number, Value};

pub const MAX_SAFE: f64 = 9_007_199_254_740_992.0;

/// `None` se il testo non è JSON valido.
pub fn parse(text: &str) -> Option<Value> {
    serde_json::from_str::<Value>(text).ok().map(normalize)
}

/// Converte in intero ogni float con parte decimale nulla e modulo entro `MAX_SAFE`.
pub fn normalize(v: Value) -> Value {
    match v {
        Value::Number(n) if n.is_f64() => {
            let f = n.as_f64().unwrap_or(0.0);
            if f.is_finite() && f == f.floor() && f.abs() <= MAX_SAFE {
                Value::Number(Number::from(f as i64))
            } else {
                Value::Number(n)
            }
        }
        Value::Array(items) => Value::Array(items.into_iter().map(normalize).collect()),
        Value::Object(map) => Value::Object(map.into_iter().map(|(k, v)| (k, normalize(v))).collect()),
        other => other,
    }
}

/// Come `JSON.stringify` di Godot (default `sort_keys = true`): compatto, chiavi in ordine.
pub fn stringify(v: &Value) -> String {
    sorted(v).to_string()
}

fn sorted(v: &Value) -> Value {
    match v {
        Value::Object(map) => {
            let mut keys: Vec<&String> = map.keys().collect();
            keys.sort();
            Value::Object(keys.into_iter().map(|k| (k.clone(), sorted(&map[k]))).collect())
        }
        Value::Array(items) => Value::Array(items.iter().map(sorted).collect()),
        other => other.clone(),
    }
}
