//! Regole pure di `bot_match.gd`: config del tavolo per il deck, elenco dei deck, ospiti.

use crate::protocol::formats;
use crate::protocol::values::{to_int, to_str};
use serde_json::{Value, json};

pub const LOBBY_NAME: &str = "Practice game";
pub const TEST_DECK_NAME: &str = "Practice vs bot";
pub const FREEPLAY_BUCKETS: [&str; 3] = ["freeplay", "draft", "sealed"];

/// Config del tavolo contro il bot per un deck `{format, formatId, commanders}`.
pub fn lobby_config(deck: &Value) -> Value {
    let bucket = deck.get("format").map(to_str).unwrap_or_default().to_lowercase();
    let fid = deck.get("formatId").map(to_str).unwrap_or_default();
    if FREEPLAY_BUCKETS.contains(&bucket.as_str()) {
        return formats::table_config("freeplay", "");
    }
    if bucket == "commander" || to_int(deck.get("commanders").unwrap_or(&json!(0)), 0) > 0 {
        return formats::table_config("commander", &fid);
    }
    formats::table_config("constructed", "")
}

/// Deck da una risposta di `GET /api/decks` (array, oppure oggetto con `decks`/`data`/`items`):
/// `{id, name, format, formatId, commanders (quanti)}`; le voci senza id si scartano.
pub fn parse_decks(data: &Value) -> Value {
    let mut list = data;
    if data.is_object() {
        for k in ["decks", "data", "items"] {
            if let Some(l) = data.get(k).filter(|l| l.is_array()) {
                list = l;
                break;
            }
        }
    }
    let Some(items) = list.as_array() else { return json!([]) };
    Value::Array(
        items
            .iter()
            .filter(|d| d.is_object())
            .filter_map(|d| {
                let id = d.get("id").map(to_str).unwrap_or_default();
                if id.is_empty() {
                    return None;
                }
                let cmd = d.get("commanders").and_then(Value::as_array).map(|a| a.len()).unwrap_or(0);
                let s = |k: &str| d.get(k).map(to_str).unwrap_or_default();
                Some(json!({"id": id, "name": s("name"), "format": s("format"), "formatId": s("formatId"), "commanders": cmd}))
            })
            .collect(),
    )
}

/// Gli ospiti si chiamano guest_… (`/api/auth/me` non ha un campo "ospite").
pub fn is_guest(user: &Value) -> bool {
    user.get("username").map(to_str).unwrap_or_default().starts_with("guest_")
}
