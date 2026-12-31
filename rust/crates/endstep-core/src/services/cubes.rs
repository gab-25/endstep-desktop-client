//! Regole dei cube (fase 4, progetto C): sul sito un cube si apre nel deck editor come un deck di
//! formato "cube" (`tn` di `DeckEditorPage`) e si salva con `PATCH /api/cubes/{id}` e i soli campi
//! dei cube. Forme osservate dal vivo (fixture `cube/`).

use regex::Regex;
use serde_json::{Map, Value, json};
use std::sync::LazyLock;

pub use super::decks::diff_fields;

/// Campi del `PATCH` di un cube.
pub const CUBE_FIELDS: [&str; 6] = ["name", "description", "cards", "source", "cubecobraId", "folderId"];

static CC_URL: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^(?:https?://)?(?:www\.)?cubecobra\.com/cube/[^/?#]+/([A-Za-z0-9_-]{1,100})(?:[/?#].*)?$").unwrap()
});
static CC_ID: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[A-Za-z0-9_-]{1,100}$").unwrap());

/// Cube del server (dettaglio o voce d'elenco) come deck del client: `format:"cube"`, carte
/// `{name, quantity}`, niente sideboard, comandanti né companion. Senza `cards` (voce d'elenco) resta
/// un deck incompleto con `cardCount`.
pub fn cube_to_deck(v: &Value) -> Value {
    let mut out = Map::new();
    for k in ["id", "name", "description", "folderId", "updatedAt", "createdAt", "cardCount", "cover", "source", "cubecobraId"] {
        if let Some(x) = v.get(k) {
            out.insert(k.into(), x.clone());
        }
    }
    out.insert("format".into(), json!("cube"));
    out.insert("formatId".into(), Value::Null);
    if let Some(cards) = v.get("cards").and_then(Value::as_array) {
        let list: Vec<Value> = cards
            .iter()
            .map(|c| json!({"name": c.get("name").cloned().unwrap_or(Value::Null), "quantity": c.get("count").cloned().unwrap_or(json!(1))}))
            .collect();
        out.insert("cards".into(), Value::Array(list));
        out.insert("sideboard".into(), json!([]));
        out.insert("commanders".into(), json!([]));
        out.insert("companion".into(), Value::Null);
    }
    Value::Object(out)
}

/// Campi del salvataggio di un cube da `Deck.to_payload()`: nome e carte `{name, count}` (niente
/// stampe: i cube salvano solo nome e copie), più `description`, `source` e `cubecobraId` se ci sono.
pub fn cube_fields(payload: &Value) -> Value {
    let mut out = Map::new();
    out.insert("name".into(), payload.get("name").cloned().unwrap_or(Value::Null));
    let cards: Vec<Value> = payload
        .get("cards")
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .map(|c| json!({"name": c.get("name").cloned().unwrap_or(Value::Null), "count": c.get("quantity").or_else(|| c.get("count")).cloned().unwrap_or(json!(1))}))
                .collect()
        })
        .unwrap_or_default();
    out.insert("cards".into(), Value::Array(cards));
    for k in ["description", "source", "cubecobraId"] {
        if let Some(x) = payload.get(k).filter(|x| !x.is_null()) {
            out.insert(k.into(), x.clone());
        }
    }
    Value::Object(out)
}

/// Corpo di "New cube".
pub fn new_cube_body(folder_id: Option<&str>) -> Value {
    let mut v = json!({"name": "Untitled Cube", "cards": [], "source": "manual"});
    if let Some(f) = folder_id {
        v["folderId"] = json!(f);
    }
    v
}

/// Id di Cube Cobra da un indirizzo (`/cube/<vista>/<id>`) o dall'id nudo; None altrimenti.
pub fn cubecobra_id(text: &str) -> Option<String> {
    let t = text.trim();
    if let Some(c) = CC_URL.captures(t) {
        return Some(c[1].to_string());
    }
    CC_ID.is_match(t).then(|| t.to_string())
}

/// Corpo di `POST /api/cubes/import-cubecobra` (osservato: l'indirizzo della pagina del cube).
pub fn import_body(id: &str) -> Value {
    json!({"url": format!("https://cubecobra.com/cube/overview/{id}")})
}

/// ("N cards · Imported from Cube Cobra" | "N cards · Made here", id di Cube Cobra o "").
pub fn cube_meta(count: i64, source: &str, cubecobra_id: &str) -> (String, String) {
    let noun = if count == 1 { "card" } else { "cards" };
    if source == "cubecobra" {
        (format!("{count} {noun} \u{b7} Imported from Cube Cobra"), cubecobra_id.to_string())
    } else {
        (format!("{count} {noun} \u{b7} Made here"), String::new())
    }
}
