//! Regole pure di `TableService` (`table_service.gd`): nome predefinito, codice d'invito, avviso
//! del matchmaking, messaggio d'errore per il campo cambiato, posti dei bot. Richieste, chat,
//! socket e segnali restano GDScript.

use crate::protocol::values::{to_int, to_str};
use regex::Regex;
use serde_json::{Value, json};
use std::sync::LazyLock;

pub const CODE_RE: &str = "^[A-Z0-9]{4,16}$";
static CODE: LazyLock<Regex> = LazyLock::new(|| Regex::new(CODE_RE).unwrap());

/// Nome predefinito del sito: "{utente}'s {gioco} table" ("pod" per draft e sealed), "vs Bot" →
/// "{utente}'s practice table".
pub fn default_name(kind: &str, username: &str) -> String {
    if kind == "vs_bot" {
        return format!("{}'s practice table", if username.is_empty() { "Solo" } else { username });
    }
    let label = match kind {
        "constructed" => "Constructed",
        "commander" => "Commander",
        "draft" => "Draft",
        "sealed" => "Sealed",
        "momir" => "Momir Basic",
        "forgetful_fish" => "Forgetful Fish",
        "freeplay" => "Freeplay",
        other => other,
    };
    let noun = if kind == "draft" || kind == "sealed" { "pod" } else { "table" };
    format!("{}'s {label} {noun}", if username.is_empty() { "Open" } else { username })
}

/// Codice d'invito da un codice o da un link (`join/<codice>`), maiuscolo; "" se non valido.
pub fn normalize_code(text: &str) -> String {
    let mut t = crate::decks::deck_text::strip(text).to_string();
    if let Some(i) = t.find("join/") {
        t = t[i + 5..].to_string();
        if let Some(j) = t.find(['/', '?', '#']) {
            t.truncate(j);
        }
    }
    let t = t.to_uppercase();
    if CODE.is_match(&t) { t } else { String::new() }
}

/// `matchmakingWarning` del payload, "" se manca.
pub fn warning(p: &Value) -> String {
    match p.get("matchmakingWarning") {
        Some(Value::String(w)) => w.trim().to_string(),
        _ => String::new(),
    }
}

/// Messaggio (inglese, da tradurre) per un aggiornamento del tavolo non riuscito.
pub fn update_error(changes: &Value) -> &'static str {
    const BY_KEY: [(&str, &str); 16] = [
        ("name", "Failed to rename the table"), ("visibility", "Failed to update visibility"),
        ("gamesPerMatch", "Failed to update match length"), ("podSize", "Failed to set pod size"),
        ("timeBankSeconds", "Failed to update clock"), ("allowSpectators", "Failed to update spectator setting"),
        ("rollbackEnabled", "Failed to update rewind setting"), ("cheatsEnabled", "Failed to update cheats setting"),
        ("format", "Failed to change format"), ("formatId", "Failed to update format"),
        ("freeMulligans", "Failed to update mulligan rule"), ("dandanMulligan", "Failed to update mulligan rule"),
        ("startingLife", "Failed to update game rule"), ("commanderDamageToLose", "Failed to update game rule"),
        ("sharedDeckId", "Failed to set shared deck"), ("botSeats", "Failed to update bot seats"),
    ];
    if let Some(v) = changes.get("vsBot") {
        return if v == &Value::Bool(true) { "Failed to add the bot" } else { "Failed to remove the bot" };
    }
    BY_KEY.iter().find(|(k, _)| changes.get(*k).is_some()).map(|(_, m)| *m).unwrap_or("Failed to update game rule")
}

fn pod_size(config: &Value) -> i64 {
    to_int(config.get("podSize").unwrap_or(&json!(2)), 0)
}

fn is_limited(config: &Value) -> bool {
    matches!(config.get("format").map(to_str).unwrap_or_default().as_str(), "booster" | "sealed" | "draft")
}

/// I bot sono posti in `botSeats` (pod con più di 2 giocatori, draft e sealed), non `vsBot`.
pub fn uses_bot_seats(config: &Value) -> bool {
    pod_size(config) > 2 || is_limited(config)
}

pub fn is_ffa_pod(config: &Value) -> bool {
    pod_size(config) > 2 && !is_limited(config)
}

/// `botSeats` da mandare: `{id}` (con `deckId` nei pod tutti contro tutti).
pub fn bot_seats_body(config: &Value) -> Value {
    let ffa = is_ffa_pod(config);
    let seats = config.get("botSeats").and_then(Value::as_array).cloned().unwrap_or_default();
    Value::Array(
        seats
            .iter()
            .filter_map(|b| {
                let id = b.get("id")?.as_str()?;
                let mut e = json!({"id": id});
                if ffa {
                    e["deckId"] = json!(b.get("deckId").map(to_str).unwrap_or_default());
                }
                Some(e)
            })
            .collect(),
    )
}
