//! Calcoli della bozza di un deck nell'editor (come `deck_draft.gd`): chiavi dei gruppi, pile del
//! main ordinate, curva di mana e conteggi per tipo. Le modifiche sul posto delle carte restano
//! nello strato Godot, che tiene gli oggetti `Deck`/`DeckCard` mostrati dall'editor.
//!
//! Le carte arrivano come `(nome, copie)` e i dati di una carta da `info(nome)` (vuoto = non
//! ancora noti); i gruppi restituiscono gli indici delle carte, così lo strato Godot consegna gli
//! stessi oggetti.

use crate::protocol::values::to_str;
use regex::Regex;
use serde_json::{Value, json};
use std::cmp::Ordering;
use std::sync::LazyLock;

pub const COST_KEYS: [&str; 7] = ["land", "0", "1", "2", "3", "4", "5+"];
pub const TYPE_GROUPS: [(&str, &str); 9] = [
    ("creature", "Creatures"), ("planeswalker", "Planeswalkers"), ("instant", "Instants"), ("sorcery", "Sorceries"),
    ("artifact", "Artifacts"), ("enchantment", "Enchantments"), ("battle", "Battles"), ("land", "Lands"), ("other", "Other"),
];
pub const COLOR_GROUPS: [(&str, &str); 8] = [
    ("W", "White"), ("U", "Blue"), ("B", "Black"), ("R", "Red"), ("G", "Green"), ("multi", "Multicolour"),
    ("colorless", "Colourless"), ("land", "Lands"),
];
pub const RARITY_GROUPS: [(&str, &str); 5] =
    [("mythic", "Mythic"), ("rare", "Rare"), ("uncommon", "Uncommon"), ("common", "Common"), ("other", "Other")];
pub const UNRESOLVED: (&str, &str) = ("unresolved", "Loading");
pub const GROUP_BY: [&str; 7] = ["cost", "cmc", "type", "color", "colour", "rarity", "none"];

static LAND: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\bLand\b").unwrap());

/// Raggruppamento normalizzato ("cost", "type", "color", "rarity", "none").
pub fn group_kind(by: &str) -> &'static str {
    match by {
        "cost" | "cmc" => "cost",
        "color" | "colour" => "color",
        "type" => "type",
        "rarity" => "rarity",
        _ => "none",
    }
}

pub fn is_land(card: &Value) -> bool {
    LAND.is_match(&card.get("typeLine").map(to_str).unwrap_or_default())
}

fn is_empty_info(card: &Value) -> bool {
    card.as_object().is_none_or(|o| o.is_empty())
}

fn cmc(card: &Value) -> f64 {
    card.get("cmc").and_then(Value::as_f64).unwrap_or(0.0)
}

/// Chiave del gruppo di una carta (`kind` già normalizzato); "unresolved" senza dati.
pub fn group_key(card: &Value, kind: &str) -> String {
    if is_empty_info(card) {
        return UNRESOLVED.0.into();
    }
    let t = card.get("typeLine").map(to_str).unwrap_or_default();
    match kind {
        "cost" => {
            if is_land(card) {
                return "land".into();
            }
            let mv = cmc(card).floor() as i64;
            if mv >= 5 { "5+".into() } else { mv.max(0).to_string() }
        }
        "type" => {
            for (word, key) in [("Creature", "creature"), ("Planeswalker", "planeswalker")] {
                if t.contains(word) {
                    return key.into();
                }
            }
            if is_land(card) {
                return "land".into();
            }
            for (word, key) in [("Instant", "instant"), ("Sorcery", "sorcery"), ("Battle", "battle"), ("Artifact", "artifact"), ("Enchantment", "enchantment")] {
                if t.contains(word) {
                    return key.into();
                }
            }
            "other".into()
        }
        "color" => {
            if is_land(card) {
                return "land".into();
            }
            let cols = card.get("colors").and_then(Value::as_array).cloned().unwrap_or_default();
            match cols.len() {
                0 => "colorless".into(),
                1 => to_str(&cols[0]),
                _ => "multi".into(),
            }
        }
        "rarity" => {
            let r = card.get("rarity").map(to_str).unwrap_or_default().to_lowercase();
            if ["mythic", "rare", "uncommon", "common"].contains(&r.as_str()) { r } else { "other".into() }
        }
        _ => "all".into(),
    }
}

