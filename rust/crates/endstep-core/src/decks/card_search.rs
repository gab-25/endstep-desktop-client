//! Ricerca delle carte per l'editor dei deck, come `card_search.gd`: nomi
//! dell'autocompletamento, filtro per colore e stampe con la cache della sessione. I ritardi e
//! l'attesa dei dati di `CardCatalog` restano allo strato Godot.

use crate::net::api_client::{ApiOutcome, Body};
use crate::net::client::Client;
use crate::net::http::Method;
use crate::protocol::values::to_str;
use serde_json::{Value, json};
use std::collections::HashMap;
use std::sync::{Arc, Mutex};

pub const AUTOCOMPLETE_DELAY: f64 = 0.25;
pub const MIN_CHARS: i64 = 2;
pub const MAX_SUGGESTIONS: i64 = 12;
pub const SEARCH_ERROR: &str = "Search unavailable — check your connection and try again.";
pub const COLORLESS: &str = "C";
pub const INFO_TIMEOUT: f64 = 10.0;

/// Come `encodeURIComponent` del sito: lascia `A-Z a-z 0-9 - _ . ! ~ * ' ( )`.
pub fn encode_component(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || b"-_.!~*'()".contains(&b) {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// Nomi dell'autocompletamento; `Err` con l'esito se la richiesta non è riuscita.
pub async fn fetch_names(client: &Client, q: &str) -> Result<Vec<String>, Box<ApiOutcome>> {
    let r = client.request(Method::Get, &format!("/api/cards/autocomplete?q={}", encode_component(q)), Body::None, "").await;
    if !(r.ok && r.data.is_object()) {
        return Err(Box::new(r));
    }
    Ok(match r.data.get("data") {
        Some(Value::Array(a)) => a.iter().filter_map(Value::as_str).filter(|n| !n.is_empty()).map(String::from).collect(),
        _ => Vec::new(),
    })
}

/// true se la carta ha almeno uno dei colori del filtro; "C" vale per le carte senza colori.
/// Senza dati (`info` vuoto) false.
pub fn matches_colors(info: &Value, colors: &[String]) -> bool {
    if colors.is_empty() {
        return true;
    }
    let Some(obj) = info.as_object().filter(|o| !o.is_empty()) else { return false };
    let own: Vec<String> = match obj.get("colors") {
        Some(Value::Array(a)) => a.iter().map(|c| to_str(c).to_uppercase()).collect(),
        _ => Vec::new(),
    };
    if own.is_empty() {
        return colors.iter().any(|c| c == COLORLESS);
    }
    own.iter().any(|c| colors.contains(c))
}

/// Voce di stampa `{id, set, set_name, collector_number, printing, image}`.
pub fn printing_item(p: &Value) -> Value {
    let set = p.get("set").map(to_str).unwrap_or_default().to_lowercase();
    let number = p.get("collectorNumber").map(to_str).unwrap_or_default();
    json!({"id": p.get("scryfallId").map(to_str).unwrap_or_default(), "set": set,
        "set_name": p.get("setName").map(to_str).unwrap_or_default(), "collector_number": number,
        "printing": format!("{set}:{number}"), "image": p.get("normal").map(to_str).unwrap_or_default()})
}

#[derive(Debug, Clone, Default)]
struct Entry {
    items: Vec<Value>,
    page: i64,
    has_more: bool,
}

/// Stampe per nome, per tutta la sessione (come la `Map` di modulo di `scryfall` del sito). Una
/// risposta vuota non resta; richieste uguali in volo insieme ne fanno una sola.
#[derive(Default)]
pub struct Printings {
    cache: Mutex<HashMap<String, Entry>>,
    locks: Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
}

impl Printings {
    pub fn items(&self, name: &str) -> Option<Vec<Value>> {
        self.cache.lock().unwrap_or_else(|e| e.into_inner()).get(name).map(|e| e.items.clone())
    }

    pub fn has_more(&self, name: &str) -> bool {
        self.cache.lock().unwrap_or_else(|e| e.into_inner()).get(name).is_some_and(|e| e.has_more)
    }

    pub fn page(&self, name: &str) -> i64 {
        self.cache.lock().unwrap_or_else(|e| e.into_inner()).get(name).map(|e| e.page).unwrap_or(0)
    }

    pub fn clear(&self) {
        self.cache.lock().unwrap_or_else(|e| e.into_inner()).clear();
    }

    /// Carica la pagina `page` di `name` e la aggiunge alla cache senza doppioni. `Err` con
    /// l'esito se la richiesta non riesce (niente in cache).
    pub async fn load_page(&self, client: &Client, name: &str, page: i64) -> Result<(), Box<ApiOutcome>> {
        let lock = self.locks.lock().unwrap_or_else(|e| e.into_inner()).entry(name.into()).or_default().clone();
        let _guard = lock.lock().await;
        if self.page(name) >= page {
            return Ok(());
        }
        let mut path = format!("/api/cards/printings?name={}", encode_component(name));
        if page > 1 {
            path.push_str(&format!("&page={page}"));
        }
        let r = client.request(Method::Get, &path, Body::None, "").await;
        let Some(Value::Array(list)) = r.data.get("printings").filter(|_| r.ok && r.data.is_object()) else {
            return Err(Box::new(r));
        };
        let mut cache = self.cache.lock().unwrap_or_else(|e| e.into_inner());
        let mut entry = cache.get(name).cloned().unwrap_or_default();
        let mut seen: Vec<String> = entry.items.iter().map(|p| to_str(&p["printing"])).collect();
        for p in list.iter().filter(|p| p.is_object()) {
            let item = printing_item(p);
            let pr = to_str(&item["printing"]);
            if to_str(&item["set"]).is_empty() || to_str(&item["collector_number"]).is_empty() || seen.contains(&pr) {
                continue;
            }
            seen.push(pr);
            entry.items.push(item);
        }
        entry.page = page;
        entry.has_more = r.data.get("hasMore") == Some(&Value::Bool(true));
        if !entry.items.is_empty() {
            cache.insert(name.into(), entry);
        }
        Ok(())
    }
}
