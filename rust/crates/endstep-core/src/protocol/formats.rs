//! Formati e tipi di tavolo del sito (bundle `gameFormats-*.js`), come `formats.gd`. Le etichette
//! sono i testi inglesi del sito: chi le mostra le traduce.

use serde_json::{Value, json};

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Format {
    pub bucket: &'static str,
    pub format_id: &'static str,
    pub label: &'static str,
}

const fn f(bucket: &'static str, format_id: &'static str, label: &'static str) -> Format {
    Format { bucket, format_id, label }
}

/// Formati scelti da deck e tavoli, nell'ordine del sito.
pub const ALL: [Format; 15] = [
    f("constructed", "casual", "Casual / no banlist"),
    f("constructed", "Standard", "Standard"),
    f("constructed", "Pioneer", "Pioneer"),
    f("constructed", "Modern", "Modern"),
    f("constructed", "Legacy", "Legacy"),
    f("constructed", "Vintage", "Vintage"),
    f("constructed", "Pauper", "Pauper"),
    f("commander", "Commander", "Commander"),
    f("constructed", "canadian-highlander", "Canadian Highlander"),
    f("commander", "duel-commander", "Duel Commander"),
    f("constructed", "momir-basic", "Momir Basic"),
    f("constructed", "forgetful-fish", "Forgetful Fish"),
    f("draft", "casual", "Draft"),
    f("sealed", "casual", "Sealed"),
    f("freeplay", "casual", "Freeplay"),
];

pub const CASUAL: &str = "casual";
/// formatId dei tavoli che non usano il deck del giocatore: ogni deck va bene.
pub const NO_DECK_FORMAT_IDS: [&str; 1] = ["momir-basic"];
/// formatId dei deck Commander che hanno un tavolo proprio.
pub const COMMANDER_FORMAT_IDS: [&str; 2] = ["Commander", "duel-commander"];
pub const TABLE_KINDS: [&str; 8] =
    ["constructed", "vs_bot", "commander", "draft", "sealed", "momir", "forgetful_fish", "freeplay"];

/// Formati di un deck: `ALL` senza Momir Basic.
pub fn deck_formats() -> Vec<Format> {
    ALL.iter().copied().filter(|f| f.format_id != "momir-basic").collect()
}

pub fn format_value(f: &Format) -> Value {
    json!({"bucket": f.bucket, "format_id": f.format_id, "label": f.label})
}

/// Etichetta inglese; se il par non è noto, il formatId stesso. formatId vuoto vale `casual`, il
/// bucket `booster` dei tavoli draft vale `draft`.
pub fn label(bucket: &str, format_id: &str) -> String {
    let fid = if format_id.is_empty() { CASUAL } else { format_id };
    let b = if bucket == "booster" { "draft" } else { bucket };
    ALL.iter()
        .find(|f| f.bucket == b && f.format_id == fid)
        .map(|f| f.label.to_string())
        .unwrap_or_else(|| format_id.to_string())
}

/// "" senza formatId, altrimenti come `label`.
pub fn deck_label(bucket: &str, format_id: &str) -> String {
    if format_id.is_empty() { String::new() } else { label(bucket, format_id) }
}

/// true se il deck `(bucket, format_id)` si può scegliere a un tavolo: freeplay e Momir
/// accettano tutto; altrimenti stesso bucket e formatId compatibili.
pub fn deck_fits_table(deck: Option<(&str, &str)>, bucket: &str, format_id: &str) -> bool {
    if bucket == "freeplay" || NO_DECK_FORMAT_IDS.contains(&format_id) {
        return true;
    }
    let Some((deck_bucket, deck_fid)) = deck else { return false };
    if deck_bucket != bucket {
        return false;
    }
    deck_fid.is_empty() || format_id.is_empty() || deck_fid == CASUAL || format_id == CASUAL || deck_fid == format_id
}

/// Config di `POST /lobbies` per un tipo di tavolo; `{}` se il tipo non esiste.
pub fn table_config(kind: &str, format_id: &str) -> Value {
    let mut c = match kind {
        "constructed" => json!({"podSize": 2, "formatId": "casual", "format": "constructed"}),
        "vs_bot" => json!({"podSize": 2, "formatId": "casual", "format": "constructed", "gamesPerMatch": 1,
            "vsBot": true, "aiOpponent": true}),
        "commander" => json!({"podSize": 2, "formatId": "Commander", "format": "commander"}),
        "draft" => json!({"podSize": 8, "formatId": "casual", "format": "booster", "draftTournament": false,
            "deckBuildMinutes": 30, "packsPerPlayer": 3, "cardsPerPack": 15, "pickTimerSeconds": 60}),
        "sealed" => json!({"podSize": 8, "formatId": "casual", "format": "sealed", "draftTournament": false}),
        "momir" => json!({"podSize": 2, "formatId": "momir-basic", "format": "constructed", "gamesPerMatch": 1}),
        "forgetful_fish" => json!({"podSize": 2, "formatId": "forgetful-fish", "format": "constructed",
            "gamesPerMatch": 1}),
        "freeplay" => json!({"podSize": 2, "formatId": "casual", "format": "freeplay"}),
        _ => return json!({}),
    };
    if (kind == "constructed" && !format_id.is_empty())
        || (kind == "commander" && COMMANDER_FORMAT_IDS.contains(&format_id))
    {
        c["formatId"] = json!(format_id);
    }
    c
}
