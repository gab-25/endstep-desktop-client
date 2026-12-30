//! Formati che si possono dare a un deck ("Set format…"), come `format_choices.gd` (`Ee` di
//! `deckFormats` del sito): l'elenco statico più i formati del catalogo del server che non sono
//! già lì né tra quelli con un tavolo proprio, con gruppo e descrizione del sito.

use crate::protocol::formats;
use crate::protocol::values::to_str;
use serde_json::{Value, json};

pub const DESCRIPTIONS: [(&str, &str); 11] = [
    ("casual", "Any cards, no ban list"),
    ("Standard", "The most recent sets"),
    ("Pioneer", "Return to Ravnica onward"),
    ("Modern", "Eighth Edition onward"),
    ("Legacy", "Every set, with a ban list"),
    ("Vintage", "Every set, with a restricted list"),
    ("Pauper", "Commons only"),
    ("Commander", "100 cards, one commander"),
    ("canadian-highlander", "100 singletons and a points list"),
    ("duel-commander", "Commander for two"),
    ("forgetful-fish", "One shared deck and graveyard"),
];
pub const OTHER_IDS: [&str; 3] = ["canadian-highlander", "forgetful-fish", "momir-basic"];
pub const TABLE_IDS: [&str; 5] = ["Commander", "canadian-highlander", "duel-commander", "momir-basic", "forgetful-fish"];
pub const COMMANDER_PROFILES: [&str; 6] =
    ["commander", "duel-commander", "pauper-commander", "oathbreaker", "brawl", "tiny-leaders"];
pub const GROUP_CONSTRUCTED: &str = "Constructed";
pub const GROUP_COMMANDER: &str = "Commander and variants";
pub const GROUP_OTHER: &str = "Other games";
pub const FIXED: [(&str, &str, &str); 3] = [
    ("draft", "Limited", "A deck from a draft"),
    ("sealed", "Limited", "A deck from a sealed pool"),
    ("freeplay", "Casual", "Any cards, no deck rules"),
];
pub const RECENT_MAX: usize = 3;

fn id_of(e: &Value) -> String {
    e.get("id").map(to_str).unwrap_or_default()
}

fn display_name(e: &Value) -> String {
    e.get("displayName").map(to_str).unwrap_or_default()
}

fn entry(label: &str, bucket: &str, format_id: &str) -> Value {
    let mut group = GROUP_CONSTRUCTED;
    let mut desc = DESCRIPTIONS.iter().find(|(k, _)| *k == format_id).map(|(_, d)| *d).unwrap_or("");
    if let Some((_, g, d)) = FIXED.iter().find(|(b, _, _)| *b == bucket).filter(|_| format_id == formats::CASUAL) {
        group = g;
        desc = d;
    } else if OTHER_IDS.contains(&format_id) {
        group = GROUP_OTHER;
    } else if bucket == "commander" {
        group = GROUP_COMMANDER;
    }
    json!({"label": label, "bucket": bucket, "format_id": format_id, "group": group, "desc": desc})
}

/// Voci `{label, bucket, format_id, group, desc}` nell'ordine del sito.
pub fn choices(server: &[Value]) -> Vec<Value> {
    let mut out = Vec::new();
    let mut ids: Vec<String> = Vec::new();
    for f in formats::deck_formats() {
        out.push(entry(f.label, f.bucket, f.format_id));
        ids.push(f.format_id.into());
    }
    for e in server.iter().filter(|e| e.is_object()) {
        let id = id_of(e);
        if id.is_empty() || ids.contains(&id) || TABLE_IDS.contains(&id.as_str()) {
            continue;
        }
        ids.push(id.clone());
        let bucket = if is_commander(e) { "commander" } else { "constructed" };
        let dn = display_name(e);
        let label = if dn.is_empty() { id.clone() } else { dn };
        out.push(entry(&label, bucket, &id));
    }
    out
}

/// true per un formato commander del catalogo.
pub fn is_commander(entry: &Value) -> bool {
    entry.get("managed") == Some(&Value::Bool(true))
        && COMMANDER_PROFILES.contains(&entry.get("policyProfileId").map(to_str).unwrap_or_default().as_str())
}

/// Voce con l'etichetta `label`.
pub fn find<'a>(list: &'a [Value], label: &str) -> Option<&'a Value> {
    list.iter().find(|c| c.get("label").and_then(Value::as_str) == Some(label))
}

/// "" senza formatId; un formatId che il sito non conosce prende il `displayName` del catalogo.
pub fn deck_label(bucket: &str, format_id: &str, server: &[Value]) -> String {
    if format_id.is_empty() {
        return String::new();
    }
    let l = formats::label(bucket, format_id);
    if l != format_id {
        return l;
    }
    server
        .iter()
        .find(|e| e.is_object() && id_of(e) == format_id && !display_name(e).is_empty())
        .map(display_name)
        .unwrap_or_else(|| format_id.to_string())
}

pub fn is_static(format_id: &str) -> bool {
    formats::ALL.iter().any(|f| f.format_id == format_id)
}

pub fn catalog_entry(server: &[Value], format_id: &str) -> Value {
    server.iter().find(|e| e.is_object() && id_of(e) == format_id).cloned().unwrap_or_else(|| json!({}))
}

/// true se il formato ha il compagno (gestito o a punti).
pub fn has_companion(server: &[Value], format_id: &str) -> bool {
    let e = catalog_entry(server, format_id);
    e.get("managed") == Some(&Value::Bool(true)) || e.get("pointsEnabled") == Some(&Value::Bool(true))
}

#[derive(Debug, Clone)]
pub struct DeckFormat {
    pub bucket: String,
    pub format_id: String,
    pub updated_at: String,
}

/// Formati degli ultimi deck modificati, al massimo `RECENT_MAX` e senza doppioni.
pub fn recent(decks: &[DeckFormat], server: &[Value]) -> Vec<String> {
    let mut list: Vec<&DeckFormat> = decks.iter().collect();
    list.sort_by(|a, b| b.updated_at.cmp(&a.updated_at));
    let mut out: Vec<String> = Vec::new();
    for d in list {
        let l = deck_label(&d.bucket, &d.format_id, server);
        if !l.is_empty() && !out.contains(&l) {
            out.push(l);
        }
        if out.len() == RECENT_MAX {
            break;
        }
    }
    out
}

/// Indici delle voci che contengono `q` nell'etichetta o nella descrizione (minuscole).
pub fn filter_indices(list: &[Value], q: &str) -> Vec<usize> {
    let t = super::deck_text::strip(q).to_lowercase();
    list.iter()
        .enumerate()
        .filter(|(_, c)| {
            if t.is_empty() {
                return true;
            }
            let l = c.get("label").map(to_str).unwrap_or_default().to_lowercase();
            let d = c.get("desc").map(to_str).unwrap_or_default().to_lowercase();
            l.contains(&t) || d.contains(&t)
        })
        .map(|(i, _)| i)
        .collect()
}

/// Voci che contengono `q` nell'etichetta o nella descrizione (minuscole).
pub fn filter(list: &[Value], q: &str) -> Vec<Value> {
    let t = super::deck_text::strip(q).to_lowercase();
    if t.is_empty() {
        return list.to_vec();
    }
    list.iter()
        .filter(|c| {
            let l = c.get("label").map(to_str).unwrap_or_default().to_lowercase();
            let d = c.get("desc").map(to_str).unwrap_or_default().to_lowercase();
            l.contains(&t) || d.contains(&t)
        })
        .cloned()
        .collect()
}
