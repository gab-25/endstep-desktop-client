//! Testo degli errori delle chiamate REST per la riga di stato, come `api_errors.gd`. La
//! traduzione dei modelli di frase resta allo strato Godot.

use serde_json::Value;

#[derive(Debug, Clone, PartialEq)]
pub enum Described {
    /// "<what>: can't reach Endstep."
    Network,
    /// "<what>: <testo>", con i problemi del deck tra parentesi.
    Text(String),
    /// "<what> (error <status>[: <code>])."
    Status { status: i64, code: String },
}

fn text(v: Option<&Value>) -> String {
    match v {
        None | Some(Value::Null) => String::new(),
        Some(v) => crate::protocol::values::to_str(v),
    }
}

pub fn describe(error: &str, status: i64, data: &Value) -> Described {
    if error == "network" {
        return Described::Network;
    }
    let empty = serde_json::Map::new();
    let d = data.as_object().unwrap_or(&empty);
    let mut t = match d.get("error") {
        Some(Value::String(s)) => s.clone(),
        _ => String::new(),
    };
    if t.is_empty()
        && let Some(Value::String(m)) = d.get("message")
    {
        t = m.clone();
    }
    if !t.is_empty() {
        let mut issues = Vec::new();
        if let Some(Value::Array(list)) = d.get("issues") {
            for i in list.iter().filter_map(Value::as_object) {
                let msg = text(i.get("message"));
                if msg.is_empty() {
                    continue;
                }
                let card = text(i.get("cardName"));
                issues.push(if card.is_empty() { msg } else { format!("{card} {msg}") });
            }
        }
        if !issues.is_empty() {
            t = format!("{t} ({})", issues.join("; "));
        }
        return Described::Text(t);
    }
    Described::Status { status, code: text(d.get("code")) }
}
