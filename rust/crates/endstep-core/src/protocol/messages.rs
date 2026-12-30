//! Codifica e decodifica dei messaggi WebSocket e builder dei messaggi in uscita, come
//! `messages.gd`.

use crate::{json, log};
use serde_json::{Map, Value, json};

/// Tipi il cui payload non si scrive mai per intero nel log: solo i campi che li riconoscono.
pub const LOG_SUMMARY_TYPES: [&str; 4] = ["GAME_STATE", "GAME_DELTA", "GAME_OVER", "ATTACH"];
/// Sempre a livello info (anche senza `--endstep-debug`), comunque in forma ridotta.
pub const LOG_INFO_TYPES: [&str; 3] = ["GAME_OVER", "ERROR", "ACTION_ERROR"];

/// Involucro sul filo: `{"type": ..., "payload": {...}}`.
pub fn encode(kind: &str, payload: &Value) -> String {
    json::stringify(&json!({"type": kind, "payload": payload}))
}

/// Serializza il risultato di un builder.
pub fn to_wire(msg: &Value) -> String {
    encode(msg.get("type").and_then(Value::as_str).unwrap_or(""), msg.get("payload").unwrap_or(&json!({})))
}

/// L'involucro `{type, payload, ...}`; `{}` se non è un oggetto con `type` stringa o se
/// `payload` esiste e non è un oggetto. `payload` mancante diventa `{}`.
pub fn decode(text: &str) -> Value {
    let Some(Value::Object(mut d)) = json::parse(text) else { return json!({}) };
    if !matches!(d.get("type"), Some(Value::String(_))) {
        return json!({});
    }
    match d.get("payload") {
        None => {
            d.insert("payload".into(), json!({}));
        }
        Some(Value::Object(_)) => {}
        Some(_) => return json!({}),
    }
    Value::Object(d)
}

/// Dato da scrivere nel log per un messaggio ricevuto (`m` = involucro decodificato).
pub fn log_data(m: &Value) -> Value {
    let kind = m.get("type").and_then(Value::as_str).unwrap_or("");
    let payload = m.get("payload").cloned().unwrap_or(Value::Null);
    if LOG_SUMMARY_TYPES.contains(&kind) {
        return log_summary(m);
    }
    if kind == "ERROR" || kind == "ACTION_ERROR" {
        let mut data = Map::new();
        match &payload {
            Value::Object(p) => {
                for k in ["code", "message", "error", "retryOnMain", "actionId", "matchId"] {
                    if let Some(v) = p.get(k) {
                        data.insert(k.into(), v.clone());
                    }
                }
            }
            other => {
                data.insert("message".into(), json!(crate::protocol::values::to_str(other)));
            }
        }
        return Value::Object(data);
    }
    payload
}

/// Scrive nel log un messaggio ricevuto. `prefix` es. "ws << ". `state_info`: anche
/// GAME_STATE a livello info (socket di partita).
pub fn log_received(prefix: &str, m: &Value, state_info: bool) {
    let kind = m.get("type").map(crate::protocol::values::to_str).unwrap_or_default();
    let data = log_data(m);
    let msg = format!("{prefix}{kind}");
    if LOG_INFO_TYPES.contains(&kind.as_str()) || (state_info && kind == "GAME_STATE") {
        log::info(&msg, Some(&data));
    } else {
        log::debug(&msg, Some(&data));
    }
}

/// Riassunto di un frame di gioco: matchId, seq, gameId, sequenceNumber e pochi altri campi.
pub fn log_summary(m: &Value) -> Value {
    let mut out = Map::new();
    for k in ["matchId", "seq"] {
        if let Some(v) = m.get(k) {
            out.insert(k.into(), v.clone());
        }
    }
    if let Some(Value::Object(p)) = m.get("payload") {
        for k in ["matchId", "gameId", "sequenceNumber", "baseSeq", "fromSeq", "headSeq", "winnerId", "status"] {
            if let Some(v) = p.get(k)
                && !v.is_object()
                && !v.is_array()
            {
                out.insert(k.into(), v.clone());
            }
        }
        if let Some(Value::Array(frames)) = p.get("frames") {
            out.insert("frames".into(), json!(frames.len()));
        }
        if let Some(Value::Object(score)) = p.get("matchScore") {
            out.insert("isMatchOver".into(), score.get("isMatchOver").cloned().unwrap_or(Value::Null));
        }
    }
    Value::Object(out)
}

fn msg(kind: &str, payload: Value) -> Value {
    json!({"type": kind, "payload": payload})
}

pub fn hello(resume: &Value) -> Value {
    msg("HELLO", json!({"resume": resume}))
}

pub fn game_attach(match_id: &str) -> Value {
    msg("GAME_ATTACH", json!({"matchId": match_id}))
}

pub fn attach(ticket: &str, since_seq: i64) -> Value {
    let mut p = json!({"ticket": ticket});
    if since_seq >= 0 {
        p["sinceSeq"] = json!(since_seq);
    }
    msg("ATTACH", p)
}

pub fn lists_interest(lists: &Value) -> Value {
    msg("LISTS_INTEREST", json!({"lists": lists}))
}

pub fn view(name: &str) -> Value {
    msg("VIEW", json!({"view": name}))
}

/// GAME_ACTION: il payload è l'azione (il suo `type` resta) più matchId, actionId e, se >= 0,
/// promptVersion.
pub fn game_action(match_id: &str, action: &Value, prompt_version: i64) -> Value {
    let mut p = action.as_object().cloned().unwrap_or_default();
    p.insert("matchId".into(), json!(match_id));
    p.insert("actionId".into(), json!(uuid_v4()));
    if prompt_version >= 0 {
        p.insert("promptVersion".into(), json!(prompt_version));
    }
    msg("GAME_ACTION", Value::Object(p))
}

pub fn uuid_v4() -> String {
    uuid::Uuid::new_v4().to_string()
}
