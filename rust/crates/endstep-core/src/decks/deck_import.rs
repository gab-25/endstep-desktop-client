//! Import di un deck da link (`POST /api/decks/import-link {url}`), come `from_link` di
//! `deck_import.gd`. Una richiesta sola, mai ripetuta in automatico. I testi da tradurre li
//! sceglie lo strato Godot dal tipo di errore.

use super::deck_text::{Parsed, link_source, parse, strip};
use crate::net::api_client::{ApiOutcome, Body};
use crate::net::client::Client;
use crate::net::http::Method;
use regex::Regex;
use serde_json::{Value, json};
use std::sync::LazyLock;

static NEWLINES: LazyLock<Regex> = LazyLock::new(|| Regex::new("[\r\n]+").unwrap());

#[derive(Debug, Clone, PartialEq)]
pub enum LinkError {
    None,
    /// "The import failed."
    ImportFailed,
    /// Rete assente: il testo di `ApiErrors` per "Import".
    Network(Box<ApiOutcome>),
    /// Testo del server com'è.
    Server(String),
    /// "The %s deck came through empty." con l'etichetta.
    CameEmpty,
}

#[derive(Debug, Clone)]
pub struct LinkImport {
    pub parsed: Parsed,
    pub error: LinkError,
    /// Codice del server (per esempio "unsupported_site").
    pub code: String,
    /// Il sito, per esempio "Moxfield".
    pub label: String,
}

pub async fn from_link(client: &Client, url: &str) -> LinkImport {
    let mut out = LinkImport { parsed: Parsed::default(), error: LinkError::None, code: String::new(), label: String::new() };
    let u = strip(url).to_string();
    if u.is_empty() {
        out.error = LinkError::ImportFailed;
        return out;
    }
    let r = client.request(Method::Post, "/api/decks/import-link", Body::Json(json!({"url": u})), "").await;
    if !r.ok {
        if let Some(Value::String(c)) = r.data.get("code") {
            out.code = c.clone();
        }
        out.error = error_of(r);
        return out;
    }
    let Some(Value::String(text)) = r.data.get("text") else {
        out.error = LinkError::ImportFailed;
        return out;
    };
    let mut label = match r.data.get("label") {
        Some(Value::String(l)) => l.clone(),
        _ => String::new(),
    };
    if label.is_empty() {
        label = link_source(&u);
    }
    out.parsed = parse(text);
    if let Some(Value::String(n)) = r.data.get("name") {
        let site_name = strip(&NEWLINES.replace_all(n, " ")).to_string();
        if !site_name.is_empty() {
            out.parsed.name = site_name;
        }
    }
    if out.parsed.main.is_empty() && out.parsed.sideboard.is_empty() && out.parsed.commanders.is_empty() {
        out.error = LinkError::CameEmpty;
    }
    out.label = label;
    out
}

/// Come `pe` del sito: `error` (o `message`) del server com'è, tranne i testi "Failed query…".
fn error_of(r: ApiOutcome) -> LinkError {
    if r.error == "network" {
        return LinkError::Network(Box::new(r));
    }
    for key in ["error", "message"] {
        if let Some(Value::String(v)) = r.data.get(key)
            && !v.is_empty()
        {
            return if v.starts_with("Failed query") { LinkError::ImportFailed } else { LinkError::Server(v.clone()) };
        }
    }
    LinkError::ImportFailed
}
