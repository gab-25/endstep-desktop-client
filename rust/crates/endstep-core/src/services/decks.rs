//! Regole pure dell'autoload `Decks` (`decks.gd`): campi e diff del `PUT`, nomi delle copie,
//! cartelle, sottoalberi e riordino. Code, eliminazioni con annulla e chiusura restano GDScript.

use crate::protocol::values::to_str;
use regex::Regex;
use serde_json::{Map, Value, json};
use std::collections::HashSet;
use std::sync::LazyLock;

/// Campi che il `PUT /api/decks/{id}` accetta.
pub const PUT_FIELDS: [&str; 7] = ["name", "format", "formatId", "cards", "sideboard", "commanders", "companion"];

static COPY: LazyLock<Regex> = LazyLock::new(|| Regex::new(r" \(copy( [0-9]+)?\)$").unwrap());

/// Campi del `PUT` da un `Deck.to_payload()`: `formatId` e `companion` sempre presenti (null se
/// mancano), niente `folderId`.
pub fn put_fields(payload: &Value) -> Value {
    let mut out = Map::new();
    for k in PUT_FIELDS {
        out.insert(k.into(), payload.get(k).cloned().unwrap_or(Value::Null));
    }
    Value::Object(out)
}

/// Solo i campi cambiati rispetto a `base` (tutti se `base` è vuoto); `format` e `formatId`
/// viaggiano insieme. Il confronto ignora l'ordine delle chiavi, come `JSON.stringify` ordinato.
pub fn diff(base: &Value, want: &Value) -> Value {
    let get = |v: &Value, k: &str| v.get(k).cloned().unwrap_or(Value::Null);
    let Value::Object(mut out) = diff_fields(base, want, &PUT_FIELDS) else { unreachable!() };
    if out.contains_key("format") || out.contains_key("formatId") {
        out.insert("format".into(), get(want, "format"));
        out.insert("formatId".into(), get(want, "formatId"));
    }
    Value::Object(out)
}

/// Solo i `fields` cambiati rispetto a `base` (tutti se `base` è vuoto), confrontati come JSON
/// con le chiavi ordinate. Vale per deck e cube.
pub fn diff_fields(base: &Value, want: &Value, fields: &[&str]) -> Value {
    let empty = base.as_object().is_none_or(|o| o.is_empty());
    let get = |v: &Value, k: &str| v.get(k).cloned().unwrap_or(Value::Null);
    let mut out = Map::new();
    for k in fields {
        if empty || crate::json::stringify(&get(base, k)) != crate::json::stringify(&get(want, k)) {
            out.insert((*k).into(), get(want, k));
        }
    }
    Value::Object(out)
}

/// Nome della copia: "X (copy)", poi "X (copy 2)", "X (copy 3)"…
pub fn copy_name(deck_name: &str, taken: &[String]) -> String {
    let base = COPY.replace(deck_name, "").into_owned();
    let mut out = format!("{base} (copy)");
    let mut n = 2;
    while taken.contains(&out) {
        out = format!("{base} (copy {n})");
        n += 1;
    }
    out
}

/// Cartella `{id, name, parent_id}` da una voce del server.
pub fn folder(f: &Value) -> Value {
    let s = |k: &str| f.get(k).map(to_str).unwrap_or_default();
    json!({"id": s("id"), "name": s("name"), "parent_id": s("parentId")})
}

/// Id della cartella `id` e di tutte le sue discendenti.
pub fn subtree(folders: &[Value], id: &str) -> HashSet<String> {
    let mut gone: HashSet<String> = HashSet::from([id.to_string()]);
    loop {
        let mut grew = false;
        for f in folders {
            let fid = f.get("id").map(to_str).unwrap_or_default();
            let parent = f.get("parent_id").map(to_str).unwrap_or_default();
            if !gone.contains(&fid) && gone.contains(&parent) {
                gone.insert(fid);
                grew = true;
            }
        }
        if !grew {
            return gone;
        }
    }
}

/// Nuovo ordine dell'elenco (indici dei deck attuali): i deck di `ordered` prendono quell'ordine
/// ai posti che occupavano, gli altri restano dove sono.
pub fn reorder_slots(ids: &[String], ordered: &[String]) -> Vec<usize> {
    let slots: Vec<usize> = (0..ids.len()).filter(|i| ordered.contains(&ids[*i])).collect();
    let mut out: Vec<usize> = (0..ids.len()).collect();
    let mut k = 0;
    for id in ordered {
        if let Some(src) = ids.iter().position(|x| x == id)
            && k < slots.len()
        {
            out[slots[k]] = src;
            k += 1;
        }
    }
    out
}
