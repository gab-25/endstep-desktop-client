//! Letture tolleranti dei valori JSON del server, come `Card.to_int` e `Card.to_str`.

use serde_json::{Map, Value};

/// Intero da un numero (troncato) o da una stringa intera; altrimenti `default`.
pub fn to_int(v: &Value, default: i64) -> i64 {
    match v {
        Value::Number(n) => n.as_i64().unwrap_or_else(|| n.as_f64().map(|f| f as i64).unwrap_or(default)),
        Value::String(s) => parse_int(s).unwrap_or(default),
        _ => default,
    }
}

/// Come `String.is_valid_int()` di Godot: segno facoltativo e solo cifre.
fn parse_int(s: &str) -> Option<i64> {
    let digits = s.strip_prefix(['+', '-']).unwrap_or(s);
    if digits.is_empty() || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    s.parse::<i64>().ok()
}

/// "" per `null`, altrimenti il testo del valore (come `str()` di Godot per i tipi JSON).
pub fn to_str(v: &Value) -> String {
    match v {
        Value::Null => String::new(),
        Value::String(s) => s.clone(),
        Value::Bool(b) => b.to_string(),
        Value::Number(n) => match n.as_i64() {
            Some(i) => i.to_string(),
            None => n.as_f64().map(godot_float_str).unwrap_or_default(),
        },
        other => other.to_string(),
    }
}

/// `str(float)` di Godot: senza decimali inutili.
fn godot_float_str(f: f64) -> String {
    if f.fract() == 0.0 && f.abs() < 1e15 {
        format!("{}", f as i64)
    } else {
        format!("{f}")
    }
}

/// Campo `key` di un oggetto (null se `v` non è un oggetto o il campo manca).
pub fn field<'a>(v: &'a Value, key: &str) -> &'a Value {
    v.get(key).unwrap_or(&Value::Null)
}

pub fn str_field(v: &Value, key: &str) -> String {
    to_str(field(v, key))
}

pub fn int_field(v: &Value, key: &str) -> i64 {
    to_int(field(v, key), 0)
}

/// `d.get(key) == true`: solo il booleano vero.
pub fn is_true(v: &Value, key: &str) -> bool {
    field(v, key) == &Value::Bool(true)
}

pub fn as_object(v: &Value) -> Option<&Map<String, Value>> {
    v.as_object()
}

/// L'oggetto `key` se è un dizionario, altrimenti `{}`.
pub fn object_field(v: &Value, key: &str) -> Value {
    match field(v, key) {
        Value::Object(_) => field(v, key).clone(),
        _ => Value::Object(Map::new()),
    }
}