/// Confronto naturale senza maiuscole (`naturalnocasecmp_to` di Godot): le cifre per valore.
pub fn natural_nocase_cmp(a: &str, b: &str) -> Ordering {
    let (a, b): (Vec<char>, Vec<char>) = (a.to_lowercase().chars().collect(), b.to_lowercase().chars().collect());
    let (mut i, mut j) = (0, 0);
    while i < a.len() && j < b.len() {
        if a[i].is_ascii_digit() && b[j].is_ascii_digit() {
            let si = i;
            while i < a.len() && a[i].is_ascii_digit() {
                i += 1;
            }
            let sj = j;
            while j < b.len() && b[j].is_ascii_digit() {
                j += 1;
            }
            let na: String = a[si..i].iter().collect::<String>().trim_start_matches('0').to_string();
            let nb: String = b[sj..j].iter().collect::<String>().trim_start_matches('0').to_string();
            let o = na.len().cmp(&nb.len()).then_with(|| na.cmp(&nb));
            if o != Ordering::Equal {
                return o;
            }
        } else {
            let o = a[i].cmp(&b[j]);
            if o != Ordering::Equal {
                return o;
            }
            i += 1;
            j += 1;
        }
    }
    (a.len() - i).cmp(&(b.len() - j))
}

#[derive(Debug, Clone, PartialEq)]
pub struct Group {
    pub key: String,
    pub label: String,
    /// Indici delle carte del main, per costo e poi per nome.
    pub cards: Vec<usize>,
}

/// Gruppi del main, solo quelli non vuoti, nell'ordine del sito.
pub fn groups(main: &[(String, i64)], by: &str, info: &dyn Fn(&str) -> Value) -> Vec<Group> {
    let kind = group_kind(by);
    let order: Vec<(String, String)> = match kind {
        "cost" => COST_KEYS
            .iter()
            .map(|k| {
                let label = match *k {
                    "land" => "Lands".to_string(),
                    "5+" => "5+ mana".to_string(),
                    other => format!("{other} mana"),
                };
                (k.to_string(), label)
            })
            .collect(),
        "type" => TYPE_GROUPS.iter().map(|(k, l)| (k.to_string(), l.to_string())).collect(),
        "color" => COLOR_GROUPS.iter().map(|(k, l)| (k.to_string(), l.to_string())).collect(),
        "rarity" => RARITY_GROUPS.iter().map(|(k, l)| (k.to_string(), l.to_string())).collect(),
        _ => vec![("all".into(), "All cards".into())],
    };
    let infos: Vec<Value> = main.iter().map(|(n, _)| info(n)).collect();
    let keys: Vec<String> =
        infos.iter().map(|i| if kind == "none" { "all".into() } else { group_key(i, kind) }).collect();
    let mut out = Vec::new();
    for (key, label) in order.into_iter().chain(std::iter::once((UNRESOLVED.0.into(), UNRESOLVED.1.into()))) {
        let mut idx: Vec<usize> = (0..main.len()).filter(|i| keys[*i] == key).collect();
        if idx.is_empty() {
            continue;
        }
        idx.sort_by(|a, b| {
            cmc(&infos[*a]).total_cmp(&cmc(&infos[*b])).then_with(|| natural_nocase_cmp(&main[*a].0, &main[*b].0))
        });
        out.push(Group { key, label, cards: idx });
    }
    out
}

/// Curva di mana del main senza le terre: `{"0".."4", "5+"}` → copie.
pub fn curve(main: &[(String, i64)], info: &dyn Fn(&str) -> Value) -> Value {
    let mut out = json!({"0": 0, "1": 0, "2": 0, "3": 0, "4": 0, "5+": 0});
    for (name, count) in main {
        let k = group_key(&info(name), "cost");
        if let Some(v) = out.get_mut(&k) {
            *v = json!(v.as_i64().unwrap_or(0).saturating_add(*count));
        }
    }
    out
}

/// Copie del main per tipo: `{Creatures, Spells, Lands}`; le carte senza dati non si contano.
pub fn type_counts(main: &[(String, i64)], info: &dyn Fn(&str) -> Value) -> Value {
    let (mut cr, mut sp, mut la) = (0, 0, 0);
    for (name, count) in main {
        let i = info(name);
        if is_empty_info(&i) {
            continue;
        }
        if i.get("typeLine").map(to_str).unwrap_or_default().contains("Creature") {
            cr = i64::saturating_add(cr, *count);
        } else if is_land(&i) {
            la = i64::saturating_add(la, *count);
        } else {
            sp = i64::saturating_add(sp, *count);
        }
    }
    json!({"Creatures": cr, "Spells": sp, "Lands": la})
}
