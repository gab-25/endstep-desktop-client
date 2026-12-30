use super::deck_card::{DeckCard, entry_name, has_field};
use crate::protocol::values::{field, is_true, str_field, to_int};
use serde_json::{Map, Value, json};

/// Deck dell'utente: voce di `GET /api/decks` oppure deck completo di `GET /api/decks/{id}`.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Deck {
    pub id: String,
    pub name: String,
    pub format: String,
    pub format_id: String,
    pub folder_id: String,
    pub cover: String,
    pub cover_set_code: String,
    pub cover_collector_number: String,
    pub cover_chosen: bool,
    pub updated_at: String,
    pub card_count: i64,
    pub main: Vec<DeckCard>,
    pub sideboard: Vec<DeckCard>,
    pub commanders: Vec<String>,
    pub companion: String,
    pub complete: bool,
    pub raw: Value,
}

impl Deck {
    pub fn from_value(d: &Value) -> Deck {
        let mut k = Deck {
            raw: d.clone(),
            id: str_field(d, "id"),
            name: str_field(d, "name"),
            format: str_field(d, "format"),
            format_id: str_field(d, "formatId"),
            folder_id: str_field(d, "folderId"),
            updated_at: str_field(d, "updatedAt"),
            companion: str_field(d, "companion"),
            ..Default::default()
        };
        let cov = field(d, "cover");
        if cov.is_object() {
            k.cover = str_field(cov, "cardName");
            k.cover_set_code = str_field(cov, "setCode");
            k.cover_collector_number = str_field(cov, "collectorNumber");
            k.cover_chosen = is_true(cov, "chosen");
        }
        if let Value::Array(list) = field(d, "commanders") {
            for c in list.iter().filter(|c| c.is_object()) {
                let n = entry_name(c);
                if !n.is_empty() {
                    k.commanders.push(n);
                }
            }
        }
        k.complete = has_field(d, "cards");
        k.main = DeckCard::list_from(field(d, "cards"));
        k.sideboard = DeckCard::list_from(field(d, "sideboard"));
        k.card_count = if d.get("cardCount").is_some() {
            to_int(field(d, "cardCount"), 0)
        } else {
            k.count("main") + k.commanders.len() as i64
        };
        k
    }

    /// Copie nella zona `"main"` o `"sideboard"` (0 per le altre).
    pub fn count(&self, zone: &str) -> i64 {
        let list = match zone {
            "main" => &self.main,
            "sideboard" => &self.sideboard,
            _ => return 0,
        };
        list.iter().fold(0i64, |n, c| n.saturating_add(c.count))
    }

    /// Corpo di `POST /api/decks` e `PUT /api/decks/{id}`; `folderId` solo se in una cartella.
    pub fn to_payload(&self) -> Value {
        let mut p = Map::new();
        p.insert("name".into(), json!(self.name));
        p.insert("format".into(), json!(self.format));
        p.insert("cards".into(), Value::Array(self.main.iter().map(DeckCard::to_value).collect()));
        p.insert("sideboard".into(), Value::Array(self.sideboard.iter().map(DeckCard::to_value).collect()));
        p.insert(
            "commanders".into(),
            Value::Array(self.commanders.iter().map(|n| json!({"name": n, "quantity": 1})).collect()),
        );
        p.insert(
            "companion".into(),
            if self.companion.is_empty() { Value::Null } else { json!(self.companion) },
        );
        if !self.format_id.is_empty() {
            p.insert("formatId".into(), json!(self.format_id));
        }
        if !self.folder_id.is_empty() {
            p.insert("folderId".into(), json!(self.folder_id));
        }
        Value::Object(p)
    }
}
