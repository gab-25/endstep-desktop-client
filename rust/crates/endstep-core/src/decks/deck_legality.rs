//! Legalità dal vivo del deck nell'editor, come `deck_legality.gd` (`_n` di `DeckEditorPage` e
//! `Ie` di `useAuth` del sito): corpo della richiesta, verdetto, cache e richiesta con il
//! ripiego su 404. Il ritardo dopo l'ultima modifica e l'ordine delle richieste restano allo
//! strato Godot.

use crate::net::api_client::Body;
use crate::net::client::Client;
use crate::net::http::Method;
use crate::protocol::formats;
use crate::protocol::models::{Deck, DeckCard};
use indexmap::IndexMap;
use serde_json::{Map, Value, json};

pub const VALIDATE_DELAY: f64 = 0.6;
pub const CACHE_SECS: f64 = 60.0;
pub const SITE_FORMATS: [&str; 7] = ["Standard", "Pioneer", "Modern", "Legacy", "Vintage", "Pauper", "Premodern"];
pub const MAX_NAME: usize = 200;
pub const CACHE_MAX: usize = 32;
/// Copie al massimo per carta nel corpo (un nome per copia): oltre, un conteggio assurdo
/// esaurirebbe la memoria; il server rifiuta comunque deck così.
pub const MAX_COPIES: i64 = 10_000;

/// Richiesta fotografata: chiave della cache, formato del verdetto, corpo, deck vuoto.
#[derive(Debug, Clone, PartialEq)]
pub struct Request {
    pub key: String,
    pub format: String,
    pub body: Value,
    pub empty: bool,
}

/// `legal` `None` = non controllato (errore o deck vuoto).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct LegalityResult {
    pub format: String,
    pub legal: Option<bool>,
    pub issues: Vec<Value>,
    pub by_format: Map<String, Value>,
    /// true se il verdetto non si è potuto avere ("Legality could not be checked.").
    pub check_error: bool,
    pub error: String,
}

/// Formato del deck per il verdetto: Commander per un deck commander senza formato, altrimenti
/// `casual` se manca.
pub fn own_format(deck: &Deck) -> String {
    if !deck.format_id.is_empty() {
        return deck.format_id.clone();
    }
    if deck.format == "commander" { "Commander".into() } else { formats::CASUAL.into() }
}

fn cut(n: &str) -> String {
    n.chars().take(MAX_NAME).collect()
}

fn copies(cards: &[DeckCard]) -> Vec<String> {
    cards.iter().flat_map(|c| std::iter::repeat_n(cut(&c.name), c.count.clamp(0, MAX_COPIES) as usize)).collect()
}

pub fn request_for(deck: &Deck, format_id: &str) -> Request {
    let own = if format_id.is_empty() { own_format(deck) } else { format_id.to_string() };
    let mut fmts: Vec<String> = SITE_FORMATS.iter().map(|s| s.to_string()).collect();
    for f in [own.as_str(), formats::CASUAL] {
        if !fmts.iter().any(|x| x == f) {
            fmts.push(f.into());
        }
    }
    let main = copies(&deck.main);
    let side = copies(&deck.sideboard);
    let cmd: Vec<String> = deck.commanders.iter().map(|n| cut(n)).collect();
    let mut body = json!({"formats": fmts, "mainboard": main, "sideboard": side, "commanders": cmd});
    if !deck.companion.is_empty() {
        body["companion"] = json!(cut(&deck.companion));
    }
    let sorted = |v: &Vec<String>| {
        let mut s = v.clone();
        s.sort();
        s
    };
    let key = crate::json::stringify(&json!([fmts, sorted(&main), sorted(&side), sorted(&cmd), deck.companion]));
    Request { key, format: own, body, empty: main.len() + cmd.len() == 0 }
}

/// Verdetto per `own` dalla risposta `{formato: {legal, issues}}`; `None` = errore.
pub fn to_result(own: &str, by_format: Option<&Value>) -> LegalityResult {
    let error = || LegalityResult { format: own.into(), check_error: true, ..Default::default() };
    let Some(Value::Object(by)) = by_format else { return error() };
    let mut all = Map::new();
    for (f, v) in by {
        if let Some(o) = v.as_object()
            && o.contains_key("legal")
        {
            let issues: Vec<Value> = match o.get("issues") {
                Some(Value::Array(a)) => a.iter().filter(|i| i.is_object()).cloned().collect(),
                _ => Vec::new(),
            };
            all.insert(f.clone(), json!({"legal": o.get("legal") == Some(&Value::Bool(true)), "issues": issues}));
        }
    }
    let Some(mine) = all.get(own).cloned() else {
        let mut r = error();
        r.by_format = all;
        return r;
    };
    LegalityResult {
        format: own.into(),
        legal: mine["legal"].as_bool(),
        issues: mine["issues"].as_array().cloned().unwrap_or_default(),
        by_format: all,
        check_error: false,
        error: String::new(),
    }
}

/// Verdetti per chiave, validi `CACHE_SECS`; al massimo `CACHE_MAX`, i più vecchi escono.
#[derive(Debug)]
pub struct Cache<T = LegalityResult> {
    items: IndexMap<String, (f64, T)>,
}

impl<T> Default for Cache<T> {
    fn default() -> Self {
        Cache { items: IndexMap::new() }
    }
}

impl<T: Clone> Cache<T> {
    pub fn get(&self, key: &str, now: f64) -> Option<T> {
        self.items.get(key).filter(|(at, _)| now - at < CACHE_SECS).map(|(_, r)| r.clone())
    }

    pub fn put(&mut self, key: &str, result: T, now: f64) {
        self.items.retain(|_, (at, _)| now - *at < CACHE_SECS);
        self.items.shift_remove(key);
        self.items.insert(key.into(), (now, result));
        while self.items.len() > CACHE_MAX {
            let oldest = self
                .items
                .iter()
                .min_by(|a, b| a.1.0.total_cmp(&b.1.0))
                .map(|(k, _)| k.clone());
            match oldest {
                Some(k) => {
                    self.items.shift_remove(&k);
                }
                None => break,
            }
        }
    }

    pub fn len(&self) -> usize {
        self.items.len()
    }

    pub fn is_empty(&self) -> bool {
        self.items.is_empty()
    }

    pub fn clear(&mut self) {
        self.items.clear();
    }
}

/// `POST /api/forge/validate-deck`; su 404 il ripiego del sito per il solo formato del deck
/// (`POST /api/forge/formats/{formato}/validate-deck`, senza `formats`). `None` se non riesce.
pub async fn validate(client: &Client, req: &Request) -> Option<Value> {
    let r = client.request(Method::Post, "/api/forge/validate-deck", Body::Json(req.body.clone()), "").await;
    if r.ok && r.data.is_object() {
        return Some(r.data);
    }
    if r.status != 404 {
        return None;
    }
    let mut body = req.body.clone();
    if let Some(o) = body.as_object_mut() {
        o.remove("formats");
    }
    let path = format!("/api/forge/formats/{}/validate-deck", urlencoding::encode(&req.format));
    let r = client.request(Method::Post, &path, Body::Json(body), "").await;
    (r.ok && r.data.is_object()).then(|| json!({req.format.clone(): r.data}))
}
